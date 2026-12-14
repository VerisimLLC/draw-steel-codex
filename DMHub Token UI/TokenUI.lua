local mod = dmhub.GetModLoading()

--since we are loading up our token ui make sure any previously running token UI's get destroyed
--so we can reload with our brand new token ui.
dmhub.InvalidateTokenUI()

TokenUI = {}

local g_menuGradient = gui.Gradient{
    point_a = {x = 0, y = 0},
    point_b = {x = 1, y = 1},
    stops = {
        {
            position = 0,
            color = "#060606",
        },
        {
            position = 1,
            color = "#3c3c3c",
        },
    },
}

--- @class TokenHud: Hud
--- @field new fun(o?: table): TokenHud
TokenHud = RegisterGameType("TokenHud", "Hud")

local RadialStyles = {
	gui.Style{
		flow = 'none',
		height = 8,
		width = 8,
		halign = 'center',
		valign = 'center',
		bgcolor = 'white',
	},
	gui.Style{
		selectors = {'radial-menu-item'},
		width = 50,
		height = 50,
        bgimage = "panels/square.png",
        bgcolor = "white",
        cornerRadius = 25,
        gradient = g_menuGradient,
        borderWidth = 1.2,
        borderColor = Styles.textColor,
	},
	gui.Style{
		selectors = {'radial-menu-icon'},
		width = 60,
		height = 60,
	},
	gui.Style{
		selectors = {'radial-menu-item', 'hover'},
		brightness = 1.2,
		scale = 1.1,
		transitionTime = 0.1,
	},
	gui.Style{
		selectors = {'radial-menu-item', 'press'},
		brightness = 0.8,
		scale = 1.1,
		transitionTime = 0.05,
	},
	gui.Style{
		selectors = {'radial-menu-item', 'selected'},
		brightness = 1.8,
	},
	gui.Style{
		selectors = {'radial-menu-icon', 'hover'},
		brightness = 1.2,
		transitionTime = 0.1,
	},
	gui.Style{
		selectors = {'radial-menu-icon', 'press'},
		brightness = 0.8,
		transitionTime = 0.05,
	},
    --use this if we want the menu items to fade in
	--gui.Style{
	--	selectors = {"create"},
	--	transitionTime = 0.2,
	--	opacity = 0,
	--},

}

--Modal dialog letting a player rename a monster (gated behind the "players_rename_monsters"
--game setting). The new name is applied to every instance of the monster on the map and
--remembered as a playerName on the bestiary entry for future spawns. closeDialog() is
--called to dismiss the dialog. See monster.RenameMonsterType in Monster.lua.
local function CreateRenameMonsterDialog(token, closeDialog)
    local monsterType = token.properties:try_get("monster_type")
    local currentName = token.properties:try_get("playerName") or monsterType or ""
    local pendingName = currentName

    local function Commit()
        closeDialog()
        monster.RenameMonsterType(monsterType, pendingName)
    end

    return gui.Panel{
        bgimage = "panels/square.png",
        bgcolor = "#111111f0",
        borderWidth = 2,
        borderColor = Styles.textColor,
        cornerRadius = 8,
        width = 300,
        height = 150,
        halign = "center",
        valign = "center",
        flow = "vertical",
        pad = 16,
        borderBox = true,
        captureEscape = true,
        escapePriority = EscapePriority.CANCEL_TOKEN_MENU,
        escape = function()
            closeDialog()
        end,
        children = {
            gui.Label{
                text = "Rename Monster",
                fontSize = 20,
                bold = true,
                color = Styles.textColor,
                width = "100%",
                height = "auto",
                halign = "center",
                valign = "top",
            },
            gui.Input{
                text = currentName,
                lineType = "SingleLine",
                characterLimit = 32,
                selectAllOnFocus = true,
                width = "100%",
                height = 28,
                fontSize = 16,
                vmargin = 12,
                change = function(element)
                    pendingName = element.text
                end,
                submit = function(element)
                    pendingName = element.text
                    Commit()
                end,
            },
            gui.Panel{
                flow = "horizontal",
                width = "auto",
                height = "auto",
                halign = "center",
                valign = "bottom",
                children = {
                    gui.PrettyButton{
                        text = "Cancel",
                        width = 110,
                        height = 32,
                        fontSize = 16,
                        hmargin = 6,
                        click = function()
                            closeDialog()
                        end,
                    },
                    gui.PrettyButton{
                        text = "Rename",
                        width = 110,
                        height = 32,
                        fontSize = 16,
                        hmargin = 6,
                        click = function()
                            Commit()
                        end,
                    },
                },
            },
        },
    }
end

local g_statusBarRegistry = {}

TokenUI.RegisterStatusBar = function(args)
	g_statusBarRegistry[args.id] = args
end

TokenUI.ClearStatusBar = function(id)
	g_statusBarRegistry[id] = nil
end

TokenUI.ClearAllStatusBars = function()
	g_statusBarRegistry = {}
end

--Handlers that get first refusal on a click on a token (after targeting clicks).
--fn(token, isselected) returns true to consume the click. Registered by id so a
--reload replaces rather than duplicates.
local g_clickHandlers = {}

TokenUI.RegisterClickHandler = function(id, fn)
	g_clickHandlers[id] = fn
end

local function BoolOrFunction(val)
	if type(val) == "function" then
		return val()
	else
		return val
	end
end

local function ShouldShowElement(token, v)
	local show = nil

	if show == nil and v.showToGM ~= nil and dmhub.isDM then
		show = BoolOrFunction(v.showToGM)
	end

	if show == nil and v.showToController ~= nil and token.canControl then
		show = BoolOrFunction(v.showToController)
	end

	if show == nil and v.showToFriends ~= nil and token.isFriendOfPlayer then
		show = BoolOrFunction(v.showToFriends)
	end

	if show == nil and v.showToEnemies ~= nil and dmhub.isDM == false and (not token.isFriendOfPlayer) then
		show = BoolOrFunction(v.showToEnemies)
	end

	if show == nil and v.showToAll ~= nil then
		show = BoolOrFunction(v.showToAll)
	end

	return show
end

