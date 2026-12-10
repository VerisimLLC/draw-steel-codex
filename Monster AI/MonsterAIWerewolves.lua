local mod = dmhub.GetModLoading()

--------------------------------------------------------------------------------
-- Werewolf (level 1 solo): its Malice features, villain actions, Facepalm and
-- Head Slam, Berserker Slash and Wall Leap, and the prompts they raise.
-- Accursed Bite, Ripping Claws and the shared Solo Action are left to the
-- generic AI. Free triggers (Shapeshifter, Accursed Rage, Moonfall's turn
-- prompts) are taken by the monster trigger fallback.
--------------------------------------------------------------------------------

local werewolfMonster = {"Werewolf"}
local werewolfGroup = {"Werewolf"}

local movementPause = 0.6
local abilityPause = 1.0

local rageEffectId = "bf68d026-4fd0-4280-9dba-5756f2e45b51"
local moonfallEffectId = "85f356e6-a07b-486c-a001-eca594fd6e8e"
local fullWolfEffectId = "9a559d30-82d6-441b-99d5-a17cf24c54a3"
--Holy damage since the werewolf's last turn: suppresses Blood In Their Eyes.
local holyDamageEffectId = "649cbea9-b3eb-4621-ab52-42c9de3f4441"

local bloodInTheirEyesSpeed = 3
local bloodInTheirEyesStamina = 10

--Moonfall's extra move action or maneuver (the mode of its turn-start prompt).
local moonfallMoveMode = 1
local moonfallManeuverMode = 2

local function LiveCreature(token)
    return token ~= nil and token.valid and not token.isObject and token.properties ~= nil
        and not token.properties:IsDead()
end

--Not IsFriend: it counts every Director-controlled creature, so it calls an unowned hero a friend.
local function IsHostile(token, other)
    return not dmhub.TokensAreFriendly(token, other)
end

local function InCombat(token)
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden or queue.entries == nil then
        return true
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    return initiativeid ~= nil and queue.entries[initiativeid] ~= nil
end

