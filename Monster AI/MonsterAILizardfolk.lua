local mod = dmhub.GetModLoading()

--------------------------------------------------------------------------------
-- Lizardfolk band AI: the band's Malice (Net Trap, Flood the Shores), the
-- Lizardfolk Deathrex's villain actions, Trundle and Ripper Spear's grab, and
-- the band's Reptilian Escape and Swat the Fly triggers. Water Pit is not
-- registered (its data is only partly automated).
--------------------------------------------------------------------------------

local lizardfolkGroup = {"Lizardfolk"}
local deathrexMonster = {"Lizardfolk Deathrex"}
local lizardfolkMonsters = {
    "Lizardfolk Bloodeye", "Lizardfolk Deathrex", "Lizardfolk Grunt", "Lizardfolk Scaletooth",
    "Lizardfolk Shellguard", "Lizardfolk Skyterror", "Lizardfolk Terrorsoar", "Lizardfolk Tonguer",
}

local abilityPause = 1.0

--Flood the Shores' buff on every lizardfolk: present means the map is flooded.
local floodEffectId = "5c9947cc-74f1-4795-8490-4bd652bfff99"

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

local function IsLizardfolk(token)
    return LiveCreature(token) and HasKeyword(token, "Lizardfolk")
end

local function CurrentMalice()
    return CharacterResource.GetMalice() or 0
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

local function NearestEnemy(token, enemies)
    local best = nil
    local bestDistance = nil
    for _,enemy in ipairs(enemies) do
        if LiveCreature(enemy) then
            local distance = MonsterAI.TargetDistance(token, enemy)
            if bestDistance == nil or distance < bestDistance then
                best = enemy
                bestDistance = distance
            end
        end
    end
    return best, bestDistance
end

local function CanStrikeThisTurn(token, enemies)
    local _, nearest = NearestEnemy(token, enemies)
    local speed = token.properties:CurrentMovementSpeed() or 0
    return nearest ~= nil and nearest <= speed + StrikeReach(token)
end

