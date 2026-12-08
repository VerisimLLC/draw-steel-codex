--Run from the codex root: ../dependencies/lua/bin/lua.exe tests/block_test_picker_test.lua
--Checks the test picker's reading of a true/false formula in Block Editor/Slots.lua
--without drawing it: a part a registered test reads shows as that test's words and
--values, "and" / "or" / "not" join parts, a part no test reads stays as its formula,
--and the groups the picker lists. Uses two made-up tests, not the Draw Steel ones.

local function readSource(path)
    local f = assert(io.open(path, "rb"))
    local source = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return source
end

local function Copy(t)
    if type(t) ~= "table" then
        return t
    end
    local result = {}
    for k, v in pairs(t) do
        result[k] = Copy(v)
    end
    return result
end

--Stand-ins for what the files under test call, set with rawset so the type
--checker does not take them for second definitions of the real globals.
local g_text = {}
--- Sets a stand-in for something the files under test call. The name goes through
--- a parameter so the type checker cannot follow it: a literal Install(_G, "DeepCopy", ...)
--- reads as a second definition of the real helper and changes its type everywhere.
--- @param target table _G, string or table
--- @param name string
--- @param value any
local function Install(target, name, value)
    rawset(target, name, value)
end

Install(_G, "dmhub", { GetModLoading = function() return {} end, Error = function(message) error(message) end })
Install(_G, "DeepCopy", Copy)
Install(_G, "UIText", {
    Define = function() return function(id, text) g_text[id] = text end end,
    T = function(id, args)
        local text = g_text[id] or id
        for key, value in pairs(args or {}) do
            text = string.gsub(text, "{" .. key .. "}", tostring(value))
        end
        return text
    end,
})
for _, path in ipairs({ "DMHub Utils/Block.lua", "DMHub Utils/BlockFormula.lua", "tests/fixtures/block_stubs.lua", "Block Editor/BlockEditorText.lua", "Block Editor/Slots.lua" }) do
    assert(load(readSource(path), path))()
end

local g_checks = 0
local function Check(condition, what)
    g_checks = g_checks + 1
    if not condition then
        error("FAILED: " .. what, 2)
    end
end

