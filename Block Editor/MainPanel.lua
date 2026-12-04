local mod = dmhub.GetModLoading()

--[[
    The Block Editor's window and controller: BlockEditor.Open / Routes.

    The root panel is the controller (see the design notes at the top of
    BlockEditor.lua). It holds data = { state, host }, runs every change
    through BEState, and fires refreshEditorState down its tree.

    The window follows docs/block-editor/lua-preview/ability.html: a title bar
    (title, Simple / Advanced editor tabs, the host's dropdown, Paste text,
    Undo), a strip of section names, then three columns: the page (BEPage),
    the shelf (BEShelf) and the checks and card (BESidePanel).

    With no record it opens the first host's demo record (the stub ability).
    A record is read into blocks by BERecordCache from a private copy, so
    every save starts from the record as it was opened (undo after a save
    still works). Each save writes a fresh copy into the live record; the
    window then uploads it through its host's upload, while an embedded
    editor (the ability editor's Simple tab) leaves uploading to the editor
    around it.
]]

local T = UIText.T

--The two settings (ids and meaning in BlockEditor.lua). Declared here because
--their words come from BlockEditorText.lua, which loads after BlockEditor.lua.
setting{
    id = BlockEditor.SETTING_ID,
    section = "dev",
    text = T("blockeditor.setting.dev"),
    description = T("blockeditor.setting.dev_help"),
    storage = "preference",
    editor = "check",
    default = false,
}
setting{
    id = BlockEditor.SIMPLE_SETTING_ID,
    section = "General",
    description = T("blockeditor.setting.simple"),
    help = T("blockeditor.setting.simple_help"),
    storage = "preference",
    editor = "check",
    default = false,
}

--The Simple tab in Edit Ability. Registered from here so its name comes from
--the text file; the Ability Editor (an earlier mod) draws whatever views exist.
local abilityEditor = rawget(_G, "AbilityEditor")
if abilityEditor ~= nil and abilityEditor.RegisterView ~= nil then
    abilityEditor.RegisterView{
        id = "blockeditor",
        label = T("blockeditor.tab.simple"),
        labelFor = function(record)
            return BlockEditor.HasUnsaved(record) and T("blockeditor.tab.simple_unsaved") or T("blockeditor.tab.simple")
        end,
        tooltip = T("blockeditor.tab.simple_tooltip"),
        available = function(record)
            return not mod.unloaded and BlockEditor.CanOpen(record)
        end,
        create = function(record, options)
            return BlockEditor.CreatePanel(record, { embedded = true, changed = options.changed, showAdvanced = options.showAdvanced, owner = options.owner, kindChanged = options.kindChanged })
        end,
    }
end

--the "Save your changes?" prompt (defined below CanOpen) and the open editors.
--- @type fun(controller: Panel, proceed: fun())
local _askToSave
--- @type table<Panel, {state: BEState, record: table|nil}>
local g_open

local _fireControllerEvent = BlockEditor._fireControllerEvent
local _getState = BlockEditor._getState

--The event the controller fires for cheap updates (button states) that must
--not redraw blocks: after an upload, for one.
local STATUS_EVENT = "refreshEditorStatus"

--- The host the developer window opens when it is given no record: the
--- first that declares a demo record (the stub ability host).
--- @return BlockHost|nil
local function _demoDecl()
    for _, host in ipairs(Block.All("host")) do
        --- @cast host BlockHost
        if host.demo ~= nil then
            return host
        end
    end
    return nil
end

--- Copies a saved record into the live one in place, so everything that
--- holds the live record (its class row, an open editor) sees the change.
--- A part of the same type is written into in place too (a trigger's inner
--- ability), so an editor holding that part, such as the Advanced tab, keeps
--- the object the record holds. Values are copied, so later edits never share
--- tables with the editor.
--- @type fun(live: table, saved: table)
local _writeInto
_writeInto = function(live, saved)
    local stale = {}
    for key, _ in pairs(live) do
        if type(key) ~= "string" or not string.starts_with(key, "_tmp_") then
            if rawget(saved, key) == nil then
                stale[#stale + 1] = key
            end
        end
    end
    for _, key in ipairs(stale) do
        live[key] = nil
    end
    for key, value in pairs(saved) do
        if type(key) ~= "string" or not string.starts_with(key, "_tmp_") then
            local current = rawget(live, key)
            if type(value) == "table" and type(current) == "table" and getmetatable(current) == getmetatable(value) then
                _writeInto(current, value)
            else
                live[key] = DeepCopy(value)
            end
        end
    end
end

--- The host an editor saves through. Its records are tracked by model id;
--- the demo (no record) has nothing to save and only logs.
--- @param decl BlockHost
--- @param options {embedded?: boolean, inPlace?: boolean, changed?: fun(record: table), switch?: table, kindChanged?: fun(container: table)}
--- @return BlockEditorHost
local function _recordHost(decl, options)
    --- @type table<string, table> the live record of each model, by model id
    local live = {}
    --- @type table<string, table> a copy of each record as this editor last saw or wrote it, to tell
    --- someone else's change from the echo of our own upload
    local known = {}
    return {
        id = decl.id,
        decl = decl,
        immediate = options.embedded == true or options.inPlace == true,
        canWrite = function()
            return true
        end,
        track = function(model, record)
            live[model.id] = record
            known[model.id] = DeepCopy(record)
        end,
        --- The record's current version when someone else has changed it
        --- since this editor last saw or wrote it; nil when it is unchanged
        --- or the host cannot look it up.
        --- @param id string
        --- @return table|nil
        changedElsewhere = function(id)
            local record = live[id]
            if record == nil or known[id] == nil or decl.locate == nil then
                return nil
            end
            local ok, current = pcall(decl.locate, record)
            if not ok or current == nil or dmhub.DeepEqual(current, known[id]) then
                return nil
            end
            return current
        end,
        --- The live record when something else changed it in place since this
        --- editor last saw or wrote it (another editor on the same record): Save
        --- checks this first, since held edits wait longer. Nil when unchanged.
        --- @param id string
        --- @return table|nil
        changedInPlace = function(id)
            local record = live[id]
            if record == nil or known[id] == nil or dmhub.DeepEqual(record, known[id]) then
                return nil
            end
            return record
        end,
        --- Takes a newer version as the record this editor saves into.
        --- @param id string
        --- @param current table
        adopt = function(id, current)
            live[id] = current
            known[id] = DeepCopy(current)
        end,
        upload = function(source, model)
            local record = live[model.id]
            if source == nil or record == nil then
                dmhub.Debug(string.format("BLOCKEDITOR:: demo '%s' has %d blocks (nothing to save)", model.name, #model.blocks))
                return true
            end
            --a card that is wanted but cannot be added refuses the whole Save before
            --anything changes, so the edit stays unsaved and shows as a check.
            local partnerSpec = decl.partner
            if partnerSpec ~= nil and partnerSpec.canCreate ~= nil
                and BERecordCache.WantsPartner(model, decl)
                and BERecordCache.FindPartner(record, decl) == nil then
                local reason = partnerSpec.canCreate(record)
                if reason ~= nil then
                    error(reason)
                end
            end
            local saved = BERecordCache.Save(model, source, decl)
            local sw = options.switch
            local kindSwitch = Block.KindSwitch()
            local kindSaved = false
            if sw ~= nil and kindSwitch ~= nil then
                --a switched copy: put the saved record back in its container and write that.
                local full = kindSwitch.wrap(DeepCopy(sw.base), saved, sw.kind)
                _writeInto(record, full)
                sw.base = DeepCopy(full)
                if sw.kind ~= sw.startKind then
                    if kindSwitch.afterSave ~= nil then
                        pcall(kindSwitch.afterSave, record, sw.startKind, sw.kind, sw.stash, sw.start)
                    end
                    sw.startKind = sw.kind
                    kindSaved = true
                end
            else
                _writeInto(record, saved)
            end
            known[model.id] = DeepCopy(record)
            --the opener reopens on the new kind (the dialog, the modifier's form): after this save returns.
            local kindChanged = options.kindChanged
            if kindSaved and kindChanged ~= nil then
                dmhub.Schedule(0.05, function()
                    if mod.unloaded then
                        return
                    end
                    kindChanged(record)
                end)
            end
            --the partner record beside it (a trigger's card): written, added or taken away.
            local spec = decl.partner
            if spec ~= nil then
                local live = BERecordCache.FindPartner(record, decl)
                local wanted = BERecordCache.WantsPartner(model, decl)
                local added = false
                if wanted and live == nil and spec.create ~= nil then
                    live = spec.create(record)
                    added = live ~= nil
                elseif not wanted and live ~= nil and spec.remove ~= nil then
                    spec.remove(record, live)
                    live = nil
                end
                if live ~= nil then
                    local base = (not added and model.partnerSource ~= nil) and model.partnerSource or DeepCopy(live)
                    _writeInto(live, BERecordCache.SavePartner(model, base, decl, added))
                end
            end
            if options.embedded or options.inPlace then
                --a changed kind is uploaded now, so sheets and the action bar follow at once;
                --where it cannot be (a monster), the editor around still uploads it later.
                if kindSaved and decl.upload ~= nil then
                    local ok, err = pcall(decl.upload, record)
                    if not ok then
                        dmhub.Debug(string.format("BLOCKEDITOR:: kind change not uploaded yet: %s", tostring(err)))
                    end
                end
                --the editor around (or behind) this one uploads the record.
                if options.changed ~= nil then
                    options.changed(record)
                end
                return true
            end
            if decl.upload == nil then
                error("records of this kind cannot be saved from the Block Editor yet")
            end
            return decl.upload(record) ~= false
        end,
    }
end

--- A model for a record its host cannot read into blocks (it declares no
--- fields): its id and name, and no blocks.
--- @param record table
--- @return BERecordModel
local function _emptyModel(record)
    local id, name = nil, nil
    --a game-typed record raises on a field it does not have.
    pcall(function() id = record.guid end)
    pcall(function() name = record.name end)
    return {
        id = type(id) == "string" and id or "record",
        name = type(name) == "string" and name or "",
        values = {},
        blocks = {},
    }
end

--The editor window on its own (the developer command): its size when first
--opened, the smallest it can be resized to, and its size while minimized.
local WINDOW = {
    MIN_WIDTH = 1000,
    MIN_HEIGHT = 600,
    MARGIN = 16,
    MINIMIZED_WIDTH = 460,
    MINIMIZED_HEIGHT = 64,
}

--Where the window was last left this session, so the next opens there.
--gui.WindowResizePanel reads and writes _tmp_location here.
local g_windowPlacement = {
    try_get = function(self, key)
        return rawget(self, key)
    end,
}

--- Remembers where the window was moved to (not while it is minimized).
--- @param window Panel
function BlockEditor._saveWindowPlacement(window)
    local w, h = gui.WindowSize(window)
    if h < WINDOW.MIN_HEIGHT then
        return
    end
    g_windowPlacement._tmp_location = { x = window.x, y = window.y, width = w, height = h, moved = true }
end

--- Where a new window opens: the last one's place and size, kept on screen,
--- or centred at the editor's own size.
--- @return {x: number, y: number, width: number, height: number}
local function _windowRect()
    local SIZES = BEStyles.SIZES
    local root = gamehud ~= nil and gamehud.parentPanel or nil
    local areaWidth, areaHeight = 1920, 1080
    if root ~= nil and root.valid then
        areaWidth, areaHeight = root.renderedWidth, root.renderedHeight
    end
    local loc = g_windowPlacement:try_get("_tmp_location")
    local width = math.floor(clamp(loc ~= nil and loc.width or SIZES.EDITOR_WIDTH, WINDOW.MIN_WIDTH, math.max(WINDOW.MIN_WIDTH, areaWidth - 2 * WINDOW.MARGIN)))
    local height = math.floor(clamp(loc ~= nil and loc.height or SIZES.EDITOR_HEIGHT, WINDOW.MIN_HEIGHT, math.max(WINDOW.MIN_HEIGHT, areaHeight - 2 * WINDOW.MARGIN)))
    if loc ~= nil and loc.x ~= nil and loc.y ~= nil then
        return {
            x = math.floor(clamp(loc.x, 0, math.max(0, areaWidth - width))),
            y = math.floor(clamp(loc.y, 0, math.max(0, areaHeight - height))),
            width = width,
            height = height,
        }
    end
    return { x = math.floor((areaWidth - width) / 2), y = math.floor((areaHeight - height) / 2), width = width, height = height }
end

--- Undo, Redo, the save mark and Save: in the editor's own bar, or in the title bar
--- of the window around it (the ability dialog), where they cannot find the editor
--- by its panels, so they are given it.
--- @param fire fun(element: Panel, eventName: string) sends an event to the editor
--- @param getState fun(element: Panel): BEState|nil the editor's state
--- @param writesOnly boolean Save only writes into the record (the mark says "Applied")
--- @return Panel[]
local function _editTools(fire, getState, writesOnly)
    local tools = {}
    tools[#tools + 1] = gui.Button{
        classes = {"sizeS"},
        width = "auto",
        hpad = 12,
        valign = "center",
        rmargin = 4,
        text = T("blockeditor.undo"),
        click = function(element)
            fire(element, "editorUndo")
        end,
        linger = function(element)
            local state = getState(element)
            local change = state ~= nil and state:UndoDescription() or nil
            if change ~= nil then
                gui.Tooltip(T("blockeditor.undo_tooltip", { change = change }))(element)
            else
                gui.Tooltip(T("blockeditor.undo_nothing"))(element)
            end
        end,
        [STATUS_EVENT] = function(element, state)
            --- @cast state BEState
            element:SetClass("disabled", not state:CanUndo())
        end,
    }
    tools[#tools + 1] = gui.Button{
        classes = {"sizeS"},
        width = "auto",
        hpad = 12,
        valign = "center",
        rmargin = 12,
        text = T("blockeditor.redo"),
        click = function(element)
            fire(element, "editorRedo")
        end,
        linger = function(element)
            local state = getState(element)
            local change = state ~= nil and state:RedoDescription() or nil
            if change ~= nil then
                gui.Tooltip(T("blockeditor.redo_tooltip", { change = change }))(element)
            else
                gui.Tooltip(T("blockeditor.redo_nothing"))(element)
            end
        end,
        [STATUS_EVENT] = function(element, state)
            --- @cast state BEState
            element:SetClass("disabled", not state:CanRedo())
        end,
    }
    --Save and its mark: "Unsaved changes" while anything is unsaved; "Saved" after a
    --save ("Applied" where Save only writes into the record and the editor around it uploads).
    tools[#tools + 1] = gui.Label{
        classes = {"beSaveMark"},
        text = "",
        interactable = false,
        [STATUS_EVENT] = function(element, state)
            --- @cast state BEState
            local unsaved = state:HasUnsaved()
            element:SetClass("beUnsaved", unsaved)
            if unsaved then
                element.text = T("blockeditor.save.unsaved")
            elseif (state.saves or 0) > 0 then
                element.text = T(writesOnly and "blockeditor.save.applied" or "blockeditor.save.saved")
            else
                element.text = ""
            end
        end,
    }
    tools[#tools + 1] = gui.Button{
        classes = {"sizeS", "beSaveButton"},
        width = "auto",
        hpad = 14,
        valign = "center",
        rmargin = 12,
        text = T("blockeditor.save"),
        click = function(element)
            fire(element, "editorSave")
        end,
        linger = function(element)
            gui.Tooltip(T(writesOnly and "blockeditor.save.tooltip_applied" or "blockeditor.save.tooltip"))(element)
        end,
        [STATUS_EVENT] = function(element, state)
            --- @cast state BEState
            local unsaved = state:HasUnsaved()
            element:SetClass("beSaveUnsaved", unsaved)
            element:SetClass("disabled", not unsaved)
        end,
    }
    return tools
end

--- The title bar: the title, the Simple / Advanced editor tabs, then on the
--- right the host's dropdown, Undo, Redo, Save and Close.
--- @param decl BlockHost
--- @param embedded boolean inside another editor: no title, tabs or Close (that editor has its own)
--- @return Panel
local function _titleBar(decl, embedded, writesOnly)
    local tools = {}
    local toolbar = decl.toolbar
    if toolbar ~= nil then
        tools[#tools + 1] = gui.Label{
            classes = {"beToolLabel"},
            text = toolbar.label,
            interactable = false,
        }
        tools[#tools + 1] = gui.Dropdown{
            classes = {"sizeS"},
            width = 140,
            valign = "center",
            rmargin = 8,
            options = toolbar.options,
            idChosen = toolbar.options[1].id,
            change = function(element)
                local value = element.idChosen
                for _, option in ipairs(toolbar.options) do
                    if option.id == value then
                        _fireControllerEvent(element, "editorChange", T("blockeditor.change.set", { what = option.text }), function(state)
                            --- @cast state BEState
                            local model = state:Model()
                            if model ~= nil then
                                model.values = model.values or {}
                                model.values[toolbar.field] = value
                            end
                        end)
                    end
                end
            end,
            [BlockEditor.REFRESH_EVENT] = function(element, state)
                --- @cast state BEState
                local model = state:Model()
                local value = model ~= nil and (model.values or {})[toolbar.field] or nil
                if value ~= nil and element.idChosen ~= value then
                    element.idChosen = value
                end
            end,
        }
    end
    for _, tool in ipairs(_editTools(_fireControllerEvent, _getState, writesOnly)) do
        tools[#tools + 1] = tool
    end
    if not embedded then
        tools[#tools + 1] = gui.Panel{
            classes = {"beMinimize"},
            press = function(element)
                _fireControllerEvent(element, "editorMinimize")
            end,
            linger = function(element)
                gui.Tooltip(T(element:HasClass("beMinimized") and "blockeditor.restore" or "blockeditor.minimize"))(element)
            end,
        }
        tools[#tools + 1] = gui.Button{
            classes = {"closeButton", "sizeS"},
            valign = "center",
            click = function(element)
                _fireControllerEvent(element, "editorClose")
            end,
        }
    end

    if embedded then
        return gui.Panel{
            classes = {"beEditorTitleBar", "beEmbeddedBar"},
            gui.Panel{
                width = "auto",
                height = "auto",
                flow = "horizontal",
                halign = "right",
                valign = "center",
                children = tools,
            },
        }
    end

    --the window on its own moves by dragging its title bar (the bar's parent is the window).
    --- @type Panel
    local bar
    local barArgs = {
        classes = {"beEditorTitleBar"},
        draggable = true,
        dragMove = false,
        gui.Label{
            classes = {"beEditorTitle"},
            text = decl.title or T("blockeditor.title", { name = "" }),
            interactable = false,
        },
        gui.Panel{
            classes = {"tabBar"},
            halign = "left",
            valign = "bottom",
            gui.Label{
                classes = {"tab", "selected"},
                text = T("blockeditor.tab.simple"),
            },
            gui.Label{
                classes = {"tab"},
                --wide enough for the name on one line.
                width = 190,
                text = T("blockeditor.tab.advanced"),
                linger = function(element)
                    gui.Tooltip(T("blockeditor.tab.advanced_tooltip"))(element)
                end,
            },
        },
        gui.Panel{
            width = "auto",
            height = "auto",
            flow = "horizontal",
            halign = "right",
            valign = "bottom",
            bmargin = 8,
            children = tools,
        },
    }
    for name, handler in pairs(gui.WindowMoveEvents(function() return bar ~= nil and bar.parent or nil end, { onMoved = BlockEditor._saveWindowPlacement })) do
        barArgs[name] = handler
    end
    bar = gui.Panel(barArgs)
    return bar
end

--- The line under the title bar that says when someone else changed the
--- record: a note that fades after a few seconds, or, when this editor has
--- changes of its own still to save, a choice between theirs and ours.
--- @return Panel
local function _noticeBar()
    --- @type Panel
    local bar
    bar = gui.Panel{
        classes = {"beNotice", "collapsed"},
        data = { recordId = nil, serial = 0 },
        gui.Label{
            classes = {"beNoticeText"},
            text = "",
            interactable = false,
        },
        gui.Button{
            classes = {"sizeS", "beNoticeChoice"},
            width = "auto",
            hpad = 12,
            text = T("blockeditor.notice.reload_theirs"),
            click = function(element)
                _fireControllerEvent(element, "editorReloadTheirs", bar.data.recordId)
            end,
        },
        gui.Button{
            classes = {"sizeS", "beNoticeChoice"},
            width = "auto",
            hpad = 12,
            text = T("blockeditor.notice.keep_mine"),
            click = function(element)
                _fireControllerEvent(element, "editorKeepMine", bar.data.recordId)
            end,
        },
        --- @param kind string|nil "updated", "conflict", "closing" (a close waiting on a conflict), or nil to hide
        --- @param recordId string|nil
        --- @param name string|nil the record's name
        editorNotice = function(element, kind, recordId, name)
            element.data.serial = element.data.serial + 1
            element.data.recordId = recordId
            element:SetClass("collapsed", kind == nil)
            if kind == nil then
                return
            end
            local choosing = kind == "conflict" or kind == "closing"
            if kind == "conflict" then
                element.children[1].text = T("blockeditor.notice.conflict", { name = name or "" })
            elseif kind == "closing" then
                element.children[1].text = T("blockeditor.notice.close_conflict", { name = name or "" })
            else
                element.children[1].text = T("blockeditor.notice.updated", { name = name or "" })
            end
            for _, child in ipairs(element.children) do
                if child:HasClass("beNoticeChoice") then
                    child:SetClass("collapsed", not choosing)
                end
            end
            if kind == "updated" then
                --the note goes by itself, unless a newer one replaced it.
                local serial = element.data.serial
                dmhub.Schedule(BlockEditor.NOTICE_SECONDS, function()
                    if mod.unloaded or not element.valid or element.data.serial ~= serial then
                        return
                    end
                    element:FireEvent("editorNotice", nil)
                end)
            end
        end,
    }
    return bar
end

--- The strip of section names. A click marks the section and scrolls the page to it.
--- @param decl BlockHost
--- @return Panel
local function _sectionStrip(decl)
    local children = {}
    for i, section in ipairs(decl.sections or {}) do
        local rowChildren = {
            gui.Label{ classes = {"beNavText"}, text = section.title, interactable = false },
        }
        if section.stack ~= nil then
            local field = section.stack
            rowChildren[#rowChildren + 1] = gui.Label{
                classes = {"beCount"},
                text = "",
                interactable = false,
                [BlockEditor.REFRESH_EVENT] = function(element, state)
                    --- @cast state BEState
                    local model = state:Model()
                    local count = model ~= nil and #(model[field] or {}) or 0
                    element.text = count == 1 and T("blockeditor.count.one_step") or T("blockeditor.count.steps", { count = count })
                end,
            }
        end
        local when = section.when
        children[#children + 1] = gui.Panel{
            classes = {"beNavRow", cond(i == 1, "selected")},
            data = { section = section.id },
            children = rowChildren,
            --a section shown only for some records leaves the strip with it.
            [BlockEditor.REFRESH_EVENT] = when ~= nil and function(element, state)
                --- @cast state BEState
                local model = state:Model()
                local ok, shown = pcall(when, model ~= nil and model.values or {})
                element:SetClass("collapsed", ok and shown == false)
            end or nil,
            press = function(element)
                element.parent:FireEventTree("selectSection", element.data.section)
                local controller = BlockEditor._getController(element)
                local detail = controller ~= nil and controller:Get(BEPage.DETAIL_ID) or nil
                if detail ~= nil then
                    BEPage.ScrollTo(detail, element.data.section)
                end
            end,
            selectSection = function(element, sectionId)
                element:SetClass("selected", element.data.section == sectionId)
            end,
        }
    end
    return gui.Panel{
        classes = {"beStrip"},
        children = children,
        --the mark follows scrolling: the section whose header is last at or above
        --the page's top edge (the first section while nothing has scrolled past).
        thinkTime = 0.25,
        think = function(element)
            local controller = BlockEditor._getController(element)
            local detail = controller ~= nil and controller:Get(BEPage.DETAIL_ID) or nil
            if detail == nil or not detail.valid then
                return
            end
            local viewTop = detail.positionInScreenSpace.y + detail.renderedHeight / 2
            local current = nil
            for _, child in ipairs(detail.children) do
                local sectionId = child.data ~= nil and child.data.sectionId or nil
                if sectionId ~= nil and child.valid then
                    local top = child.positionInScreenSpace.y + child.renderedHeight / 2
                    if current == nil or top >= viewTop - 20 then
                        current = sectionId
                    end
                end
            end
            if current ~= nil and current ~= element.data.current then
                element.data.current = current
                element:FireEventTree("selectSection", current)
            end
        end,
        data = { current = nil },
    }
end

--- The records someone else changed since this editor last saw or wrote them.
--- @param host BlockEditorHost
--- @param state BEState
--- @return table<string, table> current version by record id
local function _changesElsewhere(host, state)
    local result = {}
    if host.changedElsewhere == nil then
        return result
    end
    for id, _ in pairs(state.models) do
        local current = host.changedElsewhere(id)
        if current ~= nil then
            result[id] = current
        end
    end
    return result
end

--- Reads a newer version of a record into the editor in place of the old one.
--- @param state BEState
--- @param host BlockEditorHost
--- @param decl BlockHost
--- @param id string
--- @param current table
local function _reloadRecord(state, host, decl, id, current)
    local source = DeepCopy(current)
    local model = BERecordCache.Open(source, decl, BERecordCache.FindPartner(current, decl))
    model.savesUnchanged = BERecordCache.SavesUnchanged(model, source, decl)
    state:ReplaceRecord(model, source)
    host.adopt(id, current)
end

--- The editors open now, with what each edits (weak keys: a closed one goes).
--- @type table<Panel, {state: BEState, record: table|nil}>
g_open = setmetatable({}, { __mode = "k" })

--- Whether an open Simple editor on this record has unsaved changes (the
--- Simple tab's label says so).
--- @param record table
--- @return boolean
function BlockEditor.HasUnsaved(record)
    for panel, entry in pairs(g_open) do
        if panel.valid and entry.record == record and entry.state:HasUnsaved() then
            return true
        end
    end
    return false
end

--- Asks "Save your changes?" before a close: Save, Discard Simple editor
--- changes, or Keep editing (Escape). Enter saves.
--- @param controller Panel the editor's controller
--- @param proceed fun() closes (or switches) once the author has saved or discarded
_askToSave = function(controller, proceed)
    local dialog = nil
    local function Save()
        controller:FireEvent("editorSave", proceed)
    end
    dialog = gamehud:ModalDialog{
        title = T("blockeditor.ask.title"),
        width = 620,
        height = 240,
        flow = "vertical",
        buttonsHalign = "center",
        inputEvents = {"enter"},
        enter = function()
            if dialog ~= nil then
                dialog:FireEvent("close")
            end
            Save()
        end,
        buttons = {
            { text = T("blockeditor.ask.save"), click = Save },
            {
                text = T("blockeditor.ask.discard"),
                click = function()
                    local state = controller.valid and controller.data.state or nil
                    if state ~= nil then
                        state:Discard()
                    end
                    proceed()
                end,
            },
            { text = T("blockeditor.ask.keep"), escapeActivates = true },
        },
        children = {
            gui.Label{
                width = 560,
                height = "auto",
                halign = "center",
                valign = "center",
                textAlignment = "center",
                text = T("blockeditor.ask.body"),
            },
        },
    }
end

--- Whether the Block Editor can open this record as blocks: a registered
--- host reads it, and the Simple editor setting (or the developer one) is on.
--- @param record table|nil
--- @return boolean
function BlockEditor.CanOpen(record)
    if record == nil or not BlockEditor.SimpleEnabled() then
        return false
    end
    Block.Gather()
    local decl = Block.FindHost(record)
    return decl ~= nil and decl.fields ~= nil
end

--- Builds the editor for a record: its root panel is the controller. With no
--- record (the developer command) it opens the stub ability host's demo.
--- The record is read from a copy; every save writes into the record itself.
--- @param record? table the record to edit (class, feature, ability, ...)
--- @param options? {embedded?: boolean, inPlace?: boolean, changed?: fun(record: table), showAdvanced?: fun(), owner?: table, kindChanged?: fun(container: table), switch?: table} embedded: a panel inside another editor, which uploads the record itself; inPlace: a window that writes into the record and leaves uploading to the editor that opened it; changed: called after each write into the record; showAdvanced: switches that editor to its Advanced tab; owner: the container the record sits in (an ability's modifier), for the kind switch; kindChanged: called after a Save that changed the record's kind, with the live container; switch: set by the kind switch itself (the converted copy and the live container it saves into)
--- @return Panel|nil controller the editor's root panel
function BlockEditor.CreatePanel(record, options)
    options = options or {}
    local embedded = options.embedded == true
    --read every registry afresh, so blocks from mods loaded later are included.
    Block.Gather()

    local decl = nil
    local model = nil
    --- @type table|nil the private copy the model is read from and saved against
    local source = nil
    if record ~= nil then
        decl = Block.FindHost(record)
        if decl ~= nil and decl.fields ~= nil then
            source = DeepCopy(record)
            model = BERecordCache.Open(source, decl, BERecordCache.FindPartner(record, decl))
            model.savesUnchanged = BERecordCache.SavesUnchanged(model, source, decl)
            --a record just switched to this kind: the game system adjusts it (a new trigger's card).
            local kindSwitch = Block.KindSwitch()
            if options.switch ~= nil and kindSwitch ~= nil and kindSwitch.afterOpen ~= nil then
                pcall(kindSwitch.afterOpen, model, options.switch.kind)
            end
        else
            model = _emptyModel(record)
        end
    else
        decl = _demoDecl()
        if decl ~= nil and decl.demo ~= nil then
            model = DeepCopy(decl.demo)
        end
    end
    if decl == nil or model == nil then
        dmhub.Log("The Block Editor has no host for this record yet.")
        return nil
    end
    --- @cast model BERecordModel

    local host = _recordHost(decl, options)
    --- @type table<string, table> per record, the other version the author has not yet chosen about
    local conflicts = {}
    local state = BEState.CreateNew(host)
    state:AddRecord(model, source)
    if record ~= nil and source ~= nil then
        --a switched copy saves into the live container it stands for.
        host.track(model, options.switch ~= nil and options.switch.live or record)
    end
    --switching to this kind is itself a change, unsaved until Save.
    if options.switch ~= nil and (options.switch.kind ~= options.switch.startKind or options.switch.unsaved) then
        state.dirty[model.id] = dmhub.Time()
    end

    --- The kind switch, when the game system has one and this record can use it.
    --- @type {live: table, kind: string, startKind: string, stash: table, start: table}|nil
    local switchInfo = nil
    local switchSpec = nil
    local kindSwitch = Block.KindSwitch()
    if kindSwitch ~= nil and record ~= nil and source ~= nil then
        local sw = options.switch
        local container = sw ~= nil and sw.live or kindSwitch.ownerOf(record, options.owner)
        local kind = sw ~= nil and sw.kind or (container ~= nil and kindSwitch.kindOf(container) or nil)
        local options_ = {}
        for _, entry in ipairs(kindSwitch.kinds) do
            options_[#options_ + 1] = { id = entry.id, text = entry.text }
        end
        if container ~= nil and kind ~= nil then
            switchInfo = {
                live = container,
                kind = kind,
                startKind = sw ~= nil and sw.startKind or kind,
                stash = sw ~= nil and sw.stash or {},
                start = sw ~= nil and sw.start or DeepCopy(container),
            }
            local info = switchInfo
            switchSpec = {
                label = kindSwitch.label,
                hint = kindSwitch.hint,
                options = options_,
                current = kind,
                onPick = function(element, id)
                    _fireControllerEvent(element, "editorSwitchKind", id)
                end,
                notes = kindSwitch.notes ~= nil and function(st)
                    return kindSwitch.notes(info.startKind, info.kind, st:Model() or {}, info.live, info.start)
                end or nil,
            }
        elseif kindSwitch.disabledReason ~= nil then
            local ok, reason = pcall(kindSwitch.disabledReason, record)
            if ok and type(reason) == "string" then
                switchSpec = { label = kindSwitch.label, options = options_, current = options_[1].id, disabled = reason, onPick = function() end }
            end
        end
    end

    local SIZES = BEStyles.SIZES
    --- @type table|nil the theme subscription, dropped when the window closes
    local themeSub = nil

    --- @type Panel
    local controller
    --- @type Panel the editor's own bar (hidden when the window around takes its buttons)
    local titleBar = _titleBar(decl, embedded, embedded or options.inPlace == true)

    --The window on its own floats over the game, where it can be moved,
    --resized and minimized; it opens where the last one was left.
    local window = nil
    if not embedded then
        window = _windowRect()
    end
    local minimizer = nil
    --- @type Panel[] the panels minimizing hid, shown again on restore
    local hiddenByMinimize = {}
    if not embedded then
        minimizer = gui.WindowMinimizer(function() return controller end, {
            width = WINDOW.MINIMIZED_WIDTH,
            height = WINDOW.MINIMIZED_HEIGHT,
            --everything but the title, its minimize and close buttons hides;
            --restoring shows only what minimizing hid (the notice bar stays as it was).
            onChange = function(on)
                --minimized, the title names the ability, so several minimized windows can be told apart.
                local titleLabel = controller.children[1].children[1]
                local model = state:Model()
                --the name as typed in the editor, else as it was opened.
                local name = model ~= nil and tostring((model.values or {}).name or model.name or "") or ""
                if on and name ~= "" and state:HasUnsaved() then
                    name = T("blockeditor.title_unsaved", { name = name })
                end
                titleLabel.text = (on and name ~= "") and name or (decl.title or T("blockeditor.title", { name = "" }))
                if not on then
                    for _, panel in ipairs(hiddenByMinimize) do
                        if panel.valid then
                            panel:SetClass("collapsed", false)
                        end
                    end
                    hiddenByMinimize = {}
                end
                local function Hide(panel)
                    if on and not panel:HasClass("collapsed") then
                        panel:SetClass("collapsed", true)
                        hiddenByMinimize[#hiddenByMinimize + 1] = panel
                    end
                end
                for i, child in ipairs(controller.children) do
                    if i > 1 then
                        Hide(child)
                    end
                end
                for _, child in ipairs(controller.children[1].children) do
                    if child:HasClass("tabBar") then
                        Hide(child)
                    end
                    for _, tool in ipairs(child.children) do
                        if tool:HasClass("beMinimize") then
                            tool:SetClass("beMinimized", on)
                        elseif not tool:HasClass("closeButton") then
                            Hide(tool)
                        end
                    end
                end
            end,
        })
    end

    controller = gui.Panel{
        classes = {cond(embedded, "beEmbedded", "beWindow"), BlockEditor.CONTROLLER_CLASS},
        styles = ThemeEngine.MergeStyles(BEStyles.GetStyles()),
        width = window ~= nil and window.width or "100%",
        height = window ~= nil and window.height or "100%",
        --a window is placed by x/y from the top left, as gui.WindowResizePanel needs.
        halign = window ~= nil and "left" or "center",
        valign = window ~= nil and "top" or "center",
        x = window ~= nil and window.x or nil,
        y = window ~= nil and window.y or nil,
        floating = window ~= nil or nil,

        data = {
            state = state,
            host = host,
            --For the ability dialog's title bar (AbilityEditor.lua's header): Undo, Redo
            --and Save, told this editor directly; its own bar then goes. They follow the
            --editor's state by checking it a few times a second.
            headerTools = embedded and function()
                titleBar:SetClass("collapsed", true)
                local tools = _editTools(function(element, eventName)
                    if controller ~= nil and controller.valid then
                        controller:FireEvent(eventName)
                    end
                end, function(element)
                    return state
                end, true)
                return gui.Panel{
                    width = "auto",
                    height = "100%",
                    flow = "horizontal",
                    valign = "center",
                    styles = ThemeEngine.MergeStyles(BEStyles.GetStyles()),
                    thinkTime = 0.2,
                    think = function(element)
                        if mod.unloaded or controller == nil or not controller.valid then
                            return
                        end
                        element:FireEventTree(STATUS_EVENT, state)
                    end,
                    children = tools,
                }
            end or nil,
            --switches the editor around this one to the Advanced editor (a grey block's button); nil in the window.
            showAdvanced = options ~= nil and options.showAdvanced or nil,
        },

        --inside another editor, Escape belongs to that editor's dialog.
        captureEscape = not embedded,
        escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
        escape = function(element)
            --Escape while typing over a word cancels that edit, not the window.
            if BESlots.CancelEdit() then
                return
            end
            element:FireEvent("editorClose")
        end,

        --Ctrl+Z / Ctrl+Y while the editor is open, as the initiative bar's
        --Turn History takes them (MCDMInitiativeBar.lua, CreateUndoListener); Ctrl+S saves.
        inputEvents = {"undo", "redo", "save"},
        undo = function(element)
            element:FireEvent("editorUndo")
        end,
        save = function(element)
            element:FireEvent("editorSave")
        end,
        redo = function(element)
            element:FireEvent("editorRedo")
        end,

        create = function(element)
            themeSub = ThemeEngine.OnThemeChanged(mod, function()
                if element.valid then
                    element.styles = ThemeEngine.MergeStyles(BEStyles.GetStyles())
                end
            end)
            element:FireEvent("editorRefresh")
        end,

        destroy = function(element)
            --a close that could not ask (the editor around it closing, a reload)
            --keeps the edits: they are written, unless the author chose Discard.
            --A record held for a conflict is not written: their version stays.
            g_open[element] = nil
            if not state.discarded then
                state:UploadDirty(true)
            end
            element.inputEvents = nil
            if themeSub ~= nil then
                themeSub:Deregister()
                themeSub = nil
            end
        end,

        --- One author action, as one undo step.
        --- @param description string shown on the Undo button
        --- @param fn fun(state: BEState) changes the models
        --- @param recordIds? string[] the records it touches; the one shown when absent
        editorChange = function(element, description, fn, recordIds)
            if not host.canWrite() then
                return
            end
            local changed = state:Change(description, fn, recordIds)
            if changed ~= nil then
                element:FireEvent("editorRefresh", changed)
            end
        end,

        editorUndo = function(element)
            local changed = state:Undo()
            if changed ~= nil then
                element:FireEvent("editorRefresh", changed)
            end
        end,

        editorRedo = function(element)
            local changed = state:Redo()
            if changed ~= nil then
                element:FireEvent("editorRefresh", changed)
            end
        end,

        --- Redraws after a change and starts the upload timer if needed.
        --- @param changedIds? string[] the records that changed; everything when absent
        editorRefresh = function(element, changedIds)
            --nothing is written here: the author saves (ledger 2026-11-30).
            element:FireEventTree(BlockEditor.REFRESH_EVENT, state, changedIds)
            element:FireEventTree(STATUS_EVENT, state)
        end,

        --- Writes what is unsaved (the Save button, Ctrl+S). If another editor
        --- changed a record in place meanwhile, it asks whose to keep instead.
        --- @param after? fun() called once the save is done
        editorSave = function(element, after)
            if host.changedInPlace ~= nil then
                for id, _ in pairs(state.dirty) do
                    local current = host.changedInPlace(id)
                    if current ~= nil and not state.held[id] then
                        local model = state:Model(id)
                        conflicts[id] = DeepCopy(current)
                        state:Hold(id)
                        element:FireEventTree("editorNotice", "conflict", id, model ~= nil and model.name or "")
                        return
                    end
                end
            end
            state:Save()
            element:FireEventTree(STATUS_EVENT, state)
            --a record that just turned out unsaveable shows as a check.
            element:FireEventTree(BlockEditor.REFRESH_EVENT, state)
            if after ~= nil and not state:IsDirty() then
                after()
            end
        end,

        --- "This is [an ability | a triggered ability]": reopens this editor as the
        --- other kind's host on a converted copy. Nothing is written until Save;
        --- what each kind drops is kept, so switching back loses nothing.
        --- @param toKind string
        editorSwitchKind = function(element, toKind)
            local info = switchInfo
            local ks = Block.KindSwitch()
            if info == nil or ks == nil or toKind == info.kind then
                return
            end
            BESlots.CancelEdit()
            local current = state:Model()
            if current == nil then
                return
            end
            --the container as edited so far, then converted.
            local saved = BERecordCache.Save(current, state.sources[current.id], decl)
            local base = options.switch ~= nil and options.switch.base or info.live
            local container = ks.wrap(DeepCopy(base), saved, info.kind)
            local converted = ks.convert(container, toKind, info.stash, info.live)
            local newRecord = ks.recordFor(converted, toKind)
            local unsaved = state:HasUnsaved()
            if options.switch ~= nil then
                unsaved = options.switch.unsaved or state:CanUndo()
            end
            local newOptions = {}
            for key, value in pairs(options) do
                newOptions[key] = value
            end
            newOptions.switch = {
                live = info.live,
                base = converted,
                kind = toKind,
                startKind = info.startKind,
                stash = info.stash,
                start = info.start,
                --switching back to the saved kind still carries any other unsaved change. A
                --switched editor is unsaved from the start, so only its own edits count.
                unsaved = unsaved,
            }
            local replacement = BlockEditor.CreatePanel(newRecord, newOptions)
            if replacement == nil then
                return
            end
            --this editor goes without writing anything: its changes travel in the copy.
            state:Discard()
            local parent = element.parent
            if parent == nil then
                return
            end
            local children = parent.children
            for i, child in ipairs(children) do
                if child == element then
                    children[i] = replacement
                end
            end
            parent.children = children
            --a window that shows this editor's buttons in its title bar (the ability dialog)
            --takes the new editor's: the frame that offers them, then the window that adopts it.
            local frame = parent
            while frame ~= nil and not (type(frame.data) == "table" and frame.data.headerParts ~= nil) do
                frame = frame.parent
            end
            local outer = frame ~= nil and frame.parent or nil
            while outer ~= nil do
                if type(outer.data) == "table" and outer.data.adoptEditor ~= nil then
                    outer.data.adoptEditor(frame)
                    break
                end
                outer = outer.parent
            end
        end,

        --- The editor around this one is closing or switching tabs: with unsaved
        --- changes, ask first. ask.proceed carries on once the author chooses;
        --- ask.handled tells the caller to wait.
        --- @param ask {handled: boolean, proceed: fun()}
        beforeClose = function(element, ask)
            if ask.handled or not state:HasUnsaved() then
                return
            end
            ask.handled = true
            _askToSave(element, ask.proceed)
        end,

        --- Sets or clears the insertion cursor (BECursor): where a shelf click adds.
        --- It is the author's place on the page, not an edit, so it is not undone.
        --- @param cursor BECursor|nil
        editorCursor = function(element, cursor)
            element.data.cursor = cursor
            element:FireEventTree("cursorChanged", cursor)
        end,

        --- Rings a block for a moment after it is added (from a shelf click).
        --- @param uid string
        flashRequest = function(element, uid)
            element:FireEventTree("flashBlock", uid)
        end,

        --Runs only while a record is dirty: uploads what is due, then stops.
        think = function(element)
            if mod.unloaded then
                return
            end
            local before = state.uploads
            local stuckBefore = next(state.cannotSave)
            if not state:Think() then
                element.thinkTime = nil
            end
            if state.uploads ~= before or not state:IsDirty() then
                element:FireEventTree(STATUS_EVENT, state)
            end
            --a record that just turned out unsaveable shows as a check.
            if next(state.cannotSave) ~= stuckBefore then
                element:FireEventTree(BlockEditor.REFRESH_EVENT, state)
            end
        end,

        --- A conflict still waiting stops the close and says so (ledger 2026-11-28);
        --- unsaved changes ask first.
        editorClose = function(element)
            local held = next(state.held)
            if held ~= nil then
                local model = state:Model(held)
                element:FireEventTree("editorNotice", "closing", held, model ~= nil and model.name or "")
                return
            end
            if state:HasUnsaved() then
                _askToSave(element, function()
                    if element.valid then
                        element:DestroySelf()
                    end
                end)
                return
            end
            element:DestroySelf()
        end,

        --- The title bar's minimize button: shrinks the window to its title, or restores it.
        editorMinimize = function(element)
            if minimizer ~= nil then
                minimizer.Toggle()
            end
        end,

        --- Shows the next record still waiting on a choice, or hides the bar.
        editorNextConflict = function(element)
            local held = next(state.held)
            if held == nil then
                element:FireEventTree("editorNotice", nil)
                return
            end
            local model = state:Model(held)
            element:FireEventTree("editorNotice", "conflict", held, model ~= nil and model.name or "")
        end,

        --Other people's changes (plan 12.6). The window watches the game's
        --tables; inside another editor, that editor owns the record.
        monitorAssets = (not embedded and not options.inPlace) and decl.locate ~= nil or nil,
        refreshAssets = function(element)
            if mod.unloaded then
                return
            end
            for id, current in pairs(_changesElsewhere(host, state)) do
                local model = state:Model(id)
                local name = model ~= nil and model.name or ""
                if state.dirty[id] == nil and not state.held[id] then
                    --nothing of ours is waiting: show theirs. A word being typed
                    --over is dropped first, as the page is about to be redrawn.
                    BESlots.CancelEdit()
                    _reloadRecord(state, host, decl, id, current)
                    element:FireEvent("editorRefresh")
                    --a conflict bar for another record stays up instead of this note.
                    if not state:AnyHeld() then
                        element:FireEventTree("editorNotice", "updated", id, name)
                    end
                elseif not dmhub.DeepEqual(conflicts[id], current) then
                    --ours is waiting to save: hold it until the author chooses.
                    conflicts[id] = DeepCopy(current)
                    state:Hold(id)
                    element:FireEventTree("editorNotice", "conflict", id, name)
                end
            end
        end,

        --- Drops this editor's changes to a record and shows the other version.
        --- @param id string
        editorReloadTheirs = function(element, id)
            if id == nil then
                return
            end
            local current = host.changedElsewhere(id) or (host.changedInPlace ~= nil and host.changedInPlace(id) or nil)
            conflicts[id] = nil
            state:Release(id)
            BESlots.CancelEdit()
            if current ~= nil then
                _reloadRecord(state, host, decl, id, current)
            else
                state.dirty[id] = nil
            end
            element:FireEvent("editorRefresh")
            element:FireEvent("editorNextConflict")
        end,

        --- Keeps this editor's version: it saves over the other one (last save wins).
        --- @param id string
        editorKeepMine = function(element, id)
            if id == nil then
                return
            end
            local current = host.changedElsewhere(id) or (host.changedInPlace ~= nil and host.changedInPlace(id) or nil)
            conflicts[id] = nil
            state:Release(id)
            if current ~= nil then
                host.adopt(id, current)
            end
            --still unsaved: the author's next Save writes it over theirs.
            element:FireEvent("editorRefresh")
            element:FireEvent("editorNextConflict")
        end,

        titleBar,
        _noticeBar(),
        _sectionStrip(decl),
        gui.Panel{
            classes = {"beColumns", "beDropArea"},
            --a drop target, so a drag the ghost carries ends here.
            dragTarget = true,
            BEPage.Create(decl, { switch = switchSpec }),
            --the shelf is a plate, held in its column with the backdrop round it.
            gui.Panel{ classes = {"beShelfDock"}, BEShelf.Create(decl) },
            BESidePanel.Create(decl),
        },
    }
    --resize handles on every edge; last, so they sit above the content.
    if window ~= nil then
        controller:AddChild(gui.WindowResizePanel(g_windowPlacement, window.width, window.height, {
            minWidth = WINDOW.MIN_WIDTH,
            minHeight = WINDOW.MIN_HEIGHT,
        }))
    end

    --known while it is open, so the Simple tab can say it has unsaved changes.
    g_open[controller] = { state = state, record = record }
    return controller
end

--- Opens the editor on a record, as a modal window. With no record (the
--- developer command) it opens the stub ability host's demo record.
--- @param record? table the record to edit (class, feature, ability, ...)
--- @param options? {inPlace?: boolean, changed?: fun(record: table)} inPlace: write into the record and let the editor that opened this window save it
--- @return Panel|nil controller the editor's root panel
function BlockEditor.Open(record, options)
    local controller = BlockEditor.CreatePanel(record, options)
    if controller ~= nil then
        gamehud.parentPanel:AddChild(controller)
    end
    return controller
end

Commands.RegisterMacro{
    name = "blockeditor",
    summary = "open an ability in the Block Editor (developers)",
    doc = "Usage: /blockeditor [ability name]\nWith a name, opens that class or subclass ability as blocks; steps no block reads yet open as Advanced blocks. Without one, opens the stub demo (\"Out of the Way!\"). Edits save into the ability's class or subclass two seconds after the last change. Developer mode only.",
    command = function(str)
        if not BlockEditor._isDeveloper() then
            dmhub.Log("The Block Editor is in development: turn on developer mode and the Block Editor setting (developer settings) to open it.")
            return
        end
        local name = trim(str or "")
        if name == "" then
            BlockEditor.Open()
            return
        end
        local record = BERoundTrip.Find(name)
        if record == nil then
            dmhub.Log(string.format("Nothing the Block Editor opens is called '%s'.", name))
            return
        end
        BlockEditor.Open(record)
    end,
}
