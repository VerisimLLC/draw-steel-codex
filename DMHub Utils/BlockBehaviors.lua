local mod = dmhub.GetModLoading()

--[[
 BlockBehaviors: helpers for declaring the Block Editor's blocks beside the
 ability behaviours they read (an ActivatedAbility's steps). Loads after
 Block.lua, before the game rules, so a behaviour's file can declare its
 block right under the type.

     Block.RegisterBehaviorBlock{
         id = "ability.heal", family = "step", group = "help", label = "Heal",
         claims = { "ActivatedAbilityHealBehavior" },
         sentence = { "Heal ", { slot = "who" }, " for ", { slot = "amount" }, "." },
         slots = { who = Block.WhoSlot(), amount = { kind = "formula", style = "formula", default = "1" } },
         fields = { who = Block.WhoField(), amount = { field = "roll" } },
     }

 Each slot reads one field (or a codec's read). A field that is not saved
 reads as the type's own default, as the game reads it (Block.FieldValue);
 a codec's default is only for a field neither has. Writing starts from the saved
 behaviour and sets only the fields whose value differs from what the saved
 one reads as, so an untouched field keeps its saved spelling.
]]

--- How one slot reads and writes a behaviour.
--- @class BlockFieldCodec
--- @field field? string the behaviour field it shows
--- @field default? any what an absent field reads as
--- @field read? fun(behavior: ActivatedAbilityBehavior): any the slot value, when it is not one field as it is
--- @field write? fun(behavior: ActivatedAbilityBehavior, value: any) sets the behaviour for a value

--- A block declaration with its fields: Block.RegisterBehaviorBlock builds its read and write.
--- @class BlockBehaviorSpec: BlockDecl
--- @field fields table<string, BlockFieldCodec> by slot id
--- @field accept? fun(behavior: ActivatedAbilityBehavior, ctx: BlockContext): boolean whether this block can show a behaviour (otherwise it opens as an Advanced block)
--- @field new? fun(): ActivatedAbilityBehavior a new behaviour for a block dragged from the shelf; when absent, the claimed type's own creator (the one the Advanced editor's "add behavior" uses)
--- @field readBodies? fun(behavior: ActivatedAbilityBehavior, ctx: BlockContext): table<string, BlockInstance[]>|nil the lists in its bodies
--- @field writeBodies? fun(behavior: ActivatedAbilityBehavior, bodies: table<string, BlockInstance[]>, ctx: BlockContext) writes its bodies back into the behaviour

--- Whether a slot's new value is the one saved: formula slots compare by
--- meaning (Block.SameFormula), so "Might*2" retyped as "Might * 2" keeps the
--- saved spelling.
--- @param slot BlockSlot|nil
--- @param first any
--- @param second any
--- @return boolean
local function SameSlotValue(slot, first, second)
    if slot ~= nil and slot.kind == "formula" and type(first) == "string" and type(second) == "string" and Block.SameFormula ~= nil then
        return Block.SameFormula(first, second)
    end
    return Block.SameValue(first, second)
end

--- A slot's value for a behaviour.
--- @param behavior ActivatedAbilityBehavior
--- @param codec BlockFieldCodec
--- @return any
local function ReadField(behavior, codec)
    local value
    if codec.read ~= nil then
        value = codec.read(behavior)
    else
        value = Block.FieldValue(behavior, codec.field)
    end
    if value == nil then
        value = codec.default
    end
    if type(value) == "table" then
        value = DeepCopy(value)
    end
    return value
end

--- @param behavior ActivatedAbilityBehavior
--- @param codec BlockFieldCodec
--- @param value any
--- @param always? boolean write a plain field even when the value is what it reads as unsaved
local function WriteField(behavior, codec, value, always)
    if codec.write ~= nil then
        --what is saved already reads as this value: keep its own spelling
        --("2d10 +Agility") instead of the writer's rebuilt form.
        if codec.read ~= nil then
            local ok, current = pcall(codec.read, behavior)
            if ok and current ~= nil and Block.SameValue(current, value) then
                return
            end
        end
        codec.write(behavior, value)
    elseif codec.field ~= nil then
        --nothing saved and the value is what an unsaved field reads as (the type's
        --default, else the block's): leave it unsaved.
        if not always and rawget(behavior, codec.field) == nil and Block.SameValue(value, ReadField(behavior, codec)) then
            return
        end
        behavior[codec.field] = type(value) == "table" and DeepCopy(value) or value
    end
end

--- @type table<string, fun(): table>|nil each behaviour type name -> the creator registered for it
local g_creators = nil
--how many types were registered when g_creators was gathered.
local g_creatorsCount = -1

--- A new behaviour of a type, with the defaults the Advanced editor gives one.
--- A bare Type.new{} leaves out fields the game reads when the ability is
--- used (a float text's colour), and reading a field that was never set raises.
--- @param typeName string
--- @return table
local function NewBehavior(typeName)
    local abilityType = rawget(_G, "ActivatedAbility")
    --gathered again only when types were registered since (a mod that loads later): gathering
    --makes one sample of every type, so a type with no creator must not redo it each time.
    local registered = abilityType ~= nil and #(abilityType.Types or {}) or 0
    if abilityType ~= nil and (g_creators == nil or g_creatorsCount ~= registered) then
        g_creators = {}
        g_creatorsCount = registered
        for _, entry in ipairs(abilityType.Types or {}) do
            if entry.createBehavior ~= nil then
                local ok, sample = pcall(entry.createBehavior)
                local name = ok and type(sample) == "table" and rawget(sample, "typeName") or nil
                if type(name) ~= "string" and ok and type(sample) == "table" then
                    pcall(function() name = sample.typeName end)
                end
                --the first type registered for a game type wins: later ones are variants of it.
                if type(name) == "string" and g_creators[name] == nil then
                    g_creators[name] = entry.createBehavior
                end
            end
        end
    end
    local creator = g_creators ~= nil and g_creators[typeName] or nil
    if creator ~= nil then
        return creator()
    end
    return rawget(_G, typeName).new{}
end

--- Registers a block that reads and writes a behaviour's fields slot by slot.
--- @param spec BlockBehaviorSpec
function Block.RegisterBehaviorBlock(spec)
    local fields = spec.fields or {}
    spec.read = function(behavior, ctx)
        if spec.accept ~= nil and not spec.accept(behavior, ctx) then
            return nil
        end
        local values = {}
        for slotId, codec in pairs(fields) do
            values[slotId] = ReadField(behavior, codec)
        end
        local bodies = nil
        if spec.readBodies ~= nil then
            bodies = spec.readBodies(behavior, ctx)
        end
        return values, bodies
    end
    spec.write = function(values, saved, ctx, bodies)
        local behavior = saved
        local isNew = saved == nil
        if behavior == nil then
            if spec.new ~= nil then
                behavior = spec.new()
            else
                behavior = NewBehavior((spec.claims or {})[1] or "")
            end
        end
        --forced (the round-trip test) writes every slot, to prove each codec
        --writes back the form it read.
        local forced = ctx ~= nil and ctx.forced
        for slotId, codec in pairs(fields) do
            local value = values[slotId]
            --a new step saves every field it shows, even at its default: the game
            --reads these when the ability is used, and an unset field raises.
            local unset = isNew and codec.field ~= nil and codec.write == nil and value ~= nil and rawget(behavior, codec.field) == nil
            if forced or unset or not SameSlotValue((spec.slots or {})[slotId], value, ReadField(behavior, codec)) then
                WriteField(behavior, codec, value, unset)
            end
        end
        if spec.writeBodies ~= nil then
            spec.writeBodies(behavior, bodies or {}, ctx)
        end
        return behavior
    end
    Block.RegisterBlock(spec)
end

----------------------------------------------------------------------------
-- Who a step applies to (ActivatedAbilityBehavior.applyto).
----------------------------------------------------------------------------

--How each choice reads in a sentence. The choices themselves come from the
--Advanced editor's own list when it has loaded; this order is used until then.
local WHO_OPTIONS = {
    { id = "targets", text = "the targets" },
    { id = "caster", text = "you" },
    { id = "caster_and_targets", text = "you and the targets" },
    { id = "first_target", text = "the first target" },
    { id = "other_than_first_target", text = "the targets after the first" },
    { id = "target_proximity", text = "the targets and creatures near them" },
    { id = "proximity_only", text = "creatures near the targets" },
    { id = "caster_summoner", text = "your summoner" },
    { id = "caster_companion", text = "your companion" },
    { id = "caster_including_squad", text = "you and your squad" },
    { id = "caster_minions", text = "your minions" },
    { id = "caster_riders", text = "your riders" },
    { id = "caster_mount", text = "your mount" },
    { id = "original_targets", text = "the original targets" },
    { id = "subject", text = "the triggering creature" },
    { id = "winner_opposed", text = "the winner of the opposed roll" },
    { id = "none", text = "no one" },
}

--- Options for a choice slot, taken from a type's own option list and reworded
--- for a sentence. An option with no words shows its own text in lower case, so
--- a choice added to the type later reads as words and never as a bare id.
--- @param list {id: string, text: string}[]
--- @param words table<string, string> option id -> how it reads in the sentence
--- @return fun(): {id: string, text: string}[]
function Block.WordedOptions(list, words)
    return function()
        local result = {}
        for _, option in ipairs(list) do
            if type(option.id) == "string" then
                result[#result + 1] = { id = option.id, text = words[option.id] or string.lower(tostring(option.text or option.id)) }
            end
        end
        return result
    end
end

--- The "who" slot: the creatures a step applies to.
--- @return BlockSlot
function Block.WhoSlot()
    return {
        kind = "choice",
        default = "targets",
        options = function()
            local words = {}
            for _, option in ipairs(WHO_OPTIONS) do
                words[option.id] = option.text
            end
            --the Advanced editor's own list, so a choice added there shows here too.
            local list = nil
            pcall(function() list = rawget(_G, "ActivatedAbilityBehavior").ApplyToBaseOptions end)
            local result = Block.WordedOptions(list or WHO_OPTIONS, words)()
            --roll groups and other targets the rules add (hit targets, ...).
            for _, applyto in ipairs((GameSystem ~= nil and GameSystem.ApplyToTargetsList) or {}) do
                if type(applyto.id) == "string" and type(applyto.text) == "string" then
                    result[#result + 1] = { id = applyto.id, text = string.lower(applyto.text) }
                end
            end
            return result
        end,
    }
end

--- The codec for the "who" slot.
--- @return BlockFieldCodec
function Block.WhoField()
    return { field = "applyto", default = "targets" }
end

----------------------------------------------------------------------------
-- The old ability editor's names for the behaviours a block reads, so the
-- shelf search finds "Purge Ongoing Effects" as well as "End conditions".
----------------------------------------------------------------------------

--- @type table<string, string>|nil the old editor's name for each behaviour typeName
local g_oldEditorNames = nil

--- The old editor's names for the behaviours a block claims, in lower case.
--- Built once, from the behaviour types the old editor lists.
--- @param decl BlockDecl
--- @return string[]
function Block.OldEditorNames(decl)
    if g_oldEditorNames == nil then
        g_oldEditorNames = {}
        for _, entry in ipairs(ActivatedAbility.Types or {}) do
            if type(entry.createBehavior) == "function" and type(entry.text) == "string" then
                local ok, behavior = pcall(entry.createBehavior)
                local typeName = nil
                if ok and behavior ~= nil then
                    pcall(function() typeName = behavior.typeName end)
                end
                if type(typeName) == "string" and g_oldEditorNames[typeName] == nil then
                    g_oldEditorNames[typeName] = string.lower(entry.text)
                end
            end
        end
    end
    local result = {}
    for _, typeName in ipairs(decl.claims or {}) do
        local name = g_oldEditorNames[typeName]
        if name ~= nil then
            result[#result + 1] = name
        end
    end
    return result
end

----------------------------------------------------------------------------
-- Slot options read from data tables.
----------------------------------------------------------------------------

--how long a table's option list is reused: every sentence draw asks for it, and
--a big table (1000+ ongoing effects) is slow to walk, but new rows must show up soon.
local TABLE_OPTIONS_SECONDS = 5

--- Options listing a data table's rows by name. The list is rebuilt at most once
--- every few seconds, so new rows show up shortly after they are added.
--- @param tableName string
--- @param none? {id: string, text: string} an option for nothing, first
--- @param groups? {name: string, test?: fun(row: table): boolean}[] rows go in the first group whose test passes (a group with no test takes the rest), in this order; a searchable picker heads each group
--- @return fun(): {id: string, text: string, group?: string}[]
function Block.TableOptions(tableName, none, groups)
    --- @type {id: string, text: string, group?: string}[]|nil
    local cached = nil
    local cachedTime = -1
    return function()
        local now = dmhub.Time ~= nil and dmhub.Time() or nil
        if cached ~= nil and now ~= nil and now - cachedTime < TABLE_OPTIONS_SECONDS then
            return cached
        end
        local result = {}
        --- @type table<table, integer> each option's group, by its place in groups
        local rank = {}
        for id, row in unhidden_pairs(dmhub.GetTable(tableName) or {}) do
            local name = nil
            pcall(function() name = row.name end)
            if type(name) == "string" then
                local option = { id = id, text = name }
                for i, group in ipairs(groups or {}) do
                    local ok, inGroup = true, true
                    if group.test ~= nil then
                        ok, inGroup = pcall(group.test, row)
                    end
                    if ok and inGroup then
                        option.group = group.name
                        rank[option] = i
                        break
                    end
                end
                result[#result + 1] = option
            end
        end
        table.sort(result, function(first, second)
            local firstRank, secondRank = rank[first] or 0, rank[second] or 0
            if firstRank ~= secondRank then
                return firstRank < secondRank
            end
            return first.text < second.text
        end)
        if none ~= nil then
            table.insert(result, 1, none)
        end
        if now ~= nil then
            cached = result
            cachedTime = now
        end
        return result
    end
end
