local mod = dmhub.GetModLoading()

--[[
    BEPage: a host's page, the detail column of the editor. Everything on it
    comes from the host's declaration (Block.RegisterHost): the "This is"
    switch, then each section in order with its header, its fixed rows (one
    coloured group), the line that sums them up, its add row and its stack of
    blocks, and last the "Quick start" buttons.

    Fixed rows edit the record's own fields (model.values); a stack edits a
    list of blocks (model[section.stack]).
]]

local T = UIText.T

--- @class BEPage
BEPage = {}

--- The id the detail column is found by (drag auto-scroll, the section strip).
BEPage.DETAIL_ID = "beDetailScroll"

--- Changes one of the record's own fields, as one undo step.
--- @param source Panel a panel inside the editor
--- @param field string
--- @param value any
--- @param description string
local function _setField(source, field, value, description)
    BlockEditor._fireControllerEvent(source, "editorChange", description, function(state)
        --- @cast state BEState
        local model = state:Model()
        if model ~= nil then
            model.values = model.values or {}
            local previous = model.values[field]
            model.values[field] = value
            --a slot whose meaning depends on another adjusts it in the same undo step.
            local host = BlockEditor._getHost(source)
            local codec = host ~= nil and host.decl ~= nil and (host.decl.fields or {})[field] or nil
            if codec ~= nil and codec.changed ~= nil then
                codec.changed(model.values, previous)
            end
        end
    end)
end

--- "This is [an ability | a triggered ability]".
--- @param choice {label: string, field: string, options: {id: string, text: string}[]}
--- @return Panel
local function _kindRow(choice)
    return gui.Panel{
        classes = {"beIsRow"},
        gui.Label{ classes = {"beIsLabel"}, text = choice.label, interactable = false },
        gui.EnumeratedSliderControl{
            width = 300,
            halign = "left",
            options = choice.options,
            value = choice.options[1].id,
            change = function(element)
                local value = element.value
                for _, option in ipairs(choice.options) do
                    if option.id == value then
                        _setField(element, choice.field, value, T("blockeditor.change.set", { what = option.text }))
                    end
                end
            end,
            [BlockEditor.REFRESH_EVENT] = function(element, state)
                --- @cast state BEState
                local model = state:Model()
                local value = model ~= nil and (model.values or {})[choice.field] or nil
                if value ~= nil and element.value ~= value then
                    element.value = value
                end
            end,
        },
    }
end

