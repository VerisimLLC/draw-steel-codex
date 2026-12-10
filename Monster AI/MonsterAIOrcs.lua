local mod = dmhub.GetModLoading()

--------------------------------------------------------------------------------
-- Orc band: Malice (Overwhelming March, Mohler Cavity), the Orc Warleader's
-- villain actions, Hrraaaaaagh!, the rampart's No. and Castling, and the
-- garotter's Chroma Cloak.
--------------------------------------------------------------------------------

local orcGroup = {"Orc"}

local abilityPause = 0.6
local movementPause = 0.5

local function LiveCreature(token)
    return token ~= nil and token.valid and not token.isObject
        and token.properties ~= nil and not token.properties:IsDead()
end

local function LocKey(loc)
    return loc.xyfloorOnly.str
end

local function IsMinion(token)
    return token.properties:try_get("minion", false) == true
end

local function HasKeyword(token, keyword)
    local keywords = token.properties:try_get("keywords")
    return type(keywords) == "table" and keywords[keyword] == true
end

local function IsOrc(token)
    return LiveCreature(token) and HasKeyword(token, "Orc")
end

local function FindAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == name then
            return ability
        end
    end
    return nil
end

local function SignatureAbility(token)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.categorization == "Signature Ability" then
            return ability
        end
    end
    return nil
end

local function StaminaFraction(token)
    return token.properties:CurrentHitpoints()/math.max(1, token.properties:MaxHitpoints())
end

-- True when the creature is part of the running combat (not a prop or a bystander).
local function InCombat(token)
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return true
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    return initiativeid ~= nil and queue.entries[initiativeid] ~= nil
end

