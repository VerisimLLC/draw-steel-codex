local mod = dmhub.GetModLoading()

--Wraps a speech line that is said to the heroes, so it is spoken in a language
--they share (see "Speech audiences" in MonsterAI.lua).
local H = MonsterAI.ToHeroes

MonsterAI:RegisterTactic{
    id = "Goblin Sniper: Hold Position",
    monsters = {"Goblin Sniper"},
    description = "Snipers shoot without moving whenever possible, spreading fire among targets reachable from their current positions.",
    score = function(self, token, tokenLoc, enemy, ability)
        if MonsterAI.AIMonsterType(token.properties) ~= "Goblin Sniper"
            or ability.name ~= "Bow" then
            return
        end

        -- Target evaluation temporarily relocates the token. The zero-cost
        -- squad path still identifies its actual position before that probe.
        for _,member in ipairs(self.squadMembers) do
            if member.token.charid == token.charid then
                for _,path in pairs(member.paths or {}) do
                    if path.cost == 0 and path.loc.str == tokenLoc.str then
                        -- Outweigh movement bonuses and the 10000 repeat-target
                        -- penalty; stationary targets still use normal squad rules.
                        return 100000
                    end
                end
                return
            end
        end
    end,
}

--------------------------------------------------------------------------------
-- Start-of-turn Goblin Malice abilities.
--------------------------------------------------------------------------------

local maliceAbilityPause = 0.9
local speechPause = 0.45
local goblinModeEffectId = "5646898c-0c0e-4973-823e-13172eaaaba2"
local goblinModeSpeedBonus = 2

-- Tiny Stabs is worth 5 Malice from this many stabs, and a must-do from the
-- upper count on.
local tinyStabsMinimumStabs = 3
local tinyStabsMustDoStabs = 5

-- The caster shouts one of these as the Malice ability goes off.
local goblinMaliceSpeech = {
    ["Swamp Stink"] = {
        H"Smell that? That's winning!",
        H"Hold your breath, tall-folk!",
    },
    ["Goblin Mode"] = {
        "GOBLIN MODE!",
        "Faster, you lot!",
    },
}

local function Speak(ai, token, abilityName)
    local lines = goblinMaliceSpeech[abilityName]
    if lines ~= nil then
        ai:Speech(token, lines)
        ai.Sleep(speechPause)
    end
end

-- Swamp Stink is used at most once per encounter. Keyed by initiative queue
-- guid; local memory only, so like the framework's own Malice history it
-- forgets on a Lua reload and does not see casts the Director made by hand.
local g_swampStinkUsedByEncounter = {}

local function LiveCreature(token)
    return token ~= nil and token.valid and not token.isObject
        and token.properties ~= nil and not token.properties:IsDead()
end

local function HasOngoingEffect(token, effectid)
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

local function HasAuraFromAbility(abilityid)
    for _,token in ipairs(dmhub.allTokens) do
        if token.valid and token.properties ~= nil then
            for _,aura in ipairs(token.properties:try_get("auras", {})) do
                if aura:try_get("sourceAbilityId") == abilityid then
                    return true
                end
            end
        end
    end
    return false
end

local function HasGoblinKeyword(token)
    local keywords = nil
    pcall(function()
        keywords = token.properties:Keywords()
    end)
    if type(keywords) ~= "table" then
        return false
    end
    for name,value in pairs(keywords) do
        if value and string.lower(tostring(name)) == "goblin" then
            return true
        end
    end
    return false
end

--------------------------------------------------------------------------------
-- Too small for traps.
--------------------------------------------------------------------------------

