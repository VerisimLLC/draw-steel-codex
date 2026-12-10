local mod = dmhub.GetModLoading()

--Monster AI for the Thorn Dragon (level 2 solo): its Malice features, its
--villain actions and Investiture of Verdure. Provoking Nettles, Prickly
--Situation and Thorny Scales cost no Malice in the data, so the generic monster
--trigger fallback takes them, and the Shift inside Provoking Nettles goes to
--the monster prompt fallback.

local dragonMonsters = {"Thorn Dragon"}
local dragonGroup = {"Thorn Dragon"}

local abilityPause = 1.0

--Map objects the dragon's abilities create.
local brambleObjectId = "4b7e2c91-8d3a-4f56-b0e7-1c9a5d2f8e34"
local domainObjectId = "f6b28afb-fcfd-43da-a5f6-5e8f14a6d57e"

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

local function HasCondition(token, conditionName)
    local result = false
    if LiveCreature(token) then
        pcall(function()
            result = token.properties:HasNamedCondition(conditionName)
        end)
    end
    return result
end

local function EnemiesWithin(token, range)
    local result = {}
    for _,enemy in ipairs(EnemyTokens(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= range then
            result[#result+1] = enemy
        end
    end
    return result
end

--Number of map objects on the current floor made from this asset.
local function CountObjects(assetid)
    local floor = game.currentFloor
    if floor == nil then
        return 0
    end
    local count = 0
    for _,obj in pairs(floor.objects) do
        local ok, id = pcall(function() return obj.assetid end)
        if ok and id == assetid then
            count = count + 1
        end
    end
    return count
end

local function DomainInEffect()
    return CountObjects(domainObjectId) > 0
end

--Enemies carrying the dragonsealed mark, as the ability's own filter reads it.
local function DragonsealedEnemies(token, ability, range)
    local result = {}
    for _,enemy in ipairs(EnemyTokens(token)) do
        if (range == nil or MonsterAI.TargetDistance(token, enemy) <= range)
            and ability:TargetPassesFilter(token, enemy, {}) then
            result[#result+1] = enemy
        end
    end
    return result
end

--The ability's map area with the creatures in it that pass its filter and keep().
local function MapTargets(token, ability, keep)
    local area = dmhub.CalculateShape{shape = "map", token = token}
    local targets = {}
    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
        if LiveCreature(target) and ability:TargetPassesFilter(token, target, {targetArea = area})
            and (keep == nil or keep(target)) then
            targets[#targets+1] = {token = target}
        end
    end
    return area, targets
end

--------------------------------------------------------------------------------
-- Bramble Barricade: a 10-square briar wall at the enemies' backs.
--------------------------------------------------------------------------------

local function SquareKey(x, y)
    return string.format("%d,%d", x, y)
end

--Squares occupied by any creature or object.
local function OccupiedSquares()
    local occupied = {}
    for _,tok in ipairs(dmhub.allTokensIncludingObjects) do
        if tok.valid then
            for _,l in ipairs(tok:LocsOccupyingWhenAt(tok.loc) or {}) do
                occupied[SquareKey(l.x, l.y)] = true
            end
        end
    end
    return occupied
end

--Squares a wall planned this cast already uses (Malign Thicket places two),
--caster charid -> set of "x,y".
local g_wallSquaresUsed = {}

--Up to 10 empty squares in a line just beyond the enemies (as the dragon sees
--them), at right angles to the dragon's line to them: the dragon's pushes and
--pulls then drag heroes through the briars, and the wall blocks their line of
--effect but not the dragon's. Tries a few distances behind the enemies so a
--second wall finds room next to the first. Returns a target list of {loc}.
local function PlanWall(token, range, exclude)
    exclude = exclude or {}
    local enemies = {}
    for _,enemy in ipairs(EnemyTokens(token)) do
        if token:Distance(enemy) <= range then
            enemies[#enemies+1] = enemy
        end
    end
    if #enemies == 0 then
        return nil
    end
    local cx, cy = 0, 0
    for _,enemy in ipairs(enemies) do
        cx = cx + enemy.loc.x
        cy = cy + enemy.loc.y
    end
    cx, cy = cx/#enemies, cy/#enemies
    local ux, uy = cx - token.loc.x, cy - token.loc.y
    local len = math.sqrt(ux*ux + uy*uy)
    if len < 0.5 then
        ux, uy, len = 1, 0, 1
    end
    ux, uy = ux/len, uy/len
    local px, py = -uy, ux
    local occupied = OccupiedSquares()

    for _,beyond in ipairs({2, 3, 4, 1}) do
        local mx, my = cx + ux*beyond, cy + uy*beyond
        local squares = {}
        local seen = {}
        for k = -5, 5 do
            local loc = token.loc:dir(math.floor(mx + px*k + 0.5) - token.loc.x, math.floor(my + py*k + 0.5) - token.loc.y)
            local key = SquareKey(loc.x, loc.y)
            if not seen[key] then
                seen[key] = true
                if occupied[key] or exclude[key] or token:Distance(loc) > range then
                    --keep the wall contiguous: stop at the first gap once it has started.
                    if #squares > 0 then
                        break
                    end
                else
                    squares[#squares+1] = {loc = loc}
                    if #squares >= 10 then
                        break
                    end
                end
            end
        end
        if #squares >= 3 then
            return squares
        end
    end
    return nil
end

local function MarkWallUsed(casterid, squares)
    local used = g_wallSquaresUsed[casterid] or {}
    for _,square in ipairs(squares) do
        used[SquareKey(square.loc.x, square.loc.y)] = true
    end
    g_wallSquaresUsed[casterid] = used
end

--------------------------------------------------------------------------------
-- Malice.
--------------------------------------------------------------------------------

MonsterAI:RegisterMaliceAbility{
    id = "Thorn Dragon Malice: Cage of Thorns",
    monsterGroups = dragonGroup,
    abilities = {"Cage of Thorns"},
    description = "Spend 3 Malice to restrain a dragonsealed enemy who is not already restrained, one near the dragon first.",
    score = function(self, ai, token, ability, context)
        local best = nil
        for _,enemy in ipairs(DragonsealedEnemies(token, ability, ability:GetRange(token.properties))) do
            if not HasCondition(enemy, "Restrained") then
                local distance = MonsterAI.TargetDistance(token, enemy)
                local value = -distance*0.01 + cond(distance <= 3, 1, 0)
                if best == nil or value > best.value then
                    best = {value = value, target = enemy, near = distance <= 3}
                end
            end
        end
        if best == nil then
            return nil, "no dragonsealed enemy left to restrain"
        end
        return {score = cond(best.near, 0.73, 0.68), target = best.target}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        if LiveCreature(scoringInfo.target) then
            ai:ExecuteAbility(token, ability, {{token = scoringInfo.target}}, {sleep = abilityPause})
        end
    end,
}

MonsterAI:RegisterMaliceAbility{
    id = "Thorn Dragon Malice: Bramble Barricade",
    monsterGroups = dragonGroup,
    abilities = {"Bramble Barricade"},
    description = "Spend 5 Malice to grow a briar wall behind the enemies while none stands, more readily against a crowd.",
    score = function(self, ai, token, ability, context)
        if CountObjects(brambleObjectId) > 0 then
            return nil, "a bramble barricade already stands"
        end
        local squares = PlanWall(token, ability:GetRange(token.properties))
        if squares == nil then
            return nil, "no room for a wall behind the enemies"
        end
        local enemies = #EnemiesWithin(token, 10)
        if enemies == 0 then
            return nil, "no enemy within 10"
        end
        return {score = math.min(0.84, 0.72 + enemies*0.03), squares = squares}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local squares = PlanWall(token, ability:GetRange(token.properties)) or scoringInfo.squares
        ai:ExecuteAbility(token, ability, squares, {sleep = abilityPause})
    end,
}

MonsterAI:RegisterMaliceAbility{
    id = "Thorn Dragon Malice: Afflictive Overgrowth",
    monsterGroups = dragonGroup,
    abilities = {"Afflictive Overgrowth"},
    description = "Spend 7 Malice to make every enemy on the map test against biting thorns when two or more are left.",
    score = function(self, ai, token, ability, context)
        local _, targets = MapTargets(token, ability, function(target) return not target:IsFriend(token) end)
        if #targets < 2 then
            return nil, "fewer than two enemies"
        end
        return {score = math.min(0.95, 0.66 + #targets*0.07)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local area, targets = MapTargets(token, ability, function(target) return not target:IsFriend(token) end)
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

--Solo Action keeps the generic registration (MonsterAIMonsters.lua).

--The briar walls Malign Thicket invokes, and a Bramble Barricade the Director
--casts while the AI runs.
MonsterAI:RegisterPrompt{
    prompts = {"Thorn Dragon:Bramble Barricade"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local squares = PlanWall(casterToken, abilityClone:GetRange(casterToken.properties),
            g_wallSquaresUsed[casterToken.charid])
        if squares == nil then
            return nil
        end
        MarkWallUsed(casterToken.charid, squares)
        return {targets = squares}
    end,
}

--------------------------------------------------------------------------------
-- Investiture of Verdure: pull the dragonsealed in and gain temporary Stamina.
--------------------------------------------------------------------------------

MonsterAI:RegisterMove{
    id = "Thorn Dragon: Investiture of Verdure",
    category = "Maneuvers",
    monsters = dragonMonsters,
    abilities = {"Investiture of Verdure"},
    description = "Spend 5 Malice to pull two or more dragonsealed enemies within 10 to the dragon before it strikes.",
    score = function(self, ai, token, ability)
        local targets = DragonsealedEnemies(token, ability, ability:GetRange(token.properties))
        local far = 0
        for _,enemy in ipairs(targets) do
            if MonsterAI.TargetDistance(token, enemy) > 1 then
                far = far + 1
            end
        end
        if #targets < 2 or far == 0 then
            return nil, "fewer than two dragonsealed enemies to pull"
        end
        return {score = 1.1 + far*0.05}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Villain actions.
--------------------------------------------------------------------------------

MonsterAI:RegisterVillainAction{
    id = "Thorn Dragon: Briar Bindings",
    monsters = dragonMonsters,
    abilities = {"Briar Bindings"},
    description = "Bind enemies within 4 in briars, more urgently the more it catches.",
    score = function(self, ai, token, ability, context)
        local enemies = #EnemiesWithin(token, ability:GetRange(token.properties))
        if enemies == 0 then
            return nil, "no enemy within range"
        end
        return {score = math.min(1, 0.45 + enemies*0.13), enemies = enemies}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--The shift inside it (Provoking Nettles) is answered by the monster prompt fallback.
MonsterAI:RegisterVillainAction{
    id = "Thorn Dragon: Thorned Armor",
    monsters = dragonMonsters,
    abilities = {"Thorned Armor "},
    description = "Grow thorned armor and shift through the enemies, sooner when they crowd the dragon in melee.",
    score = function(self, ai, token, ability, context)
        if #EnemyTokens(token) == 0 then
            return nil, "no enemies"
        end
        local adjacent = #EnemiesWithin(token, 1)
        return {score = math.min(1, 0.5 + adjacent*0.12)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--The domain mode when the Dragon's Domain object is on the map. The two walls
--come through the Bramble Barricade prompt above. Only enemies get the
--thicket's effects: the dragon is not hurt by its own domain.
MonsterAI:RegisterVillainAction{
    id = "Thorn Dragon: Malign Thicket",
    monsters = dragonMonsters,
    abilities = {"Malign Thicket"},
    description = "Cover the map in poisonous overgrowth and raise two briar walls, in the domain mode when the domain is in effect.",
    score = function(self, ai, token, ability, context)
        local enemies = #EnemyTokens(token)
        if enemies == 0 then
            return nil, "no enemies"
        end
        return {score = math.min(1, 0.65 + enemies*0.05)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        g_wallSquaresUsed[token.charid] = {}
        local mode = cond(DomainInEffect(), 2, 1)
        local cast = ability:SwitchModes(mode)
        local area, targets = MapTargets(token, cast, function(target) return not target:IsFriend(token) end)
        local ok, err = pcall(function()
            ai:ExecuteAbility(token, cast, targets, {
                sleep = abilityPause,
                symbols = {mode = mode, targetArea = area},
                targetArea = area,
            })
        end)
        g_wallSquaresUsed[token.charid] = nil
        if not ok then
            error(err)
        end
    end,
}
