local mod = dmhub.GetModLoading()

--The Block Editor's trigger host. A trigger is saved as one of two modifiers: a triggered
--ability ("ta": it happens after an event) or a power roll trigger ("prt": it changes a
--roll while it is made). Both open into the same editor values here.

--- @class TriggerBlocks
TriggerBlocks = {}

--- An event entry with the id each Draw Steel record kind saves it as.
--- @class DSBlockTrigger: BlockTrigger
--- @field ta? string the triggered ability event id ("losehitpoints"); nil when that kind has no such event
--- @field prt? string the power roll trigger event id ("takedamage"); nil when that kind has no such event

--In a power roll trigger's formulas, a plain name and Triggerer are the trigger's owner.
--The creature that set it off is Caster or Target, depending on the event.

--- The merged event list, in menu order, by group, most used first within each group.
--- "Most used" holds the nine used most, so the menu opens on them.
--- ta / prt: the id each record kind saves (nil: that kind has no such event).
--- @type {id: string, you: string, other: string, ta?: string, prt?: string, group: string}[]
local EVENTS = {
    { id = "damaged", you = "take damage", other = "takes damage", ta = "losehitpoints", prt = "takedamage", group = "Most used" },
    { id = "startturn", you = "start your turn", other = "starts their turn", ta = "beginturn", group = "Most used" },
    { id = "endturn", you = "end your turn", other = "ends their turn", ta = "endturn", group = "Most used" },
    { id = "dies", you = "die", other = "dies", ta = "creaturedeath", group = "Most used" },
    { id = "dealsdamage", you = "deal damage", other = "deals damage", ta = "dealdamage", prt = "dealdamage", group = "Most used" },
    { id = "condition", you = "gain a condition", other = "gains a condition", ta = "inflictcondition", group = "Most used" },
    { id = "drawsteel", you = "roll initiative", other = "rolls initiative", ta = "rollinitiative", group = "Most used" },
    { id = "zero", you = "drop to 0 Stamina", other = "drops to 0 Stamina", ta = "zerohitpoints", group = "Most used" },
    { id = "usesability", you = "use an ability", other = "uses an ability", ta = "useability", group = "Most used" },

    --two events, not one: the triggered ability's fires for any ability, the power roll trigger's for a strike.
    { id = "targeted", you = "are targeted by an ability", other = "is targeted by an ability", ta = "targetwithability", group = "Strikes and rolls" },
    { id = "struck", you = "are targeted by a strike", other = "is targeted by a strike", prt = "strike", group = "Strikes and rolls" },
    { id = "rolls", you = "make a power roll", other = "makes a power roll", ta = "rollpower", prt = "powerroll", group = "Strikes and rolls" },
    { id = "attack", you = "attack an enemy", other = "attacks an enemy", ta = "attack", group = "Strikes and rolls" },
    { id = "kill", you = "kill a creature", other = "kills a creature", ta = "kill", group = "Strikes and rolls" },
    { id = "attacked", you = "are attacked", other = "is attacked", ta = "attacked", group = "Strikes and rolls" },
    { id = "savefail", you = "fail a saving throw", other = "fails a saving throw", ta = "savefail", group = "Strikes and rolls" },
    { id = "reactiveroll", you = "make a reactive roll against damage", other = "makes a reactive roll against damage", ta = "saveagainstdamage", group = "Strikes and rolls" },
    { id = "miss", you = "miss with an attack", other = "misses with an attack", ta = "miss", group = "Strikes and rolls" },
    { id = "fumble", you = "fumble an attack", other = "fumbles an attack", ta = "fumble", group = "Strikes and rolls" },

    { id = "finishmove", you = "finish moving", other = "finishes moving", ta = "finishmove", group = "Movement" },
    { id = "forcemoved", you = "are force moved", other = "is force moved", ta = "forcemove", prt = "forcemoved", group = "Movement" },
    { id = "movethrough", you = "move through a creature's space", other = "moves through a creature's space", ta = "movethrough", group = "Movement" },
    { id = "move", you = "start moving", other = "starts moving", ta = "move", group = "Movement" },
    { id = "fall", you = "land from a fall", other = "lands from a fall", ta = "fall", group = "Movement" },
    { id = "collide", you = "collide with a creature or object", other = "collides with a creature or object", ta = "collide", group = "Movement" },
    { id = "teleport", you = "teleport", other = "teleports", ta = "teleport", group = "Movement" },
    { id = "departadjacent", you = "move away from a creature", other = "moves away from a creature", ta = "departadjacent", group = "Movement" },
    { id = "leaveadjacent", you = "have a creature move away from you", other = "has a creature move away from them", ta = "leaveadjacent", group = "Movement" },
    { id = "leaveadjacentorshift", you = "have a creature move or shift away from you", other = "has a creature move or shift away from them", ta = "leaveadjacentorshift", group = "Movement" },
    { id = "fallenon", you = "have a creature land on you from a fall", other = "has a creature land on them from a fall", ta = "fallenon", group = "Movement" },
    { id = "forcemoves", you = "force move a creature", other = "force moves a creature", prt = "forcemove", group = "Movement" },
    { id = "teleportmove", you = "teleport as movement", other = "teleports as movement", ta = "teleportmove", group = "Movement" },
    { id = "wallbreak", you = "break through a wall", other = "breaks through a wall", ta = "wallbreak", group = "Movement" },

    { id = "startround", you = "a round starts", other = "a round starts", ta = "beginround", group = "Turns, rounds and combat" },
    { id = "endcombat", you = "combat ends", other = "combat ends", ta = "endcombat", group = "Turns, rounds and combat" },
    { id = "prestartturn", you = "are about to start your turn", other = "is about to start their turn", ta = "prestartturn", group = "Turns, rounds and combat" },
    { id = "endround", you = "a round ends", other = "a round ends", ta = "endround", group = "Turns, rounds and combat" },

    { id = "dying", you = "become dying", other = "becomes dying", ta = "dying", group = "Stamina" },
    { id = "winded", you = "become winded", other = "becomes winded", ta = "winded", group = "Stamina" },
    { id = "regainstamina", you = "regain Stamina", other = "regains Stamina", ta = "regainhitpoints", group = "Stamina" },
    { id = "gaintempstamina", you = "gain temporary Stamina", other = "gains temporary Stamina", ta = "gaintempstamina", group = "Stamina" },

    { id = "custom", you = "set off a custom trigger", other = "sets off a custom trigger", ta = "custom", group = "Abilities" },
    { id = "finishability", you = "finish using an ability", other = "finishes using an ability", ta = "finishability", group = "Abilities" },
    { id = "casting", you = "start using an ability", other = "starts using an ability", prt = "casting", group = "Abilities" },
    { id = "usetriggered", you = "use a triggered action", other = "uses a triggered action", ta = "usetriggeredaction", group = "Abilities" },
    { id = "usesignature", you = "use a signature strike or area ability", other = "uses a signature strike or area ability", ta = "castsignature", group = "Abilities" },
    { id = "linked", you = "set off a linked trigger", other = "sets off a linked trigger", ta = "linkedtrigger", group = "Abilities" },

    { id = "endrespite", you = "finish a respite", other = "finishes a respite", ta = "endrespite", group = "Resources and respites" },
    { id = "useresource", you = "use a resource", other = "uses a resource", ta = "useresource", group = "Resources and respites" },
    { id = "gainresource", you = "gain a resource", other = "gains a resource", ta = "gainresource", group = "Resources and respites" },
    { id = "startrespite", you = "start a respite", other = "starts a respite", ta = "startrespite", group = "Resources and respites" },
    { id = "earnvictory", you = "earn a Victory", other = "earns a Victory", ta = "earnvictory", group = "Resources and respites" },

    { id = "placed", you = "are placed on the map", other = "is placed on the map", ta = "placedonmap", group = "Minions and objects" },
    { id = "squadminions", you = "lose minions from your squad", other = "loses minions from their squad", ta = "squadminiondeaths", group = "Minions and objects" },
    { id = "pressureplate", you = "step on a pressure plate", other = "steps on a pressure plate", ta = "pressureplate", group = "Minions and objects" },
    { id = "pressureplateoff", you = "step off a pressure plate", other = "steps off a pressure plate", ta = "pressureplateoff", group = "Minions and objects" },
    { id = "objectdestroyed", you = "are destroyed (objects)", other = "is destroyed (objects)", ta = "objectdestroyed", group = "Minions and objects" },
    { id = "objectturnstart", you = "any turn starts (objects)", other = "any turn starts (objects)", ta = "objectturnstart", group = "Minions and objects" },
    { id = "objectturnend", you = "any turn ends (objects)", other = "any turn ends (objects)", ta = "objectturnend", group = "Minions and objects" },
}

--- Who sets a trigger off, and what each record kind saves it as (nil: that
--- kind cannot say it).
--- @type {id: string, text: string, ta?: string, prt?: string}[]
local WHO = {
    { id = "self", text = "you", ta = "self", prt = "self" },
    { id = "selfally", text = "you or an ally", ta = "selfandallies", prt = "selforally" },
    { id = "ally", text = "an ally", ta = "allies", prt = "ally" },
    { id = "enemy", text = "an enemy", ta = "enemy", prt = "enemy" },
    { id = "any", text = "any creature", ta = "any", prt = "anycreature" },
    { id = "otherheroes", text = "another hero", ta = "otherheroes" },
    { id = "selfandheroes", text = "you or another hero", ta = "selfandheroes" },
    { id = "other", text = "another creature", ta = "other" },
}

--- The record kind a trigger modifier is: "ta" (triggered ability), "prt"
--- (power roll trigger) or nil (not a trigger).
--- @param record table
--- @return string|nil
function TriggerBlocks.Kind(record)
    local behavior = nil
    pcall(function() behavior = rawget(record, "behavior") end)
    if behavior == "trigger" and type(rawget(record, "triggeredAbility")) == "table" then
        return "ta"
    elseif behavior == "powertabletrigger" then
        return "prt"
    end
    return nil
end

--- The engine's events, by id (TriggeredAbility.triggers, which RegisterTrigger
--- calls add to as well).
--- @return table<string, table>
local function EngineEvents()
    local result = {}
    local list = rawget(_G, "TriggeredAbility") ~= nil and TriggeredAbility.triggers or nil
    for _, entry in ipairs(list or {}) do
        if type(entry) == "table" and type(entry.id) == "string" then
            result[entry.id] = entry
        end
    end
    return result
end

--- An engine event's symbols in the editor's shape, by symbol id.
--- @param engine table|nil
--- @return table<string, {name: string, type: string, desc?: string, prose?: string, options?: string}>|nil
local function Symbols(engine)
    if engine == nil or type(engine.symbols) ~= "table" then
        return nil
    end
    local result = {}
    for key, def in pairs(engine.symbols) do
        if type(def) == "table" then
            local name = def.name
            if (name == nil or name == "") and type(key) == "string" then
                name = key
            end
            result[tostring(key)] = {
                name = tostring(name),
                type = tostring(def.type or ""),
                desc = def.desc,
                prose = def.prose ~= "" and def.prose or nil,
                options = def.valueOptionsSource,
            }
        end
    end
    return result
end

