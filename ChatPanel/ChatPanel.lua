local mod = dmhub.GetModLoading()

-- Chat input history (up-arrow recall) persists across reloads and restarts
-- as a per-user preference setting holding the most recent entries.
local g_maxPersistedChatHistory = 20

setting{
	id = "chat:inputhistory",
	default = {},
	storage = "preference",
}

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

local CreateChatPanel

--Unread tracking: the rail's Chat button shows a new-content marker (with
--a count) for chat messages that arrived since the panel was last on
--screen. "Last viewed" is a per-game high-water server timestamp
--persisted as a preference; while the panel is shown the rail calls
--markContentSeen on its refresh cadence, riding the mark past the newest
--message. Messages the local user sent themselves never count as unread.
setting{
	id = "chat:lastviewed",
	default = {},
	storage = "preference",
}

--the same message filter the panel itself renders with: plain chat plus
--the shared-object/data messages and custom messages on the chat channel.
--Everything else belongs to the Action Log (see ActionLogPanel.lua, which
--tracks its unreads with the exact complement of this predicate).
local function IsChatMessage(message)
	return message.messageType == "chat" or message.messageType == "data" or message.messageType == "object" or (message.messageType == "custom" and rawget(message.properties, "channel") == "chat")
end

local function ChatLastViewed()
	local t = dmhub.GetSettingValue("chat:lastviewed")
	if type(t) ~= "table" then
		return nil
	end
	return t[dmhub.gameid]
end

local function ChatUnreadCount()
	local lastViewed = ChatLastViewed()
	if lastViewed == nil then
		return 0
	end
	local count = 0
	for _,message in ipairs(chat.messages) do
		if IsChatMessage(message) then
			local ts = message.timestamp
			if type(ts) == "number" and ts > lastViewed then
				local uid = nil
				pcall(function() uid = message.userid end)
				if uid ~= dmhub.userid then
					count = count + 1
				end
			end
		end
	end
	return count
end

--Absorb everything current as seen: the high-water mark becomes the newer
--of "now" and the newest chat message. Writes only when something actually
--changed state (first baseline for this game, or unread messages being
--absorbed), so an idle open panel does not churn the preference store.
local function ChatMarkViewed()
	local t = dmhub.GetSettingValue("chat:lastviewed")
	if type(t) ~= "table" then
		t = {}
	end
	local lastViewed = t[dmhub.gameid]
	local target = os.time() * 1000
	local anyNew = false
	for _,message in ipairs(chat.messages) do
		if IsChatMessage(message) then
			local ts = message.timestamp
			if type(ts) == "number" then
				if ts > target then
					target = ts
				end
				if lastViewed ~= nil and ts > lastViewed then
					anyNew = true
				end
			end
		end
	end
	if lastViewed ~= nil and not anyNew then
		return
	end
	t[dmhub.gameid] = target
	dmhub.SetSettingValue("chat:lastviewed", t)
end

DockablePanel.Register{
	name = "Chat",
	icon = "icons/standard/Icon_App_Chat.png",
	minHeight = 200,
	vscroll = false,
	--when the icon rail opens this panel as a window, put the caret in
	--the chat input right away (the content tree handles the
	--"focusPanelInput" event) so the user can just start typing.
	autoFocusInput = true,
	content = function()
		track("panel_open", {
			panel = "Chat",
			dailyLimit = 30,
		})
		return CreateChatPanel()
	end,
	hasNewContent = function()
		--first evaluation for a game baselines "viewed" at now, so
		--pre-existing history never flags as unread.
		if ChatLastViewed() == nil then
			ChatMarkViewed()
		end
		return ChatUnreadCount() > 0
	end,
	newContentCount = function()
		return ChatUnreadCount()
	end,
	markContentSeen = function()
		ChatMarkViewed()
	end,
}

local function FormatChatMessage(message)
    local text = message.message
    local nick = message.nick
    local nickColor = message.nickColor
    if nickColor.a < 0.9 then
        nickColor.r = 1
        nickColor.g = 0.8
        nickColor.b = 0.8
        nickColor.a = 1
    elseif nickColor.v < 0.6 then
        nickColor.v = 0.6
    end
    return string.format("<color=%s><b>%s:</b></color> %s", nickColor.tostring, nick, text)
end

local function CreateChatAttachmentHeader(message)
	local color = core.Color(message.nickColor)
	if color ~= nil and color.v < 0.6 then
		color.v = 0.6
	end
	return gui.Label{
		classes = {"sizeS", "fgStrong"},
		width = "100%",
		height = "auto",
		halign = "left",
		text = string.format("<b>%s:</b>", message.nick),
		color = color ~= nil and color.tostring or "white",
	}
end

--The "<nick>:" line over a message that is not plain text (attachments,
--item links in ChatItemLinks.lua).
ChatAttachmentHeader = CreateChatAttachmentHeader

local function CreateChatImageAttachment(attachment)
	local source = "md5:" .. attachment.chatAttachmentBlobId
	return gui.Panel{
		classes = {"image"},
		width = "auto",
		height = "auto",
		maxWidth = "100%",
		maxHeight = 420,
		halign = "left",
		autosizeimage = true,
		bgimageStreamed = source,
		press = function(element)
			dmhub.ViewSign(source)
		end,
		linger = function(element)
			gui.Tooltip(attachment.filename or "Image")(element)
		end,
	}
end

local function CreateChatAudioAttachment(attachment)
	local playingEvent = nil
	local playIcon
	local statusLabel

	local panel = gui.Panel{
		classes = {"bgAlt", "bordered"},
		width = 260,
		maxWidth = "100%",
		height = 48,
		halign = "left",
		flow = "horizontal",
		borderBox = true,
		hpad = 8,
		press = function(element)
			if playingEvent ~= nil and playingEvent.playing then
				playingEvent:Stop()
				playingEvent = nil
			else
				playingEvent = assets:PlayChatAudio(attachment.chatAttachmentBlobId, attachment.extension)
			end
		end,
		thinkTime = 0.1,
		think = function(element)
			local playing = playingEvent ~= nil and playingEvent.playing
			if playingEvent ~= nil and not playing then
				playingEvent = nil
			end
			playIcon.bgimage = playing and "panels/square.png" or "panels/triangle.png"
			playIcon.selfStyle.rotate = playing and 0 or 90
			statusLabel.text = playing and "Playing - click to stop" or "Click to play"
		end,
		linger = function(element)
			gui.Tooltip(attachment.filename or "Audio")(element)
		end,
	}

	playIcon = gui.Panel{
		bgimage = "panels/triangle.png",
		bgcolor = "white",
		width = 18,
		height = 18,
		halign = "center",
		valign = "center",
		rotate = 90,
	}
	statusLabel = gui.Label{
		classes = {"sizeXs", "fgMuted"},
		width = "100% available",
		height = "auto",
		halign = "left",
		valign = "center",
		textAlignment = "left",
		text = "Click to play",
	}
	panel.children = {
		gui.Panel{
			width = 30,
			height = "100%",
			flow = "none",
			playIcon,
		},
		gui.Panel{
			width = "100% available",
			height = "100%",
			flow = "vertical",
			gui.Label{
				classes = {"sizeS", "fgStrong"},
				width = "100%",
				height = "auto",
				halign = "left",
				textAlignment = "left",
				text = attachment.filename or "Audio",
			},
			statusLabel,
		},
	}
	return panel
end

