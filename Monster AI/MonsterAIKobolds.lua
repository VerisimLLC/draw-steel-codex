local mod = dmhub.GetModLoading()

--------------------------------------------------------------------------------
-- Kobold band AI: the band's Malice (Maniple Tactics, Set the Initiative,
-- Shield Wall), the Kobold Centurion's villain actions, the Signifer's and
-- Princeps' ally shifts, the Legionary's Gladius wrapper, the Shieldscale
-- Drangolin's Drangolin Plume, Fiery Claws and Erupt, the Centurion's Pilum and
-- Concentrate All Fire, and the Trained Gummy Brick's Engulf and its trigger.
--------------------------------------------------------------------------------

local koboldGroup = {"Kobold"}

--Every monster type in the band: band prompts are qualified by the type of the
--creature that invoked them, which can be any kobold.
local koboldMonsters = {
    "Kobold Adeptus", "Kobold Artifex", "Kobold Centurion", "Kobold Legionary",
    "Kobold Princeps", "Kobold Sagittarion", "Kobold Sagittarius", "Kobold Shieldbearer",
    "Kobold Signifer", "Kobold Tiro", "Kobold Veles", "Kobold Venator",
    "Trained Gummy Brick", "Shieldscale Drangolin",
}

local abilityPause = 1.0
local movementPause = 0.6

--Shield Wall's ongoing effect (Shield Wall Malice, lasts to the end of the round).
local shieldWallEffectId = "35799c8b-a969-4053-932e-bccba5f951e8"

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

local function FindAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == name then
            return ability
        end
    end
end

local function QualifiedPrompts(names)
    local result = {}
    for _,monsterType in ipairs(koboldMonsters) do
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

--Can strike someone this turn: walking speed plus signature reach.
local function CanStrikeThisTurn(token, enemies)
    local nearest = NearestDistance(token, enemies)
    local speed = token.properties:CurrentMovementSpeed() or 0
    return nearest ~= nil and nearest <= speed + StrikeReach(token)
end

--Heroes' turns still to come this round (not counting the turn being played).
local function HeroTurnsLeft(queue, currentid)
    local count = 0
    if queue == nil then
        return 0
    end
    for initiativeid,entry in pairs(queue.entries) do
        if initiativeid ~= currentid and entry.round <= queue.round and queue:IsEntryPlayer(initiativeid) == true then
            count = count + 1
        end
    end
    return count
end

--------------------------------------------------------------------------------
-- Free strikes a kobold could make from a square (Maniple Tactics planning).
--------------------------------------------------------------------------------

