local mod = dmhub.GetModLoading()

--Monster AI for the Time Raider band: its Malice, the Tyrannis's villain
--actions and the band's prompts and Malice-costing trigger. The free triggers
--(Precog Reflexes, Kuran'zoi Heraldry) go to the generic monster trigger
--fallback, which takes them. Also the hijack's Golden Sickles and Psi-Sickle,
--and the vertex's Invigorated March and Split Space.

local raiderGroup = {"Time Raider"}
local tyrannisMonsters = {"Time Raider Tyrannis"}

local abilityPause = 1.0

local PSI_CAGE_COST = 10
local psiCageFieldEffectId = "b7c1e9a4-0f52-4d38-9a61-3c8e2d5f7a10"
local psiCageCasterEffectId = "c4d2f8b6-1a63-4e79-8b52-9d7f3e6a4c21"
local recallModuleEffectId = "6807f4db-97c1-4483-8e06-4cbb1b3837e5"

local function LiveCreature(token)
    return token ~= nil and token.valid and not token.isObject and token.properties ~= nil
        and not token.properties:IsDead()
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

local function Malice()
    return tonumber(CharacterResource.GetMalice()) or 0
end

local function HasOngoingEffect(token, effectid)
    if not LiveCreature(token) then
        return false
    end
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

local function HasCreatureKeyword(token, keyword)
    local keywords = nil
    if LiveCreature(token) then
        pcall(function()
            keywords = token.properties:Keywords()
        end)
    end
    if type(keywords) ~= "table" then
        return false
    end
    keyword = string.lower(keyword)
    for name,value in pairs(keywords) do
        if value and string.lower(tostring(name)) == keyword then
            return true
        end
    end
    return false
end

local function IsTimeRaider(token)
    return HasCreatureKeyword(token, "Time Raider")
end

local function MaxStamina(token)
    local result = 0
    pcall(function()
        result = tonumber(token.properties:MaxHitpoints()) or 0
    end)
    return result
end

local function NearestEnemyDistance(token, enemies)
    local best = nil
    for _,enemy in ipairs(enemies) do
        local distance = MonsterAI.TargetDistance(token, enemy)
        if best == nil or distance < best then
            best = distance
        end
    end
    return best
end

--Any aura on the map with this name (the Gravity Well, a Split Space portal).
local function AurasNamed(name, owner)
    local result = {}
    for _,tok in ipairs(dmhub.allTokens) do
        if tok.valid and tok.properties ~= nil and (owner == nil or tok.charid == owner.charid) then
            for _,inst in ipairs(tok.properties:try_get("auras", {})) do
                local instName = nil
                pcall(function()
                    instName = inst.name
                    if instName == nil then
                        local def = inst:try_get("aura")
                        instName = def ~= nil and def:try_get("name") or nil
                    end
                end)
                if instName == name then
                    result[#result+1] = inst
                end
            end
        end
    end
    return result
end

local function TokensInArea(casterToken, ability, area)
    local result = {}
    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
        if LiveCreature(target) and ability:TargetPassesFilter(casterToken, target, {targetArea = area}) then
            result[#result+1] = {token = target}
        end
    end
    return result
end

local function BuildCubeArea(token, ability, anchor, radius)
    return dmhub.CalculateShape{
        shape = "cube",
        targetPoint = token:PosAtLoc(anchor),
        token = token,
        range = ability:GetRange(token.properties),
        radius = radius or ability:GetRadius(token.properties),
        checklos = false,
        altitude = anchor.altitude * dmhub.unitsPerSquare,
    }
end

--------------------------------------------------------------------------------
-- Saving up for Psi-Cage.
--------------------------------------------------------------------------------

--Psi-Cage lasts the encounter: initiative queue guid -> true once cast.
local g_psiCageUsed = {}

local function PsiCageUsed(queue)
    queue = queue or dmhub.initiativeQueue
    if queue ~= nil and g_psiCageUsed[queue.guid] then
        return true
    end
    for _,other in ipairs(dmhub.allTokens) do
        if HasOngoingEffect(other, psiCageCasterEffectId) or HasOngoingEffect(other, psiCageFieldEffectId) then
            return true
        end
    end
    return false
end

--True when spending `cost` now would put off Psi-Cage: it is unused, two or
--more enemies are left, and Malice would otherwise reach 10 by next round
--(it grows by about the number of heroes plus the round number each round).
local function SavingForPsiCage(token, cost, queue)
    if PsiCageUsed(queue) then
        return false
    end
    local enemies = #EnemyTokens(token)
    if enemies < 2 then
        return false
    end
    local malice = Malice()
    if malice >= PSI_CAGE_COST then
        return malice - cost < PSI_CAGE_COST
    end
    queue = queue or dmhub.initiativeQueue
    local round = queue ~= nil and tonumber(queue.round) or 1
    return malice + enemies + round + 1 >= PSI_CAGE_COST
end

--------------------------------------------------------------------------------
-- Malice.
--------------------------------------------------------------------------------

--Best 5 cube within 3 for the well: enemies caught; the aura only hinders enemies.
local function FindGravityWellPlan(token, ability)
    local range = ability:GetRange(token.properties)
    local radius = math.max(1, tonumber(ability:GetRadius(token.properties)) or 1)
    local best = nil
    local checked = {}
    for _,enemy in ipairs(EnemyTokens(token)) do
        for dx = 1 - radius, 0 do
            for dy = 1 - radius, 0 do
                local anchor = enemy.loc:dir(dx, dy)
                local key = string.format("%d,%d", anchor.x, anchor.y)
                if not checked[key] and token:Distance(anchor) <= range then
                    checked[key] = true
                    local area = BuildCubeArea(token, ability, anchor, radius)
                    local enemies = 0
                    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
                        if LiveCreature(target) and not target:IsFriend(token) then
                            enemies = enemies + 1
                        end
                    end
                    if enemies > 0 and (best == nil or enemies > best.enemies) then
                        best = {anchor = anchor, enemies = enemies}
                    end
                end
            end
        end
    end
    return best
end

MonsterAI:RegisterMaliceAbility{
    id = "Time Raider Malice: Gravity Well",
    monsterGroups = raiderGroup,
    abilities = {"Gravity Well"},
    description = "Spend 3 Malice to drop a gravity well on two or more enemies while no well is up.",
    score = function(self, ai, token, ability, context)
        if #AurasNamed("Gravity Well") > 0 then
            return nil, "a gravity well is already up"
        end
        if SavingForPsiCage(token, 3, context.initiativeQueue) then
            return nil, "saving Malice for Psi-Cage"
        end
        local plan = FindGravityWellPlan(token, ability)
        if plan == nil or plan.enemies < 2 then
            return nil, "no cube within 3 catches two enemies"
        end
        return {score = math.min(0.88, 0.58 + plan.enemies*0.07), anchor = plan.anchor, enemies = plan.enemies}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local area = BuildCubeArea(token, ability, scoringInfo.anchor)
        ai:ExecuteAbility(token, ability, TokensInArea(token, ability, area), {
            sleep = abilityPause,
            symbols = {targetArea = area},
            targetArea = area,
        })
    end,
}

MonsterAI:RegisterMaliceAbility{
    id = "Time Raider Malice: Recall Module",
    monsterGroups = raiderGroup,
    abilities = {"Recall Module"},
    description = "Spend 5 Malice to give every time raider +3 speed and a teleporting move when two or more are out of reach of the enemies.",
    score = function(self, ai, token, ability, context)
        if HasOngoingEffect(token, recallModuleEffectId) then
            return nil, "Recall Module is already up this round"
        end
        if SavingForPsiCage(token, 5, context.initiativeQueue) then
            return nil, "saving Malice for Psi-Cage"
        end
        local enemies = EnemyTokens(token)
        if #enemies == 0 then
            return nil, "no enemies"
        end
        local far, raiders = 0, 0
        for _,ally in ipairs(dmhub.allTokens) do
            if LiveCreature(ally) and ally:IsFriend(token) and IsTimeRaider(ally) then
                raiders = raiders + 1
                local speed = 5
                pcall(function()
                    speed = tonumber(ally.properties:CurrentMovementSpeed()) or 5
                end)
                local nearest = NearestEnemyDistance(ally, enemies) or 0
                if nearest > speed + 1 then
                    far = far + 1
                end
            end
        end
        if far < 2 then
            return nil, "fewer than two time raiders out of reach"
        end
        return {score = math.min(0.85, 0.57 + far*0.06 + raiders*0.01)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local area = dmhub.CalculateShape{shape = "map", token = token}
        local targets = TokensInArea(token, ability, area)
        if #targets == 0 then
            return
        end
        ai:ExecuteAbility(token, ability, targets, {
            sleep = abilityPause,
            symbols = {targetArea = area},
            targetArea = area,
        })
    end,
}

--Cast from the time raider with the highest Stamina maximum (its implementation
--note): the field ends when that raider drops, so only it may cast.
MonsterAI:RegisterMaliceAbility{
    id = "Time Raider Malice: Psi-Cage",
    monsterGroups = raiderGroup,
    abilities = {"Psi-Cage"},
    description = "Spend 10 Malice once per encounter, from the raider with the most Stamina, to cage two or more enemies in a psionic field.",
    score = function(self, ai, token, ability, context)
        if PsiCageUsed(context.initiativeQueue) then
            return nil, "Psi-Cage is already up"
        end
        local ownMax = MaxStamina(token)
        for _,ally in ipairs(dmhub.allTokens) do
            if LiveCreature(ally) and ally.charid ~= token.charid and ally:IsFriend(token)
                and IsTimeRaider(ally) and MaxStamina(ally) > ownMax then
                return nil, "another time raider has a higher Stamina maximum"
            end
        end
        local area = dmhub.CalculateShape{shape = "map", token = token}
        local enemies, allies = 0, 0
        for _,info in ipairs(TokensInArea(token, ability, area)) do
            if info.token:IsFriend(token) then
                allies = allies + 1
            else
                enemies = enemies + 1
            end
        end
        if enemies < 2 then
            return nil, "fewer than two enemies"
        end
        if allies >= enemies then
            return nil, "the field would catch as many allies as enemies"
        end
        return {score = math.min(0.97, 0.82 + enemies*0.03 - allies*0.05)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local area = dmhub.CalculateShape{shape = "map", token = token}
        local targets = {}
        for _,info in ipairs(TokensInArea(token, ability, area)) do
            if not info.token:IsFriend(token) then
                targets[#targets+1] = info
            end
        end
        if #targets == 0 then
            return
        end
        local queue = context.initiativeQueue
        if queue ~= nil then
            g_psiCageUsed[queue.guid] = true
        end
        ai:ExecuteAbility(token, ability, targets, {
            sleep = abilityPause,
            symbols = {targetArea = area},
            targetArea = area,
        })
    end,
}

--------------------------------------------------------------------------------
-- Triggers and prompts.
--------------------------------------------------------------------------------

--Buss Buffer halves the damage for the cannonfall and every target of the
--triggering area or ranged ability: worth 1 Malice unless it is being saved.
MonsterAI:RegisterTrigger{
    id = "Time Raider Cannonfall: Buss Buffer",
    monsters = {"Time Raider Cannonfall"},
    abilities = {"Buss Buffer"},
    triggers = {"Buss Buffer"},
    description = "Pay 1 Malice to halve the damage of a ranged or area attack, unless the Malice is being saved for Psi-Cage.",
    handler = function(ai, token, triggerInfo)
        local cost = tonumber(triggerInfo:try_get("heroicResourceCost")) or 1
        if cost <= 0 then
            cost = 1
        end
        if Malice() < cost or SavingForPsiCage(token, cost) then
            return {dismiss = true}
        end
        return {activate = true}
    end,
}

--Hijack charid -> the enemy its Psi-Sickle is aimed at, while the move casts it.
local g_psiSickleTargets = {}

--Psi-Sickle against a larger target moves the hijack next to it. The fallback
--would pick any square next to any enemy, so this picks one next to the larger
--enemy within the sickle's reach, the cheapest to walk to.
MonsterAI:RegisterPrompt{
    prompts = {"Time Raider Hijack:Psi-Sickle"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if abilityClone.targetType ~= "emptyspace" or not LiveCreature(casterToken) then
            return nil
        end
        local ownSize = 1
        pcall(function()
            ownSize = tonumber(casterToken.properties:GetCalculatedCreatureSizeAsNumber()) or 1
        end)
        --the enemy the hijack's Psi-Sickle move chose, when it planned one.
        local target = g_psiSickleTargets[casterToken.charid]
        local bestDistance = nil
        if target ~= nil and not LiveCreature(target) then
            target = nil
        end
        for _,enemy in ipairs(target == nil and EnemyTokens(casterToken) or {}) do
            local size = 1
            pcall(function()
                size = tonumber(enemy.properties:GetCalculatedCreatureSizeAsNumber()) or 1
            end)
            local distance = MonsterAI.TargetDistance(casterToken, enemy)
            if size > ownSize and distance <= 5 and (bestDistance == nil or distance < bestDistance) then
                target, bestDistance = enemy, distance
            end
        end
        if target == nil then
            return nil
        end
        local range = tonumber(abilityClone:GetRange(casterToken.properties, symbols)) or 10
        local best = nil
        for _,info in pairs(casterToken:CalculatePathfindingArea(range*10) or {}) do
            local loc = info.loc
            if loc ~= nil and not ai:MovementLocOverlapsCreature(casterToken, loc)
                and ai:TargetDistanceFromLoc(casterToken, target, loc) <= 1 then
                local cost = tonumber(info.cost) or 0
                if best == nil or cost < best.cost then
                    best = {loc = loc, cost = cost}
                end
            end
        end
        if best == nil then
            return nil
        end
        return {targets = {{loc = best.loc}}}
    end,
}

--Where a Split Space portal leads: next to the time raiders and as far from the
--heroes as possible, so a hero who goes through lands alone among the raiders.
MonsterAI:RegisterPrompt{
    prompts = {"Time Raider Vertex:Split Space Destination"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not LiveCreature(casterToken) then
            return nil
        end
        local enemies = EnemyTokens(casterToken)
        if #enemies == 0 then
            return nil
        end
        local allies = {}
        for _,ally in ipairs(dmhub.allTokens) do
            if LiveCreature(ally) and ally.charid ~= casterToken.charid and ally:IsFriend(casterToken) then
                allies[#allies+1] = ally
            end
        end
        if #allies == 0 then
            allies[1] = casterToken
        end
        local best = nil
        local seen = {}
        for _,ally in ipairs(allies) do
            for _,loc in ipairs(ally:GetLocsWithinRadius(2) or {}) do
                local key = string.format("%d,%d", loc.x, loc.y)
                if not seen[key] and #(dmhub.GetTokensAtLoc(loc) or {}) == 0 then
                    seen[key] = true
                    local nearestEnemy = nil
                    for _,enemy in ipairs(enemies) do
                        local distance = loc:DistanceInTiles(enemy.loc)
                        if nearestEnemy == nil or distance < nearestEnemy then
                            nearestEnemy = distance
                        end
                    end
                    local alliesNear = 0
                    for _,other in ipairs(allies) do
                        if loc:DistanceInTiles(other.loc) <= 2 then
                            alliesNear = alliesNear + 1
                        end
                    end
                    local value = math.min(12, nearestEnemy or 0) + math.min(3, alliesNear)*2
                    if best == nil or value > best.value then
                        best = {value = value, loc = loc}
                    end
                end
            end
        end
        if best == nil then
            return nil
        end
        return {targets = {{loc = best.loc}}}
    end,
}

--The vertex closes its portal (a free action) once it only threatens its own
--side: an ally stands in it and no enemy is in it or next to it.
MonsterAI:RegisterMove{
    id = "Time Raider Vertex: Dismiss Split Space",
    category = "Maneuvers",
    monsters = {"Time Raider Vertex"},
    abilities = {"Dismiss Split Space"},
    description = "Close the Split Space portal when allies stand in it and no enemy is in or next to it.",
    score = function(self, ai, token, ability)
        local portals = AurasNamed("Split Space", token)
        if #portals == 0 then
            return nil, "no portal open"
        end
        local squares = {}
        for _,inst in ipairs(portals) do
            local area = inst:try_get("area")
            for _,loc in ipairs(area ~= nil and area.locations or {}) do
                squares[#squares+1] = loc
            end
        end
        if #squares == 0 then
            return nil, "the portal has no area"
        end
        local alliesIn = 0
        for _,other in ipairs(dmhub.allTokens) do
            if LiveCreature(other) and other.charid ~= token.charid then
                local nearest = nil
                for _,square in ipairs(squares) do
                    local distance = math.max(math.abs(square.x - other.loc.x), math.abs(square.y - other.loc.y))
                    if nearest == nil or distance < nearest then
                        nearest = distance
                    end
                end
                if nearest ~= nil then
                    if not other:IsFriend(token) and nearest <= 1 then
                        return nil, "an enemy is in or next to the portal"
                    elseif other:IsFriend(token) and nearest == 0 then
                        alliesIn = alliesIn + 1
                    end
                end
            end
        end
        if alliesIn == 0 then
            return nil, "no ally stands in the portal"
        end
        return {score = 0.6}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Shared helpers for the hijack and the vertex.
--------------------------------------------------------------------------------

local movementPause = 0.6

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

local function CanSee(token, other)
    return token:GetLineOfSight(other, token.properties:GetPierceWalls()) > 0
end

local function FindAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == name then
            return ability
        end
    end
    return nil
end

local function SizeOf(token)
    local size = 1
    pcall(function()
        size = tonumber(token.properties:GetCalculatedCreatureSizeAsNumber()) or 1
    end)
    return size
end

--Runs fn while the AI also answers prompts for each of these creatures.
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
        error(err, 0)
    end
end

--------------------------------------------------------------------------------
-- Time Raider Hijack: Golden Sickles and Psi-Sickle.
--------------------------------------------------------------------------------

local hijackMonster = {"Time Raider Hijack"}

--Golden Sickles is implementation 3 (its "hidden from the bleeding target"
--clause is not automated), and the generic AI only plans implementation 4,
--so this hand-written move uses it. Its damage and bleeding work.
MonsterAI:RegisterMove{
    id = "Time Raider Hijack: Golden Sickles",
    category = "Main Actions",
    monsters = hijackMonster,
    abilities = {"Golden Sickles"},
    description = "The hijack's signature melee strike against the best enemy it can reach.",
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
        ai:ExecuteAbility(token, ability, {{token = targets[1].token}}, {sleep = abilityPause})
    end,
}

--Psi-Sickle brings an enemy within 5 next to the hijack: a larger one by
--moving the hijack to it, any other by pulling it 4. Used before Golden
--Sickles when that sets up a strike the hijack could not otherwise make this
--turn, or on a clearly better target (worth 0.25 more) than it can walk to.
local psiSickleBetterTarget = 0.25

local function PsiSicklePlan(ai, token, psi, sickles)
    local range = psi:GetRange(token.properties)
    local ownSize = SizeOf(token)
    local best = nil
    local largerReach = nil
    for _,enemy in ipairs(EnemyTokens(token)) do
        local distance = MonsterAI.TargetDistance(token, enemy)
        if distance > 1 and distance <= range and CanSee(token, enemy)
            and psi:TargetPassesFilter(token, enemy, {}) then
            local ok = true
            if SizeOf(enemy) > ownSize then
                --the hijack must find a free square next to it within the sickle's move.
                if largerReach == nil then
                    largerReach = token:CalculatePathfindingArea(10*10, {}) or {}
                end
                ok = false
                for _,info in pairs(largerReach) do
                    if info.loc ~= nil and not ai:MovementLocOverlapsCreature(token, info.loc)
                        and ai:TargetDistanceFromLoc(token, enemy, info.loc) <= 1 then
                        ok = true
                        break
                    end
                end
            end
            if ok and sickles:TargetPassesFilter(token, enemy, {}) then
                local value = StrikeTargetScore(enemy, 0)
                if best == nil or value > best.value then
                    best = {target = enemy, value = value}
                end
            end
        end
    end
    if best == nil then
        return nil, "no enemy within 5 that Psi-Sickle can bring next to the hijack"
    end
    local loc, walkValue = ai:FindBestMoveToUseStrike(token, sickles, StrikeTargetScore)
    if loc ~= nil and best.value < (walkValue or 0) + psiSickleBetterTarget then
        return nil, "Golden Sickles reaches as good a target by walking"
    end
    return best
end

--Delegates to the shared Pull! chooser (Draw Steel command prompts are named
--"Forced Movement: Pull", which it does not catch on its own).
MonsterAI:RegisterPrompt{
    id = "Time Raider Hijack: Psi-Sickle Pull",
    prompts = {"Time Raider Hijack:Forced Movement: Pull"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local generic = MonsterAI.prompts["Pull!"]
        if generic ~= nil then
            return generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
        end
    end,
}

MonsterAI:RegisterMove{
    id = "Time Raider Hijack: Psi-Sickle and Golden Sickles",
    category = "Main Actions",
    monsters = hijackMonster,
    abilities = {"Psi-Sickle", "Golden Sickles"},
    description = "Hook an enemy within 5 with Psi-Sickle, then strike it with Golden Sickles, when walking reaches no enemy or a worse one.",
    score = function(self, ai, token, psi, sickles)
        local plan, reason = PsiSicklePlan(ai, token, psi, sickles)
        if plan == nil then
            return nil, reason
        end
        --above the plain strike, so the hook comes first.
        return {score = 1.05, target = plan.target}
    end,
    execute = function(self, ai, token, scoringInfo, psi, sickles)
        local target = scoringInfo.target
        if not LiveCreature(target) then
            return false
        end
        g_psiSickleTargets[token.charid] = target
        local ok, err = pcall(function()
            ai:ExecuteAbility(token, psi, {{token = target}}, {sleep = abilityPause})
            ai:WaitForAbilityIdle(30)
        end)
        g_psiSickleTargets[token.charid] = nil
        if not ok then
            error(err, 0)
        end
        if not sickles:CanAfford(token) then
            return
        end
        --Strike the hooked enemy; if the pull left it out of reach, any enemy in reach.
        local here = ai:GetMovementToken(token).loc
        local targets = RankedTargets(ai, token, sickles, here)
        local pick = nil
        for _,info in ipairs(targets) do
            if info.token.charid == target.charid then
                pick = info.token
            end
        end
        if pick == nil and #targets > 0 then
            pick = targets[1].token
        end
        if pick ~= nil then
            MonsterAI.Sleep(movementPause)
            ai:ExecuteAbility(token, sickles, {{token = pick}}, {sleep = abilityPause})
        end
        --else the turn goes on, and the plain Golden Sickles move can still walk to strike.
    end,
}

--------------------------------------------------------------------------------
-- Time Raider Vertex: Invigorated March and Split Space.
--------------------------------------------------------------------------------

local vertexMonster = {"Time Raider Vertex"}
local marchScore = 1.1
local marchMinimumGain = 1.5
local splitSpaceScore = 1.05
local splitSpaceCost = 5

--The creature still has its turn to come this round (or is taking it now).
local function StillToAct(token)
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return true
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    if initiativeid == nil or queue.entries[initiativeid] == nil then
        return false
    end
    if initiativeid == queue:CurrentInitiativeId() then
        return true
    end
    return (tonumber(queue.entries[initiativeid].round) or 0) <= queue.round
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

--How far each target of Invigorated March shifts: the data's distance, or half
--the target's speed when the data gives none.
local function MarchShiftDistance(ability, ally)
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        local params = behavior:try_get("standardAbilityParams")
        local distance = type(params) == "table" and tonumber(params.distance) or nil
        if distance ~= nil then
            return distance
        end
    end
    return math.floor((ally.properties:CurrentMovementSpeed() or 0)/2)
end

--Each ally in the burst: a melee ally not yet in reach of an enemy shifts to
--the cheapest free square in reach of one; a ranged ally next to an enemy
--shifts to the cheapest square next to none from which it still sees one.
--Allies still to act this round count 1, the rest 0.5 (their gain waits).
local function MarchPlan(ai, token, ability)
    local range = ability:GetRange(token.properties)
    local enemies = EnemyTokens(token)
    local reserved = {}
    local moves = {}
    local allies = {}
    local gain = 0
    for _,ally in ipairs(dmhub.allTokens) do
        if LiveCreature(ally) and ally.charid ~= token.charid and ally:IsFriend(token)
            and not ally.playerControlled and MonsterAI.TargetDistance(token, ally) <= range
            and ability:TargetPassesFilter(token, ally, {}) then
            allies[#allies+1] = ally
            local ranged = MonsterAI.SignatureReach(ally) == "ranged"
            local reach = MeleeReach(ally)
            local adjacent, inReach = 0, false
            for _,enemy in ipairs(enemies) do
                local distance = MonsterAI.TargetDistance(ally, enemy)
                if distance <= 1 then
                    adjacent = adjacent + 1
                end
                if distance <= reach then
                    inReach = true
                end
            end
            local wantsMove = (ranged and adjacent > 0) or (not ranged and not inReach)
            if wantsMove then
                local best = nil
                local distance = MarchShiftDistance(ability, ally)
                for _,info in pairs(ally:CalculatePathfindingArea(distance*10, {"shift"}) or {}) do
                    local loc = info.loc
                    local key = loc ~= nil and loc.xyfloorOnly.str or nil
                    if loc ~= nil and not reserved[key] and not ai:MovementLocOverlapsCreature(ally, loc) then
                        local nearAny, nextTo = false, 0
                        for _,enemy in ipairs(enemies) do
                            local d = ai:TargetDistanceFromLoc(ally, enemy, loc)
                            if d ~= nil then
                                if d <= 1 then
                                    nextTo = nextTo + 1
                                end
                                if (ranged and d <= 5) or (not ranged and d <= reach) then
                                    nearAny = true
                                end
                            end
                        end
                        local fits = nearAny and (not ranged or nextTo == 0)
                        if fits and (best == nil or (info.cost or 0) < best.cost) then
                            best = {loc = loc, cost = info.cost or 0}
                        end
                    end
                end
                if best ~= nil then
                    reserved[best.loc.xyfloorOnly.str] = true
                    moves[ally.charid] = best
                    gain = gain + cond(StillToAct(ally), 1, 0.5)
                end
            end
        end
    end
    return {allies = allies, moves = moves, gain = gain}
end

MonsterAI:RegisterMove{
    id = "Time Raider Vertex: Invigorated March",
    category = "Maneuvers",
    monsters = vertexMonster,
    abilities = {"Invigorated March"},
    description = "Shift allies within 4: melee allies into reach of an enemy, ranged allies out of melee; used when it helps two or more (counting allies who already acted as half).",
    score = function(self, ai, token, ability)
        local plan = MarchPlan(ai, token, ability)
        if plan.gain < marchMinimumGain then
            return nil, string.format("only %.1f allies gain from the march", plan.gain)
        end
        return {score = marchScore, gain = plan.gain}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local plan = MarchPlan(ai, token, ability)
        --Shortest moves first so they do not block the others; allies with no
        --plan get their own square, which the shared Shift prompt treats as no move.
        local order = {}
        for _,ally in ipairs(plan.allies) do
            local move = plan.moves[ally.charid]
            order[#order+1] = {token = ally, cost = move ~= nil and move.cost or 1000}
            MonsterAI.plannedShiftDestinations[ally.charid] = move ~= nil and move.loc or ally.loc
        end
        table.sort(order, function(a, b) return a.cost < b.cost end)
        local targets = {}
        local marchers = {}
        for _,entry in ipairs(order) do
            targets[#targets+1] = {token = entry.token}
            marchers[#marchers+1] = entry.token
        end
        local area = dmhub.CalculateShape{
            shape = "RadiusFromCreature",
            token = token,
            radius = ability:GetRange(token.properties),
            checklos = false,
        }
        local ok, err = pcall(WithControlOf, ai, marchers, function()
            ai:ExecuteAbility(token, DeepCopy(ability), targets, {
                sleep = abilityPause,
                symbols = {targetArea = area},
                targetArea = area,
            })
            ai:WaitForAbilityIdle(60)
        end)
        for _,ally in ipairs(marchers) do
            MonsterAI.plannedShiftDestinations[ally.charid] = nil
        end
        if not ok then
            error(err, 0)
        end
    end,
}

--Split Space: a 2 cube portal within 10. A creature starting its turn in it
--is sent to the destination the vertex picks (next to the raiders, far from
--the heroes, see the prompt above). Opened over two or more enemies and no
--ally, while no portal of the vertex's is open and the Malice is not being
--saved for Psi-Cage.
local function FindSplitSpacePlan(token, ability)
    local range = ability:GetRange(token.properties)
    local radius = math.max(1, tonumber(ability:GetRadius(token.properties)) or 2)
    local best = nil
    local checked = {}
    for _,enemy in ipairs(EnemyTokens(token)) do
        for dx = 1 - radius, 0 do
            for dy = 1 - radius, 0 do
                local anchor = enemy.loc:dir(dx, dy)
                local key = string.format("%d,%d", anchor.x, anchor.y)
                if not checked[key] and token:Distance(anchor) <= range then
                    checked[key] = true
                    local area = BuildCubeArea(token, ability, anchor, radius)
                    local enemies, allies = 0, 0
                    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
                        if LiveCreature(target) then
                            if target:IsFriend(token) then
                                allies = allies + 1
                            else
                                enemies = enemies + 1
                            end
                        end
                    end
                    if allies == 0 and enemies > 0 and (best == nil or enemies > best.enemies) then
                        best = {anchor = anchor, enemies = enemies}
                    end
                end
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Time Raider Vertex: Split Space",
    category = "Main Actions",
    monsters = vertexMonster,
    abilities = {"Split Space"},
    description = "Spend 5 Malice to open a portal under two or more enemies and no ally while no portal is open.",
    score = function(self, ai, token, ability)
        if #AurasNamed("Split Space", token) > 0 then
            return nil, "a portal is already open"
        end
        if SavingForPsiCage(token, splitSpaceCost) then
            return nil, "saving Malice for Psi-Cage"
        end
        local plan = FindSplitSpacePlan(token, ability)
        if plan == nil or plan.enemies < 2 then
            return nil, "no cube within 10 holds two enemies and no ally"
        end
        return {score = splitSpaceScore, anchor = plan.anchor, enemies = plan.enemies}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local area = BuildCubeArea(token, ability, scoringInfo.anchor)
        ai:ExecuteAbility(token, ability, TokensInArea(token, ability, area), {
            sleep = abilityPause,
            symbols = {targetArea = area},
            targetArea = area,
        })
    end,
}

--------------------------------------------------------------------------------
-- Tyrannis villain actions.
--------------------------------------------------------------------------------

--Up to three allies within range, non-minions first, then those nearest the enemies.
local function WeWillWonTargets(token, ability)
    local range = ability:GetRange(token.properties)
    local enemies = EnemyTokens(token)
    local picks = {}
    for _,ally in ipairs(dmhub.allTokens) do
        if LiveCreature(ally) and ally.charid ~= token.charid and ally:IsFriend(token)
            and MonsterAI.TargetDistance(token, ally) <= range
            and ability:TargetPassesFilter(token, ally, {}) then
            local nearest = NearestEnemyDistance(ally, enemies) or 99
            picks[#picks+1] = {
                token = ally,
                value = cond(ally.properties.minion, 0, 10) - math.min(nearest, 20)*0.1,
            }
        end
    end
    table.sort(picks, function(a, b) return a.value > b.value end)
    local targets = {}
    local count = math.max(1, tonumber(ability:GetNumTargets(token)) or 3)
    for i=1,math.min(count, #picks) do
        targets[#targets+1] = {token = picks[i].token}
    end
    return targets
end

MonsterAI:RegisterVillainAction{
    id = "Time Raider Tyrannis: We Will Won!",
    monsters = tyrannisMonsters,
    abilities = {"We Will Won!"},
    description = "Give up to three allies within 10 (and the tyrannis) temporary Stamina and double speed, more urgently with more allies.",
    score = function(self, ai, token, ability, context)
        if #EnemyTokens(token) == 0 then
            return nil, "no enemies"
        end
        local targets = WeWillWonTargets(token, ability)
        return {score = math.min(1, 0.5 + #targets*0.12), targets = #targets}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local targets = WeWillWonTargets(token, ability)
        if #targets == 0 then
            --the tyrannis still gains the temporary Stamina from its caster behaviors.
            targets = {{token = token}}
        end
        ai:ExecuteAbility(token, ability, targets, {sleep = abilityPause})
    end,
}

--Conditions an ally would want to end.
local endableConditions = {"Bleeding", "Dazed", "Frightened", "Grabbed", "Prone", "Restrained", "Slowed", "Taunted", "Weakened"}

--Each ally within 10 ends a condition or effect; worth more the more allies
--are suffering one.
MonsterAI:RegisterVillainAction{
    id = "Time Raider Tyrannis: Stick To The Plan!",
    monsters = tyrannisMonsters,
    abilities = {"Stick To The Plan! "},
    description = "Let allies within 10 end a condition, more urgently the more of them are under one.",
    score = function(self, ai, token, ability, context)
        if #EnemyTokens(token) == 0 then
            return nil, "no enemies"
        end
        local range = ability:GetRange(token.properties)
        local afflicted = 0
        for _,ally in ipairs(dmhub.allTokens) do
            if LiveCreature(ally) and ally:IsFriend(token)
                and MonsterAI.TargetDistance(token, ally) <= range then
                for _,name in ipairs(endableConditions) do
                    local has = false
                    pcall(function()
                        has = ally.properties:HasNamedCondition(name)
                    end)
                    if has then
                        afflicted = afflicted + 1
                        break
                    end
                end
            end
        end
        return {score = math.min(1, 0.35 + afflicted*0.15), afflicted = afflicted}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

MonsterAI:RegisterVillainAction{
    id = "Time Raider Tyrannis: Armageddon",
    monsters = tyrannisMonsters,
    abilities = {"Armageddon"},
    description = "Mine the ground within 5 and drop a gravity well on the tyrannis when enemies are near.",
    score = function(self, ai, token, ability, context)
        local enemies = EnemyTokens(token)
        if #enemies == 0 then
            return nil, "no enemies"
        end
        local near = 0
        for _,enemy in ipairs(enemies) do
            if MonsterAI.TargetDistance(token, enemy) <= 7 then
                near = near + 1
            end
        end
        return {score = math.min(1, 0.45 + near*0.12)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--Armageddon's gravity well: a 5 cube within 2 that holds one of the tyrannis's
--squares, placed to catch the most enemies.
MonsterAI:RegisterPrompt{
    prompts = {"Time Raider Tyrannis:Armageddon Gravity Well"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not LiveCreature(casterToken) then
            return nil
        end
        local own = {}
        for _,loc in ipairs(casterToken:LocsOccupyingWhenAt(casterToken.loc) or {casterToken.loc}) do
            own[string.format("%d,%d", loc.x, loc.y)] = true
        end
        local radius = math.max(1, tonumber(abilityClone:GetRadius(casterToken.properties)) or 5)
        local range = abilityClone:GetRange(casterToken.properties)
        local best = nil
        for dx = -radius - 2, 2 do
            for dy = -radius - 2, 2 do
                local anchor = casterToken.loc:dir(dx, dy)
                if casterToken:Distance(anchor) <= range then
                    local area = BuildCubeArea(casterToken, abilityClone, anchor, radius)
                    local holdsCaster = false
                    for _,loc in ipairs(area.locations or {}) do
                        if own[string.format("%d,%d", loc.x, loc.y)] then
                            holdsCaster = true
                            break
                        end
                    end
                    if holdsCaster then
                        local enemies = 0
                        for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
                            if LiveCreature(target) and not target:IsFriend(casterToken) then
                                enemies = enemies + 1
                            end
                        end
                        if best == nil or enemies > best.enemies then
                            best = {enemies = enemies, area = area}
                        end
                    end
                end
            end
        end
        if best == nil then
            return nil
        end
        symbols.targetArea = best.area
        return {targets = TokensInArea(casterToken, abilityClone, best.area), targetArea = best.area}
    end,
}
