local mod = dmhub.GetModLoading()

local function track(eventType, fields)
    if dmhub.GetSettingValue("telemetry_enabled") == false then
        return
    end
    fields.type = eventType
    fields.userid = dmhub.userid
    fields.gameid = dmhub.gameid
    fields.version = dmhub.version
    analytics.Event(fields)
end

local AddButton = function(options)
	local args = {
		classes = {"addButton", "sizeL"},
		halign = "right",
		valign = "top",
	}

	if options.classes ~= nil then
		for _,c in ipairs(options.classes) do
			args.classes[#args.classes+1] = c
		end
		options.classes = nil
	end

	for k,v in pairs(options) do
		args[k] = v
	end

	return gui.Button(args)
end

local function FindFeaturePathInObject(feature, obj, path)
	if obj == feature then
		return true
	end

	for k,v in pairs(obj) do
		if v == feature then
			path[#path+1] = k
			return true
		end

		if type(v) == "table" and #path < 16 then
			path[#path+1] = k
			local result = FindFeaturePathInObject(feature, v, path)
			if result then
				return result
			end

			path[#path] = nil
		end
	end

	return false
end

--given a feature, finds the path within our assets hierarchy to that feature.
--returns the path, the tableid and the key of the specific object.
local function FindFeaturePath(feature)
	local path = {}
	local tables = dmhub.GetTableTypes()
	for i,tableid in ipairs(tables) do
		local t = dmhub.GetTable(tableid) or {}
		path[#path+1] = tableid
		for key,obj in unhidden_pairs(t) do
			if (not string.starts_with(key, "_tmp")) and type(obj) == "table" then
				path[#path+1] = key

				local result = FindFeaturePathInObject(feature, obj, path)
				if result then
					return path, tableid, key
				end
				path[#path] = nil
			end		
		end
		path[#path] = nil
	end

	return nil
end

local function FindFeatureFromPath(path)
	local t = dmhub.GetTable(path[1]) or {}
	local obj = t[path[2]]
	for i=3,#path do
		if obj == nil or type(obj) ~= "table" then
			return nil
		end

        if string.starts_with(path[i], "_tmp") then
            return nil
        end

		obj = rawget(obj,path[i])
	end

	return obj
end

local g_recentFeatureEdits = {}



local LibraryStyles = {
	{
		classes = {'mainContentPanel'},
		width = 1200,
		height = '95%',
		halign = 'left',
		flow = 'vertical',
		pad = 20,
	},
	{
		classes = {'label'},
		color = 'white',
		fontSize = 22,
		width = 'auto',
		height = 'auto',
	},
	{
		classes = {"formLabel"},
		width = 240,
		textAlignment = "left",
	},
	{
		classes = {'input'},
		width = 200,
		height = 26,
		fontSize = 18,
		color = 'white',
	},
	{
		classes = {'formPanel'},
		flow = 'horizontal',
		width = 'auto',
		height = 'auto',
		halign = 'left',
		vmargin = 2,
	},
}

--- @class CompendiumPermission: GameType
--- @field new fun(o?: table): CompendiumPermission
--- @field id string Key of this row in its data table; SetAndUploadTableItem sets it.
CompendiumPermission = RegisterGameType("CompendiumPermission")

function CompendiumPermission.TranslateKey(key)
	return string.gsub(key, " ", "_")
end
CompendiumPermission.name = "Compendium Permission"
CompendiumPermission.tableName = "compendiumPermissions"
CompendiumPermission.visible = true

-- Shared per-entry match test for the compendium left menu and its page lists.
-- `needle` must already be normalised (Search.Normalize). A menu category
-- (contentType set) matches if its label or any row in its table matches; a
-- single row (tableName+key) matches if the item, the table name, or the label
-- matches. Empty needle matches everything (so clearing restores the list).
-- One keystroke fans out to several independent sweeps of the same tables
-- (menu rows, section headings, the "All results (N)" counter, the aggregated
-- view, the page summary). Memoise MatchKeys per (needle, contentType) so each
-- table is walked once per needle; the short TTL keeps results fresh across
-- edits without needing invalidation hooks.
-- Forward-declared so LibraryPanel's context-search provider (above its
-- definition) can singularise category labels for its result chips. Assigned
-- to the real implementation further down the file.
local CompendiumTypeLabel

local m_matchKeysCache = {needle = nil, time = 0, keys = {}}
local function MatchKeysCached(contentType, needle)
	local now = os.clock()
	if m_matchKeysCache.needle ~= needle or now - m_matchKeysCache.time > 1 then
		m_matchKeysCache = {needle = needle, time = now, keys = {}}
	end
	local cached = m_matchKeysCache.keys[contentType]
	if cached == nil then
		cached = Search.MatchKeys(dmhub.GetTable(contentType) or {}, needle)
		m_matchKeysCache.keys[contentType] = cached
	end
	return cached
end

-- Name-only sibling of MatchKeysCached. The global "compendium-content" provider
-- matches on the entry NAME only (deliberately narrower than the deep, all-fields
-- MatchKeysCached), so it needs its own per-needle memo. Without this the provider
-- re-walked every content table on each keystroke -- and again on every 0.2s
-- async-PDF poll for the same unchanged needle. Same 1s TTL / single-needle shape
-- as MatchKeysCached above.
local m_nameMatchCache = {needle = nil, time = 0, keys = {}}
local function NameMatchKeysCached(contentType, needle)
	local now = os.clock()
	if m_nameMatchCache.needle ~= needle or now - m_nameMatchCache.time > 1 then
		m_nameMatchCache = {needle = needle, time = now, keys = {}}
	end
	local cached = m_nameMatchCache.keys[contentType]
	if cached == nil then
		cached = {}
		local t = dmhub.GetTable(contentType)
		if t ~= nil then
			for k,v in unhidden_pairs(t) do
				local name = (type(v) == "table" and rawget(v, "name")) or nil
				if type(name) == "string" and Search.MatchesText(name, needle) then
					cached[#cached+1] = k
				end
			end
		end
		m_nameMatchCache.keys[contentType] = cached
	end
	return cached
end

local function CompendiumEntryMatches(options, needle)
	if needle == "" then
		return true
	end
	if options.text ~= nil and Search.MatchesText(options.text, needle) then
		return true
	end
	if options.contentType ~= nil then
		return #MatchKeysCached(options.contentType, needle) > 0
	elseif options.tableName ~= nil and options.key ~= nil then
		local item = (dmhub.GetTable(options.tableName) or {})[options.key]
		if item ~= nil and Search.MatchesObject(item, needle) then
			return true
		end
		if Search.MatchesText(options.tableName, needle) then
			return true
		end
	end
	return false
end

-- Number of matching rows inside a category's table, for the menu count badge.
-- Returns nil for entries that are not enumerable categories.
local function CompendiumCategoryMatchCount(options, needle)
	if options.contentType == nil then
		return nil
	end
	return #MatchKeysCached(options.contentType, needle)
end

local CreateListHeading = function(options)
	return gui.Label{
		text = options.text,
		hmargin = 3,
		fontSize = 22,
		classes = {'list-item', 'list-heading', 'hideOnSearchMismatch'},
		bold = true,

		-- On an active filter a section heading stays only if its own text or
		-- any category beneath it matches; otherwise it collapses so empty
		-- sections do not leave orphan headers. Clearing restores it.
		searchCompendium = function(element, text)
			local needle = Search.Normalize(text)
			if needle == "" then
				element:SetClass("searching", false)
				element:SetClass("matchSearch", false)
				return
			end

			element:SetClass("searching", true)

			local match = Search.MatchesText(options.text, needle)
			if not match and options.matchOptions ~= nil then
				for _,opt in ipairs(options.matchOptions) do
					if CompendiumEntryMatches(opt, needle) then
						match = true
						break
					end
				end
			end

			element:SetClass("matchSearch", match)
		end,
	}
end

local function generateDuplicateName(name)
    -- Check if the name ends with "(number)"
    local base, num = string.match(name, "^(.-)%s%((%d+)%)$")
    
    if base and num then
        -- If it matches, increment the number and return
        return base .. " (" .. (tonumber(num) + 1) .. ")"
    else
        -- Otherwise, simply append "(1)" to the name and return
        return name .. " (1)"
    end
end

--Sort for a list of group headings and rows. Headings set data.group and
--data.isHeading; rows set data.group and data.sortName. Sorts by group,
--then the heading first, then rows by name. Rows with no group sort by name.
local function SortGroupedList(a, b)
    local da, db = a.data, b.data
    if da.group ~= db.group then
        return da.group < db.group
    end
    if da.isHeading ~= db.isHeading then
        return da.isHeading == true
    end
    return (da.sortName or "") < (db.sortName or "")
end

local CreateListItem = function(options)

    local m_search = nil

	local collapsed = nil

	if options.tableName ~= nil and options.key ~= nil then
		local table = dmhub.GetTable(options.tableName)
		local item = table[options.key]
		if (not options.obliterateOnDelete) and item:try_get("hidden") then
			collapsed = cond(dmhub.GetSettingValue("showdeleted"), "deleted", "collapsed")

		end
	end

	local modificationsPanel = nil
	if options.modified then
		local think = nil
		local thinkTime = nil

		if type(options.modified) == "function" then
			thinkTime = 0.5
			think = function(element)
				element.selfStyle.opacity = cond(options.modified(), 1, 0)
			end
		end

		modificationsPanel = gui.Panel{
			bgimage = "icons/icon_tool/icon_tool_79.png",
			bgcolor = "white",
			width = 16,
			height = 16,
			halign = "right",
			valign = "center",
			hmargin = 40,
			think = think,
			thinkTime = thinkTime,
		}

		modificationsPanel:FireEvent("think")
	end

	local permissionPanel = nil
	if options.permissionKey ~= nil then
		local permissionsTable = dmhub.GetTable(CompendiumPermission.tableName) or {}
		local visible = permissionsTable[options.permissionKey] == nil or permissionsTable[options.permissionKey].visible
		if permissionsTable[options.permissionKey] ~= nil then
			print("VISIBLE:: ", permissionsTable[options.permissionKey].visible, "from", options.permissionKey)
		end
		permissionPanel = gui.Panel{
			bgimage = cond(visible, "ui-icons/eye.png", "ui-icons/eye-closed.png"),
			bgcolor = "white",
			width = 16,
			height = 16,
			halign = "right",
			valign = "center",
			hmargin = 20,
			linger = function(element)
				gui.Tooltip(cond(visible, "Visible to Players", "Hidden from Players"))(element)
			end,
			press = function(element)
				local permissionsTable = dmhub.GetTable(CompendiumPermission.tableName) or {}
				local entry = permissionsTable[options.permissionKey]
				if entry == nil then
					entry = CompendiumPermission.new{
						id = options.permissionKey,
					}
				end

				entry.visible = not entry.visible
				visible = entry.visible
				dmhub.SetAndUploadTableItem(CompendiumPermission.tableName, entry)

				element.bgimage = cond(entry.visible, "ui-icons/eye.png", "ui-icons/eye-closed.png")
			end,
		}
	end

    local importedPanel = nil
    local importedClass = nil
    if options.imported then
        importedClass = "imported"
        importedPanel = gui.Label{
            text = "Imported",
            halign = "right",
            valign = "center",
            rmargin = 16,
            color = "#999999",
            fontSize = 10,
            width = "auto",
            height = "auto",
        }
    end

	local lockPanel = nil
	if options.lock then
		lockPanel = gui.Panel{
			bgimage = "icons/icon_tool/icon_tool_30.png",
			bgcolor = "white",
			width = 16,
			height = 16,
			halign = "right",
			valign = "center",
			hmargin = 20,
		}
	end

	local newContentMarker = nil
	if options.contentType ~= nil then
		if module.HasNovelContent(options.contentType) then
			newContentMarker = gui.NewContentAlert{ x = -14 }
		end
	elseif options.tableName ~= nil and options.key ~= nil then
		if module.HasNovelContent(options.tableName) and module.GetNovelContent(options.tableName)[options.key] then
			newContentMarker = gui.NewContentAlert{ x = -14 }
		end
	end
	

	-- Menu categories show a "(N)" badge of how many rows match the active
	-- filter. Hidden when not searching or when the category matched only by
	-- name (count 0). Single-row entries do not get a badge.
	local countBadge = nil
	if options.contentType ~= nil then
		countBadge = gui.Label{
			classes = {'compendiumMatchCount', 'collapsed'},
			text = "",
			halign = "right",
			valign = "center",
			rmargin = 44,
			width = "auto",
			height = "auto",
		}
	end

	return gui.Label{
			bgimage = 'panels/square.png',
			text = options.text,
			classes = {'list-item', 'hideOnSearchMismatch', collapsed, importedClass},
            importedPanel,
			permissionPanel,
			lockPanel,
			modificationsPanel,
			countBadge,

			newContentMarker,

			data = {
				ord = options.ord,
				key = options.key,
                RepeatSearch = function(element)
                    if m_search ~= nil then
                        local libraryPanel = element:FindParentWithClass('library-panel')
                        if libraryPanel ~= nil then
                            local contentPanels = libraryPanel:GetChildrenWithClass('content-panel')
                            for _,cp in ipairs(contentPanels) do
                                cp:FireEventTree("searchCompendium", m_search)
                            end
                        end
                    end
                end,
			},
			events = {
				search = options.search,
                searchCompendium = function(element, text)
                    local needle = Search.Normalize(text)
                    m_search = needle
                    if needle == "" then
                        element:SetClass("searching", false)
                        element:SetClass("matchSearch", false)
                        if countBadge ~= nil then
                            countBadge:SetClass("collapsed", true)
                        end
                        return
                    end

                    element:SetClass("searching", true)

                    local match = CompendiumEntryMatches(options, needle)
                    element:SetClass("matchSearch", match)

                    if countBadge ~= nil then
                        local count = match and CompendiumCategoryMatchCount(options, needle) or 0
                        if count ~= nil and count > 0 then
                            countBadge.text = string.format("(%d)", count)
                            countBadge:SetClass("collapsed", false)
                        else
                            countBadge:SetClass("collapsed", true)
                        end
                    end
                end,
				create = function(element)
					if options.select then
						element:FireEvent("press")
					end
				end,
				press = function(element)
					element.popup = nil

					for i,child in ipairs(element.parent.children) do
						child:SetClass('selected', child == element)
					end

					if options.click then
						options.click(element)

                        element.data.RepeatSearch(element)

					end
				end,
				rightClick = function(element)
					if options.rightClick then
						options.rightClick(element)
					end

					local menuItems = {}
					if options.tableName ~= nil and options.key ~= nil then
						menuItems[#menuItems+1] = {
							text = "Duplicate",
							click = function()
								local table = dmhub.GetTable(options.tableName)
								local item = table[options.key]
								local newItem = DeepCopy(item)
								newItem.id = dmhub.GenerateGuid()
								newItem.name = generateDuplicateName(newItem.name)
								dmhub.SetAndUploadTableItem(options.tableName, newItem)

								element.popup = nil
							end,
						}

						menuItems[#menuItems+1] = {
							text = "Delete",
							click = function()
								local table = dmhub.GetTable(options.tableName)
								if options.obliterateOnDelete then
									dmhub.ObliterateTableItem(options.tableName, options.key)
								else
									local item = table[options.key]
									item.hidden = true
									dmhub.SetAndUploadTableItem(options.tableName, item)
									element:SetClass("collapsed", true)
								end

								element.popup = nil
							end,
						}

					end

					if #menuItems > 0 then
						element.popup = gui.ContextMenu{
							entries = menuItems,
						}
					end
				end,
			},
		}
end

mod.shared.CreateListItem = CreateListItem

local ShowPartyPanel = function(parentPanel)
	local partyPanel = Party.CreateEditor()
	local SetData = partyPanel.data.SetData

	---@type Panel
	local itemsListPanel = nil

	local partyItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local dataTable = dmhub.GetTable(Party.tableName) or {}
			local newDataItems = {}

			for k,item in pairs(dataTable) do
				newDataItems[k] = partyItems[k] or CreateListItem{
					tableName = Party.tableName,
					key = k,
					select = element.aliveTime > 0.2,
					click = function()
						SetData(Party.tableName, k)
					end,
				}

				newDataItems[k].text = item.name

				children[#children+1] = newDataItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			partyItems = newDataItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{
			click = function(element)
				dmhub.SetAndUploadTableItem(Party.tableName, Party.CreateNew())
			end,
		}
	}

	parentPanel.children = {leftPanel, partyPanel}
end

local ShowCurrencyPanel = function(parentPanel)
	local currencyPanel = Currency.CreateEditor()
	local SetData = currencyPanel.data.SetData

	---@type Panel
	local itemsListPanel = nil

	local currencyItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local dataTable = dmhub.GetTable(Currency.tableName) or {}
			local newDataItems = {}

			for k,item in pairs(dataTable) do
				newDataItems[k] = currencyItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = Currency.tableName,
					key = k,
					click = function()
						SetData(Currency.tableName, k)
					end,
				}

				newDataItems[k].text = item.name

				children[#children+1] = newDataItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			currencyItems = newDataItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{
			click = function(element)
				dmhub.SetAndUploadTableItem(Currency.tableName, Currency.CreateNew())
			end,
		}
	}

	parentPanel.children = {leftPanel, currencyPanel}
end

local ShowConditionsPanel = function(parentPanel)
	local conditionsPanel = CharacterCondition.CreateEditor()
	local SetData = conditionsPanel.data.SetData

	---@type Panel
	local itemsListPanel = nil

	local conditionsItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local conditionsTable = dmhub.GetTable(CharacterCondition.tableName) or {}
			local newConditionsItems = {}

			for k,item in pairs(conditionsTable) do
				newConditionsItems[k] = conditionsItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = CharacterCondition.tableName,
					key = k,
					click = function()
						SetData(CharacterCondition.tableName, k)
					end,
				}

				newConditionsItems[k].text = item.name

				children[#children+1] = newConditionsItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			conditionsItems = newConditionsItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				dmhub.SetAndUploadTableItem(CharacterCondition.tableName, CharacterCondition.CreateNew())
			end,
		}
	}

	parentPanel.children = {leftPanel, conditionsPanel}
end

local ShowDamageTypesPanel = function(parentPanel)
	local damageTypesPanel = DamageType.CreateEditor()
	local SetData = damageTypesPanel.data.SetData

	---@type Panel
	local itemsListPanel = nil

	local damageTypeItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local damageTypesTable = dmhub.GetTable(DamageType.tableName) or {}
			local newDamageTypeItems = {}

			for k,item in pairs(damageTypesTable) do
				newDamageTypeItems[k] = damageTypeItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = DamageType.tableName,
					key = k,
					click = function()
						SetData(DamageType.tableName, k)
					end,
				}

				newDamageTypeItems[k].text = item.name

				children[#children+1] = newDamageTypeItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			damageTypeItems = newDamageTypeItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				dmhub.SetAndUploadTableItem(DamageType.tableName, DamageType.CreateNew())
			end,
		}
	}

	parentPanel.children = {leftPanel, damageTypesPanel}
end

local ShowDamageFlagsPanel = function(parentPanel)
	local damageFlagsPanel = DamageFlag.CreateEditor()
	local SetDamageFlag = damageFlagsPanel.data.SetDamageFlag

	---@type Panel
	local itemsListPanel = nil

	local damageFlagItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local damageFlagsTable = dmhub.GetTable(DamageFlag.tableName) or {}
			local newDamageFlagItems = {}

			for k,item in pairs(damageFlagsTable) do
				newDamageFlagItems[k] = damageFlagItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = DamageFlag.tableName,
					key = k,
					click = function()
						SetDamageFlag(DamageFlag.tableName, k)
					end,
				}

				newDamageFlagItems[k].text = item.name

				children[#children+1] = newDamageFlagItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			damageFlagItems = newDamageFlagItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				dmhub.SetAndUploadTableItem(DamageFlag.tableName, DamageFlag.CreateNew())
			end,
		}
	}

	parentPanel.children = {leftPanel, damageFlagsPanel}
end