--- The kind switch, first in the page's first section ("This is [an ability | a
--- triggered ability]"), from the game system's BlockKindSwitch: the choice and a
--- hint. Turned off, with the reason, where the record cannot switch.
--- @param spec {label: string, hint?: string, options: {id: string, text: string}[], current: string|nil, disabled?: string, onPick: fun(element: Panel, id: string)}
--- @return Panel
local function _switchRow(spec)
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
                classes = {"beInfoIcon"},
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
local function _inputRow(row, rule)
    local spec = row.input
    --- @cast spec -nil
    local input = gui.Input{
        classes = {"beHeaderInput"},
        --set here: a style's alignment does not reach an input's own text.
        textAlignment = "topleft",
        placeholderText = spec.placeholder,
        multiline = true,
        lineType = "MultiLineNewLine",
        characterLimit = 2048,
        text = "",
        change = function(element)
            _setField(element, spec.field, element.text, T("blockeditor.change.edit", { what = spec.what or spec.field }))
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
            local shown = row.when == nil or row.when(values) == true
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
local function _headerGroup(rows)
    local children = {}
    for i, row in ipairs(rows) do
        --- @type Panel|nil the hairline above this row, hidden with it
        local rule = nil
        if i > 1 then
            rule = gui.Panel{ classes = {"beHeaderRule"}, interactable = false }
            children[#children + 1] = rule
        end
        if row.input ~= nil then
            children[#children + 1] = _inputRow(row, rule)
        else
        children[#children + 1] = gui.Panel{
            classes = {"beHeaderRow"},
            [BlockEditor.REFRESH_EVENT] = function(element, state)
                --- @cast state BEState
                local model = state:Model()
                if model == nil then
                    return
                end
                local shown = row.when == nil or row.when(model.values or {}) == true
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
                            _setField(source, slotId, value, description)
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

--- A dashed "add" row, for a list that is empty until the author adds to it.
--- @param text string
--- @return Panel
local function _addRequirementRow(text)
    return gui.Panel{
        classes = {"beAddReq"},
        linger = function(element)
            BlockEditor.Tooltip(T("blockeditor.not_yet"))(element)
        end,
        gui.Panel{ classes = {"beAddIcon"}, interactable = false },
        gui.Label{ classes = {"beAddText", "beAddReqText"}, text = text, interactable = false },
    }
end

--- The "+ add step" row under a stack: a menu of the blocks that fit it.
--- An optional section's row is the small dashed one, as in the prototype.
--- @param text string
--- @param fits string
--- @param dashed? boolean
--- @return Panel
local function _addStepRow(text, fits, dashed)
    return gui.Panel{
        classes = {dashed and "beAddReq" or "beAddRow"},
        press = function(element)
            local entries = {}
            for _, decl in ipairs(Block.All("block")) do
                --- @cast decl BlockDecl
                if decl.shelf ~= false then
                    for _, kind in ipairs(decl.fits or {}) do
                        if kind == fits then
                            entries[#entries + 1] = {
                                text = decl.label,
                                --drawn as the block it adds, as on the shelf.
                                block = decl.group,
                                click = function()
                                    element.popup = nil
                                    BEStack.Append(element, decl.id)
                                end,
                            }
                            break
                        end
                    end
                end
            end
            --only one kind of block fits ("add a requirement"): add it, no menu.
            if #entries == 1 then
                entries[1].click()
                return
            end
            BESlots.Menu(element, BESlots.MenuEntries(entries))
        end,
        gui.Panel{ classes = {"beAddIcon"}, interactable = false },
        gui.Label{ classes = {"beAddText", dashed and "beAddReqText" or nil}, text = text, interactable = false },
    }
end

--- One section: its header, then its body, on a plate of its own.
--- @param section BlockHostSection
--- @param lead? Panel drawn first in the body (the kind switch, in the first section)
--- @return Panel[]
local function _section(section, lead)
    local body = {}
    if lead ~= nil then
        body[#body + 1] = lead
    end
    if section.rows ~= nil and #section.rows > 0 then
        body[#body + 1] = _headerGroup(section.rows)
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
    if section.addText ~= nil then
        body[#body + 1] = _addRequirementRow(section.addText)
    end
    if section.stack ~= nil then
        local field = section.stack --[[@as string]]
        local stack = BEStack.Create{ ref = { field = field }, fits = section.fits or "step" }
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
            body[#body + 1] = _addStepRow(section.stackAddText, section.fits or "step", section.optional)
        end
    end

    local countFn = nil
    local emptyFn = nil
    if section.stack ~= nil then
        local listField = section.stack
        emptyFn = function(state)
            local model = state:Model()
            return model == nil or #(model[listField] or {}) == 0
        end
    end
    if section.stack ~= nil then
        local field = section.stack
        countFn = function(state)
            local model = state:Model()
            local count = model ~= nil and #(model[field] or {}) or 0
            return count == 1 and T("blockeditor.count.one_step") or T("blockeditor.count.steps", { count = count })
        end
    end

    --- @type Panel
    local content
    content = gui.Panel{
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
        data = { sectionId = section.id },
    }
    header:SetClass("beSecHeadPlate", true)
    --the section on its own plate; the plate's edge does the rule's work.
    local when = section.when
    return {
        gui.Panel{
            classes = {"bePlate"},
            --ScrollTo finds a section by this.
            data = { sectionId = section.id },
            --a section shown only for some records hides whole.
            [BlockEditor.REFRESH_EVENT] = when ~= nil and function(element, state)
                local model = state:Model()
                local ok, shown = pcall(when, model ~= nil and model.values or {})
                element:SetClass("collapsed", ok and shown == false)
            end or nil,
            header,
            content,
        },
    }
end

--- The box "Paste ability text..." opens: the text goes to the host's reader,
--- which fills the record (one undo step); its report shows under the box.
--- @param pill Panel the pill clicked (the box opens from it)
--- @param paste fun(model: table, text: string): string
local function _openPasteBox(pill, paste)
    --- @type Input
    local input
    --- @type Label
    local status
    local box = gui.Panel{
        classes = {"framedPanel", "bePasteBox"},
        interactable = true,
        swallowPress = true,
        gui.Label{ classes = {"beAmountTitle"}, text = T("blockeditor.paste.title"), interactable = false },
        gui.Label{ classes = {"bePasteHelp"}, text = T("blockeditor.paste.help"), interactable = false },
        (function()
            input = gui.Input{
                classes = {"bePasteInput"},
                lineType = "MultiLineNewLine",
                placeholderText = T("blockeditor.paste.placeholder"),
                text = "",
            }
            return input
        end)(),
        (function()
            status = gui.Label{ classes = {"bePasteHelp"}, text = "", interactable = false }
            return status
        end)(),
        gui.Panel{
            classes = {"bePasteRow"},
            gui.Button{
                classes = {"sizeS"},
                width = "auto",
                hpad = 12,
                halign = "left",
                text = T("blockeditor.paste.build"),
                click = function(element)
                    local text = input.text or ""
                    local report = nil
                    BlockEditor._fireControllerEvent(pill, "editorChange", T("blockeditor.change.paste"), function(state)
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

--For the title bar's "Paste text" button: the same box.
BEPage.OpenPasteBox = _openPasteBox
--the side panel draws a host's card rows with the same rows the page uses.
BEPage.HeaderGroup = _headerGroup

--- "Quick start", above the page while the record has no steps: a section like
--- the others (a header on a plate) with ordinary buttons: "Paste ability
--- text..." when the host reads text, then the host's starters. Each fills
--- the record as one undo step.
--- @param templates BlockTemplates
--- @return Panel
local function _templates(templates)
    local buttons = {}
    --- A button in the title bar's style (Paste text, Undo).
    local function Button(text, click, tooltip)
        buttons[#buttons + 1] = gui.Button{
            classes = {"sizeS"},
            width = "auto",
            hpad = 12,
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
        local paste = templates.paste --[[@as fun(model: table, text: string): string]]
        Button(T("blockeditor.paste.pill"), function(element)
            _openPasteBox(element, paste)
        end, T("blockeditor.paste.help"))
    end
    --- @type {button: Panel, when: fun(values: table): boolean}[] starters shown only for some records
    local limited = {}
    for _, item in ipairs(templates.items) do
        local apply = item.apply
        Button(item.text, apply ~= nil and function(element)
            BlockEditor._fireControllerEvent(element, "editorChange", T("blockeditor.change.start", { name = item.text }), function(state)
                --- @cast state BEState
                local model = state:Model()
                if model ~= nil then
                    apply(model)
                    BEState.AssignUids(model)
                end
            end)
        end or nil, apply == nil and T("blockeditor.not_yet") or nil)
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
--- @param extra? {switch?: table} the kind switch row (see _switchRow), when the record can switch kind
--- @return Panel
function BEPage.Create(host, extra)
    local children = {}
    --"This is an ability / a triggered ability" opens the first section (What it is),
    --rather than taking a plate of its own.
    local switchRow = (extra ~= nil and extra.switch ~= nil) and _switchRow(extra.switch) or nil
    if switchRow ~= nil and #(host.sections or {}) == 0 then
        children[#children + 1] = gui.Panel{ classes = {"bePlate"}, switchRow }
        switchRow = nil
    end
    if host.kindChoice ~= nil then
        children[#children + 1] = gui.Panel{ classes = {"bePlate"}, _kindRow(host.kindChoice) }
    end
    --"Quick start" first, so a new record reads it before anything else.
    if host.templates ~= nil then
        children[#children + 1] = _templates(host.templates)
    end
    for index, section in ipairs(host.sections or {}) do
        for _, panel in ipairs(_section(section, index == 1 and switchRow or nil)) do
            children[#children + 1] = panel
        end
    end
    return gui.Panel{
        id = BEPage.DETAIL_ID,
        classes = {"beDetail"},
        width = "100%-" .. (BEStyles.ColumnWidth("EDITOR_SHELF_WIDTH") + BEStyles.ColumnWidth("EDITOR_SIDE_WIDTH")),
        vscroll = true,
        children = children,
    }
end

--- Scrolls the detail column so a section's header is at the top.
--- @param detail Panel the detail column
--- @param sectionId string
function BEPage.ScrollTo(detail, sectionId)
    local children = detail.children
    if #children == 0 then
        return
    end
    local function Top(panel)
        return panel.positionInScreenSpace.y + panel.renderedHeight / 2
    end
    local first, last = children[1], children[#children]
    local contentHeight = Top(first) - (Top(last) - last.renderedHeight) + 36
    local scrollable = contentHeight - detail.renderedHeight
    if scrollable <= 1 then
        return
    end
    for _, child in ipairs(children) do
        if child.data ~= nil and child.data.sectionId == sectionId then
            local offset = Top(first) - Top(child)
            detail.vscrollPosition = math.max(0, math.min(1, 1 - offset / scrollable))
            return
        end
    end
end
