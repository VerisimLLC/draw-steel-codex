local mod = dmhub.GetModLoading()


function CreateAbilityTooltip(spell, options)
	return CreateCompendiumItemTooltip(spell, options)
end

function CreateCompendiumItemTooltip(spell, options)
    if type(spell) ~= "table" or getmetatable(spell) == nil then
        return nil
    end

	if spell:try_get("notooltip") == true then
		return nil
	end

	--Not every compendium type can draw itself, and importers stage assets from
	--any table. Reading a missing field is an error under strict types, so probe
	--for Render and give up quietly rather than throwing on hover.
	local ok, render = pcall(function() return spell.Render end)
	if not ok or render == nil then
		return nil
	end


    local args = {
		pad = 0,
		cornerRadius = 0,
		bgimage = 'panels/square.png',
		--Opaque, themed surface (no blur). Resolved to the active scheme's @bg
		--hex at call time so it tracks scheme changes on the next render.
		bgcolor = ThemeEngine.ResolveTokens('@bg'),
		borderWidth = 0,
		borderFade = false,
        blurBackground = false,
        opacity = 1,
    }

    for k,v in pairs(args) do
        args[k] = options[k] or args[k]
    end

	--some heuristics to grow the width if we are rendering a very long spell
	local width = options.width or (400 + math.floor(#spell.description/1000)*100)
    args.width = width

	local result = spell:Render(args, options)

	if result == nil then
		return result
	end

	if options.halign ~= nil then
		result.selfStyle.halign = options.halign
	end

	if options.valign ~= nil then
		result.selfStyle.valign = options.valign
	end

	return result
end


--This implements the editor pages for activated abilities.
ActivatedAbility.CatHelpSymbols = function(a,b)
	local res = DeepCopy(a)
	for k,v in pairs(b) do
		res[k] = v
	end

	return res
end

function ActivatedAbility:GenerateEditor(opts)

	-- Route to the sectioned Draw Steel ability editor.
	-- AbilityEditor is defined in Draw Steel Ability Editor/AbilityEditor.lua
	-- which loads after this module, so we use rawget for the lookup.
	local abilityEditor = rawget(_G, "AbilityEditor")
	if abilityEditor ~= nil then
		return abilityEditor.GenerateEditor(self, opts)
	end

end

function ActivatedAbility:IconEditorPanel()


	--the spell's icon.
	local iconEditor = gui.IconEditor{
		library = "abilities",
		bgcolor = "white",
		margin = 20,
		width = 64,
		height = 64,
		halign = "left",
        gradientMapping = true,
		value = self.iconid,
		change = function(element)
			self.iconid = element.value
		end,
		create = function(element)
			element.selfStyle.bgcolor = self.display['bgcolor'] or 'white'
			element.selfStyle.hueshift = self.display['hueshift']
			element.selfStyle.saturation = self.display['saturation']
			element.selfStyle.brightness = self.display['brightness']
            element.selfStyle.gradient = DisplayGradients.GetGradient(self:try_get("iconGradient") or "none")
		end,
	}

	local iconColorPicker = gui.ColorPicker{
		value = self.display['bgcolor'] or 'white',
		hmargin = 8,
		width = 24,
		height = 24,
		halign = "left",
		valign = 'center',
		-- borderWidth = 2,
		-- borderColor = '#999999ff',
		create = function(element)
			element:FireEvent("change")
		end,
		confirm = function(element)
			iconEditor.selfStyle.bgcolor = element.value
			self.display['bgcolor'] = element.value
		end,
		change = function(element)
			print("THC:: COLORCHANGE::")
			iconEditor.selfStyle.bgcolor = element.value
		end,
	}

	local CreateDisplaySlider = function(options)
		return gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = options.label,
			},
			gui.Slider{
				style = {
					height = 30,
					width = 200,
					fontSize = 14,
				},

				sliderWidth = 140,
				labelWidth = 50,
				value = self.display[options.attr],
				minValue = options.minValue,
				maxValue = options.maxValue,

				formatFunction = function(num)
					return string.format('%d%%', round(num*100))
				end,

				deformatFunction = function(num)
					return num*0.01
				end,

				events = {
					change = function(element)
						self.display = DeepCopy(self.display)
						self.display[options.attr] = element.value
						iconEditor:FireEvent('create')
					end,
					confirm = function(element)
						self.display = DeepCopy(self.display)
						self.display[options.attr] = element.value
						iconEditor:FireEvent('create')
					end,
				}
			},
		}
	end

	local iconPanel = gui.Panel{
		width = '100%',
		height = 'auto',
		flow = 'horizontal',
		halign = 'right',
		iconEditor,
		iconColorPicker,
	}

    local appearancePanel
    local customIconCheck = gui.Check{
        value = self.hasCustomIcon,
        text = "Custom Icon",
        change = function(element)
            self.hasCustomIcon = element.value
            appearancePanel:FireEventTree("updateCustomIcon")
        end,
    }

	appearancePanel = gui.Panel{
		classes = {"appearance"},
		width = "auto",
		height = "auto",
		flow = "vertical",
        customIconCheck,
        gui.Panel{
            classes = {cond(not self.hasCustomIcon, "collapsed-anim")},
            flow = "vertical",
            height = "auto",
            width = "auto",
            updateCustomIcon = function(element)
                element:SetClass("collapsed-anim", not self.hasCustomIcon)
            end,
            iconPanel,
            gui.Panel{
                classes = {"formPanel"},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Gradient:",
                },
                gui.Dropdown{
                    classes = {"formDropdown"},
                    options = DisplayGradients.GetOptions(),
                    idChosen = self:try_get("iconGradient", "none"),
                    change = function(element)
                        ---@cast element Dropdown
                        self.iconGradient = element.idChosen
                        iconEditor:FireEvent('create')
                    end,
                }
            },
            CreateDisplaySlider{ label = "Hue:", attr = 'hueshift', minValue = 0, maxValue = 1, },
            CreateDisplaySlider{ label = "Saturation:", attr = 'saturation', minValue = 0, maxValue = 2, },
            CreateDisplaySlider{ label = "Brightness:", attr = 'brightness', minValue = 0, maxValue = 2, },
        },
	}
	
	return appearancePanel

end

function ActivatedAbility:IsPersistent()
	return self:get_or_add("persistence", {}).enabled == true
end

function ActivatedAbility:Persistence()
	return self:try_get("persistence", {})
end

ActivatedAbility.PersistenceModes = {
	{
		id = "none",
		text = "None",
	},
	
	--the ability will recast at start of turn, allowing new targets.
	{
		id = "recast",
		text = "Recast",
	},

	--the ability will recast at start of turn, costing a maneuver.
	{
		id = "recast_maneuver",
		text = "Recast as Maneuver",
	},

	--the ability will recast on the same target.
	{
		id = "recast_target",
		text = "Recast on Same Target",
	},

    --recast, but only with one target.
    {
        id = "recast_with_one_target",
        text = "Recast With One Target",
    },
	--Allow a new ability to be used for recast
	{
		id = "recast_new",
		text = "Recast with New Ability",
	},
}

function ActivatedAbility:IsStrain()
    return self:get_or_add("strain", {}).enabled == true
end

function ActivatedAbility:StrainPanel()
	local resultPanel

	resultPanel = gui.Panel{
		flow = "vertical",
		height = "auto",
		width = "100%",
		gui.Check{
			value = self:try_get("strain", {}).enabled,
			text = "Strain",
			change = function(element)
				local strain = self:get_or_add("strain", {})
				strain.enabled = not strain.enabled
				resultPanel:FireEventTree("refreshStrain")
			end,
		},

		gui.Panel{
			flow = "vertical",
			height = "auto",
			width = "100%",

			refreshStrain = function(element)
				element:SetClass("collapsed", not self:IsStrain())
			end,
		}
	}

	resultPanel:FireEventTree("refreshStrain")

	return resultPanel
end

function ActivatedAbility:PersistencePanel()
	local resultPanel

	resultPanel = gui.Panel{
		flow = "vertical",
		height = "auto",
		width = "100%",
		gui.Check{
			value = self:try_get("persistence", {}).enabled,
			text = "Persistence",
			change = function(element)
				local persistence = self:get_or_add("persistence", {})
				persistence.enabled = not persistence.enabled
				resultPanel:FireEventTree("refreshPersistence")
			end,
		},

		gui.Panel{
			flow = "vertical",
			height = "auto",
			width = "100%",

			refreshPersistence = function(element)
				element:SetClass("collapsed", not self:IsPersistent())
			end,

			gui.Panel{
				classes = {"formPanel"},
				gui.Label{
					classes = {"formLabel"},
					text = "Persistent:",
				},
				gui.Input{
					width = 60,
					height = 20,
					fontSize = 16,
					characterLimit = 2,
					text = tostring(self:Persistence().cost or 1),
					change = function(element)
						local persistence = self:get_or_add("persistence", {})
						persistence.cost = tonumber(element.text) or 1
						element.text = tostring(persistence.cost)
					end,
				}
			},

			gui.Panel{
				classes = {"formPanel"},
				gui.Label{
					classes = {"formLabel"},
					text = "Behavior:",
				},
				gui.Dropdown{
					options = ActivatedAbility.PersistenceModes,
					idChosen = self:Persistence().mode or "recast",
					change = function(element)
						---@cast element Dropdown
						local persistence = self:get_or_add("persistence", {})
						persistence.mode = element.idChosen
						resultPanel:FireEventTree("refreshPersistence")
					end,

				}
			},

			gui.Check{
				text = "Target Must Be In Range",
				value = self:Persistence().inrange or false,
				refreshPersistence = function(element)
					element:SetClass("collapsed", self:Persistence().mode ~= "recast_target")
				end,
				change = function(element)
					local persistence = self:get_or_add("persistence", {})
					persistence.inrange = element.value
				end,
			},

			gui.Panel{
				classes = {"formPanel"},
				flow = "horizontal",
				width = "auto",
				height = "auto",
				refreshPersistence = function(element)
					element:SetClass("collapsed", self:Persistence().mode ~= "recast_new")
				end,

				gui.Button{
					text = "Edit Ability",
					click = function(element)
						if self:try_get("recastNewAbility") == nil then
							self.recastNewAbility = ActivatedAbility.Create{
								name = self.name,
								categorization = self.categorization,
								iconid = self.iconid,
								domains = self.domains,
							}
						end

						element.root:AddChild(self.recastNewAbility:ShowEditActivatedAbilityDialog{})
					end,
				}
			},
		}
	}

	resultPanel:FireEventTree("refreshPersistence")

	return resultPanel
end


ActivatedAbility.ForcedMovementTypes = {
    {
        id = "slide",
        text = "Slide",
    },
    {
        id = "push",
        text = "Push",
    },
    {
        id = "pull",
        text = "Pull",
    },
    {
        id = "vertical_slide",
        text = "Vertical Slide",
    },
    {
        id = "vertical_push",
        text = "Vertical Push",
    },
    {
        id = "vertical_pull",
        text = "Vertical Pull",
    },
}

--This gets a full list of options to display in the dropdown
--Contextual target choices for a modifier-fired custom trigger (an ability
--with modifierCustomTrigger set). Real target types: TriggeredAbility's
--targeting resolves each id from the symbols the modifier installs at fire
--time. Subject-hood stays with the owner; these only pick who the effect
--lands on.
local g_customTriggerTargetOptions = {
    {id = "abilitycaster", text = "Ability Caster"},
    {id = "abilitytarget", text = "Ability Target"},
    {id = "triggerer",     text = "Triggerer"},
}

