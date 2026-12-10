local mod = dmhub.GetModLoading()

--Monster AI for the Elemental band: its Malice features and the elementals'
--1-Malice triggers (Flame Jet, Thunderclap, Sea-Salted Wounds, Break Armor),
--which the generic trigger fallback would always turn down for their cost.

local elementalGroup = {"Elemental"}

local abilityPause = 1.0

local splitSizeEffectId = "a744ab04-9e4a-405e-b218-d333a7fd9171"
local convocationOfChaosEffectId = "f0fa6b05-98be-4942-a89a-48c95c665e8c"
local breakArmorEffectId = "6ab5d7a5-28ee-48a3-a078-9566b5049bad"

--Break Armor makes the force weaker to damage with every use, so it stops after this many.
local BREAK_ARMOR_MAX_USES = 2

local function LiveCreature(token)
    return token ~= nil and token.valid and not token.isObject and token.properties ~= nil
        and not token.properties:IsDead()
end

local function EnemyTokens(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and not other:IsFriend(token) then
            result[#result+1] = other
        end
    end
    return result
end

local function Malice()
    return tonumber(CharacterResource.GetMalice()) or 0
end

--The active instances of an ongoing effect on a creature (0 when none).
local function EffectStacks(token, effectid)
    if not LiveCreature(token) then
        return 0
    end
    local effects = nil
    pcall(function()
        effects = token.properties:ActiveOngoingEffects(true)
    end)
    local stacks = 0
    for _,effect in ipairs(effects or {}) do
        if effect.ongoingEffectid == effectid then
            local count = 1
            pcall(function()
                count = math.max(1, tonumber(effect:try_get("stacks")) or 1)
            end)
            stacks = stacks + count
        end
    end
    return stacks
end

local function CurrentStamina(token)
    local current, maximum = 0, 1
    pcall(function()
        current = tonumber(token.properties:CurrentHitpoints()) or 0
        maximum = math.max(1, tonumber(token.properties:MaxHitpoints()) or 1)
    end)
    return current, maximum
end

local function TriggerMaliceCost(triggerInfo)
    local cost = tonumber(triggerInfo:try_get("heroicResourceCost")) or 1
    if cost <= 0 then
        cost = 1
    end
    return cost
end

local function EnemiesWithin(token, range)
    local count = 0
    for _,enemy in ipairs(EnemyTokens(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= range then
            count = count + 1
        end
    end
    return count
end

--Live elementals on the elemental's side (the Malice features' own filter).
local function Elementals(token, ability)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and (other.charid == token.charid or other:IsFriend(token))
            and ability:TargetPassesFilter(token, other, {}) then
            result[#result+1] = other
        end
    end
    return result
end

--------------------------------------------------------------------------------
-- Elemental Swap: two elementals trade places.
--------------------------------------------------------------------------------

--How well a square suits an elemental: a melee one wants enemies next to it,
--a ranged one wants enemies in range but none adjacent.
local function SquareFit(ai, elemental, loc, enemies)
    local adjacent, nearest = 0, nil
    for _,enemy in ipairs(enemies) do
        local distance = ai:TargetDistanceFromLoc(elemental, enemy, loc)
        if distance ~= nil then
            if nearest == nil or distance < nearest then
                nearest = distance
            end
            if distance <= 1 then
                adjacent = adjacent + 1
            end
        end
    end
    if nearest == nil then
        return 0
    end
    if MonsterAI.SignatureReach(elemental) == "ranged" then
        return cond(nearest <= 10, 1, 0) - adjacent
    end
    if adjacent > 0 then
        return 1 + adjacent*0.2
    end
    return -nearest*0.1
end

--The swap that helps most: each elemental's fit at the other's square minus
--its fit now, plus a little for getting a winded elemental out of melee.
local function FindSwapPlan(ai, token, ability)
    local enemies = EnemyTokens(token)
    if #enemies == 0 then
        return nil
    end
    local elementals = Elementals(token, ability)
    local best = nil
    for i,first in ipairs(elementals) do
        for j,second in ipairs(elementals) do
            if j > i then
                local gain = SquareFit(ai, first, second.loc, enemies) - SquareFit(ai, first, first.loc, enemies)
                    + SquareFit(ai, second, first.loc, enemies) - SquareFit(ai, second, second.loc, enemies)
                for _,mover in ipairs({first, second}) do
                    local current, maximum = CurrentStamina(mover)
                    if current <= maximum/2 and SquareFit(ai, mover, mover.loc, enemies) < 1
                        and EnemiesWithin(mover, 1) > 0 then
                        gain = gain + 0.5
                    end
                end
                if best == nil or gain > best.gain then
                    best = {gain = gain, first = first, second = second}
                end
            end
        end
    end
    return best
end

--Planned swap: the first elemental's charid -> the partner's charid.
local g_swapPartner = {}

MonsterAI:RegisterMaliceAbility{
    id = "Elemental Malice: Elemental Swap",
    monsterGroups = elementalGroup,
    abilities = {"Elemental Swap"},
    description = "Spend 3 Malice to swap two elementals when it puts a melee one among the enemies and a ranged one out of melee.",
    score = function(self, ai, token, ability, context)
        local plan = FindSwapPlan(ai, token, ability)
        if plan == nil or plan.gain < 1 then
            return nil, "no swap improves both elementals' positions enough"
        end
        return {score = math.min(0.85, 0.6 + plan.gain*0.08), first = plan.first, second = plan.second}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local first, second = scoringInfo.first, scoringInfo.second
        if not LiveCreature(first) or not LiveCreature(second) then
            return
        end
        g_swapPartner[first.charid] = second.charid
        local ok, err = pcall(function()
            ai:ExecuteAbility(token, ability, {{token = first}}, {sleep = abilityPause})
        end)
        g_swapPartner[first.charid] = nil
        if not ok then
            error(err)
        end
    end,
}

--The second pick of Elemental Swap, cast by the first elemental. Unqualified:
--only the elementals have an ability with this name.
MonsterAI:RegisterPrompt{
    prompts = {"Elemental Swap"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not LiveCreature(casterToken) then
            return nil
        end
        local partnerid = g_swapPartner[casterToken.charid]
        if partnerid == nil and invokerToken ~= nil then
            partnerid = g_swapPartner[invokerToken.charid]
        end
        local partner = nil
        if partnerid ~= nil then
            partner = dmhub.GetTokenById(partnerid)
        end
        if partner ~= nil and LiveCreature(partner) and partner.charid ~= casterToken.charid then
            return {targets = {{token = partner}}}
        end
        --No plan (a Director's cast): the partner that gains most with this elemental.
        local enemies = EnemyTokens(casterToken)
        local best = nil
        for _,other in ipairs(Elementals(casterToken, abilityClone)) do
            if other.charid ~= casterToken.charid then
                local gain = SquareFit(ai, casterToken, other.loc, enemies) - SquareFit(ai, casterToken, casterToken.loc, enemies)
                    + SquareFit(ai, other, casterToken.loc, enemies) - SquareFit(ai, other, other.loc, enemies)
                if best == nil or gain > best.gain then
                    best = {gain = gain, token = other}
                end
            end
        end
        if best == nil then
            return nil
        end
        return {targets = {{token = best.token}}}
    end,
}

--------------------------------------------------------------------------------
-- Split and Convocation of Chaos.
--------------------------------------------------------------------------------

--Two elementals with half the Stamina each double the band's actions, so it
--splits while it is healthy and has not split already.
MonsterAI:RegisterMaliceAbility{
    id = "Elemental Malice: Split",
    monsterGroups = elementalGroup,
    abilities = {"Split"},
    description = "Spend 5 Malice to split the acting elemental in two while it has the Stamina for two useful halves.",
    score = function(self, ai, token, ability, context)
        if #EnemyTokens(token) == 0 then
            return nil, "no enemies"
        end
        if EffectStacks(token, splitSizeEffectId) > 0 then
            return nil, "this elemental is already a split half"
        end
        local current, maximum = CurrentStamina(token)
        if current < 30 then
            return nil, "too little Stamina to split"
        end
        if current >= 40 and current >= maximum/2 then
            return {score = 0.8}
        end
        return {score = 0.68}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}

--The elemental best placed to use +5 speed and +5 damage: one without the
--effect, with the most Stamina, a little ahead when it is next to an enemy.
local function ConvocationTarget(token, ability)
    local range = ability:GetRange(token.properties)
    local best = nil
    for _,other in ipairs(Elementals(token, ability)) do
        if MonsterAI.TargetDistance(token, other) <= range
            and EffectStacks(other, convocationOfChaosEffectId) == 0 then
            local current = CurrentStamina(other)
            local value = current + cond(EnemiesWithin(other, 1) > 0, 20, 0)
            if best == nil or value > best.value then
                best = {value = value, token = other}
            end
        end
    end
    return best ~= nil and best.token or nil
end

MonsterAI:RegisterMaliceAbility{
    id = "Elemental Malice: Convocation of Chaos",
    monsterGroups = elementalGroup,
    abilities = {"Convocation of Chaos"},
    description = "Spend 7 Malice and the maneuver to give the healthiest elemental within 8 +5 speed and +5 strike damage for the encounter.",
    score = function(self, ai, token, ability, context)
        if #EnemyTokens(token) == 0 then
            return nil, "no enemies"
        end
        if ConvocationTarget(token, ability) == nil then
            return nil, "every elemental in range already has it"
        end
        return {score = 0.74}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local target = ConvocationTarget(token, ability)
        if target ~= nil then
            ai:ExecuteAbility(token, ability, {{token = target}}, {sleep = abilityPause})
        end
    end,
}

--------------------------------------------------------------------------------
-- 1-Malice triggers.
--------------------------------------------------------------------------------

--Flame Jet: ignore the damage's effects and fly away. Worth it to the crux
--(artillery) when an enemy is close or it is winded. The flight's square goes
--to the monster prompt fallback, which picks one in range of the enemies and
--next to none.
MonsterAI:RegisterTrigger{
    id = "Crux of Fire: Flame Jet",
    monsters = {"Crux of Fire"},
    abilities = {"Flame Jet"},
    triggers = {"Flame Jet"},
    description = "Pay 1 Malice to fly clear when an enemy is within 2 or the crux is winded.",
    handler = function(ai, token, triggerInfo)
        if Malice() < TriggerMaliceCost(triggerInfo) then
            return {dismiss = true}
        end
        local current, maximum = CurrentStamina(token)
        if EnemiesWithin(token, 2) == 0 and current > maximum/2 then
            return {dismiss = true}
        end
        return {activate = true}
    end,
}

--Thunderclap: 5 lightning damage back to the attacker for 1 Malice.
MonsterAI:RegisterTrigger{
    id = "Essence of Storms: Thunderclap",
    monsters = {"Essence of Storms"},
    abilities = {"Thunderclap"},
    triggers = {"Thunderclap"},
    description = "Pay 1 Malice to deal 5 lightning damage to the creature that hurt the essence.",
    handler = function(ai, token, triggerInfo)
        if Malice() < TriggerMaliceCost(triggerInfo) then
            return {dismiss = true}
        end
        return {activate = true}
    end,
}

--Sea-Salted Wounds: a free strike against a hurt enemy for 1 Malice.
MonsterAI:RegisterTrigger{
    id = "Essence of Tides: Sea-Salted Wounds",
    monsters = {"Essence of Tides"},
    abilities = {"Sea-Salted Wounds"},
    triggers = {"Sea-Salted Wounds"},
    description = "Pay 1 Malice for a free strike against an enemy an ally just hurt.",
    handler = function(ai, token, triggerInfo)
        if Malice() < TriggerMaliceCost(triggerInfo) then
            return {dismiss = true}
        end
        return {activate = true}
    end,
}

--Break Armor halves the damage but leaves the force weaker to damage each time.
MonsterAI:RegisterTrigger{
    id = "Force of Earth: Break Armor",
    monsters = {"Force of Earth"},
    abilities = {"Break Armor"},
    triggers = {"Break Armor"},
    description = "Pay 1 Malice to halve damage, at most twice an encounter because each use adds damage weakness 3.",
    handler = function(ai, token, triggerInfo)
        if Malice() < TriggerMaliceCost(triggerInfo) then
            return {dismiss = true}
        end
        if EffectStacks(token, breakArmorEffectId) >= BREAK_ARMOR_MAX_USES then
            return {dismiss = true}
        end
        return {activate = true}
    end,
}
