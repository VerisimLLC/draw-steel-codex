local mod = dmhub.GetModLoading()

--This file implements a CharacterFeature. Races, Classes, Feats, Backgrounds, etc are primarily collections
--of CharacterFeatures that are bestowed on Characters. A CharacterFeature is mostly made up of a list of
--modifiers that are applied to the creature that has the feature. It is most typical for a CharacterFeature
--to contain just one modifier.

--- @class CharacterFeature: GameType
--- @field new fun(o?: table): CharacterFeature
--- @field guid nil|string Unique identifier for this feature instance.
--- @field name nil|string Display name of the feature.
--- @field appliesToCompanion nil|boolean True when this class feature goes to the hero's companion instead (see Class.FillChildChoice).
--- @field source nil|string Human-readable source description (e.g. "Fighter", "Race Trait").
--- @field description nil|string Flavor/rules description shown to the player.
--- @field modifiers nil|CharacterModifier[] The modifiers that this feature applies to the creature.
--- @field domains nil|table<string, boolean> Set of domain strings this feature belongs to (e.g. "Class:Ranger").
--- @field canHavePrerequisites boolean If true, the feature UI allows adding prerequisites.
--- @field prerequisites nil|table[] Optional list of CharacterPrerequisite objects.
--- @field implementation nil|number Choice implementation index (1-based enum).
--- @field options nil|table[] Optional list of sub-options for multi-option features.
--- @field costsPoints nil|boolean If true, selecting this feature costs character build points.
--- @field tags nil|table<string,boolean> Set of tags from GameSystem.featureTags (e.g. "Combat", "Hidden"). Absent/empty = untagged.
--- @field id? string Set on features that are, or are copied from, a data-table row (e.g. a deity domain's feature).
--- @field importMatch? string Importer tables only: pattern that recognizes this trait in imported monster text.
--- @field imported? string Import guid stamped by the rules importer on the class features it creates.
--- @field _tmp_echelon? integer Echelon a kit's generated stats feature was built for.
CharacterFeature = RegisterGameType("CharacterFeature")

CharacterFeature.canHavePrerequisites = false
CharacterFeature.modifiers = {}

--Shared class-level default; readers may iterate it but must NEVER mutate
--it. Writers always assign a fresh table (or nil to clear) on the instance.
CharacterFeature.tags = {}

--- Callbacks run just before a feature's modifier editor opens, in the order they
--- were first registered. A game system uses this to learn which list a modifier is in.
--- @type {id: string, callback: fun(modifier: CharacterModifier, list: CharacterModifier[])}[]
local g_modifierEditorHooks = {}

--- Registers a callback to run, with the modifier and the list holding it, just
--- before the feature editor builds that modifier's editor. Registering the same
--- id again (as a Lua reload does) replaces the old callback instead of adding one.
--- @param id string
--- @param callback fun(modifier: CharacterModifier, list: CharacterModifier[])
function CharacterFeature.OnEditModifier(id, callback)
	for _, hook in ipairs(g_modifierEditorHooks) do
		if hook.id == id then
			hook.callback = callback
			return
		end
	end
	g_modifierEditorHooks[#g_modifierEditorHooks + 1] = { id = id, callback = callback }
end

--- Creates a new CharacterFeature with default fields and optional overrides.
--- @param options nil|table Field overrides to apply after defaults.
--- @return CharacterFeature
function CharacterFeature.Create(options)
	local args = {
		guid = dmhub.GenerateGuid(),
		name = 'New Feature',
		source = 'Character Feature',
		description = '',
		modifiers = {},
	}

	if options ~= nil then
		for k,v in pairs(options) do
			args[k] = v
		end
	end

	return CharacterFeature.new(args)
end

function CharacterFeature.OnDeserialize(self)
	--Corrupt data can store a single modifier here instead of a list.
	local mods = self.modifiers --[[@as CharacterModifier[]|CharacterModifier|nil]]
	if type(mods) == "table" and mods.typeName ~= nil then
		--apparently an error can happen where modifiers refers to a single modifier. Correct this if it happens.
		self.modifiers = {mods --[[@as CharacterModifier]]}
	end

	--try to make sure this feature's mods are correctly attributing us as the source.
	local source = self:try_get("source")
	if source ~= nil then
		for _,mod in ipairs(self.modifiers) do
			mod.source = source
		end
	end
end

--- How this feature renders, from its display-kind tags. Precedence:
--- Hidden > Trigger > Ability > normal (a feature tagged both Trigger and
--- Ability renders as a trigger). Consumers (sheet, panel, monster
--- builder) branch on this instead of inspecting modifiers:
---   "normal"  - ordinary trait/feature row
---   "ability" - displays as an ability card; feature row suppressed
---   "trigger" - displays as a triggered action; feature row suppressed
---   "hidden"  - plumbing; not shown at all
--- @return string
function CharacterFeature:DisplayKind()
	local tags = self:try_get("tags")
	if tags == nil then
		return "normal"
	end
	if tags["Hidden"] then
		return "hidden"
	end
	if tags["Trigger"] then
		return "trigger"
	end
	if tags["Ability"] then
		return "ability"
	end
	return "normal"
end

--- Appends this feature's active modifiers to the result list.
--- @param creature creature
--- @param result table[] The accumulator list to append modifier entries to.
--- @param params nil|table Extra key-value pairs to merge into each modifier entry.
function CharacterFeature:FillModifiers(creature, result, params)
    for _,mod in ipairs(self.modifiers) do
        local t = { mod = mod }
        if params ~= nil then
            for k,v in pairs(params) do
                t[k] = v
            end
        end
        result[#result+1] = t

		local routinesSelected = creature:try_get("routinesSelected", {})
        if mod.behavior == "routine" and routinesSelected[mod.ability.guid] == nil then
            --routines block other modifiers on the feature unless the routine is selected.
            break
        end
    end
end

--- Returns true if the feature and all its modifiers are valid game objects.
--- @param feature any
--- @return boolean
function CharacterFeature.IsValid(feature)
	if getmetatable(feature) == nil then
		return false
	end

	for _,mod in ipairs(feature.modifiers) do
		if getmetatable(mod) == nil then
			return false
		end
	end

	return true
end

--- Returns a short description of the feature (defaults to its name).
--- @return string
function CharacterFeature:Describe()
	return self.name
end

--- Returns the domain string for this feature (e.g. "CharacterFeature:guid").
--- @return string
function CharacterFeature:Domain()
	-- Read each field with try_get: guid has no default, so reading self.guid on an old feature raises.
	return string.format("%s:%s", self.typeName, self:try_get("id") or self:try_get("guid") or "unknown")
end

CharacterFeature._tmp_ensured_domain = false

--- Stamps this feature's own domain onto it and its modifiers, once. equipment shares
--- this function and SetDomain (Equipment.lua).
--- @param self CharacterFeature|equipment
function CharacterFeature.EnsureDomains(self)
	if self._tmp_ensured_domain then
		return
	end

	self._tmp_ensured_domain = true
	self:SetDomain(self:Domain())
end

--- Adds a domain string to this feature and propagates it to all its modifiers.
--- @param self CharacterFeature|equipment
--- @param domainid string
function CharacterFeature.SetDomain(self, domainid)
	local domains = self:get_or_add("domains", {})
	if not domains[domainid] then
		domains[domainid] = true

		for _,mod in ipairs(self:try_get("modifiers", {})) do
			mod:SetDomain(domainid)
		end
	end
end

--- Given a domain map, attempts to find a human-readable source description by looking up type entries.
--- @param domains nil|table<string, boolean>
--- @return nil|string
function CharacterFeature.FindDescriptionFromDomainMap(domains)
	if domains == nil then
		return nil
	end

	for k,v in pairs(domains) do
		local colon = string.find(k, ":")
		if colon ~= nil then
			local typeName = string.sub(k, 1, colon-1)
			local id = string.sub(k, colon+1)
			if typeName == "race" then
				local tbl = dmhub.GetTable('races')
				if tbl[id] ~= nil then
					return string.format("%s trait", tbl[id].name)
				end
			elseif typeName == "item" then
				local tbl = dmhub.GetTable('tbl_Gear')
				if tbl[id] ~= nil then
					return string.format("%s", tbl[id].name)
				end
			elseif typeName == "CharacterOngoingEffect" then
				local tbl = dmhub.GetTable("characterOngoingEffects")
				if tbl[id] ~= nil then
					return string.format("%s status effect", tbl[id].name)
				end
			elseif typeName == "CharacterCondition" then
				local tbl = dmhub.GetTable(CharacterCondition.tableName)
				if tbl[id] ~= nil then
					return string.format("%s status effect", tbl[id].name)
				end
			end
		end
	end

	return nil
end

--- Overwrites this feature's domains with a copy of the given domains table, propagating to modifiers.
--- @param domains table<string, boolean>
function CharacterFeature:ForceDomains(domains)
	self.domains = DeepCopy(domains)
	for _,mod in ipairs(self.modifiers) do
		mod:ForceDomains(domains)
	end
end

--- Returns the feature's description text. If empty, auto-generates from modifier descriptions.
--- @return string
function CharacterFeature:GetDescription()
	if self.description == "" then

        if self.modifiers ~= nil and #self.modifiers > 0 and self.modifiers[1].behavior == "activated" then
            local result = self.modifiers[1].activatedAbility:try_get("flavor", "")
            return result
        end

		local result = ""
		for i,modifier in ipairs(self.modifiers) do
			local desc = modifier:AutoDescribe()
			if desc ~= nil then
				if result ~= "" then
					result = result .. " "
				end

				result = result .. desc
			end
		end

		return result
	end

	return self.description
end

--- Returns the rules text for this feature (defaults to GetDescription).
--- @return string
function CharacterFeature:GetRulesText()
	return self:GetDescription()
end

--- Returns a bold-name summary string suitable for inline display.
--- @return string
function CharacterFeature:GetSummaryText()
	return string.format("<b>%s.</b>  %s", self.name, self:GetRulesText())
end

function CharacterFeature:GetDetailedSummaryText()
	local summary = self:GetSummaryText()
	local options = self:try_get("options", {})
	local traits = {}
	for _,option in ipairs(options) do
		local description = option.description or ""
		description = description:trim()
		if description and #description > 0 then
			local pointValue = ""
			if self:try_get("costsPoints", false) then
				local pointCost = option.pointsCost or 1
				pointValue = string.format(" (%d Point%s)", pointCost, pointCost ~= 1 and "s" or "")
			end
			traits[#traits+1] = string.format("* <b>%s%s:</b> %s", option.name, pointValue, description)
		end
	end
	if #traits > 0 then
		summary = string.format("%s\n\n%s", summary, table.concat(traits, "\n"))
	end
	return summary
end

CharacterFeature.ModifierStyles = {
	gui.Style{
		selectors = {'content-panel'},
		width = "90%",
		height = "90%",
		halign = 'center',
		valign = 'center',
		flow = "vertical",
	},
	gui.Style{
		selectors = {'modifiers-panel'},
		width = "100%",
		height = "auto",
		halign = "center",
		valign = "top",
		flow = "vertical",
		vpad = 8,
	},
	gui.Style{
		selectors = {'prerequisites-panel'},
		width = "90%",
		halign = 'center',
	},
	gui.Style{
		selectors = {'modifierEditorPanel'},
		bgimage = 'panels/square.png',
		bgcolor = '@bgAlt',
		hmargin = 4,
		vmargin = 4,
		halign = 'left',
		pad = 8,
		borderWidth = 1,
		borderColor = '@accent',

		width = "90%",
		height = "auto",
		flow = "vertical",
	},
	gui.Style{
		selectors = {'modifierHeadingLabel'},
		fontSize = 22,
		bold = true,
		halign = 'left',
		textAlignment = 'left',
		color = 'white',
		width = "80%",
		height = 26,
	},
	gui.Style{
		selectors = {'formPanel'},
		width = "auto",
		height = "auto",
		minHeight = 40,
		flow = "horizontal",
		pad = 4,
	},
	gui.Style{
		selectors = {'formLabel'},
		fontSize = 16,
		color = 'white',
		width = 120,
		height = 'auto',
		valign = 'center',
	},
	gui.Style{
		selectors = {'form-heading'},
		fontSize = 18,
		color = 'white',
		width = 'auto',
		height = 'auto',
		valign = 'center',
	},
	gui.Style{
		selectors = {'form-input'},
		bgcolor = 'black',
		priority = 10,
		fontSize = 16,
		width = 300,
		valign = 'center',
		height = 22,
	},
	gui.Style{
		selectors = {'dropdown-option'},
		fontSize = 16,
		priority = 20,
	},
	gui.Style{
		selectors = {'behavior-panel'},
		width = 'auto',
		height = 'auto',
		halign = "left",
		flow = 'vertical',
	},
	gui.Style{
		selectors = {'form-usage-level-editor'},
		width = 'auto',
		height = 'auto',
		flow = 'vertical',
	},
}

--- The "applies to companion" checkbox for a feature or feature-choice editor, or nil
--- when no companion kind asks for it (CompanionKind.Register with featureFlagLabel).
--- Ticked, the node and everything chosen under it go to the hero's companion
--- instead of the hero (see Class.FillChildChoice).
--- @param node CharacterFeature|CharacterChoice
--- @param onchange nil|fun() Called after the flag changes.
--- @return Panel|nil
function CharacterFeature.CompanionFlagCheck(node, onchange)
	--rawget: the companion code loads after this file and may be absent.
	local companionKind = rawget(_G, "CompanionKind")
	if companionKind == nil then
		return nil
	end
	local label, tooltip = companionKind.FeatureFlagText()
	if label == nil then
		return nil
	end
	return gui.Check{
		text = label,
		value = Class.IsCompanionFlagged(node),
		hover = function(element)
			if tooltip ~= nil then
				gui.Tooltip(tooltip)(element)
			end
		end,
		change = function(element)
			if element.value then
				node.appliesToCompanion = true
			else
				node.appliesToCompanion = nil
			end
			if onchange ~= nil then
				onchange()
			end
		end,
	}
end

--- Creates the full editor UI panel for this feature.
--- @param editorPanelOptions nil|table Options controlling panel behaviour (e.g. noscroll).
--- @return Panel
function CharacterFeature:EditorPanel(editorPanelOptions)
	editorPanelOptions = editorPanelOptions or {}

	local noscroll = editorPanelOptions.noscroll
	editorPanelOptions.noscroll = nil

	local modifiersPanel
	local contentPanel
	---@type Panel?
	local prerequisitesPanel = nil

	local optionsCollapseDescription = nil
	if editorPanelOptions.collapseDescription then
		optionsCollapseDescription = "collapsed"
	end

	editorPanelOptions.collapseDescription = nil

	--Only the class editor asks for the "applies to companion" checkbox: elsewhere
	--(effects, conditions, ancestries) the flag would do nothing.
	local companionFlag = editorPanelOptions.companionFlag
	editorPanelOptions.companionFlag = nil

	-- Themed path always-on (matches the sectioned Ability Editor).
	-- rawget guards against load order where CharacterFeature might be
	-- touched before AbilityEditor is present.
	local abilityEditor = rawget(_G, "AbilityEditor")
	local themed = abilityEditor ~= nil
	local themeColors = themed and abilityEditor.COLORS or nil

	-- Stacked-label form row helper (label above, control below). In classic
	-- mode we defer to the existing formPanel/formLabel markup so unchanged
	-- styles render the same as before.
	local function makeFormRow(labelText, inputElement, extraRowClass)
		if themed then
			return gui.Panel{
				classes = {"ds-field-row", extraRowClass, optionsCollapseDescription},
				children = {
					gui.Label{
						classes = {"ds-field-label"},
						text = labelText,
					},
					inputElement,
				},
			}
		end
		return gui.Panel{
			classes = {"formPanel", extraRowClass, optionsCollapseDescription},
			gui.Label{
				text = labelText,
				classes = {"formLabel"},
			},
			inputElement,
		}
	end

	-- Inline variant: label + compact widget on a single row. Themed uses
	-- ds-field-row-inline from GetSharedFormStyles; classic falls back to
	-- the existing horizontal formPanel/formLabel pattern.
	local function makeInlineRow(labelText, inputElement, extraRowClass)
		if themed then
			return gui.Panel{
				classes = {"ds-field-row-inline", extraRowClass, optionsCollapseDescription},
				children = {
					gui.Label{
						classes = {"ds-field-label-inline"},
						text = labelText,
					},
					inputElement,
				},
			}
		end
		return gui.Panel{
			classes = {"formPanel", extraRowClass, optionsCollapseDescription},
			gui.Label{
				text = labelText,
				classes = {"formLabel"},
			},
			inputElement,
		}
	end

	-- Dispatcher for a chosen modifier type id. Used by both the classic
	-- dropdown (change) and the themed picker (onAdd). The special
	-- "CLIPBOARD" id pastes the internal clipboard entry.
	--
	-- Defined in outer EditorPanel scope (not inside refreshModifiers) so
	-- the persistent themed bottom bar below can reference it -- the bar
	-- lives outside the scroll area and is built once, not per refresh.
	local function addModifierById(typeId)
		if typeId == nil or typeId == 'none' then return end

		if typeId == 'CLIPBOARD' then
			local clipboardItem = dmhub.GetInternalClipboard()
			if clipboardItem ~= nil and clipboardItem.typeName == 'CharacterModifier' then
				local modifier = DeepCopy(clipboardItem)
				DeepReplaceGuids(modifier)
				local modifiers = self:get_or_add("modifiers", {})
				modifiers[#modifiers+1] = modifier
				modifiersPanel:FireEvent('refreshModifiers')
			elseif clipboardItem ~= nil and clipboardItem.typeName == "ActivatedAbility" then
				local ability = DeepCopy(clipboardItem)
				DeepReplaceGuids(ability)
				local modifier = CharacterModifier.new{
					guid = dmhub.GenerateGuid(),
					name = ability.name,
					description = "",
					behavior = "activated",
					activatedAbility = ability,
				}
				local modifiers = self:get_or_add("modifiers", {})
				modifiers[#modifiers+1] = modifier
				modifiersPanel:FireEvent('refreshModifiers')
			end
			return
		end

		local domains = nil
		if self:has_key("domains") then
			domains = DeepCopy(self.domains)
		end
		local modifier = CharacterModifier.new{
			guid = dmhub.GenerateGuid(),
			sourceguid = self.guid,
			name = self.name,
			source = self.source,
			description = self.description,
			behavior = typeId,
			domains = domains,
		}
		local typeInfo = CharacterModifier.TypeInfo[modifier.behavior] or {}
		if typeInfo.init then
			typeInfo.init(modifier)
		end

		local modifiers = self:get_or_add("modifiers", {})
		modifiers[#modifiers+1] = modifier

		modifiersPanel:FireEvent('refreshModifiers')
	end

	modifiersPanel = gui.Panel{
		classes = "modifiers-panel",

		create = function(element)
			element:FireEvent('refreshModifiers')
		end,

		refreshModifiers = function(element)
			local children = {}

			local totalCount = #self.modifiers
			for j,mod in ipairs(self.modifiers) do

				local behaviorPanel = gui.Panel{
					classes = {'behavior-panel'},

					events = {
						create = function(element)
							local typeInfo = CharacterModifier.TypeInfo[mod.behavior] or {}
							local createEditor = typeInfo.createEditor
							if createEditor ~= nil then
								--lets a game system know which list this modifier is in before its editor opens.
								--A hook that fails is reported, and the editor still opens.
								for _, hook in ipairs(g_modifierEditorHooks) do
									local ok, err = pcall(hook.callback, mod, self.modifiers)
									if not ok then
										dmhub.Error(string.format("CharacterFeature: the modifier editor hook '%s' failed: %s", hook.id, tostring(err)))
									end
								end
								createEditor(mod, element)
							end
						end,

						refreshModifier = function(element)
							contentPanel:FireEventTree("modifiersChanged")
						end,
					}
				}

				local behaviorText = nil
				if CharacterModifier.TypesById[mod.behavior] ~= nil then
					behaviorText = CharacterModifier.TypesById[mod.behavior].text
				else
					behaviorText = string.format("Unknown Behavior Type: %s", mod.behavior)
				end

				-- Behavior-card chrome: summary label on the left, copy /
				-- up / down / delete controls on the right, content below.
				-- Mirrors the ability editor's _makeBehaviorPanel.
				local modIndex = j
				local summaryLabel = gui.Label{
					classes = {"nae-behavior-summary"},
					text = behaviorText,
				}
				local copyBtn = gui.Label{
					classes = {"nae-behavior-copy-btn"},
					text = "Copy",
					press = function()
						dmhub.CopyToInternalClipboard(mod)
					end,
				}
				local upArrow = gui.Panel{
					classes = {"nae-behavior-arrow", "nae-up",
						cond(modIndex <= 1, "disabled")},
					press = function()
						if modIndex > 1 then
							local tmp = self.modifiers[modIndex - 1]
							self.modifiers[modIndex - 1] = self.modifiers[modIndex]
							self.modifiers[modIndex] = tmp
							modifiersPanel:FireEvent('refreshModifiers')
						end
					end,
				}
				local downArrow = gui.Panel{
					classes = {"nae-behavior-arrow",
						cond(modIndex >= totalCount, "disabled")},
					press = function()
						if modIndex < totalCount then
							local tmp = self.modifiers[modIndex + 1]
							self.modifiers[modIndex + 1] = self.modifiers[modIndex]
							self.modifiers[modIndex] = tmp
							modifiersPanel:FireEvent('refreshModifiers')
						end
					end,
				}
				-- Capture locals for the confirm closure below.
				local deleteModIndex = modIndex
				local deleteModName = behaviorText or "this modifier"
				local function performDelete()
					table.remove(self.modifiers, deleteModIndex)
					modifiersPanel:FireEvent('refreshModifiers')
				end
				-- Build a small themed confirm dialog inline. Uses the
				-- engine theme classes (framedPanel / modalTitle /
				-- modalMessage) so it follows the active color scheme.
				-- Done as a hand-built panel rather than gui.ModalMessage
				-- so the Cancel button can carry escapeActivates and
				-- pressing Escape dismisses the prompt cleanly.
				local deleteBtn = gui.Button{
					classes = {"deleteButton", "sizeXxs", cond(mod:try_get("deletable") == false, "hidden")},
					valign = "center",
					lmargin = 8,
					click = function(element)
						gui.ShowModal(gui.Panel{
							classes = {"framedPanel"},
							styles = ThemeEngine.GetStyles(),
							floating = true,
							flow = "vertical",
							width = 480,
							height = "auto",
							halign = "center",
							valign = "center",
							pad = 20,
							borderBox = true,
							gui.Label{
								classes = {"modalTitle"},
								width = "100%",
								textAlignment = "left",
								bmargin = 12,
								text = "Delete Modifier?",
							},
							gui.Label{
								classes = {"modalMessage"},
								width = "100%",
								textAlignment = "left",
								bmargin = 20,
								text = string.format(
									"Are you sure you want to delete the %s modifier? This cannot be undone.",
									deleteModName),
							},
							gui.Panel{
								width = "100%",
								height = "auto",
								flow = "horizontal",
								halign = "right",
								valign = "bottom",
								gui.Button{
									classes = {"sizeL"},
									text = "Cancel",
									rmargin = 8,
									escapeActivates = true,
									escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
									click = function()
										gui.CloseModal()
									end,
								},
								gui.Button{
									classes = {"sizeL"},
									text = "Delete",
									click = function()
										gui.CloseModal()
										performDelete()
									end,
								},
							},
						})
					end,
				}
				local header = gui.Panel{
					classes = {"nae-behavior-header"},
					children = {
						summaryLabel,
						gui.Panel{
							classes = {"nae-behavior-controls"},
							floating = true,
							children = {copyBtn, upArrow, downArrow, deleteBtn},
						},
					},
				}
				local contentWrapper = gui.Panel{
					classes = {"nae-behavior-content"},
					children = {behaviorPanel},
				}
				children[#children+1] = gui.Panel{
					classes = {"nae-behavior-item"},
					children = {header, contentWrapper},
				}
				if modIndex < totalCount then
					children[#children+1] = gui.Panel{
						classes = {"nae-behavior-divider"},
					}
				end
			end

			element.children = children
		end,
	}


	if self.canHavePrerequisites then
		local dropdown = gui.Dropdown{
			height = 30,
			width = 220,
			fontSize = 14,
			halign = "left",

			idChosen = "none",
			options = CharacterPrerequisite.options, 
			change = function(element)
				---@cast element Dropdown
				if element.idChosen ~= 'none' then
					self:get_or_add("prerequisites", {})
					self.prerequisites[#self.prerequisites+1] = CharacterPrerequisite.Create{
						type = element.idChosen,
					}
					contentPanel:FireEvent('modifierRefreshed')

					element.idChosen = 'none'
					--Assigned just below, before the user can pick anything.
					---@cast prerequisitesPanel -nil
					prerequisitesPanel:FireEvent("create")
				end
			end,
		}

		prerequisitesPanel = gui.Panel{
			classes = "prerequisites-panel",

			height = 'auto',
			flow = "vertical",

			children = {dropdown},

			create = function(element)
				local children = {dropdown}

				for i,pre in ipairs(self:try_get("prerequisites", {})) do
					children[#children+1] = pre:Editor{
						change = function(element)
							contentPanel:FireEvent('modifierRefreshed')
						end,
						delete = function(element)
							table.remove(self.prerequisites, i)
							contentPanel:FireEvent('modifierRefreshed')
							--Built by prerequisitesPanel's own create handler, so it is set.
							---@cast prerequisitesPanel -nil
							prerequisitesPanel:FireEvent('create')
						end
					}
				end

				element.children = children
			end,
		}
	end

	local baselineValue = DeepCopy(self)

	-- Build the effective styles list: themed editors splice the shared
	-- themed-dialog pack on top of the base ModifierStyles. When
	-- EditorPanel is rendered standalone (no themed parent), this gives
	-- us the full chrome. When embedded in a themed parent (e.g.
	-- PopupEditor which already splices the same pack), the duplicate
	-- rules are idempotent -- the engine takes the winning rule by
	-- priority, and our rules collide on themselves.
	local effectiveStyles = CharacterFeature.ModifierStyles
	if themed then
		effectiveStyles = {}
		for _, rule in ipairs(CharacterFeature.ModifierStyles) do
			effectiveStyles[#effectiveStyles+1] = rule
		end
		for _, rule in ipairs(abilityEditor.GetThemedDialogStyles(themeColors)) do
			effectiveStyles[#effectiveStyles+1] = rule
		end
	end

	-- Narrower class for compact single-line fields like Name / Source so
	-- they don't stretch across the whole popup (feedback was Name and
	-- Source were way too wide relative to Description).
	local inputClasses = themed and {"input", "ds-field-input", "ds-field-input-compact"} or {"input", "form-input"}
	local textareaClasses = themed and {"input", "ds-field-textarea"} or {"input", "form-input"}

	local nameInput = gui.Input{
		text = self.name,
		classes = inputClasses,
		events = {
			change = function(element)
				self.name = element.text
				for i,mod in ipairs(self.modifiers) do
					mod.name = self.name
				end
			end,
		},
	}

	local sourceInput = gui.Input{
		text = self.source,
		classes = inputClasses,
		events = {
			change = function(element)
				self.source = element.text
				for i,mod in ipairs(self.modifiers) do
					mod.source = self.source
				end
			end,
		},
	}

	local implementationWidget = gui.ImplementationStatusPanel{
		halign = "left",
		valign = "center",
		-- Shrink the widget to a tighter footprint so the label and
		-- chevrons sit together. Default is 148 which leaves padding
		-- inside between the arrows and the center text.
		width = 120,
		value = self:try_get("implementation", 1),
		change = function(element)
			self.implementation = element.value
		end,
		-- Fix the base widget's mismatched arrow heights
		-- (left=24, right=32). Color comes from the cascade via
		-- the implStatusN class on the widget's text label.
		create = function(element)
			for _, child in ipairs(element.children) do
				if child.height == 32 then
					child.height = 24
				end
			end
		end,
	}

	-- Feature tags (Hidden, Core Feature, game modes). Only rendered when
	-- the active game system registers tags (Draw Steel does; 5e does not).
	-- No label row: the "Add Tag..." placeholder self-describes, mirroring
	-- the Add Prerequisite dropdown it shares a row with. Writers assign
	-- nil rather than an empty table so serialized data only carries
	-- deliberate opt-ins.
	local tagsEditor = nil
	if #GameSystem.featureTags > 0 then
		local tagOptions = {}
		for _,tag in ipairs(GameSystem.featureTags) do
			tagOptions[#tagOptions+1] = { id = tag.name, text = tag.name }
		end

		tagsEditor = gui.Multiselect{
			halign = "left",
			addItemText = "Add Tag...",
			options = tagOptions,
			value = self:try_get("tags", {}),
			change = function(element, value)
				local newTags = nil
				for tagName,selected in pairs(value) do
					if selected then
						newTags = newTags or {}
						newTags[tagName] = true
					end
				end
				--nil when empty so untagged features serialize clean.
				self.tags = newTags
			end,
		}
	end

	local descriptionInput = gui.Input{
		text = self:GetDescription(),
		multiline = true,
		classes = textareaClasses,
		characterLimit = 8192,
		selfStyle = {
			textAlignment = "topleft",
			height = "auto",
			minHeight = themed and 80 or 40,
			width = themed and nil or 600,
		},
		events = {
			change = function(element)
				self.description = element.text
				for i,mod in ipairs(self.modifiers) do
					mod.description = self.description
				end
			end,
			modifiersChanged = function(element)
				element.text = self:GetDescription()
			end,
		},
	}

	-- Wrap the rows + modifiersPanel in an inner height=auto panel. Without
	-- this the outer content-panel takes 90% of the popup and distributes
	-- children across that height (~700px), producing large gaps between
	-- rows and before the + Add Modifier button. The Create New Ability
	-- modal uses the same pattern at AbilityEditorTemplates.lua:1436-1453.
	-- Prerequisites and tags share one horizontal row when both exist.
	local metaRow = nil
	if prerequisitesPanel ~= nil and tagsEditor ~= nil then
		metaRow = gui.Panel{
			flow = "horizontal",
			width = "100%",
			height = "auto",
			halign = "left",
			gui.Panel{
				flow = "vertical",
				width = "50%",
				height = "auto",
				halign = "left",
				valign = "top",
				prerequisitesPanel,
			},
			gui.Panel{
				flow = "vertical",
				width = "50%",
				height = "auto",
				halign = "left",
				valign = "top",
				tagsEditor,
			},
		}
	else
		metaRow = prerequisitesPanel or tagsEditor
	end

	-- Built incrementally rather than as a literal: metaRow can be nil, and
	-- a holed list makes the later #innerRows+1 append
	-- implementation-defined.
	local innerRows = {}
	for _,row in ipairs{
		makeFormRow("Name:", nameInput, "namePanel"),
		makeFormRow("Source:", sourceInput, "sourcePanel"),
		makeInlineRow("Implementation:", implementationWidget),
		makeFormRow("Description:", descriptionInput, "descriptionPanel"),
	} do
		innerRows[#innerRows+1] = row
	end
	if companionFlag then
		innerRows[#innerRows+1] = CharacterFeature.CompanionFlagCheck(self)
	end
	innerRows[#innerRows+1] = metaRow
	innerRows[#innerRows+1] = modifiersPanel

	-- Themed mode builds a persistent Add / Paste Modifier bottom bar. In
	-- normal (scrolling) editors the bar is kept outside the scroll area so
	-- it stays sticky at the bottom of the popup -- mirrors the ability
	-- editor's effectsBottomBar (AbilityEditor.lua:4813).
	--
	-- In noscroll embeddings (OngoingEffectEditor, Condition, Aura, the
	-- momentary effect sub-editor, the importer preview) there is no
	-- separate scroll viewport, so "sticky" is meaningless; we instead
	-- append the bar as the last child of the inner content below, so the
	-- buttons are still reachable. Either way the bar is always parented,
	-- so no orphan-panel warning.
	local modifierBottomBar = nil
	if themed and type(abilityEditor.OpenModifierPicker) == "function" then
		local function clipboardHasPasteable()
			local item = dmhub.GetInternalClipboard()
			if item == nil then return false end
			return item.typeName == "CharacterModifier"
				or item.typeName == "ActivatedAbility"
		end

		local pasteButton
		pasteButton = gui.Button{
			text = "Paste Modifier",
			fontSize = 16,
			width = 180,
			height = 34,
			halign = "left",
			classes = {cond(not clipboardHasPasteable(), "collapsed-anim")},
			click = function(element)
				addModifierById("CLIPBOARD")
			end,
			internalClipboardChanged = function(element)
				element:SetClass("collapsed-anim", not clipboardHasPasteable())
			end,
		}

		modifierBottomBar = gui.Panel{
			classes = {"feature-modifier-bottom-bar"},
			width = "100%",
			height = "auto",
			flow = "horizontal",
			halign = "left",
			valign = "center",
			vmargin = 4,
			hpad = 16,
			bgcolor = "clear",
			borderBox = true,
			children = {
				gui.Button{
					text = "+ Add Modifier",
					fontSize = 16,
					width = 180,
					height = 34,
					halign = "left",
					rmargin = 8,
					click = function(element)
						abilityEditor.OpenModifierPicker(self, addModifierById)
					end,
				},
				pasteButton,
			},
		}
	end

	-- In noscroll embeddings, append the bar to the inner content so the
	-- buttons render below the modifier list (no scroll viewport exists
	-- for a sticky sibling to live outside of).
	if noscroll and modifierBottomBar ~= nil then
		innerRows[#innerRows+1] = modifierBottomBar
	end

	local innerPanel = gui.Panel{
		width = "100%",
		height = "auto",
		flow = "vertical",
		halign = "left",
		valign = "top",
		bgcolor = "clear",
		children = innerRows,
	}

	-- Scroll panel: holds the form rows + modifier cards (everything that
	-- should scroll). In themed mode we wrap this in an outer vertical
	-- container with the sticky bottom bar as a sibling; in classic mode
	-- this IS the contentPanel (no bottom bar, dropdown lives inside the
	-- scrolling modifiersPanel as before).
	-- Scroll panel size depends on whether we're wrapping in an outer
	-- themed container. With the bottom bar: the outer wrapper is 90%,
	-- scroll is 100% of wrapper minus ~60px for the bar. Without the bar
	-- (classic or noscroll): scroll is the returned panel, keep the old
	-- 90% width and 90%/auto height.
	local hasBottomBar = modifierBottomBar ~= nil and not noscroll
	local scrollArgs = {
		id = "featureScroll",
		classes = 'content-panel',
		vscroll = not noscroll,

		width = hasBottomBar and "100%" or "90%",
		height = hasBottomBar and "100%-60" or cond(noscroll, "auto", "90%"),

		styles = effectiveStyles,

		thinkTime = 0.2,

		think = function(element)
			if not dmhub.DeepEqual(self, baselineValue) then
				baselineValue = DeepCopy(self)
				element:FireEvent("modifierRefreshed")
			end
		end,

		innerPanel,
	}

	if noscroll then
		scrollArgs.styles = DeepCopy(scrollArgs.styles)
		scrollArgs.styles[1].height = "auto"
	end

	-- Apply caller-supplied editorPanelOptions to the scroll panel so
	-- things like modifierRefreshed event handlers still land where the
	-- caller expects them (the element whose think callback fires them).
	for k,v in pairs(editorPanelOptions) do
		scrollArgs[k] = v
	end

	local scrollPanel = gui.Panel(scrollArgs)

	if not hasBottomBar then
		-- Classic path (or themed without picker, or noscroll embedding):
		-- scroll panel IS the returned contentPanel, same as before this
		-- refactor.
		contentPanel = scrollPanel
	else
		-- Themed path: outer vertical container holds the scroll + sticky
		-- bottom bar. Width/height/halign mirror the original scroll
		-- args so PopupEditor's frame sizing is unchanged.
		contentPanel = gui.Panel{
			classes = {'feature-content-wrapper'},
			width = "90%",
			height = cond(noscroll, "auto", "90%"),
			halign = "center",
			valign = "top",
			flow = "vertical",
			bgcolor = "clear",
			children = { scrollPanel, modifierBottomBar },
		}
	end

	return contentPanel

end

function CharacterFeature:CharacterUniqueID()
	--a repeated feature is an upgrade.
	return self.name
end

function CharacterFeature:PopupEditor(options)

	options = options or {}

	--options.commit: called with the edited feature on every change
	--notification (including Confirm/Cancel) BEFORE the notify element is
	--told to refresh.
	--options.cancel: called with the feature after Cancel has restored it, so
	--a caller that added the feature just to edit it can take it back out.
	--options.companionFlag: show the "applies to companion" checkbox (class editor).
	local commit = options.commit
	local cancel = options.cancel

	local backup = DeepCopy(self)

	local resultPanel

	-- Themed outer frame always-on (matches the sectioned Ability Editor).
	-- All chrome colours are sourced from the themed framedPanel cascade rule
	-- (GetThemedDialogStyles), so no DS COLORS palette lookup is needed.
	local abilityEditor = rawget(_G, "AbilityEditor")

	local contentPanel = self:EditorPanel{
		companionFlag = options.companionFlag,
		modifierRefreshed = function(element)
			if commit ~= nil then
				commit(self)
			end
			if resultPanel.data.notifyElement ~= nil then
				resultPanel.data.notifyElement:FireEvent('refreshModifier')
			end
		end
	}

	local popupStyles = {
		ThemeEngine.GetStyles(),
		{
			selectors = {'popup-editor'},
			width = 1000,
			height = 800,
			halign = 'center',
			valign = 'center',
		},
	}

	-- Splice the shared themed-dialog pack. The helper owns the
	-- framedPanel gradient fix, prettyButton chrome, content-panel
	-- transparency, and nested-editor compact chrome.
	for _, rule in ipairs(abilityEditor.GetThemedDialogStyles()) do
		popupStyles[#popupStyles+1] = rule
	end

	-- The framedPanel cascade rule (from GetThemedDialogStyles) paints
	-- bgimage, borderWidth, and the flat-white gradient that defeats
	-- Styles.Panel's near-black dialogGradient. Those properties win the
	-- cascade for this panel, but bgcolor / borderColor do not -- a still-
	-- unidentified ancestor or engine rule overrides them, leaving the
	-- frame painted in the default scheme's @bg and a stale gold border
	-- regardless of the active scheme. Working around it by resolving
	-- @bg / @accent against the active scheme via MergeTokens here and
	-- setting the colours inline; inline always wins the cascade.
	-- cornerRadius stays inline because the cascade rule doesn't declare it.
	-- Live theme/scheme switches: MergeTokens is a one-shot snapshot, so
	-- subscribe to OnThemeChanged below and re-resolve into selfStyle.
	local function _resolveThemedColors()
		local r = ThemeEngine.MergeTokens({{
			selectors = {"_resolve"},
			bgcolor = "@bg",
			borderColor = "@accent",
		}})[1]
		return r.bgcolor, r.borderColor
	end

	local themedBgcolor, themedBorderColor = _resolveThemedColors()

	resultPanel = gui.Panel{
		id = "CharacterFeaturePopupEditor",
		classes = {'popup-editor', "framedPanel"},
		floating = true,
		flow = "vertical",
		cornerRadius = 6,
		bgcolor = themedBgcolor,
		borderColor = themedBorderColor,

		contentPanel,

		gui.Panel{
			width = "90%",
			height = 56,
			flow = "horizontal",
			halign = "center",

			gui.Button{
				classes = {"sizeM"},
				width = 160,
				height = 50,
				halign = "center",
				valign = "center",
				fontSize = 22,
				text = "Confirm",
				click = function(element)
					-- FireEventTree (not FireEvent): in the themed path the
					-- caller's 'modifierRefreshed' handler lives on the inner
					-- scroll panel, not on contentPanel (the outer wrapper), so
					-- a plain FireEvent on the wrapper never reaches it and edits
					-- made right before Confirm (e.g. a renamed feature) failed to
					-- refresh the source list until the sheet was reopened.
					contentPanel:FireEventTree('modifierRefreshed')
					resultPanel:DestroySelf()
				end,
			},

			gui.Button{
				classes = {"sizeM"},
				width = 160,
				height = 50,
				halign = "center",
				valign = "center",
				fontSize = 22,
				text = "Cancel",
				escapeActivates = true,
				escapePriority = EscapePriority.EXIT_DIALOG,
				click = function(element)

					--cancel restores from backup.
					local keys = {}
					for k,v in pairs(self) do
						keys[#keys+1] = k
					end

					for i,k in ipairs(keys) do
						self[k] = nil
					end

					for k,v in pairs(backup) do
						self[k] = v
					end

					-- Cancel restored the backup above, so notify the source
					-- list to rebuild from the reverted state. Route through the
					-- same 'modifierRefreshed' handler as Confirm (FireEventTree
					-- so it reaches the inner scroll panel in the themed path);
					-- the handler fires 'refreshModifier' on the notify element.
					-- Without this, any name the live poll had already pushed to
					-- the list would persist until the sheet was reopened.
					contentPanel:FireEventTree('modifierRefreshed')

					if cancel ~= nil then
						cancel(self)
					end

					resultPanel:DestroySelf()
				end,
			},

		},

		styles = popupStyles,
		data = {
			--notifies this element of 'refreshModifier' on change.
			notifyElement = nil,
		},

	}

	-- Live re-resolve on theme / color-scheme switch. The inline bgcolor /
	-- borderColor above are baked from the active scheme at panel creation;
	-- without this subscription the popup keeps the old scheme's colours
	-- until reopened. selfStyle wins the cascade just like inline does.
	ThemeEngine.OnThemeChanged(mod, function()
		if resultPanel ~= nil and resultPanel.valid then
			local bg, border = _resolveThemedColors()
			resultPanel.selfStyle.bgcolor = bg
			resultPanel.selfStyle.borderColor = border
		end
	end)

	return resultPanel
end

function CharacterFeature.ListEditor(document, fieldName, options)

	local dialog = options.dialog
	local notify = options.notify

	--optional; forwarded to PopupEditor -- see the commit contract there.
	local commit = options.commit

	local CalculateChildren
	local resultPanel

	local createOptions = options.createOptions or {}
	options.createOptions = {}

	local addButton = gui.Button{
		classes = {"addButton"},
		halign = "left",
		linger = function(element)
			gui.Tooltip(options.addText or "Add Custom Feature")(element)
		end,
		click = function(element)
			local items = document:try_get(fieldName, {})
			items[#items+1] = CharacterFeature.Create(createOptions)
			document[fieldName] = items
			resultPanel.children = CalculateChildren()
			resultPanel:FireEvent("refreshModifier")
		end,
	}

	local pasteButton = gui.Button{
		classes = {"copyButton"},
		hmargin = 4,
		linger = function(element)
			gui.Tooltip("Paste Feature")(element)
		end,
		create = function(element)
			local clipboardItem = dmhub.GetInternalClipboard()
			element:SetClass("hidden", clipboardItem == nil or (clipboardItem.typeName ~= "CharacterFeature" and clipboardItem.typeName ~= "ActivatedAbility"))
		end,
		click = function(element)
			local clipboardItem = dmhub.GetInternalClipboard()
			if clipboardItem ~= nil and clipboardItem.typeName == "CharacterFeature" then
				clipboardItem = DeepCopy(clipboardItem)

                DeepReplaceGuids(clipboardItem)

				local items = document:try_get(fieldName, {})
				items[#items+1] = clipboardItem
				document[fieldName] = items
				resultPanel.children = CalculateChildren()
				resultPanel:FireEvent("refreshModifier")
            elseif clipboardItem ~= nil and clipboardItem.typeName == "ActivatedAbility" then

                local ability = DeepCopy(clipboardItem)
                DeepReplaceGuids(ability)
                local modifier = CharacterModifier.new{
                    guid = dmhub.GenerateGuid(),
                    name = ability.name,
                    description = "",
                    behavior = "activated",
                    activatedAbility = ability,
                }

                local feature = CharacterFeature.Create{
                    name = ability.name,
                    modifiers = { modifier },
                }

				local items = document:try_get(fieldName, {})
				items[#items+1] = feature
				document[fieldName] = items
				resultPanel.children = CalculateChildren()
				resultPanel:FireEvent("refreshModifier")
			end
		end,
	}

	--One row, built once and handed back on every rebuild: assigning children
	--destroys any omitted, so a fresh row each time destroyed the old one and
	--the two buttons inside it, leaving the next rebuild holding dead panels.
	local buttonRow = gui.Panel{
		width = "auto",
		height = "auto",
		flow = "horizontal",
		addButton,
		pasteButton,
	}

	CalculateChildren = function()
		local children = {}
		local items = document:try_get(fieldName, {})
		for i,item in ipairs(items) do
			local info = item
			local itemIndex = i
			children[#children+1] = gui.Panel{
				classes = {'modifier-summary-panel'},
				children = {
					gui.Label{
						classes = {'modifier-summary-label'},
						text = StringInterpolateGoblinScript(item:GetSummaryText(), document),
                        markdown = true,
					},

					gui.Button{
						classes = {"sizeS"},
						text = "Copy",
						hmargin = 6,
						click = function(element)
							dmhub.CopyToInternalClipboard(info)
							gui.Tooltip("Copied to clipboard!")(element)
							pasteButton:FireEvent("create")
						end,
					},

					gui.Button{
						classes = {"sizeS"},
						text = "Edit",
						hmargin = 6,
						click = function(element)
							local editor = info:PopupEditor{ commit = commit }
							editor.data.notifyElement = resultPanel
							dialog:AddChild(editor)
						end,
					},

					gui.Button{
						classes = {"sizeS"},
						text = "Delete",
						hmargin = 4,
						click = function(element)
							local items = document:try_get(fieldName, {})
							table.remove(items, itemIndex)
							document[fieldName] = items
							resultPanel.children = CalculateChildren()
							resultPanel:FireEvent("refreshModifier")
						end,
					},
				}
			}
		end

		children[#children+1] = buttonRow
		return children
	end

	resultPanel = gui.Panel{
		classes = {'modifier-list-editor'},
		styles = {
			{
				selectors = {'modifier-list-editor'},
				width = '100%',
				height = 'auto',
				flow = 'vertical',
			},
			{
				selectors = {'modifier-summary-panel'},
				width = '100%',
				height = 'auto',
				flow = 'horizontal',
				pad = 0,
				hmargin = 0,
				vmargin = 2,
			},
			{
				selectors = {'modifier-summary-label'},
				width = '100%-200',
				height = 'auto',
				fontSize = 14,
			},
		},

		events = {
			refreshModifier = function(element)
				--element.children = CalculateChildren()
				element.root:FireEventTree("refresh")
				if notify ~= nil then
					notify:FireEvent("refreshAll")
				else
					element.root:FireEvent("refreshAll")
				end
			end,
			refresh = function(element)
				--this is called within the character sheet etc. Try to be more efficient about this at some point?
				element.children = CalculateChildren()
			end,
		},
		children = CalculateChildren(),
	}

	return resultPanel
	
end

--- Returns available choices for the given option slot, or nil if no choice is needed.
--- @param numOption number 1-based index of the option.
--- @param existingChoices table Current choices already made.
--- @return nil|table
function CharacterFeature:Choices(numOption, existingChoices)
	return nil
end

--- Returns how many choices this feature requires from the given creature.
--- @param creature creature
--- @return number
function CharacterFeature:NumChoices(creature)
	return 0
end

--- Appends this feature to the result list of available choices.
--- @param choices table Current choices context.
--- @param result CharacterFeature[]
function CharacterFeature:FillChoice(choices, result)
	result[#result+1] = self
end

--- Recursively appends all features (including sub-features) to result.
--- @param choices table
--- @param result CharacterFeature[]
function CharacterFeature:FillFeaturesRecursive(choices, result)
	result[#result+1] = self
end

--- Calls fn on this feature and all nested features recursively.
--- @param fn fun(feature: CharacterFeature): nil
function CharacterFeature:VisitRecursive(fn)
	fn(self)
end

--- Creates a custom dropdown panel for this feature, or returns nil for the default.
--- @return nil|Panel
function CharacterFeature:CreateDropdownPanel()
    return nil
end

--- Returns true if this feature type provides a custom dropdown panel.
--- @return boolean
function CharacterFeature:HasCustomDropdownPanel()
    return false
end