local function CreateChatVideoAttachment(attachment, options)
	options = options or {}
	local finished = false
	local started = false
	local seekGuard = 0
	local videoPanel
	local replayOverlay = gui.Panel{
		classes = {"collapsed"},
		floating = true,
		width = 16,
		height = 16,
		halign = "center",
		valign = "center",
		bgimage = "panels/square.png",
		bgcolor = "#00000088",
		gui.Panel{
			bgimage = "panels/triangle.png",
			bgcolor = "white",
			width = 56,
			height = 56,
			halign = "center",
			valign = "center",
			rotate = 90,
		},
	}

	videoPanel = gui.Panel{
		classes = {"image"},
		width = "auto",
		height = "auto",
		maxWidth = options.maxWidth or "100%",
		maxHeight = options.maxHeight or 420,
		halign = options.halign or "left",
		valign = options.valign,
		autosizeimage = true,
		clip = true,
		swallowPress = options.swallowPress,
		bgimageStreamed = "md5:" .. attachment.chatAttachmentBlobId .. "###LOOPAUDIO" .. dmhub.GenerateGuid(),
		press = function(element)
			if finished then
				finished = false
				seekGuard = 4
				element.videoTime = 0
				element:PlayVideo()
			elseif element.videoPlaying then
				element:PauseVideo()
			else
				element:PlayVideo()
			end
		end,
		destroy = function(element)
			element:PauseVideo()
		end,
		pauseChatVideo = function(element)
			element:PauseVideo()
		end,
		linger = function(element)
			gui.Tooltip(attachment.filename or "Video")(element)
		end,
		thinkTime = 0.1,
		think = function(element)
			local duration = element.videoDuration or 0
			local playing = element.videoPlaying
			if not started and duration > 0 and playing then
				started = true
			end
			if seekGuard > 0 then
				seekGuard = seekGuard - 1
			elseif started and not finished and playing and duration > 0 then
				local t = element.videoTime or 0
				if t >= duration - 0.12 then
					finished = true
					element:PauseVideo()
				end
			end

			replayOverlay:SetClass("collapsed", playing or not started)
			local width = element.renderedWidth
			local height = element.renderedHeight
			if width ~= nil and width > 0 and height ~= nil and height > 0 then
				replayOverlay.selfStyle.width = width
				replayOverlay.selfStyle.height = height
			end
		end,
		replayOverlay,
	}
	return videoPanel
end

local function ShowChatVideoFullscreen(attachment)
	local modalLayer = nil
	local function CloseFullscreen()
		if modalLayer ~= nil then
			gui.CloseModalInLayer(modalLayer)
		end
	end

	local backdrop = gui.Panel{
		width = "100%",
		height = "100%",
		bgimage = "panels/square.png",
		bgcolor = "#000000dd",
		styles = ThemeEngine.GetStyles(),
		press = function(element)
			CloseFullscreen()
		end,
		escape = function(element)
			CloseFullscreen()
		end,
		escapeActivates = true,
		escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
		CreateChatVideoAttachment(attachment, {
			maxWidth = "90%",
			maxHeight = "90%",
			halign = "center",
			valign = "center",
			swallowPress = true,
		}),
	}
	modalLayer = gui.ShowModal(backdrop)
end

local function RenderChatAttachment(attachment, message)
	local attachmentPanel
	if attachment.mediaType == "video" then
		attachmentPanel = CreateChatVideoAttachment(attachment)
	elseif attachment.mediaType == "audio" then
		attachmentPanel = CreateChatAudioAttachment(attachment)
	else
		attachmentPanel = CreateChatImageAttachment(attachment)
	end

	return gui.Panel{
		classes = {"chatMessage"},
		width = "100%",
		height = "auto",
		flow = "vertical",
		halign = "left",
		linger = function(element)
			gui.Tooltip(DescribeServerTimestamp(message.timestamp))(element)
		end,
		CreateChatAttachmentHeader(message),
		gui.Panel{
			width = "100%",
			height = "auto",
			attachmentPanel,
		},
	}
end

--- @class ChatAttachmentMessage: GameType
--- @field new fun(o?: table): ChatAttachmentMessage
ChatAttachmentMessage = RegisterGameType("ChatAttachmentMessage")
ChatAttachmentMessage.channel = "chat"
ChatAttachmentMessage.chatAttachmentBlobId = false
ChatAttachmentMessage.mediaType = "image"
ChatAttachmentMessage.filename = "Attachment"
ChatAttachmentMessage.extension = ""
ChatAttachmentMessage.width = 0
ChatAttachmentMessage.height = 0

function ChatAttachmentMessage:Render(message)
	return RenderChatAttachment(self, message)
end

--- @class ChatImageMessage: GameType
--- @field new fun(o?: table): ChatImageMessage
ChatImageMessage = RegisterGameType("ChatImageMessage")
ChatImageMessage.channel = "chat"
ChatImageMessage.chatImageBlobId = false
ChatImageMessage.filename = "Image"
ChatImageMessage.width = 0
ChatImageMessage.height = 0

function ChatImageMessage:Render(message)
	return RenderChatAttachment({
		chatAttachmentBlobId = self.chatImageBlobId,
		mediaType = "image",
		filename = self.filename,
		width = self.width,
		height = self.height,
	}, message)
end

local CreateChatMessagePanel = function(message)
    local m_message = message
	local complete = false
	return gui.Label{
		classes = {"chatMessage", "sizeS", cond(message.isLocal, "fgMuted", "fgStrong")},
		halign = "left",
		markdown = true,
		text = FormatChatMessage(message),
        linger = function(element)
            gui.Tooltip(DescribeServerTimestamp(m_message.timestamp))(element)
        end,
		refreshMessage = function(element, message)
			if complete then
				return
			end

            m_message = message

			element.text = FormatChatMessage(message)
			if message.isComplete then
				complete = true
			end
		end
	}
end

local CreateObjectMessagePanel = function(message)
	local objectInfo = nil
	local options = {
		summary = true,
        width = 340,
        noninteractive = true,
	}
	local params = {}
	if message.properties ~= nil then
		objectInfo = message.properties.ability

		if message.properties.charid ~= nil then
			params.token = dmhub.GetTokenById(message.properties.charid)
		end
	end

	if message.tableid ~= nil and objectInfo == nil then
		local dataTable = dmhub.GetTable(message.tableid)
		objectInfo = dataTable[message.objectid] --[[@as table]]
	end

	local renderPanel = nil
	if objectInfo ~= nil then
		renderPanel = objectInfo:Render(options, params)
	end

	return gui.Panel{
		id = "SharedObjectPanel",
		classes = {"chatMessage"},
		gui.Label{
			classes = {"chatMessage"},
			text = message.formattedText,
		},
		renderPanel,
	}
end


local CreateDataMessagePanel = function(message)

	local renderPanel = message.data:Render({summary = true}, {})

	return gui.Panel{
		idprefix = "SharedObjectPanel",
		classes = {"chatMessage"},
		gui.Label{
			classes = {"chatMessage"},
			markdown = true,
			text = message.formattedText,
		},
		renderPanel,
	}
end

local CreateCustomMessagePanel = function(message)
    --gets refreshMessage on message update.
    --pcall: a message may come from a client running a newer mod version whose
    --message type is not registered here; reading .Render on an unknown type raises.
    local panel = nil
    pcall(function() panel = message.properties:Render(message) end)
    if panel == nil then
        if devmode() then
            return gui.Label{
				classes = {"sizeS", "chatMessage", "warning"},
                textAlignment = "center",
                width = "100%",
                height = "auto",
                text = "Failed to render custom message: " .. tostring(message.properties.typeName) .. " (devmode only message)",
            }
        else
            --just return a dummy panel so we won't try this again, since it was unable to render.
            return gui.Panel{
                width = 1,
                height = 1,
            }
        end
    end
    return panel
end

local rightClickHandler = function(element)
	local entries = {}
	local properties = element.data.message.properties
	local mediaType = nil
	local attachmentBlobId = nil
	if properties ~= nil then
		pcall(function() mediaType = properties.mediaType end)
		if mediaType == "image" or mediaType == "video" then
			pcall(function() attachmentBlobId = properties.chatAttachmentBlobId end)
		else
			pcall(function() attachmentBlobId = properties.chatImageBlobId end)
			if attachmentBlobId ~= nil then
				mediaType = "image"
			end
		end
	end
	if attachmentBlobId ~= nil and attachmentBlobId ~= false and mediaType == "image" then
		entries[#entries+1] = {
			text = "View Image in Browser",
			click = function()
				dmhub.OpenImageAssetURL(attachmentBlobId)
				element.popup = nil
			end,
		}
	elseif attachmentBlobId ~= nil and attachmentBlobId ~= false and mediaType == "video" then
		entries[#entries+1] = {
			text = "View Video Fullscreen",
			click = function()
				element:FireEventTree("pauseChatVideo")
				ShowChatVideoFullscreen(properties)
				element.popup = nil
			end,
		}
		entries[#entries+1] = {
			text = "View Video in Browser",
			click = function()
				dmhub.OpenImageAssetURL(attachmentBlobId)
				element.popup = nil
			end,
		}
	end

	if dmhub.isDM then
		local gmonly = element.data.message.gmonly
		entries[#entries+1] = {
					text = "Delete Message",
					click = function()
						element.data.message:Delete()
						element.popup = nil
					end,
				}
		entries[#entries+1] = {
					text = "Clear Chat",
					click = function()
                        Commands.clear()
						element.popup = nil
					end,
				}
		entries[#entries+1] = {
					text = cond(gmonly, "Reveal to players", "Hide from players"),
					click = function()
						element.data.message.gmonly = not gmonly
						element.popup = nil
					end,
				}
	end

	if #entries > 0 then
		element.popup = gui.ContextMenu{
			entries = entries,
		}
	end
