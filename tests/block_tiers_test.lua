--Run from the codex root with ../dependencies/lua/bin/lua.exe tests/block_tiers_test.lua
--Checks the power roll tier grammar in Draw Steel Core Rules/BlockTiers.lua: what each
--kind of tier part reads as, that an unedited tier writes back byte-identical,
--and how an edited segment is written.
--Inside DMHub (no io), send this file's text to execute_lua: it then tests the
--loaded Block and puts the real condition and effect lookups back afterwards.

local inApp = rawget(_G, "Block") ~= nil and Block.ParseTier ~= nil

--- Sets a stand-in for something the files under test call. The name goes through
--- a parameter so the type checker cannot follow it: a literal Install(_G, "DeepCopy", ...)
--- reads as a second definition of the real helper and changes its type everywhere.
--- @param target table _G, string or table
--- @param name string
--- @param value any
local function Install(target, name, value)
    rawset(target, name, value)
end

if not inApp then
    local function readSource(path)
        local f = assert(io.open(path, "rb"))
        local source = f:read("*a"):gsub("\r\n", "\n")
        f:close()
        return source
    end
    local errors = {}
    Install(_G, "dmhub", {
        GetModLoading = function() return { unloaded = false } end,
        Error = function(message) errors[#errors + 1] = message end,
    })
    --the helpers BlockTiers uses from DMHub Utils/Utils.lua, which needs the engine to load.
    if table.contains == nil then
        function table.contains(list, element)
            for _, value in pairs(list) do
                if value == element then
                    return true
                end
            end
            return false
        end
    end
    if table.shallow_copy == nil then
        Install(table, "shallow_copy", function(source)
            local result = {}
            for key, value in pairs(source) do
                result[key] = value
            end
            return result
        end)
    end
    assert(load(readSource("DMHub Utils/Block.lua"), "Block.lua"))()
    assert(load(readSource("Draw Steel Core Rules/BlockTiers.lua"), "BlockTiers.lua"))()
end

--Small fixed tables, so the test does not depend on the compendium.
local savedLookups = Block.TierLookups
Block.TierLookups = {
    conditions = function()
        return {
            --indefinite: lasts until removed, so the game takes it with no duration.
            { id = "c-prone", name = "Prone", indefinite = true },
            { id = "c-slowed", name = "Slowed", indefinite = false },
            { id = "c-grabbed", name = "Grabbed", indefinite = true },
            { id = "c-taunted", name = "Taunted", indefinite = false },
            { id = "c-weakened", name = "Weakened", indefinite = false },
            { id = "c-bleeding", name = "Bleeding", indefinite = false },
            { id = "c-dazed", name = "Dazed", indefinite = false },
        }
    end,
    riders = function()
        return {
            { id = "r-cannot-stand", condition = "c-prone", words = "and can't stand" },
            { id = "r-no-triggers", condition = "c-dazed", words = "and the target can't use triggered actions" },
            { id = "r-acidic-stun", condition = "c-grabbed", words = "by Acidic Stun" },
        }
    end,
    effects = function()
        return { { id = "e-jaws", name = "Jaws of Death" } }
    end,
}
Block.TierLookupsChanged()

local failures = 0
local function check(label, ok, detail)
    if not ok then
        failures = failures + 1
        print("FAIL " .. label .. (detail and (": " .. detail) or ""))
    end
end

--Each tier, the kinds its parts read as, and nothing else: it must write back unchanged.
local cases = {
    { "3 + M damage; slide 2", { "damage", "forced" } },
    { "2 damage; M < WEAK, slowed (save ends)", { "damage", "potency" } },
    { "9 + R fire damage", { "damage" } },
    { "{2*Reason} damage (added)", { "formulaDamage" } },
    { "{Reason {at least 1} * 2} fire damage", { "formulaDamage" } },
    { "push {Might {kit bonus}}", { "forced" } },
    { "5 + M or A damage", { "kitDamage" } },
    { "3 + M, R, I, or P holy damage", { "kitDamage" } },
    { "vertical push straight up 5; vertical pull 3", { "forced", "forced" } },
    { "slide {Might}", { "forced" } },
    { "Each target gains one surge", { "surges" } },
    { "#Director loses 2 Malice", { "note" } },
    { "8 damage; M < average, prone and can't stand (save ends)", { "damage", "potency" } },
    { "taunted (EoT)", { "condition" } },
    { "jaws of death (save ends)", { "effect" } },
    { "15 + M damage; M < Average grabbed and prone", { "damage", "potency" } },
    { "push 4 and prone", { "both" } },
    { "M < {Strong}, grabbed", { "potency" } },
    { "The Director tells you one of an NPC's motivations.", { "todo" } },
    { "10 damage-", { "todo" } },
    { "6 damage;;push 2;", { "damage", "empty", "forced", "empty" } },
    { "  2 damage ;  push 1.  ", { "damage", "forced" } },
    { "", { "empty" } },
    --the game reads nothing after a "#" that starts the tier or follows a space,
    --so that part holds the rest of the tier, later semicolons included.
    { "6 damage; #the target falls into the pit; A<1 prone; slowed (save ends)", { "damage", "note" } },
    { "#narrative only; push 2", { "note" } },
    { "13 + A damage; M < Weak, #the target is suppressed (save ends); slide 1", { "damage", "potency" } },
    { "7 damage;# push or pull 3", { "damage", "note" } },
    --"#" with no space before it and not first in the tier still reads as blocks here, but the
    --game reads nothing after it: the editor warns about blocks after Card text only.
    { "7 damage;#aside; push 3", { "damage", "note", "forced" } },
    --a rider the game finds by its own words, whatever they start with.
    { "grabbed by Acidic Stun (save ends)", { "condition" } },
    { "dazed and the target can't use triggered actions (EoT)", { "condition" } },
    --a condition that needs a duration does nothing without one; one that lasts until removed is fine.
    { "slowed", { "todo" } },
    { "grabbed", { "condition" } },
    --one duration shared by two conditions.
    { "26 damage; bleeding and slowed (save ends)", { "damage", "both" } },
    --the game reads a surge count as a word up to six, or one digit.
    { "the target gains five surges", { "surges" } },
    { "the target gains 7 surges", { "surges" } },
    { "the target gains 12 surges", { "todo" } },
}

--Tier text as the compendium has it: whatever each part reads as, an untouched
--tier must write back exactly as saved.
local saved = {
    "1 damage; push 1", "2 + M or A damage", "10 + A, R, I, or P fire damage", "13 damage; #pull 4",
    "6 holy damage; push 3", "10 damage; M<2 3 damage", "5 damage; #the remasch teleports 2 squares",
    "9 holy damage; vertical slide 1", "11 damage; A<2 3 acid damage", "11 damage; A<3 grabbed",
    "4 damage; #P < Weak, twisted", "10 + A damage; I < Weak, grabbed", "6 cold damage; M < Average, slowed (eot)",
    "5 + M, R, I or P holy damage", "11 + M Damage; push 5", "8 + M or A damage; you swap places with the target",
    "12 + M damage; M < 2: grabbed", "4 psychic damage; R<0 slowed (EoT)", "9 damage ", "7 fire damage; M<4 vertical push 4",
    "23 damage; grabbed", "8 damage, push 4", "12 acid damage; A<2 speed is 0 (EoT)",
    "11 damage; #if the target has M < Average they are mazed (save ends)", "7 damage; push 1; M<1 dazed (save ends)",
    "17 damage; M<{Average} slowed (save ends)", "7 + I damage; P < Weak, jaws of death (save ends)",
    "9 cold damage; the wraith shifts up to  3 squares; P<5 slowed (save ends)", "10 damage; M<3 slowed (save ends",
    "19 + A damage; M < Average, #the target is suppressed (save ends)", "0 damage; push 3; I<3 dazed (save ends)",
}
for _, text in ipairs(saved) do
    local back = Block.CompileTier(Block.ParseTier(text))
    check("saved tier \"" .. text .. "\" is unchanged", back == text, "got \"" .. back .. "\"")
end

for _, case in ipairs(cases) do
    local text, kinds = case[1], case[2]
    local segments = Block.ParseTier(text)
    local back = Block.CompileTier(segments)
    check("round trip \"" .. text .. "\"", back == text, "got \"" .. back .. "\"")
    local got = {}
    for i, segment in ipairs(segments) do
        got[i] = segment.kind
    end
    check("kinds of \"" .. text .. "\"", table.concat(got, ",") == table.concat(kinds, ","), table.concat(got, ","))
end

--- @param count number
--- @return string
local function surgesOf(count)
    return Block.CompileTier({ { kind = "surges", values = { count = count } } })
end

--Values the rules read.
local damage = Block.ParseTier("3 + M fire damage")[1].values
check("damage values", damage.base == "3" and damage.characteristic == "M" and damage.damageType == "fire" and damage.added == false)
local potency = Block.ParseTier("M < WEAK, slowed (save ends)")[1].values
check("potency values", potency.characteristic == "M" and potency.threshold == "weak" and potency.inner.kind == "condition")
check("potency inner condition", potency.inner.values.condition == "c-slowed" and potency.inner.values.duration == "save ends")
local rider = Block.ParseTier("prone and can't stand (EoT)")[1].values
check("rider values", rider.condition == "c-prone" and rider.rider == "r-cannot-stand" and rider.duration == "EoT")
check("todo keeps a potency's words", Block.TierSegmentHasTodo(Block.ParseTier("M < weak, the push is vertical")[1]))

--Edits: a changed segment is written by its rule; unchanged neighbours keep their spelling.
local segments = Block.ParseTier("3 + M damage;  slide 2")
segments[1].values.base = "5"
check("edit damage", Block.CompileTier(segments) == "5 + M damage;  slide 2", Block.CompileTier(segments))

segments = Block.ParseTier("2 damage; M<WEAK, slowed (save ends)")
segments[2].values.inner.values.duration = "EoT"
check("edit inside potency keeps its spelling", Block.CompileTier(segments) == "2 damage; M<WEAK, slowed (EoT)", Block.CompileTier(segments))
segments[2].values.threshold = "strong"
check("edit potency threshold", Block.CompileTier(segments) == "2 damage; M < strong, slowed (EoT)", Block.CompileTier(segments))

segments = Block.ParseTier("push 2.")
segments[1].values.movement = "pull"
check("edit keeps the period", Block.CompileTier(segments) == "pull 2.", Block.CompileTier(segments))

segments = Block.ParseTier("4 damage")
segments[#segments + 1] = { kind = "condition", values = { condition = "c-prone", rider = "r-cannot-stand", duration = "save ends" } }
--a rider is written in its own words: the game finds it by them.
check("new segment", Block.CompileTier(segments) == "4 damage; prone and can't stand (save ends)", Block.CompileTier(segments))

segments = Block.ParseTier("dazed and the target can't use triggered actions (EoT)")
segments[1].values.duration = "save ends"
check("edit keeps the rider's words", Block.CompileTier(segments) == "dazed and the target can't use triggered actions (save ends)", Block.CompileTier(segments))

segments = Block.ParseTier("grabbed (save ends)")
segments[1].values.rider = "r-acidic-stun"
check("a rider that starts with neither and nor with", Block.CompileTier(segments) == "grabbed by acidic stun (save ends)", Block.CompileTier(segments))
check("that rider reads back", Block.ParseTier("grabbed by acidic stun (save ends)")[1].values.rider == "r-acidic-stun")

--the older spelling of a rider still reads, and is kept while untouched.
local old = Block.ParseTier("prone and cannot stand (EoT)")
check("older rider spelling reads", old[1].kind == "condition" and old[1].values.rider == "r-cannot-stand")
check("older rider spelling is kept", Block.CompileTier(old) == "prone and cannot stand (EoT)")

--the note takes the rest of the tier, so what follows it is not shown as live blocks.
local noted = Block.ParseTier("6 damage; #the target falls into the pit; A<1 prone")
check("note holds the rest", #noted == 2 and noted[2].values.text == "the target falls into the pit; A<1 prone")
local gated = Block.ParseTier("M < 2, #weakened; slide 2")
check("a note inside a potency holds the rest", #gated == 1 and gated[1].values.inner.kind == "note" and gated[1].values.inner.values.text == "weakened; slide 2")

--a shared duration shows on both conditions, and stays written once.
local shared = Block.ParseTier("bleeding and slowed (save ends)")[1]
check("shared duration reads on the first", shared.kind == "both" and shared.values.first.values.condition == "c-bleeding" and shared.values.first.values.duration == "save ends")
check("shared duration reads on the second", shared.values.second.values.duration == "save ends")
segments = Block.ParseTier("bleeding and slowed (save ends)")
segments[1].values.second.values.condition = "c-weakened"
check("shared duration is written once", Block.CompileTier(segments) == "bleeding and weakened (save ends)", Block.CompileTier(segments))
check("shared duration round trip", Block.CompileTier(Block.ParseTier("26 damage; bleeding and slowed (save ends)")) == "26 damage; bleeding and slowed (save ends)")
--the second no longer has that duration: the first is written with its own, or the game ignores it.
segments = Block.ParseTier("bleeding and slowed (save ends)")
segments[1].values.second.values.duration = "EoT"
check("shared duration, second changed", Block.CompileTier(segments) == "bleeding (save ends) and slowed (EoT)", Block.CompileTier(segments))
segments = Block.ParseTier("bleeding and slowed (save ends)")
segments[1].values.second = Block.ParseTier("push 2")[1]
check("shared duration, second replaced", Block.CompileTier(segments) == "bleeding (save ends) and push 2", Block.CompileTier(segments))
check("that text reads back", Block.ParseTier("bleeding (save ends) and push 2")[1].kind == "both")
--a condition block the author changed arrives as its new words: the same rule applies.
segments = Block.ParseTier("bleeding and slowed (save ends)")
segments[1].values.second = { kind = "todo", values = { text = "slowed (EoT)" } }
check("shared duration, second retyped", Block.CompileTier(segments) == "bleeding (save ends) and slowed (EoT)", Block.CompileTier(segments))
segments = Block.ParseTier("bleeding and slowed (save ends)")
segments[1].values.second = { kind = "todo", values = { text = "weakened (save ends)" } }
check("shared duration, second retyped with the same", Block.CompileTier(segments) == "bleeding and weakened (save ends)", Block.CompileTier(segments))
check("needs a duration", Block.TierConditionNeedsDuration("c-slowed") and not Block.TierConditionNeedsDuration("c-grabbed"))

--surges: a count the game cannot read is brought into what it can.
check("surge words", surgesOf(5) == "the target gains five surges" and surgesOf(1) == "the target gains one surge", surgesOf(5))
check("surge digit", surgesOf(8) == "the target gains 8 surges", surgesOf(8))
check("surge cap", surgesOf(12) == "the target gains 9 surges", surgesOf(12))

--damage blocks: an amount the game reads is written as typed, any other formula in braces.
local function words(amount, damageType, added)
    return Block.TierDamageWords({ amount = amount, damageType = damageType }, added)
end
check("damage words number", words("9", "untyped", false) == "9 damage")
check("damage words letter", words("3 + M", "fire", false) == "3 + M fire damage")
check("damage words choice", words("5 + M or A", "untyped", false) == "5 + M or A damage")
check("damage words braces kept", words("{2 * Reason}", "untyped", true) == "{2 * Reason} damage (added)")
check("damage words formula braced", words("2 * Reason", "untyped", false) == "{2 * Reason} damage", words("2 * Reason", "untyped", false))
check("damage words dice", words("1d6", "fire", false) == "1d6 fire damage" and words("2d6 + 3", "untyped", false) == "2d6 + 3 damage", words("2d6 + 3", "untyped", false))
check("damage words name braced", words(" Might ", "holy", false) == "{Might} holy damage", words(" Might ", "holy", false))
for _, amount in ipairs({ "9", "3 + M", "5 + M or A", "2 * Reason", "Might", "{Level}" }) do
    local written = words(amount, "fire", false)
    local kind = Block.ParseTier(written)[1].kind
    check("damage words read back: " .. written, kind == "damage" or kind == "kitDamage" or kind == "formulaDamage", kind)
end
check("damage amount", Block.TierDamageAmount(Block.ParseTier("3 + M, R, I, or P holy damage")[1].values) == "3 + M, R, I, or P")

--A rule registered again with the same id replaces the old one.
local surges = assert(Block.GetTierRule("surges"))
Block.RegisterTierRule{ id = "surges", order = 60, match = function() return nil end, compile = surges.compile }
check("replaced rule is used", Block.ParseTier("the target gains two surges")[1].kind == "todo")
Block.RegisterTierRule(surges)
check("restored rule", Block.ParseTier("the target gains two surges")[1].kind == "surges")

Block.TierLookups = savedLookups
Block.TierLookupsChanged()

if failures == 0 then
    print("block_tiers_test: all passed")
else
    print("block_tiers_test: " .. failures .. " failed")
end
if not inApp and failures > 0 then
    os.exit(1)
end