-- Live creatures hostile to this one, read from the map so it also works out of turn.
local function HostileCreatures(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and not other:IsFriend(token) and InCombat(other) then
            result[#result+1] = other
        end
    end
    return result
end

-- The creature still has its turn to come this round (or is taking it now).
local function StillToActThisRound(token)
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return true
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    if initiativeid == nil then
        return false
    end
    if initiativeid == queue:CurrentInitiativeId() then
        return true
    end
    local entry = queue.entries[initiativeid]
    return entry ~= nil and (tonumber(entry.round) or 0) <= queue.round
end

local function MeleeReach(token)
    local reach = 1
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == "Melee Free Strike" then
            reach = math.max(reach, ability:GetRange(token.properties))
        end
    end
    return reach
end

local function IsRanged(token)
    return MonsterAI.SignatureReach(token) == "ranged"
end

local function AdjacentEnemiesAt(ai, token, loc, enemies)
    local count = 0
    for _,enemy in ipairs(enemies) do
        local distance = ai:TargetDistanceFromLoc(token, enemy, loc)
        if distance ~= nil and distance <= 1 then
            count = count + 1
        end
    end
    return count
end

-- True when nothing but objects stands where the token would land.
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

local function ReserveLanding(token, loc, reserved)
    for _,occupied in ipairs(token:LocsOccupyingWhenAt(loc)) do
        reserved[LocKey(occupied)] = true
    end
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

local function TargetValue(target)
    return 1 + MonsterAI.TargetStaminaBias(target)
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

-- The cheapest free square within movement (shift when shifting is set) from
-- which the creature's melee reaches an enemy; {loc = token.loc} when it
-- already does. enemy narrows it to that one enemy.
local function MeleeApproach(ai, token, movement, shifting, enemies, reserved)
    local reach = MeleeReach(token)
    for _,enemy in ipairs(enemies) do
        if MonsterAI.TargetDistance(token, enemy) <= reach then
            return {loc = token.loc, cost = 0, enemy = enemy, already = true}
        end
    end
    if movement <= 0 then
        return nil
    end
    local best = nil
    local flags = shifting and {"shift"} or {}
    for _,info in pairs(token:CalculatePathfindingArea(movement*10, flags) or {}) do
        local loc = info.loc
        if loc ~= nil and LandingIsFree(token, loc, reserved) then
            for _,enemy in ipairs(enemies) do
                local distance = ai:TargetDistanceFromLoc(token, enemy, loc)
                if distance ~= nil and distance <= reach then
                    local value = TargetValue(enemy) - (info.cost or 0)*0.002
                    if best == nil or value > best.value then
                        best = {loc = loc, cost = info.cost or 0, enemy = enemy, value = value}
                    end
                end
            end
        end
    end
    return best
end

-- Chains a prompt handler in front of whatever is registered under name, once.
-- The handler returns nil to pass the prompt on.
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

-- The orcs a "map" Malice feature reaches through its filter.
local function CreaturesForMapAbility(caster, ability)
    local area = dmhub.CalculateShape{
        shape = "map",
        token = caster,
    }
    local symbols = {targetArea = area}
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and other:IsFriend(caster) and InCombat(other)
            and ability:TargetPassesFilter(caster, other, symbols) then
            result[#result+1] = other
        end
    end
    return result, area
end

--------------------------------------------------------------------------------
-- Overwhelming March: every orc shifts up to its speed. Melee orcs not yet in
-- reach of an enemy shift next to one; the rest hold their ground.
--------------------------------------------------------------------------------

local function MarchPlan(ai, caster, ability, enemies)
    local orcs = CreaturesForMapAbility(caster, ability)
    local reserved = {}
    local moves = {}
    local gain = 0
    local movers = 0
    for _,orc in ipairs(orcs) do
        if not IsRanged(orc) then
            local speed = orc.properties:CurrentMovementSpeed() or 0
            local approach = MeleeApproach(ai, orc, speed, true, enemies, reserved)
            if approach ~= nil and not approach.already then
                ReserveLanding(orc, approach.loc, reserved)
                moves[orc.charid] = {loc = approach.loc, cost = approach.cost}
                movers = movers + 1
                -- An orc that has already acted this round only gets its place for next round.
                gain = gain + (StillToActThisRound(orc) and 1 or 0.5)
            end
        end
    end
    return {orcs = orcs, moves = moves, gain = gain, movers = movers}
end

MonsterAI:RegisterMaliceAbility{
    id = "Orc Malice: Overwhelming March",
    monsterGroups = orcGroup,
    abilities = {"Overwhelming March"},
    description = "Spend 3 Malice on Overwhelming March when two or more melee orcs (counting those still to act fully, the rest half) can shift into reach of an enemy.",
    score = function(self, ai, token, ability, context)
        local plan = MarchPlan(ai, token, ability, HostileCreatures(token))
        if plan.gain < 2 then
            return nil, string.format("only %.1f orcs gain from the march", plan.gain)
        end
        return {score = math.min(0.92, 0.6 + plan.gain*0.08), movers = plan.movers}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local plan = MarchPlan(ai, token, ability, HostileCreatures(token))
        -- Orcs with the shortest moves march first so they do not block the others.
        local order = {}
        for _,orc in ipairs(plan.orcs) do
            local move = plan.moves[orc.charid]
            order[#order+1] = {token = orc, cost = move ~= nil and move.cost or 1000}
            MonsterAI.plannedShiftDestinations[orc.charid] = move ~= nil and move.loc or orc.loc
        end
        table.sort(order, function(a, b) return a.cost < b.cost end)
        local marchers = {}
        for _,entry in ipairs(order) do
            marchers[#marchers+1] = entry.token
        end
        local area = dmhub.CalculateShape{
            shape = "map",
            token = token,
        }
        local targets = {}
        for _,orc in ipairs(marchers) do
            targets[#targets+1] = {token = orc}
        end
        local ok, err = pcall(WithControlOf, ai, marchers, function()
            ai:ExecuteAbility(token, DeepCopy(ability), targets, {
                sleep = abilityPause,
                symbols = {targetArea = area},
                targetArea = area,
            })
            ai:WaitForAbilityIdle(60)
        end)
        for _,orc in ipairs(marchers) do
            MonsterAI.plannedShiftDestinations[orc.charid] = nil
        end
        if not ok then
            error(err)
        end
    end,
}

--------------------------------------------------------------------------------
-- Mohler Cavity: a 5 cube pit anywhere on the map. Placed to catch the most
-- non-orc enemies; orcs inside shift out (to squares planned here).
--------------------------------------------------------------------------------

local cavityCandidatesToVerify = 8
local cavityAllyPenalty = 0.6
local cavityTrappedOrcPenalty = 0.5

local function BuildCubeArea(token, ability, center)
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

-- Nearest free square outside the pit an orc can shift to (3 squares).
local cavityShiftDistance = 3

local function CavityEscape(orc, pitSquares, reserved)
    local best = nil
    for _,info in pairs(orc:CalculatePathfindingArea(cavityShiftDistance*10, {"shift"}) or {}) do
        local loc = info.loc
        if loc ~= nil and LandingIsFree(orc, loc, reserved) then
            local outside = true
            for _,occupied in ipairs(orc:LocsOccupyingWhenAt(loc)) do
                if pitSquares[LocKey(occupied)] then
                    outside = false
                    break
                end
            end
            if outside and (best == nil or (info.cost or 0) < best.cost) then
                best = {loc = loc, cost = info.cost or 0}
            end
        end
    end
    return best
end

-- What a pit over this area catches, and where each orc in it escapes to.
local function ScoreCavityArea(token, area)
    local pitSquares = {}
    for _,loc in ipairs(area.locations or {}) do
        pitSquares[LocKey(loc)] = true
    end
    local result = {enemies = 0, allies = 0, trapped = 0, escapes = {}, orcs = {}}
    local reserved = {}
    for _,other in pairs(dmhub.tokenInfo.TokensInShape(area)) do
        if LiveCreature(other) and InCombat(other) then
            if IsOrc(other) then
                if other:IsFriend(token) then
                    local escape = CavityEscape(other, pitSquares, reserved)
                    result.orcs[#result.orcs+1] = other
                    if escape == nil then
                        result.trapped = result.trapped + 1
                    else
                        ReserveLanding(other, escape.loc, reserved)
                        result.escapes[other.charid] = escape.loc
                    end
                end
            elseif other:IsFriend(token) then
                result.allies = result.allies + 1
            else
                result.enemies = result.enemies + 1
            end
        end
    end
    result.value = result.enemies - result.allies*cavityAllyPenalty - result.trapped*cavityTrappedOrcPenalty
    return result
end

local function FindCavityPlan(token, ability)
    local enemies = HostileCreatures(token)
    local nonOrcEnemies = {}
    for _,enemy in ipairs(enemies) do
        if not IsOrc(enemy) then
            nonOrcEnemies[#nonOrcEnemies+1] = enemy
        end
    end
    if #nonOrcEnemies < 2 then
        return nil, "fewer than two non-orc enemies"
    end

    -- Estimate centers around each enemy on the grid (a 5 cube reaches two
    -- squares out from its center), then check the best on the real shape.
    local reach = math.floor(ability:GetRadius(token.properties)/2)
    local seen = {}
    local candidates = {}
    for _,enemy in ipairs(nonOrcEnemies) do
        for dx=-reach,reach do
            for dy=-reach,reach do
                local cx, cy = enemy.loc.x + dx, enemy.loc.y + dy
                local key = string.format("%d:%d", cx, cy)
                if not seen[key] then
                    seen[key] = true
                    local count = 0
                    for _,other in ipairs(nonOrcEnemies) do
                        if math.abs(other.loc.x - cx) <= reach and math.abs(other.loc.y - cy) <= reach then
                            count = count + 1
                        end
                    end
                    if count >= 2 then
                        candidates[#candidates+1] = {center = OffsetLoc(enemy.loc, dx, dy), count = count}
                    end
                end
            end
        end
    end
    if #candidates == 0 then
        return nil, "no 5 cube catches two non-orc enemies"
    end
    table.sort(candidates, function(a, b) return a.count > b.count end)

    local range = ability:GetRange(token.properties)
    local best = nil
    for i=1,math.min(cavityCandidatesToVerify, #candidates) do
        local center = candidates[i].center
        if center.valid and center.isOnMap and token:Distance(center) <= range then
            local area = BuildCubeArea(token, ability, center)
            local result = ScoreCavityArea(token, area)
            if result.enemies >= 2 and (best == nil or result.value > best.value) then
                result.center = center
                best = result
            end
        end
    end
    if best == nil then
        return nil, "no placement in range catches two non-orc enemies"
    end
    return best
end

MonsterAI:RegisterMaliceAbility{
    id = "Orc Malice: Mohler Cavity",
    monsterGroups = orcGroup,
    abilities = {"Mohler Cavity"},
    description = "Spend 7 Malice on Mohler Cavity where its 5 cube catches two or more non-orc enemies; allies caught and orcs that cannot shift out lower the score.",
    score = function(self, ai, token, ability, context)
        local plan, reason = FindCavityPlan(token, ability)
        if plan == nil then
            return nil, reason
        end
        local score = 0.62 + (plan.enemies - 2)*0.12 - plan.allies*0.2 - plan.trapped*0.15
        if score <= 0 then
            return nil, "the pit would hurt the orcs' side as much as the enemies"
        end
        return {
            score = math.min(0.95, score),
            center = plan.center,
            enemies = plan.enemies,
            allies = plan.allies,
            trapped = plan.trapped,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local area = BuildCubeArea(token, ability, scoringInfo.center)
        local plan = ScoreCavityArea(token, area)
        local targets = {}
        for _,other in pairs(dmhub.tokenInfo.TokensInShape(area)) do
            if LiveCreature(other) then
                targets[#targets+1] = {token = other}
            end
        end
        for _,orc in ipairs(plan.orcs) do
            MonsterAI.plannedShiftDestinations[orc.charid] = plan.escapes[orc.charid] or orc.loc
        end
        local ok, err = pcall(WithControlOf, ai, plan.orcs, function()
            ai:ExecuteAbility(token, DeepCopy(ability), targets, {
                sleep = abilityPause,
                symbols = {targetArea = area},
                targetArea = area,
            })
            ai:WaitForAbilityIdle(60)
        end)
        for _,orc in ipairs(plan.orcs) do
            MonsterAI.plannedShiftDestinations[orc.charid] = nil
        end
        if not ok then
            error(err)
        end
    end,
}

--------------------------------------------------------------------------------
-- Hrraaaaaagh! (Orc Juggernaut): when hurt, spend 1 Malice to move up to
-- speed and free strike.
--------------------------------------------------------------------------------

MonsterAI:RegisterTrigger{
    id = "Orc Juggernaut: Hrraaaaaagh!",
    monsters = {"Orc Juggernaut"},
    abilities = {"Hrraaaaaagh!"},
    triggers = {"Hrraaaaaagh!"},
    description = "Pay 1 Malice for Hrraaaaaagh! when an enemy is within the juggernaut's speed plus reach.",
    handler = function(ai, token, triggerInfo)
        if (CharacterResource.GetMalice() or 0) < 1 then
            return {dismiss = true}
        end
        local reach = (token.properties:CurrentMovementSpeed() or 0) + MeleeReach(token)
        for _,enemy in ipairs(HostileCreatures(token)) do
            if MonsterAI.TargetDistance(token, enemy) <= reach then
                return {activate = true}
            end
        end
        return {dismiss = true}
    end,
}

--------------------------------------------------------------------------------
-- Orc Rampart: No. and Castling.
--------------------------------------------------------------------------------

-- The rampart takes a strike meant for an adjacent ally while above this share
-- of its Stamina (lower when the ally is a minion, who would die to it).
local noReserve = 0.4
local noMinionReserve = 0.2

MonsterAI:RegisterTrigger{
    id = "Orc Rampart: No.",
    monsters = {"Orc Rampart"},
    abilities = {"No.", "No"},
    triggers = {"No."},
    description = "Become the target of a strike aimed at an adjacent ally while above 40% Stamina (20% when the ally is a minion).",
    handler = function(ai, token, triggerInfo)
        local allyStruck, minionStruck = false, false
        for _,charid in ipairs(triggerInfo:try_get("strikeTargets") or triggerInfo:try_get("targets") or {}) do
            local ally = dmhub.GetTokenById(charid)
            if ally ~= nil and ally.charid ~= token.charid and LiveCreature(ally) and ally:IsFriend(token) then
                allyStruck = true
                if IsMinion(ally) then
                    minionStruck = true
                end
            end
        end
        if not allyStruck then
            return {dismiss = true}
        end
        local fraction = StaminaFraction(token)
        if fraction >= noReserve or (minionStruck and fraction >= noMinionReserve) then
            return {activate = true, retargetid = token.charid}
        end
        return {dismiss = true}
    end,
}

-- Castling: the rampart shifts next to a hurt ally who is next to an enemy and
-- swaps places, taking the ally's spot in the fight. Plans by rampart charid.
local g_castlingPlans = {}
local castlingWindedShare = 0.5

local function CastlingPlan(ai, token, ability)
    local range = ability:GetRange(token.properties)
    local speed = token.properties:CurrentMovementSpeed() or 0
    local enemies = HostileCreatures(token)
    local paths = token:CalculatePathfindingArea(speed*10, {"shift"}) or {}
    local best = nil
    for _,ally in ipairs(dmhub.allTokens) do
        if LiveCreature(ally) and ally.charid ~= token.charid and ally:IsFriend(token)
            and not ally.playerControlled and not IsMinion(ally) and InCombat(ally)
            and MonsterAI.TargetDistance(token, ally) <= range
            and StaminaFraction(ally) <= castlingWindedShare
            and ability:TargetPassesFilter(token, ally, {}) then
            local threat = AdjacentEnemiesAt(ai, ally, ally.loc, enemies)
            if threat > 0 then
                -- Where the rampart waits before the swap: next to the ally,
                -- the ally's new square, so the fewer enemies there the better.
                for _,info in pairs(paths) do
                    local loc = info.loc
                    if loc ~= nil and LandingIsFree(token, loc, nil) then
                        local distance = ai:TargetDistanceFromLoc(token, ally, loc)
                        if distance ~= nil and distance <= 1 then
                            local exposure = AdjacentEnemiesAt(ai, token, loc, enemies)
                            local value = threat - exposure + (1 - StaminaFraction(ally)) - (info.cost or 0)*0.002
                            if exposure < threat and (best == nil or value > best.value) then
                                best = {ally = ally, loc = loc, value = value}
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
    id = "Orc Rampart: Castling",
    category = "Maneuvers",
    monsters = {"Orc Rampart"},
    abilities = {"Castling"},
    description = "Maneuver: shift next to a winded ally who is next to an enemy and swap places with it, when the ally's new square is safer.",
    score = function(self, ai, token, ability)
        local plan = CastlingPlan(ai, token, ability)
        if plan == nil then
            return nil, "no winded ally next to an enemy that a swap would make safer"
        end
        return {score = 0.65, ally = plan.ally, loc = plan.loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        g_castlingPlans[token.charid] = {ally = scoringInfo.ally, loc = scoringInfo.loc}
        local ok, err = pcall(function()
            ai:ExecuteAbility(token, ability, {{token = scoringInfo.ally}}, {sleep = abilityPause})
            ai:WaitForAbilityIdle(30)
        end)
        g_castlingPlans[token.charid] = nil
        if not ok then
            error(err)
        end
    end,
}

MonsterAI:RegisterPrompt{
    id = "Orc Rampart: Castling Shift",
    prompts = {"Orc Rampart:Castling Shift"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local plan = g_castlingPlans[casterToken.charid]
        if plan == nil then
            return nil
        end
        if ai:MovementTokenIsAtLoc(casterToken, plan.loc) then
            return {targets = {}}
        end
        return {targets = {{loc = plan.loc}}}
    end,
}

-- The swap half of Castling: the planned ally.
MonsterAI:RegisterPrompt{
    id = "Orc Rampart: Castling Swap",
    prompts = {"Orc Rampart:Invoked Ability"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local plan = g_castlingPlans[casterToken.charid]
        if plan == nil or abilityClone.targetType ~= "target" or not LiveCreature(plan.ally) then
            return nil
        end
        if MonsterAI.TargetDistance(casterToken, plan.ally) > 1 then
            return {decline = true, reason = "the shift did not end next to the ally"}
        end
        return {targets = {{token = plan.ally}}}
    end,
}

--------------------------------------------------------------------------------
-- Orc Garotter: Chroma Cloak. Turn invisible before closing in to strike, so
-- the approach draws no free strikes and the strike comes from an unseen foe.
--------------------------------------------------------------------------------

-- 1 Malice; spent only while enough stays banked for Overwhelming March.
local chromaCloakMaliceFloor = 4
-- Above a signature strike's score, so the cloak goes on before the strike.
local chromaCloakScore = 1.5

local function IsInvisible(token)
    local ok, result = pcall(function()
        return token.properties:HasNamedCondition("Invisible")
    end)
    return ok and result == true
end

MonsterAI:RegisterMove{
    id = "Orc Garotter: Chroma Cloak",
    category = "Maneuvers",
    monsters = {"Orc Garotter"},
    abilities = {"Chroma Cloak"},
    description = "Maneuver: turn invisible before the signature strike when it can reach an enemy this turn, keeping 4 Malice banked.",
    score = function(self, ai, token, ability)
        if IsInvisible(token) then
            return nil, "already invisible"
        end
        if (CharacterResource.GetMalice() or 0) < chromaCloakMaliceFloor then
            return nil, "keeping Malice for the band"
        end
        local signature = SignatureAbility(token)
        if signature == nil or not signature:CanAfford(token) then
            return nil, "the signature strike is spent this turn"
        end
        local loc = ai:FindBestMoveToUseStrike(token, signature, nil)
        if loc == nil then
            return nil, "no enemy can be struck this turn"
        end
        return {score = chromaCloakScore}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Orc Warleader villain actions.
--------------------------------------------------------------------------------

-- Close In: each ally within 10 moves up to its speed (the generic relocation
-- answer takes melee allies next to an enemy), and enemies next to them after
-- the move test against frightened.
local function CloseInAllies(ai, token, ability)
    local range = ability:GetRange(token.properties)
    local enemies = HostileCreatures(token)
    local allies = {}
    local gain = 0
    for _,ally in ipairs(dmhub.allTokens) do
        if LiveCreature(ally) and ally.charid ~= token.charid and ally:IsFriend(token)
            and not ally.playerControlled and InCombat(ally)
            and MonsterAI.TargetDistance(token, ally) <= range
            and ability:TargetPassesFilter(token, ally, {}) then
            allies[#allies+1] = ally
            local speed = ally.properties:CurrentMovementSpeed() or 0
            local approach = MeleeApproach(ai, ally, speed, false, enemies, nil)
            if approach ~= nil then
                -- Already adjacent still counts for the frightened test.
                gain = gain + (approach.already and 0.5 or 1)
            end
        end
    end
    return allies, gain
end

MonsterAI:RegisterVillainAction{
    id = "Orc Warleader: Close In",
    monsters = {"Orc Warleader"},
    abilities = {"Close In"},
    description = "Allies within 10 move up to their speed into the fight; better the more of them can reach an enemy.",
    score = function(self, ai, token, ability, context)
        local allies, gain = CloseInAllies(ai, token, ability)
        if gain < 1.5 then
            return nil, "too few allies can close in on an enemy"
        end
        return {score = math.min(0.95, 0.5 + gain*0.1), allies = #allies}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local allies = CloseInAllies(ai, token, ability)
        local targets = {}
        for _,ally in ipairs(allies) do
            targets[#targets+1] = {token = ally}
        end
        WithControlOf(ai, allies, function()
            ai:ExecuteAbility(token, ability, targets, {sleep = abilityPause})
            ai:WaitForAbilityIdle(60)
        end)
    end,
}

-- Familial Reinforcements: the warleader shifts next to an enemy, and the
-- blitzers appear at a free square next to the enemy the most allies are not
-- already pressing.
local function ReinforcementsPlan(ai, token, ability)
    local range = ability:GetRange(token.properties)
    local enemies = HostileCreatures(token)
    local pierceWalls = token.properties:GetPierceWalls()
    local reserved = {}
    local summon = nil
    for _,enemy in ipairs(enemies) do
        if MonsterAI.TargetDistance(token, enemy) <= range + 1 then
            for _,loc in ipairs(SquaresAround(enemy)) do
                if SquareIsFree(loc, nil) and token:Distance(loc) <= range
                    and token:GetLineOfSight(loc, pierceWalls) > 0 then
                    local value = TargetValue(enemy) - token:Distance(loc)*0.01
                    if summon == nil or value > summon.value then
                        summon = {loc = loc, value = value}
                    end
                end
            end
        end
    end
    if summon == nil then
        return nil
    end
    reserved[LocKey(summon.loc)] = true
    local speed = token.properties:CurrentMovementSpeed() or 0
    local approach = MeleeApproach(ai, token, speed, true, enemies, reserved)
    return {summon = summon.loc, shift = approach ~= nil and approach.loc or token.loc}
end

MonsterAI:RegisterVillainAction{
    id = "Orc Warleader: Familial Reinforcements",
    monsters = {"Orc Warleader"},
    abilities = {"Familial Reinforcements"},
    description = "Shift into reach of an enemy and call the blitzers in next to an enemy within 10.",
    score = function(self, ai, token, ability, context)
        local plan = ReinforcementsPlan(ai, token, ability)
        if plan == nil then
            return nil, "no free square next to an enemy within range"
        end
        return {score = 0.85}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local plan = ReinforcementsPlan(ai, token, ability)
        if plan == nil then
            return
        end
        MonsterAI.plannedShiftDestinations[token.charid] = plan.shift
        local ok, err = pcall(function()
            ai:ExecuteAbility(token, ability, {{loc = plan.summon}}, {sleep = abilityPause})
            ai:WaitForAbilityIdle(60)
        end)
        MonsterAI.plannedShiftDestinations[token.charid] = nil
        if not ok then
            error(err)
        end
    end,
}

-- I'll Do This Myself: three rounds of shift then Mace Lariat. Each shift goes
-- to the reachable square next to the most enemies.
local g_doItMyself = {}

local function LariatShiftPrompt(ai, invokerToken, casterToken, abilityClone, symbols, options)
    if not g_doItMyself[casterToken.charid] then
        return nil
    end
    local enemies = HostileCreatures(casterToken)
    local range = abilityClone:GetRange(casterToken.properties, symbols)
    local here = AdjacentEnemiesAt(ai, casterToken, casterToken.loc, enemies)
    local best = nil
    for _,info in pairs(casterToken:CalculatePathfindingArea(range*10, {"shift"}) or {}) do
        local loc = info.loc
        if loc ~= nil and LocKey(loc) ~= LocKey(casterToken.loc) and LandingIsFree(casterToken, loc, nil) then
            local adjacent = AdjacentEnemiesAt(ai, casterToken, loc, enemies)
            local value = adjacent - (info.cost or 0)*0.002
            if adjacent > here and (best == nil or value > best.value) then
                best = {loc = loc, value = value}
            end
        end
    end
    if best == nil then
        return {targets = {}}
    end
    casterToken:MarkMovementArrow(best.loc, {straightline = false, ignorecreatures = false})
    MonsterAI.Sleep(movementPause)
    casterToken:ClearMovementArrow()
    return {targets = {{loc = best.loc}}}
end

local function EnemyWithinShiftAndReach(ai, token)
    local speed = token.properties:CurrentMovementSpeed() or 0
    local reach = MeleeReach(token)
    for _,enemy in ipairs(HostileCreatures(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= speed + reach then
            return true
        end
    end
    return false
end

MonsterAI:RegisterVillainAction{
    id = "Orc Warleader: I'll Do This Myself",
    monsters = {"Orc Warleader"},
    abilities = {"I'll Do This Myself"},
    description = "Three shift-and-Mace-Lariat rounds, each shift to the square next to the most enemies.",
    score = function(self, ai, token, ability, context)
        if FindAbility(token, "Mace Lariat") == nil then
            return nil, "no Mace Lariat"
        end
        if not EnemyWithinShiftAndReach(ai, token) then
            return nil, "no enemy within a shift and reach"
        end
        return {score = 0.9}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        for _,monsterType in ipairs(MonsterAI.AIMonsterTypes(token.properties)) do
            InstallChainedPrompt(monsterType .. ":Shift", "orcLariatShift", LariatShiftPrompt)
        end
        g_doItMyself[token.charid] = true
        local ok, err = pcall(function()
            ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
            ai:WaitForAbilityIdle(90)
        end)
        g_doItMyself[token.charid] = nil
        if not ok then
            error(err)
        end
    end,
}