end

local CreateSingleChatPanel = function(message)
	local result
    if message.messageType == "chat" then
        result = CreateChatMessagePanel(message)
	elseif message.messageType == "object" then
		result = CreateObjectMessagePanel(message)
	elseif message.messageType == "data" then
		result = CreateDataMessagePanel(message)
    elseif message.messageType == "custom" then
        result = CreateCustomMessagePanel(message)
    end

	if result ~= nil then
		result.data.message = message
		if result.events == nil then
			result.events = {}
		end
		result.events.rightClick = rightClickHandler
	end

	return result
end

function creature:CurrentlySpokenLanguage(languages_known)
    local creature = self
    languages_known = languages_known or self:LanguagesKnown()
    if creature == nil or languages_known == nil then
        print("SPEECH:: NO LANG")
        return nil
    end

    local langTable = dmhub.GetTable(Language.tableName) or {}
    if creature:has_key("languageSpeaking") and langTable[creature.languageSpeaking] and not rawget(langTable[creature.languageSpeaking], "hidden") then
        print("SPEECH:: SET LANG", creature.languageSpeaking)
        return creature.languageSpeaking
    end

    local monsterBand = nil
    if self:IsMonster() then
        monsterBand = self:MonsterGroup()
        if monsterBand ~= nil then
            monsterBand = monsterBand.name
        end
    end

    local best = nil
    local bestScore = nil
    for key,_ in pairs(languages_known) do
        local langInfo = langTable[key]
        if langInfo ~= nil and (not rawget(langInfo,"hidden")) then
            local score = langInfo.commonality
            print("SPEECH:: SCORE", langInfo.name, "speakers", langInfo.speakers, "BAND", monsterBand)
            if monsterBand and string.find(langInfo.speakers, monsterBand) then
                score = score + 1000
            end
            if score >= (bestScore or 0) then
                best = key
                bestScore = score
            end
        end
    end

    return best
end

