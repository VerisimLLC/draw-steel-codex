local mod = dmhub.GetModLoading()

--------------------------------------------------------------------------------
-- Basilisk band AI: the band's Malice (Stone Swim, Upchuck, Walleye). Lash Out
-- and Neurotoxin Splash hit enemies only and cost nothing, so the monster
-- trigger fallback takes them.
--------------------------------------------------------------------------------

local basiliskGroup = {"Basilisk"}

local abilityPause = 1.0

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

local function FindMaliceAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == name and ability.categorization == "Malice" then
            return ability
        end
    end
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

--------------------------------------------------------------------------------
-- Malice: Stone Swim (3). A basilisk burrows (damage immunity 2 underground)
-- and moves its speed: an extra move for one that cannot reach an enemy this
-- turn. The move's square comes from the monster prompt fallback (a square
-- next to an enemy).
--------------------------------------------------------------------------------

MonsterAI:RegisterMaliceAbility{
    id = "Basilisk Malice: Stone Swim",
    monsterGroups = basiliskGroup,
    abilities = {"Stone Swim"},
    description = "Spend 3 Malice to give a basilisk acting this turn an extra underground move when its own move cannot reach an enemy but two moves can.",
    score = function(self, ai, token, ability, context)
        local enemies = context.enemyTokens or {}
        local best = nil
        for _,actor in ipairs(context.actingTokens or {}) do
            local actorAbility = LiveCreature(actor) and not IsMinion(actor) and FindMaliceAbility(actor, "Stone Swim") or nil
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
            return nil, "no basilisk needs the extra move to reach an enemy"
        end
        return {score = 0.68, actor = best.actor}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local actor = scoringInfo.actor
        if not LiveCreature(actor) then
            return
        end
        local actorAbility = FindMaliceAbility(actor, "Stone Swim") or ability
        ai:RunWithTokenControl(actor, function()
            ai:ExecuteAbility(actor, actorAbility, {{token = actor}}, {sleep = abilityPause})
        end)
    end,
}

--------------------------------------------------------------------------------
-- Malice: Upchuck (5). A 3 cube within 10 of the caster: 4 damage to each
-- enemy, prone on a good roll.
--------------------------------------------------------------------------------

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

--HasLineOfEffect, not GetLineOfSight: it also applies the Dazzled range limit, as player targeting does.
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

MonsterAI:RegisterMaliceAbility{
    id = "Basilisk Malice: Upchuck",
    monsterGroups = basiliskGroup,
    abilities = {"Upchuck"},
    description = "Spend 5 Malice to spit at a 3 cube within 10 that catches at least two enemies.",
    score = function(self, ai, token, ability, context)
        local best = nil
        for _,actor in ipairs(context.actingTokens or {}) do
            local actorAbility = LiveCreature(actor) and FindMaliceAbility(actor, "Upchuck") or nil
            if actorAbility ~= nil and actorAbility:CanAfford(actor) then
                local plan = FindBestCubePlan(actor, actorAbility, context.enemyTokens or {})
                if plan ~= nil and plan.count >= 2 and (best == nil or plan.count > best.count) then
                    best = {actor = actor, center = plan.center, count = plan.count}
                end
            end
        end
        if best == nil then
            return nil, "no cube catches two enemies"
        end
        return {score = math.min(0.9, 0.7 + (best.count - 2)*0.06), actor = best.actor, center = best.center}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local actor = scoringInfo.actor
        if not LiveCreature(actor) then
            return
        end
        local actorAbility = FindMaliceAbility(actor, "Upchuck") or ability
        ai:RunWithTokenControl(actor, function()
            local area = BuildCubeArea(actor, actorAbility, scoringInfo.center)
            local targets = TokensInArea(actor, actorAbility, area)
            ai:ExecuteAbility(actor, DeepCopy(actorAbility), targets, {
                sleep = abilityPause,
                symbols = {targetArea = area},
                targetArea = area,
            })
        end)
    end,
}

--------------------------------------------------------------------------------
-- Malice: Walleye (7). A basilisk spits reflective spittle on an adjacent wall
-- and its Petrifying Eye Beams becomes a 20 x 3 line. The data (implementation
-- 3) draws no wall: it gives the basilisk an effect for the rest of the
-- encounter that sets the beam to 20 x 3 within 4. The beam is then aimed by the
-- generic AI. Cast only by a basilisk with the beam, standing next to a wall
-- (the rules need the vertical surface), when the longer beam reaches enemies
-- the normal one cannot this turn.
--------------------------------------------------------------------------------

local walleyeEffectId = "cad397c2-254c-4ec5-a2ea-4daed5bcb1ec"
local walleyeBeamLength = 20

local function FindAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == name and ability.categorization ~= "Malice" then
            return ability
        end
    end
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

local function AdjacentToWall(token)
    local result = false
    pcall(function() result = token:IsAdjacentToWall() == true end)
    return result
end

--Enemies the basilisk's beam cannot reach this turn (beyond its move plus the
--line) that a 20-square beam from where it stands would.
local function EnemiesOnlyWalleyeReaches(actor, beam, enemies)
    local speed = actor.properties:CurrentMovementSpeed() or 0
    local reach = beam:GetRange(actor.properties) + beam:GetLineDistance(actor.properties)
    local count = 0
    for _,enemy in ipairs(enemies) do
        if LiveCreature(enemy) then
            local distance = MonsterAI.TargetDistance(actor, enemy)
            if distance > speed + reach and distance <= walleyeBeamLength then
                count = count + 1
            end
        end
    end
    return count
end

MonsterAI:RegisterMaliceAbility{
    id = "Basilisk Malice: Walleye",
    monsterGroups = basiliskGroup,
    abilities = {"Walleye"},
    description = "Spend 7 Malice to stretch a basilisk's eye beams from a wall beside it when they could then reach enemies they cannot otherwise reach this turn.",
    score = function(self, ai, token, ability, context)
        local enemies = context.enemyTokens or {}
        local best = nil
        for _,actor in ipairs(context.actingTokens or {}) do
            local actorAbility = LiveCreature(actor) and FindMaliceAbility(actor, "Walleye") or nil
            local beam = LiveCreature(actor) and FindAbility(actor, "Petrifying Eye Beams") or nil
            if actorAbility ~= nil and beam ~= nil and actorAbility:CanAfford(actor)
                and not HasOngoingEffect(actor, walleyeEffectId) and AdjacentToWall(actor) then
                local count = EnemiesOnlyWalleyeReaches(actor, beam, enemies)
                if count > 0 and (best == nil or count > best.count) then
                    best = {actor = actor, count = count}
                end
            end
        end
        if best == nil then
            return nil, "no basilisk by a wall would reach more enemies with Walleye"
        end
        return {score = math.min(0.82, 0.7 + (best.count - 1)*0.04), actor = best.actor}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local actor = scoringInfo.actor
        if not LiveCreature(actor) then
            return
        end
        local actorAbility = FindMaliceAbility(actor, "Walleye") or ability
        ai:RunWithTokenControl(actor, function()
            ai:ExecuteAbility(actor, actorAbility, {{token = actor}}, {sleep = abilityPause})
        end)
    end,
}
