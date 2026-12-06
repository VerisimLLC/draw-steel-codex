local mod = dmhub.GetModLoading()

--- @class ActivatedAbilityRecoverySelectionBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityRecoverySelectionBehavior
--- @field aiChooser nil|fun(behavior: ActivatedAbilityRecoverySelectionBehavior, ability: ActivatedAbility, casterToken: CharacterToken, targetTokenids: string[], effectTargets: table<string, table<string, boolean>>, recoveryTargets: table<string, number>)
ActivatedAbilityRecoverySelectionBehavior = RegisterGameType("ActivatedAbilityRecoverySelectionBehavior", "ActivatedAbilityBehavior")

ActivatedAbilityRecoverySelectionBehavior.summary = "Recovery Selection"

--How many of the enhancements picked cost nothing, as if that much of the heroic resource had
--already been spent. Godsworn's Healing Gift uses Healing Grace "as if you had spent 1 piety": 1.
ActivatedAbilityRecoverySelectionBehavior.freeEnhancements = 0

--Optional hook for a caster the AI drives: function(behavior, ability, casterToken,
--targetTokenids, effectTargets, recoveryTargets). It picks the paid extras by
--setting effectTargets[charid][effectOrConditionId] = true and
--recoveryTargets[charid] = number of Recoveries. Hero AI sets it.

ActivatedAbility.RegisterType
{
	id = 'recoverySelection',
	text = 'Recovery Selection',
	createBehavior = function()
		return ActivatedAbilityRecoverySelectionBehavior.new{
		}
	end
}

function ActivatedAbilityRecoverySelectionBehavior:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)
	result[#result+1] = gui.Panel{
		classes = { "formPanel" },
		gui.Label{ classes = { "formLabel" }, text = "Free Enhancements:" },
		gui.Input{
			classes = { "formInput" },
			text = tostring(self.freeEnhancements),
			change = function(element)
				self.freeEnhancements = math.max(0, math.tointeger(tonumber(element.text) or 0) or 0)
				element.text = tostring(self.freeEnhancements)
			end,
		},
	}
	return result
end

