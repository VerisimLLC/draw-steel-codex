local mod = dmhub.GetModLoading()

local chimeraMonster = {"Chimera"}
local chimeraGroup = {"Chimera"}

local movementPause = 0.6
local abilityPause = 1.0

local defensiveSnappingEffectId = "7b7e5aff-4aa2-43de-aad8-f38e1507ceb5"
local defensiveSnappingFreeStrikePrompt =
    "The chimera makes a free strike against each enemy who comes within 2 squares of them."

local function LiveCreature(token)
    return token ~= nil and token.valid and not token.isObject and token.properties ~= nil
        and not token.properties:IsDead()
end

local function HasOngoingEffect(token, effectid)
    if not LiveCreature(token) then
        return false
    end

    for _,effect in ipairs(token.properties:ActiveOngoingEffects()) do
        if effect.ongoingEffectid == effectid then
            return true
        end
    end
    return false
end

local function FindAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == name then
            return ability
        end
    end
end

local function FindTokenByCharid(charid)
    for _,token in ipairs(dmhub.allTokens) do
        if token.valid and token.charid == charid then
            return token
        end
    end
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

local function EnemiesWithin(token, range, ability)
    local result = {}
    for _,enemy in ipairs(EnemyTokens(token)) do
        if token:Distance(enemy) <= range
            and (ability == nil or ability:TargetPassesFilter(token, enemy, {})) then
            result[#result+1] = enemy
        end
    end
    return result
end

local function MoveCinematically(ai, token, loc)
    if loc ~= nil and not ai:MovementTokenIsAtLoc(token, loc) then
        ai:MoveToken(token, loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(movementPause)
    end
end

local function BiteTargetScore(target, edges)
    if target.isObject then
        return 0.1
    end

    local stamina = target.properties:CurrentHitpoints()
        / math.max(1, target.properties.max_hitpoints)
    return 1 + (edges or 0)*0.25 + (1 - stamina)*0.15
end

local function TossTargetScore(target, edges)
    if target.isObject then
        return 0.1
    end
    return 1 + (edges or 0)*0.1
end

local function SortedStrikeTargets(ai, token, ability, loc, scorefn)
    local targets = ai:FindValidTargetsOfStrike(token, ability, loc)
    if scorefn ~= nil then
        table.sort(targets, function(a, b)
            return scorefn(a.token, a.edges) > scorefn(b.token, b.edges)
        end)
    end
    table.resize_array(targets, ability:GetNumTargets(token))
    return targets
end

local function ExecuteStrike(ai, token, scoringInfo, ability, scorefn)
    MoveCinematically(ai, token, scoringInfo.loc)
    local targets = SortedStrikeTargets(ai, token, ability, scoringInfo.loc, scorefn)
    ai:ExecuteAbility(token, ability, targets, {sleep = abilityPause})
end

local function TokensInArea(casterToken, ability, area, symbols)
    local result = {}
    symbols = symbols or {}
    symbols.targetArea = area
    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
        if target.valid and ability:TargetPassesFilter(casterToken, target, symbols) then
            result[#result+1] = {token = target}
        end
    end
    return result
end

local function CountCreaturesByAllegiance(casterToken, targets)
    local enemies = 0
    local allies = 0
    for _,targetInfo in ipairs(targets) do
        local target = targetInfo.token
        if LiveCreature(target) then
            if target:IsFriend(casterToken) then
                allies = allies + 1
            else
                enemies = enemies + 1
            end
        end
    end
    return enemies, allies
end

local function BuildCubeArea(token, ability, center)
    return dmhub.CalculateShape{
        shape = "cube",
        targetPoint = token:PosAtLoc(center),
        token = token,
        range = ability:GetRange(token.properties),
        radius = ability:GetRadius(token.properties),
        checklos = false,
        altitude = center.altitude * dmhub.unitsPerSquare,
    }
end

local function ExecuteAreaAbility(ai, token, ability, area, targets)
    local options = {
        sleep = abilityPause,
        symbols = {targetArea = area},
        targetArea = area,
    }
    local abilityClone = DeepCopy(ability)
    ai:ExecuteAbility(token, abilityClone, targets, options)
    if type(area.Destroy) == "function" then
        area:Destroy()
    end
end

local function FindBestCubePlan(token, ability, enemies)
    local best = nil
    local checked = {}
    for _,enemy in ipairs(enemies) do
        if LiveCreature(enemy) and token:Distance(enemy) <= ability:GetRange(token.properties)
            and not checked[enemy.loc.str] then
            checked[enemy.loc.str] = true
            local area = BuildCubeArea(token, ability, enemy.loc)
            local targets = TokensInArea(token, ability, area, {})
            local numEnemies, numAllies = CountCreaturesByAllegiance(token, targets)
            local value = numEnemies - numAllies*2
            if best == nil or value > best.value then
                best = {
                    center = enemy.loc,
                    numEnemies = numEnemies,
                    numAllies = numAllies,
                    value = value,
                }
            end
        end
    end
    return best
end

local function NearestEnemyDistance(token, loc)
    local result = 10000
    for _,enemy in ipairs(EnemyTokens(token)) do
        result = math.min(result, enemy:Distance(loc))
    end
    return result
end

--The squares the chimera can end a move on. The raw pathfinding area includes
--squares other creatures stand on, and closeness to an enemy made the enemy's own
--square the best: the chimera landed on a hero (2026-11-29 playtest).
local function DestinationPaths(ai, token, movementDecis, flags)
    local result = {}
    for key,info in pairs(token:CalculatePathfindingArea(movementDecis, flags)) do
        if not ai:MovementLocOverlapsCreature(token, info.loc) then
            result[key] = info
        end
    end
    return result
end

local function FindVolantDestination(ai, token)
    local currentDistance = NearestEnemyDistance(token, token.loc)
    local paths = DestinationPaths(ai, token,
        token.properties:CurrentMovementSpeed()*10,
        {})
    local best = nil
    for _,info in pairs(paths) do
        local distance = NearestEnemyDistance(token, info.loc)
        local value = -distance - (info.cost or 0)*0.001
        if distance < currentDistance and (best == nil or value > best.value) then
            best = {loc = info.loc, value = value}
        end
    end
    return best
end

local function FindRamDefianceDestination(ai, token, target)
    local paths = DestinationPaths(ai, token, 50, {"shift"})
    local best = nil
    for _,info in pairs(paths) do
        local distance = target ~= nil and target:Distance(info.loc)
            or NearestEnemyDistance(token, info.loc)
        local inStrikeRange = target ~= nil and distance <= 2
        local value = cond(inStrikeRange, 100, 0) - distance - (info.cost or 0)*0.001
        if best == nil or value > best.value then
            best = {loc = info.loc, value = value}
        end
    end
    return best
end

local function FindChorusDestination(ai, token)
    local paths = DestinationPaths(ai, token,
        token.properties:CurrentMovementSpeed()*10,
        {"shift"})
    local enemies = EnemyTokens(token)
    local best = nil
    for _,info in pairs(paths) do
        local adjacent = 0
        local nearest = 10000
        for _,enemy in ipairs(enemies) do
            local distance = enemy:Distance(info.loc)
            nearest = math.min(nearest, distance)
            if distance <= 1 then
                adjacent = adjacent + 1
            end
        end
        local value = adjacent*3 - nearest*0.1 - (info.cost or 0)*0.001
        if best == nil or value > best.value then
            best = {loc = info.loc, value = value}
        end
    end
    return best
end

--------------------------------------------------------------------------------
-- Main actions and maneuver.
--------------------------------------------------------------------------------

MonsterAI:RegisterMove{
    id = "Chimera: Bite",
    category = "Main Actions",
    monsters = chimeraMonster,
    abilities = {"Bite"},
    description = "Bite up to two enemies, preferring targets that grant an edge and wounded enemies.",
    score = function(self, ai, token, ability)
        local loc, targetScore = ai:FindBestMoveToUseStrike(token, ability, BiteTargetScore)
        if loc ~= nil then
            return {score = 1.2 + math.min(0.15, targetScore*0.04), loc = loc}
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ExecuteStrike(ai, token, scoringInfo, ability, BiteTargetScore)
    end,
}

MonsterAI:RegisterMove{
    id = "Chimera: Dragon's Eruption",
    category = "Main Actions",
    monsters = chimeraMonster,
    abilities = {"Dragon's Eruption"},
    description = "Spend 5 Malice on Dragon's Eruption when its cube catches at least two enemies without catching allies.",
    score = function(self, ai, token, ability)
        local plan = FindBestCubePlan(token, ability, ai.enemyTokens)
        if plan ~= nil and plan.value >= 2 then
            return {
                score = 1.65 + math.min(0.25, (plan.value - 2)*0.1),
                center = plan.center,
            }
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local area = BuildCubeArea(token, ability, scoringInfo.center)
        local targets = TokensInArea(token, ability, area, {})
        ExecuteAreaAbility(ai, token, ability, area, targets)
    end,
}

MonsterAI:RegisterMove{
    id = "Chimera: Roar",
    category = "Main Actions",
    monsters = chimeraMonster,
    abilities = {"Roar"},
    description = "Spend 5 Malice on Roar when the chimera can catch at least two enemies in its burst.",
    score = function(self, ai, token, ability)
        local loc, targetScore = ai:FindBestMoveToUseBurst(token, ability, function(target)
            return cond(target:IsFriend(token), -2, 1)
        end)
        if loc ~= nil and targetScore ~= nil and targetScore >= 2 then
            return {
                score = 1.6 + math.min(0.25, (targetScore - 2)*0.1),
                loc = loc,
            }
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        MoveCinematically(ai, token, scoringInfo.loc)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

MonsterAI:RegisterMove{
    id = "Chimera: Lion's Toss",
    category = "Maneuvers",
    monsters = chimeraMonster,
    abilities = {"Lion's Toss "},
    description = "Use Lion's Toss after the main action to hurl the best available nearby enemy vertically.",
    score = function(self, ai, token, ability)
        local loc, targetScore = ai:FindBestMoveToUseStrike(token, ability, TossTargetScore)
        if loc ~= nil then
            return {score = 0.9 + math.min(0.1, targetScore*0.03), loc = loc}
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ExecuteStrike(ai, token, scoringInfo, ability, TossTargetScore)
    end,
}

--------------------------------------------------------------------------------
-- Start-of-turn Malice abilities.
--------------------------------------------------------------------------------

MonsterAI:RegisterMaliceAbility{
    id = "Chimera Malice: Defensive Snapping",
    monsterGroups = chimeraGroup,
    abilities = {"Defensive Snapping"},
    description = "Spend 3 Malice on Defensive Snapping when enemies are close enough to threaten its reaction area.",
    score = function(self, ai, token, ability, context)
        if HasOngoingEffect(token, defensiveSnappingEffectId) then
            return nil
        end
        local nearbyEnemies = #EnemiesWithin(token, 4)
        if nearbyEnemies > 0 then
            return {score = math.min(0.77, 0.67 + nearbyEnemies*0.04)}
        end
    end,
}

MonsterAI:RegisterMaliceAbility{
    id = "Chimera Malice: Solo Action",
    monsterGroups = chimeraGroup,
    abilities = {"Solo Action"},
    description = "Spend 5 Malice for an additional main action while at least one enemy remains.",
    score = function(self, ai, token, ability, context)
        if #context.enemyTokens > 0 then
            return {score = 0.78}
        end
    end,
}

--Ashen Clouds (7 Malice): until the chimera's next turn each enemy who fails an
--Intuition potency (1, plus 1 per earlier use this encounter) has line of effect
--only within 3 squares. The chimera fights up close, so the payoff is enemies
--more than 3 squares away who then cannot target it. The map-wide concealment
--is manual in the content and not counted.
local ashenCloudsUsesEffectId = "d3a990d6-78c7-4a3e-9d85-11584ebe92df"
local lineOfEffectLimitEffectId = "ee6a7c75-a7c4-4528-974a-39cc69902eb0"
local ashenCloudsSightLimit = 3

local function AshenCloudsUses(token)
    local uses = 0
    for _,effect in ipairs(token.properties:ActiveOngoingEffects()) do
        if effect.ongoingEffectid == ashenCloudsUsesEffectId then
            uses = uses + (effect.stacks or 1)
        end
    end
    return uses
end

local function FailsIntuitionPotency(target, potency)
    local attrid = GameSystem.AttributeByFirstLetter["i"]
    return (target.properties:AttributeForPotencyResistance(attrid) or 0) < potency
end

MonsterAI:RegisterMaliceAbility{
    id = "Chimera Malice: Ashen Clouds",
    monsterGroups = chimeraGroup,
    abilities = {"Ashen Clouds"},
    description = "Spend 7 Malice when two or more enemies more than 3 squares away fail the Intuition potency and are not already limited.",
    score = function(self, ai, token, ability, context)
        local potency = 1 + AshenCloudsUses(token)
        local far = 0
        for _,enemy in ipairs(EnemyTokens(token)) do
            if token:Distance(enemy) > ashenCloudsSightLimit
                and not HasOngoingEffect(enemy, lineOfEffectLimitEffectId)
                and FailsIntuitionPotency(enemy, potency) then
                far = far + 1
            end
        end
        if far < 2 then
            return nil, "fewer than two distant enemies would lose line of effect"
        end
        return {score = math.min(0.84, 0.7 + (far - 2)*0.05), enemies = far, potency = potency}
    end,
}

--------------------------------------------------------------------------------
-- Unstable Terrain: three size 2 stones. Each is placed by aiming a 4 cube: the
-- stone fills the cube's middle 2 x 2, and each creature in the rest of the cube
-- (the squares next to the stone) with A<2 takes 5 damage. The first cube is the
-- ability's own target; the second and third arrive as prompts, answered from
-- the plan stored here. Stones go on open ground right next to enemies.
--------------------------------------------------------------------------------

local unstableTerrainPrompt = "Chimera:Unstable Terrain"
local stoneCubeSize = 4

--charid -> list of stone anchors still to place this cast. An anchor is the
--lowest-x, lowest-y square of a stone's 2 x 2 footprint.
local g_pendingStones = {}

local function SquareKey(x, y)
    return string.format("%d,%d", x, y)
end

local chimeraStoneObjectId = "905466c6-57ab-4e3a-8769-deebb6318439"

--Squares under Chimera Stones already on the map (2 x 2 each, centred on the
--object's position).
local function StoneSquares()
    local result = {}
    local floor = game.currentFloor
    if floor == nil then
        return result
    end
    for _,obj in pairs(floor.objects) do
        local ok, assetid = pcall(function() return obj.assetid end)
        if ok and assetid == chimeraStoneObjectId then
            local x0 = math.floor(obj.x - 0.5)
            local y0 = math.floor(obj.y - 0.5)
            for dx = 0, 1 do
                for dy = 0, 1 do
                    result[SquareKey(x0 + dx, y0 + dy)] = true
                end
            end
        end
    end
    return result
end

local function MovesThroughWalls(token)
    local result = false
    pcall(function() result = token.properties:CanMoveThroughWalls() == true end)
    return result
end

--Squares an enemy could stand on near itself if no creatures were in the way:
--open ground, without walls, movement-blocking objects or earlier stones.
--A stone square is at most 2 squares from the enemy it is aimed at, so a
--3-square search (30 tenths) is enough. CalculatePathfindingArea is ~10x
--cheaper here than CalculateMovementPerimeter, which froze a frame for ~300ms.
--An enemy that moves through walls (a specter) sees inside walls and stones as
--open, so its squares only count where another enemy can stand too.
local function OpenGround(enemies)
    local solid = {}
    local phasing = {}
    local anySolid = false
    for _,enemy in ipairs(enemies) do
        local target = solid
        if MovesThroughWalls(enemy) then
            target = phasing
        else
            anySolid = true
        end
        pcall(function()
            local area = enemy:CalculatePathfindingArea(30, {"IgnoreOtherCreatures"})
            for _,entry in pairs(area or {}) do
                local loc = entry.loc
                target[SquareKey(loc.x, loc.y)] = loc
            end
        end)
    end
    if not anySolid then
        solid = phasing
    end
    for key,_ in pairs(StoneSquares()) do
        solid[key] = nil
    end
    return solid
end

--Each live creature with the squares it covers.
local function CreatureFootprints()
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) then
            local squares = {}
            for _,loc in ipairs(other:LocsOccupyingWhenAt(other.loc) or {other.loc}) do
                squares[#squares+1] = loc
            end
            result[#result+1] = {token = other, squares = squares}
        end
    end
    return result
end

local function FailsAgilityPotency(target)
    local attrid = GameSystem.AttributeByFirstLetter["a"]
    return (target.properties:AttributeForPotencyResistance(attrid) or 0) < 2
end

--Value of a stone at anchor (ax, ay), or nil when its 2 x 2 is not open, empty
--ground. Enemies with A<2 next to it take the damage; other enemies next to it
--are still hemmed in. Allies with A<2 next to it would be hurt.
local function EvaluateStone(token, ax, ay, open, footprints)
    for dx = 0, 1 do
        for dy = 0, 1 do
            if open[SquareKey(ax + dx, ay + dy)] == nil then
                return nil
            end
        end
    end

    local hits, near, allyHits = 0, 0, 0
    local hitTargets = {}
    for _,info in ipairs(footprints) do
        local inMiddle, inRing = false, false
        for _,sq in ipairs(info.squares) do
            if sq.x >= ax and sq.x <= ax + 1 and sq.y >= ay and sq.y <= ay + 1 then
                inMiddle = true
            elseif sq.x >= ax - 1 and sq.x <= ax + 2 and sq.y >= ay - 1 and sq.y <= ay + 2 then
                inRing = true
            end
        end
        if inMiddle then
            return nil
        end
        if inRing then
            local fails = FailsAgilityPotency(info.token)
            if info.token:IsFriend(token) then
                if fails then
                    allyHits = allyHits + 1
                end
            elseif fails then
                hits = hits + 1
                hitTargets[#hitTargets+1] = info.token
            else
                near = near + 1
            end
        end
    end

    return {
        anchor = open[SquareKey(ax, ay)],
        x = ax,
        y = ay,
        hits = hits,
        near = near,
        allyHits = allyHits,
        value = hits - allyHits*1.5 + near*0.3,
    }
end

--Up to `count` stones whose 4 cubes do not overlap, so no creature is next to
--two of them. Only anchors that put an enemy next to the stone are considered.
local function PlanStones(token, enemies, count)
    local open = OpenGround(enemies)
    local footprints = CreatureFootprints()
    local candidates = {}
    local seen = {}
    for _,enemy in ipairs(enemies) do
        for _,sq in ipairs(enemy:LocsOccupyingWhenAt(enemy.loc) or {enemy.loc}) do
            for ax = sq.x - 2, sq.x + 1 do
                for ay = sq.y - 2, sq.y + 1 do
                    local key = SquareKey(ax, ay)
                    if not seen[key] then
                        seen[key] = true
                        local stone = EvaluateStone(token, ax, ay, open, footprints)
                        if stone ~= nil and stone.allyHits == 0 then
                            candidates[#candidates+1] = stone
                        end
                    end
                end
            end
        end
    end

    table.sort(candidates, function(a, b)
        if a.value ~= b.value then
            return a.value > b.value
        end
        return a.x*1000 + a.y < b.x*1000 + b.y
    end)

    local chosen = {}
    local hits = 0
    for _,c in ipairs(candidates) do
        local overlaps = false
        for _,other in ipairs(chosen) do
            if math.abs(c.x - other.x) < stoneCubeSize and math.abs(c.y - other.y) < stoneCubeSize then
                overlaps = true
                break
            end
        end
        if not overlaps then
            chosen[#chosen+1] = c
            hits = hits + c.hits
            if #chosen >= count then
                break
            end
        end
    end

    if #chosen == 0 then
        return nil
    end
    return {stones = chosen, hits = hits}
end

--The 4 cube whose middle 2 x 2 starts at anchor. Where an even-sized cube lands
--depends on the exact point aimed at, so try points around the anchor and keep
--the one whose squares come out right.
local function BuildStoneArea(token, ability, anchor)
    local base = token:PosAtLoc(anchor)
    local offsets = {0, 0.5, -0.5, 1, -1}
    for _,ox in ipairs(offsets) do
        for _,oy in ipairs(offsets) do
            local area = dmhub.CalculateShape{
                shape = "cube",
                targetPoint = core.Vector3(base.x + ox, base.y + oy, base.z),
                token = token,
                range = ability:GetRange(token.properties),
                radius = stoneCubeSize,
                checklos = false,
                altitude = anchor.altitude * dmhub.unitsPerSquare,
            }
            local count, minx, miny = 0, nil, nil
            for _,loc in ipairs(area.locations or {}) do
                count = count + 1
                minx = math.min(minx or loc.x, loc.x)
                miny = math.min(miny or loc.y, loc.y)
            end
            if count == stoneCubeSize*stoneCubeSize and minx == anchor.x - 1 and miny == anchor.y - 1 then
                return area
            end
        end
    end
    return nil
end

--The creatures in the cube; the damage behavior picks out those with A<2.
local function StoneTargets(area)
    local result = {}
    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
        if LiveCreature(target) then
            result[#result+1] = {token = target}
        end
    end
    return result
end

MonsterAI:RegisterMaliceAbility{
    id = "Chimera Malice: Unstable Terrain",
    monsterGroups = chimeraGroup,
    abilities = {"Unstable Terrain"},
    description = "Spend 5 Malice to drop three stones on open ground next to enemies, when they catch enemies with A<2.",
    score = function(self, ai, token, ability, context)
        local plan = PlanStones(token, context.enemyTokens, 3)
        if plan == nil then
            return nil, "no open 2 x 2 ground next to an enemy"
        end
        if plan.hits == 0 then
            return nil, "no stone placement catches an enemy with A<2"
        end
        local anchors = {}
        for _,stone in ipairs(plan.stones) do
            anchors[#anchors+1] = stone.anchor
        end
        return {score = math.min(0.95, 0.62 + plan.hits*0.06), anchors = anchors, hits = plan.hits}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local anchors = scoringInfo.anchors
        local area = BuildStoneArea(token, ability, anchors[1])
        if area == nil then
            error("could not aim the first stone's cube")
        end
        local pending = {}
        for i = 2, #anchors do
            pending[#pending+1] = anchors[i]
        end
        g_pendingStones[token.charid] = pending
        local ok, err = pcall(ExecuteAreaAbility, ai, token, ability, area, StoneTargets(area))
        g_pendingStones[token.charid] = nil
        if not ok then
            error(err)
        end
    end,
}

--------------------------------------------------------------------------------
-- Trigger and nested prompt decisions.
--------------------------------------------------------------------------------

--The second and third stones. The answer carries the cube as targetArea: the
--parent's area is passed down to its invokes otherwise. With no stored plan
--(the Director cast it while the AI runs), plan one now.
MonsterAI:RegisterPrompt{
    prompts = {unstableTerrainPrompt},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local pending = g_pendingStones[casterToken.charid]
        local anchor = nil
        if pending ~= nil and #pending > 0 then
            anchor = table.remove(pending, 1)
        else
            local plan = PlanStones(casterToken, EnemyTokens(casterToken), 1)
            anchor = plan ~= nil and plan.stones[1].anchor or nil
        end
        if anchor == nil then
            return nil
        end
        local area = BuildStoneArea(casterToken, abilityClone, anchor)
        if area == nil then
            return nil
        end
        symbols.targetArea = area
        return {targets = StoneTargets(area), targetArea = area}
    end,
}

MonsterAI:RegisterTrigger{
    id = "Chimera: Volant",
    monsters = chimeraMonster,
    abilities = {"Volant"},
    triggers = {"Volant"},
    description = "Use Volant after winding or defeating an enemy to move toward the next enemy.",
    handler = function(ai, token, triggerInfo)
        local plan = FindVolantDestination(ai, token)
        if plan == nil then
            return {dismiss = true}
        end
        return {
            activate = true,
            expectedPrompt = {
                casterid = token.charid,
                abilityName = "Volant",
                targets = {{loc = plan.loc}},
                sleep = movementPause,
            },
        }
    end,
}

MonsterAI:RegisterTrigger{
    id = "Chimera: Ram's Defiance",
    monsters = chimeraMonster,
    abilities = {"Ram's Defiance"},
    triggers = {"Ram's Defiance"},
    description = "Use Ram's Defiance on a tier-1 strike and shift into range of the triggering creature when possible.",
    handler = function(ai, token, triggerInfo)
        local target = nil
        for _,charid in ipairs(triggerInfo.targets or {}) do
            local candidate = FindTokenByCharid(charid)
            if LiveCreature(candidate) and not candidate:IsFriend(token) then
                target = candidate
                break
            end
        end

        local plan = FindRamDefianceDestination(ai, token, target)
        if plan == nil then
            return {activate = true}
        end
        return {
            activate = true,
            expectedPrompt = {
                casterid = token.charid,
                abilityName = "Ram's Defiance Shift",
                targets = {{loc = plan.loc}},
                sleep = movementPause,
            },
        }
    end,
}

MonsterAI:RegisterTrigger{
    id = "Chimera: Defensive Snapping",
    monsters = chimeraMonster,
    abilities = {"Defensive Snapping"},
    triggers = {"Defensive Snapping"},
    description = "Accept Defensive Snapping when an enemy enters its reaction area.",
    handler = function(ai, token, triggerInfo)
        return {activate = true}
    end,
}

MonsterAI:RegisterTrigger{
    id = "Chimera: Defensive Snapping Free Strike",
    monsters = chimeraMonster,
    triggers = {defensiveSnappingFreeStrikePrompt},
    description = "Resolve Defensive Snapping's authored follow-up free-strike invocation.",
    handler = function(ai, token, triggerInfo)
        return {activate = true}
    end,
}

MonsterAI:RegisterPrompt{
    prompts = {"Chimera:Ranged Free Strike"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local targets = {}
        local range = abilityClone:GetRange(casterToken.properties)
        for _,enemy in ipairs(EnemyTokens(casterToken)) do
            if casterToken:Distance(enemy) <= range
                and abilityClone:TargetPassesFilter(casterToken, enemy, symbols) then
                targets[#targets+1] = {token = enemy}
            end
        end
        table.resize_array(targets, abilityClone:GetNumTargets(casterToken))
        if #targets > 0 then
            return {targets = targets}
        end
    end,
}

MonsterAI:RegisterPrompt{
    prompts = {"Chimera:Dragon's Eruption - No Malice"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local plan = FindBestCubePlan(casterToken, abilityClone, EnemyTokens(casterToken))
        if plan ~= nil and plan.numEnemies > 0 and plan.value > 0 then
            --The power roll only rolls against creatures, so answer with the cube
            --and everyone in it, not just the square it is aimed at.
            local area = BuildCubeArea(casterToken, abilityClone, plan.center)
            symbols.targetArea = area
            return {targets = TokensInArea(casterToken, abilityClone, area, {}), targetArea = area}
        end
    end,
}

--The shift inside Chorus of Destruction. Its free strikes come from the move
--itself (every enemy it passes within 1 of), so the answer is just where to end.
MonsterAI:RegisterPrompt{
    prompts = {"Chimera:Chorus Shift"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local plan = FindChorusDestination(ai, casterToken)
        if plan ~= nil then
            return {targets = {{loc = plan.loc}}}
        end
    end,
}

--------------------------------------------------------------------------------
-- Villain actions.
--------------------------------------------------------------------------------

MonsterAI:RegisterVillainAction{
    id = "Chimera: Overture of Destruction",
    monsters = chimeraMonster,
    abilities = {"Overture of Destruction "},
    description = "Use Overture of Destruction when one or more enemies are adjacent, with greater urgency for a crowd.",
    score = function(self, ai, token, ability, context)
        local enemies = #EnemiesWithin(token, ability:GetRange(token.properties), ability)
        if enemies > 0 then
            return {score = math.min(1, 0.55 + enemies*0.12), enemies = enemies}
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

MonsterAI:RegisterVillainAction{
    id = "Chimera: Fire Solo",
    monsters = chimeraMonster,
    abilities = {"Fire Solo "},
    description = "Use Fire Solo when Dragon's Eruption or Roar can catch useful enemy targets.",
    score = function(self, ai, token, ability, context)
        local eruption = FindAbility(token, "Dragon's Eruption")
        local plan = eruption ~= nil and FindBestCubePlan(token, eruption, ai.enemyTokens) or nil
        local roar = FindAbility(token, "Roar")
        local roarTargets = roar ~= nil and #EnemiesWithin(token, roar:GetRange(token.properties), roar) or 0
        local eruptionTargets = plan ~= nil and plan.numEnemies or 0
        if eruptionTargets > 0 or roarTargets > 0 then
            return {
                score = math.min(1, 0.5 + eruptionTargets*0.1 + roarTargets*0.08),
                center = plan ~= nil and plan.center or nil,
            }
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        --No planned answer: the Dragon's Eruption prompt handler aims the cube when
        --it comes up, and Roar hits everyone in its burst on its own.
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

MonsterAI:RegisterVillainAction{
    id = "Chimera: Chorus of Destruction",
    monsters = chimeraMonster,
    abilities = {"Chorus of Destruction "},
    description = "Use Chorus of Destruction while enemies remain, choosing a shift that passes through the fight and sets up its follow-up attacks.",
    score = function(self, ai, token, ability, context)
        local enemies = #ai.enemyTokens
        if enemies > 0 then
            local nearby = #EnemiesWithin(token, 5)
            return {score = math.min(1, 0.55 + nearby*0.1 + enemies*0.03)}
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local plan = FindChorusDestination(ai, token)
        if plan ~= nil then
            --Named: Roar's prompt comes first and must not take the shift's square.
            ai:SetTargetsForExpectedPrompt{
                casterid = token.charid,
                abilityName = "Chorus Shift",
                targets = {{loc = plan.loc}},
                sleep = movementPause,
            }
        end
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}
