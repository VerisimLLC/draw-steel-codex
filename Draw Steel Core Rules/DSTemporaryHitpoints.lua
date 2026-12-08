local mod = dmhub.GetModLoading()

--- The Draw Steel words the Block Editor shows in its formula boxes, shared by
--- every Draw Steel block. Declared in this file because it is the first Draw
--- Steel file to register a block; the rest (BlockTiers, MCDMAbilityRollBehavior,
--- MCDMAbilityBlocks, Draw Steel Ability Behaviors) load after it.
--- @class DSBlockWords
--- @field formulaWho string a formula box's "Who:" line: whose numbers a plain name reads
--- @field forcedDistanceWho string the same, for a forced movement distance (it reads the target's Stability)
DSBlockWords = {
	formulaWho = "Worked out for you, the creature using the ability: Might is yours, Target.Stamina is the target's.",
	forcedDistanceWho = "Worked out for you, the creature using the ability: Might is yours, Target.Stability is the target's.",
}

--- @param granterTokenId nil|string Tokenid of whoever granted this temporary stamina.
--- Recorded as the source so damage it absorbs is credited to them as damagePrevention.
function creature:GrantTemporaryStamina(amount, note, granterTokenId)
	if self:TemporaryHitpoints() > amount then
		return
	end

	self:SetTemporaryHitpoints(amount, note, { source = granterTokenId })

    self:DispatchEvent("gaintempstamina", {})
end


--- @class ActivatedAbilityTemporaryStaminaChatMessage: GameType
--- @field new fun(o?: table): ActivatedAbilityTemporaryStaminaChatMessage
--- @field ability ActivatedAbility
--- @field amount number Temporary stamina granted.
ActivatedAbilityTemporaryStaminaChatMessage = RegisterGameType("ActivatedAbilityTemporaryStaminaChatMessage")
ActivatedAbilityTemporaryStaminaChatMessage.amount = 0
ActivatedAbilityTemporaryStaminaChatMessage.chatMessage = ""
ActivatedAbilityTemporaryStaminaChatMessage.casterid = ""
ActivatedAbilityTemporaryStaminaChatMessage.targetids = {}

function ActivatedAbilityTemporaryStaminaChatMessage:Render(message)
    local token = self:GetCasterToken()

    if token == nil or (not token.valid) then
        return gui.Panel{
            width = 0, height = 0,
        }
    end

    local targetTokenPanels = {}
    for _,tok in ipairs(self:GetTargetTokens()) do
        if tok.valid then
            targetTokenPanels[#targetTokenPanels+1] = gui.CreateTokenImage(tok, {
                width = 28,
                height = 28,
                valign = "center",
                halign = "left",
                interactable = true,
                hover = gui.Tooltip(tok.name),
            })
        end
    end

    local detailLabel = gui.Label{
        classes = {"action-log-detail", "sizeXs", "fg"},
        text = self.chatMessage,
    }

    local staminaLabel = gui.Label{
        classes = {"action-log-subtext", "sizeXxs", "fgMuted"},
        text = string.format("%d temporary stamina", self.amount),
    }

    local targetsPanel = nil
    if #targetTokenPanels > 0 then
        targetsPanel = gui.Panel{
            floating = true,
            width = "auto",
            height = "auto",
            halign = "right",
            valign = "top",
            flow = "horizontal",
            wrap = true,
            maxWidth = 90,
            rmargin = 6,
            tmargin = 2,
            children = targetTokenPanels,
        }
    end

    local card = CreateActionLogCard{
        token = token,
        content = {detailLabel, staminaLabel, targetsPanel},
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

function ActivatedAbilityTemporaryStaminaChatMessage:GetCasterToken()
    return dmhub.GetCharacterById(self.casterid)
end

--- @return CharacterToken[]
function ActivatedAbilityTemporaryStaminaChatMessage:GetTargetTokens()
    local result = {}
    for i,tokenid in ipairs(self.targetids) do
        result[#result+1] = dmhub.GetCharacterById(tokenid)
    end
    return result
end



--- @class ActivatedAbilityGrantTemporaryStaminaBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityGrantTemporaryStaminaBehavior
--- @field stamina number|string GoblinScript expression for the temporary stamina amount to grant (the default is the number 5).
--- Behavior that grants temporary stamina (temporary hit points) to the target.
ActivatedAbilityGrantTemporaryStaminaBehavior = RegisterGameType("ActivatedAbilityGrantTemporaryStaminaBehavior", "ActivatedAbilityBehavior")

ActivatedAbility.RegisterType
{
	id = 'grant_temporary_stamina',
	text = 'Grant Temporary Stamina',
	createBehavior = function()
		return ActivatedAbilityGrantTemporaryStaminaBehavior.new{
		}
	end
}

ActivatedAbilityGrantTemporaryStaminaBehavior.summary = 'Grant Temporary Stamina'
ActivatedAbilityGrantTemporaryStaminaBehavior.stamina = 5
ActivatedAbilityGrantTemporaryStaminaBehavior.chatMessage = ""


function ActivatedAbilityGrantTemporaryStaminaBehavior:Cast(ability, casterToken, targets, options)
    if #targets == 0 then
        return
    end

    local logMessage = nil
    if self.chatMessage ~= "" then
        logMessage = ActivatedAbilityTemporaryStaminaChatMessage.new{
            ability = ability,
            amount = 0,
            chatMessage = self.chatMessage,
            casterid = casterToken.id,
            targetids = {},
        }
        for _,target in ipairs(targets) do
            logMessage.targetids[#logMessage.targetids+1] = target.token.id
        end
    end

    local granted = false

    for _,target in ipairs(targets) do
        ---@type string|number
        local roll = dmhub.EvalGoblinScript(self.stamina, casterToken.properties:LookupSymbol(options.symbols), string.format("Grant stamina roll for %s", ability.name))
        if tonumber(roll) == nil then
            ---@type number?
            local result = nil
            local canceled = false
            local rollid = gamehud.rollDialog.data.ShowDialog{
                title = "Grant Stamina",
                description = string.format("Roll to grant stamina"),
                roll = roll,
                creature = casterToken.properties,
                skipDeterministic = true,
                type = "custom",

                cancelRoll = function()
                    canceled = true
                end,
                completeRoll = function(rollInfo)
                    result = rollInfo.total
                end,
            }

            while canceled == false and result == nil do
                coroutine.yield(0.1)
            end

            if tonumber(result) == nil then
                break
            end

            roll = result --[[@as number]] --non-nil: a nil total broke out above.
        end

        if logMessage ~= nil then
            --roll is numeric here: a non-numeric roll was replaced by the dialog's total or broke out above.
            logMessage.amount = tonumber(roll) --[[@as number]]
        end

        ability.RecordTokenMessage(target.token, options, string.format("%d temporary stamina", tonumber(roll)))
        target.token:ModifyProperties{
            description = "Grant Temporary Stamina",
            execute = function()
                target.token.properties:GrantTemporaryStamina(tonumber(roll), nil, casterToken.charid)
            end,
        }
        granted = true
    end

    if logMessage ~= nil and logMessage.amount > 0 then
        chat.SendCustom(logMessage)
        GameSystem.NotifyPlayObservers("typedmessage", logMessage.chatMessage)
    end

    if granted then
        ability:CommitToPaying(casterToken, options)
    end
end

function ActivatedAbilityGrantTemporaryStaminaBehavior:EditorItems(parentPanel)
    local result = {}

    self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)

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

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Stamina:",
        },
        gui.GoblinScriptInput{
            value = self.stamina,
            change = function(element)
                self.stamina = element.value
            end,

			documentation = {
				help = string.format("This GoblinScript determines the amount of temporary stamina to grant"),
				output = "roll",
				examples = {
					{
						script = "8",
						text = "8 temporary stamina is granted.",
					},
					{
						script = "2*Reason",
						text = "Twice the caster's Reason is granted as temporary stamina.",
					},
					{
						script = "2d6",
						text = "2d6 Temporary Stamina is granted.",
					},
				},
				subject = creature.helpSymbols,
				subjectDescription = "The creature that is using the ability.",
				symbols = ActivatedAbility.helpCasting,
			},
        }
    }

    return result
end
--Block Editor block (DMHub Utils/BlockBehaviors.lua); the chat message is kept as saved.
Block.RegisterBehaviorBlock{
    id = "ability.tempstamina",
    family = "step",
    group = "help",
    label = "Temporary Stamina",
    desc = "The target, or you, gains temporary Stamina.",
    sentence = { "Give ", { slot = "who" }, " ", { slot = "amount" }, " temporary Stamina" },
    slots = {
        who = Block.WhoSlot(),
        amount = { kind = "formula", style = "formula", default = "5", amount = true, title = "Temporary Stamina", help = "How much temporary Stamina each target gains.", who = DSBlockWords.formulaWho },
    },
    fits = { "step" },
    order = 210,
    claims = { "ActivatedAbilityGrantTemporaryStaminaBehavior" },
    fields = {
        who = Block.WhoField(),
        amount = { field = "stamina", default = 5 },
    },
}