--The kobold's free strikes as copies a grant makes: outside its action
--economy and never a charge.
local function GrantedFreeStrikes(ally)
    local result = {}
    for _,ability in ipairs(ally.properties:GetActivatedAbilities()) do
        if ability.categorization == "Basic Attack" then
            local variants = {ability}
            if ability.meleeAndRanged then
                variants = {ability.meleeVariation, ability.rangedVariation}
            end
            for _,variant in ipairs(variants) do
                result[#result+1] = variant
            end
        end
    end
    return result
end

local function CanFreeStrikeNow(ally, enemies)
    local pierceWalls = ally.properties:GetPierceWalls()
    for _,strike in ipairs(GrantedFreeStrikes(ally)) do
        local range = strike:GetRange(ally.properties)
        for _,enemy in ipairs(enemies) do
            if LiveCreature(enemy) and not enemy.properties:HasNamedCondition("Hidden")
                and MonsterAI.TargetDistance(ally, enemy) <= range
                and ally:GetLineOfSight(enemy, pierceWalls) > 0 then
                return true
            end
        end
    end
    return false
end

--What one free strike by ally from loc is worth: a minion's hits for a little.
local function FreeStrikeWorth(ai, ally, loc, enemies)
    local can = false
    ai:ExecuteWithTheoreticalMovementLoc(ally, loc, function()
        can = CanFreeStrikeNow(ally, enemies)
    end)
    if not can then
        return 0
    end
    return cond(IsMinion(ally), 0.5, 1)
end

--------------------------------------------------------------------------------
-- Malice: Maniple Tactics (3). Up to 3 kobolds free strike, then each swaps
-- with an adjacent kobold, who free strikes from the square it took.
--------------------------------------------------------------------------------

local function HasSwapBehavior(ability)
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityRelocateCreatureBehavior"
            and behavior:try_get("swapCreatures", false) == true then
            return true
        end
    end
    return false
end

--The adjacent kobold that gains most from swapping into mover's square.
local function BestSwapPartner(ai, mover, filterAbility, filterCaster, symbols, enemies, used)
    local best = nil
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and other.charid ~= mover.charid and not other.playerControlled
            and not IsHostile(mover, other) and (used == nil or not used[other.charid])
            and MonsterAI.TargetDistance(mover, other) <= 1
            and filterAbility:TargetPassesFilter(filterCaster, other, symbols or {}) then
            local worth = FreeStrikeWorth(ai, other, mover.loc, enemies)
            if worth > 0 and (best == nil or worth > best.worth) then
                best = {token = other, worth = worth}
            end
        end
    end
    return best
end

local function PlanManiple(ai, caster, ability, kobolds, enemies)
    local candidates = {}
    for _,kobold in ipairs(kobolds) do
        if LiveCreature(kobold) and not kobold.playerControlled
            and ability:TargetPassesFilter(caster, kobold, {}) then
            local own = FreeStrikeWorth(ai, kobold, kobold.loc, enemies)
            local partner = BestSwapPartner(ai, kobold, ability, caster, {}, enemies, nil)
            local value = own + (partner ~= nil and partner.worth or 0)
            if value > 0 then
                candidates[#candidates+1] = {token = kobold, value = value}
            end
        end
    end
    table.sort(candidates, function(a, b) return a.value > b.value end)
    local chosen = {}
    local total = 0
    for i=1,math.min(#candidates, ability:GetNumTargets(caster)) do
        chosen[#chosen+1] = candidates[i]
        total = total + candidates[i].value
    end
    return chosen, total
end

MonsterAI:RegisterMaliceAbility{
    id = "Kobold Malice: Maniple Tactics",
    monsterGroups = koboldGroup,
    abilities = {"Maniple Tactics"},
    description = "Spend 3 Malice when up to three kobolds and their swap partners can make at least three free strikes between them (minions count half).",
    score = function(self, ai, token, ability, context)
        local chosen, total = PlanManiple(ai, token, ability, context.allyTokens or {}, context.enemyTokens or {})
        if total < 2.5 then
            return nil, string.format("only %.1f free strikes available", total)
        end
        return {score = math.min(0.9, 0.66 + (total - 2.5)*0.05), chosen = chosen}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local targets = {}
        for _,entry in ipairs(scoringInfo.chosen or {}) do
            if LiveCreature(entry.token) then
                targets[#targets+1] = {token = entry.token}
            end
        end
        if #targets > 0 then
            ai:ExecuteAbility(token, ability, targets, {sleep = abilityPause})
        end
    end,
}

--Maniple Tactics' swap: the kobold whose free strike lands from the swapped
--square. Declined when no adjacent kobold could strike from there.
MonsterAI:RegisterPrompt{
    id = "Kobold: Maniple Tactics Swap",
    prompts = QualifiedPrompts({"Invoked Ability"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not HasSwapBehavior(abilityClone) or casterToken.playerControlled then
            return nil
        end
        local partner = BestSwapPartner(ai, casterToken, abilityClone, casterToken, symbols,
            EnemiesOf(casterToken), nil)
        if partner == nil then
            return {decline = true, reason = "no adjacent kobold could free strike from this square"}
        end
        return {targets = {{token = partner.token}}}
    end,
}

--Maniple Tactics' free strikes arrive as the standard "Make Free Strike"
--chooser; the shared free strike handler picks the strike and target.
MonsterAI:RegisterPrompt{
    id = "Kobold: Make Free Strike",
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
-- Malice: Set the Initiative (5). Another kobold group takes the next turn.
--------------------------------------------------------------------------------

--How much a group's turn hurts: members that can strike this turn (minions a quarter).
local function GroupStrikingPower(initiativeid, allies, enemies)
    local power = 0
    for _,ally in ipairs(allies) do
        if LiveCreature(ally) and InitiativeQueue.GetInitiativeId(ally) == initiativeid
            and CanStrikeThisTurn(ally, enemies) then
            power = power + cond(IsMinion(ally), 0.25, 1)
        end
    end
    return power
end

MonsterAI:RegisterMaliceAbility{
    id = "Kobold Malice: Set the Initiative",
    monsterGroups = koboldGroup,
    abilities = {"Set the Initiative"},
    description = "Spend 5 Malice to have the strongest waiting kobold group go next, while heroes still have turns to take this round.",
    score = function(self, ai, token, ability, context)
        if HeroTurnsLeft(context.initiativeQueue, context.initiativeId) == 0 then
            return nil, "no hero turn left to jump ahead of"
        end
        local allies = context.allyTokens or {}
        local enemies = context.enemyTokens or {}
        local seen = {}
        local best = nil
        for _,ally in ipairs(allies) do
            local initiativeid = LiveCreature(ally) and InitiativeQueue.GetInitiativeId(ally) or nil
            if initiativeid ~= nil and initiativeid ~= context.initiativeId and not seen[initiativeid]
                and ability:TargetPassesFilter(token, ally, {}) then
                seen[initiativeid] = true
                local power = GroupStrikingPower(initiativeid, allies, enemies)
                if best == nil or power > best.power then
                    best = {target = ally, power = power}
                end
            end
        end
        if best == nil or best.power < 2 then
            return nil, "no waiting kobold group strikes hard enough to move up"
        end
        return {score = math.min(0.82, 0.66 + (best.power - 2)*0.04), target = best.target}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        if LiveCreature(scoringInfo.target) then
            ai:ExecuteAbility(token, ability, {{token = scoringInfo.target}}, {sleep = abilityPause})
        end
    end,
}

--------------------------------------------------------------------------------
-- Malice: Shield Wall (7). Until the end of the round, kobolds with
-- Shield? Shield! impose an extra bane.
--------------------------------------------------------------------------------

local function ShieldWallKobolds(token, ability)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and not IsHostile(token, other) and ability:TargetPassesFilter(token, other, {}) then
            result[#result+1] = other
        end
    end
    return result
end

MonsterAI:RegisterMaliceAbility{
    id = "Kobold Malice: Shield Wall",
    monsterGroups = koboldGroup,
    abilities = {"Shield Wall"},
    description = "Spend 7 Malice when at least three threatened shield kobolds (minions count a third) face two or more hero turns this round.",
    score = function(self, ai, token, ability, context)
        if HeroTurnsLeft(context.initiativeQueue, context.initiativeId) < 2 then
            return nil, "fewer than two hero turns left this round"
        end
        local enemies = context.enemyTokens or {}
        local protected = 0
        for _,kobold in ipairs(ShieldWallKobolds(token, ability)) do
            if HasOngoingEffect(kobold, shieldWallEffectId) then
                return nil, "Shield Wall is already up this round"
            end
            local nearest = NearestDistance(kobold, enemies)
            if nearest ~= nil and nearest <= 6 then
                protected = protected + cond(IsMinion(kobold), 0.33, 1)
            end
        end
        if protected < 3 then
            return nil, "too few threatened shield kobolds"
        end
        return {score = math.min(0.8, 0.66 + (protected - 3)*0.03)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local area = dmhub.CalculateShape{shape = "map", token = token}
        local targets = {}
        for _,kobold in ipairs(ShieldWallKobolds(token, ability)) do
            targets[#targets+1] = {token = kobold}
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
-- Kobold Centurion villain actions. Firetail Pilum (1) is not registered: its
-- move cannot pass through enemies and its empty vicinity filter strikes the
-- allies it passes, so it could never be used well; and a registered villain
-- action 1 that never scores would stop Boom Pilum! being tried before round 3.
--------------------------------------------------------------------------------

local centurionMonster = {"Kobold Centurion"}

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

local function TokensInArea(casterToken, ability, area)
    local result = {}
    local symbols = {targetArea = area}
    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
        if target.valid and ability:TargetPassesFilter(casterToken, target, symbols) then
            result[#result+1] = {token = target}
        end
    end
    return result
end

local function CountHostile(casterToken, targets)
    local result = 0
    for _,targetInfo in ipairs(targets) do
        if LiveCreature(targetInfo.token) and IsHostile(casterToken, targetInfo.token) then
            result = result + 1
        end
    end
    return result
end

--The cube, centred on an enemy in range, that catches the most enemies.
local function FindBestCubePlan(token, ability, enemies)
    local best = nil
    local checked = {}
    for _,enemy in ipairs(enemies) do
        if LiveCreature(enemy) and token:Distance(enemy) <= ability:GetRange(token.properties)
            and not checked[enemy.loc.str]
            and RuleUtils.HasLineOfEffect(token, enemy, ability) then
            checked[enemy.loc.str] = true
            local area = BuildCubeArea(token, ability, enemy.loc)
            local count = CountHostile(token, TokensInArea(token, ability, area))
            if best == nil or count > best.count then
                best = {center = enemy.loc, count = count}
            end
        end
    end
    return best
end

MonsterAI:RegisterVillainAction{
    id = "Kobold Centurion: Boom Pilum!",
    monsters = centurionMonster,
    abilities = {"Boom Pilum!"},
    description = "Throw at the 5 cube within 10 that catches the most enemies.",
    score = function(self, ai, token, ability, context)
        local plan = FindBestCubePlan(token, ability, EnemiesOf(token))
        if plan == nil or plan.count == 0 then
            return nil, "no cube in range catches an enemy"
        end
        return {score = math.min(0.95, 0.4 + plan.count*0.15), center = plan.center}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local area = BuildCubeArea(token, ability, scoringInfo.center)
        local targets = TokensInArea(token, ability, area)
        ai:ExecuteAbility(token, DeepCopy(ability), targets, {
            sleep = abilityPause,
            symbols = {targetArea = area},
            targetArea = area,
        })
    end,
}

MonsterAI:RegisterVillainAction{
    id = "Kobold Centurion: Are You Not Entertained?!",
    monsters = centurionMonster,
    abilities = {"Are You Not Entertained?!"},
    description = "Taunt every enemy within 10 and give allies there a free strike; better with more of both.",
    score = function(self, ai, token, ability, context)
        local range = ability:GetRange(token.properties)
        local enemies = 0
        local strikers = 0
        local enemyList = EnemiesOf(token)
        for _,other in ipairs(dmhub.allTokens) do
            if LiveCreature(other) and other.charid ~= token.charid
                and MonsterAI.TargetDistance(token, other) <= range then
                if IsHostile(token, other) then
                    enemies = enemies + 1
                elseif not other.playerControlled and CanFreeStrikeNow(other, enemyList) then
                    strikers = strikers + cond(IsMinion(other), 0.5, 1)
                end
            end
        end
        if enemies == 0 then
            return nil, "no enemy within 10"
        end
        return {score = math.min(0.95, 0.35 + enemies*0.12 + strikers*0.06)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Ally Shift (Signifer's Signum: an ally shifts its speed and ends next to an
-- ally; Princeps' Hasta: an ally shifts 2). The ally picked is the one that
-- gains most; its square goes to the generic Shift prompt as a planned square.
--------------------------------------------------------------------------------

--Will the creature still act this round (its turn is now or still to come)?
local function StillToAct(token)
    local queue = dmhub.initiativeQueue
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    if queue == nil or initiativeid == nil or queue.entries[initiativeid] == nil then
        return false
    end
    return queue.entries[initiativeid].round <= queue.round
end

--How good a square is for ally: a striking spot if it still acts this
--round, else somewhere with fewer enemies next to it.
local function AllySquareValue(ai, ally, loc, enemies, willAct)
    local reach = MonsterAI.SignatureReach(ally)
    local adjacent = 0
    local inReach = false
    for _,enemy in ipairs(enemies) do
        local distance = ai:TargetDistanceFromLoc(ally, enemy, loc)
        if distance ~= nil then
            if distance <= 1 then
                adjacent = adjacent + 1
            end
            if distance <= StrikeReach(ally) then
                inReach = true
            end
        end
    end
    if not willAct then
        return -0.3*adjacent
    end
    if reach == "ranged" then
        return cond(inReach and adjacent == 0, 1, 0) - 0.2*adjacent
    end
    return cond(adjacent > 0, 1, cond(inReach, 0.5, 0))
end

--Is some ally other than mover next to loc?
local function NextToAnotherAlly(ai, mover, loc)
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and other.charid ~= mover.charid and not IsHostile(mover, other)
            and ai:TargetDistanceFromLoc(mover, other, loc) <= 1 then
            return true
        end
    end
    return false
end

--The best square ally can shift to within range squares, and how much it gains.
local function PlanAllyShift(ai, ally, range, needsAlly)
    local enemies = EnemiesOf(ally)
    local willAct = StillToAct(ally)
    local here = AllySquareValue(ai, ally, ally.loc, enemies, willAct)
    local best = nil
    for _,info in pairs(ally:CalculatePathfindingArea(range*10, {"shift"})) do
        local loc = info.loc
        if loc.xyfloorOnly.str ~= ally.loc.xyfloorOnly.str
            and (not needsAlly or NextToAnotherAlly(ai, ally, loc)) then
            local value = AllySquareValue(ai, ally, loc, enemies, willAct) - (info.cost or 0)*0.001
            if best == nil or value > best.value then
                best = {loc = loc, value = value}
            end
        end
    end
    if best == nil or best.value - here < 0.25 then
        return nil
    end
    best.gain = best.value - here
    return best
end

MonsterAI:RegisterPrompt{
    id = "Kobold: Ally Shift",
    prompts = {"Kobold Signifer:Ally Shift", "Kobold Princeps:Ally Shift"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local signum = MonsterAI.AIMonsterType(casterToken.properties) == "Kobold Signifer"
        local range = abilityClone:GetRange(casterToken.properties, symbols)
        local best = nil
        for _,ally in ipairs(dmhub.allTokens) do
            if LiveCreature(ally) and not ally.playerControlled and not IsHostile(casterToken, ally)
                and MonsterAI.TargetDistance(casterToken, ally) <= range
                and abilityClone:TargetPassesFilter(casterToken, ally, symbols or {}) then
                --Signum: the ally shifts its speed and must end next to an ally; Hasta: 2 squares.
                local distance = 2
                if signum then
                    distance = ally.properties:CurrentMovementSpeed() or 0
                end
                local plan = PlanAllyShift(ai, ally, distance, signum)
                if plan ~= nil then
                    local gain = plan.gain*cond(IsMinion(ally), 0.5, 1)
                    if ally.charid == casterToken.charid then
                        gain = gain*0.5
                    end
                    if best == nil or gain > best.gain then
                        best = {token = ally, loc = plan.loc, gain = gain}
                    end
                end
            end
        end
        if best == nil then
            return {decline = true, reason = "no ally gains from a shift"}
        end
        MonsterAI.plannedShiftDestinations[best.token.charid] = best.loc
        ai:LogDecision("KOBOLD ALLY SHIFT", {
            actor = ai.TokenLogName(best.token),
            loc = MonsterAI.LocLogName(best.loc),
            gain = best.gain,
        })
        return {targets = {{token = best.token}}}
    end,
}

--------------------------------------------------------------------------------
-- Kobold Legionary: Gladius is a self wrapper (an optional 3-Malice squad
-- shift, then the "Gladius" strike), so the generic AI never plans it.
--------------------------------------------------------------------------------

local function InnerCustomAbility(ability, name)
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityInvokeAbilityBehavior" then
            local custom = behavior:try_get("customAbility")
            if custom ~= nil and custom.name == name and custom.targetType == "target" then
                return custom
            end
        end
    end
    return nil
end

MonsterAI:RegisterMove{
    id = "Kobold Legionary: Gladius",
    category = "Main Actions",
    monsters = {"Kobold Legionary"},
    abilities = {"Gladius"},
    description = "Move next to the best enemy and strike with Gladius (the wrapper's inner strike), skipping the squad shift.",
    score = function(self, ai, token, ability)
        if ability.targetType ~= "self" then
            return nil, "this Gladius is an ordinary strike; the generic AI plays it"
        end
        local strike = InnerCustomAbility(ability, "Gladius")
        if strike == nil then
            return nil, "no inner Gladius strike"
        end
        local loc, targetScore = ai:FindBestMoveToUseStrike(token, strike, DefaultTargetScore)
        if loc == nil then
            return nil, "no enemy reachable with Gladius"
        end
        return {score = 1.0 + math.min(0.1, targetScore*0.05), loc = loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local strike = InnerCustomAbility(ability, "Gladius")
        if strike == nil then
            return
        end
        if not ai:MovementTokenIsAtLoc(token, scoringInfo.loc) then
            ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
            ai.Sleep(movementPause)
        end
        local targets = ai:FindValidTargetsOfStrike(token, strike, token.loc)
        if #targets == 0 then
            return
        end
        table.sort(targets, function(a, b)
            return DefaultTargetScore(a.token, a.edges) > DefaultTargetScore(b.token, b.edges)
        end)
        ai:SetTargetsForExpectedPrompt{
            casterid = token.charid,
            targets = {{token = targets[1].token}},
            abilityName = "Gladius",
        }
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}

--3 Malice for a 2-square squad shift after the legionary has already moved
--into place is not worth it.
MonsterAI:RegisterPrompt{
    id = "Kobold Legionary: Squad Advance",
    prompts = {"Kobold Legionary:Squad Advance"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        return {decline = true, reason = "the legionary moved into place already; save the Malice"}
    end,
}

--------------------------------------------------------------------------------
-- Shieldscale Drangolin: Drangolin Plume (5 Malice, main action) shifts its
-- speed and claws every enemy that comes within 1 of the move.
--------------------------------------------------------------------------------

--Enemies within vicinity of any square of the path (the mover's whole footprint).
local function EnemiesAlongPath(token, steps, vicinity, enemies)
    local seen = {}
    local count = 0
    for _,step in ipairs(steps) do
        for _,loc in ipairs(token:LocsOccupyingWhenAt(step)) do
            for _,enemy in ipairs(enemies) do
                if not seen[enemy.charid] and enemy:Distance(loc) <= vicinity then
                    seen[enemy.charid] = true
                    count = count + 1
                end
            end
        end
    end
    return count
end

--Rated by the path the engine previews to each reachable square.
local function PlanPathAttack(ai, token, ability, vicinity)
    local enemies = EnemiesOf(token)
    local speed = token.properties:CurrentMovementSpeed() or 0
    local nearest = NearestDistance(token, enemies)
    if nearest == nil or nearest > speed + vicinity then
        return nil
    end
    local cache = dmhub.CreateChargeRouteCache()
    local best = nil
    for _,info in pairs(ai:CalculateMovementPaths(token, speed*10, {"shift"})) do
        if info.loc.xyfloorOnly.str ~= token.loc.xyfloorOnly.str then
            local path = token:FindPreviewPath(info.loc, cache)
            if path ~= nil and path.steps ~= nil then
                local count = EnemiesAlongPath(token, path.steps, vicinity, enemies)
                local value = count - (info.cost or 0)*0.001
                if count > 0 and (best == nil or value > best.value) then
                    best = {loc = info.loc, count = count, value = value}
                end
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Shieldscale Drangolin: Drangolin Plume",
    category = "Main Actions",
    monsters = {"Shieldscale Drangolin"},
    abilities = {"Drangolin Plume"},
    description = "Spend 5 Malice to shift along a route that passes within 1 of three or more enemies (two when nothing else is in reach).",
    score = function(self, ai, token, ability)
        local plan = PlanPathAttack(ai, token, ability, 1)
        if plan == nil or plan.count < 2 then
            return nil, "the route passes fewer than two enemies"
        end
        if plan.count == 2 then
            --below the signature (which hits two), above advancing.
            return {score = 0.55, loc = plan.loc, count = plan.count}
        end
        return {score = 1.1 + (plan.count - 3)*0.1, loc = plan.loc, count = plan.count}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, {{loc = scoringInfo.loc}}, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Round 2: hand-written strikes the generic AI will not plan.
--------------------------------------------------------------------------------

local function MoveIfNeeded(ai, token, loc)
    if loc ~= nil and not ai:MovementTokenIsAtLoc(token, loc) then
        ai:MoveToken(token, loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(movementPause)
    end
end

--Strike targets from where the token now stands, best first.
local function RankedStrikeTargets(ai, token, ability, scorefn)
    local targets = ai:FindValidTargetsOfStrike(token, ability, ai:GetMovementToken(token).loc)
    table.sort(targets, function(a, b)
        return scorefn(a.token, a.edges) > scorefn(b.token, b.edges)
    end)
    return targets
end

--A plain strike move: walk to the best square and strike the best targets.
local function StrikeMove(scorefn)
    return {
        score = function(self, ai, token, ability)
            local loc = ai:FindBestMoveToUseStrike(token, ability, scorefn)
            if loc == nil then
                return nil, "no enemy within reach of a move"
            end
            return {score = 1.0, loc = loc}
        end,
        execute = function(self, ai, token, scoringInfo, ability)
            MoveIfNeeded(ai, token, scoringInfo.loc)
            local targets = RankedStrikeTargets(ai, token, ability, scorefn)
            if #targets == 0 then
                return false
            end
            ai:ExecuteAbility(token, ability, targets, {sleep = abilityPause})
        end,
    }
end

--The kobold's melee free strikes, as copies outside its action economy that
--never charge (a granted free strike).
local function MeleeFreeStrikes(ally)
    local result = {}
    for _,strike in ipairs(GrantedFreeStrikes(ally)) do
        if strike:HasKeyword("Melee") or strike.name == "Melee Free Strike" then
            local copy = DeepCopy(strike)
            copy.actionResourceId = "none"
            if copy.keywords ~= nil then
                copy.keywords.Charge = nil
            end
            result[#result+1] = copy
        end
    end
    return result
end

--The first melee free strike that reaches victim from where ally stands.
local function MeleeFreeStrikeAt(ally, victim)
    local pierceWalls = ally.properties:GetPierceWalls()
    for _,strike in ipairs(MeleeFreeStrikes(ally)) do
        if MonsterAI.TargetDistance(ally, victim) <= strike:GetRange(ally.properties)
            and ally:GetLineOfSight(victim, pierceWalls) > 0 then
            return strike
        end
    end
    return nil
end

--AI-run kobolds (not exclude) next to victim that could free strike it.
local function AdjacentFreeStrikers(victim, exclude)
    local result = {}
    for _,ally in ipairs(dmhub.allTokens) do
        if LiveCreature(ally) and not ally.playerControlled and ally.charid ~= exclude.charid
            and not IsHostile(exclude, ally) and IsHostile(victim, ally)
            and MonsterAI.TargetDistance(victim, ally) <= 1
            and MeleeFreeStrikeAt(ally, victim) ~= nil then
            result[#result+1] = ally
        end
    end
    return result
end

--------------------------------------------------------------------------------
-- Kobold Centurion: Pilum and Concentrate All Fire on That Hero!
--------------------------------------------------------------------------------

--Pilum lets each ally next to a target free strike it. The generic AI will not
--plan it: the free strikes come from the standard "All Adjacent Enemies Free
--Strike Me", which the struck hero casts and which picks "Melee Free Strike"
--by name. Prefers targets with more kobolds next to them. The 3 Malice
--Restrain option is never bought.
local concentrateEffectId = "7dc2b390-365b-41c5-a924-0d886056e94e"

local function PilumTargetScore(centurion)
    return function(target, edges)
        local score = DefaultTargetScore(target, edges)
        if target.isObject or target.properties == nil then
            return score
        end
        local strikers = #AdjacentFreeStrikers(target, centurion)
        return score + math.min(0.75, strikers*0.25)
    end
end

MonsterAI:RegisterMove{
    id = "Kobold Centurion: Pilum",
    category = "Main Actions",
    monsters = centurionMonster,
    abilities = {"Pilum"},
    description = "Signature strike on two enemies, preferring those with kobolds next to them, who then free strike.",
    score = function(self, ai, token, ability)
        return StrikeMove(PilumTargetScore(token)).score(self, ai, token, ability)
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        return StrikeMove(PilumTargetScore(token)).execute(self, ai, token, scoringInfo, ability)
    end,
}

--Pilum's (and Firetail Pilum's) free strikes: the struck hero casts the
--standard "All Adjacent Enemies Free Strike Me" and would own each kobold's
--"Melee Free Strike" prompt, which the AI can never answer. Instead every
--AI-run kobold next to the hero free strikes it here, and the rest of the
--chain is skipped (as the generic "Adjacent Enemy Free Strike Me" does).
MonsterAI:RegisterPrompt{
    id = "Kobold Centurion: Pilum Free Strikes",
    prompts = {"Kobold Centurion:All Adjacent Enemies Free Strike Me"},
    resolvesInvokedAbility = true,
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local victim = casterToken
        if not LiveCreature(victim) or invokerToken == nil or not invokerToken.valid then
            return {targets = {}}
        end
        local expected = ai:try_get("_tmp_expectedPromptTarget")
        for _,ally in ipairs(AdjacentFreeStrikers(victim, invokerToken)) do
            if not LiveCreature(victim) then
                break
            end
            local strike = MeleeFreeStrikeAt(ally, victim)
            if strike ~= nil and abilityClone:TargetPassesFilter(victim, ally, symbols or {}) then
                local ok, err = ai:RunWithTokenControl(ally, function()
                    ai:ExecuteAbility(ally, strike, {{token = victim}}, {sleep = 0.5})
                end)
                if not ok then
                    ai:LogDecision("PROMPT ERROR", {
                        ability = abilityClone.name,
                        reason = "granted free strike failed: " .. tostring(err),
                    })
                end
            end
        end
        --RunWithTokenControl clears the expected prompt; keep the outer move's.
        ai._tmp_expectedPromptTarget = expected
        return {targets = {}}
    end,
}

--Concentrate All Fire (maneuver): the centurion and allies gain an edge
--against one enemy until the centurion's next turn. Marks the enemy within 10
--that most kobolds still to act this round can strike (minions count half),
--when that is two or more. Goes before Pilum when the centurion can strike it too.
local concentrateMinimumStrikers = 2

local function ConcentratePlan(ai, token, ability)
    local range = ability:GetRange(token.properties)
    local pierceWalls = token.properties:GetPierceWalls()
    local enemies = EnemiesOf(token)
    local pilum = FindAbility(token, "Pilum")
    local centurionStrikes = pilum ~= nil and pilum:CanAfford(token)
    local best = nil
    for _,enemy in ipairs(enemies) do
        if MonsterAI.TargetDistance(token, enemy) <= range
            and token:GetLineOfSight(enemy, pierceWalls) > 0
            and ability:TargetPassesFilter(token, enemy, {})
            and not HasOngoingEffect(enemy, concentrateEffectId) then
            local value = 0
            local selfStrikes = false
            for _,ally in ipairs(dmhub.allTokens) do
                if LiveCreature(ally) and not ally.playerControlled and not IsHostile(token, ally)
                    and StillToAct(ally) then
                    local speed = ally.properties:CurrentMovementSpeed() or 0
                    local reach = speed + StrikeReach(ally)
                    if ally.charid == token.charid then
                        reach = cond(centurionStrikes, speed + 10, -1)
                    end
                    if MonsterAI.TargetDistance(ally, enemy) <= reach then
                        value = value + cond(IsMinion(ally), 0.5, 1)
                        if ally.charid == token.charid then
                            selfStrikes = true
                        end
                    end
                end
            end
            if best == nil or value > best.value then
                best = {enemy = enemy, value = value, selfStrikes = selfStrikes}
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Kobold Centurion: Concentrate All Fire on That Hero!",
    category = "Maneuvers",
    monsters = centurionMonster,
    abilities = {"Concentrate All Fire on That Hero!"},
    description = "Mark the enemy within 10 that the most kobolds still to act this round can strike, when two or more can.",
    score = function(self, ai, token, ability)
        local plan = ConcentratePlan(ai, token, ability)
        if plan == nil or plan.value < concentrateMinimumStrikers then
            return nil, "fewer than two kobolds still to act can strike any one enemy"
        end
        local score = math.min(0.75, 0.6 + (plan.value - concentrateMinimumStrikers)*0.05)
        if plan.selfStrikes then
            score = 1.05
        end
        return {score = score, target = plan.enemy}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local plan = ConcentratePlan(ai, token, ability)
        if plan == nil or plan.value < concentrateMinimumStrikers then
            return false
        end
        ai:ExecuteAbility(token, ability, {{token = plan.enemy}}, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Shieldscale Drangolin: Fiery Claws and Erupt.
--------------------------------------------------------------------------------

--Fiery Claws is an ordinary two-target strike, but its data carries
--"multipleModes: variations" with an empty mode list, so the generic AI thinks
--it needs a choice made while casting. Cast as mode 1.
MonsterAI:RegisterMove{
    id = "Shieldscale Drangolin: Fiery Claws",
    category = "Main Actions",
    monsters = {"Shieldscale Drangolin"},
    abilities = {"Fiery Claws"},
    description = "Signature strike on the two best enemies in reach.",
    score = function(self, ai, token, ability)
        return StrikeMove(DefaultTargetScore).score(self, ai, token, ability)
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        return StrikeMove(DefaultTargetScore).execute(self, ai, token, scoringInfo, ability)
    end,
}

--Erupt (3 Malice): Dig to breach the surface, then a burst 2 that pushes and
--knocks prone everyone in it, allies included. The named "Dig" opens a choice
--the AI cannot answer, and on the surface it moves nothing, so the AI only
--erupts from the surface and casts a copy without the Dig. Used when the
--burst hits three or more enemies more than allies (allies count heavily).
local eruptMinimumValue = 3

local function EruptBurst(ability)
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityInvokeAbilityBehavior" then
            local custom = behavior:try_get("customAbility")
            if custom ~= nil and custom.targetType == "all" then
                return custom
            end
        end
    end
    return nil
end

local function WithoutDig(ability)
    local copy = DeepCopy(ability)
    local behaviors = {}
    for _,behavior in ipairs(copy:try_get("behaviors", {})) do
        local isDig = behavior.typeName == "ActivatedAbilityInvokeAbilityBehavior"
            and behavior:try_get("abilityType") == "named"
            and behavior:try_get("namedAbility") == "Dig"
        if not isDig then
            behaviors[#behaviors+1] = behavior
        end
    end
    copy.behaviors = behaviors
    return copy
end

local function EruptTargetScore(drangolin)
    return function(target)
        if target.charid == drangolin.charid or target.isObject or not LiveCreature(target) then
            return 0
        end
        if IsHostile(drangolin, target) then
            return 1
        end
        return -1.5
    end
end

MonsterAI:RegisterMove{
    id = "Shieldscale Drangolin: Erupt",
    category = "Main Actions",
    monsters = {"Shieldscale Drangolin"},
    abilities = {"Erupt"},
    description = "Spend 3 Malice to erupt where the burst catches three or more enemies, counting allies caught against it.",
    score = function(self, ai, token, ability)
        local below = 0
        pcall(function() below = token.distanceBelowGround or 0 end)
        if below > 0 then
            return nil, "underground: Dig needs a Director's choice"
        end
        local burst = EruptBurst(ability)
        if burst == nil then
            return nil, "no Erupt burst in the ability"
        end
        local loc, value = ai:FindBestMoveToUseBurst(token, burst, EruptTargetScore(token))
        if loc == nil or (value or 0) < eruptMinimumValue then
            return nil, "the burst would catch fewer than three enemies net of allies"
        end
        return {score = math.min(1.4, 1.05 + (value - eruptMinimumValue)*0.1), loc = loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        MoveIfNeeded(ai, token, scoringInfo.loc)
        ai:ExecuteAbility(token, WithoutDig(ability), {{token = token}}, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Trained Gummy Brick: Engulf and You Didn't Pay Attention!
--------------------------------------------------------------------------------

--Engulf is marked implementation 3 (the engulf is simplified), so the generic
--AI skips it; the strike itself works. Size 2 or smaller targets can be
--engulfed at tier 3, so they are preferred. The 2 Malice extra target is
--bought only when a second enemy is in reach and 5 or more Malice is banked.
local engulfMaxSize = 5
local engulfMaliceCost = 2
local engulfMaliceReserve = 3

local function EngulfTargetScore(target, edges)
    local score = DefaultTargetScore(target, edges)
    if target.isObject or target.properties == nil then
        return score
    end
    local size = nil
    pcall(function() size = target.properties:GetCalculatedCreatureSizeAsNumber() end)
    if size ~= nil and size <= engulfMaxSize then
        score = score + 0.3
    end
    return score
end

local function CreatureTargets(targets)
    local result = {}
    for _,target in ipairs(targets) do
        if LiveCreature(target.token) then
            result[#result+1] = target
        end
    end
    return result
end

--The channel plan, when the extra target is worth buying from loc.
local function EngulfChannel(ai, token, ability)
    if (CharacterResource.GetMalice() or 0) < engulfMaliceCost + engulfMaliceReserve then
        return nil, nil
    end
    local channel = MonsterAI.ChannelTargetPlan(token, ability)
    if channel == nil then
        return nil, nil
    end
    local loc = ai:FindBestMoveToUseStrike(token, channel.planAbility, EngulfTargetScore)
    if loc == nil then
        return nil, nil
    end
    local targets = CreatureTargets(ai:FindValidTargetsOfStrike(token, channel.planAbility, loc))
    if #targets < 2 then
        return nil, nil
    end
    return channel, loc
end

MonsterAI:RegisterMove{
    id = "Trained Gummy Brick: Engulf",
    category = "Main Actions",
    monsters = {"Trained Gummy Brick"},
    abilities = {"Engulf"},
    description = "Signature strike, preferring targets of size 2 or smaller; spends 2 Malice on a second enemy when 5 or more Malice is banked.",
    score = function(self, ai, token, ability)
        local channel, loc = EngulfChannel(ai, token, ability)
        if channel == nil then
            loc = ai:FindBestMoveToUseStrike(token, ability, EngulfTargetScore)
        end
        if loc == nil then
            return nil, "no enemy within reach of a move"
        end
        return {score = 1.0, loc = loc, channel = channel}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        MoveIfNeeded(ai, token, scoringInfo.loc)
        local channel = scoringInfo.channel
        local planAbility = ability
        if channel ~= nil then
            planAbility = channel.planAbility
        end
        local targets = RankedStrikeTargets(ai, token, planAbility, EngulfTargetScore)
        if #targets == 0 then
            return false
        end
        local charges = nil
        if channel ~= nil then
            --one extra target (2 Malice), and only a creature, never an object.
            local creatures = CreatureTargets(targets)
            if #creatures >= 2 then
                targets = {creatures[1], creatures[2]}
                charges = channel.ChargesFor(2)
            end
        end
        if charges == nil or charges == 0 then
            targets = {targets[1]}
            charges = nil
        end
        ai:ExecuteAbility(token, ability, targets, {
            sleep = abilityPause,
            channelCharges = charges,
        })
    end,
}

--You Didn't Pay Attention! is a free trigger when a creature ends a move next
--to the brick; it fires for allies too ("subject: other"), and the trigger
--fallback would accept that and Engulf an ally. Used only on an enemy.
local payAttentionGuid = "bd95c310-b465-434a-b7f9-b510af130f43"

local function TriggerSubjects(triggerInfo)
    local result = {}
    for _,charid in ipairs(triggerInfo ~= nil and triggerInfo.targets or {}) do
        local tok = dmhub.GetTokenById(charid)
        if LiveCreature(tok) then
            result[#result+1] = tok
        end
    end
    return result
end

MonsterAI:RegisterTrigger{
    id = "Trained Gummy Brick: You Didn't Pay Attention!",
    monsters = {"Trained Gummy Brick"},
    abilityGuids = {payAttentionGuid},
    abilities = {"You Didn\u{2019}t Pay Attention!", "You Didn't Pay Attention!"},
    description = "Engulf an enemy that ends its move next to the brick; never an ally.",
    handler = function(ai, token, triggerInfo)
        local subjects = TriggerSubjects(triggerInfo)
        if #subjects == 0 then
            return {activate = true}
        end
        for _,subject in ipairs(subjects) do
            if IsHostile(token, subject) then
                return {activate = true}
            end
        end
        return {dismiss = true}
    end,
}

--The triggered Engulf offers only the creature that triggered it
--(symbols.allowedtargets); the monster fallback ignores that list, so it is
--answered here. Outside the trigger (no list) the prompt passes on.
MonsterAI:RegisterPrompt{
    id = "Trained Gummy Brick: Triggered Engulf",
    prompts = {"Trained Gummy Brick:Engulf"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local allowed = symbols ~= nil and symbols.allowedtargets or nil
        if type(allowed) ~= "table" or casterToken.playerControlled then
            return nil
        end
        for charid,_ in pairs(allowed) do
            local tok = dmhub.GetTokenById(charid)
            if LiveCreature(tok) and IsHostile(casterToken, tok) then
                return {targets = {{token = tok}}}
            end
        end
        return {decline = true, reason = "the triggering creature is not an enemy"}
    end,
}
