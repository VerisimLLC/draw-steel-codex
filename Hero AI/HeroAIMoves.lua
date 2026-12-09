local mod = dmhub.GetModLoading()

--Hero AI moves and trigger handlers, registered with the Monster AI. heroes = true
--keeps each to heroes the AI plays (MonsterAI.MoveMatchesMonster). Attacks need
--no registration: the synthesized planner takes a hero's automated abilities and
--HeroAI.lua scores them.

--Support: healing and temporary Stamina ---------------------------------------------

--- What spending one Recovery restores for the target, or 0 when it has none left.
--- @param target CharacterToken
--- @return number
local function RecoveryHeal(target)
    local props = target.properties
    local left, amount = 0, 0
    pcall(function()
        local max = props:GetResources()[CharacterResource.recoveryResourceId] or 0
        local used = props:GetResourceUsage(CharacterResource.recoveryResourceId, "long") or 0
        left = max - used
        amount = props:RecoveryAmount()
    end)
    if (tonumber(left) or 0) <= 0 then
        return 0
    end
    return tonumber(amount) or 0
end
HeroAI.RecoveryHeal = RecoveryHeal

--- Amount a heal formula restores: a Recovery's worth when it names one,
--- otherwise the formula evaluated for the caster, or its first number. The
--- second result is true when the heal spends one of the target's Recoveries.
--- @param caster CharacterToken
--- @param target CharacterToken
--- @param formula any
--- @return number, boolean
local function EstimateAmount(caster, target, formula)
    local text = tostring(formula or "")
    if string.find(string.lower(text), "recover") ~= nil then
        return RecoveryHeal(target), true
    end
    local number = tonumber(text)
    if number ~= nil then
        return number, false
    end
    local value = nil
    pcall(function()
        value = ExecuteGoblinScript(text, caster.properties:LookupSymbol({}), 0, "Hero AI heal estimate")
    end)
    value = tonumber(value)
    if value ~= nil and value > 0 then
        return value, false
    end
    return tonumber(string.match(text, "%d+")) or 5, false
end

--- True for the standard Heal main action: an adjacent creature spends a
--- Recovery (mode 1, through an invoked ability) or makes a save (mode 2).
--- @param ability ActivatedAbility
--- @return boolean
local function IsStandardHeal(ability)
    if ability.name ~= "Heal" then
        return false
    end
    local modes = ability:try_get("modeList")
    local first = type(modes) == "table" and modes[1] or nil
    return type(first) == "table" and string.find(string.lower(tostring(first.text or "")), "recovery") ~= nil
end

--- Current and maximum Stamina.
--- @param target CharacterToken
--- @return number current, number max
function HeroAI.StaminaOf(target)
    ---@type any, any
    local rawCurrent, rawMax = 0, 1
    pcall(function() rawCurrent = target.properties:CurrentHitpoints() end)
    pcall(function() rawMax = target.properties:MaxHitpoints() end)
    return tonumber(rawCurrent) or 0, math.max(1, tonumber(rawMax) or 1)
end
local StaminaOf = HeroAI.StaminaOf

--fraction of maximum Stamina at or below which a hero is close to dying.
HeroAI.lowStaminaFraction = 1/3

--- True when the hero is dying or at a third of its Stamina or less: one or two
--- hits from dying, so a heal now is worth a lot.
--- @param target CharacterToken
--- @return boolean
function HeroAI.IsLowStamina(target)
    local current, max = StaminaOf(target)
    return current <= max*HeroAI.lowStaminaFraction
end

--- What an ability restores on one target: {heal = n, temp = n, recovery =
--- bool, mode = n|nil, standard = bool|nil}, or nil when it neither heals nor
--- grants temporary Stamina. recovery is true when the heal spends one of the
--- target's Recoveries. The standard Heal action (anyone has it) only counts on
--- a dying ally: spending a main action on it any other time is a poor trade.
--- @param caster CharacterToken
--- @param ability ActivatedAbility
--- @param target CharacterToken
--- @return {heal: number, temp: number, recovery: boolean, mode: integer|nil, standard: boolean|nil}|nil
local function SupportAmounts(caster, ability, target)
    if IsStandardHeal(ability) then
        local current = StaminaOf(target)
        local heal = RecoveryHeal(target)
        if target.charid == caster.charid or current > 0 or heal <= 0 then
            return nil
        end
        return {heal = heal, temp = 0, recovery = true, mode = 1, standard = true}
    end
    local heal, temp = 0, 0
    local recovery = false
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityHealBehavior" then
            local amount, spends = EstimateAmount(caster, target, behavior:try_get("roll", ""))
            heal = heal + amount
            recovery = recovery or spends
        elseif behavior.typeName == "ActivatedAbilityGrantTemporaryStaminaBehavior" then
            temp = math.max(temp, (EstimateAmount(caster, target, behavior:try_get("stamina", 5))))
        elseif behavior.typeName == "ActivatedAbilityApplyOngoingEffectBehavior"
            and behavior:try_get("hasTemporaryHitpoints", false) then
            temp = math.max(temp, (EstimateAmount(caster, target, behavior:try_get("temporaryHitpoints", "5"))))
        elseif behavior.typeName == "ActivatedAbilityRecoverySelectionBehavior" then
            --Healing Grace: the target may spend a Recovery, if it has one left.
            heal = heal + RecoveryHeal(target)
            recovery = true
        end
    end
    if heal <= 0 and temp <= 0 then
        return nil
    end
    return {heal = heal, temp = temp, recovery = recovery}
end

--A heal that spends a Recovery is worth only this fraction of its value when
--it would waste some of the Recovery (the target is missing less Stamina than
--it restores) and nothing forces it now (the target is up and out of danger).
--Recoveries are few and last the whole adventure: spend them for full value.
HeroAI.wastedRecoveryFactor = 0.1
--How much of a Recovery may go unused before it counts as wasted.
HeroAI.recoveryWasteAllowance = 0.1
--added to a heal that brings a dying hero back above 0 Stamina.
HeroAI.outOfDyingValue = 0.6
--a hero's own Recovery (Catch Breath) is worth this much of itself while a
--healer who has not acted yet can reach it: Healing Grace is the better heal.
HeroAI.healerComingFactor = 0.4

--- True when the target needs healing now: down, or likely to drop before the
--- heroes' next turns.
--- @param target CharacterToken
--- @return boolean
function HeroAI.NeedsHealNow(target)
    local current = 0
    pcall(function() current = tonumber(target.properties:CurrentHitpoints()) or 0 end)
    if current <= 0 then
        return true
    end
    return HeroAI.Danger(target) >= 0.8
end

--- Value of restoring this target, in the same units as an attack's value (1 =
--- killing the worst monster still to act). Healing a hero who is down, or who
--- the monsters still to act can drop, is worth most; topping up a healthy
--- hero is worth little. Temporary Stamina does not stack, so only what beats
--- what the target already has counts. A heal that spends a Recovery and would
--- waste part of it is worth almost nothing, even to a hero in danger: Stamina
--- can't go over its maximum, so healing before the hits wastes it.
--- @param target CharacterToken
--- @param amounts {heal: number, temp: number, recovery: boolean|nil}
--- @return number
function HeroAI.SupportValue(target, amounts)
    local props = target.properties
    ---@type any, any, any
    local rawCurrent, rawMax, rawTemp = 0, 1, 0
    pcall(function() rawCurrent = props:CurrentHitpoints() end)
    pcall(function() rawMax = props:MaxHitpoints() end)
    pcall(function() rawTemp = props:TemporaryHitpoints() end)
    local current = tonumber(rawCurrent) or 0
    local maxStamina = math.max(1, tonumber(rawMax) or 1)
    local tempNow = tonumber(rawTemp) or 0

    local healed = math.min(amounts.heal, math.max(0, maxStamina - current))
    local wastesRecovery = amounts.recovery == true and amounts.heal > 0
        and healed < amounts.heal*(1 - HeroAI.recoveryWasteAllowance)
    local shielded = math.max(0, amounts.temp - tempNow)
    local gained = healed + shielded
    if gained <= 0 then
        return 0
    end

    local danger = HeroAI.Danger(target)
    local weight = 0.3 + math.min(1.5, danger)
    if current <= 0 then
        weight = weight + 1.0
    elseif current <= maxStamina*HeroAI.lowStaminaFraction then
        weight = weight + 0.8
    elseif current <= maxStamina/2 then
        weight = weight + 0.3
    end
    local value = gained/maxStamina*weight
    --out of dying: the most a heal can do.
    if current <= 0 and current + healed > 0 then
        value = value + HeroAI.outOfDyingValue
    end
    --kept out of dying: what the monsters still to act can deal no longer drops it.
    local incoming = danger*math.max(1, current + tempNow)
    if incoming >= current + tempNow and incoming < current + tempNow + gained then
        value = value + 0.3
    end
    if wastesRecovery then
        value = value*HeroAI.wastedRecoveryFactor
    end
    return value
end

--Healing Grace: paid extras -------------------------------------------------------
--Each Piety spent buys one extra: another ally targeted, an effect ended (EoT or
--save ends, or prone), or one more Recovery. HeroAI.GraceChoices picks them one
--at a time, most valuable first, while the Piety lasts.

