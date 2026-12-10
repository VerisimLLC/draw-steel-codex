local mod = dmhub.GetModLoading()

--Monster AI for the Fossil Cryptic (level 2 solo): its Malice features, its
--villain actions and the Dissipate trigger. Stone Pillars is left to the
--Director (see the note at its place below).

local fossilMonsters = {"Fossil Cryptic"}
local fossilGroup = {"Fossil Cryptic"}

local abilityPause = 1.0

local CHOKING_DUST_COST = 10
local chokingDustEffectId = "88db1ff1-5482-4bda-92f2-02acd2b26939"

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

local function HasOngoingEffect(token, effectid)
    if not LiveCreature(token) then
        return false
    end
    local effects = nil
    pcall(function()
        effects = token.properties:ActiveOngoingEffects(true)
    end)
    for _,effect in ipairs(effects or {}) do
        if effect.ongoingEffectid == effectid then
            return true
        end
    end
    return false
end

local function HasCondition(token, conditionName)
    local result = false
    if LiveCreature(token) then
        pcall(function()
            result = token.properties:HasNamedCondition(conditionName)
        end)
    end
    return result
end

--Standing on the ground: not flying, burrowing or climbing.
local function OnGround(token)
    local moveType = nil
    if LiveCreature(token) then
        pcall(function()
            moveType = token.properties:CurrentMoveType()
        end)
    end
    return moveType == nil
        or (moveType ~= "fly" and moveType ~= "burrow" and moveType ~= "climb")
end