local ShowOngoingEffectsPanel = function(parentPanel, tableName)

	local ongoingEffectPanel = CharacterOngoingEffect.CreateEditor(nil, {tableName = tableName})
	local SetOngoingEffect = ongoingEffectPanel.data.SetOngoingEffect

    local createNew = function()
        return CharacterOngoingEffect.Create()
    end

    if tableName == "conditionRiders" then
        createNew = function()
            return ConditionRider.Create()
        end
    end

	local groupByCondition = (tableName == "conditionRiders")

	local itemsListPanel = nil

	local sectionHeadings = {}
	local ongoingEffectItems = {}
	local m_buildGeneration = 0
	local m_activeSearch = ""

	-- snapshot of the table keys observed by the previous refresh; nil until
	-- the panel's first refresh. Distinguishes "the table gained a new entry"
	-- (auto-select it) from "the row cache is just missing rows" (rebuild
	-- quietly).
	local m_knownKeys = nil

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		searchCompendium = function(element, text)
			-- rows created by later build chunks need the active filter applied
			m_activeSearch = text
		end,
		refreshAssets = function(element)
			m_buildGeneration = m_buildGeneration + 1
			local generation = m_buildGeneration

			-- gate against auto-selecting anything during the panel's opening
			-- build; captured once so late chunks agree with the first one
			local autoSelect = element.aliveTime > 0.2

			local children = {}
			local ongoingEffectTable = dmhub.GetTable(tableName) or {}
			local newOngoingEffectItems = {}

			local keys = table.keys(ongoingEffectTable)
			---@cast keys string[]

			local conditionsTable = dmhub.GetTable(CharacterCondition.tableName) or {}
			if groupByCondition then
				table.sort(keys, function(a,b)
					local ca = ongoingEffectTable[a]
					local cb = ongoingEffectTable[b]
					local conda = conditionsTable[ca.condition] or {name = "Ungrouped"}
					local condb = conditionsTable[cb.condition] or {name = "Ungrouped"}
					return conda.name < condb.name
				end)
			else
				-- rows are appended chunk by chunk, so keys must arrive pre-sorted;
				-- the old post-build children sort is equivalent (row.text = item.name)
				table.sort(keys, function(a,b)
					return (ongoingEffectTable[a].name or "") < (ongoingEffectTable[b].name or "")
				end)
			end

			local seenHeadings = {}
			local newSectionHeadings = {}

			-- Panels pay a per-panel layout cost under vscroll, so building a large
			-- table's rows in one frame freezes the app (~1.5s at 786 ongoing
			-- effects). Spread fresh builds across frames; when the reuse cache
			-- already covers the table (asset refresh while the page is open),
			-- build in a single pass exactly as before.
			local missing = 0
			for _,k in ipairs(keys) do
				if ongoingEffectItems[k] == nil then
					missing = missing + 1
				end
			end
			local chunkSize = #keys
			if missing > 120 then
				chunkSize = 80
				-- chunked build: headings cached from a previous build are
				-- not covered by the pending-row tail below, so they get
				-- orphan-destroyed once the first chunk drops them from
				-- children; create them fresh rather than reuse dead panels
				sectionHeadings = {}
			end

			-- Auto-select only when the table gained exactly one genuinely-new
			-- entry (the Add button / right-click Duplicate case). This must
			-- key off table membership, not the row cache: a refresh landing
			-- while a chunked build is in flight recreates rows whose keys the
			-- table already had, and select-on-create rebuilds the whole
			-- editor pane per row (a multi-minute stall at ~900 effects).
			local selectKey = nil
			local knownKeys = m_knownKeys
			m_knownKeys = {}
			for _,k in ipairs(keys) do
				m_knownKeys[k] = true
			end
			if knownKeys ~= nil then
				local newKey = nil
				local newKeyCount = 0
				for _,k in ipairs(keys) do
					if not knownKeys[k] then
						newKeyCount = newKeyCount + 1
						newKey = k
					end
				end
				if autoSelect and newKeyCount == 1 then
					selectKey = newKey
				end
				if missing > newKeyCount then
					-- rows lost to an interrupted build being rebuilt; recovery
					-- is cheap now, but leave a trace in the log in case a user
					-- reports a stall on this page again
					printf("OngoingEffect:: refresh recreating %d rows (%d new table entries), no mass auto-select", missing, newKeyCount)
				end
			end

			local index = 1
			local prioritized = false
			local needsSortOnComplete = false
			local function BuildChunk()
				if mod.unloaded or generation ~= m_buildGeneration or not element.valid then
					return
				end

				-- Deep-links open the page and then apply their filter, selecting
				-- the target row as soon as it exists; the filter therefore lands
				-- after the first synchronous chunk. Reorder the remaining keys
				-- matched-first so the wait is one chunk, not the whole stream.
				-- Unmatched rows are collapsed while filtering, so their late,
				-- out-of-order arrival is invisible; a final sort restores
				-- alphabetical order for when the filter clears.
				if (not prioritized) and (not groupByCondition) and m_activeSearch ~= "" and index <= #keys then
					prioritized = true
					local needle = Search.Normalize(m_activeSearch)
					if needle ~= "" then
						local matched, unmatched = {}, {}
						for i = index, #keys do
							local k = keys[i]
							if Search.MatchesObject(ongoingEffectTable[k], needle) or Search.MatchesText(k, needle) then
								matched[#matched+1] = k
							else
								unmatched[#unmatched+1] = k
							end
						end
						if #matched > 0 and #unmatched > 0 then
							for i = index, #keys do
								local j = i - index + 1
								keys[i] = (j <= #matched) and matched[j] or unmatched[j - #matched]
							end
							needsSortOnComplete = true
						end
					end
				end

				local target = math.min(index + chunkSize - 1, #keys)
				local newRows = {}
				while index <= target do
					local k = keys[index]
					local item = ongoingEffectTable[k]
					if groupByCondition then
						local condition = conditionsTable[item.condition] or {name = "Ungrouped"}
						if not seenHeadings[condition.name] then
							seenHeadings[condition.name] = true

							local heading = sectionHeadings[condition.name] or gui.Label{
								text = condition.name,
								fontSize = 20,
								bold = true,
								width = "auto",
								height = "auto",
								lmargin = 4,
							}

							newSectionHeadings[condition.name] = heading
							children[#children+1] = heading
						end
					end

					local row = ongoingEffectItems[k] or CreateListItem{
						select = (k == selectKey),
						tableName = tableName,
						key = k,
						click = function()
							SetOngoingEffect(k)
						end,
					}
					row.text = item.name
					newOngoingEffectItems[k] = row
					-- commit to the cache immediately so a refresh that
					-- interrupts this build reuses the rows instead of
					-- recreating them all
					ongoingEffectItems[k] = row
					children[#children+1] = row
					newRows[#newRows+1] = row

					index = index + 1
				end

				if index <= #keys then
					-- Mid-build, keep cached rows for the unprocessed keys
					-- appended after the processed rows: a panel dropped from
					-- children is orphan-destroyed at end of frame, so a
					-- cached row must never leave children while a later
					-- chunk still intends to reuse it. keys are pre-sorted,
					-- so processed rows followed by pending cached rows in
					-- key order is already in display order.
					local combined = {}
					for _,c in ipairs(children) do
						combined[#combined+1] = c
					end
					for i = index, #keys do
						local pendingRow = ongoingEffectItems[keys[i]]
						if pendingRow ~= nil then
							combined[#combined+1] = pendingRow
						end
					end
					element.children = combined
				else
					element.children = children
				end

				if m_activeSearch ~= "" then
					for _,row in ipairs(newRows) do
						row:FireEvent("searchCompendium", m_activeSearch)
					end
				end

				if index <= #keys then
					dmhub.Schedule(0.01, BuildChunk)
				else
					sectionHeadings = newSectionHeadings
					ongoingEffectItems = newOngoingEffectItems
					if needsSortOnComplete then
						table.sort(children, function(a,b) return (a.text or "") < (b.text or "") end)
						element.children = children
					end
				end
			end

			BuildChunk()
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
                local newEffect
                if tableName == "conditionRiders" then
                    newEffect = ConditionRider.Create()
                else
                    newEffect = CharacterOngoingEffect.Create()
                end 
				dmhub.SetAndUploadTableItem(tableName, newEffect)
			end,
		}
	}

	local scrollablePanel = gui.Panel{
		height = "90%",
		width = 1200,
		vscroll = true,
		ongoingEffectPanel,
	}

	parentPanel.children = {leftPanel, scrollablePanel}

end

local ShowCustomAttributesPanel = function(parentPanel)

	local attrPanel = gui.Panel{
		width = 1200,
		height = "100%",
		halign = "left",
		flow = "vertical",
		pad = 20,
		borderBox = true,
	}

	local SetAttribute = function(attrid)
		local attrTable = dmhub.GetTable(CustomAttribute.tableName) or {}
		local attr = attrTable[attrid]

		attrPanel.children = {
			attr:GenerateEditor{
				change = function(element)
					dmhub.SetAndUploadTableItem(CustomAttribute.tableName, attr)
				end,
			}
		}

	end

	---@type Panel
	local itemsListPanel = nil

	local attrItems = {}
    local sectionHeadings = {}

	--filter box at the top of the list narrows the visible attributes as you
	--type; matches on the attribute name and its category heading.
	local m_filter = ""

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local attrTable = dmhub.GetTable(CustomAttribute.tableName) or {}
			local newAttrItems = {}

			local newHeadings = {}

			local filter = string.lower(m_filter)

			for k,item in pairs(attrTable) do

                local section = item.category

				--keep every current attribute in the cache even while it is
				--filtered out, so clearing the filter reuses the existing
				--panels instead of recreating them. A recreated list item
				--auto-selects (CreateListItem's select option) and would yank
				--the editor open.
				newAttrItems[k] = attrItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = CustomAttribute.tableName,
					key = k,
					text = item.name,
					obliterateOnDelete = true,
					click = function()
						SetAttribute(k)
					end,
				}

				newAttrItems[k].text = item.name
				newAttrItems[k].data.group = section
				newAttrItems[k].data.sortName = item.name

				local matches = filter == "" or
					string.find(string.lower(item.name or ""), filter, 1, true) ~= nil or
					string.find(string.lower(section or ""), filter, 1, true) ~= nil

				if matches then
					--only emit a section heading once one of its attributes
					--survives the filter, so empty sections do not linger.
					if newHeadings[section] == nil then
						newHeadings[section] = sectionHeadings[section] or gui.Label{
							data = {
								group = section,
								isHeading = true,
							},
							text = section,
							fontSize = 20,
							bold = true,
							width = "auto",
							height = "auto",
							lmargin = 4,
						}

						children[#children+1] = newHeadings[section]
					end

					children[#children+1] = newAttrItems[k]
				end
			end

			table.sort(children, SortGroupedList)

			attrItems = newAttrItems
            sectionHeadings = newHeadings
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		gui.Input{
			classes = {'sizeM'},
			width = 240,
			height = 22,
			halign = 'left',
			vmargin = 4,
			placeholderText = 'Filter attributes...',
			editlag = 0.25,
			edit = function(element)
				m_filter = element.text
				itemsListPanel:FireEvent('refreshAssets')
			end,
			change = function(element)
				m_filter = element.text
				itemsListPanel:FireEvent('refreshAssets')
			end,
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				local attrTable = dmhub.GetTable(CustomAttribute.tableName) or {}
				local newAttr = CustomAttribute.Create()
				dmhub.SetAndUploadTableItem(CustomAttribute.tableName, newAttr)
			end,
		}
	}

	parentPanel.children = {leftPanel, attrPanel}
end

local ShowCustomFieldsPanel = function(parentPanel)
	local editorPanel = gui.Panel{
		width = "auto",
		height = "auto",
	}

	local itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		create = function(element)
			local children = {}
			for _,fieldName in ipairs(CustomFieldCollection.fieldTypes) do

				local label = gui.Label{
					bgimage = 'panels/square.png',
					text = fieldName,
					classes = {'list-item'},
					click = function(element)
						for _,p in ipairs(element.parent.children) do
							p:SetClass("selected", p == element)
						end
						editorPanel.children = {
							CustomFieldCollection.CreateEditor(fieldName)
						}
					end,
				}

				children[#children+1] = label
			end

			element.children = children
		end,
	}

	parentPanel.children = {itemsListPanel, editorPanel}
end

local ShowSkillsPanel = function(parentPanel)

	local skillPanel = gui.Panel{
		classes = 'skills-panel',
		styles = {
			{
				classes = {'skills-panel'},
				width = 1200,
				height = '100%',
				halign = 'left',
				flow = 'vertical',
				pad = 20,
			},
			LibraryStyles,
		},
	}

	local SetSkill = function(skillid)
		local skillTable = dmhub.GetTable(Skill.tableName) or {}
		local skill = skillTable[skillid]
		local UploadSkill = function()
			dmhub.SetAndUploadTableItem(Skill.tableName, skill)
		end

		local children = {}

		--the ID of the skill.
		if dmhub.GetSettingValue("dev") then
			children[#children+1] = gui.Panel{
				classes = {'formPanel'},
				gui.Label{
					text = 'ID:',
					valign = 'center',
					minWidth = 100,
				},
				gui.Label{
					text = skill.id,
				},
			}
		end

		--the name of the skill.

		children[#children+1] = gui.Panel{
			classes = {'formPanel'},
			gui.Label{
				text = 'Name:',
				valign = 'center',
				minWidth = 100,
			},
			gui.Input{
				text = skill.name,
				change = function(element)
					skill.name = element.text
					UploadSkill()
				end,
			},
		}

		--the attribute of the skill.

		children[#children+1] = gui.Panel{
			classes = {'formPanel'},
			gui.Label{
				text = 'Attribute:',
				valign = 'center',
				minWidth = 100,
			},
			gui.Dropdown{
				width = 200,
				height = 40,
				fontSize = 20,
				options = creature.attributeDropdownOptions,
				idChosen = skill.attribute,
				change = function(element)
					---@cast element Dropdown
					skill.attribute = element.idChosen --[[@as string]]
					UploadSkill()
				end,
			},
		}

		--whether this skill has a passive associated with it.
		children[#children+1] = gui.Check{
			text = "Has Passive",
			halign = "left",
			fontSize = 22,
			value = cond(skill.hasPassive, true, false),
			change = function(element)
				skill.hasPassive = element.value
				UploadSkill()
			end,
		}

		children[#children+1] = gui.Label{
			vmargin = 6,
			fontSize = 24,
			bold = true,
			text = "Specializations",
			width = "auto",
			height = "auto",
		}

		local specializationItems = {}
		children[#children+1] = gui.Panel{
			width = "auto",
			height = "auto",
			flow = "vertical",
			monitorAssets = true,
			create = function(element)
				element:FireEvent("refreshAssets")
			end,
			refreshAssets = function(element)
				local children = {}

				dmhub.Debug(string.format("Refresh specializations: %d", #Skill.GetSpecializations(skill)))
				for i,s in ipairs(Skill.GetSpecializations(skill)) do
					local child = specializationItems[i] or gui.Panel{
						flow = "horizontal",
						width = "auto",
						height = "auto",
						data = {
							id = s.id,
						},
						gui.Label{
							fontSize = 14,
							width = 180,
							height = "auto",
							valign = "center",
							editable = true,
							characterLimit = 24,
							change = function(element)
								local itemPanel = element.parent
								local s = Skill.GetSpecializationById(skill, itemPanel.data.id)
								if s ~= nil then
									s.text = element.text
									UploadSkill()
								end
							end,
						},
						gui.Button{
							classes = {"closeButton"},
							valign = "center",
							click = function(element)
								local itemPanel = element.parent

								Skill.DeleteSpecializationById(skill, itemPanel.data.id)

								UploadSkill()
							end
						}
					}

					child.data.id = s.id
					child.children[1].text = s.text

					children[#children+1] = child
				end

				specializationItems = children
				element.children = children
			end,
		}

		children[#children+1] = AddButton{
			halign = "left",
			click = function(element)
				dmhub.Debug("Add Specialization")
				Skill.AddSpecialization(skill)
				UploadSkill()
			end,
		}

		skillPanel.children = children

	end

	---@type Panel
	local itemsListPanel = nil

	local skillItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local skillTable = dmhub.GetTableVisible(Skill.tableName) or {}
			local newSkillItems = {}

			for k,item in pairs(skillTable) do
				newSkillItems[k] = skillItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = Skill.tableName,
					key = k,
					text = item.name,
					obliterateOnDelete = true,
					click = function()
						SetSkill(k)
					end,
				}

				newSkillItems[k].text = item.name

				children[#children+1] = newSkillItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			skillItems = newSkillItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				local skillTable = dmhub.GetTable(Skill.tableName) or {}
				local newSkill = Skill.CreateNew()
				if skillTable[newSkill.id] == nil then
					dmhub.SetAndUploadTableItem(Skill.tableName, Skill.CreateNew())
				end
			end,
		}
	}

	parentPanel.children = {leftPanel, skillPanel}

end

local ShowSpellsPanel = function(parentPanel)
	local spellsPanel = gui.Panel{
		styles = LibraryStyles,
		width = 1200,
		height = 1000,
		Spell.CompendiumEditor(),
	}

	parentPanel.children = {spellsPanel}
end


local ShowInventoryPanel = function(parentPanel)
	local itemsPanel = gui.Panel{
		styles = LibraryStyles,
		width = 1200,
		height = 1000,
		mod.shared.InventoryCompendiumEditor(),
	}

	parentPanel.children = {itemsPanel}
end

local ShowResourcesPanel = function(parentPanel)

	local resourcePanel = gui.Panel{
		width = 1200,
		height = "90%",
		halign = "left",
		flow = "vertical",
		pad = 20,
		borderBox = true,
		vscroll = true,
	}

	local SetResource = function(resourceid)
		local resourceTable = dmhub.GetTable("characterResources") or {}
		local resource = resourceTable[resourceid]
		local UploadResource = function()
			dmhub.SetAndUploadTableItem("characterResources", resource)
		end

		local children = {}

		--the guid of the resource.
		if devmode() then
		
			children[#children+1] = gui.Panel{
				classes = {"formStackedRow"},
				gui.Label{
					classes = {"formStacked"},
					text = "Guid:",
				},
				gui.Input{
					classes = {"formStacked"},
					text = resource.id,
				},
			}
		end

		--the name of the resource.
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Name:",
			},
			gui.Input{
				classes = {"formStacked"},
				text = resource.name,
				change = function(element)
					resource.name = element.text
					UploadResource()
				end,
			},
		}

		--the grouping of the resource.
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Grouping:",
			},
			gui.Dropdown{
				classes = {"formStacked"},
				options = CharacterResource.groupingOptions,
				idChosen = resource.grouping,
				change = function(element)
					---@cast element Dropdown
					resource.grouping = element.idChosen --[[@as string]]
					UploadResource()
				end,
			},
		}

		--whether the resource displays quantity.
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Check{
				text = "Use in Quantity",
				value = resource.useQuantity,
				linger = gui.Tooltip("When a spell or ability uses this resource you will specify how many to use."),
				change = function(element)
					resource.useQuantity = element.value
					UploadResource()
				end,
			},
		}

		local quantityLabelPreview = gui.Label{
			width = "auto",
			height = "auto",
			halign = "center",
			valign = "center",
			fontSize = 58,

			create = function(element)
				element.text = cond(resource.usageLimit == "unbounded", "6", "6/8")
				element.selfStyle.color = cond(resource.textColor == "light", "white", "black")

				element:SetClass("collapsed", not resource.largeQuantity)
			end,
		}

		local textColorPanel

		--whether the resource comes in large quantities and should be shown using numbers.
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Check{
				text = "Large Quantities",
				value = resource.largeQuantity,
				linger = gui.Tooltip("This resource can come in large quantities and will display as a number instead of individual icons."),
				change = function(element)
					resource.largeQuantity = element.value
					UploadResource()
					quantityLabelPreview:FireEvent("create")
					textColorPanel:FireEvent("create")
				end,
			},
		}

		textColorPanel = gui.Panel{
			classes = {"formStackedRow", cond(resource.largeQuantity, nil, "collapseAnim")},
			create = function(element)
				element:SetClass("collapseAnim", not resource.largeQuantity)
			end,
			gui.Label{
				classes = {"formStacked"},
				text = "Text Color:",
			},
			gui.Dropdown{
				classes = {"formStacked"},
				options = { { id = "light", text = "Light" }, { id = "dark", text = "Dark" }},
				idChosen = resource.textColor,
				change = function(element)
					---@cast element Dropdown
					resource.textColor = element.idChosen --[[@as string]]
					UploadResource()
					quantityLabelPreview:FireEvent("create")
				end,
			},
		}

		children[#children+1] = textColorPanel

		--whether the resource is a reaction action, allowing an ability using it to be used as a reaction.
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Check{
				text = "Is Reaction",
				value = resource.isreaction,
				linger = gui.Tooltip("Abilities that use this resource as their action can have trigger conditions causing them to trigger."),
				change = function(element)
					resource.isreaction = element.value
					UploadResource()
				end,
			},
		}

		local largeIconEditor = gui.IconEditor{
			library = 'resources',
			hmargin = 40,
			width = 256,
			height = 256,
			halign = "left",
			value = resource.largeIconid,
			change = function(element)
				resource.largeIconid = element.value
				UploadResource()
			end,
		}

		largeIconEditor:SetClass("collapsed", not resource.hasLargeDisplay)

		--whether the resource is a reaction action, allowing an ability using it to be used as a reaction.
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Check{
				text = "Has Large Display",
				value = resource.hasLargeDisplay,
				linger = gui.Tooltip("If checked, this resource will have a large version of the icon to display when a large dialog displays the resource."),
				change = function(element)
					resource.hasLargeDisplay = element.value
					UploadResource()

					largeIconEditor:SetClass("collapsed", not resource.hasLargeDisplay)
				end,
			},
		}

		local currentDisplayMode = 'normal'

		--the resource's icon.
		local iconEditor = gui.IconEditor{
			library = 'resources',
			vmargin = 12,
			hmargin = 80,
			width = 128,
			height = 128,
			halign = "left",
			value = resource.iconid,
			quantityLabelPreview,
			change = function(element)
				if resource.iconid == nil or currentDisplayMode == 'normal' then
					resource.iconid = element.value
				else
					resource.display = DeepCopy(resource.display)
					resource.display[currentDisplayMode]['bgimage'] = element.value
				end
				UploadResource()
			end,
			create = function(element)
				element.selfStyle.hueshift = resource.display[currentDisplayMode]['hueshift']
				element.selfStyle.saturation = resource.display[currentDisplayMode]['saturation']
				element.selfStyle.brightness = resource.display[currentDisplayMode]['brightness']
				element.selfStyle.bgcolor = resource.display[currentDisplayMode]['bgcolor'] or 'white'
				element.SetValue(element, resource.display[currentDisplayMode]['bgimage'] or resource.iconid, false)
			end,
		}

		local iconEditorContainer = gui.Panel{
			flow = "horizontal",
			width = "auto",
			height = "auto",
			halign = "left",

			iconEditor,
			largeIconEditor,
		}

		children[#children+1] = iconEditorContainer

		--color is the same for all display modes.
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Color:",
			},
			gui.ColorPicker{
				width = 32,
				height = 32,
				value = resource.display[currentDisplayMode].bgcolor or 'white',
				change = function(element)
					resource.display = DeepCopy(resource.display)
					for k,disp in pairs(resource.display) do
						disp.bgcolor = element.value
					end
					iconEditor:FireEvent('create')
				end,

				confirm = function(element)
					UploadResource()
				end,
				
			},
		}

		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Blend:",
			},
			gui.Dropdown{
				classes = {"formStacked"},
				options = { { id = "normal", text = "Normal" }, { id = "add", text = "Add" }},
				idChosen = resource.display.normal.blend or 'normal',
				change = function(element)
					---@cast element Dropdown
					for k,displayMode in pairs(resource.display) do
						displayMode.blend = cond(element.idChosen == 'add', 'add', nil)
					end
					UploadResource()
				end,
			},
		}

		local CreateDisplaySlider = function(options)
			return gui.Slider{
				style = {
					height = 40,
					width = 200,
					fontSize = 14,
				},

				sliderWidth = 140,
				labelWidth = 50,
				value = resource.display[currentDisplayMode][options.attr],
				minValue = options.minValue,
				maxValue = options.maxValue,

				formatFunction = function(num)
					return string.format('%d%%', round(num*100))
				end,

				deformatFunction = function(num)
					return num*0.01
				end,

				events = {
					change = function(element)
						resource.display = DeepCopy(resource.display)
						resource.display[currentDisplayMode][options.attr] = element.value
						iconEditor:FireEvent('create')
					end,
					confirm = function(element)
						UploadResource()
					end,
				}
			}
		end
		local sliders = {}
		sliders[#sliders+1] = CreateDisplaySlider{ attr = 'hueshift', minValue = 0, maxValue = 1, }
		sliders[#sliders+1] = CreateDisplaySlider{ attr = 'saturation', minValue = 0, maxValue = 2, }
		sliders[#sliders+1] = CreateDisplaySlider{ attr = 'brightness', minValue = 0, maxValue = 2, }

		--the display mode we are editing.
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Display Type:",
			},
			gui.Dropdown{
				classes = {"formStacked"},
				options = CharacterResource.displayModeOptions,
				idChosen = currentDisplayMode,
				change = function(element)
					---@cast element Dropdown
					currentDisplayMode = element.idChosen --[[@as string]]
					sliders[1].data.setValueNoEvent(resource.display[currentDisplayMode]['hueshift'])
					sliders[2].data.setValueNoEvent(resource.display[currentDisplayMode]['saturation'])
					sliders[3].data.setValueNoEvent(resource.display[currentDisplayMode]['brightness'])
					iconEditor:FireEvent('create')
				end,
			}
		}

		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Hue:",
			},
			sliders[1],
		}

		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Saturation:",
			},
			sliders[2],
		}

		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Brightness:",
			},
			sliders[3],
		}

		--can the resource go negative
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Check{
				text = "May Be Negative",
				value = resource.mayBeNegative,
				linger = gui.Tooltip("If checked, this resource may become negative"),
				change = function(element)
					resource.mayBeNegative = element.value
					UploadResource()
				end,
			},
		}



		--the resource's refresh frequency.
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Refresh:",
			},
			CharacterResource.RefreshTypeEditor{
				value = resource.usageLimit,
				dropdown = {
					classes = {"formStacked"},
				},
				change = function(refreshType)
					resource.usageLimit = refreshType
					UploadResource()

					quantityLabelPreview:FireEvent("create")
				end,
			}
		}

        if resource.usageLimit == "unbounded" or resource.usageLimit == "global" then
            children[#children+1] = gui.Panel{
                classes = {"formStackedRow"},
                gui.Check{
                    text = "Clear Outside of Combat",
                    value = resource.clearOutsideOfCombat,
                    change = function(element)
                        resource.clearOutsideOfCombat = element.value
                        UploadResource()
                    end,
                },
            }
        end


		--the resource's dice type.
		--[[ children[#children+1] = gui.Panel{
			classes = {'formPanel'},
			gui.Label{
				text = 'Die Type:',
				valign = "center",
				minWidth = 200,
				width = 'auto',
				height = 'auto',
			},
			gui.Dropdown{
				options = CharacterResource.diceTypeOptions,
				idChosen = resource.diceType,
				width = 200,
				height = 40,
				fontSize = 20,
				change = function(element)
					resource.diceType = element.idChosen
					UploadResource()
				end,
			}
		} ]]

		--if the resource can be used to cast spells
		--[[ children[#children+1] = gui.Panel{
			classes = {'formPanel'},
			gui.Label{
				text = 'Spell Level:',
				valign = "center",
				minWidth = 200,
				width = 'auto',
				height = 'auto',
			},
			gui.Dropdown{
				options = CharacterResource.spellSlotOptions,
				idChosen = resource.spellSlot,
				width = 200,
				height = 40,
				fontSize = 20,
				change = function(element)
					resource.spellSlot = element.idChosen
					UploadResource()
				end,
			}
		} ]]

		--if the resource is a level up from another resource.
		local resourceChoices = {}

		for k,v in pairs(resourceTable) do
			if k ~= resourceid then
				resourceChoices[#resourceChoices+1] = {
					id = k,
					text = v.name,
				}
			end
		end

		table.sort(resourceChoices, function(a,b) return a.text < b.text end)

		table.insert(resourceChoices, 1, {
			id = 'none',
			text = 'None',
		})

		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Improves Upon:",
			},
			gui.Dropdown{
				classes = {"formStacked"},
				options = resourceChoices,
				idChosen = resource.levelsFrom,
				change = function(element)
					---@cast element Dropdown
					resource.levelsFrom = element.idChosen --[[@as string]]
					UploadResource()
				end,
			}
		}

		resourcePanel.children = children

	end

	---@type Panel
	local itemsListPanel = nil

	local resourceItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local resourceTable = dmhub.GetTable("characterResources") or {}
			local newResourceItems = {}

			for k,item in pairs(resourceTable) do
				if not item:try_get("hidden") then
					newResourceItems[k] = resourceItems[k] or CreateListItem{
						select = element.aliveTime > 0.2,
						tableName = "characterResources",
						key = k,
						click = function()
							SetResource(k)
						end,
					}

					newResourceItems[k].text = item.name

					children[#children+1] = newResourceItems[k]
				end
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			resourceItems = newResourceItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				dmhub.Debug('ADD CHARACTER RESOURCE')
				dmhub.SetAndUploadTableItem("characterResources", CharacterResource.CreateNew())
			end,
		}
	}

	parentPanel.children = {leftPanel, resourcePanel}

end

