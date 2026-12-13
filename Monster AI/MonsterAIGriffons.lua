local mod = dmhub.GetModLoading()

--------------------------------------------------------------------------------
-- Griffon band AI: the band's Malice (Swoop, Piercing Cry, Wildwinds), the
-- forced pushes of Violent Thrashing and the Wing Buffets, the Griffon's Wing
-- Buffet and Crack the Earth maneuvers, and the Striped Condor Griffon's Bound
-- Ahead. Banded Predator and Circle and Strike cost no Malice, so the monster
-- trigger fallback takes them.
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

--------------------------------------------------------------------------------
-- Griffon: Wing Buffet (3 Malice, maneuver). Pushes 3/4/5 by tier; against a
-- target whose Agility is under 0/1/2 the push is vertical (thrown up, then
-- falls). It deals no damage itself, so it is only worth the Malice when the
-- push is expected to: slamming a hero into a wall or another creature, off a
-- ledge, or up into the air to fall.
--------------------------------------------------------------------------------

local wingBuffetPushes = {3, 4, 5}
--A target with Agility below this is pushed vertically, per tier.
local wingBuffetVerticalBelow = {0, 1, 2}
--Expected damage (all targets together) the 3 Malice has to buy.
local wingBuffetMinimumDamage = 4
--Allies caught in a line count against it.
local wingBuffetAllyPenalty = 3

local characteristicIds = {"mgt", "agl", "rea", "inu", "prs"}

local function Characteristic(token, attrid)
    local value = 0
    pcall(function() value = token.properties:GetAttribute(attrid):Modifier() end)
    return tonumber(value) or 0
end

--The roll is 2d10 + Highest Characteristic.
local function HighestCharacteristic(token)
    local best = nil
    for _,attrid in ipairs(characteristicIds) do
        local value = Characteristic(token, attrid)
        if best == nil or value > best then
            best = value
        end
    end
    return best or 0
end

--Chance of each tier on 2d10 + bonus (tier 1 at 11 or less, tier 3 at 17+).
local function TierChances(bonus)
    local chances = {0, 0, 0}
    for a=1,10 do
        for b=1,10 do
            local total = a + b + bonus
            local tier = 1
            if total >= 17 then
                tier = 3
            elseif total >= 12 then
                tier = 2
            end
            chances[tier] = chances[tier] + 0.01
        end
    end
    return chances
end

--How far a push of this many squares really moves the target: less its
--Stability, plus its Forced Movement Increase and the griffon's push bonus.
local function PushDistanceAgainst(token, target, distance)
    local props = target.properties
    return math.max(0, distance - props:Stability()
        + props:CalculateNamedCustomAttribute("Forced Movement Increase")
        + token.properties:ForcedMovementBonus("push"))
end

--The damage one target is expected to take from the buffet, weighted by the
--chance of each tier. A vertical push is counted as a fall from that height.
local function ExpectedBuffetDamage(token, target, chances)
    if target.properties:CannotBeForceMoved() then
        return 0
    end
    local agility = Characteristic(target, "agl")
    local expected = 0
    --each landing check draws movement arrows, so ask once per distance.
    local pushDamage = {}
    for tier=1,3 do
        local distance = PushDistanceAgainst(token, target, wingBuffetPushes[tier])
        if distance > 0 then
            local damage
            if agility < wingBuffetVerticalBelow[tier] then
                damage = target.properties:PredictedFallDamage(distance)
            else
                damage = pushDamage[distance]
                if damage == nil then
                    damage = MonsterAI.BestForcedMoveDamage(token, target, "push", distance, token.loc) or 0
                    pushDamage[distance] = damage
                end
            end
            expected = expected + chances[tier]*damage
        end
    end
    return expected
end

