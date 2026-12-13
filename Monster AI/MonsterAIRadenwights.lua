local mod = dmhub.GetModLoading()

--------------------------------------------------------------------------------
-- Radenwight band AI: the band's Malice (Trouser Cut, Rat Race), the
-- Radenwight Maestro's villain actions, the Ratcrobat's En Garde wrapper and
-- the Piper's Musical Suggestion slide, and the Ratcrobat's Over Here, Thanks.
-- Ready Rodent, Piercing Trill's heal and the Piper's end-of-turn trigger are
-- left to the generic monster fallbacks. Rally the Rodents (Malice) has no AI:
-- it is implementation 2 (its wall blocks the radenwights too).
--------------------------------------------------------------------------------

local radenwightGroup = {"Radenwight"}

local radenwightMonsters = {
    "Radenwight Bruxer", "Radenwight Maestro", "Radenwight Mischiever", "Radenwight Piper",
    "Radenwight Ratcrobat", "Radenwight Redeye", "Radenwight Scrapper", "Radenwight Sidekick",
    "Radenwight Swiftpaw",
}

local abilityPause = 1.0
local movementPause = 0.6

local function LiveCreature(token)
    return token ~= nil and token.valid and not token.isObject and token.properties ~= nil
        and not token.properties:IsDead()
end

--Not IsFriend: it counts every Director-controlled creature, so it calls an unowned hero a friend.
local function IsHostile(token, other)
    return not dmhub.TokensAreFriendly(token, other)
end

local function IsMinion(token)
    return token.properties.minion == true
end

--pcall: hero properties raise on a read of the monster-only keywords field.
local function HasKeyword(token, keyword)
    local keywords = nil
    pcall(function() keywords = token.properties.keywords end)
    return type(keywords) == "table" and keywords[keyword] == true
end

local function IsRadenwight(token)
    return LiveCreature(token) and HasKeyword(token, "Radenwight")
end