local ShowClassesPanel = function(parentPanel, tableName)

	tableName = tableName or "classes"
	local subclass = tableName ~= "classes"

	local classPanel = Class.CreateEditor()

	---@type Panel
	local itemsListPanel = nil

	local classItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local classesTable = dmhub.GetTable(tableName) or {}
			local newClassItems = {}

			local headings = {}

			for k,item in pairs(classesTable) do
				local group = nil
				if subclass then
					local primaryClassesTable = dmhub.GetTable("classes") or {}
					local primaryClass = primaryClassesTable[item.primaryClassId]
					local primaryClassName = "Unknown"
					if primaryClass then
						primaryClassName = primaryClass.name
					end
					group = primaryClassName

					if headings[primaryClassName] == nil then
						headings[primaryClassName] = classItems[primaryClassName] or gui.Label{
							data = {
								group = primaryClassName,
								isHeading = true,
							},
							text = primaryClassName,
							fontSize = 20,
							bold = true,
							width = "auto",
							height = "auto",
							lmargin = 4,
						}

						children[#children+1] = headings[primaryClassName]
					end
				end
				newClassItems[k] = classItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = tableName,
					key = k,
					click = function(element)
						classPanel.data.SetClass(tableName, k)
                        dmhub.Schedule(0.01, function()
                            element.data.RepeatSearch(element)
                        end)
					end,
				}

				newClassItems[k].text = item.name
				newClassItems[k].data.group = group
				newClassItems[k].data.sortName = item.name

				children[#children+1] = newClassItems[k]
			end

			table.sort(children, SortGroupedList)

			classItems = newClassItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				dmhub.Debug('ADD CHARACTER RESOURCE')
				dmhub.SetAndUploadTableItem(tableName, Class.CreateNew{
					isSubclass = subclass
				})
			end,
		}
	}

	parentPanel.children = {leftPanel, classPanel}
end

local ShowThemesPanel = function(parentPanel, themeType)

	local themeEditorPanel = Theme.CreateEditor()

	---@type Panel
	local itemsListPanel = nil

	local themeItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)
			local children = {}
			local themesTable = assets.themes
			local newThemeItems = {}

			for k,item in pairs(themesTable) do
				if item.themeType == themeType then

					newThemeItems[k] = themeItems[k] or CreateListItem{
						select = element.aliveTime > 0.2,
						click = function()
							themeEditorPanel.data.SetTheme(themeType, k)
						end,
					}

					newThemeItems[k].text = item.description

					children[#children+1] = newThemeItems[k]
				end
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			themeItems = newThemeItems
			itemsListPanel.children = children

			themeEditorPanel:FireEvent("refreshAssets")
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,

		AddButton{

			click = function(element)
				local theme = gui.CreateTheme(themeType)
				theme:Upload()
			end,
		}
	}

	parentPanel.children = {leftPanel, themeEditorPanel}
end

local ShowGlobalModsPanel = function(parentPanel)
	local tableName = GlobalRuleMod.TableName

	local modPanel = GlobalRuleMod.CreateEditor()

	---@type Panel
	local itemsListPanel = nil

	local modItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local modsTable = dmhub.GetTable(tableName) or {}
			local newModItems = {}

			for k,item in pairs(modsTable) do
				newModItems[k] = modItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = tableName,
					key = k,
					click = function()
						modPanel.data.SetGlobalRuleMod(tableName, k)
					end,
				}

				newModItems[k].text = item.name

				children[#children+1] = newModItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			modItems = newModItems
			itemsListPanel.children = children

		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,

		AddButton{

			click = function(element)
				dmhub.SetAndUploadTableItem(tableName, GlobalRuleMod.CreateNew("New Rule"))
			end,
		}
	}

	parentPanel.children = {leftPanel, modPanel}
end

--Encounter Rules: a collection of named rule-sets (e.g. "Volcano"). Each set is an
--EncounterRuleSet in the "encounterRuleSets" table; its rules are GlobalRuleMod objects in the
--flat "encounterRuleMods" table, grouped by encounterId == the set's id. We reuse the global
--rule editor verbatim (it is already parameterized by table name).
local ShowEncounterRulesPanel = function(parentPanel)
	local setsTableName = EncounterRuleSet.tableName
	local rulesTableName = EncounterRuleSet.rulesTableName

	local selectedSetId = nil

	--right column: the rule editor, reused as-is from Global Rules.
	local editorPanel = GlobalRuleMod.CreateEditor()

	--middle column: the rules belonging to the selected set.
	---@type Panel
	local rulesListPanel = nil
	local ruleItems = {}
	local addRuleButton = nil

	rulesListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local newRuleItems = {}

			if selectedSetId ~= nil then
				local rulesTable = dmhub.GetTable(rulesTableName) or {}
				for k,item in pairs(rulesTable) do
					if item:try_get("encounterId") == selectedSetId then
						newRuleItems[k] = ruleItems[k] or CreateListItem{
							select = element.aliveTime > 0.2,
							tableName = rulesTableName,
							key = k,
							click = function()
								editorPanel.data.SetGlobalRuleMod(rulesTableName, k)
							end,
						}

						newRuleItems[k].text = item.name

						children[#children+1] = newRuleItems[k]
					end
				end
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			ruleItems = newRuleItems
			rulesListPanel.children = children

		end,
	}

	addRuleButton = AddButton{
		click = function(element)
			if selectedSetId == nil then
				return
			end

			local rule = GlobalRuleMod.CreateNew("New Rule")
			rule.encounterId = selectedSetId
			dmhub.SetAndUploadTableItem(rulesTableName, rule)
		end,
	}

	--editable name for the selected set, shown atop the rules column.
	local setNameInput = gui.Input{
		classes = {"formStacked"},
		text = "",
		change = function(element)
			if selectedSetId == nil then
				return
			end
			local setsTable = dmhub.GetTable(setsTableName) or {}
			local set = setsTable[selectedSetId]
			if set == nil then
				return
			end
			set.name = element.text
			dmhub.SetAndUploadTableItem(setsTableName, set)
		end,
	}

	--Override the formStackedRow's default 70% width (sized for the wide editor panel) so the
	--name field does not blow out this narrow column.
	local setNamePanel = gui.Panel{
		classes = {"formStackedRow"},
		width = 300,
		lmargin = 0,
		gui.Label{
			classes = {"formStacked"},
			text = "Rule Set Name:",
		},
		setNameInput,
	}

	local rulesColumn = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		setNamePanel,
		gui.Label{
			text = "Rules",
			fontSize = 22,
			color = "white",
			bold = true,
			width = "auto",
			height = "auto",
			vmargin = 6,
		},
		rulesListPanel,
		addRuleButton,
	}

	--select a set (or nil to clear): refresh the rule list, load the name field, clear the
	--editor, gate the add button.
	local SelectSet = function(setid)
		selectedSetId = setid
		editorPanel.children = {}
		rulesListPanel:FireEvent('refreshAssets')
		addRuleButton:SetClass('collapsed', setid == nil)
		setNamePanel:SetClass('collapsed', setid == nil)
		if setid ~= nil then
			local setsTable = dmhub.GetTable(setsTableName) or {}
			local set = setsTable[setid]
			if set ~= nil then
				setNameInput.text = set.name
			end
		end
	end

	--left column: the named encounter rule-sets.
	---@type Panel
	local setsListPanel = nil
	local setItems = {}

	setsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local setsTable = dmhub.GetTable(setsTableName) or {}
			local newSetItems = {}

			local selectedStillPresent = false
			for k,item in pairs(setsTable) do
				newSetItems[k] = setItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = setsTableName,
					key = k,
					click = function()
						SelectSet(k)
					end,
				}

				newSetItems[k].text = item.name

				children[#children+1] = newSetItems[k]

				if k == selectedSetId then
					selectedStillPresent = true
				end
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			setItems = newSetItems
			setsListPanel.children = children

			--if the selected set was deleted out from under us, clear the selection.
			if selectedSetId ~= nil and selectedStillPresent == false then
				SelectSet(nil)
			end

		end,
	}

	setsListPanel:FireEvent('refreshAssets')

	local setsColumn = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		gui.Label{
			text = "Rule Sets",
			fontSize = 22,
			color = "white",
			bold = true,
			width = "auto",
			height = "auto",
			vmargin = 6,
		},
		setsListPanel,

		AddButton{
			click = function(element)
				dmhub.SetAndUploadTableItem(setsTableName, EncounterRuleSet.CreateNew("New Encounter"))
			end,
		}
	}

	--start with nothing selected.
	SelectSet(nil)

	parentPanel.children = {setsColumn, rulesColumn, editorPanel}
end

local ShowRolltablePanel = function(parentPanel, tableName, tableOptions, editOptions)
	local editorPanel = RollTable.CreateEditor()

	---@type Panel
	local itemsListPanel = nil
	
	local dataItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local dataTable = dmhub.GetTable(tableName) or {}
			local newDataItems = {}

			for k,item in pairs(dataTable) do
				newDataItems[k] = dataItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = tableName,
					key = k,
					click = function()
						editorPanel.data.SetData(tableName, k, editOptions)
					end,
				}

				newDataItems[k].text = item.name

				children[#children+1] = newDataItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			dataItems = newDataItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,

		AddButton{

			click = function(element)
				dmhub.SetAndUploadTableItem(tableName, RollTable.CreateNew(tableOptions))
			end,
		}

	}

	local rightPanel = gui.Panel{
		width = "auto",
		height = "100%",
		vscroll = true,
		editorPanel,
	}

	parentPanel.children = {leftPanel, rightPanel}

end

local ShowRacesPanel = function(parentPanel, t)
	local tableName = t or "races"

	local racePanel = Race.CreateEditor()

	---@type Panel
	local itemsListPanel = nil

	local raceItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local racesTable = dmhub.GetTable(tableName) or {}
			local newRaceItems = {}

			for k,item in pairs(racesTable) do
				newRaceItems[k] = raceItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = tableName,
					key = k,
					click = function()
						racePanel.data.SetRace(tableName, k)
					end,
				}

				newRaceItems[k].text = item.name

				children[#children+1] = newRaceItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			raceItems = newRaceItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,

		AddButton{

			click = function(element)
				dmhub.Debug('ADD CHARACTER RESOURCE')
				--Race.CreateNew takes no options (it used to be passed a subrace flag it
				--dropped; nothing reads one).
				dmhub.SetAndUploadTableItem(tableName, Race.CreateNew())
			end,
		}

	}

	parentPanel.children = {leftPanel, racePanel}

end

local ShowBackgroundsPanel = function(parentPanel)
	local tableName = Background.tableName

	local backgroundPanel = Background.CreateEditor()

	---@type Panel
	local itemsListPanel = nil

	local backgroundItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local backgroundsTable = dmhub.GetTable(tableName) or {}
			local newBackgroundItems = {}

			for k,item in pairs(backgroundsTable) do
				newBackgroundItems[k] = backgroundItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = tableName,
					key = k,
					click = function()
						backgroundPanel.data.SetBackground(tableName, k)
					end,
				}

				newBackgroundItems[k].text = item.name

				children[#children+1] = newBackgroundItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			backgroundItems = newBackgroundItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				dmhub.SetAndUploadTableItem(tableName, Background.CreateNew())
			end,
		}
	}

	parentPanel.children = {leftPanel, backgroundPanel}
end

local ShowCharacterTypesPanel = function(parentPanel)
	local tableName = CharacterType.tableName

	local characterTypePanel = CharacterType.CreateEditor()

	---@type Panel
	local itemsListPanel = nil

	local characterTypeItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local characterTypesTable = dmhub.GetTable(tableName) or {}
			local newCharacterTypeItems = {}

			for k,item in pairs(characterTypesTable) do
				newCharacterTypeItems[k] = characterTypeItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = tableName,
					key = k,
					click = function()
						characterTypePanel.data.SetCharacterType(tableName, k)
					end,
				}

				newCharacterTypeItems[k].text = item.name

				children[#children+1] = newCharacterTypeItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			characterTypeItems = newCharacterTypeItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				dmhub.SetAndUploadTableItem(tableName, CharacterType.CreateNew())
			end,
		}
	}

	parentPanel.children = {leftPanel, characterTypePanel}
end


local ShowFeatsPanel = function(parentPanel, tableName)
	tableName = tableName or CharacterFeat.tableName

	local featsPanel = CharacterFeat.CreateEditor()

	local itemsListPanel = nil

	local collapsedTags = {}

	local m_listPanelsByTag = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)
			local featsTable = dmhub.GetTable(tableName) or {} --[[@as table<string, table>]]

			local listPanels = {}

			local newListPanels = {}
			local tagsSeen = {}

			for k,item in pairs(featsTable) do
                if not item:try_get("hidden", false) then
                    local tags = item:Tags()
                    if #tags == 0 then
                        tags = { "untagged" }
                    end
                    for _,t in ipairs(tags) do
                        local tag = string.lower(t)
                        if not tagsSeen[tag] then
                            tagsSeen[tag] = true
                            newListPanels[tag] = m_listPanelsByTag[tag] or gui.Panel{
                                data = {
                                    tag = tag
                                },

                                width = "100%",
                                valign = "center",
                                flow = "vertical",
                                height = "auto",

                                --header.
                                gui.Panel{
                                    width = "100%",
                                    height = 20,
                                    flow = "horizontal",

                                    gui.Panel{
                                        styles = {
                                            Styles.Triangle,
                                            {
                                                selectors = {"triangle", "~expanded"},
                                                transitionTime = 0.2,
                                                rotate = 90,
                                            }
                                        },

                                        classes = {"triangle", cond(collapsedTags[tag], "expanded")},
                                        bgimage = "panels/triangle.png",

                                        press = function(element)
                                            element:SetClass("expanded", not element:HasClass("expanded"))
                                            collapsedTags[tag] = element:HasClass("expanded")
                                            itemsListPanel:FireEventTree("refreshCollapsed")
                                        end,
                                    },

                                    gui.Label{
                                        text = tag,
                                        color = "white",
                                        fontSize = 16,
                                        width = "80%",
                                        height = "100%",
                                        halign = "left",
                                    },
                                },

                                --list.
                                gui.Panel{
                                    width = "90%",
                                    height = "auto",
                                    halign = "center",
                                    flow = "vertical",
                                    data = {
                                        panels = {}
                                    },

                                    create = function(element)
                                        element:FireEvent("refreshCollapsed")
                                    end,

                                    refreshCollapsed = function(element)
                                        element:SetClass("collapsed", not collapsedTags[tag])
                                    end,

                                    beginAccumulate = function(element)
                                        element.data.newPanels = {}
                                    end,

                                    accumulate = function(element, feat)
                                        local p = element.data.panels[feat.id]
                                        
                                        if p == nil then
                                            p = CreateListItem{
                                                select = element.aliveTime > 0.2,
                                                tableName = tableName,
                                                key = feat.id,
                                                click = function(element)
                                                    featsPanel.data.SetFeat(tableName, feat.id)
                                                    itemsListPanel:FireEventTree("selection", element)
                                                end,

                                            }

                                            --CreateListItem doesn't pass all args through so we set this selection event handler here.
                                            p.events.selection = function(element, other)
                                                element:SetClass("selected", element == other)
                                            end
                                        end

                                        p.text = feat.name

                                        element.data.newPanels[feat.id] = p
                                    end,

                                    finishAccumulate = function(element)
                                        element.data.panels = element.data.newPanels
                                        element.data.newPanels = nil

                                        local children = {}

                                        for k,p in pairs(element.data.panels) do
                                            children[#children+1] = p
                                        end

                                        table.sort(children, function(a,b) return a.text < b.text end)

                                        element.children = children
                                    end,
                                }
                            }
                            listPanels[#listPanels+1] = newListPanels[tag]

                            newListPanels[tag]:FireEventTree("beginAccumulate")
                        end

                        local listPanel = newListPanels[tag]
                        listPanel:FireEventTree("accumulate", item)
                    end
                end
			end

			for _,p in ipairs(listPanels) do
				p:FireEventTree("finishAccumulate")
			end

			table.sort(listPanels, function(a,b) return a.data.tag < b.data.tag end)


			m_listPanelsByTag = newListPanels
			element.children = listPanels
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				local newFeat
				if tableName == "creatureTemplates" then
					newFeat = CharacterTemplate.CreateNew()
				else
					newFeat = CharacterFeat.CreateNew()
				end

				dmhub.SetAndUploadTableItem(tableName, newFeat)
			end,
		}
	}

	parentPanel.children = {leftPanel, featsPanel}
end

local ShowPropertyPanel = function(parentPanel, objectType)
	local editorPanel = objectType.CreateEditor()

	---@type Panel
	local itemsListPanel = nil

	local items = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local tbl = dmhub.GetTable(objectType.tableName) or {}
			local newItems = {}

			for k,item in pairs(tbl) do
				newItems[k] = items[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = objectType.tableName,
					key = k,
					click = function()
						tbl = dmhub.GetTable(objectType.tableName) or {}
						editorPanel:FireEventTree("editItem", tbl[k])
					end,
				}

				newItems[k].text = item.name

				children[#children+1] = newItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			items = newItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				local newItem = objectType.CreateNew{}
				dmhub.SetAndUploadTableItem(objectType.tableName, newItem)
			end,
		}
	}

	parentPanel.children = {leftPanel, editorPanel}
end



local ShowFeaturePrefabsPanel = function(parentPanel)
	local tableName = CharacterFeaturePrefabs.tableName

	local featurePrefabsPanel = CharacterFeaturePrefabs.CreateEditor()

	---@type Panel
	local itemsListPanel = nil

	local featurePrefabsItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local featurePrefabsTable = dmhub.GetTable(tableName) or {}
			local newFeaturePrefabsItems = {}

			for k,item in pairs(featurePrefabsTable) do
				newFeaturePrefabsItems[k] = featurePrefabsItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = tableName,
					key = k,
					click = function()
						featurePrefabsPanel.data.SetPrefab(tableName, k)
					end,
				}

				newFeaturePrefabsItems[k].text = item.name

				children[#children+1] = newFeaturePrefabsItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			featurePrefabsItems = newFeaturePrefabsItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				dmhub.SetAndUploadTableItem(tableName, CharacterFeaturePrefabs.CreateNew())
			end,
		}
	}

	parentPanel.children = {leftPanel, featurePrefabsPanel}
end

local ShowLanguagesPanel = function(parentPanel)
	local tableName = Language.tableName

	local languagesPanel = Language.CreateEditor()

	local itemsListPanel = nil

	local languageItems = {}
	local sectionHeadings = {}
	local dataItems = {}

	local itemListPanel = gui.Panel{
		classes = {"list-panel"},
		vscroll = true,
		monitorAssets = true,
		create = function(element)
			element:FireEvent("refreshAssets")
		end,
		refreshAssets = function(element)
			local languagesTable = dmhub.GetTable(Language.tableName) or {}
			local children = {}
			local newDataItems = {}
			local newHeadings = {}

			for k,language in unhidden_pairs(languagesTable) do
				local group = language.group or "Custom"

				if newHeadings[group] == nil then
					newHeadings[group] = sectionHeadings[group] or gui.Label{
						data = {
							group = group,
							isHeading = true,
						},
						text = group,
						fontSize = 20,
						bold = true,
						width = "auto",
						height = "auto",
						lmargin = 4,
					}

					children[#children+1] = newHeadings[group]
				end

				newDataItems[k] = dataItems[k] or Compendium.CreateListItem{
					tableName = Language.tableName,
					key = k,
					select = element.aliveTime > 0.2,
					click = function()
						languagesPanel.data.SetLanguage(Language.tableName, k)
					end,
				}
			
			newDataItems[k].data.group = group
			newDataItems[k].data.sortName = language.name
			newDataItems[k].text = language.name
			children[#children+1] = newDataItems[k]
		end

		table.sort(children, SortGroupedList)

		sectionHeadings = newHeadings
		dataItems = newDataItems
		element.children = children
	end,
}

local leftPanel = gui.Panel{
	selfStyle = {
		flow = 'vertical',
		height = '100%',
		width = 'auto',
	},

	itemListPanel,
	Compendium.AddButton{
		click = function()
			dmhub.SetAndUploadTableItem(Language.tableName, Language.CreateNew())
		end,
	}
}

parentPanel.children = {leftPanel, languagesPanel}
end

--vback
local ShowTitlesPanel = function(parentPanel)
	local tableName = Title.tableName

	local titlePanel = Title.CreateEditor()

	---@type Panel
	local itemsListPanel = nil

	local titleItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local titlesTable = dmhub.GetTable(tableName) or {}
			local newTitleItems = {}

			for k,item in pairs(titlesTable) do
				newTitleItems[k] = titleItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = tableName,
					key = k,
					click = function()
						titlePanel.data.SetTitle(tableName, k)
					end,
				}

				newTitleItems[k].text = item.name

				children[#children+1] = newTitleItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			titleItems = newTitleItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,

		AddButton{

			click = function(element)
				dmhub.Debug('ADD CHARACTER RESOURCE')
				dmhub.SetAndUploadTableItem(tableName, Title.CreateNew())
			end,
		}

	}

	parentPanel.children = {leftPanel, titlePanel}
end


--nice generic example panel.
local ShowAttributeGeneratorPanel = function(parentPanel)
	local tableName = AttributeGenerator.tableName

	local editorPanel = AttributeGenerator.CreateEditor()
	local editorContainerPanel = gui.Panel{
		width = 900,
		height = "95%",
		vscroll = true,
		editorPanel,
	}

	---@type Panel
	local itemsListPanel = nil

	local items = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local dataTable = dmhub.GetTable(tableName) or {}
			local newItems = {}

			for k,item in pairs(dataTable) do
				newItems[k] = items[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = tableName,
					key = k,
					obliterateOnDelete = true,
					click = function()
						editorPanel.data.SetData(k)
					end,
				}

				newItems[k].text = item.name

				children[#children+1] = newItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			items = newItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,

		AddButton{

			click = function(element)
				dmhub.SetAndUploadTableItem(tableName, AttributeGenerator.CreateNew())
			end,
		}

	}

	parentPanel.children = {leftPanel, editorContainerPanel}
end

local ShowEquipmentCategoriesPanel = function(parentPanel)

	local equipmentCatPanel = gui.Panel{
		width = 1200,
		height = "100%",
		halign = "left",
		flow = "vertical",
		pad = 20,
		borderBox = true,
	}

	local SetId = function(id)
		local dataTable = dmhub.GetTable("equipmentCategories") or {}
		local data = dataTable[id]
		local UploadData = function()
			dmhub.SetAndUploadTableItem("equipmentCategories", data)
		end

		local children = {}

        children[#children+1] = gui.Panel{
            classes = {"formStackedRow", "devonly"},
			gui.Label{
				classes = {"formStacked"},
				text = "GUID:",
			},
            gui.Input{
                classes = {"formStacked"},
                text = data.id,
            },
        }

		--the name of the item.
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Name:",
			},
			gui.Input{
				classes = {"formStacked"},
				text = data.name,
				change = function(element)
					data.name = element.text
					UploadData()
				end,
			},
		}

		local supersets = {
			{
				id = 'none',
				text = '(None)',
			}
		}
		for k,cat in pairs(dataTable) do
			if k ~= data.id and (not cat:try_get("hidden")) then
				supersets[#supersets+1] = {
					id = k,
					text = cat.name,
				}
			end
		end

		table.sort(supersets, function(a,b) return a.text < b.text end)

		--the superset of this item.
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Parent Category:",
			},
			gui.Dropdown{
				classes = {"formStacked"},
				options = supersets,
				idChosen = data:try_get("superset", "none"),

				change = function(element)
					---@cast element Dropdown
					--the options' ids are category keys (strings) or 'none'.
					local val = element.idChosen --[[@as string|nil]]
					if val == 'none' then
						val = nil
					end

					data.superset = val
					UploadData()
				end,
			},
		}

		--the editor type this category uses
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Editor Type:",
			},
			gui.Dropdown{
				classes = {"formStacked"},
				options = {
					{
						id = "Weapon",
						text  = "Weapon",
					},
					{
						id = "Armor",
						text  = "Armor",
					},
					{
						id = "Shield",
						text  = "Shield",
					},
					{
						id = "Gear",
						text  = "Gear",
					},
				},
				idChosen = data.editorType,

				change = function(element)
					---@cast element Dropdown
					data.editorType = element.idChosen --[[@as string]]
					UploadData()
				end,
			},
		}

		local checkboxes = {
			{ text = "Has Proficiency", field = "allowProficiency" },
			{ text = "Individual Items have Proficiency", field = "allowIndividualProficiency" },
			{ text = "Unarmored", field = "isUnarmored" },
			{ text = "Tools", field = "isTool" },
			{ text = "Martial Weapons", field = "isMartial" },
			{ text = "Melee Weapons", field = "isMelee" },
			{ text = "Ranged Weapons", field = "isRanged" },
			{ text = "Is Ammunition", field = "isAmmo" },
			{ text = "Is Light Source", field = "isLightSource" },
			{ text = "Sold in Quantity", field = "isQuantity" },
			{ text = "Is Treasure", field = "isTreasure" },
			{ text = "Is Artifact", field = "isArtifact" },
			{ text = "Equipment Packs", field = "isPacks" },
		}
		table.sort(checkboxes, function(a,b) return a.text < b.text end)
		for _,cb in ipairs(checkboxes) do
			children[#children+1] = gui.Panel{
				classes = {"formStackedRow"},
				gui.Check{
					text = cb.text,
					value = data:try_get(cb.field, false),
					change = function(element)
						data[cb.field] = element.value
						UploadData()
					end,
				},
			}
		end



		equipmentCatPanel.children = children

	end

	---@type Panel
	local itemsListPanel = nil

	local dataItems = {}

	--step through the category's parents and return a list of categories.
	local GetCategoryParents = function(k)
		local dataTable = dmhub.GetTable("equipmentCategories") or {}

		local result = {}

		local count = 1
		while k ~= nil and dataTable[k] ~= nil and count < 5 do
			table.insert(result, 1, dataTable[k])
			k = dataTable[k]:try_get('superset')
			count = count + 1
		end

		return result
		
	end


	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local dataTable = dmhub.GetTable("equipmentCategories") or {}
			local newDataItems = {}

			for k,item in pairs(dataTable) do
				newDataItems[k] = dataItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = "equipmentCategories",
					key = k,
					click = function()
						SetId(k)
					end,
					data = {
					},
				}

				newDataItems[k].text = item.name
				newDataItems[k].data.cats = GetCategoryParents(k)
				newDataItems[k].x = 10*#newDataItems[k].data.cats

				children[#children+1] = newDataItems[k]
			end

			table.sort(children, function(a,b)
				for i=1,math.min(#a.data.cats,#b.data.cats) do
					if a.data.cats[i].name < b.data.cats[i].name then
						return true
					elseif a.data.cats[i].name > b.data.cats[i].name then
						return false
					end
				end

				return #a.data.cats < #b.data.cats
			end)

			dataItems = newDataItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				dmhub.SetAndUploadTableItem("equipmentCategories", EquipmentCategory.CreateNew())
			end,
		}
	}

	parentPanel.children = {leftPanel, equipmentCatPanel}