function ActivatedAbilityRecoverySelectionBehavior:Cast(ability, casterToken, targets, options)

    local targetTokenids = ActivatedAbility.GetTokenIds(targets) or {}

    local finished = false
    local canceled = false

    local effectTargets = {}
    local recoveryTargets = {}

    for _, tok in pairs(targetTokenids) do
        local token = dmhub.GetTokenById(tok)
        --nil when the target left the map (deleted/despawned) after it was targeted.
        if token ~= nil and token.valid then
            effectTargets[token.charid] = {}
            recoveryTargets[token.charid] = 1
        end
    end

    local calcCost = function()
        local numEffects = 0
        local numRecovery = 0
        local numTargets = 0
        for token, recoveries in pairs(recoveryTargets) do
            numRecovery = numRecovery + recoveries
            numTargets = numTargets + 1
        end

        for _, effects in pairs(effectTargets) do
            for _, value in pairs(effects) do
                if value then
                    numEffects = numEffects + 1
                end
            end
        end

        local enhancements = max(0, numTargets - 1) + max(0, numRecovery - numTargets) + numEffects
        return max(0, enhancements - self.freeEnhancements)
    end

    local recoveryid = nil
    ---@type CharacterResource?
    local recoveryInfo = nil
    local resourcesTable = dmhub.GetTable(CharacterResource.tableName)
    for k,v in unhidden_pairs(resourcesTable) do
        if v.name == "Recovery" then
            recoveryid = k
            recoveryInfo = v
        end
    end
    if recoveryInfo == nil then
        return
    end

    local conditionsTable = dmhub.GetTable(CharacterCondition.tableName)
    local ongoingEffectsTable = dmhub.GetTable(CharacterOngoingEffect.tableName)

    -- References to the cost label and Submit button for refreshing.
    local costLabelElement = nil
    local submitElement = nil

    local function cannotAfford()
        return calcCost() > casterToken.properties:GetHeroicOrMaliceResourcesAvailableToSpend()
    end

    --Under "Strictly Enforce Action Economy and Resource Costs" a player cannot
    --submit choices costing more than they can spend (the spend would clamp at 0,
    --making the extras free). Otherwise the red cost label is only a warning.
    local function submitBlocked()
        return StrictActionEconomyEnforced() and cannotAfford()
    end

    local function refreshCostLabel()
        if submitElement ~= nil then
            submitElement:SetClass("recovery-submit-disabled", submitBlocked())
        end
        if costLabelElement == nil then
            return
        end
        local cost = calcCost()
        costLabelElement.text = string.format("%s Cost: %s", casterToken.properties:GetHeroicResourceName(), cost)
        if self.freeEnhancements > 0 then
            costLabelElement.text = string.format("%s (%d free)", costLabelElement.text, self.freeEnhancements)
        end
        costLabelElement:SetClass("recovery-cannot-afford", cannotAfford())
    end

    --- @param token CharacterToken
    local CreateTokenPanel = function(token)

        local targetCurrentEffects = token.properties:ActiveOngoingEffects()
        local targetCurrentConditions = token.properties:try_get("inflictedConditions", {})

        -- Build effect/condition chips for this token.
        local effectChips = {}

        for _, effect in ipairs(targetCurrentEffects) do
            if effect.removeAtNextTurnEnd or effect.removeOnSave then
                local capturedEffect = effect
                local effectName = ongoingEffectsTable[effect.ongoingEffectid].name

                local effectInfo = ongoingEffectsTable[effect.ongoingEffectid]
                local effectDesc = ""
                if effectInfo.condition ~= nil and effectInfo.condition ~= "none" and conditionsTable[effectInfo.condition] ~= nil then
                    effectDesc = conditionsTable[effectInfo.condition].description or ""
                end

                effectChips[#effectChips+1] = gui.Panel{
                    classes = {"recovery-chip"},
                    flow = "horizontal",

                    press = function(element)
                        if effectTargets[token.charid][capturedEffect.ongoingEffectid] then
                            effectTargets[token.charid][capturedEffect.ongoingEffectid] = nil
                            element:SetClass("recovery-chip-selected", false)
                        else
                            effectTargets[token.charid][capturedEffect.ongoingEffectid] = true
                            element:SetClass("recovery-chip-selected", true)
                        end
                        refreshCostLabel()
                    end,

                    hover = function(element)
                        if effectDesc ~= "" then
                            gui.Tooltip(effectDesc)(element)
                        end
                    end,

                    gui.Label{
                        classes = {"recovery-chip-label"},
                        text = string.format("End: %s", effectName),
                    },
                }
            end
        end

        for id, details in pairs(targetCurrentConditions) do
            if details.duration == "save" or details.duration == "eot" or string.lower(conditionsTable[id].name) == "prone" then
                local capturedId = id
                local condName = conditionsTable[id].name

                local condDesc = conditionsTable[id].description or ""

                effectChips[#effectChips+1] = gui.Panel{
                    classes = {"recovery-chip"},
                    flow = "horizontal",

                    press = function(element)
                        if effectTargets[token.charid][capturedId] then
                            effectTargets[token.charid][capturedId] = nil
                            element:SetClass("recovery-chip-selected", false)
                        else
                            effectTargets[token.charid][capturedId] = true
                            element:SetClass("recovery-chip-selected", true)
                        end
                        refreshCostLabel()
                    end,

                    hover = function(element)
                        if condDesc ~= "" then
                            gui.Tooltip(condDesc)(element)
                        end
                    end,

                    gui.Label{
                        classes = {"recovery-chip-label"},
                        text = string.format("End: %s", condName),
                    },
                }
            end
        end

        -- Build numbered recovery chips (1 through available recoveries).
        local availableRecoveries = math.tointeger(max(0, (token.properties:GetResources()[recoveryid] or 0) - (token.properties:GetResourceUsage(recoveryid, recoveryInfo.usageLimit) or 0)))
        local recoveryNumChips = {}
        local recoveryChipElements = {}

        for i = 1, availableRecoveries do
            local num = i
            recoveryNumChips[#recoveryNumChips+1] = gui.Panel{
                classes = {"recovery-num-chip"},
                flow = "horizontal",

                press = function(element)
                    local minRecoveries = 1
                    -- Clicking the currently highest selected chip deselects to minimum.
                    if recoveryTargets[token.charid] == num then
                        recoveryTargets[token.charid] = minRecoveries
                    else
                        recoveryTargets[token.charid] = num
                    end
                    local selected = recoveryTargets[token.charid]
                    for j, el in ipairs(recoveryChipElements) do
                        el:SetClass("recovery-num-chip-selected", j <= selected)
                    end
                    refreshCostLabel()
                end,

                create = function(element)
                    recoveryChipElements[#recoveryChipElements+1] = element
                    if num <= (recoveryTargets[token.charid] or 0) then
                        element:SetClass("recovery-num-chip-selected", true)
                    end
                end,

                gui.Label{
                    classes = {"recovery-num-chip-label"},
                    text = tostring(num),
                },
            }
        end

        local tokenPanel = gui.Panel{
            classes = {"recovery-token-row"},

            -- Token portrait with hover tooltip.
            gui.Panel{
                classes = {"recovery-token-portrait"},
                bgimage = "panels/square.png",

                gui.CreateTokenImage(token),

                hover = function(element)
                    local staminaString = string.format("Current Stamina: %d / %d", math.tointeger(token.properties:CurrentHitpoints()), math.tointeger(token.properties:MaxHitpoints()))
                    local recoveryString = string.format("Recoveries Available: %d", math.tointeger(availableRecoveries))
                    local tooltip = string.format("%s\n%s\n%s", token.name, staminaString, recoveryString)
                    gui.Tooltip(tooltip)(element)
                end,
            },

            -- Token name, recovery chips, and effect chips.
            gui.Panel{
                classes = {"recovery-token-info"},

                gui.Label{
                    classes = {"recovery-token-name"},
                    text = token.name,
                },

                gui.Panel{
                    classes = {"recovery-count-row"},

                    gui.Label{
                        classes = {"recovery-count-label-text"},
                        text = "Recoveries:",
                    },

                    gui.Panel{
                        classes = {"recovery-num-chips-wrap"},
                        children = recoveryNumChips,
                    },
                },

                -- Condition/effect chips.
                gui.Panel{
                    classes = {"recovery-chips-wrap"},
                    children = effectChips,
                },
            },
        }

        return tokenPanel
    end

    -- Build the list of token panels.
    local tokenPanels = {}
    for _, tok in pairs(targetTokenids) do
        local token = dmhub.GetTokenById(tok)
        if token ~= nil and token.valid then
            tokenPanels[#tokenPanels+1] = CreateTokenPanel(token)
        end
    end

    -- Assemble main content.
    local mainChildren = {}

    mainChildren[#mainChildren+1] = gui.Label{
        classes = {"recovery-title"},
        text = ability.name or "Select Recovery Options",
    }

    mainChildren[#mainChildren+1] = gui.Label{
        classes = {"recovery-cost-label"},

        create = function(element)
            costLabelElement = element
            refreshCostLabel()
        end,
    }

    mainChildren[#mainChildren+1] = gui.Panel{ classes = {"recovery-divider"} }

    mainChildren[#mainChildren+1] = gui.Panel{
        classes = {"recovery-tokens-list"},
        children = tokenPanels,
    }

    mainChildren[#mainChildren+1] = gui.Panel{ classes = {"recovery-divider"} }

    mainChildren[#mainChildren+1] = gui.Panel{
        classes = {"recovery-button-row"},
        gui.Panel{
            classes = {"recovery-submit"},
            create = function(element)
                submitElement = element
                refreshCostLabel()
            end,
            hover = function(element)
                if submitBlocked() then
                    gui.Tooltip(string.format("Not enough %s", casterToken.properties:GetHeroicResourceName()))(element)
                end
            end,
            press = function(element)
                if submitBlocked() then
                    return
                end
                finished = true
                gui.CloseModal()
            end,
            gui.Label{
                classes = {"recovery-button-label"},
                text = "Submit",
            },
        },
        gui.Panel{
            classes = {"recovery-cancel"},
            escapeActivates = true,
            escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
            press = function(element)
                finished = true
                canceled = true
                gui.CloseModal()
            end,
            gui.Label{
                classes = {"recovery-button-label"},
                text = "Cancel",
            },
        },
    }

    local resultPanel = gui.Panel{
        flow = "vertical",
        draggable = true,
        drag = function(element)
            element.x = element.xdrag
            element.y = element.ydrag
        end,
        bgimage = "panels/square.png",
        bgcolor = "#040807",
        border = 1,
        borderColor = "#5C3D10",
        cornerRadius = 6,
        width = 520,
        height = "auto",
        pad = 12,

        styles = {
            {
                selectors = {"label", "recovery-title"},
                fontFace = "Berling",
                fontSize = 18,
                color = "#5C6860",
                width = "auto",
                height = "auto",
                halign = "left",
                bmargin = 2,
            },
            {
                selectors = {"label", "recovery-cost-label"},
                fontFace = "Berling",
                fontSize = 14,
                color = "#FFFEF8",
                width = "auto",
                height = "auto",
                halign = "left",
                bmargin = 2,
                bold = true,
            },
            {
                selectors = {"label", "recovery-cost-label", "recovery-cannot-afford"},
                color = "#D53031",
            },
            {
                selectors = {"panel", "recovery-divider"},
                width = "100%",
                height = 1,
                bgimage = "panels/square.png",
                bgcolor = "#5C3D10",
                vmargin = 8,
            },
            {
                selectors = {"panel", "recovery-tokens-list"},
                width = "100%",
                height = "auto",
                flow = "vertical",
                bmargin = 2,
            },
            {
                selectors = {"panel", "recovery-token-row"},
                width = "100%",
                height = "auto",
                flow = "horizontal",
                vmargin = 6,
            },
            {
                selectors = {"panel", "recovery-token-portrait"},
                width = 56,
                height = 56,
                bgcolor = "black",
                cornerRadius = 6,
                halign = "left",
                valign = "top",
                rmargin = 10,
            },
            {
                selectors = {"panel", "recovery-token-info"},
                width = "100% -70",
                height = "auto",
                flow = "vertical",
                halign = "left",
                valign = "top",
            },
            {
                selectors = {"label", "recovery-token-name"},
                fontFace = "Berling",
                fontSize = 15,
                color = "#FFFEF8",
                width = "auto",
                height = "auto",
                halign = "left",
                bold = true,
                bmargin = 2,
            },
            {
                selectors = {"panel", "recovery-count-row"},
                width = "auto",
                height = "auto",
                flow = "horizontal",
                halign = "left",
                bmargin = 4,
            },
            {
                selectors = {"label", "recovery-count-label-text"},
                fontFace = "Berling",
                fontSize = 13,
                color = "#C49A5A",
                width = "auto",
                height = "auto",
                valign = "center",
                rmargin = 6,
            },
            {
                selectors = {"panel", "recovery-num-chips-wrap"},
                width = "auto",
                height = "auto",
                flow = "horizontal",
                wrap = true,
                valign = "center",
            },
            {
                selectors = {"panel", "recovery-num-chip"},
                width = 26,
                height = 22,
                halign = "left",
                valign = "center",
                hmargin = 2,
                flow = "horizontal",
                bgimage = "panels/square.png",
                border = 1,
                borderColor = "#5C6860",
                bgcolor = "clear",
                cornerRadius = 4,
            },
            {
                selectors = {"panel", "recovery-num-chip", "hover"},
                brightness = 1.3,
                transitionTime = 0.15,
            },
            {
                selectors = {"panel", "recovery-num-chip", "recovery-num-chip-selected"},
                borderColor = "#966D4B",
                bgcolor = "#5C3D10",
            },
            {
                selectors = {"label", "recovery-num-chip-label"},
                fontFace = "Berling",
                fontSize = 12,
                color = "#FFFEF8",
                width = "auto",
                height = "auto",
                halign = "center",
                valign = "center",
            },
            {
                selectors = {"panel", "recovery-chips-wrap"},
                width = "100%",
                height = "auto",
                flow = "horizontal",
                wrap = true,
            },
            {
                selectors = {"panel", "recovery-chip"},
                height = "auto",
                minHeight = 22,
                width = "auto",
                halign = "left",
                valign = "top",
                hpad = 8,
                vpad = 4,
                margin = 3,
                flow = "horizontal",
                bgimage = "panels/square.png",
                border = 1,
                borderColor = "#5C6860",
                bgcolor = "clear",
                cornerRadius = 4,
            },
            {
                selectors = {"panel", "recovery-chip", "hover"},
                brightness = 1.3,
                transitionTime = 0.15,
            },
            {
                selectors = {"panel", "recovery-chip", "recovery-chip-selected"},
                borderColor = "#966D4B",
                bgcolor = "#5C3D10",
            },
            {
                selectors = {"label", "recovery-chip-label"},
                fontFace = "Berling",
                fontSize = 13,
                color = "#FFFEF8",
                width = "auto",
                height = "auto",
                valign = "center",
            },
            {
                selectors = {"panel", "recovery-button-row"},
                width = "100%",
                height = "auto",
                flow = "horizontal",
                halign = "right",
                tmargin = 4,
            },
            {
                selectors = {"panel", "recovery-submit"},
                width = 130,
                height = 30,
                halign = "right",
                rmargin = 8,
                bgimage = "panels/square.png",
                bgcolor = "#040807",
                border = 1,
                borderColor = "#966D4B",
                cornerRadius = 4,
            },
            {
                selectors = {"panel", "recovery-submit", "~recovery-submit-disabled", "hover"},
                brightness = 1.25,
                transitionTime = 0.1,
            },
            {
                selectors = {"panel", "recovery-submit", "recovery-submit-disabled"},
                opacity = 0.4,
            },
            {
                selectors = {"label", "recovery-button-label", "parent:recovery-submit-disabled"},
                opacity = 0.4,
            },
            {
                selectors = {"panel", "recovery-cancel"},
                width = 130,
                height = 30,
                halign = "right",
                bgimage = "panels/square.png",
                bgcolor = "#040807",
                border = 1,
                borderColor = "#5C6860",
                cornerRadius = 4,
            },
            {
                selectors = {"panel", "recovery-cancel", "hover"},
                brightness = 1.25,
                transitionTime = 0.1,
            },
            {
                selectors = {"label", "recovery-button-label"},
                fontFace = "Berling",
                fontSize = 13,
                color = "#FFFEF8",
                width = "auto",
                height = "auto",
                halign = "center",
                valign = "center",
            },
        },

        children = mainChildren,
    }

    --A caster the AI drives (Hero AI) has nobody to answer the dialog. It takes
    --one Recovery for each target, plus any paid extras aiChooser picks.
    if creature.IsTokenAIControlled(casterToken.charid) then
        local chooser = rawget(ActivatedAbilityRecoverySelectionBehavior, "aiChooser")
        if chooser ~= nil then
            local ok, err = pcall(chooser, self, ability, casterToken, targetTokenids, effectTargets, recoveryTargets)
            if not ok then
                print("RecoverySelection: aiChooser failed:", err)
            end
        end
        --the dialog is never shown; destroy it so it is not reported as orphaned.
        resultPanel:DestroySelf()
        finished = true
    else
        gui.ShowModal(resultPanel)
    end

    while not finished do
        coroutine.yield(0.1)
    end

    --Canceling cancels the whole ability, not just this behavior: nothing was
    --spent and nothing happened, so the cast must not consume the ability's
    --usage charge or its action either. A bare return left the cast running and
    --FinishCast paid for it anyway. Abort first, commit after -- the same order
    --the power roll (MCDMAbilityRollBehavior) and jump behaviors use.
    if canceled then
        options.abort = true
        options.stopProcessing = true
        return
    end

    ability:CommitToPaying(casterToken, options)

    for _, tok in pairs(targetTokenids) do
        local token = dmhub.GetTokenById(tok)
        --the modal above waits on the user, so a target can leave the map meanwhile.
        if token ~= nil and token.valid then
            local targetCreature = token.properties
            local numRecoveries = recoveryTargets[token.charid] or 0
            if numRecoveries > 0 then
                local maySpendRecovery = DeepCopy(MCDMUtils.GetStandardAbility("Prompt Spend Recovery"))
                AbilityUtils.DeepReplaceAbility(maySpendRecovery, "<<numrecoveries>>", string.format("%d", numRecoveries))
                ActivatedAbilityInvokeAbilityBehavior.ExecuteInvoke(token, maySpendRecovery, token, "self", options.symbols, options)
            end

            for effectId, value in pairs(effectTargets[token.charid] or {}) do
                if value then
                    if conditionsTable[effectId] then
                        token:ModifyProperties{
                            description = "Remove Condition",
                            execute = function()
                                targetCreature:InflictCondition(effectId, {purge = true})
                            end,
                        }
                    elseif ongoingEffectsTable[effectId] then
                        token:ModifyProperties{
                            description = "Purge Effects",
                            execute = function()
                                targetCreature:RemoveOngoingEffect(effectId)
                            end,
                        }
                    end
                end
            end
        end
    end

    casterToken:ModifyProperties{
        description = "Change Heroic Resource",
        execute = function()
            local cost = calcCost()
            casterToken.properties:ConsumeResource(CharacterResource.heroicResourceId, "unbounded", cost)
        end,
    }

end