--- The language a creature uses to be understood by `listeners`: the one it knows
--- that the most of them know, the more common one on a tie (Caelian). When it shares
--- none with them it speaks as usual (CurrentlySpokenLanguage); nil means it speaks none.
--- @param listeners CharacterToken[]
--- @return string|nil
function creature:LanguageForListeners(listeners)
    local own = self:CurrentlySpokenLanguage()
    --copied first: LanguagesKnown returns a cached table that is refilled in place.
    local candidates = {}
    for langid,known in pairs(self:LanguagesKnown()) do
        if known then
            candidates[#candidates+1] = langid
        end
    end
    table.sort(candidates)

    local langTable = dmhub.GetTable(Language.tableName) or {}
    local best = nil
    local bestCount = 0
    local bestCommonality = 0
    for _,langid in ipairs(candidates) do
        local langInfo = langTable[langid]
        if langInfo ~= nil and (not rawget(langInfo, "hidden")) then
            local count = 0
            for _,listener in ipairs(listeners) do
                local props = listener.properties
                if props ~= nil and props:LanguagesKnown()[langid] then
                    count = count + 1
                end
            end
            local commonality = langInfo.commonality or 0
            if count > 0 and (count > bestCount
                or (count == bestCount and commonality > bestCommonality)
                or (count == bestCount and commonality == bestCommonality and langid == own)) then
                best = langid
                bestCount = count
                bestCommonality = commonality
            end
        end
    end

    return best or own
end

--- The language a creature uses when talking to the heroes (the players): see
--- LanguageForListeners. Every live hero on the map listens; with none it speaks as usual.
--- @return string|nil
function creature:LanguageForHeroes()
    local selfToken = dmhub.LookupToken(self)
    local listeners = {}
    for _,tok in ipairs(dmhub.allTokens) do
        if tok ~= selfToken and tok.valid and (not tok.despawned) and tok.properties ~= nil
            and tok.properties:IsHero() and not tok.properties:IsDead() then
            listeners[#listeners+1] = tok
        end
    end
    if #listeners == 0 then
        return self:CurrentlySpokenLanguage()
    end
    return self:LanguageForListeners(listeners)
end

local function SetCurrentLanguage(token, langid)
    token:ModifyProperties{
        description = "Set Language",
        undoable = false,
        execute = function()
            token.properties.languageSpeaking = langid
        end
    }
end

--Longer in-character messages are cut short in the speech bubble; chat keeps the whole message.
local g_speechBubbleMaxChars = 120

--- Turns an in-character chat message into the text of the speech bubble over the token.
--- The bubble draws no markdown and types its text out letter by letter, so markdown
--- symbols and rich text tags such as <b> would show as raw characters: they are removed.
--- A message longer than g_speechBubbleMaxChars is cut short and ends in "...".
--- @param text string The message as typed into chat.
--- @return string
local function SpeechBubbleText(text)
    text = text:gsub("</?%a[^<>]*>", "")
    text = text:gsub("%[([^%]]*)%]%([^%)]*%)", "%1")
    text = text:gsub("%*+", ""):gsub("~~", ""):gsub("`+", ""):gsub("__", "")
    --_italic_ markers, but not the underscore inside a word like snake_case
    text = (" " .. text .. " "):gsub("([%s%p])_([^_]+)_([%s%p])", "%1%2%3")
    text = text:gsub("\n#+%s*", "\n"):gsub("^%s*#+%s*", "")
    text = string.trim((text:gsub("%s+", " ")))

    local length = utf8.len(text)
    if (length or #text) > g_speechBubbleMaxChars then
        --cut between characters, never inside a multi-byte letter
        local cutAt = g_speechBubbleMaxChars - 2
        if length ~= nil then
            cutAt = utf8.offset(text, cutAt)
        end
        local shortened = text:sub(1, cutAt - 1)
        --end on a whole word when one ends near the cut
        local lastSpace = shortened:match(".*()%s")
        if lastSpace ~= nil and lastSpace > #shortened - 20 then
            shortened = shortened:sub(1, lastSpace - 1)
        end
        text = string.trim(shortened) .. "..."
    end
    return text
end

local g_settingChatOOC = setting{
    id = "chatspeaker",
    default = true,
    storage = "pergamepreference",
}

--any chat panels that have errors we don't re-try.
local g_errorPanels = {}

CreateChatPanel = function()

	local children = {}
	local messagePanels = {}
	--- @type fun(path: string)
	local UploadChatImage = nil
	local fileDragOverlay = nil
	--- @type Label
	local fileDragLabel = nil
	local imageDropExtensions = {
		".png", ".jpg", ".jpeg", ".webp",
		".mp4", ".webm",
		".mp3", ".wav", ".ogg",
	}

	local function SetImageDropPreview(paths)
		if fileDragOverlay == nil or fileDragOverlay.valid == false then
			return
		end

		if paths == nil then
			fileDragOverlay:SetClass("collapsed", true)
			return
		end

		local count = #paths
		if count == 1 then
			fileDragLabel.text = "Release to post this attachment in chat"
		else
			fileDragLabel.text = string.format("Release to post %d attachments in chat", count)
		end
		fileDragOverlay:SetClass("collapsed", false)
	end

	--The same overlay while an item (a map, scene, journal entry, character)
	--is dragged over the chat; nil hides it. See ChatItemLinks.lua.
	local function SetItemDropPreview(text)
		if fileDragOverlay == nil or fileDragOverlay.valid == false then
			return
		end
		if text == nil then
			fileDragOverlay:SetClass("collapsed", true)
			return
		end
		fileDragLabel.text = text
		fileDragOverlay:SetClass("collapsed", false)
	end

	local function DropChatImages(element, paths)
		SetImageDropPreview(nil)
		for _,path in ipairs(paths) do
			UploadChatImage(path)
		end
	end

	local chatPanel = gui.Panel{
		id = "chat-panel",
		dragAndDropExtensions = imageDropExtensions,
		dragfilesenter = function(element, paths)
			SetImageDropPreview(paths)
		end,
		dragfilesleave = function(element)
			SetImageDropPreview(nil)
		end,
		dropfiles = DropChatImages,
		vscroll = true,
		hideObjectsOutOfScroll = true,
		hpad = 6,
		height = "100% available",
        width = "100%-12",


		styles = {
			{
				-- bgcolor = "black",
				halign = "center",
				valign = "bottom",
				width = "100%",
				flow = "vertical",
			},
			{
				selectors = {"panel", "chatMessage"},
				width = "100%",
				height = "auto",
				valign = "bottom",
				halign = "left",
				flow = "vertical",
				vmargin = 0,
			},
			{
				selectors = {"label", "chatMessage"},
				textAlignment = "topleft",
				halign = "left",
				valign = "bottom",
				width = "100%-6",
				height = "auto",
				vmargin = 0,
				lmargin = 6,
			},
            {
                selectors = {"unknownLanguage"},
                fontFace = "Tengwar",
            }
		},

        thinkTime = 0.6,

		events = {
            think = function(element)
                local lastLanguagesKnown = element.data.lastLanguagesKnown or {}

                local count = 0
                local equal = true
                for key,_ in pairs(creature:try_get("g_languagesKnownLocally", {})) do
                    if lastLanguagesKnown[key] == nil then
                        equal = false
                        break
                    end
                    count = count + 1
                end

                if equal then
                    for _,_ in pairs(lastLanguagesKnown) do
                        count = count-1
                    end

                    equal = (count == 0)
                end

                if not equal then
                    element.data.lastLanguagesKnown = table.shallow_copy(creature:try_get("g_languagesKnownLocally", {}))
                    element:FireEventTree("refreshLanguages")
                end
            end,

			create = "refreshChat",
			refreshChat = function(element, changeInfo)
				--dev:diceperf -- time this handler (see engine settings.txt).
				local perfLog = dmhub.GetSettingValue("dev:diceperf")
				local perfStart = perfLog and os.clock() or 0

				--INCREMENTAL PATH: same contract as ActionLogPanel's refreshChat (see
				--ChatPanel.cs RefreshLua). For a non-structural change on an
				--already-built chat, only the changed message panels are touched;
				--everything else, including this scroll panel's children list, is left
				--alone. Structural changes and the panel-create event (changeInfo ==
				--nil) fall through to the full pass below.
				if changeInfo ~= nil and (not changeInfo.structural) and element.data.init then
					--Removed messages (chat is pruned past 128 messages on every send, so
					--this is routine): destroy just that message's panel.
					for key,_ in pairs(changeInfo.removed or {}) do
						local child = messagePanels[key]
						messagePanels[key] = nil
						if child ~= nil and child.valid then
							child:DestroySelf()
						end
					end

					local anyNew = false
					for key,_ in pairs(changeInfo.changed) do
						--chat.GetRollInfo is a by-key lookup of the same message wrappers
						--chat.messages holds (any message type, despite the name).
						local message = chat.GetRollInfo(key)
						if message ~= nil then
							local child = messagePanels[key]
							if child ~= nil and (not child.valid) then
								messagePanels[key] = nil
								child = nil
							end
							if child ~= nil then
								child:FireEvent("refreshMessage", message)
							elseif message.messageType == "chat" or message.messageType == "data" or message.messageType == "object" or (message.messageType == "custom" and rawget(message.properties, "channel") == "chat") then
								if not g_errorPanels[key] then
									--safely try to create the message panel. If it fails, we just skip it.
									local ok, result

									if devmode() then
										--call unsafely as a dev. We want to get errors.
										result = CreateSingleChatPanel(message)
										ok = true
									else
										ok, result = pcall(CreateSingleChatPanel, message)
									end

									if ok then
										child = result
									else
										dmhub.CloudError(string.format("Error creating chat panel in ChatPanel: messageType=%s error=%s", tostring(message.messageType), tostring(result)))
										g_errorPanels[key] = true
									end
								end

								if child ~= nil then
									messagePanels[key] = child
									child:FireEvent("refreshMessage", message)
									element:AddChild(child)
									anyNew = true
								end
							end
						end
					end

					if anyNew then
						element:FireEvent("moveToBottomNowAndDelayed")
						audio.FireSoundEvent("UI.ChatMsgRegular")
					end

					if perfLog then
						print(string.format("DICEPERF-LUA:: ChatPanel refreshChat INCREMENTAL total=%.1fms", (os.clock() - perfStart) * 1000))
					end
					return
				end

				local newMessagePanels = {}
				local children = {}
				local newMessage = false
				local freshNewMessage = false
				-- Only chime for messages whose server timestamp is recent. This
				-- suppresses replayed history -- panel mount, dock reopen, and any
				-- batched/late snapshot delivery on (re)connect.
				local nowMs = os.time() * 1000
				for i,message in ipairs(chat.messages) do
                    if message.messageType == "chat" or message.messageType == "data" or message.messageType == "object" or (message.messageType == "custom" and rawget(message.properties, "channel") == "chat") then
                        local isNew = (messagePanels[message.key] == nil)
						if isNew then
							newMessage = true
						end
                        if isNew and element.data.init then
                            freshNewMessage = true
                        end
                        local child = messagePanels[message.key]
                        
                        if child == nil and (not g_errorPanels[message.key]) then
                            --safely try to create the message panel. If it fails, we just skip it.
                            local ok, result

                            if devmode() then
                                --call unsafely as a dev. We want to get errors.
                                result = CreateSingleChatPanel(message)
                                ok = true
                            else
                                ok, result = pcall(CreateSingleChatPanel, message)
                            end

                            if ok then
                                child = result
                            else
                                dmhub.CloudError(string.format("Error creating chat panel in ChatPanel: messageType=%s error=%s", tostring(message.messageType), tostring(result)))
                                g_errorPanels[message.key] = true
                            end
                        end

                        if child ~= nil then
                            newMessagePanels[message.key] = child
                            child:FireEvent("refreshMessage", message)
                            children[#children+1] = child
                        end
                    end
				end

				messagePanels = newMessagePanels
				element.children = children
                element.data.init = true

				if perfLog then
					print(string.format("DICEPERF-LUA:: ChatPanel refreshChat total=%.1fms msgs=%d", (os.clock() - perfStart) * 1000, #chat.messages))
				end

				--go to the bottom if we have new messages
				if newMessage then
					element:FireEvent("moveToBottomNowAndDelayed")
				end

				if freshNewMessage then
					audio.FireSoundEvent("UI.ChatMsgRegular")
				end
			end,

			moveToBottomNowAndDelayed = function(element)
				element:FireEvent("moveToBottom")
				element:ScheduleEvent("moveToBottom", 0.05)
				element:ScheduleEvent("moveToBottom", 0.35)
			end,

			moveToBottom = function(element)
				element.vscrollPosition = 0
			end,
		},
	}

	chat.events:Listen(chatPanel)

	local history = {}
	local historyCursor = nil
	--the message the user was typing when they first pressed up-arrow. It
	--occupies a virtual slot just past the newest history entry, so down-arrow
	--from the last entry (or up-arrow from the first) returns to it.
	local historyDraft = ""

	local savedHistory = dmhub.GetSettingValue("chat:inputhistory")
	if type(savedHistory) == "table" then
		for _,entry in ipairs(savedHistory) do
			if type(entry) == "string" then
				history[#history+1] = entry
			end
		end
	end

	local function PersistHistory()
		local entries = {}
		for i = math.max(1, #history - g_maxPersistedChatHistory + 1), #history do
			entries[#entries+1] = history[i]
		end
		dmhub.SetSettingValue("chat:inputhistory", entries)
	end

	local completionChildren = {}
	local completionIsArgMode = false
	--- @type fun()
	local EscapeCompletions = nil
	local completionsPanel = gui.Panel{
		dragAndDropExtensions = imageDropExtensions,
		dragfilesenter = function(element, paths)
			SetImageDropPreview(paths)
		end,
		dragfilesleave = function(element)
			SetImageDropPreview(nil)
		end,
		dropfiles = DropChatImages,
		floating = true,

		y = -32,
		selfStyle = {
			halign = "left",
			valign = "bottom",
		},

		style = {
			width = "100%",
			height = "auto",
			flow = "vertical",
		},
		children = {
		},

		events = {
			escape = function(element)
				EscapeCompletions()
			end,
		},
	}

	local previewPanel = nil
    local speakerPanel = nil
	--- @type Input
	local inputPanel = nil

	local maxCompletions = 8

	local function BuildCompletionRow(commandText, macroInfo, pressOverride)
		local summary = macroInfo and macroInfo.summary or nil
		local doc = macroInfo and macroInfo.doc or nil

		return gui.Panel{
			bgimage = true,
			width = "100%-20",
			height = "auto",
			flow = "horizontal",
			halign = "center",
			hpad = 10,
			vpad = 2,
			data = {
				commandText = commandText,
			},
			styles = ThemeEngine.MergeTokens({
				{
					bgcolor = "clear",
				},
				{
					selectors = {"hover"},
					bgcolor = "@accent",
				},
				{
					selectors = {"selected"},
					bgcolor = "@accent",
				},
			}),
			hover = doc ~= nil and gui.Tooltip(doc) or nil,
			press = pressOverride or function(element)
				inputPanel.text = element.data.commandText .. " "
				inputPanel.caretPosition = string.len(inputPanel.text)
				inputPanel.hasFocus = true
			end,
			gui.Label{
				classes = {"sizeS"},
				text = commandText,
				width = "auto",
				height = "auto",
				textAlignment = "left",
				halign = "left",
				valign = "center",
				styles = ThemeEngine.MergeTokens({
					{
						color = "@fg",
					},
					{
						selectors = {"parent:hover"},
						color = "@fgInverse",
					},
					{
						selectors = {"parent:selected"},
						color = "@fgInverse",
					},
				}),
			},
			gui.Label{
				classes = cond(summary == nil, {"sizeXs", "collapsed"}, {"sizeXs"}),
				text = summary or "",
				width = "auto",
				height = "auto",
				textAlignment = "left",
				halign = "left",
				valign = "center",
				lmargin = 8,
				styles = ThemeEngine.MergeTokens({
					{
						color = "@fgMuted",
					},
					{
						selectors = {"parent:hover"},
						color = "@bgInverse",
					},
					{
						selectors = {"parent:selected"},
						color = "@bgInverse",
					},
				}),
			},
		}
	end

	-- Parse a doc string's Usage line into {usage, args, description}
	local function ParseUsageLine(doc)
		if doc == nil then
			return nil
		end
		local usageLine, rest = string.match(doc, "^Usage:%s*([^\n]+)\n?(.*)")
		if usageLine == nil then
			return nil
		end
		-- Parse <required> and [optional] args in order of appearance
		local args = {}
		for arg in string.gmatch(usageLine, "([<%[][^>%]]+[>%]])") do
			args[#args + 1] = arg
		end
		return {
			usage = usageLine,
			args = args,
			description = rest ~= "" and rest or nil,
		}
	end

	-- Build a usage hint panel showing the command's arguments with the current one highlighted
	local function BuildUsageHintPanel(macroName, macroInfo, argIndex)
		local parsed = ParseUsageLine(macroInfo.doc)
		if parsed == nil then
			return nil
		end

		local argLabels = {}
		for i, arg in ipairs(parsed.args) do
			local isActive = (i == argIndex)
			argLabels[#argLabels + 1] = gui.Label{
				classes = {"sizeXs", cond(isActive, "fg", "fgMuted")},
				text = arg,
				width = "auto",
				height = "auto",
				halign = "left",
				valign = "center",
				lmargin = 4,
				bold = isActive,
			}
		end

		local children = {
			gui.Label{
				classes = {"sizeXs", "fg"},
				text = "/" .. macroName,
				width = "auto",
				height = "auto",
				halign = "left",
				valign = "center",
				bold = true,
			},
		}

		for _, label in ipairs(argLabels) do
			children[#children + 1] = label
		end

		local descPanel = nil
		if parsed.description ~= nil and parsed.description ~= "" then
			descPanel = gui.Label{
				classes = {"sizeXs", "fgMuted"},
				text = parsed.description,
				width = "100%-20",
				height = "auto",
				halign = "center",
				textAlignment = "left",
			}
		end

		return gui.Panel{
			classes = {"bg", "border"},
			bgimage = true,
			width = "100%",
			height = "auto",
			border = 2,
			flow = "vertical",
			vpad = 6,

			gui.Panel{
				width = "100%-20",
				height = "auto",
				halign = "center",
				flow = "horizontal",
				children = children,
			},
			descPanel,
		}
	end

	-- Count how many arguments the user has typed after the command name
	local function CountTypedArgs(text)
		-- Remove the /command part
		local afterCommand = string.match(text, "^/%S+%s(.*)$")
		if afterCommand == nil then
			return 0
		end
		-- Count arguments using SplitArgs if available, otherwise simple space split
		local count = 0
		local inQuote = false
		local hasContent = false
		for i = 1, #afterCommand do
			local c = string.sub(afterCommand, i, i)
			if c == "\"" then
				inQuote = not inQuote
				hasContent = true
			elseif c == " " and not inQuote then
				if hasContent then
					count = count + 1
					hasContent = false
				end
			else
				hasContent = true
			end
		end
		-- If we have content that wasn't followed by a space, that's the arg we're typing
		-- If text ends with space, we're about to type the next arg
		if hasContent then
			count = count + 1
		elseif string.sub(text, -1) == " " then
			count = count + 1
		end
		return count
	end

	--- @type fun(txt?: string)
	local UpdateCompletions = nil

	-- Build a press handler for argument completion rows that replaces just the current arg
	local function ArgCompletionPress(element)
		local macroName, args, partial, argIndex = Commands.GetCurrentArg(inputPanel.text)
		if macroName == nil then return end
		--GetCurrentArg returns args whenever it returns a macroName.
		---@cast args -nil
		local completionValue = element.data.commandText
		-- Rebuild: /command <previous args> <completionValue>
		local commandPrefix = string.match(inputPanel.text, "^(/%S+)") or inputPanel.text
		local parts = {commandPrefix}
		for i = 1, #args do
			parts[#parts+1] = args[i]
		end
		parts[#parts+1] = completionValue
		inputPanel.text = table.concat(parts, " ") .. " "
		inputPanel.caretPosition = string.len(inputPanel.text)
		inputPanel.hasFocus = true
		UpdateCompletions()
	end

	UpdateCompletions = function(txt)
		local text = txt or inputPanel.text
		local items = chat.GetCommandCompletions(text) or {}

		if #items == 0 then
			-- Check if we have a complete command and should show usage hints/arg completions
			local commandName = string.match(text, "^(/[%w_]+)%s")
			if commandName ~= nil then
				local macroName = string.sub(commandName, 2)
				local macroInfo = Commands.GetMacroInfo(macroName)
				if macroInfo ~= nil then
					local argIndex = CountTypedArgs(text)
					local hintPanel = nil
					if macroInfo.doc ~= nil then
						hintPanel = BuildUsageHintPanel(macroName, macroInfo, argIndex)
					end

					-- Build argument completions if available
					local argCompletionPanel = nil
					if macroInfo.completions ~= nil then
						local _, typedArgs, partial, ai = Commands.GetCurrentArg(text)
						if typedArgs ~= nil then
							--GetCurrentArg returns args and partial together, so partial is set here.
							---@cast partial -nil
							local ok, suggestions = pcall(macroInfo.completions, typedArgs, ai)
							if ok and suggestions ~= nil then
								-- Filter by partial prefix (case-insensitive)
								local lowerPartial = string.lower(partial)
								local filtered = {}
								for _, entry in ipairs(suggestions) do
									local entryText = type(entry) == "table" and entry.text or entry
									if lowerPartial == "" or string.starts_with(string.lower(entryText), lowerPartial) then
										filtered[#filtered+1] = entry
									end
								end

								if #filtered > 0 then
									completionChildren = {}
									completionIsArgMode = true
									local allChildren = {}
									for i = 1, math.min(#filtered, maxCompletions) do
										local entry = filtered[i]
										local entryText = type(entry) == "table" and entry.text or entry
										local entrySummary = type(entry) == "table" and entry.summary or nil
										local entryInfo = entrySummary and {summary = entrySummary} or nil
										local row = BuildCompletionRow(entryText, entryInfo, ArgCompletionPress)
										completionChildren[#completionChildren+1] = row
										allChildren[#allChildren+1] = row
									end

									if #filtered > maxCompletions then
										allChildren[#allChildren+1] = gui.Label{
											classes = {"sizeXs", "fgMuted"},
											text = string.format("... and %d more", #filtered - maxCompletions),
											width = "100%-20",
											height = "auto",
											halign = "center",
											textAlignment = "left",
											vpad = 4,
										}
									end

									argCompletionPanel = gui.Panel{
										classes = {"bg", "border"},
										bgimage = true,
										width = "100%",
										height = "auto",
										maxHeight = 300,
										border = 2,
										flow = "vertical",
										vscroll = #allChildren > maxCompletions,
										children = allChildren,
									}
								end
							end
						end
					end

					if hintPanel ~= nil or argCompletionPanel ~= nil then
						if argCompletionPanel == nil then
							completionChildren = {}
							completionIsArgMode = false
						end
						local children = {}
						if argCompletionPanel ~= nil then
							children[#children+1] = argCompletionPanel
						end
						if hintPanel ~= nil then
							children[#children+1] = hintPanel
						end
						completionsPanel.children = children
						return
					end
				end
			end
			completionChildren = {}
			completionIsArgMode = false
			completionsPanel.children = {}
			return
		end

		completionChildren = {}
		completionIsArgMode = false
		local allChildren = {}
		for i = 1, math.min(#items, maxCompletions) do
			local commandName = items[i]
			local macroName = commandName
			if string.starts_with(macroName, "/") then
				macroName = string.sub(macroName, 2)
			end
			local macroInfo = Commands.GetMacroInfo(macroName)
			if macroInfo == nil and dmhub.HasSetting(macroName) then
				local settingInfo = dmhub.GetSettingInfo(macroName)
				if settingInfo ~= nil then
					local parts = {}
					if settingInfo.description ~= nil and settingInfo.description ~= "" then
						local desc = settingInfo.description
						if string.len(desc) > 30 then
							desc = string.sub(desc, 1, 27) .. "..."
						end
						parts[#parts+1] = desc
					end
					if settingInfo.value ~= nil and settingInfo.value ~= "" and string.len(settingInfo.value) <= 20 then
						parts[#parts+1] = "= " .. settingInfo.value
					end
					if #parts > 0 then
						macroInfo = {summary = table.concat(parts, " ")}
					end
				end
			end
			local row = BuildCompletionRow(commandName, macroInfo)
			completionChildren[#completionChildren + 1] = row
			allChildren[#allChildren + 1] = row
		end

		if #items > maxCompletions then
			allChildren[#allChildren + 1] = gui.Label{
				classes = {"sizeXs", "fgMuted"},
				text = string.format("... and %d more", #items - maxCompletions),
				width = "100%-20",
				height = "auto",
				halign = "center",
				textAlignment = "left",
				vpad = 4,
			}
		end

		completionsPanel.children = {
			gui.Panel{
				classes = {"bg", "border"},
				bgimage = true,
				width = "100%",
				height = "auto",
				maxHeight = 300,
				border = 2,
				flow = "vertical",
				vscroll = #allChildren > maxCompletions,
				children = allChildren,
			},
		}
	end

	local CompletionsArrow = function(arrow)
		local startIndex = 1
		local endIndex = #completionChildren
		local delta = 1
		if arrow == "down" then
			startIndex = #completionChildren
			endIndex = 1
			delta = -1
		end

		local ntarget = nil
		local stop = false
		for i = startIndex, endIndex, delta do
			local child = completionChildren[i]
			if child:HasClass("selected") then
				child:SetClass("selected", false)
				stop = true
			elseif not stop then
				ntarget = i
			end
		end

		if ntarget then
			completionChildren[ntarget]:SetClass("selected", true)
			return true
		end

		return false
	end

	local GetAndClearCompletionSelected = function()
		for i,child in ipairs(completionChildren) do
			if child:HasClass("selected") then
				child:SetClass("selected", false)
				return child.data.commandText
			end
		end

		return nil
	end

	EscapeCompletions = function()
		inputPanel.hasFocus = true
	end

	local userChatMessages = {}

	previewPanel = gui.Label{
		classes = {"sizeXs"},
		dragAndDropExtensions = imageDropExtensions,
		dragfilesenter = function(element, paths)
			SetImageDropPreview(paths)
		end,
		dragfilesleave = function(element)
			SetImageDropPreview(nil)
		end,
		dropfiles = DropChatImages,
		width = "100%",
		text = "preview text",
		italics = true,
		monitorGame = mod:GetDocumentSnapshot("chatEvents").path,
		thinkTime = 0.4,

		data = {
			ellipsis = "",
			firstThink = true,
		},

		refreshGame = function(element)
			element:FireEvent("think", true)
		end,

		think = function(element, artificial)
			local doc = mod:GetDocumentSnapshot("chatEvents")

			local newChatMessages = {}

			for userid,info in pairs(doc.data) do
				local existingInfo = userChatMessages[userid]
				if existingInfo == nil or existingInfo.guid ~= info.guid then
					newChatMessages[userid] = {
						guid = info.guid,
						time = cond(element.data.firstThink, -5, dmhub.Time()),
					}
				else
					newChatMessages[userid] = existingInfo
				end
			end

			userChatMessages = newChatMessages

			local users = {}
			for userid,info in pairs(userChatMessages) do
				if userid ~= dmhub.loginUserid and info.time > dmhub.Time()-5 then
					local name = dmhub.GetDisplayName(userid)
					users[#users+1] = name
				end
			end

			table.sort(users)
			if #users == 0 then
				element.text = ""
				element.data.ellipsis = ""
			else
				if not artificial then
					if #element.data.ellipsis < 3 then
						element.data.ellipsis = element.data.ellipsis .. "."
					else
						element.data.ellipsis = ""
					end
				end
				local names = pretty_join_list(users)
				element.text = string.format("%s %s typing%s", names, cond(#users == 1, "is", "are"), element.data.ellipsis)
			end

			element.data.firstThink = false
		end,
	}

    --- @type creature
    local m_speakingCreature = nil
    local m_languagesKnown = nil
    local m_languagesKnownUpdate = nil

    speakerPanel = gui.Panel{
		dragAndDropExtensions = imageDropExtensions,
		dragfilesenter = function(element, paths)
			SetImageDropPreview(paths)
		end,
		dragfilesleave = function(element)
			SetImageDropPreview(nil)
		end,
		dropfiles = DropChatImages,
        styles = ThemeEngine.MergeTokens{
            {
                selectors = {"speaker"},
                hpad = 4,
                width = 40,
            },
            {
                selectors = {"speaker", "hover", "~selected"},
				bgimage = true,
                bgcolor = "@bgInverse",
                color = "@fgInverse",
                brightness = 1.2,
            },
            {
                selectors = {"speaker", "selected"},
				bgimage = true,
                bgcolor = "@bgInverse",
                color = "@fgInverse",
            },
        },
        flow = "horizontal",
        --In a narrow chat window the language picker moves to a second line.
        --It used to stick out past the edge of the window.
        wrap = true,
        width = "100%",
        height = "auto",
        create = function(element)
            element:FireEventTree("refreshSelectedTokens")
        end,
        refreshSelectedTokens = function(element)
        end,

        gui.Label{
            classes = {"sizeS", "speaker", "selected"},
			valign = "bottom",
            text = "OOC",
            textWrap = false,
            press = function(element)
                g_settingChatOOC:Set(true)
                element.parent:FireEventTree("refreshSelectedTokens")
                inputPanel.hasFocus = true
            end,
            refreshSelectedTokens = function(element)
                local tokens = dmhub.selectedOrPrimaryTokens
                element:SetClass("selected", g_settingChatOOC:Get() or tokens == nil or #tokens == 0 or #tokens > 1)
            end,
            send = function(element, text)
                if element:HasClass("selected") or string.starts_with(text, "/") then
                    chat.Send(text)
                end
            end,
        },
        gui.Label{
            classes = {"speaker", "sizeXxs"},
			valign = "bottom",
            width = 120,
			height = 20,
            press = function(element)
                g_settingChatOOC:Set(false)
                element.parent:FireEventTree("refreshSelectedTokens")
                inputPanel.hasFocus = true
            end,
            refreshSelectedTokens = function(element)
                local tokens = dmhub.selectedOrPrimaryTokens
                if tokens == nil or #tokens == 0 or #tokens > 1 then
                    element:SetClass("collapsed", true)
                    element:SetClass("selected", false)
                    return
                end

                element:SetClass("collapsed", false)
                element:SetClass("selected", not g_settingChatOOC:Get())

                local token = tokens[1]
                m_speakingCreature = token.properties
                m_languagesKnown = m_speakingCreature:LanguagesKnown()
                m_languagesKnownUpdate = dmhub.ngameupdate
                local name = creature.GetTokenDescription(token)
                element.text = name
            end,
            send = function(element, text)
                if element:HasClass("selected") and (not string.starts_with(text, "/")) then
                    local tokenid = nil
                    local tokens = dmhub.selectedOrPrimaryTokens
                    if #tokens > 0 then
                        tokenid = tokens[1].charid
                    end

                    if tokenid ~= nil then
                        local speaker = tokens[1]
                        local languagesKnown = speaker.properties:LanguagesKnown()
                        local langid = creature.CurrentlySpokenLanguage(m_speakingCreature, languagesKnown)
                        chat.SendCustom(
                            InCharacterChatMessage.new{
                                channel = "chat",
                                charname = creature.GetTokenDescription(speaker),
                                text = text,
                                tokenid = tokenid,
                                langid = langid,
                            }
                        )

                        --Also say it aloud over the token. Players who don't know the
                        --language see the bubble in its unreadable font, as in chat.
                        --Only a token you control can carry the bubble; others get the chat line alone.
                        --A creature hidden from players gets none: its bubble would pop up when it is revealed.
                        local hiddenFromPlayers = speaker.invisibleToPlayers
                            or speaker.properties:try_get("_tmp_hiddenFromPlayers") == true
                        if speaker.canControl and not hiddenFromPlayers then
                            --a creature with no language makes noise, not words
                            local bubbleText = "..."
                            if langid ~= nil then
                                bubbleText = SpeechBubbleText(text)
                            end
                            speaker:ModifyProperties{
                                description = "Speech",
                                undoable = false,
                                execute = function()
                                    speaker.properties:CharacterSpeech{
                                        text = bubbleText,
                                        langid = langid,
                                    }
                                end,
                            }
                        end
                    else
                        chat.Send(text)
                    end
                end
            end,
        },

        gui.Dropdown{
            width = 186,
            height = 20,
            fontSize = 12,
            sort = true,
            monitorAssets = "ObjectTables",
            refreshAssets = function(element)
                --a hard refresh (view-as-player, an EotW test's switch into or
                --out of player-host mode) reloads the codemods while this old
                --panel still lives; its Language global has been reset and
                --has no tableName until DMHub Game Rules reloads.
                if mod.unloaded then
                    return
                end
                local options = {}
                for key,language in unhidden_pairs(dmhub.GetTable(Language.tableName) or {}) do
                    options[#options+1] = {
                        id = key,
                        text = language:DisplayNameWithDetail(),
                        hidden = function()
                            if m_languagesKnownUpdate ~= dmhub.ngameupdate then
                                m_languagesKnownUpdate = dmhub.ngameupdate
                                m_languagesKnown = m_speakingCreature:LanguagesKnown()
                            end

                            return m_languagesKnown == nil or (not m_languagesKnown[key])
                        end,
                    }
                end
                element.options = options
                element.data.init = true
            end,

            create = function(element)
                element:FireEvent("refreshAssets")
            end,
            options = {},


            refreshSelectedTokens = function(element)
                if not element.data.init then
                    element:FireEvent("refreshAssets")
                end
                local tokens = dmhub.selectedOrPrimaryTokens
                if tokens == nil or #tokens == 0 or #tokens > 1 or g_settingChatOOC:Get() then
                    element:SetClass("collapsed", true)
                    return
                end

                element:SetClass("collapsed", false)
                element.idChosen = creature.CurrentlySpokenLanguage(m_speakingCreature, m_languagesKnown) or ""
            end,

            change = function(element)
                ---@cast element Dropdown
                local tokens = dmhub.selectedOrPrimaryTokens
                if tokens == nil or #tokens == 0 or #tokens > 1 then
                    element:SetClass("collapsed", true)
                    return
                end

                SetCurrentLanguage(tokens[1], element.idChosen)
                element:FireEventTree("refreshSelectedTokens")
            end,
        },
    }

	local chatRealTimeUpdateTime = 0

	inputPanel = gui.Input{
        classes = {"inputFaded"},
		dragAndDropExtensions = imageDropExtensions,
		dragfilesenter = function(element, paths)
			SetImageDropPreview(paths)
		end,
		dragfilesleave = function(element)
			SetImageDropPreview(nil)
		end,
		dropfiles = DropChatImages,
		placeholderText = "Enter Chat...",
		width = "100%-50",
        minHeight = 24,
        maxHeight = 300,
		height = "auto",
		lineType = "MultiLineSubmit",
		characterLimit = 4096,
        consumeTab = true,
		acceptImagePaste = true,
		events = {
			pasteimage = function(element)
				UploadChatImage("CLIPBOARD")
			end,
			deselect = function(element)
				--UpdateCompletions("")
                print("INPUT:: DESELECT")
			end,
			tab = function(element)
				local items = chat.GetCommandCompletions(inputPanel.text)
				if #items == 1 then
					inputPanel.text = items[1] .. " "
					inputPanel.caretPosition = string.len(inputPanel.text)
					UpdateCompletions()
					element.hasFocus = true
					return
				end

				-- Try argument completion if exactly one match
				if #items == 0 and #completionChildren == 1 then
					local commandText = completionChildren[1].data.commandText
					if commandText ~= nil then
						ArgCompletionPress(completionChildren[1])
					end
				end
			end,
			uparrow = function(element)
				---@cast element Input
				if CompletionsArrow("up") then
					return
				end

				if #history == 0 then
					return
				end

				local newText
				if historyCursor == nil then
					--leaving the draft: stash it so down-arrow can bring it back.
					historyDraft = element.text
					historyCursor = #history
					newText = history[historyCursor]
				else
					historyCursor = historyCursor - 1
					if historyCursor < 1 then
						--wrapped past the oldest entry: back to the draft.
						historyCursor = nil
						newText = historyDraft
					else
						newText = history[historyCursor]
					end
				end

				element.text = newText
				element.caretPosition = element.text:len()
				element.selectionAnchorPosition = 0

				UpdateCompletions()
			end,
			downarrow = function(element)
				---@cast element Input
				if CompletionsArrow("down") then
					return
				end

				if #history == 0  or historyCursor == nil then
					return
				end

				local newText
				historyCursor = historyCursor+1
				if historyCursor > #history then
					--past the newest entry: restore the draft.
					historyCursor = nil
					newText = historyDraft
				else
					newText = history[historyCursor]
				end

				element.text = newText
				element.caretPosition = element.text:len()
				element.selectionAnchorPosition = 0

				UpdateCompletions()
			end,
			edit = function(element)
				if historyCursor ~= nil and element.text ~= history[historyCursor] then
					--the user edited a recalled entry; it becomes the new draft.
					historyCursor = nil
				end
				chat.PreviewChat(element.text)

				UpdateCompletions()

				--send real time updates here.
				if element.text == "" or string.starts_with(element.text, "/") then

					local doc = mod:GetDocumentSnapshot("chatEvents")
					if doc.data[dmhub.loginUserid] ~= nil then
						doc:BeginChange()
						doc.data[dmhub.loginUserid] = nil
						doc:CompleteChange("Preview chat", {undoable = false})
					end

				elseif dmhub.Time() > chatRealTimeUpdateTime + 1 then
					local doc = mod:GetDocumentSnapshot("chatEvents")
					doc:BeginChange()
					doc.data[dmhub.loginUserid] = {
						guid = dmhub.GenerateGuid(),
					}
					doc:CompleteChange("Preview chat", {undoable = false})

					chatRealTimeUpdateTime = dmhub.Time()
				end
			end,
			submit = function(element)
				---@cast element Input

				local completionText = GetAndClearCompletionSelected()
				if completionText ~= nil then
					if completionIsArgMode then
						-- Replace just the current arg, preserving previous args
						local macroName, args, partial, argIndex = Commands.GetCurrentArg(element.text)
						--Arg mode is only set by UpdateCompletions after GetCurrentArg parsed this same
						--text (every edit re-runs it), so args is present.
						---@cast args -nil
						local commandPrefix = string.match(element.text, "^(/%S+)") or element.text
						local parts = {commandPrefix}
						for i = 1, #args do
							parts[#parts+1] = args[i]
						end
						parts[#parts+1] = completionText
						element.text = table.concat(parts, " ") .. " "
					else
						element.text = completionText .. " "
					end
					element.hasFocus = true
					element.caretPosition = string.len(element.text)
					UpdateCompletions()
					return
				end

				local doc = mod:GetDocumentSnapshot("chatEvents")
				if doc.data[dmhub.loginUserid] ~= nil then
					doc:BeginChange()
					doc.data[dmhub.loginUserid] = nil
					doc:CompleteChange("Preview chat", {undoable = false})
				end

                speakerPanel:FireEventTree("send", element.text)

				historyCursor = nil
				historyDraft = ""

				if element.text ~= "" and history[#history] ~= element.text then
					history[#history+1] = element.text
					PersistHistory()
				end

				element.text = ""

				element.hasFocus = true
				chat.PreviewChat("")

				UpdateCompletions()
			end,
			sendchat = function(element)
				--this includes a chat being sent by rolling dice.
				--Does not include executing a command.
			end,
			slash = function(element)
				---@cast element Input
				element.hasFocus = true
				element.text = "/"
				element.caretPosition = 1
				element.selectionAnchorPosition = nil
				chat.PreviewChat("/")

				UpdateCompletions()
			end,
			--the rail window hosting this panel was opened or raised by a
			--user gesture (see autoFocusInput in the registration): focus
			--the input so typing starts a message immediately.
			focusPanelInput = function(element)
				element.hasFocus = true
			end,
		},
	}

	local pendingUploadCount = 0
	local uploadStatusPanel = gui.Panel{
		classes = {"collapsed"},
		dragAndDropExtensions = imageDropExtensions,
		dragfilesenter = function(element, paths)
			SetImageDropPreview(paths)
		end,
		dragfilesleave = function(element)
			SetImageDropPreview(nil)
		end,
		dropfiles = DropChatImages,
		width = "100%-50",
		height = "auto",
		halign = "center",
		flow = "vertical",
	}

	fileDragLabel = gui.Label{
		classes = {"bgAlt", "bordered", "borderInfo", "info"},
		width = "80%",
		height = 54,
		halign = "center",
		valign = "center",
		fontSize = 15,
		textAlignment = "center",
		text = "Release to post this attachment in chat",
	}

	fileDragOverlay = gui.Panel{
		classes = {"collapsed", "bordered", "borderInfo"},
		floating = true,
		interactable = false,
		width = "100%-12",
		height = "100%-12",
		halign = "center",
		valign = "center",
		bgcolor = "clear",
		borderWidth = 2,
		fileDragLabel,
	}

	local function RemoveUploadStatus(uploadPanel)
		if uploadPanel == nil or uploadPanel.valid == false then
			return
		end

		uploadStatusPanel:RemoveChild(uploadPanel)
		pendingUploadCount = math.max(0, pendingUploadCount-1)
		uploadStatusPanel:SetClass("collapsed", pendingUploadCount == 0)
	end

	local function CreateUploadStatus(filename)
		local statusLabel = gui.Label{
			classes = {"fgMuted"},
			width = "100%",
			height = 14,
			fontSize = 11,
			textAlignment = "left",
			text = string.format("Uploading %s", filename),
		}

		local progressBar = gui.ProgressBar{
			width = "100%",
			height = 14,
			fontSize = 9,
			value = 0,
		}

		local uploadPanel = gui.Panel{
			classes = {"bgAlt", "bordered"},
			width = "100%",
			height = "auto",
			flow = "vertical",
			borderBox = true,
			hpad = 6,
			vpad = 4,
			vmargin = 2,

			removeUploadStatus = function(element)
				RemoveUploadStatus(element)
			end,

			statusLabel,
			progressBar,
		}

		pendingUploadCount = pendingUploadCount+1
		uploadStatusPanel:SetClass("collapsed", false)
		uploadStatusPanel:AddChild(uploadPanel)

		return {
			panel = uploadPanel,
			label = statusLabel,
			progressBar = progressBar,
			completed = false,
		}
	end

	UploadChatImage = function(path)
		local filename = "Pasted image"
		if path ~= "CLIPBOARD" then
			local normalized = string.gsub(path, "\\", "/")
			filename = string.match(normalized, "([^/]+)$") or "Image"
		end

		local uploadStatus = CreateUploadStatus(filename)
		local function FinishUpload()
			if uploadStatus.completed then
				return false
			end
			uploadStatus.completed = true
			return true
		end

		assets:UploadChatAttachment{
			path = path,
			progress = function(progress)
				if not uploadStatus.completed then
					uploadStatus.progressBar.value = progress
				end
			end,
			upload = function(blobid, mediaType, width, height, extension)
				if not FinishUpload() then
					return
				end
				RemoveUploadStatus(uploadStatus.panel)
				chat.SendCustom(ChatAttachmentMessage.new{
					channel = "chat",
					chatAttachmentBlobId = blobid,
					mediaType = mediaType,
					filename = filename,
					extension = extension,
					width = width,
					height = height,
				})
			end,
			error = function(message)
				if not FinishUpload() then
					return
				end
				uploadStatus.label.text = string.format("Could not upload %s: %s", filename, message or "Unknown error")
				uploadStatus.label:SetClass("danger", true)
				uploadStatus.progressBar:SetClass("collapsed", true)
				uploadStatus.panel:SetClass("borderDanger", true)
				uploadStatus.panel:ScheduleEvent("removeUploadStatus", 8)
			end,
		}
	end

	chat.events:Listen(inputPanel)

	local resultPanel = gui.Panel{
		--anything that can go on the table can be dropped here as a link:
		--map tokens through the engine's token drop events, dragged panels
		--through ChatItemLinks.Dragging / Dropped.
		classes = {"chatItemDropTarget"},
		tokenDropTarget = true,
		--the engine finds drop targets by raycast, which only hits panels
		--with an image; a clear one makes the whole chat a target.
		bgimage = true,
		bgcolor = "clear",
		chatItemDragHover = function(element, text)
			SetItemDropPreview(text)
		end,
		tokenDragEnter = function(element, info)
			local count = #(info.charids or {})
			if count == 1 then
				SetItemDropPreview("Release to share this character in chat")
			elseif count > 1 then
				SetItemDropPreview(string.format("Release to share %d characters in chat", count))
			end
		end,
		tokenDragLeave = function(element)
			SetItemDropPreview(nil)
		end,
		dropTokens = function(element, info)
			SetItemDropPreview(nil)
			ChatItemLinks.SendCharacters(info.charids or {info.charid})
		end,
		dragAndDropExtensions = imageDropExtensions,
		dragfilesenter = function(element, paths)
			SetImageDropPreview(paths)
		end,
		dragfilesleave = function(element)
			SetImageDropPreview(nil)
		end,
		dropfiles = DropChatImages,
		selfStyle = {
			width = "100%",
			height = "100%",
			flow = "vertical",
			valign = "bottom",
		},
		children = {
			chatPanel,
			previewPanel,
            speakerPanel,
			uploadStatusPanel,
			inputPanel,
			completionsPanel,
			fileDragOverlay,
		}
	}

	return resultPanel
end

