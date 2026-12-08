local mod = dmhub.GetModLoading()

-- Use rawget because the DMHub Lua env errors on reads of uninitialized globals.
AbilityEditor = rawget(_G, "AbilityEditor") or {}
AbilityEditor._recentBehaviors = AbilityEditor._recentBehaviors or {}
AbilityEditor._recentModifiers = AbilityEditor._recentModifiers or {}

function AbilityEditor._trackRecentBehavior(typeId)
    local list = AbilityEditor._recentBehaviors
    for i = #list, 1, -1 do
        if list[i] == typeId then table.remove(list, i) end
    end
    table.insert(list, 1, typeId)
    while #list > 5 do table.remove(list) end
end

function AbilityEditor._trackRecentModifier(typeId)
    local list = AbilityEditor._recentModifiers
    for i = #list, 1, -1 do
        if list[i] == typeId then table.remove(list, i) end
    end
    table.insert(list, 1, typeId)
    while #list > 5 do table.remove(list) end
end

--[[
    ============================================================================
    Layout constants
    ============================================================================
    The compendium dialog (ActivatedAbilityEditor.lua) is resized to fill the
    screen when the sectioned editor is active. We claim 100% of that area
    with a three-column body under a title strip.
]]
local LAYOUT = {
    TITLE_HEIGHT = 44,

    NAV_WIDTH = 220,
    -- Narrower nav rail in embedded hosts (Standard Abilities compendium) so
    -- the detail column keeps plenty of room for wide behavior forms.
    NAV_WIDTH_EMBEDDED = 180,
    -- Ability tooltip cards render at ~400px native (see CreateAbilityTooltip
    -- in DMHub Compendium/ActivatedAbilityEditor.lua:34). Give the preview
    -- enough room for that plus padding, so description text wraps to the
    -- card's natural width rather than being squeezed.
    PREVIEW_WIDTH = 440,
    -- In embedded mode the preview column collapses into a thin tab pinned
    -- to the right edge; clicking it toggles the full-width preview overlay.
    PREVIEW_TAB_WIDTH = 28,
    -- Detail column fills whatever remains between nav and preview.

    NAV_BUTTON_HEIGHT = 42,
    NAV_BUTTON_VMARGIN = 6,

    COL_VPAD = 16,
    COL_HPAD = 16,
}

local COLORS = {
    BG = "#080B09",
    PANEL_BG = "#10110F",
    GOLD = "#966D4B",
    GOLD_BRIGHT = "#F1D3A5",
    GOLD_DIM = "#E9B86F",
    CREAM = "#BC9B7B",
    CREAM_BRIGHT = "#DFCFC0",
    GRAY = "#666663",
}

-- Expose colors for other files in the module.
AbilityEditor.COLORS = COLORS

