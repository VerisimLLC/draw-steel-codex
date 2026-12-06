local mod = dmhub.GetModLoading()

--- @class creature
--- @field turnDamageInstances? {turnid: any, entries: table<string, {raw: number, landed: number}>} Running damage totals this combat turn for "One Damage Instance per Turn" damage behaviors, keyed by "<ability guid>:<damage type>". See ActivatedAbilityDamageBehavior:TurnInstanceRecord.

ActivatedAbility.RegisterType
{
	id = 'damage',
	text = 'Damage',
	canHaveDC = true,
	createBehavior = function()
		return ActivatedAbilityDamageBehavior.new{
			roll = "1d6",
		}
	end
}

ActivatedAbilityDamageBehavior.summary = 'Damage'

function ActivatedAbilityDamageBehavior:SummarizeBehavior(ability, creatureLookup)
	return string.format("%s Damage", dmhub.NormalizeRoll(dmhub.EvalGoblinScript(self.roll, creatureLookup, string.format("Damage roll for %s", ability.name))))
end


function ActivatedAbilityDamageBehavior:AccumulateSavingThrowConsequence(ability, casterToken, targets, consequences, options)
	local tokenids = ActivatedAbility.GetConsequenceTokenIds(self, ability, casterToken, targets)
	if tokenids == false then
		return
	end

	consequences.damage = consequences.damage or {}
	consequences.damage[#consequences.damage+1] = {
		amount = dmhub.NormalizeRoll(dmhub.EvalGoblinScript(self.roll, casterToken.properties:LookupSymbol(options.symbols or {}), string.format("Damage roll for %s", ability.name))),
		damageType = self:EffectiveDamageType(ability, options),
		success = self.dcsuccess,
		tokens = tokenids,
	}
end

--One entry of Cast's targetGroups: the targets sharing one damage roll.
---@class AbilityDamageTargetGroup
---@field targets table[]
---@field roll string
---@field count integer

