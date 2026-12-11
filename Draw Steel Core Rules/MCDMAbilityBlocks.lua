local mod = dmhub.GetModLoading()

--[[
    The ability host for the Block Editor (the "Simple" ability editor): how an
    ActivatedAbility opens as a page of blocks and saves back. Declared beside
    the ability rules: the editor UI reads this and knows nothing about abilities.

    Each header slot has a field codec (read, write, touches). A writer leaves
    the record alone when the value equals the one opened, so the saved
    spelling (a number stored as a string, "none" versus nothing) survives.
    Steps no block reads yet open as Advanced blocks and save back untouched.
]]

--The Draw Steel characteristics as Block stats, read from the game's own
--attribute list when the editor gathers its registries (they replace the stubs).
Block.RegisterSource{
    id = "ds.characteristics",
    kind = "stat",
    gather = function()
        local result = {}
        for i, attrid in ipairs(creature.attributeIds or {}) do
            local info = (creature.attributesInfo or {})[attrid]
            if info ~= nil then
                result[#result + 1] = { id = attrid, words = info.description, kind = "characteristic", order = i * 10 }
            end
        end
        return result
    end,
}

--The shared blocks and groups avoid Draw Steel terms; these put them back.
local DS_WHO = DSBlockWords.formulaWho
--- How a requirement checked per target reads its names, shown beside its formula.
local TARGET_TEST_WHO = "Checked once for each target: a plain name (Winded, Size) is that target's, Caster.Might is yours."
Block.RegisterGroup{ id = "potency", text = "Potency", color = "#2c7391", glyph = "magnifying-glass-bold", order = 150, desc = "Potency checks." }
Block.Reword("group", "rolls", { desc = "Power roll, edges and banes, change the roll." })
Block.Reword("group", "help", { desc = "Heal, end effects, temporary Stamina." })
Block.Reword("group", "resources", { desc = "Resources, gains, kits, reminders." })
Block.Reword("block", "ability.heal", {
    desc = "The target regains Stamina.",
    search = "stamina regain recover restore healing",
    slots = { amount = { names = { "Recovery Value", "Cast.Damage Dealt" }, help = "How much Stamina each target regains.", who = DS_WHO } },
})
Block.Reword("block", "ability.resource", {
    desc = "Gain or spend Heroic Resource, Malice, surges, Recoveries...",
    search = "cost pay lose refund victories",
    slots = { quantity = { who = DS_WHO } },
})
Block.Reword("block", "ability.invokenamed", { desc = "Use an existing ability as part of this one, such as a free strike." })
Block.Reword("block", "ability.invokestandard", { desc = "Use a standard ability as part of this one, such as Shift or Spend a Recovery." })

--- The resources of a grouping, as slot options, by name.
--- @param keep fun(resource: CharacterResource): boolean
--- @param none {id: string, text: string}
--- @return {id: string, text: string}[]
local function ResourceOptions(keep, none)
    local result = {}
    for id, resource in unhidden_pairs(dmhub.GetTable(CharacterResource.tableName) or {}) do
        local ok, kept = pcall(keep, resource)
        if ok and kept then
            result[#result + 1] = { id = id, text = tostring(resource.name) }
        end
    end
    table.sort(result, function(first, second) return first.text < second.text end)
    table.insert(result, 1, none)
    return result
end

--- The grouping a resource is filed under ("Actions", "Hidden", ...): its own,
--- or the one every resource has until it is given another.
--- @param resource CharacterResource
--- @return string|nil
local function Grouping(resource)
    return Block.FieldValue(resource, "grouping")
end

--- A record's game type name, or nil when it has none.
--- @param record any
--- @return string|nil
local function TypeNameOf(record)
    local typeName = nil
    if type(record) == "table" or type(record) == "userdata" then
        --a game-typed record raises on a field it does not have.
        pcall(function() typeName = record.typeName end)
    end
    return typeName
end

--- Sets a field unless the value equals the one opened, keeping the saved form
--- when only its type differs (a range saved as the string "10").
--- @param record table
--- @param fieldName string
--- @param value any
--- @param original any
local function Set(record, fieldName, value, original)
    if value == original then
        return
    end
    local saved = rawget(record, fieldName)
    if saved ~= nil and value ~= nil and tostring(saved) == tostring(value) then
        return
    end
    --nothing saved and the value is the type's default: leave it unsaved.
    if saved == nil and value == Block.FieldValue(record, fieldName) then
        return
    end
    if type(saved) == "number" and tonumber(value) ~= nil then
        value = tonumber(value)
    end
    record[fieldName] = value
end

--- A field codec that reads and writes one record field as it is.
--- @param fieldName string
--- @param default any what the field reads as when neither the record nor its type has a value
--- @return BlockField
local function PlainField(fieldName, default)
    return {
        touches = { fieldName },
        read = function(record)
            local value = Block.FieldValue(record, fieldName)
            if value == nil then
                return default
            end
            return value
        end,
        write = function(record, value, original)
            Set(record, fieldName, value, original)
        end,
    }
end

--- The distance kinds and how each reads from the targeting fields.
local DISTANCES = {
    { id = "self", text = "Self" },
    { id = "melee", text = "Melee" },
    { id = "ranged", text = "Ranged" },
    { id = "burst", text = "Burst" },
    { id = "cube", text = "Cube" },
    { id = "line", text = "Line" },
    { id = "space", text = "A space" },
    { id = "map", text = "Anywhere on the map" },
}

--the range a melee ability gets when it is made ranged (the most common in the book).
local RANGED_DEFAULT = 10

local TARGET_TYPE_FOR = {
    self = "self", melee = "target", ranged = "target", burst = "all",
    cube = "cube", line = "line", space = "emptyspace", map = "map",
}

--- @param record table
--- @return string
local function ReadDistance(record)
    local targetType = Block.FieldValue(record, "targetType") or "self"
    if targetType == "target" then
        --the Melee / Ranged keyword decides, as the game's own card does
        --("Melee 2" is a melee ability with reach); the range only when neither is set.
        local keywords = Block.FieldValue(record, "keywords")
        if type(keywords) == "table" then
            if keywords["Ranged"] and not keywords["Melee"] then
                return "ranged"
            elseif keywords["Melee"] and not keywords["Ranged"] then
                return "melee"
            end
        end
        return tonumber(Block.FieldValue(record, "range")) == 1 and "melee" or "ranged"
    elseif targetType == "all" then
        return "burst"
    elseif targetType == "emptyspace" or targetType == "anyspace" or targetType == "emptyspacefriend" then
        return "space"
    end
    --a targeting the menu has no word for (a sphere, a cone, self or an ally)
    --reads as it is saved; its writer refuses it, so the slot is shown but locked.
    return targetType
end

local TARGETS = {
    { id = "creature", text = "creature" },
    { id = "enemy", text = "enemy" },
    { id = "ally", text = "ally" },
    { id = "creatureorobject", text = "creature or object" },
    { id = "object", text = "object" },
}

--a target choice's words by its id ("creature or object"), for the card.
local TARGET_WORDS = {}
for _, option in ipairs(TARGETS) do
    TARGET_WORDS[option.id] = option.text
end

--- The header slots, shared by the rows and the card.
local SLOTS = {
    name = { kind = "text", default = "" },
    category = {
        kind = "choice",
        default = "Ability",
        options = {
            { id = "Signature Ability", text = "signature ability" },
            { id = "Heroic Ability", text = "heroic ability" },
            { id = "Ability", text = "ability" },
            { id = "Trigger", text = "triggered ability" },
            { id = "Basic Attack", text = "basic attack" },
            { id = "Move", text = "move" },
            { id = "Skill", text = "skill" },
            { id = "Common Ability", text = "common ability" },
        },
    },
    action = {
        kind = "choice",
        default = "none",
        options = function()
            return ResourceOptions(function(resource) return Grouping(resource) == "Actions" end, { id = "none", text = "no action" })
        end,
    },
    cost = { kind = "number", default = 0 },
    --how much of the ability the app runs (the card's automation chip); the game's own levels.
    automation = {
        kind = "choice",
        default = 1,
        options = {
            { id = 4, text = "fully automated" },
            { id = 3, text = "mostly automated" },
            { id = 2, text = "partly automated" },
            { id = 1, text = "not automated" },
            { id = 0, text = "narrative only (no automation)" },
        },
    },
    resource = {
        kind = "choice",
        default = "none",
        options = function()
            return ResourceOptions(function(resource)
                local grouping = Grouping(resource)
                return grouping ~= "Actions" and grouping ~= "Hidden"
            end, { id = "none", text = "nothing" })
        end,
    },
    keywords = {
        kind = "many",
        default = {},
        options = function()
            local result = {}
            for keyword, _ in pairs(GameSystem.abilityKeywords or {}) do
                result[#result + 1] = { id = keyword, text = keyword }
            end
            table.sort(result, function(first, second) return first.text < second.text end)
            return result
        end,
    },
    flavor = { kind = "text", default = "", long = true },
    --the bold word before the effect on the card: one of the book's labels, or the author's own.
    effectLabel = {
        kind = "choice",
        default = "Effect",
        options = {
            { id = "Effect", text = "Effect" },
            { id = "Special", text = "Special" },
            { id = "Persistent", text = "Persistent" },
            { id = "Trigger", text = "Trigger" },
            { id = "Spend", text = "Spend" },
        },
        typed = {
            text = "Other...",
            start = "",
            accept = function(text)
                text = trim(string.gsub(tostring(text), ":%s*$", ""))
                return text ~= "" and text or nil
            end,
        },
    },
    distance = { kind = "choice", default = "self", options = DISTANCES },
    range = { kind = "formula", style = "formula", default = 1, options = {} },
    count = { kind = "formula", style = "formula", default = 1, options = {} },
    target = { kind = "choice", default = "creature", options = TARGETS },
    targetsAre = {
        kind = "choice",
        default = "together",
        options = {
            { id = "together", text = "all picked together" },
            { id = "sequential", text = "picked one at a time, moving between them" },
        },
    },
    limit = {
        kind = "choice",
        default = "none",
        --the game's own periods (Draw Steel registers them in MCDMRules.lua), worded
        --for "and has no limit" / "and can only be used once per encounter".
        options = function()
            local words = { none = "no limit", never = "until it is refreshed by hand", unbounded = "with no set period", global = "across the whole game" }
            local result = {}
            for _, option in ipairs(CharacterResource.usageLimitOptions or {}) do
                result[#result + 1] = { id = option.id, text = words[option.id] or string.lower(option.text or option.id) }
            end
            return result
        end,
    },
    --how many uses per period, in words ("once", "twice"); any formula can be typed.
    charges = {
        kind = "formula",
        default = "1",
        options = {
            { id = "1", text = "once" },
            { id = "2", text = "twice" },
            { id = "3", text = "three times" },
            { id = "4", text = "four times" },
            { id = "5", text = "five times" },
        },
    },
    filter = { kind = "testFormula", style = "formula", who = TARGET_TEST_WHO, default = "", empty = "+ requirement" },
}

--- The record's own fields, by the header slot that shows them.
--- @type table<string, BlockField>
local FIELDS = {
    name = PlainField("name", ""),
    category = PlainField("categorization", "Ability"),
    action = PlainField("actionResourceId", "none"),
    cost = PlainField("resourceNumber", 0),
    resource = PlainField("resourceCost", "none"),
    flavor = PlainField("flavor", ""),
    --unset reads as "not automated", as the game's card does.
    automation = PlainField("implementation", 1),
    --what does and doesn't work yet, shown with the card's automation level.
    automationNotes = PlainField("implementationDetails", ""),
    effect = PlainField("description", ""),
    effectLabel = PlainField("effectLabel", "Effect"),
    --the card's own wording for distance and target, typed over on the card ("" uses the generated words).
    rangeText = PlainField("rangeTextOverride", ""),
    targetText = PlainField("targetTextOverride", ""),
    range = PlainField("range", 1),
    count = PlainField("numTargets", 1),
    --the card's own wording for its other lines (category, keywords, action, power roll, tiers),
    --typed over on the card. Display only: the blocks and the game never read it.
    cardText = {
        touches = { "cardText" },
        read = function(record)
            local result = {}
            for key, text in pairs(rawget(record, "cardText") or {}) do
                result[key] = text
            end
            return result
        end,
        write = function(record, value, original)
            if type(original) == "table" and dmhub.DeepEqual(value or {}, original) then
                return
            end
            local map = nil
            for key, text in pairs(value or {}) do
                if type(text) == "string" and string.find(text, "%S") ~= nil then
                    map = map or {}
                    map[key] = text
                end
            end
            record.cardText = map
        end,
    },
    keywords = {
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
            if type(original) == "table" and dmhub.DeepEqual(value or {}, original) then
                return
            end
            local map = {}
            for _, keyword in ipairs(value or {}) do
                map[keyword] = true
            end
            record.keywords = map
        end,
    },
    distance = {
        --melee and ranged differ only by range (1 is melee), so the range slot
        --is changed with the distance and saved by its own writer.
        touches = { "targetType" },
        read = ReadDistance,
        write = function(record, value, original)
            if value == original then
                return
            end
            local targetType = TARGET_TYPE_FOR[value]
            if targetType == nil then
                error("the editor has no word for the distance '" .. tostring(value) .. "'")
            end
            if Block.FieldValue(record, "targetType") ~= targetType then
                record.targetType = targetType
            end
        end,
        changed = function(values, previous)
            local range = tonumber(values.range)
            if values.distance == "melee" and previous ~= "melee" then
                values.range = 1
            elseif values.distance == "ranged" and (range == nil or range <= 1) then
                values.range = RANGED_DEFAULT
            end
            --switching melee and ranged swaps that keyword too, so the card agrees. An
            --ability with both keywords (used either way) keeps them as they are.
            local swaps = { melee = "Ranged", ranged = "Melee" }
            local from = swaps[values.distance]
            local hasBoth = false
            if type(values.keywords) == "table" then
                local present = {}
                for _, keyword in ipairs(values.keywords) do
                    present[keyword] = true
                end
                hasBoth = present["Melee"] == true and present["Ranged"] == true
            end
            if from ~= nil and not hasBoth and type(values.keywords) == "table" then
                local keywords = {}
                for _, keyword in ipairs(values.keywords) do
                    if keyword == from then
                        keyword = values.distance == "melee" and "Melee" or "Ranged"
                    end
                    keywords[#keywords + 1] = keyword
                end
                values.keywords = keywords
            end
        end,
    },
    target = {
        --objects are saved the way the old editor saves them: objectTarget lets objects
        --be targeted, and an allegiance of "none" leaves creatures out.
        touches = { "targetAllegiance", "objectTarget" },
        read = function(record)
            local allegiance = Block.FieldValue(record, "targetAllegiance")
            if allegiance == "ally" or allegiance == "enemy" then
                return allegiance
            end
            if Block.FieldValue(record, "objectTarget") == true then
                return allegiance == "none" and "object" or "creatureorobject"
            end
            return "creature"
        end,
        write = function(record, value, original)
            if value == original then
                return
            end
            local saved = Block.FieldValue(record, "targetAllegiance")
            local objects = value == "object" or value == "creatureorobject"
            if objects or Block.FieldValue(record, "objectTarget") == true then
                record.objectTarget = objects
            end
            if value == "object" then
                record.targetAllegiance = "none"
            elseif value == "creature" or value == "creatureorobject" then
                --any creature: keep whatever "no side" form is saved (false, nil, ...).
                if saved == "ally" or saved == "enemy" or saved == "none" then
                    record.targetAllegiance = nil
                end
            elseif saved ~= value then
                record.targetAllegiance = value
            end
        end,
    },
}

--- The ability's usage limit as saved, or the type's default ("none").
--- @param record table
--- @return table
local function LimitOptions(record)
    local options = nil
    --the ability's own reading; a trigger's record is not an ability and has no such method.
    pcall(function() options = record:GetUsageLimitOptions() end)
    if type(options) ~= "table" then
        options = Block.FieldValue(record, "usageLimitOptions")
    end
    if type(options) ~= "table" then
        --some imports saved a string here; the game treats it as no limit.
        return { resourceRefreshType = "none", charges = "0", resourceid = "none" }
    end
    return options
end

--- Writes one part of the usage limit, keeping the rest as saved. A new limit
--- gets its own counter (the ability's guid) unless it already shares one.
--- @param record table
--- @param key string "resourceRefreshType" or "charges"
--- @param value any
local function WriteLimit(record, key, value)
    local saved = rawget(record, "usageLimitOptions")
    local options = type(saved) == "table" and DeepCopy(saved) or DeepCopy(LimitOptions(record))
    options[key] = value
    if options.resourceRefreshType ~= "none" then
        if options.charges == nil or tostring(options.charges) == "0" then
            options.charges = "1"
        end
        if options.resourceid == nil or options.resourceid == "none" then
            options.resourceid = rawget(record, "guid") or dmhub.GenerateGuid()
        end
    end
    record.usageLimitOptions = options
end

--what a filter saved as a table of formulas reads as: shown, never written (the slot locks).
local TABLE_FILTER = "(a formula table: edit it in the Advanced editor)"

FIELDS.filter = {
    touches = { "targetFilter" },
    read = function(record)
        local filter = Block.FieldValue(record, "targetFilter")
        if type(filter) == "table" then
            return TABLE_FILTER
        end
        return filter ~= nil and tostring(filter) or ""
    end,
    write = function(record, value, original)
        if type(rawget(record, "targetFilter")) == "table" then
            error("a target filter saved as a table cannot be written as text")
        end
        if value == original then
            return
        end
        local saved = tostring(Block.FieldValue(record, "targetFilter") or "")
        value = tostring(value or "")
        --a test that means the same keeps its saved spelling ("enemy", "Enemy").
        if Block.SameFormula(saved, value) then
            return
        end
        record.targetFilter = value
    end,
}

FIELDS.targetsAre = {
    touches = { "sequentialTargeting" },
    read = function(record)
        return Block.FieldValue(record, "sequentialTargeting") == true and "sequential" or "together"
    end,
    write = function(record, value)
        if value == "sequential" then
            record.sequentialTargeting = true
        else
            --"together" is the game's default: leave it unsaved.
            record.sequentialTargeting = nil
        end
    end,
}

FIELDS.limit = {
    touches = { "usageLimitOptions" },
    read = function(record)
        local refresh = tostring(LimitOptions(record).resourceRefreshType or "none")
        --"victory:3" (after 3 Victories) is the victory period with a count.
        return (string.match(refresh, "^([^:]+)")) or "none"
    end,
    write = function(record, value)
        WriteLimit(record, "resourceRefreshType", value)
    end,
    changed = function(values, previous)
        --a new limit starts at one use, as the Advanced editor's does.
        if values.limit ~= "none" and (values.charges == nil or tostring(values.charges) == "0") then
            values.charges = "1"
        elseif values.limit == "none" then
            --no limit, no use count: an ability that never had a limit saves without one.
            values.charges = "0"
        end
    end,
}

FIELDS.charges = {
    touches = { "usageLimitOptions" },
    read = function(record)
        local charges = LimitOptions(record).charges
        return charges ~= nil and tostring(charges) or "0"
    end,
    write = function(record, value)
        WriteLimit(record, "charges", tostring(value))
    end,
}

--- The text of a header value, as its row shows it.
--- @param model table
--- @param slotId string
--- @return string
local function Text(model, slotId)
    local value = (model.values or {})[slotId]
    return Block.SlotText({ id = "ability", family = "header", group = "header", label = "", sentence = {}, slots = SLOTS }, slotId, value)
end

local NUMBER_WORDS = { "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten" }
local TARGET_PLURALS = { creature = "creatures", enemy = "enemies", ally = "allies", creatureorobject = "creatures or objects", object = "objects" }
--the distances whose targets are everyone in an area ("Each enemy in the area").
local AREA_DISTANCES = { burst = true, cube = true, line = true }

--- Whether the author changed any of these header slots since the record opened.
--- @param model table
--- @param slotIds string[]
--- @return boolean
local function SlotsChanged(model, slotIds)
    local values, opened = model.values or {}, model.openValues or {}
    for _, slotId in ipairs(slotIds) do
        if Block.ValueSignature(values[slotId]) ~= Block.ValueSignature(opened[slotId]) then
            return true
        end
    end
    return false
end

--- The card's distance as the book prints it: the saved wording while the
--- distance is as opened (the saved book wording wins), otherwise
--- "Self", "Melee 1", "Ranged 10", "3 burst".
--- @param model table
--- @param record table|nil
--- @return string
local function CardDistance(model, record)
    local saved = record ~= nil and rawget(record, "rangeTextOverride") or nil
    if type(saved) == "string" and string.find(saved, "%S") ~= nil and not SlotsChanged(model, { "distance", "range" }) then
        return saved
    end
    local values = model.values or {}
    local distance = values.distance
    local range = tostring(values.range or "")
    if distance == "self" then
        return "Self"
    elseif distance == "map" then
        return "Anywhere on the map"
    elseif distance == "cube" then
        --as the game's card reads: the cube's size, then how far away it can be placed.
        return string.format("%s cube within %s", tostring(Block.FieldValue(record or {}, "radius") or 1), range)
    elseif distance == "line" then
        local within = tonumber(Block.FieldValue(record or {}, "lineDistance")) or 1
        return string.format("%s x %s line within %d square%s", range, tostring(Block.FieldValue(record or {}, "radius") or 1), within, within == 1 and "" or "s")
    elseif AREA_DISTANCES[distance] then
        return string.format("%s %s", range, distance)
    end
    --a targeting the menu has no word for (a cone, self or an ally): the game's own words for it.
    local words = nil
    if record ~= nil and TARGET_TYPE_FOR[distance] == nil then
        --asked of a copy with the saved wording cleared, so drawing the card never writes the record.
        pcall(function()
            local copy = table.shallow_copy_with_meta(record)
            copy.rangeTextOverride = ""
            words = copy:DescribeRange(nil)
        end)
    end
    if type(words) == "string" and string.find(words, "%S") ~= nil then
        return words
    end
    return string.format("%s %s", Text(model, "distance"), range)
end

--- The card's target as the book prints it: the saved wording while the
--- targeting is as opened, otherwise "One creature", "Three enemies", "Each
--- enemy in the area".
--- @param model table
--- @param record table|nil
--- @return string
local function CardTarget(model, record)
    local saved = record ~= nil and rawget(record, "targetTextOverride") or nil
    if type(saved) == "string" and string.find(saved, "%S") ~= nil and not SlotsChanged(model, { "distance", "count", "target" }) then
        return saved
    end
    local values = model.values or {}
    local targetId = tostring(values.target or "creature")
    local target = TARGET_WORDS[targetId] or targetId
    if values.distance == "self" then
        return "Self"
    elseif AREA_DISTANCES[values.distance] then
        return string.format("Each %s in the area", target)
    end
    local count = tonumber(values.count)
    if count == nil then
        --a formula count reads as written.
        return string.format("%s %s", tostring(values.count), TARGET_PLURALS[targetId] or target)
    end
    local word = NUMBER_WORDS[count] or tostring(count)
    return string.format("%s %s", word, count == 1 and target or (TARGET_PLURALS[targetId] or target))
end

--- The first placed block of a kind in a list or anywhere inside it, or nil.
--- @param list BlockInstance[]|nil
--- @param blockId string
--- @return BlockInstance|nil
local function FindBlock(list, blockId)
    return Block.EachInstance(list, function(instance)
        if instance.block == blockId then
            return instance
        end
        return nil
    end)
end

--- How many placed blocks of a kind a list holds, inside other blocks too.
--- @param list BlockInstance[]|nil
--- @param blockId string
--- @return integer
local function CountBlocks(list, blockId)
    local count = 0
    Block.EachInstance(list, function(instance)
        if instance.block == blockId then
            count = count + 1
        end
        return nil
    end)
    return count
end

--- Whether a tier block is "Card text only", or holds one (a potency check around it).
--- @param instance BlockInstance
--- @return boolean
local function HoldsNote(instance)
    local found = Block.EachInstance({ instance }, function(inner)
        if inner.block == "tier.note" then
            return true
        end
        return nil
    end)
    return found == true
end

--- Whether a block's body holds tier blocks (a power roll's results, a potency check's inside).
--- @param instance BlockInstance
--- @param bodyId string
--- @return boolean
local function IsTierBody(instance, bodyId)
    local decl = Block.GetBlock(instance.block)
    for _, body in ipairs(decl ~= nil and decl.bodies or {}) do
        if body.id == bodyId then
            return body.fits == "tier"
        end
    end
    return false
end

--- Counts two things the game silently ignores in tier blocks, in a list and
--- every list inside it: results with a block after "Card text only" (the game
--- stops reading a result there), and conditions that need a duration and have none.
--- @param list BlockInstance[]|nil
--- @param inTier? boolean the list is a result's own blocks; steps outside a result are read apart from it
--- @return integer afterNote, integer bare
local function TierProblems(list, inTier)
    local afterNote, bare = 0, 0
    for i, instance in ipairs(list or {}) do
        local values = instance.values or {}
        if inTier and i < #list and HoldsNote(instance) then
            afterNote = afterNote + 1
        end
        if instance.block == "tier.condition" and values.duration == "none" and (values.rider == nil or values.rider == "none")
            and Block.TierConditionNeedsDuration(values.condition) then
            bare = bare + 1
        end
        for bodyId, body in pairs(instance.bodies or {}) do
            local notes, conditions = TierProblems(body, IsTierBody(instance, bodyId))
            afterNote, bare = afterNote + notes, bare + conditions
        end
    end
    return afterNote, bare
end

--- Characteristic letters that follow a chip in a list ("+ M, R, or I"), each with
--- the words before it, longest first so ", or " is not read as ", ".
local TIER_LIST_JOINS = { "^(,%s*or%s+)([MARIP])%f[%W]", "^(,%s*)([MARIP])%f[%W]", "^(%s+or%s+)([MARIP])%f[%W]" }

--- A tier's text as card parts: a potency ("M < weak") as a box and a characteristic
--- added to a number ("2 + M", "+ M or A") as chips. Any other capital letter is a word
--- ("A creature"), and a note the game skips (from a "#" on) is shown as plain words.
--- @param text string
--- @return (string|{chip?: string, box?: string})[]
local function TierParts(text)
    local parts = {}
    --the game stops reading a tier at a "#" that starts it or follows a space.
    local note = nil
    if string.sub(text, 1, 1) == "#" then
        text, note = "", text
    else
        local mark = string.find(text, " #", 1, true)
        if mark ~= nil then
            text, note = string.sub(text, 1, mark), string.sub(text, mark + 1)
        end
    end
    local position = 1
    while true do
        --a threshold may be written in brackets ("M < [weak]"); the box drops them.
        local pFirst, pLast, pLetter, pWord = string.find(text, "%f[%w]([MARIP])%s*<%s*[%[{]?(%a+)[%]}]?", position)
        local first, last = string.find(text, "%+%s*[MARIP]%f[%W]", position)
        if first == nil and pFirst == nil then
            break
        end
        if pFirst ~= nil and (first == nil or pFirst <= first) then
            if pFirst > position then
                parts[#parts + 1] = string.sub(text, position, pFirst - 1)
            end
            parts[#parts + 1] = { box = pLetter .. "<" .. string.upper(pWord) }
            position = pLast + 1
        else
            --the "+" stays words; the letter at the end of the match is the chip.
            --last is found with first, so it is never nil here.
            --- @cast last integer
            parts[#parts + 1] = string.sub(text, position, last - 1)
            parts[#parts + 1] = { chip = string.sub(text, last, last) }
            position = last + 1
            local listed = true
            while listed do
                listed = false
                for _, join in ipairs(TIER_LIST_JOINS) do
                    local _, joinLast, words, letter = string.find(text, join, position)
                    if joinLast ~= nil then
                        parts[#parts + 1] = words
                        parts[#parts + 1] = { chip = letter }
                        position = joinLast + 1
                        listed = true
                        break
                    end
                end
            end
        end
    end
    if position <= #text then
        parts[#parts + 1] = string.sub(text, position)
    end
    if note ~= nil then
        --the "#" is the game's mark, not card text.
        parts[#parts + 1] = (string.gsub(note, "^#%s*", ""))
    end
    return parts
end

--- The effect text as the book prints it: a paragraph per line, a leading
--- "Label:" (or "**Label:**") as its bold label, "**bold**" as bold, and
--- "Effect:" on the first paragraph that has no label of its own.
--- @param text string
--- @return {label?: string, text: string}[]
--- @param effectLabel? string the label to give it ("Effect" when absent)
local function EffectParagraphs(text, effectLabel)
    local result = {}
    for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
        line = trim(line)
        if line ~= "" then
            local label, rest = string.match(line, "^%*%*([^*]-:)%*%*%s*(.*)$")
            if label == nil then
                --a short plain "Label:" at the start ("Strained:", "Spend 1 Ferocity:").
                label, rest = string.match(line, "^([%a][%w '%-]-:)%s+(.*)$")
                if label ~= nil and #label > 30 then
                    label, rest = nil, nil
                end
            end
            rest = rest or line
            rest = string.gsub(rest, "%*%*(.-)%*%*", "<b>%1</b>")
            result[#result + 1] = { label = label, text = rest }
        end
    end
    if result[1] ~= nil and result[1].label == nil then
        result[1].label = (effectLabel or "Effect") .. ":"
    end
    return result
end

----------------------------------------------------------------------------
-- Wrappers: fields every behaviour has that limit when it runs, shown as a
-- block holding the steps they limit.
-- Outer first: a mode, then Strained, then a tier, then an "Only if" test.
----------------------------------------------------------------------------

--- A list of numbers as a key ("2,3"), or nil for none.
--- @param list any
--- @return string|nil
local function ListKey(list)
    if type(list) ~= "table" or #list == 0 then
        return nil
    end
    local parts = {}
    for i, item in ipairs(list) do
        parts[i] = tostring(item)
    end
    return table.concat(parts, ",")
end

--- A key back to its list of numbers.
--- @param key string|nil
--- @return number[]|nil
local function KeyList(key)
    if key == nil then
        return nil
    end
    local list = {}
    for item in string.gmatch(key, "[^,]+") do
        list[#list + 1] = tonumber(item) or item
    end
    return list
end

--- The names of an ability's modes for a key ("Spend 1 Ferocity").
--- @param key string
--- @param record table
--- @return string
local function ModeNames(key, record)
    local modeList = record ~= nil and rawget(record, "modeList") or nil
    local names = {}
    for _, number in ipairs(KeyList(key) or {}) do
        local mode = type(modeList) == "table" and modeList[number] or nil
        local text = mode ~= nil and rawget(mode, "text") or nil
        if number == -1 then
            --the Advanced editor's "Disabled": in no mode at all.
            text = "no mode (turned off)"
        end
        names[#names + 1] = type(text) == "string" and text or ("mode " .. tostring(number))
    end
    return table.concat(names, " or ")
end

Block.RegisterBlock{
    id = "ability.mode",
    family = "logic",
    group = "logic",
    label = "Only in a mode",
    desc = "The blocks inside only happen when the ability is used in this mode.",
    sentence = { { text = "Only when used as", bold = true }, " ", { slot = "mode" }, ":" },
    slots = { mode = { kind = "fixed", default = "" } },
    bodies = { { id = "steps", fits = "step" } },
    fits = { "step" },
    shelf = false,
}

--- A mode key after Choose one when used renumbered its options. remap maps an
--- old mode number to its new one, -1 (taken out: the game's "no mode") or
--- false (modes were off: the tag is stale and goes).
--- @param key string "2" or "1,3"
--- @param remap table<integer, integer|false>
--- @return string|nil
local function RemapModes(key, remap)
    local numbers = {}
    for _, number in ipairs(KeyList(key) or {}) do
        local moved = remap[number]
        if moved == nil then
            moved = number
        end
        --a taken-out mode becomes -1 ("no mode") only when nothing else is left.
        if moved ~= false and (moved ~= -1 or #numbers == 0) then
            numbers[#numbers + 1] = moved
        end
    end
    if #numbers > 1 and numbers[1] == -1 then
        table.remove(numbers, 1)
    end
    return ListKey(numbers)
end

Block.RegisterWrapper{
    id = "ability.mode",
    order = 10,
    block = "ability.mode",
    key = function(behavior, ctx)
        --the game only reads a step's modes on an ability that has modes,
        --so elsewhere they are left as saved.
        local record = ctx ~= nil and ctx.record or nil
        if record == nil or not Block.FieldValue(record, "multipleModes") then
            return nil
        end
        return ListKey(rawget(behavior, "modesSelected"))
    end,
    values = function(key, ctx)
        return { modes = key, mode = ModeNames(key, ctx.record) }
    end,
    keyOf = function(values, ctx)
        --options renumbered or taken out in Choose one when used: follow them.
        local remap = ctx ~= nil and ctx.remap ~= nil and ctx.remap["ability.mode"] or nil
        if remap == nil or values.modes == nil then
            return values.modes
        end
        return RemapModes(values.modes, remap)
    end,
    apply = function(behavior, key)
        behavior.modesSelected = KeyList(key)
    end,
    --a step no block reads (an Advanced block) is never wrapped, but its modes still follow.
    rekey = function(behavior, ctx)
        local remap = ctx ~= nil and ctx.remap ~= nil and ctx.remap["ability.mode"] or nil
        local key = ListKey(rawget(behavior, "modesSelected"))
        if remap == nil or key == nil then
            return false
        end
        local moved = RemapModes(key, remap)
        if moved == key then
            return false
        end
        behavior.modesSelected = KeyList(moved)
        return true
    end,
}

----------------------------------------------------------------------------
-- Choose one when used: options picked when the ability
-- is used, each with its own steps. Saved as the game's modes: multipleModes,
-- modeList, and modesSelected on each step of an option. An option with a
-- "Targets differently" block saves as an Ability Variation instead: a whole
-- ability with that targeting and the option's steps (multipleModes = "variations").
----------------------------------------------------------------------------

--the condition a mode with an extra cost gets, as Banshee Howl's "Spend 1 Ferocity".
local EXTRA_COST_CONDITION = "Heroic Resources Available to Spend >= %d"

--- The extra cost a mode's condition asks for (0 for none), and the rest of
--- the condition ("" for none): a cost is the whole condition, or joined to the
--- end of another with "and".
--- @param condition any
--- @return integer cost, string rest
local function ExtraCost(condition)
    if type(condition) ~= "string" then
        return 0, ""
    end
    local amount = string.match(condition, "^%s*Heroic Resources Available to Spend%s*>=%s*(%d+)%s*$")
    if amount ~= nil then
        return tonumber(amount) or 0, ""
    end
    local rest, joined = string.match(condition, "^(.-)%s+and%s+Heroic Resources Available to Spend%s*>=%s*(%d+)%s*$")
    if joined ~= nil then
        return tonumber(joined) or 0, rest
    end
    return 0, condition
end

--- A mode's condition for a cost, keeping the rest of what it asked.
--- @param rest string the condition without its cost
--- @param cost integer
--- @return string|nil
local function CostCondition(rest, cost)
    local costText = cost > 0 and string.format(EXTRA_COST_CONDITION, cost) or nil
    if string.find(rest, "%S") == nil then
        return costText
    end
    if costText == nil then
        return rest
    end
    --a rest that uses "or" is bracketed, so the cost applies to all of it.
    if string.find(rest, "%f[%w]or%f[%W]") ~= nil and not string.match(rest, "^%(.*%)$") then
        rest = "(" .. rest .. ")"
    end
    return rest .. " and " .. costText
end

local EXTRA_COSTS = { { id = "0", text = "no extra cost" } }
for amount = 1, 5 do
    EXTRA_COSTS[#EXTRA_COSTS + 1] = { id = tostring(amount), text = string.format("costs %d more", amount) }
end

--the targeting slots of an option that targets differently, read and written as the header's.
local TARGETING_SLOTS = { "distance", "range", "count", "target" }

--- Whether a placed step spends the Heroic Resource (an extra cost's own step).
--- @param instance BlockInstance
--- @return boolean
local function IsCostStep(instance)
    local values = instance.values or {}
    return instance.block == "ability.resource" and values.mode == "expend" and values.resource == CharacterResource.heroicResourceId
end

Block.RegisterBlock{
    id = "ability.choose",
    family = "logic",
    group = "logic",
    label = "Choose one when used",
    desc = "Options picked when the ability is used: a damage type, or \"Spend 1 more\" for an extra effect.",
    sentence = { { text = "When you use it, choose one", bold = true }, " ", { slot = "timing" }, ":" },
    slots = {
        timing = {
            kind = "choice",
            default = "before",
            options = {
                { id = "before", text = "before picking targets" },
                { id = "after", text = "after picking the target" },
            },
        },
    },
    bodies = { { id = "options", fits = "option" } },
    fits = { "step" },
    order = 70,
    initial = function(instance)
        for _ = 1, 2 do
            instance.bodies.options[#instance.bodies.options + 1] = Block.Instantiate("ability.option")
        end
    end,
    split = {
        body = "options",
        steps = "steps",
        wrapper = "ability.mode",
        gather = function(list, behaviors, ctx)
            local record = ctx.record
            local modeList = record ~= nil and rawget(record, "modeList") or nil
            if record == nil or not Block.FieldValue(record, "multipleModes") or type(modeList) ~= "table" or #modeList == 0 then
                return list
            end
            local options = {}
            for index, mode in ipairs(modeList) do
                local option = Block.Instantiate("ability.option") --[[@as BlockInstance]]
                option.values.name = tostring(rawget(mode, "text") or "")
                option.values.cost = tostring((ExtraCost(rawget(mode, "condition"))))
                option.values.rules = tostring(rawget(mode, "rules") or "")
                option.values.number = index
                option.saved = DeepCopy(mode)
                local variation = rawget(mode, "variation")
                if rawget(mode, "hasAbility") and type(variation) == "table" then
                    local targets = Block.Instantiate("ability.optiontargets") --[[@as BlockInstance]]
                    for _, slotId in ipairs(TARGETING_SLOTS) do
                        targets.values[slotId] = FIELDS[slotId].read(variation)
                    end
                    option.bodies.targets = { targets }
                    option.bodies.steps = ctx.OpenSteps(rawget(variation, "behaviors"), variation)
                end
                options[index] = option
            end
            --the first run of single-mode wrappers moves into its options; a step
            --in every mode (or several) ends the run, as moving past it could change
            --what runs first. Steps of an option that targets differently never run
            --with it (the game swaps in the variation), so they stay where they are.
            local result = {}
            local placed = false
            local chooser = Block.Instantiate("ability.choose") --[[@as BlockInstance]]
            chooser.values.timing = Block.FieldValue(record, "chooseModeAfterTargeting") == true and "after" or "before"
            chooser.bodies.options = options
            local running = true
            --- @type table<table, boolean> options whose cost step is already found
            local costMatched = {}
            for _, instance in ipairs(list) do
                local number = instance.block == "ability.mode" and tonumber((instance.values or {}).modes) or nil
                --- @type BlockInstance|nil
                local option = number ~= nil and options[number] or nil
                --- @type BlockInstance[]|nil
                local optionSteps = nil
                if option ~= nil and option.bodies ~= nil and #(option.bodies.targets or {}) == 0 and tostring(number) == instance.values.modes then
                    optionSteps = option.bodies.steps
                end
                local fits = optionSteps ~= nil
                if running and fits and optionSteps ~= nil and option ~= nil then
                    for _, step in ipairs((instance.bodies or {}).steps or {}) do
                        optionSteps[#optionSteps + 1] = step
                        --the Spend step that pays this option's cost is the one a new cost changes.
                        if not costMatched[option] and IsCostStep(step) and tostring((step.values or {}).quantity) == option.values.cost then
                            step.marks = step.marks or {}
                            step.marks.costStep = true
                            costMatched[option] = true
                        end
                    end
                    if not placed then
                        result[#result + 1] = chooser
                        placed = true
                    end
                else
                    if placed and instance.block ~= "ability.mode" then
                        running = false
                    elseif placed and number == nil then
                        running = false
                    end
                    result[#result + 1] = instance
                end
            end
            if not placed then
                table.insert(result, 1, chooser)
            end
            return result
        end,
        prepare = function(instance, ctx)
            --options keep the mode number they were opened with; one moved or taken out
            --renumbers the steps still outside the block (-1: the game's "no mode").
            local remap = {}
            local moved = false
            for index, option in ipairs((instance.bodies or {}).options or {}) do
                local number = (option.values or {}).number
                if number ~= nil then
                    remap[number] = index
                    moved = moved or number ~= index
                end
            end
            local modeList = ctx.record ~= nil and rawget(ctx.record, "modeList") or nil
            --modes were off (the block was taken out earlier): old tags are stale, and
            --must not come back to life on the new options.
            local modesOn = ctx.record ~= nil and Block.FieldValue(ctx.record, "multipleModes")
            for number = 1, type(modeList) == "table" and #modeList or 0 do
                if not modesOn then
                    remap[number] = false
                    moved = true
                elseif remap[number] == nil then
                    remap[number] = -1
                    moved = true
                end
            end
            if moved then
                ctx.remap = ctx.remap or {}
                ctx.remap["ability.mode"] = remap
            end
        end,
        key = function(option, index)
            --an option that targets differently saves its steps in its variation (saveRecord).
            if #((option.bodies or {}).targets or {}) > 0 then
                return false
            end
            return tostring(index)
        end,
        saveRecord = function(instance, ctx)
            local result = ctx.result
            if result == nil then
                return
            end
            if instance == nil then
                --the block was taken out: the ability no longer offers a choice.
                local savedList = rawget(ctx.record, "modeList")
                if Block.FieldValue(ctx.record, "multipleModes") and type(savedList) == "table" and #savedList > 0 then
                    result.multipleModes = false
                end
                return
            end
            if not ctx.forced and Block.InstanceUnchanged(instance) then
                return
            end
            local modeList = {}
            local anyVariation = false
            local newVariation = false
            --- @type table<string, boolean> the variation abilities' guids written so far
            local variationGuids = {}
            for index, option in ipairs((instance.bodies or {}).options or {}) do
                local values = option.values or {}
                local entry = DeepCopy(option.saved or {})
                local name = tostring(values.name or "")
                if tostring(rawget(entry, "text") or "") ~= name then
                    entry.text = name
                end
                local rules = tostring(values.rules or "")
                if tostring(rawget(entry, "rules") or "") ~= rules then
                    entry.rules = rules ~= "" and rules or nil
                end
                local cost = tonumber(values.cost) or 0
                local savedCost, rest = ExtraCost(rawget(entry, "condition"))
                if savedCost ~= cost then
                    entry.condition = CostCondition(rest, cost)
                end
                local targets = ((option.bodies or {}).targets or {})[1]
                if targets ~= nil then
                    anyVariation = true
                    newVariation = newVariation or not rawget(entry, "hasAbility")
                    local variation = rawget(entry, "variation")
                    --a duplicated option carries its original's ability: it gets its own guid.
                    local variationGuid = type(variation) == "table" and rawget(variation, "guid") or nil
                    if variationGuid ~= nil and variationGuids[variationGuid] then
                        variation.guid = dmhub.GenerateGuid()
                    end
                    if type(variation) ~= "table" then
                        variation = ActivatedAbility.Create{
                            name = rawget(result, "name"),
                            categorization = rawget(result, "categorization"),
                            iconid = rawget(result, "iconid"),
                            description = rules,
                            domains = DeepCopy(rawget(result, "domains")),
                        }
                        --"none" keeps the base ability's cost when the game swaps this in.
                        variation.resourceCost = "none"
                    end
                    local writtenGuid = rawget(variation, "guid")
                    if writtenGuid ~= nil then
                        variationGuids[writtenGuid] = true
                    end
                    for _, slotId in ipairs(TARGETING_SLOTS) do
                        local value = targets.values[slotId]
                        if Block.ValueSignature(FIELDS[slotId].read(variation)) ~= Block.ValueSignature(value) then
                            FIELDS[slotId].write(variation, value, nil)
                        end
                    end
                    local steps, untouched = ctx.SaveSteps((option.bodies or {}).steps or {}, rawget(variation, "behaviors"), variation)
                    if not untouched then
                        variation.behaviors = steps
                    end
                    entry.hasAbility = true
                    entry.variation = variation
                elseif rawget(entry, "hasAbility") then
                    --back to the ability's own targets: its steps are now gated steps here.
                    entry.hasAbility = nil
                    entry.variation = nil
                end
                modeList[index] = entry
            end
            --the game swaps in a variation under either kind, so a saved
            --kind is kept; it only becomes "variations" when an option newly gets one.
            local savedKind = Block.FieldValue(ctx.record, "multipleModes")
            if not savedKind then
                result.multipleModes = anyVariation and "variations" or true
            elseif newVariation and savedKind ~= "variations" then
                result.multipleModes = "variations"
            end
            --the game only chooses after targeting with plain modes.
            local after = (instance.values or {}).timing == "after" and not anyVariation
            if (Block.FieldValue(ctx.record, "chooseModeAfterTargeting") == true) ~= after then
                result.chooseModeAfterTargeting = after or nil
            end
            if not dmhub.DeepEqual(modeList, rawget(ctx.record, "modeList")) then
                result.modeList = modeList
            end
        end,
    },
}

Block.RegisterBlock{
    id = "ability.option",
    family = "logic",
    group = "logic",
    label = "Option",
    desc = "One option of Choose one when used: its name, any extra cost, and the blocks that happen with it.",
    sentence = { { text = "Option:", bold = true }, " ", { slot = "name" }, ", ", { slot = "cost" }, ". ", { slot = "rules" } },
    slots = {
        name = { kind = "text", default = "", empty = "+ name" },
        cost = { kind = "choice", default = "0", options = EXTRA_COSTS },
        rules = { kind = "text", default = "", empty = "+ card text", long = true },
    },
    bodies = {
        { id = "targets", fits = "optiontargets", max = 1, label = "Targets", sublabel = "the ability's own when empty" },
        { id = "steps", fits = "step" },
    },
    fits = { "option" },
    order = 71,
    changed = function(instance, slotId)
        if slotId ~= "cost" then
            return
        end
        --an extra cost spends the Heroic Resource as the option is used.
        local cost = tonumber(instance.values.cost) or 0
        local steps = instance.bodies.steps
        --only the Spend step this cost made (or matched when opened): one the author added stays.
        for index, step in ipairs(steps) do
            if step.marks ~= nil and step.marks.costStep and IsCostStep(step) then
                if cost > 0 then
                    step.values.quantity = tostring(cost)
                elseif step.marks.costAdopted then
                    --a step the author placed themselves is theirs again, not removed.
                    step.marks.costStep = nil
                    step.marks.costAdopted = nil
                else
                    table.remove(steps, index)
                end
                return
            end
        end
        if cost > 0 then
            --a Spend step the author already placed for this same cost becomes the cost's own,
            --so the option does not spend twice.
            for _, step in ipairs(steps) do
                if IsCostStep(step) and step.values.who == "caster" and tonumber(step.values.quantity) == cost then
                    step.marks = step.marks or {}
                    step.marks.costStep = true
                    step.marks.costAdopted = true
                    return
                end
            end
            local spend = Block.Instantiate("ability.resource")
            if spend ~= nil then
                spend.values.mode = "expend"
                spend.values.quantity = tostring(cost)
                spend.values.resource = CharacterResource.heroicResourceId
                spend.values.who = "caster"
                spend.marks = { costStep = true }
                table.insert(steps, 1, spend)
            end
        end
    end,
}

Block.RegisterBlock{
    id = "ability.optiontargets",
    family = "logic",
    group = "logic",
    label = "Targets differently",
    desc = "Put in an option to give it its own distance and targets. The option then replaces the whole ability when picked, so blocks outside Choose one when used do not happen with it.",
    sentence = { { text = "Targets differently:", bold = true }, " ", { slot = "distance" }, " ", { slot = "range" }, ", ", { slot = "count" }, " ", { slot = "target" } },
    slots = { distance = SLOTS.distance, range = SLOTS.range, count = SLOTS.count, target = SLOTS.target },
    fits = { "optiontargets" },
    order = 72,
    changed = function(instance, slotId, previous)
        if slotId == "distance" then
            FIELDS.distance.changed(instance.values, previous)
        end
    end,
}

Block.RegisterBlock{
    id = "ability.strained",
    family = "logic",
    group = "logic",
    label = "Only if Strained",
    desc = "The blocks inside only happen when you are (or are not) Strained.",
    sentence = { { text = "Only if", bold = true }, " you are ", { slot = "strain" }, ":" },
    slots = {
        strain = { kind = "choice", default = "strained", options = { { id = "strained", text = "Strained" }, { id = "unstrained", text = "not Strained" } } },
    },
    bodies = { { id = "steps", fits = "step" } },
    fits = { "step" },
    order = 72,
}

Block.RegisterWrapper{
    id = "ability.strained",
    order = 20,
    block = "ability.strained",
    key = function(behavior)
        local strain = rawget(behavior, "strainSelection")
        if type(strain) ~= "string" or strain == "" then
            return nil
        end
        return strain
    end,
    values = function(key)
        return { strain = key }
    end,
    keyOf = function(values)
        return values.strain
    end,
    apply = function(behavior, key)
        behavior.strainSelection = key
    end,
}

Block.RegisterBlock{
    id = "ability.ontier",
    family = "logic",
    group = "logic",
    label = "Only on a tier",
    desc = "The blocks inside only happen on some power roll results.",
    sentence = { { text = "Only on", bold = true }, " ", { slot = "tiers" }, ":" },
    slots = {
        tiers = {
            kind = "choice",
            default = "3",
            options = {
                { id = "1", text = "a result of 11 or lower" },
                { id = "2", text = "a result of 12 to 16" },
                { id = "3", text = "a result of 17 or higher" },
                { id = "1,2", text = "a result of 16 or lower" },
                { id = "2,3", text = "a result of 12 or higher" },
                { id = "1,3", text = "a result of 11 or lower, or 17 or higher" },
            },
        },
    },
    bodies = { { id = "steps", fits = "step" } },
    fits = { "step" },
    order = 74,
}

Block.RegisterWrapper{
    id = "ability.ontier",
    order = 30,
    block = "ability.ontier",
    key = function(behavior)
        return ListKey(rawget(behavior, "tiersSelected"))
    end,
    values = function(key)
        return { tiers = key }
    end,
    keyOf = function(values)
        return values.tiers
    end,
    apply = function(behavior, key)
        behavior.tiersSelected = KeyList(key)
    end,
}

Block.RegisterBlock{
    id = "ability.onlyif",
    family = "logic",
    group = "logic",
    label = "Only if",
    desc = "Blocks inside only happen to targets that pass a requirement, such as \"only if the target is prone\". In a tier, use it for results like \"if already slowed, restrained instead\".",
    sentence = { { text = "Only if", bold = true }, " ", { slot = "test" }, ":" },
    slots = { test = { kind = "testFormula", style = "formula", who = TARGET_TEST_WHO, default = "Target.Winded", empty = "+ requirement" } },
    bodies = { { id = "steps", fits = "step" } },
    fits = { "step" },
    order = 76,
}

--How each Only if test was spelled, by its plain form, for one list being opened
--or saved (its context): steps whose tests mean the same share one block, which
--shows (and writes) the author's spelling. Kept per list so one ability's
--spelling never shows in, or is written into, another's.
--- @type table<BlockContext, table<string, string>>
local g_testSpellingByContext = setmetatable({}, { __mode = "k" })

--- The spellings remembered for one list's context.
--- @param ctx BlockContext
--- @return table<string, string>
local function TestSpelling(ctx)
    local spelling = g_testSpellingByContext[ctx]
    if spelling == nil then
        spelling = {}
        g_testSpellingByContext[ctx] = spelling
    end
    return spelling
end

--- The plain form of a test, remembering how it was first spelled in this list.
--- @param test any
--- @param ctx BlockContext
--- @return string|nil
local function TestKey(test, ctx)
    if type(test) ~= "string" or string.find(test, "%S") == nil then
        return nil
    end
    local key = Block.FormulaCanonical(test) or test
    local spelling = TestSpelling(ctx)
    if spelling[key] == nil then
        spelling[key] = test
    end
    return key
end

Block.RegisterWrapper{
    id = "ability.onlyif",
    order = 40,
    block = "ability.onlyif",
    key = function(behavior, ctx)
        return TestKey(rawget(behavior, "filterTarget"), ctx)
    end,
    values = function(key, ctx)
        return { test = TestSpelling(ctx)[key] or key }
    end,
    keyOf = function(values, ctx)
        local key = TestKey(values.test, ctx)
        if key ~= nil then
            --the block's text is how a step moved into it is written.
            TestSpelling(ctx)[key] = values.test
        end
        return key
    end,
    apply = function(behavior, key, ctx)
        behavior.filterTarget = key ~= nil and (TestSpelling(ctx)[key] or key) or nil
    end,
}

--"Can only be used when": the ability's reasoned filters. The game checks each one
--for every target (a bare name is the target's, Caster.X is yours) and tells the
--player the reason when one fails.
Block.RegisterBlock{
    id = "ability.requirement",
    family = "logic",
    group = "logic",
    label = "Requirement",
    desc = "The ability can only be used on a target that passes this requirement; otherwise the player is told why.",
    sentence = { { text = "Only if", bold = true }, " ", { slot = "test" }, ", otherwise the player is told: ", { slot = "reason" } },
    slots = {
        test = { kind = "testFormula", style = "formula", who = TARGET_TEST_WHO, default = "", empty = "+ requirement" },
        reason = { kind = "text", default = "", empty = "+ reason" },
    },
    fits = { "requirement" },
    order = 78,
}

--- The requirements list: reasonedFilters ({formula, reason}) as Requirement blocks.
--- @type BlockList
local REQUIREMENTS = {
    read = function(record)
        local result = {}
        local saved = rawget(record, "reasonedFilters")
        for _, filter in ipairs(type(saved) == "table" and saved or {}) do
            local formula = rawget(filter, "formula")
            result[#result + 1] = {
                block = "ability.requirement",
                values = {
                    test = type(formula) == "table" and TABLE_FILTER or tostring(formula or ""),
                    reason = tostring(rawget(filter, "reason") or ""),
                },
                saved = DeepCopy(filter),
            }
        end
        return result
    end,
    write = function(result, instances, record)
        local list = {}
        for _, instance in ipairs(instances) do
            local values = instance.values or {}
            local test = tostring(values.test or "")
            --a new requirement with no test yet is not saved: an empty formula could fail every target.
            if instance.saved ~= nil or string.find(test, "%S") ~= nil then
                local entry = DeepCopy(instance.saved or {})
                local savedFormula = rawget(entry, "formula")
                if type(savedFormula) == "table" then
                    --a formula table stays as saved unless the author typed a new test over it.
                    if test ~= TABLE_FILTER then
                        entry.formula = test
                    end
                elseif savedFormula == nil then
                    entry.formula = test
                elseif not Block.SameFormula(tostring(savedFormula), test) then
                    --a test that means the same keeps its saved spelling.
                    entry.formula = test
                end
                --a reason is written only when the author changed it; the game reads a missing one as "".
                if tostring(rawget(entry, "reason") or "") ~= tostring(values.reason or "") then
                    entry.reason = tostring(values.reason or "")
                end
                list[#list + 1] = entry
            end
        end
        local saved = rawget(record, "reasonedFilters")
        if type(saved) == "table" and dmhub.DeepEqual(saved, list) then
            return
        end
        if #list == 0 and type(saved) ~= "table" then
            return
        end
        result.reasonedFilters = list
    end,
}

----------------------------------------------------------------------------
-- Tests for the test picker: the true/false formulas of
-- Only if, requirements and the target filter, read back as words. In these
-- formulas a bare name is the target's and Caster.X is yours. Each test keeps
-- how the formula was written (Target. or nothing, caster or Caster) and only
-- rewrites the part the author changes.
----------------------------------------------------------------------------

local NormName = Block.NormName

--- Whose names an ability's formulas read: a bare name or Target.X is the
--- target's, Caster.X is yours. A trigger's condition gives its own roles
--- (MCDMTriggerBlocks.lua), where a bare name is yours.
--- @type BlockTestRole[]
local ABILITY_ROLES = {
    { id = "target", prefixes = { "", "target" }, write = "Target", name = "the target", whose = "the target's" },
    { id = "you", prefixes = { "caster" }, write = "Caster", name = "you", whose = "your", plural = true },
}

--- The roles a formula reads with.
--- @param scope BlockTestScope|nil
--- @return BlockTestRole[]
local function Roles(scope)
    return scope ~= nil and scope.roles or ABILITY_ROLES
end

--- A role by id, else the scope's first.
--- @param id string|nil
--- @param scope BlockTestScope|nil
--- @return BlockTestRole
local function Role(id, scope)
    local roles = Roles(scope)
    for _, role in ipairs(roles) do
        if role.id == id then
            return role
        end
    end
    return roles[1]
end

--- Who a name belongs to, by the scope's roles: a bare name, or Prefix.X.
--- @param path string[]|nil
--- @param scope BlockTestScope|nil
--- @return string|nil who the role's id
--- @return string|nil prefix the prefix as written (nil when bare)
--- @return string|nil field the name as written
local function Subject(path, scope)
    if type(path) ~= "table" or (#path ~= 1 and #path ~= 2) then
        return nil, nil, nil
    end
    local prefix = #path == 2 and NormName(path[1]) or ""
    for _, role in ipairs(Roles(scope)) do
        for _, name in ipairs(role.prefixes) do
            if name == prefix then
                if #path == 1 then
                    return role.id, nil, path[1]
                end
                return role.id, path[1], path[2]
            end
        end
    end
    return nil, nil, nil
end

--- A name node for a test's values: the prefix as it was written.
--- @param values table
--- @param field string
--- @return BlockFormulaNode
local function SubjectNode(values, field)
    if values.prefix == nil then
        return { kind = "id", path = { field } }
    end
    return { kind = "id", path = { values.prefix, field } }
end

--- A new name node about a role ("Subject.Winded", or bare "Winded").
--- @param role BlockTestRole
--- @param field string
--- @return BlockFormulaNode
local function RoleNode(role, field)
    if role.write == "" then
        return { kind = "id", path = { field } }
    end
    return { kind = "id", path = { role.write, field } }
end

--- How a role reads in a test: its name, possessive and verbs.
--- @param id string|nil
--- @param scope BlockTestScope|nil
--- @return {name: string, whose: string, is: string, has: string, plural: boolean}
local function WhoWords(id, scope)
    local role = Role(id, scope)
    return { name = role.name, whose = role.whose, is = role.plural and "are" or "is", has = role.plural and "have" or "has", plural = role.plural == true }
end

--- A test may arrive wrapped in "not": its inner node, and whether it was.
--- @param node BlockFormulaNode
--- @return BlockFormulaNode, boolean
local function UnwrapNot(node)
    if node.kind == "not" and node.operand ~= nil then
        return node.operand, true
    end
    return node, false
end

--- Wraps a node in "not" when asked.
--- @param node BlockFormulaNode
--- @param negate boolean
--- @return BlockFormulaNode
local function MaybeNot(node, negate)
    if negate then
        return { kind = "not", operand = node }
    end
    return node
end

--- A test's yes/no choice, saved as "yes" or "no" and shown in its own words.
--- @param yes string the words for yes ("is")
--- @param no string the words for no ("is not")
--- @return BlockSlot
local function YesNoSlot(yes, no)
    return { kind = "choice", default = "yes", options = { { id = "yes", text = yes }, { id = "no", text = no } } }
end

--- The yes/no slot of a fact ("is" / "is not"), worded for who it is about.
--- @param verb string "is" or "has"
--- @return BlockSlot, BlockSlot for the target, for you
local function YesNoSlots(verb)
    if verb == "is" then
        return YesNoSlot("is", "is not"), YesNoSlot("are", "are not")
    end
    return YesNoSlot("has", "does not have"), YesNoSlot("have", "do not have")
end

--- The condition names from the game's table, as a choice's options.
--- @return {id: string, text: string}[]
local function ConditionOptions()
    local result = {}
    for _, row in unhidden_pairs(dmhub.GetTable(CharacterCondition.tableName) or {}) do
        local name = Block.FieldValue(row, "name")
        if type(name) == "string" then
            result[#result + 1] = { id = name, text = string.lower(name) }
        end
    end
    table.sort(result, function(first, second) return first.text < second.text end)
    return result
end

local COMPARE_OPS = {
    { id = "<", text = "is less than" },
    { id = "<=", text = "is at most" },
    { id = ">", text = "is more than" },
    { id = ">=", text = "is at least" },
    { id = "=", text = "is" },
    { id = "~=", text = "is not" },
}

--- A comparison test written back from its op and right slots. The right side
--- keeps its saved form while its words are unchanged, and the op keeps how it
--- was spelled ("!=") while it is the same op, so an unchanged test saves as read.
--- @param values table the test's values: op, right, and rightNode when read
--- @param node BlockFormulaNode|nil the test as saved, if any
--- @param left BlockFormulaNode what is compared
--- @return BlockFormulaNode
local function WriteCompare(values, node, left)
    local right = values.rightNode
    if right == nil or Block.PrintFormula(right) ~= tostring(values.right) then
        right = Block.ParseFormula(tostring(values.right)) or { kind = "num", value = tostring(values.right) }
    end
    return { kind = "cmp", op = values.op, opText = node ~= nil and node.op == values.op and node.opText or nil, left = left, right = right }
end

--the numbers the "Compare a number" test offers (another, as written, shows as written).
local COMPARE_FIELDS = {}
for _, name in ipairs({ "Level", "Might", "Agility", "Reason", "Intuition", "Presence", "Stamina", "Size", "Speed",
    "Heroic Resources Available to Spend", "Recoveries" }) do
    COMPARE_FIELDS[#COMPARE_FIELDS + 1] = { id = name, text = name }
end

--- A yes/no fact about the target or you ("the target is winded", "you are
--- Strained"): one test per picker group, each reading its own facts.
--- @param spec {id: string, group: string, groupHelp?: string, label: string, example?: string, search?: string, order: number, facts: {id: string, text: string}[], who: string}
local function FactTest(spec)
    local isTarget, isYou = YesNoSlots("is")
    local known = {}
    for _, fact in ipairs(spec.facts) do
        known[NormName(fact.id)] = fact.id
    end
    Block.RegisterTest{
        id = spec.id,
        group = spec.group,
        groupHelp = spec.groupHelp,
        label = spec.label,
        example = spec.example,
        search = spec.search,
        order = spec.order,
        slots = { fact = { kind = "choice", default = spec.facts[1].id, options = spec.facts }, isTarget = isTarget, isYou = isYou },
        make = function(scope)
            local role = Role(spec.who == "you" and "you" or nil, scope)
            return RoleNode(role, spec.facts[1].id)
        end,
        read = function(node, scope)
            local inner, negated = UnwrapNot(node)
            if inner.kind ~= "id" then
                return nil
            end
            local who, prefix, field = Subject(inner.path, scope)
            local fact = field ~= nil and known[NormName(field)] or nil
            if who == nil or fact == nil then
                return nil
            end
            local answer = negated and "no" or "yes"
            --the fact as written stays when unchanged ("winded" keeps its case).
            return { who = who, prefix = prefix, fact = fact, written = field, isTarget = answer, isYou = answer }
        end,
        words = function(values, scope)
            local words = WhoWords(values.who, scope)
            return { words.name, { slot = words.plural and "isYou" or "isTarget" }, { slot = "fact" } }
        end,
        write = function(values, node, scope)
            local answer = WhoWords(values.who, scope).plural and values.isYou or values.isTarget
            local field = (values.written ~= nil and NormName(values.written) == NormName(values.fact)) and values.written or values.fact
            return MaybeNot(SubjectNode(values, field), answer == "no")
        end,
    }
end

--- "the target has the X condition / keyword / effect": a has test on one list.
--- @param spec {id: string, group: string, groupHelp?: string, label: string, example?: string, search?: string, order: number, list: string, noun: string, value: BlockSlot, default: string}
local function HasTest(spec)
    local hasTarget, hasYou = YesNoSlots("has")
    Block.RegisterTest{
        id = spec.id,
        group = spec.group,
        groupHelp = spec.groupHelp,
        label = spec.label,
        example = spec.example,
        search = spec.search,
        order = spec.order,
        slots = { value = spec.value, hasTarget = hasTarget, hasYou = hasYou },
        make = function(scope)
            return { kind = "has", left = RoleNode(Role(nil, scope), spec.list), right = { kind = "str", value = spec.default } }
        end,
        read = function(node, scope)
            local inner, negated = UnwrapNot(node)
            if inner.kind ~= "has" or inner.left == nil or inner.left.kind ~= "id" or inner.right == nil or inner.right.kind ~= "str" then
                return nil
            end
            local who, prefix, field = Subject(inner.left.path, scope)
            if who == nil or NormName(field) ~= NormName(spec.list) then
                return nil
            end
            local answer = (negated ~= (inner.neg == true)) and "no" or "yes"
            --"not (X has Y)" keeps its brackets inside the "not".
            return { who = who, prefix = prefix, field = field, value = inner.right.value, hasTarget = answer, hasYou = answer, notForm = negated, innerParens = negated and inner.parens or nil, kwText = inner.kwText, notKw = negated and node.kwText or nil }
        end,
        words = function(values, scope)
            local words = WhoWords(values.who, scope)
            return { words.name, { slot = words.plural and "hasYou" or "hasTarget" }, "the", { slot = "value" }, spec.noun }
        end,
        write = function(values, node, scope)
            local answer = WhoWords(values.who, scope).plural and values.hasYou or values.hasTarget
            local has = { kind = "has", left = SubjectNode(values, values.field or spec.list), right = { kind = "str", value = tostring(values.value or "") }, kwText = values.kwText, parens = values.innerParens }
            --"not X has" stays that way; otherwise "has not".
            if answer == "no" and values.notForm then
                return { kind = "not", operand = has, kwText = values.notKw }
            end
            has.neg = answer == "no" or nil
            return has
        end,
    }
end

Block.RegisterTest{
    id = "ds.enemy",
    --"Enemy" is the target filter's own name: an ability's formulas only.
    scopes = { "default" },
    group = "Check what kind of creature", groupHelp = "Enemy, minion, hero, keywords, size.",
    label = "The target is an enemy, or an ally",
    example = "Enemy",
    search = "enemy ally friend foe hostile side",
    order = 10,
    slots = { side = { kind = "choice", default = "enemy", options = { { id = "enemy", text = "an enemy" }, { id = "ally", text = "an ally" } } } },
    make = function()
        return { kind = "id", path = { "Enemy" } }
    end,
    read = function(node)
        local inner, negated = UnwrapNot(node)
        if inner.kind == "id" and #(inner.path or {}) == 1 and NormName(inner.path[1]) == "enemy" then
            return { side = negated and "ally" or "enemy", form = "enemy", written = inner.path[1] }
        end
        --"Target is Enemy" says the same, kept in its own form.
        if inner.kind == "is" and inner.left ~= nil and inner.left.kind == "id" and #(inner.left.path or {}) == 1 and NormName(inner.left.path[1]) == "target"
            and inner.right ~= nil and inner.right.kind == "id" and #(inner.right.path or {}) == 1 and NormName(inner.right.path[1]) == "enemy" then
            local enemy = (inner.neg == true) == negated
            return { side = enemy and "enemy" or "ally", form = "is", isNode = DeepCopy(inner), notForm = negated }
        end
        --Friends(Caster, Target) in either order: allies; "not" makes it enemies.
        if inner.kind == "call" and #(inner.path or {}) == 1 and NormName(inner.path[1]) == "friends" and #(inner.args or {}) == 2 then
            return { side = negated and "enemy" or "ally", form = "friends", call = DeepCopy(inner) }
        end
        return nil
    end,
    words = function(values)
        return { "the target is", { slot = "side" } }
    end,
    write = function(values, node)
        if values.form == "friends" and values.call ~= nil then
            return MaybeNot(DeepCopy(values.call), values.side == "enemy")
        end
        if values.form == "is" and values.isNode ~= nil then
            local isNode = DeepCopy(values.isNode)
            isNode.neg = nil
            --"is not" when it was written that way, else a leading "not".
            if values.side == "ally" and not values.notForm then
                isNode.neg = true
                return isNode
            end
            return MaybeNot(isNode, values.side == "ally")
        end
        return MaybeNot({ kind = "id", path = { values.written or "Enemy" } }, values.side == "ally")
    end,
}

FactTest{
    id = "ds.kind", group = "Check what kind of creature", label = "The target is a minion, a hero or an object",
    search = "minion hero object leader solo kind type", order = 11, who = "target",
    facts = { { id = "Minion", text = "a minion" }, { id = "Hero", text = "a hero" }, { id = "Object", text = "an object" },
        { id = "Leader", text = "a leader" }, { id = "Solo", text = "a solo creature" } },
}
HasTest{
    id = "ds.keyword", group = "Check what kind of creature", label = "The target has a keyword (Undead...)",
    search = "keyword undead demon elemental type", order = 12, list = "Keywords", noun = "keyword",
    value = { kind = "text", default = "Undead", empty = "+ keyword" }, default = "Undead",
}
Block.RegisterTest{
    id = "ds.compare",
    group = "Compare a number", groupHelp = "Level, characteristics, speed, round number...",
    label = "The target's [Level] is at least [ ]",
    example = "a characteristic, Stamina, size, speed...",
    search = "level might agility reason intuition presence characteristic stamina size speed heroic resource compare number",
    order = 20,
    slots = {
        field = { kind = "choice", default = "Level", options = COMPARE_FIELDS },
        op = { kind = "choice", default = ">=", options = COMPARE_OPS },
        right = { kind = "formula", style = "formula", default = "1", options = {} },
    },
    make = function(scope)
        return { kind = "cmp", op = ">=", left = RoleNode(Role(nil, scope), "Level"), right = { kind = "num", value = "1" } }
    end,
    read = function(node, scope)
        if node.kind ~= "cmp" or node.left == nil or node.left.kind ~= "id" or node.right == nil then
            return nil
        end
        local who, prefix, field = Subject(node.left.path, scope)
        if who == nil then
            return nil
        end
        return { who = who, prefix = prefix, field = field, op = node.op, right = Block.PrintFormula(node.right), rightNode = DeepCopy(node.right) }
    end,
    words = function(values, scope)
        local words = WhoWords(values.who, scope)
        return { words.whose, { slot = "field" }, { slot = "op" }, { slot = "right" } }
    end,
    write = function(values, node)
        return WriteCompare(values, node, SubjectNode(values, values.field))
    end,
}
HasTest{
    id = "ds.condition", group = "Check a condition", groupHelp = "Prone, slowed, grabbed, and so on: pick which in the block.", label = "The target has a condition",
    search = "condition prone slowed grabbed restrained frightened taunted dazed weakened bleeding", order = 30,
    list = "Conditions", noun = "condition",
    value = { kind = "choice", default = "Prone", options = ConditionOptions }, default = "Prone",
}
Block.RegisterTest{
    id = "ds.potency",
    --Cast.PassesPotency: only an ability's own formulas have a potency to check.
    scopes = { "default" },
    group = "Check potency", groupHelp = "As on a card: M < STRONG means the effect lands if the target's Might is below the potency. Change M after.",
    label = "The target fails a potency check (M < strong)",
    example = "the effect lands if the target's characteristic is below the potency",
    search = "potency might agility reason intuition presence fails passes resist",
    order = 40,
    slots = {
        pass = { kind = "choice", default = "fails", options = { { id = "fails", text = "fails" }, { id = "passes", text = "passes" } } },
        char = { kind = "choice", default = "M", options = {
            { id = "M", text = "Might" }, { id = "A", text = "Agility" }, { id = "R", text = "Reason" },
            { id = "I", text = "Intuition" }, { id = "P", text = "Presence" } } },
        potency = { kind = "formula", style = "formula", default = "2", options = {} },
    },
    make = function()
        return { kind = "not", operand = { kind = "call", path = { "Cast", "PassesPotency" }, args = { { kind = "id", path = { "Target" } }, { kind = "str", value = "M" } } } }
    end,
    read = function(node)
        local inner, negated = UnwrapNot(node)
        local path = inner.path or {}
        if inner.kind ~= "call" or #path ~= 2 or NormName(path[1]) ~= "cast" or NormName(path[2]) ~= "passespotency" then
            return nil
        end
        local args = inner.args or {}
        if args[2] == nil or args[2].kind ~= "str" then
            return nil
        end
        --a potency can be a number or a word ("Average"): a word shows and saves as a word.
        local potency, potencyIsWord = nil, false
        if args[3] ~= nil then
            potencyIsWord = args[3].kind == "str"
            potency = potencyIsWord and args[3].value or Block.PrintFormula(args[3])
        end
        return { pass = negated and "fails" or "passes", char = args[2].value, potency = potency, potencyIsWord = potencyIsWord, call = DeepCopy(inner) }
    end,
    words = function(values)
        local words = { "the target", { slot = "pass" }, "a", { slot = "char" }, "potency check" }
        if values.potency ~= nil then
            words[#words + 1] = "of"
            words[#words + 1] = { slot = "potency" }
        end
        return words
    end,
    write = function(values, node)
        local call = DeepCopy(values.call)
        call.args = call.args or {}
        call.args[2] = { kind = "str", value = values.char }
        if values.potency ~= nil and values.potencyIsWord then
            call.args[3] = { kind = "str", value = tostring(values.potency) }
        elseif values.potency ~= nil then
            call.args[3] = Block.ParseFormula(tostring(values.potency)) or { kind = "num", value = tostring(values.potency) }
        end
        return MaybeNot(call, values.pass == "fails")
    end,
}
FactTest{
    id = "ds.health", group = "Check health", groupHelp = "Winded, or how much Stamina is left.", label = "The target is winded, dying or dead",
    search = "winded bloodied half health stamina dying dead", order = 50, who = "target",
    facts = { { id = "Winded", text = "winded" }, { id = "Dying", text = "dying" }, { id = "Dead", text = "dead" } },
}
FactTest{
    id = "ds.state", group = "Check effects", label = "The target is concealed, or affected by a save-ends effect",
    search = "save ends saving throw concealed hidden rampaging state", order = 61, who = "target",
    facts = { { id = "Save Ends Effects", text = "affected by an effect a saving throw can end" }, { id = "Concealed", text = "concealed" },
        { id = "Rampaging", text = "rampaging" } },
}
HasTest{
    id = "ds.effect", group = "Check effects", groupHelp = "Ongoing effects and effects a saving throw can end.", label = "The target has an ongoing effect",
    search = "ongoing effect buff marker", order = 60, list = "Ongoing Effects", noun = "effect",
    value = { kind = "text", default = "", empty = "+ effect name" }, default = "",
}
Block.RegisterTest{
    id = "ds.distance",
    --"from you" by Caster.Distance: an ability's formulas (a trigger has its own distance test).
    scopes = { "default" },
    group = "Check what's nearby", groupHelp = "Distance, and creatures close by.",
    label = "The target is within [1] square of you",
    search = "distance range adjacent near within squares",
    order = 70,
    slots = {
        op = { kind = "choice", default = "<=", options = COMPARE_OPS },
        right = { kind = "formula", style = "formula", default = "1", options = {} },
    },
    make = function()
        return { kind = "cmp", op = "<=", left = { kind = "call", path = { "Caster", "Distance" }, args = { { kind = "id", path = { "Target" } } } }, right = { kind = "num", value = "1" } }
    end,
    read = function(node)
        if node.kind ~= "cmp" or node.left == nil or node.left.kind ~= "call" or node.right == nil then
            return nil
        end
        local path = node.left.path or {}
        if NormName(path[#path]) ~= "distance" then
            return nil
        end
        return { op = node.op, right = Block.PrintFormula(node.right), call = DeepCopy(node.left) }
    end,
    words = function(values)
        return { "the target's distance from you", { slot = "op" }, { slot = "right" } }
    end,
    write = function(values, node)
        return WriteCompare(values, node, DeepCopy(values.call))
    end,
}
FactTest{
    id = "ds.strained", group = "Strained (Talent)", groupHelp = "Steps that only happen when you are, or are not, Strained. The card labels them 'Strained:'.", label = "You are Strained",
    search = "strained strain talent psionic", order = 80, who = "you",
    facts = { { id = "Strained", text = "Strained" } },
}

--Steps no block reads: shown by name, saved back untouched.
Block.RegisterBlock{
    id = "ability.advanced",
    family = "step",
    group = "advanced",
    label = "Advanced",
    desc = "A block the Simple editor cannot read yet. It is kept exactly as saved; edit it in the Advanced editor.",
    sentence = { { slot = "summary" } },
    slots = { summary = { kind = "fixed", default = "" } },
    tag = "Advanced",
    shelf = false,
    fits = { "step", "tier" },
}

--the tables listed first (by /blockeditor's name lookup too): the core class content.
local FIRST_TABLES = { "classes", "subclasses" }

--- Every table to look for abilities in: the class tables first, then every
--- other table the game has, by name.
--- @return string[]
local function AbilityTables()
    local result = {}
    local listed = {}
    for _, tableName in ipairs(FIRST_TABLES) do
        result[#result + 1] = tableName
        listed[tableName] = true
    end
    local others = {}
    for _, tableName in ipairs(dmhub.GetTableTypes() or {}) do
        if not listed[tableName] then
            others[#others + 1] = tableName
        end
    end
    table.sort(others)
    for _, tableName in ipairs(others) do
        result[#result + 1] = tableName
    end
    return result
end

--- Where each listed ability was found: its table, row and the keys down to
--- it. Several rows can hold an ability with the same guid (Censor and Conduit
--- share domain abilities), so saving goes back to the row it was opened from.
--- Weak keys: an ability the tables no longer hold is forgotten.
--- @type table<table, {tableid: string, key: string, path: any[]}>
local g_sources = setmetatable({}, { __mode = "k" })

--- Visits every table inside root, depth first, each once, with the keys that
--- lead to it from root. When visit returns true the walk does not look inside
--- that table (it is what the caller was looking for). A table the engine will
--- not let Lua list is skipped. visit also gets the table holding obj and obj's
--- key in it (both nil for root), so a caller can find or replace obj in place.
--- @param root any
--- @param maxDepth integer how many levels down to look
--- @param visit fun(obj: table, path: any[], parent: table|nil, key: any): boolean
--- @param seen? table<any, boolean> tables already visited; pass one to share it between walks
local function WalkRecord(root, maxDepth, visit, seen)
    seen = seen or {}
    local function Walk(obj, depth, path, parent, parentKey)
        if (type(obj) ~= "table" and type(obj) ~= "userdata") or depth > maxDepth or seen[obj] then
            return
        end
        seen[obj] = true
        if visit(obj, path, parent, parentKey) then
            return
        end
        pcall(function()
            for key, value in pairs(obj) do
                if type(value) == "table" then
                    local inner = { table.unpack(path) }
                    inner[#inner + 1] = key
                    Walk(value, depth + 1, inner, obj, key)
                end
            end
        end)
    end
    Walk(root, 0, {}, nil, nil)
end

--- Walks every row of the tables that hold abilities (WalkRecord on each row),
--- telling visit which row it is in: its table, key, and "table/row name".
--- @param maxDepth integer how many levels down to look in a row
--- @param visit fun(obj: table, path: any[], source: {tableid: string, key: any, where: string}): boolean
--- @param seen? table<any, boolean> tables already visited; pass one to share it with other walks
local function WalkTables(maxDepth, visit, seen)
    seen = seen or {}
    for _, tableName in ipairs(AbilityTables()) do
        for key, row in unhidden_pairs(dmhub.GetTable(tableName) or {}) do
            local name = nil
            pcall(function() name = row.name end)
            local source = { tableid = tableName, key = key, where = string.format("%s/%s", tableName, tostring(name)) }
            WalkRecord(row, maxDepth, function(obj, path) return visit(obj, path, source) end, seen)
        end
    end
end

--- Calls visit with each monster's properties and name, until visit returns
--- true. A monster whose properties cannot be read is skipped.
--- @param visit fun(properties: creature, name: string|nil): boolean|nil
local function EachMonster(visit)
    for _, monster in pairs(assets.monsters or {}) do
        local name, properties = nil, nil
        pcall(function()
            name = monster.name
            properties = monster.info.properties
        end)
        if properties ~= nil and visit(properties, name) then
            return
        end
    end
end

--- A monster's own list of abilities, or an empty list when it has none.
--- @param properties creature
--- @return table[]
local function MonsterAbilities(properties)
    local list = nil
    pcall(function() list = properties.innateActivatedAbilities end)
    return type(list) == "table" and list or {}
end

--- Every top-level ability in the game's tables, then every monster's, with
--- where it was found and its group (the table, or "monsters") for the round
--- trip's report. An ability inside another (a follow-up) is checked as part
--- of its parent; Hidden ones are the engine's own helpers.
--- @return {record: table, where: string, group: string}[]
local function TableAbilities()
    local result = {}
    WalkTables(16, function(obj, path, source)
        if TypeNameOf(obj) ~= "ActivatedAbility" then
            return false
        end
        if rawget(obj, "categorization") ~= "Hidden" then
            result[#result + 1] = { record = obj, where = source.where, group = source.tableid }
            g_sources[obj] = { tableid = source.tableid, key = source.key, path = path }
        end
        --an ability inside this one is checked as part of it.
        return true
    end)
    --monsters are assets, not table rows: they are checked, but the window
    --cannot save them yet (no row is found, so the change stays waiting).
    EachMonster(function(properties, name)
        for _, ability in ipairs(MonsterAbilities(properties)) do
            if TypeNameOf(ability) == "ActivatedAbility" and rawget(ability, "categorization") ~= "Hidden" then
                result[#result + 1] = { record = ability, where = "monsters/" .. tostring(name), group = "monsters" }
            end
        end
        return false
    end)
    return result
end

--- Where an ability is stored: the row it was listed from, or (opened some
--- other way) the first row holding its guid, as the Advanced editor finds it.
--- @param ability ActivatedAbility|CharacterModifier
--- @return {tableid: string, key: string, path: any[]}|nil
local function SourceOf(ability)
    --- @type {tableid: string, key: string, path: any[]}|nil
    local source = g_sources[ability]
    if source ~= nil then
        return source
    end
    pcall(function() source = ability:FindCompendiumSource() end)
    --a record that is not an ability (a trigger modifier) has no such method:
    --find the row holding its guid and name.
    if source == nil then
        local guid, name = rawget(ability, "guid"), rawget(ability, "name")
        if type(guid) == "string" then
            return FindCompendiumSourceByGuidAndName(guid, name)
        end
    end
    return source
end

--- A step's name for its Advanced block: the behaviour type without the
--- "ActivatedAbility" and "Behavior" parts ("Apply Riders").
--- @param step ActivatedAbilityBehavior
--- @return string
local function StepName(step)
    local typeName = TypeNameOf(step) or "Behavior"
    local name = string.gsub(typeName, "^ActivatedAbility", "")
    name = string.gsub(name, "Behaviou?r$", "")
    name = string.gsub(name, "(%l)(%u)", "%1 %2")
    if name == "" then
        name = typeName
    end
    return name
end

--- Uploads the compendium entry (class, subclass, ...) that holds an ability
--- the editor has just written into. Abilities are stored inside their owner,
--- so the whole owner is uploaded, as the Advanced editor does. The trigger
--- editor uploads its trigger modifiers the same way.
--- @param ability ActivatedAbility|CharacterModifier
--- @return boolean
local function UploadOwner(ability)
    if rawget(ability, "guid") == nil then
        error("the ability has no guid, so where it is stored cannot be found")
    end
    local source = SourceOf(ability)
    if source == nil then
        error(string.format("could not find which compendium entry holds '%s'", tostring(rawget(ability, "name"))))
    end
    local rows = dmhub.GetTable(source.tableid)
    local item = rows ~= nil and rows[source.key] or nil
    if type(item) ~= "table" then
        error(string.format("the compendium entry that held '%s' is gone", tostring(rawget(ability, "name"))))
    end
    --the owner already holds this very ability; re-seat it in case it was copied.
    if source.path ~= nil and #source.path > 0 then
        --the entry may have changed since the path was taken (a feature added
        --before this one shifts the positions): writing there would overwrite a
        --different ability. Find this one again in the same entry, or refuse.
        local guid = rawget(ability, "guid")
        local there = GetObjectAtPath(item, source.path)
        if type(there) ~= "table" or rawget(there, "guid") ~= guid then
            local path = {}
            if not FindObjectPathByGuid(guid, item, path) or #path == 0 then
                error(string.format("'%s' is no longer where it was in its compendium entry", tostring(rawget(ability, "name"))))
            end
            source.path = path
            there = GetObjectAtPath(item, path)
        end
        --switching an ability to a triggered ability keeps its guid: an editor still
        --holding the old kind must not write it over the new one.
        if TypeNameOf(there) ~= TypeNameOf(ability) then
            error(string.format("'%s' was changed to another kind since this editor opened it, so it was not saved. Open it again to edit it.", tostring(rawget(ability, "name"))))
        end
        SetObjectAtPath(item, source.path, ability)
    end
    dmhub.SetAndUploadTableItem(source.tableid, item)
    return true
end

--- The ability as its class or subclass holds it now. A change synced from
--- another client replaces the class row, so the object the editor opened
--- may no longer be the one in the table. Trigger modifiers are found the same way.
--- @param ability ActivatedAbility|CharacterModifier
--- @return table|nil
local function Locate(ability)
    local guid = rawget(ability, "guid")
    if guid == nil then
        return nil
    end
    local source = SourceOf(ability)
    if source == nil then
        return nil
    end
    local rows = dmhub.GetTable(source.tableid)
    local item = rows ~= nil and rows[source.key] or nil
    if type(item) ~= "table" then
        return nil
    end
    local current = GetObjectAtPath(item, source.path)
    if type(current) == "table" and rawget(current, "guid") == guid then
        --the newer copy is in the same place: remember it, so saving it goes there too.
        g_sources[current] = source
        return current
    end
    return nil
end

----------------------------------------------------------------------------
-- Quick start: one click to a common shape (then adjust the numbers), or an
-- ability's text pasted from a book or statblock, read into the header and a
-- power roll. Shown above "What it is" while the ability has no steps.
----------------------------------------------------------------------------

--- An option's id by its words (any case), from a header slot's options.
--- @param slotId string
--- @param words string
--- @return string|nil
local function OptionByText(slotId, words)
    local wanted = string.lower(trim(words or ""))
    for _, option in ipairs(Block.SlotOptions(SLOTS[slotId]) or {}) do
        if string.lower(option.text or "") == wanted or string.lower(tostring(option.id)) == wanted then
            return option.id
        end
    end
    return nil
end

--- A power roll step with a characteristic (or "2d10 + X" bonus) and three tier texts.
--- @param added string what the roll adds to 2d10 ("Might", "Highest Characteristic")
--- @param tiers string[]
--- @return BlockInstance|nil
local function PowerRollStep(added, tiers)
    local decl = Block.GetBlock("ability.powerroll")
    local behaviorType = rawget(_G, "ActivatedAbilityPowerRollBehavior")
    if decl == nil or decl.read == nil or behaviorType == nil then
        return nil
    end
    local behavior = behaviorType.new{ roll = "2d10 + " .. added, tiers = { tiers[1] or "", tiers[2] or "", tiers[3] or "" } }
    --the power roll's reader needs no context (it reads only the behaviour).
    --- @type table
    local noContext = {}
    local ok, values, bodies = pcall(decl.read, behavior, noContext)
    if not ok or values == nil then
        return nil
    end
    return { block = decl.id, values = values, bodies = bodies }
end

--- Sets the header values a starter or pasted text gives, keeping the rest.
--- @param model table
--- @param values table
local function SetValues(model, values)
    model.values = model.values or {}
    for key, value in pairs(values) do
        model.values[key] = value
    end
end

--- The starters: each fills the header and adds a power roll.
local ABILITY_STARTERS = {
    {
        text = "Melee strike",
        apply = function(model)
            SetValues(model, { action = OptionByText("action", "Main Action"), keywords = { "Melee", "Strike", "Weapon" }, distance = "melee", range = 1, count = 1, target = "creature" })
            model.blocks = { PowerRollStep("Might", { "2 + M damage", "5 + M damage", "7 + M damage" }) }
        end,
    },
    {
        text = "Ranged strike",
        apply = function(model)
            SetValues(model, { action = OptionByText("action", "Main Action"), keywords = { "Ranged", "Strike", "Weapon" }, distance = "ranged", range = 10, count = 1, target = "creature" })
            model.blocks = { PowerRollStep("Agility", { "2 + A damage", "5 + A damage", "7 + A damage" }) }
        end,
    },
    {
        text = "Area attack",
        apply = function(model)
            SetValues(model, { action = OptionByText("action", "Main Action"), keywords = { "Area", "Magic" }, distance = "burst", range = 2, target = "enemy" })
            model.blocks = { PowerRollStep("Reason", { "2 damage", "4 damage", "6 damage" }) }
        end,
    },
}

--the words a pasted tier line starts with: "<=11" (or the book's less-or-equal
--sign), "12-16" (any dash), "17+".
local TIER_MARKS = {
    { "^\xE2\x89\xA4%s*11%s*", "^<=%s*11%s*", "^11 or lower%s*" },
    { "^12%s*[-\xE2\x80\x93\xE2\x80\x94]+%s*16%s*", "^12 to 16%s*" },
    { "^17%s*%+%s*", "^17 or higher%s*" },
}

--the action words at the end of a book's keyword line ("Magic, Melee Main action").
local ACTION_WORDS = { "free triggered action", "triggered action", "free maneuver", "main action", "maneuver", "villain action", "no action", "trigger" }

local COUNT_WORDS = { one = 1, two = 2, three = 3, four = 4, five = 5, six = 6 }

--Characters a PDF reader puts in copied text, and the plain text the reader below
--expects in their place. Written as byte escapes: the codex source is ASCII only.
local PDF_REPLACEMENTS = {
    { "\239\172\128", "ff" }, { "\239\172\129", "fi" }, { "\239\172\130", "fl" },
    { "\239\172\131", "ffi" }, { "\239\172\132", "ffl" },
    { "\194\160", " " },          --no-break space
    { "\226\128\137", " " },     --thin space
    { "\226\128\175", " " },     --narrow no-break space
    { "\194\173", "" },           --soft hyphen
    { "\226\128\152", "'" }, { "\226\128\153", "'" },
    { "\226\128\156", '"' }, { "\226\128\157", '"' },
    { "\239\187\191", "" },      --byte order mark
    { "\t", " " },
}

--- Text copied from a PDF, made plain: ligatures spelled out, odd spaces made
--- spaces, curly quotes straight, words split by a hyphen at a line end joined,
--- and the book's icon glyphs (private-use characters) at a line start dropped.
--- @param text string
--- @return string
local function NormalizePastedText(text)
    text = string.gsub(text, "\r\n?", "\n")
    for _, pair in ipairs(PDF_REPLACEMENTS) do
        text = string.gsub(text, pair[1], pair[2])
    end
    --"dam-\nage" is one word the page wrapped.
    text = string.gsub(text, "(%l)%-\n%s*(%l)", "%1%2")
    --private-use glyphs (U+E000 to U+F8FF) at the start of a line.
    text = string.gsub(text, "\n[ ]*[\238][\128-\191][\128-\191][ ]*", "\n")
    text = string.gsub(text, "\n[ ]*\239[\128-\163][\128-\191][ ]*", "\n")
    text = string.gsub(text, "^[ ]*[\238][\128-\191][\128-\191][ ]*", "")
    text = string.gsub(text, "^[ ]*\239[\128-\163][\128-\191][ ]*", "")
    return text
end

--- Reads an ability's text (as printed in a book or statblock) into the model:
--- the name and cost, flavor, keywords and action, distance and target, a power
--- roll and its tiers, and the effect paragraphs for the card.
--- @param model table
--- @param text string
--- @return string what was read, for the author
local function PasteAbility(model, text)
    local lines = {}
    text = NormalizePastedText(text or "")
    for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
        line = trim(string.gsub(line, "\r", ""))
        if line ~= "" then
            lines[#lines + 1] = line
        end
    end
    if #lines == 0 then
        return "There was no text to read."
    end
    local read = {}
    local values = {}

    --the name, with its cost after it: "Raise Hell 5 Insight" or "Raise Hell (5 Insight)".
    local name, cost, resourceName = string.match(lines[1], "^(.-)%s+%(?(%d+)%s+(%a[%a ]*)%)?$")
    if name ~= nil and name ~= "" then
        values.name = name
        values.cost = tonumber(cost)
        values.resource = string.lower(resourceName) == "malice" and OptionByText("resource", "Malice") or OptionByText("resource", "Heroic Resource")
        read[#read + 1] = "name and cost"
    else
        values.name = lines[1]
        read[#read + 1] = "name"
    end

    --flavor lines run until the keyword line, which ends with the action.
    local index = 2
    local flavor = {}
    while index <= #lines do
        local lower = string.lower(lines[index])
        local action = nil
        for _, words in ipairs(ACTION_WORDS) do
            if string.sub(lower, -#words) == words then
                action = words
                break
            end
        end
        if action ~= nil then
            local keywordText = trim(string.sub(lines[index], 1, #lines[index] - #action))
            local keywords = {}
            for word in string.gmatch(keywordText, "[^,]+") do
                word = trim(word)
                for known, _ in pairs(GameSystem.abilityKeywords or {}) do
                    if string.lower(known) == string.lower(word) then
                        keywords[#keywords + 1] = known
                    end
                end
            end
            table.sort(keywords)
            values.keywords = keywords
            values.action = OptionByText("action", action)
            read[#read + 1] = "keywords and action"
            index = index + 1
            break
        end
        flavor[#flavor + 1] = lines[index]
        index = index + 1
    end
    if #flavor > 0 then
        values.flavor = table.concat(flavor, " ")
        read[#read + 1] = "flavor"
    end

    --distance and target: "Melee 1 One creature", "Ranged 10 Two enemies", "3 burst Each enemy in the area", "Self".
    if index <= #lines then
        local line = lines[index]
        local lower = string.lower(line)
        local found = true
        local melee = string.match(lower, "^melee (%d+)")
        local ranged = string.match(lower, "^ranged (%d+)")
        local burst = string.match(lower, "^(%d+) burst")
        if melee ~= nil then
            values.distance, values.range = "melee", tonumber(melee)
        elseif ranged ~= nil then
            values.distance, values.range = "ranged", tonumber(ranged)
        elseif burst ~= nil then
            values.distance, values.range = "burst", tonumber(burst)
        elseif string.find(lower, "^self") ~= nil then
            values.distance = "self"
        else
            found = false
        end
        if found then
            local count = string.match(lower, "(%a+) %a+s?%s*$")
            if count == nil or COUNT_WORDS[count] == nil then
                --"One creature or object": the count is before the first of the two.
                count = string.match(lower, "(%a+) %a+s? or objects?%s*$")
            end
            if count ~= nil and COUNT_WORDS[count] ~= nil then
                values.count = COUNT_WORDS[count]
            end
            local object = string.find(lower, "object") ~= nil
            if object and string.find(lower, "creature") ~= nil then
                values.target = "creatureorobject"
            elseif object then
                values.target = "object"
            elseif string.find(lower, "enem") ~= nil then
                values.target = "enemy"
            elseif string.find(lower, "all[yi]") ~= nil then
                values.target = "ally"
            elseif string.find(lower, "creature") ~= nil then
                values.target = "creature"
            end
            read[#read + 1] = "distance and target"
            index = index + 1
        end
    end

    --the rest: a power roll with its three tiers, and labelled paragraphs ("Effect:", "Strained:").
    local rollAdded = nil
    local tiers = {}
    local paragraphs = {}
    local current = nil
    --the tier the last line went to, so a tier the page wrapped onto two lines stays whole.
    local lastTier = nil
    for i = index, #lines do
        local line = lines[i]
        local added = string.match(line, "^[Pp]ower [Rr]oll%s*%+%s*(.-)%s*:?$")
        local tierIndex, tierText = nil, nil
        for tier, marks in ipairs(TIER_MARKS) do
            for _, mark in ipairs(marks) do
                local markStart, markEnd = string.find(line, mark)
                if markStart ~= nil then
                    tierIndex, tierText = tier, trim(string.sub(line, markEnd + 1))
                    break
                end
            end
            if tierIndex ~= nil then
                break
            end
        end
        local label, rest = string.match(line, "^(%u[%a ]-):%s*(.*)$")
        --a wrapped tier goes on in lower case, or after a tier that broke off at a ";" or ",".
        local continuesTier = lastTier ~= nil and tiers[lastTier] ~= nil and tierIndex == nil and added == nil
            and (label == nil or #label > 24) and (string.find(line, "^%l") ~= nil or string.find(tiers[lastTier], "[;,%-]$") ~= nil)
        if added ~= nil then
            rollAdded = added
            current = nil
            lastTier = nil
        elseif tierIndex ~= nil and rollAdded ~= nil then
            tiers[tierIndex] = tierText
            current = nil
            lastTier = tierIndex
        elseif continuesTier and lastTier ~= nil then
            tiers[lastTier] = tiers[lastTier] .. " " .. line
        elseif label ~= nil and #label <= 24 then
            lastTier = nil
            --"Effect:" is the card's first paragraph without a label; others keep theirs in bold.
            current = { label = string.lower(label) ~= "effect" and label or nil, text = rest }
            paragraphs[#paragraphs + 1] = current
        elseif current ~= nil then
            --a line wrapped by the book continues its paragraph.
            current.text = current.text .. " " .. line
        else
            lastTier = nil
            current = { text = line }
            paragraphs[#paragraphs + 1] = current
        end
    end

    local blocks = {}
    if rollAdded ~= nil then
        local step = PowerRollStep(rollAdded, tiers)
        if step ~= nil then
            blocks[#blocks + 1] = step
            read[#read + 1] = "power roll"
        end
    end
    if #paragraphs > 0 then
        local texts = {}
        for _, paragraph in ipairs(paragraphs) do
            texts[#texts + 1] = paragraph.label ~= nil and string.format("**%s:** %s", paragraph.label, paragraph.text) or paragraph.text
        end
        values.effect = table.concat(texts, "\n\n")
        read[#read + 1] = "effect text (on the card)"
    end

    SetValues(model, values)
    model.blocks = blocks
    return "Read: " .. table.concat(read, ", ") .. "."
end

--- Every line of the tooltip the author can type over. Only the wording changes,
--- never the ability: the name, flavor and effect text are the ability's own
--- text; distance and target use the game's override fields; every other line
--- goes to the display-only cardText. Lines are found by how the card draws them.
--- @param saved table the copy the tooltip was drawn from
--- @return table[]
local function CardLines(saved)
    local name = tostring(Block.FieldValue(saved, "name") or "")
    local flavor = tostring(Block.FieldValue(saved, "flavor") or "")
    local description = trim(tostring(Block.FieldValue(saved, "description") or ""))
    local effectLabel = tostring(Block.FieldValue(saved, "effectLabel") or "Effect")
    local keywords = {}
    for keyword, on in pairs(Block.FieldValue(saved, "keywords") or {}) do
        if on then
            keywords[#keywords + 1] = ActivatedAbility.CanonicalKeyword(keyword)
        end
    end
    table.sort(keywords)
    local rangeText, targetText = "", ""
    pcall(function() rangeText = saved:DescribeRange(nil) end)
    pcall(function() targetText = saved:DescribeTarget(nil) end)
    --what the game would say without the author's wording, so the card can
    --highlight the words they changed. nil when there is no override.
    local function Generated(field, describe)
        local override = rawget(saved, field)
        if type(override) ~= "string" or string.find(override, "%S") == nil then
            return nil
        end
        local generated = nil
        pcall(function()
            saved[field] = ""
            generated = describe()
        end)
        saved[field] = override
        return generated
    end
    local rangeGenerated = Generated("rangeTextOverride", function() return saved:DescribeRange(nil) end)
    local targetGenerated = Generated("targetTextOverride", function() return saved:DescribeTarget(nil) end)

    --A card line the author can type over without changing the ability: the words
    --go to the display-only cardText, and the card highlights what differs from
    --the generated words. Typing nothing goes back to them.
    local overrides = rawget(saved, "cardText") or {}
    local function CardLine(key, generated, what, format)
        local override = overrides[key]
        local overridden = type(override) == "string" and string.find(override, "%S") ~= nil
        local value = overridden and override or generated
        return {
            value = value,
            what = what .. " (only the card's wording; empty goes back to the generated words)",
            match = { format ~= nil and format(value) or value },
            generated = overridden and generated or nil,
            apply = function(model, text)
                local map = {}
                for line, words in pairs(model.values.cardText or {}) do
                    map[line] = words
                end
                map[key] = text ~= generated and text or nil
                model.values.cardText = map
            end,
        }
    end
    local keywordText = "-"
    if #keywords > 0 then
        keywordText = table.concat(keywords, ", ")
    end
    --the kind of ability as the card words it ("Signature Ability", "Maneuver").
    local category = tostring(Block.FieldValue(saved, "categorization") or "")
    pcall(function() category = saved:AbilityTypeDescription() end)
    local actionText = nil
    for _, option in ipairs(Block.SlotOptions(SLOTS.action) or {}) do
        if option.id == Block.FieldValue(saved, "actionResourceId") then
            actionText = option.text
        end
    end

    local lines = {
        {
            value = name,
            what = "name",
            prefix = "<b>" .. name .. "</b>",
            apply = function(model, text)
                model.values.name = text
            end,
        },
        CardLine("category", category, "kind of ability", function(text) return "<b>" .. text .. "</b>" end),
        { slot = "flavor", value = flavor, what = "flavor", empty = "+ flavor", multiline = true, match = { string.format("<i>%s</i>", flavor) } },
        CardLine("keywords", keywordText, "keywords"),
    }
    if actionText ~= nil then
        lines[#lines + 1] = CardLine("action", actionText, "action")
    end
    lines[#lines + 1] = {
        value = rangeText,
        what = "distance wording (empty goes back to the generated words)",
        match = { rangeText },
        generated = rangeGenerated,
        apply = function(model, text)
            model.values.rangeText = text
        end,
    }
    lines[#lines + 1] = {
        value = targetText,
        what = "target wording (empty goes back to the generated words)",
        match = { string.format("<b></b> <i>%s</i>", targetText) },
        generated = targetGenerated,
        apply = function(model, text)
            model.values.targetText = text
        end,
    }

    --the power roll: its characteristic, then each tier's text (the rules themselves).
    local roll = nil
    for _, behavior in ipairs(Block.FieldValue(saved, "behaviors") or {}) do
        if roll == nil and Block.FieldValue(behavior, "typeName") == "ActivatedAbilityPowerRollBehavior" then
            roll = behavior
        end
    end
    if roll ~= nil then
        --the words after "Power Roll" ("+ Might"), as the card draws them.
        local rollLine = ""
        pcall(function() rollLine = saved:GetPowerRollDisplay(nil) end)
        local rollWords = string.match(rollLine, "^<b>Power Roll</b>%s*(.-)%s*$")
        if rollWords ~= nil and rollWords ~= "" then
            local line = CardLine("roll", rollWords, "power roll")
            line.match = nil
            line.prefix = "<b>Power Roll</b>"
            lines[#lines + 1] = line
        end
        local tiers = Block.FieldValue(roll, "tiers") or {}
        for i = 1, 3 do
            local tierText = tostring(tiers[i] or "")
            if tierText ~= "" then
                lines[#lines + 1] = CardLine("tier" .. i, tierText, "tier " .. i .. " text")
            end
        end
    end

    lines[#lines + 1] = {
        slot = "effect",
        value = description,
        what = "effect text",
        empty = "+ effect text",
        multiline = true,
        match = description ~= "" and { "<b>" .. effectLabel .. ": </b>" .. description, description } or nil,
    }
    return lines
end

--- The notes under the automation level: what does and doesn't work yet. Shown for
--- every level but "not automated", as the Advanced editor does. Shared with triggers.
--- @type BlockHeaderRow
local AUTOMATION_NOTES_ROW = {
    id = "automationNotes",
    input = { field = "automationNotes", what = "automation notes", placeholder = "What works, and what doesn't yet..." },
    when = function(values)
        return values.automation ~= nil and values.automation ~= 1
    end,
}

--- @type BlockHost
local ABILITY_HOST = {
    id = "ability",
    upload = UploadOwner,
    locate = Locate,
    title = "Edit Ability",
    claims = function(record)
        return TypeNameOf(record) == "ActivatedAbility"
    end,
    fields = FIELDS,
    stepsField = "behaviors",
    lists = { requirements = REQUIREMENTS },
    advancedBlock = "ability.advanced",
    records = TableAbilities,
    stepName = StepName,
    sections = {
        {
            id = "what",
            title = "What it is",
            rows = {
                { id = "name", sentence = { { slot = "name" }, " is a ", { slot = "category" }, " that takes a ", { slot = "action" } }, slots = SLOTS },
                {
                    id = "cost",
                    sentence = { "which costs ", { slot = "cost" }, " ", { slot = "resource" } },
                    slots = SLOTS,
                    when = function(values) return values.resource ~= nil and values.resource ~= "none" end,
                },
                {
                    --with no resource the amount means nothing ("costs 1 nothing"); picking one shows it.
                    id = "free",
                    sentence = { "which costs ", { slot = "resource" } },
                    slots = SLOTS,
                    when = function(values) return values.resource == nil or values.resource == "none" end,
                },
                { id = "keywords", sentence = { "has the keywords ", { slot = "keywords" } }, slots = SLOTS },
                { id = "effectLabel", sentence = { "and its card text is headed ", { slot = "effectLabel" } }, slots = SLOTS },
                {
                    id = "nolimit",
                    sentence = { "and has ", { slot = "limit" } },
                    slots = SLOTS,
                    when = function(values) return values.limit == nil or values.limit == "none" end,
                },
                {
                    id = "limit",
                    sentence = { "and can only be used ", { slot = "charges" }, " ", { slot = "limit" } },
                    slots = SLOTS,
                    when = function(values) return values.limit ~= nil and values.limit ~= "none" end,
                },
            },
        },
        {
            id = "who",
            title = "Who it targets",
            rows = {
                { id = "distance", sentence = { "Distance: ", { slot = "distance" }, " ", { slot = "range" } }, slots = SLOTS },
                --an area hits everyone in it who qualifies, so it has no count to set.
                {
                    id = "target",
                    sentence = { "Target: ", { slot = "count" }, " ", { slot = "target" } },
                    slots = SLOTS,
                    when = function(values) return not AREA_DISTANCES[values.distance] end,
                },
                {
                    id = "targetArea",
                    sentence = { "Target: each ", { slot = "target" }, " in the area" },
                    slots = SLOTS,
                    when = function(values) return AREA_DISTANCES[values.distance] == true end,
                },
                {
                    id = "targetsAre",
                    sentence = { "Targets are ", { slot = "targetsAre" } },
                    slots = SLOTS,
                    --only an ability with more than one target can pick them one at a time.
                    when = function(values)
                        return values.targetsAre == "sequential" or tostring(values.count) ~= "1"
                    end,
                },
                --the target filter: the game skips any creature that fails it (a bare name is the target's).
                { id = "filter", sentence = { "Only affects a creature if ", { slot = "filter" } }, slots = SLOTS },
            },
        },
        { id = "req", title = "Only usable if", optional = true, stack = "requirements", fits = "requirement", stackAddText = "add requirement" },
        { id = "used", title = "When it's used", stack = "blocks", fits = "step", stackAddText = "add block" },
    },
    --the add row at the end of each list inside a block, by the kind of list.
    addTexts = {
        step = "add block",
        tier = "add result",
        option = "add option",
        optiontargets = "targets differently",
    },
    --The shelf's order: the most-used blocks first, then every block by category,
    --categories by how much the compendium uses them and blocks within each by use.
    shelfCommon = {
        "ability.powerroll", "tier.potency",
        "ability.damage",
        "ability.rule", "tier.condition", "tier.forced",
        "ability.newability",
        "ability.applyeffect", "ability.durationeffect",
        "ability.onlyif", "ability.choose",
        "ability.endeffects",
        "ability.aura", "ability.summon",
        "ability.resource",
        "ability.relocate",
    },
    --The flavor and effect text are typed over on the tooltip itself, where they
    --are drawn as the game draws them ("<i>flavor</i>", "<b>Effect: </b>...").
    cardLines = function(saved)
        return CardLines(saved)
    end,
    --"Quick start" above What it is, while the ability has no steps.
    templates = {
        label = "Quick start",
        items = ABILITY_STARTERS,
        paste = PasteAbility,
        --the paste box's words: what PasteAbility reads, and an ability as the book prints it.
        pasteHelp = "Copy an ability from a book, PDF or statblock. Its name, cost, keywords, distance, target and power roll become blocks; its effect text goes on the card.",
        pastePlaceholder = "Raise Hell 5 Insight\nYou rush through your enemies, leaving a blazing trail behind.\nMagic, Melee, Weapon Main action\nSelf Self\nEffect: ...",
    },
    --Draw Steel examples in the Block Editor's amount and test pickers (the trigger host uses them too).
    pickerWords = {
        testValue = "2 when Target.Winded else 1",
        testExample = "2 if the target is winded, otherwise 1",
        levelSearch = "echelon",
        statSearch = "characteristic",
        amountSearch = "What should it be based on? e.g. level, might",
        testSearch = "Search requirements (prone, enemy, level...)",
    },
    --how much the app runs it, beside the card that shows it.
    cardRows = {
        { id = "automation", sentence = { "This ability is ", { slot = "automation" } }, slots = SLOTS, hint = "The level of automation is noted to players." },
        AUTOMATION_NOTES_ROW,
    },
    --names the shelf uses for the blocks that only go in one kind of list.
    listNames = { tier = "a power roll", option = "Choose one when used", optiontargets = "an option", requirement = "Only usable if" },
    shelfCategories = {
        { title = "Power roll", group = "rolls", blocks = { "ability.powerroll", "tier.potency" } },
        { title = "Harm", group = "harm", blocks = { "ability.damage", "tier.damage", "tier.addeddamage", "ability.destroy" } },
        { title = "Hinder", group = "conditions", blocks = { "ability.rule", "tier.condition", "tier.forced", "ability.riders" } },
        { title = "Abilities", group = "abilities", blocks = { "ability.newability", "ability.invokenamed", "ability.invokestandard", "ability.customtrigger" } },
        { title = "Effects", group = "effects", blocks = { "ability.applyeffect", "tier.effect", "ability.durationeffect", "ability.removeeffect" } },
        { title = "Logic", group = "logic", blocks = { "ability.onlyif", "ability.ontier", "ability.strained", "ability.choose", "ability.option", "ability.optiontargets", "ability.requirement", "ability.delay", "ability.addtargets", "ability.remember" } },
        { title = "Help", group = "help", blocks = { "ability.endeffects", "ability.heal", "ability.tempstamina", "tier.surges" } },
        { title = "Create", group = "areas", blocks = { "ability.aura", "ability.summon" } },
        { title = "Resources", group = "resources", blocks = { "ability.resource" } },
        { title = "Move", group = "movement", blocks = { "ability.relocate" } },
        { title = "Display", group = "display", blocks = { "ability.floattext", "tier.note" } },
    },
    card = function(model, record)
        local values = model.values or {}
        local title = Text(model, "name")
        local cost = tonumber(values.cost) or 0
        --a cost only means something with a resource to pay it in ("1 nothing" otherwise).
        if cost > 0 and values.resource ~= nil and values.resource ~= "none" then
            title = string.format("%s (%d %s)", title, cost, Text(model, "resource"))
        end
        local action = Text(model, "action")
        --- @type BlockCard
        local card = {
            title = title,
            flavor = values.flavor,
            --the book's tier marks: these characters in the Draw Steel glyph font.
            tierMarks = { "!", "@", "#" },
            tierMarkFont = "DrawSteelGlyphs",
            rows = {
                { left = Text(model, "keywords"), right = string.upper_first(action), bold = true },
                {
                    left = CardDistance(model, record),
                    leftIcon = "triangle",
                    right = CardTarget(model, record),
                    rightIcon = "target",
                },
            },
        }
        --the first power roll block, wherever it sits (it may be inside a wrapper).
        local roll = FindBlock(model.blocks, "ability.powerroll")
        if roll ~= nil then
            card.roll = string.format("Power Roll + %s:", ActivatedAbilityPowerRollBehavior.BlockRollWord(roll))
            card.tiers = {}
            for i, text in ipairs(ActivatedAbilityPowerRollBehavior.BlockTierTexts(roll)) do
                card.tiers[i] = { parts = TierParts(text) }
            end
        else
            --a roll no block reads (2d10 + Reason Modifier, ...): the card reads the saved roll.
            for _, behavior in ipairs(record ~= nil and rawget(record, "behaviors") or {}) do
                if TypeNameOf(behavior) == "ActivatedAbilityPowerRollBehavior" then
                    local savedRoll = tostring(rawget(behavior, "roll") or "")
                    local dice, added = Block.SplitRoll(savedRoll)
                    card.roll = (dice == "2d10" and ("Power Roll + " .. tostring(added)) or savedRoll) .. ":"
                    card.tiers = {}
                    for i, tier in ipairs(rawget(behavior, "tiers") or {}) do
                        card.tiers[i] = { parts = TierParts(tostring(tier)) }
                    end
                    break
                end
            end
        end
        local effect = type(values.effect) == "string" and values.effect or ""
        --with no description, each option with card text reads as the book prints it
        --("Spend 1 Ferocity: ..."); a description already holds them.
        local chooser = string.find(effect, "%S") == nil and FindBlock(model.blocks, "ability.choose") or nil
        for _, option in ipairs(chooser ~= nil and (chooser.bodies or {}).options or {}) do
            local optionValues = option.values or {}
            local rules = tostring(optionValues.rules or "")
            --imported abilities often print the options in their effect already.
            if rules ~= "" and string.find(effect, rules, 1, true) == nil then
                local name = tostring(optionValues.name or "")
                local line = name ~= "" and string.format("%s: %s", name, rules) or rules
                effect = effect ~= "" and (effect .. "\n" .. line) or line
            end
        end
        if effect ~= "" then
            card.paragraphs = EffectParagraphs(effect, tostring((model.values or {}).effectLabel or "Effect"))
        end
        return card
    end,
    checks = function(model, record)
        --- @type BlockCheck[]
        local result = {}
        local advanced = CountBlocks(model.blocks, "ability.advanced")
        if advanced > 0 then
            local text = advanced == 1 and "One step can only be changed in the Advanced editor."
                or string.format("%d steps can only be changed in the Advanced editor.", advanced)
            result[#result + 1] = { severity = "warning", text = text }
        end
        local words = CountBlocks(model.blocks, Block.TIER_TEXT_BLOCK)
        if words > 0 then
            local text = words == 1 and "One part of the tier text is words no block reads yet: it is kept as written."
                or string.format("%d parts of the tier text are words no block reads yet: they are kept as written.", words)
            result[#result + 1] = { severity = "warning", text = text }
        end
        local afterNote, bare = TierProblems(model.blocks)
        if afterNote > 0 then
            local text = afterNote == 1 and "A result has blocks after Card text only: the game reads nothing after it, so they will not run. Move it to the end of its result."
                or string.format("%d results have blocks after Card text only: the game reads nothing after it, so they will not run. Move it to the end of its result.", afterNote)
            result[#result + 1] = { severity = "warning", text = text }
        end
        if bare > 0 then
            local text = bare == 1 and "An Apply condition block has no duration: the game does not apply that condition without one."
                or string.format("%d Apply condition blocks have no duration: the game does not apply those conditions without one.", bare)
            result[#result + 1] = { severity = "warning", text = text }
        end
        local untested = 0
        for _, requirement in ipairs(model.requirements or {}) do
            if string.find(tostring((requirement.values or {}).test or ""), "%S") == nil then
                untested = untested + 1
            end
        end
        if untested > 0 then
            local text = untested == 1 and "A requirement has nothing to check yet: it stops nothing, and a new one is not saved until it has one."
                or string.format("%d requirements have nothing to check yet: they stop nothing, and a new one is not saved until it has one.", untested)
            result[#result + 1] = { severity = "warning", text = text }
        end
        local unnamed = 0
        local chooser = FindBlock(model.blocks, "ability.choose")
        for _, option in ipairs(chooser ~= nil and (chooser.bodies or {}).options or {}) do
            if tostring((option.values or {}).name or "") == "" then
                unnamed = unnamed + 1
            end
        end
        if unnamed > 0 then
            local text = unnamed == 1 and "An option has no name: players pick options by name when they use the ability."
                or string.format("%d options have no name: players pick options by name when they use the ability.", unnamed)
            result[#result + 1] = { severity = "warning", text = text }
        end
        if chooser ~= nil and #((chooser.bodies or {}).options or {}) < 2 then
            result[#result + 1] = { severity = "warning", text = "Choose one when used needs at least two options to be a choice." }
        end
        --a round-trip failure is for whoever builds the editor, so only they see it.
        if model.savesUnchanged == false and rawget(_G, "BlockEditor") ~= nil and BlockEditor.SimpleEnabled() then
            result[#result + 1] = { severity = "danger", text = "Saving would change this ability: report it as a Block Editor bug." }
        end
        return result
    end,
    order = 20,
}
Block.RegisterHost(ABILITY_HOST)

--- What the trigger host (MCDMTriggerBlocks.lua) shares with the ability host:
--- the field helpers, the header slots, and finding, saving and listing records.
--- @class AbilityBlocks
AbilityBlocks = {
    --- @type fun(record: table, fieldName: string, value: any, original: any)
    Set = Set,
    --- @type fun(fieldName: string, default: any): BlockField
    PlainField = PlainField,
    Slots = SLOTS,
    Fields = FIELDS,
    AutomationNotesRow = AUTOMATION_NOTES_ROW,
    --- @type fun(): string[]
    Tables = AbilityTables,
    --- @type fun(record: ActivatedAbility|CharacterModifier): boolean
    UploadOwner = UploadOwner,
    --- @type fun(record: ActivatedAbility|CharacterModifier): table|nil
    Locate = Locate,
    --- @type fun(step: ActivatedAbilityBehavior): string
    StepName = StepName,
    --where a record is stored: the row it was listed from, or the one holding its guid and name.
    --- @type fun(record: ActivatedAbility|CharacterModifier): {tableid: string, key: string, path: any[]}|nil
    SourceOf = SourceOf,
    --the ability host as registered, for its shelf and add-row words.
    Host = ABILITY_HOST,
    --finding records: walking the tables' rows, and each monster's abilities.
    --- @type fun(root: any, maxDepth: integer, visit: (fun(obj: table, path: any[], parent: table|nil, key: any): boolean), seen?: table<any, boolean>)
    WalkRecord = WalkRecord,
    --- @type fun(maxDepth: integer, visit: (fun(obj: table, path: any[], source: {tableid: string, key: any, where: string}): boolean), seen?: table<any, boolean>)
    WalkTables = WalkTables,
    --- @type fun(visit: fun(properties: creature, name: string|nil): boolean|nil)
    EachMonster = EachMonster,
    --- @type fun(properties: creature): table[]
    MonsterAbilities = MonsterAbilities,
    --a role of a test's scope by id, else its first (the trigger file's tests have their own roles).
    --- @type fun(id: string|nil, scope: BlockTestScope|nil): BlockTestRole
    Role = Role,
    --a test wrapped in "not": taking it off, putting it on, and its yes/no slot.
    --- @type fun(node: BlockFormulaNode): BlockFormulaNode, boolean
    UnwrapNot = UnwrapNot,
    --- @type fun(node: BlockFormulaNode, negate: boolean): BlockFormulaNode
    MaybeNot = MaybeNot,
    --- @type fun(yes: string, no: string): BlockSlot
    YesNoSlot = YesNoSlot,
    --the comparisons a number test offers, as slot options, and how one is written back.
    COMPARE_OPS = COMPARE_OPS,
    --- @type fun(values: table, node: BlockFormulaNode|nil, left: BlockFormulaNode): BlockFormulaNode
    WriteCompare = WriteCompare,
}

--- Remembers where a listed record is stored, so saving goes back to that row
--- (several rows can hold records with the same guid). Nil forgets it.
--- @param record table
--- @param source {tableid: string, key: string, path: any[]}|nil
function AbilityBlocks.RememberSource(record, source)
    g_sources[record] = source
end
