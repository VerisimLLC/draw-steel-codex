--Run from the codex root: lua tests/cannot_shift_check_test.lua
--The shared "cannot shift" rule behind the token's red boot, the trigger prompt
--warning, the shift prompt banner and the movement tooltip.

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

--Engine stubs. Slowed is a condition and Dazed an ongoing effect, so each
--shows its own icon; anything else (an aura) does not.
--Engine globals are set with rawset so LuaLS does not read these fakes as
--their real types across the codex.
local function stub(name, value) rawset(_G, name, value) end
local terrainLocs = {}
local tables = {
    charConditions = {a = {name = "Slowed"}},
    characterOngoingEffects = {b = {name = "Dazed"}},
}
stub("dmhub", {
    LookupToken = function(c) return c._token end,
    IsLocDifficultTerrain = function(loc) return terrainLocs[loc] == true end,
    GetTable = function(name) return tables[name] end,
})
stub("unhidden_pairs", pairs)
stub("CharacterCondition", {tableName = "charConditions"})
stub("CharacterOngoingEffect", {tableName = "characterOngoingEffects"})
stub("creature", {})

assert(load(extract("Draw Steel Core Rules/MCDMCreature.lua", "--Cannot shift: shared by", "--End cannot shift.")))()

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
    function c:DifficultTerrainIgnoreKeywords() return fields.ignoredKeywords end
    --Auras that reach the creature where it is, height included (engine-side).
    function c:GetAurasAffecting(token)
        local result = {}
        for _,aura in ipairs(fields.auras or {}) do
            result[#result+1] = {auraInstance = {
                GetDifficultTerrain = function() return aura.difficult end,
                GetDifficultTerrainKeywords = function() return aura.keywords end,
            }}
        end
        return result
    end
    setmetatable(c, {__index = creature})
    return c
end

terrainLocs = {A = true}

local stuck = makeCreature{}
check(stuck:InDifficultTerrain(), "walking creature on difficult terrain is in it")
check(stuck:CannotShiftBecauseOfDifficultTerrain(), "in difficult terrain and cannot navigate it: cannot shift")

check(not makeCreature{loc = "B"}:CannotShiftBecauseOfDifficultTerrain(), "open ground: can shift")
check(not makeCreature{moveType = "fly"}:CannotShiftBecauseOfDifficultTerrain(), "flying over ground terrain: unaffected")

--Flying inside a difficult-terrain cloud (Swamp Gas) counts; other auras do not.
local gas = {difficult = true, keywords = {Magic = true}}
check(makeCreature{moveType = "fly", loc = "B", auras = {gas}}:CannotShiftBecauseOfDifficultTerrain(), "flying in a gas cloud: cannot shift")
check(not makeCreature{moveType = "fly", loc = "B", auras = {{difficult = false}}}:CannotShiftBecauseOfDifficultTerrain(), "flying in an aura without difficult terrain: can shift")
check(not makeCreature{moveType = "fly", loc = "B", auras = {gas}, ignoredKeywords = {Magic = true}}:CannotShiftBecauseOfDifficultTerrain(), "flying, ignores Magic terrain: can shift")
check(makeCreature{moveType = "fly", loc = "B", auras = {gas}, ignoredKeywords = {Psionic = true}}:CannotShiftBecauseOfDifficultTerrain(), "flying, ignores only other keywords: cannot shift")
check(makeCreature{moveType = "fly", loc = "B", auras = {{difficult = true}}}:CannotShiftBecauseOfDifficultTerrain(), "flying in a cloud with no keywords: cannot shift")
check(not makeCreature{moveType = "burrow"}:CannotShiftBecauseOfDifficultTerrain(), "burrowing: unaffected")
check(not makeCreature{ignoresTerrain = true}:CannotShiftBecauseOfDifficultTerrain(), "ignores difficult terrain: unaffected")
check(not makeCreature{attrs = {["Can Shift In Difficult Terrain"] = 1}}:CannotShiftBecauseOfDifficultTerrain(), "Can Shift In Difficult Terrain: unaffected")
check(not makeCreature{attrs = {["Shift Disabled"] = 1}}:CannotShiftBecauseOfDifficultTerrain(), "Shift Disabled already says so: no terrain message")

--The reason the trigger warning and shift messages give.
check(stuck:ShiftBlockedReason() == "Difficult Terrain", "terrain reason")
check(makeCreature{loc = "B"}:ShiftBlockedReason() == nil, "can shift: no reason")
check(makeCreature{loc = "B", attrs = {["Shift Disabled"] = 1}, sources = {{key = "Slowed"}}}:ShiftBlockedReason() == "Slowed", "Shift Disabled names its source")
check(makeCreature{attrs = {["Shift Disabled"] = 1}, sources = {{key = "Slowed"}}}:ShiftBlockedReason() == "Slowed", "Slowed in terrain: the condition is the reason")
check(makeCreature{attrs = {["Shift Disabled"] = 1}}:ShiftBlockedReason() == "an effect", "unnamed source still gives a reason")
check(makeCreature{moveType = "fly"}:ShiftBlockedReason() == nil, "flying in terrain: no reason")

local offMap = makeCreature{}
offMap._token = nil
check(not offMap:CannotShiftBecauseOfDifficultTerrain(), "no token: false, no error")

--The boot: no boot when a condition or ongoing effect is the cause.
local slowed = makeCreature{loc = "B", attrs = {["Shift Disabled"] = 1}, sources = {{key = "Slowed"}}}
check(stuck:ShiftBlockedIconReason() == "Difficult Terrain", "boot: terrain")
check(slowed:ShiftBlockedIconReason() == nil, "boot: Slowed shows its own icon")
check(makeCreature{attrs = {["Shift Disabled"] = 1}, sources = {{key = "Slowed"}}}:ShiftBlockedIconReason() == nil, "boot: Slowed in terrain, still none")
check(makeCreature{loc = "B", attrs = {["Shift Disabled"] = 1}, sources = {{key = "Dazed"}}}:ShiftBlockedIconReason() == nil, "boot: ongoing effect shows its own icon")
check(makeCreature{loc = "B", attrs = {["Shift Disabled"] = 1}, sources = {{key = "Lockdown Aura"}}}:ShiftBlockedIconReason() == "Lockdown Aura", "boot: an aura names itself")
check(makeCreature{loc = "B", attrs = {["Shift Disabled"] = 1}, sources = {{key = "Slowed"}, {key = "Lockdown Aura"}}}:ShiftBlockedIconReason() == "Lockdown Aura", "boot: the source without an icon wins")
check(makeCreature{loc = "B"}:ShiftBlockedIconReason() == nil, "boot: open ground")

--Shift prompt and movement tooltip message.
check(stuck:CannotShiftMessage() == "You cannot shift currently due to difficult terrain.", "message: terrain")
check(slowed:CannotShiftMessage() == "You cannot shift currently (Slowed).", "message: condition")
check(makeCreature{loc = "B"}:CannotShiftMessage() == nil, "message: can shift")
check(makeCreature{moveType = "fly"}:CannotShiftMessage() == nil, "message: flying")

print(string.format("cannot_shift_check_test: %d checks passed", checks))