--------------------------------------------------------------------------------
-- Malice: Net Trap (3, the caster's maneuver). A 3x3 net between a lizardfolk
-- and the enemies coming at it; the first enemy to step in is caught.
--------------------------------------------------------------------------------

local function FindMaliceAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == name and ability.categorization == "Malice" then
            return ability
        end
    end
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

--A net centre within range of the actor, empty of enemies (they must step
--in), and closer to the actor than the enemies within 2-5 of it that are
--likely to walk through it.
local function PlanNetTrap(actor, ability, enemies)
    local range = ability:GetRange(actor.properties)
    local best = nil
    for _,loc in ipairs(actor.loc:LocsInRadius(range)) do
        if actor:Distance(loc) <= range and actor:Distance(loc) >= 1 then
            local approaching = 0
            local blocked = false
            for _,enemy in ipairs(enemies) do
                local distance = enemy:Distance(loc)
                if distance <= 1 then
                    blocked = true
                    break
                end
                if distance <= 5 and MonsterAI.TargetDistance(actor, enemy) > actor:Distance(loc) then
                    approaching = approaching + 1
                end
            end
            if not blocked and approaching > 0 and (best == nil or approaching > best.count) then
                best = {center = loc, count = approaching}
            end
        end
    end
    return best
end

MonsterAI:RegisterMaliceAbility{
    id = "Lizardfolk Malice: Net Trap",
    monsterGroups = lizardfolkGroup,
    abilities = {"Net Trap"},
    description = "Spend 3 Malice and a lizardfolk's maneuver to net the ground two or more approaching enemies must cross.",
    score = function(self, ai, token, ability, context)
        local enemies = context.enemyTokens or {}
        local best = nil
        for _,actor in ipairs(context.actingTokens or {}) do
            local actorAbility = IsLizardfolk(actor) and FindMaliceAbility(actor, "Net Trap") or nil
            if actorAbility ~= nil and actorAbility:CanAfford(actor) then
                local plan = PlanNetTrap(actor, actorAbility, enemies)
                local value = plan ~= nil and plan.count - cond(IsMinion(actor), 0, 0.1) or 0
                if plan ~= nil and plan.count >= 2 and (best == nil or value > best.value) then
                    best = {actor = actor, center = plan.center, count = plan.count, value = value}
                end
            end
        end
        if best == nil then
            return nil, "no net spot two approaching enemies must cross"
        end
        return {score = math.min(0.75, 0.66 + (best.count - 2)*0.03), actor = best.actor, center = best.center}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local actor = scoringInfo.actor
        if not LiveCreature(actor) then
            return
        end
        local actorAbility = FindMaliceAbility(actor, "Net Trap") or ability
        ai:RunWithTokenControl(actor, function()
            local area = BuildCubeArea(actor, actorAbility, scoringInfo.center)
            ai:ExecuteAbility(actor, DeepCopy(actorAbility), {}, {
                sleep = abilityPause,
                symbols = {targetArea = area},
                targetArea = area,
            })
        end)
    end,
}

--------------------------------------------------------------------------------
-- Malice: Flood the Shores (7). Once per encounter: the map floods and every
-- lizardfolk gets an edge and double swim speed in the water.
--------------------------------------------------------------------------------

MonsterAI:RegisterMaliceAbility{
    id = "Lizardfolk Malice: Flood the Shores",
    monsterGroups = lizardfolkGroup,
    abilities = {"Flood the Shores"},
    description = "Spend 7 Malice once per encounter to flood the map while at least three lizardfolk fight on (minions count half).",
    score = function(self, ai, token, ability, context)
        local fighters = 0
        for _,ally in ipairs(context.allyTokens or {}) do
            if IsLizardfolk(ally) then
                if HasOngoingEffect(ally, floodEffectId) then
                    return nil, "the map is already flooded"
                end
                fighters = fighters + cond(IsMinion(ally), 0.5, 1)
            end
        end
        if fighters < 3 then
            return nil, "too few lizardfolk to benefit"
        end
        return {score = math.min(0.85, 0.7 + (fighters - 3)*0.03)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, DeepCopy(ability), nil, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Lizardfolk Deathrex: Ripper Spear's 1-Malice grab, Trundle, villain actions.
--------------------------------------------------------------------------------

--Ripper Spear: "1 Malice: one target adjacent to the deathrex is grabbed".
--Worth the Malice whenever an adjacent target is not already grabbed.
MonsterAI:RegisterPrompt{
    id = "Lizardfolk Deathrex: Ripper Spear Grab",
    prompts = {"Lizardfolk Deathrex:Ripper Spear Grab Effect"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if CurrentMalice() < 1 then
            return {decline = true, reason = "no Malice for the grab"}
        end
        local best = nil
        for _,enemy in ipairs(EnemiesOf(casterToken)) do
            if MonsterAI.TargetDistance(casterToken, enemy) <= abilityClone:GetRange(casterToken.properties, symbols)
                and not enemy.properties:HasNamedCondition("Grabbed")
                and abilityClone:TargetPassesFilter(casterToken, enemy, symbols or {}) then
                if best == nil or DefaultTargetScore(enemy) > DefaultTargetScore(best) then
                    best = enemy
                end
            end
        end
        if best == nil then
            return {decline = true, reason = "no adjacent target to grab"}
        end
        --ExecuteInvoke's AI-resolved path bypasses the action bar, so the Malice
        --is only paid when this flag is on the accepted ability.
        abilityClone._tmp_payInvokedCost = true
        return {targets = {{token = best}}}
    end,
}

--Trundle is a maneuver that moves the deathrex its speed: an extra move for a
--turn when its normal move cannot bring Ripper Spear into reach.
local function PlanTrundle(ai, token)
    local enemies = EnemiesOf(token)
    local target, distance = NearestEnemy(token, enemies)
    local speed = token.properties:CurrentMovementSpeed() or 0
    if target == nil or distance <= speed + StrikeReach(token) then
        return nil
    end
    local best = nil
    for _,info in pairs(ai:CalculateMovementPaths(token, speed*10, nil)) do
        local closeness = ai:TargetDistanceFromLoc(token, target, info.loc)
        if closeness ~= nil and (best == nil or closeness < best.distance
            or (closeness == best.distance and (info.cost or 0) < best.cost)) then
            best = {loc = info.loc, distance = closeness, cost = info.cost or 0}
        end
    end
    if best == nil or best.distance >= distance then
        return nil
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Lizardfolk Deathrex: Trundle",
    category = "Maneuvers",
    monsters = deathrexMonster,
    abilities = {"Trundle"},
    description = "Use the maneuver to move toward the nearest enemy when the normal move cannot bring Ripper Spear into reach.",
    score = function(self, ai, token, ability)
        local plan = PlanTrundle(ai, token)
        if plan == nil then
            return nil, "an enemy is in reach without Trundle"
        end
        return {score = 0.6, loc = plan.loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:SetTargetsForExpectedPrompt{
            casterid = token.charid,
            targets = {{loc = scoringInfo.loc}},
            abilityName = "Move",
        }
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}

--Allies within range of an ability centred on the deathrex that can strike this turn.
local function AlliesInRange(token, ability, mustStrike)
    local range = ability:GetRange(token.properties)
    local enemies = EnemiesOf(token)
    local count = 0
    for _,ally in ipairs(dmhub.allTokens) do
        if LiveCreature(ally) and not ally.playerControlled and not IsHostile(token, ally)
            and MonsterAI.TargetDistance(token, ally) <= range
            and (not mustStrike or CanStrikeThisTurn(ally, enemies)) then
            count = count + cond(IsMinion(ally), 0.5, 1)
        end
    end
    return count
end

MonsterAI:RegisterVillainAction{
    id = "Lizardfolk Deathrex: Snack Attack",
    monsters = deathrexMonster,
    abilities = {"Snack Attack"},
    description = "Each ally within 10 (and the deathrex) moves and free strikes; better the more of them can reach an enemy.",
    score = function(self, ai, token, ability, context)
        local strikers = AlliesInRange(token, ability, true)
        if strikers == 0 then
            return nil, "no ally can reach an enemy"
        end
        return {score = math.min(0.95, 0.4 + strikers*0.12)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

MonsterAI:RegisterVillainAction{
    id = "Lizardfolk Deathrex: Shed Some Skin",
    monsters = deathrexMonster,
    abilities = {"Shed Some Skin"},
    description = "Shift away and leave a shed-skin duplicate behind, best when the deathrex is surrounded or hurt.",
    score = function(self, ai, token, ability, context)
        local adjacent = 0
        for _,enemy in ipairs(EnemiesOf(token)) do
            if MonsterAI.TargetDistance(token, enemy) <= 1 then
                adjacent = adjacent + 1
            end
        end
        local hurt = token.properties:CurrentHitpoints() <= token.properties:MaxHitpoints()*0.5
        local score = 0.35 + math.min(2, adjacent)*0.15 + cond(hurt, 0.2, 0)
        return {score = math.min(0.9, score)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}

MonsterAI:RegisterVillainAction{
    id = "Lizardfolk Deathrex: Thresher Thrasher",
    monsters = deathrexMonster,
    abilities = {"Thresher Thrasher"},
    description = "Each ally within 10 moves its speed and gains free strikes for the encounter; better with more allies.",
    score = function(self, ai, token, ability, context)
        local allies = AlliesInRange(token, ability, false)
        if allies == 0 then
            return nil, "no ally within 10"
        end
        return {score = math.min(0.95, 0.45 + allies*0.08)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Triggers.
--------------------------------------------------------------------------------

--How bad the worst condition on the creature is (MonsterAI.conditionSeverity).
local function WorstConditionSeverity(token)
    local conditionsTable = dmhub.GetTable(CharacterCondition.tableName) or {}
    local worst = 0
    local function Rate(conditionid)
        local condition = conditionsTable[conditionid]
        if condition ~= nil and condition:try_get("buffType", "debuff") ~= "buff" then
            local severity = MonsterAI.conditionSeverity[string.lower(condition.name or "")]
                or MonsterAI.defaultHarmSeverity
            worst = math.max(worst, severity)
        end
    end
    for conditionid,_ in pairs(token.properties:try_get("inflictedConditions", {})) do
        Rate(conditionid)
    end
    local effectsTable = dmhub.GetTable("characterOngoingEffects") or {}
    for _,effect in ipairs(token.properties:ActiveOngoingEffects()) do
        local info = effectsTable[effect.ongoingEffectid]
        if info ~= nil and info:try_get("condition", "none") ~= "none" then
            Rate(info.condition)
        end
    end
    return worst
end

local function EnemyAdjacent(token)
    for _,enemy in ipairs(EnemiesOf(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= 1 then
            return true
        end
    end
    return false
end

--The tail goes once: knocked prone, only lose it when an enemy is next to the
--lizardfolk (standing up otherwise costs just a maneuver). Grabbed, slowed and
--weakened escapes are always taken (the monster fallback activates them).
MonsterAI:RegisterTrigger{
    id = "Lizardfolk: Reptilian Escape Prone",
    monsters = lizardfolkMonsters,
    abilities = {"Reptilian Escape Prone"},
    description = "Lose the tail to escape prone only when an enemy is adjacent.",
    handler = function(ai, token, triggerInfo)
        if EnemyAdjacent(token) then
            return {activate = true}
        end
        return {dismiss = true}
    end,
}

--Rex Reptilian Escape fires on any EoT or save-ends effect; keep the tail for
--one at least as bad as slowed.
local rexEscapeMinimumSeverity = 3

MonsterAI:RegisterTrigger{
    id = "Lizardfolk Deathrex: Rex Reptilian Escape",
    monsters = deathrexMonster,
    abilities = {"Rex Reptilian Escape"},
    description = "Lose the tail only to end an effect at least as bad as slowed.",
    handler = function(ai, token, triggerInfo)
        local worst = WorstConditionSeverity(token)
        --0: the new effect is not visible yet, so take the escape as the fallback would.
        if worst == 0 or worst >= rexEscapeMinimumSeverity then
            return {activate = true}
        end
        return {dismiss = true}
    end,
}

--Swat the Fly fires when any creature moves away from the deathrex, allies
--included; only swat enemies.
MonsterAI:RegisterTrigger{
    id = "Lizardfolk Deathrex: Swat the Fly",
    monsters = deathrexMonster,
    abilities = {"Swat the Fly"},
    description = "Slide an enemy that moves away; never an ally.",
    handler = function(ai, token, triggerInfo)
        for _,charid in ipairs(triggerInfo.targets or {}) do
            local target = dmhub.GetTokenById(charid)
            if LiveCreature(target) and IsHostile(token, target) then
                return {activate = true}
            end
        end
        return {dismiss = true}
    end,
}

--Thresher Thrasher (the Deathrex's villain action) leaves each ally with a free
--strike against any creature that comes adjacent or starts its turn there, its
--own side included. Strike only enemies; the subject is remembered here so the
--strike prompt that follows aims at it.
local thresherSubjects = {}

MonsterAI:RegisterTrigger{
    id = "Lizardfolk: Thresher Thrasher",
    abilities = {"Thresher Thrasher"},
    description = "Free strike a creature that comes adjacent; never an ally.",
    handler = function(ai, token, triggerInfo)
        for _,charid in ipairs(triggerInfo.targets or {}) do
            local target = dmhub.GetTokenById(charid)
            if LiveCreature(target) and IsHostile(token, target) then
                thresherSubjects[token.charid] = charid
                return {activate = true}
            end
        end
        return {dismiss = true}
    end,
}

--The strike's choices carry the filter "Cast.HasTarget(Target)", which only the
--cast itself can evaluate, so the shared free-strike planner (which checks
--filters with no cast) finds no target. Pick the strike that reaches the
--remembered creature here; the cast checks the filter.
MonsterAI:RegisterPrompt{
    id = "Lizardfolk: Thresher Thrasher Free Strike",
    prompts = {"Thresher Thrasher - Free Strike"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local subjectid = thresherSubjects[casterToken.charid]
        thresherSubjects[casterToken.charid] = nil
        local subject = subjectid ~= nil and dmhub.GetTokenById(subjectid) or nil
        if not LiveCreature(subject) or not LiveCreature(casterToken) then
            return {decline = true, reason = "the creature to strike is gone"}
        end
        local distance = MonsterAI.TargetDistance(casterToken, subject)
        local best = nil
        for _,ability in ipairs(abilityClone:SynthesizeAbilities(casterToken.properties) or {}) do
            local melee = ability.name == "Melee Free Strike" or ability:HasKeyword("Melee")
            if ability:GetRange(casterToken.properties) >= distance
                and (best == nil or (melee and not best.melee)) then
                best = {ability = ability, melee = melee}
            end
        end
        if best == nil then
            --An empty answer would still cast the chooser; turn it down instead.
            return {decline = true, reason = "no free strike reaches the creature"}
        end
        return {targets = {{token = subject}}, abilityOverride = best.ability}
    end,
}
