local mod = dmhub.GetModLoading()

--BEBlockPanel: one placed block: a head row (grip, glyph, the sentence, a
--"..." menu) and the lists of any blocks it holds. A panel is built once and
--finds its block again by uid, so an undo never leaves it with stale data.

local T = UIText.T

--a block's tag ("Text", "Advanced") is a fixed-width pill up to TAG.FREE_CHARS letters;
--each letter past that widens it by TAG.CHAR_WIDTH, which the sentence gives up.
local TAG = { FREE_CHARS = 4, CHAR_WIDTH = 10 }

--- @class BEBlockPanel
BEBlockPanel = {}

--- Runs one change on the placed block with this uid, as one undo step.
--- @param element Panel any panel inside the editor
--- @param uid string
--- @param description string
--- @param fn fun(instance: BlockInstance, model: BERecordModel)
function BEBlockPanel.ChangeBlock(element, uid, description, fn)
    --a block that is gone (an undo took it) gets no change, so no empty undo step.
    local current = BlockEditor.GetState(element)
    local shown = current ~= nil and current:Model() or nil
    if shown == nil or BEState.FindInstance(shown, uid) == nil then
        return
    end
    BlockEditor.FireControllerEvent(element, "editorChange", description, function(state)
        --- @cast state BEState
        local model = state:Model()
        if model == nil then
            return
        end
        local instance = BEState.FindInstance(model, uid)
        if instance ~= nil then
            fn(instance, model)
        end
    end)
end

--- A copy of a placed block that saves as a new one: no editor id, and no
--- link back to the saved step it was read from (inside it too). Kept: host
--- marks, and `saved`, a private copy of what the block cannot show (a table
--- formula): without it the copy would write a placeholder instead.
--- @param instance BlockInstance
--- @return BlockInstance
local function FreshCopy(instance)
    local copy = DeepCopy(instance)
    Block.EachInstance({ copy }, function(item)
        item.uid = nil
        item.src = nil
        item.srcList = nil
        item.openSignature = nil
        item.openContext = nil
    end)
    return copy
end

