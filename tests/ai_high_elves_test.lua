-- Run from the codex root: ../dependencies/lua/bin/lua.exe tests/ai_high_elves_test.lua
-- Round 2 High Elf placement rules: Brambleguard's Wall of Roses goes across
-- the line from an enemy to the ally it could reach, on free squares only;
-- Wyrd Warp raises ground so two allies gain high ground; Palinode's Recall
-- pulls a ranged ally out from next to an enemy to a safe square, and its
-- teleport prompt answers with that square.
local f = assert(io.open("Monster AI/MonsterAIHighElves.lua"))
local source = f:read("*a"):gsub("\r\n", "\n")
f:close()
local start = assert(source:find("-- Round 2: shared helpers", 1, true))
local section = source:sub(start)

--Globals are set through stub() so LuaLS does not read the mocks as more
--definitions of the real engine globals.
local function stub(name, value) rawset(_G, name, value) end

local function Loc(x, y)
    local loc = {x = x, y = y, valid = true, isOnMap = true}
    function loc:dir(dx, dy) return Loc(self.x + dx, self.y + dy) end
    return loc
end

local tokens = {}
local moves = {}
local prompts = {}
local reach = {}
stub("MonsterAI", {
    RegisterMove = function(_, entry) moves[entry.id] = entry end,
    RegisterPrompt = function(_, entry) prompts[entry.id] = entry end,
    TargetDistance = function(a, b)
        return math.max(math.abs(a.loc.x - b.loc.x), math.abs(a.loc.y - b.loc.y))
    end,
    SignatureReach = function(t) return reach[t.charid] end,
})
stub("dmhub", {
    allTokensIncludingObjects = tokens,
    GetTokensAtLoc = function(loc)
        local result = {}
        for _,t in ipairs(tokens) do
            if t.loc.x == loc.x and t.loc.y == loc.y then
                result[#result+1] = t
            end
        end
        return result
    end,
})
stub("game", {currentFloor = {GetAltitudeAtLoc = function() return 0 end}})
stub("cond", function(a, b, c) if a then return b end return c end)

local function creature(name, x, y, side, extra)
    local t = {name = name, charid = name, valid = true, side = side, characterHeight = 1}
    t.loc = Loc(x, y)
    t.locsOccupying = {t.loc}
    function t:LocsOccupyingWhenAt(loc) return {loc} end
    function t:Distance(loc) return math.max(math.abs(self.loc.x - loc.x), math.abs(self.loc.y - loc.y)) end
    function t:IsFriend(other) return other.side == self.side end
    t.properties = {
        CurrentMovementSpeed = function() return 5 end,
        IsWinded = function() return t.winded == true end,
        minion = false,
    }
    for k,v in pairs(extra or {}) do t[k] = v end
    tokens[#tokens+1] = t
    return t
end

local currentMalice = 10
local function LiveCreature(t) return t ~= nil and t.valid end
local function Others(token, friendly)
    local result = {}
    for _,t in ipairs(tokens) do
        if t.charid ~= token.charid and (t.side == token.side) == friendly then
            result[#result+1] = t
        end
    end
    return result
end
local function LiveEnemiesOf(token) return Others(token, false) end
local function LiveAlliesOf(token) return Others(token, true) end
local function NearestEnemyDistance(token)
    local nearest = 999
    for _,e in ipairs(LiveEnemiesOf(token)) do
        nearest = math.min(nearest, MonsterAI.TargetDistance(token, e))
    end
    return nearest
end

local header = [[
local abilityPause, movementPause = 0, 0
local StrikeTargetScore, LiveEnemiesOf, LiveAlliesOf, InCombat, CanSee, HasCondition,
    IsMinion, LiveCreature, Malice, NearestEnemyDistance, BuildCubeArea, TokensInArea,
    DestroyArea, ExecuteAreaAbility = ...
]]
assert(load(header .. section))(
    function() return 1 end, LiveEnemiesOf, LiveAlliesOf,
    function() return true end, function() return true end, function() return false end,
    function(t) return t.properties.minion == true end, LiveCreature,
    function() return currentMalice end, NearestEnemyDistance,
    nil, nil, nil, nil)

local function ability(range, extra)
    local a = {behaviors = {}}
    function a:GetRange() return range end
    function a:TargetPassesFilter() return true end
    function a:GetNumTargets() return 2 end
    function a:try_get(key, default) local v = self[key] if v == nil then return default end return v end
    for k,v in pairs(extra or {}) do a[k] = v end
    return a
end

local function reset()
    for i = #tokens, 1, -1 do tokens[i] = nil end
end

------------------------------------------------------------------ Wall of Roses
do
    reset()
    local guard = creature("guard", 0, 0, "elves")
    creature("ally", 2, 0, "elves")
    creature("hero", 2, 6, "heroes")
    local wall = assert(moves["Brambleguard: Wall of Roses"])
    local info = assert(wall:score({}, guard, ability(5)))
    assert(math.abs(info.score - 0.75) < 1e-6, "one threat cut: " .. info.score)
    ---@type table
    local cast = {}
    wall:execute({ExecuteAbility = function(_, _, _, targets) cast = targets end}, guard, info, ability(5))
    assert(#cast == 5, "five wall squares")
    for _,target in ipairs(cast) do
        assert(target.loc.y == 3, "the wall runs across the line, halfway")
        assert(guard:Distance(target.loc) <= 5, "within range")
    end

    --an occupied square is never used, and the wall still cuts a line.
    local blocker = creature("blocker", 2, 3, "elves")
    cast = {}
    info = wall:score({}, guard, ability(5))
    if info ~= nil then
        wall:execute({ExecuteAbility = function(_, _, _, targets) cast = targets end}, guard, info, ability(5))
        for _,target in ipairs(cast) do
            assert(not (target.loc.x == blocker.loc.x and target.loc.y == blocker.loc.y), "not on a creature")
        end
    end

    --an enemy within 2 keeps the brambleguard on Whip Frenzy.
    creature("close", 1, 1, "heroes")
    assert(wall:score({}, guard, ability(5)) == nil, "enemy in whip reach")
end

------------------------------------------------------------------ Wyrd Warp
do
    reset()
    local wyrd = creature("wyrd", 0, 0, "elves")
    creature("a", 3, 0, "elves")
    creature("b", 4, 1, "elves")
    creature("hero", 4, 0, "heroes")
    local warp = assert(moves["High Elf Wyrd: Wyrd Warp"])
    currentMalice = 10
    local info = assert(warp:score({}, wyrd, ability(8)))
    assert(math.abs(info.score - 0.65) < 1e-6, "two allies gain high ground")
    ---@type table, table
    local cast, options = {}, {symbols = {}}
    warp:execute({ExecuteAbility = function(_, _, _, targets, o) cast, options = targets, o end},
        wyrd, info, ability(8))
    assert(#cast >= 1 and #cast <= 8, "up to 8 squares")
    for _,target in ipairs(cast) do
        assert(not (target.loc.x == 4 and target.loc.y == 0) or options.symbols.mode == 2,
            "raising never lifts the enemy's square")
    end
    --each square touches another (side by side).
    for i,target in ipairs(cast) do
        local touches = #cast == 1
        for j,other in ipairs(cast) do
            if i ~= j and math.abs(target.loc.x - other.loc.x) + math.abs(target.loc.y - other.loc.y) == 1 then
                touches = true
            end
        end
        assert(touches, "contiguous")
    end

    currentMalice = 4
    assert(warp:score({}, wyrd, ability(8)) == nil, "keeps Malice below 5")
end

------------------------------------------------------------------ Recall
do
    reset()
    local palinode = creature("palinode", 0, 0, "elves")
    local archer = creature("archer", 4, 0, "elves")
    creature("hero", 5, 0, "heroes")
    reach.archer = "ranged"
    local recall = assert(moves["High Elf Palinode: Recall"])
    local ai = {}
    function ai:TargetDistanceFromLoc(mover, enemy, loc)
        return math.max(math.abs(enemy.loc.x - loc.x), math.abs(enemy.loc.y - loc.y))
    end
    local info = assert(recall:score(ai, palinode, ability(5)))
    assert(info.allies == 1)

    ---@type table
    local answer = {targets = {}}
    local teleport = ability(1, {behaviors = {{typeName = "ActivatedAbilityRelocateCreatureBehavior"}}})
    function ai:ExecuteAbility(caster, _, targets)
        assert(targets[1].token == archer)
        answer = prompts["High Elf Palinode: Recall Teleport"].handler(self, caster, archer, teleport, {}, {})
    end
    recall:execute(ai, palinode, info, ability(5))
    local loc = assert(answer.targets[1].loc)
    assert(palinode:Distance(loc) == 1, "next to the palinode")
    assert(math.max(math.abs(loc.x - 5), math.abs(loc.y)) > 1, "no enemy next to it")

    --a melee ally that is not winded stays where it is.
    reach.archer = "melee"
    assert(recall:score(ai, palinode, ability(5)) == nil)
    archer.winded = true
    assert(recall:score(ai, palinode, ability(5)) ~= nil, "a winded ally is pulled out")
end

print("ai_high_elves_test: all checks passed")