--minimum value (SupportValue units) one Piety must buy.
HeroAI.graceMinimumValue = 0.06
--value of ending a condition per point of its severity (MonsterAI.conditionSeverity).
HeroAI.conditionValue = 0.08
--squares from the first target that extra targets may be (the ability's targeting).
HeroAI.graceExtraRange = 10
--value of a Grace Recovery worth its Piety, before how wounded the hero is
--(GraceRecoveryValue): heals come ahead of most ended effects.
HeroAI.graceHealBase = 0.3

--- Recoveries the target has left.
--- @param target CharacterToken
--- @return number
local function RecoveriesLeft(target)
    local left = 0
    pcall(function()
        local props = target.properties
        local max = props:GetResources()[CharacterResource.recoveryResourceId] or 0
        local used = props:GetResourceUsage(CharacterResource.recoveryResourceId, "long") or 0
        left = max - used
    end)
    return math.max(0, tonumber(left) or 0)
end

local function ConditionSeverity(condition)
    local severity = MonsterAI.conditionSeverity ~= nil and MonsterAI.conditionSeverity[string.lower(condition.name or "")] or nil
    return severity or MonsterAI.defaultHarmSeverity or 2
end

--- What Healing Grace can end on this target: the effects its dialog offers
--- (ongoing effects and conditions that end at end of turn or on a save, and
--- prone), each {id, name, severity}.
--- @param target CharacterToken
--- @return {id: string, name: string, severity: number}[]
function HeroAI.RemovableEffects(target)
    local result = {}
    local props = target.properties
    local conditions = dmhub.GetTable(CharacterCondition.tableName) or {}
    local effectsTable = dmhub.GetTable(CharacterOngoingEffect.tableName) or {}
    for _,effect in ipairs(props:ActiveOngoingEffects() or {}) do
        if effect.removeAtNextTurnEnd or effect.removeOnSave then
            local info = effectsTable[effect.ongoingEffectid]
            local condid = info ~= nil and info.condition or nil
            if condid ~= nil and condid ~= "none" and conditions[condid] ~= nil then
                result[#result+1] = {id = effect.ongoingEffectid, name = info.name, severity = ConditionSeverity(conditions[condid])}
            end
        end
    end
    for id,details in pairs(props:try_get("inflictedConditions", {})) do
        local condition = conditions[id]
        if condition ~= nil and (details.duration == "save" or details.duration == "eot"
            or string.lower(condition.name or "") == "prone") then
            result[#result+1] = {id = id, name = condition.name, severity = ConditionSeverity(condition)}
        end
    end
    return result
end

--- Value of ending one effect on a hero: more for a worse condition, and more
--- before the hero has acted this round, while it still hampers that turn.
local function EffectValue(target, effect)
    local value = effect.severity*HeroAI.conditionValue
    if not HeroAI.HasActed(target) then
        value = value*1.5
    end
    return value
end

--- What one more Recovery from Healing Grace's Piety is worth for this hero
--- (David, 2026-12-05): worth a Piety while the hero is still missing at least
--- a third of its Stamina after the Recoveries already planned for it, and the
--- more wounded it is, the sooner. 0 when not worth it.
--- @param target CharacterToken
--- @param planned number Recoveries already planned for it
--- @return number
local function GraceRecoveryValue(target, planned)
    local heal = RecoveryHeal(target)
    if heal <= 0 or RecoveriesLeft(target) <= planned then
        return 0
    end
    local current, max = StaminaOf(target)
    --a dying hero (negative Stamina) is missing more than its maximum.
    local missing = max - current - heal*planned
    if missing + 0.01 < max*HeroAI.lowStaminaFraction then
        return 0
    end
    return HeroAI.graceHealBase + missing/max
end

--- The paid extras for Healing Grace, picked greedily within budget Piety.
--- targets: the creatures already targeted (the first one first). With
--- allowNewTargets, allies within HeroAI.graceExtraRange of the first target
--- may be added. Returns {newTargets, effects = {charid = {id = true}},
--- recoveries = {charid = n}, value, spent}.
--- @param caster CharacterToken
--- @param targets CharacterToken[]
--- @param budget number
--- @param allowNewTargets boolean
--- @return table
function HeroAI.GraceChoices(caster, targets, budget, allowNewTargets)
    local result = {newTargets = {}, effects = {}, recoveries = {}, value = 0, spent = 0}
    local chosen = {}
    local taken = {}
    for _,target in ipairs(targets) do
        chosen[#chosen+1] = target
        taken[target.charid] = true
        result.recoveries[target.charid] = 1
        result.effects[target.charid] = {}
    end
    local first = targets[1]
    if first == nil then
        return result
    end
    local candidates = {}
    if allowNewTargets then
        for _,ally in ipairs(dmhub.allTokens) do
            if not taken[ally.charid] and MonsterAI.TokenIsLiveCombatant(ally) and ally:IsFriend(caster)
                and RecoveriesLeft(ally) > 0 and MonsterAI.TargetDistance(first, ally) <= HeroAI.graceExtraRange then
                candidates[#candidates+1] = ally
            end
        end
    end

    while budget > 0 do
        local best = nil
        local function Consider(option)
            if option.value >= HeroAI.graceMinimumValue and (best == nil or option.value > best.value) then
                best = option
            end
        end
        for _,target in ipairs(chosen) do
            local count = result.recoveries[target.charid]
            local gain = GraceRecoveryValue(target, count)
            if gain > 0 then
                Consider({kind = "recovery", token = target, value = gain})
            end
            for _,effect in ipairs(HeroAI.RemovableEffects(target)) do
                if not result.effects[target.charid][effect.id] then
                    Consider({kind = "effect", token = target, effect = effect, value = EffectValue(target, effect)})
                end
            end
        end
        for _,ally in ipairs(candidates) do
            if not taken[ally.charid] then
                local value = GraceRecoveryValue(ally, 0)
                --an ally worth adding for its conditions alone still has to come in first.
                local worstEffect = 0
                for _,effect in ipairs(HeroAI.RemovableEffects(ally)) do
                    worstEffect = math.max(worstEffect, EffectValue(ally, effect))
                end
                if budget >= 2 then
                    value = math.max(value, value + worstEffect*0.5)
                end
                Consider({kind = "target", token = ally, value = value})
            end
        end
        if best == nil then
            break
        end
        budget = budget - 1
        result.spent = result.spent + 1
        result.value = result.value + best.value
        if best.kind == "recovery" then
            result.recoveries[best.token.charid] = result.recoveries[best.token.charid] + 1
        elseif best.kind == "effect" then
            result.effects[best.token.charid][best.effect.id] = true
        else
            chosen[#chosen+1] = best.token
            taken[best.token.charid] = true
            result.newTargets[#result.newTargets+1] = best.token
            result.recoveries[best.token.charid] = 1
            result.effects[best.token.charid] = {}
        end
    end
    return result
end

local function HasBehaviorType(ability, typeName)
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == typeName then
            return true
        end
    end
    return false
end

--Domain Effects ---------------------------------------------------------------
--A Conduit's prayer that rolls a 3 casts "Conduit Domain Effect", which offers
--the Domain Effect of each of the Conduit's two domains. HeroAI.DomainEffectPlan
--scores every option with the numbers the rest of the Hero AI uses (firepower
--removed for damage, SupportValue for healing and temporary Stamina) and the
--prompt handler below casts the best one.
--
--What each domain's effect is to the AI:
--  Death, Sun: damage to enemies (target).    Storm: damage in a cube.
--  Life: a Recovery, an ended effect, standing up, or temporary Stamina (modes).
--  Love: temporary Stamina for every ally in the burst.
--  Protection: temporary Stamina for one ally.
--  Knowledge, War: surges for allies.
--  Nature, Trickery: slides. Only a small flat value: where to slide is left to
--  the forced-movement prompt, so they are picked only when nothing else helps.

--value of one surge for an ally (a surge adds damage to one strike target),
--times domainUnactedFactor for an ally still to act this round.
HeroAI.domainSurgeValue = 0.05
HeroAI.domainUnactedFactor = 1.5
--value of sliding one enemy, times its urgency (see the note above).
HeroAI.domainSlideValue = 0.1

local function NumberOfTargets(ability, caster, symbols)
    local count = 1
    pcall(function() count = tonumber(ability:GetNumTargets(caster, symbols)) or 1 end)
    return math.max(1, math.floor(count))
end

--- The live combatants this ability can target from where the caster stands:
--- in range, passing its filter and, for anyone but the caster, in line of
--- effect. Split into enemies and allies (the caster counts as an ally).
local function DomainTargets(caster, ability, symbols)
    local enemies, allies = {}, {}
    local range = 10
    pcall(function() range = tonumber(ability:GetRange(caster.properties, symbols)) or 10 end)
    local source = ability:GetRangeSource(caster)
    for _,token in ipairs(dmhub.allTokens) do
        local ok, legal = pcall(function()
            if not MonsterAI.TokenIsLiveCombatant(token) then
                return false
            end
            if token.charid ~= caster.charid then
                if MonsterAI.TargetDistance(source, token) > range then
                    return false
                end
                if caster:GetLineOfSight(token, caster.properties:GetPierceWalls()) <= 0 then
                    return false
                end
            end
            return ability:TargetPassesFilter(caster, token, symbols)
        end)
        if ok and legal then
            if token.charid == caster.charid or token:IsFriend(caster) then
                allies[#allies+1] = token
            else
                enemies[#enemies+1] = token
            end
        end
    end
    return enemies, allies
end

--- The best count targets by value, as {targets, value}. score(token) returns
--- the value of that token as a target (0 or less leaves it out).
local function BestTargets(tokens, count, score)
    local scored = {}
    for _,token in ipairs(tokens) do
        local value = score(token)
        if value > 0 then
            scored[#scored+1] = {token = token, value = value}
        end
    end
    table.sort(scored, function(a, b) return a.value > b.value end)
    local targets, total = {}, 0
    for i=1,math.min(count, #scored) do
        targets[#targets+1] = {token = scored[i].token}
        total = total + scored[i].value
    end
    return targets, total
end

--- The first behavior of this type that runs in the given mode (nil mode: any).
local function BehaviorForMode(ability, typeName, mode)
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == typeName then
            local modes = behavior:try_get("modesSelected")
            if mode == nil or modes == nil or #modes == 0 then
                return behavior
            end
            for _,m in ipairs(modes) do
                if m == mode then
                    return behavior
                end
            end
        end
    end
    return nil
end

--- Plans one Domain Effect: {ability, mode, targets, targetArea, value, summary},
--- or nil when it has nothing worth doing.
--- @param ai MonsterAI
--- @param caster CharacterToken
--- @param ability ActivatedAbility
--- @param symbols table
--- @return table|nil
function HeroAI.DomainEffectPlan(ai, caster, ability, symbols)
    local enemies, allies = DomainTargets(caster, ability, symbols)
    local count = NumberOfTargets(ability, caster, symbols)
    local best = nil
    local function Consider(plan)
        if plan ~= nil and plan.value > 0 and (best == nil or plan.value > best.value) then
            plan.ability = ability
            best = plan
        end
    end

    --Damage (Death, Sun, Storm): firepower removed, as for any attack.
    local damage = BehaviorForMode(ability, "ActivatedAbilityDamageBehavior", nil)
    if damage ~= nil then
        local amount = EstimateAmount(caster, caster, damage:try_get("roll", "0"))
        local function DamageScore(token)
            return (HeroAI.DamageValue(token, {amount, amount, amount}, {0, 0, 1}))
        end
        if ability.targetType == "target" then
            local targets, value = BestTargets(enemies, count, DamageScore)
            Consider({targets = targets, value = value, summary = string.format("%d damage", amount)})
        else
            --an area (Storm's cube): try it centered on each enemy in range.
            local evalSymbols = table.shallow_copy(symbols or {})
            for _,enemy in ipairs(enemies) do
                local answer = ai:CompletePromptAreaAnswer(caster, ability, evalSymbols, {targets = {{loc = enemy.loc}}})
                if answer ~= nil and answer.targetArea ~= nil then
                    local value = 0
                    for _,target in ipairs(answer.targets or {}) do
                        if target.token ~= nil and not target.token:IsFriend(caster) and target.token.charid ~= caster.charid then
                            value = value + DamageScore(target.token)
                        end
                    end
                    Consider({targets = answer.targets, targetArea = answer.targetArea, center = enemy.loc,
                        value = value, summary = string.format("%d damage in an area", amount)})
                end
            end
        end
    end

    --Temporary Stamina (Love, Protection, Life's fourth mode).
    local function TempPlan(mode)
        local grant = BehaviorForMode(ability, "ActivatedAbilityGrantTemporaryStaminaBehavior", mode)
        if grant == nil then
            return nil
        end
        local temp = EstimateAmount(caster, caster, grant:try_get("stamina", 5))
        local function TempScore(token)
            return HeroAI.SupportValue(token, {heal = 0, temp = temp})
        end
        local n = ability.targetType == "all" and #allies or count
        local targets, value = BestTargets(allies, n, TempScore)
        return {targets = targets, value = value, mode = mode, summary = string.format("%d temporary Stamina", temp)}
    end

    if ability:try_get("multipleModes", false) then
        --Life: one ally spends a Recovery (1), ends an effect (2), stands up (3),
        --or gains temporary Stamina (4).
        local modeCount = #(ability:try_get("modeList", {}))
        for mode=1,modeCount do
            local plan = nil
            if BehaviorForMode(ability, "ActivatedAbilityInvokeAbilityBehavior", mode) ~= nil then
                local targets, value = BestTargets(allies, count, function(token)
                    local heal = RecoveryHeal(token)
                    if heal <= 0 then
                        return 0
                    end
                    return HeroAI.SupportValue(token, {heal = heal, temp = 0, recovery = true})
                end)
                plan = {targets = targets, value = value, mode = mode, summary = "spends a Recovery"}
            elseif BehaviorForMode(ability, "ActivatedAbilityPurgeEffectsBehavior", mode) ~= nil then
                local purge = BehaviorForMode(ability, "ActivatedAbilityPurgeEffectsBehavior", mode)
                local onlyProne = purge ~= nil and purge:try_get("mode") == "conditions"
                local targets, value = BestTargets(allies, count, function(token)
                    local top = 0
                    for _,effect in ipairs(HeroAI.RemovableEffects(token)) do
                        local isProne = string.lower(effect.name or "") == "prone"
                        if isProne == onlyProne then
                            top = math.max(top, EffectValue(token, effect))
                        end
                    end
                    return top
                end)
                plan = {targets = targets, value = value, mode = mode, summary = onlyProne and "stands up" or "ends an effect"}
            else
                plan = TempPlan(mode)
            end
            Consider(plan)
        end
    else
        Consider(TempPlan(nil))
    end

    --Surges (Knowledge, War): worth most to allies still to act.
    local replenish = BehaviorForMode(ability, "ActivatedAbilityReplenishBehavior", nil)
    if replenish ~= nil and replenish:try_get("resourceid") == CharacterResource.surgeResourceId then
        local surges = tonumber(replenish:try_get("quantity", "1")) or 1
        local targets, value = BestTargets(allies, count, function(token)
            local value = surges*HeroAI.domainSurgeValue
            if not HeroAI.HasActed(token) then
                value = value*HeroAI.domainUnactedFactor
            end
            return value
        end)
        Consider({targets = targets, value = value, summary = string.format("%d surges each", surges)})
    end

    --Slides (Nature, Trickery): an invoked forced move with no damage of its own.
    if damage == nil and not ability:try_get("multipleModes", false) and BehaviorForMode(ability, "ActivatedAbilityInvokeAbilityBehavior", nil) ~= nil then
        local threats = HeroAI.Threats().byid
        local targets, value = BestTargets(enemies, count, function(token)
            local entry = threats[token.charid]
            return entry ~= nil and entry.urgency*HeroAI.domainSlideValue or 0
        end)
        Consider({targets = targets, value = value, summary = "slides enemies"})
    end

    return best
end

--Answers the Domain Effect choice a prayer of 3 offers: the option worth most.
MonsterAI:RegisterPrompt{
    id = "Hero: Domain Effect",
    prompts = {"Conduit Domain Effect"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not MonsterAI.IsAIHero(casterToken) then
            return nil
        end
        local choices = nil
        pcall(function() choices = abilityClone:SynthesizeAbilities(casterToken.properties) end)
        local best = nil
        local considered = {}
        for _,choice in ipairs(choices or {}) do
            local plan = HeroAI.DomainEffectPlan(ai, casterToken, choice, symbols)
            considered[#considered+1] = string.format("%s=%.2f", choice.name, plan ~= nil and plan.value or 0)
            if plan ~= nil and (best == nil or plan.value > best.value) then
                best = plan
            end
        end
        if best == nil then
            return {decline = true, reason = "no Domain Effect has a target worth it"}
        end
        --an area effect: the cube the plan scored, built for the real cast.
        if best.center ~= nil then
            local answer = ai:CompletePromptAreaAnswer(casterToken, best.ability, symbols, {targets = {{loc = best.center}}})
            if answer ~= nil and answer.targetArea ~= nil then
                best.targets = answer.targets
                best.targetArea = answer.targetArea
            end
        end
        ai:LogDecision("HERO DOMAIN EFFECT", {
            actor = MonsterAI.TokenLogName(casterToken),
            ability = best.ability.name,
            targets = ai.TargetsLogName(best.targets),
            score = best.value,
            reason = string.format("%s; options %s", best.summary or "", table.concat(considered, ", ")),
        })
        return {
            targets = best.targets,
            targetArea = best.targetArea,
            abilityOverride = best.ability,
            abilityOverrideMode = best.mode,
        }
    end,
}

--The Conduit casting Healing Grace now, and the hero it targeted. The
--extra-targets prompt runs as the Conduit, so it needs to be told the first
--target (it once treated the Conduit as the first target and re-added the real
--one, wasting the Piety; 2026-12-05).
local g_graceCaster = nil
local g_graceFirstTarget = nil

--The extra targets prompt. Its caster is the first target, not the Conduit.
MonsterAI:RegisterPrompt{
    id = "Hero: Healing Grace extra targets",
    prompts = {"Healing Grace Additional Targets"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local conduit = g_graceCaster
        if conduit == nil or not conduit.valid or not MonsterAI.IsAIHero(conduit) then
            return nil
        end
        local first = g_graceFirstTarget
        if first == nil or not first.valid then
            first = casterToken
        end
        local choices = HeroAI.GraceChoices(conduit, {first}, HeroAI.HeroicAvailable(conduit), true)
        local targets = {}
        for _,ally in ipairs(choices.newTargets) do
            targets[#targets+1] = {token = ally}
        end
        ai:LogDecision("HERO GRACE TARGETS", {
            actor = MonsterAI.TokenLogName(conduit),
            targets = #targets > 0 and ai.TargetsLogName(targets) or "none",
            score = choices.value,
        })
        return {targets = targets}
    end,
}

--Healing Grace's dialog for an AI-driven Conduit: end the worst effects and add
--Recoveries with the Piety left after the extra targets.
ActivatedAbilityRecoverySelectionBehavior.aiChooser = function(behavior, ability, casterToken, targetTokenids, effectTargets, recoveryTargets)
    if not MonsterAI.IsAIHero(casterToken) then
        return
    end
    local targets = {}
    for _,tokenid in pairs(targetTokenids) do
        local token = dmhub.GetTokenById(tokenid)
        if token ~= nil and token.valid and recoveryTargets[token.charid] ~= nil then
            targets[#targets+1] = token
        end
    end
    if #targets == 0 then
        return
    end
    local budget = HeroAI.HeroicAvailable(casterToken) - (#targets - 1)
        + (tonumber(behavior:try_get("freeEnhancements", 0)) or 0)
    local choices = HeroAI.GraceChoices(casterToken, targets, budget, false)
    local picked = {}
    for _,target in ipairs(targets) do
        recoveryTargets[target.charid] = math.max(1, choices.recoveries[target.charid] or 1)
        for id,_ in pairs(choices.effects[target.charid] or {}) do
            effectTargets[target.charid] = effectTargets[target.charid] or {}
            effectTargets[target.charid][id] = true
            picked[#picked+1] = string.format("end %s on %s", id, MonsterAI.TokenLogName(target))
        end
        if recoveryTargets[target.charid] > 1 then
            picked[#picked+1] = string.format("%d Recoveries for %s", recoveryTargets[target.charid], MonsterAI.TokenLogName(target))
        end
    end
    printf("AI:: HERO GRACE EXTRAS actor=%s targets=%d extras=%s",
        MonsterAI.TokenLogName(casterToken), #targets, #picked > 0 and table.concat(picked, "; ") or "none")
end

local function ActionBase(ability)
    if ability:ActionResource() == CharacterResource.actionResourceId then
        return HeroAI.mainActionBase
    end
    return HeroAI.maneuverBase
end

--Abilities a support plan may use: automated, cast on the hero's own action.
local function IsSupportCandidate(ability)
    if ability:try_get("implementation", gui.ImplementationStatus.Unimplemented) < gui.ImplementationStatus.Silver then
        return false
    end
    --Only abilities that spend the main action or a maneuver. One with no action
    --cost is an effect some other ability invokes (a Conduit's Domain Effect,
    --categorized Trigger); casting it at will would be free healing every cycle.
    local resource = ability:ActionResource()
    if resource ~= CharacterResource.actionResourceId and resource ~= CharacterResource.maneuverResourceId
        and resource ~= CharacterResource.freeManeuverResourceId then
        return false
    end
    return ability.targetType == "self" or ability.targetType == "target" or ability.targetType == "all"
end

--- A hero other than this one, yet to act this round, that can reach it with a
--- heal of its own (Healing Grace and the like, not the standard Heal action).
--- Its name, or nil.
--- @param token CharacterToken
--- @return string|nil
function HeroAI.HealerComing(token)
    for _,ally in ipairs(dmhub.allTokens) do
        if ally.charid ~= token.charid and MonsterAI.TokenIsLiveCombatant(ally) and ally:IsFriend(token)
            and ally.properties:IsHero() and not HeroAI.HasActed(ally) then
            local reach = 5
            pcall(function() reach = tonumber(ally.properties:CurrentMovementSpeed()) or 5 end)
            for _,ability in ipairs(ally.properties:GetActivatedAbilities() or {}) do
                if ability.targetType ~= "self" and not IsStandardHeal(ability) and IsSupportCandidate(ability)
                    and HeroAI.CanUse(ally, ability) then
                    local range = tonumber(ability:GetRange(ally.properties)) or 1
                    local amounts = MonsterAI.TargetDistance(ally, token) <= reach + range
                        and SupportAmounts(ally, ability, token) or nil
                    if amounts ~= nil and amounts.heal > 0 then
                        return ally.name
                    end
                end
            end
        end
    end
    return nil
end

--- What a heal the hero casts on itself is worth: SupportValue, cut to
--- HeroAI.healerComingFactor for its own Recovery (Catch Breath) while a healer
--- yet to act can reach it.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param amounts table
--- @return number
local function SelfSupportValue(token, ability, amounts)
    local value = HeroAI.SupportValue(token, amounts)
    if amounts.recovery and ability.targetType == "self" and value > 0 and HeroAI.HealerComing(token) ~= nil then
        value = value*HeroAI.healerComingFactor
    end
    return value
end

--- The most a hero's own healing or temporary Stamina is worth to itself this
--- turn (Catch Breath, a potion, a shield on itself), in SupportValue units.
--- The turn order adds it, so a hero about to drop goes while it can save itself.
--- @param token CharacterToken
--- @return number value, string|nil abilityName
function HeroAI.BestSelfSupport(token)
    local best, bestName = 0, nil
    for _,ability in ipairs(token.properties:GetActivatedAbilities() or {}) do
        if IsSupportCandidate(ability) and HeroAI.CanUse(token, ability)
            and (ability.targetType == "self" or ability:TargetPassesFilter(token, token, {mode = 1})) then
            local amounts = SupportAmounts(token, ability, token)
            if amounts ~= nil then
                local value = SelfSupportValue(token, ability, amounts)
                if value > best then
                    best, bestName = value, ability.name
                end
            end
        end
    end
    return best, bestName
end

--- The best heal or temporary Stamina this hero could give a hero it can reach
--- this turn (itself included) with an ability that can target others: {value,
--- target, urgent, healer}, or nil when it has none it can afford (self-only
--- heals such as Catch Breath do not make a healer). urgent: the target needs it
--- now (HeroAI.NeedsHealNow) and it is worth casting. healer: it has a heal of
--- its own, not just the standard Heal action every hero has (which only counts
--- on a dying ally). The turn order uses it to hold a healer back while its
--- healing can wait, and to send a hero to a dying ally.
--- The whole value includes what Healing Grace's Piety buys (more allies, more
--- Recoveries, ended effects) and less the bleed a bleeding caster pays.
--- dyingLifted: dying heroes the heal brings back up (the target and any extra
--- Grace targets). others: extra Grace targets. urgent also holds when a target
--- is at a third of its Stamina or less: heroes in serious distress get healed
--- first, not after the monsters hit.
--- @param token CharacterToken
--- @return {value: number, target: CharacterToken|nil, urgent: boolean, healer: boolean, dyingLifted: integer, others: integer}|nil
function HeroAI.BestAllySupport(token)
    local result = nil
    local reach = 5
    pcall(function() reach = tonumber(token.properties:CurrentMovementSpeed()) or 5 end)
    for _,ability in ipairs(token.properties:GetActivatedAbilities() or {}) do
        if ability.targetType ~= "self" and IsSupportCandidate(ability) and HeroAI.CanUse(token, ability) then
            local range = tonumber(ability:GetRange(token.properties)) or 1
            local grace = HasBehaviorType(ability, "ActivatedAbilityRecoverySelectionBehavior")
            local bleed = HeroAI.BleedPenalty(token, ability)
            for _,ally in ipairs(dmhub.allTokens) do
                if MonsterAI.TokenIsLiveCombatant(ally) and ally:IsFriend(token)
                    and (ally.charid == token.charid or MonsterAI.TargetDistance(token, ally) <= reach + range)
                    and ability:TargetPassesFilter(token, ally, {mode = 1}) then
                    local amounts = SupportAmounts(token, ability, ally)
                    if amounts ~= nil then
                        result = result or {value = 0, target = nil, urgent = false, healer = false, dyingLifted = 0, others = 0}
                        result.healer = result.healer or not amounts.standard
                        local value = HeroAI.SupportValue(ally, amounts)
                        local lifted = StaminaOf(ally) <= 0 and 1 or 0
                        local urgent = HeroAI.NeedsHealNow(ally) or HeroAI.IsLowStamina(ally)
                        local others = 0
                        if grace then
                            local extras = HeroAI.GraceChoices(token, {ally}, HeroAI.HeroicAvailable(token),
                                HasBehaviorType(ability, "ActivatedAbilityAddNewTargetsBehavior"))
                            value = value + extras.value
                            others = #extras.newTargets
                            for _,extra in ipairs(extras.newTargets) do
                                if StaminaOf(extra) <= 0 then
                                    lifted = lifted + 1
                                end
                                urgent = urgent or HeroAI.NeedsHealNow(extra) or HeroAI.IsLowStamina(extra)
                            end
                        end
                        value = value - bleed
                        if value > result.value then
                            result.value = value
                            result.target = ally
                            result.urgent = value >= 0.1 and urgent
                            result.dyingLifted = lifted
                            result.others = others
                        end
                    end
                end
            end
        end
    end
    return result
end

--Squares within the hero's movement from which target is in range, cheapest first.
local function SquareInRange(ai, token, target, range)
    if MonsterAI.TargetDistance(token, target) <= range then
        return nil, true
    end
    local best, bestCost = nil, nil
    for _,info in pairs(ai.paths or {}) do
        if ai:TargetDistanceFromLoc(token, target, info.loc) <= range
            and (bestCost == nil or (info.cost or 0) < bestCost) then
            best, bestCost = info.loc, info.cost or 0
        end
    end
    return best, best ~= nil
end

MonsterAI:RegisterMove{
    id = "Hero: Heal and Shield",
    heroes = true,
    --its score already pays a bleeding caster's bleed (HeroAI.AdjustMoveScore).
    accountsForBleeding = true,
    category = "Main Actions",
    description = "Heal or grant temporary Stamina where it keeps a hero up.",
    score = function(self, ai, token)
        local best = nil
        local claimed = ai:GetClaimedAbilityNames(token)
        for _,ability in ipairs(token.properties:GetActivatedAbilities() or {}) do
            if not claimed[ability.name] and IsSupportCandidate(ability) and HeroAI.CanUse(token, ability) then
                local cost = HeroAI.ResourcePenalty(token, ability)
                local candidates = {}
                if ability.targetType == "self" then
                    candidates[1] = {token = token}
                else
                    local range = tonumber(ability:GetRange(token.properties)) or 1
                    for _,ally in ipairs(ai.allyTokens or {}) do
                        if MonsterAI.TokenIsLiveCombatant(ally) and ability:TargetPassesFilter(token, ally, {mode = 1}) then
                            local loc, reachable = SquareInRange(ai, token, ally, range)
                            if reachable then
                                candidates[#candidates+1] = {token = ally, loc = loc}
                            end
                        end
                    end
                    if ability:TargetPassesFilter(token, token, {mode = 1}) then
                        candidates[#candidates+1] = {token = token}
                    end
                end
                local grace = HasBehaviorType(ability, "ActivatedAbilityRecoverySelectionBehavior")
                for _,candidate in ipairs(candidates) do
                    local amounts = SupportAmounts(token, ability, candidate.token)
                    if amounts ~= nil then
                        local value = candidate.token.charid == token.charid
                            and SelfSupportValue(token, ability, amounts)
                            or HeroAI.SupportValue(candidate.token, amounts)
                        if grace then
                            --what the Piety buys on top: more allies, ended effects, Recoveries.
                            local budget = HeroAI.HeroicAvailable(token)
                            local extras = HeroAI.GraceChoices(token, {candidate.token}, budget,
                                HasBehaviorType(ability, "ActivatedAbilityAddNewTargetsBehavior"))
                            value = value + extras.value
                        end
                        value = value - HeroAI.BleedPenalty(token, ability)
                        if value >= 0.1 then
                            local score = ActionBase(ability) + HeroAI.valueWeight*value - cost
                            if best == nil or score > best.score then
                                best = {
                                    score = score,
                                    ability = ability,
                                    loc = candidate.loc,
                                    targets = {{token = candidate.token}},
                                    heroValue = value,
                                    mode = amounts.mode,
                                }
                            end
                        end
                    end
                end
            end
        end
        if best == nil then
            return nil, "no heal or temporary Stamina worth using"
        end
        return best
    end,
    execute = function(self, ai, token, scoringInfo)
        local ability = scoringInfo.ability
        if scoringInfo.loc ~= nil and not ai:MovementTokenIsAtLoc(token, scoringInfo.loc) then
            ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
            ai.Sleep(0.6)
        end
        g_graceCaster = token
        g_graceFirstTarget = scoringInfo.targets ~= nil and scoringInfo.targets[1] ~= nil and scoringInfo.targets[1].token or nil
        local ok, err = pcall(function()
            local symbols = scoringInfo.mode ~= nil and {mode = scoringInfo.mode} or nil
            if ability.targetType == "all" then
                ai:ExecuteAbility(token, ability, nil, {sleep = 0.6, symbols = symbols})
            else
                ai:ExecuteAbility(token, ability, scoringInfo.targets, {sleep = 0.6, symbols = symbols})
            end
        end)
        g_graceCaster = nil
        g_graceFirstTarget = nil
        if not ok then
            error(err)
        end
    end,
}

--Shadow: Hesitation Is Weakness -------------------------------------------------------
--When another hero ends their turn, the Shadow may take the next turn. Worth it
--when the monsters would otherwise go next and the Shadow can kill one of those
--still to act before it does.

HeroAI.hesitationMinimumValue = 0.5

MonsterAI:RegisterTrigger{
    id = "Hero: Hesitation Is Weakness",
    heroes = true,
    abilities = {"Hesitation is Weakness", "Hesitation Is Weakness"},
    description = "Take the next turn when that kills a monster before it acts.",
    handler = function(ai, token, triggerInfo)
        local cost = tonumber(triggerInfo.heroicResourceCost) or 0
        if cost > HeroAI.HeroicAvailable(token) then
            return {dismiss = true}
        end
        HeroAI.InvalidateThreats()
        local anyUnacted = false
        for _,entry in ipairs(HeroAI.Threats().list) do
            if not entry.acted then
                anyUnacted = true
                break
            end
        end
        if not anyUnacted then
            ai:LogDecision("TRIGGER DECIDED", {ability = triggerInfo.abilityName, reason = "every monster has acted: the heroes go next anyway", result = "dismiss"})
            return {dismiss = true}
        end
        local value, abilityName = HeroAI.TurnValue(token, true)
        ai:LogDecision("HESITATION VALUE", {
            ability = abilityName,
            score = value,
            reason = string.format("needs %.2f against monsters still to act", HeroAI.hesitationMinimumValue),
        })
        if value >= HeroAI.hesitationMinimumValue then
            return {activate = true}
        end
        return {dismiss = true}
    end,
}

--Mark and Judgment ------------------------------------------------------------------
--A Tactician's Mark gives every hero an edge on the marked monster; a Censor's
--Judgment punishes the judged monster's main actions. Both last until it drops,
--and then a free triggered action moves them to a new target (the reassignment
--prompts below). So: mark the monster the heroes should kill next, kill it,
--and pass the mark on.

--ability name -> the condition it puts on its target.
local g_focusAbilities = {
    ["Mark"] = "Mark",
    ["Judgment"] = "Judged",
}

--score of placing a mark when none is live: above most strikes, because a
--maneuver spent first gives the main action the edge.
HeroAI.focusScore = 1.2
--score of a Tactician's Mark on its own strike's best target while its main
--action is unspent: above any strike, so it always marks first and strikes
--with the edge (David, 2026-12-05). A hero at a third of its Stamina or less
--uses focusScore instead, so Catch Breath can still win the maneuver.
HeroAI.markFirstScore = 4.0

--- How good a monster is to Mark or Judge: a dangerous one still to act, that
--- the heroes can reach. A minion falls to almost anything, so the mark would
--- move on before it helped.
--- @param caster CharacterToken
--- @param target CharacterToken
--- @return number
function HeroAI.FocusValue(caster, target)
    local entry = HeroAI.Threats().byid[target.charid]
    if entry == nil then
        return 0
    end
    local stamina = 0
    pcall(function() stamina = target.properties:CurrentHitpoints() end)
    if (tonumber(stamina) or 0) <= 0 then
        return 0
    end
    local value = entry.urgency
    if target.properties.minion then
        value = value*0.4
    end
    local near = 0
    for _,hero in ipairs(dmhub.allTokens) do
        if HeroAI.IsHeroToken(hero) and MonsterAI.TokenIsLiveCombatant(hero)
            and MonsterAI.TargetDistance(hero, target) <= 10 then
            near = near + 1
        end
    end
    return value*(0.5 + 0.5*math.min(1, near/3))
end

--- The best monster for this caster to Mark or Judge with ability: token, value.
--- @param caster CharacterToken
--- @param ability ActivatedAbility
--- @return CharacterToken|nil, number
function HeroAI.BestFocusTarget(caster, ability)
    local range = tonumber(ability:GetRange(caster.properties)) or 10
    local best, bestValue = nil, 0
    for _,entry in ipairs(HeroAI.Threats().list) do
        local enemy = entry.token
        local ok, legal = pcall(function()
            return MonsterAI.TokenIsLiveCombatant(enemy)
                and MonsterAI.TargetDistance(caster, enemy) <= range
                and ability:TargetPassesFilter(caster, enemy, {})
                and caster:GetLineOfSight(enemy, caster.properties:GetPierceWalls()) > 0
        end)
        if ok and legal then
            local value = HeroAI.FocusValue(caster, enemy)
            if value > bestValue then
                best, bestValue = enemy, value
            end
        end
    end
    return best, bestValue
end

--- The live monster this caster has under the named condition, or nil.
--- @param caster CharacterToken
--- @param conditionName string
--- @return CharacterToken|nil
function HeroAI.CurrentFocus(caster, conditionName)
    for _,entry in ipairs(HeroAI.Threats().list) do
        if MonsterAI.TokenIsLiveCombatant(entry.token) and HeroAI.InflictedBy(caster, entry.token, conditionName) then
            return entry.token
        end
    end
    return nil
end

MonsterAI:RegisterMove{
    id = "Hero: Mark or Judge",
    heroes = true,
    category = "Maneuvers",
    description = "Mark or Judge the monster the heroes should kill next. A Tactician marks its strike's target before striking.",
    score = function(self, ai, token)
        for _,ability in ipairs(token.properties:GetActivatedAbilities() or {}) do
            local conditionName = g_focusAbilities[ability.name]
            if conditionName ~= nil and HeroAI.CanUse(token, ability) then
                local current = HeroAI.CurrentFocus(token, conditionName)
                --A Tactician about to strike with no mark live marks first: the
                --monster where the edge helps its strike and its allies most.
                --With a mark live, moving it is one maneuver among others, scored
                --by what it adds (BestMarkPlacement; David, 2026-12-05).
                if conditionName == "Mark" and HeroAI.MainActionLeft(token) then
                    local placement = HeroAI.BestMarkPlacement(ai, token, ability, current)
                    if current == nil and placement ~= nil and placement.own > 0 then
                        local focus = HeroAI.FocusValue(token, placement.target)
                        local base = HeroAI.IsLowStamina(token) and HeroAI.focusScore or HeroAI.markFirstScore
                        return {
                            score = base + 0.3*focus,
                            ability = ability,
                            targets = {{token = placement.target}},
                            heroValue = placement.gain,
                            reason = "marks its strike's target before striking",
                        }
                    end
                    if current ~= nil then
                        if placement == nil or placement.gain <= 0 then
                            return nil, string.format("keeping the mark on %s is worth more", MonsterAI.TokenLogName(current))
                        end
                        return {
                            score = HeroAI.maneuverBase + HeroAI.valueWeight*placement.gain,
                            ability = ability,
                            targets = {{token = placement.target}},
                            heroValue = placement.gain,
                            reason = string.format("moves the mark from %s: own strike %+.2f, allies %+.2f",
                                MonsterAI.TokenLogName(current), placement.own, placement.allies),
                        }
                    end
                end
                if current ~= nil then
                    return nil, string.format("%s is already on %s", ability.name, MonsterAI.TokenLogName(current))
                end
                local target, value = HeroAI.BestFocusTarget(token, ability)
                if target == nil or value < 0.05 then
                    return nil, "no monster worth it in range"
                end
                return {
                    score = HeroAI.focusScore + 0.3*value,
                    ability = ability,
                    targets = {{token = target}},
                    heroValue = value,
                }
            end
        end
        return nil, "has no affordable Mark or Judgment"
    end,
    execute = function(self, ai, token, scoringInfo)
        ai:ExecuteAbility(token, scoringInfo.ability, scoringInfo.targets, {sleep = 0.5})
    end,
}

--The new target when the marked or judged monster drops. The reassignment is a
--free triggered action the default trigger answer accepts; this picks who.
local function FocusReassignPrompt(ai, invokerToken, casterToken, abilityClone, symbols, options)
    if not MonsterAI.IsAIHero(casterToken) then
        return nil
    end
    --the monster that just dropped may still be in the cached threat list.
    HeroAI.InvalidateThreats()
    local target, value = HeroAI.BestFocusTarget(casterToken, abilityClone)
    if target == nil then
        return {decline = true, reason = "no monster in range to move it to"}
    end
    ai:LogDecision("HERO FOCUS MOVED", {
        actor = MonsterAI.TokenLogName(casterToken),
        ability = abilityClone.name,
        targets = MonsterAI.TokenLogName(target),
        score = value,
    })
    return {targets = {{token = target}}}
end

MonsterAI:RegisterPrompt{
    id = "Hero: Move Mark",
    prompts = {"Tactician Apply Mark", "Tactician Apply Mark (Additional)"},
    handler = FocusReassignPrompt,
}

MonsterAI:RegisterPrompt{
    id = "Hero: Judge a New Target",
    prompts = {"Judgment"},
    handler = FocusReassignPrompt,
}

--The rules' own edges and banes on a hero's power roll against each monster
--(Mark, Judgment, Weakened, Prone, Taunted, ...), so every hero's attack
--planning weighs them. The tactics already count position (high ground,
--flanking, cover).
MonsterAI:RegisterTactic{
    id = "Hero: Edges and Banes",
    heroes = true,
    description = "Heroes count the rules' edges and banes against each monster.",
    score = function(self, token, tokenLoc, enemy, ability)
        return HeroAI.TargetEdges(token, enemy, ability)
    end,
}

--- The one-based mode a trigger decision passes to pick the option running
--- modeList entry modeIndex, or nil when that option is not offered.
--- @param triggerInfo ActiveTrigger
--- @param modeIndex integer
--- @return integer|nil
local function TriggerModeFor(triggerInfo, modeIndex)
    if (triggerInfo:try_get("activateModeIndex") or 1) == modeIndex then
        return 1
    end
    for i,entry in ipairs(triggerInfo:try_get("modes") or {}) do
        if entry.modeIndex == modeIndex and not entry.unavailable then
            return i + 1
        end
    end
    return nil
end

--Mark: Benefit (1 Focus when a hero damages the marked monster). The damage
--dealer spends a Recovery when it has one and is at a third of its Stamina or
--less (close to dying); otherwise the extra damage. Once the monster drops, a
--Recovery for a hero it is worth something to.
--- What hitting this target is worth to a badly wounded attacker through Mark:
--- Benefit: the target is marked by a live Tactician with Focus to spend, and
--- the attacker is at a third of its Stamina or less with a Recovery left (the
--- handler below then grants the Recovery). Less the Tactician's bleed when it
--- is bleeding (a free triggered action still bleeds). 0 otherwise.
--- @param caster CharacterToken
--- @param target CharacterToken
--- @return number
function HeroAI.MarkHealValue(caster, target)
    if target == nil or not target.valid or target.isObject or target:IsFriend(caster) then
        return 0
    end
    local markerid = HeroAI.ConditionCaster(target, "Mark")
    if type(markerid) ~= "string" then
        return 0
    end
    local marker = dmhub.GetCharacterById(markerid)
    if marker == nil or not marker.valid or marker.properties == nil
        or not MonsterAI.TokenIsLiveCombatant(marker) or not marker:IsFriend(caster)
        or HeroAI.HeroicAvailable(marker) < 1 then
        return 0
    end
    local heal = RecoveryHeal(caster)
    if heal <= 0 or not HeroAI.IsLowStamina(caster) then
        return 0
    end
    local value = HeroAI.SupportValue(caster, {heal = heal, temp = 0, recovery = true})
    return math.max(0, value - HeroAI.BleedCost(marker))
end

MonsterAI:RegisterTrigger{
    id = "Hero: Mark Benefit",
    heroes = true,
    abilities = {"Mark: Benefit"},
    description = "A Recovery for a damage dealer close to dying, otherwise extra damage.",
    handler = function(ai, token, triggerInfo)
        local cost = tonumber(triggerInfo.heroicResourceCost) or 1
        if cost > HeroAI.HeroicAvailable(token) then
            return {dismiss = true}
        end
        local dealerid = (triggerInfo.targets or {})[1]
        local dealer = dealerid ~= nil and dmhub.GetCharacterById(dealerid) or nil
        local dealerOk = dealer ~= nil and dealer.valid and dealer.properties ~= nil
        --a bleeding Tactician pays a bleed for it: only a Recovery worth more.
        local bleed = HeroAI.BleedCost(token)
        if bleed > 0 then
            local value = 0
            if dealerOk and dealer ~= nil and RecoveryHeal(dealer) > 0 then
                value = HeroAI.SupportValue(dealer, {heal = RecoveryHeal(dealer), temp = 0, recovery = true})
            end
            local recoveryMode = TriggerModeFor(triggerInfo, 2)
            if recoveryMode == nil or dealer == nil or value <= bleed then
                return {dismiss = true}
            end
            printf("AI:: HERO MARK BENEFIT actor=%s choice=recovery dealer=%s bleed=%.2f", tostring(token.name), tostring(dealer.name), bleed)
            return {activate = true, mode = recoveryMode}
        end
        if dealerOk and dealer ~= nil and HeroAI.IsLowStamina(dealer) and RecoveryHeal(dealer) > 0 then
            local recoveryMode = TriggerModeFor(triggerInfo, 2)
            if recoveryMode ~= nil then
                printf("AI:: HERO MARK BENEFIT actor=%s choice=recovery dealer=%s", tostring(token.name), tostring(dealer.name))
                return {activate = true, mode = recoveryMode}
            end
        end
        local mode = TriggerModeFor(triggerInfo, 1)
        if mode ~= nil then
            printf("AI:: HERO MARK BENEFIT actor=%s choice=damage dealer=%s", tostring(token.name), dealer ~= nil and tostring(dealer.name) or "?")
            return {activate = true, mode = mode}
        end
        if dealerOk and dealer ~= nil then
            local value = HeroAI.SupportValue(dealer, {heal = RecoveryHeal(dealer), temp = 0, recovery = true})
            mode = TriggerModeFor(triggerInfo, 2)
            if mode ~= nil and value >= 0.1 then
                return {activate = true, mode = mode}
            end
        end
        return {dismiss = true}
    end,
}

--Censor: My Life For Yours (triggered action: an ally or the Censor who just lost
--Stamina regains the Censor's Recovery value, paid with a Censor Recovery). One
--event that hurts several heroes raises one merged card for all of them (the AI
--answers only its front card); pick the hero the heal helps most, and take it
--only when that heal matters.

--minimum value (SupportValue units) the heal must buy.
HeroAI.reactiveHealMinimum = 0.15

MonsterAI:RegisterTrigger{
    id = "Hero: My Life For Yours",
    heroes = true,
    abilities = {"My Life For Yours", "My Life for Yours"},
    description = "Heal the hero it helps most, only when it keeps them up or restores a lot.",
    handler = function(ai, token, triggerInfo)
        local heal = RecoveryHeal(token)
        if heal <= 0 then
            return {dismiss = true}
        end
        local function BestSubject(card)
            local best, bestValue = nil, 0
            for _,charid in ipairs(card.targets or {}) do
                local subject = dmhub.GetCharacterById(charid)
                if subject ~= nil and subject.valid and subject.properties ~= nil then
                    local value = HeroAI.SupportValue(subject, {heal = heal, temp = 0, recovery = true})
                    if best == nil or value > bestValue then
                        best, bestValue = subject, value
                    end
                end
            end
            return best, bestValue
        end
        local best, bestValue = BestSubject(triggerInfo)
        --Separate events (each damage of an AI cast) raise separate cards, all
        --spending the one triggered action: use it on the open card that heals most.
        local otherBest = 0
        for _,card in pairs(token.properties:GetAvailableTriggers(true) or {}) do
            if card.id ~= triggerInfo.id and card.abilityName == triggerInfo.abilityName
                and not card.triggered and not card.dismissed
                and card:try_get("mergedInto", false) == false then
                local _, value = BestSubject(card)
                otherBest = math.max(otherBest, value)
            end
        end
        printf("AI:: HERO REACTIVE HEAL actor=%s candidates=%d subject=%s value=%.3f other-card-best=%.3f", tostring(token.name),
            #(triggerInfo.targets or {}), best ~= nil and tostring(best.name) or "none", bestValue, otherBest)
        --a bleeding Censor pays a bleed for the triggered action.
        local bleed = HeroAI.BleedCost(token)
        if best == nil or bestValue - bleed < HeroAI.reactiveHealMinimum or otherBest > bestValue then
            return {dismiss = true}
        end
        return {activate = true, chosenTargetId = best.charid}
    end,
}

--Tactician: Now! ---------------------------------------------------------------------
--Up to three allies each make a free strike now. Worth what those strikes
--remove; each ally picks its own strike and target when its prompt comes up
--(HeroPromptFallback's ability choice).

MonsterAI:RegisterMove{
    id = "Hero: Now!",
    heroes = true,
    category = "Maneuvers",
    abilities = {"Now!"},
    description = "Give free strikes to the allies who can hit the most valuable monsters.",
    score = function(self, ai, token, ability)
        local range = tonumber(ability:GetRange(token.properties)) or 10
        local count = math.max(1, tonumber(ability:GetNumTargets(token)) or 3)
        local picks = {}
        for _,ally in ipairs(dmhub.allTokens) do
            if ally.charid ~= token.charid and MonsterAI.TokenIsLiveCombatant(ally) and ally:IsFriend(token)
                and MonsterAI.TargetDistance(token, ally) <= range then
                local ok, passes = pcall(function() return ability:TargetPassesFilter(token, ally, {}) end)
                if ok and passes then
                    local plan = HeroAI.BestFreeStrike(ally)
                    if plan ~= nil and plan.value > 0 then
                        picks[#picks+1] = {token = ally, value = plan.value}
                    end
                end
            end
        end
        table.sort(picks, function(a, b) return a.value > b.value end)
        local targets, value = {}, 0
        for i=1,math.min(count, #picks) do
            targets[#targets+1] = {token = picks[i].token}
            value = value + picks[i].value
        end
        if #targets == 0 then
            return nil, "no ally in range can free strike a monster"
        end
        return {
            score = HeroAI.maneuverBase + HeroAI.valueWeight*value - HeroAI.ResourcePenalty(token, ability),
            targets = targets,
            heroValue = value,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, scoringInfo.targets, {sleep = 0.5})
    end,
}

--Tactician: Strike Now! --------------------------------------------------------------
--Main action: an ally within 10 makes a signature attack as a free triggered
--action; spending 5 Focus adds a second ally. The generic planner refuses it
--because the invoke hands the attack choice to the ally's controller
--(runOnController). An AI hero has no controller, so the choice comes back to
--this machine and HeroPromptFallback answers it with HeroAI.BestFreeStrike over
--the ally's signature-usable abilities. The score uses that same pick, so the
--plan matches what the ally will do.

--- The ability chooser Strike Now! invokes on each ally (the Signature Ability
--- standard ability), or nil.
--- @param ability ActivatedAbility
--- @return ActivatedAbility|nil
local function StrikeNowChooser(ability)
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityInvokeAbilityBehavior"
            and behavior:try_get("abilityType") == "standard" then
            local id = behavior:try_get("standardAbility")
            return id ~= nil and dmhub.GetTable("standardAbilities")[id] or nil
        end
    end
    return nil
end

MonsterAI:RegisterMove{
    id = "Hero: Strike Now!",
    heroes = true,
    category = "Main Actions",
    abilities = {"Strike Now!"},
    description = "Give a signature attack to the ally who can hit the most valuable monster.",
    score = function(self, ai, token, ability)
        local chooser = StrikeNowChooser(ability)
        if chooser == nil then
            return nil, "cannot find the signature attack it grants"
        end
        local range = tonumber(ability:GetRange(token.properties)) or 10
        local picks = {}
        for _,ally in ipairs(dmhub.allTokens) do
            if ally.charid ~= token.charid and MonsterAI.TokenIsLiveCombatant(ally) and ally:IsFriend(token)
                and MonsterAI.TargetDistance(token, ally) <= range then
                local ok, passes = pcall(function()
                    return ability:TargetPassesFilter(token, ally, {})
                        and token:GetLineOfSight(ally, token.properties:GetPierceWalls()) > 0
                end)
                if ok and passes then
                    local choices = nil
                    pcall(function() choices = chooser:SynthesizeAbilities(ally.properties) end)
                    local plan = choices ~= nil and #choices > 0 and HeroAI.BestFreeStrike(ally, choices) or nil
                    --the rules say so outright: a main action off your turn makes a bleeding ally bleed.
                    local value = plan ~= nil and plan.value - HeroAI.BleedCost(ally) or 0
                    if value > 0 then
                        picks[#picks+1] = {token = ally, value = value}
                    end
                end
            end
        end
        if #picks == 0 then
            return nil, "no ally in range has a signature attack that reaches a monster"
        end
        table.sort(picks, function(a, b) return a.value > b.value end)

        --a second ally costs Focus (channeled); worth it whenever one has an attack.
        local channel = MonsterAI.ChannelTargetPlan(token, ability)
        local count = channel ~= nil and channel.maxTargets or math.max(1, tonumber(ability:GetNumTargets(token)) or 1)
        local targets, value = {}, 0
        for i=1,math.min(count, #picks) do
            targets[#targets+1] = {token = picks[i].token}
            value = value + picks[i].value
        end
        local charges = channel ~= nil and channel.ChargesFor(#targets) or 0
        local spend = charges*ability:ChannelIncrement()*HeroAI.heroicSpendBonus
        return {
            score = HeroAI.mainActionBase + HeroAI.valueWeight*value + spend,
            targets = targets,
            channelCharges = charges,
            heroValue = value,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local charges = scoringInfo.channelCharges
        ai:ExecuteAbility(token, ability, scoringInfo.targets,
            {sleep = 0.5, channelCharges = charges ~= nil and charges > 0 and charges or nil})
    end,
}

--Devastating Rush -----------------------------------------------------------------
--Panther kit signature: move up to 3 squares straight toward the target, then
--strike it, +1 damage per square moved. The cast targets the empty square the
--rush ends on. The plan walks to a square up to 3 from a landing beside the
--target first, so the rush gets its full run-up.

--- Squares on the straight line from a to b, ends excluded.
local function LineSquares(a, b)
    local dx, dy = b.x - a.x, b.y - a.y
    local steps = math.max(math.abs(dx), math.abs(dy))
    local result = {}
    for i=1,steps-1 do
        result[#result+1] = a:dir(math.floor(dx*i/steps + 0.5), math.floor(dy*i/steps + 0.5))
    end
    return result
end

--- Empty squares beside the target that the creature can stand on.
local function LandingsBeside(ai, token, target)
    local result = {}
    local size = math.max(1, math.floor(tonumber(target.tileSize) or 1))
    for dx=-1,size do
        for dy=-1,size do
            local loc = target.loc:dir(dx, dy)
            if not ai:MovementLocOverlapsCreature(token, loc)
                and ai:TargetDistanceFromLoc(token, target, loc) <= 1 then
                result[#result+1] = loc
            end
        end
    end
    return result
end

--- The hero's movement speed now: 0 while it can't move (Restrained and
--- Grabbed set speed 0).
--- @param token CharacterToken
--- @return number
function HeroAI.MovementSpeed(token)
    local speed = 5
    pcall(function() speed = tonumber(token.properties:CurrentMovementSpeed()) or 5 end)
    return speed
end

--- The best rush against target from the squares in reachable (xyfloorOnly.str
--- -> path info): {approach, landing, run, cost}, or nil.
local function PlanRush(ai, token, target, maxRun, reachable)
    local best = nil
    for _,landing in ipairs(LandingsBeside(ai, token, target)) do
        for dx=-maxRun,maxRun do
            for dy=-maxRun,maxRun do
                local run = math.max(math.abs(dx), math.abs(dy))
                if run >= 1 then
                    local approach = landing:dir(dx, dy)
                    local info = reachable[approach.xyfloorOnly.str]
                    if info ~= nil then
                        local clear = true
                        for _,square in ipairs(LineSquares(approach, landing)) do
                            if ai:MovementLocOverlapsCreature(token, square) then
                                clear = false
                                break
                            end
                        end
                        if clear then
                            local cost = (info.cost or 0) + (info.provokes or 0)*100
                            if best == nil or run > best.run or (run == best.run and cost < best.cost) then
                                best = {approach = info.loc, landing = landing, run = run, cost = cost, provokes = info.provokes or 0}
                            end
                        end
                    end
                end
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Hero: Devastating Rush",
    heroes = true,
    category = "Main Actions",
    abilities = {"Devastating Rush"},
    description = "Line up a full run-up, rush the most valuable monster in reach and strike it.",
    score = function(self, ai, token, ability)
        local maxRun = math.max(1, math.floor((tonumber(ability:GetRange(token.properties)) or 3)))
        local reachable = {}
        reachable[token.loc.xyfloorOnly.str] = {loc = token.loc, cost = 0}
        for _,info in pairs(ai.paths or {}) do
            reachable[info.loc.xyfloorOnly.str] = info
        end
        local speed = HeroAI.MovementSpeed(token)
        --The rush is a move: a hero that can't move (Restrained, Grabbed: speed 0)
        --gets no run-up and can't reach the landing, so it strikes some other way.
        if speed <= 0 then
            return nil, "can't move (speed 0), so the rush goes nowhere"
        end
        local best = nil
        for _,entry in ipairs(HeroAI.Threats().list) do
            local enemy = entry.token
            if MonsterAI.TokenIsLiveCombatant(enemy) and MonsterAI.TargetDistance(token, enemy) <= speed + maxRun + 1 then
                local plan = PlanRush(ai, token, enemy, maxRun, reachable)
                if plan ~= nil then
                    local value = HeroAI.AttackValue(token, ability, enemy, HeroAI.TargetEdges(token, enemy, ability), plan.run)
                    local score = HeroAI.mainActionBase + HeroAI.valueWeight*value - plan.cost*0.001
                        - plan.provokes*MonsterAI.OpportunityAttackPenaltyFor(token)
                    if best == nil or score > best.score then
                        best = {score = score, target = enemy, approach = plan.approach, landing = plan.landing,
                            run = plan.run, heroValue = value, loc = plan.approach}
                    end
                end
            end
        end
        if best == nil then
            return nil, "no monster can be rushed from a reachable square"
        end
        return best
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local target = scoringInfo.target
        if not ai:MovementTokenIsAtLoc(token, scoringInfo.approach) then
            ai:MoveToken(token, scoringInfo.approach, {maxCost = 10000, ignoreFalling = false})
            ai.Sleep(0.4)
        end
        if not MonsterAI.TokenIsLiveCombatant(target) then
            return
        end
        if HeroAI.MovementSpeed(token) <= 0 then
            ai:LogDecision("MOVE ABANDONED", {ability = ability.name, reason = "the hero can no longer move, so it can't rush"})
            return
        end
        --re-plan the landing from where the hero actually stands.
        local maxRun = math.max(1, math.floor((tonumber(ability:GetRange(token.properties)) or 3)))
        local here = {}
        here[token.loc.xyfloorOnly.str] = {loc = token.loc, cost = 0}
        local plan = PlanRush(ai, token, target, maxRun, here)
        if plan == nil then
            ai:LogDecision("MOVE ABANDONED", {ability = ability.name, reason = "no clear rush line from where the hero stopped"})
            return
        end
        ai:SetTargetsForExpectedPrompt{casterid = token.charid, targets = {{token = target}}, abilityName = ability.name}
        ai:ExecuteAbility(token, ability, {{loc = plan.landing}}, {sleep = 0.4})
    end,
}

--Jumping to high ground -------------------------------------------------------------
--Standing on the ground fully above a target's space gives an edge on power
--rolls against it (the High Ground rule). Walking can't climb onto a ledge or a
--wagon, but a jump can: once a turn, before its main action, a hero jumps up
--when the strike it can make from up there beats anything it can do now.

--charid -> "<round>:<turn>" of the turn it last jumped.
local g_jumpedTurn = {}

local function TurnKey()
    local queue = dmhub.initiativeQueue
    if queue == nil then
        return "none"
    end
    return string.format("%s:%s", tostring(queue.round), tostring(queue:try_get("turn", 0)))
end

local function JumpBehavior(ability)
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityJumpBehavior" then
            return behavior
        end
    end
    return nil
end

--The hero's affordable damaging main-action abilities the planner plays.
local function MainStrikes(token)
    local result = {}
    for _,ability in ipairs(token.properties:GetActivatedAbilities() or {}) do
        if ability:ActionResource() == CharacterResource.actionResourceId
            and ability.targetType == "target"
            and HeroAI.TierDamages(token.properties, ability) ~= nil
            and HeroAI.CanUse(token, ability) and HeroAI.PlannerPlays(token, ability) then
            result[#result+1] = ability
        end
    end
    return result
end

--- The most a single target is worth to the hero's strikes from loc (or from
--- the squares it can walk to when reachable is given), counting high ground.
local function BestStrikeValue(ai, token, strikes, loc, groundAltitude)
    local best, bestTarget = 0, nil
    for _,ability in ipairs(strikes) do
        local range = tonumber(ability:GetRange(token.properties)) or 1
        for _,entry in ipairs(HeroAI.Threats().list) do
            local enemy = entry.token
            if MonsterAI.TokenIsLiveCombatant(enemy) and ai:TargetDistanceFromLoc(token, enemy, loc) <= range then
                local edges = HeroAI.TargetEdges(token, enemy, ability)
                local height = math.max(1, tonumber(enemy.tileSize) or 1)
                if groundAltitude >= (tonumber(enemy.altitude) or 0) + height then
                    edges = edges + 1
                end
                local value = HeroAI.AttackValue(token, ability, enemy, edges)
                if value > best then
                    best, bestTarget = value, enemy
                end
            end
        end
    end
    return best, bestTarget
end

--- What the hero's own strike this turn is worth against each monster, with
--- and without Mark on it: {marked = {charid = value}, plain = {charid = value},
--- markable = {charid = true}}. A monster counts when some square the hero can
--- walk to (or its own) puts it in a strike's range; high ground from that
--- square adds an edge. Line of effect from the strike square is not checked.
--- markable: in Mark's range and line of effect from where the hero stands.
--- @param ai MonsterAI
--- @param token CharacterToken
--- @param markAbility ActivatedAbility
--- @return {marked: table<string, number>, plain: table<string, number>, markable: table<string, boolean>, tokens: table<string, CharacterToken>}
function HeroAI.MarkedStrikeValues(ai, token, markAbility)
    local result = {marked = {}, plain = {}, markable = {}, tokens = {}}
    local strikes = MainStrikes(token)
    local markRange = tonumber(markAbility:GetRange(token.properties)) or 10
    local floor = game.currentFloor
    local locs = {token.loc}
    for _,info in pairs(ai.paths or {}) do
        locs[#locs+1] = info.loc
    end
    local speed = 5
    pcall(function() speed = tonumber(token.properties:CurrentMovementSpeed()) or 5 end)
    for _,entry in ipairs(HeroAI.Threats().list) do
        local enemy = entry.token
        if MonsterAI.TokenIsLiveCombatant(enemy) then
            local distance = MonsterAI.TargetDistance(token, enemy)
            local ok, markable = pcall(function()
                return distance <= markRange
                    and markAbility:TargetPassesFilter(token, enemy, {})
                    and token:GetLineOfSight(enemy, token.properties:GetPierceWalls()) > 0
            end)
            if ok and markable then
                result.markable[enemy.charid] = true
                result.tokens[enemy.charid] = enemy
            end
            --the rules already count a live mark's edge on this monster.
            local markedNow = HeroAI.ConditionCaster(enemy, "Mark") ~= false
            local enemyTop = (tonumber(enemy.altitude) or 0) + math.max(1, tonumber(enemy.tileSize) or 1)
            local bestMarked, bestPlain = 0, 0
            for _,ability in ipairs(strikes) do
                local range = tonumber(ability:GetRange(token.properties)) or 1
                local reach, high = false, false
                --out of reach even after its whole move: skip the per-square check.
                local loopLocs = distance <= range + speed + 1 and locs or {}
                for _,loc in ipairs(loopLocs) do
                    if ai:TargetDistanceFromLoc(token, enemy, loc) <= range then
                        reach = true
                        if floor:GetAltitudeAtLoc(loc) >= enemyTop then
                            high = true
                            break
                        end
                    end
                end
                if reach then
                    local edges = HeroAI.TargetEdges(token, enemy, ability) - (markedNow and 1 or 0) + (high and 1 or 0)
                    bestPlain = math.max(bestPlain, (HeroAI.AttackValue(token, ability, enemy, math.min(2, edges))))
                    bestMarked = math.max(bestMarked, (HeroAI.AttackValue(token, ability, enemy, math.min(2, edges + 1))))
                end
            end
            if bestMarked > 0 then
                result.marked[enemy.charid] = bestMarked
                result.plain[enemy.charid] = bestPlain
                result.tokens[enemy.charid] = enemy
            end
        end
    end
    return result
end

--how much of the other heroes' edge gain is counted: they may well strike
--another monster even with the edge on this one.
HeroAI.markAllyShare = 0.5

--- What Mark on target is worth to the other heroes still to act this round:
--- for each who can reach it, its best strike's value with the edge minus
--- without, times markAllyShare.
--- @param tactician CharacterToken
--- @param target CharacterToken
--- @return number
function HeroAI.MarkValueForAllies(tactician, target)
    local markedNow = HeroAI.ConditionCaster(target, "Mark") ~= false
    local total = 0
    for _,ally in ipairs(dmhub.allTokens) do
        if ally.charid ~= tactician.charid and HeroAI.IsHeroToken(ally)
            and MonsterAI.TokenIsLiveCombatant(ally) and not HeroAI.HasActed(ally) then
            local speed = 5
            pcall(function() speed = tonumber(ally.properties:CurrentMovementSpeed()) or 5 end)
            local distance = MonsterAI.TargetDistance(ally, target)
            local best = 0
            for _,ability in ipairs(MainStrikes(ally)) do
                local range = tonumber(ability:GetRange(ally.properties)) or 1
                if distance <= range + speed then
                    local edges = HeroAI.TargetEdges(ally, target, ability) - (markedNow and 1 or 0)
                    local with = HeroAI.AttackValue(ally, ability, target, math.min(2, edges + 1))
                    local without = HeroAI.AttackValue(ally, ability, target, math.min(2, edges))
                    best = math.max(best, with - without)
                end
            end
            total = total + best
        end
    end
    return total*HeroAI.markAllyShare
end

--- The best place for a Tactician's Mark this turn, weighed against leaving it
--- where it is (current, or nil when no mark is live): {target, gain, own,
--- allies}. gain counts the Tactician's own strike this turn (its best strike
--- with the mark moved, minus its best with the mark left) plus what the other
--- heroes still to act gain on the new target and lose on the old one.
--- @param ai MonsterAI
--- @param token CharacterToken
--- @param markAbility ActivatedAbility
--- @param current CharacterToken|nil
--- @return {target: CharacterToken, gain: number, own: number, allies: number}|nil
function HeroAI.BestMarkPlacement(ai, token, markAbility, current)
    local values = HeroAI.MarkedStrikeValues(ai, token, markAbility)
    local currentId = current ~= nil and current.charid or nil
    --the Tactician's best strike when the mark sits on markedId (nil: nowhere).
    local function OwnBest(markedId)
        local best = 0
        for charid,plain in pairs(values.plain) do
            local value = charid == markedId and values.marked[charid] or plain
            best = math.max(best, value)
        end
        return best
    end
    local ownStay = OwnBest(currentId)
    local alliesStay = current ~= nil and HeroAI.MarkValueForAllies(token, current) or 0
    local best = nil
    for charid,_ in pairs(values.markable) do
        if charid ~= currentId then
            local target = values.tokens[charid]
            local own = OwnBest(charid) - ownStay
            local allies = HeroAI.MarkValueForAllies(token, target) - alliesStay
            local gain = own + allies
            if best == nil or gain > best.gain then
                best = {target = target, gain = gain, own = own, allies = allies}
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Hero: Jump to High Ground",
    heroes = true,
    category = "Maneuvers",
    abilities = {"Jump"},
    description = "Jump up onto higher ground when striking from there is worth more.",
    score = function(self, ai, token, jump)
        if g_jumpedTurn[token.charid] == TurnKey() then
            return nil, "already jumped this turn"
        end
        local behavior = JumpBehavior(jump)
        if behavior == nil then
            return nil, "Jump has no jump behavior"
        end
        local strikes = MainStrikes(token)
        if #strikes == 0 then
            return nil, "no strike left to make from up there"
        end
        local tier = behavior:GetGuaranteedTier(jump, token)
        local dists = behavior:GetTierDistances(jump, token)
        local heights = behavior:GetTierHeights(jump, token)
        local distance, height = dists[tier] or 0, heights[tier] or 0
        if distance < 1 or height < 1 then
            return nil, "no jump left this turn"
        end
        local floor = game.currentFloor
        local here = floor:GetAltitudeAtLoc(token.loc)

        local walkable = {}
        for _,info in pairs(ai.paths or {}) do
            walkable[info.loc.xyfloorOnly.str] = true
        end
        local candidates = {}
        for dx=-distance,distance do
            for dy=-distance,distance do
                local loc = token.loc:dir(dx, dy)
                local altitude = floor:GetAltitudeAtLoc(loc)
                if (dx ~= 0 or dy ~= 0) and altitude >= here + 1 and altitude - here <= height
                    and not walkable[loc.xyfloorOnly.str]
                    and not ai:MovementLocOverlapsCreature(token, loc) then
                    local value, target = BestStrikeValue(ai, token, strikes, loc, altitude)
                    if target ~= nil then
                        candidates[#candidates+1] = {loc = loc, value = value, target = target}
                    end
                end
            end
        end
        if #candidates == 0 then
            return nil, "no higher square to strike from"
        end
        --what the hero can do without jumping: its best target from any square it
        --walks to. Only worked out once a higher square exists (it is the costly part).
        local walkBest = BestStrikeValue(ai, token, strikes, token.loc, here)
        for _,info in pairs(ai.paths or {}) do
            local value = BestStrikeValue(ai, token, strikes, info.loc, floor:GetAltitudeAtLoc(info.loc))
            walkBest = math.max(walkBest, value)
        end
        local better = {}
        for _,candidate in ipairs(candidates) do
            if candidate.value > walkBest + 0.05 then
                better[#better+1] = candidate
            end
        end
        candidates = better
        if #candidates == 0 then
            return nil, "no higher square makes a better strike"
        end
        table.sort(candidates, function(a, b) return a.value > b.value end)
        --the jump must land there with no test (the guaranteed tier).
        for i=1,math.min(4, #candidates) do
            local candidate = candidates[i]
            local required = behavior:CalculateRequiredTier(token, candidate.loc, dists, heights)
            token:ClearMovementArrow()
            if required ~= nil and required <= tier then
                return {
                    score = HeroAI.mainActionBase + HeroAI.valueWeight*candidate.value + 0.05,
                    loc = candidate.loc,
                    target = candidate.target,
                    heroValue = candidate.value,
                }
            end
        end
        return nil, "no higher square can be reached without a test"
    end,
    execute = function(self, ai, token, scoringInfo, jump)
        g_jumpedTurn[token.charid] = TurnKey()
        ai:LogDecision("HERO JUMP", {
            targets = MonsterAI.TokenLogName(scoringInfo.target),
            score = scoringInfo.heroValue,
            reason = "high ground over the target",
        })
        ai:ExecuteAbility(token, jump, {{loc = scoringInfo.loc}}, {sleep = 0.4})
    end,
}

--Positioning: shared helpers ---------------------------------------------------------

--value (attack-value units) of ending a turn Hidden: monsters must find the
--hero before they can strike it, and its next strike has an edge.
HeroAI.hideValue = 0.3
--value of the surge Black Ash Teleport grants when the hero hides.
HeroAI.surgeValue = 0.05
--least position gain (HeroAI.PositionValue) worth walking for after acting.
HeroAI.repositionMinimumGain = 0.04
--least gain worth spending a maneuver on a teleport.
HeroAI.teleportMinimumGain = 0.05
--teleport squares whose strikes are worked out (the best by position first).
HeroAI.teleportStrikeChecks = 12
--teleport squares tested for hiding (StaysHiddenAt is costly).
HeroAI.teleportHideChecks = 80
--least value a certain-damage maneuver (Practical Magic's damage) is given
--whenever it has a target: damage with no roll is a sure return.
HeroAI.certainDamageFloor = 0.1

--- True while the hero's main action this turn is unspent.
--- @param token CharacterToken
--- @return boolean
local function MainActionLeft(token)
    local left = false
    pcall(function()
        local rid = CharacterResource.actionResourceId
        local props = token.properties
        left = ((props:GetResources()[rid] or 0) - (props:GetResourceUsage(rid, "turn") or 0)) > 0
    end)
    return left
end
HeroAI.MainActionLeft = MainActionLeft

--- The best value the hero's strikes have from loc, with extraEdges added (a
--- hero hidden there strikes with an edge): value, target. Uses the planner's
--- own target search, so range, line of sight and the edge tactics count; no
--- charges (the square is where the hero ends up).
--- @param ai MonsterAI
--- @param token CharacterToken
--- @param strikes ActivatedAbility[]
--- @param loc Loc
--- @param extraEdges number|nil
--- @return number, CharacterToken|nil
local function StrikeValueFrom(ai, token, strikes, loc, extraEdges)
    local best, bestTarget = 0, nil
    local noCharge = ai:try_get("_tmp_noCharge", false)
    ai._tmp_noCharge = true
    for _,ability in ipairs(strikes) do
        local ok, valid = pcall(function() return ai:FindValidTargetsOfStrike(token, ability, loc) end)
        if ok and valid ~= nil then
            for _,info in ipairs(valid) do
                local value = HeroAI.AttackValue(token, ability, info.token, (info.edges or 0) + (extraEdges or 0))
                if value > best then
                    best, bestTarget = value, info.token
                end
            end
        end
    end
    ai._tmp_noCharge = noCharge
    return best, bestTarget
end

--- The best the hero can do by walking (with what movement it has left): its
--- best strike plus position when its main action is unspent, else its best
--- position. Provoked opportunity attacks are charged. Includes standing still.
--- @param ai MonsterAI
--- @param token CharacterToken
--- @param strikes ActivatedAbility[]
--- @return number
local function BestWalkValue(ai, token, strikes)
    local penalty = MonsterAI.OpportunityAttackPenaltyFor(token)
    local function Value(loc, provokes)
        local value = HeroAI.PositionValue(token, loc)*(#strikes > 0 and HeroAI.positionWeight or 1)
        if #strikes > 0 then
            value = value + StrikeValueFrom(ai, token, strikes, loc)
        end
        return value - (provokes or 0)*penalty/HeroAI.valueWeight
    end
    local best = Value(token.loc, 0)
    for _,info in pairs(ai.paths or {}) do
        best = math.max(best, Value(info.loc, info.provokes))
    end
    return best
end

--- Free squares within range of a self teleport that its targeting accepts.
--- @param ai MonsterAI
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param range number
--- @return Loc[]
local function TeleportSquares(ai, token, ability, range)
    local predicate = nil
    pcall(function() predicate = ability:TargetLocPassesFilterPredicate(token, {}) end)
    predicate = predicate or function(_) return true end
    local result = {}
    local r = math.floor(range)
    for dx=-r,r do
        for dy=-r,r do
            if dx ~= 0 or dy ~= 0 then
                local loc = token.loc:dir(dx, dy)
                if token.loc:DistanceInTiles(loc) <= range and predicate(loc)
                    and not ai:MovementLocOverlapsCreature(token, loc) then
                    result[#result+1] = loc
                end
            end
        end
    end
    return result
end

--- Plans a self teleport (a maneuver). Before the main action it is worth what
--- it adds to the main action: a strike from the new square (high ground, out
--- of an adjacent monster's reach for a ranged hero, hidden for an edge) beyond
--- the best the hero can do by walking. After the main action it is worth the
--- better square to end the turn on (out of danger, high, hidden) beyond the
--- best square it can walk to. hides: the teleport lets the hero hide where it
--- lands (Black Ash Teleport). Returns scoring info or nil, reason.
--- @param ai MonsterAI
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param range number
--- @param hides boolean
--- @return table|nil, string|nil
local function PlanTeleport(ai, token, ability, range, hides)
    local squares = TeleportSquares(ai, token, ability, range)
    if #squares == 0 then
        return nil, "no free square in range"
    end
    local mainLeft = MainActionLeft(token)
    local strikes = mainLeft and MainStrikes(token) or {}

    local candidates = {}
    for _,loc in ipairs(squares) do
        candidates[#candidates+1] = {loc = loc, position = HeroAI.PositionValue(token, loc)}
    end
    table.sort(candidates, function(a, b) return a.position > b.position end)
    local anyHidden = false
    if hides then
        for i=1,math.min(HeroAI.teleportHideChecks, #candidates) do
            local candidate = candidates[i]
            candidate.hidden = ai:StaysHiddenAt(token, candidate.loc)
            anyHidden = anyHidden or candidate.hidden
        end
    end
    local hideBonus = HeroAI.hideValue + HeroAI.surgeValue

    local walkBest = BestWalkValue(ai, token, strikes)
    local best = nil
    if #strikes > 0 then
        --rank by position and hiding, then work out strikes for the best few.
        table.sort(candidates, function(a, b)
            return a.position + (a.hidden and hideBonus or 0) > b.position + (b.hidden and hideBonus or 0)
        end)
        for i=1,math.min(HeroAI.teleportStrikeChecks, #candidates) do
            local candidate = candidates[i]
            local strike, target = StrikeValueFrom(ai, token, strikes, candidate.loc, candidate.hidden and 1 or 0)
            if target ~= nil then
                local value = strike + HeroAI.positionWeight*candidate.position
                local gain = value - walkBest
                if best == nil or gain > best.gain then
                    best = {loc = candidate.loc, gain = gain, target = target, hidden = candidate.hidden == true}
                end
            end
        end
        --Hiding is worth more at the end of the turn (the strike reveals the
        --hero): keep the maneuver for that unless striking from here gains more.
        if best ~= nil and hides and anyHidden and best.gain < hideBonus then
            return nil, string.format("worth %.2f before the strike; kept to hide after it (%.2f)", best.gain, hideBonus)
        end
    else
        for _,candidate in ipairs(candidates) do
            local value = candidate.position + (candidate.hidden and hideBonus or 0)
            local gain = value - walkBest
            if best == nil or gain > best.gain then
                best = {loc = candidate.loc, gain = gain, hidden = candidate.hidden == true}
            end
        end
    end
    if best == nil or best.gain < HeroAI.teleportMinimumGain then
        return nil, string.format("no square gains enough (best %.2f)", best ~= nil and best.gain or 0)
    end
    return {
        score = HeroAI.maneuverBase*0.6 + HeroAI.valueWeight*best.gain,
        teleportLoc = best.loc,
        hidden = best.hidden,
        target = best.target,
        heroValue = best.gain,
        beforeStrike = #strikes > 0,
    }
end

--- Cast a planned teleport. The hide that follows (Black Ash Teleport) is
--- answered by the rules or by the prompt fallback, which accepts it.
local function ExecuteTeleport(ai, token, ability, scoringInfo)
    ai:LogDecision("HERO TELEPORT", {
        ability = ability.name,
        to = MonsterAI.LocLogName(scoringInfo.teleportLoc),
        score = scoringInfo.heroValue,
        reason = string.format("%s%s", scoringInfo.beforeStrike and "sets up the strike" or "ends the turn on a better square",
            scoringInfo.hidden and ", hidden there" or ""),
    })
    ai:ExecuteAbility(token, ability, {{loc = scoringInfo.teleportLoc}}, {sleep = 0.4})
end

--Shadow: Black Ash Teleport ---------------------------------------------------------
--Teleport up to 5 squares and hide there if the hero has concealment or cover.
--Best used after the strike to vanish into hiding; before it only when the new
--square makes the strike much better.

MonsterAI:RegisterMove{
    id = "Hero: Black Ash Teleport",
    heroes = true,
    category = "Maneuvers",
    abilities = {"Black Ash Teleport"},
    description = "Teleport into concealment and hide, or to a square that makes the strike better.",
    score = function(self, ai, token, ability)
        local range = tonumber(ability:GetRange(token.properties)) or 5
        return PlanTeleport(ai, token, ability, range, true)
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ExecuteTeleport(ai, token, ability, scoringInfo)
    end,
}

--Elementalist: Practical Magic ---------------------------------------------------------
--One maneuver, three uses: damage equal to Reason on a creature in Hurl
--Element's range (no roll: a sure return), Knockback at that range rolling
--Reason (worth it only when the push slams the target into something or off a
--ledge), or a teleport of Reason squares. Each is scored and the best is cast.
--The three are hidden abilities on the hero ("Practical Magic - Hurl" etc.).

local g_practicalMagicTypes = {"acid", "cold", "corruption", "fire", "lightning", "poison", "sonic"}

--- The hero's ability with this exact name, or nil.
local function FindOwnAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities() or {}) do
        if ability.name == name then
            return ability
        end
    end
    return nil
end

local function ReasonScore(token)
    local value = 0
    pcall(function() value = token.properties:GetAttribute("rea"):Modifier() end)
    return tonumber(value) or 0
end

--- The damage type (mode) that does the most to target, and that damage.
--- @param target CharacterToken
--- @param amount number
--- @return integer mode, number damage
local function BestDamageType(target, amount)
    local bestMode, bestDamage = 1, nil
    for mode,damageType in ipairs(g_practicalMagicTypes) do
        local damage = amount
        pcall(function()
            local immunity = target.properties:DamageResistanceEntry(damageType, true)
            local weakness = target.properties:DamageResistanceEntry(damageType, false)
            damage = amount - (immunity ~= nil and immunity:try_get("dr", 0) or 0)
                - (weakness ~= nil and weakness:try_get("dr", 0) or 0)
        end)
        damage = math.max(0, damage)
        if bestDamage == nil or damage > bestDamage then
            bestMode, bestDamage = mode, damage
        end
    end
    return bestMode, bestDamage or amount
end

--- How far a push of `distance` really moves the target: less its Stability,
--- plus its Forced Movement Increase and the pusher's push bonus.
local function PushDistanceAgainst(token, target, distance)
    local result = distance
    pcall(function()
        local props = target.properties
        local stability = props:Stability()
        --An ally chooses not to resist, so its stability is ignored.
        if token:IsFriend(target) or token.properties:CalculateNamedCustomAttribute("Ignore Stability") > 0 then
            stability = 0
        end
        result = distance - stability + props:CalculateNamedCustomAttribute("Forced Movement Increase")
            + token.properties:ForcedMovementBonus("push")
    end)
    return math.max(0, result)
end

--- The best Practical Magic damage: {score, ability, target, mode, value}.
local function PlanPracticalHurl(ai, token, ability)
    local amount = ReasonScore(token)
    if amount <= 0 then
        return nil
    end
    local best = nil
    for _,entry in ipairs(HeroAI.Threats().list) do
        local enemy = entry.token
        if ai:StrikePairIsLegal(ability, token, enemy) then
            local mode, damage = BestDamageType(enemy, amount)
            if damage > 0 then
                local value = HeroAI.DamageValue(enemy, {damage, damage, damage}, {0, 0, 1})
                value = math.max(value, HeroAI.certainDamageFloor)
                if best == nil or value > best.value then
                    best = {value = value, target = enemy, mode = mode, damage = damage}
                end
            end
        end
    end
    if best == nil then
        return nil
    end
    best.ability = ability
    best.kind = "damage"
    best.score = HeroAI.maneuverBase + HeroAI.valueWeight*best.value
    return best
end

--- The best Practical Magic knockback: one that pushes a monster into a wall,
--- an object or another creature, or off a ledge. A push into open ground is
--- worth nothing here.
local function PlanPracticalKnockback(ai, token, ability)
    local behavior = HeroAI.PowerRollBehavior(ability)
    if behavior == nil then
        return nil
    end
    local pushes = {}
    for i,text in ipairs(behavior:try_get("tiers", {})) do
        pushes[i] = tonumber(string.match(string.lower(tostring(text)), "push%s+(%d+)")) or 0
    end
    local bonus = HeroAI.RollBonus(token.properties, behavior)
    local best = nil
    for _,entry in ipairs(HeroAI.Threats().list) do
        local enemy = entry.token
        local movable = true
        pcall(function() movable = not enemy.properties:CannotBeForceMoved() end)
        if movable and ai:StrikePairIsLegal(ability, token, enemy) then
            local damages = {0, 0, 0}
            local any = false
            local byDistance = {}
            for tier=1,3 do
                local distance = PushDistanceAgainst(token, enemy, pushes[tier] or 0)
                if distance > 0 then
                    local damage = byDistance[distance]
                    if damage == nil then
                        damage = 0
                        pcall(function() damage = MonsterAI.BestForcedMoveDamage(token, enemy, "push", distance, token.loc) end)
                        byDistance[distance] = damage
                    end
                    damages[tier] = math.max(0, damage)
                    any = any or damages[tier] > 0
                end
            end
            if any then
                local odds = HeroAI.TierOdds(bonus, HeroAI.RulesEdges(token, ability, enemy))
                local value = HeroAI.DamageValue(enemy, damages, odds)
                if best == nil or value > best.value then
                    best = {value = value, target = enemy, damages = damages}
                end
            end
        end
    end
    if best == nil then
        return nil
    end
    best.ability = ability
    best.kind = "knockback"
    best.score = HeroAI.maneuverBase + HeroAI.valueWeight*best.value
    return best
end

MonsterAI:RegisterMove{
    id = "Hero: Practical Magic",
    heroes = true,
    category = "Maneuvers",
    description = "Practical Magic: sure damage, a knockback into something, or a teleport, whichever is worth most.",
    score = function(self, ai, token)
        local options = {}
        local reasons = {}
        local hurl = FindOwnAbility(token, "Practical Magic - Hurl")
        local knockback = FindOwnAbility(token, "Practical Magic - Knockback")
        local teleport = FindOwnAbility(token, "Practical Magic - Teleport")
        if hurl == nil and knockback == nil and teleport == nil then
            return nil, "has no Practical Magic"
        end
        if hurl ~= nil and HeroAI.CanUse(token, hurl) then
            local plan = PlanPracticalHurl(ai, token, hurl)
            if plan ~= nil then options[#options+1] = plan else reasons[#reasons+1] = "damage: no target" end
        end
        if knockback ~= nil and HeroAI.CanUse(token, knockback) then
            local plan = PlanPracticalKnockback(ai, token, knockback)
            if plan ~= nil then options[#options+1] = plan else reasons[#reasons+1] = "knockback: no push into anything" end
        end
        if teleport ~= nil and HeroAI.CanUse(token, teleport) then
            local range = tonumber(teleport:GetRange(token.properties)) or ReasonScore(token)
            local plan, reason = PlanTeleport(ai, token, teleport, range, false)
            if plan ~= nil then
                plan.ability = teleport
                plan.kind = "teleport"
                options[#options+1] = plan
            else
                reasons[#reasons+1] = "teleport: " .. tostring(reason)
            end
        end
        local best = nil
        local summary = {}
        for _,option in ipairs(options) do
            summary[#summary+1] = string.format("%s %.2f", option.kind, option.score)
            if best == nil or option.score > best.score then
                best = option
            end
        end
        if best == nil then
            return nil, #reasons > 0 and table.concat(reasons, "; ") or "no Practical Magic it can afford"
        end
        best.summary = table.concat(summary, ", ")
        best.heroValue = best.value or best.heroValue
        return best
    end,
    execute = function(self, ai, token, scoringInfo)
        local ability = scoringInfo.ability
        ai:LogDecision("HERO PRACTICAL MAGIC", {
            ability = ability.name,
            score = scoringInfo.score,
            targets = scoringInfo.target ~= nil and MonsterAI.TokenLogName(scoringInfo.target) or nil,
            reason = scoringInfo.summary,
        })
        if scoringInfo.kind == "teleport" then
            ExecuteTeleport(ai, token, ability, scoringInfo)
        elseif scoringInfo.kind == "damage" then
            ai:ExecuteAbility(token, ability, {{token = scoringInfo.target}}, {sleep = 0.4, symbols = {mode = scoringInfo.mode}})
        else
            ai:ExecuteAbility(token, ability, {{token = scoringInfo.target}}, {sleep = 0.4})
        end
    end,
}

--Reposition ---------------------------------------------------------------------
--Once its main action is spent, a hero uses the movement it has left to end on
--the best square for its role (HeroAI.PositionValue): a fragile or ranged hero
--backs away from the monsters still to act, a sturdy melee hero stays in their
--faces, everyone climbs to high ground in reach. Once a turn; the Monster AI's
--"advance toward enemy" fallback is skipped for a hero that has acted.

--charid -> TurnKey() of the turn its position was decided.
local g_positionedTurn = {}

MonsterAI:RegisterMove{
    id = "Hero: Reposition",
    heroes = true,
    category = "Movement",
    description = "After acting, move to the best square for the hero's role.",
    score = function(self, ai, token)
        if MainActionLeft(token) then
            return nil, "main action not used yet: its plan picks the square"
        end
        if g_positionedTurn[token.charid] == TurnKey() then
            return nil, "position already decided this turn"
        end
        local here = HeroAI.PositionValue(token, token.loc)
        local penalty = MonsterAI.OpportunityAttackPenaltyFor(token)
        local best = nil
        for _,info in pairs(ai.paths or {}) do
            if (info.cost or 0) > 0 then
                local gain = HeroAI.PositionValue(token, info.loc) - here
                local score = 0.1 + HeroAI.valueWeight*gain - (info.provokes or 0)*penalty - (info.cost or 0)*0.0005
                if gain >= HeroAI.repositionMinimumGain and (best == nil or score > best.score) then
                    best = {score = score, loc = info.loc, heroValue = gain, provokes = info.provokes or 0}
                end
            end
        end
        if best == nil or best.score <= 0.1 then
            g_positionedTurn[token.charid] = TurnKey()
            return nil, string.format("no square is worth moving to (here %.2f)", here)
        end
        return best
    end,
    execute = function(self, ai, token, scoringInfo)
        g_positionedTurn[token.charid] = TurnKey()
        ai:LogDecision("HERO REPOSITION", {
            to = MonsterAI.LocLogName(scoringInfo.loc),
            score = scoringInfo.heroValue,
            reason = string.format("better square for its role%s",
                scoringInfo.provokes > 0 and string.format(", provokes %d", scoringInfo.provokes) or ""),
        })
        ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(0.4)
    end,
}

local g_baseKeepsPosition = MonsterAI.KeepsPositionAfterActing
function MonsterAI:KeepsPositionAfterActing(token)
    if not MonsterAI.IsAIHero(token) then
        return g_baseKeepsPosition(self, token)
    end
    return not MainActionLeft(token)
end

--Empowering the next strike ---------------------------------------------------------
--Make Peace With Your God! (5 Ferocity: a surge, and the next ability roll this turn
--is tier 3), Star Power (next power roll this turn at least tier 2, +2 speed) and
--Coat the Blade (two surges). Each is worth what it adds to the best main action the
--hero can still pay for after it (HeroAI.TurnValue with the boost). It scores as
--that boosted main action would, so it goes ahead of the plain strike when it adds
--at least empowerMinimumGain, and once a turn.

HeroAI.empowerMinimumGain = 0.05

--- @type {ability: string, surges: number|nil, speed: number|nil, odds: nil|fun(odds: number[]): number[]}[]
local g_empowerBoosts = {
    {ability = "Make Peace With Your God!", surges = 1, odds = function(odds) return {0, 0, 1} end},
    {ability = "Star Power", speed = 2, odds = function(odds) return {0, odds[1] + odds[2], odds[3]} end},
    {ability = "Coat the Blade", surges = 2},
}

local g_empoweredTurn = {}

for _,boost in ipairs(g_empowerBoosts) do
    MonsterAI:RegisterMove{
        id = "Hero: " .. boost.ability,
        heroes = true,
        category = "Maneuvers",
        abilities = {boost.ability},
        description = "Boost the hero's main action first when it makes that action worth clearly more.",
        score = function(self, ai, token, ability)
            if not MainActionLeft(token) then
                return nil, "main action already used"
            end
            local key = token.charid .. "|" .. boost.ability
            if g_empoweredTurn[key] == TurnKey() then
                return nil, "already used this turn"
            end
            local surgeDamage = HeroAI.SurgeDamage ~= nil and HeroAI.SurgeDamage(token.properties) or 2
            local now = HeroAI.TurnValue(token)
            local boosted = HeroAI.TurnValue(token, false, {
                spend = HeroAI.HeroicCost(token, ability),
                surgeDamage = (boost.surges or 0)*surgeDamage,
                oddsTransform = boost.odds,
                speed = boost.speed,
            })
            local gain = boosted - now
            if gain < HeroAI.empowerMinimumGain then
                return nil, string.format("adds too little to the main action (%.2f -> %.2f)", now, boosted)
            end
            return {
                score = HeroAI.mainActionBase + HeroAI.valueWeight*boosted - HeroAI.ResourcePenalty(token, ability) + 0.01,
                heroValue = gain,
            }
        end,
        execute = function(self, ai, token, scoringInfo, ability)
            g_empoweredTurn[token.charid .. "|" .. boost.ability] = TurnKey()
            ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = 0.3})
        end,
    }
end

--Shadow: Shadowstrike ----------------------------------------------------------------
--5 Insight: two signature strikes. Walk to the square where the hero's best
--signature strike is worth most and use it there; each strike's ability and target
--is picked when its prompt comes up (HeroPromptFallback's ability choice). Worth
--about two strikes, a little less since the first may already kill.

HeroAI.secondStrikeFactor = 0.8

MonsterAI:RegisterMove{
    id = "Hero: Shadowstrike",
    heroes = true,
    category = "Main Actions",
    abilities = {"Shadowstrike"},
    description = "Make two signature strikes from the square where they are worth most.",
    score = function(self, ai, token, ability)
        local strikes = {}
        for _,other in ipairs(token.properties:GetActivatedAbilities() or {}) do
            if other.categorization == "Signature Ability" and HeroAI.TierDamages(token.properties, other) ~= nil then
                strikes[#strikes+1] = other
            end
        end
        if #strikes == 0 then
            return nil, "no signature strike"
        end
        local penalty = MonsterAI.OpportunityAttackPenaltyFor(token)
        local best = nil
        local function Consider(loc, cost, provokes)
            local value = StrikeValueFrom(ai, token, strikes, loc)
            if value <= 0 then
                return
            end
            value = value*(1 + HeroAI.secondStrikeFactor)
            local score = HeroAI.mainActionBase + HeroAI.valueWeight*value - HeroAI.ResourcePenalty(token, ability)
                - (provokes or 0)*penalty - (cost or 0)*0.001
            if best == nil or score > best.score then
                best = {score = score, loc = loc, heroValue = value}
            end
        end
        Consider(token.loc, 0, 0)
        for _,info in pairs(ai.paths or {}) do
            Consider(info.loc, info.cost, info.provokes)
        end
        if best == nil then
            return nil, "no signature strike reaches a monster from a reachable square"
        end
        return best
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        if not ai:MovementTokenIsAtLoc(token, scoringInfo.loc) then
            ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
            ai.Sleep(0.4)
        end
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = 0.4})
    end,
}

--Tactician: Battle Cry ---------------------------------------------------------------
--Up to three allies gain 1, 2 or 3 surges (power roll). Surges last until spent, so
--each ally's share is what the surges add to its best main action (HeroAI.TurnValue
--with the extra damage), weighted by the chance of each tier. Cast on the allies it
--helps most, when the total is worth the Focus.

HeroAI.battleCryMinimumValue = 0.1

--- The hero's power roll behavior on an ability (the first), or nil.
--- @param ability ActivatedAbility
--- @return table|nil
local function FirstPowerRoll(ability)
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
            return behavior
        end
    end
    return nil
end

--- True when `other` is a creature the ability may target from where the hero stands.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param other CharacterToken
--- @return boolean
local function CanTargetFromHere(token, ability, other)
    local ok, legal = pcall(function()
        local range = tonumber(ability:GetRange(token.properties)) or 1
        return MonsterAI.TargetDistance(token, other) <= range
            and ability:TargetPassesFilter(token, other, {})
            and token:GetLineOfSight(other, token.properties:GetPierceWalls()) > 0
    end)
    return ok and legal == true
end

MonsterAI:RegisterMove{
    id = "Hero: Battle Cry",
    heroes = true,
    category = "Maneuvers",
    abilities = {"Battle Cry"},
    description = "Give surges to the allies whose next attacks they improve most.",
    score = function(self, ai, token, ability)
        local behavior = FirstPowerRoll(ability)
        if behavior == nil then
            return nil, "no power roll"
        end
        local odds = HeroAI.TierOdds(HeroAI.RollBonus(token.properties, behavior), 0)
        local picks = {}
        for _,ally in ipairs(dmhub.allTokens) do
            if ally.charid ~= token.charid and ally.valid and ally.properties ~= nil and ally:IsFriend(token)
                and HeroAI.IsHeroToken(ally) and not ally.properties:IsDead()
                and CanTargetFromHere(token, ability, ally) then
                local surgeDamage = HeroAI.SurgeDamage ~= nil and HeroAI.SurgeDamage(ally.properties) or 2
                local base = HeroAI.TurnValue(ally)
                local gain = 0
                for tier=1,3 do
                    if odds[tier] > 0 then
                        gain = gain + odds[tier]*(HeroAI.TurnValue(ally, false, {surgeDamage = tier*surgeDamage}) - base)
                    end
                end
                if gain > 0 then
                    picks[#picks+1] = {token = ally, gain = gain}
                end
            end
        end
        table.sort(picks, function(a, b) return a.gain > b.gain end)
        local count = math.max(1, tonumber(ability:GetNumTargets(token)) or 3)
        local targets, value, names = {}, 0, {}
        for i=1,math.min(count, #picks) do
            targets[#targets+1] = {token = picks[i].token}
            value = value + picks[i].gain
            names[#names+1] = string.format("%s %.2f", tostring(picks[i].token.name), picks[i].gain)
        end
        if value < HeroAI.battleCryMinimumValue then
            return nil, string.format("surges add too little (%.2f)", value)
        end
        return {
            score = HeroAI.maneuverBase + HeroAI.valueWeight*value - HeroAI.ResourcePenalty(token, ability),
            heroValue = value,
            targets = targets,
            plan = table.concat(names, ", "),
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:LogDecision("HERO BATTLE CRY", {score = scoringInfo.heroValue, plan = scoringInfo.plan})
        ai:ExecuteAbility(token, ability, scoringInfo.targets, {sleep = 0.3})
    end,
}

--Forced movement with no damage: Kinetic Grip -------------------------------------------
--Worth the damage the slide deals (into walls, other creatures, off ledges), taken
--from MonsterAI.BestForcedMoveDamage for each tier's distance, plus a little for a
--tier that knocks prone. Used from where the hero stands, only when a slide hurts.

HeroAI.forcedMoveMinimumValue = 0.1
--value of knocking a monster prone.
HeroAI.proneValue = 0.03

local g_characteristicLetters = {m = "mgt", a = "agl", r = "rea", i = "inu", p = "prs"}

--- A tier's forced movement: kind ("push", "pull", "slide") and distance before the
--- target's Stability ("Slide 2 + R" adds Reason), or nil.
--- @param props creature
--- @param text string
--- @return string|nil, number
local function TierForcedMove(props, text)
    local lower = string.lower(text or "")
    for _,kind in ipairs({"push", "pull", "slide"}) do
        local n, rest = string.match(lower, "%f[%a]" .. kind .. "%s+(%d+)(.*)")
        if n ~= nil then
            local distance = tonumber(n) or 0
            local letter = string.match(rest, "^%s*%+%s*(%a)%f[%A]")
            local attrid = letter ~= nil and g_characteristicLetters[letter] or nil
            if attrid ~= nil then
                pcall(function() distance = distance + props:GetAttribute(attrid):Modifier() end)
            end
            return kind, distance
        end
    end
    return nil, 0
end

local g_forcedMoveAbilities = {"Kinetic Grip"}

for _,abilityName in ipairs(g_forcedMoveAbilities) do
    MonsterAI:RegisterMove{
        id = "Hero: " .. abilityName,
        heroes = true,
        category = "Main Actions",
        abilities = {abilityName},
        description = "Slide a monster into something that hurts it.",
        score = function(self, ai, token, ability)
            local behavior = FirstPowerRoll(ability)
            if behavior == nil then
                return nil, "no power roll"
            end
            local tiers = behavior:try_get("tiers") or {}
            local best = nil
            for _,entry in ipairs(HeroAI.Threats().list) do
                local enemy = entry.token
                if CanTargetFromHere(token, ability, enemy)
                    and enemy.properties:CalculateNamedCustomAttribute("Cannot Be Force Moved") <= 0 then
                    local odds = HeroAI.TierOdds(HeroAI.RollBonus(token.properties, behavior), HeroAI.RulesEdges(token, ability, enemy))
                    local stability = 0
                    pcall(function() stability = enemy.properties:Stability() end)
                    local value = 0
                    local byDistance = {}
                    for tier=1,3 do
                        local kind, distance = TierForcedMove(token.properties, tiers[tier])
                        distance = distance - stability
                        if kind ~= nil and distance > 0 and odds[tier] > 0 then
                            local key = kind .. distance
                            local damage = byDistance[key]
                            if damage == nil then
                                damage = MonsterAI.BestForcedMoveDamage(token, enemy, kind, distance, token.loc)
                                byDistance[key] = damage
                            end
                            if damage > 0 then
                                value = value + odds[tier]*HeroAI.DamageValue(enemy, {damage, damage, damage}, {0, 0, 1})
                            end
                        end
                        if string.find(string.lower(tiers[tier] or ""), "prone", 1, true) ~= nil then
                            value = value + odds[tier]*HeroAI.proneValue
                        end
                    end
                    if best == nil or value > best.heroValue then
                        best = {heroValue = value, targetid = enemy.charid, name = enemy.name}
                    end
                end
            end
            if best == nil then
                return nil, "no monster in range"
            end
            if best.heroValue < HeroAI.forcedMoveMinimumValue then
                return nil, string.format("no slide that hurts (best %.2f on %s)", best.heroValue, tostring(best.name))
            end
            best.score = HeroAI.mainActionBase + HeroAI.valueWeight*best.heroValue - HeroAI.ResourcePenalty(token, ability)
            return best
        end,
        execute = function(self, ai, token, scoringInfo, ability)
            local target = dmhub.GetTokenById(scoringInfo.targetid)
            if target == nil or not target.valid then
                return
            end
            ai:LogDecision("HERO FORCED MOVE", {ability = ability.name, targets = tostring(target.name), score = scoringInfo.heroValue})
            ai:ExecuteAbility(token, ability, {{token = target}}, {sleep = 0.3})
        end,
    }
end

--Null: Null Field -----------------------------------------------------------------------
--A maneuver that raises an aura lasting until the Null is dying or ends it, so it is
--cast whenever it is not up and a monster is still standing. The value is a flat
--estimate of the potency reduction over the rest of the fight: high enough to beat
--any heal that is not urgent, since one maneuver buys it for the whole fight.

--value of putting the Null Field up.
HeroAI.nullFieldValue = 0.6
local g_nullFieldEffectId = "ba09d04a-c454-46d6-9d85-f0c6503535c1"

MonsterAI:RegisterMove{
    id = "Hero: Null Field",
    heroes = true,
    category = "Maneuvers",
    abilities = {"Null Field"},
    description = "Raise the Null Field when it is not up.",
    score = function(self, ai, token, ability)
        for _,effect in ipairs(token.properties:ActiveOngoingEffects()) do
            if effect:try_get("ongoingEffectid") == g_nullFieldEffectId then
                return nil, "already up"
            end
        end
        local enemies = 0
        for _,other in ipairs(dmhub.allTokens) do
            if other.valid and other.properties ~= nil and not other:IsFriend(token) and not other.properties:IsDead() then
                enemies = enemies + 1
            end
        end
        if enemies == 0 then
            return nil, "no monster left"
        end
        return {
            score = HeroAI.maneuverBase + HeroAI.valueWeight*HeroAI.nullFieldValue - HeroAI.ResourcePenalty(token, ability),
            heroValue = HeroAI.nullFieldValue,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:LogDecision("HERO NULL FIELD", {score = scoringInfo.heroValue})
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = 0.3})
    end,
}

--Ally buffs: Iron, Perfect Clarity, Precognition, Sermon of Grace ------------------------
--Each is valued by what it adds to the ally it lands on: a boosted next attack
--(HeroAI.TurnValue with the buff, less without it) for allies still to act this round,
--Temporary Stamina or harm prevented (HeroAI.SupportValue) for allies in danger. A
--Talent that would be strained by the Clarity also pays that ability's strain.

HeroAI.buffMinimumValue = 0.1
--cost of the Strained effect, per ability (Iron: no maneuvers; Perfect Clarity: 1d6 damage
--and no triggered actions).
HeroAI.strainPenalty = {["Iron"] = 0.1, ["Perfect Clarity"] = 0.08}
--share of the damage aimed at a creature that a bane on those rolls stops.
HeroAI.baneDamageShare = 0.2
--share of a surge's value counted for an ally who already acted (surges keep).
HeroAI.laterSurgeShare = 0.5

--- Strain cost of casting this ability now: nothing unless it leaves the hero below 0.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @return number
local function StrainPenalty(token, ability)
    local cost = HeroAI.HeroicCost(token, ability)
    if cost <= 0 or HeroAI.HeroicAvailable(token) - cost >= 0 then
        return 0
    end
    return HeroAI.strainPenalty[ability.name] or 0
end

--- Living heroes on the caster's side (the caster too) the ability can target from here.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @return CharacterToken[]
local function AlliesInReach(token, ability)
    local result = {}
    for _,ally in ipairs(dmhub.allTokens) do
        if ally.valid and ally.properties ~= nil and (ally.charid == token.charid or ally:IsFriend(token))
            and HeroAI.IsHeroToken(ally) and not ally.properties:IsDead()
            and (ally.charid == token.charid or CanTargetFromHere(token, ability, ally)) then
            result[#result+1] = ally
        end
    end
    return result
end

--- Tier odds with a double edge: every result moves up a tier.
--- @param odds number[]
--- @return number[]
local function DoubleEdgeOdds(odds)
    return {0, odds[1], odds[2] + odds[3]}
end

--- Stamina and Temporary Stamina the creature has now.
--- @param target CharacterToken
--- @return number current, number temp
local function StaminaNow(target)
    ---@type any, any
    local current, temp = 0, 0
    pcall(function() current = target.properties:CurrentHitpoints() end)
    pcall(function() temp = target.properties:TemporaryHitpoints() end)
    return tonumber(current) or 0, tonumber(temp) or 0
end

--- What the buff is worth on one ally, and a short note for the log.
--- @alias BuffValueFn fun(token: CharacterToken, ability: ActivatedAbility, ally: CharacterToken): number, string

---@type table<string, BuffValueFn>
local g_buffValue = {
    ["Perfect Clarity"] = function(token, ability, ally)
        if ally.charid ~= token.charid and HeroAI.HasActed(ally) then
            return 0, "acted"
        end
        local spend = ally.charid == token.charid and HeroAI.HeroicCost(token, ability) or 0
        local gain = HeroAI.TurnValue(ally, false, {oddsTransform = DoubleEdgeOdds, speed = 3, spend = spend}) - HeroAI.TurnValue(ally)
        return math.max(0, gain), "double edge"
    end,
    ["Iron"] = function(token, ability, ally)
        local _, temp = StaminaNow(ally)
        local shield = HeroAI.SupportValue(ally, {heal = 0, temp = 10})
        local surgeDamage = HeroAI.SurgeDamage ~= nil and HeroAI.SurgeDamage(ally.properties) or 2
        local spend = ally.charid == token.charid and HeroAI.HeroicCost(token, ability) or 0
        local surges = HeroAI.TurnValue(ally, false, {surgeDamage = 2*surgeDamage, spend = spend}) - HeroAI.TurnValue(ally)
        if ally.charid ~= token.charid and HeroAI.HasActed(ally) then
            surges = surges*HeroAI.laterSurgeShare
        end
        return shield + math.max(0, surges), string.format("temp %d->10", temp)
    end,
    ["Precognition"] = function(token, ability, ally)
        local current, temp = StaminaNow(ally)
        local incoming = HeroAI.Danger(ally)*math.max(1, current + temp)
        local prevented = incoming*HeroAI.baneDamageShare
        if prevented <= 0 then
            return 0, "no danger"
        end
        --harm prevented counts like Temporary Stamina on top of what it has.
        return HeroAI.SupportValue(ally, {heal = 0, temp = temp + prevented}), string.format("prevents %.1f", prevented)
    end,
}

for abilityName,valueFn in pairs(g_buffValue) do
    MonsterAI:RegisterMove{
        id = "Hero: " .. abilityName,
        heroes = true,
        category = abilityName == "Precognition" and "Main Actions" or "Maneuvers",
        abilities = {abilityName},
        description = "Use it on the ally it helps most.",
        score = function(self, ai, token, ability)
            if not HeroAI.CanUse(token, ability) then
                return nil, "can't use it now"
            end
            local best = nil
            for _,ally in ipairs(AlliesInReach(token, ability)) do
                local value, note = valueFn(token, ability, ally)
                if best == nil or value > best.heroValue then
                    best = {heroValue = value, targetid = ally.charid, plan = string.format("%s: %s", tostring(ally.name), note)}
                end
            end
            if best == nil then
                return nil, "no ally in range"
            end
            local strain = StrainPenalty(token, ability)
            local net = best.heroValue - strain
            if net < HeroAI.buffMinimumValue then
                return nil, string.format("helps too little (%.2f, strain %.2f, %s)", best.heroValue, strain, best.plan)
            end
            local base = abilityName == "Precognition" and HeroAI.mainActionBase or HeroAI.maneuverBase
            best.score = base + HeroAI.valueWeight*net - HeroAI.ResourcePenalty(token, ability)
            return best
        end,
        execute = function(self, ai, token, scoringInfo, ability)
            local target = dmhub.GetTokenById(scoringInfo.targetid)
            if target == nil or not target.valid then
                return
            end
            ai:LogDecision("HERO BUFF", {ability = ability.name, plan = scoringInfo.plan, score = scoringInfo.heroValue})
            ai:ExecuteAbility(token, ability, {{token = target}}, {sleep = 0.3})
        end,
    }
end

--Sermon of Grace: every ally in the burst may spend a Recovery. Worth the heals that do
--not waste a Recovery, summed (each target decides for itself when the prompt comes).
MonsterAI:RegisterMove{
    id = "Hero: Sermon of Grace",
    heroes = true,
    category = "Main Actions",
    abilities = {"Sermon of Grace"},
    description = "Let the allies around you spend Recoveries when enough of them need it.",
    score = function(self, ai, token, ability)
        if not HeroAI.CanUse(token, ability) then
            return nil, "can't use it now"
        end
        local range = tonumber(ability:GetRange(token.properties)) or 4
        local targets, value, names = {}, 0, {}
        for _,ally in ipairs(dmhub.allTokens) do
            if ally.valid and ally.properties ~= nil and (ally.charid == token.charid or ally:IsFriend(token))
                and HeroAI.IsHeroToken(ally) and not ally.properties:IsDead()
                and (ally.charid == token.charid or MonsterAI.TargetDistance(token, ally) <= range) then
                targets[#targets+1] = {token = ally}
                local heal = HeroAI.RecoveryHeal(ally)
                local gain = heal > 0 and HeroAI.SupportValue(ally, {heal = heal, temp = 0, recovery = true}) or 0
                if gain > 0 then
                    value = value + gain
                    names[#names+1] = string.format("%s %.2f", tostring(ally.name), gain)
                end
            end
        end
        if value < HeroAI.buffMinimumValue then
            return nil, string.format("heals too little (%.2f)", value)
        end
        return {
            score = HeroAI.mainActionBase + HeroAI.valueWeight*value - HeroAI.ResourcePenalty(token, ability),
            heroValue = value,
            targets = targets,
            plan = table.concat(names, ", "),
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:LogDecision("HERO BUFF", {ability = ability.name, plan = scoringInfo.plan, score = scoringInfo.heroValue})
        ai:ExecuteAbility(token, ability, scoringInfo.targets, {sleep = 0.3})
    end,
}

--Human: Determination ends frightened, slowed or weakened as a maneuver.
local g_determinationConditions = {"Frightened", "Slowed", "Weakened"}

MonsterAI:RegisterMove{
    id = "Hero: Determination",
    heroes = true,
    category = "Maneuvers",
    abilities = {"Determination"},
    description = "End frightened, slowed or weakened.",
    score = function(self, ai, token, ability)
        local value, names = 0, {}
        for _,name in ipairs(g_determinationConditions) do
            local has = false
            pcall(function() has = token.properties:HasNamedCondition(name) end)
            if has then
                value = value + (MonsterAI.conditionSeverity[string.lower(name)] or 2)*HeroAI.conditionValue
                names[#names+1] = name
            end
        end
        if value <= 0 then
            return nil, "nothing to end"
        end
        return {
            score = HeroAI.maneuverBase + HeroAI.valueWeight*value,
            heroValue = value,
            plan = table.concat(names, ", "),
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:LogDecision("HERO BUFF", {ability = ability.name, plan = scoringInfo.plan, score = scoringInfo.heroValue})
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = 0.3})
    end,
}
