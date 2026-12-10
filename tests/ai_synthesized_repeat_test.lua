-- Run from the codex root: ../dependencies/lua/bin/lua.exe tests/ai_synthesized_repeat_test.lua
-- A synthesized ability is used once per turn, except one that costs a main
-- action or maneuver: that may be used again when the action can be paid for
-- again (a critical hit's extra main action). Goblin Underboss playtest
-- 2026-12-03: after Swordplay crit, the underboss fell back to a free strike.
local function read(path)
    local f = assert(io.open(path))
    local text = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return text
end
local function section(source, first, last)
    local start = assert(source:find(first, 1, true))
    return source:sub(start, assert(source:find(last, start + #first, true)) - 1)
end

-- Through stub(), so LuaLS does not read these mocks as more definitions of
-- the real globals and retype them across the codex.
local function stub(name, value) rawset(_G, name, value) end
stub("CharacterResource", {
    actionResourceId = "main",
    maneuverResourceId = "maneuver",
    freeManeuverResourceId = "free-maneuver",
})
stub("MonsterAI", {
    ScoreWeights = function() return {} end,
    -- no multi-mode abilities here: every ability is planned as itself.
    ExpandModes = function(_, abilities) return abilities end,
})
-- Locals of MonsterAI.lua that the extracted section reads as globals here.
stub("g_synthesizedAbilityMinimumConfidence", 0.7)
stub("SynthesizedMaliceCost", function() return 0 end)
stub("SynthesizedAbilityKey", function(ability) return ability.name end)
stub("SynthesizedMoveId", function(ability) return "Synthesized: " .. ability.name end)
stub("AIAbilityUnavailableReason", function() return "cannot afford" end)
stub("ScoreWeightLogSuffix", function() return "" end)

assert(load(section(read("Monster AI/MonsterAI.lua"),
    "local function ScoreSynthesizedAbilityPlan", "local function MoveForSynthesizedPlan")))()

local function ability(name, resource, affordable)
    local a = {name = name, resource = resource, affordable = affordable, categorization = "Signature Ability"}
    function a:ActionResource() return self.resource end
    function a:CanAfford() return self.affordable end
    function a:try_get(key, default)
        local v = rawget(self, key)
        if v == nil then return default end
        return v
    end
    return a
end

local decisions = {}
local ai = setmetatable({
    _tmp_synthesizedAbilitiesUsed = {},
    _tmp_failedMoves = {},
}, {__index = MonsterAI})
function ai:try_get(key, default)
    local v = rawget(self, key)
    if v == nil then return default end
    return v
end
function ai:SetMoveLogContext() end
function ai:LogMove() end
function ai:LogDecision(event, fields) decisions[#decisions+1] = {event = event, fields = fields} end
function ai.AbilityActionLogName(a) return a.resource end
function ai.ScoringPlanLogName() return "" end
function ai:GetSynthesizedAbilityProfile(_, a)
    return {actionResource = a.resource, confidence = 0.99, targetType = "target", reason = "test"}
end
function ai:FindSynthesizedAbilityPlan() return {loc = "here", enemies = 1} end
function ai:SynthesizedPlanScore(_, _, _, _, defaultScore) return defaultScore end
function ai:CasualSynthesizedScore(_, _, p) return p.score end
function ai:DeadlySynthesizedScore(_, _, p) return p.score end

local token = {properties = {monster_type = "Test Monster"}}
function token.properties:try_get(key, default)
    local v = rawget(self, key)
    if v == nil then return default end
    return v
end

local function best(abilities)
    decisions = {}
    return ai:FindBestSynthesizedAbilityMove(token, abilities, {})
end

local function rejectedFor(name, fragment)
    for _,d in ipairs(decisions) do
        if d.event == "MOVE REJECTED" and d.fields.ability == name
            and string.find(d.fields.reason, fragment, 1, true) then
            return true
        end
    end
    return false
end

-- Not yet used: offered.
local swordplay = ability("Swordplay", "main", true)
assert(best({swordplay}) ~= nil, "an unused main-action ability is offered")

-- Used, and a crit has given another main action: offered again.
ai._tmp_synthesizedAbilitiesUsed = {Swordplay = true}
local plan = best({swordplay})
assert(plan ~= nil and plan.ability == swordplay, "a used main-action ability is offered again when affordable")

-- Used, and no main action left: rejected for cost, not offered.
swordplay.affordable = false
assert(best({swordplay}) == nil, "a used main-action ability needs the action again")
assert(rejectedFor("Swordplay", "cannot afford"), "the rejection names the cost")

-- A used maneuver may repeat the same way.
local shove = ability("Shove", "maneuver", true)
ai._tmp_synthesizedAbilitiesUsed = {Shove = true}
assert(best({shove}) ~= nil, "a used maneuver is offered again when affordable")

-- A used ability with no action cost stays used, and says why.
local shout = ability("Shout", "none", true)
ai._tmp_synthesizedAbilitiesUsed = {Shout = true}
assert(best({shout}) == nil, "a used free ability is not repeated")
assert(rejectedFor("Shout", "already used this turn"), "the log says it was already used")

-- A free maneuver costs nothing from the turn's budget either.
local step = ability("Step", "free-maneuver", true)
ai._tmp_synthesizedAbilitiesUsed = {Step = true}
assert(best({step}) == nil, "a used free maneuver is not repeated")

print("AI synthesized repeat tests passed")
