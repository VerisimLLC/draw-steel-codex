local mod = dmhub.GetModLoading()

local _gui = gui

--- @class gui
gui = {
}

--a table, not a function: every gui.X lookup falls through here.
setmetatable(gui, {
	__index = _gui,
})

--Style conversion cache. A panel's `styles` arg is usually a list of plain tables, often a
--module-level list shared by many panels, and the engine converted every table into a new
--style object on every panel built (~285 us per styles arg, a quarter of a panel's cost
--when building an ability card). Each plain table is now converted once with gui.Style,
--keyed by the table itself (weakly, so it can still be collected), and reused while its
--fields hold the same values; a table changed after use is converted again. Nested
--tables (selectors, gradients) are compared by identity, so editing one in place after a
--panel used it is not noticed -- build a new table instead. The engine already shares
--gui.Style objects between panels, so a reused style behaves as before.
local g_convertedStyles = setmetatable({}, { __mode = "k" })

--Second level: converted styles by CONTENT, kept across codemod reloads (a global). Entering a
--game re-runs every codemod, so every module-level style table is a new table and the
--identity cache above misses on all of them: re-converting cost 20-60 ms per game entry. The
--key spells out every field (strings length-prefixed, floats exact, nested tables recursed),
--so two tables share a style only when gui.Style would read the same values from them.
--Userdata and function values are keyed by identity. Theme @tokens are resolved in Lua
--before a table gets here, so a theme change makes different content, not a stale hit.
local g_stylesByContent = rawget(_G, "g_guiStylesByContent") or { count = 0, styles = {} }
g_guiStylesByContent = g_stylesByContent
--Dynamically built styles (sizes, colours) can make endless distinct keys; start over past this.
local g_maxStylesByContent = 20000

local g_identityKeyIds = setmetatable({}, { __mode = "k" })
local g_nextIdentityKeyId = 0

local function StyleKeyLess(a, b)
	local ta, tb = type(a), type(b)
	if ta ~= tb then
		return ta < tb
	end
	return a < b
end