local function BuildLineArea(token, ability, targetLoc)
    return dmhub.CalculateShape{
        shape = "line",
        targetPoint = token:PosAtLoc(targetLoc),
        token = token,
        range = ability:GetRange(token.properties),
        radius = ability:GetRadius(token.properties),
        checklos = true,
        altitude = token.loc.altitude * dmhub.unitsPerSquare,
    }
end

--From where the griffon stands now (a maneuver after its strike). The data
--gives Wing Buffet one target within 4; the book's 4 x 2 line is planned too
--in case the data changes.
local function PlanWingBuffet(ai, token, ability)
    local chances = TierChances(HighestCharacteristic(token))
    local enemies = {}
    for _,enemy in ipairs(EnemiesOf(token)) do
        enemies[#enemies+1] = enemy
    end
    if ability.targetType == "line" then
        local plan = ai:FindBestLinePlan(token, ability, {
            candidates = enemies,
            scorefn = function(target)
                if not LiveCreature(target) then
                    return 0
                end
                if not IsHostile(token, target) then
                    return -wingBuffetAllyPenalty
                end
                return ExpectedBuffetDamage(token, target, chances)
            end,
        })
        if plan == nil then
            return nil
        end
        return {damage = plan.score, targetLoc = plan.targetLoc}
    end

    local range = ability:GetRange(token.properties)
    local best = nil
    for _,enemy in ipairs(enemies) do
        if MonsterAI.TargetDistance(token, enemy) <= range
            and ability:TargetPassesFilter(token, enemy, {})
            and token:GetLineOfSight(enemy, token.properties:GetPierceWalls()) > 0 then
            local damage = ExpectedBuffetDamage(token, enemy, chances)
            if best == nil or damage > best.damage then
                best = {damage = damage, target = enemy}
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Griffon: Wing Buffet",
    category = "Maneuvers",
    monsters = {"Griffon"},
    abilities = {"Wing Buffet"},
    description = "Spend 3 Malice to push an enemy into a wall, another creature or a fall, when the push should deal at least 4 damage.",
    score = function(self, ai, token, ability)
        local plan = PlanWingBuffet(ai, token, ability)
        if plan == nil or plan.damage < wingBuffetMinimumDamage then
            return nil, string.format("the push would deal only %.1f damage", plan ~= nil and plan.damage or 0)
        end
        --Under the signature (1.0): strike first, then buffet the target away.
        plan.score = math.min(0.85, 0.55 + plan.damage*0.04)
        return plan
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        if scoringInfo.targetLoc ~= nil then
            local area = BuildLineArea(token, ability, scoringInfo.targetLoc)
            local targets = {}
            for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
                if LiveCreature(target) and ability:TargetPassesFilter(token, target, {targetArea = area}) then
                    targets[#targets+1] = {token = target}
                end
            end
            ai:ExecuteAbility(token, ability, targets, {
                sleep = abilityPause,
                symbols = {targetArea = area},
                targetArea = area,
            })
            return
        end
        if LiveCreature(scoringInfo.target) then
            ai:ExecuteAbility(token, ability, {{token = scoringInfo.target}}, {sleep = abilityPause})
        end
    end,
}

--------------------------------------------------------------------------------
-- Griffon: Crack the Earth (maneuver). Only while flying with a creature
-- grabbed (its mode condition): the griffon may fly down up to half its speed,
-- then hurls the grabbed creature into a 3 cube within 8, where it falls from
-- the griffon's height (2 per square, can't be reduced) and every enemy in the
-- cube is hit. The descent only shortens the fall, so the AI stays aloft.
--------------------------------------------------------------------------------

local grabbedConditionId = "70504ebe-3899-41d3-9f60-74b52ce35e39"

