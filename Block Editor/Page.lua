local mod = dmhub.GetModLoading()

--BEPage: the editor's middle column, built from what the host declares: its
--sections in order, each with fixed rows and a list of blocks. Fixed rows edit
--the record's own fields; a list edits the blocks in it.

local T = UIText.T

--- @class BEPage
BEPage = {}

--- The id the detail column is found by (a drag scrolls it near its edges).
BEPage.DETAIL_ID = "beDetailScroll"

--- Whether a header row shows for these values: its when test, protected like
--- the host's other callbacks, so a failing test hides the row and is reported.
--- @param row BlockHeaderRow
--- @param values table
--- @return boolean
local function RowShown(row, values)
    if row.when == nil then
        return true
    end
    local ok, shown = pcall(row.when, values)
    if not ok then
        dmhub.Error("BlockEditor: a header row failed to say when it shows: " .. tostring(shown))
        return false
    end
    return shown == true
end

--- Changes one of the record's own fields, as one undo step.
--- @param source Panel a panel inside the editor
--- @param field string
--- @param value any
--- @param description string
local function SetField(source, field, value, description)
    BlockEditor.FireControllerEvent(source, "editorChange", description, function(state)
        --- @cast state BEState
        local model = state:Model()
        if model ~= nil then
            model.values = model.values or {}
            local previous = model.values[field]
            model.values[field] = value
            --a slot whose meaning depends on another adjusts it in the same undo step.
            local host = BlockEditor.GetHost(source)
            local codec = host ~= nil and host.decl ~= nil and (host.decl.fields or {})[field] or nil
            if codec ~= nil and codec.changed ~= nil then
                codec.changed(model.values, previous)
            end
        end
    end)
end