local function QualifiedPrompts(names)
    local result = {}
    for _,monsterType in ipairs(radenwightMonsters) do
        for _,name in ipairs(names) do
            result[#result+1] = monsterType .. ":" .. name
        end
    end
    return result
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

--Will the creature still act this round (its turn is now or still to come)?
local function StillToAct(token)
    local queue = dmhub.initiativeQueue
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    if queue == nil or initiativeid == nil or queue.entries[initiativeid] == nil then
        return false
    end
    return queue.entries[initiativeid].round <= queue.round
end

--Enemies next to mover were it standing on loc.
local function AdjacentEnemiesAt(ai, mover, loc, enemies)
    local count = 0
    for _,enemy in ipairs(enemies) do
        local distance = ai:TargetDistanceFromLoc(mover, enemy, loc)
        if distance ~= nil and distance <= 1 then
            count = count + 1
        end
    end
    return count
end

--Granted free strikes arrive as the standard "Make Free Strike" chooser (Rondo
--of Rat); the shared free strike handler picks the strike and the target.
MonsterAI:RegisterPrompt{
    id = "Radenwight: Make Free Strike",
    prompts = QualifiedPrompts({"Make Free Strike"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if casterToken.playerControlled then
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

--------------------------------------------------------------------------------
-- Malice: Trouser Cut (3, the caster's main action). A 7/10/13 strike with a
-- push and a taunt, made by a radenwight already next to an enemy.
--------------------------------------------------------------------------------

local function FindTrouserCut(token)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == "Trouser Cut" and ability.categorization == "Malice" then
            return ability
        end
    end
end

local function AdjacentTargets(token, ability, enemies)
    local result = {}
    for _,enemy in ipairs(enemies) do
        if LiveCreature(enemy) and MonsterAI.TargetDistance(token, enemy) <= ability:GetRange(token.properties)
            and ability:TargetPassesFilter(token, enemy, {}) then
            result[#result+1] = enemy
        end
    end
    table.sort(result, function(a, b) return DefaultTargetScore(a) > DefaultTargetScore(b) end)
    return result
end

MonsterAI:RegisterMaliceAbility{
    id = "Radenwight Malice: Trouser Cut",
    monsterGroups = radenwightGroup,
    abilities = {"Trouser Cut"},
    description = "Spend 3 Malice for a radenwight already next to an enemy to strike with Trouser Cut as its main action (best for a minion, whose own strike is weak).",
    score = function(self, ai, token, ability, context)
        local best = nil
        for _,actor in ipairs(context.actingTokens or {}) do
            local actorAbility = IsRadenwight(actor) and FindTrouserCut(actor) or nil
            if actorAbility ~= nil and actorAbility:CanAfford(actor) then
                local targets = AdjacentTargets(actor, actorAbility, context.enemyTokens or {})
                if #targets > 0 then
                    --A minion's own strike is 2-5 damage, so the upgrade is bigger.
                    local value = cond(IsMinion(actor), 0.72, 0.66)
                    if best == nil or value > best.value then
                        best = {actor = actor, target = targets[1], value = value}
                    end
                end
            end
        end
        if best == nil then
            return nil, "no radenwight acting now is next to an enemy"
        end
        return {score = best.value, actor = best.actor, target = best.target}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local actor = scoringInfo.actor
        local target = scoringInfo.target
        if not LiveCreature(actor) or not LiveCreature(target) then
            return
        end
        local actorAbility = FindTrouserCut(actor) or ability
        ai:RunWithTokenControl(actor, function()
            ai:ExecuteAbility(actor, actorAbility, {{token = target}}, {sleep = abilityPause, symbols = {mode = 1}})
        end)
    end,
}

--------------------------------------------------------------------------------
-- Malice: Rat Race (5). Every radenwight shifts its speed; each that ends next
-- to another radenwight free strikes every enemy next to it.
--------------------------------------------------------------------------------

local function RatRaceRadenwights(token, ability)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and not other.playerControlled and not IsHostile(token, other)
            and ability:TargetPassesFilter(token, other, {}) then
            result[#result+1] = other
        end
    end
    return result
end

--Plans each radenwight's shift in cast order. A square only counts when
--another radenwight (where it will end up) is next to it.
local function PlanRatRace(ai, token, ability)
    local racers = RatRaceRadenwights(token, ability)
    local enemies = EnemiesOf(token)
    --Where each radenwight will stand: its own square until it is planned.
    local finalLoc = {}
    local claimed = {}
    for _,racer in ipairs(racers) do
        finalLoc[racer.charid] = racer.loc
        claimed[racer.loc.xyfloorOnly.str] = racer.charid
    end
    local function NextToRacer(mover, loc)
        for _,other in ipairs(racers) do
            if other.charid ~= mover.charid then
                local otherLoc = finalLoc[other.charid]
                local distance = nil
                ai:ExecuteWithTheoreticalMovementLoc(other, otherLoc, function()
                    distance = ai:TargetDistanceFromLoc(mover, other, loc)
                end)
                if distance ~= nil and distance <= 1 then
                    return true
                end
            end
        end
        return false
    end

    local plans = {}
    local total = 0
    for _,racer in ipairs(racers) do
        local speed = racer.properties:CurrentMovementSpeed() or 0
        local hereStrikes = 0
        if NextToRacer(racer, racer.loc) then
            hereStrikes = AdjacentEnemiesAt(ai, racer, racer.loc, enemies)
        end
        local best = {loc = racer.loc, strikes = hereStrikes, value = hereStrikes}
        for _,info in pairs(racer:CalculatePathfindingArea(speed*10, {"shift"})) do
            local key = info.loc.xyfloorOnly.str
            if claimed[key] == nil then
                local strikes = AdjacentEnemiesAt(ai, racer, info.loc, enemies)
                if strikes > 0 and NextToRacer(racer, info.loc) then
                    local value = strikes - (info.cost or 0)*0.001
                    if value > best.value then
                        best = {loc = info.loc, strikes = strikes, value = value}
                    end
                end
            end
        end
        claimed[racer.loc.xyfloorOnly.str] = nil
        claimed[best.loc.xyfloorOnly.str] = racer.charid
        finalLoc[racer.charid] = best.loc
        plans[#plans+1] = {token = racer, loc = best.loc}
        total = total + best.strikes*cond(IsMinion(racer), 0.6, 1)
    end
    return plans, total
end

MonsterAI:RegisterMaliceAbility{
    id = "Radenwight Malice: Rat Race",
    monsterGroups = radenwightGroup,
    abilities = {"Rat Race"},
    description = "Spend 5 Malice when the planned shifts give the radenwights at least three free strikes (minions count 0.6).",
    score = function(self, ai, token, ability, context)
        local plans, total = PlanRatRace(ai, token, ability)
        if total < 3 then
            return nil, string.format("only %.1f free strikes from the race", total)
        end
        return {score = math.min(0.9, 0.66 + (total - 3)*0.04), plans = plans}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local targets = {}
        for _,plan in ipairs(scoringInfo.plans or {}) do
            if LiveCreature(plan.token) then
                --the generic Shift prompt takes this square; its own square means no shift.
                MonsterAI.plannedShiftDestinations[plan.token.charid] = plan.loc
                targets[#targets+1] = {token = plan.token}
            end
        end
        local area = dmhub.CalculateShape{shape = "map", token = token}
        local ok, err = ai:RunYieldingFunction(function()
            ai:ExecuteAbility(token, DeepCopy(ability), targets, {
                sleep = abilityPause,
                symbols = {targetArea = area},
                targetArea = area,
            })
        end)
        for _,targetInfo in ipairs(targets) do
            MonsterAI.plannedShiftDestinations[targetInfo.token.charid] = nil
        end
        if not ok then
            error(err, 0)
        end
    end,
}

--------------------------------------------------------------------------------
-- Radenwight Maestro villain actions.
--------------------------------------------------------------------------------

local maestroMonster = {"Radenwight Maestro"}

--The square ally should shift to with speed squares: next to an enemy and to
--another radenwight (Ready Rodent) while it still acts this round. nil when
--no square beats where it stands.
local function PlanOvertureShift(ai, ally, enemies)
    if not StillToAct(ally) then
        return nil
    end
    local here = AdjacentEnemiesAt(ai, ally, ally.loc, enemies)
    if here > 0 then
        return nil
    end
    local speed = ally.properties:CurrentMovementSpeed() or 0
    local best = nil
    for _,info in pairs(ally:CalculatePathfindingArea(speed*10, {"shift"})) do
        local adjacent = AdjacentEnemiesAt(ai, ally, info.loc, enemies)
        if adjacent > 0 then
            local friends = 0
            for _,other in ipairs(dmhub.allTokens) do
                if other.charid ~= ally.charid and IsRadenwight(other) and not IsHostile(ally, other)
                    and ai:TargetDistanceFromLoc(ally, other, info.loc) <= 1 then
                    friends = friends + 1
                end
            end
            local value = 1 + math.min(2, friends)*0.2 - (info.cost or 0)*0.001
            if best == nil or value > best.value then
                best = {loc = info.loc, value = value}
            end
        end
    end
    return best
end

--Overture plans by ally charid, held while the cast runs: a square to shift
--to, or nil for the Defend action.
local overturePlans = {}

local overtureShiftMode = 1
local overtureDefendMode = 2

local function OvertureAllies(token, ability)
    local result = {}
    local range = ability:GetRange(token.properties)
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and not other.playerControlled and not IsHostile(token, other)
            and MonsterAI.TargetDistance(token, other) <= range
            and ability:TargetPassesFilter(token, other, {}) then
            result[#result+1] = other
        end
    end
    return result
end

MonsterAI:RegisterVillainAction{
    id = "Radenwight Maestro: Overture",
    monsters = maestroMonster,
    abilities = {"Overture"},
    description = "Allies within 10 that still act this round shift next to an enemy; the rest take the Defend action.",
    score = function(self, ai, token, ability, context)
        local enemies = EnemiesOf(token)
        local shifting = 0
        local allies = OvertureAllies(token, ability)
        for _,ally in ipairs(allies) do
            if PlanOvertureShift(ai, ally, enemies) ~= nil then
                shifting = shifting + cond(IsMinion(ally), 0.5, 1)
            end
        end
        if #allies == 0 then
            return nil, "no ally within 10"
        end
        return {score = math.min(0.95, 0.3 + shifting*0.15)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local enemies = EnemiesOf(token)
        for _,ally in ipairs(OvertureAllies(token, ability)) do
            local plan = PlanOvertureShift(ai, ally, enemies)
            overturePlans[ally.charid] = {loc = plan ~= nil and plan.loc or nil}
        end
        local ok, err = ai:RunYieldingFunction(function()
            ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
        end)
        for charid,_ in pairs(overturePlans) do
            MonsterAI.plannedShiftDestinations[charid] = nil
        end
        overturePlans = {}
        if not ok then
            error(err, 0)
        end
    end,
}

--Overture's choice for each ally: Shift Speed toward its planned square, or Defend.
MonsterAI:RegisterPrompt{
    id = "Radenwight Maestro: Overture Choice",
    prompts = {"Radenwight Maestro:Invoked Ability"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local plan = overturePlans[casterToken.charid]
        if plan == nil or abilityClone.targetType ~= "self" then
            return nil
        end
        overturePlans[casterToken.charid] = nil
        if plan.loc ~= nil then
            MonsterAI.plannedShiftDestinations[casterToken.charid] = plan.loc
            symbols.mode = overtureShiftMode
        else
            symbols.mode = overtureDefendMode
        end
        return {targets = {{token = casterToken}}}
    end,
}

MonsterAI:RegisterVillainAction{
    id = "Radenwight Maestro: Solo Act",
    monsters = maestroMonster,
    abilities = {"Solo Act"},
    description = "Empower the ally within 15 that will do the most with it: a non-minion still to act that can reach an enemy with doubled speed.",
    score = function(self, ai, token, ability, context)
        local range = ability:GetRange(token.properties)
        local enemies = EnemiesOf(token)
        local best = nil
        for _,ally in ipairs(dmhub.allTokens) do
            if LiveCreature(ally) and ally.charid ~= token.charid and not ally.playerControlled
                and not IsHostile(token, ally) and MonsterAI.TargetDistance(token, ally) <= range
                and ability:TargetPassesFilter(token, ally, {}) then
                local nearest = NearestDistance(ally, enemies)
                local speed = ally.properties:CurrentMovementSpeed() or 0
                local value = cond(IsMinion(ally), 0.2, 0.5)
                if nearest ~= nil and nearest <= speed*2 + StrikeReach(ally) then
                    value = value + 0.2
                end
                if StillToAct(ally) then
                    value = value + 0.15
                end
                if best == nil or value > best.value then
                    best = {target = ally, value = value}
                end
            end
        end
        if best == nil then
            return nil, "no ally within 15"
        end
        return {score = math.min(0.9, best.value), target = best.target}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        if LiveCreature(scoringInfo.target) then
            ai:ExecuteAbility(token, ability, {{token = scoringInfo.target}}, {sleep = abilityPause})
        end
    end,
}

--Rondo of Rat raises dead radenwights from this encounter (as Rise, My
--Minions does for the human death cultist: the corpses are the targets).
local function DiedThisEncounter(corpse)
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden or corpse.objectInstance == nil then
        return false
    end
    local component = corpse.objectInstance:GetComponent("Corpse")
    local deadToken = component ~= nil and component.properties:DeadCreatureToken() or nil
    if deadToken == nil then
        return false
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(deadToken)
    return initiativeid ~= nil and q.entries[initiativeid] ~= nil
end

local function RondoCorpses(token, ability)
    local range = ability:GetRange(token.properties)
    local result = {}
    for _,corpse in ipairs(dmhub.allObjectTokens) do
        if corpse.valid and corpse.isCorpse and token:Distance(corpse) <= range
            and DiedThisEncounter(corpse) and ability:TargetPassesFilter(token, corpse, {}) then
            result[#result+1] = corpse
        end
    end
    return result
end

MonsterAI:RegisterVillainAction{
    id = "Radenwight Maestro: Rondo of Rat",
    monsters = maestroMonster,
    abilities = {"Rondo of Rat"},
    description = "Raise the dead radenwights within 10 for one free strike each, when at least one lies next to an enemy.",
    score = function(self, ai, token, ability, context)
        local enemies = EnemiesOf(token)
        local striking = 0
        local corpses = RondoCorpses(token, ability)
        for _,corpse in ipairs(corpses) do
            for _,enemy in ipairs(enemies) do
                if enemy:Distance(corpse) <= 1 then
                    striking = striking + 1
                    break
                end
            end
        end
        if striking == 0 then
            return nil, "no dead radenwight lies next to an enemy"
        end
        return {score = math.min(0.95, 0.35 + striking*0.15)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local targets = {}
        for _,corpse in ipairs(RondoCorpses(token, ability)) do
            targets[#targets+1] = {token = corpse}
        end
        if #targets == 0 then
            return
        end
        local area = dmhub.CalculateShape{
            shape = "RadiusFromCreature",
            token = token,
            radius = ability:GetRange(token.properties),
            checklos = false,
        }
        ai:ExecuteAbility(token, ability, targets, {
            sleep = abilityPause,
            symbols = {targetArea = area},
            targetArea = area,
        })
    end,
}

--------------------------------------------------------------------------------
-- Radenwight Ratcrobat: En Garde is a self wrapper (mark a first target, shift
-- 2, mark a second, one power roll against both, shift 1), so the generic AI
-- never plans it. Its prompts follow the plan below.
--------------------------------------------------------------------------------

local ratcrobatMonster = {"Radenwight Ratcrobat"}

--En Garde plans by ratcrobat charid while the cast runs.
local enGardePlans = {}

local function AdjacentEnemies(ai, token, enemies, except)
    local result = {}
    for _,enemy in ipairs(enemies) do
        if (except == nil or enemy.charid ~= except) and MonsterAI.TargetDistance(token, enemy) <= 1 then
            result[#result+1] = enemy
        end
    end
    table.sort(result, function(a, b) return DefaultTargetScore(a) > DefaultTargetScore(b) end)
    return result
end

MonsterAI:RegisterMove{
    id = "Radenwight Ratcrobat: En Garde",
    category = "Main Actions",
    monsters = ratcrobatMonster,
    abilities = {"En Garde"},
    description = "Move next to an enemy, mark it, shift 2 to a second enemy, strike both, then shift 1 away.",
    score = function(self, ai, token, ability)
        local enemies = EnemiesOf(token)
        local best = nil
        for _,info in pairs(ai.paths or {}) do
            local first = nil
            for _,enemy in ipairs(enemies) do
                local distance = ai:TargetDistanceFromLoc(token, enemy, info.loc)
                if distance ~= nil and distance <= 1 and (first == nil or DefaultTargetScore(enemy) > DefaultTargetScore(first)) then
                    first = enemy
                end
            end
            if first ~= nil then
                --a second enemy within 3 can be reached with the 2-square shift.
                local second = false
                for _,enemy in ipairs(enemies) do
                    local distance = ai:TargetDistanceFromLoc(token, enemy, info.loc)
                    if enemy.charid ~= first.charid and distance ~= nil and distance <= 3 then
                        second = true
                        break
                    end
                end
                local value = cond(second, 1.1, 0.95) - (info.cost or 0)*0.0001
                if best == nil or value > best.value then
                    best = {loc = info.loc, value = value}
                end
            end
        end
        if best == nil then
            return nil, "no enemy reachable"
        end
        return {score = best.value, loc = best.loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        if not ai:MovementTokenIsAtLoc(token, scoringInfo.loc) then
            ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
            ai.Sleep(movementPause)
        end
        if #AdjacentEnemies(ai, token, EnemiesOf(token), nil) == 0 then
            return
        end
        enGardePlans[token.charid] = {phase = "first"}
        local ok, err = ai:RunYieldingFunction(function()
            ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
        end)
        enGardePlans[token.charid] = nil
        if not ok then
            error(err, 0)
        end
    end,
}

MonsterAI:RegisterPrompt{
    id = "Radenwight Ratcrobat: En Garde Targets",
    prompts = {"Radenwight Ratcrobat:En Garde First Target", "Radenwight Ratcrobat:En Garde Second Target"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local plan = enGardePlans[casterToken.charid]
        if plan == nil then
            return nil
        end
        local enemies = EnemiesOf(casterToken)
        if abilityClone.name == "En Garde First Target" then
            local candidates = AdjacentEnemies(ai, casterToken, enemies, nil)
            plan.phase = "shift1"
            if #candidates == 0 then
                return {targets = {}}
            end
            plan.first = candidates[1].charid
            return {targets = {{token = candidates[1]}}}
        end
        plan.phase = "shift2"
        local candidates = AdjacentEnemies(ai, casterToken, enemies, plan.first)
        if #candidates == 0 then
            --only the first target is in reach: mark it again (it is struck once).
            candidates = AdjacentEnemies(ai, casterToken, enemies, nil)
        end
        if #candidates == 0 then
            return {targets = {}}
        end
        return {targets = {{token = candidates[1]}}}
    end,
}

--En Garde's shifts: the first goes next to a second enemy, the last steps
--away (the generic shift choice). Other ratcrobat shifts fall through.
MonsterAI:RegisterPrompt{
    id = "Radenwight Ratcrobat: En Garde Shift",
    prompts = {"Radenwight Ratcrobat:Shift"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local plan = enGardePlans[casterToken.charid]
        if plan == nil then
            return nil
        end
        if plan.phase == "shift1" then
            plan.phase = "second"
            local enemies = EnemiesOf(casterToken)
            local range = abilityClone:GetRange(casterToken.properties, symbols)
            local best = nil
            for _,info in pairs(casterToken:CalculatePathfindingArea(range*10, {"shift"})) do
                for _,enemy in ipairs(enemies) do
                    if enemy.charid ~= plan.first then
                        local distance = ai:TargetDistanceFromLoc(casterToken, enemy, info.loc)
                        if distance ~= nil and distance <= 1 then
                            local value = DefaultTargetScore(enemy) - (info.cost or 0)*0.001
                            if best == nil or value > best.value then
                                best = {loc = info.loc, value = value}
                            end
                        end
                    end
                end
            end
            if best == nil or ai:MovementTokenIsAtLoc(casterToken, best.loc) then
                return {targets = {}}
            end
            return {targets = {{loc = best.loc}}}
        end
        plan.phase = "done"
        local loc = MonsterAI.BestShiftDestination(ai, casterToken, abilityClone)
        if loc == nil then
            return {decline = true, reason = "no square to step away to"}
        end
        return {targets = {{loc = loc}}}
    end,
}

--------------------------------------------------------------------------------
-- Radenwight Piper: Musical Suggestion slides an adjacent creature 2 through
-- the standard forced slide; the generic Slide! chooser picks the landing.
--------------------------------------------------------------------------------

MonsterAI:RegisterPrompt{
    id = "Radenwight Piper: Musical Suggestion Slide",
    prompts = {"Radenwight Piper:Forced Movement: Slide"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local generic = MonsterAI.prompts["Slide!"]
        if generic ~= nil then
            return generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
        end
    end,
}

--------------------------------------------------------------------------------
-- Radenwight Ratcrobat: Over Here, Thanks (maneuver) slides an adjacent enemy
-- 3, then lets the ratcrobat shift into a square the enemy left. Used before En
-- Garde, while an enemy is still adjacent, and only when the slide can hurt it
-- (a collision); a slide that only moves the enemy is not worth breaking the
-- ratcrobat's own reach for.
--------------------------------------------------------------------------------

local overHereScore = 1.15
local overHereSlide = 3

--Over Here plans by ratcrobat charid while the cast runs: the squares the
--target stood on before the slide.
local overHerePlans = {}

local function OverHereTarget(token, ability)
    local best = nil
    for _,enemy in ipairs(EnemiesOf(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= ability:GetRange(token.properties)
            and ability:TargetPassesFilter(token, enemy, {}) then
            local damage = MonsterAI.BestForcedMoveDamage(token, enemy, "slide", overHereSlide) or 0
            if damage >= 1 and (best == nil or damage > best.damage) then
                best = {target = enemy, damage = damage}
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Radenwight Ratcrobat: Over Here, Thanks",
    category = "Maneuvers",
    monsters = ratcrobatMonster,
    abilities = {"Over Here, Thanks"},
    description = "Slide an adjacent enemy 3 into something that hurts it, then step into its square if that puts the ratcrobat next to more enemies.",
    score = function(self, ai, token, ability)
        local plan = OverHereTarget(token, ability)
        if plan == nil then
            return nil, "no adjacent enemy the slide can hurt"
        end
        return {score = overHereScore, target = plan.target, damage = plan.damage}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local target = scoringInfo.target
        if not LiveCreature(target) or MonsterAI.TargetDistance(token, target) > ability:GetRange(token.properties) then
            return false
        end
        local vacated = {}
        for _,loc in ipairs(target.locsOccupying or {}) do
            vacated[#vacated+1] = loc
        end
        overHerePlans[token.charid] = {vacated = vacated}
        local ok, err = ai:RunYieldingFunction(function()
            ai:ExecuteAbility(token, ability, {{token = target}}, {sleep = abilityPause})
            ai:WaitForAbilityIdle(30)
        end)
        overHerePlans[token.charid] = nil
        if not ok then
            error(err, 0)
        end
    end,
}

--The slide is a Draw Steel command, so its prompt is not the generic "Slide!";
--hand it to that chooser (it picks the landing that hurts most).
MonsterAI:RegisterPrompt{
    id = "Radenwight Ratcrobat: Over Here Slide",
    prompts = {"Radenwight Ratcrobat:Forced Movement: Slide"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local generic = MonsterAI.prompts["Slide!"]
        if generic ~= nil then
            return generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
        end
    end,
}

--The shift into a vacated square: taken only when that square is next to more
--enemies than where the ratcrobat stands; otherwise it stays put.
MonsterAI:RegisterPrompt{
    id = "Radenwight Ratcrobat: Over Here Shift",
    prompts = {"Radenwight Ratcrobat:Invoked Ability"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local plan = overHerePlans[casterToken.charid]
        if plan == nil then
            return nil
        end
        local enemies = EnemiesOf(casterToken)
        local here = AdjacentEnemiesAt(ai, casterToken, casterToken.loc, enemies)
        local best = nil
        for _,loc in ipairs(plan.vacated) do
            if not ai:MovementLocOverlapsCreature(casterToken, loc) then
                local count = AdjacentEnemiesAt(ai, casterToken, loc, enemies)
                if count > here and (best == nil or count > best.count) then
                    best = {loc = loc, count = count}
                end
            end
        end
        if best == nil then
            return {targets = {}}
        end
        return {targets = {{loc = best.loc}}}
    end,
}
