local mod = dmhub.GetModLoading()

--------------------------------------------------------------------------------
-- Bugbear band: Malice (Grab Iron Ball, Grab Javelin, Show Them the Great
-- Fear), Catcher, Clever Trick and Shadow Veil, and the band's prompts
-- (Inspiring Swordplay's grab, Leaping Fury's jump, Shadow Cloak's shift).
-- The Bugbear Channeler's own moves live in MonsterAIMonsters.lua.
--------------------------------------------------------------------------------

local bugbearGroup = {"Bugbear"}
local bugbearMonsters = {"Bugbear Channeler", "Bugbear Commander", "Bugbear Commando", "Bugbear Roughneck", "Bugbear Sneak"}

local abilityPause = 0.6
local movementPause = 0.5

local greatFearEffectId = "8c0d0192-2f40-4ce9-af72-7bd3a106f896"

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

local function HasOngoingEffect(token, effectid)
    local effects = nil
    pcall(function()
        effects = token.properties:ActiveOngoingEffects()
    end)
    for _,effect in ipairs(effects or {}) do
        if effect.ongoingEffectid == effectid then
            return true
        end
    end
    return false
end

local function CanSee(token, target)
    return token:GetLineOfSight(target, token.properties:GetPierceWalls()) > 0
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

local function TargetValue(target)
    return 1 + MonsterAI.TargetStaminaBias(target)
end

local function NearestDistance(token, loc, enemies, ai)
    local nearest = math.huge
    for _,enemy in ipairs(enemies) do
        local distance = ai:TargetDistanceFromLoc(token, enemy, loc)
        if distance ~= nil then
            nearest = math.min(nearest, distance)
        end
    end
    return nearest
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
local function LandingIsFree(token, loc)
    if loc == nil or not loc.valid then
        return false
    end
    for _,occupied in ipairs(token:LocsOccupyingWhenAt(loc)) do
        for _,other in ipairs(dmhub.GetTokensAtLoc(occupied) or {}) do
            if other.valid and other.charid ~= token.charid and not other.isObject then
                return false
            end
        end
    end
    return true
end

local function MaliceCost(triggerInfo)
    return tonumber(triggerInfo:try_get("heroicResourceCost", 0)) or 0
end

--------------------------------------------------------------------------------
-- Grab Iron Ball / Grab Javelin: the acting non-minion bugbear spends its
-- maneuver to throw at a creature within 5. Damage is a base less the throw's
-- distance, so the nearest worthwhile target is best.
--------------------------------------------------------------------------------

-- The best enemy to throw at: the most damage (base - distance), then the
-- usual stamina lean.
local function ThrowTarget(token, ability, base)
    local range = ability:GetRange(token.properties)
    local best = nil
    for _,enemy in ipairs(HostileCreatures(token)) do
        local distance = MonsterAI.TargetDistance(token, enemy)
        if distance <= range and CanSee(token, enemy) and ability:TargetPassesFilter(token, enemy, {}) then
            local damage = base - math.max(1, distance)
            local value = damage + TargetValue(enemy)*0.1
            if best == nil or value > best.value then
                best = {token = enemy, damage = damage, value = value}
            end
        end
    end
    return best
end

local function RegisterThrowMalice(name, base, minimumDamage, baseScore, cost)
    MonsterAI:RegisterMaliceAbility{
        id = "Bugbear Malice: " .. name,
        monsterGroups = bugbearGroup,
        abilities = {name},
        description = string.format("Spend %d Malice and the bugbear's maneuver on %s when an enemy within 5 would take %d or more damage (%d less its distance).", cost, name, minimumDamage, base),
        score = function(self, ai, token, ability, context)
            local target = ThrowTarget(token, ability, base)
            if target == nil then
                return nil, "no enemy within 5 in sight"
            end
            if target.damage < minimumDamage then
                return nil, string.format("best throw deals only %d damage", target.damage)
            end
            return {
                score = math.min(0.9, baseScore + (target.damage - minimumDamage)*0.05),
                damage = target.damage,
            }
        end,
        execute = function(self, ai, token, scoringInfo, ability, context)
            local target = ThrowTarget(token, ability, base)
            if target == nil then
                return
            end
            ai:ExecuteAbility(token, ability, {{token = target.token}}, {sleep = abilityPause})
        end,
    }
end

RegisterThrowMalice("Grab Iron Ball", 8, 5, 0.66, 3)
RegisterThrowMalice("Grab Javelin", 12, 8, 0.7, 5)

--------------------------------------------------------------------------------
-- Show Them the Great Fear: speed doubled and climbing for every bugbear and
-- ally for the rest of the encounter. Once per encounter, early.
--------------------------------------------------------------------------------

local g_greatFearUsedByEncounter = {}
local greatFearLatestRound = 3
local greatFearMinimumAllies = 3

MonsterAI:RegisterMaliceAbility{
    id = "Bugbear Malice: Show Them the Great Fear",
    monsterGroups = bugbearGroup,
    abilities = {"Show Them the Great Fear"},
    description = "Spend 10 Malice on Show Them the Great Fear once per encounter, by round 3, with three or more allies on the map.",
    score = function(self, ai, token, ability, context)
        local queue = context.initiativeQueue
        if queue ~= nil and g_greatFearUsedByEncounter[queue.guid] then
            return nil, "already used this encounter"
        end
        if HasOngoingEffect(token, greatFearEffectId) then
            return nil, "already in effect"
        end
        if (context.round or 1) > greatFearLatestRound then
            return nil, "too late in the encounter to be worth 10 Malice"
        end
        local allies = 0
        for _,ally in ipairs(context.allyTokens or {}) do
            if LiveCreature(ally) then
                allies = allies + 1
            end
        end
        if allies < greatFearMinimumAllies then
            return nil, string.format("only %d allies", allies)
        end
        return {score = math.min(0.95, 0.8 + (allies - greatFearMinimumAllies)*0.03), allies = allies}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local area = dmhub.CalculateShape{
            shape = "map",
            token = token,
        }
        local symbols = {targetArea = area}
        local targets = {}
        for _,other in ipairs(dmhub.allTokens) do
            if LiveCreature(other) and InCombat(other) and ability:TargetPassesFilter(token, other, symbols) then
                targets[#targets+1] = {token = other}
            end
        end
        ai:ExecuteAbility(token, DeepCopy(ability), targets, {
            sleep = abilityPause,
            symbols = symbols,
            targetArea = area,
        })
        local queue = context.initiativeQueue
        if queue ~= nil then
            g_greatFearUsedByEncounter[queue.guid] = true
        end
    end,
}

--------------------------------------------------------------------------------
-- Catcher: grab a creature or object that ends up next to the bugbear. Some
-- stat blocks also offer it for allies who move in; grabbing an ally only
-- hampers it, so those are turned down.
--------------------------------------------------------------------------------

MonsterAI:RegisterTrigger{
    id = "Bugbear: Catcher",
    monsters = bugbearMonsters,
    abilities = {"Catcher"},
    triggers = {"Catcher"},
    description = "Catch enemies and objects that end up next to the bugbear; never allies.",
    handler = function(ai, token, triggerInfo)
        for _,charid in ipairs(triggerInfo.targets or {}) do
            local subject = dmhub.GetTokenById(charid)
            if subject ~= nil and subject.valid and not subject.isObject
                and subject.charid ~= token.charid and subject:IsFriend(token) then
                return {dismiss = true}
            end
        end
        return {activate = true}
    end,
}

--------------------------------------------------------------------------------
-- Clever Trick (Bugbear Sneak, 1 Malice): a strike aimed at the sneak goes to
-- another of the sneak's enemies within the strike's distance instead.
--------------------------------------------------------------------------------

MonsterAI:RegisterTrigger{
    id = "Bugbear Sneak: Clever Trick",
    monsters = {"Bugbear Sneak"},
    abilities = {"Clever Trick"},
    triggers = {"Clever Trick"},
    description = "Pay 1 Malice to turn a strike on the sneak onto another enemy within the strike's distance, the healthiest first.",
    handler = function(ai, token, triggerInfo)
        local cost = math.max(1, MaliceCost(triggerInfo))
        if (CharacterResource.GetMalice() or 0) < cost then
            return {dismiss = true}
        end
        local attacker = dmhub.GetTokenById(triggerInfo.casterid)
        if attacker == nil then
            return {dismiss = true}
        end
        local struck = {}
        for _,charid in ipairs(triggerInfo:try_get("strikeTargets") or triggerInfo.targets or {}) do
            struck[charid] = true
        end
        if not struck[token.charid] then
            return {dismiss = true}
        end
        local range = tonumber(triggerInfo:try_get("originalAbilityRange")) or 1
        local best = nil
        for _,other in ipairs(HostileCreatures(token)) do
            if not struck[other.charid] and other.charid ~= attacker.charid
                and MonsterAI.TargetDistance(attacker, other) <= range and CanSee(attacker, other) then
                local value = TargetValue(other)
                if best == nil or value > best.value then
                    best = {token = other, value = value}
                end
            end
        end
        if best == nil then
            return {dismiss = true}
        end
        return {activate = true, retargetid = best.token.charid}
    end,
}

--------------------------------------------------------------------------------
-- Shadow Veil (Bugbear Channeler): halve the damage to an ally within 5 and
-- shield it from strikes. One triggered action a round, so it is kept for
-- allies who are not minions.
--------------------------------------------------------------------------------

MonsterAI:RegisterTrigger{
    id = "Bugbear Channeler: Shadow Veil",
    monsters = {"Bugbear Channeler"},
    abilities = {"Shadow Veil"},
    triggers = {"Shadow Veil"},
    description = "Veil an ally who is not a minion when it takes damage.",
    handler = function(ai, token, triggerInfo)
        for _,charid in ipairs(triggerInfo:try_get("strikeTargets") or triggerInfo.targets or {}) do
            local ally = dmhub.GetTokenById(charid)
            if ally ~= nil and LiveCreature(ally) and ally:IsFriend(token) and not IsMinion(ally) then
                return {activate = true}
            end
        end
        return {dismiss = true}
    end,
}

--------------------------------------------------------------------------------
-- Inspiring Swordplay (Bugbear Commander): the grab is a tier 3 effect, but
-- the data offers it after every roll. Grab only on tier 3, one of the
-- strike's own targets, the healthiest enemy first.
--------------------------------------------------------------------------------

local function CastTier(symbols)
    local tier = nil
    pcall(function()
        local cast = symbols ~= nil and symbols.cast or nil
        if cast ~= nil and cast.try_get ~= nil then
            tier = tonumber(cast:try_get("tier"))
        end
    end)
    return tier
end

MonsterAI:RegisterPrompt{
    id = "Bugbear Commander: Inspiring Swordplay Grab",
    prompts = {"Bugbear Commander:Inspiring Swordplay Effect: Grab one target"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if casterToken.playerControlled then
            return nil
        end
        local tier = CastTier(symbols)
        if tier == nil or tier <= 0 then
            -- No roll to read: leave the choice to the generic answer.
            return nil
        end
        if tier < 3 then
            return {decline = true, reason = "the grab is a tier 3 effect"}
        end
        local allowed = symbols ~= nil and symbols.allowedtargets or nil
        local best = nil
        for _,other in ipairs(HostileCreatures(casterToken)) do
            if (allowed == nil or allowed[other.charid]) and MonsterAI.TargetDistance(casterToken, other) <= 1 then
                local value = TargetValue(other)
                if best == nil or value > best.value then
                    best = {token = other, value = value}
                end
            end
        end
        if best == nil then
            return {decline = true, reason = "no struck enemy is next to the commander"}
        end
        return {targets = {{token = best.token}}}
    end,
}

--------------------------------------------------------------------------------
-- Leaping Fury (Bugbear Roughneck): a strike at range 6 that first jumps up
-- to 5 squares to land next to its target. The jump is aimed at a free square
-- next to the chosen target.
--------------------------------------------------------------------------------

local leapingFuryJump = 5

-- The landing chosen for each roughneck's Leaping Fury in progress, by charid.
local g_leapPlans = {}

local function LeapLanding(ai, token, target)
    local best = nil
    for _,loc in ipairs(token:GetLocsWithinRadius(leapingFuryJump) or {}) do
        if loc.valid and LocKey(loc) ~= LocKey(token.loc) and LandingIsFree(token, loc)
            and not ai:MovementLocOverlapsCreature(token, loc) then
            local distance = ai:TargetDistanceFromLoc(token, target, loc)
            if distance ~= nil and distance <= 1 then
                local value = -token.loc:DistanceInTiles(loc)*0.01
                if best == nil or value > best.value then
                    best = {loc = loc, value = value}
                end
            end
        end
    end
    return best ~= nil and best.loc or nil
end

-- The enemy to leap at from loc: in range, in sight, with a landing square.
local function LeapingFuryTarget(ai, token, ability, loc)
    local targets = ai:FindValidTargetsOfStrike(token, ability, loc)
    table.sort(targets, function(a, b)
        return TargetValue(a.token) + (a.edges or 0)*0.1 > TargetValue(b.token) + (b.edges or 0)*0.1
    end)
    return targets
end

MonsterAI:RegisterMove{
    id = "Bugbear Roughneck: Leaping Fury",
    monsters = {"Bugbear Roughneck"},
    abilities = {"Leaping Fury"},
    description = "Signature strike: jump next to the chosen enemy (up to 5 squares) and strike it.",
    score = function(self, ai, token, ability)
        local loc, targetScore = ai:FindBestMoveToUseStrike(token, ability, function(target, edges)
            return TargetValue(target) + (edges or 0)*0.1
        end)
        if loc == nil or targetScore == nil or targetScore <= 0 then
            return nil, "no enemy can be struck this turn"
        end
        return {score = 1 + math.min(0.2, math.max(0, targetScore - 1)*0.1), loc = loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        if not ai:MovementTokenIsAtLoc(token, scoringInfo.loc) then
            ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
            ai.Sleep(movementPause)
        end
        for _,target in ipairs(LeapingFuryTarget(ai, token, ability, token.loc)) do
            local adjacent = MonsterAI.TargetDistance(token, target.token) <= 1
            local landing = nil
            if not adjacent then
                landing = LeapLanding(ai, token, target.token)
            end
            if adjacent or landing ~= nil then
                g_leapPlans[token.charid] = {landing = landing}
                local ok, err = pcall(function()
                    ai:ExecuteAbility(token, ability, {target}, {sleep = abilityPause})
                    ai:WaitForAbilityIdle(30)
                end)
                g_leapPlans[token.charid] = nil
                if not ok then
                    error(err)
                end
                return
            end
        end
    end,
}

-- The jump inside Leaping Fury: the planned landing, or no jump when the
-- target is already adjacent.
MonsterAI:RegisterPrompt{
    id = "Bugbear Roughneck: Leaping Fury Jump",
    prompts = {"Bugbear Roughneck:Leaping Fury"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local plan = g_leapPlans[casterToken.charid]
        if plan == nil or abilityClone.targetType ~= "emptyspace" then
            return nil
        end
        if plan.landing == nil then
            return {decline = true, reason = "already next to the target"}
        end
        casterToken:MarkMovementArrow(plan.landing, {straightline = true, ignorecreatures = false})
        MonsterAI.Sleep(movementPause)
        casterToken:ClearMovementArrow()
        return {targets = {{loc = plan.landing}}}
    end,
}

--------------------------------------------------------------------------------
-- Shadow Cloak (Bugbear Sneak): after the burst the sneak shifts and tries to
-- hide. The generic answer would put it next to an enemy, where hiding fails;
-- instead it slips to a square next to no enemy, close enough to strike again.
--------------------------------------------------------------------------------

MonsterAI:RegisterPrompt{
    id = "Bugbear Sneak: Shadow Cloak Shift and Hide",
    prompts = {"Bugbear Sneak:Shift and Hide"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if casterToken.playerControlled then
            return nil
        end
        local enemies = HostileCreatures(casterToken)
        local range = abilityClone:GetRange(casterToken.properties, symbols)
        local speed = casterToken.properties:CurrentMovementSpeed() or 5
        local predicate = abilityClone:TargetLocPassesFilterPredicate(casterToken, symbols or {}) or function(_) return true end
        local best = nil
        for _,info in pairs(casterToken:CalculatePathfindingArea(range*10, {"shift"}) or {}) do
            local loc = info.loc
            if loc ~= nil and LandingIsFree(casterToken, loc) and predicate(loc) then
                local nearest = NearestDistance(casterToken, loc, enemies, ai)
                local value = -AdjacentEnemiesAt(ai, casterToken, loc, enemies)*3 + math.min(nearest, 4)*0.3
                if nearest <= speed + 1 then
                    value = value + 1
                end
                value = value - (info.cost or 0)*0.001
                if best == nil or value > best.value then
                    best = {loc = loc, value = value}
                end
            end
        end
        if best == nil or LocKey(best.loc) == LocKey(casterToken.loc) then
            return {targets = {}}
        end
        return {targets = {{loc = best.loc}}}
    end,
}