--- Every other list on the page this block could move into, for "Move to": the
--- host's sections, and the inner lists of other blocks (a block's results,
--- a wrapper's inside), never the block's own list, its own inside, or a full list.
--- @param model BERecordModel
--- @param hostDecl BlockHost|nil
--- @param uid string the block being moved
--- @param fits string[] the kinds of list it goes in (none: any)
--- @param current BlockInstance[] the list it is in now
--- @return {label: string, ref: BEListRef, kind: string}[]
local function MoveTargets(model, hostDecl, uid, fits, current)
    local function Fits(kind)
        return Block.FitsList(fits, kind)
    end
    local result = {}
    for _, section in ipairs(hostDecl ~= nil and hostDecl.sections or {}) do
        local shown = true
        if section.when ~= nil then
            local ok, value = pcall(section.when, model.values or {})
            if not ok then
                dmhub.Error(string.format("BlockEditor: section '%s' failed to say when it shows: %s", tostring(section.id), tostring(value)))
            end
            shown = ok and value == true
        end
        if shown and section.stack ~= nil and Fits(section.fits or BEState.DEFAULT_KIND) and model[section.stack] ~= current then
            result[#result + 1] = { label = section.title, ref = { field = section.stack }, kind = section.fits or BEState.DEFAULT_KIND }
        end
    end
    --- Adds every block's inner list, at any depth, that this block could move into.
    --- @param items BlockInstance[]|nil
    --- @param field string the model field of the top list, for the refs it makes
    local function Walk(items, field)
        for _, other in ipairs(items or {}) do
            --the block's own inside is not a place it can go.
            if other.uid ~= uid then
                local otherDecl = Block.GetBlock(other.block)
                for _, body in ipairs(otherDecl ~= nil and otherDecl.bodies or {}) do
                    local list = (other.bodies or {})[body.id] or {}
                    local full = body.max ~= nil and #list >= body.max
                    if otherDecl ~= nil and Fits(body.fits) and list ~= current and not full and other.uid ~= nil then
                        --the author's own name for the block ("Option: Fire"), so two of a kind can be told apart.
                        local name = other.values ~= nil and other.values.name or nil
                        local blockName = otherDecl.label
                        if type(name) == "string" and trim(name) ~= "" then
                            blockName = T("blockeditor.menu.named_block", { block = otherDecl.label, name = trim(name) })
                        end
                        local label = body.label ~= nil
                            and T("blockeditor.menu.move_part", { block = blockName, part = body.label })
                            or T("blockeditor.menu.move_inside", { block = blockName })
                        result[#result + 1] = { label = label, ref = { field = field, owner = other.uid, body = body.id }, kind = body.fits }
                    end
                    Walk(list, field)
                end
            end
        end
    end
    Walk(model.blocks, "blocks")
    for _, field in ipairs(model.lists or {}) do
        Walk(model[field], field)
    end
    --two places that still read the same (two unnamed Options) are numbered in page order.
    local counts = {}
    for _, target in ipairs(result) do
        counts[target.label] = (counts[target.label] or 0) + 1
    end
    local seen = {}
    for _, target in ipairs(result) do
        if counts[target.label] > 1 then
            local label = target.label
            seen[label] = (seen[label] or 0) + 1
            target.label = T("blockeditor.menu.numbered", { label = label, number = seen[label] })
        end
    end
    return result
end

--- The kind of list a placed block is in, and the most blocks that list holds.
--- @param model BERecordModel
--- @param hostDecl BlockHost|nil
--- @param list BlockInstance[] the list the block is in
--- @return string|nil kind nil when the list was not found
--- @return integer|nil max nil when the list has no limit
local function ListLimits(model, hostDecl, list)
    for _, section in ipairs(hostDecl ~= nil and hostDecl.sections or {}) do
        if section.stack ~= nil and model[section.stack] == list then
            return section.fits or BEState.DEFAULT_KIND, nil
        end
    end
    local function Walk(items)
        for _, other in ipairs(items or {}) do
            local otherDecl = Block.GetBlock(other.block)
            for _, body in ipairs(otherDecl ~= nil and otherDecl.bodies or {}) do
                local inner = (other.bodies or {})[body.id]
                if inner == list then
                    return body.fits, body.max
                end
                local kind, max = Walk(inner)
                if kind ~= nil then
                    return kind, max
                end
            end
        end
        return nil, nil
    end
    local kind, max = Walk(model.blocks)
    for _, field in ipairs(model.lists or {}) do
        if kind ~= nil then
            break
        end
        kind, max = Walk(model[field])
    end
    return kind, max
end

--- Whether a block may go in a list of a kind, by its own fits (a block being
--- moved stays itself, so its variants do not count).
--- @param decl BlockDecl|nil
--- @param kind string|nil nil (the list's kind is not known) allows it
--- @return boolean
local function GoesIn(decl, kind)
    return kind == nil or Block.FitsList(decl ~= nil and decl.fits or {}, kind)
end

--- Whether a placed block can be copied: a copy of a step no block reads, or of
--- a block that holds options, cannot be saved.
--- @param instance BlockInstance
--- @param decl BlockDecl|nil
--- @param advancedBlock string|nil the host's block for steps no block reads
--- @return boolean
local function CanCopy(instance, decl, advancedBlock)
    return instance.block ~= advancedBlock and not (decl ~= nil and decl.split ~= nil)
end

--- The block's menu, from its "..." button or a right-click on its row: move
--- up and down (greyed at the ends), move to, duplicate, duplicate to, wrap in
--- a wrapper block from the shelf, unwrap, delete.
--- @param element Panel the gear or the head row
--- @param uid string
--- @param label string the block's name, for the undo step
local function OpenBlockMenu(element, uid, label)
    local function Run(description, fn)
        element.popup = nil
        BlockEditor.FireControllerEvent(element, "editorChange", description, function(state)
            --- @cast state BEState
            local model = state:Model()
            if model ~= nil then
                fn(model)
                --blocks it added (a copy, a wrapper) need editor ids.
                BEState.AssignUids(model)
            end
        end)
    end

    --where the block is now, to grey out moves that would do nothing.
    local controller = BlockEditor.GetController(element)
    local state = controller ~= nil and controller.data.state or nil
    local model = state ~= nil and state:Model() or nil
    local instance, list, index = nil, nil, nil
    if model ~= nil then
        instance, list, index = BEState.FindInstance(model, uid)
    end
    if instance == nil or list == nil or index == nil then
        return
    end
    local decl = Block.GetBlock(instance.block)
    local host = BlockEditor.GetHost(element)
    local advancedBlock = host ~= nil and host.decl ~= nil and host.decl.advancedBlock or nil
    --what the block's own list takes, so the menu offers nothing the list cannot hold.
    local listKind, listMax = nil, nil
    if model ~= nil then
        listKind, listMax = ListLimits(model, host ~= nil and host.decl or nil, list)
    end
    local listFull = listMax ~= nil and #list >= listMax
    local canCopy = CanCopy(instance, decl, advancedBlock)

    local entries = {
        {
            text = T("blockeditor.menu.move_up"),
            disabled = index <= 1,
            click = function()
                Run(T("blockeditor.change.move", { block = label }), function(changed) BEState.Move(changed, uid, -1) end)
            end,
        },
        {
            text = T("blockeditor.menu.move_down"),
            disabled = index >= #list,
            click = function()
                Run(T("blockeditor.change.move", { block = label }), function(changed) BEState.Move(changed, uid, 1) end)
            end,
        },
        --then "Move to" each other list it fits (added below), then the edits.
        {
            text = T("blockeditor.menu.duplicate"),
            group = "edit",
            --a copy of a step no block reads, or of a block that holds options, cannot be
            --saved; and a list that is full has no room for a copy.
            disabled = not canCopy or listFull,
            click = function()
                Run(T("blockeditor.change.duplicate", { block = label }), function(changed)
                    local found, foundList, foundIndex = BEState.FindInstance(changed, uid)
                    if found ~= nil and foundList ~= nil and foundIndex ~= nil then
                        table.insert(foundList, foundIndex + 1, FreshCopy(found))
                    end
                end)
            end,
        },
    }

    --"Move to" each other list the block fits: the click route for what a drag does
    --(Move up and Move down only step within its own list).
    --- @type BlockHost|nil
    local hostDecl = host ~= nil and host.decl or nil
    if decl ~= nil and model ~= nil then
        local position = 3
        local placed = BEState.FindInstance(model, uid)
        local moveFits = placed ~= nil and Block.MoveFits(placed) or (decl.fits or {})
        local targets = MoveTargets(model, hostDecl, uid, moveFits, list)
        for _, target in ipairs(targets) do
            table.insert(entries, position, {
                text = T("blockeditor.menu.move_to", { list = target.label }),
                group = "moveto",
                click = function()
                    Run(T("blockeditor.change.move", { block = label }), function(changed)
                        local moved = BEState.Remove(changed, uid)
                        --a list only its variant fits: it becomes that variant (a step's damage in a tier).
                        if moved ~= nil then
                            moved = Block.ConvertForKind(moved, target.kind)
                            if moved == nil then
                                error("the block does not fit there")
                            end
                            local destination = BEState.GetList(changed, target.ref)
                            --raising undoes the whole step, so the block goes back where it was.
                            if not BEState.Insert(changed, target.ref, #(destination or {}) + 1, moved) then
                                error("the list to move to is gone")
                            end
                        end
                    end)
                    if controller ~= nil and controller.valid then
                        controller:FireEventTree("flashBlock", uid)
                    end
                end,
            })
            position = position + 1
        end
        --"Duplicate to" the same places, after Duplicate: the block stays put and a
        --copy goes at the end of that list.
        for _, target in ipairs(targets) do
            entries[#entries + 1] = {
                text = T("blockeditor.menu.duplicate_to", { list = target.label }),
                group = "edit",
                disabled = not canCopy,
                click = function()
                    --- @type BlockInstance|nil
                    local copy = nil
                    Run(T("blockeditor.change.duplicate", { block = label }), function(changed)
                        local found = BEState.FindInstance(changed, uid)
                        if found == nil then
                            return
                        end
                        --a list only its variant fits gets that variant (a step's damage in a tier).
                        copy = Block.ConvertForKind(FreshCopy(found), target.kind)
                        local destination = BEState.GetList(changed, target.ref)
                        --raising undoes the whole step, so no half-made copy is left.
                        if copy == nil or destination == nil or not BEState.Insert(changed, target.ref, #destination + 1, copy) then
                            error("the block cannot be copied there")
                        end
                    end)
                    --Run gave the copy its editor id; ring it so the author sees where it went.
                    if copy ~= nil and copy.uid ~= nil and controller ~= nil and controller.valid then
                        controller:FireEventTree("flashBlock", copy.uid)
                    end
                end,
            }
        end
        --typed words the tier reader can turn into blocks ("5 damage; push 2").
        if decl.convert ~= nil then
            local ok, converted = pcall(decl.convert, instance)
            if ok and converted ~= nil and #converted > 0 then
                table.insert(entries, 1, {
                    text = T("blockeditor.menu.convert"),
                    click = function()
                        Run(T("blockeditor.change.convert", { block = label }), function(changed)
                            local _, foundList, foundIndex = BEState.FindInstance(changed, uid)
                            if foundList == nil or foundIndex == nil then
                                error("the block is gone")
                            end
                            table.remove(foundList, foundIndex)
                            for offset, item in ipairs(converted) do
                                table.insert(foundList, foundIndex + offset - 1, FreshCopy(item))
                            end
                        end)
                    end,
                })
            end
        end
    end

    --wrap in any wrapper block on the shelf that goes in this block's list and
    --whose inside takes this block.
    if decl ~= nil and instance.block ~= advancedBlock then
        for _, wrapper in ipairs(Block.All("wrapper")) do
            --- @cast wrapper BlockWrapper
            local wrapDecl = Block.GetBlock(wrapper.block)
            local insideKind = nil
            for _, body in ipairs(wrapDecl ~= nil and wrapDecl.bodies or {}) do
                if body.id == (wrapper.body or "steps") then
                    insideKind = body.fits
                end
            end
            if wrapDecl ~= nil and wrapDecl.shelf ~= false and GoesIn(wrapDecl, listKind) and GoesIn(decl, insideKind) then
                entries[#entries + 1] = {
                    text = T("blockeditor.menu.wrap", { block = wrapDecl.label }),
                    group = "wrap",
                    click = function()
                        Run(T("blockeditor.change.wrap", { block = wrapDecl.label }), function(changed)
                            local found, foundList, foundIndex = BEState.FindInstance(changed, uid)
                            local holder = Block.Instantiate(wrapper.block)
                            if found ~= nil and foundList ~= nil and foundIndex ~= nil and holder ~= nil then
                                holder.bodies = holder.bodies or {}
                                holder.bodies[wrapper.body or "steps"] = { found }
                                foundList[foundIndex] = holder
                            end
                        end)
                    end,
                }
            end
        end
    end

    --a wrapper unwraps: its steps take its place, when the list around it has
    --room for them and takes each one.
    local ownWrapper = Block.WrapperFor(instance.block)
    if ownWrapper ~= nil then
        local inside = (instance.bodies or {})[ownWrapper.body or "steps"] or {}
        local room = listMax == nil or #list - 1 + #inside <= listMax
        for _, step in ipairs(inside) do
            room = room and GoesIn(Block.GetBlock(step.block), listKind)
        end
        entries[#entries + 1] = {
            text = T("blockeditor.menu.unwrap"),
            group = "wrap",
            disabled = not room,
            click = function()
                Run(T("blockeditor.change.unwrap", { block = label }), function(changed)
                    local found, foundList, foundIndex = BEState.FindInstance(changed, uid)
                    if found == nil or foundList == nil or foundIndex == nil then
                        return
                    end
                    local inner = (found.bodies or {})[ownWrapper.body or "steps"] or {}
                    table.remove(foundList, foundIndex)
                    for offset, step in ipairs(inner) do
                        table.insert(foundList, foundIndex + offset - 1, step)
                    end
                end)
            end,
        }
    end

    entries[#entries + 1] = {
        text = T("blockeditor.menu.delete"),
        group = "delete",
        click = function()
            local description = T("blockeditor.change.delete", { block = label })
            --a cursor after this block would point at nothing: clear it first.
            if controller ~= nil and controller.valid then
                local cursor = controller.data.cursor
                if cursor ~= nil and cursor.afterUid == uid then
                    controller:FireEvent("editorCursor", nil)
                end
            end
            Run(description, function(changed) BEState.Remove(changed, uid) end)
            --no confirmation: a short notice says what went, with Undo beside it.
            if controller ~= nil and controller.valid and state ~= nil and state:UndoDescription() == description then
                controller:FireEventTree("editorNotice", "deleted", nil, label)
            end
        end,
    }

    --no search box and a taller list: Delete, the last entry, stays in view.
    BESlots.Menu(element, BESlots.MenuEntries(entries), { search = false, maxHeight = 600 })
end

--- The sentence for a block's current values.
--- @param decl BlockDecl
--- @param instance BlockInstance
--- @param width string
--- @return Panel
local function Sentence(decl, instance, width)
    local uid = instance.uid or ""
    return BESlots.SentenceRow{
        decl = decl,
        values = instance.values,
        width = width,
        italic = decl.italic,
        onChange = function(slotId, value, description, source)
            BEBlockPanel.ChangeBlock(source, uid, description, function(target, model)
                local previous = target.values[slotId]
                target.values[slotId] = value
                if decl.changed ~= nil then
                    local ok, err = pcall(decl.changed, target, slotId, previous)
                    if not ok then
                        dmhub.Error(string.format("BlockEditor: block '%s' failed to adjust after a change: %s", decl.id, tostring(err)))
                    end
                    --blocks it added to its bodies need editor ids.
                    BEState.AssignUids(model)
                end
            end)
        end,
    }
end

--- Builds a placed block.
--- @param instance BlockInstance
--- @param options {field: string, addTexts?: table<string, string>} the model field of the top list it is in (its inner lists' refs name it), and the host's add row words (BlockHost.addTexts)
--- @return Panel|nil nil when its block is not registered
function BEBlockPanel.Create(instance, options)
    local decl = Block.GetBlock(instance.block)
    if decl == nil then
        return nil
    end
    local uid = instance.uid or ""
    local SIZES = BEStyles.SIZES
    --a tag's width grows with its text ("Text", "Advanced").
    local inset = SIZES.SENTENCE_INSET + (decl.tag ~= nil and (SIZES.TAG_INSET + TAG.CHAR_WIDTH * math.max(0, #decl.tag - TAG.FREE_CHARS)) or 0)
    local sentenceWidth = "100%-" .. inset

    local headChildren = {
        gui.Panel{
            classes = {"beGrip"},
            draggable = true,
            dragMove = false,
            dragThreshold = 4,
            beginDrag = function(element)
                BEStack.BeginDrag(element, { blockId = decl.id, moveUid = uid })
            end,
        },
    }
    local glyph = BEStyles.Glyph(decl.group, { classes = {"beGlyph", "beBlockGlyph"} })
    if glyph ~= nil then
        glyph:SetClass("beBlockGlyph", true)
        headChildren[#headChildren + 1] = glyph
    end
    if decl.tag ~= nil then
        headChildren[#headChildren + 1] = gui.Label{
            classes = {"beTag"},
            text = decl.tag,
            interactable = false,
        }
    end
    local sentenceIndex = #headChildren + 1
    headChildren[sentenceIndex] = Sentence(decl, instance, sentenceWidth)
    --a step no block reads: a button to the Advanced editor, where the editor
    --around this one offers it (the ability editor's Simple tab).
    if decl.tag ~= nil then
        local blockId = instance.block
        headChildren[#headChildren + 1] = gui.Label{
            classes = {"beAdvancedButton", "collapsed"},
            text = T("blockeditor.advanced_button"),
            [BlockEditor.REFRESH_EVENT] = function(element)
                local controller = BlockEditor.GetController(element)
                local host = controller ~= nil and controller.data.host or nil
                local advanced = host ~= nil and host.decl ~= nil and host.decl.advancedBlock == blockId
                element:SetClass("collapsed", not advanced or controller == nil or controller.data.showAdvanced == nil)
            end,
            press = function(element)
                local controller = BlockEditor.GetController(element)
                local showAdvanced = controller ~= nil and controller.data.showAdvanced or nil
                if showAdvanced ~= nil then
                    showAdvanced()
                end
            end,
        }
    end
    headChildren[#headChildren + 1] = gui.Panel{
        classes = {"beGear"},
        press = function(element)
            OpenBlockMenu(element, uid, decl.label)
        end,
    }
    --the whole block, declared first so the head's click can find its list.
    --- @type Panel
    local panel
    local head = gui.Panel{
        classes = {"beBlockHead"},
        children = headChildren,
        --a right-click on the row opens the same menu as the "..." button.
        rightClick = function(element)
            OpenBlockMenu(element, uid, decl.label)
        end,
        --a click on the block (not on a word) makes it the insertion cursor:
        --the shelf adds after it. A second click clears it.
        press = function(element)
            local stack = panel ~= nil and panel.parent or nil
            local data = stack ~= nil and stack.data or nil
            if data == nil or data.ref == nil then
                return
            end
            local controller = BlockEditor.GetController(element)
            local cursor = controller ~= nil and controller.data.cursor or nil
            if cursor ~= nil and cursor.afterUid == uid then
                BlockEditor.FireControllerEvent(element, "editorCursor", nil)
            else
                BlockEditor.FireControllerEvent(element, "editorCursor", { ref = data.ref, kind = data.kind, afterUid = uid, label = decl.label })
            end
        end,
    }

    --the bodies: one stack each, kept for the life of the block panel.
    local bodyStacks = {}
    local children = { head }
    for _, body in ipairs(decl.bodies or {}) do
        local ref = { field = options.field, owner = uid, body = body.id }
        if body.label ~= nil then
            --a tier with steps adds from a small "+ add result" under its label, so no
            --add row sits inside the tier; an empty tier keeps its add row.
            --- @type Label
            local addLink
            addLink = gui.Label{
                classes = {"beTierAdd", "collapsed"},
                text = "+ " .. BEStack.AddText(body.fits, options.addTexts),
                press = function(element)
                    BEStack.AddPressed(element, ref, body.fits)
                end,
            }
            local stack = BEStack.Create{
                ref = ref,
                fits = body.fits,
                max = body.max,
                classes = {"beInner", "beTierInner"},
                addRow = "empty",
                addTexts = options.addTexts,
                onRefresh = function(list)
                    local full = body.max ~= nil and #list >= body.max
                    addLink:SetClass("collapsed", #list == 0 or full)
                end,
            }
            bodyStacks[body.id] = stack
            children[#children + 1] = gui.Panel{
                classes = {"beTierRow"},
                gui.Panel{
                    classes = {"beTierLabel"},
                    --a click on a tier's label makes its list the insertion cursor (adds go at its end).
                    press = function(element)
                        local controller = BlockEditor.GetController(element)
                        local cursor = controller ~= nil and controller.data.cursor or nil
                        if cursor ~= nil and cursor.afterUid == nil and BEStack.SameRef(cursor.ref, ref) then
                            BlockEditor.FireControllerEvent(element, "editorCursor", nil)
                        else
                            BlockEditor.FireControllerEvent(element, "editorCursor", { ref = ref, kind = body.fits, label = body.label })
                        end
                    end,
                    gui.Label{ classes = {"beTierName"}, text = body.label, interactable = false },
                    gui.Label{ classes = {"beTierSub", cond(body.sublabel == nil, "collapsed")}, text = body.sublabel or "", interactable = false },
                    addLink,
                },
                stack,
            }
        else
            local stack = BEStack.Create{ ref = ref, fits = body.fits, max = body.max, classes = {"beInner", "beInset"}, addRow = true, addTexts = options.addTexts }
            bodyStacks[body.id] = stack
            children[#children + 1] = stack
        end
    end

    panel = gui.Panel{
        classes = {"beBlock", BEStyles.GroupClass(decl.group)},
        flow = "vertical",
        valign = "top",
        data = { uid = uid },
        children = children,

        --- Redraws the sentence and hands each body its list.
        --- @param newInstance BlockInstance
        refreshBlock = function(element, newInstance)
            local headPanel = element.children[1]
            local list = {}
            for i, child in ipairs(headPanel.children) do
                list[i] = child
            end
            list[sentenceIndex] = Sentence(decl, newInstance, sentenceWidth)
            headPanel.children = list
            for bodyId, stack in pairs(bodyStacks) do
                stack:FireEvent("refreshStack", (newInstance.bodies or {})[bodyId] or {})
            end
        end,

        --- Rings the block for a moment after it is added.
        flashBlock = function(element, flashUid)
            if flashUid == uid then
                element:SetClass("selected", true)
                element:ScheduleEvent("unflash", 1.6)
            end
        end,
        unflash = function(element)
            element:SetClass("selected", element.data.isCursor == true)
        end,

        --- Fades the block while it is the one being dragged.
        --- @param movingUid string|nil
        dragSource = function(element, movingUid)
            element:SetClass("beDragSource", movingUid ~= nil and movingUid == uid)
        end,

        --the insertion cursor is after this block: it keeps its ring.
        cursorChanged = function(element, cursor)
            element.data.isCursor = cursor ~= nil and cursor.afterUid == uid
            element:SetClass("selected", element.data.isCursor)
        end,
    }
    panel:FireEvent("refreshBlock", instance)
    return panel
end
