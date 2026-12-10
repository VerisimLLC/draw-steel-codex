--Run from the codex root: ../dependencies/lua/bin/lua.exe tests/turn_claim_test.lua
--creature:RecordTurnClaim / TurnClaimedBy (playtest 2026-12-07 N2): a turn that
--Hesitation Is Weakness started is remembered for that round of that combat, so
--a second Shadow can't claim the turn after it.
local function section(path, first, last)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a")
    file:close()
    local start = assert(source:find(first, 1, true), first)
    local finish = assert(source:find(last, start + #first, true), last)
    return source:sub(start, finish - 1)
end
local checks = 0
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end
local function try_get(self, key, default)
    local v = rawget(self, key)
    if v == nil then return default end
    return v
end

--Globals the code under test reads, set through rawset so LuaLS does not take
--these stubs for more definitions of the real globals.
local function stub(name, value) rawset(_G, name, value) end
local queue = {guid = "combat-1", hidden = false, round = 1, try_get = try_get}
stub("dmhub", {initiativeQueue = queue})
local creatureType = {}
stub("creature", creatureType)

local code = section("DMHub Game Rules/Creature.lua", "creature.turnClaim = false", "--How long a trigger prompt stays available")
assert(load(code, "Creature.lua turn claim"))()

local function Creature()
    return setmetatable({}, {__index = creatureType})
end

local shadow = Creature()
check(shadow:TurnClaimedBy() == nil, "no claim recorded")

shadow:RecordTurnClaim("Hesitation is Weakness")
check(shadow:TurnClaimedBy() == "hesitation is weakness", "claim recorded, lower-cased")

queue.round = 2
check(shadow:TurnClaimedBy() == nil, "a claim lapses with the round")

shadow:RecordTurnClaim("Hesitation Is Weakness")
queue.guid = "combat-2"
check(shadow:TurnClaimedBy() == nil, "a claim from another combat does not count")

queue.guid = "combat-1"
check(shadow:TurnClaimedBy() == "hesitation is weakness", "same combat, same round")
queue.hidden = true
check(shadow:TurnClaimedBy() == nil, "no combat, no claim")
local other = Creature()
other:RecordTurnClaim("Hesitation is Weakness")
check(other.turnClaim == false, "nothing recorded outside combat")
queue.hidden = false

--The trigger gate compares against the trigger's own name, lower-cased.
local gate = section("DMHub Game Rules/TriggeredAbility.lua", "if self:ClaimsTurnAtTurnEnd() and subjectToken.properties:TurnClaimedBy()", "\n")
check(gate:find("string.lower(self.name)", 1, true) ~= nil, "gate matches on the trigger's name")

print(string.format("turn_claim_test: %d checks passed", checks))
