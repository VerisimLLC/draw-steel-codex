local mod = dmhub.GetModLoading()

--Monster AI for the Rival band (echelon 1 stat blocks): its Malice, the
--Rivalry choice and the Shadow's Poison the Blade. The rivals' other prompts
--(Thunder of Heavens' heal, the Tactician's free strikes and heal, the
--teleports and shifts) and their free triggers go to the generic monster
--fallbacks.

local rivalGroup = {"Rival"}
local rivalMonsters = {
    "Rival Conduit", "Rival Elementalist", "Rival Fury", "Rival Null",
    "Rival Shadow", "Rival Tactician", "Rival Talent",
}

local abilityPause = 1.0

local rivalryEffectId = "e349e64f-4422-4fa9-995b-130c492a473a"
local nextStrikeEdgeEffectId = "fab3c9a5-f7c1-488c-98a7-79dc269a5e3b"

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

local function HasCreatureKeyword(token, keyword)
    local keywords = nil
    if LiveCreature(token) then
        pcall(function()
            keywords = token.properties:Keywords()
        end)
    end
    if type(keywords) ~= "table" then
        return false
    end
    keyword = string.lower(keyword)
    for name,value in pairs(keywords) do
        if value and string.lower(tostring(name)) == keyword then
            return true
        end
    end
    return false
end