end

local ShowArtistsPanel = function(parentPanel)
	
	local dataItems = {}

	local artistsPanel = Artist.CreateEditorPanel()

	artistsPanel:SetClass("hidden", true)

	local itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local dataTable = assets.artists or {}

			local newDataItems = {}

			for k,item in pairs(dataTable) do
				newDataItems[k] = dataItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					click = function()
						artistsPanel:SetClass("hidden", false)
						artistsPanel:FireEventTree("artist", dataTable[k])
					end,
				}

				local desc = item.name
				if desc == nil or desc == "" then
					desc = "(unnamed)"
				end

				newDataItems[k].text = desc

				children[#children+1] = newDataItems[k]
			end

			dataItems = newDataItems
			element.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				assets:AddAndUploadArtist()
			end,
		}
	}

	parentPanel.children = {leftPanel, artistsPanel}	
end

local ShowImageFoldersPanel = function(parentPanel)
	local imagesPanel = gui.Panel{
		width = 1200,
		height = "95%",
		halign = "left",
		flow = "vertical",
		pad = 20,
		borderBox = true,
	}

	---@type Panel
	local itemsListPanel = nil

	local SetId = function(id)
		local dataTable = assets.imageLibrariesTable
		local data = dataTable[id]
		local UploadData = function()
			data:Upload()
		end

		local children = {}

		if dmhub.GetSettingValue("dev") then

			--the guid of the item.
			children[#children+1] = gui.Panel{
				classes = {'formStackedRow'},
				gui.Label{
					classes = {'formStacked'},
					text = 'ID (dev only):',
				},
				gui.Input{
					classes = {'formStacked'},
					text = data.guid,
				},
			}
		end

		--name/description
		children[#children+1] = gui.Panel{
			classes = {'formStackedRow'},
			gui.Label{
				classes = {'formStacked'},
				text = 'Name:',
			},
			gui.Input{
				classes = {'formStacked'},
				text = data.name,
				change = function(element)
					data.name = element.text
					printf("NAME:: x change to (%s) / %s", element.text, data.name)
					UploadData()
				end,
			},
		}

		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {'formStacked'},
				text = "Image Type:",
			},

			gui.Dropdown{
				classes = {'formStacked'},
				idChosen = data.imageType,
				change = function(element)
					---@cast element Dropdown
					data.imageType = element.idChosen --[[@as string]]
					UploadData()
				end,
				options = {
					{
						id = "none",
						text = "None",
					},
					{
						id = "avatar",
						text = "Avatar",
					},
				}
			}
		}

		--gm only.
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Check{
				text = "Hidden from Players",
				value = data.gmonly,
				change = function(element)
					data.gmonly = element.value
					UploadData()
				end,
			},
		}

		if dmhub.isAdminAccount then
			children[#children+1] = gui.Panel{
				classes = {"formStackedRow"},

				gui.Label{
					classes = {"formStacked"},
					text = "Artist:",
				},

				gui.Dropdown{
					classes = {"formStacked"},

					create = function(element)
						local options = {}

						for artistid,artist in pairs(assets.artists) do
							options[#options+1] = {
								id = artistid,
								text = artist.name,
							}
						end

						table.sort(options, function(a,b) return a.text < b.text end)

						table.insert(options, 1, {
							id = "none",
							text = "(None)",
						})

						element.options = options

						local artistid = data.artistid
						if artistid == nil or artistid == "" then
							artistid = "none"
						end
						element.idChosen = artistid


					end,

					change = function(element)
						---@cast element Dropdown
						if element.idChosen == "none" then
							data.artistid = nil
						else
							data.artistid = element.idChosen --[[@as string]]
						end

						UploadData()
					end,
				},
			}
		end



		imagesPanel.children = children

	end

	local dataItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local dataTable = assets.imageLibrariesTable

			local newDataItems = {}

			for k,item in pairs(dataTable) do
				if (not item.hidden) and (item.extension) then
					newDataItems[k] = dataItems[k] or CreateListItem{
						select = element.aliveTime > 0.2,
						click = function()
							SetId(k)
						end,
					}

					local desc = item.name
					if desc == nil or desc == "" then
						desc = "(unnamed)"
					end

					newDataItems[k].data.ord = item.name

					newDataItems[k].text = desc

					children[#children+1] = newDataItems[k]
				end
			end

			table.sort(children, function(a,b) return a.data.ord < b.data.ord end)

			dataItems = newDataItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				assets:CreateNewImageLibrary()
			end,
		}
	}

	parentPanel.children = {leftPanel, imagesPanel}

end

local ShowImageAtlasPanel = function(parentPanel)
	local imagesPanel = gui.Panel{
		width = 1200,
		height = "95%",
		halign = "left",
		flow = "vertical",
		pad = 20,
		borderBox = true,
	}

	---@type Panel
	local itemsListPanel = nil

	local SetId = function(id)
		local dataTable = assets.imageAtlasTable
		local data = dataTable[id]
		local UploadData = function()
			data:Upload()
		end

		local children = {}

		if dmhub.GetSettingValue("dev") then

			--the guid of the item.
			children[#children+1] = gui.Panel{
				classes = {'formStackedRow'},
				gui.Label{
					classes = {'formStacked'},
					text = 'ID (dev only):',
				},
				gui.Input{
					classes = {'formStacked'},
					text = data.id,
					change = function(element)
						element.text = data.id
					end,
				},
			}
		end

		--name/description
		children[#children+1] = gui.Panel{
			classes = {'formStackedRow'},
			gui.Label{
				classes = {'formStacked'},
				text = 'Name:',
			},
			gui.Input{
				classes = {'formStacked'},
				text = data.description,
				change = function(element)
					data.description = element.text
					UploadData()
				end,
			},
		}

		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Tiling:",
			},
			gui.Panel{
				flow = "horizontal",
				width = "auto",
				height = "auto",
				halign = "left",
				gui.Input{
					text = tostring(data.xdiv),
					valign = "center",
					width = 20,
					characterLimit = 2,
					placeholderText = "",
					change = function(element)
						local n = tonumber(element.text)
						if n == nil or round(n) ~= n or n < 1 or n > 16 then
							element.text = tostring(data.xdiv)
							return
						end

						data.xdiv = n
						UploadData()
					end,
				},
				gui.Label{
					text = "x",
					valign = "center",
					textAlignment = "center",
					width = 10,
					hmargin = 12,
				},
				gui.Input{
					text = tostring(data.ydiv),
					valign = "center",
					width = 20,
					characterLimit = 2,
					placeholderText = "",
					change = function(element)
						local n = tonumber(element.text)
						if n == nil or round(n) ~= n or n < 1 or n > 16 then
							element.text = tostring(data.ydiv)
							return
						end

						data.ydiv = n
						UploadData()
					end,
				},
			},
		}

		local m_x = nil
		local m_y = nil

		--show the image.
		children[#children+1] = gui.Panel{
			classes = {"image", "bordered"},
			id = "tokenFrameImage",
			width = 512,
			height = 512,
			halign = "left",
			bgimage = id,
			vmargin = 10,
			thinkTime = 0.2,
			think = function(element)
				local x = data.xdiv
				local y = data.ydiv

				if m_x == x and m_y == y then
					return
				end

				m_x = x
				m_y = y

				element.children = {
					gui.Panel{
						flow = "horizontal",
						width = "100%",
						height = "100%",
						create = function(element)
							local children = {}
							for i=1,x-1 do
								children[#children+1] = gui.Panel{
									classes = {"image"},
									width = 1,
									height = "100%",
									lmargin = 512/x,
									bgimage = "panels/square.png",
									halign = "left",
								}
							end

							element.children = children
						end,
					},
					gui.Panel{
						flow = "vertical",
						width = "100%",
						height = "100%",
						create = function(element)
							local children = {}
							for i=1,y-1 do
								children[#children+1] = gui.Panel{
									classes = {"image"},
									width = "100%",
									height = 1,
									tmargin = 512/y,
									bgimage = "panels/square.png",
									valign = "top",
								}
							end

							element.children = children
						end,
					},
				}
			end,
			imageLoaded = function(element)
				if element.bgsprite == nil then
					return
				end

				local maxDim = max(element.bgsprite.dimensions.x, element.bgsprite.dimensions.y)
				local xratio = (element.bgsprite.dimensions.x)/maxDim
				local yratio = (element.bgsprite.dimensions.y)/maxDim

				element.selfStyle.width = string.format("%0.2f", 512*xratio)
				element.selfStyle.height = string.format("%0.2f", 512*yratio)
			end,

			rightClick = function(element)
				if dmhub.GetSettingValue("dev") then
					element.popup = gui.ContextMenu{
						entries = {
							{
								text = "Open Image URL",
								click = function()
									data:OpenImageUrl()
									element.popup = nil
								end,
							},
						}
					}
				end
			end,
		}

		children[#children+1] = gui.Button{
			classes = {"sizeL"},
			text = "DELETE",
			halign = "right",
			click = function(element)
				local nextItem = nil
				local found = false
				for i,child in ipairs(itemsListPanel.children) do
					if child == element then
						found = true
					elseif found then
						nextItem = child
						found = false
					end
				end

				if nextItem == nil and itemsListPanel.children[1] ~= element then
					nextItem = itemsListPanel.children[1]
				end

				if nextItem ~= nil then
					nextItem:FireEvent("click")
				end
				data:Delete()
			end,
		}

		imagesPanel.children = children

	end

	local dataItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local dataTable = assets.imageAtlasTable

			print("RefreshAssets...")

			local newDataItems = {}

			for k,item in pairs(dataTable) do
			print("RefreshAssets", k)
				newDataItems[k] = dataItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					click = function()
						SetId(k)
					end,
				}

				local desc = item.description
				if desc == nil or desc == "" then
					desc = "(unnamed)"
				end

				newDataItems[k].data.ord = item.description

				newDataItems[k].text = desc

				children[#children+1] = newDataItems[k]
			end

			table.sort(children, function(a,b) return a.data.ord < b.data.ord end)
			print("RefreshAssets HAVE ", #children)

			dataItems = newDataItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				dmhub.OpenFileDialog{
					id = "Images",
					extensions = {"jpeg", "jpg", "png", "mp4", "webm", "webp"},
					multiFiles = true,
					prompt = "Choose image or video to use for particle atlas",
					open = function(path)

						assets:UploadImageAtlasAsset{
							error = function(msg)
							end,
							upload = function(guid)
								itemsListPanel:FireEvent('refreshAssets')
							end,
							path = path,
						}
					end,
				}
			end,
		}
	}

	parentPanel.children = {leftPanel, imagesPanel}
end

local ShowImagesPanel = function(parentPanel, imageType)
	local imagesPanel = gui.Panel{
		width = 1200,
		height = "95%",
		halign = "left",
		flow = "vertical",
		pad = 20,
		borderBox = true,
	}

	---@type Panel
	local itemsListPanel = nil

	local SetId = function(id)
		local dataTable = assets.imagesByTypeTable[imageType] or {}
		local data = dataTable[id]
		local UploadData = function()
			data:Upload()
		end

		local children = {}

		if dmhub.GetSettingValue("dev") then

			--the guid of the item.
			children[#children+1] = gui.Panel{
				classes = {'formStackedRow'},
				gui.Label{
					classes = {'formStacked'},
					text = 'ID (dev only):',
				},
				gui.Input{
					classes = {'formStacked'},
					text = data.id,
					change = function(element)
						element.text = data.id
					end,
				},
			}
		end

		--name/description
		children[#children+1] = gui.Panel{
			classes = {'formStackedRow'},
			gui.Label{
				classes = {'formStacked'},
				text = 'Name:',
			},
			gui.Input{
				classes = {'formStacked'},
				text = data.description,
				change = function(element)
					data.description = element.text
					UploadData()
				end,
			},
		}

		--ordering
		children[#children+1] = gui.Panel{
			classes = {'formStackedRow'},
			gui.Label{
				classes = {'formStacked'},
				text = 'Ordering:',
			},
			gui.Input{
				classes = {'formStacked'},
				text = tostring(data.ord),
				change = function(element)
					data.ord = tonumber(element.text) or 0
					UploadData()
				end,
			},
		}

		--zoom.
		children[#children+1] = gui.Panel{
			classes = {'formStackedRow'},
			gui.Label{
				classes = {'formStacked'},
				text = 'Zoom:',
			},
			gui.Input{
				classes = {'formStacked'},
				text = tostring(data.tokenZoom),
				change = function(element)
					data.tokenZoom = tonumber(element.text) or 0
					UploadData()
				end,
			},
		}

		--show the image.
		children[#children+1] = gui.Panel{
			classes = {"image", "bordered"},
			id = "tokenFrameImage",
			width = 256,
			height = 256,
			halign = "left",
			bgimage = id,
			vmargin = 10,
			imageLoaded = function(element)
				if element.bgsprite == nil then
					return
				end

				local maxDim = max(element.bgsprite.dimensions.x, element.bgsprite.dimensions.y)
				local xratio = (element.bgsprite.dimensions.x)/maxDim
				local yratio = (element.bgsprite.dimensions.y)/maxDim

				element.selfStyle.width = string.format("%0.2f", 256*xratio)
				element.selfStyle.height = string.format("%0.2f", 256*yratio)
			end,

			rightClick = function(element)
				if dmhub.GetSettingValue("dev") then
					element.popup = gui.ContextMenu{
						entries = {
							{
								text = "Open Image URL",
								click = function()
									data:OpenImageUrl()
									element.popup = nil
								end,
							},
						}
					}
				end
			end,
		}

		children[#children+1] = gui.Button{
			classes = {"sizeL"},
			text = "DELETE",
			halign = "right",
			click = function(element)
				local nextItem = nil
				local found = false
				for i,child in ipairs(itemsListPanel.children) do
					if child == element then
						found = true
					elseif found then
						nextItem = child
						found = false
					end
				end

				if nextItem == nil and itemsListPanel.children[1] ~= element then
					nextItem = itemsListPanel.children[1]
				end

				if nextItem ~= nil then
					nextItem:FireEvent("click")
				end
				data:Delete()
			end,
		}

		imagesPanel.children = children

	end

	local highestOrd = 0

	local dataItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local dataTable = assets.imagesByTypeTable[imageType] or {}

			local newDataItems = {}

			for k,item in pairs(dataTable) do
				newDataItems[k] = dataItems[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					click = function()
						SetId(k)
					end,
				}

				local desc = item.description
				if desc == nil or desc == "" then
					desc = "(unnamed)"
				end

				if item.ord > highestOrd then
					highestOrd = item.ord
				end

				newDataItems[k].data.ord = item.ord

				newDataItems[k].text = desc

				children[#children+1] = newDataItems[k]
			end

			table.sort(children, function(a,b) return a.data.ord < b.data.ord end)

			dataItems = newDataItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				dmhub.OpenFileDialog{
					id = "Images" .. imageType,
					extensions = {"jpeg", "jpg", "png", "mp4", "webm", "webp"},
					multiFiles = true,
					prompt = "Choose image or video to use for avatar frame",
					open = function(path)

						highestOrd = highestOrd+1
						assets:UploadImageAsset{
							error = function(msg)
							end,
							upload = function(guid)
								itemsListPanel:FireEvent('refreshAssets')
							end,
							description = string.format("%s-%d", imageType, highestOrd),
							ord = highestOrd,
							path = path,
							imageType = imageType,
						}
					end,
				}
			end,
		}
	}

	parentPanel.children = {leftPanel, imagesPanel}
end

