local mod = dmhub.GetModLoading()

--The NE-SW diagonal cursor for the top-right/bottom-left corner handles:
--only newer engine builds register "diagonal-expand-mirror" (and expose
--dmhub.cursorIds to ask). Older builds fall back to the NW-SE
--"diagonal-expand" rather than to an unknown id, which the engine would
--silently render as the default arrow.
local g_mirrorDiagonalCursor = nil
local function MirrorDiagonalCursor()
    if g_mirrorDiagonalCursor == nil then
        g_mirrorDiagonalCursor = "diagonal-expand"
        local ids = dmhub.cursorIds
        if ids ~= nil then
            for _, id in ipairs(ids) do
                if id == "diagonal-expand-mirror" then
                    g_mirrorDiagonalCursor = "diagonal-expand-mirror"
                    break
                end
            end
        end
    end
    return g_mirrorDiagonalCursor
end

--All-sides window resizer: an invisible overlay hosting drag handles on
--every edge and corner of a floating window. A generalization of
--gui.DialogResizePanel below (right/bottom/corner only), which stays
--as-is for its existing callers. The contract matches it: add the
--returned panel as a child of the window (the window must anchor
--halign left / valign top with numeric x/y and selfStyle width/height),
--and external size changes must be announced with
--FireEventTree("resize", caller, {deltax=, deltay=}) carrying SIZE
--deltas so the handles stay glued to their edges (the panel window
--shade does this via SetWindowHeight).
--
--Dragging a left/top handle keeps the opposite edge fixed: the window's
--x/y moves while it resizes. The overlay must be the window's LAST child
--(sibling order is z-order) so the handles sit above window content that
--reaches the border; the handles straddle the border biased outward so
--the strip they occlude inside the window (scrollbars, header) stays
--slim.
--
--doc: the document whose _tmp_location remembers the window placement.
--options:
--  resizeWidth / resizeHeight: false locks that axis (default true).
--      Both false returns an inert overlay so child indexing and the
--      resize-event contract hold regardless.
--  minWidth/maxWidth/minHeight/maxHeight: window-size clamps applied
--      while dragging (nil = unbounded above a small hard floor).
--  onResizeBegin(dialog): called when a resize drag starts (any edge), for
--      callers that swap in something cheaper to lay out while it runs.
--  onResized(dialog, moved): called when a resize drag completes.
--      moved is true when the drag changed the window's x/y (left/top
--      handles), for callers that track window position (icon rail pins).
--  onResizing(dialog): called every frame DURING a resize drag whose
--      width changed, before layout runs. For live re-fitting (tab-chip
--      compaction); keep it cheap, and don't persist anything from it --
--      onResized still fires once on release for that.
function gui.WindowResizePanel(doc, dialogWidth, dialogHeight, options)
    options = options or {}
    local resizeWidth = options.resizeWidth ~= false
    local resizeHeight = options.resizeHeight ~= false

    local EDGE = 10        --edge strip thickness...
    local EDGE_OUT = 7     --...of which this much overhangs the border
    local CORNER = 18      --corner square size...
    local CORNER_OUT = 12  --...likewise
    local edgeIn = EDGE - EDGE_OUT
    local cornerIn = CORNER - CORNER_OUT

    local parentPanel

    local GetDialog = function()
        return parentPanel.parent
    end

    local function ClampWidth(w)
        if w < 60 then w = 60 end
        if options.minWidth ~= nil and w < options.minWidth then w = options.minWidth end
        if options.maxWidth ~= nil and w > options.maxWidth then w = options.maxWidth end
        return w
    end

    local function ClampHeight(h)
        if h < 40 then h = 40 end
        if options.minHeight ~= nil and h < options.minHeight then h = options.minHeight end
        if options.maxHeight ~= nil and h > options.maxHeight then h = options.maxHeight end
        return h
    end

    --the window's current size: selfStyle is authoritative (construction
    --and every resize write it), renderedWidth is the fallback if a
    --caller ever styles the window with a non-numeric size.
    local function CurrentSize(dialog)
        local w = dialog.selfStyle.width
        if type(w) ~= "number" then
            w = dialog.renderedWidth
        end
        local h = dialog.selfStyle.height
        if type(h) ~= "number" then
            h = dialog.renderedHeight
        end
        return w, h
    end

    local function FinishDrag(element)
        local dialog = GetDialog()
        local beginState = element.data.beginState
        element.data.beginState = nil
        if dialog == nil or not dialog.valid or beginState == nil then
            return
        end
        local w, h = CurrentSize(dialog)
        --size deltas re-seat every handle (including this one -- its own
        --field position was never touched during the drag).
        parentPanel:FireEventTree("resize", element, {deltax = w - beginState.width, deltay = h - beginState.height})
        --a left/top-edge drag moves the window as it resizes, which counts
        --as the user placing it (see PresentDocument's anchor handling).
        --A right/bottom resize leaves it wherever its opener put it, so it
        --must NOT claim a position -- carry any earlier claim forward.
        local moved = dialog.x ~= beginState.x or dialog.y ~= beginState.y
        local prevLoc = doc:try_get("_tmp_location")
        doc._tmp_location = {
            x = dialog.x,
            y = dialog.y,
            width = w,
            height = h,
            moved = moved or (prevLoc ~= nil and prevLoc.moved == true),
            screenx = dmhub.screenDimensionsBelowTitlebar.x,
            screeny = dmhub.screenDimensionsBelowTitlebar.y,
        }
        if options.onResized ~= nil then
            options.onResized(dialog, moved)
        end
    end

    --params: x/y (initial field position), width/height (may be percent
    --strings), cursor, edges = {left/right/top/bottom} (which window
    --edges the handle drags), trackRight/trackBottom (position follows
    --that edge when the window resizes).
    local function CreateHandle(params)
        local edges = params.edges
        return gui.Panel{
            styles = {
                {
                    width = params.width,
                    height = params.height,
                    halign = "left",
                    valign = "top",
                }
            },
            x = params.x,
            y = params.y,
            floating = true,
            swallowPress = true,
            bgimage = true,
            bgcolor = "clear",
            hoverCursor = params.cursor,
            draggable = true,
            data = {
                homeX = params.x,
                homeY = params.y,
            },

            beginDrag = function(element)
                local dialog = GetDialog()
                if dialog == nil or not dialog.valid then
                    return
                end
                dialog:SetAsLastSibling()
                local w, h = CurrentSize(dialog)
                element.data.beginState = {
                    x = dialog.x,
                    y = dialog.y,
                    width = w,
                    height = h,
                    --for right/bottom edges the window origin is fixed, so
                    --absolute math holds: size = drag position + this offset.
                    grabOffsetX = w - element.data.homeX,
                    grabOffsetY = h - element.data.homeY,
                }
                if options.onResizeBegin ~= nil then
                    options.onResizeBegin(dialog)
                end
            end,

            dragging = function(element)
                local dialog = GetDialog()
                local beginState = element.data.beginState
                if dialog == nil or not dialog.valid or beginState == nil then
                    return
                end
                local w, h = CurrentSize(dialog)
                if edges.left then
                    --xdrag is measured in the window's own frame, which
                    --this drag MOVES; the shift therefore self-corrects
                    --to zero as the window follows the mouse, making the
                    --incremental update stable (and rubber-banding
                    --naturally when the width clamps).
                    local shift = element.xdrag - element.data.homeX
                    local newWidth = ClampWidth(w - shift)
                    dialog.x = dialog.x + (w - newWidth)
                    dialog.selfStyle.width = newWidth
                elseif edges.right then
                    dialog.selfStyle.width = ClampWidth(element.xdrag + beginState.grabOffsetX)
                end
                if edges.top then
                    local shift = element.ydrag - element.data.homeY
                    local newHeight = ClampHeight(h - shift)
                    dialog.y = dialog.y + (h - newHeight)
                    dialog.selfStyle.height = newHeight
                elseif edges.bottom then
                    dialog.selfStyle.height = ClampHeight(element.ydrag + beginState.grabOffsetY)
                end
                --live re-fit: a width change mid-drag lets the caller
                --compact its chrome NOW, in the same frame, rather than
                --wrapping until the drag releases.
                if options.onResizing ~= nil and dialog.selfStyle.width ~= w then
                    options.onResizing(dialog)
                end
            end,

            drag = FinishDrag,

            resize = function(element, callingElement, delta)
                if delta == nil then
                    return
                end
                if params.trackRight then
                    element.data.homeX = element.data.homeX + (delta.deltax or 0)
                    element.x = element.data.homeX
                end
                if params.trackBottom then
                    element.data.homeY = element.data.homeY + (delta.deltay or 0)
                    element.y = element.data.homeY
                end
            end,
        }
    end

    local handles = {}

    if resizeWidth and resizeHeight then
        --edge strips run between the corner squares.
        local edgeSpan = string.format("100%%-%d", cornerIn * 2)
        handles[#handles + 1] = CreateHandle{
            x = cornerIn, y = -EDGE_OUT, width = edgeSpan, height = EDGE,
            cursor = "vertical-expand", edges = {top = true},
        }
        handles[#handles + 1] = CreateHandle{
            x = cornerIn, y = dialogHeight - edgeIn, width = edgeSpan, height = EDGE,
            cursor = "vertical-expand", edges = {bottom = true}, trackBottom = true,
        }
        handles[#handles + 1] = CreateHandle{
            x = -EDGE_OUT, y = cornerIn, width = EDGE, height = edgeSpan,
            cursor = "horizontal-expand", edges = {left = true},
        }
        handles[#handles + 1] = CreateHandle{
            x = dialogWidth - edgeIn, y = cornerIn, width = EDGE, height = edgeSpan,
            cursor = "horizontal-expand", edges = {right = true}, trackRight = true,
        }
        handles[#handles + 1] = CreateHandle{
            x = -CORNER_OUT, y = -CORNER_OUT, width = CORNER, height = CORNER,
            cursor = "diagonal-expand", edges = {left = true, top = true},
        }
        handles[#handles + 1] = CreateHandle{
            x = dialogWidth - cornerIn, y = -CORNER_OUT, width = CORNER, height = CORNER,
            cursor = MirrorDiagonalCursor(), edges = {right = true, top = true}, trackRight = true,
        }
        handles[#handles + 1] = CreateHandle{
            x = -CORNER_OUT, y = dialogHeight - cornerIn, width = CORNER, height = CORNER,
            cursor = MirrorDiagonalCursor(), edges = {left = true, bottom = true}, trackBottom = true,
        }
        handles[#handles + 1] = CreateHandle{
            x = dialogWidth - cornerIn, y = dialogHeight - cornerIn, width = CORNER, height = CORNER,
            cursor = "diagonal-expand", edges = {right = true, bottom = true}, trackRight = true, trackBottom = true,
        }
    elseif resizeWidth then
        handles[#handles + 1] = CreateHandle{
            x = -EDGE_OUT, y = 0, width = EDGE, height = "100%",
            cursor = "horizontal-expand", edges = {left = true},
        }
        handles[#handles + 1] = CreateHandle{
            x = dialogWidth - edgeIn, y = 0, width = EDGE, height = "100%",
            cursor = "horizontal-expand", edges = {right = true}, trackRight = true,
        }
    elseif resizeHeight then
        handles[#handles + 1] = CreateHandle{
            x = 0, y = -EDGE_OUT, width = "100%", height = EDGE,
            cursor = "vertical-expand", edges = {top = true},
        }
        handles[#handles + 1] = CreateHandle{
            x = 0, y = dialogHeight - edgeIn, width = "100%", height = EDGE,
            cursor = "vertical-expand", edges = {bottom = true}, trackBottom = true,
        }
    end

    --the window size the handles are currently seated for. Every "resize"
    --event (ours or a caller's) reaches this panel too and keeps it current.
    local seatedWidth = dialogWidth
    local seatedHeight = dialogHeight

    parentPanel = gui.Panel{
        floating = true,
        width = "100%",
        height = "100%",
        children = handles,

        resize = function(element, callingElement, delta)
            if delta == nil then
                return
            end
            if type(seatedWidth) == "number" then
                seatedWidth = seatedWidth + (delta.deltax or 0)
            end
            if type(seatedHeight) == "number" then
                seatedHeight = seatedHeight + (delta.deltay or 0)
            end
        end,

        --FireEvent("fitSize", width, height) after setting the window's size
        --by any means other than these handles (layout restore, reshape):
        --re-seats the right/bottom handles on the new edges.
        fitSize = function(element, width, height)
            if type(width) ~= "number" or type(height) ~= "number"
                or type(seatedWidth) ~= "number" or type(seatedHeight) ~= "number" then
                return
            end
            if width ~= seatedWidth or height ~= seatedHeight then
                element:FireEventTree("resize", element, {deltax = width - seatedWidth, deltay = height - seatedHeight})
            end
        end,
    }

    return parentPanel
end

--- @param self table Holder whose _tmp_location records the dialog's placement (a document, or a scratch table).
function gui.DialogResizePanel(self, dialogWidth, dialogHeight)

    local parentPanel

    local GetDialog = function()
        return parentPanel.parent
    end

    --handle on right
    local rightHandle = gui.Panel {
        styles = {
            {
                width = 8,
                height = "100%-32",
                valign = "top",
                halign = "left",
            }
        },
        x = dialogWidth - 8,
        y = 0,
        floating = true,
        swallowPress = true,
        bgimage = true,
        bgcolor = "clear",
        hoverCursor = "horizontal-expand",
        dragBounds = { x1 = 100, y1 = -1200, x2 = 1500, y2 = -100 },
        draggable = true,
        beginDrag = function(element)
            element.data.beginPos = {
                x = element.x,
                y = element.y,
            }
        end,
        drag = function(element)
            local dialog = GetDialog()
            element.x = element.xdrag
            self._tmp_location = {
                x = dialog.x,
                y = dialog.y,
                width = dialog.selfStyle.width,
                height = dialog.selfStyle.height,
                screenx = dmhub.screenDimensionsBelowTitlebar.x,
                screeny = dmhub.screenDimensionsBelowTitlebar.y
            }
            parentPanel:FireEventTree("resize", element, {deltax = element.x - element.data.beginPos.x})
        end,
        dragging = function(element)
            local dialog = GetDialog()
            dialog.selfStyle.width = element.xdrag + 8
        end,

        resize = function(element, callingElement, delta)
            if callingElement == element then
                return
            end

            element.x = element.x + (delta.deltax or 0)
        end,
    }

    --handle on bottom
    local bottomHandle = gui.Panel {
        styles = {
            {
                width = "100%-32",
                height = 8,
                valign = "top",
                halign = "left",
            }
        },
        x = 0,
        y = dialogHeight - 8,
        floating = true,
        swallowPress = true,
        bgimage = true,
        bgcolor = "clear",
        hoverCursor = "vertical-expand",
        dragBounds = { x1 = 100, y1 = -1200, x2 = 1500, y2 = -100 },
        draggable = true,
        beginDrag = function(element)
            element.data.beginPos = {
                x = element.x,
                y = element.y,
            }
        end,
        drag = function(element)
            local dialog = GetDialog()
            element.y = element.ydrag
            self._tmp_location = {
                x = dialog.x,
                y = dialog.y,
                width = dialog.selfStyle.width,
                height = dialog.selfStyle.height,
                screenx = dmhub.screenDimensionsBelowTitlebar.x,
                screeny = dmhub.screenDimensionsBelowTitlebar.y
            }
            parentPanel:FireEventTree("resize", element, {deltay = element.y - element.data.beginPos.y})
        end,
        dragging = function(element)
            local dialog = GetDialog()
            dialog.selfStyle.height = element.ydrag + 8
        end,

        resize = function(element, callingElement, delta)
            if callingElement == element then
                return
            end

            element.y = element.y + (delta.deltay or 0)
        end,
    }

    --handle in bottom right
    local bottomRightHandle = gui.Panel {
        styles = {
            {
                width = 32,
                height = 32,
                valign = "top",
                halign = "left",
            }
        },
        x = dialogWidth - 32,
        y = dialogHeight - 32,
        floating = true,
        swallowPress = true,
        bgimage = true,
        bgcolor = "clear",
        hoverCursor = "diagonal-expand",
        dragBounds = { x1 = 100, y1 = -1200, x2 = 1500, y2 = -100 },
        draggable = true,
        beginDrag = function(element)
            element.data.beginPos = {
                x = element.x,
                y = element.y,
            }
        end,
        drag = function(element)
            local dialog = GetDialog()
            element.x = element.xdrag
            element.y = element.ydrag
            self._tmp_location = {
                x = dialog.x,
                y = dialog.y,
                width = dialog.selfStyle.width,
                height = dialog.selfStyle.height,
                screenx = dmhub.screenDimensionsBelowTitlebar.x,
                screeny = dmhub.screenDimensionsBelowTitlebar.y
            }
            parentPanel:FireEventTree("resize", element, {deltax = element.x - element.data.beginPos.x, deltay = element.y - element.data.beginPos.y})
        end,
        dragging = function(element)
            local dialog = GetDialog()
            dialog.selfStyle.width = element.xdrag + 32
            dialog.selfStyle.height = element.ydrag + 32
        end,
        resize = function(element, callingElement, delta)
            if callingElement == element then
                return
            end

            element.x = element.x + (delta.deltax or 0)
            element.y = element.y + (delta.deltay or 0)
        end,
    }

    parentPanel = gui.Panel{
        floating = true,
        width = "100%",
        height = "100%",
        rightHandle,
        bottomHandle,
        bottomRightHandle,
    }

    return parentPanel

end


--- A floating window's size: the one set on it, or as drawn (a size given
--- through style = {...} does not read back from selfStyle).
--- @param window Panel
--- @return number width, number height
function gui.WindowSize(window)
    local width, height = window.selfStyle.width, window.selfStyle.height
    if type(width) ~= "number" then
        width = window.renderedWidth
    end
    if type(height) ~= "number" then
        height = window.renderedHeight
    end
    return width, height
end

--- Where the pointer is over a panel, in its screen units (y runs up).
--- @param element Panel
--- @return number, number
local function _pointerAt(element)
    local pos = element.positionInScreenSpace
    local mouse = element.mousePoint
    return pos.x - element.renderedWidth / 2 + mouse.x * element.renderedWidth,
        pos.y - element.renderedHeight / 2 + mouse.y * element.renderedHeight
end

--Moving a floating window by dragging a bar inside it (its title bar). The
--window anchors halign left / valign top with numeric x/y, as for
--gui.WindowResizePanel. Spread the returned events into the bar's panel
--args together with draggable = true and dragMove = false: the bar itself
--stays put and the window follows the pointer (a bar the engine does not
--move gets no drag distance, so the move is worked out from the pointer).
--options:
--  keep: how much of the window always stays inside its parent, so it can
--      be grabbed back (default 120).
--  barHeight: how far down the window may go before its bar leaves the
--      parent (default 44).
--  onMoved(window): called when a move is released, to remember the place.
--- @param getWindow fun(): Panel|nil
--- @param options? {keep?: number, barHeight?: number, onMoved?: fun(window: Panel)}
--- @return table events beginDrag, dragging and drag
function gui.WindowMoveEvents(getWindow, options)
    options = options or {}
    local keep = options.keep or 120
    local barHeight = options.barHeight or 44
    --- @type {x: number, y: number, pointerX: number, pointerY: number}|nil the window and pointer when the move began
    local start = nil

    local function Follow(element)
        local window = getWindow()
        if start == nil or window == nil or not window.valid then
            return
        end
        local pointerX, pointerY = _pointerAt(element)
        local width = gui.WindowSize(window)
        local parent = window.parent
        local areaWidth = parent ~= nil and parent.renderedWidth or 1920
        local areaHeight = parent ~= nil and parent.renderedHeight or 1080
        window.x = math.floor(clamp(start.x + (pointerX - start.pointerX), keep - width, areaWidth - keep))
        --screen y runs up, the window's y runs down.
        window.y = math.floor(clamp(start.y - (pointerY - start.pointerY), 0, math.max(0, areaHeight - barHeight)))
    end

    return {
        beginDrag = function(element)
            local window = getWindow()
            if window == nil or not window.valid then
                return
            end
            local pointerX, pointerY = _pointerAt(element)
            start = { x = window.x, y = window.y, pointerX = pointerX, pointerY = pointerY }
            window:SetAsLastSibling()
        end,
        dragging = function(element)
            Follow(element)
        end,
        drag = function(element)
            Follow(element)
            start = nil
            local window = getWindow()
            if options.onMoved ~= nil and window ~= nil and window.valid then
                options.onMoved(window)
            end
        end,
    }
end

--Minimizing a floating window to a small bar parked at the bottom left of
--its parent, and restoring it to the place and size it had. The window
--anchors as for gui.WindowMoveEvents. onChange(minimized) is where the
--window hides or shows everything but its bar (and its resize handles).
--- @param getWindow fun(): Panel|nil
--- @param options {width: number, height: number, margin?: number, onChange?: fun(minimized: boolean)}
--- @return {Set: fun(on: boolean), Toggle: fun(), IsMinimized: fun(): boolean}
function gui.WindowMinimizer(getWindow, options)
    local margin = options.margin or 16
    --- @type {x: number, y: number, width: number, height: number}|nil the place to restore to, while minimized
    local restore = nil
    local result
    result = {
        Set = function(on)
            local window = getWindow()
            if on == (restore ~= nil) or window == nil or not window.valid then
                return
            end
            if on then
                local width, height = gui.WindowSize(window)
                restore = { x = window.x, y = window.y, width = width, height = height }
                local parent = window.parent
                local areaHeight = parent ~= nil and parent.renderedHeight or 1080
                window.selfStyle.width = options.width
                window.selfStyle.height = options.height
                window.x = margin
                window.y = math.max(0, areaHeight - options.height - margin)
            else
                local rect = restore --[[@as {x: number, y: number, width: number, height: number}]]
                restore = nil
                window.selfStyle.width = rect.width
                window.selfStyle.height = rect.height
                window.x = rect.x
                window.y = rect.y
            end
            if options.onChange ~= nil then
                options.onChange(on)
            end
        end,
        Toggle = function()
            result.Set(restore == nil)
        end,
        IsMinimized = function()
            return restore ~= nil
        end,
    }
    return result
end