--Live rivals on the given creature's side, itself included.
local function Rivals(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and (other.charid == token.charid or other:IsFriend(token))
            and HasCreatureKeyword(other, "Rival") then
            result[#result+1] = other
        end
    end
    return result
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

local function CurrentStamina(token)
    local current, maximum = 0, 1
    pcall(function()
        current = tonumber(token.properties:CurrentHitpoints()) or 0
        maximum = math.max(1, tonumber(token.properties:MaxHitpoints()) or 1)
    end)
    return current, maximum
end

local function TokensInArea(casterToken, ability, area)
    local result = {}
    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
        if LiveCreature(target) and ability:TargetPassesFilter(casterToken, target, {targetArea = area}) then
            result[#result+1] = {token = target}
        end
    end
    return result
end

local function ExecuteMapAbility(ai, token, ability)
    local area = dmhub.CalculateShape{shape = "map", token = token}
    local targets = TokensInArea(token, ability, area)
    if #targets == 0 then
        return
    end
    ai:ExecuteAbility(token, ability, targets, {
        sleep = abilityPause,
        symbols = {targetArea = area},
        targetArea = area,
    })
end

local function CountByAllegiance(token, targets)
    local enemies, allies = 0, 0
    for _,info in ipairs(targets) do
        local target = info.token
        if LiveCreature(target) and target.charid ~= token.charid then
            if target:IsFriend(token) then
                allies = allies + 1
            else
                enemies = enemies + 1
            end
        end
    end
    return enemies, allies
end

--------------------------------------------------------------------------------
-- Malice: the round buffs.
--------------------------------------------------------------------------------

MonsterAI:RegisterMaliceAbility{
    id = "Rival Malice: Work as One",
    monsterGroups = rivalGroup,
    abilities = {"Work as One"},
    description = "Spend 3 Malice so rivals can impose banes for each other when two or more stand together near enemies.",
    score = function(self, ai, token, ability, context)
        local rivals = Rivals(token)
        local paired = 0
        for _,rival in ipairs(rivals) do
            local partner = false
            for _,other in ipairs(rivals) do
                if other.charid ~= rival.charid and MonsterAI.TargetDistance(rival, other) <= 1 then
                    partner = true
                    break
                end
            end
            if partner and EnemiesWithin(rival, 2) > 0 then
                paired = paired + 1
            end
        end
        if paired < 2 then
            return nil, "fewer than two rivals stand together near enemies"
        end
        return {score = math.min(0.8, 0.58 + paired*0.05)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteMapAbility(ai, token, ability)
    end,
}

--Rivals within 5 of an enemy marked by a Rivalry: they can reach the rival's
--mark this round and roll the extra d3.
MonsterAI:RegisterMaliceAbility{
    id = "Rival Malice: We Just Do It Better",
    monsterGroups = rivalGroup,
    abilities = {"We Just Do It Better"},
    description = "Spend 3 Malice for +d3 on rolls against Rivalry targets when two or more rivals are close to one.",
    score = function(self, ai, token, ability, context)
        local marked = {}
        for _,enemy in ipairs(EnemyTokens(token)) do
            if HasOngoingEffect(enemy, rivalryEffectId) then
                marked[#marked+1] = enemy
            end
        end
        if #marked == 0 then
            return nil, "no enemy is anyone's Rivalry target"
        end
        local close = 0
        for _,rival in ipairs(Rivals(token)) do
            for _,enemy in ipairs(marked) do
                if MonsterAI.TargetDistance(rival, enemy) <= 5 then
                    close = close + 1
                    break
                end
            end
        end
        if close < 2 then
            return nil, "fewer than two rivals near a Rivalry target"
        end
        return {score = math.min(0.8, 0.6 + close*0.05)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteMapAbility(ai, token, ability)
    end,
}

MonsterAI:RegisterMaliceAbility{
    id = "Rival Malice: Calling the Shots",
    monsterGroups = rivalGroup,
    abilities = {"Calling the Shots"},
    description = "Spend 7 Malice to heal every rival 10 and set up free strikes when two or more rivals are hurt.",
    score = function(self, ai, token, ability, context)
        local rivals = Rivals(token)
        if #rivals < 2 then
            return nil, "fewer than two rivals"
        end
        local healing, hurt = 0, 0
        for _,rival in ipairs(rivals) do
            local current, maximum = CurrentStamina(rival)
            local missing = math.min(10, maximum - current)
            if missing > 0 then
                healing = healing + missing
            end
            if missing >= 5 then
                hurt = hurt + 1
            end
        end
        if hurt < 2 then
            return nil, "fewer than two rivals need the healing"
        end
        return {score = math.min(0.9, 0.55 + healing*0.008 + hurt*0.03)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteMapAbility(ai, token, ability)
    end,
}

--Coordinated Takedown has no registration: each rival moves and picks a main
--action or maneuver inside the cast, a turn within a turn the AI cannot play.

--------------------------------------------------------------------------------
-- Malice: Check Out Our Loot.
--------------------------------------------------------------------------------

--Sonic and dazed costs a hero the most, so the rival always throws that one.
local LOOT_MODE = 1

local function BuildCubeArea(token, ability, anchor, radius)
    return dmhub.CalculateShape{
        shape = "cube",
        targetPoint = token:PosAtLoc(anchor),
        token = token,
        range = ability:GetRange(token.properties),
        radius = radius or ability:GetRadius(token.properties),
        checklos = false,
        altitude = anchor.altitude * dmhub.unitsPerSquare,
    }
end

local function FindLootCubePlan(token, ability)
    local range = ability:GetRange(token.properties)
    local radius = math.max(1, tonumber(ability:GetRadius(token.properties)) or 1)
    local best = nil
    local checked = {}
    for _,enemy in ipairs(EnemyTokens(token)) do
        for dx = 1 - radius, 0 do
            for dy = 1 - radius, 0 do
                local anchor = enemy.loc:dir(dx, dy)
                local key = string.format("%d,%d", anchor.x, anchor.y)
                if not checked[key] and token:Distance(anchor) <= range then
                    checked[key] = true
                    local area = BuildCubeArea(token, ability, anchor, radius)
                    local enemies, allies = 0, 0
                    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
                        if LiveCreature(target) then
                            if target:IsFriend(token) then
                                allies = allies + 1
                            else
                                enemies = enemies + 1
                            end
                        end
                    end
                    local value = enemies - allies*2
                    if enemies > 0 and (best == nil or value > best.value) then
                        best = {anchor = anchor, enemies = enemies, allies = allies, value = value}
                    end
                end
            end
        end
    end
    return best
end

local function ExecuteLoot(ai, token, ability, area)
    local cast = ability:SwitchModes(LOOT_MODE)
    ai:ExecuteAbility(token, cast, TokensInArea(token, cast, area), {
        sleep = abilityPause,
        symbols = {mode = LOOT_MODE, targetArea = area},
        targetArea = area,
    })
end

MonsterAI:RegisterMaliceAbility{
    id = "Rival Malice: Check Out Our Loot 3 Cube",
    monsterGroups = rivalGroup,
    abilities = {"Check Out Our Loot 3 Cube"},
    description = "Spend 5 Malice to hurl a sonic consumable into a 3 cube within 10 that catches two or more enemies.",
    score = function(self, ai, token, ability, context)
        local plan = FindLootCubePlan(token, ability)
        if plan == nil or plan.enemies < 2 then
            return nil, "no cube catches two enemies"
        end
        return {
            score = math.min(0.92, 0.6 + plan.enemies*0.08 - plan.allies*0.12),
            anchor = plan.anchor,
            enemies = plan.enemies,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteLoot(ai, token, ability, BuildCubeArea(token, ability, scoringInfo.anchor))
    end,
}

local function BuildLineArea(token, ability, targetLoc)
    return dmhub.CalculateShape{
        shape = "line",
        targetPoint = token:PosAtLoc(targetLoc),
        token = token,
        range = ability:GetRange(token.properties),
        radius = ability:GetRadius(token.properties),
        locOverride = token.loc,
        checklos = true,
        altitude = token.loc.altitude * dmhub.unitsPerSquare,
    }
end

--The 5 x 1 line from where the rival stands (Malice comes before it moves).
local function FindLootLinePlan(ai, token, ability)
    local candidates = {}
    for _,enemy in ipairs(EnemyTokens(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= ability:GetRange(token.properties) + 1 then
            candidates[#candidates+1] = {targetLoc = enemy.loc, locOverride = token.loc, cost = 0}
        end
    end
    if #candidates == 0 then
        return nil
    end
    local plan = ai:FindBestLinePlan(token, ability, {
        candidates = candidates,
        logPlan = false,
        scorefn = function(target, candidate)
            if not LiveCreature(target) or target.charid == token.charid then
                return 0
            end
            return cond(target:IsFriend(token), -2, 1)
        end,
    })
    if plan == nil then
        return nil
    end
    local enemies, allies = CountByAllegiance(token, plan.targets or {})
    return {targetLoc = plan.targetLoc, enemies = enemies, allies = allies}
end

MonsterAI:RegisterMaliceAbility{
    id = "Rival Malice: Check Out Our Loot 5x1",
    monsterGroups = rivalGroup,
    abilities = {"Check Out Our Loot 5x1"},
    description = "Spend 5 Malice to hurl a sonic consumable along a 5 x 1 line that catches two or more enemies.",
    score = function(self, ai, token, ability, context)
        local plan = FindLootLinePlan(ai, token, ability)
        if plan == nil or plan.enemies < 2 then
            return nil, "no line catches two enemies"
        end
        --a little below the cube, which reaches further for the same Malice.
        return {
            score = math.min(0.9, 0.58 + plan.enemies*0.08 - plan.allies*0.12),
            targetLoc = plan.targetLoc,
            enemies = plan.enemies,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteLoot(ai, token, ability, BuildLineArea(token, ability, scoringInfo.targetLoc))
    end,
}

--------------------------------------------------------------------------------
-- Rivalry: each rival picks its own hero at the start of the encounter.
--------------------------------------------------------------------------------

--The hero classes each rival prefers as its mark (the Elementalist's text asks
--for "another magic-wielder").
local rivalryClasses = {
    ["Rival Conduit"] = {Conduit = true},
    ["Rival Elementalist"] = {Elementalist = true, Conduit = true, Talent = true, Summoner = true},
    ["Rival Fury"] = {Fury = true},
    ["Rival Null"] = {Null = true},
    ["Rival Shadow"] = {Shadow = true},
    ["Rival Tactician"] = {Tactician = true},
    ["Rival Talent"] = {Talent = true},
}

--Heroes picked in the last minute, before their Rivalry effect has landed:
--charid -> dmhub.Time() of the pick.
local g_rivalryPicks = {}

local function HeroClassName(token)
    local name = nil
    pcall(function()
        local class = token.properties:GetClass()
        if class ~= nil then
            name = class.name
        end
    end)
    return name
end

local function RivalryClaimed(token)
    local picked = g_rivalryPicks[token.charid]
    if picked ~= nil and dmhub.Time() - picked < 60 then
        return true
    end
    return HasOngoingEffect(token, rivalryEffectId)
end

MonsterAI:RegisterTrigger{
    id = "Rival: Rivalry",
    monsters = rivalMonsters,
    abilities = {"Rivalry"},
    description = "Always choose a Rivalry target at the start of the encounter.",
    handler = function(ai, token, triggerInfo)
        return {activate = true}
    end,
}

local rivalryPrompts = {}
for _,monsterType in ipairs(rivalMonsters) do
    rivalryPrompts[#rivalryPrompts+1] = monsterType .. ":Rivalry"
end

--A hero of the rival's own class nobody else has marked; else any unmarked
--hero; else anyone. Nearer first within each.
MonsterAI:RegisterPrompt{
    prompts = rivalryPrompts,
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not LiveCreature(casterToken) or abilityClone.targetType ~= "target" then
            return nil
        end
        local wanted = rivalryClasses[MonsterAI.AIMonsterType(casterToken.properties)] or {}
        local range = tonumber(abilityClone:GetRange(casterToken.properties, symbols)) or 50
        local best = nil
        for _,enemy in ipairs(EnemyTokens(casterToken)) do
            if MonsterAI.TargetDistance(casterToken, enemy) <= range
                and abilityClone:TargetPassesFilter(casterToken, enemy, symbols or {}) then
                local className = HeroClassName(enemy)
                local value = -MonsterAI.TargetDistance(casterToken, enemy)*0.01
                if not RivalryClaimed(enemy) then
                    value = value + 10
                    if className ~= nil and wanted[className] then
                        value = value + 10
                    end
                end
                if not enemy.properties.minion then
                    value = value + 1
                end
                if best == nil or value > best.value then
                    best = {value = value, token = enemy}
                end
            end
        end
        if best == nil then
            return nil
        end
        g_rivalryPicks[best.token.charid] = dmhub.Time()
        return {targets = {{token = best.token}}}
    end,
}

--------------------------------------------------------------------------------
-- Rival Shadow: Poison the Blade before its strike.
--------------------------------------------------------------------------------

--Swift Serration is looked up, not listed in `abilities`: a listed ability is
--claimed by this move, and the generic AI would stop using the strike itself.
local function FindAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == name then
            return ability
        end
    end
    return nil
end

MonsterAI:RegisterMove{
    id = "Rival Shadow: Poison the Blade",
    category = "Maneuvers",
    monsters = {"Rival Shadow"},
    abilities = {"Poison the Blade"},
    description = "Coat the blade (edge and +1 potency on the next strike) when Swift Serration can reach an enemy this turn.",
    score = function(self, ai, token, ability)
        if HasOngoingEffect(token, nextStrikeEdgeEffectId) then
            return nil, "the blade is already poisoned"
        end
        local strike = FindAbility(token, "Swift Serration")
        if strike == nil or not strike:CanAfford(token) then
            return nil, "Swift Serration is not available this turn"
        end
        local loc = ai:FindBestMoveToUseStrike(token, strike)
        if loc == nil then
            return nil, "Swift Serration cannot reach an enemy this turn"
        end
        --above the strike itself, so the maneuver comes first.
        return {score = 1.15}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}