--Appends the content key of v to parts. Returns false when v cannot be keyed (a cycle or deep
--nesting, or table keys that are not strings or numbers); the caller then skips this cache.
local function AppendStyleKey(v, parts, depth)
	local t = type(v)
	if t == "string" then
		parts[#parts+1] = "s" .. #v .. ":" .. v
	elseif t == "number" then
		if math.type(v) == "integer" then
			parts[#parts+1] = "i" .. v
		else
			parts[#parts+1] = string.format("f%a", v)
		end
	elseif t == "boolean" then
		parts[#parts+1] = v and "T" or "F"
	elseif t == "table" then
		if depth > 4 then
			return false
		end
		local keys = {}
		for k in pairs(v) do
			local kt = type(k)
			if kt ~= "string" and kt ~= "number" then
				return false
			end
			keys[#keys+1] = k
		end
		table.sort(keys, StyleKeyLess)
		parts[#parts+1] = "{"
		for _,k in ipairs(keys) do
			if not AppendStyleKey(k, parts, depth + 1) then
				return false
			end
			parts[#parts+1] = "="
			if not AppendStyleKey(v[k], parts, depth + 1) then
				return false
			end
		end
		parts[#parts+1] = "}"
	else
		local id = g_identityKeyIds[v]
		if id == nil then
			g_nextIdentityKeyId = g_nextIdentityKeyId + 1
			id = g_nextIdentityKeyId
			g_identityKeyIds[v] = id
		end
		parts[#parts+1] = "u" .. id
	end
	return true
end

local function StyleContentKey(tbl)
	local parts = {}
	if not AppendStyleKey(tbl, parts, 0) then
		return nil
	end
	return table.concat(parts)
end

local function CachedStyle(tbl)
	local entry = g_convertedStyles[tbl]
	if entry ~= nil then
		local snapshot = entry.snapshot
		local n = 0
		local same = true
		for k,v in pairs(tbl) do
			if snapshot[k] ~= v then
				same = false
				break
			end
			n = n + 1
		end
		if same and n == entry.count then
			return entry.style
		end
	end

	local snapshot = {}
	local n = 0
	for k,v in pairs(tbl) do
		snapshot[k] = v
		n = n + 1
	end
	local contentKey = StyleContentKey(tbl)
	local style = contentKey ~= nil and g_stylesByContent.styles[contentKey] or nil
	if style == nil then
		style = _gui.Style(tbl)
		--A bgimage still loading converts to no image. Keeping that style would leave every later
		--panel built from this table without the image for the session, so convert it again next time.
		if style.bgimagePending then
			return style
		end
		if contentKey ~= nil then
			if g_stylesByContent.count >= g_maxStylesByContent then
				g_stylesByContent.styles = {}
				g_stylesByContent.count = 0
			end
			g_stylesByContent.styles[contentKey] = style
			g_stylesByContent.count = g_stylesByContent.count + 1
		end
	end
	g_convertedStyles[tbl] = { style = style, snapshot = snapshot, count = n }
	return style
end

--The engine's reading of a styles value (SheetPanel.ParseStyles): a style object is used as
--is, a table with a list part is a list (nils skipped, nesting allowed), any other table is
--one style. Returns false for anything else, which is left for the engine to handle.
local function AppendCachedStyles(s, out)
	local t = type(s)
	if t == "userdata" then
		out[#out+1] = s
		return true
	elseif t == "table" then
		local len = rawlen(s)
		if len > 0 then
			for i=1,len do
				local item = s[i]
				if item ~= nil and not AppendCachedStyles(item, out) then
					return false
				end
			end
			return true
		end
		out[#out+1] = CachedStyle(s)
		return true
	end
	return false
end

--The engine constructors, unwrapped: a reload runs this file again with gui already the
--wrapped proxy, and must not wrap a wrapper.
local g_rawConstructors = rawget(_G, "g_guiRawConstructors") or {}
g_guiRawConstructors = g_rawConstructors

for _,name in ipairs{"Panel", "Label", "Input", "Table", "TableRow", "Carousel", "TextEditor", "Icon", "MapPreview", "DicePreview", "Checkbox"} do
	local ctor = g_rawConstructors[name] or _gui[name]
	if type(ctor) == "function" then
		g_rawConstructors[name] = ctor
		gui[name] = function(args)
			local styles = type(args) == "table" and rawget(args, "styles") or nil
			if type(styles) ~= "table" then
				return ctor(args)
			end
			local converted = {}
			if not AppendCachedStyles(styles, converted) then
				return ctor(args)
			end
			--the args table is the caller's: put their styles back once the engine has read it.
			rawset(args, "styles", converted)
			local result = ctor(args)
			rawset(args, "styles", styles)
			return result
		end
	end
end

local m_focus = nil

--- If a panel has the focus.
--- @return boolean
function gui.HasFocus()
	if m_focus and m_focus.valid then
		return true
	else
		return false
	end
end

--- Gets the panel that is focused.
--- @return nil|Panel
function gui.GetFocus()
	if m_focus and m_focus.valid then
		return m_focus
	end

	return nil
end

dmhub.GetFocus = gui.GetFocus

--- Set the focus to a given element.
--- @param newFocus nil|Panel
function gui.SetFocus(newFocus)
	if newFocus == m_focus then
		return
	end

	local focusInfo = {
		oldFocus = m_focus,
		newFocus = newFocus,
	}

	if m_focus and m_focus.valid then
		m_focus:RemoveClass('focus')
		m_focus:FireEvent('defocus', newFocus)
		local p = m_focus
		while p ~= nil do
			p:FireEvent("childdefocus", focusInfo)
			p = p.parent
		end
	end

	m_focus = focusInfo.newFocus

	if m_focus then
		if m_focus.canFocus then
			m_focus.hasFocus = true
		end
		m_focus:AddClass('focus')
		m_focus:FireEvent('focus')

		local p = m_focus
		while p ~= nil do
			p:FireEvent("childfocus")
			p = p.parent
		end

		--we want to keep the dialog capturing escape since it will take care of defocusing on escape.
		if gamehud.dialog ~= nil and gamehud.dialog.sheet ~= nil then
			gamehud.dialog.sheet.captureEscape = true
		end
	else
		if gamehud.dialog ~= nil and gamehud.dialog.sheet ~= nil then
			gamehud.dialog.sheet.captureEscape = false
		end
	end
end

--- If a child in the hierarchy has the focus.
--- @return boolean
function gui.ChildHasFocus(panel)
	return panel ~= nil and panel.valid and panel.enabled and m_focus ~= nil and m_focus.valid and m_focus:IsDescendantOf(panel)
end

--- If this panel, or anything below it, currently owns an open popup.
---
--- Popups are not children - they live in the overlay layer and are reachable
--- only through their owner's .popup - so this walks the subtree looking for
--- owners rather than looking at the popup layer.
--- @param panel nil|Panel
--- @return boolean
function gui.SubtreeHasPopup(panel)
	if panel == nil or panel.valid == false then
		return false
	end

	if panel.popup ~= nil then
		return true
	end

	for _,child in ipairs(panel.children) do
		if gui.SubtreeHasPopup(child) then
			return true
		end
	end

	return false
end

--- Run rebuild(panel) now, unless a popup is open somewhere beneath panel - in
--- which case park the rebuild and replay it once the popup closes.
---
--- Lists that rebuild their children wholesale from a monitor have a hazard:
--- destroying a panel destroys any popup it owns, and a monitor fires on the
--- round trip of OUR OWN write as readily as on another client's edit. So a
--- refresh can land while the user has a context menu or popout open and yank
--- it out from under the cursor - the popup appears to open and immediately
--- close again. Guarding the rebuild with this leaves the list momentarily
--- stale, but stale-and-matching-the-popup beats correct-and-gone.
---
--- The parked rebuild re-reads state when it finally runs, so a second park
--- simply replaces the first: several coalesced updates cost one rebuild.
---
--- Panels using this must declare a `data` table and route their 'think' event
--- to gui.ThinkDeferredRebuild. thinkTime is armed only while a rebuild is
--- parked, so a panel with nothing parked costs nothing.
--- @param panel Panel
--- @param rebuild fun(panel:Panel):nil
function gui.RebuildDeferringPopups(panel, rebuild)
	if gui.SubtreeHasPopup(panel) then
		panel.data.deferredRebuild = rebuild
		panel.thinkTime = 0.25
		return
	end

	panel.data.deferredRebuild = nil
	panel.thinkTime = nil
	rebuild(panel)
end

--- The 'think' half of gui.RebuildDeferringPopups: replays the parked rebuild
--- as soon as the popup that blocked it is gone, and disarms the poll.
--- @param panel Panel
function gui.ThinkDeferredRebuild(panel)
	local rebuild = panel.data.deferredRebuild
	if rebuild == nil then
		panel.thinkTime = nil
		return
	end

	if gui.SubtreeHasPopup(panel) then
		return
	end

	panel.data.deferredRebuild = nil
	panel.thinkTime = nil
	rebuild(panel)
end

--- Get the main dialog panel which dialogs can be parented to.
--- @return Panel
function gui.DialogPanel()
	return gamehud.mainDialogPanel
end

--- Show the given dialog. Pass the mod to ensure the dialog will be destroyed if your mod is unloaded.
--- @param mod nil|CodeModInterface
--- @param dialog Panel
function gui.ShowDialog(mod, dialog)
	if dialog == nil then
		return
	end

	gamehud.mainDialogPanel:AddChild(dialog)
	dialog:PulseClass("fadein")

	if mod ~= nil then
		mod.unloadHandlers[#mod.unloadHandlers+1] = function()
			if dialog ~= nil and dialog.valid then
				dialog:DestroySelf()
			end
		end
	end
end

--- Show the given dialog over the map area. Pass the mod to ensure the dialog will be destroyed if your mod is unloaded.
--- @param mod nil|CodeModInterface
--- @param dialog Panel
function gui.ShowDialogOverMap(mod, dialog)
	if dialog == nil or rawget(_G, "gamehud") == nil then
		return
	end

	gamehud.dialogWorldPanel:AddChild(dialog)
	dialog:PulseClass("fadein")

	if mod ~= nil then
		mod.unloadHandlers[#mod.unloadHandlers+1] = function()
			if dialog ~= nil and dialog.valid then
				dialog:DestroySelf()
			end
		end
	end
end


--- Show a modal dialog. options.owner routes the modal: when the owner
--- element lives in a native popout window, the modal appears inside THAT
--- OS window (in the window's own modal layer) instead of the main app
--- window. Returns the modal layer used -- a dialog that closes itself
--- should capture it and close via gui.CloseModalInLayer, which stays
--- correct even if the owner element is destroyed while the dialog is up
--- (gui.CloseModal(owner) re-resolves through the owner and falls back to
--- the global layer once the owner is gone).
--- @param panel Panel
--- @options {nofade: nil|boolean, owner: nil|Panel}
--- @return Panel
function gui.ShowModal(panel, options)
	return gamehud:ShowModal(panel, options)
end

--- Close the topmost modal in the given modal layer (as returned by
--- gui.ShowModal). The layer-addressed twin of gui.CloseModal.
--- @param layer nil|Panel
function gui.CloseModalInLayer(layer)
	gamehud:CloseModalInLayer(layer)
end

--- Close the modal dialog that is currently displayed. owner (optional)
--- routes the close the same way gui.ShowModal routes the open: pass the
--- owner the modal was shown with to close a popout-window modal.
--- @param owner nil|Panel
function gui.CloseModal(owner)
	gamehud:CloseModal(owner)
end

--- Get the currently displayed modal dialog. owner (optional) asks about
--- the modal layer of the window that owner lives in; nil asks about the
--- main window's global layer.
--- @param owner nil|Panel
--- @return nil|Panel
function gui.GetModal(owner)
	return gamehud:GetModal(owner)
end

--- Display a modal message dialog.
--- @param args ModalMessageArgs
function gui.ModalMessage(args)
	gamehud:ModalMessage(args)
end

--- Show an upload dialog.
--- @param args UploadDialogArgs
function gui.UploadDialog(args)
	return gamehud:UploadDialog(args)
end


--- The single placement-prompt banner currently on screen, if any. A new call
--- to gui.ShowPlacementBanner replaces it so prompts never stack.
local g_placementBanner = nil

--- Show a floating "click the map to place ..." prompt banner for an engine
--- placement flow, and (in mode 1) enter that placement mode.
---
--- The engine's placement hooks (dmhub.GetSelectedMonster /
--- GetSelectedCharacters / GetSelectedEncounter) read placement data off the
--- CURRENTLY FOCUSED panel, so entering placement mode is a matter of focusing
--- a panel that carries the right data field (monsterid / charid / encounter).
--- This helper covers the two shapes that arise:
---
---   1. The banner itself is the focus target. Pass `data` (e.g.
---      {monsterid = ...}); the banner carries it and this helper focuses it,
---      so the engine enters placement mode. Bestiary / global-search flow.
---   2. Some other panel is the focus target (it already carries the data and
---      the caller has already focused it). Pass `watch = thatPanel`; the
---      banner is passive and just displays the prompt while that panel holds
---      focus. Encounter-widget flow, where the widget carries data.encounter.
---
--- The banner removes itself as soon as the focus target loses focus (Esc and
--- right-click both clear focus natively), or when `complete` (if given)
--- returns true (single-placement flows that end when the token lands).
---
--- @param options {text?: string, name?: string, data?: table, watch?: Panel, complete?: fun():boolean}
---   text     full prompt text (may contain <b>..</b> markup). Takes priority.
---   name     when text is omitted, the placed thing's name; formatted into the
---            standard "Click the map to place <b>NAME</b>. ..." house phrasing.
---   data     placement data the banner should carry and be focused (mode 1).
---   watch    external focus-target panel to follow (mode 2). When set, this
---            helper does NOT change focus -- the caller focuses the target.
---   complete optional predicate polled each tick; when true the banner clears
---            focus and removes itself.
--- @return nil|Panel the banner, or nil if it could not be created.
function gui.ShowPlacementBanner(options)
	options = options or {}

	--replace any banner already showing so we never stack prompts.
	if g_placementBanner ~= nil and g_placementBanner.valid then
		g_placementBanner:DestroySelf()
	end
	g_placementBanner = nil

	--the title bar is a stable fullscreen-width surface to float from;
	--floating means the banner does not participate in the bar's layout.
	local topBar = gui.GetSheetById("topBar")
	if topBar == nil then
		return nil
	end

	local text = options.text
	if text == nil and options.name ~= nil then
		text = string.format("Click the map to place <b>%s</b>. Right-click or Esc to cancel.", options.name)
	end
	text = text or "Click the map to place. Right-click or Esc to cancel."

	local watch = options.watch
	local complete = options.complete

	local banner
	banner = gui.Label{
		id = "placementBanner",
		floating = true,
		text = text,
		width = "auto",
		height = "auto",
		maxWidth = 700,
		halign = "center",
		valign = "top",
		y = 60,
		fontSize = 20,
		color = "#ffffff",
		bgimage = true,
		bgcolor = "#000000dd",
		pad = 12,
		borderBox = true,

		--mode 1: the engine's placement hooks read this off the focused panel
		--(the banner). nil in mode 2, where the watched panel carries the data.
		data = options.data,

		--the focus target is the banner (mode 1) or the watched panel (mode 2).
		--the engine exits placement when that target loses focus (Esc and
		--right-click clear it natively); follow it by removing the banner.
		thinkTime = 0.1,
		think = function(element)
			local target = watch or element
			if mod.unloaded or target == nil or not target.valid or gui.GetFocus() ~= target then
				if g_placementBanner == element then
					g_placementBanner = nil
				end
				element:DestroySelf()
				return
			end
			if complete ~= nil and complete() then
				if g_placementBanner == element then
					g_placementBanner = nil
				end
				gui.SetFocus(nil)
				element:DestroySelf()
			end
		end,
	}

	topBar:AddChild(banner)
	g_placementBanner = banner

	--mode 1: focus the banner so it becomes the placement focus target. In
	--mode 2 the caller has already focused the external target panel.
	if watch == nil then
		gui.SetFocus(banner)
	end

	return banner
end


--- Classes that, when present in `options.classes`, signal that gui.Button
--- should take the icon-only (panel-based) render path. The theme rule for
--- the kind class (e.g. `{iconButton, addButton}`) supplies the bgimage.
--- Each entry's value is a config table whose recognized fields are:
---   escapeActivates = bool       -- sets args.escapeActivates
---   escapePriority  = string     -- resolved as EscapePriority[name] at call time
---   pressSoundEvent = string     -- when caller supplies `press`, wraps it to
---                                  fire this audio event before the user's press
---   confirm         = table      -- when caller supplies `requireConfirm = true`
---                                  AND a click/press handler, wraps it with a
---                                  gui.ModalMessage. Fields: title, message,
---                                  actionText.
--- An empty table means "no kind-specific behavior" (just the icon path).
--- Mods may add to this table.
gui.iconButtonClasses = {
	addButton = {},
	closeButton = {
		escapeActivates = true,
		escapePriority  = "EXIT_DIALOG",
		pressSoundEvent = "UI.WindowClose",
	},
	copyButton = {},
	deleteButton = {
		confirm = {
			title      = "Confirm Delete",
			message    = "Are you sure you want to delete this item?",
			actionText = "Delete",
		},
	},
	maximizeButton = {},
	pagingArrow = {},
	settingsButton = {},
	customiseAbilityButton = {},
}

--- Options for gui.Button: the Label args plus the keys gui.Button consumes
--- itself before it builds the label or panel.
--- @class ButtonArgs:LabelArgs
--- @field icon? string Icon image. With no `text` the button renders icon-only.
--- @field requireConfirm? boolean With a kind class whose gui.iconButtonClasses config has `confirm`, wraps click/press in a confirmation modal.
--- @field classes? string[] Must be a list: the class names are copied with ipairs, so a bare string would be dropped.
--- @field tooltip? string|LabelArgs Text (or label args) for a hover tooltip, built with gui.Tooltip.

--- Options for the panel-based button helpers (gui.AddButton, gui.CloseButton,
--- gui.DeleteItemButton, gui.IconButton, ...): the Panel args plus the keys
--- those helpers consume themselves. Each helper reads only the keys it documents.
--- @class PanelButtonArgs:PanelArgs
--- @field icon? string Icon image (gui.DiamondButton, gui.HudIconButton, gui.IconButton, gui.SettingsButton).
--- @field flipicon? boolean Mirror the icon horizontally (gui.IconButton).
--- @field requireConfirm? boolean Wrap click/press in a confirmation modal (gui.DeleteItemButton).
--- @field press? fun(element: Panel, ...: any): any
--- @field classes? string[] Must be a list: the class names are copied with ipairs, so a bare string would be dropped.
--- @field tooltip? string|LabelArgs Text (or label args) for a hover tooltip, built with gui.Tooltip.

--- Create a button. Three render shapes:
---  - text only, or text + icon -> a {label, button} (existing chrome).
---  - icon-only via `icon = "path"` (no text) -> a panel themed by `iconButton`.
---  - icon-only via a kind class registered in `gui.iconButtonClasses`
---    (e.g. `classes = {"addButton"}`) -> a panel themed by `iconButton`,
---    with the bgimage supplied by the kind's theme rule and any kind config
---    (escape activation, press sound) applied from `gui.iconButtonClasses`.
--- The icon-only paths bypass the {label, button} cascade entirely so the
--- icon's bgimage/bgcolor don't fight chrome rules.
--- @param options ButtonArgs
--- @return Label|Panel
function gui.Button(options)
	-- Detect class-based icon-only mode: any class in options.classes that is
	-- registered in gui.iconButtonClasses triggers the panel path.
	local kindConfig = nil
	if options.classes ~= nil then
		for _,c in ipairs(options.classes) do
			if gui.iconButtonClasses[c] then
				kindConfig = gui.iconButtonClasses[c]
				break
			end
		end
	end

	-- Icon-only path: return a panel themed via iconButton. The optional
	-- `color` param overrides the @fg tint for status-accented icons. The
	-- bgimage may come from `options.icon` (callsite) or from a kind-class
	-- theme rule (e.g. `{iconButton, addButton}` -> `bgimage = "..."`).
	if (options.icon ~= nil and options.text == nil) or kindConfig ~= nil then
		-- Pre-extract `requireConfirm` so it doesn't leak into args via the
		-- generic merge below. Used by kinds whose config has a `confirm` table
		-- (e.g. deleteButton) to wrap click/press with a confirmation modal.
		local requireConfirm = options.requireConfirm
		options.requireConfirm = nil

		--a bag of panel args and handlers, keyed by any option name.
		---@type table<any, any>
		local args = {
			classes = {"iconButton"},
		}

		-- Inner icon panel owns the bgimage and tint so chrome (border, hit
		-- target, selected/hover state) can sit on the outer iconButton panel
		-- and the icon can be insetted independently (e.g. 90% when bordered).
		-- Kind-class buttons (addButton, deleteButton, ...) leave bgimage nil
		-- and let `{panel, buttonIcon, parent:kindName}` rules paint it.
		local iconPanel = gui.Panel{
			classes = {"buttonIcon"},
			bgcolor = options.color,
			bgimage = options.icon,
		}
		args[#args+1] = iconPanel

		-- Apply kind-config defaults BEFORE merging options so callers can
		-- still override (e.g. pass their own escapeActivates = false).
		if kindConfig ~= nil then
			if kindConfig.escapeActivates ~= nil then
				args.escapeActivates = kindConfig.escapeActivates
			end
			if kindConfig.escapePriority and EscapePriority then
				args.escapePriority = EscapePriority[kindConfig.escapePriority]
			end
		end

		if options.tooltip ~= nil then
			options.events = options.events or {}
			options.events.hover = gui.Tooltip(options.tooltip)
			options.tooltip = nil
		end

		if options.classes ~= nil then
			for _,c in ipairs(options.classes) do
				if c ~= "iconButton" then
					args.classes[#args.classes+1] = c
				end
			end
			options.classes = nil
		end

		for k,v in pairs(options) do
			if k ~= "icon" and k ~= "color" then
				args[k] = v
			end
		end

		-- setIcon: swap the glyph at runtime. The image lives on the inner
		-- buttonIcon child, not on the outer iconButton the caller holds, so
		-- callers fire this event instead of assigning bgimage on `element`.
		-- Usage: element:FireEvent("setIcon", "path/to/icon.png")
		-- Assigned after the options merge so the framework's setIcon is
		-- authoritative and cannot be silently clobbered by a caller.
		args.setIcon = function(_, iconPath)
			iconPanel.bgimage = iconPath
		end

		-- Confirmation wrap: when the caller supplied `requireConfirm = true`
		-- AND the kind has a `confirm` config AND a click/press handler, wrap
		-- it with a gui.ModalMessage. Replicates gui.DeleteItemButton's logic.
		if kindConfig and kindConfig.confirm and requireConfirm then
			local cfg = kindConfig.confirm
			for _, clickid in ipairs({"click", "press"}) do
				if args[clickid] then
					local oldClick = args[clickid]
					args[clickid] = function(element)
						gui.ModalMessage{
							owner = element,
							title = cfg.title,
							message = cfg.message,
							options = {
								{
									text = "Cancel",
									execute = function()
										gui.CloseModal(element)
									end,
								},
								{
									text = cfg.actionText,
									execute = function()
										oldClick(element)
										gui.CloseModal(element)
									end,
								},
							},
						}
					end
				end
			end
		end

		-- Press-sound default: install a sound-firing press handler ONLY when
		-- the caller did not provide their own. If the caller supplied `press`,
		-- leave it untouched -- the caller has opted to handle the press fully
		-- and own its audio behavior.
		if kindConfig and kindConfig.pressSoundEvent and args.press == nil then
			local soundEvent = kindConfig.pressSoundEvent
			args.press = function(element)
				audio.FireSoundEvent(soundEvent)
			end
		end

		return gui.Panel(args)
	end

	local args = {
		classes = {'button'},
	}

	if options.tooltip ~= nil then
		options.events = options.events or {}
		options.events.hover = gui.Tooltip(options.tooltip)
		options.tooltip = nil
	end

	if options.classes ~= nil then
		for _,c in ipairs(options.classes) do
			args.classes[#args.classes+1] = c
		end

		options.classes = nil
	end

	if options.icon ~= nil then
		args.classes[#args.classes+1] = "hasIcon"

		args[#args+1] = gui.Panel{
			classes = {"buttonIcon"},
			bgcolor = options.color,
			bgimage = options.icon,
		}

		options.icon = nil
	end

	for k,option in pairs(options) do
		args[k] = option
	end

	return gui.Label(args)
end

--- Create a diamond shaped button.
--- @param options PanelButtonArgs
--- @return Panel
function gui.DiamondButton(options)

	local icon = options.icon or "ui-icons/Plus.png"
	options.icon = nil

	local iconPanel = gui.Panel{
		width = "70%",
		height = "70%",
		bgimage = icon,
		bgcolor = options.color or "white",
		halign = "center",
		valign = "center",
	}

	options.color = nil

	local params = {
		flow = "none",
		borderWidth = 0,
		gui.Panel{
			--this panel is a background that isn't normally displayed, but can offer a backing if needed..
			classes = {"iconBackground"},
			width = "90%",
			height = "90%",
			bgimage = "panels/square.png",
			rotate = 45,
			halign = "center",
			valign = "center",
		},
		iconPanel,
		gui.Panel{
			classes = {"iconBorder"},
			styles = {
				gui.Style{
					selectors = {"iconBorder"},
					borderColor = options.borderColor or Styles.textColor,
				}
			},
			width = "80%",
			height = "80%",
			rotate = 45,
			borderWidth = options.borderWidth or 2,
			bgcolor = "clear",
			bgimage = "panels/square.png",
			halign = "center",
			valign = "center",
		},


		icon = function(element, iconid)
			iconPanel.bgimage = iconid
		end,
		display = function(element, display)
			for k,v in pairs(display) do
				iconPanel.selfStyle[k] = v
			end
		end,
	}

	options.borderWidth = nil
	options.borderColor = nil

	for k,v in pairs(options) do
		params[k] = v
	end

	return gui.Panel(params)
end

local throttleAddDeprecated = 0
--- A little "plus" button for adding new items.
--- @param options PanelButtonArgs
--- @return Panel
function gui.AddButton(options)
	if false and devmode() and dmhub.Time() - throttleAddDeprecated >= 60 then
		throttleAddDeprecated = dmhub.Time()
		local caller = debug.getinfo(2, "Sl")
		local location = "unknown location"
		if caller ~= nil then
			location = string.format("%s:%d", caller.short_src, caller.currentline)
		end
		SendTitledChatMessage(string.format("gui.AddButton() - use gui.Button() instead. See theming guide. Called from %s", location), "deprecated", "#cc6666")
	end

	local args = {
		classes = {'plusButton', "addButton"},
		bgimage = 'ui-icons/Plus.png',
		bgcolor = "white",
	}

	if options.tooltip ~= nil then
		options.events = options.events or {}
		options.events.hover = gui.Tooltip(options.tooltip)
		options.tooltip = nil
	end

	if options.classes ~= nil then
		for _,c in ipairs(options.classes) do
			args.classes[#args.classes+1] = c
		end

		options.classes = nil
	end

	for k,option in pairs(options) do
		args[k] = option
	end

	return gui.Panel(args)
end

--- A generic button in the same style as the "close button"
--- @param options PanelButtonArgs
--- @return Panel
function gui.SimpleIconButton(options)
	local args = {
		classes = {'close-button', "closeButton", "iconButton"},
		bgimage = 'phosphor/x-bold.png',
	}

	if options.classes ~= nil then
		for _,c in ipairs(options.classes) do
			args.classes[#args.classes+1] = c
		end

		options.classes = nil
	end

	for k,option in pairs(options) do
		args[k] = option
	end

	return gui.Panel(args)
end


local throttleCloseDeprecated = 0
--- An "x" button for closing out dialogs.
--- @param options PanelButtonArgs
--- @return Panel
function gui.CloseButton(options)
	if false and devmode() and dmhub.Time() - throttleCloseDeprecated >= 60 then
		throttleCloseDeprecated = dmhub.Time()
		local caller = debug.getinfo(2, "Sl")
		local location = "unknown location"
		if caller ~= nil then
			location = string.format("%s:%d", caller.short_src, caller.currentline)
		end
		SendTitledChatMessage(string.format("gui.CloseButton() - use gui.Button() instead. See theming guide. Called from %s", location), "deprecated", "#cc6666")
	end

	local args = {
		classes = {'close-button', "closeButton"},
		--phosphor X, matching the themed closeButton kind rule in
		--DefaultStyles -- legacy call sites keep visual parity with
		--the canonical close while they await migration.
		bgimage = 'phosphor/x-bold.png',
		escapeActivates = true,
		escapePriority = EscapePriority.EXIT_DIALOG,
	}

	if options.classes ~= nil then
		for _,c in ipairs(options.classes) do
			args.classes[#args.classes+1] = c
		end

		options.classes = nil
	end

	for k,option in pairs(options) do
		args[k] = option
	end

	if options.press ~= nil then
		args.press = function (element)
			audio.FireSoundEvent("UI.WindowClose")
			options.press(element)
		end
	end


	return gui.Panel(args)
end

local g_deleteButtonStyles = {
	{
		priority = 10,
		selectors = {'delete-item-button'},
		bgcolor = "white",
	},
	{
		priority = 10,
		selectors = {'delete-item-button','hover'},
		bgcolor = "red",
	},
	{
		priority = 10,
		selectors = {'delete-item-button','press'},
		bgcolor = "#990000",
	},

}

--- A "trash can" button for deleting elements.
--- @param options PanelButtonArgs
--- @return Panel
function gui.DeleteItemButton(options)
    local requireConfirm = options.requireConfirm or false
    options.requireConfirm = nil

	--a bag of panel args and handlers, keyed by any option name.
	---@type table<any, any>
	local args = {
		classes = {'delete-item-button', "deleteItemButton"},
		bgimage = 'icons/icon_tool/icon_tool_44.png',
		borderWidth = 0,
		styles = g_deleteButtonStyles,
	}

	if options.classes then
		for i,item in ipairs(options.classes) do
			args.classes[#args.classes+1] = item
		end
		options.classes = nil
	end

	if options.styles then
		local styles = {}
		for i,s in ipairs(args.styles) do
			styles[#styles+1] = s
		end
		for i,item in ipairs(options.styles) do
			styles[#styles+1] = item
		end
		options.styles = nil
		args.styles = styles
	end

	for k,option in pairs(options) do
		args[k] = option
	end

    for _,clickid in ipairs({"click", "press"}) do
        if requireConfirm and args[clickid] then
            local oldClick = args[clickid]
            args[clickid] = function(element)
                gui.ModalMessage{
                    owner = element,
                    title = "Confirm Delete",
                    message = "Are you sure you want to delete this item?",
                    options = {
                        {
                            text = "Cancel",
                            execute = function()
                                gui.CloseModal(element)
                            end,
                        },
                        {
                            text = "Delete",
                            execute = function()
                                oldClick(element)
                                gui.CloseModal(element)
                            end,
                        },
                    },
                }
            end
        end
    end

	return gui.Panel(args)
end

local throttleCopyDeprecated = 0
--- A "copy" button for copying items to the clipboard.
--- @param options PanelArgs
--- @return Panel
function gui.CopyButton(options)
	if false and devmode() and dmhub.Time() - throttleCopyDeprecated >= 60 then
		throttleCopyDeprecated = dmhub.Time()
		local caller = debug.getinfo(2, "Sl")
		local location = "unknown location"
		if caller ~= nil then
			location = string.format("%s:%d", caller.short_src, caller.currentline)
		end
		SendTitledChatMessage(string.format("gui.CopyButton() - use gui.Button() instead. See theming guide. Called from %s", location), "deprecated", "#cc6666")
	end

	local args = {
		classes = {"iconButton"},
		bgimage = "icons/icon_app/icon_app_108.png",
	}

	for k,v in pairs(options) do
		args[k] = v
	end

	return gui.Panel(args)
end

local throttleSettingsDeprecated = 0
--- A "gear" settings button.
--- @param options PanelButtonArgs
--- @return Panel
function gui.SettingsButton(options)
	if false and devmode() and dmhub.Time() - throttleSettingsDeprecated >= 60 then
		throttleSettingsDeprecated = dmhub.Time()
		local caller = debug.getinfo(2, "Sl")
		local location = "unknown location"
		if caller ~= nil then
			location = string.format("%s:%d", caller.short_src, caller.currentline)
		end
		SendTitledChatMessage(string.format("gui.SettingsButton() - use gui.Button() instead. See theming guide. Called from %s", location), "deprecated", "#cc6666")
	end

	local args = {
		classes = {'iconButton', "settingsButton"},
		bgimage = 'ui-icons/skills/98.png',
	}

	if options.classes then
		for i,item in ipairs(options.classes) do
			args.classes[#args.classes+1] = item
		end
		options.classes = nil
	end

	for k,option in pairs(options) do
		if k == "icon" then
			--hack for old 'icon' key.
			args['bgimage'] = option
		else
			args[k] = option
		end
	end

	return gui.Panel(args)
end

local throttleHudIconDeprecated = 0
--- A little icon button to show in the hud.
--- @param options PanelButtonArgs
--- @return Panel
function gui.HudIconButton(options)
	if false and devmode() and dmhub.Time() - throttleHudIconDeprecated >= 60 then
		throttleHudIconDeprecated = dmhub.Time()
		local caller = debug.getinfo(2, "Sl")
		local location = "unknown location"
		if caller ~= nil then
			location = string.format("%s:%d", caller.short_src, caller.currentline)
		end
		SendTitledChatMessage(string.format("gui.HudIconButton() - use gui.Button() instead. See theming guide. Called from %s", location), "deprecated", "#cc6666")
	end

	local args = {
		classes = {"hudIconButton"},
		children = {
			gui.Panel{
				classes = {"hudIconButtonIcon"},
				interactable = false,
				bgimage = options.icon,
				seticon = function(element, icon)
					element.bgimage = icon
				end,

			}
		},
	}

	for _,c in ipairs(options.classes or {}) do
		args.classes[#args.classes+1] = c
	end
	options.classes = nil

	for k,option in pairs(options) do
		if k ~= 'icon' then
			args[k] = options[k]
		end
	end

	return gui.Panel(args)
end

--- A panel to put on top of a dialog and show a nice border.
--- @return Panel
function gui.DialogBorder()
	return gui.Panel{
		classes = {'dialog-border', "dialogBorder"},
		floating = true,
		interactable = false,
	}
end

--- A panel to border some parent element which has children inside of it.
--- @param args {image: nil|string, width: number, border: nil|number, grow: nil|number}
--- @return Panel
function gui.Border(args)
	return gui.Panel{
		bgimage = args.image or 'panels/InventorySlot_Border.png',
		floating = true,
		interactable = false,

		selfStyle = {
			bgcolor = "white",
			bgslice = args.width,
			border = args.border,
			width = '100%+' .. ((args.grow or 0)*2),
			height = '100%+' .. ((args.grow or 0)*2),
			halign = 'center',
			valign = 'center',
		}
	}
end

--- A panel to border some parent element which has children inside of it.
--- @param args {image: nil|string, width: number, border: nil|number, grow: nil|number}
--- @return Panel
function gui.PrettyBorder(args)
	local options = DeepCopy(args or {})
	if options.grow == nil then
		options.grow = 10
	end

	if options.width == nil then
		options.width = 18
	end

	return gui.Border(options)
end

local iconButtonIconStyle = gui.Style{
	width = '90%',
	height = '90%',
}

local iconButtonIconStyleFlipped = gui.Style{
	width = '90%',
	height = '90%',
	scale = {x = -1, y = 1},
}

local throttleIconButtonDeprecated = 0
--- A small button with an icon on it.
--- @param args PanelButtonArgs
--- @return Panel
function gui.IconButton(args)
	if false and devmode() and dmhub.Time() - throttleIconButtonDeprecated >= 60 then
		throttleIconButtonDeprecated = dmhub.Time()
		local caller = debug.getinfo(2, "Sl")
		local location = "unknown location"
		if caller ~= nil then
			location = string.format("%s:%d", caller.short_src, caller.currentline)
		end
		SendTitledChatMessage(string.format("gui.IconButton() - use gui.Button() instead. See theming guide. Called from %s", location), "deprecated", "#cc6666")
	end

	local iconPanel = gui.Panel{
						bgimage = args.icon,
						styles = {
							cond(args.flipicon, iconButtonIconStyleFlipped, iconButtonIconStyle)
						},
					}
	local mainPanel = gui.Panel{
		bgimage = 'panels/ButtonSquareBackground.png',
		interactable = false,
		style = {
			margin = 0,
		},

		children = {
			gui.Panel{
				bgimage = 'panels/ButtonForegroundRed.png',
				styles = {
					{
						width = '80%',
						height = '80%',
						valign = 'center',
						halign = 'center',
					},
					{
						selectors = 'hover',
						brightness = 1.5,
						transitionTime = 0.1,
					},
					{
						selectors = 'press',
						brightness = 0.5,
					},
				},

				children = {
					iconPanel,
				}
			},
		},
	}

	local options = DeepCopy(args)
	options.icon = nil
	options.flipicon = nil
	options.children = {mainPanel}
	options.interactable = false

	options.style = options.style or {}
	options.style.bgcolor = 'white'

	options.data = options.data or {}
	options.data.SetIcon = function(iconid)
		iconPanel.bgimage = iconid
	end

	if options.tooltip ~= nil then
		options.events = options.events or {}
		options.events.hover = gui.Tooltip(options.tooltip)
		options.tooltip = nil
	end

	return gui.Panel(options)
end

local prettyButtonStyles = {
	gui.Style{
		classes = {'fancy-button'},
		width = 200,
		height = 80,
		opacity = 0,
	},
	gui.Style{
		classes = {'fancy-button-bg'},
		width = "100%",
		height = "100%",
		bgcolor = 'white',
		bgimage = 'panels/ButtonBackground.png',
		bgslice = 14,
		border = 8,
	},
	gui.Style{
		classes = {'fancy-button-fg'},
		width = "100%-10",
		height = "100%-10",
		halign = "center",
		valign = "center",
		bgcolor = '#ff463d',
		bgimage = 'panels/Button_RL_Foreground.png',
	},
	gui.Style{
		classes = {'fancy-button-fg', 'parent:hover'},
		brightness = 1.6,
		transitionTime = 0.2,
	},
	gui.Style{
		classes = {'fancy-button-fg', 'parent:press'},
		brightness = 0.8,
		width = "100%-12",
		height = "100%-12",
		transitionTime = 0.1,
	},
	gui.Style{
		classes = {'fancy-button-fg-overlay'},
		width = '100%',
		height = '100%',
		bgcolor = 'white',
		opacity = 0.15,
	},
	gui.Style{
		classes = {'fancy-button-label'},
		width = 'auto',
		height = 'auto',
		fontSize = 48,
		fontFace = 'SellYourSoul',
		color = '#ffedcf',
		halign = 'center',
		valign = 'center',
	},
	gui.Style{
		classes = {'fancy-button-label', 'parent:hover'},
		transitionTime = 0.1,
		brightness = 1.4,
	},
	gui.Style{
		classes = {'fancy-button-label', 'parent:press'},
		transitionTime = 0.1,
		brightness = 0.8,
	},
}

local throttleFancyDeprecated = 0
--- A fancy looking button
--- @param options PanelArgs
--- @return Panel
function gui.FancyButton(options)
	if false and devmode() and dmhub.Time() - throttleFancyDeprecated >= 60 then
		throttleFancyDeprecated = dmhub.Time()
		local caller = debug.getinfo(2, "Sl")
		local location = "unknown location"
		if caller ~= nil then
			location = string.format("%s:%d", caller.short_src, caller.currentline)
		end
		SendTitledChatMessage(string.format("gui.FancyButton() - use gui.Button() instead. See theming guide. Called from %s", location), "deprecated", "#cc6666")
	end

	options = DeepCopy(options or {})

	local text = options.text or ''
	options.text = nil
	
	local fontSize = options.fontSize
	options.fontSize = nil

	local panel = {
		classes = {'fancy-button'},
		styles = prettyButtonStyles,
		bgimage = 'panels/square.png',

		gui.Panel{
			classes = {'fancy-button-bg'},
			interactable = false,
		},

		gui.Panel{
			classes = {'fancy-button-fg'},
			interactable = false,
			gui.Panel{
				classes = {'fancy-button-fg-overlay'},
				interactable = false,
				bgimage = 'panels/Button_RL_Overlay1.png',
			},
			gui.Panel{
				classes = {'fancy-button-fg-overlay'},
				interactable = false,
				bgimage = 'panels/Button_RL_Overlay2.png',
			},
		},

		gui.Label{
			classes = {'fancy-button-label'},
			interactable = false,
			text = text,
			fontSize = fontSize,

		},


	}

	for k,v in pairs(options) do
		panel[k] = v
	end

	return gui.Panel(panel)
end

local PrettyButtonBackgroundStyles = {
	gui.Style{
		width = "100%-12",
		height = "100%-12",
		halign = 'center',
		valign = 'center',
	},
	gui.Style{
		selectors = 'hover',
		brightness = 1.5,
		transitionTime = 0.1,
	},
	gui.Style{
		selectors = 'press',
		brightness = 2,
	},

	gui.Style{
		selectors = 'disabled',
		brightness = 0.5,
	},

}

--- @class PrettyButtonArgs:ButtonArgs
--- @field classes? string|string[] A single class name is accepted too.

local throttlePBDeprecated = 0
--- A pretty looking button
--- @param args PrettyButtonArgs
--- @return Label|Panel
function gui.PrettyButton(args)
	if false and devmode() and dmhub.Time() - throttlePBDeprecated >= 60 then
		throttlePBDeprecated = dmhub.Time()
		local caller = debug.getinfo(2, "Sl")
		local location = "unknown location"
		if caller ~= nil then
			location = string.format("%s:%d", caller.short_src, caller.currentline)
		end
		SendTitledChatMessage(string.format("gui.PrettyButton() - use gui.Button() instead. See theming guide. Called from %s", location), "deprecated", "#cc6666")
	end
	local classes = args.classes or {}
	if type(classes) == "string" then
		classes = {classes}
	end
	classes[#classes+1] = "prettyButton"
	args.classes = classes
	return gui.Button(args)
end

-- diamond

--- @class DiamondArgs:PanelArgs
--- @field editable? boolean Defaults to true. False stops clicks from toggling the diamond.
--- @field fillColor? ColorArg|NamedColor Color of the inner fill when the diamond is on.

--- A diamond shaped panel
--- @param options DiamondArgs
--- @return Panel
function gui.Diamond(options)

	local editable = options.editable
	if editable == nil then
		editable = true
	end

	options.editable = nil

	local fill = 
		gui.Panel{
			classes = {cond(options.value, "on")},
			width = 20,
			height = 20,
			halign = "center",
			valign = "center",
			bgimage = "panels/square.png",

			styles = {
				{
					bgcolor = "clear",
				},
				{
					selectors = {"on"},
					transitionTime = 0.15,
					bgcolor = options.fillColor or Styles.textColor,
				},
			},
		}
				
	options.fillColor = nil
	options.value = nil
				
	
	local defaults = {
		
		width = 30,
		height = 30,
		halign = "left",
		bgimage = "panels/square.png",
		bgcolor = Styles.backgroundColor,
		border = 3,
		borderColor = Styles.textColor,
		tmargin = 20,
		rotate = 45,
		
		click = function(self)
			if not editable then
				return
			end
			if fill:HasClass("on") then
				fill:SetClass("on", false)
			else
				fill:SetClass("on", true)
			end

			self:FireEvent("change")
	
		end,
		
		fill,
	}
	
	--override defaults for diamond with new style options
	for name, value in pairs (options) do
		
		defaults[name] = value
	
	end


	defaults.GetValue = function(element, val)
		return fill:HasClass("on")
	end

	defaults.SetValue = function(element, val, firechange)

		if fill:HasClass("on") ~= val then
			fill:SetClass("on", val)
			if firechange ~= false then
				element:FireEvent('change')
			end
		end
	end
		
	return gui.Panel(defaults)
		
end

--- @class CheckBoxArgs:PanelArgs
--- @field text string
--- @field customPanel nil|Panel
--- @field placement nil|"left"|"right"
--- @field colon? boolean A right-placed box reads "Label: [x]"; false drops the colon.
--- @field value? boolean Whether the checkbox is checked or not. Defaults to false.
--- @field tooltip? string|LabelArgs Text (or label args) shown when the pointer lingers, built with gui.Tooltip.

--- A check box.
--- @param args CheckBoxArgs
--- @return Panel
function gui.Check(args)

	local customPanel = args.customPanel
	args.customPanel = nil

	local placement = args.placement or "left"
	args.placement = nil

	local fontSize = args.fontSize
	args.fontSize = nil

    local tooltip = args.tooltip
    args.tooltip = nil

	--a right-placed box reads as "Label: [x]"; pass colon = false to drop the colon.
	local colon = cond(placement == "right" and args.colon ~= false, ":", "")
	args.colon = nil
	
	local options = DeepCopy(args)
	local checked = options.value or false
	options.value = nil

	local checkMark = gui.Panel{
		classes = {'checkMark'},
		hmargin = 0,
		vmargin = 0,
        floating = true,
	}

	options.GetValue = function(element)
		return checked
	end

	--Programmatic assignment (element.value = x) must NOT fire change: refresh
	--handlers sync controls from the model, and echoing change back mutates the
	--model (see the ShopAdmin dicePreview wipe). Only an explicit
	--SetValue(val, true) -- or real user interaction via press below -- fires.
	options.SetValue = function(element, val, firechange)
		checkMark:SetClass('hidden', not val)

		if checked ~= val then
			checked = val
			if firechange == true then
				element:FireEvent('change')
			end
		end
	end

	checkMark:SetClass('hidden', not checked)

	local checkPanel = gui.Panel{
		classes = {'checkBackground'},

		children = {
			checkMark
		},
	}

	local text = options.text
	options.text = nil

	local label = gui.Label{
		classes = {'checkboxLabel', cond(placement == "right", "rightAlign")},
		text = text .. colon,
		fontSize = fontSize,
	}

	local resultPanel

	local classes = options.classes or {}
	if type(classes) == "string" then
		--allow options.classes to be passed in as a string.
		classes = {classes}
	end
	classes[#classes+1] = 'checkbox'
	options.classes = classes

	if placement == "left" then
		options.children = {checkPanel, customPanel, label}
	else
		options.children = {label, customPanel, checkPanel}
	end

	options.events = options.events or {}
	options.events.press = function(element)
		if resultPanel:HasClass("disabled") then
			return
		end
		--Value assignment is silent; a user click is the one place change fires.
		element.value = not checked
		element:FireEvent('change')
	end

	options.events.keybind = function(element, key)
		options.events.press(element)
	end

    if tooltip ~= nil then
        options.events.linger = gui.Tooltip(tooltip)
    end

	options.data = options.data or {}
	options.data.GetText = function()
		return text
	end
	options.data.SetText = function(t)
		text = t
		label.text = text .. colon
	end

	-- TODO: THEME_PATCH
	if ThemeEngine.ForceSafety() then
		if options.styles == nil then options.styles = {} end
		options.styles = ThemeEngine.MergeStyles(options.styles)
	end
	resultPanel = gui.Panel(options)
	return resultPanel
end

local PercentSliderStyles = {
	gui.Style{
		classes = {"percentSlider"},
		borderWidth = 1,
		borderColor = Styles.textColor,
		cornerRadius = 2,
		bgimage = "panels/square.png",
		bgcolor = "black",
		height = 14,
		flow = "none",
	},
	gui.Style{
		classes = {"percentSliderLabel"},
		color = Styles.textColor,
		bold = true,
		fontSize = 10,
		halign = "left",
		valign = "center",
		width = 40,
		textAlignment = "center",
		height = "auto",
	},
	gui.Style{
		classes = {"percentSliderLabel", "fill"},
		color = "black",
	},
	gui.Style{
		classes = {"percentFill"},
		bgcolor = Styles.textColor,
		height = "100%",
		width = "0%",
		halign = "left",
		cornerRadius = 2,
	},
}

--- A percentage slider.
--- @param args PanelArgs
--- @return Panel
function gui.PercentSlider(args)
	local resultPanel

	local value = args.value or 0
	args.value = nil

	local width = args.width or 80
	args.width = width

	local label = gui.Label{
		classes = {"percentSliderLabel"},
		text = "100%",
		x = (width-40)/2,
		refreshValue = function(element)
			element.text = string.format("%d%%", round(value*100))
		end,
	}

	local fillLabel = gui.Label{
		classes = {"percentSliderLabel", "fill"},
		text = "100%",
		x = (width-40)/2,
		refreshValue = function(element)
			element.text = string.format("%d%%", round(value*100))
		end,
	}

	local fill = gui.Panel{
		id = "clipFill",
		classes = {"percentFill"},
		bgimage = "panels/square.png",
		clip = true,
		clipHidden = false,
		fillLabel,
		refreshValue = function(element)
			element.selfStyle.width = string.format("%d%%", round(value*100))
		end,
	}

	local params = {
		debugLogging = true,

		classes = {"percentSlider"},
		styles = PercentSliderStyles,
		swallowPress = true,
		label,
		fill,

		draggable = true,
		dragMove = false,

		click = function(element)
		end,

		press = function(element)
			local x = element.mousePoint.x
			element.value = clamp(x, 0, 1)
			element:FireEvent("confirm")
		end,

		dragging = function(element)
			local x = element.mousePoint.x
			element.value = clamp(x, 0, 1)
			element:FireEvent("preview")
		end,

		drag = function(element)
			element:FireEvent("confirm")
		end,

		GetValue = function(element)
			return value
		end,

		SetValue = function(element, val, fireEvent)
			value = val or 0
			resultPanel:FireEventTree("refreshValue")
            if fireEvent then
			    element:FireEvent("change")
            end
		end,
	}

	for k,a in pairs(args) do
		params[k] = a
	end

	resultPanel = gui.Panel(params)

	resultPanel:FireEventTree("refreshValue")

	return resultPanel
end

--- @class SliderArgs:PanelArgs
--- @field handleSize nil|number|string Can be an absolute number or a percent.
--- @field notchHeight nil|number
--- @field notchColor nil|string|Color
--- @field fillColor nil|string|Color
--- @field notchAlign nil|string

--- Slider. Fires 'change' whenever the user changes the value and 'confirm' when a change is completed
--- through editing (through dragging and finishing the drag or through editing the label).
--- Programmatic assignment (element.value = x) does NOT fire change; it repositions the
--- handle/label silently. Use data.setValue(x) to change the value AND fire change.
--- also fires 'preview' specifically when dragging, and guaranteed to have a 'confirm' once dragging finishes.
--- @param args SliderArgs
--- @return Panel
function gui.Slider(args)

	local handleItem
	local sliderFill

	local handleSize = args.handleSize or "100%"
	args.handleSize = nil

	local notchHeight = args.notchHeight or 2
	args.notchHeight = nil

	local notchColor = args.notchColor
	args.notchColor = nil

	local fillColor = args.fillColor or '#880000'
	args.fillColor = nil

	local notchAlign = args.notchAlign or 'center'
	args.notchAlign = nil

	local options = DeepCopy(args)

	local unclamped = options.unclamped or false
	options.unclamped = nil

	local clampfn = clamp
	if unclamped then
		clampfn = function(value)
			return value
		end
	end

	options.className = 'slider'

	local formatFunction = options.formatFunction or nil
	options.formatFunction = nil

	local deformatFunction = options.deformatFunction or nil
	options.deformatFunction = nil

	local wrap = options.wrap
	options.wrap = nil

	local roundValues = options.round or false
	options.round = nil

	local minValue = options.minValue
	options.minValue = nil
	minValue = tonum(minValue)

	local maxValue = options.maxValue
	options.maxValue = nil
	maxValue = tonum(maxValue, 1)

	local value = options.value
	options.value = nil
	if value == nil then
		value = minValue
	end

	value = clampfn(value, minValue, maxValue)

	maxValue = max(value, maxValue)
	minValue = min(value, minValue)

	local NormalizedValue = function()
		return (value - minValue) / (maxValue - minValue)
	end

	-- sliderWidth is now a fallback used only before the slider has rendered
	-- (renderedWidth is 0 until then) and as the default outer width when the
	-- caller didn't supply one. Once the track has a real renderedWidth, every
	-- piece of pixel math reads it dynamically so the slider tracks parent
	-- layout changes.
	local sliderWidth = options.sliderWidth or 100
	options.sliderWidth = nil

	local labelWidth = options.labelWidth
	options.labelWidth = nil

	local labelFormat = options.labelFormat
	options.labelFormat = nil

	-- Forward-declared so the trackWidth helper closes over it before sliderPanel
	-- is actually constructed below.
	local sliderPanel

	-- Returns the current pixel width of the track. Reads sliderPanel.renderedWidth
	-- when available; falls back to the legacy sliderWidth argument during the
	-- brief window before the first render completes.
	local function trackWidth()
		if sliderPanel ~= nil and sliderPanel.valid and sliderPanel.renderedWidth ~= nil and sliderPanel.renderedWidth > 0 then
			return sliderPanel.renderedWidth
		end
		return sliderWidth
	end

	options.events = options.events or {}

	options.events.hover = function(element)
		handleItem.bgimage = 'panels/slider-active.png'
	end

	options.events.dehover = function(element)
		handleItem.bgimage = 'panels/slider-inactive.png'
	end

	options.flow = 'horizontal'

	-- Outer width comes from the caller. They can set it top-level
	-- (`width = X` on the slider call), via `style = { width = X }`, or via
	-- a `styles = { { width = X } }` cascade rule. The slider does not set a
	-- default width here -- that would be selfStyle and would override any
	-- cascade rule the caller supplied. The inner track (sliderPanel) below
	-- uses "100%-(labelWidth+4)" so it fills whatever mainPanel ends up being.

	local mainPanel

	if options.doubleclick == nil then
		local defaultValue = options.defaultValue
		if defaultValue == nil then
			defaultValue = value
		end

		options.doubleclick = function(element)
			if defaultValue ~= nil then
				--Reset-to-default is a user action, so it fires change.
				mainPanel.data.setValue(defaultValue)
			end
		end
	end

	options.defaultValue = nil



	mainPanel = gui.Panel(options)

	mainPanel.data.getValue = function() return value end
	mainPanel.data.setValue = function(val, fireevent)
		if roundValues then
			val = round(val)
		end

		local newValue = clampfn(val, minValue, maxValue)

		if newValue ~= value then
			value = newValue

			--if unclamped then we reconsider min/max.
			maxValue = max(value, maxValue)
			minValue = min(value, minValue)

			if fireevent ~= false then
				mainPanel:FireEventTree('updateValue')
				mainPanel:FireEvent('change')
			end
		else
			if fireevent ~= false then
				mainPanel:FireEventTree('updateValue')
			end
		end
	end
	mainPanel.data.setValueNoEvent = function(val)
		if roundValues then
			val = round(val)
		end

		local newValue = clampfn(val, minValue, maxValue)
		if value == newValue then
			return
		end

		value = newValue

		--if unclamped then we reconsider min/max.
		maxValue = max(value, maxValue)
		minValue = min(value, minValue)

		mainPanel:FireEventTree('updateValue')
	end
	mainPanel.data.setNormalizedValue = function(val)
		mainPanel.data.setValue(minValue + (maxValue-minValue)*val)
	end

	mainPanel.GetValue = mainPanel.data.getValue
	--Programmatic assignment (element.value = x) arrives here with fireevent nil
	--and must NOT fire change (only reposition the handle/label); an explicit
	--SetValue(val, true) or user interaction (drag/click/label edit/doubleclick,
	--which call data.setValue directly) fires change.
	mainPanel.SetValue = function(element, val, fireevent)
		if fireevent == true then
			mainPanel.data.setValue(val)
		else
			mainPanel.data.setValueNoEvent(val)
		end
	end

	handleItem = gui.Panel{
		height = handleSize,
		width = "100% height",

		gui.Panel{
			classes = {"sliderHandleBorder"},
			rotate = 45,
			pivot = {0.5,0.5},

		},

		gui.Panel{
			classes = {"sliderHandleInner"},
			rotate = 45,
			pivot = {0.5,0.5},
		},

		margin = 0,
		pad = 0,
		halign = 'center',
		valign = 'center',
	}


	local handley = cond(notchAlign == "top", 4, 0)
	-- Tracks the last track width we saw so the think tick can detect resize
	-- and refresh dragBounds + re-fire updateValue (to reposition handle/fill).
	local lastTrackWidth = 0
	local handle = gui.Panel({
		id = 'slider-handle',
		draggable = true,
		dragBounds = { x1 = 0, y1 = handley, x2 = sliderWidth, y2 = handley },
		dragxwrap = wrap,

		style = {
			y = -handley,
			width = 1,
			height = "100%",
			valign = notchAlign,
			halign = 'left',
			flow = 'none',
		},

		children = {
			handleItem,
		},

		thinkTime = 0.1,

		events = {
			setwrap = function(element, val)
				wrap = val
				element.dragxwrap = val
			end,

			-- Track parent resize. When the track's renderedWidth changes
			-- (most importantly: 0 -> N on first render, or parent column
			-- resize), refresh dragBounds so the handle's drag travel matches
			-- the new track, and re-fire updateValue so the handle x and fill
			-- width snap to the new pixel positions.
			think = function(element)
				local w = trackWidth()
				if w ~= lastTrackWidth and w > 0 then
					lastTrackWidth = w
					element.dragBounds = core.Vector4(0, handley, w, handley)
					mainPanel:FireEventTree('updateValue')
				end
			end,

			drag = function(element)
				--mainPanel.data.setNormalizedValue(clamp(element.xdrag / trackWidth(), 0, 1))
				mainPanel.data.setNormalizedValue(NormalizedValue())
				mainPanel:FireEvent('confirm')
			end,
			dragging = function(element)
				mainPanel.data.setNormalizedValue(clamp(element.xdrag / trackWidth(), 0, 1))
				mainPanel:FireEvent('preview')
			end,
			updateValue = function(element)
				if element.dragging == false then
					element.x = trackWidth() * NormalizedValue()
				end
			end
		},
	})

	mainPanel.data.handle = handleItem

	sliderFill = gui.Panel{
		classes = {"sliderFill"},
		id = 'slider-fill',
		selfStyle = {
			width = 1,
			valign = notchAlign,
		},
		events = {
			updateValue = function(element)
				element.selfStyle.width = math.floor(trackWidth() * NormalizedValue())
			end,
		},
	}

	-- Inner track is responsive. If there's a value label to its right, carve
	-- out room for it (labelWidth + 2px hmargin on each side = labelWidth+4).
	local sliderTrackWidth = labelWidth and ("100%-" .. (labelWidth + 4)) or "100%"

	sliderPanel = gui.Panel({
		id = 'slider-panel',
		-- A new track width (first layout, a resize) moves the handle and fill
		-- before the frame is drawn; the handle's think is the fallback.
		rendered = function(element)
			gui.AfterLayout(function()
				if handle.valid then
					handle:FireEvent("think")
				end
			end)
		end,
		style = {
			cornerRadius = 0,
			width = sliderTrackWidth,
			height = '100%',
			halign = 'left',
			pad = 0,
			margin = 0,
			hmargin = 0,
			vmargin = 0,
			flow = 'none',
		},
		children = {
			--the slider notch.
			gui.Panel{
				classes = {"sliderNotch"},
				id = 'slider-notch',
				style = {
					height = notchHeight,
					bgcolor = notchColor,
					valign = notchAlign,
				}
			},

			sliderFill,

			--clickable area.
			gui.Panel{
				id = 'slider-click-area',
				bgimage = 'panels/square.png',
				styles = {
					{
						width = '100%',
						height = '100%',
						opacity = 0,
						bgcolor = 'white',
					},

				},

				events = {
					press = function(element)
						mainPanel.data.setNormalizedValue(element.mousePoint.x)
						mainPanel:FireEvent('confirm')
					end
				},
			},
			handle,
		}
	})

	local formatStr = nil
	if labelFormat == 'percent' or labelFormat == 'rawpercent' then
		formatStr = '{0}%'
	end

	local labelPanel = nil
	if labelWidth then
		labelPanel = gui.Label({
			id = 'slider-label',
			text = 'LAB',
			classes = {"sliderLabel"},
			editable = true,
			format = formatStr,
            textWrap = false,
			style = {
				halign = 'right',
				valign = 'center',
				width = labelWidth,
				height = "auto",
				textAlignment = 'center',
				hmargin = 2,
			},

			events = {
				updateValue = function(element)
					if formatFunction ~= nil then
						element.text = formatFunction(value)
					elseif labelFormat == 'percent' then
						element.text = string.format('%d', round(NormalizedValue()*100))
					elseif labelFormat == 'rawpercent' then
						element.text = string.format('%d', round(value*100))
					elseif labelFormat ~= nil then
						local val = value
						if string.find(labelFormat, "%%d") then
							val = round(val)
						end

						element.text = string.format(labelFormat, val)
					else
						element.text = string.format('%.2f', value)
					end
				end,
				change = function(element)
					local num = tonumber(element.text)
					if num == nil then
						mainPanel.data.setValue(mainPanel.data.getValue())
					else
						if deformatFunction ~= nil then
							mainPanel.data.setValue(deformatFunction(num))
						elseif labelFormat == 'percent' then
							num = num/100
							mainPanel.data.setNormalizedValue(num)
						elseif labelFormat == 'rawpercent' then
							num = num/100
							mainPanel.data.setValue(num)
						else
							mainPanel.data.setValue(num)
						end

						mainPanel:FireEvent('confirm')
					end
				end
			},
		})
	end

	mainPanel.children = {
		sliderPanel,
		labelPanel,
	}

	mainPanel:FireEventTree('updateValue')

	return mainPanel
end

--- @class ColorPickerArgs:PanelArgs
--- @field hasAlpha nil|boolean @Default=true Whether the picker has a bar for alpha.
--- @field hdrRange nil|boolean @Default=1 Set to above 1 to allow this color to include colors brighter than 100%.
--- @field value nil|Color|string The color value selected in the picker.
--- @field keybind nil|string|(fun(panel:ColorPicker, bind:string, ...:any):nil)
--- @field monitor nil|string|(fun(panel:ColorPicker, ...:any):nil)
--- @field closePopup nil|string|(fun(panel:ColorPicker, ...:any):nil)
--- @field delete nil|string|(fun(panel:ColorPicker, ...:any):nil)
--- @field change nil|string|(fun(panel:ColorPicker, ...:any):nil)
--- @field click nil|string|(fun(panel:ColorPicker, ...:any):nil)
--- @field rightClick nil|string|(fun(panel:ColorPicker, ...:any):nil)
--- @field rendered nil|string|(fun(panel:ColorPicker, width:number,height:number, ...:any):nil)
--- @field enable nil|string|(fun(panel:ColorPicker, ...:any):nil)
--- @field disable nil|string|(fun(panel:ColorPicker, ...:any):nil)
--- @field create nil|string|(fun(panel:ColorPicker, ...:any):nil)
--- @field think nil|string|(fun(panel:ColorPicker, ...:any):nil)
--- @field escape nil|string|(fun(panel:ColorPicker, ...:any):nil)
--- @field refreshGame nil|string|(fun(panel:ColorPicker, ...:any):nil)
--- @field imageLoaded nil|string|(fun(panel:ColorPicker, ...:any):nil)

--- @class ColorPicker:Panel
--- @field value string|Color The color value picked by the color picker.

--- Create a color picker.
--- @param args ColorPickerArgs
--- @return ColorPicker
function gui.ColorPicker(args)
	local options = DeepCopy(args)

	local hasAlpha = options.hasAlpha
	if hasAlpha == nil then
		hasAlpha = true
	end

	local hdrRange = options.hdrRange or 1

	options.hasAlpha = nil
	options.hdrRange = nil

	local popupAlignment = options.popupAlignment or 'right'
	options.popupAlignment = nil

	local color = core.Color(options.value)
	options.value = nil

	if options.data == nil then
		options.data = {}
	end

	---@type ColorPicker
	local mainPanel = nil

	options.data.getColor = function()
		return color
	end

	options.data.setColor = function(val, fireevent)
		if type(val) == "string" then
			val = core.Color(val)
		end
		color = val
		if fireevent ~= false then
			mainPanel:FireEvent('valueChanged')
		end
	end

	if options.events == nil then
		options.events = {}
	end

	local CreateChannelSlider = function(channelName, channel)
		

		local slider = 
				gui.Slider({
					bgimage = 'panels/square.png',
					value = color[channel],
					minValue = 0,
					maxValue = 1,
					labelFormat = 'percent',
					sliderWidth = 400,
					labelWidth = 40,

					style = {
						bgcolor = 'white',
						borderWidth = 0,
						fontSize = '30%',
						height = 24,
						width = 460,
						halign = 'left',
					},

					data = {
					},

					events = {
						create = function(element)
							element:FireEvent('valueChanged')

							local stops = {}

							local col = nil
							
							if channel == 'hue' then
								col = core.Color('red')
							else
								col = core.Color('white')
							end

							col[channel] = 0
							stops[#stops+1] = { position = 0, color = DeepCopy(col) }
							
							if channel == 'hue' then
								local a = 0.1
								while a <= 0.9 do
									col[channel] = a
									stops[#stops+1] = { position = a, color = DeepCopy(col) }
									a = a + 0.1
								end
							end

							col[channel] = 1
							stops[#stops+1] = { position = 0.99, color = DeepCopy(col) }

							col['alpha'] = 0
							stops[#stops+1] = { position = 1, color = DeepCopy(col) }


							element.selfStyle.gradient = {
								point_a = {x = 0, y = 0},
								point_b = {x = 4.0/4.6, y = 0},
								stops = stops
							}

						end,
						change = function(element)
							color[channel] = element.data.getValue()
							options.data.setColor(color)
						end,
						valueChanged = function(element)

							element.data.setValueNoEvent(color[channel])
							if channel == 'hue' then
								element.data.handle.selfStyle.bgcolor = color:Modify{a = 1}
							end
							element.data.handle.selfStyle.height = '100%'
							element.data.handle.selfStyle.width = '100% height'
							element.data.handle.selfStyle.cornerRadius = '50% height'
						end,
					},

				})

		return gui.Panel({
			style = {
				halign = 'left',
				flow = 'horizontal',
				height = 24,
				width = 'auto',
			},

			children = {
				gui.Label{
					text =  channelName .. ':',
					classes = {"channelLabel"},
				},

				slider,
			},
		})
	end

	local CreateGradientPanel = function()
		local w = 512
		local h = 196
		return gui.Panel{
			bgimage = 'panels/square.png',
			selfStyle = {
				bgcolor = "white",
				gradient = {
					point_a = {x = 0, y = 0},
					point_b = {x = 1, y = 0},
					stops = {
						{position = 0, color = core.Color{r = 1*hdrRange, g = 1*hdrRange, b = 1*hdrRange, a = 1}},
						{position = 1, color = core.Color{r = 1, g = 0, b = 0, a = 1}},
					}
				}
			},
			styles = {
				borderWidth = 0,
				valign = 'top',
				width = w,
				height = h,
				flow = 'none',
			},

			events = {
				create = function(element)
					element:FireEvent('valueChanged')
				end,
				valueChanged = function(element)
					local saturatedColor = DeepCopy(color)
					saturatedColor.a = 1
					saturatedColor.saturation = 1
					saturatedColor.value = 1
					local desaturatedColor = DeepCopy(saturatedColor)
					desaturatedColor.saturation = 0
					element.selfStyle.gradient = {
						point_a = {x = 0, y = 0},
						point_b = {x = 1, y = 0},
						stops = {
							{position = 0, color = desaturatedColor},
							{position = 1, color = saturatedColor},
						}
					}
				end,

				click = function(element)
					color.saturation = element.mousePoint.x
					color.value = LinearTosRGB(element.mousePoint.y*hdrRange)
					options.data.setColor(color)
				end
			},

			children = {
				gui.Panel{
					bgimage = 'panels/square.png',
					interactable = false,
					selfStyle = {
						bgcolor = "white",
						gradient = {
							point_a = {x = 0, y = 0},
							point_b = {x = 0, y = 1},
							stops = {
								{position = 0, color = core.Color{r = 0, g = 0, b = 0, a = 1}},
								{position = 0.1, color = core.Color{r = 0, g = 0, b = 0, a = LinearTosRGB(0.9)}},
								{position = 0.2, color = core.Color{r = 0, g = 0, b = 0, a = LinearTosRGB(0.8)}},
								{position = 0.3, color = core.Color{r = 0, g = 0, b = 0, a = LinearTosRGB(0.7)}},
								{position = 0.4, color = core.Color{r = 0, g = 0, b = 0, a = LinearTosRGB(0.6)}},
								{position = 0.5, color = core.Color{r = 0, g = 0, b = 0, a = LinearTosRGB(0.5)}},
								{position = 0.6, color = core.Color{r = 0, g = 0, b = 0, a = LinearTosRGB(0.4)}},
								{position = 0.7, color = core.Color{r = 0, g = 0, b = 0, a = LinearTosRGB(0.3)}},
								{position = 0.8, color = core.Color{r = 0, g = 0, b = 0, a = LinearTosRGB(0.2)}},
								{position = 0.9, color = core.Color{r = 0, g = 0, b = 0, a = LinearTosRGB(0.1)}},
								{position = 1, color = core.Color{r = 0, g = 0, b = 0, a = 0}},
							}
						},
					},

					styles = {
						width = '100%',
						height = '100%',
					},
				},

				--the main handle we can drag around.
				gui.Panel{
					bgimage = 'panels/square.png',
					draggable = true,
					dragBounds = { x1 = -w*0.5, y1 = -h*0.5, x2 = w*0.5, y2 = h*0.5 },

					events = {
						create = function(element)
							element:FireEvent('valueChanged')
						end,
						drag = function(element)
							color.saturation = (element.xdrag + w*0.5)/w
												color.value = LinearTosRGB(element.mousePoint.y*hdrRange)

							color.value = LinearTosRGB(hdrRange*(-element.ydrag + h*0.5)/h)
							options.data.setColor(color)
						end,
						dragging = function(element)
							color.saturation = (element.xdrag + w*0.5)/w
							color.value = LinearTosRGB(hdrRange*(-element.ydrag + h*0.5)/h)
							options.data.setColor(color)
						end,
						valueChanged = function(element)
							element.selfStyle.bgcolor = color:Modify{a = 1}
							if element.dragging == false then
								element.x = -w*0.5 + color.saturation*w
								element.y = h*0.5 - (sRGBToLinear(color.value)/hdrRange)*h
							end
						end
					},

					selfStyle = {},

					styles = {
						{
							width = 24,
							height = 24,
							cornerRadius = 12,
							borderWidth = 2,
							borderColor = 'black',
							valign = 'center',
							halign = 'center',
						},
						{
							selectors = 'hover',
							borderColor = 'white',
						},
					}
				}
			}
		}
	end

	local startPopupColor = nil

	options.events.click = function(element)
		if element.popup ~= nil then
			element.popup = nil
			return
		end

		local alphaSlider = nil
		if hasAlpha then
			alphaSlider = CreateChannelSlider('Opacity', 'alpha')
		end

		local hexInput = gui.Input{
			width = 128,
			height = 20,
			fontSize = 14,
			halign = "left",
			text = color.tostring,
			change = function(element)
				color.tostring = element.text
				options.data.setColor(color)
			end,
			valueChanged = function(element)
				element.text = color.tostring
			end,
		}

		local hexPanel = gui.Panel{
			flow = "horizontal",
			halign = "left",
			height = 24,
			gui.Label{
				text =  "Hex:",
				classes = {"channelLabel"},
			},

			hexInput,
		}



		startPopupColor = color.tostring

		element.popupPositioning = 'panel' --signal that we want the popup positioned relative to the panel, not the mouse.
		element.popup = gui.Panel({
			id = 'color-picker-popup',
			bgimage = 'panels/square.png',
			captureEscape = true,
			styles = {
				Styles.Default,
				{
					halign = popupAlignment,
					valign = 'center',
					width = 512,
					height = 280,
					bgcolor = 'grey',
					borderWidth = 2,
					borderColor = 'black',
					flow = 'vertical',
				},
				{
					selectors = {"channelLabel"},
					fontSize = '35%',
					width = '10%',
					halign = 'left',
					valign = 'center',
					textAlignment = 'right',
					hmargin = 4,
				},
			},

			children = {
				CreateGradientPanel(),
				--CreateChannelSlider('Red'),
				--CreateChannelSlider('Green'),
				--CreateChannelSlider('Blue'),
				CreateChannelSlider('Hue', 'hue'),
				alphaSlider,
				hexPanel,
				--CreateChannelSlider('Saturation'),
				--CreateChannelSlider('Value'),
			},

			events = {
				escape = function(popup)
					element.popup = nil
				end
			},
		})
	end

	options.events.valueChanged = function(element)
		mainPanel.selfStyle.bgcolor = color
		if element.popup ~= nil then
			mainPanel:FireEvent('change')
			element.popup:FireEventTree('valueChanged')
		end
	end

	options.events.closePopup = function(element)
		if color.tostring ~= startPopupColor then
			element:FireEvent('confirm')
		end
	end

	if options.bgimage == nil then
		options.bgimage = 'panels/square.png'
	end

	local styles = {
		{
			width = '100%',
			height = '100%',
		}
	}

	if options.styles ~= nil then
		for i,s in ipairs(options.styles) do
			styles[#styles+1] = s
		end
	end

	options.styles = styles

	options.classes = options.classes or {}
	options.classes[#options.classes + 1] = "colorPicker"

	if options.selfStyle == nil then
		options.selfStyle = {}
	end

	--the GetValue/SetValue installed below make this panel a ColorPicker.
	mainPanel = gui.Panel(options) --[[@as ColorPicker]]

	mainPanel.selfStyle.bgcolor = color

	mainPanel.GetValue = function(element)
		return options.data.getColor()
	end

	mainPanel.SetValue = function(element, col, fireevent)
		options.data.setColor(col, fireevent)
	end

	return mainPanel
end

local triangleStyles = {

	gui.Style{
		bgcolor = 'white',
		width = 8,
		height = 8,
		halign = 'left',
		margin = 5,
		rotate = 90,
		valign = "center",
	},
	gui.Style{
		selectors = {'hover'},
		transitionTime = 0.1,
		bgcolor = 'yellow',
	},
	gui.Style{
		selectors = {'expanded'},
		transitionTime = 0.2,
		rotate = 0,
	},
}

gui.TriangleStyles = triangleStyles

--- @class TreeNodeArgs:PanelArgs
--- @field text? string
--- @field panelHeight nil|number
--- @field contentPanel Panel
--- @field editable nil|boolean
--- @field characterLimit nil|integer
--- @field collapsedClass nil|string (Default="collapsed") set to make this use a different class to indicate collapsed.
--- @field headerExtraClasses nil|string[] extra CSS classes to add to the header panel
--- @field change nil|fun(element: Panel, text: string) fired with the new header text after an edit (editable nodes)

--- Create a node in a tree. When collapsed, its contentPanel will be hidden.
--- @param args TreeNodeArgs
--- @return Panel
function gui.TreeNode(args)

	local options = DeepCopy(args)

	local text = options.text
	options.text = nil

	local panelHeight = options.panelHeight or 30
	options.panelHeight = nil

	---@type Panel
	local contentPanel = options.contentPanel
	options.contentPanel = nil

	local editable = options.editable
	options.editable = nil

	local characterLimit = options.characterLimit or 32
	options.characterLimit = nil

	local dragTarget = options.dragTarget
	options.dragTarget = nil

	local collapsedClass = options.collapsedClass or "collapsed"
	options.collapsedClass = nil

	local headerExtraClasses = options.headerExtraClasses or {}
	options.headerExtraClasses = nil

	if contentPanel == nil then
		dmhub.Error('gui.TreeNode must have a contentPanel')
	end
	--contentPanel is a required arg; the check above only reports a caller bug.
	---@cast contentPanel Panel

	local isCollapsed = not options.expanded
	options.expanded = nil

	local refreshCollapsed = function()
		contentPanel:SetClass(collapsedClass, isCollapsed)
		if not isCollapsed then
			contentPanel:FireEvent('expand')
		end
	end

	refreshCollapsed()

	---@type Panel
	local resultPanel = nil

	local triangle = gui.Panel({
				id = 'Triangle',
				bgimage = 'panels/triangle.png',
				classes = {"triangle", cond(not isCollapsed, "expanded")},
				styles = triangleStyles,


				events = {
					click = function(element)
						element:FireEvent("toggle")
					end,
					create = function(element)
						element:SetClass('expanded', not isCollapsed)
					end,
					toggle = function(element)
						isCollapsed = not isCollapsed
						element:SetClass('expanded', not isCollapsed)
						refreshCollapsed()

						if not isCollapsed then
							resultPanel:FireEvent('expand')
						end
					end,
				},
			})

	local headerClasses = {"folder"}
	for _, cls in ipairs(headerExtraClasses) do
		headerClasses[#headerClasses+1] = cls
	end

    local headerClick = nil
    if options.click == nil and options.press == nil then
        headerClick = function(element)
            triangle:FireEvent("toggle")
        end
    end

	local headerPanel = gui.Panel({

		classes = headerClasses,
		bgimage = 'panels/square.png',

		dragTarget = dragTarget,

		selfStyle = {
			valign = 'top',
			halign = 'left',
			width = "100%",
			height = panelHeight,
			flow = 'horizontal',
		},

		styles = {
			{
				borderWidth = 0,
				bgcolor = '#ffffff00',
			},
			{
				selectors = {'hover'},
				bgcolor = '#ffffff88',
			},
		},

		events = {
            click = headerClick,
			rightClick = function(element)
				resultPanel:FireEvent('contextMenu')
			end,
		},

		children = {
			triangle,

			gui.Label({
				classes = {"folderLabel"},
				editable = editable,
				text = text,
				characterLimit = characterLimit,
				events = {
					text = function(element, newText)
						element.text = newText
						text = newText
					end,
					change = function(element)
						resultPanel:FireEvent('change', element.text)
					end,
				},
				styles = {
					{
						fontSize = "70%",
						width = 'auto',
						height = 'auto',
						halign = 'left',
						valign = 'center',
					}
				}
			}),
		},
	})

	if options.style == nil then
		options.style = {}
	end

	if options.selfStyle == nil then
		options.selfStyle = {}
	end

	options.style.valign = 'top'
	options.style.height = 'auto'

	options.selfStyle.pivot = { x = 0, y = 1 }
	options.selfStyle.pad = 0
	options.selfStyle.margin = 0
	options.selfStyle.flow = 'vertical'
	options.data = options.data or {}
	options.data.isCollapsed = function() return isCollapsed end
	options.data.toggleCollapsed = function() triangle:FireEvent('click') end

	options.setempty = function(element, val)
		triangle:SetClass("empty", val)
	end

	options.children = {
		headerPanel,
		contentPanel,
	}

	resultPanel = gui.Panel(options)

	return resultPanel
end

--- Given a panel, returns it nicely framed in a tooltip.
--- @param panel Panel|nil The panel containing the contents of the tooltip. Nil gives an empty frame.
--- @param params? PanelArgs
--- @return Panel
function gui.TooltipFrame(panel, params)
	params = params or {}
	local args = {
		classes = {"tooltipFrame"},
		bgimage = "panels/square.png",
		hpad = 24,
		vpad = 14,
		width = "auto",
		height = "auto",
		cornerRadius = 10,
		bgcolor = "#000000fa",
		borderColor = "#000000fa",
		borderWidth = 10,
		borderFade = true,
		valign = "bottom",
		halign = "center",
		children = {panel},
		interactable = false,
	}

	for k,v in pairs(params) do
		args[k] = v
	end

	return gui.Panel(args)
end

--- function called by DMHub to create a tooltip from text.
--- @param args string|LabelArgs
--- @return Panel
function CreateTooltipPanel(args)
	local style = {
			fontSize = '60%',
			hpad = 24,
			vpad = 14,
			cornerRadius = 10,
			bgcolor = '#000000fa',
			borderColor = '#000000fa',
			borderWidth = 10,
			borderFade = true,
			maxWidth = 500,
			width = 'auto',
			height = 'auto',
			valign = 'bottom',
			halign = 'center',
	}

	local text = nil
	if type(args) == 'string' then
		text = args
	else
		text = args.text
		for k,v in pairs(args) do
			if k ~= 'text' then
				style[k] = v
			end
		end
	end

	return gui.Label({
		classes = {'tooltip'},
		bgimage = 'panels/square.png',
        markdown = true,
		text = text,
		interactable = false,
		styles = {
			style,
			{
				selectors = {"create"},
				transitionTime = 0.2,
				opacity = 0,
			},
		},
	})
end

--- Returns a function that works as an event handler to create a tooltip.
--- @param args string|LabelArgs Can be passed as just a plain string in which case a sensible tooltip will be created, or a panel styled however you choose.
--- @return nil|function
function gui.Tooltip(args)
    if args == nil then
        return nil
    end

	return function(element)
		local result = CreateTooltipPanel(args)
		element.tooltip = result
		return result
	end
end

--- Given a history of stats @see StatsHistory will render a tooltip displaying it.
--- provide text to give extra text that will display
--- @param args {entries: StatHistoryEntry[], description: string, text: nil|string}
--- @return Panel
function gui.StatsHistoryTooltip(args)
	local entries = {}

	local refreshid = nil

	for i,entry in ipairs(args.entries) do
		if entry.refreshid ~= refreshid then
			entries = {}
		end

		entries[#entries+1] = entry
		refreshid = entry.refreshid
	end


	local entryPanels = {}

    if args.text then
        entryPanels[#entryPanels+1] = {
            gui.Label{
                text = args.text,
                style = {
                    width = "auto",
                    height = "auto",
                    margin = 2,
                    fontSize = 20,
                }
            }
        }
    end

	if #entries == 0 then
        entryPanels[#entryPanels+1] = {
            gui.Label{
                text = "No changes recorded for " .. args.description,
                style = {
                    width = "auto",
                    height = "auto",
                    margin = 2,
                    fontSize = 20,
                }
            }
        }
    else
        entryPanels[#entryPanels+1] = {
            gui.Label{
                text = "Recent changes to " .. args.description,
                style = {
                    width = "auto",
                    height = "auto",
                    margin = 2,
                    fontSize = 20,
                }
            }
        }
	end

	for i,entry in ipairs(entries) do
		local val = entry.value
		if tonumber(val) ~= nil then
			val = round(tonumber(val))
		end
		local description = string.format("Set to <b>%s</b> by <b>%s</b> %s (%s)", val, entry.who, entry.when, entry.note or "")
		entryPanels[#entryPanels+1] = gui.Panel{
			style = {
				flow = 'horizontal',
				width = 'auto',
				height = 'auto',
				margin = 2,
				color = entry.color,
				fontSize = 16,
			},
			children = {
				gui.Label{
					text = description,
				},
			}
		}
	end

	local resultPanel = nil

	resultPanel = gui.Panel{
		bgimage = 'panels/square.png',
		selfStyle = {
			width = 'auto',
			height = 'auto',
			bgcolor = '#000000dd',
			pad = 4,
			flow = 'vertical',
		},
		styles = {
			{
				selectors = {"create"},
				transitionTime = 0.2,
				opacity = 0,
			},
		},
		children = entryPanels,
	}

	return resultPanel
end

function gui.FlattenContextMenuItems(items, result)
	if result == nil then
		result = {}
	end

	for _,item in ipairs(items) do
		if item.submenu then
			gui.FlattenContextMenuItems(item.submenu, result)
		else
			result[#result+1] = item
		end
	end

	return result
end

--- @class ContextMenuEntry
--- @field text string
--- @field click? fun(entry?: ContextMenuEntry):nil gui.ContextMenuItem calls it with this entry when the item is pressed. Optional: a submenu-only entry has none.
--- @field group nil|string When consecutive elements have a different group, a divider is drawn between them.
--- @field check nil|boolean
--- @field disabled nil|boolean
--- @field submenu nil|(ContextMenuEntry[])
--- @field bind nil|string The keybind the entry has
--- @field hasNewContent nil|fun(): boolean If it returns true, this has new content and will be marked as such.
--- @field icon nil|string Image shown to the left of the text.
--- @field hidden nil|boolean If true the entry is skipped by gui.ContextMenu.
--- @field id nil|string Id given to the item's panel.
--- @field tooltip nil|string|LabelArgs Shown on hover, via gui.Tooltip.
--- @field rightClickMenu nil|(ContextMenuEntry[]) Entries of a menu opened by right-clicking this entry.
--- @field create nil|fun(element: Panel) Called with the item's panel once it is built (e.g. to animate it in).




--- Create a single context menu item.
--- @param args ContextMenuEntry
--- @param params {click: function} "click" indicates an additional click that is global to the context menu.
function gui.ContextMenuItem(args, params)
	local submenu = nil
	local arrow = nil

	if args.submenu then
		submenu = gui.ContextMenu({submenu = true, floating = true, entries = args.submenu, click = params.click})
		if submenu ~= nil then
			submenu.constrainToScreen = true
			dmhub.Schedule(0.05, function()
				if submenu ~= nil and submenu.valid and submenu.parent ~= nil then
					submenu.x = submenu.parent.renderedWidth
				end
			end)
		end
		arrow = gui.Panel{
			classes = {'contextMenuArrow'},
			bgimage = 'panels/triangle.png',
			selfStyle = { rotate = 90 },
		}
	end

	local rightClickMenu = nil

	local labelClass = nil
	local checkPanel = nil
	local iconPanel = nil
	if args.check ~= nil then
		labelClass = "hasCheck"

		checkPanel = gui.Panel{
			classes = {"contextMenuCheck", cond(args.check, "checked"), cond(args.check == "partial", "partial")},
			halign = "left",
			--phosphor's geometric check rather than the hand-drawn
			--icon_common_29 tick, matching the icon set used elsewhere.
			bgimage = "phosphor/check-bold.png",
			width = 16,
			height = 16,
			valign = "center",
			hmargin = 0,
		}
	end

	if args.icon ~= nil then
		labelClass = "hasIcon"
		iconPanel = gui.Panel{
			classes = {"contextMenuIcon", cond(args.check == false, "contextMenuIconUnchecked")},
			bgimage = args.icon,
		}
	end

	local bindLabel = nil
	if args.bind ~= nil then
		bindLabel = gui.Label{
			classes = {"contextMenuBind", cond(args.disabled, "disabled")},
			text = args.bind,
		}
	end

	local newContentMarker = nil
	if args.hasNewContent ~= nil and args.hasNewContent() then
		newContentMarker = gui.NewContentAlert{}
	end

	return gui.Panel{
		id = args.id,
		classes = {'contextMenuItem', cond(args.hidden, "collapsed")},
		swallowPress = true,

		events = {
			create = args.create,
			press = function(element)
				if args.click ~= nil and not args.disabled then
					args.click(args)

					if params.click ~= nil then
						--this is a global click for all items in the menu.
						params.click()
					end
				end
			end,
			rightClick = function(element)
				if args.rightClickMenu ~= nil and not args.disabled then
					if rightClickMenu ~= nil then
						rightClickMenu:DestroySelf()
						rightClickMenu = nil
					else
						rightClickMenu = gui.ContextMenu{ halign = "left", floating = true, entries = args.rightClickMenu, click = params.click }
						--nil when every entry is hidden (engine AddChild ignores nil too).
						if rightClickMenu ~= nil then
							element:AddChild(rightClickMenu)
						end
					end
				end
			end,

			hover = function(element)
				if not args.disabled then
					element.parent:FireEvent('hoverChild')
					element:SetClass('hoverLinger', true)

					if args.tooltip ~= nil then
						gui.Tooltip(args.tooltip)(element)
					end
				end
			end,
		},

		children = {
			checkPanel,
			iconPanel,
			gui.Label{
				classes = {"contextMenuLabel", labelClass, cond(args.disabled, "disabled")},
				text = args.text,
				newContentMarker,
			},
			bindLabel,
			arrow,
			submenu,
		},
	}
end

--- @class ContextMenuArgs
--- @field entries ContextMenuEntry[]
--- @field click? function Called after any entry's own click; global to the menu.
--- @field halign? "left"|"center"|"right"
--- @field valign? "top"|"center"|"bottom"
--- @field submenu? boolean True when this menu is a submenu of another entry.
--- @field width? number Minimum width of the items, default 200.
--- @field x? number
--- @field floating? boolean

--- Create a context menu. This is suitable to be set as a panel's @Panel.popup field.
--- @param args ContextMenuArgs
--- @return Panel|nil
function gui.ContextMenu(args)
	local items = {}
	for i,entry in ipairs(args.entries) do

		if entry and not entry.hidden then
			items[#items+1] = gui.ContextMenuItem(entry, {click = args.click})

			--add a divider if we are going to a different group
			if i > 1 and i < #args.entries and args.entries[i+1] ~= nil and entry.group ~= args.entries[i+1].group then
				items[#items+1] = gui.Panel{
					classes = {'contextMenuDiv'},
				}
			end
		end
	end

	if #items == 0 then
		return nil
	end

	local halign = args.halign

	if args.submenu then
		halign = "left"
	end

	return gui.Panel{
		styles = ThemeEngine.MergeStyles({
			{
				selectors = {'contextMenu'},
				pad = 8,
				margin = 4,
				width = "auto",
				height = 'auto',
				flow = 'vertical',
				halign = 'right',
				valign = 'bottom',
			},
			{
				selectors = {'contextMenuSub'},
				valign = 'top',
				hidden = 1,
				maxHeight = 400,
			},
			{
				selectors = {'contextMenuSub','parent:hoverLinger'},
				hidden = 0,
			},
			{
				selectors = {'contextMenuLabel'},
				textAlignment = 'left',
				hmargin = 2,
				height = "auto",
				width = "auto",
			},
			{
				selectors = {'contextMenuBind'},
				textAlignment = 'right',
				hmargin = 2,
				height = "auto",
				width = "auto",
				halign = "right",
			},
			{
				selectors = {'contextMenuIcon'},
				width = 16,
				height = 16,
				valign = "center",
				halign = "left",
				hmargin = 2,
			},
			{
				selectors = {'contextMenuIconUnchecked'},
				opacity = 0.1,
			},
			--invisible when unchecked, NOT faintly visible: a ghost check on
			--every row reads as noise in long menus (e.g. Panels). The panel
			--keeps its 16px slot so labels stay aligned, and the parent:hover
			--rule below still previews the check on the hovered row.
			{
				selectors = {'contextMenuCheck'},
				opacity = 0,
			},
			{
				selectors = {'contextMenuCheck', 'checked'},
				opacity = 1,
			},
			{
				selectors = {'contextMenuCheck', 'partial'},
				opacity = 0.4,
			},
			{
				selectors = {'contextMenuCheck', '~checked', '~partial', 'parent:hover'},
				opacity = 0.4,
			},
			{
				selectors = {'contextMenuIcon', 'parent:hover'},
				opacity = 1,
			},
			{
				selectors = {'contextMenuItem'},
				height = 'auto',
				minWidth = args.width or 200,
				width = "auto",
				halign = 'left',
				valign = 'top',
				vmargin = 0,
				hmargin = 0,
				pad = 2,
				flow = 'horizontal',
			},
			{
				selectors = {'contextMenuDiv'},
				hmargin = 0,
				width = args.width or 200,
				halign = "center",
				height = 1,
				opacity = 1,
			},
			{
				selectors = {'contextMenuArrow'},
				halign = 'right',
				valign = 'center',
				width = 10,
				height = 10,
			},
		}),
		x = args.x or 0,
		floating = args.floating or false,
		classes = {'contextMenu', cond(args.submenu, 'contextMenuSub', 'contextMenuParent')},
		vscroll = cond(args.submenu, true),
		halign = halign,
        valign = args.valign,
		flow = "vertical",

		events = {
			hoverChild = function(element)
				for i,child in ipairs(element.children) do
					child:SetClass('hoverLinger', false)
				end
			end,
		},

		children = items,
	}
end

--- Creates a progress bar. Set the 'value' field to set the percentage complete.
--- @param args PanelArgs
--- @return Panel
function gui.ProgressBar(args)
    local m_resultPanel

	args = DeepCopy(args)

	local value = args.value or 0
	args.value = nil

	local fillPanel = gui.Panel{
		bgimage = true,
		bgcolor = Styles.Gold03,
		flow = "horizontal",
		halign = "left",
		height = "100%",

		refresh = function(element)
			element.selfStyle.width = string.format("%f%%", value*100)
		end,
	}

	local innerPanel = gui.Panel{
		width = "100%-4",
		height = "100%-4",
		halign = "center",
		valign = "center",
		flow = "none",

		gui.Panel{
			height = "100%",
			width = "100%",
			halign = "left",
			flow = "none",
			fillPanel,

            gui.Label{
                halign = "center",
                valign = "center",
                width = "30%",
                height = "auto",
                textAlignment = "center",
                color = Styles.Gold03,
                fontSize = args.fontSize or 30,
                text = "TEST",

                thinkTime = 0.001,
                think = function(element)
                    element.selfStyle.halign = "left"
                    local w = m_resultPanel.renderedWidth - 4
                    element.selfStyle.x = w/2 - w*0.15
                    element.selfStyle.width = w/3
                end,

                refresh = function(element)
                    element.text = string.format("%d%%", math.floor(value*100.5))
                end,
            },

            gui.Panel{
                bgimage = true,
                clip = true,
                clipHidden = true,
                height = "100%",
                halign = "left",

                refresh = function(element)
                    element.selfStyle.width = string.format("%f%%", value*100)
                end,

                gui.Label{
                    halign = "left",
                    valign = "center",
                    width = 100,
                    height = "auto",
                    textAlignment = "center",
                    color = "black",
                    fontSize = args.fontSize or 30,
                    text = "TEST",

                    thinkTime = 0.001,
                    think = function(element)
                        local w = m_resultPanel.renderedWidth - 4
                        element.selfStyle.x = w/2 - w*0.15
                        element.selfStyle.width = w/3
                    end,

                    refresh = function(element)
                        element.text = string.format("%d%%", math.floor(value*100.5))
                        element:FireEvent("think")
                    end,
                },
            }
		},
	}

	local params = {
		flow = "none",
		idprefix = "ProgressBar",
        bgimage = true,
        borderWidth = 2,
        borderColor = Styles.Gold03,
        bgcolor = "clear",

		create = function(element)
			element:FireEventTree("refresh")
		end,

		GetValue = function() return value end,
		SetValue = function(element, val, fireevent)
			value = clamp(val, 0, 1)
			element:FireEventTree("refresh")
		end,

		progress = function(element, val)
			element.value = val
		end,

		innerPanel,
	}

	for k,v in pairs(args) do
		params[k] = v
	end

	m_resultPanel = gui.Panel(params)
    return m_resultPanel
end

--- @return Panel
local MakeSpectrumSamplePanel = function()
	return gui.Panel{
		bgimage = "panels/square.png",
		bgcolor = "white",
		opacity = 0.05,
		valign = "center",
		halign = "center",
		width = 3,
		height = 4,
		cornerRadius = 1.5,
	}
end

--Sounds uploaded during this session, newest first. Floated to the top of
--the audio picker so a just-uploaded clip isn't buried on the last page.
local g_recentAudioUploads = {}

--- Creates a panel for picking an audio asset. Use the 'value' field to query the assetid of the audio selected.
--- @param args PanelArgs
--- @return Panel
function gui.AudioEditor(args)
	local resultPanel

	---@type Panel
	local spectrumPanel = nil

	args = DeepCopy(args)

	local value = args.value or nil
	args.value = nil

	local autoplayId = nil
	local autoplayInstance = nil
	local autoplay = args.autoplay
	args.autoplay = nil

	local autoplayVolume = args.autoplayvolume
	args.autoplayvolume = nil
	if autoplayVolume == nil then
		autoplayVolume = 1
	end

	--Optional mix group the autoplay preview is routed through (e.g. "anthem"), so the
	--preview obeys the same personal fader / DM broadcast level / ducking as the real
	--playback of that sound rather than sounding at raw master volume.
	local autoplayMixGroup = args.autoplaymixgroup
	args.autoplaymixgroup = nil

	local StopAutoplay = function()
		if autoplayInstance ~= nil then
			autoplayInstance:Stop()
			autoplayInstance = nil
		end

		autoplayId = nil
		spectrumPanel:FireEvent("stop")
		resultPanel:SetClassTree("playing", false)
	end

	local UpdateAutoplay = function()
		if resultPanel.valid and resultPanel.enabled and autoplayId == value then
			return
		end

		StopAutoplay()

		if resultPanel.valid and resultPanel.enabled and autoplay and value ~= nil and value ~= "" then
			autoplayId = value

			local asset = assets.audioTable[value]
			if asset ~= nil then
				autoplayInstance = asset:Play()
				autoplayInstance.volume = autoplayVolume
                autoplayInstance.solo = true
				if autoplayMixGroup ~= nil then
					autoplayInstance.mixGroupId = autoplayMixGroup
				end
				spectrumPanel:FireEvent("play")
				resultPanel:SetClassTree("playing", true)
			end
		end
	end

	local musicIcon = gui.Panel{
		width = "75%",
		height = "75%",
		bgimage = "icons/icon_media/icon_media_5.png",
		halign = "center",
		valign = "center",
		styles = ThemeEngine.MergeTokens{
			{ bgcolor = "@fg" },
			{ selectors = {"parent:hover"}, bgcolor = "@fgInverse", transitionTime = 0.2 },
		},
	}

	spectrumPanel = gui.Panel{
		classes = {"collapsed"},
		width = "80%",
		height = "40%",
		halign = "center",
		valign = "center",
		flow = "horizontal",

		data = {
			init = false,
			samples = {},
		},

		think = function()
			if spectrumPanel:HasClass("collapsed") then
				return
			end

			local samples = dmhub.GetAudioSpectrum()
			for i,s in ipairs(spectrumPanel.data.samples) do
				local y = 1 - 1/math.pow(100*i, samples[i])
				s.selfStyle.height = 4 + y*60
			end

		end,

		play = function()
			spectrumPanel:SetClass("collapsed", false)
			spectrumPanel.thinkTime = 0.01			
			musicIcon:SetClass("collapsed", true)

			if spectrumPanel.data.init == false then
				spectrumPanel.data.init = true
				local children = {}
				for i=1,16 do
					local p = MakeSpectrumSamplePanel()
					children[#children+1] = p
					spectrumPanel.data.samples[#spectrumPanel.data.samples+1] = p
				end

				spectrumPanel.children = children
			end
		end,

		stop = function()
			spectrumPanel.thinkTime = 10
			spectrumPanel:SetClass("collapsed", true)
			musicIcon:SetClass("collapsed", false)
		end,


	}




	local width = args.width or 128
	local height = args.height or 128
	local scaling = width/128

	local options = {
		classes = {"audioPanel"},
		cornerRadius = width/2,
		flow = "none",

		enable = function(element)
			UpdateAutoplay()
		end,

		disable = function(element)
			UpdateAutoplay()
		end,

		volume = function(element, vol)
			if autoplayInstance ~= nil then
				autoplayInstance.volume = vol
			end

			autoplayVolume = vol
		end,

		styles = ThemeEngine.MergeTokens{
			{ selectors = {"audioPanel"},
			  borderWidth = 2,
			  borderColor = "@border",
			  bgimage = true,
			  bgcolor = "@bg" },
			{ selectors = {"audioPanel", "hover"},
			  bgcolor = "@bgAlt",
			  transitionTime = 0.2,
			  brightness = 1.2 },
		},

		musicIcon,
		spectrumPanel,

		gui.Label{
			width = "90%",
			height = "90%",
			halign = "center",
			valign = "center",
			textWrap = true,
			textAlignment = "center",
			text = "Sound",
			fontSize = 16 * scaling,
            characterLimit = 48,

			styles = ThemeEngine.MergeTokens{
				{ color = "@fg" },
				{ selectors = {"parent:hover"}, color = "@fgInverse", transitionTime = 0.2 },
			},
			create = function(element)
				if value == nil or assets.audioTable[value] == nil then
					element.text = "(No Sound)"
				else
					element.text = string.sub(assets.audioTable[value].description or "", 1, 48)
				end
			end,
			changeValue = function(element)
				element:FireEvent("create")
			end
		},

		press = function(element)

			---@type Panel
			local popupPanel = nil
			local searchText = ''
			-- Reassigned once searchInput exists; lets a row trigger a full
			-- re-search (so a just-deleted sound drops out of the list).
			local RefreshList = function() end

			local CreateEntry = function()

				local audioAsset = nil
				local playingEvent = nil
				local label = gui.Label{
					classes = {"sizeM"},
					halign = "left",
					textAlignment = "left",
					width = "auto",
					height = "auto",
					lmargin = 14,
					interactable = false,
				}

				--Green "play" chip: a solid accent background with the icon
				--centered on top. The filled chip guarantees contrast against
				--the row (a flat tinted icon blended into the background), and
				--it's matched to the trash button's footprint.
				local playIcon = gui.Panel{
					bgimage = "ui-icons/AudioPlayButton.png",
					bgcolor = "white",
					width = "62%",
					height = "62%",
					halign = "center",
					valign = "center",
					interactable = false,
				}

				local playButton
				playButton = gui.Panel{
					width = 20,
					height = 20,
					cornerRadius = 10,
					valign = "center",
					halign = "right",
					hmargin = 6,
					bgcolor = "#43b06f",
					borderWidth = 1,
					borderColor = "#cdeedd",
					styles = {
						{ selectors = {"hover"}, bgcolor = "#5fd98c", brightness = 1.15, transitionTime = 0.1 },
						{ selectors = {"press"}, brightness = 0.6 },
					},

					children = {
						playIcon,
					},

					think = function(element)
						if playingEvent == nil then
							element.thinkTime = nil
							return
						end

						if not playingEvent.playing then
							playingEvent = nil
							playIcon.bgimage = "ui-icons/AudioPlayButton.png"
							element.thinkTime = nil
						end
					end,

					click = function(element)
						if playingEvent ~= nil then
							playingEvent:Stop()
							playingEvent = nil
							playIcon.bgimage = "ui-icons/AudioPlayButton.png"
							element.thinkTime = nil
						elseif audioAsset ~= nil then
							playingEvent = audioAsset:Play()
							playIcon.bgimage = "panels/square.png"
							element.thinkTime = 0.1
						end
					end,

					destroy = function(element)
						if playingEvent ~= nil then
							playingEvent:Stop()
							playingEvent = nil
						end
					end,
				}

				local entryPanel = gui.Panel{
					classes = {"audioEntry"},
					flow = "horizontal",
					halign = "center",
					width = "90%",
					height = 44,
					cornerRadius = 8,
					bgimage = true,
					click = function(element)
						if audioAsset ~= nil then
							value = audioAsset.id
						else
							value = nil
						end

						resultPanel:FireEvent("change", value)
						resultPanel:FireEventTree("changeValue", value)
						resultPanel.popup = nil
					end,

					--right-click a sound to delete it (with confirmation),
					--mirroring DMHub's audio manager. The 'none' row has no asset.
					rightClick = function(element)
						if audioAsset == nil then
							return
						end
						local assetId = audioAsset.id
						local assetName = audioAsset.description or ""
						element.popup = gui.ContextMenu{
							width = 180,
							entries = {
								{
									text = "Rename",
									click = function()
										element.popup = nil

										local renameInput = gui.Input{
											width = 220,
											height = 30,
											text = assetName,
											hasFocus = true,
										}

										element.popup = gui.Panel{
											classes = {"framedPanel"},
											styles = ThemeEngine.GetStyles(),
											flow = "vertical",
											width = 260,
											height = "auto",
											pad = 12,
											gui.Label{
												classes = {"sizeM"},
												text = "Rename sound",
												width = "auto",
												height = "auto",
												vmargin = 4,
											},
											renameInput,
											gui.Panel{
												flow = "horizontal",
												width = "auto",
												height = "auto",
												halign = "right",
												tmargin = 8,
												gui.Button{
													classes = {"sizeM"},
													text = "Cancel",
													width = 90,
													height = 36,
													hmargin = 4,
													click = function()
														element.popup = nil
													end,
												},
												gui.Button{
													classes = {"sizeM"},
													text = "Save",
													width = 90,
													height = 36,
													hmargin = 4,
													click = function()
														local newName = renameInput.text
														element.popup = nil
														local asset = assets.audioTable[assetId]
														if asset ~= nil and newName ~= nil and newName ~= "" then
															asset.description = newName
															asset:Upload()
														end
														RefreshList()
													end,
												},
											},
										}
									end,
								},
								{
									text = "Delete",
									click = function()
										element.popup = nil
										gui.ModalMessage{
											title = "Confirm Delete",
											message = string.format('Delete the sound "%s"?', assetName),
											options = {
												{
													text = "Cancel",
													execute = function()
														gui.CloseModal()
													end,
												},
												{
													text = "Delete",
													execute = function()
														gui.CloseModal()
														if value == assetId then
															value = nil
															resultPanel:FireEvent("change", value)
															resultPanel:FireEventTree("changeValue", value)
														end
														local asset = assets.audioTable[assetId]
														if asset ~= nil then
															asset.hidden = true
															asset:Upload()
														end
														RefreshList()
													end,
												},
											},
										}
									end,
								},
							},
						}
					end,

					styles = ThemeEngine.MergeTokens{
						{ selectors = {"audioEntry"}, bgcolor = "clear" },
						{ selectors = {"audioEntry", "hover"}, bgcolor = "@bgAlt" },
					},

					data = {
						SetId = function(id)
							if id == "none" then
								audioAsset = nil
								playButton:SetClass("hidden", true)
								label.text = "(No Sound)"
							else
								audioAsset = assets.audioTable[id]
								label.text = audioAsset.description
								playButton:SetClass("hidden", false)
							end
						end,
					},

					label,

					playButton,

				}

				return entryPanel
			end

			local soundIds = {}
			local sounds = {}

			local rows = 10
			local npage = 1

			local GetNumPages = function()
				local numPages = math.ceil(#soundIds / rows)
				if numPages < 1 then
					numPages = 1
				end

				return numPages
			end

			while #sounds < rows do
				sounds[#sounds+1] = CreateEntry()
			end

			local soundsGrid = gui.Panel{
				flow = 'horizontal',
				wrap = true,
				margin = 0,
				pad = 0,
				width = 560,
				height = rows*44,
				tmargin = 12,
				halign = 'center',

				children = sounds,

				events = {
					refreshSearch = function()
						for i,sound in ipairs(sounds) do
							local searchIndex = (npage-1)*rows + i
							local soundId = soundIds[searchIndex]
							if soundId == nil then
								sound:SetClass('hidden', true)
							else
								sound.data.SetId(soundId)
								sound:SetClass('hidden', false)
							end
						end
					end
				}
			}

			local pagingPanel = gui.Panel{
				id = 'paging-panel',
				width = 'auto',
				height = 32,
				flow = 'horizontal',
				halign = "center",
				styles = {
					{
						selectors = {'paging-arrow'},
						height = '100%',
						width = '50% height',
						halign = 'left',
						hmargin = 20,
					},
				},

				children = {
					gui.Button{
						icon = 'panels/InventoryArrow.png',
						className = 'paging-arrow',
						refreshSearch = function(element)
							element:SetClass('hidden', npage == 1)
						end,
						click = function(element)
							npage = npage - 1
							if npage < 1 then
								npage = 1
							end
							popupPanel:FireEventTree('refreshSearch')
						end,
					},

					gui.Panel{
						flow = 'horizontal',
						width = 'auto',
						height = 'auto',
						halign = 'center',
						valign = "center",
						gui.Label{
							classes = {"sizeM"},
							width = 'auto',
							height = 'auto',
							halign = 'center',
							text = 'Page',
						},
						gui.Label{
							classes = {"sizeM"},
							editable = true,
							width = 'auto',
							height = 'auto',
							halign = 'center',
							lmargin = 8,
							refreshSearch = function(element)
								element.text = string.format('%d', math.tointeger(npage))
							end,
							change = function(element)
								local newPage = tonumber(element.text)
								if newPage == nil or newPage < 1 or newPage > GetNumPages() then
									newPage = npage
								end

								npage = newPage
								popupPanel:FireEventTree('refreshSearch')

							end,
						},

						gui.Label{
							classes = {"sizeM"},
							width = 'auto',
							height = 'auto',
							halign = 'center',
							lmargin = 8,
							refreshSearch = function(element)
								element.text = string.format('/ %d', math.tointeger(GetNumPages()))
							end,
						},

					},

					gui.Button{
						icon = 'panels/InventoryArrow.png',
						classes = {'paging-arrow', "flipped"},
						refreshSearch = function(element)
							element:SetClass('hidden', npage == GetNumPages())
						end,
						click = function(element)
							npage = npage + 1
							if npage > GetNumPages() then
								npage = GetNumPages()
							end
							popupPanel:FireEventTree('refreshSearch')
						end,
					},

				},
			}

			local searchInput = gui.SearchInput{
				placeholderText = 'Search for sounds...',
				hasFocus = true,
				width = 200,
				height = 30,
				search = function(element, text)
					searchText = text
					--dmhub.SearchSounds returns hidden (deleted) assets too,
					--so filter them out — otherwise a just-deleted sound is
					--handed straight back by the refresh and never disappears.
					local visibleSet = {}
					local visible = {}
					for _,id in ipairs(dmhub.SearchSounds(text)) do
						local asset = assets.audioTable[id]
						if asset ~= nil and not asset.hidden then
							visibleSet[id] = true
							visible[#visible+1] = id
						end
					end

					--base order: alphabetical by name.
					table.sort(visible, function(a, b)
						local da = assets.audioTable[a].description or ""
						local db = assets.audioTable[b].description or ""
						return string.lower(da) < string.lower(db)
					end)

					--float this session's uploads to the top, newest first.
					local ordered = {}
					local pinned = {}
					for _,id in ipairs(g_recentAudioUploads) do
						if visibleSet[id] and not pinned[id] then
							pinned[id] = true
							ordered[#ordered+1] = id
						end
					end
					for _,id in ipairs(visible) do
						if not pinned[id] then
							ordered[#ordered+1] = id
						end
					end

					soundIds = ordered
					table.insert(soundIds, 1, "none")
					npage = 1
					popupPanel:FireEventTree('refreshSearch')
				end,
			}

			--now searchInput exists: a row's delete can re-run the search to
			--rebuild the list without the (now hidden) deleted sound.
			RefreshList = function()
				searchInput:FireEvent('search', searchText)
			end

			local uploadButton = gui.Button{
				classes = {"sizeM"},
				text = 'Upload Audio',
				width = 200,
				height = 44,
				hmargin = 12,
				vmargin = 12,
				halign = "left",
				valign = "bottom",
				click = function(element)
					
						local uploadDialog = nil
						dmhub.OpenFileDialog{
							id = 'AudioAssets',
							extensions = {'ogg', 'mp3', 'wav', 'flac', 'm4a'},
							multiFiles = true,
							prompt = "Choose audio to load",
							open = function(path)
								local operation

								local assetid = assets:UploadAudioAsset{
									path = path,
									error = function(text)
										--clear the operation.
										if operation ~= nil then
											operation.progress = 1
											operation:Update()
										end

										gui.ModalMessage{
											title = 'Error creating audio',
											message = text,
										}
									end,
									upload = function(id)
										if operation ~= nil then
											operation.progress = 1
											operation:Update()
										end

										--remember this upload so it sorts to the top of the picker.
										table.insert(g_recentAudioUploads, 1, id)

										--set this asset as the chosen one.
										value = id
										if resultPanel ~= nil and resultPanel.valid then
											resultPanel:FireEvent("change", value)
											resultPanel:FireEventTree("changeValue", value)
											resultPanel.popup = nil
										end


									end,
									progress = function(percent)
										if operation ~= nil then
											operation.progress = percent
											operation:Update()
										end
									end,
								}

								if assetid ~= nil then
									operation = dmhub.CreateNetworkOperation()
									operation.description = "Uploading Audio..."
									operation.status = "Uploading..."
									operation.progress = 0.0
									operation:Update()
								end
							end,
						}
					end,
			}

			local closeButton = gui.Button{
				classes = {"closeButton"},
				floating = true,
				halign = "right",
				valign = "top",
				click = function(element)
					resultPanel.popup = nil
				end,
			}
			
			popupPanel = gui.Panel{
				classes = {"framedPanel"},
				styles = ThemeEngine.GetStyles(),
				flow = 'vertical',
				halign = 'left',
				valign = 'top',
				pad = 8,
				width = 600,
				height = 820,
				children = {
					searchInput,
					soundsGrid,
					pagingPanel,
					uploadButton,
					closeButton,
				},
			}

			searchInput:FireEvent('search', '')

			resultPanel.popupPositioning = 'panel'
			resultPanel.popup = popupPanel

		end,


	}

	for k,p in pairs(args) do
		options[k] = p
	end

	resultPanel = gui.Panel(options)

	resultPanel.GetValue = function() return value end
	resultPanel.SetValue = function(element, val, fireevent)
		value = val
		if fireevent then
			resultPanel:FireEvent("change", val)
		end

		element:FireEventTree("create")
		UpdateAutoplay()
	end

	UpdateAutoplay()

	return resultPanel
	
end

--- given a token returns a panel with an image of the token.  Use the classes token-image and token-image-frame to customize.
--- @param tokenArg nil|CharacterToken
--- @param options nil|PanelArgs
--- @return Panel
function gui.CreateTokenImage(tokenArg, options)

	options = options or {}

	local popoutBorder = 0.14

	local token = tokenArg

	local bgimage = nil
	if token ~= nil then
		bgimage = token.portrait
	end

	local portraitPanel = gui.Panel{
		idprefix = "token-portrait",
		classes = {'token-image-portrait', 'tokenImagePortrait'},
		interactable = false,

		bgimage = bgimage,

		imageLoaded = function(element)
			--there is only a portrait to load once a token is known.
			---@cast token -nil
			--now we have loaded the portrait for sure, make sure the rect is right.
			if token.popoutPortrait then
				element.selfStyle.imageRect = {x1 = popoutBorder, y1 = popoutBorder, x2 = 1 - popoutBorder, y2 = 1 - popoutBorder}
                element.selfStyle.scale = 1/token.popoutScale
			else
				element.selfStyle.imageRect = token.portraitRect
                element.selfStyle.scale = 1
			end
		end,

		token = function(element, tok)
			--FireEventTree runs the root's token handler first, which stores tok in token.
			---@cast token -nil
			element.bgimage = tok.portrait

			if tok.popoutPortrait then
				element.bgimageTokenMask = nil
				element.selfStyle.imageRect = {x1 = popoutBorder, y1 = popoutBorder, x2 = 1 - popoutBorder, y2 = 1 - popoutBorder}
                element.selfStyle.scale = 1/token.popoutScale
			else
				element.bgimageTokenMask = tok.portraitFrame
				element.selfStyle.imageRect = tok.portraitRect
                element.selfStyle.scale = 1
			end
		end,
	}

	local framePanel = gui.Panel{
		idprefix = "token-frame",
		floating = true,
		classes = {'token-image-frame', 'tokenImageFrame'},
		bgcolor = 'white',
		interactable = options.interactable or false,

		token = function(element, tok)
			element.bgimage = tok.portraitFrame
			element.selfStyle.hueshift = tok.portraitFrameHueShift
		end,
	}

	
	local info = {
		idprefix = "token-image",
		classes = {'token-image', 'tokenImage'},
		children = {portraitPanel, framePanel},
		token = function(element, tok)
			token = tok
			if tok.popoutPortrait then
				element.children = {framePanel, portraitPanel}
			else
				element.children = {portraitPanel, framePanel}
			end
		end,
	}

	if options ~= nil then
		for k,v in pairs(options) do
			info[k] = v
		end
	end

	local resultPanel = gui.Panel(info)

	if token ~= nil then
		resultPanel:FireEventTree("token", token)
	end
	return resultPanel
end

--- Given a monster token renders it as an image.
--- @param monster CharacterToken
--- @param options PanelArgs
--- @return Panel
function gui.CreateMonsterImage(monster, options)

	local width = options.width
	local height = options.height
	options.width = nil
	options.height = nil

	local result = {
		bgimageStreamed = monster.portrait,
		bgimageTokenMask = monster.portraitFrame,

		selfStyle = {
			imageRect = monster.portraitRect,
		},

		style = {
			bgcolor = 'white',
			halign = 'left',
			valign = 'center',
			width = width,
			height = height,
		},

		events = {
			refreshAssets = function(element)
				element.bgimageStreamed = monster.portrait
				element.bgimageTokenMask = monster.portraitFrame
				element.selfStyle.imageRect = monster.portraitRect
			end,
		},

		children = {
			gui.Panel({
				bgimage = monster.portraitFrame,
				selfStyle = {
					bgcolor = 'white',
					hueshift = monster.portraitFrameHueShift,
					width = width,
					height = height,
				}
			})
		},
	}

	for k,v in pairs(options) do
		result[k] = v
	end

	return gui.Panel(result)

end

local g_collapseArrowStyles = {
	{
		selectors = {"collapseArrow", "collapseSet"},
		scale = {x = 1, y = -1},
		transitionTime = 0.2,
	}
}

function gui.CombineFields(existingField, newField)
    if type(existingField) == "table" and type(newField) == "table" and #existingField > 0 and #newField > 0 then
        local resultField = {}

        for i,v in ipairs(existingField) do
            resultField[#resultField+1] = v
        end
        for i,v in ipairs(newField) do
            resultField[#resultField+1] = v
        end
        return resultField
    end

    return newField
end

--- An arrow that can be used to collapse an area below it.
--- @param options PanelArgs
--- @return Panel
function gui.CollapseArrow(options)
	local args = {
		classes = {"collapseArrow"},
		styles = g_collapseArrowStyles,
		height = 16,
		width = "200% height",
		bgimage = "panels/hud/down-arrow.png",
	}

	for k,v in pairs(options) do
		args[k] = gui.CombineFields(args[k], v)
	end

	return gui.Panel(args)
end

local g_expandoArrowStyles = {
	{
		selectors = {"expandoArrow"},
		rotate = 90,
	},
	{
		selectors = {"expandoArrow", "expanded"},
		rotate = 0,
		transitionTime = 0.2,
	},
}

--- An expand/collapse triangle. Closed (right-pointing) by default.
--- Toggle by setting the "expanded" class on the returned panel.
---
--- Carries the "triangle" theme class so bgcolor / sizing / hover come
--- from the active ThemeEngine cascade. The rotate transition lives on
--- the panel's own styles because cascade-level rotate doesn't animate
--- in DMHub's UI.
--- @param options PanelArgs
--- @return Panel
function gui.ExpandoArrow(options)
	local args = {
		classes = {"triangle", "expandoArrow"},
		styles = g_expandoArrowStyles,
		bgimage = "panels/triangle.png",
	}

	for k,v in pairs(options or {}) do
		args[k] = gui.CombineFields(args[k], v)
	end

	return gui.Panel(args)
end



local g_pagingArrowStyles = {
	gui.Style{
		selectors = {"paging-arrow", "hover"},
		brightness = 2,
	}
}

--- @class PagingArrowArgs:PanelArgs
--- @field facing nil|-1|1 Choose if the arrow faces left or right.

local throttlePagingArrowDeprecated = 0
--- An arrow suitable for paging through different sections.
--- @param options PagingArrowArgs
--- @return Panel
function gui.PagingArrow(options)
	if false and devmode() and dmhub.Time() - throttlePagingArrowDeprecated >= 60 then
		throttlePagingArrowDeprecated = dmhub.Time()
		local caller = debug.getinfo(2, "Sl")
		local location = "unknown location"
		if caller ~= nil then
			location = string.format("%s:%d", caller.short_src, caller.currentline)
		end
		SendTitledChatMessage(string.format("gui.PagingArrow() - use gui.Button() instead. See theming guide. Called from %s", location), "deprecated", "#cc6666")
	end

	local facing = options.facing or 1
	options.facing = nil
	local args = {
		styles = g_pagingArrowStyles,
		scale = { x = -facing, y = 1 },
		height = "100%",
		width = "50% height",
		bgimage = "panels/InventoryArrow.png",
		bgcolor = "white",
		className = "paging-arrow",
		halign = cond(facing == 1, "right", "left"),
	}

	for k,v in pairs(options) do
		args[k] = v
	end

	return gui.Panel(args)
end

--- An input styled ready to search.
--- @param options InputArgs
--- @return Input
function gui.SearchInput(options)
	local ParseString = function(str)
		str = trim(string.lower(str))
		if string.len(str) == 1 then
			str = ""
		end

		return str
	end

	--the last string handed to "search". Both edit and change route
	--through here, and change also fires on defocus with unchanged text;
	--re-firing then would make list-rebuilding handlers destroy the
	--tile the user just pressed on before mouse-up reaches it (the
	--"first click only defocuses the search" bug), so only fire on a
	--real change. Seeded from the starting text so the very first defocus
	--(empty box, nothing typed) does not count as a change either.
	local lastSearch = ParseString(options.text or "")
	local FireSearch = function(element)
		local str = ParseString(element.text)
		if str == lastSearch then
			return
		end
		lastSearch = str
		element:FireEvent("search", str)
	end

	local args = {
		classes = {"searchInput"},
		placeholderText = "Search...",
		--room for the magnifier: hpad, not lpad/rpad -- inputs only
		--honor the symmetric form (harness-verified 2026-08-20: lpad
		--left the placeholder under the icon). The LOOK (frame, type,
		--radius) lives in DefaultStyles' searchInput rules -- the one
		--canonical search-field appearance; surfaces must not re-style
		--it locally (Control Zoo decision 2026-08-20).
		hpad = 24,
		editlag = 0.25,

		edit = FireSearch,
		change = FireSearch,

		--the magnifier, inside the field's left edge. floating and the
		--offset are structural, so they stay inline (the engine does not
		--honor floating through the cascade); the tint comes from the
		--searchInputIcon rule. Floating children anchor to the CONTENT
		--box (inside the style's hpad 24), so the negative x walks the
		--icon back into the padding: 24 - 18 = 6px from the field edge,
		--ending at 21px, just clear of the text at 24
		--(harness-verified 2026-08-20).
		gui.Panel{
			classes = {"searchInputIcon"},
			bgimage = "phosphor/magnifying-glass-bold.png",
			floating = true,
			halign = "left",
			valign = "center",
			x = -18,
			width = 15,
			height = 15,
		},

		--the clear x, inside the field's right edge: the mirror of the
		--magnifier (x = +18 walks it into the right hpad, 6px from the
		--field edge). Hidden while the field is empty; the edit/change
		--wrappers below keep it in sync however the text changes. The
		--tint comes from the searchInputClear rules.
		gui.Panel{
			classes = {"searchInputClear", "hidden"},
			bgimage = "phosphor/x-bold.png",
			floating = true,
			halign = "right",
			valign = "center",
			x = 18,
			width = 13,
			height = 13,
			create = function(element)
				element:FireEvent("refreshSearchClear")
			end,
			refreshSearchClear = function(element)
				element:SetClass("hidden", (element.parent.text or "") == "")
			end,
			press = function(element)
				local input = element.parent
				input.text = ""
				input.hasFocus = true
				--fire both text events: call sites listen to either (or
				--both -- their handlers are idempotent searches, so a
				--double run is harmless), and the wrappers below then
				--re-hide this x.
				input:FireEvent("edit")
				input:FireEvent("change")
			end,
		},
	}

	for k,v in pairs(options) do
		args[k] = v
	end

	--keep the clear x in sync with the text without requiring call
	--sites to cooperate: wrap whichever edit/change handlers ended up
	--in effect (the defaults above or the caller's overrides).
	local function withClearRefresh(handler)
		return function(element, ...)
			if handler ~= nil then
				handler(element, ...)
			end
			element:FireEventTree("refreshSearchClear")
		end
	end
	args.edit = withClearRefresh(args.edit)
	args.change = withClearRefresh(args.change)
	--some call sites pass handlers via the legacy events = {} table
	--instead; wrap those in place so precedence between the two forms
	--stays whatever the engine already does.
	if type(args.events) == "table" then
		if args.events.edit ~= nil then
			args.events.edit = withClearRefresh(args.events.edit)
		end
		if args.events.change ~= nil then
			args.events.change = withClearRefresh(args.events.change)
		end
	end

	return gui.Input(args)
end

--- An input styled to look fancy
--- @param options InputArgs
--- @return Input
function gui.FancyInput(options)
	local args = {
		bgimage = "panels/input/InputField_Background.png",
		bgcolor = "white",
		pad = 16,

		gui.Panel{
			halign = "left",
			valign = "center",
			bgimage = "panels/input/InputField_OrnamentInside.png",
			bgcolor = "white",
			height = "100%",
			width = "100% height",
		},

		gui.Panel{
			halign = "right",
			valign = "center",
			scale = {x = -1},
			bgimage = "panels/input/InputField_OrnamentInside.png",
			bgcolor = "white",
			height = "100%",
			width = "100% height",
		},

		gui.Panel{
			x = -64,
			halign = "left",
			valign = "center",
			bgimage = "panels/input/InputField_OrnamentOutside.png",
			bgcolor = "white",
			height = "140%",
			width = "60% height",
		},

		gui.Panel{
			x = 64,
			halign = "right",
			valign = "center",
			scale = {x = -1},
			bgimage = "panels/input/InputField_OrnamentOutside.png",
			bgcolor = "white",
			height = "140%",
			width = "60% height",
		},

		gui.Border{
			image = "panels/input/InputField_Border.png",
			width = 40,
			grow = 36,
		}
	}

	for k,v in pairs(options) do
		args[k] = v
	end

	return gui.Input(args)
end

gui.ImplementationStatusValues = {
	[0] = "Narrative",
	[1] = "Not Automated",
	[2] = "Partly Automated",
	[3] = "Mostly Automated",
	[4] = "Fully Automated",
}

gui.ImplementationStatus = {
    WontImplement = 0,
	Unimplemented = 1,
    Bronze = 2,
    Silver = 3,
    Gold = 4,
}

--- A panel for editing implementation status of a feature. Set value to status: 0 = won't implement, 1 = unimplemented, 2 = bronze, 3 = silver, 4 = gold.
--- @param options PanelArgs
--- @return Panel
function gui.ImplementationStatusPanel(options)
	local resultPanel

	local ClampValue = function(num)
		num = tonumber(num)
		if num == nil then
			num = 0
		end

		if num < 0 then
			num = 4
		end

		if num > 4 then
			num = 0
		end
		return num
	end

	local value = ClampValue(options.value)
	options.value = nil

	local types = gui.ImplementationStatusValues

	local function implClass(num)
		return "implStatus" .. tostring(num)
	end

	local textLabel = gui.Label{
		classes = {"sizeM", implClass(value)},
		width = 180,
		text = types[value],
		textAlignment = "center",
		halign = "center",
		valign = "center",
	}


	resultPanel = {
		styles = ThemeEngine.ForceSafety() and ThemeEngine.GetStyles() or nil,
		width = 148,
		height = 32,
		flow = "horizontal",

		GetValue = function(element)
			return value
		end,

		SetValue = function(element, val, firechange)
			local num = ClampValue(val)
			for i = 0, 4 do
				textLabel:SetClass(implClass(i), i == num)
			end
			textLabel.text = types[num]
			value = num
			if firechange then
				element:FireEvent("change")
			end
		end,


		gui.Button{
			icon = 'panels/InventoryArrow.png',
			halign = "left",
			valign = "center",
			height = 24,
			width = "50% height",
			press = function(element)
				resultPanel.value = value-1
				resultPanel:FireEvent("change")
			end,
		},

		textLabel,

		gui.Button{
			icon = 'panels/InventoryArrow.png',
			classes = {"flipped"},
			halign = "right",
			valign = "center",
			height = 24,
			width = "50% height",
			press = function(element)
				resultPanel.value = value+1
				resultPanel:FireEvent("change")
			end,
		},
	}

	for k,v in pairs(options) do
		resultPanel[k] = v
	end

	resultPanel = gui.Panel(resultPanel)

	return resultPanel
end

local statusIconImplementationEvent = function(element, implementation)
	element:SetClass("wontimplement", implementation == 0)
	element:SetClass("unimplemented", implementation == 1)
	element:SetClass("bronze", implementation == 2)
	element:SetClass("silver", implementation == 3)
	element:SetClass("gold", implementation == 4)
end

--- @class ImplementationStatusIconArgs:PanelArgs
--- @field implementation? 0|1|2|3|4 Initial status; omit it to set none until an "implementation" event fires.

--- An icon for showing implementation status of a feature. Set value to status: 0 - won't implement, 1 - unimplemented, 2 - bronze, 3 - silver, 4 - gold.
--- @param args ImplementationStatusIconArgs
--- @return Panel
function gui.ImplementationStatusIcon(args)
	local params = {
		classes = {"spellImplementationIcon"},
		implementation = statusIconImplementationEvent,
	}

	for k,v in pairs(args) do
		if k ~= "implementation" then
			params[k] = v
		end
	end

	local result = gui.Panel(params)

	result:FireEvent("implementation", args.implementation)

	return result
end



--- A curve editor panel
--- @param options PanelArgs
--- @return Panel
function gui.Curve(options)

	--the current value. Refers to a curve representing the current value.
	local currentValue = DeepCopy(options.value)
	options.value = nil

	--normalizes and returns a table representing a point. Normalizes the range to our [0-1] values.
	local NormalizePoint = function(point)
		local x = point.x
		local y = (point.y - currentValue.displayRange.x) / (currentValue.displayRange.y - currentValue.displayRange.x)
		local z = point.z / (currentValue.displayRange.y - currentValue.displayRange.x)
		return {x = x, y = y, z = z}
	end

	--converts the point back to 'real' units from our normalized units
	local DenormalizePoint = function(point)
		local x = point.x
		local y = currentValue.displayRange.x + (currentValue.displayRange.y - currentValue.displayRange.x)*point.y
		local z = point.z * (currentValue.displayRange.y - currentValue.displayRange.x)
		return {x = x, y = y, z = z}
	end

	local points = {}

	--the id of the shape that created the path currently displayed
	local pathid = nil

	--the id of shapes made by editor info.
	local editorInfoIds = {}

	--- A curve point in normalized [0-1] editor units; z is the tangent gradient.
	--- @class GuiCurvePoint
	--- @field x number
	--- @field y number
	--- @field z number

	--the actual point that the tangent is for.
	--- @type GuiCurvePoint?
	local tangentPoint = nil

	--the id of the shape displaying the current tangent.
	local tangentid = nil

	--true if we are dragging the tangent.
	local draggingTangent = false

	--the index referencing the point we have *selected* (i.e. last clicked on)
	local selectedIndex = nil

	--the index referencing the point we are currently mouseover.
	local highlightedIndex = nil

	--if true, then highlightedIndex is being dragged
	local dragging = nil

	--the mouse position and original position of the start of the drag.
	--- @type Vector2
	local dragAnchor = nil
	--- @type {x: number, y: number}
	local dragStartPos = nil

	local CloseToTangent = function(point)
		if tangentid == nil then
			return false
		end
		--RefreshTangent sets tangentPoint whenever it creates tangentid.
		---@cast tangentPoint -nil

		if tangentPoint.z < -1 or tangentPoint.z > 1 then
			local g = 1/tangentPoint.z
			local dy = point.y - tangentPoint.y
			local x = tangentPoint.x + g*dy
			if math.abs(x - point.x) < 0.01 then
				return true
			end
		else
			local dx = point.x - tangentPoint.x
			local y = tangentPoint.y + tangentPoint.z*dx
			if math.abs(y - point.y) < 0.01 then
				return true
			end
		end

		return false
	end

	local RefreshTangent = function(element)
		if tangentid ~= nil then
			element.shapes:Remove(tangentid)
		end

		if selectedIndex ~= nil then
			local point = points[selectedIndex]
			local gradient = point.z or 0
			local dx
			local dy

			if gradient < -1 or gradient > 1 then
				dy = 1
				dx = dy/gradient
			else
				dx = 1
				dy = dx*gradient
			end

			local a = { x = point.x - dx, y = point.y - dy }
			local b = { x = point.x + dx, y = point.y + dy }

			tangentPoint = point

			element.shapes.pencolor = "#ccccccff"
			tangentid = element.shapes:AddLine{
				a = a,
				b = b,
			}
		end

	end

	local args = {
		GetValue = function(element, val)
			currentValue.points = {}
			for i,p in ipairs(points) do
				currentValue.points[#currentValue.points+1] = DenormalizePoint(p)
			end
			return currentValue
		end,

		SetValue = function(element, val, firechange)
			currentValue = DeepCopy(val)

			for i,p in ipairs(points) do
				element.shapes:Remove(p.discid)
			end

			points = {}
			for i,p in ipairs(val.points) do
				element:FireEvent("addPoint", NormalizePoint(p))
			end

			element.data.points = points

			selectedIndex = nil
			highlightedIndex = nil
			dragging = nil

			element:FireEvent("refresh")
	
			
			if firechange then
				element:FireEvent("change")
			end
		end,

		data = {
			points = points,
		},

		updateEditorInfo = function(element, arg)
			for i,id in ipairs(editorInfoIds) do
				element.shapes:Remove(id)
			end

			editorInfoIds = {}

			element.shapes:PushStyle()
			element.shapes.pencolor = "red"
			element.shapes.thickness = 2
			editorInfoIds[#editorInfoIds+1] = element.shapes:AddLine{ a = { x = arg.x, y = 0 }, b = { x = arg.x, y = 1 } }

			local y = (arg.y - currentValue.displayRange.x) / (currentValue.displayRange.y - currentValue.displayRange.x)
			editorInfoIds[#editorInfoIds+1] = element.shapes:AddLine{ a = { x = 0, y = y }, b = { x = 1, y = y } }
			element.shapes:PopStyle()

		end,

		thinkTime = 0.01,

		think = function(element)
			element:FireEvent("showEditorInfo")

			local point = element.mousePoint

			if dragging then
				if point == nil or (dragging == nil and (not element:HasClass("hover"))) then
					dragging = nil
					return
				end

				--press only starts a drag on a highlighted point, and nothing clears
				--highlightedIndex while dragging without also clearing dragging.
				---@cast highlightedIndex -nil
				local highlightedPoint = points[highlightedIndex]

				if highlightedIndex ~= 1 and highlightedIndex ~= #points then
					highlightedPoint.x = clamp(dragStartPos.x + (point.x - dragAnchor.x), 0, 1)
				end
				highlightedPoint.y = dragStartPos.y + (point.y - dragAnchor.y)

				--make sure the point we are dragging is still in the correct ordering.
				while highlightedIndex > 2 and points[highlightedIndex].x < points[highlightedIndex-1].x do
					points[highlightedIndex] = points[highlightedIndex-1]
					points[highlightedIndex-1] = highlightedPoint
					highlightedIndex = highlightedIndex-1
				end

				while highlightedIndex < #points-1 and points[highlightedIndex].x > points[highlightedIndex+1].x do
					points[highlightedIndex] = points[highlightedIndex+1]
					points[highlightedIndex+1] = highlightedPoint
					highlightedIndex = highlightedIndex+1
				end

				element.shapes:Remove(highlightedPoint.discid)
				highlightedPoint.discid = element.shapes:AddDisc{ point = highlightedPoint, radius = 0.02 }
				element.shapes:SetColor(highlightedPoint.discid, 'yellow')

				element:FireEvent("refresh")
				element:FireEvent("change")
				

				return
			end

			if draggingTangent then
				if point == nil or not element:HasClass("hover") then
					draggingTangent = false
					element:FireEvent("confirm")
					return
				end

				--a tangent drag only starts while a tangent (and so tangentPoint) is shown.
				---@cast tangentPoint -nil
				local dx = point.x - tangentPoint.x
				local dy = point.y - tangentPoint.y

				if dx == 0 then
					dx = 0.0001
				end

				local g = dy/dx

				tangentPoint.z = g
				element:FireEvent("refresh")
				element:FireEvent("change")

				return
			end

			if highlightedIndex ~= nil then
				element.shapes:SetColor(points[highlightedIndex].discid, 'red')
				highlightedIndex = nil
			end

			local threshold = 0.025*0.025
			local closestPoint = nil
			if point == nil or not element:HasClass("hover") then
				return
			end

			for i,p in ipairs(points) do
				local xdelta = p.x - point.x
				local ydelta = p.y - point.y
				local distSqr = xdelta*xdelta + ydelta*ydelta
				if distSqr < threshold and p.discid ~= nil then
					threshold = distSqr
					closestPoint = i
				end
			end

			if closestPoint ~= nil then
				highlightedIndex = closestPoint
				element.shapes:SetColor(points[highlightedIndex].discid, 'yellow')
			end

			if tangentid ~= nil then
				element.shapes:SetColor(tangentid, '#ccccccff')
			end
			if closestPoint == nil and tangentid ~= nil then
				--see if we can edit the tangent.
				if CloseToTangent(element.mousePoint) then
					element.shapes:SetColor(tangentid, 'yellow')
				end

			end
		end,

		refresh = function(element)
			if pathid then
				element.shapes:Remove(pathid)
			end

			local curve = element.shapes:GetCurvePoints(points, 100)
			local curvePath = {}
			for i,y in ipairs(curve) do
				curvePath[#curvePath+1] = { x = i/100, y = y }
			end

			element.shapes.pencolor = "blue"
			pathid = element.shapes:AddPath{ path = curvePath }

			RefreshTangent(element)
		end,

		rightClick = function(element)
			if highlightedIndex ~= nil and highlightedIndex ~= 1 and highlightedIndex ~= #points then
				element.shapes:Remove(points[highlightedIndex].discid)
				table.remove(points, highlightedIndex)

				if tangentid ~= nil then
					element.shapes:Remove(tangentid)
				end
				tangentid = nil
				dragging = nil
				tangentPoint = nil
				selectedIndex = nil
				highlightedIndex = nil
				element:FireEvent("refresh")
				element:FireEvent("change")
				element:FireEvent("confirm")
			end
		end,

		unpress = function(element)
			if draggingTangent or dragging then
				element:FireEvent("confirm")
			end
			draggingTangent = false
			dragging = nil
		end,

		press = function(element)
			element.hasFocus = true

			if highlightedIndex ~= nil then
				selectedIndex = highlightedIndex
				RefreshTangent(element)

				dragging = true
				dragAnchor = element.mousePoint
				dragStartPos = { x = points[highlightedIndex].x, y = points[highlightedIndex].y }
				return
			end

			if tangentid ~= nil then
				if CloseToTangent(element.mousePoint) then
					draggingTangent = true
					return
				end

				element.shapes:Remove(tangentid)
				tangentid = nil
				selectedIndex = nil
				return
			end

			local newPoint = { x = element.mousePoint.x, y = element.mousePoint.y, z = 0 }
			element:FireEvent("addPoint", newPoint)

			element:FireEvent("refresh")
			element:FireEvent("change")
			element:FireEvent("confirm")
		end,

		addPoint = function(element, newPoint)
			local index = -1
			for i,p in ipairs(points) do
				if index == -1 and p.x > newPoint.x then
					index = i
				end
			end

			if index == -1 then
				points[#points+1] = newPoint
			else
				table.insert(points, index, newPoint)
			end

			element.shapes.pencolor = "red"
			local discid = element.shapes:AddDisc{ point = newPoint, radius = 0.02 }
			newPoint.discid = discid
		end,
	}


	options.value = nil

	for k,op in pairs(options) do
		args[k] = op
	end

	local panel = gui.Panel(args)

	local shapes = panel.shapes

	shapes.thickness = 1
	for i=0,10 do
		local r = i/10
		if i == 0 or i == 10 then
			shapes.pencolor = "white"
		else
			shapes.pencolor = "#999999ff"
		end
		shapes:AddLine{ a = { x = r, y = 0 }, b = { x = r, y = 1 } }
	end
	for i=0,10 do
		local r = i/10
		if i == 0 or i == 10 then
			shapes.pencolor = "white"
		else
			shapes.pencolor = "#999999ff"
		end
		shapes:AddLine{ a = { x = 0, y = r }, b = { x = 1, y = r } }
	end

	shapes.pencolor = "red"
	shapes.thickness = 5

	
	--convert input format to tables.
	for i,p in ipairs(currentValue.points) do
		panel:FireEvent("addPoint", NormalizePoint(p))
	end
	panel:FireEvent("refresh")

	return panel
end


--- A panel suitable for maximizing a dockable panel.
--- @return Panel
function gui.DockablePanelMaximizeButton()
	-- Themed icon button: the "maximizeButton" kind paints the down-arrow on
	-- the inner buttonIcon (tinted @fg so it follows the active scheme) and
	-- the "maximized" class flips it vertically. Hover/press feedback comes
	-- from the shared iconButton chrome rules. width/height stay inline as
	-- layout: the arrow art is 2:1, so the button is wider than it is tall.
	return gui.Button{
		classes = {"maximizeButton"},
		width = 32,
		height = 16,
		halign = "center",
		valign = "top",
		vmargin = 4,

		minimize = function(element)
			element:SetClass("maximized", false)
		end,

		maximize = function(element)
			element:SetClass("maximized", true)
		end,

		press = function(element)
			element:SetClass("maximized", not element:HasClass("maximized"))
			if element:HasClass("maximized") then
				element:FireEventOnParents("maximizeChild", element)
			else
				element:FireEventOnParents("minimizeChild", element)
			end
		end,
	}
end

--- @class NewContentAlertArgs:PanelArgs
--- @field info? any Accepted and ignored (legacy).
--- @field count? number Number shown inside the marker when 2 or more.
--- @field size? number Diameter of the circle, default 10.

--- A panel for alerting to new content.
--- args.count: with a count of 2 or more the marker shows the number
--- inside it (capped at a single digit -- 9); nil, 0, or 1 shows the
--- plain marker. The marker is the same size either way.
--- args.size: diameter of the circle (default 10); the digit scales
--- with it.
--- @param args? NewContentAlertArgs
--- @return Panel
function gui.NewContentAlert(args)
	args = args or {}
	local info = args.info
	args.info = nil

	local count = args.count
	args.count = nil

	local size = args.size or 10
	args.size = nil

	local params = {
		halign = "right",
		valign = "center",
		floating = true,
		width = size,
		height = size,
		bgimage = "panels/square.png",
		--solid red, undoctored by brightness, so the alert reads at a
		--glance against both the dark rail and light panel surfaces.
		bgcolor = "#ee4444",
		cornerRadius = size/2,
		x = 14,
		flow = "none",
	}

	if type(count) == "number" and count > 1 then
		if count > 9 then
			count = 9
		end
		params[1] = gui.Label{
			text = tostring(count),
			fontSize = math.floor(size * 0.9 + 0.5),
			fontWeight = "black",
			color = "white",
			width = "100%",
			height = "auto",
			textAlignment = "center",
			halign = "center",
			valign = "center",
			interactable = false,
			textWrap = false,
		}
	end

	for k,v in pairs(args) do
		params[k] = v
	end


	return gui.Panel(params)
end

--- Counts the entries recorded as novel content for the given content type.
--- @param contentType string
--- @return number
function gui.NovelContentCount(contentType)
	local t = module.GetNovelContent(contentType)
	if t == nil then
		return 0
	end
	local count = 0
	for _ in pairs(t) do
		count = count + 1
	end
	return count
end

--- Clears every entry recorded as novel content for the given content type,
--- retiring the alerts driven by it in one act. Returns the number cleared.
--- The keys are gathered up front rather than removed during the traversal:
--- RemoveNovelContent mutates the table it hands back, and drops the content
--- type entirely once it empties.
--- @param contentType string
--- @return number
function gui.ClearNovelContent(contentType)
	local t = module.GetNovelContent(contentType)
	if t == nil then
		return 0
	end
	local keys = {}
	for k, _ in pairs(t) do
		keys[#keys+1] = k
	end
	for _, k in ipairs(keys) do
		module.RemoveNovelContent(contentType, k)
	end
	return #keys
end

--- Will create a new content alert if the key within the given kind of content has new content. Otherwise returns nil.
--- @param contentType string
--- @param key string
--- @return nil|Panel
function gui.NewContentAlertConditional(contentType, key, args)
	if module.HasNovelContent(contentType, key) then
		return gui.NewContentAlert(args)
	end
	return nil
end

function gui.CurrencyEditor(options)

	options = options or {}

	local resultPanel
	local standard = options.standard or Currency.GetMainCurrencyStandard()
	options.standard = nil

	local currentValue = options.value or {}
	options.value = nil

	local currencyInputs = {}

	local function ReadInputs()
		local newValue = {}
		for currencyid,input in pairs(currencyInputs) do
			local amount = tonumber(input.text)
			if amount == nil then
				input.text = tostring(currentValue[currencyid] or 0)
				amount = currentValue[currencyid]
			end

			if amount ~= 0 then
				newValue[currencyid] = amount
			end
		end

		currentValue = newValue
		resultPanel:FireEvent("change")
	end

	local currencyPanels = {}
	local currencyTable = dmhub.GetTableVisible(Currency.tableName) or {}
	for currencyid,currencyInfo in pairs(currencyTable) do
		if currencyInfo.standard == standard then
			local text = tostring(currentValue[currencyid] or 0)
			local input = gui.Input{
				characterLimit = 7,
				hmargin = 0,
				width = "auto",
				minWidth = 20,
				height = 20,
				fontSize = 16,
				text = text,
				hpad = 4,
				change = function(element)
					ReadInputs()
				end,
			}

			local icon = gui.Panel{
				width = 16,
				height = 16,
				hmargin = 0,
				valign = "center",
				bgimage = currencyInfo.iconid,
				bgcolor = "white",
			}

			local panel = gui.Panel{
				flow = "horizontal",
				width = "auto",
				height = "auto",
				halign = "center",
				hmargin = 2,
				data = {
					ord = -currencyInfo.value
				},

				icon,
				input,
			}

			currencyInputs[currencyid] = input
			currencyPanels[#currencyPanels+1] = panel
		end
	end

	table.sort(currencyPanels, function(a, b) return a.data.ord < b.data.ord end)

	if not options.hideNormalize then
		local normalizeButton = gui.Panel{
			bgimage = "ui-icons/icon-rotate.png",
			width = 16,
			height = 16,
			valign = "center",

			styles = {
				{
					bgcolor = Styles.textColor,
				},
				{
					selectors = {"hover"},
					bgcolor = "white",
				}
			},

			press = function(element)
				ReadInputs()
				local spend = Currency.CalculatePayment(Currency.CalculatePriceInStandard(currentValue, standard), standard, true)
				if spend == nil then
					printf("Could not calculate spend")
					return
				end
				resultPanel.value = spend
			end,
		}

		currencyPanels[#currencyPanels+1] = normalizeButton
	end

	options.hideNormalize = nil

	local args = {
		width = "auto",
		height = "auto",
		children = currencyPanels,
	}

	for k,v in pairs(options) do
		args[k] = v
	end

	resultPanel = gui.Panel(args)


	resultPanel.GetValue = function(element)
		return currentValue
	end
	resultPanel.SetValue = function(element, val, fireevent)

		currentValue = val

		for currencyid,input in pairs(currencyInputs) do
			input.text = tostring(currentValue[currencyid] or 0)
		end

		if fireevent then
			element:FireEvent("change")
		end
	end


	return resultPanel
end

--- @class DiceArgs:PanelArgs
--- @field faces nil|number

--- Creates a user dice panel showing dice styled in the current user's styling.
--- @param params DiceArgs
--- @return Panel
function gui.UserDice(params)
	local faces = params.faces or 20
	params.faces = nil

	local diceStyle = dmhub.GetDiceStyling(dmhub.GetSettingValue("diceequipped"), dmhub.GetSettingValue("playercolor"))

	local args = {
	
		classes = {"clickableIcon", "dice"},
		bgimage = string.format("ui-icons/d%d-filled.png", faces),
		bgcolor = diceStyle.bgcolor,
		saturation = 0.7,
		brightness = 0.4,

		gui.Panel{
			classes = {"dice"},
			interactable = false,
			width = "100%",
			height = "100%",
			bgimage = string.format("ui-icons/d%d.png", faces),
			bgcolor = diceStyle.trimcolor,
		}
	}

	for k,v in pairs(params) do
		args[k] = v
	end

	return gui.Panel(args)

end

local g_LoadingIndicatorStyles = {
	gui.Style{
		selectors = {"dot"},
		width = 8,
		height = 8,
		bgimage = "panels/square.png",
		bgcolor = Styles.textColor,
		cornerRadius = 4,
		valign = "center",
		halign = "center",
	},
	gui.Style{
		selectors = {"dot", "active"},
		transitionTime = 0.1,
		scale = 2,
	},
}

--- Creates a loading indicator panel.
--- @param options PanelArgs
--- @return Panel
function gui.LoadingIndicator(options)
	local children = {}
	for i=1,3 do
		children[#children+1] = gui.Panel{
			classes = {"dot"},
		}
	end
	local n = 1
	local args = {
		children = children,
		width = 64,
		height = 64,
		halign = "center",
		valign = "center",
		flow = "horizontal",
		styles = g_LoadingIndicatorStyles,
		thinkTime = 0.2,
		think = function(element)
			n = n+1
			for i,p in ipairs(children) do
				p:SetClass("active", (n%3) == (i%3))
			end
		end,
	}

	for k,v in pairs(options or {}) do
		args[k] = v
	end

	return gui.Panel(args)
end

--- @class VisibilityPanelArgs:PanelArgs
--- @field visible nil|boolean

--- A button suitable for toggling visibility. Check for the "visible" class being on this panel to check status.
--- @param options VisibilityPanelArgs
--- @return Panel
function gui.VisibilityPanel(options)
	local visible = options.visible
	options.visible = nil

	local args = {
		classes = {"visibilityPanel", cond(visible, "visible")},
		opacity = 0.6,
		width = 16,
		height = 16,
		bgcolor = "white",
		bgimage = cond(visible, "ui-icons/eye.png", "ui-icons/eye-closed.png"),
		visible = function(element, val)
			visible = val
			element.bgimage = cond(visible, "ui-icons/eye.png", "ui-icons/eye-closed.png")
			element:SetClass("visible", visible)
		end,
	}

	for k,v in pairs(options) do
		args[k] = v
	end

	return gui.Panel(args)
end

--- @class DividerArgs:PanelArgs
--- @field layout? nil|"line"|"dot"|"peak"|"v"|"vdot" To style the divider as an MCDM divider
local mcdmLayouts = { line = true, dot = true, peak = true, v = true, vdot = true }

--- @param options DividerArgs
--- @return Panel
--- Create a divider panel with layout aligning with MCDM book design
function gui.MCDMDivider(options)
	options = options or {}
	local layout = options.layout and #options.layout > 0 and options.layout:lower()

	options.layout = nil
	options.bgimage = nil

	local args = {
		classes = {"mcdmDivider"},
		tmargin = 4,
		bmargin = 0,
		height = 1,
		width = "80%",
		halign = "center",
		bgimage = true,
	}

	if layout and mcdmLayouts[layout] then

		for k,v in pairs(options) do
			args[k] = v
		end
		args.height = (args.height and args.height > 1) and args.height or 12
		-- Laid-out dividers default to no top margin, but a caller that asks
		-- for one keeps it: the plain divider's tmargin of 4 is the wrong
		-- default here, not a value to force on everybody.
		args.tmargin = options.tmargin or 0
		args.bgimage = nil
		args.gradient = nil
		args.flow = "horizontal"

		-- Inner panels share the cascade rule via the same class.  If the
		-- caller passed an explicit bgcolor, propagate it inline so it still
		-- wins over the cascade.
		local innerBgcolor = options.bgcolor
		local leftPanel = gui.Panel{
			classes = {"mcdmDivider"},
			height = args.height,
			width = "50%-" .. math.floor(args.height/2),
			halign = "right",
			valign = "center",
			pad = 0,
			margin = 0,
			bgimage = mod.images.line,
			bgcolor = innerBgcolor,
		}
		local midPanel = gui.Panel{
			classes = {"mcdmDivider"},
			height = args.height,
			width = args.height,
			halign = "center",
			valign = "center",
			pad = 0,
			margin = 0,
			bgimage = mod.images[layout],
			bgcolor = innerBgcolor,
		}
		local rightPanel = gui.Panel{
			classes = {"mcdmDivider"},
			height = args.height,
			width = "50%-" .. math.floor(args.height/2),
			halign = "left",
			valign = "center",
			pad = 0,
			margin = 0,
			bgimage = mod.images.line,
			bgcolor = innerBgcolor,
		}

		args.children = {
			leftPanel, midPanel, rightPanel,
		}

		return gui.Panel(args)
	end

	for k,v in pairs(options) do
		args[k] = v
	end

	return gui.Panel(args)

end

--- Create a divider panel.
--- @param options DividerArgs
--- @return Panel
function gui.Divider(options)
	options = options or {}

	local layout = options.layout and #options.layout > 0 and options.layout:lower()
	if layout and mcdmLayouts[layout] then
		return gui.MCDMDivider(options)
	end
	options.layout = nil

	local args = {
		tmargin = 4,
		bmargin = 0,
		height = 1,
		width = "80%",
		halign = "center",
		bgimage = "panels/square.png",
		bgcolor = Styles.textColor,
		gradient = Styles.horizontalGradient,
	}

	for k,v in pairs(options) do
		args[k] = v
	end

	return gui.Panel(args)
end

--should have Styles.TriggerStyles present to use this.
function gui.TriggerPanel(args)
    local width = args.width or 32
    local height = args.height or 32
    local type = args.type
    args.type = nil

    args.classes = args.classes or {}

    args.classes[#args.classes+1] = "triggeredActionPanel"

    local params = {
        bgimage = true,
        text = "!",
        width = width,
        height = height,
        cornerRadius = width/5,
        color = Styles.Triggers.textColor,
        fontSize = width,
    }

    for k,v in pairs(args) do
        params[k] = v
    end

    return gui.Label(params)
end