function ActivatedAbility:GetDisplayedTargetTypeOptions()
    local targetTypes = self:GetTargetTypes()

    --A modifier-fired custom trigger swaps the generic "The Trigger Subject"
    --entry for explicit contextual creatures, appended after the loop.
    local customTrigger = self:try_get("modifierCustomTrigger", false)

    local result = {}
    for _,option in ipairs(targetTypes) do
        if not (customTrigger and option.id == "subject") then
            result[#result+1] = option
        end

        --just "target" means "target" with objectTarget = false.
        if option.id == "target" then
            result[#result+1] = {
                id = "target_object",
                text = "Creature or Object",
            }

            --targetAllegiance = "ally"
            result[#result+1] = {
                id = "target_ally",
                text = "Allied Creature",
            }

            --targetAllegiance = "enemy"
            result[#result+1] = {
                id = "target_enemy",
                text = "Enemy Creature",
            }

            --targetAllegiance = "none"
            result[#result+1] = {
                id = "target_object_only",
                text = "Object",
            }

            --targetAllegiance = "dead"
            result[#result+1] = {
                id = "target_dead",
                text = "Dead Creature",
            }
        end
    end

    if customTrigger then
        for _,option in ipairs(g_customTriggerTargetOptions) do
            result[#result+1] = option
        end
    end

    --The departadjacent trigger carries the enemy that was left as a symbol, so
    --an ability on that trigger can aim straight at it instead of prompting.
    if self:try_get("trigger", "") == "departadjacent" then
        result[#result+1] = {
            id = "departedcreature",
            text = "The Departed Creature",
        }
    end

    return result
end

function ActivatedAbility:GetChosenTargetTypeInDropdown()
    if self.targetType == "target" then
        if self.targetAllegiance == "ally" then
            return "target_ally"
        elseif self.targetAllegiance == "enemy" then
            return "target_enemy"
        elseif self.objectTarget and self.targetAllegiance == "none" then
            return "target_object_only"
        elseif self.targetAllegiance == "dead" then
            return "target_dead"
        elseif self.objectTarget then
            return "target_object"
        else
            return "target"
        end
    end

    return self.targetType
end

function ActivatedAbility:SetChosenTargetTypeFromDropdown(idChosen)
    if idChosen == "target" then
        self.targetType = "target"
        self.targetAllegiance = nil
        self.objectTarget = false
    elseif idChosen == "target_ally" then
        self.targetType = "target"
        self.targetAllegiance = "ally"
        self.objectTarget = false
    elseif idChosen == "target_enemy" then
        self.targetType = "target"
        self.targetAllegiance = "enemy"
        self.objectTarget = false
    elseif idChosen == "target_object" then
        self.targetType = "target"
        self.targetAllegiance = nil
        self.objectTarget = true
    elseif idChosen == "target_object_only" then
        self.targetType = "target"
        self.targetAllegiance = "none"
        self.objectTarget = true
    elseif idChosen == "target_dead" then
        self.targetType = "target"
        self.targetAllegiance = "dead"
        self.objectTarget = false
    else
        self.targetType = idChosen
        self.targetAllegiance = nil
    end
end


function ActivatedAbility:TargetTypeEditor()
	local radiusItems = {sphere = true, cylinder = true, line = true, cube = true}

	local resultPanel

	local strainPanel = self:StrainPanel()
	local persistencePanel = self:PersistencePanel()

	local modesPanel
	modesPanel = gui.Panel{
		flow = "vertical",
		height = "auto",
		width = "100%",

        gui.Panel{
            classes = {"formPanel"},
            gui.Label{
                classes = {"formLabel"},
                text = "Modes:",
            },

            gui.Dropdown{
                classes = {"formDropdown"},
                idChosen = self.multipleModes,
                options = {
                    {
                        id = false,
                        text = "No Modes",
                    },
                    {
                        id = true,
                        text = "Multiple Modes",
                    },
                    {
                        id = "variations",
                        text = "Ability Variations",
                    },
                },
                change = function(element)
                    ---@cast element Dropdown
                    self.multipleModes = element.idChosen --[[@as boolean|string]]
                    if self.multipleModes and self:try_get("modeList") == nil then
                        self.modeList = {
                        }
                    end

                    resultPanel:FireEventTree("refreshAbility")
                    modesPanel:FireEventTree("refreshModes")
                end,
            }
        },

		gui.Panel{
			classes = {cond(self.multipleModes, nil, "collapsed-anim")},
			flow = "vertical",
			height = "auto",
			refreshAbility = function(element)
				element:SetClass("collapsed-anim", not self.multipleModes)
			end,
			refreshModes = function(element)
				if self:try_get("modeList") == nil then
					return
				end

				local children = {
					gui.Panel{
						classes = "formPanel",
						height = "auto",
						gui.Label{
							fontSize = 14,
							width = "100%",
							height = "auto",
							text = "This ability has multiple modes. Enter text describing the different ways in which it can be cast. GoblinScripts can use <b>mode</b> to see what mode is being used when casting it and change its behavior.",
						}
					},

					--Target first, then mode (Heal): turning this on adds a Target
					--Filter and Unavailable Text to every mode below. Not offered for
					--Ability Variations, which swap in a whole other ability per mode.
					gui.Check{
						classes = {cond(self.multipleModes == true, nil, "collapsed")},
						text = "Choose Mode After Targeting",
						value = self.chooseModeAfterTargeting == true,
						hover = gui.Tooltip("Mode buttons appear after the caster chooses their target. When a mode's Target Filter fails for a target, the Unavailable Text is shown instead of its button, explaining why."),
						change = function(element)
							self.chooseModeAfterTargeting = element.value
							resultPanel:FireEventTree("refreshAbility")
							modesPanel:FireEventTree("refreshModes")
						end,
					},
				}
				for i,modeEntry in ipairs(self.modeList) do
					children[#children+1] = gui.Panel{
						width = "100%",
						height = "auto",
						flow = "vertical",
						gui.Panel{
							classes = "formPanel",
							gui.Label{
								classes = "formLabel",
								text = string.format("Mode %d:", i),
							},
							gui.Input{
								classes = "formInput",
								text = modeEntry.text,
								change = function(element)
									modeEntry.text = element.text
									resultPanel:FireEventTree("refreshAbility")
								end,
							},
							gui.Button{
								classes = {"deleteButton", "sizeXxs"},
								halign = "right",
								click = function(element)
									table.remove(self.modeList, i)
									resultPanel:FireEventTree("refreshAbility")
									modesPanel:FireEventTree("refreshModes")
								end,
							},
						},

						gui.Panel{
							classes = "formPanel",
							gui.Label{
								classes = "formLabel",
								text = "Mode Details:",
							},

							gui.Input{
								classes = "formInput",
                                text = modeEntry.rules or "",
                                multiline = true,
                                minHeight = 30,
                                maxHeight = 100,
                                height = "auto",
                                characterLimit = 300,
                                placeholderText = "Enter rules details...",
                                change = function(element)
									modeEntry.rules = element.text
									resultPanel:FireEventTree("refreshAbility")
                                end,
							},
						},

						gui.Panel{
							classes = "formPanel",
							gui.Label{
								classes = "formLabel",
								text = "Mode Condition:",
							},

							gui.GoblinScriptInput{
								classes = "formInput",
								halign = "right",
								width = 240,
								value = modeEntry.condition or "",
								change = function(element)
									modeEntry.condition = element.value
									resultPanel:FireEventTree("refreshAbility")
								end,

								documentation = {
									domains = self.domains,
									help = "This GoblinScript is used to determine whether the mode is available.",
									output = "boolean",
									examples = {
										{
											script = "hitpoints >= Max Hitpoints / 2",
											text = "This mode is available only if the creature's hitpoints are above half of their maximum hitpoints.",
										},
									},
									subject = creature.helpSymbols,
									subjectDescription = "The creature using the ability.",
									symbols = {
										subject = {
											name = "Subject",
											type = "creature",
											desc = "The creature that the event occurred on. For triggered abilities this is the creature that triggered the event; for self-only triggers this is the same as Self.",
										},
									},
								},
							},

						},

						--Stored as targetCondition. Checked against the chosen target (Mode
						--Condition only sees the caster).
						gui.Panel{
							classes = {"formPanel", cond(self.multipleModes == true and self.chooseModeAfterTargeting, nil, "collapsed")},
							gui.Label{
								classes = "formLabel",
								text = "Target Filter:",
							},

							gui.GoblinScriptInput{
								classes = "formInput",
								halign = "right",
								width = 240,
								value = modeEntry.targetCondition or "",
								change = function(element)
									modeEntry.targetCondition = element.value
									resultPanel:FireEventTree("refreshAbility")
								end,

								documentation = ActivatedAbility.ModeTargetFilterDocs(self.domains),
							},
						},

						gui.Panel{
							classes = {"formPanel", cond(self.multipleModes == true and self.chooseModeAfterTargeting, nil, "collapsed")},
							gui.Label{
								classes = "formLabel",
								text = "Unavailable Text:",
							},

							gui.Input{
								classes = "formInput",
								text = modeEntry.targetUnavailableText or "",
								characterLimit = 200,
								placeholderText = "Shown when the target fails the filter",
								change = function(element)
									modeEntry.targetUnavailableText = element.text
									resultPanel:FireEventTree("refreshAbility")
								end,
							},
						},

                        gui.Panel{
                            classes = {"formPanel", cond(self.multipleModes ~= "variations", "collapsed")},
                            flow = "horizontal",
                            width = "auto",
                            height = "auto",
                            gui.Check{
                                text = "Has Ability",
                                minWidth = 130,
                                width = 130,
                                value = modeEntry.hasAbility,
                                change = function(element)
                                    modeEntry.hasAbility = element.value
                                    element.parent.children[2]:SetClass("hidden", not modeEntry.hasAbility)
                                    resultPanel:FireEventTree("refreshAbility")
                                end,
                            },

                            gui.Button{
                                classes = {"formButton", cond(not modeEntry.hasAbility, "hidden")},
                                text = "Edit Ability",
                                click = function(element)
                                    if modeEntry.variation == nil then
                                        modeEntry.variation = ActivatedAbility.Create{
                                            name = self.name,
                                            categorization = self.categorization,
                                            iconid = self.iconid,
                                            description = modeEntry.rules,
                                            domains = self.domains,
                                        }
                                    end

                                    element.root:AddChild(modeEntry.variation:ShowEditActivatedAbilityDialog{})
                                end,
                            }
                        },
					}
				end

				children[#children+1] = gui.Panel{
					classes = "formPanel",
					gui.Label{
						classes = "formLabel",
						text = "New Mode:",
					},
					gui.Input{
						classes = "formInput",
						text = "",
						placeholderText = "Enter new mode...",
						change = function(element)
							self.modeList[#self.modeList+1] = {
								text = element.text
							}
							resultPanel:FireEventTree("refreshAbility")
							modesPanel:FireEventTree("refreshModes")
						end,
					},

					--this delete item button is always hidden and kept for easy consistent alignment.
					gui.Button{
						classes = {"deleteButton", "sizeXxs", "hidden"},
						halign = "right",
					},
				}

				element.children = children
			end,
		},
	}

	modesPanel:FireEventTree("refreshModes")

	local durationPanel = nil

	if GameSystem.abilitiesHaveDuration then
		durationPanel = gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Duration:",
			},

			gui.Dropdown{
				classes = "formDropdown",
				options = Spell.durationTypes,
				idChosen = self.durationType,
				change = function(element)
					---@cast element Dropdown
					self.durationType = element.idChosen --[[@as string]]
					resultPanel:FireEventTree("refreshSpell")
				end,
			},
		}
	end

    local abilityFilters = self:try_get("abilityFilters", {})

    local abilityFilterPanel
    abilityFilterPanel = gui.Panel{
        width = "auto",
        height = "auto",
        flow = "vertical",
        refreshFilters = function(element)
            local panels = {}

            for i,filter in ipairs(abilityFilters) do
                panels[#panels+1] = gui.Panel{
                    classes = {"formPanel"},
                    gui.Label{
                        classes = "formLabel",
                        text = "Filter:",
                    },
                    gui.GoblinScriptInput{
                        classes = "formInput",
                        halign = "right",
                        width = 240,
                        value = filter.formula,
                        change = function(element)
                            filter.formula = element.value
                            self.abilityFilters = abilityFilters
                            abilityFilterPanel:FireEvent("refreshFilters")
                        end,

                        documentation = {
                            domains = self.domains,
                            help = "This GoblinScript is used to determine whether the ability should be filtered out.",
                            output = "boolean",
                            examples = {
                                {
                                    script = "Level >= 5",
                                    text = "This filter will only allow abilities that are available at level 5 or higher.",
                                },
                            },
                            subject = creature.helpSymbols,
                            subjectDescription = "The creature using the ability.",
                        },
                    },

                    gui.Button{
                        classes = {"deleteButton", "sizeXxs"},
                        halign = "right",
                        click = function(element)
                            table.remove(abilityFilters, i)
                            abilityFilterPanel:FireEvent("refreshFilters")
                        end,
                    },
                }

                panels[#panels+1] = gui.Panel{
                    classes = "formPanel",
                    gui.Label{
                        classes = "formLabel",
                        text = "Reason:",
                    },
                    gui.Input{
                        classes = "formInput",
                        width = 240,
                        text = filter.reason or "",
                        change = function(element)
                            filter.reason = element.text
                            self.abilityFilters = abilityFilters
                            abilityFilterPanel:FireEvent("refreshFilters")
                        end,
                    },
                }
            end

            panels[#panels+1] = gui.Button{
                text = "Add Ability Filter",
                press = function(element)
                    abilityFilters[#abilityFilters+1] = {
                        formula = "",
                        reason = "",
                    }
                    self.abilityFilters = abilityFilters
                    abilityFilterPanel:FireEvent("refreshFilters")
                end,
            }

            element.children = panels
        end,
    }

    abilityFilterPanel:FireEvent("refreshFilters")

	resultPanel = gui.Panel{
		flow = "vertical",
		height = "auto",
		width = "100%",

		modesPanel,
        strainPanel,
		persistencePanel,

		durationPanel,

		gui.Panel{
			classes = "formPanel",

			refreshSpell = function(element)
				element:SetClass('hidden', Spell.durationTypesById[self.durationType].noquantity)
			end,

			gui.Input{
				classes = "formInput",
				width = 60,
				characterLimit = 2,
				text = tostring(self.durationLength),
				textAlignment = "left",
				change = function(element)
					local num = tonumber(element.text)
					if num == nil then
						num = self.durationLength
					end

					self.durationLength = num
					element.text = tostring(self.durationLength)
					resultPanel:FireEventTree("refreshSpell")
				end,
			},
			gui.Label{
				classes = "formLabel",
				refreshSpell = function(element)
					local durationType = Spell.durationTypesById[self.durationType]
					element.text = cond(self.durationLength == 1, durationType.textSingle, durationType.text)
				end,
			},

			gui.Check{
				text = "Concentration",
				minWidth = 100,
				value = self.concentration,
				change = function(element)
					self.concentration = element.value
				end,
			},
		},

        abilityFilterPanel,

		gui.Panel{
            classes = {"formPanel"},
            gui.Label{
                classes = {"formLabel"},
                text = "Range Text:",
            },
            gui.Input{
                classes = {"formInput"},
                text = self:try_get("rangeTextOverride", ""),
                placeholderText = self:DescribeRange(),
                change = function(element)
                    self.rangeTextOverride = element.text
                end,
                refreshAbility = function(element)
                    element.placeholderText = self:DescribeRange()
                end,
            },
        },

        gui.Panel{
            classes = {"formPanel"},
            gui.Label{
                classes = {"formLabel"},
                text = "Target Text:",
            },
            gui.Input{
                classes = {"formInput"},
                text = self:try_get("targetTextOverride", ""),
                placeholderText = self:DescribeTarget(),
                change = function(element)
                    self.targetTextOverride = element.text
                end,
                refreshAbility = function(element)
                    element.placeholderText = self:DescribeTarget()
                end,
            },
        },

		gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Target Type:",
			},
			gui.Dropdown{
				classes = "formDropdown",
				options = self:GetDisplayedTargetTypeOptions(),
				idChosen = self:GetChosenTargetTypeInDropdown(),
				change = function(element)
                    ---@cast element Dropdown
                    self:SetChosenTargetTypeFromDropdown(element.idChosen)
					resultPanel:FireEventTree("refreshAbility")
				end,
			},
		},

        gui.Panel{
            classes = {"formPanel", cond(self.targetType ~= "areatemplate", "collapsed-anim")},
			refreshAbility = function(element)
				element:SetClass('collapsed-anim', self.targetType ~= "areatemplate")
			end,

            gui.Label{
                classes = {"formLabel"},
                text = "Object ID:",
            },

            gui.Input{
                classes = {"formInput"},
                text = self:try_get("areaTemplateObjectId", ""),
                width = 240,
                placeholderText = "Enter Object ID...",
                change = function(element)
                    self.areaTemplateObjectId = element.text
                end,
            }
        },

		gui.Check{
			text = "Can Target Self",
			value = self.selfTarget,
			classes = cond(self.targetType == 'self', 'collapsed-anim'),
			change = function(element)
				self.selfTarget = element.value
			end,
			refreshAbility = function(element)
				element:SetClass('collapsed-anim', self.targetType == 'self')
			end,
		},

		gui.Panel{
			classes = {"formPanel", cond(not self:IsTargetTypeAOE(), 'collapsed-anim')},
			refreshAbility = function(element)
				element:SetClass('collapsed-anim', not self:IsTargetTypeAOE())
			end,
			gui.Label{
				classes = "formLabel",
				text = "Affects:",
			},
			gui.Dropdown{
				classes = "formDropdown",
				options = {
                    {
                        id = "all",
                        text = "Creatures",
                    },
                    {
                        id = "all_and_objects",
                        text = "Creatures and Objects",
                    },
                    {
                        id = "ally",
                        text = "Allied Creatures",
                    },
                    {
                        id = "enemy",
                        text = "Enemy Creatures",
                    },
                    --targetAllegiance = "dead". An area already picks up corpse
                    --objects (TokensInShape always walks object tokens), and
                    --TargetPassesFilter swaps each corpse for the creature that
                    --died there, so the target filter sees the dead creature.
                    {
                        id = "dead",
                        text = "Dead Creatures",
                    },
                },
				--"dead" is checked first. objectTarget is false for it, so without this
				--the dropdown reads back as "Creatures" and the next change to it would
				--silently clear targetAllegiance and break the ability's targeting.
				idChosen = cond(self.targetAllegiance == "dead", "dead",
                           cond(self.objectTarget, "all_and_objects",
                           cond(self.targetAllegiance == "ally", "ally",
                           cond(self.targetAllegiance == "enemy", "enemy", "all")))),
				change = function(element)
                    ---@cast element Dropdown
                    if element.idChosen == "all" then
                        self.objectTarget = false
                        self.targetAllegiance = nil
                    elseif element.idChosen == "all_and_objects" then
                        self.objectTarget = true
                        self.targetAllegiance = nil
                    elseif element.idChosen == "ally" then
                        self.objectTarget = false
                        self.targetAllegiance = "ally"
                    elseif element.idChosen == "enemy" then
                        self.objectTarget = false
                        self.targetAllegiance = "enemy"
                    elseif element.idChosen == "dead" then
                        self.objectTarget = false
                        self.targetAllegiance = "dead"
                    else
                        self.objectTarget = false
                        self.targetAllegiance = nil
                    end

					resultPanel:FireEventTree("refreshAbility")
				end,
			},
		},

		gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Targeting:",
			},
			gui.Dropdown{
				classes = "formDropdown",
				options = {
					{
						id = "direct",
						text = "Direct",
					},
					{
						id = "pathfind",
						text = "Pathfinding",
					},
					{
						id = "straightpath",
						text = "Direct Path",
					},
					{
						id = "straightpathignorecreatures",
						text = "Direct Path, Ignoring Creatures",
					},
					{
						id = "straightline",
						text = "Forced Movement",
					},
                    {
                        id = "vacated",
                        text = "Vacated Space",
                    },
                    {
                        id = "contiguous",
                        text = "Connected Spaces",
                    },
                    {
                        id = "contiguous_wall",
                        text = "Wall",
                    },
				},
				idChosen = self:try_get("targeting", "direct"),
				change = function(element)
					---@cast element Dropdown
					self.targeting = element.idChosen
					resultPanel:FireEventTree("refreshAbility")
				end,
			},
			refreshAbility = function(element)
				element:SetClass("collapsed", self.targetType ~= "emptyspace" and self.targetType ~= "anyspace")
			end,
		},

		gui.Check{
			classes = {cond(self:try_get("targeting") ~= "contiguous_wall" or (self.targetType ~= "emptyspace" and self.targetType ~= "anyspace"), "collapsed")},
			text = "Allow Stacking",
			value = self:try_get("wallStacking", false),
			change = function(element)
				self.wallStacking = element.value
			end,
			refreshAbility = function(element)
				element:SetClass("collapsed", self:try_get("targeting") ~= "contiguous_wall" or (self.targetType ~= "emptyspace" and self.targetType ~= "anyspace"))
			end,
		},

		gui.Panel{
			classes = {"formPanel", cond(self:try_get("targeting") ~= "straightline", 'collapsed')},
			gui.Label{
				classes = "formLabel",
				text = "Forced Movement:",
			},
			gui.Dropdown{
				classes = "formDropdown",
				options = ActivatedAbility.ForcedMovementTypes,

				idChosen = self:try_get("forcedMovement", "slide"),
				change = function(element)
					---@cast element Dropdown
					self.forcedMovement = element.idChosen
					resultPanel:FireEventTree("refreshAbility")
				end,
			},
			refreshAbility = function(element)
				element:SetClass("collapsed", self:try_get("targeting") ~= "straightline")
			end,
		},

		gui.Check{
			classes = {cond(self:try_get("targeting") ~= "straightline", "collapsed")},
			text = "Through Creatures",
			value = self:try_get("forcedMovementThroughCreatures", false),
			change = function(element)
				self.forcedMovementThroughCreatures = element.value
			end,
			refreshAbility = function(element)
				element:SetClass("collapsed", self:try_get("targeting") ~= "straightline")
			end,
		},

        gui.Panel{
            classes = {"formPanel"},
            height = "auto",
            flow = "vertical",
            create = function(element)
                element:FireEvent("refreshAbility")
            end,

            refreshAbility = function(element)
                local children = {}
                local reasonedFilters = self:try_get("reasonedFilters", {})
                for filterIndex,filter in ipairs(reasonedFilters) do
                    children[#children+1] = gui.Panel{
                        classes = {"formPanel"},
                        gui.Label{
                            classes = "formLabel",
                            text = "Formula:",
                        },
                        gui.GoblinScriptInput{
                            classes = "formInput",
                            value = filter.formula,
                            change = function(element)
                                filter.formula = element.value
                            end,

                            documentation = {
                                domains = self.domains,
                                help = "This GoblinScript is used when you use an <color=#00FFFF><link=ability>ability</link></color>. It determines whether a creature included in the ability's area of effect should be affected by the ability. The script is evaluated once for each creature in the ability's area of effect. Creatures for whom the script produces a result of <b>true</b> are affected by the ability, while creatures for whom the script produces a result of <b>false</b> are not. If left empty, all creatures in the area of effect will be affected.",
                                output = "boolean",
                                examples = {
                                    {
                                        script = "enemy",
                                        text = "Make the ability affect creatures that are enemies of the ability's caster.",
                                    },
                                    {
                                        script = "(not enemy) and type is not undead",
                                        text = "Make the ability affect creatures that are not enemies of the ability's caster. The ability won't affect undead creatures.",
                                    },
                                    {
                                        script = "Target Number = 2",
                                        text = "Make this behavior affect only the second target of the spell.",
                                    },
                                },
                                subject = creature.helpSymbols,
                                subjectDescription = "A creature in the ability's area of effect ",
                                symbols = {
                                    caster = {
                                        name = "Caster",
                                        type = "creature",
                                        desc = "The caster of this spell.",
                                    },
                                    enemy = {
                                        name = "Enemy",
                                        type = "boolean",
                                        desc = "True if the subject is an enemy of the creature casting the ability. Otherwise this is False.",
                                    },
                                    target = {
                                        name = "Target",
                                        type = "creature",
                                        desc = "The target of this spell. This is the same as the subject of this GoblinScript.",
                                    },
                                    targetnumber = {
                                        name = "Target Number",
                                        type = "number",
                                        desc = "1 for the first target, 2 for the second target, etc.",
                                    },
                                    numberoftargets = {
                                        name = "Number of Targets",
                                        type = "number",
                                        desc = "The number of creatures this spell is targeting.",
                                    },
                                },
                            },
                        },

                        gui.Button{
                            classes = {"deleteButton", "sizeXxs"},
                            halign = "right",
                            click = function(element)
                                table.remove(reasonedFilters, filterIndex)
                                resultPanel:FireEventTree("refreshAbility")
                            end
                        }
                    }

                    children[#children+1] = gui.Panel{
                        classes = {"formPanel"},
                        gui.Input{
                            classes = "formInput",
                            width = 360,
                            text = filter.reason or "",
                            lmargin = 60,
                            change = function(element)
                                filter.reason = element.text
                            end,
                            placeholderText = "Enter reason for this filter...",
                        }
                    }
                end
                element.children = children
            end,
        },

        gui.Button{
            text = "Add Reasoned Filter",
            width = "auto",
            height = "auto",
            pad = 4,
            press = function(element)
                local reasonedFilters = self:get_or_add("reasonedFilters", {})
                reasonedFilters[#reasonedFilters+1] = {
                    formula = "",
                    reason = "",
                }
				resultPanel:FireEventTree("refreshAbility")
            end,
        },

		gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Target Filter:",
			},
			gui.GoblinScriptInput{
				classes = "formInput",
				value = self.targetFilter,
				change = function(element)
					self.targetFilter = element.value
				end,

				documentation = {
					domains = self.domains,
					help = "This GoblinScript is used when you use an <color=#00FFFF><link=ability>ability</link></color>. It determines whether a creature included in the ability's area of effect should be affected by the ability. The script is evaluated once for each creature in the ability's area of effect. Creatures for whom the script produces a result of <b>true</b> are affected by the ability, while creatures for whom the script produces a result of <b>false</b> are not. If left empty, all creatures in the area of effect will be affected.",
					output = "boolean",
					examples = {
						{
							script = "enemy",
							text = "Make the ability affect creatures that are enemies of the ability's caster.",
						},
						{
							script = "(not enemy) and type is not undead",
							text = "Make the ability affect creatures that are not enemies of the ability's caster. The ability won't affect undead creatures.",
						},
						{
							script = "Target Number = 2",
							text = "Make this behavior affect only the second target of the spell.",
						},
					},
					subject = creature.helpSymbols,
					subjectDescription = "A creature in the ability's area of effect ",
					symbols = {
						caster = {
							name = "Caster",
							type = "creature",
							desc = "The caster of this spell.",
						},
						enemy = {
							name = "Enemy",
							type = "boolean",
							desc = "True if the subject is an enemy of the creature casting the ability. Otherwise this is False.",
						},
						target = {
							name = "Target",
							type = "creature",
							desc = "The target of this spell. This is the same as the subject of this GoblinScript.",
						},
						targetnumber = {
							name = "Target Number",
							type = "number",
							desc = "1 for the first target, 2 for the second target, etc.",
						},
						numberoftargets = {
							name = "Number of Targets",
							type = "number",
							desc = "The number of creatures this spell is targeting.",
						},
					},
				},

			},
		},

		gui.Panel{
			classes = {"formPanel", cond(not radiusItems[self.targetType], 'collapsed-anim')},
			gui.Label{
				classes = "formLabel",
				text = "Radius:",
				create = function(element)
					element:FireEvent("refreshAbility")
				end,
				refreshAbility = function(element)
                    if self.targetType == 'cube' then
						element.text = 'Size:'
					elseif self.targetType == 'line' then
						element.text = 'Width:'
					else
						element.text = 'Radius:'
					end
				end,
			},

			gui.GoblinScriptInput{
				classes = "formInput",
				value = self:try_get("radius", ""),
				change = function(element)
					self.radius = element.value
				end,
				documentation = {
					domains = self.domains,
					help = " This GoblinScript is used to determine the radius of this <color=#00FFFF><link=ability>ability</link></color>. It produces a number which is used as the range of the ability, given in feet. If left empty, the ability will have a range of 5.",
					output = "number",
					examples = {
						{
							script = "2",
							text = "The ability will have a radius of 2 squares.",
						},
						{
							script = "2 + level",
							text = "The ability will have a range of 2 squares plus 1 for each level of the caster.",
						},
					},

					subject = creature.helpSymbols,
					subjectDescription = "The creature using the ability",
					symbols = table.union({
						ability = {
							name = "Ability",
							type = "ability",
							desc = "The ability being used.",
						},
					}, ActivatedAbility.helpCasting),
				}
			},

			refreshAbility = function(element)
				element:SetClass('collapsed-anim', not radiusItems[self.targetType])
			end,
		},

		gui.Panel{
			classes = {"formPanel", cond(self.targetType ~= 'target' and self.targetType ~= 'emptyspace' and self.targetType ~= 'anyspace', 'collapsed-anim')},
			refreshAbility = function(element)
				element:SetClass('collapsed-anim', self.targetType ~= 'target' and self.targetType ~= 'emptyspace' and self.targetType ~= 'anyspace')
			end,
			gui.Label{
				classes = "formLabel",
				text = "Target Count:",
			},
			gui.GoblinScriptInput{
				classes = "formInput",
				value = self.numTargets,
				change = function(element)
					self.numTargets = element.value
					resultPanel:FireEventTree("refreshAbility")
				end,

				documentation = {
					domains = self.domains,
					help = "This GoblinScript is used when you use an <color=#00FFFF><link=ability>ability</link></color>. It determines the number of targets for the ability.",
					output = "number",
					examples = {
						{
							script = "3",
							text = "Make the ability have 3 targets. A simple number is the most common way to use this field.",
						},
						{
							script = "3 + Upcast",
							text = "Used for spell abilities that can be upcast. The spell targets 3 targets, plus an additional target for each slot level above the spell's level.",
						},
						{
							script = "1 + 1 when level >= 5",
							text = "Make the ability have one target, or two targets when the caster's level is 5 or higher.",
						},
					},
					subject = creature.helpSymbols,
					subjectDescription = "The creature using the ability",
					symbols = ActivatedAbility.helpCasting,
				},

			},
		},

        gui.Check{
            classes = {cond(self.targetType ~= "self", "collapsed-anim")},
            text = "Cast immediately when clicked",
            value = self.castImmediately,
            refreshAbility = function(element)
                element:SetClass("collapsed-anim", self.targetType ~= "self")
            end,
            change = function(element)
				self.castImmediately = element.value
				resultPanel:FireEventTree("refreshAbility")
            end,

        },

        gui.Check{
            text = "Can Choose Lower Range",
            value = self.canChooseLowerRange,
            classes = cond(self.targetType ~= 'line', 'collapsed-anim'),
            change = function(element)
                self.canChooseLowerRange = element.value
            end,
			refreshAbility = function(element)
				element:SetClass('collapsed-anim', self.targetType ~= 'line')
			end,
        },

		gui.Check{
			text = "Allow Duplicate Targeting",
			value = self.repeatTargets,
			classes = cond(self.targetType ~= 'target' or tonumber(self.numTargets) == 1, 'collapsed-anim'),
			change = function(element)
				self.repeatTargets = element.value
			end,
			refreshAbility = function(element)
				element:SetClass('collapsed-anim', self.targetType ~= 'target' or tonumber(self.numTargets) == 1)
			end,
		},

		gui.Check{
			text = "Proximity Targeting",
			value = self.proximityTargeting,
			classes = cond(self.targetType ~= 'target' or tonumber(self.numTargets) == 1, 'collapsed-anim'),
			refreshAbility = function(element)
				element:SetClass("collapsed-anim", self.targetType ~= 'target' or tonumber(self.numTargets) == 1)
			end,
			linger = function(element)
				return gui.Tooltip("If checked, every target after the first must be in a certain proximity of the first target.")(element)
			end,
			change = function(element)
				self.proximityTargeting = element.value
				resultPanel:FireEventTree("updateProximityTargeting")
			end,
		},

		gui.Check{
			classes = {cond(self.targetType ~= 'target' or (not self.proximityTargeting) or tonumber(self.numTargets) == 1, 'collapsed-anim')},
			text = "Chain Proximity",
			value = self:try_get("proximityChain", false),
			refreshAbility = function(element)
				element:SetClass("collapsed-anim", self.targetType ~= 'target' or (not self.proximityTargeting) or tonumber(self.numTargets) == 1)
			end,
			updateProximityTargeting = function(element)
				element:FireEvent("refreshAbility")
			end,
			linger = function(element)
				return gui.Tooltip("If checked, every target must be in a certain proximity of the previous target.")(element)
			end,
			change = function(element)
				self.proximityChain = element.value
				element:FireEvent("refreshAbility")
			end,
		},

		gui.Panel{
			classes = {"formPanel", cond(self.targetType ~= 'target' or (not self.proximityTargeting) or tonumber(self.numTargets) == 1, 'collapsed-anim')},
			refreshAbility = function(element)
				element:SetClass("collapsed-anim", self.targetType ~= 'target' or (not self.proximityTargeting) or tonumber(self.numTargets) == 1, 'collapsed-anim')
			end,
			updateProximityTargeting = function(element)
				element:FireEvent("refreshAbility")
			end,
			gui.Label{
				classes = "formLabel",
				text = "Proximity:",
			},

			gui.GoblinScriptInput{
				classes = "formInput",
				value = self.proximityRange,
				change = function(element)
					self.proximityRange = element.value
				end,

				documentation = {
					domains = self.domains,
					help = "This GoblinScript is used when you use an <color=#00FFFF><link=ability>ability</link></color>. It determines the <color=#00FFFF><link=proximity>proximity range</link></color> for the ability.",
					output = "number",
					examples = {
						{
							script = "5",
							text = "Make the ability have a proximity range of 5 feet. All targets after the first target must be within 5 feet of the main target.",
						},
						{
							script = "5 + Upcast*5",
							text = "Used for spell abilities that can be upcast. Make the spell have a proximity range of 5 feet, with an additional 5 feet for each level that the used spell slot is above the spell's level.",
						},
					},
					subject = creature.helpSymbols,
					subjectDescription = "The creature using the ability",
				},

			},
		},

        gui.Panel{
            classes = {"formPanel", cond(self.targetType ~= "line", "collapsed-anim")},
            refreshAbility = function(element)
                element:SetClass("collapsed-anim", self.targetType ~= "line")
            end,
	
			gui.Label{
				classes = "formLabel",
				text = "Distance:",
			},

			gui.GoblinScriptInput{
				classes = "formInput",
				value = self.lineDistance,
				change = function(element)
					self.lineDistance = element.value
					resultPanel:FireEventTree("refreshAbility")
				end,
				documentation = {
					domains = self.domains,
					help = " This GoblinScript is used to determine the distance of this <color=#00FFFF><link=ability>ability</link></color>'s line. The number it produces is the number of squares away from the caster that the line can start.",
					output = "number",
					examples = {
						{
							script = "4",
							text = "The ability will have a distance of 4 squares.",
						},
						{
							script = "1 + level",
							text = "The ability will have a distance of 1 square, plus an additional 1 square for each level the creature using the ability has.",
						},
					},

					subject = creature.helpSymbols,
					subjectDescription = "The creature using the ability",
					symbols = table.union({
						ability = {
							name = "Ability",
							type = "ability",
							desc = "The ability being used.",
						},
					}, ActivatedAbility.helpCasting),
				}
			},


        },

		gui.Panel{
			classes = {"formPanel", cond(self.targetType == 'self' or self.targetType == 'map', 'collapsed-anim')},

			refreshAbility = function(element)
				element:SetClass('collapsed-anim', self.targetType == 'self' or self.targetType == 'map')
			end,
			
			gui.Label{
				classes = "formLabel",
				text = "Range:",
                refreshAbility = function(element)
                    if self.targetType == 'line' then
                        element.text = 'Length:'
                    else
                        element.text = 'Range:'
                    end
                end,
			},

			gui.GoblinScriptInput{
				classes = "formInput",
				value = self.range,
				change = function(element)
					self.range = element.value
					resultPanel:FireEventTree("refreshAbility")
				end,
				documentation = {
					domains = self.domains,
					help = " This GoblinScript is used to determine the range of this <color=#00FFFF><link=ability>ability</link></color>. It produces a number which is used as the range of the ability, given in feet. If left empty, the ability will have a range of 5.",
					output = "number",
					examples = {
						{
							script = "10",
							text = "The ability will have a range of 10 squares.",
						},
						{
							script = "10 + level*2",
							text = "The ability will have a distance of 10 squares, plus an additional 2 squares for each level the creature using the ability has.",
						},
					},

					subject = creature.helpSymbols,
					subjectDescription = "The creature using the ability",
					symbols = table.union({
						ability = {
							name = "Ability",
							type = "ability",
							desc = "The ability being used.",
						},
					}, ActivatedAbility.helpCasting),
				}
			},


		},

	}

	resultPanel:FireEventTree("refreshSpell")

	return resultPanel
