local mod = dmhub.GetModLoading()

--- @class ActivatedAbilityReplenishBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityReplenishBehavior
--- @field resourceid string Id of the CharacterResource to replenish.
--- @field quantity nil|number|string|table Amount to restore; nil means restore to full.
--- @field resourceOptions? string[] Resource ids the replenished amount can be split between (editor list); read with try_get.
--- Behavior that replenishes a resource (such as hit points, spell slots, or action points) on the target.
ActivatedAbilityReplenishBehavior = RegisterGameType("ActivatedAbilityReplenishBehavior", "ActivatedAbilityBehavior")

ActivatedAbility.RegisterType
{
	id = 'replenish_resources',
	text = 'Replenish Resources',
	createBehavior = function()
        local options = CharacterResource.GetDropdownOptions()
		return ActivatedAbilityReplenishBehavior.new{
            resourceid = options[1].id,
		}
	end
}

--- @class ResourceChatMessage: GameType
--- @field new fun(o?: table): ResourceChatMessage
--- @field tokenid string
--- @field resourceid string
--- @field quantity number
--- @field mode string
--- @field reason string
--- @field undone boolean
ResourceChatMessage = RegisterGameType("ResourceChatMessage")

ResourceChatMessage.tokenid = ""
ResourceChatMessage.resourceid = ""
ResourceChatMessage.quantity = 0
ResourceChatMessage.mode = "replenish"
ResourceChatMessage.reason = ""
ResourceChatMessage.undone = false

--- Gets the token for this message.
--- @return nil|CharacterToken
function ResourceChatMessage:GetToken()
    return dmhub.GetCharacterById(self.tokenid)
end

--- Gets the resource for this message.
--- @return nil|CharacterResource
function ResourceChatMessage:GetResource()
    local resourceTable = dmhub.GetTable("characterResources") or {}
    return resourceTable[self.resourceid]
end

--[==[ DEAD_CODE - overridden by Draw Steel V\ResourceChat.lua:3
function ResourceChatMessage.Render(selfInput, message)
    local token = selfInput:GetToken()
    local resource = selfInput:GetResource()

    if token == nil or (not token.valid) then
        return gui.Panel{
            width = 0, height = 0,
        }
    end

    local resourceName = "Resource"
    if resource ~= nil then
        resourceName = resource.name
    end

    local modeText
    if selfInput.mode == "replenish" then
        modeText = string.format("+%d %s", selfInput.quantity, resourceName)
    else
        modeText = string.format("-%d %s", selfInput.quantity, resourceName)
    end

    local reasonLabel = nil
    if selfInput.reason ~= "" then
        reasonLabel = gui.Label{
            classes = {"action-log-subtext", "sizeXxs", "fgMuted"},
            text = selfInput.reason,
        }
    end

    local detailLabel = gui.Label{
        classes = {"action-log-detail", "sizeXs", "fg"},
        text = modeText,
    }

    local card = CreateActionLogCard{
        token = token,
        content = {detailLabel, reasonLabel},
    }

    local resultPanel = gui.Panel{
        classes = {"chat-message-panel"},
        flow = "vertical",
        width = "100%",
        height = "auto",
        refreshMessage = function(element, message)
        end,
        card,
    }

    return resultPanel
end
--]==]

function ResourceChatMessage:Undo(message)
    local token = self:GetToken()
    if token == nil then
        return
    end

    token:ModifyProperties{
        description = "Undo Resource",
        combine = true,
        execute = function()
            local replenish = self.mode == "replenish"
            if not self.undone then
                replenish = not replenish
            end

            local message = cond(self.undone, "Redo", "Undo")

            if replenish then
                token.properties:RefreshResource(self.resourceid, self:GetResource().usageLimit, self.quantity, message)
            else
                token.properties:ConsumeResource(self.resourceid, self:GetResource().usageLimit, self.quantity, message)
            end

            local record = token.properties:get_or_add("heroicResourceRecord", {})
            for key,value in pairs(self:try_get("checklistBefore", {})) do
                record[key] = value[cond(self.undone, 2, 1)]
            end
        end,
    }

    self.undone = not self.undone
    message:UploadProperties(self)
