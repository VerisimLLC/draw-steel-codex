--Run from the codex root: ../dependencies/lua/bin/lua.exe tests/block_trigger_test.lua
--Checks the Block Editor's trigger host without the app (Draw Steel Core Rules/MCDMTriggerBlocks.lua):
--the merged event list, reading a triggered ability and a power roll trigger into the same
--values, writing an edited value back to the right field of each kind, and steps kept
--in the inner ability. Uses made-up records, so it does not depend on the compendium.

local g_errors = {}

--- Deep equality for plain tables, as dmhub.DeepEqual.
--- @param a any
--- @param b any
--- @return boolean
local function Equal(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return a == b
    end
    for k, v in pairs(a) do
        if not Equal(v, b[k]) then
            return false
        end
    end
    for k, _ in pairs(b) do
        if a[k] == nil then
            return false
        end
    end
    return true
end

--- The codex's DeepCopy: plain tables copied, the metatable kept.
--- @param t any
--- @return any
local function Copy(t)
    if type(t) ~= "table" then
        return t
    end
    local result = {}
    for k, v in pairs(t) do
        result[k] = Copy(v)
    end
    return setmetatable(result, getmetatable(t))
end

--- Sets a stand-in for something the files under test call. The name goes through
--- a parameter so the type checker cannot follow it: a literal Install(_G, "DeepCopy", ...)
--- reads as a second definition of the real helper and changes its type everywhere.
--- @param target table _G, string or table
--- @param name string
--- @param value any
local function Install(target, name, value)
    rawset(target, name, value)
end

Install(_G, "dmhub", {
    GetModLoading = function() return { unloaded = false } end,
    Error = function(message) g_errors[#g_errors + 1] = message end,
    DeepEqual = Equal,
    GetDiff = function(a, b) return { before = a, after = b } end,
    --one made-up table row, "classes"/"tactician", holding the triggers whose cards are tested.
    GetTable = function(tableName) return tableName == "classes" and rawget(_G, "g_testRows") or {} end,
    GenerateGuid = function() return "new-guid" end,
})
Install(_G, "DeepCopy", Copy)
--the engine's trim (the timing warnings use it).
Install(_G, "trim", function(text) return (string.gsub(text, "^%s*(.-)%s*$", "%1")) end)
Install(_G, "json", function() return "{}" end)
Install(_G, "unhidden_pairs", pairs)
Install(_G, "assets", { monsters = {} })
Install(_G, "CharacterModifier", {
    new = function(fields) return fields end,
    TypeInfo = {
        powertabletrigger = { init = function(modifier) modifier.powerRollModifier = { modtype = "none", keywords = {} } end },
        trigger = { init = function(modifier) modifier.triggeredAbility = { trigger = "losehitpoints" } end },
        triggerdisplay = { init = function(modifier) modifier.ability = { name = "", type = "trigger", trigger = "", effect = "" } end },
    },
})
--the feature editor's hook the trigger file registers with (no feature editor in this test).
Install(_G, "CharacterFeature", { OnEditModifier = function() end })
Install(_G, "CharacterResource", { triggerResourceId = "res-trigger", freeTriggeredActionResourceId = "res-free" })
--the engine adds string.starts_with; plain Lua does not have it.
Install(string, "starts_with", function(text, prefix) return string.sub(text, 1, #prefix) == prefix end)
--as DMHub Utils/Utils.lua's table.keys.
Install(table, "keys", function(source)
    local keys = {}
    for key, _ in pairs(source) do
        keys[#keys + 1] = key
    end
    return keys
end)
--more of the engine's helpers (DMHub Utils/Utils.lua) that plain Lua does not have.
Install(string, "upper_first", function(text) return (string.gsub(text, "^%l", string.upper)) end)
Install(string, "split", function(text, separator)
    local result = {}
    for part in string.gmatch(text, "[^" .. (separator or " ") .. "]+") do
        result[#result + 1] = part
    end
    return result
end)
if table.contains == nil then
    Install(table, "contains", function(list, element)
        for _, entry in ipairs(list) do
            if entry == element then
                return true
            end
        end
        return false
    end)
end
--the engine's Create marks the ability brand new, which opens the template picker.
Install(_G, "ActivatedAbility", { Create = function() return { _tmp_isNewAbility = true } end })
Install(_G, "TriggeredAbility", {
    Create = function() return { trigger = "losehitpoints" } end,
    triggers = {
        { id = "losehitpoints", text = "Take Damage", symbols = {
            damage = { name = "Damage", type = "number", prose = "the damage" },
            attacker = { name = "Attacker", type = "creature", prose = "the attacker" },
            hasattacker = { name = "Has Attacker", type = "boolean", prose = "there is an attacker" },
            damagetype = { name = "Damage Type", type = "text", prose = "the damage type" },
            keywords = { name = "Keywords", type = "set", prose = "the damage keywords" },
        } },
        { id = "beginturn", text = "Start of Turn" },
        { id = "retired", text = "Retired Event", hide = function() return true end },
        { id = "brandnew", text = "Brand New Event" },
    },
})
--the ability host's shared helpers (MCDMAbilityBlocks.lua needs the whole engine to load).
local function Set(record, fieldName, value, original)
    if value ~= original and rawget(record, fieldName) ~= value then
        record[fieldName] = value
    end
end
local function PlainField(fieldName, default)
    return {
        touches = { fieldName },
        read = function(record)
            local value = rawget(record, fieldName)
            if value == nil then
                return default
            end
            return value
        end,
        write = function(record, value, original) Set(record, fieldName, value, original) end,
    }
end
--the usage limit as MCDMAbilityBlocks writes it: a new limit gets the ability's guid as its counter.
local function LimitField(key, default)
    return {
        touches = { "usageLimitOptions" },
        read = function(record)
            local options = rawget(record, "usageLimitOptions") or {}
            return options[key] ~= nil and tostring(options[key]) or default
        end,
        write = function(record, value)
            local options = Copy(rawget(record, "usageLimitOptions") or { resourceRefreshType = "none", charges = "0" })
            options[key] = value
            if options.resourceRefreshType ~= "none" and options.resourceid == nil then
                options.resourceid = rawget(record, "guid")
            end
            record.usageLimitOptions = options
        end,
    }
end
local KEYWORDS = {
    touches = { "keywords" },
    read = function(record)
        local result = {}
        for keyword, on in pairs(rawget(record, "keywords") or {}) do
            if on then
                result[#result + 1] = keyword
            end
        end
        table.sort(result)
        return result
    end,
    write = function(record, value, original)
        if type(original) == "table" and Equal(value or {}, original) then
            return
        end
        local map = {}
        for _, keyword in ipairs(value or {}) do
            map[keyword] = true
        end
        record.keywords = map
    end,
}
Install(_G, "AbilityBlocks", {
    Set = Set,
    UnwrapNot = function(node)
        if node.kind == "not" and node.operand ~= nil then
            return node.operand, true
        end
        return node, false
    end,
    MaybeNot = function(node, negate)
        if negate then
            return { kind = "not", operand = node }
        end
        return node
    end,
    YesNoSlot = function(yes, no)
        return { kind = "choice", default = "yes", options = { { id = "yes", text = yes }, { id = "no", text = no } } }
    end,
    COMPARE_OPS = {
        { id = "<", text = "is less than" }, { id = "<=", text = "is at most" }, { id = ">", text = "is more than" },
        { id = ">=", text = "is at least" }, { id = "=", text = "is" }, { id = "~=", text = "is not" },
    },
    --as MCDMAbilityBlocks.lua writes a comparison: saved right side and op spelling kept while unchanged.
    WriteCompare = function(values, node, left)
        local right = values.rightNode
        if right == nil or Block.PrintFormula(right) ~= tostring(values.right) then
            right = Block.ParseFormula(tostring(values.right)) or { kind = "num", value = tostring(values.right) }
        end
        return { kind = "cmp", op = values.op, opText = node ~= nil and node.op == values.op and node.opText or nil, left = left, right = right }
    end,
    --no tables or monsters to list in this test.
    WalkTables = function() end,
    --as MCDMAbilityBlocks.lua walks a record: each table once, with its parent and key;
    --a card is found beside its trigger this way.
    WalkRecord = function(root, maxDepth, visit, seen)
        seen = seen or {}
        local function Walk(obj, depth, path, parent, parentKey)
            if type(obj) ~= "table" or depth > maxDepth or seen[obj] then
                return
            end
            seen[obj] = true
            if visit(obj, path, parent, parentKey) then
                return
            end
            for key, value in pairs(obj) do
                local inner = { table.unpack(path) }
                inner[#inner + 1] = key
                Walk(value, depth + 1, inner, obj, key)
            end
        end
        Walk(root, 0, {}, nil, nil)
    end,
    EachMonster = function() end,
    MonsterAbilities = function() return {} end,
    PlainField = PlainField,
    Fields = {
        cost = PlainField("resourceNumber", 0), resource = PlainField("resourceCost", "none"), automation = PlainField("implementation", 1),
        automationNotes = PlainField("implementationDetails", ""),
        limit = LimitField("resourceRefreshType", "none"), charges = LimitField("charges", "0"), keywords = KEYWORDS,
    },
    Slots = { name = { kind = "text", default = "" }, cost = { kind = "number", default = 0 }, resource = { kind = "choice", default = "none", options = {} },
        keywords = { kind = "many", default = {}, options = {} }, limit = { kind = "choice", default = "none", options = {} }, charges = { kind = "formula", default = "1", options = {} },
        automation = { kind = "choice", default = 1, options = {} } },
    Host = { addTexts = {}, shelfCommon = {}, shelfCategories = {}, listNames = {} },
    AutomationNotesRow = { id = "automationNotes", input = { field = "automationNotes" }, when = function(values) return values.automation ~= 1 end },
    --a role by id, else the scope's first (as MCDMAbilityBlocks.lua's _role).
    Role = function(id, scope)
        for _, role in ipairs(scope.roles) do
            if role.id == id then
                return role
            end
        end
        return scope.roles[1]
    end,
    Tables = function() return {} end,
    UploadOwner = function() return true end,
    Locate = function() return nil end,
    StepName = function() return "step" end,
    RememberSource = function() end,
    --every record is in the one made-up row.
    SourceOf = function() return { tableid = "classes", key = "tactician", path = {} } end,
})

local function readSource(path)
    local f = assert(io.open(path, "rb"))
    local source = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return source
end
for _, path in ipairs({ "DMHub Utils/Block.lua", "DMHub Utils/BlockFormula.lua", "DMHub Utils/BlockBehaviors.lua", "Block Editor/RecordCache.lua", "Draw Steel Core Rules/MCDMTriggerBlocks.lua" }) do
    assert(load(readSource(path), path))()
end

local g_checks = 0
local function Check(condition, what)
    g_checks = g_checks + 1
    if not condition then
        error("FAILED: " .. what, 2)
    end
end

--a step block, so the inner ability's steps open as blocks.
local Damage = { typeName = "FakeDamageBehavior" }
Damage.__index = Damage
--a new step block makes its behaviour with the game type's new{}.
Damage.new = function(fields) return setmetatable(fields, Damage) end
Install(_G, "FakeDamageBehavior", Damage)
Block.RegisterBlock{
    id = "ability.advanced", family = "step", group = "advanced", label = "Advanced",
    sentence = { { slot = "summary" } }, slots = { summary = { kind = "fixed", default = "" } },
    shelf = false, fits = { "step" },
}
Block.RegisterBehaviorBlock{
    id = "t.damage", family = "step", group = "harm", label = "Deal damage",
    sentence = { "Deal ", { slot = "amount" } },
    slots = { amount = { kind = "formula", default = "2" } },
    fits = { "step" },
    claims = { "FakeDamageBehavior" },
    fields = { amount = { field = "roll" } },
}

local host = nil
for _, entry in ipairs(Block.All("host")) do
    if entry.id == "trigger" then
        host = entry
    end
end
Check(host ~= nil, "the trigger host is registered")
--- @cast host BlockHost

-- The event list.
local events = TriggerBlocks.Events()
local byId = {}
for _, event in ipairs(events) do
    byId[event.id] = event
end
Check(byId.damaged ~= nil and byId.damaged.ta == "losehitpoints" and byId.damaged.prt == "takedamage", "a shared event names both kinds' ids")
Check(byId.damaged.symbols ~= nil and byId.damaged.symbols.attacker.type == "creature", "an event carries the engine's symbols")
Check(byId["ta:brandnew"] ~= nil and byId["ta:brandnew"].you == "brand new event", "an engine event the list does not name appears with its own name")
Check(events[1].common == true and not events[#events].common, "the common events come first")
Check(TriggerBlocks.EventFor("prt", "strike").id == "struck", "a power roll trigger's event id finds its entry")
Check(byId.struck.ta == nil and byId.targeted.ta == "targetwithability" and byId.targeted.prt == nil,
    "being targeted and being struck are different events, one per kind")

-- A triggered ability and a power roll trigger read into the same values.
local ta = {
    behavior = "trigger", name = "Parry", guid = "g-ta",
    triggeredAbility = {
        name = "Parry", trigger = "losehitpoints", subject = "selfandallies", subjectRange = "5",
        actionResourceId = "res-trigger", targetType = "attacker", conditionFormula = "HasAttacker",
        behaviors = { setmetatable({ roll = "3" }, Damage) },
    },
}
local prt = {
    behavior = "powertabletrigger", name = "Deflect", guid = "g-prt",
    trigger = "takedamage", targetType = "selforally", range = "5", type = "trigger", targetFilter = "",
    powerRollModifier = { hasCustomTrigger = true, customTrigger = { name = "Deflect", targetType = "self", behaviors = { setmetatable({ roll = "1" }, Damage) } } },
}
local mta = BERecordCache.Open(ta, host)
local mprt = BERecordCache.Open(prt, host)
for _, slot in ipairs({ "event", "who", "range", "action" }) do
    Check(mta.values[slot] == mprt.values[slot], "both kinds read the same " .. slot .. " (" .. tostring(mta.values[slot]) .. ")")
end
Check(mta.values.event == "damaged" and mta.values.who == "selfally" and mta.values.action == "trigger", "the editor's own words for event, who and action")
Check(#mta.blocks == 1 and mta.blocks[1].block == "t.damage" and #mprt.blocks == 1, "the steps open from the inner ability")
Check(next(mta.locked) == nil and next(mprt.locked) == nil, "no header slot is locked")
Check(BERecordCache.SavesUnchanged(mta, ta, host) and BERecordCache.SavesUnchanged(mprt, prt, host), "both save back identical")
Check(BERecordCache.SavesUnchanged(mta, ta, host, true) and BERecordCache.SavesUnchanged(mprt, prt, host, true), "both save back identical when forced")

-- Edits go to each kind's own field.
mta.values.event, mprt.values.event = "rolls", "rolls"
mta.values.who, mprt.values.who = "enemy", "enemy"
mta.values.action, mprt.values.action = "free", "free"
mta.values.range, mprt.values.range = "10", "10"
mta.values.condition, mprt.values.condition = "Enemy", "Enemy"
mta.values.name, mprt.values.name = "Riposte", "Riposte"
local sta = BERecordCache.Save(mta, ta, host)
local sprt = BERecordCache.Save(mprt, prt, host)
local inner = sta.triggeredAbility
Check(inner.trigger == "rollpower" and inner.subject == "enemy" and inner.actionResourceId == "res-free" and inner.subjectRange == "10" and inner.conditionFormula == "Enemy",
    "a triggered ability's edits go into its inner ability")
Check(sta.name == "Riposte" and inner.name == "Riposte", "renaming renames the inner ability that shared the name")
Check(sprt.trigger == "powerroll" and sprt.targetType == "enemy" and sprt.type == "free" and sprt.range == "10" and sprt.targetFilter == "Enemy",
    "a power roll trigger's edits go into the modifier")
Check(sprt.name == "Riposte" and sprt.powerRollModifier.customTrigger.name == "Deflect", "a power roll trigger's follow-up keeps its own name")
Check(ta.triggeredAbility.trigger == "losehitpoints" and prt.trigger == "takedamage", "saving leaves the opened records alone")

-- A value only one kind can say is not written to the other.
mprt = BERecordCache.Open(prt, host)
mprt.values.who = "other"
sprt = BERecordCache.Save(mprt, prt, host)
Check(sprt.targetType == "selforally", "a power roll trigger keeps its who when the new one has no power roll form")

-- Values the editor has no word for are kept as saved.
local odd = Copy(ta)
odd.triggeredAbility.trigger = "hit"
odd.triggeredAbility.actionResourceId = "res-maneuver"
local modd = BERecordCache.Open(odd, host)
Check(modd.values.event == "ta:hit" and modd.values.action == "ta:res-maneuver", "an unknown event or action reads as its saved value")
Check(BERecordCache.SavesUnchanged(modd, odd, host, true), "and saves back as it was")

-- A power roll trigger with no follow-up has no steps and still saves.
local bare = { behavior = "powertabletrigger", name = "Bare", trigger = "strike", targetType = "self", type = "free", powerRollModifier = {} }
local mbare = BERecordCache.Open(bare, host)
Check(#mbare.blocks == 0 and BERecordCache.SavesUnchanged(mbare, bare, host), "a power roll trigger with no follow-up opens with no steps")

-- A follow-up that is switched off is not opened; adding steps switches it on and reuses it.
local switchedOff = Copy(prt)
switchedOff.powerRollModifier.hasCustomTrigger = false
switchedOff.powerRollModifier.hasTriggerBefore = false
switchedOff.powerRollModifier.triggerBefore = { name = "Old", behaviors = { setmetatable({ roll = "9" }, Damage) } }
Check(TriggerBlocks.Inner(switchedOff) == nil and TriggerBlocks.BeforeInner(switchedOff) == nil, "a follow-up that is switched off is not the trigger's")
local moff = BERecordCache.Open(switchedOff, host)
Check(#moff.blocks == 0 and BERecordCache.SavesUnchanged(moff, switchedOff, host), "it opens with no steps and saves back identical")
moff.blocks[1] = Block.Instantiate("t.damage") --[[@as BlockInstance]]
local soff = BERecordCache.Save(moff, switchedOff, host)
Check(soff.powerRollModifier.hasCustomTrigger == true and soff.powerRollModifier.customTrigger.name == "Deflect",
    "adding a step switches the follow-up on and reuses the one that was there")
Check(#soff.powerRollModifier.customTrigger.behaviors == 1 and soff.powerRollModifier.customTrigger.behaviors[1].roll == "2",
    "it holds the new step, not the ones it had while off")
Check(soff.powerRollModifier.hasTriggerBefore == false, "the other follow-up stays off")

-- The kind, cost and keywords, per kind.
local withCost = Copy(prt)
withCost.powerRollModifier.resourceCostType = "cost"
withCost.powerRollModifier.resourceCostAmount = "2"
withCost.powerRollModifier.keywords = { Magic = true }
local tagged = Copy(ta)
tagged.triggeredAbility.keywords = { Strike = true }
local mcost, mtag = BERecordCache.Open(withCost, host), BERecordCache.Open(tagged, host)
Check(mcost.values.kind == "prt" and mtag.values.kind == "ta", "the model says which kind it is")
Check(mcost.values.prtResource == "cost" and mcost.values.prtCost == "2" and mcost.values.resource == nil, "a power roll trigger's cost is read from its power modifier")
Check(mcost.values.keywords[1] == "Magic" and mtag.values.keywords[1] == "Strike", "keywords come from the power modifier or the inner ability")
mcost.values.keywords = { "Magic", "Psionic" }
mcost.values.prtResource = "epic"
local scost = BERecordCache.Save(mcost, withCost, host)
Check(scost.powerRollModifier.keywords.Psionic == true and scost.powerRollModifier.resourceCostType == "epic", "and are written back there")
Check(BERecordCache.SavesUnchanged(BERecordCache.Open(withCost, host), withCost, host, true), "a power roll trigger with a cost saves back identical when forced")

-- A triggered ability's usage limit is kept in step on the modifier.
local limited = Copy(ta)
limited.triggeredAbility.guid = "g-inner"
local mlim = BERecordCache.Open(limited, host)
Check(mlim.values.limit == "none", "an unlimited trigger reads as no limit")
mlim.values.limit = "round"
mlim.values.charges = "1"
local slim = BERecordCache.Save(mlim, limited, host)
local options = slim.triggeredAbility.usageLimitOptions
Check(options.resourceRefreshType == "round" and options.charges == "1" and options.resourceid == "g-ta", "the inner ability's limit counts against the modifier")
Check(slim.resourceRefreshType == "round" and slim.numCharges == "1", "and the modifier's own fields match it")

-- Each header row shows for its own kind.
local rowsShown = { ta = {}, prt = {} }
for _, section in ipairs(host.sections) do
    for _, row in ipairs(section.rows or {}) do
        for kind, model in pairs({ ta = mta, prt = mprt }) do
            if row.when == nil or row.when(model.values) then
                rowsShown[kind][row.id] = true
            end
        end
    end
end
Check(rowsShown.ta.whenother and rowsShown.ta.cond and not rowsShown.ta.condprt and rowsShown.ta.limit == nil, "a triggered ability shows its own rows")
Check(rowsShown.prt.whenprtother and rowsShown.prt.condprt and rowsShown.prt.prtfree and not rowsShown.prt.free, "a power roll trigger shows its own rows")
for _, slotId in ipairs({ "event", "eventYou", "eventPrt", "eventPrtYou", "who", "whoPrt", "action" }) do
    local options = Block.SlotOptions(TriggerBlocks.Slots[slotId], nil)
    Check(#options > 0, slotId .. " has choices")
end
--- Whether a list of choices offers this id.
--- @param options table[]
--- @param id string
--- @return boolean
local function Offers(options, id)
    for _, option in ipairs(options) do
        if option.id == id then
            return true
        end
    end
    return false
end
Check(not Offers(Block.SlotOptions(TriggerBlocks.Slots.event, nil), "ta:retired"), "an event the engine hides is not offered")
Check(Offers(Block.SlotOptions(TriggerBlocks.Slots.event, "ta:retired"), "ta:retired"), "unless it is the saved one")
local prtEvents = Block.SlotOptions(TriggerBlocks.Slots.eventPrt, nil)
Check(#prtEvents == 7, "a power roll trigger offers its 7 events")
local whoPrt = Block.SlotOptions(TriggerBlocks.Slots.whoPrt, nil)
Check(#whoPrt == 5, "and its 5 kinds of who")

-- "Only triggers if" reads the event's own values (BlockFormula.lua parses them).
local scope = TriggerBlocks.ConditionScope("ta", "damaged")
Check(scope.roles[1].id == "subject" and scope.roles[2].id == "you", "a triggered ability's condition is about the triggering creature first, then you")
--- Whether a formula reads as this test, and writes back exactly as it was.
--- @param text string
--- @param testId string
--- @param theScope? BlockTestScope
--- @return boolean
local function ReadsAs(text, testId, theScope)
    local node = Block.ParseFormula(text) --[[@as BlockFormulaNode]]
    local test, values = Block.ReadTest(node, theScope or scope)
    if test == nil or values == nil or test.id ~= testId then
        return false
    end
    --an unchanged test writes back exactly what it read.
    local again = test.write(values, node, theScope or scope)
    return Block.PrintFormula(again) == Block.PrintFormula(node)
end
Check(ReadsAs("HasAttacker", "trigger.value.hasattacker"), "a yes/no value of the event")
Check(ReadsAs("not HasAttacker", "trigger.value.hasattacker"), "a yes/no value with not")
Check(ReadsAs("Damage >= 5", "trigger.number.damage"), "a number value of the event")
Check(ReadsAs("Damage Type is fire", "trigger.text.damagetype") and ReadsAs('Damage Type != "Holy"', "trigger.text.damagetype"), "a text value, bare or quoted, is or not")
Check(ReadsAs('Keywords has "Melee"', "trigger.set.keywords"), "a set value of the event")
Check(ReadsAs("Attacker = Self", "trigger.isyou") and ReadsAs("Self != Subject", "trigger.isyou"), "a creature of the event is you, either way round")
Check(ReadsAs("Distance(Attacker) <= 1", "trigger.distance") and ReadsAs("Subject.Distance(Self) > 3", "trigger.distance"), "a creature's distance from you")
Check(ReadsAs("Friends(Self, Attacker)", "trigger.ally") and ReadsAs("Not Friends(self, Subject)", "trigger.ally"), "a creature is your ally")
local isYouNode = Block.ParseFormula("Attacker = Self") --[[@as BlockFormulaNode]]
local isYou, isYouValues = Block.ReadTest(isYouNode, scope)
--- @cast isYou BlockTest
--- @cast isYouValues table
isYouValues.answer = "no"
Check(Block.PrintFormula(isYou.write(isYouValues, nil, scope)) == "Attacker ~= Self", "changing the answer rewrites only the operator")
local prtScope = TriggerBlocks.ConditionScope("prt", "damaged")
Check(prtScope.roles[1].id == "target" and TriggerBlocks.ConditionScope("prt", "rolls").roles[1].id == "caster",
    "a power roll trigger's triggering creature is the target or the creature rolling, by event")
local youRole = AbilityBlocks.Role("you", prtScope)
Check(youRole.prefixes[3] == "triggerer", "Triggerer is you in a power roll trigger")
Check(ReadsAs("Distance(Caster) <= 5", "trigger.distance", TriggerBlocks.ConditionScope("prt", "rolls")), "a power roll trigger reads its own creatures")
Check(Block.ReadTest(Block.ParseFormula("HasAttacker") --[[@as BlockFormulaNode]], prtScope) == nil, "a power roll trigger has no event values")

-- The card: a Triggered Ability Display beside the trigger, linked by name.
local display = { behavior = "triggerdisplay", name = "Parry", ability = { name = "parry", type = "trigger", trigger = "A creature hits you.", effect = "Halve the damage.", flavor = "", distance = "Self", target = "Self" } }
local carded = Copy(ta)
rawset(_G, "g_testRows", { tactician = { features = { { modifiers = { carded, display } } } } })
Check(BERecordCache.FindPartner(carded, host) == display, "a trigger's card is found beside it by name (any case)")
local mcard = BERecordCache.Open(Copy(carded), host, display)
Check(mcard.values.card == "on" and mcard.values.cardTrigger == "A creature hits you." and mcard.values.cardEffect == "Halve the damage.", "the card's text opens into the model")
Check(BERecordCache.SavesUnchanged(mcard, Copy(carded), host) and BERecordCache.SavesUnchanged(mcard, Copy(carded), host, true), "a trigger and its card save back identical")
mcard.values.cardEffect = "Halve the damage, then shift 1."
mcard.values.name = "Riposte"
local savedCard = BERecordCache.SavePartner(mcard, mcard.partnerSource, host)
Check(savedCard.ability.effect == "Halve the damage, then shift 1." and savedCard.ability.trigger == "A creature hits you.", "an edited line saves into the card, the rest kept")
Check(savedCard.ability.name == "Riposte", "renaming the trigger renames its card, so they stay linked")
--Save renames the trigger before it looks for the card, which still has the old name.
local renamed = Copy(ta)
local oldCard = Copy(display)
rawset(_G, "g_testRows", { tactician = { features = { { modifiers = { renamed, oldCard } } } } })
Check(BERecordCache.FindPartner(renamed, host) == oldCard, "the card is found before the rename")
renamed.name = "Riposte"
renamed.triggeredAbility.name = "Riposte"
Check(BERecordCache.FindPartner(renamed, host) == oldCard, "and still found once the trigger has its new name")
local taker = Copy(ta)
table.insert(g_testRows.tactician.features[1].modifiers, taker)
Check(BERecordCache.FindPartner(renamed, host) == nil, "but not when another trigger now has the old name: the card is that one's")
rawset(_G, "g_testRows", { tactician = { features = { { modifiers = { carded, display } } } } })

-- The card's type and keywords follow the trigger's while they matched.
local synced = BERecordCache.Open(Copy(carded), host, display) --[[@as table]]
Check(synced.values.cardType == "trigger", "the card's type opens into the model")
local before = synced.values.action
synced.values.action = "free"
TriggerBlocks.Fields.action.changed(synced.values, before)
Check(synced.values.cardType == "free", "changing the action changes the card's type with it")
Check(BERecordCache.SavePartner(synced, synced.partnerSource, host).ability.type == "free", "and it is saved into the card")
local ownType = Copy(display)
ownType.ability.type = "passive"
local mown = BERecordCache.Open(Copy(carded), host, ownType) --[[@as table]]
mown.values.action = "free"
TriggerBlocks.Fields.action.changed(mown.values, before)
Check(mown.values.cardType == "passive", "a card type the author set by hand is left alone")
Check(display.ability.effect == "Halve the damage.", "saving leaves the opened card alone")
mcard.values.card = "off"
Check(not BERecordCache.WantsPartner(mcard, host), "turning the card off asks for it to be taken away")
local spec = host.partner
--- @cast spec BlockPartner
spec.remove(carded, display)
Check(#g_testRows.tactician.features[1].modifiers == 1, "taking the card away removes it from beside the trigger")
local made = spec.create(carded)
local list = g_testRows.tactician.features[1].modifiers
Check(made ~= nil and list[2] == made and made.ability.name == "Parry" and made.ability.type == "trigger", "a new card goes right after its trigger, named and typed to match")
local lonely = Copy(prt)
rawset(_G, "g_testRows", { tactician = { modifiers = { lonely } } })
local mlonely = BERecordCache.Open(Copy(lonely), host, BERecordCache.FindPartner(lonely, host))
Check(mlonely.values.card == "off" and BERecordCache.SavesUnchanged(mlonely, Copy(lonely), host), "a trigger with no card opens with the card off and saves back identical")

-- "Change the roll": a power roll trigger's power modifier fields, as blocks.
local rolled = Copy(prt)
rolled.powerRollModifier.damageMultiplier = "half"
rolled.powerRollModifier.modtype = "bane"
rolled.powerRollModifier.changeTarget = true
rolled.powerRollModifier.changeTargetRange = "distance"
rolled.powerRollModifier.changeTargetDistance = 5
rolled.powerRollModifier.changeTargetFilter = "Enemy"
rolled.powerRollModifier.potencymod = "-1"
local mroll = BERecordCache.Open(rolled, host) --[[@as table]]
local kinds = {}
for _, instance in ipairs(mroll.rollChanges) do
    kinds[#kinds + 1] = instance.block
end
Check(table.concat(kinds, " ") == "trigger.roll.damage trigger.roll.mod trigger.roll.potency trigger.roll.target", "the roll changes open as blocks: " .. table.concat(kinds, " "))
Check(BERecordCache.SavesUnchanged(mroll, rolled, host) and BERecordCache.SavesUnchanged(mroll, rolled, host, true), "and save back identical")
table.remove(mroll.rollChanges, 1)
mroll.rollChanges[1].values.modtype = "tier3"
local surge = Block.Instantiate("trigger.roll.surges") --[[@as BlockInstance]]
mroll.rollChanges[#mroll.rollChanges + 1] = surge
local sroll = BERecordCache.Save(mroll, rolled, host)
local prm = sroll.powerRollModifier
Check(prm.damageMultiplier == nil and prm.modtype == "tier3" and prm.surges == "1", "a change taken away is cleared, a changed one rewritten, a new one written")
Check(prm.changeTarget == true and prm.changeTargetRange == "distance" and prm.changeTargetDistance == 5 and prm.changeTargetFilter == "Enemy" and prm.potencymod == "-1", "the rest, and fields no block reads, are kept")

-- "Change the target": where the new target may be is one of three settings, plus a distance.
--- The first roll change of this block in a model.
--- @param model table
--- @param blockId string
--- @return BlockInstance
local function RollChange(model, blockId)
    for _, instance in ipairs(model.rollChanges) do
        if instance.block == blockId then
            return instance
        end
    end
    error("no roll change " .. blockId)
end
local retarget = RollChange(mroll, "trigger.roll.target")
Check(retarget.values.from == "distance" and retarget.values.range == "5", "a saved distance reads as its setting and its number")
local unlimited = Copy(prt)
unlimited.powerRollModifier.changeTarget = true
unlimited.powerRollModifier.changeTargetRange = "ability"
local munl = BERecordCache.Open(unlimited, host) --[[@as table]]
Check(munl.rollChanges[1].values.from == "ability" and munl.rollChanges[1].values.range == "", "the triggering ability's range reads as that setting, with no number")
munl.rollChanges[2] = Block.Instantiate("trigger.roll.surges") --[[@as BlockInstance]]
local sunl = BERecordCache.Save(munl, unlimited, host).powerRollModifier
Check(sunl.changeTargetRange == "ability" and sunl.changeTargetDistance == nil, "and is saved back as written when another change is made")
munl.rollChanges[1].values.from = "distance"
munl.rollChanges[1].values.range = "3"
sunl = BERecordCache.Save(munl, unlimited, host).powerRollModifier
Check(sunl.changeTargetRange == "distance" and sunl.changeTargetDistance == 3, "a distance saves the setting and the number, never the number as the setting")
local fresh = Copy(prt)
local mfresh = BERecordCache.Open(fresh, host) --[[@as table]]
mfresh.rollChanges[1] = Block.Instantiate("trigger.roll.target") --[[@as BlockInstance]]
local sfresh = BERecordCache.Save(mfresh, fresh, host).powerRollModifier
Check(sfresh.changeTarget == true and (sfresh.changeTargetRange or "none") == "none", "a new change-the-target block saves a setting the engine knows")
local targetBlock = Block.GetBlock("trigger.roll.target") --[[@as BlockDecl]]
local typed = { block = "trigger.roll.target", values = { from = "none", range = "4" } }
targetBlock.changed(typed, "range")
Check(typed.values.from == "distance", "typing a number of squares picks the distance setting")
typed.values.from = "ability"
targetBlock.changed(typed, "from")
Check(typed.values.range == "", "choosing another setting clears the number")
local wordy = BERecordCache.Open(Copy(unlimited), host) --[[@as table]]
wordy.rollChanges[1].values.from = "distance"
wordy.rollChanges[1].values.range = "Victories"
local said = false
for _, check in ipairs(host.checks(wordy)) do
    said = said or string.find(check.text, "must be a number", 1, true) ~= nil
end
Check(said, "a distance that is not a number is named by the checks")
--the power modifier holds one of each change, so a second copy is named, not dropped quietly.
local twice = BERecordCache.Open(Copy(prt), host) --[[@as table]]
twice.rollChanges[#twice.rollChanges + 1] = Block.Instantiate("trigger.roll.surges") --[[@as BlockInstance]]
twice.rollChanges[#twice.rollChanges + 1] = Block.Instantiate("trigger.roll.surges") --[[@as BlockInstance]]
local warned = 0
for _, check in ipairs(host.checks(twice)) do
    if string.find(check.text, "\"Add surges\" is placed more than once", 1, true) ~= nil then
        warned = warned + 1
    end
end
Check(warned == 1, "a roll change placed twice is named once by the checks")

-- "Change the potency": the engine's five settings, or a formula of the author's.
local function Potency(setting, formula)
    local record = Copy(prt)
    record.powerRollModifier.potencymod = setting
    record.powerRollModifier.customPotency = formula
    return record
end
Check(#(BERecordCache.Open(Potency("none"), host) --[[@as table]]).rollChanges == 0, "a potency of \"none\" is no change to the roll")
local custom = Potency("custom", "Victories")
local mcustom = BERecordCache.Open(custom, host) --[[@as table]]
local potency = RollChange(mcustom, "trigger.roll.potency")
Check(potency.values.amount == "Victories", "a custom potency reads as its formula, not the word custom")
Check(BERecordCache.SavesUnchanged(mcustom, custom, host) and BERecordCache.SavesUnchanged(mcustom, custom, host, true), "and saves back identical")
potency.values.amount = "+2"
local spot = BERecordCache.Save(mcustom, custom, host).powerRollModifier
Check(spot.potencymod == "2", "one of the engine's amounts saves as that setting")
potency.values.amount = "3"
spot = BERecordCache.Save(mcustom, custom, host).powerRollModifier
Check(spot.potencymod == "custom" and spot.customPotency == "3", "any other amount saves as a custom formula")
local mta2 = BERecordCache.Open(Copy(ta), host) --[[@as table]]
Check(#mta2.rollChanges == 0, "a triggered ability has no roll changes")
mta2.rollChanges[1] = Block.Instantiate("trigger.roll.damage") --[[@as BlockInstance]]
--a triggered ability holds roll changes only while it is being switched from a power roll
--trigger: Checks names them among what Save drops.
mta2.savedValues = { kind = "prt" }
mta2.values.kind = "ta"
local checks = host.checks(mta2)
Check(checks[1] ~= nil and checks[1].severity == "warning" and string.find(checks[1].text, "Saving drops", 1, true) ~= nil,
    "a roll change on a triggered ability is named among what Save drops")

-- "Quick start" on a blank trigger: each kind offers its own starters.
--a stand-in for the damage step a starter adds (the real one needs the engine).
Block.RegisterBlock{
    id = "ability.damage", family = "step", group = "harm", label = "Deal damage",
    sentence = { "Deal ", { slot = "amount" } }, slots = { amount = { kind = "formula", default = "2" } }, fits = { "step" },
}
local templates = host.templates
--- @cast templates BlockTemplates
local function Starter(text)
    for _, item in ipairs(templates.items) do
        if item.text == text then
            return item
        end
    end
    error("no starter " .. text)
end
local blankTa = { behavior = "trigger", name = "New Trigger", guid = "g-new", triggeredAbility = { name = "New Trigger", behaviors = {} } }
local blankPrt = { behavior = "powertabletrigger", name = "New Roll Trigger", guid = "g-new2", trigger = "takedamage", targetType = "self", type = "trigger", powerRollModifier = { modtype = "none", keywords = {} } }
local mBlankTa = BERecordCache.Open(blankTa, host) --[[@as table]]
local mBlankPrt = BERecordCache.Open(blankPrt, host) --[[@as table]]
Check(templates.blank(mBlankTa) and templates.blank(mBlankPrt) and not templates.blank(mta), "a trigger with nothing to do yet is blank; one with steps is not")
Check(Starter("Strike back when hit").when(mBlankTa.values) and not Starter("Strike back when hit").when(mBlankPrt.values), "a triggered ability's starters are not offered on a power roll trigger")
Check(Starter("Halve the damage").when(mBlankPrt.values) and not Starter("Halve the damage").when(mBlankTa.values), "and the other way round")
Starter("Strike back when hit").apply(mBlankTa)
local sBlankTa = BERecordCache.Save(mBlankTa, blankTa, host).triggeredAbility
Check((sBlankTa.trigger or "losehitpoints") == "losehitpoints" and (sBlankTa.subject or "self") == "self" and sBlankTa.targetType == "attacker" and sBlankTa.conditionFormula == "HasAttacker" and sBlankTa.actionResourceId == "res-trigger",
    "a triggered ability's starter fills its event, who, action, condition and who its steps affect")
Starter("Halve the damage").apply(mBlankPrt)
local sBlankPrt = BERecordCache.Save(mBlankPrt, blankPrt, host)
Check(sBlankPrt.powerRollModifier.damageMultiplier == "half" and sBlankPrt.targetType == "selforally" and sBlankPrt.range == "1" and sBlankPrt.trigger == "takedamage",
    "a power roll trigger's starter fills its event, who, range and its roll change")
Check(not templates.blank(mBlankPrt), "after a starter the trigger is no longer blank")
Starter("Give an enemy's strike a bane").apply(mBlankPrt)
local sBane = BERecordCache.Save(mBlankPrt, blankPrt, host)
Check(sBane.trigger == "strike" and sBane.powerRollModifier.modtype == "bane" and sBane.powerRollModifier.damageMultiplier == nil, "another starter replaces the first")

-- Slots that show one field in different rows move together.
local mirrored = { who = "self", whoPrt = "self" }
mirrored.whoPrt = "enemy"
TriggerBlocks.Fields.whoPrt.changed(mirrored, "self")
Check(mirrored.who == "enemy", "changing a power roll trigger's who changes the slot the rows read")
Check(mBlankPrt.values.whoPrt == mBlankPrt.values.who, "a starter sets every slot that shows the same field")

-- "It asks the player first / happens automatically" (mandatory).
local optional = Copy(ta)
optional.triggeredAbility.mandatory = false
local mopt = BERecordCache.Open(optional, host) --[[@as table]]
Check(mopt.values.askFirst == "ask" and mta.values.askFirst == "auto", "a trigger that prompts reads as asking first; an unset one as automatic")
Check(BERecordCache.SavesUnchanged(mopt, optional, host, true), "and saves back identical when forced")
mopt.values.askFirst = "auto"
Check(BERecordCache.Save(mopt, optional, host).triggeredAbility.mandatory == true, "choosing automatic saves mandatory true")
local remote = Copy(ta)
remote.triggeredAbility.mandatory = "prompt_remote"
local mrem = BERecordCache.Open(remote, host) --[[@as table]]
Check(mrem.values.askFirst == "prompt_remote" and BERecordCache.SavesUnchanged(mrem, remote, host, true), "another setting is kept as it is")
Check(mcost.values.askFirst == nil, "a power roll trigger has no ask-first setting")

-- "This is [an ability | a triggered ability]": converting a modifier.
local ks = Block.KindSwitch()
--- @cast ks BlockKindSwitch
local abilityMod = { behavior = "activated", name = "Ability", guid = "g-mod", activatedAbility = {
    guid = "g-abil", name = "Riposte", categorization = "Signature Ability", actionResourceId = "res-maneuver", targetType = "target", range = 5,
    targetFilter = "Enemy", keywords = { Strike = true }, behaviors = { { roll = "3" } },
    usageLimitOptions = { resourceRefreshType = "round", charges = "1", resourceid = "g-abil" } } }
Check(ks.kindOf(abilityMod) == "ability" and ks.kindOf(ta) == "triggered", "a modifier's kind is read from its type")
local stash = {}
local asTrigger = ks.convert(Copy(abilityMod), "triggered", stash, abilityMod)
local inner = asTrigger.triggeredAbility
Check(asTrigger.behavior == "trigger" and asTrigger.activatedAbility == nil and asTrigger.guid == "g-mod" and inner.guid == "g-abil",
    "an ability becomes a trigger modifier, keeping both guids")
Check(inner.range == 5 and inner.targetFilter == "Enemy" and inner.keywords.Strike and #inner.behaviors == 1 and inner.trigger == "losehitpoints",
    "it keeps distance, targets, its filter, keywords and steps")
Check(inner.categorization == nil and inner.mandatory == false, "its category goes (a trigger's is always Triggered Ability) and it asks the player first")
Check(asTrigger.resourceRefreshType == "round" and asTrigger.numCharges == "1", "its usage limit is copied to the modifier's own fields")
Check(inner.actionResourceId == nil, "the ability's action (a maneuver) is not carried: a new trigger starts on no action")
inner.trigger = "beginturn"
inner.actionResourceId = "res-free"
inner.targetType = "attacker"
local back = ks.convert(Copy(asTrigger), "ability", stash, abilityMod)
local again = back.activatedAbility
Check(back.behavior == "activated" and again.trigger == nil and again.mandatory == nil and again.targetType == "target",
    "back to an ability: the trigger's own parts go, and a trigger-only target becomes creatures you target")
Check(again.categorization == "Signature Ability", "and it gets back the category it had this session")
Check(again._tmp_isNewAbility == false, "and it is not taken for a brand new ability (no template picker)")
Check(again.actionResourceId == "res-maneuver", "and the action it had as an ability")
local forward = ks.convert(Copy(back), "triggered", stash, abilityMod)
Check(forward.triggeredAbility.trigger == "beginturn" and forward.triggeredAbility.targetType == "attacker",
    "switching to a trigger again restores what it dropped")
Check(forward.triggeredAbility.actionResourceId == "res-free", "including the action it had as a trigger")
local plain = ks.convert(Copy(ta), "ability", {}, ta)
Check(plain.activatedAbility.categorization == "Ability", "a trigger that was never an ability becomes a plain Ability")
Check(plain.activatedAbility.actionResourceId == rawget(ta.triggeredAbility, "actionResourceId"), "and keeps its triggered action (used by hand)")
Check(ks.recordFor(asTrigger, "triggered") == asTrigger and ks.recordFor(abilityMod, "ability") == abilityMod.activatedAbility, "each kind's host edits its own record")

-- Switching a triggered ability to a power roll trigger: its steps become the follow-up,
-- without the cost, action and usage limit the trigger itself now holds.
local costly = Copy(ta)
costly.resourceRefreshType = "round"
costly.triggeredAbility.usageLimitOptions = { resourceRefreshType = "round", charges = "1" }
costly.triggeredAbility.resourceCost = "res-heroic"
costly.triggeredAbility.resourceNumber = "2"
TriggerBlocks.ConvertTiming(costly, "prt")
local followUp = costly.powerRollModifier.customTrigger
Check(costly.behavior == "powertabletrigger" and costly.triggeredAbility == nil and costly.powerRollModifier.hasCustomTrigger == true and #followUp.behaviors == 1,
    "a triggered ability's steps become a switched-on follow-up")
Check(followUp.usageLimitOptions == nil and followUp.resourceCost == nil and followUp.resourceNumber == nil and followUp.actionResourceId == nil and costly.resourceRefreshType == nil,
    "the follow-up keeps no usage limit, cost or action of its own")
local unticked = Copy(prt)
unticked.powerRollModifier.hasCustomTrigger = false
TriggerBlocks.ConvertTiming(unticked, "ta")
Check(unticked.behavior == "trigger" and #(unticked.triggeredAbility.behaviors or {}) == 0, "a switched-off follow-up's steps do not become the triggered ability's")

-- A timing switch that would leave the trigger with nothing to do says so before Save.
local function SaysNothing(lines)
    for _, line in ipairs(lines) do
        if string.find(line, "it does nothing", 1, true) ~= nil then
            return true
        end
    end
    return false
end
local toAfter = { values = { kind = "ta" }, savedValues = { kind = "prt" }, blocks = {}, rollChanges = { { block = "trigger.roll.damage" } } }
Check(SaysNothing(TriggerBlocks.TimingWarnings(toAfter)), "after the event with no steps: it says the trigger will do nothing")
toAfter.blocks = { { block = "t.damage" } }
Check(not SaysNothing(TriggerBlocks.TimingWarnings(toAfter)), "a step in When it's used: no such warning")
local toDuring = { values = { kind = "prt" }, savedValues = { kind = "ta" }, blocks = {}, rollChanges = {} }
Check(SaysNothing(TriggerBlocks.TimingWarnings(toDuring)), "during the roll with no roll change or step: it says so too")
toDuring.rollChanges = { { block = "trigger.roll.damage" } }
Check(not SaysNothing(TriggerBlocks.TimingWarnings(toDuring)), "a roll change: no such warning")

-- "Who it affects" on a power roll trigger with no live follow-up: the row shows what the
-- first steps will get, and a choice made before the first block reaches the follow-up.
local dormant = Copy(prt)
dormant.powerRollModifier.hasCustomTrigger = false
dormant.powerRollModifier.customTrigger.targetType = "abilitytarget"
Check(TriggerBlocks.Fields.affects.read(dormant) == "abilitytarget", "an unticked follow-up's target shows, since its steps would reuse it")
local noFollowUp = Copy(prt)
noFollowUp.powerRollModifier = { modtype = "none", keywords = {} }
Check(TriggerBlocks.Fields.affects.read(noFollowUp) == "self", "with no follow-up at all it reads as you")
TriggerBlocks.Fields.affects.write(dormant, "self", "abilitytarget")
Check(dormant.powerRollModifier.customTrigger.targetType == "abilitytarget", "choosing who it affects does not touch a switched-off follow-up by itself")
local revived = host.stepsCreate(dormant)
Check(revived ~= nil and dormant.powerRollModifier.hasCustomTrigger == true and revived.targetType == "self",
    "the first block switches the follow-up on with the target the author chose")

Check(#g_errors == 0, "no errors reported: " .. table.concat(g_errors, "; "))
print("block_trigger_test: " .. g_checks .. " checks passed")
