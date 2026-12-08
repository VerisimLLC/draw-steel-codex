local mod = dmhub.GetModLoading()

--[[
    The Block Editor's window and its controller panel (BlockEditor.CreatePanel
    and BlockEditor.Open). The controller holds the editing state, runs every
    change through it, and tells the panels below to redraw.

    A record is read into blocks from a private copy. Nothing is written until
    the author saves; a Save writes into the live record and uploads it through
    the host, or leaves the upload to the editor around it (the Simple tab).
]]

local T = UIText.T

--The editor's setting (id and meaning in BlockEditor.lua). Declared here because
--its words come from BlockEditorText.lua, which loads after BlockEditor.lua.
--It sits in Settings > General, shown only in developer mode: the settings screen
--draws no page for the "dev" section, and the editor only works for developers.
setting{
    id = BlockEditor.SETTING_ID,
    section = "General",
    description = T("blockeditor.setting.dev"),
    help = T("blockeditor.setting.dev_help"),
    storage = "preference",
    editor = "check",
    default = false,
    monitorVisible = { "dev" },
    visible = function()
        return devmode() == true
    end,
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
        --the shelf and side columns as drawn, with room for the page between them;
        --nil while the editor is off, so the dialog keeps its usual size.
        minWidth = function()
            if mod.unloaded or not BlockEditor.SimpleEnabled() then
                return nil
            end
            return BEStyles.ColumnWidth("EDITOR_SHELF_WIDTH") + BEStyles.ColumnWidth("EDITOR_SIDE_WIDTH") + BEStyles.SIZES.EDITOR_PAGE_MIN_WIDTH
        end,
    }
end

local FireControllerEvent = BlockEditor.FireControllerEvent
local GetState = BlockEditor.GetState

--The event the controller fires for cheap updates (button states) that must
--not redraw blocks: after an upload, for one.
local STATUS_EVENT = "refreshEditorStatus"

--- Copies a saved record into the live one in place, so everything that
--- holds the live record (its class row, an open editor) sees the change.
--- A part of the same type is written into in place too (a trigger's inner
--- ability), so an editor holding that part, such as the Advanced tab, keeps
--- the object the record holds. Values are copied, so later edits never share
--- tables with the editor.
--- @type fun(live: table, saved: table)
local WriteInto
WriteInto = function(live, saved)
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
                WriteInto(current, value)
            else
                live[key] = DeepCopy(value)
            end
        end
    end
end