local ShowEmojiPanel = function(parentPanel, emojiType)

	local previewFloor = game.currentMap:CreatePreviewFloor("ObjectPreview")
	previewFloor.cameraPos = {x = -20, y = 0}
	previewFloor.cameraSize = 1

	local previewTokenId = previewFloor:CreateToken(-20, 0)

	game.Refresh()

	local emojiPanel = gui.Panel{
		width = 1200,
		height = "95%",
		halign = "left",
		flow = "vertical",
		pad = 20,
		borderBox = true,
		destroy = function(element)
			game.currentMap:DestroyPreviewFloor(previewFloor)
			game.Refresh()
		end,
	}

	local SetId = function(id)


		local data = assets.emojiTable[id]

		local emoteRefreshNeeded = true

		local UploadData = function()
			data:Upload()
			emoteRefreshNeeded = true
		end

		if data.styles == nil or #data.styles ~= 3 then
			data.styles = {
				{
					blend = "blend",
				},
				{
					selectors = {'fadein'},
					transitionTime = 0,
					opacity = 0,
				},
				{
					selectors = {'fadeout'},
					transitionTime = 0,
					opacity = 0,
				},
			}
		end

		local children = {}

		if dmhub.GetSettingValue("dev") then

			--the guid of the item.
			children[#children+1] = gui.Panel{
				classes = {'formStackedRow'},
				width = "30%",
				gui.Label{
					classes = {'formStacked'},
					text = 'ID (dev only):',
				},
				gui.Input{
					classes = {'formStacked'},
					text = data.id,
					change = function(element)
						element.text = data.id
					end,
				},
			}
		end

		--the name of the item.
		children[#children+1] = gui.Panel{
			classes = {'formStackedRow'},
			width = "30%",
			gui.Label{
				classes = {'formStacked'},
				text = 'Name:',
			},
			gui.Input{
				classes = {'formStacked'},
				text = data.description,
				change = function(element)
					data.description = element.text
					UploadData()
				end,
			},
		}

		--the category of the item.
		children[#children+1] = gui.Panel{
			classes = {'formStackedRow'},
			width = "30%",
			gui.Label{
				classes = {'formStacked'},
				text = 'Category:',
			},
			gui.Dropdown{
				classes = {'formStacked'},
				options = {
					{
						id = "Emoji",
						text = "Emoji",
					},
					{
						id = "Accessory",
						text = "Accessory",
					},
					{
						id = "Status",
						text = "Status",
					},
					{
						id = "Spellcasting",
						text = "Spellcasting",
					},
				},
				idChosen = data.emojiType,
				change = function(element)
					---@cast element Dropdown
					data.emojiType = element.idChosen
					UploadData()
				end,
			},
		}

		--preview of the video
		children[#children+1] = gui.Panel{
			halign = "left",
			valign = "top",
			width = 128,
			height = 128,
			bgcolor = 'white',
			bgimage = id,
		}

		--the x value of the item.
		children[#children+1] = gui.Panel{
			classes = {'formStackedRow'},
			width = "30%",
			gui.Label{
				classes = {'formStacked'},
				text = 'x:',
			},
			gui.Input{
				classes = {'formStacked'},
				text = data.x,
				change = function(element)
					data.x = element.text
					UploadData()
				end,
			},
		}

		--the y value of the item.
		children[#children+1] = gui.Panel{
			classes = {'formStackedRow'},
			width = "30%",
			gui.Label{
				classes = {'formStacked'},
				text = 'y:',
			},
			gui.Input{
				classes = {'formStacked'},
				text = data.y,
				change = function(element)
					data.y = element.text
					UploadData()
				end,
			},
		}

		--the width of the item.
		children[#children+1] = gui.Panel{
			classes = {'formStackedRow'},
			gui.Label{
				classes = {'formStacked'},
				text = 'Width:',
			},
			gui.Input{
				classes = {'formStacked'},
				text = data.displayWidth,
				change = function(element)
					data.displayWidth = element.text
					UploadData()
				end,
			},
		}

		--the height of the item.
		children[#children+1] = gui.Panel{
			classes = {'formStackedRow'},
			gui.Label{
				classes = {'formStacked'},
				text = 'Height:',
			},
			gui.Input{
				classes = {'formStacked'},
				text = data.displayHeight,
				change = function(element)
					data.displayHeight = element.text
					UploadData()
				end,
			},
		}

		--the blend mode of the item.
		children[#children+1] = gui.Panel{
			classes = {'formStackedRow'},
			gui.Label{
				classes = {'formStacked'},
				text = 'Blend:',
			},
			gui.Dropdown{
				classes = {'formStacked'},
				options = {
					{
						id = "blend",
						text = "Blend",
					},
					{
						id = "add",
						text = "Add",
					},

				},
				idChosen = data.styles[1].blend or "blend",
				change = function(element)
					---@cast element Dropdown
					data.styles[1].blend = element.idChosen
					UploadData()
				end,
			},
		}

		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Check{
				text = "Looping",
				value = data.looping,
				change = function(element)
					data.looping = element.value
					data.fadetime = cond(data.looping, 0.5)
					data.styles[2].transitionTime = cond(data.looping, 0.5, 0)
					data.styles[3].transitionTime = cond(data.looping, 0.5, 0)

					UploadData()
					emojiPanel:FireEventTree("refreshLoop")
				end,
			},
		}

		local finishEmojiOptions = {
			{
				id = "none",
				text = "Choose Finish...",
			}
		}
		for k,emoji in pairs(assets.emojiTable) do
			if emoji.emojiType == emojiType and k ~= id then
				finishEmojiOptions[#finishEmojiOptions+1] = {
					id = k,
					text = emoji.description,
				}
			end
		end

		children[#children+1] = gui.Panel{
			classes = {'formStackedRow'},
			gui.Label{
				classes = {'formStacked'},
				text = 'Finish:',
			},
			gui.Dropdown{
				classes = {"formStacked", cond(not data.looping, "collapseAnim")},
				options = finishEmojiOptions,
				idChosen = data.finishEmoji or "none",
				refreshLoop = function(element)
					element:SetClass("collapseAnim", not data.looping)
				end,

				change  = function(element)
					---@cast element Dropdown
					data.finishEmoji = element.idChosen
					UploadData()
				end,
			},
		}


		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Check{
				text = "Mask",
				value = data.mask,
				change = function(element)
					data.mask = element.value
					UploadData()
				end,
			},
		}

		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Check{
				text = "Behind Token",
				value = data.behind,
				change = function(element)
					data.behind = element.value
					UploadData()
				end,
			},
		}

		local childEmojiPanel = gui.Panel{
			halign = "left",
			width = "auto",
			height = "auto",
			flow = "vertical",
			recalculate = function(element)

				local children = {}
				for i,emojiKey in ipairs(data.childEmoji) do
					local index = i
					local childEmoji = assets.emojiTable[emojiKey]
					if childEmoji ~= nil then
						local mypanel
						mypanel = gui.Panel{
							width = 200,
							height = 30,
							halign = "left",
							flow = "horizontal",
							gui.Label{
								classes = {"sizeL"},
								width = 180,
								height = 30,
								text = childEmoji.description,
							},
							gui.Button{
								classes = {"closeButton"},
								valign = "center",
								click = function(element)
									local items = data.childEmoji
									table.remove(items, index)
									data.childEmoji = items
									UploadData()
									mypanel:DestroySelf()
								end
							}
						}

						children[#children+1] = mypanel
					end
				end

				element.children = children

			end,
			create = function(element)
				element:FireEvent("recalculate")
			end,
		}

		children[#children+1] = childEmojiPanel

		local otherEffectOptions = {
			{
				id = "choose",
				text = "Add Emoji...",
			}
		}

		for k,emoji in pairs(assets.emojiTable) do
			if emoji.emojiType == data.emojiType and id ~= k then
				otherEffectOptions[#otherEffectOptions+1] = {
					id = k,
					text = emoji.description,
				}
			end
		end

		table.sort(otherEffectOptions, function(a,b) return a.text < b.text end)

		children[#children+1] = gui.Dropdown{
			options = otherEffectOptions,
			idChosen = "choose",
			halign = "left",
			width = 200,
			change = function(element)
				if element.idChosen ~= "choose" then
					local items = data.childEmoji
					items[#items+1] = element.idChosen
					data.childEmoji = items

					UploadData()
					childEmojiPanel:FireEvent("recalculate")

					element.idChosen = "choose"
				end
			end,
		}

		--[[
		--the fade time of the item.
		children[#children+1] = gui.Panel{
			classes = {'formPanel'},
			gui.Label{
				text = 'Fade Time:',
				valign = 'center',
				minWidth = 100,
			},
			gui.Input{
				text = data.fadetime,
				change = function(element)
					data.fadetime = element.text
					UploadData()
				end,
			},
		}

		children[#children+1] = gui.Panel{
			bgimage = id,
			bgcolor = "white",
			halign = "left",
			width = data.displayWidth,
			height = data.displayHeight,
		}

		local styleStatusText = gui.Label{
			fontSize = 12,
			halign = "left",
			width = "auto",
			height = "auto",
			minWidth = 20,
			minHeight = 20,
			valign = "top",
			vmargin = 8,
			text = "",
		}

		local styleText = gui.Input{
			valign = "top",
			halign = "left",
			multiline = true,
			width = 400,
			minHeight = 80,
			textAlignment ="topleft",
			height = 'auto',
			fontSize = 18,
			placeholderText = "Enter styles in here...",
			text = "",
			create = function(element)
				if data.styles ~= nil then
					element.text = dmhub.ToJson(data.styles)
					UploadData()
				end
			end,
			edit = function(element)
				styleStatusText.text = ""
			end,
			change = function(element)
				if element.text == '' then
					styleStatusText.text = ""
					data.styles = nil
					UploadData()
					return
				end
				local result = dmhub.EvalWithErrorCode('return ' .. element.text)
				if result.success then
					data.styles = result.data
					styleStatusText.text = ""
					UploadData()
				else
					styleStatusText.text = "Could not recognize styles"
				end
			end,
		}

		children[#children+1] = styleText
		children[#children+1] = styleStatusText

		--]]

		children[#children+1] = gui.Button{
			classes = {"sizeL"},
			text = "Delete",
			halign = "left",
			valign = "bottom",
			click = function(element)
				data:Delete()
				UploadData()
			end,
		}

		children[#children+1] = gui.Panel{
			width = "auto",
			height = "auto",
			floating = true,
			-- x = -40,
			halign = "right",
			valign = "top",
			flow = "vertical",

			gui.Panel{
				bgimage = "#MapPreview" .. previewFloor.floorid,
				bgcolor = "white",
				cornerRadius = 12,
				width = math.floor(1920/2.5),
				height = math.floor(1080/2.5),

				thinkTime = 0.2,

				think = function(element)
					if emoteRefreshNeeded then
						emoteRefreshNeeded = false

						local token = dmhub.GetTokenById(previewTokenId)
						if token == nil then
							return
						end
						token.properties:RemoveLoopingEmotes()
						if token.sheet ~= nil then
							token.sheet:FireEventTree("refresh")
						end

						token.properties:Emote(data.description)
						if token.sheet ~= nil then
							token.sheet:FireEventTree("refresh")
						end
					end
				end,
			},

			gui.Panel{
				halign = "center",
				width = "auto",
				height = "auto",
				vmargin = 4,
				flow = "horizontal",

				gui.Button{
					halign = "center",
					width = 120,
					height = 30,
					fontSize = 22,
					text = "Play",
					click = function(element)
						emoteRefreshNeeded = true
					end,
				},

				gui.Button{
					halign = "center",
					width = 120,
					height = 30,
					fontSize = 22,
					text = "Stop",
					click = function(element)
						emoteRefreshNeeded = false
						local token = dmhub.GetTokenById(previewTokenId)
						if token == nil then
							return
						end
						token.properties:RemoveLoopingEmotes()
						if token.sheet ~= nil then
							token.sheet:FireEventTree("refresh")
						end
					end,
				},

			}
		}


		emojiPanel.children = children

	end

	---@type Panel
	local itemsListPanel = nil

	local dataItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local dataTable = assets.emojiTable
			local newDataItems = {}

			for k,item in pairs(dataTable) do
				if item.emojiType == emojiType then
					newDataItems[k] = dataItems[k] or CreateListItem{
						select = element.aliveTime > 0.2,
						click = function()
							SetId(k)
						end,
					}

					newDataItems[k].text = item.description

					children[#children+1] = newDataItems[k]
				end
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			dataItems = newDataItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				dmhub.OpenFileDialog{
					id = "EmojiAsset",
					extensions = {"jpeg", "jpg", "png", "mp4", "webm", "webp", "gif"},
					prompt = "Choose image or video to use for emoji",
					open = function(path)

						assets:UploadEmojiAsset{
							error = function(msg)
								gui.ModalMessage{
									title = "Error",
									message = msg,
								}
							end,
							upload = function(guid)
								itemsListPanel:FireEvent('refreshAssets')
							end,
							path = path,
							emojiType = emojiType,
						}
					end,
				}
			end,
		}
	}

	parentPanel.children = {leftPanel, emojiPanel}

end

local ShowCodeModsPanel = function(parentPanel)
	---@type Panel
	local itemsListPanel = nil

	local m_search = nil

	local editorPanel = CodeMod.CreateEditor{
		search = function(element, str)
			m_search = str
			itemsListPanel:FireEventTree("search", str)
		end,
	}

	local dataItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)
			element:ScheduleEvent('refreshCode', 0.2)
		end,

		refreshCode = function(element)

			local children = {}
			local newDataItems = {}

			for _,modid in ipairs(code.loadedMods) do
				local mod = code.GetMod(modid)

				newDataItems[modid] = dataItems[modid] or CreateListItem{
					select = element.aliveTime > 0.2,
					lock = not mod.canedit,
					search = function(element, str)
						if str == nil or str == "" then
							element:SetClass("defocused", false)
						else
							local ignorecase = dmhub.GetSettingValue("codemodsearchinsensitive")
							local regex = dmhub.GetSettingValue("codemodsearchregex")
							local wholeword = dmhub.GetSettingValue("codemodsearchwholeword")
							local match = false
							for i,file in ipairs(mod.files) do
								if file:MatchesSearch(str, { ignorecase = ignorecase, wholeword = wholeword, regex = regex}) then
									match = true
									break
								end
							end

							element:SetClass("defocused", not match)
						end
					end,
					modified = function() return mod.isModified end,
					click = function()
						editorPanel:FireEvent("setmod", modid)
					end,

					rightClick = function(element)
						if code.CanDeleteMod(modid) then
							element.popup = gui.ContextMenu{
								entries = {
									{
										text = "Delete",
										click = function()
											code.DeleteMod(modid)
											element.popup = nil
										end,
									},
								}
							}
						end
					end,
				}


				newDataItems[modid].text = mod.name

				children[#children+1] = newDataItems[modid]
				newDataItems[modid]:FireEvent("search", m_search)
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			dataItems = newDataItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshCode')

    local addGameButton = nil
    if dmhub.isGameOwner then
        addGameButton = AddButton{
            click = function(element)
                code.CreateMod()
            end,
        }
    else
        addGameButton = gui.Label{
            text = "Only the game owner can create mods.",
            fontSize = 14,
            halign = "center",
            width = 220,
            height = "auto",
        }
    end

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
        addGameButton,
	}

	parentPanel.children = {leftPanel, editorPanel}
end

local ShowTranslationsPanel = function(parentPanel)
	---@type Panel
	local itemsListPanel = nil

	local editorPanel = Translation.CreateEditor()

	local dataItems = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)


			local children = {}
			local newDataItems = {}

			for _,transid in ipairs(i18n.translations) do
				local translation = i18n.GetTranslation(transid)
				--transid comes from i18n.translations, the same live collection.
				---@cast translation -nil

				newDataItems[transid] = dataItems[transid] or CreateListItem{
					select = element.aliveTime > 0.2,
					click = function()
						editorPanel:FireEvent("setid", transid)
					end,

					rightClick = function(element)
						element.popup = gui.ContextMenu{
							entries = {
								{
									text = "Delete",
									click = function()
										i18n.DeleteTranslation(transid)
										element.popup = nil
									end,
								},
							}
						}
					end,
				}


				newDataItems[transid].text = translation.name

				children[#children+1] = newDataItems[transid]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			dataItems = newDataItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')


	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		AddButton{

			click = function(element)
				i18n.CreateTranslation()
			end,
		}
	}

	parentPanel.children = {leftPanel, editorPanel}
end

local CompendiumSectionsRegistry = {

}

local CompendiumRegistry = {

}

-- Deep-link navigation (global search -> exact compendium item). A live
-- LibraryPanel publishes its navigate function here; Compendium.Open stashes a
-- pending request and the live panel (or a freshly-opened one) consumes it.
local g_pendingNavigation = nil
local g_libraryNavigate = nil

-- The compendium panel popped out into a native OS window (the companion-app
-- mechanism the character sheet uses), or nil while it lives in-app. Cleared
-- in the panel's destroy handler, which fires on every close path alike (the
-- pop-in button, Escape, the OS window's close button, the unload sweep).
local g_libraryPopout = nil

-- A Lua reload rebuilds the hud but never reaches a panel living in a native
-- OS window, so destroy it with the module; the engine then closes windows
-- whose panel died (the same sweep DocumentSystem's popouts rely on).
mod.unloadHandlers[#mod.unloadHandlers + 1] = function()
    if g_libraryPopout ~= nil and g_libraryPopout.valid then
        g_libraryPopout:DestroySelf()
    end
    g_libraryPopout = nil
end

local function ConsumePendingCompendiumNavigation()
    if g_pendingNavigation == nil or g_libraryNavigate == nil then
        return
    end
    local nav = g_pendingNavigation
    g_pendingNavigation = nil
    g_libraryNavigate(nav)
end


local LibraryPanel = function()
	--assigned below; declared first because the search handlers above it close over it.
	---@type Panel
	local resultPanel


	local contentPanel = gui.Panel{
		classes = {'content-panel'},
	}

	-- Active filter state, shared so the "Showing X of Y" summary can react to
	-- both typing and category changes. searchSummary is forward-declared and
	-- assigned when the menu column is built.
	local m_searchText = ""
	local m_currentCategory = nil
	-- Context-search provider spec, registered while this panel is open (create)
	-- and withdrawn in destroy. Held here so enumerate can keep its label in
	-- sync with the focused category.
	---@class CompendiumContextSearchSpec
	---@field id string
	---@field priority number
	---@field label string
	---@field enumerate fun(needle: string): table[]

	---@type CompendiumContextSearchSpec
	local m_contextSpec = nil
	local searchSummary = nil
	local allResultsItem = nil
	local compendiumSearchInput = nil

	-- Enumerable menu categories: those backed by a GetTable content type the
	-- user is allowed to see. The aggregated "all results" view and the
	-- "All results (N)" count both iterate this.
	local function EnumerableCategories()
		local cats = {}
		for _,opt in pairs(CompendiumRegistry) do
			if opt.contentType ~= nil and ((not opt.admin) or dmhub.isAdminGame) then
				cats[#cats+1] = opt
			end
		end
		table.sort(cats, function(a,b) return (a.text or "") < (b.text or "") end)
		return cats
	end

	-- Select the deep-link target item inside the just-opened category page.
	-- Most pages use shared CreateListItem rows (matched by name); Inventory
	-- (tbl_Gear) is the one bespoke page -- draggable item cards keyed by
	-- data.item.id whose press selects the item into the editor pane. The page
	-- builds asynchronously, so retry across a few frames until it appears.
	local function SelectTargetItem(opt, targetKey, attemptsLeft)
		if opt == nil or targetKey == nil or not contentPanel.valid then
			return
		end
		local t = dmhub.GetTable(opt.contentType) or {}
		local item = t[targetKey]
		if item == nil then
			return
		end

		local target = nil
		if opt.contentType == "tbl_Gear" then
			-- The Inventory page virtualises its card list and keeps its own
			-- filter, so drive that filter to the item name: it narrows the list
			-- to the match and realises the (otherwise off-screen) card so we can
			-- press it (press selects the item into the editor pane).
			local searchBox = contentPanel:FindChildRecursive(function(e)
				if not e.valid then
					return false
				end
				--probing every panel for the Input whose placeholder matches.
				---@cast e Panel|Input
				local ok, pt = pcall(function() return e.placeholderText end)
				return ok and pt == "Filter Inventory..."
			end)
			if searchBox ~= nil and item.name ~= nil and searchBox.text ~= item.name then
				searchBox.text = item.name
				searchBox:FireEvent("edit")
			end
			target = contentPanel:FindChildRecursive(function(e)
				return e.valid and e:HasClass("itemPanel")
					and e.data ~= nil and e.data.item ~= nil and e.data.item.id == targetKey
			end)
			-- Safety: if the item is genuinely not in this view (e.g. gated by a
			-- visibility toggle) and never realises, clear the filter we set on
			-- the final attempt so the user is left with the full browsable list,
			-- not an empty one.
			if target == nil and (attemptsLeft or 0) <= 1 and searchBox ~= nil and searchBox.text ~= "" then
				searchBox.text = ""
				searchBox:FireEvent("edit")
			end
		else
			-- Select the row by its exact key, not its display text. A
			-- soft-deleted (hidden) item keeps its row in the list (rendered
			-- collapsed) and, if it shares a name with a live item, a text
			-- match can press that stale row and open the deleted item. The key
			-- is unique, so it always selects the row the search result pointed
			-- at. Fall back to a name match (skipping collapsed/deleted rows)
			-- for any list page whose rows do not carry a key.
			target = contentPanel:FindChildRecursive(function(e)
				return e.valid and e:HasClass("list-item") and not e:HasClass("list-heading")
					and e.data ~= nil and e.data.key == targetKey
			end)
			if target == nil then
				local targetName = item.name
				if targetName ~= nil then
					target = contentPanel:FindChildRecursive(function(e)
						return e.valid and e:HasClass("list-item") and not e:HasClass("list-heading")
							and not e:HasClass("collapsed") and e.text == targetName
					end)
				end
			end
		end

		if target ~= nil then
			target:FireEvent("press")
			return
		end

		if (attemptsLeft or 0) > 0 then
			dmhub.Schedule(0.1, function()
				SelectTargetItem(opt, targetKey, attemptsLeft - 1)
			end)
		end
	end

	-- Open a category's page with the active filter applied (the click target
	-- for an aggregated result row). Mirrors a menu-category click: records the
	-- category, builds its page, then re-filters that page + the summary.
	local function openCategoryFiltered(opt, targetKey)
		if opt == nil or opt.click == nil then
			return
		end
		m_currentCategory = { contentType = opt.contentType, text = opt.text }
		opt.click(contentPanel)
		if m_searchText ~= "" then
			-- Classes used to get a narrower broadcast (editor only, not the list)
			-- on the belief that deep-matching every class cost seconds; measured
			-- 2026-06-12 the full sweep is milliseconds (the real cost had been the
			-- per-panel vscroll tax, fixed separately), so all categories now take
			-- the same path and the class LIST filters like every other page.
			contentPanel:FireEventTree("searchCompendium", m_searchText)
			if searchSummary ~= nil then
				searchSummary:FireEvent("searchCompendium", m_searchText)
			end
		end

		-- Open the specific item the user clicked. Pages build asynchronously
		-- (monitorAssets/refreshAssets debounce), so the row may not exist yet on
		-- the first frame -- retry a few frames until it appears, then press it.
		if targetKey ~= nil then
			SelectTargetItem(opt, targetKey, 20)
		end
	end

	-- Deep-link entry point: open the given category and select the target item,
	-- pre-filtering by the search needle so the page narrows to the match. This
	-- is the live navigate function published to g_libraryNavigate and driven by
	-- Compendium.Open (global-search click-through).
	local function navigate(nav)
		if nav == nil or nav.contentType == nil then
			return
		end
		-- Several categories can share a contentType. When they do, pick the
		-- highest opt.priority one so an arbitrary item always lands in the
		-- broadest category that contains it (priority defaults to 0; the tie-break
		-- is exercised by the contentTypes that do register multiple views).
		local opt = nil
		for _,o in pairs(CompendiumRegistry) do
			if o.contentType == nav.contentType and o.click ~= nil and ((not o.admin) or dmhub.isAdminGame) then
				if opt == nil or (o.priority or 0) > (opt.priority or 0) then
					opt = o
				end
			end
		end
		if opt == nil then
			return
		end

		local needle = nav.search or ""
		-- Set m_searchText synchronously so openCategoryFiltered can filter the
		-- page it is about to open, and ALSO show the needle in the filter box so
		-- the filter is visible and clearable. (It used to be hidden: clicking
		-- another category then showed "No matches in X" beside an apparently
		-- empty box.) Assigning .text fires the input's edit handler after
		-- editlag; by then the page is open, so that broadcast is an idempotent
		-- re-filter -- match sweeps are memoised and cheap.
		m_searchText = Search.Normalize(needle)
		if compendiumSearchInput ~= nil and compendiumSearchInput.text ~= needle then
			compendiumSearchInput.text = needle
		end

		openCategoryFiltered(opt, nav.targetKey)

		-- A popped-out compendium serves deep links too; bring its OS window
		-- to the front so the navigation is actually seen.
		if g_libraryPopout ~= nil and g_libraryPopout.valid then
			pcall(function() g_libraryPopout:RaiseNativeWindow() end)
		end
	end

	-- Render aggregated cross-category results into the content pane, grouped by
	-- category. Each group is capped so rendering stays bounded; the overflow
	-- row and any result row open that category's filtered page.
	local PER_GROUP_CAP = 20
	local m_aggGeneration = 0
	local function buildAggregated(needle)
		needle = Search.Normalize(needle)
		m_aggGeneration = m_aggGeneration + 1
		local generation = m_aggGeneration
		if needle == "" then
			contentPanel.children = {}
			return
		end

		-- Matching is cheap (~0.05s worst case across every table); the cost is
		-- RENDERING: broad needles produce 300+ labels, and panels pay a
		-- per-panel layout tax under vscroll. Collect all matches up front, then
		-- stream the labels in across frames so no single frame freezes.
		local groups = {}
		local totalResults = 0

		for _,opt in ipairs(EnumerableCategories()) do
			local t = dmhub.GetTable(opt.contentType)
			if t ~= nil then
				local keys = MatchKeysCached(opt.contentType, needle)
				if #keys > 0 then
					totalResults = totalResults + #keys
					keys = table.shallow_copy(keys)
					table.sort(keys, function(a,b)
						local na = (t[a] and t[a].name) or tostring(a)
						local nb = (t[b] and t[b].name) or tostring(b)
						return na < nb
					end)
					groups[#groups+1] = {opt = opt, t = t, keys = keys}
				end
			end
		end

		if totalResults == 0 then
			contentPanel.children = {
				gui.Label{
					classes = {'aggregateEmpty'},
					text = string.format('No results for "%s"', needle),
				},
			}
			return
		end

		local scrollPanel = gui.Panel{
			classes = {'aggregateResultsPanel'},
			vscroll = true,
			width = "100%",
			height = "100%",
			flow = "vertical",
		}
		contentPanel.children = {scrollPanel}

		local groupPanels = {}
		local gi = 1
		local rowIndex = 0 -- 0 = heading pending for the current group
		local function BuildChunk()
			if mod.unloaded or generation ~= m_aggGeneration or not scrollPanel.valid then
				return
			end

			local budget = 80
			while budget > 0 and gi <= #groups do
				local g = groups[gi]
				if rowIndex == 0 then
					groupPanels[#groupPanels+1] = gui.Label{
						classes = {'aggregateGroupHeading'},
						text = string.format("%s (%d)", g.opt.text, #g.keys),
					}
					rowIndex = 1
					budget = budget - 1
				elseif rowIndex <= math.min(#g.keys, PER_GROUP_CAP) then
					local capturedOpt = g.opt
					local capturedKey = g.keys[rowIndex]
					local item = g.t[capturedKey]
					local name = (item and item.name) or tostring(capturedKey)
					groupPanels[#groupPanels+1] = gui.Label{
						classes = {'aggregateResult'},
						text = Search.Highlight(name, needle),
						press = function()
							openCategoryFiltered(capturedOpt, capturedKey)
						end,
					}
					rowIndex = rowIndex + 1
					budget = budget - 1
				else
					if #g.keys > PER_GROUP_CAP then
						local capturedOpt = g.opt
						groupPanels[#groupPanels+1] = gui.Label{
							classes = {'aggregateMore'},
							text = string.format("+%d more in %s", #g.keys - PER_GROUP_CAP, g.opt.text),
							press = function()
								openCategoryFiltered(capturedOpt)
							end,
						}
						budget = budget - 1
					end
					gi = gi + 1
					rowIndex = 0
				end
			end

			scrollPanel.children = groupPanels

			if gi <= #groups then
				dmhub.Schedule(0.01, BuildChunk)
			end
		end

		BuildChunk()
	end

	-- "All results (N)" entry pinned to the top of the menu while filtering.
	-- Clicking it returns from a category page to the aggregated view. No
	-- hidden scope state: the menu always stays a visible navigator.
	allResultsItem = gui.Label{
		classes = {'list-item', 'compendiumAllResults', 'collapsed'},
		bold = true,
		text = "All results",
		press = function(element)
			m_currentCategory = nil
			-- Clear any selected category so its highlight drops, but do NOT
			-- mark this nav entry 'selected' itself: the {list-item, selected}
			-- wash (color @fgInverse) is more specific than our colour rule and
			-- would render the entry as dark, barely-legible text.
			for _,sibling in ipairs(element.parent.children) do
				sibling:SetClass('selected', false)
			end
			buildAggregated(m_searchText)
		end,
		searchCompendium = function(element, text)
			local needle = Search.Normalize(text)
			if needle == "" then
				element:SetClass("collapsed", true)
				return
			end

			local total = 0
			for _,opt in ipairs(EnumerableCategories()) do
				local t = dmhub.GetTable(opt.contentType)
				if t ~= nil then
					total = total + #MatchKeysCached(opt.contentType, needle)
				end
			end

			element:SetClass("collapsed", false)
			element.text = string.format("All results (%d)", total)
		end,
	}

	local recentsCache = nil
	local recentsHeading = nil
	local recentPanels = {}

	local recentsPanel = gui.Panel{
		width = "100%",
		height = "auto",
		flow = "vertical",
        classes = {"collapsed"}, --disable until we make it accurate.

		thinkTime = 0.5,
		think = function(element)
			if dmhub.DeepEqual(recentsCache, g_recentFeatureEdits) then
				return
			end

			if g_recentFeatureEdits == nil then
				recentsCache = nil
				recentsHeading = nil
				element.children = {}
				return
			end

			while #g_recentFeatureEdits > 6 do
				table.remove(g_recentFeatureEdits, 1)
			end

			recentsCache = DeepCopy(g_recentFeatureEdits)

			if #g_recentFeatureEdits == 0 then
				recentsHeading = nil
				element.children = {}
				return
			end

			recentsHeading = recentsHeading or CreateListHeading{
				text = "Recents",
			}

			local children = {recentsHeading}
			local newRecentPanels = {}

			for i=#g_recentFeatureEdits,1,-1 do
				local panel = recentPanels[g_recentFeatureEdits[i].path] or CreateListItem{
					text = "Unknown feature",
					click = function(element)
						if element.data.click ~= nil then
							element.data.click(element)
						end
					end,
					data = {
						index = i,
						click = nil,
					},
				}

				panel.data.index = i

				local entry = g_recentFeatureEdits[i]
				local f = FindFeatureFromPath(g_recentFeatureEdits[i].path)
				if f == nil then
					panel:SetClass("collapsed", true)
				else
					panel:SetClass("collapsed", false)
					panel.text = f.name
					panel.data.click = function(element)


                        entry.editor(element, f, function()

                            --get the object that this is inside.
                            local objTable = dmhub.GetTable(entry.tableid) or {}
                            local obj = objTable[entry.key]

                            if obj ~= nil then
                                dmhub.SetAndUploadTableItem(entry.tableid, obj)
                                print("Compendium: Save", entry.tableid, obj)
                            else
                                print("Compendium: Could not find object", entry.tableid, entry.key)
                            end
                        end)
					end
				end

				newRecentPanels[g_recentFeatureEdits[i].path] = panel

				children[#children+1] = panel
			end

			recentPanels = newRecentPanels

			element.children = children
		end,
	}

	recentsPanel:FireEvent("think")

	local children = {allResultsItem, recentsPanel}

	local permissionsTable = dmhub.GetTable(CompendiumPermission.tableName) or {}

    local sections = {}
    table.sort(CompendiumSectionsRegistry, function(a,b) return a.ord < b.ord end)

    for _,section in ipairs(CompendiumSectionsRegistry) do
        sections[#sections+1] = section.text
    end

	for _,section in ipairs(sections) do

		local keys = {}
		for k,v in pairs(CompendiumRegistry) do
			if v.section == section and ((not v.admin) or dmhub.isAdminGame) then
				keys[#keys+1] = k
			end
		end


		table.sort(keys)

		if #keys > 0 then
			local matchOptions = {}
			for _,k in ipairs(keys) do
				matchOptions[#matchOptions+1] = CompendiumRegistry[k]
			end
			children[#children+1] = CreateListHeading{
				text = section,
				matchOptions = matchOptions,
			}
		end

		for _,key in ipairs(keys) do
			--shallow copy the table so we can change the click function.
			local info = {}
			for k,v in pairs(CompendiumRegistry[key]) do
				info[k] = v
			end

			if info.click ~= nil then
				--the click registered with Compendium.Register, which takes the content panel.
				local fn = info.click
				---@cast fn fun(contentPanel: Panel)
				local sectionName = section
				local itemName = key
				local contentType = info.contentType
				info.click = function()
					track("compendium_view", {
						section = sectionName,
						item = itemName,
						dailyLimit = 30,
					})
					m_currentCategory = { contentType = contentType, text = itemName }
					fn(contentPanel)
					-- Keep the "Showing X of Y" summary in step with the newly
					-- opened category while a filter is active.
					if searchSummary ~= nil then
						searchSummary:FireEvent("searchCompendium", m_searchText)
					end
				end
			end

			local permissionKey = CompendiumPermission.TranslateKey(key)
			local showItem = true
			if dmhub.isDM then
				info.permissionKey = permissionKey
			elseif permissionsTable[permissionKey] ~= nil then
				if permissionsTable[permissionKey].visible == false then
					showItem = false
				end
			end

			if showItem then
				children[#children+1] = CreateListItem(info)
			end
		end
	end

	local uploadStatus = gui.Label{
		classes = {"hidden"},
		floating = true,
		halign = "right",
		valign = "bottom",

		width = 160,
		height = "auto",
		vpad = 20,
		hpad = 20,

		bgimage = "panels/square.png",
		bgcolor = "black",
		cornerRadius = 18,

		fontSize = 18,

		text = "Status",

		data = {
			eventHandlerGuids = {},
			expiryGuid = nil,
		},

		thinkTime = 0.5,

		scheduleExpire = function(element, delay)
			element:SetClass("hidden", false)
			local guid = dmhub.GenerateGuid()
			element.data.expiryGuid = guid
			dmhub.Schedule(delay, function()
				if element.valid and element.data.expiryGuid == guid then
					element:SetClass("hidden", true)
				end
			end)
		end,

		clearExpire = function(element)
			element:SetClass("hidden", false)
			element.data.expiryGuid = nil
		end,

		create = function(element)
			local guids = element.data.eventHandlerGuids
			guids[#guids+1] = dmhub.RegisterEventHandler("BeginUploadTableItems", function(tableName, uploadGuid)
				element.text = "Saving..."
				element:FireEvent("clearExpire")
			end)
			guids[#guids+1] = dmhub.RegisterEventHandler("SuccessUploadTableItems", function(tableName)
				element.text = "Saved."
				element:FireEvent("scheduleExpire", 3)
			end)
			guids[#guids+1] = dmhub.RegisterEventHandler("ErrorUploadTableItems", function(tableName)
				element.text = "Error saving"
				element:FireEvent("scheduleExpire", 5)
			end)
		end,

		destroy = function(element)
			for _,guid in ipairs(element.data.eventHandlerGuids) do
				dmhub.DeregisterEventHandler(guid)
			end
			element.data.eventHandlerGuids = {}
		end,
	}

	compendiumSearchInput = gui.SearchInput{
		width = 240,
		height = 20,
		fontSize = 16,
		-- "Filter" (not "Search") and positioned inside the compendium,
		-- so it reads distinct from the title-bar global search.
		placeholderText = "Filter Compendium...",
		bgcolor = "transparent",
		editlag = 0.4,
		edit = function(element)
			m_searchText = Search.Normalize(element.text)
			-- Fire the NORMALISED needle (lowercased + trimmed), not the raw text.
			-- List items re-normalise internally, but legacy MatchesSearchRecursive
			-- consumers (e.g. the class editor) match the needle verbatim against a
			-- lowercased haystack -- a raw mixed-case needle silently never matches.
			resultPanel:FireEventTree("searchCompendium", m_searchText)
			-- Default scope is ALL: with no category open, typing shows
			-- aggregated cross-category results. A category page filters
			-- itself (above) and is left untouched here.
			if m_currentCategory == nil then
				buildAggregated(m_searchText)
			end
		end,
	}

	-- "Showing X of Y" / "No matches" feedback for the open category's list.
	-- Driven by the current category + active filter; hidden when not filtering
	-- or no enumerable category is open.
	searchSummary = gui.Label{
		classes = {'compendiumSearchSummary', 'collapsed'},
		text = "",
		width = 240,
		height = "auto",
		searchCompendium = function(element, text)
			local needle = Search.Normalize(text)
			local cat = m_currentCategory
			if needle == "" or cat == nil or cat.contentType == nil then
				element:SetClass("collapsed", true)
				return
			end

			local t = dmhub.GetTable(cat.contentType)
			if t == nil then
				element:SetClass("collapsed", true)
				return
			end

			local total = 0
			for _ in unhidden_pairs(t) do total = total + 1 end
			local shown = #MatchKeysCached(cat.contentType, needle)

			element:SetClass("collapsed", false)
			element:SetClass("emptyState", shown == 0)
			if shown == 0 then
				element.text = string.format("No matches in %s", cat.text or "this category")
			else
				element.text = string.format("Showing %d of %d", shown, total)
			end
		end,
	}

	--"Pop out" corner button: parented into the launchable HOST (the framed
	--panel that also owns the close X) once we land in the hierarchy, so the
	--two buttons share a row -- the X sits at hmargin/tmargin 6, this one 6px
	--to its left. It dies with the host on every path that destroys it,
	--including the popout itself (the popped window's corner control is the
	--pop-in button instead). borderWidth 0 matches the X's borderless glyph
	--chrome.
	local popoutButton = gui.Button{
		classes = {"sizeXs"},
		icon = "drawsteel/Icons_Nav_MaxWindow.png",
		borderWidth = 0,
		floating = true,
		halign = "right",
		valign = "top",
		tmargin = 6,
		hmargin = 28,
		data = {},
		linger = function(element)
			gui.Tooltip("Pop out into its own window")(element)
		end,
		click = function(element)
			local root = element.data.libraryRoot
			if root ~= nil and root.valid then
				root:FireEvent("popoutCompendium")
			end
		end,
	}

	resultPanel = gui.Panel{
		classes = {'library-panel'},

		data = {
			poppedOut = false,
		},

		--Move the pop-out button into the launchable host's corner, beside
		--its close X. At create time we are not yet parented (the host
		--constructs content first), so retry briefly on a schedule -- the
		--same dance Audio's RaiseHostCloseButton does.
		attachPopoutButton = function(element)
			if (not element.valid) or (not popoutButton.valid) or element.data.poppedOut then
				return
			end
			local host = element:FindParentWithClass("framedPanel")
			if host == nil or (not host.valid) then
				element.data.popoutButtonAttempts = (element.data.popoutButtonAttempts or 0) + 1
				if element.data.popoutButtonAttempts < 10 then
					element:ScheduleEvent("attachPopoutButton", 0.05)
				end
				return
			end
			popoutButton.data.libraryRoot = element
			host:AddChild(popoutButton)
		end,

		--Escape: in-app the launchable host's floating close button claims
		--escape at this same priority and closes the whole dialog; this
		--handler replicates that path, and is the ONLY escape claimant in
		--the popped-out window's own chain (where that button no longer
		--exists). Either way the compendium ends up destroyed.
		captureEscape = true,
		escapePriority = EscapePriority.DMHUB_EXIT_TOOL_DIALOG,
		escape = function(element)
			if element.data.poppedOut then
				--destroying the popped panel closes the OS window (the
				--engine sweeps native windows whose panel died).
				element:DestroySelf()
				return
			end
			local host = element:FindParentWithClass("framedPanel")
			if host ~= nil and host.valid then
				host:FireEventTree("closePanel")
				host:DestroySelf()
			else
				element:DestroySelf()
			end
		end,

		--scheduled by the pop-out corner button: move the compendium into
		--its own native OS window (the companion-app mechanism the
		--character sheet uses), destroying the in-app launchable host it
		--leaves behind.
		popoutCompendium = function(element)
			if element.data.poppedOut then
				return
			end
			if not GameHud.instance or GameHud.instance.documentsPanel == nil or
				(not GameHud.instance.documentsPanel.valid) then
				return
			end
			local host = element:FindParentWithClass("framedPanel")

			element.data.poppedOut = true
			--owner-routed modals fired from inside the compendium land in
			--this window's own modal layer rather than the main window.
			element.data.nativeWindowRoot = true
			g_libraryPopout = element

			--the launchable host's presence ("Browsing Compendium") dies
			--with the host; carry our own while popped.
			element.data.popoutPresence = dmhub.PushUserRichStatus("Browsing Compendium")

			--become our own framed surface: the theme's framedPanel+toplevel
			--rules paint the opaque themed background the host used to
			--provide; the poppedOut rule pins opacity 1 / square corners.
			element:SetClass("framedPanel", true)
			element:SetClass("toplevel", true)
			element:SetClass("poppedOut", true)
			element.selfStyle.opacity = 1

			--the two-step popout: park off-screen under documentsPanel for
			--the layout passes between the reparent and MoveToNativeWindow
			--(the move measures the panel's rect to size the OS window, so
			--it must lay out in-hierarchy first, but must never be
			--user-visible in the app).
			element.x = -30000
			element:Unparent()
			GameHud.instance.documentsPanel:AddChild(element)

			if host ~= nil and host.valid then
				host:DestroySelf()
			end

			element:FireEventTree("popout")
			element:ScheduleEvent("popoutToNativeWindow", 0.15)
		end,

		popoutToNativeWindow = function(element)
			if mod.unloaded or (not element.valid) or (not element.data.poppedOut) then
				return
			end
			element:MoveToNativeWindow{
				scaling = 0.9,
				resizeable = true,
				title = "Compendium",
			}
		end,

		--fired by the native-window canvas when the popped-out window is
		--created and whenever the user resizes it (dims arrive in layout
		--units). Adopt the window's client size; the compendium's layout is
		--all percentages, so it reflows on its own.
		resize = function(element, w, h)
			if not element.data.poppedOut then
				return
			end
			element.x = 0
			element.selfStyle.width = w
			element.selfStyle.height = h
		end,

		--scheduled from create when a popped-out compendium already exists:
		--this freshly-launched in-app copy is stillborn -- dismiss it (and
		--the launchable host that built it) after the raise.
		dismissDuplicateLibrary = function(element)
			if not element.valid then
				return
			end
			local host = element:FindParentWithClass("framedPanel")
			if host ~= nil and host.valid then
				host:DestroySelf()
			else
				element:DestroySelf()
			end
		end,

		-- Theme provides label/button/input/dropdown/multiselect-chip vocabulary.
		-- Local extras here are surface-specific to the compendium library:
		-- the panel sizing (library-panel / content-panel / list-panel), the
		-- list-item state variants, and the search-result fade behavior.
		-- Pure theme overrides on {list-item} (fontSize 16, color white) and
		-- the duplicate {searchableLabel} color='white' rules were dropped so
		-- the library uses default theme styling.
		--
		-- Styles.Default is carried on the panel itself (not just inherited
		-- from the hud ancestors) because while POPPED OUT this panel is its
		-- own style-cascade root: without it the engine's global rules --
		-- notably 'collapsed-anim', which every expando collapse relies on --
		-- are simply not in scope in the OS window. In-app it duplicates
		-- rules already arriving from the hud root, which is harmless (the
		-- same pattern the character-sheet harness uses).
		styles = {
		Styles.Default,
		ThemeEngine.MergeStyles({
			{
				selectors = {'library-panel'},
				pad = 16,
				width = '100%-40',
				height = '100%-40',
				flow = 'horizontal',
				halign = "center",
				valign = "center",
			},
			{
				-- Popped out into an OS window: the panel IS the window
				-- surface (it also gains framedPanel+toplevel for the themed
				-- background), so paint opaque -- there is no app surface
				-- behind it to blur through -- and square, since rounded
				-- corners would show the companion's black clear color.
				selectors = {'library-panel', 'poppedOut'},
				priority = 6,
				opacity = 1,
				cornerRadius = 0,
			},
			{
				selectors = {'content-panel'},
				flow = 'horizontal',
				width = "70%",
				maxWidth = 1400,
				height = '100%',
				halign = 'left',
			},
			{
				selectors = {'list-panel'},
				flow = 'vertical',
				width = 260,
				height = 'auto',
				vpad = 20,
				maxHeight = 800,
				halign = 'left',
				valign = 'top',
			},
			-- list-item base: only surface layout stays here. Color and font
			-- come from the theme's {label} rule via the cascade.
			{
				selectors = {'list-item'},
				width = '100%',
				height = "auto",
				minHeight = 22,
				hmargin = 8,
				bgcolor = 'clear',
			},
			-- list-item state variants. Colors mapped to scheme semantics
			-- where they fit; the dark-red wash for hover/selected stays
			-- literal because it's a bespoke compendium-selection look.
			{
				selectors = {'list-item', 'defocused'},
				brightness = 0.7,
			},
			{
				selectors = {'list-item', 'imported'},
				brightness = 0.7,
			},
			{
				selectors = {'list-item', 'deleted'},
				color = '@danger',
			},
			{
				-- exclude headings: they reuse list-item for layout but are
				-- not interactive, so they should not get the hover wash.
				selectors = {'list-item', 'hover', '~list-heading'},
				bgcolor = "@bgInverse", --'#880000',
				color = "@fgInverse",
				brightness = 1.2,
			},
			{
				selectors = {'list-item', 'selected'},
				bgcolor = "@bgInverse", --'#880000',
				color = "@fgInverse"
			},
			{
				selectors = {'list-item', 'searching'},
				brightness = 0.5,
			},
			{
				selectors = {'list-item', 'matchSearch'},
				brightness = 1.5,
			},
			-- searchableLabel: only the conditional fade-on-no-match rule is
			-- needed. Default color comes from the theme {label} rule.
			{
				selectors = {'searchableLabel', 'searching', '~matchSearch'},
				brightness = 0.7,
			},
			{
				selectors = {'hideOnSearchMismatch', 'searching', '~matchSearch'},
				collapsed = 1,
			},
			-- Per-category match count shown beside a menu category while filtering.
			{
				selectors = {'compendiumMatchCount'},
				color = '@fgMuted',
				fontSize = 12,
				bold = false,
			},
			-- Inline clear (X) button inside the filter input.
			{
				selectors = {'compendiumClearSearch'},
				bgcolor = '@fgMuted',
			},
			{
				selectors = {'compendiumClearSearch', 'hover'},
				bgcolor = '@fgStrong',
			},
			-- "Showing X of Y" / "No matches" filter feedback under the input.
			{
				selectors = {'compendiumSearchSummary'},
				color = '@fgMuted',
				fontSize = 12,
				hmargin = 8,
				vmargin = 2,
			},
			{
				selectors = {'compendiumSearchSummary', 'emptyState'},
				color = '@fg',
			},
			-- "All results (N)" entry pinned atop the menu while filtering.
			-- Uses @fgStrong (brightest text token) for legibility - the accent
			-- tokens are too low-contrast on the dark menu to read; it stays
			-- distinct via bold + top position + the count. Hover is left to the
			-- standard {list-item, hover} rule (inverse wash), which stays
			-- readable; a custom hover colour here went invisible on it.
			{
				selectors = {'compendiumAllResults'},
				color = '@fgStrong',
			},
			-- Aggregated cross-category results pane.
			{
				selectors = {'aggregateResultsPanel'},
				pad = 12,
				borderBox = true,
			},
			{
				selectors = {'aggregateGroupHeading'},
				color = '@fgMuted',
				fontSize = 16,
				bold = true,
				width = '100%',
				height = 'auto',
				tmargin = 12,
				bmargin = 4,
			},
			{
				selectors = {'aggregateResult'},
				color = '@fg',
				fontSize = 15,
				width = '100%',
				height = 'auto',
				minHeight = 20,
				lmargin = 12,
				vmargin = 1,
			},
			{
				selectors = {'aggregateResult', 'hover'},
				color = '@accentHover',
			},
			{
				selectors = {'aggregateMore'},
				color = '@fgMuted',
				fontSize = 13,
				italics = true,
				width = '100%',
				height = 'auto',
				lmargin = 12,
				vmargin = 2,
			},
			{
				selectors = {'aggregateMore', 'hover'},
				color = '@accentHover',
			},
			{
				selectors = {'aggregateEmpty'},
				color = '@fgMuted',
				fontSize = 16,
				halign = 'center',
				valign = 'top',
				tmargin = 40,
			},
		}),
		},

        create = function(element)
            -- A popped-out compendium already exists: raise its OS window
            -- instead of opening a second copy in-app. This panel (and the
            -- launchable host that just built it) is dismissed a tick later
            -- (at create time we are not yet parented into the host). It
            -- deliberately skips publishing the navigator / context provider
            -- below, so the popout's registrations stay live.
            if g_libraryPopout ~= nil and g_libraryPopout.valid and g_libraryPopout ~= element then
                pcall(function() g_libraryPopout:RaiseNativeWindow() end)
                element:ScheduleEvent("dismissDuplicateLibrary", 0.05)
                return
            end

            --force parent's opacity to 1 even if blurred.
            local parentPanel = element:FindParentWithClass("framedPanel")
            if parentPanel ~= nil then
                parentPanel.selfStyle.opacity = 1
                parentPanel.selfStyle.borderWidth = 2.3
            end

            element:FireEvent("attachPopoutButton")

            -- Publish this live panel's deep-link navigator and consume any
            -- pending Compendium.Open request that opened us.
            g_libraryNavigate = navigate
            ConsumePendingCompendiumNavigation()

            -- Context-sensitive search: while this panel is open, the global
            -- title-bar search pins a group scoped to the compendium content the
            -- user is browsing. When a single category is focused the group
            -- narrows to it ("In Conditions"); otherwise it spans the whole
            -- compendium ("In the Compendium"). Either way the rows deep-link
            -- via Compendium.Open. This is DISTINCT from this panel's own
            -- "Filter Compendium..." box (which filters the visible lists in
            -- place): the context group surfaces the same content from the
            -- GLOBAL search, pinned above the buckets. Priority 50 sits above
            -- the map (~10) and below a modal PDF viewer (~100). Results are
            -- matched with the same cached matcher the in-panel filter uses, so
            -- the two stay consistent. Capped to keep the pinned group + its
            -- "See all" bounded for broad needles.
            local CONTEXT_RESULT_CAP = 50
            m_contextSpec = {
                id = "compendium-open",
                priority = 50,
                label = "In the Compendium",
                enumerate = function(needle)
                    if not contentPanel.valid then
                        return {}
                    end
                    -- Scope to the focused category, else every enumerable one.
                    -- The label is kept in sync here because CollectContextResults
                    -- reads spec.label AFTER calling enumerate.
                    local cats
                    if m_currentCategory ~= nil and CompendiumRegistry[m_currentCategory.text] ~= nil then
                        cats = { CompendiumRegistry[m_currentCategory.text] }
                        m_contextSpec.label = string.format("In %s", m_currentCategory.text)
                    else
                        cats = EnumerableCategories()
                        m_contextSpec.label = "In the Compendium"
                    end

                    local results = {}
                    for _,opt in ipairs(cats) do
                        if opt.contentType ~= nil and ((not opt.admin) or dmhub.isAdminGame) then
                            local t = dmhub.GetTable(opt.contentType)
                            if t ~= nil then
                                for _,k in ipairs(MatchKeysCached(opt.contentType, needle)) do
                                    local v = t[k]
                                    local name = (type(v) == "table" and rawget(v, "name")) or nil
                                    if type(name) == "string" then
                                        local capturedType, capturedKey, capturedName = opt.contentType, k, name
                                        results[#results+1] = {
                                            name = name,
                                            score = Search.Score(name, needle),
                                            typeLabel = CompendiumTypeLabel(opt.text),
                                            actionLabel = "Open in Compendium",
                                            activate = function()
                                                Compendium.Open{
                                                    contentType = capturedType,
                                                    search = capturedName,
                                                    targetKey = capturedKey,
                                                }
                                            end,
                                        }
                                    end
                                end
                            end
                        end
                    end

                    table.sort(results, function(a,b) return (a.score or 0) > (b.score or 0) end)
                    while #results > CONTEXT_RESULT_CAP do
                        table.remove(results)
                    end
                    return results
                end,
            }
            Search.RegisterContextProvider(m_contextSpec)
        end,

        destroy = function(element)
            -- The pop-out button normally dies with the host it was parented
            -- into; if it never got attached (e.g. the stillborn duplicate
            -- path) it is an orphan and must be destroyed with us.
            if popoutButton.valid and popoutButton.parent == nil then
                popoutButton:DestroySelf()
            end

            -- Popout bookkeeping: this fires on every close path alike (the
            -- pop-in button, Escape, the OS window's close button, the
            -- module unload sweep).
            if g_libraryPopout == element then
                g_libraryPopout = nil
            end
            if element.data.popoutPresence ~= nil then
                dmhub.PopUserRichStatus(element.data.popoutPresence)
                element.data.popoutPresence = nil
            end

            -- Withdraw the navigator AND the context provider together, but only
            -- if this is still the active panel: a reopened panel reassigns
            -- g_libraryNavigate and re-registers the provider in its create, so a
            -- late-firing destroy from the OLD panel must not clobber the new
            -- registration.
            if g_libraryNavigate == navigate then
                g_libraryNavigate = nil
                Search.UnregisterContextProvider("compendium-open")
            end
        end,

		editCompendiumFeature = function(element, feature, fn)
			local path, tableid, key = FindFeaturePath(feature)
			if path ~= nil then
				g_recentFeatureEdits[#g_recentFeatureEdits+1] = {
					path = path,
					editor = fn,
                    tableid = tableid,
                    key = key,
				}
			end
		end,

        gui.Panel{
            height = "95%",
            width="auto",
            flow = "vertical",
            compendiumSearchInput,

            searchSummary,

            gui.Panel{
                classes = {'list-panel'},
                vscroll = true,
                height = "100%-40",
                maxHeight = 1080,

                children = children,

            },
        },

		contentPanel,

		uploadStatus,

		--"Pop in": only visible while popped out (the pop-out button lives
		--in the launchable HOST's corner instead -- see popoutButton below).
		--Closes the OS window and reopens the compendium in-app,
		--deep-linking back to the category that was open. The panel is
		--destroyed and relaunched through the normal path, so the relaunch
		--must wait a tick for the destroy to land.
		gui.Button{
			classes = {"sizeXs", "collapsed"},
			icon = "drawsteel/Icons_Nav_MinWindow.png",
			borderWidth = 0,
			floating = true,
			halign = "right",
			valign = "top",
			tmargin = 6,
			hmargin = 6,
			linger = function(element)
				gui.Tooltip("Return to the app")(element)
			end,
			popout = function(element)
				element:SetClass("collapsed", false)
			end,
			click = function(element)
				local root = element:FindParentWithClass("library-panel")
				if root == nil then
					return
				end
				local nav = nil
				if m_currentCategory ~= nil and m_currentCategory.contentType ~= nil then
					nav = {contentType = m_currentCategory.contentType}
					if m_searchText ~= "" then
						nav.search = m_searchText
					end
				end
				root:DestroySelf()
				dmhub.Schedule(0.1, function()
					if mod.unloaded then
						return
					end
					if nav ~= nil then
						Compendium.Open(nav)
					else
						LaunchablePanel.LaunchPanelByName("Compendium")
					end
				end)
			end,
		},

	}


	return resultPanel
end

local g_LibraryContentTypes = {"characterTypes", "classes", "subclasses", "races", "subraces", "backgrounds", "feats", "parties", "charConditions", "characterOngoingEffects", "creatureTemplates", "currency", "customAttributes", "damageTypes", "encounterScripts", "environmentalKeywords", "equipmentCategories", "featurePrefabs", "globalRuleMods", "languages", "characterResources", "Skills", "lootTables", "mapScripts", "VisionType"}

LaunchablePanel.Register{
	name = "Compendium",
	icon = "game-icons/bookmarklet.png",
    presence = "Browsing Compendium",
	halign = "center",
	valign = "center",
	draggable = false,
	overdocks = true,
	--fills the screen, so the rail-mode Font Size zoom reflows it rather than
	--growing it off screen (see CreateLaunchablePanel in game-hud-menu.txt).
	fillsScreen = true,
	--its editors have fixed widths (the ability editor page needs ~1560), so
	--the zoom stops before the layout gets narrower than this.
	minLayoutWidth = 1600,
	filtered = function()
		--a mod-enforced custom interface can remove Compendium access
		--outright (e.g. Encounter of the Week games).
		local suppressed = false
		pcall(function() suppressed = GameHud.CustomInterfaceSuppressesPanel("Compendium") == true end)
		if suppressed then
			return true
		end
		return (not dmhub.GetSettingValue("permissions.playerlibrary")) and (not dmhub.isDM)
	end,

	content = function()

		return LibraryPanel()
	end,

	hasNewContent = function()
		for _,item in ipairs(g_LibraryContentTypes) do
			if module.HasNovelContent(item) then
				return true
			end
		end
		
		return false
	end,
}

Compendium = {

	Styles = LibraryStyles,
	AddButton = AddButton,
	CreateListItem = CreateListItem,

	-- Deep-link into the compendium: open the panel and navigate to the exact
	-- item. nav = {contentType=, search=, targetKey=}. If the panel is already
	-- open we drive it directly; otherwise we stash the request and the panel
	-- consumes it on open. The universal global-search click-through.
	Open = function(nav)
		if nav == nil or nav.contentType == nil then
			return
		end
		g_pendingNavigation = nav
		if g_libraryNavigate ~= nil then
			ConsumePendingCompendiumNavigation()
		else
			LaunchablePanel.LaunchPanelByName("Compendium")
		end
	end,

	--export show rolltable panel so others can use it.
	ShowRolltablePanel = ShowRolltablePanel,

	rollableTables = {},

    RegisterSection = function(t)
        CompendiumSectionsRegistry[#CompendiumSectionsRegistry+1] = {
            text = t.text,
            ord = t.ord or 0,
        }
    end,

	--pass in a {section: string, text: string, contentType: string?, admin: boolean?, click: function(Panel)}
	Register = function(options)
        if CompendiumRegistry[options.text] ~= nil and (CompendiumRegistry[options.text].priority or 0) > (options.priority or 0) then
            return
        end

		CompendiumRegistry[options.text] = options

		if options.section == "Tables" then
			Compendium.rollableTables[options.contentType] = {
				text = options.text,
				tableName = options.contentType,
			}
		end
	end,

	--Removes an entry added with Register, by its text.
	Deregister = function(text)
		CompendiumRegistry[text] = nil
	end,

	ShowModalEditDialog = function(dataType, dataid)
		local editor = dataType.CreateEditor()
		local SetData = editor.data.SetData
		local dataTable = dmhub.GetTable(Party.tableName) or {}
		local dataEntry = dataTable[dataid]
		if dataEntry == nil then
			return
		end

		SetData(dataType.tableName, dataid)

		local dialogPanel = gui.Panel{
			classes = {"framedPanel"},
			width = 1200,
			height = 940,
			pad = 8,
			flow = "vertical",
			styles = ThemeEngine.GetStyles(),

			gui.Label{
				classes = {"dialogTitle"},
				text = string.format("Edit %s", dataEntry.name)
			},

			gui.Panel{
				width = "90%",
				height = "90%",
				halign = "center",
				valign = "top",
				vscroll = true,
				styles = {
					{
						valign = "top",
					}
				},
				editor,
			},

			gui.Button{
				classes = {"closeButton"},
				halign = "right",
				valign = "top",
				floating = true,
				escapeActivates = true,
				escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
				click = function()
					gui.CloseModal()
				end,
			},
		}

		gui.ShowModal(dialogPanel)
	end,

	--args : {contentPanel : Panel, tableid : string, createInstance : function(), createEditor : function(string)}
	ObjectTableEditor = function(args)
		local dataTable = dmhub.GetTable(args.tableid) or {}

		local m_editorPanel

		local dataItems = {}

		local itemsListPanel
		local leftPanel

		itemsListPanel = gui.Panel{
			classes = {'list-panel'},
			vscroll = true,
			monitorAssets = true,
			refreshAssets = function(element)

				dataTable = dmhub.GetTable(args.tableid) or {}

				local children = {}
				local newDataItems = {}

				for key,item in pairs(dataTable) do
					if item:try_get("hidden", false) == false then

						newDataItems[key] = dataItems[key] or CreateListItem{
							select = element.aliveTime > 0.2,
							click = function()
								args.contentPanel.children = {leftPanel, args.createEditor(key)}
							end,

							rightClick = function(element)
								element.popup = gui.ContextMenu{
									entries = {
										{
											text = "Delete",
											click = function()
												item.hidden = true
												dmhub.SetAndUploadTableItem(args.tableid, item)
												element.popup = nil
											end,
										},
									}
								}
							end,
						}

						newDataItems[key].text = item.name

						children[#children+1] = newDataItems[key]
					end
				end

				table.sort(children, function(a,b) return a.text < b.text end)

				dataItems = newDataItems
				itemsListPanel.children = children
			end,
		}

		itemsListPanel:FireEvent('refreshAssets')

		leftPanel = gui.Panel{
			selfStyle = {
				flow = 'vertical',
				height = '100%',
				width = 'auto',
			},

			itemsListPanel,
			AddButton{
				click = function(element)
					local newInstance = args.createInstance()
					dmhub.SetAndUploadTableItem(args.tableid, newInstance)
				end,
			}
		}

		args.contentPanel.children = {leftPanel}

	end,
}

Compendium.RegisterSection{
    text = "Character",
    ord = 0,
}
Compendium.RegisterSection{
    text = "Prepped",
    ord = 5,
}
Compendium.RegisterSection{
    text = "Rules",
    ord = 10,
}
Compendium.RegisterSection{
    text = "Import",
    ord = 20,
}
Compendium.RegisterSection{
    text = "Tables",
    ord = 30,
}
Compendium.RegisterSection{
    text = "Assets",
    ord = 40,
}
Compendium.RegisterSection{
    text = "Modding",
    ord = 50,
}

Compendium.GenericEditor = function(parentPanel, entryType)
	local tableName = entryType.tableName

	local editorPanel = entryType.CreateEditor()
	local editorContainerPanel = gui.Panel{
		width = 900,
		height = "95%",
		vscroll = true,
		editorPanel,
	}

	---@type Panel
	local itemsListPanel = nil

	local items = {}

	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)

			local children = {}
			local dataTable = dmhub.GetTable(tableName) or {}
			local newItems = {}

			for k,item in pairs(dataTable) do
				newItems[k] = items[k] or CreateListItem{
					select = element.aliveTime > 0.2,
					tableName = tableName,
					key = k,
					obliterateOnDelete = true,
					click = function()
						editorPanel.data.SetData(k)
					end,
				}

				newItems[k].text = item.name

				children[#children+1] = newItems[k]
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			items = newItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,

		AddButton{

			click = function(element)
				dmhub.SetAndUploadTableItem(tableName, entryType.CreateNew{
				})
			end,
		}

	}

	parentPanel.children = {leftPanel, editorContainerPanel}
end



local ShowJournalStylesheetsPanel = function(parentPanel)
    local editorPanel = JournalStylesheet.CreateEditor()
    local SetData = editorPanel.data.SetData

    ---@type Panel
    local itemsListPanel = nil
    local stylesheetsItems = {}

    itemsListPanel = gui.Panel{
        classes = {'list-panel'},
        vscroll = true,
        monitorAssets = true,
        refreshAssets = function(element)
            local children = {}
            local stylesheetsTable = dmhub.GetTable(JournalStylesheet.tableName) or {}
            local newStylesheetsItems = {}

            for k, item in unhidden_pairs(stylesheetsTable) do
                newStylesheetsItems[k] = stylesheetsItems[k] or CreateListItem{
                    select = element.aliveTime > 0.2,
                    tableName = JournalStylesheet.tableName,
                    key = k,
                    obliterateOnDelete = true,
                    click = function()
                        SetData(JournalStylesheet.tableName, k)
                    end,
                }
                newStylesheetsItems[k].text = item.name
                children[#children+1] = newStylesheetsItems[k]
            end

            table.sort(children, function(a, b) return a.text < b.text end)

            stylesheetsItems = newStylesheetsItems
            itemsListPanel.children = children
        end,
    }

    itemsListPanel:FireEvent('refreshAssets')

    local leftPanel = gui.Panel{
        selfStyle = {
            flow = 'vertical',
            height = '100%',
            width = 'auto',
        },
        itemsListPanel,
        AddButton{
            click = function(element)
                dmhub.SetAndUploadTableItem(JournalStylesheet.tableName, JournalStylesheet.CreateNew())
            end,
        },
    }

    parentPanel.children = {leftPanel, editorPanel}
end

--Editor for a single trait (motivation or pitfall) row: name + description +
--remove. listField is "motivations" or "pitfalls". Mutates the negotiator and
--uploads on every change; calls onRemove to rebuild the row list.
local function CreateNegotiatorTraitRow(negotiator, listField, trait, onRemove)
    local rowPanel
    rowPanel = gui.Panel{
        flow = "horizontal",
        width = "100%",
        height = "auto",
        vmargin = 2,
        gui.Input{
            classes = {"sizeS"},
            width = 160,
            height = 22,
            valign = "top",
            placeholderText = "Name",
            text = trait.name,
            change = function(element)
                trait.name = element.text
                dmhub.SetAndUploadTableItem(Negotiator.tableName, negotiator)
            end,
        },
        gui.Input{
            classes = {"sizeS"},
            width = 460,
            height = "auto",
            minHeight = 22,
            hmargin = 8,
            valign = "top",
            multiline = true,
            placeholderText = "Description",
            text = trait.description,
            change = function(element)
                trait.description = element.text
                dmhub.SetAndUploadTableItem(Negotiator.tableName, negotiator)
            end,
        },
        gui.Button{
            classes = {"sizeS"},
            text = "Remove",
            width = 80,
            height = 22,
            valign = "top",
            hmargin = 8,
            click = function()
                for i,t in ipairs(negotiator[listField]) do
                    if t == trait then
                        table.remove(negotiator[listField], i)
                        break
                    end
                end
                dmhub.SetAndUploadTableItem(Negotiator.tableName, negotiator)
                onRemove()
            end,
        },
    }
    return rowPanel
end

--Builds the labelled list of trait rows (motivations or pitfalls) plus an add
--button. Rebuilds itself in place when rows are added or removed.
local function CreateNegotiatorTraitList(negotiator, listField, titleText, addLabel)
    local rowsPanel
    local Rebuild

    rowsPanel = gui.Panel{
        flow = "vertical",
        width = "100%",
        height = "auto",
    }

    Rebuild = function()
        local children = {}
        for _,trait in ipairs(negotiator[listField]) do
            children[#children+1] = CreateNegotiatorTraitRow(negotiator, listField, trait, Rebuild)
        end
        rowsPanel.children = children
    end

    Rebuild()

    return gui.Panel{
        flow = "vertical",
        width = "100%",
        height = "auto",
        vmargin = 8,
        gui.Label{
            classes = {"bold"},
            text = titleText,
            width = "auto",
            height = "auto",
        },
        rowsPanel,
        AddButton{
            text = addLabel,
            halign = "left",
            click = function()
                --Make sure this negotiator owns its own list before mutating it.
                --If the field is still resolving to the shared prototype default
                --(or is nil), pushing into it would corrupt every other negotiator,
                --so allocate a fresh table first.
                local list = negotiator[listField]
                if list == nil or list == Negotiator[listField] then
                    list = {}
                    negotiator[listField] = list
                end
                list[#list+1] = NegotiatorTrait.Create{}
                dmhub.SetAndUploadTableItem(Negotiator.tableName, negotiator)
                Rebuild()
            end,
        },
    }
end

--Editor for a single negotiator, fetched live from the table by key.
local function CreateNegotiatorEditor(key)
    local negotiator = (dmhub.GetTable(Negotiator.tableName) or {})[key]
    if negotiator == nil then
        return gui.Panel{ width = 900, height = "95%" }
    end

    return gui.Panel{
        width = 900,
        height = "95%",
        vscroll = true,
        flow = "vertical",
        gui.Input{
            classes = {"sizeL"},
            width = 400,
            height = 26,
            placeholderText = "Name",
            text = negotiator.name,
            change = function(element)
                negotiator.name = element.text
                dmhub.SetAndUploadTableItem(Negotiator.tableName, negotiator)
            end,
        },
        gui.Panel{
            flow = "horizontal",
            width = "auto",
            height = "auto",
            vmargin = 6,
            gui.Label{
                classes = {"bold"},
                text = "Impression Score",
                width = "auto",
                height = 22,
                valign = "center",
            },
            gui.Input{
                classes = {"sizeS"},
                width = 60,
                height = 22,
                hmargin = 8,
                valign = "center",
                text = tostring(negotiator.impressionScore),
                change = function(element)
                    local n = tonumber(element.text)
                    if n ~= nil and n < 100 then
                        negotiator.impressionScore = math.floor(n)
                    end
                    element.text = tostring(negotiator.impressionScore)
                    dmhub.SetAndUploadTableItem(Negotiator.tableName, negotiator)
                end,
            },
        },
        gui.Input{
            classes = {"sizeM"},
            width = 700,
            height = "auto",
            minHeight = 24,
            vmargin = 4,
            multiline = true,
            placeholderText = "Flavor Text",
            text = negotiator.flavorText,
            change = function(element)
                negotiator.flavorText = element.text
                dmhub.SetAndUploadTableItem(Negotiator.tableName, negotiator)
            end,
        },
        gui.Input{
            classes = {"sizeM"},
            width = 700,
            height = "auto",
            minHeight = 48,
            vmargin = 4,
            multiline = true,
            placeholderText = "Description",
            text = negotiator.description,
            change = function(element)
                negotiator.description = element.text
                dmhub.SetAndUploadTableItem(Negotiator.tableName, negotiator)
            end,
        },
        CreateNegotiatorTraitList(negotiator, "motivations", "Motivations", "Add Motivation"),
        CreateNegotiatorTraitList(negotiator, "pitfalls", "Pitfalls", "Add Pitfall"),
    }
end

local function ShowNegotiatorsPanel(contentPanel)
    if g_documentClassesSetting:Get() then
        --Negotiators are journal pages now (NegotiationRules.lua). This tab is
        --kept for one release as a signpost; the rows stay in the table,
        --unused, as the fallback if a conversion missed something.
        NegotiationRules.ConvertNegotiatorsToPages()
        contentPanel.children = {
            gui.Label{
                width = 700,
                height = "auto",
                halign = "left",
                valign = "top",
                hmargin = 16,
                vmargin = 16,
                textWrap = true,
                text = "Negotiators have moved to the journal. Each one is now a page in Private Documents > Negotiators, where you can edit it, add your own, and cast it into a negotiation.\n\nThe ones that were here have been copied across. This tab will be removed in a later update.",
            },
        }
        return
    end

    local itemsListPanel
    local leftPanel

    itemsListPanel = gui.Panel{
        classes = {"list-panel"},
        vscroll = true,
        monitorAssets = true,
        refreshAssets = function(element)
            local dataTable = dmhub.GetTable(Negotiator.tableName) or {}
            local entries = {}
            for key,item in unhidden_pairs(dataTable) do
                entries[#entries+1] = { key = key, item = item }
            end
            table.sort(entries, function(a,b)
                local sa = a.item.impressionScore or 0
                local sb = b.item.impressionScore or 0
                if sa ~= sb then return sa < sb end
                return (a.item.name or "") < (b.item.name or "")
            end)

            local children = {}
            for _,entry in ipairs(entries) do
                local key = entry.key
                local listItem = CreateListItem{
                    select = element.aliveTime > 0.2,
                    tableName = Negotiator.tableName,
                    key = key,
                    obliterateOnDelete = true,
                    click = function()
                        contentPanel.children = {leftPanel, CreateNegotiatorEditor(key)}
                    end,
                }
                listItem.text = string.format("(%s) %s", tostring(entry.item.impressionScore or 0), entry.item.name or "")
                children[#children+1] = listItem
            end
            itemsListPanel.children = children
        end,
    }

    itemsListPanel:FireEvent("refreshAssets")

    leftPanel = gui.Panel{
        selfStyle = {
            flow = "vertical",
            height = "100%",
            width = "auto",
        },
        itemsListPanel,
        AddButton{
            click = function()
                dmhub.SetAndUploadTableItem(Negotiator.tableName, Negotiator.CreateNew{})
            end,
        },
    }

    contentPanel.children = {leftPanel}
end

--Editor for a single montage test, fetched live from the table by key. Reuses
--MontageDocument:EditPanel (inherited by MontageTest). EditPanel mutates the
--object in place but does not upload, so a Save button drives the upload.
local function CreateMontageTestEditor(key)
    local montage = (dmhub.GetTable(MontageTest.tableName) or {})[key]
    if montage == nil then
        return gui.Panel{ width = 900, height = "95%" }
    end

    return gui.Panel{
        width = 900,
        height = "95%",
        vscroll = true,
        flow = "vertical",
        montage:EditPanel(),
        gui.Button{
            classes = {"sizeM"},
            text = "Save",
            width = 120,
            height = 30,
            halign = "left",
            vmargin = 10,
            click = function()
                dmhub.SetAndUploadTableItem(MontageTest.tableName, montage)
            end,
        },
    }
end

local function ShowMontageTestsPanel(contentPanel)
    local itemsListPanel
    local leftPanel

    itemsListPanel = gui.Panel{
        classes = {"list-panel"},
        vscroll = true,
        monitorAssets = true,
        refreshAssets = function(element)
            local dataTable = dmhub.GetTable(MontageTest.tableName) or {}
            local children = {}
            local entries = {}
            for key,item in unhidden_pairs(dataTable) do
                entries[#entries+1] = { key = key, item = item }
            end
            table.sort(entries, function(a,b)
                return (a.item.description or "") < (b.item.description or "")
            end)

            for _,entry in ipairs(entries) do
                local key = entry.key
                local listItem = CreateListItem{
                    select = element.aliveTime > 0.2,
                    tableName = MontageTest.tableName,
                    key = key,
                    obliterateOnDelete = true,
                    click = function()
                        contentPanel.children = {leftPanel, CreateMontageTestEditor(key)}
                    end,
                }
                listItem.text = entry.item.description or "Montage Test"
                children[#children+1] = listItem
            end
            itemsListPanel.children = children
        end,
    }

    itemsListPanel:FireEvent("refreshAssets")

    leftPanel = gui.Panel{
        selfStyle = {
            flow = "vertical",
            height = "100%",
            width = "auto",
        },
        itemsListPanel,
        AddButton{
            click = function()
                dmhub.SetAndUploadTableItem(MontageTest.tableName, MontageTest.CreateNew{})
            end,
        },
    }

    contentPanel.children = {leftPanel}
end

--A glossary term: reference content mirroring the book's glossary - the
--term, its definition, and a SourceReference to the book and page that
--defines it (openable directly in the PDF viewer, like ability sources).
--- @class GlossaryTerm: GameType
--- @field new fun(o?: table): GlossaryTerm
--- @field sourceReference? SourceReference Where the term comes from in the published rules.
--- @field id string Key of this row in its data table; SetAndUploadTableItem sets it.
--- @field abilityTerm? boolean Explain this term beside ability cards; unset = DefaultAbilityTerms decides.
GlossaryTerm = RegisterGameType("GlossaryTerm")
GlossaryTerm.tableName = "glossaryTerms"
GlossaryTerm.name = "New Term"
GlossaryTerm.definition = ""
--common English words opt out of auto-hinting in documents (the glossary
--hints feature in MarkdownDocument); their definitions stay reachable via
--/glossary and the compendium.
GlossaryTerm.commonWord = false

--The terms explained beside ability cards (the Hero Builder hangs a card for
--each one an ability's rules mention): conditions, durations, potency,
--movement and the like, never the keywords an ability's header already shows.
--Lower-case term names. A term's own abilityTerm, set by the compendium's
--checkbox, overrides this list.
GlossaryTerm.DefaultAbilityTerms = {
    --conditions and states
    ["bleeding"] = true, ["dazed"] = true, ["frightened"] = true, ["grabbed"] = true,
    ["prone"] = true, ["restrained"] = true, ["slowed"] = true, ["taunted"] = true,
    ["weakened"] = true, ["winded"] = true, ["dying"] = true, ["strained"] = true,
    ["surprised"] = true, ["suffocating"] = true,
    --durations and gates
    ["save ends"] = true, ["eot"] = true, ["potency"] = true,
    --forced and special movement
    ["forced movement"] = true, ["push"] = true, ["pull"] = true, ["slide"] = true,
    ["vertical"] = true, ["shift"] = true, ["teleport"] = true, ["fly"] = true,
    ["hover"] = true, ["burrow"] = true, ["climb"] = true, ["swim"] = true,
    --rolls and strikes
    ["edge"] = true, ["bane"] = true, ["double edge"] = true, ["double bane"] = true,
    ["surge"] = true, ["free strike"] = true, ["melee free strike"] = true,
    ["ranged free strike"] = true, ["opportunity attack"] = true,
    --stamina and damage
    ["temporary stamina"] = true, ["recovery value"] = true, ["stability"] = true,
    ["damage immunity"] = true, ["damage weakness"] = true,
    --areas and the battlefield
    ["aura"] = true, ["burst"] = true, ["cube"] = true, ["line"] = true,
    ["line of effect"] = true, ["cover"] = true, ["concealment"] = true,
    ["high ground"] = true, ["flanking"] = true, ["difficult terrain"] = true,
    ["damaging terrain"] = true,
}

--- Whether ability cards explain this term beside them.
--- @return boolean
function GlossaryTerm:IsAbilityTerm()
    local explicit = self:try_get("abilityTerm")
    if explicit ~= nil then
        return explicit == true
    end
    return GlossaryTerm.DefaultAbilityTerms[string.lower(self.name or "")] == true
end

function GlossaryTerm.CreateNew()
    return GlossaryTerm.new{}
end

--Open a glossary source reference at the PRINTED page number: the PDF
--viewer resolves a STRING starting page against the PDF's page labels
--(front matter shifts printed pages from raw indices), but silently stays
--put when nothing matches, so only pass the label form when it exists.
--Fall back to the printed number as a 0-based index guess.
function GlossaryTerm.OpenSourcePage(src)
    if src == nil or src.docid == nil or src.docid == "none" then
        return
    end
    local pdfDoc = assets.pdfDocumentsTable[src.docid]
    if pdfDoc == nil or pdfDoc.hidden then
        return
    end
    local page = src.page or 1
    --a 0-based page index, or the page's printed label when one matches.
    ---@type number|string
    local target = math.max(0, (tonumber(page) or 1) - 1)
    pcall(function()
        local want = string.lower(tostring(page))
        for _, label in ipairs(pdfDoc.doc.summary.pageLabels) do
            if string.lower(label) == want then
                target = tostring(page)
                break
            end
        end
    end)
    OpenPDFDocument(pdfDoc, target)
end

--Chat rendering for a shared glossary term (chat.ShareData). The chat
--system calls Render on every client, so this must be self-contained:
--name, definition, and the source line when the book is visible.
function GlossaryTerm:Render(options)
    options = options or {}
    options.summary = nil

    local sourceLine = nil
    local src = self:try_get("sourceReference")
    if src ~= nil and src.docid ~= nil and src.docid ~= "none" then
        local pdfDoc = assets.pdfDocumentsTable[src.docid]
        if pdfDoc ~= nil and not pdfDoc.hidden then
            sourceLine = string.format("%s, p. %d", pdfDoc.description or "Book", src.page or 1)
        end
    end

    local children = {
        gui.Label{
            width = "100%",
            height = "auto",
            fontSize = 16,
            bold = true,
            color = "white",
            text = self.name or "Term",
        },
        gui.Label{
            width = "100%",
            height = "auto",
            vmargin = 4,
            fontSize = 14,
            color = "#e8e8e8",
            text = self.definition or "",
        },
    }
    if sourceLine ~= nil then
        --clickable: opens the book at the printed page.
        children[#children + 1] = gui.Label{
            width = "auto",
            height = "auto",
            fontSize = 12,
            color = "#ffffff77",
            bgimage = "panels/square.png",
            bgcolor = "#00000000",
            text = "<u>" .. sourceLine .. "</u>",
            hover = function(element) element.selfStyle.color = "#ffffffcc" end,
            dehover = function(element) element.selfStyle.color = "#ffffff77" end,
            click = function(element)
                GlossaryTerm.OpenSourcePage(src)
            end,
        }
    end

    local args = {
        width = "100%",
        height = "auto",
        flow = "vertical",
        children = children,
    }
    for k, v in pairs(options) do
        args[k] = v
    end
    return gui.Panel(args)
end

--Editor for a single glossary term, fetched live from the table by key.
--Fields upload on change, matching the negotiator editor.
local function CreateGlossaryTermEditor(key)
    local term = (dmhub.GetTable(GlossaryTerm.tableName) or {})[key]
    if term == nil then
        return gui.Panel{ width = 900, height = "95%" }
    end

    --source material: reuses SourceReference (book dropdown + page + Open),
    --the same widget abilities use. Picking a source auto-searches the PDF
    --for the term's name to prefill the page.
    local m_source = term:try_get("sourceReference") or SourceReference.new{}

    return gui.Panel{
        width = 900,
        height = "95%",
        vscroll = true,
        flow = "vertical",
        --gutter between the term list column and the editor's fields.
        lmargin = 24,
        gui.Input{
            classes = {"sizeL"},
            width = 400,
            height = 26,
            bmargin = 8,
            placeholderText = "Term",
            text = term.name,
            change = function(element)
                term.name = element.text
                dmhub.SetAndUploadTableItem(GlossaryTerm.tableName, term)
            end,
        },
        m_source:Editor{
            object = term,
            halign = "left",
            vmargin = 8,
            change = function(element)
                term.sourceReference = m_source
                dmhub.SetAndUploadTableItem(GlossaryTerm.tableName, term)
            end,
        },
        gui.Input{
            classes = {"sizeM"},
            width = 700,
            height = "auto",
            minHeight = 48,
            vmargin = 8,
            multiline = true,
            placeholderText = "Definition",
            text = term.definition,
            change = function(element)
                term.definition = element.text
                dmhub.SetAndUploadTableItem(GlossaryTerm.tableName, term)
            end,
        },
        gui.Check{
            text = "Common word (don't auto-hint)",
            halign = "left",
            vmargin = 8,
            value = cond(term:try_get("commonWord", false), true, false),
            linger = gui.Tooltip("Applies to all documents, for everyone."),
            change = function(element)
                term.commonWord = element.value
                dmhub.SetAndUploadTableItem(GlossaryTerm.tableName, term)
            end,
        },
        gui.Check{
            text = "Explain on ability cards",
            halign = "left",
            vmargin = 8,
            value = term:IsAbilityTerm(),
            linger = gui.Tooltip("Shows this term's card beside abilities that mention it."),
            change = function(element)
                term.abilityTerm = element.value
                dmhub.SetAndUploadTableItem(GlossaryTerm.tableName, term)
            end,
        },
    }
end

local function ShowGlossaryPanel(contentPanel)
    local itemsListPanel
    local leftPanel

    --glossaries run long; the filter box narrows the list as you type.
    local m_filter = ""
    --key of the term open in the editor. Selection is tracked here rather
    --than through CreateListItem's select option: that option re-fires the
    --click on every list refresh, and every field edit uploads (which
    --refreshes the list), so it would rebuild the editor out from under
    --mid-entry typing.
    local m_selectedKey = nil

    local function OpenTerm(key)
        m_selectedKey = key
        contentPanel.children = {leftPanel, CreateGlossaryTermEditor(key)}
    end

    itemsListPanel = gui.Panel{
        classes = {"list-panel"},
        vscroll = true,
        monitorAssets = true,
        refreshAssets = function(element)
            local dataTable = dmhub.GetTable(GlossaryTerm.tableName) or {}
            local entries = {}
            local filter = string.lower(m_filter)
            for key,item in unhidden_pairs(dataTable) do
                if filter == "" or string.find(string.lower(item.name or ""), filter, 1, true) ~= nil then
                    entries[#entries+1] = { key = key, item = item }
                end
            end
            table.sort(entries, function(a,b)
                return string.lower(a.item.name or "") < string.lower(b.item.name or "")
            end)

            local children = {}
            for _,entry in ipairs(entries) do
                local key = entry.key
                --no obliterateOnDelete: deleted terms soft-hide and can be
                --recovered with the showdeleted setting.
                local listItem = CreateListItem{
                    tableName = GlossaryTerm.tableName,
                    key = key,
                    click = function()
                        OpenTerm(key)
                    end,
                }
                listItem.text = entry.item.name or "Term"
                listItem:SetClass("selected", key == m_selectedKey)
                children[#children+1] = listItem
            end
            itemsListPanel.children = children
        end,
    }

    itemsListPanel:FireEvent("refreshAssets")

    leftPanel = gui.Panel{
        selfStyle = {
            flow = "vertical",
            height = "100%",
            width = "auto",
        },
        gui.Input{
            classes = {"sizeM"},
            width = 240,
            height = 22,
            halign = "left",
            vmargin = 4,
            placeholderText = "Filter terms...",
            editlag = 0.25,
            edit = function(element)
                m_filter = element.text
                itemsListPanel:FireEvent("refreshAssets")
            end,
            change = function(element)
                m_filter = element.text
                itemsListPanel:FireEvent("refreshAssets")
            end,
        },
        itemsListPanel,
        AddButton{
            --left-aligned under the term list (the shared AddButton default
            --is halign right, which floats the + into the gap beside the
            --editor column and reads as ambiguous ownership).
            halign = "left",
            lmargin = 8,
            vmargin = 6,
            click = function()
                local newTerm = GlossaryTerm.CreateNew()
                --SetAndUploadTableItem assigns the id onto the object, so
                --the new term's editor can open immediately.
                dmhub.SetAndUploadTableItem(GlossaryTerm.tableName, newTerm)
                local key = nil
                pcall(function() key = newTerm.id end)
                if key ~= nil then
                    OpenTerm(key)
                end
            end,
        },
    }

    contentPanel.children = {leftPanel}
end

Compendium.CreateListItem = CreateListItem
Compendium.SortGroupedList = SortGroupedList

local g_registeredPanels = false

dmhub.RegisterEventHandler("refreshTables", function(keys)
    if g_registeredPanels then
        return
    end

    g_registeredPanels = true;

    Compendium.Register{
        section = "Prepped",
        text = "Negotiators",
        contentType = "negotiators",
        click = function(contentPanel)
            ShowNegotiatorsPanel(contentPanel)
        end,
    }

    --Montage Tests retired from the compendium: montages are now journal
    --documents (docType="montage"), created + edited in the journal like any
    --page, so they no longer need a compendium browser tab. (ShowMontageTests
    --Panel / CreateMontageTestEditor above are now unused.)

    Compendium.Register{
        section = "Prepped",
        text = "Glossary",
        contentType = "glossaryTerms",
        click = function(contentPanel)
            ShowGlossaryPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Character",
        text = "Attribute Generation",
        contentType = "attributeGenerator",
        click = function(contentPanel)
            ShowAttributeGeneratorPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Character",
        text = 'Character Types',
        contentType = "characterTypes",
        click = function(contentPanel)
            ShowCharacterTypesPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Character",
        text = 'Classes',
        contentType = "classes",
        click = function(contentPanel)
            ShowClassesPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Character",
        text = 'Subclasses',
        contentType = "subclasses",
        click = function(contentPanel)
            ShowClassesPanel(contentPanel, "subclasses")
        end,
    }

    Compendium.Register{
        section = "Character",
        text = GameSystem.RaceNamePlural,
        contentType = "races",
        click = function(contentPanel)
            ShowRacesPanel(contentPanel, "races")
        end,
    }

    Compendium.Register{
        section = "Character",
        text = GameSystem.BackgroundNamePlural,
        contentType = "backgrounds",
        click = function(contentPanel)
            ShowBackgroundsPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Character",
        text = 'Perks',
        contentType = "feats",
        click = function(contentPanel)
            ShowFeatsPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Character",
        text = 'Parties',
        contentType = "parties",
        click = function(contentPanel)
            ShowPartyPanel(contentPanel)
        end,
    }

    --Compendium.Register{
    --	section = "Rules",
    --	text = 'Game System',
        --contentType = "characterOngoingEffects",
    --	click = function(contentPanel)
    --		mod.shared.GameSystemCompendium(contentPanel)
    --	end,
    --}

    Compendium.Register{
        section = "Rules",
        text = 'Journal Stylesheets',
        contentType = JournalStylesheet.tableName,
        click = function(contentPanel)
            ShowJournalStylesheetsPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Rules",
        text = 'Conditions',
        contentType = "charConditions",
        click = function(contentPanel)
            ShowConditionsPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Rules",
        text = 'Condition Riders',
        contentType = CharacterCondition.ridersTableName,
        click = function(contentPanel)
            ShowOngoingEffectsPanel(contentPanel, "conditionRiders")
        end,
    }

    Compendium.Register{
        section = "Rules",
        text = 'Ongoing Effects',
        contentType = "characterOngoingEffects",
        click = function(contentPanel)
            ShowOngoingEffectsPanel(contentPanel, "characterOngoingEffects")
        end,
    }

    Compendium.Register{
        section = "Rules",
        text = 'Creature Templates',
        contentType = "creatureTemplates",
        click = function(contentPanel)
            ShowFeatsPanel(contentPanel, 'creatureTemplates')
        end,
    }

    Compendium.Register{
        section = "Rules",
        text = 'Currencies',
        contentType = "currency",
        click = function(contentPanel)
            ShowCurrencyPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Rules",
        text = 'Custom Attributes',
        contentType = "customAttributes",
        click = function(contentPanel)
            ShowCustomAttributesPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Rules",
        text = 'Custom Fields',
        contentType = "customfields",
        click = function(contentPanel)
            ShowCustomFieldsPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Rules",
        text = 'Damage Types',
        contentType = "damageTypes",
        click = function(contentPanel)
            ShowDamageTypesPanel(contentPanel)
        end,
    }
    Compendium.Register{
        section = "Rules",
        text = 'Damage Flags',
        click = function(contentPanel)
            ShowDamageFlagsPanel(contentPanel)
        end,
    }
    Compendium.Register{
        section = "Rules",
        text = 'Equipment Categories',
        contentType = "equipmentCategories",
        click = function(contentPanel)
            ShowEquipmentCategoriesPanel(contentPanel)
        end,
    }
    Compendium.Register{
        section = "Rules",
        text = "Equipment Properties",
        contentType = WeaponProperty.tableName,
        click = function(contentPanel)
            ShowPropertyPanel(contentPanel, WeaponProperty)
        end,
    }
    Compendium.Register{
        section = "Rules",
        text = 'Feature Prefabs',
        contentType = "featurePrefabs",
        click = function(contentPanel)
            ShowFeaturePrefabsPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Rules",
        text = 'Global Rules',
        contentType = "globalRuleMods",
        click = function(contentPanel)
            ShowGlobalModsPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Rules",
        text = 'Encounter Rules',
        contentType = "encounterRuleMods",
        click = function(contentPanel)
            ShowEncounterRulesPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Rules",
        text = 'Inventory',
        contentType = "tbl_Gear",
        click = function(contentPanel)
            ShowInventoryPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Rules",
        text = 'Languages',
        contentType = "languages",
        click = function(contentPanel)
            ShowLanguagesPanel(contentPanel)
        end,
    }
	Compendium.Register{
        section = "Rules",
        text = 'Titles',
        contentType = "titles",
        click = function(contentPanel)
            ShowTitlesPanel(contentPanel)
        end,
    }
    Compendium.Register{
        section = "Rules",
        text = 'Resources',
        contentType = "characterResources",
        click = function(contentPanel)
            ShowResourcesPanel(contentPanel)
        end,
    }
    Compendium.Register{
        section = "Rules",
        text = 'Skills',
        contentType = "Skills",
        click = function(contentPanel)
            ShowSkillsPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Tables",
        text = 'Adventure Tables',
        contentType = "adventureTables",
        click = function(contentPanel)
            ShowRolltablePanel(contentPanel, "adventureTables", {
                text = true,
            })
        end,
    }

    Compendium.Register{
        section = "Tables",
        text = 'Encounter Tables',
        contentType = "encounterTables",
        click = function(contentPanel)
            ShowRolltablePanel(contentPanel, "encounterTables", {
                text = true,
                monsters = true,
            })
        end,
    }

    Compendium.Register{
        section = "Tables",
        text = 'Loot Tables',
        contentType = "lootTables",
        click = function(contentPanel)
            ShowRolltablePanel(contentPanel, "lootTables", {
                text = false,
                items = true,
            }, {
                showValue = true,
            })
        end,
    }

    Compendium.Register{
        section = "Tables",
        text = 'Name Generators',
        contentType = "nameGenerators",
        click = function(contentPanel)
            ShowRolltablePanel(contentPanel, "nameGenerators", {
                text = true,
                items = false,
            })
        end,
    }


    Compendium.Register{
        section = "Assets",
        text = 'Emotes (Cosmetic)',
        click = function(contentPanel)
            ShowEmojiPanel(contentPanel, 'Emoji')
        end,
    }
    Compendium.Register{
        section = "Assets",
        text = 'Emotes (Status Effects)',
        click = function(contentPanel)
            ShowEmojiPanel(contentPanel, 'Status')
        end,
    }
    Compendium.Register{
        section = "Assets",
        text = 'Emotes (Spellcasting)',
        click = function(contentPanel)
            ShowEmojiPanel(contentPanel, 'Spellcasting')
        end,
    }
    Compendium.Register{
        section = "Assets",
        text = 'Accessories',
        click = function(contentPanel)
            ShowEmojiPanel(contentPanel, 'Accessory')
        end,
    }
    Compendium.Register{
        section = "Assets",
        text = 'Token Frames',
        click = function(contentPanel)
            ShowImagesPanel(contentPanel, 'AvatarFrame')
        end,
    }
    Compendium.Register{
        section = "Assets",
        text = "Image Folders",
        click = function(contentPanel)
            ShowImageFoldersPanel(contentPanel)
        end,
    }
    --Compendium.Register{
    --	text = 'Token Ribbons',
    --	click = function()
    --		ShowImagesPanel(contentPanel, 'AvatarRibbon')
    --	end,
    --},

    Compendium.Register{
        section = "Assets",
        text = "Particle Images",
        click = function(contentPanel)
            ShowImageAtlasPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Assets",
        text = 'Translations',
        click = function(contentPanel)
            ShowTranslationsPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Modding",
        text = 'Code Mods',
        click = function(contentPanel)
            ShowCodeModsPanel(contentPanel)
        end,
    }
    Compendium.Register{
        section = "Modding",
        text = 'Manage Compendium',
        click = function(contentPanel)
            ShowModManager(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Modding",
        text = 'Artists',
        click = function(contentPanel)
            ShowArtistsPanel(contentPanel)
        end,
    }

    Compendium.Register{
        section = "Rules",
        text = "Vision",
        contentType = VisionType.tableName,
        click = function(contentPanel)
            Compendium.GenericEditor(contentPanel, VisionType)
        end,
    }

    --Compendium.Register{
    --	text = 'Themes (Character Sheet)',
    --	click = function(contentPanel)
    --		ShowThemesPanel(contentPanel, "charsheet")
    --	end,
    --}
end)

-- Global-search provider: every enumerable compendium category (monsters,
-- conditions, ongoing effects, items, classes, ...). Name-only match (no deep
-- scan) keeps it fast enough to run on every keystroke. CompendiumRegistry is
-- read lazily inside enumerate so it is fully populated by search time even
-- though categories register after this file loads.
--
-- 2a: activation just opens the Compendium panel. Chunk 2b replaces this with
-- the universal deep-link locator (open the exact category, filtered to the
-- clicked item) via Compendium.Open{...}.

-- The registered category text (opt.text) is plural and Title Case for the
-- left-menu ("Conditions", "Ongoing Effects"). A single search result names one
-- item, so its type chip reads better singular ("Condition", "Ongoing Effect").
-- This is a display-only transform on the chip; the registered text and the
-- menu are untouched.
local function SingularizeLastWord(label)
    -- Only the final word is pluralised ("Damage Types" -> "Damage Type").
    local head, last = string.match(label, "^(.*%s)(%S+)$")
    if last == nil then
        head, last = "", label
    end
    local lower = string.lower(last)
    if #last > 3 and string.sub(lower, -4) == "sses" then
        last = string.sub(last, 1, #last - 2)         -- Classes -> Class
    elseif #last > 3 and string.sub(lower, -3) == "ies" then
        last = string.sub(last, 1, #last - 3) .. "y"  -- Ancestries -> Ancestry
    elseif #last > 2 and string.sub(lower, -1) == "s"
        and string.sub(lower, -2) ~= "ss"
        and string.sub(lower, -2) ~= "us"
        and string.sub(lower, -2) ~= "is" then
        last = string.sub(last, 1, #last - 1)         -- Conditions -> Condition
    end
    return head .. last
end

function CompendiumTypeLabel(text)
    if type(text) ~= "string" or text == "" then
        return text
    end
    -- Defensive: split camelCase runs ("OngoingEffects" -> "Ongoing Effects")
    -- so an un-spaced registration still reads cleanly.
    local spaced = string.gsub(text, "(%l)(%u)", "%1 %2")
    return SingularizeLastWord(spaced)
end

Search.RegisterProvider{
    id = "compendium-content",
    bucket = "compendium",
    enumerate = function(needle)
        local results = {}
        -- Canonical category per contentType (highest opt.priority), so items
        -- backed by several category views sharing one contentType are listed
        -- once, under the broadest category, and deep-link there.
        local canonical = {}
        for _,opt in pairs(CompendiumRegistry) do
            if opt.contentType ~= nil and ((not opt.admin) or dmhub.isAdminGame) then
                local cur = canonical[opt.contentType]
                if cur == nil or (opt.priority or 0) > (cur.priority or 0) then
                    canonical[opt.contentType] = opt
                end
            end
        end
        --glossary terms are owned by the dedicated glossary provider below
        --(definition preview, boosted rank, pops the definition card).
        canonical["glossaryTerms"] = nil
        --inventory items are owned by the treasure-items provider below
        --(item-card hover preview, boosted rank, opens the item in place).
        canonical["tbl_Gear"] = nil
        for _,opt in pairs(canonical) do
            local t = dmhub.GetTable(opt.contentType)
            if t ~= nil then
                for _,k in ipairs(NameMatchKeysCached(opt.contentType, needle)) do
                    local v = t[k]
                    local name = (type(v) == "table" and rawget(v, "name")) or nil
                    if type(name) == "string" then
                        local capturedType, capturedKey, capturedName = opt.contentType, k, name
                        results[#results+1] = {
                            name = name,
                            score = Search.Score(name, needle),
                            typeLabel = CompendiumTypeLabel(opt.text),
                            actionLabel = "Open in Compendium",
                            activate = function()
                                Compendium.Open{
                                    contentType = capturedType,
                                    search = capturedName,
                                    targetKey = capturedKey,
                                }
                            end,
                        }
                    end
                end
            end
        end
        return results
    end,
}

-- Global-search provider: the glossary is the CANONICAL entry for a rules
-- term. Rows preview the definition, outrank same-name compendium content
-- (+15 keeps an exact glossary match above other exact matches while an
-- exact match elsewhere still beats a glossary prefix match), and activate
-- by popping the definition card at the mouse (the /glossary command) --
-- an answer in place, not a trip to the Compendium. Falls back to opening
-- the Compendium if the command is unavailable.
Search.RegisterProvider{
    id = "glossary",
    bucket = "compendium",
    enumerate = function(needle)
        local results = {}
        for k, term in unhidden_pairs(dmhub.GetTable(GlossaryTerm.tableName) or {}) do
            local name = term.name
            if type(name) == "string" and Search.MatchesText(name, needle) then
                local capturedName, capturedKey = name, k
                local definition = term.definition or ""
                if #definition > 110 then
                    definition = string.sub(definition, 1, 107) .. "..."
                end
                results[#results+1] = {
                    name = name,
                    score = Search.Score(name, needle) + 15,
                    typeLabel = "Glossary",
                    subLabel = definition,
                    actionLabel = "Show definition",
                    activate = function()
                        local shown = false
                        pcall(function()
                            if Commands.glossary ~= nil then
                                Commands.glossary(capturedName)
                                shown = true
                            end
                        end)
                        if not shown then
                            Compendium.Open{
                                contentType = "glossaryTerms",
                                search = capturedName,
                                targetKey = capturedKey,
                            }
                        end
                    end,
                }
            end
        end
        return results
    end,
}

-- Global-search provider: inventory items (treasures). A row is the canonical
-- "item:Name" link (see LinkResolution.lua): hovering previews the rendered
-- item card, activating resolves the link and opens that card in place, and a
-- secondary chip still deep-links to the Compendium. A strong name match
-- (exact/prefix) gets +20 so typing a treasure's name puts the item above the
-- rest of the compendium results (it edges out the glossary's +15 only on an
-- exact match).
Search.RegisterProvider{
    id = "treasure-items",
    bucket = "compendium",
    enumerate = function(needle)
        local results = {}
        local t = dmhub.GetTable("tbl_Gear")
        if t == nil then
            return results
        end
        local categories = dmhub.GetTable("equipmentCategories") or {}
        for _,k in ipairs(NameMatchKeysCached("tbl_Gear", needle)) do
            local item = t[k]
            local name = (type(item) == "table" and rawget(item, "name")) or nil
            --only renderable entries: ResolveLink("item:...") returns exactly
            --these, so anything else would be a dead link.
            if type(name) == "string" and MarkdownRender.IsRenderable(item) then
                local score = Search.Score(name, needle)
                if score >= 75 then
                    score = score + 20
                end

                --type chip: the item's own category ("Leveled Treasure",
                --"Trinket", ...) reads better than a generic "Inventory".
                local typeLabel = "Item"
                local cat = categories[item:try_get("equipmentCategory", "")]
                if cat ~= nil then
                    pcall(function() typeLabel = cat.name end)
                end

                local link = "item:" .. name
                local capturedKey, capturedName = k, name
                local viewItem = function()
                    CustomDocument.OpenContent(CustomDocument.ResolveLink(link))
                end
                results[#results+1] = {
                    name = name,
                    score = score,
                    typeLabel = typeLabel,
                    icon = item.iconid,
                    linkPreview = link,
                    activate = viewItem,
                    actions = {
                        { text = "View item", click = viewItem },
                        { text = "Open in Compendium", click = function()
                            Compendium.Open{
                                contentType = "tbl_Gear",
                                search = capturedName,
                                targetKey = capturedKey,
                            }
                        end },
                    },
                }
            end
        end
        return results
    end,
}

-- Global-search provider: buried sub-features surfaced as first-class results
-- that deep-link to their container filtered to that feature -- not just the
-- opaque "Conduit"/"Dragon Knight" container. Covers class/subclass features
-- (e.g. "Healing Grace", "Sermon of Grace") AND ancestry traits, including
-- deeply-nested purchased traits (e.g. "Draconian Guard"), since VisitAllFeatures
-- walks the whole feature tree. The feature names are indexed lazily and cached
-- (the index is large and rarely changes); a classes/subclasses/races table
-- refresh invalidates it.
local g_classFeatureIndex = nil

local function BuildClassFeatureIndex()
    local index = {}

    -- Shared per-content-object walk: append every uniquely-named feature in a
    -- single ClassLevel to the index. `seen` dedupes names within one container
    -- (a feature gained at several levels appears once). Guarded so a malformed
    -- level doesn't drop the whole index.
    local function indexClassLevel(classLevel, displayName, contentType, key, seen)
        pcall(function()
            classLevel:VisitAllFeatures(function(feature)
                local fname = feature:try_get("name")
                if type(fname) == "string" and #fname > 0 and not seen[fname] then
                    seen[fname] = true
                    index[#index+1] = {
                        name = fname,
                        className = displayName,
                        contentType = contentType,
                        classKey = key,
                    }
                end
            end)
        end)
    end

    -- Classes/subclasses expose a map of named levels.
    for _,tableName in ipairs({"classes", "subclasses"}) do
        local t = dmhub.GetTable(tableName) or {}
        for ck, class in unhidden_pairs(t) do
            local className = class.name
            local levels = class:try_get("levels")
            if type(className) == "string" and type(levels) == "table" then
                local seen = {}
                for _,classLevel in pairs(levels) do
                    indexClassLevel(classLevel, className, tableName, ck, seen)
                end
            end
        end
    end

    -- Ancestries (races) expose a single class level via GetClassLevel(); their
    -- signature and purchased traits live as nested features under it. The same
    -- editor (ClassLevel:CreateEditor) renders both, so the deep-link target key
    -- works identically.
    local raceTable = dmhub.GetTable(Race.tableName) or {}
    for rk, race in unhidden_pairs(raceTable) do
        local raceName = race.name
        if type(raceName) == "string" then
            local classLevel = nil
            pcall(function() classLevel = race:GetClassLevel() end)
            if classLevel ~= nil then
                indexClassLevel(classLevel, raceName, Race.tableName, rk, {})
            end
        end
    end

    return index
end

dmhub.RegisterEventHandler("refreshTables", function(keys)
    if keys == nil or keys.classes ~= nil or keys.subclasses ~= nil or keys[Race.tableName] ~= nil then
        g_classFeatureIndex = nil
    end
end)

Search.RegisterProvider{
    id = "compendium-class-features",
    bucket = "compendium",
    enumerate = function(needle)
        if g_classFeatureIndex == nil then
            g_classFeatureIndex = BuildClassFeatureIndex()
        end
        local results = {}
        for _,entry in ipairs(g_classFeatureIndex) do
            if Search.MatchesText(entry.name, needle) then
                local e = entry
                results[#results+1] = {
                    name = e.name,
                    score = Search.Score(e.name, needle),
                    typeLabel = e.className,
                    actionLabel = "Open in Compendium",
                    activate = function()
                        Compendium.Open{
                            contentType = e.contentType,
                            search = e.name,
                            targetKey = e.classKey,
                        }
                    end,
                }
            end
        end
        return results
    end,
}