end


function ActivatedAbility:BehaviorEditor(options)
	options = options or {}

	local resultPanel
	local behaviorPanel = nil

	local activatedAbilityOptions = DeepCopy(self.Types)
	table.remove(activatedAbilityOptions, 1)
	table.sort(activatedAbilityOptions, function(a,b) return a.text < b.text  end)

	local activatedAbilityOptionsWithoutMono = DeepCopy(self.GetTypesWithoutMono())
	table.remove(activatedAbilityOptionsWithoutMono, 1)
	table.sort(activatedAbilityOptionsWithoutMono, function(a,b) return a.text < b.text  end)

	local optionsAvailable = DeepCopy(cond(#self.behaviors == 0, activatedAbilityOptions, activatedAbilityOptionsWithoutMono))

    optionsAvailable[#optionsAvailable + 1] = {
        hidden = function()
            local clipboardItem = dmhub.GetInternalClipboard()
            if clipboardItem ~= nil and string.starts_with(clipboardItem.typeName or "", "ActivatedAbility") and string.ends_with(clipboardItem.typeName, "Behavior") then
                return false
            end

            return true
        end,
        id = "clipboard",
        text = "Paste Behavior",
    }

	local dropdown = gui.Dropdown{
		styles = ThemeEngine.GetStyles(),
			classes = "formDropdown",
			textOverride = "Add Behavior...",
			width = 240,
            hasSearch = true,
			options = optionsAvailable,
			--idChosen = self.abilityType,
			idChosen = "none",
			change = function(element)
				---@cast element Dropdown
				if element.idChosen == "none" then
					return
				end

				if element.idChosen == "clipboard" then
                    local clipboardItem = dmhub.GetInternalClipboard()
                    if clipboardItem ~= nil and string.starts_with(clipboardItem.typeName or "", "ActivatedAbility") and string.ends_with(clipboardItem.typeName, "Behavior") then
                        local item = DeepCopy(clipboardItem)
                        item.guid = dmhub.GenerateGuid()
					    self.behaviors[#self.behaviors+1] = DeepCopy(item)
                    end
				else

					if self.TypesById[element.idChosen].createBehavior then
						self.behaviors[#self.behaviors+1] = self.TypesById[element.idChosen].createBehavior()
					end
				end
				
				resultPanel:FireEvent("refreshAbility")
			end,
		}

	local commonPanel = nil
	
	if not options.behaviorOnly then
		-- TargetTypeEditor takes no arguments; it refreshes itself.
		commonPanel = self:TargetTypeEditor()
	end

	local behaviorDropdown = gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Behavior:",
			},
			dropdown,
		}

	resultPanel = gui.Panel{
		flow = "vertical",
		height = "auto",
		width = "100%",

		refreshAbility = function(element)
			behaviorPanel = nil

			local children = {commonPanel}

			for i,behavior in ipairs(self.behaviors) do
				children[#children+1] = behavior:CreateEditor(self, {
					moveup = cond(i > 1, function(element)
						if i > 1 then
							local temp = self.behaviors[i-1]
							self.behaviors[i-1] = self.behaviors[i]
							self.behaviors[i] = temp
							resultPanel:FireEventTree("refreshAbility")
						end
					end),

					movedown = cond(i < #self.behaviors, function(element)
						if i < #self.behaviors then
							local temp = self.behaviors[i+1]
							self.behaviors[i+1] = self.behaviors[i]
							self.behaviors[i] = temp
							resultPanel:FireEventTree("refreshAbility")
						end
					end),
					delete = function(element)
						table.remove(self.behaviors, i)
						resultPanel:FireEventTree("refreshAbility")
					end,
				})
			end


			local optionsAvailable = DeepCopy(cond(#self.behaviors == 0, activatedAbilityOptions, activatedAbilityOptionsWithoutMono))
			local clipboardItem = dmhub.GetInternalClipboard()
			if clipboardItem ~= nil and string.starts_with(clipboardItem.typeName or "", "ActivatedAbility") and string.ends_with(clipboardItem.typeName, "Behavior") then
				optionsAvailable[#optionsAvailable+1] = {
					id = "clipboard",
					text = "Paste Behavior",
				}
			end

			dropdown.options = optionsAvailable
			dropdown.idChosen = "none"

			children[#children+1] = behaviorDropdown

			behaviorDropdown:SetClass("collapsed", cond(#self.behaviors == 1 and self.behaviors[1].mono, true, false))

			element.children = children
		end,
	}

	resultPanel:FireEventTree("refreshAbility")

	return resultPanel
end

--- The fixed "apply to" choices every behaviour offers, before the ones the
--- game system adds. The Block Editor's "who" slot lists these too.
--- @type DropdownOption[]
ActivatedAbilityBehavior.ApplyToBaseOptions = {
	{
		id = "targets",
		text = "Targets",
	},
	{
		id = "caster",
		text = "Caster",
	},
	{
		id = "caster_and_targets",
		text = "Caster and Targets",
	},
	{
		id = "caster_riders",
		text = "Caster's Riders",
	},
	{
		id = "caster_mount",
		text = "Caster's Mount",
	},
	{
		id = "caster_summoner",
		text = "Caster's Summoner",
	},
	{
		id = "caster_companion",
		text = "Caster's Companion",
	},
	{
		id = "caster_including_squad",
		text = "Caster (including Squad)",
	},
	{
		id = "caster_minions",
		text = "Caster's Minions",
	},
	{
		id = "first_target",
		text = "First Target",
	},
	{
		id = "other_than_first_target",
		text = "Targets Other than First",
	},
	{
		id = "target_proximity",
		text = "Targets and Proximity",
	},
	{
		id = "proximity_only",
		text = "Proximity Only",
	},
    {
        id = "original_targets",
        text = "Original Targets",
    },
    {
        id = "subject",
        text = "Trigger Subject",
    },
	{
		id = "winner_opposed",
		text = "Winner of Opposed Roll",
	},
    {
        id = "none",
        text = "None",
    },
}

function ActivatedAbilityBehavior:ApplyToEditor(parentPanel, list)

	local ability = parentPanel.data.parentAbility
	local behaviors = ability:get_or_add("behaviors", {})

	local firstBehavior = (behaviors ~= nil and behaviors[1] == self) and ability.abilityModification == false

	local dropdownOptions = table.shallow_copy(ActivatedAbilityBehavior.ApplyToBaseOptions)

	for _,applyto in ipairs(GameSystem.ApplyToTargetsList) do
		--roll-group options depend on an earlier roll, so they are hidden on the
		--first behavior. Options with their own resolve function do not, so they
		--are always shown.
		if (((not firstBehavior) or applyto.resolve ~= nil) and (not applyto.deprecated)) or self.applyto == applyto.id then
			dropdownOptions[#dropdownOptions+1] = {
				id = applyto.id,
				text = applyto.text,
			}
		end
	end

	list[#list+1] = gui.Panel{
		classes = "formPanel",
		gui.Label{
			classes = "formLabel",
			text = "Apply To:",
		},
		gui.Dropdown{
			classes = "formDropdown",
			options = dropdownOptions,
			idChosen = self.applyto,
			change = function(element)
				---@cast element Dropdown
				self.applyto = element.idChosen --[[@as string]]
				parentPanel:FireEvent('refreshBehavior')
			end,
		},
	}

	if self:try_get("applyto") == "target_proximity" or self:try_get("applyto") == "proximity_only" then
		list[#list+1] = gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Proximity Range:",
			},
			gui.Input{
				classes = "formInput",
				text = self:try_get("target_proximity_range", "1"),
				width = 300,
				characterLimit = 5,
				change = function(element)
					self.target_proximity_range = element.text
				end,
			},
		}
	end

	if GameSystem.GetApplyToInfo(self:try_get("applyto","")).attack_hit then

		list[#list+1] = gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Description:",
			},
			gui.Input{
				classes = "formInput",
				text = self:try_get("hitDescription", ""),
				width = 600,
				change = function(element)
					self.hitDescription = element.text
				end,
			},
		}

		list[#list+1] = gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Details:",
			},
			gui.Input{
				classes = {"formInput"},
				textAlignment = "topleft",
				multiline = true,
				height = "auto",
				minHeight = 40,
				width = 600,
				text = self:try_get("hitDetails", ""),
				change = function(element)
					self.hitDetails = element.text
				end,
			},
		}

	end
end

function ActivatedAbilityBehavior:AttackTypeEditor(parentPanel, list)

	list[#list+1] = gui.Panel{
		classes = "formPanel",
		gui.Label{
			classes = "formLabel",
			text = "Attack Type:",
		},
		gui.Dropdown{
			classes = "formDropdown",
			options = {"Melee", "Ranged"},
			idChosen = self:try_get('attackType', 'Ranged'),
			change = function(element)
				---@cast element Dropdown
				self.attackType = element.idChosen
			end,
		},
	}
	
	if parentPanel.data.parentAbility.typeName ~= 'Spell' then
		

		list[#list+1] = gui.Check{
			text = "Override hit modifier",
			value = self:try_get("hit", nil) ~= nil,
			change = function(element)
				self.hit = cond(element.value, "5", nil)
				parentPanel:FireEvent('refreshBehavior')
			end,
		}

		list[#list+1] = gui.Panel{
			classes = {"formPanel", cond(not self:has_key("hit"), "collapsed-anim")},
			refreshBehavior = function(element)
				element:SetClass('collapsed-anim', not self:has_key("hit"))
			end,
			gui.Label{
				classes = "formLabel",
				text = "Hit Modifier:",
			},
			gui.GoblinScriptInput{
				classes = "formInput",
				value = self:try_get("hit", ""),
				change = function(element)
					self.hit = element.value
				end,
				documentation = {
					domains = parentPanel.data.parentAbility.domains,
					help = string.format("This GoblinScript is used to determine the hit modifier for this ability."),
					output = "number",
					examples = {
						{
							script = "5",
							text = "The bonus will be 5.",
						},

						{
							script = "Strength Modifier + Proficiency Bonus",
							text = "The bonus will be the creature's Strength Modifier added to its Proficiency Bonus.",
						},
					},
					subject = creature.helpSymbols,
					subjectDescription = "The creature using the ability",
					symbols = ActivatedAbility.helpCasting,
				},
			},
		}

		list[#list+1] = gui.Check{
			text = "Apply Attribute Modifier to Damage",
			value = self:try_get("attrModDamage", false),
			change = function(element)
				self.attrModDamage = cond(element.value, true, nil)
			end,
		}

	end

	if GameSystem.attacksCanHaveWeaponProperties then
		for propertyid,_ in pairs(self:try_get("weaponProperties", {})) do
			local property = WeaponProperty.GetTable()[propertyid]
			if property ~= nil then
				list[#list+1] = gui.Panel{
					flow = "horizontal",
					classes = {"formPanel"},
					gui.Label{
						classes = {"formLabel"},
						text = property.name,
					},
					gui.Button{
						classes = {"deleteButton", "sizeXxs"},
						halign = 'right',
						valign = 'center',
						click = function(element)
							self.weaponProperties[propertyid] = nil
							parentPanel:FireEvent("refreshBehavior")
						end,
					}
				}
			end
		end

		list[#list+1] = gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Properties:",
			},
			gui.Dropdown{
				classes = "formDropdown",
				options = WeaponProperty.DropdownOptions({isWeapon = true}),
				idChosen = nil,
				textOverride = "Add Property...",
				change = function(element)
					---@cast element Dropdown
					self:get_or_add("weaponProperties", {})[element.idChosen] = true
					parentPanel:FireEvent("refreshBehavior")
				end,
			},
		}

	end
end

ActivatedAbilityBehavior.rollName = "Roll"
ActivatedAbilityAttackBehavior.rollName = "Damage"
ActivatedAbilitySetStaminaBehavior.rollName = "Value"

ActivatedAbilityBehavior.rollHelp = "the roll for this ability"
ActivatedAbilityAttackBehavior.rollHelp = "the damage for this ability"
ActivatedAbilityDamageBehavior.rollHelp = "the damage for this ability"
ActivatedAbilityHealBehavior.rollHelp = "the healing for this ability"
ActivatedAbilitySetStaminaBehavior.rollHelp = "the stamina value to set the target to"

function ActivatedAbilityBehavior:FilterEditor(parentPanel, list)

	local helpCasting = DeepCopy(ActivatedAbility.helpCasting)
	helpCasting.target = {
		name = "Target",
		type = "creature",
		desc = "The creature that we are considering whether it should be affected by this behavior.",
		examples = {
			"Target.Hitpoints < 20",
		},
	}

	list[#list+1] = gui.Panel{
		classes = "formPanel",
		gui.Label{
			classes = "formLabel",
			text = "Apply To Filter:",
		},

		gui.GoblinScriptInput{
			classes = "formInput",
			value = self.filterTarget,
			change = function(element)
				self.filterTarget = element.value
			end,

			documentation = {
				domains = parentPanel.data.parentAbility.domains,
				help = string.format("This GoblinScript is used to determine if this %s behavior should apply to a target. The script will be run for every target, and the behavior will only affect targets if the script results in a true value.", self.summary),
				output = "boolean",
				examples = {
					{
						script = "target.CR <= 1",
						text = "Only creatures with a Challenge Rating of 1 or less will be affected.",
					},
					{
						script = "target.Wisdom < Wisdom",
						text = "Only creatures with a Wisdom score lower than the caster's Wisdom score will be affected.",
					},
				},
				subject = creature.helpSymbols,
				subjectDescription = "The creature targeted by the spell",

				symbols = ActivatedAbility.CatHelpSymbols(helpCasting, {
					caster = {
						name = "Caster",
						type = "creature",
						desc = "The caster of this spell.",
					},
					target = {
						name = "Target",
						type = "creature",
						desc = "The target of this spell. This is the same as the subject of this GoblinScript.",
					},
				}),
			},

		},

	}

end

function ActivatedAbilityBehavior:ModifiersEditor(parentPanel, list)

	local contentPanel

	local Refresh
	Refresh = function()
		local children = {}

		for j,mod in ipairs(self.modifiers) do

			local behaviorPanel = gui.Panel{
				classes = {'behavior-panel'},

				create = function(element)
					local typeInfo = CharacterModifier.TypeInfo[mod.behavior] or {}
					local createEditor = typeInfo.createEditor
					if createEditor ~= nil then
						createEditor(mod, element)
					end
				end,

				refreshModifier = function(element)
					contentPanel:FireEventTree("modifiersChanged")
				end,
			}

			children[#children+1] = gui.Panel{
				classes = {'modifierEditorPanel'},
				gui.Label{
					classes = {'modifierHeadingLabel'},
					text = CharacterModifier.TypesById[mod.behavior].text,
					gui.Button{
						classes = {"deleteButton", "sizeXxs", cond(mod:try_get("deletable") == false, "hidden")},
						floating = true,
						halign = 'right',
						valign = 'center',
						click = function(element)
							table.remove(self.modifiers, j)
							Refresh()
						end,
					}
				},

				behaviorPanel,
			}
		end

		contentPanel.children = children
	end

	contentPanel = gui.Panel{
		width = "100%",
		height = "auto",
		flow = "vertical",
		styles = CharacterFeature.ModifierStyles,
	}

	Refresh()

	list[#list+1] = contentPanel


	local options = DeepCopy(CharacterModifier.Types)
	options[1].text = 'Add Modifier...'
	list[#list+1] = gui.Dropdown{
		selfStyle = {
			height = 30,
			width = 260,
			fontSize = 16,
			halign = "left",
		},

		dropdownHeight = 240,

		options = options,
		idChosen = 'none',

		change = function(element)
			if element.idChosen ~= 'none' then
				local domains = nil
				--if self:has_key("domains") then
				--	domains = DeepCopy(self.domains)
				--end
				local modifier = CharacterModifier.new{
					guid = dmhub.GenerateGuid(),
					sourceguid = parentPanel.data.parentAbility:try_get("guid"),
					name = parentPanel.data.parentAbility.name,
					source = "Ability Modifier",
					description = parentPanel.data.parentAbility.description,
					behavior = element.idChosen,
					domains = parentPanel.data.parentAbility.domains,
				}
				local typeInfo = CharacterModifier.TypeInfo[modifier.behavior] or {}
				if typeInfo.init then
					--initialize our new behavior type.
					typeInfo.init(modifier)
				end

				self.modifiers[#self.modifiers+1] = modifier

				element.idChosen = "none"

				Refresh()
			end
		end
	}
	
end

function ActivatedAbilityBehavior:RollEditor(parentPanel, list)

	local helpCasting = DeepCopy(ActivatedAbility.helpCasting)
	if self.summary == "Damage" then
		helpCasting.target = {
			name = "Target",
			type = "creature",
			desc = "The creature targeted with damage.\n\n<color=#ffaaaa><i>This field is only available for abilities that target a single target or have separate damage roll for each target enabled.</i></color>",
			examples = {
				"1d8 when Target.Hitpoints = Target.Maximum Hitpoints else 1d12",
			},
		}
	elseif self.summary == "Heal" then
		helpCasting.target = {
			name = "Target",
			type = "creature",
			desc = "The creature targeted with healing.\n\n<color=#ffaaaa><i>This field is only available for abilities that target a single target.</i></color>",
			examples = {
				"1d8 when Target.Hitpoints = Target.Maximum Hitpoints else 1d12",
			},
		}
	end


	list[#list+1] = gui.Panel{
		classes = "formPanel",
		gui.Label{
			classes = "formLabel",
			text = self.rollName .. ":",
		},
		gui.GoblinScriptInput{
			classes = "formInput",
			value = self.roll,
			change = function(element)
				self.roll = element.value
			end,

			displayTypes = {
				{
					id = "level",
					text = "Table by Character Level",
					value = GoblinScriptTable.new{
						id = "level",
						field = "Level",
						valueLabel = self.rollName,
						entries = {
							{
								threshold = 1,
								script = "",
							},
						},
					}
				},
				{
					id = "upcast",
					text = "Table by Higher Level Spell Slot",
					value = GoblinScriptTable.new{
						id = "upcast",
						field = "Upcast",
						baseLabel = "Base",
						upcastStyle = true,
						entries = {
							{
								threshold = 0,
								script = "",
							},
							{
								threshold = 1,
								script = "",
							},
						},
					}
				}

			},

			documentation = {
				domains = parentPanel.data.parentAbility.domains,
				help = string.format("This GoblinScript is used to determine %s.", self.rollHelp),
				output = "roll",
				examples = {
					{
						script = "2d6",
						text = "2d6 will be rolled.",
					},
					{
						script = "5d8 + upcast d8",
						text = "5d8 will be rolled, with an additional d8 rolled for every level the spell slot used for this spell is above the spell's level.",
					},
					{
						script = "4d6 when level < 5 else 6d6 when level < 12 else 8d6",
						text = "4d6 will be rolled if the creature using this ability is a level lower than 5, 6d6 if its level is 5-11, otherwise 8d6 will be rolled.",
					},
				},
				subject = creature.helpSymbols,
				subjectDescription = "The creature using the ability",
				symbols = helpCasting,
			},

		},
	}

end

function ActivatedAbilityBehavior:SeparateRollsEditor(parentPanel, list)
	list[#list+1] = gui.Check{
		text = "Separate roll for each target",
		halign = "left",
		value = self:try_get('separateRolls'),
		change = function(element)
			self.separateRolls = cond(element.value, true, nil)
		end,
		refreshBehavior = function(element)
			--local numTargets = parentPanel.data.parentAbility.numTargets
			--element:SetClass('collapsed-anim', numTargets == '0' or numTargets == '1' or numTargets == 1)
		end,
	}
end

function ActivatedAbilityBehavior:OngoingEffectEditor(parentPanel, list, options)
	options = options or {}

	local duration = self:try_get("duration")
	local idChosen = 'rounds'
	if duration == "momentary" then
		idChosen = 'momentary'
	elseif duration == "save_ends" then
		idChosen = "save_ends"
	elseif duration == "eoe_or_dying" then
		idChosen = "eoe_or_dying"
	elseif duration == "eoe" then
		idChosen = "eoe"
	elseif duration == 0 then
		idChosen = 'turn'
	elseif duration == 'end_of_next_turn' or duration == 'until_rest' or duration == 'until_long_rest' or duration == 'endround' or duration =='endnextround' or duration == 'eoe' or duration == 'end_of_any_turn' then
		idChosen = duration
	elseif not duration then
		idChosen = 'indefinite'
	elseif self.durationUntilEndOfTurn then
		idChosen = 'rounds_end_turn'
	end

	if self:try_get("dc", "none") ~= "none" then
		list[#list+1] = gui.Check{
			text = "Repeat save each round",
			value = self.repeatSave,
			halign = "left",
			change = function(element)
				self.repeatSave = element.value
				parentPanel:FireEvent('refreshBehavior')
			end,
		}
	end

	local optionsSkills = {
		{
			id = 'none',
			text = 'None',
		},
	}

	for i,skill in ipairs(Skill.skillsDropdownOptions) do
		optionsSkills[#optionsSkills+1] = {
			id = skill.id,
			text = skill.text,
		}
	end

	list[#list+1] = gui.Panel{
		classes = "formPanel",
		gui.Label{
			classes = "formLabel",
			text = "Duration:",
		},
		gui.Dropdown{
			classes = "formDropdown",
			width = 240,
			options = CharacterOngoingEffect.durationOptions,
			idChosen = idChosen,
			change = function(element)
				---@cast element Dropdown
				if element.idChosen == 'turn' then
					self.duration = 0
				elseif element.idChosen == 'rounds' or element.idChosen == 'rounds_end_turn' then
					self.duration = tonumber(self:try_get('duration', '1')) or 1
					if self.duration <= 0 then
						self.duration = 1
					end
					self.durationUntilEndOfTurn = (element.idChosen == 'rounds_end_turn')
				elseif element.idChosen == 'momentary' then
					self.duration = "momentary"
				elseif element.idChosen == 'end_of_next_turn' or element.idChosen == 'until_rest' or element.idChosen == 'until_long_rest' or element.idChosen == 'endround' or element.idChosen == 'save_ends' or element.idChosen == "eoe_or_dying" or element.idChosen == "eoe" or element.idChosen == 'endnextround' or element.idChosen == 'eoe' or element.idChosen == 'end_of_any_turn' then
					self.duration = element.idChosen --[[@as string]]
				else
					self.duration = nil
				end
				parentPanel:FireEvent('refreshBehavior')
			end
		},
	}

	if idChosen == 'rounds' or idChosen == 'rounds_end_turn' then
		list[#list+1] = gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "",
			},
			gui.Input{
				classes = "formInput",
				text = tostring(self.duration),
				events = {
					change = function(element)
						self.duration = math.floor(tonumber(element.text) or 1)
					end
				}
			},
		}
	end

	if self.stacks ~= false then
		list[#list+1] = gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Stacks:",
			},
			gui.GoblinScriptInput{
				value = self.stacks,
				change = function(element)
					self.stacks = element.value
				end,

				documentation = {
					domains = parentPanel.data.parentAbility.domains,
					help = string.format("This GoblinScript is used to determine the number of stacks of the ongoing effect to apply."),
					output = "number",
					examples = {
						{
							script = "1",
							text = "1 stack will be applied. Using a simple number is a common use of this script.",
						},
						{
							script = "2 + upcast",
							text = "2 stacks will be applied, and an additional stack will be applied for every level the spell slot used for this spell is above the spell's level.",
						},
					},
					subject = creature.helpSymbols,
					subjectDescription = "The creature using the ability",
					symbols = ActivatedAbility.helpCasting,
				},
			},
		}
	end

	local ongoingEffectsChoices = {}
	if not self:has_key("ongoingEffect") then
		ongoingEffectsChoices[#ongoingEffectsChoices+1] = {
			id = "none",
			text = "Custom Effect",
		}
	end

	local ongoingEffectTable = dmhub.GetTable("characterOngoingEffects") or {}
	for k,effect in pairs(ongoingEffectTable) do
		if not effect:try_get("hidden") then
			ongoingEffectsChoices[#ongoingEffectsChoices+1] = {
				id = k,
				text = effect.name,
			}
		end
	end

	table.sort(ongoingEffectsChoices, function(a,b) return a.text < b.text end)
	table.insert(ongoingEffectsChoices, 1, {id = "formula", text = "From a Formula..."})

	local editEffectButton = nil

	if self:try_get("ongoingEffectSource", "specific") ~= "formula" and
		((not self:try_get("ongoingEffect")) or (self.ongoingEffect == self:try_get("ongoingEffectCustom")) or (not self:has_key("ongoingEffectCustom"))) then
		editEffectButton = gui.Button{
			width = 120,
			height = 28,
			halign = "left",
			text = "Edit Effect",
			fontSize = 16,
			click = function(element)
				local ongoingEffectTable = dmhub.GetTable("characterOngoingEffects") or {}
				if not self:try_get("ongoingEffect") or ongoingEffectTable[self.ongoingEffect] == nil then
					local ongoingEffect = CharacterOngoingEffect.Create()
					ongoingEffect.custom = true --marks this as attached to an ability. Maybe don't show as a general effect?
					if options.transform then
						ongoingEffect.name = "Transformation"
						ongoingEffect.transformation = true
						ongoingEffect.modifiers = {
							DeepCopy(CharacterModifier.StandardModifiers.TransformIntoBeast)
						}
						ongoingEffect.modifiers[1].deletable = false
					elseif options.disguise then
						ongoingEffect.name = "Disguise"
						ongoingEffect.modifiers = {
							DeepCopy(CharacterModifier.StandardModifiers.Disguised)
						}
						ongoingEffect.modifiers[1].guid = dmhub.GenerateGuid()
						ongoingEffect.modifiers[1].deletable = false
					end

					self.ongoingEffect = dmhub.SetAndUploadTableItem("characterOngoingEffects", ongoingEffect)
					self.ongoingEffectCustom = self.ongoingEffect
				end

				element.root:AddChild(CharacterOngoingEffect.CreateOngoingEffectEditorDialog{
					ongoingEffectid = self.ongoingEffect
				})
			end,
		}
	end

	list[#list+1] = gui.Panel{
		classes = {"formPanel", "formPanel-inline"},
		gui.Label{
			classes = "formLabel",
			text = "Ongoing Effect:",
		},

		gui.Dropdown{
			classes = "formDropdown",
			options = ongoingEffectsChoices,
			hasSearch = true,
			idChosen = (self:try_get("ongoingEffectSource", "specific") == "formula") and "formula" or self:try_get("ongoingEffect", "none"),
			change = function(element)
				---@cast element Dropdown
				if element.idChosen == "formula" then
					self.ongoingEffectSource = "formula"
					parentPanel:FireEvent('refreshBehavior')
				elseif element.idChosen ~= "none" then
					self.ongoingEffectSource = "specific"
					self.ongoingEffect = element.idChosen
					if not self:has_key("ongoingEffectCustom") then
						self.ongoingEffectCustom = false
					end
					parentPanel:FireEvent('refreshBehavior')
				end
			end,
		},

		editEffectButton
	}

	if self:try_get("ongoingEffectSource", "specific") == "formula" then
		list[#list+1] = gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Formula:",
			},
			gui.GoblinScriptInput{
				value = self:try_get("ongoingEffectFormula", ""),
				change = function(element)
					self.ongoingEffectFormula = element.value
				end,
				documentation = {
					domains = parentPanel.data.parentAbility.domains,
					help = "GoblinScript formula that returns an ongoing effect ID or a table of ongoing effect IDs to apply. Use Cast.OngoingEffectsPurgedChosen to apply effects the player chose to purge earlier in this cast.",
					output = "table",
					examples = {
						{
							script = "Cast.OngoingEffectsPurgedChosen",
							text = "Apply all ongoing effects the player chose to purge during this cast.",
						},
					},
					subject = creature.helpSymbols,
					subjectDescription = "The creature casting the ability.",
					symbols = ActivatedAbility.helpCasting,
				},
			},
		}
		list[#list+1] = gui.Check{
			text = "Inherit Duration",
			value = self:try_get("inheritDuration", false),
			change = function(element)
				self.inheritDuration = element.value
				parentPanel:FireEvent('refreshBehavior')
			end,
		}
	end

    local ongoingEffect = dmhub.GetTable("characterOngoingEffects")[self:try_get("ongoingEffect", "none")]

    if ongoingEffect ~= nil and ongoingEffect.casterTracking == "set" then
	    local helpCasting = DeepCopy(ActivatedAbility.helpCasting)
        list[#list+1] = gui.Panel{
            classes = "formPanel",
            gui.Label{
                classes = "formLabel",
                text = "Caster ID:",
            },

            gui.GoblinScriptInput{
                value = self:try_get("casteridFormula", ""),
                change = function(element)
                    self.casteridFormula = element.value
                end,

                documentation = {
                    domains = parentPanel.data.parentAbility.domains,
                    help = string.format("This GoblinScript is used to determine the creature who will be considered to have inflicted the ongoing effect."),
                    output = "number",
                    examples = {
                        {
                            script = "target.id",
                            text = "The target will be considered to have inflicted the ongoing effect.",
                        },
                    },
                    subject = creature.helpSymbols,
                    subjectDescription = "The caster is the subject of this GoblinScript.",
                    symbols = helpCasting,
                },
            }
        }
    end
end

function ActivatedAbilityBehavior:DamageTypeEditor(parentPanel, list)

	list[#list+1] = gui.Panel{
		classes = "formPanel",
		gui.Label{
			classes = "formLabel",
			text = "Damage Type:",
		},
		gui.Dropdown{
			classes = "formDropdown",
			options = rules.damageTypesAvailable,
			idChosen = self.damageType,
			change = function(element)
				---@cast element Dropdown
				self.damageType = element.idChosen --[[@as string]]
			end,
		},
	}
	
end

function ActivatedAbilityBehavior:AttackTriggeredAbilityEditor(parentPanel, list)

	list[#list+1] = gui.Check{
		text = "Trigger effect on hit",
		value = self:has_key("attackTriggeredAbility"),
		halign = "left",
		change = function(element)
			if element.value == false then
				self.attackTriggeredAbility = nil
			else
				self.attackTriggeredAbility = AttackTriggeredAbility.Create()
			end
			parentPanel:FireEvent('refreshBehavior')
		end,
	}

	if self:has_key("attackTriggeredAbility") then
		list[#list+1] = gui.Button{
			width = 160,
			height = 32,
			halign = "left",
			text = "Edit Effect",
			fontSize = 20,
			click = function(element)
				element.root:AddChild(self.attackTriggeredAbility:ShowEditActivatedAbilityDialog{})
			end,
		}
	end
	
end

function ActivatedAbilityBehavior:AuraEditor(parentPanel, list)

	list[#list+1] = gui.Panel{
		classes = "formPanel",
		gui.Label{
			classes = "formLabel",
			text = "Duration:",
		},
		gui.Dropdown{
			classes = "formDropdown",
			options = ActivatedAbilityAuraBehavior.durationOptions,
			idChosen = self.duration,
			change = function(element)
				---@cast element Dropdown
				self.duration = element.idChosen --[[@as string]]
				parentPanel:FireEvent('refreshBehavior')
			end,
		},
	}

    list[#list+1] = gui.Panel{
        classes = "formPanel",
        gui.Label{
            classes = "formLabel",
            text = "Grow:",
        },
        gui.Input{
            classes = "formInput",
            text = self:try_get("grow", 0),
            events = {
                change = function(element)
                    self.grow = tonumber(element.text) or 0
                end
            }
        },
    }

    list[#list+1] = gui.Check{
        text = "Destroy on Death",
        value = not self:try_get("aliveafterdeath", false),
        change = function(element)
            self.aliveafterdeath = not element.value
			parentPanel:FireEvent('refreshBehavior')
        end,
    }

    list[#list+1] = gui.Check{
        text = "Replace Previous Cast",
        value = self:try_get("replacePrevious", false),
        change = function(element)
            self.replacePrevious = element.value
			parentPanel:FireEvent('refreshBehavior')
        end,
    }

    list[#list+1] = gui.Check{
        text = "One Aura per Targeted Square",
        value = self:try_get("perTargetSquare", false),
        change = function(element)
            self.perTargetSquare = element.value
			parentPanel:FireEvent('refreshBehavior')
        end,
    }

	list[#list+1] = gui.Button{
		width = 160,
		height = 32,
		halign = "left",
		text = "Edit Aura",
		fontSize = 20,
		click = function(element)
			if not self:has_key("aura") then
				self.aura = Aura.Create{}
			end
			element.root:AddChild(self.aura:ShowEditDialog{})
		end,
	}
end

function ActivatedAbilityBehavior:MomentaryEffectEditor(parentPanel, list)

	list[#list+1] = gui.Panel{
		classes = {"formPanel"},
		gui.Label{
			classes = {"formLabel"},
			text = "Effect Name:",
		},

		gui.Input{
			classes = "formInput",
			text = tostring(self.momentaryEffect:try_get("name", "")),
			events = {
				change = function(element)
					self.momentaryEffect.name = element.text

					--make sure any modifiers also get the name
					for i,mod in ipairs(self.momentaryEffect.modifiers) do
						mod.name = element.text
					end
				end
			}
		},
	}

	list[#list+1] = gui.Panel{
		classes = {"formPanel"},
		gui.Label{
			classes = {"formLabel"},
			text = "Description:",
		},

		gui.Input{
			classes = "formInput",
			text = tostring(self.momentaryEffect:try_get("description", "")),
			events = {
				change = function(element)
					self.momentaryEffect.description = element.text

					--make sure any modifiers also get the description
					for i,mod in ipairs(self.momentaryEffect.modifiers) do
						mod.description = element.text
					end
				end
			}
		},
	}

    list[#list+1] = gui.Check{
        text = "Apply Instantly at Start",
        value = self.instant,
        change = function(element)
            self.instant = element.value
        end,
    }

	list[#list+1] = gui.Panel{
		classes = {"formPanel"},
		gui.Label{
			classes = {"formLabel"},
			text = "Linger Time:",
		},

		gui.Input{
			classes = "formInput",
			text = tostring(self:try_get("lingerTime", 0)),
			events = {
				change = function(element)
					self.lingerTime = tonumber(element.text) or 0
				end
			}
		},
	}

	list[#list+1] = self.momentaryEffect:EditorPanel{collapseDescription = true, noscroll = true}
end

function ActivatedAbilityBehavior:ForcedMovementEditor(parentPanel, list)
	local helpCasting = DeepCopy(ActivatedAbility.helpCasting)
	helpCasting.target = {
		name = "Target",
		type = "creature",
		desc = "The creature being targeted by this ability.",
		examples = {
			"10 when Target.Size <= 2 else 5",
		},
	}

	list[#list+1] = gui.Panel{
		classes = "formPanel",
		gui.Label{
			classes = "formLabel",
			text = "Movement Type:",
		},
		gui.Dropdown{
			classes = "formDropdown",
			options = ActivatedAbilityForcedMovementBehavior.moveTypeOptions,
			idChosen = self.moveType,
			change = function(element)
				---@cast element Dropdown
				self.moveType = element.idChosen

				parentPanel:FireEvent('refreshBehavior')
			end,
		},
	}

	
	list[#list+1] = gui.Panel{
		classes = "formPanel",
		gui.Label{
			classes = "formLabel",
			text = "Distance:",
		},
		gui.GoblinScriptInput{
			value = self.distance,
			change = function(element)
				self.distance = element.value
			end,

			documentation = {
				domains = parentPanel.data.parentAbility.domains,
				help = string.format("This GoblinScript is used to determine the distance this ability moves its targets, in feet"),
				output = "number",
				examples = {
					{
						script = "20",
						text = "Targets will be moved 20 feet by this ability",
					},
					{
						script = "20 when Target.Size < Size else 10",
						text = "Targets smaller than the creature using the ability will be moved 20 feet, other creatures will be moved 10 feet.",
					},
				},
				subject = creature.helpSymbols,
				subjectDescription = "The creature casting the ability is the main subject.",
				symbols = helpCasting,
			},

		},
	}

	list[#list+1] = gui.Panel{
		classes = "formPanel",
		gui.Label{
			classes = "formLabel",
			text = "Prompt Text:",
		},
		gui.Input{
			classes = "formInput",
			text = self:try_get("promptText", ""),
			placeholderText = "You may pull the target 4 squares",
			change = function(element)
				self.promptText = element.text
			end,
		},
	}
end

--'half'/'none'
ActivatedAbilityBehavior.dcsuccess = 'half'

function ActivatedAbilityBehavior:DCEditor(parentPanel, list)

	local options = {
		{
			id = 'none',
			text = 'None',
		},
		{
			id = 'multi',
			text = 'Multiple',
		},
	}

	for i,saveInfo in ipairs(creature.savingThrowDropdownOptions) do
		options[#options+1] = saveInfo
	end

	local idChosen = self:try_get('dc', 'none')
	if type(idChosen) == "table" then
		idChosen = 'multi'
	end

end

function ActivatedAbilityBehavior:TemporaryHitpointsEditor(parentPanel, list)
	list[#list+1] = gui.Check{
		text = "Gain Temporary Stamina",
		value = self.hasTemporaryHitpoints,
		change = function(element)
			self.hasTemporaryHitpoints = element.value
			element.root:FireEventTree("refreshTemporaryHitpoints")
		end,
	}

	list[#list+1] = gui.Panel{
		classes = {"formPanel", cond(self.hasTemporaryHitpoints, nil, "collapsed-anim")},
		refreshTemporaryHitpoints = function(element)
			element:SetClass("collapsed-anim", not self.hasTemporaryHitpoints)
		end,
		gui.Label{
			classes = "formLabel",
			text = "Temporary Stamina:",
		},
		gui.GoblinScriptInput{
			classes = "formInput",
			value = self.temporaryHitpoints,
			change = function(element)
				self.temporaryHitpoints = element.value
			end,

			documentation = {
				domains = parentPanel.data.parentAbility.domains,
				help = "This GoblinScript is used to determined the amount of temporary stamina granted by an <color=#00FFFF><link=ability>ability</link></color>.",
				output = "number",
				examples = {
					{
						script = "5",
						text = "Make the ability grant 5 temporary stamina.",
					},
				},
				subject = creature.helpSymbols,
				subjectDescription = "The creature using the ability",
			},
		},
	}
end

function ActivatedAbilityAugmentedAbilityBehavior.AbilityModifierEditor(self, parentPanel, list)
	local element = gui.Panel{
		x = 20,
		width = "auto",
		height = "auto",
		flow = "vertical",
	}

	local typeInfo = CharacterModifier.TypeInfo[self.modifier.behavior] or {}
	local createEditor = typeInfo.createEditor
	if createEditor ~= nil then
		createEditor(self.modifier, element)
	end

	list[#list+1] = element
end

function ActivatedAbilityCastSpellBehavior.AbilityModifierEditor(self, parentPanel, list)

	list[#list+1] = gui.Panel{
		width = "auto",
		height = "auto",
		flow = "vertical",

		create = function(element)
			element:FireEvent("refreshCastSpell")
		end,
		refreshCastSpell = function(element)
			local children = {}

			for k,v in pairs(self.spells) do
				local name = dmhub.GetTable(Spell.tableName)[k].name
				local panel = gui.Panel{
					data = {
						ord = name
					},
					width = 240,
					height = 22,
					flow = "horizontal",
					gui.Label{
						classes = {"formLabel"},
						width = 200,
						text = name,
					},
					gui.Button{
						classes = {"deleteButton", "sizeXxs"},
						click = function(element)
							self.spells[k] = nil
							parentPanel:FireEventTree("refreshCastSpell")
						end,
					},
				}

				children[#children+1] = panel
			end

			table.sort(children, function(a,b) return a.data.ord < b.data.ord end)

			element.children = children
		end,
	}

	local options = {}
	for k,v in pairs(dmhub.GetTable(Spell.tableName) or {}) do
		options[#options+1] = {
			id = k,
			text = v.name,
		}
	end

	table.sort(options, function(a,b) return a.text < b.text end)

	list[#list+1] = gui.Dropdown{
		hasSearch = true,
		options = options,
		idChosen = nil,
		textOverride = "Add Spell...",
		change = function(element)
			self.spells[element.idChosen] = true
			element.idChosen = nil
			parentPanel:FireEventTree("refreshCastSpell")
		end,
	}

	-- Reused on purpose: a cast-spell behavior carries the same `modifier` field the editor reads.
	ActivatedAbilityAugmentedAbilityBehavior.AbilityModifierEditor(self --[[@as ActivatedAbilityAugmentedAbilityBehavior]], parentPanel, list)
end

function ActivatedAbilityBehavior:CheckTypeEditor(parentPanel, title, attributeName, list)

	local attributes = self:get_or_add(attributeName, {})
	local attrSet = {}
	for i,attr in ipairs(attributes) do
		attrSet[attr] = true
	end

	local options = {
		{
			id = "none",
			text = "Add Roll Option...",
		}
	}


	for i,attrid in ipairs(creature.attributeIds) do
		if not attrSet[attrid] then
			options[#options+1] = {
				id = attrid,
				text = creature.attributesInfo[attrid].description,
			}
		end
	end

	for i,skillInfo in ipairs(Skill.SkillsInfo) do
		if not attrSet[skillInfo.id] then
			options[#options+1] = {
				id = skillInfo.id,
				text = string.format("%s (%s)", skillInfo.name, creature.attributesInfo[skillInfo.attribute].description),
			}
		end
	end

	for i,attr in ipairs(attributes) do
		local deleteItem = nil

		if #attributes > 1 then
			deleteItem = gui.Button{
				classes = {"deleteButton", "sizeXxs"},
				halign = "right",
				click = function(element)
					table.remove(attributes, i)
					parentPanel:FireEvent('refreshBehavior')
				end,
			}
		end

		local name = ActivatedAbilityContestedAttackBehavior.CheckNameFromId(attr)
		local attributeOptions = DeepCopy(options)
		attributeOptions[1].text = name

		list[#list+1] = gui.Panel{
			classes = {"formPanel"},
			gui.Label{
				classes = "formLabel",
				text = title,
			},

			gui.Dropdown{
				classes = "formDropdown",
				options = attributeOptions,
				idChosen = "none",
				change = function(element)
					---@cast element Dropdown
					if element.idChosen ~= "none" then
						attributes[i] = element.idChosen
					end
					parentPanel:FireEvent('refreshBehavior')
				end,
			},

			deleteItem,
		}
	end

	list[#list+1] = gui.Panel{
		classes = "formPanel",
		gui.Dropdown{
			classes = "formDropdown",
			options = options,
			idChosen = "none",
			change = function(element)
				---@cast element Dropdown
				if element.idChosen ~= "none" then
					attributes[#attributes+1] = element.idChosen
				end
				parentPanel:FireEvent('refreshBehavior')
			end
		},
	}

end

local g_modalPanelStyles = {
    gui.Style{
        selectors = {"label"},

        borderWidth = 2,
        halign = "left",
        bgimage = true,
        borderColor = Styles.backgroundColor,
        bgcolor = Styles.backgroundColor,
        bold = true,
        color = Styles.textColor,
        width = "auto",
        height = "auto",
        fontSize = 16,
        textAlignment = "left",
        hpad = 12,
        vpad = 4,
    },
    gui.Style{
        selectors = {"label", "selected"},
        color = "#000000AA",
        bgcolor = Styles.textColor,
        transitionTime = 0.2,
    },
    gui.Style{
        selectors = {"label", "selected", "disabled"},
        bgcolor = "@danger",
    },
    gui.Style{
        selectors = {"label", "hover"},
        brightness = 1.5,
        borderColor = Styles.textColor,
        transitionTime = 0.2,
    },
}

function ActivatedAbilityBehavior:CreateEditor(parentAbility, options)
	local resultPanel

    local modalPanel = gui.Panel{
        styles = g_modalPanelStyles,
        classes = {"collapsed"},
        data = {
            shown = false,
            modeList = nil,
            modesSelected = nil,
        },

        width = "100%",
        height = "auto",
        flow = "horizontal",
        wrap = true,

        calculateModal = function(element)
            if element.data.shown == parentAbility.multipleModes and (element.data.shown == false or (dmhub.DeepEqual(element.data.modeList, parentAbility:try_get("modeList", {})) and dmhub.DeepEqual(element.data.modesSelected, self:try_get("modesSelected", {})))) then
                return
            end
            
            element.data.shown = parentAbility.multipleModes

            element:SetClass("collapsed", not parentAbility.multipleModes)

            if not parentAbility.multipleModes then
                return
            end

            element.data.modesSelected = DeepCopy(self:try_get("modesSelected", {}))
            element.data.modeList = DeepCopy(parentAbility:try_get("modeList", {}))

            local children = {}

            children[#children+1] = gui.Label{
                text = "All Modes",
                classes = {cond(#self:try_get("modesSelected", {}) == 0, "selected")},
                press = function(element)
                    self.modesSelected = nil
                    element.parent:FireEvent("calculateModal")
                end,
            }

            children[#children+1] = gui.Label{
                text = "Disabled",
                classes = {"disabled", cond(table.contains(self:try_get("modesSelected", {}), -1), "selected")},
                press = function(element)
                    self.modesSelected = {-1}
                    element.parent:FireEvent("calculateModal")
                end,
            }

            for i,mode in ipairs(parentAbility.modeList) do
                children[#children+1] = gui.Label{
                    text = mode.text,
                    classes = {cond(table.contains(self:try_get("modesSelected", {}), i), "selected")},
                    press = function(element)
                        if not self:has_key("modesSelected") then
                            self.modesSelected = {}
                        end

                        table.remove_value(self.modesSelected, -1)
                        if table.contains(self.modesSelected, i) then
                            table.remove_value(self.modesSelected, i)
                        else
                            self.modesSelected[#self.modesSelected+1] = i
                        end

                        element.parent:FireEvent("calculateModal")
                    end,
                }
            end

            element.children = children

        end,
    }

    modalPanel:FireEvent("calculateModal")

    local m_tierCache = nil

    local tierPanel = gui.Panel{
        styles = g_modalPanelStyles,
        classes = {"collapsed"},
        data = {
            shown = false,
        },

        width = "100%",
        height = "auto",
        flow = "horizontal",
        wrap = true,

        calculateTier = function(element)

            for i,behavior in ipairs(parentAbility.behaviors) do
                if behavior == self then
                    element:SetClass("collapsed", true)
                    return
                end

                if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                    break
                end
            end

            element:SetClass("collapsed", false)

            local tierInfo = {tiersSelected = self:try_get("tiersSelected")}
            if dmhub.DeepEqual(tierInfo, m_tierCache) then
                return
            end

            m_tierCache = DeepCopy(tierInfo)

            local children = {}

            children[#children+1] = gui.Label{
                text = "All Tiers",
                classes = {cond(#self:try_get("tiersSelected", {}) == 0, "selected")},
                press = function(element)
                    self.tiersSelected = nil
                    element.parent:FireEvent("calculateTier")
                end,
            }

            children[#children+1] = gui.Label{
                text = "Disabled",
                classes = {"disabled", cond(table.contains(self:try_get("tiersSelected", {}), -1), "selected")},
                press = function(element)
                    self.tiersSelected = {-1}
                    element.parent:FireEvent("calculateTier")
                end,
            }

            for i=1,3 do
                children[#children+1] = gui.Label{
                    text = "Tier " .. i,
                    classes = {cond(table.contains(self:try_get("tiersSelected", {}), i), "selected")},
                    press = function(element)
                        if not self:has_key("tiersSelected") then
                            self.tiersSelected = {}
                        end

                        table.remove_value(self.tiersSelected, -1)
                        if table.contains(self.tiersSelected, i) then
                            table.remove_value(self.tiersSelected, i)
                        else
                            self.tiersSelected[#self.tiersSelected+1] = i
                        end

                        element.parent:FireEvent("calculateTier")
                    end,
                }
            end

            element.children = children

        end,
    }

    tierPanel:FireEvent("calculateTier")


    local m_strainCache = nil

    local strainPanel = gui.Panel{
        styles = g_modalPanelStyles,
        classes = {"collapsed"},
        data = {
            shown = false,
        },

        width = "100%",
        height = "auto",
        flow = "horizontal",
        wrap = true,

        calculateStrain = function(element)
            local hasStrain = parentAbility:IsStrain()

            if not hasStrain then
                element:SetClass("collapsed", true)
                return
            end

            element:SetClass("collapsed", false)

            local strainInfo = {strainSelection = self:try_get("strainSelection")}
            if dmhub.DeepEqual(strainInfo, m_strainCache) then
                return
            end

            m_strainCache = DeepCopy(strainInfo)

            local children = {}

            children[#children+1] = gui.Label{
                text = "Always",
                classes = {cond(self:try_get("strainSelection") == nil, "selected")},
                press = function(element)
                    self.strainSelection = nil
                    element.parent:FireEvent("calculateStrain")
                end,
            }

            children[#children+1] = gui.Label{
                text = "Unstrained",
                classes = {cond(self:try_get("strainSelection") == "unstrained", "selected")},
                press = function(element)
                    self.strainSelection = "unstrained"
                    element.parent:FireEvent("calculateStrain")
                end,
            }

            children[#children+1] = gui.Label{
                text = "Strained",
                classes = {cond(self:try_get("strainSelection") == "strained", "selected")},
                press = function(element)
                    self.strainSelection = "strained"
                    element.parent:FireEvent("calculateStrain")
                end,
            }

            element.children = children
        end,
    }

    strainPanel:FireEvent("calculateStrain")


	local headerPanel = gui.Panel{
		flow = "horizontal",
		height = 20,
		width = "90%",
		halign = "left",

        thinkTime = 0.2,
        think = function(element)
            modalPanel:FireEvent("calculateModal")
            tierPanel:FireEvent("calculateTier")
            strainPanel:FireEvent("calculateStrain")
        end,

		gui.Label{
			fontSize = 18,
			bold = true,
			text = self.summary,
			width = "auto",
			height = "auto",
			halign = "left",
			rightClick = function(element)

				local entries = {
					{
						text = "Copy Behavior...",
						click = function()
                            element.popup = nil
							dmhub.CopyToInternalClipboard(self)
							resultPanel:FireEventTree("refreshAbility")
						end,
					}
				}

				if options.moveup then
					table.insert(entries, {
						text = "Move Up",
						click = function()
                            element.popup = nil
							options.moveup(self)
						end,
					})
				end

				if options.movedown then
					table.insert(entries, {
						text = "Move Down",
						click = function()
                            element.popup = nil
							options.movedown(self)
						end,
					})
				end
				element.popup = gui.ContextMenu{
					entries = entries,
				}

			end,
		},
		gui.Button{
			classes = {"deleteButton", "sizeXxs"},
			halign = "right",
			click = function(element)
				resultPanel:FireEvent("delete")
			end,
		},
	}


	local args = {
		flow = "vertical",
		height = "auto",
		width = "100%",

		data = {
			parentAbility = parentAbility,
		},

		refreshBehavior = function(element)
			local children = self:EditorItems(element)
			table.insert(children, 1, modalPanel)
			table.insert(children, 1, tierPanel)
			table.insert(children, 1, strainPanel)
			table.insert(children, 1, headerPanel)
			element.children = children
		end,
	}

	for k,op in pairs(options) do
		args[k] = op
	end

	resultPanel = gui.Panel(args)

	resultPanel:FireEventTree("refreshBehavior")

	return resultPanel
end


function ActivatedAbilityBehavior:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)
	self:RollEditor(parentPanel, result)
	return result
end

ActivatedAbilityDamageBehavior.titleText = ""
ActivatedAbilityDamageBehavior.chatMessage = ""

function ActivatedAbilityDamageBehavior:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Roll Title:",
        },
        gui.Input{
            classes = {"formInput"},
            text = self.titleText,
            events = {
                change = function(element)
                    self.titleText = element.text
                end
            }
        },
    }

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Log Message:",
        },
        gui.Input{
            classes = {"formInput"},
            text = self.chatMessage,
            events = {
                change = function(element)
                    self.chatMessage = element.text
                end
            }
        },
    }


	self:DCEditor(parentPanel, result)
	self:RollEditor(parentPanel, result)
	self:DamageTypeEditor(parentPanel, result)

    result[#result+1] = gui.Check{
        text = "Cannot be Reduced",
        value = self:try_get("cannotBeReduced", false),
        change = function(element)
            self.cannotBeReduced = element.value
        end,
    }

    result[#result+1] = gui.Check{
        text = "Does not Trigger",
        value = self:try_get("doesNotTrigger", false),
        change = function(element)
            self.doesNotTrigger = element.value
        end,
    }

    --Repeats of this damage to a creature within one combat turn are one damage
    --instance (immunity applies once), e.g. damage per square moved over several drags.
    result[#result+1] = gui.Check{
        text = "One Damage Instance per Turn",
        value = self:try_get("combinePerTurn", false),
        change = function(element)
            self.combinePerTurn = element.value
        end,
    }

	self:SeparateRollsEditor(parentPanel, result)
	return result
end

function ActivatedAbilityAttackBehavior:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)
	self:AttackTypeEditor(parentPanel, result)
	self:RollEditor(parentPanel, result)
	self:SeparateRollsEditor(parentPanel, result)
	self:DamageTypeEditor(parentPanel, result)
	self:AttackTriggeredAbilityEditor(parentPanel, result)
	return result
end

function ActivatedAbilityApplyOngoingEffectBehavior:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)
	self:DCEditor(parentPanel, result)
	self:TemporaryHitpointsEditor(parentPanel, result)
	self:OngoingEffectEditor(parentPanel, result)
	return result
end

function ActivatedAbilityCastSpellBehavior:EditorItems(parentPanel)
	local result = {}
	self:AbilityModifierEditor(parentPanel, result)
	return result
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\DSAugmentAbilities.lua:159
function ActivatedAbilityAugmentedAbilityBehavior:EditorItems(parentPanel)
	local result = {}
	self:AbilityModifierEditor(parentPanel, result)
	return result
end
--]==]

function ActivatedAbilityAuraBehavior:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:AuraEditor(parentPanel, result)
	return result
end

function ActivatedAbilityApplyMomentaryEffectBehavior:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:MomentaryEffectEditor(parentPanel, result)
	return result
end

function ActivatedAbilityContestedAttackBehavior:EditorItems(parentPanel)
	local result = {}
	self:CheckTypeEditor(parentPanel, "Attacker Roll", "attackAttributes", result)
	self:CheckTypeEditor(parentPanel, "Defender Roll", "defenseAttributes", result)
	return result
end

function ActivatedAbilityForcedMovementBehavior:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)
	self:ForcedMovementEditor(parentPanel, result)
	return result
end

function ActivatedAbilityModifiersBehavior:EditorItems(parentPanel)
	local result = {}
	self:FilterEditor(parentPanel, result)
	self:ModifiersEditor(parentPanel, result)
	return result
end


--Where the themed Edit Ability window was last left this session, so the next
--one opens at the same place and size. gui.WindowResizePanel reads and writes
--_tmp_location here, and the title bar's move writes it too.
local g_abilityWindowPlacement = {
	try_get = function(self, key)
		return rawget(self, key)
	end,
}

--The themed Edit Ability window: its size when first opened, the smallest it
--can be resized to (a share of the screen, so it holds at any resolution), and
--its size while minimized to just its title bar.
local ABILITY_WINDOW = {
	WIDTH = 1600,
	HEIGHT = 1000,
	MIN_SCREEN_SHARE = 0.75,
	--the window's edges around the content a view asks room for (its minWidth).
	COLUMN_EDGES = 40,
	MARGIN = 16,
	TITLE_HEIGHT = 36,
	MINIMIZED_WIDTH = 420,
	MINIMIZED_HEIGHT = 38,
}

--The Font Size setting as a zoom on the floating window, while the icon rail is on:
--the engine then holds text magnification at 1 and rail windows scale themselves
--instead. 1 when off or unknown.
--- @return number
local function AbilityWindowScale()
	local panelDocument = rawget(_G, "PanelDocument")
	if panelDocument ~= nil and panelDocument.WindowUIScale ~= nil then
		local ok, scale = pcall(panelDocument.WindowUIScale)
		if ok and type(scale) == "number" and scale > 0 then
			return scale
		end
	end
	return 1
end


--- The theme colour for a token as "#rrggbb", or nil when it is not a colour.
--- @param token string
--- @return string|nil
local function TokenHex(token)
	local hex = ThemeEngine.ResolveTokens(token)
	if type(hex) ~= "string" or string.sub(hex, 1, 1) ~= "#" or #hex < 7 then
		return nil
	end
	return string.sub(hex, 1, 7)
end

--- Gives a floating window a plain solid background, for the Simple tab.
--- With on = false the window goes back to its framed look (the Advanced editor's).
--- @param panel Panel
--- @param on? boolean false to undo it
local function ApplyBackdrop(panel, on)
	--frost and frostShared are engine fields the stubs do not list.
	local untyped = panel --[[@as any]]
	if on == false then
		pcall(function()
			untyped.frost = 0
			untyped.frostShared = false
		end)
		panel:SetClass("framedPanel", true)
		panel.selfStyle.bgimage = nil
		panel.selfStyle.bgcolor = nil
		panel.selfStyle.borderWidth = nil
		panel.selfStyle.borderColor = nil
		return
	end
	--the scheme's own colours; a scheme without plain colours for them keeps the framed look.
	local backgroundColor = TokenHex("@bg")
	local borderColor = TokenHex("@borderSolid")
	if backgroundColor == nil or borderColor == nil then
		ApplyBackdrop(panel, false)
		return
	end
	--a plain solid backdrop for the Simple editor's plates, in place of the framed surface.
	panel:SetClass("framedPanel", false)
	pcall(function()
		untyped.frost = 0
		untyped.frostShared = false
	end)
	--set on the panel itself: in its `style` table these would pass down to everything inside.
	panel.selfStyle.bgimage = true
	panel.selfStyle.bgcolor = backgroundColor
	panel.selfStyle.borderWidth = 1
	panel.selfStyle.borderColor = borderColor
end

--- Opens the ability editor dialog on this ability. options also takes the
--- dialog's event handlers (add, saved, close, delete, ...) and these:
---  owner: the record holding this ability (a trigger's modifier), for the Simple tab.
---  onKindChanged: called with that modifier after the Simple tab switched it between
---    an ability and a triggered ability.
---  saved: fired on each Save after the first, so the opener can upload at once.
--- @param options? {owner?: CharacterModifier, onKindChanged?: fun(modifier: CharacterModifier), saved?: fun(element: Panel), add?: fun(element: Panel), [string]: any}
--- @return Panel
function ActivatedAbility:ShowEditActivatedAbilityDialog(options)
	options = options or {}

	local activatedAbility = self

	---@type Panel
	local resultPanel = nil

	-- The sectioned ability editor is always active; theme the outer dialog
	-- chrome -- frame background, title, Create/Cancel/Delete/Close buttons --
	-- to match the gold/cream palette of the inner editor.
	local abilityEditor = rawget(_G, "AbilityEditor")
	local themed = abilityEditor ~= nil
	local c = themed and abilityEditor.COLORS or nil

	-- The sectioned editor renders as a full-screen modal; the classic
	-- editor keeps its original compact dialog dimensions.
	local dialogWidth = themed and "100%" or 1200
	local dialogHeight = themed and "100%" or 980

	--The sectioned editor can be a window you move, resize and minimize, opening
	--where the last one was left. It floats whenever one of its views (the Simple
	--tab, say) asks for a content width; otherwise it fills the screen.
	local floating = false
	--the widest content any view needs, so the window never crushes it.
	local viewsMinWidth = nil
	--the floating window's title bar buttons are the map window's, so it needs those loaded.
	if themed and abilityEditor.ViewsMinWidth ~= nil and rawget(_G, "Tabletop") ~= nil then
		viewsMinWidth = abilityEditor.ViewsMinWidth()
		floating = viewsMinWidth ~= nil
	end
	local dialogX, dialogY = nil, nil
	local areaWidth, areaHeight = 1920, 1080
	--the smallest the floating window can be resized to, set from the screen below.
	local minWidth, minHeight = 0, 0
	--the window's zoom (Font Size in rail mode): its size is worked out in zoomed units,
	--so a 140% window still fits the screen; its place stays in screen units.
	local windowScale = floating and AbilityWindowScale() or 1
	if floating then
		local root = gamehud ~= nil and gamehud.parentPanel or nil
		if root ~= nil and root.valid then
			areaWidth, areaHeight = root.renderedWidth / windowScale, root.renderedHeight / windowScale
		end
		local placement = g_abilityWindowPlacement:try_get("_tmp_location")
		local maxWidth = math.max(1, areaWidth - 2 * ABILITY_WINDOW.MARGIN)
		local maxHeight = math.max(1, areaHeight - 2 * ABILITY_WINDOW.MARGIN)
		--the area is in UI units, so the share scales with resolution and UI scale alike.
		minWidth = math.floor(areaWidth * ABILITY_WINDOW.MIN_SCREEN_SHARE)
		--never narrower than the views' content plus the window's own edges
		--(a zoomed window in rail mode has less room).
		if viewsMinWidth ~= nil then
			minWidth = math.max(minWidth, viewsMinWidth + ABILITY_WINDOW.COLUMN_EDGES)
		end
		minWidth = math.min(maxWidth, minWidth)
		minHeight = math.min(maxHeight, math.floor(areaHeight * ABILITY_WINDOW.MIN_SCREEN_SHARE))
		--a size remembered from a smaller screen (or an older minimum) grows to fit.
		dialogWidth = math.floor(clamp(placement ~= nil and placement.width or ABILITY_WINDOW.WIDTH, minWidth, maxWidth))
		dialogHeight = math.floor(clamp(placement ~= nil and placement.height or ABILITY_WINDOW.HEIGHT, minHeight, maxHeight))
		--the window takes (size x zoom) of the screen.
		local screenWidth, screenHeight = areaWidth * windowScale, areaHeight * windowScale
		local shownWidth, shownHeight = dialogWidth * windowScale, dialogHeight * windowScale
		if placement ~= nil and placement.x ~= nil and placement.y ~= nil then
			dialogX = math.floor(clamp(placement.x, 0, math.max(0, screenWidth - shownWidth)))
			dialogY = math.floor(clamp(placement.y, 0, math.max(0, screenHeight - shownHeight)))
		else
			dialogX = math.floor((screenWidth - shownWidth) / 2)
			dialogY = math.floor((screenHeight - shownHeight) / 2)
		end
	end

	-- mainFormPanel hosts the editor body (classic or sectioned). When the
	-- sectioned editor is active it fills the full-screen dialog minus
	-- room for the title strip (~40px) and the Create/Close button row
	-- (60px height + margins). The classic editor keeps its original
	-- 1100x840 canvas. In themed mode the background is transparent so the
	-- inner editor's themed surface shows through and we get a single
	-- consistent background colour from the active scheme.
	local styles = {
		{
			bgcolor = themed and "clear" or 'white',
			pad = 0,
			margin = 0,
			width = themed and "100%" or 1100,
			height = themed and "100%-120" or 840,
		},
	}

	local title = options.title or "Edit Ability"
	options.title = nil

	local hideEffectsSection = options.hideEffectsSection
	options.hideEffectsSection = nil

	--Custom-trigger context: set when editing a trigger fired directly by a
	--modifier (e.g. a power roll modifier's custom trigger) rather than by a
	--trigger event. The sectioned triggered-ability editor collapses the
	--event-dispatch fields when this is present. Consumed here so the
	--args-copy loop below doesn't leak it onto the dialog panel.
	local customTriggerContext = options.customTriggerContext
	options.customTriggerContext = nil
	--the record holding this ability (a trigger modifier), for the editor's Simple tab.
	local owner = options.owner
	options.owner = nil
	--called with the modifier after the Simple editor changed its kind (ability <-> triggered
	--ability): the dialog reopens on its new inner ability, then the opener is told.
	local onKindChanged = options.onKindChanged
	options.onKindChanged = nil
	--- @type fun(modifier: CharacterModifier)|nil
	local kindChanged = nil


	if options.hide ~= nil then
		for _,item in ipairs(options.hide) do
			styles[#styles+1] = {
				selectors = {item},
				collapsed = 1,
				priority = 10,
			}
		end
	end
	options.hide = nil

	--options.deleteConfirm = {title, message}: Delete asks first; without it Delete
	--acts at once. Removed from options because leftover options become panel fields.
	local deleteConfirm = options.deleteConfirm
	options.deleteConfirm = nil

	local mainFormPanel = gui.Panel{
		styles = styles,
		vscroll = true,
	}

	local newItem = nil
	
	local deleteButton = nil
	if options.delete ~= nil then
		--we have a delete handler so show a delete button.
		--floating, it sits in the title bar beside Save (small, as the other tools are);
		--otherwise in the bottom row.
		deleteButton = gui.Button{
			classes = {floating and "sizeS" or "sizeL"},
			styles = {
				{
					selectors = {"label"},
					color = "red",
				},
			},
			text = floating and "Delete" or "DELETE",
			width = floating and "auto" or nil,
			hpad = floating and 14 or nil,
			borderBox = floating or nil,
			rmargin = floating and 8 or nil,
			halign = "right",
			valign = "center",
			click = function(element)
				local confirm = deleteConfirm
				if confirm == nil then
					resultPanel:FireEvent("delete")
					resultPanel.data.close()
					return
				end
				gamehud:ModalDialog{
					title = confirm.title,
					width = 560,
					height = 240,
					flow = "vertical",
					buttonsHalign = "center",
					buttons = {
						{
							text = "Delete",
							click = function()
								resultPanel:FireEvent("delete")
								resultPanel.data.close()
							end,
						},
						{
							text = "Cancel",
							escapeActivates = true,
						},
					},
					children = {
						gui.Label{
							--fixed width: the dialog body sizes to its content, so a %
							--width has nothing to fill.
							width = 500,
							height = "auto",
							halign = "center",
							valign = "center",
							textAlignment = "center",
							text = confirm.message,
						},
					},
				}
			end,
		}
	end

	local closePanel = 
		gui.Panel{
			style = {
				valign = 'bottom',
				flow = 'horizontal',
				height = 60,
				width = '100%',
				fontSize = '60%',
				vmargin = 0,
			},
		}

	--the floating window closes from its title bar and saves (or creates) with Save
	--there, so it has no bottom row (but for Delete, when the opener offers it).
	if floating then
		--no bottom buttons
	elseif options.add ~= nil then

		closePanel:AddChild(gui.Button{
			classes = {"sizeL"},
			text = 'Create',
			events = {
				click = function(element)
					resultPanel:FireEvent("add")
					resultPanel.data.close()
				end,
			},
		})

		closePanel:AddChild(gui.Button{
			classes = {"sizeL"},
			text = 'Cancel',
			events = {
				click = function(element)
					resultPanel:FireEvent("cancel")
					resultPanel.data.close()
				end,
			},
		})

	else

		closePanel:AddChild(gui.Button{
			classes = {"sizeL"},
			text = 'Close',
			events = {
				click = function(element)
					resultPanel.data.askClose()
				end,
			},
		})

	end

	if deleteButton ~= nil and not floating then
		closePanel:AddChild(deleteButton)
	end
	--the floating window has no bottom row: Delete is in its title bar.
	local hasBottomRow = not floating
	closePanel:SetClass("collapsed", not hasBottomRow)

	local titleLabel = gui.Label{
		classes = themed and {"compendiumDialogTitle"} or nil,
		text = title,
		valign = 'top',
		halign = 'center',
		width = 'auto',
		height = 'auto',
		-- Themed mode: color comes from the cascade rule below so it follows
		-- the active scheme. Classic mode: stay white.
		color = (not themed) and 'white' or nil,
		fontFace = themed and "Berling" or nil,
		fontSize = 28,
		interactable = false,
	}

	--Themed mode: the title sits in a bar that moves the window when dragged,
	--with a button that minimizes the window to the bar and restores it.
	--- @type Panel|nil
	local resizeOverlay = nil
	--- @type Panel|nil
	local minimizeButton = nil
	local function GetWindow()
		return resultPanel
	end

	--in the floating window's title bar: the editor's subtitle and its Simple / Advanced toggle.
	--- @type Panel|nil
	local headerSlot = nil
	--the name the editor gave the title bar (adoptEditor), in place of the dialog's title.
	--- @type string|nil
	local headerTitle = nil
	--asks the editor shown for the name as typed, before it is saved (adoptEditor); nil when it has none.
	--- @type (fun(): string|nil)|nil
	local liveName = nil
	--beside the window buttons: the tab's Undo, Redo and Save.
	--- @type Panel|nil
	local toolsSlot = nil
	--a new ability (options.add) joins its owner at its first Save ("add"); every Save after
	--that, and every Save of an existing ability, fires "saved" so the opener can upload now.
	--The window stays open after a Save.
	local added = false
	--the record the window shows now (a kind switch shows another), for its live name.
	local shownItem = activatedAbility
	local minimizer = gui.WindowMinimizer(GetWindow, {
		width = ABILITY_WINDOW.MINIMIZED_WIDTH,
		height = ABILITY_WINDOW.MINIMIZED_HEIGHT,
		margin = ABILITY_WINDOW.MARGIN,
		onChange = function(on)
			--minimized, the bar names the ability, so several minimized windows can be told apart.
			titleLabel:FireEvent("refreshName")
			--minimized, the bar is just the name and the window buttons.
			if headerSlot ~= nil and headerSlot.valid then
				headerSlot:SetClass("collapsed", on)
			end
			if toolsSlot ~= nil and toolsSlot.valid then
				toolsSlot:SetClass("collapsed", on)
			end
			if floating and deleteButton ~= nil and deleteButton.valid then
				deleteButton:SetClass("collapsed", on)
			end
			mainFormPanel:SetClass("collapsed", on)
			--the editor inside stops taking Ctrl+Z, Ctrl+S and Escape while it cannot be seen.
			mainFormPanel:FireEventTree("editorSetMinimized", on)
			closePanel:SetClass("collapsed", on or not hasBottomRow)
			if resizeOverlay ~= nil then
				resizeOverlay:SetClass("collapsed", on)
			end
			--the minimize cell's glyph becomes "restore" while minimized.
			if minimizeButton ~= nil and minimizeButton.children[1] ~= nil then
				minimizeButton.children[1].bgimage = on and "window-chrome/chrome-restore.png" or "window-chrome/chrome-minimize.png"
			end
		end,
	})

	local function SavePlacement()
		if minimizer.IsMinimized() then
			return
		end
		local width, height = gui.WindowSize(resultPanel)
		g_abilityWindowPlacement._tmp_location = {
			x = resultPanel.x,
			y = resultPanel.y,
			width = width,
			height = height,
			moved = true,
		}
	end

	--Floating, the window wears the map and character windows' title bar: the
	--title on the left, then minimize, maximize and close cells on the right.
	--The bar drags the window; a double-click minimizes it.
	local titleBar = titleLabel
	if floating then
		--the large centred title is not used here; drop it so it is not left unattached.
		titleLabel:DestroySelf()
		titleLabel = gui.Label{
			classes = {"abilityWindowTitle"},
			text = title,
			width = "auto",
			height = "auto",
			valign = "center",
			lmargin = 12,
			textWrap = false,
			interactable = false,
			--the bar names the ability as it is now (renames follow), once an editor
			--gave it a name or while minimized; otherwise the dialog's title.
			refreshName = function(element)
				local name = nil
				pcall(function() name = shownItem.name end)
				--a name typed but not saved yet wins, so the bar follows the typing.
				if liveName ~= nil then
					local ok, typed = pcall(liveName)
					if ok and type(typed) == "string" and typed ~= "" then
						name = typed
					end
				end
				local useName = (headerTitle ~= nil or minimizer.IsMinimized()) and type(name) == "string" and name ~= ""
				local text = useName and name or title
				if element.text ~= text then
					element.text = text
				end
			end,
			thinkTime = 0.5,
			think = function(element)
				element:FireEvent("refreshName")
			end,
		}
		--- A title bar button, the same one the map and scene windows use.
		--- @param icon string the glyph's image
		--- @param tip string|(fun(): string) the tooltip, or a function for one that changes
		--- @param press fun(element: Panel) what a click does
		--- @param danger? boolean true for the close button, which lights red
		--- @return Panel
		local function Control(icon, tip, press, danger)
			local control = Tabletop.WindowControl{
				icon = icon,
				danger = danger,
				hover = function(element)
					local text = tip
					if type(text) == "function" then
						text = text()
					end
					gui.Tooltip(text)(element)
				end,
			}
			--the click is set here, not passed in: Tabletop's own click drops any press within
			--0.6s of the last one on any window, which loses a quick Minimize then Restore.
			control.events.click = press
			return control
		end

		--maximize fills the screen area and restores the size and place it had.
		--- @type {x: number, y: number, width: number, height: number}|nil
		local maximizedFrom = nil
		local function ToggleMaximize()
			if minimizer.IsMinimized() then
				minimizer.Set(false)
			end
			local width, height = gui.WindowSize(resultPanel)
			local rect
			if maximizedFrom == nil then
				maximizedFrom = { x = resultPanel.x, y = resultPanel.y, width = width, height = height }
				rect = { x = 0, y = 0, width = areaWidth, height = areaHeight }
			else
				rect = maximizedFrom
				maximizedFrom = nil
			end
			resultPanel.selfStyle.width = rect.width
			resultPanel.selfStyle.height = rect.height
			resultPanel.x = rect.x
			resultPanel.y = rect.y
			--the resize handles follow size changes only through this event.
			if resizeOverlay ~= nil and resizeOverlay.valid then
				resizeOverlay:FireEventTree("resize", nil, { deltax = rect.width - width, deltay = rect.height - height })
			end
		end

		minimizeButton = Control("window-chrome/chrome-minimize.png", function()
			return minimizer.IsMinimized() and "Restore" or "Minimize"
		end, function(element)
			minimizer.Toggle()
		end)
		local maximizeButton = Control("window-chrome/chrome-maximize.png", function()
			return maximizedFrom ~= nil and "Restore" or "Maximize"
		end, function(element)
			ToggleMaximize()
		end)
		--the x asks first when there are unsaved changes (askClose), and a new
		--ability not yet added asks whether to add it.
		local closeButton = Control("window-chrome/chrome-close.png", "Close", function(element)
			resultPanel.data.askClose()
		end, true)
		--the theme's own rules first (the Simple / Advanced toggle needs them: a panel's
		--styles replace what it inherits), then the map window's title bar button
		--colours, then this bar's own. Resolved for the current colour scheme, so
		--the bar reads them again when the scheme changes.
		local function HeaderStyles()
			return { ThemeEngine.GetStyles(), Tabletop.CaptionStyles(), ThemeEngine.MergeTokens({
				{
					selectors = {"abilityWindowHeader"},
					bgcolor = "@bgAlt",
				},
				{
					selectors = {"label", "abilityWindowTitle"},
					fontSize = 14,
					bold = true,
					color = "@fgStrong",
				},
				{
					selectors = {"label", "abilityWindowSubtitle"},
					fontSize = 14,
					italics = true,
					color = "@fgMuted",
				},
			}) --[[@as table[] ]] }
		end
		local themeSubscription = nil
		local barArgs = {
			classes = {"abilityWindowHeader"},
			width = "100%",
			height = ABILITY_WINDOW.TITLE_HEIGHT,
			halign = "center",
			valign = "top",
			flow = "horizontal",
			bgimage = true,
			draggable = true,
			dragMove = false,
			doubleclick = function(element)
				minimizer.Toggle()
			end,
			styles = HeaderStyles(),
			create = function(element)
				themeSubscription = ThemeEngine.OnThemeChanged(mod, function()
					if element.valid then
						element.styles = HeaderStyles()
					end
				end)
			end,
			destroy = function(element)
				if themeSubscription ~= nil then
					themeSubscription:Deregister()
					themeSubscription = nil
				end
			end,
			titleLabel,
			(function()
				--right after the name, so the toggle reads as part of the title.
				headerSlot = gui.Panel{
					width = "auto",
					height = "100%",
					halign = "left",
					lmargin = 24,
					valign = "center",
					flow = "horizontal",
				}
				return headerSlot
			end)(),
			gui.Panel{
				width = "auto",
				height = "100%",
				halign = "right",
				flow = "horizontal",
				(function()
					toolsSlot = gui.Panel{
						width = "auto",
						height = "100%",
						valign = "center",
						flow = "horizontal",
						rmargin = 8,
					}
					return toolsSlot
				end)(),
				--Delete when the opener offers it (an empty panel holds its place, so the
				--window buttons after it are not lost from the list).
				deleteButton or gui.Panel{ classes = {"collapsed"} },
				minimizeButton,
				maximizeButton,
				closeButton,
			},
		}
		for name, handler in pairs(gui.WindowMoveEvents(GetWindow, { barHeight = ABILITY_WINDOW.TITLE_HEIGHT, onMoved = SavePlacement })) do
			barArgs[name] = handler
		end
		titleBar = gui.Panel(barArgs)
		--the form fills the window under the header, less the button row.
		mainFormPanel.selfStyle.height = hasBottomRow and "100%-64" or "100%"
	end

	-- Themed overrides that beat the base Styles.Panel and prettyButton
	-- defaults. Applied only when the sectioned editor is active.
	-- Splice in the shared themed-dialog pack (framedPanel + prettyButton
	-- chrome, widget skins, form pattern, modifier/behavior chrome). The
	-- previous inlined overrides lived here before the pack existed; the
	-- pack owns them now so future editors get the same chrome with one
	-- helper call.
	local themeStyles = Styles.Panel
	if themed then
		themeStyles = {}
		for _, rule in ipairs(Styles.Panel) do
			themeStyles[#themeStyles+1] = rule
		end
		for _, rule in ipairs(abilityEditor.GetThemedDialogStyles(c)) do
			themeStyles[#themeStyles+1] = rule
		end
		-- Outer dialog title -- routed through the cascade so its color
		-- follows the active scheme. MergeTokens resolves @-tokens up
		-- front because themeStyles is consumed without a second
		-- MergeStyles pass.
		for _, rule in ipairs(ThemeEngine.MergeTokens({
			{
				selectors = {"label", "compendiumDialogTitle"},
				color = "@fgStrong",
				priority = 4,
			},
		}) --[[@as table[] ]]) do -- non-empty input, so never nil
			themeStyles[#themeStyles+1] = rule
		end
	end

	-- The inner editor's framed surface is painted by the themed
	-- framedPanel cascade rule (bgimage, bgcolor, borderColor, borderWidth,
	-- gradient). The dialog panel below carries `classes = {"framedPanel"}`
	-- so it picks those up automatically -- inline overrides have been
	-- removed so the active scheme drives the colour. cornerRadius stays
	-- inline because the cascade rule doesn't declare it.
	local args = {
		style = {
			-- Lua short-circuit: `themed and nil or 'white'` always yields
			-- 'white' (nil is falsy). Use `not themed` so themed mode
			-- omits bgcolor and falls through to the framedPanel cascade.
			bgcolor = (not themed) and 'white' or nil,
			width = dialogWidth,
			height = dialogHeight,
			--a floating window is placed by x/y from the top left, as
			--gui.WindowResizePanel needs.
			halign = floating and 'left' or 'center',
			valign = floating and 'top' or 'center',
		},
		x = dialogX,
		y = dialogY,

		classes = {"framedPanel"},
		styles = themeStyles,
		cornerRadius = themed and 6 or nil,

		floating = true,

		--the Font Size zoom in rail mode, kept current while the window is open. Applied on
		--the attached window, pinned at its top-left corner so it grows down and right.
		thinkTime = floating and 0.2 or nil,
		think = function(element)
			if not floating then
				return
			end
			local scale = AbilityWindowScale()
			if element.data.windowScale == scale then
				return
			end
			element.data.windowScale = scale
			element.selfStyle.pivot = {x = 0, y = 1}
			element.selfStyle.uiscale = scale
		end,

		captureEscape = true,
		escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
		escape = function(element)
			--the old dialog (the block editor setting off) closes on Escape without asking, as it always has.
			if floating then
				element.data.askClose()
			else
				element.data.close()
			end
		end,

		data = {
			show = function(editItem)
				newItem = nil
				shownItem = editItem

				-- C6b: forward options.reopen to the inner editor.
				-- Triggered ability editor reads this to surface an
				-- "Open Editor" button on its Test Trigger popout that
				-- re-navigates the user to the original entry point.
				-- Other GenerateEditor variants ignore the field.
				local editorPanel = editItem:GenerateEditor({reopen = options.reopen, hideEffectsSection = hideEffectsSection, customTriggerContext = customTriggerContext, owner = owner, kindChanged = kindChanged})
				mainFormPanel.children = { editorPanel }
				minimizer.Set(false)
				resultPanel.data.adoptEditor(editorPanel)

			end,
			--The ability editor calls this when its tab changes (AbilityEditor.lua):
			--true while a view with its own plates (the Simple tab) shows.
			setBackdrop = function(seeThrough)
				if floating and resultPanel ~= nil and resultPanel.valid then
					ApplyBackdrop(resultPanel, seeThrough == true)
					--the Simple tab fills the window right up to the header; the Advanced
					--form keeps a margin inside its frame.
					local content = resultPanel:Get("abilityWindowContent")
					if content ~= nil then
						content.selfStyle.width = seeThrough and "100%" or "96%"
						content.selfStyle.height = string.format("100%%-%d", ABILITY_WINDOW.TITLE_HEIGHT + (seeThrough and 0 or 8))
					end
				end
			end,
			--A Save in the editor (AbilityEditor.lua's view body): a new ability joins its
			--owner ("add") the first time; later Saves, and an existing ability's, fire
			--"saved" so the opener uploads what is saved so far. The window stays open.
			editorSaved = function()
				if resultPanel == nil or not resultPanel.valid then
					return
				end
				if options.add ~= nil and not added then
					added = true
					resultPanel:FireEvent("add")
				else
					resultPanel:FireEvent("saved")
				end
				titleLabel:FireEvent("refreshName")
			end,
			--The editor shown (first, and after each tab change, from AbilityEditor.lua):
			--its subtitle and tab toggle go in the title bar, and a view's tab
			--(the Simple tab) gets the frosted backdrop.
			adoptEditor = function(editorPanel)
				if editorPanel == nil or resultPanel == nil or not resultPanel.valid then
					return
				end
				resultPanel.data.setBackdrop(editorPanel:HasClass("nae-see"))
				if headerSlot == nil or not headerSlot.valid then
					return
				end
				local parts = nil
				local data = editorPanel.data
				if type(data) == "table" and data.headerParts ~= nil then
					parts = data.headerParts()
				end
				liveName = parts ~= nil and parts.liveName or nil
				if parts == nil then
					headerSlot.children = {}
					return
				end
				--the bar names what is being edited, where it said "Edit Ability".
				if type(parts.title) == "string" and parts.title ~= "" then
					headerTitle = parts.title
					titleLabel:FireEvent("refreshName")
				end
				headerSlot.children = {
					gui.Label{
						classes = {"abilityWindowSubtitle"},
						text = parts.subtitle,
						width = "auto",
						height = "auto",
						valign = "center",
						rmargin = 16,
						textWrap = false,
						interactable = false,
					},
					parts.toggle,
				}
				if toolsSlot ~= nil and toolsSlot.valid then
					if parts.tools ~= nil then
						toolsSlot.children = { parts.tools }
					elseif options.add ~= nil then
						--a tab with no Save of its own (the Advanced editor) on a new ability:
						--Save adds it now, and later Saves upload it.
						toolsSlot.children = {
							gui.Button{
								classes = {"sizeS"},
								width = "auto",
								hpad = 14,
								borderBox = true,
								valign = "center",
								text = "Save",
								click = function(element)
									resultPanel.data.editorSaved()
								end,
							},
						}
					else
						toolsSlot.children = {}
					end
				end
			end,
			close = function()
				--a new ability already added: what was changed since its last Save (the
				--Advanced tab writes in place, with no Save of its own) goes up now.
				if options.add ~= nil and added then
					resultPanel:FireEvent("saved")
				end
				resultPanel:FireEvent("close")
				resultPanel:DestroySelf()
			end,
			--Closes, but first lets an editor inside with unsaved changes (the
			--Simple tab) ask "Save your changes?"; it closes once the author chooses.
			askClose = function()
				local function Finish()
					if resultPanel ~= nil and resultPanel.valid then
						--a new ability closed without saving is not added.
						if options.add ~= nil and not added then
							resultPanel:FireEvent("cancel")
						end
						resultPanel.data.close()
					end
				end
				local ask = { handled = false, proceed = function()
					if resultPanel == nil or not resultPanel.valid then
						return
					end
					--a new ability not yet added (the Advanced tab writes into it with no
					--Save of its own, and an untouched one has nothing to save) asks
					--whether to add it, as the Create and Cancel buttons did.
					if options.add == nil or added then
						Finish()
						return
					end
					gamehud:ModalDialog{
						title = "Add this ability?",
						--three large buttons with their margins need about 575px inside the frame.
						width = 640,
						height = 240,
						flow = "vertical",
						buttonsHalign = "center",
						buttons = {
							{
								text = "Add",
								click = function()
									resultPanel.data.editorSaved()
									resultPanel.data.close()
								end,
							},
							{ text = "Discard", click = Finish },
							{ text = "Keep editing", escapeActivates = true },
						},
						children = {
							gui.Label{
								--fixed width: the dialog body sizes to its content. Fits inside the 640 frame.
								width = 560,
								height = "auto",
								halign = "center",
								valign = "center",
								textAlignment = "center",
								text = "This new ability has not been added yet. Add it, or discard it?",
							},
						},
					}
				end }
				resultPanel:FireEventTree("beforeClose", ask)
				if not ask.handled then
					ask.proceed()
				end
			end,
		},

		--floating: the header across the top, the form under it; otherwise the
		--title sits inside the centred content.
		children = floating and {
			titleBar,
			gui.Panel{
				id = 'abilityWindowContent',
				styles = {
					{
						halign = 'center',
						valign = 'bottom',
						width = '96%',
						height = string.format("100%%-%d", ABILITY_WINDOW.TITLE_HEIGHT + 8),
						flow = 'vertical',
					},
				},
				children = {
					mainFormPanel,
					closePanel,
				},
			},
		} or {

			gui.Panel{
				id = 'content',
				styles = {
					{
						halign = 'center',
						valign = 'center',
						width = '94%',
						height = '94%',
						flow = 'vertical',
					},
				},
				children = {
					titleBar,
					mainFormPanel,
					closePanel,

				},
			},
		},
	}

	--resize handles on every edge; last, so they sit above the content.
	if floating then
		resizeOverlay = gui.WindowResizePanel(g_abilityWindowPlacement, dialogWidth, dialogHeight, {
			minWidth = minWidth,
			minHeight = minHeight,
		})
		args.children[#args.children + 1] = resizeOverlay
	end

	for k,option in pairs(options) do
		args[k] = option
	end

	resultPanel = gui.Panel(args)

	--after a kind-changing Save the modifier holds a different inner ability: show that one.
	--- @param modifier CharacterModifier
	kindChanged = function(modifier)
		local inner = rawget(modifier, "triggeredAbility") or rawget(modifier, "activatedAbility")
		--a type with no inner ability (a power roll trigger) gives the dialog its own item.
		local typeInfo = CharacterModifier.TypeInfo[rawget(modifier, "behavior") or ""]
		if inner == nil and typeInfo ~= nil and typeInfo.dialogItem ~= nil then
			inner = typeInfo.dialogItem(modifier)
		end
		if inner ~= nil and resultPanel ~= nil and resultPanel.valid then
			owner = modifier
			resultPanel.data.show(inner)
		end
		if onKindChanged ~= nil then
			onKindChanged(modifier)
		end
	end

	resultPanel.data.show(activatedAbility)

	return resultPanel
end


--Abilities handed to UI are usually temporary clones, so an edit has to be
--written back to the entry that stores them. Finding that entry scans the
--compendium, so results are memoised per guid.
local g_abilitySourceCache = {}

--Turns a cached source record back into the stored ability and the top-level
--compendium entry holding it. Returns nil if the compendium has changed such
--that the record no longer points at this ability. With a name, the stored
--ability must also be called that: some content shares one guid between
--different abilities (an ability copied from another keeps the original's guid).
local function ResolveAbilitySource(source, abilityGuid, abilityName)
	if source == nil then
		return nil, nil
	end

	local t = dmhub.GetTable(source.tableid)
	local item = t ~= nil and t[source.key] or nil --[[@as table|nil]]
	if type(item) ~= "table" then
		return nil, nil
	end

	local ability = GetObjectAtPath(item, source.path)
	if type(ability) ~= "table" then
		return nil, nil
	end

	--An empty path means the row itself is the ability, so the row key identifies
	--it. Otherwise a guid mismatch means it has moved or been replaced.
	local matches = rawget(ability, "guid") == abilityGuid
		or (#source.path == 0 and source.key == abilityGuid)
	if not matches then
		return nil, nil
	end
	if abilityName ~= nil and rawget(ability, "name") ~= abilityName then
		return nil, nil
	end

	return ability, item
end

--- Locates the compendium entry that stores this ability.
--- @return nil|table source {tableid, key, path} record, or nil if this ability has
---   no compendium source (a generated free strike, or an ability that lives only
---   on a creature -- see creature:IsActivatedAbilityInnate for that case).
function ActivatedAbility:FindCompendiumSource()
	local guid = self:try_get("guid")
	if guid == nil then
		return nil
	end
	local name = self:try_get("name")

	--cached per guid and name: two abilities sharing a guid each find their own.
	local cacheKey = guid .. "|" .. tostring(name)
	local cached = g_abilitySourceCache[cacheKey]
	if cached ~= nil then
		if cached == false then
			return nil
		end
		--an entry found by guid alone (see below) is checked the same way.
		local wantName = name
		if cached.guidOnly then
			wantName = nil
		end
		if ResolveAbilitySource(cached, guid, wantName) ~= nil then
			return cached
		end
	end

	--the usual case: the first entry holding the guid holds this very ability.
	local source = nil
	local item, tableid, key, path = FindCompendiumItemOwningGuid(guid)
	if item ~= nil then
		local candidate = { tableid = tableid, key = key, path = path }
		if ResolveAbilitySource(candidate, guid, name) ~= nil then
			source = candidate
		end
	end
	--otherwise another ability shares the guid: look at every holder of it for one with this name.
	if source == nil and item ~= nil then
		source = FindCompendiumSourceByGuidAndName(guid, name)
	end
	--no holder has this name: the ability was renamed on a character. The guid alone
	--still finds its source, as it always did.
	if source == nil and item ~= nil then
		source = { tableid = tableid, key = key, path = path, guidOnly = true }
	end

	g_abilitySourceCache[cacheKey] = source or false
	return source
end

--- Opens the ability editor on the STORED copy of this ability and uploads the
--- owning compendium entry when the dialog closes. The dialog is parented to
--- parentElement's root.
--- @param parentElement Panel any live panel; used to find the dialog's root
--- @return boolean true if the source was found and the editor opened
function ActivatedAbility:ShowEditCompendiumSourceDialog(parentElement)
	local guid = self:try_get("guid")
	local source = self:FindCompendiumSource()
	--a source found by guid alone holds the ability under its compendium name.
	local wantName = self:try_get("name")
	if source ~= nil and source.guidOnly then
		wantName = nil
	end
	local original, item = ResolveAbilitySource(source, guid, wantName)

	if original == nil then
		gui.ModalMessage{
			title = "Edit Ability",
			message = "Could not find where this ability is stored in the compendium.",
		}
		return false
	end
	--ResolveAbilitySource only returns an ability when source and item are both found.
	---@cast source -nil
	---@cast item -nil

	parentElement.root:AddChild(original:ShowEditActivatedAbilityDialog{
		close = function()
			--The editor mutates the ability in place, so this only re-seats it.
			--Uploading the whole owning entry is what persists the edit, since the
			--compendium stores abilities nested inside their owner.
			if #source.path > 0 then
				SetObjectAtPath(item, source.path, original)
			end

			dmhub.SetAndUploadTableItem(source.tableid, item)
		end,
	})

	return true
end
