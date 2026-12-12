local mod = dmhub.GetModLoading()

--[[
    BESidePanel: the right column. The ability as the game shows it (the
    Codex's own tooltip, drawn from the copy the editor would save) over the
    checks (the host's checks(model): a coloured dot and a sentence each),
    both redrawn after every change.

    A host can also give a printed-style card (BlockCard); it is drawn when the
    game's tooltip cannot draw the record. It keeps a printed layout on fixed
    paper and ink, as the block colours are fixed: a ruled header with diamond
    marks, two-column rows with icons, and a mark beside each tier (the host's
    tierMarks in its tierMarkFont, else the tier's number).
]]

local T = UIText.T

--- @class BESidePanel
BESidePanel = {}

--- The Codex tooltip's width in the side column: the column less its own edge (12
--- each side), the card plate's (32 left, 8 right) and its border. Worked out when
--- drawn, since the column grows with Font Size while the icon rail is off.
--- @return number
local function SideCardWidth()
    return BEStyles.ColumnWidth("EDITOR_SIDE_WIDTH") - 66
end

local CARD = {
    FONT = "Book",
    TEXT_SIZE = 14,
    --the text inside a chip or a box, smaller so the outline fits the line.
    SMALL_TEXT_SIZE = 11,
    TITLE_SIZE = 19,
    MARK = 10,
    TIER_MARK_WIDTH = 46,
    --a host's tier marks are glyphs (BlockCard.tierMarkFont), drawn large like the book's.
    TIER_GLYPH_SIZE = 26,
}

--- One line of card text in the book font.
--- @param args table gui.Label fields
--- @return Panel
local function CardText(args)
    args.classes = args.classes or {"beCardText"}
    --inline: MergeStyles swaps a font name it does not know for the default.
    args.fontFace = CARD.FONT
    args.fontSize = args.fontSize or CARD.TEXT_SIZE
    args.width = args.width or "100%"
    return gui.Label(args)
end

--- A card line: a row that lights under the pointer.
--- @param children Panel[]
--- @param args? table extra gui.Panel fields
--- @return Panel
local function Line(children, args)
    local options = {
        classes = {"beCardLine"},
        width = "100%",
        height = "auto",
        flow = "horizontal",
        valign = "top",
        children = children,
    }
    for field, value in pairs(args or {}) do
        options[field] = value
    end
    return gui.Panel(options)
end

--- One side of a two-column card row, with its icon if it has one.
--- @param text string
--- @param icon? string a Phosphor name
--- @param bold? boolean
--- @param right boolean
--- @return Panel
local function RowCell(text, icon, bold, right)
    local children = {}
    if icon ~= nil then
        children[#children + 1] = gui.Panel{
            classes = {"beCardIcon"},
            bgimage = "phosphor/" .. icon .. ".png",
            interactable = false,
        }
    end
    children[#children + 1] = CardText{
        width = "auto",
        maxWidth = icon ~= nil and 120 or 150,
        textWrap = true,
        bold = bold or nil,
        text = text,
        interactable = false,
    }
    return gui.Panel{
        width = "auto",
        height = "auto",
        flow = "horizontal",
        halign = right and "right" or "left",
        valign = "top",
        children = children,
    }
end

--- A tier's text: words, chips and boxes (BlockCard.tiers) in a wrapping row.
--- @param parts (string|{chip?: string, box?: string})[]
--- @return Panel
local function TierText(parts)
    local children = {}
    for _, part in ipairs(parts) do
        if type(part) == "table" and part.box ~= nil then
            --an outlined phrase (the host decides which, e.g. a rules keyword).
            children[#children + 1] = gui.Panel{
                classes = {"beCardBox"},
                halign = "left",
                lmargin = 4,
                gui.Label{
                    classes = {"beCardText"},
                    fontFace = CARD.FONT,
                    fontSize = CARD.SMALL_TEXT_SIZE,
                    bold = true,
                    width = "auto",
                    text = part.box,
                    interactable = false,
                },
            }
        elseif type(part) == "table" then
            children[#children + 1] = gui.Panel{
                classes = {"beCardChip"},
                halign = "left",
                lmargin = 4,
                gui.Label{
                    classes = {"beCardText"},
                    fontFace = CARD.FONT,
                    fontSize = CARD.SMALL_TEXT_SIZE,
                    bold = true,
                    color = BEStyles.FIXED.PAPER,
                    width = "auto",
                    text = part.chip,
                    interactable = false,
                },
            }
        else
            for spaces, word in string.gmatch(part, "(%s*)(%S+)") do
                children[#children + 1] = CardText{
                    width = "auto",
                    halign = "left",
                    lmargin = (spaces ~= "" and #children > 0) and 4 or 0,
                    text = word,
                    interactable = false,
                }
            end
        end
    end
    return gui.Panel{
        width = "100%-" .. (CARD.TIER_MARK_WIDTH + 4),
        height = "auto",
        flow = "horizontal",
        wrap = true,
        valign = "center",
        children = children,
    }
end

--- The card for a host's description of the record.
--- @param card BlockCard
--- @return Panel
function BESidePanel.Card(card)
    local ink = BEStyles.FIXED.INK

    local marks = {}
    for i, icon in ipairs({ "diamond-fill", "diamond", "diamond-fill" }) do
        marks[i] = gui.Panel{
            classes = {"beCardMark"},
            bgimage = "phosphor/" .. icon .. ".png",
            width = CARD.MARK,
            height = CARD.MARK,
            tmargin = i == 1 and 6 or 1,
            interactable = false,
        }
    end

    local headerLines = {
        Line({ CardText{ fontSize = CARD.TITLE_SIZE, bold = true, text = card.title } }),
    }
    if card.flavor ~= nil and card.flavor ~= "" then
        headerLines[#headerLines + 1] = Line({ CardText{ text = "<i>" .. card.flavor .. "</i>" } }, {
            border = {x1 = 0, x2 = 0, y1 = 1, y2 = 0},
            borderColor = ink,
            bpad = 3,
            borderBox = true,
            bmargin = 2,
        })
    end
    for _, row in ipairs(card.rows or {}) do
        headerLines[#headerLines + 1] = Line({
            RowCell(row.left, row.leftIcon, row.bold, false),
            RowCell(row.right, row.rightIcon, row.bold, true),
        }, { tmargin = 2 })
    end

    local children = {
        gui.Panel{
            width = "100%",
            height = "auto",
            flow = "horizontal",
            valign = "top",
            bmargin = 10,
            gui.Panel{
                width = 14,
                height = "auto",
                flow = "vertical",
                valign = "top",
                children = marks,
            },
            gui.Panel{
                width = "100%-20",
                height = "auto",
                flow = "vertical",
                halign = "right",
                valign = "top",
                lpad = 6,
                borderBox = true,
                bgimage = true,
                bgcolor = "clear",
                border = {x1 = 1, x2 = 0, y1 = 0, y2 = 0},
                borderColor = ink,
                children = headerLines,
            },
        },
    }
    if card.roll ~= nil then
        children[#children + 1] = Line({ CardText{ bold = true, text = card.roll } }, { bmargin = 3 })
        --the host's marks in its glyph font; without them, the tier's number in the card font.
        local markFont = card.tierMarkFont or CARD.FONT
        local markSize = card.tierMarkFont ~= nil and CARD.TIER_GLYPH_SIZE or CARD.TITLE_SIZE
        for i, tier in ipairs(card.tiers or {}) do
            local mark = tostring(i)
            if card.tierMarks ~= nil then
                mark = card.tierMarks[i] or ""
            end
            children[#children + 1] = Line({
                gui.Label{
                    classes = {"beCardText"},
                    fontFace = markFont,
                    fontSize = markSize,
                    bold = card.tierMarkFont == nil,
                    width = CARD.TIER_MARK_WIDTH,
                    height = "auto",
                    valign = "center",
                    text = mark,
                    interactable = false,
                },
                TierText(tier.parts or {}),
            }, { tmargin = 3 })
        end
    end
    local paragraphs = card.paragraphs
    if paragraphs == nil and card.effect ~= nil then
        paragraphs = { { label = card.effect.label, text = card.effect.text } }
    end
    for i, paragraph in ipairs(paragraphs or {}) do
        local text = paragraph.text
        if paragraph.label ~= nil and paragraph.label ~= "" then
            text = string.format("<b>%s</b> %s", paragraph.label, text)
        end
        children[#children + 1] = Line({ CardText{ text = text } }, { tmargin = i == 1 and 8 or 4 })
    end

    return gui.Panel{
        classes = {"beCard"},
        lpad = 14,
        rpad = 16,
        valign = "top",
        children = children,
    }
end

--- One check: an icon for its severity (a tick, a warning sign, a cross: its shape
--- says it as well as its colour does) and a sentence.
--- @param check BlockCheck
--- @return Panel
local function Issue(check)
    return gui.Panel{
        classes = {"beIssue"},
        gui.Panel{ classes = {"beIssueDot", check.severity}, interactable = false },
        gui.Label{ classes = {"beIssueText"}, text = check.text, interactable = false },
    }
end

--the card's long text boxes: an input does not grow with its text, so its height is
--set from the lines the text needs at its width (beCardInputLong: 13 px text).
local CARD_INPUT = { CHAR_WIDTH = 6.6, LINE_HEIGHT = 18, PAD = 8, MIN = 64, MAX = 260 }

--- Sets a long card text box's height to fit its text, between three lines and
--- about twelve (past that it scrolls).
--- @param input Input
--- @param text string
local function FitCardInput(input, text)
    local width = input.selfStyle.width
    if type(width) ~= "number" then
        width = 300
    end
    local perLine = math.max(10, math.floor((width - 12) / CARD_INPUT.CHAR_WIDTH))
    local lines = 0
    for paragraph in (text .. "\n"):gmatch("(.-)\n") do
        lines = lines + math.max(1, math.ceil(#paragraph / perLine))
    end
    --one spare line, so the next words have room before the box grows.
    local height = (lines + 1) * CARD_INPUT.LINE_HEIGHT + CARD_INPUT.PAD
    input.selfStyle.height = math.max(CARD_INPUT.MIN, math.min(CARD_INPUT.MAX, height))
    --the scrollbar only once the text is longer than the box can show.
    input.verticalScrollbar = height > CARD_INPUT.MAX
end

--- Types over one line of the card where it sits: the line hides and a text
--- box takes its place. A change saves as one undo step; Escape cancels.
--- @param line Panel the card's label (or the "+ add" link)
--- @param entry {slot?: string, apply?: fun(model: BERecordModel, text: string), value: string, what: string, multiline?: boolean, placeholder?: string}
local function EditCardLine(line, entry)
    local parent = line.parent
    if parent == nil then
        return
    end
    local done = false
    --- @type Input
    local input
    local function Restore()
        done = true
        if line.valid then
            line:SetClass("collapsed", false)
        end
        if input ~= nil and input.valid then
            input:DestroySelf()
        end
    end
    local function Finish()
        if done then
            return
        end
        done = true
        local text = trim(input.text or "")
        if text == trim(entry.value or "") then
            Restore()
            return
        end
        --the side panel redraws after the change, which removes the box.
        BlockEditor.FireControllerEvent(input, "editorChange", T("blockeditor.change.set", { what = entry.what }), function(state)
            --- @cast state BEState
            local model = state:Model()
            if model ~= nil then
                model.values = model.values or {}
                if entry.apply ~= nil then
                    entry.apply(model, text)
                    --blocks an edit builds (a tier's text) need ids to be drawn.
                    BEState.AssignUids(model)
                elseif entry.slot ~= nil then
                    model.values[entry.slot] = text
                end
            end
        end)
    end
    input = gui.Input{
        --flavor and effect text: a box as wide as the card that grows with the text,
        --so the whole paragraph shows while it is typed over.
        classes = {"beCardInput", entry.multiline and "beCardInputLong" or nil},
        text = entry.value or "",
        placeholderText = entry.placeholder,
        multiline = entry.multiline == true,
        lineType = entry.multiline and "MultiLineNewLine" or "MultiLineSubmit",
        selectAllOnFocus = false,
        editlag = 0.1,
        create = function(element)
            element.hasInputFocus = true
        end,
        edit = function(element)
            --- @cast element Input
            if entry.multiline then
                FitCardInput(element, element.text or "")
            end
        end,
        submit = function()
            Finish()
        end,
        defocus = function()
            Finish()
        end,
        deselect = function()
            Finish()
        end,
        --Escape cancels the edit, not the editor window.
        captureEscape = true,
        escapePriority = EscapePriority.DMHUB_DROPDOWN,
        escape = function()
            if not done then
                Restore()
            end
        end,
    }
    if entry.multiline then
        --as wide as the line it replaces (the card's text column), and tall enough for the text.
        local width = line.renderedWidth
        --an empty line is only as wide as its "+ effect text" words: use the card's column
        --then, less the line's indent so the box stays inside the card.
        local column = parent.renderedWidth
        if type(width) == "number" and type(column) == "number" and width < column * 0.6 then
            width = column - 48
        end
        if type(width) == "number" and width > 40 then
            input.selfStyle.width = width
        end
        FitCardInput(input, entry.value or "")
    end
    line:SetClass("collapsed", true)
    local children = parent.children
    for i, child in ipairs(children) do
        if child == line then
            table.insert(children, i + 1, input)
            break
        end
    end
    parent.children = children
end

--- Splits text into words, each keeping the spaces before it, so joining them
--- gives the text back exactly.
--- @param text string
--- @return string[] words
--- @return string[] spaced the same words with their leading spaces
local function SplitWords(text)
    local words, spaced = {}, {}
    for space, word in string.gmatch(text, "(%s*)(%S+)") do
        --compared without case or punctuation, so "Weapon," still matches "Weapon".
        local bare = string.lower(string.gsub(word, "%p", ""))
        words[#words + 1] = bare ~= "" and bare or word
        spaced[#spaced + 1] = space .. word
    end
    return words, spaced
end

--- The text with every word that is not in the generated wording marked with
--- a highlight, so the author sees what their override changed. Words are
--- matched in order (longest common run), ignoring case and punctuation.
--- @param text string the wording on the card
--- @param generated string the wording the game would make
--- @param fill string the highlight colour
--- @return string
function BESidePanel.MarkChangedWords(text, generated, fill)
    local words, spaced = SplitWords(text)
    local others = SplitWords(generated)
    --lengths[i][j]: the longest common run of words[i..] and others[j..].
    local lengths = {}
    for i = #words + 1, 1, -1 do
        lengths[i] = {}
        for j = #others + 1, 1, -1 do
            if i > #words or j > #others then
                lengths[i][j] = 0
            elseif words[i] == others[j] then
                lengths[i][j] = lengths[i + 1][j + 1] + 1
            else
                lengths[i][j] = math.max(lengths[i + 1][j], lengths[i][j + 1])
            end
        end
    end
    local changed = {}
    local i, j = 1, 1
    while i <= #words do
        if j <= #others and words[i] == others[j] then
            i, j = i + 1, j + 1
        elseif j <= #others and lengths[i][j + 1] >= lengths[i + 1][j] then
            j = j + 1
        else
            changed[i] = true
            i = i + 1
        end
    end
    --one mark per run of changed words, the spaces between them included.
    local parts = {}
    for wordIndex = 1, #words do
        local piece = spaced[wordIndex]
        if changed[wordIndex] then
            local space, word = string.match(piece, "^(%s*)(.*)$")
            if not changed[wordIndex - 1] then
                piece = space .. string.format("<mark=%s>", fill) .. word
            end
            if not changed[wordIndex + 1] then
                piece = piece .. "</mark>"
            end
        end
        parts[#parts + 1] = piece
    end
    return table.concat(parts)
end

--- Opens the choices for a card line's heading ("Effect:", "Special:") under it.
--- Picking one saves it as one undo step; the slot's typed entry ("Other...")
--- types a heading of the author's own in place of the line.
--- @param label Panel the card's label
--- @param heading BlockCardHeading
local function PickCardHeading(label, heading)
    local slot = heading.slot
    local function Save(value)
        BlockEditor.FireControllerEvent(label, "editorChange", T("blockeditor.change.set", { what = heading.what }), function(state)
            --- @cast state BEState
            local model = state:Model()
            if model ~= nil then
                model.values = model.values or {}
                model.values[heading.slotId] = value
            end
        end)
    end
    local entries = {}
    local listed = false
    for _, option in ipairs(Block.SlotOptions(slot, heading.value)) do
        listed = listed or option.id == heading.value
        entries[#entries + 1] = { text = option.text, check = option.id == heading.value, click = function()
            label.popup = nil
            if option.id ~= heading.value then
                Save(option.id)
            end
        end }
    end
    local typed = slot.typed
    if typed ~= nil then
        entries[#entries + 1] = { text = typed.text, group = "typed", check = not listed, click = function()
            label.popup = nil
            EditCardLine(label, {
                value = listed and typed.start or tostring(heading.value or ""),
                what = heading.what,
                placeholder = T("blockeditor.card.heading_placeholder"),
                apply = function(model, text)
                    local accepted = typed.accept(text)
                    if accepted ~= nil then
                        model.values[heading.slotId] = accepted
                    end
                end,
            })
        end }
    end
    BESlots.Menu(label, BESlots.MenuEntries(entries))
end

--- Makes the card's text lines the host names editable where they are drawn:
--- a click types over the line. Each entry finds its label by exact text
--- (match) or by how it starts (prefix); a label is claimed once, in order, so
--- three tiers with the same words still map to tier 1, 2 and 3. An entry with
--- "empty" words that the card does not show gets a "+ add" link under it. An
--- entry with "generated" words is an override: what differs from them is highlighted.
--- @param card Panel the drawn card
--- @param entries {slot?: string, apply?: fun(model: BERecordModel, text: string), value: string, what: string, match?: string[], prefix?: string, empty?: string, multiline?: boolean, generated?: string, heading?: BlockCardHeading}[]
--- @return Panel[] links to add under the card
local function EditableCard(card, entries)
    local found = {}
    local claimed = {}
    local function Prepare(label, entry)
        found[entry] = true
        claimed[label] = true
        label:SetClass("beCardEditable", true)
        if trim(entry.value or "") == "" and entry.empty ~= nil then
            label.text = "<i>" .. entry.empty .. "</i>"
            label:SetClass("beCardEmpty", true)
        elseif entry.generated ~= nil and (entry.value or "") ~= "" then
            local text = label.text
            local value = entry.value or ""
            local at = string.find(text, value, 1, true)
            if at ~= nil then
                local marked = BESidePanel.MarkChangedWords(value, entry.generated, BEStyles.FIXED.CARD_CHANGED)
                label.text = string.sub(text, 1, at - 1) .. marked .. string.sub(text, at + #value)
            end
        end
        --a heading the author can pick ("Effect:") becomes a link on its own words:
        --pressing it opens the choices, pressing the rest still types over the text.
        local heading = entry.heading
        if heading ~= nil then
            local text = label.text
            local at = string.find(text, heading.match, 1, true)
            if at ~= nil then
                label.text = string.sub(text, 1, at - 1) .. "<link=heading>" .. heading.match .. "</link>" .. string.sub(text, at + #heading.match)
                label.links = true
            else
                heading = nil
            end
        end
        --the card drew this label with its own handlers (a keyword's tooltip):
        --add ours beside them, calling theirs first, rather than replacing them.
        local events = label.events or {}
        local ownPress, ownLinger = events.press, events.linger
        events.press = function(element, ...)
            if ownPress ~= nil then
                ownPress(element, ...)
            end
            if heading ~= nil and element.linkHovered == "heading" then
                PickCardHeading(element, heading)
            else
                EditCardLine(element, entry)
            end
        end
        events.linger = function(element, ...)
            if ownLinger ~= nil then
                ownLinger(element, ...)
            end
            local what = entry.what
            if heading ~= nil and element.linkHovered == "heading" then
                what = heading.tip or heading.what
            end
            BlockEditor.Tooltip(T("blockeditor.card.edit", { what = what }))(element)
        end
        label.events = events
    end
    local function Walk(panel)
        for _, child in ipairs(panel.children) do
            local ok, text = pcall(function() return child.text end)
            if ok and type(text) == "string" and text ~= "" then
                for _, entry in ipairs(entries) do
                    if not found[entry] and not claimed[child] then
                        local hit = entry.prefix ~= nil and string.sub(text, 1, #entry.prefix) == entry.prefix
                        for _, match in ipairs(entry.match or {}) do
                            hit = hit or text == match
                        end
                        if hit then
                            Prepare(child, entry)
                        end
                    end
                end
            end
            Walk(child)
        end
    end
    Walk(card)
    local links = {}
    for _, entry in ipairs(entries) do
        if not found[entry] and entry.empty ~= nil then
            links[#links + 1] = gui.Label{
                classes = {"beCardAdd"},
                text = entry.empty,
                press = function(element)
                    EditCardLine(element, entry)
                end,
            }
        end
    end
    return links
end

--- Builds the side column for a host.
--- @param host BlockHost
--- @return Panel
function BESidePanel.Create(host)
    return gui.Panel{
        classes = {"beSideColumn"},
        vscroll = true,
        [BlockEditor.REFRESH_EVENT] = function(element, state)
            --- @cast state BEState
            local model = state:Model()
            if model == nil then
                return
            end
            local record = state.sources[model.id]
            local children = {}
            --the preview first: the Codex tooltip when it can draw the saved copy.
            local tooltip = nil
            local saved = nil
            if record ~= nil and (host.preview ~= nil or rawget(_G, "CreateAbilityTooltip") ~= nil) then
                local ok, result = pcall(function()
                    saved = BERecordCache.Save(model, record, host)
                    local options = { width = SideCardWidth(), halign = "left", valign = "top" }
                    --a host whose records are not abilities draws its own preview (or none).
                    if host.preview ~= nil then
                        return host.preview(saved, options, model)
                    end
                    return CreateAbilityTooltip(saved, options)
                end)
                if ok then
                    tooltip = result
                else
                    dmhub.Error("BlockEditor: the ability tooltip failed: " .. tostring(result))
                end
            end
            --rows about the card itself (e.g. a toggle for the partner record), right above it.
            if host.cardRows ~= nil then
                local group = BEPage.HeaderGroup(host.cardRows)
                group:FireEventTree(BlockEditor.REFRESH_EVENT, state)
                children[#children + 1] = gui.Panel{ classes = {"bePlate"}, group }
            end
            if tooltip ~= nil then
                --the host's text lines (flavor, effect text) are typed over on the card itself.
                local parts = {}
                local links = {}
                if host.cardLines ~= nil and saved ~= nil then
                    local ok, entries = pcall(host.cardLines, saved, model)
                    --no lines (a trigger with its card off): nothing to type over, so no hint.
                    if ok and type(entries) == "table" and #entries > 0 then
                        links = EditableCard(tooltip, entries)
                        --said above the card, with a pencil, so it is read before the card is.
                        parts[#parts + 1] = gui.Panel{
                            classes = {"beCardEditHint"},
                            gui.Panel{ classes = {"beCardEditIcon"}, interactable = false },
                            gui.Label{ classes = {"beCardEditText"}, text = T("blockeditor.card.hint_edit"), interactable = false },
                        }
                    end
                end
                parts[#parts + 1] = tooltip
                for _, link in ipairs(links) do
                    parts[#parts + 1] = link
                end
                children[#children + 1] = gui.Panel{ classes = {"bePlate", "bePlateCard"}, children = parts }
            elseif host.card ~= nil then
                local ok, card = pcall(host.card, model, record)
                if ok and type(card) == "table" then
                    children[#children + 1] = gui.Panel{
                        classes = {"bePlate"},
                        BESidePanel.Card(card),
                        gui.Label{
                            classes = {"beCardHint"},
                            text = T("blockeditor.card_hint"),
                            interactable = false,
                        },
                    }
                elseif not ok then
                    dmhub.Error("BlockEditor: the host's card failed: " .. tostring(card))
                end
            end
            if host.checks ~= nil then
                local ok, checks = pcall(host.checks, model, record)
                if not ok then
                    dmhub.Error("BlockEditor: the host's checks failed: " .. tostring(checks))
                    checks = {}
                elseif type(checks) ~= "table" then
                    checks = {}
                end
                local unsaveable = BERecordCache.CountUnsaveableInModel(model, host)
                if unsaveable > 0 then
                    table.insert(checks, 1, { severity = "danger", text = UIText.Plural("blockeditor.check.unsaveable", unsaveable) })
                end
                local cannotSave = state.cannotSave[model.id]
                if cannotSave ~= nil then
                    table.insert(checks, 1, { severity = "danger", text = T("blockeditor.check.cannot_save", { reason = cannotSave }) })
                end
                local header = BEStyles.SectionHeader{
                    rule = false,
                    title = T("blockeditor.side.checks"),
                    count = tostring(#checks),
                }
                header:SetClass("beSecHeadPlate", true)
                --the checks gather on one plate.
                local plate = { header }
                --one sentence first: ready, or how many things stop it saving well.
                local toFix = 0
                for _, check in ipairs(checks) do
                    if check.severity == "danger" then
                        toFix = toFix + 1
                    end
                end
                if toFix == 0 then
                    --nothing to fix: one green tick, like any other check.
                    plate[#plate + 1] = Issue({ severity = "success", text = T("blockeditor.check.ready") })
                else
                    plate[#plate + 1] = gui.Label{
                        classes = {"beStatusLine", "danger"},
                        text = UIText.Plural("blockeditor.check.to_fix", toFix),
                        interactable = false,
                    }
                end
                for _, check in ipairs(checks) do
                    plate[#plate + 1] = Issue(check)
                end
                children[#children + 1] = gui.Panel{ classes = {"bePlate"}, children = plate }
            end
            element.children = children
        end,
    }
end