-- Traps calibrated for Medium creatures (the Snare Trap's "Size >= 3") never
-- spring under a goblin. Players who push one onto a trap read that as a bug,
-- so the goblin crows about it instead, to the heroes so they can read it.
local goblinTrapSpeech = {
    H"Ha! Traps are people-size, not goblin-size!",
    H"Goblins too small for traps!",
}

-- Size 3 is 1M, the size a trap's pressure plate is calibrated for.
local mediumSizeNumber = 3

-- Do the players know where this trap is? Either they can see the object, or
-- a player-visible markup zone marks its square (EotW's Reveal Traps and
-- Tactical Preparation mark traps that way).
local function TrapKnownToPlayers(trapToken)
    if not trapToken.objectInvisibleToPlayers then
        return true
    end
    local loc = trapToken.loc
    local map = game.currentMap
    for _,floor in ipairs(map ~= nil and map.floors or {}) do
        local zones, floorIndex = nil, nil
        pcall(function()
            zones = floor.markupZones
            floorIndex = floor.floorIndex
        end)
        if zones ~= nil and floorIndex == loc.floor then
            for _,record in pairs(zones) do
                if type(record) == "table" and record.category == nil and record.playerVisible == true then
                    for _,l in ipairs(record.locs or {}) do
                        if math.floor(l.x) == loc.x and math.floor(l.y) == loc.y then
                            return true
                        end
                    end
                end
            end
        end
    end
    return false
end

-- The engine dispatches "pressureplateignored" on a creature a pressure plate's
-- filter turned away, on the client that moved it, with args.forced true when
-- something else moved it there. A goblin walking over a trap by itself says
-- nothing, and neither does one on a trap the players have not found.
local function OnPressurePlateIgnored(goblin, args)
    -- DispatchEvent re-sends every event to all other creatures with
    -- args.subject set to the original one; only that original counts.
    if args == nil or args.subject ~= nil or args.forced ~= true or args.trap == nil then
        return
    end
    local token = dmhub.LookupToken(goblin)
    local trapToken = dmhub.LookupToken(args.trap)
    if token == nil or trapToken == nil or not HasGoblinKeyword(token) then
        return
    end
    -- A goblin of Medium size or bigger was turned away for some other
    -- reason (flying over it, say), not for being too small.
    if goblin:GetCalculatedCreatureSizeAsNumber() >= mediumSizeNumber then
        return
    end
    if not TrapKnownToPlayers(trapToken) then
        return
    end
    MonsterAI:SpeakNow(token, goblinTrapSpeech)
end

-- Chained like every other DispatchEvent wrapper.
local g_baseDispatchEvent = creature.DispatchEvent
function creature:DispatchEvent(eventName, args)
    if eventName == "pressureplateignored" then
        local ok, err = pcall(OnPressurePlateIgnored, self, args)
        if not ok then
            printf("Goblin AI: trap speech failed: %s", tostring(err))
        end
    end
    return g_baseDispatchEvent(self, eventName, args)
end

-- Casts a targetType "map" group ability. With no target list it hits every
-- creature the ability's filter accepts; pass targetTokens to narrow that.
local function ExecuteMapAbility(ai, caster, ability, targetTokens)
    local area = dmhub.CalculateShape{
        shape = "map",
        token = caster,
    }
    local symbols = {targetArea = area}
    local targets = {}
    if targetTokens ~= nil then
        for _,target in ipairs(targetTokens) do
            if LiveCreature(target) then
                targets[#targets+1] = {token = target}
            end
        end
    else
        for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
            if target.valid and ability:TargetPassesFilter(caster, target, symbols) then
                targets[#targets+1] = {token = target}
            end
        end
    end

    ai:ExecuteAbility(caster, DeepCopy(ability), targets, {
        sleep = maliceAbilityPause,
        symbols = symbols,
        targetArea = area,
    })
end

-- The strikes this creature could use on its turn, each with its range and the
-- enemies it may legally target.
local function StrikeOptions(ai, actor)
    local result = {}
    for _,ability in ipairs(actor.properties:GetActivatedAbilities()) do
        if ability:HasKeyword("Strike") and ability.categorization ~= "Triggered Action"
            and ability.categorization ~= "Malice" and ability:CanAfford(actor) then
            local enemies = {}
            for _,enemy in ipairs(ai.enemyTokens) do
                if LiveCreature(enemy) and ability:TargetPassesFilter(actor, enemy, {}) then
                    enemies[#enemies+1] = enemy
                end
            end
            if #enemies > 0 then
                result[#result+1] = {
                    range = ability:GetRange(actor.properties),
                    enemies = enemies,
                }
            end
        end
    end
    return result
end

-- True when a location in paths (other than those in skip) lets one of the
-- strikes reach an enemy it can see. Charges are just movement plus a strike,
-- so ordinary pathing already covers them.
local function CanStrikeFromPaths(ai, actor, strikes, paths, skip)
    local pierceWalls = actor.properties:GetPierceWalls()
    for key,info in pairs(paths) do
        if skip == nil or skip[key] == nil then
            local found = false
            ai:ExecuteWithTheoreticalMovementLoc(actor, info.loc, function()
                for _,strike in ipairs(strikes) do
                    for _,enemy in ipairs(strike.enemies) do
                        if MonsterAI.TargetDistance(actor, enemy) <= strike.range
                            and actor:GetLineOfSight(enemy, pierceWalls) > 0 then
                            found = true
                            return
                        end
                    end
                end
            end)
            if found then
                return true
            end
        end
    end
    return false
end

-- True when this acting creature cannot strike an enemy this turn with its
-- current speed but could with Goblin Mode's +2.
local function NeedsGoblinModeToReach(ai, goblinMode, caster, actor)
    local mover = ai:GetMovementToken(actor)
    if not LiveCreature(mover) or not goblinMode:TargetPassesFilter(caster, mover, {})
        or HasOngoingEffect(mover, goblinModeEffectId) then
        return false
    end

    local speed = mover.properties:CurrentMovementSpeed() or 0
    if speed <= 0 then
        return false
    end

    local strikes = StrikeOptions(ai, actor)
    if #strikes == 0 then
        return false
    end

    local basePaths = ai:CalculateMovementPaths(actor, speed*10)
    if CanStrikeFromPaths(ai, actor, strikes, basePaths) then
        return false
    end

    local boostedPaths = ai:CalculateMovementPaths(actor, (speed + goblinModeSpeedBonus)*10)
    return CanStrikeFromPaths(ai, actor, strikes, boostedPaths, basePaths)
end

MonsterAI:RegisterMaliceAbility{
    id = "Goblin Malice: Swamp Stink",
    monsterGroups = {"Goblin"},
    abilities = {"Swamp Stink"},
    description = "Spend 7 Malice on Swamp Stink the first time the goblins can afford it in an encounter.",
    score = function(self, ai, token, ability, context)
        local queue = context.initiativeQueue
        if queue ~= nil and g_swampStinkUsedByEncounter[queue.guid] then
            return nil, "Swamp Stink was already used this encounter"
        end
        if HasAuraFromAbility(ability:try_get("guid")) then
            return nil, "Swamp Stink mist is already on the map"
        end

        local enemies = 0
        for _,enemy in ipairs(context.enemyTokens or {}) do
            if LiveCreature(enemy) and ability:TargetPassesFilter(token, enemy, {}) then
                enemies = enemies + 1
            end
        end
        if enemies == 0 then
            return nil, "no non-goblin enemies to affect"
        end

        -- Only one Malice ability is used per turn. This outranks Goblin Mode,
        -- but yields to a must-do Tiny Stabs, whose adjacency may not last,
        -- while Swamp Stink can wait a turn.
        return {score = 0.98, enemies = enemies}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        Speak(ai, token, "Swamp Stink")
        ExecuteMapAbility(ai, token, ability)
        local queue = context.initiativeQueue
        if queue ~= nil then
            g_swampStinkUsedByEncounter[queue.guid] = true
        end
    end,
}

MonsterAI:RegisterMaliceAbility{
    id = "Goblin Malice: Goblin Mode",
    monsterGroups = {"Goblin"},
    abilities = {"Goblin Mode"},
    description = "Spend 3 Malice on Goblin Mode when an acting goblin can only reach an enemy to strike with the +2 speed.",
    score = function(self, ai, token, ability, context)
        local needing = 0
        for _,actor in ipairs(context.actingTokens or {}) do
            if LiveCreature(actor) and NeedsGoblinModeToReach(ai, ability, token, actor) then
                needing = needing + 1
            end
        end

        if needing == 0 then
            return nil, "no acting goblin needs +2 speed to reach an enemy"
        end

        return {
            score = math.min(0.95, 0.75 + needing*0.05),
            needing = needing,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        Speak(ai, token, "Goblin Mode")
        ExecuteMapAbility(ai, token, ability)
    end,
}

MonsterAI:RegisterMaliceAbility{
    id = "Goblin Malice: Tiny Stabs",
    monsterGroups = {"Goblin"},
    abilities = {"Tiny Stabs"},
    description = "Spend 5 Malice on Tiny Stabs when goblins adjacent to enemies add up to at least 3 stabs; 5 or more is a must-do.",
    score = function(self, ai, token, ability, context)
        -- Each enemy takes 1 damage per goblin adjacent to it, so one goblin
        -- next to two enemies is two stabs.
        local goblins = {}
        for _,ally in ipairs(context.allyTokens or {}) do
            if LiveCreature(ally) and HasGoblinKeyword(ally) then
                goblins[#goblins+1] = ally
            end
        end

        local stabs = 0
        local targets = {}
        for _,enemy in ipairs(context.enemyTokens or {}) do
            if LiveCreature(enemy) then
                local enemyStabs = 0
                for _,goblin in ipairs(goblins) do
                    if MonsterAI.TargetDistance(goblin, enemy) <= 1 then
                        enemyStabs = enemyStabs + 1
                    end
                end
                if enemyStabs > 0 then
                    stabs = stabs + enemyStabs
                    targets[#targets+1] = enemy
                end
            end
        end

        if stabs < tinyStabsMinimumStabs then
            return nil, string.format("only %d stabs; needs %d", stabs, tinyStabsMinimumStabs)
        end

        -- 3 stabs just clears the 0.65 threshold; the must-do count scores 1.
        local steps = tinyStabsMustDoStabs - tinyStabsMinimumStabs
        local progress = math.min(1, (stabs - tinyStabsMinimumStabs)/steps)
        return {
            score = 0.7 + progress*0.3,
            stabs = stabs,
            targets = targets,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        -- Only enemies who will actually be stabbed, so the log is not full
        -- of zero-damage rolls against creatures with no goblin beside them.
        ExecuteMapAbility(ai, token, ability, scoringInfo.targets)
    end,
}

--------------------------------------------------------------------------------
-- Goblin Stinker: Swamp Gas.
--
-- The haze is difficult terrain for non-goblins and deals 2 poison per square
-- moved inside it, forced movement included. The stinker places it to trap
-- as many enemies as it can and to sit across the routes they would take to
-- reach the stinker. It scores above Toxic Winds, so it goes first and the
-- winds can then slide enemies through the haze.
--------------------------------------------------------------------------------

local swampGasCaughtValue = 4      -- per enemy standing in the haze
-- Closeness bonus: proximityValue per square the cube's centre is inside
-- proximityRange of the nearest free enemy (up to +3 at distance 0).
local swampGasProximityValue = 0.5
local swampGasProximityRange = 6
local swampGasPathSquareValue = 1  -- per haze square between an enemy and the stinker
local swampGasAllyPenalty = 2      -- per non-goblin ally caught in it
local swampGasOverlapPenalty = 1   -- per square already under another stinker's haze
local swampGasPause = 0.6
-- Candidates are first ranked on a cheap square-grid estimate; only this many
-- of the best are checked against the real cube shape and line of effect.
local swampGasCandidatesToVerify = 8

local goblinStinkerSpeech = {
    H"Breathe deep, tall-folk!",
    "Smells like home!",
    H"Mind your step. Heh.",
}

local function SquareKey(x, y)
    return string.format("%d,%d", x, y)
end

-- Draw Steel counts diagonal steps as 1, so distance is the larger axis gap.
local function GridDistance(ax, ay, bx, by)
    return math.max(math.abs(ax - bx), math.abs(ay - by))
end

local function OffsetLoc(loc, dx, dy)
    local result = loc
    for _=1,math.abs(dx) do
        if dx > 0 then
            result = result.east
        else
            result = result.west
        end
    end
    for _=1,math.abs(dy) do
        if dy > 0 then
            result = result.north
        else
            result = result.south
        end
    end
    return result
end

-- The haze only affects creatures without the Goblin keyword.
local function CreaturesTheHazeAffects(tokens)
    local result = {}
    for _,other in ipairs(tokens or {}) do
        if LiveCreature(other) and not HasGoblinKeyword(other) then
            result[#result+1] = other
        end
    end
    return result
end

-- Every square on some shortest route from an enemy to the stinker, not
-- counting the squares the enemy or the stinker stand on: the squares the
-- enemy could cross on its way to the stinker.
local function SquaresBetweenEnemiesAndStinker(token, enemies)
    local result = {}
    local stinkerSquares = {}
    for _,loc in ipairs(token.locsOccupying) do
        stinkerSquares[SquareKey(loc.x, loc.y)] = true
    end

    local tx, ty = token.loc.x, token.loc.y
    for _,enemy in ipairs(enemies) do
        local ownSquares = {}
        for _,loc in ipairs(enemy.locsOccupying) do
            ownSquares[SquareKey(loc.x, loc.y)] = true
        end

        local ex, ey = enemy.loc.x, enemy.loc.y
        local distance = GridDistance(ex, ey, tx, ty)
        for x=math.min(ex, tx),math.max(ex, tx) do
            for y=math.min(ey, ty),math.max(ey, ty) do
                local key = SquareKey(x, y)
                if not ownSquares[key] and not stinkerSquares[key]
                    and GridDistance(ex, ey, x, y) + GridDistance(x, y, tx, ty) == distance then
                    result[key] = true
                end
            end
        end
    end
    return result
end

-- Value of a haze over the given squares (a list of {x, y}). The square maps
-- go from SquareKey to the charid of the creature standing there; covered
-- holds squares already under another stinker's haze. A covered square earns
-- no route credit and costs the overlap penalty, so clouds spread out.
local function ScoreSwampGasSquares(squares, betweenSquares, enemySquares, allySquares, covered)
    local pathSquares = 0
    local overlap = 0
    local caught = {}
    local allies = {}
    for _,square in ipairs(squares) do
        local key = SquareKey(square.x, square.y)
        if covered[key] then
            overlap = overlap + 1
        elseif betweenSquares[key] then
            pathSquares = pathSquares + 1
        end
        if enemySquares[key] ~= nil then
            caught[enemySquares[key]] = true
        end
        if allySquares[key] ~= nil then
            allies[allySquares[key]] = true
        end
    end

    local numCaught = 0
    for _ in pairs(caught) do
        numCaught = numCaught + 1
    end
    local numAllies = 0
    for _ in pairs(allies) do
        numAllies = numAllies + 1
    end

    return {
        score = numCaught*swampGasCaughtValue + pathSquares*swampGasPathSquareValue
            - numAllies*swampGasAllyPenalty - overlap*swampGasOverlapPenalty,
        caught = numCaught,
        pathSquares = pathSquares,
        allies = numAllies,
        overlap = overlap,
    }
end

local function BuildSwampGasArea(token, ability, center)
    return dmhub.CalculateShape{
        shape = "cube",
        targetPoint = token:PosAtLoc(center),
        token = token,
        range = ability:GetRange(token.properties),
        radius = ability:GetRadius(token.properties),
        checklos = false,
        altitude = center.withGroundAltitude.altitude * dmhub.unitsPerSquare,
    }
end

local function SquaresOf(tokens)
    local result = {}
    for _,other in ipairs(tokens) do
        for _,loc in ipairs(other.locsOccupying) do
            result[SquareKey(loc.x, loc.y)] = other.charid
        end
    end
    return result
end

-- Squares already under another stinker's haze. A placed haze is stored in its
-- caster's auras list with the cube it covers. The stinker's own earlier haze
-- is ignored: by the rules it has expired at the start of this turn.
local function SquaresUnderOtherSwampGas(token, ability)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if other.valid and other.properties ~= nil and other.charid ~= token.charid then
            for _,aura in ipairs(other.properties:try_get("auras", {})) do
                if aura:try_get("name") == ability.name
                    or aura:try_get("sourceAbilityId") == ability:try_get("guid") then
                    local area = aura:GetArea()
                    for _,loc in ipairs(area ~= nil and area.locations or {}) do
                        result[SquareKey(loc.x, loc.y)] = true
                    end
                end
            end
        end
    end
    return result
end

local function SwampGasProximityBonus(cx, cy, enemies)
    local nearest = nil
    for _,enemy in ipairs(enemies) do
        local d = GridDistance(cx, cy, enemy.loc.x, enemy.loc.y)
        if nearest == nil or d < nearest then
            nearest = d
        end
    end
    if nearest == nil then
        return 0
    end
    return math.max(0, swampGasProximityRange - nearest)*swampGasProximityValue
end

local function FindSwampGasPlan(ai, token, ability)
    local covered = SquaresUnderOtherSwampGas(token, ability)

    -- Enemies already in another stinker's haze are trapped; they are not
    -- worth a second cloud.
    local enemies = {}
    for _,enemy in ipairs(CreaturesTheHazeAffects(ai.enemyTokens)) do
        local inHaze = false
        for _,loc in ipairs(enemy.locsOccupying) do
            if covered[SquareKey(loc.x, loc.y)] then
                inHaze = true
            end
        end
        if not inHaze then
            enemies[#enemies+1] = enemy
        end
    end
    if #enemies == 0 then
        return nil, "no non-goblin enemies outside existing Swamp Gas"
    end
    local enemySquares = SquaresOf(enemies)
    local allySquares = SquaresOf(CreaturesTheHazeAffects(ai.allyTokens))
    local betweenSquares = SquaresBetweenEnemiesAndStinker(token, enemies)

    -- Estimate every cube centre in range on the square grid. A 3 cube
    -- reaches one square out from its centre.
    local range = ability:GetRange(token.properties)
    local reach = math.floor(ability:GetRadius(token.properties)/2)
    local ox, oy = token.loc.x, token.loc.y
    local candidates = {}
    for dx=-range,range do
        for dy=-range,range do
            local squares = {}
            for sx=-reach,reach do
                for sy=-reach,reach do
                    squares[#squares+1] = {x = ox + dx + sx, y = oy + dy + sy}
                end
            end
            local estimate = ScoreSwampGasSquares(squares, betweenSquares, enemySquares, allySquares, covered)
            estimate.proximity = SwampGasProximityBonus(ox + dx, oy + dy, enemies)
            estimate.score = estimate.score + estimate.proximity
            if estimate.score > 0 then
                estimate.dx = dx
                estimate.dy = dy
                candidates[#candidates+1] = estimate
            end
        end
    end
    if #candidates == 0 then
        return nil, "no placement traps an enemy or covers a route to the stinker enough to outweigh overlap"
    end
    table.sort(candidates, function(a, b)
        return a.score > b.score
    end)

    -- Re-score the best estimates on the real shape, which also checks the
    -- centre is on the map, in range and in line of effect.
    local pierceWalls = token.properties:GetPierceWalls()
    local best = nil
    local verified = 0
    for _,candidate in ipairs(candidates) do
        if verified >= swampGasCandidatesToVerify then
            break
        end
        local center = OffsetLoc(token.loc, candidate.dx, candidate.dy)
        if center.valid and center.isOnMap and token:Distance(center) <= range
            and MonsterAI.HasLineOfEffectToSquare(token, center, pierceWalls) then
            verified = verified + 1
            local area = BuildSwampGasArea(token, ability, center)
            local squares = {}
            for _,loc in ipairs(area.locations or {}) do
                squares[#squares+1] = {x = loc.x, y = loc.y}
            end
            local actual = ScoreSwampGasSquares(squares, betweenSquares, enemySquares, allySquares, covered)
            actual.proximity = candidate.proximity
            actual.score = actual.score + actual.proximity
            if actual.score > 0 and (best == nil or actual.score > best.score) then
                actual.center = center
                best = actual
            end
        end
    end

    if best == nil then
        return nil, "no worthwhile placement is in range and line of effect"
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Goblin Stinker: Swamp Gas",
    category = "Maneuvers",
    monsters = {"Goblin Stinker"},
    abilities = {"Swamp Gas"},
    description = "Maneuver: place the haze to catch enemies (+4 each), close to enemies (up to +3), and over squares between enemies and the stinker (+1 each). Scores above Toxic Winds so the winds can slide enemies through it.",
    score = function(self, ai, token, ability)
        return FindSwampGasPlan(ai, token, ability)
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:Speech(token, goblinStinkerSpeech)
        ai.Sleep(speechPause)

        local area = BuildSwampGasArea(token, ability, scoringInfo.center)
        ai:ExecuteAbility(token, DeepCopy(ability), {}, {
            sleep = swampGasPause,
            symbols = {targetArea = area},
            targetArea = area,
        })
    end,
}

--------------------------------------------------------------------------------
-- Goblin Underboss: Swordplay and Get Reckless!
--
-- Swordplay lets one ally adjacent to the target make a free strike against it
-- (the generic "Adjacent Enemy Free Strike Me" prompt handler picks the ally),
-- so the underboss prefers a target that already has an ally beside it.
-- Get Reckless! gives every ally within 5 an edge on strikes until the
-- underboss's next turn, and without Malice gives strikes against them an
-- edge too. It is cast when enough allies in the burst will strike before then.
--------------------------------------------------------------------------------

local underbossMovementPause = 0.5
local underbossAbilityPause = 0.6

-- Handwritten signature moves conventionally score 1.
local swordplayScore = 1
-- The granted free strike is worth more than an edge (0.1 each) or the
-- stamina lean (up to 0.2), so a target with an ally beside it wins.
local swordplayAllyBesideBonus = 0.3

-- What one ally in the burst is worth: it strikes later this round, or it
-- already acted and may act again before the underboss's next turn.
local recklessActsLaterValue = 1
local recklessActedValue = 0.5
-- An ally counts as striking when an enemy is within its speed plus this.
local recklessReachSlack = 2
-- Without Malice, each target near an enemy is easier to hit; this much comes
-- off its value. Within this distance of an enemy counts as near.
local recklessExposedPenalty = 0.35
local recklessExposedDistance = 2
-- Spend the 2 Malice to drop that drawback only while Goblin Mode (3) stays
-- affordable afterwards.
local recklessMaliceCost = 2
local recklessMaliceReserve = 3
-- Below this total value it is not worth the maneuver. At the "first" value it
-- outscores Swordplay, so the underboss shouts it before striking.
local recklessMinimumValue = 1
local recklessFirstValue = 2
local recklessMovementCostPenalty = 0.001
local edgeOnStrikesEffectId = "44f31caa-771c-4cf2-a6bb-b3baf82b7cfb"

local underbossRecklessSpeech = {
    "Get reckless!",
    "Stab first, think never!",
    "All in, you lot!",
}

-- True when a live ally other than the underboss stands next to the target and
-- has a melee free strike to answer Swordplay with.
local function AllyBesideTarget(underboss, target)
    for _,ally in ipairs(dmhub.allTokens) do
        if LiveCreature(ally) and not ally.playerControlled
            and ally.charid ~= underboss.charid
            and dmhub.TokensAreFriendly(underboss, ally)
            and MonsterAI.TargetDistance(ally, target) <= 1 then
            for _,ability in ipairs(ally.properties:GetActivatedAbilities()) do
                if ability.name == "Melee Free Strike" then
                    return true
                end
            end
        end
    end
    return false
end

local function SwordplayTargetScore(underboss, target, edges)
    if target.isObject or target.properties == nil then
        return 0.1
    end
    local score = 1 + (edges or 0)*0.1 + MonsterAI.TargetStaminaBias(target)
    if AllyBesideTarget(underboss, target) then
        score = score + swordplayAllyBesideBonus
    end
    return score
end

local function FindSwordplayLoc(ai, token, ability)
    return ai:FindBestMoveToUseStrike(token, ability, function(target, edges)
        return SwordplayTargetScore(token, target, edges)
    end)
end

MonsterAI:RegisterMove{
    id = "Goblin Underboss: Swordplay",
    monsters = {"Goblin Underboss"},
    abilities = {"Swordplay"},
    description = "Strike with Swordplay, preferring a target with an ally beside it so that ally gets the free strike.",
    score = function(self, ai, token, ability)
        local loc = FindSwordplayLoc(ai, token, ability)
        if loc == nil then
            return nil, "no reachable square lets Swordplay reach an enemy"
        end
        return {score = swordplayScore, loc = loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        if not ai:MovementTokenIsAtLoc(token, scoringInfo.loc) then
            ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        end
        ai.Sleep(underbossMovementPause)

        local targets = ai:FindValidTargetsOfStrike(token, ability, scoringInfo.loc)
        table.sort(targets, function(a, b)
            return SwordplayTargetScore(token, a.token, a.edges) > SwordplayTargetScore(token, b.token, b.edges)
        end)
        ai:ExecuteAbility(token, ability, targets)
    end,
}

-- How much one creature in the burst gains from Get Reckless!, before the
-- drawback: nothing unless it will strike before the underboss's next turn.
local function RecklessStrikeValue(ai, underboss, ally, queue)
    if HasOngoingEffect(ally, edgeOnStrikesEffectId) then
        return 0
    end
    local speed = ally.properties:CurrentMovementSpeed() or 0
    local inReach = false
    for _,enemy in ipairs(ai.enemyTokens) do
        if LiveCreature(enemy)
            and MonsterAI.TargetDistance(ally, enemy) <= speed + recklessReachSlack then
            inReach = true
            break
        end
    end
    if not inReach then
        return 0
    end

    if queue == nil or queue.hidden then
        return recklessActsLaterValue
    end
    local allyid = InitiativeQueue.GetInitiativeId(ally)
    -- Creatures sharing the underboss's initiative entry act this same turn.
    if allyid ~= nil and allyid == InitiativeQueue.GetInitiativeId(underboss) then
        return recklessActsLaterValue
    end
    local entry = allyid ~= nil and queue.entries[allyid] or nil
    if entry == nil then
        return 0
    end
    if entry.round <= queue.round then
        return recklessActsLaterValue
    end
    return recklessActedValue
end

local function NearAnEnemy(ai, creature)
    for _,enemy in ipairs(ai.enemyTokens) do
        if LiveCreature(enemy)
            and MonsterAI.TargetDistance(creature, enemy) <= recklessExposedDistance then
            return true
        end
    end
    return false
end

-- The burst's value if the underboss casts it from loc in this mode.
local function ScoreRecklessFrom(ai, token, ability, loc, mode, queue)
    local value = 0
    local targets = 0
    local range = ability:GetRange(token.properties)
    local symbols = {mode = mode}
    ai:ExecuteWithTheoreticalMovementLoc(token, loc, function()
        for _,ally in ipairs(dmhub.allTokens) do
            if LiveCreature(ally) and ally.charid ~= token.charid
                and MonsterAI.TargetDistance(ally, token) <= range
                and ability:TargetPassesFilter(token, ally, symbols) then
                targets = targets + 1
                value = value + RecklessStrikeValue(ai, token, ally, queue)
                if mode == 1 and NearAnEnemy(ai, ally) then
                    value = value - recklessExposedPenalty
                end
            end
        end
    end)
    return value, targets
end

local function FindRecklessPlan(ai, token, ability)
    local mode = 1
    if CharacterResource.GetMalice() >= recklessMaliceCost + recklessMaliceReserve
        and ability:ModeAvailableForTarget(token, nil, 2) then
        mode = 2
    end

    -- Cast where it stands, or from the square Swordplay will strike from, so
    -- the shout never costs the strike. Once Swordplay is spent, anywhere it
    -- can still reach is fine.
    local candidates = {{loc = token.loc, cost = 0}}
    local swordplay = nil
    for _,candidate in ipairs(token.properties:GetActivatedAbilities()) do
        if candidate.name == "Swordplay" then
            swordplay = candidate
        end
    end
    if swordplay ~= nil and swordplay:CanAfford(token) then
        local loc = FindSwordplayLoc(ai, token, swordplay)
        if loc ~= nil then
            candidates[#candidates+1] = {loc = loc, cost = 0}
        end
    else
        for _,info in pairs(ai.paths or {}) do
            candidates[#candidates+1] = {loc = info.loc, cost = info.cost or 0}
        end
    end

    local queue = dmhub.initiativeQueue
    local best = nil
    for _,candidate in ipairs(candidates) do
        local value, targets = ScoreRecklessFrom(ai, token, ability, candidate.loc, mode, queue)
        value = value - candidate.cost*recklessMovementCostPenalty
        if best == nil or value > best.value then
            best = {value = value, targets = targets, loc = candidate.loc}
        end
    end

    if best == nil or best.value < recklessMinimumValue then
        return nil, string.format("too few allies in the burst will strike before the underboss's next turn (value %.2f, needs %d)",
            best ~= nil and best.value or 0, recklessMinimumValue)
    end

    local score = 0.5
    if best.value >= recklessFirstValue then
        score = 1.05 + math.min(0.15, (best.value - recklessFirstValue)*0.05)
    end
    return {
        score = score,
        loc = best.loc,
        mode = mode,
        value = best.value,
        targets = best.targets,
    }
end

MonsterAI:RegisterMove{
    id = "Goblin Underboss: Get Reckless!",
    category = "Maneuvers",
    monsters = {"Goblin Underboss"},
    abilities = {"Get Reckless!"},
    description = "Maneuver: give allies within 5 an edge when those who will strike before the underboss's next turn outweigh the edge it gives against them. Goes before Swordplay when it helps two or more; spends 2 Malice to drop the drawback when 5 or more is banked.",
    score = function(self, ai, token, ability)
        return FindRecklessPlan(ai, token, ability)
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        if not ai:MovementTokenIsAtLoc(token, scoringInfo.loc) then
            ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
            ai.Sleep(underbossMovementPause)
        end
        ai:Speech(token, underbossRecklessSpeech)
        ai.Sleep(speechPause)
        ai:ExecuteAbility(token, ability, nil, {
            sleep = underbossAbilityPause,
            symbols = {mode = scoringInfo.mode},
        })
    end,
}

--------------------------------------------------------------------------------
-- Goblin Monarch villain actions, Handaxe and Meat Shield, Get in Here!, War
-- Spider's Trample and Worg's Sprint. Kept in one block so its locals do not count
-- toward the file's local limit.
--------------------------------------------------------------------------------

do
    local monarchPause = 0.6
    local monarchMovementPause = 0.5

    local function InCombat(token)
        local queue = dmhub.initiativeQueue
        if queue == nil or queue.hidden then
            return true
        end
        local initiativeid = InitiativeQueue.GetInitiativeId(token)
        return initiativeid ~= nil and queue.entries[initiativeid] ~= nil
    end

    -- Live creatures hostile to this one, read from the map so it also works out of turn.
    local function Hostiles(token)
        local result = {}
        for _,other in ipairs(dmhub.allTokens) do
            if LiveCreature(other) and not other:IsFriend(token) and InCombat(other) then
                result[#result+1] = other
            end
        end
        return result
    end

    local function CanSeeTarget(token, target)
        return token:GetLineOfSight(target, token.properties:GetPierceWalls()) > 0
    end

    local function TargetValue(target)
        return 1 + MonsterAI.TargetStaminaBias(target)
    end

    local function LocKey(loc)
        return loc.xyfloorOnly.str
    end

    local function LandingIsFree(token, loc, reserved)
        if loc == nil or not loc.valid then
            return false
        end
        for _,occupied in ipairs(token:LocsOccupyingWhenAt(loc)) do
            if reserved ~= nil and reserved[LocKey(occupied)] then
                return false
            end
            for _,other in ipairs(dmhub.GetTokensAtLoc(occupied) or {}) do
                if other.valid and other.charid ~= token.charid and not other.isObject then
                    return false
                end
            end
        end
        return true
    end

    -- A size 1 square no creature stands on.
    local function SquareIsFree(loc, reserved)
        if loc == nil or not loc.valid or not loc.isOnMap then
            return false
        end
        if reserved ~= nil and reserved[LocKey(loc)] then
            return false
        end
        for _,other in ipairs(dmhub.GetTokensAtLoc(loc) or {}) do
            if other.valid and not other.isObject then
                return false
            end
        end
        return true
    end

    -- The squares touching a creature's footprint.
    local function SquaresAround(token)
        local result = {}
        local seen = {}
        for _,loc in ipairs(token.locsOccupying) do
            seen[LocKey(loc)] = true
        end
        for _,loc in ipairs(token.locsOccupying) do
            for dx=-1,1 do
                for dy=-1,1 do
                    local candidate = OffsetLoc(loc, dx, dy)
                    if candidate.valid and not seen[LocKey(candidate)] then
                        seen[LocKey(candidate)] = true
                        result[#result+1] = candidate
                    end
                end
            end
        end
        return result
    end

    -- Runs fn while the AI also answers prompts for each of these creatures.
    local function WithControlOf(ai, tokens, fn)
        local controls = {}
        for _,tok in ipairs(tokens) do
            if LiveCreature(tok) then
                controls[#controls+1] = {token = tok, info = ai:BeginTokenControl(tok)}
            end
        end
        local ok, err = ai:RunYieldingFunction(fn)
        for _,control in ipairs(controls) do
            pcall(function()
                ai:EndTokenControl(control.token, control.info)
            end)
        end
        if not ok then
            error(err)
        end
    end

    -- Chains a prompt handler in front of whatever is registered under name,
    -- once. The handler returns nil to pass the prompt on.
    local function InstallChainedPrompt(name, marker, handler)
        local existing = MonsterAI.prompts[name]
        if existing ~= nil and existing[marker] then
            return
        end
        local args = {
            id = existing ~= nil and existing.id or marker,
            prompts = {name},
            handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
                local result = handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
                if result == nil and existing ~= nil then
                    return existing.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
                end
                return result
            end,
        }
        args[marker] = true
        MonsterAI:RegisterPrompt(args)
    end

    -- The prompts a villain action raises for its allies may name the monarch,
    -- the ally or the target as invoker, so the handler goes under every one
    -- of those names and the plain name too.
    local function InstallOrderPrompts(promptName, marker, handler, tokens)
        InstallChainedPrompt(promptName, marker, handler)
        for _,tok in ipairs(tokens) do
            if tok ~= nil and tok.properties ~= nil then
                for _,monsterType in ipairs(MonsterAI.AIMonsterTypes(tok.properties)) do
                    if monsterType ~= "" then
                        InstallChainedPrompt(monsterType .. ":" .. promptName, marker, handler)
                    end
                end
            end
        end
    end

    -- The monarch's order in progress: {kind = "waiting" | "focus",
    -- participants = {charid = true}, target = token}.
    local g_monarchOrder = nil

    -- Allies within the villain action's burst who are run by the AI.
    local function MonarchAllies(token, ability)
        local range = ability:GetRange(token.properties)
        local result = {}
        for _,ally in ipairs(dmhub.allTokens) do
            if LiveCreature(ally) and ally.charid ~= token.charid and ally:IsFriend(token)
                and not ally.playerControlled and InCombat(ally)
                and MonsterAI.TargetDistance(token, ally) <= range
                and ability:TargetPassesFilter(token, ally, {}) then
                result[#result+1] = ally
            end
        end
        return result
    end

    local function FreeStrikeReach(token)
        local reach = 0
        for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
            if ability.name == "Melee Free Strike" or ability.name == "Ranged Free Strike" then
                reach = math.max(reach, ability:GetRange(token.properties))
            end
        end
        return math.max(1, reach)
    end

    ----------------------------------------------------------------------------
    -- What Are You Waiting For?: each ally within 10 moves up to its speed or
    -- makes a free strike. An ally with an enemy in reach strikes; the rest move
    -- to where they can strike next turn (the generic relocation choice).
    ----------------------------------------------------------------------------

    local function WaitingChooserPrompt(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local order = g_monarchOrder
        if order == nil or order.kind ~= "waiting" or not order.participants[casterToken.charid] then
            return nil
        end
        local synthesized = abilityClone:SynthesizeAbilities(casterToken.properties) or {}
        local enemies = Hostiles(casterToken)
        local best = nil
        local moveSpeed = nil
        for _,ability in ipairs(synthesized) do
            if ability.name == "Move Speed" then
                moveSpeed = ability
            elseif ability.targetType == "target" then
                local range = ability:GetRange(casterToken.properties)
                for _,enemy in ipairs(enemies) do
                    if MonsterAI.TargetDistance(ability:GetRangeSource(casterToken), enemy) <= range
                        and CanSeeTarget(casterToken, enemy)
                        and ability:TargetPassesFilter(casterToken, enemy, symbols or {}) then
                        local value = TargetValue(enemy)
                        if best == nil or value > best.value then
                            best = {ability = ability, enemy = enemy, value = value}
                        end
                    end
                end
            end
        end
        if best ~= nil then
            return {abilityOverride = best.ability, targets = {{token = best.enemy}}}
        end
        if moveSpeed ~= nil then
            for _,behavior in ipairs(moveSpeed:try_get("behaviors", {})) do
                if behavior.typeName == "ActivatedAbilityRelocateCreatureBehavior" then
                    local loc = ai:BestRelocationSquare(casterToken, moveSpeed, behavior, symbols)
                    if loc ~= nil then
                        return {abilityOverride = moveSpeed, targets = {{loc = loc}}}
                    end
                    break
                end
            end
        end
        return {decline = true, reason = "no enemy in reach and nowhere better to move"}
    end

    -- How many allies would use the order: a free strike now, or a move that
    -- brings an enemy within free strike reach.
    local function WaitingValue(token, ability)
        local allies = MonarchAllies(token, ability)
        local strikers, movers = 0, 0
        for _,ally in ipairs(allies) do
            local reach = FreeStrikeReach(ally)
            local speed = ally.properties:CurrentMovementSpeed() or 0
            local nearest = nil
            for _,enemy in ipairs(Hostiles(ally)) do
                local distance = MonsterAI.TargetDistance(ally, enemy)
                if nearest == nil or distance < nearest then
                    nearest = distance
                end
            end
            if nearest ~= nil and nearest <= reach then
                strikers = strikers + 1
            elseif nearest ~= nil and nearest <= speed + reach then
                movers = movers + 1
            end
        end
        return allies, strikers + movers*0.5
    end

    MonsterAI:RegisterVillainAction{
        id = "Goblin Monarch: What Are You Waiting For?",
        monsters = {"Goblin Monarch"},
        abilities = {"What Are You Waiting For?"},
        description = "Allies within 10 free strike an enemy in reach or move toward one; better the more of them strike.",
        score = function(self, ai, token, ability, context)
            local _, value = WaitingValue(token, ability)
            if value < 1.5 then
                return nil, "too few allies would strike or close in"
            end
            return {score = math.min(0.95, 0.5 + value*0.1)}
        end,
        execute = function(self, ai, token, scoringInfo, ability, context)
            local allies = MonarchAllies(token, ability)
            local participants = {}
            local targets = {}
            local tokens = {token}
            for _,ally in ipairs(allies) do
                participants[ally.charid] = true
                targets[#targets+1] = {token = ally}
                tokens[#tokens+1] = ally
            end
            InstallOrderPrompts("Move Speed or Make Free Strike", "goblinMonarchOrder", WaitingChooserPrompt, tokens)
            g_monarchOrder = {kind = "waiting", participants = participants}
            local ok, err = pcall(WithControlOf, ai, allies, function()
                ai:ExecuteAbility(token, ability, targets, {sleep = monarchPause})
                ai:WaitForAbilityIdle(90)
            end)
            g_monarchOrder = nil
            if not ok then
                error(err)
            end
        end,
    }

    ----------------------------------------------------------------------------
    -- Focus Fire: each ally within 10 of one enemy moves up to its speed toward
    -- it. The enemy picked is the one the most allies can then reach.
    ----------------------------------------------------------------------------

    local focusFireRadius = 10

    local function FocusFireMovePrompt(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local order = g_monarchOrder
        if order == nil or order.kind ~= "focus" or not order.participants[casterToken.charid]
            or not LiveCreature(order.target) then
            return nil
        end
        local target = order.target
        local ranged = MonsterAI.SignatureReach(casterToken) == "ranged"
        local current = MonsterAI.TargetDistance(casterToken, target)
        if current <= 1 or (ranged and current <= 5) then
            return {decline = true, reason = "already in reach of the focus target"}
        end
        local range = abilityClone:GetRange(casterToken.properties, symbols)
        local reserved = order.reserved
        local best = nil
        for _,info in pairs(casterToken:CalculatePathfindingArea(range*10, {}) or {}) do
            local loc = info.loc
            if loc ~= nil and LandingIsFree(casterToken, loc, reserved) then
                local distance = ai:TargetDistanceFromLoc(casterToken, target, loc)
                if distance ~= nil and distance < current then
                    local value = -distance
                    if ranged and distance >= 2 and distance <= 5 then
                        value = 10
                    elseif ranged and distance < 2 then
                        value = 5 - distance
                    end
                    value = value - (info.cost or 0)*0.002
                    if best == nil or value > best.value then
                        best = {loc = loc, value = value}
                    end
                end
            end
        end
        if best == nil then
            return {decline = true, reason = "no square closer to the focus target"}
        end
        for _,occupied in ipairs(casterToken:LocsOccupyingWhenAt(best.loc)) do
            reserved[LocKey(occupied)] = true
        end
        return {targets = {{loc = best.loc}}}
    end

    -- The enemy within 10 whom the most allies within 10 of it could reach.
    local function FocusFirePlan(token, ability)
        local range = ability:GetRange(token.properties)
        local best = nil
        for _,enemy in ipairs(Hostiles(token)) do
            if MonsterAI.TargetDistance(token, enemy) <= range and CanSeeTarget(token, enemy) then
                local reaching = 0
                local allies = {}
                for _,ally in ipairs(dmhub.allTokens) do
                    if LiveCreature(ally) and ally.charid ~= token.charid and ally:IsFriend(token)
                        and not ally.playerControlled and InCombat(ally)
                        and MonsterAI.TargetDistance(enemy, ally) <= focusFireRadius then
                        allies[#allies+1] = ally
                        local speed = ally.properties:CurrentMovementSpeed() or 0
                        local distance = MonsterAI.TargetDistance(ally, enemy)
                        if distance > 1 and distance <= speed + 1 then
                            reaching = reaching + 1
                        end
                    end
                end
                local value = reaching + TargetValue(enemy)*0.1
                if best == nil or value > best.value then
                    best = {enemy = enemy, allies = allies, reaching = reaching, value = value}
                end
            end
        end
        return best
    end

    MonsterAI:RegisterVillainAction{
        id = "Goblin Monarch: Focus Fire",
        monsters = {"Goblin Monarch"},
        abilities = {"Focus Fire"},
        description = "Send allies within 10 of an enemy toward it, choosing the enemy two or more of them can then reach.",
        score = function(self, ai, token, ability, context)
            local plan = FocusFirePlan(token, ability)
            if plan == nil or plan.reaching < 2 then
                return nil, "fewer than two allies would reach the same enemy"
            end
            return {score = math.min(0.95, 0.5 + plan.reaching*0.1)}
        end,
        execute = function(self, ai, token, scoringInfo, ability, context)
            local plan = FocusFirePlan(token, ability)
            if plan == nil then
                return
            end
            local participants = {}
            local tokens = {token, plan.enemy}
            for _,ally in ipairs(plan.allies) do
                participants[ally.charid] = true
                tokens[#tokens+1] = ally
            end
            InstallOrderPrompts("Move Speed", "goblinMonarchOrder", FocusFireMovePrompt, tokens)
            g_monarchOrder = {kind = "focus", participants = participants, target = plan.enemy, reserved = {}}
            local ok, err = pcall(WithControlOf, ai, plan.allies, function()
                ai:ExecuteAbility(token, ability, {{token = plan.enemy}}, {sleep = monarchPause})
                ai:WaitForAbilityIdle(90)
            end)
            g_monarchOrder = nil
            if not ok then
                error(err)
            end
        end,
    }

    ----------------------------------------------------------------------------
    -- Kill!: each enemy takes 2 damage per goblin next to it.
    ----------------------------------------------------------------------------

    local function KillPlan(token)
        local goblins = {}
        for _,ally in ipairs(dmhub.allTokens) do
            if LiveCreature(ally) and ally:IsFriend(token) and HasGoblinKeyword(ally) then
                goblins[#goblins+1] = ally
            end
        end
        local targets = {}
        local adjacent = 0
        for _,enemy in ipairs(Hostiles(token)) do
            local count = 0
            for _,goblin in ipairs(goblins) do
                if MonsterAI.TargetDistance(goblin, enemy) <= 1 then
                    count = count + 1
                end
            end
            if count > 0 then
                targets[#targets+1] = enemy
                adjacent = adjacent + count
            end
        end
        return targets, adjacent
    end

    MonsterAI:RegisterVillainAction{
        id = "Goblin Monarch: Kill!",
        monsters = {"Goblin Monarch"},
        abilities = {"Kill!"},
        description = "2 damage to each enemy per goblin next to it; worth it from two goblins in contact.",
        score = function(self, ai, token, ability, context)
            local _, adjacent = KillPlan(token)
            if adjacent < 2 then
                return nil, "fewer than two goblins next to enemies"
            end
            return {score = math.min(1, 0.35 + adjacent*0.1), goblins = adjacent}
        end,
        execute = function(self, ai, token, scoringInfo, ability, context)
            local targets = KillPlan(token)
            ExecuteMapAbility(ai, token, ability, targets)
        end,
    }

    ----------------------------------------------------------------------------
    -- Meat Shield: a strike on the monarch goes to an adjacent ally instead,
    -- a minion first.
    ----------------------------------------------------------------------------

    MonsterAI:RegisterTrigger{
        id = "Goblin Monarch: Meat Shield",
        monsters = {"Goblin Monarch"},
        abilities = {"Meat Shield"},
        triggers = {"Meat Shield"},
        description = "Hand a strike on the monarch to an adjacent ally, a minion first, then the least healthy.",
        handler = function(ai, token, triggerInfo)
            local struck = {}
            for _,charid in ipairs(triggerInfo:try_get("strikeTargets") or triggerInfo.targets or {}) do
                struck[charid] = true
            end
            if next(struck) ~= nil and not struck[token.charid] then
                return {dismiss = true}
            end
            local best = nil
            for _,ally in ipairs(dmhub.allTokens) do
                if LiveCreature(ally) and ally.charid ~= token.charid and ally:IsFriend(token)
                    and not ally.playerControlled and not struck[ally.charid]
                    and MonsterAI.TargetDistance(token, ally) <= 1 then
                    local value = (ally.properties:try_get("minion", false) and 10 or 0)
                        - ally.properties:CurrentHitpoints()*0.01
                    if best == nil or value > best.value then
                        best = {token = ally, value = value}
                    end
                end
            end
            if best == nil then
                return {dismiss = true}
            end
            return {activate = true, retargetid = best.token.charid}
        end,
    }

    ----------------------------------------------------------------------------
    -- Get in Here! (1 Malice): two goblin runners appear in free squares next
    -- to enemies within 20, spread around the enemies.
    ----------------------------------------------------------------------------

    local function RunnerSquares(token, ability)
        local range = ability:GetRange(token.properties)
        local count = ability:GetNumTargets(token)
        local pierceWalls = token.properties:GetPierceWalls()
        local enemies = Hostiles(token)
        table.sort(enemies, function(a, b) return TargetValue(a) > TargetValue(b) end)
        local rings, cursors = {}, {}
        for _,enemy in ipairs(enemies) do
            rings[#rings+1] = SquaresAround(enemy)
            cursors[#cursors+1] = 1
        end
        local reserved = {}
        local result = {}
        local progress = true
        while #result < count and progress do
            progress = false
            for i,ring in ipairs(rings) do
                while cursors[i] <= #ring do
                    local loc = ring[cursors[i]]
                    cursors[i] = cursors[i] + 1
                    if SquareIsFree(loc, reserved) and token:Distance(loc) <= range
                        and token:GetLineOfSight(loc, pierceWalls) > 0 then
                        reserved[LocKey(loc)] = true
                        result[#result+1] = {loc = loc}
                        progress = true
                        break
                    end
                end
                if #result >= count then
                    break
                end
            end
        end
        return result
    end

    MonsterAI:RegisterMove{
        id = "Goblin Monarch: Get in Here!",
        category = "Maneuvers",
        monsters = {"Goblin Monarch"},
        abilities = {"Get in Here!"},
        description = "Maneuver: spend 1 Malice to call two goblin runners into free squares next to enemies within 20.",
        score = function(self, ai, token, ability)
            local squares = RunnerSquares(token, ability)
            if #squares == 0 then
                return nil, "no free square next to an enemy within 20"
            end
            return {score = 0.8, squares = #squares}
        end,
        execute = function(self, ai, token, scoringInfo, ability)
            local squares = RunnerSquares(token, ability)
            if #squares == 0 then
                return
            end
            ai:ExecuteAbility(token, ability, squares, {sleep = monarchPause})
        end,
    }

    ----------------------------------------------------------------------------
    -- War Spider: Trample (5 Malice). Shift up to speed and Leg Blade every
    -- creature that comes adjacent on the way, allies too. The route is the
    -- engine's preview path to each reachable square.
    ----------------------------------------------------------------------------

    local trampleMinimumEnemies = 2
    local trampleAllyPenalty = 1.5
    local trampleCandidateLimit = 60

    local function TramplePlan(ai, token, ability)
        local range = ability:GetRange(token.properties)
        local creatures = {}
        for _,other in ipairs(dmhub.allTokens) do
            -- A rider shares the spider's space and goes along with it.
            if LiveCreature(other) and other.charid ~= token.charid and InCombat(other)
                and MonsterAI.TargetDistance(token, other) > 0 then
                creatures[#creatures+1] = other
            end
        end
        local candidates = {}
        for _,info in pairs(token:CalculatePathfindingArea(range*10, {"shift"}) or {}) do
            if info.loc ~= nil and LocKey(info.loc) ~= LocKey(token.loc) and LandingIsFree(token, info.loc, nil) then
                candidates[#candidates+1] = info
            end
        end
        -- Longer routes pass more creatures; check those first.
        table.sort(candidates, function(a, b) return (a.cost or 0) > (b.cost or 0) end)
        local cache = dmhub.CreateChargeRouteCache()
        local best = nil
        for i=1,math.min(trampleCandidateLimit, #candidates) do
            local loc = candidates[i].loc
            local path = nil
            pcall(function()
                path = token:FindPreviewPath(loc, cache)
            end)
            if path ~= nil then
                local touched = {}
                local enemies, allies = 0, 0
                for _,step in ipairs(path.steps) do
                    for _,other in ipairs(creatures) do
                        if not touched[other.charid] then
                            local distance = ai:TargetDistanceFromLoc(token, other, step)
                            if distance ~= nil and distance <= 1 then
                                touched[other.charid] = true
                                if other:IsFriend(token) then
                                    allies = allies + 1
                                else
                                    enemies = enemies + 1
                                end
                            end
                        end
                    end
                end
                local value = enemies - allies*trampleAllyPenalty - (candidates[i].cost or 0)*0.001
                if enemies >= trampleMinimumEnemies and (best == nil or value > best.value) then
                    best = {loc = loc, value = value, enemies = enemies, allies = allies}
                end
            end
        end
        return best
    end

    MonsterAI:RegisterMove{
        id = "War Spider: Trample",
        monsters = {"War Spider"},
        abilities = {"Trample"},
        description = "Spend 5 Malice to shift along a route that brings two or more enemies (and no more allies than enemies) next to the spider, Leg Blading each.",
        score = function(self, ai, token, ability)
            local plan = TramplePlan(ai, token, ability)
            if plan == nil or plan.value <= trampleMinimumEnemies - 1 then
                return nil, "no route passes two or more enemies without allies in the way"
            end
            return {score = math.min(1.4, 1.05 + (plan.enemies - trampleMinimumEnemies)*0.15), loc = plan.loc, enemies = plan.enemies}
        end,
        execute = function(self, ai, token, scoringInfo, ability)
            ai:ExecuteAbility(token, ability, {{loc = scoringInfo.loc}}, {sleep = monarchPause})
        end,
    }

    ----------------------------------------------------------------------------
    -- Worg: Sprint (1 Malice). A second move when no enemy is within one move
    -- and a strike, but one would be within two.
    ----------------------------------------------------------------------------

    MonsterAI:RegisterMove{
        id = "Worg: Sprint",
        category = "Maneuvers",
        monsters = {"Worg"},
        abilities = {"Sprint"},
        description = "Maneuver: spend 1 Malice to move up to speed toward the nearest enemy when it is out of reach this turn but within two moves.",
        score = function(self, ai, token, ability)
            local strikes = StrikeOptions(ai, token)
            if #strikes == 0 then
                return nil, "no strike left this turn"
            end
            local reach = 1
            for _,strike in ipairs(strikes) do
                reach = math.max(reach, strike.range)
            end
            local speed = token.properties:CurrentMovementSpeed() or 0
            local range = ability:GetRange(token.properties)
            local nearest = nil
            for _,enemy in ipairs(Hostiles(token)) do
                local distance = MonsterAI.TargetDistance(token, enemy)
                if nearest == nil or distance < nearest.distance then
                    nearest = {token = enemy, distance = distance}
                end
            end
            if nearest == nil then
                return nil, "no enemy"
            end
            if nearest.distance <= speed + reach then
                return nil, "an enemy is already within one move and a strike"
            end
            if nearest.distance > speed + range + reach then
                return nil, "no enemy within two moves"
            end
            local best = nil
            for _,info in pairs(token:CalculatePathfindingArea(range*10, {}) or {}) do
                local loc = info.loc
                if loc ~= nil and LandingIsFree(token, loc, nil) then
                    local distance = ai:TargetDistanceFromLoc(token, nearest.token, loc)
                    if distance ~= nil and (best == nil or distance < best.distance) then
                        best = {loc = loc, distance = distance}
                    end
                end
            end
            if best == nil or best.distance >= nearest.distance then
                return nil, "the sprint gets no closer"
            end
            return {score = 0.7, loc = best.loc}
        end,
        execute = function(self, ai, token, scoringInfo, ability)
            ai:ExecuteAbility(token, ability, {{loc = scoringInfo.loc}}, {sleep = monarchMovementPause})
        end,
    }

    ----------------------------------------------------------------------------
    -- Handaxe: the monarch's signature strike, after which an ally within 10
    -- makes a free strike. The ally is picked by the standard "Delegate Free
    -- Strike", whose ally prompt and "Make Free Strike" chooser are answered
    -- here; the generic AI plans the strike only through these handlers.
    ----------------------------------------------------------------------------

    MonsterAI:RegisterMove{
        id = "Goblin Monarch: Handaxe",
        category = "Main Actions",
        monsters = {"Goblin Monarch"},
        abilities = {"Handaxe"},
        description = "Signature strike on two enemies, then the ally best placed to free strike does so.",
        score = function(self, ai, token, ability)
            local loc = ai:FindBestMoveToUseStrike(token, ability, function(target, edges)
                if target.isObject or target.properties == nil then
                    return 0.1
                end
                return TargetValue(target) + (edges or 0)*0.1
            end)
            if loc == nil then
                return nil, "no enemy within reach of a move"
            end
            return {score = 1.0, loc = loc}
        end,
        execute = function(self, ai, token, scoringInfo, ability)
            if scoringInfo.loc ~= nil and not ai:MovementTokenIsAtLoc(token, scoringInfo.loc) then
                ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
                ai.Sleep(monarchMovementPause)
            end
            local targets = ai:FindValidTargetsOfStrike(token, ability, ai:GetMovementToken(token).loc)
            if #targets == 0 then
                return false
            end
            table.sort(targets, function(a, b)
                local av = a.token.isObject and 0 or TargetValue(a.token)
                local bv = b.token.isObject and 0 or TargetValue(b.token)
                return av > bv
            end)
            ai:ExecuteAbility(token, ability, targets, {sleep = monarchPause})
        end,
    }

    -- The ally to delegate the free strike to: an AI-run ally within range with
    -- an enemy in its free strike reach. A full monster beats a minion.
    MonsterAI:RegisterPrompt{
        id = "Goblin Monarch: Handaxe Delegate",
        prompts = {"Goblin Monarch:Delegate Free Strike"},
        handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
            if casterToken == nil or casterToken.playerControlled or not LiveCreature(casterToken) then
                return nil
            end
            local range = abilityClone:GetRange(casterToken.properties)
            local best = nil
            for _,ally in ipairs(dmhub.allTokens) do
                if LiveCreature(ally) and ally.charid ~= casterToken.charid and ally:IsFriend(casterToken)
                    and not ally.playerControlled and InCombat(ally)
                    and MonsterAI.TargetDistance(casterToken, ally) <= range
                    and abilityClone:TargetPassesFilter(casterToken, ally, symbols or {}) then
                    local reach = FreeStrikeReach(ally)
                    for _,enemy in ipairs(Hostiles(ally)) do
                        if MonsterAI.TargetDistance(ally, enemy) <= reach and CanSeeTarget(ally, enemy) then
                            local value = TargetValue(enemy)
                            if not (ally.properties.minion == true) then
                                value = value + 0.5
                            end
                            if best == nil or value > best.value then
                                best = {token = ally, value = value}
                            end
                        end
                    end
                end
            end
            if best == nil then
                return {decline = true, reason = "no ally within 10 has an enemy in free strike reach"}
            end
            return {targets = {{token = best.token}}}
        end,
    }

    -- The delegated ally's free strike arrives as the standard "Make Free
    -- Strike" chooser; the shared free strike handler picks strike and target.
    MonsterAI:RegisterPrompt{
        id = "Goblin Monarch: Handaxe Free Strike",
        prompts = {"Goblin Monarch:Make Free Strike"},
        handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
            if casterToken == nil or casterToken.playerControlled then
                return nil
            end
            local generic = MonsterAI.prompts["Free Strike"]
            local result = nil
            if generic ~= nil then
                result = generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
            end
            if result == nil or (result.abilityOverride == nil and #(result.targets or {}) == 0) then
                return {decline = true, reason = "no enemy in free strike reach"}
            end
            return result
        end,
    }
end
