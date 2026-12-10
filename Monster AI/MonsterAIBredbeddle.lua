local mod = dmhub.GetModLoading()

--------------------------------------------------------------------------------
-- Bredbeddle (level 3 solo): its Malice features, villain actions, the
-- Envious Imitation trigger and Attach Head. Executioner's Swing, Lop and the
-- shared Solo Action are left to the generic AI.
--------------------------------------------------------------------------------

local bredbeddleMonster = {"Bredbeddle"}
local bredbeddleGroup = {"Bredbeddle"}

local movementPause = 0.6
local abilityPause = 1.0

local greenEffectId = "b4151d23-a1c3-4365-87a1-eb89872d624d"
local greenPhantomEffectId = "c651c22d-4974-4882-8d96-a1f5c3c9b309"
local headlessEffectId = "f0bd7de4-7581-4853-88d9-a6f8046af3ea"
local beheadedEffectId = "b8d9c0a8-1691-42d9-ba74-533c9e045d00"

local swingName = "Executioner's Swing"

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
--scored outside the bredbeddle's own turn, so this reads the map, not ai.enemyTokens.
local function EnemiesOf(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and IsHostile(token, other) and InCombat(other) then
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

--The phantom from Green Phantom is a copy of the bredbeddle with this effect.
local function IsPhantom(token)
    return HasOngoingEffect(token, greenPhantomEffectId)
end

local function FindAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == name then
            return ability
        end
    end
end

local function CanSee(token, other)
    return token:GetLineOfSight(other, token.properties:GetPierceWalls()) > 0
end

local function DefaultTargetScore(target, edges)
    if target.isObject then
        return 0.1
    end
    return 1 + (edges or 0)*0.1 + MonsterAI.TargetStaminaBias(target)
end

--pcall: a characteristic read can raise on an unusual creature.
local function Characteristic(token, attrid)
    local value = 0
    pcall(function() value = token.properties:AttributeMod(attrid) or 0 end)
    return value
end

local function CurrentMalice()
    return CharacterResource.GetMalice() or 0
end

local function MoveCinematically(ai, token, loc)
    if loc ~= nil and not ai:MovementTokenIsAtLoc(token, loc) then
        ai:MoveToken(token, loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(movementPause)
    end
end

local function LocKey(loc)
    return loc.xyfloorOnly.str
end

--A size 1 square no creature stands on.
local function SquareIsFree(loc)
    if loc == nil or not loc.valid or not loc.isOnMap then
        return false
    end
    for _,other in ipairs(dmhub.GetTokensAtLoc(loc) or {}) do
        if other.valid and not other.isObject then
            return false
        end
    end
    return true
end

--True when every square token would cover standing on loc is free of creatures.
local function FootprintIsFree(token, loc)
    local squares = token:LocsOccupyingWhenAt(loc)
    if squares == nil or #squares == 0 then
        return false
    end
    for _,square in ipairs(squares) do
        if not SquareIsFree(square) then
            return false
        end
    end
    return true
end

--------------------------------------------------------------------------------
-- Start-of-turn Malice.
--------------------------------------------------------------------------------

--How many enemies a burst of the given size catches from the best square the
--bredbeddle can reach this turn.
local function BestBurstCount(ai, token, paths, enemies, size)
    local best = 0
    for _,info in pairs(paths) do
        local count = 0
        for _,enemy in ipairs(enemies) do
            local distance = ai:TargetDistanceFromLoc(token, enemy, info.loc)
            if distance ~= nil and distance <= size then
                count = count + 1
            end
        end
        if count > best then
            best = count
        end
    end
    return best
end

--Engreen's +1 burst size only matters when the bigger Executioner's Swing
--catches more enemies than the normal one. Ranked below Solo Action (0.78)
--unless it adds two or more enemies: a second whole main action is worth more
--than one extra enemy in one swing.
MonsterAI:RegisterMaliceAbility{
    id = "Bredbeddle Malice: Engreen",
    monsterGroups = bredbeddleGroup,
    abilities = {"Engreen"},
    description = "Spend 3 Malice when the +1 burst size lets Executioner's Swing catch more enemies this turn.",
    score = function(self, ai, token, ability, context)
        local swing = FindAbility(token, swingName)
        if swing == nil then
            return nil, "no Executioner's Swing"
        end
        local enemies = {}
        for _,enemy in ipairs(context.enemyTokens or {}) do
            if LiveCreature(enemy) then
                enemies[#enemies+1] = enemy
            end
        end
        if #enemies < 2 then
            return nil, "fewer than two enemies"
        end
        local speed = token.properties:CurrentMovementSpeed() or 0
        local paths = ai:CalculateMovementPaths(token, speed*10)
        local size = swing:GetRange(token.properties)
        local normal = BestBurstCount(ai, token, paths, enemies, size)
        local bigger = BestBurstCount(ai, token, paths, enemies, size + 1)
        local gain = bigger - normal
        if gain < 1 or bigger < 2 then
            return nil, string.format("the bigger burst catches %d (normal %d)", bigger, normal)
        end
        return {score = math.min(0.86, 0.68 + (gain - 1)*0.1 + (bigger - 2)*0.02), caught = bigger, gain = gain}
    end,
}

--Squares already holding a stockade. A placed stockade is kept in its
--caster's auras list with the square it covers.
local function StockadeSquares()
    local result = {}
    local count = 0
    for _,other in ipairs(dmhub.allTokens) do
        if other.valid and other.properties ~= nil then
            for _,aura in ipairs(other.properties:try_get("auras", {})) do
                if aura:try_get("name") == "Shadow Stockade" then
                    local area = aura:GetArea()
                    for _,loc in ipairs(area ~= nil and area.locations or {}) do
                        result[LocKey(loc)] = true
                        count = count + 1
                    end
                end
            end
        end
    end
    return result, count
end

--The stockade square: next to an enemy small enough to be caught, on the side
--that faces the bredbeddle, so the enemy steps in on its way to it.
local function FindStockadeSquare(token, ability, enemies)
    local range = ability:GetRange(token.properties)
    local taken = StockadeSquares()
    local best = nil
    for _,enemy in ipairs(enemies) do
        --size 1L or smaller (tileSize 1).
        if LiveCreature(enemy) and (enemy.tileSize or 1) <= 1 then
            local enemyDistance = MonsterAI.TargetDistance(token, enemy)
            for _,loc in ipairs(enemy.loc:LocsInRadius(1) or {}) do
                if SquareIsFree(loc) and not taken[LocKey(loc)]
                    and token:Distance(loc) <= range and token:Distance(loc) < enemyDistance
                    and token:GetLineOfSight(loc, token.properties:GetPierceWalls()) > 0 then
                    local utility = DefaultTargetScore(enemy, 0) - token:Distance(loc)*0.01
                    if best == nil or utility > best.utility then
                        best = {loc = loc, utility = utility}
                    end
                end
            end
        end
    end
    return best
end

--Ranked under Solo Action (same 5 Malice), so it is used when Solo Action's
--repeat penalty drops it below, giving the two turns about in turn.
MonsterAI:RegisterMaliceAbility{
    id = "Bredbeddle Malice: Shadow Stockade",
    monsterGroups = bredbeddleGroup,
    abilities = {"Shadow Stockade"},
    description = "Spend 5 Malice to put a stockade next to an enemy, between it and the bredbeddle, when no stockade is out.",
    score = function(self, ai, token, ability, context)
        local _, active = StockadeSquares()
        if active > 0 then
            return nil, "a stockade is already out"
        end
        local square = FindStockadeSquare(token, ability, context.enemyTokens or {})
        if square == nil then
            return nil, "no free square beside an enemy in range"
        end
        return {score = 0.68, loc = square.loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local square = FindStockadeSquare(token, ability, EnemiesOf(token))
        if square == nil then
            return
        end
        ai:ExecuteAbility(token, ability, {{loc = square.loc}}, {sleep = abilityPause})
    end,
}

local function PhantomActive()
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and IsPhantom(other) then
            return true
        end
    end
    return false
end

--Where the phantom appears: a free spot (for the bredbeddle's size) in sight
--whose 2 burst catches the most enemies.
local function FindPhantomSquare(ai, token, enemies)
    local pierceWalls = token.properties:GetPierceWalls()
    local checked = {}
    local best = nil
    for _,enemy in ipairs(enemies) do
        if LiveCreature(enemy) then
            for _,loc in ipairs(enemy.loc:LocsInRadius(2) or {}) do
                local key = LocKey(loc)
                if not checked[key] then
                    checked[key] = true
                    if loc.isOnMap and FootprintIsFree(token, loc)
                        and token:GetLineOfSight(loc, pierceWalls) > 0 then
                        local caught = 0
                        for _,other in ipairs(enemies) do
                            local distance = ai:TargetDistanceFromLoc(token, other, loc)
                            if distance ~= nil and distance <= 2 then
                                caught = caught + 1
                            end
                        end
                        if best == nil or caught > best.caught then
                            best = {loc = loc, caught = caught}
                        end
                    end
                end
            end
        end
    end
    return best
end

--A phantom is a second bredbeddle turn this round (move, maneuver and main
--action, with flight), so it outranks Solo Action. The phantom itself never
--calls another, and only one may be out at a time.
MonsterAI:RegisterMaliceAbility{
    id = "Bredbeddle Malice: Green Phantom",
    monsterGroups = bredbeddleGroup,
    abilities = {"Green Phantom"},
    description = "Spend 7 Malice for a phantom bredbeddle next to the enemies when none is out.",
    score = function(self, ai, token, ability, context)
        if IsPhantom(token) then
            return nil, "the phantom cannot call another"
        end
        if PhantomActive() then
            return nil, "a phantom is already out"
        end
        local square = FindPhantomSquare(ai, token, context.enemyTokens or {})
        if square == nil or square.caught == 0 then
            return nil, "no free square near an enemy"
        end
        return {score = 0.8, loc = square.loc, caught = square.caught}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local square = FindPhantomSquare(ai, token, EnemiesOf(token))
        if square == nil then
            return
        end
        ai:ExecuteAbility(token, ability, {{loc = square.loc}}, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Villain actions. The phantom cannot use them.
--------------------------------------------------------------------------------

MonsterAI:RegisterVillainAction{
    id = "Bredbeddle: Turn Green",
    monsters = bredbeddleMonster,
    abilities = {"Turn Green"},
    description = "Turn the enemies in the 3 burst green; better the more it catches that are not green yet.",
    score = function(self, ai, token, ability, context)
        if IsPhantom(token) then
            return nil, "the phantom cannot use villain actions"
        end
        local range = ability:GetRange(token.properties)
        local fresh = 0
        local caught = 0
        for _,enemy in ipairs(EnemiesOf(token)) do
            if MonsterAI.TargetDistance(token, enemy) <= range and ability:TargetPassesFilter(token, enemy, {}) then
                caught = caught + 1
                if not HasOngoingEffect(enemy, greenEffectId) then
                    fresh = fresh + 1
                end
            end
        end
        if fresh == 0 then
            return nil, "no enemy in the burst that is not green already"
        end
        return {score = math.min(0.95, 0.35 + fresh*0.15 + (caught - fresh)*0.03), enemies = caught}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--Who Challenge points at: an enemy in range and sight, not green yet (refusing
--turns them green), with the lowest Might (accepting risks being beheaded).
local function ChooseChallengeTarget(token, ability)
    local range = ability:GetRange(token.properties)
    local best = nil
    for _,enemy in ipairs(EnemiesOf(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= range and CanSee(token, enemy)
            and ability:TargetPassesFilter(token, enemy, {}) then
            local value = DefaultTargetScore(enemy, 0) - Characteristic(enemy, "mgt")*0.3
                - (HasOngoingEffect(enemy, greenEffectId) and 1 or 0)
            if best == nil or value > best.value then
                best = {token = enemy, value = value}
            end
        end
    end
    return best
end

--The challenged creature by bredbeddle charid, held while Challenge runs so
--its shift prompt can end next to that creature.
local g_challengeTargets = {}

MonsterAI:RegisterVillainAction{
    id = "Bredbeddle: Challenge",
    monsters = bredbeddleMonster,
    abilities = {"Challenge"},
    description = "Challenge the enemy in range with the lowest Might that is not green yet.",
    score = function(self, ai, token, ability, context)
        if IsPhantom(token) then
            return nil, "the phantom cannot use villain actions"
        end
        local pick = ChooseChallengeTarget(token, ability)
        if pick == nil then
            return nil, "no enemy within range and sight"
        end
        return {score = 0.7, target = pick.token}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local pick = ChooseChallengeTarget(token, ability)
        if pick == nil then
            return
        end
        g_challengeTargets[token.charid] = pick.token.charid
        local ok, err = ai:RunYieldingFunction(function()
            ai:ExecuteAbility(token, ability, {{token = pick.token}}, {sleep = abilityPause})
        end)
        g_challengeTargets[token.charid] = nil
        if not ok then
            error(err, 0)
        end
    end,
}

--Challenge accepted: the bredbeddle shifts to the nearest square next to the
--challenged creature. With no plan (a Director cast it) the monster fallback answers.
MonsterAI:RegisterPrompt{
    id = "Bredbeddle: Challenge Shift",
    prompts = {"Bredbeddle:Challenge Shift"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local targetid = g_challengeTargets[invokerToken.charid]
        local target = targetid ~= nil and dmhub.GetTokenById(targetid) or nil
        if target == nil or not LiveCreature(target) then
            return nil
        end
        if MonsterAI.TargetDistance(casterToken, target) <= 1 then
            return {decline = true, reason = "already next to the challenged creature"}
        end
        local range = abilityClone:GetRange(casterToken.properties, symbols)
        local best = nil
        for _,info in pairs(casterToken:CalculatePathfindingArea(range*10, {"shift"}) or {}) do
            local distance = ai:TargetDistanceFromLoc(casterToken, target, info.loc)
            if distance ~= nil and distance <= 1 and (best == nil or (info.cost or 0) < best.cost) then
                best = {loc = info.loc, cost = info.cost or 0}
            end
        end
        if best == nil then
            return {decline = true, reason = "no square next to the challenged creature in reach"}
        end
        casterToken:MarkMovementArrow(best.loc, {straightline = false, ignorecreatures = false})
        MonsterAI.Sleep(movementPause)
        casterToken:ClearMovementArrow()
        return {targets = {{loc = best.loc}}}
    end,
}

--Headlam Rampage's four targets: enemies in reach, the most worn down and
--lowest Agility (A<1/2/3 are beheaded) first.
local function RampageTargets(token, ability)
    local range = ability:GetRange(token.properties)
    local picks = {}
    for _,enemy in ipairs(EnemiesOf(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= range and CanSee(token, enemy)
            and ability:TargetPassesFilter(token, enemy, {})
            and not HasOngoingEffect(enemy, beheadedEffectId) then
            picks[#picks+1] = {token = enemy, value = DefaultTargetScore(enemy, 0) - Characteristic(enemy, "agl")*0.1}
        end
    end
    table.sort(picks, function(a, b) return a.value > b.value end)
    local targets = {}
    for i=1,math.min(#picks, ability:GetNumTargets(token)) do
        targets[#targets+1] = {token = picks[i].token}
    end
    return targets
end

MonsterAI:RegisterVillainAction{
    id = "Bredbeddle: Headlam Rampage",
    monsters = bredbeddleMonster,
    abilities = {"Headlam Rampage"},
    description = "Strike up to four enemies within reach; better the more it reaches.",
    score = function(self, ai, token, ability, context)
        if IsPhantom(token) then
            return nil, "the phantom cannot use villain actions"
        end
        local targets = RampageTargets(token, ability)
        if #targets == 0 then
            return nil, "no enemy within reach"
        end
        return {score = math.min(0.95, 0.3 + #targets*0.17), enemies = #targets}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local targets = RampageTargets(token, ability)
        if #targets == 0 then
            return
        end
        ai:ExecuteAbility(token, ability, targets, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Triggered actions.
--------------------------------------------------------------------------------

local enviousImitationCost = 2

--Envious Imitation turns a hero's own ranged strike back on them for 2 Malice:
--a heroic-grade strike for the price of a triggered action, so always pay.
MonsterAI:RegisterTrigger{
    id = "Bredbeddle: Envious Imitation",
    monsters = bredbeddleMonster,
    abilities = {"Envious Imitation"},
    description = "Copy a ranged strike back at its striker whenever 2 Malice is available.",
    handler = function(ai, token, triggerInfo)
        if not LiveCreature(token) or CurrentMalice() < enviousImitationCost then
            return {dismiss = true}
        end
        return {activate = true}
    end,
}

--------------------------------------------------------------------------------
-- Attach Head: while headless, step onto a severed head and put it on. Taking
-- an enemy's head keeps that enemy beheaded (they must rip it off with a hard
-- Might test); taking its own head back only lets it throw it again (Headway).
--------------------------------------------------------------------------------

--A borrowed head the bredbeddle can take: worth more than a swing, though the
--bredbeddle takes on the owner's size (a 1L or smaller head shrinks its reach).
local attachEnemyHeadScore = 0.95
--Its own head: only when there is nothing better to do with the main action.
local attachOwnHeadScore = 0.3

--Severed heads on the map: {owner, x, y}. A head is a skull object found
--through its owner's severedHead record.
local function SeveredHeads()
    local result = {}
    for _,owner in ipairs(dmhub.allTokens) do
        local record = owner.properties ~= nil and owner.properties:try_get("severedHead") or nil
        if type(record) == "table" and record.floorid ~= nil and record.objid ~= nil then
            local obj = nil
            pcall(function()
                local floor = game.GetFloor(record.floorid)
                if floor ~= nil then
                    obj = floor.objects[record.objid]
                end
            end)
            if obj ~= nil then
                result[#result+1] = {owner = owner, x = math.floor(obj.x), y = math.floor(obj.y)}
            end
        end
    end
    return result
end

local function FootprintCovers(token, loc, head)
    for _,square in ipairs(token:LocsOccupyingWhenAt(loc) or {}) do
        if math.floor(square.x) == head.x and math.floor(square.y) == head.y then
            return true
        end
    end
    return false
end

--The reachable square whose footprint covers the best head to wear.
local function PlanAttachHead(ai, token)
    if not HasOngoingEffect(token, headlessEffectId) then
        return nil
    end
    local heads = SeveredHeads()
    if #heads == 0 then
        return nil
    end
    local best = nil
    for _,head in ipairs(heads) do
        local own = head.owner.charid == token.charid
        local value = nil
        if own then
            value = attachOwnHeadScore
        elseif LiveCreature(head.owner) and IsHostile(token, head.owner) then
            value = attachEnemyHeadScore
        end
        if value ~= nil then
            for _,info in pairs(ai.paths or {}) do
                if FootprintCovers(token, info.loc, head) then
                    local rank = value - (info.cost or 0)*0.0001
                    if best == nil or rank > best.rank then
                        best = {loc = info.loc, score = value, rank = rank, own = own}
                    end
                end
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Bredbeddle: Attach Head",
    category = "Main Actions",
    monsters = bredbeddleMonster,
    abilities = {"Attach Head"},
    description = "While headless, step onto an enemy's severed head and wear it so they cannot put it back on; its own head only when nothing else is worth doing.",
    score = function(self, ai, token, ability)
        local plan = PlanAttachHead(ai, token)
        if plan == nil then
            return nil, "no severed head worth wearing within reach"
        end
        return {score = plan.score, loc = plan.loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        MoveCinematically(ai, token, scoringInfo.loc)
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}
