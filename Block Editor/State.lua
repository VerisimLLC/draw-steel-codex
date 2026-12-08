local mod = dmhub.GetModLoading()

--[[
 BEState: what one open editor is editing, its undo and redo, and which
 records still have unsaved changes.

 Every author action goes through state:Change, which makes one undo step.
 Nothing is written as the author goes: a changed record stays unsaved until
 state:Save (the Save button, Ctrl+S) or a close that cannot ask first.
]]

--- The editor's model of one record: plain tables only, never panels or
--- engine objects, so it is cheap to copy for undo.
--- @class BERecordModel
--- @field id string the record's id
--- @field name string
--- @field blocks BlockInstance[] the record's steps, in order; a block may hold more lists in its bodies
--- @field values? table<string, any> the record's own fields that header rows show, by slot id
--- @field nextUid? integer the next number BEState.NewUid hands out
--- @field openValues? table<string, any> the header values as opened (BERecordCache writes only slots that differ)
--- @field savedValues? table<string, any> the header values at the last Save (the checks tell what is still unsaved, like a trigger's timing)
--- @field savesUnchanged? boolean whether an untouched save matched the record when it opened (shown in the checks)
--- @field locked? table<string, boolean> header slots shown but never written: their writer could not reproduce the record
--- @field hidden? boolean soft-deleted; undo clears it
--- @field lists? string[] the model fields holding the host's other lists of blocks (BlockHost.lists)
--- @field listCounts? table<string, integer> how many blocks each of those lists held when opened
--- @field partnerSource? table a copy of the partner record as opened (BlockHost.partner: a second record kept beside it)

--- Where a list of blocks lives in a model: the record's own list (owner nil),
--- or one body of a placed block.
--- @class BEListRef
--- @field field string the model field of the top list ("blocks")
--- @field owner? string the uid of the block whose body this is
--- @field body? string the BlockBody id

--- One undo (or redo) step.
--- @class BEUndoEntry
--- @field description string what the action was, for the button's tooltip
--- @field before table<string, BERecordModel|false> each touched record's model before the step; false if it did not exist

--- @class BEState
--- @field host BlockEditorHost
--- @field models table<string, BERecordModel> by record id
--- @field sources table<string, table> the engine records the models were opened from, by record id
--- @field current string|nil the record the editor is showing
--- @field undoStack BEUndoEntry[]
--- @field redoStack BEUndoEntry[]
--- @field dirty table<string, number> record id -> dmhub.Time() of its last change
--- @field held table<string, boolean> records whose uploads wait for the author to choose (BEState:Hold)
--- @field uploads number how many uploads this editor has sent, for the debug readout
--- @field saves? number how many times the author has saved
--- @field discarded? boolean the author chose Discard: closing writes nothing, until the next edit
--- @field failedUploads? integer how many uploads failed (the record stays unsaved)
--- @field lastUploadError table<string, string> record id -> why its last upload failed
--- @field cannotSave table<string, string> record id -> why it cannot be saved: an upload that failed the same way twice. Shown as a check; the record stays unsaved
--- @field lastChangeFailed? boolean the last Change raised and was rolled back
--- @field clean table<string, BERecordModel|false> record id -> the model as it was when it last had nothing unsaved (false: it did not exist), which Discard puts back
--- @field uploading? boolean UploadDirty is running: a Save fired from inside an upload does not start another
BEState = {}
BEState.__index = BEState

--- The kind of list a section's stack is when the host names none
--- (BlockHostSection.fits), and the kind the shelf assumes with no insertion cursor.
BEState.DEFAULT_KIND = "step"

--- A new, empty state for one editor.
--- @param host BlockEditorHost
--- @return BEState
function BEState.CreateNew(host)
    local state = {
        host = host,
        models = {},
        sources = {},
        current = nil,
        undoStack = {},
        redoStack = {},
        dirty = {},
        clean = {},
        held = {},
        lastUploadError = {},
        cannotSave = {},
        uploads = 0,
    }
    return setmetatable(state, BEState)
end

--- Holds a record's uploads until Release: someone else changed it while this
--- editor had a change waiting, and the author has not chosen whose to keep.
--- Edits, undo and redo still mark it dirty; nothing uploads, even on close.
--- @param id string
function BEState:Hold(id)
    self.held[id] = true
end

--- Lets a held record upload again.
--- @param id string
function BEState:Release(id)
    self.held[id] = nil
end

--- Whether any record is held for the author's choice.
--- @return boolean
function BEState:AnyHeld()
    return next(self.held) ~= nil
end

--- Adds a record to the editor without an undo step (opening is not an edit).
--- @param model BERecordModel
--- @param source? table the engine record it was read from
function BEState:AddRecord(model, source)
    BEState.AssignUids(model)
    self.models[model.id] = model
    self.sources[model.id] = source
    if self.current == nil then
        self.current = model.id
    end
end

--- Swaps a record's model for one read from a newer version of the record
--- (someone else changed it). Its pending change and its undo and redo steps
--- go: they describe the old version. Steps that also touched other records
--- keep those records' parts.
--- @param model BERecordModel
--- @param source table the newer record it was read from
function BEState:ReplaceRecord(model, source)
    BEState.AssignUids(model)
    local id = model.id
    self.models[id] = model
    self.sources[id] = source
    self.dirty[id] = nil
    self.cannotSave[id] = nil
    self.lastUploadError[id] = nil
    for _, stack in ipairs({ self.undoStack, self.redoStack }) do
        for i = #stack, 1, -1 do
            local entry = stack[i]
            entry.before[id] = nil
            if next(entry.before) == nil then
                table.remove(stack, i)
            end
        end
    end
end

--- The model of a record, or of the record being shown.
--- @param recordId? string
--- @return BERecordModel|nil
function BEState:Model(recordId)
    recordId = recordId or self.current
    if recordId == nil then
        return nil
    end
    return self.models[recordId]
end

--- Copies the models of some records, for an undo entry.
--- @param recordIds string[]
--- @return table<string, BERecordModel|false>
function BEState:TakeSnapshot(recordIds)
    local result = {}
    for _, id in ipairs(recordIds) do
        local model = self.models[id]
        result[id] = model ~= nil and DeepCopy(model) or false
    end
    return result
end

--- Remembers a record's model as it is now, if it has nothing unsaved: the
--- state Discard goes back to. Call it just before the record is marked dirty.
--- @param id string
--- @param model BERecordModel|false|nil the model before the change; false or nil when it did not exist
function BEState:KeepClean(id, model)
    if self.dirty[id] == nil then
        self.clean[id] = model ~= nil and model ~= false and DeepCopy(model) or false
    end
end

--- Puts a snapshot back, and marks its records dirty.
--- @param snapshot table<string, BERecordModel|false>
function BEState:RestoreSnapshot(snapshot)
    local now = dmhub.Time()
    --an undo or redo after Discard is a new edit: it counts as unsaved again.
    self.discarded = nil
    for id, model in pairs(snapshot) do
        self:KeepClean(id, self.models[id])
        if model == false then
            --the step created this record: undoing it is a soft delete, so the
            --same upload path removes it and redo can bring it back.
            local created = self.models[id]
            if created ~= nil then
                created.hidden = true
            end
        else
            self.models[id] = DeepCopy(model)
        end
        self.dirty[id] = now
    end
end

--- The ids a snapshot holds, sorted so callers get a stable order.
--- @param snapshot table<string, BERecordModel|false>
--- @return string[]
local function SnapshotIds(snapshot)
    local ids = table.keys(snapshot)
    table.sort(ids)
    return ids
end

--- Makes one author action: runs fn, which changes the models, as one undo
--- step. If fn fails nothing is changed and no step is added.
--- @param description string what the action is ("Add Deal damage"), shown on the Undo button
--- @param fn fun(state: BEState) changes self.models
--- @param recordIds? string[] the records fn touches; the record being shown when absent. List a record fn creates too.
--- @return string[]|nil changedIds the records touched, or nil when nothing was changed
function BEState:Change(description, fn, recordIds)
    --set when fn raised, so the editor can say the change was not made.
    self.lastChangeFailed = false
    if recordIds == nil then
        if self.current == nil then
            return nil
        end
        recordIds = { self.current }
    end

    local before = self:TakeSnapshot(recordIds)
    local ok, err = pcall(fn, self)
    if not ok then
        dmhub.Error(string.format("BlockEditor: '%s' failed and was undone: %s", description, tostring(err)))
        for id, model in pairs(before) do
            self.models[id] = model or nil
        end
        self.lastChangeFailed = true
        return nil
    end

    self.undoStack[#self.undoStack + 1] = { description = description, before = before }
    while #self.undoStack > BlockEditor.UNDO_LIMIT do
        table.remove(self.undoStack, 1)
    end
    self.redoStack = {}
    --an edit after Discard counts as unsaved again.
    self.discarded = nil

    local now = dmhub.Time()
    for _, id in ipairs(recordIds) do
        self:KeepClean(id, before[id])
        self.dirty[id] = now
    end
    return recordIds
end

--- Moves one step between the two stacks, restoring the models it holds.
--- @param from BEUndoEntry[]
--- @param to BEUndoEntry[]
--- @return string[]|nil changedIds
--- @return string|nil description
function BEState:StepHistory(from, to)
    local entry = table.remove(from)
    if entry == nil then
        return nil, nil
    end
    local ids = SnapshotIds(entry.before)
    --what the models are now is what the opposite step puts back.
    to[#to + 1] = { description = entry.description, before = self:TakeSnapshot(ids) }
    self:RestoreSnapshot(entry.before)
    return ids, entry.description
end

--- Undoes the last step. The caller shows the record it touched (so nothing
--- changes out of sight) and refreshes.
--- @return string[]|nil changedIds nil when there was nothing to undo
--- @return string|nil description
function BEState:Undo()
    return self:StepHistory(self.undoStack, self.redoStack)
end

--- Redoes the last undone step.
--- @return string[]|nil changedIds nil when there was nothing to redo
--- @return string|nil description
function BEState:Redo()
    return self:StepHistory(self.redoStack, self.undoStack)
end

--- @return boolean
function BEState:CanUndo()
    return #self.undoStack > 0
end

--- @return boolean
function BEState:CanRedo()
    return #self.redoStack > 0
end

--- What the next Undo would undo, for the button's tooltip.
--- @return string|nil
function BEState:UndoDescription()
    local entry = self.undoStack[#self.undoStack]
    return entry ~= nil and entry.description or nil
end

--- What the next Redo would redo.
--- @return string|nil
function BEState:RedoDescription()
    local entry = self.redoStack[#self.redoStack]
    return entry ~= nil and entry.description or nil
end

--- Whether any record has changes that have not uploaded.
--- @return boolean
function BEState:IsDirty()
    return next(self.dirty) ~= nil
end

--- Uploads every unsaved record through the host, except those held for the
--- author's choice. A record whose upload fails stays unsaved.
--- @return number count how many records were uploaded
function BEState:UploadDirty()
    --an upload can call back into the editor (the opener's "saved" handlers): a Save
    --fired from there must not upload the same records a second time.
    if self.uploading then
        return 0
    end
    local due = {}
    for id, _ in pairs(self.dirty) do
        if not self.held[id] then
            due[#due + 1] = id
        end
    end
    table.sort(due)

    local canWrite = self.host.canWrite()
    local uploaded = 0
    self.uploading = true
    for _, id in ipairs(due) do
        local model = self.models[id]
        if model == nil then
            --nothing left to write for this record.
            self.dirty[id] = nil
        elseif canWrite then
            local ok, result = pcall(self.host.upload, self.sources[id], model)
            if ok and result ~= false then
                self.dirty[id] = nil
                self.uploads = self.uploads + 1
                uploaded = uploaded + 1
                self.lastUploadError[id] = nil
                self.cannotSave[id] = nil
            else
                --without the "[string ...]:12: " an error carries, so it reads as a sentence.
                local reason = string.gsub(tostring(result), "^%[string [^%]]*%]:%d+: ", "")
                self.failedUploads = (self.failedUploads or 0) + 1
                if self.lastUploadError[id] == reason then
                    --the same failure twice will not fix itself (a record with no
                    --row to save into): show it as a check until a save works.
                    self.cannotSave[id] = reason
                end
                self.lastUploadError[id] = reason
                dmhub.Log(string.format("BlockEditor: saving '%s' failed: %s", id, reason))
            end
        end
    end
    self.uploading = nil
    return uploaded
end

--- Writes every unsaved record now (the Save button, Ctrl+S).
--- @return number count how many records were written
function BEState:Save()
    self.discarded = nil
    self.saves = (self.saves or 0) + 1
    return self:UploadDirty()
end

--- Why the last Save could not write a record, or nil when nothing failed.
--- @return string|nil
function BEState:SaveError()
    for id, _ in pairs(self.dirty) do
        if self.lastUploadError[id] ~= nil then
            return self.lastUploadError[id]
        end
    end
    return nil
end

--- Drops what is unsaved: every unsaved record goes back to how it was when it
--- last had nothing to save, so an editor that stays open shows what is kept.
--- Undo and Redo are emptied, since their steps were the discarded edits.
--- @return string[] changedIds the records put back, for the refresh
function BEState:Discard()
    local changed = {}
    for id, _ in pairs(self.dirty) do
        local clean = self.clean[id]
        if clean == false then
            --made by an unsaved step: it goes away with it.
            self.models[id] = nil
        elseif clean ~= nil then
            self.models[id] = DeepCopy(clean)
        end
        changed[#changed + 1] = id
    end
    table.sort(changed)
    self.dirty = {}
    self.clean = {}
    self.undoStack = {}
    self.redoStack = {}
    self.discarded = true
    return changed
end

--- Whether the author has changes not yet saved.
--- @return boolean
function BEState:HasUnsaved()
    return self:IsDirty() and not self.discarded
end

----------------------------------------------------------------------------
-- Lists of blocks inside a model. Every placed block has a uid, so a panel
-- can find its block again after undo replaces the model with a copy.
----------------------------------------------------------------------------

--- A uid not yet used in the model.
--- @param model BERecordModel
--- @return string
function BEState.NewUid(model)
    local number = model.nextUid or 1
    model.nextUid = number + 1
    return "b" .. number
end

--- Gives a uid to every placed block that has none, down through bodies.
--- @param model BERecordModel
function BEState.AssignUids(model)
    local function Assign(instance)
        if instance.uid == nil then
            instance.uid = BEState.NewUid(model)
        end
    end
    Block.EachInstance(model.blocks, Assign)
    for _, field in ipairs(model.lists or {}) do
        Block.EachInstance(model[field], Assign)
    end
end

--- A placed block by uid, with the list it is in and its position there.
--- @param model BERecordModel
--- @param uid string
--- @return BlockInstance|nil, BlockInstance[]|nil, integer|nil
function BEState.FindInstance(model, uid)
    local function Search(list)
        for index, instance in ipairs(list or {}) do
            if instance.uid == uid then
                return instance, list, index
            end
            for _, body in pairs(instance.bodies or {}) do
                local found, foundList, foundIndex = Search(body)
                if found ~= nil then
                    return found, foundList, foundIndex
                end
            end
        end
        return nil, nil, nil
    end
    local found, foundList, foundIndex = Search(model.blocks)
    for _, field in ipairs(model.lists or {}) do
        if found ~= nil then
            break
        end
        found, foundList, foundIndex = Search(model[field])
    end
    return found, foundList, foundIndex
end

--- The list a ref names, created empty if the block has no such body yet.
--- @param model BERecordModel
--- @param ref BEListRef
--- @return BlockInstance[]|nil
function BEState.GetList(model, ref)
    if ref.owner == nil then
        local list = model[ref.field]
        if list == nil then
            list = {}
            model[ref.field] = list
        end
        return list
    end
    local owner = BEState.FindInstance(model, ref.owner)
    if owner == nil or ref.body == nil then
        return nil
    end
    owner.bodies = owner.bodies or {}
    owner.bodies[ref.body] = owner.bodies[ref.body] or {}
    return owner.bodies[ref.body]
end

--- Puts a new block into a list, giving it (and anything inside it) uids.
--- @param model BERecordModel
--- @param ref BEListRef
--- @param index integer its position in the list (1 = first); past the end appends
--- @param instance BlockInstance
--- @return boolean placed
function BEState.Insert(model, ref, index, instance)
    local list = BEState.GetList(model, ref)
    if list == nil then
        return false
    end
    index = math.clamp(index, 1, #list + 1)
    table.insert(list, index, instance)
    BEState.AssignUids(model)
    return true
end

--- Takes a placed block out of its list.
--- @param model BERecordModel
--- @param uid string
--- @return BlockInstance|nil removed
function BEState.Remove(model, uid)
    local _, list, index = BEState.FindInstance(model, uid)
    if list == nil or index == nil then
        return nil
    end
    return table.remove(list, index)
end

--- Moves a placed block up (-1) or down (+1) within its own list.
--- @param model BERecordModel
--- @param uid string
--- @param delta integer
--- @return boolean moved
function BEState.Move(model, uid, delta)
    local _, list, index = BEState.FindInstance(model, uid)
    if list == nil or index == nil then
        return false
    end
    local target = index + delta
    if target < 1 or target > #list then
        return false
    end
    list[index], list[target] = list[target], list[index]
    return true
end
