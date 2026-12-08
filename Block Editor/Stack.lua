local mod = dmhub.GetModLoading()

--BEStack: a list of placed blocks with a drop gap ("sliver") before, between
--and after them, and the drag that fills those gaps. Send a stack
--"refreshStack" with its list; it keeps one panel per block and reorders them.

local T = UIText.T

--- @class BEStack
BEStack = {}

local DRAG = {
    TICK = 0.03,
    REACH = 28,          -- how far (px) from a slot the pointer may be and still open it
    STICK = 10,          -- an open slot keeps the drop until the pointer is this far outside it
    EDGE_IN = 16,        -- auto-scroll inside the detail column this close to its top or bottom edge
    EDGE_OUT = 60,       -- ...and outside it this far past the edge
    SCROLL_SPEED = 8,    -- how far (screen units) the page scrolls per tick at an edge, however long it is
    GRAB_X = 14,
    GHOST_HALF_HEIGHT = 16,
}

--- A drag under way.
--- @class BEDrag
--- @field source {blockId: string, moveUid?: string}
--- @field fits string[] the kinds of list the block may go in
--- @field ghost Panel
--- @field slivers Panel[] the slivers it may drop on
--- @field lists {stack: Panel, slivers: Panel[]}[] those slivers by the stack they are in
--- @field open Panel|nil the sliver that is open
--- @field contentTop? number where the top of the page's content was, to hold it still while slots open
--- @field controller Panel

--- @type BEDrag|nil
local g_drag = nil
--- When the last drag ended, so the click that ends a drag adds nothing.
local g_dragEnded = -1

--- A panel's rectangle in screen space (y runs up; positions are centres).
--- @param panel Panel
--- @return number left, number right, number bottom, number top
local function Rect(panel)
    local pos = panel.positionInScreenSpace
    local halfW, halfH = panel.renderedWidth / 2, panel.renderedHeight / 2
    return pos.x - halfW, pos.x + halfW, pos.y - halfH, pos.y + halfH
end

--- Whether a drag that just ended should swallow the click that follows it.
--- @return boolean
function BEStack.JustDragged()
    return dmhub.Time() - g_dragEnded < 0.25
end

