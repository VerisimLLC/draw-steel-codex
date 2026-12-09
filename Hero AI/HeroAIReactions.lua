--Hero AI: reactions to power rolls -------------------------------------------------
--A power-roll trigger card (Inertial Shield, Parry, Judgment's bane, Word of
--Guidance, Advanced Tactics, Draconian Guard ...) changes a roll that is being
--made right now. This works out what the change is worth from the card's own
--effect fields and the live roll:
--  * the roll: the cast in progress for the roller (ActivatedAbility.coroutineStorage)
--    gives the ability and its tiers; the roll dialog's shared state gives the
--    landed total and the tier texts as already modified, when it is published.
--  * the effect: edges and banes, tier up or down, forced tiers, +/- to the total,
--    half or double damage, a damage modifier ("-Target.Level"), surges, potency.
--  * against an enemy's roll on a hero: the harm it prevents (Stamina, dropping to
--    dying, dying outright, a condition's potency). On an ally's roll against a
--    monster: the extra threat removed (HeroAI.DamageValue).
--Its cost is the Heroic Resource it spends, and, for a card that uses the
--triggered action, what keeping the action for a later monster this round could
--be worth, plus the bleed of a dying hero. A card is taken when its value beats
--its cost by reactionMinimum, and only the best of the hero's open cards that
--compete for the triggered action is taken.
--While the roll's dice are still in the air the decision waits for them (up to
--reactionWaitSeconds), so the hero reacts to the result, as a player would.
--Cards whose effect is not modelled here (changing the target, forced movement
--only) return nil, and HeroTriggerFallback's older rule decides them.

--added to the value a reaction must buy over its cost.
HeroAI.reactionMinimum = 0.03
--what keeping the triggered action for a later monster this round is worth.
HeroAI.triggeredActionReserve = 0.08
--value of one Heroic Resource point the hero's dearest ability needs, and of a spare one.
HeroAI.heroicPointValue = 0.08
HeroAI.spareHeroicPointValue = 0.015
--harm to a hero (SupportValue units): lost Stamina over its maximum times
--reactionHarmWeight, plus reactionDyingHarm for dropping to 0 or below and
--reactionDeathHarm for dying outright.
HeroAI.reactionHarmWeight = 0.6
HeroAI.reactionDyingHarm = 0.6
HeroAI.reactionDeathHarm = 3.0
--harm of a tier whose effect carries a potency check ("M<2 prone"), and how
--much one point of potency changes it.
HeroAI.reactionPotencyHarm = 0.06
--seconds a card on a roll still being thrown waits for the dice.
HeroAI.reactionWaitSeconds = 6

--edges a modification type adds (negative: banes). remove_* and ignore_* depend on
--what the roll has, worked out in EdgeDelta.
local g_modtypeEdges = {
    edge = 1, double_edge = 2, bane = -1, double_bane = -2,
}
local g_modtypeTotal = {
    plusone = 1, plustwo = 2, plusthree = 3, minusone = -1, minustwo = -2, minusthree = -3,
}

--first time each card was seen, by card id (for the dice wait).
local g_firstSeen = {}

--- Net edges the effect adds to a roll that has `current` net edges.
--- @param modtype string
--- @param current number
--- @return number
local function EdgeDelta(modtype, current)
    local delta = g_modtypeEdges[modtype]
    if delta ~= nil then
        return delta
    end
    --These change the final result: a double edge becomes an edge, an edge a bane, and a
    --roll with no edge left after cancelling stays as it is (banes the other way round).
    if modtype == "edge_bane" then
        if current >= 2 then
            return -1
        end
        return current > 0 and -2 or 0
    elseif modtype == "bane_edge" then
        if current <= -2 then
            return 1
        end
        return current < 0 and 2 or 0
    elseif modtype == "bane_double_edge" then
        return current < 0 and 3 or 2
    elseif modtype == "remove_edge" or modtype == "ignore_edges" then
        return current > 0 and -current or 0
    elseif modtype == "remove_bane" or modtype == "ignore_banes" then
        return current < 0 and -current or 0
    end
    return 0
end

--- Tier of a landed 2d10 total.
local function TierOfTotal(total)
    return total <= 11 and 1 or (total <= 16 and 2 or 3)
end

--- The cast in progress whose caster is this creature (the newest one), or nil.
--- @param charid string
--- @return table|nil
function HeroAI.LiveCastOf(charid)
    local best = nil
    for _,info in pairs(ActivatedAbility.coroutineStorage or {}) do
        local caster = info.casterToken
        if caster ~= nil and caster.valid and caster.charid == charid and info.ability ~= nil
            and HeroAI.PowerRollBehavior(info.ability) ~= nil
            and (best == nil or (info.startTime or 0) > (best.startTime or 0)) then
            best = info
        end
    end
    return best
