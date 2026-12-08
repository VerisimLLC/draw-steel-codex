local mod = dmhub.GetModLoading()

--Styles for the Block Editor. Two kinds of colour live here, on purpose:
--chrome (window, columns, menus) uses @tokens, so a colour scheme recolours it;
--blocks, the book card and text on blocks are FIXED, because a block's colour
--says what kind of block it is.

--- @class BEStyles
BEStyles = {}

BEStyles.SIZES = {
    -- Columns: the detail column takes what the other two leave
    COLUMN_GAP = 8,
    COLUMN_PAD = 8,

    -- Blocks. "sp" scales with the Font Size setting; "em" also with the font.
    BLOCK_FONT_SIZE = 15,
    BLOCK_RADIUS = 5,
    BLOCK_GAP = 4,
    GLYPH = "14sp",
    GLYPH_GAP = 8,
    --Room the block text leaves for the glyph (14sp at 140% plus the gap).
    --A fixed offset, because "available" text gets no width while an
    --auto-height block measures itself and wraps one letter per line.
    BLOCK_TEXT_INSET = 30,

    -- The ring round a selected block
    SELECTED_RING = 2,

    -- The editor window
    EDITOR_WIDTH = 1480,
    EDITOR_HEIGHT = 900,
    EDITOR_SHELF_WIDTH = 330,  -- wide enough for long block names
    EDITOR_SIDE_WIDTH = 420,   -- room for the Codex ability tooltip (crowds below about 350) on its plate
    EDITOR_PAGE_MIN_WIDTH = 300, -- the page column between them is never squeezed below this
    WORD_FONT = 16,          -- a block's sentence
    WORD_GAP = 4,            -- the space between two words
    GRIP = 16,
    GEAR = 16,
    --Room a sentence leaves for the grip, glyph and gear beside it. A fixed
    --offset, for the same reason as BLOCK_TEXT_INSET.
    SENTENCE_INSET = 74,
    TAG_INSET = 46,          -- and for a "Text" tag
    TIER_LABEL = 110,
    SHELF_ROW = 32,
    SLIVER_REST = 2,
    SLIVER_HINT = 12,
    SLIVER_OPEN = 34,
}

