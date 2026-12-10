local mod = dmhub.GetModLoading()

--Animal band AI (Draw Steel Monsters, Animals): Animal, Animal Swarm (its stat
--block's monster type is "Swarm"), Big Animal A and B, Predator A and B.
--
--The band has no Malice features (its monster group's maliceAbilities is empty)
--and no villain actions. What is here:
--  * Animal: Natural Weapon is a self-targeted wrapper (first target, shift up to
--    2, second target, then one roll against both), planned by hand with the
--    prompts it raises answered below. Rush (a second move) closes the distance
--    when the strike is out of reach.
--  * Swarm: Flurry (not fully automated, so the generic AI skips it), Impede once
--    an enemy is next to it, and the Swarm trait's start-of-turn free strikes.
--  * Big Animal A: Toss an adjacent enemy into the air after its strike.
--  * Big Animal B: Trundle as a second move, Animal Rally to a prone ally.
--  * Predators: Ready to Strike before striking, Quick Strike and Swat only
--    against enemies.
--Nature's Spirit and Juke are left to the generic trigger policy (take them).

local movementPause = 0.6
local abilityPause = 0.9

local animalMonsters = {"Animal"}
local swarmMonsters = {"Swarm", "Animal Swarm"}
local predatorMonsters = {"Predator A", "Predator B"}

--Ongoing effects the band's abilities apply (data/objectTables/characterongoingeffects).
local edgeOnNextStrikeEffectId = "21827a29-9af8-46ac-86a0-fc74841584a8"
local impedeEffectId = "4222d45b-f773-4af6-9692-b62bbc20a754"

--Plans made by a move or trigger and read back by the prompts its cast raises,
--keyed by the charid of the creature that answers the prompt. A plan older than
--planLifetime seconds is ignored (its cast never asked).
local planLifetime = 30
local g_naturalWeaponPlans = {}
local g_movePlans = {}

--------------------------------------------------------------------------------
-- Shared helpers.
--------------------------------------------------------------------------------

local function LiveCreature(token)
    return token ~= nil and token.valid and not token.isObject
        and token.properties ~= nil and not token.properties:IsDead()
end

local function LocKey(loc)
    return loc.xyfloorOnly.str
end

local function QualifiedPrompts(monsters, names)
    local result = {}
    for _,monster in ipairs(monsters) do
        for _,name in ipairs(names) do
            result[#result+1] = string.format("%s:%s", monster, name)
        end
    end
    return result
end

local function LiveEnemiesOf(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if MonsterAI.TokenIsLiveCombatant(other) and other.charid ~= token.charid
            and not other:IsFriend(token) then
            result[#result+1] = other
        end
    end
    return result
end

local function EnemyWithin(token, distance)
    for _,enemy in ipairs(LiveEnemiesOf(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= distance then
            return true
        end
    end
    return false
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

--One of the acting creature's abilities, from the list the AI already holds for
--it (so per-ability caches stay warm), else from its properties.
local function FindAbility(ai, token, name)
    local abilities = nil
    if ai:try_get("token") == token then
        abilities = ai:try_get("abilities")
    end
    for _,ability in ipairs(abilities or token.properties:GetActivatedAbilities()) do
        if ability.name == name then
            return ability
        end
    end
    return nil
end

--The house target score: 1 per target, 0.1 per edge, and the slight lean toward
--healthy enemies (MonsterAI.TargetStaminaBias).
local function StrikeTargetScore(target, edges)
    if target.isObject or target.properties == nil then
        return 0.1
    end
    return 1 + (edges or 0)*0.1 + MonsterAI.TargetStaminaBias(target)
end

--Strike targets from loc, best first, without charges.
local function RankedTargets(ai, token, ability, loc)
    local result = {}
    for _,info in ipairs(ai:FindValidTargetsOfStrike(token, ability, loc)) do
        if info.charge == nil then
            result[#result+1] = info
        end
    end
    table.sort(result, function(a, b)
        return StrikeTargetScore(a.token, a.edges) > StrikeTargetScore(b.token, b.edges)
    end)
    return result
end

local function MoveIfNeeded(ai, token, loc)
    if loc ~= nil and not ai:MovementTokenIsAtLoc(token, loc) then
        ai:MoveToken(token, loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(movementPause)
    end
end

--A trigger card's first target (the attacker for Swat, the prone ally for
--Animal Rally).
local function TriggerTargetToken(triggerInfo)
    local targets = triggerInfo:try_get("targets")
    if type(targets) == "table" and type(targets[1]) == "string" then
        return dmhub.GetTokenById(targets[1])
    end
    return nil
end

--Who set a trigger off: the card keeps the event's subject (the creature that
--moved) in its saved symbols, as "charid:<id>" or "tokenid:<id>".
local function TriggerSubjectToken(triggerInfo)
    local saved = triggerInfo:try_get("execSymbols")
    local subject = type(saved) == "table" and saved.subject or nil
    if type(subject) ~= "string" then
        return nil
    end
    local id = string.match(subject, "^charid:(.+)$") or string.match(subject, "^tokenid:(.+)$")
    if id == nil then
        return nil
    end
    return dmhub.GetTokenById(id)
end

local function FreshPlan(plans, charid)
    local plan = plans[charid]
    if plan == nil or dmhub.Time() - plan.time > planLifetime then
        return nil
    end
    return plan
end

--------------------------------------------------------------------------------
-- A second move: Rush (Animal) and Trundle (Big Animal B).
--------------------------------------------------------------------------------

--- Where a "move up to your speed" maneuver should take the creature before its
--- main action. When the strike is out of reach of its own movement but in reach
--- of both moves together, the square on the extra move nearest the strike square
--- (reaches = true). Otherwise, with the main action unspent, the square that
--- gets it at least 2 squares closer to the nearest enemy (reaches = false).
--- nil (with a reason) when the strike already reaches or the move gains nothing.
--- @param ai MonsterAI
--- @param token CharacterToken
--- The plan carries its move score: above a signature (1.0) when the extra move
--- brings the strike into reach (the strike itself is unreachable then, so nothing
--- else competes), just above the generic free strikes (0.2) when it only closes in.
--- @param actionAbility nil|ActivatedAbility the main action the move sets up (affordability)
--- @param planStrike nil|ActivatedAbility the strike to plan with (range and targets)
--- @return nil|{loc: Loc, reaches: boolean, score: number}, nil|string
local function ExtraMovePlan(ai, token, actionAbility, planStrike)
    if actionAbility == nil or planStrike == nil or not actionAbility:CanAfford(token) then
        return nil, "its main action is spent, so there is no strike to move for"
    end
    local movementToken = ai:GetMovementToken(token)
    local props = movementToken.properties
    local extra = props:CurrentMovementSpeed() or 0
    if extra <= 0 then
        return nil, "it has no speed to move with"
    end
    if ai:FindBestMoveToUseStrike(token, planStrike, StrikeTargetScore) ~= nil then
        return nil, "its strike already reaches with its own movement"
    end

    local here = movementToken.loc
    local extraArea = ai:CalculateMovementPaths(token, extra*10)

    --Both moves together: plan the strike over the combined area.
    local remaining = math.max(0, extra - props:DistanceMovedThisTurn())
    local combined = ai:CalculateMovementPaths(token, (remaining + extra)*10)
    local saved = ai.paths
    ai.paths = combined
    local ok, strikeLoc = pcall(ai.FindBestMoveToUseStrike, ai, token, planStrike, StrikeTargetScore)
    ai.paths = saved
    if not ok then
        error(strikeLoc)
    end

    local best = nil
    if strikeLoc ~= nil then
        for _,info in pairs(extraArea) do
            if LocKey(info.loc) ~= LocKey(here) then
                local score = -info.loc:DistanceInTiles(strikeLoc) - (info.cost or 0)*0.001
                if best == nil or score > best.score then
                    best = {loc = info.loc, score = score}
                end
            end
        end
        if best ~= nil then
            return {loc = best.loc, reaches = true, score = 1.1}
        end
        return nil, "no square to move to"
    end

    local enemies = LiveEnemiesOf(token)
    if #enemies == 0 then
        return nil, "no enemy to close on"
    end
    local function NearestEnemy(loc)
        local nearest = nil
        for _,enemy in ipairs(enemies) do
            local distance = loc:DistanceInTiles(enemy.loc)
            if nearest == nil or distance < nearest then
                nearest = distance
            end
        end
        return nearest or 0
    end
    local current = NearestEnemy(here)
    for _,info in pairs(extraArea) do
        if LocKey(info.loc) ~= LocKey(here) then
            local distance = NearestEnemy(info.loc)
            local score = -distance - (info.cost or 0)*0.001
            if best == nil or score > best.score then
                best = {loc = info.loc, score = score, distance = distance}
            end
        end
    end
    if best == nil or current - best.distance < 2 then
        return nil, "the extra move gets it no closer to an enemy"
    end
    return {loc = best.loc, reaches = false, score = 0.3}
end

local function ExecuteExtraMove(ai, token, scoringInfo, ability, targets)
    g_movePlans[token.charid] = {loc = scoringInfo.loc, time = dmhub.Time()}
    ai:ExecuteAbility(token, ability, targets, {sleep = abilityPause})
    g_movePlans[token.charid] = nil
    ai.Sleep(movementPause)
end

--The "move up to your speed" prompt the extra moves and Animal Rally raise goes
--to the square the move or trigger planned. With no plan (a Director cast it by
--hand), the generic relocation answer is used.
local function PlannedMovePrompt(ai, invokerToken, casterToken, abilityClone, symbols, options)
    if casterToken.playerControlled then
        return nil
    end
    local plan = FreshPlan(g_movePlans, casterToken.charid)
    g_movePlans[casterToken.charid] = nil
    if plan == nil or ai:MovementTokenIsAtLoc(casterToken, plan.loc) then
        return nil
    end
    return {targets = {{loc = plan.loc}}}
end

MonsterAI:RegisterPrompt{
    id = "Animal: Planned Move",
    prompts = QualifiedPrompts({"Animal", "Big Animal B"}, {"Move", "Move Speed"}),
    handler = PlannedMovePrompt,
}

--------------------------------------------------------------------------------
-- Animal: Natural Weapon and Rush.
--------------------------------------------------------------------------------

--Natural Weapon is cast on the animal itself. Its behaviors pick the first
--target ("First Natural Weapon Target"), offer a shift of 2 ("Shift"), pick the
--second target ("Second Natural Weapon Strike"), then roll "Natural Weapon
--Strike" once against both marked targets. That last strike (Melee 1, two
--targets) is what the planner aims with.
local g_planningStrikes = setmetatable({}, {__mode = "k"})

local function NaturalWeaponPlanningStrike(ability)
    local cached = g_planningStrikes[ability]
    if cached ~= nil then
        return cached
    end
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        local custom = behavior:try_get("customAbility")
        if custom ~= nil and custom.name == "Natural Weapon Strike" then
            cached = DeepCopy(custom)
            break
        end
    end
    g_planningStrikes[ability] = cached
    return cached
end

--The best enemy in reach of a Natural Weapon target prompt: the planned one when
--it is still legal, else the best-scoring one. Never excludeId.
local function NaturalWeaponTarget(casterToken, abilityClone, symbols, plannedId, excludeId)
    local range = tonumber(abilityClone:GetRange(casterToken.properties, symbols)) or 1
    local function Legal(target)
        return LiveCreature(target) and target.charid ~= excludeId and not target:IsFriend(casterToken)
            and MonsterAI.TargetDistance(casterToken, target) <= range
            and abilityClone:TargetPassesFilter(casterToken, target, symbols or {})
    end
    local planned = plannedId ~= nil and dmhub.GetTokenById(plannedId) or nil
    if planned ~= nil and Legal(planned) then
        return planned
    end
    local best, bestScore = nil, nil
    for _,enemy in ipairs(LiveEnemiesOf(casterToken)) do
        if Legal(enemy) then
            local score = StrikeTargetScore(enemy, 0)
            if bestScore == nil or score > bestScore then
                best, bestScore = enemy, score
            end
        end
    end
    return best
end

--The square within the shift that puts the animal next to an enemy other than
--its first target, the best target first, then the shortest shift. Never a drop
--of 2 squares or more. nil when no shift reaches a second enemy.
local function SecondTargetShift(ai, casterToken, abilityClone, symbols, firstId)
    local range = tonumber(abilityClone:GetRange(casterToken.properties, symbols)) or 2
    local enemies = {}
    for _,enemy in ipairs(LiveEnemiesOf(casterToken)) do
        if enemy.charid ~= firstId then
            enemies[#enemies+1] = enemy
        end
    end
    if #enemies == 0 or range <= 0 then
        return nil
    end
    local here = casterToken.loc
    local reach = range + casterToken.tileSize + 2
    local best = nil
    for _,info in pairs(casterToken:CalculatePathfindingArea(range*10, {"shift"}) or {}) do
        local loc = info.loc
        if LocKey(loc) ~= LocKey(here) and here.altitude - loc.altitude < 2
            and not ai:MovementLocOverlapsCreature(casterToken, loc) then
            for _,enemy in ipairs(enemies) do
                if loc:DistanceInTiles(enemy.loc) <= reach then
                    local distance = ai:TargetDistanceFromLoc(casterToken, enemy, loc)
                    if distance ~= nil and distance <= 1 then
                        local score = StrikeTargetScore(enemy, 0) - (info.cost or 0)*0.001
                        if best == nil or score > best.score then
                            best = {loc = loc, target = enemy, score = score}
                        end
                    end
                end
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Animal: Natural Weapon",
    category = "Main Actions",
    monsters = animalMonsters,
    abilities = {"Natural Weapon"},
    description = "Move next to an enemy, strike it, shift up to 2 to reach a second enemy, and strike that one too.",
    score = function(self, ai, token, ability)
        local strike = NaturalWeaponPlanningStrike(ability)
        if strike == nil then
            return nil, "Natural Weapon has no Natural Weapon Strike to plan with"
        end
        local loc = ai:FindBestMoveToUseStrike(token, strike, StrikeTargetScore)
        if loc == nil then
            return nil, "no enemy is within reach of a move"
        end
        return {score = 1.0, loc = loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local strike = NaturalWeaponPlanningStrike(ability)
        if strike == nil then
            return false
        end
        MoveIfNeeded(ai, token, scoringInfo.loc)
        local targets = RankedTargets(ai, token, strike, ai:GetMovementToken(token).loc)
        if #targets == 0 then
            return false
        end
        g_naturalWeaponPlans[token.charid] = {
            first = targets[1].token.charid,
            second = targets[2] ~= nil and targets[2].token.charid or nil,
            time = dmhub.Time(),
        }
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
        g_naturalWeaponPlans[token.charid] = nil
    end,
}

MonsterAI:RegisterPrompt{
    id = "Animal: First Natural Weapon Target",
    prompts = QualifiedPrompts(animalMonsters, {"First Natural Weapon Target"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if casterToken.playerControlled then
            return nil
        end
        local plan = FreshPlan(g_naturalWeaponPlans, casterToken.charid)
        local target = NaturalWeaponTarget(casterToken, abilityClone, symbols, plan ~= nil and plan.first or nil, nil)
        if target == nil then
            return {decline = true, reason = "no enemy in reach"}
        end
        --A cast that did not come from the move above still gets a plan, so the
        --shift and the second target leave this one out.
        if plan == nil then
            plan = {time = dmhub.Time()}
            g_naturalWeaponPlans[casterToken.charid] = plan
        end
        plan.first = target.charid
        return {targets = {{token = target}}}
    end,
}

MonsterAI:RegisterPrompt{
    id = "Animal: Natural Weapon Shift",
    prompts = QualifiedPrompts(animalMonsters, {"Shift"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if casterToken.playerControlled then
            return nil
        end
        local plan = FreshPlan(g_naturalWeaponPlans, casterToken.charid)
        local firstId = plan ~= nil and plan.first or nil
        --Already next to the second target: no shift needed.
        local second = plan ~= nil and plan.second ~= nil and dmhub.GetTokenById(plan.second) or nil
        if second ~= nil and LiveCreature(second) and second.charid ~= firstId
            and MonsterAI.TargetDistance(casterToken, second) <= 1 then
            return {decline = true, reason = "the second target is already in reach"}
        end
        local shift = SecondTargetShift(ai, casterToken, abilityClone, symbols, firstId)
        if shift == nil then
            return {decline = true, reason = "no shift reaches a second enemy"}
        end
        if plan ~= nil then
            plan.second = shift.target.charid
        end
        ai:LogDecision("ANIMAL SHIFT", {
            actor = ai.TokenLogName(casterToken),
            loc = MonsterAI.LocLogName(shift.loc),
            targets = ai.TargetsLogName({{token = shift.target}}),
        })
        return {targets = {{loc = shift.loc}}}
    end,
}

MonsterAI:RegisterPrompt{
    id = "Animal: Second Natural Weapon Strike",
    prompts = QualifiedPrompts(animalMonsters, {"Second Natural Weapon Strike"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if casterToken.playerControlled then
            return nil
        end
        local plan = FreshPlan(g_naturalWeaponPlans, casterToken.charid)
        local firstId = plan ~= nil and plan.first or nil
        local target = NaturalWeaponTarget(casterToken, abilityClone, symbols, plan ~= nil and plan.second or nil, firstId)
        if target == nil then
            return {decline = true, reason = "no second enemy in reach"}
        end
        return {targets = {{token = target}}}
    end,
}

MonsterAI:RegisterMove{
    id = "Animal: Rush",
    category = "Maneuvers",
    monsters = animalMonsters,
    --Natural Weapon is looked up, not listed: a listed ability counts as this move's.
    abilities = {"Rush"},
    description = "Rush to bring Natural Weapon into reach when the animal's own movement falls short, or to close in when nothing is in reach.",
    score = function(self, ai, token, rush)
        local naturalWeapon = FindAbility(ai, token, "Natural Weapon")
        if naturalWeapon == nil then
            return nil, "it has no Natural Weapon"
        end
        local plan, reason = ExtraMovePlan(ai, token, naturalWeapon, NaturalWeaponPlanningStrike(naturalWeapon))
        if plan == nil then
            return nil, reason
        end
        return plan
    end,
    execute = function(self, ai, token, scoringInfo, rush)
        --Rush itself targets the square; the move it invokes asks for it again.
        ExecuteExtraMove(ai, token, scoringInfo, rush, {{loc = scoringInfo.loc}})
    end,
}

--------------------------------------------------------------------------------
-- Swarm: Flurry, Impede and the Swarm trait.
--------------------------------------------------------------------------------

--Flurry is marked not fully automated (the pull into the swarm deals damage only
--at the Director's say), so the generic AI skips it; it is a plain two-target
--melee strike otherwise. Its pull goes to the generic Pull! handler.
MonsterAI:RegisterMove{
    id = "Swarm: Flurry",
    category = "Main Actions",
    monsters = swarmMonsters,
    abilities = {"Flurry"},
    description = "The swarm's signature strike against up to two adjacent enemies.",
    score = function(self, ai, token, ability)
        local loc = ai:FindBestMoveToUseStrike(token, ability, StrikeTargetScore)
        if loc == nil then
            return nil, "no enemy is within reach of a move"
        end
        return {score = 1.0, loc = loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        MoveIfNeeded(ai, token, scoringInfo.loc)
        local targets = RankedTargets(ai, token, ability, ai:GetMovementToken(token).loc)
        if #targets == 0 then
            return false
        end
        ai:ExecuteAbility(token, ability, targets, {sleep = abilityPause})
    end,
}

--Impede makes the squares within 1 of the swarm difficult terrain for enemies
--until its next turn. Worth it once an enemy is next to the swarm; scored under
--Flurry so the swarm moves and strikes first.
MonsterAI:RegisterMove{
    id = "Swarm: Impede",
    category = "Maneuvers",
    monsters = swarmMonsters,
    abilities = {"Impede"},
    description = "Make the swarm's surroundings difficult terrain for enemies once an enemy is next to it.",
    score = function(self, ai, token, ability)
        if HasOngoingEffect(token, impedeEffectId) then
            return nil, "Impede is already up"
        end
        local count = 0
        for _,enemy in ipairs(LiveEnemiesOf(token)) do
            if MonsterAI.TargetDistance(token, enemy) <= 1 then
                count = count + 1
            end
        end
        if count == 0 then
            return nil, "no enemy is next to the swarm"
        end
        return {score = 0.55 + 0.05*math.min(3, count)}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--The Swarm trait's start-of-turn free strikes arrive as the standard "Make Free
--Strike" chooser, limited to the creature whose space the swarm shares. The
--shared free strike chooser honors that limit.
MonsterAI:RegisterPrompt{
    id = "Swarm: Make Free Strike",
    prompts = QualifiedPrompts(swarmMonsters, {"Make Free Strike"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if casterToken.playerControlled then
            return nil
        end
        local generic = MonsterAI.prompts["Free Strike"]
        if generic == nil then
            return nil
        end
        return generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
    end,
}

--------------------------------------------------------------------------------
-- Big Animal A: Toss.
--------------------------------------------------------------------------------

--Toss vertical slides an adjacent creature up to 3 squares. Only enemies: the
--ally version (a free strike, then a safe fall) is not automated. Scored under
--the signature strike, so the animal strikes first and tosses after.
MonsterAI:RegisterMove{
    id = "Big Animal A: Toss",
    category = "Maneuvers",
    monsters = {"Big Animal A"},
    abilities = {"Toss"},
    description = "Toss an adjacent enemy no bigger than the animal into the air to fall.",
    score = function(self, ai, token, ability)
        local loc = ai:FindBestMoveToUseStrike(token, ability, StrikeTargetScore)
        if loc == nil then
            return nil, "no enemy it can lift is within reach of a move"
        end
        return {score = 0.6, loc = loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        MoveIfNeeded(ai, token, scoringInfo.loc)
        local targets = RankedTargets(ai, token, ability, ai:GetMovementToken(token).loc)
        if #targets == 0 then
            return false
        end
        ai:ExecuteAbility(token, ability, {targets[1]}, {sleep = abilityPause})
    end,
}

--Toss and Swat move their target through the standard forced-movement abilities,
--whose prompts have no generic handler under these names. The generic Push! and
--Slide! handlers aim them for the most damage (walls, other creatures, the fall).
local function GenericForcedMovePrompt(genericName)
    return function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local generic = MonsterAI.prompts[genericName]
        if generic == nil then
            return nil
        end
        return generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
    end
end

MonsterAI:RegisterPrompt{
    id = "Big Animal A: Toss Slide",
    prompts = {"Big Animal A:Forced Movement: Vertical Slide"},
    handler = GenericForcedMovePrompt("Slide!"),
}

--------------------------------------------------------------------------------
-- Big Animal B: Trundle and Animal Rally.
--------------------------------------------------------------------------------

MonsterAI:RegisterMove{
    id = "Big Animal B: Trundle",
    category = "Maneuvers",
    monsters = {"Big Animal B"},
    --Natural Weapon is looked up, not listed: a listed ability counts as this move's,
    --and the generic AI plays Big Animal B's Natural Weapon.
    abilities = {"Trundle"},
    description = "Trundle to bring Natural Weapon into reach when the animal's own movement falls short, or to close in when nothing is in reach.",
    score = function(self, ai, token, trundle)
        local naturalWeapon = FindAbility(ai, token, "Natural Weapon")
        local plan, reason = ExtraMovePlan(ai, token, naturalWeapon, naturalWeapon)
        if plan == nil then
            return nil, reason
        end
        return plan
    end,
    execute = function(self, ai, token, scoringInfo, trundle)
        ExecuteExtraMove(ai, token, scoringInfo, trundle, nil)
    end,
}

--The square within the animal's speed next to the prone ally, the fewest
--adjacent enemies first, then the shortest move. nil when none is reachable.
local function RallySquare(ai, token, ally)
    local speed = token.properties:CurrentMovementSpeed() or 0
    if speed <= 0 then
        return nil
    end
    local enemies = LiveEnemiesOf(token)
    local here = token.loc
    local reach = token.tileSize + ally.tileSize + 1
    local best = nil
    for _,info in pairs(token:CalculatePathfindingArea(speed*10, {}) or {}) do
        local loc = info.loc
        if LocKey(loc) ~= LocKey(here) and loc:DistanceInTiles(ally.loc) <= reach
            and not ai:MovementLocOverlapsCreature(token, loc) then
            local distance = ai:TargetDistanceFromLoc(token, ally, loc)
            if distance ~= nil and distance <= 1 then
                local adjacentEnemies = 0
                for _,enemy in ipairs(enemies) do
                    if loc:DistanceInTiles(enemy.loc) <= reach then
                        local enemyDistance = ai:TargetDistanceFromLoc(token, enemy, loc)
                        if enemyDistance ~= nil and enemyDistance <= 1 then
                            adjacentEnemies = adjacentEnemies + 1
                        end
                    end
                end
                local score = -adjacentEnemies - (info.cost or 0)*0.001
                if best == nil or score > best.score then
                    best = {loc = loc, score = score}
                end
            end
        end
    end
    return best ~= nil and best.loc or nil
end

--Animal Rally: when an ally is knocked prone, the animal moves next to it and the
--ally stands and climbs on. Only for an ally that fits a saddle (size 1), a square
--next to it within the animal's speed, and not for a minion while an enemy is
--next to the animal (the move would draw an opportunity attack for little).
MonsterAI:RegisterTrigger{
    id = "Big Animal B: Animal Rally",
    monsters = {"Big Animal B"},
    abilities = {"Animal Rally"},
    description = "Move next to a prone ally that can ride, so it stands and climbs on.",
    handler = function(ai, token, triggerInfo)
        local ally = TriggerTargetToken(triggerInfo)
        if ally == nil or not LiveCreature(token) or not LiveCreature(ally) or ally.charid == token.charid
            or not ally:IsFriend(token) then
            return {dismiss = true}
        end
        if ally.tileSize > 1 then
            return {dismiss = true}
        end
        if ally.properties.minion and EnemyWithin(token, 1) then
            return {dismiss = true}
        end
        local loc = RallySquare(ai, token, ally)
        if loc == nil then
            return {dismiss = true}
        end
        g_movePlans[token.charid] = {loc = loc, time = dmhub.Time()}
        return {activate = true}
    end,
}

--------------------------------------------------------------------------------
-- Predators: Ready to Strike, Quick Strike, Swat.
--------------------------------------------------------------------------------

--Ready to Strike gives an edge on the predator's next strike. Used first when its
--Natural Weapon will land this turn; otherwise still used (the edge waits for the
--next strike, a Quick Strike included), but after anything better.
MonsterAI:RegisterMove{
    id = "Predator: Ready to Strike",
    category = "Maneuvers",
    monsters = predatorMonsters,
    abilities = {"Ready to Strike"},
    description = "Roar for an edge on the next strike, before striking when a strike reaches this turn.",
    score = function(self, ai, token, ability)
        if HasOngoingEffect(token, edgeOnNextStrikeEffectId) then
            return nil, "it already has an edge on its next strike"
        end
        local strike = FindAbility(ai, token, "Natural Weapon")
        if strike ~= nil and strike:CanAfford(token)
            and ai:FindBestMoveToUseStrike(token, strike, StrikeTargetScore) ~= nil then
            return {score = 1.5}
        end
        return {score = 0.45}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--Quick Strike fires when any creature ends a move next to the predator, allies
--included. Its free strike goes at that creature, so only take it for an enemy.
MonsterAI:RegisterTrigger{
    id = "Predator: Quick Strike",
    monsters = predatorMonsters,
    abilities = {"Quick Strike"},
    description = "Free strike an enemy that moves next to the predator; never an ally.",
    handler = function(ai, token, triggerInfo)
        local subject = TriggerSubjectToken(triggerInfo)
        if LiveCreature(token) and subject ~= nil and subject.valid and subject.charid ~= token.charid
            and not subject:IsFriend(token) and MonsterAI.TargetDistance(token, subject) <= 1 then
            return {activate = true}
        end
        return {dismiss = true}
    end,
}

--Swat pushes whoever damaged the predator from within 1. An ally's area can set
--it off too, so only push an enemy (or an object).
MonsterAI:RegisterTrigger{
    id = "Predator B: Swat",
    monsters = {"Predator B"},
    abilities = {"Swat"},
    description = "Push an enemy that damaged the predator up to 5 squares; never an ally.",
    handler = function(ai, token, triggerInfo)
        local attacker = TriggerTargetToken(triggerInfo)
        if not LiveCreature(token) then
            return {dismiss = true}
        end
        if attacker ~= nil and attacker.valid and not attacker.isObject
            and (attacker.charid == token.charid or attacker:IsFriend(token)) then
            return {dismiss = true}
        end
        return {activate = true}
    end,
}

MonsterAI:RegisterPrompt{
    id = "Predator B: Swat Push",
    prompts = {"Predator B:Forced Movement: Push"},
    handler = GenericForcedMovePrompt("Push!"),
}