end

--- @class HealChatMessage: GameType
--- @field new fun(o?: table): HealChatMessage
--- @field tokenid string
--- @field amount number
--- @field text string
HealChatMessage = RegisterGameType("HealChatMessage")

HealChatMessage.tokenid = ""
HealChatMessage.amount = 0
HealChatMessage.text = ""

--- Gets the token for this message.
--- @return nil|CharacterToken
function HealChatMessage:GetToken()
    return dmhub.GetCharacterById(self.tokenid)
end

function HealChatMessage.Render(selfInput, message)
    local token = selfInput:GetToken()
    if token == nil or (not token.valid) then
        return gui.Panel{
            width = 0, height = 0,
        }
    end

    local detailLabel = gui.Label{
        classes = {"action-log-detail", "sizeXs", "fg"},
        text = string.format("Regained %d Stamina", selfInput.amount),
    }

    local reasonLabel = nil
    if selfInput.text ~= "" then
        reasonLabel = gui.Label{
            classes = {"action-log-subtext", "sizeXxs", "fgMuted"},
            text = selfInput.text,
        }
    end

    local card = CreateActionLogCard{
        token = token,
        content = {detailLabel, reasonLabel},
    }

    return gui.Panel{
        classes = {"chat-message-panel"},
        flow = "vertical",
        width = "100%",
        height = "auto",
        refreshMessage = function(element, message)
        end,
        card,
    }
end

--- Record-only action-log card: a title and a detail line, shown with a token image.
--- Use it to tell players about a bonus that is already folded into another roll or heal.
--- @class ActionLogNoteChatMessage: GameType
--- @field new fun(o?: table): ActionLogNoteChatMessage
--- @field tokenid string
--- @field title string
--- @field detail string
ActionLogNoteChatMessage = RegisterGameType("ActionLogNoteChatMessage")

ActionLogNoteChatMessage.tokenid = ""
ActionLogNoteChatMessage.title = ""
ActionLogNoteChatMessage.detail = ""

--- Posts a note card to the action log. Does nothing for a missing token.
--- @param token nil|CharacterToken the token whose image is shown (usually the source of the bonus)
--- @param title string
--- @param detail string
function ActionLogNoteChatMessage.Post(token, title, detail)
    if token == nil or (not token.valid) then
        return
    end
    chat.SendCustom(ActionLogNoteChatMessage.new{
        tokenid = token.charid,
        title = title,
        detail = detail,
    })
    GameSystem.NotifyPlayObservers("note", token.properties, title, detail)
end

function ActionLogNoteChatMessage.Render(selfInput, message)
    local token = dmhub.GetCharacterById(selfInput.tokenid)
    if token == nil or (not token.valid) then
        return gui.Panel{
            width = 0, height = 0,
        }
    end

    local card = CreateActionLogCard{
        token = token,
        content = {
            gui.Label{
                classes = {"action-log-detail", "sizeXs", "fg"},
                text = selfInput.title,
            },
            gui.Label{
                classes = {"action-log-subtext", "sizeXxs", "fgMuted"},
                text = selfInput.detail,
            },
        },
    }

    return gui.Panel{
        classes = {"chat-message-panel"},
        flow = "vertical",
        width = "100%",
        height = "auto",
        refreshMessage = function(element, message)
        end,
        card,
    }
end

ActivatedAbilityReplenishBehavior.summary = 'Replenish Resources'
ActivatedAbilityReplenishBehavior.mode = 'replenish'
ActivatedAbilityReplenishBehavior.quantity = '1'
ActivatedAbilityReplenishBehavior.allowSubstitution = false
ActivatedAbilityReplenishBehavior.chooseResourceFromList = false

