local mod = dmhub.GetModLoading()

--BEShelf: the column of blocks that can be added, beside the page. Drag a
--row onto the page, or click it to add the block where it fits. The host
--decides what the shelf lists: by category, or by the kind of list.

local T = UIText.T

--- @class BEShelf
BEShelf = {}

--- The line under the search box that says where a clicked block will go.
--- @return Panel
local function HintLabel()
    return gui.Label{
        classes = {"beShelfHint"},
        text = T("blockeditor.shelf.hint"),
        interactable = false,
        cursorChanged = function(element, cursor)
            if cursor == nil then
                element.text = T("blockeditor.shelf.hint")
            elseif cursor.afterUid ~= nil then
                element.text = T("blockeditor.shelf.hint_after", { block = cursor.label or "" })
            else
                element.text = T("blockeditor.shelf.hint_end", { list = cursor.label or "" })
            end
        end,
    }
end

--- The shelf's search box.
--- @param search fun(text: string) told the words typed, lower case and trimmed
--- @return Panel
local function SearchBox(search)
    return gui.SearchInput{
        --the options replace SearchInput's own classes, so it is named again.
        classes = {"searchInput", "beShelfSearch"},
        placeholderText = T("blockeditor.search"),
        search = function(element, text)
            search(text or "")
        end,
    }
end