--"the target is an enemy / an ally", saved as Enemy or not Enemy.
Block.RegisterTest{
    id = "t.enemy", group = "Kind of creature", label = "The target is an enemy", order = 10,
    slots = { side = { kind = "choice", default = "enemy", options = { { id = "enemy", text = "an enemy" }, { id = "ally", text = "an ally" } } } },
    make = function() return { kind = "id", path = { "Enemy" } } end,
    read = function(node)
        local inner, negated = node, false
        if node.kind == "not" then
            inner, negated = node.operand, true
        end
        if inner ~= nil and inner.kind == "id" and #inner.path == 1 and Block.NormName(inner.path[1]) == "enemy" then
            return { side = negated and "ally" or "enemy" }
        end
        return nil
    end,
    words = function(values) return { "the target is", { slot = "side" } } end,
    write = function(values)
        local node = { kind = "id", path = { "Enemy" } }
        if values.side == "ally" then
            return { kind = "not", operand = node }
        end
        return node
    end,
}
--"the target has the X condition".
Block.RegisterTest{
    id = "t.condition", group = "Check a condition", label = "The target has a condition", order = 20,
    slots = { value = { kind = "text", default = "Prone" } },
    make = function() return { kind = "has", left = { kind = "id", path = { "Conditions" } }, right = { kind = "str", value = "Prone" } } end,
    read = function(node)
        if node.kind == "has" and node.left.kind == "id" and Block.NormName(node.left.path[#node.left.path]) == "conditions" and node.right.kind == "str" then
            return { value = node.right.value }
        end
        return nil
    end,
    words = function(values) return { "the target has the", { slot = "value" }, "condition" } end,
    write = function(values) return { kind = "has", left = { kind = "id", path = { "Conditions" } }, right = { kind = "str", value = values.value } } end,
}

--- The pieces of a formula that must parse.
--- @param text string
--- @return BlockFormulaNode, table[]
local function Pieces(text)
    local parsed, list = BESlots._testPieces(text)
    return assert(parsed), assert(list)
end

local function Texts(pieces)
    local result = {}
    for i, piece in ipairs(pieces) do
        result[i] = piece.text .. "/" .. tostring(piece.edit)
    end
    return table.concat(result, " ")
end

local _, pieces = Pieces("Enemy")
Check(Texts(pieces) == "the target is/test an enemy/slot", "a test reads as its words and its value: " .. Texts(pieces))
_, pieces = Pieces("not enemy")
Check(pieces[2].text == "an ally" and #pieces == 2, "a test can read its own \"not\" (not Enemy is an ally)")

local ast
ast, pieces = Pieces('Enemy and Conditions has "Grabbed"')
Check(Texts(pieces) == "the target is/test an enemy/slot and/join the target has the/test Grabbed/slot condition/test",
    "\"and\" joins two tests: " .. Texts(pieces))
Check(pieces[4].path[1] == "right" and pieces[1].path[1] == "left", "each part knows where it sits in the formula")

--a value changed through its test rewrites only that part.
local condition = pieces[5]
local values = Copy(condition.values)
values.value = "Slowed"
local rewritten = BESlots._replaced(ast, condition.path, condition.test.write(values))
Check(Block.PrintFormula(rewritten) == 'Enemy and Conditions has "Slowed"', "changing one value keeps the rest as written: " .. Block.PrintFormula(rewritten))

_, pieces = Pieces("Target.Stamina <= 0 or not Enemy")
Check(Texts(pieces) == "Target.Stamina <= 0/formula or/join the target is/test an ally/slot",
    "a part no test reads stays as its formula: " .. Texts(pieces))

_, pieces = Pieces("not (Enemy and Minion)")
Check(pieces[1].text == "not" and pieces[1].edit == "join", "a \"not\" no test reads is a joining word")

Check(BESlots._testPieces("Enemy and") == nil, "a formula that does not parse has no pieces (it is typed over instead)")

local titles = {}
for _, group in ipairs(BESlots._testGroups("")) do
    titles[#titles + 1] = group.title
end
Check(table.concat(titles, " | ") == "Kind of creature | Check a condition", "the picker lists groups by order: " .. table.concat(titles, " | "))
Check(#BESlots._testGroups("grab") == 0 and #BESlots._testGroups("condition") == 1, "the search finds tests by their words")

-- A scope: its own tests come first under its heading; a test for other scopes is not offered.
Block.RegisterTest{
    id = "t.abilityonly", group = "Ability only", label = "Only in an ability", order = 5, scopes = { "default" },
    make = function() return { kind = "id", path = { "Only" } } end,
    read = function(node) if node.kind == "id" and node.path[1] == "Only" then return {} end return nil end,
    words = function() return { "only" } end,
    write = function() return { kind = "id", path = { "Only" } } end,
}
local scope = {
    id = "trigger",
    roles = {},
    testsTitle = "About this event",
    tests = { {
        id = "t.event", label = "There is an attacker",
        make = function() return { kind = "id", path = { "HasAttacker" } } end,
        read = function(node) if node.kind == "id" and node.path[1] == "HasAttacker" then return {} end return nil end,
        words = function() return { "there is an attacker" } end,
    } },
}
titles = {}
for _, group in ipairs(BESlots._testGroups("", scope)) do
    titles[#titles + 1] = group.title
end
Check(titles[1] == "About this event" and table.concat(titles, "|"):find("Ability only") == nil, "a scope lists its own tests first and hides tests for other scopes: " .. table.concat(titles, " | "))
local _, scoped = BESlots._testPieces("HasAttacker and Only", scope)
scoped = scoped or {}
Check(scoped[1].text == "there is an attacker" and scoped[3].edit == "formula", "a scope's test reads its part; a test for another scope does not")
local _, plain = BESlots._testPieces("Only")
plain = plain or {}
Check(plain[1].text == "only", "with no scope the ability's own tests read")

print("block_test_picker_test: " .. g_checks .. " checks passed")
