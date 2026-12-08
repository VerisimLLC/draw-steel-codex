local mod = dmhub.GetModLoading()

--[[
    BERecordCache: opens a record into the editor's model (Open), and saves a
    model back into a copy of the record (Save).

    The rule that keeps saved abilities safe: a piece the author did not change
    is written back exactly as it was saved, and a changed step is written into
    a copy of its saved behaviour, so fields no block shows are kept. An
    untouched record therefore saves back identical; /blockroundtrip checks it.
]]

--- What this file adds to a placed block (the class is declared with the registries).
--- @class BlockInstance
--- @field srcList? string the id of the saved list it was read from; src is its position there

--- @class BERecordCache
BERecordCache = {}

--Given to a header writer as the "opened" value when it must write whatever
--it is given (the lock probe, a forced save): equal to no value.
local NOT_OPENED = {}

--The saved lists of steps opened so far, by id. A placed block remembers the id
--of the list it was read from beside its position there, so saving still finds
--its saved step after the author moves it to another list. Weak: a list goes
--when its record does.
--- @type table<string, table[]>
local g_openLists = setmetatable({}, { __mode = "v" })
local g_nextListId = 0

--Set while saving when a block the author added could not be written. Save
--reports it, so the record stays unsaved instead of quietly losing the block.
--- @type string|nil
local g_saveFailure = nil

--- A readable name for a step no block reads: the host's stepName, or the
--- step's typeName split into words.
--- @param behavior table
--- @param host BlockHost
--- @return string
function BERecordCache.BehaviorName(behavior, host)
    if host.stepName ~= nil then
        local ok, name = pcall(host.stepName, behavior)
        if ok and type(name) == "string" then
            return name
        end
    end
    local typeName = "Step"
    pcall(function() typeName = behavior.typeName end)
    return (string.gsub(tostring(typeName), "(%l)(%u)", "%1 %2"))
end

--- The registered wrappers, outer first.
--- @return BlockWrapper[]
local function Wrappers()
    return Block.All("wrapper") --[[@as BlockWrapper[] ]]
end

--- The split part of a placed block, when it is one (options holding steps).
--- @param blockId string
--- @return BlockSplit|nil
local function SplitFor(blockId)
    local decl = Block.GetBlock(blockId)
    return decl ~= nil and decl.split or nil
end

--- A split block's name for a "cannot save" reason: its label, or its id.
--- @param blockId string
--- @return string
local function SplitLabel(blockId)
    local decl = Block.GetBlock(blockId)
    return decl ~= nil and decl.label or blockId
end

