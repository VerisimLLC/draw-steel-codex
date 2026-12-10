local mod = dmhub.GetModLoading()

--------------------------------------------------------------------------------
-- Griffon band AI: the band's Malice (Swoop, Piercing Cry, Wildwinds), the
-- forced pushes of Violent Thrashing and the Wing Buffets, and the Striped
-- Condor Griffon's Bound Ahead. Banded Predator and Circle and Strike cost no
-- Malice, so the monster trigger fallback takes them.
--------------------------------------------------------------------------------

local griffonGroup = {"Griffon"}
local griffonMonsters = {"Griffon", "Striped Condor Griffon"}

local abilityPause = 1.0

--Wildwinds' effect on every creature that cannot fly: present means it is up.
local wildwindsEffectId = "268ef8c6-6e69-4dd5-8992-f5208a4d8392"

local function LiveCreature(token)
    return token ~= nil and token.valid and not token.isObject and token.properties ~= nil
        and not token.properties:IsDead()
end

--Not IsFriend: it counts every Director-controlled creature, so it calls an unowned hero a friend.
local function IsHostile(token, other)
    return not dmhub.TokensAreFriendly(token, other)
end

local function FindMaliceAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == name and ability.categorization == "Malice" then
            return ability
        end
    end
end

local function EnemiesOf(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and IsHostile(token, other) then
            result[#result+1] = other
        end
    end
    return result
end

local function DefaultTargetScore(target, edges)
    if target.isObject then
        return 0.1
    end
    return 1 + (edges or 0)*0.1 + MonsterAI.TargetStaminaBias(target)
end

local function HasOngoingEffect(token, effectid)
    for _,effect in ipairs(token.properties:ActiveOngoingEffects()) do
        if effect.ongoingEffectid == effectid then
            return true
        end
    end
    return false
end

local function StrikeReach(token)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability:try_get("categorization") == "Signature Ability" then
            if ability.meleeAndRanged then
                return ability.rangedVariation:GetRange(token.properties)
            end
            return ability:GetRange(token.properties)
        end
    end
    return 1
end

local function NearestDistance(token, enemies)
    local result = nil
    for _,enemy in ipairs(enemies) do
        if LiveCreature(enemy) then
            local distance = MonsterAI.TargetDistance(token, enemy)
            if result == nil or distance < result then
                result = distance
            end
        end
    end
    return result
end

local function QualifiedPrompts(names)
    local result = {}
    for _,monsterType in ipairs(griffonMonsters) do
        for _,name in ipairs(names) do
            result[#result+1] = monsterType .. ":" .. name
        end
    end
    return result
end

--------------------------------------------------------------------------------
-- Malice: Swoop (3, the caster's maneuver). The griffon flies its speed: an
-- extra move for one that cannot reach an enemy this turn. The move's square
-- comes from the monster prompt fallback (a square next to an enemy).
--------------------------------------------------------------------------------

MonsterAI:RegisterMaliceAbility{
    id = "Griffon Malice: Swoop",
    monsterGroups = griffonGroup,
    abilities = {"Swoop"},
    description = "Spend 3 Malice and a griffon's maneuver to fly it in when its own move cannot reach an enemy but two moves can.",
    score = function(self, ai, token, ability, context)
        local enemies = context.enemyTokens or {}
        local best = nil
        for _,actor in ipairs(context.actingTokens or {}) do
            local actorAbility = LiveCreature(actor) and FindMaliceAbility(actor, "Swoop") or nil
            if actorAbility ~= nil and actorAbility:CanAfford(actor) then
                local nearest = NearestDistance(actor, enemies)
                local speed = actor.properties:CurrentMovementSpeed() or 0
                local reach = StrikeReach(actor)
                if nearest ~= nil and nearest > speed + reach and nearest <= speed*2 + reach
                    and (best == nil or nearest < best.distance) then
                    best = {actor = actor, distance = nearest}
                end
            end
        end
        if best == nil then
            return nil, "no griffon needs the extra move to reach an enemy"
        end
        return {score = 0.66, actor = best.actor}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local actor = scoringInfo.actor
        if not LiveCreature(actor) then
            return
        end
        local actorAbility = FindMaliceAbility(actor, "Swoop") or ability
        ai:RunWithTokenControl(actor, function()
            ai:ExecuteAbility(actor, actorAbility, {{token = actor}}, {sleep = abilityPause})
        end)
    end,
}

--------------------------------------------------------------------------------
-- Malice: Piercing Cry (5). One enemy within 5 of an acting griffon makes an
-- Intuition test or is frightened.
--------------------------------------------------------------------------------

MonsterAI:RegisterMaliceAbility{
    id = "Griffon Malice: Piercing Cry",
    monsterGroups = griffonGroup,
    abilities = {"Piercing Cry"},
    description = "Spend 5 Malice to frighten the healthiest enemy within 5 of an acting griffon that is not frightened yet.",
    score = function(self, ai, token, ability, context)
        local best = nil
        for _,actor in ipairs(context.actingTokens or {}) do
            local actorAbility = LiveCreature(actor) and FindMaliceAbility(actor, "Piercing Cry") or nil
            if actorAbility ~= nil and actorAbility:CanAfford(actor) then
                local range = actorAbility:GetRange(actor.properties)
                for _,enemy in ipairs(context.enemyTokens or {}) do
                    if LiveCreature(enemy) and not enemy.properties:HasNamedCondition("Frightened")
                        and MonsterAI.TargetDistance(actor, enemy) <= range
                        and actorAbility:TargetPassesFilter(actor, enemy, {}) then
                        local value = DefaultTargetScore(enemy)
                        if best == nil or value > best.value then
                            best = {actor = actor, target = enemy, value = value}
                        end
                    end
                end
            end
        end
        if best == nil then
            return nil, "no unfrightened enemy within 5 of an acting griffon"
        end
        return {score = 0.68, actor = best.actor, target = best.target}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local actor = scoringInfo.actor
        if not LiveCreature(actor) or not LiveCreature(scoringInfo.target) then
            return
        end
        local actorAbility = FindMaliceAbility(actor, "Piercing Cry") or ability
        ai:RunWithTokenControl(actor, function()
            ai:ExecuteAbility(actor, actorAbility, {{token = scoringInfo.target}}, {sleep = abilityPause})
        end)
    end,
}

--------------------------------------------------------------------------------
-- Malice: Wildwinds (10). Once per encounter: every creature that cannot fly
-- takes a penalty, allies included.
--------------------------------------------------------------------------------

local function WildwindsTargets(token, ability)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and ability:TargetPassesFilter(token, other, {}) then
            result[#result+1] = other
        end
    end
    return result
end

MonsterAI:RegisterMaliceAbility{
    id = "Griffon Malice: Wildwinds",
    monsterGroups = griffonGroup,
    abilities = {"Wildwinds"},
    description = "Spend 10 Malice once per encounter when the winds hinder at least two more enemies than allies.",
    score = function(self, ai, token, ability, context)
        local net = 0
        for _,other in ipairs(WildwindsTargets(token, ability)) do
            if HasOngoingEffect(other, wildwindsEffectId) then
                return nil, "Wildwinds is already blowing"
            end
            net = net + cond(IsHostile(token, other), 1, -1)
        end
        if net < 2 then
            return nil, "the winds would not hinder enough enemies"
        end
        return {score = math.min(0.85, 0.72 + (net - 2)*0.03)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local area = dmhub.CalculateShape{shape = "map", token = token}
        local targets = {}
        for _,other in ipairs(WildwindsTargets(token, ability)) do
            targets[#targets+1] = {token = other}
        end
        if #targets > 0 then
            ai:ExecuteAbility(token, DeepCopy(ability), targets, {
                sleep = abilityPause,
                symbols = {targetArea = area},
                targetArea = area,
            })
        end
    end,
}

--------------------------------------------------------------------------------
-- Forced pushes. Violent Thrashing, Wing Buffet and Power Wing Buffet push
-- their targets through the standard "Forced Movement: Push" and "Vertical
-- Push" abilities; the generic Push! chooser picks the landing.
--------------------------------------------------------------------------------

MonsterAI:RegisterPrompt{
    id = "Griffon: Forced Push",
    prompts = QualifiedPrompts({"Forced Movement: Push", "Forced Movement: Vertical Push"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local generic = MonsterAI.prompts["Push!"]
        if generic ~= nil then
            return generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
        end
    end,
}

--------------------------------------------------------------------------------
-- Striped Condor Griffon: Bound Ahead (5 Malice, main action) shifts in a
-- straight line; each enemy that comes adjacent takes 5 damage or falls prone.
--------------------------------------------------------------------------------

--The squares of a straight line from origin to dest, origin excluded.
local function StraightLineSteps(origin, dest)
    local dx = dest.x - origin.x
    local dy = dest.y - origin.y
    local count = math.max(math.abs(dx), math.abs(dy))
    local steps = {}
    for i=1,count do
        steps[#steps+1] = origin:dir(math.floor(dx*i/count + 0.5), math.floor(dy*i/count + 0.5))
    end
    return steps
end

--Enemies within 1 of the griffon's footprint along the line.
local function EnemiesAlongLine(token, steps, enemies)
    local seen = {}
    local count = 0
    for _,step in ipairs(steps) do
        for _,loc in ipairs(token:LocsOccupyingWhenAt(step)) do
            for _,enemy in ipairs(enemies) do
                if not seen[enemy.charid] and enemy:Distance(loc) <= 1 then
                    seen[enemy.charid] = true
                    count = count + 1
                end
            end
        end
    end
    return count
end

--Lines whose every square the griffon can shift to (no wall or creature in the way).
local function PlanBoundAhead(ai, token)
    local enemies = EnemiesOf(token)
    local speed = token.properties:CurrentMovementSpeed() or 0
    local reachable = {}
    local candidates = {}
    for _,info in pairs(ai:CalculateMovementPaths(token, speed*10, {"shift"})) do
        reachable[info.loc.xyfloorOnly.str] = true
        candidates[#candidates+1] = info.loc
    end
    local best = nil
    for _,dest in ipairs(candidates) do
        local steps = StraightLineSteps(token.loc, dest)
        local clear = #steps > 0
        for _,step in ipairs(steps) do
            if not reachable[step.xyfloorOnly.str] then
                clear = false
                break
            end
        end
        if clear then
            local count = EnemiesAlongLine(token, steps, enemies)
            if count > 0 and (best == nil or count > best.count
                or (count == best.count and #steps < best.length)) then
                best = {loc = dest, count = count, length = #steps}
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Striped Condor Griffon: Bound Ahead",
    category = "Main Actions",
    monsters = {"Striped Condor Griffon"},
    abilities = {"Bound Ahead"},
    description = "Spend 5 Malice to bound along a straight line that passes next to three or more enemies.",
    score = function(self, ai, token, ability)
        local plan = PlanBoundAhead(ai, token)
        if plan == nil or plan.count < 3 then
            return nil, "no straight line passes three enemies"
        end
        return {score = 1.05 + (plan.count - 3)*0.1, loc = plan.loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, {{loc = scoringInfo.loc}}, {sleep = abilityPause, symbols = {mode = 1}})
    end,
}