--Every live enemy of token in the encounter. Villain actions and prompts are
--answered outside the werewolf's own turn, so this reads the map.
local function EnemiesOf(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and IsHostile(token, other) and InCombat(other) then
            result[#result+1] = other
        end
    end
    return result
end

local function AlliesOf(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and other.charid ~= token.charid and not IsHostile(token, other) and InCombat(other) then
            result[#result+1] = other
        end
    end
    return result
end

local function HasOngoingEffect(token, effectid)
    if token == nil or token.properties == nil then
        return false
    end
    for _,effect in ipairs(token.properties:ActiveOngoingEffects()) do
        if effect.ongoingEffectid == effectid then
            return true
        end
    end
    return false
end

local function StaminaFraction(token)
    return token.properties:CurrentHitpoints() / math.max(1, token.properties:MaxHitpoints())
end

local function TemporaryStamina(token)
    local value = 0
    pcall(function() value = token.properties:TemporaryHitpoints() or 0 end)
    return value
end

local function CurrentMalice()
    return CharacterResource.GetMalice() or 0
end

--How many of tokens are within distance of token standing on loc.
local function CountWithin(ai, token, loc, tokens, distance)
    local count = 0
    for _,other in ipairs(tokens) do
        local d = ai:TargetDistanceFromLoc(token, other, loc)
        if d ~= nil and d <= distance then
            count = count + 1
        end
    end
    return count
end

local function NearestDistanceFrom(ai, token, loc, tokens)
    local result = nil
    for _,other in ipairs(tokens) do
        local d = ai:TargetDistanceFromLoc(token, other, loc)
        if d ~= nil and (result == nil or d < result) then
            result = d
        end
    end
    return result
end

--The squares a shift of up to range squares reaches, the current one included.
local function ShiftSquares(token, range)
    local squares = {}
    local haveStart = false
    for _,info in pairs(token:CalculatePathfindingArea(range*10, {"shift"}) or {}) do
        squares[#squares+1] = {loc = info.loc, cost = info.cost or 0}
        haveStart = haveStart or info.loc.xyfloorOnly.str == token.loc.xyfloorOnly.str
    end
    if not haveStart then
        squares[#squares+1] = {loc = token.loc, cost = 0}
    end
    return squares
end

--The shift square whose burst of the given size catches the most enemies
--(allies count against it when the burst hits every creature). nil when no
--square catches an enemy.
local function BestBurstShift(ai, token, range, size, enemies, allies)
    local best = nil
    for _,square in ipairs(ShiftSquares(token, range)) do
        local caught = CountWithin(ai, token, square.loc, enemies, size)
        if caught > 0 then
            local friendly = allies ~= nil and CountWithin(ai, token, square.loc, allies, size) or 0
            local rank = caught - friendly*1.5 - square.cost*0.0001
            if best == nil or rank > best.rank then
                best = {loc = square.loc, caught = caught, friendly = friendly, rank = rank}
            end
        end
    end
    return best
end

--------------------------------------------------------------------------------
-- Shift prompts. Rampage and Berserker Slash shift the werewolf before their
-- burst (and Rampage again after it); the square is planned when the ability
-- is scored. Accursed Rage makes a raging enemy shift toward the nearest
-- creature, and the werewolf (the invoker) is the one asked where.
--------------------------------------------------------------------------------

--werewolf charid -> {first = loc or nil, shifts = 0}, held while the cast runs.
local g_shiftPlans = {}

local function RunWithShiftPlan(ai, token, plan, fn)
    g_shiftPlans[token.charid] = plan
    local ok, err = ai:RunYieldingFunction(fn)
    g_shiftPlans[token.charid] = nil
    if not ok then
        error(err, 0)
    end
end

local function ShowMoveArrow(token, loc)
    token:MarkMovementArrow(loc, {straightline = false, ignorecreatures = false})
    MonsterAI.Sleep(movementPause)
    token:ClearMovementArrow()
end

--Accursed Rage: the raging creature shifts toward the creature nearest it and
--then free strikes it. Take it as close to that creature as the shift allows.
local function AccursedRageShift(ai, casterToken, abilityClone, symbols)
    local nearest = nil
    local nearestDistance = nil
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and other.charid ~= casterToken.charid and InCombat(other) then
            local d = MonsterAI.TargetDistance(casterToken, other)
            if nearestDistance == nil or d < nearestDistance then
                nearest, nearestDistance = other, d
            end
        end
    end
    if nearest == nil or nearestDistance <= 1 then
        return {decline = true, reason = "already next to the nearest creature"}
    end
    local range = abilityClone:GetRange(casterToken.properties, symbols)
    local predicate = abilityClone:TargetLocPassesFilterPredicate(casterToken, symbols or {}) or function(_) return true end
    local best = nil
    for _,info in pairs(casterToken:CalculatePathfindingArea(range*10, {"shift"}) or {}) do
        if predicate(info.loc) then
            local d = ai:TargetDistanceFromLoc(casterToken, nearest, info.loc)
            if d ~= nil and d < nearestDistance then
                local rank = -d - (info.cost or 0)*0.0001
                if best == nil or rank > best.rank then
                    best = {loc = info.loc, rank = rank}
                end
            end
        end
    end
    if best == nil then
        return {decline = true, reason = "no square closer to the nearest creature"}
    end
    return {targets = {{loc = best.loc}}}
end

MonsterAI:RegisterPrompt{
    id = "Werewolf: Shift",
    prompts = {"Werewolf:Shift"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if casterToken.charid ~= invokerToken.charid then
            --The engine asks the invoker (the werewolf) even when a hero shifts, so
            --answer with the move the rule forces rather than the generic "get clear".
            if IsHostile(invokerToken, casterToken) then
                return AccursedRageShift(ai, casterToken, abilityClone, symbols)
            end
            return nil
        end
        local plan = g_shiftPlans[invokerToken.charid]
        if plan == nil then
            --not one of the werewolf's planned shifts: the generic handler answers.
            return nil
        end
        plan.shifts = plan.shifts + 1
        local loc = nil
        if plan.shifts == 1 then
            loc = plan.first
        elseif plan.after then
            --Rampage's second shift: away from the crowd it just mauled.
            loc = MonsterAI.BestShiftDestination(ai, casterToken, abilityClone)
        end
        if loc == nil or ai:MovementTokenIsAtLoc(casterToken, loc) then
            return {decline = true, reason = "staying where it stands"}
        end
        ShowMoveArrow(casterToken, loc)
        return {targets = {{loc = loc}}}
    end,
}

--------------------------------------------------------------------------------
-- Start-of-turn Malice.
--------------------------------------------------------------------------------

--Blood In Their Eyes: +3 speed and 10 temporary Stamina this turn. Worth it
--when the extra speed is what puts an enemy in reach (outranking Solo Action,
--whose extra action would have nothing to hit), or when the werewolf is badly
--hurt and has no temporary Stamina left.
MonsterAI:RegisterMaliceAbility{
    id = "Werewolf Malice: Blood In Their Eyes",
    monsterGroups = werewolfGroup,
    abilities = {"Blood In Their Eyes"},
    description = "Spend 3 Malice when +3 speed puts an enemy in reach this turn, or for the temporary Stamina when below half.",
    score = function(self, ai, token, ability, context)
        if HasOngoingEffect(token, holyDamageEffectId) then
            return nil, "took holy damage since its last turn"
        end
        local enemies = {}
        for _,enemy in ipairs(context.enemyTokens or {}) do
            if LiveCreature(enemy) then
                enemies[#enemies+1] = enemy
            end
        end
        if #enemies == 0 then
            return nil, "no enemy"
        end
        local speed = token.properties:CurrentMovementSpeed() or 0
        local reachNow = false
        local reachBoosted = false
        for _,info in pairs(ai:CalculateMovementPaths(token, (speed + bloodInTheirEyesSpeed)*10)) do
            if CountWithin(ai, token, info.loc, enemies, 1) > 0 then
                if (info.cost or 0) <= speed*10 then
                    reachNow = true
                    break
                end
                reachBoosted = true
            end
        end
        if not reachNow and reachBoosted then
            return {score = 0.84, reason = "the extra speed reaches an enemy"}
        end
        if StaminaFraction(token) <= 0.5 and TemporaryStamina(token) < bloodInTheirEyesStamina then
            return {score = 0.7, reason = "hurt and out of temporary Stamina"}
        end
        return nil, "neither the speed nor the Stamina is needed"
    end,
}

--Everyone on the map takes the Moonfall effect (implementation note on the
--feature). Returns the targets as ExecuteAbility wants them.
local function MapCreatureTargets(token, ability, area)
    local targets = {}
    local symbols = {targetArea = area}
    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
        if LiveCreature(target) and ability:TargetPassesFilter(token, target, symbols) then
            targets[#targets+1] = {token = target}
        end
    end
    return targets
end

--Moonfall lasts the encounter and gives the werewolf an extra move action or
--maneuver on each of its two turns a round, so it pays most early. The AI
--assumes the encounter map is open to the sky (line of effect to the moon).
MonsterAI:RegisterMaliceAbility{
    id = "Werewolf Malice: Moonfall",
    monsterGroups = werewolfGroup,
    abilities = {"Moonfall"},
    description = "Spend 10 Malice once per encounter, in the first rounds, while the werewolf is not close to falling.",
    score = function(self, ai, token, ability, context)
        if HasOngoingEffect(token, moonfallEffectId) then
            return nil, "the moon is already up"
        end
        if #(context.enemyTokens or {}) == 0 then
            return nil, "no enemy"
        end
        if StaminaFraction(token) < 0.3 then
            return nil, "too close to falling to profit from it"
        end
        local round = context.round or 1
        if round <= 2 then
            return {score = 0.86}
        elseif round <= 4 then
            return {score = 0.72}
        end
        return nil, "too late in the encounter"
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local area = dmhub.CalculateShape{shape = "map", token = token}
        local targets = MapCreatureTargets(token, ability, area)
        ai:ExecuteAbility(token, DeepCopy(ability), targets, {
            sleep = abilityPause,
            symbols = {targetArea = area},
            targetArea = area,
        })
    end,
}

--Moonfall's turn-start prompt: an extra move action when the nearest enemy is
--out of reach of a normal move and strike, otherwise an extra maneuver.
MonsterAI:RegisterPrompt{
    id = "Werewolf: Moonfall Extra Action",
    prompts = {"Werewolf:Moonfall"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if abilityClone.targetType ~= "self" or casterToken.charid ~= invokerToken.charid then
            return nil
        end
        local speed = casterToken.properties:CurrentMovementSpeed() or 0
        local nearest = nil
        for _,enemy in ipairs(EnemiesOf(casterToken)) do
            local d = MonsterAI.TargetDistance(casterToken, enemy)
            if nearest == nil or d < nearest then
                nearest = d
            end
        end
        if symbols ~= nil then
            symbols.mode = (nearest ~= nil and nearest > speed + 1) and moonfallMoveMode or moonfallManeuverMode
        end
        return {targets = {{token = casterToken}}}
    end,
}

--------------------------------------------------------------------------------
-- Villain actions.
--------------------------------------------------------------------------------

MonsterAI:RegisterVillainAction{
    id = "Werewolf: Howl",
    monsters = werewolfMonster,
    abilities = {"Howl"},
    description = "Howl at the enemies within 5; every raging enemy anywhere gains rage too.",
    score = function(self, ai, token, ability, context)
        local range = ability:GetRange(token.properties)
        local caught = 0
        local raging = 0
        for _,enemy in ipairs(EnemiesOf(token)) do
            if MonsterAI.TargetDistance(token, enemy) <= range and ability:TargetPassesFilter(token, enemy, {}) then
                caught = caught + 1
            end
            if HasOngoingEffect(enemy, rageEffectId) then
                raging = raging + 1
            end
        end
        if caught == 0 and raging == 0 then
            return nil, "no enemy in the burst and none raging"
        end
        return {score = math.min(0.95, 0.35 + caught*0.15 + raging*0.05), enemies = caught, raging = raging}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

MonsterAI:RegisterVillainAction{
    id = "Werewolf: Full Wolf",
    monsters = werewolfMonster,
    abilities = {"Full Wolf"},
    description = "Become a size 3 wolf for the rest of the encounter (faster, steadier, harder bites).",
    score = function(self, ai, token, ability, context)
        if HasOngoingEffect(token, fullWolfEffectId) then
            return nil, "already a wolf"
        end
        if #EnemiesOf(token) == 0 then
            return nil, "no enemy"
        end
        return {score = 0.85}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}

local rampageBurst = 2

MonsterAI:RegisterVillainAction{
    id = "Werewolf: Rampage",
    monsters = werewolfMonster,
    abilities = {"Rampage"},
    description = "Shift to where the 2 burst catches the most enemies (it hits allies too), maul them, then shift clear.",
    score = function(self, ai, token, ability, context)
        local speed = token.properties:CurrentMovementSpeed() or 0
        local plan = BestBurstShift(ai, token, speed, rampageBurst, EnemiesOf(token), AlliesOf(token))
        if plan == nil then
            return nil, "no shift square puts an enemy in the burst"
        end
        return {score = math.max(0.05, math.min(0.95, 0.35 + plan.caught*0.15 - plan.friendly*0.2)), caught = plan.caught}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local speed = token.properties:CurrentMovementSpeed() or 0
        local plan = BestBurstShift(ai, token, speed, rampageBurst, EnemiesOf(token), AlliesOf(token))
        RunWithShiftPlan(ai, token, {first = plan ~= nil and plan.loc or nil, shifts = 0, after = true}, function()
            ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
        end)
    end,
}

--------------------------------------------------------------------------------
-- Triggered actions.
--------------------------------------------------------------------------------

local facepalmCost = 2

--Facepalm and Head Slam: 5 damage and prone on a charger before its strike
--lands (a prone striker's strike takes a bane). Cheap; pay whenever possible.
MonsterAI:RegisterTrigger{
    id = "Werewolf: Facepalm and Head Slam",
    monsters = werewolfMonster,
    abilities = {"Facepalm and Head Slam"},
    triggers = {"Facepalm and Head Slam"},
    description = "Knock a charging attacker prone for 2 Malice whenever it is available.",
    handler = function(ai, token, triggerInfo)
        if LiveCreature(token) and CurrentMalice() >= facepalmCost then
            return {activate = true}
        end
        return {dismiss = true}
    end,
}

--------------------------------------------------------------------------------
-- Moves.
--------------------------------------------------------------------------------

local berserkerSlashBurst = 1

--Berserker Slash: a free shift up to speed, then a 1 burst (4-7 damage and a
--push). For 3 Malice it beats Accursed Bite (9-16 to one) only with two or
--more enemies in the burst.
MonsterAI:RegisterMove{
    id = "Werewolf: Berserker Slash",
    category = "Main Actions",
    monsters = werewolfMonster,
    abilities = {"Berserker Slash"},
    description = "Shift to where the 1 burst catches two or more enemies, then slash.",
    score = function(self, ai, token, ability)
        local speed = token.properties:CurrentMovementSpeed() or 0
        local plan = BestBurstShift(ai, token, speed, berserkerSlashBurst, EnemiesOf(token), nil)
        if plan == nil or plan.caught < 2 then
            return nil, "no shift square puts two enemies in the burst"
        end
        return {score = math.min(1.2, 0.95 + (plan.caught - 2)*0.1), loc = plan.loc, caught = plan.caught}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        RunWithShiftPlan(ai, token, {first = scoringInfo.loc, shifts = 0}, function()
            ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
        end)
    end,
}

local wallLeapJump = 4

--Wall Leap as a gap closer: a 4-square jump (maneuver) when the werewolf's
--remaining movement alone cannot bring it next to an enemy, but can after the
--jump. Landing by a wall offers the second jump and free strike, which the
--monster prompt fallback and the free strike prompt below take.
MonsterAI:RegisterMove{
    id = "Werewolf: Wall Leap",
    category = "Maneuvers",
    monsters = werewolfMonster,
    abilities = {"Wall Leap"},
    description = "Jump 4 squares toward an enemy the werewolf could not otherwise reach this turn.",
    score = function(self, ai, token, ability)
        local enemies = {}
        for _,enemy in ipairs(ai:try_get("enemyTokens") or EnemiesOf(token)) do
            if LiveCreature(enemy) then
                enemies[#enemies+1] = enemy
            end
        end
        if #enemies == 0 then
            return nil, "no enemy"
        end
        local remaining = 0
        for _,info in pairs(ai.paths or {}) do
            if CountWithin(ai, token, info.loc, enemies, 1) > 0 then
                return nil, "an enemy is already in reach"
            end
            remaining = math.max(remaining, (info.cost or 0)/10)
        end
        local best = nil
        for _,info in pairs(token:CalculatePathfindingArea(wallLeapJump*10, nil) or {}) do
            local nearest = NearestDistanceFrom(ai, token, info.loc, enemies)
            if nearest ~= nil and nearest <= remaining + 1 and (best == nil or nearest < best.nearest) then
                best = {loc = info.loc, nearest = nearest}
            end
        end
        if best == nil then
            return nil, "the jump does not bring an enemy within reach"
        end
        return {score = 0.55, loc = best.loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:SetTargetsForExpectedPrompt{
            casterid = token.charid,
            targets = {{loc = scoringInfo.loc}},
            sleep = movementPause,
            abilityName = "Jump",
        }
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}

--Wall Leap's free strike after the wall jump offers the werewolf's melee free
--strikes; the shared Free Strike handler picks the target.
MonsterAI:RegisterPrompt{
    id = "Werewolf: Wall Jump Free Strike",
    prompts = {"Werewolf:Wall Jump Melee Free Strike"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local generic = MonsterAI.prompts["Free Strike"]
        local result = nil
        if generic ~= nil then
            result = generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
        end
        if result == nil or result.abilityOverride == nil then
            return {decline = true, reason = "no enemy in reach of a melee free strike"}
        end
        return result
    end,
}