--- The kind switch, first in the page's first section ("This is [an ability | a
--- triggered ability]"), from the game system's BlockKindSwitch: the choice and a
--- hint. Turned off, with the reason, where the record cannot switch.
--- @param spec {label: string, hint?: string, options: {id: string, text: string}[], current: string|nil, disabled?: string, onPick: fun(element: Panel, id: string)}
--- @return Panel
local function SwitchRow(spec)
    local children = {
        gui.Panel{
            classes = {"beIsRow"},
            gui.Label{ classes = {"beIsLabel"}, text = spec.label, interactable = false },
            gui.EnumeratedSliderControl{
                width = 320,
                halign = "left",
                options = spec.options,
                value = spec.current or spec.options[1].id,
                --classes given here replace the control's own, so enumSlider is restated.
                classes = {"enumSlider", spec.disabled ~= nil and "disabled" or nil},
                interactable = spec.disabled == nil,
                change = function(element)
                    if spec.disabled == nil and element.value ~= spec.current then
                        spec.onPick(element, element.value)
                    end
                end,
            },
            --the hint behind an "i" beside the switch, so it does not take a line of its own.
            spec.hint ~= nil and gui.Panel{
                classes = {"beInfoIcon", "beInfoIconPlate"},
                linger = function(element)
                    BlockEditor.Tooltip(spec.hint)(element)
                end,
            } or nil,
        },
    }
    --why the switch is off is said in full: it explains a control that does nothing.
    if spec.disabled ~= nil then
        children[#children + 1] = gui.Label{ classes = {"beSwitchHint"}, text = spec.disabled, interactable = false }
    end
    return gui.Panel{
        classes = {"beSwitchBox"},
        children = children,
    }
end

--- A header row that is a typing box for a free-text field (the automation notes).
--- The field is set when the box loses focus; a redraw refills the box from the
--- field unless the author is typing in it.
--- @param row BlockHeaderRow
--- @param rule Panel|nil the hairline above it, hidden with it
--- @return Panel
local function InputRow(row, rule)
    local spec = row.input
    --- @cast spec -nil
    --- Sets the field from the box, unless the box still holds what the field does.
    local function Commit(element)
        local state = BlockEditor.GetState(element)
        local model = state ~= nil and state:Model() or nil
        if model ~= nil and tostring((model.values or {})[spec.field] or "") ~= element.text then
            SetField(element, spec.field, element.text, T("blockeditor.change.edit", { what = spec.what or spec.field }))
        end
    end
    local input = gui.Input{
        classes = {"beHeaderInput"},
        --set here: a style's alignment does not reach an input's own text.
        textAlignment = "topleft",
        placeholderText = spec.placeholder,
        multiline = true,
        lineType = "MultiLineNewLine",
        characterLimit = 2048,
        text = "",
        change = Commit,
        --the engine would put the old text back on Escape, before the handler below keeps it.
        restoreOriginalTextOnEscape = false,
        --Escape keeps what was typed and leaves the box. Without this it reached
        --the editor window, which closed and dropped the text.
        captureEscape = true,
        escapePriority = EscapePriority.DMHUB_DROPDOWN,
        escape = function(element)
            Commit(element)
            element.hasInputFocus = false
        end,
    }
    return gui.Panel{
        classes = {"beHeaderRow"},
        input,
        [BlockEditor.REFRESH_EVENT] = function(element, state)
            --- @cast state BEState
            local model = state:Model()
            if model == nil then
                return
            end
            local values = model.values or {}
            local shown = RowShown(row, values)
            element:SetClass("collapsed", not shown)
            if rule ~= nil then
                rule:SetClass("collapsed", not shown)
            end
            local text = tostring(values[spec.field] or "")
            if not input.hasInputFocus and input.text ~= text then
                input.text = text
            end
        end,
    }
end

--- The fixed rows of a section: one coloured group, rows split by a hairline.
--- @param rows BlockHeaderRow[]
--- @return Panel
local function HeaderGroup(rows)
    local children = {}
    for i, row in ipairs(rows) do
        --- @type Panel|nil the hairline above this row, hidden with it
        local rule = nil
        if i > 1 then
            rule = gui.Panel{ classes = {"beHeaderRule"}, interactable = false }
            children[#children + 1] = rule
        end
        if row.input ~= nil then
            children[#children + 1] = InputRow(row, rule)
        else
            children[#children + 1] = gui.Panel{
                classes = {"beHeaderRow"},
                [BlockEditor.REFRESH_EVENT] = function(element, state)
                    --- @cast state BEState
                    local model = state:Model()
                    if model == nil then
                        return
                    end
                    local shown = RowShown(row, model.values or {})
                    element:SetClass("collapsed", not shown)
                    if rule ~= nil then
                        rule:SetClass("collapsed", not shown)
                    end
                    if not shown then
                        element.children = {}
                        return
                    end
                    element.children = {
                        BESlots.SentenceRow{
                            decl = row,
                            values = model.values or {},
                            --room for the "i" (20 wide, 10 margin) inside the row.
                            width = row.hint ~= nil and "100%-32" or nil,
                            onChange = function(slotId, value, description, source)
                                SetField(source, slotId, value, description)
                            end,
                        },
                        --what the row means, behind an "i" so it does not take a line of its own.
                        row.hint ~= nil and gui.Panel{
                            classes = {"beInfoIcon"},
                            linger = function(icon)
                                BlockEditor.Tooltip(row.hint)(icon)
                            end,
                        } or nil,
                    }
                end,
            }
        end
    end
    return gui.Panel{
        classes = {"beHeaderGroup", BEStyles.GroupClass("header")},
        children = children,
    }
end

--- The "+ add step" row under a section's list: a menu of the blocks that fit
--- it, adding to the end of that list. An optional section's row is the small
--- dashed one.
--- @param text string
--- @param field string the model field holding the section's list
--- @param fits string
--- @param dashed? boolean
--- @return Panel
local function AddStepRow(text, field, fits, dashed)
    return gui.Panel{
        classes = {dashed and "beAddReq" or "beAddRow"},
        press = function(element)
            BEStack.AddPressed(element, { field = field }, fits)
        end,
        gui.Panel{ classes = {"beAddIcon"}, interactable = false },
        gui.Label{ classes = {"beAddText", dashed and "beAddReqText" or nil}, text = text, interactable = false },
    }
end

--- One section: its header, then its body, on a plate of its own.
--- @param section BlockHostSection
--- @param lead? Panel drawn first in the body (the kind switch, in the first section)
--- @return Panel
local function Section(section, lead)
    local body = {}
    if lead ~= nil then
        body[#body + 1] = lead
    end
    if section.rows ~= nil and #section.rows > 0 then
        body[#body + 1] = HeaderGroup(section.rows)
    end
    if section.summary ~= nil then
        local summary = section.summary --[[@as fun(model: table): string|nil]]
        body[#body + 1] = gui.Label{
            classes = {"beSummary"},
            text = "",
            [BlockEditor.REFRESH_EVENT] = function(element, state)
                --- @cast state BEState
                local model = state:Model()
                local ok, text = pcall(summary, model or {})
                element.text = (ok and type(text) == "string") and ("<i>" .. text .. "</i>") or ""
            end,
        }
    end
    if section.stack ~= nil then
        local field = section.stack --[[@as string]]
        local stack = BEStack.Create{ ref = { field = field }, fits = section.fits or BEState.DEFAULT_KIND }
        body[#body + 1] = gui.Panel{
            width = "100%",
            height = "auto",
            flow = "vertical",
            valign = "top",
            [BlockEditor.REFRESH_EVENT] = function(element, state)
                --- @cast state BEState
                local model = state:Model()
                stack:FireEvent("refreshStack", model ~= nil and model[field] or {})
            end,
            stack,
        }
        if section.stackAddText ~= nil then
            body[#body + 1] = AddStepRow(section.stackAddText, field, section.fits or BEState.DEFAULT_KIND, section.optional)
        end
    end

    local countFn = nil
    local emptyFn = nil
    if section.stack ~= nil then
        local field = section.stack
        emptyFn = function(state)
            local model = state:Model()
            return model == nil or #(model[field] or {}) == 0
        end
        countFn = function(state)
            local model = state:Model()
            return UIText.Plural("blockeditor.count.steps", model ~= nil and #(model[field] or {}) or 0)
        end
    end

    local content = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
        valign = "top",
        children = body,
    }
    local header = BEStyles.SectionHeader{
        rule = false,
        title = section.title,
        optional = section.optional and T("blockeditor.optional") or nil,
        emptyFn = emptyFn,
        countFn = countFn,
        --the caret folds the section away.
        press = function(element)
            local folded = not content:HasClass("collapsed")
            content:SetClass("collapsed", folded)
            local caret = element.children[1]
            caret.selfStyle.rotate = folded and 90 or 0
        end,
    }
    header:SetClass("beSecHeadPlate", true)
    --the section on its own plate; the plate's edge does the rule's work.
    local when = section.when
    return gui.Panel{
        classes = {"bePlate"},
        --a section shown only for some records hides whole, unless its test says true.
        [BlockEditor.REFRESH_EVENT] = when ~= nil and function(element, state)
            local model = state:Model()
            local ok, shown = pcall(when, model ~= nil and model.values or {})
            element:SetClass("collapsed", not (ok and shown == true))
        end or nil,
        header,
        content,
    }
end

--- The box "Paste text..." opens: the text goes to the host's reader, which
--- fills the record (one undo step); its report shows under the box.
--- @param pill Panel the pill clicked (the box opens from it)
--- @param paste fun(model: BERecordModel, text: string): string
--- @param templates BlockTemplates the host's own help and placeholder words, when it has them
local function OpenPasteBox(pill, paste, templates)
    local input = gui.Input{
        classes = {"bePasteInput"},
        lineType = "MultiLineNewLine",
        placeholderText = templates.pastePlaceholder or T("blockeditor.paste.placeholder"),
        text = "",
    }
    local status = gui.Label{ classes = {"bePasteHelp"}, text = "", interactable = false }
    local box = gui.Panel{
        classes = {"framedPanel", "bePasteBox"},
        interactable = true,
        swallowPress = true,
        gui.Label{ classes = {"beAmountTitle"}, text = T("blockeditor.paste.title"), interactable = false },
        gui.Label{ classes = {"bePasteHelp"}, text = templates.pasteHelp or T("blockeditor.paste.help"), interactable = false },
        input,
        status,
        gui.Panel{
            classes = {"bePasteRow"},
            gui.Button{
                classes = {"sizeS"},
                width = "auto",
                hpad = 12,
                borderBox = true,
                halign = "left",
                text = T("blockeditor.paste.build"),
                click = function(element)
                    local text = input.text or ""
                    local report = nil
                    BlockEditor.FireControllerEvent(pill, "editorChange", T("blockeditor.change.paste"), function(state)
                        --- @cast state BEState
                        local model = state:Model()
                        if model ~= nil then
                            local ok, result = pcall(paste, model, text)
                            report = ok and result or T("blockeditor.paste.failed", { reason = tostring(result) })
                            BEState.AssignUids(model)
                        end
                    end)
                    status.text = report or ""
                end,
            },
            gui.Button{
                classes = {"sizeS"},
                width = "auto",
                hpad = 12,
                borderBox = true,
                lmargin = 8,
                halign = "left",
                text = T("blockeditor.paste.close"),
                click = function(element)
                    pill.popup = nil
                end,
            },
        },
    }
    pill.popupsInheritStyles = true
    pill.popupPositioning = "mouse"
    pill.popup = box
end

--the side panel draws a host's card rows with the same rows the page uses.
BEPage.HeaderGroup = HeaderGroup

--- "Quick start", above the page while the record has no steps: a section like
--- the others (a header on a plate) with ordinary buttons: "Paste ability
--- text..." when the host reads text, then the host's starters. Each fills
--- the record as one undo step.
--- @param templates BlockTemplates
--- @return Panel
local function Templates(templates)
    local buttons = {}
    --- A button in the title bar's style (Paste text, Undo).
    local function Button(text, click, tooltip)
        buttons[#buttons + 1] = gui.Button{
            classes = {"sizeS"},
            width = "auto",
            hpad = 12,
            borderBox = true,
            rmargin = 8,
            vmargin = 4,
            halign = "left",
            text = text,
            click = click,
            linger = tooltip ~= nil and function(element)
                BlockEditor.Tooltip(tooltip)(element)
            end or nil,
        }
    end
    if templates.paste ~= nil then
        local paste = templates.paste --[[@as fun(model: BERecordModel, text: string): string]]
        Button(T("blockeditor.paste.pill"), function(element)
            OpenPasteBox(element, paste, templates)
        end, templates.pasteHelp or T("blockeditor.paste.help"))
    end
    --- @type {button: Panel, when: fun(values: table): boolean}[] starters shown only for some records
    local limited = {}
    for _, item in ipairs(templates.items) do
        local apply = item.apply
        Button(item.text, function(element)
            BlockEditor.FireControllerEvent(element, "editorChange", T("blockeditor.change.start", { name = item.text }), function(state)
                --- @cast state BEState
                local model = state:Model()
                if model ~= nil and apply ~= nil then
                    apply(model)
                    BEState.AssignUids(model)
                end
            end)
        end)
        if item.when ~= nil then
            limited[#limited + 1] = { button = buttons[#buttons], when = item.when }
        end
    end

    --- @type Panel the buttons, which the header's caret folds away
    local body = gui.Panel{
        classes = {"beStartBody"},
        gui.Panel{ classes = {"beStartRow"}, children = buttons },
    }
    local header = BEStyles.SectionHeader{
        rule = false,
        title = templates.label,
        press = function(element)
            local folded = not body:HasClass("collapsed")
            body:SetClass("collapsed", folded)
            element.children[1].selfStyle.rotate = folded and 90 or 0
        end,
    }
    header:SetClass("beSecHeadPlate", true)
    return gui.Panel{
        classes = {"beStartSection", "bePlate"},
        header,
        body,
        --a first step only: it goes once the record is no longer blank (has steps).
        [BlockEditor.REFRESH_EVENT] = function(element, state)
            --- @cast state BEState
            local model = state:Model()
            local blank = model ~= nil and #(model.blocks or {}) == 0
            if model ~= nil and templates.blank ~= nil then
                local ok, result = pcall(templates.blank, model)
                blank = ok and result == true
            end
            element:SetClass("collapsed", not blank)
            for _, entry in ipairs(limited) do
                local ok, shown = pcall(entry.when, model ~= nil and model.values or {})
                entry.button:SetClass("collapsed", not (ok and shown))
            end
        end,
    }
end

--- Builds the detail column for a host.
--- @param host BlockHost
--- @param extra? {switch?: table} the kind switch row (see SwitchRow), when the record can switch kind
--- @return Panel
function BEPage.Create(host, extra)
    local children = {}
    --"This is an ability / a triggered ability" opens the first section (What it is),
    --rather than taking a plate of its own.
    local switchRow = (extra ~= nil and extra.switch ~= nil) and SwitchRow(extra.switch) or nil
    if switchRow ~= nil and #(host.sections or {}) == 0 then
        children[#children + 1] = gui.Panel{ classes = {"bePlate"}, switchRow }
        switchRow = nil
    end
    --"Quick start" first, so a new record reads it before anything else.
    if host.templates ~= nil then
        children[#children + 1] = Templates(host.templates)
    end
    for index, section in ipairs(host.sections or {}) do
        children[#children + 1] = Section(section, index == 1 and switchRow or nil)
    end
    return gui.Panel{
        id = BEPage.DETAIL_ID,
        classes = {"beDetail"},
        width = "100%-" .. (BEStyles.ColumnWidth("EDITOR_SHELF_WIDTH") + BEStyles.ColumnWidth("EDITOR_SIDE_WIDTH")),
        vscroll = true,
        children = children,
    }
end