--Colours that never follow the theme: plain hexes, used as they are.
BEStyles.FIXED = {
    BLOCK_TEXT = "#ffffff",
    BLOCK_EDGE = "#00000059",
    -- A block whose group has no colour of its own.
    BLOCK_PLAIN = "#5b564e",
    -- The shadow under the copy of a block that follows the pointer.
    GHOST_SHADOW = "#000000a0",
    NO_FIT_EDGE = "#ffffffcc",
    -- The book-style ability card
    PAPER = "#fdfcf8",
    INK = "#141414",
    -- The fill behind a changeable word, for <mark=...> in a sentence label.
    -- <mark> draws OVER the text, so these stay translucent.
    WORD_REST = "#00000055",
    WORD_HOVER = "#ffffff70",
    CHIP = "#14141438",
    -- A changeable word in the editor: a solid line under it and a faint dark wash,
    -- so it reads as changeable on every block colour (a dotted line alone was hard
    -- to see); a light outlined fill under the pointer or while its menu is open.
    WORD_EDGE = "#ffffffd9",
    WORD_FILL_REST = "#00000030",
    WORD_FILL_HOT = "#ffffff2e",
    WORD_EDGE_HOT = "#ffffffb3",
    -- A word being typed over: a dark inset with white text, as the app's own
    -- inputs are (the engine's dark selection highlight is unreadable on white).
    INPUT_FILL = "#00000080",
    INPUT_TEXT = "#ffffff",
    INPUT_EDGE = "#ffffffcc",
    ASIDE_TEXT = "#ffffffc7",
    TAG_EDGE = "#ffffff8c",
    GRIP_REST = "#ffffff8c",
    ROW_RULE = "#00000047",
    CARD_HOVER = "#8c6a2426",
    -- Words of a card line the author typed over that differ from the generated wording.
    CARD_CHANGED = "#e4b45a52",
}

--How much brighter a block is under the pointer (0-1, towards white).
local HOVER_LIGHTEN = 0.08

--- A column's width (a SIZES entry) with the Font Size setting applied. With the
--- icon rail off the engine enlarges text only, so the fixed-width columns grow by
--- the same share; with it on the whole window zooms and the width is as written.
--- @param name string "EDITOR_SHELF_WIDTH" or "EDITOR_SIDE_WIDTH"
--- @return number
function BEStyles.ColumnWidth(name)
    local width = tonumber(BEStyles.SIZES[name]) or 0
    local iconRail = false
    pcall(function()
        iconRail = dmhub.GetSettingValue("iconrail") == true
    end)
    if iconRail then
        return width
    end
    --never narrower than written: a Font Size under 100% keeps the columns as they are.
    local scale = rawget(_G, "ThemeEngine") ~= nil and tonumber(ThemeEngine.GetAccessibility().scale) or 1
    return math.floor(width * math.max(1, scale))
end

--- A hex colour moved towards white, for a block's hover state. An inline
--- bgcolor would beat a hover rule, so hover colours are worked out up front.
--- @param hex string "#rrggbb"
--- @param amount number 0 (unchanged) to 1 (white)
--- @return string "#rrggbb"
function BEStyles.Lighten(hex, amount)
    local red, green, blue = string.match(hex, "^#(%x%x)(%x%x)(%x%x)")
    if red == nil then
        return hex
    end
    local function Channel(text)
        local value = tonumber(text, 16) or 0
        return math.floor(value + (255 - value) * amount + 0.5)
    end
    return string.format("#%02x%02x%02x", Channel(red), Channel(green), Channel(blue))
end

--- The class that gives a panel a group's colour (with "beBlock").
--- @param groupId string
--- @return string
function BEStyles.GroupClass(groupId)
    return "beGroup-" .. groupId
end

--- @class BEBlockColor
--- @field color string the group's colour, "#rrggbb"
--- @field hover string its colour under the pointer
--- @field glyph nil|string the Phosphor icon name, if the group has one

--- The colour table both editors read: one entry per Block group, by group
--- id. Built from Block.All("group") each call, so groups from later mods count.
--- @return table<string, BEBlockColor>
function BEStyles.BlockColors()
    local result = {}
    for _, group in ipairs(Block.All("group")) do
        --- @cast group BlockGroup
        result[group.id] = {
            color = group.color,
            hover = BEStyles.Lighten(group.color, HOVER_LIGHTEN),
            glyph = group.glyph,
        }
    end
    return result
end

--- The chrome: everything that follows the colour scheme.
--- @return table[]
local function ChromeStyles()
    return {
        -- A list that takes drops. The engine adds drag-target classes to it
        -- (DefaultStyles paints those accent at priority 5); these keep its
        -- own look and only edge it while the dragged block is over it.
        {
            selectors = {"beDropArea"},
            bgimage = true,
            bgcolor = "@bg",
            border = 1,
            borderColor = "@border",
            cornerRadius = 6,
        },
        {
            selectors = {"beDropArea", "drag-target"},
            bgcolor = "@bg",
            borderColor = "@border",
            priority = 10,
        },
        {
            selectors = {"beDropArea", "drag-target-hover"},
            bgcolor = "@bg",
            borderWidth = 1,
            borderColor = "@accent",
            priority = 10,
        },
    }
end

--- How see-through a plate is, as the character sheet's (HeroSheetTheme.PLATE_SEE).
local PLATE_SEE = 0.86

--- A plate's fill: the theme's background, a little see-through while the
--- "UI blur" setting is on and high contrast is off (solid otherwise), as the
--- character sheet's plates are.
--- @return string
local function PlateColor()
    --outside the app (the tests) there is no theme to resolve.
    if rawget(_G, "ThemeEngine") == nil or rawget(_G, "dmhub") == nil then
        return "@bg"
    end
    local bg = ThemeEngine.ResolveTokens("@bg")
    if type(bg) ~= "string" or string.sub(bg, 1, 1) ~= "#" or #bg < 7 then
        return "@bg"
    end
    local seeThrough = dmhub.GetSettingValue("graphics:uiblur") ~= false and not ThemeEngine.GetAccessibility().highContrast
    local alpha = seeThrough and PLATE_SEE or 1
    return string.sub(bg, 1, 7) .. string.format("%02X", math.floor(alpha * 255 + 0.5))
end

--- The editor's chrome: window, title bar, section
--- columns, section headers, add rows, slivers, shelf and checks.
--- @return table[]
local function EditorChromeStyles()
    local SIZES = BEStyles.SIZES
    local FIXED = BEStyles.FIXED
    local plateColor = PlateColor()
    return {
        {
            selectors = {"beWindow"},
            bgimage = true,
            bgcolor = "@bg",
            border = 1,
            borderColor = "@borderSolid",
            cornerRadius = 10,
            flow = "vertical",
        },
        --inside another editor (the ability editor's Simple tab): no frame of its own.
        {
            selectors = {"beEmbedded"},
            bgcolor = "clear",
            flow = "vertical",
        },
        --the line under the title bar about other people's changes.
        {
            selectors = {"beNotice"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            bgimage = true,
            bgcolor = "@bg",
            border = {x1 = 0, x2 = 0, y1 = 1, y2 = 0},
            borderColor = "@warning",
            hpad = 14,
            vpad = 6,
            borderBox = true,
        },
        {
            selectors = {"label", "beNoticeText"},
            width = "auto",
            height = "auto",
            maxWidth = 900,
            valign = "center",
            halign = "left",
            fontSize = 15,
            color = "@warning",
            textWrap = true,
            rmargin = 16,
        },
        {
            selectors = {"beNoticeChoice"},
            valign = "center",
            halign = "left",
            rmargin = 8,
        },
        {
            selectors = {"beEditorTitleBar"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            bgimage = true,
            gradient = "@barTrack",
            border = {x1 = 0, x2 = 0, y1 = 1, y2 = 0},
            borderColor = "@borderSolid",
            lpad = 14,
            rpad = 14,
            tpad = 10,
            borderBox = true,
        },
        --a later rule, so its padding wins over the title bar's.
        -- The window's minimize button, beside its close button.
        {
            --the kind switch, first in the page's first section, and why it is off.
            selectors = {"beSwitchBox"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            bmargin = 10,
        },
        {
            selectors = {"label", "beSwitchHint"},
            width = "100%",
            height = "auto",
            textWrap = true,
            fontSize = 13,
            color = "@fgMuted",
            lmargin = 4,
            tmargin = 2,
        },
        {
            --the mark beside Save: muted when saved, the accent while unsaved.
            selectors = {"label", "beSaveMark"},
            width = "auto",
            height = "auto",
            valign = "center",
            rmargin = 8,
            fontSize = 13,
            color = "@fgMuted",
        },
        {
            selectors = {"label", "beSaveMark", "beUnsaved"},
            color = "@accent",
            bold = true,
        },
        {
            --Save stands out while there is something to save (a steady mark, not a flash).
            selectors = {"beSaveButton", "beSaveUnsaved"},
            borderColor = "@accent",
            borderWidth = 2,
        },
        {
            selectors = {"beMinimize"},
            width = 18,
            height = 18,
            valign = "center",
            rmargin = 12,
            bgimage = "phosphor/minus-bold.png",
            bgcolor = "@fg",
        },
        {
            selectors = {"beMinimize", "hover"},
            bgcolor = "@fgStrong",
        },
        {
            selectors = {"beMinimize", "beMinimized"},
            bgimage = "phosphor/frame-corners.png",
        },
        {
            selectors = {"beEditorTitleBar", "beEmbeddedBar"},
            tpad = 4,
            bpad = 4,
            borderBox = true,
        },
        {
            selectors = {"label", "beEditorTitle"},
            width = "auto",
            height = "auto",
            valign = "bottom",
            fontSize = 22,
            bold = true,
            color = "@fgStrong",
            bmargin = 10,
            rmargin = 18,
        },
        {
            selectors = {"label", "beToolLabel"},
            width = "auto",
            height = "auto",
            valign = "center",
            fontFace = "@input",
            fontSize = 13,
            color = "@fgMuted",
            rmargin = 8,
        },


        -- The three columns.
        --clear: the window's own backdrop (frosted in the ability dialog) shows between the plates.
        {
            selectors = {"beColumns"},
            width = "100%",
            height = "100% available",
            flow = "horizontal",
        },
        {
            selectors = {"beDetail"},
            height = "100%",
            flow = "vertical",
            lpad = 18,
            rpad = 18,
            tpad = 6,
            bpad = 30,
            borderBox = true,
        },
        --the shelf's column holds one plate, inset so the backdrop shows round it.
        {
            selectors = {"beShelfDock"},
            width = BEStyles.ColumnWidth("EDITOR_SHELF_WIDTH"),
            height = "100%",
            flow = "vertical",
            tpad = 12,
            bpad = 12,
            borderBox = true,
        },
        {
            selectors = {"beShelfColumn"},
            width = "100%",
            height = "100%",
            flow = "vertical",
            bgimage = true,
            bgcolor = plateColor,
            border = 1,
            borderColor = "@borderSolid",
            cornerRadius = 10,
        },
        {
            selectors = {"beSideColumn"},
            width = BEStyles.ColumnWidth("EDITOR_SIDE_WIDTH"),
            height = "100%",
            flow = "vertical",
            lpad = 12,
            rpad = 12,
            bpad = 12,
            borderBox = true,
        },
        -- A plate: one part of the editor on its own see-through card, as the
        -- character sheet's parts are, with the backdrop showing between plates.
        {
            selectors = {"bePlate"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            halign = "left",
            valign = "top",
            bgimage = true,
            bgcolor = plateColor,
            border = 1,
            borderColor = "@borderSolid",
            cornerRadius = 10,
            hpad = 16,
            vpad = 12,
            borderBox = true,
            tmargin = 12,
        },
        --the card's plate: a narrow edge, so the card keeps the width it needs; more
        --on the left, where the ability card draws a strip just outside itself.
        {
            selectors = {"bePlateCard"},
            lpad = 32,
            rpad = 8,
            vpad = 8,
            borderBox = true,
        },
        --a section's header at the top of its plate: the plate's edge sets it apart.
        --(a priority over beSecHead, which comes later in this list.)
        {
            selectors = {"beSecHeadPlate"},
            height = 22,
            tmargin = 0,
            bmargin = 6,
            priority = 12,
        },

        -- The "i" beside a control: its hint shows on hover. The same near-white as an
        -- editable word's underline, so it shows on the gold plates as well as the dark ones.
        {
            selectors = {"beInfoIcon"},
            width = 20,
            height = 20,
            halign = "left",
            valign = "center",
            lmargin = 10,
            bgimage = "phosphor/info.png",
            bgcolor = FIXED.WORD_EDGE,
        },
        {
            selectors = {"beInfoIcon", "hover"},
            bgcolor = FIXED.BLOCK_TEXT,
        },
        --the same "i" on a theme plate (beside the kind switch): it follows the theme's
        --text there, since near-white disappears on a light theme.
        {
            selectors = {"beInfoIcon", "beInfoIconPlate"},
            bgcolor = "@fgMuted",
        },
        {
            selectors = {"beInfoIcon", "beInfoIconPlate", "hover"},
            bgcolor = "@fgStrong",
        },
        -- "This is [an ability | a triggered ability]"
        {
            selectors = {"beIsRow"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            valign = "top",
            tmargin = 12,
            bmargin = 2,
        },
        {
            selectors = {"label", "beIsLabel"},
            halign = "left",
            width = "auto",
            height = "auto",
            valign = "center",
            fontSize = 15,
            color = "@fg",
            rmargin = 10,
        },

        -- Section headers: caret, bold capitals, count, and a rule under.
        {
            selectors = {"beSecHead"},
            width = "100%",
            height = 30,
            flow = "horizontal",
            valign = "top",
            tmargin = 14,
            bgimage = true,
            bgcolor = "clear",
        },
        {
            selectors = {"beSecHeadShelf"},
            tmargin = 6,
        },
        {
            selectors = {"beCaret"},
            halign = "left",
            width = 12,
            height = 12,
            valign = "center",
            rmargin = 8,
            bgimage = "phosphor/caret-down-fill.png",
            bgcolor = "@fg",
        },
        {
            selectors = {"label", "beSecTitle"},
            halign = "left",
            width = "auto",
            height = "auto",
            valign = "center",
            fontFace = "@input",
            fontSize = 14,
            bold = true,
            uppercase = true,
            color = "@fg",
        },
        {
            selectors = {"label", "beSecTitle", "parent:hover"},
            color = "@fgStrong",
        },
        {
            selectors = {"label", "beSecOptional"},
            halign = "left",
            width = "auto",
            height = "auto",
            valign = "center",
            fontFace = "@input",
            fontSize = 12,
            color = "@fgMuted",
            lmargin = 8,
        },
        {
            selectors = {"label", "beSecCount"},
            lmargin = 6,
            width = "auto",
            height = "auto",
            halign = "right",
            valign = "center",
            fontFace = "@input",
            fontSize = 12,
            color = "@fgMuted",
        },
        {
            selectors = {"beSecRule"},
            width = "100%",
            height = 1,
            valign = "top",
            bmargin = 6,
            bgimage = true,
            bgcolor = "@border",
            opacity = 0.9,
        },

        -- The italic line under a header group, and the add rows.
        {
            selectors = {"label", "beSummary"},
            width = "100%-20",
            height = "auto",
            valign = "top",
            halign = "left",
            lmargin = 10,
            tmargin = 4,
            fontSize = 13,
            color = "@fgMuted",
            textWrap = true,
        },
        {
            selectors = {"beAddReq"},
            width = "auto",
            height = 28,
            flow = "horizontal",
            halign = "left",
            valign = "top",
            hpad = 10,
            borderBox = true,
            tmargin = 4,
            bgimage = true,
            bgcolor = "clear",
            border = 1,
            borderStyle = "dashed",
            borderColor = "@borderSolid",
            cornerRadius = 5,
        },
        {
            selectors = {"beAddReq", "hover"},
            borderColor = "@fgMuted",
        },
        {
            selectors = {"beAddRow"},
            width = "100%",
            height = 30,
            flow = "horizontal",
            valign = "top",
            hpad = 8,
            borderBox = true,
            bgimage = true,
            bgcolor = "clear",
            cornerRadius = 5,
        },
        {
            selectors = {"beAddRow", "hover"},
            bgcolor = "@bgAlt",
        },
        -- The add row at the end of a list inside a block: short, and quiet until hovered.
        {
            selectors = {"beAddRow", "beAddRowInner"},
            height = 22,
            opacity = 0.7,
        },
        {
            selectors = {"label", "beAddText", "parent:beAddRowInner"},
            fontSize = 13,
        },
        {
            selectors = {"beAddRow", "beAddRowInner", "hover"},
            opacity = 1,
        },
        {
            selectors = {"beAddIcon"},
            halign = "left",
            width = 12,
            height = 12,
            valign = "center",
            rmargin = 8,
            bgimage = "phosphor/plus-bold.png",
            bgcolor = "@fgMuted",
        },
        {
            selectors = {"beAddIcon", "parent:hover"},
            bgcolor = "@fgStrong",
        },
        {
            selectors = {"label", "beAddText"},
            halign = "left",
            width = "auto",
            height = "auto",
            valign = "center",
            fontSize = 15,
            color = "@fgMuted",
        },
        {
            selectors = {"label", "beAddText", "beAddReqText"},
            fontSize = 14,
        },
        {
            selectors = {"label", "beAddText", "parent:hover"},
            color = "@fgStrong",
        },

        -- "Quick start": a section above What it is, with a row of buttons.
        {
            selectors = {"beStartSection"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            valign = "top",
        },
        {
            selectors = {"beStartBody"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            valign = "top",
        },
        {
            selectors = {"beStartRow"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            wrap = true,
            valign = "top",
            vmargin = 6,
        },

        -- Drop slivers: 2px at rest; during a drag the ones the block fits are
        -- dashed slots, and the one under the pointer opens to "Drop here".
        {
            selectors = {"beSliver"},
            width = "100%",
            height = SIZES.SLIVER_REST,
            valign = "top",
            vmargin = 2,
            bgimage = true,
            bgcolor = "clear",
            cornerRadius = 4,
            flow = "none",
        },
        {
            selectors = {"beSliver", "beSliverHint"},
            height = SIZES.SLIVER_HINT,
            vmargin = 4,
            bgcolor = "@bgAlt",
            border = 1,
            borderStyle = "dashed",
            borderColor = "@accent",
        },
        {
            selectors = {"beSliver", "beSliverOpen"},
            height = SIZES.SLIVER_OPEN,
            bgcolor = "@bgRaised",
            border = 2,
            borderStyle = "solid",
            borderColor = "@accentHover",
            priority = 10,
        },
        {
            selectors = {"label", "beSliverLabel"},
            width = "auto",
            height = "auto",
            halign = "center",
            valign = "center",
            fontFace = "@input",
            fontSize = 13,
            bold = true,
            color = "@fgStrong",
            collapsed = 1,
        },
        {
            selectors = {"label", "beSliverLabel", "parent:beSliverOpen"},
            collapsed = 0,
        },

        -- The shelf: search, sections, rows.
        {
            selectors = {"beShelfSearch"},
            --a fixed width: the search box does not size by percent inside the plate.
            width = BEStyles.ColumnWidth("EDITOR_SHELF_WIDTH") - 72,
            height = 30,
            --set in from the plate's left edge (it drew over the edge when centred).
            halign = "left",
            lmargin = 20,
            priority = 12,
            valign = "top",
            vmargin = 12,
        },
        {
            selectors = {"beShelfList"},
            width = "100%",
            height = "100% available",
            flow = "vertical",
            valign = "top",
            bpad = 8,
            borderBox = true,
        },
        {
            selectors = {"beShelfHead"},
            width = "100%-24",
            halign = "center",
            valign = "top",
        },

        -- The editor's menus inherit these rules: their entries sit left
        -- (the shared menu leaves a label centred in its row).
        {
            selectors = {"label", "contextMenuLabel"},
            halign = "left",
            lmargin = 6,
        },

        -- The checks.
        {
            selectors = {"beIssue"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            valign = "top",
            vpad = 4,
            borderBox = true,
        },
        {
            selectors = {"beIssueDot"},
            halign = "left",
            width = 15,
            height = 15,
            valign = "top",
            tmargin = 2,
            rmargin = 8,
            bgimage = true,
        },
        -- The shelf's hint under its search box, and a section's rows (its caret folds them).
        {
            selectors = {"label", "beShelfHint"},
            width = "100%",
            height = "auto",
            fontSize = 12,
            color = "@fgMuted",
            textWrap = true,
            hpad = 4,
            vmargin = 4,
            borderBox = true,
        },
        {
            selectors = {"beShelfSection"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            valign = "top",
        },
        -- The block being dragged, faded in place.
        {
            selectors = {"beBlock", "beDragSource"},
            opacity = 0.4,
            priority = 12,
        },
        -- A list chosen as the insertion cursor (adds go at its end): outlined in the accent.
        {
            selectors = {"beCursorList"},
            bgimage = true,
            border = 1,
            borderColor = "@accent",
            priority = 12,
        },
        -- "Click any text to override it", above the card: a pencil on a soft strip.
        {
            selectors = {"beCardEditHint"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            hpad = 8,
            vpad = 6,
            borderBox = true,
            bmargin = 6,
            bgimage = true,
            bgcolor = "@bgAlt",
            border = {x1 = 2, x2 = 0, y1 = 0, y2 = 0},
            borderColor = "@accent",
            cornerRadius = 3,
        },
        {
            selectors = {"beCardEditIcon"},
            width = 14,
            height = 14,
            halign = "left",
            valign = "center",
            rmargin = 8,
            bgimage = "phosphor/pencil-simple.png",
            bgcolor = "@fg",
        },
        {
            selectors = {"label", "beCardEditText"},
            width = "100%-24",
            height = "auto",
            halign = "left",
            valign = "center",
            fontSize = 14,
            color = "@fg",
            textWrap = true,
        },
        -- Text lines on the side panel's card that can be typed over: lit under the pointer.
        {
            selectors = {"beCardEditable"},
            bgimage = true,
            cornerRadius = 3,
        },
        {
            selectors = {"beCardEditable", "hover"},
            --the card is the game's own tooltip, drawn in the theme: a theme fill shows on a light one.
            bgcolor = "@bgRaised",
        },
        {
            selectors = {"beCardEmpty"},
            opacity = 0.6,
        },
        {
            selectors = {"label", "beCardAdd"},
            width = "auto",
            height = "auto",
            halign = "left",
            tmargin = 6,
            fontSize = 13,
            color = "@fgMuted",
        },
        {
            selectors = {"label", "beCardAdd", "hover"},
            color = "@fgStrong",
        },
        {
            selectors = {"beCardInput"},
            width = "100%",
            height = "auto",
            minHeight = 28,
            fontSize = 13,
            vmargin = 2,
        },
        -- Flavor and effect text: the card's full width, at least three lines, growing
        -- with the text up to about twelve before it scrolls.
        {
            selectors = {"beCardInputLong"},
            halign = "left",
            minHeight = 64,
            maxHeight = 260,
            wrap = true,
            textAlignment = "topleft",
            hpad = 6,
            vpad = 4,
            borderBox = true,
            priority = 5,
        },
        -- The "Paste ability text" box.
        {
            selectors = {"bePasteBox"},
            width = 520,
            height = "auto",
            flow = "vertical",
            pad = 12,
            borderBox = true,
        },
        {
            selectors = {"label", "bePasteHelp"},
            width = "100%",
            height = "auto",
            fontSize = 13,
            color = "@fgMuted",
            textWrap = true,
            vmargin = 4,
        },
        {
            selectors = {"bePasteInput"},
            width = "100%",
            height = 220,
            fontSize = 13,
            vmargin = 4,
        },
        {
            selectors = {"bePasteRow"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            tmargin = 6,
        },
        -- The shelf's categories: compact rows in two columns, one opening in place.
        {
            selectors = {"beShelfCatGrid"},
            width = "100%-20",
            height = "auto",
            halign = "center",
            valign = "top",
            flow = "horizontal",
            wrap = true,
            bmargin = 12,
        },
        {
            selectors = {"beShelfCat"},
            width = "50%-4",
            height = 28,
            halign = "left",
            valign = "top",
            flow = "horizontal",
            margin = 2,
            hpad = 8,
            borderBox = true,
            bgimage = true,
            bgcolor = "@bgAlt",
            border = 1,
            borderColor = "@borderSolid",
            cornerRadius = 4,
        },
        {
            selectors = {"beShelfCat", "hover"},
            borderColor = "@fgMuted",
        },
        {
            selectors = {"beShelfCat", "selected"},
            borderColor = "@accent",
        },
        {
            selectors = {"beShelfSwatch"},
            width = 10,
            height = 10,
            halign = "left",
            valign = "center",
            rmargin = 8,
            bgimage = true,
            cornerRadius = 2,
        },
        {
            selectors = {"label", "beShelfCatName"},
            width = "auto",
            height = "auto",
            halign = "left",
            valign = "center",
            fontSize = 14,
            color = "@fg",
        },
        {
            selectors = {"label", "beShelfCatCount"},
            width = "auto",
            height = "auto",
            halign = "right",
            valign = "center",
            fontSize = 11,
            color = "@fgMuted",
        },
        {
            selectors = {"beShelfCatOpen"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            valign = "top",
            vmargin = 4,
        },
        -- "+ Only inside other lists (3)" under Common: opens the blocks that go elsewhere.
        {
            selectors = {"label", "beShelfMore"},
            width = "100%-24",
            height = "auto",
            halign = "center",
            valign = "top",
            vmargin = 4,
            fontSize = 13,
            color = "@fgMuted",
        },
        {
            selectors = {"label", "beShelfMore", "hover"},
            color = "@fgStrong",
        },
        -- A shelf row that cannot go in the insertion cursor's list.
        {
            selectors = {"beShelfRow", "beNoFit"},
            opacity = 0.45,
            priority = 12,
        },
        -- The button on a grey Advanced block that opens the Advanced editor.
        {
            selectors = {"label", "beAdvancedButton"},
            width = "auto",
            height = "auto",
            halign = "right",
            valign = "center",
            fontSize = 12,
            color = "@fg",
            hpad = 8,
            vpad = 2,
            borderBox = true,
            rmargin = 6,
            bgimage = true,
            bgcolor = "clear",
            border = 1,
            borderColor = "@fgMuted",
            cornerRadius = 4,
        },
        {
            selectors = {"label", "beAdvancedButton", "hover"},
            borderColor = "@fg",
        },
        -- An outlined phrase on the card, in the card's ink.
        {
            selectors = {"beCardBox"},
            width = "auto",
            height = "auto",
            valign = "center",
            hpad = 3,
            borderBox = true,
            bgimage = true,
            bgcolor = "clear",
            border = 1,
            borderColor = FIXED.INK,
            cornerRadius = 2,
        },
        -- The status sentence above the checks: a bordered box, red when something must be fixed.
        {
            selectors = {"label", "beStatusLine"},
            width = "100%",
            height = "auto",
            fontSize = 14,
            color = "@fg",
            textWrap = true,
            --a border only draws on a panel with a background image.
            bgimage = true,
            bgcolor = "clear",
            border = 1,
            borderColor = "@success",
            cornerRadius = 4,
            hpad = 8,
            vpad = 6,
            borderBox = true,
            bmargin = 6,
        },
        {
            selectors = {"label", "beStatusLine", "danger"},
            borderColor = "@danger",
        },
        {
            selectors = {"beIssueDot", "success"},
            bgimage = "phosphor/check-circle-fill.png",
            bgcolor = "@success",
        },
        {
            selectors = {"beIssueDot", "warning"},
            bgimage = "phosphor/warning-fill.png",
            bgcolor = "@warning",
        },
        {
            selectors = {"beIssueDot", "danger"},
            bgimage = "phosphor/x-circle-fill.png",
            bgcolor = "@danger",
        },
        {
            selectors = {"label", "beIssueText"},
            halign = "left",
            width = "100%-16",
            height = "auto",
            fontSize = 14,
            color = "@fg",
            textWrap = true,
        },
        {
            selectors = {"label", "beCardHint"},
            width = "100%",
            height = "auto",
            valign = "top",
            tmargin = 12,
            fontFace = "@input",
            fontSize = 13,
            color = "@fgMuted",
            textWrap = true,
        },

        -- The editor's menu (BESlots.Menu): one frame for every list the editor
        -- opens, with a hover fill, a check on the current choice and group headings.
        {
            selectors = {"beMenu"},
            width = 340,
            height = "auto",
            flow = "vertical",
            vpad = 6,
            borderBox = true,
            bgimage = true,
            bgcolor = "@bgAlt",
            borderWidth = 1,
            borderColor = "@border",
            cornerRadius = 8,
        },
        {
            selectors = {"beMenuSearch"},
            width = "100%-16",
            halign = "center",
            bmargin = 4,
        },
        {
            selectors = {"beMenuList"},
            width = "100%",
            height = "auto",
            maxHeight = 380,
            flow = "vertical",
        },
        {
            selectors = {"beMenuRows"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            valign = "top",
        },
        {
            selectors = {"beMenuRow"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            hpad = 12,
            vpad = 6,
            borderBox = true,
            bgimage = true,
            bgcolor = "clear",
        },
        {
            selectors = {"beMenuRow", "hover"},
            bgcolor = "@bgRaised",
        },
        -- The row the arrow keys are on: the same lift as hover, and a white
        -- outline on a block-coloured row, so it shows on any colour.
        {
            selectors = {"beMenuRow", "beMenuActive"},
            bgcolor = "@bgRaised",
        },
        {
            selectors = {"beMenuBlockRow", "beMenuActive"},
            border = 2,
            borderColor = FIXED.BLOCK_TEXT,
            priority = 12,
        },
        {
            selectors = {"label", "beMenuText", "beMenuTextOff"},
            color = "@fgMuted",
            opacity = 0.6,
        },
        {
            selectors = {"beMenuRow", "beMenuDisabled", "hover"},
            bgcolor = "clear",
        },
        {
            selectors = {"beMenuLine"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
        },
        {
            selectors = {"beMenuCheck"},
            width = 14,
            height = 14,
            valign = "center",
            rmargin = 8,
            bgimage = "phosphor/check-bold.png",
            bgcolor = "clear",
        },
        {
            selectors = {"beMenuCheck", "beMenuChecked"},
            bgcolor = "@accent",
        },
        {
            selectors = {"label", "beMenuText"},
            width = "100%-22",
            height = "auto",
            halign = "left",
            valign = "center",
            textWrap = true,
            fontSize = 16,
            color = "@fg",
        },
        {
            selectors = {"label", "beMenuText", "beMenuCurrent"},
            color = "@accent",
            bold = true,
        },
        {
            selectors = {"label", "beMenuDesc"},
            width = "100%-22",
            height = "auto",
            halign = "right",
            textWrap = true,
            fontSize = 13,
            italics = true,
            color = "@fgMuted",
            tmargin = 1,
        },
        {
            selectors = {"label", "beMenuHeading"},
            width = "100%",
            height = "auto",
            hpad = 12,
            tmargin = 8,
            bmargin = 2,
            borderBox = true,
            fontSize = 12,
            bold = true,
            uppercase = true,
            color = "@fgMuted",
        },
        {
            selectors = {"beMenuDivider"},
            width = "100%-24",
            height = 1,
            halign = "center",
            vmargin = 4,
            bgimage = true,
            bgcolor = "@border",
        },
        {
            selectors = {"label", "beMenuEmpty"},
            width = "100%",
            height = "auto",
            hpad = 12,
            vpad = 8,
            borderBox = true,
            fontSize = 14,
            italics = true,
            color = "@fgMuted",
        },
        {
            selectors = {"beAmountPicker"},
            width = 380,
            height = "auto",
            flow = "vertical",
            borderBox = true,
        },
        -- The pickers' parts: a header over a rule, chip rows, a folded footer.
        {
            selectors = {"bePickHead"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            pad = 10,
            borderBox = true,
            bgimage = true,
            bgcolor = "clear",
            border = {x1 = 0, x2 = 0, y1 = 1, y2 = 0},
            borderColor = "@border",
        },
        {
            selectors = {"bePickTitleRow"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            bmargin = 4,
        },
        {
            selectors = {"label", "bePickTitle"},
            halign = "left",
            width = "auto",
            height = "auto",
            valign = "center",
            fontSize = 15,
            bold = true,
            color = "@fgStrong",
        },
        {
            selectors = {"label", "bePickBadge"},
            halign = "left",
            width = "auto",
            height = "auto",
            valign = "center",
            lmargin = 8,
            hpad = 6,
            vpad = 2,
            borderBox = true,
            fontFace = "@input",
            fontSize = 10,
            uppercase = true,
            color = "@fgMuted",
            bgimage = true,
            bgcolor = "@bgAlt",
            cornerRadius = 3,
        },
        {
            selectors = {"label", "bePickHelp"},
            halign = "left",
            width = "100%",
            height = "auto",
            fontSize = 13,
            color = "@fgMuted",
            textWrap = true,
            bmargin = 6,
        },
        -- "Who:": whose numbers a plain name reads, in a box.
        {
            selectors = {"label", "bePickWho"},
            halign = "left",
            width = "100%",
            height = "auto",
            hpad = 8,
            vpad = 6,
            borderBox = true,
            bmargin = 6,
            fontSize = 13,
            color = "@fg",
            textWrap = true,
            bgimage = true,
            bgcolor = "@bgAlt",
            cornerRadius = 4,
        },
        -- A line under a group's title in the test picker.
        {
            selectors = {"label", "beTestGroupHelp"},
            halign = "left",
            width = "100%-26",
            height = "auto",
            --lined up under its group heading.
            lmargin = 26,
            hpad = 0,
            bmargin = 2,
            borderBox = true,
            fontSize = 12,
            color = "@fgMuted",
            textWrap = true,
        },
        {
            selectors = {"bePickList"},
            width = "100%",
            height = "auto",
            --a long list (every test) scrolls rather than running off the screen.
            maxHeight = 420,
            flow = "vertical",
            hpad = 6,
            vpad = 6,
            borderBox = true,
        },
        {
            selectors = {"label", "bePickNote"},
            halign = "left",
            width = "100%",
            height = "auto",
            hpad = 6,
            tmargin = 6,
            borderBox = true,
            fontSize = 12,
            color = "@fgMuted",
            textWrap = true,
        },
        {
            selectors = {"bePickFoot"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            hpad = 12,
            vpad = 8,
            borderBox = true,
            bgimage = true,
            bgcolor = "clear",
            border = {x1 = 0, x2 = 0, y1 = 0, y2 = 1},
            borderColor = "@border",
        },
        {
            selectors = {"label", "bePickFootToggle"},
            halign = "left",
            width = "auto",
            height = "auto",
            fontSize = 13,
            color = "@fgMuted",
        },
        {
            selectors = {"label", "bePickFootToggle", "hover"},
            color = "@fgStrong",
        },
        {
            selectors = {"bePickFootBody"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            tmargin = 6,
        },
        {
            selectors = {"bePickFormula"},
            width = "100%",
            height = "auto",
            minHeight = 48,
            fontFace = "@mono",
            fontSize = 14,
        },
        {
            selectors = {"label", "bePickResult"},
            halign = "left",
            width = "100%",
            height = "auto",
            vmargin = 4,
            fontSize = 12,
            color = "@fgMuted",
            textWrap = true,
        },
        {
            selectors = {"label", "bePickResult", "bePickBad"},
            color = "@danger",
        },
        {
            selectors = {"label", "beAmountTitle"},
            width = "100%",
            height = "auto",
            fontSize = 16,
            bold = true,
            color = "@fgStrong",
            bmargin = 4,
        },
        {
            selectors = {"label", "beAmountNow"},
            halign = "left",
            width = "100%",
            height = "auto",
            fontSize = 13,
            color = "@fgMuted",
            bmargin = 6,
            textWrap = true,
        },
        {
            selectors = {"beAmountSearch"},
            width = "100%",
            bmargin = 6,
        },
        {
            selectors = {"beAmountList"},
            width = "100%",
            height = "auto",
            flow = "vertical",
        },
    }
end

--- The editor's blocks, words and card: fixed colours, the same in every scheme.
--- @return table[]
local function EditorBlockStyles()
    local SIZES = BEStyles.SIZES
    local FIXED = BEStyles.FIXED
    return {
        -- A block's head row (grip, glyph, sentence, gear) and its bodies.
        {
            selectors = {"beBlockHead"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            valign = "top",
        },
        {
            selectors = {"beGrip"},
            halign = "left",
            width = SIZES.GRIP,
            height = SIZES.GRIP,
            valign = "top",
            tmargin = 3,
            rmargin = 8,
            bgimage = "phosphor/dots-six-vertical-bold.png",
            bgcolor = FIXED.GRIP_REST,
            priority = 10,
        },
        {
            selectors = {"beGrip", "parent:hover"},
            bgcolor = "white",
            priority = 10,
        },
        {
            selectors = {"beGear"},
            width = SIZES.GEAR,
            height = SIZES.GEAR,
            halign = "right",
            valign = "top",
            tmargin = 3,
            bgimage = "phosphor/dots-three-bold.png",
            bgcolor = FIXED.GRIP_REST,
            priority = 10,
        },
        {
            selectors = {"beGear", "hover"},
            bgcolor = "white",
            priority = 11,
        },
        {
            selectors = {"beGlyph", "beBlockGlyph"},
            halign = "left",
            valign = "top",
            tmargin = 4,
            priority = 11,
        },
        {
            selectors = {"label", "beTag"},
            halign = "left",
            width = "auto",
            height = "auto",
            valign = "top",
            tmargin = 2,
            rmargin = 8,
            fontFace = "@input",
            fontSize = 10,
            bold = true,
            uppercase = true,
            color = FIXED.BLOCK_TEXT,
            hpad = 5,
            vpad = 2,
            borderBox = true,
            bgimage = true,
            bgcolor = "clear",
            border = 1,
            borderColor = FIXED.TAG_EDGE,
            cornerRadius = 3,
            priority = 10,
        },

        -- The sentence: a wrapping row of word labels.
        {
            selectors = {"beSentence"},
            halign = "left",
            height = "auto",
            flow = "horizontal",
            wrap = true,
            valign = "top",
            priority = 10,
        },
        {
            selectors = {"label", "beWordText"},
            halign = "left",
            width = "auto",
            height = "auto",
            valign = "center",
            fontSize = SIZES.WORD_FONT,
            color = FIXED.BLOCK_TEXT,
            vmargin = 2,
            priority = 10,
        },
        {
            selectors = {"label", "beWordAside"},
            fontSize = 14,
            color = FIXED.ASIDE_TEXT,
            priority = 11,
        },
        {
            selectors = {"label", "beWord"},
            halign = "left",
            width = "auto",
            height = "auto",
            valign = "center",
            fontSize = SIZES.WORD_FONT,
            color = FIXED.BLOCK_TEXT,
            vmargin = 1,
            bgimage = true,
            bgcolor = FIXED.WORD_FILL_REST,
            border = {x1 = 0, x2 = 0, y1 = 2, y2 = 0},
            borderStyle = "solid",
            borderColor = FIXED.WORD_EDGE,
            cornerRadius = 0,
            priority = 10,
        },
        {
            selectors = {"label", "beWordFormula"},
            --bold sans: Courier read small beside the words.
            fontFace = "@input",
            fontSize = 15,
            bold = true,
            priority = 11,
        },
        -- A test's own words and its joining words: clickable, but no line or wash.
        {
            selectors = {"label", "beWordTest"},
            border = 0,
            bgcolor = "clear",
            priority = 11,
        },
        -- A group title in the test picker.
        {
            --the same as an editor menu's group heading (beMenuHeading).
            selectors = {"label", "beTestGroup"},
            width = "100%",
            height = "auto",
            fontSize = 12,
            bold = true,
            uppercase = true,
            color = "@fgMuted",
            tmargin = 8,
            bmargin = 2,
            hpad = 12,
            borderBox = true,
        },
        -- The small "fx" beside an amount: quieter than the words it follows (its text is italic).
        {
            selectors = {"label", "beWordFx"},
            fontSize = 13,
            opacity = 0.75,
            border = 0,
            bgcolor = "clear",
            priority = 11,
        },
        {
            selectors = {"label", "beWordEmpty"},
            opacity = 0.6,
            priority = 11,
        },
        {
            selectors = {"label", "beWord", "beWordHot"},
            bgcolor = FIXED.WORD_FILL_HOT,
            border = 1,
            borderStyle = "solid",
            borderColor = FIXED.WORD_EDGE_HOT,
            cornerRadius = 4,
            opacity = 1,
            priority = 12,
        },
        -- The words of one slot under the pointer: one outline around them all.
        {
            selectors = {"label", "beWord", "beWordHot", "beWordFirst"},
            border = {x1 = 1, x2 = 0, y1 = 1, y2 = 1},
            cornerRadius = 0,
            priority = 13,
        },
        {
            selectors = {"label", "beWord", "beWordHot", "beWordMid"},
            border = {x1 = 0, x2 = 0, y1 = 1, y2 = 1},
            cornerRadius = 0,
            priority = 13,
        },
        {
            selectors = {"label", "beWord", "beWordHot", "beWordLast"},
            border = {x1 = 0, x2 = 1, y1 = 1, y2 = 1},
            cornerRadius = 0,
            priority = 13,
        },
        -- A word being typed over where it sits: a dark outlined box in the word's place.
        {
            selectors = {"input", "beWordInput"},
            halign = "left",
            valign = "center",
            --the words' own face (labels use @label, inputs default to @input).
            fontFace = "@label",
            fontSize = SIZES.WORD_FONT,
            color = FIXED.INPUT_TEXT,
            bgimage = true,
            bgcolor = FIXED.INPUT_FILL,
            border = 1,
            borderColor = FIXED.INPUT_EDGE,
            cornerRadius = 3,
            vmargin = 1,
            hpad = 4,
            borderBox = true,
            priority = 12,
        },
        {
            selectors = {"input", "beWordInputFormula"},
            fontFace = "@mono",
            fontSize = 16,
            priority = 13,
        },

        -- A block's bodies: tier rows (a label beside an inner list) or an
        -- inset list on the window's own colour.
        {
            selectors = {"beTierRow"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            valign = "top",
            tmargin = 6,
        },
        {
            selectors = {"beTierLabel"},
            halign = "left",
            width = SIZES.TIER_LABEL,
            height = "auto",
            flow = "vertical",
            valign = "top",
            lpad = 6,
            tpad = 9,
            rmargin = 8,
            borderBox = true,
        },
        {
            selectors = {"label", "beTierName"},
            halign = "left",
            width = "100%",
            height = "auto",
            fontFace = "@input",
            fontSize = 14,
            bold = true,
            color = FIXED.BLOCK_TEXT,
            textWrap = true,
            priority = 10,
        },
        {
            selectors = {"label", "beTierSub"},
            halign = "left",
            width = "100%",
            height = "auto",
            fontFace = "@input",
            fontSize = 13,
            color = FIXED.ASIDE_TEXT,
            priority = 10,
        },
        -- "+ add result" under a tier's label: readable at rest, full white under the pointer.
        {
            selectors = {"label", "beTierAdd"},
            halign = "left",
            width = "auto",
            height = "auto",
            tmargin = 6,
            fontFace = "@input",
            fontSize = 13,
            color = FIXED.ASIDE_TEXT,
            priority = 10,
        },
        {
            selectors = {"label", "beTierAdd", "hover"},
            color = FIXED.BLOCK_TEXT,
            underline = true,
            priority = 10,
        },
        {
            selectors = {"beInner"},
            height = "auto",
            flow = "vertical",
            valign = "top",
            hpad = 8,
            vpad = 2,
            borderBox = true,
            bgimage = true,
            bgcolor = "@bgAlt",
            cornerRadius = 4,
        },
        {
            selectors = {"beInner", "beInset"},
            width = "100%-14",
            halign = "right",
            tmargin = 6,
        },
        {
            selectors = {"beInner", "beTierInner"},
            width = "100%-" .. (SIZES.TIER_LABEL + 8),
            halign = "left",
        },

        -- The fixed header group: one colour, rows split by a hairline.
        {
            selectors = {"beHeaderGroup"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            valign = "top",
            bgimage = true,
            border = 1,
            borderColor = FIXED.BLOCK_EDGE,
            cornerRadius = SIZES.BLOCK_RADIUS,
            priority = 10,
        },
        -- A free-text box in a header row (the automation notes): the row's width,
        -- three lines tall, growing with the text before it scrolls.
        {
            selectors = {"beHeaderInput"},
            width = "100%",
            height = "auto",
            minHeight = 64,
            maxHeight = 200,
            fontSize = 14,
            textAlignment = "topleft",
            hpad = 6,
            vpad = 4,
            borderBox = true,
        },
        {
            selectors = {"beHeaderRow"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            valign = "top",
            hpad = 10,
            vpad = 7,
            borderBox = true,
        },
        {
            selectors = {"beHeaderRule"},
            width = "100%",
            height = 1,
            valign = "top",
            bgimage = true,
            bgcolor = FIXED.ROW_RULE,
            priority = 10,
        },

        -- A shelf row: a small block in the colour of the block it adds.
        {
            selectors = {"beShelfRow"},
            width = "100%-24",
            height = SIZES.SHELF_ROW,
            halign = "center",
            valign = "top",
            vmargin = 4,
            flow = "horizontal",
            lpad = 8,
            rpad = 10,
            borderBox = true,
            bgimage = true,
            border = 1,
            borderColor = FIXED.BLOCK_EDGE,
            cornerRadius = SIZES.BLOCK_RADIUS,
            priority = 10,
        },
        {
            selectors = {"beGrip", "beShelfGrip"},
            valign = "center",
            tmargin = 0,
            priority = 11,
        },
        {
            selectors = {"beGlyph", "beShelfGlyph"},
            halign = "left",
            valign = "center",
            tmargin = 0,
            priority = 11,
        },
        -- A menu entry that adds a piece, drawn as its block (Slots.lua _blockRow): the
        -- shelf row's look, growing to fit a second line, inside the menu's margins.
        {
            selectors = {"beShelfRow", "beMenuBlockRow"},
            width = "100%-16",
            height = "auto",
            vmargin = 2,
            vpad = 6,
            borderBox = true,
            priority = 11,
        },
        {
            selectors = {"beMenuBlockText"},
            width = "100%-30",
            height = "auto",
            flow = "vertical",
            valign = "center",
        },
        {
            selectors = {"label", "beMenuBlockDesc"},
            width = "100%",
            height = "auto",
            textWrap = true,
            fontSize = 13,
            italics = true,
            color = FIXED.BLOCK_TEXT,
            opacity = 0.75,
            tmargin = 1,
            priority = 10,
        },
        {
            selectors = {"label", "beShelfName"},
            halign = "left",
            width = "auto",
            height = "auto",
            valign = "center",
            fontSize = 15,
            color = FIXED.BLOCK_TEXT,
            priority = 10,
        },

        -- The book card's lines (the card panel itself is beCard).
        {
            selectors = {"beCardLine"},
            bgimage = true,
            bgcolor = "clear",
            cornerRadius = 3,
            priority = 10,
        },
        {
            selectors = {"beCardLine", "hover"},
            bgcolor = FIXED.CARD_HOVER,
            priority = 10,
        },
        {
            selectors = {"beCardChip"},
            width = "auto",
            height = "auto",
            valign = "center",
            hpad = 4,
            vpad = 1,
            borderBox = true,
            bgimage = true,
            bgcolor = FIXED.INK,
            cornerRadius = 2,
            priority = 10,
        },
        {
            selectors = {"beCardIcon"},
            halign = "left",
            width = 17,
            height = 17,
            valign = "center",
            rmargin = 6,
            bgcolor = FIXED.INK,
            priority = 10,
        },
    }
end

--- The blocks and the book card: fixed colours, the same in every scheme.
--- @return table[]
local function BlockStyles()
    local SIZES = BEStyles.SIZES
    local FIXED = BEStyles.FIXED

    local styles = {
        {
            selectors = {"beBlock"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            bgimage = true,
            bgcolor = FIXED.BLOCK_PLAIN,
            border = 1,
            borderColor = FIXED.BLOCK_EDGE,
            cornerRadius = SIZES.BLOCK_RADIUS,
            tpad = 8,
            bpad = 8,
            lpad = 8,
            rpad = 10,
            borderBox = true,
            priority = 10,
        },
        -- Selected: a ring outside the block, so it does not fight the colour.
        {
            selectors = {"beBlock", "selected"},
            boxShadow = {x = 0, y = 0, blur = 0, spread = SIZES.SELECTED_RING, color = "@fgStrong"},
            priority = 10,
        },
        -- A shelf block that cannot go in the chosen list keeps its colour and
        -- shows a dashed outline.
        {
            selectors = {"beBlock", "beNoFit"},
            borderStyle = "dashed",
            borderColor = FIXED.NO_FIT_EDGE,
            priority = 10,
        },
        -- The copy of a block that follows the pointer during a drag.
        {
            selectors = {"beBlock", "beGhost"},
            width = "auto",
            boxShadow = {x = 0, y = 6, blur = 16, color = FIXED.GHOST_SHADOW},
            priority = 10,
        },
        {
            selectors = {"label", "beBlockText"},
            width = "100%-" .. SIZES.BLOCK_TEXT_INSET,
            height = "auto",
            valign = "center",
            fontSize = SIZES.BLOCK_FONT_SIZE,
            color = FIXED.BLOCK_TEXT,
            textWrap = true,
            priority = 10,
        },
        -- On the ghost the text sets the width, not the other way round.
        {
            selectors = {"label", "beBlockText", "beGhostText"},
            width = "auto",
            textWrap = false,
            priority = 10,
        },
        -- White, so the Phosphor mask draws white on every block colour.
        {
            selectors = {"beGlyph"},
            width = SIZES.GLYPH,
            height = SIZES.GLYPH,
            valign = "center",
            rmargin = SIZES.GLYPH_GAP,
            bgcolor = "white",
            priority = 10,
        },

        -- The book-style ability card: fixed paper and ink.
        {
            selectors = {"beCard"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            bgimage = true,
            bgcolor = FIXED.PAPER,
            cornerRadius = 4,
            pad = 14,
            borderBox = true,
            priority = 10,
        },
        {
            selectors = {"label", "beCardText"},
            height = "auto",
            fontSize = 14,
            color = FIXED.INK,
            textWrap = true,
            priority = 10,
        },
        {
            selectors = {"beCardMark"},
            bgcolor = FIXED.INK,
            priority = 10,
        },
    }

    -- One rule pair per group: the literal colour, and its hover colour.
    for groupId, entry in pairs(BEStyles.BlockColors()) do
        local groupClass = BEStyles.GroupClass(groupId)
        styles[#styles + 1] = {
            selectors = {"beBlock", groupClass},
            bgcolor = entry.color,
            priority = 10,
        }
        styles[#styles + 1] = {
            selectors = {"beBlock", groupClass, "hover"},
            bgcolor = entry.hover,
            priority = 10,
        }
        styles[#styles + 1] = {
            selectors = {"beShelfRow", groupClass},
            bgcolor = entry.color,
            priority = 10,
        }
        styles[#styles + 1] = {
            selectors = {"beShelfSwatch", groupClass},
            bgcolor = entry.color,
            priority = 10,
        }
        styles[#styles + 1] = {
            selectors = {"beShelfRow", groupClass, "hover"},
            bgcolor = entry.hover,
            priority = 10,
        }
        styles[#styles + 1] = {
            selectors = {"beHeaderGroup", groupClass},
            bgcolor = entry.color,
            priority = 10,
        }
    end

    return styles
end

--- Every rule the editor adds to the theme. Use it with ThemeEngine.MergeStyles
--- on the window root, and again when the theme changes:
---     styles = ThemeEngine.MergeStyles(BEStyles.GetStyles())
--- @return table[]
function BEStyles.GetStyles()
    local styles = ChromeStyles()
    for _, rule in ipairs(BlockStyles()) do
        styles[#styles + 1] = rule
    end
    for _, rule in ipairs(EditorChromeStyles()) do
        styles[#styles + 1] = rule
    end
    for _, rule in ipairs(EditorBlockStyles()) do
        styles[#styles + 1] = rule
    end
    return styles
end

--- A group's glyph: a small white Phosphor mask, drawn on every block and
--- shelf row so colour is never the only cue. Returns nil for a group with no
--- glyph (header lines), which a children list skips.
--- @param groupId string
--- @param args? table extra gui.Panel fields (margins, alignment)
--- @return Panel|nil
function BEStyles.Glyph(groupId, args)
    local group = Block.GetGroup(groupId)
    if group == nil or group.glyph == nil then
        return nil
    end
    local options = table.shallow_copy(args or {})
    options.classes = {"beGlyph"}
    options.bgimage = "phosphor/" .. group.glyph .. ".png"
    options.interactable = false
    return gui.Panel(options)
end

--- A plain block: its group's colour and glyph, and one line of text. Used
--- where a block is only shown, not edited (shelf rows, the developer checks).
--- @param args table gui.Panel fields, plus: group (a Block group id), text (string), textClasses (string[], extra classes for the label)
--- @return Panel
function BEStyles.BlockPanel(args)
    local options = table.shallow_copy(args or {})
    local groupId = options.group
    local text = options.text or ""
    local textClasses = options.textClasses or {}
    options.group = nil
    options.text = nil
    options.textClasses = nil

    local classes = {"beBlock", BEStyles.GroupClass(groupId)}
    for _, class in ipairs(options.classes or {}) do
        classes[#classes + 1] = class
    end
    options.classes = classes
    --Inline, not in the beBlock rule (the rule's valign did not apply): a
    --vertical list centres each row in an equal share of the spare height.
    options.valign = options.valign or "top"

    local labelClasses = {"beBlockText"}
    for _, class in ipairs(textClasses) do
        labelClasses[#labelClasses + 1] = class
    end

    local children = {}
    local glyph = BEStyles.Glyph(groupId)
    if glyph ~= nil then
        children[#children + 1] = glyph
    end
    children[#children + 1] = gui.Label{
        classes = labelClasses,
        text = text,
        interactable = false,
    }
    options.children = children
    return gui.Panel(options)
end

--- A section header: a caret, a small uppercase title,
--- an optional "optional" tag and a count on the right, with a rule under it.
--- Returns the header and its rule as two panels, for a vertical list; with
--- rule = false (a header on a plate), no rule is made and the second is nil.
--- @param args {title: string, count?: string, optional?: string, emptyFn?: (fun(state: BEState): boolean), shelf?: boolean, press?: fun(element: Panel), countFn?: (fun(state: BEState): string), data?: table, rule?: boolean}
--- @return Panel header, Panel|nil rule
function BEStyles.SectionHeader(args)
    local children = {
        gui.Panel{ classes = {"beCaret"}, interactable = false },
        gui.Label{ classes = {"beSecTitle"}, text = args.title, interactable = false },
    }
    if args.optional ~= nil then
        local emptyFn = args.emptyFn
        children[#children + 1] = gui.Label{
            classes = {"beSecOptional"},
            text = args.optional,
            interactable = false,
            --"optional" shows only while the section is empty.
            [BlockEditor.REFRESH_EVENT] = emptyFn ~= nil and function(element, state)
                element:SetClass("collapsed", not emptyFn(state))
            end or nil,
        }
    end
    if args.count ~= nil or args.countFn ~= nil then
        local countFn = args.countFn
        children[#children + 1] = gui.Label{
            classes = {"beSecCount"},
            text = args.count or "",
            interactable = false,
            --a count that follows the record, such as "3 steps".
            [BlockEditor.REFRESH_EVENT] = countFn ~= nil and function(element, state)
                element.text = countFn(state)
            end or nil,
        }
    end
    local header = gui.Panel{
        classes = {"beSecHead", args.shelf and "beSecHeadShelf" or nil, args.shelf and "beShelfHead" or nil},
        press = args.press,
        data = args.data or {},
        children = children,
    }
    --on a plate there is no rule: its edge sets the section apart (args.rule = false).
    if args.rule == false then
        return header, nil
    end
    local rule = gui.Panel{
        classes = {"beSecRule", args.shelf and "beShelfHead" or nil},
        interactable = false,
    }
    return header, rule
end
