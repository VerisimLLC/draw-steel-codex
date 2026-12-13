-- Run from the codex root: ../dependencies/lua/bin/lua.exe tests/ai_griffons_test.lua
-- Griffon Wing Buffet spends its Malice only on a push expected to deal damage
-- (a collision, or a vertical push's fall for a low-Agility target), and
-- Crack the Earth is only planned while flying with a creature grabbed, with
-- its descent prompt declined only during that cast.
local f = assert(io.open("Monster AI/MonsterAIGriffons.lua"))
local source = f:read("*a"):gsub("\r\n", "\n")
f:close()
local function section(first, last)
    local start = assert(source:find(first, 1, true))
    if last == nil then
        return source:sub(start)
    end
    return source:sub(start, assert(source:find(last, start + #first, true)) - 1)
end

--Globals are set through stub() so LuaLS does not read the mocks as more
--definitions of the real MonsterAI.
local function stub(name, value) rawset(_G, name, value) end

local moves = {}
local prompts = {}
local collisionDamage = {}
stub("MonsterAI", {
    RegisterMove = function(_, entry) moves[entry.id] = entry end,
    RegisterPrompt = function(_, entry)
        for _,name in ipairs(entry.prompts) do prompts[name] = entry end
    end,
    TargetDistance = function(actor, target)
        return math.max(math.abs(actor.x - target.x), math.abs(actor.y - target.y))
    end,
    BestForcedMoveDamage = function(invoker, mover, movement, distance)
        assert(movement == "push")
        return (collisionDamage[mover.name] or 0)*distance
    end,
})

local enemies = {}
local stubs = [[
local abilityPause = 0
local LiveCreature, IsHostile, EnemiesOf = ...
]]
local function LiveCreature(t) return t ~= nil and t.valid and not t.dead end
local function IsHostile(_, other) return other.enemy == true end
local function EnemiesOf() return enemies end
assert(load(stubs .. section("local wingBuffetPushes", nil)))(LiveCreature, IsHostile, EnemiesOf)

local function creature(name, x, y, attrs, extra)
    local t = {name = name, charid = name, valid = true, x = x, y = y, altitude = 0}
    t.properties = {
        GetAttribute = function(_, id)
            return {Modifier = function() return (attrs or {})[id] or 0 end}
        end,
        Stability = function() return t.stability or 0 end,
        CalculateNamedCustomAttribute = function() return 0 end,
        ForcedMovementBonus = function() return 0 end,
        CannotBeForceMoved = function() return false end,
        PredictedFallDamage = function(_, distance)
            if distance < 2 then return 0 end
            return distance*2
        end,
        GetPierceWalls = function() return false end,
    }
    t.GetLineOfSight = function() return 1 end
    for k,v in pairs(extra or {}) do t[k] = v end
    return t
end

------------------------------------------------------------------- Wing Buffet
local griffon = creature("griffon", 0, 0, {mgt = 2, agl = 1})
local buffet = {
    targetType = "target",
    GetRange = function() return 4 end,
    TargetPassesFilter = function() return true end,
}
local move = assert(moves["Griffon: Wing Buffet"])
local ai = {}

--Nimble (Agility 3), out in the open: pushed horizontally into nothing.
local nimble = creature("nimble", 2, 0, {agl = 3}, {enemy = true})
enemies = {nimble}
local none, reason = move.score(move, ai, griffon, buffet)
assert(none == nil and reason:find("only"), "no Malice on a harmless push")

--Clumsy (Agility 0): tiers 2 and 3 throw it up 4 or 5 squares, then it falls.
local clumsy = creature("clumsy", 3, 0, {agl = 0}, {enemy = true})
enemies = {nimble, clumsy}
local plan = move.score(move, ai, griffon, buffet)
assert(plan ~= nil and plan.target == clumsy, "buffets the hero who will fall")
assert(plan.score < 1, "under the signature strike")

--Too far away to reach (range 4).
clumsy.x = 7
assert(move.score(move, ai, griffon, buffet) == nil, "only targets within range")
clumsy.x = 3

--A nimble hero beside a wall: each square of push left is damage.
collisionDamage.nimble = 2
plan = move.score(move, ai, griffon, buffet)
assert(plan ~= nil and plan.target == nimble, "prefers the bigger expected collision")
collisionDamage.nimble = nil

--Stability soaks the push: a vertical push of 1 or less falls too short to hurt.
clumsy.stability = 4
enemies = {clumsy}
assert(move.score(move, ai, griffon, buffet) == nil, "stability makes the push worthless")

-------------------------------------------------------------- Crack the Earth
local crack = assert(moves["Griffon: Crack the Earth"])
local flying = false
local crackAbility = {
    ModeAvailableForTarget = function() return flying end,
}
assert(crack.score(crack, ai, griffon, crackAbility) == nil, "needs to be flying with a creature grabbed")

local descent = assert(prompts["Griffon:Move"], "descent prompt registered")
assert(descent.handler(ai, griffon, griffon, {}, {}, {}) == nil, "other Move prompts fall through")

print("Griffon round 2 AI tests passed")
