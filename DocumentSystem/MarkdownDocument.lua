local mod = dmhub.GetModLoading()

---@class MarkdownDocument:CustomDocument
--- @field new fun(o?: table): MarkdownDocument
--- @field _tmp_styleDirty? boolean Editor only: the stylesheet changed since the last save; read with try_get.
MarkdownDocument = RegisterGameType("MarkdownDocument", "CustomDocument")
MarkdownDocument.vscroll = false
-- Id of the JournalStylesheet that re-skins this document. `false` = built-in
-- default skin. (false is the codebase sentinel for an optional id; a nil
-- default does NOT register a readable field, so reads would throw. Confirmed
-- by Task 1, which hit the same constraint with parentId.)
-- Auto-serialized; round-trips through document upload.
MarkdownDocument.styleSheetId = false
MarkdownDocument.acceptsRichTagDrops = true

-- Backslash escapes, CommonMark style: "\*" shows a literal *, "\[" a literal [,
-- and so on for any ASCII punctuation (the engine's MarkdownParser drops the
-- backslash when it renders). The Lua scanners below (spoilers, rich tags, the
-- seamless editor's decorations) mask escaped pairs first so an escaped
-- character never reads as markup. A mask keeps every byte offset: "\X" becomes
-- "\15" plus a letter or digit standing for X, two bytes for two bytes. It stays
-- plain ASCII so masked text can go through the engine's regex (C# strings) and
-- come back intact, and \15 never occurs in real text. "\\" masks as a pair
-- too, so "\\*" is a backslash then a real *.
local g_escapeMaskOf = {}
local g_escapeUnmaskOf = {}
do
    local punctuation = "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"
    local codes = "ABCDEFGHIJKLMNOPQRSTUVWXYZ012345"
    for i = 1, #punctuation do
        local c = punctuation:sub(i, i)
        local code = codes:sub(i, i)
        g_escapeMaskOf[c] = "\15" .. code
        g_escapeUnmaskOf[code] = "\\" .. c
    end
end

--- Masks every backslash escape in text (same byte length), so pattern scans
--- skip escaped characters. Undo with MarkdownDocument.UnmaskEscapes.
--- @param text string
--- @return string
function MarkdownDocument.MaskEscapes(text)
    if string.find(text, "\\", 1, true) == nil then
        return text
    end
    return (text:gsub("\\(%p)", g_escapeMaskOf))
end

--- Restores the escapes MarkdownDocument.MaskEscapes masked.
--- @param text string
--- @return string
function MarkdownDocument.UnmaskEscapes(text)
    if string.find(text, "\15", 1, true) == nil then
        return text
    end
    return (text:gsub("\15([A-Z0-5])", g_escapeUnmaskOf))
end

--- Escapes text so the journal shows it exactly as written: every character
--- that could start markup is backslash-escaped, and the line-start markers
--- (headings, bullets, quotes, tables, rules, ???, :::, + Title, 1.) are
--- defused. Line breaks are kept. For importing plain text.
--- @param text string
--- @return string
function MarkdownDocument.EscapeText(text)
    local lines = {}
    for line in (text .. "\n"):gmatch("(.-)\n") do
        --anywhere in a line: backslashes before punctuation, emphasis,
        --links/tags/checkboxes, spoilers, code, TMP tags, and the :< :>
        --justification markers. A lone _ or ~ is ordinary text; only doubled
        --ones are markup.
        line = line:gsub("\\(%p)", "\\\\%1")
        line = line:gsub("[%*%[%]{}`<]", "\\%0")
        --every character of a run of two or more ("___" would otherwise
        --leave a live "__" behind).
        line = line:gsub("__+", function(run) return (run:gsub("_", "\\_")) end)
        line = line:gsub("~~+", function(run) return (run:gsub("~", "\\~")) end)
        line = line:gsub(":>", "\\:>")
        --line starts: whatever follows the leading spaces.
        local indent, rest = line:match("^(%s*)(.*)$")
        if rest:match("^[#>|+%-]") or rest:match("^%?%?%?") or rest:match("^:::") then
            rest = "\\" .. rest
        elseif rest:match("^%d+[%.%)] ") then
            rest = rest:gsub("^(%d+)([%.%)])", "%1\\%2")
        end
        lines[#lines + 1] = indent .. rest
    end
    return table.concat(lines, "\n")
end

local g_markdownStyle = gui.MarkdownStyle {
    ["#  "] = "<size=200%><b>", ["/#  "] = "</b></size>",
    ["# "] = "<size=200%><b>", ["/# "] = "</b></size>",
    ["## "] = "<size=180%><b>", ["/## "] = "</b></size>",
    ["### "] = "<size=160%><b>", ["/### "] = "</b></size>",
    ["#### "] = "<size=140%><b>", ["/#### "] = "</b></size>",
    ["##### "] = "<size=120%><b>", ["/##### "] = "</b></size>",
    --backtick code spans. The engine default is <mspace=2em>, which puts
    --every glyph on a huge fixed advance and renders code as
    --s p r e a d  o u t letters. Any mspace value is still a fixed grid,
    --so we drop monospace emulation entirely: code reads as a soft gold
    --tint at normal spacing. (True monospace needs a mono font face at
    --the engine level - flagged upstream.)
    ["`"] = "<color=#c8a45aCC>",
    ["/`"] = "</color>",
}

-- =============================================================================
-- Journal Stylesheets (Plan 1: data model + cascade resolver)
-- A JournalStylesheet re-skins a journal's structural typography (base) and
-- defines named inline/block classes. Stylesheets inherit via parentId, diff-
-- merging down to g_defaultSkin (the built-in root that mirrors today's look).
-- =============================================================================

---@class JournalStylesheet: GameType
--- @field new fun(o?: table): JournalStylesheet
--- @field id string Key of this row in its data table; SetAndUploadTableItem sets it.
JournalStylesheet = RegisterGameType("JournalStylesheet")
JournalStylesheet.tableName = "journalStyles"
JournalStylesheet.name = "New Stylesheet"
JournalStylesheet.parentId = false
-- base/classes default to shared empty tables ONLY as type defaults; Create()
-- always assigns fresh per-instance tables so instances never alias.
JournalStylesheet.base = {}
JournalStylesheet.classes = {}

function JournalStylesheet.Create()
    return JournalStylesheet.new{
        name = "New Stylesheet",
        base = {},
        classes = {},
    }
end

-- The built-in default skin. Values mirror today's g_markdownStyle so a journal
-- with no stylesheet (or one that overrides nothing) renders exactly as it does
-- now. Heading sizes are stored as percentages of body, matching the existing
-- <size=NNN%> markup. The book-faithful "Print" values from the IDML live in a
-- separate authored stylesheet (later plan), NOT here -- the default must stay
-- non-breaking. font names are validated engine faces (gui.availableFonts).
local g_defaultSkin = {
    headings = {
        [1] = { sizePct = 200, font = nil, color = nil, weight = "bold", caps = nil, tracking = 0, spaceBefore = 0, spaceAfter = 0 },
        [2] = { sizePct = 180, font = nil, color = nil, weight = "bold", caps = nil, tracking = 0, spaceBefore = 0, spaceAfter = 0 },
        [3] = { sizePct = 160, font = nil, color = nil, weight = "bold", caps = nil, tracking = 0, spaceBefore = 0, spaceAfter = 0 },
        [4] = { sizePct = 140, font = nil, color = nil, weight = "bold", caps = nil, tracking = 0, spaceBefore = 0, spaceAfter = 0 },
        [5] = { sizePct = 120, font = nil, color = nil, weight = "bold", caps = nil, tracking = 0, spaceBefore = 0, spaceAfter = 0 },
        [6] = { sizePct = 120, font = nil, color = nil, weight = "bold", caps = nil, tracking = 0, spaceBefore = 0, spaceAfter = 0 },
    },
    body    = { font = nil, color = nil, sizePct = 100, lineHeight = nil, paragraphSpacing = nil, firstLineIndent = 0 },
    bullet  = { glyph = false, glyphFont = nil, color = nil, indent = 0, hangingIndent = 0, spacing = 0 },
    ordered = { color = nil, indent = 0, hangingIndent = 0, spacing = 0 },
    quote   = { font = nil, color = nil, bgcolor = nil, bold = false, italic = false, justify = nil, barColor = nil, inset = 0 },
    -- secret.color: DM-only `{...}` text. Unset leaves it to the engine's own pale default.
    secret  = { color = nil },
    rule    = { image = nil, color = nil, thickness = 1, margin = 0 },
    link    = { color = nil, underline = true },
    -- page.margin (optional, px): symmetric inner padding insetting content from
    -- the page edges. Unset/0 = edge-to-edge (default).
    page    = { bgcolor = false },
    blocks  = {
        powerRoll     = { box = {}, inner = {} },
        -- header: text styling for a table's header row. Applied only when
        -- the table DECLARES a header with a |---| separator row (GFM); the
        -- first row of a separator-less table keeps the legacy look, so
        -- existing documents are unaffected. sizePct is % of body text --
        -- deliberately modest so headers read as headings without towering
        -- over their rows.
        table         = { box = {}, inner = {}, header = { bold = true, sizePct = 105, color = nil } },
        rollableTable = { box = {}, inner = {}, header = { bold = true, sizePct = 105, color = nil } },
        collapse      = { box = {}, inner = {} },
    },
    embed   = { box = {} },
    button  = { box = {}, text = {} },
}

-- Read-only accessor (deep copy) so callers/tests cannot mutate the canonical
-- default. DeepCopy is a global utility used throughout the codebase.
function JournalStylesheet.DefaultSkin()
    return DeepCopy(g_defaultSkin)
end

-- =============================================================================
-- Task 2: Cascade resolver (inheritance + memoization + cycle defense)
-- =============================================================================

-- Deep-merge child over parent for one base-skin sub-section (e.g. body, a
-- single heading level). Child keys win; keys absent in child inherit parent.
local function MergeSection(parent, child)
    local out = {}
    if type(parent) == "table" then
        for k, v in pairs(parent) do out[k] = v end
    end
    if type(child) == "table" then
        for k, v in pairs(child) do out[k] = v end
    end
    return out
end

-- Merge a full base skin: parent is fully-populated, child is sparse (only the
-- keys it overrides). headings is per-level; other sections merge as a unit.
local function MergeSkin(parent, child)
    child = child or {}
    local out = {}
    -- headings: merge each level 1..6 individually
    out.headings = {}
    local ph = (parent and parent.headings) or {}
    local ch = child.headings or {}
    for level = 1, 6 do
        out.headings[level] = MergeSection(ph[level], ch[level])
    end
    -- single-section keys
    for _, key in ipairs({"body", "bullet", "ordered", "quote", "secret", "rule", "link", "page", "embed", "button"}) do
        out[key] = MergeSection(parent and parent[key], child[key])
    end
    -- blocks: per-block-type box merge (each block type has its own box override)
    out.blocks = {}
    local pblk = (parent and parent.blocks) or {}
    local cblk = child.blocks or {}
    for _, btype in ipairs({"powerRoll", "table", "rollableTable", "collapse"}) do
        out.blocks[btype] = {
            box    = MergeSection((pblk[btype] or {}).box,    (cblk[btype] or {}).box),
            inner  = MergeSection((pblk[btype] or {}).inner,  (cblk[btype] or {}).inner),
            header = MergeSection((pblk[btype] or {}).header, (cblk[btype] or {}).header),
        }
    end
    return out
end

-- Merge class dictionaries: child class entries override parent entries by name.
-- Within a class, text/box sub-tables merge child-over-parent.
-- Every returned entry is a fresh table so callers cannot corrupt stored objects.
local function MergeClasses(parent, child)
    local out = {}
    parent = parent or {}
    child = child or {}
    for name, cls in pairs(parent) do
        out[name] = { kind = cls.kind, text = MergeSection(cls.text, nil), box = MergeSection(cls.box, nil) }
    end
    for name, cls in pairs(child) do
        local base = out[name]
        if type(base) == "table" then
            out[name] = { kind = cls.kind or base.kind, text = MergeSection(base.text, cls.text), box = MergeSection(base.box, cls.box) }
        else
            out[name] = { kind = cls.kind, text = MergeSection(cls.text, nil), box = MergeSection(cls.box, nil) }
        end
    end
    return out
end

-- Build the inheritance chain from a stylesheet up to (but not including) the
-- default root, outermost-ancestor-first. Defends against cycles with a visited
-- set; a detected cycle is logged once and the chain is truncated there.
local g_loggedStylesheetCycles = {}
local function BuildChain(id)
    local chain = {}
    local visited = {}
    local tbl = dmhub.GetTable(JournalStylesheet.tableName) or {}
    local cur = id
    while cur do  -- a falsy parentId (the `false` no-parent sentinel) stops the walk
        if visited[cur] then
            if not g_loggedStylesheetCycles[cur] then
                g_loggedStylesheetCycles[cur] = true
                print("JOURNAL_STYLESHEET:: parentId cycle detected at " .. tostring(cur))
            end
            break
        end
        visited[cur] = true
        local sheet = tbl[cur]
        if sheet == nil then break end
        chain[#chain + 1] = sheet
        cur = sheet:try_get("parentId")
    end
    -- chain is [self, parent, grandparent, ...]; reverse to root-first
    local rev = {}
    for i = #chain, 1, -1 do rev[#rev + 1] = chain[i] end
    return rev
end

local g_resolveCache = {}

---@class ResolvedStylesheet
---@field base table
---@field classes table

--- ResolveStylesheet is a callable table so that ClearCache can be attached as
--- a field. Call it as ResolveStylesheet(id) or ResolveStylesheet.ClearCache().
---
--- Resolve a stylesheet id to a fully-merged { base, classes }. nil/unknown id
--- returns the default skin with empty classes. Result is memoized per id.
ResolveStylesheet = setmetatable({}, {
    --- @param id string|nil
    --- @return ResolvedStylesheet
    __call = function(self, id)
        local key = id or "@default"
        local cached = g_resolveCache[key]
        if cached ~= nil then return cached end

        -- Default: a fresh, fully-populated copy of the default skin. MergeSkin
        -- always builds new tables, so we never hand back (and cache) the raw
        -- g_defaultSkin reference, which must stay immutable. This is also the
        -- graceful fallthrough for a falsy id (nil / the `false` sentinel) AND
        -- for a truthy-but-unknown id whose chain comes back empty.
        local base = MergeSkin(g_defaultSkin, nil)
        local classes = {}
        if id then
            local chain = BuildChain(id)
            for _, sheet in ipairs(chain) do
                base = MergeSkin(base, sheet:try_get("base"))
                classes = MergeClasses(classes, sheet:try_get("classes"))
            end
        end

        local result = { base = base, classes = classes }
        g_resolveCache[key] = result
        return result
    end,
})

function ResolveStylesheet.ClearCache()
    g_resolveCache = {}
end

-- A page's styleSheetId when it should keep the built-in skin even though the
-- game has a default stylesheet. It names no stylesheet, so it resolves to the
-- built-in skin on any client, including one that predates the default.
JournalStylesheet.plainId = "@plain"

-- The Director's default for the whole game: the stylesheet every journal page
-- without one of its own is drawn in. "" = none, the built-in skin.
JournalStylesheet.defaultSetting = setting{
    id = "journal:defaultstylesheet",
    description = "Default Journal Stylesheet",
    help = "The stylesheet used by every journal page that has not chosen its own. A page can still pick a different one, or Plain.",
    editor = "dropdown",
    default = "",
    storage = "game",
    section = "game",
    classes = {"dmonly"},
    enumCalc = function()
        local result = {}
        for k, sheet in unhidden_pairs(dmhub.GetTable(JournalStylesheet.tableName) or {}) do
            result[#result + 1] = { value = k, text = sheet.name or "Unnamed" }
        end
        table.sort(result, function(a, b) return a.text < b.text end)
        table.insert(result, 1, { value = "", text = "None (plain)" })
        return result
    end,
}

-- The game's default stylesheet, or nil when there is none or it has been deleted.
--- @return JournalStylesheet|nil
function JournalStylesheet.Default()
    local id = JournalStylesheet.defaultSetting:Get()
    if type(id) ~= "string" or id == "" then
        return nil
    end
    local sheet = (dmhub.GetTable(JournalStylesheet.tableName) or {})[id]
    if sheet == nil or sheet:try_get("hidden", false) then
        return nil
    end
    return sheet
end

--- Resolve this document's stylesheet: its own, else the game's default, else
--- the built-in skin. The default is for journal pages only -- a Campaign
--- Tracker note is a MarkdownDocument too, in its own table, and keeps its look.
--- @return ResolvedStylesheet
function MarkdownDocument:GetResolvedStylesheet()
    local id = self.styleSheetId
    if not id and self.tableName == CustomDocument.tableName then
        --the setting holds the id; Default() says whether it still names a stylesheet.
        if JournalStylesheet.Default() ~= nil then
            id = JournalStylesheet.defaultSetting:Get()
        end
    end
    return ResolveStylesheet(id)
end

-- Dropdown options for choosing a page's stylesheet, sorted by name. The first
-- entry (id "") is "none of its own": the game's default, or the built-in skin
-- when there is no default. With a default set, Plain is offered as a way out.
function JournalStylesheet.PickerOptions()
    local default = JournalStylesheet.Default()
    local result = {}
    local tbl = dmhub.GetTable(JournalStylesheet.tableName) or {}
    for k, sheet in unhidden_pairs(tbl) do
        result[#result + 1] = { id = k, text = sheet.name or "Unnamed" }
    end
    table.sort(result, function(a, b) return a.text < b.text end)
    if default ~= nil then
        table.insert(result, 1, { id = JournalStylesheet.plainId, text = "Plain" })
        table.insert(result, 1, { id = "", text = string.format("Game default (%s)", default.name or "Unnamed") })
    else
        table.insert(result, 1, { id = "", text = "Default" })
    end
    return result
end

-- =============================================================================
-- Stylesheet CRUD (Task 2: editor UI)
-- =============================================================================

function JournalStylesheet.CreateNew()
    return JournalStylesheet.Create()
end

-- Forward-declared so JournalStyleEditor_SetData can call it before its
-- definition below.
local JournalStyleEditor_BuildForm

-- Build the read-only "showcase" markdown for the stylesheet editor preview:
-- a fixed base + built-in-block sample, then a sample per named class.
local function BuildShowcaseContent(sheet)
    local lines = {
        "# Chapter Title",
        "## Section Heading",
        "Body paragraph text showing the body color and the page background.",
        "### Sub-heading",
        "- First bullet item",
        "- Second bullet item",
        "1. First numbered item",
        "2. Second numbered item",
        "#### Smaller Heading",
        "> A read-aloud style blockquote line.",
        "",
        "---",
        "",
        "##### Power Roll",
        "|Might Test: Might",
        "| You fail.",
        "| You succeed at a cost.",
        "| You succeed.",
        "",
        "|Column A|Column B|",
        "|---|---|",
        "|a1|b1|",
        "|a2|b2|",
        "",
        "+ A Collapse Section",
        "Content inside the collapse section.",
    }
    local classNames = {}
    for name, _ in pairs(sheet:try_get("classes") or {}) do classNames[#classNames + 1] = name end
    table.sort(classNames)
    if #classNames > 0 then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "###### Classes"
        for _, name in ipairs(classNames) do
            local cls = sheet.classes[name]
            if cls.kind == "block" then
                lines[#lines + 1] = "::: " .. name
                lines[#lines + 1] = "Block class '" .. name .. "' sample."
                lines[#lines + 1] = ":::"
            else
                lines[#lines + 1] = "Inline: {." .. name .. " sample text}"
            end
        end
    end
    return table.concat(lines, "\n")
end

-- Test hook.
MarkdownDocument.__BuildShowcaseContent = BuildShowcaseContent

-- SetData fetches the entry and (re)builds the editor form. Re-resolving on
-- each field change keeps displayed (inherited) values current.
local function JournalStyleEditor_SetData(tableName, formPanel, previewDoc, previewPanel, id)
    local sheet = (dmhub.GetTable(tableName) or {})[id]
    if sheet == nil then
        formPanel.children = {}
        previewDoc.styleSheetId = false
        previewDoc:SetTextContent("")
        previewPanel:FireEventTree("refreshDocument", previewDoc)
        return
    end
    formPanel.data.sheetid = id
    previewDoc.styleSheetId = id
    local upload = function()
        dmhub.SetAndUploadTableItem(tableName, sheet)
    end
    JournalStyleEditor_BuildForm(sheet, upload, formPanel)
end

function JournalStylesheet.CreateEditor()
    local formPanel = gui.Panel{
        vscroll = true, flow = "vertical", pad = 20, borderBox = true,
        width = "50%", height = "100%",
        data = { sheetid = "" },
    }
    local previewDoc = MarkdownDocument.new{ content = "", annotations = {}, styleSheetId = false }
    local previewPanel = gui.Panel{
        vscroll = true, flow = "vertical", borderBox = true,
        width = "50%-8", height = "100%", lmargin = 8, hpad = 16, vpad = 12,
        previewDoc:DisplayPanel{ width = "100%", height = "auto" },
    }
    -- Let BuildForm reach the preview so class add/remove/rename regenerates it.
    formPanel.data.previewDoc = previewDoc
    formPanel.data.previewPanel = previewPanel

    local root = gui.Panel{
        -- Fixed width, left-aligned: the Compendium host places this editor in a
        -- horizontal flow next to an auto-width list panel. A "100%" root would
        -- claim the whole parent and push the preview half off the right edge, so
        -- use a fixed width like the other compendium editors (e.g. Conditions).
        flow = "horizontal", width = 1200, height = "100%", halign = "left",
        data = {
            SetData = function(tableName, id)
                JournalStyleEditor_SetData(tableName, formPanel, previewDoc, previewPanel, id)
            end,
        },
        formPanel,
        previewPanel,
    }
    return root
end

-- Form row helpers (shared by base-skin and class editors). Each returns a panel.
local function JSE_TextRow(label, value, onset)
    return gui.Panel{ classes = {"formStackedRow"},
        gui.Label{ classes = {"formStacked"}, text = label },
        gui.Input{ classes = {"formStacked"}, text = value or "",
            change = function(element) onset(element.text) end },
    }
end

local function JSE_ColorRow(label, value, onset)
    return gui.Panel{ classes = {"formStackedRow"},
        gui.Label{ classes = {"formStacked"}, text = label },
        gui.ColorPicker{ value = value or "white", width = 24, height = 24, valign = "center",
            -- element.value is a Color userdata; the renderer needs a hex string.
            -- Color.tostring gives "#RRGGBBAA"; pass strings through unchanged.
            confirm = function(element)
                local v = element.value
                if type(v) == "userdata" then v = (v --[[@as Color]]).tostring end
                onset(v)
            end },
    }
end

local function JSE_NumberRow(label, value, onset)
    return gui.Panel{ classes = {"formStackedRow"},
        gui.Label{ classes = {"formStacked"}, text = label },
        gui.Input{ classes = {"formStacked"}, text = (value ~= nil and tostring(value)) or "",
            change = function(element)
                local n = tonumber(element.text)
                onset(n)
            end },
    }
end

local function JSE_CheckRow(label, value, onset)
    return gui.Panel{ classes = {"formStackedRow"},
        gui.Check{ value = value == true, text = label,
            change = function(element) onset(element.value == true) end },
    }
end

local function JSE_DropdownRow(label, options, idChosen, onset)
    return gui.Panel{ classes = {"formStackedRow"},
        gui.Label{ classes = {"formStacked"}, text = label },
        gui.Dropdown{ classes = {"formStacked"}, options = options, idChosen = idChosen or "",
            change = function(element) onset(element.idChosen) end },
    }
end

JournalStyleEditor_BuildForm = function(sheet, upload, panel)
    local children = {}

    -- Name
    children[#children+1] = JSE_TextRow("Name:", sheet.name, function(v)
        sheet.name = v; upload()
    end)

    -- Parent (inheritance). Options are all OTHER stylesheets plus "(No parent)".
    local parentOptions = { { id = "", text = "(No parent)" } }
    for k, other in unhidden_pairs(dmhub.GetTable(sheet.tableName or "journalStyles") or {}) do
        if k ~= panel.data.sheetid then
            parentOptions[#parentOptions+1] = { id = k, text = other.name or "Unnamed" }
        end
    end
    children[#children+1] = JSE_DropdownRow("Inherits from:", parentOptions,
        sheet.parentId or "", function(v)
            sheet.parentId = (v ~= "" and v) or false
            ResolveStylesheet.ClearCache()
            upload()
        end)

    -- Resolve once for display of inherited values.
    local resolvedBase = ResolveStylesheet(panel.data.sheetid).base

    local function ownBaseSection(key)
        sheet.base = sheet.base or {}
        sheet.base[key] = sheet.base[key] or {}
        return sheet.base[key]
    end
    local function ownHeading(level)
        sheet.base = sheet.base or {}
        sheet.base.headings = sheet.base.headings or {}
        sheet.base.headings[level] = sheet.base.headings[level] or {}
        return sheet.base.headings[level]
    end

    local weightOptions = {
        { id = "regular", text = "Regular" },
        { id = "bold", text = "Bold" },
        { id = "black", text = "Black" },
    }
    local capsOptions = {
        { id = "", text = "None" },
        { id = "smallcaps", text = "Small Caps" },
        { id = "allcaps", text = "All Caps" },
    }

    -- Headings 1-6 (curated: size, color, weight, caps)
    for level = 1, 6 do
        local rh = (resolvedBase.headings or {})[level] or {}
        children[#children+1] = gui.Label{ classes = {"formStacked"}, text = string.format("Heading %d", level) }
        children[#children+1] = JSE_NumberRow("  Size %:", rh.sizePct, function(n)
            ownHeading(level).sizePct = n; upload()
        end)
        children[#children+1] = JSE_ColorRow("  Color:", rh.color, function(c)
            ownHeading(level).color = c; upload()
        end)
        children[#children+1] = JSE_DropdownRow("  Weight:", weightOptions, rh.weight or "bold", function(v)
            ownHeading(level).weight = v; upload()
        end)
        children[#children+1] = JSE_DropdownRow("  Caps:", capsOptions, rh.caps or "", function(v)
            ownHeading(level).caps = (v ~= "" and v) or nil; upload()
        end)
    end

    -- Body (curated: color)
    children[#children+1] = gui.Label{ classes = {"formStacked"}, text = "Body" }
    children[#children+1] = JSE_ColorRow("  Color:", (resolvedBase.body or {}).color, function(c)
        ownBaseSection("body").color = c; upload()
    end)

    -- Page (curated: bgcolor)
    children[#children+1] = gui.Label{ classes = {"formStacked"}, text = "Page" }
    children[#children+1] = JSE_ColorRow("  Background:", (resolvedBase.page or {}).bgcolor, function(c)
        ownBaseSection("page").bgcolor = c; upload()
    end)

    -- Built-in block frames (auto-applied by syntax; no author class).
    local blockTypes = {
        { key = "powerRoll",     label = "Power roll" },
        { key = "table",         label = "Table" },
        { key = "rollableTable", label = "Rollable table (header)" },
        { key = "collapse",      label = "Collapse section" },
    }
    local function ownBlockBox(bkey)
        sheet.base = sheet.base or {}
        sheet.base.blocks = sheet.base.blocks or {}
        sheet.base.blocks[bkey] = sheet.base.blocks[bkey] or {}
        sheet.base.blocks[bkey].box = sheet.base.blocks[bkey].box or {}
        return sheet.base.blocks[bkey].box
    end
    local function ownBlockInner(bkey)
        sheet.base = sheet.base or {}
        sheet.base.blocks = sheet.base.blocks or {}
        sheet.base.blocks[bkey] = sheet.base.blocks[bkey] or {}
        sheet.base.blocks[bkey].inner = sheet.base.blocks[bkey].inner or {}
        return sheet.base.blocks[bkey].inner
    end
    local function ownBlockHeader(bkey)
        sheet.base = sheet.base or {}
        sheet.base.blocks = sheet.base.blocks or {}
        sheet.base.blocks[bkey] = sheet.base.blocks[bkey] or {}
        sheet.base.blocks[bkey].header = sheet.base.blocks[bkey].header or {}
        return sheet.base.blocks[bkey].header
    end
    children[#children+1] = gui.Label{ classes = {"formStacked"}, text = "Blocks" }
    for _, bt in ipairs(blockTypes) do
        local rbox = (((resolvedBase.blocks or {})[bt.key]) or {}).box or {}
        children[#children+1] = gui.Label{ classes = {"formStacked"}, text = "  " .. bt.label }
        children[#children+1] = JSE_ColorRow("    Background:", rbox.bgcolor, function(c)
            ownBlockBox(bt.key).bgcolor = c; upload()
        end)
        children[#children+1] = JSE_NumberRow("    Border:", rbox.border, function(n)
            ownBlockBox(bt.key).border = n; upload()
        end)
        children[#children+1] = JSE_ColorRow("    Border color:", rbox.borderColor, function(c)
            ownBlockBox(bt.key).borderColor = c; upload()
        end)
        children[#children+1] = JSE_NumberRow("    Corner radius:", rbox.cornerRadius, function(n)
            ownBlockBox(bt.key).cornerRadius = n; upload()
        end)
        children[#children+1] = JSE_NumberRow("    Padding:", rbox.pad, function(n)
            ownBlockBox(bt.key).pad = n; upload()
        end)
        local rinner = (((resolvedBase.blocks or {})[bt.key]) or {}).inner or {}
        children[#children+1] = JSE_ColorRow("    Inner background:", rinner.bgcolor, function(c)
            ownBlockInner(bt.key).bgcolor = c; upload()
        end)
        children[#children+1] = JSE_ColorRow("    Inner text:", rinner.color, function(c)
            ownBlockInner(bt.key).color = c; upload()
        end)
        if bt.key == "table" or bt.key == "rollableTable" then
            children[#children+1] = JSE_ColorRow("    Alt row tint:", rinner.altcolor, function(c)
                ownBlockInner(bt.key).altcolor = c; upload()
            end)
            --header row text styling (applies when a |---| separator row
            --declares the table's first row a header).
            local rheader = (((resolvedBase.blocks or {})[bt.key]) or {}).header or {}
            children[#children+1] = JSE_CheckRow("    Header bold", rheader.bold ~= false, function(b)
                ownBlockHeader(bt.key).bold = b; upload()
            end)
            children[#children+1] = JSE_NumberRow("    Header size %:", rheader.sizePct, function(n)
                ownBlockHeader(bt.key).sizePct = n; upload()
            end)
            children[#children+1] = JSE_ColorRow("    Header color:", rheader.color, function(c)
                ownBlockHeader(bt.key).color = c; upload()
            end)
        end
    end

    -- Bullet (curated: glyph, color)
    children[#children+1] = gui.Label{ classes = {"formStacked"}, text = "Bullet" }
    children[#children+1] = JSE_TextRow("  Glyph:", (resolvedBase.bullet or {}).glyph, function(v)
        ownBaseSection("bullet").glyph = (v ~= "" and v) or false; upload()
    end)
    children[#children+1] = JSE_ColorRow("  Color:", (resolvedBase.bullet or {}).color, function(c)
        ownBaseSection("bullet").color = c; upload()
    end)

    -- Named classes (curated). Operate on this sheet's OWN classes table.
    sheet.classes = sheet.classes or {}
    children[#children+1] = gui.Label{ classes = {"formStacked"}, text = "Classes" }

    local kindOptions = {
        { id = "inline", text = "Inline {.name text}" },
        { id = "block", text = "Block :::name:::" },
    }

    -- Stable, sorted iteration so the form does not reorder under the user.
    local classNames = {}
    for name,_ in pairs(sheet.classes) do classNames[#classNames+1] = name end
    table.sort(classNames)

    for _, name in ipairs(classNames) do
        local cls = sheet.classes[name]
        cls.text = cls.text or {}
        cls.box = cls.box or {}

        -- Show the syntax the author actually types: {.name} for inline, :::name for block.
        local syntaxLabel = (cls.kind == "block") and (":::" .. name) or ("{." .. name .. "}")
        children[#children+1] = gui.Label{ classes = {"formStacked"}, text = "  " .. syntaxLabel }

        -- Rename: moves the key.
        children[#children+1] = JSE_TextRow("    Name:", name, function(v)
            v = string.lower(trim(v))
            if v ~= "" and v ~= name and sheet.classes[v] == nil then
                sheet.classes[v] = sheet.classes[name]
                sheet.classes[name] = nil
                upload()
                JournalStyleEditor_BuildForm(sheet, upload, panel)  -- rebuild with new key
            end
        end)
        children[#children+1] = JSE_DropdownRow("    Kind:", kindOptions, cls.kind or "inline", function(v)
            cls.kind = v; upload()
        end)
        children[#children+1] = JSE_ColorRow("    Text color:", cls.text.color, function(c)
            cls.text.color = c; upload()
        end)
        children[#children+1] = JSE_DropdownRow("    Text weight:", {
            { id = "regular", text = "Regular" }, { id = "bold", text = "Bold" }, { id = "black", text = "Black" },
        }, cls.text.weight or "regular", function(v) cls.text.weight = v; upload() end)
        children[#children+1] = JSE_CheckRow("    Italic", cls.text.italic, function(b)
            cls.text.italic = b; upload()
        end)
        -- Block box fields (shown always; only used when kind == "block")
        children[#children+1] = JSE_ColorRow("    Box bg:", cls.box.bgcolor, function(c)
            cls.box.bgcolor = c; upload()
        end)
        children[#children+1] = JSE_NumberRow("    Box border:", cls.box.border, function(n)
            cls.box.border = n; upload()
        end)
        children[#children+1] = JSE_ColorRow("    Box border color:", cls.box.borderColor, function(c)
            cls.box.borderColor = c; upload()
        end)
        children[#children+1] = JSE_NumberRow("    Box corner radius:", cls.box.cornerRadius, function(n)
            cls.box.cornerRadius = n; upload()
        end)
        children[#children+1] = JSE_NumberRow("    Box padding:", cls.box.pad, function(n)
            cls.box.pad = n; upload()
        end)
        children[#children+1] = gui.Button{ text = "Delete class: " .. name, width = "auto", height = 24,
            click = function()
                sheet.classes[name] = nil
                upload()
                JournalStyleEditor_BuildForm(sheet, upload, panel)
            end }
    end

    children[#children+1] = gui.Button{ text = "Add class", width = "auto", height = 28,
        click = function()
            local n, i = "class", 1
            while sheet.classes[n] ~= nil do i = i + 1; n = "class" .. i end
            sheet.classes[n] = { kind = "inline", text = {}, box = {} }
            upload()
            JournalStyleEditor_BuildForm(sheet, upload, panel)
        end }

    panel.children = children

    -- Live preview: regenerate the showcase content for this sheet and refresh.
    -- (Base-skin/frame/color edits re-render via the journalStyles monitor that
    -- every DisplayPanel carries; class add/remove/rename rebuilds the form, so
    -- regenerating here picks up new/removed class samples.)
    if panel.data.previewDoc ~= nil then
        panel.data.previewDoc:SetTextContent(BuildShowcaseContent(sheet))
        if panel.data.previewPanel ~= nil then
            panel.data.previewPanel:FireEventTree("refreshDocument", panel.data.previewDoc)
        end
    end
end

-- =============================================================================
-- Skin -> inline markup (Plan 2). A live spike showed gui.MarkdownStyle swaps do
-- not restyle headings/bullets, but inline TMP markup renders reliably. So we
-- inject skin-derived markup per line. The DEFAULT skin is tuned so this is a
-- visual no-op (unstyled journals render exactly as before).
-- =============================================================================

-- Resolve an optional color value (literal hex or @token) to a hex string, or
-- nil if unset. ThemeEngine.ResolveTokens turns "@danger" into "#rrggbb".
local function SkinColor(c)
    if c == nil or c == false or c == "" then return nil end
    return ThemeEngine.ResolveTokens(c)
end

-- Apply a box "frame" to a container panel: clears the frame props first (so a
-- reused cached panel keeps no stale frame and an empty box is a no-op), then
-- applies any set props. Same vocabulary as the callout-box render.
local function ApplyBlockFrame(panel, box)
    box = box or {}
    local ss = panel.selfStyle
    ss.bgimage = nil
    ss.bgcolor = nil
    ss.borderImage = nil
    ss.border = nil
    ss.borderColor = nil
    ss.cornerRadius = nil
    ss.pad = nil
    ss.borderBox = nil
    if box.bgcolor then ss.bgimage = "panels/square.png"; ss.bgcolor = SkinColor(box.bgcolor) end
    if box.bgimage then ss.bgimage = box.bgimage end
    if box.borderImage then ss.borderImage = box.borderImage end
    if box.border then ss.border = box.border end
    if box.borderColor then ss.borderColor = SkinColor(box.borderColor) end
    if box.cornerRadius then ss.cornerRadius = box.cornerRadius end
    if box.pad then ss.pad = box.pad; ss.borderBox = true end
end

-- Test hook.
MarkdownDocument.__ApplyBlockFrame = ApplyBlockFrame

-- Theme a blockquote panel from the `quote` skin. The blockquote's bg + left
-- accent bar come from the {"panel","blockQuote"} theme class; setting selfStyle
-- overrides the class. Clears to nil when unset so an unstyled blockquote reverts
-- to the theme (the bar GEOMETRY stays from the class -- only its color changes).
-- Called every render because the blockquote panel is cached and reused.
local function ApplyQuoteFrame(panel, quote)
    quote = quote or {}
    local ss = panel.selfStyle
    local bg = SkinColor(quote.bgcolor)
    if bg then
        ss.bgimage = "panels/square.png"; ss.bgcolor = bg
    else
        ss.bgimage = nil; ss.bgcolor = nil
    end
    ss.borderColor = SkinColor(quote.barColor) or nil
    ss.hpad = (type(quote.inset) == "number" and quote.inset > 0) and quote.inset or nil
end
MarkdownDocument.__ApplyQuoteFrame = ApplyQuoteFrame

-- Apply a stylesheet's inner block styling to a built-in block's inner content
-- (power-roll tier rows, collapse body). Mirrors ApplyBlockFrame: re-runs every
-- render, no-ops when inner is unset so default (dark) rendering is preserved, and
-- restores defaults on a reused panel when inner is later cleared.
--
-- The inner darkness is NOT an inline background: every inner element carries the
-- engine "uiblur" (dark frosted-glass) class. So we strip uiblur and paint our own
-- opaque background on every non-root, non-label descendant panel, and set the
-- label text color.
--
-- NOTE: this is used for power roll and collapse, whose inner elements are plain
-- markdown-created panels. TABLES are styled differently -- a gui.Table colors its
-- rows from theme class-selectors during its own layout, so external painting does
-- not stick; tables use the Table's own `styles` instead (see TableInnerStyles and
-- the table render branch).
-- blockType is one of "powerRoll" | "collapse" (kept for call-site symmetry).
local function ApplyBlockInner(panel, inner, blockType)
    inner = inner or {}
    local bg  = inner.bgcolor and SkinColor(inner.bgcolor) or nil
    local txt = inner.color   and SkinColor(inner.color)   or nil
    local active = (bg ~= nil) or (txt ~= nil)
    local function visit(el, isRoot)
        if el == nil then return end
        local cls; pcall(function() cls = el.classes end)
        local ss; pcall(function() ss = el.selfStyle end)
        local isLabel = cls and table.contains(cls, "label")
        local paintsBg = (not isRoot) and (not isLabel)
        if ss then
            if active then
                pcall(function() el:SetClass("uiblur", false) end)
                if paintsBg and bg then ss.bgimage = "panels/square.png"; ss.bgcolor = bg end
                if isLabel and txt then ss.color = txt end
            else
                -- inactive: restore the default dark glass and clear what we set
                pcall(function() el:SetClass("uiblur", true) end)
                if paintsBg then ss.bgimage = nil; ss.bgcolor = nil end
                if isLabel then ss.color = nil end
            end
        end
        local kids; pcall(function() kids = el.children end)
        if kids then for _, c in ipairs(kids) do visit(c, false) end end
    end
    visit(panel, true)
end

-- Test hook.
MarkdownDocument.__ApplyBlockInner = ApplyBlockInner

-- Build instance style overrides for a gui.Table from a block's inner config.
-- A gui.Table colors its rows from the theme's row/oddRow/evenRow/headerRow
-- selectors during its own layout (so painting rows from outside does not stick).
-- The Table's `styles` DO apply -- but only when set at construction; the setter
-- rejects post-construction updates. So the table render branch passes these into
-- the constructor and rebuilds the Table when the inner config changes.
-- Returns nil when inner is unset (the Table keeps its default theme look).
-- Pass RAW values: the style system resolves color tokens/hex itself.
local function TableInnerStyles(inner)
    inner = inner or {}
    local function val(c) if c == nil or c == false or c == "" then return nil end return c end
    local bg  = val(inner.bgcolor)
    local txt = val(inner.color)
    local alt = val(inner.altcolor)
    if bg == nil and txt == nil and alt == nil then return nil end
    local styles = {}
    if bg then
        styles[#styles + 1] = { selectors = {"row", "headerRow"}, bgcolor = bg }
        styles[#styles + 1] = { selectors = {"row", "oddRow"},  bgcolor = bg }
        styles[#styles + 1] = { selectors = {"row", "evenRow"}, bgcolor = alt or bg }
    elseif alt then
        styles[#styles + 1] = { selectors = {"row", "evenRow"}, bgcolor = alt }
    end
    if txt then
        styles[#styles + 1] = { selectors = {"label"}, color = txt }
    end
    return styles
end
MarkdownDocument.__TableInnerStyles = TableInnerStyles

-- Signature of a block's inner config, to detect when a cached gui.Table must be
-- rebuilt (its styles can only be set at construction).
local function TableInnerSig(inner)
    inner = inner or {}
    return tostring(inner.bgcolor) .. ":" .. tostring(inner.color) .. ":" .. tostring(inner.altcolor)
end


-- TMP alignment values keyed by stylesheet value. justify -> TMP "justified".
local g_alignTMP = { left = "left", center = "center", right = "right", justify = "justified" }

-- Rich-tag types that are standalone embeds (framed by a stylesheet embed.box).
-- Inline widgets (dice/counter/checkbox/bar/macro/timer/sound/reminder/setting/
-- fishing) are intentionally excluded -- they often sit next to text.
local g_standaloneEmbedTags = {
    encounter = true, image = true, party = true,
    follower = true, scene = true, map = true,
}

-- Wrap a built line in a paragraph-level <align> tag when align is recognized.
-- Unset/unknown -> content unchanged (no tag), so the default skin is a no-op.
-- The closing </align> resets alignment for the next line (prevents bleed).
local function SkinAlign(align, content)
    local v = g_alignTMP[align]
    if v == nil then return content end
    return string.format("<align=%s>%s</align>", v, content)
end

-- Lazily-built lookup of valid font ids from gui.availableFonts (the faces
-- configured for this build). Built on first use so it is ready even if the
-- font list populates after this file loads.
local g_fontSet = nil
local function FontAvailable(id)
    if g_fontSet == nil then
        g_fontSet = {}
        for _, f in ipairs(gui.availableFonts or {}) do g_fontSet[f] = true end
    end
    return g_fontSet[id] == true
end

-- Wrap content in a per-span <font> tag when `font` is a valid available id.
-- Unset/unknown -> content unchanged (no tag), so the default skin is a no-op
-- and an unavailable id falls back to the default face (never leaks a literal
-- tag). The closing </font> resets the face for the next line (no bleed).
local function SkinFont(font, content)
    if type(font) == "string" and font ~= "" and FontAvailable(font) then
        return string.format("<font=\"%s\">%s</font>", font, content)
    end
    return content
end
MarkdownDocument.__SkinFont = SkinFont

-- Build the open/close markup pair for a heading level from its skin entry, and
-- return the (possibly case-transformed) content.
local function SkinHeadingMarkup(h, content)
    h = h or {}
    local open, close = "", ""
    if h.sizePct and h.sizePct ~= 100 then
        open = open .. string.format("<size=%d%%>", h.sizePct)
        close = "</size>" .. close
    end
    -- weight: "bold" or "black" both map to <b> (TMP has no separate black face
    -- in the current font catalog); "regular" emits nothing.
    if h.weight == "bold" or h.weight == "black" then
        open = open .. "<b>"
        close = "</b>" .. close
    end
    local tracking = h.tracking or 0
    if tracking ~= 0 then
        -- InDesign tracking is 1/1000 em; TMP <cspace> takes em. -20 -> -0.02em.
        open = open .. string.format("<cspace=%.3fem>", tracking / 1000)
        close = "</cspace>" .. close
    end
    local color = SkinColor(h.color)
    if color then
        open = open .. string.format("<color=%s>", color)
        close = "</color>" .. close
    end
    if h.caps == "allcaps" then
        content = string.upper(content)
    elseif h.caps == "smallcaps" then
        open = open .. "<smallcaps>"
        close = "</smallcaps>" .. close
    end
    return SkinAlign(h.align, SkinFont(h.font, open .. content .. close))
end

-- Wrap a body line per the body skin. Only emits markup for explicitly-set,
-- non-default values so the default skin stays a visual no-op.
local function SkinBodyMarkup(body, content)
    body = body or {}
    local open, close = "", ""
    local color = SkinColor(body.color)
    if color then
        open = open .. string.format("<color=%s>", color)
        close = "</color>" .. close
    end
    -- line-height: percent of the line's font size. Unset or 100 = no tag, so
    -- the default skin stays a visual no-op. Wrapped + closed so it does not
    -- bleed into adjacent heading lines that set no line-height.
    if body.lineHeight and body.lineHeight ~= 100 then
        open = open .. string.format("<line-height=%d%%>", body.lineHeight)
        close = "</line-height>" .. close
    end
    -- first-line indent (px). Positive indents the first visual line via a
    -- horizontal space; negative is a hanging indent (wrapped lines pushed in,
    -- matching SkinBulletMarkup). 0/nil = no markup.
    local fli = body.firstLineIndent or 0
    if fli > 0 then
        open = open .. string.format("<space=%dpx>", fli)
    elseif fli < 0 then
        open = string.format("<indent=%dpx>", -fli) .. open
        close = close .. "</indent>"
    end
    return SkinAlign(body.align, SkinFont(body.font, open .. content .. close))
end

-- Always a real glyph, never the typed marker: the engine only bullets a bare "* " (our tags hide it), never "- ".
local function SkinBulletMarkup(bullet, defmarker, content, bodyColor, bodyFont)
    bullet = bullet or {}
    local glyph = bullet.glyph
    if glyph == nil or glyph == false or glyph == "" then glyph = "\u{2022}" end
    local bodyCol = SkinColor(bodyColor)
    -- Marker uses its own color if set, else the body text color so it stays as
    -- readable as the item text.
    local markerColor = SkinColor(bullet.color) or bodyCol
    local indent = bullet.indent or 0
    local prefix
    if markerColor then
        prefix = string.format("<color=%s>%s</color>", markerColor, glyph)
    else
        prefix = glyph
    end
    -- Item text inherits the body color so list items read the same as body
    -- paragraphs. Default skin (body color unset) emits no tag -> unchanged.
    local body = content
    if bodyCol then
        body = string.format("<color=%s>%s</color>", bodyCol, content)
    end
    --Hanging indent so wrapped lines sit under the text, as the engine's own "* " bullet does.
    --Skipped with a skin indent: TMP indents don't nest, so this would override it.
    local sep, closeSep = " ", ""
    if indent == 0 then
        sep, closeSep = "<indent=0.8em>", "</indent>"
    end
    local line = SkinFont(bullet.font or bodyFont, prefix .. sep .. body .. closeSep)
    if indent ~= 0 then
        line = string.format("<indent=%dpx>%s</indent>", indent, line)
    end
    return SkinAlign(bullet.align, line)
end

-- Ordered list item. `marker` is the literal "N." token. Default = unchanged.
local function SkinOrderedMarkup(ordered, marker, content, bodyColor, bodyFont)
    ordered = ordered or {}
    local bodyCol = SkinColor(bodyColor)
    -- Marker uses its own color if set, else the body text color (readable).
    local markerColor = SkinColor(ordered.color) or bodyCol
    local indent = ordered.indent or 0
    local prefix
    if markerColor then
        prefix = string.format("<color=%s>%s</color>", markerColor, marker)
    else
        prefix = marker
    end
    -- Item text inherits the body color (default skin: unset -> no tag).
    local body = content
    if bodyCol then
        body = string.format("<color=%s>%s</color>", bodyCol, content)
    end
    local line = SkinFont(ordered.font or bodyFont, prefix .. " " .. body)
    if indent ~= 0 then
        line = string.format("<indent=%dpx>%s</indent>", indent, line)
    end
    return SkinAlign(ordered.align, line)
end

-- Wrap blockquote body text per the quote skin (color/italic). Default skin
-- (no color, italic=false) returns the text unchanged.
local function SkinQuoteText(quote, content)
    quote = quote or {}
    if type(content) ~= "string" then return content end
    local open, close = "", ""
    local color = SkinColor(quote.color)
    if color then open = open .. string.format("<color=%s>", color); close = "</color>" .. close end
    if quote.italic == true then open = open .. "<i>"; close = "</i>" .. close end
    return SkinFont(quote.font, open .. content .. close)
end

-- Test hook.
MarkdownDocument.__SkinQuoteText = SkinQuoteText

-- Set of heading levels (1..5) that have a rule (weight > 0), or nil if none.
-- Returns nil when NO level has a rule, enabling the fast-path single-label render.
-- Level 6 is excluded: ApplySkinToText renders it as body text, not a heading.
local function HeadingRuleLevels(skin)
    local out = nil
    local hs = (skin and skin.headings) or {}
    for n = 1, 5 do
        local r = (hs[n] or {}).rule
        if r and (r.weight or 0) > 0 then out = out or {}; out[n] = true end
    end
    return out
end

-- True if the resolved skin sets a recognized align on any text element
-- (headings 1..5, body, bullet, ordered). Used to widen block text labels so
-- short lines have room to align.
local function SkinUsesAlign(skin)
    if skin == nil then return false end
    local function has(sec) return sec ~= nil and g_alignTMP[sec.align] ~= nil end
    if has(skin.body) or has(skin.bullet) or has(skin.ordered) then return true end
    local hs = skin.headings or {}
    for n = 1, 5 do if has(hs[n]) then return true end end
    return false
end

-- Build/refresh a thin rule panel from a heading entry's `rule` sub-table.
-- `panel` is a reused gui.Panel (or nil to create a new one). Returns the panel.
local function BuildHeadingRulePanel(panel, h)
    h = h or {}
    local r = h.rule or {}
    panel = panel or gui.Panel { valign = "top", borderBox = true }
    local ss = panel.selfStyle
    ss.bgimage = "panels/square.png"
    ss.bgcolor = SkinColor(r.color) or SkinColor(h.color)  -- nil -> no override
    ss.height = r.weight or 1
    local indent = r.indent or 0
    ss.width = indent > 0 and string.format("100%%-%d", indent * 2) or "100%"
    ss.lmargin = indent
    ss.rmargin = indent
    ss.tmargin = r.offset or 0          -- heading -> rule gap
    ss.bmargin = h.spaceAfter or 0      -- rule -> body gap (spaceAfter moves here)
    return panel
end

-- Split a text run at ruled heading lines. Returns a list of
-- { text=..., ruleLevel=n_or_nil } entries; each entry whose ruleLevel is
-- non-nil ended at (and includes) a heading of that level. The trailing
-- remainder is its own entry with ruleLevel=nil. A single leading newline is
-- stripped from non-first trailing segments so the blank markdown separator
-- line between a heading and the next paragraph does not double the rule
-- panel bmargin gap.
local function SplitRunAtRuledHeadings(text, ruledLevels)
    local segments = {}
    local accum = {}
    local start = 1
    while true do
        local nl = string.find(text, "\n", start, true)
        local line
        if nl == nil then
            line = string.sub(text, start)
        else
            line = string.sub(text, start, nl - 1)
        end
        accum[#accum + 1] = line
        local hashes = string.match(line, "^(#+) ")
        if hashes ~= nil and #hashes >= 1 and #hashes <= 5 and ruledLevels[#hashes] then
            local segText = table.concat(accum, "\n")
            -- Strip one leading newline from non-first segments: the blank markdown
            -- separator line between a previous rule panel and this paragraph is
            -- accounted for by bmargin, so stripping it keeps spacing consistent.
            if #segments > 0 and string.sub(segText, 1, 1) == "\n" then
                segText = string.sub(segText, 2)
            end
            segments[#segments + 1] = {
                text = segText,
                ruleLevel = #hashes,
            }
            accum = {}
        end
        if nl == nil then break end
        start = nl + 1
    end
    if #accum > 0 then
        local segText = table.concat(accum, "\n")
        -- Strip one leading newline when this follows a ruled heading: the blank
        -- markdown line between heading and body is accounted for by bmargin.
        if #segments > 0 and string.sub(segText, 1, 1) == "\n" then
            segText = string.sub(segText, 2)
        end
        -- Do not emit a trailing segment whose text is empty (e.g. run ends with
        -- a newline immediately after the last ruled heading).
        if segText ~= "" then
            segments[#segments + 1] = { text = segText, ruleLevel = nil }
        end
    end
    return segments
end

-- Test hook for unit tests (mirrors __SkinClassTextMarkup pattern).
MarkdownDocument.__SplitRunAtRuledHeadings = SplitRunAtRuledHeadings

-- Returns true if `text` contains at least one line that is a heading at a
-- level present in ruledLevels (levels 1..5 only). Used as a cheap per-token
-- gate so runs with no ruled heading stay on the fast path even when the skin
-- has a heading rule configured.
local function TextHasRuledHeading(text, ruledLevels)
    local start = 1
    while true do
        local nl = string.find(text, "\n", start, true)
        local line
        if nl == nil then
            line = string.sub(text, start)
        else
            line = string.sub(text, start, nl - 1)
        end
        local hashes = string.match(line, "^(#+) ")
        if hashes ~= nil and #hashes >= 1 and #hashes <= 5 and ruledLevels[#hashes] then
            return true
        end
        if nl == nil then break end
        start = nl + 1
    end
    return false
end

-- Build inline TMP markup from a class's `text` block. Mirrors SkinHeadingMarkup
-- but covers the full class-text vocabulary (italic/underline/strike/mark). An
-- empty/nil block returns the content unchanged. `font` is intentionally not
-- emitted (needs imported faces; deferred to the asset pack, as in Plan 2).
local function SkinClassTextMarkup(t, content)
    t = t or {}
    local open, close = "", ""
    if t.size and t.size ~= 100 then
        open = open .. string.format("<size=%d%%>", t.size); close = "</size>" .. close
    end
    if t.weight == "bold" or t.weight == "black" then
        open = open .. "<b>"; close = "</b>" .. close
    end
    if t.italic == true then open = open .. "<i>"; close = "</i>" .. close end
    if t.underline == true then open = open .. "<u>"; close = "</u>" .. close end
    if t.strike == true then open = open .. "<s>"; close = "</s>" .. close end
    local tracking = t.tracking or 0
    if tracking ~= 0 then
        open = open .. string.format("<cspace=%.3fem>", tracking / 1000)
        close = "</cspace>" .. close
    end
    if t.mark == true then
        open = open .. ThemeEngine.ResolveTokens("<mark=@fg>"); close = "</mark>" .. close
    end
    local color = SkinColor(t.color)
    if color then
        open = open .. string.format("<color=%s>", color); close = "</color>" .. close
    end
    if t.caps == "allcaps" then
        content = string.upper(content)
    elseif t.caps == "smallcaps" then
        open = open .. "<smallcaps>"; close = "</smallcaps>" .. close
    end
    return SkinFont(t.font, open .. content .. close)
end

-- Test hook.
MarkdownDocument.__SkinClassTextMarkup = SkinClassTextMarkup

-- A vertical gap rendered inside a single TMP label: a blank line sized to n px.
-- Returns nil for non-positive n so callers can skip inserting a line.
local function SkinGapLine(n)
    if type(n) ~= "number" or n <= 0 then return nil end
    return string.format("<size=%dpx> </size>", n)
end

-- Style the visible text of links so they stand out from body copy. Opt-in:
-- only fires when the skin sets link.color, so the default skin and any sheet
-- that leaves `link` unset keep the engine's native link look (backward-safe).
-- The engine still parses and resolves the link target; we only wrap the display
-- span inside the brackets, leaving the (target) and click/hover behaviour intact.
-- Handles [display](target) and the bare [Label] shorthand. Injected markup
-- contains no brackets, so the bare-bracket pass skips spans the first pass
-- already styled (detected via the embedded <color= tag). An image (![alt](url))
-- is left alone so its alt text is not turned into a link.
local function ColorizeLinks(content, link)
    if type(content) ~= "string" or content == "" then return content end
    link = link or {}
    local color = SkinColor(link.color)
    if color == nil then return content end
    --escaped brackets (\[) are text, not links.
    content = MarkdownDocument.MaskEscapes(content)
    local open = string.format("<color=%s>", color)
    local close = "</color>"
    if link.underline ~= false then
        open = open .. "<u>"
        close = "</u>" .. close
    end
    local function wrap(inner)
        if inner == "" or string.find(inner, "<color=", 1, true) ~= nil then
            return nil
        end
        return open .. inner .. close
    end
    -- [display](target): style display, keep target. Skip image syntax (![..](..)).
    content = content:gsub("(!?)(%b[])(%b())", function(bang, disp, target)
        if bang == "!" then return nil end
        local styled = wrap(disp:sub(2, -2))
        if styled == nil then return nil end
        return "[" .. styled .. "]" .. target
    end)
    -- bare [Label]: remaining balanced single-bracket spans. The (!?) prefix
    -- keeps image alt text ([..] right after a !) from being matched on its own.
    -- A bare link uses the bracket text as BOTH the display and the target, so
    -- styling it in place would corrupt the target. Emit the explicit
    -- [display](target) form instead, keeping the untouched label as the target.
    content = content:gsub("(!?)(%b[])", function(bang, disp)
        if bang == "!" then return nil end
        local label = disp:sub(2, -2)
        local styled = wrap(label)
        if styled == nil then return nil end
        return "[" .. styled .. "](" .. label .. ")"
    end)
    return MarkdownDocument.UnmaskEscapes(content)
end

-- Test hook.
MarkdownDocument.__ColorizeLinks = ColorizeLinks

--The page's body ink, with the default sheet's fallback in one place: every site that
--paints text onto a repainted page has to agree on it, and g_defaultSkin.body.color is
--nil, so a sheet that repaints the page but leaves body text alone resolves to nothing.
local function SkinBodyInk(base)
    return SkinColor(((base or {}).body or {}).color) or "#241f17"
end

local function SecretSkinColor(base)
    base = base or {}
    local explicit = SkinColor((base.secret or {}).color)
    if explicit ~= nil then return explicit end
    --Only sheets that repaint the page need this; the engine's pale default suits dark chrome.
    if SkinColor((base.page or {}).bgcolor) == nil then return nil end
    local ink = SkinBodyInk(base)
    --Dimmed, so it still reads as "players cannot see this".
    if ink:match("^#%x%x%x%x%x%x$") then return ink .. "aa" end
    return ink
end

--The engine's fixed pale `{...}` colour yields only to a colour tag INSIDE the braces.
--Closed and reopened at each newline: the caller styles line by line, so an open tag leaks.
--
--`depth` carries brace state in and out, so a caller that has ALREADY split the text can
--feed it one line at a time and still colour a secret spanning several of them. Called on
--a whole string without it, the result is byte-for-byte what it always was.
local function ColorizeSecrets(text, color, depth)
    depth = depth or 0
    if color == nil or type(text) ~= "string" or text == "" then return text, depth end
    --escaped braces (\{) are text, not secrets.
    text = MarkdownDocument.MaskEscapes(text)
    --A continuation line carries no brace of its own but still needs the colour.
    if depth == 0 and string.find(text, "{", 1, true) == nil then return MarkdownDocument.UnmaskEscapes(text), depth end

    local open = string.format("<color=%s>", color)
    local out = {}
    if depth > 0 then out[#out + 1] = open end
    local pos = 1
    while true do
        local idx = string.find(text, "[{}\n]", pos)
        if idx == nil then
            out[#out + 1] = string.sub(text, pos)
            break
        end
        out[#out + 1] = string.sub(text, pos, idx - 1)

        local c = string.sub(text, idx, idx)
        if c == "{" then
            local nextChar = string.sub(text, idx + 1, idx + 1)
            --The marker must stay flush against the brace or the engine stops seeing the span.
            local marker = nil
            if nextChar == "#" then
                marker = "#"
            elseif nextChar == ":" then
                --{:Language: ...} -- the marker runs to the closing colon, but only
                --within this line and this span: an unbounded search runs past the
                --closing brace and claims the next colon in ordinary prose (a time
                --of day, say), dimming text that was never secret.
                local stop = string.find(text, "[\n}]", idx + 2)
                local close = string.find(text, ":", idx + 2, true)
                if close ~= nil and (stop == nil or close < stop) then
                    marker = string.sub(text, idx + 1, close)
                end
            elseif nextChar ~= "!" and nextChar ~= "." then
                marker = ""
            end

            if depth == 0 and marker ~= nil then
                depth = 1
                out[#out + 1] = "{" .. marker .. open
                pos = idx + 1 + #marker
                goto continue
            end

            if depth > 0 then depth = depth + 1 end
            out[#out + 1] = c
        elseif c == "}" and depth > 0 then
            depth = depth - 1
            out[#out + 1] = (depth == 0) and "</color>}" or c
        elseif c == "\n" and depth > 0 then
            out[#out + 1] = "</color>\n" .. open
        else
            out[#out + 1] = c
        end

        pos = idx + 1
        ::continue::
    end

    if depth > 0 then out[#out + 1] = "</color>" end
    return MarkdownDocument.UnmaskEscapes(table.concat(out)), depth
end

MarkdownDocument.__ColorizeSecrets = ColorizeSecrets

local ApplySkinToText
ApplySkinToText = function(text, base, opts)
    if type(text) ~= "string" or text == "" then return text end
    base = base or {}
    local out = {}
    -- Split on \n with a manual string.find loop: this preserves empty lines
    -- between consecutive newlines and a possible empty final segment.
    local start = 1
    local lines = {}
    while true do
        local nl = string.find(text, "\n", start, true)
        if nl == nil then
            lines[#lines + 1] = string.sub(text, start)
            break
        end
        lines[#lines + 1] = string.sub(text, start, nl - 1)
        start = nl + 1
    end
    local bodyPS = (base.body or {}).paragraphSpacing
    local bodyColor = (base.body or {}).color
    local bodyFont = (base.body or {}).font
    local linkSkin = base.link
    --Secrets are coloured per line, below, rather than over the whole text up front:
    --the tag reopens after every newline, and a continuation line that starts with a
    --`<color=...>` tag no longer matches the heading/bullet/ordered patterns, so every
    --list item and heading inside a multi-line secret lost its skin and showed a bare
    --`-` or `#`. secretDepth carries the brace state from one line to the next.
    local secretColor = SecretSkinColor(base)
    local secretDepth = 0
    for _, line in ipairs(lines) do
        local hashes, hContent = string.match(line, "^(#+) (.*)$")
        local bmarker, bContent = string.match(line, "^([%-%*]) (.*)$")
        local onum, oContent = string.match(line, "^(%d+%.) (.*)$")
        if hashes ~= nil and #hashes >= 1 and #hashes <= 5 then
            hContent, secretDepth = ColorizeSecrets(hContent, secretColor, secretDepth)
            local h = (base.headings or {})[#hashes] or {}
            local before = SkinGapLine(h.spaceBefore)
            if before then out[#out + 1] = before end
            out[#out + 1] = SkinHeadingMarkup(h, hContent)
            local after = SkinGapLine(h.spaceAfter)
            local ruled = opts and opts.ruledLevels and opts.ruledLevels[#hashes]
            if after and not ruled then out[#out + 1] = after end
        elseif bmarker ~= nil then
            bContent, secretDepth = ColorizeSecrets(bContent, secretColor, secretDepth)
            out[#out + 1] = SkinBulletMarkup(base.bullet, bmarker, ColorizeLinks(bContent, linkSkin), bodyColor, bodyFont)
        elseif onum ~= nil then
            oContent, secretDepth = ColorizeSecrets(oContent, secretColor, secretDepth)
            out[#out + 1] = SkinOrderedMarkup(base.ordered, onum, ColorizeLinks(oContent, linkSkin), bodyColor, bodyFont)
        elseif line == "" then
            local gap = SkinGapLine(bodyPS)
            out[#out + 1] = gap or SkinBodyMarkup(base.body, line)
        else
            local body
            body, secretDepth = ColorizeSecrets(line, secretColor, secretDepth)
            out[#out + 1] = SkinBodyMarkup(base.body, ColorizeLinks(body, linkSkin))
        end
    end
    return table.concat(out, "\n")
end

-- Test hook (no _tmp_ needed; this is a class-level function reference).
MarkdownDocument.__ApplySkinToText = ApplySkinToText

-- Resolve inline {.name inner} spans to the named inline class's text markup.
-- Unknown names, or classes whose kind is not "inline", strip to bare `inner`
-- (graceful fallthrough -- never leave the literal {....} markers visible).
-- inner may not contain a literal "}" (the common authoring case); a span whose
-- inner needs a brace is not supported.
local function ApplyInlineClasses(text, classes)
    if type(text) ~= "string" or text == "" then return text end
    classes = classes or {}
    --escaped braces (\{.x }) are text, not class spans.
    text = MarkdownDocument.MaskEscapes(text)
    return MarkdownDocument.UnmaskEscapes((text:gsub("{%.([%w_%-]+) ([^}]*)}", function(name, inner)
        local cls = classes[name]
        if type(cls) == "table" and cls.kind == "inline" then
            return SkinClassTextMarkup(cls.text, inner)
        end
        return inner
    end)))
end

-- Test hook.
MarkdownDocument.__ApplyInlineClasses = ApplyInlineClasses

---@class RichTag: GameType
--- @field new fun(o?: table): RichTag
---@field pattern false|string
--- @field tag string The tag's keyword (e.g. "encounter"); each registered subtype sets it as its default.
--- @field identifier? string|false The suffix after the tag keyword in the document text, or false when there is none; set when the annotation is created.
RichTag = RegisterGameType("RichTag")
RichTag.pattern = false
RichTag.hasEdit = true
--Set by tags that stretch to fill their container (the fill bar).
--A "100%" child cannot resolve against an auto-width table cell, so such a cell gets a definite width.
RichTag.fillsCell = false

function RichTag.Create()
    return RichTag.new {}
end

function RichTag:GetDocument()
    return self:try_get("_tmp_document")
end

--Upload the document that owns this rich tag. options.success/options.failure
--(both optional) are forwarded to CustomDocument:Upload, which threads them
--through to SetAndUploadTableItem, so they report the ACTUAL async cloud-write
--result rather than "the call returned".
--
--This was historically a silent no-op when the tag had no _tmp_document (the
--field is only stamped when the owning journal is rendered in a document
--panel), which cost us an encounter edit made while the journal was closed.
--Now the owning document is found by scanning the documents table for this
--annotation when _tmp_document is missing (stamping it for next time), and
--every failure - including "no owning document" - reports via dmhub.CloudError
--even when the caller passes no handlers, so nothing is silently dropped.
--Returns the new updateid, or nil when no owning document could be found.
function RichTag:UploadDocument(options)
    options = options or {}

    local doc = self:try_get("_tmp_document")
    if doc == nil then
        local docsTable = dmhub.GetTable(CustomDocument.tableName) or {}
        for _, candidate in pairs(docsTable) do
            local annotations = candidate:try_get("annotations")
            if annotations ~= nil then
                for _, annotation in pairs(annotations) do
                    if rawequal(annotation, self) then
                        doc = candidate
                        break
                    end
                end
            end
            if doc ~= nil then
                break
            end
        end
        if doc ~= nil then
            self._tmp_document = doc
        end
    end

    if doc == nil then
        local message = string.format("RichTag:UploadDocument: no owning document found for %s tag; changes were NOT saved", tostring(self.typeName))
        dmhub.CloudError(message)
        print("ERROR:", message)
        if options.failure ~= nil then
            options.failure(message)
        end
        return nil
    end

    return doc:Upload(nil, {
        success = options.success,
        failure = function(message)
            local text = string.format("RichTag:UploadDocument: upload of document \"%s\" failed: %s", tostring(doc.description), tostring(message))
            dmhub.CloudError(text)
            print("ERROR:", text)
            if options.failure ~= nil then
                options.failure(message)
            end
        end,
    })
end

function RichTag.CreateDisplay(self)
    return gui.Panel {
        width = 10,
        height = 10,
    }
end

function RichTag.CreateEditor(self)
    return gui.Panel {
        width = 1,
        height = 1,
    }
end

function RichTag.GetColorFromToken(token)
    if token.stylingInfo ~= nil and token.stylingInfo.colorStack ~= nil and #token.stylingInfo.colorStack > 0 then
        return token.stylingInfo.colorStack[#token.stylingInfo.colorStack]
    end

    return nil
end

--- @type table<string, RichTag>
MarkdownDocument.RichTagRegistry = {}

--- @param info RichTag
function MarkdownDocument.RegisterRichTag(info)
    MarkdownDocument.RichTagRegistry[info.tag] = info
end

-- Rich-tag annotations are stored in doc.annotations keyed by the tag text (e.g.
-- "encounter:Boss"), and that key is serialized verbatim as a cloud/Firebase key.
-- Firebase rejects keys that are empty or contain any of . $ # [ ] / -- and a
-- single bad key fails the WHOLE module/document upload. [ and ] can't occur in
-- tag text (they delimit the tag), so the practical set to reject is . $ # / .
-- We guard at annotation-creation time so a bad key never enters doc.annotations;
-- the tag still renders, it just doesn't persist a stored annotation.
function MarkdownDocument.IsLegalAnnotationKey(key)
    if type(key) ~= "string" or key == "" then
        return false
    end
    return key:find("[%.%$#%[%]/]") == nil
end

--Add a ready-made tag (such as a dropped encounter) to this document under an
--unused name, and return that name. The caller then writes "[[name]]" into
--the text, and the page shows this tag there.
--- @param richTag RichTag
--- @param name string|nil Shown after the colon, e.g. the encounter's name. Characters that can't be saved are removed.
--- @return string key The tag name to write between [[ and ]].
function MarkdownDocument:AddRichTagAnnotation(richTag, name)
    --remove characters that break the tag syntax (: and |) or can't be saved
    --(see IsLegalAnnotationKey).
    local clean = string.trim((string.gsub(name or "", "[%.%$#/%[%]|:\r\n]", "")))
    if clean == "" then
        clean = "Untitled"
    end

    local annotations = self:try_get("annotations")
    if annotations == nil then
        annotations = {}
        self.annotations = annotations
    end

    --pick a name not already used in this document (adding 2, 3, ...) so the
    --new tag can't pick up another tag's data.
    local text = self:GetTextContent()
    local suffix = clean
    local index = 2
    while annotations[richTag.tag .. ":" .. suffix] ~= nil
        or string.find(text, "[[" .. richTag.tag .. ":" .. suffix .. "]]", 1, true) ~= nil do
        suffix = string.format("%s %d", clean, index)
        index = index + 1
    end

    local key = richTag.tag .. ":" .. suffix
    richTag.identifier = suffix
    richTag._tmp_document = self
    annotations[key] = richTag
    return key
end

--Page-aware widget palette: rich-tag widgets call this from refreshTag so
--their chrome matches the host sheet's page instead of the app theme.
--Opt-in by the sheet: returns nil unless the resolved stylesheet defines
--its own page background (page.bgcolor), so default-skin documents keep
--the engine look untouched. Widget-specific semantic colors (difficulty
--tiers etc.) are NOT part of the palette and stay as authored.
--Mirrors the precedence RichCheckbox established: the page color is the
--fill, the sheet's bullet color (its established accent, falling back to
--link then body) is the accent, and the body color is the ink.
function MarkdownDocument.PageSkinPalette(doc)
    if doc == nil then return nil end
    local ok, resolved = pcall(function() return doc:GetResolvedStylesheet() end)
    if not ok or resolved == nil then return nil end
    local base = resolved.base or {}
    local page = SkinColor((base.page or {}).bgcolor)
    if page == nil then return nil end

    local ink = SkinBodyInk(base)
    local accent = SkinColor((base.bullet or {}).color)
        or SkinColor((base.link or {}).color)
        or ink
    local link = SkinColor((base.link or {}).color) or accent

    --derive translucent tints from the ink; only #rrggbb colors can take
    --an alpha suffix, anything else is used as-is.
    local function tint(c, a)
        if type(c) == "string" and c:match("^#%x%x%x%x%x%x$") then
            return c .. a
        end
        return c
    end

    return {
        page = page,               --widget fill: sits on the page
        ink = ink,                 --primary text
        muted = tint(ink, "aa"),   --captions, secondary text
        border = tint(ink, "55"),  --widget borders
        hairline = tint(ink, "26"),--dividers
        wash = tint(ink, "14"),    --hover / chip fills
        accent = accent,
        link = link,
    }
end

--Style rules that repaint a dropdown (the closed box and its open menu) in a
--journal page's colors. Add them to a widget's styles; the open menu is drawn
--inside the widget, so these rules reach it too. Priority 60 is needed to beat
--the app theme's own dropdown rules, the highest of which is 55.
--- @param pal table A palette from MarkdownDocument.PageSkinPalette.
--- @return table[] styles
function MarkdownDocument.PageSkinDropdownStyles(pal)
    return {
        { selectors = {"dropdown"}, priority = 60, bgcolor = pal.page, borderColor = pal.border },
        { selectors = {"dropdown", "hover"}, priority = 60, bgcolor = pal.wash },
        { selectors = {"label", "dropdownLabel"}, priority = 60, color = pal.ink },
        { selectors = {"dropdownTriangle"}, priority = 60, bgcolor = pal.ink },
        { selectors = {"dropdownBorder"}, priority = 60, bgcolor = pal.page, borderColor = pal.border },
        { selectors = {"dropdownOption"}, priority = 60, bgcolor = pal.page, color = pal.ink },
        { selectors = {"dropdownOption", "hover"}, priority = 60, bgcolor = pal.wash, color = pal.ink },
        --Keep after the hover rule: on a tie the later rule wins, so a hovered
        --disabled option stays muted.
        { selectors = {"dropdownOption", "disabled"}, priority = 60, color = pal.muted },
    }
end

--Redaction hides text by drawing it in the same colour as its own highlight, so
--`ink` must feed both; the app theme's pale @fg leaves a washed-out bar on a page.
--A deterministic letter permutation, one per language. NOT cryptography and not meant
--to be -- the plaintext still reaches the client either way. It exists so that reading
--the glyphs back returns nothing: a bare font swap is a one-to-one substitution, and the
--face we use has a published key layout, so transliterating it returns the secret intact.
--Keyed on the language id, so each language is consistently its own cipher.
local g_cloakAlphabets = {}
local function CloakAlphabet(key)
    local cached = g_cloakAlphabets[key]
    if cached ~= nil then return cached end

    local letters = {}
    for n = 1, 26 do letters[n] = string.char(96 + n) end

    --A local LCG, seeded from the key: math.randomseed would perturb the global stream
    --the rest of the client draws from, and this must be stable across clients anyway.
    local seed = 5381
    for n = 1, #key do
        seed = (seed * 33 + string.byte(key, n)) % 4294967296
    end
    local function nextIndex(limit)
        seed = (seed * 1103515245 + 12345) % 2147483648
        return seed % limit + 1
    end

    for n = 26, 2, -1 do
        local j = nextIndex(n)
        letters[n], letters[j] = letters[j], letters[n]
    end

    local map = {}
    for n = 1, 26 do map[string.char(96 + n)] = letters[n] end
    g_cloakAlphabets[key] = map
    return map
end

--Substitute letters, leaving spacing, digits and punctuation alone so the line keeps the
--length and word shapes that make the font swap worth having. nil map = pass through.
local function CloakText(s, map)
    if map == nil or s == "" then return s end
    return (s:gsub("%a", function(ch)
        local lower = string.lower(ch)
        local sub = map[lower]
        if sub == nil then return ch end
        if ch == lower then return sub end
        return string.upper(sub)
    end))
end

local function StripSpoilers(text, ink)
    --escaped braces (\{) are text, not spoilers; restored on the way out.
    text = MarkdownDocument.MaskEscapes(text)
    local redact = ThemeEngine.ResolveTokens("<alpha=#FF><mark=@fg><color=@fg>")
    if ink ~= nil then
        redact = string.format("<alpha=#FF><mark=%s><color=%s>", ink, ink)
    end

    local result = ""
    local i, depth = 1, 0
    local markDepth = 0
    local markEnd = nil
    --Non-nil only inside a language span the reader cannot read, and only when the font
    --swap actually took (the blanking-bar fallback shows nothing to transliterate).
    local cloak = nil

    while true do
        local a, b, brace = text:find("([{}])", i)
        if not a then
            if depth == 0 then
                result = result .. CloakText(text:sub(i), cloak)
            end
            break
        end

        if depth == 0 and a > i then
            result = result .. CloakText(text:sub(i, a - 1), cloak)
        end

        if brace == "{" then
            if text:sub(a + 1, a + 1) == "!" and depth == 0 then
                markDepth = markDepth + 1
                b = b + 1
            elseif text:sub(a + 1, a + 1) == "#" and depth == 0 then
                if markDepth == 0 then
                    result = result .. redact
                    markEnd = "</color></mark>"
                end
                markDepth = markDepth + 1
                b = b + 1
            elseif text:sub(a + 1, a + 1) == ":" and depth == 0 then
                --start of a language.
                local x, y = text:find(":", a + 2)
                if x ~= nil then
                    b = y

                    markDepth = markDepth + 1
                    local langName = string.lower(text:sub(a + 2, x - 1))
                    local languages = dmhub.GetTable(Language.tableName) or {}
                    local bestScore = 0
                    local bestLanguage = nil
                    for langid, language in pairs(languages) do
                        local score = nil
                        local namelc = string.lower(language.name)
                        if namelc == langName then
                            score = 3
                        elseif string.starts_with(namelc, langName) then
                            score = 2
                        else
                            local speakerlc = string.lower(language.speakers)
                            if speakerlc == langName then
                                score = 1
                            elseif string.starts_with(speakerlc, langName) then
                                score = 0.5
                            elseif string.find(speakerlc, langName) ~= nil then
                                score = 0.3
                            end
                        end

                        if score ~= nil and score > bestScore then
                            bestScore = score
                            bestLanguage = language
                        end
                    end

                    local canSpeak = false
                    if bestLanguage ~= nil then
                        result = result .. string.format("(in %s) ", bestLanguage:DisplayName())

                        if not dmhub.isDM then
                            local token = dmhub.currentToken
                            if token ~= nil and token.properties:LanguagesKnown()[bestLanguage.id] then
                                canSpeak = true
                            end
                        end
                    end


                    if markDepth == 1 and not canSpeak then
                        --Guarded: an unavailable font id leaks the literal <font> tag into the text.
                        --The font is the language's script (Dwarvish runes, ...); availableFonts ids are lowercase.
                        local font = string.lower(bestLanguage ~= nil and bestLanguage:UnreadableFont() or Language.UnreadableFontForId(nil))
                        if FontAvailable(font) then
                            result = result .. string.format("<font=\"%s\">", font)
                            markEnd = "</font>"
                            --bestLanguage is nil when the {:Name:} does not resolve to a
                            --known language; canSpeak is false either way, so we still
                            --reach here. Key on the authored name so an unrecognised
                            --language is cloaked too, and consistently.
                            cloak = CloakAlphabet(bestLanguage ~= nil and bestLanguage.id or langName)
                        else
                            result = result .. redact
                            markEnd = "</color></mark>"
                        end
                    end
                end
            elseif text:sub(a + 1, a + 1) == "." and depth == 0 then
                -- Inline class span {.name text}: copy verbatim so the render-time
                -- ApplyInlineClasses pass (which has the resolved classes) handles
                -- it. Stripping here would lose the class for player view.
                --Inside an unreadable language span the inner text still has to be
                --cloaked, or a nested class span hands back the one thing it was hiding.
                --The {.name prefix and closing brace stay literal for ApplyInlineClasses.
                local function CloakInlineClass(span)
                    if cloak == nil then return span end
                    local prefix, inner = span:match("^(%{%.[%w_%-]+ )(.*)%}$")
                    if prefix == nil then return span end
                    return prefix .. CloakText(inner, cloak) .. "}"
                end

                local close = text:find("}", a + 1, true)
                if close ~= nil then
                    result = result .. CloakInlineClass(text:sub(a, close))
                    b = close
                else
                    result = result .. CloakInlineClass(text:sub(a))
                    b = #text
                end
            else
                depth = depth + 1
            end
        else --brace == "}"
            if depth > 0 then
                depth = depth - 1
            elseif markDepth > 0 then
                markDepth = markDepth - 1
                if markDepth == 0 and markEnd ~= nil then
                    result = result .. markEnd
                    markEnd = nil
                    cloak = nil
                end
            end
        end
        i = b + 1
    end

    return MarkdownDocument.UnmaskEscapes(result)
end

local g_hardwiredPowerTableList = {
    { preset = "|easy", tiers = {"You succeed on the task and incur a consequence.", "You succeed on the task.", "You succeed on the task with a reward."}, },
    { preset = "|medium", tiers = {"You fail the task.", "You succeed on the task and incur a consequence.", "You succeed on the task."}, },
    { preset = "|hard", tiers = {"You fail the task and incur a consequence.", "You fail the task.", "You succeed on the task."}, },
}

local g_hardwiredPowerTables = {}

for _,info in ipairs(g_hardwiredPowerTableList) do
    g_hardwiredPowerTables[info.preset] = info.tiers
end

local BreakdownRichTags
BreakdownRichTags = function(content, result, options, extraOutput)
    extraOutput = extraOutput or {}
    options = options or {}
    local isPlayer = options.player

    -- Opt-in source-position tracking for the editor's syntax highlighter (off for every
    -- render caller, so rendering is unaffected). Stamps the 1-based source line range each
    -- colorable token came from; the highlighter maps that back to character offsets. Purely
    -- additive. Not propagated into the recursive table-cell call (its lines are cell-relative),
    -- so cell-inner tokens stay unstamped and the highlighter simply skips them.
    local trackPositions = options.trackPositions
    local function StampLine(tok, firstLine, lastLine)
        if not trackPositions then return end
        tok.srcLine = firstLine
        tok.srcLineEnd = lastLine or firstLine
    end

    if isPlayer then
        content = StripSpoilers(content, options.inkColor)
    end

    local stylingInfo = options.stylingInfo or { colorStack = {} }

    local collapseNodes = {}

    result = result or {}
    content = content:gsub("\v", "\n") --replace vertical tabs with newlines.
    content = content:gsub("\r", "")
    local lines = string.split_allow_duplicates(content, '\n')

    local text = ""

    -- Source-line cursor for SyncPreviewScroll's content-aware scroll mapping (only
    -- populated when options.trackPositions is set; see StampLine). currentLine is the
    -- line being parsed; textStartLine remembers the first line that fed visible text into
    -- the run currently accumulating in `text`, so the emitted text token is stamped at
    -- its START (where it begins rendering) rather than the line it happened to flush on.
    -- textLastLine remembers the LAST line that fed visible content, so multi-line text
    -- runs carry their full srcLine..srcLineEnd range; the live editor's block
    -- partitioner (PartitionTokensIntoBlocks) relies on that range being complete.
    -- Separator newlines appended between lines deliberately update neither, so a
    -- construct on a following line is never claimed by the text flushed before it.
    local currentLine = 1
    local textStartLine = nil
    local textLastLine = nil

    local EmitText = function(t, justification)
        local fromAccumulator = (t == nil)
        if t == nil then
            t = text
            text = ""
        end
        if t ~= "" then
            local searchColorStr = t
            local pattern = '^[^\\0]*?(</color>|<color="?(?<color>.*?)"?>)(?<suffix>[^\\0]*)$'
            local matchColor = regex.MatchGroups(searchColorStr, pattern)
            while matchColor ~= nil do
                if matchColor.color ~= nil then
                    local color = matchColor.color
                    stylingInfo.colorStack[#stylingInfo.colorStack + 1] = color
                else
                    if #stylingInfo.colorStack > 0 then
                        stylingInfo.colorStack[#stylingInfo.colorStack] = nil
                    end
                end

                searchColorStr = matchColor.suffix
                matchColor = regex.MatchGroups(searchColorStr, pattern)
            end

            result[#result + 1] = {
                type = "text",
                text = t,
                justification = justification,
                player = isPlayer,
                --trace = debug.traceback(),
            }
            -- Accumulator runs anchor at textStartLine and extend to textLastLine; an
            -- explicitly-passed string (e.g. a rich line's prefix) belongs to the line
            -- being parsed now.
            if fromAccumulator then
                StampLine(result[#result], textStartLine, textLastLine)
            else
                StampLine(result[#result], currentLine)
            end
        end
        if fromAccumulator then
            textStartLine = nil
            textLastLine = nil
        end
    end

    local parsingRollableTable = false

    --rows emitted by the table currently being parsed; resets on any
    --non-row line. Used to recognize a GitHub-style header separator
    --(|---|:---:|), which is only valid directly under the first row.
    local tableRowCount = 0

    local skipLines = 0

    for i, line in ipairs(lines) do
        currentLine = i
        local currentIndent = ""
        local skipping = false
        local str = line

        if skipLines <= 0 then
            local conditional = regex.MatchGroups(str, "^ *\\?\\?\\?(?<condition>.*)$")
            if conditional ~= nil and trim(conditional.condition) == "" then
                skipLines = 1
            elseif conditional ~= nil then
                local query = trim(conditional.condition)
                local result = dmhub.Execute(query)
                if result == nil then
                    result = false
                end
                local queries = extraOutput.queries or {}
                extraOutput.queries = queries
                queries[query] = result
                if tonumber(result) == 0 or result == "" or result == false then
                    local ndeep = 1

                    local nskip = 1

                    for j=i+1,#lines do
                        local line = lines[j]
                        local s = line
                        local m = regex.MatchGroups(s, "^ *\\?\\?\\?(?<condition>.*)$")
                        if m ~= nil then
                            if trim(m.condition) == "" then
                                ndeep = ndeep - 1
                            else
                                ndeep = ndeep + 1
                            end
                        end
                        nskip = nskip + 1
                        if ndeep == 0 then
                            break
                        end
                    end

                    skipLines = nskip
                else
                    skipLines = 1
                end
            end
        end



        if skipLines > 0 then
            skipLines = skipLines - 1
            str = ""
            skipping = true
        end

        while #collapseNodes > 0 do
            local indent = string.rep(" ", collapseNodes[#collapseNodes])
            if string.starts_with(str, indent) then
                str = str:sub(#indent + 1)
                currentIndent = indent
                break
            else
                EmitText()

                result[#result + 1] = {
                    type = "end_collapse_node",
                    player = isPlayer,
                    text = "",
                }

                collapseNodes[#collapseNodes] = nil
            end
        end

        local blockquoteMatch = regex.MatchGroups(str, "^> *(?<text>.*)$")
        if blockquoteMatch ~= nil then
            EmitText()
            local additionalLines = 0
            for j=i+1,#lines do
                if regex.MatchGroups(lines[j], "^> *(?<text>.*)$") ~= nil then
                    additionalLines = additionalLines + 1
                else
                    break
                end
            end

            local blockLines = {}
            for j=0,additionalLines do
                local match = regex.MatchGroups(lines[i + j], "^> *(?<text>.*)$")
                if match ~= nil then
                    blockLines[#blockLines + 1] = match.text
                else
                    break
                end
            end

            result[#result+1] = {
                type = "blockquote",
                text = table.concat(blockLines, "\n"),
                player = isPlayer,
            }
            StampLine(result[#result], i, i + additionalLines)

            skipping = true
            skipLines = additionalLines
            str = ""
        end

        local styleBlockMatch = regex.MatchGroups(str, "^::: *(?<class>[a-zA-Z0-9_-]+) *$")
        if styleBlockMatch ~= nil then
            EmitText()
            skipping = true
            local blockLines = {}
            local consumed = 0
            for j = i + 1, #lines do
                if regex.MatchGroups(lines[j], "^::: *$") ~= nil then
                    consumed = consumed + 1  -- count the closing fence
                    break
                end
                blockLines[#blockLines + 1] = lines[j]
                consumed = consumed + 1
            end
            result[#result + 1] = {
                type = "styleblock",
                className = string.lower(styleBlockMatch.class),
                text = table.concat(blockLines, "\n"),
                player = isPlayer,
            }
            StampLine(result[#result], i, i + consumed)
            skipLines = consumed
            str = ""
        end

        local rollableTableHeaderMatch = regex.MatchGroups(str, "^\\|(?<name>[^:]+): *(?<dice>[0-9]+d[0-9]+) *$")
        if rollableTableHeaderMatch ~= nil and lines[i + 1] ~= nil and string.starts_with(lines[i + 1], "|") then
            EmitText()

            result[#result + 1] = {
                type = "rollable_table",
                name = rollableTableHeaderMatch.name,
                dice = rollableTableHeaderMatch.dice,
                player = isPlayer,
            }
            StampLine(result[#result], i)

            str = ""
            parsingRollableTable = true
        end

        local powerRollMatch = (not parsingRollableTable) and
        regex.MatchGroups(str, "^\\|(?<name>[^|]+): (?<attr>[^|]+)$")
        if powerRollMatch and lines[i+1] then
            local tiers = {}
            local hasMatch = true
            local nextLine = string.lower(trim(lines[i+1]))
            for j = 1, 3 do
                local match = lines[i + j] and
                regex.MatchGroups(lines[i + j], "^" .. currentIndent .. "\\|(?<text>[^|]*)$")
                if match == nil then
                    hasMatch = false
                    break
                end

                tiers[#tiers + 1] = match.text
            end

            --After the three tiers, further |-lines belong to the roll while they
            --are RIDERS ("|Edge: you speak Caelian", "|Allow: ..." -- see
            --TestRiders) or the one optional "Critical" outcome (natural 19-20).
            --A rider is told from a tier by its leading effect word, so a
            --critical line may sit before or after the riders. The critical's
            --mere presence upgrades this power roll to four tiers; existing
            --3-line rolls are unaffected.
            local riders = {}
            local consumed = 3
            if hasMatch then
                local hasCritical = false
                local j = 4
                while lines[i + j] ~= nil do
                    local extra = regex.MatchGroups(lines[i + j], "^" .. currentIndent .. "\\|(?<text>[^|]*)$")
                    if extra == nil then
                        break
                    end
                    local rider = nil
                    if rawget(_G, "TestRiders") ~= nil then
                        rider = TestRiders.ParseRider(extra.text)
                    end
                    if rider ~= nil then
                        riders[#riders + 1] = rider
                    elseif hasCritical then
                        break
                    else
                        tiers[#tiers + 1] = extra.text
                        hasCritical = true
                    end
                    consumed = j
                    j = j + 1
                end
            end

            if hasMatch then
                EmitText()

                result[#result + 1] = {
                    type = "power_roll",
                    name = powerRollMatch.name,
                    attr = powerRollMatch.attr,
                    tiers = tiers,
                    riders = riders,
                    player = isPlayer,
                }
                StampLine(result[#result], i, i + consumed)
                skipLines = consumed
                str = ""
            elseif g_hardwiredPowerTables[nextLine] then
                EmitText()
                skipLines = 1
                result[#result+1] = {
                    type = "power_roll",
                    name = powerRollMatch.name,
                    attr = powerRollMatch.attr,
                    tiers = g_hardwiredPowerTables[nextLine],
                    preset = nextLine,
                    lines = options.linesContext or lines,
                    lineIndex = options.lineIndexContext or i,
                    player = isPlayer,
                }
                StampLine(result[#result], i, i + 1)
                str = ""
            end
        end

        local tableMatch = regex.MatchGroups(str, "^\\|(?<row>.*)(?<suffix>\\| *)$")

        --when parsing a rollable table we can be a little more generous with the match.
        if rollableTableHeaderMatch == nil and tableMatch == nil and parsingRollableTable then
            tableMatch = regex.MatchGroups(str, "^\\|(?<row>.*)$")
            if tableMatch == nil then
                parsingRollableTable = false
            end
        end

        if tableMatch ~= nil then
            EmitText()

            --an escaped pipe (\|) is text inside a cell, not a cell break.
            local cells = string.split_with_square_brackets(MarkdownDocument.MaskEscapes(tableMatch.row), "|")
            for ci, cell in ipairs(cells) do
                cells[ci] = MarkdownDocument.UnmaskEscapes(cell)
            end

            --GitHub-style header separator (|---|:---:|), only recognized
            --directly under a table's first row (the GFM position). It is not
            --a data row: emit a row token flagged separator = true -- still
            --stamped, so the live editor's block partitioner keeps the table
            --as one block -- with the per-column alignments (:--- left,
            --:---: center, ---: right) and NO cell/end_row children. The
            --renderer skips it and applies the alignments to the table.
            local isSeparator = tableRowCount == 1 and #cells > 0
            if isSeparator then
                for _, cell in ipairs(cells) do
                    if regex.MatchGroups(cell, "^ *:?-+:? *$") == nil then
                        isSeparator = false
                        break
                    end
                end
            end

            if isSeparator then
                local alignments = {}
                for j, cell in ipairs(cells) do
                    local c = trim(cell)
                    local leading = string.starts_with(c, ":")
                    local trailing = string.ends_with(c, ":")
                    if leading and trailing then
                        alignments[j] = "center"
                    elseif trailing then
                        alignments[j] = "right"
                    elseif leading then
                        alignments[j] = "left"
                    end
                end
                result[#result + 1] = {
                    type = "row",
                    separator = true,
                    alignments = alignments,
                    player = isPlayer,
                }
                StampLine(result[#result], i)
                str = ""
            else
                tableRowCount = tableRowCount + 1

                result[#result + 1] = {
                    type = "row",
                    player = isPlayer,
                }
                StampLine(result[#result], i)

                local linePrefix = "|"

                for j, cell in ipairs(cells) do
                    result[#result + 1] = {
                        type = "cell",
                        player = isPlayer,
                    }
                    BreakdownRichTags(cell, result, {
                        player = options.player,
                        linePrefix = linePrefix,
                        linesContext = lines,
                        lineIndexContext = i,
                        stylingInfo = stylingInfo,
                    }, extraOutput)

                    linePrefix = linePrefix .. cell .. "|"
                end

                result[#result + 1] = {
                    type = "end_row",
                    player = isPlayer,
                }

                str = ""
            end
        else
            tableRowCount = 0
        end

        if tableMatch == nil and i ~= 1 and not skipping then
            text = text .. "\n"
        end

        if #lines > 1 and regex.MatchGroups(str, "^(---+|___+)$") ~= nil then
            EmitText()
            result[#result + 1] = {
                type = "divider",
                player = isPlayer,
            }
            StampLine(result[#result], i)
            str = ""
        end

        --title charset includes common punctuation: a title like
        --"CUE - Reinforcement, round 2" must still form a card; before
        --commas were allowed, such lines silently fell through and
        --rendered as literal "+ ..." body text.
        local collapseNodeMatch = regex.MatchGroups(str, "^\\+ (?<title>['\"a-zA-Z0-9-_,.:()!? ]+)$")
        if collapseNodeMatch ~= nil and lines[i + 1] ~= nil then
            local leading = string.match(lines[i + 1], "^(%s*)")
            if #leading > 0 then
                EmitText()
                result[#result + 1] = {
                    type = "collapse_node",
                    title = collapseNodeMatch.title,
                    text = str,
                    player = isPlayer,
                }
                StampLine(result[#result], i)
                collapseNodes[#collapseNodes + 1] = #leading
                str = ""
            end
        end

        local justification = nil

        while str ~= "" do
            --escaped characters (\{ \[ \:) are masked so they cannot start a
            --spoiler, tag, embed, checkbox or justification; every group
            --comes back unmasked (the mask keeps lengths).
            local match = regex.MatchGroups(MarkdownDocument.MaskEscapes(str),
                "^(?<prefix>.*?)((?<spoiler>\\{)|(?<justification>:(<>|><|<|>))|(?<embed>\\[:[^\\[\\]]+\\])|(?<tag>\\[[ xX]\\] *(?<checkname>[a-zA-Z0-9 ]*))|\\[\\[(?<tag>[^\\]]*)\\]\\])(?<suffix>.*)$")
            if match ~= nil then
                for k, v in pairs(match) do
                    if type(v) == "string" then
                        match[k] = MarkdownDocument.UnmaskEscapes(v)
                    end
                end
            end
            if match == nil then
                if textStartLine == nil and str ~= "" then textStartLine = currentLine end
                if str ~= "" then textLastLine = currentLine end
                text = text .. str
                if str ~= line:sub(#currentIndent + 1) and text ~= "" then
                    --we have emitted rich content this line, so emit this string now.
                    EmitText(nil, justification)
                end

                break
            end

            EmitText(nil, justification)

            if match.prefix ~= "" then
                EmitText(match.prefix, justification)
            end

            if match.spoiler ~= nil then

                -- {.name ...} is an inline class marker, not a spoiler: skip the
                -- spoiler UI so the render-time ApplyInlineClasses pass resolves it.
                local isInlineClass = string.match(match.suffix, "^%.[%w_%-]+ ") ~= nil

                if not isPlayer and not isInlineClass then

                    local linepos = (#line - #str) + #match.prefix

                    local suffix = match.suffix
                    local firstChar = suffix:sub(1,1)
                    local spoilerText = "Reveal to Players"
                    if firstChar == "!" then
                        spoilerText = "Hide from Players"
                    end

                    local spoilerInfo = extraOutput.spoilers or {}
                    extraOutput.spoilers = spoilerInfo

                    local guid = dmhub.GenerateGuid()

                    spoilerInfo[guid] = {
                        lines = options.linesContext or lines,
                        lineIndex = options.lineIndexContext or i,
                        linepos = linepos,
                    }

                    --when the block's text starts on the brace's own line the link
                    --would run straight into it; <space> is markup, so it adds no
                    --characters to the text.
                    local gap = string.match(suffix, "^!?%s*$") == nil and "<space=0.5em>" or ""
                    text = text .. ThemeEngine.ResolveTokens(string.format("<color=@accent><size=70%%><link=spoiler:%s>%s</link></size></color>%s", guid, spoilerText, gap))
                end

                text = text .. "{"
                -- The brace (and any spoiler link injected above) is visible content:
                -- anchor the accumulator run here if it is not already anchored, so
                -- spoiler-leading text runs carry source ranges too.
                if textStartLine == nil then textStartLine = currentLine end
                textLastLine = currentLine
            elseif match.justification ~= nil then
                result[#result + 1] = {
                    type = "justification",
                    text = match.justification,
                    player = isPlayer,
                }
                StampLine(result[#result], i)

                if match.justification == ":<" then
                    justification = "left"
                elseif match.justification == ":>" then
                    justification = "right"
                else
                    justification = "center"
                end
            elseif match.embed ~= nil then
                result[#result + 1] = {
                    type = "embed",
                    text = match.embed,
                    justification = justification,
                    player = isPlayer,
                }
                StampLine(result[#result], i)
            else
                local linepos = (#line - #str) + #match.prefix
                --measure the tag's span against str, NOT line: inside a collapse
                --card the body indent has been stripped from str, so #line
                --over-counts by the indent width and PatchToken would then
                --replace that many extra characters AFTER the tag (a tick on
                --"  [ ] - text" ate the "- "; tick+untick then ate the ". " at
                --the label boundary too).
                local len = #str - (#match.prefix + #match.suffix)

                if options.linePrefix then
                    linepos = linepos + #options.linePrefix
                end

                local guid = dmhub.GenerateGuid()
                result[#result + 1] = {
                    guid = guid,
                    type = "tag",
                    text = match.tag,
                    justification = justification,

                    stylingInfo = DeepCopy(stylingInfo),

                    player = isPlayer,

                    --the lines this comes from.
                    lines = options.linesContext or lines,
                    lineIndex = options.lineIndexContext or i,
                    linepos = linepos,
                    length = len,
                }
                StampLine(result[#result], i)
            end

            str = match.suffix
        end

        if justification ~= nil then
            --EmitText(nil, justification)
        end
    end

    EmitText()

    while #collapseNodes > 0 do
        result[#result + 1] = {
            type = "end_collapse_node",
            text = "",
            player = isPlayer,
        }

        collapseNodes[#collapseNodes] = nil
    end

    return result
end

--Token types that continue a table when they appear on the line directly
--after the current block (a table is one edit block even though each source
--row emits its own row token).
local g_tableBlockTokenTypes = {
    rollable_table = true,
    row = true,
    cell = true,
    end_row = true,
}

--Groups a trackPositions token stream into top-level edit blocks for the
--live editor. Each block is a contiguous source line range (srcLine ..
--srcLineEnd over the tokens it holds) that renders and edits as one unit:
--  - tokens that share a source line always share a block.
--  - table tokens on directly adjacent lines merge, so a whole table
--    (including a rollable-table header) is a single block.
--  - collapse wrappers claim every token until their matching end token,
--    so a collapse node and its children form one block.
--  - unstamped tokens (cell/end_row and cell-inner tokens, which the
--    tokenizer deliberately leaves unstamped, plus whitespace-only text)
--    attach to the currently open block and never extend its range; they
--    never update the table-continuation type either, so a row's inner
--    tokens do not break row-to-row merging.
--  - blank lines and lines that emitted no tokens (false ??? conditional
--    regions) belong to no block; the caller preserves them verbatim when
--    splicing an edited block back into the document.
--Returns an array of { lineStart, lineEnd, tokens = {...} } in source order.
function MarkdownDocument.PartitionTokensIntoBlocks(tokens)
    local blocks = {}
    local current = nil
    local wrapperDepth = 0 --depth of open collapse wrappers.

    for _, token in ipairs(tokens) do
        if token.srcLine == nil then
            if current ~= nil then
                current.tokens[#current.tokens + 1] = token
            end
        else
            local joinsCurrent = false
            if current ~= nil then
                if wrapperDepth > 0 then
                    joinsCurrent = true
                elseif token.srcLine <= current.lineEnd then
                    --shares a line with the block.
                    joinsCurrent = true
                elseif token.srcLine == current.lineEnd + 1
                       and g_tableBlockTokenTypes[token.type]
                       and g_tableBlockTokenTypes[current.lastType] then
                    --table continuation on the very next line.
                    joinsCurrent = true
                end
            end

            if not joinsCurrent then
                current = {
                    lineStart = token.srcLine,
                    lineEnd = token.srcLineEnd or token.srcLine,
                    tokens = {},
                }
                blocks[#blocks + 1] = current
            end
            --joinsCurrent is only true when current was already non-nil.
            ---@cast current -nil

            current.tokens[#current.tokens + 1] = token
            local tokenEnd = token.srcLineEnd or token.srcLine
            if tokenEnd > current.lineEnd then
                current.lineEnd = tokenEnd
            end
            current.lastType = token.type
        end

        if token.type == "collapse_node" then
            wrapperDepth = wrapperDepth + 1
        elseif token.type == "end_collapse_node" then
            if wrapperDepth > 0 then
                wrapperDepth = wrapperDepth - 1
            end
        end
    end

    for _, block in ipairs(blocks) do
        block.lastType = nil
    end

    return blocks
end

--Dev-only verification for the live-edit line-range work: tokenize with
--trackPositions and check the invariants the block partitioner relies on:
--  1. every stamped range is ordered and within 1..#lines.
--  2. stamped range starts never move backwards across the token stream.
--  3. every non-blank source line is covered by a token range or sits
--     inside a table row. Uncovered non-blank lines are reported; false ???
--     conditional regions emit no tokens and are expected to appear there.
--  4. unstamped text tokens outside table rows carry only whitespace.
--  5. blocks from PartitionTokensIntoBlocks form strictly ascending,
--     non-overlapping ranges.
--Run from the dev console on a document's content, e.g.:
--  MarkdownDocument.DebugCheckLineRanges(doc:GetTextContent())
--Returns { errors, uncovered, blocks, tokenCount } and prints a summary.
function MarkdownDocument.DebugCheckLineRanges(content)
    local tokens = BreakdownRichTags(content, nil, { trackPositions = true })

    local normalized = content:gsub("\v", "\n"):gsub("\r", "")
    local lines = string.split_allow_duplicates(normalized, "\n")

    local errors = {}
    local covered = {}
    local maxStart = 0
    local inRow = false

    for index, token in ipairs(tokens) do
        if token.type == "row" then
            inRow = true
        elseif token.type == "end_row" then
            inRow = false
        end

        if token.srcLine ~= nil then
            local srcEnd = token.srcLineEnd or token.srcLine
            if token.srcLine > srcEnd or token.srcLine < 1 or srcEnd > #lines then
                errors[#errors + 1] = string.format("token %d (%s): bad range %s..%s (doc has %d lines)",
                    index, token.type, tostring(token.srcLine), tostring(srcEnd), #lines)
            else
                if token.srcLine < maxStart then
                    errors[#errors + 1] = string.format("token %d (%s): range start %d is before an earlier token's start %d",
                        index, token.type, token.srcLine, maxStart)
                end
                maxStart = math.max(maxStart, token.srcLine)
                for j = token.srcLine, srcEnd do
                    covered[j] = true
                end
            end
        elseif token.type == "text" and (not inRow)
               and trim((token.text or ""):gsub("\n", "")) ~= "" then
            errors[#errors + 1] = string.format("token %d: unstamped text token outside a table row with content %q",
                index, token.text)
        end
    end

    local uncovered = {}
    for j, line in ipairs(lines) do
        if (not covered[j]) and trim(line) ~= "" then
            uncovered[#uncovered + 1] = j
        end
    end

    local blocks = MarkdownDocument.PartitionTokensIntoBlocks(tokens)
    local prevEnd = 0
    for index, block in ipairs(blocks) do
        if block.lineStart <= prevEnd then
            errors[#errors + 1] = string.format("block %d: range %d..%d overlaps previous block ending at %d",
                index, block.lineStart, block.lineEnd, prevEnd)
        end
        if block.lineEnd < block.lineStart then
            errors[#errors + 1] = string.format("block %d: inverted range %d..%d",
                index, block.lineStart, block.lineEnd)
        end
        prevEnd = math.max(prevEnd, block.lineEnd)
    end

    print(string.format("DebugCheckLineRanges: %d tokens, %d blocks over %d lines; %d errors; %d uncovered non-blank lines",
        #tokens, #blocks, #lines, #errors, #uncovered))
    for _, err in ipairs(errors) do
        print("  ERROR: " .. err)
    end
    for _, j in ipairs(uncovered) do
        print(string.format("  UNCOVERED line %d: %s", j, lines[j]))
    end

    return { errors = errors, uncovered = uncovered, blocks = blocks, tokenCount = #tokens }
end

--Returns the annotations that are actually referenced by a rich tag in the document
--content, as an ordered array (in content order) of { key = annotationKey,
--annotation = annotation } entries.
--
--This mirrors how DisplayPanel resolves content tags to annotations (see the
--token.type == "tag" branch in DisplayPanel), including the "-N" de-duplication of
--repeated identical tags. Annotation entries that no longer have a corresponding
--tag in the text (stale/orphaned annotations) are therefore excluded -- they are
--invisible in the rendered journal, and callers generally want the same view.
--
--Note: pattern-based rich tags (RichTag.pattern) are not specially handled here;
--they do not carry stored annotations, so they never contribute to the result.
--The annotation keys GetReferencedAnnotations found in each document's text,
--{ text = <text tokenized>, keys = { key, ... } }, for calls with no options.
--Tokenizing a long document costs 10-40 ms and the encounter finders ask
--several times a second; the keys only change when the text does. Weak keys:
--a document dropped by a table refresh drops its entry.
local g_referencedKeysCache = setmetatable({}, { __mode = "k" })

function MarkdownDocument:GetReferencedAnnotations(options)
    local result = {}
    local annotations = self:try_get("annotations")
    if annotations == nil then
        return result
    end

    local text = self:GetTextContent()
    --a "???" conditional line is evaluated against the game state as the text
    --is tokenized, so its tags can change while the text does not: never cache.
    local cacheable = options == nil and string.find(text, "???", 1, true) == nil
    if cacheable then
        local cached = g_referencedKeysCache[self]
        if cached ~= nil and cached.text == text then
            for _, key in ipairs(cached.keys) do
                local annotation = annotations[key]
                if annotation ~= nil then
                    result[#result + 1] = { key = key, annotation = annotation }
                end
            end
            return result
        end
    end

    local tokens = BreakdownRichTags(text, nil, options or {})
    local tagsSeen = {}
    local keys = {}
    for _, token in ipairs(tokens) do
        if token.type == "tag" then
            local fullname = token.text
            local text = token.text:match("^(.-):") or token.text
            local richTagInfo = MarkdownDocument.RichTagRegistry[string.lower(text)]
            if richTagInfo ~= nil then
                local candidate = fullname
                local index = 1
                while tagsSeen[candidate] do
                    candidate = fullname .. '-' .. index
                    index = index + 1
                end
                tagsSeen[candidate] = true
                keys[#keys + 1] = candidate

                local annotation = annotations[candidate]
                if annotation ~= nil then
                    result[#result + 1] = { key = candidate, annotation = annotation }
                end
            end
        end
    end

    if cacheable then
        g_referencedKeysCache[self] = { text = text, keys = keys }
    end
    return result
end

--Edit a single line of the document against its CURRENT text.
--
--Every in-place control (checkbox, bar, counter, macro, spoiler link, power-roll
--preset) used to rebuild the whole document from the `lines` snapshot the
--tokenizer captured at render time, and write that back wholesale. Nothing
--re-tokenizes after such a write -- only the server echo does -- so between a
--click and its echo every control on the page still holds the pre-click
--snapshot, and the next click rewrote the document from text that no longer
--existed. That silently reverted the previous edit, and any edit that had
--arrived from another client in between, since Upload() with no original is a
--full-item write of the whole document. It also meant a patch issued from a
--player-view render wrote back spoiler-STRIPPED text (BreakdownRichTags runs
--StripSpoilers before it splits the lines), destroying every hidden block.
--
--So: re-split the live text here, splice only the one line being edited, and
--refuse the write if that line no longer looks the way the snapshot said it
--did. A refused click is recoverable -- the pending echo re-renders and the
--user clicks again -- where a silently reverted document is not.
--
--Returns true when the edit was applied, followed by the line that was written.
function MarkdownDocument:MutateLine(lineIndex, expectedLine, fn)
    --Normalize the way BreakdownRichTags does, so lineIndex means the same thing
    --here as it did when the snapshot was taken. GetTextContent has already
    --stripped carriage returns.
    local lines = string.split_allow_duplicates((self:GetTextContent():gsub("\v", "\n")), "\n")

    local line = lines[lineIndex]
    if line == nil or line ~= expectedLine then
        return false
    end

    local newLine = fn(line)
    if newLine == nil or newLine == line then
        return false
    end

    lines[lineIndex] = newLine
    self:SetTextContent(table.concat(lines, "\n"))
    return true, newLine
end

--Replace one token's span in place. Returns false without writing if the token's
--line has moved since the render that produced it -- see MutateLine.
--
--On success the render snapshot is advanced to the line just written, but ONLY
--when the replacement is the same length as the span it replaced. Nothing
--re-tokenizes until the server echo arrives, so without this a second
--interaction with the same control inside that window still validates against
--pre-edit text, fails the guard and is dropped with no write and no feedback --
--three quick + clicks on a bar advanced it by one.
--
--The length condition is not a nicety. token.lines is ONE table shared by every
--token in the render (see the linesContext threading in BreakdownRichTags), so
--this advances the snapshot for every control on the line. A replacement that
--changes the line's length ([[9]] -> [[10]]) shifts every later linepos on it,
--and because the snapshot would then MATCH the live text those controls' guards
--would pass and splice at the wrong offset -- corrupting the line in exactly the
--way MutateLine exists to prevent. Length-changing callers stay refused until
--the echo re-renders; RichCounter, the only one, restores its label instead.
function MarkdownDocument:PatchToken(token, str)
    local applied, newLine = self:MutateLine(token.lineIndex, token.lines[token.lineIndex], function(line)
        return line:sub(1, token.linepos) .. str .. line:sub(token.linepos + token.length + 1)
    end)

    if applied and #str == token.length then
        token.lines[token.lineIndex] = newLine
    end

    return applied
end

function MarkdownDocument:GetRollableTableFromTokens(tableid, tokens, startPos)
    --look for the first "row" token within three spaces, otherwise we give up.
    local found = false
    for i=1,3 do
        if tokens[startPos+i] ~= nil and tokens[startPos+i].type == "row" then
            startPos = startPos + i
            found = true
            break
        end
    end

    if not found then
        return false
    end

    local t = RollTable.CreateNew()

    local currentRow = {}
    local processingRow = false

    local TryAddRow = function()
        if #currentRow > 0 then

            local value = VariantCollection.Create()
            for j,cell in ipairs(currentRow) do
                value:Add(Variant.CreateText(cell))
            end
            local row = RollTableRow.new{
                id = self.id .. "-" .. tableid .. "-" .. string.format("%d", #t.rows),
                value = value,
            }

            t.rows[#t.rows+1] = row

            currentRow = {}
        end
    end

    for i=startPos,#tokens do
        local token = tokens[i]
        if token.type == "row" then
            TryAddRow()
            processingRow = true
        elseif token.type == "end_row" then
            TryAddRow()
            processingRow = false
        elseif token.type == "text" then
            if not processingRow then
                break
            end

            currentRow[#currentRow+1] = token.text
        end
    end

    TryAddRow()

    return t
end

function MarkdownDocument:GetRollableTable(tableid)
    local rollableTablesByName = {}
    local tokens = BreakdownRichTags(self:GetTextContent(), nil, {})
    for i,token in ipairs(tokens) do
        if token.type == "rollable_table" then
            local tableName = token.name
            local count = rollableTablesByName[tableName] or 0
            rollableTablesByName[tableName] = count + 1
            if count > 0 then
                tableName = string.format("%s|%d", tableName, count)
            end

            if tableName == tableid then
                local result = self:GetRollableTableFromTokens(tableid, tokens, i)
                if result ~= nil then
                    result.text = true
                    result.name = token.name

                    for _,rollType in ipairs(RollTable.RollTypes) do
                        if rollType.id == token.dice or rollType.text == token.dice then
                            result.rollType = rollType.id
                            break
                        end
                    end

                    if result.rollType == "auto" then
                        result.customRoll = token.dice
                    end
                end
                return result
            end
        end
    end

    return nil
end

local function TierRoll(n)
    --Tier 4 is the optional "Critical" outcome. DrawSteelGlyphs has no crit glyph
    --(only !/@/# for tiers 1-3), so it gets a plain "Critical" text label instead.
    local iconLabel
    if n == 4 then
        iconLabel = gui.Label {
            width = CustomDocument.ScaleFontSize(54),
            height = CustomDocument.ScaleFontSize(22),
            textAlignment = "center",
            text = "Critical",
            fontSize = CustomDocument.ScaleFontSize(10),
            valign = "top",
            bgimage = true,
            bgcolor = "clear",
            fontFace = "book",
            borderWidth = 1,
            borderColor = "white",
        }
    else
        iconLabel = gui.Label {
            width = CustomDocument.ScaleFontSize(60),
            height = CustomDocument.ScaleFontSize(30),
            textAlignment = "center",
            fontFace = "DrawSteelGlyphs",
            text = cond(n == 1, '!', cond(n == 2, '@', '#')),
            fontSize = CustomDocument.ScaleFontSize(36),
            valign = "top",
        }
    end

    return gui.Panel {
        width = "100%",
        height = "auto",
        halign = "left",
        valign = "top",
        flow = "horizontal",
        --Collapse rows whose tier text is absent. Tiers 1-3 are always present, so
        --this only ever hides the optional 4th "Critical" row.
        refreshPowerRoll = function(element, info)
            element:SetClass("collapsed", info.tiers[n] == nil)
        end,
        iconLabel,

        gui.Label {
            id = string.format("tier_%d", n),
            debugLogging = (n == 1),
            width = "100%-60",
            height = "auto",
            textAlignment = "topleft",
            fontSize = CustomDocument.ScaleFontSize(16),
            vmargin = 0,
            vpad = 0,
            markdown = true,
            markdownStyle = g_markdownStyle,
            refreshPowerRoll = function(element, info)
                element.text = info.tiers[n] or ""
            end,
        },
    }
end

--The rider rows under a power roll's tiers ("Edge: You speak Caelian"),
--one label per rider, coloured by how the rider fell for the viewing
--player's hero (TestRiders.DescribeRows): an Allow rider reads "Requires"
--in red while unmet and "Unlocked: <the clause that met it>" in violet
--once met; an edge/bane rider lights green/red when it applies and dims
--when it does not. In the Director's view (no hero) the lines are plain.
local g_riderColors = {
    unlocked = "#d9b3ff", locked = "#e08c8c", met = "#9be29b", hurt = "#e08c8c", unmet = "#8a8a8a",
}
--getDocument() resolves the document on each use rather than capturing it: this
--panel is pooled and outlives the object it was built with. See PowerRollDisplay.
local function RiderRows(getDocument)
    return gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
        halign = "left",
        valign = "top",
        refreshPowerRoll = function(element, info)
            local riders = info.riders or {}
            element:SetClass("collapsed", #riders == 0)
            if #riders == 0 then
                element.children = {}
                return
            end
            local verdict = nil
            if getDocument():IsPlayerView(element) then
                local token = dmhub.currentToken
                if token ~= nil and token.properties ~= nil then
                    verdict = TestRiders.VerdictFor(token.properties, riders)
                end
            end
            local children = {}
            for _, row in ipairs(TestRiders.DescribeRows(riders, verdict)) do
                children[#children + 1] = gui.Label{
                    width = "100%",
                    height = "auto",
                    textAlignment = "topleft",
                    fontSize = CustomDocument.ScaleFontSize(14),
                    bold = row.state == "unlocked" or row.state == "met" or row.state == "hurt",
                    color = g_riderColors[row.state] or "#b8b8b8",
                    lmargin = CustomDocument.ScaleFontSize(6),
                    text = string.format("%s: %s", row.label, row.text),
                }
            end
            element.children = children
            element.data.verdict = verdict
        end,
    }
end

--A "power_roll" token from the tokenizer (fields read by the display).
---@class MarkdownPowerRollToken
---@field name string
---@field attr string
---@field tiers string[]
---@field preset? string

--Size of the easy/medium/hard cycler beside a test's title. The title's width
--limit reserves this much, so change them here, not on the label.
local PRESET_CYCLER_WIDTH = 120
local PRESET_CYCLER_MARGIN = 8
--The title's widest size when a cycler sits beside it.
local TITLE_MAX_WIDTH_WITH_CYCLER = string.format("100%%-%d", PRESET_CYCLER_WIDTH + PRESET_CYCLER_MARGIN)

--getDocument() must RESOLVE the document, not be handed it. This panel is pooled
--(ctx.pools.powerTables) and the pool lives on the render context, which persists
--across renders, while a cloud update REPLACES the document's table row -- so
--ctx.doc is a different object after the first echo and a captured one is
--orphaned. Writing through an orphan splices into its stale text and uploads that
--as a full-item write, reverting every edit made since this panel was built.
local function PowerRollDisplay(getDocument)
    local resultPanel

    local m_token = nil
    ---@type MarkdownPowerRollToken
    local m_info = nil
    local riderRows = RiderRows(getDocument)

    --how the roll's riders fell for the viewing player's hero (nil when the
    --roll has none, or in the Director's view)
    local function PlayerVerdict(element)
        return riderRows.data.verdict
    end

    resultPanel = gui.Panel {
        width = "auto",
        height = "auto",
        flow = "vertical",
        halign = "left",
        valign = "top",

        --The header row spans the card so the title can wrap inside it. The card
        --is auto-width, and an auto-width title used to widen it past the page.
        gui.Panel{
            height = "auto",
            width = "100%",
            flow = "horizontal",
            halign = "left",
            gui.Label {
                classes = { "link", "bold" },
                halign = "left",
                width = "auto",
                height = "auto",
                refreshPowerRoll = function(element, info)
                    m_info = info
                    element.text = string.format("%s: %s", info.name, info.attr)
                    --A short title stays its own width; a long one wraps, leaving
                    --room for the difficulty cycler beside it when the test has one.
                    element.selfStyle.maxWidth = cond(info.preset == nil, "100%", TITLE_MAX_WIDTH_WITH_CYCLER)
                end,
                press = function(element)
                    local attr = string.lower(m_info.attr)
                    local characteristics = {}
                    for attrid, attrInfo in pairs(creature.attributesInfo) do
                        if string.find(attr, string.lower(attrInfo.description)) then
                            characteristics[attrid] = true
                        end
                    end

                    local skills = {}
                    local skillsList = Skill.skillsDropdownOptions
                    for _, skillInfo in ipairs(skillsList) do
                        if string.find(attr, string.lower(skillInfo.text)) ~= nil then
                            skills[#skills + 1] = skillInfo.id
                        end
                    end

                    if not getDocument():IsPlayerView(element) then
                        LaunchablePanel.LaunchPanelByName("Request Rolls", {
                            title = string.format("%s: %s", m_info.name, m_info.attr),
                            powerRollTable = PowerRollTable.Create {
                                tiers = m_info.tiers,
                            },
                            characteristics = characteristics,
                            skills = skills,
                        })
                    else
                        local token = dmhub.currentToken
                        if token ~= nil then
                            --the roll's riders, weighed against this hero: a
                            --locked test does not roll; earned edges/banes
                            --ride into the dialog as pre-ticked chips.
                            local verdict = PlayerVerdict(element)
                            if verdict ~= nil and not verdict.allowed then
                                return
                            end
                            token.properties:RollCustomPowerTableTest(string.format("%s: %s", m_info.name, m_info.attr),
                                characteristics, skills, m_info.tiers,
                                { modifiers = TestRiders.AppendModifiers({}, verdict, "test_power_roll") })
                        end
                    end
                end,
                fontSize = CustomDocument.ScaleFontSize(18),
                refreshRiderVerdict = function(element, verdict)
                    --a player who cannot take the test sees the link dead
                    element:SetClass("link", verdict == nil or verdict.allowed)
                    element:SetClass("riderLocked", verdict ~= nil and not verdict.allowed)
                end,
            },

            gui.Label{
                classes = {"fg", "link"},
                lmargin = PRESET_CYCLER_MARGIN,
                fontSize = 16,
                width = PRESET_CYCLER_WIDTH,
                height = 18,
                valign = "center",
                --Without this the label centers itself in the row's empty space,
                --far from a short title. Left alignment keeps it right after the title.
                halign = "left",
                text = "",
                refreshPowerRoll = function(element, token)
                    if token.preset == nil then
                        element:SetClass("collapsed", true)
                        return
                    end

                    element.data.token = token
                    element:SetClass("collapsed", false)
                    element.text = string.sub(token.preset, 2)
                end,

                press = function(element)
                    local token = element.data.token
                    if token == nil then
                        return
                    end

                    local nextIndex = 1
                    for i=1,#g_hardwiredPowerTableList do
                        local info = g_hardwiredPowerTableList[i]
                        if info.preset == token.preset then
                            nextIndex = i+1
                            if nextIndex > #g_hardwiredPowerTableList then
                                nextIndex = 1
                            end
                            break
                        end
                    end

                    local presetLine = token.lineIndex + 1
                    local doc = getDocument()
                    local applied = doc:MutateLine(presetLine, token.lines[presetLine], function()
                        return g_hardwiredPowerTableList[nextIndex].preset
                    end)

                    if applied then
                        doc:Upload()
                    end
                end,
            },
        },

        TierRoll(1),
        TierRoll(2),
        TierRoll(3),
        TierRoll(4),
        riderRows,

        --the rider rows refresh after the header (child order), so the
        --link's locked state is settled once the whole refresh has run.
        refreshPowerRoll = function(element, info)
            element:ScheduleEvent("settleRiders", 0)
        end,
        settleRiders = function(element)
            element:FireEventTree("refreshRiderVerdict", riderRows.data.verdict)
        end,
    }

    return resultPanel
end

local function CreateTreeNodePanel()
    local resultPanel

    local bodyPanel = gui.Panel {
        flow = "vertical",
        width = "100%-8",
        height = "auto",
        halign = "right",
        valign = "top",
        refreshTreeChildren = function(element, children)
            element.children = children
            element:HaltEventPropagation()
        end,
    }

    local headerPanel = gui.Panel {
        flow = "horizontal",
        width = "auto",
        height = "auto",
        halign = "left",
        gui.ExpandoArrow {
            classes = { "expanded" },
            press = function(element)
                element:SetClass("expanded", not element:HasClass("expanded"))
                bodyPanel:SetClass("collapsed", not element:HasClass("expanded"))
            end,
        },
        gui.Label {
            classes = { "fg", "bold" },
            refreshTreeNode = function(element, title)
                element.text = title
                element:HaltEventPropagation()
            end,
            fontSize = CustomDocument.ScaleFontSize(16),
            width = "auto",
            height = "auto",
        },
    }

    resultPanel = gui.Panel {
        flow = "vertical",
        width = "100%",
        height = "auto",
        valign = "top",
        headerPanel,
        bodyPanel,
    }

    return resultPanel
end

--given text, will run it through our normal formatter.
function MarkdownDocument.FormatRichText(text, options)
    local result = ""
    local tokens = BreakdownRichTags(text, nil, options)
    for _, token in ipairs(tokens) do
        if token.type == "text" then
            result = result .. token.text
        end
    end

    return result
end

--------------------------------------------------------------------------------
-- Glossary hints: rules terms in rendered documents get the design
-- theme's accent-colour underline (ink-coloured on Bold) and act as
-- glossary: link regions. Hovering (with dwell) shows the definition
-- card; clicking pins it. Design brief: glossary-hints-brief.md (locked
-- 2026-07-12; visual updated to the accent underline 2026-10-08).
--
-- The pass runs at label-text assembly time inside RenderMarkdownTokens'
-- MakeTextLabel path only (never a whole-tree walk), display mode only,
-- top-level documents only (no embeds), gated by ctx.render.glossaryHints
-- which DisplayPanel sets from the user setting and the per-view mute.
--------------------------------------------------------------------------------

--one-time teach toast; latched only by explicit dismissal. Turning the
--feature off re-arms it so turning it back on re-teaches.
local g_glossaryToastSeen = setting{
    id = "glossaryhints:toastseen",
    default = false,
    storage = "preference",
}

--Off / Subtle / Bold. Subtle (accent-colour underline) is the default;
--Bold underlines in the text's own colour.
local g_glossaryHintsSetting
g_glossaryHintsSetting = setting{
    id = "glossaryhints",
    description = "Glossary hints in documents",
    help = "Softly underline rules terms in documents. Hover for the definition, click to pin it.",
    storage = "preference",
    section = "general",
    editor = "dropdown",
    default = "subtle",
    enum = {
        { value = "off", text = "Off" },
        { value = "subtle", text = "Subtle" },
        { value = "bold", text = "Bold" },
    },
    onchange = function()
        --turning the feature off re-arms the teach toast.
        if g_glossaryHintsSetting ~= nil and g_glossaryHintsSetting:Get() == "off" then
            g_glossaryToastSeen:Set(false)
        end
    end,
}

MarkdownDocument.GlossaryHintsSetting = g_glossaryHintsSetting

local GLOSSARY_DWELL = 0.35        --hover time before the card shows.
local GLOSSARY_HYSTERESIS = 0.15   --hover gaps shorter than this accumulate.
local GLOSSARY_HIDE_GRACE = 0.30   --card survives this much dehover.

--The hinted-term treatment for the current setting step: Subtle = accent
--underline, Bold = ink underline.
--A creature's name is underlined in its own colour, so it reads apart from
--a rules term.
local CREATURE_UNDERLINE = "<u color=#c9783c>"

local function GlossaryUnderlineForm(span, creature)
    local open = "<u>"
    if creature then
        open = CREATURE_UNDERLINE
    elseif g_glossaryHintsSetting:Get() ~= "bold" then
        open = ThemeEngine.ResolveTokens("<u color=@accent>")
    end
    return open .. span .. "</u>"
end

--Term index: lowercase first word -> candidate entries sorted longest
--(most words) first. Built lazily from the glossaryTerms table; unhidden,
--non-commonWord terms only. Invalidated when tables refresh.
local g_glossaryIndex = nil
--the same, holding only the terms explained beside ability cards.
local g_abilityGlossaryIndex = nil

dmhub.RegisterEventHandler("refreshTables", function(keys)
    g_glossaryIndex = nil
    g_abilityGlossaryIndex = nil
end)

--- Build a term index from the unhidden glossary terms that include(term) accepts.
--- @param include fun(term: GlossaryTerm): boolean
--- @return table
local function BuildGlossaryIndex(include)
    local index = {}
    local dataTable = dmhub.GetTable("glossaryTerms")
    if dataTable ~= nil then
        for id, term in pairs(dataTable) do
            if (not term:try_get("hidden", false)) and include(term) then
                local words = {}
                for w in string.gmatch(string.lower(term.name or ""), "[%w']+") do
                    words[#words + 1] = w
                end
                if #words > 0 then
                    local bucket = index[words[1]]
                    if bucket == nil then
                        bucket = {}
                        index[words[1]] = bucket
                    end
                    bucket[#bucket + 1] = { words = words, id = id }
                end
            end
        end
        for _, bucket in pairs(index) do
            table.sort(bucket, function(a, b) return #a.words > #b.words end)
        end
    end
    return index
end

--Documents mark every term except common English words.
local function GetGlossaryIndex()
    if g_glossaryIndex == nil then
        g_glossaryIndex = BuildGlossaryIndex(function(term)
            return not term:try_get("commonWord", false)
        end)
    end
    return g_glossaryIndex
end

--Ability cards explain only the curated terms (GlossaryTerm:IsAbilityTerm).
local function GetAbilityGlossaryIndex()
    if g_abilityGlossaryIndex == nil then
        g_abilityGlossaryIndex = BuildGlossaryIndex(function(term)
            return term:IsAbilityTerm()
        end)
    end
    return g_abilityGlossaryIndex
end

local function GlossaryTermById(id)
    local dataTable = dmhub.GetTable("glossaryTerms")
    if dataTable == nil then
        return nil
    end
    return dataTable[id]
end

--Creature hints. A page that embeds an encounter marks that encounter's
--monsters, and the bands they belong to, by name the way rules terms are
--marked, for the Director only. They ride the glossary machinery as terms
--with the id "creature:<bestiary id>" or "band:<band id>", and are scoped to
--the page's own encounters: a bestiary-wide index would mark ordinary words
--("Knight", "Wave") on every page.
local CREATURE_ID_PREFIX = "creature:"
local BAND_ID_PREFIX = "band:"

--- @param termid string
--- @return nil|MonsterGroup the band a band hint names
local function BandForHint(termid)
    if not string.starts_with(termid, BAND_ID_PREFIX) then
        return nil
    end
    return MonsterGroup.Get(string.sub(termid, #BAND_ID_PREFIX + 1))
end

--- @param termid string
--- @return nil|table the bestiary entry a creature hint names
local function CreatureForHint(termid)
    if not string.starts_with(termid, CREATURE_ID_PREFIX) then
        return nil
    end
    return assets.monsters[string.sub(termid, #CREATURE_ID_PREFIX + 1)]
end

local function LowerWords(text)
    local words = {}
    for w in string.gmatch(string.lower(text or ""), "[%w']+") do
        words[#words + 1] = w
    end
    return words
end

--The glossary index with a page's creatures laid over it, or nil when the
--page has none to mark. A creature answers to its full name and to its name
--without the leading words it shares with its band or keywords ("Angulotl
--Needler" is also "needler"), which is how the prose refers to it.
--- @param doc table|nil
--- @return table|nil
function MarkdownDocument.CreatureHintIndex(doc)
    if doc == nil or not dmhub.isDM then
        return nil
    end
    local monsterids = {}
    for _, annotation in pairs(doc:try_get("annotations", {})) do
        local encounter = type(annotation) == "table" and rawget(annotation, "encounter") or nil
        for _, group in ipairs(encounter ~= nil and encounter:try_get("groups", {}) or {}) do
            for monsterid, _ in pairs(group.monsters or {}) do
                monsterids[monsterid] = true
            end
        end
    end

    local base = GetGlossaryIndex()
    local overlay = {}
    local bands = dmhub.GetTable(MonsterGroup.tableName) or {}
    local bandids = {}
    local function Add(words, id)
        if #words == 0 then
            return
        end
        local bucket = overlay[words[1]]
        if bucket == nil then
            bucket = {}
            for _, entry in ipairs(base[words[1]] or {}) do
                bucket[#bucket + 1] = entry
            end
            overlay[words[1]] = bucket
        end
        bucket[#bucket + 1] = { words = words, id = id, creature = true }
    end
    for monsterid, _ in pairs(monsterids) do
        local asset = assets.monsters[monsterid]
        if asset ~= nil and asset.properties ~= nil then
            local id = CREATURE_ID_PREFIX .. monsterid
            local words = LowerWords(asset.name)
            Add(words, id)

            local shared = {}
            for keyword, _ in pairs(asset.properties:try_get("keywords", {})) do
                shared[string.lower(keyword)] = true
            end
            local band = bands[asset.properties:try_get("groupid", "")]
            if band ~= nil and band:IsBand() and not band:IsDefaultMaliceGroup() then
                bandids[band.id] = true
            end
            for _, w in ipairs(LowerWords(band ~= nil and band.name or "")) do
                shared[w] = true
                shared[w .. "s"] = true
                if string.sub(w, -1) == "s" then
                    shared[string.sub(w, 1, -2)] = true
                end
            end
            local short = {}
            for i, w in ipairs(words) do
                if #short > 0 or not shared[w] then
                    short[#short + 1] = w
                end
            end
            if #short > 0 and #short < #words then
                Add(short, id)
            end
        end
    end
    for bandid, _ in pairs(bandids) do
        --the matcher folds a plural onto a singular term, not the reverse,
        --and bands are named in the plural ("Angulotls").
        local words = LowerWords(bands[bandid].name)
        local last = words[#words]
        if last ~= nil and #last > 1 and string.sub(last, -1) == "s" then
            words[#words] = string.sub(last, 1, -2)
        end
        Add(words, BAND_ID_PREFIX .. bandid)
    end
    if next(overlay) == nil then
        return nil
    end
    for _, bucket in pairs(overlay) do
        table.sort(bucket, function(a, b)
            if #a.words ~= #b.words then
                return #a.words > #b.words
            end
            return (a.creature or false) and not b.creature
        end)
    end
    return setmetatable(overlay, { __index = base })
end

local function IsCapitalized(word)
    local first = string.sub(word or "", 1, 1)
    return first ~= "" and first == string.upper(first) and first ~= string.lower(first)
end

--Mark glossary terms inside one plain-text segment (no tags). washed maps
--termid -> true once its underline has been spent for this label. Every
--match becomes a <link=glossary:id> region; the first match of each term
--also gets the underline treatment. Returns the rewritten segment.
--Core glossary matcher over one plain-text segment (no tags): returns match
--ranges { from, to, id, underline } (1-based inclusive, relative to seg, in
--reading order) without rewriting the segment. washed maps termid -> true
--once its underline has been spent; the first match of each term gets
--underline = true. GlossaryMarkSegment (the display path's string rewrite)
--and the seamless compiler's glossary pass (style decorations) both consume
--this, so the matching rules (longest term first, plural fold, adjacency,
--proper-noun guard) stay identical across the two surfaces.
local function GlossaryMatchRanges(seg, index, washed)
    --tokenize words with positions.
    local words = {}
    local searchPos = 1
    while true do
        local s, e = string.find(seg, "[%a][%w']*", searchPos)
        if s == nil then
            break
        end
        words[#words + 1] = { s = s, e = e, text = string.sub(seg, s, e) }
        searchPos = e + 1
    end
    local matches = {}
    if #words == 0 then
        return matches
    end

    local k = 1
    while k <= #words do
        local w = words[k]
        local lower = string.lower(w.text)
        local candidates = index[lower]
        if candidates == nil and string.sub(lower, -1) == "s" then
            --plural of a single-word term.
            candidates = index[string.sub(lower, 1, -2)]
        end

        local matched = nil
        if candidates ~= nil then
            for _, entry in ipairs(candidates) do
                if k + #entry.words - 1 <= #words then
                    local ok = true
                    for j = 1, #entry.words do
                        local sw = string.lower(words[k + j - 1].text)
                        local tw = entry.words[j]
                        local isLast = (j == #entry.words)
                        if sw ~= tw and not (isLast and sw == tw .. "s") then
                            ok = false
                            break
                        end
                        --words must be adjacent (whitespace only between).
                        if ok and j > 1 then
                            local gap = string.sub(seg, words[k + j - 2].e + 1, words[k + j - 1].s - 1)
                            if string.find(gap, "%S") ~= nil then
                                ok = false
                                break
                            end
                        end
                    end
                    if ok then
                        matched = entry
                        break
                    end
                end
            end
        end

        if matched ~= nil and #matched.words == 1 and IsCapitalized(w.text) and not matched.creature then
            --proper-noun guard: a capitalized single-word term adjacent to
            --another capitalized word is probably part of a name ("The
            --Winded Man"); skip it - the hint falls through to the next
            --occurrence naturally.
            local prevCap = k > 1 and IsCapitalized(words[k - 1].text)
            local nextCap = k < #words and IsCapitalized(words[k + 1].text)
            if prevCap or nextCap then
                matched = nil
            end
        end

        if matched ~= nil then
            local lastWord = words[k + #matched.words - 1]
            matches[#matches + 1] = {
                from = w.s,
                to = lastWord.e,
                id = matched.id,
                underline = not washed[matched.id],
                creature = matched.creature,
            }
            washed[matched.id] = true
            k = k + #matched.words
        else
            k = k + 1
        end
    end
    return matches
end

--Mark glossary terms inside one plain-text segment (no tags). washed maps
--termid -> true once its underline has been spent for this label. Every
--match becomes a <link=glossary:id> region; the first match of each term
--also gets the underline treatment. Returns the rewritten segment.
local function GlossaryMarkSegment(seg, index, washed)
    local matches = GlossaryMatchRanges(seg, index, washed)
    if #matches == 0 then
        return seg
    end
    local out = {}
    local copied = 1 --next seg index not yet copied to out.
    for _, m in ipairs(matches) do
        out[#out + 1] = string.sub(seg, copied, m.from - 1)
        local span = string.sub(seg, m.from, m.to)
        if m.underline then
            out[#out + 1] = string.format("<link=glossary:%s>%s</link>",
                m.id, GlossaryUnderlineForm(span, m.creature))
        else
            out[#out + 1] = string.format("<link=glossary:%s>%s</link>", m.id, span)
        end
        copied = m.to + 1
    end
    out[#out + 1] = string.sub(seg, copied)
    return table.concat(out)
end

--Glossary-mark one chunk of text, hinting nothing inside a markdown link.
--Links are still markdown here -- the engine turns them into <link=...> tags
--later -- so neither half may be touched: a hint in the TARGET ends up inside
--the tag value and the link renders as literal markup, while a hint in the
--DISPLAY nests a glossary link inside the document link and the outer link
--stops responding to clicks. Matches the seamless editor, which blanks whole
--link constructs before its own glossary scan.
--
--`state` carries the position across calls, because the caller has split the
--text on <...> tags: a styled link arrives as "[", the display run, and the
--"](target)" tail in three separate segments.
local function GlossaryMarkChunk(chunk, index, washed, state)
    local out = {}
    local pos = 1
    local n = #chunk
    while pos <= n do
        if state.mode == "target" then
            local close = string.find(chunk, ")", pos, true)
            out[#out + 1] = string.sub(chunk, pos, close or n)
            pos = (close or n) + 1
            if close ~= nil then state.mode = "normal" end
        elseif state.mode == "display" then
            local close = string.find(chunk, "]", pos, true)
            out[#out + 1] = string.sub(chunk, pos, close or n)
            pos = (close or n) + 1
            if close ~= nil then
                state.mode = string.sub(chunk, pos, pos) == "(" and "target" or "normal"
            end
        else
            local open = string.find(chunk, "[", pos, true)
            out[#out + 1] = GlossaryMarkSegment(string.sub(chunk, pos, (open or n + 1) - 1), index, washed)
            if open == nil then break end
            out[#out + 1] = "["
            pos = open + 1
            state.mode = "display"
        end
    end
    return table.concat(out)
end

--Tag-aware pass over a label's final rich text. Skips <...> tag runs,
--anything inside an existing <link> or <size> run (size = skinned
--headings), and raw markdown heading lines (# ...) which the engine
--renders as headings in default-skin documents.
--`index`: the term index to mark from, when the page lays its creatures
--over the glossary (MarkdownDocument.CreatureHintIndex).
local function ApplyGlossaryHints(text, index)
    if text == nil or text == "" then
        return text
    end
    index = index or GetGlossaryIndex()
    if index == nil or next(index) == nil then
        return text
    end

    local out = {}
    local linkDepth = 0
    local sizeDepth = 0
    local i = 1
    local n = #text
    local washed = {}
    local atLineStart = true
    --tracks whether we are inside a markdown link's display or target; the
    --tag-splitting below cuts one link into several segments.
    local linkState = { mode = "normal" }
    while i <= n do
        local ch = string.sub(text, i, i)
        if ch == "<" then
            local close = string.find(text, ">", i, true)
            if close == nil then
                out[#out + 1] = string.sub(text, i)
                break
            end
            local tag = string.lower(string.sub(text, i, close))
            if string.starts_with(tag, "<link") then
                linkDepth = linkDepth + 1
            elseif tag == "</link>" then
                linkDepth = math.max(0, linkDepth - 1)
            elseif string.starts_with(tag, "<size") then
                sizeDepth = sizeDepth + 1
            elseif tag == "</size>" then
                sizeDepth = math.max(0, sizeDepth - 1)
            end
            out[#out + 1] = string.sub(text, i, close)
            i = close + 1
        else
            local nextTag = string.find(text, "<", i, true) or (n + 1)
            local seg = string.sub(text, i, nextTag - 1)
            if linkDepth > 0 or sizeDepth > 0 then
                out[#out + 1] = seg
            else
                --process line by line so raw markdown headings are skipped.
                local segOut = {}
                local pos = 1
                while pos <= #seg do
                    local nl = string.find(seg, "\n", pos, true)
                    local lineEnd = nl ~= nil and nl or (#seg + 1)
                    local line = string.sub(seg, pos, lineEnd - 1)
                    if atLineStart and string.match(line, "^#+[ \t]") ~= nil then
                        segOut[#segOut + 1] = line
                    else
                        segOut[#segOut + 1] = GlossaryMarkChunk(line, index, washed, linkState)
                    end
                    if nl ~= nil then
                        segOut[#segOut + 1] = "\n"
                        atLineStart = true
                        pos = nl + 1
                    else
                        atLineStart = false
                        pos = lineEnd
                    end
                end
                out[#out + 1] = table.concat(segOut)
            end
            i = nextTag
        end
    end
    return table.concat(out)
end

--The definition card, shared by hover tooltips, the pinned card, and the
--/glossary command. options: pinned (adds close X), close (dismiss fn).
function MarkdownDocument.CreateGlossaryCard(term, options)
    options = options or {}

    local sourceLine = nil
    local openButton = nil
    local src = term:try_get("sourceReference")
    if src ~= nil and src.docid ~= nil and src.docid ~= "none" then
        local pdfDoc = assets.pdfDocumentsTable[src.docid]
        if pdfDoc ~= nil and not pdfDoc.hidden then
            sourceLine = string.format("%s, p. %d", pdfDoc.description or "Book", src.page or 1)
            openButton = gui.Button{
                classes = {"sizeS"},
                --explicit size: the sizeS button class fixes width=57/height=26,
                --which the modal (/glossary) style context enforces literally,
                --clipping the label. Inline auto + padding renders identically
                --in every context.
                width = "auto",
                height = "auto",
                halign = "right",
                valign = "center",
                lmargin = 10,
                fontSize = 13,
                hpad = 14,
                vpad = 5,
                borderBox = false,
                text = "Open",
                click = function(element)
                    if options.close ~= nil then
                        options.close()
                    end
                    --opens at the PRINTED page (resolved against the PDF's
                    --page labels; see GlossaryTerm.OpenSourcePage).
                    GlossaryTerm.OpenSourcePage(src)
                end,
            }
        end
    end

    local headerChildren = {
        gui.Label{
            width = "auto",
            height = "auto",
            maxWidth = "100%-30",
            halign = "left",
            fontSize = 18,
            bold = true,
            color = "white",
            text = term.name or "Term",
        },
    }
    if options.pinned then
        headerChildren[#headerChildren + 1] = gui.Label{
            width = "auto",
            height = "auto",
            halign = "right",
            valign = "top",
            fontSize = 16,
            color = "#ffffff99",
            bgimage = "panels/square.png",
            bgcolor = "#00000000",
            hpad = 4,
            text = "x",
            hover = function(element) element.selfStyle.color = "#ffffff" end,
            dehover = function(element) element.selfStyle.color = "#ffffff99" end,
            click = function(element)
                if options.close ~= nil then
                    options.close()
                end
            end,
        }
    end

    local children = {
        gui.Panel{
            width = "100%",
            height = "auto",
            flow = "horizontal",
            children = headerChildren,
        },
        gui.Label{
            width = "100%",
            height = "auto",
            vmargin = 6,
            fontSize = 15,
            color = "#e8e8e8",
            text = term.definition or "",
        },
    }
    --footer: source line on the left, Share to Chat / Open on the right.
    --Always present so terms without a source reference remain shareable.
    local footerChildren = {}
    if sourceLine ~= nil then
        footerChildren[#footerChildren + 1] = gui.Label{
            width = "auto",
            height = "auto",
            halign = "left",
            valign = "center",
            fontSize = 13,
            color = "#ffffff77",
            text = sourceLine,
        }
    end
    footerChildren[#footerChildren + 1] = gui.Button{
        classes = {"sizeS"},
        --explicit size: see the Open button above -- the sizeS class width
        --clips this label in the /glossary modal's style context.
        width = "auto",
        height = "auto",
        halign = "right",
        valign = "center",
        fontSize = 13,
        hpad = 14,
        vpad = 5,
        borderBox = false,
        text = "Share to Chat",
        click = function(element)
            chat.ShareData(term)
        end,
    }
    if openButton ~= nil then
        footerChildren[#footerChildren + 1] = openButton
    end
    children[#children + 1] = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "horizontal",
        tmargin = 8,
        children = footerChildren,
    }

    return gui.Panel{
        width = 380,
        height = "auto",
        flow = "vertical",
        pad = 10,
        borderBox = true,
        bgimage = "panels/square.png",
        bgcolor = "#101010f2",
        border = 1,
        borderColor = "#ffffff47",
        --presses on the card must not reach click-away dismissers that
        --PARENT the card (the /glossary modal wrapper closes on press;
        --buttons fire on release, so a bubbled press would destroy the
        --card before its buttons could ever fire).
        swallowPress = true,
        children = children,
    }
end

--A creature hint's card. Hovering shows the creature at a glance; pinned
--(clicked), it is the whole stat block.
local function CreateCreatureCard(asset, options)
    local stats = asset.properties
    local children
    if options.pinned then
        children = {
            gui.Label{
                floating = true,
                width = "auto", height = "auto", halign = "right", valign = "top",
                fontSize = 16, color = "#ffffff99", hpad = 4,
                bgimage = "panels/square.png", bgcolor = "#00000000",
                text = "x",
                hover = function(element) element.selfStyle.color = "#ffffff" end,
                dehover = function(element) element.selfStyle.color = "#ffffff99" end,
                click = function(element)
                    if options.close ~= nil then
                        options.close()
                    end
                end,
            },
            asset:Render{
                width = 560,
                maxHeight = math.floor(dmhub.screenDimensionsBelowTitlebar.y * 0.6),
                vscroll = true,
                rpad = 12,
                borderBox = true,
            },
        }
    else
        local keywords = {}
        for keyword, _ in pairs(stats:try_get("keywords", {})) do
            keywords[#keywords + 1] = ActivatedAbility.CanonicalKeyword(keyword)
        end
        table.sort(keywords)
        children = {
            gui.Label{
                width = "100%", height = "auto",
                fontSize = 18, bold = true, color = "white",
                text = asset.name,
            },
            gui.Label{
                width = "100%", height = "auto",
                fontSize = 14, color = "#e8e8e8",
                text = string.format("%s\n%s", stats:RoleDescription(), table.concat(keywords, ", ")),
            },
            gui.Label{
                width = "100%", height = "auto", tmargin = 6,
                fontSize = 15, color = "#e8e8e8",
                text = string.format("Stamina %d    Speed %d    EV %d",
                    stats:MaxHitpoints(), stats:WalkingSpeed(), stats:EV()),
            },
            gui.Label{
                width = "100%", height = "auto", tmargin = 8,
                fontSize = 13, color = "#ffffff77",
                text = "Click for the stat block",
            },
        }
    end
    return gui.Panel{
        width = options.pinned and "auto" or 300,
        height = "auto",
        flow = "vertical",
        pad = 10,
        borderBox = true,
        bgimage = "panels/square.png",
        bgcolor = "#101010f2",
        border = 1,
        borderColor = "#ffffff47",
        swallowPress = true,
        children = children,
    }
end

--A band hint's hover card: its Malice features and how it fights. Clicking
--a band opens its compendium page rather than pinning a card.
local function CreateBandCard(band)
    local malice = {}
    for _, ability in ipairs(band.maliceAbilities) do
        malice[#malice + 1] = string.format("%s (%s Malice)", ability.name, tostring(ability:try_get("resourceNumber", "?")))
    end
    local children = {
        gui.Label{
            width = "100%", height = "auto",
            fontSize = 18, bold = true, color = "white",
            text = band.name,
        },
    }
    if #malice > 0 then
        children[#children + 1] = gui.Label{
            width = "100%", height = "auto", tmargin = 4,
            fontSize = 14, color = "#e8e8e8",
            text = table.concat(malice, "\n"),
        }
    end
    --the opening of the tactics is the gist of how the band fights.
    local tactics = string.match(band:try_get("tactics", ""), "^%s*(.-[%.!?])%s") or band:try_get("tactics", "")
    if tactics ~= "" then
        children[#children + 1] = gui.Label{
            width = "100%", height = "auto", tmargin = 6,
            fontSize = 14, color = "#e8e8e8",
            text = tactics,
        }
    end
    children[#children + 1] = gui.Label{
        width = "100%", height = "auto", tmargin = 8,
        fontSize = 13, color = "#ffffff77",
        text = "Click to open the band",
    }
    return gui.Panel{
        width = 340,
        height = "auto",
        flow = "vertical",
        pad = 10,
        borderBox = true,
        bgimage = "panels/square.png",
        bgcolor = "#101010f2",
        border = 1,
        borderColor = "#ffffff47",
        swallowPress = true,
        children = children,
    }
end

--The card for a hinted term, rules term, creature or band; nil when it
--names none of them.
local function GlossaryCardFor(termid, options)
    local asset = CreatureForHint(termid)
    if asset ~= nil then
        return CreateCreatureCard(asset, options)
    end
    local band = BandForHint(termid)
    if band ~= nil then
        return CreateBandCard(band)
    end
    local term = GlossaryTermById(termid)
    if term == nil then
        return nil
    end
    return MarkdownDocument.CreateGlossaryCard(term, options)
end

--Hover state machine: dwell with hysteresis, hide grace, wash brighten.
--Module-level: there is one cursor.
local g_glossHover = {
    link = nil,       --the glossary: link currently (or last) hovered.
    element = nil,
    startedAt = nil,  --when the (accumulated) dwell began.
    leftAt = nil,     --dehover time; nil while hovered.
    shown = false,    --tooltip currently displayed.
}

--NOTE: there is deliberately no hover restyle of the hinted span.
--Reassigning label.text mid-hover resets the engine's link-hover state
--(linkHovered reads nil until the mouse moves), which cascades into a
--phantom dehover that kills the card. The hover response is the card
--itself; the underline never changes under the cursor.

--The hover card is NOT an engine tooltip: tooltips anchor to the whole
--label panel (a full-width paragraph), which reads as center-screen. The
--card is instead placed at the mouse point on a floating host owned by the
--DisplayPanel (see hoverGlossaryTerm). It is only built when the dwell
--elapses: a panel parented at opacity 0 and revealed later never renders,
--so create-visible-at-reveal is the reliable pattern.
local GlossaryRevealCard

--Tear down the hover card. It is an engine popup owned by the panel in
--g_glossHover.owner, so it is removed by clearing that panel's popup;
--DestroySelf is the fallback if the owner is already gone.
local function GlossaryDestroyFrame()
    local frame = g_glossHover.frame
    local owner = g_glossHover.owner
    g_glossHover.frame = nil
    g_glossHover.owner = nil
    if frame == nil then
        return
    end
    pcall(function()
        if owner ~= nil and owner.valid then
            local cur = owner.popup
            if cur ~= nil and cur.id == frame.id then
                owner.popup = nil
            end
        end
    end)
    pcall(function()
        if frame.valid then
            frame:DestroySelf()
        end
    end)
end

--Destroy the hover card and reset the hover state machine.
local function GlossaryClearHoverCard()
    GlossaryDestroyFrame()
    g_glossHover.shown = false
    g_glossHover.link = nil
    g_glossHover.leftAt = nil
end

local function GlossaryHintHover(element, link)
    local now = dmhub.Time()

    local resuming = g_glossHover.link == link and g_glossHover.leftAt ~= nil
        and (now - g_glossHover.leftAt) <= GLOSSARY_HYSTERESIS
    if resuming then
        --same link within the hysteresis window: keep the accumulated
        --dwell (and the card, if it was already up).
        g_glossHover.leftAt = nil
        g_glossHover.element = element
    else
        --new link: drop any card left over from a previous term.
        GlossaryDestroyFrame()
        g_glossHover.link = link
        g_glossHover.element = element
        g_glossHover.startedAt = now
        g_glossHover.leftAt = nil
        g_glossHover.shown = false
    end

    local termid = string.sub(link, 10)
    if GlossaryTermById(termid) == nil and CreatureForHint(termid) == nil and BandForHint(termid) == nil then
        return
    end

    --the card is only built at reveal time (see GlossaryRevealCard), fully
    --visible from birth, at the mouse point read at that moment.
    local remaining = GLOSSARY_DWELL - (now - g_glossHover.startedAt)
    if g_glossHover.shown or remaining <= 0 then
        GlossaryRevealCard(element)
    else
        element:ScheduleEvent("glossaryDwell", remaining)
    end
end

GlossaryRevealCard = function(element)
    if g_glossHover.link == nil then
        return
    end
    g_glossHover.shown = true
    --build (or rebuild, repositioning at the current mouse point) the card
    --on the DisplayPanel's hover host; the handler stores it in
    --g_glossHover.frame (events fire synchronously).
    element:FireEventOnParents("hoverGlossaryTerm", string.sub(g_glossHover.link, 10))

    --one-time teach toast, latched only by explicit dismissal.
    if not g_glossaryToastSeen:Get() then
        element:FireEventOnParents("glossaryToast")
    end
end

local function GlossaryHintDehover(element, link)
    if g_glossHover.link ~= link then
        return
    end
    g_glossHover.leftAt = dmhub.Time()
    element:ScheduleEvent("glossaryHideGrace", GLOSSARY_HIDE_GRACE)
end

local function GlossaryDwellEvent(element)
    if g_glossHover.link ~= nil and g_glossHover.leftAt == nil and not g_glossHover.shown
       and element.linkHovered == g_glossHover.link then
        GlossaryRevealCard(element)
    end
end

local function GlossaryHideGraceEvent(element)
    if g_glossHover.leftAt ~= nil
       and (dmhub.Time() - g_glossHover.leftAt) >= GLOSSARY_HIDE_GRACE - 0.01 then
        GlossaryClearHoverCard()
    end
end

--Strip glossary markup from every label under root. Run after renders with
--hints off (mute/setting): pooled labels can occasionally survive a render
--without text reassignment, so stale washes are removed positively rather
--than trusting the reassignment path. Mirrors the ApplyFindMarks walk.
--`keep`: remember each label's marked text, for RestoreGlossaryMarks.
local function StripGlossaryMarks(root, keep)
    local function walk(panel)
        local ok, valid = pcall(function() return panel.valid end)
        if not ok or not valid then
            return
        end
        local text = nil
        pcall(function() text = panel.text end)
        if type(text) == "string" and string.find(text, "<link=glossary:", 1, true) ~= nil then
            local newText = text
            --legacy wash form (pooled labels from an older render).
            newText = string.gsub(newText, "<mark=#%x+><link=glossary:[^>]*>(.-)</link></mark>", "%1")
            --underline form: unwrap the link and its <u> runs.
            newText = string.gsub(newText, "<link=glossary:[^>]*>(.-)</link>", function(inner)
                inner = string.gsub(inner, "<u color=#%x+>", "")
                return (string.gsub(inner, "</?u>", ""))
            end)
            pcall(function()
                if keep then
                    panel.data.glossaryMarked = text
                end
                panel.text = newText
            end)
        end
        local kids = nil
        pcall(function() kids = panel.children end)
        if kids ~= nil then
            for _, c in ipairs(kids) do
                walk(c)
            end
        end
    end
    walk(root)
end

--Put back the marks StripGlossaryMarks(root, true) took out.
local function RestoreGlossaryMarks(root)
    local function walk(panel)
        local kids = nil
        pcall(function()
            if not panel.valid then
                return
            end
            local marked = panel.data.glossaryMarked
            if marked ~= nil then
                panel.data.glossaryMarked = nil
                panel.text = marked
            end
            kids = panel.children
        end)
        for _, c in ipairs(kids or {}) do
            walk(c)
        end
    end
    walk(root)
end

local function GlossaryHintPress(element, link)
    --the hover card must not linger over the pinned card. The label is
    --passed up because the pinned card is spawned as its popup.
    GlossaryClearHoverCard()
    element:FireEventOnParents("pinGlossaryTerm", string.sub(link, 10), element)
end

--Renders a token stream (from BreakdownRichTags with trackPositions) into an
--array of child panels, reusing panels pooled from the previous render where
--possible. ctx is a stable per-host-panel render context:
--  ctx.doc            - the document being rendered. The caller updates this
--                       before each render; pooled panels' event closures
--                       read ctx.doc so they always act on the latest doc,
--                       matching the old behavior of capturing DisplayPanel's
--                       live self upvalue.
--  ctx.embedDepth     - recursion depth for document embeds.
--  ctx.tokenExtraInfo - extraOutput table from the tokenize pass (spoiler
--                       locations, queries); replaced by the caller each render.
--  ctx.pools          - panel pools carried between renders; swapped for the
--                       new generation at the end of each call.
--  ctx.render         - per-render skin values, set by the caller before each
--                       call: skin, classes, ruledLevels, usesAlign, pageColor.
--Each top-level child panel is stamped with data.srcLine (the source line of
--the token that produced it) for content-aware preview scroll sync.
--Returns the new children array for the host panel.
local function RenderMarkdownTokens(ctx, tokens)
    --read-side aliases for the panel pools; the new generation is written
    --back into ctx.pools at the bottom.
    local m_rollableTableRowLabels = ctx.pools.rollableTableRowLabels
    local m_textPanels = ctx.pools.textPanels
    local m_richPanels = ctx.pools.richPanels
    local m_richFrames = ctx.pools.richFrames
    local m_richRows = ctx.pools.richRows
    --table-cell rows pool separately from the text/tag rich rows: pooled
    --panels keep every instance style ever written to them, and widget code
    --(e.g. RichResource's height="auto", which the selfStyle setter parses
    --as 100%) leaves overrides that resolve catastrophically when the panel
    --is later laid out inside a gui.Table row. Quarantined pools keep cell
    --panels construction-clean. (`or {}` tolerates render contexts created
    --before this pool existed.)
    local m_cellRows = ctx.pools.cellRows or {}
    local m_rollableTables = ctx.pools.rollableTables
    local m_tables = ctx.pools.tables
    local m_tableRows = ctx.pools.tableRows
    local m_dividers = ctx.pools.dividers
    local m_headingRules = ctx.pools.headingRules
    local m_powerTables = ctx.pools.powerTables
    local m_embeds = ctx.pools.embeds
    local m_treeNodes = ctx.pools.treeNodes
    local m_blockquotes = ctx.pools.blockquotes
    local m_styleblocks = ctx.pools.styleblocks

    local embedDepth = ctx.embedDepth

    --per-render skin values resolved by the caller.
    local resolvedSkin = ctx.render.skin
    local resolvedClasses = ctx.render.classes
    local ruledLevels = ctx.render.ruledLevels
    local usesAlign = ctx.render.usesAlign
    local pageColor = ctx.render.pageColor

    local children = {}
    local childrenStack = {} --stack used by collapse nodes.
    local treeNodeStack = {}
    local newRollableTables = {}
    local newTables = {}
    local newTableRows = {}
    local newRollableTableRowLabels = {}
    local newTextPanels = {}
    local newRichPanels = {}
    local newRichFrames = {}
    local newRichRows = {}
    local newCellRows = {}
    local newPowerTables = {}
    local newEmbeds = {}
    local newTreeNodes = {}
    local newBlockquotes = {}
    local newStyleblocks = {}
    local currentRichRow = nil

    local rollableTablesByName = {}

    local newDividers = {}
    local newHeadingRules = {}

    local currentRollableTable = nil --the panel controlling the current rollable table.
    local currentTable = nil
    local currentTableRow = nil

    local tagsSeen = {}

    -- Content-aware preview scroll: tag each top-level child with the source line
    -- of the token that produced it. Capture the children array + length at the
    -- start of each iteration and stamp whatever got appended at the end. This
    -- survives the collapse-node array swap (the captured ref still points at the
    -- table the appends went to) and rich-row batching (a row is appended once, in
    -- its first tag's iteration, so it is stamped with that line). lastStampLine
    -- carries the last known line forward for the rare token with none.
    local lastStampLine = 1
    for i, token in ipairs(tokens) do
        local stampChildren = children
        local stampFrom = #children + 1
        local stampLine = token.srcLine or lastStampLine
        if token.srcLine ~= nil then lastStampLine = token.srcLine end
        if token.type == "justification" then
            --pass, nothing needed here.
        elseif token.type == "collapse_node" then
            local panel = m_treeNodes[#newTreeNodes + 1] or CreateTreeNodePanel()
            ApplyBlockFrame(panel, ((resolvedSkin.blocks or {}).collapse or {}).box)
            if m_treeNodes[#newTreeNodes + 1] ~= nil then
                panel:Unparent()
            end
            children[#children + 1] = panel
            newTreeNodes[#newTreeNodes + 1] = panel
            childrenStack[#childrenStack + 1] = children
            children = {}
            treeNodeStack[#treeNodeStack + 1] = panel

            panel:FireEventTree("refreshTreeNode", token.title or "")
        elseif token.type == "end_collapse_node" then
            local panel = treeNodeStack[#treeNodeStack]
            treeNodeStack[#treeNodeStack] = nil
            panel:FireEventTree("refreshTreeChildren", children)
            ApplyBlockInner(panel, ((resolvedSkin.blocks or {}).collapse or {}).inner, "collapse")
            children = childrenStack[#childrenStack]
            childrenStack[#childrenStack] = nil
        elseif token.type == "embed" then
            local embed = trim(token.text:sub(3, -2))
            local original = embed
            local count = 0

            while newEmbeds[embed] ~= nil and count < 8 do
                count = count + 1
                embed = string.format("%s|%d", original, count)
            end

            if m_embeds[embed] then
                newEmbeds[embed] = m_embeds[embed]
                newEmbeds[embed]:Unparent()
            else
                local doc = CustomDocument.ResolveLink(original)
                if doc ~= nil then
                    newEmbeds[embed] = CustomDocument.CreateEmbeddablePanel(doc, { embedDepth = embedDepth, hostPageColor = pageColor }) or
                    false
                else
                    newEmbeds[embed] = false
                end
            end

            if newEmbeds[embed] ~= false then
                ApplyBlockFrame(newEmbeds[embed], (resolvedSkin.embed or {}).box)
                children[#children + 1] = newEmbeds[embed]
            end
        elseif token.type == "power_roll" then
            currentRollableTable = nil
            currentTable = nil
            currentTableRow = nil
            currentRichRow = nil

            --A getter, not ctx.doc: the panel is pooled and ctx.doc is reassigned
            --to a new object on every refresh (see PowerRollDisplay).
            local panel = m_powerTables[#newPowerTables + 1] or PowerRollDisplay(function() return ctx.doc end)
            ApplyBlockFrame(panel, ((resolvedSkin.blocks or {}).powerRoll or {}).box)
            panel:FireEventTree("refreshPowerRoll", token)
            ApplyBlockInner(panel, ((resolvedSkin.blocks or {}).powerRoll or {}).inner, "powerRoll")
            newPowerTables[#newPowerTables + 1] = panel
            children[#children + 1] = panel
        elseif token.type == "divider" then
            currentRollableTable = nil
            currentTable = nil
            currentTableRow = nil
            currentRichRow = nil

            local divider = m_dividers[#newDividers + 1] or gui.Divider {
                tmargin = 0,
                bmargin = 0,
                valign = "top",
                width = "100%",
            }
            --The gradient must be cleared with the colour or it washes the colour back out.
            --Pooled dividers are reused, so every branch assigns rather than falling through.
            local rule = resolvedSkin.rule or {}
            if rule.thickness then divider.selfStyle.height = rule.thickness end
            local ruleColor = SkinColor(rule.color)
            if ruleColor ~= nil then
                divider.selfStyle.bgcolor = ruleColor
                divider.selfStyle.gradient = nil
            else
                --Clearing to nil would leave an unskinned divider invisible.
                divider.selfStyle.bgcolor = Styles.textColor
                divider.selfStyle.gradient = Styles.horizontalGradient
            end
            --Assigns on both branches, as the note above requires: a pooled divider
            --that once carried a margin otherwise keeps it after the stylesheet drops
            --it back to 0, which the editor's live preview shows immediately.
            local ruleMargin = (type(rule.margin) == "number" and rule.margin > 0) and rule.margin or 0
            divider.selfStyle.tmargin = ruleMargin
            divider.selfStyle.bmargin = ruleMargin

            newDividers[#newDividers + 1] = divider
            children[#children + 1] = divider
        elseif token.type == "rollable_table" then
            local tableName = token.name
            local count = rollableTablesByName[tableName] or 0
            rollableTablesByName[tableName] = count + 1
            if count > 0 then
                tableName = string.format("%s|%d", tableName, count)
            end

            local panel = m_rollableTables[tableName] or gui.Label {
                classes = { "bold", "link" },
                data = {
                    rolls = {},
                    diceToRollId = {},

                },
                valign = "top",
                fontSize = CustomDocument.ScaleFontSize(18),
                width = "auto",
                height = "auto",
                halign = "left",
                text = string.format("%s (Roll %s)", token.name, token.dice),
                textAlignment = "left",

                diceface = function(element, guid, num, timeRemaining)
                    local rollid = element.data.diceToRollId[guid]
                    if rollid ~= nil and element.data.rolls[rollid] ~= nil and element.data.rolls[rollid].totals[guid] ~= nil then
                        element.data.rolls[rollid].totals[guid] = num
                        local total = 0
                        for _,v in pairs(element.data.rolls[rollid].totals) do
                            total = total + v
                        end

                        if element.data.rowList ~= nil then
                            for i,row in ipairs(element.data.rowList) do
                                if row.data.range ~= nil and total >= row.data.range.min and total <= row.data.range.max then
                                    row:SetClassTree("highlight", true)
                                else
                                    row:SetClassTree("highlight", false)
                                end
                            end
                        end

                    end
                end,

                create = function(element)
                    element.data.eventHandler = dmhub.RegisterEventHandler("DiceRoll", function(info)
                        if info.properties ~= nil and rawget(info.properties, "tableRef") then
                            local rollid = dmhub.GenerateGuid()
                            element.data.rolls[rollid] = {
                                info = info,
                                totals = {},
                                table = info.properties.tableRef:GetTable(),
                                bonus = info.total - info.naturalRoll,
                                total = info.total,
                            }
                            local ref = rawget(info.properties, "tableRef")
                            if ref.docid == ctx.doc.id and ref.tableid == tableName then
                                local rolls = info.rolls
                                for i,roll in ipairs(rolls) do
                                    local events = chat.DiceEvents(roll.guid)
                                    events:Listen(element)
                                    element.data.diceToRollId[roll.guid] = rollid
                                    element.data.rolls[rollid].totals[roll.guid] = 0

                                    if roll.partnerguid ~= nil then
                                        local partnerEvents = chat.DiceEvents(roll.partnerguid)
                                        partnerEvents:Listen(element)
                                        element.data.diceToRollId[roll.partnerguid] = rollid
                                        element.data.rolls[rollid].totals[roll.partnerguid] = 0
                                    end
                                end
                            end
                        end
                    end)
                end,

                destroy = function(element)
                    if element.data.eventHandler ~= nil then
                        dmhub.DeregisterEventHandler(element.data.eventHandler)
                        element.data.eventHandler = nil
                    end
                end,

                press = function(element)

                    local ref = RollTableReference.CreateDocumentReference(ctx.doc.id, tableName)
                    if not ctx.doc:IsPlayerView(element) then
                        LaunchablePanel.LaunchPanelByName("Request Rolls", {
                            title = token.name,
                            checkType = "Table",
                            check = RollCheck.new{
                                type = "table",
                                id = "custom",
                                group = "custom",
                                text = token.name,
                                tableRef = ref,
                                rollProperties = RollOnTableProperties.new{
                                    tableRef = ref,
                                },
                            }
                            --characteristics = characteristics,
                            --skills = skills,
                        })
                    else
                        local charToken = dmhub.selectedOrPrimaryTokens[1]
                        local rollArgs = {
                            title = "Roll on Table",
                            description = token.name,
                            roll = token.dice,
                            tableRef = ref,
                            type = "table",
                            creature = charToken and charToken.properties or nil,
                            rollProperties = RollOnTableProperties.new{
                                tableRef = ref,
                            },
                            completeRoll = function(rollInfo)
                                RollOnTableProperties.NotifyRolled(charToken and charToken.properties or nil, ref, rollInfo)
                            end,
                        }

                        GameHud.instance.rollDialog.data.ShowDialog(rollArgs)
                    end
                end,
            }

            panel.data.tableData = ctx.doc:GetRollableTable(tableName)
            panel.data.rollInfo = panel.data.tableData:CalculateRollInfo()
            panel.data.table = nil
            currentRollableTable = panel

            ApplyBlockFrame(panel, ((resolvedSkin.blocks or {}).rollableTable or {}).box)

            if m_rollableTables[tableName] ~= nil then
                panel:Unparent()
            end

            newRollableTables[tableName] = panel

            children[#children + 1] = panel
        elseif token.type == "row" and token.separator then
            --GitHub-style header separator (|---|:---:|): renders nothing.
            --Its render effects -- per-column alignments and the header-row
            --declaration -- ride the enclosing table (the table-creation
            --look-ahead already set both; re-assert for consistency). A
            --separator is only recognized directly under a table's first
            --row, so currentTable is already live here.
            if currentTable ~= nil then
                currentTable.data.alignments = token.alignments
                currentTable.data.hasHeader = true
            end
            currentRichRow = nil
            currentTableRow = nil
        elseif token.type == "row" then
            currentRichRow = nil
            if currentTable == nil then
                -- The frame (border/bg/pad) goes on a wrapper panel, NOT the
                -- gui.Table itself: a gui.Table lays out its cells from its own
                -- origin and ignores the panel's pad, so a frame applied directly
                -- leaves the upper-left cells sitting outside the box. The wrapper
                -- is a normal panel whose pad insets the Table correctly. m_tables
                -- caches the wrapper; the Table persists inside it as
                -- wrapper.data.tablePanel.
                -- Pick the block (rollable tables share the row path) and its
                -- inner config; row colors are applied via the Table's own
                -- `styles`, which can only be set at construction -- so rebuild
                -- the Table when the inner config changes (the journalStyles
                -- monitor already re-renders the document on any style edit).
                local blockKey = (currentRollableTable ~= nil) and "rollableTable" or "table"
                local blockSkin = (resolvedSkin.blocks or {})[blockKey] or {}
                local innerSig = TableInnerSig(blockSkin.inner)
                local function NewInnerTable()
                    return gui.Table {
                        halign = "left",
                        valign = "top",
                        width = "auto",
                        height = "auto",
                        flow = "vertical",
                        styles = TableInnerStyles(blockSkin.inner),
                    }
                end
                local tableWrapper = m_tables[#newTables + 1]
                if tableWrapper == nil then
                    local tbl = NewInnerTable()
                    tableWrapper = gui.Panel {
                        flow = "vertical",
                        width = "auto",
                        height = "auto",
                        halign = "left",
                        valign = "top",
                        lmargin = 6,
                        tbl,
                    }
                    tableWrapper.data.tablePanel = tbl
                    tableWrapper.data.innerSig = innerSig
                elseif tableWrapper.data.innerSig ~= innerSig then
                    -- inner styling changed: rebuild the Table with new styles.
                    local tbl = NewInnerTable()
                    tableWrapper.data.tablePanel = tbl
                    tableWrapper.children = { tbl }
                    tableWrapper.data.innerSig = innerSig
                end
                currentTable = tableWrapper.data.tablePanel

                currentTable.data.children = {}
                --pooled table: clear alignments/header state from a previous
                --render; a separator row (if any) re-establishes them.
                currentTable.data.alignments = nil
                currentTable.data.hasHeader = nil
                --the skin's table-header text styling; applied to the first
                --row's labels only when hasHeader is set (a separator row
                --declares the header -- separator-less tables keep the
                --legacy look, so existing documents are unaffected).
                currentTable.data.headerSkin = blockSkin.header

                --look ahead for a GitHub-style separator row directly under
                --this first row: its alignments and header styling apply to
                --the whole table INCLUDING this header row, which renders
                --before the separator token is reached. The next "row" token
                --in the stream is either our separator or another table's
                --first row (never flagged), so scanning to it is safe.
                for j = i + 1, #tokens do
                    if tokens[j].type == "row" then
                        if tokens[j].separator then
                            currentTable.data.alignments = tokens[j].alignments
                            currentTable.data.hasHeader = true
                        end
                        break
                    end
                end

                ApplyBlockFrame(tableWrapper, blockSkin.box)

                if currentRollableTable ~= nil then
                    currentRollableTable.data.table = currentTable
                    currentRollableTable.data.row = 1
                end

                newTables[#newTables + 1] = tableWrapper
                currentTableRow = nil
                children[#children + 1] = tableWrapper
            end

            currentTableRow = m_tableRows[#newTableRows + 1] or gui.TableRow {
                width = "auto",
                height = "auto",
            }

            if m_tableRows[#newTableRows + 1] ~= nil then
                currentTableRow:Unparent()
            end

            currentTableRow.data.children = {}

            -- First row of each table is the markdown header row (followed
            -- by `|---|`). Toggle the headerRow class so the cascade's
            -- {row, headerRow} / {label, parent:headerRow} rules apply.
            -- SetClass with a boolean correctly clears the class on rows
            -- that were previously a header row but got repositioned.
            local isHeaderRow = #currentTable.data.children == 0
            currentTableRow:SetClass("headerRow", isHeaderRow)
            --always assigned: rows are pooled.
            currentTableRow.data.isHeaderRow = isHeaderRow or nil

            newTableRows[#newTableRows + 1] = currentTableRow

            currentTable.data.children[#currentTable.data.children + 1] = currentTableRow

            if currentRollableTable ~= nil then
                local rollInfo = currentRollableTable.data.rollInfo
                local range = rollInfo.rollRanges[currentRollableTable.data.row]
                if range ~= nil then
                    newRollableTableRowLabels[#newRollableTableRowLabels + 1] = m_rollableTableRowLabels[#newRollableTableRowLabels + 1] or gui.Label{
                        classes = { "bold" },
                        fontSize = 16,
                        width = 70,
                        halign = "left",
                        height = "auto",
                    }

                    local label = newRollableTableRowLabels[#newRollableTableRowLabels]
                    label:Unparent()
                    label.text = RollTable.FormatRange(range) .. "."

                    currentRollableTable.data.rowList = currentRollableTable.data.rowList or {}
                    currentRollableTable.data.rowList[currentRollableTable.data.row] = currentTableRow
                    currentTableRow.data.range = range

                    currentTableRow.data.children[#currentTableRow.data.children + 1] = label
                end

                currentRollableTable.data.row = currentRollableTable.data.row + 1
            end
        elseif token.type == "end_row" then
            currentTableRow = nil
            currentRichRow = nil
        elseif token.type == "cell" then
            --cells draw from their own pool (see m_cellRows above), so the
            --panel is guaranteed construction-clean: no stale height/pad
            --overrides from a life as a text or tag row.
            currentRichRow = m_cellRows[#newCellRows + 1] or gui.Panel {
                flow = "horizontal",
                height = "auto",
                vmargin = 0,
                pad = 4,
            }
            if m_cellRows[#newCellRows + 1] ~= nil then
                currentRichRow:Unparent()
            end
            currentRichRow.data.children = {}
            currentRichRow.data.tagInRow = false
            currentRichRow.selfStyle.wrap = false
            currentRichRow.selfStyle.width = "auto"
            currentRichRow.selfStyle.valign = "center"

            --scan for the number of cells in this row, and this cell's
            --1-based column index (for separator-declared alignments).
            local beginRowIndex = i
            for j=i,1,-1 do
                if tokens[j].type == "row" then
                    beginRowIndex = j
                    break
                end
            end

            local cellIndex = 0
            for j=beginRowIndex,i do
                if tokens[j].type == "cell" then
                    cellIndex = cellIndex + 1
                end
            end

            local cellCount = 0
            for j=beginRowIndex,#tokens do
                if tokens[j].type == "end_row" then
                    break
                elseif tokens[j].type == "cell" then
                    cellCount = cellCount + 1
                end
            end

            local cellWidth = math.floor(100 / cellCount)
            local tableHeaderSpacing = 0
            if currentRollableTable ~= nil then
                tableHeaderSpacing = 80/cellCount
            end

            currentRichRow.selfStyle.maxWidth = string.format("%d%%-%d", round(cellWidth), round(tableHeaderSpacing))

            --Unused here; read further down the loop by the fillsCell branch.
            currentRichRow.data.cellWidth = cellWidth
            currentRichRow.data.cellSpacing = tableHeaderSpacing

            --column alignment from a GitHub-style separator row, if declared.
            --Tables render COMPACT by default (auto-width cells sized to
            --content); declaring alignments opts the table into fixed
            --percent-width cells, because alignment needs stable column
            --slots to mean anything. The extra 10 covers the rich row's pad
            --(4 each side) plus slack so N fixed-width cells plus the
            --table's margin still fit inside the page; without it the last
            --column's right-aligned text lands past the panel edge and is
            --stencil-clipped. Always assigned: pooled cell rows must not
            --carry a previous render's alignment.
            local align = nil
            if currentTable ~= nil and currentTable.data.alignments ~= nil then
                align = currentTable.data.alignments[cellIndex]
                currentRichRow.selfStyle.width = string.format("%d%%-%d", round(cellWidth), round(tableHeaderSpacing) + 10)
            end
            currentRichRow.data.cellAlign = align

            --header-row cell (a separator row declared this table's first
            --row a header): carry the skin's table-header text styling for
            --the text branch to apply to the cell's labels. Always
            --assigned: pooled rich rows must not keep a stale header skin.
            local headerSkin = nil
            if currentTable ~= nil and currentTable.data.hasHeader == true
               and currentTableRow ~= nil and currentTableRow.data.isHeaderRow == true then
                headerSkin = currentTable.data.headerSkin
            end
            currentRichRow.data.headerSkin = headerSkin

            newCellRows[#newCellRows + 1] = currentRichRow
            if currentTableRow ~= nil then
                currentTableRow.data.children[#currentTableRow.data.children + 1] = currentRichRow
            end
        elseif token.type == "text" and token.justification == nil and token.text == "\n" and currentRichRow ~= nil then
            --this special case doesn't require inserting a text panel. Instead we just end the rich row of content.
            currentRichRow = nil
        elseif token.type == "text" then
            if currentTable ~= nil and currentTableRow == nil then
                --end of table.
                currentRollableTable = nil
                currentRichRow = nil
                currentTable = nil
            end

            local function MakeTextLabel()
                return gui.Label {
                    classes = {"fg"},
                    width = "auto",
                    height = "auto",
                    maxWidth = "100%",
                    valign = "center",
                    vmargin = 0,
                    markdown = true,
                    markdownStyle = g_markdownStyle,
                    textAlignment = "topleft",
                    fontSize = CustomDocument.ScaleFontSize(14),
                    pad = 0,
                    links = true,
                    hoverLink = function(element, link)
                        if string.starts_with(link, "spoiler:") then
                            return
                        end
                        if string.starts_with(link, "glossary:") then
                            GlossaryHintHover(element, link)
                            return
                        end
                        CustomDocument.PreviewLink(element, link)
                    end,
                    dehoverLink = function(element, link)
                        if string.starts_with(link, "glossary:") then
                            GlossaryHintDehover(element, link)
                            return
                        end
                        element.tooltip = nil
                    end,
                    glossaryDwell = function(element)
                        GlossaryDwellEvent(element)
                    end,
                    glossaryHideGrace = function(element)
                        GlossaryHideGraceEvent(element)
                    end,
                    rightClick = function(element)
                        if element.linkHovered == nil then return end
                        local link = element.linkHovered
                        if string.starts_with(link, "spoiler:") then return end
                        local doc = CustomDocument.ResolveLink(link)
                        if doc == nil then return end

                        -- Only show context menu for navigable document types
                        local isNavigable = false
                        if type(doc) == "table" or type(doc) == "userdata" then
                            if doc.IsDerivedFrom and doc.IsDerivedFrom("CustomDocument") and (doc --[[@as CustomDocument]]):try_get("id") then
                                isNavigable = true
                            elseif MarkdownRender.IsRenderable(doc) then
                                isNavigable = true
                            end
                        end
                        if not isNavigable then return end

                        element.popup = gui.ContextMenu {
                            entries = {
                                {
                                    text = "Open in New Tab",
                                    click = function()
                                        element.popup = nil
                                        CustomDocument.OpenContent(doc)
                                    end,
                                },
                            },
                        }
                    end,
                    press = function(element)
                        if element.popup then
                            element.popup = nil
                            return
                        end
                        if element.linkHovered ~= nil and string.starts_with(element.linkHovered, "glossary:") then
                            GlossaryHintPress(element, element.linkHovered)
                            return
                        end
                        if element.linkHovered ~= nil then
                            local link = element.linkHovered
                            if string.starts_with(link, "spoiler:") then
                                local spoilerValue = link:sub(9)
                                local spoilerInfo = (ctx.tokenExtraInfo.spoilers or {})[spoilerValue]
                                if spoilerInfo == nil then
                                    return
                                end

                                local applied = ctx.doc:MutateLine(spoilerInfo.lineIndex, spoilerInfo.lines[spoilerInfo.lineIndex], function(line)
                                    for i=spoilerInfo.linepos,#line do
                                        if line:sub(i,i) == "{" then
                                            if line:sub(i+1,i+1) == "!" then
                                                return line:sub(1,i) .. line:sub(i+2)
                                            end
                                            return line:sub(1,i) .. "!" .. line:sub(i+1)
                                        end
                                    end
                                    return nil
                                end)

                                if applied then
                                    ctx.doc:Upload()
                                end

                                return
                            end

                            local doc = CustomDocument.ResolveLink(element.linkHovered)
                            if doc ~= nil then
                                -- Try in-place navigation for real document types only.
                                -- Renderable content (e.g. an item/spell link) wraps into a
                                -- transient MarkdownDocument that is never written to the
                                -- table, so navigateToDocument (which looks up by id) can't
                                -- resolve it -- let those fall through to OpenContent instead.
                                local navigableDocId = nil
                                if type(doc) == "table" or type(doc) == "userdata" then
                                    if doc.IsDerivedFrom and doc.IsDerivedFrom("CustomDocument") and (doc --[[@as CustomDocument]]):try_get("id") then
                                        navigableDocId = doc.id
                                    end
                                end

                                if navigableDocId then
                                    local dialogPanel = element:FindParentWithClass("framedPanel")
                                    if dialogPanel and dialogPanel.data and dialogPanel.data.history then
                                        dialogPanel:FireEvent("navigateToDocument", navigableDocId)
                                        return
                                    end
                                end

                                -- Fall back to opening in new window
                                CustomDocument.OpenContent(doc)
                            else
                                local guid = dmhub.GenerateGuid()
                                local markdownDoc = MarkdownDocument.new {
                                    id = guid,
                                    description = element.linkHovered,
                                    content = "# " .. element.linkHovered,
                                    annotations = {},
                                }

                                dmhub.SetAndUploadTableItem(MarkdownDocument.tableName, markdownDoc)
                                markdownDoc:ShowDocument { edit = true }
                            end
                        end
                    end,
                }
            end
            if ruledLevels == nil or not TextHasRuledHeading(token.text, ruledLevels) then
                -- Fast path: skin has no ruled headings, or this run
                -- contains no ruled heading line -> single label, unchanged.
                local textPanel = m_textPanels[#newTextPanels + 1] or MakeTextLabel()

                textPanel.selfStyle.halign = token.justification or "left"
                --pooled labels: an aligned table cell sets textAlignment and
                --a table-header cell sets bold/fontSize/color, so every
                --acquisition re-establishes the construction defaults. The
                --color reset is flag-tracked -- other code (ApplyBlockInner)
                --also writes selfStyle.color and owns its own restore.
                textPanel.selfStyle.textAlignment = "topleft"
                textPanel.selfStyle.bold = false
                --nil is not a legal fontSize clear ("Unrecognized font size"
                --warning); re-assert the construction value instead.
                textPanel.selfStyle.fontSize = CustomDocument.ScaleFontSize(14)
                if textPanel.data.headerColored then
                    textPanel.selfStyle.color = nil
                    textPanel.data.headerColored = nil
                end

                if m_textPanels[#newTextPanels + 1] ~= nil then
                    textPanel:Unparent()
                end

                local text = token.text
                if string.starts_with(text, "\n") then
                    text = text:sub(2)
                end
                --the text's lines before skinning, for placing drops between
                --them (DisplayPanel LabelDropLine).
                textPanel.data.dropText = text

                --make it so that leading or trailing spaces are non-breaking
                if string.starts_with(text, " ") then
                    text = "<color=#00000000>.</color>" .. text:sub(2)
                end

                if string.ends_with(text, " ") then
                    text = text:sub(1, -2) .. "<color=#00000000>.</color>"
                end

                local finalText = ApplySkinToText(ApplyInlineClasses(text, resolvedClasses), resolvedSkin)
                if ctx.render.glossaryHints then
                    finalText = ApplyGlossaryHints(finalText, ctx.render.creatureIndex)
                end
                textPanel.text = finalText
                newTextPanels[#newTextPanels + 1] = textPanel

                --find if the string only has a newline at the end or no newline,
                --in which case it can go inline.
                if (currentRichRow ~= nil and token.text:match("^[^\n]*\n?$") ~= nil) or (currentRichRow == nil and string.find(token.text, "\n") == nil) then
                    if currentRichRow == nil then
                        currentRichRow = m_richRows[#newRichRows + 1] or gui.Panel {
                            flow = "horizontal",
                            height = "auto",
                            vmargin = 0,
                        }
                        if m_richRows[#newRichRows + 1] ~= nil then
                            currentRichRow:Unparent()
                        end
                        currentRichRow.selfStyle.width = "100%"
                        currentRichRow.selfStyle.valign = "top"
                        currentRichRow.selfStyle.maxWidth = nil
                        currentRichRow.data.children = {}
                        currentRichRow.data.tagInRow = false
                        currentRichRow.selfStyle.wrap = false
                        newRichRows[#newRichRows + 1] = currentRichRow
                        children[#children + 1] = currentRichRow
                    end

                    if token.justification then
                        currentRichRow.selfStyle.width = "100%"
                    end

                    textPanel.selfStyle.width = "auto"
                    if currentRichRow.data.tagInRow and token.justification == nil then
                        --text following a rich tag: a %-maxWidth is measured from
                        --the label's own left edge, so "100%" overflows the row by
                        --the tag's width. Pull it in so text fits beside a small
                        --tag (a bare checkbox is ~34px); when the tag is wider the
                        --row's wrap drops the text to its own near-full-width line.
                        textPanel.selfStyle.maxWidth = "100%-40"
                    else
                        textPanel.selfStyle.maxWidth = "100%"
                    end
                    textPanel.selfStyle.valign = "center"
                    --table-cell column alignment (from a GitHub-style separator
                    --row): fill the fixed-width cell and align the text inside.
                    --(the acquisition site above reset textAlignment already.)
                    local cellAlign = currentRichRow.data.cellAlign
                    if cellAlign == "center" or cellAlign == "right" then
                        textPanel.selfStyle.width = "100%"
                        textPanel.selfStyle.textAlignment = cond(cellAlign == "center", "top", "topright")
                    end
                    --table header row (declared by a |---| separator): style
                    --the label per the skin's table-header config. sizePct is
                    --relative to the body label size (14); bold defaults on.
                    --(the acquisition site reset bold/fontSize/color.)
                    local headerSkin = currentRichRow.data.headerSkin
                    if headerSkin ~= nil then
                        if headerSkin.bold ~= false then
                            textPanel.selfStyle.bold = true
                        end
                        local pct = headerSkin.sizePct
                        if type(pct) == "number" and pct > 0 and pct ~= 100 then
                            textPanel.selfStyle.fontSize = CustomDocument.ScaleFontSize(14 * pct / 100)
                        end
                        local headerColor = SkinColor(headerSkin.color)
                        if headerColor ~= nil then
                            textPanel.selfStyle.color = headerColor
                            textPanel.data.headerColored = true
                        end
                    end
                    currentRichRow.data.children[#currentRichRow.data.children + 1] = textPanel
                else
                    -- Only widen for stylesheet alignment when the author did not set an explicit
                    -- :>/:<> justification (which positions an auto-width label via panel halign).
                    textPanel.selfStyle.width = (usesAlign and not token.justification) and "100%" or "auto"
                    textPanel.selfStyle.maxWidth = "100%"
                    textPanel.selfStyle.valign = "top"
                    children[#children + 1] = textPanel
                end

                if currentRichRow ~= nil and string.find(token.text, "\n") then
                    currentRichRow = nil
                end
            else
                -- Split path: ruled headings present; emit one label per
                -- segment and a rule panel after each ruled-heading segment.
                -- Does NOT use the rich-row inline branch (block content).
                currentRichRow = nil
                local text = token.text
                if string.starts_with(text, "\n") then
                    text = text:sub(2)
                end
                if string.starts_with(text, " ") then
                    text = "<color=#00000000>.</color>" .. text:sub(2)
                end
                if string.ends_with(text, " ") then
                    text = text:sub(1, -2) .. "<color=#00000000>.</color>"
                end
                local segments = SplitRunAtRuledHeadings(text, ruledLevels)
                for _, seg in ipairs(segments) do
                    local label = m_textPanels[#newTextPanels + 1] or MakeTextLabel()
                    label.selfStyle.halign = token.justification or "left"
                    label.selfStyle.textAlignment = "topleft" --pooled: see fast path.
                    --a segment is not the whole token, so drops stay by block.
                    label.data.dropText = nil
                    if m_textPanels[#newTextPanels + 1] ~= nil then
                        label:Unparent()
                    end
                    -- Only widen for stylesheet alignment when the author did not set an explicit
                    -- :>/:<> justification (which positions an auto-width label via panel halign).
                    label.selfStyle.width = (usesAlign and not token.justification) and "100%" or "auto"
                    label.selfStyle.maxWidth = "100%"
                    label.selfStyle.valign = "top"
                    local finalText = ApplySkinToText(
                        ApplyInlineClasses(seg.text, resolvedClasses),
                        resolvedSkin,
                        { ruledLevels = ruledLevels })
                    if ctx.render.glossaryHints then
                        finalText = ApplyGlossaryHints(finalText, ctx.render.creatureIndex)
                    end
                    label.text = finalText
                    newTextPanels[#newTextPanels + 1] = label
                    children[#children + 1] = label
                    if seg.ruleLevel ~= nil then
                        local h = (resolvedSkin.headings or {})[seg.ruleLevel]
                        local rulePanel = m_headingRules[#newHeadingRules + 1]
                        if rulePanel == nil then
                            rulePanel = BuildHeadingRulePanel(nil, h)
                        else
                            BuildHeadingRulePanel(rulePanel, h)
                            rulePanel:Unparent()
                        end
                        newHeadingRules[#newHeadingRules + 1] = rulePanel
                        children[#children + 1] = rulePanel
                    end
                end
            end
        elseif token.type == "blockquote" then
            currentRichRow = nil
            local blockquote = m_blockquotes[#newBlockquotes + 1] or gui.Panel {
                classes = {"blockQuote"},
                width = "100%",
                height = "auto",
                halign = "left",
                valign = "top",
                flow = "horizontal",
                savedoc = function(element)
                    element:HaltEventPropagation()
                end,
                refreshDocument = function(element)
                    element:HaltEventPropagation()
                end,
                editDocument = function(element)
                    element:HaltEventPropagation()
                end,
                refreshTag = function(element)
                    element:HaltEventPropagation()
                end,

                gui.MarkdownLabel{
                    width = "100%-20",
                    halign = "right",
                    markdownText = function(element, text)
                        element:HaltEventPropagation()
                        element.text = text
                    end,
                }
            }

            if m_blockquotes[#newBlockquotes + 1] ~= nil then
                blockquote:Unparent()
            end

            blockquote:FireEventTree("markdownText", SkinQuoteText(resolvedSkin.quote, token.text))

            ApplyQuoteFrame(blockquote, resolvedSkin.quote)

            newBlockquotes[#newBlockquotes + 1] = blockquote

            children[#children+1] = blockquote

        elseif token.type == "styleblock" then
            currentRichRow = nil
            local cls = resolvedClasses[token.className]
            local styleblock = m_styleblocks[#newStyleblocks + 1] or gui.Panel {
                width = "100%",
                height = "auto",
                halign = "left",
                valign = "top",
                flow = "vertical",
                borderBox = true,
                savedoc = function(element) element:HaltEventPropagation() end,
                refreshDocument = function(element) element:HaltEventPropagation() end,
                editDocument = function(element) element:HaltEventPropagation() end,
                refreshTag = function(element) element:HaltEventPropagation() end,
                gui.MarkdownLabel{
                    width = "100%",
                    markdownText = function(element, text)
                        element:HaltEventPropagation()
                        element.text = text
                    end,
                }
            }

            -- Apply the class box props (graceful when class is missing or
            -- not a block class -> renders as a plain unstyled panel).
            local box = (type(cls) == "table" and cls.kind == "block" and cls.box) or {}
            ApplyBlockFrame(styleblock, box)

            if m_styleblocks[#newStyleblocks + 1] ~= nil then
                styleblock:Unparent()
            end

            local innerText = token.text
            if type(cls) == "table" and cls.kind == "block" and cls.text ~= nil then
                innerText = SkinClassTextMarkup(cls.text, token.text)
            end
            styleblock:FireEventTree("markdownText", innerText)

            newStyleblocks[#newStyleblocks + 1] = styleblock
            children[#children + 1] = styleblock

        elseif token.type == "tag" then
            if currentTable ~= nil and currentTableRow == nil then
                --end of table.
                currentRollableTable = nil
                currentRichRow = nil
                currentTable = nil
            end

            local text, suffix
            local match = regex.MatchGroups(token.text, "^(?<text>.+?):(?<name>.+)$")
            if match ~= nil then
                text = match.text
                suffix = match.name
            end

            local text, suffix = token.text:match("^(.-):(.*)$")
            if suffix == nil then
                text = token.text
            end

            local fullname = token.text
            local richTagFromPattern = nil

            local patternMatch = nil

            for key, richTag in pairs(MarkdownDocument.RichTagRegistry) do
                if richTag.pattern then
                    patternMatch = regex.MatchGroups(token.text, richTag.pattern)
                    if patternMatch ~= nil then
                        fullname = key
                        text = key
                        richTagFromPattern = richTag
                        break
                    end
                end
            end

            local richTagInfo = MarkdownDocument.RichTagRegistry[string.lower(text)]

            if richTagInfo ~= nil then
                local candidate = fullname
                local index = 1
                while tagsSeen[candidate] do
                    candidate = fullname .. '-' .. index
                    index = index + 1
                end

                tagsSeen[candidate] = true

                local richTag
                
                if richTagFromPattern then
                    richTag = DeepCopy(richTagFromPattern)
                else
                    richTag = ctx.doc.annotations[candidate]

                    --patch over any possible bugs where the saved annotation is not a proper table.
                    if richTag ~= nil and getmetatable(richTag) == nil then
                        richTag = nil
                        ctx.doc.annotations[candidate] = nil
                    end
                end

                
                if richTag ~= nil then
                    local panel = m_richPanels[candidate] or richTag:CreateDisplay()

                    if currentRichRow == nil then
                        currentRichRow = m_richRows[#newRichRows + 1] or gui.Panel {
                            flow = "horizontal",
                            height = "auto",
                            vmargin = 0,
                        }
                        if m_richRows[#newRichRows + 1] ~= nil then
                            currentRichRow:Unparent()
                        end
                        currentRichRow.selfStyle.width = "100%"
                        currentRichRow.selfStyle.valign = "top"
                        currentRichRow.selfStyle.maxWidth = nil
                        currentRichRow.data.children = {}
                        currentRichRow.data.tagInRow = false
                        currentRichRow.selfStyle.wrap = false
                        newRichRows[#newRichRows + 1] = currentRichRow
                        children[#children + 1] = currentRichRow
                    end

                    if m_richPanels[candidate] ~= nil and panel.parent ~= currentRichRow then
                        panel:Unparent()
                    end

                    if token.justification then
                        currentRichRow.selfStyle.width = "100%"
                    end

                    richTag._tmp_document = ctx.doc
                    panel:FireEventTree("refreshTag", richTag, patternMatch or match, token)

                    newRichPanels[candidate] = panel
                    local embedBox = (resolvedSkin.embed or {}).box
                    if g_standaloneEmbedTags[string.lower(text)] and embedBox ~= nil and next(embedBox) ~= nil then
                        -- Wrap so the rich-tag's own look is preserved inside
                        -- the stylesheet frame (do NOT ApplyBlockFrame the
                        -- component panel directly).
                        local frame = m_richFrames[candidate] or gui.Panel { width = "auto", height = "auto", valign = "top" }
                        ApplyBlockFrame(frame, embedBox)
                        frame.children = { panel }
                        newRichFrames[candidate] = frame
                        currentRichRow.data.children[#currentRichRow.data.children + 1] = frame
                    else
                        currentRichRow.data.children[#currentRichRow.data.children + 1] = panel
                    end

                    currentRichRow.data.tagInRow = true

                    if richTag.fillsCell and currentRichRow.data.cellWidth ~= nil then
                        currentRichRow.selfStyle.width = string.format("%d%%-%d",
                            round(currentRichRow.data.cellWidth),
                            round(currentRichRow.data.cellSpacing or 0) + 10)
                    end

                    --a rich tag with same-line text: an auto-width label's maxWidth
                    --of 100% is the full row width, but the label starts after the
                    --tag panel, so long text overflows the row by the tag's width
                    --(clips in narrow embeds like the Run panel accordion). Let the
                    --row wrap so text that cannot fit beside the tag drops to its
                    --own full-width line instead of clipping.
                    currentRichRow.selfStyle.wrap = true
                end
            end
        end

        -- Stamp the source line onto whatever top-level children this token
        -- appended (overwrite, so reused/cached panels refresh each render).
        --srcLineEnd is the token's last source line (nil when it has no
        --line of its own); view-mode drops map label lines back with it.
        local stampLineEnd = nil
        if token.srcLine ~= nil then
            stampLineEnd = token.srcLineEnd or token.srcLine
        end
        for k = stampFrom, #stampChildren do
            stampChildren[k].data.srcLine = stampLine
            stampChildren[k].data.srcLineEnd = stampLineEnd
        end
    end

    for i, row in ipairs(newRichRows) do
        row.children = row.data.children
        row.data.children = nil
    end

    for i, row in ipairs(newCellRows) do
        row.children = row.data.children
        row.data.children = nil
    end

    for i, row in ipairs(newTableRows) do
        row.children = row.data.children
        row.data.children = nil
    end

    for i, t in ipairs(newTables) do
        -- t is the wrapper; commit rows onto the gui.Table it holds. The
        -- wrapper carries the block FRAME and the Table carries its inner row
        -- colors via `styles` (both set in the table render branch), so no
        -- post-build styling is needed here.
        local tbl = t.data.tablePanel
        tbl.children = tbl.data.children
        tbl.data.children = nil
    end

    ctx.pools.rollableTableRowLabels = newRollableTableRowLabels
    ctx.pools.rollableTables = newRollableTables
    ctx.pools.richRows = newRichRows
    ctx.pools.cellRows = newCellRows
    ctx.pools.richPanels = newRichPanels
    ctx.pools.richFrames = newRichFrames
    ctx.pools.textPanels = newTextPanels
    ctx.pools.tableRows = newTableRows
    ctx.pools.tables = newTables
    ctx.pools.dividers = newDividers
    ctx.pools.headingRules = newHeadingRules
    ctx.pools.powerTables = newPowerTables
    ctx.pools.embeds = newEmbeds
    ctx.pools.treeNodes = newTreeNodes
    ctx.pools.blockquotes = newBlockquotes
    ctx.pools.styleblocks = newStyleblocks

    return children
end

--Creates a fresh render context for RenderMarkdownTokens. One context per
--host panel; it persists across renders so panel pools and closure state
--carry over.
local function CreateMarkdownRenderContext(doc, embedDepth)
    return {
        doc = doc,
        embedDepth = embedDepth or 0,
        tokenExtraInfo = {},
        render = {},
        pools = {
            rollableTableRowLabels = {},
            textPanels = {},
            richPanels = {},
            richFrames = {},
            richRows = {},
            cellRows = {},
            rollableTables = {},
            tables = {},
            tableRows = {},
            dividers = {},
            headingRules = {},
            powerTables = {},
            embeds = {},
            treeNodes = {},
            blockquotes = {},
            styleblocks = {},
        },
    }
end

--Related-entries footer for the top-level read view. Two directions:
--"From this page" (documents this page references) and "Mentioned in"
--(documents that reference this page). A reference is either a link-form
--mention of the description in the text - all the link syntaxes end up
--containing "(desc", "[desc", "[:desc", or "document:desc" - or the doc's
--id appearing in the other page's annotations, which generically catches
--widget-held references (an exit's nextDocid, a cue's opendoc step)
--without knowing each widget's schema.
--The text every other document contributes to the related-entries scan
--(its lowercased content and its annotations as JSON), cached per document
--object: building it for every document cost ~250 ms per render of a page
--in an adventure with a few hundred documents (mostly the annotations
--ToJson), and the welcome page renders as a game loads. Weak keys drop a
--document replaced by a table update; refreshTables clears the lot in case
--one was changed in place.
local g_relatedScanCache = setmetatable({}, { __mode = "k" })

--true once every document has a cache entry (WarmRelatedScanCo); until then a
--page shows a placeholder that fills the footer in when the scan is done.
local g_relatedScanWarm = false

dmhub.RegisterEventHandler("refreshTables", function(keys)
    g_relatedScanCache = setmetatable({}, { __mode = "k" })
    g_relatedScanWarm = false
end)

local function AnnotationsJson(doc)
    local result = ""
    pcall(function()
        local ann = doc:try_get("annotations")
        if ann ~= nil and next(ann) ~= nil then
            result = dmhub.ToJson(ann)
        end
    end)
    return result
end

local function LowerTextContent(doc)
    local result = ""
    pcall(function() result = string.lower(doc:GetTextContent() or "") end)
    return result
end

--{content = lowercased text, annotations = JSON or ""} for a document that
--is not the one being rendered.
local function RelatedScanEntry(doc)
    local entry = g_relatedScanCache[doc]
    if entry == nil then
        entry = { content = LowerTextContent(doc), annotations = AnnotationsJson(doc) }
        g_relatedScanCache[doc] = entry
    end
    return entry
end

local function CollectRelatedDocs(selfDoc)
    local docsTable = dmhub.GetTable(CustomDocument.tableName) or {}
    local isDM = dmhub.isDM
    local accessibleRoots = nil
    if not isDM then
        accessibleRoots = CustomDocument.GetAccessibleRoots()
    end

    --true when content references a page with this description via any
    --link form. Bare prose mentions deliberately do not count.
    local function MentionsDesc(content, ldesc)
        if #ldesc < 3 then
            return false
        end
        return string.find(content, "(" .. ldesc, 1, true) ~= nil
            or string.find(content, "[" .. ldesc, 1, true) ~= nil
            or string.find(content, "[:" .. ldesc, 1, true) ~= nil
            or string.find(content, "document:" .. ldesc, 1, true) ~= nil
    end

    local mydesc = string.lower(selfDoc.description or "")
    local myid = selfDoc:try_get("id")
    --the page being rendered may be mid-edit, so it is never read from the cache.
    local mycontent = LowerTextContent(selfDoc)
    local myannotations = AnnotationsJson(selfDoc)

    local outgoing, incoming = {}, {}
    for id, doc in unhidden_pairs(docsTable) do
        if id ~= myid then
            local visible = isDM or ((not doc:try_get("hiddenFromPlayers", false))
                and CustomDocument.IsDocInAccessibleRoot(doc, accessibleRoots))
            if visible then
                local desc = doc.description or ""
                local ldesc = string.lower(desc)

                if MentionsDesc(mycontent, ldesc)
                    or (myannotations ~= "" and string.find(myannotations, id, 1, true)) then
                    outgoing[#outgoing + 1] = { id = id, name = desc }
                end

                local scan = RelatedScanEntry(doc)
                local theircontent = scan.content
                local theirann = scan.annotations
                if MentionsDesc(theircontent, mydesc)
                    or (myid ~= nil and theirann ~= "" and string.find(theirann, myid, 1, true)) then
                    incoming[#incoming + 1] = { id = id, name = desc }
                end
            end
        end
    end
    table.sort(outgoing, function(a, b) return a.name < b.name end)
    table.sort(incoming, function(a, b) return a.name < b.name end)
    return outgoing, incoming
end

--Fills the scan cache for every document, spending at most about
--RELATED_SCAN_MS_PER_FRAME of each frame on it (one document with big
--annotations can take several ms). Run from a dmhub.Coroutine; returns early
--(cache partly filled) if keepGoing() turns false.
local RELATED_SCAN_MS_PER_FRAME = 4
local function WarmRelatedScanCo(keepGoing)
    local docs = {}
    for _, doc in unhidden_pairs(dmhub.GetTable(CustomDocument.tableName) or {}) do
        docs[#docs + 1] = doc
    end
    local cache = g_relatedScanCache
    local frameWatch = dmhub.Stopwatch()
    for _, doc in ipairs(docs) do
        if cache ~= g_relatedScanCache or not keepGoing() then
            --tables refreshed (or the page went away) mid-scan.
            return
        end
        if g_relatedScanCache[doc] == nil then
            RelatedScanEntry(doc)
            if frameWatch.milliseconds >= RELATED_SCAN_MS_PER_FRAME then
                coroutine.yield(0)
                frameWatch = dmhub.Stopwatch()
            end
        end
    end
    if cache == g_relatedScanCache then
        g_relatedScanWarm = true
    end
end

local BuildRelatedFooter

--The related-entries footer, or -- while the scan cache is cold (the first page
--rendered after a game loads or tables change) -- an empty panel that warms the
--cache a few documents per frame and then builds the footer into itself, so the
--page shows at once instead of stalling on the scan.
local function RelatedFooterOrPlaceholder(selfDoc)
    if g_relatedScanWarm then
        return BuildRelatedFooter(selfDoc)
    end
    local placeholder
    placeholder = gui.Panel {
        width = "100%",
        height = "auto",
        flow = "vertical",
        create = function(element)
            dmhub.Coroutine(function()
                WarmRelatedScanCo(function()
                    return (not mod.unloaded) and placeholder ~= nil and placeholder.valid
                end)
                if mod.unloaded or placeholder == nil or not placeholder.valid or not g_relatedScanWarm then
                    return
                end
                local footer = BuildRelatedFooter(selfDoc)
                if footer ~= nil then
                    placeholder.children = { footer }
                end
            end)
        end,
    }
    return placeholder
end

BuildRelatedFooter = function(selfDoc)
    local outgoing, incoming = CollectRelatedDocs(selfDoc)
    if #outgoing == 0 and #incoming == 0 then
        return nil
    end

    --match the page skin when the sheet defines one; quiet greys otherwise.
    local pal = MarkdownDocument.PageSkinPalette(selfDoc)
    local mutedColor = pal ~= nil and pal.muted or "#8a8578"
    local linkColor = pal ~= nil and pal.link or "#b8b2a4"
    local inkColor = pal ~= nil and pal.ink or "#e4ddd0"
    local hairColor = pal ~= nil and pal.hairline or "#88888833"

    local function Row(entry)
        return gui.Label {
            width = "auto",
            height = "auto",
            maxWidth = "100%",
            halign = "left",
            fontSize = CustomDocument.ScaleFontSize(13),
            color = linkColor,
            bmargin = 2,
            text = entry.name,
            styles = {
                { selectors = { "hover" }, color = inkColor },
            },
            press = function(element)
                --navigate in place like a page link; fall back to a tab.
                local dialogPanel = element:FindParentWithClass("framedPanel")
                if dialogPanel and dialogPanel.data and dialogPanel.data.history then
                    dialogPanel:FireEvent("navigateToDocument", entry.id)
                    return
                end
                local doc = (dmhub.GetTable(CustomDocument.tableName) or {})[entry.id]
                if doc ~= nil then
                    CustomDocument.OpenContent(doc)
                end
            end,
        }
    end

    local function Group(title, entries)
        if #entries == 0 then
            return nil
        end
        local children = {
            gui.Label {
                width = "100%",
                height = "auto",
                halign = "left",
                fontSize = CustomDocument.ScaleFontSize(11),
                bold = true,
                color = mutedColor,
                bmargin = 4,
                text = title,
            },
        }
        for _, entry in ipairs(entries) do
            children[#children + 1] = Row(entry)
        end
        return gui.Panel {
            flow = "vertical",
            width = "50%",
            height = "auto",
            halign = "left",
            valign = "top",
            children = children,
        }
    end

    local columns = {}
    columns[#columns + 1] = Group("FROM THIS PAGE", outgoing)
    columns[#columns + 1] = Group("MENTIONED IN", incoming)

    return gui.Panel {
        flow = "vertical",
        width = "100%",
        height = "auto",
        tmargin = 24,

        gui.Panel {
            width = "100%",
            height = 1,
            bgimage = "panels/square.png",
            bgcolor = hairColor,
            bmargin = 8,
        },
        gui.Label {
            width = "100%",
            height = "auto",
            halign = "left",
            fontSize = CustomDocument.ScaleFontSize(12),
            bold = true,
            color = mutedColor,
            bmargin = 6,
            text = "RELATED",
        },
        gui.Panel {
            flow = "horizontal",
            width = "100%",
            height = "auto",
            halign = "left",
            valign = "top",
            children = columns,
        },
    }
end

--Find-in-page: highlight marks injected into rendered label text. The
--soft mark tints every hit; the current hit gets the stronger mark. A
--highlighter yellow/amber family reads on both the dark theme and
--parchment pages, and marks sit BEHIND the glyphs so ink stays legible.
local FIND_MARK_SOFT = "#ffd54a55"
local FIND_MARK_CURRENT = "#ff9d2e88"

--Wrap term occurrences in a label's rich text with <mark> tags, skipping
--<...> tag runs so markup (links, colors, existing marks) is never split.
--Occurrences that span a tag boundary (e.g. across </b>) do not match -
--acceptable for v1. Returns the marked text and the number of matches;
--the match numbered currentIndex - indexBase gets the current-mark color.
local function MarkLabelMatches(text, lterm, indexBase, currentIndex)
    local out = {}
    local count = 0
    local lower = string.lower(text)
    local i = 1
    local n = #text
    while i <= n do
        if text:sub(i, i) == "<" then
            local close = text:find(">", i, true)
            if close == nil then
                out[#out + 1] = text:sub(i)
                break
            end
            out[#out + 1] = text:sub(i, close)
            i = close + 1
        else
            local nextTag = text:find("<", i, true) or (n + 1)
            local seg = text:sub(i, nextTag - 1)
            local lseg = lower:sub(i, nextTag - 1)
            local spos = 1
            while true do
                local a, b = lseg:find(lterm, spos, true)
                if a == nil then
                    out[#out + 1] = seg:sub(spos)
                    break
                end
                count = count + 1
                local color = FIND_MARK_SOFT
                if currentIndex ~= nil and indexBase + count == currentIndex then
                    color = FIND_MARK_CURRENT
                end
                out[#out + 1] = seg:sub(spos, a - 1)
                out[#out + 1] = "<mark=" .. color .. ">" .. seg:sub(a, b) .. "</mark>"
                spos = b + 1
            end
            i = nextTag
        end
    end
    return table.concat(out), count
end

--Depth-first walk over the rendered page (render order == document order),
--marking matches in every label. Returns the total match count and the
--label carrying the current match. Panel reads error rather than return
--nil, so every read is pcall-guarded.
local function ApplyFindMarks(root, term, currentIndex)
    local lterm = string.lower(term)
    local total = 0
    local currentLabel = nil
    local function walk(panel)
        local ok, valid = pcall(function() return panel.valid end)
        if not ok or not valid then
            return
        end
        local text = nil
        pcall(function() text = panel.text end)
        if type(text) == "string" and text ~= "" then
            local newText, cnt = MarkLabelMatches(text, lterm, total, currentIndex)
            if cnt > 0 then
                pcall(function() panel.text = newText end)
                if currentIndex ~= nil and currentIndex > total and currentIndex <= total + cnt then
                    currentLabel = panel
                end
                total = total + cnt
            end
        end
        local kids = nil
        pcall(function() kids = panel.children end)
        if kids ~= nil then
            for _, c in ipairs(kids) do
                walk(c)
            end
        end
    end
    walk(root)
    return total, currentLabel
end

--Scroll a descendant into (vertically centered) view within its nearest
--vscroll ancestor. No engine ScrollIntoView exists; offsets are summed
--from preceding siblings' rendered heights (same approach as the
--character sheet's search reveal). Returns false until layout has
--rendered so the caller can retry.
local function ScrollFindTargetIntoView(target)
    if target == nil or not target.valid then
        return false
    end

    local scrollPanel = target.parent
    while scrollPanel ~= nil do
        local isScroll = false
        pcall(function() isScroll = scrollPanel.vscroll == true end)
        if isScroll then
            break
        end
        scrollPanel = scrollPanel.parent
    end
    if scrollPanel == nil then
        return false
    end

    local windowH = 0
    local targetH = 0
    pcall(function() windowH = scrollPanel.renderedHeight or 0 end)
    pcall(function() targetH = target.renderedHeight or 0 end)
    if windowH <= 0 or targetH <= 0 then
        return false
    end

    local contentH = 0
    pcall(function()
        for _, c in ipairs(scrollPanel.children) do
            contentH = contentH + (c.renderedHeight or 0)
        end
    end)
    local range = contentH - windowH
    if range <= 0 then
        return true
    end

    local offset = 0
    local node = target
    while node ~= nil and node ~= scrollPanel do
        local parent = node.parent
        if parent == nil then
            return false
        end
        pcall(function()
            for _, s in ipairs(parent.children) do
                if s == node then
                    break
                end
                offset = offset + (s.renderedHeight or 0)
            end
        end)
        node = parent
    end

    local desiredTop = offset - (windowH - targetH) * 0.5
    if desiredTop < 0 then
        desiredTop = 0
    elseif desiredTop > range then
        desiredTop = range
    end
    --vscrollPosition: 1 = top, 0 = bottom.
    scrollPanel.vscrollPosition = 1 - desiredTop / range
    return true
end

--- The glossary terms some rich text mentions, in reading order, each once.
--- Text inside <...> tags is skipped, and each run between tags is matched on
--- its own, as documents do. scope "ability" finds only the terms explained
--- beside ability cards (GlossaryTerm:IsAbilityTerm); nil finds those documents mark.
--- @param texts string[]
--- @param scope nil|"ability"
--- @return GlossaryTerm[]
function MarkdownDocument.FindGlossaryTerms(texts, scope)
    local result = {}
    local index
    if scope == "ability" then
        index = GetAbilityGlossaryIndex()
    else
        index = GetGlossaryIndex()
    end
    if index == nil or next(index) == nil then
        return result
    end
    local seen = {}
    local washed = {}
    local function Scan(seg)
        for _, m in ipairs(GlossaryMatchRanges(seg, index, washed)) do
            if not seen[m.id] then
                seen[m.id] = true
                local term = GlossaryTermById(m.id)
                if term ~= nil then
                    result[#result + 1] = term
                end
            end
        end
    end
    for _, text in ipairs(texts) do
        local pos = 1
        local n = #text
        while pos <= n do
            local open = string.find(text, "<", pos, true)
            Scan(string.sub(text, pos, (open or n + 1) - 1))
            if open == nil then
                break
            end
            local close = string.find(text, ">", open, true)
            if close == nil then
                break
            end
            pos = close + 1
        end
    end
    return result
end

--Glossary hints for a label drawn outside the markdown renderer (a class
--page's fields): marks the terms in args.text and adds the handlers that
--show and pin the definition card. The label must be markdown.
--- @param args table arguments for gui.Label
--- @param doc table|nil the page, when its creatures are to be marked too
--- @return table args
function MarkdownDocument.GlossaryLabelArgs(args, doc)
    args.text = ApplyGlossaryHints(args.text, MarkdownDocument.CreatureHintIndex(doc))
    args.links = true
    args.hoverLink = function(element, link)
        if string.starts_with(link, "glossary:") then
            GlossaryHintHover(element, link)
        end
    end
    args.dehoverLink = function(element, link)
        if string.starts_with(link, "glossary:") then
            GlossaryHintDehover(element, link)
        end
    end
    args.glossaryDwell = function(element)
        GlossaryDwellEvent(element)
    end
    args.glossaryHideGrace = function(element)
        GlossaryHideGraceEvent(element)
    end
    args.press = function(element)
        if element.linkHovered ~= nil and string.starts_with(element.linkHovered, "glossary:") then
            GlossaryHintPress(element, element.linkHovered)
        end
    end
    return args
end

--The hover and pinned definition cards of one page. Both are engine popups
--positioned at the mouse: popups live on the top-level layer, so they render
--above the journal panel and never scroll away with, or get clipped by, the
--page. The hover card is owned by the page's panel and the pinned card by
--the label that was clicked, so hovering another term never replaces a pin.
local function NewGlossaryCards()
    local cards = {}
    local m_pinSource = nil  --label whose popup is the pinned card.
    local m_pinPending = nil --{termid, src} awaiting the deferred build.

    --Spawn card as owner's popup at the current mouse point. Popups are
    --their own style island by default; inheriting keeps the theme cascade.
    local function Spawn(owner, card)
        owner.popupsInheritStyles = true
        owner.popupPositioning = "mouse"
        owner.popup = card
    end

    --Hover card: a non-interactive popup off the document panel. It is
    --hosted here rather than as an engine tooltip because tooltips anchor
    --to the whole paragraph label, which reads as center-screen.
    function cards.ShowHover(panel, termid)
        if panel == nil or not panel.valid then
            return
        end
        local card = GlossaryCardFor(termid, {})
        if card == nil then
            return
        end

        g_glossHover.gen = (g_glossHover.gen or 0) + 1
        local wrapper
        wrapper = gui.Panel{
            width = "auto",
            height = "auto",
            halign = "right",
            valign = "bottom",
            interactable = false,
            data = { gen = g_glossHover.gen },
            --safety net: the label's dehover can be missed when the doc
            --re-renders or scrolls under a stationary mouse. Poll the
            --source label; when the link is gone, start the hide grace.
            --(generation ids rather than panel identity: userdata
            --references are not reliably comparable.)
            thinkTime = 0.25,
            think = function(element)
                if element.data.gen ~= g_glossHover.gen then
                    element:DestroySelf()
                    return
                end
                local src = g_glossHover.element
                local srcValid = false
                pcall(function() srcValid = src ~= nil and src.valid end)
                if not srcValid then
                    GlossaryClearHoverCard()
                    return
                end
                if g_glossHover.leftAt == nil then
                    local hovered = nil
                    pcall(function() hovered = src.linkHovered end)
                    if hovered ~= g_glossHover.link then
                        g_glossHover.leftAt = dmhub.Time()
                        src:ScheduleEvent("glossaryHideGrace", GLOSSARY_HIDE_GRACE)
                    end
                end
            end,
            card,
        }
        wrapper:MakeNonInteractiveRecursive()
        GlossaryDestroyFrame()
        Spawn(panel, wrapper)
        g_glossHover.frame = wrapper
        g_glossHover.owner = panel
    end

    function cards.ClosePin()
        local src = m_pinSource
        m_pinSource = nil
        pcall(function()
            if src ~= nil and src.valid then
                src.popup = nil
            end
        end)
    end

    --Single pin: pinning a new term replaces the old card. Creation is
    --deferred past the pinning click's release: buttons fire on mouse-up,
    --so a card materializing during the click could have a button eat it.
    function cards.Pin(panel, termid, src)
        if panel == nil or not panel.valid then
            return
        end
        m_pinPending = { termid = termid, src = src }
        panel:ScheduleEvent("glossaryPinDeferred", 0.12)
    end

    local function BuildPin(termid, src)
        local srcValid = false
        pcall(function() srcValid = src ~= nil and src.valid end)
        if not srcValid then
            return
        end
        cards.ClosePin()
        local band = BandForHint(termid)
        if band ~= nil then
            Compendium.Open{ contentType = MonsterGroup.tableName, search = band.name, targetKey = band.id }
            return
        end
        local card = GlossaryCardFor(termid, {
            pinned = true,
            close = cards.ClosePin,
        })
        if card == nil then
            return
        end
        --click-away dismissal is the engine's popup behaviour; escape is ours.
        local wrapper = gui.Panel{
            width = "auto",
            height = "auto",
            halign = "right",
            valign = "bottom",
            captureEscape = true,
            escapePriority = EscapePriority.DMHUB_POPUP,
            escape = function(element)
                cards.ClosePin()
            end,
            card,
        }
        m_pinSource = src
        Spawn(src, wrapper)
    end

    --The pin a press asked for, once its click has been released.
    function cards.BuildPending()
        local pending = m_pinPending
        m_pinPending = nil
        if pending ~= nil then
            BuildPin(pending.termid, pending.src)
        end
    end

    return cards
end

--The definition cards for a page drawn outside the markdown renderer: add
--these handlers to the arguments of a panel above its GlossaryLabelArgs
--labels. The page's mute button hides the marks and puts them back.
--- @param args table arguments for gui.Panel
--- @return table args
function MarkdownDocument.GlossaryHostArgs(args)
    local cards = NewGlossaryCards()
    args.pinGlossaryTerm = function(element, termid, src)
        cards.Pin(element, termid, src)
    end
    args.glossaryPinDeferred = function(element)
        cards.BuildPending()
    end
    args.hoverGlossaryTerm = function(element, termid)
        cards.ShowHover(element, termid)
    end
    args.glossaryMute = function(element, muted)
        cards.ClosePin()
        GlossaryClearHoverCard()
        if muted then
            StripGlossaryMarks(element, true)
        else
            RestoreGlossaryMarks(element)
        end
    end
    return args
end

function MarkdownDocument.DisplayPanel(self, args)
    args = args or {}
    local embedDepth = args.embedDepth or 0
    args.embedDepth = nil

    --Related-entries footer: opt-in by the top-level viewer only, so page
    --embeds, hover previews, and template previews stay clean.
    local m_relatedFooter = args.relatedFooter or false
    args.relatedFooter = nil

    --Panels a document class puts on the page around its text, so the page
    --scrolls as one: each is fun(doc, playerView): Panel? and is called on
    --every render.
    local m_pageHeader = args.pageHeader
    local m_pageFooter = args.pageFooter
    args.pageHeader = nil
    args.pageFooter = nil

    --Find-in-page state (driven by the findInPage event below).
    local m_findTerm = nil
    local m_findIndex = 1
    local m_findCallback = nil
    local m_findGeneration = 0

    -- Host page color handed down to an embedded document. When this embed has
    -- no page background of its own, it falls back to this so it blends into
    -- the host page. nil for top-level documents and for embeds whose host has
    -- no page color. Captured as a closure local so it survives re-renders,
    -- exactly like embedDepth above.
    local m_hostPageColor = args.hostPageColor
    args.hostPageColor = nil

    --TODO: respect this parameter.
    local m_noninteractive = args.noninteractive or false
    args.noninteractive = nil

    local resultPanel

    --Glossary hints: per-view mute (toolbar eye), a floating host for the
    --one-time teach toast, and the hover / pinned definition cards.
    local m_glossaryMuted = false
    local m_glossaryToastHost = nil
    local m_glossaryCards = NewGlossaryCards()

    --Pixels the document view is currently scrolled by. The floating hosts
    --below are children of the scrolled content panel, so they are laid out
    --at the TOP of the content (viewport-sized) and scroll away with it. A
    --card placed in a host must therefore be offset by this to land in the
    --visible window, and clamped against [offset, offset + viewport].
    --Primary source: the host and its scroller both report mousePoint
    --relative to their own rect, and the difference is exactly the scroll.
    --Fallback (mouse outside the view): content extent vs scrollbar position.
    local function GlossaryScrollOffset(host)
        local scroller = nil
        pcall(function() scroller = host.parent end)
        if scroller == nil or not scroller.valid then
            return 0
        end
        local viewH = scroller.renderedHeight or 0
        local offset = nil
        pcall(function()
            local ps = scroller.mousePoint
            local ph = host.mousePoint
            if ps ~= nil and ph ~= nil and (ps.x ~= 0 or ps.y ~= 0) then
                offset = (1 - ph.y) * (host.renderedHeight or 0) - (1 - ps.y) * viewH
            end
        end)
        if offset == nil then
            local contentH = 0
            pcall(function()
                for _, c in ipairs(scroller.children) do
                    if not c.floating then
                        local bottom = -c.renderpos.y + (c.renderedHeight or 0) / 2
                        if bottom > contentH then
                            contentH = bottom
                        end
                    end
                end
                offset = (1 - (scroller.vscrollPosition or 1)) * (contentH - viewH)
            end)
        end
        return math.max(0, offset or 0)
    end

    local function GetGlossaryToastHost()
        if m_glossaryToastHost ~= nil and m_glossaryToastHost.valid then
            return m_glossaryToastHost
        end
        m_glossaryToastHost = gui.Panel{
            floating = true,
            width = "100%",
            height = "100%",
            halign = "center",
            valign = "center",
            interactable = false,
        }
        return m_glossaryToastHost
    end

    local function ShowGlossaryToast()
        if g_glossaryToastSeen:Get() then
            return
        end
        local host = GetGlossaryToastHost()
        if #host.children > 0 then
            return
        end
        host.children = {
            gui.Panel{
                width = "auto",
                height = "auto",
                halign = "center",
                valign = "top",
                --offset into the visible window (see GlossaryScrollOffset)
                y = GlossaryScrollOffset(host) + 10,
                flow = "horizontal",
                pad = 8,
                borderBox = true,
                bgimage = "panels/square.png",
                bgcolor = "#101010f2",
                border = 1,
                borderColor = "#ffffff47",
                gui.Label{
                    width = "auto",
                    height = "auto",
                    maxWidth = 520,
                    valign = "center",
                    fontSize = 14,
                    color = "#e8e8e8",
                    text = "Softly underlined terms have glossary definitions - hover to read, click to pin.",
                },
                gui.Label{
                    width = "auto",
                    height = "auto",
                    valign = "center",
                    lmargin = 10,
                    hpad = 4,
                    fontSize = 15,
                    color = "#ffffff99",
                    bgimage = "panels/square.png",
                    bgcolor = "#00000000",
                    text = "x",
                    hover = function(element) element.selfStyle.color = "#ffffff" end,
                    dehover = function(element) element.selfStyle.color = "#ffffff99" end,
                    click = function(element)
                        --explicit dismissal is what latches the seen flag.
                        g_glossaryToastSeen:Set(true)
                        if m_glossaryToastHost ~= nil and m_glossaryToastHost.valid then
                            m_glossaryToastHost.children = {}
                        end
                    end,
                },
            },
        }
    end

    --Dropping items on the page (DocumentSystem.lua): while a drag is over it,
    --a bar shows where the drop goes. Drops go between the rendered blocks,
    --or between the lines of a multi-line paragraph (LabelDropLine). The host
    --floats at the top of the scrolled content, like the toast host above.
    local m_dropHost = nil
    local m_dropBar = nil

    local function GetDropHost()
        if m_dropHost ~= nil and m_dropHost.valid then
            return m_dropHost
        end
        m_dropBar = gui.Panel{
            classes = {"itemLinkDropBar", "collapsed"},
            styles = ThemeEngine.MergeTokens{
                { selectors = {"itemLinkDropBar"}, bgcolor = "@accent" },
            },
            floating = true,
            interactable = false,
            width = "100%",
            height = 3,
            halign = "center",
            valign = "top",
            bgimage = "panels/square.png",
        }
        m_dropHost = gui.Panel{
            floating = true,
            interactable = false,
            width = "100%",
            height = "100%",
            halign = "center",
            valign = "top",
            m_dropBar,
        }
        return m_dropHost
    end

    --A panel's top and bottom in screen pixels from the top of the screen
    --(where dmhub.mouseScreenPosition is measured). distancesToScreenEdge is
    --measured against the area below the title bar, in screen-height units.
    local function ScreenTopBottom(panel)
        local d = panel.distancesToScreenEdge
        local screen = dmhub.screenDimensions
        local below = dmhub.screenDimensionsBelowTitlebar
        local scale, offset = 1, 0
        if below.y > 0 then
            scale = below.y / screen.y
            offset = screen.y - below.y
        end
        return offset + d.w * scale, screen.y - d.y * scale
    end

    --A drop inside a multi-line text label (screen top..bottom) goes between
    --its lines: returns the source line it goes in front of and the screen y
    --of that spot, or nil to place it by the whole block. Only when the
    --label's lines are the source lines srcLine..srcLineEnd one for one,
    --checked against the text it was given (data.dropText) and the lines it
    --laid out.
    local function LabelDropLine(child, top, bottom, mouseY)
        local data = child.data
        local text, first, last = data.dropText, data.srcLine, data.srcLineEnd
        if text == nil or first == nil or last == nil or last <= first then
            return nil
        end
        local _, breaks = text:gsub("\n", "")
        local count = breaks + 1
        local textLines = cond(text:sub(-1) == "\n", count - 1, count)
        if textLines ~= last - first + 1 then
            return nil
        end
        local label = child --[[@as Label]]
        local hit = label:GetLineAtMouse()
        local height = child.renderedHeight or 0
        if hit == nil or hit.lineCount ~= count or height <= 0 then
            return nil
        end
        local scale = (bottom - top) / height
        local lineTop = top + hit.top * scale
        local lineBottom = top + hit.bottom * scale
        if hit.line > textLines then
            --the empty line a trailing newline leaves: after the label.
            return last + 1, lineTop
        end
        if mouseY < (lineTop + lineBottom) / 2 then
            return first + hit.line - 1, lineTop
        end
        return first + hit.line, lineBottom
    end

    --Where a drop at the mouse goes: the source line it goes in front of (nil
    --for the end of the document), and the screen y of that spot.
    local function DropPlacement(element)
        local mouseY = dmhub.mouseScreenPosition.y
        local lastBottom = nil
        for _, child in ipairs(element.children) do
            local line = child.data ~= nil and child.data.srcLine or nil
            if line ~= nil and not child.floating and not child:HasClass("collapsed") and (child.renderedHeight or 0) > 0 then
                local top, bottom = ScreenTopBottom(child)
                if mouseY >= top and mouseY < bottom then
                    local labelLine, labelY = LabelDropLine(child, top, bottom, mouseY)
                    if labelLine ~= nil then
                        return labelLine, labelY
                    end
                end
                if mouseY < (top + bottom) / 2 then
                    return line, top
                end
                lastBottom = bottom
            end
        end
        return nil, lastBottom
    end

    local function ShowDropBar(screenY)
        local host = GetDropHost()
        if m_dropBar == nil or not m_dropBar.valid then
            return
        end
        local y = 0
        if screenY ~= nil then
            local top, bottom = ScreenTopBottom(host)
            if bottom > top then
                y = (screenY - top) * (host.renderedHeight / (bottom - top))
            end
        end
        m_dropBar.y = math.max(0, y - 2)
        m_dropBar:SetClass("collapsed", false)
    end

    local ctx = CreateMarkdownRenderContext(self, embedDepth)

    local params = {
        styles = ThemeEngine.GetStyles(),
        width = "100%",
        height = "100%",
        flow = "vertical",
        halign = "center",
        valign = "center",
        hpad = 6,
        vscroll = true,
        think = function(element)
            if element.data.queries == nil then
                return
            end

            for k,v in pairs(element.data.queries) do
                local result = dmhub.Execute(k)
                if result == nil then
                    result = false
                end

                if result ~= v then
                    element:FireEvent("refreshDocument")
                    break
                end
            end
        end,
        savedoc = function(element)
            element:FireEvent("refreshDocument")
        end,
        refreshDocument = function(element, doc)
            if doc ~= nil then
                self = doc
            end
            ctx.doc = self

            ctx.tokenExtraInfo = {}
            -- trackPositions stamps each token's source line (purely additive; rendering
            -- ignores srcLine) so the rendered blocks below can be tagged for the preview's
            -- content-aware scroll sync (SyncPreviewScroll).
            --GetResolvedStylesheet is memoized, so resolving again here is free.
            local playerInk = nil
            do
                local sheet = self:GetResolvedStylesheet().base or {}
                if SkinColor((sheet.page or {}).bgcolor) ~= nil then
                    playerInk = SkinBodyInk(sheet)
                end
            end
            local tokens = BreakdownRichTags(self:GetTextContent(), nil, { player = self:IsPlayerView(element), trackPositions = true, inkColor = playerInk }, ctx.tokenExtraInfo)

            if ctx.tokenExtraInfo.queries ~= nil then
                element.thinkTime = 0.2
                element.data.queries = ctx.tokenExtraInfo.queries
            else
                element.thinkTime = nil
                element.data.queries = nil
            end

            -- Plan 2: resolve this document's skin once per render. Memoized in
            -- the resolver, so re-calling per token would also be cheap, but we
            -- hoist it for clarity and to thread into text/divider/quote.
            local resolvedStylesheet = self:GetResolvedStylesheet()
            local resolvedSkin = resolvedStylesheet.base
            -- Page background: paint the content container from the resolved skin.
            -- Re-runs every render (including live stylesheet edits via the monitor).
            -- Unset clears it so a reused panel keeps no stale background and the
            -- default skin stays a visual no-op.
            local pageColor = SkinColor((resolvedSkin.page or {}).bgcolor)
            -- Embeds default to the host page color when they set none of their
            -- own, so embedded content blends into the page. An embed's own page
            -- color (non-nil here) always wins. m_hostPageColor is only set for
            -- embeds, so top-level documents are unaffected. pageColor is now the
            -- effective color, which propagates to any nested embeds below.
            if pageColor == nil and m_hostPageColor ~= nil then
                pageColor = m_hostPageColor
            end
            if pageColor then
                element.bgimage = "panels/square.png"
                element.bgcolor = pageColor
            else
                element.bgimage = nil
                element.bgcolor = nil
            end
            -- Page margin: inset content from the page edges. Use hpad/vpad (NOT
            -- pad): the container is built with hpad=6 (params.hpad), and hpad
            -- overrides pad on the horizontal axis, so setting pad alone leaves
            -- the left/right margin stuck at 6px. borderBox keeps the padding
            -- inside the declared width (no overflow). Unset/0 -> restore the
            -- construction defaults (hpad=6, no vpad) so the default skin is
            -- edge-to-edge as before.
            local pageMargin = (resolvedSkin.page or {}).margin
            if type(pageMargin) == "number" and pageMargin > 0 then
                element.hpad = pageMargin
                element.vpad = pageMargin
                element.borderBox = true
            else
                element.hpad = 6
                element.vpad = nil
                element.borderBox = nil
            end

            --Glossary hints: top-level interactive documents only (no
            --embeds, no preview panels), gated by the setting and the
            --per-view mute. Suspended while find-in-page has a term: the
            --hint markup would split hinted phrases so find could
            --never match them (find wins; hints return when cleared).
            local glossaryOn = embedDepth == 0
                and (not m_noninteractive)
                and (not m_glossaryMuted)
                and m_findTerm == nil
                and g_glossaryHintsSetting:Get() ~= "off"

            ctx.render = {
                skin = resolvedSkin,
                classes = resolvedStylesheet.classes,
                -- Compute once per render: which heading levels (1..5) carry a rule.
                -- nil means no ruled headings -> every text run uses the fast path.
                ruledLevels = HeadingRuleLevels(resolvedSkin),
                usesAlign = SkinUsesAlign(resolvedSkin),
                pageColor = pageColor,
                glossaryHints = glossaryOn,
                creatureIndex = glossaryOn and (not self:IsPlayerView(element))
                    and MarkdownDocument.CreatureHintIndex(self) or nil,
            }

            local children = RenderMarkdownTokens(ctx, tokens)
            if m_pageHeader ~= nil then
                local header = m_pageHeader(self, self:IsPlayerView(element), glossaryOn)
                if header ~= nil then
                    table.insert(children, 1, header)
                end
            end
            if m_pageFooter ~= nil then
                local footer = m_pageFooter(self, self:IsPlayerView(element))
                if footer ~= nil then
                    children[#children + 1] = footer
                end
            end
            if m_relatedFooter then
                local footer = RelatedFooterOrPlaceholder(self)
                if footer ~= nil then
                    children[#children + 1] = footer
                end
            end
            if embedDepth == 0 and not m_noninteractive then
                children[#children + 1] = GetDropHost()
                children[#children + 1] = GetGlossaryToastHost()
            end
            element.children = children

            --with hints off (muted or setting off), positively remove any
            --glossary markup a pooled label carried over from an earlier
            --hinted render.
            if not glossaryOn then
                StripGlossaryMarks(element)
            end

            --Find-in-page: mark matches over the freshly rendered labels.
            --Runs on every render so marks survive refreshes; clearing the
            --term simply renders without this pass.
            if m_findTerm ~= nil then
                local total, currentLabel = ApplyFindMarks(element, m_findTerm, m_findIndex)
                if m_findCallback ~= nil then
                    m_findCallback(total)
                end
                if currentLabel ~= nil then
                    --layout has not run yet for the new render; retry the
                    --scroll until heights are real. The generation guard
                    --abandons stale retries when the term or index moves on.
                    m_findGeneration = m_findGeneration + 1
                    local generation = m_findGeneration
                    local attempts = 12
                    local function tryScroll()
                        if mod.unloaded or generation ~= m_findGeneration then
                            return
                        end
                        if ScrollFindTargetIntoView(currentLabel) then
                            return
                        end
                        attempts = attempts - 1
                        if attempts > 0 then
                            dmhub.Schedule(0.1, tryScroll)
                        end
                    end
                    dmhub.Schedule(0.05, tryScroll)
                end
            end
        end,

        --Glossary hints: pin/toast/mute events fired up from the rendered
        --labels (pin), the hover machinery (toast), and the document
        --toolbar (mute).
        pinGlossaryTerm = function(element, termid, src)
            m_glossaryCards.Pin(element, termid, src)
        end,
        glossaryPinDeferred = function(element)
            m_glossaryCards.BuildPending()
        end,
        hoverGlossaryTerm = function(element, termid)
            m_glossaryCards.ShowHover(element, termid)
        end,
        glossaryToast = function(element)
            ShowGlossaryToast()
        end,
        glossaryMute = function(element, muted)
            m_glossaryMuted = muted and true or false
            m_glossaryCards.ClosePin()
            GlossaryClearHoverCard()
            element:FireEvent("refreshDocument")
        end,

        --Dropping items (DocumentSystem.lua). itemLinkDropFind is fired down
        --the document to find the page drops go on: the top-level page
        --answers, not pages embedded in it. itemLinkDropPlace is then fired at
        --that page every frame of the drag: it shows the drop bar at the
        --mouse and reports the source line the drop goes in front of
        --(result.line; nil for the end).
        itemLinkDropFind = function(element, result)
            if embedDepth > 0 or m_noninteractive or result.page ~= nil then
                return
            end
            result.page = element
        end,
        itemLinkDropPlace = function(element, result)
            local line, y = DropPlacement(element)
            result.line = line
            ShowDropBar(y)
        end,
        itemLinkDropEnd = function(element)
            if m_dropBar ~= nil and m_dropBar.valid then
                m_dropBar:SetClass("collapsed", true)
            end
        end,

        --Find-in-page driver. args = {term=string|nil, index=number,
        --callback=fun(count)}: re-renders with term occurrences marked,
        --reports the visible match count through the callback (synchronously,
        --during this event), and scrolls to match number index. A nil or
        --empty term clears the highlights.
        findInPage = function(element, findArgs)
            local term = findArgs ~= nil and findArgs.term or nil
            if term == "" then
                term = nil
            end
            m_findTerm = term
            m_findIndex = findArgs ~= nil and findArgs.index or 1
            m_findCallback = findArgs ~= nil and findArgs.callback or nil
            m_findGeneration = m_findGeneration + 1
            element:FireEvent("refreshDocument")
            m_findCallback = nil
        end,
        monitorGame = "/assets/objectTables/" .. JournalStylesheet.tableName,
        refreshGame = function(element)
            ResolveStylesheet.ClearCache()
            element:FireEvent("refreshDocument", self)
        end,
    }

    for k, v in pairs(args) do
        params[k] = v
    end

    resultPanel = gui.Panel(params)
    resultPanel:FireEventTree("refreshDocument")

    ThemeEngine.OnThemeChanged(mod, function()
        if resultPanel ~= nil and resultPanel.valid then
            resultPanel.styles = ThemeEngine.GetStyles()
            resultPanel:FireEventTree("refreshDocument")
        end
    end)

    return resultPanel
end

-- Descriptions and metadata for rich tags, shared by the autocomplete popup and
-- the toolbar's Insert Media / Insert Widget menus (both have to know which tags
-- are pattern-based), so this lives at file scope rather than inside either.
-- patternExample: if set, the tag is matched on the SHAPE of its content, and
--   this is a working example of that shape. The tag NAME is never valid
--   document text for these -- [[macro]] and [[bar]] match no pattern, resolve
--   to an annotation that does not exist, and render as nothing at all. Build
--   the insertion with RichTagExampleText, never by wrapping this by hand.
-- insertBare: the example is the whole insertion, NOT wrapped in [[ ]] (the
--   checkbox, which the tokenizer matches bare).
-- takesName: if true, the tag uses [[tagname]] or [[tagname:suffix]] syntax and
--   a unique name is auto-generated on insert.
-- menuLabel: the user-facing name in the toolbar's insert menus, for tags whose
--   internal name is not what we call them in the UI. The tag name itself is
--   never renamed -- it is document syntax and the autocomplete matches on it.
-- Treat as read-only: it is shared by every editor surface.
local g_richTagDescriptions = {
    dice = {desc = "Embeddable dice roll", takesName = true},
    counter = {desc = "Editable numeric counter", patternExample = "0"},
    checkbox = {desc = "Toggleable checkbox", patternExample = "[ ] Task", insertBare = true},
    timer = {desc = "Countdown timer", takesName = true},
    image = {desc = "Embedded image", takesName = true},
    sound = {desc = "Audio player", takesName = true},
    bar = {desc = "Progress or health bar", patternExample = "###--"},
    macro = {desc = "Clickable command button", patternExample = "/roll 1d20|Roll", menuLabel = "button"},
    encounter = {desc = "Embedded encounter", takesName = true},
    encounterparty = {desc = "Heroes, level and victories encounters balance for", patternExample = "encounterparty"},
    scene = {desc = "Scene reference", takesName = true},
    party = {desc = "Party display", takesName = true},
    reminder = {desc = "Reminder notification", takesName = true},
    follower = {desc = "Companion or follower", takesName = true},
    setting = {desc = "Game setting toggle", patternExample = "setting:settingid"},
    fishing = {desc = "Fishing activity", takesName = true},
    sliderpuzzle = {desc = "Sliding tile puzzle made from an image", takesName = true, menuLabel = "slider puzzle"},
    tornpuzzle = {desc = "Torn-paper puzzle made from an image", takesName = true, menuLabel = "torn puzzle"},
    puzzle = {desc = "Puzzle: slider, torn note, or any registered puzzle type", takesName = true, menuLabel = "puzzle"},
}

-- The document text that inserts (or previews) a pattern-based rich tag, plus
-- the caret offset within it. Returns nil for name-based tags -- callers own
-- the unique-name logic for those. Every caller goes through this so the
-- wrapping rule lives in exactly one place: most pattern tags are the example
-- wrapped in [[ ]], but a checkbox is matched BARE by the tokenizer ([ ] or
-- [x], optionally followed by a label). Wrapping that one yields [[[ ]]], which
-- tokenizes as the tag "[ " plus a stray "]" and renders as nothing at all.
-- Caret: just inside the closing ]] for wrapped tags (the example stays whole
-- and typing edits its content), at the end for bare ones (typing extends the
-- checkbox label).
local function RichTagExampleText(tagName)
    local meta = g_richTagDescriptions[tagName]
    if meta == nil or meta.patternExample == nil then
        return nil
    end
    if meta.insertBare then
        return meta.patternExample, #meta.patternExample
    end
    local text = string.format("[[%s]]", meta.patternExample)
    return text, #text - 2
end

--Creates the link/rich-tag autocomplete + link-info service used by the
--journal editors. One instance per editor surface (it keeps popup and
--suppression state); entry points are input-agnostic and take the input
--element to inspect. opts:
--  GetDocument()          - returns the MarkdownDocument being edited
--                           (annotations feed rich-tag previews); called at
--                           use time so live document swaps are respected.
--  OnTextChanged(newText) - optional; fired after the service rewrites the
--                           input's text (accepting a completion, link
--                           suggestion fixups) so the host can refresh
--                           previews and character counts.
--Returns { Update, Dismiss, UpdateLinkInfo, FindLinkContext, state }.
local function CreateMarkdownAutocomplete(opts)
    local function NotifyTextChanged(newText)
        if opts.OnTextChanged ~= nil then
            opts.OnTextChanged(newText)
        end
    end

    --Positions a popup for the given input. Hosts can override placement via
    --opts.GetPopupPositioning(inputElement, bracketPos) (the live editor
    --anchors popups below the whole block input); the default anchors at the
    --opening bracket so the popup stays stable as the user types.
    local function ApplyPopupPositioning(inputElement, bracketPos)
        if opts.GetPopupPositioning ~= nil then
            inputElement.popupPositioning = opts.GetPopupPositioning(inputElement, bracketPos)
            return
        end
        local anchorPos = bracketPos and inputElement:GetCharWorldPosition(bracketPos) or nil
        if anchorPos ~= nil then
            inputElement.popupPositioning = anchorPos
        else
            inputElement.popupPositioning = "panel"
        end
    end

    -- Link autocomplete helpers
    local autocompleteState = {
        results = {},
        selectedIndex = 1,
    }

    -- Find an unclosed [ or [[ before the caret, returning the search text,
    -- bracket position, and context type ("link" or "richTag").
    -- Returns nil if the caret is not inside an open bracket.
    local function FindLinkContext(text, caretPos)
        local beforeCaret = string.sub(text, 1, caretPos)
        local afterCaret = string.sub(text, caretPos + 1)

        -- Check for caret inside the (link) portion of a [text](link). This
        -- fires even when ) is already present so editing an existing link
        -- target gets autocomplete too. Search text is whatever sits between
        -- ( and the caret.
        for i = #beforeCaret, 1, -1 do
            local ch = string.sub(beforeCaret, i, i)
            if ch == '\n' or ch == ')' or ch == '[' or ch == ']' then
                break
            elseif ch == '(' then
                if i > 1 and string.sub(beforeCaret, i - 1, i - 1) == ']' then
                    return string.sub(beforeCaret, i + 1), i, "linkTarget"
                end
                break
            end
        end

        -- Search backwards for an unclosed [ or [[
        local bracketPos = nil
        local depth = 0
        local isRichTag = false
        for i = #beforeCaret, 1, -1 do
            local ch = string.sub(beforeCaret, i, i)
            if ch == ']' then
                depth = depth + 1
            elseif ch == '[' then
                if depth > 0 then
                    depth = depth - 1
                else
                    if i > 1 and string.sub(beforeCaret, i - 1, i - 1) == '[' then
                        -- [[ rich tag opener
                        isRichTag = true
                        bracketPos = i - 1
                    else
                        bracketPos = i
                    end
                    break
                end
            elseif ch == '\n' then
                return nil
            end
        end

        if bracketPos == nil then
            return nil
        end

        -- If the bracket is already closed after the cursor, no autocomplete needed
        if isRichTag then
            -- Check for ]] after caret
            local found = string.find(afterCaret, "]]", 1, true)
            if found ~= nil then
                -- Make sure there's no newline before the ]]
                local nl = string.find(afterCaret, "\n", 1, true)
                if nl == nil or nl > found then
                    return nil
                end
            end
        else
            for i = 1, #afterCaret do
                local ch = string.sub(afterCaret, i, i)
                if ch == ']' then
                    return nil
                elseif ch == '[' or ch == '\n' then
                    break
                end
            end
        end

        if isRichTag then
            -- Return text after [[
            return string.sub(beforeCaret, bracketPos + 2), bracketPos, "richTag"
        else
            return string.sub(beforeCaret, bracketPos + 1), bracketPos, "link"
        end
    end

    -- Find a completed [[ ]] rich tag around the caret.
    -- Returns tagText, bracketOpen or nil.
    local function FindCompletedRichTagAtCaret(text, caretPos)
        local beforeCaret = string.sub(text, 1, caretPos)

        -- Search backwards for [[ (not preceded by another [)
        local openPos = nil
        for i = #beforeCaret, 2, -1 do
            local ch = string.sub(beforeCaret, i, i)
            if ch == '[' and string.sub(beforeCaret, i - 1, i - 1) == '[' then
                openPos = i - 1
                break
            elseif ch == ']' or ch == '\n' then
                return nil
            end
        end

        if openPos == nil then
            return nil
        end

        -- Find matching ]] after the opening [[
        local closePos = string.find(text, "]]", openPos + 2, true)
        if closePos == nil then
            return nil
        end

        -- Make sure there's no newline between [[ and ]]
        local inner = string.sub(text, openPos + 2, closePos - 1)
        if string.find(inner, "\n", 1, true) then
            return nil
        end

        -- Caret must be within the [[ ... ]] range (inclusive of brackets)
        if caretPos < openPos or caretPos > closePos + 1 then
            return nil
        end

        return inner, openPos
    end

    -- Find a completed link around the caret. Returns linkText, displayName, bracketOpen or nil.
    -- Handles both [link] and [display](link) forms. Skips [[ ]] rich tags.
    local function FindCompletedLinkAtCaret(text, caretPos)
        -- First check if we're inside a rich tag -- if so, not a link.
        if FindCompletedRichTagAtCaret(text, caretPos) ~= nil then
            return nil
        end

        local beforeCaret = string.sub(text, 1, caretPos)

        -- If caret is inside the (link) portion of [text](link), resolve from
        -- the parenthesised target rather than the bracketed display text.
        local parenOpen = nil
        for i = #beforeCaret, 1, -1 do
            local ch = string.sub(beforeCaret, i, i)
            if ch == '(' then
                if i > 1 and string.sub(beforeCaret, i - 1, i - 1) == ']' then
                    parenOpen = i
                end
                break
            elseif ch == ')' or ch == '\n' or ch == '[' or ch == ']' then
                break
            end
        end
        if parenOpen ~= nil then
            local parenClose = nil
            for i = caretPos + 1, #text do
                local ch = string.sub(text, i, i)
                if ch == ')' then
                    parenClose = i
                    break
                elseif ch == '\n' then
                    break
                end
            end
            if parenClose ~= nil then
                local closeBracket = parenOpen - 1
                local openBracket = nil
                for i = closeBracket - 1, 1, -1 do
                    local ch = string.sub(text, i, i)
                    if ch == '[' then
                        -- Skip [[ rich tag opener
                        if i > 1 and string.sub(text, i - 1, i - 1) == '[' then
                            openBracket = nil
                        else
                            openBracket = i
                        end
                        break
                    elseif ch == '\n' or ch == ']' then
                        break
                    end
                end
                if openBracket ~= nil then
                    local displayName = string.sub(text, openBracket + 1, closeBracket - 1)
                    local linkTarget = string.sub(text, parenOpen + 1, parenClose - 1)
                    return linkTarget, displayName, openBracket
                end
            end
        end

        -- Search backwards from caret for the nearest [ that has a matching ]

        -- Find the [ before or at the caret. Stop at ] or newline.
        local bracketOpen = nil
        for i = #beforeCaret, 1, -1 do
            local ch = string.sub(beforeCaret, i, i)
            if ch == '[' then
                -- Skip [[ (check both directions)
                if i > 1 and string.sub(beforeCaret, i - 1, i - 1) == '[' then
                    return nil
                end
                if i < #text and string.sub(text, i + 1, i + 1) == '[' then
                    return nil
                end
                bracketOpen = i
                break
            elseif ch == ']' or ch == '\n' then
                return nil
            end
        end

        if bracketOpen == nil then
            return nil
        end

        -- Find the matching ] after the open bracket
        local bracketClose = nil
        for i = bracketOpen + 1, #text do
            local ch = string.sub(text, i, i)
            if ch == ']' then
                bracketClose = i
                break
            elseif ch == '\n' then
                return nil
            end
        end

        if bracketClose == nil then
            return nil
        end

        -- Caret must be between [ and ] (inclusive of edges)
        if caretPos < bracketOpen or caretPos > bracketClose then
            return nil
        end

        local innerText = string.sub(text, bracketOpen + 1, bracketClose - 1)

        -- Check for [display](link) form
        if bracketClose < #text and string.sub(text, bracketClose + 1, bracketClose + 1) == '(' then
            local parenClose = string.find(text, ')', bracketClose + 2, true)
            if parenClose ~= nil then
                local linkTarget = string.sub(text, bracketClose + 2, parenClose - 1)
                return linkTarget, innerText, bracketOpen
            end
        end

        -- [:Document Name] is a page embed: the target is the trimmed name after
        -- the colon. The 4th return flags it so a fixup keeps the embed form.
        local embedName = string.match(innerText, "^:%s*(.-)%s*$")
        if embedName ~= nil then
            return embedName, embedName, bracketOpen, true
        end

        -- Plain [link] form
        return innerText, innerText, bracketOpen
    end

    local autocompleteTypeClasses = {
        ["Document"]     = "implStatus2",
        ["PDF Document"] = "implStatus2",
        ["PDF Fragment"] = "implStatus2",
        ["Map"]          = "implStatus3",
        ["Bubble"]       = "implStatus3",
        ["item"]         = "implStatus4",
        ["title"]        = "implStatus4",
        ["monster"]      = "implStatus0",
        ["Rich Tag"]     = "implStatus0",
        ["Command"]      = "implStatus1",
    }

    local richTagDescriptions = g_richTagDescriptions

    local linkInfoState = {
        currentLink = nil,
        suppressed = false,
        lastCaretPos = nil,
        lastText = nil,
    }

    local function DismissLinkInfo(inputElement)
        if linkInfoState.currentLink ~= nil then
            inputElement.popup = nil
            linkInfoState.currentLink = nil
        end
    end

    local function SuppressLinkInfo(inputElement)
        inputElement.popup = nil
        linkInfoState.currentLink = nil
        linkInfoState.suppressed = true
        linkInfoState.lastCaretPos = inputElement.caretPosition
        linkInfoState.lastText = inputElement.text
    end

    local function ShowLinkInfo(inputElement, linkText, displayName, bracketPos)
        if linkText == linkInfoState.currentLink then
            return
        end
        linkInfoState.currentLink = linkText

        local resolved = CustomDocument.ResolveLink(linkText)
        local children = {}

        if resolved ~= nil then
            -- Valid link: show type and name, hoverable for preview, clickable to open
            local resolvedName = nil
            local resolvedType = nil
            if type(resolved) == "string" then
                resolvedName = resolved
                resolvedType = "URL"
            elseif type(resolved) == "table" then
                resolvedName = rawget(resolved, "name") or rawget(resolved, "description") or rawget(resolved, "monster_type") or displayName

                -- Use the link prefix (e.g. "item", "title") as the display type when it maps to a known table
                local linkPrefix = string.match(linkText, "^([^:]+):")
                if linkPrefix ~= nil and MarkdownRender.FindTableFromPrefix(string.lower(linkPrefix)) ~= nil then
                    resolvedType = linkPrefix
                else
                    resolvedType = rawget(resolved, "typeName") or "Link"
                end
            end

            local typeClass = autocompleteTypeClasses[resolvedType] or "fgMuted"

            children[#children + 1] = gui.Panel{
                classes = {"contextMenuItem"},
                width = "100%-20",
                height = "auto",
                flow = "horizontal",
                halign = "center",
                hpad = 10,
                vpad = 5,
                hover = function(element)
                    CustomDocument.PreviewLink(element, linkText)
                end,
                press = function(element)
                    SuppressLinkInfo(inputElement)
                    inputElement.hasInputFocus = false
                    CustomDocument.OpenContent(resolved)
                end,
                gui.Label{
                    classes = {"contextMenuLabel", "sizeS"},
                    text = resolvedName or displayName,
                    -- fontSize = 14,
                    width = "100%-90",
                    height = "auto",
                    textAlignment = "left",
                    valign = "center",
                    -- }),
                },
                gui.Label{
                    classes = { "contextMenuLabel", "sizeXs", typeClass },
                    text = resolvedType,
                    -- fontSize = 11,
                    width = 90,
                    height = "auto",
                    halign = "right",
                    textAlignment = "right",
                    valign = "center",
                },
            }
        else
            -- Invalid link
            children[#children + 1] = gui.Panel{
                width = "100%-20",
                height = "auto",
                flow = "horizontal",
                halign = "center",
                hpad = 10,
                vpad = 5,
                gui.Label{
                    classes = { "danger" },
                    text = string.format("No link found for \"%s\"", displayName),
                    fontSize = 13,
                    width = "100%",
                    height = "auto",
                    textAlignment = "left",
                },
            }

            -- Offer suggestions. Never offer the document being edited: accepting
            -- it would swap the broken reference for a link to this same page.
            local editingDoc = opts.GetDocument ~= nil and opts.GetDocument() or nil
            local editingName = editingDoc ~= nil and rawget(editingDoc, "description") or nil
            local suggestions = {}
            for _, result in ipairs(CustomDocument.SearchLinks(linkText)) do
                if not (result.type == "Document" and editingName ~= nil and result.name == editingName) then
                    suggestions[#suggestions + 1] = result
                end
            end
            table.sort(suggestions, function(a, b)
                if (a.isPrefix and true or false) ~= (b.isPrefix and true or false) then
                    return a.isPrefix and true or false
                end
                return a.name < b.name
            end)

            local maxSuggestions = 5
            for i = 1, math.min(#suggestions, maxSuggestions) do
                local result = suggestions[i]
                local typeClass = autocompleteTypeClasses[result.type] or "fgMuted"
                children[#children + 1] = gui.Panel{
                    classes = {"contextMenuItem"},
                    width = "100%-20",
                    height = "auto",
                    flow = "horizontal",
                    halign = "center",
                    hpad = 10,
                    vpad = 4,
                    press = function(element)
                        -- Replace the link text with the suggestion
                        local text = inputElement.text
                        local caret = inputElement.caretPosition
                        local lt, dn, _, isEmbed = FindCompletedLinkAtCaret(text, caret)
                        if lt ~= nil then
                            -- Find the bracket positions again
                            local openBracket = nil
                            for j = caret, 1, -1 do
                                if string.sub(text, j, j) == '[' then
                                    openBracket = j
                                    break
                                end
                            end
                            if openBracket ~= nil then
                                local closeBracket = string.find(text, ']', openBracket + 1, true)
                                if closeBracket ~= nil then
                                    local before = string.sub(text, 1, openBracket - 1)
                                    -- Skip past ](link) if present
                                    local afterClose = closeBracket
                                    if closeBracket < #text and string.sub(text, closeBracket + 1, closeBracket + 1) == '(' then
                                        local parenClose = string.find(text, ')', closeBracket + 2, true)
                                        if parenClose ~= nil then
                                            afterClose = parenClose
                                        end
                                    end
                                    local after = string.sub(text, afterClose + 1)
                                    local insertion
                                    local linkPrefix = string.match(result.link, "^([^:]+):")
                                    if isEmbed then
                                        -- Repairing a [:X] embed: keep it an embed.
                                        -- Documents embed by bare name, as authored.
                                        insertion = string.format("[:%s]", result.type == "Document" and result.name or result.link)
                                    elseif linkPrefix ~= nil and MarkdownRender.FindTableFromPrefix(linkPrefix) ~= nil then
                                        insertion = string.format("[%s]", result.link)
                                    else
                                        insertion = string.format("[%s](%s)", result.name, result.link)
                                    end
                                    local newText = before .. insertion .. after
                                    local targetCaret = #before + #insertion
                                    NotifyTextChanged(newText)
                                    DismissLinkInfo(inputElement)
                                    inputElement:SetTextAndCaret(targetCaret, newText)
                                end
                            end
                        end
                    end,
                    gui.Label{
                        classes = {"contextMenuLabel", "sizeS"},
                        text = result.name,
                        width = "100%-80",
                        height = "auto",
                        textAlignment = "left",
                        valign = "center",
                    },
                    gui.Label{
                        classes = { "contextMenuLabel", "sizeXs", typeClass },
                        text = result.type,
                        width = 80,
                        height = "auto",
                        halign = "right",
                        textAlignment = "right",
                        valign = "center",
                    },
                }
            end
        end

        local popup = gui.Panel{
            width = "auto",
            height = "auto",
            valign = "bottom",
            halign = "right",
            gui.Panel{
                classes = {"bordered", "bg"},
                width = 400,
                height = "auto",
                maxHeight = 300,
                flow = "vertical",
                children = children,
            },
        }
        ApplyPopupPositioning(inputElement, bracketPos)
        inputElement.popupsInheritStyles = true
        inputElement.popup = popup
    end

    --Start a CommandBuilder recording session for the [[/command|label]]
    --macro tag under the caret. The button's existing command seeds the step
    --list; on Done the recorded command pipe is written back into the tag.
    --If the editor is gone (or the tag was edited away) by then, the command
    --is copied to the clipboard instead so the work is not lost.
    local function StartCommandCreation(inputElement, tagText)
        --tagText is "/[strike]command|label" where strike is an optional
        --'/' (deleted) or '~' (struck) marker -- see RichMacro.pattern.
        local rest = string.sub(tagText, 2)
        local strike = ""
        local first = string.sub(rest, 1, 1)
        if first == "/" or first == "~" then
            strike = first
            rest = string.sub(rest, 2)
        end

        local pipePos = string.find(rest, "|", 1, true)
        local cmdPart = rest
        local labelPart = ""
        if pipePos ~= nil then
            cmdPart = string.sub(rest, 1, pipePos - 1)
            labelPart = string.sub(rest, pipePos + 1)
        end
        if labelPart == "" then
            labelPart = "Button"
        end

        local oldTag = string.format("[[%s]]", tagText)

        CommandBuilder.Begin{
            seedCommand = RichMacro.Unescape(cmdPart),
            complete = function(commandString)
                local newTag = string.format("[[/%s%s|%s]]", strike, RichMacro.Escape(commandString), labelPart)
                if inputElement ~= nil and inputElement.valid then
                    local text = inputElement.text or ""
                    local startPos = string.find(text, oldTag, 1, true)
                    if startPos ~= nil then
                        local newText = string.sub(text, 1, startPos - 1) .. newTag .. string.sub(text, startPos + #oldTag)
                        NotifyTextChanged(newText)
                        inputElement:SetTextAndCaret(startPos - 1 + #newTag, newText)
                        return
                    end
                end
                dmhub.CopyToClipboard("/" .. commandString)
                gui.ModalMessage{
                    title = "Command Created",
                    message = "The journal button this command was built for is no longer available. The command has been copied to the clipboard instead.",
                }
            end,
        }

        --suppress rather than dismiss: the caret is still on the tag, and a
        --plain dismiss would let the next think re-open this popup on top of
        --the recording workflow.
        SuppressLinkInfo(inputElement)
    end

    local function ShowRichTagInfo(inputElement, tagText, bracketPos)
        -- Avoid re-showing the same tag
        if tagText == linkInfoState.currentLink then
            return
        end
        linkInfoState.currentLink = tagText

        -- Parse tag name and look up description
        local tagName = tagText
        local colonPos = string.find(tagText, ":", 1, true)
        if colonPos ~= nil then
            tagName = string.sub(tagText, 1, colonPos - 1)
        end
        tagName = string.lower(tagName)

        -- Check if this is a macro tag (starts with /)
        local isMacro = string.sub(tagText, 1, 1) == "/"
        local meta
        if isMacro then
            -- Extract command and display text from macro pattern /command|text
            local pipePos = string.find(tagText, "|", 1, true)
            local macroCmd = pipePos and string.sub(tagText, 2, pipePos - 1) or string.sub(tagText, 2)
            --hide the command builder's "{Name}" step annotations from the
            --description; they are metadata, not part of what will execute.
            meta = {desc = string.format("Command button: /%s", CommandBuilder.StripAnnotations(macroCmd))}
        else
            meta = richTagDescriptions[tagName] or {}
        end

        local children = {}

        if meta.desc then
            children[#children + 1] = gui.Label{
                classes = {"fg"},
                text = meta.desc,
                fontSize = 13,
                width = "100%",
                height = "auto",
                vpad = 4,
            }
        end

        -- Render a mini preview of the tag, passing matching annotations
        -- from the current document so tags like [[encounter]] render properly
        local tagContent = string.format("[[%s]]", tagText)
        local previewAnnotations = {}
        local doc = opts.GetDocument()
        if doc ~= nil and doc.annotations ~= nil then
            -- The tag key in annotations is the tagText itself (e.g. "encounter:Name")
            -- Also check with disambiguation suffixes (-1, -2, etc.)
            for k, v in pairs(doc.annotations) do
                if k == tagText or string.starts_with(k, tagText .. "-") then
                    previewAnnotations[k] = v
                end
            end
        end
        local previewDoc = MarkdownDocument.new{
            content = tagContent,
            annotations = previewAnnotations,
        }
        children[#children + 1] = previewDoc:DisplayPanel{
            width = "100%",
            height = "auto",
            vscroll = false,
        }

        --Command buttons get a "no code" macro builder: pressing this enters
        --command creation mode (see CommandBuilder.lua) and, on Done, the
        --recorded command replaces this tag's command.
        if isMacro then
            children[#children + 1] = gui.Button{
                text = "Create Command",
                fontSize = 13,
                width = "auto",
                height = 26,
                hpad = 12,
                borderBox = true,
                halign = "center",
                vmargin = 4,
                click = function(element)
                    StartCommandCreation(inputElement, tagText)
                end,
            }
        end

        local popup = gui.Panel{
            width = "auto",
            height = "auto",
            valign = "bottom",
            halign = "right",
            gui.Panel{
                classes = {"bordered", "bg"},
                width = 300,
                height = "auto",
                maxHeight = 300,
                flow = "vertical",
                children = children,
            },
        }

        ApplyPopupPositioning(inputElement, bracketPos)
        inputElement.popupsInheritStyles = true
        inputElement.popup = popup
    end

    local function UpdateLinkInfo(inputElement)
        local text = inputElement.text
        local caretPos = inputElement.caretPosition

        -- If suppressed, only clear suppression when caret or text changes
        if linkInfoState.suppressed then
            if caretPos ~= linkInfoState.lastCaretPos or text ~= linkInfoState.lastText then
                linkInfoState.suppressed = false
            else
                return
            end
        end

        -- Check for rich tag first
        local richTagText, richBracketPos = FindCompletedRichTagAtCaret(text, caretPos)
        if richTagText ~= nil and #richTagText > 0 then
            ShowRichTagInfo(inputElement, richTagText, richBracketPos)
            return
        end

        local linkText, displayName, bracketPos = FindCompletedLinkAtCaret(text, caretPos)
        if linkText ~= nil and #linkText > 0 then
            ShowLinkInfo(inputElement, linkText, displayName, bracketPos)
        else
            DismissLinkInfo(inputElement)
        end
    end

    local UpdateAutocomplete -- forward declaration for use in AcceptAutocomplete

    local function DismissAutocomplete(inputElement)
        if #autocompleteState.results > 0 then
            inputElement.popup = nil
            autocompleteState.results = {}
            autocompleteState.selectedIndex = 1
            linkInfoState.currentLink = nil
        end
    end

    local function AcceptAutocomplete(inputElement, result)
        local text = inputElement.text
        local caretPos = inputElement.caretPosition
        local searchText, bracketPos, contextType = FindLinkContext(text, caretPos)
        if searchText == nil or bracketPos == nil then
            DismissAutocomplete(inputElement)
            return
        end

        if contextType == "linkTarget" then
            -- Replace the link target inside [text](link). bracketPos is the
            -- position of (; we keep [text]( and ) (or newline / end of line)
            -- and overwrite everything between with result.link.
            local afterCaret = string.sub(text, caretPos + 1)
            local closeOffset = string.find(afterCaret, "[)\n]")
            local replaceEnd
            if closeOffset == nil then
                replaceEnd = #text
            else
                replaceEnd = caretPos + closeOffset - 1
            end
            local before = string.sub(text, 1, bracketPos)
            local after = string.sub(text, replaceEnd + 1)
            local newText = before .. result.link .. after
            local targetCaretPos = #before + #result.link
            NotifyTextChanged(newText)
            DismissAutocomplete(inputElement)
            inputElement:SetTextAndCaret(targetCaretPos, newText)
            return
        end

        local before = string.sub(text, 1, bracketPos - 1)
        local after = string.sub(text, caretPos + 1)

        if result.isRichTagPrefix then
            -- Insert [[ and re-trigger autocomplete for rich tag names.
            DismissAutocomplete(inputElement)
            local newText = before .. "[[" .. after
            local targetCaretPos = #before + 2
            NotifyTextChanged(newText)
            inputElement:SetTextAndCaret(targetCaretPos, newText)
            return
        end

        if result.isMacroCommand then
            -- Complete a macro command: insert [[/command|Display Text]]
            DismissAutocomplete(inputElement)
            local insertion = string.format("[[/%s|%s]]", result.macroCommand, result.macroText)
            local newText = before .. insertion .. after
            -- Place caret after the insertion
            local targetCaretPos = #before + #insertion
            NotifyTextChanged(newText)
            inputElement:SetTextAndCaret(targetCaretPos, newText)
            return
        end

        if result.isRichTag then
            -- Complete a rich tag name inside [[ ]]
            DismissAutocomplete(inputElement)
            local tagName = result.link
            local insertion
            --caret offset within `insertion`; nil means the shared
            --"just inside the closing ]]" rule below.
            local insertionCaret = nil

            if result.patternExample then
                -- Pattern-based tag: insert the example content directly.
                -- e.g. counter -> [[0]], bar -> [[###--]], checkbox -> [ ] Task
                insertion, insertionCaret = RichTagExampleText(tagName)
            elseif result.takesName then
                -- Name-based tag: generate a unique name suffix.
                -- Scan the rest of the document for existing tags to avoid dupes.
                local docText = before .. after
                local baseName = tagName
                local candidate = baseName
                local index = 2
                while string.find(docText, "[[" .. candidate .. "]]", 1, true)
                   or string.find(docText, "[[" .. candidate .. ":", 1, true) do
                    candidate = baseName .. index
                    index = index + 1
                end
                insertion = string.format("[[%s]]", candidate)
            else
                insertion = string.format("[[%s]]", tagName)
            end

            local newText = before .. insertion .. after
            -- Place caret before ]] so the user can add or edit content
            local targetCaretPos = #before + (insertionCaret or (#insertion - 2))
            NotifyTextChanged(newText)
            inputElement:SetTextAndCaret(targetCaretPos, newText)
            return
        end

        if result.isPrefix then
            -- Prefix suggestion (e.g. "item:"): insert just the prefix,
            -- keep the bracket open, and re-trigger autocomplete.
            DismissAutocomplete(inputElement)
            local newText = before .. "[" .. result.link .. after
            local targetCaretPos = #before + 1 + #result.link
            NotifyTextChanged(newText)
            -- Use engine-side SetTextAndCaret which defers the caret
            -- positioning until after TMP's activation processing.
            -- The 'caretReady' event fires once the caret is stable.
            inputElement:SetTextAndCaret(targetCaretPos, newText)
            return
        end

        -- For prefixed table entries (e.g. item:Bloodbound Band), the link
        -- text is the full reference, so use [link] form directly.
        -- For other types, use [name](link) form.
        local insertion
        local linkPrefix = string.match(result.link, "^([^:]+):")
        if linkPrefix ~= nil and MarkdownRender.FindTableFromPrefix(linkPrefix) ~= nil then
            insertion = string.format("[%s]", result.link)
        else
            insertion = string.format("[%s](%s)", result.name, result.link)
        end
        local newText = before .. insertion .. after
        local targetCaretPos = #before + #insertion
        NotifyTextChanged(newText)
        DismissAutocomplete(inputElement)
        inputElement:SetTextAndCaret(targetCaretPos, newText)
    end

    local function BuildAutocompletePopup(inputElement, results)
        local maxShow = 8
        local children = {}
        inputElement.popupsInheritStyles = true

        for i = 1, math.min(#results, maxShow) do
            local result = results[i]
            local typeClass = autocompleteTypeClasses[result.type] or "fgMuted"
            children[#children + 1] = gui.Panel{
                -- bgimage = true,
                -- width excludes padding, so subtract 2*hpad to stay within parent bounds
                classes = {"contextMenuItem"},
                width = "100%-40",
                height = "auto",
                flow = "horizontal",
                halign = "center",
                hpad = 10,
                vpad = 5,
                press = function(element)
                    AcceptAutocomplete(inputElement, result)
                end,
                hover = function(element)
                    if result.isMacroCommand then
                        -- Show a preview of the macro button
                        local tagContent = string.format("[[/%s|%s]]", result.macroCommand, result.macroText)
                        local tooltipChildren = {}
                        if result.desc then
                            tooltipChildren[#tooltipChildren + 1] = gui.Label{
                                classes = {"fg"},
                                text = result.desc,
                                fontSize = 13,
                                width = "100%",
                                height = "auto",
                                vpad = 4,
                            }
                        end
                        local previewDoc = MarkdownDocument.new{
                            content = tagContent,
                        }
                        tooltipChildren[#tooltipChildren + 1] = previewDoc:DisplayPanel{
                            width = "100%",
                            height = "auto",
                            vscroll = false,
                        }
                        local panel = gui.Panel{
                            width = 300,
                            height = "auto",
                            flow = "vertical",
                            pad = 6,
                            children = tooltipChildren,
                        }
                        element.tooltip = gui.TooltipFrame(panel, {
                            interactable = false,
                            halign = "right",
                        })
                        --nil while tooltips are suppressed (see GameHud.SetTooltipsSuppressed)
                        if element.tooltip ~= nil then
                            element.tooltip:MakeNonInteractiveRecursive()
                        end
                    elseif result.isRichTag or result.isRichTagPrefix then
                        -- Render a mini document showing what the rich tag looks like.
                        local tagContent
                        if result.patternExample then
                            tagContent = RichTagExampleText(result.link)
                        elseif result.isRichTag then
                            tagContent = string.format("[[%s]]", result.link)
                        end

                        local tooltipChildren = {}
                        if result.desc then
                            tooltipChildren[#tooltipChildren + 1] = gui.Label{
                                classes = {"fg"},
                                text = result.desc,
                                fontSize = 13,
                                width = "100%",
                                height = "auto",
                                vpad = 4,
                            }
                        end
                        if tagContent then
                            local previewAnnotations = {}
                            local doc = opts.GetDocument()
                            if doc ~= nil and doc.annotations ~= nil and result.link then
                                for k, v in pairs(doc.annotations) do
                                    if k == result.link or string.starts_with(k, result.link .. "-") then
                                        previewAnnotations[k] = v
                                    end
                                end
                            end
                            local previewDoc = MarkdownDocument.new{
                                content = tagContent,
                                annotations = previewAnnotations,
                            }
                            tooltipChildren[#tooltipChildren + 1] = previewDoc:DisplayPanel{
                                width = "100%",
                                height = "auto",
                                vscroll = false,
                            }
                        end
                        if #tooltipChildren > 0 then
                            local panel = gui.Panel{
                                width = 300,
                                height = "auto",
                                flow = "vertical",
                                pad = 6,
                                children = tooltipChildren,
                            }
                            element.tooltip = gui.TooltipFrame(panel, {
                                interactable = false,
                                halign = "right",
                            })
                            --nil while tooltips are suppressed (see GameHud.SetTooltipsSuppressed)
                            if element.tooltip ~= nil then
                                element.tooltip:MakeNonInteractiveRecursive()
                            end
                        end
                    else
                        CustomDocument.PreviewLink(element, result.link)
                    end
                end,
                gui.Label{
                    classes = {"fg", "sizeXs", "contextMenuLabel"},
                    text = result.name,
                    width = "100%-90",
                    height = "auto",
                    textAlignment = "left",
                    valign = "center",
                },
                gui.Label{
                    classes = {"sizeXs", "contextMenuLabel", typeClass},
                    text = result.type,
                    width = 90,
                    height = "auto",
                    halign = "right",
                    textAlignment = "right",
                    valign = "center",
                },
            }
        end

        if #results > maxShow then
            children[#children + 1] = gui.Label{
                classes = { "fgMuted", "sizeXxs" },
                text = string.format("... and %d more results", #results - maxShow),
                width = "100%",
                height = "auto",
                textAlignment = "center",
                vpad = 4,
            }
        end

        return gui.Panel{
            width = "auto",
            height = "auto",
            valign = "bottom",
            halign = "right",
            gui.Panel{
                classes = {"bordered", "bgAlt"},
                width = 400,
                height = "auto",
                maxHeight = 300,
                flow = "vertical",
                children = children,
            },
        }
    end

    UpdateAutocomplete = function(inputElement)
        local text = inputElement.text
        local caretPos = inputElement.caretPosition
        local searchText, bracketPos, contextType = FindLinkContext(text, caretPos)

        if searchText == nil then
            DismissAutocomplete(inputElement)
            return
        end

        local results = {}

        if contextType == "richTag" then
            -- Inside [[ -- search for rich tag completions
            local searchLower = string.lower(searchText)
            -- Split on colon: tag name vs tag data
            local tagName = searchLower
            local colonPos = string.find(searchLower, ":", 1, true)
            if colonPos ~= nil then
                tagName = string.sub(searchLower, 1, colonPos - 1)
            end

            -- Only offer tag name completions if we haven't typed a colon yet
            if colonPos == nil then
                for name, richTag in pairs(MarkdownDocument.RichTagRegistry) do
                    if string.find(name, tagName, 1, true) == 1 and #name > #tagName then
                        local meta = richTagDescriptions[name] or {}
                        local displayName = name
                        if meta.patternExample then
                            displayName = string.format("%s  e.g. %s", name, (RichTagExampleText(name)))
                        end
                        results[#results + 1] = {
                            name = displayName,
                            link = name,
                            type = "Rich Tag",
                            isRichTag = true,
                            desc = meta.desc,
                            takesName = meta.takesName,
                            patternExample = meta.patternExample,
                        }
                    end
                end
            end

            -- When the search text starts with /, offer command completions
            if string.sub(searchLower, 1, 1) == "/" then
                local cmdSearch = string.sub(searchLower, 2) -- text after the /
                local pipePos = string.find(cmdSearch, "|", 1, true)
                -- Only offer command completions before the pipe
                if pipePos == nil then
                    -- Search registered UI commands
                    local registeredCmds = Commands.GetRegisteredCommands and Commands.GetRegisteredCommands() or {}
                    for id, info in pairs(registeredCmds) do
                        local cmdName = info.command
                        local displayName = info.name or id
                        -- For setting-based commands, use "toggle settingname"
                        if cmdName == nil and info.setting ~= nil then
                            cmdName = string.format("toggle %s", info.setting)
                        end
                        if cmdName ~= nil and (#cmdSearch == 0 or string.find(string.lower(cmdName), cmdSearch, 1, true) or string.find(string.lower(displayName), cmdSearch, 1, true)) then
                            local suggestedText = displayName
                            results[#results + 1] = {
                                name = string.format("/%s  -  %s", cmdName, displayName),
                                link = cmdName,
                                type = "Command",
                                isMacroCommand = true,
                                macroCommand = cmdName,
                                macroText = suggestedText,
                                desc = string.format("Runs /%s when clicked", cmdName),
                            }
                        end
                    end

                    -- Search registered macros
                    local macros = Commands.GetAllMacros and Commands.GetAllMacros() or {}
                    for name, info in pairs(macros) do
                        if #cmdSearch == 0 or string.find(string.lower(name), cmdSearch, 1, true) then
                            -- Skip if already added from registered commands
                            local alreadyAdded = false
                            for _, r in ipairs(results) do
                                if r.isMacroCommand and r.macroCommand == name then
                                    alreadyAdded = true
                                    break
                                end
                            end
                            if not alreadyAdded then
                                local suggestedText = info.summary or name
                                -- Capitalize first letter for display
                                suggestedText = string.upper(string.sub(suggestedText, 1, 1)) .. string.sub(suggestedText, 2)
                                results[#results + 1] = {
                                    name = string.format("/%s  -  %s", name, info.summary or name),
                                    link = name,
                                    type = "Command",
                                    isMacroCommand = true,
                                    macroCommand = name,
                                    macroText = suggestedText,
                                    desc = info.doc or string.format("Runs /%s when clicked", name),
                                }
                            end
                        end
                    end

                    -- Also search Commands table directly for callable functions
                    for name, fn in pairs(Commands) do
                        if type(fn) == "function" and name ~= "Register" and name ~= "RegisterMacro"
                           and name ~= "GetMacroInfo" and name ~= "GetAllMacros"
                           and name ~= "GetRegisteredCommands" and name ~= "AccumulateMenuItems"
                           and not string.starts_with(name, "_") then
                            if #cmdSearch == 0 or string.find(string.lower(name), cmdSearch, 1, true) then
                                -- Skip if already added
                                local alreadyAdded = false
                                for _, r in ipairs(results) do
                                    if r.isMacroCommand and r.macroCommand == name then
                                        alreadyAdded = true
                                        break
                                    end
                                end
                                if not alreadyAdded then
                                    local macroInfo = Commands.GetMacroInfo and Commands.GetMacroInfo(name) or nil
                                    local summary = macroInfo and macroInfo.summary or name
                                    local suggestedText = string.upper(string.sub(summary, 1, 1)) .. string.sub(summary, 2)
                                    results[#results + 1] = {
                                        name = string.format("/%s", name),
                                        link = name,
                                        type = "Command",
                                        isMacroCommand = true,
                                        macroCommand = name,
                                        macroText = suggestedText,
                                        desc = macroInfo and macroInfo.doc or string.format("Runs /%s when clicked", name),
                                    }
                                end
                            end
                        end
                    end
                end
            end
        elseif contextType == "linkTarget" then
            -- Inside [text](...) -- search for links to fill the target.
            -- Same backing search as plain [ but without the [[ rich-tag prefix
            -- (rich tags can't be the target of a Markdown link).
            if #searchText < 1 then
                DismissAutocomplete(inputElement)
                return
            end
            results = CustomDocument.SearchLinks(searchText)
        else
            -- Inside [ -- search for links
            if #searchText < 1 then
                DismissAutocomplete(inputElement)
                return
            end

            results = CustomDocument.SearchLinks(searchText)

            -- Offer [[ rich tag prefix when search text is short
            if #searchText <= 1 then
                table.insert(results, 1, {
                    name = "[[  Rich Tag",
                    link = "[[",
                    type = "Rich Tag",
                    isRichTagPrefix = true,
                    desc = "Insert an interactive element (dice, image, counter, etc.)",
                })
            end
        end

        -- Rank entries by how well their name matches the typed text. The
        -- effective search term drops any recognized table prefix (e.g. the
        -- "item:" in "item:heal") so "Healing Potion" still ranks as a prefix
        -- match. rank 0 = exact name, 1 = name starts with the search, 2 =
        -- substring match anywhere.
        local rankSearch = string.lower(searchText)
        local rankColon = string.find(rankSearch, ":", 1, true)
        if rankColon ~= nil then
            rankSearch = string.sub(rankSearch, rankColon + 1)
        end
        local function MatchRank(name)
            local n = string.lower(name or "")
            if n == rankSearch then return 0 end
            if string.find(n, rankSearch, 1, true) == 1 then return 1 end
            return 2
        end

        -- Sort prefix suggestions first, then by match rank, then alphabetically.
        table.sort(results, function(a, b)
            -- Rich tag prefix always first
            if (a.isRichTagPrefix and true or false) ~= (b.isRichTagPrefix and true or false) then
                return a.isRichTagPrefix and true or false
            end
            if (a.isPrefix and true or false) ~= (b.isPrefix and true or false) then
                return a.isPrefix and true or false
            end
            local ra, rb = MatchRank(a.name), MatchRank(b.name)
            if ra ~= rb then
                return ra < rb
            end
            return a.name < b.name
        end)

        if #results == 0 then
            DismissAutocomplete(inputElement)
            return
        end

        autocompleteState.results = results
        autocompleteState.selectedIndex = 1
        local popup = BuildAutocompletePopup(inputElement, results)
        ApplyPopupPositioning(inputElement, bracketPos)
        inputElement.popup = popup
    end

    return {
        Update = UpdateAutocomplete,
        Dismiss = DismissAutocomplete,
        UpdateLinkInfo = UpdateLinkInfo,
        FindLinkContext = FindLinkContext,
        state = autocompleteState,
    }
end

--Bottom strip of rich-tag annotation editors (encounter pickers, dice
--configs, image selectors, ...). Scans the content for [[tags]] whose
--registry entry has hasEdit, CREATES any missing annotation object on the
--document (this is what backs a freshly typed tag: display renders nothing
--for a tag with no annotation), and shows each tag's editor widget.
--Shared by the classic and live editors. Drive it by firing "editDocument"
--with the current content, or "refreshDocument" with a doc to pull from.
--opts.GetDocument() returns the MarkdownDocument being edited.
local function CreateAnnotationsPanel(opts)
    local m_richPanels = {}

    return gui.Panel {
        width = "98%",
        height = "auto",
        maxHeight = 200,
        vscroll = true,
        vmargin = 8,
        flow = "horizontal",
        wrap = true,

        refreshDocument = function(element, doc)
            if doc ~= nil then
                element:FireEvent("editDocument", doc:GetTextContent())
            end
        end,

        editDocument = function(element, content)
            local doc = opts.GetDocument()
            if doc == nil then
                return
            end

            local tagsSeen = {}

            local newRichPanels = {}
            local children = {}
            local tokens = BreakdownRichTags(content)
            for i, token in ipairs(tokens) do
                if token.type == "tag" then
                    local text, suffix = token.text:match("^(.-):(.*)$")
                    if suffix == nil then
                        text = token.text
                    end

                    local richTagInfo = MarkdownDocument.RichTagRegistry[string.lower(text)]

                    if richTagInfo ~= nil and richTagInfo.hasEdit then
                        local candidate = token.text
                        local index = 1
                        while tagsSeen[candidate] do
                            candidate = token.text .. '-' .. index
                            index = index + 1
                        end

                        tagsSeen[candidate] = true

                        local richTag = doc.annotations[candidate]
                        --patch over any possible bugs where the saved annotation is not a proper table.
                        if richTag ~= nil and getmetatable(richTag) == nil then
                            richTag = nil
                            doc.annotations[candidate] = nil
                        end

                        if richTag == nil and MarkdownDocument.IsLegalAnnotationKey(candidate) then
                            richTag = richTagInfo.Create()
                            richTag.identifier = suffix or false
                            doc.annotations[candidate] = richTag
                        end

                        if richTag ~= nil and richTagInfo.hasEdit ~= "hidden" then
                            local richPanel = m_richPanels[candidate] or gui.Panel {
                                width = "auto",
                                height = 120,
                                flow = "vertical",
                                halign = "left",
                                valign = "top",
                                hmargin = 4,
                                gui.Panel {
                                    width = "auto",
                                    height = 96,
                                    richTag:CreateEditor(),
                                },
                                gui.Label {
                                    text = candidate,
                                    fontSize = CustomDocument.ScaleFontSize(12),
                                    textAlignment = "center",
                                    width = 96,
                                    height = "auto",
                                    halign = "center",
                                    valign = "center",
                                },
                            }

                            newRichPanels[candidate] = richPanel
                            children[#children + 1] = richPanel

                            richPanel:FireEventTree("refreshEditor", richTag)
                        end
                    end
                end
            end

            m_richPanels = newRichPanels
            element.children = children
        end,
    }
end

--Forward-declared here because the toolbar's Formatting Guide button closes
--over it, but its body builds live MarkdownDocument samples and so has to be
--defined at the end of the file, after the rest of the module exists.
local MarkdownReferenceTooltip

--Formatting toolbar for the seamless editor: inline wraps (bold/italic/...),
--heading and list line prefixes, spoilers, link/divider inserts, media/widget
--rich tags, the Formatting Guide, and the stylesheet picker. opts:
--  GetInput()               - returns the input to apply an action to.
--                             Return nil to make the action a no-op.
--  GetStylesheetId()        - current stylesheet id ("" for none).
--  OnStylesheetChanged(id)  - host-specific stylesheet application.
--  OnToggleRaw() (optional) - hosts with a raw markdown mode (the seamless
--                             editor) get a right-side Raw toggle button;
--                             GetRawMode() supplies its pressed state.
--  statusPanel (optional)   - panel placed at the right end of the stylesheet
--                             row (the seamless editor's save status).
local function CreateMarkdownToolbar(opts)
    --caretOverride: hosts that had to reactivate an editor pass the intended
    --caret explicitly, because SetTextAndCaret defers actual caret placement
    --across the input's focus acquisition and input.caretPosition cannot be
    --trusted yet. Overrides collapse the selection at that position.
    local function InsertAction(input, action, caretOverride)
        local text = input.text or ""
        local caret = caretOverride or input.caretPosition or #text
        local anchor = caretOverride or input.selectionAnchorPosition or caret
        local selStart = math.min(caret, anchor)
        local selEnd   = math.max(caret, anchor)
        local selected = text:sub(selStart + 1, selEnd)

        local newText, newCaret

        if action.mode == "wrap" then
            local body = selected
            if body == "" then body = action.placeholder or "" end
            newText = text:sub(1, selStart)
                    .. action.prefix .. body .. action.suffix
                    .. text:sub(selEnd + 1)
            newCaret = selStart + #action.prefix + #body
        elseif action.mode == "linePrefix" then
            local lineStart = selStart
            while lineStart > 0 and text:sub(lineStart, lineStart) ~= "\n" do
                lineStart = lineStart - 1
            end
            newText = text:sub(1, lineStart) .. action.prefix
                    .. text:sub(lineStart + 1)
            newCaret = selStart + #action.prefix
        else
            newText = text:sub(1, selStart) .. action.text
                    .. text:sub(selEnd + 1)
            newCaret = selStart + (action.caretOffset or #action.text)
        end

        input:SetTextAndCaret(newCaret, newText)
        input:FireEvent("edit")
    end

    local function ApplyAction(action)
        local input, caretOverride = opts.GetInput()
        if input == nil or not input.valid then
            return
        end
        InsertAction(input, action, caretOverride)
    end

    local function WrapHandler(prefix, suffix)
        return function() ApplyAction{
            mode = "wrap", prefix = prefix, suffix = suffix,
        } end
    end

    local function LineHandler(prefix)
        return function() ApplyAction{
            mode = "linePrefix", prefix = prefix,
        } end
    end

    local function InsertHandler(text, caretOffset)
        return function() ApplyAction{
            mode = "insert", text = text, caretOffset = caretOffset,
        } end
    end

    --A blank power roll in our block syntax: a "|Name: Characteristic" header
    --followed by one "|outcome" line per tier. The header names a real
    --characteristic so the rendered block's roll link resolves out of the box,
    --and the tier wording matches the stylesheet showcase sample.
    local POWER_ROLL_STARTER =
        "\n|Might Test: Might\n|You fail.\n|You succeed at a cost.\n|You succeed.\n"

    --The block header carries exactly one characteristic, but a test may suggest
    --several, so take the first in the game's canonical order. Falls back to the
    --starter's default for a group with no skill behind it (the legacy "Tests"
    --group), which keeps the roll link resolvable either way.
    local function PowerRollBlockCharacteristic(group, index)
        local characteristics = PowerRollTableGroup.GetCharacteristics(group, index)
        for _, attrid in ipairs(creature.attributeIds) do
            if characteristics[attrid] then
                return creature.attributesInfo[attrid].description
            end
        end

        return "Might"
    end

    --Turn one authored power roll table into the block syntax. Tier text is
    --emitted verbatim -- no tier string in the compendium contains a "|" or a
    --newline, the two characters that would break the block apart.
    local function PowerRollBlockText(id)
        local group, index = PowerRollTableGroup.GetGroupAndIndex(id)
        if group == nil then
            return nil
        end

        local powerTable = group.tables[index]
        if powerTable == nil then
            return nil
        end

        --PowerRollDisplay derives BOTH the characteristic and the skill by scanning
        --this field for their names, so naming the skill here is what lets a roll
        --launched from a journal carry the hero's skill bonus instead of being a
        --bare characteristic test. No skill name contains a characteristic name (or
        --another skill's), so the substring scan can't cross them over.
        local skill = PowerRollTableGroup.GetSkill(group)
        local attr = PowerRollBlockCharacteristic(group, index)
        local name = string.format("%s - %s", group.name, powerTable.name)

        if skill ~= nil then
            attr = string.format("%s, %s", attr, skill.name)
            --The group is named after the skill, which now appears in attr, so drop
            --the prefix rather than render "Gymnastics" twice in one header.
            name = powerTable.name
        end

        local lines = { string.format("|%s: %s", name, attr) }

        for _, tier in ipairs(powerTable.tiers) do
            lines[#lines + 1] = string.format("|%s", tier)
        end

        --Leading and trailing newline so the block lands on its own lines, the
        --same shape the blank starter inserts.
        return string.format("\n%s\n", table.concat(lines, "\n"))
    end

    --Options for the Power Roll menu: the blank starter, then every authored
    --test. CreateDropdownOptions is the same list the Request Rolls dialog
    --offers, so the two stay in step as tests are added.
    local function PowerRollMenuOptions()
        local result = {
            { id = "", text = "Power Roll" },
            { id = "//blank", text = "Blank power roll" },
        }

        for _, option in ipairs(PowerRollTableGroup.CreateDropdownOptions()) do
            result[#result + 1] = option
        end

        return result
    end

    --Insert a rich tag from the Insert Media / Insert Widget menus.
    --Named tags ([[dice]], [[image]], ...) are inserted by name and get their
    --own line. Pattern tags (macro/bar/counter/checkbox/setting) are matched on
    --the SHAPE of their content, never by name -- [[macro]] matches no pattern,
    --resolves to an annotation that does not exist, and renders as nothing at
    --all -- so those insert a working example from g_richTagDescriptions
    --instead, the same text the [[ autocomplete inserts for them. The caret
    --lands just inside the closing ]] so the example stays whole and typing
    --extends the part worth editing (a macro's label, a bar's fill).
    local function RichTagHandler(tagName)
        local example, exampleCaret = RichTagExampleText(tagName)
        if example ~= nil then
            return function() ApplyAction{
                mode = "insert",
                text = example,
                caretOffset = exampleCaret,
            } end
        end
        return function() ApplyAction{
            mode = "insert",
            text = string.format("[[%s]]\n", tagName),
        } end
    end

    --Codex Design System treatment (tokens/colors.css + effects.css and the
    --Button/Select specs): controls are bordered ghosts on the warm-black
    --surface ladder with the single gold accent at graded alphas. Hover
    --brightens the border 0.28 -> 0.6 and steps the surface, and nothing
    --moves, fades, or casts a shadow.
    --accent updated from gold (#c8a45a) to white by request; the graded
    --alphas are unchanged so the design's weights are preserved.
    local DS_SURFACE_2   = "#1a1a1e"   --buttons / inputs
    local DS_SURFACE_3   = "#222228"   --hover surface
    local DS_TEXT        = "#e4ddd0"   --parchment body text
    local DS_GOLD_BD     = "#ffffff47" --white @ 0.28: control border
    local DS_GOLD_BD_HI  = "#ffffff99" --white @ 0.6: hover/active border
    local DS_GOLD        = "#ffffff"   --the single accent
    local DS_GOLD_DIM    = "#ffffff1f" --white @ 0.12: selected/accent fill
    local DS_GOLD_FILL_HI = "#ffffff59" --white @ 0.35: accent hover fill
    local DS_GOLD_BD_LO  = "#ffffff26" --white @ 0.15: hairline dividers
    local DS_SURFACE     = "#131315"   --popover surface
    local DS_TEXT_SOFT   = "#7a7468"   --warm-muted secondary labels

    --Applied to the toolbar root via ThemeEngine.MergeTokens, the documented
    --path for overriding inherited theme styling on one control subtree.
    --These are hardcoded Codex Design System values rather than theme tokens
    --by explicit decision: the design language is being trialed on this one
    --surface before deciding whether to author it as a real theme.
    --NOTE: no cornerRadius in these rules, deliberately. The theme owns
    --corner radii; our design treatment only overrides color and border
    --weight, so the rounded corners carry through the whole toolbar.
    --selector arity matters: the theme styles text buttons via
    --{label, button}, so these rules must carry both selectors (plus
    --states) to outrank the theme's whiteish border and fill.
    local dsToolbarStyles = {
        {
            selectors = { "label", "button" },
            bgimage = "panels/square.png",
            bgcolor = DS_SURFACE_2,
            borderColor = DS_GOLD_BD,
            border = 1,
            color = DS_TEXT,
        },
        {
            selectors = { "label", "button", "hover" },
            bgcolor = DS_SURFACE_3,
            borderColor = DS_GOLD_BD_HI,
        },
        {
            selectors = { "label", "button", "press" },
            bgcolor = DS_SURFACE,
            borderColor = DS_GOLD_BD_HI,
        },
        {
            --pressed-in look for toggle buttons (the Raw mode toggle).
            selectors = { "label", "button", "selected" },
            bgcolor = DS_GOLD_DIM,
            borderColor = DS_GOLD_BD_HI,
        },
        {
            selectors = { "dropdown" },
            bgimage = "panels/square.png",
            bgcolor = DS_SURFACE_2,
            borderColor = DS_GOLD_BD,
            border = 1,
        },
        {
            selectors = { "dropdown", "hover" },
            bgcolor = DS_SURFACE_3,
            borderColor = DS_GOLD_BD_HI,
        },
        {
            selectors = { "label", "dropdownLabel" },
            color = DS_TEXT,
            fontSize = 14,
        },
        {
            selectors = { "label", "dropdownOption" },
            fontSize = 14,
        },
    }

    local function ToolbarButton(label, fontSize, width, handler)
        return gui.Button{
            text = label,
            width = width or 30,
            height = 30,
            fontSize = fontSize or 15,
            valign = "center",
            hmargin = 3,
            press = handler,
        }
    end

    --hairline between control groups (design: 1px x 20px, gold @ 0.15,
    --with the design's wider inter-group gap).
    local function GroupDivider()
        return gui.Panel{
            width = 1,
            height = 20,
            valign = "center",
            hmargin = 9,
            bgimage = "panels/square.png",
            bgcolor = DS_GOLD_BD_LO,
        }
    end

    --the curated "earned" text-color palette from the design system; the
    --free color wheel is deliberately gone. Picking a swatch wraps the
    --selection in <color=hex>.
    local dsPalette = {
        { name = "Gold",      hex = "#c8a45a" },
        { name = "Parchment", hex = "#e4ddd0" },
        { name = "Healthy",   hex = "#2D6A4F" },
        { name = "Winded",    hex = "#7A4A18" },
        { name = "Dying",     hex = "#6B2020" },
        { name = "Success",   hex = "#4db88c" },
        { name = "Warning",   hex = "#e8a030" },
        { name = "Failure",   hex = "#c94040" },
    }

    local function ColorSwatch(entry, host)
        return gui.Panel{
            width = 26,
            height = 26,
            hmargin = 4,
            vmargin = 4,
            bgimage = "panels/square.png",
            bgcolor = entry.hex,
            cornerRadius = 13,
            border = 2,
            borderColor = "#0a0a0b",
            styles = {
                {
                    selectors = { "hover" },
                    borderColor = DS_GOLD_BD_HI,
                },
            },
            press = function(element)
                host.popup = nil
                WrapHandler(string.format("<color=%s>", entry.hex), "</color>")()
            end,
        }
    end

    local function ColorButton()
        local button
        button = gui.Button{
            text = "Color",
            width = 64,
            height = 30,
            fontSize = 14,
            valign = "center",
            hmargin = 3,
            press = function(element)
                if element.popup ~= nil then
                    element.popup = nil
                    return
                end
                local rows = {}
                for rowIndex = 0, 1 do
                    local swatches = {}
                    for col = 1, 4 do
                        local entry = dsPalette[rowIndex * 4 + col]
                        if entry ~= nil then
                            swatches[#swatches + 1] = ColorSwatch(entry, element)
                        end
                    end
                    rows[#rows + 1] = gui.Panel{
                        flow = "horizontal",
                        width = "auto",
                        height = "auto",
                        children = swatches,
                    }
                end
                element.popupPositioning = "panel"
                element.popup = gui.Panel{
                    width = "auto",
                    height = "auto",
                    valign = "bottom",
                    halign = "right",
                    --themed surface classes (same as the autocomplete popup)
                    --so the menu chrome, including corner radius, follows
                    --the user's theme.
                    gui.Panel{
                        classes = { "bordered", "bg" },
                        flow = "vertical",
                        width = "auto",
                        height = "auto",
                        pad = 8,
                        borderBox = false,
                        children = rows,
                    },
                }
            end,
        }
        return button
    end

    local headingOptions = {
        { id = "",       text = "Heading" },
        { id = "# ",     text = "H1" },
        { id = "## ",    text = "H2" },
        { id = "### ",   text = "H3" },
        { id = "#### ",  text = "H4" },
        { id = "##### ", text = "H5" },
        { id = "> ",     text = "Quote" },
    }

    local mediaTags  = { "image", "sound", "ability", "scene",
                         "encounter", "party", "follower" }
    local widgetTags = { "dice", "bar", "counter", "checkbox", "macro",
                         "reminder", "timer", "setting", "puzzle" }

    --The option id stays the internal tag name (the change handler inserts by
    --tag name), but the label shown can differ -- see menuLabel above.
    local function TagMenuLabel(t)
        local meta = g_richTagDescriptions[t]
        return (meta ~= nil and meta.menuLabel) or t
    end

    local mediaOptions = { { id = "", text = "Insert Media" } }
    for _, t in ipairs(mediaTags) do
        mediaOptions[#mediaOptions + 1] = { id = t, text = TagMenuLabel(t) }
    end

    local widgetOptions = { { id = "", text = "Insert Widget" } }
    for _, t in ipairs(widgetTags) do
        widgetOptions[#widgetOptions + 1] = { id = t, text = TagMenuLabel(t) }
    end
    --Draw Steel! lives in the widget menu but is not a rich tag: it inserts
    --the roll-link markup, so it gets a sentinel id the change handler
    --dispatches specially (a tag id can never start with "//").
    widgetOptions[#widgetOptions + 1] = { id = "//drawsteel", text = "Draw Steel!" }

    local toolbarRow = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "horizontal",
        wrap = true,
        valign = "top",
        halign = "left",
        borderBox = true,
        --design metrics: 11px vertical breathing room, 16px edge inset.
        hpad = 16,
        vpad = 10,

        --group: history. Only hosts that supply an undo implementation get
        --these (the live editor); the classic editor relies on the input's
        --native undo. The wrapper keeps the positional children list free of
        --nil holes when the group is absent.
        gui.Panel{
            flow = "horizontal",
            width = "auto",
            height = "auto",
            valign = "center",
            children = (opts.OnUndo ~= nil) and {
                ToolbarButton("Undo", 14, 52, function() opts.OnUndo() end),
                ToolbarButton("Redo", 14, 52, function()
                    if opts.OnRedo ~= nil then opts.OnRedo() end
                end),
                GroupDivider(),
            } or {},
        },

        --group: text style (typographic glyphs per the design).
        ToolbarButton("<b>B</b>", 15, 30, WrapHandler("**", "**")),
        ToolbarButton("<i>I</i>", 15, 30, WrapHandler("*", "*")),
        ToolbarButton("<u>U</u>", 15, 30, WrapHandler("__", "__")),
        ToolbarButton("<s>S</s>", 15, 30, WrapHandler("~~", "~~")),

        GroupDivider(),

        --group: marks.
        ColorButton(),
        ToolbarButton("Spoiler", 14, 66, WrapHandler("{", "}")),
        gui.Dropdown{
            width = 100, height = 30, idChosen = "", hmargin = 3,
            options = headingOptions,
            change = function(element)
                if element.idChosen ~= "" then
                    LineHandler(element.idChosen)()
                    element.idChosen = ""
                end
            end,
        },

        GroupDivider(),

        --group: blocks.
        ToolbarButton("List",    14, 52, LineHandler("* ")),
        ToolbarButton("Divider", 14, 68, InsertHandler("\n---\n", 5)),
        ToolbarButton("Link",    14, 50, InsertHandler("[]", 1)),
        --starter 2x2 table; caret lands on the first header cell. The
        --separator row is optional in our dialect but emitting it keeps the
        --markdown portable (GitHub/Obsidian) and carries column alignment.
        ToolbarButton("Table",   14, 56, InsertHandler("\n|Header|Header|\n|---|---|\n|Cell|Cell|\n|Cell|Cell|\n", 2)),
        --Power rolls are usually a heroic test out of the compendium rather than
        --something authored from scratch, so this is a menu over the authored
        --tests with the blank starter kept as its first entry. Searchable
        --because there are 200+ of them. Caret lands at the start of the name,
        --the same place the Table button leaves it.
        gui.Dropdown{
            width = 116, height = 30, idChosen = "", hmargin = 3,
            hasSearch = true,
            --Test names are far longer than the toolbar can spare, so detach the
            --open menu from the control's width rather than wrapping every entry
            --over three lines. Left-aligned so it opens rightward from the button
            --instead of straddling it, which also puts the search field on top of
            --the control rather than off to its left.
            menuWidth = 440,
            menuAlign = "left",
            options = PowerRollMenuOptions(),
            change = function(element)
                local chosen = element.idChosen
                element.idChosen = ""

                if chosen == "" then
                    return
                end

                if chosen == "//blank" then
                    ApplyAction{ mode = "insert", text = POWER_ROLL_STARTER, caretOffset = 2 }
                    return
                end

                local text = PowerRollBlockText(chosen)
                if text ~= nil then
                    ApplyAction{ mode = "insert", text = text, caretOffset = 2 }
                end
            end,
        },

        GroupDivider(),

        --Draw Steel! power-roll link as a first-class button (restored by
        --request -- heavy journal users reach for it constantly). Inserts the
        --same roll-link markup the Insert Widget menu's "Draw Steel!" entry
        --does; that entry stays as a fallback.
        ToolbarButton("Draw Steel!", 14, 96, InsertHandler('[[//link "Draw Steel!"|Draw Steel!]]')),

        --group: insert. Not pushed to the right edge: a "100% available"
        --spacer renders zero wide here, and it fills the wrap line exactly,
        --which makes the wrap pass reserve a phantom second line (the row
        --renders one line of controls but two lines of height).
        gui.Dropdown{
            width = 118, height = 30, idChosen = "", hmargin = 3,
            options = mediaOptions,
            change = function(element)
                if element.idChosen ~= "" then
                    RichTagHandler(element.idChosen)()
                    element.idChosen = ""
                end
            end,
        },

        gui.Dropdown{
            width = 118, height = 30, idChosen = "", hmargin = 3,
            options = widgetOptions,
            change = function(element)
                if element.idChosen == "//drawsteel" then
                    --not a rich tag: insert the Draw Steel! roll link.
                    InsertHandler('[[//link "Draw Steel!"|Draw Steel!]]')()
                    element.idChosen = ""
                elseif element.idChosen ~= "" then
                    RichTagHandler(element.idChosen)()
                    element.idChosen = ""
                end
            end,
        },

        --group: raw markdown mode toggle, hosts that support it only (the
        --seamless editor). Same nil-hole-free wrapper recipe as the history
        --group.
        gui.Panel{
            flow = "horizontal",
            width = "auto",
            height = "auto",
            valign = "center",
            children = (opts.OnToggleRaw ~= nil) and {
                GroupDivider(),
                gui.Button{
                    text = "Raw",
                    width = 48,
                    height = 30,
                    fontSize = 14,
                    valign = "center",
                    hmargin = 3,
                    create = function(element)
                        element:SetClass("selected", opts.GetRawMode ~= nil and opts.GetRawMode() == true)
                    end,
                    press = function(element)
                        opts.OnToggleRaw()
                        element:SetClass("selected", opts.GetRawMode ~= nil and opts.GetRawMode() == true)
                    end,
                },
            } or {},
        },


        --comment out the guide for now. Maybe add it back later?
        --[[
        --group: the markdown syntax reference. Hover-only (the tooltip IS the
        --content); this was the classic editor's "Formatting Guide" link and
        --moved onto the toolbar when that editor was removed.
        GroupDivider(),
        gui.Button{
            text = "Guide",
            width = 62,
            height = 30,
            fontSize = 14,
            valign = "center",
            hmargin = 3,
            hover = function(element)
                element.tooltip = MarkdownReferenceTooltip()
            end,
        },
        ]]

    }

    --Bar 4 per the handoff: the stylesheet picker is its own row with an
    --uppercase tracked label, not a tail entry on the format bar.
    local stylesheetRow = gui.Panel{
        flow = "horizontal",
        width = "100%",
        height = "auto",
        valign = "top",
        halign = "left",
        borderBox = true,
        hpad = 16,
        vpad = 8,
        gui.Label{
            text = "STYLESHEET",
            fontSize = 11,
            bold = true,
            color = DS_TEXT_SOFT,
            width = "auto",
            height = "auto",
            halign = "left",
            valign = "center",
            rmargin = 14,
        },
        gui.Dropdown{
            width = 220,
            height = 30,
            halign = "left",
            options = JournalStylesheet.PickerOptions(),
            idChosen = opts.GetStylesheetId() or "",
            change = function(element)
                ---@cast element Dropdown
                opts.OnStylesheetChanged(element.idChosen)
            end,
        },

        opts.statusPanel,
    }

    local function ToolbarHairline()
        return gui.Panel{
            width = "100%",
            height = 1,
            bgimage = "panels/square.png",
            bgcolor = DS_GOLD_BD_LO,
        }
    end

    --the design separates every chrome row with a gold hairline; the
    --toolbar carries its own rules so both editors get them. The design
    --styles live on this wrapper so the stylesheet row's dropdown inherits
    --them too.
    return gui.Panel{
        flow = "vertical",
        width = "100%",
        height = "auto",
        valign = "top",
        bmargin = 6,
        styles = ThemeEngine.MergeTokens(dsToolbarStyles),
        toolbarRow,
        ToolbarHairline(),
        stylesheetRow,
        ToolbarHairline(),
    }
end

--------------------------------------------------------------------------------
--Seamless editor (v3 surface): ONE gui.TextEditor over the whole markdown
--source with the engine display transform (richDisplay = true) hiding syntax
--in place -- Obsidian-style. See JOURNAL_SEAMLESS_EDITOR_PLAN.md at the engine
--repo root. The compiler below is the Lua half of the contract: it turns the
--source into a flat list of hide/style/replace/island decorations (1-based
--inclusive BYTE offsets, Lua string conventions) that the C# DisplayTransform
--applies. The C# side owns reveal (the caret's line always shows raw source),
--caret mapping, and island geometry export; widgets stay Lua panels floated
--over the text from the islandLayout event.
--------------------------------------------------------------------------------

local Seamless = {}

--Dim ink for structural markers the editor keeps visible rather than hiding
--(the ::: fences). A mid-gray reads on both the dark default page and the
--light parchment stylesheets, where a low-alpha white would vanish.
local SEAMLESS_FENCE_DIM = "#8a8a8a"

--Above this many non-whitespace source characters the editor drops glossary
--underlines (see the glossary setup in CompileDecorations for why).
local SEAMLESS_GLOSSARY_MAX_GLYPHS = 14000

--Open/close TMP tag pair for a heading level's skin entry. Mirrors
--SkinHeadingMarkup, but as a pair around a source RANGE rather than wrapping a
--copied string. Case transforms (allcaps) are omitted: a display decoration
--must never rewrite the text itself. Skin alignment (h.align) is not painted
--in the editor yet; explicit :<>-marker alignment is handled by the line pass
--(TMP stamps a line's alignment at its LAST char, so an align pair opening
--mid-display-line -- e.g. while syntax is revealed -- still aligns the line).
function Seamless.HeadingTags(h)
    h = h or {}
    local open, close = "", ""
    if h.sizePct and h.sizePct ~= 100 then
        open = open .. string.format("<size=%d%%>", h.sizePct)
        close = "</size>" .. close
    end
    if h.weight == "bold" or h.weight == "black" then
        open = open .. "<b>"
        close = "</b>" .. close
    end
    local tracking = h.tracking or 0
    if tracking ~= 0 then
        open = open .. string.format("<cspace=%.3fem>", tracking / 1000)
        close = "</cspace>" .. close
    end
    local color = SkinColor(h.color)
    if color then
        open = open .. string.format("<color=%s>", color)
        close = "</color>" .. close
    end
    if h.caps == "smallcaps" then
        open = open .. "<smallcaps>"
        close = "</smallcaps>" .. close
    end
    if type(h.font) == "string" and h.font ~= "" and FontAvailable(h.font) then
        open = string.format("<font=\"%s\">", h.font) .. open
        close = close .. "</font>"
    end
    return open, close
end

--Open/close pair for link labels, per the link skin (color + underline).
function Seamless.LinkTags(link)
    link = link or {}
    local color = SkinColor(link.color) or "#6fa8dc"
    local open = string.format("<color=%s>", color)
    local close = "</color>"
    if link.underline ~= false then
        open = open .. "<u>"
        close = "</u>" .. close
    end
    return open, close
end

--Open/close pair for a style class's `text` block (::: blocks). Mirrors
--SkinClassTextMarkup, but as a pair around a source RANGE rather than
--wrapping a copied string. allcaps is omitted for the same reason
--HeadingTags omits it: a display decoration must never rewrite the text.
function Seamless.ClassTags(t)
    t = t or {}
    local open, close = "", ""
    if t.size and t.size ~= 100 then
        open = open .. string.format("<size=%d%%>", t.size)
        close = "</size>" .. close
    end
    if t.weight == "bold" or t.weight == "black" then
        open = open .. "<b>"
        close = "</b>" .. close
    end
    if t.italic == true then
        open = open .. "<i>"
        close = "</i>" .. close
    end
    if t.underline == true then
        open = open .. "<u>"
        close = "</u>" .. close
    end
    if t.strike == true then
        open = open .. "<s>"
        close = "</s>" .. close
    end
    local tracking = t.tracking or 0
    if tracking ~= 0 then
        open = open .. string.format("<cspace=%.3fem>", tracking / 1000)
        close = "</cspace>" .. close
    end
    if t.mark == true then
        open = open .. ThemeEngine.ResolveTokens("<mark=@fg>")
        close = "</mark>" .. close
    end
    local color = SkinColor(t.color)
    if color then
        open = open .. string.format("<color=%s>", color)
        close = "</color>" .. close
    end
    if t.caps == "smallcaps" then
        open = open .. "<smallcaps>"
        close = "</smallcaps>" .. close
    end
    return open, close
end

--Parse the run of justification markers (:< :> :<> :><) at the start of a
--line. Mirrors the tokenizer's alternation order (<>|><|<|>) and its per-line
--semantics: each marker overwrites the previous, so the LAST one wins.
--Returns the winning alignment ("left"/"right"/"center", nil when the line
--has no leading marker) and the 1-based offset of the first content char.
--Mid-line markers are NOT handled here (they stay visible raw text in the
--seamless editor; the display renderer splits such lines into side-by-side
--labels, which a single TMP line cannot reproduce).
function Seamless.ParseLeadingJustification(line)
    local justification = nil
    local restStart = 1
    while true do
        local m = line:match("^:<>", restStart) or line:match("^:><", restStart)
            or line:match("^:<", restStart) or line:match("^:>", restStart)
        if m == nil then
            break
        end
        if m == ":<" then
            justification = "left"
        elseif m == ":>" then
            justification = "right"
        else
            justification = "center"
        end
        restStart = restStart + #m
    end
    return justification, restStart
end

--Compile the source into a decoration list for the display transform, plus a
--meta table for islands (islandMeta[id] = { text = tagText }) so the island
--widget layer can resolve annotations and fire refreshTag like the display
--renderer does. Line pass: headings, bullets, blockquotes. Inline pass: bold,
--italics, strikethrough, [label](target) links. Island pass: block-level
--rich tags (tag alone on its line), with candidate ids matching
--RenderMarkdownTokens' annotation keys (tagsSeen dedup over all tag tokens in
--document order). Tables island as an editable grid; power rolls island as
--the display renderer's styled block with click-to-caret. Styleblocks /
--collapse regions stay raw text (they reveal and edit as source).
function Seamless.CompileDecorations(doc, text)
    text = (text or ""):gsub("\v", "\n") --length-preserving; byte offsets stable.
    local decs = {}
    local islandMeta = {}
    if text == "" then
        return decs, islandMeta
    end

    local resolvedSkin = nil
    local resolvedClasses = nil
    pcall(function()
        local sheet = doc:GetResolvedStylesheet()
        resolvedSkin = sheet ~= nil and sheet.base or nil
        resolvedClasses = sheet ~= nil and sheet.classes or nil
    end)
    resolvedSkin = resolvedSkin or {}
    resolvedClasses = resolvedClasses or {}
    local headingSkins = resolvedSkin.headings or {}

    --Glossary hints as pure style decorations (no link regions: hover cards
    --need editor-text hit-testing the engine does not expose yet, so the
    --editor gets the visual treatment only). Setting off = no scan. washed:
    --the first occurrence of each term in the DOCUMENT underlines; the
    --display path washes per label, and per-doc is the editor's coarser
    --equivalent of that.
    --Long documents skip the hints: TMP caps the editor's main mesh at 16383
    --quads and appends underline quads after every glyph, so past the cap any
    --<u> blanks the whole editor. Non-whitespace source chars bound the glyph
    --count from above; the margin leaves room for the document's own underlines.
    local _, glyphBound = text:gsub("%S", "")
    local glossaryIndex = nil
    if g_glossaryHintsSetting:Get() ~= "off" and glyphBound <= SEAMLESS_GLOSSARY_MAX_GLYPHS then
        local idx = GetGlossaryIndex()
        if next(idx) ~= nil then
            glossaryIndex = idx
        end
    end
    local glossaryWashed = {}
    local glossaryUnderlineOpen = g_glossaryHintsSetting:Get() == "bold" and "<u>"
        or ThemeEngine.ResolveTokens("<u color=@accent>")


    local group = 0
    local function G()
        group = group + 1
        return group
    end

    --1-based absolute byte offset of each line's first byte.
    local lines = string.split_allow_duplicates(text, "\n")
    local lineOffsets = {}
    local off = 1
    for i = 1, #lines do
        lineOffsets[i] = off
        off = off + #lines[i] + 1
    end

    --lines claimed by multi-line block tokens (power rolls, style blocks,
    --collapse wrappers); left raw so they edit as plain source.
    local blockLines = {}
    --lines consumed by islands; skipped entirely by the line/inline passes.
    local islandLines = {}
    --contiguous line ranges of markdown tables (row / rollable_table
    --tokens); each becomes a table island (an editable grid widget) below.
    local tableRanges = {}
    --power_roll tokens in document order; each becomes a power-roll island
    --(the display renderer's styled block, click-to-caret) below.
    local powerRollTokens = {}
    --::: style blocks (fence line range + class) and collapse-node title
    --lines; both are decorated after the island passes.
    local styleblockRanges = {}
    local collapseTitles = {}

    --island + block passes run off the journal's own tokenizer so structure
    --matches the display renderer exactly.
    local tokens = nil
    pcall(function()
        tokens = BreakdownRichTags(text, nil, { player = false, trackPositions = true })
    end)

    local tagsSeen = {}
    for _, token in ipairs(tokens or {}) do
        if token.type == "tag" then
            local tname, suffix = token.text:match("^(.-):(.*)$")
            if suffix == nil then
                tname = token.text
            end
            local richTagInfo = MarkdownDocument.RichTagRegistry[string.lower(tname or "")]
            if richTagInfo ~= nil then
                local candidate = token.text
                local index = 1
                while tagsSeen[candidate] do
                    candidate = token.text .. '-' .. index
                    index = index + 1
                end
                tagsSeen[candidate] = true

                local li = token.srcLine
                local line = li ~= nil and lines[li] or nil
                if line ~= nil and not islandLines[li] then
                    --block-level tag: the tag alone on its line, optionally
                    --preceded by justification markers (:<>[[scene:image]]
                    --centers the widget). The island range covers the whole
                    --line, so the markers never display; the alignment rides
                    --the refreshTag token stub like the display renderer's
                    --token.justification.
                    local justification, restStart = Seamless.ParseLeadingJustification(line)
                    --only claim the line as an island if the widget layer can
                    --actually build a display for it: an annotation object
                    --exists (hasEdit tags; the annotations scan runs before
                    --decorations compile) or a registry pattern matches
                    --(RichSetting-style tags have hasEdit = false, never get
                    --annotations, and instantiate from the registry default
                    --instead). Otherwise leave the line as raw editable text:
                    --hiding the source behind a widgetless reservation made
                    --such tags vanish into an anonymous blank strip.
                    local canWidget = false
                    local ann = doc.annotations
                    if ann ~= nil then
                        local obj = ann[candidate]
                        if obj ~= nil and getmetatable(obj) ~= nil then
                            canWidget = true
                        end
                    end
                    if not canWidget then
                        for _, registryTag in pairs(MarkdownDocument.RichTagRegistry) do
                            if registryTag.pattern and regex.MatchGroups(token.text, registryTag.pattern) ~= nil then
                                canWidget = true
                                break
                            end
                        end
                    end
                    if canWidget and line:sub(restStart) == "[[" .. token.text .. "]]" then
                        islandLines[li] = true
                        local from = lineOffsets[li]
                        local to = from + #line - 1
                        if li < #lines then
                            to = to + 1 --the island consumes its trailing newline.
                        end
                        decs[#decs + 1] = {
                            kind = "island",
                            from = from,
                            to = to,
                            id = candidate,
                            height = 80, --refined by the widget layer once measured.
                            group = G(),
                        }
                        islandMeta[candidate] = { text = token.text, justification = justification }
                    end
                end
            end
        elseif token.srcLine ~= nil and
               (token.type == "row" or token.type == "rollable_table") then
            --tables (including rollable tables and their separator rows)
            --island as an editable grid; collect each table's contiguous
            --line range here, emitted as island decorations below. Ranges
            --merge on line adjacency, which is exactly the display
            --renderer's table-continuation rule.
            local first = token.srcLine
            local last = math.min(token.srcLineEnd or token.srcLine, #lines)
            local range = tableRanges[#tableRanges]
            if range ~= nil and first <= range.last + 1 then
                if last > range.last then
                    range.last = last
                end
            else
                tableRanges[#tableRanges + 1] = { first = first, last = last }
            end
        elseif token.srcLine ~= nil and token.type == "power_roll" then
            --power rolls island as the display renderer's styled block; a
            --click on the widget focuses the editor at the nearest source
            --position (see CreatePowerRollIslandWidget). Emitted below.
            powerRollTokens[#powerRollTokens + 1] = token
        elseif token.srcLine ~= nil and token.type == "styleblock" then
            --::: block: the fences dim and the inner content styles (its
            --class markup, plus the ordinary line/inline passes -- the
            --tokenizer consumes the whole block, so no island token can
            --ever come from inside one). The inner lines are deliberately
            --NOT claimed as raw, which is why this no longer falls into the
            --blockLines sweep below.
            styleblockRanges[#styleblockRanges + 1] = {
                first = token.srcLine,
                last = math.min(token.srcLineEnd or token.srcLine, #lines),
                className = token.className,
            }
        elseif token.srcLine ~= nil and token.type == "collapse_node" then
            --only the "+ Title" line is stamped by the tokenizer; the body
            --lines are ordinary tokens that already style. The marker
            --becomes a disclosure glyph and the title goes bold, mirroring
            --the display's arrow + bold label.
            collapseTitles[#collapseTitles + 1] = token.srcLine
            blockLines[token.srcLine] = true
        end
    end

    --emit each table as one island over its whole line range (trailing
    --newline included, per the island contract). Ids are document-order
    --("//table-N"): a leading "//" can never collide with a rich-tag
    --annotation key. If the range does not round-trip through the table
    --model parser (it always should -- the tokenizer just matched it),
    --degrade to raw editable text rather than risk a widget that cannot
    --rebuild the source it edits.
    for tindex, range in ipairs(tableRanges) do
        local from = lineOffsets[range.first]
        local to = lineOffsets[range.last] + #lines[range.last] - 1
        if range.last < #lines then
            to = to + 1
        end
        local tableText = text:sub(from, to)
        if MarkdownDocument.ParseTableIslandSource(tableText) ~= nil then
            local id = string.format("//table-%d", tindex)
            for li = range.first, range.last do
                islandLines[li] = true
            end
            decs[#decs + 1] = {
                kind = "island",
                from = from,
                to = to,
                id = id,
                --estimate close to the grid's natural height so the layout
                --jump when a table becomes an island mid-typing stays small;
                --the widget's height feedback refines it.
                height = 40 + 26 * (range.last - range.first + 1),
                group = G(),
            }
            islandMeta[id] = { kind = "table", from = from, to = to, tableText = tableText }
        else
            for li = range.first, range.last do
                blockLines[li] = true
            end
        end
    end

    --emit each power roll as one island over its whole line range (trailing
    --newline included, per the island contract). Ids are document-order
    --("//powerroll-N" -- the same collision-proof namespace as table ids).
    --The widget renders the display block read-only and never edits the
    --source, so no round-trip check is needed; the meta carries the token
    --(name/attr/tiers/preset) for refreshPowerRoll plus the source text for
    --the click-to-caret mapping.
    for pindex, token in ipairs(powerRollTokens) do
        local first = token.srcLine
        local last = math.min(token.srcLineEnd or token.srcLine, #lines)
        local from = lineOffsets[first]
        local to = lineOffsets[last] + #lines[last] - 1
        if last < #lines then
            to = to + 1
        end
        local id = string.format("//powerroll-%d", pindex)
        for li = first, last do
            islandLines[li] = true
        end
        local tierCount = 3
        pcall(function() tierCount = math.max(1, #(token.tiers or {})) + #(token.riders or {}) end)
        decs[#decs + 1] = {
            kind = "island",
            from = from,
            to = to,
            id = id,
            --estimate close to the block's natural height (title row + tier
            --rows) so the layout jump when it becomes an island stays small;
            --the widget's height feedback refines it.
            height = 34 + 32 * tierCount,
            group = G(),
        }
        islandMeta[id] = {
            kind = "powerroll",
            from = from,
            to = to,
            sourceText = text:sub(from, to),
            token = token,
        }
    end

    --collapse titles: dim the "+ " marker and bold the title, echoing the
    --display's expando arrow + bold label.
    --
    --This originally REPLACED the marker with a U+25BE disclosure triangle,
    --but the editor font has no glyph for it and it rendered as a tofu box
    --(seen 2026-07-20). Rather than gamble on another arrow codepoint, the
    --marker is dimmed and left in place -- the same treatment the ::: fences
    --get below, which is verified to render. Keeping the character also
    --preserves the line's visual left edge; moving the caret onto the line
    --reveals the raw "+ Title" as usual.
    for _, li in ipairs(collapseTitles) do
        local line = lines[li]
        local base = lineOffsets[li]
        --a NESTED collapse node is indented in the source (the tokenizer
        --matches the de-indented line), so locate the marker rather than
        --assuming column 1.
        local indent = line:match("^([ \t]*)%+ ")
        if indent ~= nil then
            local markerAt = base + #indent
            local g = G()
            decs[#decs + 1] = { kind = "style", from = markerAt, to = markerAt + 1,
                open = string.format("<color=%s>", SEAMLESS_FENCE_DIM),
                close = "</color>", group = g }
            if #line > #indent + 2 then
                decs[#decs + 1] = { kind = "style", from = markerAt + 2,
                    to = base + #line - 1, open = "<b>", close = "</b>", group = g }
            end
        end
    end

    --::: style blocks: dim both fences (kept visible, not hidden -- the
    --class name is the only cue for WHICH class a block applies) and wrap
    --the inner lines in the class's text markup. The inner lines are
    --deliberately NOT claimed as raw, so headings, emphasis, links and
    --glossary hints style inside a block exactly as the display renders
    --them.
    local function DimLine(li, group)
        if lines[li] == nil or #lines[li] == 0 then
            return
        end
        decs[#decs + 1] = { kind = "style",
            from = lineOffsets[li], to = lineOffsets[li] + #lines[li] - 1,
            open = string.format("<color=%s>", SEAMLESS_FENCE_DIM),
            close = "</color>", group = group }
    end
    for _, range in ipairs(styleblockRanges) do
        local g = G()
        DimLine(range.first, g)
        --fences carry their own dim styling and no markdown; keep them out
        --of the line/inline passes (this pass runs before them) so a class
        --name never picks up a glossary underline or stray emphasis.
        blockLines[range.first] = true
        --the closing fence exists only when the block is terminated; an
        --unterminated block runs to the last line, which is content.
        local lastInner = range.last
        if lines[range.last] ~= nil and lines[range.last]:match("^[ \t]*::: *$") ~= nil then
            lastInner = range.last - 1
            blockLines[range.last] = true
            DimLine(range.last, g)
        end
        local cls = resolvedClasses[range.className]
        if type(cls) == "table" and cls.kind == "block" and cls.text ~= nil
           and lastInner >= range.first + 1 then
            local open, close = Seamless.ClassTags(cls.text)
            if open ~= "" then
                local from = lineOffsets[range.first + 1]
                local to = lineOffsets[lastInner] + #lines[lastInner] - 1
                if to >= from then
                    decs[#decs + 1] = { kind = "style", from = from, to = to,
                        open = open, close = close, group = G() }
                end
            end
        end
    end

    for li = 1, #lines do
        if not islandLines[li] and not blockLines[li] then
            local line = lines[li]
            local base = lineOffsets[li]
            local function A(i) return base + i - 1 end

            --leading justification markers (:< :> :<> :><): hide the marker
            --run and align the line's content with a TMP <align> pair. TMP
            --alignment is per visual line and the value stamped at a line's
            --LAST character wins, so the </align> right before the newline
            --still leaves the whole line aligned -- including while the line
            --is revealed (styles stay active during reveal, so the raw
            --':<>## Heading' source edits as a centered line).
            local justification, restStart = Seamless.ParseLeadingJustification(line)
            local rest = restStart > 1 and line:sub(restStart) or line
            if justification ~= nil then
                local g = G()
                decs[#decs + 1] = { kind = "hide", from = A(1), to = A(restStart - 1), group = g }
                if #line >= restStart then
                    decs[#decs + 1] = { kind = "style", from = A(restStart), to = A(#line),
                        open = string.format("<align=%s>", justification), close = "</align>", group = g }
                end
            end

            --headings: hide the '#+ ' prefix, style the rest per the skin.
            --Level 6 renders as body text (matches ApplySkinToText), so 1..5.
            --Matched after any justification marker: the tokenizer consumes
            --the marker before ApplySkinToText sees the line, so
            --':<>## Heading' is a centered heading in the display renderer.
            local hashes = rest:match("^(#+) ")
            if hashes ~= nil and #hashes >= 1 and #hashes <= 5 then
                local g = G()
                local level = #hashes
                decs[#decs + 1] = { kind = "hide", from = A(restStart), to = A(restStart + level), group = g }
                if #rest > level + 1 then
                    local open, close = Seamless.HeadingTags(headingSkins[level])
                    if open ~= "" then
                        decs[#decs + 1] = { kind = "style", from = A(restStart + level + 1), to = A(#line), open = open, close = close, group = g }
                    end
                end
            elseif rest:match("^([%-%*]) ") then
                --unordered bullet: swap the marker for the skin glyph.
                local g = G()
                local bullet = resolvedSkin.bullet or {}
                local glyph = bullet.glyph
                if glyph == nil or glyph == false or glyph == "" then glyph = "\u{2022}" end
                local markerColor = SkinColor(bullet.color)
                if markerColor ~= nil then
                    glyph = string.format("<color=%s>%s</color>", markerColor, glyph)
                end
                decs[#decs + 1] = { kind = "replace", from = A(restStart), to = A(restStart), text = glyph, group = g }
            elseif justification == nil and line:match("^> ") then
                --blockquote: hide the marker, style the text per the quote skin.
                --The rendered bar/inset frame cannot be replicated in-line, so
                --when the skin gives quotes no look of their own, fall back to
                --italic + muted so quotes stay visually distinct while editing.
                --Gated on no justification marker: the tokenizer's blockquote
                --match runs against the RAW line, so ':<>> text' is centered
                --literal '> text' in the display renderer, not a quote.
                local g = G()
                decs[#decs + 1] = { kind = "hide", from = A(1), to = A(2), group = g }
                if #line > 2 then
                    local quote = resolvedSkin.quote or {}
                    local open, close = "", ""
                    local qcolor = SkinColor(quote.color) or "#c8c8c8dd"
                    open = open .. string.format("<color=%s>", qcolor)
                    close = "</color>" .. close
                    if quote.italic ~= false or SkinColor(quote.color) == nil then
                        open = open .. "<i>"
                        close = "</i>" .. close
                    end
                    decs[#decs + 1] = { kind = "style", from = A(3), to = A(#line), open = open, close = close, group = g }
                end
            end

            --inline pass. The scratch line is progressively blanked (with \1
            --filler, same length) so later scans cannot see consumed syntax:
            --rich [[..]] tags first (never inline-styled), then bold before
            --italic (shared asterisks), then links.
            --Backslash escapes go before all of them: the backslash hides (the
            --renderer drops it too) and the pair is blanked, so "\*" can never
            --open an emphasis run. "\\" is a pair as well.
            local scratch = line
            if string.find(line, "\\", 1, true) ~= nil then
                local escFrom = 1
                while true do
                    local s = line:find("\\%p", escFrom)
                    if s == nil then break end
                    decs[#decs + 1] = { kind = "hide", from = A(s), to = A(s), group = G() }
                    escFrom = s + 2
                end
                scratch = line:gsub("\\%p", "\1\1")
            end
            scratch = scratch:gsub("%[%[.-%]%]", function(m) return string.rep("\1", #m) end)

            --inner text ranges of each emphasis run, consumed by the glossary
            --pass below: blanking consumes them from scratch, but the display
            --path hints inside emphasis, so the editor must too.
            local emphasisInners = {}

            --bold: **...**
            local searchFrom = 1
            while true do
                local s, e = scratch:find("%*%*..-%*%*", searchFrom)
                if s == nil then break end
                local g = G()
                decs[#decs + 1] = { kind = "hide", from = A(s), to = A(s + 1), group = g }
                if e - 2 >= s + 2 then
                    decs[#decs + 1] = { kind = "style", from = A(s + 2), to = A(e - 2), open = "<b>", close = "</b>", group = g }
                    emphasisInners[#emphasisInners + 1] = { s + 2, e - 2 }
                end
                decs[#decs + 1] = { kind = "hide", from = A(e - 1), to = A(e), group = g }
                scratch = scratch:sub(1, s - 1) .. string.rep("\1", e - s + 1) .. scratch:sub(e + 1)
                searchFrom = e + 1
            end

            --strikethrough: ~~...~~
            searchFrom = 1
            while true do
                local s, e = scratch:find("~~..-~~", searchFrom)
                if s == nil then break end
                local g = G()
                decs[#decs + 1] = { kind = "hide", from = A(s), to = A(s + 1), group = g }
                if e - 2 >= s + 2 then
                    decs[#decs + 1] = { kind = "style", from = A(s + 2), to = A(e - 2), open = "<s>", close = "</s>", group = g }
                    emphasisInners[#emphasisInners + 1] = { s + 2, e - 2 }
                end
                decs[#decs + 1] = { kind = "hide", from = A(e - 1), to = A(e), group = g }
                scratch = scratch:sub(1, s - 1) .. string.rep("\1", e - s + 1) .. scratch:sub(e + 1)
                searchFrom = e + 1
            end

            --italic: *...* (bold already blanked)
            searchFrom = 1
            while true do
                local s, e = scratch:find("%*[^%*\1]-%*", searchFrom)
                if s == nil then break end
                if e <= s + 1 then
                    searchFrom = e + 1
                else
                    local g = G()
                    decs[#decs + 1] = { kind = "hide", from = A(s), to = A(s), group = g }
                    decs[#decs + 1] = { kind = "style", from = A(s + 1), to = A(e - 1), open = "<i>", close = "</i>", group = g }
                    decs[#decs + 1] = { kind = "hide", from = A(e), to = A(e), group = g }
                    emphasisInners[#emphasisInners + 1] = { s + 1, e - 1 }
                    scratch = scratch:sub(1, s - 1) .. string.rep("\1", e - s + 1) .. scratch:sub(e + 1)
                    searchFrom = e + 1
                end
            end

            --links: [label](target) -- hide '[' + '](target)', style the label.
            --Image syntax (![alt](src)) is left raw.
            local linkOpen, linkClose = Seamless.LinkTags(resolvedSkin.link)
            searchFrom = 1
            while true do
                local s, e, label = scratch:find("%[([^%[%]\1]-)%]%([^%(%)\1]-%)", searchFrom)
                if s == nil then break end
                if s > 1 and scratch:sub(s - 1, s - 1) == "!" then
                    searchFrom = e + 1
                elseif #label == 0 then
                    searchFrom = e + 1
                else
                    local g = G()
                    decs[#decs + 1] = { kind = "hide", from = A(s), to = A(s), group = g }
                    decs[#decs + 1] = { kind = "style", from = A(s + 1), to = A(s + #label), open = linkOpen, close = linkClose, group = g }
                    decs[#decs + 1] = { kind = "hide", from = A(s + #label + 1), to = A(e), group = g }
                    scratch = scratch:sub(1, s - 1) .. string.rep("\1", e - s + 1) .. scratch:sub(e + 1)
                    searchFrom = e + 1
                end
            end

            --shorthand links: [Label] (expanded to a link at render time).
            --Style the label like a link; the brackets stay visible so a bare
            --[Label] remains distinguishable from plain text while editing.
            --Checkbox forms ([x], [ ]) are skipped.
            searchFrom = 1
            while true do
                local s, e, label = scratch:find("%[([^%[%]\1]-)%]", searchFrom)
                if s == nil then break end
                if #label > 0 and not label:match("^[xX ]$") then
                    local g = G()
                    decs[#decs + 1] = { kind = "style", from = A(s + 1), to = A(s + #label), open = linkOpen, close = linkClose, group = g }
                end
                searchFrom = e + 1
            end

            --glossary pass: underline the first document occurrence of each
            --glossary term, as style decorations. Scans the leftover plain
            --prose (scratch: consumed constructs are \1-blanked, which also
            --breaks word adjacency across construct boundaries, exactly like
            --the display path's per-segment scan) plus each emphasis run's
            --inner text (the display path hints inside emphasis). Shorthand
            --[Label] links are blanked from the scan copy first - link
            --labels never hint, matching the display pass. Heading lines are
            --skipped exactly like the display path.
            if glossaryIndex ~= nil and rest:match("^#+ ") == nil then
                local function EmitGlossary(segText, segStart)
                    local matches = GlossaryMatchRanges(segText, glossaryIndex, glossaryWashed)
                    for _, m in ipairs(matches) do
                        if m.underline then
                            local g = G()
                            local mFrom = segStart + m.from - 1
                            decs[#decs + 1] = { kind = "style", from = A(mFrom), to = A(segStart + m.to - 1),
                                open = glossaryUnderlineOpen, close = "</u>", group = g }
                        end
                    end
                end
                local gscratch = scratch:gsub("%[[^%[%]\1]*%]", function(m) return string.rep("\1", #m) end)
                EmitGlossary(gscratch, 1)
                for _, inner in ipairs(emphasisInners) do
                    EmitGlossary(line:sub(inner[1], inner[2]), inner[1])
                end
            end
        end
    end

    return decs, islandMeta
end

--Find the markdown link construct under a source byte position and return
--the link target it navigates to, or nil when the position is not on a
--link. pos is a 0-based byte caret offset (bytes before the cursor, the
--space caretPosition and the 'linkclick' event use); a construct spanning
--line bytes [s..e] (1-based) matches caret offsets s-1 .. e inclusive.
--Recognized forms, in the display tokenizer's precedence order: page
--embeds ([:Document Name] -> the trimmed name), full links
--([label](target) -> the target), and the [Label] shorthand (-> the
--label). Rich [[..]] tags are widgets, not links, and are blanked first
--exactly like the decoration compiler; checkbox forms ([x], [ ]) and
--image syntax (![alt](url)) are not links.
function Seamless.LinkAtPosition(text, pos)
    text = text or ""
    if pos == nil or pos < 0 or pos > #text then
        return nil
    end

    --the line containing the position; link constructs never span lines.
    local lineStart = pos + 1
    while lineStart > 1 and text:byte(lineStart - 1) ~= 10 do
        lineStart = lineStart - 1
    end
    local lineEnd = string.find(text, "\n", lineStart, true)
    lineEnd = (lineEnd or #text + 1) - 1
    local line = text:sub(lineStart, lineEnd)

    --caret offset within the line, 0-based (bytes of the line before it).
    local rel = pos - (lineStart - 1)

    --escaped brackets (\[) are text, never links.
    local scratch = line:gsub("\\%p", "\1\1")
    scratch = scratch:gsub("%[%[.-%]%]", function(m) return string.rep("\1", #m) end)

    --page embeds: [:Document Name]
    local searchFrom = 1
    while true do
        local s, e, target = scratch:find("%[:([^%[%]\1]+)%]", searchFrom)
        if s == nil then break end
        if rel >= s - 1 and rel <= e then
            return trim(target)
        end
        scratch = scratch:sub(1, s - 1) .. string.rep("\1", e - s + 1) .. scratch:sub(e + 1)
        searchFrom = e + 1
    end

    --full links: [label](target). Images are blanked (not skipped) so their
    --[alt] part cannot read as a shorthand link below.
    searchFrom = 1
    while true do
        local s, e, target = scratch:find("%[[^%[%]\1]-%]%(([^%(%)\1]-)%)", searchFrom)
        if s == nil then break end
        local isImage = s > 1 and scratch:sub(s - 1, s - 1) == "!"
        if not isImage and rel >= s - 1 and rel <= e and #target > 0 then
            return trim(target)
        end
        scratch = scratch:sub(1, s - 1) .. string.rep("\1", e - s + 1) .. scratch:sub(e + 1)
        searchFrom = e + 1
    end

    --shorthand links: [Label] navigates to Label.
    searchFrom = 1
    while true do
        local s, e, label = scratch:find("%[([^%[%]\1]-)%]", searchFrom)
        if s == nil then break end
        if #label > 0 and not label:match("^[xX ]$") and rel >= s - 1 and rel <= e then
            return trim(label)
        end
        searchFrom = e + 1
    end

    return nil
end

--Test hooks.
MarkdownDocument.__SeamlessCompileDecorations = Seamless.CompileDecorations
MarkdownDocument.__SeamlessLinkAtPosition = Seamless.LinkAtPosition

--=============================================================================
-- Table islands: the seamless editor renders each markdown table as an
-- editable grid widget (see Seamless.CompileDecorations, which islands the
-- table's source lines). The model below round-trips the island's source
-- text; every edit serializes the model and splices it back over the
-- island's byte range through the editor's undoable text property. The
-- caret-reveal escape hatch (arrowing into the table, or the grid's "</>"
-- button) still edits the raw source.
--=============================================================================

--Parse the source text of one markdown table (an island's byte range) into
--an editable model. Returns nil when any line fails to parse; the compiler
--then leaves the range as raw editable text.
--model = {
--  rollable = { name, dice, raw } or nil    -- "|Name: 2d6" header line
--  rows = { { cells = {string,...}, trailingPipe = bool }, ... }
--  separator = { raw, alignments } or nil   -- GitHub-style |---|:---:| row;
--                                           -- alignments dense per column:
--                                           -- "left"/"center"/"right"/false
--  cols = number                            -- max cell count across rows
--  trailingNewline = bool                   -- island included a final \n
--}
function MarkdownDocument.ParseTableIslandSource(srcText)
    local text = srcText or ""
    local trailingNewline = string.ends_with(text, "\n")
    if trailingNewline then
        text = text:sub(1, -2)
    end
    if text == "" then
        return nil
    end

    local model = { rows = {}, trailingNewline = trailingNewline }
    local lines = string.split_allow_duplicates(text, "\n")
    for i, line in ipairs(lines) do
        local handled = false
        if i == 1 then
            --rollable-table header; mirrors the tokenizer's pattern.
            local name, dice = line:match("^|([^:|]+): *(%d+d%d+) *$")
            if name ~= nil then
                model.rollable = { name = name, dice = dice, raw = line }
                handled = true
            end
        end
        if not handled then
            local inner = line:match("^|(.*)| *$")
            local trailingPipe = true
            if inner == nil then
                --rollable tables accept rows without the trailing pipe.
                inner = line:match("^|(.*)$")
                trailingPipe = false
            end
            if inner == nil then
                return nil
            end
            local cells = string.split_with_square_brackets(inner, "|")

            --GitHub-style separator, in its GFM position only (directly
            --under the first row); mirrors the tokenizer's rule.
            local isSep = false
            if #model.rows == 1 and model.separator == nil and #cells > 0 then
                isSep = true
                for _, cell in ipairs(cells) do
                    if string.match(trim(cell), "^:?%-+:?$") == nil then
                        isSep = false
                        break
                    end
                end
            end

            if isSep then
                local alignments = {}
                for ci, cell in ipairs(cells) do
                    local c = trim(cell)
                    local leading = string.starts_with(c, ":")
                    local trailingColon = string.ends_with(c, ":")
                    if leading and trailingColon then
                        alignments[ci] = "center"
                    elseif trailingColon then
                        alignments[ci] = "right"
                    elseif leading then
                        alignments[ci] = "left"
                    else
                        alignments[ci] = false
                    end
                end
                model.separator = { raw = line, alignments = alignments }
            else
                model.rows[#model.rows + 1] = { cells = cells, trailingPipe = trailingPipe }
            end
        end
    end

    if #model.rows == 0 then
        return nil
    end

    local cols = 1
    for _, row in ipairs(model.rows) do
        if #row.cells > cols then
            cols = #row.cells
        end
    end
    model.cols = cols
    return model
end

--Serialize a table model back to markdown source. Content-preserving: rows
--emit their cells verbatim (trailing-pipe style preserved); the rollable
--header and separator re-emit their raw line unless an edit regenerated it.
function MarkdownDocument.SerializeTableIsland(model)
    local out = {}
    if model.rollable ~= nil then
        out[#out + 1] = model.rollable.raw
    end
    for ri, row in ipairs(model.rows) do
        local line = "|" .. table.concat(row.cells, "|")
        if row.trailingPipe then
            line = line .. "|"
        end
        out[#out + 1] = line
        if ri == 1 and model.separator ~= nil then
            out[#out + 1] = model.separator.raw
        end
    end
    local s = table.concat(out, "\n")
    if model.trailingNewline then
        s = s .. "\n"
    end
    return s
end

--Shapes of the model ParseTableIslandSource returns (see its comment).
---@class MarkdownTableIslandRow
---@field cells string[]
---@field trailingPipe boolean

---@class MarkdownTableIslandModel
---@field rollable? {name: string, dice: string, raw: string}
---@field rows MarkdownTableIslandRow[]
---@field separator? {raw: string, alignments: (string|false)[]}
---@field cols integer
---@field trailingNewline boolean

--islandMeta entry for a power-roll island (built in the island compiler).
---@class MarkdownPowerRollIslandMeta
---@field kind string
---@field from integer
---@field to integer
---@field sourceText string
---@field token MarkdownPowerRollToken

--Build a separator row line from a dense alignments list.
function MarkdownDocument.TableIslandSeparatorRaw(alignments, cols)
    local parts = {}
    for ci = 1, cols do
        local a = alignments ~= nil and alignments[ci] or false
        if a == "center" then
            parts[#parts + 1] = ":---:"
        elseif a == "right" then
            parts[#parts + 1] = "---:"
        elseif a == "left" then
            parts[#parts + 1] = ":---"
        else
            parts[#parts + 1] = "---"
        end
    end
    return "|" .. table.concat(parts, "|") .. "|"
end

--Strip characters a cell cannot hold: newlines (a row is one source line)
--and unbracketed pipes (they would change the column count; pipes inside
--square brackets -- rich tags, link labels -- survive the row split).
function MarkdownDocument.SanitizeTableCell(textValue)
    local s = (textValue or ""):gsub("[\r\n\v]", " ")
    local out = {}
    local depth = 0
    for i = 1, #s do
        local c = s:sub(i, i)
        if c == "[" then
            depth = depth + 1
        elseif c == "]" then
            depth = depth - 1
        end
        if c ~= "|" or depth > 0 then
            out[#out + 1] = c
        end
    end
    return table.concat(out)
end

--The editable grid widget shown in place of a table island.
--opts:
--  CommitTableEdit(meta, newTableText) -> updated meta or nil: splice the
--    regenerated table over the island's byte range (host-owned).
--  EditSource(meta): put the editor caret on the table's first line so the
--    island opens as raw source (the escape hatch).
local function CreateTableIslandWidget(opts)
    local m_meta = nil
    ---@type MarkdownTableIslandModel?
    local m_model = nil
    local m_editing = nil        --{row, col} while a cell input has focus
    local m_pendingRefresh = nil --meta that arrived while a cell was edited
    local m_cellPanels = {}      --[row][col] = cell panel
    local m_headerSkin = nil     --skin blocks.table.header when the model has a separator
    ---@type number[]?
    local m_colWidths = nil      --px per column in compact mode; nil = stretch (separator)
    local resultPanel
    local Rebuild

    local COLOR_TEXT      = "#e4ddd0"
    local COLOR_DIM       = "#a09a8c"
    local COLOR_BORDER    = "#ffffff26"
    local COLOR_BORDER_HI = "#ffffff59"
    local COLOR_HEADER_BG = "#ffffff14"
    local COLOR_ROW_A     = "#00000055"
    local COLOR_ROW_B     = "#00000033"

    local GUTTER = 20    --row-handle gutter width
    local RIGHT_PAD = 44 --right strip: add-column plus edit-source
    local HANDLE_H = 16

    local function ColCount()
        if m_model == nil then
            return 1
        end
        return m_model.cols
    end

    local function RecomputeCols()
        --callers (the Op* functions) have already checked m_model.
        ---@cast m_model -nil
        local cols = 1
        for _, row in ipairs(m_model.rows) do
            if #row.cells > cols then
                cols = #row.cells
            end
        end
        m_model.cols = cols
    end

    local function CellValue(r, c)
        local row = m_model ~= nil and m_model.rows[r] or nil
        if row == nil then
            return ""
        end
        return row.cells[c] or ""
    end

    local function SetCellValue(r, c, value)
        --only called by EndCellEdit during a cell edit: BeginCellEdit checked
        --m_model, and refreshTable defers model swaps while a cell is edited.
        ---@cast m_model -nil
        local row = m_model.rows[r]
        if row == nil then
            return false
        end
        for ci = #row.cells + 1, c do
            row.cells[ci] = ""
        end
        if row.cells[c] == value then
            return false
        end
        row.cells[c] = value
        return true
    end

    local function Commit()
        if m_meta == nil or m_model == nil then
            return
        end
        local newText = MarkdownDocument.SerializeTableIsland(m_model)
        local updated = opts.CommitTableEdit(m_meta, newText)
        if updated ~= nil then
            m_meta = updated
        end
    end

    local function AlignmentFor(c)
        if m_model ~= nil and m_model.separator ~= nil then
            local a = m_model.separator.alignments[c]
            if a ~= false then
                return a
            end
        end
        return nil
    end

    local function RegenerateSeparator()
        --callers (the Op* functions) have already checked m_model.
        ---@cast m_model -nil
        for ci = 1, ColCount() do
            if m_model.separator.alignments[ci] == nil then
                m_model.separator.alignments[ci] = false
            end
        end
        m_model.separator.raw = MarkdownDocument.TableIslandSeparatorRaw(m_model.separator.alignments, ColCount())
    end

    --structural operations: mutate the model, commit once, rebuild the grid.
    --Each bails when there is no model (a context menu outliving a rebuild).
    local function BlankRow()
        local cells = {}
        for ci = 1, ColCount() do
            cells[ci] = ""
        end
        return { cells = cells, trailingPipe = true }
    end

    local function OpInsertRow(at)
        if m_model == nil then
            return
        end
        table.insert(m_model.rows, at, BlankRow())
        Commit()
        Rebuild()
    end

    local function OpDeleteRow(at)
        if m_model == nil or #m_model.rows <= 1 then
            return
        end
        table.remove(m_model.rows, at)
        RecomputeCols()
        Commit()
        Rebuild()
    end

    local function OpMoveRow(at, delta)
        local target = at + delta
        if m_model == nil or target < 1 or target > #m_model.rows then
            return
        end
        local row = table.remove(m_model.rows, at)
        table.insert(m_model.rows, target, row)
        Commit()
        Rebuild()
    end

    local function OpInsertColumn(at)
        if m_model == nil then
            return
        end
        for _, row in ipairs(m_model.rows) do
            for ci = #row.cells + 1, at - 1 do
                row.cells[ci] = ""
            end
            table.insert(row.cells, at, "")
        end
        RecomputeCols()
        if m_model.separator ~= nil then
            table.insert(m_model.separator.alignments, at, false)
            RegenerateSeparator()
        end
        Commit()
        Rebuild()
    end

    local function OpDeleteColumn(at)
        if m_model == nil or ColCount() <= 1 then
            return
        end
        for _, row in ipairs(m_model.rows) do
            if #row.cells >= at then
                table.remove(row.cells, at)
            end
        end
        RecomputeCols()
        if m_model.separator ~= nil then
            if #m_model.separator.alignments >= at then
                table.remove(m_model.separator.alignments, at)
            end
            RegenerateSeparator()
        end
        Commit()
        Rebuild()
    end

    local function OpMoveColumn(at, delta)
        local target = at + delta
        if m_model == nil or target < 1 or target > ColCount() then
            return
        end
        for _, row in ipairs(m_model.rows) do
            for ci = #row.cells + 1, math.max(at, target) do
                row.cells[ci] = ""
            end
            row.cells[at], row.cells[target] = row.cells[target], row.cells[at]
        end
        if m_model.separator ~= nil then
            local a = m_model.separator.alignments
            a[at], a[target] = a[target], a[at]
            RegenerateSeparator()
        end
        Commit()
        Rebuild()
    end

    local function OpSetAlignment(at, align)
        if m_model == nil then
            return
        end
        if m_model.separator == nil then
            m_model.separator = { raw = "", alignments = {} }
        end
        m_model.separator.alignments[at] = align or false
        RegenerateSeparator()
        Commit()
        Rebuild()
    end

    local function OpDeleteTable()
        if m_meta ~= nil then
            opts.CommitTableEdit(m_meta, "")
        end
    end

    local function CellLabelText(r, c)
        local v = CellValue(r, c)
        if v == "" then
            return " "
        end
        return v
    end

    --Compact mode (no separator): estimate per-column pixel widths from
    --content length, so the grid sizes to its content like the display's
    --compact tables. Stretch mode (separator declared): nil -> percent
    --slots, matching the display's fixed-width aligned tables.
    local function ComputeColumnWidths()
        --only called by Rebuild, after its m_model nil check.
        ---@cast m_model -nil
        if m_model.separator ~= nil then
            return nil
        end
        local widths = {}
        for c = 1, ColCount() do
            local maxLen = 0
            for _, row in ipairs(m_model.rows) do
                local t = row.cells[c] or ""
                if #t > maxLen then
                    maxLen = #t
                end
            end
            widths[c] = math.max(80, math.min(320, 22 + maxLen * 8))
        end
        return widths
    end

    local function CellWidth(c)
        if m_colWidths ~= nil then
            return m_colWidths[c]
        end
        return string.format("%.2f%%", 100 / ColCount())
    end

    local function CellsContainerWidth()
        if m_colWidths ~= nil then
            return "auto"
        end
        return string.format("100%%-%d", GUTTER + RIGHT_PAD)
    end

    --Row/strip panels: full width in stretch mode; shrink-to-content and
    --left-pack in compact mode -- a "100%" horizontal-flow panel distributes
    --its auto-width children across the leftover space, which scattered the
    --hover handles away from a compact table.
    local function RowPanelWidth()
        if m_colWidths ~= nil then
            return "auto"
        end
        return "100%"
    end

    local function TotalCellsWidth()
        --only called by BuildAddRowStrip when m_colWidths ~= nil.
        ---@cast m_colWidths -nil
        local total = 0
        for c = 1, ColCount() do
            total = total + (m_colWidths[c] or 80)
        end
        return total
    end

    --commit=false restores the label without touching the model (escape).
    --skipUpload defers the source splice to the caller (tab batching).
    --Returns true when the model changed.
    local function EndCellEdit(commit, skipUpload)
        local editing = m_editing
        if editing == nil then
            return false
        end
        m_editing = nil
        local cellPanel = (m_cellPanels[editing.row] or {})[editing.col]
        local changed = false
        if cellPanel ~= nil and cellPanel.valid then
            local input = cellPanel.data.input
            local label = cellPanel.data.label
            if commit then
                local value = MarkdownDocument.SanitizeTableCell(input.text or "")
                changed = SetCellValue(editing.row, editing.col, value)
            end
            input:SetClass("collapsed", true)
            label:SetClass("collapsed", false)
            label.text = CellLabelText(editing.row, editing.col)
        end
        if changed and not skipUpload then
            Commit()
        end
        if m_pendingRefresh ~= nil and m_editing == nil then
            local meta = m_pendingRefresh
            m_pendingRefresh = nil
            m_meta = meta
            m_model = MarkdownDocument.ParseTableIslandSource(meta.tableText)
            Rebuild()
        end
        return changed
    end

    local function BeginCellEdit(r, c)
        if m_model == nil or m_model.rows[r] == nil then
            return
        end
        if m_editing ~= nil then
            if m_editing.row == r and m_editing.col == c then
                return
            end
            EndCellEdit(true)
        end
        local cellPanel = (m_cellPanels[r] or {})[c]
        if cellPanel == nil or not cellPanel.valid then
            return
        end
        m_editing = { row = r, col = c }
        local input = cellPanel.data.input
        local label = cellPanel.data.label
        label:SetClass("collapsed", true)
        input:SetClass("collapsed", false)
        input.text = CellValue(r, c)
        input.hasInputFocus = true
    end

    local function TabAdvance(element, shift)
        local r, c = element.data.row, element.data.col
        if m_editing == nil or m_editing.row ~= r or m_editing.col ~= c then
            return
        end
        local changed = EndCellEdit(true, true)
        local nr, nc = r, c
        if shift then
            nc = c - 1
            if nc < 1 then
                nr = r - 1
                nc = ColCount()
            end
            if nr < 1 then
                if changed then
                    Commit()
                end
                return
            end
        else
            nc = c + 1
            if nc > ColCount() then
                nr = r + 1
                nc = 1
            end
            --EndCellEdit may have applied a deferred refresh whose table
            --text no longer parses, leaving no model and an empty grid.
            if m_model == nil then
                return
            end
            if nr > #m_model.rows then
                --tab off the last cell appends a fresh row (the
                --Obsidian/Notion gesture) in the same undo step.
                m_model.rows[#m_model.rows + 1] = BlankRow()
                Commit()
                Rebuild()
                BeginCellEdit(nr, 1)
                return
            end
        end
        if changed then
            Commit()
        end
        BeginCellEdit(nr, nc)
    end

    local function RowMenu(element, r)
        element.popup = gui.ContextMenu{
            entries = {
                { text = "Insert Row Above", click = function() element.popup = nil OpInsertRow(r) end },
                { text = "Insert Row Below", click = function() element.popup = nil OpInsertRow(r + 1) end },
                { text = "Move Up", click = function() element.popup = nil OpMoveRow(r, -1) end },
                { text = "Move Down", click = function() element.popup = nil OpMoveRow(r, 1) end },
                { text = "Delete Row", click = function() element.popup = nil OpDeleteRow(r) end },
                { text = "Delete Table", click = function() element.popup = nil OpDeleteTable() end },
            },
        }
    end

    local function ColumnMenu(element, c)
        element.popup = gui.ContextMenu{
            entries = {
                { text = "Insert Column Left", click = function() element.popup = nil OpInsertColumn(c) end },
                { text = "Insert Column Right", click = function() element.popup = nil OpInsertColumn(c + 1) end },
                { text = "Move Left", click = function() element.popup = nil OpMoveColumn(c, -1) end },
                { text = "Move Right", click = function() element.popup = nil OpMoveColumn(c, 1) end },
                { text = "Align Left", click = function() element.popup = nil OpSetAlignment(c, false) end },
                { text = "Align Center", click = function() element.popup = nil OpSetAlignment(c, "center") end },
                { text = "Align Right", click = function() element.popup = nil OpSetAlignment(c, "right") end },
                { text = "Delete Column", click = function() element.popup = nil OpDeleteColumn(c) end },
            },
        }
    end

    local function BuildCell(r, c)
        local isHeader = r == 1
        local align = AlignmentFor(c)
        --header text styling mirrors the display renderer: the skin's
        --blocks.table.header (bold/sizePct/color), applied only when a
        --separator row declares the header (m_headerSkin, set in Rebuild).
        --Separator-less tables get the plain legacy look here too.
        local bold = false
        local size = 14
        local color = COLOR_TEXT
        if isHeader and m_headerSkin ~= nil then
            bold = m_headerSkin.bold ~= false
            local pct = m_headerSkin.sizePct
            if type(pct) == "number" and pct > 0 then
                size = 14 * pct / 100
            end
            local headerColor = SkinColor(m_headerSkin.color)
            if headerColor ~= nil then
                color = headerColor
            end
        end
        local label = gui.Label{
            width = "100%",
            height = "auto",
            minHeight = 18,
            fontSize = size,
            bold = bold,
            color = color,
            textAlignment = (align == "center" and "top") or (align == "right" and "topright") or "topleft",
            text = CellLabelText(r, c),
        }
        local input = gui.Input{
            classes = { "collapsed" },
            width = "100%",
            height = 20,
            fontSize = 14,
            characterLimit = 1000,
            lineType = "SingleLine",
            restoreOriginalTextOnEscape = true,
            consumeTab = true,
            text = "",
            data = { row = r, col = c },
            change = function(element)
                if m_editing ~= nil and m_editing.row == r and m_editing.col == c then
                    EndCellEdit(true)
                end
            end,
            submit = function(element)
                if m_editing ~= nil and m_editing.row == r and m_editing.col == c then
                    EndCellEdit(true)
                    if m_model ~= nil and m_model.rows[r + 1] ~= nil then
                        BeginCellEdit(r + 1, c)
                    end
                end
            end,
            tab = function(element)
                local shift = false
                pcall(function()
                    local mods = dmhub.modKeys
                    shift = mods ~= nil and mods.shift == true
                end)
                TabAdvance(element, shift)
            end,
            --escape restores the original text WITHOUT firing change (the
            --restored text equals the baseline), so close the edit swap on
            --focus loss explicitly. Guarded: during tab-advance the next
            --cell already owns m_editing by the time this fires.
            defocus = function(element)
                if m_editing ~= nil and m_editing.row == r and m_editing.col == c then
                    EndCellEdit(true)
                end
            end,
            deselect = function(element)
                if m_editing ~= nil and m_editing.row == r and m_editing.col == c then
                    EndCellEdit(true)
                end
            end,
        }
        local cellPanel
        cellPanel = gui.Panel{
            classes = { "tableIslandCell" },
            flow = "vertical",
            width = CellWidth(c),
            height = "auto",
            bgimage = "panels/square.png",
            bgcolor = cond(isHeader, COLOR_HEADER_BG, cond(r % 2 == 0, COLOR_ROW_A, COLOR_ROW_B)),
            border = 1,
            borderColor = COLOR_BORDER,
            pad = 3,
            borderBox = true,
            data = { label = label, input = input },
            press = function()
                BeginCellEdit(r, c)
            end,
            label,
            input,
        }
        return cellPanel
    end

    local function HandleLabel(args)
        local base = {
            classes = { "tableIslandHandle" },
            fontSize = 12,
            color = COLOR_DIM,
            bgimage = "panels/square.png",
            bgcolor = "clear",
            textAlignment = "center",
        }
        for k, v in pairs(args) do
            base[k] = v
        end
        return gui.Label(base)
    end

    local function BuildRow(r)
        m_cellPanels[r] = {}
        local cells = {}
        for c = 1, ColCount() do
            local cellPanel = BuildCell(r, c)
            m_cellPanels[r][c] = cellPanel
            cells[#cells + 1] = cellPanel
        end

        return gui.Panel{
            flow = "horizontal",
            width = RowPanelWidth(),
            halign = "left",
            height = "auto",
            HandleLabel{
                width = GUTTER - 4,
                height = 18,
                valign = "top",
                text = "\u{2022}",
                hmargin = 2,
                press = function(element)
                    RowMenu(element, r)
                end,
            },
            gui.Panel{
                flow = "horizontal",
                width = CellsContainerWidth(),
                height = "auto",
                valign = "top",
                children = cells,
            },
        }
    end

    local function BuildTopStrip()
        local handles = {}
        for c = 1, ColCount() do
            handles[#handles + 1] = HandleLabel{
                width = CellWidth(c),
                height = HANDLE_H,
                text = "\u{2022}\u{2022}\u{2022}",
                press = function(element)
                    ColumnMenu(element, c)
                end,
            }
        end
        return gui.Panel{
            flow = "horizontal",
            width = RowPanelWidth(),
            halign = "left",
            height = HANDLE_H,
            gui.Panel{ width = GUTTER, height = 1 },
            gui.Panel{
                flow = "horizontal",
                width = CellsContainerWidth(),
                height = HANDLE_H,
                children = handles,
            },
            HandleLabel{
                width = 16,
                height = HANDLE_H,
                text = "+",
                fontSize = 14,
                press = function(element)
                    OpInsertColumn(ColCount() + 1)
                end,
            },
            HandleLabel{
                width = 26,
                height = HANDLE_H,
                text = "</>",
                fontSize = 10,
                press = function(element)
                    if m_meta ~= nil then
                        opts.EditSource(m_meta)
                    end
                end,
            },
        }
    end

    local function BuildAddRowStrip()
        --only called by Rebuild, after its m_model nil check; m_model only
        --changes right before a Rebuild, which replaces this strip.
        ---@cast m_model -nil
        local stripWidth
        if m_colWidths ~= nil then
            stripWidth = TotalCellsWidth()
        else
            stripWidth = string.format("100%%-%d", GUTTER + RIGHT_PAD)
        end
        return gui.Panel{
            flow = "horizontal",
            width = RowPanelWidth(),
            halign = "left",
            height = 14,
            gui.Panel{ width = GUTTER, height = 1 },
            HandleLabel{
                width = stripWidth,
                height = 14,
                text = "+",
                fontSize = 13,
                press = function(element)
                    OpInsertRow(#m_model.rows + 1)
                end,
            },
        }
    end

    local function BuildRollableBar()
        --only called by Rebuild, after its m_model nil check; m_model only
        --changes right before a Rebuild, which replaces this bar.
        ---@cast m_model -nil
        if m_model.rollable == nil then
            return nil
        end
        local nameInput = gui.Input{
            width = 180,
            height = 20,
            fontSize = 13,
            lineType = "SingleLine",
            restoreOriginalTextOnEscape = true,
            text = m_model.rollable.name,
            change = function(element)
                local name = trim(element.text or "")
                if name == "" or name:find(":", 1, true) ~= nil or name:find("|", 1, true) ~= nil then
                    element.text = m_model.rollable.name
                    return
                end
                if name ~= m_model.rollable.name then
                    m_model.rollable.name = name
                    m_model.rollable.raw = "|" .. name .. ": " .. m_model.rollable.dice
                    Commit()
                end
            end,
        }
        local diceInput = gui.Input{
            width = 56,
            height = 20,
            fontSize = 13,
            lineType = "SingleLine",
            restoreOriginalTextOnEscape = true,
            text = m_model.rollable.dice,
            change = function(element)
                local dice = trim(element.text or "")
                if dice:match("^%d+d%d+$") == nil then
                    element.text = m_model.rollable.dice
                    return
                end
                if dice ~= m_model.rollable.dice then
                    m_model.rollable.dice = dice
                    m_model.rollable.raw = "|" .. m_model.rollable.name .. ": " .. dice
                    Commit()
                end
            end,
        }
        return gui.Panel{
            flow = "horizontal",
            width = "auto",
            halign = "left",
            height = "auto",
            bmargin = 2,
            gui.Panel{ width = GUTTER, height = 1 },
            gui.Label{
                width = "auto",
                height = "auto",
                fontSize = 12,
                color = COLOR_DIM,
                valign = "center",
                rmargin = 4,
                text = "Rollable:",
            },
            nameInput,
            gui.Label{
                width = "auto",
                height = "auto",
                fontSize = 12,
                color = COLOR_DIM,
                valign = "center",
                hmargin = 4,
                text = "Roll",
            },
            diceInput,
        }
    end

    Rebuild = function()
        m_cellPanels = {}
        m_editing = nil
        if resultPanel == nil or not resultPanel.valid then
            return
        end
        if m_model == nil then
            resultPanel.children = {}
            return
        end
        --resolve the skin's header styling for this table's block type; only
        --a separator-declared header uses it (mirrors the display renderer).
        m_headerSkin = nil
        if m_model.separator ~= nil and opts.GetHeaderSkin ~= nil then
            m_headerSkin = opts.GetHeaderSkin(m_model.rollable ~= nil)
        end
        m_colWidths = ComputeColumnWidths()
        local children = {}
        local rollableBar = BuildRollableBar()
        if rollableBar ~= nil then
            children[#children + 1] = rollableBar
        end
        children[#children + 1] = BuildTopStrip()
        for r = 1, #m_model.rows do
            children[#children + 1] = BuildRow(r)
        end
        children[#children + 1] = BuildAddRowStrip()
        resultPanel.children = children
        --a rebuild while the pointer is over the grid replaces every child
        --AFTER the hover event set the class tree; re-assert it so freshly
        --built handles are not stuck invisible until the next hover-enter.
        resultPanel:SetClassTree("tableHover", resultPanel:HasClass("tableHover") == true)
    end

    resultPanel = gui.Panel{
        classes = { "tableIsland" },
        width = "100%",
        height = "auto",
        flow = "vertical",
        bgimage = "panels/square.png",
        bgcolor = "clear",
        styles = {
            { selectors = { "tableIslandHandle" }, opacity = 0 },
            { selectors = { "tableIslandHandle", "tableHover" }, opacity = 0.55, transitionTime = 0.1 },
            { selectors = { "tableIslandHandle", "hover" }, opacity = 1 },
            { selectors = { "tableIslandCell", "hover" }, borderColor = COLOR_BORDER_HI },
        },
        hover = function(element)
            element:SetClassTree("tableHover", true)
        end,
        dehover = function(element)
            element:SetClassTree("tableHover", false)
        end,
        refreshTable = function(element, meta)
            if m_editing ~= nil then
                m_pendingRefresh = meta
                return
            end
            m_meta = meta
            m_model = MarkdownDocument.ParseTableIslandSource(meta.tableText)
            Rebuild()
        end,
    }

    resultPanel.data.SetMeta = function(meta)
        --offset-only update (edits elsewhere in the document shift the
        --island's byte range without changing its text).
        if m_editing == nil and m_pendingRefresh == nil then
            m_meta = meta
        end
    end

    return resultPanel
end

--The power-roll island widget: the display renderer's PowerRollDisplay panel
--(visual parity, including the stylesheet's powerRoll block skin) as one
--click-to-caret surface -- a click maps to the nearest source position and
--focuses the editor there, and the caret-reveal invariant then opens the
--island as raw source with the caret where the user clicked. The widget's
--root takes the press itself and the display subtree is made
--non-interactable, which both routes every click here and keeps the
--display's own press handlers (roll requests, preset cycling) from firing
--inside the editor. NOT a floating 100%-height overlay: a percent height
--inside the wrapper's auto-height chain resolves circularly and the
--oversized invisible overlay swallowed clicks meant for the islands below
--it. The click mapping walks PowerRollDisplay's child structure (header
--panel {title label, preset label} + four TierRoll rows {icon, text
--label}); keep the two in sync.
--opts:
--  GetDocument() -> the document. Passed to PowerRollDisplay as the getter it
--    takes, so it resolves per use rather than being captured; its press
--    handlers never fire here anyway -- the subtree is non-interactable.
--  FocusSourceAt(byteOffset): put the editor caret at the 1-based source
--    byte offset (focuses the editor).
--  GetBlockSkin() -> the resolved stylesheet's blocks.powerRoll config, or
--    nil for the default dark look.
local function CreatePowerRollIslandWidget(opts)
    ---@type MarkdownPowerRollIslandMeta?
    local m_meta = nil
    local resultPanel

    local display = PowerRollDisplay(opts.GetDocument)

    --mousePoint is geometric, not raycast-based, so the click mapping below
    --still reads positions off non-interactable rows and labels.
    local function DisableInteraction(el)
        pcall(function() el.interactable = false end)
        local kids = nil
        pcall(function() kids = el.children end)
        if kids ~= nil then
            for _, c in ipairs(kids) do
                DisableInteraction(c)
            end
        end
    end
    DisableInteraction(display)

    local function ApplySkin()
        local cfg = nil
        pcall(function() cfg = opts.GetBlockSkin() end)
        cfg = cfg or {}
        ApplyBlockFrame(display, cfg.box)
        ApplyBlockInner(display, cfg.inner, "powerRoll")
    end

    --the island's source lines (the island contract includes the trailing
    --newline, which splits into a final empty entry; drop it).
    local function SourceLines()
        --only called from MapClickToSource, after its m_meta nil check.
        ---@cast m_meta -nil
        local lines = string.split_allow_duplicates(m_meta.sourceText or "", "\n")
        if #lines > 0 and lines[#lines] == "" then
            lines[#lines] = nil
        end
        return lines
    end

    --Estimate the character offset of the mouse within a text label:
    --normalized mousePoint.x -> label-local pixels -> characters at an
    --average glyph width of half the font size. Approximate by design (the
    --face is proportional and rendered text hides markdown syntax) -- the
    --caret just needs to land close, and clicks past the end of the text
    --clamp to the end of the line. Returns nil when the mouse is not over
    --the label.
    local function CharOffsetInLabel(label, contentLen, fontSize)
        local frac = nil
        local width = 0
        pcall(function()
            local p = label.mousePoint
            if p ~= nil and (p.x ~= 0 or p.y ~= 0)
                    and p.x >= 0 and p.x <= 1 and p.y >= 0 and p.y <= 1 then
                frac = p.x
                width = label.renderedWidth or 0
            end
        end)
        if frac == nil or width <= 0 then
            return nil
        end
        local avg = math.max(1, (fontSize or 16) * 0.5)
        local chars = math.floor((frac * width) / avg + 0.5)
        return math.max(0, math.min(contentLen, chars))
    end

    --Map the current mouse position (during the surface's press) to a
    --1-based source byte offset for the caret. Row -> source line; x within
    --the row's text label -> character within the line's content (after the
    --'|' marker). Preset-form rolls have only two source lines: the header
    --and the preset name; every tier row maps to the preset line.
    local function MapClickToSource(surface)
        if m_meta == nil then
            return nil
        end
        local lines = SourceLines()
        if #lines == 0 then
            return m_meta.from
        end
        local isPreset = false
        pcall(function() isPreset = m_meta.token.preset ~= nil end)

        --rows in visual order: display.children = header + TierRoll 1..4.
        local rows = {}
        pcall(function()
            for i, child in ipairs(display.children) do
                local line
                if i == 1 then
                    line = 1
                elseif isPreset then
                    line = 2
                else
                    line = i
                end
                rows[#rows + 1] = { panel = child, line = math.min(line, #lines), index = i }
            end
        end)
        if #rows == 0 then
            return m_meta.from
        end

        local hitRow = nil
        for _, row in ipairs(rows) do
            local inside = false
            pcall(function()
                if not row.panel:HasClass("collapsed") then
                    local p = row.panel.mousePoint
                    inside = p ~= nil and (p.x ~= 0 or p.y ~= 0)
                        and p.x >= 0 and p.x <= 1 and p.y >= 0 and p.y <= 1
                end
            end)
            if inside then
                hitRow = row
                break
            end
        end
        if hitRow == nil then
            --between rows (block padding): pick a row from the surface's
            --vertical fraction over the visible rows. mousePoint.y runs
            --bottom-up.
            local yFrac = nil
            pcall(function()
                local p = surface.mousePoint
                if p ~= nil and (p.x ~= 0 or p.y ~= 0) then
                    yFrac = 1 - p.y
                end
            end)
            if yFrac == nil then
                return m_meta.from
            end
            local visible = {}
            for _, row in ipairs(rows) do
                local collapsed = false
                pcall(function() collapsed = row.panel:HasClass("collapsed") end)
                if not collapsed then
                    visible[#visible + 1] = row
                end
            end
            if #visible == 0 then
                return m_meta.from
            end
            local idx = math.max(1, math.min(#visible, 1 + math.floor(yFrac * #visible)))
            hitRow = visible[idx]
        end

        --the row's text label and its font size (see PowerRollDisplay /
        --TierRoll). In the header row a preset-form roll shows the preset
        --name label next to the title; a click on it maps to the preset
        --source line.
        local lineIndex = hitRow.line
        local label = nil
        local fontSize = CustomDocument.ScaleFontSize(16)
        if hitRow.index == 1 then
            pcall(function()
                local kids = hitRow.panel.children
                local presetLabel = kids[2]
                local pp = nil
                if isPreset and presetLabel ~= nil then
                    pp = presetLabel.mousePoint
                end
                if pp ~= nil and (pp.x ~= 0 or pp.y ~= 0) then
                    label = presetLabel
                    lineIndex = math.min(2, #lines)
                else
                    label = kids[1]
                    fontSize = CustomDocument.ScaleFontSize(18)
                end
            end)
        else
            pcall(function()
                label = hitRow.panel.children[2]
            end)
        end

        local lineText = lines[lineIndex] or ""
        local lineStart = m_meta.from
        for i = 1, lineIndex - 1 do
            lineStart = lineStart + #lines[i] + 1
        end
        --the line's content begins after its '|' marker (which may sit
        --after list indentation).
        local pipePos = lineText:find("|", 1, true) or 0
        local contentLen = math.max(0, #lineText - pipePos)

        local chars = nil
        if label ~= nil then
            chars = CharOffsetInLabel(label, contentLen, fontSize)
        end
        if chars == nil then
            --not over a text label (the tier icon, or right of the
            --auto-width title): snap to the start or end of the content by
            --which side of the row was clicked.
            local frac = 0
            pcall(function()
                local p = hitRow.panel.mousePoint
                if p ~= nil then
                    frac = p.x
                end
            end)
            chars = 0
            if frac > 0.35 then
                chars = contentLen
            end
        end

        return lineStart + pipePos + chars
    end

    resultPanel = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
        halign = "left",
        valign = "top",
        --the click-to-caret surface: flow-sized to exactly the display
        --block (never larger -- see the overlay note in the header comment),
        --with an invisible bgimage so the whole rect is hit-testable.
        bgimage = "panels/square.png",
        bgcolor = "clear",
        press = function(element)
            local offset = nil
            pcall(function() offset = MapClickToSource(element) end)
            if offset ~= nil then
                opts.FocusSourceAt(offset)
            end
        end,
        display,
        data = {
            --meta refresh channel (mirrors the table widget's): offsets are
            --pushed every layout tick / recompile; the display re-renders
            --and the skin re-applies only when the source text changed.
            SetMeta = function(meta)
                if meta == nil or meta.token == nil then
                    return
                end
                local changed = m_meta == nil or m_meta.sourceText ~= meta.sourceText
                m_meta = meta
                if changed then
                    resultPanel:FireEventTree("refreshPowerRoll", meta.token)
                    ApplySkin()
                end
            end,
        },
    }

    return resultPanel
end

--Raw-mode syntax highlighting: computes SetColorSpans entries for markdown
--source. Offsets are 1-based inclusive BYTES (string.find conventions, the
--same space SetColorSpans consumes). The scheme dims syntax punctuation and
--tints structural lines while body text keeps the editor's normal color --
--the Obsidian raw-view look. Colors follow the Codex Design System accents
--the editor toolbar already uses.
local RAW_HEADING     = "#c8a45a" --gold: heading lines
local RAW_MARK        = "#7a7468" --warm-muted: markdown punctuation
local RAW_TAG         = "#e8a030" --amber: [[rich tags]]
local RAW_QUOTE       = "#4db88c" --green: blockquote lines

function MarkdownDocument.ComputeRawColorSpans(text)
    local spans = {}
    local claimed = {}
    local function overlapsClaimed(a, b)
        for _, c in ipairs(claimed) do
            if a <= c[2] and b >= c[1] then
                return true
            end
        end
        return false
    end
    local function add(a, b, color)
        if a == nil or b == nil or b < a then
            return
        end
        spans[#spans + 1] = { from = a, to = b, color = color }
    end
    local function claim(a, b, color)
        if overlapsClaimed(a, b) then
            return
        end
        claimed[#claimed + 1] = { a, b }
        add(a, b, color)
    end

    local len = #text
    local pos = 1
    while pos <= len do
        local nl = string.find(text, "\n", pos, true)
        local stop = (nl or (len + 1)) - 1
        local line = string.sub(text, pos, stop)
        local base = pos - 1 --line-relative index i -> absolute base + i

        if string.match(line, "^#+[ \t]") ~= nil or string.match(line, "^#+$") ~= nil then
            add(pos, stop, RAW_HEADING)
        elseif string.match(line, "^[ \t]*>") ~= nil then
            add(pos, stop, RAW_QUOTE)
        elseif string.match(line, "^%-%-%-+[ \t]*$") ~= nil then
            add(pos, stop, RAW_MARK)
        elseif string.match(line, "^|[ \t:%-|]*|?[ \t]*$") ~= nil and string.find(line, "-", 1, true) ~= nil then
            --GFM separator row: whole line is syntax.
            add(pos, stop, RAW_MARK)
        else
            --per-line claims reset each line.
            claimed = {}

            --justification markers (:<>, :>, :<) at line start.
            local js, je = string.find(line, "^:[<>]+")
            if js ~= nil then
                claim(base + js, base + je, RAW_MARK)
            end

            --list markers: bullets and ordered.
            local ms, me = string.find(line, "^[ \t]*[%*%-%+][ \t]")
            if ms == nil then
                ms, me = string.find(line, "^[ \t]*%d+%.[ \t]")
            end
            if ms ~= nil then
                claim(base + ms, base + me, RAW_HEADING)
            end

            --table pipes on row lines (incl. rollable |Name: NdM headers).
            local pipeAt = string.find(line, "|", 1, true)
            while pipeAt ~= nil do
                claim(base + pipeAt, base + pipeAt, RAW_MARK)
                pipeAt = string.find(line, "|", pipeAt + 1, true)
            end

            --rich [[tag]] markup (media/widget islands, dice tables, note links).
            local init = 1
            while true do
                local s, e = string.find(line, "%[%[.-%]%]", init)
                if s == nil then break end
                claim(base + s, base + e, RAW_TAG)
                init = e + 1
            end

            --markdown links [label](target): label gold, target muted.
            init = 1
            while true do
                local s, mid, e = string.match(line, "()%[[^%[%]]*%]()%([^%)]*%)()", init)
                if s == nil then break end
                claim(base + s, base + mid - 1, RAW_HEADING)
                claim(base + mid, base + e - 1, RAW_MARK)
                init = e
            end

            --emphasis / spoiler / color-tag punctuation, dimmed.
            for _, pat in ipairs({ "%*%*", "__", "~~", "%*", "{", "}", "</?color[^>]*>" }) do
                init = 1
                while true do
                    local s, e = string.find(line, pat, init)
                    if s == nil then break end
                    claim(base + s, base + e, RAW_MARK)
                    init = e + 1
                end
            end
        end

        if nl == nil then
            break
        end
        pos = nl + 1
    end
    return spans
end

--The seamless single-surface editor -- the journal's only editor. Implements
--the document contract (refreshDocument/needsave/savedoc/checkChanges +
--toolbar + annotations + find bar) with one richDisplay TextEditor over the
--whole source, plus the island widget overlay.
function MarkdownDocument:SeamlessEditPanel(args)
    args = args or {}

    local resultPanel
    local m_doc = self

    local editInput
    local editorWrap
    local editorColumn
    local islandLayer
    local m_islandMeta = {}
    local m_islandPanels = {} --id -> { wrapper, inner, tag, lastHeight }
    local m_rawMode = false   --Raw toggle: plain markdown editing, no islands.

    --Raw mode's live preview (the classic editor's split view, revived):
    --source on the left, rendered document on the right. Collapsed and never
    --rendered while the seamless surface is active (the surface IS the
    --preview there).
    local previewDoc, previewBody, previewPanel
    local EnsurePreviewPanel --defined with the preview construction below.
    local lastSyncedCaret = -1

    local m_annotationsPanel = CreateAnnotationsPanel{
        GetDocument = function()
            return m_doc
        end,
    }

    local m_autocomplete = CreateMarkdownAutocomplete{
        GetDocument = function()
            return m_doc
        end,
    }

    --Sync one table island's grid widget against the current compiled meta.
    --entry.sourceText is the text the grid currently represents (pre-staged
    --by its own commits); entry.metaText is the last meta text SEEN here.
    --The distinction defends against stale islandLayout ticks that fire
    --between a grid commit and the debounced recompile: their meta still
    --holds the pre-commit text, which must not rebuild the grid backwards.
    local function SyncTableEntry(islandId, meta)
        local entry = m_islandPanels[islandId]
        if entry == nil or not entry.isTable or not entry.wrapper.valid then
            return
        end
        if meta.tableText == entry.sourceText then
            --meta agrees with the grid: push fresh byte offsets (edits
            --elsewhere in the document shift the island's range).
            entry.metaText = meta.tableText
            entry.inner.data.SetMeta(meta)
        elseif meta.tableText ~= entry.metaText then
            --a genuine external change (undo, raw-source editing): rebuild.
            entry.metaText = meta.tableText
            entry.sourceText = meta.tableText
            entry.inner:FireEvent("refreshTable", meta)
        end
        --else: stale meta from before the recompile; ignore it.
    end

    local function RecompileDecorations()
        if editInput == nil or not editInput.valid then
            return
        end
        if m_rawMode then
            --raw markdown mode: an EMPTY decoration set makes the display
            --transform the identity (source shown verbatim, no islands --
            --the resulting empty islandLayout tick hides every wrapper),
            --and syntax coloring rides the SetColorSpans channel. Caret and
            --selection positions are source positions in both modes, so
            --toggling never moves the caret.
            local ok, err = pcall(function()
                m_islandMeta = {}
                editInput:SetDecorations({})
                editInput:SetColorSpans(MarkdownDocument.ComputeRawColorSpans(editInput.text or ""))
            end)
            if not ok then
                print("SeamlessEditPanel:: raw mode compile error:", tostring(err))
            end
            --every path that recompiles in raw mode (edit, refreshDocument,
            --raw toggle, stylesheet change) also wants the live preview
            --re-rendered, so this is the one refresh point.
            if previewPanel ~= nil and previewPanel.valid then
                previewPanel:FireEvent("editDocument", editInput.text or "")
            end
            return
        end
        local ok, err = pcall(function()
            local decs, meta = Seamless.CompileDecorations(m_doc, editInput.text or "")
            --carry over measured widget heights so islands do not snap back to
            --the default on every recompile.
            for _, d in ipairs(decs) do
                if d.kind == "island" then
                    local entry = m_islandPanels[d.id]
                    if entry ~= nil and entry.lastHeight ~= nil then
                        d.height = entry.lastHeight
                    end
                end
            end
            m_islandMeta = meta
            editInput:SetDecorations(decs)
            --sync table grids HERE, not only from islandLayout ticks: a grid
            --commit that does not change the island's rects never fires
            --another layout event, so this is the only reliable post-edit
            --sync point. Power-roll widgets take the same channel so their
            --byte offsets (click-to-caret) and rendered tiers follow edits.
            for id, m in pairs(meta) do
                if m.kind == "table" then
                    SyncTableEntry(id, m)
                elseif m.kind == "powerroll" then
                    local entry = m_islandPanels[id]
                    if entry ~= nil and entry.isPowerRoll and entry.wrapper.valid and entry.inner.valid then
                        entry.inner.data.SetMeta(m)
                    end
                end
            end
        end)
        if not ok then
            print("SeamlessEditPanel:: decoration compile error:", tostring(err))
        end
    end

    --Raw toggle: switch between the seamless surface and plain markdown
    --editing (courier face via the rawmode class style, syntax coloring,
    --no island widgets). Same editor, same text, same undo history.
    local function SetRawMode(raw)
        raw = raw == true
        if raw == m_rawMode then
            return
        end
        m_rawMode = raw
        if raw then
            --the split-view preview is built lazily on first entry into raw
            --mode, so the seamless surface never pays for it.
            EnsurePreviewPanel()
        end
        if islandLayer ~= nil and islandLayer.valid then
            --instant belt-and-suspenders hide; the empty islandLayout tick
            --that follows the recompile hides the wrappers individually.
            --KNOWN COSMETIC ISSUE on raw exit: the first export after the
            --recompile can run before the style pass settles, so islands
            --appear briefly at a wrong position before the engine's export
            --revalidation corrects them (SEAMLESS_EDITOR_REFERENCE.md gotcha
            --#10). A 0.15s hide-until-settled window was tried and reverted
            --(needed to be longer; not a satisfying approach).
            islandLayer:SetClass("hidden", raw)
        end
        --split view: raw mode shows the rendered preview beside the source
        --(the classic editor's layout); leaving raw returns the seamless
        --surface to full width. The preview content itself is populated by
        --RecompileDecorations' raw branch below.
        if previewPanel ~= nil and previewPanel.valid then
            previewPanel:SetClass("collapsed", not raw)
        end
        if editorColumn ~= nil and editorColumn.valid then
            editorColumn.selfStyle.width = raw and "50%" or "100%"
        end
        if editInput ~= nil and editInput.valid then
            editInput:SetClass("rawmode", raw)
            if not raw then
                editInput:ClearColorSpans()
            end
            RecompileDecorations()
            editInput.hasInputFocus = true
        end
    end

    --Commit a table widget's edit: splice newTableText over the island's
    --byte range in the editor (through the undoable text property; no focus
    --steal, so the grid keeps its input focus). Returns the updated meta on
    --success, nil when the range went stale and could not be relocated.
    local function CommitTableEdit(islandId, meta, newTableText)
        if editInput == nil or not editInput.valid then
            return nil
        end
        local current = editInput.text or ""
        local from, to = meta.from, meta.to
        if current:sub(from, to) ~= meta.tableText then
            --edits elsewhere shifted the range between recompiles: relocate
            --the exact table text; refuse ambiguous or missing matches.
            local s = string.find(current, meta.tableText, 1, true)
            if s == nil then
                print("TableIsland:: stale table range; edit dropped")
                return nil
            end
            if string.find(current, meta.tableText, s + 1, true) ~= nil then
                print("TableIsland:: ambiguous table range; edit dropped")
                return nil
            end
            from = s
            to = s + #meta.tableText - 1
        end
        local entry = m_islandPanels[islandId]
        if entry ~= nil then
            --pre-stage the new source so the recompile-driven refresh does
            --not rebuild the grid under the user's focus.
            entry.sourceText = newTableText
        end
        local caret = editInput.caretPosition or 0
        local newText = current:sub(1, from - 1) .. newTableText .. current:sub(to + 1)
        --SetTextUndoable records the splice as an undoable step without
        --grabbing focus (the grid keeps its cell input focused). The plain
        --text setter is the fallback for binaries that predate the bridge
        --method; it behaves identically except it wipes a virgin undo
        --history.
        local undoable = false
        pcall(function()
            editInput:SetTextUndoable(newText)
            undoable = true
        end)
        if not undoable then
            editInput.text = newText
        end
        --keep an after-the-table caret stable across the splice (the editor
        --is unfocused during grid edits; this matters when focus returns).
        if caret >= to then
            editInput.caretPosition = caret + (#newTableText - (to - from + 1))
        end
        return { kind = "table", from = from, to = from + #newTableText - 1, tableText = newTableText }
    end

    --the table grid's "</>" escape hatch: focus the editor with the caret on
    --the table's first line, which opens the island as raw source (the
    --caret-reveal invariant does the rest).
    local function EditTableSource(meta)
        if editInput == nil or not editInput.valid then
            return
        end
        editInput:SetTextAndCaret(math.max(0, (meta.from or 1) - 1), editInput.text or "")
    end

    --power-roll islands' click-to-caret: focus the editor with the caret at
    --the given 1-based source byte offset (the character the caret should
    --sit before). The caret lands inside the island's lines, so the island
    --opens as raw source via the caret-reveal invariant.
    local function FocusIslandSourceAt(byteOffset)
        if editInput == nil or not editInput.valid then
            return
        end
        local len = #(editInput.text or "")
        local caret = math.max(0, math.min(len, (byteOffset or 1) - 1))
        editInput:SetTextAndCaret(caret, editInput.text or "")
    end

    --island widgets: pooled panels floated over the editor at the rects the
    --engine exports. Annotation resolution matches RenderMarkdownTokens
    --(doc.annotations[candidate]; the annotations panel's scan creates missing
    --entries on every edit, which runs before RecompileDecorations).
    --Table islands (islandMeta kind == "table") resolve to the editable grid
    --widget instead; they have no annotation object.
    local function IslandLayout(islands)
        if islandLayer == nil or not islandLayer.valid then
            return
        end
        local seen = {}
        for _, island in ipairs(islands or {}) do
            seen[island.id] = true
            local entry = m_islandPanels[island.id]
            if entry == nil or not entry.wrapper.valid then
                local meta = m_islandMeta[island.id]
                local richTag = nil
                local patternMatch = nil
                local inner = nil
                local isTable = meta ~= nil and meta.kind == "table"
                local isPowerRoll = meta ~= nil and meta.kind == "powerroll"
                if isPowerRoll then
                    --power-roll island: the display renderer's styled block
                    --as a click-to-caret surface. No annotation object;
                    --the widget never edits the source.
                    inner = CreatePowerRollIslandWidget{
                        GetDocument = function()
                            return m_doc
                        end,
                        FocusSourceAt = FocusIslandSourceAt,
                        GetBlockSkin = function()
                            local cfg = nil
                            pcall(function()
                                local sheet = m_doc:GetResolvedStylesheet()
                                local base = sheet ~= nil and sheet.base or nil
                                local blocks = base ~= nil and base.blocks or nil
                                cfg = blocks ~= nil and blocks.powerRoll or nil
                            end)
                            return cfg
                        end,
                    }
                end
                if isTable then
                    --table island: the editable grid widget. No annotation
                    --object; the widget round-trips the island's source.
                    local tableIslandId = island.id
                    inner = CreateTableIslandWidget{
                        CommitTableEdit = function(meta2, newTableText)
                            return CommitTableEdit(tableIslandId, meta2, newTableText)
                        end,
                        EditSource = EditTableSource,
                        --skin header styling for the grid's header row
                        --(applied by the widget only when a separator
                        --declares one, mirroring the display renderer).
                        GetHeaderSkin = function(isRollable)
                            local header = nil
                            pcall(function()
                                local sheet = m_doc:GetResolvedStylesheet()
                                local base = sheet ~= nil and sheet.base or nil
                                local blocks = base ~= nil and base.blocks or nil
                                local blockCfg = nil
                                if blocks ~= nil then
                                    if isRollable then
                                        blockCfg = blocks.rollableTable
                                    else
                                        blockCfg = blocks.table
                                    end
                                end
                                header = blockCfg ~= nil and blockCfg.header or nil
                            end)
                            return header
                        end,
                    }
                end
                if not isTable and not isPowerRoll and meta ~= nil and m_doc.annotations ~= nil then
                    richTag = m_doc.annotations[island.id]
                    if richTag ~= nil and getmetatable(richTag) == nil then
                        richTag = nil
                    end
                end
                if not isTable and not isPowerRoll and richTag == nil and meta ~= nil then
                    --pattern-based tags (RichSetting, RichResource, ...) have
                    --no annotation object (hasEdit = false); mirror the display
                    --renderer: instantiate a copy of the registry default and
                    --hand refreshTag the tag's own pattern match (its named
                    --groups, e.g. settingid), not the generic text:name split.
                    for _, registryTag in pairs(MarkdownDocument.RichTagRegistry) do
                        if registryTag.pattern then
                            local m = nil
                            pcall(function() m = regex.MatchGroups(meta.text, registryTag.pattern) end)
                            if m ~= nil then
                                patternMatch = m
                                richTag = DeepCopy(registryTag)
                                break
                            end
                        end
                    end
                end
                if richTag ~= nil or inner ~= nil then
                    if inner == nil then
                        --inner == nil here means richTag ~= nil (outer test).
                        ---@cast richTag -nil
                        pcall(function()
                            inner = richTag:CreateDisplay()
                        end)
                    end
                    if inner ~= nil then
                        local islandId = island.id
                        entry = {
                            inner = inner,
                            tag = richTag,
                            isTable = isTable,
                            isPowerRoll = isPowerRoll,
                            lastHeight = nil,
                        }
                        --shown instead of the widget while the island is open
                        --for editing (revealed): a frame marking the reserved
                        --rectangle the source text is centered in. Border-only
                        --(four edge strips): a full-rect graphic would swallow
                        --the clicks meant for the editable text inside it.
                        local frameEdge = function(args)
                            local edge = {
                                floating = true,
                                bgimage = "panels/square.png",
                                bgcolor = "#aaaaaa55",
                            }
                            for k, v in pairs(args) do
                                edge[k] = v
                            end
                            return gui.Panel(edge)
                        end
                        entry.frame = gui.Panel{
                            classes = {"collapsed"},
                            floating = true,
                            halign = "left",
                            valign = "top",
                            width = "100%",
                            height = 80,
                            flow = "none",
                            frameEdge{ halign = "left", valign = "top", width = "100%", height = 1 },
                            frameEdge{ halign = "left", valign = "bottom", width = "100%", height = 1 },
                            frameEdge{ halign = "left", valign = "top", width = 1, height = "100%" },
                            frameEdge{ halign = "right", valign = "top", width = 1, height = "100%" },
                        }
                        entry.wrapper = gui.Panel{
                            floating = true,
                            halign = "left",
                            valign = "top",
                            width = 200,
                            height = "auto",
                            flow = "vertical",
                            inner,
                            entry.frame,

                            --island widgets float OVER the text editor but
                            --live outside its transform, so a wheel notch
                            --over one bubbles up past the editor and dies
                            --instead of scrolling the document. Forward it.
                            --pcall: ScrollByWheel needs the 7/17+ binary; on
                            --older builds the engine never fires 'wheel'
                            --anyway, so this is belt-and-suspenders.
                            wheel = function(element, delta)
                                if editInput ~= nil and editInput.valid then
                                    pcall(function() editInput:ScrollByWheel(delta) end)
                                end
                            end,

                            --measure the widget and reserve exactly its height.
                            --Compared against the height the last islandLayout
                            --event reported (the transform's actual reservation),
                            --not a local memory, so a decoration reset that
                            --reverted the height is always re-asserted.
                            thinkTime = 0.25,
                            think = function(element)
                                if editInput == nil or not editInput.valid then
                                    return
                                end
                                --while the island is open its rect shows the
                                --frame, not the widget; measuring that would
                                --feed the reservation back into itself.
                                if entry.revealedMode then
                                    return
                                end
                                local h = 0
                                pcall(function() h = element.renderedHeight or 0 end)
                                if h > 4 then
                                    local hh = math.ceil(h) + 6
                                    --require two consecutive identical measurements
                                    --before the FIRST assertion: a freshly created
                                    --panel can report the default 100x100 size
                                    --before its first real layout pass, which
                                    --permanently inflated empty islands (the
                                    --mystery 106px gap under a bare image tag).
                                    if entry.lastHeight == nil and hh ~= entry.pendingHeight then
                                        entry.pendingHeight = hh
                                        return
                                    end
                                    local current = entry.currentHeight or entry.lastHeight
                                    if current == nil or math.abs(hh - current) > 2 then
                                        entry.lastHeight = hh
                                        editInput:SetIslandHeight(islandId, hh)
                                    end
                                end
                            end,
                        }
                        m_islandPanels[island.id] = entry
                        islandLayer:AddChild(entry.wrapper)
                        if isTable then
                            --the grid parses its model from the island's
                            --source text; sourceText/metaText are the change
                            --detectors SyncTableEntry uses.
                            entry.sourceText = meta.tableText
                            entry.metaText = meta.tableText
                            inner:FireEvent("refreshTable", meta)
                        elseif isPowerRoll then
                            --first meta push renders the block and applies
                            --the stylesheet's powerRoll skin.
                            inner.data.SetMeta(meta)
                        else
                        richTag._tmp_document = m_doc
                        local match = patternMatch
                        if match == nil then
                            pcall(function()
                                match = regex.MatchGroups(meta.text, "^(?<text>.+?):(?<name>.+)$")
                            end)
                        end
                        --token stub: widgets read plain-table fields off the token
                        --(stylingInfo, justification, ...); islands have no live
                        --render token, so hand them an empty one rather than nil.
                        --justification comes from the line's :<>-style markers;
                        --alignment-aware widgets (image/scene/macro/video) set
                        --their own halign from it, centering within the wrapper
                        --(which spans the full editor width). editor = true tells
                        --widgets they live in the seamless editor (RichImage shows
                        --its empty-state placeholder and polls for annotation
                        --edits only there).
                        entry.match = match
                        entry.justification = meta.justification
                        entry.wrapper:FireEventTree("refreshTag", richTag, match, { type = "tag", text = meta.text, justification = meta.justification, editor = true })
                        end
                    end
                end
            end
            if entry ~= nil and entry.wrapper.valid then
                if entry.isTable then
                    --table island: keep the widget's byte range current and
                    --rebuild the grid on genuine external changes (undo,
                    --raw-source edits). SyncTableEntry defends against the
                    --stale meta a layout tick can carry between a grid
                    --commit and the debounced recompile.
                    local meta = m_islandMeta[island.id]
                    if meta ~= nil and meta.kind == "table" then
                        SyncTableEntry(island.id, meta)
                    end
                elseif entry.isPowerRoll then
                    --keep the widget's byte offsets current (edits elsewhere
                    --shift the island's range; click-to-caret needs the live
                    --range) and re-render when the source text changed.
                    local meta = m_islandMeta[island.id]
                    if meta ~= nil and meta.kind == "powerroll" and entry.inner.valid then
                        entry.inner.data.SetMeta(meta)
                    end
                else
                --re-assert alignment when the line's justification markers
                --changed (e.g. the user typed :<> before an existing island):
                --the wrapper is pooled, so the creation-time refreshTag alone
                --would go stale. Also re-resolve the annotation object: the
                --annotations scan can REPLACE one (its metatable-patch path),
                --and a pooled wrapper must follow the live object or edits to
                --the new annotation never reach the widget.
                local meta = m_islandMeta[island.id]
                if meta ~= nil then
                    local freshTag = nil
                    if m_doc.annotations ~= nil then
                        freshTag = m_doc.annotations[island.id]
                        if freshTag ~= nil and getmetatable(freshTag) == nil then
                            freshTag = nil
                        end
                    end
                    local tagChanged = freshTag ~= nil and freshTag ~= entry.tag
                    if tagChanged then
                        entry.tag = freshTag
                        entry.tag._tmp_document = m_doc
                    end
                    if tagChanged or entry.justification ~= meta.justification then
                        entry.justification = meta.justification
                        entry.wrapper:FireEventTree("refreshTag", entry.tag, entry.match, { type = "tag", text = meta.text, justification = meta.justification, editor = true })
                    end
                end
                end
                --revealed = the island is open for editing: its source renders
                --centered in the reserved rect, so swap the widget for the
                --frame that marks the rectangle (and stop the height feedback;
                --see the wrapper's think).
                local revealed = island.revealed == true
                if revealed ~= (entry.revealedMode == true) then
                    entry.revealedMode = revealed
                    entry.inner:SetClass("collapsed", revealed)
                    entry.frame:SetClass("collapsed", not revealed)
                end
                if revealed then
                    entry.frame.selfStyle.height = island.height
                end
                entry.wrapper:SetClass("hidden", not island.visible)
                entry.wrapper.selfStyle.x = island.x
                entry.wrapper.selfStyle.y = island.y
                entry.wrapper.selfStyle.width = island.width
                entry.currentHeight = island.height
            end
        end
        for id, entry in pairs(m_islandPanels) do
            if not seen[id] and entry.wrapper.valid then
                entry.wrapper:SetClass("hidden", true)
            end
        end
    end

    --find bar state (same recipe as the classic editor's).
    local findInput, findBar, findCountLabel
    local OpenFind, CloseFind, UpdateFindUI

    --Raw mode only: scroll the live preview so the block under the editor
    --caret stays in view. A flat caretLine/totalLines ratio assumes every
    --source line renders at the same height, so it drifts whenever an
    --image/table/heading (tall) or blank lines (short) sit above the caret.
    --Instead map the caret's source line to the real rendered pixel offset
    --of the block it produced: each top-level preview block is tagged with
    --its source line (data.srcLine, stamped during render), so summing
    --rendered heights gives every block's pixel top, and we interpolate
    --between the two anchors bracketing the caret line. Interpolating (not
    --snapping to a block) keeps scrolling smooth inside a long uniform
    --prose run while still jumping the right amount past a tall block.
    --Geometry reads are pcall-guarded and read 0 before layout has run; in
    --that case bail WITHOUT recording lastSyncedCaret so the editor's 0.2s
    --think retries next tick. (Ported verbatim from the deleted classic
    --editor's split view.)
    local SYNC_PREVIEW_TOP_BIAS = 0.3   --keep the active block ~30% down from the top edge.
    local function SyncPreviewScroll(input)
        if previewPanel == nil or not previewPanel.valid
                or previewPanel:HasClass("collapsed") or previewBody == nil then
            return
        end
        local caret = input.caretPosition or 0
        if caret == lastSyncedCaret then
            return
        end

        local text = input.text or ""
        --1-based source line of the caret, to match token srcLine.
        local caretLine = 1
        for i = 1, math.min(caret, #text) do
            if text:sub(i, i) == "\n" then
                caretLine = caretLine + 1
            end
        end
        local _, totalNewlines = text:gsub("\n", "\n")
        local totalLines = totalNewlines + 1

        local windowH = 0
        pcall(function() windowH = previewPanel.renderedHeight or 0 end)

        --Walk the rendered blocks once: accumulate heights for the content
        --height and record a {line, top} anchor for every block that carries
        --a source line.
        local anchors = {}
        local accum = 0
        pcall(function()
            for _, child in ipairs(previewBody.children) do
                local ln = child.data ~= nil and child.data.srcLine or nil
                if ln ~= nil then
                    anchors[#anchors + 1] = { line = ln, top = accum }
                end
                accum = accum + (child.renderedHeight or 0)
            end
        end)
        local contentH = accum

        if windowH <= 0 or contentH <= 0 then
            --layout not measured yet; do not record lastSyncedCaret so
            --think() retries.
            return
        end
        lastSyncedCaret = caret

        local range = contentH - windowH
        if range <= 0 then
            --everything fits; nothing to scroll.
            return
        end

        --Sentinels bracket the document so A/B always exist. A = last anchor
        --at/above the caret line; B = first anchor below it (topmost when
        --several share a line).
        local A = { line = 0, top = 0 }
        local B = { line = totalLines + 1, top = contentH }
        for _, a in ipairs(anchors) do
            if a.line <= caretLine then
                if a.line > A.line then A = a end
            else
                if a.line < B.line then B = a end
            end
        end

        local span = B.line - A.line
        local frac = 0
        if span > 0 then
            frac = (caretLine - A.line) / span
        end
        frac = math.max(0, math.min(1, frac))
        local targetTop = A.top + (B.top - A.top) * frac

        local desiredTop = targetTop - windowH * SYNC_PREVIEW_TOP_BIAS
        desiredTop = math.max(0, math.min(range, desiredTop))
        --vscrollPosition: 1 = top, 0 = bottom.
        previewPanel.vscrollPosition = 1 - desiredTop / range
    end

    --Follow a link out of the editor (ctrl+click / cmd+click on the text):
    --resolve it exactly like a display-mode link press and navigate. Any
    --pending edits are flushed through the document panel's save path first
    --(the journal's autosave contract; navigation replaces the tab content,
    --so an unsaved buffer would otherwise be lost).
    local function FollowLink(element, link)
        if link == nil or #link == 0 then
            return
        end

        --ResolveLink returns http(s) URLs as strings; OpenContent opens
        --those in the browser.
        local target = CustomDocument.ResolveLink(link)
        if target == nil then
            return
        end

        local documentPanel = element:FindParentWithClass("documentPanel")
        if documentPanel ~= nil then
            documentPanel:FireEvent("saveDocument")
        end

        --in-place navigation for real journal documents, exactly like the
        --display renderer's link press; everything else (URLs, transient
        --wrappers, maps, PDFs) opens through OpenContent.
        local navigableDocId = nil
        if type(target) == "table" or type(target) == "userdata" then
            if target.IsDerivedFrom and target.IsDerivedFrom("CustomDocument") and (target --[[@as CustomDocument]]):try_get("id") then
                navigableDocId = target.id
            end
        end

        if navigableDocId ~= nil then
            local dialogPanel = element:FindParentWithClass("framedPanel")
            if dialogPanel ~= nil and dialogPanel.data ~= nil and dialogPanel.data.history ~= nil then
                dialogPanel:FireEvent("navigateToDocument", navigableDocId)
                return
            end
        end

        CustomDocument.OpenContent(target)
    end

    editInput = gui.TextEditor{
        id = "editorPanel",
        width = "100%",
        height = "100%",
        fontSize = CustomDocument.ScaleFontSize(16),
        multiline = true,
        textAlignment = "topleft",
        text = self:GetTextContent(),
        verticalScrollbar = true,
        selectAllOnFocus = false,
        characterLimit = CustomDocument.MaxLength,
        richDisplay = true,
        editlag = 0.3,
        thinkTime = 0.2,

        --raw markdown mode renders the source in a monospace face; the
        --class is toggled by SetRawMode.
        styles = {
            {
                selectors = { "rawmode" },
                fontFace = "courier",
            },
        },

        create = function(element)
            m_annotationsPanel:FireEvent("editDocument", element.text)
            RecompileDecorations()
        end,

        edit = function(element)
            --the annotation scan CREATES missing annotation objects for typed
            --tags, which the island layer needs; run it before recompiling.
            m_annotationsPanel:FireEvent("editDocument", element.text)
            RecompileDecorations()
            m_autocomplete.Update(element)

            local documentPanel = element:FindParentWithClass("documentPanel")
            if documentPanel ~= nil then
                documentPanel:FireEvent("documentEdited")
            end
        end,

        islandLayout = function(element, islands)
            IslandLayout(islands)
        end,

        refreshDocument = function(element)
            element.text = m_doc:GetTextContent()
            RecompileDecorations()
        end,

        needsave = function(element, result)
            --responded tells checkUnsavedChanges an editor answered, so it
            --must not fall back to its DeepEqual baseline comparison (this
            --editor buffers text in the control, which that check cannot see).
            result.responded = true
            if m_doc:GetTextContent() ~= element.text or m_doc:try_get("_tmp_styleDirty") == true then
                result.save = true
            end
        end,

        savedoc = function(element)
            m_doc:SetTextContent(element.text)
            element.text = m_doc:GetTextContent()
            m_doc._tmp_styleDirty = nil
        end,

        checkChanges = function(element, baseDoc)
            resultPanel:SetClassTree("changes", element.text ~= baseDoc:GetTextContent() or m_doc:try_get("_tmp_styleDirty") == true)
        end,

        caretReady = function(element)
            m_autocomplete.Update(element)
            if m_rawMode then
                SyncPreviewScroll(element)
            end
        end,

        find = function(element)
            OpenFind()
        end,

        --engine builds with link-modifier click support fire this on
        --ctrl+click (cmd+click on Mac): pos is the clicked SOURCE position
        --as a byte offset (caretPosition space). Follow the markdown link
        --under the click; clicks not on a link do nothing (the engine
        --already consumed them without moving the caret).
        linkclick = function(element, pos)
            FollowLink(element, Seamless.LinkAtPosition(element.text or "", pos))
        end,

        think = function(element)
            if #m_autocomplete.state.results > 0 then
                local searchText, bracketPos, contextType = m_autocomplete.FindLinkContext(element.text or "", element.caretPosition or 0)
                if searchText == nil or ((contextType == "link" or contextType == "linkTarget") and #searchText < 1) then
                    m_autocomplete.Dismiss(element)
                end
            else
                m_autocomplete.UpdateLinkInfo(element)
            end
            if m_rawMode then
                SyncPreviewScroll(element)
            end
        end,
    }

    --belt and suspenders: constructor args are applied before the control's
    --Init() (which historically could reset engine-side state), so re-assert
    --the display transform after construction.
    editInput.richDisplay = true

    --Raw mode's live preview document: starts empty and only renders while
    --raw mode is active. Built lazily on first entry into raw mode
    --(SetRawMode calls this), so the seamless surface (the common case)
    --never pays for the preview's DisplayPanel build at open time. On
    --creation the panel is appended to editorWrap, after editorColumn.
    EnsurePreviewPanel = function()
        if previewPanel ~= nil and previewPanel.valid then
            return
        end

        previewDoc = MarkdownDocument.new{
            content = "",
            annotations = self.annotations,
            styleSheetId = self.styleSheetId or false,
        }

        --hoisted out of the panel child-list so SyncPreviewScroll can read the
        --rendered blocks (data.srcLine + renderedHeight) to map the caret line
        --to a scroll position.
        previewBody = previewDoc:DisplayPanel{
            width = "100%",
            height = "auto",
        }

        previewPanel = gui.Panel{
            classes = { "collapsed" },
            width = "50%-16",
            height = "100%",
            valign = "top",
            vscroll = true,
            flow = "vertical",
            borderBox = true,
            lmargin = 8,
            hpad = 16,
            vpad = 16,

            --shield the preview subtree from the document system's tree-wide
            --contract events: the DisplayPanel inside would otherwise rebind to
            --the REAL document (refreshDocument can carry it) and join savedoc
            --sweeps. The preview is driven exclusively through editDocument.
            needsave = function(element) element:HaltEventPropagation() end,
            savedoc = function(element) element:HaltEventPropagation() end,
            checkChanges = function(element) element:HaltEventPropagation() end,
            refreshDocument = function(element) element:HaltEventPropagation() end,

            editDocument = function(element, content)
                element:HaltEventPropagation()
                if not m_rawMode then
                    return
                end
                --follow the live annotation table and stylesheet: the annotation
                --scan creates objects for freshly typed tags mid-edit, and the
                --toolbar can swap stylesheets while raw mode is up.
                previewDoc.annotations = m_doc.annotations
                previewDoc.styleSheetId = m_doc.styleSheetId or false
                previewDoc:SetTextContent(content or "")
                previewBody:FireEventTree("refreshDocument", previewDoc)
                --the preview just re-rendered, so block heights may have changed
                --even if the caret line did not; force the next think to re-sync.
                lastSyncedCaret = -1
            end,

            previewBody,

            --the preview is look-don't-touch: a transparent guard swallows
            --clicks so links/checkboxes don't activate from the preview side.
            gui.Panel{
                width = "100%",
                height = "100%",
                floating = true,
                bgimage = "panels/square.png",
                bgcolor = "#00000000",
                click = function() end,
                rightClick = function() end,
            },
        }

        editorWrap:AddChild(previewPanel)
    end

    findCountLabel = gui.Label{
        width = "auto",
        height = "auto",
        valign = "center",
        hmargin = 8,
        fontSize = 12,
        color = "#bbbbbb",
        text = "",
    }

    findInput = gui.Input{
        width = "45%",
        height = 22,
        valign = "center",
        fontSize = 14,
        placeholderText = "Find",
        text = "",
        lineType = "SingleLine",
        edit = function(element)
            editInput:Find(element.text, false)
            UpdateFindUI()
        end,
        submit = function(element)
            editInput:FindNext()
            UpdateFindUI()
        end,
    }

    UpdateFindUI = function()
        local total = editInput:FindCount()
        if total <= 0 then
            findCountLabel.text = (findInput.text ~= "" and "No results") or ""
        else
            findCountLabel.text = string.format("%d / %d", editInput:FindCurrent(), total)
        end
    end

    OpenFind = function()
        findBar:SetClass("collapsed", false)
        findBar.captureEscape = true
        editInput.resetOnDeActivation = false
        findInput.hasInputFocus = true
        if findInput.text ~= "" then
            editInput:Find(findInput.text, false)
        end
        UpdateFindUI()
    end

    CloseFind = function()
        findBar:SetClass("collapsed", true)
        findBar.captureEscape = false
        editInput:ClearFind()
        editInput.resetOnDeActivation = true
        editInput.hasInputFocus = true
    end

    findBar = gui.Panel{
        classes = { "collapsed" },
        floating = true,
        width = "100%-8",
        height = 30,
        halign = "center",
        valign = "top",
        tmargin = 4,
        flow = "horizontal",
        bgimage = "panels/square.png",
        bgcolor = "#1a1a1af0",
        hpad = 6,
        vpad = 4,
        borderBox = true,

        captureEscape = false,
        escapePriority = EscapePriority.DMHUB_POPUP,
        escape = function(element)
            CloseFind()
        end,

        findInput,
        findCountLabel,
        gui.Button{
            text = "Prev", width = 46, height = 20, fontSize = 11, hmargin = 2, valign = "center",
            press = function() editInput:FindPrev() UpdateFindUI() findInput.hasInputFocus = true end,
        },
        gui.Button{
            text = "Next", width = 46, height = 20, fontSize = 11, hmargin = 2, valign = "center",
            press = function() editInput:FindNext() UpdateFindUI() findInput.hasInputFocus = true end,
        },
        gui.Button{
            text = "Close", width = 50, height = 20, fontSize = 11, hmargin = 2, valign = "center",
            press = function() CloseFind() end,
        },
    }

    --Save status, so the user can see their work is stored. Driven entirely by
    --classes the document shell (DocumentSystem.lua) sets on the panel tree:
    --  changes     - the text differs from the last save (re-checked every second)
    --  savePending - a save is uploading and the server has not confirmed it yet
    --  saveError   - a save threw or the server never confirmed it; stays until one confirms
    local function SaveDocumentNow(element)
        local documentPanel = element:FindParentWithClass("documentPanel")
        if documentPanel ~= nil then
            documentPanel:FireEvent("saveDocument")
        end
    end

    local function StatusLabel(classes, text, styles)
        return gui.Label{
            classes = classes,
            styles = styles,
            text = text,
            fontSize = 14,
            width = "auto",
            height = "auto",
            valign = "center",
            hmargin = 4,
        }
    end

    local saveStatusPanel = gui.Panel{
        flow = "horizontal",
        width = "auto",
        height = "auto",
        halign = "right",
        valign = "center",

        StatusLabel({ "fgMuted" }, "All changes saved", {
            { selectors = { "changes" }, collapsed = 1 },
            { selectors = { "savePending" }, collapsed = 1 },
            { selectors = { "saveError" }, collapsed = 1 },
        }),

        StatusLabel({ "fgMuted" }, "Saving...", {
            { selectors = { "~savePending" }, collapsed = 1 },
            { selectors = { "changes" }, collapsed = 1 },
            { selectors = { "saveError" }, collapsed = 1 },
        }),

        StatusLabel({}, "Unsaved changes", {
            { selectors = { "~changes" }, collapsed = 1 },
            { selectors = { "saveError" }, collapsed = 1 },
        }),

        gui.Label{
            classes = { "danger" },
            styles = {
                { selectors = { "~saveError" }, collapsed = 1 },
            },
            text = "Save failed!",
            fontSize = 14,
            width = "auto",
            height = "auto",
            valign = "center",
            hmargin = 4,
            hover = function(element)
                gui.Tooltip("Your save did not go through, so your latest changes may not be stored. Keep this document open -- saving retries automatically and this message clears once a save goes through. You can also press Save (Ctrl+S) to retry now.")(element)
            end,
        },

        --Ctrl+S saves whenever this editor is open, not only while the button
        --shows: the changes class lags typing by up to a second, and a save
        --with nothing new is a no-op.
        gui.Button{
            styles = {
                { selectors = { "~changes", "~saveError" }, collapsed = 1 },
            },
            inputEvents = { "save" },
            text = "Save",
            width = 56,
            height = 26,
            fontSize = 13,
            valign = "center",
            hmargin = 4,
            save = function(element)
                SaveDocumentNow(element)
            end,
            press = function(element)
                SaveDocumentNow(element)
            end,
        },
    }

    --formatting toolbar, shared with the other editors. The single input never
    --needs the live editor's reactivation dance.
    local toolbar = CreateMarkdownToolbar{
        statusPanel = saveStatusPanel,
        GetInput = function()
            return editInput
        end,
        GetRawMode = function()
            return m_rawMode
        end,
        OnToggleRaw = function()
            SetRawMode(not m_rawMode)
        end,
        GetStylesheetId = function()
            return m_doc.styleSheetId or ""
        end,
        OnStylesheetChanged = function(chosen)
            m_doc.styleSheetId = (chosen ~= "" and chosen) or false
            ResolveStylesheet.ClearCache()
            m_doc._tmp_styleDirty = true
            RecompileDecorations()
            --table grids style their header row from the skin; rebuild them
            --so a stylesheet swap shows immediately (SyncTableEntry only
            --refreshes on TEXT changes). Mid-edit grids defer via their
            --pendingRefresh path.
            for id, entry in pairs(m_islandPanels) do
                if entry.isTable and entry.wrapper.valid then
                    local meta = m_islandMeta[id]
                    if meta ~= nil and meta.kind == "table" then
                        entry.inner:FireEvent("refreshTable", meta)
                    end
                end
            end
            if resultPanel ~= nil then
                resultPanel:SetClassTree("changes", true)
            end
        end,
    }

    --hosts the floating island widgets/frames. A dedicated CLIPPED layer:
    --wrappers position at viewport-local rects, which go negative when the
    --document scrolls an island partially off the top, and a tall widget
    --(a big image) otherwise paints right over the toolbar and page frame.
    --clip uses the panel's own bgimage as the mask (Unity Mask semantics),
    --so WITHOUT a bgimage clip = true silently clips nothing; clipHidden
    --keeps the mask image from drawing, and interactable = false keeps the
    --layer from blocking clicks meant for the text underneath (per-panel:
    --its widget children still receive theirs). Live-verified: image crops
    --at the editor edge, caret clicks pass through. Sits between the text
    --and the find bar so find stays on top.
    islandLayer = gui.Panel{
        width = "100%",
        height = "100%",
        halign = "left",
        valign = "top",
        flow = "none",
        bgimage = "panels/square.png",
        bgcolor = "clear",
        clip = true,
        clipHidden = true,
        interactable = false,
    }

    --the editor surface; islands parent into islandLayer so they float over
    --the text but clip to the editor's bounds. SetRawMode narrows this
    --column to 50% to make room for the live preview (islandLayer stays a
    --same-size sibling of editInput so island rects keep lining up).
    editorColumn = gui.Panel{
        width = "100%",
        height = "100%",
        flow = "none",
        editInput,
        islandLayer,
        findBar,
    }

    editorWrap = gui.Panel{
        width = "98%",
        height = "100% available",
        halign = "center",
        valign = "top",
        flow = "horizontal",
        editorColumn,
        --previewPanel is appended here by EnsurePreviewPanel on first entry
        --into raw mode.
    }

    --Dropping items while editing ("Dropping items" in DocumentSystem.lua):
    --the drop goes in at the mouse, and a caret over the text shows where.
    local m_dropCaret = nil
    --the islands of the text being dropped on, worked out once per drag:
    --{text = string, ranges = {{from, to}}} (1-based inclusive bytes).
    local m_dropIslands = nil

    local function DropIslandRanges(text)
        if m_rawMode then
            --raw mode shows no islands, so nothing is atomic.
            return {}
        end
        if m_dropIslands ~= nil and m_dropIslands.text == text then
            return m_dropIslands.ranges
        end
        local ranges = {}
        local ok, decs = pcall(Seamless.CompileDecorations, m_doc, text)
        if ok and type(decs) == "table" then
            for _, d in ipairs(decs) do
                if d.kind == "island" then
                    ranges[#ranges + 1] = { from = d.from, to = d.to }
                end
            end
        end
        m_dropIslands = { text = text, ranges = ranges }
        return ranges
    end

    --The byte offset (caretPosition space) a drop at the mouse goes in at,
    --or nil when the editor has no layout. Tags render as islands, which
    --are whole lines, so they snap to the nearer end of the source line;
    --nothing may land inside an island (a table or power roll), so a spot
    --inside one moves to its nearer edge.
    local function DropPosition(text, inline)
        local pos = editInput:SourcePositionAtMouse()
        if pos == nil then
            return nil
        end
        pos = math.max(0, math.min(pos, #text))
        if not inline then
            local lineStart = pos
            while lineStart > 0 and text:sub(lineStart, lineStart) ~= "\n" do
                lineStart = lineStart - 1
            end
            local newline = text:find("\n", pos + 1, true)
            local lineEnd = newline ~= nil and newline - 1 or #text
            pos = cond(pos - lineStart <= lineEnd - pos, lineStart, lineEnd)
        end
        for _, r in ipairs(DropIslandRanges(text)) do
            if pos > r.from - 1 and pos < r.to then
                pos = cond(pos - (r.from - 1) <= r.to - pos, r.from - 1, r.to)
            end
        end
        return pos
    end

    local function ShowDropCaret(pos)
        if pos == nil then
            if m_dropCaret ~= nil and m_dropCaret.valid then
                m_dropCaret:SetClass("collapsed", true)
            end
            return
        end
        if m_dropCaret == nil or not m_dropCaret.valid then
            m_dropCaret = gui.Panel{
                classes = {"itemLinkDropCaret", "collapsed"},
                styles = ThemeEngine.MergeTokens{
                    { selectors = {"itemLinkDropCaret"}, bgcolor = "@accent" },
                },
                floating = true,
                interactable = false,
                halign = "left",
                valign = "top",
                width = 3,
                height = 16,
                bgimage = "panels/square.png",
            }
            islandLayer:AddChild(m_dropCaret)
        end
        local at = editInput:GetCaretPanelPosition(pos)
        if at == nil then
            m_dropCaret:SetClass("collapsed", true)
            return
        end
        --at is measured from the editor's own rect, which its prefab makes a
        --little larger than islandLayer's; the mouse's local point in each
        --gives the offset between them (mousePoint: fractions from the left
        --and from the bottom).
        local mt, ml = editInput.mousePoint, islandLayer.mousePoint
        local dx = mt.x * editInput.renderedWidth - ml.x * islandLayer.renderedWidth
        local dy = (1 - mt.y) * editInput.renderedHeight - (1 - ml.y) * islandLayer.renderedHeight
        m_dropCaret.selfStyle.x = at.x - dx - 1
        m_dropCaret.selfStyle.y = at.y - dy
        m_dropCaret.selfStyle.height = math.max(4, at.height)
        m_dropCaret:SetClass("collapsed", false)
    end

    resultPanel = gui.Panel{
        classes = { "collapsed" },
        styles = ThemeEngine.GetStyles(),
        width = "100%",
        height = "100%-0",
        valign = "top",
        tmargin = 2,
        flow = "vertical",

        refreshDocument = function(element, doc)
            if doc ~= nil then
                m_doc = doc
            end
        end,

        --Dropping items: itemLinkDropFindEditor is fired down the document
        --shell to find this editor; itemLinkDropPlace is then fired at it
        --every frame of the drag with {items = the dragged items}. It shows
        --the drop caret and reports where the drop goes (result.pos, a byte
        --offset, nil when the editor has no layout).
        itemLinkDropFindEditor = function(element, result)
            result.editor = element
        end,
        itemLinkDropPlace = function(element, result)
            if editInput == nil or not editInput.valid then
                return
            end
            local text = editInput.text or ""
            result.pos = DropPosition(text, RichItemLink.DropIsInline(result.items))
            ShowDropCaret(result.pos)
        end,
        itemLinkDropEnd = function(element)
            ShowDropCaret(nil)
            m_dropIslands = nil
        end,

        --Items dropped on the document while it is being edited go in at pos
        --(a byte offset from itemLinkDropPlace), or at the cursor without
        --one: journal entry links inline, tags on lines of their own. Firing
        --"edit" lets autosave pick it up.
        insertItemLinks = function(element, items, pos)
            local markup = RichItemLink.MarkupForDrop(m_doc, items)
            if #markup == 0 then
                return
            end
            local parts = {}
            local allInline = true
            for _, entry in ipairs(markup) do
                parts[#parts + 1] = entry.text
                allInline = allInline and entry.inline
            end

            local text = editInput.text or ""
            local caret = math.max(0, math.min(pos or editInput.caretPosition or #text, #text))
            local before = text:sub(1, caret)
            local after = text:sub(caret + 1)
            local insert
            if allInline then
                insert = table.concat(parts, " ")
            else
                insert = table.concat(parts, "\n")
                if before ~= "" and before:sub(-1) ~= "\n" then
                    insert = "\n" .. insert
                end
                if after:sub(1, 1) ~= "\n" then
                    insert = insert .. "\n"
                end
            end
            local newCaret = caret + #insert
            if not allInline and after:sub(1, 1) == "\n" then
                --past the tags' line, so it shows as cards rather than
                --revealed source (the caret's line always shows raw).
                newCaret = newCaret + 1
            end
            editInput:SetTextAndCaret(newCaret, before .. insert .. after)
            editInput:FireEvent("edit")
        end,

        --A card dragged within this document (RichItemLink.lua) moves its
        --line to pos, a byte offset from itemLinkDropPlace. Tags snap to a
        --line's start or end there, so pos names the line it goes in front of.
        moveItemLink = function(element, move, pos)
            if pos == nil or editInput == nil or not editInput.valid then
                return
            end
            local text = editInput.text or ""
            pos = math.max(0, math.min(pos, #text))
            local _, newlines = text:sub(1, pos):gsub("\n", "")
            local at = newlines + 1
            if pos > 0 and text:sub(pos, pos) ~= "\n" then
                --at the end of a line: in front of the next one.
                at = at + 1
            end

            local lines = string.split_allow_duplicates(text, "\n")
            local movedAt = RichItemLink.MoveTagLine(m_doc, lines, move, at)
            if movedAt == nil then
                return
            end
            local newText = table.concat(lines, "\n")
            --the caret goes to the line after the card, so the card shows as
            --a card rather than revealed source (the caret's line shows raw).
            local caret = 0
            for i = 1, movedAt do
                caret = caret + #lines[i] + 1
            end
            editInput:SetTextAndCaret(math.min(caret, #newText), newText)
            editInput:FireEvent("edit")
        end,

        toolbar,
        editorWrap,

        gui.Panel{
            width = "100%",
            height = 1,
            bgimage = "panels/square.png",
            bgcolor = "#ffffff26",
        },

        m_annotationsPanel,
    }

    return resultPanel
end

--The journal has exactly one editor: the seamless single-surface one above.
--This override exists because CustomDocument:EditPanel is the polymorphic
--entry point the document system calls (DocumentSystem.lua); SeamlessEditPanel
--stays separately named because the dev test harness drives it directly.
function MarkdownDocument:EditPanel(args)
    return self:SeamlessEditPanel(args)
end

function MarkdownDocument:MatchesSearch(search)
    if string.find(string.lower(self:GetTextContent()), search, 1, true) then
        return true
    end

    return false
end

--Register each plain document type as a "New Document" creation option, so
--the creation menu doubles as the type palette (each option shows its type
--icon and pre-sets docType). Functional subtypes (montage/negotiation) keep
--their own creation paths. The "narration" option retains the legacy
--"markdown" id for back-compat.
for _, docTypeId in ipairs({ "note", "narration", "exploration", "combat", "location", "npc" }) do
    local info = CustomDocument.docTypeInfo[docTypeId]
    CustomDocument.Register {
        id = docTypeId == "narration" and "markdown" or docTypeId,
        text = "New " .. info.text,
        docType = docTypeId,
        icon = info.icon,
        create = function()
            return MarkdownDocument.new {
                content = "",
                annotations = {},
                docType = docTypeId,
            }
        end,
    }
end

local g_markdownSamples = {
    "# Title", "*italics*", "**bold**", "__underline__", "~~strike~~",
    [[* point 1
* point 2
* point 3]],
    "{hidden from players}",
    "{#redacted from players}",
    "{!revealed to players}",

    "Before divider\n---\nAfter divider",

    [[|Disarm the Scythe Trap: Agility Test
|The hero triggers the trap.
|The hero fails to disarm the trap, but doesn't trigger it.
|The hero disarms the trap.]],

    '<color=red>Red Text</color>',
    "Interest: [[##--]]",

    "[[image]]",
    "[[sound]]",

}

MarkdownReferenceTooltip = function()
    --The sample image and sound are assets in each white label's own cloud:
    --the Codex's are a Draw Steel hero and DS_OpenDoor.wav, DMHub's a core
    --portrait ("Dwarf - Explorer") and "Dungeon Door 1".
    local mcdm = dmhub.whiteLabel == "mcdm"
    local annotations = {
        image = RichImage.new {
            image = cond(mcdm, "98fa8fcd-5a62-4736-924d-0753b2900b2e", "-MDitJx9y5VJr1d9EfiT"),
            --about 134 px wide either way (896 px and 400 px source widths).
            uiscale = cond(mcdm, 0.15, 0.33),
        },
        sound = RichAudio.new{
            sound = cond(mcdm, "f6bc62cc-7225-48cf-b719-b86280ea198d", "47683b26-07d2-4c1b-a347-299c26e43a70"),
        },
    }

    local resultPanel

    local children = {}

    children[#children + 1] = gui.TableRow {
        classes = {"markdownRefRow", "bordered"},
        width = "100%",
        height = "auto",

        gui.Panel {
            width = "50%",
            height = "auto",
            pad = 6,
            gui.Label {
                classes = { "bold" },
                fontSize = CustomDocument.ScaleFontSize(24),
                width = "100%",
                height = "auto",
                text = "You Type",
            },
        },

        gui.Panel {
            width = "50%",
            height = "auto",
            pad = 6,
            gui.Label {
                classes = { "bold" },
                fontSize = CustomDocument.ScaleFontSize(24),
                width = "100%",
                height = "auto",
                text = "You See",
            },
        },
    }

    for _, sample in ipairs(g_markdownSamples) do
        local doc = MarkdownDocument.new {
            content = sample,
            annotations = annotations,
        }
        children[#children + 1] = gui.TableRow {
            classes = {"markdownRefRow", "bordered"},
            width = "100%",
            height = "auto",
            gui.Panel {
                width = "50%",
                height = "auto",
                pad = 6,
                gui.Label {
                    classes = { "monospace" },
                    width = "100%",
                    height = "auto",
                    text = string.format("<noparse>%s</noparse>", sample),
                    fontSize = CustomDocument.ScaleFontSize(14),
                    textAlignment = "topleft",
                },
            },
            gui.Panel {
                width = "50%",
                height = "auto",
                pad = 6,
                doc:DisplayPanel {
                    width = "100%-24",
                    vscroll = false,
                    height = "auto",
                },
            }
        }
    end

    local t = gui.Table {
        width = "100%",
        height = "auto",
        halign = "left",
        valign = "top",
        flow = "vertical",
        children = children,
    }

    local panel = gui.Panel {
        width = "100%",
        height = "auto",
        flow = "horizontal",
        t,
    }

    resultPanel = gui.TooltipFrame(panel, {
        halign = "right",
        width = 1100,
        height = "auto",
    })

    resultPanel:MakeNonInteractiveRecursive()

    return resultPanel
end