--- The blocks a shelf section lists: those that fit its kind of list (any
--- kind when fits is nil). A real host never lists stub blocks: they cannot be
--- saved, so dropping one would lose it.
--- @param fits string|nil
--- @param host BlockHost|nil
--- @return BlockDecl[]
local function BlocksFor(fits, host)
    local showStubs = host == nil or host.stub == true
    local result = {}
    for _, decl in ipairs(Block.All("block")) do
        --- @cast decl BlockDecl
        --a variant (BlockDecl.variantOf) is shown as the block it belongs to.
        if decl.shelf ~= false and (showStubs or not decl.stub) and decl.variantOf == nil then
            --its variants' lists count too ("Deal damage" goes in a tier as well).
            if fits == nil or Block.Fits(decl, fits) then
                result[#result + 1] = decl
            end
        end
    end
    return result
end

--- One shelf row: grip, glyph and the block's name.
--- @param decl BlockDecl
--- @return Panel
local function BlockRow(decl)
    local children = {
        gui.Panel{ classes = {"beGrip", "beShelfGrip"}, interactable = false },
    }
    local glyph = BEStyles.Glyph(decl.group)
    if glyph ~= nil then
        glyph:SetClass("beShelfGlyph", true)
        children[#children + 1] = glyph
    end
    children[#children + 1] = gui.Label{
        classes = {"beShelfName"},
        text = decl.label,
        interactable = false,
    }
    return gui.Panel{
        classes = {"beShelfRow", BEStyles.GroupClass(decl.group)},
        --the old ability editor's names find it too ("purge ongoing effects").
        data = { block = decl.id, name = string.lower(decl.label) .. " " .. table.concat(Block.OldEditorNames(decl), " ") },
        children = children,
        draggable = true,
        --the row stays put; the ghost made in BeginDrag is what moves.
        dragMove = false,
        dragThreshold = 4,
        beginDrag = function(element)
            BEStack.BeginDrag(element, { blockId = element.data.block })
        end,
        click = function(element)
            if not BEStack.JustDragged() then
                BEStack.Append(element, element.data.block)
            end
        end,
        linger = function(element)
            if decl.desc ~= nil then
                BlockEditor.Tooltip(decl.desc)(element)
            end
        end,
        shelfSearch = function(element, text)
            element:SetClass("collapsed", text ~= "" and string.find(element.data.name, text, 1, true) == nil)
        end,
        --with an insertion cursor, a block that cannot go there keeps its colour, outlined dashed.
        cursorChanged = function(element, cursor)
            element:SetClass("beNoFit", cursor ~= nil and not Block.Fits(decl, cursor.kind))
        end,
    }
end

----------------------------------------------------------------------------
-- The shelf with categories: a search, then "Common" (the host's most-used
-- blocks) or, while adding into another kind of list, only what fits there,
-- then every category as a row that opens in place.
----------------------------------------------------------------------------

--- The host's categories with their blocks found. A shelf block the host does
--- not list joins the category of its colour group, else a last "Other".
--- @param host BlockHost
--- @return {title: string, group: string, decls: BlockDecl[]}[]
local function Categories(host)
    local result = {}
    local listed = {}
    local byGroup = {}
    for _, category in ipairs(host.shelfCategories or {}) do
        local entry = { title = category.title, group = category.group, decls = {} }
        for _, blockId in ipairs(category.blocks or {}) do
            local decl = Block.GetBlock(blockId)
            if decl ~= nil and decl.shelf ~= false and not decl.stub and decl.variantOf == nil and not listed[blockId] then
                entry.decls[#entry.decls + 1] = decl
                listed[blockId] = true
            end
        end
        result[#result + 1] = entry
        byGroup[category.group] = byGroup[category.group] or entry
    end
    local other = { title = T("blockeditor.shelf.other"), group = "advanced", decls = {} }
    for _, decl in ipairs(BlocksFor(nil, host)) do
        if not listed[decl.id] then
            listed[decl.id] = true
            local entry = byGroup[decl.group] or other
            entry.decls[#entry.decls + 1] = decl
        end
    end
    if #other.decls > 0 then
        result[#result + 1] = other
    end
    return result
end

--- Builds the shelf column for a host with categories.
--- @param host BlockHost
--- @return Panel
local function CategoryShelf(host)
    local categories = Categories(host)
    local query = ""
    --- @type string|nil the category whose blocks are showing
    local openCategory = nil
    --- @type BECursor|nil
    local cursor = nil
    local showElsewhere = false
    --sections folded by their header's caret ("common", "categories"); kept across redraws.
    local folded = {}

    --- @type Panel
    local list
    local Rebuild

    --- A row for a block, faded when it cannot go where the cursor is.
    local function Row(decl, kind)
        local row = BlockRow(decl)
        row:SetClass("beNoFit", cursor ~= nil and not Block.Fits(decl, kind))
        return row
    end

    --- A section's title and rule, as the page draws them. With a key, its
    --- caret folds the section away and opens it again.
    --- @return boolean open whether the section's rows should be drawn
    local function Header(children, title, count, key)
        local header, rule = BEStyles.SectionHeader{
            title = title,
            count = count,
            shelf = true,
            press = key ~= nil and function(element)
                folded[key] = not folded[key]
                Rebuild()
            end or nil,
        }
        if key ~= nil and folded[key] then
            header.children[1].selfStyle.rotate = 90
        end
        children[#children + 1] = header
        children[#children + 1] = rule
        return key == nil or not folded[key]
    end

    Rebuild = function()
        local children = {}
        local kind = cursor ~= nil and cursor.kind or BEState.DEFAULT_KIND
        if query ~= "" then
            --a search lists every block whose name (first), hover text or search words match.
            local named, described = {}, {}
            for _, category in ipairs(categories) do
                for _, decl in ipairs(category.decls) do
                    if string.find(string.lower(decl.label), query, 1, true) ~= nil then
                        named[#named + 1] = decl
                    elseif string.find(string.lower((decl.desc or "") .. " " .. (decl.search or "") .. " " .. table.concat(Block.OldEditorNames(decl), " ")), query, 1, true) ~= nil then
                        described[#described + 1] = decl
                    end
                end
            end
            local count = #named + #described
            local title = T("blockeditor.shelf.no_results")
            if count > 0 then
                title = T("blockeditor.shelf.results")
            end
            Header(children, title, tostring(count))
            for _, decl in ipairs(named) do
                children[#children + 1] = Row(decl, kind)
            end
            for _, decl in ipairs(described) do
                children[#children + 1] = Row(decl, kind)
            end
            list.children = children
            return
        end

        if kind == BEState.DEFAULT_KIND then
            --Common: the host's most-used blocks; those that only go in other
            --lists (e.g. a result inside another block) wait behind a toggle.
            local here, elsewhere = {}, {}
            for _, blockId in ipairs(host.shelfCommon or {}) do
                local decl = Block.GetBlock(blockId)
                if decl ~= nil and decl.shelf ~= false and not decl.stub and decl.variantOf == nil then
                    if Block.Fits(decl, BEState.DEFAULT_KIND) then
                        here[#here + 1] = decl
                    else
                        elsewhere[#elsewhere + 1] = decl
                    end
                end
            end
            local open = Header(children, T("blockeditor.shelf.common"), tostring(#here), "common")
            for _, decl in ipairs(open and here or {}) do
                children[#children + 1] = Row(decl, kind)
            end
            if open and #elsewhere > 0 then
                --"Only inside <list>" when they all go in one kind of list; the host supplies its name.
                local where = nil
                for _, decl in ipairs(elsewhere) do
                    local listKind = (decl.fits or {})[1]
                    local name = listKind ~= nil and (host.listNames or {})[listKind] or nil
                    if name == nil or (where ~= nil and where ~= name) then
                        where = false
                        break
                    end
                    where = where or name
                end
                local moreText
                if type(where) == "string" then
                    local words = { count = #elsewhere, list = where }
                    moreText = T("blockeditor.shelf.only_in", words)
                    if showElsewhere then
                        moreText = T("blockeditor.shelf.only_in_open", words)
                    end
                else
                    local words = { count = #elsewhere }
                    moreText = T("blockeditor.shelf.elsewhere", words)
                    if showElsewhere then
                        moreText = T("blockeditor.shelf.elsewhere_open", words)
                    end
                end
                children[#children + 1] = gui.Label{
                    classes = {"beShelfMore"},
                    text = moreText,
                    press = function(element)
                        showElsewhere = not showElsewhere
                        Rebuild()
                    end,
                }
                if showElsewhere then
                    for _, decl in ipairs(elsewhere) do
                        children[#children + 1] = BlockRow(decl)
                    end
                end
            end
        else
            --the cursor is in another kind of list: only what fits there, in category order.
            local fitting = {}
            for _, category in ipairs(categories) do
                for _, decl in ipairs(category.decls) do
                    if Block.Fits(decl, kind) then
                        fitting[#fitting + 1] = decl
                    end
                end
            end
            local open = Header(children, T("blockeditor.shelf.adding", { list = cursor ~= nil and cursor.label or "" }), tostring(#fitting), "common")
            for _, decl in ipairs(open and fitting or {}) do
                children[#children + 1] = Row(decl, kind)
            end
        end

        --every category as one compact row; one opens at a time, in place.
        local categoriesOpen = Header(children, T("blockeditor.shelf.categories"), nil, "categories")
        local grid = {}
        for _, category in ipairs(categoriesOpen and categories or {}) do
            if #category.decls > 0 then
                local open = openCategory == category.title
                grid[#grid + 1] = gui.Panel{
                    classes = {"beShelfCat", open and "selected" or nil},
                    press = function(element)
                        openCategory = (openCategory ~= category.title) and category.title or nil
                        Rebuild()
                    end,
                    gui.Panel{ classes = {"beShelfSwatch", BEStyles.GroupClass(category.group)}, interactable = false },
                    gui.Label{ classes = {"beShelfCatName"}, text = category.title, interactable = false },
                    gui.Label{ classes = {"beShelfCatCount"}, text = tostring(#category.decls), interactable = false },
                }
                if open then
                    local rows = {}
                    for _, decl in ipairs(category.decls) do
                        rows[#rows + 1] = Row(decl, kind)
                    end
                    grid[#grid + 1] = gui.Panel{ classes = {"beShelfCatOpen"}, children = rows }
                end
            end
        end
        children[#children + 1] = gui.Panel{ classes = {"beShelfCatGrid"}, children = grid }
        list.children = children
    end

    list = gui.Panel{
        classes = {"beShelfList"},
        vscroll = true,
    }
    Rebuild()

    return gui.Panel{
        classes = {"beShelfColumn"},
        --the insertion cursor moved: Common becomes "Adding to <list>" while it is in another kind of list.
        cursorChanged = function(element, newCursor)
            cursor = newCursor
            Rebuild()
        end,
        SearchBox(function(text)
            query = text
            Rebuild()
        end),
        HintLabel(),
        list,
    }
end

--- Builds the shelf column for a host.
--- @param host BlockHost|nil
--- @return Panel
function BEShelf.Create(host)
    if host ~= nil and host.shelfCategories ~= nil then
        return CategoryShelf(host)
    end
    local sections = host ~= nil and host.shelfSections or nil
    if sections == nil or #sections == 0 then
        sections = { { title = T("blockeditor.shelf.blocks"), fits = BEState.DEFAULT_KIND } }
    end

    local children = {}
    for _, section in ipairs(sections) do
        local decls = BlocksFor(section.fits, host)
        local rows = {}
        for _, decl in ipairs(decls) do
            rows[#rows + 1] = BlockRow(decl)
        end
        --- @type Panel the section's rows, which its caret folds away
        local body = gui.Panel{
            classes = {"beShelfSection", section.folded and "collapsed" or nil},
            children = rows,
        }
        local header, rule = BEStyles.SectionHeader{
            title = section.title,
            count = tostring(#decls),
            shelf = true,
            press = function(element)
                local folded = not body:HasClass("collapsed")
                body:SetClass("collapsed", folded)
                element.children[1].selfStyle.rotate = folded and 90 or 0
            end,
        }
        if section.folded then
            header.children[1].selfStyle.rotate = 90
        end
        children[#children + 1] = header
        children[#children + 1] = rule
        children[#children + 1] = body
    end

    local list = gui.Panel{
        classes = {"beShelfList"},
        vscroll = true,
        children = children,
    }

    return gui.Panel{
        classes = {"beShelfColumn"},
        SearchBox(function(text)
            list:FireEventTree("shelfSearch", text)
        end),
        HintLabel(),
        list,
    }
end