--- One sliver: 2px at rest; a dashed slot while a block that fits is dragged.
--- @param ref BEListRef
--- @param index integer where a block dropped here goes (1 = first)
--- @param kind string
--- @param full boolean the list holds as many blocks as it may (BlockBody.max): nothing drops here
--- @return Panel
local function Sliver(ref, index, kind, full)
    return gui.Panel{
        classes = {"beSliver"},
        interactable = false,
        data = { ref = ref, index = index, kind = kind, full = full },
        dragHint = function(element, fits)
            element:SetClass("beSliverHint", fits ~= nil and not element.data.full and Block.FitsList(fits, element.data.kind))
            if fits == nil then
                element:SetClass("beSliverOpen", false)
            end
        end,
        collectSlivers = function(element, list, fits)
            if not element.data.full and Block.FitsList(fits, element.data.kind) then
                list[#list + 1] = element
            end
        end,
        gui.Label{
            classes = {"beSliverLabel"},
            text = T("blockeditor.drop_here"),
            interactable = false,
        },
    }
end

--- The blocks a list of one kind takes from the shelf, for its add row.
--- @param kind string
--- @return BlockDecl[]
local function FittingBlocks(kind)
    local result = {}
    for _, decl in ipairs(Block.All("block")) do
        --- @cast decl BlockDecl
        --only blocks that name this kind: a block that fits any list would crowd every menu.
        local fits = decl.fits or {}
        if decl.shelf ~= false and not decl.stub and #fits > 0 and Block.FitsList(fits, kind) then
            result[#result + 1] = decl
        end
    end
    return result
end

--- Whether two list refs name the same list.
--- @param first BEListRef|nil
--- @param second BEListRef|nil
--- @return boolean
function BEStack.SameRef(first, second)
    return first ~= nil and second ~= nil and first.field == second.field and first.owner == second.owner and first.body == second.body
end

--- Puts a block into a list, or raises so the change it is part of is undone.
--- A list can be gone by the time a drop lands (it was inside the block being moved).
--- @param model BERecordModel
--- @param ref BEListRef
--- @param index integer
--- @param instance BlockInstance
--- @return string|nil uid the placed block's uid
local function Insert(model, ref, index, instance)
    if not BEState.Insert(model, ref, index, instance) then
        error("the list to add to is gone")
    end
    return instance.uid
end

--- Runs one change that places a block, as one undo step, then flashes the block.
--- @param element Panel inside the editor
--- @param description string the undo step's name
--- @param place fun(model: BERecordModel): string|nil changes the model; returns the placed block's uid
--- @return string|nil placedUid nil when nothing was placed
local function Place(element, description, place)
    local placedUid = nil
    BlockEditor.FireControllerEvent(element, "editorChange", description, function(state)
        --- @cast state BEState
        local model = state:Model()
        if model ~= nil then
            placedUid = place(model)
        end
    end)
    if placedUid ~= nil then
        --the controller passes it down the tree to the block's panel.
        BlockEditor.FireControllerEvent(element, "flashRequest", placedUid)
    end
    return placedUid
end

--- Adds a block at the insertion cursor (after its block, or at the end of
--- its list), as one undo step, and moves the cursor past it so the next add
--- follows. False when the cursor's place is gone (undo took it away).
--- @param element Panel inside the editor
--- @param blockId string
--- @param cursor BECursor
--- @return boolean placed
function BEStack.AppendAtCursor(element, blockId, cursor)
    local decl = Block.GetBlock(blockId)
    if decl == nil then
        return false
    end
    local placedUid = Place(element, T("blockeditor.change.add", { block = decl.label }), function(model)
        local list = BEState.GetList(model, cursor.ref)
        if list == nil then
            return nil
        end
        local index = #list + 1
        if cursor.afterUid ~= nil then
            local _, foundList, foundIndex = BEState.FindInstance(model, cursor.afterUid)
            if foundList ~= list or foundIndex == nil then
                return nil
            end
            index = foundIndex + 1
        end
        local instance = Block.Instantiate(Block.ForKind(blockId, cursor.kind))
        return instance ~= nil and Insert(model, cursor.ref, index, instance) or nil
    end)
    if placedUid == nil then
        return false
    end
    BlockEditor.FireControllerEvent(element, "editorCursor", { ref = cursor.ref, kind = cursor.kind, afterUid = placedUid, label = decl.label })
    return true
end

--- Adds a block at the end of one list (a click on an add row), as one undo step.
--- @param element Panel inside the editor
--- @param blockId string
--- @param ref BEListRef
function BEStack.AppendTo(element, blockId, ref)
    local decl = Block.GetBlock(blockId)
    if decl == nil then
        return
    end
    Place(element, T("blockeditor.change.add", { block = decl.label }), function(model)
        local instance = Block.Instantiate(blockId)
        if instance == nil then
            return nil
        end
        local list = BEState.GetList(model, ref) or {}
        return Insert(model, ref, #list + 1, instance)
    end)
end

--- Adds to the end of a list from an "+ add ..." control: a menu of the blocks
--- that fit it, or the block itself when only one does.
--- @param element Panel the control pressed (the menu opens from it)
--- @param ref BEListRef
--- @param kind string
function BEStack.AddPressed(element, ref, kind)
    local decls = FittingBlocks(kind)
    if #decls == 1 then
        BEStack.AppendTo(element, decls[1].id, ref)
        return
    end
    local entries = {}
    for _, decl in ipairs(decls) do
        entries[#entries + 1] = {
            text = decl.label,
            search = decl.search,
            click = function()
                BEStack.AppendTo(element, decl.id, ref)
            end,
        }
    end
    BESlots.Menu(element, BESlots.MenuEntries(entries))
end

--- The "+ add ..." row at the end of a list inside a block.
--- @param ref BEListRef
--- @param kind string
--- @return Panel row, Panel label the row and the label holding its words
local function AddRow(ref, kind)
    local label = gui.Label{ classes = {"beAddText"}, text = T("blockeditor.add_here"), interactable = false }
    local row = gui.Panel{
        classes = {"beAddRow", "beAddRowInner"},
        press = function(element)
            BEStack.AddPressed(element, ref, kind)
        end,
        gui.Panel{ classes = {"beAddIcon"}, interactable = false },
        label,
    }
    return row, label
end

--- Stands in for a placed block whose block is not registered (its game system
--- is not loaded, or it was renamed). Saving keeps its step as saved; showing
--- it keeps every block visible and the drop gaps counted right.
--- @return Panel
local function UnknownBlock()
    return gui.Panel{
        classes = {"beBlock"},
        gui.Label{ classes = {"beAddText"}, text = T("blockeditor.block.unknown"), interactable = false },
    }
end

--- The add row's words for a kind of list: the host's (BlockHost.addTexts), or "add".
--- @param kind string
--- @param addTexts table<string, string>|nil the host's addTexts
--- @return string
local function AddText(kind, addTexts)
    return addTexts ~= nil and addTexts[kind] or T("blockeditor.add_here")
end
BEStack.AddText = AddText

--- Builds a stack. The caller sends it "refreshStack" with its list.
--- args.addRow: true ends the list with "+ add ...", "empty" only while the list is empty.
--- args.onRefresh is told the list each time the stack is redrawn.
--- args.addTexts: the host's add row words, for a stack built before it joins the
--- editor (a list inside a brand new block); once inside, the host's own are used.
--- @param args {ref: BEListRef, fits: string, max?: integer, classes?: string[], width?: string|number, addRow?: boolean|"empty", addTexts?: table<string, string>, onRefresh?: fun(list: BlockInstance[])}
--- @return Panel
function BEStack.Create(args)
    local ref = args.ref
    local kind = args.fits
    local max = args.max
    --- @type table<string, Panel> block panels by uid
    local panels = {}
    local classes = {"beStack"}
    if args.classes == nil and args.width == nil then
        args.width = "100%"
    end
    for _, class in ipairs(args.classes or {}) do
        classes[#classes + 1] = class
    end

    return gui.Panel{
        classes = classes,
        --inline only when given: an inline width beats the classes' own widths.
        width = args.width,
        height = "auto",
        flow = "vertical",
        valign = "top",
        data = { ref = ref, kind = kind },

        --the insertion cursor at the end of this list (a tier or a body chosen to add into).
        cursorChanged = function(element, cursor)
            local here = cursor ~= nil and cursor.afterUid == nil and BEStack.SameRef(cursor.ref, ref)
            element:SetClass("beCursorList", here)
        end,

        --- Puts the stack's panels in the list's order, building new ones.
        --- @param list BlockInstance[]
        refreshStack = function(element, list)
            --the add row stays the last child; it is kept, not rebuilt.
            local addRow = element.data.addRow
            local addLabel = element.data.addLabel
            local host = BlockEditor.GetHost(element)
            local addTexts = args.addTexts
            if host ~= nil and host.decl ~= nil then
                addTexts = host.decl.addTexts
            end
            local full = max ~= nil and #(list or {}) >= max
            local children = { Sliver(ref, 1, kind, full) }
            local seen = {}
            for index, instance in ipairs(list or {}) do
                local uid = instance.uid
                if uid ~= nil then
                    seen[uid] = true
                    --- @type Panel|nil
                    local panel = panels[uid]
                    if panel == nil or not panel.valid then
                        panel = BEBlockPanel.Create(instance, { field = ref.field, addTexts = addTexts }) or UnknownBlock()
                        panels[uid] = panel
                    else
                        panel:FireEvent("refreshBlock", instance)
                    end
                    children[#children + 1] = panel
                    children[#children + 1] = Sliver(ref, index + 1, kind, full)
                end
            end
            for uid, panel in pairs(panels) do
                if not seen[uid] then
                    panels[uid] = nil
                end
            end
            --a list inside a block ends with "+ add ..." (a section's own list has its row below it).
            if args.addRow and ref.owner ~= nil then
                if addRow == nil or not addRow.valid then
                    addRow, addLabel = AddRow(ref, kind)
                    element.data.addRow = addRow
                    element.data.addLabel = addLabel
                end
                addRow:SetClass("collapsed", full or (args.addRow == "empty" and #(list or {}) > 0))
                --the host is only reachable once the list is inside the editor.
                addLabel.text = AddText(kind, addTexts)
                children[#children + 1] = addRow
            end
            element.children = children
            if args.onRefresh ~= nil then
                args.onRefresh(list or {})
            end
        end,
    }
end

--- Opens one sliver (or none) and closes the rest.
--- @param drag BEDrag
--- @param sliver Panel|nil
local function Open(drag, sliver)
    if drag.open == sliver then
        return
    end
    if drag.open ~= nil and drag.open.valid then
        drag.open:SetClass("beSliverOpen", false)
    end
    drag.open = sliver
    if sliver ~= nil then
        sliver:SetClass("beSliverOpen", true)
    end
end

--- The pointer, in the same screen units as Rect (y runs up), worked out
--- from any panel. A drag reads it from the window: the ghost does not sit
--- exactly under the pointer.
--- @param panel Panel
--- @return number x, number y
local function Pointer(panel)
    local pos = panel.positionInScreenSpace
    --mousePoint runs 0-1 from the panel's bottom-left corner.
    local mouse = panel.mousePoint
    return pos.x - panel.renderedWidth / 2 + mouse.x * panel.renderedWidth,
        pos.y - panel.renderedHeight / 2 + mouse.y * panel.renderedHeight
end

--- The gap in the innermost list under the pointer that the block fits: before
--- the first block whose middle is below the pointer. Nil when the pointer is
--- over no such list.
--- @param drag BEDrag
--- @param pointerX number
--- @param pointerY number
--- @return Panel|nil
local function GapUnder(drag, pointerX, pointerY)
    local best, bestHeight = nil, nil
    for _, list in ipairs(drag.lists) do
        if list.stack.valid then
            local left, right, bottom, top = Rect(list.stack)
            --a little above and below the list still counts, for its first and last gaps.
            if pointerX >= left and pointerX <= right and pointerY >= bottom - DRAG.REACH and pointerY <= top + DRAG.REACH then
                local height = top - bottom
                if bestHeight == nil or height < bestHeight then
                    best, bestHeight = list, height
                end
            end
        end
    end
    if best == nil then
        return nil
    end
    local index = 1
    for _, child in ipairs(best.stack.children) do
        if child.valid and not child:HasClass("beSliver") and not child:HasClass("collapsed") then
            local _, _, bottom, top = Rect(child)
            if (bottom + top) / 2 > pointerY then
                index = index + 1
            end
        end
    end
    for _, sliver in ipairs(best.slivers) do
        if sliver.valid and sliver.data.index == index then
            return sliver
        end
    end
    return nil
end

--- The top of the page's content and how far it can scroll (screen units).
--- @param detail Panel the page's scrolling column
--- @return number|nil top, number scrollable
local function Content(detail)
    local first, last = nil, nil
    for _, child in ipairs(detail.children) do
        if child.valid and not child:HasClass("collapsed") then
            first = first or child
            last = child
        end
    end
    if first == nil or last == nil then
        return nil, 0
    end
    local _, _, _, top = Rect(first)
    local _, _, bottom, _ = Rect(last)
    return top, (top - bottom) - detail.renderedHeight
end

--- Keeps the page's content where it was while slots open and close. The
--- scroll position is a fraction, so a taller page moves what is on screen
--- (at the bottom, everything above a new slot moves up under the pointer);
--- this scrolls it back. Auto-scroll clears contentTop to take a new place.
--- @param drag BEDrag
--- @param detail Panel the page's scrolling column
local function HoldStill(drag, detail)
    local top, scrollable = Content(detail)
    if top == nil then
        return
    end
    if drag.contentTop == nil then
        drag.contentTop = top
        return
    end
    local moved = top - drag.contentTop
    if math.abs(moved) >= 0.5 and scrollable > 1 then
        --content that moved up needs a smaller offset from the top: a larger position.
        detail.vscrollPosition = math.clamp(detail.vscrollPosition + moved / scrollable, 0, 1)
    end
end

--- One step of a drag: scroll near the detail column's edges, then open the
--- gap under the pointer.
local function Tick()
    local drag = g_drag
    if drag == nil or mod.unloaded or not drag.ghost.valid or not drag.controller.valid then
        return
    end
    local pointerX, pointerY = Pointer(drag.controller)

    --auto-scroll the detail column: vscrollPosition runs 1 (top) to 0 (bottom).
    local detail = drag.controller:Get("beDetailScroll")
    if detail ~= nil and detail.valid then
        HoldStill(drag, detail)
        local left, right, bottom, top = Rect(detail)
        local _, scrollable = Content(detail)
        if pointerX >= left and pointerX <= right and scrollable > 1 then
            local before = detail.vscrollPosition
            --a fixed distance per tick, so a long page does not race past.
            local step = DRAG.SCROLL_SPEED / scrollable
            if pointerY > top - DRAG.EDGE_IN and pointerY <= top + DRAG.EDGE_OUT then
                detail.vscrollPosition = math.min(1, before + step)
            elseif pointerY < bottom + DRAG.EDGE_IN and pointerY >= bottom - DRAG.EDGE_OUT then
                detail.vscrollPosition = math.max(0, before - step)
            end
            --a real scroll takes a new place to hold; one at the end of the page did nothing.
            if detail.vscrollPosition ~= before then
                drag.contentTop = nil
            end
        end
    end

    --the open sliver keeps the drop while the pointer stays near it, so the
    --layout shifting as it opens cannot make it flicker.
    if drag.open ~= nil and drag.open.valid then
        local left, right, bottom, top = Rect(drag.open)
        if pointerX >= left and pointerX <= right and pointerY >= bottom - DRAG.STICK and pointerY <= top + DRAG.STICK then
            return
        end
    end

    local gap = GapUnder(drag, pointerX, pointerY)
    if gap ~= nil then
        Open(drag, gap)
        return
    end

    --over no list it fits: the nearest gap within reach, in the column under the pointer.
    local best, bestDistance = nil, DRAG.REACH
    for _, sliver in ipairs(drag.slivers) do
        if sliver.valid then
            local left, right, bottom, top = Rect(sliver)
            if pointerX >= left and pointerX <= right then
                local distance = 0
                if pointerY > top then
                    distance = pointerY - top
                elseif pointerY < bottom then
                    distance = bottom - pointerY
                end
                if distance < bestDistance then
                    best, bestDistance = sliver, distance
                end
            end
        end
    end
    Open(drag, best)
end

--- The drag ended: insert the block at the open sliver, if there is one.
--- @param ghost Panel
local function Drop(ghost)
    local drag = g_drag
    g_drag = nil
    g_dragEnded = dmhub.Time()
    if ghost.valid then
        --not destroyed inside its own drag event: hidden now, removed a moment later.
        ghost.thinkTime = nil
        ghost:SetClass("collapsed", true)
        ghost:ScheduleEvent("removeGhost", 0.05)
    end
    if drag == nil then
        return
    end
    local controller = drag.controller
    local target = drag.open
    if controller.valid then
        controller:FireEventTree("dragHint", nil)
        controller:FireEventTree("dragSource", nil)
    end
    if target == nil or not target.valid or not controller.valid then
        return
    end

    local ref = target.data.ref
    local index = target.data.index
    local source = drag.source
    local decl = Block.GetBlock(source.blockId)
    if decl == nil then
        return
    end
    local description = source.moveUid ~= nil and T("blockeditor.change.move", { block = decl.label }) or T("blockeditor.change.add", { block = decl.label })
    Place(controller, description, function(model)
        local instance
        if source.moveUid ~= nil then
            --moving down its own list: the gap it leaves shifts the target up one.
            local _, oldList, oldIndex = BEState.FindInstance(model, source.moveUid)
            local newList = BEState.GetList(model, ref)
            if oldList ~= nil and oldList == newList and oldIndex ~= nil and oldIndex < index then
                index = index - 1
            end
            instance = BEState.Remove(model, source.moveUid)
            --dropped where only its variant fits: it becomes that variant (a step's damage in a tier).
            if instance ~= nil then
                instance = Block.ConvertForKind(instance, target.data.kind)
                if instance == nil then
                    --raising undoes the step, so the block goes back where it was.
                    error("the block does not fit there")
                end
            end
        else
            instance = Block.Instantiate(Block.ForKind(source.blockId, target.data.kind))
        end
        --a failed insert raises, which puts a moved block back where it was.
        return instance ~= nil and Insert(model, ref, index, instance) or nil
    end)
end

--- Starts a drag from a shelf row or a block's grip: makes the ghost at the
--- pointer and hands it the drag.
--- @param row Panel the panel the drag began on
--- @param source {blockId: string, moveUid?: string}
function BEStack.BeginDrag(row, source)
    local controller = BlockEditor.GetController(row)
    local decl = Block.GetBlock(source.blockId)
    if controller == nil or decl == nil then
        return
    end
    --a ghost left over from a drag that never reported its end.
    if g_drag ~= nil and g_drag.ghost.valid then
        g_drag.ghost:DestroySelf()
    end
    g_drag = nil

    --the pointer in the window's own units, measured from its top-left corner.
    local screenX, screenY = Pointer(row)
    local rootPos = controller.positionInScreenSpace
    local pointerX = screenX - (rootPos.x - controller.renderedWidth / 2)
    local pointerY = (rootPos.y + controller.renderedHeight / 2) - screenY

    --- @type Panel
    local ghost
    ghost = BEStyles.BlockPanel{
        group = decl.group,
        text = decl.label,
        classes = {"beGhost"},
        textClasses = {"beGhostText"},
        floating = true,
        halign = "left",
        valign = "top",
        x = math.floor(pointerX - DRAG.GRAB_X),
        y = math.floor(pointerY - DRAG.GHOST_HALF_HEIGHT),
        draggable = true,
        dragMove = true,
        --stays a child of the window, which keeps the window's style rules.
        dragInPlace = true,
        canDragOnto = function(element, target)
            return target:HasClass("beDropArea")
        end,
        thinkTime = DRAG.TICK,
        think = function(element)
            Tick()
        end,
        dragging = function(element, target)
            Tick()
        end,
        drag = function(element, target)
            --where the pointer is now decides, not the last tick (a release can come between ticks).
            Tick()
            Drop(element)
        end,
        removeGhost = function(element)
            element:DestroySelf()
        end,
    }

    --a new block also drops where one of its variants fits (it becomes that one);
    --a block being moved may too, when it would keep all its values (Block.MoveFits).
    --A block that names no fits goes in any list: an empty list says so (Block.FitsList),
    --which its variants' fits must not narrow.
    local fits = decl.fits or {}
    if source.moveUid == nil and #fits > 0 then
        fits = Block.AllFits(decl)
    elseif source.moveUid ~= nil then
        local state = BlockEditor.GetState(controller)
        local model = state ~= nil and state:Model() or nil
        local moving = model ~= nil and BEState.FindInstance(model, source.moveUid) or nil
        if moving ~= nil then
            fits = Block.MoveFits(moving)
        end
    end
    local slivers = {}
    controller:FireEventTree("collectSlivers", slivers, fits)
    --- @type Panel[] gaps that fit but take no drop, so they show no hint either
    local excluded = {}
    --a block never drops into a list inside itself, however deep: the list
    --would be taken out along with the block. Nor into the gaps just above and
    --below it, which are where it already is: letting go there changes nothing.
    if source.moveUid ~= nil then
        local inside = { [source.moveUid] = true }
        local state = BlockEditor.GetState(controller)
        local model = state ~= nil and state:Model() or nil
        local moved, ownList, ownIndex = nil, nil, nil
        if model ~= nil then
            moved, ownList, ownIndex = BEState.FindInstance(model, source.moveUid)
        end
        if moved ~= nil then
            Block.EachInstance({ moved }, function(placed)
                if placed.uid ~= nil then
                    inside[placed.uid] = true
                end
            end)
        end
        local allowed = {}
        for _, sliver in ipairs(slivers) do
            local owner = sliver.data.ref.owner
            local index = sliver.data.index
            local beside = ownList ~= nil and model ~= nil and (index == ownIndex or index == ownIndex + 1)
                and BEState.GetList(model, sliver.data.ref) == ownList
            if (owner == nil or not inside[owner]) and not beside then
                allowed[#allowed + 1] = sliver
            else
                excluded[#excluded + 1] = sliver
            end
        end
        slivers = allowed
    end

    --the slivers grouped by the stack they are in, which is what GapUnder searches.
    local lists = {}
    local byStack = {}
    for _, sliver in ipairs(slivers) do
        local stack = sliver.parent
        if stack ~= nil then
            local list = byStack[stack]
            if list == nil then
                list = { stack = stack, slivers = {} }
                byStack[stack] = list
                lists[#lists + 1] = list
            end
            list.slivers[#list.slivers + 1] = sliver
        end
    end

    g_drag = {
        source = source,
        fits = fits,
        ghost = ghost,
        slivers = slivers,
        lists = lists,
        open = nil,
        controller = controller,
    }
    controller:AddChild(ghost)
    ghost:SetAsLastSibling()
    controller:FireEventTree("dragHint", fits)
    for _, sliver in ipairs(excluded) do
        sliver:SetClass("beSliverHint", false)
    end
    --the block being moved fades, so it reads as the one in hand.
    controller:FireEventTree("dragSource", source.moveUid)
    row:transferDragTo(ghost)
end

--- Adds a block at the end of the first list it fits, for a click on the shelf
--- (every drag has a click path).
--- @param element Panel inside the editor
--- @param blockId string
function BEStack.Append(element, blockId)
    local decl = Block.GetBlock(blockId)
    if decl == nil then
        return
    end
    --the insertion cursor wins when the block fits there.
    local controller = BlockEditor.GetController(element)
    local cursor = controller ~= nil and controller.data.cursor or nil
    if cursor ~= nil and Block.Fits(decl, cursor.kind) and BEStack.AppendAtCursor(element, blockId, cursor) then
        return
    end
    Place(element, T("blockeditor.change.add", { block = decl.label }), function(model)
        --the block, or its variant for the kind of list it goes in.
        local function Make(kind)
            return Block.Instantiate(Block.ForKind(blockId, kind))
        end
        --a block for one of the page's own lists: the first section it fits.
        local host = BlockEditor.GetHost(element)
        local sections = host ~= nil and host.decl ~= nil and host.decl.sections or {}
        for _, section in ipairs(sections) do
            local sectionKind = section.fits or BEState.DEFAULT_KIND
            if section.stack ~= nil and Block.Fits(decl, sectionKind) then
                local instance = Make(sectionKind)
                if instance == nil then
                    return nil
                end
                local ref = { field = section.stack }
                return Insert(model, ref, #(BEState.GetList(model, ref) or {}) + 1, instance)
            end
        end
        --a block for an inner list: the first body of that kind with room, in order.
        --- @param list BlockInstance[]
        --- @param field string the model field of the section the list is in
        --- @return string|nil uid the placed block's uid
        local function Search(list, field)
            return Block.EachInstance(list, function(placed)
                local placedDecl = Block.GetBlock(placed.block)
                for _, body in ipairs(placedDecl ~= nil and placedDecl.bodies or {}) do
                    if Block.Fits(decl, body.fits) then
                        local ref = { field = field, owner = placed.uid, body = body.id }
                        local target = BEState.GetList(model, ref) or {}
                        local instance = (body.max == nil or #target < body.max) and Make(body.fits) or nil
                        if instance ~= nil then
                            return Insert(model, ref, #target + 1, instance)
                        end
                    end
                end
                return nil
            end)
        end
        for _, section in ipairs(sections) do
            if section.stack ~= nil then
                local placedUid = Search(model[section.stack] or {}, section.stack)
                if placedUid ~= nil then
                    return placedUid
                end
            end
        end
        return nil
    end)
end