function ActivatedAbilityReplenishBehavior:Cast(ability, casterToken, targets, options)
    if #targets == 0 then
        return
    end

	local resourceTable = dmhub.GetTable("characterResources") or {}

    local resourceName = "Resource"

    if self.chooseResourceFromList then
        local resourceNames = {}
        for _,resourceid in ipairs(self:try_get("resourceOptions", {})) do
            local resourceInfo = resourceTable[resourceid]
            if resourceInfo ~= nil then
                resourceNames[#resourceNames+1] = resourceInfo.name
            end
        end

        resourceName = table.concat(resourceNames, ", ")
    else
        local resourceInfo = resourceTable[self.resourceid]
        if resourceInfo ~= nil then
            resourceName = resourceInfo.name
        end
    end

    local quantity = nil
    local rollComplete = false
    local rollCanceled = false

    local roll = dmhub.EvalGoblinScript(self.quantity, casterToken.properties:LookupSymbol(options.symbols), string.format("Resource roll for %s", ability.name))

    local rollResults = {}

    if safe_toint(roll) ~= nil then
        rollComplete = true

        for _,target in ipairs(targets) do
            rollResults[target.token.charid] = { result = safe_toint(roll) }
        end
        quantity = safe_toint(roll)
    else
        --Acquire the embedded roll dialog, queuing behind any other ability
        --roll in progress. The helper installs the cast-aware HideAbility
        --OnFinishCast handler. See CharacterPanel.AcquireAbilityRollDialog.
        local dialog = CharacterPanel.AcquireAbilityRollDialog(casterToken, ability, options.symbols, {lock = true, renderAsAbility = true}, options)
        if dialog == nil or (not dialog.valid) or dialog.data == nil then
            return
        end

        dialog.data.ShowDialog{
            title = string.format("%s: Roll for %s", ability.name, resourceName),
            description = string.format("%s %s Roll", ability.name, resourceName),
            roll = roll,
            creature = casterToken.properties,
            skipDeterministic = true,
            --Keep the dialog up after the dice settle so the roll ends with an
            --Accept Result / Re-roll step, consistent with power rolls.
            showDialogDuringRoll = true,
            amendable = true,
            cancelRoll = function()
                rollCanceled = true
            end,
            completeRoll = function(rollInfo)
                rollComplete = true
                local total = rollInfo.total or 0
                for _,target in ipairs(targets) do
                    rollResults[target.token.charid] = { result = total }
                end
                quantity = total
            end,
        }

        while not rollComplete do
            if rollCanceled then
                return
            end
            coroutine.yield(0.1)
        end
    end

    for _,target in ipairs(targets) do
        if target.token ~= nil and rollResults[target.token.charid] ~= nil then
            local quantity = rollResults[target.token.charid].result

            --check if the checklistid has already been set for this item, in which case it doesn't trigger.
            if self:try_get("checklistid", "none") ~= "none" then
                local items = target.token.properties:GetHeroicResourceChecklist()
                for i,item in ipairs(items or {}) do
                    if item.guid == self.checklistid then
                        if item.mode == "recurring" then
                            break
                        end

                        local updateid = target.token.properties:GetResourceRefreshId(item.mode or "encounter")
                        local record = target.token.properties:get_or_add("heroicResourceRecord", {})

                        if updateid == record[self.checklistid] then
                            --cancel this resource since the checklistid has already been triggered.
                            quantity = 0
                        end
                        break
                    end
                end
            end

            local resourceidToQuantity = {}

            if quantity <= 0 then
                --pass

            elseif self.chooseResourceFromList then

                local finished = false
                local canceled = false

                local m_pinnedResource = nil

                local RecalculateResources = function()
                    if #self:try_get("resourceOptions", {}) == 0 or (m_pinnedResource ~= nil and self.resourceOptions == 1) then
                        return
                    end

                    local assigned = 0
                    for i,resourceid in ipairs(self.resourceOptions) do
                        resourceidToQuantity[resourceid] = resourceidToQuantity[resourceid] or 0
                        assigned = assigned + resourceidToQuantity[resourceid]
                    end


                    while assigned > quantity do
                        local startingAssigned = assigned
                        for i,resourceid in ipairs(self.resourceOptions) do
                            if assigned > quantity and m_pinnedResource ~= i and resourceidToQuantity[resourceid] > 0 then
                                resourceidToQuantity[resourceid] = resourceidToQuantity[resourceid] - 1
                                assigned = assigned - 1
                            end
                        end
                        if startingAssigned == assigned then
                            break
                        end
                    end

                    while assigned < quantity do
                        local startingAssigned = assigned
                        for i,resourceid in ipairs(self.resourceOptions) do
                            if assigned < quantity and m_pinnedResource ~= i then
                                resourceidToQuantity[resourceid] = resourceidToQuantity[resourceid] + 1
                                assigned = assigned + 1
                            end
                        end
                        if startingAssigned == assigned then
                            break
                        end
                    end
                end


                local dialogPanel

                local items = {}

                for i,resourceid in ipairs(self:try_get("resourceOptions", {})) do
                    local resourceInfo = resourceTable[resourceid]
                    if resourceInfo == nil then
                        dmhub.CloudError(string.format("AbilityReplenish: no resourceInfo for resourceid=%s ability=%s (resourceOptions dialog)",
                            tostring(resourceid), tostring(ability and ability.name)))
                        goto continue_opts
                    end

                    local iconid = resourceInfo.iconid
                    if resourceInfo.hasLargeDisplay then
                        iconid = resourceInfo.largeIconid
                    end

                    items[#items+1] = gui.Label{
                        fontSize = 24,
                        width = "auto",
                        height = "auto",
                        text = resourceInfo.name,
                        bmargin = -16,
                    }

                    items[#items+1] = gui.Panel{
                        flow = "horizontal",
                        halign = "center",
                        valign = "center",
                        width = "auto",
                        height = 160,

                        gui.Button{
                            classes = {"pagingArrow"},
                            height = "30%",
                            refreshResources = function(element)
                                element:SetClass("hidden", resourceidToQuantity[resourceid] <= 0)
                            end,
                            click = function(element)
                                resourceidToQuantity[resourceid] = resourceidToQuantity[resourceid] - 1
                                m_pinnedResource = i
                                dialogPanel:FireEventTree("refreshResources")
                            end,
                        },

                        gui.Panel{
                            bgimage = iconid,
                            bgimageMask = mod.images.resourceMask,
                            bgcolor = "white",
                            width = 160,
                            height = 160,
                            hmargin = 10,
                            cornerRadius = 80,

                            gui.Panel{
                                bgimage = "panels/square.png",
                                width = 130,
                                height = 130,
                                cornerRadius = 65,
                                borderWidth = 2,
                                borderColor = Styles.textColor,
                            },

                            gui.Label{
                                refreshResources = function(element)
                                    element.text = string.format("%d", resourceidToQuantity[resourceid])
                                end,
                                change = function(element)
                                    local n = safe_toint(element.text)
                                    if n ~= nil and n <= quantity then
                                        resourceidToQuantity[resourceid] = n
                                        m_pinnedResource = i
                                        dialogPanel:FireEventTree("refreshResources")
                                    else
                                        element.text = tostring(resourceidToQuantity[resourceid])
                                    end
                                end,
                                textAlignment = "center",
                                editable = true,
                                halign = "center",
                                valign = "center",
                                width = "auto",
                                height = "auto",
                                hpad = 16,
                                vpad = 16,
                                fontSize = 48,
                                bold = true,
                            }
                        },

                        gui.Button{
                            classes = {"pagingArrow", "right"},
                            height = "30%",
                            refreshResources = function(element)
                                element:SetClass("hidden", resourceidToQuantity[resourceid] >= quantity)
                            end,
                            click = function(element)
                                resourceidToQuantity[resourceid] = resourceidToQuantity[resourceid] + 1
                                m_pinnedResource = i
                                dialogPanel:FireEventTree("refreshResources")
                            end,
                        },
                    }
                    ::continue_opts::
                end

                dialogPanel = gui.Panel{
                    height = "auto",
                    width = 600,
                    classes = {"framedPanel"},
                    styles = {
                        Styles.Panel,
                        Styles.Default,
                    },

                    refreshResources = function(element)
                        RecalculateResources()
                    end,

                    gui.Button{
                        classes = {"closeButton"},
                        floating = true,
                        halign = "right",
                        valign = "top",
                        click = function(element)
                            finished = true
                            canceled = true
                        end,
                    },

                    gui.Panel{
                        flow = "vertical",
                        width = "80%",
                        height = "auto",
                        maxHeight = 800,
                        vscroll = true,

                        gui.Label{
                            classes = {"dialogTitle"},
                            text = "Choose Resources",
                        },

                        gui.Divider{
                        },

                        gui.Panel{
                            flow = "vertical",
                            width = "auto",
                            height = "auto",
                            children = items,
                        },

                        gui.Panel{
                            flow = "horizontal",
                            width = "auto",
                            height = "auto",

                            gui.Label{
                                fontSize = 32,
                                width = "auto",
                                height = "auto",
                                halign = "left",
                                text = "Total:",
                            },

                            gui.Label{
                                fontSize = 32,
                                width = 80,
                                height = "auto",
                                textAlignment = "right",
                                characterLimit = 2,
                                halign = "right",
                                text = string.format("%d", quantity),
                                editable = true,
                                change = function(element)
                                    local n = safe_toint(element.text)
                                    if n ~= nil  then
                                        quantity = n
                                        m_pinnedResource = nil
                                        dialogPanel:FireEventTree("refreshResources")
                                    else
                                        element.text = tostring(quantity)
                                    end
                                end,
                            },

                        },

                        gui.MCDMDivider{
                        },

                        gui.Button{
                            text = "Confirm",
                            click = function()
                                finished = true
                            end,
                        },
                    },
                }

                dialogPanel:FireEventTree("refreshResources")

                gui.ShowModal(dialogPanel)

                while not finished do
                    print("WAITING...")
                    coroutine.yield(0.1)
                end

                gui.CloseModal()

                if canceled then
                    resourceidToQuantity = {}
                end

            else
                resourceidToQuantity[self.resourceid] = quantity
            end

            local hasSomeResources = false
            for id ,quantity in pairs(resourceidToQuantity) do
                --If resource is heroic resource, allow attribute modification
                if id == CharacterResource.heroicResourceId then
                    resourceidToQuantity[id] = quantity + target.token.properties:CalculateNamedCustomAttribute("Heroic Resource Gain Modification")
                end
                if quantity > 0 then
                    hasSomeResources = true
                    break
                end
            end

            if hasSomeResources then
                options.resourcesToRefundOnAbort = options.resourcesToRefundOnAbort or {}
                options.payIfNotAborted = true
                local chatMessageOverride = nil
                local checklistBefore = {}
                target.token:ModifyProperties{
                    description = cond(self.mode == "replenish", "Replenish Resource", "Consume Resource"),
                    execute = function()

                        if self:try_get("checklistid", "none") ~= "none" then
                            local items = target.token.properties:GetHeroicResourceChecklist()
                            for i,item in ipairs(items or {}) do
                                if item.guid == self.checklistid then
                                    local updateid
                                    local record = target.token.properties:get_or_add("heroicResourceRecord", {})
                                    if item.mode == "recurring" then
                                        updateid = dmhub.GenerateGuid()
                                    else
                                        updateid = target.token.properties:GetResourceRefreshId(item.mode or "encounter")
                                    end

                                    checklistBefore[self.checklistid] = {record[self.checklistid], updateid}
                                    record[self.checklistid] = updateid

                                    chatMessageOverride = item.name
                                    break
                                end
                            end
                        end


                        for resourceid,quantity in pairs(resourceidToQuantity) do
                            local resourceInfo = resourceTable[resourceid]
                            if resourceInfo == nil then
                                dmhub.CloudError(string.format("AbilityReplenish: no resourceInfo for resourceid=%s ability=%s mode=%s quantity=%s",
                                    tostring(resourceid), tostring(ability and ability.name), tostring(self.mode), tostring(quantity)))
                                goto continue
                            end
                            if self.mode == "replenish" then

                                if not self:try_get("chatonly", false) then
                                    local amount = target.token.properties:RefreshResource(resourceid, resourceInfo.usageLimit, quantity, ability.name)
                                    if amount ~= nil and amount ~= 0 and target.token.charid == casterToken.charid then
                                        options.resourcesToRefundOnAbort[resourceid] = (options.resourcesToRefundOnAbort[resourceid] or 0) - amount
                                    end

                                    if amount ~= nil and resourceid == CharacterResource.heroicResourceId then
                                        options.symbols.cast.heroicresourcesgained = options.symbols.cast.heroicresourcesgained + amount
                                    end
                                end

                            else
                                if not self:try_get("chatonly", false) then
                                    local amount = target.token.properties:ConsumeResource(resourceid, resourceInfo.usageLimit, quantity, ability.name)
                                    if amount ~= nil and amount ~= 0 and target.token.charid == casterToken.charid then
                                        options.resourcesToRefundOnAbort[resourceid] = (options.resourcesToRefundOnAbort[resourceid] or 0) + amount
                                    end
                                end

                            end
                            ::continue::
                        end

                    end,
                }

                if chatMessageOverride ~= nil or self:has_key("chatMessage") then
                    chat.SendCustom(
                        ResourceChatMessage.new{
                            tokenid = target.token.charid,
                            resourceid = self.resourceid,
                            quantity = resourceidToQuantity[self.resourceid] or quantity,
                            mode = self.mode,
                            checklistBefore = checklistBefore,
                            reason = chatMessageOverride or self.chatMessage,
                        }
                    )
                    GameSystem.NotifyPlayObservers("typedmessage", chatMessageOverride or self.chatMessage)
                end
            end

        end
    end



end


function ActivatedAbilityReplenishBehavior:EditorItems(parentPanel)
	local result = {}

	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)

    local options = CharacterResource.GetDropdownOptions()

    result[#result+1] = gui.Check{
        text = "Choose Resource from List",
        value = self.chooseResourceFromList,
        change = function(element)
            self.chooseResourceFromList = element.value
            parentPanel:FireEvent("refreshBehavior")
        end,
    }

    if self.chooseResourceFromList then
        local resourceTable = dmhub.GetTable("characterResources") or {}
        for index,resourceid in ipairs(self:try_get("resourceOptions", {})) do
            local resourceInfo = resourceTable[resourceid]
            if resourceInfo ~= nil then
                result[#result+1] = gui.Panel{
                    classes = "formPanel",
                    gui.Label{
                        classes = "formLabel",
                        text = resourceInfo.name,
                    },

                    gui.Button{
                        classes = {"deleteButton", "sizeXs"},
                        click = function(element)
                            local options = self:try_get("resourceOptions", {})
                            table.remove(options, index)
                            parentPanel:FireEvent("refreshBehavior")
                        end,
                    },
                }
            end
        end

        result[#result+1] = gui.Panel{
            classes = "formPanel",
            gui.Label{
                classes = "formLabel",
                text = "Add Resource:",
            },

            gui.Dropdown{
                idChosen = self.resourceid,
                options = options,
                textOverride = "Choose...",
                change = function(element)
                    ---@cast element Dropdown
                    self.resourceid = element.idChosen --[[@as string]]
                    local options = self:get_or_add("resourceOptions", {})
                    options[#options+1] = element.idChosen
                    parentPanel:FireEvent("refreshBehavior")
                end,
            },
        }
    else
        result[#result+1] = gui.Panel{
            classes = "formPanel",
            gui.Label{
                classes = "formLabel",
                text = "Resource:",
            },

            gui.Dropdown{
                idChosen = self.resourceid,
                options = options,
                change = function(element)
                    ---@cast element Dropdown
                    self.resourceid = element.idChosen --[[@as string]]
                    parentPanel:FireEvent("refreshBehavior")
                end,

            },
        }
    end

    local checklistOptions = Class.GatherHeroicResourceCheckListItems()
    table.insert(checklistOptions, 1, {
        id = "none",
        text = "None",
    })

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        refreshBehavior = function(element)
            element:SetClass("collapsed", self.resourceid ~= CharacterResource.heroicResourceId)
        end,
        gui.Label{
            classes = {"formLabel"},
            text = "Resource Checklist:",
        },
        gui.Dropdown{
            options = checklistOptions,
            idChosen = self:try_get("checklistid", "none"),
            hasSearch = true,
            change = function(element)
                ---@cast element Dropdown
                self.checklistid = element.idChosen
                parentPanel:FireEvent("refreshBehavior")
            end,
        }
    }

    result[#result+1] = gui.Panel{
        classes = "formPanel",
        gui.Label{
            classes = "formLabel",
            text = "Mode:",
        },

        gui.Dropdown{
            idChosen = self.mode,
            options = {
                {
                    id = "replenish",
                    text = "Replenish Resources"
                },
                {
                    id = "expend",
                    text = "Expend Resources"
                },
            },
            change = function(element)
                ---@cast element Dropdown
                self.mode = element.idChosen
                parentPanel:FireEvent("refreshBehavior")
            end,

        },
    }

    result[#result+1] = gui.Panel{
        classes = "formPanel",
        gui.Label{
            classes = "formLabel",
            text = "Quantity:",
        },

        gui.GoblinScriptInput{
            value = self.quantity,
            change = function(element)
                self.quantity = element.value
                parentPanel:FireEvent("refreshBehavior")
            end,


			documentation = {
				help = string.format("This GoblinScript determines the number of resources to replenish."),
				output = "roll",
				examples = {
					{
						script = "1",
						text = "1 resource is replenished.",
					},
					{
						script = "-1",
						text = "1 resource is expended",
					},
					{
						script = "2d6",
						text = "2d6 resources are replenished.",
					},
				},
				subject = creature.helpSymbols,
				subjectDescription = "The creature that is casting the spell",
				symbols = ActivatedAbility.helpCasting,
			},
        },

    }

    result[#result+1] = gui.Panel{
        classes = "formPanel",
        gui.Label{
            classes = "formLabel",
            text = "Chat Message:",
        },

        gui.Input{
            classes = {"formInput"},
            text = self:try_get("chatMessage"),
            change = function(element)
                self.chatMessage = element.text
                parentPanel:FireEvent("refreshBehavior")
            end,
        },
    }

    result[#result+1] = gui.Check{
        value = self:try_get("chatonly", false),
        text = "Show Chat Only",
        hover = gui.Tooltip("Choose to make this behavior not give resources. It will only show the chat message. This is useful if the resources are given in some other way."),
        change = function(element)
            self.chatonly = element.value
            parentPanel:FireEvent("refreshBehavior")
        end,
    }

    return result
