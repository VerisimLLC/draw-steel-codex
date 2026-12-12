local mod = dmhub.GetModLoading()

--BESlots: a sentence drawn as a wrapping row of words. Each word the author
--can change is its own small panel; clicking it opens the picker for that
--slot's kind. Blocks only declare slots: all the controls are drawn here.

local T = UIText.T

--- @class BESlots
BESlots = {}

--- The words of a text, each with whether a space came before it.
--- @param text string
--- @return {word: string, spaced: boolean}[], boolean trailingSpace
local function SplitWords(text)
    local result = {}
    for spaces, word in string.gmatch(text, "(%s*)(%S+)") do
        result[#result + 1] = { word = word, spaced = spaces ~= "" }
    end
    return result, string.match(text, "%s$") ~= nil
end

--- Text safe to put inside a label's rich text: an author's "<" would start a tag.
--- @param text string
--- @return string
local function EscapeMarkup(text)
    return (string.gsub(text, "<", "<noparse><</noparse>"))
end

--- The entries of a slot's picker: {text, value} pairs, "-" for a divider, and
--- {text, action} for an entry that opens a box to type in.
--- @param slot BlockSlot
--- @param value any the slot's value, for options that build on it
--- @param values? table the row's other values, for options that depend on them
--- @return table[]
local function Choices(slot, value, values)
    local result = {}
    if slot.kind == "choice" or slot.kind == "formula" then
        local group = nil
        for _, option in ipairs(Block.SlotOptions(slot, value, values)) do
            --options in groups get a line between the groups.
            if group ~= nil and option.group ~= nil and option.group ~= group then
                result[#result + 1] = "-"
            end
            group = option.group or group
            --a choice that can't be picked now stays in the list, faded, with why under it.
            --an option with no words ("no duration", shown as nothing on the block) still needs a name in the list.
            local text = option.text ~= "" and option.text or T("blockeditor.menu.none")
            result[#result + 1] = { text = text, value = option.id, disabled = option.disabled ~= nil, desc = option.disabled }
        end
        if slot.kind == "formula" then
            result[#result + 1] = "-"
            result[#result + 1] = { text = T("blockeditor.menu.formula"), action = "type" }
        elseif slot.typed ~= nil then
            --a choice that also takes a typed value ("Number..."): ticked while the value is a typed one.
            local listed = false
            for _, entry in ipairs(result) do
                listed = listed or (type(entry) == "table" and entry.value == value)
            end
            result[#result + 1] = "-"
            result[#result + 1] = { text = slot.typed.text, action = "type", typed = slot.typed, check = not listed }
        end
    elseif slot.kind == "stat" then
        for _, stat in ipairs(Block.All("stat")) do
            --- @cast stat BlockStat
            result[#result + 1] = { text = stat.words, value = stat.id }
        end
    elseif slot.kind == "test" then
        for _, test in ipairs(Block.All("test")) do
            --- @cast test BlockTest
            result[#result + 1] = { text = test.prose, value = test.id }
        end
        result[#result + 1] = "-"
        result[#result + 1] = { text = T("blockeditor.menu.build_test"), disabled = true }
    else
        result[#result + 1] = { text = T("blockeditor.menu.edit_text"), action = "type" }
    end
    return result
end

--- The word being typed over, if any: its box, the editor it is in, and how to
--- end or cancel it. Only one box is open at a time across every editor.
--- @type {input: Panel, controller: Panel|nil, finish: fun(), cancel: fun()}|nil
local g_activeEdit = nil

--- Cancels the word being typed over in one editor (its Escape, or before it
--- redraws). A box open in another editor is left alone, so a refresh of one
--- editor never throws away what the author is typing in another.
--- @param controller Panel the editor's controller panel
--- @return boolean cancelled whether that editor had an edit to cancel
function BESlots.CancelEdit(controller)
    local edit = g_activeEdit
    if edit == nil or not edit.input.valid then
        g_activeEdit = nil
        return false
    end
    if edit.controller ~= controller then
        return false
    end
    edit.cancel()
    return true
end

--a value longer than this, whose words wrap over lines, is typed in a box the
--width of the sentence, wrapping.
local LONG_TEXT = 40
--roughly how wide one character is, to size a box to the word it replaces.
local CHAR_WIDTH = 9

--- Turns a slot's words into a text box where they sit, to type its value
--- over. Enter or clicking away keeps the text; Escape puts the words back as
--- they were, and so does text the slot cannot take.
--- @param word Panel the clicked word, inside a sentence row
--- @param value any the current value
--- @param commit fun(value: any, source: Panel): boolean|nil source is the box, still inside the editor; return false when the text was not taken
--- @param start? string what the box starts with, when not the value itself (kept even if not retyped)
--- @param longText? boolean card text: always a wide box that wraps, even while the text is short or empty
local function EditInPlace(word, value, commit, start, longText)
    local row = word.parent
    local slotId = word.data ~= nil and word.data.slot or nil
    if row == nil or slotId == nil then
        return
    end
    local text = tostring(value or "")
    local shown = start or text
    local formula = word:HasClass("beWordFormula")
    --the slot's words (one slot can wrap across several), hidden while the box is up.
    local hidden = {}
    local first = nil
    for index, child in ipairs(row.children) do
        if child.data ~= nil and child.data.slot == slotId then
            hidden[#hidden + 1] = child
            first = first or index
        end
    end
    if first == nil then
        return
    end

    local done = false
    --- @type Input
    local input
    --- Puts the words back and takes the box away, saving nothing.
    local function Restore()
        done = true
        if g_activeEdit ~= nil and g_activeEdit.input == input then
            g_activeEdit = nil
        end
        if row.valid then
            for _, child in ipairs(hidden) do
                if child.valid then
                    child:SetClass("collapsed", false)
                end
            end
            if input.valid then
                input:DestroySelf()
            end
        end
    end
    local function Finish()
        if done then
            return
        end
        local typed = input.text
        if typed ~= text then
            done = true
            g_activeEdit = nil
            --the editor redraws the sentence after a change, which removes the box.
            --Text that was not taken changes nothing, so the words go back themselves.
            if commit(tonumber(typed) ~= nil and type(value) == "number" and tonumber(typed) or typed, input) == false then
                Restore()
            end
            return
        end
        Restore()
    end
    --the box takes the room its words took: when they sit on one line it is
    --their width (plus room to type), so it stays where they were.
    local oneLine = #hidden > 0
    local wordsWidth = 0
    for _, child in ipairs(hidden) do
        oneLine = oneLine and child.positionInScreenSpace.y == hidden[1].positionInScreenSpace.y
        wordsWidth = wordsWidth + child.renderedWidth
    end
    local long = longText == true or (#shown > LONG_TEXT and not oneLine)
    local width = long and "100%" or math.max(60, (#shown + 3) * CHAR_WIDTH)
    if oneLine and wordsWidth > 0 and start == nil and not long then
        width = math.max(60, wordsWidth + 12)
    end
    input = gui.Input{
        classes = {"beWordInput", formula and "beWordInputFormula" or nil},
        width = width,
        height = "auto",
        minHeight = 24,
        lmargin = first > 1 and BEStyles.SIZES.WORD_GAP or 0,
        text = shown,
        selectAllOnFocus = true,
        restoreOriginalTextOnEscape = true,
        lineType = long and "MultiLineSubmit" or "SingleLine",
        create = function(element)
            element.hasInputFocus = true
        end,
        submit = function()
            Finish()
        end,
        change = function()
            Finish()
        end,
        --Escape restores the text without a change event, so the edit ends on focus loss too.
        defocus = function()
            Finish()
        end,
        deselect = function()
            Finish()
        end,
        --above the editor window's own Escape (a dropdown's priority), so Escape cancels the edit only.
        captureEscape = true,
        escapePriority = EscapePriority.DMHUB_DROPDOWN,
        escape = function()
            if not done then
                Restore()
            end
        end,
    }
    --one box at a time: opening another ends this one as clicking away would.
    if g_activeEdit ~= nil and g_activeEdit.finish ~= nil and g_activeEdit.input.valid then
        g_activeEdit.finish()
        --ending that edit may have redrawn this row, taking the clicked word with it.
        if not row.valid or not word.valid then
            return
        end
    end
    --the editor is looked up from the clicked word: the box is not in the tree yet.
    g_activeEdit = { input = input, controller = BlockEditor.GetController(word), finish = Finish, cancel = function()
        if not done then
            Restore()
        end
    end }
    local children = {}
    for index, child in ipairs(row.children) do
        if index == first then
            children[#children + 1] = input
        end
        children[#children + 1] = child
    end
    row.children = children
    --hidden after the box is in place: the engine will not reorder a row while it shows or hides one of its words.
    for _, child in ipairs(hidden) do
        child:SetClass("collapsed", true)
    end
end

----------------------------------------------------------------------------
-- The editor's menu: every list the editor opens is this one panel, so they
-- all look and behave alike. It opens beside the clicked word, scrolls when
-- long, and gets a search box once the list is long.
----------------------------------------------------------------------------

--- One line of an editor menu.
--- @class BEMenuEntry
--- @field text string
--- @field desc? string a quiet second line under the text
--- @field search? string other words the menu's search finds it by
--- @field current? boolean the choice in use now: checked and highlighted
--- @field disabled? boolean drawn faded; a click does nothing
--- @field heading? string a group title shown above this entry when it starts a new group
--- @field divider? boolean a thin line above this entry (a numbered group starts)
--- @field block? string a block colour group: the entry adds or builds a piece, so it is drawn like a shelf block (its colour and glyph)
--- @field click? fun() what choosing it does (the menu is closed first)

--the menu's limits: the list's height before it scrolls, how many entries need a
--search box, and how many rows are drawn at once (typing narrows the rest).
local MENU = { MAX_HEIGHT = 380, SEARCH_AT = 9, MAX_ROWS = 80, ROW = 34, DESC = 20, HEADING = 30, DIVIDER = 9 }

--how often a menu looks at the arrow keys, and the keys it answers.
local MENU_KEY_POLL = 0.04
local MENU_KEYS = { UpArrow = -1, DownArrow = 1, Return = 0, KeypadEnter = 0 }

--- An invisible panel that lets the keyboard work a menu: Up and Down move a
--- highlight over its rows (any panel with the "beMenuPick" class), Enter picks the
--- highlighted row, or the first row while a search has narrowed the list. The
--- engine has no arrow-key input events, so it watches the keys.
--- @param popup fun(): Panel|nil the menu's panel, once it exists
--- @param searching? fun(): boolean whether a search is narrowing the list
--- @param typing? fun(): boolean whether the author is typing in a box of the menu that needs these keys itself
--- @return Panel
local function MenuKeys(popup, searching, typing)
    local down = {}
    local index = nil
    return gui.Panel{
        floating = true,
        width = 1,
        height = 1,
        interactable = false,
        thinkTime = MENU_KEY_POLL,
        think = function(element)
            local step = nil
            for key, dir in pairs(MENU_KEYS) do
                local pressed = dmhub.KeyPressed(key) == true
                if pressed and not down[key] then
                    step = dir
                end
                down[key] = pressed
            end
            --Enter and the arrows belong to the formula box while it is being typed in.
            if step ~= nil and not (typing ~= nil and typing()) then
                element:FireEvent("menuStep", step)
            end
        end,
        --- One key: -1 up, 1 down, 0 Enter.
        --- @param step integer
        menuStep = function(element, step)
            local panel = popup()
            if panel == nil or not panel.valid then
                return
            end
            local rows = {}
            for _, row in ipairs(panel:GetChildrenWithClassRecursive("beMenuPick")) do
                if row.valid and not row:HasClass("beMenuDisabled") and not row:HasClass("collapsed") then
                    rows[#rows + 1] = row
                end
            end
            if #rows == 0 then
                return
            end
            if step == 0 then
                local target = index ~= nil and rows[index] or nil
                if target == nil and searching ~= nil and searching() then
                    target = rows[1]
                end
                if target ~= nil and target.valid then
                    target:FireEvent("press")
                end
                return
            end
            index = index == nil and (step > 0 and 1 or #rows) or math.clamp(index + step, 1, #rows)
            for i, row in ipairs(rows) do
                row:SetClass("beMenuActive", i == index)
            end
            --keep the highlighted row in view: 1 is the top of the list, 0 the bottom.
            local scroller = rows[index].parent
            while scroller ~= nil and scroller ~= panel and not scroller:HasClass("beMenuList") and not scroller:HasClass("bePickList") do
                scroller = scroller.parent
            end
            if scroller ~= nil and scroller ~= panel and #rows > 1 then
                scroller.vscrollPosition = 1 - (index - 1) / (#rows - 1)
            end
        end,
        --a fresh list (a search narrowed it) starts with nothing highlighted.
        menuRowsChanged = function(element)
            index = nil
        end,
    }
end

--- A menu entry drawn as a block, as on the shelf: the group's colour and glyph,
--- the name, and a quieter line under it. For entries that add or build a piece
--- (a step, a test, an amount), so they look like what they put on the page.
--- @param group string a block colour group
--- @param text string
--- @param desc string|nil
--- @param press fun(element: Panel)
--- @param disabled? boolean
--- @return Panel
local function BlockRow(group, text, desc, press, disabled)
    local children = {}
    local glyph = BEStyles.Glyph(group)
    if glyph ~= nil then
        glyph:SetClass("beShelfGlyph", true)
        children[#children + 1] = glyph
    end
    children[#children + 1] = gui.Panel{
        classes = {"beMenuBlockText"},
        interactable = false,
        gui.Label{ classes = {"beShelfName"}, text = EscapeMarkup(text), interactable = false },
        desc ~= nil and desc ~= "" and gui.Label{ classes = {"beMenuBlockDesc"}, text = EscapeMarkup(desc), interactable = false } or nil,
    }
    return gui.Panel{
        classes = {"beShelfRow", "beMenuBlockRow", "beMenuPick", BEStyles.GroupClass(group), disabled and "beMenuDisabled" or nil},
        press = press,
        children = children,
    }
end

--- Where a menu opens beside the panel it came from: under it, or above it when
--- the panel is in the lower half of the screen, so a tall menu does not end up
--- squeezed back over the word (screen y counts up from the bottom).
--- @param anchor Panel
--- @return string valign
local function MenuSide(anchor)
    local root = gamehud ~= nil and gamehud.parentPanel or nil
    local low = root ~= nil and anchor.positionInScreenSpace.y < root.renderedHeight / 2
    return low and "top" or "bottom"
end

--- Shows a menu's panel beside the panel it came from, so the sentence stays in view.
--- @param anchor Panel
--- @param args {classes: string[], children: Panel[], width?: number}
local function OpenPopup(anchor, args)
    anchor.popupsInheritStyles = true
    anchor.popupPositioning = "panel"
    anchor.popup = gui.Panel{
        classes = args.classes,
        width = args.width,
        halign = "center",
        valign = MenuSide(anchor),
        interactable = true,
        swallowPress = true,
        children = args.children,
    }
end

--- Opens an editor menu beside a panel (usually the clicked word).
--- @param anchor Panel
--- @param entries BEMenuEntry[]
--- @param options? {search?: boolean, width?: number, maxHeight?: number, header?: Panel[], footer?: Panel[]} search is automatic for long lists; maxHeight is how tall the list grows before it scrolls; header and footer are extra panels above and below the list (a picker's title, its formula box)
function BESlots.Menu(anchor, entries, options)
    options = options or {}
    local searchable = options.search
    if searchable == nil then
        searchable = #entries >= MENU.SEARCH_AT
    end
    --- @type Panel
    local list
    --what the search box holds, so Enter can pick the first match.
    local query = ""
    local keys = MenuKeys(function() return anchor.valid and anchor.popup or nil end, function() return query ~= "" end)
    local function Close()
        if anchor.valid then
            anchor.popup = nil
        end
    end
    --- @param filter string lower case; "" lists everything
    local function Fill(filter)
        local rows = {}
        local shown, more = 0, 0
        local heading = nil
        for index, entry in ipairs(entries) do
            local text = tostring(entry.text or "")
            --entry.search holds other words to find it by, ones its name does not contain.
            if filter == "" or string.find(string.lower(text .. " " .. (entry.search or "")), filter, 1, true) ~= nil then
                if shown >= MENU.MAX_ROWS then
                    more = more + 1
                else
                    shown = shown + 1
                    local entryHeading = entry.heading
                    if entryHeading ~= nil and entryHeading ~= heading then
                        heading = entryHeading
                        rows[#rows + 1] = gui.Label{ classes = {"beMenuHeading"}, text = EscapeMarkup(entryHeading), interactable = false }
                    elseif entry.divider and index > 1 and filter == "" then
                        rows[#rows + 1] = gui.Panel{ classes = {"beMenuDivider"}, interactable = false }
                    end
                    local function Pick(element)
                        if entry.disabled then
                            return
                        end
                        Close()
                        if entry.click ~= nil then
                            entry.click()
                        end
                    end
                    if entry.block ~= nil then
                        rows[#rows + 1] = BlockRow(entry.block, text, entry.desc, Pick, entry.disabled)
                    else
                        rows[#rows + 1] = gui.Panel{
                            classes = {"beMenuRow", "beMenuPick", entry.disabled and "beMenuDisabled" or nil},
                            press = Pick,
                            gui.Panel{
                                classes = {"beMenuLine"},
                                interactable = false,
                                gui.Panel{ classes = {"beMenuCheck", entry.current and "beMenuChecked" or nil}, interactable = false },
                                gui.Label{ classes = {"beMenuText", entry.current and "beMenuCurrent" or nil, entry.disabled and "beMenuTextOff" or nil}, text = EscapeMarkup(text), interactable = false },
                            },
                            entry.desc ~= nil and gui.Label{ classes = {"beMenuDesc"}, text = EscapeMarkup(entry.desc), interactable = false } or nil,
                        }
                    end
                end
            end
        end
        if shown == 0 then
            rows[#rows + 1] = gui.Label{ classes = {"beMenuEmpty"}, text = T("blockeditor.menu.no_matches"), interactable = false }
        end
        if more > 0 then
            rows[#rows + 1] = gui.Label{ classes = {"beMenuEmpty"}, text = T("blockeditor.search.more", { count = more }), interactable = false }
        end
        --held at the top of the list, which keeps its height while a search narrows it.
        list.children = { gui.Panel{ classes = {"beMenuRows"}, children = rows } }
    end
    list = gui.Panel{ classes = {"beMenuList"}, vscroll = true }
    if options.maxHeight ~= nil then
        list.selfStyle.maxHeight = options.maxHeight
    end
    if searchable then
        --with a search box the list keeps one height while it is narrowed, so the
        --menu does not jump under the pointer as rows come and go.
        local height = 0
        local heading = nil
        for index, entry in ipairs(entries) do
            if index > MENU.MAX_ROWS then
                break
            end
            height = height + MENU.ROW + (entry.desc ~= nil and MENU.DESC or 0)
            if entry.heading ~= nil and entry.heading ~= heading then
                heading = entry.heading
                height = height + MENU.HEADING
            end
        end
        list.selfStyle.height = math.clamp(height, MENU.ROW * 3, options.maxHeight or MENU.MAX_HEIGHT)
    end
    Fill("")
    local children = {}
    for _, panel in ipairs(options.header or {}) do
        children[#children + 1] = panel
    end
    if searchable then
        children[#children + 1] = gui.SearchInput{
            classes = {"searchInput", "beMenuSearch"},
            --set here: the app's search box sets its own width, over any class.
            width = "100%-16",
            --the box has its own padding, which must stay inside that width.
            borderBox = true,
            placeholderText = T("blockeditor.search.placeholder"),
            --typing goes straight to the search.
            hasFocus = true,
            search = function(element, text)
                query = string.lower(trim(text or ""))
                Fill(query)
                keys:FireEvent("menuRowsChanged")
            end,
        }
    end
    children[#children + 1] = list
    for _, panel in ipairs(options.footer or {}) do
        children[#children + 1] = panel
    end
    children[#children + 1] = keys
    OpenPopup(anchor, { classes = {"beMenu"}, width = options.width, children = children })
end

--- Turns entries in the engine's context-menu form ({text, check, disabled,
--- group, click}) into editor menu entries: a change of group draws a line.
--- @param entries table[]
--- @return BEMenuEntry[]
function BESlots.MenuEntries(entries)
    local result = {}
    local group = nil
    for index, entry in ipairs(entries) do
        result[#result + 1] = {
            text = entry.text,
            current = entry.check == true,
            disabled = entry.disabled == true,
            desc = type(entry.desc) == "string" and entry.desc or nil,
            divider = index > 1 and entry.group ~= group,
            block = entry.block,
            search = entry.search,
            click = entry.click,
        }
        group = entry.group
    end
    return result
end

--- Opens a slot's picker under the clicked word.
--- @param word Panel the clicked word
--- @param slot BlockSlot
--- @param value any the current value
--- @param commit fun(value: any, source?: Panel)
--- @param values? table the row's other values, for options that depend on them
local function OpenPicker(word, slot, value, commit, values)
    local entries = {}
    local group = 1
    for _, choice in ipairs(Choices(slot, value, values)) do
        if choice == "-" then
            group = group + 1
        else
            entries[#entries + 1] = {
                text = choice.text,
                group = tostring(group),
                check = choice.check or (choice.value ~= nil and choice.value == value),
                disabled = choice.disabled,
                desc = choice.desc,
                click = function()
                    word.popup = nil
                    local typed = choice.typed
                    if typed ~= nil then
                        --the box starts with the typed value it has, else the slot's example; text
                        --the slot does not accept puts the words back.
                        EditInPlace(word, value, function(text, source)
                            local accepted = typed.accept(tostring(text))
                            if accepted == nil then
                                return false
                            end
                            return commit(accepted, source)
                        end, (choice.check and value ~= nil and tostring(value) ~= "") and tostring(value) or typed.start)
                    elseif choice.action == "type" then
                        EditInPlace(word, value, commit)
                    elseif choice.value ~= value then
                        commit(choice.value)
                    end
                end,
            }
        end
    end
    BESlots.Menu(word, BESlots.MenuEntries(entries))
end

--- A choice slot with too many options for a plain list (slot.search, e.g.
--- every monster): the editor menu with its search box, and a heading for
--- each named group (status effects, then the rest).
--- @param word Panel the clicked word
--- @param slot BlockSlot
--- @param value any
--- @param commit fun(value: any)
--- @param values? table the row's other values, for options that depend on them
local function OpenSearchPicker(word, slot, value, commit, values)
    local entries = {}
    for _, option in ipairs(Block.SlotOptions(slot, value, values)) do
        --numbered groups only order the list; named ones get a heading.
        local named = option.group
        entries[#entries + 1] = {
            text = option.text,
            heading = type(named) == "string" and named or nil,
            current = option.id == value,
            click = function()
                if option.id ~= value then
                    commit(option.id)
                end
            end,
        }
    end
    BESlots.Menu(word, entries, { search = true, width = 380 })
end

----------------------------------------------------------------------------
-- The amount picker lists the kinds of amount (a number, a stat, some math),
-- one row per kind with an example, never one row per value. The stat, sign
-- and numbers of the example are then changed on the block, each as its own word.
----------------------------------------------------------------------------

--- The names an amount can be based on, for the stat menu and the search:
--- the registered stats, Level, and the slot's own extra names.
--- @param slot BlockSlot
--- @return string[]
local function AmountNames(slot)
    local result = {}
    for _, stat in ipairs(Block.All("stat")) do
        --- @cast stat BlockStat
        result[#result + 1] = stat.words
    end
    result[#result + 1] = "Level"
    for _, name in ipairs(slot.names or {}) do
        result[#result + 1] = name
    end
    return result
end

--- The name a search is for ("agi" -> "Agility"), or nil.
--- @param slot BlockSlot
--- @param query string lower case
--- @return string|nil
local function SearchedName(slot, query)
    if query == "" then
        return nil
    end
    local names = AmountNames(slot)
    for _, name in ipairs(names) do
        if string.starts_with(string.lower(name), query) then
            return name
        end
    end
    --then a word inside a longer name ("damage" for Cast.Damage Dealt); short searches only match a start.
    if #query >= 3 then
        for _, name in ipairs(names) do
            if string.find(string.lower(name), query, 1, true) ~= nil then
                return name
            end
        end
    end
    return nil
end

--- The picker words of the host whose editor a panel is in: the game system's
--- own examples. Empty outside an editor, so every word falls back to the generic one.
--- @param element Panel
--- @return BlockPickerWords
local function PickerWords(element)
    local host = BlockEditor.GetHost(element)
    local decl = host ~= nil and host.decl or nil
    if decl ~= nil and decl.pickerWords ~= nil then
        return decl.pickerWords
    end
    return {}
end

--- The kinds an amount picker lists, for a search.
--- @param slot BlockSlot
--- @param query string lower case
--- @param words? BlockPickerWords the host's own examples (none: generic ones that use only stats and Level)
--- @return {name: string, example: string, value?: string, action?: string, words: string}[]
local function AmountKinds(slot, query, words)
    words = words or {}
    if slot.kinds ~= nil then
        local result = {}
        for _, kind in ipairs(slot.kinds) do
            result[#result + 1] = { name = kind.name, example = kind.example, value = kind.value, words = string.lower(kind.name .. " " .. kind.example) }
        end
        return result
    end
    local named = SearchedName(slot, query)
    --with no search, "A stat" fills in the game's first stat (Level when it has none).
    local stat = named or AmountNames(slot)[1]
    --"Depends on a requirement": the host's own example, else one any game can read.
    local testValue = words.testValue or "2 when Level >= 3 else 1"
    local testExample = words.testExample or T("blockeditor.amount.test_example")
    local result = {
        { name = T("blockeditor.amount.number"), example = T("blockeditor.amount.number_example"), action = "number", words = "number amount flat fixed" },
        {
            name = T("blockeditor.amount.stat"),
            example = named ~= nil and T("blockeditor.amount.stat_found", { stat = named }) or T("blockeditor.amount.stat_example", { stat = stat }),
            value = stat,
            words = "stat attribute score " .. (words.statSearch or ""),
        },
        {
            name = T("blockeditor.amount.math"),
            example = named ~= nil and T("blockeditor.amount.math_found", { stat = named }) or T("blockeditor.amount.math_example", { stat = stat }),
            value = (named or "Level") .. " + 1",
            words = "math plus minus times multiply add subtract divide half double",
        },
        { name = T("blockeditor.amount.level"), example = T("blockeditor.amount.level_example"), value = "1 + (1 when Level >= 5 else 0)", words = "level scale grows bonus " .. (words.levelSearch or "") },
        { name = T("blockeditor.amount.test"), example = testExample, value = testValue, words = "if when else choose test depends" },
    }
    if slot.dice then
        result[#result + 1] = { name = T("blockeditor.amount.dice"), example = T("blockeditor.amount.dice_example"), value = "1d6", words = "random dice roll d6 d10" }
    end
    return result
end

----------------------------------------------------------------------------
-- The pickers' shared parts: a header (the box's name and kind, a help line,
-- what it is now, a search), rows drawn as blocks with an example, and
-- "Type a formula instead" folded at the foot.
----------------------------------------------------------------------------

--- A picker's header.
--- @param args {title: string, badge: string, help?: string, who?: string, now?: string, placeholder?: string, onSearch?: fun(query: string)}
--- @return Panel
local function PickerHead(args)
    local children = {
        gui.Panel{
            classes = {"bePickTitleRow"},
            gui.Label{ classes = {"bePickTitle"}, text = args.title, interactable = false },
            gui.Label{ classes = {"bePickBadge"}, text = args.badge, interactable = false },
        },
    }
    if args.help ~= nil and args.help ~= "" then
        children[#children + 1] = gui.Label{ classes = {"bePickHelp"}, text = args.help, interactable = false }
    end
    --whose numbers a plain name reads, in a box of its own.
    if args.who ~= nil and args.who ~= "" then
        children[#children + 1] = gui.Label{ classes = {"bePickWho"}, text = T("blockeditor.picker.who", { who = EscapeMarkup(args.who) }), interactable = false }
    end
    if args.now ~= nil and args.now ~= "" then
        children[#children + 1] = gui.Label{ classes = {"beAmountNow"}, text = T("blockeditor.amount.now", { value = EscapeMarkup(args.now) }), interactable = false }
    end
    if args.onSearch ~= nil then
        local onSearch = args.onSearch --[[@as fun(query: string)]]
        children[#children + 1] = gui.SearchInput{
            classes = {"searchInput", "beAmountSearch"},
            --set here: the app's search box sets its own width, over any class.
            width = "100%",
            --the box has its own padding, which must stay inside that width.
            borderBox = true,
            placeholderText = args.placeholder,
            --typing goes straight to the search, as in every editor menu.
            hasFocus = true,
            search = function(element, text)
                onSearch(string.lower(trim(text or "")))
            end,
        }
    end
    return gui.Panel{ classes = {"bePickHead"}, children = children }
end

--- "Type a formula instead", folded at a picker's foot: a box checked as it is
--- typed, and "Use this formula", which only takes a formula that reads.
--- @param word Panel the clicked word (its popup closes on use)
--- @param value any what the box starts with
--- @param use fun(text: string)
--- @return Panel foot, fun(): boolean typing whether the author is typing in the box
local function FormulaFoot(word, value, use)
    --- @type Input
    local input
    --- @type Label
    local result
    --- @param box? Input the box that fired; setting its starting text fires edit
    --- before `input` and `result` are assigned, so neither can be assumed yet.
    --- @return boolean
    local function Check(box)
        box = box or input
        if box == nil then
            return false
        end
        local text = trim(box.text or "")
        local good = text ~= "" and Block.ParseFormula(text) ~= nil
        if result ~= nil then
            local verdict = ""
            if text ~= "" then
                verdict = T("blockeditor.formula.bad")
                if good then
                    verdict = T("blockeditor.formula.ok")
                end
            end
            result.text = verdict
            result:SetClass("bePickBad", text ~= "" and not good)
        end
        return good
    end
    input = gui.Input{
        classes = {"bePickFormula"},
        text = value ~= nil and tostring(value) or "",
        lineType = "MultiLineNewLine",
        editlag = 0.2,
        edit = function(element)
            Check(element)
        end,
    }
    result = gui.Label{ classes = {"bePickResult"}, text = "", interactable = false }
    --the box may open with a formula already in it: say at once whether it reads.
    Check(input)
    local body = gui.Panel{
        classes = {"bePickFootBody", "collapsed"},
        input,
        result,
        gui.Button{
            classes = {"sizeS"},
            width = "auto",
            hpad = 12,
            borderBox = true,
            halign = "left",
            text = T("blockeditor.formula.use"),
            click = function(element)
                if Check() then
                    word.popup = nil
                    use(trim(input.text or ""))
                end
            end,
        },
    }
    local foot = gui.Panel{
        classes = {"bePickFoot"},
        gui.Label{
            classes = {"bePickFootToggle"},
            text = "+ " .. T("blockeditor.formula.instead"),
            press = function(element)
                local open = body:HasClass("collapsed")
                body:SetClass("collapsed", not open)
                element.text = (open and "- " or "+ ") .. T("blockeditor.formula.instead")
                --the picker keeps its height: the list folds away while the formula box is
                --open, so a picker that opened upward does not grow off the top of the window.
                local picker = element.parent ~= nil and element.parent.parent or nil
                for _, child in ipairs(picker ~= nil and picker.children or {}) do
                    if child:HasClass("bePickList") then
                        child:SetClass("collapsed", open)
                    end
                end
                if open and input.valid then
                    input.hasInputFocus = true
                end
            end,
        },
        body,
    }
    return foot, function()
        return input.valid and input.hasInputFocus
    end
end

--- Opens the amount picker beside the clicked word.
--- @param word Panel the clicked word
--- @param slot BlockSlot
--- @param value any the current value
--- @param commit fun(value: any, source?: Panel) source is the box when the value was typed in place
local function OpenAmountPicker(word, slot, value, commit)
    local current = value ~= nil and tostring(value) or ""
    local pickerWords = PickerWords(word)

    --- @type Panel
    local list
    --- @param query string
    local function Fill(query)
        local rows = {}
        local named = slot.kinds == nil and SearchedName(slot, query) ~= nil
        for _, kind in ipairs(AmountKinds(slot, query, pickerWords)) do
            --a search for a stat keeps the kinds that use one; any other search filters by words.
            local shown
            if query == "" then
                shown = true
            elseif named then
                shown = string.find(kind.words, "stat", 1, true) ~= nil or string.find(kind.words, "math", 1, true) ~= nil
            else
                shown = string.find(string.lower(kind.name) .. " " .. kind.words, query, 1, true) ~= nil
            end
            if shown then
                --each kind is drawn as a block of the numbers group, its example under its name.
                rows[#rows + 1] = BlockRow("numbers", kind.name, kind.example, function(element)
                    word.popup = nil
                    if kind.action == "number" then
                        --the box starts at 1 for an amount that is not a number yet.
                        local number = tonumber(current) ~= nil and current or "1"
                        EditInPlace(word, current, commit, number)
                    elseif kind.value ~= current then
                        commit(kind.value)
                    end
                end)
            end
        end
        if #rows == 0 then
            rows[#rows + 1] = gui.Label{ classes = {"bePickNote"}, text = T("blockeditor.amount.nothing"), interactable = false }
        elseif query == "" and slot.kinds == nil then
            rows[#rows + 1] = gui.Label{ classes = {"bePickNote"}, text = T("blockeditor.amount.note"), interactable = false }
        end
        list.children = rows
    end

    list = gui.Panel{ classes = {"beAmountList", "bePickList"}, vscroll = true }
    Fill("")
    local foot, typing = FormulaFoot(word, value, function(text) commit(text) end)
    --Up, Down and Enter work the list, as in every editor menu.
    local query = ""
    local keys = MenuKeys(function() return word.valid and word.popup or nil end, function() return query ~= "" end, typing)
    local function Search(text)
        query = text or ""
        Fill(query)
        keys:FireEvent("menuRowsChanged")
    end

    local badge = T("blockeditor.amount.badge")
    if slot.dice then
        badge = T("blockeditor.amount.badge_dice")
    end
    OpenPopup(word, {
        classes = {"beMenu", "beAmountPicker"},
        children = {
            keys,
            PickerHead{
                title = slot.title or T("blockeditor.amount.title"),
                badge = badge,
                help = slot.help,
                who = slot.who,
                now = current,
                placeholder = pickerWords.amountSearch or T("blockeditor.amount.search"),
                onSearch = slot.kinds == nil and Search or nil,
            },
            list,
            foot,
        },
    })
end

--- A path into a formula tree: the keys from the root to a node.
--- @param ast BlockFormulaNode
--- @param path string[]
--- @return BlockFormulaNode|nil
local function NodeAt(ast, path)
    --- @type BlockFormulaNode|nil
    local node = ast
    for _, key in ipairs(path) do
        node = node ~= nil and node[key] or nil
    end
    return node
end

--- A copy of a formula tree with the node at path replaced.
--- @param ast BlockFormulaNode
--- @param path string[]
--- @param replacement BlockFormulaNode
--- @return BlockFormulaNode
local function Replaced(ast, path, replacement)
    if #path == 0 then
        replacement.comments = ast.comments
        return replacement
    end
    local copy = DeepCopy(ast)
    local parent = copy
    for i = 1, #path - 1 do
        parent = parent[path[i]]
    end
    local old = parent[path[#path]]
    replacement.parens = replacement.parens or (old ~= nil and old.parens or nil)
    parent[path[#path]] = replacement
    return copy
end

--- A copy of a formula tree with the part at path taken out: its "and" / "or"
--- keeps the other side, and a "not" around it goes with it.
--- @param ast BlockFormulaNode
--- @param path string[]
--- @return BlockFormulaNode|nil nil when nothing is left (the whole requirement was taken out)
local function Removed(ast, path)
    if #path == 0 then
        return nil
    end
    local parentPath = { table.unpack(path, 1, #path - 1) }
    local parent = NodeAt(ast, parentPath)
    if parent == nil then
        return ast
    end
    if parent.kind == "and" or parent.kind == "or" then
        local keep = path[#path] == "left" and parent.right or parent.left
        return Replaced(ast, parentPath, DeepCopy(keep))
    end
    return Removed(ast, parentPath)
end

--- The pieces an amount formula shows as on the block: each number, stat and
--- sign is its own piece with its own picker. Nil when the text is not a
--- formula; anything else shows as one piece typed as a formula.
--- @param text string
--- @return BlockFormulaNode|nil ast, {text: string, edit?: string, path?: string[]}[]|nil pieces
local function FormulaPieces(text)
    local ast = Block.ParseFormula(text)
    if ast == nil then
        return nil, nil
    end
    local pieces = {}
    local function Walk(node, path)
        for _ = 1, node.parens or 0 do
            pieces[#pieces + 1] = { text = "(" }
        end
        if node.kind == "num" then
            pieces[#pieces + 1] = { text = tostring(node.value), edit = "number", path = path }
        elseif node.kind == "id" and node.path ~= nil and #node.path == 1 then
            pieces[#pieces + 1] = { text = node.path[1], edit = "stat", path = path }
        elseif node.kind == "bin" and not node.unary and node.left ~= nil and node.right ~= nil then
            local left, right = { table.unpack(path) }, { table.unpack(path) }
            left[#left + 1] = "left"
            right[#right + 1] = "right"
            Walk(node.left, left)
            pieces[#pieces + 1] = { text = node.opText or node.op, edit = "sign", path = path }
            Walk(node.right, right)
        elseif node.kind == "when" and node.value ~= nil and node.condition ~= nil then
            local value, test, otherwise = { table.unpack(path) }, { table.unpack(path) }, { table.unpack(path) }
            value[#value + 1] = "value"
            test[#test + 1] = "condition"
            otherwise[#otherwise + 1] = "elseValue"
            Walk(node.value --[[@as BlockFormulaNode]], value)
            pieces[#pieces + 1] = { text = T("blockeditor.amount.if") }
            pieces[#pieces + 1] = { text = Block.PrintFormula(node.condition), edit = "formula", path = test }
            if node.elseValue ~= nil then
                pieces[#pieces + 1] = { text = T("blockeditor.amount.otherwise") }
                Walk(node.elseValue, otherwise)
            end
        else
            local copy = DeepCopy(node)
            copy.parens = nil
            pieces[#pieces + 1] = { text = Block.PrintFormula(copy), edit = "formula", path = path }
        end
        for _ = 1, node.parens or 0 do
            pieces[#pieces + 1] = { text = ")" }
        end
    end
    Walk(ast, {})
    return ast, pieces
end

--- The picker for one piece of an amount on the block.
--- @param word Panel the clicked word
--- @param slot BlockSlot
--- @param value any the slot's value
--- @param ast BlockFormulaNode the parsed value
--- @param piece {text: string, edit?: string, path?: string[]}
--- @param commit fun(value: any)
local function OpenPiecePicker(word, slot, value, ast, piece, commit)
    local path = piece.path or {}
    --- @param replacement BlockFormulaNode
    local function Put(replacement)
        commit(Block.PrintFormula(Replaced(ast, path, replacement)))
    end
    --- @param text string typed text for the piece
    --- @return boolean taken false when the text is not a formula, so the piece stays as it was
    local function PutText(text)
        local parsed = Block.ParseFormula(text)
        if parsed == nil then
            return false
        end
        Put(parsed)
        return true
    end
    if piece.edit == "number" or piece.edit == "formula" then
        EditInPlace(word, piece.text, PutText)
        return
    end
    local entries = {}
    if piece.edit == "stat" then
        for _, name in ipairs(AmountNames(slot)) do
            entries[#entries + 1] = { text = name, group = "1", check = name == piece.text, click = function()
                word.popup = nil
                if name ~= piece.text then
                    Put({ kind = "id", path = { name } })
                end
            end }
        end
    elseif piece.edit == "sign" then
        local node = NodeAt(ast, path)
        local signs = {
            { op = "+", text = T("blockeditor.amount.sign_plus") },
            { op = "-", text = T("blockeditor.amount.sign_minus") },
            { op = "*", text = T("blockeditor.amount.sign_times") },
            { op = "/", text = T("blockeditor.amount.sign_divide") },
        }
        for _, sign in ipairs(signs) do
            local op = sign.op
            entries[#entries + 1] = { text = sign.text, group = "1", check = node ~= nil and node.op == op, click = function()
                word.popup = nil
                if node ~= nil and node.op ~= op then
                    local copy = DeepCopy(node)
                    copy.op = op
                    copy.opText = nil
                    Put(copy)
                end
            end }
        end
    end
    entries[#entries + 1] = { text = T("blockeditor.amount.change"), group = "2", click = function()
        word.popup = nil
        OpenAmountPicker(word, slot, value, commit)
    end }
    BESlots.Menu(word, BESlots.MenuEntries(entries))
end

----------------------------------------------------------------------------
-- Tests (slot kind "testFormula"): a true/false formula shown as words. Each
-- part a registered test can read shows as that test's words; any other part
-- stays as its formula. Changing one part rewrites only that part.
----------------------------------------------------------------------------

--- The pieces a test formula shows as. Nil when the text does not parse.
--- piece.edit: "test" (a test's own words), "slot" (one of its values),
--- "join" (and / or / not), "formula" (a part no test reads); nil for plain text.
--- @param text string
--- @param scope? BlockTestScope what the formula's names mean (nil: as the tests expect)
--- @return BlockFormulaNode|nil ast, {text: string, edit?: string, path: string[], test?: BlockTest, values?: table, slotId?: string}[]|nil pieces
local function TestPieces(text, scope)
    local ast = Block.ParseFormula(text)
    if ast == nil then
        return nil, nil
    end
    local pieces = {}
    local function Walk(node, path)
        local test, values = Block.ReadTest(node, scope)
        if test ~= nil and values ~= nil and test.words ~= nil then
            local pseudo = { id = test.id, family = "test", group = "", label = "", sentence = {}, slots = test.slots or {} }
            for _, word in ipairs(test.words(values, scope)) do
                if type(word) == "table" and word.slot ~= nil then
                    pieces[#pieces + 1] = { text = Block.SlotText(pseudo --[[@as BlockDecl]], word.slot, values[word.slot], values), edit = "slot", path = path, test = test, values = values, slotId = word.slot }
                else
                    pieces[#pieces + 1] = { text = tostring(word), edit = "test", path = path, test = test, values = values }
                end
            end
        elseif (node.kind == "and" or node.kind == "or") and node.left ~= nil and node.right ~= nil then
            local left, right = { table.unpack(path) }, { table.unpack(path) }
            left[#left + 1] = "left"
            right[#right + 1] = "right"
            Walk(node.left, left)
            pieces[#pieces + 1] = { text = T("blockeditor.join." .. node.kind), edit = "join", path = path }
            Walk(node.right, right)
        elseif node.kind == "not" and node.operand ~= nil then
            local inner = { table.unpack(path) }
            inner[#inner + 1] = "operand"
            pieces[#pieces + 1] = { text = T("blockeditor.join.not"), edit = "join", path = path }
            Walk(node.operand, inner)
        else
            local copy = DeepCopy(node)
            copy.parens = nil
            pieces[#pieces + 1] = { text = Block.PrintFormula(copy), edit = "formula", path = path }
        end
    end
    Walk(ast, {})
    return ast, pieces
end

--- A new test for "combine" to add beside the one there: the first test the picker lists.
--- @param scope? BlockTestScope
--- @return BlockFormulaNode
local function DefaultTest(scope)
    for _, test in ipairs(Block.TestsFor(scope)) do
        if test.make ~= nil then
            local ok, node = pcall(test.make, scope)
            if ok and node ~= nil then
                return node
            end
        end
    end
    --no game system test to start from: "Level >= 1", which any game can read.
    return { kind = "cmp", op = ">=", left = { kind = "id", path = { "Level" } }, right = { kind = "num", value = "1" } }
end

--- The picker's groups of tests, in the order the tests' order gives them; a
--- scope's own tests come first, under its own heading.
--- @param query string lower case
--- @param scope? BlockTestScope
--- @return {title: string, help?: string, tests: BlockTest[]}[]
local function TestGroups(query, scope)
    local groups = {}
    local byTitle = {}
    local own = {}
    for _, test in ipairs(scope ~= nil and scope.tests or {}) do
        own[test] = true
    end
    for _, test in ipairs(Block.TestsFor(scope)) do
        --a scope's own tests share its heading, whatever group they name.
        local title = own[test] and scope ~= nil and scope.testsTitle or test.group
        --a test with no way to build it would close the picker and do nothing, so it is not offered.
        if title ~= nil and test.label ~= nil and test.make ~= nil then
            local words = string.lower(title .. " " .. test.label .. " " .. (test.search or ""))
            if query == "" or string.find(words, query, 1, true) ~= nil then
                local group = byTitle[title]
                if group == nil then
                    group = { title = title, tests = {} }
                    if own[test] and scope ~= nil then
                        group.help = scope.testsHelp
                    end
                    byTitle[title] = group
                    groups[#groups + 1] = group
                end
                --the group's line under its title: the first test that gives one.
                group.help = group.help or test.groupHelp
                group.tests[#group.tests + 1] = test
            end
        end
    end
    return groups
end

--- Opens the test picker at the pointer: "Combine tests" first, then the
--- registered tests by group, a search box and "Type a formula instead".
--- @param word Panel the clicked word
--- @param current BlockFormulaNode|nil the part being replaced (nil for an empty test)
--- @param put fun(node: BlockFormulaNode) puts a new part in its place
--- @param typeInstead fun() types the part over in place
--- @param who? string the slot's "Who:" line
--- @param scope? BlockTestScope what the formula's names mean
--- @param remove? fun() takes this part out; offered first when given
local function OpenTestPicker(word, current, put, typeInstead, who, scope, remove)
    --- @type Panel
    local list
    --each test is drawn as a block of the tests group, its example under its name.
    local function Row(name, example, pick)
        return BlockRow("tests", name, example, function(element)
            word.popup = nil
            pick()
        end)
    end
    local function Fill(query)
        local rows = {}
        --combining leads every test picker: it keeps the test that is there.
        local combine = {
            { T("blockeditor.test.all"), function() put({ kind = "and", left = current ~= nil and DeepCopy(current) or DefaultTest(scope), right = DefaultTest(scope) }) end },
            { T("blockeditor.test.any"), function() put({ kind = "or", left = current ~= nil and DeepCopy(current) or DefaultTest(scope), right = DefaultTest(scope) }) end },
            { T("blockeditor.test.not"), function() put({ kind = "not", operand = current ~= nil and DeepCopy(current) or DefaultTest(scope) }) end },
        }
        if remove ~= nil and query == "" then
            rows[#rows + 1] = Row(T("blockeditor.test.remove"), nil, remove)
        end
        local combineShown = query == "" or string.find("combine all any not and or both either", query, 1, true) ~= nil
        if combineShown then
            rows[#rows + 1] = gui.Label{ classes = {"beTestGroup"}, text = T("blockeditor.test.combine"), interactable = false }
            rows[#rows + 1] = gui.Label{ classes = {"beTestGroupHelp"}, text = T("blockeditor.test.combine_help"), interactable = false }
            for _, entry in ipairs(combine) do
                rows[#rows + 1] = Row(entry[1], nil, entry[2])
            end
        end
        for _, group in ipairs(TestGroups(query, scope)) do
            rows[#rows + 1] = gui.Label{ classes = {"beTestGroup"}, text = group.title, interactable = false }
            if group.help ~= nil then
                rows[#rows + 1] = gui.Label{ classes = {"beTestGroupHelp"}, text = EscapeMarkup(group.help), interactable = false }
            end
            for _, test in ipairs(group.tests) do
                --the label names the scope's own creatures where the scope asks.
                local label = tostring(test.label)
                for _, swap in ipairs(scope ~= nil and scope.labelWords or {}) do
                    local from = string.gsub(swap.from, "%p", "%%%0")
                    local to = string.gsub(swap.to, "%%", "%%%%")
                    label = string.gsub(label, from, to)
                end
                rows[#rows + 1] = Row(label, test.example, function()
                    local ok, node = pcall(test.make, scope)
                    if ok and node ~= nil then
                        put(node)
                    else
                        --the popup has already closed: tell the author nothing changed.
                        local controller = BlockEditor.GetController(word)
                        if controller ~= nil then
                            controller:FireEventTree("editorNotice", "failed")
                        end
                    end
                end)
            end
        end
        list.children = rows
    end
    list = gui.Panel{ classes = {"beAmountList", "bePickList"}, vscroll = true }
    --a typed formula replaces this part; one that does not read is not used.
    local foot, typing = FormulaFoot(word, current ~= nil and Block.PrintFormula(current) or "", function(text)
        local node = Block.ParseFormula(text)
        if node ~= nil then
            put(node)
        end
    end)
    --Up, Down and Enter work the list, as in every editor menu.
    local query = ""
    local keys = MenuKeys(function() return word.valid and word.popup or nil end, function() return query ~= "" end, typing)
    local children = {
        keys,
        PickerHead{
            title = T("blockeditor.test.title"),
            badge = T("blockeditor.test.badge"),
            who = who,
            placeholder = PickerWords(word).testSearch or T("blockeditor.test.search"),
            onSearch = function(text)
                query = text or ""
                Fill(query)
                keys:FireEvent("menuRowsChanged")
            end,
        },
        list,
        foot,
    }
    Fill("")
    OpenPopup(word, { classes = {"beMenu", "beAmountPicker"}, children = children })
end

--- The menu on "and" / "or" / "not": switch it, or take a part out.
--- @param word Panel
--- @param ast BlockFormulaNode
--- @param path string[]
--- @param commit fun(node: BlockFormulaNode)
local function OpenJoinMenu(word, ast, path, commit)
    local node = NodeAt(ast, path)
    if node == nil then
        return
    end
    local entries = {}
    local function Add(text, build)
        entries[#entries + 1] = { text = text, click = function()
            word.popup = nil
            commit(Replaced(ast, path, build()))
        end }
    end
    if node.kind == "and" or node.kind == "or" then
        local other = node.kind == "and" and "or" or "and"
        Add(T("blockeditor.test.switch_" .. other), function()
            local copy = DeepCopy(node)
            copy.kind = other
            copy.kwText = nil
            return copy
        end)
        Add(T("blockeditor.test.drop_second"), function() return DeepCopy(node.left) end)
        Add(T("blockeditor.test.drop_first"), function() return DeepCopy(node.right) end)
    elseif node.kind == "not" then
        Add(T("blockeditor.test.drop_not"), function() return DeepCopy(node.operand) end)
    end
    BESlots.Menu(word, BESlots.MenuEntries(entries))
end

--- The editor for one value of a test: a choice opens its menu, anything else
--- is typed over in place.
--- @param word Panel
--- @param piece table a "slot" piece
--- @param ast BlockFormulaNode
--- @param commit fun(node: BlockFormulaNode, source?: Panel)
--- @param scope? BlockTestScope
--- @param change fun() opens the test picker to swap this requirement for another
--- @param remove fun() takes this requirement out
local function EditTestSlot(word, piece, ast, commit, scope, change, remove)
    local test = piece.test --[[@as BlockTest]]
    local slot = (test.slots or {})[piece.slotId] or { kind = "text" }
    --- @return boolean taken false when the test could not take the value
    local function Put(value, source)
        local values = DeepCopy(piece.values)
        values[piece.slotId] = value
        local ok, node = pcall(test.write, values, NodeAt(ast, piece.path), scope)
        if ok and node ~= nil then
            commit(Replaced(ast, piece.path, node), source)
            return true
        end
        dmhub.Error("BlockEditor: a test could not be rewritten: " .. tostring(node))
        return false
    end
    if slot.kind == "choice" then
        local entries = {}
        for _, option in ipairs(Block.SlotOptions(slot, piece.values[piece.slotId], piece.values)) do
            entries[#entries + 1] = { text = option.text, check = option.id == piece.values[piece.slotId], click = function()
                word.popup = nil
                if option.id ~= piece.values[piece.slotId] then
                    Put(option.id)
                end
            end }
        end
        --the value is not the only thing to change: the whole requirement can be swapped or taken out.
        entries[#entries + 1] = { text = T("blockeditor.test.change"), group = "requirement", click = function()
            word.popup = nil
            change()
        end }
        entries[#entries + 1] = { text = T("blockeditor.test.remove"), group = "requirement", click = function()
            word.popup = nil
            remove()
        end }
        BESlots.Menu(word, BESlots.MenuEntries(entries))
        return
    end
    EditInPlace(word, piece.values[piece.slotId] or "", Put)
end

--For tests/block_test_picker_test.lua: the reading of a test formula without drawing it.
BESlots._testPieces = TestPieces
BESlots._testGroups = TestGroups

--For tests/block_amount_test.lua: the picker's logic without drawing it.
BESlots._amountKinds = AmountKinds
BESlots._formulaPieces = FormulaPieces
BESlots._replaced = Replaced

--the word that last lit its row's slot, by row. Moving the pointer from one word of a
--slot to the next sends "hover" to the new word before "dehover" to the old one, so a
--word clears the light only while it is still the one that lit it.
--- @type table<Panel, Panel>
local g_litBy = setmetatable({}, { __mode = "k" })

--- Lights every word of one slot together, so a slot that wraps across lines
--- reads as one thing under the pointer.
--- @param row Panel the sentence row
--- @param slotId string|nil nil clears
--- @param source? Panel the word under the pointer that lit it
local function LightSlot(row, slotId, source)
    g_litBy[row] = slotId ~= nil and source or nil
    for _, child in ipairs(row.children) do
        local data = child.data
        if data ~= nil and data.slot ~= nil then
            child:SetClass("beWordHot", slotId ~= nil and data.slot == slotId)
        end
    end
end

--- The pointer left a word: clears its row's light unless another word lit it since.
--- @param word Panel
local function UnlightSlot(word)
    local row = word.parent
    if row ~= nil and g_litBy[row] == word then
        LightSlot(row, nil)
    end
end

--- One plain word.
--- @param text string
--- @param args {gap: boolean, bold?: boolean, aside?: boolean, italic?: boolean}
--- @return Panel
local function PlainWord(text, args)
    local shown = EscapeMarkup(text)
    if args.italic or args.aside then
        shown = "<i>" .. shown .. "</i>"
    end
    return gui.Label{
        classes = {"beWordText", args.aside and "beWordAside" or nil},
        text = shown,
        bold = args.bold or nil,
        lmargin = args.gap and BEStyles.SIZES.WORD_GAP or 0,
        interactable = false,
    }
end

--- The keywords of a "many" slot, then a word that adds one. Each keyword is an
--- editable word like any other ("Melee, Strike, Weapon"); a click opens a menu
--- that removes it, so nothing depends on a hover-only control.
--- @param row table the children being built
--- @param decl BlockDecl|BlockHeaderRow
--- @param slotId string
--- @param slot BlockSlot
--- @param value any
--- @param onChange fun(slotId: string, value: any, description: string, source: Panel)
--- @param gap boolean
--- @param values? table<string, any> the row's other values, for options that depend on them
local function Chips(row, decl, slotId, slot, value, onChange, gap, values)
    local chosen = type(value) == "table" and value or {}
    for i, item in ipairs(chosen) do
        local text = Block.SlotText(decl --[[@as BlockDecl]], slotId, item, values)
        local removeText = T("blockeditor.change.remove_chip", { what = text })
        row[#row + 1] = gui.Label{
            classes = {"beWord"},
            text = EscapeMarkup(text),
            lmargin = (i > 1 or gap) and BEStyles.SIZES.WORD_GAP or 0,
            lpad = 2,
            rpad = 2,
            hover = function(element)
                element:SetClass("beWordHot", true)
            end,
            dehover = function(element)
                element:SetClass("beWordHot", false)
            end,
            press = function(element)
                BESlots.Menu(element, {
                    {
                        text = removeText,
                        click = function()
                            local remaining = table.filter(chosen, function(other) return other ~= item end)
                            onChange(slotId, remaining, removeText, element)
                        end,
                    },
                })
            end,
        }
        --a comma between keywords, as the card lists them.
        if i < #chosen then
            row[#row + 1] = PlainWord(",", { gap = false })
        end
    end

    row[#row + 1] = gui.Label{
        classes = {"beWord"},
        text = T("blockeditor.add_keyword"),
        lmargin = (#chosen > 0 or gap) and BEStyles.SIZES.WORD_GAP or 0,
        hpad = 4,
        data = { slot = slotId },
        hover = function(element)
            element:SetClass("beWordHot", true)
        end,
        dehover = function(element)
            element:SetClass("beWordHot", false)
        end,
        press = function(element)
            local entries = {}
            for _, option in ipairs(Block.SlotOptions(slot, nil, values)) do
                if not table.contains(chosen, option.id) then
                    entries[#entries + 1] = {
                        text = option.text,
                        click = function()
                            element.popup = nil
                            local list = table.shallow_copy(chosen)
                            list[#list + 1] = option.id
                            onChange(slotId, list, T("blockeditor.change.set", { what = option.text }), element)
                        end,
                    }
                end
            end
            BESlots.Menu(element, BESlots.MenuEntries(entries))
        end,
    }
end

--- One clickable word of a slot: lit together with the rest of its piece under
--- the pointer, and opening that piece's editor when pressed.
--- @param args {classes: string[], text: string, lmargin: number, pieceId: string, press: fun(element: Panel), lpad?: number, rpad?: number}
--- text is already markup (escaped); lpad and rpad are 2 when absent.
--- @return Panel
local function PieceWord(args)
    return gui.Label{
        classes = args.classes,
        text = args.text,
        lmargin = args.lmargin,
        lpad = args.lpad or 2,
        rpad = args.rpad or 2,
        data = { slot = args.pieceId },
        hover = function(element)
            LightSlot(element.parent, args.pieceId, element)
        end,
        dehover = function(element)
            UnlightSlot(element)
        end,
        press = args.press,
    }
end

--- What a slot's words are drawn from: the slot, its value and how a new value is kept.
--- @class BESlotWordsContext
--- @field slotId string
--- @field slot BlockSlot
--- @field value any the slot's value (its default when the row has none)
--- @field values table the row's values, for pickers whose options depend on them
--- @field gap boolean whether the first word follows a space
--- @field italic? boolean
--- @field empty boolean the value reads as nothing, so the placeholder shows
--- @field wordClasses string[] the classes of the slot's words
--- @field scope? BlockTestScope what a test formula's names mean
--- @field commit fun(newValue: any, source: Panel) keeps a new value as one undo step

--- Draws a test formula as words: each test's own words open the test picker,
--- its values change one at a time, and "and" / "or" / "not" join the parts.
--- @param children Panel[] the row being built
--- @param context BESlotWordsContext
--- @return boolean drawn false when the formula does not parse (it is then shown as typed)
local function AddTestPieces(children, context)
    local slot = context.slot
    local scope = context.scope
    local testAst, testPieces = TestPieces(tostring(context.value), scope)
    if testAst == nil or testPieces == nil then
        return false
    end
    --- @param node BlockFormulaNode|nil the whole new formula; nil clears the requirement
    --- @param source Panel
    local function CommitNode(node, source)
        context.commit(node ~= nil and Block.PrintFormula(node) or "", source)
    end
    --- Takes one part out (the whole requirement, when it is the only part).
    local function RemovePart(path, source)
        CommitNode(Removed(testAst, path), source)
    end
    --- Types one part over in place; a part that does not parse is not
    --- saved, and the words go back as they were. Typing it empty takes it out.
    local function TypePart(element, path, text)
        EditInPlace(element, text, function(typed, source)
            if trim(tostring(typed)) == "" then
                RemovePart(path, source)
                return true
            end
            local parsed = Block.ParseFormula(tostring(typed))
            if parsed == nil then
                dmhub.Log(T("blockeditor.test.bad_formula", { text = tostring(typed) }))
                return false
            end
            CommitNode(Replaced(testAst, path, parsed), source)
            return true
        end)
    end
    for i, piece in ipairs(testPieces) do
        local pieceClasses = {"beWord"}
        if piece.edit == "formula" then
            pieceClasses[#pieceClasses + 1] = "beWordFormula"
        elseif piece.edit == "test" or piece.edit == "join" then
            pieceClasses[#pieceClasses + 1] = "beWordTest"
        end
        children[#children + 1] = PieceWord{
            classes = pieceClasses,
            text = EscapeMarkup(piece.text),
            lmargin = (#children > 0 and (i > 1 or context.gap)) and BEStyles.SIZES.WORD_GAP or 0,
            pieceId = context.slotId .. "#" .. i,
            press = function(element)
                local current = NodeAt(testAst, piece.path)
                --the test picker for this part: swap it, take it out, or type it as a formula.
                local function Change()
                    OpenTestPicker(element, current, function(node)
                        CommitNode(Replaced(testAst, piece.path, node), element)
                    end, function()
                        TypePart(element, piece.path, current ~= nil and Block.PrintFormula(current) or "")
                    end, slot.who, scope, function()
                        RemovePart(piece.path, element)
                    end)
                end
                if piece.edit == "slot" then
                    EditTestSlot(element, piece, testAst, function(node, source) CommitNode(node, source or element) end, scope, Change, function()
                        RemovePart(piece.path, element)
                    end)
                elseif piece.edit == "join" then
                    OpenJoinMenu(element, testAst, piece.path, function(node) CommitNode(node, element) end)
                else
                    --a test's own words, or a typed part no test reads: both open the picker,
                    --so a typed formula can go back to picked requirements.
                    Change()
                end
            end,
        }
    end
    --"+ add" after an "all of" / "any of" list adds one more requirement to it.
    if testAst.kind == "and" or testAst.kind == "or" then
        children[#children + 1] = PieceWord{
            classes = {"beWord", "beWordEmpty"},
            text = T("blockeditor.test.add"),
            lmargin = BEStyles.SIZES.WORD_GAP,
            pieceId = context.slotId .. "#add",
            press = function(element)
                OpenTestPicker(element, nil, function(node)
                    CommitNode({ kind = testAst.kind, left = DeepCopy(testAst), right = node }, element)
                end, function()
                    EditInPlace(element, "", function(typed, source)
                        local parsed = Block.ParseFormula(tostring(typed))
                        if parsed == nil then
                            return false
                        end
                        CommitNode({ kind = testAst.kind, left = DeepCopy(testAst), right = parsed }, source)
                        return true
                    end)
                end, slot.who, scope)
            end,
        }
    end
    return true
end

--- Draws an amount with each number, stat and sign as its own word.
--- @param children Panel[] the row being built
--- @param context BESlotWordsContext
--- @return boolean drawn false when it is a lone number or does not parse (it is then shown as typed)
local function AddAmountPieces(children, context)
    local ast, pieces = FormulaPieces(tostring(context.value))
    --a lone number opens the kinds of amount instead.
    if ast == nil or pieces == nil or (#pieces == 1 and pieces[1].edit == "number") then
        return false
    end
    for i, piece in ipairs(pieces) do
        local pieceGap = #children > 0 and (i > 1 or context.gap)
        if piece.edit == nil then
            children[#children + 1] = PlainWord(piece.text, { gap = pieceGap, italic = context.italic })
        else
            children[#children + 1] = PieceWord{
                classes = context.wordClasses,
                text = EscapeMarkup(piece.text),
                lmargin = pieceGap and BEStyles.SIZES.WORD_GAP or 0,
                pieceId = context.slotId .. "#" .. i,
                press = function(element)
                    OpenPiecePicker(element, context.slot, context.value, ast, piece, function(newValue) context.commit(newValue, element) end)
                end,
            }
        end
    end
    return true
end

--- Whether a choice slot that also takes a typed value ("Number...") holds a
--- typed number rather than one of its listed options.
--- @param slot BlockSlot
--- @param value any
--- @param values? table the row's other values
--- @param empty boolean the slot reads as nothing
--- @return boolean
local function HoldsTypedNumber(slot, value, values, empty)
    if slot.typed == nil or empty or tonumber(tostring(value)) == nil then
        return false
    end
    for _, option in ipairs(Block.SlotOptions(slot, value, values)) do
        if tostring(option.id) == tostring(value) then
            return false
        end
    end
    return true
end

--- What pressing one of a slot's own words opens: a box to type in, a picker
--- of kinds of amount, a test picker, or the slot's options.
--- @param element Panel the pressed word
--- @param context BESlotWordsContext
local function PressSlotWord(element, context)
    local slot = context.slot
    local value = context.value
    local empty = context.empty
    local function Done(newValue, source) context.commit(newValue, source or element) end
    --an empty test opens the test picker; one that does not parse is typed over.
    if slot.kind == "testFormula" then
        if empty then
            OpenTestPicker(element, nil, function(node) Done(Block.PrintFormula(node), element) end, function()
                EditInPlace(element, "", Done)
            end, slot.who, context.scope)
        elseif Block.ParseFormula(tostring(value)) == nil then
            --a formula that does not read can be typed over, swapped for a picked requirement, or cleared.
            OpenTestPicker(element, nil, function(node) Done(Block.PrintFormula(node), element) end, function()
                EditInPlace(element, value, Done)
            end, slot.who, context.scope, function()
                Done("", element)
            end)
        else
            EditInPlace(element, value, Done)
        end
        return
    end
    --text, numbers and formulas with no suggestions are typed over in place.
    --an amount that is just a number is typed over too (any formula can be typed there).
    local loneNumber = (slot.amount or slot.kinds ~= nil) and not empty and tonumber(tostring(value)) ~= nil
    --a tier's amount (its own kinds, no pieces) is typed over whole once it has one.
    local filledKinds = slot.kinds ~= nil and not empty
    local typed = slot.kind == "text" or slot.kind == "number" or loneNumber or filledKinds
        or (slot.kind == "formula" and not slot.amount and slot.kinds == nil and #Block.SlotOptions(slot) == 0)
    --a choice that already holds a typed number (potency's "Number...") is typed
    --over straight away; its menu moves to the small "fx" beside it.
    local typedValue = HoldsTypedNumber(slot, value, context.values, empty)
    if typed then
        EditInPlace(element, empty and "" or value, Done, nil, slot.long)
    elseif typedValue then
        local accept = slot.typed.accept
        EditInPlace(element, value, function(text, source)
            local accepted = accept(tostring(text))
            if accepted == nil then
                return false
            end
            return Done(accepted, source)
        end)
    elseif slot.amount or slot.kinds ~= nil then
        OpenAmountPicker(element, slot, value, Done)
    elseif slot.search then
        OpenSearchPicker(element, slot, value, Done, context.values)
    else
        OpenPicker(element, slot, value, Done, context.values)
    end
end

--- Draws one changeable slot of a sentence: a test as words, an amount as its
--- pieces, or else its words as one outlined piece; an amount with a value
--- also gets a small "fx" that opens the kinds of amount.
--- @param children Panel[] the row being built
--- @param args {decl: BlockDecl|BlockHeaderRow, slotId: string, slot: BlockSlot, value: any, values: table, text: string, gap: boolean, italic?: boolean, onChange: fun(slotId: string, value: any, description: string, source: Panel)}
local function AddSlotWords(children, args)
    local slot = args.slot
    local value = args.value
    local slotId = args.slotId
    local words = SplitWords(args.text)
    --an optional slot that reads as nothing shows its placeholder, faint.
    local empty = #words == 0
    if empty then
        words = { { word = slot.empty or "...", spaced = false } }
    end
    local wordClasses = {"beWord"}
    --a formula slot shows in the mono font, but a plain number or an empty
    --slot reads in the sentence's own face ("Melee 1", "+ test").
    if slot.style == "formula" and not empty and tonumber(tostring(value)) == nil then
        wordClasses[#wordClasses + 1] = "beWordFormula"
    end
    if empty then
        wordClasses[#wordClasses + 1] = "beWordEmpty"
    end
    --what a test formula's names mean, from the row's other values (a trigger's event).
    local scope = nil
    if slot.kind == "testFormula" and slot.scope ~= nil then
        local ok, result = pcall(slot.scope, args.values)
        if ok then
            scope = result
        end
    end
    --- @type BESlotWordsContext
    local context = {
        slotId = slotId,
        slot = slot,
        value = value,
        values = args.values,
        gap = args.gap,
        italic = args.italic,
        empty = empty,
        wordClasses = wordClasses,
        scope = scope,
        --- @param newValue any
        --- @param source Panel the clicked word, which finds the editor
        commit = function(newValue, source)
            --a field saved as a number stays a number when the new value is one.
            if type(value) == "number" and tonumber(newValue) ~= nil then
                newValue = tonumber(newValue)
            end
            local shown = Block.SlotText(args.decl --[[@as BlockDecl]], slotId, newValue, args.values)
            args.onChange(slotId, newValue, T("blockeditor.change.set", { what = shown }), source)
        end,
    }

    local drawn = false
    if not empty and value ~= nil then
        if slot.kind == "testFormula" then
            drawn = AddTestPieces(children, context)
        end
        if not drawn and slot.amount then
            drawn = AddAmountPieces(children, context)
        end
    end
    if not drawn then
        for i, entry in ipairs(words) do
            local shown = EscapeMarkup(entry.word)
            if args.italic then
                shown = "<i>" .. shown .. "</i>"
            end
            --a slot of several words is outlined as one piece under the pointer:
            --the inner sides of its words draw no edge.
            local classes = wordClasses
            if #words > 1 then
                classes = { table.unpack(wordClasses) }
                classes[#classes + 1] = (i == 1 and "beWordFirst") or (i == #words and "beWordLast") or "beWordMid"
            end
            children[#children + 1] = PieceWord{
                classes = classes,
                text = shown,
                lmargin = (i == 1 and args.gap) and BEStyles.SIZES.WORD_GAP or 0,
                --the space between two words of one slot is padding inside
                --the fill (a label trims a trailing space), so the slot reads as one piece.
                lpad = i == 1 and 2 or 0,
                rpad = i == #words and 2 or BEStyles.SIZES.WORD_GAP,
                pieceId = slotId,
                press = function(element)
                    PressSlotWord(element, context)
                end,
            }
        end
    end
    --an amount with a value is typed over, so the kinds of amount open
    --from a small "fx" beside it.
    if (slot.amount or slot.kinds ~= nil) and not empty then
        children[#children + 1] = gui.Label{
            classes = {"beWord", "beWordFx"},
            text = "<i>fx</i>",
            lmargin = 2,
            hpad = 3,
            data = { slot = slotId },
            hover = function(element)
                LightSlot(element.parent, slotId, element)
            end,
            dehover = function(element)
                UnlightSlot(element)
            end,
            linger = function(element)
                BlockEditor.Tooltip(T("blockeditor.amount.fx_tooltip"))(element)
            end,
            press = function(element)
                OpenAmountPicker(element, slot, value, function(newValue, source) context.commit(newValue, source or element) end)
            end,
        }
    elseif HoldsTypedNumber(slot, value, args.values, empty) then
        --a typed number is typed over, so the slot's own choices open from the "fx".
        children[#children + 1] = gui.Label{
            classes = {"beWord", "beWordFx"},
            text = "<i>fx</i>",
            lmargin = 2,
            hpad = 3,
            data = { slot = slotId },
            hover = function(element)
                LightSlot(element.parent, slotId, element)
            end,
            dehover = function(element)
                UnlightSlot(element)
            end,
            linger = function(element)
                BlockEditor.Tooltip(T("blockeditor.choice.fx_tooltip"))(element)
            end,
            press = function(element)
                OpenPicker(element, slot, value, function(newValue, source) context.commit(newValue, source or element) end, args.values)
            end,
        }
    end
end

--- A sentence as a wrapping row of words.
---
--- Plain words are labels; each slot's words are clickable panels that open
--- the slot's picker. Changes go to onChange as (slotId, newValue,
--- description, source); the caller turns that into one undo step, firing it
--- from source (the clicked word, still inside the editor).
--- @param args {decl: BlockDecl|BlockHeaderRow, values: table, onChange: fun(slotId: string, value: any, description: string, source: Panel), width?: string|number, italic?: boolean}
--- @return Panel
function BESlots.SentenceRow(args)
    local decl = args.decl
    local values = args.values or {}
    local onChange = args.onChange
    local children = {}
    --whether the next word follows a space: the first word never has a gap.
    local pendingSpace = false

    for _, run in ipairs(Block.Sentence(decl --[[@as BlockDecl]], values)) do
        if run.slot == nil then
            local words, trailing = SplitWords(run.text)
            for i, entry in ipairs(words) do
                local gap = #children > 0 and (entry.spaced or (i == 1 and pendingSpace))
                children[#children + 1] = PlainWord(entry.word, {
                    gap = gap,
                    bold = run.bold,
                    aside = run.style == "aside",
                    italic = args.italic,
                })
            end
            if #words > 0 then
                pendingSpace = trailing
            elseif string.match(run.text, "%s") then
                pendingSpace = true
            end
        else
            local slotId = run.slot --[[@as string]]
            local slot = decl.slots ~= nil and decl.slots[slotId] or { kind = "text" }
            local value = values[slotId]
            if value == nil then
                value = slot.default
            end
            local gap = #children > 0 and pendingSpace
            if slot.kind == "fixed" then
                --a value shown but not edited here (an Advanced block's summary).
                for i, entry in ipairs(SplitWords(run.text)) do
                    children[#children + 1] = PlainWord(entry.word, {
                        gap = #children > 0 and (i > 1 or gap),
                        italic = args.italic,
                    })
                end
            elseif slot.kind == "many" then
                Chips(children, decl, slotId, slot, value, onChange, gap, values)
            else
                AddSlotWords(children, {
                    decl = decl,
                    slotId = slotId,
                    slot = slot,
                    value = value,
                    values = values,
                    text = run.text,
                    gap = gap,
                    italic = args.italic,
                    onChange = onChange,
                })
            end
            pendingSpace = false
        end
    end

    return gui.Panel{
        classes = {"beSentence"},
        width = args.width or "100%",
        children = children,
    }
end