-- Concatenate any number of style-rule arrays into one flat array. Use this
-- when composing a helper's return that must include both the engine's
-- classic Styles.Form pack (a nested array of rules) and DS-specific rule
-- tables -- ThemeEngine.MergeStyles requires a flat array of rule tables,
-- and the engine itself prefers flat arrays at the cascade root.
local function _flatten(...)
    local result = {}
    for _, arr in ipairs({...}) do
        for _, rule in ipairs(arr) do
            result[#result + 1] = rule
        end
    end
    return result
end

-- The ordered section list. Section IDs are stable; labels can change later
-- without breaking state.
local SECTIONS = {
    { id = "overview",     label = "Overview" },
    { id = "costAndAction", label = "Cost & Action" },
    { id = "targeting",    label = "Targeting" },
    { id = "effects",      label = "Effects" },
    { id = "presentation", label = "Presentation" },
}

-- Expose for other files in the module to reference.
AbilityEditor.SECTIONS = SECTIONS


--[[
    ============================================================================
    Shared styles
    ============================================================================
    Inline the subset of CBStyles conventions we need rather than depending on
    CBStyles.GetStyles(), which wires character-builder-specific width math.
    Colors and fonts match Character Builder so the editor feels consistent.
]]
local function _editorStyles()
    -- Returns a flat array of DS-specific rule tables suitable for
    -- ThemeEngine.MergeStyles. Styles.Form (the engine's classic
    -- formPanel/formLabel/formInput pack used by SourceReference:Editor)
    -- contains gui.Style{} userdata objects, which MergeStyles cannot
    -- process; callers must include Styles.Form separately at the
    -- cascade root, e.g.
    --   styles = { Styles.Form, ThemeEngine.MergeStyles(_editorStyles()) }
    return {
        {
            selectors = {"nae-root"},
            fontFace = "Berling",
            fontSize = 14,
            color = "@fgMuted",
            bold = false,
            -- Chrome lives here (not inline on the panel) so @-tokens get
            -- resolved by MergeStyles. Inline @-token strings on direct
            -- panel properties are not theme-aware -- they fall through
            -- to whatever the engine treats unresolved tokens as, which
            -- shows up as off-scheme colours (e.g. pink in MLP).
            bgcolor = "@bg",
            bgimage = true,
            borderColor = "@border",
            borderWidth = 2,
            cornerRadius = 6,
        },
        --a view (the Simple tab) brings its own plates: the window's backdrop shows between them.
        {
            selectors = {"nae-root", "nae-see"},
            bgcolor = "clear",
            priority = 5,
        },
        -- Overrides for Styles.Form descendants (used by SourceReference:Editor).
        -- The base Form style pack sets formLabel/formDropdown/formInput to
        -- halign = "right" and formLabel minWidth = 140, which stacks them
        -- flush against the detail column's right edge and leaves a big
        -- dead-space gap on the left. Overriding halign alone didn't move
        -- them (likely because the formPanel is width = "100%" and
        -- horizontal flow doesn't re-anchor children via halign once they
        -- have intrinsic width). The working recipe is to make the
        -- formPanel width = "auto" + halign = "left" so the whole row
        -- shrinks to fit and sits on the left; then the formLabel
        -- minWidth = 140 still reserves space but the row as a whole no
        -- longer spans the column.
        {
            selectors = {"formPanel"},
            width = "auto",
            halign = "left",
            priority = 5,
        },
        {
            selectors = {"formLabel"},
            halign = "left",
            minWidth = 0,
            priority = 5,
        },
        {
            selectors = {"formDropdown"},
            halign = "left",
            priority = 5,
        },
        {
            selectors = {"formInput"},
            halign = "left",
            priority = 5,
        },
        {
            selectors = {"formValue"},
            halign = "left",
            priority = 5,
        },
        -- Nav column
        {
            selectors = {"nae-nav-col"},
            bgcolor = "clear",
        },
        {
            selectors = {"nae-nav-button"},
            width = LAYOUT.NAV_WIDTH - 24,
            height = LAYOUT.NAV_BUTTON_HEIGHT,
            halign = "center",
            -- Stack tight to the top of the nav column. Without an explicit
            -- per-child valign, DMHub's flow layout distributes children
            -- across the 100%-height parent, producing uneven gaps.
            valign = "top",
            vmargin = LAYOUT.NAV_BUTTON_VMARGIN,
            hpad = 12,
            textAlignment = "left",
            fontSize = 18,
            bold = false,
            color = "@fgMuted",
            bgimage = true,
            bgcolor = "clear",
            borderWidth = 1,
            borderColor = "@border",
            cornerRadius = 3,
            borderBox = true,
        },
        {
            selectors = {"nae-nav-button", "hover"},
            bgcolor = "@accentHover",
            color = "@bg",
        },
        {
            selectors = {"nae-nav-button", "selected"},
            bgcolor = "@accentHover",
            color = "@bg",
            bold = true,
            borderColor = "@fg",
        },
        -- Detail column
        {
            selectors = {"nae-detail-col"},
            bgcolor = "clear",
        },
        {
            selectors = {"nae-section-content"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            halign = "left",
            valign = "top",
        },
        -- Use `collapsed` (not `hidden`) so the inactive section panels take
        -- zero space in the detail column's vertical flow. `hidden` only
        -- suppresses rendering and leaves the layout slot, which stacks
        -- section headings down the page as you click through nav buttons.
        {
            selectors = {"nae-section-content", "inactive"},
            collapsed = 1,
        },
        {
            selectors = {"nae-section-heading"},
            width = "100%",
            height = "auto",
            fontSize = 24,
            bold = true,
            color = "@fgStrong",
            textAlignment = "left",
            bmargin = 4,
            bgimage = true,
            border = {y1 = 0, y2 = 2, x1 = 0, x2 = 0},
            borderColor = "@border",
            bgcolor = "clear",
            vpad = 4,
        },
        {
            selectors = {"nae-section-placeholder"},
            width = "100%",
            height = "auto",
            fontSize = 14,
            italics = true,
            color = "@fgMuted",
            textAlignment = "left",
            vmargin = 16,
        },
        -- Form rows: stacked label + control. Works well in the narrow ~440px
        -- detail column without wrapping label text the way a horizontal
        -- label + input row would.
        {
            selectors = {"nae-field-row"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            halign = "left",
            valign = "top",
            vmargin = 8,
            bgcolor = "clear",
        },
        {
            selectors = {"nae-field-label"},
            width = "100%",
            height = "auto",
            fontSize = 14,
            bold = true,
            color = "@fg",
            textAlignment = "left",
            bmargin = 4,
        },
        -- Inline variant: label + small control sit on the same row. Used
        -- for compact fields like Display Order where stacking label above
        -- a 3-digit input wastes vertical space.
        {
            selectors = {"nae-field-row-inline"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            halign = "left",
            valign = "center",
            vmargin = 8,
            bgcolor = "clear",
        },
        {
            selectors = {"nae-field-label-inline"},
            width = "auto",
            height = "auto",
            fontSize = 14,
            bold = true,
            color = "@fg",
            textAlignment = "left",
            valign = "center",
            rmargin = 10,
        },
        {
            selectors = {"nae-field-input"},
            width = "100%",
            height = 28,
            fontSize = 14,
            color = "@fg",
            bgcolor = "@bgAlt",
            borderWidth = 1,
            borderColor = "@border",
            cornerRadius = 2,
            hpad = 6,
            vpad = 2,
            borderBox = true,
            textAlignment = "left",
        },
        {
            selectors = {"nae-field-textarea"},
            priority = 3,
            width = "100%",
            height = "auto",
            minHeight = 60,
            fontSize = 14,
            color = "@fg",
            bgcolor = "@bgAlt",
            borderWidth = 1,
            borderColor = "@border",
            cornerRadius = 2,
            hpad = 6,
            vpad = 4,
            borderBox = true,
            textAlignment = "topleft",
        },
        -- Field dropdowns (Category, Villain Action, Keywords add) size to a
        -- fixed width rather than filling the whole row. 100% would stretch
        -- them past the column edge (the dropdown's internal chevron + text
        -- rendering doesn't respect tight right-edges well). 280 is close to
        -- Styles.Form's formDropdown default (240) and feels balanced in the
        -- ~400px detail column.
        {
            selectors = {"nae-field-dropdown"},
            width = 280,
            height = 30,
            halign = "left",
            fontSize = 14,
            color = "@fg",
        },
        -- Skin the default `dropdown` element (gui.Dropdown's auto-class) so
        -- the dropdown body and chevron match the gold/cream palette. These
        -- apply to every dropdown inside the editor, not just field rows.
        -- "priority = 3" edges past `gui.Dropdown`'s defaults from core styles.
        -- No width here: the cascade lets `nae-field-dropdown` (100%) size our
        -- own field dropdowns, and lets Styles.Form's `formDropdown` (240px)
        -- size the Source row's inline dropdown. Setting width=100% here was
        -- overriding formDropdown and causing the Source dropdown to overflow
        -- its row.
        {
            selectors = {"dropdown"},
            priority = 3,
            bgcolor = "@bgAlt",
            borderWidth = 1,
            borderColor = "@border",
            cornerRadius = 3,
            hpad = 8,
            vpad = 2,
            borderBox = true,
            fontSize = 14,
            color = "@fg",
            textAlignment = "left",
            halign = "left",
            height = 30,
        },
        {
            selectors = {"dropdown", "hover"},
            priority = 4,
            borderColor = "@accentHover",
            -- Override engine default that sets bgcolor = white on hover.
            bgcolor = "@bgAlt",
        },
        -- The engine sets dropdownLabel color = "black" and dropdownTriangle
        -- bgcolor = "black" on parent:hover (Styles.lua:295,309). Override
        -- both so text stays readable against our dark hover background.
        {
            selectors = {"dropdownLabel", "parent:hover"},
            priority = 4,
            color = "@fg",
        },
        {
            selectors = {"dropdownTriangle", "parent:hover"},
            priority = 4,
            bgcolor = "@accent",
        },
        {
            selectors = {"dropdown", "open"},
            priority = 3,
            borderColor = "@fg",
            color = "@fg",
        },
        -- Dropdown item list + rows.
        {
            selectors = {"dropdown-list"},
            priority = 3,
            bgcolor = "@bgAlt",
            borderWidth = 1,
            borderColor = "@border",
            borderBox = true,
        },
        {
            selectors = {"dropdown-item"},
            priority = 3,
            bgcolor = "clear",
            color = "@fg",
            fontSize = 14,
            hpad = 8,
            vpad = 4,
            borderBox = true,
        },
        {
            selectors = {"dropdown-item", "hover"},
            priority = 4,
            bgcolor = "@accent",
            color = "@bg",
        },
        -- Input element skin (applies to all gui.Input inside the editor).
        {
            selectors = {"input"},
            priority = 3,
            bgcolor = "@bgAlt",
            borderWidth = 1,
            borderColor = "@border",
            cornerRadius = 2,
            hpad = 6,
            vpad = 2,
            borderBox = true,
            fontSize = 14,
            color = "@fg",
            textAlignment = "left",
        },
        {
            selectors = {"input", "hover"},
            priority = 3,
            borderColor = "@accentHover",
        },
        {
            selectors = {"input", "focus"},
            priority = 3,
            borderColor = "@fg",
        },
        -- Themed `button` style (gui.Button's auto-class). Matches the
        -- gold-on-dark palette used for dropdowns and inputs. Applies to
        -- every gui.Button inside the editor's subtree -- in particular the
        -- "Open" button next to the Source row (rendered by
        -- SourceReference:Editor in DMHub Utils/SourceReference.lua:100).
        -- Does NOT reach the compendium dialog's Close button, which lives
        -- outside our subtree (that one needs a base-code tweak and is
        -- tracked for the merge PR).
        {
            selectors = {"button"},
            priority = 3,
            width = "auto",
            height = "auto",
            minWidth = 72,
            minHeight = 26,
            hpad = 12,
            vpad = 4,
            hmargin = 4,
            vmargin = 2,
            borderBox = true,
            bgimage = true,
            bgcolor = "@bgAlt",
            borderWidth = 1,
            borderColor = "@border",
            cornerRadius = 3,
            fontSize = 14,
            fontWeight = "bold",
            color = "@fg",
            textAlignment = "center",
        },
        {
            selectors = {"button", "hover"},
            priority = 3,
            bgcolor = "@accentHover",
            borderColor = "@fg",
            color = "@bg",
            transitionTime = 0.1,
        },
        {
            selectors = {"button", "press"},
            priority = 3,
            bgcolor = "@accent",
            color = "@bg",
            brightness = 0.85,
        },
        {
            selectors = {"button", "disabled"},
            priority = 3,
            bgcolor = "@bgAlt",
            borderColor = "@fgMuted",
            color = "@fgMuted",
        },
        {
            selectors = {"nae-field-hint"},
            width = "100%",
            height = "auto",
            fontSize = 12,
            italics = true,
            color = "@fgMuted",
            textAlignment = "left",
            tmargin = 2,
        },
        -- Container for sub-fields of a parent toggle or dropdown (the
        -- Channel Resource sub-cluster, the Persistence sub-cluster).
        -- We used to left-indent this by 16px to signal the hierarchy,
        -- but that produced a compounding drift where each subgroup's
        -- children visually drifted right of the top-level fields. The
        -- revealed/collapsed animation + the parent toggle above are
        -- already enough to signal the grouping; fields stay flush-left
        -- with the section's other labels for consistent scanning.
        {
            selectors = {"nae-field-subgroup"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            halign = "left",
            valign = "top",
            bgcolor = "clear",
        },
        -- Checkbox used for top-level toggles (Strain, Persistence, and the
        -- Persistence-mode-contingent "Target Must Be In Range" check).
        -- The engine default `checkbox` style (DMHub Titlescreen/Styles.lua:753)
        -- is height = 30 with an 18pt label, which renders much larger than
        -- our 14pt body text and dominates its row. Override at priority 3
        -- to shrink the whole widget back to body-text scale and recolor the
        -- box/mark to the gold-on-dark palette. These selectors apply to
        -- every gui.Check inside the editor subtree.
        {
            selectors = {"checkbox"},
            priority = 3,
            height = 24,
            width = "auto",
            halign = "left",
            valign = "center",
        },
        {
            selectors = {"checkbox-label"},
            priority = 3,
            fontSize = 14,
            color = "@fg",
            halign = "left",
            valign = "center",
            bold = true,
        },
        {
            selectors = {"check-background"},
            priority = 3,
            borderColor = "@border",
            borderWidth = 1,
            bgcolor = "@bgAlt",
        },
        {
            selectors = {"check-mark"},
            priority = 3,
            bgcolor = "@fgStrong",
        },
        -- Reserved hook class on our Strain/Persistence/Target-in-range
        -- checkboxes; kept so we can target those three specifically later
        -- without touching every checkbox in the subtree.
        {
            selectors = {"nae-toggle-check"},
            valign = "center",
        },
        -- "More options" CollapseArrow row (Targeting section foldout).
        -- Text + chevron together, left-aligned to sit flush with the
        -- other section headers / field rows in the column.
        {
            selectors = {"nae-more-options-row"},
            width = "auto",
            height = "auto",
            flow = "horizontal",
            halign = "left",
            valign = "center",
            tmargin = 12,
            bmargin = 4,
            bgcolor = "clear",
        },
        {
            selectors = {"nae-more-options-label"},
            width = "auto",
            height = "auto",
            fontSize = 13,
            bold = true,
            color = "@fgMuted",
            textAlignment = "left",
            valign = "center",
        },
        {
            selectors = {"nae-more-options-chevron"},
            height = 12,
            width = 24,
            valign = "center",
            lmargin = 6,
            bgimage = "panels/hud/down-arrow.png",
            bgcolor = "@fgStrong",
            transitionTime = 0.15,
        },
        {
            selectors = {"nae-more-options-chevron", "nae-collapsed"},
            scale = {x = 1, y = -1},
        },
        {
            selectors = {"nae-more-options-chevron", "hover"},
            bgcolor = "@fg",
        },
        -- Filter list entries (Ability Filters / Reasoned Filters).
        {
            selectors = {"nae-filter-heading"},
            width = "100%",
            height = "auto",
            fontSize = 14,
            bold = true,
            color = "@fgStrong",
            textAlignment = "left",
            tmargin = 8,
            bmargin = 4,
        },
        {
            selectors = {"nae-filter-entry"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            bgcolor = "clear",
            bmargin = 6,
        },
        {
            selectors = {"nae-filter-formula-row"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            halign = "left",
            valign = "center",
            bgcolor = "clear",
        },
        {
            selectors = {"nae-keyword-chip"},
            width = "auto",
            height = 22,
            flow = "horizontal",
            halign = "left",
            valign = "center",
            hpad = 8,
            vpad = 0,
            rmargin = 6,
            bmargin = 4,
            bgcolor = "@bgAlt",
            borderWidth = 1,
            borderColor = "@border",
            cornerRadius = 11,
            borderBox = true,
        },
        {
            selectors = {"nae-keyword-chip-label"},
            width = "auto",
            height = "auto",
            fontSize = 12,
            color = "@fg",
            textAlignment = "left",
            rmargin = 4,
        },
        -- Preview column. Always visible; fixed width from LAYOUT.PREVIEW_WIDTH.
        {
            selectors = {"nae-preview-col"},
            bgcolor = "clear",
        },
        {
            selectors = {"nae-preview-body"},
            width = "100%",
            height = "100%",
        },
        {
            selectors = {"nae-preview-heading"},
            height = "auto",
            fontSize = 16,
            bold = true,
            color = "@fgStrong",
            textAlignment = "left",
            bmargin = 4,
        },
        -- Title strip
        {
            selectors = {"nae-title-strip"},
            width = "100%",
            height = LAYOUT.TITLE_HEIGHT,
            flow = "horizontal",
            halign = "left",
            valign = "center",
            bgcolor = "clear",
        },
        {
            selectors = {"nae-title-label"},
            width = "auto",
            height = "auto",
            fontSize = 22,
            bold = true,
            color = "@fgStrong",
            textAlignment = "left",
            hmargin = 4,
        },
        {
            selectors = {"nae-subtitle-label"},
            width = "auto",
            height = "auto",
            fontSize = 14,
            italics = true,
            color = "@fgMuted",
            textAlignment = "left",
            hmargin = 12,
        },
        -- Detail col width is set once at construction time (the preview
        -- column is always visible, no collapse handling needed).

        -- ================================================================
        -- Effects section: behavior list
        -- ================================================================
        {
            selectors = {"nae-behavior-item"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            halign = "left",
            valign = "top",
            bgcolor = "clear",
        },
        {
            selectors = {"nae-behavior-header"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            halign = "left",
            valign = "center",
            bgimage = true,
            bgcolor = "@bgAlt",
            border = {y1 = 0, y2 = 1, x1 = 0, x2 = 0},
            borderColor = "@border",
            hpad = 8,
            vpad = 6,
            borderBox = true,
        },
        {
            selectors = {"nae-behavior-summary"},
            width = "auto",
            height = "auto",
            fontSize = 16,
            bold = true,
            color = "@fgStrong",
            halign = "left",
            valign = "center",
            textAlignment = "left",
        },
        {
            selectors = {"nae-behavior-controls"},
            width = "auto",
            height = "auto",
            flow = "horizontal",
            halign = "right",
            valign = "center",
            bgcolor = "clear",
        },
        {
            selectors = {"nae-behavior-copy-btn"},
            priority = 3,
            width = "auto",
            height = "auto",
            fontSize = 11,
            bold = true,
            color = "@fgMuted",
            valign = "center",
            rmargin = 8,
            hpad = 6,
            vpad = 2,
            borderWidth = 1,
            borderColor = "@border",
            cornerRadius = 2,
            bgimage = true,
            bgcolor = "@bgAlt",
            borderBox = true,
        },
        {
            selectors = {"nae-behavior-copy-btn", "hover"},
            priority = 3,
            bgcolor = "@accentHover",
            color = "@bg",
            borderColor = "@fg",
        },
        {
            selectors = {"nae-behavior-copy-btn", "press"},
            priority = 3,
            bgcolor = "@accent",
            color = "@bg",
        },
        {
            selectors = {"nae-behavior-arrow"},
            width = 24,
            height = 12,
            valign = "center",
            bgimage = "panels/hud/down-arrow.png",
            bgcolor = "@fgStrong",
            lmargin = 4,
            transitionTime = 0.15,
        },
        {
            selectors = {"nae-behavior-arrow", "nae-up"},
            scale = {x = 1, y = -1},
        },
        {
            selectors = {"nae-behavior-arrow", "disabled"},
            bgcolor = "@fgMuted",
        },
        {
            selectors = {"nae-behavior-arrow", "hover"},
            bgcolor = "@fg",
        },
        -- Disabled arrows should not brighten on hover.
        {
            selectors = {"nae-behavior-arrow", "disabled", "hover"},
            bgcolor = "@fgMuted",
        },
        {
            selectors = {"nae-behavior-content"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            halign = "left",
            valign = "top",
            bgcolor = "clear",
            hpad = 8,
            vpad = 4,
        },
        {
            selectors = {"nae-behavior-divider"},
            width = "100%",
            height = 1,
            bgimage = true,
            bgcolor = "#966D4B66",
            vmargin = 8,
        },
        {
            selectors = {"nae-behavior-add-row"},
            width = "auto",
            height = "auto",
            halign = "left",
            tmargin = 12,
        },
        -- Fixed bottom bar for Effects section. Sits below the scroll area
        -- inside detailCol. Collapsed for all other sections.
        {
            selectors = {"nae-effects-bottom-bar"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            halign = "center",
            valign = "bottom",
            bgcolor = "clear",
            tmargin = 4,
            hpad = LAYOUT.COL_HPAD,
            borderBox = true,
        },
        -- Pill container for mode/tier/strain selections.
        {
            selectors = {"nae-behavior-pills"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            wrap = true,
            halign = "left",
            valign = "top",
            hpad = 8,
            vpad = 4,
            bgcolor = "clear",
        },
        -- Pill label base style -- themed version of g_modalPanelStyles.
        {
            selectors = {"nae-pill-label"},
            priority = 3,
            borderWidth = 2,
            halign = "left",
            bgimage = true,
            borderColor = "@bgAlt",
            bgcolor = "@bgAlt",
            bold = true,
            color = "@fg",
            width = "auto",
            height = "auto",
            fontSize = 14,
            textAlignment = "left",
            hpad = 10,
            vpad = 3,
        },
        {
            selectors = {"nae-pill-label", "selected"},
            priority = 3,
            color = "@bg",
            bgcolor = "@accentHover",
            transitionTime = 0.2,
        },
        {
            selectors = {"nae-pill-label", "selected", "disabled"},
            priority = 3,
            bgcolor = "@danger",
        },
        {
            selectors = {"nae-pill-label", "hover"},
            priority = 3,
            brightness = 1.5,
            borderColor = "@border",
            transitionTime = 0.2,
        },
        -- Override the delete-item-button's internal styles (priority 10 in
        -- Gui.lua) to match the gold palette. Priority 11 to beat them.
        {
            selectors = {"delete-item-button"},
            priority = 11,
            bgcolor = "@fgMuted",
        },
        {
            selectors = {"delete-item-button", "hover"},
            priority = 11,
            bgcolor = "@danger",
        },

        -- ================================================================
        -- Presentation section: icon + VFX
        -- ================================================================

        -- Sub-heading labels within the Presentation section ("Icon",
        -- "Visual Effects"). Smaller than the section heading, gold-dim
        -- to separate from the GOLD_BRIGHT section title.
        {
            selectors = {"nae-sub-heading"},
            width = "100%",
            height = "auto",
            fontSize = 16,
            bold = true,
            color = "@fgStrong",
            textAlignment = "left",
            tmargin = 4,
            bmargin = 4,
        },
        -- Thin divider between Icon and VFX groups.
        {
            selectors = {"nae-presentation-divider"},
            width = "100%",
            height = 1,
            bgimage = true,
            bgcolor = "#966D4B66",
            tmargin = 12,
            bmargin = 8,
        },
        -- Horizontal row holding the icon editor swatch + color picker.
        {
            selectors = {"nae-icon-row"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            halign = "left",
            valign = "center",
            vmargin = 4,
            bgcolor = "clear",
        },
        -- Slider row: label left, slider right, on a single line.
        {
            selectors = {"nae-slider-row"},
            width = "100%",
            height = "auto",
            flow = "horizontal",
            halign = "left",
            valign = "center",
            vmargin = 4,
            bgcolor = "clear",
        },
        {
            selectors = {"nae-slider-label"},
            width = 90,
            height = "auto",
            fontSize = 14,
            bold = true,
            color = "@fg",
            textAlignment = "left",
            valign = "center",
        },
        -- Theme the slider track/handle to the gold palette. Priority 3
        -- to override engine defaults (Styles.lua:313).
        {
            selectors = {"sliderHandleBorder"},
            priority = 3,
            borderColor = "@border",
            bgcolor = "@bgAlt",
        },
        {
            selectors = {"sliderHandleInner"},
            priority = 3,
            bgcolor = "@fgStrong",
        },
        {
            selectors = {"slider"},
            priority = 3,
            height = 28,
        },
        -- The slider's editable value label (e.g. "100%"). Override
        -- fontSize at priority 3 so it matches body text regardless
        -- of any inherited or CharacterSheet-scoped sliderLabel style.
        {
            selectors = {"sliderLabel"},
            priority = 3,
            fontSize = 14,
            color = "@fg",
        },
    }
end

-- Public accessor so other editors in this mod (notably the Triggered Ability
-- Editor) can inherit the full style pack instead of maintaining a parallel
-- copy. The pack captures label alignment, widget skinning, and nav-column +
-- section styling conventions shared across the editors.
AbilityEditor.GetEditorStyles = _editorStyles

--[[
    ============================================================================
    Shared widget styles (exported)
    ============================================================================
    A subset of _editorStyles() covering the generic DMHub widget selectors
    (formPanel, dropdown, input, button, checkbox, delete-item-button,
    sliderLabel) plus their Styles.Form dependency. Palette-parameterized via
    the optional `colors` argument (defaults to this module's COLORS table).

    Intended for other Draw Steel editor surfaces -- feature panel, modifier
    picker, future compendium editors -- so they inherit the same gold/cream
    chrome without duplicating the rule list. Call and splice into your
    panel's `styles = {...}` array.

    Returns a fresh table on each call so callers can safely mutate or append.
]]
local function _sharedWidgetStyles(colors)
    local c = colors or COLORS
    -- Returns a flat array of DS-specific rule tables suitable for
    -- ThemeEngine.MergeStyles. Styles.Form (engine legacy form pack
    -- referenced by SourceReference:Editor) is gui.Style{} userdata
    -- which MergeStyles cannot process -- callers must include it
    -- separately at the cascade root.
    return {
        -- Left-anchor Styles.Form descendants (base pack right-aligns them).
        { selectors = {"formPanel"}, width = "auto", halign = "left", priority = 5 },
        { selectors = {"formLabel"}, halign = "left", minWidth = 0, priority = 5 },
        { selectors = {"formDropdown"}, halign = "left", priority = 5 },
        { selectors = {"formInput"}, halign = "left", priority = 5 },
        { selectors = {"formValue"}, halign = "left", priority = 5 },
        -- Dropdown skin. halign = "left" catches standalone dropdowns
        -- (e.g. Modify Abilities' "Add Attribute", KeywordSelector's
        -- "Add Keyword") that sit as direct children of vertical-flow
        -- content panels. Without it they have width < 100% and no
        -- halign hint, so the engine centers them. Dropdowns inside
        -- formPanel (horizontal flow) aren't affected by halign in the
        -- same way, so this doesn't break multi-input rows like Modify
        -- Power Roll's Replace in Table.
        {
            selectors = {"dropdown"},
            priority = 3,
            halign = "left",
            bgcolor = "@bgAlt",
            borderWidth = 1,
            borderColor = "@border",
            cornerRadius = 2,
            hpad = 6,
            vpad = 2,
            borderBox = true,
            fontFace = "Berling",
            fontSize = 14,
            color = "@fg",
            textAlignment = "left",
        },
        {
            selectors = {"dropdown", "hover"},
            priority = 4,
            borderColor = "@accentHover",
            bgcolor = "@bgAlt",
        },
        {
            selectors = {"dropdownLabel", "parent:hover"},
            priority = 4,
            color = "@fg",
        },
        {
            selectors = {"dropdownTriangle", "parent:hover"},
            priority = 4,
            bgcolor = "@accent",
        },
        {
            selectors = {"dropdown", "open"},
            priority = 3,
            borderColor = "@fg",
            color = "@fg",
        },
        {
            selectors = {"dropdown-list"},
            priority = 3,
            bgcolor = "@bgAlt",
            borderWidth = 1,
            borderColor = "@border",
            cornerRadius = 2,
        },
        {
            selectors = {"dropdown-item"},
            priority = 3,
            bgcolor = "clear",
            color = "@fg",
            fontFace = "Berling",
            fontSize = 14,
            hpad = 6,
            vpad = 2,
        },
        {
            selectors = {"dropdown-item", "hover"},
            priority = 4,
            bgcolor = "@accent",
            color = "@bg",
        },
        -- Input skin.
        {
            selectors = {"input"},
            priority = 3,
            bgcolor = "@bgAlt",
            borderWidth = 1,
            borderColor = "@border",
            cornerRadius = 2,
            hpad = 6,
            vpad = 2,
            borderBox = true,
            fontFace = "Berling",
            fontSize = 14,
            color = "@fg",
            textAlignment = "left",
        },
        { selectors = {"input", "hover"}, priority = 3, borderColor = "@accentHover" },
        { selectors = {"input", "focus"}, priority = 3, borderColor = "@fg" },
        -- Button skin.
        {
            selectors = {"button"},
            priority = 3,
            width = "auto",
            height = "auto",
            minWidth = 72,
            minHeight = 26,
            hpad = 12,
            vpad = 4,
            hmargin = 4,
            vmargin = 2,
            borderBox = true,
            bgimage = true,
            bgcolor = "@bgAlt",
            borderWidth = 1,
            borderColor = "@border",
            cornerRadius = 3,
            fontSize = 14,
            fontWeight = "bold",
            color = "@fg",
            textAlignment = "center",
        },
        {
            selectors = {"button", "hover"},
            priority = 3,
            bgcolor = "@accentHover",
            borderColor = "@fg",
            color = "@bg",
            transitionTime = 0.1,
        },
        {
            selectors = {"button", "press"},
            priority = 3,
            bgcolor = "@accent",
            color = "@bg",
            brightness = 0.85,
        },
        {
            selectors = {"button", "disabled"},
            priority = 3,
            bgcolor = "@bgAlt",
            borderColor = "@fgMuted",
            color = "@fgMuted",
        },
        -- Checkbox skin (engine default is height 30 / 18pt, too tall for body text).
        {
            selectors = {"checkbox"},
            priority = 3,
            height = 24,
            width = "auto",
            halign = "left",
            valign = "center",
        },
        {
            selectors = {"checkbox-label"},
            priority = 3,
            fontSize = 14,
            color = "@fg",
            halign = "left",
            valign = "center",
            bold = true,
        },
        {
            selectors = {"check-background"},
            priority = 3,
            borderColor = "@border",
            borderWidth = 1,
            bgcolor = "@bgAlt",
        },
        { selectors = {"check-mark"}, priority = 3, bgcolor = "@fgStrong" },
        -- delete-item-button uses priority 10 internal styles, so beat at 11.
        { selectors = {"delete-item-button"}, priority = 11, bgcolor = "@fgMuted" },
        { selectors = {"delete-item-button", "hover"}, priority = 11, bgcolor = "@danger" },
        -- Slider label.
        {
            selectors = {"sliderLabel"},
            priority = 3,
            fontSize = 14,
            color = "@fg",
        },
    }
end

AbilityEditor.GetSharedWidgetStyles = _sharedWidgetStyles

--[[
    ============================================================================
    Shared form styles (exported)
    ============================================================================
    Mirrors _sharedWidgetStyles() but carries the stacked-label form row
    pattern (label above, control below) plus the field-label typography. Call
    this alongside GetSharedWidgetStyles in any editor that wants the DS
    form standard in one helper.

    Adopters use `classes = {"ds-field-row"}` for a row and
    `classes = {"ds-field-label"}` for its label. The inline variant
    ("ds-field-row-inline" + "ds-field-label-inline") reserves for compact
    fields like 3-digit numbers where stacking wastes vertical space.

    The "ds-" prefix is deliberate: we want a DS-wide name that's unambiguous
    in contexts (like the feature panel) where older "formPanel"/"formLabel"
    classes may still be in play.
]]
local function _sharedFormStyles(colors)
    local c = colors or COLORS
    return {
        {
            selectors = {"ds-field-row"},
            width = "100%",
            height = "auto",
            flow = "vertical",
            halign = "left",
            valign = "top",
            vmargin = 8,
            bgcolor = "clear",
        },
        {
            selectors = {"ds-field-label"},
            width = "100%",
            height = "auto",
            fontSize = 14,
            bold = true,
            color = "@fg",
            textAlignment = "left",
            bmargin = 4,
        },
        -- Inline rows: width = "auto" so the row shrinks to label + widget
        -- and anchors left. Using "100%" (the ability editor's
        -- nae-field-row-inline convention) produces a huge gap in wider
        -- containers like the feature panel's 900px content column
        -- because children with their own halign float to opposite ends
        -- of the wide row instead of packing tight.
        {
            selectors = {"ds-field-row-inline"},
            width = "auto",
            height = "auto",
            flow = "horizontal",
            halign = "left",
            valign = "center",
            vmargin = 8,
            bgcolor = "clear",
        },
        {
            selectors = {"ds-field-label-inline"},
            width = "auto",
            height = "auto",
            fontSize = 14,
            bold = true,
            color = "@fg",
            textAlignment = "left",
            valign = "center",
            rmargin = 10,
        },
        -- Field-level input/textarea/dropdown classes: match the ability
        -- editor's nae-field-* widths so labels and controls read as the
        -- same component family across editors.
        {
            selectors = {"ds-field-input"},
            priority = 4,
            width = "100%",
            height = 28,
            halign = "left",
            hpad = 6,
            vpad = 2,
            borderBox = true,
            fontSize = 14,
            textAlignment = "left",
        },
        -- Compact variant for short single-line fields (Name / Source).
        -- Narrower than the full-width ds-field-input so the row doesn't
        -- span the whole popup for a 20-char value.
        {
            selectors = {"ds-field-input", "ds-field-input-compact"},
            priority = 5,
            width = 420,
        },
        {
            selectors = {"ds-field-textarea"},
            priority = 4,
            width = "100%",
            height = "auto",
            minHeight = 60,
            halign = "left",
            hpad = 6,
            vpad = 4,
            borderBox = true,
            fontSize = 14,
            textAlignment = "topleft",
        },
        {
            selectors = {"ds-field-dropdown"},
            priority = 4,
            width = 280,
            height = 30,
            halign = "left",
            fontSize = 14,
        },
        {
            selectors = {"ds-field-hint"},
            width = "100%",
            height = "auto",
            fontSize = 12,
            italics = true,
            color = "@fgMuted",
            textAlignment = "left",
            tmargin = 2,
        },
    }
end

AbilityEditor.GetSharedFormStyles = _sharedFormStyles

--[[
    ============================================================================
    Themed dialog styles (exported)
    ============================================================================
    The "themed dialog" is the complete DS chrome pack: gold/cream palette
    outer frame, widget skin, form row pattern, compact nested-editor chrome.
    Splice it into the OUTERMOST dialog panel's `styles = {...}` list and
    every descendant inherits the theme -- no per-panel theming needed.

    Why this exists vs. combining GetSharedWidgetStyles + GetSharedFormStyles
    inline at each call site: the frame itself (framedPanel + prettyButton)
    and the compact sizing for nested editors (modifierEditorPanel,
    descendant formPanel/formLabel) were duplicated across call sites, and
    the framedPanel had a subtle bug -- base Styles.Panel applies
    dialogGradient (near-black) which can't be cleared by `gradient = nil`
    in a Lua style table (nil-valued keys are absent, so the base rule
    wins). This helper overrides with a flat gradient in our palette, so
    the frame's surface is truly "@bg" top-to-bottom.
]]
local function _themedDialogStyles(colors)
    local c = colors or COLORS
    local styles = {}

    -- Compose widget + form packs first.
    for _, rule in ipairs(_sharedWidgetStyles(c)) do
        styles[#styles+1] = rule
    end
    for _, rule in ipairs(_sharedFormStyles(c)) do
        styles[#styles+1] = rule
    end

    -- Flat white gradient. The engine MULTIPLIES bgcolor by the gradient's
    -- color at each pixel. Base Styles.Panel's framedPanel rule sets
    -- gradient to dialogGradient (near-black #000000 -> #060606); any
    -- bgcolor multiplied by that produces near-black. Supplying a flat
    -- white gradient lets bgcolor paint as-is (bgcolor * white = bgcolor).
    local flatGradient = gui.Gradient{
        point_a = {x = 0, y = 0},
        point_b = {x = 1, y = 1},
        stops = {
            {position = 0, color = "#ffffff"},
            {position = 1, color = "#ffffff"},
        },
    }

    -- Outer frame.
    styles[#styles+1] = {
        selectors = {"framedPanel"},
        priority = 3,
        bgimage = true,
        bgcolor = "@bg",
        borderColor = "@border",
        borderWidth = 2,
        gradient = flatGradient,
    }

    -- PrettyButton (Confirm/Cancel and similar).
    styles[#styles+1] = {
        selectors = {"label", "button", "prettyButton"},
        priority = 3,
        bgcolor = "@bgAlt",
        bgimage = true,
        color = "@fg",
        borderColor = "@border",
        borderWidth = 2,
        cornerRadius = 4,
        fontFace = "Berling",
        fontSize = 20,
        fontWeight = "bold",
        hmargin = 8,
        vmargin = 8,
        textAlignment = "center",
    }
    styles[#styles+1] = {
        selectors = {"label", "button", "prettyButton", "hover"},
        priority = 3,
        bgcolor = "@accentHover",
        color = "@bg",
        borderColor = "@fg",
    }
    styles[#styles+1] = {
        selectors = {"label", "button", "prettyButton", "press"},
        priority = 3,
        bgcolor = "@accent",
        color = "@bg",
        brightness = 0.85,
    }

    -- Inner content surface: transparent so the frame's themed surface
    -- shows through uninterrupted. Content-panel keeps its role as the
    -- scroll viewport; callers should wrap their children in a
    -- height="auto" inner panel so rows pack at the top instead of being
    -- distributed across the viewport height. See CharacterFeature's
    -- EditorPanel inner wrapper (pattern copied from the Create New
    -- Ability modal at AbilityEditorTemplates.lua:1436-1453).
    styles[#styles+1] = {
        selectors = {"content-panel"},
        priority = 6,
        bgcolor = "clear",
        valign = "top",
        hpad = 16,
        vpad = 12,
        borderBox = true,
    }

    -- Nested modifier / behavior editor panels: themed card chrome.
    -- (Kept for callers that still use the classic modifierEditorPanel
    -- class; new callers should use the nae-behavior-* classes below.)
    styles[#styles+1] = {
        selectors = {"modifierEditorPanel"},
        priority = 6,
        bgcolor = "@bgAlt",
        borderColor = "@border",
        borderWidth = 1,
        pad = 6,
        vmargin = 6,
    }
    styles[#styles+1] = {
        selectors = {"modifierHeadingLabel"},
        priority = 6,
        fontSize = 16,
        bold = true,
        color = "@fgStrong",
        height = "auto",
        bmargin = 4,
    }

    -- Shared nae-behavior-* chrome for modifier / behavior list items.
    -- Mirrors the ability editor's effects section so feature panel
    -- modifiers visually match ability editor behaviors.
    styles[#styles+1] = {
        selectors = {"nae-behavior-item"},
        width = "100%",
        height = "auto",
        flow = "vertical",
        halign = "left",
        valign = "top",
        bgcolor = "clear",
    }
    styles[#styles+1] = {
        selectors = {"nae-behavior-header"},
        width = "100%",
        height = "auto",
        flow = "horizontal",
        halign = "left",
        valign = "center",
        bgimage = true,
        bgcolor = "@bgAlt",
        border = {y1 = 0, y2 = 1, x1 = 0, x2 = 0},
        borderColor = "@border",
        hpad = 8,
        vpad = 6,
        borderBox = true,
    }
    styles[#styles+1] = {
        selectors = {"nae-behavior-summary"},
        width = "auto",
        height = "auto",
        fontSize = 16,
        bold = true,
        color = "@fgStrong",
        halign = "left",
        valign = "center",
        textAlignment = "left",
    }
    styles[#styles+1] = {
        selectors = {"nae-behavior-controls"},
        width = "auto",
        height = "auto",
        flow = "horizontal",
        halign = "right",
        valign = "center",
        bgcolor = "clear",
    }
    styles[#styles+1] = {
        selectors = {"nae-behavior-copy-btn"},
        priority = 3,
        width = "auto",
        height = "auto",
        fontSize = 11,
        bold = true,
        color = "@fgMuted",
        valign = "center",
        rmargin = 8,
        hpad = 6,
        vpad = 2,
        borderWidth = 1,
        borderColor = "@border",
        cornerRadius = 2,
        bgimage = true,
        bgcolor = "@bgAlt",
        borderBox = true,
    }
    styles[#styles+1] = {
        selectors = {"nae-behavior-copy-btn", "hover"},
        priority = 3,
        bgcolor = "@accentHover",
        color = "@bg",
        borderColor = "@fg",
    }
    styles[#styles+1] = {
        selectors = {"nae-behavior-copy-btn", "press"},
        priority = 3,
        bgcolor = "@accent",
        color = "@bg",
    }
    styles[#styles+1] = {
        selectors = {"nae-behavior-arrow"},
        width = 24,
        height = 12,
        valign = "center",
        bgimage = "panels/hud/down-arrow.png",
        bgcolor = "@fgStrong",
        lmargin = 4,
        transitionTime = 0.15,
    }
    styles[#styles+1] = {
        selectors = {"nae-behavior-arrow", "nae-up"},
        scale = {x = 1, y = -1},
    }
    styles[#styles+1] = {
        selectors = {"nae-behavior-arrow", "disabled"},
        bgcolor = "@fgMuted",
    }
    styles[#styles+1] = {
        selectors = {"nae-behavior-arrow", "hover"},
        bgcolor = "@fg",
    }
    styles[#styles+1] = {
        selectors = {"nae-behavior-arrow", "disabled", "hover"},
        bgcolor = "@fgMuted",
    }
    styles[#styles+1] = {
        selectors = {"nae-behavior-content"},
        width = "100%",
        height = "auto",
        flow = "vertical",
        halign = "left",
        valign = "top",
        bgcolor = "clear",
        hpad = 8,
        vpad = 4,
    }
    styles[#styles+1] = {
        selectors = {"nae-behavior-divider"},
        width = "100%",
        height = 1,
        bgimage = true,
        bgcolor = "#966D4B66",
        vmargin = 4,
    }

    -- Stacked-label form pattern for modifier sub-editor rows: label on
    -- its own line above the control, matching the outer feature panel's
    -- Name / Source / Description fields. Rows that want multiple inputs
    -- side-by-side (Modify Power Roll's "Replace in Table" / "New Text"
    -- pair, damage-type swaps, etc.) opt in with the `formPanel-inline`
    -- class, which restores the legacy horizontal layout + a fixed-width
    -- label column. Parent-class selectors target the label and widgets
    -- inside inline rows so the opt-in is a single class flip on the
    -- parent -- children don't need to know.
    styles[#styles+1] = {
        selectors = {"formPanel"},
        priority = 7,
        flow = "vertical",
        width = "100%",
        height = "auto",
        minHeight = 0,
        halign = "left",
        valign = "top",
        pad = 0,
        vmargin = 8,
    }
    styles[#styles+1] = {
        selectors = {"formPanel-inline"},
        priority = 8,
        flow = "horizontal",
        width = "auto",
        halign = "left",
        valign = "center",
        vmargin = 4,
    }
    styles[#styles+1] = {
        selectors = {"formLabel"},
        priority = 7,
        width = "100%",
        halign = "left",
        valign = "top",
        fontSize = 14,
        bold = true,
        color = "@fg",
        textAlignment = "left",
        hmargin = 0,   -- base Styles.Form sets hmargin = 8, which indents
                        -- the stacked-mode label text 8px to the right of
                        -- the input frame below. Zero it so the label
                        -- lines up with the input's visible left edge.
        bmargin = 4,
    }
    styles[#styles+1] = {
        selectors = {"formLabel", "parent:formPanel-inline"},
        priority = 8,
        width = 140,
        valign = "center",
        bmargin = 0,
    }
    -- formInput is the classic class most modifier sub-editors attach to
    -- their gui.Input. Themed version gets DS chrome + left halign so the
    -- input doesn't center in whatever container the modifier emitted.
    styles[#styles+1] = {
        selectors = {"formInput"},
        priority = 7,
        halign = "left",
        bgcolor = "@bgAlt",
        borderColor = "@border",
        borderWidth = 1,
        cornerRadius = 2,
        color = "@fg",
        fontSize = 14,
        height = 26,
        hpad = 6,
        vpad = 2,
        borderBox = true,
        textAlignment = "left",
    }

    -- Alignment fix 1: callers of gui.GoblinScriptInput typically pass
    -- `classes = "formInput"`, which brings a 6px hpad on the outer
    -- wrapper Panel. That hpad reserves layout space on the left, so
    -- the inner (visible) Input's frame sits 6px to the right of a
    -- plain gui.Input's frame in the row above, AND the condition-box
    -- edge doesn't line up with the Macro-input-box edge in the same
    -- column. The outer wrapper has no bgimage so its border doesn't
    -- render anyway -- only the hpad has visible effect on layout.
    --
    -- Fix: zero hpad on the outer wrapper (tagged `goblinscript-outer`
    -- from the widget itself in DMHub Core Panels/GoblinScriptEditor.lua)
    -- so the inner Input sits flush-left with plain Inputs. Leave the
    -- inner `goblinscript-inner-input` alone so it keeps its default
    -- 6px hpad -- that's the gap between the visible box border and
    -- the editable text, matching what plain Inputs show.
    styles[#styles+1] = {
        selectors = {"goblinscript-outer"},
        priority = 8,
        hpad = 0,
    }

    -- Alignment fix 2: the engine base pack gives dropdownLabel a
    -- built-in 6px hmargin + fontSize 18 (DMHub Titlescreen/Styles.lua:284).
    -- Inside a themed dialog the dropdown's chosen-text then sits 6px
    -- right of the input text below it, and renders visibly larger.
    -- Align with input body by zeroing the hmargin and dropping the
    -- fontSize to match formInput's 14.
    styles[#styles+1] = {
        selectors = {"dropdownLabel"},
        priority = 8,
        hmargin = 0,
        fontSize = 14,
        fontFace = "Berling",
        color = "@fg",
    }

    -- gui.Table theming. The engine's Styles.Table pack paints rows in
    -- neutral grays (#222 / #444) and white labels -- jarring inside the
    -- DS gold/cream frame. Override at priority 8 so the theme wins
    -- wherever `Styles.Table` is spliced alongside these styles. Applies
    -- to every gui.Table rendered under a themed dialog (power roll tier
    -- table, rollable tables, etc.). Row bg alternates between PANEL_BG
    -- and a slightly-lighter offset to keep the stripe subtle; a thin
    -- gold hairline separates rows. Labels pick up CREAM_BRIGHT; inputs
    -- nested in rows still use the formInput theming.
    styles[#styles+1] = {
        selectors = {"row"},
        priority = 8,
        width = "auto",
        height = "auto",
        bgimage = true,
        border = {y1 = 0, y2 = 1, x1 = 0, x2 = 0},
        borderColor = "#966D4B55",
    }
    styles[#styles+1] = {
        selectors = {"row", "oddRow"},
        priority = 8,
        bgcolor = "@bgAlt",
    }
    styles[#styles+1] = {
        selectors = {"row", "evenRow"},
        priority = 8,
        bgcolor = "@bg",
    }
    styles[#styles+1] = {
        selectors = {"row", "highlight"},
        priority = 8,
        bgcolor = "@accentHover",
    }
    styles[#styles+1] = {
        selectors = {"row", "label"},
        priority = 8,
        pad = 8,
        fontSize = 16,
        color = "@fg",
        width = "auto",
        height = "auto",
    }

    -- External consumers (CharacterFeature, ActivatedAbilityEditor) iterate
    -- this list with `for _, rule in ipairs(...)` and append to a local
    -- styles array -- they don't run the result through MergeStyles, so any
    -- @-token references in our rules would survive as literal strings and
    -- render as invalid colors. Resolve @-tokens against the active scheme
    -- here so the returned rules are ready to splice straight into a panel.
    return ThemeEngine.MergeTokens(styles)
end

AbilityEditor.GetThemedDialogStyles = _themedDialogStyles

--[[
    ============================================================================
    Nav button factory
    ============================================================================
    A nav button's visual state is driven entirely by its "selected" class,
    which the root panel flips in the nav.selectSection callback. No rebuild
    on click per UI_BEST_PRACTICES (panels toggle state rather than re-create).
]]
local function _makeNavButton(sectionDef, onSelect)
    return gui.Label{
        classes = {"nae-nav-button"},
        id = "nav_" .. sectionDef.id,
        text = sectionDef.label,
        data = {
            sectionId = sectionDef.id,
        },
        click = function(element)
            onSelect(sectionDef.id)
        end,
    }
end

--[[
    ============================================================================
    Overview section
    ============================================================================
    Mirrors the field set scattered across the classic editor's left+right
    columns that players perceive as "identity" info. Keeping them together
    here aligns with the user's mental model ("what is this ability called,
    what category is it, what does the tooltip say"). Behaviors and costs
    live in their own sections.

    Every change handler fires `refreshAbility` (for conditional siblings
    like the Villain Action dropdown) and `refreshPreview` (so the right
    column's tooltip card reflects the edit live).
]]
local function _makeFieldRow(labelText, childElement)
    return gui.Panel{
        classes = {"nae-field-row"},
        children = {
            gui.Label{
                classes = {"nae-field-label"},
                text = labelText,
            },
            childElement,
        },
    }
end

-- Forward-declared so _buildOverviewSection can reference it before the
-- assignment (the body below) runs. Lua resolves the name lexically at
-- call time; without the forward local it would be treated as a global.
local _buildModesBlock

--[[
    Implementation Status + Implementation Notes rows.

    Shared by the New Ability Editor's Overview section and the New Triggered
    Ability Editor's Trigger section (via AbilityEditor.BuildImplementationBlock)
    so both surfaces write the same `implementation` / `implementationDetails`
    fields with identical layout and collapse behaviour. TriggeredAbility
    derives from ActivatedAbility, so the fields exist on both.

    Returns an array of child elements to splice into a section's `children`.
]]
local function _buildImplementationBlock(ability, fireChange)
    local children = {}

    -- Implementation status (0/1/2 traffic-light widget). Inline layout:
    -- the 148x32 widget is compact enough to sit to the right of its
    -- label on a single row, keeping the vertical space tight.
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row-inline"},
        children = {
            gui.Label{
                classes = {"nae-field-label-inline"},
                text = "Implementation Status",
            },
            gui.ImplementationStatusPanel{
                halign = "left",
                valign = "center",
                value = ability:try_get("implementation", 1),
                change = function(element)
                    ability.implementation = element.value
                    fireChange()
                end,
                -- The base ImplementationStatusPanel has mismatched arrow
                -- heights (left=24, right=32). Fix the right arrow to 24
                -- after construction by walking children.
                create = function(element)
                    for _, child in ipairs(element.children) do
                        if child.height == 32 then
                            child.height = 24
                        end
                    end
                end,
            },
        },
    }

    -- Implementation details: only relevant when status != 1 (fully
    -- implemented). Collapse animation so toggling status hides it smoothly.
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row",
                   cond(ability:try_get("implementation", 1) == 1, "collapsed-anim")},
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", ability:try_get("implementation", 1) == 1)
        end,
        refreshImplementation = function(element)
            element:SetClass("collapsed-anim", ability:try_get("implementation", 1) == 1)
        end,
        children = {
            gui.Label{
                classes = {"nae-field-label"},
                text = "Implementation Notes",
            },
            gui.Input{
                classes = {"nae-field-textarea"},
                placeholderText = "Notes on unfinished parts...",
                multiline = true,
                textAlignment = "topleft",
                characterLimit = 2048,
                text = ability:try_get("implementationDetails", ""),
                change = function(element)
                    ability.implementationDetails = element.text
                    fireChange()
                end,
            },
        },
    }

    return children
end

AbilityEditor.BuildImplementationBlock = _buildImplementationBlock

local function _buildOverviewSection(ability, fireChange)
    local children = {}

    -- Name
    children[#children + 1] = _makeFieldRow("Name",
        gui.Input{
            classes = {"nae-field-input"},
            text = ability.name or "",
            change = function(element)
                ability.name = element.text
                fireChange()
            end,
        }
    )

    -- Category (DS has categorization like Heroic Ability / Villain Action / etc.)
    if GameSystem.hasAbilityCategorization then
        local categoryOptions = {}
        for category, _ in pairs(GameSystem.abilityCategories) do
            categoryOptions[#categoryOptions + 1] = {
                id = category,
                text = category,
            }
        end

        children[#children + 1] = _makeFieldRow("Category",
            gui.Dropdown{
                classes = {"nae-field-dropdown"},
                idChosen = ability.categorization,
                options = categoryOptions,
                sort = true,
                change = function(element)
                    ---@cast element Dropdown
                    ability.categorization = element.idChosen
                    fireChange()
                end,
            }
        )

        -- Villain Action sub-dropdown. Only shown when category is "Villain
        -- Action". Using `collapsed-anim` so it slides when the category
        -- changes rather than rebuilding.
        children[#children + 1] = gui.Panel{
            classes = {"nae-field-row",
                       cond(ability:try_get("categorization") == "Villain Action", nil, "collapsed-anim")},
            refreshAbility = function(element)
                element:SetClass("collapsed-anim", ability:try_get("categorization") ~= "Villain Action")
            end,
            children = {
                gui.Label{
                    classes = {"nae-field-label"},
                    text = "Villain Action",
                },
                gui.Dropdown{
                    classes = {"nae-field-dropdown"},
                    idChosen = ability:try_get("villainAction", "none"),
                    options = {
                        { id = "none", text = "None" },
                        { id = "Villain Action 1", text = "Villain Action 1" },
                        { id = "Villain Action 2", text = "Villain Action 2" },
                        { id = "Villain Action 3", text = "Villain Action 3" },
                    },
                    change = function(element)
                        ---@cast element Dropdown
                        ability.villainAction = element.idChosen
                        fireChange()
                    end,
                },
            },
        }
    end

    -- Keywords chip list + add dropdown.
    if GameSystem.hasAbilityKeywords then
        local keywordRow
        keywordRow = gui.Panel{
            classes = {"nae-field-row"},
            -- Rebuild chips on keyword change. We can't use the same element
            -- to also host the add-dropdown (the add dropdown itself fires
            -- change, which needs to clear its idChosen), so keep them as
            -- sibling panels.
            children = {
                gui.Label{
                    classes = {"nae-field-label"},
                    text = "Keywords",
                },
                -- Chip list -- re-renders from ability.keywords on refresh.
                gui.Panel{
                    id = "keywordChips",
                    width = "100%",
                    height = "auto",
                    flow = "horizontal",
                    wrap = true,
                    halign = "left",
                    valign = "top",
                    bmargin = 4,
                    bgcolor = "clear",
                    create = function(element)
                        element:FireEvent("refreshKeywords")
                    end,
                    refreshKeywords = function(element)
                        local chips = {}
                        local sortedKeys = {}
                        for keyword, _ in pairs(ability.keywords or {}) do
                            sortedKeys[#sortedKeys + 1] = keyword
                        end
                        table.sort(sortedKeys)

                        for _, keyword in ipairs(sortedKeys) do
                            local k = keyword
                            chips[#chips + 1] = gui.Panel{
                                classes = {"nae-keyword-chip"},
                                children = {
                                    gui.Label{
                                        classes = {"nae-keyword-chip-label"},
                                        text = ActivatedAbility.CanonicalKeyword(k),
                                    },
                                    gui.Button{
                                        classes = {"deleteButton", "sizeXxs"},
                                        halign = "right",
                                        valign = "center",
                                        click = function()
                                            ability:RemoveKeyword(k)
                                            fireChange()
                                        end,
                                    },
                                },
                            }
                        end

                        element.children = chips
                    end,
                },
                -- Add-keyword dropdown. Rebuilds its option list whenever
                -- keywords change so already-added entries disappear.
                gui.Dropdown{
                    id = "keywordAdd",
                    classes = {"nae-field-dropdown"},
                    sort = true,
                    hasSearch = true,
                    textOverride = "Add Keyword...",
                    idChosen = "none",
                    create = function(element)
                        local options = {}
                        for keyword, _ in pairs(GameSystem.abilityKeywords) do
                            if not ability.keywords[keyword] then
                                options[#options + 1] = {
                                    id = keyword,
                                    text = keyword,
                                }
                            end
                        end
                        element.options = options
                        element:SetClass("collapsed", #options == 0)
                    end,
                    refreshKeywords = function(element)
                        element:FireEvent("create")
                    end,
                    change = function(element)
                        if element.idChosen ~= "none" then
                            ability:AddKeyword(element.idChosen)
                            element.idChosen = "none"
                            fireChange()
                        end
                    end,
                },
            },
        }
        children[#children + 1] = keywordRow
    end

    -- Flavor Text
    children[#children + 1] = _makeFieldRow("Flavor Text",
        gui.Input{
            classes = {"nae-field-textarea"},
            placeholderText = "Italicized narrative (not mechanics)...",
            multiline = true,
            textAlignment = "topleft",
            characterLimit = 2000,
            text = ability:try_get("flavor", ""),
            change = function(element)
                ability.flavor = element.text
                fireChange()
            end,
        }
    )

    -- Effect Before Power Roll (preDescription)
    children[#children + 1] = _makeFieldRow("Effect Before Power Roll",
        gui.Input{
            classes = {"nae-field-textarea"},
            placeholderText = "Effect text shown before the power roll tiers...",
            multiline = true,
            textAlignment = "topleft",
            characterLimit = 2000,
            text = ability:try_get("preDescription", ""),
            change = function(element)
                ability.preDescription = element.text
                fireChange()
            end,
        }
    )

    -- Effect After Power Roll (description)
    children[#children + 1] = _makeFieldRow("Effect After Power Roll",
        gui.Input{
            classes = {"nae-field-textarea"},
            placeholderText = "Effect text shown after the power roll tiers...",
            multiline = true,
            textAlignment = "topleft",
            characterLimit = 2000,
            text = ability:try_get("description", ""),
            change = function(element)
                ability.description = element.text
                fireChange()
            end,
        }
    )

    -- Implementation Status + Implementation Notes (shared with the New
    -- Triggered Ability Editor).
    for _, c in ipairs(_buildImplementationBlock(ability, fireChange)) do
        children[#children + 1] = c
    end

    -- Source Reference. SourceReference:Editor already emits its own
    -- "Source:" label + Page sub-row inside a self-contained panel, so we
    -- drop it in as a bare field row without an outer label to avoid
    -- duplicating the heading. We still wrap in a nae-field-row so the
    -- margins line up with the rest of the form.
    local m_source = ability:try_get("sourceReference") or SourceReference.new{}
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row"},
        children = {
            m_source:Editor{
                object = ability,
                width = "100%",
                height = "auto",
                change = function(element)
                    ability.sourceReference = m_source
                    fireChange()
                end,
            },
        },
    }

    -- Display Order -- numeric, governs ability-list sort order. The input
    -- sits inline with its label (horizontal row); stacking label-above for
    -- a 3-digit integer wastes vertical space and looks odd next to the
    -- Source row above it.
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row-inline"},
        children = {
            gui.Label{
                classes = {"nae-field-label-inline"},
                text = "Display Order (lower shows first)",
            },
            gui.Input{
                classes = {"nae-field-input"},
                width = 80,
                height = 28,
                halign = "left",
                valign = "center",
                text = tostring(ability:try_get("displayOrder", 0)),
                change = function(element)
                    if tonumber(element.text) ~= nil then
                        ability.displayOrder = tonumber(element.text)
                    end
                    element.text = tostring(ability:try_get("displayOrder", 0))
                    fireChange()
                end,
            },
        },
    }

    --------------------------------------------------------------------------
    -- Modes & Variations (extracted via _buildModesBlock below)
    --------------------------------------------------------------------------
    for _, c in ipairs(_buildModesBlock(ability, fireChange)) do
        children[#children + 1] = c
    end

    -- Bottom padding so the last field doesn't sit flush against the panel edge.
    children[#children + 1] = gui.Panel{
        width = "100%", height = 12, bgcolor = "clear",
    }

    return children
end

-- Modes + Variations block, extracted from _buildOverviewSection so the
-- Triggered Ability Editor can inject it into its Trigger section.
-- Returns a children array with the Modes dropdown + conditional mode list.
-- The block writes to ability.multipleModes (false/true/"variations") and
-- ability.modeList (array of {text, rules, condition, hasAbility, variation}).
_buildModesBlock = function(ability, fireChange)
    local children = {}
    ---@type Panel
    local modesListPanel = nil

    children[#children + 1] = _makeFieldRow("Modes",
        gui.Dropdown{
            classes = {"nae-field-dropdown"},
            idChosen = ability:try_get("multipleModes", false),
            options = {
                {id = false,        text = "No Modes"},
                {id = true,         text = "Multiple Modes"},
                {id = "variations", text = "Ability Variations"},
            },
            change = function(element)
                ---@cast element Dropdown
                ability.multipleModes = element.idChosen
                if ability.multipleModes and ability:try_get("modeList") == nil then
                    ability.modeList = {}
                end
                fireChange()
                if modesListPanel ~= nil then
                    modesListPanel:FireEventTree("refreshModes")
                end
            end,
        }
    )

    -- Mode list (visible only when multipleModes is truthy)
    modesListPanel = gui.Panel{
        classes = {"nae-field-subgroup",
                   cond(ability:try_get("multipleModes"), nil, "collapsed-anim")},
        flow = "vertical",
        width = "100%",
        height = "auto",

        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not ability:try_get("multipleModes"))
        end,

        refreshModes = function(element)
            if ability:try_get("modeList") == nil then return end

            local modeChildren = {}

            -- Help text
            modeChildren[#modeChildren + 1] = gui.Label{
                classes = {"nae-field-hint"},
                text = "Behaviors in Effects can be assigned to specific modes.",
                bmargin = 8,
            }

            -- Target first, then mode (Heal): turning this on adds a Target Filter
            -- and Unavailable Text to every mode below. Not offered for Ability
            -- Variations, which swap in a whole other ability when a mode is picked.
            local plainModes = ability:try_get("multipleModes") == true
            local modeAfterTargeting = plainModes and ability:try_get("chooseModeAfterTargeting", false) == true
            modeChildren[#modeChildren + 1] = gui.Panel{
                classes = {"nae-field-row-inline", cond(plainModes, nil, "collapsed")},
                children = {
                    gui.Check{
                        classes = {"nae-toggle-check"},
                        text = "Choose Mode After Targeting",
                        value = modeAfterTargeting,
                        hover = gui.Tooltip("Mode buttons appear after the caster chooses their target. When a mode's Target Filter fails for a target, the Unavailable Text is shown instead of its button, explaining why."),
                        change = function(el)
                            ability.chooseModeAfterTargeting = el.value
                            fireChange()
                            modesListPanel:FireEventTree("refreshModes")
                        end,
                    },
                },
            }

            -- Existing mode entries
            for i, modeEntry in ipairs(ability.modeList) do
                local idx = i
                local entry = modeEntry

                -- Mode name + delete
                modeChildren[#modeChildren + 1] = gui.Panel{
                    classes = {"nae-field-row"},
                    children = {
                        gui.Label{
                            classes = {"nae-field-label"},
                            text = string.format("Mode %d", idx),
                        },
                        gui.Panel{
                            width = "100%",
                            height = "auto",
                            flow = "horizontal",
                            halign = "left",
                            valign = "center",
                            bgcolor = "clear",
                            children = {
                                gui.Input{
                                    classes = {"nae-field-input"},
                                    width = "100%-24",
                                    text = entry.text or "",
                                    change = function(el)
                                        entry.text = el.text
                                        fireChange()
                                    end,
                                },
                                gui.Button{
                                    classes = {"deleteButton", "sizeXxs"},
                                    halign = "right",
                                    valign = "center",
                                    lmargin = 6,
                                    click = function()
                                        table.remove(ability.modeList, idx)
                                        fireChange()
                                        modesListPanel:FireEventTree("refreshModes")
                                    end,
                                },
                            },
                        },
                    },
                }

                -- Mode Details (rules text)
                modeChildren[#modeChildren + 1] = gui.Panel{
                    classes = {"nae-field-row"},
                    children = {
                        gui.Label{
                            classes = {"nae-field-label"},
                            text = "Mode Details",
                        },
                        gui.Input{
                            classes = {"nae-field-textarea"},
                            minHeight = 30,
                            characterLimit = 300,
                            placeholderText = "Enter rules details...",
                            multiline = true,
                            textAlignment = "topleft",
                            text = entry.rules or "",
                            change = function(el)
                                entry.rules = el.text
                                fireChange()
                            end,
                        },
                    },
                }

                -- Mode Condition (GoblinScript) -- width must be numeric
                -- for gui.GoblinScriptInput (it does width - 40 internally).
                modeChildren[#modeChildren + 1] = _makeFieldRow("Mode Condition",
                    gui.GoblinScriptInput{
                        classes = {"nae-field-input"},
                        width = 280,
                        value = entry.condition or "",
                        change = function(el)
                            entry.condition = el.value
                            fireChange()
                        end,
                        documentation = {
                            domains = ability:try_get("domains"),
                            help = "GoblinScript to determine whether this mode is available.",
                            output = "boolean",
                            examples = {
                                {
                                    script = "hitpoints >= Max Hitpoints / 2",
                                    text = "Available only if HP is above half.",
                                },
                            },
                            subject = creature.helpSymbols,
                            subjectDescription = "The creature using the ability.",
                            symbols = {
                                subject = {
                                    name = "Subject",
                                    type = "creature",
                                    desc = "The creature using the ability.",
                                },
                            },
                        },
                    }
                )

                -- Mode Condition Reason. Blank (the default) keeps the original
                -- behaviour: a mode whose condition fails is not offered at all.
                -- Fill it in and the mode is offered anyway, greyed out and
                -- annotated with this text, so the player can see what they are
                -- missing and the table can still allow it.
                modeChildren[#modeChildren + 1] = gui.Panel{
                    classes = {"nae-field-row"},
                    children = {
                        gui.Label{
                            classes = {"nae-field-label"},
                            text = "Condition Reason",
                        },
                        gui.Input{
                            classes = {"nae-field-input"},
                            characterLimit = 200,
                            placeholderText = "Blank: hide the mode when unavailable",
                            text = entry.conditionReason or "",
                            change = function(el)
                                entry.conditionReason = el.text
                                fireChange()
                            end,
                        },
                    },
                }

                if modeAfterTargeting then
                    -- Stored as targetCondition. Checked against the chosen target once one
                    -- is picked (unlike Mode Condition, which only sees the caster).
                    modeChildren[#modeChildren + 1] = _makeFieldRow("Target Filter",
                        gui.GoblinScriptInput{
                            classes = {"nae-field-input"},
                            width = 280,
                            value = entry.targetCondition or "",
                            change = function(el)
                                entry.targetCondition = el.value
                                fireChange()
                            end,
                            documentation = ActivatedAbility.ModeTargetFilterDocs(ability:try_get("domains")),
                        }
                    )

                    modeChildren[#modeChildren + 1] = _makeFieldRow("Unavailable Text",
                        gui.Input{
                            classes = {"nae-field-input"},
                            characterLimit = 200,
                            placeholderText = "Shown when the target fails the filter",
                            text = entry.targetUnavailableText or "",
                            change = function(el)
                                entry.targetUnavailableText = el.text
                                fireChange()
                            end,
                        }
                    )
                end

                -- "Has Ability" checkbox + Edit button (variations only)
                modeChildren[#modeChildren + 1] = gui.Panel{
                    classes = {"nae-field-row",
                               cond(ability:try_get("multipleModes") == "variations", nil, "collapsed-anim")},
                    flow = "horizontal",
                    halign = "left",
                    valign = "center",

                    refreshAbility = function(el)
                        el:SetClass("collapsed-anim", ability:try_get("multipleModes") ~= "variations")
                    end,

                    children = {
                        gui.Check{
                            classes = {"nae-toggle-check"},
                            text = "Has Ability",
                            value = entry.hasAbility or false,
                            change = function(el)
                                entry.hasAbility = el.value
                                fireChange()
                                modesListPanel:FireEventTree("refreshModes")
                            end,
                        },
                        gui.Button{
                            classes = {cond(entry.hasAbility, nil, "collapsed")},
                            text = "Edit Ability",
                            lmargin = 8,
                            refreshModes = function(el)
                                el:SetClass("collapsed", not entry.hasAbility)
                            end,
                            click = function(el)
                                if entry.variation == nil then
                                    entry.variation = ActivatedAbility.Create{
                                        name = ability.name,
                                        categorization = ability:try_get("categorization"),
                                        iconid = ability:try_get("iconid"),
                                        description = entry.rules,
                                        domains = ability:try_get("domains"),
                                    }
                                end
                                el.root:AddChild(
                                    entry.variation:ShowEditActivatedAbilityDialog{})
                            end,
                        },
                    },
                }

                -- Divider between modes
                if i < #ability.modeList then
                    modeChildren[#modeChildren + 1] = gui.Panel{
                        classes = {"nae-behavior-divider"},
                    }
                end
            end

            -- "New Mode" input
            modeChildren[#modeChildren + 1] = _makeFieldRow("New Mode",
                gui.Input{
                    classes = {"nae-field-input"},
                    text = "",
                    placeholderText = "Enter new mode name...",
                    change = function(el)
                        if el.text ~= "" then
                            ability.modeList[#ability.modeList + 1] = {
                                text = el.text,
                            }
                            el.text = ""
                            fireChange()
                            modesListPanel:FireEventTree("refreshModes")
                        end
                    end,
                }
            )

            element.children = modeChildren
        end,

        create = function(element)
            element:FireEvent("refreshModes")
        end,
    }
    children[#children + 1] = modesListPanel

    return children
end

--[[
    ============================================================================
    Cost & Action section
    ============================================================================
    Gathers the fields that answer "what does this ability cost to use?" --
    Action resource, non-Action resource cost, channeled resources, Strain,
    and Persistence.

    Three fields from the classic editor are intentionally DROPPED here:

    1. Reaction Trigger (reactionInfo.type) -- a 5e holdover. In Draw Steel
       the underlying ActivatedAbilityReaction.types list only contains
       "None" + "Enemy moves out of reach", and the UI row is gated on
       actionResource.isreaction (only Free Triggered Action has it true).
       YAML scan across the whole compendium turns up just 2 orphaned uses
       (Summoner's Melee/Ranged Summoner Strike) and both have Main Action
       selected so the row has never actually been visible to those authors.

    2. Num. Actions (actionNumber) -- also a 5e holdover. Gated on
       actionResource.useQuantity, which no Draw Steel action resource
       has set to true. Zero YAML files set actionNumber anywhere.

    3. Attribute (attributeOverride / attributeOverrideMulti) -- gated at
       the GameSystem level by GameSystem.abilitiesHaveAttribute, which
       Draw Steel sets to false. Every DS ability serialises attributeOverride
       with the default "no_attribute" value; none have a real attribute set.

    We do NOT strip these fields from the ability object on save. If an
    imported ability has stale values they round-trip unchanged; we simply
    don't render controls for them. That keeps the editor non-destructive
    against legacy data.
]]
local function _buildCostAndActionSection(ability, fireChange)
    local children = {}

    -- characterResources is a GetTable-backed table; lookup here so the
    -- useQuantity predicates below are cheap. The table itself is fairly
    -- static at edit time; if a new resource is authored live we'll miss
    -- it until the editor reopens, which is acceptable.
    local resourceTable = dmhub.GetTable("characterResources") or {}

    local function resourceCostHasQuantity()
        local id = ability:try_get("resourceCost", "none")
        local r = resourceTable[id]
        if r == nil then return false end
        return r:try_get("useQuantity", false) == true
    end

    local function channelActive()
        return ability:try_get("channeledResource", "none") ~= "none"
    end

    local function persistenceEnabled()
        return ability:try_get("persistence", {}).enabled == true
    end

    local function persistenceMode()
        return ability:try_get("persistence", {}).mode or "recast"
    end

    -- Non-Action resources for the Resource Cost + Channel Resource
    -- dropdowns. Matches the classic editor's construction in
    -- DMHub Compendium/ActivatedAbilityEditor.lua:67 so that the option
    -- list is identical between editors.
    local resourceOptions = {}
    for k, r in pairs(resourceTable) do
        if r.grouping ~= "Actions" and not r:try_get("hidden", false) then
            resourceOptions[#resourceOptions + 1] = { id = k, text = r.name }
        end
    end
    table.sort(resourceOptions, function(a, b) return a.text < b.text end)
    table.insert(resourceOptions, 1, { id = "none", text = "None" })

    -- 1. Action
    children[#children + 1] = _makeFieldRow("Action",
        gui.Dropdown{
            classes = {"nae-field-dropdown"},
            idChosen = ability:ActionResource() or "none",
            options = CharacterResource.GetActionOptions(),
            change = function(element)
                ---@cast element Dropdown
                ability.actionResourceId = element.idChosen
                fireChange()
            end,
        }
    )

    -- 1b. Used By: for a dynamic terrain object's abilities ("Main action
    -- (Adjacent creature)"). "Operated": the object is the caster and the
    -- adjacent creature spends the action. "Granted": the adjacent creature
    -- gets the ability as its own and can only use it on the object.
    local function usedById()
        if ability.operatedByAdjacentCreature then
            return "operated"
        elseif ability.grantedToAdjacentCreatures then
            return "granted"
        end
        return "self"
    end
    children[#children + 1] = _makeFieldRow("Used By",
        gui.Dropdown{
            classes = {"nae-field-dropdown"},
            idChosen = usedById(),
            options = {
                { id = "self", text = "This Creature" },
                { id = "operated", text = "Adjacent Creature, Object Acts" },
                { id = "granted", text = "Adjacent Creature, as Its Own" },
            },
            hover = gui.Tooltip("For objects such as a Field Ballista. Object Acts: a creature adjacent to the object uses the ability and spends the action, but the object is the caster, so range and rolls are the object's (Release Bolt). As Its Own: adjacent creatures get the ability as their own and can only use it on the object (Deactivate)."),
            change = function(element)
                ---@cast element Dropdown
                ability.operatedByAdjacentCreature = element.idChosen == "operated"
                ability.grantedToAdjacentCreatures = element.idChosen == "granted"
                fireChange()
            end,
        }
    )

    -- 1c. Turn to Face Target: an object caster (a ballista) turns toward its
    -- target while the ability is aimed. Speed and art direction are set on the
    -- object's Targetable component (Turn Speed, Facing).
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row-inline"},
        children = {
            gui.Check{
                classes = {"nae-toggle-check"},
                text = "Turn to Face Target",
                value = ability.aimCasterAtTarget == true,
                hover = gui.Tooltip("When an object casts this (a ballista firing), it turns to face its target while being aimed and keeps that facing once cast. Set its Turn Speed and Facing on the object's Targetable component."),
                change = function(element)
                    ability.aimCasterAtTarget = element.value
                    fireChange()
                end,
            },
        },
    }

    -- 2. Resource Cost
    children[#children + 1] = _makeFieldRow("Resource Cost",
        gui.Dropdown{
            classes = {"nae-field-dropdown"},
            idChosen = ability:try_get("resourceCost", "none"),
            options = resourceOptions,
            change = function(element)
                ---@cast element Dropdown
                ability.resourceCost = element.idChosen
                fireChange()
            end,
        }
    )

    -- 3. Num. Resources -- only shown when the selected resource has
    -- useQuantity = true. In Draw Steel that is Malice, Heroic Resource,
    -- Surges, Project Points, and Epic Resource; Recovery + Rampage +
    -- Hero Tokens are single-use flags and hide this row.
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row",
                   cond(resourceCostHasQuantity(), nil, "collapsed-anim")},
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not resourceCostHasQuantity())
        end,
        children = {
            gui.Label{
                classes = {"nae-field-label"},
                text = "Num. Resources",
            },
            gui.GoblinScriptInput{
                classes = {"nae-field-input"},
                width = 240,
                halign = "left",
                value = ability:try_get("resourceNumber", "1"),
                change = function(element)
                    ability.resourceNumber = element.value
                    fireChange()
                end,
                documentation = {
                    domains = ability.domains,
                    help = "GoblinScript that determines how many of the selected resource this ability costs. Usually a flat number; can reference the chosen mode or caster symbols.",
                    output = "number",
                    examples = {
                        {
                            script = "3",
                            text = "The ability costs 3 of the selected resource.",
                        },
                        {
                            script = "Mode = 2 then 3 else 1",
                            text = "Mode 2 costs 3 resources, other modes cost 1.",
                        },
                    },
                    subject = creature.helpSymbols,
                    subjectDescription = "The creature using the ability.",
                    symbols = {
                        mode = {
                            name = "Mode",
                            type = "number",
                            desc = "The numeric index of the chosen mode when an ability has multiple modes. Defaults to 1.",
                        },
                    },
                },
            },
        },
    }

    -- 4. Channel Resource
    children[#children + 1] = _makeFieldRow("Channel Resource",
        gui.Dropdown{
            classes = {"nae-field-dropdown"},
            idChosen = ability:try_get("channeledResource", "none"),
            options = resourceOptions,
            change = function(element)
                ---@cast element Dropdown
                ability.channeledResource = element.idChosen
                fireChange()
            end,
        }
    )

    -- 5. Channel sub-cluster: Max Channel, Cost per Charge, Channel
    -- Description. All three share the same reveal predicate (channel
    -- resource selected), so they live in a single subgroup container
    -- that collapses as a unit.
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-subgroup",
                   cond(channelActive(), nil, "collapsed-anim")},
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not channelActive())
        end,
        children = {
            -- Max Channel (blank = no limit) lives on its own row so the
            -- GoblinScript formula has room to breathe. Cost per Charge
            -- sits on the following row, flush-left with Max Channel.
            -- Explicit halign = "left" + lmargin = 0 on the row and label
            -- because the class cascade alone lets the row drift a few
            -- pixels right of the other Cost & Action labels; same fix
            -- pattern as the Cost per Charge row below.
            gui.Panel{
                classes = {"nae-field-row-inline"},
                halign = "left",
                lmargin = 0,
                children = {
                    gui.Label{
                        classes = {"nae-field-label-inline"},
                        text = "Max Channel",
                        halign = "left",
                        lmargin = 0,
                    },
                    gui.GoblinScriptInput{
                        classes = {"nae-field-input"},
                        width = 280,
                        height = 28,
                        valign = "center",
                        value = ability:try_get("maxChannel", ""),
                        change = function(element)
                            ability.maxChannel = element.value
                            fireChange()
                        end,
                        documentation = {
                            domains = ability.domains,
                            help = "Maximum amount of the channeled resource that can be committed to this ability. Leave blank for no limit.",
                            output = "number",
                            examples = {
                                {
                                    script = "3",
                                    text = "A maximum of 3 resources can be channeled.",
                                },
                                {
                                    script = "Level",
                                    text = "A number of resources equal to the caster's level.",
                                },
                            },
                            subject = creature.helpSymbols,
                            subjectDescription = "The creature using the ability.",
                        },
                    },
                },
            },

            -- Cost per Charge: narrow numeric input on its own inline row,
            -- directly under Max Channel. Note: explicit halign = "left" +
            -- lmargin = 0 on the row and the label, because without them
            -- the row's content drifts ~40px right of the Max Channel
            -- label above (likely an interaction between the narrow
            -- gui.Input and the nae-field-row-inline halign cascade).
            gui.Panel{
                classes = {"nae-field-row-inline"},
                halign = "left",
                lmargin = 0,
                children = {
                    gui.Label{
                        classes = {"nae-field-label-inline"},
                        text = "Cost per Charge",
                        halign = "left",
                        lmargin = 0,
                    },
                    gui.Input{
                        classes = {"nae-field-input"},
                        width = 60,
                        height = 28,
                        valign = "center",
                        characterLimit = 2,
                        text = tostring(ability:try_get("channelIncrement", 1)),
                        change = function(element)
                            local n = tonumber(element.text) or 1
                            ability.channelIncrement = n
                            element.text = tostring(n)
                            fireChange()
                        end,
                    },
                },
            },

            -- Channel Description stays on its own row (full-width text
            -- input benefits from the stacked label-above layout).
            gui.Panel{
                classes = {"nae-field-row"},
                children = {
                    gui.Label{
                        classes = {"nae-field-label"},
                        text = "Channel Description",
                    },
                    gui.Input{
                        classes = {"nae-field-input"},
                        characterLimit = 160,
                        text = ability:try_get("channelDescription", ""),
                        placeholderText = "Describe the channeling...",
                        change = function(element)
                            ability.channelDescription = element.text
                            fireChange()
                        end,
                    },
                },
            },
        },
    }

    -- 6. Strain (bare enable checkbox). When on, each behavior in the
    -- Effects section exposes a strained/unstrained selector (via the
    -- behavior's own editor -- see MCDMActivatedAbility.lua:3090) that
    -- filters the behavior on the caster's current Strained state. The
    -- ability also deep-copies and runs the "Strained During Ability"
    -- standard ability on cast (MCDMActivatedAbility.lua:2707). This row
    -- has no sub-fields; all the authoring happens at the behavior level.
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row-inline"},
        children = {
            gui.Check{
                classes = {"nae-toggle-check"},
                text = "Strain",
                value = ability:try_get("strain", {}).enabled == true,
                change = function(element)
                    local s = ability:get_or_add("strain", {})
                    s.enabled = element.value
                    fireChange()
                end,
            },
        },
    }

    -- 7. Persistence. Top-level enable check + an indented subgroup with
    -- the cost, mode, and mode-conditional options. The Edit Recast
    -- Ability button (recast_new mode only) opens a nested ability
    -- editor via ShowEditActivatedAbilityDialog -- which re-enters
    -- ActivatedAbility:GenerateEditor so the nested editor uses the
    -- same sectioned editor as the outer one.
    local persistenceSubgroup = gui.Panel{
        classes = {"nae-field-subgroup",
                   cond(persistenceEnabled(), nil, "collapsed-anim")},
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not persistenceEnabled())
        end,
        children = {
            -- Persistent cost per turn
            gui.Panel{
                classes = {"nae-field-row-inline"},
                children = {
                    gui.Label{
                        classes = {"nae-field-label-inline"},
                        text = "Persistent",
                    },
                    gui.Input{
                        classes = {"nae-field-input"},
                        width = 60,
                        height = 28,
                        halign = "left",
                        valign = "center",
                        characterLimit = 2,
                        text = tostring(ability:try_get("persistence", {}).cost or 1),
                        change = function(element)
                            local p = ability:get_or_add("persistence", {})
                            local n = tonumber(element.text) or 1
                            p.cost = n
                            element.text = tostring(n)
                            fireChange()
                        end,
                    },
                },
            },

            -- Mode dropdown (recast / recast_maneuver / recast_target /
            -- recast_with_one_target / recast_new / none). Options come
            -- from the base ActivatedAbility.PersistenceModes global
            -- defined in ActivatedAbilityEditor.lua:1242.
            _makeFieldRow("Behavior",
                gui.Dropdown{
                    classes = {"nae-field-dropdown"},
                    idChosen = persistenceMode(),
                    options = ActivatedAbility.PersistenceModes,
                    change = function(element)
                        ---@cast element Dropdown
                        local p = ability:get_or_add("persistence", {})
                        p.mode = element.idChosen
                        fireChange()
                    end,
                }
            ),

            -- Target Must Be In Range: only meaningful for recast_target.
            gui.Panel{
                classes = {"nae-field-row-inline",
                           cond(persistenceMode() == "recast_target", nil, "collapsed-anim")},
                refreshAbility = function(element)
                    element:SetClass("collapsed-anim", persistenceMode() ~= "recast_target")
                end,
                children = {
                    gui.Check{
                        classes = {"nae-toggle-check"},
                        text = "Target Must Be In Range",
                        value = ability:try_get("persistence", {}).inrange == true,
                        change = function(element)
                            local p = ability:get_or_add("persistence", {})
                            p.inrange = element.value
                            fireChange()
                        end,
                    },
                },
            },

            -- Edit Recast Ability button: only for recast_new. Lazily
            -- creates the recastNewAbility object on first click, then
            -- opens it in a nested dialog.
            gui.Panel{
                classes = {"nae-field-row-inline",
                           cond(persistenceMode() == "recast_new", nil, "collapsed-anim")},
                refreshAbility = function(element)
                    element:SetClass("collapsed-anim", persistenceMode() ~= "recast_new")
                end,
                children = {
                    gui.Button{
                        text = "Edit Recast Ability",
                        click = function(element)
                            if ability:try_get("recastNewAbility") == nil then
                                ability.recastNewAbility = ActivatedAbility.Create{
                                    name = ability.name,
                                    categorization = ability.categorization,
                                    iconid = ability.iconid,
                                    domains = ability.domains,
                                }
                            end
                            element.root:AddChild(ability.recastNewAbility:ShowEditActivatedAbilityDialog{})
                        end,
                    },
                },
            },
        },
    }

    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row"},
        flow = "vertical",
        children = {
            gui.Check{
                classes = {"nae-toggle-check"},
                text = "Persistence",
                value = persistenceEnabled(),
                change = function(element)
                    local p = ability:get_or_add("persistence", {})
                    p.enabled = element.value
                    fireChange()
                end,
            },
            persistenceSubgroup,
        },
    }

    -- 8. Special Properties. Boolean flags registered via
    -- ActivatedAbility.RegisterProperty (MCDMActivatedAbility.lua:3119).
    -- The classic editor exposes these through a "Add Special Property..."
    -- SetEditor; we render them as stacked nae-toggle-check rows so they
    -- match the section's styling. Iterating registeredProperties means any
    -- future RegisterProperty call shows up automatically without touching
    -- this editor. At time of writing the list is Use as Free Strike,
    -- Use as Signature Ability, and Remain Hidden.
    local propertyChecks = {}
    for _, prop in ipairs(ActivatedAbility.registeredProperties or {}) do
        local propId = prop.id
        propertyChecks[#propertyChecks + 1] = gui.Check{
            classes = {"nae-toggle-check"},
            text = prop.name,
            value = ability:HasProperty(propId),
            change = function(element)
                local props = ability:get_or_add("properties", {})
                if element.value then
                    props[propId] = true
                else
                    props[propId] = nil
                end
                fireChange()
            end,
        }
    end

    if #propertyChecks > 0 then
        children[#children + 1] = gui.Panel{
            classes = {"nae-field-row"},
            flow = "vertical",
            children = {
                gui.Label{
                    classes = {"nae-field-label"},
                    text = "Special Properties",
                },
                gui.Panel{
                    classes = {"nae-field-subgroup"},
                    children = propertyChecks,
                },
            },
        }
    end

    return children
end

--[[
    ============================================================================
    Targeting section  (Step 3 of the vertical slice)
    ============================================================================
    Fields rendered in this section (in order):
      Target Type, Range/Length, Radius/Size/Width, Distance, Can Choose Lower
      Range, Target Count, Allow Duplicate Targeting, Proximity Targeting
      (+ Chain Proximity, Proximity Range), Affects, Can Target Self,
      Cast immediately when clicked, Targeting mode (+ Forced Movement,
      Through Creatures), Object ID, Target Filter, Range Text, Target Text.
    Behind "More options" CollapseArrow:
      Ability Filters (caster-side formula+reason pairs),
      Reasoned Filters (target-side formula+reason pairs).

    Dropped non-destructively (0 compendium usage, not in classic editor UI):
      rangeDisadvantage, rangeUsesInvoker.
]]

-- Shared documentation objects for GoblinScript fields in the Targeting
-- section.  Defined once here so _buildTargetingSection stays readable.
-- Adapted from the classic editor (ActivatedAbilityEditor.lua:2214-2685)
-- with `self` replaced by the `ability` parameter at call-time.

local function _targetFilterDocs(ability)
    return {
        domains = ability.domains,
        help = "This GoblinScript determines whether a creature in the area of effect should be affected. Evaluated once per creature -- true = affected, false = not affected. If blank, all creatures are affected.",
        output = "boolean",
        examples = {
            {
                script = "enemy",
                text = "Affect only creatures that are enemies of the caster.",
            },
            {
                script = "not enemy",
                text = "Affect only creatures that are NOT enemies of the caster (allies + self).",
            },
            {
                script = "Target Number = 2",
                text = "Affect only the second target of the ability.",
            },
        },
        subject = creature.helpSymbols,
        subjectDescription = "A creature in the ability's area of effect.",
        symbols = {
            caster = {
                name = "Caster",
                type = "creature",
                desc = "The creature using this ability.",
            },
            enemy = {
                name = "Enemy",
                type = "boolean",
                desc = "True if the subject is an enemy of the caster.",
            },
            target = {
                name = "Target",
                type = "creature",
                desc = "The target creature (same as the subject).",
            },
            targetnumber = {
                name = "Target Number",
                type = "number",
                desc = "1 for the first target, 2 for the second target, etc.",
            },
            numberoftargets = {
                name = "Number of Targets",
                type = "number",
                desc = "Total number of creatures this ability is targeting.",
            },
        },
    }
end

local function _abilityFilterDocs(ability)
    return {
        domains = ability.domains,
        help = "This GoblinScript determines whether the ability can be used at all. Evaluated against the caster. If the result is false, the reason text is shown to the player.",
        output = "boolean",
        examples = {
            {
                script = "Level >= 5",
                text = "The ability can only be used at level 5 or higher.",
            },
        },
        subject = creature.helpSymbols,
        subjectDescription = "The creature using the ability.",
    }
end

local function _rangeDocs(ability)
    return {
        domains = ability.domains,
        help = "The range of this ability in squares. If left empty the ability has a range of 1 (melee).",
        output = "number",
        examples = {
            {
                script = "10",
                text = "The ability has a range of 10 squares.",
            },
            {
                script = "10 + level*2",
                text = "The ability has a range of 10 squares, plus 2 per caster level.",
            },
        },
        subject = creature.helpSymbols,
        subjectDescription = "The creature using the ability.",
        symbols = table.union({
            ability = {
                name = "Ability",
                type = "ability",
                desc = "The ability being used.",
            },
        }, ActivatedAbility.helpCasting),
    }
end

local function _radiusDocs(ability)
    return {
        domains = ability.domains,
        help = "The radius (or size/width for other shapes) of this ability's area of effect, in squares.",
        output = "number",
        examples = {
            {
                script = "3",
                text = "A 3-square radius/size.",
            },
        },
        subject = creature.helpSymbols,
        subjectDescription = "The creature using the ability.",
        symbols = table.union({
            ability = {
                name = "Ability",
                type = "ability",
                desc = "The ability being used.",
            },
        }, ActivatedAbility.helpCasting),
    }
end

local function _lineDistanceDocs(ability)
    return {
        domains = ability.domains,
        help = "The number of squares away from the caster that this line can start.",
        output = "number",
        examples = {
            {
                script = "4",
                text = "The line can start up to 4 squares from the caster.",
            },
            {
                script = "1 + level",
                text = "Distance of 1 plus 1 per caster level.",
            },
        },
        subject = creature.helpSymbols,
        subjectDescription = "The creature using the ability.",
        symbols = table.union({
            ability = {
                name = "Ability",
                type = "ability",
                desc = "The ability being used.",
            },
        }, ActivatedAbility.helpCasting),
    }
end

local function _numTargetsDocs(ability)
    return {
        domains = ability.domains,
        help = "The number of targets this ability can select.",
        output = "number",
        examples = {
            {
                script = "3",
                text = "The ability targets 3 creatures.",
            },
            {
                script = "1 + 1 when level >= 5",
                text = "One target, or two when the caster reaches level 5.",
            },
        },
        subject = creature.helpSymbols,
        subjectDescription = "The creature using the ability.",
        symbols = ActivatedAbility.helpCasting,
    }
end

local function _proximityRangeDocs(ability)
    return {
        domains = ability.domains,
        help = "When proximity targeting is enabled, every target after the first must be within this many squares of the first (or previous, if chain proximity is on) target.",
        output = "number",
        examples = {
            {
                script = "5",
                text = "Subsequent targets must be within 5 squares of the primary target.",
            },
        },
        subject = creature.helpSymbols,
        subjectDescription = "The creature using the ability.",
    }
end

--[[
    _buildFilterList
    Builds a self-contained panel for a dynamic filter list (abilityFilters or
    reasonedFilters).  Returns a gui.Panel whose children are rebuilt on
    refreshAbility.
]]
local function _buildFilterList(ability, fireChange, fieldName, formulaLabel,
                                 reasonLabel, addButtonLabel, documentation)
    local filterPanel
    filterPanel = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
        bgcolor = "clear",

        create = function(element)
            element:FireEvent("refreshAbility")
        end,

        refreshAbility = function(element)
            local filters = ability:try_get(fieldName, {})
            local rows = {}
            for i, filter in ipairs(filters) do
                rows[#rows + 1] = gui.Panel{
                    classes = {"nae-filter-entry"},
                    -- Formula row: GoblinScript input + delete button
                    gui.Panel{
                        classes = {"nae-filter-formula-row"},
                        gui.GoblinScriptInput{
                            classes = {"nae-field-input"},
                            width = 250,
                            halign = "left",
                            value = filter.formula,
                            change = function(el)
                                filter.formula = el.value
                                ability[fieldName] = filters
                                fireChange()
                            end,
                            documentation = documentation,
                        },
                        gui.Button{
                            classes = {"deleteButton", "sizeXxs"},
                            halign = "right",
                            click = function(el)
                                table.remove(filters, i)
                                ability[fieldName] = filters
                                fireChange()
                            end,
                        },
                    },
                    -- Reason row
                    gui.Panel{
                        classes = {"nae-field-row"},
                        tmargin = 0,
                        bmargin = 0,
                        gui.Label{
                            classes = {"nae-field-label"},
                            text = reasonLabel,
                        },
                        gui.Input{
                            classes = {"nae-field-input"},
                            text = filter.reason or "",
                            placeholderText = "Enter reason...",
                            change = function(el)
                                filter.reason = el.text
                                ability[fieldName] = filters
                                fireChange()
                            end,
                        },
                    },
                }
            end

            -- "Add" button
            rows[#rows + 1] = gui.Panel{
                width = "auto",
                height = "auto",
                halign = "left",
                tmargin = 4,
                gui.Button{
                    text = addButtonLabel,
                    width = "auto",
                    height = "auto",
                    pad = 4,
                    press = function(el)
                        local filters = ability:get_or_add(fieldName, {})
                        filters[#filters + 1] = {
                            formula = "",
                            reason = "",
                        }
                        fireChange()
                    end,
                },
            }

            element.children = rows
        end,
    }
    return filterPanel
end

--[[
    _buildTargetingSection
    Returns a table of gui children for the Targeting section.
]]
local function _buildTargetingSection(ability, fireChange)
    local children = {}

    -- Predicates for conditional visibility.
    local radiusItems = {sphere = true, cylinder = true, line = true, cube = true}

    local function isMultiTarget()
        return ability.targetType == "target" and tonumber(ability.numTargets) ~= 1
    end
    local function isProximityVisible()
        return isMultiTarget() and ability.proximityTargeting
    end
    local function isTargetCountVisible()
        local t = ability.targetType
        return t == "target" or t == "emptyspace" or t == "anyspace"
    end
    local function isSpaceTargeting()
        local t = ability.targetType
        return t == "emptyspace" or t == "anyspace"
    end

    --------------------------------------------------------------------------
    -- 1. Target Type (always visible)
    --------------------------------------------------------------------------
    children[#children + 1] = _makeFieldRow("Target Type:",
        gui.Dropdown{
            classes = {"nae-field-dropdown"},
            options = ability:GetDisplayedTargetTypeOptions(),
            idChosen = ability:GetChosenTargetTypeInDropdown(),
            change = function(element)
                ---@cast element Dropdown
                ability:SetChosenTargetTypeFromDropdown(element.idChosen)
                fireChange()
            end,
            refreshAbility = function(element)
                -- For triggered abilities the valid target types depend on the
                -- trigger event / subject, so recompute the options whenever the
                -- ability changes. Only reassign when the set actually changed --
                -- for non-triggered abilities the list is static, so this is a
                -- no-op and avoids churn on every edit. idChosen is refreshed
                -- unconditionally; assigning it does not re-fire 'change'.
                local options = ability:GetDisplayedTargetTypeOptions()
                local current = element.options
                local changed = current == nil or #current ~= #options
                if not changed then
                    for i,opt in ipairs(options) do
                        if current[i].id ~= opt.id then
                            changed = true
                            break
                        end
                    end
                end
                if changed then
                    element.options = options
                end
                element.idChosen = ability:GetChosenTargetTypeInDropdown()
            end,
        }
    )

    --------------------------------------------------------------------------
    -- 2. Range / Length (hidden for self, map; dynamic label)
    --------------------------------------------------------------------------
    local rangeHidden = ability.targetType == "self" or ability.targetType == "map"
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row", cond(rangeHidden, "collapsed-anim", nil)},
        refreshAbility = function(element)
            element:SetClass("collapsed-anim",
                ability.targetType == "self" or ability.targetType == "map")
        end,
        gui.Label{
            classes = {"nae-field-label"},
            text = cond(ability.targetType == "line", "Length:", "Range:"),
            refreshAbility = function(element)
                element.text = cond(ability.targetType == "line", "Length:", "Range:")
            end,
        },
        gui.GoblinScriptInput{
            classes = {"nae-field-input"},
            width = 280,
            halign = "left",
            value = ability.range,
            change = function(element)
                ability.range = element.value
                fireChange()
            end,
            documentation = _rangeDocs(ability),
        },
    }

    --------------------------------------------------------------------------
    -- 3. Radius / Size / Width (sphere, cylinder, line, cube only)
    --------------------------------------------------------------------------
    local function radiusLabel()
        if ability.targetType == "cube" then return "Size:"
        elseif ability.targetType == "line" then return "Width:"
        else return "Radius:" end
    end
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row",
                   cond(radiusItems[ability.targetType], nil, "collapsed-anim")},
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not radiusItems[ability.targetType])
        end,
        gui.Label{
            classes = {"nae-field-label"},
            text = radiusLabel(),
            refreshAbility = function(element)
                element.text = radiusLabel()
            end,
        },
        gui.GoblinScriptInput{
            classes = {"nae-field-input"},
            width = 280,
            halign = "left",
            value = ability:try_get("radius", ""),
            change = function(element)
                ability.radius = element.value
                fireChange()
            end,
            documentation = _radiusDocs(ability),
        },
    }

    --------------------------------------------------------------------------
    -- 4. Distance (line only)
    --------------------------------------------------------------------------
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row",
                   cond(ability.targetType == "line", nil, "collapsed-anim")},
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", ability.targetType ~= "line")
        end,
        gui.Label{
            classes = {"nae-field-label"},
            text = "Distance:",
        },
        gui.GoblinScriptInput{
            classes = {"nae-field-input"},
            width = 280,
            halign = "left",
            value = ability.lineDistance,
            change = function(element)
                ability.lineDistance = element.value
                fireChange()
            end,
            documentation = _lineDistanceDocs(ability),
        },
    }

    --------------------------------------------------------------------------
    -- 5. Can Choose Lower Range (line only)
    --------------------------------------------------------------------------
    children[#children + 1] = gui.Check{
        classes = {"nae-toggle-check",
                   cond(ability.targetType == "line", nil, "collapsed-anim")},
        text = "Can Choose Lower Range",
        value = ability.canChooseLowerRange,
        change = function(element)
            ability.canChooseLowerRange = element.value
            fireChange()
        end,
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", ability.targetType ~= "line")
        end,
    }

    --------------------------------------------------------------------------
    -- 6. Target Count (target, emptyspace, anyspace)
    --------------------------------------------------------------------------
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row",
                   cond(isTargetCountVisible(), nil, "collapsed-anim")},
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not isTargetCountVisible())
        end,
        gui.Label{
            classes = {"nae-field-label"},
            text = "Target Count:",
        },
        gui.GoblinScriptInput{
            classes = {"nae-field-input"},
            width = 280,
            halign = "left",
            value = ability.numTargets,
            change = function(element)
                ability.numTargets = element.value
                fireChange()
            end,
            documentation = _numTargetsDocs(ability),
        },
    }

    --------------------------------------------------------------------------
    -- 7. Allow Duplicate Targeting (target + multi)
    --------------------------------------------------------------------------
    children[#children + 1] = gui.Check{
        classes = {"nae-toggle-check",
                   cond(isMultiTarget(), nil, "collapsed-anim")},
        text = "Allow Duplicate Targeting",
        value = ability.repeatTargets,
        change = function(element)
            ability.repeatTargets = element.value
            fireChange()
        end,
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not isMultiTarget())
        end,
    }

    --------------------------------------------------------------------------
    -- 7b. Finish Targets Later This Turn (target + multi): Double Strike.
    --------------------------------------------------------------------------
    children[#children + 1] = gui.Check{
        classes = {"nae-toggle-check",
                   cond(isMultiTarget(), nil, "collapsed-anim")},
        text = "Finish Targets Later This Turn",
        value = ability.finishTargetsLater,
        change = function(element)
            ability.finishTargetsLater = element.value
            fireChange()
        end,
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not isMultiTarget())
        end,
        linger = function(element)
            return gui.Tooltip("If checked, using this on your turn against fewer targets than it allows saves the rest: until the turn ends, the remaining targets can be hit for free with the same dice (each target's own edges and banes still apply).")(element)
        end,
    }

    --------------------------------------------------------------------------
    -- 8. Proximity Targeting (target + multi)
    --------------------------------------------------------------------------
    children[#children + 1] = gui.Check{
        classes = {"nae-toggle-check",
                   cond(isMultiTarget(), nil, "collapsed-anim")},
        text = "Proximity Targeting",
        value = ability.proximityTargeting,
        change = function(element)
            ability.proximityTargeting = element.value
            fireChange()
        end,
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not isMultiTarget())
        end,
        linger = function(element)
            return gui.Tooltip("If checked, every target after the first must be within a certain proximity of the first target.")(element)
        end,
    }

    -- 8a. Chain Proximity (proximity on + multi)
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-subgroup",
                   cond(isProximityVisible(), nil, "collapsed-anim")},
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not isProximityVisible())
        end,
        gui.Check{
            classes = {"nae-toggle-check"},
            text = "Chain Proximity",
            value = ability:try_get("proximityChain", false),
            change = function(element)
                ability.proximityChain = element.value
                fireChange()
            end,
            linger = function(element)
                return gui.Tooltip("If checked, each target must be in proximity of the previous target, not the first.")(element)
            end,
        },
        -- 8b. Proximity range
        gui.Panel{
            classes = {"nae-field-row"},
            gui.Label{
                classes = {"nae-field-label"},
                text = "Proximity:",
            },
            gui.GoblinScriptInput{
                classes = {"nae-field-input"},
                width = 280,
                halign = "left",
                value = ability.proximityRange,
                change = function(element)
                    ability.proximityRange = element.value
                    fireChange()
                end,
                documentation = _proximityRangeDocs(ability),
            },
        },
    }

    --------------------------------------------------------------------------
    -- 9. Affects (AOE types only)
    --------------------------------------------------------------------------
    --"dead" is checked first. objectTarget is false for it, so without this the
    --dropdown reads back as "Creatures" and the next change to it would silently
    --clear targetAllegiance and break the ability's targeting.
    local function affectsIdChosen()
        if ability.targetAllegiance == "dead" then return "dead"
        elseif ability.objectTarget then return "all_and_objects"
        elseif ability.targetAllegiance == "ally" then return "ally"
        elseif ability.targetAllegiance == "enemy" then return "enemy"
        else return "all" end
    end
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row",
                   cond(ability:IsTargetTypeAOE(), nil, "collapsed-anim")},
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not ability:IsTargetTypeAOE())
        end,
        gui.Label{
            classes = {"nae-field-label"},
            text = "Affects:",
        },
        gui.Dropdown{
            classes = {"nae-field-dropdown"},
            options = {
                { id = "all",             text = "Creatures" },
                { id = "all_and_objects", text = "Creatures and Objects" },
                { id = "ally",           text = "Allied Creatures" },
                { id = "enemy",          text = "Enemy Creatures" },
                --An area already picks up corpse objects (TokensInShape always
                --walks object tokens), and TargetPassesFilter swaps each corpse
                --for the creature that died there, so the target filter sees the
                --dead creature.
                { id = "dead",           text = "Dead Creatures" },
            },
            idChosen = affectsIdChosen(),
            change = function(element)
                ---@cast element Dropdown
                if element.idChosen == "all" then
                    ability.objectTarget = false
                    ability.targetAllegiance = nil
                elseif element.idChosen == "all_and_objects" then
                    ability.objectTarget = true
                    ability.targetAllegiance = nil
                elseif element.idChosen == "ally" then
                    ability.objectTarget = false
                    ability.targetAllegiance = "ally"
                elseif element.idChosen == "enemy" then
                    ability.objectTarget = false
                    ability.targetAllegiance = "enemy"
                elseif element.idChosen == "dead" then
                    ability.objectTarget = false
                    ability.targetAllegiance = "dead"
                else
                    ability.objectTarget = false
                    ability.targetAllegiance = nil
                end
                fireChange()
            end,
        },
    }

    --------------------------------------------------------------------------
    -- 10. Can Target Self (hidden when targetType is self)
    --------------------------------------------------------------------------
    children[#children + 1] = gui.Check{
        classes = {"nae-toggle-check",
                   cond(ability.targetType ~= "self", nil, "collapsed-anim")},
        text = "Can Target Self",
        value = ability.selfTarget,
        change = function(element)
            ability.selfTarget = element.value
            fireChange()
        end,
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", ability.targetType == "self")
        end,
    }

    --------------------------------------------------------------------------
    -- 10b. Always Targets Self: shown for abilities that pick creatures one
    -- at a time. The caster is a target in addition to the number of targets.
    --------------------------------------------------------------------------
    children[#children + 1] = gui.Check{
        classes = {"nae-toggle-check",
                   cond(ability.targetType == "target", nil, "collapsed-anim")},
        text = "Always Target Self",
        value = ability.forceCasterTarget,
        hover = gui.Tooltip("The caster is always a target, in addition to the number of targets. \"Self and three allies\" is 3 targets."),
        change = function(element)
            ability.forceCasterTarget = element.value
            fireChange()
        end,
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", ability.targetType ~= "target")
        end,
    }

    --------------------------------------------------------------------------
    -- 11. Cast immediately when clicked (self only)
    --------------------------------------------------------------------------
    children[#children + 1] = gui.Check{
        classes = {"nae-toggle-check",
                   cond(ability.targetType == "self", nil, "collapsed-anim")},
        text = "Cast immediately when clicked",
        value = ability.castImmediately,
        change = function(element)
            ability.castImmediately = element.value
            fireChange()
        end,
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", ability.targetType ~= "self")
        end,
    }

    --------------------------------------------------------------------------
    -- 12. Targeting mode (emptyspace / anyspace only)
    --------------------------------------------------------------------------
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row",
                   cond(isSpaceTargeting(), nil, "collapsed-anim")},
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not isSpaceTargeting())
        end,
        gui.Label{
            classes = {"nae-field-label"},
            text = "Targeting:",
        },
        gui.Dropdown{
            classes = {"nae-field-dropdown"},
            options = {
                { id = "direct",                      text = "Direct" },
                { id = "pathfind",                    text = "Pathfinding" },
                { id = "straightpath",                text = "Direct Path" },
                { id = "straightpathignorecreatures", text = "Direct Path, Ignoring Creatures" },
                { id = "straightline",                text = "Forced Movement" },
                { id = "vacated",                     text = "Vacated Space" },
                { id = "contiguous",                  text = "Connected Spaces" },
                { id = "contiguous_wall",             text = "Wall" },
            },
            idChosen = ability:try_get("targeting", "direct"),
            change = function(element)
                ---@cast element Dropdown
                ability.targeting = element.idChosen
                fireChange()
            end,
        },
    }

    -- 12w. Allow stacking wall squares (targeting == contiguous_wall)
    local function isWallTargeting()
        return isSpaceTargeting() and ability:try_get("targeting", "direct") == "contiguous_wall"
    end
    children[#children + 1] = gui.Check{
        classes = {"nae-toggle-check",
                   cond(isWallTargeting(), nil, "collapsed-anim")},
        text = "Allow Stacking",
        value = ability:try_get("wallStacking", false),
        change = function(element)
            ability.wallStacking = element.value
            fireChange()
        end,
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not isWallTargeting())
        end,
    }

    -- 12a + 12b. Forced Movement subgroup (targeting == straightline)
    local function isForcedMovement()
        return isSpaceTargeting() and ability:try_get("targeting", "direct") == "straightline"
    end
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-subgroup",
                   cond(isForcedMovement(), nil, "collapsed-anim")},
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not isForcedMovement())
        end,

        _makeFieldRow("Forced Movement:",
            gui.Dropdown{
                classes = {"nae-field-dropdown"},
                options = ActivatedAbility.ForcedMovementTypes,
                idChosen = ability:try_get("forcedMovement", "slide"),
                change = function(element)
                    ---@cast element Dropdown
                    ability.forcedMovement = element.idChosen
                    fireChange()
                end,
            }
        ),

        gui.Check{
            classes = {"nae-toggle-check"},
            text = "Through Creatures",
            value = ability:try_get("forcedMovementThroughCreatures", false),
            change = function(element)
                ability.forcedMovementThroughCreatures = element.value
                fireChange()
            end,
        },
    }

    --------------------------------------------------------------------------
    -- 13. Object ID (areatemplate only)
    --------------------------------------------------------------------------
    children[#children + 1] = gui.Panel{
        classes = {"nae-field-row",
                   cond(ability.targetType == "areatemplate", nil, "collapsed-anim")},
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", ability.targetType ~= "areatemplate")
        end,
        gui.Label{
            classes = {"nae-field-label"},
            text = "Object ID:",
        },
        gui.Input{
            classes = {"nae-field-input"},
            text = ability:try_get("areaTemplateObjectId", ""),
            placeholderText = "Enter Object ID...",
            change = function(element)
                ability.areaTemplateObjectId = element.text
                fireChange()
            end,
        },
    }

    --------------------------------------------------------------------------
    -- 14. Target Filter (always visible -- 343 compendium uses)
    --------------------------------------------------------------------------
    children[#children + 1] = _makeFieldRow("Target Filter:",
        gui.GoblinScriptInput{
            classes = {"nae-field-input"},
            width = 280,
            halign = "left",
            value = ability.targetFilter,
            change = function(element)
                ability.targetFilter = element.value
                fireChange()
            end,
            documentation = _targetFilterDocs(ability),
        }
    )

    --------------------------------------------------------------------------
    -- 15. Range Text (always visible, dynamic placeholder)
    --------------------------------------------------------------------------
    children[#children + 1] = _makeFieldRow("Range Text:",
        gui.Input{
            classes = {"nae-field-input"},
            text = ability:try_get("rangeTextOverride", ""),
            placeholderText = ability:DescribeRange(),
            change = function(element)
                ability.rangeTextOverride = element.text
                fireChange()
            end,
            refreshAbility = function(element)
                element.placeholderText = ability:DescribeRange()
            end,
        }
    )

    --------------------------------------------------------------------------
    -- 16. Target Text (always visible, dynamic placeholder)
    --------------------------------------------------------------------------
    children[#children + 1] = _makeFieldRow("Target Text:",
        gui.Input{
            classes = {"nae-field-input"},
            text = ability:try_get("targetTextOverride", ""),
            placeholderText = ability:DescribeTarget(),
            change = function(element)
                ability.targetTextOverride = element.text
                fireChange()
            end,
            refreshAbility = function(element)
                element.placeholderText = ability:DescribeTarget()
            end,
        }
    )

    --------------------------------------------------------------------------
    -- "More options" CollapseArrow
    --------------------------------------------------------------------------
    -- Default-expanded when the ability already has ability/reasoned filters
    -- so authors can see active filter state without hunting for it. Plain
    -- collapsed default otherwise.
    local hasFilters =
        #ability:try_get("abilityFilters", {}) > 0 or
        #ability:try_get("reasonedFilters", {}) > 0

    local moreOptionsContent
    moreOptionsContent = gui.Panel{
        classes = {"nae-field-subgroup", cond(hasFilters, nil, "collapsed-anim")},
        flow = "vertical",
        width = "100%",
        height = "auto",

        -- Ability Filters (caster-side)
        gui.Label{
            classes = {"nae-filter-heading"},
            text = "Ability Filters",
        },
        _buildFilterList(ability, fireChange, "abilityFilters",
                          "Filter:", "Reason:", "Add Ability Filter",
                          _abilityFilterDocs(ability)),

        -- Spacer
        gui.Panel{ width = "100%", height = 8, bgcolor = "clear" },

        -- Reasoned Filters (target-side)
        gui.Label{
            classes = {"nae-filter-heading"},
            text = "Reasoned Filters",
        },
        _buildFilterList(ability, fireChange, "reasonedFilters",
                          "Formula:", "Reason:", "Add Reasoned Filter",
                          _targetFilterDocs(ability)),
    }

    local moreOptionsChevron
    moreOptionsChevron = gui.Panel{
        classes = {"nae-more-options-chevron", cond(hasFilters, nil, "nae-collapsed")},
    }
    children[#children + 1] = gui.Panel{
        classes = {"nae-more-options-row"},
        press = function(element)
            local wasCollapsed = moreOptionsContent:HasClass("collapsed-anim")
            moreOptionsContent:SetClass("collapsed-anim", not wasCollapsed)
            moreOptionsChevron:SetClass("nae-collapsed", not wasCollapsed)
        end,
        gui.Label{
            classes = {"nae-more-options-label"},
            text = "More options",
        },
        moreOptionsChevron,
    }

    children[#children + 1] = moreOptionsContent

    return children
end

-- Public entry point for other editors (e.g. NewTriggeredAbilityEditor)
-- that want the full Target Type / Range / numTargets / AOE / proximity /
-- "More options" stack without spinning up the rest of the New Ability
-- Editor shell. Returns the same children array the internal section
-- consumes. Caller is responsible for wiring up a `fireChange` function
-- that dispatches refreshAbility across the subtree so the conditional
-- visibility classes (collapsed-anim) update when targetType / numTargets
-- / proximityTargeting change.
AbilityEditor.BuildTargetingSection = _buildTargetingSection

-- Public entry point for the Modes & Variations block, extracted from
-- _buildOverviewSection. Used by the Triggered Ability Editor's Trigger
-- section to surface `multipleModes` + `modeList` authoring. Returns
-- children array: Modes dropdown + conditional mode list panel. Caller
-- wires a `fireChange` for preview + validation invalidation.
AbilityEditor.BuildModesSection = _buildModesBlock

--[[
    ============================================================================
    Effects section
    ============================================================================
    The behavior list is the core of every ability. Each behavior is a typed
    object (Damage, Heal, Forced Movement, etc.) with its own per-type editor
    fields. This section renders the existing behavior list with inline
    editors, reorder/delete controls, and an "Add Behavior" button that opens
    the search-first behavior picker modal.
]]

-- Change guard key: only rebuild the behavior list panel when the list
-- itself has changed (add/remove/reorder), not on unrelated field edits.
local function _behaviorListKey(ability)
    local parts = {}
    for _, b in ipairs(ability.behaviors or {}) do
        local id = b:try_get("guid")
        if id == nil then
            id = b:try_get("_tmp_keyId")
            if id == nil then
                id = dmhub.GenerateGuid()
                b._tmp_keyId = id
            end
        end
        parts[#parts + 1] = id
    end
    return #parts .. ":" .. table.concat(parts, ",")
end

-- Mode/tier/strain pill panel for a single behavior.
-- Reuses the same logic as the classic CreateEditor (ActivatedAbilityEditor.lua:4282-4509)
-- but themed with gold/cream pill labels.
local function _makeBehaviorPillPanel(ability, behavior, fireChange)
    -- Mode pills: visible when ability.multipleModes is true
    local modePanel = gui.Panel{
        classes = {"nae-behavior-pills", "collapsed"},
        data = {cacheKey = nil},

        -- Self-initialize on create. On re-open of the editor, the behavior
        -- list is built via behaviorList.create's FireEvent (single element),
        -- which does not cascade to children, so pills would stay collapsed
        -- until the next tree-wide fireChange. Fire our own refreshAbility
        -- here so pills populate immediately. Matches the pattern used by
        -- the behavior contentPanel below.
        create = function(element) element:FireEvent("refreshAbility") end,

        refreshAbility = function(element)
            local shown = ability.multipleModes == true
            element:SetClass("collapsed", not shown)
            if not shown then return end

            local key = {
                modeList = DeepCopy(ability:try_get("modeList", {})),
                modesSelected = DeepCopy(behavior:try_get("modesSelected", {})),
            }
            if dmhub.DeepEqual(key, element.data.cacheKey) then return end
            element.data.cacheKey = DeepCopy(key)

            local children = {}
            children[#children + 1] = gui.Label{
                classes = {"nae-pill-label",
                           cond(#behavior:try_get("modesSelected", {}) == 0, "selected")},
                text = "All Modes",
                press = function()
                    behavior.modesSelected = nil
                    fireChange()
                end,
            }
            children[#children + 1] = gui.Label{
                classes = {"nae-pill-label", "disabled",
                           cond(table.contains(behavior:try_get("modesSelected", {}), -1), "selected")},
                text = "Disabled",
                press = function()
                    behavior.modesSelected = {-1}
                    fireChange()
                end,
            }
            for mi, mode in ipairs(ability:try_get("modeList", {})) do
                local modeIndex = mi
                children[#children + 1] = gui.Label{
                    classes = {"nae-pill-label",
                               cond(table.contains(behavior:try_get("modesSelected", {}), modeIndex), "selected")},
                    text = mode.text,
                    press = function()
                        if not behavior:has_key("modesSelected") then
                            behavior.modesSelected = {}
                        end
                        table.remove_value(behavior.modesSelected, -1)
                        if table.contains(behavior.modesSelected, modeIndex) then
                            table.remove_value(behavior.modesSelected, modeIndex)
                        else
                            behavior.modesSelected[#behavior.modesSelected + 1] = modeIndex
                        end
                        fireChange()
                    end,
                }
            end
            element.children = children
        end,
    }

    -- Tier pills: visible when a PowerRoll behavior appears before this one
    local tierPanel = gui.Panel{
        classes = {"nae-behavior-pills", "collapsed"},
        data = {cacheKey = nil},

        create = function(element) element:FireEvent("refreshAbility") end,

        refreshAbility = function(element)
            local hasPowerRollBefore = false
            for _, b in ipairs(ability.behaviors) do
                if b == behavior then break end
                if b.typeName == "ActivatedAbilityPowerRollBehavior" then
                    hasPowerRollBefore = true
                    break
                end
            end

            element:SetClass("collapsed", not hasPowerRollBefore)
            if not hasPowerRollBefore then return end

            local key = {tiersSelected = DeepCopy(behavior:try_get("tiersSelected", {}))}
            if dmhub.DeepEqual(key, element.data.cacheKey) then return end
            element.data.cacheKey = DeepCopy(key)

            local children = {}
            children[#children + 1] = gui.Label{
                classes = {"nae-pill-label",
                           cond(#behavior:try_get("tiersSelected", {}) == 0, "selected")},
                text = "All Tiers",
                press = function()
                    behavior.tiersSelected = nil
                    fireChange()
                end,
            }
            children[#children + 1] = gui.Label{
                classes = {"nae-pill-label", "disabled",
                           cond(table.contains(behavior:try_get("tiersSelected", {}), -1), "selected")},
                text = "Disabled",
                press = function()
                    behavior.tiersSelected = {-1}
                    fireChange()
                end,
            }
            for ti = 1, 3 do
                local tierIndex = ti
                children[#children + 1] = gui.Label{
                    classes = {"nae-pill-label",
                               cond(table.contains(behavior:try_get("tiersSelected", {}), tierIndex), "selected")},
                    text = "Tier " .. tierIndex,
                    press = function()
                        if not behavior:has_key("tiersSelected") then
                            behavior.tiersSelected = {}
                        end
                        table.remove_value(behavior.tiersSelected, -1)
                        if table.contains(behavior.tiersSelected, tierIndex) then
                            table.remove_value(behavior.tiersSelected, tierIndex)
                        else
                            behavior.tiersSelected[#behavior.tiersSelected + 1] = tierIndex
                        end
                        fireChange()
                    end,
                }
            end
            element.children = children
        end,
    }

    -- Strain pills: visible when the ability uses strain
    local strainPanel = gui.Panel{
        classes = {"nae-behavior-pills", "collapsed"},
        data = {cacheKey = nil},

        create = function(element) element:FireEvent("refreshAbility") end,

        refreshAbility = function(element)
            local hasStrain = ability:IsStrain()
            element:SetClass("collapsed", not hasStrain)
            if not hasStrain then return end

            local key = {strainSelection = behavior:try_get("strainSelection")}
            if dmhub.DeepEqual(key, element.data.cacheKey) then return end
            element.data.cacheKey = DeepCopy(key)

            local children = {}
            children[#children + 1] = gui.Label{
                classes = {"nae-pill-label",
                           cond(behavior:try_get("strainSelection") == nil, "selected")},
                text = "Always",
                press = function()
                    behavior.strainSelection = nil
                    fireChange()
                end,
            }
            children[#children + 1] = gui.Label{
                classes = {"nae-pill-label",
                           cond(behavior:try_get("strainSelection") == "unstrained", "selected")},
                text = "Unstrained",
                press = function()
                    behavior.strainSelection = "unstrained"
                    fireChange()
                end,
            }
            children[#children + 1] = gui.Label{
                classes = {"nae-pill-label",
                           cond(behavior:try_get("strainSelection") == "strained", "selected")},
                text = "Strained",
                press = function()
                    behavior.strainSelection = "strained"
                    fireChange()
                end,
            }
            element.children = children
        end,
    }

    -- Dismiss pills: visible only when editing a TriggeredAbility. Two
    -- independent toggles -- "On Accept" and "On Dismiss"
    local dismissPanel = gui.Panel{
        classes = {"nae-behavior-pills", "collapsed"},
        data = {cacheKey = nil},

        create = function(element) element:FireEvent("refreshAbility") end,

        refreshAbility = function(element)
            local shown = ability.categorization == "Triggered Ability"
            element:SetClass("collapsed", not shown)
            if not shown then return end

            local key = {
                runOnAccept = behavior:try_get("runOnAccept", true),
                runOnDismiss = behavior:try_get("runOnDismiss", false),
            }
            if dmhub.DeepEqual(key, element.data.cacheKey) then return end
            element.data.cacheKey = DeepCopy(key)

            local children = {}
            children[#children + 1] = gui.Label{
                classes = {"nae-pill-label",
                           cond(behavior:try_get("runOnAccept", true), "selected")},
                text = "On Accept",
                press = function()
                    behavior.runOnAccept = not behavior:try_get("runOnAccept", true)
                    fireChange()
                end,
            }
            children[#children + 1] = gui.Label{
                classes = {"nae-pill-label",
                           cond(behavior:try_get("runOnDismiss", false), "selected")},
                text = "On Dismiss",
                press = function()
                    behavior.runOnDismiss = not behavior:try_get("runOnDismiss", false)
                    fireChange()
                end,
            }
            element.children = children
        end,
    }

    return gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
        bgcolor = "clear",
        children = {modePanel, tierPanel, strainPanel, dismissPanel},
    }
end

-- Post-process EditorItems panels to fix layout issues caused by base-code
-- inline sizing that our style cascade cannot override (inline constructor
-- properties win over CSS styles for width/height -- see NOTES.md).
--
-- Walks the flat items list and:
-- 1. Fixes "Edit Effect" button: removes fixed width/height so the button
--    auto-sizes around its text (inline hpad compresses the 120px content).
-- 2. Fixes "Edit Ability" PrettyButton in Invoke Ability: moves it from a
--    standalone row into the preceding Type formPanel for inline layout.
local function _fixEditorItemsLayout(items)
    local typeFormPanelIndex = nil
    local editAbilityIndex = nil

    for i, panel in ipairs(items) do
        -- Walk immediate children looking for buttons with specific text.
        -- gui.Button / gui.PrettyButton are Labels with class "button".
        if panel.text == "Edit Effect" then
            -- Fix 1: auto-size the Edit Effect button.
            panel.width = "auto"
            panel.height = "auto"
            panel.minWidth = 100
            panel.minHeight = 28
        elseif panel.text == "Edit Ability" then
            -- This is the standalone PrettyButton for Invoke Ability.
            editAbilityIndex = i
        end

        -- Look inside formPanels for the Type dropdown row and for
        -- "Edit Effect" buttons nested as children.
        local children = panel.children
        if children ~= nil then
            for _, child in ipairs(children) do
                -- Check for the Type label in a formPanel.
                if child.text == "Type:" then
                    typeFormPanelIndex = i
                end
                -- Check for "Edit Effect" buttons nested inside formPanels.
                if child.text == "Edit Effect" then
                    child.width = "auto"
                    child.height = "auto"
                    child.minWidth = 100
                    child.minHeight = 28
                end
            end
        end
    end

    -- Fix 2: place "Edit Ability" next to the Type dropdown. We cannot
    -- append to an already-constructed panel's children array (the engine
    -- tracks parent-child relationships internally). Instead, remove both
    -- from the items list and wrap them in a new horizontal row panel.
    if typeFormPanelIndex ~= nil and editAbilityIndex ~= nil then
        -- Remove edit button first (always after typeFormPanel in base code,
        -- but handle the reverse case defensively).
        local editBtn = table.remove(items, editAbilityIndex)
        editBtn.width = "auto"
        editBtn.height = "auto"
        editBtn.minWidth = 100
        editBtn.minHeight = 28

        local adjustedIdx = typeFormPanelIndex
        if editAbilityIndex < typeFormPanelIndex then
            adjustedIdx = adjustedIdx - 1
        end

        local typePanel = table.remove(items, adjustedIdx)
        local row = gui.Panel{
            width = "100%",
            height = "auto",
            flow = "horizontal",
            halign = "left",
            valign = "center",
            bgcolor = "clear",
            children = {typePanel, editBtn},
        }
        table.insert(items, adjustedIdx, row)
    end
end

-- Per-behavior panel: header + pills + inline editor items.
local function _makeBehaviorPanel(ability, behavior, index, totalCount, fireChange)
    local summaryLabel = gui.Label{
        classes = {"nae-behavior-summary"},
        text = behavior.summary or "Behavior",
    }

    local copyBtn = gui.Label{
        classes = {"nae-behavior-copy-btn"},
        text = "Copy",
        press = function()
            dmhub.CopyToInternalClipboard(behavior)
        end,
    }

    local upArrow = gui.Panel{
        classes = {"nae-behavior-arrow", "nae-up", cond(index <= 1, "disabled")},
        press = function()
            if index > 1 then
                local temp = ability.behaviors[index - 1]
                ability.behaviors[index - 1] = ability.behaviors[index]
                ability.behaviors[index] = temp
                fireChange()
            end
        end,
    }

    local downArrow = gui.Panel{
        classes = {"nae-behavior-arrow", cond(index >= totalCount, "disabled")},
        press = function()
            if index < totalCount then
                local temp = ability.behaviors[index + 1]
                ability.behaviors[index + 1] = ability.behaviors[index]
                ability.behaviors[index] = temp
                fireChange()
            end
        end,
    }

    local deleteBtn = gui.Button{
        classes = {"deleteButton", "sizeXxs"},
        valign = "center",
        lmargin = 8,
        click = function()
            table.remove(ability.behaviors, index)
            fireChange()
        end,
    }

    local header = gui.Panel{
        classes = {"nae-behavior-header"},
        children = {
            summaryLabel,
            gui.Panel{
                classes = {"nae-behavior-controls"},
                floating = true,
                children = {copyBtn, upArrow, downArrow, deleteBtn},
            },
        },
    }

    local pillPanel = _makeBehaviorPillPanel(ability, behavior, fireChange)

    local contentPanel = gui.Panel{
        classes = {"nae-behavior-content"},
        data = {parentAbility = ability},

        create = function(element)
            element:FireEvent("refreshBehavior")
        end,

        refreshBehavior = function(element)
            local items = behavior:EditorItems(element)
            _fixEditorItemsLayout(items)
            element.children = items
        end,
    }

    return gui.Panel{
        classes = {"nae-behavior-item"},
        children = {header, pillPanel, contentPanel},
    }
end

local function _buildEffectsSection(ability, fireChange)
    local children = {}

    -- Behavior list container -- rebuilt via dynamic children when the list
    -- changes (add/remove/reorder). Change-guarded to avoid unnecessary
    -- rebuilds on unrelated field edits.
    local behaviorList
    behaviorList = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
        bgcolor = "clear",
        halign = "left",
        valign = "top",
        data = {lastKey = nil},

        create = function(element)
            element:FireEvent("refreshAbility")
        end,

        refreshAbility = function(element)
            local currentKey = _behaviorListKey(ability)
            if element.data.lastKey == currentKey then return end
            element.data.lastKey = currentKey

            local rows = {}
            local behaviors = ability.behaviors or {}
            for i, behavior in ipairs(behaviors) do
                rows[#rows + 1] = _makeBehaviorPanel(ability, behavior, i, #behaviors, fireChange)
                if i < #behaviors then
                    rows[#rows + 1] = gui.Panel{classes = {"nae-behavior-divider"}}
                end
            end
            element.children = rows
        end,
    }
    children[#children + 1] = behaviorList

    -- Add/Paste buttons live in the fixed bottom bar (effectsBottomBar)
    -- inside the detail column, outside the scroll area. See
    -- AbilityEditor.GenerateEditor for the bar construction.

    return children
end

-- Public entry point for other editors (e.g. NewTriggeredAbilityEditor)
-- that want the per-behaviour card list without the rest of the New
-- Ability Editor shell. Returns the same {behaviorListPanel} children
-- array the internal caller consumes. Caller is responsible for wiring
-- up the Add Behavior button (opens AbilityEditor.OpenBehaviorPicker)
-- and a fireChange function that dispatches refreshAbility across the
-- subtree.
AbilityEditor.BuildEffectsSection = _buildEffectsSection

--[[
    ============================================================================
    Presentation section
    ============================================================================
    Icon customization (custom image, background color, gradient, hue,
    saturation, brightness) and VFX selection (Cast, Impact, Projectile).
]]
local function _buildPresentationSection(ability, fireChange)
    local children = {}

    -- ----------------------------------------------------------------
    -- Icon sub-heading
    -- ----------------------------------------------------------------
    children[#children + 1] = gui.Label{
        classes = {"nae-sub-heading"},
        text = "Icon",
    }

    -- The icon editor widget needs a forward-declared reference so
    -- sliders/gradient/colorPicker can fire its 'create' event to
    -- refresh the preview styling (hue/sat/brightness/gradient).
    local iconEditor = nil

    -- Refresh icon display styles. Called after any display property
    -- changes to update the icon editor's preview rendering.
    local function refreshIconDisplay()
        if iconEditor == nil then return end
        iconEditor:FireEvent("create")
    end

    iconEditor = gui.IconEditor{
        library = "abilities",
        -- Image tint: engine multiplies bgcolor by the icon image. White =
        -- untinted (passes the icon's natural colors through unchanged).
        -- This is icon-tint state, not a theme surface; don't theme-token it.
        bgcolor = ability.display["bgcolor"] or "#ffffffff",
        width = 64,
        height = 64,
        halign = "left",
        gradientMapping = true,
        value = ability.iconid,
        change = function(element)
            ability.iconid = element.value
            fireChange()
        end,
        create = function(element)
            element.selfStyle.hueshift = ability.display["hueshift"]
            element.selfStyle.saturation = ability.display["saturation"]
            element.selfStyle.brightness = ability.display["brightness"]
            element.selfStyle.gradient = DisplayGradients.GetGradient(
                ability:try_get("iconGradient") or "none"
            )
        end,
    }

    local iconColorPicker = gui.ColorPicker{
        -- Image tint default (white = untinted). See iconEditor above.
        value = ability.display["bgcolor"] or "#ffffffff",
        width = 24,
        height = 24,
        halign = "left",
        valign = "center",
        lmargin = 12,
        borderWidth = 1,
        borderColor = "@border",
        confirm = function(element)
            iconEditor.selfStyle.bgcolor = element.value
            ability.display["bgcolor"] = element.value
            fireChange()
        end,
        change = function(element)
            iconEditor.selfStyle.bgcolor = element.value
        end,
    }

    -- Icon + color picker on a single row (only visible when custom icon on).
    local iconRow = gui.Panel{
        classes = {"nae-icon-row",
                   cond(not ability.hasCustomIcon, "collapsed-anim")},
        children = {iconEditor, iconColorPicker},
    }
    children[#children + 1] = iconRow

    -- Read-only preview of the keyword-derived icon (visible when custom
    -- icon is off). Shows ability:GetIcon() which resolves to a
    -- keyword-based or category-based icon.
    local keywordIconPreview = gui.Panel{
        width = 48,
        height = 48,
        halign = "left",
        bgimage = ability:GetIcon(),
        classes = {"image", cond(ability.hasCustomIcon, "collapsed-anim")},
        refreshAbility = function(element)
            element.bgimage = ability:GetIcon()
        end,
    }
    children[#children + 1] = keywordIconPreview

    -- ----------------------------------------------------------------
    -- Custom Icon toggle + conditional controls
    -- ----------------------------------------------------------------
    ---@type Panel
    local customIconControls = nil

    local customIconCheck = gui.Check{
        classes = {"nae-toggle-check"},
        text = "Custom Icon",
        value = ability.hasCustomIcon,
        change = function(element)
            ability.hasCustomIcon = element.value
            customIconControls:SetClass("collapsed-anim", not element.value)
            iconRow:SetClass("collapsed-anim", not element.value)
            keywordIconPreview:SetClass("collapsed-anim", element.value)
            fireChange()
        end,
    }
    children[#children + 1] = customIconCheck

    -- Slider factory (themed for the new editor).
    local function makeDisplaySlider(label, attr, minVal, maxVal)
        return gui.Panel{
            classes = {"nae-slider-row"},
            children = {
                gui.Label{
                    classes = {"nae-slider-label"},
                    text = label,
                },
                gui.Slider{
                    height = 28,
                    width = 180,
                    fontSize = 12,
                    color = "@fg",
                    sliderWidth = 130,
                    labelWidth = 45,
                    value = ability.display[attr],
                    minValue = minVal,
                    maxValue = maxVal,
                    formatFunction = function(num)
                        return string.format("%d%%", round(num * 100))
                    end,
                    deformatFunction = function(num)
                        return num * 0.01
                    end,
                    events = {
                        change = function(element)
                            ability.display = DeepCopy(ability.display)
                            ability.display[attr] = element.value
                            refreshIconDisplay()
                            fireChange()
                        end,
                        confirm = function(element)
                            ability.display = DeepCopy(ability.display)
                            ability.display[attr] = element.value
                            refreshIconDisplay()
                            fireChange()
                        end,
                    },
                },
            },
        }
    end

    customIconControls = gui.Panel{
        classes = {cond(not ability.hasCustomIcon, "collapsed-anim")},
        flow = "vertical",
        height = "auto",
        width = "100%",
        halign = "left",
        bgcolor = "clear",
        children = {
            -- Gradient dropdown
            _makeFieldRow("Gradient", gui.Dropdown{
                classes = {"nae-field-dropdown"},
                options = DisplayGradients.GetOptions(),
                idChosen = ability:try_get("iconGradient", "none"),
                change = function(element)
                    ---@cast element Dropdown
                    ability.iconGradient = element.idChosen
                    refreshIconDisplay()
                    fireChange()
                end,
            }),
            -- Hue / Saturation / Brightness sliders
            makeDisplaySlider("Hue", "hueshift", 0, 1),
            makeDisplaySlider("Saturation", "saturation", 0, 2),
            makeDisplaySlider("Brightness", "brightness", 0, 2),
        },
    }
    children[#children + 1] = customIconControls

    -- ----------------------------------------------------------------
    -- Divider
    -- ----------------------------------------------------------------
    children[#children + 1] = gui.Panel{
        classes = {"nae-presentation-divider"},
    }

    -- ----------------------------------------------------------------
    -- Visual Effects sub-heading
    -- ----------------------------------------------------------------
    children[#children + 1] = gui.Label{
        classes = {"nae-sub-heading"},
        text = "Visual Effects",
    }

    -- Build the VFX options from the emoji table (spellcasting emojis).
    local vfxOptions = {
        { id = "none", text = "(None)" },
    }
    for _, emoji in pairs(assets.emojiTable) do
        if emoji.emojiType == "Spellcasting" then
            vfxOptions[#vfxOptions + 1] = {
                id = emoji.description,
                text = emoji.description,
            }
        end
    end

    -- Cast Effect dropdown.
    children[#children + 1] = _makeFieldRow("Cast Effect", gui.Dropdown{
        classes = {"nae-field-dropdown"},
        options = vfxOptions,
        sort = true,
        idChosen = ability:try_get("castingEmote", "none"),
        change = function(element)
            ---@cast element Dropdown
            if element.idChosen == "none" then
                ability.castingEmote = nil
            else
                ability.castingEmote = element.idChosen
            end
            fireChange()
        end,
    })

    -- Impact Effect dropdown.
    children[#children + 1] = _makeFieldRow("Impact Effect", gui.Dropdown{
        classes = {"nae-field-dropdown"},
        options = vfxOptions,
        sort = true,
        idChosen = ability:try_get("impactEmote", "none"),
        change = function(element)
            ---@cast element Dropdown
            if element.idChosen == "none" then
                ability.impactEmote = nil
            else
                ability.impactEmote = element.idChosen
            end
            fireChange()
        end,
    })

    -- Projectile dropdown (loaded from asset folder).
    children[#children + 1] = _makeFieldRow("Projectile", gui.Dropdown{
        classes = {"nae-field-dropdown"},
        create = function(element)
            local options = {
                { id = "none", text = "(None)" },
            }
            local projectileFolderId = "14d073f8-d00a-4ab4-b184-0545124c9940"
            local objectProjectilesFolder = assets:GetObjectNode(projectileFolderId)
            --the core projectiles folder can be deleted from a game; offer only "(None)" then.
            local projectileObjects = objectProjectilesFolder ~= nil and objectProjectilesFolder.children or {}
            for _, projectileObject in ipairs(projectileObjects) do
                if not projectileObject.isfolder then
                    options[#options + 1] = {
                        id = projectileObject.id,
                        text = projectileObject.description,
                    }
                end
            end
            element.options = options
            element.idChosen = ability.projectileObject
        end,
        change = function(element)
            ---@cast element Dropdown
            ability.projectileObject = element.idChosen
            fireChange()
        end,
    })

    return children
end

--[[
    ============================================================================
    Section content dispatcher
    ============================================================================
    Each section is a single vertical panel with a heading + body.
]]

-- Section builders keyed by section ID. Used by _makeSectionContent for
-- lazy construction: sections are only built when first selected.
local SECTION_BUILDERS = {
    overview = _buildOverviewSection,
    costAndAction = _buildCostAndActionSection,
    targeting = _buildTargetingSection,
    effects = _buildEffectsSection,
    presentation = _buildPresentationSection,
}

local function _makeSectionContent(sectionDef, ability, fireChange)
    -- Lazy construction: the section starts with just a heading. The full
    -- content is built on first activation (when selectSection removes the
    -- "inactive" class). This avoids building all 5 sections upfront,
    -- which was the main source of editor open lag.
    local built = false

    local panel
    panel = gui.Panel{
        classes = {"nae-section-content", "inactive"},
        id = "section_" .. sectionDef.id,
        data = {
            sectionId = sectionDef.id,
            -- Called by selectSection when this section becomes active.
            ensureBuilt = function()
                if built then return end
                built = true
                local body = {}
                body[#body + 1] = gui.Label{
                    classes = {"nae-section-heading"},
                    text = sectionDef.label,
                }
                local builder = SECTION_BUILDERS[sectionDef.id]
                if builder ~= nil then
                    local sectionChildren = builder(ability, fireChange)
                    for _, child in ipairs(sectionChildren) do
                        body[#body + 1] = child
                    end
                end
                panel.children = body
            end,
        },
    }
    return panel
end

--[[
    ============================================================================
    Live preview
    ============================================================================
    Reuses CreateAbilityTooltip (DMHub Compendium/ActivatedAbilityEditor.lua:4),
    which renders the same card players see on hover. The preview rebuilds its
    content when the root panel fires "refreshPreview" -- field editors fire
    this through their shared fireChange() helper.

    The preview column is always visible; the editor runs as a full-screen
    modal so the detail column has enough room even with the preview mounted.

    Behaviour-driven invalidation: most preview content comes from top-level
    ability fields edited in the form, which already route through fireChange.
    The exception is the Power Roll behaviour (and the legacy Attack
    behaviour), whose EditorItem inputs mutate fields visible on the preview
    card -- tiers, roll formula, resistance attribute, modifiers. Those
    handlers call element:FireEventOnParents("refreshAbilityPreview"), which
    rootPanel handles by calling _schedulePreviewRefresh. The poll-every-250ms
    pattern that previously lived here was removed because rebuilding the
    entire preview subtree on a timer is expensive (especially with multiple
    nested editors open). If you add a new behaviour type whose fields surface
    on the preview tooltip, instrument its EditorItems change handlers the
    same way -- see ActivatedAbilityPowerRollBehavior:EditorItems.
]]

--[[
    Diagnostician chip strip
    ----------------------------------------------------------------------
    Editor-only surface that sits in its own panel beneath the ability
    card. Reads structured findings out of
    ActivatedAbilityDrawSteelCommandBehavior.DiagnoseTierText for each
    power-roll tier and composes human-readable chips using the locked
    copy strings from the project doc.

    Status gating (Bronze+ collapse, Kind 4 suppression at Bronze+) lands
    in a subsequent chunk; this MVP always renders every finding for every
    status.

    Chip copy templates (always tier-prefixed per the locked decision;
    each <token> placeholder renders as bold-italic in the chip):
      * damageType_unknown + suggestion:
          "Tier N: Damage type <token> isn't recognized - did you mean <suggestion>?"
      * damageType_unknown alone:
          "Tier N: Damage type <token> isn't recognized."
      * duration_missing:
          "Tier N: Condition <condition> needs a duration - try (save ends), (EoT), or (EoE)."
      * near_miss:
          "Tier N: Did you mean <suggestion> in <segment>?"
      * unknown_segment:
          "Tier N: <segment> isn't being interpreted as a rule."

    Em-dashes from the mockup are rendered as " - " (single ASCII hyphen)
    because Lua source files in this project must stay ASCII.

    Token emphasis uses <b><i>...</i></b> rather than backticks: backticks
    trigger TextMeshPro code-span rendering inside DMHub which
    letter-spaces every character ("fier" -> "f  i  e  r"). The
    triggered ability editor hit the same problem and settled on
    italics; we add bold on top for chip readability.
]]
local function _diagnosticComposeChipText(finding, tierIndex)
    if finding == nil or finding.kind == nil then return nil end
    local prefix = string.format("Tier %d: ", tierIndex)
    if finding.kind == "damageType_unknown" then
        if finding.token == nil or finding.token == "" then return nil end
        if finding.suggestion ~= nil and finding.suggestion ~= "" then
            return string.format("%sDamage type <b><i>%s</i></b> isn't recognized - did you mean <b><i>%s</i></b>?",
                prefix, finding.token, finding.suggestion)
        end
        return string.format("%sDamage type <b><i>%s</i></b> isn't recognized.",
            prefix, finding.token)
    elseif finding.kind == "duration_missing" then
        if finding.condition == nil or finding.condition == "" then return nil end
        return string.format("%sCondition <b><i>%s</i></b> needs a duration - try <b><i>(save ends)</i></b>, <b><i>(EoT)</i></b>, or <b><i>(EoE)</i></b>.",
            prefix, finding.condition)
    elseif finding.kind == "near_miss" then
        if finding.suggestion == nil or finding.segment == nil then return nil end
        return string.format("%sDid you mean <b><i>%s</i></b> in <b><i>%s</i></b>?",
            prefix, finding.suggestion, finding.segment)
    elseif finding.kind == "unknown_segment" then
        if finding.segment == nil or finding.segment == "" then return nil end
        return string.format("%s<b><i>%s</i></b> isn't being interpreted as a rule.",
            prefix, finding.segment)
    end
    return nil
end

-- Build a single chip panel for one finding. Severity drives the left
-- border colour: warning (gold) for Kinds 1/2/3, neutral (muted) for
-- Kind 4. Returns nil for malformed findings (logged and skipped per
-- the agreed Chunk 3 contract).
local function _diagnosticBuildChip(finding, tierIndex)
    local text = _diagnosticComposeChipText(finding, tierIndex)
    if text == nil then
        print(string.format("PowerRollDiagnostics:: dropping malformed finding (kind=%s, tier=%d)",
            tostring(finding and finding.kind), tierIndex))
        return nil
    end

    local borderColor = "@warning"
    if finding.severity == "neutral" then
        borderColor = "@border"
    end

    local tooltipPreview = finding.tooltipPreview
    local hover = nil
    if tooltipPreview ~= nil and tooltipPreview ~= "" then
        hover = gui.Tooltip(string.format("Try: %s", tooltipPreview))
    end

    return gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
        halign = "left",
        valign = "top",
        hpad = 10,
        vpad = 6,
        border = {x1 = 3, x2 = 0, y1 = 0, y2 = 0},
        borderColor = borderColor,
        bgimage = true,
        bgcolor = "@bg",
        borderBox = true,
        hover = hover,
        gui.Label{
            width = "100%",
            height = "auto",
            color = "@fg",
            fontSize = 13,
            textWrap = true,
            markdown = true,
            text = text,
        },
    }
end

-- Construct the full diagnostics strip for the ability's power roll
-- tiers. Returns nil when the ability has no power-roll behaviour at
-- all -- the strip only makes sense as commentary on a tier table.
--
-- options (optional):
--   collapsed = bool|nil   - explicit collapse state. nil means
--                            "use the status-based default": Bronze+
--                            collapses by default, Unimplemented
--                            expands. The caller threads this through
--                            an upvalue so the user's click choice
--                            survives preview refreshes.
--   onToggle = function    - called with the new collapsed boolean
--                            when the user clicks the rollup row.
--
-- Implementation-status gating (per the spec):
--   * Bronze+ : filter out every Kind 4 (unknown_segment) finding -
--     the author has signed off, so prose-shaped tail text isn't
--     called out anymore. Default state is collapsed.
--   * Unimplemented : show every kind. Default state is expanded.
local function _diagnosticBuildStrip(ability, options)
    if ability == nil then return nil end
    options = options or {}

    -- Find the power-roll behaviour the same way Render() does so the
    -- strip mirrors what the preview card shows.
    local powerTableBehavior = nil
    for _, behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
            powerTableBehavior = behavior
            break
        end
    end
    if powerTableBehavior == nil or powerTableBehavior.tiers == nil then
        return nil
    end

    local implementationStatus = ability:try_get("implementation", 1)
    local isBronzePlus = implementationStatus >= gui.ImplementationStatus.Bronze

    -- Diagnose each tier. Errors in the engine drop the strip silently
    -- (logged) so a single bug never poisons the editor preview.
    -- Kind 4 (unknown_segment) findings are filtered out at Bronze+:
    -- the author has signed off so prose-shaped tail text isn't
    -- called out anymore.
    local tierFindings = {}
    local totalFindings = 0
    for i, tierText in ipairs(powerTableBehavior.tiers) do
        local ok, findings = pcall(ActivatedAbilityDrawSteelCommandBehavior.DiagnoseTierText, tierText)
        if not ok then
            print(string.format("PowerRollDiagnostics:: DiagnoseTierText errored on tier %d: %s", i, tostring(findings)))
            return nil
        end
        local kept = {}
        for _, finding in ipairs(findings or {}) do
            if not (isBronzePlus and finding.kind == "unknown_segment") then
                kept[#kept+1] = finding
            end
        end
        tierFindings[i] = kept
        totalFindings = totalFindings + #kept
    end

    local rollupText
    local indicatorClass
    if totalFindings == 0 then
        rollupText = "No issues"
        indicatorClass = "bgSuccess"
    elseif totalFindings == 1 then
        rollupText = "1 issue"
        indicatorClass = "bgWarning"
    else
        rollupText = string.format("%d issues", totalFindings)
        indicatorClass = "bgWarning"
    end

    -- Initial collapse state: explicit options.collapsed wins, otherwise
    -- fall back to the status-based default. With zero findings there
    -- are no chips to hide so the collapsed/expanded distinction is
    -- moot (no chevron rendered).
    local collapsed
    if options.collapsed ~= nil then
        collapsed = options.collapsed
    else
        collapsed = isBronzePlus
    end
    local hasExpandableChips = totalFindings > 0

    -- Build the chip list (visible iff not collapsed). Children built
    -- fresh per preview refresh per the panel_children_rebuild memory.
    local chipChildren = {}
    if hasExpandableChips then
        for tierIndex, findings in ipairs(tierFindings) do
            for _, finding in ipairs(findings) do
                local chip = _diagnosticBuildChip(finding, tierIndex)
                if chip ~= nil then
                    chipChildren[#chipChildren+1] = chip
                end
            end
        end
    end

    local chipListPanel
    if #chipChildren > 0 then
        -- The global "collapsed" class registered by DefaultStyles
        -- already maps to engine `collapsed = 1` (which hides the
        -- panel and removes it from layout). Apply it inline for
        -- the initial state; SetClass toggles it on user click.
        chipListPanel = gui.Panel{
            classes = collapsed and {"collapsed"} or {},
            width = "100%",
            height = "auto",
            flow = "vertical",
            hpad = 8,
            vpad = 4,
            valign = "top",
            halign = "left",
            border = {x1 = 0, x2 = 0, y1 = 1, y2 = 0},
            borderColor = "@border",
            bgimage = true,
            bgcolor = "clear",
            borderBox = true,
            children = chipChildren,
        }
    end

    -- Chevron only appears when there are chips to expand/collapse.
    -- Follows the established {triangle} convention from
    -- DefaultStyles.lua:1340 / CharacterSheetSpells.lua:1380:
    --   collapsed -> closed (rotate=90, points right)
    --   expanded  -> open   (rotate=0, points down)
    -- Rotation is driven by a class flip ("ds-diag-chev-expanded")
    -- with rules defined inline. Class-based switching is more
    -- reliable than runtime mutation of selfStyle.rotate, which
    -- in earlier testing produced inconsistent visual rotation
    -- after a collapse-expand-collapse cycle.
    local chevronPanel
    if hasExpandableChips then
        chevronPanel = gui.Panel{
            classes = collapsed and {"triangle"} or {"triangle", "ds-diag-chev-expanded"},
            halign = "left",
            styles = {
                { selectors = {"triangle"}, rotate = 90 },
                { selectors = {"triangle", "ds-diag-chev-expanded"}, rotate = 0 },
            },
        }
    end

    -- Rollup row: (chevron when expandable) + indicator dot + label.
    -- Chevron leads per the established disclosure layout.
    -- Click handler on the row acts as the expand/collapse toggle.
    local rollupChildren = {}
    if chevronPanel ~= nil then
        rollupChildren[#rollupChildren+1] = chevronPanel
    end
    rollupChildren[#rollupChildren+1] = gui.Panel{
        classes = {indicatorClass},
        width = 8,
        height = 8,
        cornerRadius = 4,
        valign = "center",
        halign = "left",
        bgimage = true,
    }
    rollupChildren[#rollupChildren+1] = gui.Label{
        width = "auto",
        height = "auto",
        lmargin = 10,
        valign = "center",
        halign = "left",
        color = totalFindings == 0 and "@success" or "@fg",
        fontSize = 13,
        bold = totalFindings > 0,
        text = rollupText,
    }

    local rollupRow
    rollupRow = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "horizontal",
        valign = "center",
        halign = "left",
        hpad = 12,
        vpad = 8,
        borderBox = true,
        click = hasExpandableChips and function(element)
            collapsed = not collapsed
            if chipListPanel ~= nil then
                chipListPanel:SetClass("collapsed", collapsed)
            end
            if chevronPanel ~= nil then
                chevronPanel:SetClass("ds-diag-chev-expanded", not collapsed)
            end
            if options.onToggle then
                options.onToggle(collapsed)
            end
        end or nil,
        children = rollupChildren,
    }

    local stripChildren = { rollupRow }
    if chipListPanel ~= nil then
        stripChildren[#stripChildren+1] = chipListPanel
    end

    return gui.Panel{
        classes = {"bordered"},
        width = "100%",
        height = "auto",
        flow = "vertical",
        valign = "top",
        halign = "left",
        tmargin = 8,
        bgimage = true,
        bgcolor = "@bgAlt",
        borderColor = "@border",
        borderBox = true,
        children = stripChildren,
    }
end

local function _makePreview(ability)
    -- Diagnostics strip collapse state lives here so a tier edit
    -- doesn't reset whatever the author clicked. When implementation
    -- status changes (e.g. Unimplemented -> Bronze) we reset to the
    -- new status's default per the locked decision.
    local diagnosticsCollapsed = nil
    local diagnosticsLastStatus = nil

    local previewSlot
    previewSlot = gui.Panel{
        id = "previewSlot",
        width = "100%",
        height = "auto",
        halign = "left",
        valign = "top",
        flow = "vertical",
        bgcolor = "clear",

        refreshPreview = function(element)
            -- Wrap the tooltip card in a width-constrained container so the
            -- card can't push past the preview column (and therefore past
            -- the dialog's gold border). CreateAbilityTooltip chooses its
            -- own internal width; wrapping with width = 100% + clipping
            -- keeps it polite without forcing a re-layout.
            --
            -- Post-processing: the base tooltip code (MCDMActivatedAbility.lua)
            -- omits halign="left" on some container panels (range row, etc.),
            -- causing them to center inside the card. We walk the tree and
            -- set halign="left" only on CONTAINER panels (those with children).
            -- Leaf elements (labels, icons) are left alone so they keep their
            -- own halign (e.g. "Main Action" stays halign="right").
            local function fixTooltipAlignment(panel)
                if panel == nil then return end
                local ok, children = pcall(function() return panel.children end)
                if not ok or children == nil or #children == 0 then return end
                for _, child in ipairs(children) do
                    local cOk, grandchildren = pcall(function() return child.children end)
                    if cOk and grandchildren ~= nil and #grandchildren > 0 then
                        pcall(function() child.halign = "left" end)
                    end
                    fixTooltipAlignment(child)
                end
            end
            local ok, cardOrErr = pcall(CreateAbilityTooltip, ability, {
                halign = "left",
                valign = "top",
            })
            if ok and cardOrErr ~= nil then
                fixTooltipAlignment(cardOrErr)
                -- Diagnostics strip lives in its own panel beneath the
                -- card (sibling, not embedded) so it's clear it isn't
                -- part of what the player sees. nil when the ability
                -- has no power-roll behaviour, in which case we just
                -- render the card alone. Status changes reset the
                -- collapse state to the new status's default per the
                -- locked Chunk 4 decision.
                local currentStatus = ability:try_get("implementation", 1)
                if diagnosticsLastStatus ~= currentStatus then
                    diagnosticsCollapsed = nil
                    diagnosticsLastStatus = currentStatus
                end
                local diagnosticsPanel = _diagnosticBuildStrip(ability, {
                    collapsed = diagnosticsCollapsed,
                    onToggle = function(newCollapsed)
                        diagnosticsCollapsed = newCollapsed
                    end,
                })
                local children = {
                    gui.Panel{
                        width = "100%",
                        height = "auto",
                        halign = "left",
                        valign = "top",
                        flow = "vertical",
                        clip = true,
                        bgcolor = "clear",
                        children = { cardOrErr },
                    },
                }
                if diagnosticsPanel ~= nil then
                    children[#children+1] = diagnosticsPanel
                end
                element.children = children
            else
                element.children = {
                    gui.Label{
                        width = "100%",
                        height = "auto",
                        fontSize = 13,
                        italics = true,
                        color = "@fgMuted",
                        text = "(no preview available for this ability)",
                    },
                }
            end
        end,
    }

    -- Wrap the preview slot in a vertical scroller so tall cards (long
    -- descriptions, many power roll tiers) don't push the column past the
    -- dialog's bottom edge.
    local scrollArea = gui.Panel{
        classes = {"nae-preview-body"},
        id = "previewScroll",
        vscroll = true,
        flow = "vertical",
        halign = "left",
        valign = "top",
        bgcolor = "clear",
        children = { previewSlot },
    }

    local headingLabel = gui.Label{
        classes = {"nae-preview-heading"},
        text = "Preview",
        width = "100%",
        halign = "left",
        valign = "top",
    }

    local colPanel = gui.Panel{
        classes = {"nae-preview-col"},
        id = "previewCol",
        width = LAYOUT.PREVIEW_WIDTH,
        height = "100%",
        flow = "vertical",
        valign = "top",
        hpad = 4,
        vpad = LAYOUT.COL_VPAD,
        borderBox = true,
        children = {
            headingLabel,
            scrollArea,
        },
    }
    -- Return both the column panel and the preview slot so the caller
    -- can fire refreshPreview directly (avoiding a tree-wide walk).
    return colPanel, previewSlot
end

--[[
    Views: other editors that show the same ability, offered as tabs beside
    this one (the Block Editor's "Simple" tab). This editor is the "Advanced"
    tab. A view edits the ability object in place; the dialog around both
    uploads it as usual. Switching tabs rebuilds the editor, because this
    editor's dropdowns and inputs read their values when they are built.
]]

--- @class AbilityEditorView
--- @field id string unique; re-registering an id replaces it
--- @field label string the tab's name
--- @field labelFor? fun(record: table): string the tab's name as it is now (the Simple tab says when it has unsaved changes)
--- @field tooltip? string
--- @field available fun(ability: table): boolean whether the view can show this ability
--- @field create fun(ability: table, options: {changed: fun(), showAdvanced: fun(), owner?: table, kindChanged?: fun(container: table)}): Panel|nil builds the view; changed is called after it writes into the ability; showAdvanced switches this dialog to the Advanced editor tab; owner is the container the record sits in (an ability's modifier) and kindChanged is called after a Save that changed its kind
--- @field minWidth? fun(): number|nil the narrowest content width the view can be drawn in, in UI units; nil while the view is switched off. A view that asks for a width opens the dialog as a movable, resizable window.

AbilityEditor._views = AbilityEditor._views or {}
--The tab chosen for each ability being edited (weak keys: an ability that is
--no longer open is forgotten). An ability not in here opens on the first view
--offered (the Simple tab, when its setting is on), else on this editor.
local g_chosenView = setmetatable({}, { __mode = "k" })

--- The tab an ability opens on: the one chosen for it, else the first view.
--- @param ability table
--- @param views AbilityEditorView[]
--- @return string
local function ChosenView(ability, views)
    local chosen = g_chosenView[ability]
    if chosen ~= nil then
        return chosen
    end
    return views[1] ~= nil and views[1].id or "advanced"
end

--- Offers another view of an ability as a tab beside this editor.
--- @param view AbilityEditorView
function AbilityEditor.RegisterView(view)
    for i, existing in ipairs(AbilityEditor._views) do
        if existing.id == view.id then
            AbilityEditor._views[i] = view
            return
        end
    end
    AbilityEditor._views[#AbilityEditor._views + 1] = view
end

--- The widest minWidth any registered view asks for, or nil when none asks.
--- The edit dialog uses it to size its window and to decide whether it floats.
--- @return number|nil
function AbilityEditor.ViewsMinWidth()
    local widest = nil
    for _, view in ipairs(AbilityEditor._views) do
        if view.minWidth ~= nil then
            local ok, width = pcall(view.minWidth)
            if ok and type(width) == "number" and (widest == nil or width > widest) then
                widest = width
            end
        end
    end
    return widest
end

--The Simple tab (the Block Editor) registers itself from Block Editor/MainPanel.lua.

--- The registered views that can show this ability.
--- @param ability table
--- @return AbilityEditorView[]
local function AvailableViews(ability)
    local result = {}
    for _, view in ipairs(AbilityEditor._views) do
        local ok, available = pcall(view.available, ability)
        if ok and available then
            result[#result + 1] = view
        end
    end
    return result
end

--- Replaces an editor's root with a freshly built one in the same place,
--- leaving the parent's other children where they are.
--- @param root Panel
--- @param regenerate fun(): Panel builds the whole editor again
local function RebuildInPlace(root, regenerate)
    local parent = root.parent
    if parent == nil then
        return
    end
    local replacement = regenerate()
    local children = parent.children
    for i, child in ipairs(children) do
        if child == root then
            children[i] = replacement
        end
    end
    parent.children = children
    --the window around (the ability dialog) takes the new tab's header and backdrop.
    local outer = parent
    while outer ~= nil do
        local data = outer.data
        if type(data) == "table" and data.adoptEditor ~= nil then
            data.adoptEditor(replacement)
            return
        end
        outer = outer.parent
    end
end

--- Switches the editor to another tab. The tab being left is asked first: if
--- it has unsaved changes it shows "Save your changes?" and the switch waits
--- for the author's answer.
--- @param record table the tab chosen is remembered for it
--- @param id string the tab to show
--- @param getRoot fun(): Panel|nil
--- @param regenerate fun(): Panel builds the whole editor again, on the newly chosen tab
--- @return boolean waiting true when the switch waits for that answer
local function SwitchTab(record, id, getRoot, regenerate)
    local root = getRoot()
    local ask = { handled = false, proceed = function()
        g_chosenView[record] = id
        if root ~= nil and root.valid then
            RebuildInPlace(root, regenerate)
        end
    end }
    if root ~= nil and root.valid then
        root:FireEventTree("beforeClose", ask)
    end
    if not ask.handled then
        ask.proceed()
    end
    return ask.handled
end

--- The tab choice as a two-way toggle, for the ability dialog's title bar.
--- @param record table
--- @param views AbilityEditorView[]
--- @param currentId string
--- @param getRoot fun(): Panel|nil
--- @param regenerate fun(): Panel builds the whole editor again, on the newly chosen tab
--- @return Panel
local function ViewToggle(record, views, currentId, getRoot, regenerate)
    local options = {}
    for _, view in ipairs(views) do
        options[#options + 1] = { id = view.id, text = view.label }
    end
    options[#options + 1] = { id = "advanced", text = "Advanced editor" }
    return gui.EnumeratedSliderControl{
        width = 130 * #options,
        valign = "center",
        options = options,
        value = currentId,
        change = function(element)
            local id = element.value
            if id == currentId then
                return
            end
            if SwitchTab(record, id, getRoot, regenerate) then
                --the toggle shows the open tab until the author answers.
                element.value = currentId
            end
        end,
    }
end

--- What a window around the editor (the ability dialog) may show in its own
--- title bar: the name, the subtitle and the tab toggle. Asking hides the
--- editor's own title strip (it would repeat them) and gives its room to the body.
--- @param hide Panel[] the title strip and the line under it
--- @param grow Panel the body under them, which then fills the editor
--- @param title string
--- @param subtitle string
--- @param makeToggle? fun(): Panel the toggle, when there is more than one tab
--- @return fun(): {title: string, subtitle: string, toggle: Panel|nil, tools: Panel|nil}
local function HeaderParts(hide, grow, title, subtitle, makeToggle)
    return function()
        for _, panel in ipairs(hide) do
            if panel.valid then
                panel:SetClass("collapsed", true)
            end
        end
        --the tab's own buttons for the title bar (the Simple editor's Undo, Redo and
        --Save), found now: switching the record's kind replaces that editor.
        local tools = nil
        --asks that editor for the name as typed so far, so the title follows it before a Save.
        local liveName = nil
        if grow.valid then
            grow.selfStyle.height = "100%"
            for _, child in ipairs(grow.children) do
                local data = child.data
                if type(data) == "table" and data.headerTools ~= nil then
                    tools = data.headerTools()
                end
                if type(data) == "table" and data.headerName ~= nil then
                    liveName = data.headerName
                end
            end
        end
        return { title = title, subtitle = subtitle, toggle = makeToggle ~= nil and makeToggle() or nil, tools = tools, liveName = liveName }
    end
end

--- The tabs for the views and the Advanced editor.
--- @param record table what the views are given (the tab chosen is remembered for it)
--- @param views AbilityEditorView[]
--- @param currentId string
--- @param getRoot fun(): Panel|nil
--- @param regenerate fun(): Panel builds the whole editor again, on the newly chosen tab
--- @return Panel
local function ViewTabs(record, views, currentId, getRoot, regenerate)
    local entries = {}
    for _, view in ipairs(views) do
        entries[#entries + 1] = { id = view.id, label = view.label, labelFor = view.labelFor, tooltip = view.tooltip }
    end
    entries[#entries + 1] = { id = "advanced", label = "Advanced editor" }
    local tabs = {}
    for _, entry in ipairs(entries) do
        tabs[#tabs + 1] = gui.Label{
            classes = {"tab", cond(entry.id == currentId, "selected")},
            text = entry.label,
            --as wide as its words, so "Advanced editor" stays on one line.
            width = "auto",
            hpad = 16,
            borderBox = true,
            textWrap = false,
            linger = entry.tooltip ~= nil and function(element)
                gui.Tooltip(entry.tooltip)(element)
            end or nil,
            --a view whose name changes with its state (unsaved changes) is checked now and then.
            thinkTime = entry.labelFor ~= nil and 0.5 or nil,
            think = entry.labelFor ~= nil and function(element)
                local ok, text = pcall(entry.labelFor, record)
                if ok and type(text) == "string" and element.text ~= text then
                    element.text = text
                end
            end or nil,
            press = function(element)
                if entry.id == currentId then
                    return
                end
                SwitchTab(record, entry.id, getRoot, regenerate)
            end,
        }
    end
    return gui.Panel{
        classes = {"tabBar"},
        width = "auto",
        halign = "left",
        valign = "bottom",
        lmargin = 16,
        children = tabs,
    }
end

--- What a view calls to send the author to the Advanced editor tab (for a
--- step it cannot show). It switches at once, without asking to save.
--- @param record table
--- @param getRoot fun(): Panel|nil
--- @param regenerate fun(): Panel
--- @return fun()
local function ShowAdvanced(record, getRoot, regenerate)
    return function()
        g_chosenView[record] = "advanced"
        local root = getRoot()
        if root ~= nil and root.valid then
            RebuildInPlace(root, regenerate)
        end
    end
end

--- The editor around a set of tabs.
--- @class AbilityEditorFrameArgs
--- @field title string the record's name, in the title strip
--- @field subtitle string what editor this is ("Triggered Ability Editor")
--- @field regenerate fun(): Panel builds the whole editor again, after the tab changes
--- @field buildAdvanced? fun(): Panel builds the Advanced editor's body (WrapWithViews only)
--- @field viewOptions? {owner?: table, kindChanged?: fun(container: table)} passed on to the views (the kind switch)

--- A view's panel for a record, or a note when the view fails.
--- @param record table
--- @param view AbilityEditorView
--- @param showAdvanced fun() switches to the Advanced tab
--- @param extra? {owner?: table, kindChanged?: fun(container: table)} the container and kind-change callback, for the kind switch
--- @param getRoot? fun(): Panel|nil the editor's root, to find the window around it
--- @return Panel
local function ViewBody(record, view, showAdvanced, extra, getRoot)
    extra = extra or {}
    local ok, body = pcall(view.create, record, {
        --a Save in the view: the window around (the ability dialog) is told, so a new
        --ability is kept and added when the window closes.
        changed = function()
            local outer = getRoot ~= nil and getRoot() or nil
            while outer ~= nil do
                if type(outer.data) == "table" and outer.data.editorSaved ~= nil then
                    outer.data.editorSaved()
                    return
                end
                outer = outer.parent
            end
        end,
        showAdvanced = showAdvanced,
        owner = extra.owner,
        kindChanged = extra.kindChanged,
    })
    if not ok or body == nil then
        dmhub.Error(string.format("Ability editor: the %s view could not open this record: %s", view.label, tostring(body)))
        body = gui.Label{
            classes = {"nae-subtitle-label"},
            text = string.format("The %s view could not open this. Use the Advanced tab.", view.label),
        }
    end
    return body
end

--- The editor's frame when it has tabs: the title strip (name, subtitle, the
--- tabs), a divider, then the chosen tab's body filling the rest. The Simple
--- tab and the triggered ability editor both sit in it, so the tabs stay put.
--- @param record table what the views are given
--- @param views AbilityEditorView[]
--- @param currentId string the chosen tab ("advanced" for the Advanced editor)
--- @param args AbilityEditorFrameArgs
--- @param body fun(getRoot: fun(): Panel|nil): Panel builds the chosen tab's body
--- @return Panel
local function ViewFrame(record, views, currentId, args, body)
    --- @type Panel
    local root
    local function GetRoot() return root end
    local subtitleLabel = gui.Label{
        classes = {"nae-subtitle-label"},
        text = args.subtitle,
    }
    local tabs = ViewTabs(record, views, currentId, GetRoot, args.regenerate)
    local strip = gui.Panel{
        classes = {"nae-title-strip"},
        children = {
            gui.Label{
                classes = {"nae-title-label"},
                text = args.title,
            },
            subtitleLabel,
            tabs,
        },
    }
    local divider = gui.MCDMDivider{
        layout = "line",
        width = "100%",
        bmargin = 6,
    }
    local bodyPanel = gui.Panel{
        width = "100%",
        height = string.format("100%%-%d", LAYOUT.TITLE_HEIGHT + 12),
        halign = "left",
        valign = "top",
        body(GetRoot),
    }
    root = gui.Panel{
        classes = {"nae-root", currentId ~= "advanced" and "nae-see" or nil},
        id = "abilityEditorRoot",
        data = {
            headerParts = HeaderParts({ strip, divider }, bodyPanel, args.title, args.subtitle, function()
                return ViewToggle(record, views, currentId, GetRoot, args.regenerate)
            end),
        },
        styles = { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(_editorStyles()) },
        width = "100%",
        height = "100%",
        halign = "center",
        valign = "center",
        flow = "vertical",
        borderBox = true,
        hpad = 2,
        vpad = 2,
        children = { strip, divider, bodyPanel },
    }
    return root
end

--- The editor's root when a view (not this editor) is the chosen tab.
--- @param ability table
--- @param opts table
--- @param views AbilityEditorView[]
--- @param view AbilityEditorView
--- @return Panel
local function ViewRoot(ability, opts, views, view)
    local function Regenerate() return AbilityEditor.GenerateEditor(ability, opts) end
    return ViewFrame(ability, views, view.id, {
        title = ability.name or "(unnamed ability)",
        subtitle = "Ability Editor",
        regenerate = Regenerate,
    }, function(getRoot)
        return ViewBody(ability, view, ShowAdvanced(ability, getRoot, Regenerate), { owner = opts.owner, kindChanged = opts.kindChanged }, getRoot)
    end)
end

--- Wraps another editor (the triggered ability editor) in the same tabs: the
--- views that can show the record, and that editor as "Advanced editor".
--- Without views it is just that editor.
--- @param record table what the views are given (a trigger's modifier, when the editor knows it)
--- @param args AbilityEditorFrameArgs
--- @return Panel
function AbilityEditor.WrapWithViews(record, args)
    local views = AvailableViews(record)
    local buildAdvanced = args.buildAdvanced
    if buildAdvanced == nil then
        error("AbilityEditor.WrapWithViews needs buildAdvanced")
    end
    if #views == 0 then
        return buildAdvanced()
    end
    local chosenId = ChosenView(record, views)
    local chosen = nil
    for _, view in ipairs(views) do
        if view.id == chosenId then
            chosen = view
        end
    end
    return ViewFrame(record, views, chosen ~= nil and chosen.id or "advanced", args, function(getRoot)
        if chosen == nil then
            return buildAdvanced()
        end
        return ViewBody(record, chosen, ShowAdvanced(record, getRoot, args.regenerate), args.viewOptions, getRoot)
    end)
end

--[[
    ============================================================================
    Root editor
    ============================================================================
]]
function AbilityEditor.GenerateEditor(ability, opts)
    opts = opts or {}
    -- Embedded mode: host container is narrow (e.g. the Standard Abilities
    -- compendium inlines the editor at ~1000px) so the preview column is
    -- replaced with a floating overlay that is collapsed by default and
    -- toggled via a 28px tab pinned to the right edge of the body row.
    local embedded = opts.embedded == true
    -- Section filtering.
    local sections = SECTIONS
    if opts.hideEffectsSection then
        sections = {}
        for _, sectionDef in ipairs(SECTIONS) do
            if sectionDef.id ~= "effects" then
                sections[#sections + 1] = sectionDef
            end
        end
    end
    local sectionContents = {}
    local navButtons = {}

    -- Another view chosen as the tab (the Simple tab) replaces this editor.
    local views = AvailableViews(ability)
    local chosenView = ChosenView(ability, views)
    for _, view in ipairs(views) do
        if view.id == chosenView then
            return ViewRoot(ability, opts, views, view)
        end
    end

    -- Forward-declare so nav button click handlers can close over it.
    local rootPanel
    local previewCol
    local previewHost
    local previewTab
    local previewTabLabel
    local detailCol
    local detailScroll = nil
    local effectsBottomBar = nil
    local previewSlot = nil

    -- Debounce state for preview rebuilds. Coalesces rapid edits (e.g.
    -- keystrokes in a text field) into a single tooltip rebuild per 150ms
    -- window. The preview is always visible now, so every debounced flush
    -- fires the refresh unconditionally.
    local _previewDirty = false
    local _previewTimerActive = false

    local function _schedulePreviewRefresh()
        _previewDirty = true
        if _previewTimerActive then return end
        _previewTimerActive = true
        dmhub.Schedule(0.15, function()
            if mod.unloaded then return end
            _previewTimerActive = false
            if not _previewDirty then return end
            _previewDirty = false
            if previewSlot ~= nil then
                previewSlot:FireEvent("refreshPreview")
            end
        end)
    end

    -- Shared change helper. refreshAbility is tree-wide because many
    -- panels across all sections listen to it. refreshKeywords and
    -- refreshImplementation are scoped to the Overview section subtree
    -- (the only section with handlers for those events). refreshPreview
    -- is debounced and fires directly on the preview slot panel.
    local function fireChange()
        if rootPanel == nil then return end
        rootPanel:FireEventTree("refreshAbility")
        -- Scoped: only Overview has keyword/implementation handlers.
        local overviewPanel = sectionContents[1]
        if overviewPanel ~= nil then
            overviewPanel:FireEventTree("refreshKeywords")
            overviewPanel:FireEventTree("refreshImplementation")
        end
        _schedulePreviewRefresh()
    end

    -- Some behaviors (Augmented Ability, Cast Spell, Recast) are flagged
    -- "mono": they have to be the ability's only behavior. When one is present
    -- the whole Add/Paste bar goes away so a second behavior cannot be added.
    local function _abilityHasMonoBehavior()
        for _, behavior in ipairs(ability.behaviors or {}) do
            if behavior.mono then
                return true
            end
        end
        return false
    end

    -- Show or hide the Effects bottom bar and give its 42px back to the scroll
    -- area when it is hidden. Call this any time the section or the behavior
    -- list changes.
    local function _syncEffectsBottomBar()
        if effectsBottomBar == nil then return end
        local hide = effectsBottomBar:HasClass("nae-not-effects") or _abilityHasMonoBehavior()
        effectsBottomBar:SetClass("collapsed", hide)
        if detailScroll ~= nil then
            detailScroll.height = cond(hide, "100%", "100%-42")
        end
    end

    local function selectSection(sectionId)
        if rootPanel == nil then return end
        rootPanel.data.selectedSectionId = sectionId

        for _, btn in ipairs(navButtons) do
            btn:SetClass("selected", btn.data.sectionId == sectionId)
        end
        for _, content in ipairs(sectionContents) do
            local isActive = content.data.sectionId == sectionId
            content:SetClass("inactive", not isActive)
            -- Lazy build: construct section content on first activation.
            if isActive and content.data.ensureBuilt then
                content.data.ensureBuilt()
            end
        end

        -- The Effects section gets a fixed bottom bar (Add/Paste buttons);
        -- other sections hide it and reclaim the space. The preview column
        -- stays visible in every section.
        if effectsBottomBar ~= nil then
            effectsBottomBar:SetClass("nae-not-effects", sectionId ~= "effects")
        end
        _syncEffectsBottomBar()
    end

    for _, sectionDef in ipairs(sections) do
        navButtons[#navButtons + 1] = _makeNavButton(sectionDef, selectSection)
        sectionContents[#sectionContents + 1] = _makeSectionContent(sectionDef, ability, fireChange)
    end

    local navWidth = embedded and LAYOUT.NAV_WIDTH_EMBEDDED or LAYOUT.NAV_WIDTH

    local navCol = gui.Panel{
        classes = {"nae-nav-col"},
        id = "navCol",
        width = navWidth,
        height = "100%",
        flow = "vertical",
        halign = "left",
        valign = "top",
        hpad = LAYOUT.COL_HPAD,
        vpad = LAYOUT.COL_VPAD,
        borderBox = true,
        children = navButtons,
    }

    -- The Effects section needs a fixed bottom bar (Add/Paste buttons)
    -- that stays visible regardless of scroll position. To achieve this,
    -- the detail column is a non-scrolling vertical container with two
    -- children: a scroll area (for section content) and a bottom bar.
    -- The bottom bar is collapsed for all sections except Effects.
    detailScroll = gui.Panel{
        id = "detailScroll",
        width = "100%",
        -- Leave room for the fixed bottom bar (38px) when it's visible.
        -- selectSection sets the class to shrink the scroll area.
        height = "100%",
        flow = "vertical",
        halign = "left",
        valign = "top",
        bgcolor = "clear",
        vscroll = true,
        -- Padding lives here (not on detailCol) so the scrollbar sits
        -- inside the padded area rather than overlapping content.
        hpad = LAYOUT.COL_HPAD,
        vpad = LAYOUT.COL_VPAD,
        borderBox = true,
        children = sectionContents,
    }

    -- Helper: check if the internal clipboard holds a behavior.
    local function _clipboardHasBehavior()
        local item = dmhub.GetInternalClipboard()
        if item == nil then return false end
        local tn = item.typeName or ""
        return string.starts_with(tn, "ActivatedAbility") and string.ends_with(tn, "Behavior")
    end

    -- Helper: paste the clipboard behavior into the ability.
    local function _pasteBehavior()
        local item = dmhub.GetInternalClipboard()
        if item == nil then return end
        local tn = item.typeName or ""
        if not (string.starts_with(tn, "ActivatedAbility") and string.ends_with(tn, "Behavior")) then
            return
        end
        local copy = DeepCopy(item)
        copy.guid = dmhub.GenerateGuid()
        ability.behaviors[#ability.behaviors + 1] = copy
        fireChange()
    end

    local pasteButton = nil
    pasteButton = gui.Button{
        text = "Paste Behavior",
        width = 160,
        height = 34,
        halign = "center",
        classes = {cond(not _clipboardHasBehavior(), "collapsed-anim")},
        press = function()
            _pasteBehavior()
        end,
        refreshAbility = function(element)
            element:SetClass("collapsed-anim", not _clipboardHasBehavior())
        end,
        -- Fires when the internal clipboard changes (e.g. user copies a
        -- behavior while this editor is open). Keeps the button's visibility
        -- in sync without requiring the editor to be closed and reopened.
        internalClipboardChanged = function(element)
            element:SetClass("collapsed-anim", not _clipboardHasBehavior())
        end,
    }

    effectsBottomBar = gui.Panel{
        id = "effectsBottomBar",
        classes = {"nae-effects-bottom-bar", "collapsed"},
        flow = "horizontal",
        children = {
            gui.Button{
                text = "+ Add Behavior",
                width = 160,
                height = 34,
                halign = "center",
                press = function()
                    AbilityEditor.OpenBehaviorPicker(ability, function(typeId)
                        local typeEntry = ActivatedAbility.TypesById[typeId]
                        if typeEntry and typeEntry.createBehavior then
                            ability.behaviors[#ability.behaviors + 1] = typeEntry.createBehavior()
                            AbilityEditor._trackRecentBehavior(typeId)
                            fireChange()
                        end
                    end)
                end,
            },
            pasteButton,
        },

        refreshAbility = function(element)
            _syncEffectsBottomBar()
        end,
    }

    -- Embedded mode reserves only the tab width in the flex row; the full
    -- preview column floats as an overlay above the detail column when
    -- toggled. Fullscreen mode reserves the full preview column width.
    local previewReserve = embedded and LAYOUT.PREVIEW_TAB_WIDTH or LAYOUT.PREVIEW_WIDTH

    detailCol = gui.Panel{
        classes = {"nae-detail-col"},
        id = "detailCol",
        -- Fills the remaining width between nav (fixed) and preview (fixed).
        -- 8px border budget matches the nav + preview + border allowance.
        width = string.format("100%%-%d", navWidth + previewReserve + 8),
        height = "100%",
        flow = "vertical",
        halign = "left",
        valign = "top",
        -- Padding moved to detailScroll so the scrollbar sits inside the
        -- padded area. The bottom bar gets its own horizontal padding.
        borderBox = true,
        children = {detailScroll, effectsBottomBar},
    }

    previewCol, previewSlot = _makePreview(ability)

    -- In embedded mode the preview column is rehomed inside a floating overlay
    -- that sits pinned to the right edge of the body row. A thin tab lives
    -- inside the overlay at its left edge; clicking the tab grows or shrinks
    -- the overlay width between PREVIEW_TAB_WIDTH (collapsed) and PREVIEW_WIDTH
    -- (open). `clip = true` hides the preview column when the overlay is
    -- collapsed so it doesn't bleed past the tab. In fullscreen mode the
    -- preview column sits in the flex row directly (original behavior).
    local bodyChildren
    if embedded then
        -- Hover lives on the chevron label (not the full-height tab) so the
        -- tooltip anchors to the small centered label rather than the tall
        -- tab strip. The default tooltip position (valign="bottom",
        -- halign="center") then sits just below the chevron, at cursor
        -- height, instead of at the screen bottom.
        previewTabLabel = gui.Label{
            text = "<",
            fontSize = 32,
            bold = true,
            color = "@fgStrong",
            width = "auto",
            height = "auto",
            halign = "center",
            valign = "center",
            hover = function(element)
                if previewHost == nil then return end
                local open = previewHost.data.previewOpen == true
                element.tooltip = gui.Tooltip(open and "Hide Preview" or "Show Preview")(element)
            end,
        }

        previewTab = gui.Panel{
            classes = {"nae-preview-tab"},
            id = "previewTab",
            width = LAYOUT.PREVIEW_TAB_WIDTH,
            height = "100%",
            flow = "vertical",
            halign = "left",
            valign = "top",
            bgcolor = "@bgAlt",
            hpad = 0,
            vpad = 8,
            borderBox = true,
            click = function(element)
                if previewHost == nil then return end
                local open = not (previewHost.data.previewOpen == true)
                previewHost.data.previewOpen = open
                local previewW = open and LAYOUT.PREVIEW_WIDTH or LAYOUT.PREVIEW_TAB_WIDTH
                previewHost.width = previewW
                -- Shrink the detail column by the same amount so the form
                -- reflows instead of being covered by the expanding preview.
                if detailCol ~= nil then
                    detailCol.width = string.format("100%%-%d", navWidth + previewW + 8)
                end
                if previewTabLabel ~= nil then
                    previewTabLabel.text = open and ">" or "<"
                end
                -- Refresh preview content on open so it reflects edits made
                -- while the overlay was collapsed.
                if open and previewSlot ~= nil then
                    previewSlot:FireEvent("refreshPreview")
                end
            end,
            children = { previewTabLabel },
        }

        -- In embedded mode the preview host is a flex sibling of detailCol
        -- (not floating) so growing its width physically reflows the detail
        -- column. `clip = true` hides the 440px-wide previewCol child when
        -- the host is collapsed to PREVIEW_TAB_WIDTH.
        previewHost = gui.Panel{
            classes = {"nae-preview-overlay"},
            id = "previewOverlay",
            halign = "left",
            valign = "top",
            width = LAYOUT.PREVIEW_TAB_WIDTH,
            height = "100%",
            flow = "horizontal",
            bgcolor = "@bg",
            -- bgimage is required for `clip` to take effect; the engine uses
            -- the bgimage as the clip mask. Without it, previewCol (440 wide)
            -- bleeds past the host's collapsed 28px footprint and the edge of
            -- "Preview" / the ability card peeks through next to the tab.
            bgimage = true,
            clipHidden = true,
            borderBox = true,
            clip = true,
            data = { previewOpen = false },
            children = { previewTab, previewCol },
        }

        bodyChildren = { navCol, detailCol, previewHost }
    else
        bodyChildren = { navCol, detailCol, previewCol }
    end

    local bodyRow = gui.Panel{
        id = "bodyRow",
        width = "100%",
        height = string.format("100%%-%d", LAYOUT.TITLE_HEIGHT + 12),
        flow = "horizontal",
        halign = "left",
        valign = "top",
        bgcolor = "clear",
        borderBox = true,
        children = bodyChildren,
    }

    local advancedSubtitle = gui.Label{
        classes = {"nae-subtitle-label"},
        text = "Ability Editor",
    }
    local function Regenerate() return AbilityEditor.GenerateEditor(ability, opts) end
    local function GetRoot() return rootPanel end
    local advancedTabs = #views > 0 and ViewTabs(ability, views, "advanced", GetRoot, Regenerate) or nil
    local advancedDivider = gui.MCDMDivider{
        layout = "line",
        width = "100%",
        bmargin = 6,
    }
    local titleStrip = gui.Panel{
        classes = {"nae-title-strip"},
        children = {
            gui.Label{
                classes = {"nae-title-label"},
                text = ability.name or "(unnamed ability)",
                refreshAbility = function(element)
                    element.text = ability.name or "(unnamed ability)"
                end,
            },
            advancedSubtitle,
            advancedTabs,
        },
    }

    rootPanel = gui.Panel{
        classes = {"nae-root"},
        id = "abilityEditorRoot",
        -- Cascade: cached ThemeEngine base + DS-specific rules
        -- (theme tokens resolved via MergeTokens, no recompute on each open).
        -- The engine flattens nested arrays at the cascade root.
        styles = { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(_editorStyles()) },
        width = "100%",
        height = "100%",
        halign = "center",
        valign = "center",
        flow = "vertical",
        borderBox = true,
        -- 2px hpad/vpad to inset children clear of the 2px border. borderBox
        -- accounts for padding but NOT borderWidth (Style.lua:95), so 100%-
        -- width children would otherwise compute against the outer box and
        -- the border would overdraw their edges (visible bleed on the title
        -- divider and the Add Behavior button at the panel bottom).
        hpad = 2,
        vpad = 2,
        -- Chrome (bgcolor, bgimage, borderWidth, borderColor, cornerRadius)
        -- comes from the nae-root cascade rule so @-tokens resolve through
        -- MergeStyles. Inline @-token strings would not be theme-aware.
        data = {
            ability = ability,
            selectedSectionId = sections[1].id,
            --the ability dialog shows the subtitle and tab toggle in its title bar.
            headerParts = HeaderParts({ titleStrip, advancedDivider }, bodyRow, ability.name or "(unnamed ability)", "Ability Editor", #views > 0 and function()
                return ViewToggle(ability, views, "advanced", GetRoot, Regenerate)
            end or nil),
        },
        -- Behaviour-driven preview invalidation. EditorItem change handlers
        -- on behaviours that surface fields on the preview card (currently
        -- ActivatedAbilityPowerRollBehavior) call
        -- element:FireEventOnParents("refreshAbilityPreview"), which bubbles
        -- up to here. We feed it through the existing 150ms debounce so
        -- multiple rapid events (e.g. a structural change that touches
        -- several fields) coalesce into a single rebuild.
        refreshAbilityPreview = function(element)
            _schedulePreviewRefresh()
        end,
        children = {
            titleStrip,
            advancedDivider,
            bodyRow,
        },
    }

    -- Initial selection + initial preview render.
    selectSection(sections[1].id)
    if previewSlot ~= nil then
        previewSlot:FireEvent("refreshPreview")
    end

    -- Entry modal: show on first edit of a newly created ability. The flag
    -- is set by the patched ActivatedAbility.Create and is transient (_tmp_
    -- prefix = not serialized). Clearing it here prevents the modal from
    -- re-appearing if GenerateEditor is called again on the same object.
    if ability:try_get("_tmp_isNewAbility", false) then
        ability._tmp_isNewAbility = false
        -- Rebuild callback: after applying a template/duplicate, the editor
        -- panels need to be reconstructed because dropdowns and inputs bake
        -- their initial values at creation time. We replace rootPanel in its
        -- parent (the mainFormPanel from ShowEditActivatedAbilityDialog).
        local function rebuildEditor()
            local parent = rootPanel.parent
            if parent ~= nil then
                parent.children = {
                    AbilityEditor.GenerateEditor(ability, opts),
                }
            end
        end
        -- Schedule the modal to appear after the panel is attached to the
        -- tree (ShowModal needs the root to exist).
        dmhub.Schedule(0, function()
            if mod.unloaded then return end
            AbilityEditor.ShowEntryModal(ability, rootPanel, rebuildEditor)
        end)
    end

    return rootPanel
end
