--Run from the codex root: lua tests/cannot_shift_check_test.lua
--The shared "cannot shift" rule behind the token's red boot, the trigger prompt
--warning and the strict-mode shift reminder, plus the strict:movement gate the
--reminder uses.

local function extract(path, first, last)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a"):gsub("\r\n", "\n")
    file:close()
    local start = assert(source:find(first, 1, true), "start marker missing in " .. path)
    local finish = assert(source:find(last, start, true), "end marker missing in " .. path)
    return source:sub(start, finish - 1)
end

local checks = 0
local function check(value, message) assert(value, message); checks = checks + 1 end

--Engine stubs.
local settings = {}
local terrainLocs = {}
dmhub = {
    isDM = false,
    tokenVision = nil,
    tokensLoggedInAs = nil,
    GetSettingValue = function(id) return settings[id] end,
    LookupToken = function(c) return c._token end,
    IsLocDifficultTerrain = function(loc) return terrainLocs[loc] == true end,
}
creature = {}

assert(load(extract("DMHub Utils/Utils.lua", "--- True when \"Strictly Enforce Ability Movement Rules\"", "--- True when the \"Automatic Rule Adjudication\"")))()
assert(load(extract("Draw Steel Core Rules/MCDMCreature.lua", "--Cannot shift: shared by", "--End cannot shift.")))()

--Strict movement gate.
settings["strict:movement"] = false
check(not StrictMovementEnforced(), "setting off: not enforced")
settings["strict:movement"] = true
check(StrictMovementEnforced(), "setting on, player: enforced")
dmhub.isDM = true
check(not StrictMovementEnforced(), "plain Director view is exempt")
dmhub.tokenVision = {}
check(StrictMovementEnforced(), "Director viewing with token vision is bound")
dmhub.tokenVision = nil
dmhub.tokensLoggedInAs = {}
check(StrictMovementEnforced(), "Director logged in as a token is bound")
dmhub.tokensLoggedInAs = nil
dmhub.isDM = false

--A fake creature standing on one tile.
local function makeCreature(fields)
    local c = {
        moveType = fields.moveType or "walk",
        ignoresTerrain = fields.ignoresTerrain or false,
        attrs = fields.attrs or {},
        _token = {valid = true, locsOccupying = {fields.loc or "A"}},
    }
    function c:CurrentMoveType() return self.moveType end
    function c:IgnoreDifficultTerrain() return self.ignoresTerrain end
    function c:CalculateNamedCustomAttribute(name) return self.attrs[name] end
    function c:DescribeModificationsToNamedCustomAttribute(name) return fields.sources or {} end
    function c:CanNavigateDifficultTerrain(flags) return flags.shifting and (self.attrs["Can Shift In Difficult Terrain"] or 0) > 0 end
    setmetatable(c, {__index = creature})
    return c
end

terrainLocs = {A = true}

local stuck = makeCreature{}
check(stuck:InDifficultTerrain(), "walking creature on difficult terrain is in it")
check(stuck:CannotShiftBecauseOfDifficultTerrain(), "in difficult terrain and cannot navigate it: cannot shift")

check(not makeCreature{loc = "B"}:CannotShiftBecauseOfDifficultTerrain(), "open ground: can shift")
check(not makeCreature{moveType = "fly"}:CannotShiftBecauseOfDifficultTerrain(), "flying: unaffected")
check(not makeCreature{moveType = "burrow"}:CannotShiftBecauseOfDifficultTerrain(), "burrowing: unaffected")
check(not makeCreature{ignoresTerrain = true}:CannotShiftBecauseOfDifficultTerrain(), "ignores difficult terrain: unaffected")
check(not makeCreature{attrs = {["Can Shift In Difficult Terrain"] = 1}}:CannotShiftBecauseOfDifficultTerrain(), "Can Shift In Difficult Terrain: unaffected")
check(not makeCreature{attrs = {["Shift Disabled"] = 1}}:CannotShiftBecauseOfDifficultTerrain(), "Shift Disabled already says so: no terrain message")

--The reason the boot and trigger warning give.
check(stuck:ShiftBlockedReason() == "standing in difficult terrain", "terrain reason")
check(makeCreature{loc = "B"}:ShiftBlockedReason() == nil, "can shift: no reason")
check(makeCreature{loc = "B", attrs = {["Shift Disabled"] = 1}, sources = {{key = "Slowed"}}}:ShiftBlockedReason() == "Slowed", "Shift Disabled names its source")
check(makeCreature{attrs = {["Shift Disabled"] = 1}, sources = {{key = "Slowed"}}}:ShiftBlockedReason() == "Slowed", "Slowed in terrain: the condition is the reason")
check(makeCreature{attrs = {["Shift Disabled"] = 1}}:ShiftBlockedReason() == "an effect", "unnamed source still gives a reason")
check(makeCreature{moveType = "fly"}:ShiftBlockedReason() == nil, "flying in terrain: no reason")

local offMap = makeCreature{}
offMap._token = nil
check(not offMap:CannotShiftBecauseOfDifficultTerrain(), "no token: false, no error")

--Strict-mode reminder.
local REMINDER = "<color=#ff0000>This creature is in difficult terrain so cannot shift.</color>"
check(stuck:ShiftBlockedByTerrainReminder() == REMINDER, "strict and stuck: exact reminder")
check(makeCreature{loc = "B"}:ShiftBlockedByTerrainReminder() == nil, "strict, open ground: no reminder")
settings["strict:movement"] = false
check(stuck:ShiftBlockedByTerrainReminder() == nil, "not strict: no reminder")
settings["strict:movement"] = true
dmhub.isDM = true
check(stuck:ShiftBlockedByTerrainReminder() == nil, "plain Director: no reminder")
dmhub.tokenVision = {}
check(stuck:ShiftBlockedByTerrainReminder() == REMINDER, "Director with token vision: reminder")

print(string.format("cannot_shift_check_test: %d checks passed", checks))