--- Every event the editor offers: the list above with the engine's symbols, then
--- any engine event the list does not name, worded with its own name.
--- @return DSBlockTrigger[]
function TriggerBlocks.Events()
    local engine = EngineEvents()
    local result = {}
    local named = {}
    for index, event in ipairs(EVENTS) do
        local entry = {
            id = event.id,
            you = event.you,
            other = event.other,
            ta = event.ta,
            prt = event.prt,
            group = event.group,
            common = event.group == EVENTS[1].group,
            order = index,
            symbols = event.ta ~= nil and Symbols(engine[event.ta]) or nil,
        }
        if event.ta ~= nil then
            named[event.ta] = true
        end
        result[#result + 1] = entry
    end
    local extra = {}
    for id, def in pairs(engine) do
        if not named[id] then
            local words = string.lower(tostring(def.text or id))
            extra[#extra + 1] = { id = "ta:" .. id, you = words, other = words, ta = id, group = "Other", symbols = Symbols(def) }
        end
    end
    table.sort(extra, function(first, second) return first.id < second.id end)
    for _, entry in ipairs(extra) do
        entry.order = #result + 1
        result[#result + 1] = entry
    end
    return result
end

Block.RegisterSource{ id = "ds.triggers", kind = "trigger", gather = TriggerBlocks.Events }

--- The event entry a record kind's event id is, or nil when the editor has no
--- entry for it.
--- @param kind string "ta" or "prt"
--- @param engineId string
--- @return DSBlockTrigger|nil
function TriggerBlocks.EventFor(kind, engineId)
    for _, entry in ipairs(Block.All("trigger")) do
        --- @cast entry DSBlockTrigger
        if entry[kind] == engineId then
            return entry
        end
    end
    return nil
end

----------------------------------------------------------------------------
-- The record's own fields. Each reads the same value from either kind and
-- writes it back to that kind's field. A value the editor has no word for is
-- kept as "<kind>:<saved value>" and written back as it was.
----------------------------------------------------------------------------

--- A power roll trigger's power modifier (where its roll changes, cost and keywords are), or nil.
--- @param record table
--- @return table|nil
local function PowerModifier(record)
    if TriggerBlocks.Kind(record) ~= "prt" then
        return nil
    end
    local modifier = rawget(record, "powerRollModifier")
    return type(modifier) == "table" and modifier or nil
end

--- An ability a power roll trigger keeps on its power modifier, only while it is switched
--- on. The game skips one whose box is unticked, so its steps must not show as live.
--- @param record table
--- @param field string "customTrigger" or "triggerBefore"
--- @param flag string the field that switches it on
--- @return table|nil
local function SwitchedOn(record, field, flag)
    local modifier = PowerModifier(record)
    if modifier == nil or rawget(modifier, flag) ~= true then
        return nil
    end
    local inner = rawget(modifier, field)
    return type(inner) == "table" and inner or nil
end

--- The inner ability holding a trigger's steps: the triggered ability, or a power
--- roll trigger's follow-up (nil while it has none, or it is switched off).
--- @param record table
--- @return table|nil
function TriggerBlocks.Inner(record)
    if TriggerBlocks.Kind(record) == "ta" then
        local inner = rawget(record, "triggeredAbility")
        return type(inner) == "table" and inner or nil
    end
    return SwitchedOn(record, "customTrigger", "hasCustomTrigger")
end

--- The inner ability holding a power roll trigger's before-the-roll blocks, or nil
--- while it has none or it is switched off.
--- @param record table
--- @return table|nil
function TriggerBlocks.BeforeInner(record)
    return SwitchedOn(record, "triggerBefore", "hasTriggerBefore")
end

--- "Who it affects" chosen while a power roll trigger had no follow-up to hold it, by the
--- copy being saved. The follow-up is made later in the same Save and takes it then.
--- @type table<table, any>
local g_pendingAffects = setmetatable({}, { __mode = "k" })

--- Switches on a power roll trigger's follow-up in the copy being saved, when the author
--- adds its first block. One left from before (its box unticked) is used again.
--- @param result table
--- @return table|nil
local function CreateFollowUp(result)
    local modifier = PowerModifier(result)
    if modifier == nil then
        return nil
    end
    modifier.hasCustomTrigger = true
    if type(rawget(modifier, "customTrigger")) ~= "table" then
        modifier.customTrigger = TriggeredAbility.Create{ trigger = "custom", modifierCustomTrigger = true }
    end
    local affects = g_pendingAffects[result]
    g_pendingAffects[result] = nil
    if affects ~= nil then
        modifier.customTrigger.targetType = affects
    end
    return modifier.customTrigger
end

--- Switches on a power roll trigger's before-the-roll ability in the copy being saved,
--- when the author adds its first block. One left from before is used again.
--- @param result table
--- @return table|nil
local function CreateBefore(result)
    local modifier = PowerModifier(result)
    if modifier == nil then
        return nil
    end
    modifier.hasTriggerBefore = true
    if type(rawget(modifier, "triggerBefore")) ~= "table" then
        modifier.triggerBefore = TriggeredAbility.Create{ trigger = "custom" }
    end
    return modifier.triggerBefore
end

--- Where one kind of trigger keeps a field.
--- @class TriggerFieldSpec
--- @field get fun(record: table): table|nil the table holding the field (the record, or an ability inside it)
--- @field field string
--- @field default any what it reads as when not saved

--- A triggered ability's inner ability.
--- @param record table
--- @return table|nil
local function TriggeredAbilityOf(record)
    local inner = rawget(record, "triggeredAbility")
    return type(inner) == "table" and inner or nil
end

--- A field read from the triggered ability or from the power roll trigger, each
--- with its own field name and default.
--- @param ta TriggerFieldSpec
--- @param prt TriggerFieldSpec
--- @param fromSaved fun(kind: string, saved: any): any the editor's value for a saved one
--- @param toSaved fun(kind: string, value: any): any the saved value for the editor's (nil: this kind cannot save it)
--- @return BlockField
local function KindField(ta, prt, fromSaved, toSaved)
    local function Spec(record)
        local kind = TriggerBlocks.Kind(record)
        --- @type TriggerFieldSpec|nil
        local spec = nil
        if kind == "ta" then
            spec = ta
        elseif kind == "prt" then
            spec = prt
        end
        if spec == nil then
            return nil, nil, nil
        end
        return kind, spec, spec.get(record)
    end
    return {
        touches = { ta.field, prt.field },
        read = function(record)
            local kind, spec, target = Spec(record)
            if kind == nil or spec == nil then
                return nil
            end
            local saved = target ~= nil and Block.FieldValue(target, spec.field) or nil
            if saved == nil then
                saved = spec.default
            end
            return fromSaved(kind, saved)
        end,
        write = function(record, value, original)
            local kind, spec, target = Spec(record)
            if kind == nil or spec == nil or target == nil then
                return
            end
            local saved = toSaved(kind, value)
            if saved ~= nil then
                AbilityBlocks.Set(target, spec.field, saved, original ~= nil and toSaved(kind, original) or nil)
            end
        end,
    }
end

--- The record itself.
--- @param record table
--- @return table
local function RecordItself(record)
    return record
end

--- A value kept as saved when the editor has no word for it ("ta:hit").
--- @param kind string
--- @param saved any
--- @return string
local function Raw(kind, saved)
    return kind .. ":" .. tostring(saved)
end

--- The saved value inside a raw one, when it is for this kind.
--- @param kind string
--- @param value any
--- @return string|nil
local function Unraw(kind, value)
    local prefix = kind .. ":"
    if type(value) == "string" and string.sub(value, 1, #prefix) == prefix then
        return string.sub(value, #prefix + 1)
    end
    return nil
end

local FIELDS = {}

--the name players see: a triggered ability's own (its card is linked by it), else the
--modifier's. The other name follows a rename when it was the same before.
--- @type BlockField
FIELDS.name = {
    touches = { "name" },
    read = function(record)
        local inner = TriggerBlocks.Kind(record) == "ta" and TriggeredAbilityOf(record) or nil
        local name = inner ~= nil and rawget(inner, "name") or nil
        if type(name) == "string" and name ~= "" then
            return name
        end
        return Block.FieldValue(record, "name") or ""
    end,
    write = function(record, value, original)
        local inner = TriggerBlocks.Kind(record) == "ta" and TriggeredAbilityOf(record) or nil
        if inner == nil then
            --a power roll trigger's Advanced form shows its power modifier's name and keeps the two alike.
            local modifier = rawget(record, "powerRollModifier")
            if type(modifier) == "table" and rawget(modifier, "name") == rawget(record, "name") and value ~= rawget(record, "name") then
                modifier.name = value
            end
            AbilityBlocks.Set(record, "name", value, original)
            return
        end
        local innerName = rawget(inner, "name")
        if original ~= nil and rawget(record, "name") ~= original and innerName ~= original and innerName ~= "" then
            --neither name is the opened one (the record was just rebuilt as this kind, and
            --holds the old name): the rename still applies, to both when they were alike.
            if innerName == nil or rawget(record, "name") == innerName then
                record.name = value
            end
            inner.name = value
            return
        end
        if original ~= nil and rawget(record, "name") == original then
            record.name = value
        end
        if original == nil or innerName == original or innerName == "" then
            inner.name = value
        end
    end,
}

FIELDS.event = KindField(
    { get = TriggeredAbilityOf, field = "trigger", default = "losehitpoints" },
    { get = RecordItself, field = "trigger", default = "takedamage" },
    function(kind, saved)
        local entry = TriggerBlocks.EventFor(kind, tostring(saved))
        return entry ~= nil and entry.id or Raw(kind, saved)
    end,
    function(kind, value)
        local raw = Unraw(kind, value)
        if raw ~= nil then
            return raw
        end
        for _, entry in ipairs(Block.All("trigger")) do
            --- @cast entry DSBlockTrigger
            if entry.id == value then
                return entry[kind]
            end
        end
        return nil
    end
)

FIELDS.who = KindField(
    { get = TriggeredAbilityOf, field = "subject", default = "self" },
    { get = RecordItself, field = "targetType", default = "self" },
    function(kind, saved)
        for _, who in ipairs(WHO) do
            if who[kind] == saved then
                return who.id
            end
        end
        return Raw(kind, saved)
    end,
    function(kind, value)
        local raw = Unraw(kind, value)
        if raw ~= nil then
            return raw
        end
        for _, who in ipairs(WHO) do
            if who.id == value then
                return who[kind]
            end
        end
        return nil
    end
)

--- Passes a value through unchanged, for fields both kinds save alike.
--- @param kind string
--- @param value any
--- @return any
local function AsSaved(kind, value)
    return value
end

FIELDS.range = KindField(
    { get = TriggeredAbilityOf, field = "subjectRange", default = "" },
    { get = RecordItself, field = "range", default = "" },
    AsSaved, AsSaved
)

--- The two action resources a triggered ability names, by the editor's word.
--- @return table<string, string>
local function ActionIds()
    local resource = rawget(_G, "CharacterResource")
    return {
        trigger = resource ~= nil and resource.triggerResourceId or "trigger",
        free = resource ~= nil and resource.freeTriggeredActionResourceId or "free",
        passive = "none",
    }
end

FIELDS.action = KindField(
    { get = TriggeredAbilityOf, field = "actionResourceId", default = "none" },
    { get = RecordItself, field = "type", default = "trigger" },
    function(kind, saved)
        if kind == "prt" then
            if saved == "trigger" or saved == "free" or saved == "passive" then
                return saved
            end
            return Raw(kind, saved)
        end
        for word, id in pairs(ActionIds()) do
            if id == saved then
                return word
            end
        end
        return Raw(kind, saved)
    end,
    function(kind, value)
        local raw = Unraw(kind, value)
        if raw ~= nil then
            return raw
        end
        if kind == "prt" then
            return value
        end
        return ActionIds()[value]
    end
)

--who its steps happen to: the inner ability's target type (kept as saved). A power roll
--trigger with no live follow-up shows what its first steps will get: the target of an
--unticked follow-up left from before (it is reused), else "you".
local AFFECTS_FIELD = KindField(
    { get = TriggeredAbilityOf, field = "targetType", default = "self" },
    { get = TriggerBlocks.Inner, field = "targetType", default = "self" },
    AsSaved, AsSaved
)
--- @type BlockField
FIELDS.affects = {
    touches = AFFECTS_FIELD.touches,
    read = function(record)
        if TriggerBlocks.Inner(record) == nil then
            if TriggerBlocks.Kind(record) ~= "prt" then
                return nil
            end
            --shown before there are steps, so the author sees (and can change) who the
            --first block will land on, not find out in play.
            local modifier = PowerModifier(record)
            local dormant = modifier ~= nil and rawget(modifier, "customTrigger") or nil
            local saved = type(dormant) == "table" and Block.FieldValue(dormant, "targetType") or nil
            return saved or "self"
        end
        return AFFECTS_FIELD.read(record)
    end,
    write = function(record, value, original)
        if TriggerBlocks.Inner(record) == nil then
            --kept for the follow-up this Save may still make (its first block).
            if value ~= nil and TriggerBlocks.Kind(record) == "prt" then
                g_pendingAffects[record] = value
            end
            return
        end
        AFFECTS_FIELD.write(record, value, original)
    end,
}

--"Only triggers if". A power roll trigger's formula sees fewer names (see the top of this file).
FIELDS.condition = KindField(
    { get = TriggeredAbilityOf, field = "conditionFormula", default = "" },
    { get = RecordItself, field = "targetFilter", default = "" },
    AsSaved, AsSaved
)

--Which kind the record is ("ta" or "prt"), so rows can show for one kind only. The
--author changes it as "It happens [after the event | during the roll]":
--the other slots are mapped at once, and Save rebuilds the record as the other type.
FIELDS.kind = {
    touches = { "behavior" },
    reshapes = true,
    read = function(record)
        return TriggerBlocks.Kind(record)
    end,
    write = function(record, value, original)
        TriggerBlocks.ConvertTiming(record, value)
    end,
    changed = function(values, previous)
        TriggerBlocks.SwitchTimingValues(values, previous)
    end,
}

--Settings only the Advanced tab shows, which the other kind has no place for: read
--so the checks can warn that switching the timing drops them. Never written.
FIELDS.advancedOnly = {
    touches = {},
    read = function(record)
        return TriggerBlocks.AdvancedOnly(record)
    end,
    write = function(record, value, original) end,
}

--- A field codec applied to a table inside the record (the inner ability, or a
--- power roll trigger's power modifier); nil when the record has no such table.
--- @param get fun(record: table): table|nil
--- @param field BlockField
--- @return BlockField
local function Within(get, field)
    return {
        touches = field.touches,
        changed = field.changed,
        read = function(record)
            local target = get(record)
            if target == nil then
                return nil
            end
            return field.read(target)
        end,
        write = function(record, value, original)
            local target = get(record)
            if target ~= nil then
                field.write(target, value, original)
            end
        end,
    }
end

--- A triggered ability's inner ability, only for that kind.
--- @param record table
--- @return table|nil
local function TaOnly(record)
    if TriggerBlocks.Kind(record) ~= "ta" then
        return nil
    end
    return TriggeredAbilityOf(record)
end

--a triggered ability's cost, keywords and usage limit are the ability's own fields.
FIELDS.cost = Within(TaOnly, AbilityBlocks.Fields.cost)
--how much the app runs: the inner ability's level (a power roll trigger has none).
FIELDS.automation = Within(TaOnly, AbilityBlocks.Fields.automation)
FIELDS.automationNotes = Within(TaOnly, AbilityBlocks.Fields.automationNotes)
FIELDS.resource = Within(TaOnly, AbilityBlocks.Fields.resource)

--- A triggered ability's usage limit. The game reads the inner ability's
--- usageLimitOptions; the Advanced editor shows the modifier's own
--- resourceRefreshType and numCharges and copies them in, counting uses
--- against the modifier's guid. Writing keeps all three in step.
--- @param inner BlockField the ability host's limit or charges field
--- @param modifierField string the modifier's own field
--- @param key string the usageLimitOptions key
--- @return BlockField
local function TriggerLimit(inner, modifierField, key)
    local field = Within(TaOnly, inner)
    return {
        touches = field.touches,
        changed = field.changed,
        read = field.read,
        write = function(record, value, original)
            local ability = TaOnly(record)
            if ability == nil then
                return
            end
            inner.write(ability, value, original)
            local options = rawget(ability, "usageLimitOptions")
            if type(options) ~= "table" then
                return
            end
            --a new limit counts against the modifier, as the Advanced editor's does.
            local guid = rawget(record, "guid")
            if guid ~= nil and (options.resourceid == rawget(ability, "guid") or options.resourceid == nil) and options.resourceRefreshType ~= "none" then
                options.resourceid = guid
            end
            if rawget(record, modifierField) ~= options[key] then
                record[modifierField] = options[key]
            end
        end,
    }
end
FIELDS.limit = TriggerLimit(AbilityBlocks.Fields.limit, "resourceRefreshType", "resourceRefreshType")
FIELDS.charges = TriggerLimit(AbilityBlocks.Fields.charges, "numCharges", "charges")
--keywords: the inner ability's, or the power modifier's.
FIELDS.keywords = Within(function(record)
    return TaOnly(record) or PowerModifier(record)
end, AbilityBlocks.Fields.keywords)
--a power roll trigger's cost: "cost" spends Heroic Resource (or a monster's Malice), "epic" the epic resource.
FIELDS.prtResource = Within(PowerModifier, AbilityBlocks.PlainField("resourceCostType", "none"))
FIELDS.prtCost = Within(PowerModifier, AbilityBlocks.PlainField("resourceCostAmount", "1"))

--Whether a triggered ability asks the player first (`mandatory`). The engine
--stores true / false or a setting id; the editor's choices are strings, so
--true reads as "auto" and false as "ask", and any other value as itself.
FIELDS.askFirst = Within(TaOnly, {
    touches = { "mandatory" },
    read = function(ability)
        local value = Block.FieldValue(ability, "mandatory")
        if value == nil or value == true then
            return "auto"
        elseif value == false then
            return "ask"
        end
        return tostring(value)
    end,
    write = function(ability, value)
        local saved = value
        if value == "auto" then
            saved = true
        elseif value == "ask" then
            saved = false
        end
        if Block.FieldValue(ability, "mandatory") ~= saved then
            ability.mandatory = saved
        end
    end,
})

--a power roll trigger's "the roll only changes if", checked after its before-the-roll blocks run.
FIELDS.beforeCondition = {
    touches = { "powerRollModifier" },
    read = function(record)
        local modifier = PowerModifier(record)
        return modifier ~= nil and tostring(rawget(modifier, "triggerBeforeCondition") or "") or ""
    end,
    write = function(record, value, original)
        local modifier = PowerModifier(record)
        if modifier == nil then
            return
        end
        value = tostring(value or "")
        if tostring(rawget(modifier, "triggerBeforeCondition") or "") ~= value then
            modifier.triggerBeforeCondition = value
        end
    end,
}

TriggerBlocks.Fields = FIELDS

----------------------------------------------------------------------------
-- "Change the roll": what a power roll trigger does to the roll it is set
-- off by. These are fields of its power modifier (powerRollModifier), not
-- steps, so they are their own list: each block reads and writes its fields,
-- and taking a block away clears them. Fields no block reads are kept as saved.
----------------------------------------------------------------------------

--- A choice's options plus the current value when it is not one of them (a
--- value kept as saved), so the menu shows what the record has.
--- @param options {id: string, text: string}[]
--- @param value any
--- @param text? string the current value's words
--- @return {id: string, text: string}[]
local function WithCurrent(options, value, text)
    if value == nil then
        return options
    end
    for _, option in ipairs(options) do
        if option.id == value then
            return options
        end
    end
    local result = { table.unpack(options) }
    result[#result + 1] = { id = tostring(value), text = text or tostring(value) }
    return result
end

--- The engine's roll modifications ("Edge", "Tier 3"...), as a choice.
--- @param value any the saved one, kept in the menu when the list lacks it
--- @return {id: string, text: string}[]
local function RollModOptions(value)
    local result = {}
    local listed = {}
    local list = rawget(_G, "ActivatedAbilityPowerRollBehavior") ~= nil and ActivatedAbilityPowerRollBehavior.s_modificationTypes or {}
    for _, entry in ipairs(list) do
        if entry.id ~= "none" and not entry.hideText and not listed[entry.id] then
            listed[entry.id] = true
            result[#result + 1] = { id = entry.id, text = string.lower(entry.text) }
        end
    end
    return WithCurrent(result, value)
end

--the potency changes the game has a setting for; any other amount is saved as a custom formula.
local POTENCY_SETTINGS = { ["1"] = true, ["2"] = true, ["-1"] = true, ["-2"] = true }

--- The potency change a power modifier has, as the editor shows it: a number or a
--- formula, or nil when it has none.
--- @param modifier table
--- @return string|nil
local function PotencyAmount(modifier)
    local setting = rawget(modifier, "potencymod")
    if setting == nil or tostring(setting) == "" or setting == "none" then
        return nil
    end
    if setting == "custom" then
        return tostring(rawget(modifier, "customPotency") or "0")
    end
    return tostring(setting)
end

--where a retargeted roll's new target may be: the game's three settings, by the block's words.
local RETARGET_FROM = {
    { id = "none", text = "this trigger" },
    { id = "ability", text = "the triggering ability" },
    { id = "distance", text = "squares of you" },
}

--the distance the game uses for a retarget "within N squares of you" that saved no number.
local RETARGET_DISTANCE = 10

--- One kind of roll change: its block, and the fields of the power modifier it stands for.
--- @class TriggerRollChange
--- @field block string
--- @field read fun(modifier: table): table|nil the block's values when the modifier has this change
--- @field write fun(modifier: table, values: table) sets the fields for the values
--- @field clear fun(modifier: table) takes the change away

--- @type TriggerRollChange[]
local ROLL_CHANGES = {
    {
        block = "trigger.roll.damage",
        read = function(modifier)
            local multiplier = rawget(modifier, "damageMultiplier")
            if multiplier == "half" or multiplier == "none" then
                return { multiplier = multiplier }
            end
            return nil
        end,
        write = function(modifier, values)
            if rawget(modifier, "damageMultiplier") ~= values.multiplier then
                modifier.damageMultiplier = values.multiplier
            end
        end,
        clear = function(modifier)
            modifier.damageMultiplier = nil
        end,
    },
    {
        block = "trigger.roll.mod",
        read = function(modifier)
            local modtype = rawget(modifier, "modtype")
            if modtype ~= nil and modtype ~= "none" then
                return { modtype = modtype }
            end
            return nil
        end,
        write = function(modifier, values)
            if rawget(modifier, "modtype") ~= values.modtype then
                modifier.modtype = values.modtype
            end
        end,
        clear = function(modifier)
            modifier.modtype = "none"
        end,
    },
    {
        block = "trigger.roll.adddamage",
        read = function(modifier)
            local amount = rawget(modifier, "damageModifier")
            if amount ~= nil and tostring(amount) ~= "" then
                return { amount = tostring(amount) }
            end
            return nil
        end,
        write = function(modifier, values)
            if tostring(rawget(modifier, "damageModifier") or "") ~= tostring(values.amount) then
                modifier.damageModifier = tostring(values.amount)
            end
        end,
        clear = function(modifier)
            modifier.damageModifier = nil
        end,
    },
    {
        block = "trigger.roll.potency",
        read = function(modifier)
            local amount = PotencyAmount(modifier)
            return amount ~= nil and { amount = amount } or nil
        end,
        write = function(modifier, values)
            local amount = trim(tostring(values.amount or ""))
            --a leading plus is how an author writes a raise: the game's setting has none.
            amount = string.gsub(amount, "^%+%s*", "")
            if amount == (PotencyAmount(modifier) or "") then
                return
            end
            if amount == "" then
                modifier.potencymod = "none"
            elseif POTENCY_SETTINGS[amount] then
                modifier.potencymod = amount
            else
                modifier.potencymod = "custom"
                modifier.customPotency = amount
            end
        end,
        clear = function(modifier)
            modifier.potencymod = nil
        end,
    },
    {
        block = "trigger.roll.surges",
        read = function(modifier)
            local amount = rawget(modifier, "surges")
            if amount ~= nil and tostring(amount) ~= "" then
                return { amount = tostring(amount) }
            end
            return nil
        end,
        write = function(modifier, values)
            if tostring(rawget(modifier, "surges") or "") ~= tostring(values.amount) then
                modifier.surges = tostring(values.amount)
            end
        end,
        clear = function(modifier)
            modifier.surges = nil
        end,
    },
    {
        block = "trigger.roll.target",
        read = function(modifier)
            if rawget(modifier, "changeTarget") ~= true then
                return nil
            end
            local from = tostring(rawget(modifier, "changeTargetRange") or "none")
            local range = ""
            if from == "distance" then
                range = tostring(rawget(modifier, "changeTargetDistance") or RETARGET_DISTANCE)
            end
            return { from = from, range = range }
        end,
        write = function(modifier, values)
            if rawget(modifier, "changeTarget") ~= true then
                modifier.changeTarget = true
            end
            --nothing saved means "none": it stays unsaved.
            local from = tostring(values.from or "none")
            if tostring(rawget(modifier, "changeTargetRange") or "none") ~= from then
                modifier.changeTargetRange = from
            end
            --the number of squares is its own field, and only that setting reads it.
            local distance = tonumber(values.range)
            if from == "distance" and distance ~= nil and (rawget(modifier, "changeTargetDistance") or RETARGET_DISTANCE) ~= distance then
                modifier.changeTargetDistance = distance
            end
        end,
        clear = function(modifier)
            modifier.changeTarget = false
        end,
    },
}

Block.RegisterBlock{
    id = "trigger.roll.damage", family = "rollchange", group = "rolls", label = "Halve the damage",
    desc = "The roll's damage is halved (or there is none).",
    sentence = { "The roll deals ", { slot = "multiplier" } },
    slots = { multiplier = { kind = "choice", default = "half", options = { { id = "half", text = "half damage" }, { id = "none", text = "no damage" } } } },
    fits = { "rollchange" }, order = 10,
}
Block.RegisterBlock{
    id = "trigger.roll.mod", family = "rollchange", group = "rolls", label = "Edge or bane",
    desc = "Give the roll an edge or a bane, or set its tier.",
    sentence = { "The roll gets ", { slot = "modtype" } },
    slots = { modtype = { kind = "choice", default = "bane", options = RollModOptions } },
    fits = { "rollchange" }, order = 20,
}
Block.RegisterBlock{
    id = "trigger.roll.adddamage", family = "rollchange", group = "rolls", label = "Change the damage",
    desc = "Add to or take away from the roll's damage.",
    sentence = { "The roll's damage changes by ", { slot = "amount" } },
    slots = { amount = { kind = "formula", style = "formula", default = "2", amount = true, title = "Damage change", help = "Added to the roll's damage. Use a negative number to reduce it.",
        who = "Worked out when the roll resolves: Triggerer is you, Target the creature it targets." } },
    fits = { "rollchange" }, order = 30,
}
Block.RegisterBlock{
    id = "trigger.roll.potency", family = "rollchange", group = "rolls", label = "Change potency",
    desc = "Raise or lower the roll's potency.",
    sentence = { "The roll's potency changes by ", { slot = "amount" } },
    slots = { amount = { kind = "formula", style = "formula", default = "-1", options = {},
        help = "A number, or a formula worked out when the roll is made. Use a negative number to lower it." } },
    fits = { "rollchange" }, order = 40,
}
Block.RegisterBlock{
    id = "trigger.roll.surges", family = "rollchange", group = "rolls", label = "Add surges",
    desc = "Surges the roller can spend on the roll.",
    sentence = { "The roll gains ", { slot = "amount" }, " surges" },
    slots = { amount = { kind = "formula", style = "formula", default = "1", options = {} } },
    fits = { "rollchange" }, order = 50,
}
Block.RegisterBlock{
    id = "trigger.roll.target", family = "rollchange", group = "rolls", label = "Change the target",
    desc = "The roll targets a different creature.",
    sentence = { "The roll targets another creature within ", { slot = "range" }, " ", { slot = "from" } },
    slots = {
        --a number only for "squares of you"; the other two take their range from elsewhere.
        range = { kind = "formula", style = "formula", default = "", empty = "the range of", options = {} },
        from = {
            kind = "choice",
            default = "none",
            options = function(value)
                return WithCurrent(RETARGET_FROM, value)
            end,
        },
    },
    --a number makes it "squares of you"; picking another setting takes the number away.
    changed = function(instance, slotId)
        local values = instance.values
        local hasNumber = trim(tostring(values.range or "")) ~= ""
        if slotId == "range" then
            if hasNumber then
                values.from = "distance"
            elseif values.from == "distance" then
                values.from = "none"
            end
        elseif slotId == "from" then
            if values.from ~= "distance" then
                values.range = ""
            elseif not hasNumber then
                values.range = "5"
            end
        end
    end,
    fits = { "rollchange" }, order = 60,
}

--- The roll changes as blocks, read from a power roll trigger's power modifier.
--- @type BlockList
local ROLL_CHANGE_LIST = {
    read = function(record)
        local result = {}
        local modifier = PowerModifier(record)
        if modifier == nil then
            return result
        end
        for _, change in ipairs(ROLL_CHANGES) do
            local values = change.read(modifier)
            if values ~= nil then
                result[#result + 1] = { block = change.block, values = values, saved = DeepCopy(values) }
            end
        end
        return result
    end,
    --writes the fields of each change present, and clears those taken away. A
    --change placed twice saves once (the first).
    write = function(result, instances, record)
        local modifier = PowerModifier(result)
        local opened = PowerModifier(record)
        if modifier == nil then
            return
        end
        for _, change in ipairs(ROLL_CHANGES) do
            local placed = nil
            for _, instance in ipairs(instances) do
                if placed == nil and instance.block == change.block then
                    placed = instance
                end
            end
            if placed ~= nil then
                change.write(modifier, placed.values or {})
            elseif opened ~= nil and change.read(opened) ~= nil then
                change.clear(modifier)
            end
        end
    end,
}

TriggerBlocks.RollChanges = ROLL_CHANGES
TriggerBlocks.Who = WHO

----------------------------------------------------------------------------
-- Listing every trigger, for /blockroundtrip and /blockeditor by name.
----------------------------------------------------------------------------

--- The monster properties each listed monster trigger came from, so its card
--- can be found beside it (monsters are assets, not table rows).
--- @type table<table, table>
local g_monsterRoots = setmetatable({}, { __mode = "k" })

--- Every trigger modifier in the game's tables, then every monster's.
--- @return {record: table, where: string, group: string}[]
local function TableTriggers()
    local result = {}
    local seen = {}
    local function Walk(obj, where, depth, source, path)
        if (type(obj) ~= "table" and type(obj) ~= "userdata") or depth > 18 or seen[obj] then
            return
        end
        seen[obj] = true
        if TriggerBlocks.Kind(obj) ~= nil then
            result[#result + 1] = { record = obj, where = where, group = source.tableid }
            if source.key ~= nil then
                AbilityBlocks.RememberSource(obj, { tableid = source.tableid, key = source.key, path = path })
            elseif source.root ~= nil then
                g_monsterRoots[obj] = source.root
            end
            return
        end
        pcall(function()
            for key, value in pairs(obj) do
                if type(value) == "table" then
                    local inner = { table.unpack(path) }
                    inner[#inner + 1] = key
                    Walk(value, where, depth + 1, source, inner)
                end
            end
        end)
    end
    for _, tableName in ipairs(AbilityBlocks.Tables()) do
        for key, row in unhidden_pairs(dmhub.GetTable(tableName) or {}) do
            local name = nil
            pcall(function() name = row.name end)
            Walk(row, string.format("%s/%s", tableName, tostring(name)), 0, { tableid = tableName, key = key }, {})
        end
    end
    --monsters are assets, not table rows: checked, but not saved yet.
    for _, monster in pairs(assets.monsters or {}) do
        local name, properties = nil, nil
        pcall(function()
            name = monster.name
            properties = monster.info.properties
        end)
        if properties ~= nil then
            Walk(properties, "monsters/" .. tostring(name), 0, { tableid = "monsters", root = properties }, {})
        end
    end
    return result
end

----------------------------------------------------------------------------
-- The page's header: the words around each slot.
----------------------------------------------------------------------------

--- The resource's name for an action this editor has no word for ("Maneuver").
--- @param value any "ta:<resource id>"
--- @return string|nil
local function RawActionName(value)
    local id = Unraw("ta", value) or Unraw("prt", value)
    if id == nil then
        return nil
    end
    local name = nil
    pcall(function()
        local row = dmhub.GetTable(CharacterResource.tableName)[id]
        name = row ~= nil and row.name or nil
    end)
    return string.lower(name or id)
end

--- Whether the game hides a triggered ability's event from its own event menu (one
--- left from another game system, such as fumbling an attack).
--- @param engine table<string, table> the engine's events, by id
--- @param engineId string|nil
--- @return boolean
local function HiddenEvent(engine, engineId)
    local def = engineId ~= nil and engine[engineId] or nil
    if def == nil or type(def.hide) ~= "function" then
        return false
    end
    local ok, hidden = pcall(def.hide)
    return ok and hidden == true
end

--- The events a kind can save, worded for "When you ..." or "When an ally ...". An event
--- the game hides is left out, unless it is the one the trigger already has.
--- @param kind string "ta" or "prt"
--- @param person string "you" or "other"
--- @return fun(value: any): {id: string, text: string, group?: integer}[]
local function EventOptions(kind, person)
    return function(value)
        local result = {}
        local engine = kind == "ta" and EngineEvents() or {}
        for _, entry in ipairs(Block.All("trigger")) do
            --- @cast entry DSBlockTrigger
            if entry[kind] ~= nil and (entry.id == value or not HiddenEvent(engine, entry.ta)) then
                --a named group draws a heading in the menu.
                result[#result + 1] = { id = entry.id, text = entry[person], group = entry.group or "Other" }
            end
        end
        local raw = Unraw(kind, value)
        return WithCurrent(result, value, raw ~= nil and string.lower(raw) or nil)
    end
end

--- The "who sets it off" choices a kind can save.
--- @param kind string
--- @return fun(value: any): {id: string, text: string}[]
local function WhoOptions(kind)
    return function(value)
        local result = {}
        for _, who in ipairs(WHO) do
            if who[kind] ~= nil then
                result[#result + 1] = { id = who.id, text = who.text }
            end
        end
        return WithCurrent(result, value)
    end
end

--who a trigger's steps happen to, by the inner ability's target type.
local AFFECTS = {
    { id = "subject", text = "the triggering creature" },
    { id = "self", text = "you" },
    { id = "attacker", text = "the attacker" },
    { id = "target", text = "creatures you target" },
    { id = "all", text = "every creature in the area" },
    { id = "casttargets", text = "the targets of the ability that set it off" },
    { id = "departedcreature", text = "the creature moved away from" },
    { id = "abilitycaster", text = "the creature using the ability" },
    { id = "abilitytarget", text = "the ability's target" },
    { id = "triggerer", text = "you (the trigger's owner)" },
    { id = "map", text = "every creature in the encounter" },
    { id = "pathmoved", text = "the squares moved through" },
    { id = "pathmovednodest", text = "the squares moved through, not where it ended" },
    { id = "aura", text = "creatures in the aura" },
}

--a power roll trigger's steps run inside the roll, so they land on you, an area, or a
--creature in the roll; the event-based choices never apply to them.
local PRT_AFFECTS = { self = true, all = true, map = true, abilitycaster = true, abilitytarget = true, triggerer = true }

--- Who a trigger's steps can affect for the event it has, by the engine's own rule
--- ("the attacker" only where the event has one). The current choice always stays in the list.
--- @param value any
--- @param values? table the row's values: kind, event and who
--- @return {id: string, text: string}[]
local function AffectsOptions(value, values)
    if values == nil then
        return WithCurrent(AFFECTS, value)
    end
    local allowed = {}
    if values.kind == "prt" then
        allowed = PRT_AFFECTS
    else
        local engineId = nil
        for _, event in ipairs(Block.All("trigger")) do
            --- @cast event DSBlockTrigger
            if event.id == values.event then
                engineId = event.ta
            end
        end
        local targetTypes = rawget(_G, "TriggeredAbility") ~= nil and TriggeredAbility.TargetTypes or nil
        if engineId == nil or targetTypes == nil then
            return WithCurrent(AFFECTS, value)
        end
        local whoId = "self"
        for _, who in ipairs(WHO) do
            if who.id == values.who and who.ta ~= nil then
                whoId = who.ta
            end
        end
        --what the engine's conditions read from an ability: its event and who sets it off.
        local probe = { trigger = engineId, subject = whoId, silent = false }
        function probe:try_get(key, default)
            local found = rawget(self, key)
            if found == nil then
                return default
            end
            return found
        end
        for _, targetType in ipairs(targetTypes) do
            local ok, passes = true, true
            if targetType.condition ~= nil then
                ok, passes = pcall(targetType.condition, probe)
            end
            if ok and passes then
                allowed[targetType.id] = true
            end
        end
        if engineId == "departadjacent" then
            allowed.departedcreature = true
        end
    end
    local result = {}
    for _, option in ipairs(AFFECTS) do
        if allowed[option.id] then
            result[#result + 1] = option
        end
    end
    return WithCurrent(result, value)
end

local SLOTS = {
    name = AbilityBlocks.Slots.name,
    automation = AbilityBlocks.Slots.automation,
    action = {
        kind = "choice",
        default = "trigger",
        options = function(value)
            local result = {
                { id = "trigger", text = "triggered action" },
                { id = "free", text = "free triggered action" },
                { id = "passive", text = "passive trigger (no action)" },
            }
            return WithCurrent(result, value, RawActionName(value))
        end,
    },
    cost = AbilityBlocks.Slots.cost,
    resource = AbilityBlocks.Slots.resource,
    keywords = AbilityBlocks.Slots.keywords,
    limit = AbilityBlocks.Slots.limit,
    charges = AbilityBlocks.Slots.charges,
    prtResource = {
        kind = "choice",
        default = "none",
        options = {
            { id = "none", text = "nothing" },
            { id = "cost", text = "Heroic Resource (Malice for a monster)" },
            { id = "epic", text = "epic resource" },
        },
    },
    prtCost = { kind = "formula", style = "formula", default = "1", options = {} },
    who = { kind = "choice", default = "self", options = WhoOptions("ta") },
    whoPrt = { kind = "choice", default = "self", options = WhoOptions("prt") },
    --no range saved means any distance ("within any number of squares").
    range = { kind = "formula", style = "formula", default = "10", empty = "any number of", options = {} },
    event = { kind = "choice", default = "damaged", search = true, options = EventOptions("ta", "other") },
    eventYou = { kind = "choice", default = "damaged", search = true, options = EventOptions("ta", "you") },
    eventPrt = { kind = "choice", default = "damaged", options = EventOptions("prt", "other") },
    eventPrtYou = { kind = "choice", default = "damaged", options = EventOptions("prt", "you") },
    condition = {
        kind = "testFormula", style = "formula", default = "", empty = "+ requirement",
        who = "Checked when the event happens: a plain name is yours, Subject is the creature that set it off.",
    },
    conditionPrt = {
        kind = "testFormula", style = "formula", default = "", empty = "+ requirement",
        who = "Checked as the roll is made: a plain name and Triggerer are yours; Caster is the creature rolling, Target the creature it targets.",
    },
    beforeCondition = {
        kind = "testFormula", style = "formula", default = "", empty = "+ requirement",
        who = "Checked after the blocks below run: a plain name and Triggerer are yours; Caster is the creature rolling, Target the creature it targets.",
    },
    --words for each of the engine's settings.
    askFirst = {
        kind = "choice",
        default = "auto",
        options = function(value)
            return WithCurrent({
                { id = "ask", text = "asks the player first" },
                { id = "auto", text = "happens automatically" },
                { id = "local", text = "happens automatically, on this machine only" },
                { id = "prompt_remote", text = "asks a player on another machine first, and happens automatically here" },
                { id = "game:heroicresourcetriggers", text = "follows the Automated Heroic Resource Gains setting" },
            }, value)
        end,
    },
    affects = {
        kind = "choice",
        default = "subject",
        options = AffectsOptions,
    },
}

--Slots that show the same record field in different rows (the event worded for
--"you", a power roll trigger's own "who" choices). Changing one sets the rest,
--so the rows that read one of them stay right.
local MIRRORS = {
    { "event", "eventYou", "eventPrt", "eventPrtYou" },
    { "who", "whoPrt" },
    { "condition", "conditionPrt" },
}
for _, group in ipairs(MIRRORS) do
    local base = FIELDS[group[1]]
    for _, slotId in ipairs(group) do
        FIELDS[slotId] = {
            touches = base.touches,
            read = base.read,
            write = base.write,
            changed = function(values)
                for _, other in ipairs(group) do
                    values[other] = values[slotId]
                end
            end,
        }
    end
end

--- Sets a slot and the slots that show the same field.
--- @param values table
--- @param slotId string
--- @param value any
local function SetWithMirrors(values, slotId, value)
    values[slotId] = value
    for _, group in ipairs(MIRRORS) do
        for _, id in ipairs(group) do
            if id == slotId then
                for _, other in ipairs(group) do
                    values[other] = value
                end
            end
        end
    end
end

--- Sets several header values on a model, and the slots that mirror them.
--- @param model table
--- @param values table
local function SetValues(model, values)
    model.values = model.values or {}
    for slotId, value in pairs(values) do
        SetWithMirrors(model.values, slotId, value)
    end
end

--- A row shown only for one kind of trigger.
--- @param kind string
--- @param also? fun(values: table): boolean
--- @return fun(values: table): boolean
local function ForKind(kind, also)
    return function(values)
        return values.kind == kind and (also == nil or also(values))
    end
end

--- Whether the trigger is set off by you only (the row then reads "When you ...").
--- @param values table
--- @return boolean
local function ByYou(values)
    return values.who == "self"
end

--- Whether a resource is chosen, for the cost rows.
--- @param slotId string
--- @return fun(values: table): boolean
local function Costs(slotId)
    return function(values)
        return values[slotId] ~= nil and values[slotId] ~= "none"
    end
end

----------------------------------------------------------------------------
-- "Quick start": common triggers to begin a blank one from. A trigger's kind
-- (does it change the roll?) is its modifier type, chosen when it was added
-- to the feature, so each kind gets its own starters.
----------------------------------------------------------------------------

--- A new block with some values set.
--- @param blockId string
--- @param values? table
--- @return BlockInstance|nil
local function NewBlock(blockId, values)
    local instance = Block.Instantiate(blockId)
    if instance ~= nil then
        for key, value in pairs(values or {}) do
            instance.values[key] = value
        end
    end
    return instance
end

local TRIGGER_STARTERS = {
    {
        text = "Strike back when hit",
        when = ForKind("ta"),
        apply = function(model)
            SetValues(model, { event = "damaged", who = "self", action = "trigger", affects = "attacker", condition = "HasAttacker" })
            model.blocks = { NewBlock("ability.damage", { amount = "2" }) }
        end,
    },
    {
        text = "Help an ally who takes damage",
        when = ForKind("ta"),
        apply = function(model)
            SetValues(model, { event = "damaged", who = "ally", range = "5", action = "trigger", affects = "subject" })
            model.blocks = { NewBlock("ability.heal") }
        end,
    },
    {
        text = "At the start of your turn",
        when = ForKind("ta"),
        apply = function(model)
            SetValues(model, { event = "startturn", who = "self", action = "passive", affects = "self" })
            model.blocks = { NewBlock("ability.resource") }
        end,
    },
    {
        text = "Halve the damage",
        when = ForKind("prt"),
        apply = function(model)
            SetValues(model, { event = "damaged", who = "selfally", range = "1", action = "trigger" })
            model.rollChanges = { NewBlock("trigger.roll.damage", { multiplier = "half" }) }
        end,
    },
    {
        text = "Give an enemy's strike a bane",
        when = ForKind("prt"),
        apply = function(model)
            SetValues(model, { event = "struck", who = "self", action = "trigger" })
            model.rollChanges = { NewBlock("trigger.roll.mod", { modtype = "bane" }) }
        end,
    },
    {
        text = "Redirect a strike",
        when = ForKind("prt"),
        apply = function(model)
            SetValues(model, { event = "struck", who = "selfally", range = "5", action = "trigger" })
            model.rollChanges = { NewBlock("trigger.roll.target", { from = "distance", range = "5" }) }
        end,
    },
}

local SECTIONS = {
    {
        id = "what",
        title = "What it is",
        rows = {
            { id = "name", sentence = { { slot = "name" }, " is a ", { slot = "action" } }, slots = SLOTS },
            { id = "cost", sentence = { "which costs ", { slot = "cost" }, " ", { slot = "resource" } }, slots = SLOTS, when = ForKind("ta", Costs("resource")) },
            { id = "free", sentence = { "which costs ", { slot = "resource" } }, slots = SLOTS, when = ForKind("ta", function(values) return not Costs("resource")(values) end) },
            { id = "prtcost", sentence = { "which costs ", { slot = "prtCost" }, " ", { slot = "prtResource" } }, slots = SLOTS, when = ForKind("prt", Costs("prtResource")) },
            { id = "prtfree", sentence = { "which costs ", { slot = "prtResource" } }, slots = SLOTS, when = ForKind("prt", function(values) return not Costs("prtResource")(values) end) },
            { id = "keywords", sentence = { "has the keywords ", { slot = "keywords" } }, slots = SLOTS },
            { id = "nolimit", sentence = { "and has ", { slot = "limit" } }, slots = SLOTS, when = ForKind("ta", function(values) return values.limit == nil or values.limit == "none" end) },
            { id = "limit", sentence = { "and can only be used ", { slot = "charges" }, " ", { slot = "limit" } }, slots = SLOTS, when = ForKind("ta", function(values) return values.limit ~= nil and values.limit ~= "none" end) },
        },
    },
    {
        id = "off",
        title = "What sets it off",
        rows = {
            { id = "when", sentence = { "When ", { slot = "who" }, " ", { slot = "eventYou" } }, slots = SLOTS, when = ForKind("ta", ByYou) },
            { id = "whenother", sentence = { "When ", { slot = "who" }, " within ", { slot = "range" }, " squares ", { slot = "event" } }, slots = SLOTS, when = ForKind("ta", function(values) return not ByYou(values) end) },
            { id = "whenprt", sentence = { "When ", { slot = "whoPrt" }, " ", { slot = "eventPrtYou" } }, slots = SLOTS, when = ForKind("prt", ByYou) },
            { id = "whenprtother", sentence = { "When ", { slot = "whoPrt" }, " within ", { slot = "range" }, " squares ", { slot = "eventPrt" } }, slots = SLOTS, when = ForKind("prt", function(values) return not ByYou(values) end) },
            --after the event (a triggered ability) or during the roll (a power roll trigger).
            { id = "timing", sentence = { "It happens ", { slot = "kind" } }, slots = SLOTS },
            { id = "askfirst", sentence = { "It ", { slot = "askFirst" } }, slots = SLOTS, when = ForKind("ta") },
            { id = "cond", sentence = { "Only triggers if ", { slot = "condition" } }, slots = SLOTS, when = ForKind("ta") },
            { id = "condprt", sentence = { "Only triggers if ", { slot = "conditionPrt" } }, slots = SLOTS, when = ForKind("prt") },
        },
    },
    --a power roll trigger only: blocks that run as the roll is made, before it is changed
    --(powerRollModifier.triggerBefore); then whether the roll still changes.
    {
        id = "before",
        title = "Before the roll",
        optional = true,
        stack = "beforeBlocks",
        fits = "step",
        stackAddText = "add block",
        when = ForKind("prt"),
        rows = {
            { id = "beforecond", sentence = { "The roll only changes if ", { slot = "beforeCondition" }, ", checked after the blocks below" }, slots = SLOTS, when = ForKind("prt") },
        },
    },
    --a power roll trigger only: what it does to the roll it is set off by.
    { id = "roll", title = "Change the roll", stack = "rollChanges", fits = "rollchange", stackAddText = "add roll change", when = ForKind("prt") },
    {
        id = "affects",
        title = "Who it affects",
        rows = {
            { id = "affects", sentence = { { slot = "affects" } }, slots = SLOTS, when = function(values) return values.affects ~= nil end },
        },
    },
    { id = "used", title = "When it's used", stack = "blocks", fits = "step", stackAddText = "add block" },
}

TriggerBlocks.Slots = SLOTS

----------------------------------------------------------------------------
-- "Only triggers if": what a trigger's condition can name, by its event. The
-- test picker offers the event's own values first ("About this event"), then
-- the usual tests, worded for the creatures this kind of trigger can name.
----------------------------------------------------------------------------

local NormName = Block.NormName

--wording for event values the engine gives no prose for.
local SYMBOL_PROSE = {
    hasattacker = "there is an attacker", damage = "the damage", damagetype = "the damage type",
    keywords = "the damage's keywords", condition = "the condition", type = "the forced movement type",
    vertical = "the movement is vertical", distance = "the distance moved", melee = "it is melee",
    triggername = "the trigger name", triggervalue = "the trigger value", effectname = "the effect's name",
    saveroll = "the saving throw roll", naturalroll = "the natural roll", tierone = "the roll is tier 1",
    tiertwo = "the roll is tier 2", tierthree = "the roll is tier 3", first = "it is the first creature moved through",
    partofanotherability = "it is part of another ability", herotokenreroll = "a hero token was used to reroll",
    order = "the turn order", hasability = "the damage came from an ability",
}

--values content checks that the engine lists elsewhere, by what the event provides.
local PATH_EXTRAS = {
    { name = "Path.Forced", type = "boolean", prose = "the movement was forced" },
    { name = "Path.Shift", type = "boolean", prose = "the movement was a shift" },
}
local DAMAGE_EXTRAS = {
    { name = "Has Ability", type = "boolean", prose = "the damage came from an ability" },
    { name = "Ability.Does Damage", type = "boolean", prose = "the ability deals damage" },
}

--the power roll trigger events whose triggering creature is the ability's target.
local ON_TARGET = { takedamage = true, strike = true, forcemoved = true }

--- Whether a formula id names this value (any case and spacing).
--- @param path string[]|nil
--- @param wanted string[]
--- @return boolean
local function SamePath(path, wanted)
    if type(path) ~= "table" or #path ~= #wanted then
        return false
    end
    for i, part in ipairs(wanted) do
        if NormName(path[i]) ~= NormName(part) then
            return false
        end
    end
    return true
end

--- The plain words for an event value.
--- @param symbol {name: string, prose?: string}
--- @return string
local function Prose(symbol)
    if symbol.prose ~= nil and symbol.prose ~= "" then
        return symbol.prose
    end
    return SYMBOL_PROSE[NormName(symbol.name)] or ("the " .. string.lower(symbol.name))
end

--- A role for a creature (or ability) the event names: "the attacker".
--- @param name string
--- @return BlockTestRole
local function SymbolRole(name)
    local words = NormName(name) == "usedability" and "the ability used" or ("the " .. string.lower(name))
    return { id = NormName(name), prefixes = { NormName(name) }, write = (string.gsub(name, "%s", "")), name = words, whose = words .. "'s" }
end

--- A test's "is" / "is not" style choice.
--- @param yes string
--- @param no string
--- @return BlockSlot
local function Answer(yes, no)
    return { kind = "choice", default = "yes", options = { { id = "yes", text = yes }, { id = "no", text = no } } }
end

--Shared with the ability editor's tests, so both read a leading "not" the same way.
local _unwrapNot = AbilityBlocks.UnwrapNot

--- "there is an attacker": a yes/no value of the event, bare or with "not".
--- @param symbol {name: string, prose?: string}
--- @return BlockTest
local function BooleanTest(symbol)
    local path = string.split(symbol.name, ".")
    local prose = Prose(symbol)
    return {
        id = "trigger.value." .. NormName(symbol.name),
        label = string.upper_first(prose),
        slots = { answer = Answer(prose, "it is not true that " .. prose) },
        make = function()
            return { k = "id", path = path }
        end,
        read = function(node)
            local inner, negated = _unwrapNot(node)
            if inner.k == "id" and SamePath(inner.path, path) then
                return { answer = negated and "no" or "yes", written = inner.path }
            end
            return nil
        end,
        words = function(values)
            return { { slot = "answer" } }
        end,
        write = function(values)
            local id = { k = "id", path = values.written or path }
            if values.answer == "no" then
                return { k = "not", a = id }
            end
            return id
        end,
    }
end

local COMPARE_OPS = AbilityBlocks.COMPARE_OPS

--- "the damage is at least 5": a number the event gives, compared.
--- @param symbol {name: string, prose?: string}
--- @return BlockTest
local function NumberTest(symbol)
    local path = string.split(symbol.name, ".")
    local prose = Prose(symbol)
    return {
        id = "trigger.number." .. NormName(symbol.name),
        label = string.upper_first(prose) .. " is at least [ ]",
        slots = {
            op = { kind = "choice", default = ">=", options = COMPARE_OPS },
            right = { kind = "formula", style = "formula", default = "1", options = {} },
        },
        make = function()
            return { k = "cmp", op = ">=", l = { k = "id", path = path }, r = { k = "num", v = "1" } }
        end,
        read = function(node)
            if node.k == "cmp" and node.l ~= nil and node.l.k == "id" and SamePath(node.l.path, path) and node.r ~= nil then
                return { op = node.op, right = Block.PrintFormula(node.r), rightNode = DeepCopy(node.r), written = node.l.path }
            end
            return nil
        end,
        words = function(values)
            return { prose, { slot = "op" }, { slot = "right" } }
        end,
        write = function(values, node)
            local right = values.rightNode
            if right == nil or Block.PrintFormula(right) ~= tostring(values.right) then
                right = Block.ParseFormula(tostring(values.right)) or { k = "num", v = tostring(values.right) }
            end
            return { k = "cmp", op = values.op, opText = node ~= nil and node.op == values.op and node.opText or nil, l = { k = "id", path = values.written or path }, r = right }
        end,
    }
end

--- The choices for a text value, from the game's own list when the engine names one.
--- @param options string|nil the symbol's valueOptionsSource
--- @return BlockSlot
local function TextValueSlot(options)
    if options == "damageTypes" and Block.DamageTypes ~= nil then
        return {
            kind = "choice",
            default = "fire",
            options = function(value)
                local result = {}
                --a saved "Fire" is the list's "fire": no second entry for it.
                local current = value
                for _, damageType in ipairs(Block.DamageTypes()) do
                    result[#result + 1] = { id = damageType, text = damageType }
                    if value ~= nil and NormName(damageType) == NormName(value) then
                        current = damageType
                    end
                end
                return WithCurrent(result, current)
            end,
        }
    end
    return { kind = "text", default = "", empty = "+ name" }
end

--- "the damage type is fire": a text value of the event, against a word. Kept
--- as written: "Damage Type is fire" (bare) or Damage Type = "Fire" (quoted).
--- @param symbol {name: string, prose?: string, options?: string}
--- @return BlockTest
local function TextTest(symbol)
    local path = string.split(symbol.name, ".")
    local prose = Prose(symbol)
    local valueSlot = TextValueSlot(symbol.options)
    return {
        id = "trigger.text." .. NormName(symbol.name),
        label = string.upper_first(prose) .. " is [ ]",
        slots = { answer = Answer("is", "is not"), value = valueSlot },
        make = function()
            return { k = "is", l = { k = "id", path = path }, r = { k = "str", v = tostring(valueSlot.default or "") }, neg = false }
        end,
        read = function(node)
            local inner, negated = _unwrapNot(node)
            local isForm = inner.k == "is"
            local cmpForm = inner.k == "cmp" and (inner.op == "=" or inner.op == "~=")
            if not (isForm or cmpForm) or inner.l == nil or inner.l.k ~= "id" or not SamePath(inner.l.path, path) or inner.r == nil then
                return nil
            end
            local value = nil
            if inner.r.k == "str" then
                value = inner.r.v
            elseif inner.r.k == "id" and #(inner.r.path or {}) == 1 then
                value = inner.r.path[1]
            else
                return nil
            end
            local no = (isForm and inner.neg == true) or (cmpForm and inner.op == "~=")
            if negated then
                no = not no
            end
            return { answer = no and "no" or "yes", value = value, node = DeepCopy(inner), notForm = negated }
        end,
        words = function(values)
            return { prose, { slot = "answer" }, { slot = "value" } }
        end,
        write = function(values)
            local result = DeepCopy(values.node)
            if result == nil then
                result = { k = "is", l = { k = "id", path = path }, r = { k = "str", v = "" }, neg = false }
            end
            if result.r ~= nil and result.r.k == "id" then
                result.r = { k = "id", path = { tostring(values.value) } }
            else
                result.r = { k = "str", v = tostring(values.value) }
            end
            local no = values.answer == "no"
            --written "not (X is Y)": keep the "not", flip the inside.
            local inside = no
            if values.notForm then
                inside = not no
            end
            if result.k == "is" then
                result.neg = inside
            else
                local op = inside and "~=" or "="
                if op ~= result.op then
                    result.op = op
                    result.opText = nil
                end
            end
            if values.notForm then
                return { k = "not", a = result }
            end
            return result
        end,
    }
end

--- "the damage's keywords include Melee": a set the event gives.
--- @param symbol {name: string, prose?: string}
--- @return BlockTest
local function SetTest(symbol)
    local path = string.split(symbol.name, ".")
    local prose = Prose(symbol)
    return {
        id = "trigger.set." .. NormName(symbol.name),
        label = string.upper_first(prose) .. " include [ ]",
        slots = { answer = Answer("include", "do not include"), value = { kind = "text", default = "Melee", empty = "+ keyword" } },
        make = function()
            return { k = "has", l = { k = "id", path = path }, r = { k = "str", v = "Melee" }, neg = false }
        end,
        read = function(node)
            local inner, negated = _unwrapNot(node)
            if inner.k ~= "has" or inner.l == nil or inner.l.k ~= "id" or not SamePath(inner.l.path, path) or inner.r == nil or inner.r.k ~= "str" then
                return nil
            end
            local no = (inner.neg == true) ~= negated
            return { answer = no and "no" or "yes", value = inner.r.v, node = DeepCopy(inner), notForm = negated }
        end,
        words = function(values)
            return { prose, { slot = "answer" }, { slot = "value" } }
        end,
        write = function(values)
            local result = DeepCopy(values.node) or { k = "has", l = { k = "id", path = path }, r = { k = "str", v = "" } }
            result.r = { k = "str", v = tostring(values.value) }
            local no = values.answer == "no"
            if values.notForm then
                result.neg = not no
                return { k = "not", a = result }
            end
            result.neg = no
            return result
        end,
    }
end

--- A bare name that means you in this scope ("Self").
--- @param node BlockFormulaNode|nil
--- @param scope BlockTestScope|nil
--- @return boolean
local function IsYou(node, scope)
    if node == nil or node.k ~= "id" or #(node.path or {}) ~= 1 then
        return false
    end
    local role = AbilityBlocks.Role("you", scope)
    if role.id ~= "you" then
        return false
    end
    local name = NormName(node.path[1])
    for _, prefix in ipairs(role.prefixes) do
        if prefix ~= "" and prefix == name then
            return true
        end
    end
    return false
end

--- The creature role a bare name is (Attacker, Subject), other than you.
--- @param node BlockFormulaNode|nil
--- @param scope BlockTestScope|nil
--- @return BlockTestRole|nil
local function CreatureRole(node, scope)
    if node == nil or node.k ~= "id" or #(node.path or {}) ~= 1 then
        return nil
    end
    local name = NormName(node.path[1])
    for _, role in ipairs(scope ~= nil and scope.roles or {}) do
        if role.id ~= "you" and not role.ability then
            for _, prefix in ipairs(role.prefixes) do
                if prefix ~= "" and prefix == name then
                    return role
                end
            end
        end
    end
    return nil
end

--- The creature roles of a scope (not you, not an ability), as a choice.
--- @param scope BlockTestScope|nil
--- @return {id: string, text: string}[]
local function RoleOptions(scope)
    local result = {}
    for _, role in ipairs(scope ~= nil and scope.roles or {}) do
        if role.id ~= "you" and not role.ability then
            result[#result + 1] = { id = role.id, text = role.name }
        end
    end
    return result
end

--- "the attacker is you": Attacker = Self (either side, = or is, with or without not).
--- @return BlockTest
local function IsYouTest()
    return {
        id = "trigger.isyou",
        label = "The triggering creature is you",
        slots = { answer = Answer("is you", "is not you") },
        make = function(scope)
            local role = AbilityBlocks.Role(nil, scope)
            return { k = "cmp", op = "=", l = { k = "id", path = { role.write } }, r = { k = "id", path = { "Self" } } }
        end,
        read = function(node, scope)
            local inner, negated = _unwrapNot(node)
            local isForm = inner.k == "is"
            local cmpForm = inner.k == "cmp" and (inner.op == "=" or inner.op == "~=")
            if not (isForm or cmpForm) then
                return nil
            end
            local role = CreatureRole(inner.l, scope)
            local you = IsYou(inner.r, scope)
            if role == nil then
                role = CreatureRole(inner.r, scope)
                you = IsYou(inner.l, scope)
            end
            if role == nil or not you then
                return nil
            end
            local no = (isForm and inner.neg == true) or (cmpForm and inner.op == "~=")
            if negated then
                no = not no
            end
            return { role = role.id, answer = no and "no" or "yes", node = DeepCopy(inner), notForm = negated }
        end,
        words = function(values, scope)
            return { AbilityBlocks.Role(values.role, scope).name, { slot = "answer" } }
        end,
        write = function(values)
            local result = DeepCopy(values.node)
            local no = values.answer == "no"
            if values.notForm then
                no = not no
            end
            if result.k == "is" then
                result.neg = no
            else
                local op = no and "~=" or "="
                --"!=" stays "!=" while the answer is unchanged.
                if op ~= result.op then
                    result.op = op
                    result.opText = nil
                end
            end
            if values.notForm then
                return { k = "not", a = result }
            end
            return result
        end,
    }
end

--- "the attacker is your ally": Friends(Self, Attacker) in either order.
--- @return BlockTest
local function AllyTest()
    return {
        id = "trigger.ally",
        label = "The triggering creature is your ally",
        slots = { answer = Answer("is your ally", "is not your ally") },
        make = function(scope)
            local role = AbilityBlocks.Role(nil, scope)
            return { k = "call", path = { "Friends" }, args = { { k = "id", path = { "Self" } }, { k = "id", path = { role.write } } } }
        end,
        read = function(node, scope)
            local inner, negated = _unwrapNot(node)
            if inner.k ~= "call" or #(inner.path or {}) ~= 1 or NormName(inner.path[1]) ~= "friends" or #(inner.args or {}) ~= 2 then
                return nil
            end
            local a, b = inner.args[1], inner.args[2]
            local role = (IsYou(a, scope) and CreatureRole(b, scope)) or (IsYou(b, scope) and CreatureRole(a, scope)) or nil
            if role == nil then
                return nil
            end
            return { role = role.id, answer = negated and "no" or "yes", call = DeepCopy(inner), notKw = negated and node.kwText or nil }
        end,
        words = function(values, scope)
            return { AbilityBlocks.Role(values.role, scope).name, { slot = "answer" } }
        end,
        write = function(values)
            local call = DeepCopy(values.call)
            if values.answer == "no" then
                return { k = "not", a = call, kwText = values.notKw }
            end
            return call
        end,
    }
end

--- "the attacker's distance from you is at most 1": Distance(Attacker),
--- Attacker.Distance(Self) or Self.Distance(Attacker), compared.
--- @return BlockTest
local function DistanceTest()
    return {
        id = "trigger.distance",
        label = "The triggering creature is within [1] square of you",
        search = "distance range adjacent near within squares",
        slots = {
            op = { kind = "choice", default = "<=", options = COMPARE_OPS },
            right = { kind = "formula", style = "formula", default = "1", options = {} },
        },
        make = function(scope)
            local role = AbilityBlocks.Role(nil, scope)
            return { k = "cmp", op = "<=", l = { k = "call", path = { "Distance" }, args = { { k = "id", path = { role.write } } } }, r = { k = "num", v = "1" } }
        end,
        read = function(node, scope)
            if node.k ~= "cmp" or node.l == nil or node.l.k ~= "call" or node.r == nil then
                return nil
            end
            local path, args = node.l.path or {}, node.l.args or {}
            if NormName(path[#path]) ~= "distance" or #args ~= 1 then
                return nil
            end
            local role = nil
            if #path == 1 then
                role = CreatureRole(args[1], scope)
            elseif #path == 2 then
                local owner = { k = "id", path = { path[1] } }
                role = (IsYou(args[1], scope) and CreatureRole(owner, scope)) or (IsYou(owner, scope) and CreatureRole(args[1], scope)) or nil
            end
            if role == nil then
                return nil
            end
            return { role = role.id, op = node.op, right = Block.PrintFormula(node.r), call = DeepCopy(node.l) }
        end,
        words = function(values, scope)
            return { AbilityBlocks.Role(values.role, scope).whose, "distance from you", { slot = "op" }, { slot = "right" } }
        end,
        write = function(values, node)
            local right = Block.ParseFormula(tostring(values.right)) or { k = "num", v = tostring(values.right) }
            return { k = "cmp", op = values.op, opText = node ~= nil and node.op == values.op and node.opText or nil, l = DeepCopy(values.call), r = right }
        end,
    }
end

--what the ability an event names can be ("the ability used is a free strike").
local ABILITY_FACTS = {
    { id = "Free Strike", text = "a free strike" },
    { id = "Main Action", text = "a main action" },
    { id = "Maneuver", text = "a maneuver" },
    { id = "Signature", text = "a signature ability" },
}

--- The ability role an id's prefix names (Used Ability), and the field after it.
--- @param path string[]|nil
--- @param scope BlockTestScope|nil
--- @return BlockTestRole|nil, string|nil
local function AbilityField(path, scope)
    if type(path) ~= "table" or #path ~= 2 then
        return nil, nil
    end
    local prefix = NormName(path[1])
    for _, role in ipairs(scope ~= nil and scope.roles or {}) do
        if role.ability then
            for _, name in ipairs(role.prefixes) do
                if name == prefix then
                    return role, path[2]
                end
            end
        end
    end
    return nil, nil
end

--- The first ability role of a scope (for a new test).
--- @param scope BlockTestScope|nil
--- @return BlockTestRole|nil
local function FirstAbility(scope)
    for _, role in ipairs(scope ~= nil and scope.roles or {}) do
        if role.ability then
            return role
        end
    end
    return nil
end

--- "the ability used is a free strike": Used Ability.Free Strike, with or without not.
--- @return BlockTest
local function AbilityKindTest()
    local known = {}
    for _, fact in ipairs(ABILITY_FACTS) do
        known[NormName(fact.id)] = fact.id
    end
    return {
        id = "trigger.abilitykind",
        label = "The ability used is a free strike",
        search = "free strike main action maneuver signature ability used",
        slots = { answer = Answer("is", "is not"), fact = { kind = "choice", default = "Free Strike", options = ABILITY_FACTS } },
        make = function(scope)
            local role = FirstAbility(scope)
            return { k = "id", path = { role ~= nil and role.write or "UsedAbility", "Free Strike" } }
        end,
        read = function(node, scope)
            local inner, negated = _unwrapNot(node)
            if inner.k ~= "id" then
                return nil
            end
            local role, field = AbilityField(inner.path, scope)
            local fact = field ~= nil and known[NormName(field)] or nil
            if role == nil or fact == nil then
                return nil
            end
            return { role = role.id, prefix = inner.path[1], fact = fact, written = field, answer = negated and "no" or "yes", notKw = negated and node.kwText or nil }
        end,
        words = function(values, scope)
            return { AbilityBlocks.Role(values.role, scope).name, { slot = "answer" }, { slot = "fact" } }
        end,
        write = function(values)
            local field = (values.written ~= nil and NormName(values.written) == NormName(values.fact)) and values.written or values.fact
            local id = { k = "id", path = { values.prefix, field } }
            if values.answer == "no" then
                return { k = "not", a = id, kwText = values.notKw }
            end
            return id
        end,
    }
end

--- "the ability used's name is Hide": Used Ability.Name is "Hide" (or its category).
--- @return BlockTest
local function AbilityNameTest()
    local fields = { { id = "Name", text = "name" }, { id = "Categorization", text = "category" } }
    local known = {}
    for _, field in ipairs(fields) do
        known[NormName(field.id)] = field.id
    end
    return {
        id = "trigger.abilityname",
        label = "The ability used's name is [ ]",
        search = "name category ability used heroic signature",
        slots = { field = { kind = "choice", default = "Name", options = fields }, answer = Answer("is", "is not"), value = { kind = "text", default = "", empty = "+ name" } },
        make = function(scope)
            local role = FirstAbility(scope)
            return { k = "is", l = { k = "id", path = { role ~= nil and role.write or "UsedAbility", "Name" } }, r = { k = "str", v = "" }, neg = false }
        end,
        read = function(node, scope)
            local inner, negated = _unwrapNot(node)
            local isForm = inner.k == "is"
            local cmpForm = inner.k == "cmp" and (inner.op == "=" or inner.op == "~=")
            if not (isForm or cmpForm) or inner.l == nil or inner.l.k ~= "id" or inner.r == nil or inner.r.k ~= "str" then
                return nil
            end
            local role, field = AbilityField(inner.l.path, scope)
            if role == nil or field == nil or known[NormName(field)] == nil then
                return nil
            end
            local no = (isForm and inner.neg == true) or (cmpForm and inner.op == "~=")
            if negated then
                no = not no
            end
            return { role = role.id, field = known[NormName(field)], written = field, answer = no and "no" or "yes", value = inner.r.v, node = DeepCopy(inner), notForm = negated, notKw = negated and node.kwText or nil }
        end,
        words = function(values, scope)
            return { AbilityBlocks.Role(values.role, scope).whose, { slot = "field" }, { slot = "answer" }, { slot = "value" } }
        end,
        write = function(values)
            local result = DeepCopy(values.node)
            local field = (values.written ~= nil and NormName(values.written) == NormName(values.field)) and values.written or values.field
            result.l = { k = "id", path = { result.l.path[1], field } }
            result.r = { k = "str", v = tostring(values.value) }
            local inside = values.answer == "no"
            if values.notForm then
                inside = not inside
            end
            if result.k == "is" then
                result.neg = inside
            else
                local op = inside and "~=" or "="
                if op ~= result.op then
                    result.op = op
                    result.opText = nil
                end
            end
            if values.notForm then
                return { k = "not", a = result, kwText = values.notKw }
            end
            return result
        end,
    }
end

--- The tests an event's values give, by their kinds.
--- @param symbols table[]
--- @return BlockTest[]
local function ValueTests(symbols)
    local result = {}
    for _, symbol in ipairs(symbols) do
        local kind = symbol.type
        if kind == "boolean" then
            result[#result + 1] = BooleanTest(symbol)
        elseif kind == "number" then
            result[#result + 1] = NumberTest(symbol)
        elseif kind == "text" or kind == "string" then
            result[#result + 1] = TextTest(symbol)
        elseif kind == "set" then
            result[#result + 1] = SetTest(symbol)
        end
    end
    return result
end

--- The scope of a triggered ability's condition for an event.
--- @param event DSBlockTrigger|nil
--- @return BlockTestScope
local function TaScope(event)
    --- @type BlockTestRole[]
    local roles = {
        { id = "subject", prefixes = { "subject" }, write = "Subject", name = "the triggering creature", whose = "the triggering creature's" },
        { id = "you", prefixes = { "", "self" }, write = "", name = "you", whose = "your", plural = true },
    }
    local symbols = {}
    local hasPath = false
    local eventSymbols = event ~= nil and event.symbols or {}
    local keys = {}
    for key, _ in pairs(eventSymbols) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local symbol = eventSymbols[key]
        if symbol.type == "creature" then
            roles[#roles + 1] = SymbolRole(symbol.name)
        elseif symbol.type == "ability" then
            local role = SymbolRole(symbol.name)
            role.ability = true
            roles[#roles + 1] = role
        else
            symbols[#symbols + 1] = symbol
            hasPath = hasPath or symbol.type == "path"
        end
    end
    if hasPath then
        for _, extra in ipairs(PATH_EXTRAS) do
            symbols[#symbols + 1] = extra
        end
    end
    if event ~= nil and (event.ta == "losehitpoints" or event.ta == "zerohitpoints") then
        for _, extra in ipairs(DAMAGE_EXTRAS) do
            symbols[#symbols + 1] = extra
        end
    end
    local tests = ValueTests(symbols)
    if FirstAbility({ id = "trigger", roles = roles }) ~= nil then
        tests[#tests + 1] = AbilityKindTest()
        tests[#tests + 1] = AbilityNameTest()
    end
    tests[#tests + 1] = IsYouTest()
    tests[#tests + 1] = DistanceTest()
    tests[#tests + 1] = AllyTest()
    return { id = "trigger", roles = roles, tests = tests, testsTitle = "About this event",
        testsHelp = "What the event that set it off gives: the creatures in it, and its values.",
        --the usual tests are about the triggering creature here, so their labels say so.
        labelWords = { { from = "The target's", to = "The triggering creature's" }, { from = "The target", to = "The triggering creature" } } }
end

--- The scope of a power roll trigger's condition (targetFilter) for an event.
--- @param event DSBlockTrigger|nil
--- @return BlockTestScope
local function PrtScope(event)
    local caster = { id = "caster", prefixes = { "caster" }, write = "Caster", name = "the creature using the ability", whose = "the creature using the ability's" }
    local target = { id = "target", prefixes = { "target" }, write = "Target", name = "the ability's target", whose = "the ability's target's" }
    --the creature that set it off comes first: new tests are about it.
    local onTarget = event ~= nil and ON_TARGET[event.prt or ""] == true
    --- @type BlockTestRole[]
    local roles = { onTarget and target or caster, onTarget and caster or target,
        { id = "you", prefixes = { "", "self", "triggerer" }, write = "", name = "you", whose = "your", plural = true },
        { id = "ability", prefixes = { "ability" }, write = "Ability", name = "the ability", whose = "the ability's", ability = true },
    }
    local first = string.upper_first(roles[1].name)
    return { id = "powerroll", roles = roles, tests = { IsYouTest(), DistanceTest(), AllyTest() }, testsTitle = "About this roll",
        testsHelp = "The creature using the ability, its target, and you.",
        labelWords = { { from = "The target's", to = first .. "'s" }, { from = "The target", to = first }, { from = "The triggering creature", to = first } } }
end

--- The scope of a trigger's condition: its kind and its event (an editor event id).
--- @param kind string "ta" or "prt"
--- @param eventId any
--- @return BlockTestScope
function TriggerBlocks.ConditionScope(kind, eventId)
    local event = nil
    for _, entry in ipairs(Block.All("trigger")) do
        if entry.id == eventId then
            event = entry --[[@as DSBlockTrigger]]
        end
    end
    if kind == "prt" then
        return PrtScope(event)
    end
    return TaScope(event)
end

SLOTS.condition.scope = function(values)
    return TriggerBlocks.ConditionScope("ta", values.event)
end
SLOTS.conditionPrt.scope = function(values)
    return TriggerBlocks.ConditionScope("prt", values.event)
end
SLOTS.beforeCondition.scope = SLOTS.conditionPrt.scope

--"It happens [after the event | during the roll, so it can change it]". An event with
--only one timing shows the other faded, with why.
SLOTS.kind = {
    kind = "choice",
    default = "ta",
    options = function(value, values)
        values = values or {}
        local hasAfter, hasDuring = false, false
        local raw = tostring(values.event or "")
        for _, event in ipairs(Block.All("trigger")) do
            --- @cast event DSBlockTrigger
            if event.id == values.event then
                hasAfter, hasDuring = event.ta ~= nil, event.prt ~= nil
            end
        end
        --an event the editor has no word for is kept as saved, so it keeps its kind.
        if string.sub(raw, 1, 3) == "ta:" then
            hasAfter = true
        elseif string.sub(raw, 1, 4) == "prt:" then
            hasDuring = true
        end
        return {
            { id = "ta", text = "after the event", disabled = (not hasAfter and value ~= "ta") and "This event only happens during a roll." or nil },
            { id = "prt", text = "during the roll, so it can change it", disabled = (not hasDuring and value ~= "prt") and "Only events with a roll can change it." or nil },
        }
    end,
}

----------------------------------------------------------------------------
-- The card: a trigger's Display Tooltip (a "triggerdisplay" modifier) holds the
-- book wording players see on the sheet and action bar. It is a separate
-- modifier beside the trigger, linked by name as the game links it: the inner
-- ability's name for a triggered ability, the modifier's own for a power roll trigger.
----------------------------------------------------------------------------

--- The name a trigger's card is linked by.
--- @param record table
--- @return string
local function CardName(record)
    local inner = TriggerBlocks.Kind(record) == "ta" and TriggeredAbilityOf(record) or nil
    local name = inner ~= nil and rawget(inner, "name") or rawget(record, "name")
    return tostring(name or "")
end

--- The live modifier a converted copy stands for (the kind switch's draft), so
--- its card and the entry it sits in are found beside the live one.
--- @type table<table, table>
local g_liveOf = setmetatable({}, { __mode = "k" })

--- The list of modifiers each live trigger sits in, when the editor that opened it said.
--- @type table<table, table>
local g_listOf = setmetatable({}, { __mode = "k" })

--- Tells the Block Editor which list of modifiers a trigger sits in (its feature's), so
--- its Display Tooltip is found, added and taken away right beside it. Call it when
--- building the trigger's form; without it only triggers kept in a compendium table or
--- listed from a monster can find their card.
--- @param modifier table the live trigger modifier
--- @param list table the list holding it
function TriggerBlocks.RememberList(modifier, list)
    if type(modifier) == "table" and type(list) == "table" then
        g_listOf[modifier] = list
    end
end

--- Where a live trigger is kept: the list its opener named (while it still holds the
--- trigger), else its monster, else the table row it is stored in.
--- @param record table
--- @return table|nil
local function RootOf(record)
    record = g_liveOf[record] or record
    for _, modifier in ipairs(g_listOf[record] or {}) do
        if modifier == record then
            return g_listOf[record]
        end
    end
    local root = g_monsterRoots[record]
    if root ~= nil then
        return root
    end
    local source = AbilityBlocks.SourceOf(record)
    if source == nil then
        return nil
    end
    local rows = dmhub.GetTable(source.tableid)
    return rows ~= nil and rows[source.key] or nil
end

--- Everywhere a live trigger's card may be kept, nearest first: its own list, then its
--- monster or table row. The game links a card by name across the whole creature, so a
--- card in a sibling feature must be found too, not made a second time.
--- @param record table
--- @return table[]
local function SearchRoots(record)
    record = g_liveOf[record] or record
    local roots = {}
    local near = RootOf(record)
    if near ~= nil then
        roots[#roots + 1] = near
    end
    --- @type table|nil
    local wide = g_monsterRoots[record]
    if wide == nil then
        local source = AbilityBlocks.SourceOf(record)
        if source ~= nil then
            local rows = dmhub.GetTable(source.tableid)
            wide = rows ~= nil and rows[source.key] or nil
        end
    end
    if wide ~= nil and wide ~= near then
        roots[#roots + 1] = wide
    end
    return roots
end

--- Calls visit(modifier, list, index) for each modifier in a list anywhere
--- inside root, until it returns true.
--- @param root table
--- @param visit fun(modifier: table, list: table, index: integer): boolean|nil
local function EachInList(root, visit)
    local seen = {}
    local stop = false
    local function Walk(obj, depth)
        if stop or type(obj) ~= "table" or depth > 18 or seen[obj] then
            return
        end
        seen[obj] = true
        pcall(function()
            for key, value in pairs(obj) do
                if stop then
                    return
                end
                if type(value) == "table" then
                    if type(key) == "number" and visit(value, obj, key) then
                        stop = true
                        return
                    end
                    Walk(value, depth + 1)
                end
            end
        end)
    end
    Walk(root, 0)
end

--- Whether a modifier is a card with this name (the link is by name, in any case).
--- @param modifier table
--- @param name string in lower case
--- @return boolean
local function IsCardNamed(modifier, name)
    local behavior, ability = nil, nil
    pcall(function()
        behavior = rawget(modifier, "behavior")
        ability = rawget(modifier, "ability")
    end)
    return behavior == "triggerdisplay" and type(ability) == "table" and string.lower(tostring(rawget(ability, "name") or "")) == name
end

--- The card with this name kept beside a live trigger, and whether another trigger
--- there has the name too (so the card may be that one's).
--- @param live table
--- @param name string
--- @return table|nil card
--- @return boolean shared
local function CardAndSharers(live, name)
    local roots = SearchRoots(live)
    local wanted = string.lower(name or "")
    local card, shared = nil, false
    if #roots == 0 or wanted == "" then
        return nil, false
    end
    live = g_liveOf[live] or live
    --the nearest list first, so a card right beside the trigger wins over one further away.
    for _, root in ipairs(roots) do
        EachInList(root, function(modifier)
            if modifier ~= live then
                if IsCardNamed(modifier, wanted) then
                    card = card or modifier
                elseif TriggerBlocks.Kind(modifier) ~= nil and string.lower(CardName(modifier)) == wanted then
                    shared = true
                end
            end
            return false
        end)
    end
    return card, shared
end

--- The list a card sits in and its place, looked for everywhere the trigger's card
--- may be (given the trigger, then the card). Defined below, after ListHolding.
--- @type fun(record: table, card: table): table|nil, integer|nil
local CardHolder

--- The list a modifier sits in inside its entry, and its place.
--- @param root table
--- @param target table
--- @return table|nil, integer|nil
local function ListHolding(root, target)
    local list, index = nil, nil
    EachInList(root, function(modifier, inList, at)
        if modifier == target then
            list, index = inList, at
            return true
        end
        return false
    end)
    return list, index
end

CardHolder = function(record, card)
    for _, root in ipairs(SearchRoots(record)) do
        local list, index = ListHolding(root, card)
        if list ~= nil then
            return list, index
        end
    end
    return nil, nil
end

--- The card each live trigger was last found with, and the name it had then. A trigger
--- renamed since still finds its card, which is renamed with it on Save.
--- @type table<table, {card: table, name: string}>
local g_cardOf = setmetatable({}, { __mode = "k" })

--- The card of a live trigger: the display beside it with its name.
--- @param record table
--- @return table|nil
local function FindCard(record)
    local live = g_liveOf[record] or record
    local card = CardAndSharers(record, CardName(record))
    if card == nil then
        --renamed since: the card it had, while that is still there under the old name
        --and no other trigger has taken the name.
        local known = g_cardOf[live]
        if known ~= nil and IsCardNamed(known.card, known.name) and CardHolder(record, known.card) ~= nil then
            local _, shared = CardAndSharers(record, known.name)
            if not shared then
                card = known.card
            end
        end
    end
    if card ~= nil then
        g_cardOf[live] = { card = card, name = string.lower(tostring(rawget(card.ability, "name") or "")) }
    end
    return card
end

--- Takes a card away from beside a live trigger.
--- @param record table
--- @param card table
local function RemoveCard(record, card)
    local list, index = CardHolder(record, card)
    if list ~= nil and index ~= nil then
        table.remove(list, index)
    end
    g_cardOf[g_liveOf[record] or record] = nil
end

--- The card's type for a trigger's action.
--- @param action any the editor's action value
--- @return string
local function CardTypeFor(action)
    if action == "free" or action == "passive" then
        return action
    end
    return "trigger"
end

--- Whether two keyword lists hold the same keywords, in any order.
--- @param first any
--- @param second any
--- @return boolean
local function SameKeywords(first, second)
    if type(first) ~= "table" or type(second) ~= "table" or #first ~= #second then
        return false
    end
    for _, keyword in ipairs(first) do
        if not table.contains(second, keyword) then
            return false
        end
    end
    return true
end

--The card has its own type and keywords. While they match the trigger's they follow its
--action and keywords, so the tooltip stays true; a card that differs on purpose is kept.
FIELDS.action.changed = function(values, previous)
    if values.cardType ~= nil and values.cardType == CardTypeFor(previous) then
        values.cardType = CardTypeFor(values.action)
    end
end
FIELDS.keywords.changed = function(values, previous)
    if values.cardKeywords ~= nil and SameKeywords(values.cardKeywords, previous or {}) then
        values.cardKeywords = DeepCopy(values.keywords or {})
    end
end

--- A card field: one of the display's own fields (ability.<field>).
--- @param field string
--- @return BlockField
local function CardField(field)
    return {
        touches = { "ability" },
        read = function(partner)
            local ability = rawget(partner, "ability")
            if type(ability) ~= "table" then
                return ""
            end
            return tostring(Block.FieldValue(ability, field) or "")
        end,
        write = function(partner, value)
            local ability = rawget(partner, "ability")
            if type(ability) == "table" and Block.FieldValue(ability, field) ~= value then
                ability[field] = value
            end
        end,
    }
end

--- The card's keywords, read and written as the trigger's are (a sorted list).
--- @type BlockField
local CARD_KEYWORDS = {
    touches = { "ability" },
    read = function(partner)
        local ability = rawget(partner, "ability")
        return type(ability) == "table" and AbilityBlocks.Fields.keywords.read(ability) or {}
    end,
    write = function(partner, value, original)
        local ability = rawget(partner, "ability")
        if type(ability) == "table" then
            AbilityBlocks.Fields.keywords.write(ability, value, original)
        end
    end,
}

local CARD_FIELDS = {
    cardTrigger = CardField("trigger"),
    cardEffect = CardField("effect"),
    cardFlavor = CardField("flavor"),
    cardDistance = CardField("distance"),
    cardTarget = CardField("target"),
    --shown in the card's heading; kept as saved.
    cardCost = CardField("cost"),
    cardType = CardField("type"),
    cardKeywords = CARD_KEYWORDS,
    --renaming the trigger renames its card, so the link holds.
    name = {
        touches = { "ability" },
        read = function(partner)
            local ability = rawget(partner, "ability")
            return type(ability) == "table" and tostring(rawget(ability, "name") or "") or ""
        end,
        write = function(partner, value, original)
            local ability = rawget(partner, "ability")
            if type(ability) ~= "table" or value == nil then
                return
            end
            --the link is by name in any case: a name that already matches is left as written.
            --Any other name is brought back in line, also when the trigger was renamed
            --somewhere else (the Advanced tab) and the card was only found by memory.
            local current = string.lower(tostring(rawget(ability, "name") or ""))
            if current ~= string.lower(tostring(value)) then
                ability.name = value
            end
        end,
    },
}

--- The list that holds a live trigger and its place in it, where a new card
--- goes right after it; nil when the trigger is not in a stored record yet.
--- @param record table
--- @return table|nil list
--- @return number|nil index
local function CardPlace(record)
    local root = RootOf(record)
    if root == nil then
        return nil, nil
    end
    return ListHolding(root, g_liveOf[record] or record)
end

local CARD_NO_PLACE = "could not find where this trigger is kept, so its Display Tooltip cannot be added"

--- @type BlockPartner
local CARD = {
    find = FindCard,
    fields = CARD_FIELDS,
    toggle = "card",
    canCreate = function(record)
        local list, index = CardPlace(record)
        if list == nil or index == nil then
            return CARD_NO_PLACE
        end
        return nil
    end,
    create = function(record)
        local list, index = CardPlace(record)
        if list == nil or index == nil then
            error(CARD_NO_PLACE)
        end
        local card = CharacterModifier.new{
            guid = dmhub.GenerateGuid(),
            name = CardName(record),
            description = "",
            behavior = "triggerdisplay",
        }
        CharacterModifier.TypeInfo.triggerdisplay.init(card)
        local display = card.ability --[[@as TriggeredAbilityDisplay]]
        display.name = CardName(record)
        --typed and tagged as the trigger is.
        display.type = CardTypeFor(FIELDS.action.read(record))
        local keywords = {}
        for _, keyword in ipairs(FIELDS.keywords.read(record) or {}) do
            keywords[keyword] = true
        end
        display.keywords = keywords
        --a new card starts as "Ranged 10 / One creature": say Self when the steps land on
        --the owner, and use the trigger's own range when it watches others in one.
        local affects = FIELDS.affects.read(record)
        local who = FIELDS.who.read(record)
        local range = tonumber(FIELDS.range.read(record))
        --a power roll trigger on your own rolls is about you; its "affects" is "you" until
        --the author picks, so it decides nothing. A triggered ability's own choice counts.
        local aboutOwner = who == "self" and (TriggerBlocks.Kind(record) ~= "ta" or affects == "self" or affects == "triggerer")
        if aboutOwner then
            display.distance = "Self"
            display.target = "Self"
        elseif range ~= nil and who ~= "self" then
            --%s, not %d: a range like 2.5 must not make the Save fail.
            display.distance = "Ranged " .. tostring(math.tointeger(range) or range)
        end
        --the same source and domains as the trigger, as content's cards have.
        for _, key in ipairs({ "source", "sourceguid", "domains" }) do
            local value = rawget(record, key)
            if value ~= nil then
                card[key] = DeepCopy(value)
            end
        end
        table.insert(list, index + 1, card)
        return card
    end,
    remove = RemoveCard,
}

SLOTS.card = {
    kind = "choice",
    default = "on",
    options = {
        { id = "on", text = "has a Display Tooltip" },
        { id = "off", text = "has no Display Tooltip" },
    },
}

--- The card as the game draws it. A card the trigger already has shows its own type,
--- keywords and cost; a new one shows what it will be given (the trigger's).
--- @param model table
--- @param saved table the trigger as it would save
--- @param options table
--- @return Panel|nil
local function CardPreview(model, saved, options)
    local values = model.values or {}
    local keywords = {}
    local listed = values.cardKeywords or values.keywords
    for _, keyword in ipairs(type(listed) == "table" and listed or {}) do
        keywords[keyword] = true
    end
    local display = TriggeredAbilityDisplay.new{
        guid = "preview",
        name = tostring(values.name or ""),
        type = values.cardType or CardTypeFor(FIELDS.action.read(saved)),
        cost = tostring(values.cardCost or ""),
        keywords = keywords,
        trigger = tostring(values.cardTrigger or ""),
        effect = tostring(values.cardEffect or ""),
        flavor = tostring(values.cardFlavor or ""),
        distance = tostring(values.cardDistance or ""),
        target = tostring(values.cardTarget or ""),
    }
    return display:Render{ width = options.width, halign = options.halign, valign = options.valign }
end

--- The card's lines the author types over in place.
--- @param model table
--- @return table[]
local function CardLines(model)
    local values = (model or {}).values or {}
    if values.card ~= "on" then
        return {}
    end
    local lines = {
        { slot = "cardTrigger", value = tostring(values.cardTrigger or ""), what = "trigger text", prefix = "<b>Trigger:</b>", empty = "+ trigger text", multiline = true },
        { slot = "cardEffect", value = tostring(values.cardEffect or ""), what = "effect text", prefix = "<b>Effect:</b>", empty = "+ effect text", multiline = true },
        { slot = "cardDistance", value = tostring(values.cardDistance or ""), what = "distance", prefix = "<b>Distance:</b>" },
        { slot = "cardTarget", value = tostring(values.cardTarget or ""), what = "target", prefix = "<b>Target:</b>" },
    }
    local flavor = tostring(values.cardFlavor or "")
    lines[#lines + 1] = { slot = "cardFlavor", value = flavor, what = "flavor text", match = flavor ~= "" and { flavor } or nil, empty = "+ flavor text", multiline = true }
    --a passive card draws its effect without the "Effect:" label.
    local effect = tostring(values.cardEffect or "")
    if effect ~= "" then
        lines[2].match = { effect }
    end
    return lines
end

Block.RegisterHost{
    id = "trigger",
    title = "Edit Trigger",
    upload = AbilityBlocks.UploadOwner,
    locate = AbilityBlocks.Locate,
    claims = function(record)
        return TriggerBlocks.Kind(record) ~= nil
    end,
    fields = FIELDS,
    stepsField = "behaviors",
    stepsOwner = TriggerBlocks.Inner,
    --a power roll trigger with no follow-up gets one when its first block is added.
    stepsCreate = CreateFollowUp,
    --a power roll trigger's before-the-roll blocks: a second list.
    stepLists = { { field = "beforeBlocks", owner = TriggerBlocks.BeforeInner, create = CreateBefore } },
    advancedBlock = "ability.advanced",
    records = TableTriggers,
    stepName = AbilityBlocks.StepName,
    --the card players see (the display), or with the toggle above it off, the card it would
    --get: never an ability card, which a trigger is not.
    preview = function(saved, options, model)
        if model == nil or rawget(_G, "TriggeredAbilityDisplay") == nil then
            return nil
        end
        return CardPreview(model, saved, options)
    end,
    --the card toggle sits right above the card it turns on or off.
    cardRows = {
        { id = "card", sentence = { "It ", { slot = "card" } }, slots = SLOTS, hint = "A tooltip is generated for the player." },
        --how much the app runs it (a power roll trigger has no such setting).
        { id = "automation", sentence = { "This ability is ", { slot = "automation" } }, slots = SLOTS, when = ForKind("ta"), hint = "The level of automation is noted to players." },
        {
            id = "automationNotes",
            input = AbilityBlocks.AutomationNotesRow.input,
            when = function(values)
                return ForKind("ta")(values) and AbilityBlocks.AutomationNotesRow.when(values)
            end,
        },
    },
    sections = SECTIONS,
    partner = CARD,
    templates = {
        label = "Quick start",
        items = TRIGGER_STARTERS,
        --blank: nothing to do yet, no roll change and no condition.
        blank = function(model)
            return #(model.blocks or {}) == 0 and #(model.rollChanges or {}) == 0 and tostring((model.values or {}).condition or "") == ""
        end,
    },
    lists = { rollChanges = ROLL_CHANGE_LIST },
    checks = function(model)
        local result = {}
        local values = model.values or {}
        --the timing switched since the last Save: what saving it drops or changes.
        for _, line in ipairs(TriggerBlocks.TimingWarnings(model)) do
            result[#result + 1] = { severity = "warning", text = line }
        end
        --a choice kept from before the event changed ("the attacker" on start of turn):
        --the engine would find no one there, so say so rather than drop it.
        local affects = values.affects
        if affects ~= nil then
            local fits = false
            for _, option in ipairs(AffectsOptions(nil, values)) do
                fits = fits or option.id == affects
            end
            if not fits then
                local words = tostring(affects)
                for _, option in ipairs(AFFECTS) do
                    if option.id == affects then
                        words = option.text
                    end
                end
                result[#result + 1] = { severity = "warning", text = string.format("Who it affects: \"%s\" doesn't apply to this event. Pick someone else.", words) }
            end
        end
        --"within N squares of you" saves a number: a formula there would not be saved.
        for _, instance in ipairs(model.rollChanges or {}) do
            local target = instance.values or {}
            if instance.block == "trigger.roll.target" and target.from == "distance" and tonumber(target.range) == nil then
                result[#result + 1] = { severity = "warning", text = "Change the target: the number of squares must be a number, so it was not saved." }
            end
        end
        --a round-trip failure is for whoever builds the editor, so only they see it.
        if model.savesUnchanged == false and rawget(_G, "BlockEditor") ~= nil and BlockEditor.SimpleEnabled() then
            result[#result + 1] = { severity = "danger", text = "Saving would change this trigger: report it as a Block Editor bug." }
        end
        return result
    end,
    cardLines = function(saved, model)
        return CardLines(model)
    end,
    --the ability host's shelf and add rows: a trigger's steps are an ability's steps.
    addTexts = AbilityBlocks.Host.addTexts,
    shelfCommon = AbilityBlocks.Host.shelfCommon,
    --the ability's shelf, with the roll changes as their own category.
    shelfCategories = (function()
        local result = { { title = "Change the roll", group = "rolls", blocks = { "trigger.roll.damage", "trigger.roll.mod", "trigger.roll.adddamage", "trigger.roll.potency", "trigger.roll.target", "trigger.roll.surges" } } }
        for _, category in ipairs(AbilityBlocks.Host.shelfCategories or {}) do
            result[#result + 1] = category
        end
        return result
    end)(),
    listNames = (function()
        local result = { rollchange = "Change the roll" }
        for kind, name in pairs(AbilityBlocks.Host.listNames or {}) do
            result[kind] = name
        end
        return result
    end)(),
    order = 30,
}

----------------------------------------------------------------------------
-- "This is [an ability | a triggered ability]". Switching changes the modifier's
-- type in place on Save, keeping its guids. The editor shows a converted copy
-- until then, and Save writes it into the live modifier.
----------------------------------------------------------------------------

--a triggered ability's own fields: dropped when it becomes an ability, and
--remembered (in the session's stash) so switching back restores them.
local TRIGGER_ONLY = {
    "trigger", "subject", "subjectRange", "conditionFormula", "mandatory", "triggerFilter",
    "characterConditionRequired", "characterConditionInflictedBySelf", "hostile", "whenActive",
    "allowDuplicateTriggers", "waitForOtherCasts", "triggerAfterCasts", "despawnBehavior",
    "auraBurstRadius", "triggerPrompt", "categorization", "modifierCustomTrigger",
    "customTriggerSubject", "save", "savedc",
}

--target types only a triggered ability has: an ability affects "creatures you target" instead.
local TRIGGER_TARGETS = {
    subject = true, attacker = true, departedcreature = true, casttargets = true, pathmoved = true,
    pathmovednodest = true, abilitycaster = true, abilitytarget = true, triggerer = true,
}

--- Which kind a modifier is: "ability", "triggered", or nil (neither).
--- @param modifier table
--- @return string|nil
local function KindOf(modifier)
    local behavior = nil
    pcall(function() behavior = rawget(modifier, "behavior") end)
    if behavior == "activated" and type(rawget(modifier, "activatedAbility")) == "table" then
        return "ability"
    elseif behavior == "trigger" and type(rawget(modifier, "triggeredAbility")) == "table" then
        return "triggered"
    end
    return nil
end

--- The saved fields of a record, copied (everything but `_tmp_` fields).
--- @param record table
--- @return table
local function SavedFields(record)
    local result = {}
    for key, value in pairs(record) do
        if type(key) ~= "string" or not string.starts_with(key, "_tmp_") then
            result[key] = DeepCopy(value)
        end
    end
    return result
end


--- Abilities in monsters' own ability lists (the switch is off there).
--- @param record table
--- @return boolean
local function InMonsterList(record)
    for _, monster in pairs(assets.monsters or {}) do
        local list = nil
        pcall(function() list = monster.info.properties.innateActivatedAbilities end)
        for _, ability in ipairs(type(list) == "table" and list or {}) do
            if ability == record then
                return true
            end
        end
    end
    return false
end

--- The `activated` modifier holding an ability, found through where it is stored.
--- @param ability table
--- @return table|nil
local function ModifierHolding(ability)
    local source = AbilityBlocks.SourceOf(ability)
    if source == nil or source.path == nil or #source.path == 0 then
        return nil
    end
    local rows = dmhub.GetTable(source.tableid)
    local item = rows ~= nil and rows[source.key] or nil
    if type(item) ~= "table" then
        return nil
    end
    local parentPath = { table.unpack(source.path, 1, #source.path - 1) }
    local parent = #parentPath == 0 and item or GetObjectAtPath(item, parentPath)
    if type(parent) == "table" and KindOf(parent) == "ability" and rawget(parent, "activatedAbility") == ability then
        return parent
    end
    return nil
end

--- The inner ability a live modifier held before it was switched, so a kind-changing
--- Save can forget where that ability was stored (it is replaced, not moved).
--- @type table<table, table>
local g_oldInner = setmetatable({}, { __mode = "k" })

--- Converts a copy of a modifier to the other kind. An ability that becomes a trigger keeps
--- its distance, targets and steps and asks the player first; its category does not carry.
--- @param modifier table a copy; changed and returned
--- @param toKind string "ability" or "triggered"
--- @param stash table what each kind dropped this session, to restore on switching back
--- @param live table the live modifier it stands for
--- @return table
local function ConvertModifier(modifier, toKind, stash, live)
    if live ~= nil and g_oldInner[live] == nil then
        g_oldInner[live] = rawget(live, "activatedAbility") or rawget(live, "triggeredAbility")
    end
    local fromKind = KindOf(modifier)
    if fromKind == nil or fromKind == toKind then
        return modifier
    end
    if toKind == "triggered" then
        local ability = rawget(modifier, "activatedAbility")
        stash.ability = DeepCopy(ability)
        local trigger = TriggeredAbility.Create()
        for key, value in pairs(SavedFields(ability)) do
            trigger[key] = value
        end
        --a triggered ability's category is always "Triggered Ability" (the type's own).
        trigger.categorization = nil
        local before = stash.triggered
        --each kind keeps its own action: the one it had as a trigger, else no action (most
        --triggers fire by themselves). An ability's maneuver has no triggered card type.
        trigger.actionResourceId = before ~= nil and before.actionResourceId or nil
        if before ~= nil then
            for _, key in ipairs(TRIGGER_ONLY) do
                if before[key] ~= nil then
                    trigger[key] = DeepCopy(before[key])
                end
            end
            --a trigger-only target that was mapped to "creatures you target" comes back.
            if before.targetType ~= nil and rawget(trigger, "targetType") == "target" then
                trigger.targetType = before.targetType
            end
        else
            --it was used by choice, so it keeps asking the player.
            trigger.mandatory = false
        end
        modifier.activatedAbility = nil
        modifier.triggeredAbility = trigger
        modifier.behavior = "trigger"
        --the Advanced editor shows and copies the limit from the modifier's own fields.
        local limit = rawget(trigger, "usageLimitOptions")
        if type(limit) == "table" and limit.resourceRefreshType ~= nil and limit.resourceRefreshType ~= "none" then
            modifier.resourceRefreshType = limit.resourceRefreshType
            modifier.numCharges = limit.charges
        end
    else
        local trigger = rawget(modifier, "triggeredAbility")
        local before = {}
        for _, key in ipairs(TRIGGER_ONLY) do
            local value = rawget(trigger, key)
            if value ~= nil then
                before[key] = DeepCopy(value)
            end
        end
        before.targetType = rawget(trigger, "targetType")
        before.actionResourceId = rawget(trigger, "actionResourceId")
        stash.triggered = before
        local fields = SavedFields(trigger)
        for _, key in ipairs(TRIGGER_ONLY) do
            fields[key] = nil
        end
        --the action it had as an ability, when switched back; else the trigger's carries over
        --(a triggered action used by hand stays one).
        if stash.ability ~= nil then
            fields.actionResourceId = rawget(stash.ability, "actionResourceId")
        end
        if TRIGGER_TARGETS[fields.targetType or ""] then
            fields.targetType = "target"
        end
        local ability = ActivatedAbility.Create()
        --Create marks it brand new, which makes the Advanced editor offer templates for it.
        ability._tmp_isNewAbility = false
        for key, value in pairs(fields) do
            ability[key] = value
        end
        --a plain "Ability", or the category it had before it was switched this session.
        local category = stash.ability ~= nil and rawget(stash.ability, "categorization") or nil
        ability.categorization = category or "Ability"
        modifier.triggeredAbility = nil
        modifier.activatedAbility = ability
        modifier.behavior = "activated"
    end
    pcall(function()
        local inner = rawget(modifier, "triggeredAbility") or rawget(modifier, "activatedAbility")
        inner:SetDomains(modifier:Domains())
    end)
    g_liveOf[modifier] = live
    return modifier
end

Block.RegisterKindSwitch{
    label = "This is",
    hint = "Abilities require a user to activate them. Triggers respond to an event happening in the game.",
    kinds = {
        { id = "ability", text = "an ability", host = "ability" },
        { id = "triggered", text = "a triggered ability", host = "trigger" },
    },
    kindOf = KindOf,
    ownerOf = function(record, owner)
        if owner ~= nil and KindOf(owner) ~= nil then
            return owner
        end
        if KindOf(record) ~= nil then
            return record
        end
        return ModifierHolding(record)
    end,
    disabledReason = function(record)
        if InMonsterList(record) then
            return "A monster's abilities can't become triggered abilities here yet. Add a trigger to one of the monster's features instead."
        end
        return nil
    end,
    recordFor = function(modifier, kind)
        if kind == "ability" then
            return rawget(modifier, "activatedAbility")
        end
        return modifier
    end,
    wrap = function(modifier, saved, kind)
        if kind == "ability" then
            modifier.activatedAbility = saved
            return modifier
        end
        return saved
    end,
    convert = ConvertModifier,
    --a new trigger shows a card when its action calls for one, unless one is found.
    afterOpen = function(model, kind)
        if kind ~= "triggered" or model.partnerSource ~= nil then
            return
        end
        local action = (model.values or {}).action
        if action == "trigger" or action == "free" then
            model.values.card = "on"
        end
    end,
    --a trigger switched to an ability: its card goes, unless another trigger uses it
    --or the ability already had it when this session started.
    afterSave = function(live, fromKind, toKind, stash, start)
        --the replaced inner ability keeps its guid: forget its stored place, so an editor
        --still holding it cannot be pointed at the new one.
        local old = g_oldInner[live]
        g_oldInner[live] = nil
        if old ~= nil and old ~= rawget(live, "activatedAbility") and old ~= rawget(live, "triggeredAbility") then
            AbilityBlocks.RememberSource(old, nil)
        end
        if toKind ~= "ability" then
            return
        end
        local ability = rawget(live, "activatedAbility")
        local name = ability ~= nil and tostring(rawget(ability, "name") or "") or ""
        local card, shared = CardAndSharers(live, name)
        if card == nil or shared or KindOf(start) == "ability" then
            return
        end
        RemoveCard(live, card)
    end,
}

TriggerBlocks.ConvertKind = ConvertModifier

----------------------------------------------------------------------------
-- "It happens [after the event | during the roll]": a triggered ability or a
-- power roll trigger. Switching maps the editor's values at once; Save rebuilds
-- the modifier as the other type, and the checks name what that drops.
----------------------------------------------------------------------------

--a power roll trigger's own fields, cleared when it becomes a triggered ability.
local POWER_ROLL_ONLY = {
    "rules", "forceReroll", "powerRollModifier", "additionalCostModifiers", "type", "targetType",
    "trigger", "multitarget", "range", "damageType", "castingFilter", "castingCostOverride",
    "usableWhileSurprised", "autoActivate", "abilityTargets", "abilityFilter", "targetFilter",
}

--settings only the Advanced tab shows: for each kind, the ones the other kind has no place for.
local ADVANCED_ONLY = {
    ta = { "triggerFilter", "characterConditionRequired", "characterConditionInflictedBySelf", "hostile",
        "whenActive", "allowDuplicateTriggers", "waitForOtherCasts", "triggerAfterCasts", "despawnBehavior",
        "auraBurstRadius", "triggerPrompt" },
    prt = { "forceReroll", "additionalCostModifiers", "multitarget", "damageType", "castingFilter",
        "castingCostOverride", "usableWhileSurprised", "autoActivate", "abilityTargets", "abilityFilter" },
}

--a triggered ability's cost, usage limit and action: dropped from the steps it keeps as a
--power roll trigger's follow-up (the checks say so before Save).
local FOLLOW_UP_DROPS = { "usageLimitOptions", "resourceCost", "resourceNumber", "actionResourceId" }

--who sets it off, when the other kind has no such choice: the nearest one it has.
local NEAREST_WHO = { otherheroes = "ally", selfandheroes = "selfally", other = "any" }

--- Whether a saved setting holds something (not nil, false, "" or an empty table).
--- @param value any
--- @return boolean
local function IsSet(value)
    if value == nil or value == false or value == "" then
        return false
    end
    if type(value) == "table" then
        return next(value) ~= nil
    end
    return true
end

--- The Advanced-only settings a trigger has set, by name, which switching its timing drops.
--- @param record table
--- @return string[]
function TriggerBlocks.AdvancedOnly(record)
    local result = {}
    local kind = TriggerBlocks.Kind(record)
    local holder = kind == "ta" and TriggeredAbilityOf(record) or record
    if kind == nil or holder == nil then
        return result
    end
    for _, key in ipairs(ADVANCED_ONLY[kind]) do
        local value = rawget(holder, key)
        if IsSet(value) and not (kind == "prt" and key == "damageType" and value == "all") then
            result[#result + 1] = key
        end
    end
    return result
end

--- Rebuilds a copy of a trigger as the other kind, in place: the steps in "When it's
--- used" move with it and the guid stays. The fields are then written into it by the
--- editor (Save writes every value after a field that reshapes the record).
--- @param record table the copy being saved
--- @param toKind string "ta" or "prt"
function TriggerBlocks.ConvertTiming(record, toKind)
    local fromKind = TriggerBlocks.Kind(record)
    if fromKind == nil or fromKind == toKind or (toKind ~= "ta" and toKind ~= "prt") then
        return
    end
    if toKind == "prt" then
        local inner = TriggeredAbilityOf(record)
        record.triggeredAbility = nil
        --the usage limit the Advanced editor copies onto the modifier: a power roll trigger has none.
        record.resourceRefreshType = nil
        record.numCharges = nil
        record.behavior = "powertabletrigger"
        CharacterModifier.TypeInfo.powertabletrigger.init(record)
        if inner ~= nil then
            --its card is now linked by the modifier's name.
            local name = rawget(inner, "name")
            if type(name) == "string" and name ~= "" then
                record.name = name
            end
        end
        --the Advanced form shows the power modifier's name and keeps it the same as the trigger's.
        record.powerRollModifier.name = rawget(record, "name") or ""
        if inner ~= nil then
            for _, key in ipairs(TRIGGER_ONLY) do
                inner[key] = nil
            end
            --the trigger itself now takes the action and the cost, and it has no usage limit.
            --Left on the follow-up they would be asked for a second time.
            for _, key in ipairs(FOLLOW_UP_DROPS) do
                inner[key] = nil
            end
            --as the Advanced editor makes a power roll trigger's follow-up.
            inner.trigger = "custom"
            inner.modifierCustomTrigger = true
            record.powerRollModifier.hasCustomTrigger = true
            record.powerRollModifier.customTrigger = inner
        end
    else
        --a follow-up that is switched off never ran, so its steps do not move across.
        local inner = TriggerBlocks.Inner(record)
        for _, key in ipairs(POWER_ROLL_ONLY) do
            record[key] = nil
        end
        record.behavior = "trigger"
        if inner ~= nil then
            inner.modifierCustomTrigger = nil
            record.triggeredAbility = inner
        else
            CharacterModifier.TypeInfo.trigger.init(record)
        end
        --a triggered ability's card is linked by the inner ability's name.
        record.triggeredAbility.name = rawget(record, "name") or ""
    end
    pcall(function()
        local inner = TriggerBlocks.Inner(record)
        if inner ~= nil then
            inner:SetDomains(record:Domains())
        end
    end)
end

--- A new trigger of one kind, to read the editor's starting values from.
--- @param kind string
--- @return table
local function BlankOf(kind)
    local record = { behavior = kind == "prt" and "powertabletrigger" or "trigger" }
    if kind == "prt" then
        CharacterModifier.TypeInfo.powertabletrigger.init(record)
    else
        record.triggeredAbility = TriggeredAbility.Create()
    end
    return record
end

--- Rewrites a requirement in the other kind's names: each part must read as a test
--- the other kind also offers, about the creature that set it off or about you.
--- @param text any the formula
--- @param fromKind string
--- @param toKind string
--- @param eventId any the editor's event id
--- @return string|nil the rewritten formula, or nil when a part can't be rewritten
local function RewriteRequirement(text, fromKind, toKind, eventId)
    text = tostring(text or "")
    if trim(text) == "" then
        return ""
    end
    local ast = Block.ParseFormula(text)
    if ast == nil then
        return nil
    end
    local fromScope = TriggerBlocks.ConditionScope(fromKind, eventId)
    local toScope = TriggerBlocks.ConditionScope(toKind, eventId)
    --the creature that set it off comes first in both scopes; "you" is in both.
    local roleMap = { [fromScope.roles[1].id] = toScope.roles[1], you = nil }
    for _, role in ipairs(toScope.roles) do
        if role.id == "you" then
            roleMap.you = role
        end
    end
    local offered = {}
    for _, test in ipairs(Block.TestsFor(toScope)) do
        offered[test.id] = offered[test.id] or test
    end
    --- @param node BlockFormulaNode
    --- @return BlockFormulaNode|nil
    local function Convert(node)
        if node.k == "and" or node.k == "or" then
            local left, right = Convert(node.l), Convert(node.r)
            if left == nil or right == nil then
                return nil
            end
            local copy = DeepCopy(node)
            copy.l, copy.r = left, right
            return copy
        end
        local test, values = Block.ReadTest(node, fromScope)
        local target = test ~= nil and offered[test.id] or nil
        if target == nil or target.write == nil or values == nil then
            return nil
        end
        values = DeepCopy(values)
        if values.who ~= nil then
            local role = roleMap[values.who]
            if role == nil then
                return nil
            end
            values.who = role.id
            values.prefix = role.write ~= "" and role.write or nil
        end
        local ok, out = pcall(target.write, values, nil, toScope)
        if not ok or type(out) ~= "table" then
            return nil
        end
        --only a part that reads back as the same test counts as rewritten.
        local back = Block.ReadTest(out, toScope)
        if back == nil or back.id ~= target.id then
            return nil
        end
        out.parens = node.parens
        return out
    end
    local converted = Convert(ast)
    return converted ~= nil and Block.PrintFormula(converted) or nil
end

--- The timing just changed: maps who sets it off and the requirement to the new kind,
--- and fills the new kind's own slots with a new trigger's values. Switching back
--- before saving restores what the mapping changed.
--- @param values table the editor's values, already holding the new kind
--- @param previous any the kind before
function TriggerBlocks.SwitchTimingValues(values, previous)
    local toKind = values.kind
    if previous == toKind or (previous ~= "ta" and previous ~= "prt") or (toKind ~= "ta" and toKind ~= "prt") then
        return
    end
    local stash = values.timingStash
    if type(stash) == "table" and stash.kind == toKind then
        if values.who == stash.mappedWho then
            SetWithMirrors(values, "who", stash.who)
        end
        if values.condition == stash.mappedCondition then
            SetWithMirrors(values, "condition", stash.condition)
        end
        if values.action == stash.mappedAction then
            values.action = stash.action
            FIELDS.action.changed(values, stash.mappedAction)
        end
        values.timingStash = nil
    else
        local who = values.who
        local mappedWho = who
        local known = false
        for _, entry in ipairs(WHO) do
            if entry.id == who then
                known = true
                if entry[toKind] == nil then
                    mappedWho = NEAREST_WHO[who] or "self"
                end
            end
        end
        if not known then
            mappedWho = "self"
        end
        local condition = values.condition
        local mappedCondition = RewriteRequirement(condition, previous, toKind, values.event) or ""
        --an action the editor has no word for (kept as saved) is the old kind's own: a triggered action.
        local action = values.action
        local mappedAction = action
        if type(action) == "string" and string.sub(action, 1, #previous + 1) == previous .. ":" then
            mappedAction = "trigger"
        end
        SetWithMirrors(values, "who", mappedWho)
        SetWithMirrors(values, "condition", mappedCondition)
        values.action = mappedAction
        FIELDS.action.changed(values, action)
        values.timingStash = { kind = previous, who = who, condition = condition, mappedWho = mappedWho, mappedCondition = mappedCondition, action = action, mappedAction = mappedAction }
    end
    local blank = BlankOf(toKind)
    for slotId, field in pairs(FIELDS) do
        if values[slotId] == nil then
            local ok, value = pcall(field.read, blank)
            if ok then
                values[slotId] = value
            end
        end
    end
end

--- What a choice reads as ("an ally").
--- @param list {id: string, text: string}[]
--- @param id any
--- @return string
local function TextOf(list, id)
    for _, entry in ipairs(list) do
        if entry.id == id then
            return entry.text
        end
    end
    return tostring(id)
end

--- The checks' lines while the timing differs from the last Save: what Save drops
--- ("Saving drops: Halve the damage."), and who sets it off when that changed.
--- @param model table
--- @return string[]
function TriggerBlocks.TimingWarnings(model)
    local result = {}
    local values = model.values or {}
    local saved = model.savedValues or model.openValues or {}
    local toKind = values.kind
    if saved.kind == nil or toKind == saved.kind then
        return result
    end
    local drops = {}
    local stash = values.timingStash
    if type(stash) == "table" and trim(tostring(stash.condition or "")) ~= "" and stash.mappedCondition == "" then
        drops[#drops + 1] = string.format("the requirement \"%s\"", tostring(stash.condition))
    end
    if toKind == "ta" then
        for _, instance in ipairs(model.rollChanges or {}) do
            local decl = Block.GetBlock(instance.block)
            drops[#drops + 1] = decl ~= nil and decl.label or tostring(instance.block)
        end
        local before = #(model.beforeBlocks or {})
        if before > 0 then
            drops[#drops + 1] = before == 1 and "the block before the roll" or string.format("the %d blocks before the roll", before)
        end
        if trim(tostring(values.beforeCondition or "")) ~= "" then
            drops[#drops + 1] = "the requirement before the roll"
        end
        if values.prtResource ~= nil and values.prtResource ~= "none" then
            drops[#drops + 1] = "its cost"
        end
    else
        if values.resource ~= nil and values.resource ~= "none" then
            drops[#drops + 1] = "its cost"
        end
        if values.limit ~= nil and values.limit ~= "none" then
            drops[#drops + 1] = "its usage limit"
        end
    end
    local advanced = values.advancedOnly
    if type(advanced) == "table" and #advanced > 0 then
        drops[#drops + 1] = "settings from the Advanced tab"
    end
    if #drops > 0 then
        result[#result + 1] = string.format("Saving drops: %s.", table.concat(drops, ", "))
    end
    --what is left may do nothing at all (a trigger whose only effect was a roll change,
    --switched to after the event): say so, as it would otherwise fail silently in play.
    local steps = #(model.blocks or {})
    if toKind == "ta" and steps == 0 then
        result[#result + 1] = "After saving it does nothing: add a step to \"When it's used\"."
    elseif toKind == "prt" and steps == 0 and #(model.rollChanges or {}) == 0 and #(model.beforeBlocks or {}) == 0 then
        result[#result + 1] = "After saving it does nothing: add a roll change or a step."
    end
    if type(stash) == "table" and stash.action ~= stash.mappedAction then
        result[#result + 1] = "Its action becomes a triggered action."
    end
    if type(stash) == "table" and stash.who ~= stash.mappedWho then
        result[#result + 1] = string.format("Who sets it off changes from \"%s\" to \"%s\".", TextOf(WHO, stash.who), TextOf(WHO, stash.mappedWho))
    end
    return result
end