function ActivatedAbilityDamageBehavior:Cast(ability, casterToken, targets, options)
	if #targets == 0 then
		return
	end

	local casterName = creature.GetTokenDescription(casterToken)

	local dcaction = nil
	local tokenids = ActivatedAbility.GetTokenIds(targets)

	local targetGroups = {}

    --If logActorCondition is set and this creature has that condition, the action log
    --card shows whoever inflicted it (e.g. the grabber, when a grabbed creature takes
    --the damage).
    local logActorId = casterToken.charid
    if self.logActorCondition ~= "" then
        local entry = casterToken.properties:try_get("inflictedConditions", {})[self.logActorCondition]
        if entry ~= nil and entry.casterInfo ~= nil and entry.casterInfo.tokenid ~= nil then
            logActorId = entry.casterInfo.tokenid
        end
    end

    local logMessage = nil
    if string.trim(self.chatMessage) ~= "" then
        logMessage = ActivatedAbilityDamageChatMessage.new{
            amount = 0,
            damageType = self:EffectiveDamageType(ability, options),
            chatMessage = self.chatMessage,
            casterid = logActorId,
            targetids = tokenids,
        }
    end

	if self:try_get('separateRolls') then
		---@type AbilityDamageTargetGroup
		local prevGroup = nil
		local prevTargetToken = nil
		for i,target in ipairs(targets) do
            options.symbols.target = target.token.properties
	        local rollStr = self:DescribeRoll(casterToken.properties, ability, options)
            options.symbols.target = nil
			if prevTargetToken ~= nil and prevTargetToken.charid == target.token.charid then

				--merge multiples aimed at the same token together. This is e.g. when targeting multiple magic missiles at the same target.
				prevGroup.roll = string.format("%s + %s", prevGroup.roll, rollStr)
				prevGroup.count = prevGroup.count + 1
			else
				prevTargetToken = target.token
				prevGroup = { targets = {target}, roll = rollStr, count = 1 }
				targetGroups[#targetGroups+1] = prevGroup
			end
		end
	else
	    local rollStr = self:DescribeRoll(casterToken.properties, ability, options)
		targetGroups = { { targets = targets, roll = rollStr, count = 1 } }
	end

	for i,targetGroup in ipairs(targetGroups) do
		local targets = targetGroup.targets
		local rollCanceled = false
		local rollComplete = false

		local symbols = DeepCopy(options.symbols or {})

		if #targets == 1 and targets[1].token ~= nil and targets[1].token.properties ~= nil then
			--Set target as creature properties
			symbols.target = targets[1].token.properties
		end

		--target hints for the dialog to set up. These show things like expected damage.
		local targetHints = {}

		for i,target in ipairs(targets) do
			local hit = true
			local half = false
			if dcaction ~= nil then
				local outcome = dcaction.info:GetTokenOutcome(target.token.charid)
				self:RecordOutcomeToApplyToTable(target.token, options, outcome)
				if outcome ~= nil and outcome.success then
					hit = false
				end

				if hit then
					self:RecordHitTarget(target.token, options, {failedSave = true})
				elseif self.dcsuccess == "half" then
					half = true
				end
			end

			if hit or half then
				targetHints[#targetHints+1] = {
					charid = target.token.charid,
					half = half,
				}
			end
		end

		local hasProjectile = false
		if ability.projectileObject ~= "none" then
			for i,target in ipairs(targets) do

				for j=1,targetGroup.count do
					hasProjectile = true
					Projectile.FireObject{
						ability = ability,
						casterToken = casterToken,
						targetToken = target.token,
						objectid = ability.projectileObject,
					}
				end
			end
		end


		local modifiers = casterToken.properties:GetDamageRollModifiers(nil, nil, {
			ability = ability,
			roll = targetGroup.roll,
			damageTypes = StringSet.new{ strings = { self:EffectiveDamageType(ability, options) } },
			symbols = {
				ability = GenerateSymbols(ability),
				cast = GenerateSymbols(options.symbols.cast),
			},
		})

        local title = string.format("%s: Roll for Damage", ability.name)
        local description = string.format("%s Damage Roll", ability.name)
        if self.titleText ~= "" then
            title = self.titleText
            description = ""
        end

        local rollStr = dmhub.EvalGoblinScript(targetGroup.roll, casterToken.properties:LookupSymbol(symbols), string.format("Damage roll for %s", ability.name))
        local isRolledDamage = not dmhub.IsRollDeterministic(rollStr)
        local damageDice = GameSystem.GetDamageDiceInRoll(rollStr)
		local rollid = nil
        print("ROLL:: SHOW", rollStr)

		--Acquire the embedded roll dialog, queuing behind any other ability
		--roll in progress. The helper installs the cast-aware HideAbility
		--OnFinishCast handler. See CharacterPanel.AcquireAbilityRollDialog.
		local dialog = CharacterPanel.AcquireAbilityRollDialog(casterToken, ability, options.symbols, {lock = true, renderAsAbility = true}, options)
		if dialog == nil or (not dialog.valid) or dialog.data == nil then
			return false
		end

		local dialogArgs = {
			title = title,
			description = description,
			roll = rollStr,
			modifiers = modifiers,
			creature = casterToken.properties,
			targetHints = targetHints,
			delayInstant = cond(hasProjectile, 2, 0),
			skipDeterministic = true,
			type = 'damage',
			--Keep the dialog up after the dice settle so the roll ends with an
			--Accept Result / Re-roll step, consistent with power rolls.
			showDialogDuringRoll = true,
			amendable = true,
			cancelRoll = function()
				rollCanceled = true
			end,
			completeRoll = function(rollInfo)
                rollComplete = true

				--if we target the same creature multiple times, coalesce into one.
				local targetEntries = {}
				for i,target in ipairs(targets) do
					local existingEntry = nil
					for _,entry in ipairs(targetEntries) do
						if entry.charid == target.token.charid then
							existingEntry = entry
							break
						end
					end

					if existingEntry then
						existingEntry.count = existingEntry.count+1
					else
						targetEntries[#targetEntries+1] = {
							charid = target.token.charid,
							token = target.token,
							count = 1,
						}
					end
				end
				



				for i,target in ipairs(targetEntries) do
					local targetCreature = target.token.properties


					if dcaction ~= nil then
						local success = dcaction.info:GetTokenResult(target.token.charid)
						if success ~= nil then

							targetCreature:TriggerEvent("saveagainstdamage", {
								attribute = creature.savingThrowInfo[self.dc].description,
								outcome = cond(success, "success", "failure"),
								attacker = GenerateSymbols(casterToken.properties),
							})
						end
					end
					
					--accumulate damageEntries into here so we can inflict them in one transaction at the end.
					local damageEntries = {}

					for catName,value in pairs(rollInfo.categories) do

						--Patron damage handling (Acolyte class). If the behavior's
						--damageType is "patron" (or the roll categorized damage as
						--"patron"), substitute the caster's patron-element damage
						--type and tag this damage event with patrondamage=true.
						--Falls back to "untyped" if the caster has no patron set.
						local catPatronDamage = false
						local effectiveCatName = catName
						if string.lower(tostring(catName)) == "patron" then
							catPatronDamage = true
							local resolved = nil
							if casterToken.properties.PatronDamageType ~= nil then
								resolved = casterToken.properties:PatronDamageType()
							end
							if type(resolved) == "string" and resolved ~= "" then
								effectiveCatName = string.lower(resolved)
							else
								effectiveCatName = "untyped"
								local cast = options.symbols and options.symbols.cast
								if cast == nil or not cast:try_get("_tmp_patronDamageWarned", false) then
									if cast ~= nil then cast._tmp_patronDamageWarned = true end
									print(string.format(
										"PATRON DAMAGE:: caster has no patron_damage_type set; emitting untyped for AbilityDamage on %s.",
										ability.name
									))
								end
							end
						end

						for j=1,target.count do

							local saveText = ''

							local damageAmount = value
							local damageMultiplier = 1

							local info = {
								damageMultiplier = 1,
								saveText = "",
							}

							if dcaction ~= nil then
								local dcinfo = dcaction.info.tokens[target.token.charid]
								local outcome = dcaction.info:GetTokenOutcome(target.token.charid)
								if outcome ~= nil then

									--call the game system to see how it resolves saving throw damage calculations like this.
									local calc = GameSystem.SavingThrowDamageCalculation(outcome, self.dcsuccess)
									for k,v in pairs(calc) do
										info[k] = v
									end

									--give "Damage after save" modifiers a chance to modify the damage multiplier.
									local symbols = {
										damagemultiplier = info.damageMultiplier,
										damageonsuccess = self.dcsuccess,
										damageonfailure = 1,
										success = outcome.success,
										roll = dcinfo.result,
										dc = dcaction.info.checks[1].dc,
										attrid = self.dc,
										damagetype = catName,
										damage = damageAmount,
									}

									local mods = targetCreature:GetActiveModifiers()
									for i,mod in ipairs(mods) do
										mod.mod:ModifyDamageAfterSave(mod, symbols, info)
									end

								end
							end

							if info.saveText ~= "" then
								info.saveText = "--" .. info.saveText
							end
							
							damageAmount = math.floor(damageAmount * info.damageMultiplier)

                            if damageAmount > 0 then
                                damageEntries[#damageEntries+1] = {
                                    amount = damageAmount,
                                    catName = effectiveCatName,
                                    patrondamage = catPatronDamage,
                                    desc = string.format("%s's %s%s", casterName, ability.name, info.saveText),
                                }

                                if logMessage ~= nil then
                                    logMessage.amount = damageAmount
                                    if effectiveCatName == "untyped" then
                                        logMessage.damageType = nil
                                    else
                                        logMessage.damageType = effectiveCatName
                                    end
                                end
                            end

							rollComplete = true
						end
					end

					if dcaction ~= nil then
						targetCreature:ClearMomentaryOngoingEffects()
					end

					for _,entry in ipairs(damageEntries) do
                        ability.RecordTokenMessage(target.token, options, string.format("%d %s damage", entry.amount, entry.catName or "untyped"))
                    end

					target.token:ModifyProperties{
						description = "Damaged",
						execute = function()
							for _,entry in ipairs(damageEntries) do
								--"One Damage Instance per Turn": this effect's earlier damage to this
								--target this turn and this damage are one instance, so immunity and
								--weakness apply once (e.g. Every Step... Death over several drags).
								local turnRecord = self:TurnInstanceRecord(ability, targetCreature, entry.catName)
								local continuesInstance = nil
								if turnRecord ~= nil and turnRecord.raw > 0 then
									continuesInstance = { raw = turnRecord.raw, landed = turnRecord.landed, sameTurn = true }
								end
								--abilitydamagecastid is only set for collision damage. It names the ability that
								--pushed the creature, so the damage adds to that ability's total.
								local res = targetCreature:InflictDamageInstance(entry.amount, entry.catName, ability.keywords, entry.desc, {attacker = casterToken.properties, ability = ability, hasability = true, pusher = options.symbols.pusher, cannotBeReduced = self:try_get("cannotBeReduced"), doesNotTrigger = self:try_get("doesNotTrigger"), hasrolleddamage = isRolledDamage, damagedice = damageDice, cast = options.symbols.cast, abilitydamagecastid = options.symbols.forcedmovementcastid, patrondamage = entry.patrondamage, continuesInstance = continuesInstance})
								if turnRecord ~= nil then
									turnRecord.raw = turnRecord.raw + entry.amount
									turnRecord.landed = turnRecord.landed + (res.damageDealt or 0)
								end
								options.symbols.cast:CountDamage(target.token, res.damageDealt, entry.amount, isRolledDamage, entry.patrondamage)
                                print("DAMAGE:: COUNT", res.damageDealt)
							end

						end,
					}
				end
			end
		}

		--Whoever started the cast can change the roll card's options just before it shows,
		--e.g. to put an already-rolled number in place of the dice. This runs after the dice
		--were noted above, so damage triggers still see what dice the damage came from.
		if options.adjustDamageRollDialog ~= nil then
			options.adjustDamageRollDialog(dialogArgs)
		end
		rollid = dialog.data.ShowDialog(dialogArgs)

		while not rollComplete do
			if rollCanceled then
				return
			end
			coroutine.yield(0.1)
		end

        ability:CommitToPaying(casterToken, options)

		if options ~= nil and options.complete ~= nil then

			--we did at least something for this so consider it complete
			options.complete()
			options.complete = nil
		end
	end

    if logMessage ~= nil and logMessage.amount > 0 then
        --send the chat message to the chat.
        chat.SendCustom(logMessage)
        GameSystem.NotifyPlayObservers("typedmessage", self.chatMessage)
    end

    self:PostBonusNote(casterToken, options)
end

--Optional condition id. When the creature making the damage roll has it, the action log
--shows whoever inflicted it. Set in the ability's data; there is no editor field.
ActivatedAbilityDamageBehavior.logActorCondition = ""

--Optional record-only log note for a bonus already folded into the roll (no extra damage instance).
--logNoteTitle names the source, logNoteDetail the bonus, logNoteAmount is a GoblinScript for its size.
ActivatedAbilityDamageBehavior.logNoteTitle = ""
ActivatedAbilityDamageBehavior.logNoteDetail = ""
ActivatedAbilityDamageBehavior.logNoteAmount = ""

--For a behavior with "One Damage Instance per Turn" (combinePerTurn), the running
--totals of this effect's damage to targetCreature this combat turn:
--{ raw = damage before immunity, landed = damage after it }. The caller adds each new
--part. Stored on the target (synced, and rolled back by Revert Turn) and cleared when the
--turn changes. Returns nil when the flag is off or there is no combat turn.
---@param ability ActivatedAbility
---@param targetCreature creature
---@param damageType string|nil
---@return {raw: number, landed: number}|nil
function ActivatedAbilityDamageBehavior:TurnInstanceRecord(ability, targetCreature, damageType)
	if not self:try_get("combinePerTurn", false) then
		return nil
	end

	local turnid = targetCreature:GetTurnId()
	if turnid == nil then
		return nil
	end

	local store = targetCreature:try_get("turnDamageInstances")
	if store == nil or store.turnid ~= turnid then
		store = { turnid = turnid, entries = {} }
		targetCreature.turnDamageInstances = store
	end

	local key = string.format("%s:%s", tostring(ability:try_get("guid") or ability.name), string.lower(tostring(damageType or "untyped")))
	local record = store.entries[key]
	if record == nil then
		record = { raw = 0, landed = 0 }
		store.entries[key] = record
	end
	return record
end

function ActivatedAbilityDamageBehavior:PostBonusNote(casterToken, options)
    if self.logNoteTitle == "" or self.logNoteAmount == "" then
        return
    end

    local amount = tonumber(dmhub.EvalGoblinScript(self.logNoteAmount, casterToken.properties:LookupSymbol(options.symbols or {}), "Damage log note amount")) or 0
    if amount <= 0 then
        return
    end

    --show the pusher (the source of the bonus) when there is one.
    local sourceToken = casterToken
    local pusher = options.symbols ~= nil and options.symbols.pusher or nil
    if pusher ~= nil and type(pusher) ~= "number" then
        sourceToken = dmhub.LookupToken(pusher) or casterToken
    end

    ActionLogNoteChatMessage.Post(sourceToken, self.logNoteTitle, string.format("%s +%d", self.logNoteDetail, amount))
end


--Modify Ability's "Damage Type: Add" can offer extra damage types as modes; when the caster
--picked one, that mode's type replaces self.damageType for this cast.
--- @param ability ActivatedAbility
--- @param options nil|table Cast options; options.symbols.mode is the chosen mode index.
--- @return string
function ActivatedAbilityDamageBehavior:EffectiveDamageType(ability, options)
	local mode = options ~= nil and options.symbols ~= nil and options.symbols.mode or nil
	if mode ~= nil and ability ~= nil and ability.multipleModes then
		local modeInfo = ability:try_get("modeList", {})[mode]
		if modeInfo ~= nil and modeInfo.damageType ~= nil then
			return modeInfo.damageType
		end
	end
	return self.damageType
end

--NOTE: casterCreature may be nil (currently not used at all)
function ActivatedAbilityDamageBehavior:DescribeRoll(casterCreature, ability, options)

	--don't break down goblin script for damage, unless it's a table.
	local roll = self.roll
	if type(roll) == "table" then
		roll = dmhub.EvalGoblinScript(roll, casterCreature:LookupSymbol(options.symbols), string.format("Damage roll for table for %s", ability.name))
	end

	return string.format("%s [%s%s]", roll, cond(self:try_get("magicalDamage", ability.isSpell), "magical ", ""), self:EffectiveDamageType(ability, options))
end

function ActivatedAbilityDamageBehavior:AccumulateDamageTypes(ability, result)
	result[#result+1] = self.damageType
end

--- @class ActivatedAbilityDamageChatMessage: GameType
--- @field new fun(o?: table): ActivatedAbilityDamageChatMessage
--- @field ability ActivatedAbility
ActivatedAbilityDamageChatMessage = RegisterGameType("ActivatedAbilityDamageChatMessage")
ActivatedAbilityDamageChatMessage.amount = 0
ActivatedAbilityDamageChatMessage.damageType = ""
ActivatedAbilityDamageChatMessage.chatMessage = ""
ActivatedAbilityDamageChatMessage.casterid = ""
ActivatedAbilityDamageChatMessage.targetids = {}

function ActivatedAbilityDamageChatMessage:Render(message)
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

    local damageTypeText = self.damageType
    if damageTypeText ~= "" then
        damageTypeText = " " .. damageTypeText
    end

    local messageText = string.format("%d%s damage", self.amount, damageTypeText)

    local detailLabel = gui.Label{
        classes = {"action-log-detail", "sizeXs", "fg"},
        text = self.chatMessage,
    }

    local damageLabel = gui.Label{
        classes = {"action-log-subtext", "sizeXxs", "fgMuted"},
        text = messageText,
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
        content = {detailLabel, damageLabel, targetsPanel},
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

function ActivatedAbilityDamageChatMessage:GetCasterToken()
    return dmhub.GetCharacterById(self.casterid)
end

--- @return CharacterToken[]
function ActivatedAbilityDamageChatMessage:GetTargetTokens()
    local result = {}
    for i,tokenid in ipairs(self.targetids) do
        result[#result+1] = dmhub.GetCharacterById(tokenid)
    end
    return result
end

--Block Editor block (DMHub Utils/BlockBehaviors.lua); fields it does not show are kept as saved.
Block.RegisterBehaviorBlock{
    id = "ability.damage",
    family = "step",
    group = "harm",
    label = "Deal damage",
    desc = "Deal damage to each target, or to you.",
    sentence = { "Deal ", { slot = "amount" }, " ", { slot = "damageType" }, " damage to ", { slot = "who" } },
    slots = {
        amount = { kind = "formula", style = "formula", default = "2", amount = true, dice = true, title = "Damage", help = "How much damage each target takes.", who = "Worked out for you, the creature using the ability: Might is yours, Target.Stamina is the target's." },
        damageType = {
            kind = "choice",
            default = "",
            empty = "+ type",
            options = function()
                --the game's own list (custom damage types included); "" is untyped.
                local result = { { id = "", text = "" } }
                for _, damageType in ipairs(Block.DamageTypes()) do
                    result[#result + 1] = { id = damageType, text = damageType }
                end
                return result
            end,
        },
        who = Block.WhoSlot(),
    },
    fits = { "step" },
    order = 30,
    claims = { "ActivatedAbilityDamageBehavior" },
    fields = {
        amount = { field = "roll" },
        damageType = { field = "damageType" },
        who = Block.WhoField(),
    },
}