--- The registered split blocks.
--- @return BlockDecl[]
local function SplitDecls()
    local result = {}
    for _, decl in ipairs(Block.All("block")) do
        --- @cast decl BlockDecl
        if decl.split ~= nil then
            result[#result + 1] = decl
        end
    end
    return result
end

--- Records what a freshly read block (and everything inside it) looks like,
--- so saving can tell whether the author changed it.
--- @param instance BlockInstance
local function Remember(instance)
    Block.EachInstance({ instance }, function(placed)
        placed.openSignature = Block.InstanceSignature(placed)
    end)
end

--- Reads one saved behaviour into a placed block.
--- @param behavior table
--- @param host BlockHost
--- @param ctx BlockContext
--- @return BlockInstance
local function OpenStep(behavior, host, ctx)
    local typeName = nil
    pcall(function() typeName = behavior.typeName end)
    if typeName ~= nil then
        for _, decl in ipairs(Block.All("block")) do
            --- @cast decl BlockDecl
            if decl.read ~= nil and table.contains(decl.claims or {}, typeName) then
                local ok, values, bodies = pcall(decl.read, behavior, ctx)
                if not ok then
                    dmhub.Error(string.format("BlockEditor: block '%s' failed to read a %s: %s", decl.id, typeName, tostring(values)))
                elseif values ~= nil then
                    return { block = decl.id, values = values, bodies = bodies }
                end
            end
        end
    end
    return {
        block = host.advancedBlock or "",
        values = { summary = BERecordCache.BehaviorName(behavior, host) },
    }
end

--- The context a block's read and write are given, for one list of steps.
--- @param host BlockHost
--- @param record table the record (or nested ability) the steps belong to
--- @param forced? boolean
--- @param result? table the copy being written, when saving
--- @return BlockContext
local function Context(host, record, forced, result)
    --- @type BlockContext
    local ctx
    ctx = {
        host = host,
        record = record,
        forced = forced,
        result = result,
        OpenSteps = function(behaviors, nested)
            return BERecordCache.OpenSteps(behaviors, host, Context(host, nested, forced))
        end,
        --a nested ability's writer passes its own copy, so record fields go into it.
        SaveSteps = function(instances, saved, nested)
            return BERecordCache.SaveSteps(instances, saved, host, Context(host, nested, forced, nested))
        end,
    }
    return ctx
end

--- Reads a list of saved behaviours into placed blocks, grouping neighbours
--- that share a wrapper key into one wrapper block.
--- @param behaviors table[]|nil
--- @param host BlockHost
--- @param ctx BlockContext
--- @return BlockInstance[]
function BERecordCache.OpenSteps(behaviors, host, ctx)
    local top = {}
    --the wrapper blocks the last step went into, outer first: {wrapper, key, list}.
    local chain = {}
    local listId = nil
    if behaviors ~= nil and #behaviors > 0 then
        g_nextListId = g_nextListId + 1
        listId = "list" .. g_nextListId
        g_openLists[listId] = behaviors
    end
    for index, behavior in ipairs(behaviors or {}) do
        local instance = OpenStep(behavior, host, ctx)
        instance.src = index
        instance.srcList = listId
        local keys = {}
        local context = {}
        if instance.block ~= host.advancedBlock then
            for _, wrapper in ipairs(Wrappers()) do
                local ok, key = pcall(wrapper.key, behavior, ctx)
                if ok and key ~= nil then
                    keys[#keys + 1] = { wrapper = wrapper, key = key }
                    context[wrapper.id] = key
                end
            end
        end
        instance.openContext = context
        Remember(instance)

        --keep the wrappers this step shares with the one before it; open the rest.
        local depth = 0
        while depth < #chain and depth < #keys and chain[depth + 1].wrapper == keys[depth + 1].wrapper and chain[depth + 1].key == keys[depth + 1].key do
            depth = depth + 1
        end
        for i = #chain, depth + 1, -1 do
            chain[i] = nil
        end
        for i = depth + 1, #keys do
            local wrapper, key = keys[i].wrapper, keys[i].key
            local bodyId = wrapper.body or "steps"
            local list = {}
            local holder = { block = wrapper.block, values = wrapper.values(key, ctx), bodies = { [bodyId] = list } }
            local parent = #chain > 0 and chain[#chain].list or top
            parent[#parent + 1] = holder
            chain[#chain + 1] = { wrapper = wrapper, key = key, list = list }
        end
        local target = #chain > 0 and chain[#chain].list or top
        target[#target + 1] = instance
    end
    --- @type table<string, boolean> split blocks that failed to open here
    local failed = {}
    for _, decl in ipairs(SplitDecls()) do
        local ok, gathered = pcall(decl.split.gather, top, behaviors, ctx)
        if not ok then
            failed[decl.id] = true
            dmhub.Error(string.format("BlockEditor: block '%s' failed to gather its steps: %s", decl.id, tostring(gathered)))
        elseif type(gathered) == "table" then
            top = gathered
        end
    end
    --the list remembers a block that failed to open, so saving does not take its
    --absence for the author removing it (that would clear the record's fields).
    --Kept on the list itself, so it follows the list through undo's copies.
    if next(failed) ~= nil then
        rawset(top, "splitFailed", failed)
    end
    for _, instance in ipairs(top) do
        if instance.openSignature == nil and SplitFor(instance.block) ~= nil then
            Remember(instance)
        end
    end
    return top
end

--- Writes placed blocks back to a list of behaviours.
--- @param instances BlockInstance[]
--- @param source table[]|nil the saved list they were opened from
--- @param host BlockHost
--- @param ctx BlockContext
--- @return table[] behaviors, boolean untouched (the saved list can be kept as it is)
function BERecordCache.SaveSteps(instances, source, host, ctx)
    source = source or {}
    local out = {}
    local untouched = true
    --- @type table<string, boolean> the split blocks this list holds, by block id
    local seen = {}
    local prepared = {}
    for _, instance in ipairs(instances or {}) do
        local split = SplitFor(instance.block)
        if split ~= nil and split.prepare ~= nil and not prepared[instance.block] then
            prepared[instance.block] = true
            local ok, err = pcall(split.prepare, instance, ctx)
            if not ok then
                dmhub.Error(string.format("BlockEditor: block '%s' failed to prepare: %s", instance.block, tostring(err)))
            end
        end
    end

    --- @type table<string, boolean> per opened list id, whether it is the list being written
    local isThisList = {}

    --- The saved step a placed block was read from, and whether it was read from
    --- the list being written. A block moved here from another list keeps the step
    --- it was saved as, not whatever sits at that position in this list.
    --- @param instance BlockInstance
    --- @return table|nil saved, boolean here
    local function SavedStep(instance)
        if instance.src == nil then
            return nil, false
        end
        local listId = instance.srcList
        local origin = nil
        if listId ~= nil then
            origin = g_openLists[listId]
        end
        if listId == nil or origin == nil then
            --no list to look in (a block placed by code, with only a position).
            return source[instance.src], true
        end
        local here = isThisList[listId]
        if here == nil then
            --a nested list is written from a copy of its record, so compare by content.
            here = origin == source or dmhub.DeepEqual(origin, source)
            isThisList[listId] = here
        end
        return origin[instance.src], here
    end

    --- Writes one placed step.
    --- @param instance BlockInstance
    --- @param context table<string, string>
    --- @return table|nil behavior
    --- @return boolean same it is the saved step as it was, still in this list
    --- @return integer|nil src its position in this saved list; nil when new or moved in
    local function WriteStep(instance, context)
        local decl = Block.GetBlock(instance.block)
        local saved, here = SavedStep(instance)
        local unchanged = saved ~= nil and not ctx.forced and Block.InstanceUnchanged(instance)
        local behavior = nil
        local same = false
        if saved ~= nil and (unchanged or decl == nil or decl.write == nil) then
            behavior = DeepCopy(saved)
            same = true
        elseif decl ~= nil and decl.write ~= nil then
            local ok, written = pcall(decl.write, instance.values, saved ~= nil and DeepCopy(saved) or nil, ctx, instance.bodies or {})
            if ok then
                behavior = written
            else
                --a writer that fails keeps the step as saved, and says why. If the author
                --added or edited this step, keeping the old one would lose their edit, so
                --the save is refused instead. An untouched step saves back as it was.
                dmhub.Error(string.format("BlockEditor: block '%s' failed to write: %s", decl.id, tostring(written)))
                behavior = saved ~= nil and DeepCopy(saved) or nil
                if (saved == nil or not Block.InstanceUnchanged(instance)) and g_saveFailure == nil then
                    g_saveFailure = UIText.T("blockeditor.save.block_failed", { block = decl.label or decl.id })
                end
            end
        end
        if behavior ~= nil then
            --only a wrapper the step was moved into or out of sets its field.
            local opened = instance.openContext or {}
            for _, candidate in ipairs(Wrappers()) do
                if context[candidate.id] ~= opened[candidate.id] then
                    candidate.apply(behavior, context[candidate.id], ctx)
                    same = false
                elseif context[candidate.id] == nil and candidate.rekey ~= nil and ctx.remap ~= nil then
                    --a step outside the wrapper (an Advanced one is never wrapped) can still need renumbering.
                    local ok, changed = pcall(candidate.rekey, behavior, ctx)
                    if ok and changed then
                        same = false
                    end
                end
            end
        end
        if not here then
            return behavior, false, nil
        end
        return behavior, same, instance.src
    end

    --- Collects {behavior, src, same} for a list, flattening wrappers and split blocks.
    --- @param list BlockInstance[]|nil
    --- @param context table<string, string>
    --- @param into table[]
    --- @param inSplit boolean
    local function Walk(list, context, into, inSplit)
        for _, instance in ipairs(list or {}) do
            local wrapper = Block.WrapperFor(instance.block)
            local split = SplitFor(instance.block)
            if wrapper ~= nil then
                local inner = table.shallow_copy(context)
                inner[wrapper.id] = wrapper.keyOf(instance.values or {}, ctx)
                Walk((instance.bodies or {})[wrapper.body or "steps"], inner, into, inSplit)
            elseif split ~= nil then
                if inSplit or seen[instance.block] then
                    --one per list, never inside its own options (the side panel warns).
                    dmhub.Error(string.format("BlockEditor: a second '%s' block in one list was not saved", instance.block))
                else
                    seen[instance.block] = true
                    local parts = {}
                    local ordered = true
                    for index, option in ipairs((instance.bodies or {})[split.body] or {}) do
                        local first = #parts + 1
                        local ok, key = pcall(split.key, option, index, ctx)
                        local optionSteps = (option.bodies or {})[split.steps] or {}
                        if not ok then
                            dmhub.Error(string.format("BlockEditor: block '%s' failed to key an option: %s", instance.block, tostring(key)))
                            --the option's steps cannot be placed without a key, so saving would drop them.
                            if #optionSteps > 0 and g_saveFailure == nil then
                                g_saveFailure = UIText.T("blockeditor.save.option_failed", { block = SplitLabel(instance.block) })
                            end
                        elseif key ~= false then
                            local inner = table.shallow_copy(context)
                            inner[split.wrapper] = key
                            Walk(optionSteps, inner, parts, true)
                        end
                        for i = first, #parts do
                            local before = i > first and parts[i - 1].src or nil
                            if parts[i].src == nil or (before ~= nil and before > parts[i].src) then
                                ordered = false
                            end
                        end
                    end
                    --only one option runs, so steps saved before, still in their saved
                    --order within each option, go back in the saved order overall.
                    if ordered then
                        table.sort(parts, function(first, second) return first.src < second.src end)
                    end
                    for _, part in ipairs(parts) do
                        into[#into + 1] = part
                    end
                    local ok, err = pcall(split.saveRecord, instance, ctx)
                    if not ok then
                        dmhub.Error(string.format("BlockEditor: block '%s' failed to save its options: %s", instance.block, tostring(err)))
                        --the record keeps its saved options; refuse only when the author changed them.
                        if not Block.InstanceUnchanged(instance) and g_saveFailure == nil then
                            g_saveFailure = UIText.T("blockeditor.save.options_failed", { block = SplitLabel(instance.block) })
                        end
                    end
                end
            else
                local behavior, same, src = WriteStep(instance, context)
                if behavior ~= nil then
                    into[#into + 1] = { behavior = behavior, src = src, same = same }
                end
            end
        end
    end
    local parts = {}
    Walk(instances, {}, parts, false)
    for _, part in ipairs(parts) do
        out[#out + 1] = part.behavior
        if not part.same or part.src ~= #out then
            untouched = false
        end
    end
    if #out ~= #source then
        untouched = false
    end
    --a list whose split block was taken out: the record loses those fields.
    local splitFailed = instances ~= nil and rawget(instances, "splitFailed") or nil
    for _, decl in ipairs(SplitDecls()) do
        if not seen[decl.id] and not (type(splitFailed) == "table" and splitFailed[decl.id]) then
            local ok, err = pcall(decl.split.saveRecord, nil, ctx)
            if not ok then
                dmhub.Error(string.format("BlockEditor: block '%s' failed to clear its options: %s", decl.id, tostring(err)))
            end
        end
    end
    return out, untouched
end

--- Counts the blocks in a list that Save would drop. Each level keeps its own
--- context: whether it is inside a split's options, and the splits it already holds.
--- @param list BlockInstance[]|nil
--- @param inSplit boolean inside a split block's options
--- @return integer
local function CountUnsaveable(list, inSplit)
    local count = 0
    local splits = {}
    for _, instance in ipairs(list or {}) do
        local decl = Block.GetBlock(instance.block)
        local split = SplitFor(instance.block)
        if split ~= nil then
            --a second one in a list, or one inside another's options, is not saved.
            if inSplit or splits[instance.block] then
                count = count + 1
            end
            splits[instance.block] = true
            --an option's other bodies (its targets) are saved by the split block itself.
            for _, option in ipairs((instance.bodies or {})[split.body] or {}) do
                count = count + CountUnsaveable((option.bodies or {})[split.steps], true)
            end
        else
            local writable = decl ~= nil and (decl.write ~= nil or decl.tier ~= nil or Block.WrapperFor(instance.block) ~= nil)
            if not writable and instance.src == nil and instance.saved == nil then
                count = count + 1
            end
            for _, body in pairs(instance.bodies or {}) do
                count = count + CountUnsaveable(body, inSplit)
            end
        end
    end
    return count
end

--- How many placed blocks would be lost on save: blocks the author added that
--- have no way to be written (no write, not a wrapper, not part of a tier).
--- The side panel warns about them, so nothing vanishes silently.
--- @param list BlockInstance[]|nil
--- @return integer
function BERecordCache.CountUnsaveable(list)
    return CountUnsaveable(list, false)
end

--- CountUnsaveable over every list of steps a model saves through block writers:
--- its main steps and each of the host's stepLists (extra lists of steps kept in
--- other inner abilities). host.lists are not counted: their rows are written whole.
--- @param model BERecordModel
--- @param host BlockHost
--- @return integer
function BERecordCache.CountUnsaveableInModel(model, host)
    local count = CountUnsaveable(model.blocks, false)
    for _, stepList in ipairs(host.stepLists or {}) do
        count = count + CountUnsaveable(model[stepList.field], false)
    end
    return count
end

--- The table holding a record's steps: the record itself, or the ability
--- inside it when the host says so (a trigger modifier's inner ability).
--- @param record table
--- @param host BlockHost
--- @return table|nil
function BERecordCache.StepsOwner(record, host)
    if host.stepsOwner == nil then
        return record
    end
    local ok, owner = pcall(host.stepsOwner, record)
    if ok and type(owner) == "table" then
        return owner
    end
    return nil
end

--- The partner record beside a live record, when the host has one (its card).
--- @param record table the live record, not a copy: the partner is found beside it
--- @param host BlockHost
--- @return table|nil
function BERecordCache.FindPartner(record, host)
    if host.partner == nil or record == nil then
        return nil
    end
    local ok, partner = pcall(host.partner.find, record)
    if ok and type(partner) == "table" then
        return partner
    end
    return nil
end

--- Reads the partner's slots into a model (and the toggle: whether there is one).
--- @param model BERecordModel
--- @param host BlockHost
--- @param partner table|nil a copy of the partner record
local function OpenPartner(model, host, partner)
    local spec = host.partner
    if spec == nil then
        return
    end
    model.partnerSource = partner
    if spec.toggle ~= nil then
        model.values[spec.toggle] = partner ~= nil and "on" or "off"
    end
    for slotId, field in pairs(spec.fields) do
        if (host.fields or {})[slotId] == nil then
            local value = nil
            if partner ~= nil then
                local ok, read = pcall(field.read, partner)
                if ok then
                    value = read
                else
                    model.locked[slotId] = true
                end
            end
            model.values[slotId] = value
        end
    end
    model.openValues = DeepCopy(model.values)
end

--- Saves a model's partner slots into a copy of the partner it was opened with
--- (or a new partner, for one the toggle just added).
--- @param model BERecordModel
--- @param host BlockHost
--- @param partner table the partner to write into (not changed)
--- @param forced? boolean write every slot, as for a partner just added
--- @return table saved
function BERecordCache.SavePartner(model, partner, host, forced)
    local result = DeepCopy(partner)
    local openValues = model.openValues or {}
    local slotIds = table.keys((host.partner or {}).fields or {})
    table.sort(slotIds)
    for _, slotId in ipairs(slotIds) do
        local field = host.partner.fields[slotId]
        local value = model.values[slotId]
        if not (model.locked or {})[slotId] and value ~= nil then
            local ok, current = pcall(field.read, result)
            local readsSame = ok and current ~= nil and Block.SameValue(current, value)
            if not readsSame and (forced or not Block.SameValue(value, openValues[slotId])) then
                field.write(result, value, openValues[slotId])
            end
        end
    end
    return result
end

--- Whether saving wants the record to have a partner (the toggle is not "off").
--- @param model BERecordModel
--- @param host BlockHost
--- @return boolean
function BERecordCache.WantsPartner(model, host)
    local toggle = host.partner ~= nil and host.partner.toggle or nil
    if toggle == nil then
        return model.partnerSource ~= nil
    end
    return model.values[toggle] ~= "off"
end

--- Opens a record into a model for the editor.
--- @param record table the engine record the host edits
--- @param host BlockHost
--- @param partner? table its partner (BERecordCache.FindPartner on the live record); copied
--- @return BERecordModel
function BERecordCache.Open(record, host, partner)
    local values, locked = {}, {}
    for slotId, field in pairs(host.fields or {}) do
        local ok, value = pcall(field.read, record)
        if not ok then
            locked[slotId] = true
            dmhub.Error(string.format("BlockEditor: reading '%s' failed: %s", slotId, tostring(value)))
        else
            values[slotId] = value
            --a slot is locked when its writer cannot write this value so that it
            --reads back the same (a distance the editor has no word for): it is
            --shown, but never written. The writer is given an opened value that
            --matches nothing, so it cannot skip the write by comparing.
            local probe = DeepCopy(record)
            local wrote = pcall(field.write, probe, value, NOT_OPENED)
            local readOk, readBack = false, nil
            if wrote then
                readOk, readBack = pcall(field.read, probe)
            end
            if not readOk or not Block.SameValue(readBack, value) then
                locked[slotId] = true
            end
        end
    end

    local owner = BERecordCache.StepsOwner(record, host)
    local source = host.stepsField ~= nil and owner ~= nil and rawget(owner, host.stepsField) or nil
    local steps = BERecordCache.OpenSteps(source, host, Context(host, owner or record))

    local id, name = nil, nil
    pcall(function() id = record.guid end)
    pcall(function() name = record.name end)
    --- @type BERecordModel
    local model = {
        id = type(id) == "string" and id or "record",
        name = type(name) == "string" and name or "",
        values = values,
        openValues = DeepCopy(values),
        locked = locked,
        blocks = steps,
    }
    OpenPartner(model, host, partner ~= nil and DeepCopy(partner) or nil)
    --more lists of blocks in other inner abilities (BlockStepList), read like the main steps.
    for _, stepList in ipairs(host.stepLists or {}) do
        local ok, listOwner = pcall(stepList.owner, record)
        if not ok or type(listOwner) ~= "table" then
            listOwner = nil
        end
        local listSource = host.stepsField ~= nil and listOwner ~= nil and rawget(listOwner, host.stepsField) or nil
        model[stepList.field] = BERecordCache.OpenSteps(listSource, host, Context(host, listOwner or record))
        model.lists = model.lists or {}
        model.lists[#model.lists + 1] = stepList.field
    end
    for field, list in pairs(host.lists or {}) do
        local ok, instances = pcall(list.read, record)
        if not ok or type(instances) ~= "table" then
            dmhub.Error(string.format("BlockEditor: reading the list '%s' failed: %s", field, tostring(instances)))
            instances = {}
        end
        for index, instance in ipairs(instances) do
            instance.src = index
            Remember(instance)
        end
        model[field] = instances
        model.lists = model.lists or {}
        model.lists[#model.lists + 1] = field
        model.listCounts = model.listCounts or {}
        model.listCounts[field] = #instances
    end
    return model
end

--- Whether the author changed a list since it was opened: a block added,
--- taken out, moved or edited.
--- @param instances BlockInstance[]|nil
--- @return boolean
local function ListChanged(instances)
    for index, instance in ipairs(instances or {}) do
        if instance.src ~= index or not Block.InstanceUnchanged(instance) then
            return true
        end
    end
    return false
end

--- Saves a model back into a copy of the record it was opened from.
--- @param model BERecordModel
--- @param record table the record it was opened from (not changed)
--- @param host BlockHost
--- @param forced? boolean treat every piece as changed (the round-trip test of the writers)
--- @return table saved the new record
--- @return string|nil failure why a block the author added is missing from it; the caller should not keep this save
function BERecordCache.Save(model, record, host, forced)
    g_saveFailure = nil
    local result = DeepCopy(record)
    local locked = model.locked or {}
    local openValues = model.openValues or {}
    --a fixed order, so two slots that touch one field always save the same way.
    local slotIds = table.keys(host.fields or {})
    table.sort(slotIds, function(first, second)
        --a field that rebuilds the record as another kind goes first, so the rest land in the new shape.
        local reshapesFirst, reshapesSecond = host.fields[first].reshapes == true, host.fields[second].reshapes == true
        if reshapesFirst ~= reshapesSecond then
            return reshapesFirst
        end
        return first < second
    end)
    --once the record is rebuilt, every value is written into it afresh: the opened values
    --describe the old shape, so comparing against them would skip what the new one needs.
    local reshaped = false
    for _, slotId in ipairs(slotIds) do
        local field = host.fields[slotId]
        if not locked[slotId] then
            local value, original = model.values[slotId], openValues[slotId]
            --a record that already reads as the value keeps its own form
            --("anyspace" stays, though the space writer would pick "emptyspace").
            local readsSame = false
            if field.read ~= nil then
                local ok, current = pcall(field.read, result)
                readsSame = ok and current ~= nil and Block.SameValue(current, value)
            end
            if readsSame then
                --nothing to write
            elseif forced or (reshaped and value ~= nil) then
                field.write(result, value, NOT_OPENED)
            elseif not Block.SameValue(value, original) then
                field.write(result, value, original)
                reshaped = reshaped or field.reshapes == true
            end
        end
    end

    if host.stepsField ~= nil then
        local owner = BERecordCache.StepsOwner(record, host)
        local ownerResult = BERecordCache.StepsOwner(result, host)
        --the first block added to a record with nowhere to keep steps makes that place.
        if ownerResult == nil and #(model.blocks or {}) > 0 and host.stepsCreate ~= nil then
            local made, created = pcall(host.stepsCreate, result)
            if made and type(created) == "table" then
                ownerResult = created
                owner = owner or created
            end
        end
        if ownerResult ~= nil then
            --a record rebuilt as another kind may have its steps' place only in the copy.
            local source = owner ~= nil and rawget(owner, host.stepsField) or {}
            local out, untouched = BERecordCache.SaveSteps(model.blocks, source, host, Context(host, owner or ownerResult, forced, ownerResult))
            --only a list that changed is replaced, so an untouched one keeps its own form.
            if not untouched then
                ownerResult[host.stepsField] = out
            end
        elseif #(model.blocks or {}) > 0 and g_saveFailure == nil then
            --the record has nowhere to keep steps and the host could not make one:
            --refuse the save, so no block is lost.
            g_saveFailure = UIText.T("blockeditor.save.no_steps_place")
        end
    end

    for _, stepList in ipairs(host.stepLists or {}) do
        local instances = model[stepList.field] or {}
        local okOwner, listOwner = pcall(stepList.owner, record)
        local okResult, listResult = pcall(stepList.owner, result)
        listOwner = okOwner and type(listOwner) == "table" and listOwner or nil
        listResult = okResult and type(listResult) == "table" and listResult or nil
        if listResult == nil and #instances > 0 and stepList.create ~= nil then
            local made, created = pcall(stepList.create, result)
            if made and type(created) == "table" then
                listResult = created
            end
        end
        if listResult ~= nil and host.stepsField ~= nil then
            local source = listOwner ~= nil and rawget(listOwner, host.stepsField) or {}
            local out, untouched = BERecordCache.SaveSteps(instances, source, host, Context(host, listOwner or listResult, forced, listResult))
            if not untouched then
                listResult[host.stepsField] = out
            end
        elseif #instances > 0 and stepList.create == nil and g_saveFailure == nil then
            --No create hook: the record has no place for this list, so the save is refused
            --rather than drop its blocks. (A create hook that returns nil drops them on
            --purpose: the host warns about that first, e.g. when the record changes kind.)
            g_saveFailure = UIText.T("blockeditor.save.no_steps_place")
        end
    end

    for field, list in pairs(host.lists or {}) do
        local instances = model[field] or {}
        --the last block taken out shifts nothing, so the count tells.
        local resized = #instances ~= ((model.listCounts or {})[field] or 0)
        if forced or resized or ListChanged(instances) then
            local ok, err = pcall(list.write, result, instances, record)
            if not ok then
                dmhub.Error(string.format("BlockEditor: writing the list '%s' failed: %s", field, tostring(err)))
            end
        end
    end
    local failure = g_saveFailure
    g_saveFailure = nil
    return result, failure
end

--- Whether a model saves back to exactly the record it was opened from.
--- @param model BERecordModel
--- @param record table
--- @param host BlockHost
--- @param forced? boolean
--- @return boolean same, table|nil diff
function BERecordCache.SavesUnchanged(model, record, host, forced)
    local saved = BERecordCache.Save(model, record, host, forced)
    if not dmhub.DeepEqual(saved, record) then
        return false, dmhub.GetDiff(record, saved)
    end
    --the partner too: kept, and saved back as it was.
    local partner = model.partnerSource
    if host.partner ~= nil and BERecordCache.WantsPartner(model, host) ~= (partner ~= nil) then
        return false, { partner = "added or removed" }
    end
    if partner ~= nil then
        local savedPartner = BERecordCache.SavePartner(model, partner, host, forced)
        if not dmhub.DeepEqual(savedPartner, partner) then
            return false, { partner = dmhub.GetDiff(partner, savedPartner) }
        end
    end
    return true, nil
end