--Griffons in the middle of Crack the Earth, so the descent prompt is declined
--only for that cast (Swoop's flight also moves the griffon).
local g_crackingTheEarth = {}

local function GrabbedCreature(token)
    local grabbed = nil
    pcall(function()
        token.properties:VisitConditionCasterSource(function(conditionid, tok)
            if conditionid == grabbedConditionId and grabbed == nil and LiveCreature(tok) then
                grabbed = tok
            end
        end)
    end)
    return grabbed
end

local function BuildCubeArea(token, ability, center)
    local area = nil
    pcall(function()
        area = dmhub.CalculateShape{
            shape = "cube",
            targetPoint = token:PosAtLoc(center),
            token = token,
            range = ability:GetRange(token.properties),
            radius = ability:GetRadius(token.properties),
            checklos = false,
            altitude = center.altitude * dmhub.unitsPerSquare,
        }
    end)
    return area
end

--True when some square of the area has no creature on it: the thrown
--creature needs somewhere to land.
local function AreaHasFreeSquare(area, grabbed)
    for _,loc in ipairs(area.locations or {}) do
        local free = true
        for _,other in ipairs(dmhub.GetTokensAtLoc(loc) or {}) do
            if other.valid and other.charid ~= grabbed.charid and not other.isObject then
                free = false
                break
            end
        end
        if free then
            return true
        end
    end
    return false
end

local function PlanCrackTheEarth(token, ability, grabbed)
    local range = ability:GetRange(token.properties)
    local height = math.max(grabbed.altitude, token.altitude)
    local best = nil
    for _,enemy in ipairs(EnemiesOf(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= range then
            local center = enemy.loc
            local area = BuildCubeArea(token, ability, center)
            if area ~= nil and AreaHasFreeSquare(area, grabbed) then
                local targets = {}
                for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
                    if LiveCreature(target) and ability:TargetPassesFilter(token, target, {targetArea = area}) then
                        targets[#targets+1] = {token = target}
                    end
                end
                local fall = height - center.withGroundAltitude.altitude
                local fallDamage = 0
                if fall >= 2 then
                    fallDamage = math.min(50, fall*2)
                end
                local value = #targets + fallDamage*0.1
                if best == nil or value > best.value then
                    best = {center = center, targets = targets, fallDamage = fallDamage, value = value}
                end
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Griffon: Crack the Earth",
    category = "Maneuvers",
    monsters = {"Griffon"},
    abilities = {"Crack the Earth"},
    description = "While flying with a creature grabbed, hurl it into the 3 cube within 8 that catches the most enemies, without flying lower first.",
    score = function(self, ai, token, ability)
        if not ability:ModeAvailableForTarget(token, nil, 1) then
            return nil, "not flying with a creature grabbed"
        end
        local grabbed = GrabbedCreature(token)
        if grabbed == nil then
            return nil, "no grabbed creature to throw"
        end
        local plan = PlanCrackTheEarth(token, ability, grabbed)
        if plan == nil or (#plan.targets == 0 and plan.fallDamage < 4) then
            return nil, "no cube within 8 has an enemy and room to land"
        end
        plan.score = math.min(0.95, 0.7 + #plan.targets*0.08 + plan.fallDamage*0.01)
        return plan
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local area = BuildCubeArea(token, ability, scoringInfo.center)
        if area == nil then
            return
        end
        local targets = {}
        for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
            if LiveCreature(target) and ability:TargetPassesFilter(token, target, {targetArea = area}) then
                targets[#targets+1] = {token = target}
            end
        end
        g_crackingTheEarth[token.charid] = true
        local ok, err = ai:RunYieldingFunction(function()
            ai:ExecuteAbility(token, ability, targets, {
                sleep = abilityPause,
                symbols = {mode = 1, targetArea = area},
                targetArea = area,
            })
        end)
        g_crackingTheEarth[token.charid] = nil
        if not ok then
            error(err, 0)
        end
    end,
}

MonsterAI:RegisterPrompt{
    id = "Griffon: Crack the Earth Descent",
    prompts = {"Griffon:Move"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not g_crackingTheEarth[casterToken.charid] then
            return nil
        end
        return {decline = true, reason = "staying aloft keeps the thrown creature's fall at its longest"}
    end,
}