--- How an editor is opened (BlockEditor.CreatePanel). Every field is optional.
--- @class BlockEditorOpenOptions
--- @field embedded? boolean a panel inside another editor, which uploads the record itself
--- @field changed? fun(record: table) called after each write into the record
--- @field showAdvanced? fun() switches the editor around this one to its Advanced tab
--- @field owner? table the container the record sits in (an ability's modifier), for the kind switch
--- @field kindChanged? fun(container: table) called after a Save that changed the record's kind, with the live container
--- @field switch? BlockEditorSwitched set by the kind switch itself, never by an opener
--- @field openedFrom? table set by the kind switch itself: the record the opener gave, which HasUnsaved is asked about

--- What the kind switch hands the editor it opens on the converted copy.
--- @class BlockEditorSwitched
--- @field live table the live container the copy saves into
--- @field base table the container as last converted or saved
--- @field kind string the kind the copy is now
--- @field startKind string the kind the live container was saved as
--- @field stash table what each kind dropped, for switching back
--- @field start table the live container as it was when the switching began
--- @field unsaved boolean whether changes made before the switch are still unsaved

--- The host an editor saves through. Its records are tracked by model id.
--- @param decl BlockHost
--- @param options BlockEditorOpenOptions
--- @return BlockEditorHost
local function RecordHost(decl, options)
    --- @type table<string, table> the live record of each model, by model id
    local live = {}
    --- @type table<string, table> a copy of each record as this editor last saw or wrote it, to tell
    --- someone else's change from the echo of our own upload
    local known = {}
    return {
        id = decl.id,
        decl = decl,
        --the opener (the ability dialog, the command) already decided the author
        --may edit this record, so the editor itself never refuses.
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
                --a model with no live record behind it has nothing to write.
                return true
            end
            --a card that is wanted but cannot be added refuses the whole Save before
            --anything changes, so the edit stays unsaved and shows as a check.
            local partnerSpec = decl.partner
            --found before the record is written: a renamed record no longer matches its card by name.
            local partnerBefore = BERecordCache.FindPartner(record, decl)
            if partnerSpec ~= nil and partnerSpec.canCreate ~= nil
                and BERecordCache.WantsPartner(model, decl)
                and partnerBefore == nil then
                local reason = partnerSpec.canCreate(record)
                if reason ~= nil then
                    error(reason, 0)
                end
            end
            if not options.embedded and decl.upload == nil then
                error(T("blockeditor.save.not_supported"), 0)
            end
            local saved, failure = BERecordCache.Save(model, source, decl)
            if failure ~= nil then
                error(failure, 0)
            end
            --a field that rebuilds the record as another kind (a trigger's timing) is about to
            --change it: the opener then shows the new kind, as after the kind switch.
            local reshaped = false
            for slotId, field in pairs(decl.fields or {}) do
                if field.reshapes then
                    local ok, current = pcall(field.read, record)
                    reshaped = reshaped or (ok and current ~= (model.values or {})[slotId])
                end
            end
            local switched = options.switch
            local kindSwitch = Block.KindSwitch()
            local kindSaved = false

            --What the live records were, so a save that fails puts them back: the
            --live record must never keep edits that were not uploaded.
            local recordBefore = DeepCopy(record)
            local partnerCopy = partnerBefore ~= nil and DeepCopy(partnerBefore) or nil
            local switchedBefore = switched ~= nil and { base = switched.base, startKind = switched.startKind } or nil
            --- @type table|nil the card this save added
            local partnerAdded = nil
            local partnerRemoved = false

            local ok, result = pcall(function()
                if switched ~= nil and kindSwitch ~= nil then
                    --a switched copy: put the saved record back in its container and write that.
                    local full = kindSwitch.wrap(DeepCopy(switched.base), saved, switched.kind)
                    WriteInto(record, full)
                    switched.base = DeepCopy(full)
                    if switched.kind ~= switched.startKind then
                        if kindSwitch.afterSave ~= nil then
                            pcall(kindSwitch.afterSave, record, switched.startKind, switched.kind, switched.stash, switched.start)
                        end
                        switched.startKind = switched.kind
                        kindSaved = true
                    end
                else
                    WriteInto(record, saved)
                end
                --the partner record beside it (a trigger's card): written, added or taken away.
                if partnerSpec ~= nil then
                    --a switched copy's card can sit inside the container just rewritten, so look again.
                    local partner = switched == nil and partnerBefore or BERecordCache.FindPartner(record, decl)
                    local wanted = BERecordCache.WantsPartner(model, decl)
                    if wanted and partner == nil and partnerSpec.create ~= nil then
                        partner = partnerSpec.create(record)
                        partnerAdded = partner
                    elseif not wanted and partner ~= nil and partnerSpec.remove ~= nil then
                        partnerSpec.remove(record, partner)
                        partnerRemoved = true
                        partner = nil
                    end
                    if partner ~= nil then
                        local added = partnerAdded ~= nil
                        local base = (not added and model.partnerSource ~= nil) and model.partnerSource or DeepCopy(partner)
                        WriteInto(partner, BERecordCache.SavePartner(model, base, decl, added))
                    end
                end
                if options.embedded then
                    --a changed kind is uploaded now, so sheets and the action bar follow at once;
                    --where it cannot be (a monster), the editor around still uploads it later.
                    if kindSaved and decl.upload ~= nil then
                        local uploaded, err = pcall(decl.upload, record)
                        if not uploaded then
                            dmhub.Debug(string.format("BLOCKEDITOR:: kind change not uploaded yet: %s", tostring(err)))
                        end
                    end
                    --the editor around (or behind) this one uploads the record.
                    if options.changed ~= nil then
                        options.changed(record)
                    end
                    return true
                end
                return decl.upload(record) ~= false
            end)

            if not ok or result == false then
                WriteInto(record, recordBefore)
                if switched ~= nil and switchedBefore ~= nil then
                    switched.base = switchedBefore.base
                    switched.startKind = switchedBefore.startKind
                end
                if partnerSpec ~= nil then
                    if partnerAdded ~= nil and partnerSpec.remove ~= nil then
                        pcall(partnerSpec.remove, record, partnerAdded)
                    elseif partnerRemoved and partnerCopy ~= nil and partnerSpec.create ~= nil then
                        local madeAgain, again = pcall(partnerSpec.create, record)
                        if madeAgain and type(again) == "table" then
                            WriteInto(again, partnerCopy)
                        end
                    elseif partnerBefore ~= nil and partnerCopy ~= nil and not partnerRemoved then
                        WriteInto(partnerBefore, partnerCopy)
                        --a kind switch's afterSave may have taken the card out of its list
                        --(a trigger made an ability): the record is a trigger again, so it goes back.
                        if kindSaved and partnerSpec.create ~= nil and BERecordCache.FindPartner(record, decl) == nil then
                            local madeAgain, again = pcall(partnerSpec.create, record)
                            if madeAgain and type(again) == "table" then
                                WriteInto(again, partnerCopy)
                            end
                        end
                    end
                end
                if not ok then
                    error(result, 0)
                end
                return false
            end

            known[model.id] = DeepCopy(record)
            model.savedValues = DeepCopy(model.values)
            --the opener reopens on the new kind (the dialog, the modifier's form): after this save returns.
            local kindChanged = options.kindChanged
            if (kindSaved or reshaped) and kindChanged ~= nil then
                dmhub.Schedule(0.05, function()
                    if mod.unloaded then
                        return
                    end
                    kindChanged(record)
                end)
            end
            return true
        end,
    }
end

--- A model for a record its host cannot read into blocks (it declares no
--- fields): its id and name, and no blocks.
--- @param record table
--- @return BERecordModel
local function EmptyModel(record)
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
local function SaveWindowPlacement(window)
    local width, height = gui.WindowSize(window)
    if height < WINDOW.MIN_HEIGHT then
        return
    end
    g_windowPlacement._tmp_location = { x = window.x, y = window.y, width = width, height = height, moved = true }
end

--- Where a new window opens: the last one's place and size, kept on screen,
--- or centred at the editor's own size.
--- @return {x: number, y: number, width: number, height: number}
local function WindowRect()
    local SIZES = BEStyles.SIZES
    local root = gamehud ~= nil and gamehud.parentPanel or nil
    local areaWidth, areaHeight = 1920, 1080
    if root ~= nil and root.valid then
        areaWidth, areaHeight = root.renderedWidth, root.renderedHeight
    end
    local placement = g_windowPlacement:try_get("_tmp_location")
    local width = math.floor(clamp(placement ~= nil and placement.width or SIZES.EDITOR_WIDTH, WINDOW.MIN_WIDTH, math.max(WINDOW.MIN_WIDTH, areaWidth - 2 * WINDOW.MARGIN)))
    local height = math.floor(clamp(placement ~= nil and placement.height or SIZES.EDITOR_HEIGHT, WINDOW.MIN_HEIGHT, math.max(WINDOW.MIN_HEIGHT, areaHeight - 2 * WINDOW.MARGIN)))
    if placement ~= nil and placement.x ~= nil and placement.y ~= nil then
        return {
            x = math.floor(clamp(placement.x, 0, math.max(0, areaWidth - width))),
            y = math.floor(clamp(placement.y, 0, math.max(0, areaHeight - height))),
            width = width,
            height = height,
        }
    end
    return { x = math.floor((areaWidth - width) / 2), y = math.floor((areaHeight - height) / 2), width = width, height = height }
end

--- What the Undo or Redo button needs.
--- @class BEHistoryButtonArgs
--- @field text string the button's words
--- @field tooltip fun(change: string): string its tooltip, wording the step it would take
--- @field nothing string its tooltip when there is no step to take
--- @field event string the controller event it fires ("editorUndo")
--- @field rmargin number the space after it
--- @field fire fun(element: Panel, eventName: string) sends an event to the editor
--- @field getState fun(element: Panel): BEState|nil the editor's state
--- @field describe fun(state: BEState): string|nil the step it would take, or nil
--- @field can fun(state: BEState): boolean whether there is a step to take

--- The Undo or Redo button: greyed out when there is no step to take, and its
--- tooltip names the step it would take.
--- @param args BEHistoryButtonArgs
--- @return Panel
local function HistoryButton(args)
    return gui.Button{
        classes = {"sizeS"},
        width = "auto",
        hpad = 12,
        borderBox = true,
        valign = "center",
        rmargin = args.rmargin,
        text = args.text,
        click = function(element)
            args.fire(element, args.event)
        end,
        linger = function(element)
            local state = args.getState(element)
            local change = state ~= nil and args.describe(state) or nil
            if change ~= nil then
                BlockEditor.Tooltip(args.tooltip(change))(element)
            else
                BlockEditor.Tooltip(args.nothing)(element)
            end
        end,
        [STATUS_EVENT] = function(element, state)
            --- @cast state BEState
            element:SetClass("disabled", not args.can(state))
        end,
    }
end

--- Undo, Redo, the save mark and Save: in the editor's own bar, or in the title bar
--- of the window around it (the ability dialog), where they cannot find the editor
--- by its panels, so they are given it.
--- @param fire fun(element: Panel, eventName: string) sends an event to the editor
--- @param getState fun(element: Panel): BEState|nil the editor's state
--- @return Panel[]
local function EditTools(fire, getState)
    local tools = {}
    tools[#tools + 1] = HistoryButton{
        text = T("blockeditor.undo"),
        tooltip = function(change) return T("blockeditor.undo_tooltip", { change = change }) end,
        nothing = T("blockeditor.undo_nothing"),
        event = "editorUndo",
        rmargin = 4,
        fire = fire,
        getState = getState,
        describe = function(state) return state:UndoDescription() end,
        can = function(state) return state:CanUndo() end,
    }
    tools[#tools + 1] = HistoryButton{
        text = T("blockeditor.redo"),
        tooltip = function(change) return T("blockeditor.redo_tooltip", { change = change }) end,
        nothing = T("blockeditor.redo_nothing"),
        event = "editorRedo",
        rmargin = 12,
        fire = fire,
        getState = getState,
        describe = function(state) return state:RedoDescription() end,
        can = function(state) return state:CanRedo() end,
    }
    --Save and its mark: "Unsaved changes" while anything is unsaved; "Saved" after a save.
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
                element.text = T("blockeditor.save.saved")
            else
                element.text = ""
            end
        end,
    }
    tools[#tools + 1] = gui.Button{
        classes = {"sizeS", "beSaveButton"},
        width = "auto",
        hpad = 14,
        borderBox = true,
        valign = "center",
        rmargin = 12,
        text = T("blockeditor.save"),
        click = function(element)
            fire(element, "editorSave")
        end,
        linger = function(element)
            BlockEditor.Tooltip(T("blockeditor.save.tooltip"))(element)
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

--- The window's title: the host's own, else a plain one (never "Edit " with no name).
--- @param decl BlockHost
--- @return string
local function WindowTitle(decl)
    return decl.title or T("blockeditor.title_default")
end

--- The title bar: the title, the Simple / Advanced editor tabs, then on the
--- right the host's dropdown, Undo, Redo, Save and Close.
--- @param decl BlockHost
--- @param embedded boolean inside another editor: no title, tabs or Close (that editor has its own)
--- @return Panel
local function TitleBar(decl, embedded)
    local tools = {}
    local toolbar = decl.toolbar
    if toolbar ~= nil and #toolbar.options > 0 then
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
            --Starts unset, as the record is: showing the first option would claim a
            --value that Save never writes. The refresh below shows the model's value.
            idChosen = nil,
            textDefault = T("blockeditor.toolbar.unset"),
            change = function(element)
                local value = element.idChosen
                for _, option in ipairs(toolbar.options) do
                    if option.id == value then
                        FireControllerEvent(element, "editorChange", T("blockeditor.change.set", { what = option.text }), function(state)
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
                --nil too (undo back to unset), so the dropdown never shows a value the model lacks.
                if element.idChosen ~= value then
                    element.idChosen = value
                end
            end,
        }
    end
    for _, tool in ipairs(EditTools(FireControllerEvent, GetState)) do
        tools[#tools + 1] = tool
    end
    if not embedded then
        tools[#tools + 1] = gui.Panel{
            classes = {"beMinimize"},
            press = function(element)
                FireControllerEvent(element, "editorMinimize")
            end,
            linger = function(element)
                local tip = T("blockeditor.minimize")
                if element:HasClass("beMinimized") then
                    tip = T("blockeditor.restore")
                end
                BlockEditor.Tooltip(tip)(element)
            end,
        }
        tools[#tools + 1] = gui.Button{
            classes = {"closeButton", "sizeS"},
            valign = "center",
            click = function(element)
                FireControllerEvent(element, "editorClose")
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
            text = WindowTitle(decl),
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
    for name, handler in pairs(gui.WindowMoveEvents(function() return bar ~= nil and bar.parent or nil end, { onMoved = SaveWindowPlacement })) do
        barArgs[name] = handler
    end
    bar = gui.Panel(barArgs)
    return bar
end

--- The line under the title bar that says when someone else changed the
--- record: a note that fades after a few seconds, or, when this editor has
--- changes of its own still to save, a choice between theirs and ours.
--- @return Panel
local function NoticeBar()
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
            borderBox = true,
            text = T("blockeditor.notice.reload_theirs"),
            click = function(element)
                FireControllerEvent(element, "editorReloadTheirs", bar.data.recordId)
            end,
        },
        gui.Button{
            classes = {"sizeS", "beNoticeChoice"},
            width = "auto",
            hpad = 12,
            borderBox = true,
            text = T("blockeditor.notice.keep_mine"),
            click = function(element)
                FireControllerEvent(element, "editorKeepMine", bar.data.recordId)
            end,
        },
        --after "Deleted X.": puts it back (the same as the Undo button).
        gui.Button{
            classes = {"sizeS", "beNoticeUndo", "collapsed"},
            width = "auto",
            hpad = 12,
            borderBox = true,
            text = T("blockeditor.notice.undo"),
            click = function(element)
                FireControllerEvent(element, "editorUndo")
                bar:FireEvent("editorNotice", nil)
            end,
        },
        --- @param kind string|nil "updated", "conflict", "closing" (a close waiting on a conflict),
        --- "failed" (a change could not be made), "saveFailed", "undoReset" (after the kind switch), "deleted"; nil hides it
        --- @param recordId string|nil
        --- @param name string|nil the record's name (the step's, for "deleted"; the reason, for "saveFailed")
        editorNotice = function(element, kind, recordId, name)
            local choosing = kind == "conflict" or kind == "closing"
            local state = GetState(element)
            --A short note never replaces the "theirs or mine" choice: with the choice
            --hidden, Save would write nothing and the author could not tell why.
            if not choosing and state ~= nil and state:AnyHeld() then
                return
            end
            element.data.serial = element.data.serial + 1
            element.data.recordId = recordId
            element:SetClass("collapsed", kind == nil)
            if kind == nil then
                return
            end
            if kind == "conflict" then
                element.children[1].text = T("blockeditor.notice.conflict", { name = name or "" })
            elseif kind == "closing" then
                element.children[1].text = T("blockeditor.notice.close_conflict", { name = name or "" })
            elseif kind == "failed" then
                element.children[1].text = T("blockeditor.notice.failed")
            elseif kind == "saveFailed" then
                element.children[1].text = T("blockeditor.check.cannot_save", { reason = name or "" })
            elseif kind == "undoReset" then
                element.children[1].text = T("blockeditor.notice.undo_reset")
            elseif kind == "deleted" then
                element.children[1].text = T("blockeditor.notice.deleted", { name = name or "" })
            else
                element.children[1].text = T("blockeditor.notice.updated", { name = name or "" })
            end
            for _, child in ipairs(element.children) do
                if child:HasClass("beNoticeChoice") then
                    child:SetClass("collapsed", not choosing)
                elseif child:HasClass("beNoticeUndo") then
                    child:SetClass("collapsed", kind ~= "deleted")
                end
            end
            if not choosing then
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

--- The records someone else changed since this editor last saw or wrote them.
--- @param host BlockEditorHost
--- @param state BEState
--- @return table<string, table> current version by record id
local function ChangesElsewhere(host, state)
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
local function ReloadRecord(state, host, decl, id, current)
    local source = DeepCopy(current)
    local model = BERecordCache.Open(source, decl, BERecordCache.FindPartner(current, decl))
    model.savesUnchanged = BERecordCache.SavesUnchanged(model, source, decl)
    state:ReplaceRecord(model, source)
    host.adopt(id, current)
end

--- The editors open now, with what each edits (weak keys: a closed one goes).
--- @type table<Panel, {state: BEState, record: table|nil}>
local g_open = setmetatable({}, { __mode = "k" })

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
local function AskToSave(controller, proceed)
    local dialog = nil
    --The prompt closes the topmost dialog after a button's click. Carrying on a
    --frame later lets it close itself first, not a dialog that proceed opens.
    local function ProceedLater()
        dmhub.Schedule(0.01, function()
            if mod.unloaded then
                return
            end
            proceed()
        end)
    end
    local function Save()
        if controller.valid then
            controller:FireEvent("editorSave", ProceedLater)
        end
    end
    dialog = gamehud:ModalDialog{
        title = T("blockeditor.ask.title"),
        --three fixed-width buttons plus their margins need about 600 of room: wide
        --enough that Keep editing stays inside at any UI scale.
        width = 760,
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
                        --a word being typed over belongs to the discarded edits.
                        BESlots.CancelEdit(controller)
                        state:Discard()
                        --the records went back to what was saved: if the editor stays
                        --open (Keep editing on the opener's own prompt), it shows that.
                        controller:FireEvent("editorRefresh")
                    end
                    ProceedLater()
                end,
            },
            { text = T("blockeditor.ask.keep"), escapeActivates = true },
        },
        children = {
            gui.Label{
                width = 680,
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
--- host reads it, and the Block Editor developer setting is on.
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

--- Builds the editor for a record: its root panel is the controller.
--- The record is read from a copy; every save writes into the record itself.
--- @param record? table the record to edit (class, feature, ability, ...)
--- @param options? BlockEditorOpenOptions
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
            model = EmptyModel(record)
        end
    end
    if decl == nil or model == nil then
        dmhub.Log(T("blockeditor.no_host"))
        return nil
    end
    --- @cast model BERecordModel

    local host = RecordHost(decl, options)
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
        local switched = options.switch
        local container = switched ~= nil and switched.live or kindSwitch.ownerOf(record, options.owner)
        local kind = switched ~= nil and switched.kind or (container ~= nil and kindSwitch.kindOf(container) or nil)
        local kindOptions = {}
        for _, entry in ipairs(kindSwitch.kinds) do
            kindOptions[#kindOptions + 1] = { id = entry.id, text = entry.text }
        end
        if container ~= nil and kind ~= nil then
            switchInfo = {
                live = container,
                kind = kind,
                startKind = switched ~= nil and switched.startKind or kind,
                stash = switched ~= nil and switched.stash or {},
                start = switched ~= nil and switched.start or DeepCopy(container),
            }
            switchSpec = {
                label = kindSwitch.label,
                hint = kindSwitch.hint,
                options = kindOptions,
                current = kind,
                onPick = function(element, id)
                    FireControllerEvent(element, "editorSwitchKind", id)
                end,
            }
        elseif kindSwitch.disabledReason ~= nil and #kindOptions > 0 then
            --the greyed-out switch shows the first kind, so it needs at least one.
            local ok, reason = pcall(kindSwitch.disabledReason, record)
            if ok and type(reason) == "string" then
                switchSpec = { label = kindSwitch.label, options = kindOptions, current = kindOptions[1].id, disabled = reason, onPick = function() end }
            end
        end
    end

    local SIZES = BEStyles.SIZES
    --- @type table|nil the theme subscription, dropped when the window closes
    local themeSub = nil

    --- @type Panel
    local controller
    --- @type Panel the editor's own bar (hidden when the window around takes its buttons)
    local titleBar = TitleBar(decl, embedded)

    --The window on its own floats over the game, where it can be moved,
    --resized and minimized; it opens where the last one was left.
    local window = nil
    if not embedded then
        window = WindowRect()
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
                controller:FireEvent("editorSetMinimized", on)
                --minimized, the title names the ability, so several minimized windows can be told apart.
                local titleLabel = controller.children[1].children[1]
                local model = state:Model()
                --the name as typed in the editor, else as it was opened.
                local name = model ~= nil and tostring((model.values or {}).name or model.name or "") or ""
                if on and name ~= "" and state:HasUnsaved() then
                    name = T("blockeditor.title_unsaved", { name = name })
                end
                titleLabel.text = (on and name ~= "") and name or WindowTitle(decl)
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
            --the name as typed so far, for a window around this editor to show before a Save.
            headerName = function()
                local model = state:Model()
                if model == nil then
                    return nil
                end
                return (model.values or {}).name or model.name
            end,
            --For the ability dialog's title bar (AbilityEditor.lua's header): Undo, Redo
            --and Save, told this editor directly; its own bar then goes. They follow the
            --editor's state by checking it a few times a second.
            headerTools = embedded and function()
                titleBar:SetClass("collapsed", true)
                local tools = EditTools(function(element, eventName)
                    if controller ~= nil and controller.valid then
                        controller:FireEvent(eventName)
                    end
                end, function(element)
                    return state
                end)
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
            if BESlots.CancelEdit(element) then
                return
            end
            element:FireEvent("editorClose")
        end,

        --Ctrl+Z / Ctrl+Y undo and redo in the editor while it is open; Ctrl+S saves.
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
            --Written even while the mod unloads (a reload): the upload only calls the host's
            --save, and skipping it would silently lose the author's edits.
            if not state.discarded then
                state:UploadDirty()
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
            local changed = state:Change(description, fn, recordIds)
            if changed ~= nil then
                element:FireEvent("editorRefresh", changed)
            elseif state.lastChangeFailed then
                --rolled back: say so, or the click looks like it did nothing.
                element:FireEvent("editorRefresh")
                element:FireEventTree("editorNotice", "failed")
            end
        end,

        --- The window around this editor was minimized or restored (its own, or the
        --- dialog it is embedded in). Minimized, it leaves the keyboard alone: Ctrl+Z,
        --- Ctrl+S and Escape go to the game, not to an editor the author cannot see.
        --- @param minimized boolean
        editorSetMinimized = function(element, minimized)
            if minimized then
                element.inputEvents = {}
            else
                element.inputEvents = {"undo", "redo", "save"}
            end
            --inside another editor, Escape always belongs to that editor's dialog.
            element.captureEscape = (not minimized) and not embedded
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

        --- Redraws after a change. Nothing is written here: the author saves.
        --- @param changedIds? string[] the records that changed; everything when absent
        editorRefresh = function(element, changedIds)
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
            if state:AnyHeld() then
                --a record still waiting on "theirs or mine" was not written: show the choice again.
                element:FireEvent("editorNextConflict")
                return
            end
            local saveError = state:SaveError()
            if saveError ~= nil then
                --the editor stays open and unsaved, and says why.
                element:FireEventTree("editorNotice", "saveFailed", nil, saveError)
                return
            end
            --a record that failed to save stays unsaved, so the close never runs with edits unwritten.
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
            local switcher = Block.KindSwitch()
            if info == nil or switcher == nil or toKind == info.kind then
                return
            end
            BESlots.CancelEdit(element)
            local current = state:Model()
            if current == nil then
                return
            end
            --the container as edited so far, then converted.
            local saved, failure = BERecordCache.Save(current, state.sources[current.id], decl)
            if failure ~= nil then
                --a block that cannot be written would be lost in the converted copy.
                element:FireEventTree("editorNotice", "saveFailed", nil, failure)
                return
            end
            local base = options.switch ~= nil and options.switch.base or info.live
            local container = switcher.wrap(DeepCopy(base), saved, info.kind)
            local converted = switcher.convert(container, toKind, info.stash, info.live)
            local newRecord = switcher.recordFor(converted, toKind)
            --a record this switch cannot convert (changed in another way first) stays as it is.
            if newRecord == nil then
                return
            end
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
            --the opener still asks HasUnsaved about the record it gave, not the converted copy.
            newOptions.openedFrom = options.openedFrom or record
            local replacement = BlockEditor.CreatePanel(newRecord, newOptions)
            if replacement == nil then
                return
            end
            --this editor goes without writing anything: its changes travel in the copy.
            local hadUndo = state:CanUndo()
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
            --the new editor starts its own undo history: say so, since Undo just went grey.
            if hadUndo then
                replacement:FireEventTree("editorNotice", "undoReset")
            end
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
            AskToSave(element, ask.proceed)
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

        --- A conflict still waiting stops the close and says so; unsaved changes ask first.
        editorClose = function(element)
            local held = next(state.held)
            if held ~= nil then
                local model = state:Model(held)
                element:FireEventTree("editorNotice", "closing", held, model ~= nil and model.name or "")
                return
            end
            if state:HasUnsaved() then
                AskToSave(element, function()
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

        --Other people's changes. The window watches the game's tables; inside
        --another editor, that editor owns the record.
        monitorAssets = (not embedded) and decl.locate ~= nil or nil,
        refreshAssets = function(element)
            if mod.unloaded then
                return
            end
            for id, current in pairs(ChangesElsewhere(host, state)) do
                local model = state:Model(id)
                local name = model ~= nil and model.name or ""
                if state.dirty[id] == nil and not state.held[id] then
                    --nothing of ours is waiting: show theirs. A word being typed
                    --over is dropped first, as the page is about to be redrawn.
                    BESlots.CancelEdit(element)
                    ReloadRecord(state, host, decl, id, current)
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
            if current ~= nil then
                BESlots.CancelEdit(element)
                ReloadRecord(state, host, decl, id, current)
                element:FireEvent("editorRefresh")
                element:FireEvent("editorNextConflict")
                return
            end
            --Their change is gone (undone, or already taken in): there is nothing to
            --load. The author's edits stay on screen and stay unsaved, never marked
            --saved without being written; a note says the choice changed nothing.
            --Only the status redraws (the record is no longer held), so a word being typed stays.
            element:FireEventTree(STATUS_EVENT, state)
            element:FireEvent("editorNextConflict")
            element:FireEventTree("editorNotice", "failed")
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
        NoticeBar(),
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
    --After a kind switch the record is a converted copy, so match on the opener's own record.
    g_open[controller] = { state = state, record = options.openedFrom or record }
    return controller
end

--- Opens the editor on a record, as a window floating over the game.
--- @param record? table the record to edit (class, feature, ability, ...)
--- @param options? BlockEditorOpenOptions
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
    summary = T("blockeditor.command.summary"),
    doc = T("blockeditor.command.doc"),
    command = function(str)
        if not BlockEditor.SimpleEnabled() then
            dmhub.Log(T("blockeditor.command.disabled"))
            return
        end
        local name = trim(str or "")
        if name == "" then
            dmhub.Log(T("blockeditor.command.usage"))
            return
        end
        local record = BERoundTrip.Find(name)
        if record == nil then
            dmhub.Log(T("blockeditor.command.not_found", { name = name }))
            return
        end
        BlockEditor.Open(record)
    end,
}