local function CalculateStatusBars(token)
	local bars = {}

	if token.properties == nil then
		return bars
	end

	for k,v in pairs(g_statusBarRegistry) do

		if ShouldShowElement(token, v) and (v.Filter == nil or v.Filter(token.properties)) then
			local bar = v.Calculate(token.properties, token)
			if bar ~= nil then
				bar.base = v
				bars[#bars+1] = bar
			end
		end
	end

	if #bars > 1 then
		table.sort(bars, function(a,b) return (a.order or 0) < (b.order or 0) end)
	end

	return bars
end


local g_statusIconRegistry = {}

TokenUI.RegisterIcon = function(args)
	g_statusIconRegistry[args.id] = args
end

TokenUI.ClearIcon = function(id)
	g_statusIconRegistry[id] = nil
end

TokenUI.ClearAllIcons = function()
	g_statusIconRegistry = {}
end

local CalculateStatusIcons = function(token)
	local result = {}
	if token.invisibleToPlayers then
		--tokens pending placement in a tweak-placement flow (see
		--AbilityTweakCreaturePlacement.lua) are temporarily hidden from players;
		--they show a centered move icon instead of the hidden-from-players eye.
		local tweaker = rawget(_G, "CreaturePlacementTweaker")
		if tweaker == nil or not tweaker.IsPending(token) then
			result[#result+1] = { id = "invisible", icon = "ui-icons/eye.png" }
		end
	end

	if token.properties ~= nil and token.properties:IsDown() then
		--dead tokens don't show any more icons.
		return result
	end

    if token.isObject then
        --objects don't show any icons other than invisible?
        return result
    end

	--iterate over all of our icon calculations and see which ones apply.
	if token.properties ~= nil then
		for k,v in pairs(g_statusIconRegistry) do
			if ShouldShowElement(token, v) then
				if v.Calculate ~= nil then
					local res = v.Calculate(token.properties)
					if res ~= nil then
						result[#result+1] = res
					end

				elseif v.Filter ~= nil and v.Filter(token.properties) then
					local icon = v.icon
					result[#result+1] = { id = k, icon = icon, style = v.style, hoverText = v.hoverText }
				end
			end
		end
	end

--  Just have light status shown by accessories.
--	if token.properties ~= nil and token.properties:IsUsingLight() then 		
--		result[#result+1] = { id = "light", icon = "ui-icons/slot-light.png" }
--	end


	if token.properties ~= nil then
		local effectsMap = {}
		local ongoingEffectsTable = dmhub.GetTable("characterOngoingEffects") or {}
		local conditionsTable = dmhub.GetTable(CharacterCondition.tableName) or {}
		for i,cond in ipairs(token.properties:ActiveOngoingEffects()) do
			if effectsMap[cond.ongoingEffectid] ~= nil then
				local entry = effectsMap[cond.ongoingEffectid]
				entry.quantity = (entry.quantity or 1) + 1
			else
				local casterid = nil
				local hoverText = "test"
                local statusText = nil
				local ongoingEffectInfo = ongoingEffectsTable[cond.ongoingEffectid]
				if ongoingEffectInfo ~= nil and ongoingEffectInfo.statusEffect and (not ongoingEffectInfo.hiddenOnToken) and ((not ongoingEffectInfo.hiddenFromEnemies) or token.isFriendOfPlayer or token.canControl or (dmhub.isDM and dmhub.tokenVision == nil and dmhub.tokensLoggedInAs == nil)) then
					local casterInfo = cond:try_get("casterInfo")
					local condInfo = conditionsTable[ongoingEffectInfo.condition]
                    if condInfo ~= nil then
                        statusText = condInfo.name
                    end

                    --Effects with no linked condition still know their caster
                    --(casterInfo is recorded on the instance either way); carry
                    --the id so the hover highlight-line and threat detection
                    --(e.g. the Director overview's red rings) work for them too.
                    if casterInfo ~= nil and casterInfo.tokenid ~= nil and dmhub.GetTokenById(casterInfo.tokenid) ~= nil then
                        casterid = casterInfo.tokenid
                    end

					--Rules text first, caster appended -- the caster used to replace the rules.
					local title = ongoingEffectInfo.name
					if condInfo ~= nil then
						title = condInfo.name
					end

					local stacksText = ""
					if ongoingEffectInfo.stackable and cond.stacks > 1 then
						stacksText = string.format(" (%d)", cond.stacks)
					end

					local descText = CharacterOngoingEffect.GetDisplayDescription(ongoingEffectInfo)
					if descText ~= "" then
						hoverText = string.format("%s%s: %s", title, stacksText, descText)
					else
						hoverText = string.format("%s%s", title, stacksText)
					end

					if condInfo ~= nil and casterInfo ~= nil and casterInfo.tokenid ~= nil then
						local casterToken = dmhub.GetTokenById(casterInfo.tokenid)
						if casterToken ~= nil then
							hoverText = string.format("%s\n\nInflicted by %s", hoverText, casterToken.description)
						end
					end

                    if rawget(cond, "sourceDescription") ~= nil and cond.sourceDescription ~= "" then
                        hoverText = hoverText .. "\n\n" .. cond.sourceDescription
                    end

					result[#result+1] = {
						id = cond.ongoingEffectid,
						icon = ongoingEffectInfo:GetDisplayIcon(),
						style = ongoingEffectInfo:GetDisplayDisplay(),
                        statusText = statusText,
						hoverText = hoverText,
						statusIcon = true,
						casterid = casterid,
                        casterSet = cond:try_get("casterSet"),
					}

					effectsMap[cond.ongoingEffectid] = result[#result]
				end
			end
		end

		token.properties:FillCalculatedStatusIcons(result)
	end

	return result
end

--Exposed so other surfaces can show EXACTLY the status icons the token HUD
--shows (conditions, ongoing effects, registered status icons), with the same
--icon / style / hoverText / statusText / casterid per entry - e.g. the
--Director's multi-monster overview footer. Read-only; returns a fresh list.
TokenUI.CalculateStatusIcons = CalculateStatusIcons

--- The font a creature's words are drawn in for the local viewer: nil (the normal
--- font) when they can read the language, else that language's unreadable font.
--- The Director and the creature's controller can always read it.
--- @param token CharacterToken The creature speaking.
--- @param langid nil|string The language spoken; nil when it has none.
--- @return nil|string
function TokenUI.SpeechFontFace(token, langid)
    if dmhub.isDM or token.canControl or langid == nil or creature.g_languagesKnownLocally[langid] then
        return nil
    end
    return Language.UnreadableFontForId(langid)
end

--- A speech bubble that types its text out letter by letter, stays a few
--- seconds (longer for longer text), then fades and removes itself. Shown over
--- a creature's token when it talks, and beside its hero card (EotwHeroCard).
--- It rises from (0, fromY) to (toX, toY) as it appears. Every argument but
--- text is optional; the defaults are the token's: fromY -10, toX 30, toY -50,
--- maxWidth 180, fontSize 20, halign "center".
--- @param args {text: string, fontFace: nil|string, halign: nil|string, valign: nil|string, fromY: nil|number, toX: nil|number, toY: nil|number, maxWidth: nil|number, fontSize: nil|number}
--- @return Panel
function TokenUI.CreateSpeechBalloon(args)
    local text = args.text
    local nchars = 0
    local ndelay = 0

    local speechBalloon = gui.Label{
        interactable = false,
        styles = {
            {
                opacity = 0,
                y = args.fromY or -10,
                scale = 0.5,
                color = "#ffffff00",
            },

            {
                selectors = {"fade"},
                transitionTime = 0.2,
                opacity = 0,
                color = "#ffffff00",
            },
            {
                selectors = {"fadein"},
                transitionTime = 0.4,
                opacity = 1,
                y = args.toY or -50,
                x = args.toX or 30,
                scale = 1,
                color = "#ffffffff",
            },
        },
        beveledcorners = true,
        bgimage = true,
        borderWidth = 4,
        borderColor = "black",
        cornerRadius = {x1 = 14, y1 = 8, x2 = 14, y2 = 8},
        bgcolor = "#000000cc",
        floating = true,
        text = string.format("<alpha=#00>%s", text),
        fontFace = args.fontFace,
        width = "auto",
        height = "auto",
        maxWidth = args.maxWidth or 180,
        fontSize = args.fontSize or 20,
        halign = args.halign or "center",
        valign = args.valign,
        pad = 8,
        create = function(element)
            element:SetClass("fadein", true)
            element:ScheduleEvent("beginAnimating", 0.3)
        end,
        beginAnimating = function(element)
            element.thinkTime = 0.03
        end,
        think = function(element)
            if ndelay > 0 then
                ndelay = ndelay - 1
                return
            end

            if nchars < #text then
                local c = string.sub(text, nchars, nchars)
                nchars = nchars + 1
                local prefix = string.sub(text, 1, nchars)
                local suffix = string.sub(text, nchars+1)
                element.text = string.format("%s<alpha=#00>%s", prefix, suffix)

                if c == '.' or c == '!' or c == '?' then
                    ndelay = 4
                elseif c == ',' then
                    ndelay = 2
                end
            else
                element.thinkTime = nil
            end
        end,
        fade = function(element)
            element:SetClass("fade", true)
            element:ScheduleEvent("die", 0.5)
        end,
        die = function(element)
            element:DestroySelf()
        end,
    }

    speechBalloon:ScheduleEvent("fade", 3 + #text * 0.03)
    return speechBalloon
end


local g_animationStyles = {

	gui.Style{
		classes = {"animatedItem"},
		brightness = 5,
		opacity = 0,
		scale = 1.5,
		bgcolor = "white",
		width = 40,
		height = 40,
	},
	gui.Style{
		classes = {"animatedItem", "fadein"},
		transitionTime = 0.6,
		easing = "easeInCubic",
		y = -80,
	},
	gui.Style{
		classes = {"animatedItem", "~fadein"},
		brightness = 1,
		opacity = 1,
		transitionTime = 0.3,
	},
	gui.Style{
		classes = {"animatedItem", "disappear"},
		opacity = 0,
		transitionTime = 0.25,
		scale = 0.1,
	},

	--loseItem: the giveItem float in reverse. Starts resting on the token,
	--then drifts up while fading and shrinking away.
	gui.Style{
		classes = {"animatedItemLose"},
		opacity = 1,
		scale = 1,
		bgcolor = "white",
		width = 40,
		height = 40,
	},
	gui.Style{
		classes = {"animatedItemLose", "leave"},
		transitionTime = 0.6,
		easing = "easeOutCubic",
		opacity = 0,
		brightness = 5,
		scale = 1.5,
		y = -80,
	},

	gui.Style{
		classes = {"refreshResource"},
		opacity = 0,
		bgcolor = "white",
		width = 32,
		height = 32,
	},
	gui.Style{
		classes = {"refreshResource", "fadein"},
		transitionTime = 0.6,
		easing = "easeInCubic",
		y = -80,
	},
	gui.Style{
		classes = {"refreshResource", "~fadein"},
		brightness = 1,
		opacity = 1,
		transitionTime = 0.3,
	},
	gui.Style{
		classes = {"refreshResource", "disappear"},
		opacity = 0,
		transitionTime = 0.25,
	},
	
	gui.Style{
		classes = {"consumeResource"},
		opacity = 1,
		bgcolor = "white",
		width = 32,
		height = 32,
	},
	gui.Style{
		classes = {"consumeResource", "fadein"},
		transitionTime = 0.6,
		easing = "easeInCubic",
	},
	gui.Style{
		classes = {"consumeResource", "~fadein"},
		brightness = 1,
		opacity = 0,
		y = -80,
		transitionTime = 0.3,
	},
}

local g_statusPanelStyles = {
	gui.Style{
		selectors = {"statusPanel"},
		wrap = true,
	},
	gui.Style{
		hmargin = 0,
		vmargin = 0,
		halign = "center",
		valign = "center",
		width = "80%",
		height = "80%",
		flow = "horizontal",
		bgcolor = "white",
	},

	gui.Style{
		selectors = {"status-icon"},
		width = 24,
		height = 24,
		halign = "right",
		valign = "top",
		hmargin = 0,
	},

	gui.Style{
		selectors = {"status-icon", "small"},
		width = 14,
		height = 14,
	},

	gui.Style{
		selectors = {"status-icon", "create"},
		transitionTime = 0.3,
		brightness = 2,
		scale = 2,
		opacity = 0,
	},

	gui.Style{
		selectors = {"status-icon", "interactive", "hover"},
		brightness = 1.5,
	},

	gui.Style{
		selectors = {"main-status-icon"},
		width = 70,
		height = 70,
		opacity = 1,
		halign = "center",
		valign = "center",
	},
	
	gui.Style{
		selectors = {"main-status-icon", "create"},
		transitionTime = 0.5,
		brightness = 2,
		scale = 2,
		opacity = 0,
	},
	gui.Style{
		selectors = {"death-saving-throw-status-icon"},
		blend = 'add',
		width = 24,
		height = 24,
		halign = "center",
		valign = "center",
		brightness = 2,
	},
	gui.Style{
		selectors = {"death-saving-throw-status-icon", "success"},
		y = -20,
	},
	gui.Style{
		selectors = {"death-saving-throw-status-icon", "failure"},
		y = 20,
	},
	gui.Style{
		selectors = {"death-saving-throw-status-icon", "create"},
		transitionTime = 1,
		brightness = 8,
		scale = 4,
		opacity = 1,
	},
}

local g_RegisteredPanels = {}

TokenHud.RegisterPanel = function(info)
	local index = #g_RegisteredPanels+1

	for i,entry in ipairs(g_RegisteredPanels) do
		if entry.id == info.id then
			index = i
			break
		end
	end

	g_RegisteredPanels[index] = info

	table.sort(g_RegisteredPanels, function(a,b) return (a.ord or 0) < (b.ord or 0) end)
end

TokenHud.RegisterPanel{
	id = "nameLabel",
	create = function(token, sharedInfo)
        if token.isObject then
            return nil
        end
	
		return gui.Panel{
			interactable = false,

			valign = "bottom",
			halign = "center",
			width = 120,
			height = 40,

			gui.Label{
				bgimage = "panels/square.png",
				bgcolor = "#000000ff",
				borderColor = "#000000ff",
				borderFade = true,
				borderWidth = 16,
				hpad = 16,
				vpad = 8,
				text = '',
				interactable = false,
				fontSize = 18,
				minFontSize = 8,
				maxWidth = 120,
				wrap = false,
				textWrap = false,
				width = "auto",
				height = "auto",
				y = 4,
				color = 'white',
				halign = 'center',
				valign = 'bottom',
				textAlignment = 'center',
				brightness = 1,
				italics = false,
				events = {
					refresh = function(element)
						if token.properties ~= nil and (token.canControl or not token.namePrivate) then
							element.selfStyle.color = token.playerColor
							element.selfStyle.italics = token.namePrivate
							element.selfStyle.brightness = cond(token.namePrivate, 0.8, 1)
							element.text = token:GetNameMaxLength(30)
						else
							element.text = ''
						end
					end,
				},
			},
		}

	end,
}


TokenHud.RegisterPanel{
	id = "statusPanel",
	create = function(token, sharedInfo)

        if token.isObject and (not token.isAttackableObject) then
            --non-attackable objects don't show any status.
            return nil
        end

		local damagePendingPanel = nil

        local m_firstTime = true
		local saddleLockIcon = nil
		local deadIcon = nil
		local statusIcons = {}

		local statusBarPanels = {}

		--status bars may name game-data paths they depend on (a string, a
		--list, or a function returning either); the status panel monitors
		--them all and refreshes when any changes, so a bar can react to
		--shared documents and not only to the token itself.
		local monitorPaths = {}
		for _,v in pairs(g_statusBarRegistry) do
			local paths = v.monitorGame
			if type(paths) == "function" then
				paths = paths()
			end
			if type(paths) == "string" then
				monitorPaths[#monitorPaths+1] = paths
			elseif type(paths) == "table" then
				for _,path in ipairs(paths) do
					monitorPaths[#monitorPaths+1] = path
				end
			end
		end

		local statusPanel = gui.Panel{
			id = 'StatusPanel',
			classes = {"statusPanel"},
			styles = g_statusPanelStyles,
			blocksGameInteraction = false,

			monitorGame = cond(#monitorPaths > 0, monitorPaths, nil),
			monitorGameEvent = "refresh",

			events = {
				think = function(element)
					element:FireEvent("refresh")
				end,

				refresh = function(element)
                    if token == nil or (not token.valid) then
                        return
                    end

					local children = {}

					local statusBars = CalculateStatusBars(token)
					local newStatusBarPanels = {}

					for _,bar in ipairs(statusBars) do
						local panel = statusBarPanels[bar.base.id] or gui.Panel{
							interactable = false,
							width = "85%",
							halign = "center",
							height = 12,
							vmargin = 0,
                            valign = "bottom",
							floating = true,
							--bars normally sit at y=14; a registration can set its own
							--y (via base.y) to stack a second bar without overlapping.
							y = bar.base.y or 14,
							update = function(element, barInfo)
								element.selfStyle.height = barInfo.height or barInfo.base.height or 12
							end,

							data = {
								val = nil,
							},
							gui.Panel{
								interactable = false,
								flow = "horizontal",
								width = "100%",
								height = "100%",
								bgimage = "panels/square.png",
								bgcolor = "black",
								update = function(element, barInfo)
									element.selfStyle.bgcolor = barInfo.base.emptyColor or "black"

									local w = barInfo.width or barInfo.base.width
									if w ~= nil then
										element.selfStyle.width = string.format("%f%%", w*100)
									end

								end,

								--the fill.
								gui.Panel{
									interactable = false,
									data = {
										prevTime = nil,
										prevValue = nil,
										value = nil,
										colorTable = nil,
										
									},
									width = "100%",
									height = "100%",
									halign = "left",
									valign = "center",
									bgimage = "panels/square.png",
									update = function(element, barInfo)
										if barInfo.max <= 0 then
											return
										end

                                        local max = (barInfo.max + (barInfo.temp or 0))

										local percent = barInfo.value/max
										element.data.value = percent
                                        element.data.rawValue = barInfo.value/barInfo.max
										element.data.prevTime = dmhub.Time()
										local seek = barInfo.seek or barInfo.base.seek
										if seek == nil then
											element.data.seek = nil
										else
											element.data.seek = seek/max
										end

										local col = barInfo.fillColor or barInfo.base.fillColor or "green"
										if type(col) == "table" then
											element.data.colorTable = col
										else
											element.selfStyle.bgcolor = col
											element.data.colorTable = nil
										end

										element:FireEvent("updateFill")
									end,

									updateFill = function(element)
										if element.data.prevValue == nil or element.data.seek == nil or element.data.prevTime == nil then
											element.selfStyle.width = string.format("%f%%", element.data.value*100)
											element.data.prevValue = element.data.value
										else
											local t = dmhub.Time()
											local deltaTime = t - element.data.prevTime
											element.data.prevTime = t

											local totalDelta = math.abs(element.data.prevValue - element.data.value)

											if totalDelta > 0 and (element.data.seek <= 0 or totalDelta/element.data.seek > 3) then
												--make sure seeking never takes longer than 3 seconds.
												element.data.seek = totalDelta/3
											end

											local delta = deltaTime * element.data.seek

											if totalDelta < delta then
												element.data.prevValue = element.data.value
											elseif element.data.prevValue < element.data.value then
												element.data.prevValue = element.data.prevValue + delta
												element:ScheduleEvent("updateFill", 0.01)
											else
												element.data.prevValue = element.data.prevValue - delta
												element:ScheduleEvent("updateFill", 0.01)
											end

											element.selfStyle.width = string.format("%f%%", element.data.prevValue*100)
										end

										if element.data.colorTable ~= nil then
											for i,entry in ipairs(element.data.colorTable) do
												if entry.value == nil or element.data.rawValue >= entry.value then
													element.selfStyle.bgcolor = entry.color

													if entry.gradient ~= nil then
														element.selfStyle.gradient = entry.gradient
													end
													break
												end
											end
										end
									end,
								},

								--the temporary.
								gui.Panel{
									interactable = false,
									data = {
										prevTime = nil,
										prevValue = nil,
										value = nil,
										colorTable = nil,
									},
									width = "0%",
									height = "100%",
									halign = "left",
									valign = "center",
									bgimage = "panels/square.png",
									update = function(element, barInfo)
										if barInfo.temp == nil or barInfo.temp <= 0 then
                                            element.selfStyle.width = "0%"
											return
										end

                                        local max = (barInfo.max + (barInfo.temp or 0))

										local percent = barInfo.temp/max
										element.data.value = percent
										element.data.prevTime = dmhub.Time()
										local seek = barInfo.seek or barInfo.base.seek
										if seek == nil then
											element.data.seek = nil
										else
											element.data.seek = seek/max
										end

										local col = barInfo.tempColor or barInfo.base.tempColor
										if type(col) == "table" then
											element.data.colorTable = col
										else
											element.selfStyle.bgcolor = col
											element.data.colorTable = nil
										end

										element:FireEvent("updateFill")
									end,

									updateFill = function(element)
										if element.data.prevValue == nil or element.data.seek == nil or element.data.prevTime == nil then
											element.selfStyle.width = string.format("%f%%", element.data.value*100)
											element.data.prevValue = element.data.value
										else
											local t = dmhub.Time()
											local deltaTime = t - element.data.prevTime
											element.data.prevTime = t

											local totalDelta = math.abs(element.data.prevValue - element.data.value)

											if totalDelta > 0 and (element.data.seek <= 0 or totalDelta/element.data.seek > 3) then
												--make sure seeking never takes longer than 3 seconds.
												element.data.seek = totalDelta/3
											end

											local delta = deltaTime * element.data.seek

											if totalDelta < delta then
												element.data.prevValue = element.data.value
											elseif element.data.prevValue < element.data.value then
												element.data.prevValue = element.data.prevValue + delta
												element:ScheduleEvent("updateFill", 0.01)
											else
												element.data.prevValue = element.data.prevValue - delta
												element:ScheduleEvent("updateFill", 0.01)
											end

											element.selfStyle.width = string.format("%f%%", element.data.prevValue*100)
										end

										if element.data.colorTable ~= nil then
											for i,entry in ipairs(element.data.colorTable) do
												if entry.value == nil or element.data.prevValue >= entry.value then
													element.selfStyle.bgcolor = entry.color

													if entry.gradient ~= nil then
														element.selfStyle.gradient = entry.gradient
													end
													break
												end
											end
										end
									end,
                                },

								gui.Label{
                                    floating = true,
                                    interactable = false,
									fontSize = 8,
									width = "auto",
									height = "auto",
									color = "white",
									halign = "center",
									valign = "center",
									update = function(element, barInfo)
                                        if barInfo.text or barInfo.base.text then
                                            element.text = barInfo.text or barInfo.base.text
                                        else
											local showAs = (token.canControl or token.isFriendOfPlayer) and "val" or barInfo.showAs or "bar"
											--"bar" mode shows no number; clear it so text from an earlier mode does not linger.
											element.text = ""
											if (barInfo.temp or 0) > 0 then
												if showAs == "pct" then
													if barInfo.max and barInfo.max ~= 0 then
														element.text = string.format("%d%%", round(100 * ((barInfo.value + barInfo.temp) / barInfo.max)))
													else
														element.text = "div/0"
													end
												elseif showAs == "val" then
													element.text = string.format("%d+%d / %d", round(barInfo.value), round(barInfo.temp), round(barInfo.max))
												end
											else
												if showAs == "pct" then
													if barInfo.max and barInfo.max ~= 0 then
														element.text = string.format("%d%%", round(100 * (barInfo.value / barInfo.max)))
													else
														element.text = "div/0"
													end
												elseif showAs == "val" then
													element.text = string.format("%d / %d", round(barInfo.value), round(barInfo.max))
												end
											end
										end
									end,
								}
							},
						}

						if panel.data and not dmhub.DeepEqual(panel.data.val, bar) then
							panel:FireEventTree("update", bar)
							panel.data.val = bar
						end

						newStatusBarPanels[bar.base.id] = panel
						children[#children+1] = panel
					end

					statusBarPanels = newStatusBarPanels

                    local firstTime = m_firstTime
                    m_firstTime = false

					local newStatusIcons = {}
					local icons = CalculateStatusIcons(token)
					local hasStatusIcons = false
					for i,icon in ipairs(icons) do
                        local iconPanel
                        local iconPanelNew = statusIcons[icon.id] == nil
						iconPanel = statusIcons[icon.id] or gui.Panel{
							bgimage = icon.icon,
							classes = {'status-icon'},
							interactable = (icon.hoverText ~= nil or icon.hasAltitude),
							blocksGameInteraction = false,
                            hoverCursor = icon.hoverCursor,
							selfStyle = icon.style,
                            draggable = icon.draggable,
                            beginDrag = icon.beginDrag,
                            click = icon.click,
							data = {
								quantity = 1,
								highlight = nil,
								casteridSet = nil,
							},
							initialize = function(element)

								if icon.hasAltitude then
									element.children = {
										gui.Label{
                                            interactable = false,
											width = "100%",
											height = "100%",
											bold = true,
                                            y = icon.yadjust or 0,
											fontSize = 12,
											color = "black",
											textAlignment = "center",
											textOutlineWidth = 0.1,
											textOutlineColor = "white",
											monitorGame = token.monitorPath,
											refreshGame = function(element)
												element:FireEvent("refreshAltitude")
											end,
											refreshAltitude = function(element)
												element.text = string.format("%d", token.floorAltitude)
                                                if icon.hideAtZeroAltitude then
                                                    iconPanel:SetClass("collapsed", token.floorAltitude == 0)
                                                end
											end,
										},
									}
								end
							end,
							linger = function(element)
								local hoverText = icon.hoverText
								if type(hoverText) == "function" and token ~= nil and token.valid and token.properties ~= nil then
									hoverText = hoverText(token.properties)
								end
								if hoverText ~= nil then
									gui.Tooltip{text = hoverText, valign = "top",}(element)
                                elseif icon.hasAltitude and token ~= nil and token.valid then
                                    local movetype = token.properties:CurrentMoveTypeInfo()
                                    if movetype ~= nil and movetype.verb then
                                        local altText = string.format("%s at altitude %d", movetype.verb, token.floorAltitude)
									    gui.Tooltip{text = altText, valign = "top",}(element)
                                    end
								end
							end,
							hover = function(element)
                                element:FireEvent("dehover") --get rid of any previous highlights just in case

                                if element.data.bondid ~= nil then
                                    --this icon has a 'bond' to several other creatures.
                                    local tokens = creature.GetTokensWithBoundOngoingEffect(element.data.bondid)
                                    for i,tok in ipairs(tokens) do
                                        --As for the caster lines below: no line to a creature this viewer can't see.
                                        if tok ~= nil and tok.valid and tok.charid ~= token.charid and (dmhub.isDM or tok.canSee) then
                                            local casterPos = token.pos
                                            if casterPos ~= nil then
                                                element.data.highlight = element.data.highlight or {}
                                                element.data.highlight[#element.data.highlight+1] = dmhub.HighlightLine{
                                                    color = "red",
                                                    a = casterPos,
                                                    b = tok.pos,
                                                }
                                            end
                                        end
                                    end
                                end

                                for casterid,_ in pairs(element.data.casteridSet or {}) do
									local caster = dmhub.GetTokenById(casterid)
									--A line to a caster this viewer can't see (hidden, or out of
									--sight) would point straight at where it is.
									if caster ~= nil and (dmhub.isDM or caster.canSee) then
										local casterPos = caster.pos
										if casterPos ~= nil then
                                            element.data.highlight = element.data.highlight or {}
											element.data.highlight[#element.data.highlight+1] = dmhub.HighlightLine{
												color = "red",
												a = casterPos,
												b = token.pos,
											}
										end
									end
                                end
							end,
							dehover = function(element)
                                for i,highlight in ipairs(element.data.highlight or {}) do
                                    highlight:Destroy()
                                end
                                element.data.highlight = nil
							end,
						}

                        if iconPanelNew then
                            iconPanel:FireEvent("initialize")
                        end

                        iconPanel.data.icon = icon

                        if iconPanelNew and icon.statusText and not firstTime then
                            token.properties:PlayAnimation(token, {
                                animType = "statusCreate",
                                info = icon,
                            })
                        end

						if icon.hasAltitude then
							iconPanel:FireEventTree("refreshAltitude")
						end

						element.data.hoverText = icon.hoverText

                        --a caster set (casterTracking "set") lists every caster, so it wins over
                        --casterid, which is only the most recent one.
                        if icon.casterSet ~= nil then
                            iconPanel.data.casteridSet = icon.casterSet
                        elseif icon.casterid ~= nil then
						    iconPanel.data.casteridSet = {[icon.casterid] = true}
                        else
                            iconPanel.data.casteridSet = nil
                        end

                        iconPanel.data.bondid = icon.bondid

						iconPanel:SetClass("small", #icons >= 4)

						newStatusIcons[icon.id] = iconPanel

						if icon.quantity ~= iconPanel.data.quantity then

							iconPanel.data.quantity = icon.quantity
						end

						if icon.statusIcon then
							hasStatusIcons = true
						end

						children[#children+1] = newStatusIcons[icon.id]
					end

					if hasStatusIcons then
						--while we have status icons displayed, refresh every 6 seconds to recalculate them.
						element.thinkTime = 6
					else
						element.thinkTime = nil
					end

					--if we are mounted, show an icon for if we are locked into our saddle.
					if token.mountedOn ~= nil and token.canControl then
						if saddleLockIcon == nil then
							local isUnlocked = false
							saddleLockIcon = gui.Panel{
								idprefix = "saddleLock",
								floating = true,
								halign = "left",
								valign = "bottom",
								hmargin = 12,
								vmargin = 12,
								width = 16,
								height = 16,
								classes = {"status-icon", "interactive"},

								saddleUnlocked = function(element, unlocked)
									isUnlocked = unlocked
									element.bgimage = cond(unlocked, "icons/icon_tool/icon_tool_30_unlocked.png", "icons/icon_tool/icon_tool_30.png")
								end,

								click = function(element)
									token.saddleUnlocked = not isUnlocked
									element:FireEvent("saddleUnlocked", token.saddleUnlocked)
								end,
							}
						end

						saddleLockIcon:FireEvent("saddleUnlocked", token.saddleUnlocked)

						children[#children+1] = saddleLockIcon
					else
						saddleLockIcon = nil
					end

					if token.properties ~= nil and token.properties:IsDown() then
						deadIcon = deadIcon or gui.Panel{
							floating = true,
							classes = {'main-status-icon'},
							interactable = false,
							styles = {
								{
									selectors = {"stable"},
									hueshift = 0.3,
									brightness = 1,
								},
								{
									selectors = {"dead"},
									saturation = 0,
									brightness = 0.05,
								}
							},
						}

						deadIcon.bgimage = 'ui-icons/Pin_Boss.png'

						children[#children+1] = deadIcon

						local successes = math.min(3, token.properties:GetNumDeathSavingThrowSuccesses())
						local failures = math.min(3, token.properties:GetNumDeathSavingThrowFailures())

						if not token.properties:IsDying() then
							successes = 0
							failures = 0
						end

						deadIcon:SetClass("dead", token.properties:IsDead())
						deadIcon:SetClass("stable", token.properties:IsUnconsciousButStable())

						while successes > 0 do

							local key = string.format('success-%d', successes)
							newStatusIcons[key] = statusIcons[key] or gui.Panel{
								id = key,
								x = (successes-2)*30,
								bgimage = "ui-icons/skills/88.png",
								classes = {'death-saving-throw-status-icon', 'success'},
								interactable = false,
								floating = true,
							}

							children[#children+1] = newStatusIcons[key]
							
							successes = successes - 1
						end

						while failures > 0 do

							local key = string.format('failures-%d', failures)
							newStatusIcons[key] = statusIcons[key] or gui.Panel{
								id = key,
								x = (failures-2)*30,
								bgimage = "ui-icons/skills/81.png",
								classes = {'death-saving-throw-status-icon', 'failure'},
								interactable = false,
								floating = true,
							}

							children[#children+1] = newStatusIcons[key]

							failures = failures - 1
						end

					else
						deadIcon = nil
					end

                    for k,v in pairs(statusIcons) do
                        if newStatusIcons[k] == nil and statusIcons[k].data.icon ~= nil and statusIcons[k].data.icon.statusText then
                            --this icon is gone now.
                            token.properties:PlayAnimation(token, {
                                animType = "statusDestroy",
                                info = v.data.icon,
                            })
                            v:DestroySelf()
                        end
                    end

					element.children = children
					statusIcons = newStatusIcons
				end,
			},
		}

		return statusPanel
	end,
}


dmhub.RegisterRemoteEvent("tokenEffect", function(info)
	local token = dmhub.GetTokenById(info.tokenid)
	if token == nil or token.sheet == nil then
		return
	end

	if info.destroy then
		token.sheet:FireEventTree("destroyRemoteEffect", info.sessionid)
		return
	end

	token.sheet:FireEventTree("updateRemoteEffect", info)

	--see if we had this effect playing and it was processed
	if info.processed then
		return
	end

	local sheets = token.sheet.data.PlayEffect(info.effectid, true, {classes = info.classes})
	for _,sheet in ipairs(sheets) do
		if sheet ~= nil then
			local m_lastUpdated = dmhub.Time()

			sheet:SetClassTree("remote", true)
			local m_classes = DeepCopy(info.classes)
			local userInfo = dmhub.GetSessionInfo(info.userid)
			if userInfo ~= nil then
				sheet.selfStyle.hueshift = userInfo.displayColor.h
			end
			local m_sessionid = info.sessionid

			sheet.thinkTime = 1
			sheet.events.think = function(element)
				if dmhub.Time() > m_lastUpdated + 3 then
					element:DestroySelf()
				end
			end

			sheet.events.updateRemoteEffect = function(element, info)
				if info.sessionid == m_sessionid then
					m_lastUpdated = dmhub.Time()
					info.processed = true

					for _,c in ipairs(info.classes) do
						local found = false
						for _,existing in ipairs(m_classes) do
							if c == existing then
								found = true
								break
							end
						end

						if not found then
							element:SetClass(c, true)
						end
					end

					for _,c in ipairs(m_classes) do
						local found = false
						for _,existing in ipairs(info.classes) do
							if c == existing then
								found = true
								break
							end
						end

						if not found then
							element:SetClass(c, false)
						end
					end

					m_classes = DeepCopy(info.classes)
				end
			end

			sheet.events.destroyRemoteEffect = function(element, sessionid)
				if sessionid == m_sessionid then
					element:DestroySelf()
				end
			end
		end
	end

end)

local g_lastDamageEntryTime = 0
local g_lastDamageEntryTokenId = nil
local g_damageEntryDelay = 0.5
local g_damageEntryDelaySameToken = 0.25

local g_lowestDamageEntrySeq = nil
local g_lowestDamageEntryTime = nil

local FindLowestActiveDamageSeq = function()
    local t = dmhub.Time()
    if g_lowestDamageEntrySeq ~= nil and g_lowestDamageEntryTime == t then
        return g_lowestDamageEntrySeq
    end

    local lowestSeq = nil

    local allTokens = dmhub.allTokens
    for _,token in ipairs(allTokens) do
        local seq = token.properties:GetLowestDamageEntrySeq()
        if seq ~= nil then
            lowestSeq = math.min(lowestSeq or seq, seq)
        end
    end

    g_lowestDamageEntrySeq = lowestSeq
    g_lowestDamageEntryTime = t

    return lowestSeq
end

function CreateTokenHud(token)

	local emotesProcessed = {}
	if token.properties ~= nil and token.properties:has_key('emotes') then
		for k,v in pairs(token.properties.emotes) do
			if TimestampAgeInSeconds(v.timestamp) > 3 then
				emotesProcessed[k] = true
			end
		end
	end

	--the effect panels showing this token is targeted; interactive=false for a display-only target.
	---@class TokenTargetEffectList
	---@field [integer] Panel
	---@field interactive? boolean

	---@type TokenTargetEffectList|nil
	local targetEffect = nil
	local loopingEmotes = {}

	local effectsPanel = gui.Panel{
		styles = {
			{
				bgcolor = 'white',
				halign = 'center',
				valign = 'center',
				width = 100,
				height = 100,
				flow = 'none',
			},
		}
	}

	local SpawnEffect = function(id, looping, options)
		options = options or {}
		local suffix = ''
		if not looping then
			suffix = '###' .. dmhub.GenerateGuid()
		end

		local tokenEffects = GetTokenEffects(id)
		if tokenEffects == nil then
			--this can happen if the effect has been deleted. Just ignore this error.
			--dmhub.Log('Could not find token effect ' .. id .. " FOR TOKEN " .. dmhub.ToString(options.tokenid) .. " at " .. debug.traceback())
			return nil
		end

		local results = {}

		local children = effectsPanel.children
		for i,effect in ipairs(tokenEffects) do

			local remote = i == 1 and options.remote
			local think = nil
			local destroyRemote = nil
			if remote then
				local tokenid = token.charid
				local m_lastSend = -1
				local m_classesSent = nil
				local remoteSessionid = dmhub.GenerateGuid()
				think = function(element)
					local classes = element.classes
					if m_classesSent == nil or (not dmhub.DeepEqual(m_classesSent, classes)) or dmhub.Time() > m_lastSend + 1 then
						m_lastSend = dmhub.Time()
						m_classesSent = DeepCopy(classes)
						dmhub.BroadcastRemoteEvent("tokenEffect", remoteSessionid, {
							userid = dmhub.userid,
							tokenid = tokenid,
							sessionid = remoteSessionid,
							effectid = id,
							classes = classes,
						})
					end
				end

				destroyRemote = function(element)
					dmhub.BroadcastRemoteEvent("tokenEffect", remoteSessionid, {
						userid = dmhub.userid,
						tokenid = tokenid,
						effectid = id,
						destroy = true,
					})
				end
			end



			local bgimageMaskRect = nil
			if effect.mask or effect.behind then
				local maskWidth = (effect.width or 90) / 90
				local maskHeight = (effect.height or 90) / 90
				bgimageMaskRect = {
					e1 = (effect.x or 0)/90 + 0.5 - maskWidth*0.5,
					x2 = (effect.x or 0)/90 + 0.5 + maskWidth*0.5,
					y1 = -(effect.y or 0)/90 + 0.5 - maskHeight*0.5,
					y2 = -(effect.y or 0)/90 + 0.5 + maskHeight*0.5,
				}
			end

			local resultPanel = {
				interactable = false,
				classes = options.classes,
				bgimage = cond(effect.image, effect.image, (effect.video or 'none') .. suffix),
				bgimageTokenMaskInclusive = cond(effect.mask or effect.behind, token.portraitFrame),
				bgimageMaskInvert = cond(effect.behind, 1, 0),
				bgimageMaskRect = bgimageMaskRect,
                playbackSpeed = effect.playbackSpeed,
                gradient = effect.gradient,
                gradientMapping = effect.gradientMapping,
                opacity = options.opacity,
				x = effect.x or 0,
				y = effect.y or 0,
				thinkTime = cond(think ~= nil, 0.05, nil),
				data = {
					destroying = false,
					loopScheduled = nil,
				},
				styles = {
					{
						width = effect.width or 90, --default width and height make a masked effect exactly fit on the token.
						height = effect.height or 90,
					},
					effect.styles,
				},
				events = {
                    stretch = function(element, stretch, pos)
                        element.selfStyle.x = pos.x*128
                        element.selfStyle.y = -pos.y*128
                        element.selfStyle.stretch = stretch
                    end,

					think = think,
					videoFinished = function(element)
						element:DestroySelf()
					end,

					videoLoop = function(element)
						if element.data.loopScheduled ~= nil then
							element.bgimage = element.data.loopScheduled
						end
					end,

					destroy = function(element)
						if element.data.destroying then
							return
						end

						element.data.destroying = true

						if destroyRemote ~= nil then
							destroyRemote(element)
						end

						if effect.finishEmoji ~= nil and effect.finishEmoji ~= "none" then
							local finishEmoji = assets.emojiTable[effect.finishEmoji]
							if finishEmoji ~= nil then
								element.data.loopScheduled = finishEmoji.id .. '###' .. dmhub.GenerateGuid()
								return
							end
						end

						element:SetClass('fadeout', true)
						element:ScheduleEvent('videoFinished', effect.fadetime or 0)
					end,
				},
			}

            resultPanel = gui.Panel(resultPanel)
            
            if effectsPanel:HasClass("targeting") then
                resultPanel:SetClassTree("targeting", true)
            end

            if effect.duration then
                resultPanel:ScheduleEvent("destroy", effect.duration)
            end

			resultPanel:PulseClass("fadein")
			resultPanel:FireEvent("think") --update remotes.

			children[#children+1] = resultPanel
			results[#results+1] = resultPanel
		end
		effectsPanel.children = children

		return results
	end

	local animationsPanel = gui.Panel{
        interactable = false,
		id = 'AnimationsPanel',
		width = "100%",
		height = "100%",
		styles = g_animationStyles,

		animation = function(element, token, anim)
			if token.sheet == nil then
				return
			end
            if anim.animType == "statusCreate" then
                print("STATUS::", anim)
                token.sheet:FireEvent("floatstatus", anim.info)
            elseif anim.animType == "statusDestroy" then
                anim.info.clear = true
                token.sheet:FireEvent("floatstatus", anim.info)
			elseif anim.animType == "floatlabel" then
				token.sheet:FireEvent("floatlabel", anim.text, anim.color)
			elseif anim.animType == "giveItem" then
				local children = element.children

				local delay = 0

				local gearTable = dmhub.GetTable('tbl_Gear')
				for itemid,quantity in pairs(anim.items) do
					local createTime = dmhub.Time()
					local itemInfo = gearTable[itemid]
					local icon = itemInfo:GetIcon()
					local panel = gui.Panel{
						interactable = false,
						classes = {"animatedItem", "fadein"},
						bgimage = icon,

						fadein = function(element)
							element:SetClass("fadein", false)
                            if EquipmentCategory.IsTreasure(itemInfo) then
                                audio.FireSoundEvent("UI.Inv_Item_Pickup_Special")
                            else
                                audio.FireSoundEvent("UI.Inv_Item_Pickup_Gnrc")
                            end
						end,
						disappear = function(element)
							element:SetClass("disappear", true)
						end,
						die = function(element)
							element:DestroySelf()
						end,
					}

					panel:ScheduleEvent("fadein", delay + 0.01)
					panel:ScheduleEvent("disappear", delay + 0.6)
					panel:ScheduleEvent("die", delay + 0.6 + 0.25)

					children[#children+1] = panel

					delay = delay + 0.35

				end

				element.children = children
			elseif anim.animType == "loseItem" then
				--Reverse of giveItem: queued by code that takes an item away
				--(e.g. a manifested treasure vanishing).
				local children = element.children

				local delay = 0

				local gearTable = dmhub.GetTable('tbl_Gear')
				for itemid,quantity in pairs(anim.items) do
					local itemInfo = gearTable[itemid]
					if itemInfo ~= nil then
						local panel = gui.Panel{
							interactable = false,
							classes = {"animatedItemLose"},
							bgimage = itemInfo:GetIcon(),

							leave = function(element)
								element:SetClass("leave", true)
								audio.FireSoundEvent("UI.Inv_Place")
							end,
							die = function(element)
								element:DestroySelf()
							end,
						}

						panel:ScheduleEvent("leave", delay + 0.01)
						panel:ScheduleEvent("die", delay + 0.6 + 0.1)

						children[#children+1] = panel

						delay = delay + 0.35
					end
				end

				element.children = children
			elseif anim.animType == "refreshResource" or anim.animType == "consumeResource" then

				local resourceTable = dmhub.GetTable(CharacterResource.tableName)

				local children = element.children

				local delay = 0

				for resourceid,quantity in pairs(anim.resources) do

					local resourceInfo = resourceTable[resourceid]
					if resourceInfo ~= nil then
						for i=1,math.min(quantity, 8) do
							local panel = gui.Panel{
                                interactable = false,
								classes = {anim.animType, "fadein"},
								bgimage = resourceInfo.iconid,
								selfStyle = resourceInfo:GetDisplayStyle("normal"),

								fadein = function(element)
									element:SetClass("fadein", false)

                                    audio.FireSoundEvent(resourceInfo:SoundEventName() .. cond(anim.animType == "refreshResource", "_Gain", "_Spend"), {
                                        sequence = i,
                                        total = quantity,
                                        tokenid = token.charid,
                                    })
								end,
								disappear = function(element)
									element:SetClass("disappear", true)
								end,
								die = function(element)
									element:DestroySelf()
								end,
							}

							panel:ScheduleEvent("fadein", delay + 0.01)
							panel:ScheduleEvent("disappear", delay + 0.6)
							panel:ScheduleEvent("die", delay + 0.6 + 0.25)

							children[#children+1] = panel
							delay = delay + 0.35
						end
					end
				end

				element.children = children
			end
		end
	}

	local sharedInfo = {}

	local damagePanelsByRollId = sharedInfo.damagePanelsByRollId or {}
	sharedInfo.damagePanelsByRollId = damagePanelsByRollId

	local childPanels = {
        normal = {
    		effectsPanel,
			animationsPanel,
		},
        top = {},
        bottom = {},
	}

	for _,p in ipairs(g_RegisteredPanels) do
        local key = p.layer or "normal"
		childPanels[key][#childPanels[key]+1] = p.create(token, sharedInfo)
	end

	local rollCheckPanel = nil
    local objectStyles = nil
    if token.isObject then
        objectStyles = {
            {
                opacity = 0,
            },
            {
                selectors = {"targeting"},
                opacity = 1,
            },
            {
                selectors = {"damaged"},
                opacity = 1,
            },
        }
    end

	token.sheet = gui.Panel{
		bgimage = 'panels/square.png',
		interactable = false,
		blocksGameInteraction = false,
        inworld = true,

		styles = {

			{
				width = 110,
				height = 110,

				halign = 'center',
				valign = 'center',

				borderColor = 'clear',
				borderWidth = 0,
				bgcolor = 'clear',
                --worldspace = true,
			},

			{
				selectors = { 'hidden' },
				hidden = 1,
			},

			{
				selectors = { 'collapsed' },
				collapsed = 1,
			},

			{
				selectors = { 'target-attack' },
				transitionTime = 0.2,
				borderWidth = 4,
				borderColor = '#ff0000ff',
				bgcolor = '#ff000022',
				brightness = 5,
			},

			{
				selectors = { 'target-attack', 'hover' },
				scale = 1.1,
				transitionTime = 0.2,
				bgcolor = '#ff000044',
				borderWidth = 6,
				brightness = 8,
			},

			{
				selectors = { 'target-attack', 'press' },
				scale = 1.05,
				transitionTime = 0.1,
				bgcolor = '#ff000066',
			},

			{
				selectors = { 'damage' },
				borderColor = '#ff0000ff',
				transitionTime = 0.4,
			},

            {
                selectors = {"fade"},
                priority = 1000,
                transitionTime = 1,
                opacity = 0,
            },

            objectStyles,
		},

		data = {
			targetInfo = nil, --information about whatever is targeting this token.
			PlayEffect = function(id, looping, options)
				return SpawnEffect(id, looping, options)
			end,
			firstThink = true,

			nextLabelTime = 0,
		},

		events = {
            fade = function(element)
                element:SetClassTree("fade", true)
            end,

			playEffect = function(element, id, looping, options)
				element.data.PlayEffect(id, looping, options)
			end,

            floatstatus = function(element, icon, force)
                if not force then
                    local nextLabelTime = element.data.nextLabelTime
                    local t = dmhub.Time()
                    element.data.nextLabelTime = max(t, nextLabelTime) + 1
                    if nextLabelTime > t then
                        element:ScheduleEvent("floatstatus", nextLabelTime - t, icon, true)
                        return
                    end
                end

                local strikeThrough = nil
                if icon.clear then
                    strikeThrough = gui.Panel{
                        interactable = false,
                        styles = {
                            {
                                bgcolor = "white",
                            },
                            {
                                selectors = {"strike"},
                                transitionTime = 1,
                                bgcolor = "#888888ff",
                            },
                        },
                        height = 4,
                        bgimage = true,
                        valign = "center",
                        halign = "left",
                        width = 0,
                        hpad = 0,
                        hmargin = 0,
                        floating = true,
                        thinkTime = 0.01,
                        think = function(element)
                            local t = element.aliveTime
                            if t > 1 then
                                element.selfStyle.width = element.parent.renderedWidth
                                element.thinkTime = nil
                            else
                                element.selfStyle.width = element.parent.renderedWidth*t
                            end
                        end,
                    }
                end

                local iconStyle = {
                    bgcolor = "white",
                }
                icon.style = icon.style or {}
                local brightness = icon.style.brightness or 1
                local saturation = icon.style.saturation or 1
                icon.style.brightness = nil
                icon.style.saturation = nil
                for k,v in pairs(icon.style) do
                    iconStyle[k] = v
                end

				local children = element.children
				children[#children+1] = gui.Panel{
                    interactable = false, --per panel, not inherited, so each child sets it too.
                    flow = "horizontal",
                    width = "auto",
                    height = "auto",
                    bgimage = true,
                    bgcolor = "#00000088",
                    borderColor = "#00000088",
                    borderWidth = 4,
                    pad = 4,
                    borderFade = true,
					floating = true,
                    styles = {
						{
							selectors = {"float"},
							transitionTime = 5,
							y = -200,
						},
						{
							selectors = {"fade"},
							transitionTime = 1,
							opacity = 0,
                            color = "#ffffff00",
						},
					},

                    gui.Panel{
                        interactable = false,
                        width = 32,
                        height = 32,
                        bgimage = icon.icon,
                        selfStyle = iconStyle,
                        styles = {
                            {
                                saturation = saturation,
                                brightness = brightness,
                            },
                            {
                                classes = {"strike"},
                                transitionTime = 1,
                                saturation = 0,
                                brightness = brightness * 0.5,
                            },
                        }
                    },
                    gui.Label{
                        interactable = false,
                        styles = {
                            {
                                color = "white",
                            },
                            {
                                classes = {"strike"},
                                transitionTime = 1,
                                color = "#888888",
                            },
                        },
                        flow = "none",
                        fontSize = 24,
                        width = "auto",
                        height = "auto",
                        text = icon.statusText,
                        strikeThrough,
                    },

					events = {
						create = function(element)
							dmhub.Schedule(4, function()
								if element.valid then
									element:SetClassTree('fade', true)
								end
							end)
							dmhub.Schedule(5, function()
								if element.valid then
									element:DestroySelf()
								end
							end)
							element:SetClass('float', true)
						end,
					},
				}

                if strikeThrough ~= nil then
                    children[#children]:SetClassTree("strike", true)
                end

				element.children = children
			end,

			floatlabel = function(element, text, color, force)


				if not force then
					local nextLabelTime = element.data.nextLabelTime
					local t = dmhub.Time()
					element.data.nextLabelTime = max(t, nextLabelTime) + 1
					if nextLabelTime > t then
						element:ScheduleEvent("floatlabel", nextLabelTime - t, text, color, true)
						return
					end
				end

				local children = element.children
				children[#children+1] = gui.Label{
					interactable = false,
					text = text,
					floating = true,
                    markdown = true,
					styles = {
						{
							width = 'auto',
							height = 'auto',
							fontSize = 28,
							color = color,
                            bold = true,
						},
						{
							selectors = {"float"},
							transitionTime = 5,
							y = -200,
						},
						{
							selectors = {"fade"},
							transitionTime = 1,
							opacity = 0,
						},
					},
					events = {
						create = function(element)
							dmhub.Schedule(4, function()
								if element.valid then
									element:SetClass('fade', true)
								end
							end)
							dmhub.Schedule(5, function()
								if element.valid then
									element:DestroySelf()
								end
							end)
							element:SetClass('float', true)
						end,
					},
				}

				element.children = children
			end,

			floateffect = function(element, effect)
				element:AddChild(
					gui.Panel{
						interactable = false,
						styles = {
							{
								width = 64,
								height = 64,
							},
							effect.display,
							{
								selectors = {"float"},
								transitionTime = 5,
								y = -200,
							},
							{
								selectors = {"fade"},
								transitionTime = 1,
								bgcolor = "black",
							},
						},

						bgimage = effect.iconid,
						blend = "add",

						events = {
							create = function(element)
								dmhub.Schedule(5, function()
									element:SetClass('fade', true)
								end)
								dmhub.Schedule(6, function()
									element:DestroySelf()
								end)
								element:PulseClass("fade")
								dmhub.Schedule(1, function()
									element:SetClass('float', true)
								end)
							end,
						},
					}
				)
			end,

			think = function(element)
				element:FireEvent("refresh")
			end,

			damageentry = function(element, entry, forceDelay)

				if token == nil or not token.valid then
					return
				end

                local sameTokenAsLast = (g_lastDamageEntryTokenId == token.charid)

                local delay = cond(sameTokenAsLast, g_damageEntryDelaySameToken, g_damageEntryDelay)

				local t = dmhub.Time()
                local timeDelta = t - g_lastDamageEntryTime
                if forceDelay then
                    timeDelta = 0
                end
                print("DAMAGE:: forceDelay =", json(forceDelay), " timeDelta =", timeDelta, " delay =", delay)
				if timeDelta < delay then
					element:ScheduleEvent("damageentry", delay - timeDelta, entry)
					return
				end
				
				g_lastDamageEntryTime = dmhub.Time()
                g_lastDamageEntryTokenId = token.charid

				if entry.damage then
					element:PulseClass('damage')

                    local effectName = "redflash"
                    if entry.damage_type then
                        local effect = string.format("damage-%s", entry.damage_type)
                        if TokenEffects[effect] ~= nil then
                            effectName = effect
                        end
                    end


					element:FireEvent("floatlabel", string.format("%d", entry.damage), '#ff0000')

                    local opacity = nil
                    local volume = 1
                    if sameTokenAsLast and timeDelta < 0.5 then
                        --playing in quick succession dampens successive instances.
                        volume = 0.4
                        opacity = 0.4
                    end
					element.data.PlayEffect(effectName, false, {opacity = opacity})

                    local soundName = "Attack.Hit"
                    if entry.damage_type and string.lower(entry.damage_type) ~= "untyped" then
                        soundName = string.format("Attack.Hit_%s", entry.damage_type)
                    end

                    local eventName = "Attack.Hit"

                    if entry.damage_type ~= nil and entry.damage_type ~= "untyped" and entry.damage_type ~= "collide" and entry.damage_type ~= "fall" then
                        eventName = string.format("%s_%s", eventName, entry.damage_type)
                    end

					--attackerid lets the sound play its "controlled" variant for the hitter too.
					audio.FireSoundEvent(eventName, { tokenid = token.charid, attackerid = entry.attackerid, volume = volume })

                    --every client gets here once per entry, so this is how the blood networks.
                    BloodSpatter.Emit(token, entry)
				elseif entry.heal then
					element.data.PlayEffect('curewounds')
					element:FireEvent("floatlabel", string.format("%d", entry.heal), '#004d52')
					audio.FireSoundEvent("Ability.Heal_Generic", { tokenid = token.charid, volume = 1 })
				end
			end,

            speech = function(element, entry)
                --a hidden creature must not give away where it is by talking.
                if (token.invisibleToPlayers and not dmhub.isDM) or token.hiddenFromLocalViewer or not token.canSee then
                    return
                end

                if element.data.lastSpeechTime ~= nil and dmhub.Time() - element.data.lastSpeechTime < 3 then
                    --limit speech to one per three seconds.
                    element:ScheduleEvent("speech", 3 - (dmhub.Time() - element.data.lastSpeechTime), entry)
                    return
                end
                element.data.lastSpeechTime = dmhub.Time()

                print("Language: Speaking in", entry.langid, "known locally =", creature.g_languagesKnownLocally)
                element:AddChild(TokenUI.CreateSpeechBalloon{
                    text = entry.text,
                    fontFace = TokenUI.SpeechFontFace(token, entry.langid),
                })
            end,

			refresh = function(element)
                if token.properties == nil then
                    return
                end

                if token.isObject then
                    element:SetClassTree("damaged", (rawget(token.properties, "damage_taken") or 0) > 0)
                end

                local damageEntries = token.properties:GetAndRemoveDamageEntries()
                if damageEntries ~= nil and #damageEntries > 0 then
                    local lowestSeq = FindLowestActiveDamageSeq()
                    for i=#damageEntries,1,-1 do
                        local entry = damageEntries[i]
                        local forceDelay = false
                        if lowestSeq ~= nil and entry.seq ~= nil and entry.seq > lowestSeq then
                            forceDelay = true
                        end
						element:FireEvent("damageentry", entry, forceDelay)
                    end
                end

                local speech = token.properties:GetAndRemoveSpeech()
                if speech ~= nil then
                    for i,entry in ipairs(speech) do
                        element:FireEvent("speech", entry)
                    end
                end

				--one time floating effects
				if token.properties ~= nil and token.properties:has_key('floatEffects') then
					for k,effect in pairs(token.properties.floatEffects) do
						if not emotesProcessed[k] then
							if element.data.firstThink == false then
								element:FireEvent('floateffect', effect)
							end
							emotesProcessed[k] = true
						end
					end
				end

				element.data.firstThink = false

				--one time emotes. Play any we haven't seen yet.
				if token.properties ~= nil and token.properties:has_key('emotes') then
					for k,emote in pairs(token.properties.emotes) do
						if not emotesProcessed[k] then
							element.data.PlayEffect(emote.effect)
							emotesProcessed[k] = true
						end
					end
				end

				--loop emotes. Start any that need starting, stop any that need stopping.
				if token.properties ~= nil then

					local emotes = token.properties:CalculateLoopingEmotes() or {}
					local removes = {}
					local hasEmotes = false
					for k,emotePanel in pairs(loopingEmotes) do
						if emotes[k] == nil then
							removes[#removes+1] = k
						else
							hasEmotes = true
						end
					end

					for i,k in ipairs(removes) do
						for j,emote in ipairs(loopingEmotes[k]) do
							emote:FireEvent('destroy')
						end
						loopingEmotes[k] = nil
					end

					for k,emote in pairs(emotes) do
						if loopingEmotes[k] == nil then
							loopingEmotes[k] = element.data.PlayEffect(k, true, {tokenid = token.id})
							if loopingEmotes[k] then
								hasEmotes = true
							end
						end
					end

					if hasEmotes then
						element.thinkTime = 1
					else
						element.thinkTime = 12
					end
				end
			end,

			focus = function(element)
				element:AddClass('focus')
			end,

			defocus = function(element)
				element:RemoveClass('focus')
				element.popup = nil
			end,

			select = function(element)
				element:AddClass('select')
			end,

			deselect = function(element)
				element:RemoveClass('select')
				element.popup = nil
			end,

			targetnoninteractive = function(element, options)
				if targetEffect == nil then
					targetEffect = { interactive = false } --[[@as TokenTargetEffectList]]
					for i,effect in ipairs(element.data.PlayEffect('targetglow', true, options)) do
						targetEffect[#targetEffect+1] = effect
					end
					for i,effect in ipairs(element.data.PlayEffect('target', true, options)) do
						targetEffect[#targetEffect+1] = effect
					end
					for i,effect in ipairs(element.data.PlayEffect('target2stacks', true, options)) do
						targetEffect[#targetEffect+1] = effect
					end
					for i,effect in ipairs(element.data.PlayEffect('target3stacks', true, options)) do
						targetEffect[#targetEffect+1] = effect
					end

					for i,effect in ipairs(targetEffect) do
						effect:SetClass('target-active', true)
					end
				end
			end,

			target = function(element, options)
                if token.isObject then
                    token.sheet:SetClassTree("targeting", true)
                end

                element.data.targetReason = options.reason

				if targetEffect == nil then
					targetEffect = {}
					options.remote = options.valid
					for i,effect in ipairs(element.data.PlayEffect('targetglow', true, options)) do
						targetEffect[#targetEffect+1] = effect
					end

					for i,effect in ipairs(element.data.PlayEffect('target', true, options)) do
						targetEffect[#targetEffect+1] = effect
					end
					for i,effect in ipairs(element.data.PlayEffect('target2stacks', true, options)) do
						targetEffect[#targetEffect+1] = effect
					end
					for i,effect in ipairs(element.data.PlayEffect('target3stacks', true, options)) do
						targetEffect[#targetEffect+1] = effect
					end

					for i,effect in ipairs(targetEffect) do
						effect:SetClass('target-active', element:HasClass('hover'))
					end
				end

			end,

			untarget = function(element)
                if token.isObject then
                    token.sheet:SetClassTree("targeting", false)
                end

                element.data.targetReason = nil
				if targetEffect ~= nil then
                    print("TARGET:: UNTARGET")
					for i,effect in ipairs(targetEffect) do
						effect:FireEvent('destroy')
					end
					targetEffect = nil
				end
			end,

			--any selected targets will be adopted into the adoptionList to keep alive
			--until later.
			adoptSelectedTargets = function(element, adoptionList)
				if targetEffect ~= nil then
					for i=#targetEffect,1,-1 do
						if targetEffect[i]:HasClass("target-selected") then
							adoptionList[#adoptionList+1] = targetEffect[i]
							table.remove(targetEffect, i)
						end
					end

					if #targetEffect == 0 then
						targetEffect = nil
					end
				end
			end,

			tokenHover = function(element)
                if element.data.targetReason ~= nil then
                    gui.Tooltip(element.data.targetReason)(element)
                end
                --tokenHover/tokenDehover only fire on the sheet root; rebroadcast
                --into the tree so registered hud panels can react to hover. The
                --flag tells listeners the token is currently a targeting candidate,
                --so hover chrome that would steal clicks can stay hidden.
                element:FireEventTree("tokenHoverTree", targetEffect ~= nil)
				if targetEffect ~= nil and targetEffect.interactive ~= false then
                    audio.FireSoundEvent("Mouse.Hover")
					for i,effect in ipairs(targetEffect) do
						effect:SetClass('target-active', true)
					end

					if gui.GetFocus() ~= nil then
						gui.GetFocus():FireEvent('highlightTargetToken', token)
					end
				end
			end,

			tokenDehover = function(element)
                element.tooltip = nil
                element:FireEventTree("tokenDehoverTree")
				if targetEffect ~= nil and targetEffect.interactive ~= false then
					for i,effect in ipairs(targetEffect) do
						effect:SetClass('target-active', false)
					end

					if gui.GetFocus() ~= nil then
						gui.GetFocus():FireEvent('unhighlightTargetToken', token)
					end
				end
			end,

			tokenPress = function(element)
				if targetEffect ~= nil and targetEffect.interactive ~= false then
					for i,effect in ipairs(targetEffect) do
						effect:SetClass('target-press', true)
					end
				end
			end,

			tokenUnpress = function(element)
				if targetEffect ~= nil and targetEffect.interactive ~= false then
					for i,effect in ipairs(targetEffect) do
						effect:SetClass('target-press', false)
					end
				end
			end,

			diceroll = function(element, rollInfo)
				if rollCheckPanel ~= nil then
					rollCheckPanel:DestroySelf()
					rollCheckPanel = nil
				end

				if rollInfo.properties == nil or rollInfo.properties.displayType ~= 'save' then
					return
				end

				local mod = 0
				local childSave = gui.Panel{
					floating = true,
					halign = "right",
					valign = "bottom",
					width = 32,
					height = 32,
					hmargin = 8,
					vmargin = 8,
					bgimage = "panels/square.png",
					bgcolor = "clear",

					data = {
						rolls = {},
					},

					diceface = function(element, diceguid, num)
						element.data.rolls[diceguid] = num
						local val = mod
						for _,roll in ipairs(rollInfo.rolls) do
							local n = element.data.rolls[roll.guid]
							if n == nil then
								return
							end

							val = val + n
						end


						local outcome = rollInfo.properties:GetOutcomeOfValue(val)
						local success = outcome.outcome == 'Success'
						if num == 20 then
							success = true
						elseif num == 1 then
							success = false
						end

						if success then
							element.bgimage = "ui-icons/greend20.png"
							element.selfStyle.bgcolor = "white"
						else
							element.bgimage = "ui-icons/redd20.png"
							element.selfStyle.bgcolor = "white"
						end
					end,

					destroy = function(element)
						if element == rollCheckPanel then
							rollCheckPanel = nil
						end

						element:DestroySelf()
					end,
				}

				childSave:ScheduleEvent("destroy", 12)

				rollCheckPanel = childSave

				local info = rollInfo.resultInfo
				for cat,catInfo in pairs(info) do
					for i,roll in ipairs(catInfo.rolls) do
						--for now just ignore dice that ultimately get dropped. Will anyone really notice?
						if not roll.dropped then
							local events = chat.DiceEvents(roll.guid)
							if events ~= nil then
								events:Listen(childSave)
							end
						end
					end

					mod = mod + (catInfo.mod or 0)
				end
				element:AddChild(childSave)
			end,


			tokenClick = function(element, isselected)
                print("EXECUTE:: TOKEN CLICK")
				if element.data.targetInfo ~= nil then
                    audio.FireSoundEvent("Mouse.Click")
					for i,effect in ipairs(targetEffect or {}) do
						effect:SetClass('target-active', element:HasClass('hover'))
					end
                    print("EXECUTE:: CLICK")
					element.data.targetInfo.execute(token, { targetEffect = targetEffect })

					--mark this click as consumed so the token doesn't get selected etc.
					token:ConsumeClick()
					return
				end

				for _, handler in pairs(g_clickHandlers) do
					if handler(token, isselected) then
						token:ConsumeClick()
						return
					end
				end

                if token.canControl and not isselected then
                    return 
                end

                if IsCurrentlyUsingAbility() then
                    return
                end

				element.popupPositioning = 'panel'

				token:ConsumeClick()

				local parentElement = element
                local items = {}

                if token.canControl then
                    items = {
						gui.Panel{
							className = 'radial-menu-item',
							translate = core.Vector2(0,70):Rotate(45),
							styles = {
								{
									selectors = {"create"},
									translate = core.Vector2(0,-70):Rotate(45),
								},
							},
							events = {
								click = function(element)
									parentElement.popup = nil
									token:ShowSheet()
								end,
                                hover = function(element)
                                    gui.Tooltip("Character Sheet")(element)
                                end,
							},
							children = {
								gui.Panel{
									bgimage = 'ui-icons/character-sheet.png',
									className = 'radial-menu-icon',
                                    width = 36,
                                    height = 36,
								}
							},
						},

						gui.Panel{
							className = 'radial-menu-item',
							translate = core.Vector2(0,70):Rotate(90),
							styles = {
								{
									selectors = {"create"},
									translate = core.Vector2(0,-70):Rotate(90),
								},
							},
							events = {
								click = function(element)
									parentElement.popup = nil
									gamehud:ShowInventory(token)
								end,
                                hover = function(element)
                                    gui.Tooltip("Inventory")(element)
                                end,
							},
							children = {
								gui.Panel{
									bgimage = 'ui-icons/inventory.png',
									className = 'radial-menu-icon',
									width = 32,
									height = 32,
								}
							},
						},

						gui.Panel{
							className = 'radial-menu-item',
							translate = core.Vector2(0,70):Rotate(180),
							styles = {
								{
									selectors = {"create"},
									translate = core.Vector2(0,-70):Rotate(180),
								},
							},
							events = {
								click = function(element)
									token.sheet:FireEventTree("emojiMenu")
								end,
                                hover = function(element)
                                    gui.Tooltip("Emotes")(element)
                                end,
							},
							children = {
								gui.Panel{
									bgimage = 'ui-icons/emotes.png',
									className = 'radial-menu-icon',
									width = 40,
									height = 40,
								}
							},
						},
                    }
                end

                --Monster Info (Draw Steel, when the "monsterinfo" game setting is on):
                --a fullscreen portrait beside a stat block players learn over time.
                --Looked up with rawget so this generic Token UI mod still works when
                --the Draw Steel mods that define it are not loaded. Otherwise the
                --slot is the plain View Portrait lightbox.
                local monsterInfoDialog = rawget(_G, "MonsterInfoDialog")
                if monsterInfoDialog ~= nil and monsterInfoDialog.AvailableForToken(token) then
                    items[#items+1] = gui.Panel{
                        className = 'radial-menu-item',
                        translate = core.Vector2(0,70):Rotate(135),
                        styles = {
                            {
                                selectors = {"create"},
                                translate = core.Vector2(0,-70):Rotate(135),
                            },
                        },
                        events = {
                            click = function(element)
                                parentElement.popup = nil
                                monsterInfoDialog.Show(token)
                            end,
                            hover = function(element)
                                gui.Tooltip("Monster Info")(element)
                            end,
                        },
                        children = {
                            gui.Panel{
                                bgimage = 'ui-icons/ph-info-fill.png',
                                className = 'radial-menu-icon',
                                width = 40,
                                height = 40,
                            }
                        },
                    }
                else
                    items[#items+1] = gui.Panel{
                        className = 'radial-menu-item',
                        translate = core.Vector2(0,70):Rotate(135),
                        styles = {
                            {
                                selectors = {"create"},
                                translate = core.Vector2(0,-70):Rotate(135),
                            },
                        },
                        events = {
                            click = function(element)
                                parentElement.popup = nil
                                if token.hasSpineAnimation then
                                    GameHud.instance:ViewJournalEntry{
                                        image = token.inspectPortrait,
                                        height = 1024,
                                        width = 1024*0.75,
                                        autosizeimage = false,
                                    }
                                else
                                    GameHud.instance:ViewJournalEntry{
                                        image = token.offTokenPortrait,
                                    }
                                end
                            end,
                            hover = function(element)
                                gui.Tooltip("View Portrait")(element)
                            end,
                        },
                        children = {
                            gui.Panel{
                                bgimage = 'ui-icons/eye.png',
                                className = 'radial-menu-icon',
                                width = 40,
                                height = 40,
                            }
                        },
                    }
                end

                --History (Draw Steel): opens History showing only this creature. Looked
                --up with rawget like Monster Info; not for someone on the old Action Log.
                local history = rawget(_G, "History")
                if history ~= nil and not history.UsingOldLog() and history.OpenFor ~= nil then
                    items[#items+1] = gui.Panel{
                        className = 'radial-menu-item',
                        translate = core.Vector2(0,70):Rotate(0),
                        styles = {
                            {
                                selectors = {"create"},
                                translate = core.Vector2(0,-70):Rotate(0),
                            },
                        },
                        events = {
                            click = function(element)
                                parentElement.popup = nil
                                history.OpenFor(token)
                            end,
                            hover = function(element)
                                gui.Tooltip("History")(element)
                            end,
                        },
                        children = {
                            gui.Panel{
                                bgimage = 'phosphor/clock-counter-clockwise-bold.png',
                                className = 'radial-menu-icon',
                                width = 32,
                                height = 32,
                            }
                        },
                    }
                end


                --Rename option: shown for monsters when the DM has enabled the
                --"players_rename_monsters" game setting. Lets anyone rename the monster;
                --see CreateRenameMonsterDialog / monster.RenameMonsterType.
                if dmhub.GetSettingValue("players_rename_monsters") and token.properties ~= nil and token.properties:try_get("monster_type") then
                    items[#items+1] = gui.Panel{
                        className = 'radial-menu-item',
                        translate = core.Vector2(0,70):Rotate(225),
                        styles = {
                            {
                                selectors = {"create"},
                                translate = core.Vector2(0,-70):Rotate(225),
                            },
                        },
                        events = {
                            click = function(btn)
                                element.popup = CreateRenameMonsterDialog(token, function()
                                    element.popup = nil
                                end)
                            end,
                            hover = function(btn)
                                gui.Tooltip("Rename")(btn)
                            end,
                        },
                        children = {
                            gui.Panel{
                                bgimage = 'ui-icons/pencil.png',
                                className = 'radial-menu-icon',
                                width = 32,
                                height = 32,
                            }
                        },
                    }
                end


				local radialMenu
				radialMenu = gui.Panel{
					captureEscape = true,
					escapePriority = EscapePriority.CANCEL_TOKEN_MENU,
					escape = function()
						element.popup = nil
					end,
					styles = RadialStyles,
					children = items,
				}

				element.popup = radialMenu
			end,

			emojiMenu = function(element)
				local parentElement = element
				local emojiItems = {}

				emojiItems[#emojiItems+1] = gui.Panel{
					classes = {'radial-menu-item'},
					translate = core.Vector2(0,70):Rotate(0*45),

					styles = {
						{
							selectors = {"radial-menu-item", "create"},
							translate = core.Vector2(0,-70):Rotate(0*45),
						},
					},
					click = function(element)
						parentElement.popup = nil
						gamehud:CreateEmojiEditorPanel(token)
					end,

					gui.Label{
						fontSize = 48,
						text = "...",
						y = -14,
						halign = "center",
						valign = "center",
						width = "auto",
						height = "auto",
					},
				}

				token.properties:CalculateLoopingEmotes()
				local loopingEmotes = token.properties:try_get("loopemotes", {})

                if not table.empty(loopingEmotes) then
                    local k = nil
                    for key,_ in pairs(loopingEmotes) do
                        k = key
                        break
                    end
                    local index = 7
                    emojiItems[#emojiItems+1] = gui.Panel{
						classes = {'radial-menu-item'},
						translate = core.Vector2(0,70):Rotate(index*45),

						styles = {
							{
								selectors = {"radial-menu-item", "create"},
								translate = core.Vector2(0,-70):Rotate(index*45),
							},
                            {
                                selectors = {"X"},
                                width = "12%",
                                height = "80%",
                                halign = "center",
                                valign = "center",
                                bgcolor = "#999999cc",
                                bgimage = "panels/square.png",
                            },
                            {
                                selectors = {"X", "parent:hover"},
                                bgcolor = "#ffffffff",
                            }
						},

						click = function(element)
                            token.properties:CalculateLoopingEmotes()
                            local loopingEmotes = token.properties:try_get("loopemotes", {})
                            for k,_ in pairs(loopingEmotes) do
							    token.properties:Emote(k, {deleteOthers = true})
                            end

							parentElement.popup = nil
						end,

						gui.Panel{
							bgimage = k,
							className = 'radial-menu-icon',
						},

                        gui.Panel{
                            interactable = false,
                            classes = {"X"},
                            rotate = -45,
                        },

                        gui.Panel{
                            interactable = false,
                            classes = {"X"},
                            rotate = 45,
                        },
                    }
                end

				local dataTable = assets.emojiTable
				for index,k in ipairs(GetFavoriteEmoji()) do
                    local command = string.format("emote %s", k)
                    local binding = dmhub.GetCommandBinding(command)
                    local bindingLabel = gui.Label{
                        text = dmhub.GetCommandBinding(command),
                        bgimage = "panels/square.png",
                        bgcolor = "#000000fa",
                        borderColor = "#000000fa",
                        borderWidth = 5,
                        pad = 2,
                        borderFade = true,
                        valign = "top",
                        halign = "right",
                        width = "auto",
                        height = "auto",
                        fontSize = 10,
                        color = "white",
                        refreshBindings = function(element)
                            element.text = dmhub.GetCommandBinding(command)
                        end,
                    }

					emojiItems[#emojiItems+1] = gui.Panel{
						classes = {'radial-menu-item', cond(loopingEmotes[k], 'selected')},
						translate = core.Vector2(0,70):Rotate(index*45),

						styles = {
							{
								selectors = {"radial-menu-item", "create"},
								translate = core.Vector2(0,-70):Rotate(index*45),
							},
						},


						click = function(element)
							token.properties:Emote(k, {deleteOthers = true})
							parentElement.popup = nil
						end,

                        rightClick = function(element)
                            element.popup = gui.ContextMenu{
                                entries = {
                                    {
                                        text = "Set Keybind...",
                                        click = function()
                                            local dataTable = assets.emojiTable
                                            local emoteid = k
                                            local emote = dataTable[emoteid]
                                            element.popup = Keybinds.ShowBindPopup{
                                                command = string.format("emote %s", emoteid),
                                                name = string.format("%s Emote", emote.description),
                                                destroy = function()
													if element.root then
                                                    	element.root:FireEventTree("refreshBindings")
													end
                                                end,
                                            }
                                        end,
                                    }
                                }
                            }
                        end,

						gui.Panel{
							bgimage = k,
							className = 'radial-menu-icon',
						},
                        bindingLabel,
					}
				end

				local radialMenu = gui.Panel{
					captureEscape = true,
					escapePriority = EscapePriority.CANCEL_TOKEN_MENU,
					escape = function()
						element.popup = nil
					end,
					styles = RadialStyles,
					children = emojiItems,
				}

				element.popup = radialMenu
			end,

		},

		children = childPanels.normal,
	}

    if token.isObject then
        token.sheet.monitorGame = token.monitorPath
        token.sheet.events.refreshGame = function(element)
            element:FireEventTree("refresh")
        end
    else

        token.topsheet = gui.Panel{
            styles = {
                {
                    width = 110,
                    height = 110,

                    halign = 'center',
                    valign = 'center',

                    borderColor = 'clear',
                    borderWidth = 0,
                    bgcolor = 'clear',
                    --worldspace = true,
                },
                {
                    selectors = { 'hidden' },
                    hidden = 1,
                },
                {
                    selectors = { 'collapsed' },
                    collapsed = 1,
                },
            },
            interactable = false,
            blocksGameInteraction = false,
            inworld = true,
            width = 110,
            height = 110,
            halign = "center",
            valign = "center",
		    children = childPanels.top,
        }

        token.bottomsheet = gui.Panel{

            bgimage = 'panels/square.png',
            interactable = false,
            blocksGameInteraction = false,
            inworld = true,
            worldspace = true,

		    children = childPanels.bottom,

            width = 110,
            height = 110,
            halign = "center",
            valign = "center",

            styles = {
                {
                    selectors = { 'select' },
                    borderWidth = 4,
                    borderColor = '#ffffffff', --at the moment this is the same as 'focus'. Is there any reason to distinguish focus?
                },

                {
                    selectors = {"highlighted"},
                    borderWidth = 4,
                    borderColor = '#ffffff99',
                },

                --"Locate this token" ring: a sustained, coloured ring that a UI
                --surface toggles (SetClassTree("locate", true/false)) to point
                --at a token without selecting it. Deliberately NOT white and
                --thicker than the select/focus rings, so it still reads on a
                --token that is already selected (the engine's
                --PulseHighlightToken flash is white and brief, and vanishes
                --against the selection ring / under a camera pan). priority 5
                --so it wins over 'select' and 'focus' while held.
                {
                    selectors = {"locate"},
                    priority = 5,
                    borderWidth = 8,
                    borderColor = '#f2b632',
                    transitionTime = 0.15,
                },

                {
                    selectors = { 'focus' },
                    borderWidth = 4,
                    borderColor = '#ffffffff',
                },
            },

            cornerRadius = 16,

			focus = function(element)
				element:AddClass('focus')
			end,

			defocus = function(element)
				element:RemoveClass('focus')
				element.popup = nil
			end,

			select = function(element)
				element:AddClass('select')
			end,

			deselect = function(element)
				element:RemoveClass('select')
				element.popup = nil
			end,

        }
    end

	token.sheet:FireEventTree("refresh")
    if token.topsheet ~= nil then
        token.topsheet:FireEventTree("refresh")
    end

    if token.bottomsheet ~= nil then
        token.bottomsheet:FireEventTree("refresh")
    end
end

function creature:RefreshReactionAlerts(token)
	local tmp_reactions = self:try_get("_tmp_reactions")
	local first_time = tmp_reactions == nil
	if first_time then
		tmp_reactions = {}
		self._tmp_reactions = tmp_reactions
	end
    local activeReactions = self:try_get("activeReactions")
	if activeReactions == nil or #activeReactions == 0 then
		return
	end

	local tmp_reactions = self:get_or_add("_tmp_reactions", {})

	for _,reaction in ipairs(activeReactions) do
		if (not tmp_reactions[reaction.guid]) and (not first_time) and token.sheet ~= nil then
			token.sheet:FireEvent("floatlabel", reaction.ability, "red")
		end
		tmp_reactions[reaction.guid] = true
	end
end

--Token hud refresh gating. The engine runs RefreshToken for EVERY token on every game update
--that touches a character, so refreshing every hud tree each time cost ~6 ms per move in a
--17-creature combat. A hud shows its own token's state, so its tree is refreshed only when
--one of its inputs can have changed: game data other than character records, this token's
--record, its modifiers (CreatureCache serial), the viewer's relationship to it, any other
--token the last refresh read, and the parts registered below. A refresh that ran a token
--query (a wildcard read) makes the next update refresh again.
local g_hudKeyParts = {}

--Adds fn(creature, token) -> string to every token hud's refresh key. For hud content that
--depends on something outside the token's own state, e.g. Draw Steel's flanking indicator.
TokenUI.RegisterHudKeyPart = function(id, fn)
	for i, part in ipairs(g_hudKeyParts) do
		if part.id == id then
			g_hudKeyParts[i].fn = fn
			return
		end
	end
	g_hudKeyParts[#g_hudKeyParts+1] = { id = id, fn = fn }
end

local function HudKey(self, token)
	local parts = {
		CreatureCache.GlobalKey(),
		tostring(dmhub.CharacterRecordRevision(token.charid)),
		tostring(CreatureCache.SerialOf(self)),
		tostring(dmhub.isDM), tostring(token.canControl), tostring(token.isFriendOfPlayer),
	}
	for _, part in ipairs(g_hudKeyParts) do
		parts[#parts+1] = part.fn(self, token) or ""
	end
	return table.concat(parts, "|")
end

--{charid -> "revision:serial"} for the other tokens a hud refresh read.
local function HudDepState(charid)
	local tok = dmhub.GetCharacterById(charid)
	local props = tok and tok.properties
	return string.format("%d:%d", dmhub.CharacterRecordRevision(charid), props and CreatureCache.SerialOf(props) or -1)
end

local function RefreshHud(self, token)
	local sheet = token.sheet
	if sheet == nil then
		return
	end

	--/creaturecache off restores the old always-refresh behavior.
	if not CreatureCache.enabled then
		sheet.data.hudRefresh = nil
		sheet:FireEventTree("refresh")
		return
	end

	--the key is computed first: its parts also warm caches the tree reads (flanking), so the
	--refresh below does not see their token queries.
	local key = HudKey(self, token)
	local last = sheet.data.hudRefresh
	if last ~= nil and last.key == key and not last.wildcard then
		local unchanged = true
		for charid, state in pairs(last.deps) do
			if HudDepState(charid) ~= state then
				unchanged = false
				break
			end
		end
		if unchanged then
			return
		end
	end

	dmhub.BeginDependencyScope()
	local ok, err = pcall(sheet.FireEventTree, sheet, "refresh")
	local rec = dmhub.EndDependencyScope()

	local deps = {}
	if rec ~= nil then
		for charid, _ in pairs(rec.tokens) do
			if charid ~= token.charid then
				deps[charid] = HudDepState(charid)
			end
		end
	end
	sheet.data.hudRefresh = { key = key, wildcard = rec == nil or rec.wildcard, deps = deps }

	if not ok then
		error(err, 0)
	end
end

--creature animation management.
function creature:RefreshAnimations(token)
	if token.canControl then
		self:RefreshReactionAlerts(token)
	end

	--Eager refresh path: the periodic think on token.sheet only fires every 12s
	--(or 1s with looping emotes) and uses FireEvent which doesn't reach descendant
	--panels like StatusPanel. RefreshToken is called by the engine on actual state
	--changes (not every frame), so firing FireEventTree here ensures sub-tree
	--state - damage flash, stamina bar, status icons - reflects the change
	--immediately. It is skipped when nothing the hud shows can have changed (see
	--RefreshHud above).
	RefreshHud(self, token)

	local animations = self:try_get("animations")
	if animations == nil then
		self._tmp_anim = ""
		return
	end

	local tmp_anim = self:try_get("_tmp_anim")
	if tmp_anim == nil then
		self._tmp_anim = animations.guid
		return
	end

	if tmp_anim == animations.guid then
		return
	end

	for _,anim in ipairs(animations.anim) do
		self:PlayAnimation(token, anim)
	end

	self._tmp_anim = animations.guid
end

function creature:FloatLabel(text, color)
	self:AddAnimation{
		animType = "floatlabel",
		text = text,
		color = color,
	}
end

function creature:PlayAnimation(token, anim)
	if token.sheet ~= nil then
		token.sheet:FireEventTree("animation", token, anim)
	end
end

function creature:AddAnimation(anim)
	local animations = self:get_or_add("animations", {})

	if animations.guid ~= dmhub.gameupdateid then

		animations.guid = dmhub.gameupdateid
		animations.anim = {}
	end

	animations.anim[#animations.anim+1] = anim
end

function creature:GetOrAddAnimation(anim)
	local animations = self:get_or_add("animations", {})

	if animations.guid ~= dmhub.gameupdateid then

		animations.guid = dmhub.gameupdateid
		animations.anim = {}
	end

	for _,existing in ipairs(animations.anim) do
		if existing.animType == anim.animType then
			return existing
		end
	end

	animations.anim[#animations.anim+1] = anim
	return anim
end


Commands.RegisterMacro{
    name = "tokeneffect",
    summary = "play token effect",
    doc = "Usage: /tokeneffect <effect name>\nPlays a visual effect on selected tokens.",
    completions = function(args, argIndex)
        if argIndex ~= 1 then return {} end
        local result = {}
        local dataTable = assets.emojiTable
        for k, emoji in pairs(dataTable) do
            result[#result+1] = {text = k, summary = emoji.description or k}
        end
        table.sort(result, function(a, b) return a.summary < b.summary end)
        return result
    end,
    command = function(str)
        local selectedTokens = dmhub.selectedTokens
        if selectedTokens == nil or #selectedTokens == 0 then
            return
        end

        for _,tok in ipairs(selectedTokens) do
            --(a creature selected off the board has no token to play it on.)
            if tok.onBoard then
                tok.sheet.data.PlayEffect(str, false)
            end
        end
    end,
}

--[[
TokenHud.RegisterPanel{
	id = "bleeding",
    layer = "bottom",
	create = function(token, sharedInfo)
        local resultPanel

        resultPanel = gui.Panel{
            width = 96,
            height = 96,
            bgcolor = "white",
            bgimage = "drawsteel/StatBlockIcons/condition-bleed.png",
            valign = "bottom",
            y = 40,
        }

        return resultPanel
    end,
}
]]