local function EnemiesWithin(token, range, groundOnly)
    local result = {}
    for _,enemy in ipairs(EnemyTokens(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= range and (not groundOnly or OnGround(enemy)) then
            result[#result+1] = enemy
        end
    end
    return result
end

--------------------------------------------------------------------------------
-- Saving up for Choking Dust.
--------------------------------------------------------------------------------

--Choking Dust lasts the encounter: initiative queue guid -> true once cast.
local g_chokingDustUsed = {}

local function ChokingDustUsed(queue)
    queue = queue or dmhub.initiativeQueue
    if queue ~= nil and g_chokingDustUsed[queue.guid] then
        return true
    end
    for _,other in ipairs(dmhub.allTokens) do
        if HasOngoingEffect(other, chokingDustEffectId) then
            return true
        end
    end
    return false
end

--True when spending `cost` now would keep the cryptic from Choking Dust next
--round: it is unused, there are two or more enemies to choke, and Malice would
--otherwise reach 10 by the next round (it grows by about the number of heroes
--plus the round number each round).
local function SavingForChokingDust(token, cost, queue)
    if ChokingDustUsed(queue) then
        return false
    end
    local enemies = #EnemyTokens(token)
    if enemies < 2 then
        return false
    end
    local malice = Malice()
    if malice - cost >= CHOKING_DUST_COST or malice >= CHOKING_DUST_COST then
        --it can cast Choking Dust now, which scores higher than anything else.
        return malice - cost < CHOKING_DUST_COST
    end
    queue = queue or dmhub.initiativeQueue
    local round = queue ~= nil and tonumber(queue.round) or 1
    return malice + enemies + round + 1 >= CHOKING_DUST_COST
end

--------------------------------------------------------------------------------
-- Malice.
--------------------------------------------------------------------------------

MonsterAI:RegisterMaliceAbility{
    id = "Fossil Cryptic Malice: Floor Mosaic",
    monsterGroups = fossilGroup,
    abilities = {"Floor Mosaic"},
    description = "Spend 3 Malice to slide a grounded enemy within 5 into something that hurts, prone ones first.",
    score = function(self, ai, token, ability, context)
        if SavingForChokingDust(token, 3, context.initiativeQueue) then
            return nil, "saving Malice for Choking Dust"
        end
        local range = ability:GetRange(token.properties)
        local best = nil
        for _,enemy in ipairs(EnemyTokens(token)) do
            if MonsterAI.TargetDistance(token, enemy) <= range
                and ability:TargetPassesFilter(token, enemy, {}) then
                --prone targets ignore stability for this slide.
                local prone = HasCondition(enemy, "Prone")
                local damage = MonsterAI.BestForcedMoveDamage(token, enemy, "slide", 5)
                local value = damage + cond(prone, 1, 0)
                if best == nil or value > best.value then
                    best = {value = value, target = enemy, damage = damage}
                end
            end
        end
        if best == nil then
            return nil, "no grounded enemy within 5"
        end
        if best.damage <= 0 then
            return nil, "no slide deals damage"
        end
        return {score = math.min(0.9, 0.6 + best.value*0.04), target = best.target}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        if not LiveCreature(scoringInfo.target) then
            return
        end
        ai:ExecuteAbility(token, ability, {{token = scoringInfo.target}}, {sleep = abilityPause})
    end,
}

MonsterAI:RegisterMaliceAbility{
    id = "Fossil Cryptic Malice: Choking Dust",
    monsterGroups = fossilGroup,
    abilities = {"Choking Dust"},
    description = "Spend 10 Malice once per encounter to choke every enemy on the map when two or more are left.",
    score = function(self, ai, token, ability, context)
        if ChokingDustUsed(context.initiativeQueue) then
            return nil, "Choking Dust is already up"
        end
        local enemies = #EnemyTokens(token)
        if enemies < 2 then
            return nil, "fewer than two enemies"
        end
        return {score = math.min(0.97, 0.85 + enemies*0.02)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        --The data has no target filter, so the dust is aimed at enemies by hand:
        --the cryptic and its allies are not in the dust.
        local area = dmhub.CalculateShape{shape = "map", token = token}
        local targets = {}
        for _,enemy in ipairs(EnemyTokens(token)) do
            targets[#targets+1] = {token = enemy}
        end
        if #targets == 0 then
            return
        end
        local queue = context.initiativeQueue
        if queue ~= nil then
            g_chokingDustUsed[queue.guid] = true
        end
        ai:ExecuteAbility(token, ability, targets, {
            sleep = abilityPause,
            symbols = {targetArea = area},
            targetArea = area,
        })
    end,
}

--The cryptic's own Solo Action: the same as the generic one, except that it
--holds back while Choking Dust is within a round's reach.
MonsterAI:RegisterMaliceAbility{
    id = "Fossil Cryptic Malice: Solo Action",
    monsterGroups = fossilGroup,
    abilities = {"Solo Action"},
    description = "Spend 5 Malice for an extra main action, unless that would put off Choking Dust.",
    score = function(self, ai, token, ability, context)
        if #EnemyTokens(token) == 0 then
            return nil, "no enemies"
        end
        if SavingForChokingDust(token, 5, context.initiativeQueue) then
            return nil, "saving Malice for Choking Dust"
        end
        return {score = 0.78}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability)
    end,
}

--Stone Pillars has no registration: its data is implementation 2 and places
--each pillar through a mode chain (direction, then height) the AI has no plan for.

--------------------------------------------------------------------------------
-- Dissipate: halve the damage and shift 3, for 1 Malice.
--------------------------------------------------------------------------------

MonsterAI:RegisterTrigger{
    id = "Fossil Cryptic: Dissipate",
    monsters = fossilMonsters,
    abilities = {"Dissipate"},
    triggers = {"Dissipate"},
    description = "Pay 1 Malice to halve damage, unless the Malice is being saved for Choking Dust.",
    handler = function(ai, token, triggerInfo)
        local cost = tonumber(triggerInfo:try_get("heroicResourceCost")) or 1
        if cost <= 0 then
            cost = 1
        end
        if Malice() < cost then
            return {dismiss = true}
        end
        if SavingForChokingDust(token, cost) then
            return {dismiss = true}
        end
        return {activate = true}
    end,
}

--------------------------------------------------------------------------------
-- Villain actions.
--------------------------------------------------------------------------------

MonsterAI:RegisterVillainAction{
    id = "Fossil Cryptic: First Warning Quake",
    monsters = fossilMonsters,
    abilities = {"First Warning Quake"},
    description = "Knock grounded enemies within 10 prone, more urgently the more it catches.",
    score = function(self, ai, token, ability, context)
        local enemies = #EnemiesWithin(token, ability:GetRange(token.properties), true)
        if enemies == 0 then
            return nil, "no grounded enemy within range"
        end
        return {score = math.min(1, 0.45 + enemies*0.12), enemies = enemies}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

MonsterAI:RegisterVillainAction{
    id = "Fossil Cryptic: Final Warning Fissure",
    monsters = fossilMonsters,
    abilities = {"Final Warning Fissure"},
    description = "Drop the ground under enemies within 5 when it catches one or more.",
    score = function(self, ai, token, ability, context)
        local enemies = #EnemiesWithin(token, ability:GetRange(token.properties), true)
        if enemies == 0 then
            return nil, "no grounded enemy within range"
        end
        return {score = math.min(1, 0.45 + enemies*0.14), enemies = enemies}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--The second roll's targets ("No Escape" invoked) go to the monster prompt
--fallback: enemies in range that pass its filter.
MonsterAI:RegisterVillainAction{
    id = "Fossil Cryptic: No Escape",
    monsters = fossilMonsters,
    abilities = {"No Escape"},
    description = "Crush the two enemies within 10 that the pillars catch, grounded ones first.",
    score = function(self, ai, token, ability, context)
        local range = ability:GetRange(token.properties)
        local count = 0
        for _,enemy in ipairs(EnemyTokens(token)) do
            if MonsterAI.TargetDistance(token, enemy) <= range
                and ability:TargetPassesFilter(token, enemy, {}) then
                count = count + 1
            end
        end
        if count == 0 then
            return nil, "no enemy within range"
        end
        return {score = math.min(1, 0.55 + math.min(2, count)*0.15)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local range = ability:GetRange(token.properties)
        local picks = {}
        for _,enemy in ipairs(EnemyTokens(token)) do
            if MonsterAI.TargetDistance(token, enemy) <= range
                and ability:TargetPassesFilter(token, enemy, {}) then
                picks[#picks+1] = {
                    token = enemy,
                    value = cond(OnGround(enemy), 1, 0) + MonsterAI.TargetStaminaBias(enemy),
                }
            end
        end
        table.sort(picks, function(a, b) return a.value > b.value end)
        local targets = {}
        local count = math.max(1, tonumber(ability:GetNumTargets(token)) or 2)
        for i=1,math.min(count, #picks) do
            targets[#targets+1] = {token = picks[i].token}
        end
        if #targets == 0 then
            return
        end
        ai:ExecuteAbility(token, ability, targets, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Prompts.
--------------------------------------------------------------------------------

--Floor Mosaic's "slide 5" asks through the standard forced slide; the generic
--Slide! chooser picks the landing that hurts most.
MonsterAI:RegisterPrompt{
    id = "Fossil Cryptic: Forced Movement: Slide",
    prompts = {"Fossil Cryptic:Forced Movement: Slide"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local generic = MonsterAI.prompts["Slide!"]
        if generic ~= nil then
            return generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
        end
    end,
}