end

--Block Editor block (DMHub Utils/BlockBehaviors.lua); fields it does not show are kept as saved.
Block.RegisterBehaviorBlock{
    id = "ability.resource",
    family = "step",
    group = "resources",
    label = "Gain or spend a resource",
    desc = "Gain or spend Heroic Resource, Malice, surges, Recoveries...",
    search = "cost pay lose refund victories",
    sentence = { { slot = "mode" }, " ", { slot = "quantity" }, " ", { slot = "resource" }, " for ", { slot = "who" } },
    slots = {
        mode = { kind = "choice", default = "replenish", options = { { id = "replenish", text = "Gain" }, { id = "expend", text = "Spend" } } },
        quantity = { kind = "formula", style = "formula", default = "1", amount = true, title = "Amount", help = "How much of the resource is gained or spent.", who = "Worked out for you, the creature using the ability: Might is yours, Target.Stamina is the target's." },
        resource = { kind = "choice", default = "", options = Block.TableOptions("characterResources") },
        who = Block.WhoSlot(),
    },
    fits = { "step" },
    order = 80,
    claims = { "ActivatedAbilityReplenishBehavior" },
    accept = function(behavior)
        --a quantity worked out by a table has no single formula to show.
        return type(rawget(behavior, "quantity")) ~= "table"
    end,
    fields = {
        mode = { field = "mode", default = "replenish" },
        quantity = { field = "quantity", default = "1" },
        resource = { field = "resourceid", default = "" },
        who = Block.WhoField(),
    },
}