end

--- What is known about the roll a power-roll card is on: {roller, ability, targets (the cast's),
--- tiers, bonus, edges, total (nil while unknown), rolling (dice in the air)},
--- or nil when no live cast with a power roll is found.
--- @param triggerInfo table ActiveTrigger
--- @return table|nil
function HeroAI.RollContext(triggerInfo)
    local rollerToken = triggerInfo.casterid and dmhub.GetCharacterById(triggerInfo.casterid) or nil
    if rollerToken == nil or not rollerToken.valid or rollerToken.properties == nil then
        return nil
    end
    local cast = HeroAI.LiveCastOf(rollerToken.charid)
    if cast == nil then
        return nil
    end
    local behavior = HeroAI.PowerRollBehavior(cast.ability)
    ---@cast behavior -nil
    local result = {
        roller = rollerToken,
        ability = cast.ability,
        targets = cast.targets,
        tiers = behavior:try_get("tiers", {}),
        bonus = HeroAI.RollBonus(rollerToken.properties, behavior),
        edges = 0,
        total = nil,
        rolling = false,
    }
    --the roll dialog's published state, when it is this roller's.
    local share = nil
    pcall(function() share = CharacterPanel.GetAbilityShareData() end)
    local state = share ~= nil and share.casterTokenId == rollerToken.charid and share.dialogState or nil
    if type(state) == "table" and state.isPowerRoll then
        result.edges = tonumber(state.boonValue) or 0
        if type(state.tierTexts) == "table" and state.tierTexts[1] ~= nil then
            result.tiers = state.tierTexts
        end
        if state.rollState == "finished" and tonumber(state.total) ~= nil then
            result.total = tonumber(state.total)
            result.tier = tonumber(state.highlightedTier) or TierOfTotal(result.total)
        elseif state.rollState == "preparing" or state.rollState == "rolling" then
            result.rolling = true
        end
    end
    return result
end

--- Tier odds {p1, p2, p3} of the roll with edgeDelta more net edges and
--- totalDelta added to the total.
local function RollOdds(ctx, edgeDelta, totalDelta)
    if ctx.total ~= nil then
        local tier = ctx.tier or TierOfTotal(ctx.total)
        local shifted = ctx.total + totalDelta + 2*math.max(-1, math.min(1, edgeDelta))
        if edgeDelta ~= 0 or totalDelta ~= 0 then
            --a natural 19-20 stays tier 3 whatever is added.
            if not (tier == 3 and ctx.total >= 19 + ctx.bonus) then
                tier = TierOfTotal(shifted)
            end
            if math.abs(edgeDelta) >= 2 then
                tier = math.max(1, math.min(3, tier + (edgeDelta > 0 and 1 or -1)))
            end
        end
        local odds = {0, 0, 0}
        odds[tier] = 1
        return odds
    end
    return HeroAI.TierOdds(ctx.bonus + totalDelta, ctx.edges + edgeDelta)
end

--- Moves each tier's chance up (+1) or down (-1) a tier.
local function ShiftOdds(odds, by)
    local result = {0, 0, 0}
    for i=1,3 do
        local j = math.max(1, math.min(3, i + by))
        result[j] = result[j] + odds[i]
    end
    return result
end

--- Applies a forced tier ("tier1", "nottierthree" ...) to odds.
local function ForceOdds(odds, modtype)
    if modtype == "tier1" then return {1, 0, 0} end
    if modtype == "tier2" then return {0, 1, 0} end
    if modtype == "tier3" then return {0, 0, 1} end
    if modtype == "nottierthree" then return {odds[1], odds[2] + odds[3], 0} end
    if modtype == "nottierone" then return {0, odds[1] + odds[2], odds[3]} end
    return odds
end

--- Per-tier damage the roll deals the target, with its immunities and weaknesses.
local function TierDamage(ctx, target)
    local damages = {}
    for i=1,3 do
        damages[i] = HeroAI.TierTextDamage(ctx.roller.properties, ctx.tiers[i])
    end
    return HeroAI.ResistedDamages(target, ctx.tiers, damages)
end

--- True when a tier text carries a potency check ("M<2 prone").
local function HasPotency(text)
    return type(text) == "string" and string.find(text, "%u%s*<%s*%-?%d") ~= nil
end

--- The flat damage a "damageModifier" formula ("-Target.Level", "2") adds.
local function DamageModifierValue(owner, target, formula)
    if type(formula) == "number" then
        return formula
    end
    if type(formula) ~= "string" or formula == "" then
        return 0
    end
    local value = tonumber(formula)
    if value ~= nil then
        return value
    end
    pcall(function()
        local lookup = owner.properties:LookupSymbol{target = GenerateSymbols(target.properties)}
        value = tonumber(ExecuteGoblinScript(formula, lookup, 0, "Hero AI reaction damage modifier"))
    end)
    return value or 0
end

--- The highest characteristic score: a hero's surge damage.
--- @param props creature
--- @return number
local function SurgeDamage(props)
    local best = 0
    for _,attrid in ipairs({"mgt", "agl", "rea", "inu", "prs"}) do
        pcall(function()
            best = math.max(best, tonumber(props:GetAttribute(attrid):Modifier()) or 0)
        end)
    end
    return best
end
HeroAI.SurgeDamage = SurgeDamage

--- Harm a hit of `damage` does to a hero now (SupportValue units).
local function HarmOf(target, damage)
    if damage <= 0 then
        return 0
    end
    local current, maxStamina = HeroAI.StaminaOf(target)
    local temp, winded = 0, math.floor(maxStamina/2)
    pcall(function() temp = tonumber(target.properties:TemporaryHitpoints()) or 0 end)
    pcall(function() winded = tonumber(target.properties:BloodiedThreshold()) or winded end)
    local after = current - math.max(0, damage - temp)
    local harm = math.max(0, damage - temp)/maxStamina*HeroAI.reactionHarmWeight
    if current > 0 and after <= 0 then
        harm = harm + HeroAI.reactionDyingHarm
    end
    if after <= -winded then
        harm = harm + HeroAI.reactionDeathHarm
    end
    return harm
end

--- Expected harm of the roll on a hero: per tier, the hit's harm plus the potency
--- effect's, weighted by odds.
local function ExpectedHarm(ctx, target, odds, damages, potencyShift)
    local total = 0
    for i=1,3 do
        local harm = HarmOf(target, damages[i])
        if HasPotency(ctx.tiers[i]) then
            harm = harm + math.max(0, HeroAI.reactionPotencyHarm*(1 + potencyShift))
        end
        total = total + odds[i]*harm
    end
    return total
end

--- What the card's effect does to the roll: new odds, damages and potency shift.
--- nil when the effect is not one this models.
local function ApplyEffect(ctx, prm, owner, target, odds, damages)
    local modtype = prm:try_get("modtype", "none") or "none"
    local modelled = false
    local edgeDelta = EdgeDelta(modtype, ctx.edges)
    local totalDelta = g_modtypeTotal[modtype] or 0
    local newOdds = odds
    if edgeDelta ~= 0 or totalDelta ~= 0 then
        newOdds = RollOdds(ctx, edgeDelta, totalDelta)
        modelled = true
    end
    if modtype == "tierup" then
        newOdds = ShiftOdds(newOdds, 1)
        modelled = true
    elseif modtype == "tierdown" then
        newOdds = ShiftOdds(newOdds, -1)
        modelled = true
    elseif modtype == "tier1" or modtype == "tier2" or modtype == "tier3"
        or modtype == "nottierone" or modtype == "nottierthree" then
        newOdds = ForceOdds(newOdds, modtype)
        modelled = true
    end

    local newDamages = {damages[1], damages[2], damages[3]}
    local multiplier = prm:try_get("damageMultiplier", "full") or "full"
    if multiplier ~= "full" then
        for i=1,3 do
            if multiplier == "half" then
                newDamages[i] = math.floor(newDamages[i]/2)
            elseif multiplier == "double" then
                newDamages[i] = newDamages[i]*2
            else
                newDamages[i] = 0
            end
        end
        modelled = true
    end
    local modifier = DamageModifierValue(owner, target, prm:try_get("damageModifier", ""))
    if modifier ~= 0 then
        for i=1,3 do
            if newDamages[i] > 0 then
                newDamages[i] = math.max(0, newDamages[i] + modifier)
            end
        end
        modelled = true
    end
    local surges = tonumber(prm:try_get("surges", 0)) or 0
    if surges > 0 then
        local each = SurgeDamage(ctx.roller.properties)
        for i=1,3 do
            if newDamages[i] > 0 then
                newDamages[i] = newDamages[i] + surges*each
            end
        end
        modelled = true
    end
    local potency = tonumber(prm:try_get("potencymod", 0)) or 0
    if potency ~= 0 then
        modelled = true
    end
    if not modelled then
        return nil
    end
    return newOdds, newDamages, potency
end

--- Value of a power-roll card's effect on the live roll, or nil when it cannot
--- be judged (no live cast, an effect this does not model, no target).
--- @param token CharacterToken the hero who owns the card
--- @param triggerInfo table ActiveTrigger
--- @return number|nil value, string|nil note
function HeroAI.PowerRollReactionValue(token, triggerInfo)
    local outer = triggerInfo.powerRollModifier
    local prm = outer and outer:try_get("powerRollModifier") or nil
    if prm == nil then
        return nil, "no power roll modifier"
    end
    if prm:try_get("changeTarget", false) then
        return nil, "changes the target"
    end
    local ctx = HeroAI.RollContext(triggerInfo)
    if ctx == nil then
        return nil, "no live roll"
    end
    local enemyRoll = not ctx.roller:IsFriend(token)
    --the creatures the card is about: the one it names, or, when it names the roller
    --itself or a creature on the roller's side (Judgment's bane names the judged
    --monster), every target of the roll on the other side.
    local subjects = {}
    local targetid = triggerInfo:GetTargetId()
    local named = targetid and dmhub.GetCharacterById(targetid) or nil
    if named ~= nil and named.valid and named.properties ~= nil and named.charid ~= ctx.roller.charid
        and named:IsFriend(token) == enemyRoll then
        subjects[1] = named
    else
        for _,entry in ipairs(ctx.targets or {}) do
            local other = type(entry) == "table" and (entry.token or entry) or nil
            local ok, usable = pcall(function()
                return other ~= nil and other.valid and other.properties ~= nil and other:IsFriend(token) == enemyRoll
            end)
            if ok and usable then
                subjects[#subjects+1] = other
            end
        end
    end
    if #subjects == 0 then
        if named == nil then
            return nil, "no target"
        end
        return 0, enemyRoll and "enemy roll on an enemy" or "ally roll on an ally"
    end
    local odds = RollOdds(ctx, 0, 0)
    local total, notes = 0, {}
    for _,target in ipairs(subjects) do
        local damages = TierDamage(ctx, target)
        local newOdds, newDamages, potency = ApplyEffect(ctx, prm, token, target, odds, damages)
        if newOdds == nil then
            return nil, "effect not modelled"
        end
        ---@cast newDamages number[]
        if enemyRoll then
            local before = ExpectedHarm(ctx, target, odds, damages, 0)
            local after = ExpectedHarm(ctx, target, newOdds, newDamages, potency)
            total = total + before - after
            notes[#notes+1] = string.format("harm %.3f -> %.3f on %s", before, after, tostring(target.name))
        else
            local before = HeroAI.DamageValue(target, damages, odds)
            local after = HeroAI.DamageValue(target, newDamages, newOdds)
            total = total + after - before
            notes[#notes+1] = string.format("threat removed %.3f -> %.3f on %s", before, after, tostring(target.name))
        end
    end
    return total, table.concat(notes, "; ")
end

--- What answering this card costs the hero (same units), or nil when it cannot pay.
--- @param token CharacterToken
--- @param triggerInfo table ActiveTrigger
--- @return number|nil
function HeroAI.ReactionCost(token, triggerInfo)
    local cost = tonumber(triggerInfo.heroicResourceCost) or 0
    if cost > HeroAI.HeroicAvailable(token) then
        return nil
    end
    local result = 0
    if cost > 0 then
        local pointValue = HeroAI.HeroicSurplus(token) >= cost and HeroAI.spareHeroicPointValue or HeroAI.heroicPointValue
        result = cost*pointValue
    end
    if not triggerInfo.free then
        --keep the action for a monster still to act this round (not the roller, acting now).
        local rollerid = triggerInfo.casterid
        for _,entry in ipairs(HeroAI.Threats().list) do
            if not entry.acted and entry.token.charid ~= rollerid then
                result = result + HeroAI.triggeredActionReserve
                break
            end
        end
        result = result + HeroAI.BleedCost(token)
    end
    return result
end

--- The net value (value - cost) of a power-roll card, or nil when it cannot be judged.
--- @return number|nil net, number value, number cost, string|nil note
local function NetValue(token, card)
    local value, note = HeroAI.PowerRollReactionValue(token, card)
    if value == nil then
        return nil, 0, 0, note
    end
    local cost = HeroAI.ReactionCost(token, card)
    if cost == nil then
        return nil, value, 0, "cannot pay"
    end
    return value - cost, value, cost, note
end

--- Decision on a power-roll card ({activate = true} / {dismiss = true}), or nil
--- to leave it to the older rule (or to wait for the dice).
--- @param token CharacterToken
--- @param triggerInfo table ActiveTrigger
--- @return table|nil decision, boolean|nil waiting
function HeroAI.PowerRollReaction(token, triggerInfo)
    if HeroAI.ReactionCost(token, triggerInfo) == nil then
        return {dismiss = true}
    end
    local ctx = HeroAI.RollContext(triggerInfo)
    local now = dmhub.Time()
    local seen = g_firstSeen[triggerInfo.id]
    if seen == nil then
        seen = now
        g_firstSeen[triggerInfo.id] = now
    end
    if ctx ~= nil and ctx.rolling and now - seen < HeroAI.reactionWaitSeconds then
        return nil, true
    end
    local net, value, cost, note = NetValue(token, triggerInfo)
    if net == nil then
        printf("AI:: HERO REACTION actor=%s card=%s unjudged reason=%s", tostring(token.name),
            tostring(triggerInfo:GetText()), tostring(note))
        return nil
    end
    --only the best of the hero's open cards that compete for the triggered action.
    local better = nil
    if not triggerInfo.free then
        for _,card in pairs(token.properties:GetAvailableTriggers(true) or {}) do
            if card.id ~= triggerInfo.id and card.powerRollModifier and not card.free
                and not card.triggered and not card.dismissed
                and card:try_get("mergedInto", false) == false then
                local otherNet = NetValue(token, card)
                if otherNet ~= nil and otherNet > net + 0.0001 then
                    better = card:GetText()
                end
            end
        end
    end
    local take = net >= HeroAI.reactionMinimum and better == nil
    printf("AI:: HERO REACTION actor=%s card=%s value=%.3f cost=%.3f %s%s known=%s decision=%s",
        tostring(token.name), tostring(triggerInfo:GetText()), value, cost, tostring(note),
        better ~= nil and (" better=" .. tostring(better)) or "",
        tostring(ctx ~= nil and ctx.total ~= nil), take and "activate" or "dismiss")
    g_firstSeen[triggerInfo.id] = nil
    if take then
        return {activate = true}
    end
    return {dismiss = true}
end

--Other trigger cards ------------------------------------------------------------------
--Cards that are not power-roll changes: Riposte, Overwatch, Glowing Eyes, Feedback
--Loop, The Breath of Dawn Remembered, Glamor of Terror, wards and the like. The
--card's triggered ability is found on the hero, and its value read from what its
--behaviors do to the creature the card names:
--  * damage to an enemy: the threat it removes (HeroAI.DamageValue).
--  * a free strike (Riposte, Relentless), or an ally's (Overwatch): the best such
--    strike's value against that enemy.
--  * a heal, a Recovery or Temporary Stamina for a hero: HeroAI.SupportValue.
--  * anything else (a taunt, frightening the attacker, a teleport): cardDefaultValue.
--It costs what HeroAI.ReactionCost says (Heroic Resource, keeping the triggered
--action for a monster still to act, a dying hero's bleed). So a card whose effect
--is not modelled is taken for free, or once the round's monsters have acted, but
--does not use up the triggered action a Parry or Inertial Shield may need.

--value of a card effect this file does not model.
HeroAI.cardDefaultValue = 0.1
--value of a resource gain riding on a card (Ferocity, Replenish behaviors).
HeroAI.cardResourceValue = 0.04

--- The TriggeredAbility behind a card, found on the hero's active modifiers.
--- @param token CharacterToken
--- @param card table ActiveTrigger
--- @return table|nil
function HeroAI.CardAbility(token, card)
    local guid = card:try_get("abilityGuid", false)
    local name = card:try_get("abilityName", false)
    local nameMatch = nil
    for _,entry in ipairs(token.properties:GetActiveModifiers() or {}) do
        local ability = entry.mod:try_get("triggeredAbility")
        if ability ~= nil then
            if guid ~= false and ability:try_get("guid") == guid then
                return ability
            elseif nameMatch == nil and name ~= false and ability.name == name then
                nameMatch = ability
            end
        end
    end
    return nameMatch
end

--- A damage or heal formula's average for the caster: dice count at their
--- average; unknown symbols (an event's damage) make it nil.
--- @param caster CharacterToken
--- @param formula any
--- @param symbols table|nil the card's event values ("Full Damage" of the hit that raised it)
--- @return number|nil
local function AverageAmount(caster, formula, symbols)
    local text = tostring(formula or "")
    local number = tonumber(text)
    if number ~= nil then
        return number
    end
    local averaged = string.gsub(text, "(%d*)[dD](%d+)", function(count, sides)
        return tostring((tonumber(count) or 1)*((tonumber(sides) or 0) + 1)/2)
    end)
    local value = nil
    pcall(function()
        value = ExecuteGoblinScript(averaged, caster.properties:LookupSymbol(symbols or {}), 0, "Hero AI card estimate")
    end)
    value = tonumber(value)
    if value ~= nil and value > 0 then
        return value
    end
    return nil
end

--- The best free strike `actor` can make against `target` from where it stands (value), or 0.
--- @param actor CharacterToken
--- @param target CharacterToken
--- @return number
local function FreeStrikeValueAgainst(actor, target)
    local best = 0
    for _,ability in ipairs(actor.properties:GetActivatedAbilities() or {}) do
        if ability.categorization == "Basic Attack" then
            local variants = {ability}
            if ability:try_get("meleeAndRanged", false) and ability:try_get("meleeVariation") ~= nil then
                variants = {ability.meleeVariation, ability:try_get("rangedVariation") or ability}
            end
            for _,variant in ipairs(variants) do
                local ok, legal = pcall(function()
                    local range = tonumber(variant:GetRange(actor.properties)) or 1
                    return MonsterAI.TargetDistance(actor, target) <= range
                        and variant:TargetPassesFilter(actor, target, {})
                        and actor:GetLineOfSight(target, actor.properties:GetPierceWalls()) > 0
                end)
                if ok and legal then
                    best = math.max(best, HeroAI.AttackValue(actor, variant, target, HeroAI.TargetEdges(actor, target, variant)))
                end
            end
        end
    end
    return best
end

--- What one behavior of a card is worth (nil when this file does not model it).
--- @param token CharacterToken the hero answering the card
--- @param behavior table
--- @param enemy CharacterToken|nil the enemy the card names, if any
--- @param friend CharacterToken|nil the hero the card names, if any
--- @param symbols table|nil the card's event values
--- @return number|nil value, string note
local function BehaviorValue(token, behavior, enemy, friend, symbols)
    local t = behavior.typeName
    if t == "ActivatedAbilityDamageBehavior" then
        if enemy == nil then
            return nil, "damage with no enemy"
        end
        local amount = AverageAmount(token, behavior:try_get("roll", ""), symbols)
        if amount == nil then
            return nil, "damage formula unknown"
        end
        return HeroAI.DamageValue(enemy, {amount, amount, amount}, {0, 0, 1}), string.format("damage %.1f", amount)
    elseif t == "ActivatedAbilityDirectAllyFreeStrikeBehavior" then
        if enemy == nil then
            return nil, "ally strike with no enemy"
        end
        local best = 0
        for _,ally in ipairs(dmhub.allTokens) do
            if ally.charid ~= token.charid and ally.valid and ally.properties ~= nil and ally:IsFriend(token)
                and not ally.properties:IsDead() then
                best = math.max(best, FreeStrikeValueAgainst(ally, enemy))
            end
        end
        return best, "ally free strike"
    elseif t == "ActivatedAbilityInvokeAbilityBehavior" or t == "ActivatedAbilityAugmentedAbilityBehavior" then
        local invoked = nil
        pcall(function()
            local id = behavior:try_get("standardAbility")
            if type(id) == "string" and id ~= "" then
                invoked = (dmhub.GetTable("standardAbilities") or {})[id]
            end
            invoked = invoked or behavior:try_get("customAbility")
        end)
        local name = string.lower(invoked ~= nil and tostring(invoked.name) or tostring(behavior:try_get("abilityName") or ""))
        if t == "ActivatedAbilityAugmentedAbilityBehavior" or string.find(name, "free strike", 1, true) ~= nil
            or string.find(string.lower(tostring(behavior:try_get("name") or "")), "relentless", 1, true) ~= nil then
            if enemy ~= nil then
                return FreeStrikeValueAgainst(token, enemy), "free strike"
            end
            local best = HeroAI.BestFreeStrike(token)
            return best ~= nil and best.value or 0, "free strike"
        end
        if string.find(name, "recovery", 1, true) ~= nil then
            local subject = friend or token
            local heal = HeroAI.RecoveryHeal(subject)
            return HeroAI.SupportValue(subject, {heal = heal, temp = 0, recovery = true}), "recovery"
        end
        if invoked ~= nil and invoked.typeName ~= nil then
            for _,inner in ipairs(invoked:try_get("behaviors", {})) do
                if inner.typeName == "ActivatedAbilityAugmentedAbilityBehavior" then
                    if enemy ~= nil then
                        return FreeStrikeValueAgainst(token, enemy), "free strike"
                    end
                    local best = HeroAI.BestFreeStrike(token)
                    return best ~= nil and best.value or 0, "free strike"
                end
            end
        end
        return nil, "invokes " .. name
    elseif t == "ActivatedAbilityHealBehavior" then
        local subject = friend or token
        local amount = AverageAmount(token, behavior:try_get("roll", "")) or HeroAI.RecoveryHeal(subject)
        return HeroAI.SupportValue(subject, {heal = amount, temp = 0}), "heal"
    elseif t == "ActivatedAbilityGrantTemporaryStaminaBehavior" then
        local subject = friend or token
        local amount = AverageAmount(token, behavior:try_get("stamina", 5)) or 5
        return HeroAI.SupportValue(subject, {heal = 0, temp = amount}), "temporary stamina"
    elseif t == "ActivatedAbilityReplenishBehavior" then
        return HeroAI.cardResourceValue, "resource"
    end
    return nil, (string.gsub((string.gsub(tostring(t), "ActivatedAbility", "")), "Behavior", ""))
end

--- What answering a non-power-roll card is worth to the hero, and a note on how
--- it was judged. Unmodelled effects count cardDefaultValue.
--- @param token CharacterToken
--- @param card table ActiveTrigger
--- @return number value, string note
function HeroAI.CardValue(token, card)
    local ability = HeroAI.CardAbility(token, card)
    if ability == nil then
        return HeroAI.cardDefaultValue, "ability not found"
    end
    local enemy, friend = nil, nil
    local subjectid = card:GetTargetId()
    local ids = {}
    if subjectid ~= nil then
        ids[#ids+1] = subjectid
    end
    for _,id in ipairs(card.targets or {}) do
        ids[#ids+1] = id
    end
    for _,id in ipairs(ids) do
        local other = dmhub.GetCharacterById(id)
        if other ~= nil and other.valid and other.properties ~= nil then
            if other:IsFriend(token) then
                friend = friend or other
            else
                enemy = enemy or other
            end
        end
    end
    --a Replenish next to another effect is usually its cost (Spend Recovery uses
    --one up), so resource value counts only on a card that does nothing else.
    local symbols = nil
    if card:try_get("execSymbols", false) ~= false then
        pcall(function() symbols = DeserializeEventValue(card.execSymbols) end)
        if type(symbols) ~= "table" then
            symbols = nil
        end
    end
    local total, modelled, resource = 0, false, 0
    local notes = {}
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        local value, note = BehaviorValue(token, behavior, enemy, friend, symbols)
        notes[#notes+1] = note
        if value ~= nil then
            if note == "resource" then
                resource = resource + value
            else
                total = total + value
                modelled = true
            end
        end
    end
    if not modelled then
        total = resource + HeroAI.cardDefaultValue
    end
    return total, table.concat(notes, "+")
end

--- Decision on a non-power-roll card: {activate = true} or {dismiss = true}.
--- Of the hero's open cards that compete for the triggered action, only the best is taken.
--- @param token CharacterToken
--- @param triggerInfo table ActiveTrigger
--- @return table
function HeroAI.CardReaction(token, triggerInfo)
    local cost = HeroAI.ReactionCost(token, triggerInfo)
    if cost == nil then
        return {dismiss = true}
    end
    local value, note = HeroAI.CardValue(token, triggerInfo)
    local net = value - cost
    local better = nil
    if not triggerInfo.free then
        for _,card in pairs(token.properties:GetAvailableTriggers(true) or {}) do
            if card.id ~= triggerInfo.id and not card.powerRollModifier and not card.free
                and not card.triggered and not card.dismissed and not card.hostile
                and card:try_get("mergedInto", false) == false then
                local otherCost = HeroAI.ReactionCost(token, card)
                if otherCost ~= nil and HeroAI.CardValue(token, card) - otherCost > net + 0.0001 then
                    better = card:GetText()
                end
            end
        end
    end
    --a free card that costs nothing is taken whenever it helps at all (not a wasted Recovery).
    local take = (triggerInfo.free and cost <= 0 and value > 0.0001) or (net >= HeroAI.reactionMinimum and better == nil)
    printf("AI:: HERO CARD actor=%s card=%s value=%.3f cost=%.3f free=%s via=%s%s decision=%s",
        tostring(token.name), tostring(triggerInfo:GetText()), value, cost, tostring(triggerInfo.free), note,
        better ~= nil and (" better=" .. tostring(better)) or "", take and "activate" or "dismiss")
    if take then
        return {activate = true}
    end
    return {dismiss = true}
end

--Troubadour routines -----------------------------------------------------------------
--The Routines card (start of each round) opens a picker; an AI Troubadour answers it here
--instead. Revitalizing Limerick is worth the Recoveries its end-of-turn heal would give
--the most hurt allies in its aura (Presence of them, wasted Recoveries count nothing);
--Choreography is worth a flat choreographyValue for the speed; Ballad of the Beast the
--surges it gives; Thunder Mother its end-of-round damage. Routines whose effects need
--choices the AI does not make (Blocking) are never picked.

--value of Choreography's +2 speed for the party.
HeroAI.choreographyValue = 0.12

---@type table<string, fun(token: CharacterToken, routine: RoutineDisplay): number>
local g_routineValue = {
    ["Choreography"] = function(token, routine)
        return HeroAI.choreographyValue
    end,
    ["Revitalizing Limerick"] = function(token, routine)
        local range = tonumber(string.match(tostring(routine.distance), "%d+")) or 5
        local count = 1
        pcall(function() count = math.max(1, token.properties:GetAttribute("prs"):Modifier()) end)
        local gains = {}
        for _,ally in ipairs(dmhub.allTokens) do
            if ally.valid and ally.properties ~= nil and (ally.charid == token.charid or ally:IsFriend(token))
                and HeroAI.IsHeroToken(ally) and not ally.properties:IsDead()
                and (ally.charid == token.charid or MonsterAI.TargetDistance(token, ally) <= range) then
                local heal = HeroAI.RecoveryHeal(ally)
                if heal > 0 then
                    gains[#gains+1] = HeroAI.SupportValue(ally, {heal = heal, temp = 0, recovery = true})
                end
            end
        end
        table.sort(gains, function(a, b) return a > b end)
        local value = 0
        for i=1,math.min(count, #gains) do
            value = value + gains[i]
        end
        return value
    end,
    --a surge for each ally who starts its turn in the aura: what one surge adds to its
    --next attack (HeroAI.TurnValue with the extra damage), summed.
    ["Ballad of the Beast"] = function(token, routine)
        local range = tonumber(string.match(tostring(routine.distance), "%d+")) or 5
        local value = 0
        for _,ally in ipairs(dmhub.allTokens) do
            if ally.valid and ally.properties ~= nil and (ally.charid == token.charid or ally:IsFriend(token))
                and HeroAI.IsHeroToken(ally) and not ally.properties:IsDead()
                and (ally.charid == token.charid or MonsterAI.TargetDistance(token, ally) <= range) then
                local surgeDamage = HeroAI.SurgeDamage ~= nil and HeroAI.SurgeDamage(ally.properties) or 2
                value = value + math.max(0, HeroAI.TurnValue(ally, false, {surgeDamage = surgeDamage}) - HeroAI.TurnValue(ally))
            end
        end
        return value
    end,
    --a power roll at the end of each round on one creature within 10: the expected
    --damage on the monster it is worth most on.
    ["Thunder Mother"] = function(token, routine)
        local range = tonumber(string.match(tostring(routine.distance), "%d+")) or 10
        local level, presence = 1, 0
        pcall(function() level = token.properties:CharacterLevel() end)
        pcall(function() presence = token.properties:GetAttribute("prs"):Modifier() end)
        local odds = HeroAI.TierOdds(presence, 0)
        local best = 0
        for _,entry in ipairs(HeroAI.Threats().list) do
            if MonsterAI.TargetDistance(token, entry.token) <= range then
                best = math.max(best, (HeroAI.DamageValue(entry.token, {level, 5 + level, 10 + level}, odds)))
            end
        end
        return best
    end,
}

ActivatedAbilityRoutineControlBehavior.aiChooser = function(casterToken, routines, numRoutines)
    --Assigned, not running: the first round's card comes before the AI loop starts.
    if casterToken == nil or not MonsterAI.IsAIHeroAssigned(casterToken) then
        return nil
    end
    local scored = {}
    for _,routine in ipairs(routines) do
        --some routine names carry quote marks ("Thunder Mother").
        local valueFn = g_routineValue[(string.gsub(tostring(routine.name), '"', ""))]
        local value = 0
        if valueFn ~= nil then
            pcall(function() value = valueFn(casterToken, routine) end)
        end
        scored[#scored+1] = {guid = routine.guid, name = routine.name, value = value}
    end
    table.sort(scored, function(a, b) return a.value > b.value end)
    local guids, notes = {}, {}
    for _,entry in ipairs(scored) do
        if #guids < (tonumber(numRoutines) or 1) and entry.value > 0 then
            guids[#guids+1] = entry.guid
            notes[#notes+1] = entry.name
        end
    end
    local all = {}
    for _,entry in ipairs(scored) do
        all[#all+1] = string.format("%s %.2f", entry.name, entry.value)
    end
    printf("AI:: HERO ROUTINE actor=%s picked=%s options=%s", tostring(casterToken.name),
        #notes > 0 and table.concat(notes, ", ") or "none", table.concat(all, ", "))
    return guids
end
