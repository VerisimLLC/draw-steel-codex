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

--This file implements the main roll prompt dialog that appears when you get a dice roll prompt.

--True on engines where each roll can decide its own hold (the holdOpen roll arg).
--Older engines only have the one global hook below, so there a stacked trigger roll
--cannot be amendable: it would wait forever on the roll held open under it.
local g_perRollHold = false
pcall(function()
    --The field is newer than the generated engine Definitions; old engines may raise.
    ---@diagnostic disable-next-line: undefined-field
    g_perRollHold = dmhub.perRollHoldOpen == true
end)

--Dialogs holding their thrown roll open, keyed by panel. Engines without per-roll
--holds keep EVERY amendable roll open while this says yes, so it is tracked per
--dialog: a stacked trigger roll finishing must not release the roll it interrupted.
local g_rollHolders = {}

--True while `panel`'s dialog has its roll held open and is still on screen. A dialog
--that went away without relinquishing must not hold a roll open forever.
---@param panel Panel
---@return boolean
local function DialogHoldsRoll(panel)
    return g_rollHolders[panel] == true and panel.valid and panel.data.IsShown()
end

dmhub.HoldAmendableRollOpen = function()
    for panel in pairs(g_rollHolders) do
        if DialogHoldsRoll(panel) then
            return true
        end
        g_rollHolders[panel] = nil
    end
    return false
end

--- The dmhub.Roll args of the roll in flight, kept so a re-roll can amend it.
---@class EmbeddedRollActiveArgs: RollDefinition
---@field guid string
---@field creature creature?
---@field dicetower boolean?
---@field pending function?
---@field originalRoll string? the roll text before any re-roll.

--- landed dice faces ----------------------------------------------------------
--Once the dice land, the roll dialog shows each die's result where the dice
--cage was, and the read-only card other players see (AbilitySidebar's
--CreateReadOnlyRollInfo) shows the same row from the broadcast dialog state.
--Both go through RollDiceFaces so they look identical.

--- One landed die, as plain data so it can ride in the shared ability document.
---@class RollDiceFace
---@field faces integer the die size (10 for a d10).
---@field result integer the face it landed on.
---@field dropped boolean true for a die that does not count (e.g. keep-highest).
---@field explodes boolean true for a die that exploded.
---@field diceset string|nil the custom dice set it was rendered with; nil for the default set.

--- The roller's dice colours (LuaInterface GetDiceStyling), as hex strings.
---@class RollDiceFaceStyle
---@field bgcolor string|nil
---@field trimcolor string|nil
---@field color string|nil

RollDiceFaces = {}

--Die sizes we have ui-icons/d<N>.png art for; anything else borrows the d10.
local g_diceFaceArt = { [4] = true, [6] = true, [8] = true, [10] = true, [12] = true, [20] = true }

--opacity is set on every rule because it does not cascade to children, and
--the dialog's dice cage (which hosts this row) styles all its descendants to
--opacity 0.
local g_diceFaceStyles = {
    {
        selectors = {"rollDiceFace"},
        width = 54,
        height = 54,
        hmargin = 5,
        valign = "center",
        opacity = 1,
    },
    {
        selectors = {"rollDiceFaceLabel"},
        width = "100%",
        height = "100%",
        textAlignment = "center",
        textWrap = false,
        fontSize = 26,
        minFontSize = 12,
        bold = true,
        opacity = 1,
    },
    --a custom set's die is its real 3D render, dimmed so the result reads
    --clearly on top of it.
    {
        selectors = {"rollDiceFace", "rendered"},
        bgcolor = "#a0a0a0",
        saturation = 0.4,
    },
    {
        selectors = {"rollDiceFaceLabel", "rendered"},
        fontSize = 30,
        color = "#ffffff",
        textOutlineWidth = 0.3,
        textOutlineColor = "#000000",
    },
    --entrance: dice are built "born" and shed it one after another, so they
    --pop in left to right instead of all appearing at once.
    {
        selectors = {"rollDiceFace", "born"},
        opacity = 0,
        scale = 0.3,
        transitionTime = 0.25,
    },
    {
        selectors = {"rollDiceFaceLabel", "parent:born"},
        opacity = 0,
        transitionTime = 0.25,
    },
    --a die that does not count (keep-highest and the like) is faded back.
    {
        selectors = {"rollDiceFace", "dropped"},
        opacity = 0.3,
    },
    {
        selectors = {"rollDiceFaceLabel", "parent:dropped"},
        opacity = 0.3,
    },
}

--- The landed dice of a roll, in roll order.
---@param rollInfo nil|ChatMessageDiceRollInfoLua
---@return RollDiceFace[]
function RollDiceFaces.Collect(rollInfo)
    local result = {}
    if rollInfo == nil then
        return result
    end
    local rolls = nil
    pcall(function() rolls = rollInfo.rolls end)
    for _, roll in ipairs(rolls or {}) do
        if roll.numFaces ~= nil and roll.numFaces > 0 and roll.result ~= nil then
            result[#result+1] = {
                faces = math.tointeger(roll.numFaces) or 10,
                result = math.tointeger(roll.result) or 0,
                dropped = roll.dropped == true,
                explodes = roll.explodes == true,
                diceset = roll.diceset,
            }
        end
    end
    return result
end

--- The roller's dice colours for a roll, or nil when the roll has none.
---@param rollInfo nil|ChatMessageDiceRollInfoLua
---@return RollDiceFaceStyle|nil
function RollDiceFaces.Style(rollInfo)
    if rollInfo == nil then
        return nil
    end
    local style = nil
    pcall(function()
        local s = rollInfo.diceStyle
        if s ~= nil then
            style = { bgcolor = s.bgcolor, trimcolor = s.trimcolor, color = s.color }
        end
    end)
    return style
end

--- A centred row of dice, one per landed die, each drawn in the roller's
--- dice colours with its result on it. Returns nil when there are no dice.
---@param dice RollDiceFace[]
---@param style nil|RollDiceFaceStyle
---@param args nil|table extra panel fields for the row (width, height, ...).
---@return Panel|nil
function RollDiceFaces.Panel(dice, style, args)
    if dice == nil or #dice == 0 then
        return nil
    end
    style = style or {}

    local children = {}
    for i, die in ipairs(dice) do
        local faces = die.faces
        if faces == 3 then
            faces = 6
        end
        if not g_diceFaceArt[faces] then
            faces = 10
        end

        local text = tostring(die.result)
        if die.explodes then
            text = text .. "!"
        end

        --A custom set skins only d3/d6/d10 (the engine omits diceset otherwise),
        --and #DiceIcon renders the d3 on the d6 mesh, as the roll does.
        local geo = nil
        if die.diceset ~= nil then
            if die.faces == 10 then
                geo = "d10"
            elseif die.faces == 6 or die.faces == 3 then
                geo = "d6"
            end
        end

        local faceArgs = {
            classes = {"rollDiceFace", "born", cond(die.dropped, "dropped"), cond(geo ~= nil, "rendered")},
            create = function(element)
                element:ScheduleEvent("arrive", 0.05 + (i - 1) * 0.09)
            end,
            arrive = function(element)
                element:SetClass("born", false)
            end,
        }
        local labelArgs = {
            --a size class too: some cascades paint no text without one.
            classes = {"rollDiceFaceLabel", "sizeXl", cond(geo ~= nil, "rendered")},
            text = text,
        }

        if geo ~= nil then
            --the real die, rendered once and cached by the engine (DiceIconManager).
            faceArgs.bgimage = string.format("#DiceIcon:%s:%s", die.diceset, geo)
        else
            faceArgs.bgimage = string.format("ui-icons/d%d-filled.png", faces)
            faceArgs.bgcolor = style.bgcolor or "#3a3a3a"
            labelArgs.bgimage = string.format("ui-icons/d%d.png", faces)
            labelArgs.bgcolor = style.trimcolor or "#d9b25f"
            labelArgs.color = style.color or "#ffffff"
        end

        faceArgs[1] = gui.Label(labelArgs)
        children[#children+1] = gui.Panel(faceArgs)
    end

    --The row sizes to its dice and centres inside a full-width wrapper.
    local panelArgs = {
        styles = g_diceFaceStyles,
        width = "100%",
        height = "auto",
        halign = "center",
        valign = "center",
        interactable = false,
        children = {
            gui.Panel{
                width = "auto",
                height = "auto",
                halign = "center",
                valign = "center",
                flow = "horizontal",
                interactable = false,
                children = children,
            },
        },
    }
    for k, v in pairs(args or {}) do
        panelArgs[k] = v
    end

    return gui.Panel(panelArgs)
end

--- roll button pings ----------------------------------------------------------
--A roll shown with the ShowDialog option `pingButtons` (the Encounter of the
--Week montage) puts ghost copies of its Accept Result / Re-roll buttons on
--everyone else's read-only card (AbilitySidebar's CreateReadOnlyRollInfo).
--A ghost does nothing to the roll: clicking it pings that button for the
--whole table, and every copy -- the roller's real button included -- pulses
--in the pinger's colour ("you should spend a hero token!").
--
--The shared document holds one key per user, written only by that user:
--  [userid] = { rollId, button = "accept"|"reroll", at = serverTime }
local ROLL_PING_DOC = "rollbuttonpings"

function CharacterPanel.RollButtonPingDocPath()
    return mod:GetDocumentPath(ROLL_PING_DOC)
end

--Ping one button of a roll for everyone.
function CharacterPanel.SendRollButtonPing(rollId, button)
    if rollId == nil then
        return
    end
    local doc = mod:GetDocumentSnapshot(ROLL_PING_DOC)
    doc:BeginChange()
    doc.data[dmhub.loginUserid] = { rollId = rollId, button = button, at = dmhub.serverTime }
    doc:CompleteChange("Ping roll button", { undoable = false })
end

--The pings for this roll made after `since` that `seen` ({ [userid] = at },
--updated here) has not had yet: { { userid, button }, ... }.
function CharacterPanel.TakeRollButtonPings(rollId, since, seen)
    local result = {}
    if rollId == nil then
        return result
    end
    local data = mod:GetDocumentSnapshot(ROLL_PING_DOC).data or {}
    for userid, ping in pairs(data) do
        local at = type(ping) == "table" and tonumber(ping.at) or nil
        if at ~= nil and ping.rollId == rollId and at > (since or 0) and at > (seen[userid] or 0) then
            seen[userid] = at
            result[#result + 1] = { userid = userid, button = ping.button }
        end
    end
    return result
end

--A ring in the pinger's colour that swells out from `button` and fades,
--three times. Added as a floating child, so it follows the button.
local PING_PULSE_SECONDS = 0.7
local PING_PULSE_COUNT = 3
function CharacterPanel.PulseRollButton(button, userid)
    if button == nil or not button.valid then
        return
    end
    local color = "#ffffff"
    pcall(function()
        local info = dmhub.GetSessionInfo(userid)
        if info ~= nil and info.displayColor ~= nil then
            color = info.displayColor.tostring
        end
    end)
    local start = dmhub.Time()
    --sized in pixels: a "100%" floating child of an auto-sized button (the
    --montage options) resolves against the grandparent and rings the whole list.
    button:AddChild(gui.Panel{
        floating = true,
        halign = "center",
        valign = "center",
        width = button.renderedWidth,
        height = button.renderedHeight,
        bgimage = "panels/square.png",
        bgcolor = "#00000000",
        border = 3,
        borderColor = color,
        cornerRadius = 6,
        interactable = false,
        thinkTime = 0.02,
        think = function(element)
            local t = dmhub.Time() - start
            if t >= PING_PULSE_SECONDS * PING_PULSE_COUNT then
                element:DestroySelf()
                return
            end
            local p = (t % PING_PULSE_SECONDS) / PING_PULSE_SECONDS
            element.selfStyle.scale = 1 + 0.3 * p
            element.selfStyle.opacity = 1 - p
        end,
    })
end

-- The roll-dialog highlight surface tracks the active scheme accent. Used as a
-- bgcolor token inside ThemeEngine.MergeTokens(...) style blocks so it resolves.
local g_timelineHighlightColor = "@accent"

local g_settingTriggerDelay = setting{
    id = "rolltriggerdelay",
    description = "Trigger Delay",
    editor = "slider",
    default = 2.5,
    min = 0,
    max = 10,
    storage = "game",
    section = "Game",
}

setting {
    id = "privaterolls",
    description = "Default Roll Visibility",
    storage = "preference",
    default = "visible",
    editor = "dropdown",
    section = "Game",

    enum = {
        {
            value = "visible",
            text = "Visible to Everyone",
        },
        {
            value = "dm",
            text = cond(dmhub.isDM, "Visible to GM only", "Visible to you and GM"),
        },
        {
            value = "dicetower",
            text = "Dice Tower (Result visible to GM only)",
        }
    }
}

setting {
    id = "privaterolls:save",
    description = "Save roll visibility preferences",
    storage = "preference",
    default = true,
    editor = "check",
}

local g_rollOptionsDM = {
    {
        id = "visible",
        text = "Visible to Everyone",
    },
    {
        id = "dm",
        text = "Visible to GM only",
    },
    {
        id = "dicetower",
        text = "Dice Tower",
    },
}

local g_rollOptionsPlayer = {
    {
        id = "visible",
        text = "Visible to Everyone",
    },
    {
        id = "dm",
        text = "Visible to you and GM",
    },
    {
        id = "dicetower",
        text = "Dice Tower",
    },
}

local g_boonsLabels = { "BANE", "BANE", "X", "EDGE", "EDGE" }

--Accept Result's label. A roll held for a cost discount renames the button Cancel and
--puts this back once the hold ends.
local g_acceptResultText = "Accept Result"

--------------------------------------------------------------------------------
-- Spoiler support for power roll modifiers.
--
-- A modifier whose name contains {#...} spoiler markup (the document system's
-- spoiler syntax, see DocumentSystem/MarkdownDocument.lua) is treated as a
-- secret: players see the badge name and hover text as a redaction bar, while
-- the director sees the plain text plus an eyelid icon on the badge. Clicking
-- the eyelid reveals the spoiler to players (recorded in a shared document so
-- the reveal persists for future rolls) and posts the modifier's name and
-- description to the action log, where the director can click the same eyelid
-- to hide it again.
--------------------------------------------------------------------------------

PowerRollSpoilers = {
    documentId = "powerRollSpoilerReveals",
}

--- True if the text contains spoiler markup ({#hidden} or {!revealed}).
function PowerRollSpoilers.HasSpoiler(text)
    if text == nil then
        return false
    end
    return string.find(text, "{#", 1, true) ~= nil or string.find(text, "{!", 1, true) ~= nil
end

--- The key used to record a reveal: the concatenated content of the spoiler
--- spans, so "{#Soft Underbelly}" and "Target is {#Soft Underbelly}" share a key.
function PowerRollSpoilers.Key(text)
    local parts = {}
    for span in string.gmatch(text, "{[#!](.-)}") do
        parts[#parts + 1] = span
    end
    if #parts == 0 then
        return text
    end
    return table.concat(parts, "|")
end

--- Whether the text's spoilers default to revealed absent any recorded state
--- (authored with {!...} rather than {#...}).
function PowerRollSpoilers.DefaultRevealed(text)
    return text ~= nil and string.find(text, "{#", 1, true) == nil
end

--- Remove spoiler markers from text, keeping the content (the editing
--- counterpart of wrapping text in {#...}).
function PowerRollSpoilers.Strip(text)
    if text == nil then
        return text
    end
    local result = string.gsub(text, "{[#!](.-)}", "%1")
    return result
end

function PowerRollSpoilers.DocumentPath()
    return mod:GetDocumentPath(PowerRollSpoilers.documentId)
end

function PowerRollSpoilers.IsRevealed(key, defaultRevealed)
    local doc = mod:GetDocumentSnapshot(PowerRollSpoilers.documentId)
    local revealed = doc.data.revealed
    if revealed == nil or revealed[key] == nil then
        return defaultRevealed == true
    end
    return revealed[key] == true
end

function PowerRollSpoilers.SetRevealed(key, value)
    local doc = mod:GetDocumentSnapshot(PowerRollSpoilers.documentId)
    doc:BeginChange()
    local revealed = doc.data.revealed or {}
    revealed[key] = value
    doc.data.revealed = revealed
    doc:CompleteChange("Reveal spoiler to players", {undoable = false})
    --a record of play (History) keeps its reveal line shown or hidden with the eye.
    GameSystem.NotifyPlayObservers("spoilervisibility", key, value == true)
end

--- Format text containing spoiler markup for display. Unrevealed spoilers
--- render as a redaction bar for players; the director and revealed spoilers
--- get the plain text with the markers stripped.
function PowerRollSpoilers.Format(text, revealed)
    if text == nil or string.find(text, "{", 1, true) == nil then
        return text
    end
    if dmhub.isDM or revealed then
        text = string.gsub(text, "{#", "{!")
    end
    return MarkdownDocument.FormatRichText(text, {player = true})
end

--- Reveal a spoiler to players and post it to the action log.
--- info: { key, name, description, tokenid }
function PowerRollSpoilers.Reveal(info)
    PowerRollSpoilers.SetRevealed(info.key, true)
    --a record of play (History) notes the reveal, on the Director's client that made it.
    GameSystem.NotifyPlayObservers("spoilerrevealed", info)
    chat.SendCustom(SpoilerRevealChatMessage.new{
        spoilerKey = info.key,
        spoilerName = info.name or "",
        spoilerDescription = info.description or "",
        tokenid = info.tokenid or "",
    })
end

--- The eyelid toggle shown to the director next to a spoilered modifier.
--- info: { key, name, description, tokenid, defaultRevealed }
function PowerRollSpoilers.CreateEyeButton(info, options)
    local args = {
        visible = PowerRollSpoilers.IsRevealed(info.key, info.defaultRevealed),
        width = 14,
        height = 14,
        valign = "center",
        rmargin = 2,
        swallowPress = true,
        click = function(element)
            local revealed = PowerRollSpoilers.IsRevealed(info.key, info.defaultRevealed)
            if revealed then
                PowerRollSpoilers.SetRevealed(info.key, false)
            else
                PowerRollSpoilers.Reveal(info)
            end
            element:FireEvent("visible", not revealed)
        end,
        linger = function(element)
            local revealed = PowerRollSpoilers.IsRevealed(info.key, info.defaultRevealed)
            gui.Tooltip(cond(revealed,
                "This is visible to players. Click to hide it from them.",
                "This is hidden from players. Click to reveal it to them and post it to the action log."))(element)
        end,
        --Keep the eyelid in sync when the reveal is toggled from elsewhere
        --(another dialog, the action log message, or another client).
        monitorGame = PowerRollSpoilers.DocumentPath(),
        refreshGame = function(element)
            element:FireEvent("visible", PowerRollSpoilers.IsRevealed(info.key, info.defaultRevealed))
        end,
    }
    for k, v in pairs(options or {}) do
        args[k] = v
    end
    return gui.VisibilityPanel(args)
end

--- Action log message posted when the director reveals a spoilered modifier.
--- Renders live from the shared reveal document, so the director can hide the
--- spoiler again from the message itself and players' views update in place.
--- @class SpoilerRevealChatMessage: GameType
--- @field new fun(o?: table): SpoilerRevealChatMessage
SpoilerRevealChatMessage = RegisterGameType("SpoilerRevealChatMessage")
SpoilerRevealChatMessage.spoilerKey = ""
SpoilerRevealChatMessage.spoilerName = ""
SpoilerRevealChatMessage.spoilerDescription = ""
SpoilerRevealChatMessage.tokenid = ""

function SpoilerRevealChatMessage.Render(self, message)
    local key = self.spoilerKey

    local nameLabel = gui.Label{
        classes = {"action-log-name", "sizeS", "bold"},
    }

    local descriptionLabel = nil
    if self.spoilerDescription ~= "" then
        descriptionLabel = gui.Label{
            classes = {"action-log-subtext", "sizeXs"},
        }
    end

    local eye = nil
    if dmhub.isDM then
        eye = PowerRollSpoilers.CreateEyeButton({
            key = key,
            name = self.spoilerName,
            description = self.spoilerDescription,
            tokenid = self.tokenid,
        }, {
            lmargin = 4,
            --The reveal already happened; from here the eyelid only toggles
            --visibility without posting another message.
            click = function(element)
                local revealed = PowerRollSpoilers.IsRevealed(key, false)
                PowerRollSpoilers.SetRevealed(key, not revealed)
                element:FireEvent("visible", not revealed)
            end,
        })
    end

    local function RefreshContent()
        local revealed = PowerRollSpoilers.IsRevealed(key, false)
        nameLabel.text = PowerRollSpoilers.Format(self.spoilerName, revealed)
        if descriptionLabel ~= nil then
            if dmhub.isDM or revealed then
                descriptionLabel.text = PowerRollSpoilers.Format(self.spoilerDescription, revealed)
            else
                descriptionLabel.text = PowerRollSpoilers.Format("{#" .. self.spoilerDescription .. "}", false)
            end
        end
        if eye ~= nil then
            eye:FireEvent("visible", revealed)
        end
    end

    local headerRow = gui.Panel{
        flow = "horizontal",
        width = "auto",
        height = "auto",
        halign = "left",
        nameLabel,
        eye,
    }

    local token = nil
    if self.tokenid ~= "" then
        token = dmhub.GetCharacterById(self.tokenid)
        if token ~= nil and not token.valid then
            token = nil
        end
    end

    local card = CreateActionLogCard{
        token = token,
        hideName = true,
        content = {headerRow, descriptionLabel},
    }

    local resultPanel
    resultPanel = gui.Panel{
        classes = {"chat-message-panel"},
        flow = "vertical",
        width = "100%",
        height = "auto",
        monitorGame = PowerRollSpoilers.DocumentPath(),
        refreshGame = function(element)
            RefreshContent()
        end,
        create = function(element)
            RefreshContent()
        end,
        card,
    }

    return resultPanel
end

local function ModifierPanel(args)

    local resultPanel

    local m_mod = args.mod
    args.mod = nil

    local buffOrDebuff = m_mod.modifier:BuffOrDebuff(m_mod)
    local isBuff = buffOrDebuff == "buff"
    local isDebuff = buffOrDebuff == "debuff"
    
    local m_value = args.value
    args.value = nil

    local m_text = args.text
    args.text = nil

    --Optional extra content (e.g. a damage type chooser dropdown) embedded in
    --the badge after the label.
    local m_content = args.content
    args.content = nil

    --Optional director-only spoiler eyelid toggle shown after the label.
    local m_eye = args.eye
    args.eye = nil

    --Strictly Enforce Rolls: the badge is a read-out of what applied, not a
    --control. It keeps its linger tooltip (interactable stays on) -- only the
    --toggle and the clickable "hoverable" affordance go.
    local m_readOnly = args.readOnly == true
    args.readOnly = nil

    --Roller's choice: an option the rules never tick (Barbed Tail, a paid spend).
    --It is drawn as a checkbox with a dashed outline while off, so it does not
    --read like a rule that failed. usage is its cost or limit, shown in a pill.
    local m_choice = args.choice == true and not m_readOnly
    args.choice = nil

    local m_usage = args.usage
    args.usage = nil

    --Colours for the choice badge's parts. "@tokens" only resolve through
    --ThemeEngine, so the rules are resolved once here and shared by the parts.
    local choiceStyles = nil
    if m_choice then
        choiceStyles = ThemeEngine.MergeTokens{
            {
                selectors = {"choiceBadge", "choiceOff"},
                borderStyle = "dashed",
                borderColor = "@fgMuted",
                priority = 5,
            },
            {
                selectors = {"choiceBox"},
                bgcolor = "@bgAlt",
                borderColor = "@fgMuted",
                priority = 5,
            },
            --Ticked, the box takes the badge's outline colour.
            {
                selectors = {"choiceBox", "choiceOn"},
                bgcolor = "@info",
                borderColor = "@info",
                priority = 6,
            },
            {
                selectors = {"choiceBox", "choiceOn", "buff"},
                bgcolor = "@success",
                borderColor = "@success",
                priority = 7,
            },
            {
                selectors = {"choiceBox", "choiceOn", "debuff"},
                bgcolor = "@danger",
                borderColor = "@danger",
                priority = 7,
            },
            {
                selectors = {"choiceTick"},
                bgcolor = "@bgAlt",
                priority = 5,
            },
            {
                selectors = {"choicePill"},
                color = "@info",
                bgcolor = "@bgRaised",
                priority = 5,
            },
        }
    end

    local classes = args.classes or {}
    classes[#classes+1] = "modifierPanel"
    classes[#classes+1] = "bgAlt"
    if not m_readOnly then
        classes[#classes+1] = "hoverable"
    end
    if m_choice then
        classes[#classes+1] = "choiceBadge"
    end
    args.classes = nil

    local bonusIndicator = gui.Panel{
        classes = m_choice and {"bonusIndicator", "collapsed"} or {"bonusIndicator"},
        bgimage = "drawsteel/Icons_Nav_CollapseArrow.png",
        width = 18,
        height = 18,
        collapsed = (m_choice or (not isBuff and not isDebuff)) and 1 or 0,
        uiscale = isBuff and {y=-1,x=1} or nil,
        y = isDebuff and 2 or 0,
    }

    --The choice badge's checkbox: an empty box while off, filled with a tick when on.
    local checkTick = nil
    local checkBox = nil
    if m_choice then
        checkTick = gui.Panel{
            classes = {"choiceTick"},
            styles = choiceStyles,
            bgimage = "icons/standard/Icon_App_Check.png",
            width = 10,
            height = 10,
            halign = "center",
            valign = "center",
        }
        checkBox = gui.Panel{
            classes = {"choiceBox"},
            styles = choiceStyles,
            bgimage = true,
            width = 13,
            height = 13,
            valign = "center",
            rmargin = 5,
            cornerRadius = 3,
            borderWidth = 2,
            checkTick,
        }
    end

    local usagePill = nil
    if m_choice and m_usage ~= nil and m_usage ~= "" then
        usagePill = gui.Label{
            classes = {"choicePill"},
            styles = choiceStyles,
            text = m_usage,
            fontSize = 11,
            width = "auto",
            height = "auto",
            valign = "center",
            hpad = 6,
            vpad = 1,
            lmargin = 2,
            bgimage = true,
            cornerRadius = 7,
        }
    end

    local label = gui.Label{
        classes = {"sizeM"},
        text = m_text,
        width = "auto",
        height = "auto",
        lmargin = 0,
        rmargin = 4,
        valign = "center",
        textWrap = false,
        textOverflow = "ellipsis",
    }

    --A name too long for the row is cut short with "..." so the parts after
    --it (the cost/limit pill, the eye) stay in view; the tooltip has the full
    --name. A badge sizes to its content, so a % width can't do this: after
    --layout it measures itself against its row and caps the name in pixels.
    local m_naturalLabelWidth = nil
    local m_labelCap = nil
    local function FitToRow()
        if resultPanel == nil or not resultPanel.valid or not label.valid then
            return
        end
        local row = resultPanel.parent
        if row == nil or row.renderedWidth <= 0 then
            return
        end
        if m_labelCap == nil then
            m_naturalLabelWidth = label.renderedWidth
        end
        local otherParts = resultPanel.renderedWidth - label.renderedWidth
        local room = row.renderedWidth - otherParts - 2
        local cap = nil
        if m_naturalLabelWidth ~= nil and m_naturalLabelWidth > room then
            cap = math.max(room, 24)
        end
        if cap ~= m_labelCap then
            m_labelCap = cap
            label.selfStyle.maxWidth = cap
        end
    end

    -- Color follows state via theme utility classes: border muted at rest,
    -- info (gold) when selected-neutral, success/danger for a selected
    -- buff/debuff; the indicator arrow and label track the same.
    local function ApplySelectionColors(selected)
        resultPanel:SetClass("border", not selected)
        resultPanel:SetClass("borderInfo", selected and not isBuff and not isDebuff)
        resultPanel:SetClass("borderSuccess", selected and isBuff)
        resultPanel:SetClass("borderDanger", selected and isDebuff)

        --A choice that is off draws a dashed outline (see choiceOff in styles).
        resultPanel:SetClass("choiceOff", m_choice and not selected)

        bonusIndicator:SetClass("bgSuccess", selected and isBuff)
        bonusIndicator:SetClass("bgDanger", selected and isDebuff)
        bonusIndicator:SetClass("bgDisabled", not (selected and (isBuff or isDebuff)))

        if checkBox ~= nil and checkTick ~= nil then
            checkBox:SetClass("choiceOn", selected)
            checkTick:SetClass("hidden", not selected)
        end

        label:SetClass("fg", selected)
        label:SetClass("fgMuted", not selected)
    end

    local params = {
        classes = classes,
        styles = choiceStyles,
        width = "auto",
        height = 18,
        flow = "horizontal",
        cornerRadius = 4,
        borderWidth = 2,
        pad = 4,
        bonusIndicator,

        --Fires on first layout and whenever the badge changes size.
        rendered = function(element)
            gui.AfterLayout(FitToRow)
        end,

        press = function(element)
            resultPanel.value = not resultPanel.value
            element:FireEvent("change", resultPanel.value)
        end,

        GetValue = function(element)
            return m_value
        end,

        SetValue = function(element, value)
            m_value = value
            element:SetClassTree("selected", value)
            ApplySelectionColors(value)
        end,
    }

    if m_readOnly then
        params.press = nil
    end

    if checkBox ~= nil then
        params[#params+1] = checkBox
    end

    params[#params+1] = label

    if usagePill ~= nil then
        params[#params+1] = usagePill
    end

    if m_eye ~= nil then
        params[#params+1] = m_eye
    end

    if m_content ~= nil then
        params[#params+1] = m_content
    end

    for k, v in pairs(args) do
        params[k] = v
    end

    resultPanel = gui.Panel(params)
    params.SetValue(resultPanel, m_value)
    if buffOrDebuff ~= nil then
        resultPanel:SetClassTree(buffOrDebuff, true)
    end
    return resultPanel
end


--Dice slots: the activated-slot rules the roll dialog and the Hero sheet's Dice
--window share (see the diceslotsequipped and diceslotextras settings). The
--shop's equip panel (CodexShopScreen.lua) keeps its own SlotKey / SlotLabel,
--which must mirror these keys.
DiceSlots = rawget(_G, "DiceSlots") or {}

--Slot-activated dice: dice sets can be activated for a purpose ("slot") from the
--shop inventory's equip panel -- e.g. fire-damage dice, Shadow dice, Undead-monster
--dice (see the diceslotsequipped setting and the Dice Studio Slots section).
--Resolves which activated slot set (if any) should skin the roll this dialog is
--showing. Builds candidate slot keys in most-specific-first order and returns the
--first one the player has an activation for:
--  1. "damage:<type>"                -- a power roll whose tiers deal that damage
--                                       type (e.g. "4 fire damage"); a plain
--                                       "4 damage" clause matches a "damage:untyped"
--                                       activation, which is tried after any typed
--                                       match.
--  2. "class:<classid>:<subclassid>" -- the rolling hero's class + chosen subclass.
--  3. "class:<classid>"              -- the rolling hero's class.
--  4. "monster:<groupid>"            -- the rolling monster's type (MonsterGroup),
--                                       then the groups it inherits from,
--                                       breadth-first, so a direct match beats an
--                                       inherited one.
--- @param creatureArg nil|creature
--- @param rollProps any
--- @return nil|string set the activated set
--- @return nil|string key the slot key it came from
function DiceSlots.Resolve(creatureArg, rollProps)
    local slotsEquipped = dmhub.GetSettingValue("diceslotsequipped")
    if type(slotsEquipped) ~= "table" or next(slotsEquipped) == nil then
        return nil
    end

    local candidates = {}

    --Damage types featured in the power roll tiers.
    if rollProps ~= nil and rollProps.typeName == "RollPropertiesPowerTable" then
        local ok, damageTypes = pcall(function() return rollProps:GetDamageTypes() end)
        if ok and damageTypes ~= nil then
            local hasUntyped = false
            for _,damageType in ipairs(damageTypes) do
                if damageType == "untyped" then
                    hasUntyped = true
                else
                    candidates[#candidates+1] = "damage:" .. damageType
                end
            end

            --Untyped comes last within the damage group. GetDamageTypes reports a
            --tier's clauses in text order, and in a tier like "8 damage; 4 corruption
            --damage" the untyped clause comes first, so keeping that order would let
            --it outrank the corruption activation.
            if hasUntyped then
                candidates[#candidates+1] = "damage:untyped"
            end
        end
    end

    if creatureArg ~= nil then
        --Hero class/subclass. GetClassesAndSubClasses interleaves each class with
        --its chosen subclasses; collect subclass keys ahead of class keys so the
        --subclass activation wins.
        local classKeys = {}
        local ok, classEntries = pcall(function() return creatureArg:GetClassesAndSubClasses() end)
        if ok and classEntries ~= nil then
            for _,entry in ipairs(classEntries) do
                local info = entry.class
                local id = info ~= nil and info:try_get("id") or nil
                if id ~= nil then
                    if info:try_get("isSubclass", false) then
                        local primary = info:try_get("primaryClassId", "")
                        if primary ~= "" then
                            candidates[#candidates+1] = string.format("class:%s:%s", primary, id)
                        end
                    else
                        classKeys[#classKeys+1] = "class:" .. id
                    end
                end
            end
        end
        for _,key in ipairs(classKeys) do
            candidates[#candidates+1] = key
        end

        --Monster type: the monster's own group, then inherited groups
        --breadth-first. The seen guard also protects against inheritance cycles.
        local okGroup, group = pcall(function() return creatureArg:MonsterGroup() end)
        if okGroup and group ~= nil then
            local groupsTable = dmhub.GetTable("MonsterGroup") or {}
            local seen = {}
            local queue = { group }
            while #queue > 0 do
                local g = table.remove(queue, 1)
                local gid = g:try_get("id")
                if gid ~= nil and not seen[gid] then
                    seen[gid] = true
                    candidates[#candidates+1] = "monster:" .. gid
                    for _,inheritid in ipairs(g:try_get("inherits") or {}) do
                        if not seen[inheritid] and groupsTable[inheritid] ~= nil then
                            queue[#queue+1] = groupsTable[inheritid]
                        end
                    end
                end
            end
        end
    end

    for _,key in ipairs(candidates) do
        local assetid = slotsEquipped[key]
        if assetid ~= nil and assetid ~= "" then
            return assetid, key
        end
    end

    return nil
end

--- The extras saved for a slot, or nil when there are none or they were chosen
--- with a different main set (the slot was re-activated since).
--- @param key string a slot key
--- @param main string the slot's activated set
--- @return nil|{main: string, model2: nil|string, modelD6: nil|string}
function DiceSlots.Extras(key, main)
    local all = dmhub.GetSettingValue("diceslotextras")
    if type(all) ~= "table" then
        return nil
    end
    local extras = all[key]
    if type(extras) ~= "table" or extras.main ~= main then
        return nil
    end
    return extras
end

--The dice loadout a roll should be skinned with, or nil to leave the rolling
--player's own equipped dice alone. Two sources, most specific first:
--  1. an activated dice slot matching this roll (DiceSlots.Resolve). That is a
--     choice about THIS roll -- "when I deal fire damage, use my fire dice" -- so it
--     beats the standing per-token preference below. Its set skins every die unless
--     the slot has extras (a second power die, d3/d6 dice) the player owns.
--  2. the rolled token's own customized dice (creature:ResolveDiceLoadout), which
--     can differ per die and has already dropped any set this player does not own.
--- @param creatureArg nil|creature
--- @param rollProps any
--- @return nil|{model: string, model2: string, modelD6: string}
function DiceSlots.RollLoadout(creatureArg, rollProps)
    local slotSet, key = DiceSlots.Resolve(creatureArg, rollProps)
    if slotSet ~= nil and slotSet ~= "" then
        local loadout = { model = slotSet, model2 = "", modelD6 = "" }
        local extras = nil
        if key ~= nil then
            extras = DiceSlots.Extras(key, slotSet)
        end
        if extras ~= nil then
            --an extra set the player no longer owns falls back to the main set.
            local owned = {}
            pcall(function() owned = creature.OwnedDiceSets() end)
            if extras.model2 ~= nil and owned[extras.model2] then
                loadout.model2 = extras.model2
            end
            if extras.modelD6 ~= nil and owned[extras.modelD6] then
                loadout.modelD6 = extras.modelD6
            end
        end
        return loadout
    end

    if creatureArg == nil then
        return nil
    end

    --pcall: creature:ResolveDiceLoadout is codex Lua, but the roll dialog can be
    --shown for objects that are not full creatures.
    local ok, loadout = pcall(function() return creatureArg:ResolveDiceLoadout() end)
    if ok then
        return loadout
    end

    return nil
end

--- Runs fn with the dice it seeds or rolls skinned with this loadout, then puts
--- back the one an open roll dialog set (DiceSlots.dialogLoadout).
--- @param loadout {model: string, model2: string, modelD6: string}
--- @param fn fun()
function DiceSlots.WithRollLoadout(loadout, fn)
    --a shop try-dice set would beat the loadout; the shop sets its own again
    --each time it seeds its dice.
    dice.SetRollPreviewModel("")
    dice.SetRollLoadout(loadout.model, loadout.model2, loadout.modelD6)
    local ok, err = pcall(fn)
    local previous = DiceSlots.dialogLoadout
    if previous ~= nil then
        dice.SetRollLoadout(previous.model, previous.model2, previous.modelD6)
    else
        dice.SetRollLoadout(nil, nil, nil)
    end
    if not ok then
        error(err, 0)
    end
end

--- The class slot a Hero's dice live in for the local player: the subclass key
--- when that slot is activated, else the class key. nil for a creature with no
--- class (a monster, or a Hero before the Class step).
--- @param creatureArg creature
--- @return nil|string key
function DiceSlots.ClassKey(creatureArg)
    local slotsEquipped = dmhub.GetSettingValue("diceslotsequipped")
    if type(slotsEquipped) ~= "table" then
        slotsEquipped = {}
    end
    local ok, classEntries = pcall(function() return creatureArg:GetClassesAndSubClasses() end)
    if not ok or classEntries == nil then
        return nil
    end
    local classKey = nil
    for _,entry in ipairs(classEntries) do
        local info = entry.class
        local id = info ~= nil and info:try_get("id") or nil
        if id ~= nil then
            if info:try_get("isSubclass", false) then
                local primary = info:try_get("primaryClassId", "")
                local subKey = string.format("class:%s:%s", primary, id)
                if primary ~= "" and (slotsEquipped[subKey] or "") ~= "" then
                    return subKey
                end
            elseif classKey == nil then
                classKey = "class:" .. id
            end
        end
    end
    return classKey
end

--- A slot's dice as the three-part loadout a roll would use ("" = same as
--- model), or nil when the slot is not activated.
--- @param key string
--- @return nil|{model: string, model2: string, modelD6: string}
function DiceSlots.Loadout(key)
    local slotsEquipped = dmhub.GetSettingValue("diceslotsequipped")
    local main = nil
    if type(slotsEquipped) == "table" then
        main = slotsEquipped[key]
    end
    if main == nil or main == "" then
        return nil
    end
    local extras = DiceSlots.Extras(key, main)
    return {
        model = main,
        model2 = extras ~= nil and extras.model2 or "",
        modelD6 = extras ~= nil and extras.modelD6 or "",
    }
end

--- Activate a set for a slot, with its extras, or clear the slot (model nil).
--- Copies, changes and sets both settings, as the shop does.
--- @param key string
--- @param model nil|string the set for every die not given below
--- @param model2 nil|string the second power die's set
--- @param modelD6 nil|string the d3 and d6 dice's set
function DiceSlots.Set(key, model, model2, modelD6)
    if model == "" then
        model = nil
    end
    if model2 == "" then
        model2 = nil
    end
    if modelD6 == "" then
        modelD6 = nil
    end
    local slots = {}
    for k,v in pairs(dmhub.GetSettingValue("diceslotsequipped") or {}) do
        slots[k] = v
    end
    slots[key] = model
    dmhub.SetSettingValue("diceslotsequipped", slots)

    local extras = {}
    for k,v in pairs(dmhub.GetSettingValue("diceslotextras") or {}) do
        extras[k] = v
    end
    if model ~= nil and (model2 ~= nil or modelD6 ~= nil) then
        extras[key] = { main = model, model2 = model2, modelD6 = modelD6 }
    else
        extras[key] = nil
    end
    dmhub.SetSettingValue("diceslotextras", extras)
end

--- A slot key back as the slot record the shop and the Dice Studio use:
--- {slotType = "damage"|"class"|"monster", damageType, classid, subclassid, groupid}.
--- @param key string
--- @return nil|table
function DiceSlots.RecordFromKey(key)
    local slotType, rest = string.match(key or "", "^(%a+):(.*)$")
    if slotType == "damage" then
        return { slotType = "damage", damageType = rest }
    end
    if slotType == "monster" then
        return { slotType = "monster", groupid = rest }
    end
    if slotType == "class" then
        local classid, subclassid = string.match(rest, "^([^:]+):(.+)$")
        if classid ~= nil then
            return { slotType = "class", classid = classid, subclassid = subclassid }
        end
        return { slotType = "class", classid = rest }
    end
    return nil
end

--- A class slot's name as the shop shows it: "Summoner", or
--- "Summoner: Circle of Graves" for a subclass slot.
--- @param key string
--- @return string
function DiceSlots.ClassLabel(key)
    local record = DiceSlots.RecordFromKey(key) or {}
    local classInfo = (dmhub.GetTable("classes") or {})[record.classid or ""]
    local className = "Unknown Class"
    if classInfo ~= nil then
        className = classInfo:try_get("name", className)
    end
    if record.subclassid ~= nil then
        local sub = (dmhub.GetTable("subclasses") or {})[record.subclassid]
        if sub ~= nil then
            return string.format("%s: %s", className, sub:try_get("name", "Subclass"))
        end
    end
    return className
end


function GameHud.CreateEmbeddedRollDialog()
    --"Strictly Enforce Rolls" (strict:rolls), sampled once here: a fresh dialog
    --is built for every roll (CharacterPanel.EmbedDialogInAbility /
    --EmbedDialogStandalone), so the flag cannot go stale mid-roll and the
    --affordances below can simply not be built. Directors are exempt; a player
    --host is bound. See StrictRollsEnforced in DMHub Utils/Utils.lua.
    local m_strictRolls = StrictRollsEnforced()

    --This dialog's roll in flight and the args it was made with, so a re-roll
    --amends the right roll even while a stacked trigger roll has its own dialog up.
    ---@type ActiveRollLua|nil
    local m_activeRoll = nil
    ---@type EmbeddedRollActiveArgs
    local m_activeRollArgs = nil

    --the creature doing the roll
    ---@type creature?
    local creature = nil

    --creature targeted by the roll.
    local targetCreature = nil


    --- One modifier offered for a roll (see creature:GetModifiersForPowerRoll).
    --- @class EmbeddedRollModifierEntry
    --- @field modifier CharacterModifier
    --- @field context nil|table the modifier's GoblinScript context.
    --- @field hint nil|{result: boolean|string, justification: string[], optIn: nil|boolean} some hints carry a string result (e.g. "true", a cover amount). optIn: an unticked paid or limited-use option the roller may choose (see the power modifier's hintPowerRoll).
    --- @field override nil|boolean the user's explicit on/off choice.
    --- @field failsRequirement nil|boolean
    --- @field modFromTarget nil|boolean
    --- @field isAfterRoll nil|boolean
    --- @field rollerDecides nil|boolean the rules cannot tell whether it applies (Skilled on a test that names no skill), so the roller chooses even under Strictly Enforce Rolls. See CharacterModifier.MarkSkilledRollerDecides.

    --- One target row of a multi-target roll.
    --- @class EmbeddedRollMultiTarget
    --- @field token CharacterToken
    --- @field originalid nil|string charid of the row a trigger retargeted from.
    --- @field boons number
    --- @field banes number
    --- @field boonsOverride nil|number
    --- @field tiersDelta nil|number
    --- @field autosuccess nil|boolean tier-forcing flags from this row's roll text, absolute rather than relative to the roll; a trigger used after the dice land only reaches the tier through these.
    --- @field autofailure nil|boolean
    --- @field nottierone nil|boolean
    --- @field nottierthree nil|boolean
    --- @field text string
    --- @field surges nil|number
    --- @field modifiers EmbeddedRollModifierEntry[]
    --- @field modifiersUsed nil|CharacterModifier[] snapshot of the roll's active modifiers.
    --- @field edgeSources nil|EmbeddedRollEdgeSource[] what gave this target's roll its edges and banes.
    --- @field damageSources nil|EmbeddedRollDamageSource[] what each modifier added to this target's tier damage.
    --- @field rollProperties nil|RollProperties
    --- @field triggers table[] free-form trigger records.

    --- @type nil|EmbeddedRollMultiTarget[]
    local m_multitargets = nil
    local m_CalculateMultiTargets = nil
    --The order this dialog first saw each trigger row switched on (1, 2, 3...), keyed by the
    --row. Triggers apply to the roll in that order, so a later one sees what an earlier one did.
    --- @type table<table, integer>
    local m_triggerUseOrder = {}
    local m_triggerUseCount = 0
    local m_afterRollModifierEntries = nil
    -- Non-dice modifier portion of the roll (total - naturalRoll), computed on first
    -- pending call.  On re-rolls the engine provides a fresh naturalRoll but a stale
    -- total, so we recompute: correctedTotal = naturalRoll + m_rollNonDiceModifier.
    local m_rollNonDiceModifier = nil

    -- True while a re-roll's dice are in the air. The dialog keeps its
    -- "finishedRolling" class through a re-roll, so BroadcastDialogState
    -- uses this to report rollState "rolling" to remote viewers, letting
    -- them re-subscribe to the new dice and replay the animation.
    local m_rerolling = false

    -- The re-roll rule in force for the roll on screen (nil = the plain,
    -- unlimited Re-roll button), and how many times that roll has been
    -- re-rolled so far. Both are reset by ShowDialog. See the "Re-roll rules"
    -- block in DSRollDialog.lua for what a rule is.
    ---@type RollDialogRerollRule|nil
    local m_rerollRule = nil
    local m_rerollsUsed = 0

    -- pingButtons (see "roll button pings" above): how the Re-roll button
    -- looks right now, mirrored onto the ghost copies; when this roll was
    -- shown, so older pings do not pulse; and the pings already pulsed.
    local m_rerollGhost = nil
    local m_pingSince = 0
    local m_pingSeen = {}

    -- True if this row is for creature c, including a row a trigger retargeted
    -- away from c while the dialog is open (the row then carries originalid).
    local function MultiTargetIsFor(target, c)
        if c == nil then
            return false
        end
        if target.token.properties == c then
            return true
        end
        return target.originalid ~= nil and target.originalid == dmhub.LookupTokenId(c)
    end

    local GetCurrentMultiTarget = function()
        if m_multitargets == nil or targetCreature == nil then
            return nil
        end

        for i, target in ipairs(m_multitargets) do
            if MultiTargetIsFor(target, targetCreature) then
                return i
            end
        end

        return nil
    end

    local m_symbols = nil

    -- True if a row other than `row` already targets charid. A strike is never
    -- redirected onto a creature it already hits.
    local function IsOtherStrikeTarget(rows, charid, row)
        for _, other in ipairs(rows or {}) do
            if other ~= row and other.token ~= nil and other.token.charid == charid then
                return true
            end
        end
        return false
    end

    -- Records a trigger-chosen retarget as soon as it arrives, so the next
    -- recalculation rebuilds that row for the new creature (its own flanking,
    -- cover and conditions). A withdrawn retarget swings the row back.
    local function SyncLiveRetargets()
        if m_multitargets == nil or m_symbols == nil or m_symbols.cast == nil then
            return
        end
        for _, target in ipairs(m_multitargets) do
            local hasRedirect = false
            local retargetid = nil
            local casterid = nil
            for _, trigger in ipairs(target.triggers or {}) do
                local powerMod = trigger.modifier:try_get("powerRollModifier")
                if powerMod ~= nil and powerMod:try_get("changeTarget") and powerMod:try_get("changeTargetEffect", "all") == "all" then
                    hasRedirect = true
                    if retargetid == nil and trigger.triggered and type(trigger.retargetid) == "string" and not IsOtherStrikeTarget(m_multitargets, trigger.retargetid, target) then
                        retargetid = trigger.retargetid
                        casterid = trigger.charid
                    end
                end
            end
            if hasRedirect then
                m_symbols.cast:SyncLiveRetarget(target.originalid or target.token.charid, casterid, retargetid)
            end
        end
    end

    --any ongoing roll as a result of this dialog.
    local m_rollInfo = nil

    --The roll as it now stands for one multitarget row: the dice as rolled (the
    --total corrected for re-rolls, as the pending handler does) plus the row's
    --post-roll edges/banes/tiers from triggers. Resolution reads tiers the same
    --way (CalculateMultitargetsFromRollProperties). nil before the dice land.
    local function EffectiveRollForTarget(target)
        if m_rollInfo == nil then
            return nil
        end
        local natRoll = m_rollInfo.naturalRoll or 0
        local total = m_rollInfo.total or 0
        if natRoll > 0 and m_rollNonDiceModifier ~= nil then
            total = natRoll + m_rollNonDiceModifier
        end
        return RollUtils.EffectiveRollForTarget({
            total = total,
            naturalRoll = natRoll,
            boons = m_rollInfo.boons or 0,
            banes = m_rollInfo.banes or 0,
            tiers = m_rollInfo.tiers,
            autosuccess = m_rollInfo.autosuccess,
            autofailure = m_rollInfo.autofailure,
            nottierone = m_rollInfo.nottierone,
            nottierthree = m_rollInfo.nottierthree,
        }, target)
    end

    local rollType = ''
    local rollSubtype = ''
    local rollProperties = nil

    local resultPanel
    local CalculateRollText
    local BroadcastDialogState

    --True for a stacked trigger roll on an engine without per-roll holds. Such a roll
    --is not amendable, so it has no Re-roll or Intel re-roll and completes on landing.
    local function StackedWithoutAmend()
        return resultPanel.data.stacked and not g_perRollHold
    end

    local rollAllPrompts = nil
    local rollActive = nil
    local beginRoll = nil
    local completeRoll = nil
    local cancelRoll = nil

    local m_shown = 0
    local m_richStatus = nil

    local OnShow = function(richStatus)
        print("Dice:: ROLL")
        audio.FireSoundEvent("Notify.Diceroll")

        chat.events:Push()
        chat.events:Listen(resultPanel)
        if m_richStatus ~= nil then
            dmhub.PopUserRichStatus(m_richStatus)
            m_richStatus = nil
        end

        m_richStatus = dmhub.PushUserRichStatus(richStatus)

        m_shown = m_shown + 1
        RollDialog.NoteShown()
    end

    local OnHide = function()
        m_rollInfo = nil
        if m_richStatus ~= nil then
            dmhub.PopUserRichStatus(m_richStatus)
            m_richStatus = nil
        end

        if m_shown > 0 then
            chat.events:Pop()
            m_shown = m_shown - 1
            RollDialog.NoteHidden()
        end
    end

    local RelinquishPanel = function()
        local phoneRolls = rawget(_G, "PhoneRolls")
        if phoneRolls ~= nil then
            phoneRolls.Close(resultPanel.data.rollid, "done")
        end
        --relinquish the coroutine owning this panel.
        resultPanel:FireEventTree("closedialog")
        m_rollInfo = nil
        resultPanel.data.coroutineOwner = nil
        --Mark the roll finished so a queued ability roll (AcquireAbilityRollDialog)
        --may displace this now-lingering panel instead of waiting on it.
        resultPanel.data.rollRelinquished = true
        g_rollHolders[resultPanel] = nil
    end

    --Dice overrides: while this dialog is preparing a roll, the whole roll (preview
    --cage included) can be skinned with dice other than the ones the rolling player
    --has equipped. Set when the dialog shows; cleared when the roll completes or is
    --cancelled (and on dialog destroy as a backstop). Takes a resolved three-part
    --loadout ({model, model2, modelD6} -- see creature:ResolveDiceLoadout), or nil to
    --leave the player's equipped loadout alone.
    --pcall: the bridges need an engine build that has them, and SetRollLoadout (the
    --general form -- SetRollSlotDice is just a loadout with one set for every die) is
    --the newer of the two, so fall back to it on an older engine.
    local SetRollDiceOverride = function(loadout)
        DiceSlots.dialogLoadout = loadout
        if loadout == nil then
            pcall(function() dice.SetRollLoadout(nil, nil, nil) end)
            pcall(function() dice.SetRollSlotDice(nil) end)
            return
        end

        local ok = pcall(function() dice.SetRollLoadout(loadout.model, loadout.model2, loadout.modelD6) end)
        if not ok then
            pcall(function() dice.SetRollSlotDice(loadout.model) end)
        end
    end

    local ComputeRollDiceOverride = DiceSlots.RollLoadout


    local styles = {
        Styles.Panel,
        {
            selectors = { 'framedPanel' },
            width = "100%",
            height = 700,
            halign = "center",
            valign = "bottom",
            bgcolor = 'white',
        },
        {
            selectors = { "framedPanel", "minimized" },
            width = 300,
            height = 100,
            halign = "center",
            valign = "bottom",
            transitionTime = 0.2,
        },
        {
            selectors = { 'main-panel' },
            width = '100%-12',
            height = 'auto',
            flow = 'vertical',
            halign = 'center',
            valign = 'center',
        },
        {
            selectors = { 'main-panel', 'minimized' },
            transitionTime = 0.2,
            width = '100%-8',
            height = '100%-8',
        },
        {
            selectors = { 'buttonPanel' },
            width = '100%',
            height = 60,
            flow = 'horizontal',
            valign = 'bottom',
        },

        {
            selectors = { 'roll-input' },
            width = '90%',
            priority = 20,
            fontSize = 14,
            bold = true,
            height = 18,
            lmargin = 6,
            halign = "left",
            valign = 'center',
            borderWidth = 0,
        },
        {
            selectors = { 'checkbox' },
            height = 24,
            width = 'auto',
        },
        {
            selectors = { 'checkbox-label' },
            fontSize = 18,
        },
        {
            selectors = { 'modifiers-panel' },
            flow = 'vertical',
            height = 'auto',
            width = 'auto',
        },

        Styles.AdvantageBar,

        {
            selectors = { "reduceWhenMinimized", "minimized" },
            uiscale = 0.4,
            transitionTime = 0.2,
        },

        {
            selectors = { "hideWhenMinimized", "minimized" },
            uiscale = 0,
            transitionTime = 0.2,
        },

        {
            selectors = { "collapsedWhenRolling", "rolling" },
            collapsed = 1,
        },
        {
            selectors = { "collapsedWhenRolling", "finishedRolling" },
            collapsed = 1,
        },

        {
            selectors = { "hiddenWhenRolling", "rolling" },
            hidden = 1,
        },
        {
            selectors = { "hiddenWhenRolling", "finishedRolling" },
            hidden = 1,
        },

        {
            selectors = { "shownWhenFinished", "~finishedRolling" },
            collapsed = 1,
        },
        {
            selectors = { "shownWhenRollingOrFinished", "~finishedRolling", "~rolling" },
            collapsed = 1,
        },
        {
            selectors = { "shownWhenPending", "~rollPending" },
            collapsed = 1,
        },

        --While the Monster AI drives a roll it presses Roll Dice / Accept Result
        --itself and completes the roll, so the human-facing controls would only
        --ever flash on screen. "aiDriven" is put on the whole dialog subtree by
        --ShowDialog (SetClassTree) when the roller is AI controlled; everything
        --tagged "hideWhenAI" collapses for the duration. Deliberately NOT tagged:
        --the trigger countdown, which is the players' window to spend reaction
        --triggers against the AI's roll.
        {
            selectors = { "hideWhenAI", "aiDriven" },
            collapsed = 1,
        },

        {
            selectors = { "icon" },
            bgcolor = "white",
            height = 48,
            width = 48,
        },

        {
            selectors = { "icon", "override" },
            bgcolor = "#ffff88",
            transitionTime = 0.2,
            brightness = 2,
        },
        {
            selectors = { "icon", "override", "inactive" },
            bgcolor = "#888844",
            transitionTime = 0.2,
        },
        {
            selectors = { "icon", "hover" },
            brightness = 3.0,
            transitionTime = 0.2,
        },
    }

    local ShowTargetHints

    local rollInput = gui.Input{
        classes = { 'roll-input', 'hideWhenMinimized' },
        selectAllOnFocus = true,
        --Strictly Enforce Rolls: the dice expression is a read-out. Programmatic
        --writes to .text (CalculateRollText and friends) are unaffected.
        editable = not m_strictRolls,
        events = {
            edit = function(element)
                if element:HasClass("rolling") or element:HasClass("finishedRolling") then
                    return
                end
                element:SetClass("manualEdit", true)
                chat.PreviewChat(string.format('/roll %s', element.text))
                ShowTargetHints(element.text)
            end,
            change = function(element)
                if element:HasClass("rolling") or element:HasClass("finishedRolling") then
                    return
                end
                chat.PreviewChat(string.format('/roll %s', element.text))
            end,
        },
    }


    local autoRollId = nil

    local m_options

    --a selectors which allows alternate roll options to be selected, e.g. choosing between an Athletics and Acrobatics check.
    local alternateRollsBar


    --targets we record damage or other things about.
    local targetHints = nil

    ShowTargetHints = function(rollText)
        for i, hint in ipairs(targetHints or {}) do
            local str = rollText

            if hint.half then
                str = str .. " HALF"
            end

            _G.creature.UploadExpectedCreatureDamage(hint.charid, resultPanel.data.rollid, str)
        end
    end

    local RemoveTargetHints = function()
        for _, hint in ipairs(targetHints or {}) do
            _G.creature.UploadExpectedCreatureDamage(hint.charid, resultPanel.data.rollid, nil)
        end
    end

    local rollDisabledLabel
    local rollDiceButton
    local rollAllPromptsCheck

    --Holds a roll whose cast the caster can only pay with a conditional discount
    --(options.requireCostDiscount), or warns about it when not bound by strict resources
    --(options.costDiscountWarning). With options.requireCostDiscountAfterRoll the dice
    --may be thrown, so an ally's trigger can give the edge, and Accept Result is held
    --instead (acceptHeld). Its functions are set once the roll button exists.
    local m_costGate = {
        blocked = false,      --held before the throw: Roll Dice reads Cancel
        warning = false,      --the explanation shows as a warning and Roll Dice stays
        shown = false,        --the hold or warning is on screen
        acceptHeld = false,   --thrown without the discount: Accept Result cancels instead
        acceptShown = false,  --Accept Result is on screen as Cancel
        cancelled = false,    --the held Accept has already cancelled this cast
        fewestBanes = nil,    --the fewest banes on any target, for options.requireCostDiscountMaxBanes
        lastDisallowed = nil, --the roll-disabled message, shown in place of the warning
        Recompute = nil,
        Show = nil,
        DiscountUsed = nil,
        CancelIfAcceptHeld = nil,
    }

    --True for a roll accepted the moment it lands, with no one pressing Accept: the Monster
    --or Hero AI's rolls, a monster's roll requested while the Monster AI runs (aiRoll, see
    --DSRequestRollsDialog), and a player's roll into the Dice Tower.
    local function RollAcceptsItself()
        if creature ~= nil and creature:IsAIControlled() then
            return true
        end
        if m_options ~= nil and m_options.aiRoll then
            return true
        end
        local dicetower = GetRollVisibility() == "dicetower" or (m_options ~= nil and m_options.dicetower == true)
        return dicetower and not dmhub.isDM
    end

    --The roller asked for "Roll all prompts" (see rollAllPromptsCheck): tell
    --the request listener so its remaining prompts for this request follow suit.
    local NotifyRollAllPrompts = function()
        if rollAllPrompts ~= nil and rollAllPromptsCheck ~= nil
           and rollAllPromptsCheck.value and not rollAllPromptsCheck:HasClass("collapsed") then
            rollAllPrompts()
        end
    end
    local proceedAfterRollButton
    local rollAgainButton
    local m_triggerProgressDice

    --Phone rolls (PhoneRolls.lua): the phone inputs already applied to this
    --roll, and the faces the phone rolled for a re-roll it asked for.
    local m_phoneInputsSeen = {}
    local m_phoneRerollDice = nil
    --Accept Result's press is bound only once the roll completes.
    local m_acceptBound = false
    --m_phoneDriven: the card is on a phone, so this copy shows a short notice
    --instead of the dialog until the dice are thrown. m_phoneOverridden: this
    --copy took the roll back ("Roll here").
    local m_phoneDriven = false
    local m_phoneOverridden = false
    local SetPhoneView = function(on) end

    local modifierChecks = {}
    local modifierDropdowns = {}

    local m_boons = 0

    local boonBar
    local surgesBar

    --Surges only buy extra damage, so the surge controls are shown only when the
    --power table deals damage. Recomputed by CalculateRollText each pass.
    local m_surgeDamageAllowed = false

    local m_activeModifiers = {}

    --- One thing that added or took away edges or banes, named as its badge in this dialog.
    --- History shows them under the roll's edge and bane line.
    --- @class EmbeddedRollEdgeSource
    --- @field name string The modifier's name, spoiler markup kept; "" when set by hand.
    --- @field edges nil|integer Edges it added.
    --- @field banes nil|integer Banes it added.
    --- @field removedEdges nil|integer Edges it took away (Remove Edge, Ignore Edges, Edge becomes Bane).
    --- @field removedBanes nil|integer Banes it took away.
    --- @field ignore nil|boolean It ignores every edge or bane, rather than removing one.
    --- @field tiers nil|integer Tiers it moved the roll (Tier Up +1, Tier Down -1).
    --- @field autosuccess nil|boolean It made the roll Tier 3.
    --- @field autofailure nil|boolean It made the roll Tier 1.
    --- @field nottierthree nil|boolean It kept the roll from Tier 3.
    --- @field nottierone nil|boolean It kept the roll off Tier 1.
    --- @field bonus nil|integer A flat number it added to the roll (negative when it took some off).
    --- @field charid nil|string Whose it is: a trigger's owner, or the target when the target's own modifier took edges or banes away.
    --- @field hand nil|boolean Set with the dialog's edge and bane buttons.
    --- @field hovermod nil|table The modifier, until the roll is accepted and its hover text is built.
    --- @field hovertext nil|string The modifier's hover text, for History.

    --- Rebuilt by each CalculateRollText, beside m_activeModifiers.
    --- @type EmbeddedRollEdgeSource[]
    local m_edgeSources = {}

    --- A modifier that changed the power table's damage (the Mark, "+1 on Fire abilities"),
    --- named as its badge in this dialog. History splits the Tier line with these.
    --- @class EmbeddedRollDamageSource
    --- @field name string The modifier's name, spoiler markup kept.
    --- @field charid nil|string On a trigger: the creature whose trigger it is.
    --- @field tiers table<integer, table<string, number>> Per tier, the damage it added by type ("untyped" for none); negative when it took damage away.
    --- @field hovermod nil|table The modifier, until the roll is accepted and its hover text is built.
    --- @field hovertext nil|string The modifier's hover text, for History.

    --- Rebuilt by each CalculateRollText, beside m_edgeSources.
    --- @type EmbeddedRollDamageSource[]
    local m_damageSources = {}

    local m_rollResults
    local m_customContainer
    local m_tableContainer
    local m_rollTotalLabel

        --tab panel
    local m_rollResultsTab = gui.Panel{
        styles = {
            {
                selectors = {"tab", "rollPending", "hasTriggers"},
                collapsed = 1,
            }
        },
        classes = {"tab", "bgAccent", "shownWhenRollingOrFinished"},
        x = -39,
        floating = true,
        valign = "top",
        halign = "left",
        height = 166*0.8,
        width = 33*0.8,
        bgimage = ActivatedAbility.TabBGImage(),

        gui.Label{
            color = "black",
            width = "auto",
            height = "auto",
            fontSize = 22,
            bold = true,
            text = "Results",
            y = -18,
            rotate = 90,
            halign = "center",
            valign = "center",
        },
    }



    local GetEnabledModifiers = function()
        local enabledModifiers = {}
        for i, mod in ipairs(m_options.modifiers or {}) do
            if mod.modifier then
                ---@type boolean|string a hint may carry a string result; only truthiness matters
                local ischecked = false
                local force = mod.modifier:try_get("force", false)
                if mod.override ~= nil then
                    ischecked = mod.override
                elseif force then
                    ischecked = true
                elseif mod.hint ~= nil then
                    ischecked = mod.hint.result
                end

                if ischecked and (not mod.failsRequirement) then
                    enabledModifiers[#enabledModifiers + 1] = mod
                end
            end
        end

        --Modifiers with the same lateness keep their list order, so triggers apply in the
        --order they were used.
        table.stable_sort(enabledModifiers, function(first, second)
            return first.modifier:ApplyToRollLateness(first) < second.modifier:ApplyToRollLateness(second)
        end)

        return enabledModifiers
    end


    -- Find the line-of-sight marker for a given target token. For normal
    -- abilities the key is "casterId-targetId". For minion squad abilities
    -- the source of each ray is a different squad member, so we fall back
    -- to scanning all keys for one ending with the target's charid.
    local function FindMarkerForTarget(casterToken, targetToken)
        if m_options == nil or m_options.markLineOfSight == nil then
            return nil
        end

        -- Fast path: direct caster -> target key.
        local key = string.format("%s-%s", casterToken.charid, targetToken.charid)
        local markers = m_options.markLineOfSight[key]
        if markers ~= nil then
            return markers
        end

        -- Slow path: squad targeting -- scan for any ray ending at target.
        local suffix = "-" .. targetToken.charid
        for k, m in pairs(m_options.markLineOfSight) do
            if string.ends_with(k, suffix) then
                return m
            end
        end

        return nil
    end

    -- When a redirect trigger (a changeTarget power-roll modifier, e.g. the
    -- Goblin Monarch's Meat Shield) chooses a new target, swing the targeting
    -- arrow off the old target and onto the new one. The engine animates the
    -- sweep locally and networks it so all other clients play it too.
    -- Keyed by the original target's charid; the stored value is the charid
    -- the arrow currently points at, so repeat syncs don't replay the sweep
    -- and a withdrawn redirect (retargetid going back to nil) swings the
    -- arrow back to the original target.
    local m_appliedArrowRetargets = {}
    local function RetargetArrowForTrigger(target, triggerInfo)
        if target == nil or target.token == nil or m_options == nil then
            return
        end

        -- A row already swapped to its redirect target still reports the
        -- original target it came from.
        local charid = target.originalid or target.token.charid
        local originalToken = dmhub.GetTokenById(charid) or target.token
        local applied = m_appliedArrowRetargets[charid]
        local newid = triggerInfo.retargetid

        if newid == applied then
            return
        end

        local casterToken = nil
        if m_options.creature ~= nil then
            casterToken = dmhub.LookupToken(m_options.creature)
        end
        if casterToken == nil then
            return
        end

        -- The arrow currently points at the previously applied redirect
        -- target (if any), otherwise at the original target.
        local currentToken = originalToken
        if applied ~= nil then
            currentToken = dmhub.GetTokenById(applied) or originalToken
        end

        -- nil retargetid means the redirect was withdrawn: swing back to the
        -- original target.
        ---@type CharacterToken|nil
        local newToken = originalToken
        if newid ~= nil then
            newToken = dmhub.GetTokenById(newid)
        end
        if newToken == nil then
            return
        end

        local marker = FindMarkerForTarget(casterToken, currentToken)
        if marker == nil then
            return
        end

        -- Keeping the original target (changeTargetAllowOriginal, e.g. Lines of
        -- Force) is not a redirect: the arrow already points there.
        if newToken.charid == currentToken.charid then
            m_appliedArrowRetargets[charid] = newid
            return
        end

        -- A strike turned back on the attacker (e.g. Clever Trick) gets no arrow,
        -- like any self-target; sweeping onto the caster draws a zero-length arc.
        if newToken.charid == casterToken.charid then
            marker:DestroyLineOfSight()
            m_appliedArrowRetargets[charid] = newid
            local rays = m_options.markLineOfSight
            if rays ~= nil then
                for k, m in pairs(rays) do
                    if m == marker then
                        rays[k] = nil
                    end
                end
            end
            return
        end

        marker:Retarget(newToken)
        m_appliedArrowRetargets[charid] = newid

        -- Re-key the marker table so later lookups find it under the token
        -- the arrow now points at.
        local rays = m_options.markLineOfSight
        if rays ~= nil then
            local oldKey = string.format("%s-%s", casterToken.charid, currentToken.charid)
            if rays[oldKey] == marker then
                rays[oldKey] = nil
                rays[string.format("%s-%s", casterToken.charid, newToken.charid)] = marker
            end
        end
    end

    -- Update the targeting arrow labels for the current target based on enabled modifiers.
    local function UpdateArrowLabelsForCurrentTarget()
        if m_options == nil or m_options.markLineOfSight == nil then
            return
        end

        -- Find the ray for the current target.
        local casterToken = m_options.creature and dmhub.LookupToken(m_options.creature) or nil
        if casterToken == nil or targetCreature == nil then
            return
        end

        local targetToken = dmhub.LookupToken(targetCreature)
        if targetToken == nil then
            return
        end

        local markers = FindMarkerForTarget(casterToken, targetToken)
        if markers == nil then
            return
        end

        -- Clear existing labels and rebuild from enabled modifiers.
        markers:ClearLabels()

        local enabledModifiers = GetEnabledModifiers()
        for _, mod in ipairs(enabledModifiers) do
            local modInfo = ActivatedAbilityPowerRollBehavior.s_modificationTypesById[mod.modifier:try_get("modtype", "none")]
            if modInfo ~= nil and not modInfo.hideText then
                local labelType = "neutral"
                if modInfo.value > 0 then
                    labelType = "buff"
                elseif modInfo.value < 0 then
                    labelType = "debuff"
                end
                local labelText = mod.modifier.name
                if PowerRollSpoilers.HasSpoiler(labelText) then
                    local revealed = PowerRollSpoilers.IsRevealed(PowerRollSpoilers.Key(labelText),
                        PowerRollSpoilers.DefaultRevealed(labelText))
                    labelText = PowerRollSpoilers.Format(labelText, revealed)
                end
                markers:AddLabel(labelText, labelType)
            end
        end
    end

    -- Extract a concise label from power table tier text.
    local function ExtractTierLabel(tierText, fallbackTier)
        if tierText == nil then
            return "Tier " .. tostring(fallbackTier)
        end
        -- Take first clause (before semicolon), strip markup tags.
        local firstClause = string.match(tierText, "^([^;]+)") or tierText
        -- Strip {#...}, {!...}, and other curly-brace markup.
        firstClause = string.gsub(firstClause, "{[^}]*}", "")
        -- Strip any remaining rich text tags like <b>, </b>, etc.
        firstClause = string.gsub(firstClause, "<[^>]*>", "")
        firstClause = trim(firstClause)
        if firstClause ~= "" then
            return firstClause
        end
        return "Tier " .. tostring(fallbackTier)
    end

    -- Update a single target's arrow label with its tier result.
    local function UpdateArrowLabelForTarget(casterToken, target, targetRollProps)
        if m_options == nil or m_options.markLineOfSight == nil then
            return
        end
        if target.token == nil or not target.token.valid then
            return
        end

        local markers = FindMarkerForTarget(casterToken, target.token)
        if markers == nil then
            return
        end

        markers:ClearLabels()

        if m_rollInfo == nil then
            return
        end

        -- Calculate tier for this target using their post-roll edges/banes.
        local tier = (rollProperties and rollProperties:try_get("overrideTier"))
                     or (targetRollProps and targetRollProps:try_get("overrideTier"))
                     or RollUtils.DiceResultToTier(EffectiveRollForTarget(target))

        -- Get the power table text from this target's rollProperties.
        local tierText = targetRollProps and targetRollProps.tiers and targetRollProps.tiers[tier]
        if tierText ~= nil then
            --Show only this target's chosen alternative of any "or" choice
            --groups ("slowed (eot) or dazed (save ends)" -> "slowed (eot)").
            --Choices are read from the shared rollProperties the power table
            --writes, never a per-target clone (a snapshot that can predate the
            --latest click), mirroring execution.
            local orChoices = nil
            if ActivatedAbilityPowerRollBehavior ~= nil and ActivatedAbilityPowerRollBehavior.GetOrChoicesForTarget ~= nil then
                orChoices = ActivatedAbilityPowerRollBehavior.GetOrChoicesForTarget(rollProperties, target.token.charid)
                    or ActivatedAbilityPowerRollBehavior.GetOrChoicesForTarget(targetRollProps, target.token.charid)
            end
            tierText = ActivatedAbilityDrawSteelCommandBehavior.ResolveOrGroupsForTier(tierText, orChoices, tier)
        end
        markers:AddLabel(ExtractTierLabel(tierText, tier), "result")

        -- Show surge indicator if surges are allocated to this target.
        local surges = target.surges or 0
        if surges > 0 then
            local surgeText = surges == 1 and "+1 Surge" or string.format("+%d Surges", surges)
            markers:AddLabel(surgeText, "buff")
        end
    end

    -- Update the CURRENT target's arrow label using the current shared rollProperties.
    -- Called from CalculateRollText during RecalculateMultiTargets cycling.
    local function UpdateCurrentTargetArrowLabel()
        if m_options == nil or m_options.markLineOfSight == nil then
            return
        end
        if m_multitargets == nil or m_rollInfo == nil then
            return
        end

        local casterToken = m_options.creature and dmhub.LookupToken(m_options.creature) or nil
        if casterToken == nil or targetCreature == nil then
            return
        end

        -- Find the current target in multitargets.
        for _, target in ipairs(m_multitargets) do
            if target.token ~= nil and target.token.valid and MultiTargetIsFor(target, targetCreature) then
                UpdateArrowLabelForTarget(casterToken, target, rollProperties)
                return
            end
        end
    end

    -- After the roll is made, replace all arrow labels with tier results.
    -- Uses each target's saved rollProperties so per-target modifiers are reflected.
    -- For squad targeting where multiple minions attack the same target, only the
    -- first minion's arrow gets the tier label to avoid duplicate labels.
    local function UpdateArrowLabelsWithTierResults()
        if m_options == nil or m_options.markLineOfSight == nil then
            return
        end
        if m_multitargets == nil or m_rollInfo == nil then
            return
        end

        local casterToken = m_options.creature and dmhub.LookupToken(m_options.creature) or nil
        if casterToken == nil then
            return
        end

        local labeledTargets = {}
        for _, target in ipairs(m_multitargets) do
            if target.token ~= nil and not labeledTargets[target.token.charid] then
                labeledTargets[target.token.charid] = true
                local targetRollProps = target.rollProperties or rollProperties
                UpdateArrowLabelForTarget(casterToken, target, targetRollProps)
            end
        end
    end

    --A modifier badge's hover text before spoilers: its summary with formulas filled in for
    --the roller, who inflicted it, and why it applies (green when on, red when off).
    local function ModifierHoverText(mod, ischecked)
        local tooltip = mod.modifier:GetSummaryText()
        if creature ~= nil then
            --nil only for a nil input, and GetSummaryText returns a string.
            tooltip = StringInterpolateGoblinScript(tooltip, creature) --[[@as string]]
        end
        tooltip = CharacterModifier.AppendSourceText(tooltip, mod.context)
        local hint = mod.hint
        for i, justification in ipairs(hint ~= nil and hint.justification or {}) do
            tooltip = string.format("%s\n<color=%s>%s", tooltip, cond(ischecked, '#aaffaa', '#ffaaaa'),
                justification)
        end
        return tooltip
    end

    --The hover text History keeps for a modifier that changed the roll. Spoilers stay
    --as markup: History hides them for whoever looks. Nil when it says nothing past the name.
    local function RecordedHoverText(mod)
        local description = mod.modifier:try_get("description") or ""
        local context = mod.context
        local inflicted = context ~= nil and context.sourceDescription or nil
        local hint = mod.hint
        local justified = hint ~= nil and hint.justification ~= nil and #hint.justification > 0
        if string.find(description, "%S") == nil and (inflicted == nil or inflicted == "") and not justified then
            return nil
        end
        --History's record only: a modifier whose text fails to format must not break the roll.
        local ok, text = pcall(ModifierHoverText, mod, true)
        return ok and text or nil
    end

    --Sources keep their modifier in hovermod while the dialog recalculates; the hover text is
    --built once, here, as the roll is accepted, not on every recalculation.
    local function ResolveHoverTexts(sources)
        for _, source in ipairs(sources or {}) do
            if source.hovermod ~= nil then
                source.hovertext = RecordedHoverText(source.hovermod)
                source.hovermod = nil
            end
        end
    end

    --The roll carries its own copies of the target rows (rollProperties.multitargets, copied
    --at each recalculation), and History reads those copies: give them the hover texts that
    --ResolveHoverTexts just built on the dialog's rows, and drop the modifiers they still hold.
    local function CopyHoverTexts(rows)
        for _, row in ipairs(rows or {}) do
            local original = nil
            for _, target in ipairs(m_multitargets or {}) do
                if target.token ~= nil and target.token.charid == row.tokenid then
                    original = target
                    break
                end
            end
            for _, field in ipairs({"edgeSources", "damageSources"}) do
                local originals = original ~= nil and original[field] or nil
                for i, copy in ipairs(row[field] or {}) do
                    local source = originals ~= nil and originals[i] or nil
                    if source ~= nil and source.name == copy.name then
                        copy.hovertext = source.hovertext
                    end
                    copy.hovermod = nil
                end
            end
        end
    end

    --The row fields that decide each target's tier and its surges. A whole-row compare
    --would also catch hover texts and upload on every roll.
    local resolvedRowFields = {"tokenid", "boons", "banes", "tiersDelta", "autosuccess", "autofailure", "nottierone", "nottierthree", "surges"}

    --True when the roll message's target rows (rolledRows) resolve differently from this
    --dialog's (liveRows): an edge, bane, tier change or modifier added after the throw.
    --- @param rolledRows table[]
    --- @param liveRows table[]
    --- @return boolean
    local function TargetRowsDiffer(rolledRows, liveRows)
        if #rolledRows ~= #liveRows then
            return true
        end
        for i, liveRow in ipairs(liveRows) do
            local rolledRow = rolledRows[i]
            for _, field in ipairs(resolvedRowFields) do
                if rolledRow[field] ~= liveRow[field] then
                    return true
                end
            end
            local rolledMods, liveMods = rolledRow.modifiersUsed or {}, liveRow.modifiersUsed or {}
            if #rolledMods ~= #liveMods then
                return true
            end
            for j, liveMod in ipairs(liveMods) do
                if rolledMods[j].guid ~= liveMod.guid then
                    return true
                end
            end
        end
        return false
    end

    --Whether History is recording, so the dialog measures sources for it at all (not in Crows,
    --nor with Record History off).
    local function RecordingForHistory()
        local history = rawget(_G, "History")
        return history ~= nil and history.Enabled()
    end

    --What each modifier adds to or takes from the edges and banes, measured as it is applied,
    --so the sources always add up to the roll's counts. History uses the removals to show an
    --edge that was there but did not count.
    local function RecordEdgeSource(mod, before, rollText)
        local after = dmhub.ParseRoll(rollText)
        if before == nil or after == nil then
            return after
        end
        local edges = (after.boons or 0) - (before.boons or 0)
        local banes = (after.banes or 0) - (before.banes or 0)
        --tier modifiers (Tier 3, Tier Up, Not Tier 1...) are measured the same way.
        local tiers = (after.tiers or 0) - (before.tiers or 0)
        local function Began(flag)
            return (after[flag] and not before[flag]) or nil
        end
        local autosuccess, autofailure = Began("autosuccess"), Began("autofailure")
        local nottierthree, nottierone = Began("nottierthree"), Began("nottierone")
        --a flat "+2 to the roll" is the change in the roll's fixed modifiers.
        local function Flat(parsed)
            local total = 0
            for _, category in pairs(parsed.categories or {}) do
                total = total + (category.mod or 0)
            end
            return total
        end
        local bonus = Flat(after) - Flat(before)
        if edges == 0 and banes == 0 and tiers == 0 and bonus == 0 and not (autosuccess or autofailure or nottierthree or nottierone) then
            return after
        end
        local name = mod.modifier.name or ""
        local charid = mod.modifier:try_get("_tmp_triggerCharid")
        local removes = edges < 0 or banes < 0
        if mod.modFromTarget and removes and charid == nil then
            --a remover is named as its owner's ("Ajax's Steadfast"), with the target's face.
            local targetToken = dmhub.LookupToken(targetCreature)
            charid = targetToken ~= nil and targetToken.charid or nil
        end
        if mod.modFromTarget and charid == nil then
            name = string.format("Target is %s", name)
        end
        local modtype = mod.modifier:try_get("modtype")
        m_edgeSources[#m_edgeSources + 1] = {
            name = name,
            edges = edges > 0 and edges or nil,
            banes = banes > 0 and banes or nil,
            removedEdges = edges < 0 and -edges or nil,
            removedBanes = banes < 0 and -banes or nil,
            ignore = (modtype == "ignore_edges" or modtype == "ignore_banes") or nil,
            tiers = tiers ~= 0 and tiers or nil,
            autosuccess = autosuccess,
            autofailure = autofailure,
            nottierthree = nottierthree,
            nottierone = nottierone,
            bonus = bonus ~= 0 and bonus or nil,
            charid = charid,
            --a triggered action used from this dialog: History gives it a row of its own.
            trigger = mod.modifier:try_get("_tmp_triggerCharid") ~= nil or nil,
            hovermod = mod,
        }
        return after
    end

    --Each tier's damage by type, to measure what one modifier adds to the power table.
    local function TierDamage(props)
        local result = {}
        for i, tier in ipairs(props.tiers) do
            result[i] = RollPropertiesPowerTable.DamageByType(tier)
        end
        return result
    end

    --What one modifier's ModifyRollProperties added to the damage, kept when it changed any.
    local function RecordDamageSource(mod, before, after)
        local tiers = {}
        local changed = false
        for i, afterTier in ipairs(after) do
            local beforeTier = before[i] or {}
            local delta = {}
            for typeName, amount in pairs(afterTier) do
                local added = amount - (beforeTier[typeName] or 0)
                if added ~= 0 then
                    delta[typeName] = added
                    changed = true
                end
            end
            for typeName, amount in pairs(beforeTier) do
                if afterTier[typeName] == nil then
                    delta[typeName] = -amount
                    changed = true
                end
            end
            tiers[i] = delta
        end
        if not changed then
            return
        end
        local name = mod.modifier.name or ""
        local charid = mod.modifier:try_get("_tmp_triggerCharid")
        if mod.modFromTarget and charid == nil then
            name = string.format("Target is %s", name)
        end
        m_damageSources[#m_damageSources + 1] = {name = name, charid = charid, tiers = tiers, hovermod = mod,
            trigger = charid ~= nil or nil}
    end

    --this is the current 'base roll' that is being calculated based on.
    local baseRoll = '1d6'
    --requirementPass: set only by the rebuild below, so the text is rebuilt at most once.
    CalculateRollText = function(calculationOptions, requirementPass)
        m_activeModifiers = {}
        m_edgeSources = {}
        m_damageSources = {}

        local rollDisallowed = nil

        local roll = baseRoll

        --Capture the top-level RollDefinition flags from the ORIGINAL base roll
        --before any normalization, because dmhub.NormalizeRoll / dmhub.RollToString
        --do not re-emit them and would otherwise silently drop the flags 
        local function ExtractRollFlags(src)
            return {
                minroll   = string.match(src, "minroll%s+(%-?%d+)"),
                reroll    = string.match(src, "reroll%s+(%-?%d+)"),
                exploding = string.find(src, "exploding") ~= nil,
            }
        end
        local g_baseRollFlags = ExtractRollFlags(baseRoll)

        --Re-append any flag suffix that is present in the original base roll 
        local function PreserveRollFlags(text)
            if g_baseRollFlags == nil then
                return text
            end

            if g_baseRollFlags.minroll ~= nil and string.find(text, "minroll") == nil then
                text = string.format("%s minroll %s", text, g_baseRollFlags.minroll)
            end

            if g_baseRollFlags.reroll ~= nil and string.find(text, "reroll") == nil then
                text = string.format("%s reroll %s", text, g_baseRollFlags.reroll)
            end

            if g_baseRollFlags.exploding and string.find(text, "exploding") == nil then
                text = string.format("%s exploding", text)
            end

            return text
        end

        local enabledModifiers = GetEnabledModifiers()

        if GameSystem.UseBoons then
            roll = GameSystem.ApplyBoons(roll, m_boons)
            if m_boons ~= 0 then
                m_edgeSources[1] = {name = "", hand = true, edges = m_boons > 0 and m_boons or nil, banes = m_boons < 0 and -m_boons or nil}
            end
        end

        if creature then
            local syms = {
                target = GenerateSymbols(targetCreature)
            }

            if m_symbols ~= nil then
                for k, v in pairs(m_symbols) do
                    syms[k] = v
                end
            end
            roll = dmhub.NormalizeRoll(roll, creature:LookupSymbol(syms), "Calculate roll")
        end

        local afterCritMods = {}

        if creature then
            local edgesBefore = (GameSystem.UseBoons and RecordingForHistory()) and dmhub.ParseRoll(roll) or nil
            for i, mod in ipairs(enabledModifiers) do
                --call this generic function which might be modified by mods.
                roll = mod.modifier:ApplyToRoll(mod.context, creature, targetCreature, rollType, roll)
                if edgesBefore ~= nil then
                    --History's record only: on a failure it stops recording, and the roll goes on.
                    local ok, after = pcall(RecordEdgeSource, mod, edgesBefore, roll)
                    edgesBefore = ok and after or nil
                end

                if rollType == 'damage' then
                    if mod.modFromTarget then
                        roll = mod.modifier:ModifyDamageAgainstUs(mod.context, targetCreature, creature, roll)
                    elseif mod.modifier:CriticalHitsOnly() then
                        afterCritMods[#afterCritMods + 1] = mod
                    else
                        roll = mod.modifier:ModifyDamageRoll(mod, creature, targetCreature, roll)
                    end
                end

                m_activeModifiers[#m_activeModifiers + 1] = mod.modifier
            end

            for i, dropdown in ipairs(modifierDropdowns) do
                for j, option in ipairs(dropdown.data.mod.modifierOptions) do
                    if option.id == dropdown.idChosen and option.mod ~= nil then
                        if rollType == 'damage' then
                            roll = option.mod:ModifyDamageRoll(option, creature, targetCreature, roll)
                        end

                        m_activeModifiers[#m_activeModifiers + 1] = option.mod

                        if option.disableRoll then
                            rollDisallowed = option.disableRoll
                        end
                    end
                end
            end
        end

        if rollDisallowed ~= nil then
            rollDisabledLabel:SetClass("collapsed-anim", false)
            rollDisabledLabel.text = rollDisallowed
        else
            rollDisabledLabel:SetClass("collapsed-anim", true)
        end

        rollDiceButton:SetClass("hidden", rollDisallowed ~= nil)

        --The lines above reset the button and message; put a held roll's Cancel back.
        m_costGate.lastDisallowed = rollDisallowed
        if m_costGate.Show ~= nil then
            m_costGate.Show()
        end

        local rollInfo = dmhub.ParseRoll(roll, creature)

        local newText = PreserveRollFlags(dmhub.RollToString(rollInfo))

        if #afterCritMods > 0 then
            for i, mod in ipairs(afterCritMods) do
                newText = mod.modifier:ModifyDamageRoll(mod, creature, targetCreature, newText)
            end

            rollInfo = dmhub.ParseRoll(newText, creature)
            newText = PreserveRollFlags(dmhub.RollToString(rollInfo))
        end

        if GameSystem.CombineNegativesForRolls then
            newText = dmhub.NormalizeRoll(newText, nil, nil, { "NormalizeNegatives" })
        end

        if newText ~= rollInput.text then
            rollInput.text = newText
        else
            rollInput:FireEvent('change')
        end

        if rollProperties ~= nil then
            --The "surges" requirement reads the roll's target rows, which are rebuilt only at
            --the end of a full target pass. Copy the live surge counts in first, or a surge
            --click (or the surge reset) is judged on the old count.
            if m_multitargets ~= nil then
                RollUtils.SyncMultitargetSurges(rollProperties, m_multitargets)
            end

            -- Check for roll requirements and update modifiers that fail
            resultPanel:FireEventTree("prepareBeforeRollProperties", rollInfo, enabledModifiers, rollProperties)

            --The check may have turned a modifier on or off after the text and the active
            --list above were built (a surge now meets "surges deal fire damage"). Build them
            --again, once only, so modifiers that switch each other on and off cannot loop.
            if not requirementPass and CharacterModifier.RollRequirementChangedModifiers(enabledModifiers, GetEnabledModifiers()) then
                --Modifiers that remove the edge or bane they need go back on first, so the rebuild keeps their effect.
                CharacterModifier.KeepSelfJudgingModifiersOn(enabledModifiers)
                return CalculateRollText(calculationOptions, true)
            end

            resultPanel:FireEventTree('prepare', m_options)

            enabledModifiers = GetEnabledModifiers()

            rollProperties:ResetMods()

            local measure = rollProperties.typeName == "RollPropertiesPowerTable" and rollProperties:try_get("tiers") ~= nil
                and RecordingForHistory()
            for i, mod in ipairs(enabledModifiers) do
                local before = measure and TierDamage(rollProperties) or nil
                mod.modifier:ModifyRollProperties(mod.context, creature, rollProperties, targetCreature)
                if before ~= nil then
                    --History's record only: a failure here must not break the roll.
                    pcall(function()
                        RecordDamageSource(mod, before, TierDamage(rollProperties))
                    end)
                end
            end
        end

        ShowTargetHints(newText)

        calculationOptions = calculationOptions or {}

        --Decide before textCalculated so the surge icons see it before they add
        --surge damage. HasDamage reads the tiers after modifiers but before surges.
        m_surgeDamageAllowed = rollProperties ~= nil and rollProperties.typeName == "RollPropertiesPowerTable" and
            rollProperties:try_get("tiers") ~= nil and rollProperties:HasDamage()
        if not m_surgeDamageAllowed then
            --Drop any surges spent on this target so they are neither applied nor consumed.
            calculationOptions.surges = nil
            local currentTarget = GetCurrentMultiTarget()
            if currentTarget ~= nil and m_multitargets ~= nil then
                local row = m_multitargets[currentTarget] --[[@as table]]
                row.surges = 0
            end
        end

        calculationOptions.rollInfo = dmhub.ParseRoll(newText, creature)
        resultPanel:FireEventTree("textCalculated", calculationOptions)


        if rollProperties ~= nil then
            if not m_rollResults:HasClass("collapsed") then
                m_rollResults:FireEventTree("refreshMods")
            end

            if not m_tableContainer:HasClass("collapsed") then
                m_tableContainer:FireEventTree("refreshMods")
            end
        end

        -- Schedule a broadcast of updated dialog state. We use a short delay
        -- to coalesce rapid successive calls (e.g. during RecalculateMultiTargets).
        if resultPanel.valid and not resultPanel:HasClass("hidden") then
            resultPanel:ScheduleEvent("broadcastDialogState", 0.05)
        end

        -- Update targeting arrow labels: before the roll show modifiers,
        -- after the roll show the current target's tier result text.
        if resultPanel.valid then
            if resultPanel:HasClass("finishedRolling") then
                UpdateCurrentTargetArrowLabel()
            else
                UpdateArrowLabelsForCurrentTarget()
            end
        end

        return roll
    end

    local m_lastCalculationOptions = nil

    --Surges the roller can put on multitarget row `row` (or on the roll when
    --there are no rows): the same sum the surge icons show, capped as a press is.
    local function PhoneSurgesAvailable(row)
        if creature == nil then
            return 0
        end
        local available = creature:GetAvailableSurges()
        if rollProperties ~= nil then
            available = available + rollProperties:try_get("surges", 0)
        end
        for i, target in ipairs(m_multitargets or {}) do
            if i ~= row then
                available = available - (target.surges or 0)
            end
        end
        return math.min(available, creature:GetMaxSurgeCount())
    end

    --Surges on the roll for a single-target card.
    local function PhoneMainSurges()
        local current = GetCurrentMultiTarget()
        if current ~= nil and m_multitargets ~= nil then
            return m_multitargets[current].surges or 0
        end
        if m_lastCalculationOptions ~= nil and m_lastCalculationOptions.surges ~= nil then
            return m_lastCalculationOptions.surges
        end
        return rollProperties ~= nil and rollProperties:try_get("surges", 0) or 0
    end

    --The roll card for a phone player (PhoneRolls.lua): the broadcast state plus
    --what the phone needs to offer the same choices -- each modifier's index in
    --m_options.modifiers and whether the roller may toggle it, and which buttons
    --are live. The phone draws only what is here.
    local PublishPhoneCard = function(dialogState)
        local phoneRolls = rawget(_G, "PhoneRolls")
        if phoneRolls == nil or creature == nil then
            return
        end

        local preparing = dialogState.rollState == "preparing"
        local finished = dialogState.rollState == "finished"

        local modifiers = {}
        for index, m in ipairs(m_options and m_options.modifiers or {}) do
            if m.modifier ~= nil and not m.isAfterRoll and not m.failsRequirement then
                local force = m.modifier:try_get("force", false)
                local checked = false
                if m.override ~= nil then
                    checked = m.override
                elseif force then
                    checked = true
                elseif m.hint ~= nil then
                    checked = m.hint.result and true or false
                end
                --the same rule as the badges: under Strictly Enforce Rolls only
                --the roller's own choices stay pressable.
                local rollerChoice = m.rollerDecides == true
                if not rollerChoice and m.hint ~= nil and m.hint.optIn == true then
                    local maxCharges = m.modifier:MaxAffordableCharges(creature, m_options.expectedCostOfCurrentCast)
                    rollerChoice = maxCharges == nil or maxCharges >= 1
                end
                local strictChip = m_strictRolls and not rollerChoice
                if not (strictChip and not checked) then
                    local text = m.modifier.name or ""
                    if PowerRollSpoilers.HasSpoiler(text) then
                        text = PowerRollSpoilers.Format(text, PowerRollSpoilers.IsRevealed(PowerRollSpoilers.Key(text), PowerRollSpoilers.DefaultRevealed(text)))
                    end
                    if m.modFromTarget then
                        text = string.format("Target is %s", text)
                    end
                    modifiers[#modifiers + 1] = {
                        key = index,
                        name = text,
                        enabled = checked and true or false,
                        buffOrDebuff = m.modifier:BuffOrDebuff(m),
                        canToggle = preparing and not force and not strictChip,
                    }
                end
            end
        end

        local title = nil
        if m_options ~= nil then
            if m_options.ability ~= nil then
                title = m_options.ability.name
            end
            title = title or m_options.title or m_options.description
        end

        local card = {
            title = title or "",
            casterName = _G.creature.TokenDisplayName(dmhub.LookupToken(creature)) or "",
            rollState = dialogState.rollState,
            rollText = dialogState.rollText,
            rollType = dialogState.rollType,
            boonValue = dialogState.boonValue,
            canEdges = GameSystem.UseBoons and GameSystem.AllowBoonsForRoll(m_options) and not m_strictRolls,
            modifiers = modifiers,
            tierTexts = dialogState.tierTexts,
            highlightedTier = dialogState.highlightedTier,
            dice = dialogState.dice,
            total = dialogState.total,
            canRoll = preparing and rollDiceButton ~= nil and not rollDiceButton:HasClass("hidden"),
            --Off while a roll is held for its discount: Accept would cancel the cast (see ApplyPhoneInput).
            canAccept = finished and m_acceptBound and not m_costGate.acceptHeld and proceedAfterRollButton ~= nil and not proceedAfterRollButton:HasClass("collapsed"),
            reroll = nil,
        }
        if finished and m_rerollGhost ~= nil and m_rerollGhost.visible and rollAgainButton ~= nil
                and not rollAgainButton:HasClass("collapsed") then
            card.reroll = { text = m_rerollGhost.text, enabled = m_rerollGhost.enabled }
        end

        --surges, as the surge icons offer them; per target on a multitarget roll.
        local surgesUsable = m_surgeDamageAllowed and rollProperties ~= nil
            and rollProperties.typeName == "RollPropertiesPowerTable" and dialogState.rollState ~= "rolling"
        local multi = m_multitargets ~= nil and #m_multitargets > 1
        if surgesUsable and not multi then
            local value = PhoneMainSurges()
            local most = PhoneSurgesAvailable(GetCurrentMultiTarget())
            if most > 0 or value > 0 then
                card.surges = { value = value, max = math.max(most, value) }
            end
        end
        if multi then
            local current = GetCurrentMultiTarget()
            local targets = {}
            for i, target in ipairs(m_multitargets or {}) do
                if target.token ~= nil and target.token.valid then
                    local entry = {
                        key = i,
                        name = _G.creature.TokenDisplayName(target.token) or "",
                        current = i == current,
                    }
                    if surgesUsable then
                        entry.surges = target.surges or 0
                        entry.maxSurges = math.max(PhoneSurgesAvailable(i), entry.surges)
                    end
                    if finished then
                        local roll = EffectiveRollForTarget(target)
                        if roll ~= nil then
                            entry.tier = RollUtils.DiceResultToTier(roll)
                            local tiers = target.rollProperties ~= nil and target.rollProperties:try_get("tiers") or nil
                            if tiers ~= nil and tiers[entry.tier] ~= nil then
                                entry.result = tiers[entry.tier]
                            end
                        end
                    end
                    targets[#targets + 1] = entry
                end
            end
            card.targets = targets
        end

        if m_phoneOverridden then
            return
        end
        m_phoneDriven = phoneRolls.Publish(resultPanel.data.rollid, creature, card)
        --with phone dice off the player only chooses; the dice stay here.
        SetPhoneView(m_phoneDriven and preparing and card.phoneDice == true)
    end

    -- Broadcast the current roll dialog state to the shared ability document
    -- so remote players can see a read-only view of the dialog.
    BroadcastDialogState = function(extraFields)
        if CharacterPanel.UpdateAbilitySharing == nil then
            return
        end

        --Other players keep seeing the interrupted roll's card while a stacked
        --trigger roll is up; this dialog's state would overwrite it.
        if resultPanel.data.stacked then
            return
        end

        local rollState = "preparing"
        if m_rerolling then
            rollState = "rolling"
        elseif resultPanel:HasClass("finishedRolling") then
            rollState = "finished"
        elseif resultPanel:HasClass("rolling") then
            rollState = "rolling"
        end

        -- Gather per-target data.
        local targets = {}
        if m_multitargets ~= nil then
            for i, target in ipairs(m_multitargets) do
                if target.token ~= nil and target.token.valid then
                    local t = {
                        tokenId = target.token.charid,
                        name = _G.creature.TokenDisplayName(target.token) or "",
                        surges = target.surges or 0,
                        boons = target.boons or 0,
                        banes = target.banes or 0,
                    }
                    targets[#targets+1] = t
                end
            end
        end

        -- Gather modifier data with richer details.
        local modifiers = {}
        for _, m in ipairs(m_options and m_options.modifiers or {}) do
            if m.modifier ~= nil then
                ---@type boolean|string a hint may carry a string result; only truthiness matters
                local ischecked = false
                local force = m.modifier:try_get("force", false)
                if m.override ~= nil then
                    ischecked = m.override
                elseif force then
                    ischecked = true
                elseif m.hint ~= nil then
                    ischecked = m.hint.result
                end

                -- Skip modifiers that fail requirements.
                if m.failsRequirement then
                    goto continueBroadcast
                end

                local buffOrDebuff = m.modifier:BuffOrDebuff(m)
                local text = m.modifier.name or ""
                if m.modFromTarget then
                    text = string.format("Target is %s", text)
                end

                local entry = {
                    name = text,
                    guid = m.modifier.guid or "",
                    enabled = ischecked,
                    forced = force,
                    buffOrDebuff = buffOrDebuff,
                }

                --Spoilered modifiers carry their raw name and description so
                --the director's read-only mirror can reveal them to players
                --and post them to the action log.
                if PowerRollSpoilers.HasSpoiler(m.modifier.name or "") then
                    entry.spoilerName = m.modifier.name
                    entry.spoilerDescription = m.modifier:try_get("description", "")
                end

                modifiers[#modifiers+1] = entry
                ::continueBroadcast::
            end
        end

        -- Gather trigger info.
        local triggers = {}
        if m_multitargets ~= nil then
            local mainIdx = GetCurrentMultiTarget()
            local mainTarget = mainIdx ~= nil and m_multitargets[mainIdx]
            if mainTarget then
                for _, trig in ipairs(mainTarget.triggers or {}) do
                    triggers[#triggers+1] = {
                        name = trig.modifier and trig.modifier.name or "",
                        charid = trig.charid,
                        triggered = trig.triggered or false,
                        hostile = trig.hostile or false,
                    }
                end
            end
        end

        -- Determine boon/bane state from the roll input text.
        local boonValue = 0
        if rollInput ~= nil and rollInput.valid and creature ~= nil then
            local parsed = dmhub.ParseRoll(rollInput.text, creature)
            if parsed ~= nil then
                local boons = parsed.boons or 0
                local banes = parsed.banes or 0
                if boons > 0 and banes > 0 then
                    if boons > banes then
                        boonValue = 1
                    elseif boons < banes then
                        boonValue = -1
                    end
                else
                    boonValue = boons - banes
                end
            end
        end

        -- Gather power roll tier data if this is a power roll.
        local tierTexts = nil
        local rollResult = nil
        --Any power roll -- ability_power_roll, test_power_roll (characteristic
        --tests and the Encounter of the Week montage rolls), opposed,
        --resistance, project... -- carries a tier table. Matching only
        --"ability_power_roll" left the remote card of a test roll with no
        --tiers at all (and no highlightedTier to follow).
        local isPowerRoll = (rollType ~= nil and string.find(rollType, "power_roll") ~= nil) or false
        --try_get: an opposed test (Search for Hidden Creatures) rolls with a
        --plain RollProperties that has no tier table, and a strict field read
        --of .tiers on it throws.
        local tiers = nil
        if isPowerRoll and rollProperties ~= nil and rollProperties.try_get ~= nil then
            tiers = rollProperties:try_get("tiers")
        end
        --A secret Critical (RollPropertiesPowerTable.IsCriticalSecret) is shared
        --only once the dice have landed on it.
        local critSecret = RollPropertiesPowerTable.IsCriticalSecret(rollProperties)
        local critLanded = false
        if tiers ~= nil and tiers[4] ~= nil and rollState == "finished" and m_rollInfo ~= nil then
            critLanded = (m_rollInfo.naturalRoll or 0) >= 19
        end
        if tiers ~= nil then
            tierTexts = {}
            for i = 1, #tiers do
                if i < 4 or critLanded or not critSecret then
                    tierTexts[i] = tiers[i]
                end
            end
        end

        -- Compute the highlighted tier directly so remote clients receive
        -- a simple integer rather than needing to replicate DiceResultToTier.
        -- It is the current target's tier including post-roll edges/banes from
        -- triggers (N6TSGZYU), matching the roller's Total label.
        local highlightedTier = nil
        if m_rollInfo ~= nil and (rollState == "finished" or rollState == "rolling") then
            local currentIdx = GetCurrentMultiTarget()
            local currentTarget = nil
            if currentIdx ~= nil and m_multitargets ~= nil then
                currentTarget = m_multitargets[currentIdx]
            end
            local effectiveRoll = EffectiveRollForTarget(currentTarget) --[[@as table]]
            highlightedTier = RollUtils.DiceResultToTier(effectiveRoll)
            --the roller's power table promotes a natural 19-20 to the 4th
            --"Critical" row of a table that has one; follow it.
            if critLanded then
                highlightedTier = 4
            end

            -- Override tier from roll properties if the caster picked a
            -- different tier manually.
            if rollProperties ~= nil then
                highlightedTier = rollProperties:try_get("overrideTier")
                    or highlightedTier
            end
        end

        local dialogState = {
            rollState = rollState,
            rollText = rollInput ~= nil and rollInput.valid and rollInput.text or "",
            rollType = rollType or "",
            targets = targets,
            modifiers = modifiers,
            triggers = triggers,
            boonValue = boonValue,
            isPowerRoll = isPowerRoll,
            tierTexts = tierTexts,
            highlightedTier = highlightedTier,
            rollId = resultPanel.data.rollid,
        }

        --each landed die, so remote viewers see the same faces the roller does.
        --The total is the roller's total label as shown (modifiers and any
        --post-roll edge/bane included), so both sides show the same number.
        if rollState == "finished" and m_rollInfo ~= nil then
            dialogState.dice = RollDiceFaces.Collect(m_rollInfo)
            dialogState.diceStyle = RollDiceFaces.Style(m_rollInfo)
            dialogState.total = tonumber(m_rollTotalLabel ~= nil and m_rollTotalLabel.valid and m_rollTotalLabel.text or nil)
        end

        if extraFields ~= nil then
            for k, v in pairs(extraFields) do
                dialogState[k] = v
            end
        end

        --the buttons other players get as pingable ghosts (pingButtons).
        if m_options ~= nil and m_options.pingButtons and rollState == "finished" then
            local reroll = nil
            if m_rerollGhost ~= nil and m_rerollGhost.visible then
                reroll = {
                    text = m_rerollGhost.text,
                    icon = m_rerollGhost.icon,
                    iconColor = m_rerollGhost.iconColor,
                    enabled = m_rerollGhost.enabled,
                }
            end
            dialogState.pingButtons = { accept = { text = g_acceptResultText }, reroll = reroll }
        end

        PublishPhoneCard(dialogState)

        CharacterPanel.UpdateAbilitySharing({ dialogState = dialogState })
    end

    local DuplicateTriggerToMultiTargets

    local RecalculateMultiTargets

    local rollInputContainer = gui.Panel {
        width = "100%",
        flow = "horizontal",
        halign = 'center',
        height = "auto",
        valign = "top",
        rollInput,
    }

    local CreateTriggerPanel = function(info)
        --Trigger tiles are only built for multi-target rolls, and every caller
        --of a multi-target roll passes the roller as options.creature.
        ---@cast creature -nil
        local m_info = info
        --Set when this tile stands for a triggered action offered against several
        --targets: one {row, targetid} per candidate, so a click can pick the row.
        ---@type nil|{row: table, targetid: string}[]
        local m_group = nil
        local token = dmhub.GetTokenById(info.charid)
        local triggerPanel
        local tokenPanel = gui.CreateTokenImage(token, {
            width = 48,
            height = 48,
            halign = "center",
            valign = "top",
        })

        --Badge on a shared tile showing which target the trigger was used on.
        local chosenTargetPanel = gui.CreateTokenImage(nil, {
            floating = true,
            interactable = false,
            width = 24,
            height = 24,
            halign = "right",
            valign = "top",
        })
        chosenTargetPanel:SetClass("collapsed", true)

        --The row a click on a shared tile acts on: the one already activated,
        --else the target the dialog is showing, else the first candidate.
        local GroupRowToActivate = function()
            --Only reached through ToggleGroup, whose callers all check m_group ~= nil.
            ---@cast m_group -nil
            for _, entry in ipairs(m_group) do
                if entry.row.triggered then
                    return entry.row
                end
            end
            local currentIndex = GetCurrentMultiTarget()
            if currentIndex ~= nil and m_multitargets ~= nil then
                --entries hold original targets; a redirected row keeps its originalid.
                local current = m_multitargets[currentIndex]
                local currentid = current.originalid or current.token.charid
                for _, entry in ipairs(m_group) do
                    if entry.targetid == currentid then
                        return entry.row
                    end
                end
            end
            return m_group[1].row
        end

        --Activates, re-options or clears a shared tile. Only one of its rows can
        --be active, since the triggered action applies to a single target.
        --augmentationIndex is an additional-cost option to toggle, or nil for
        --a plain click.
        local ToggleGroup = function(augmentationIndex)
            local row = GroupRowToActivate()
            if augmentationIndex == nil then
                row.triggered = not row.triggered
                row.augmentations = {}
            else
                row.triggered = true
                row.augmentations = row.augmentations or {}
                row.augmentations[augmentationIndex] = not row.augmentations[augmentationIndex]
            end
            ActiveTrigger.ClearOtherSharedPowerRollRows(m_multitargets, row)
            RecalculateMultiTargets()
            --push the pick to the prompt record so the reactor's trigger bar and
            --the other pending triggered-action prompts follow it.
            resultPanel:FireEventTree("dispatchTriggerUpdates")
        end

        local label = gui.Label {
            fontSize = 12,
            bold = true,
            width = "100%",
            height = "auto",
            halign = "center",
            textAlignment = "center",
        }

        local augmentationOptions = {}
        for i = 1, 3 do
            local index = i
            augmentationOptions[#augmentationOptions + 1] = gui.Label {
                width = 60,
                height = 16,
                fontSize = 12,
                minFontSize = 6,
                bgimage = true,
                swallowPress = true,
                press = function(element)
                    if element:FindParentWithClass("selftrigger") then
                        --it's our creature so can click directly.
                        if m_group ~= nil then
                            ToggleGroup(index)
                            return
                        end
                        m_info.triggered = true
                        m_info.augmentations = m_info.augmentations or {}
                        m_info.augmentations[index] = not m_info.augmentations[index]
                        DuplicateTriggerToMultiTargets(m_info)
                        RecalculateMultiTargets()
                        --push the pick to the trigger record: the roll waits on it.
                        resultPanel:FireEventTree("dispatchTriggerUpdates")
                    end
                end,
                rightClick = function(element)
                    if m_info.modifier.powerRollModifier:try_get("changeTarget") then
                        return
                    end
                    local tok = dmhub.GetTokenById(info.charid)
                    if tok == nil or not tok.canControl then
                        return
                    end
                    element.popup = gui.ContextMenu {
                        entries = {
                            {
                                text = cond(m_info.augmentations ~= nil and m_info.augmentations[index], "Deactivate", "Activate"),
                                click = function()
                                    element.popup = nil
                                    if m_group ~= nil then
                                        ToggleGroup(index)
                                        return
                                    end
                                    m_info.triggered = true
                                    m_info.augmentations = m_info.augmentations or {}
                                    m_info.augmentations[index] = not m_info.augmentations[index]
                                    DuplicateTriggerToMultiTargets(m_info)
                                    RecalculateMultiTargets()
                                    --push the pick to the trigger record: the roll waits on it.
                                    resultPanel:FireEventTree("dispatchTriggerUpdates")
                                end,
                            }
                        }
                    }
                end,

                hover = function(element)
                    local tok = dmhub.GetTokenById(m_info.charid)
                    if tok == nil then
                        return
                    end

                    local additionalModifiers = tok.properties:GetAdditionalCostModifiersForPowerTableTrigger(m_info
                    .modifier)
                    local modifier = additionalModifiers[index]
                    if modifier == nil then
                        return
                    end

                    local rules = StringInterpolateGoblinScript(modifier:try_get("rulesText", ""), tok.properties)
                    if rules ~= "" then
                        gui.Tooltip(rules)(element)
                    end
                end,
            }
        end

        local augmentationsPanel = gui.Panel {
            width = "auto",
            height = "auto",
            halign = "center",
            children = augmentationOptions,
            styles = {
                {
                    selectors = { "label" },
                    bgcolor = Styles.backgroundColor,
                    color = Styles.textColor,
                    borderWidth = 2,
                    borderColor = Styles.textColor,
                    textAlignment = "center",
                },
                {
                    selectors = { "label", "hover" },
                    bgcolor = Styles.textColor,
                    color = Styles.backgroundColor,
                    borderWidth = 2,
                    borderColor = Styles.textColor,
                },
                {
                    selectors = { "label", "selected" },
                    bgcolor = Styles.textColor,
                    color = Styles.backgroundColor,
                    borderWidth = 2,
                    borderColor = Styles.textColor,
                },
            },
        }

        --Before the roll is made a trigger cannot be activated (or its
        --controller pinged) -- a trigger is a reaction to the roll result.
        --This describes who will be able to activate it once the roll lands:
        --"You" when the local player controls the trigger's token, otherwise
        --the controlling player's name.
        local NotReadyTooltipText = function()
            local controllerName = "The trigger controller"
            local tok = m_info.charid and dmhub.GetTokenById(m_info.charid)
            if tok ~= nil and tok.valid then
                if tok.canControl then
                    controllerName = "You"
                else
                    controllerName = tok.playerNameOrNil or "The trigger controller"
                end
            end
            return string.format("%s will be able to activate the trigger once the roll is made.", controllerName)
        end

        triggerPanel = gui.Panel {
            classes = { "hideWhenMinimized", "triggerPanel", cond(dmhub.LookupTokenId(creature) == info.charid, "selftrigger", "othertrigger") },
            width = 80,
            height = 90,
            bgimage = true,
            flow = "vertical",

            hover = function(element)
                if not resultPanel:HasClass("finishedRolling") then
                    gui.Tooltip(NotReadyTooltipText())(element)
                    return
                end
                local tok = dmhub.GetTokenById(m_info.charid)
                if tok ~= nil then
                    local rules = StringInterpolateGoblinScript(m_info.modifier:try_get("rules", ""), tok.properties)
                    if rules ~= "" then
                        gui.Tooltip(rules)(element)
                    end
                end
            end,
            --group: for a triggered action offered against several targets, its
            --{row, targetid} candidates (info is the activated or first one).
            refreshTriggerInfo = function(element, info, group)
                m_info = info
                m_group = nil
                if group ~= nil and #group > 1 then
                    m_group = group
                end

                local chosenTargetToken = nil
                for _, entry in ipairs(m_group or {}) do
                    if entry.row.triggered then
                        chosenTargetToken = dmhub.GetTokenById(entry.targetid)
                        break
                    end
                end
                chosenTargetPanel:SetClass("collapsed", chosenTargetToken == nil)
                if chosenTargetToken ~= nil then
                    chosenTargetPanel:FireEventTree("token", chosenTargetToken)
                end

                element:SetClass("afterroll", info.modifier:try_get("forceReroll", false))

                local tok = dmhub.GetTokenById(info.charid)

                --selftrigger = this client activates the trigger with a click;
                --othertrigger = a click pings whoever answers for that token.
                --The roller's own triggers are ours, and so is any token we
                --control when no other online player should answer its prompts
                --(e.g. our other heroes in Encounter of the Week).
                local localAnswers = dmhub.LookupTokenId(creature) == info.charid
                if (not localAnswers) and tok ~= nil and tok.valid and tok.canControl and TokenPromptControllerId(tok) == nil then
                    localAnswers = true
                end
                element:SetClass("selftrigger", localAnswers)
                element:SetClass("othertrigger", not localAnswers)

                if tok ~= nil then
                    tokenPanel:FireEventTree("token", tok)

                    local augmentations = info.augmentations or {}
                    local additionalModifiers = tok.properties:GetAdditionalCostModifiersForPowerTableTrigger(info
                    .modifier)
                    for i = 1, #augmentationOptions do
                        local panel = augmentationOptions[i]
                        local modifier = additionalModifiers[i]
                        panel:SetClass("collapsed", modifier == nil)
                        if modifier ~= nil then
                            local amount, affordable, resourceName = tok.properties:GetTriggerOptionCost(modifier)
                            if not affordable then
                                panel:SetClass("collapsed", true)
                            else
                                panel.text = string.format("%d %s", amount, resourceName)
                                panel:SetClass("selected", augmentations[i])
                            end
                        end
                    end
                end

                element.selfStyle.halign = cond(info.hostile, "right", "left")

                element:SetClass("triggered", info.triggered)

                label.text = info.modifier.name
            end,
            --- @param element Panel
            ping = function(element, count)
                if count > 1 then
                    element:SetClass("ping", true)
                    element:SetClass("pong", not element:HasClass("pong"))

                    element:ScheduleEvent("ping", 0.25, count - 1)
                else
                    element:SetClass("ping", false)
                    element:SetClass("pong", false)
                end
            end,
            press = function(element)
                if m_info.modifier:try_get("forceReroll") and (not g_rollHolders[resultPanel]) then
                    return
                end
                if m_info.notakeback then
                    --this is a once-only trigger
                    return
                end
                if not resultPanel:HasClass("finishedRolling") then
                    --the roll has not been made yet, so the trigger cannot be
                    --activated (or its controller pinged) -- explain instead.
                    gui.Tooltip(NotReadyTooltipText())(element)
                    return
                end
                if element:HasClass("selftrigger") then
                    --it's this creature's trigger so it can click directly.
                    if m_group ~= nil then
                        ToggleGroup(nil)
                        return
                    end
                    m_info.triggered = not m_info.triggered
                    m_info.augmentations = {}
                    DuplicateTriggerToMultiTargets(m_info)
                    RecalculateMultiTargets()
                    --push the pick to the trigger record: the roll waits on it.
                    resultPanel:FireEventTree("dispatchTriggerUpdates")
                else
                    local text = "Pinging trigger controller."
                    local token = info.charid and dmhub.GetTokenById(info.charid)
                    if token and token.valid then
                        local player = token.playerNameOrNil
                        if player ~= nil then
                            text = string.format("Pinging %s to ask them to use the trigger.", player)
                        end
                    end

                    if dmhub.isDM then
                        text = text .. "\nRight-click to activate the trigger directly."
                    end

                    gui.Tooltip(text)(element)

                    m_info.ping = dmhub.GenerateGuid()
                    resultPanel:FireEventTree("dispatchTriggerUpdates")
                    element:FireEvent("ping", 12)
                end
            end,
            rightClick = function(element)
                if m_info.notakeback then
                    --this is a once-only trigger
                    return
                end

                if m_info.modifier:try_get("forceReroll") and (not element:HasClass("finishedRolling")) then
                    return
                end

                if m_info.modifier.powerRollModifier:try_get("changeTarget") then
                    return
                end

                local tok = dmhub.GetTokenById(info.charid)
                if tok == nil or not tok.canControl then
                    return
                end
                element.popup = gui.ContextMenu {
                    entries = {
                        {
                            text = cond(m_info.triggered, "Deactivate", "Activate"),
                            click = function()
                                element.popup = nil
                                if m_group ~= nil then
                                    ToggleGroup(nil)
                                    return
                                end
                                m_info.triggered = not m_info.triggered
                                m_info.augmentations = {}
                                DuplicateTriggerToMultiTargets(m_info)
                                RecalculateMultiTargets()
                                --push the pick to the trigger record: the roll waits on it.
                                resultPanel:FireEventTree("dispatchTriggerUpdates")
                            end,
                        }
                    }
                }
            end,
            tokenPanel,
            chosenTargetPanel,
            label,
            augmentationsPanel,
        }

        return triggerPanel
    end

    local m_openedTriggers = nil

        --tab panel
    local triggersTab = gui.Panel{

        styles = {
            {
                selectors = {"tab", "~hasTriggers"},
                collapsed = 1,
            },
            {
                selectors = {"tab", "~finishedRolling", "~rollPending"},
                collapsed = 1,
            }
        },

        classes = {"tab", "bgAccent"},
        x = -39,
        floating = true,
        valign = "top",
        halign = "left",
        height = 166*0.8,
        width = 33*0.8,
        bgimage = ActivatedAbility.TabBGImage(),

        gui.Label{
            color = "black",
            width = "auto",
            height = "auto",
            fontSize = 22,
            bold = true,
            text = "Triggers",
            y = -18,
            rotate = 90,
            halign = "center",
            valign = "center",
        },
    }


    local triggersContainer = gui.Panel {
        width = "100%",
        height = "auto",
        maxHeight = 96,
        wrap = true,
        flow = "horizontal",
        vscroll = true,
        valign = "top",

        styles = {
            {
                selectors = { "label" },
                color = Styles.textColor,
            },
            {
                selectors = { "label", "parent:triggered" },
                color = Styles.backgroundColor,
            },
            {
                selectors = { "triggerPanel" },
                bgcolor = Styles.RichBlack02,
            },
            {
                selectors = { "triggerPanel", "selftrigger" },
                border = 1,
                borderColor = "grey",
            },
            {
                selectors = { "triggerPanel", "selftrigger", "~triggered", "hover", "rolling" },
                bgcolor = Styles.textColor,
                brightness = 0.7,
            },
            {
                selectors = { "triggerPanel", "selftrigger", "~triggered", "hover", "~afterroll" },
                bgcolor = Styles.textColor,
                brightness = 0.7,
            },
            {
                selectors = { "triggerPanel", "triggered" },
                bgcolor = Styles.textColor,
            },
            {
                selectors = { "triggerPanel", "hover" },
                border = 1,
                borderColor = "white",
            },
            {
                selectors = { "triggerPanel", "ping" },
                border = 2,
                borderColor = "#ff00ff",
            },
            {
                selectors = { "triggerPanel", "ping", "pong" },
                borderColor = "#ff88ff",
            },

        },

        prepare = function(element, options)
            element:SetClass("collapsed", true)
        end,
        recalculatedMultiTargets = function(element, multitargets)
            if multitargets == nil then
                element:SetClass("collapsed", true)
                return
            end

            -- Show triggers from every target's row, one tile per prompt record
            -- (see ActiveTrigger.PowerRollRecordKey): a triggered action offered
            -- against several targets is one tile listing its candidate rows.
            local tiles = {}
            local tileByKey = {}
            for _, target in ipairs(multitargets) do
                for _, trigger in ipairs(target.triggers or {}) do
                    -- A row swapped to its redirect target keeps its original
                    -- target's id, so it stays on the same tile.
                    local targetid = target.originalid or target.token.charid
                    local key = ActiveTrigger.PowerRollRecordKey(trigger, targetid)
                    local tile = tileByKey[key]
                    if tile == nil then
                        tile = {
                            trigger = trigger,
                            hidden = trigger.failsRequirement,
                            shared = CharacterModifier.PowerRollTriggerChoosesTarget(trigger.modifier),
                            entries = {},
                        }
                        tileByKey[key] = tile
                        tiles[#tiles + 1] = tile
                    end
                    if tile.shared and not trigger.failsRequirement then
                        tile.entries[#tile.entries + 1] = { row = trigger, targetid = targetid }
                    end
                end
            end

            -- A shared tile shows its activated row, else its first eligible
            -- one, and hides only once every candidate fails its requirement.
            for _, tile in ipairs(tiles) do
                if tile.shared then
                    tile.hidden = #tile.entries == 0
                    if not tile.hidden then
                        tile.trigger = tile.entries[1].row
                        for _, entry in ipairs(tile.entries) do
                            if entry.row.triggered then
                                tile.trigger = entry.row
                                break
                            end
                        end
                    end
                end
            end

            element:SetClass("collapsed", false)

            local children = element.children
            for i, tile in ipairs(tiles) do
                local panel = children[i] or CreateTriggerPanel(tile.trigger)
                panel:FireEvent("refreshTriggerInfo", tile.trigger, cond(tile.shared, tile.entries, nil))
                children[i] = panel
            end

            local visibleCount = 0
            for i = 1, #children do
                local hidden = i > #tiles
                if not hidden and tiles[i].hidden then
                    hidden = true
                end
                children[i]:SetClass("collapsed", hidden)
                if not hidden then
                    visibleCount = visibleCount + 1
                end
                children[i]:FireEvent("cleartrigger")
            end

            element.children = children

            triggersTab:SetClass("hasTriggers", visibleCount > 0)
            m_rollResultsTab:SetClass("hasTriggers", visibleCount > 0)
        end,

        monitorGameEvent = "charactersUpdated",

        thinkTime = 0.5,
        think = function(element)
            --While this dialog is frozen under a stacked trigger roll, its copies of
            --the triggers go stale; re-sending them would undo what the trigger did
            --meanwhile (see Resume).
            if resultPanel.data.suspended then
                return
            end

            if (not element:HasClass("rolling") and (not element:HasClass("finishedRolling"))) then
                element:FireEvent("cleartriggers")
                return
            end

            if m_multitargets == nil or creature == nil then
                element:FireEvent("cleartriggers")
                return
            end

            local casterToken = dmhub.LookupToken(creature)
            if casterToken == nil then
                element:FireEvent("cleartriggers")
                return
            end

            --The rows behind each shared prompt (a triggered action offered once
            --for several targets), rebuilt every tick from the rows that pass
            --their roll requirements, so the prompt's candidate list stays current.
            local sharedEntries = {}
            for targetIndex, target in ipairs(m_multitargets) do
                for triggerIndex, trigger in ipairs(target.triggers) do
                    if CharacterModifier.PowerRollTriggerChoosesTarget(trigger.modifier) and not trigger.failsRequirement then
                        --Candidates are original targets, so a retarget that swaps a
                        --row to a new creature does not drop the prompt's pick.
                        local targetid = target.originalid or target.token.charid
                        local key = ActiveTrigger.PowerRollRecordKey(trigger, targetid)
                        local entries = sharedEntries[key] or {}
                        sharedEntries[key] = entries
                        entries[#entries + 1] = {
                            targetIndex = targetIndex,
                            triggerIndex = triggerIndex,
                            targetid = targetid,
                        }
                    end
                end
            end

            for targetIndex, target in ipairs(m_multitargets) do
                for triggerIndex, trigger in ipairs(target.triggers) do
                    local targetAll = (trigger.modifier:try_get("multitarget", "one") == "all")
                    local choosesTarget = CharacterModifier.PowerRollTriggerChoosesTarget(trigger.modifier)
                    if m_openedTriggers == nil then
                        m_openedTriggers = {}
                    end

                    -- Keyed by the original target so a row swapped to its redirect
                    -- target keeps talking to the same trigger record.
                    local key = ActiveTrigger.PowerRollRecordKey(trigger, target.originalid or target.token.charid)

                    -- Applied by itself before the roll (an "Apply Automatically"
                    -- redirect): there is nothing to ask its owner, and publishing it
                    -- would let their copy of the prompt undo the redirect.
                    if trigger.autoActivated then
                        goto continueTriggerThink
                    end

                    -- Skip triggers that fail roll requirements. A shared prompt
                    -- only drops out once none of its candidates pass.
                    if trigger.failsRequirement then
                        if m_openedTriggers[key] ~= nil and not (choosesTarget and sharedEntries[key] ~= nil) then
                            local activeTrigger = m_openedTriggers[key]
                            if not activeTrigger:try_get("_tmp_failsRequirement") then
                                activeTrigger.dismissed = true
                                activeTrigger._tmp_failsRequirement = true
                                activeTrigger._tmp_refreshTime = 0
                            end
                        end
                        goto continueTriggerThink
                    end

                    -- Restore triggers that previously failed requirements but now pass
                    if m_openedTriggers[key] ~= nil and m_openedTriggers[key]:try_get("_tmp_failsRequirement") then
                        local activeTrigger = m_openedTriggers[key]
                        activeTrigger._tmp_failsRequirement = nil
                        activeTrigger.dismissed = false
                        activeTrigger.triggered = trigger.triggered or false
                        activeTrigger._tmp_refreshTime = 0
                    end

                    if m_openedTriggers[key] == nil then
                        local triggerIndexes
                        local targets = {}
                        if choosesTarget then
                            triggerIndexes = sharedEntries[key]
                            for _, entry in ipairs(triggerIndexes) do
                                targets[#targets + 1] = entry.targetid
                            end
                        else
                            triggerIndexes = {
                                {
                                    targetIndex = targetIndex,
                                    triggerIndex = triggerIndex,
                                    targetid = target.originalid or target.token.charid,
                                },
                            }
                            if targetAll then
                                targets = { casterToken.charid }
                            else
                                targets = { target.token.charid }
                            end
                        end

                        local triggered = ActiveTrigger.PowerRollRowTriggered(trigger)

                        local activeTrigger = ActiveTrigger.new {
                            id = dmhub.GenerateGuid(),
                            targets = targets,
                            triggered = triggered,
                            dismissed = trigger.dismissed,
                            powerRollModifier = trigger.modifier,
                            casterid = dmhub.LookupTokenId(creature),
                            originalAbilityRange = trigger.originalAbilityRange,
                            free = trigger.modifier:try_get("type") == "free",
                        }

                        --the trigger's owner pays; a formula cost is evaluated against them.
                        local ownerToken = dmhub.GetTokenById(trigger.charid)
                        local costPayer = ownerToken ~= nil and ownerToken.properties or nil
                        if trigger.modifier.powerRollModifier:try_get("resourceCostType") == "cost" then
                            activeTrigger.heroicResourceCost = trigger.modifier.powerRollModifier:ResolveResourceCostAmount(costPayer)
                        elseif trigger.modifier.powerRollModifier:try_get("resourceCostType") == "epic" then
                            activeTrigger.epicResourceCost = trigger.modifier.powerRollModifier:ResolveResourceCostAmount(costPayer)
                        end

                        activeTrigger._tmp_tokenid = trigger.charid
                        activeTrigger._tmp_refreshTime = 0
                        activeTrigger._tmp_triggerIndexes = triggerIndexes
                        if choosesTarget then
                            activeTrigger.candidateTargets = true
                            activeTrigger.triggered, activeTrigger.chosenTargetId = ActiveTrigger.PowerRollRowsState(activeTrigger, m_multitargets)
                        end
                        trigger.forceupdate = false

                        m_openedTriggers[key] = activeTrigger
                    else
                        local activeTrigger = m_openedTriggers[key]
                        if choosesTarget and ActiveTrigger.SyncPowerRollCandidates(activeTrigger, sharedEntries[key]) then
                            activeTrigger._tmp_refreshTime = 0
                        end

                        if trigger.forceupdate then
                            trigger.forceupdate = false
                            activeTrigger.triggered = trigger.triggered
                            activeTrigger.dismissed = trigger.dismissed
                            trigger._tmp_refreshTime = 0
                        end
                    end
                    ::continueTriggerThink::
                end
            end

            if m_openedTriggers ~= nil then
                element.monitorGame = "/characters"

                --Publish the strike's current targets (redirects included) on each
                --trigger, so a retarget picker can grey out creatures already hit.
                local strikeTargets = {}
                for _, target in ipairs(m_multitargets) do
                    if target.token ~= nil then
                        strikeTargets[#strikeTargets + 1] = target.token.charid
                    end
                end
                local strikeTargetsKey = table.concat(strikeTargets, ",")

                --Activated prompts go out last: accepting a triggered action
                --withdraws the reactor's other triggered-action prompts, and a
                --stale copy of one of those sent afterwards would bring it back.
                local due = {}
                for key, activeTrigger in pairs(m_openedTriggers) do
                    if activeTrigger:try_get("_tmp_strikeTargetsKey") ~= strikeTargetsKey then
                        activeTrigger._tmp_strikeTargetsKey = strikeTargetsKey
                        activeTrigger.strikeTargets = table.shallow_copy(strikeTargets)
                        activeTrigger._tmp_refreshTime = 0
                    end
                    if activeTrigger._tmp_refreshTime == 0 or dmhub.Time() > activeTrigger._tmp_refreshTime + 20 then
                        due[#due + 1] = activeTrigger
                    end
                end
                table.sort(due, function(a, b)
                    return cond(a.triggered, 1, 0) < cond(b.triggered, 1, 0)
                end)

                for _, activeTrigger in ipairs(due) do
                    activeTrigger._tmp_refreshTime = dmhub.Time()
                    local token = dmhub.GetTokenById(activeTrigger._tmp_tokenid)
                    if token ~= nil then
                        token:ModifyProperties {
                            description = "Set Trigger",
                            execute = function()
                                token.properties:DispatchAvailableTrigger(activeTrigger)
                            end,
                        }
                    end
                end
            end
        end,

        --used to see if we've changed the trigger status of any triggers. If we have
        --then dispatch the updates.
        dispatchTriggerUpdates = function(element)
            if m_openedTriggers == nil or m_multitargets == nil or resultPanel.data.suspended then
                return
            end

            local haveUpdates = false

            for key, activeTrigger in pairs(m_openedTriggers) do
                local triggered, chosenTargetId, ping = ActiveTrigger.PowerRollRowsState(activeTrigger, m_multitargets)
                if not activeTrigger.candidateTargets then
                    --only a shared prompt records a pick; the rest have one target.
                    chosenTargetId = activeTrigger.chosenTargetId
                end

                if triggered ~= activeTrigger.triggered or ping ~= activeTrigger.ping or chosenTargetId ~= activeTrigger.chosenTargetId then
                    if triggered and activeTrigger.powerRollModifier and activeTrigger.powerRollModifier:try_get("forceReroll") then
                        --this is a once-only trigger
                        activeTrigger.dismissed = true
                    end

                    activeTrigger.triggered = triggered
                    activeTrigger.ping = ping
                    activeTrigger.chosenTargetId = chosenTargetId
                    activeTrigger._tmp_refreshTime = 0 --this will force it to re-send.
                    haveUpdates = true
                end
            end

            if haveUpdates then
                element:FireEvent("think")
            end
        end,

        charactersUpdated = function(element)
            if m_openedTriggers == nil then
                return
            end

            local needUpdate = false

            for key, trigger in pairs(m_openedTriggers) do
                local token = dmhub.GetTokenById(trigger._tmp_tokenid)
                if token ~= nil then
                    local tokenTriggers = token.properties:GetAvailableTriggers() or {}
                    local tokenTrigger = tokenTriggers[trigger.id]
                    --retargetid and chosenTargetId can change without triggered flipping
                    --(a Devilish Charm redirect, a map pick), and dismissed must sync so our
                    --periodic re-dispatch doesn't revive a prompt the reactor withdrew.
                    if tokenTrigger ~= nil and (tokenTrigger.triggered ~= trigger.triggered or tokenTrigger.retargetid ~= trigger.retargetid or tokenTrigger.resolving ~= trigger.resolving or tokenTrigger.dismissed ~= trigger.dismissed or tokenTrigger.chosenTargetId ~= trigger.chosenTargetId) then
                        trigger.triggered = tokenTrigger.triggered
                        trigger.retargetid = tokenTrigger.retargetid
                        --carry resolving into our copy so the periodic re-dispatch
                        --of this record can't clobber the owner's in-progress flag.
                        trigger.resolving = tokenTrigger.resolving
                        trigger.dismissed = tokenTrigger.dismissed
                        trigger.chosenTargetId = tokenTrigger.chosenTargetId
                        needUpdate = true

                        --update any triggers to match; a shared prompt only
                        --activates the row of the target it was used on.
                        if m_multitargets ~= nil then
                            ActiveTrigger.ApplyPowerRollStateToRows(trigger, m_multitargets, function(target, triggerInfo)
                                DuplicateTriggerToMultiTargets(triggerInfo)

                                --a redirect trigger chose (or withdrew) a new
                                --target: swing the targeting arrow to match.
                                RetargetArrowForTrigger(target, triggerInfo)
                            end)
                        end
                    end
                end
            end

            if needUpdate then
                SyncLiveRetargets()
                RecalculateMultiTargets()
            end
        end,

        destroy = function(element)
            element:FireEvent("closedialog")
        end,

        closedialog = function(element)
            element:FireEvent("cleartriggers")
        end,

        --- @param element Panel
        cleartriggers = function(element)
            element.monitorGame = nil
            if m_openedTriggers == nil then
                return
            end

            local triggersByToken = {}
            for key, trigger in pairs(m_openedTriggers) do
                local triggerList = triggersByToken[trigger._tmp_tokenid] or {}
                triggersByToken[trigger._tmp_tokenid] = triggerList
                triggerList[#triggerList + 1] = trigger
            end

            m_openedTriggers = nil
            m_appliedArrowRetargets = {}

            for tokenid, triggerList in pairs(triggersByToken) do
                local token = dmhub.GetTokenById(tokenid)
                if token ~= nil and token.valid then
                    token:ModifyProperties {
                        description = "Clear Triggers",
                        undoable = false,
                        execute = function()
                            for _, trigger in ipairs(triggerList) do
                                token.properties:ClearAvailableTrigger(trigger)
                            end
                        end,
                    }
                end
            end
        end,
    }

    local triggersWithTabContainer = gui.Panel{
        width = "100%",
        height = "auto",
        maxHeight = 96,
        valign = "top",
        classes = {"triggersContainer"},
        bgimage = true,

        styles = ThemeEngine.MergeTokens{
            {
                selectors = {"triggersContainer"},
                bgcolor = "clear",
            },
            {
                selectors = {"triggersContainer", "finishedRolling"},
                bgcolor = g_timelineHighlightColor,
            },
        },


        triggersContainer,
        triggersTab,

    }

    local tableStyles = {
        Styles.Table,
        gui.Style {
            selectors = { "label" },
            pad = 6,
            fontSize = 20,
            width = "auto",
            height = "auto",
            color = Styles.textColor,
            valign = "center",
        },
        gui.Style {
            selectors = { "row" },
            width = "auto",
            height = "auto",
            bgimage = "panels/square.png",
            bgcolor = "clear",
        },
        gui.Style {
            selectors = { "row", "oddRow" },
            bgcolor = "clear",
        },
        gui.Style {
            selectors = { "row", "evenRow" },
            bgcolor = "clear",
        },
    }

    m_customContainer = gui.Panel {
        styles = tableStyles,
        flow = "vertical",
        width = "100%",
        height = "auto",
    }

    m_rollTotalLabel = gui.Label{
        classes = {"shownWhenRollingOrFinished"},
        halign = "center",
        textAlignment = "center",
        width = 60,
        height = "auto",
        fontSize = 28,
        bold = true,
        color = "white",
        vmargin = 4,
        text = "",

        data = {
            diceFaces = {},
            mod = 0,
        },

        beginRoll = function(element, rollInfo, rollid)
            element.data.diceFaces = {}
            element.data.mod = rollInfo.total
            for _, roll in ipairs(rollInfo.rolls) do
                element.data.mod = element.data.mod - roll.result
                local events = chat.DiceEvents(roll.guid)
                if events ~= nil then
                    events:Listen(element)
                end
            end
            -- On re-rolls rollInfo.total is stale; use the stored modifier
            -- so diceface events compute the correct running total.
            if m_rollNonDiceModifier ~= nil and #rollInfo.rolls > 0 then
                element.data.mod = m_rollNonDiceModifier
            end
            if #rollInfo.rolls == 0 then
                element.text = tostring(rollInfo.total)
            end
        end,

        diceface = function(element, diceguid, num, timeRemaining)
            element.data.diceFaces[diceguid] = num
            local total = element.data.mod
            for _, value in pairs(element.data.diceFaces) do
                total = total + value
            end
            element.text = tostring(total)
        end,

        -- After the roll, edges/banes applied via the boon bar adjust the total by
        -- +/-2 (a single net edge/bane) but the dice are already settled, so the
        -- label is never refreshed by diceface. Recompute here when the multitarget
        -- recalculation fires (the boon-bar press triggers RecalculateMultiTargets).
        -- This is the current target's effective roll, the same math as
        -- CalculateMultitargetsFromRollProperties. A double edge/bane shifts the
        -- tier rather than the total, so the displayed total correctly stays put.
        recalculatedMultiTargets = function(element)
            if not element:HasClass("finishedRolling") then
                return
            end
            if m_rollInfo == nil then
                return
            end

            local idx = GetCurrentMultiTarget()
            local target = nil
            if idx ~= nil and m_multitargets ~= nil then
                target = m_multitargets[idx]
            end

            local effectiveRoll = EffectiveRollForTarget(target) --[[@as table]]
            element.text = tostring(effectiveRoll.total)
        end,
    }

    m_rollResults = gui.Panel{
        classes = { "hideWhenMinimized", "resultsPanel" },
        width = "100%",
        height = "auto",
        halign = "left",
        valign = "top",
        bgimage = true,
        styles = ThemeEngine.MergeTokens{
            {
                selectors = {"resultsPanel"},
                bgcolor = "clear",
            },
            {
                selectors = {"resultsPanel", "rolling"},
                bgcolor = g_timelineHighlightColor,
            },
        },

        m_rollResultsTab,
        m_customContainer,
    }

    m_tableContainer = gui.Table {
        width = "60%",
        height = "auto",
        halign = "center",
        valign = "top",
        flow = "vertical",
        styles = tableStyles,
    }


    local multitokenContainer = gui.Panel {
        styles = ThemeEngine.MergeTokens{
            {
                selectors = { "tokenContainer" },
                bgimage = "panels/square.png",
                bgcolor = "clear",
            },
            {
                selectors = { "tokenContainer", "selected" },
                bgimage = "panels/square.png",
                borderWidth = 1,
                borderColor = "black",
            },
            {
                selectors = { "tokenContainer", "hover" },
                bgimage = "panels/square.png",
                bgcolor = "#ffffff22",
            },
            {
                selectors = { "icon" },
                bgimage = "game-icons/surge.png",
                width = 16,
                height = 16,
                bgcolor = "#ffffff66",
            },
            {
                selectors = { "icon", "activated" },
                bgcolor = "white",
            },

            --Target names and boon notes sit on the dialog's dark surface in every
            --roll state, so one theme text colour covers them all.
            {
                selectors = {"label"},
                priority = 5,
                color = "@fgStrong",
            },
        },
        width = "auto",
        height = "auto",
        maxHeight = 100,
        maxWidth = 350,
        vscroll = true,
        halign = "center",
        valign = "top",
        bmargin = 4,
        flow = "horizontal",
        wrap = true,
        prepare = function(element, options)
            if m_multitargets == nil or #m_multitargets <= 1 then
                element:SetClass("collapsed", true)
                return
            end

            element:SetClass("collapsed", false)

            local children = {}

            for i, target in ipairs(m_multitargets) do
                local nameLabel = gui.Label {
                    fontSize = 12,
                    minFontSize = 8,
                    bold = true,
                    width = "95%",
                    height = "auto",
                    maxHeight = 30,
                    halign = "center",
                    textOverflow = "truncate",
                    --a map object shows the Name set in its object editor ("Shelf 2"), not its artwork's name.
                    --_G.creature is the creature type: the local `creature` here is the roller.
                    text = _G.creature.TokenDisplayName(target.token),
                    textAlignment = "center",
                }
                local boonLabel = gui.Label {
                    fontSize = 10,
                    width = "95%",
                    height = "auto",
                    halign = "center",
                    valign = "top",
                    textAlignment = "center",
                    characterLimit = 28,

                    hover = function(element)
                        if target.text ~= nil then
                            gui.Tooltip(target.text)(element)
                        end
                    end,

                    recalculatedMultiTargets = function(element, multitargets)
                        if multitargets == nil then
                            return
                        end

                        local maintarget = multitargets[GetCurrentMultiTarget()]
                        local multitarget = multitargets[i]

                        if maintarget == nil or multitarget == nil then
                            return
                        end


                        if maintarget == multitarget then
                            element.text = ""
                            return
                        end

                        local maintargetModifiers = {}
                        local multitargetModifiers = {}

                        for _, mod in ipairs(maintarget.modifiers) do
                            if mod.modifier ~= nil then
                                local ischecked = false
                                local force = mod.modifier:try_get("force", false)
                                if mod.override ~= nil then
                                    ischecked = mod.override
                                elseif force then
                                    ischecked = true
                                elseif mod.hint ~= nil then
                                    ischecked = mod.hint.result
                                end

                                if ischecked then
                                    maintargetModifiers[mod.modifier.name] = true
                                end
                            end
                        end

                        for _, mod in ipairs(multitarget.modifiers) do
                            if mod.modifier ~= nil then
                                local ischecked = false
                                local force = mod.modifier:try_get("force", false)
                                if mod.override ~= nil then
                                    ischecked = mod.override
                                elseif force then
                                    ischecked = true
                                elseif mod.hint ~= nil then
                                    ischecked = mod.hint.result
                                end

                                if ischecked then
                                    multitargetModifiers[mod.modifier.name] = true
                                end
                            end
                        end

                        local text = ""

                        for k, _ in pairs(maintargetModifiers) do
                            if multitargetModifiers[k] == nil then
                                text = text .. " <s>" .. k .. "</s>"
                            end
                        end

                        for k, _ in pairs(multitargetModifiers) do
                            if maintargetModifiers[k] == nil then
                                text = text .. " <b>" .. k .. "</b>"
                            end
                        end

                        element.text = text
                    end,
                }

                local surges = {}
                for surgeNum = ((creature ~= nil) and creature:GetMaxSurgeCount() or 3), 1, -1 do
                    surges[#surges + 1] = gui.Panel {
                        classes = { "icon", "hideWhenMinimized" },
                        textCalculated = function(element, calculationOptions)
                            if m_multitargets == nil or m_multitargets[i] == nil then
                                return
                            end
                            element:SetClass("activated", (m_multitargets[i].surges or 0) >= surgeNum)

                            --Every caller of a multi-target roll passes the roller as options.creature.
                            ---@cast creature -nil
                            local surgesAvailable = creature:GetAvailableSurges()
                            for i = 1, #m_multitargets do
                                surgesAvailable = surgesAvailable - (m_multitargets[i].surges or 0)
                            end

                            if rollProperties ~= nil then
                                surgesAvailable = surgesAvailable + rollProperties:try_get("surges", 0)
                            end

                            element:SetClass("hidden", (not m_surgeDamageAllowed) or (surgeNum - (m_multitargets[i].surges or 0)) > surgesAvailable)
                        end,
                        press = function(element)
                            if m_multitargets[i].surges == surgeNum then
                                m_multitargets[i].surges = surgeNum - 1
                            else
                                m_multitargets[i].surges = surgeNum
                            end
                            RecalculateMultiTargets()
                        end,
                    }
                end

                --Hovering a portrait shows which creature it is on the map with the amber
                --"locate" ring (styled in TokenUI.lua; the action bar's cast prompt uses it
                --for hovered choices). The engine pulse alone is too brief to see.
                local targetid = target.token.charid
                local function SetLocateRing(element, on)
                    element.data.locating = on
                    local tok = dmhub.GetTokenById(targetid)
                    if tok == nil or not tok.valid then
                        return
                    end
                    if on then
                        dmhub.PulseHighlightToken(targetid)
                    end
                    if tok.bottomsheet ~= nil and tok.bottomsheet.valid then
                        tok.bottomsheet:SetClassTree("locate", on)
                    end
                end

                local tokenPanel = gui.Panel {
                    classes = { "tokenContainer", "hideWhenMinimized", cond(targetCreature == target.token.properties, "selected") },
                    width = 80,
                    minHeight = 80,
                    maxHeight = 120,
                    height = "auto",
                    flow = "vertical",
                    halign = "center",
                    data = { locating = false },

                    hover = function(element)
                        SetLocateRing(element, true)
                    end,

                    dehover = function(element)
                        SetLocateRing(element, false)
                    end,

                    --The row is rebuilt on every prepare and the dialog can close under the
                    --pointer, so a portrait that goes away while hovered takes its ring with it.
                    destroy = function(element)
                        if element.data.locating then
                            SetLocateRing(element, false)
                        end
                    end,

                    press = function(element)
                        for i, child in ipairs(element.parent.children) do
                            child:SetClass("selected", child == element)
                        end
                        targetCreature = target.token.properties
                        m_options.targetCreature = targetCreature
                        m_options.modifiers = m_multitargets[i].modifiers

                        local calculationOptions = m_lastCalculationOptions or {}
                        calculationOptions.surges = target.surges or 0

                        resultPanel:FireEventTree('prepare', m_options)
                        CalculateRollText(calculationOptions)

                        RecalculateMultiTargets()
                    end,

                    gui.Panel {
                        flow = "horizontal",
                        width = "100%",
                        height = 48,
                        gui.CreateTokenImage(target.token, {
                            halign = "center",
                            valign = "top",
                            tmargin = 4,
                            width = 48,
                            height = 48,
                            bgcolor = "white",
                        }),

                        gui.Panel {

                            floating = true,
                            halign = "right",
                            flow = "vertical",
                            height = "100%",
                            width = 16,
                            children = surges,
                        }
                    },

                    nameLabel,
                    boonLabel,
                }

                children[#children + 1] = tokenPanel
            end

            element.children = children
        end,
    }

    alternateRollsBar = gui.Panel {
        classes = { "hideWhenMinimized", "advantage-bar" },
        prepare = function(element, options)
            if options.alternateOptions == nil or #options.alternateOptions <= 1 then
                element:SetClass("collapsed-anim", true)
                return
            end

            local chooseAlternate = options.chooseAlternate
            local children = {}
            for optionIndex, alternate in ipairs(options.alternateOptions) do
                children[#children + 1] = gui.Label {
                    bgimage = 'panels/square.png',
                    classes = { 'advantage-element', cond(options.alternateChosen == optionIndex, "selected") },
                    text = alternate.text,
                    press = function(element)
                        chooseAlternate(optionIndex)
                    end,
                }
            end

            element.children = children
            element:SetClass("collapsed-anim", false)
        end,
    }

    --Says what this roll actually is. A roll our own ability cast started has
    --the ability card above it to explain itself, but a roll someone else
    --pushed at us -- an opposed test, say -- arrives with nothing but a number.
    --Opt-in via options.promptHeader so the ability-cast rolls, which all pass a
    --description for the chat log, are not affected.
    local promptHeaderLabel = gui.Label {
        classes = { "hideWhenMinimized", "promptHeader", "collapsed-anim" },
        --Must be 100%, not auto: an auto label sizes to its text and can come out
        --wider than the dialog, which makes the dialog scrollable and clips its
        --own bottom. Long text wraps instead.
        width = "100%",
        height = "auto",
        halign = "center",
        valign = "top",
        textAlignment = "center",
        fontSize = 18,
        bmargin = 4,
        prepare = function(element, options)
            local text = options.promptHeader
            if type(text) ~= "string" then
                text = ""
            end
            element.text = text
            element:SetClass("collapsed-anim", text == "")
        end,
    }

    if GameSystem.UseBoons then
        local boonsBanesLabels = {}

        local m_currentBoons = 0

        for i=1,#g_boonsLabels do
            local text = g_boonsLabels[i]
            local iconPanel = nil
            local arrows = {}
            if i ~= 3 then
                for j=1, cond(i==1 or i == 5, 2, 1) do
                    local y = 0
                    if i == 1 or i == 5 then
                        y = cond(j == 1, 2, -2)
                    end
                    -- No "icon" class: the dialog's local {icon} rule paints
                    -- bgcolor white and would override the bgSuccess/bgDanger
                    -- tint below. {image} keeps the arrow true-color at rest.
                    arrows[#arrows + 1] = gui.Panel {
                        classes = { "image", cond(i < 3, "boonIcon", "baneIcon") },
                        bgimage = "drawsteel/Icons_Nav_CollapseArrow.png",
                        width = 16,
                        height = 16,
                        scale = cond(i < 3, nil, {y=-1, x=1}),
                        y = y,
                        interactable = false,
                    }
                end
                iconPanel = gui.Panel{
                    classes = {"iconPanel"},
                    flow = "none",
                    width = 16,
                    height = 16,
                    valign = "center",
                    children = arrows,
                }
            end
            local label = gui.Label{
                classes = { "sizeS" },
                text = text,
                valign = "center",
                width = "auto",
                height = "auto",
                bgimage = "panels/square.png",
                textAlignment = "center",
            }
            boonsBanesLabels[#boonsBanesLabels + 1] = gui.Panel {
                classes = {"boonBaneEntry", "bgAlt", "border", "hoverable", cond(i <= 2, "bane", cond(i >= 4, "boon"))},
                bgimage = true,
                width = "auto",
                height = "auto",
                flow = "horizontal",
                borderWidth = 2,
                cornerRadius = 3,
                hpad = 6,
                vpad = 2,
                hmargin = 2,
                vmargin = 2,
                cond(i < 4, iconPanel, label),
                cond(i < 4, label, iconPanel),
                press = function(element)
                    local delta = (i - 3) - m_currentBoons
                    m_boons = m_boons + delta
                    local index = GetCurrentMultiTarget()
                    if index ~= nil and m_multitargets ~= nil then
                        m_multitargets[index].boonsOverride = (m_multitargets[index].boonsOverride or 0) + delta
                    end
                    CalculateRollText()
                    RecalculateMultiTargets()
                end,
                textCalculated = function(element, calculationOptions)
                    local rollInfo = (calculationOptions or {}).rollInfo or {}
                    local boons = rollInfo.boons or 0
                    local banes = rollInfo.banes or 0
                    if boons > 0 and banes > 0 then
                        if boons > banes then
                            m_currentBoons = 1
                        elseif boons < banes then
                            m_currentBoons = -1
                        else
                            m_currentBoons = 0
                        end
                    else
                        m_currentBoons = boons - banes
                    end
                    local sel = m_currentBoons == i - 3
                    element:SetClass("selected", sel)
                    -- Selection border by semantic: success (edge/boon),
                    -- danger (bane), info (none); neutral border at rest.
                    -- Selected boxes get a thicker border.
                    element:SetClass("borderSuccess", sel and i >= 4)
                    element:SetClass("borderDanger", sel and i <= 2)
                    element:SetClass("borderInfo", sel and i == 3)
                    element:SetClass("border", not sel)
                    element.selfStyle.borderWidth = sel and 4 or 2
                    label:SetClass("bold", sel)
                    -- Tint the direction arrows to match the selected border;
                    -- true-color (image) at rest, success/danger when selected.
                    for _, arrow in ipairs(arrows) do
                        arrow:SetClass("image", not sel)
                        arrow:SetClass("bgSuccess", sel and i >= 4)
                        arrow:SetClass("bgDanger", sel and i <= 2)
                    end
                end,
            }
        end

        boonBar = gui.Panel {
            classes = { "hideWhenMinimized", "boonbanePanel" },
            halign = "center",
            width = "auto",
            height = "auto",
            flow = "horizontal",
            vmargin = 2,

            prepare = function(element, options)
                element:SetClass("collapsed", not GameSystem.AllowBoonsForRoll(options))

                local index = GetCurrentMultiTarget()
                if index ~= nil and m_multitargets ~= nil then
                    m_boons = (m_multitargets[index].boonsOverride or 0)
                end
            end,

            children = boonsBanesLabels,
        }

        boonBar:AddChild(gui.Panel {
            classes = { "icon", "undoIcon", "image" },
            bgimage = "panels/hud/anticlockwise-rotation.png",
            floating = true,
            halign = "right",
            x = 20,
            width = 16,
            height = 16,
            textCalculated = function(element, calculationOptions)
                element:SetClass("hidden", m_boons == 0)
            end,
            press = function(element)
                m_boons = 0
                CalculateRollText()
            end,
        })

        if m_strictRolls then
            --Strictly Enforce Rolls: the edge/bane bar reports what the rules
            --worked out, it is not a picker. Recursive because `interactable`
            --does not cascade -- this covers the five entry boxes and the
            --reset arrow in one call. Their "hoverable" highlight goes with
            --the clicks, which is the point: nothing here looks pressable.
            boonBar:MakeNonInteractiveRecursive()
        end
    end


    --The main row's surge icons by count, pressed for a phone player.
    local m_surgeIcons = {}

    local CreateSurgeIcon = function(index)
        local icon
        icon = gui.Panel {
            classes = { "icon", "surges" },
            --Surges a modifier grants for this roll only (e.g. Trained Assassin) are lost if
            --unused; say so when hovering one of those icons.
            hover = function(element)
                if rollProperties == nil or element:HasClass("inactive") then
                    return
                end
                local forfeitable = rollProperties:try_get("surges", 0) - rollProperties:try_get("nonwastedSurges", 0)
                if index > forfeitable then
                    return
                end
                local names = {}
                for _, mod in ipairs(GetEnabledModifiers()) do
                    local m = mod.modifier
                    if m ~= nil and m:try_get("surges", "") ~= "" and not m:try_get("surgesCanBeKept", false) then
                        names[#names + 1] = trim(m.name)
                    end
                end
                if #names > 0 then
                    gui.Tooltip(string.format("%s: If not used on this strike, this surge is forfeited", table.concat(names, ", ")))(element)
                end
            end,
            width = 24,
            height = 24,
            textCalculated = function(element, calculationOptions)
                local surgesAvailable = 0
                if creature ~= nil then
                    surgesAvailable = creature:GetAvailableSurges()
                end

                if rollProperties ~= nil then
                    surgesAvailable = surgesAvailable + rollProperties:try_get("surges", 0)
                end

                if m_multitargets ~= nil and #m_multitargets > 1 then
                    local mainTarget = GetCurrentMultiTarget()
                    for i = 1, #m_multitargets do
                        if i ~= mainTarget and m_multitargets[i].surges ~= nil then
                            surgesAvailable = surgesAvailable - m_multitargets[i].surges
                        end
                    end
                end

                m_lastCalculationOptions = calculationOptions
                calculationOptions = calculationOptions or {}
                element:SetClass("collapsed",
                    rollProperties == nil or rollProperties.typeName ~= "RollPropertiesPowerTable" or creature == nil or
                    (not m_surgeDamageAllowed) or surgesAvailable < index)
                if rollProperties ~= nil and (not element:HasClass("collapsed")) then
                    element:SetClass("override", calculationOptions.surges ~= nil)
                    element:SetClass("inactive",
                        (calculationOptions.surges or rollProperties:try_get("surges", 0)) < index)
                    if (not element:HasClass("inactive")) then
                        --The icon is collapsed above whenever creature is nil.
                        ---@cast creature -nil
                        local mods = GetEnabledModifiers()
                        local newSurgeDamage
                        for _, mod in ipairs(mods) do
                            if mod.modifier ~= nil and mod.modifier:try_get("rollRequirement") == "surges" and mod.modifier:try_get("surgeDamageType") ~= "untyped" then
                                newSurgeDamage = mod.modifier.surgeDamageType
                            end
                        end
                        if newSurgeDamage ~= nil then
                            rollProperties:ModifyDamageWithType(creature:HighestCharacteristic(), newSurgeDamage)
                        else
                            rollProperties:ModifyDamage(creature:HighestCharacteristic())
                        end
                    end
                end
            end,

            press = function(element)
                local surgesOverride = index
                if not element:HasClass("inactive") then
                    surgesOverride = surgesOverride - 1
                end

                local maxSurges = (creature ~= nil) and creature:GetMaxSurgeCount() or 3
                if surgesOverride > maxSurges then
                    surgesOverride = maxSurges
                end

                local options = m_lastCalculationOptions or {}
                options.surges = surgesOverride

                if m_multitargets ~= nil and GetCurrentMultiTarget() <= #m_multitargets then
                    m_multitargets[GetCurrentMultiTarget()].surges = surgesOverride
                end

                -- Re-check requirements with the updated surge count, then
                -- recalculate LAST. Same order as every modifier toggle: the
                -- triggers container collapses itself on 'prepare' and is only
                -- rebuilt by recalculatedMultiTargets, so recalculating first
                -- and preparing after left the trigger cards hidden behind a
                -- still-lit Triggers tab (bug report 4J6R4M7W).
                if rollProperties ~= nil then
                    local rollInfo = dmhub.ParseRoll(rollInput.text, creature)
                    resultPanel:FireEventTree("prepareBeforeRollProperties", rollInfo, GetEnabledModifiers(), rollProperties)
                    resultPanel:FireEventTree('prepare', m_options)
                end
                CalculateRollText(options)
                RecalculateMultiTargets()
            end,
        }
        m_surgeIcons[index] = icon
        return icon
    end

    surgesBar = gui.Panel {
        classes = { "hideWhenMinimized" },
        styles = {
            {
                flow = "horizontal",
            },

            {
                selectors = { "surges" },
                bgimage = "game-icons/surge.png",
            },
            {
                selectors = { "inactive" },
                bgcolor = "#aaaaaa",
                transitionTime = 0.2,
            },

        },
        width = "100%",
        height = "auto",
        halign = "center",

        data = {
            isAbilityRoll = false,
        },

        prepare = function(element, options)
            element.data.isAbilityRoll = string.find(options.type or "", "ability_power_roll") ~= nil
            element:SetClass("collapsed", not (element.data.isAbilityRoll and m_surgeDamageAllowed))
        end,

        textCalculated = function(element)
            element:SetClass("collapsed", not (element.data.isAbilityRoll and m_surgeDamageAllowed))
        end,

        gui.Panel {
            halign = "left",
            valign = "center",
            width = "auto",
            height = "auto",
            bgcolor = "black",
            bgimage = true,
            hpad = 4,
            vpad = 2,
            tmargin = 2,
            textCalculated = function(element, calculationOptions)
                local surgesAvailable = 0
                if creature ~= nil then
                    surgesAvailable = creature:GetAvailableSurges()
                end

                if rollProperties ~= nil then
                    surgesAvailable = surgesAvailable + rollProperties:try_get("surges", 0)
                end

                if m_multitargets ~= nil and #m_multitargets > 1 then
                    local mainTarget = GetCurrentMultiTarget()
                    for i = 1, #m_multitargets do
                        if i ~= mainTarget and m_multitargets[i].surges ~= nil then
                            surgesAvailable = surgesAvailable - m_multitargets[i].surges
                        end
                    end
                end
                element:SetClass("hidden", surgesAvailable <= 0)
            end,

            gui.Label{
                bold = true,
                valign = "center",
                color = "white",
                text = "Surges:",
                width = "auto",
                height = "auto",
                fontSize = 14,
            },
            CreateSurgeIcon(1),
            CreateSurgeIcon(2),
            CreateSurgeIcon(3),
            CreateSurgeIcon(4),
            CreateSurgeIcon(5),
            CreateSurgeIcon(6),
            CreateSurgeIcon(7),
            CreateSurgeIcon(8),
            CreateSurgeIcon(9),
            CreateSurgeIcon(10),
            CreateSurgeIcon(11),
            CreateSurgeIcon(12),

            --a button to reset surge overrides. Only visible if we have overrides.
            gui.Panel {
                classes = { "icon" },
                bgimage = "panels/hud/anticlockwise-rotation.png",
                halign = "right",
                x = 2,
                width = 12,
                height = 12,
                textCalculated = function(element, calculationOptions)
                    element:SetClass("hidden", calculationOptions == nil)
                end,
                press = function(element)
                    if m_multitargets ~= nil and GetCurrentMultiTarget() <= #m_multitargets then
                        m_multitargets[GetCurrentMultiTarget()].surges = 0
                    end

                    CalculateRollText()
                end,
            },
        },
    }

    --Width for a badge dropdown: as wide as its longest option label (so the box does not
    --resize when the pick changes), roughly 7px per character at font size 11 plus padding and arrow room.
    local function DropdownWidthForOptions(options)
        local longest = 0
        for _,o in ipairs(options) do
            longest = math.max(longest, #tostring(o.text))
        end
        return math.min(240, math.max(72, longest * 7 + 38))
    end

    --Builds the inline dropdown(s) shown inside a modifier badge: a damage-type
    --mapping picker and/or an addTextChoices picker. Returns nil when the modifier
    --has none (or is not checked). Shared by the pre-roll and after-roll badges.
    local function BuildModifierChoiceContent(mod, ischecked)
        --If this modifier maps a damage type to multiple possible
        --destination types, embed a small dropdown in the badge so
        --the user can choose which type this use converts to.
        local mappingContent = nil
        local damageTypeMappings = mod.modifier:try_get("damageTypeMappings")
        if ischecked and damageTypeMappings ~= nil then
            local dropdowns = {}
            local multiSources = 0
            for _,value in pairs(damageTypeMappings) do
                if #CharacterModifier.DamageMappingDestinations(value) > 1 then
                    multiSources = multiSources + 1
                end
            end
            for source,value in sorted_pairs(damageTypeMappings) do
                local dests = CharacterModifier.DamageMappingDestinations(value)
                if #dests > 1 then
                    local destOptions = {}
                    for _,d in ipairs(dests) do
                        destOptions[#destOptions+1] = { id = d, text = d }
                    end

                    --Only label the source type when more than one
                    --source has a choice; the common case is a single
                    --dropdown, which reads fine on its own.
                    if multiSources > 1 then
                        dropdowns[#dropdowns+1] = gui.Label{
                            classes = {"sizeXxs", "fgMuted"},
                            text = source .. ":",
                            width = "auto",
                            height = "auto",
                            valign = "center",
                            rmargin = 2,
                        }
                    end

                    dropdowns[#dropdowns+1] = gui.Dropdown{
                        width = DropdownWidthForOptions(destOptions),
                        height = 14,
                        fontSize = 11,
                        valign = "center",
                        idChosen = mod.modifier:ResolveDamageMappingDestination(source, value),
                        options = destOptions,
                        change = function(element)
                            ---@cast element Dropdown
                            local chosen = element.idChosen
                            local guid = mod.modifier:try_get("guid")
                            local function SetChoice(m)
                                local choices = m:get_or_add("_tmp_damageTypeChoices", {})
                                choices[source] = chosen
                            end

                            SetChoice(mod.modifier)

                            --Multi-target rolls keep a separate copy of the
                            --modifier for each target; propagate the choice to
                            --all copies so one selection covers the whole use.
                            --damageTypeChoicePerTarget keeps each target's pick separate.
                            local perTarget = mod.modifier:try_get("damageTypeChoicePerTarget", false)
                            if m_multitargets ~= nil and guid ~= nil and not perTarget then
                                for _,target in ipairs(m_multitargets) do
                                    for _,entry in ipairs(target.modifiers or {}) do
                                        if entry.modifier ~= nil and entry.modifier ~= mod.modifier and entry.modifier:try_get("guid") == guid then
                                            SetChoice(entry.modifier)
                                        end
                                    end
                                end
                            end

                            resultPanel:FireEventTree('prepare', m_options)
                            CalculateRollText()
                            RecalculateMultiTargets()
                        end,
                    }
                end
            end

            if #dropdowns > 0 then
                mappingContent = gui.Panel{
                    flow = "horizontal",
                    width = "auto",
                    --Span the badge's full height so valign="center" on the
                    --dropdown centers it against the label text.
                    height = "100%",
                    valign = "center",
                    rmargin = 2,
                    --Clicks on the dropdown must not bubble up to the
                    --badge, which would toggle the modifier.
                    swallowPress = true,
                    children = dropdowns,
                }
            end
        end

        --A modifier with addTextChoices gets a dropdown (like damage
        --type mappings) to pick which choice's text is added to the table.
        local addTextChoices = mod.modifier:try_get("addTextChoices")
        if ischecked and mappingContent == nil and addTextChoices ~= nil and #addTextChoices > 1 then
            --addTextChoiceLabels (optional, same order) gives short dropdown labels;
            --the full choice text still goes into the power table.
            local choiceLabels = mod.modifier:try_get("addTextChoiceLabels", {})
            local choiceOptions = {}
            for i,c in ipairs(addTextChoices) do
                choiceOptions[#choiceOptions+1] = { id = c, text = choiceLabels[i] or c }
            end

            mappingContent = gui.Panel{
                flow = "horizontal",
                width = "auto",
                height = "100%",
                valign = "center",
                rmargin = 2,
                --Clicks on the dropdown must not toggle the modifier.
                swallowPress = true,
                gui.Dropdown{
                    width = DropdownWidthForOptions(choiceOptions),
                    height = 14,
                    fontSize = 11,
                    valign = "center",
                    idChosen = CharacterModifier.ResolveAddTextChoice(mod.modifier),
                    options = choiceOptions,
                    change = function(element)
                        ---@cast element Dropdown
                        local chosen = element.idChosen --[[@as string]]
                        local guid = mod.modifier:try_get("guid")
                        mod.modifier:SetAddTextChoice(chosen)

                        --Multi-target rolls keep a copy of the modifier per
                        --target; keep every copy on the same pick.
                        if m_multitargets ~= nil and guid ~= nil then
                            for _,target in ipairs(m_multitargets) do
                                for _,entry in ipairs(target.modifiers or {}) do
                                    if entry.modifier ~= nil and entry.modifier ~= mod.modifier and entry.modifier:try_get("guid") == guid then
                                        entry.modifier:SetAddTextChoice(chosen)
                                    end
                                end
                            end
                        end

                        resultPanel:FireEventTree('prepare', m_options)
                        CalculateRollText()
                        RecalculateMultiTargets()
                    end,
                },
            }
        end
        return mappingContent
    end

    --A modifier badge's hover text. Built when the tooltip opens rather than on
    --every badge rebuild (prepare runs several times per roll), which also keeps
    --it current: the checked state and spoiler reveal are read at hover time.
    local function ModifierTooltipText(mod, ischecked)
        local rawName = mod.modifier.name or ""
        local tooltip = ModifierHoverText(mod, ischecked)
        if PowerRollSpoilers.HasSpoiler(rawName) then
            local spoilerRevealed = PowerRollSpoilers.IsRevealed(PowerRollSpoilers.Key(rawName), PowerRollSpoilers.DefaultRevealed(rawName))
            if dmhub.isDM or spoilerRevealed then
                tooltip = PowerRollSpoilers.Format(tooltip, spoilerRevealed)
            else
                --Show players only the redacted name: passing the full
                --summary through would let its embedded color tags
                --defeat the redaction bar.
                tooltip = PowerRollSpoilers.Format(rawName, false)
            end
        end
        return tooltip
    end

    --Badge rebuild skipping. prepare fires several times per roll (ShowDialog,
    --CalculateRollText, once per target in RecalculateMultiTargets), usually with
    --nothing changed. Each pass records a flat key of everything the badges are
    --built from -- including each mod entry's identity, so the handlers the
    --badges captured always belong to the entries being shown -- and when the
    --key matches the last build and those panels are still alive, the rebuild
    --is skipped.
    local function SameBadgeKey(a, b)
        if a == nil or b == nil or #a ~= #b then
            return false
        end
        for i = 1, #a do
            if a[i] ~= b[i] then
                return false
            end
        end
        return true
    end

    local function BadgePanelsValid(panels)
        if panels == nil then
            return false
        end
        for _, panel in ipairs(panels) do
            if not panel.valid then
                return false
            end
        end
        return true
    end

    --Content dropdowns (damage type mapping, text choices) show choices the key
    --does not track, so a badge that has one always rebuilds.
    local function HasChoiceContent(mod, ischecked)
        if not ischecked then
            return false
        end
        local addTextChoices = mod.modifier:try_get("addTextChoices")
        return mod.modifier:try_get("damageTypeMappings") ~= nil
            or (addTextChoices ~= nil and #addTextChoices > 1)
    end

    --True when only the roller can turn this modifier on: the rules never tick it
    --("Never" or an empty condition in the modifier editor), e.g. Barbed Tail's
    --once per round, a paid spend, or "edge on tests to notice threats".
    local function IsRollerChoiceModifier(mod)
        if mod.rollerDecides == true or (mod.hint ~= nil and mod.hint.optIn == true) then
            return true
        end
        if mod.modifier:try_get("force", false) then
            return false
        end
        local activationCondition = mod.modifier:try_get("activationCondition", false)
        return activationCondition == false or activationCondition == ""
    end

    --The roller's choices, under the rule badges: a divider (when rule badges
    --are shown above), a "Your choice" caption, then the choice badges. The
    --caption is a dark tag so it reads on any dice table.
    local function ChoiceGroup(badges, withDivider)
        local children = {}
        if withDivider then
            children[#children + 1] = gui.Panel {
                classes = { "bgAlt" },
                width = "100%",
                height = 1,
                vmargin = 4,
                bgimage = true,
                opacity = 0.6,
            }
        end
        children[#children + 1] = gui.Label {
            classes = { "fgMuted", "bgAlt" },
            text = UIText.T("rolldialog.badges.your_choice"),
            fontSize = 12,
            bgimage = true,
            cornerRadius = 4,
            width = "auto",
            height = "auto",
            hpad = 6,
            vpad = 1,
            hmargin = 2,
            bmargin = 2,
            halign = "left",
        }
        children[#children + 1] = gui.Panel {
            width = "100%",
            height = "auto",
            flow = "horizontal",
            wrap = true,
            children = badges,
        }
        return gui.Panel {
            width = "100%",
            height = "auto",
            flow = "vertical",
            children = children,
        }
    end

    local m_badgeKey = nil
    local m_badgePanels = nil
    local m_afterBadgeKey = nil
    local m_afterBadgePanels = nil

    local modifiersPanel = gui.Panel {
        classes = { "hideWhenMinimized", "modifiers-panel" },
        width = "100%", --take up no space so the multi-target panel can be centered.
        height = "auto",
        flow = "horizontal",
        wrap = true,
        --Rebuild the badges when the director reveals or hides a spoilered
        --modifier so the redaction updates live on player clients.
        monitorGame = PowerRollSpoilers.DocumentPath(),
        events = {

            refreshGame = function(element)
                if m_options ~= nil and m_options.modifiers ~= nil then
                    element:FireEvent("prepare", m_options)
                end
            end,

            -- Here we get a pass at deciding any modifications to which modifiers are available
            -- that will modify rollProperties (e.g. damage) after edges and banes have been calculated.
            --- @param element Panel
            --- @param rollInfo ChatMessageDiceRollInfoLua
            prepareBeforeRollProperties = function(element, rollInfo, enabledModifiers, rollProperties)
                for modifierIndex, mod in ipairs(m_options.modifiers or {}) do
                    if mod.modifier ~= nil and mod.modifier:try_get("rollRequirement", "none") ~= "none" then
                        local passes = mod.modifier:CheckRollRequirement(rollInfo, enabledModifiers, rollProperties)

                        mod.failsRequirement = not passes

                        -- Uncheck abilities that fail requirements without triggering change events
                        if not passes and mod.override then
                            mod.override = false
                        end
                    else
                        -- Clear failsRequirement for modifiers without requirements
                        mod.failsRequirement = nil
                    end
                end
            end,

            prepare = function(element, options)
                if creature == nil or options.modifiers == nil then
                    modifierChecks = {}
                    modifierDropdowns = {}
                    m_badgeKey = nil
                    m_badgePanels = nil
                    element.children = {}
                    element:SetClass('collapsed-anim', true)
                    return
                end

                element:SetClass('collapsed-anim', false)

                --First pass: decide what each badge shows and record it in the
                --key; the panels themselves are made by the builders, which only
                --run when the key differs from the last build.
                local key = {}
                local builders = {}
                --true for builders whose badge goes in the "Your choice" row.
                local builderIsChoice = {}

                for modifierIndex, mod in ipairs(options.modifiers) do
                    if mod.isAfterRoll then
                        goto continue
                    end
                    if mod.modifier then
                        -- Skip modifiers that fail requirements
                        if mod.failsRequirement then
                            goto continue
                        end

                        mod.context = mod.context or {}
                        local ischecked = false
                        local force = mod.modifier:try_get("force", false)
                        if mod.override ~= nil then
                            ischecked = mod.override
                        elseif force then
                            ischecked = true
                        elseif mod.hint ~= nil then
                            ischecked = mod.hint.result
                        end

                        --Strictly Enforce Rolls: the panel lists what applied to
                        --this roll, so the modifiers the rules did NOT apply are
                        --not offered at all. (The ones that did are still built,
                        --read-only, below.) A rollerDecides chip is the
                        --exception: only the roller can say whether it applies.
                        --So is an opt-in option the roller can afford (hint.optIn, e.g.
                        --To the Uttermost End's extra Ferocity, Barbed Tail's once per
                        --round, or an option of the ability itself like Blood for Blood!):
                        --paying or taking the option is their choice.
                        local rollerChoice = mod.rollerDecides == true
                        if not rollerChoice and mod.hint ~= nil and mod.hint.optIn == true and creature ~= nil then
                            local maxCharges = mod.modifier:MaxAffordableCharges(creature, options.expectedCostOfCurrentCast)
                            rollerChoice = maxCharges == nil or maxCharges >= 1
                        end
                        local strictChip = m_strictRolls and not rollerChoice
                        if strictChip and not ischecked then
                            goto continue
                        end

                        --Badges the rules never tick go in the "Your choice" row.
                        local isChoice = (not strictChip) and IsRollerChoiceModifier(mod)

                        local rawName = mod.modifier.name or ""
                        local spoiler = PowerRollSpoilers.HasSpoiler(rawName)
                        local spoilerRevealed = false
                        if spoiler then
                            spoilerRevealed = PowerRollSpoilers.IsRevealed(PowerRollSpoilers.Key(rawName), PowerRollSpoilers.DefaultRevealed(rawName))
                        end

                        local text = rawName
                        if spoiler then
                            text = PowerRollSpoilers.Format(rawName, spoilerRevealed)
                        end
                        if mod.modFromTarget then
                            text = string.format("Target is %s", text)
                        end

                        local usage = nil
                        local triggeredModifier = mod.modifier:try_get("_tmp_trigger")

                        if triggeredModifier then
                            local token = dmhub.GetTokenById(mod.modifier._tmp_triggerCharid)
                            if token ~= nil then
                                --token.name can be nil (e.g. locally-spawned tokens);
                                --fall back to description rather than showing "(nil)".
                                local tokenName = token.name
                                if tokenName == nil or tokenName == "" then
                                    tokenName = token.description
                                end
                                if tokenName ~= nil and tokenName ~= "" then
                                    text = string.format("%s (%s)", text, tokenName)
                                end
                            end
                        else
                            --resource usage gets an availability description:
                            --in a pill on a choice badge, in brackets otherwise.
                            local availability = mod.modifier:DescribeResourceAvailability(creature,
                                mod.context.charges or 1, options.expectedCostOfCurrentCast)
                            if availability and isChoice then
                                usage = availability
                            elseif availability then
                                text = string.format("%s (%s)", text, availability)
                            end
                        end

                        local multicost = mod.modifier:try_get("resourceCostType", "none") == "multicost" and ischecked
                        if multicost then
                            mod.context.charges = mod.context.charges or 1
                        end

                        key[#key + 1] = mod
                        key[#key + 1] = ischecked
                        key[#key + 1] = force
                        key[#key + 1] = strictChip
                        key[#key + 1] = spoilerRevealed
                        key[#key + 1] = text
                        key[#key + 1] = isChoice
                        key[#key + 1] = usage or false
                        key[#key + 1] = multicost and mod.context.charges or false
                        if HasChoiceContent(mod, ischecked) then
                            key[#key + 1] = {} --never equal: always rebuild
                        end

                        builderIsChoice[#builders + 1] = isChoice
                        builders[#builders + 1] = function(children)
                            local spoilerEye = nil
                            if spoiler and dmhub.isDM then
                                local ownerCreature = cond(mod.modFromTarget, targetCreature, creature)
                                local tokenid = nil
                                if ownerCreature ~= nil then
                                    tokenid = dmhub.LookupTokenId(ownerCreature)
                                end
                                spoilerEye = PowerRollSpoilers.CreateEyeButton{
                                    key = PowerRollSpoilers.Key(rawName),
                                    name = rawName,
                                    description = mod.modifier:try_get("description", ""),
                                    tokenid = tokenid,
                                    defaultRevealed = PowerRollSpoilers.DefaultRevealed(rawName),
                                }
                            end

                            local classes = nil

                            if force then
                                classes = { "collapsed-anim" }
                            end

                            local mappingContent = BuildModifierChoiceContent(mod, ischecked)

                            local check = ModifierPanel{
                                classes = classes,
                                text = text,
                                value = ischecked,
                                readOnly = strictChip,
                                choice = isChoice,
                                usage = usage,
                                hmargin = 2,
                                mod = mod,
                                eye = spoilerEye,
                                content = mappingContent,
                                data = {
                                    mod = mod,
                                    modifierIndex = modifierIndex,
                                },
                                change = function(element)
                                    mod.override = element.value

                                    -- A named group is a single choice, not a set of
                                    -- independent checkboxes. Enabling one member clears
                                    -- every peer on the same side of the roll (pre-roll
                                    -- here, e.g. Mariam XXI's bomb options) before the
                                    -- roll is recalculated.
                                    local group = mod.modifier:try_get("afterRollExclusiveGroup", "")
                                    if element.value and group ~= "" then
                                        for _, peer in ipairs(m_options.modifiers or {}) do
                                            if peer ~= mod and (not peer.isAfterRoll) == (not mod.isAfterRoll) and peer.modifier ~= nil
                                                    and peer.modifier:try_get("afterRollExclusiveGroup", "") == group then
                                                peer.override = false
                                            end
                                        end
                                    end

                                    --options that tick with this one follow it on and off.
                                    local name = mod.modifier:try_get("name", "")
                                    if name ~= "" then
                                        for _, peer in ipairs(m_options.modifiers or {}) do
                                            if peer ~= mod and peer.modifier ~= nil
                                                    and peer.modifier:try_get("ticksWith", "") == name then
                                                peer.override = element.value
                                            end
                                        end
                                    end

                                    --Multi-target rolls keep a copy of each option per target.
                                    --An option flagged applyToAllTargets is one choice for the
                                    --whole roll (e.g. Mariam XXI's bomb), so copy this row's
                                    --on/off state for every flagged option to the other targets.
                                    if m_multitargets ~= nil and #m_multitargets > 1 then
                                        local function Same(a, b)
                                            if a == b then return true end
                                            local guid = a:try_get("guid")
                                            return guid ~= nil and guid == b:try_get("guid")
                                        end
                                        for _, entry in ipairs(m_options.modifiers or {}) do
                                            if entry.modifier ~= nil and entry.modifier:try_get("applyToAllTargets", false) then
                                                for _, target in ipairs(m_multitargets) do
                                                    for _, other in ipairs(target.modifiers or {}) do
                                                        if other ~= entry and other.modifier ~= nil and Same(entry.modifier, other.modifier) then
                                                            other.override = entry.override
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end

                                    resultPanel:FireEventTree('prepare', m_options)
                                    CalculateRollText()
                                    RecalculateMultiTargets()
                                end,
                                linger = function(element)
                                    gui.Tooltip {
                                        text = ModifierTooltipText(mod, element.value == true),
                                        maxWidth = 600,
                                    } (element)
                                end,
                            }

                            children[#children + 1] = check
                            modifierChecks[#modifierChecks + 1] = check

                            if multicost then
                                local panel = gui.Panel {
                                    flow = "horizontal",
                                    width = 160,
                                    height = 18,
                                    gui.Label {
                                        text = "Charges:",
                                        fontSize = 16,
                                        width = 70,
                                        height = "auto",
                                        valign = "center",
                                    },
                                    gui.Input {
                                        text = tostring(mod.context.charges),
                                        characterLimit = 2,
                                        width = 24,
                                        height = 14,
                                        fontSize = 14,
                                        selectAllOnFocus = true,
                                        change = function(element)
                                            local num = tonumber(element.text)
                                            if num == nil then
                                                element.text = tostring(mod.context.charges)
                                                return
                                            end

                                            --At least 1, and no more than the roller can pay for.
                                            num = math.max(1, math.floor(num))
                                            local maxCharges = nil
                                            if creature ~= nil then
                                                maxCharges = mod.modifier:MaxAffordableCharges(creature, options.expectedCostOfCurrentCast)
                                            end
                                            if maxCharges ~= nil and maxCharges >= 1 then
                                                num = math.min(num, maxCharges)
                                            end
                                            element.text = tostring(num)

                                            mod.context.charges = num

                                            resultPanel:FireEventTree('prepare', m_options)
                                            CalculateRollText()
                                            RecalculateMultiTargets()
                                        end,
                                    }
                                }

                                children[#children + 1] = panel
                            end
                        end
                    elseif mod.check then
                        --this is a checkbox that is passed in that we will pass the results of straight out.
                        key[#key + 1] = mod
                        key[#key + 1] = mod.value
                        key[#key + 1] = mod.text

                        builders[#builders + 1] = function(children)
                            local check = gui.Check {
                                text = mod.text,
                                value = mod.value,
                                data = {
                                    mod = mod,
                                },
                                events = {
                                    change = function(element)
                                        element.data.mod.change(element.value)
                                    end,
                                    linger = function(element)
                                        if mod.tooltip ~= nil then
                                            gui.Tooltip {
                                                text = element.data.mod.tooltip,
                                                maxWidth = 600,
                                            } (element)
                                        end
                                    end,
                                },
                            }

                            children[#children + 1] = check
                        end
                    elseif mod.modifierOptions then
                        key[#key + 1] = mod
                        key[#key + 1] = mod.hint.result
                        key[#key + 1] = mod.modifierOptions
                        key[#key + 1] = mod.text
                        key[#key + 1] = mod.tooltip

                        builders[#builders + 1] = function(children)
                            local dropdown = gui.Dropdown {
                                width = 300,
                                height = 26,
                                valign = "center",
                                fontSize = 18,
                                idChosen = mod.hint.result,
                                options = mod.modifierOptions,
                                data = {
                                    mod = mod,
                                },
                                change = function(element)
                                    CalculateRollText()
                                end,
                            }

                            local panel = gui.Panel {
                                flow = "horizontal",
                                height = 36,
                                width = "80%",
                                gui.Label {
                                    text = mod.text .. ":",
                                    classes = "explanation",
                                    halign = "left",
                                    valign = "center",
                                    width = 120,
                                },
                                linger = gui.Tooltip {
                                    text = mod.tooltip,
                                    maxWidth = 600,
                                },
                                dropdown,
                            }

                            modifierDropdowns[#modifierDropdowns + 1] = dropdown
                            children[#children + 1] = panel
                        end
                    end

                    ::continue::
                end

                if SameBadgeKey(key, m_badgeKey) and BadgePanelsValid(m_badgePanels) then
                    return
                end

                modifierChecks = {}
                modifierDropdowns = {}
                local rulesChildren = {}
                local choiceChildren = {}
                for i, build in ipairs(builders) do
                    if builderIsChoice[i] then
                        build(choiceChildren)
                    else
                        build(rulesChildren)
                    end
                end

                --The rule badges flow as before; the roller's choices, if any,
                --follow on their own lines under a caption.
                local children = rulesChildren
                if #choiceChildren > 0 then
                    children[#children + 1] = ChoiceGroup(choiceChildren, #rulesChildren > 0)
                end

                m_badgeKey = key
                m_badgePanels = children
                element.children = children
            end,
        },
    }

    local afterRollModifiersPanel = gui.Panel {
        classes = { "hideWhenMinimized", "modifiers-panel" },
        width = "100%",
        height = "auto",
        flow = "horizontal",
        wrap = true,
        bmargin = 6,
        --Rebuild the badges when the director reveals or hides a spoilered
        --modifier so the redaction updates live on player clients.
        monitorGame = PowerRollSpoilers.DocumentPath(),
        events = {
            refreshGame = function(element)
                if m_options ~= nil and m_options.modifiers ~= nil then
                    element:FireEvent("prepare", m_options)
                end
            end,

            prepare = function(element, options)
                if creature == nil or options.modifiers == nil then
                    m_afterBadgeKey = nil
                    m_afterBadgePanels = nil
                    element.children = {}
                    element:SetClass('collapsed-anim', true)
                    return
                end

                --Same two passes as the pre-roll badges: key first, panels only
                --when the key changed (see SameBadgeKey).
                local key = {}
                local builders = {}

                for modifierIndex, mod in ipairs(options.modifiers) do
                    if not mod.isAfterRoll then
                        goto continue
                    end
                    if mod.modifier then
                        if mod.failsRequirement then
                            goto continue
                        end

                        mod.context = mod.context or {}
                        local ischecked = false
                        local force = mod.modifier:try_get("force", false)
                        if mod.override ~= nil then
                            ischecked = mod.override
                        elseif force then
                            ischecked = true
                        elseif mod.hint ~= nil then
                            ischecked = mod.hint.result
                        end

                        local rawName = mod.modifier.name or ""
                        local spoiler = PowerRollSpoilers.HasSpoiler(rawName)
                        local spoilerRevealed = false
                        if spoiler then
                            spoilerRevealed = PowerRollSpoilers.IsRevealed(PowerRollSpoilers.Key(rawName), PowerRollSpoilers.DefaultRevealed(rawName))
                        end

                        local text = rawName
                        if spoiler then
                            text = PowerRollSpoilers.Format(rawName, spoilerRevealed)
                        end
                        if mod.modFromTarget then
                            text = string.format("Target is %s", text)
                        end

                        local triggeredModifier = mod.modifier:try_get("_tmp_trigger")

                        if triggeredModifier then
                            local token = dmhub.GetTokenById(mod.modifier._tmp_triggerCharid)
                            if token ~= nil then
                                --token.name can be nil (e.g. locally-spawned tokens);
                                --fall back to description rather than showing "(nil)".
                                local tokenName = token.name
                                if tokenName == nil or tokenName == "" then
                                    tokenName = token.description
                                end
                                if tokenName ~= nil and tokenName ~= "" then
                                    text = string.format("%s (%s)", text, tokenName)
                                end
                            end
                        else
                            local availability = mod.modifier:DescribeResourceAvailability(creature,
                                mod.context.charges or 1, options.expectedCostOfCurrentCast)
                            if availability then
                                text = string.format("%s (%s)", text, availability)
                            end
                        end

                        key[#key + 1] = mod
                        key[#key + 1] = ischecked
                        key[#key + 1] = force
                        key[#key + 1] = spoilerRevealed
                        key[#key + 1] = text
                        if HasChoiceContent(mod, ischecked) then
                            key[#key + 1] = {} --never equal: always rebuild
                        end

                        builders[#builders + 1] = function(children)
                            local spoilerEye = nil
                            if spoiler and dmhub.isDM then
                                local ownerCreature = cond(mod.modFromTarget, targetCreature, creature)
                                local tokenid = nil
                                if ownerCreature ~= nil then
                                    tokenid = dmhub.LookupTokenId(ownerCreature)
                                end
                                spoilerEye = PowerRollSpoilers.CreateEyeButton{
                                    key = PowerRollSpoilers.Key(rawName),
                                    name = rawName,
                                    description = mod.modifier:try_get("description", ""),
                                    tokenid = tokenid,
                                    defaultRevealed = PowerRollSpoilers.DefaultRevealed(rawName),
                                }
                            end

                            local classes = nil

                            if force then
                                classes = { "collapsed-anim" }
                            end

                            local check = ModifierPanel{
                                classes = classes,
                                text = text,
                                value = ischecked,
                                hmargin = 2,
                                mod = mod,
                                eye = spoilerEye,
                                content = BuildModifierChoiceContent(mod, ischecked),
                                data = {
                                    mod = mod,
                                    modifierIndex = modifierIndex,
                                },
                                change = function(element)
                                    mod.override = element.value

                                    -- A named after-roll group is a single choice: enabling
                                    -- one member clears every peer.
                                    local group = mod.modifier:try_get("afterRollExclusiveGroup", "")
                                    if element.value and group ~= "" then
                                        for _, peer in ipairs(m_options.modifiers or {}) do
                                            if peer ~= mod and peer.isAfterRoll and peer.modifier ~= nil
                                                    and peer.modifier:try_get("afterRollExclusiveGroup", "") == group then
                                                peer.override = false
                                            end
                                        end
                                    end

                                    resultPanel:FireEventTree('prepare', m_options)
                                    CalculateRollText()
                                    RecalculateMultiTargets()
                                end,
                                linger = function(element)
                                    gui.Tooltip {
                                        text = ModifierTooltipText(mod, element.value == true),
                                        maxWidth = 600,
                                    } (element)
                                end,
                            }

                            children[#children + 1] = check
                        end
                    end

                    ::continue::
                end

                if #builders > 0 then
                    element:SetClass('collapsed-anim', false)
                else
                    element:SetClass('collapsed-anim', true)
                end

                if SameBadgeKey(key, m_afterBadgeKey) and BadgePanelsValid(m_afterBadgePanels) then
                    return
                end

                local children = {}
                for _, build in ipairs(builders) do
                    build(children)
                end
                m_afterBadgeKey = key
                m_afterBadgePanels = children
                element.children = children
            end,
        },
    }

    --The dialog's dice cage panel (assigned in its create handler below); lets
    --CancelRollDialog clear only THIS dialog's preview dice/armed roll.
    local m_diceCagePanel = nil

    --The landed dice shown in the cage once a roll settles (RollDiceFaces).
    --The cage's children list is replaced wholesale each time: a panel's
    --children only lay out reliably when the parent's list is reassigned.
    local m_diceFacesKey = nil
    local DiceFacesPlaceholder = function()
        return gui.Panel{ floating = true, width = 1, height = 1, interactable = false }
    end
    local ClearDiceFaces = function()
        m_diceFacesKey = nil
        if m_diceCagePanel ~= nil and m_diceCagePanel.valid then
            m_diceCagePanel.children = { DiceFacesPlaceholder() }
        end
    end
    local ShowDiceFaces = function(rollInfo)
        if m_diceCagePanel == nil or not m_diceCagePanel.valid then
            return
        end
        local dice = RollDiceFaces.Collect(rollInfo)
        --pending and complete both report the same landed dice; only a
        --changed set rebuilds, so the pop-in plays once per throw.
        local key = json(dice)
        if key == m_diceFacesKey then
            return
        end
        m_diceFacesKey = key
        local row = RollDiceFaces.Panel(dice, RollDiceFaces.Style(rollInfo), {
            floating = true,
            height = "100%",
        })
        m_diceCagePanel.children = { row or DiceFacesPlaceholder() }
    end

    local CancelRollDialog = function()
        local phoneRolls = rawget(_G, "PhoneRolls")
        if phoneRolls ~= nil then
            phoneRolls.Close(resultPanel.data.rollid, "cancelled")
        end
        --Tell intercepting mods (physical dice etc.) the roll was cancelled
        --so they can abandon any pending external roll request.
        if RollDialog.OnRollCancelled then
            RollDialog.OnRollCancelled()
        end
        RemoveTargetHints()
        if cancelRoll ~= nil then
            NotifyRollAllPrompts()
            cancelRoll()
        end
        resultPanel:SetClass('hidden', true)
        chat.PreviewChat('')
        --chat.PreviewChat('') above is meant to clear the unsubmitted preview dice,
        --but while this dialog still owns DiceHarness.dicePreviewPanel the empty-text
        --path in ChatPanel.ValueChanged is guarded to NOT ClearPreview (so plain chat
        --typing can't wipe the dialog's dice). That guard can't tell the dialog's own
        --clear from chat typing: both arrive as a byte-identical PreviewChat(''). So on
        --cancel the preview dice are left orphaned: they lose their panel at teardown,
        --drift to the center of the screen stacked on top of each other, and pin
        --__previewdice=true so the action bar stays locked in preview-dice mode. Clear
        --them explicitly -- but SCOPED to this dialog's own cage: the old global
        --dmhub.CancelCurrentRoll() destroyed EVERY preview die and armed roll,
        --including the Dice dock panel's tile dice, which never reseed (their roll's
        --complete/cancel callbacks never fire) and so vanished until a full rebuild.
        --pcall + fallback so an older binary without the scoped method still clears.
        local cleared = false
        if m_diceCagePanel ~= nil and m_diceCagePanel.valid then
            cleared = pcall(function() m_diceCagePanel:CancelDicePreviewRoll() end)
        end
        if not cleared then
            dmhub.CancelCurrentRoll()
        end
        SetRollDiceOverride(nil)
        OnHide()
        RelinquishPanel()
        --The scoped clear above misses dice stranded on another cage (MYWPRZ28).
        RollDialog.ClearStrandedPreviewDice()
    end

    if g_settingTriggerDelay:Get() > 0.1 then
        m_triggerProgressDice = gui.ProgressDice{
            data = {
                startTime = 0,
                bonusTime = 0,
                lastThinkTime = 0,
            },
            classes = {"shownWhenPending", "collapsed"},
            width = 64,
            height = 64,
            halign = "center",
            valign = "center",
            brightness = 1,
            styles = {
                {
                    selectors = {"hover"},
                    brightness = 1.3,
                },
            },
            hover = gui.Tooltip("Allow time for triggers to be used.\nHold to advance faster."),
            pending = function(element)
                if triggersTab:HasClass("hasTriggers") then
                    element:SetClass("collapsed", false)
                    rollAgainButton:SetClass("collapsed", true)
                    proceedAfterRollButton:SetClass("collapsed", true)
                    element.thinkTime = 0.01
                    element.data.startTime = dmhub.Time()
                    element.data.bonusTime = 0
                    element.data.lastThinkTime = dmhub.Time()
                end
            end,

            think = function(element)
                if not triggersTab:HasClass("hasTriggers") then
                    element.thinkTime = nil
                    element:SetClass("collapsed", true)
                    rollAgainButton:SetClass("collapsed", false)
                    proceedAfterRollButton:SetClass("collapsed", false)
                    --a phone's card learns its buttons are live.
                    BroadcastDialogState()
                    return
                end

                local now = dmhub.Time()
                local dt = now - element.data.lastThinkTime
                element.data.lastThinkTime = now

                -- Advance 8x faster while the user holds the mouse button on the timer
                if element:HasClass("hover") and element:GetMouseButton(0) then
                    element.data.bonusTime = element.data.bonusTime + dt * 7
                end

                local elapsed = (now - element.data.startTime) + element.data.bonusTime
                local t = elapsed / g_settingTriggerDelay:Get()
                element:FireEventTree("progress", t)
                if t >= 1 then
                    rollAgainButton:SetClass("collapsed", false)
                    proceedAfterRollButton:SetClass("collapsed", false)
                    element:SetClass("collapsed", true)
                    element.thinkTime = nil
                    BroadcastDialogState()
                end
            end,
        }
    end

    --The mechanics of re-rolling, with no gating at all. Split out from the
    --button's press so the callers that must NOT be gated can reach it: a
    --forceReroll modifier (RecalculateMultiTargets) and the Intel option, which
    --has already paid its own cost. discretionary is true only when a person
    --chose to re-roll, and is what counts against a rule's maxRerolls.
    local function PerformReroll(discretionary)
        print("REROLL:: DOING REROLL...", m_activeRoll)
        if m_activeRoll == nil then
            return
        end

        if discretionary ~= false then
            m_rerollsUsed = m_rerollsUsed + 1
            if rollAgainButton ~= nil then
                rollAgainButton:FireEvent("refreshRerollRule")
            end
        end

        local function doRerollAmend(rollFormula, extraFields)
            if m_activeRoll == nil then return end
            local guid = dmhub.GenerateGuid()
            local amendArgs = {
                guid = guid,
                roll = tostring(rollFormula),
                amendmentRerolls = true,
                description = m_activeRollArgs.description .. " -- Re-rolled!",
                amendable = m_activeRollArgs.amendable,
                tokenid = m_activeRollArgs.tokenid,
                silent = m_activeRollArgs.silent,
                instant = m_activeRollArgs.instant,
                creature = m_activeRollArgs.creature,
                properties = m_activeRollArgs.properties,
                begin = function(rollInfo)
                    m_rollInfo = rollInfo
                    m_rerolling = true
                    m_acceptBound = false
                    ClearDiceFaces()
                    resultPanel:FireEventTree("beginRoll", rollInfo, guid)

                    -- Tell remote viewers the dice are rolling again so
                    -- they rebuild their read-only view in the rolling
                    -- state and replay the animation.
                    BroadcastDialogState()
                end,
                -- Reuse the original roll's completion handler so the
                -- amended roll re-fires it with the REROLLED rollInfo:
                -- it updates m_rollInfo/the total label and, critically,
                -- rebinds Accept Result to commit the reroll's result
                -- instead of the original roll's captured one.
                complete = m_activeRollArgs.complete,
            }
            --extraFields lets an intercepting mod (RollDialog.OnReroll)
            --supply additional roll fields -- e.g. forcedDice/instant/
            --silent when physical dice drive the reroll.
            for k, v in pairs(extraFields or {}) do
                amendArgs[k] = v
            end
            m_activeRoll = m_activeRoll:Amend(amendArgs)
        end

        --A re-roll the phone asked for lands on the faces it rolled.
        if m_phoneRerollDice ~= nil then
            local forcedDice = m_phoneRerollDice
            m_phoneRerollDice = nil
            doRerollAmend(m_activeRollArgs.originalRoll or m_activeRollArgs.roll, { forcedDice = forcedDice })
            return
        end

        -- Hook for external mods to intercept re-rolls
        if RollDialog.OnReroll then
            local rerollResult = RollDialog.OnReroll({
                rollArgs = m_activeRollArgs,
                originalRoll = m_activeRollArgs.originalRoll or m_activeRollArgs.roll,
                activeRoll = m_activeRoll,
                setActiveRoll = function(roll) m_activeRoll = roll end,
                amendWithResult = doRerollAmend,
            })
            if rerollResult == "intercept" then return end
        end

        doRerollAmend(m_activeRollArgs.originalRoll or m_activeRollArgs.roll)
    end

    --The `state` handed to a re-roll rule's callbacks (see "Re-roll rules" in
    --DSRollDialog.lua). total/finished describe the roll on screen, so a rule
    --can depend on the result (e.g. only offer itself on a failed save).
    local function RerollRuleStateArgs()
        return {
            options = m_options,
            creature = creature,
            rerollsUsed = m_rerollsUsed,
            total = tonumber(m_rollTotalLabel ~= nil and m_rollTotalLabel.text or nil),
            finished = resultPanel ~= nil and resultPanel.valid and resultPanel:HasClass("finishedRolling"),
            rollInfo = m_rollInfo,
            accept = function()
                proceedAfterRollButton:FireEvent("press")
            end,
        }
    end

    --The rule that owns the button right now: a rule whose Applies(state) says
    --no steps aside, and the button is the plain free Re-roll meanwhile.
    local function ActiveRerollRule(state)
        local rule = m_rerollRule
        if rule ~= nil and rule.Applies ~= nil and not rule.Applies(state) then
            return nil
        end
        return rule
    end

    --The cost glyph a rule can put on the Re-roll button (a Hero Token, say).
    --Built once and re-pointed per roll; collapsed for the plain free Re-roll.
    --Deliberately NOT the theme's buttonIcon class: that is for icon-ONLY
    --buttons (it stretches the glyph to fill the button and tints it to @fg,
    --which would flatten a coloured icon like the Hero Token to a silhouette).
    --White = draw the image in its own colours; a rule wanting a monochrome
    --glyph tinted to taste can say so with iconColor.
    local rerollIcon = gui.Panel {
        classes = { "collapsed" },
        bgimage = "panels/square.png",
        bgcolor = "white",
        width = 18,
        height = 18,
        halign = "left",
        valign = "center",
        lmargin = 8,
    }

    rollAgainButton = gui.PrettyButton {
        text = "Re-roll",
        classes = { "shownWhenPending", "button", "hideWhenAI" },
        width = 140,
        height = 30,
        fontSize = 20,
        --flow none so the glyph sits where its own halign/valign put it
        --(hard left, vertically centred) instead of displacing the caption.
        flow = "none",
        styles = {
            {
                priority = 20,
                halign = "left",
            },
            {
                priority = 20,
                selectors = { "minimized" },
                halign = "center",
            },
        },

        rerollIcon,

        data = {
            --Set by refreshRerollRule; nil for the plain Re-roll, which needs
            --no explaining.
            rerollTooltip = nil,
        },

        linger = function(element)
            local text = element.data.rerollTooltip
            if text ~= nil and text ~= "" then
                gui.Tooltip(text)(element)
            end
        end,

        --Re-dress the button for the rule in force: caption, cost glyph, and
        --whether it can be pressed at all. Fired by ShowDialog, after every
        --re-roll, and on a slow think while a rule is active (the cost may be
        --spent elsewhere -- another player's Hero Token -- while this sits
        --open).
        refreshRerollRule = function(element)
            local state = RerollRuleStateArgs()
            local rule = ActiveRerollRule(state)

            element.text = (rule ~= nil and rule.text) or "Re-roll"
            element.selfStyle.fontSize = (rule ~= nil and rule.fontSize) or 20

            local icon = rule ~= nil and rule.icon or nil
            rerollIcon:SetClass("collapsed", icon == nil)
            if icon ~= nil and rule ~= nil then
                rerollIcon.bgimage = icon
                rerollIcon.selfStyle.bgcolor = rule.iconColor or "white"
            end

            --Pad the caption clear of the glyph. A button's lpad becomes its
            --caption's margin; the glyph child is not moved by it.
            element.selfStyle.lpad = cond(icon ~= nil, 28, nil)

            local enabled, tooltip = true, nil
            if rule ~= nil then
                enabled, tooltip = RollDialog.RerollRuleState(rule, state)
            end

            element:SetClass("disabled", not enabled)
            element.data.rerollTooltip = tooltip

            --the ghost Re-roll on other players' cards follows this one.
            local ghost = {
                text = (rule ~= nil and rule.text) or "Re-roll",
                icon = icon,
                iconColor = rule ~= nil and rule.iconColor or nil,
                enabled = enabled,
                visible = (not m_strictRolls) or rule ~= nil,
            }
            ghost.key = table.concat({ tostring(ghost.text), tostring(ghost.icon), tostring(ghost.enabled), tostring(ghost.visible) }, "|")
            if m_rerollGhost == nil or m_rerollGhost.key ~= ghost.key then
                m_rerollGhost = ghost
                if m_options ~= nil and m_options.pingButtons and resultPanel ~= nil and resultPanel.valid
                    and resultPanel:HasClass("finishedRolling") then
                    BroadcastDialogState()
                end
            end

            --Strictly Enforce Rolls hides the free Re-roll outright (see the
            --block below). A rule-gated re-roll is a sanctioned game action
            --that costs something, so it survives: un-collapse it and hand
            --Accept Result its half of the bar back. Only touched in strict
            --mode, where the construction-time block already wrote both.
            --A stacked roll on an older engine has no Re-roll at all: it completes
            --when its dice land, and a completed roll can no longer be amended.
            local stackedWithoutAmend = StackedWithoutAmend()
            if m_strictRolls or stackedWithoutAmend then
                local hidden = (rule == nil) or stackedWithoutAmend
                element.selfStyle.collapsed = cond(hidden, 1, 0)
                proceedAfterRollButton.selfStyle.width = cond(hidden, "100%", 140)
                proceedAfterRollButton.selfStyle.halign = cond(hidden, "center", "right")
            end

            --Keyed off the roll's rule, not the active one: a rule that has
            --stepped aside must keep polling so it can take the button back.
            element.thinkTime = cond(m_rerollRule ~= nil, 1, nil)
        end,

        think = function(element)
            element:FireEvent("refreshRerollRule")
        end,

        press = function(element)
            local state = RerollRuleStateArgs()
            local rule = ActiveRerollRule(state)
            if rule ~= nil then
                --Re-check rather than trust the last refresh: the button is
                --still pressable while greyed out, and the cost may have been
                --spent elsewhere since.
                if not RollDialog.RerollRuleState(rule, state) then
                    element:FireEvent("refreshRerollRule")
                    return
                end

                if rule.Pay ~= nil and rule.Pay(state) == false then
                    element:FireEvent("refreshRerollRule")
                    return
                end

                --A rule that buys something other than a re-roll (a Hero
                --Token's "Succeed Instead" on a save) does it here instead.
                if rule.Perform ~= nil then
                    rule.Perform(state)
                    return
                end
            end

            PerformReroll(true)
        end,
    }

    proceedAfterRollButton = gui.PrettyButton {
        text = g_acceptResultText,
        classes = { "shownWhenPending", "hideWhenAI" },
        width = 140,
        height = 30,
        fontSize = 20,

        events = {},

    }

    if m_strictRolls then
        --Strictly Enforce Rolls: the result stands, so there is no Re-roll.
        --This is the starting state; refreshRerollRule above lifts it again for
        --a roll that carries a re-roll rule, since paying for a re-roll is not
        --the at-will re-rolling this setting exists to stop.
        --selfStyle rather than the "collapsed" CLASS, because the trigger
        --countdown's reveal below clears that class to show the button
        --(`rollAgainButton:SetClass("collapsed", false)`) and would undo it;
        --a selfStyle collapse survives that. Programmatic presses still reach
        --it (a collapsed panel still receives events), which is what keeps the
        --Intel re-roll option working.
        rollAgainButton.selfStyle.collapsed = 1

        --With Re-roll gone, Accept Result takes the whole bar instead of
        --sitting in the right half of it. Inline geometry beats the
        --buttonPanel's {button} halign rule -- same trick as rollDiceButton.
        proceedAfterRollButton.selfStyle.width = "100%"
        proceedAfterRollButton.selfStyle.halign = "center"
    end

    rollDiceButton = gui.PrettyButton {
        text = 'Roll Dice',
        --Full-width primary action spanning the bottom of the dialog. Cancel is
        --no longer a sibling here; it now lives as a close (X) button pinned to
        --the top-right of the ability card (see MCDMActivatedAbility header).
        --Inline halign overrides the buttonPanel's `button` selector (halign
        --right), which otherwise pushes the frame's width slack to the left and
        --makes the button look off-center.
        classes = { "collapsedWhenRolling", "button", "hideWhenAI" },
        width = "100%",
        height = 50,
        halign = "center",
        fontSize = 22,
        events = {
            press = function(element)
                if m_costGate.blocked then
                    resultPanel.data.Cancel()
                    return
                end
                --Ask the engine whether there are dice to throw: a fixed (forced) roll
                --with edges reads e.g. "13 2 edges", whose "d" used to send it down the
                --dice path with no dice, hanging the card at Roll Dice.
                if not dmhub.IsRollDeterministic(rollInput.text) then
                    --The most recently registered cage receives the preview dice, so a
                    --card created (or destroyed) after this one can take them away and
                    --the click then throws nothing. Re-claim them for this card first,
                    --and throw a moment later so the dice have landed in the cage.
                    if m_diceCagePanel ~= nil and m_diceCagePanel.valid then
                        local cage = m_diceCagePanel
                        pcall(function() cage:SetAsDicePreviewPanel(true) end)
                        dmhub.Schedule(0.05, function()
                            if (not mod.unloaded) and cage.valid then
                                dice.Click()
                            end
                        end)
                    else
                        dice.Click()
                    end
                else
                    resultPanel:FireEvent('submit')
                end
            end,
            enter = function(element)
                print("RollDialog:: ENTER")
                element:FireEvent("press")
            end,
        }
    }

    --Puts the held-roll state on screen: Cancel and the explanation while blocked,
    --the normal Roll Dice (or the existing roll-disabled message) once it isn't.
    m_costGate.Show = function()
        if m_costGate.blocked then
            m_costGate.shown = true
            rollDiceButton.text = "Cancel"
            rollDiceButton:SetClass("hidden", false)
            rollDisabledLabel.text = m_options.requireCostDiscount or m_options.requireCostDiscountAfterRoll
            rollDisabledLabel:SetClass("collapsed-anim", false)
        elseif m_costGate.warning then
            --Not bound by strict resources, or a trigger may still give the discount after the
            --throw: Roll Dice stays, and the explanation shows as a warning. A roll-disabled
            --message, if any, takes the label instead.
            m_costGate.shown = true
            rollDiceButton.text = "Roll Dice"
            rollDiceButton:SetClass("hidden", m_costGate.lastDisallowed ~= nil)
            rollDisabledLabel.text = m_costGate.lastDisallowed or m_options.costDiscountWarning or m_options.requireCostDiscountAfterRoll
            rollDisabledLabel:SetClass("collapsed-anim", false)
        elseif m_costGate.shown then
            m_costGate.shown = false
            rollDiceButton.text = "Roll Dice"
            rollDiceButton:SetClass("hidden", m_costGate.lastDisallowed ~= nil)
            rollDisabledLabel:SetClass("collapsed-anim", m_costGate.lastDisallowed == nil)
            if m_costGate.lastDisallowed ~= nil then
                rollDisabledLabel.text = m_costGate.lastDisallowed
            end
        end

        --The dice are thrown but the roll still lacks the discount: Accept Result reads
        --Cancel (its press cancels the cast unpaid) until a trigger gives it.
        local wasHeld = m_costGate.acceptShown
        if m_costGate.acceptHeld then
            m_costGate.acceptShown = true
            proceedAfterRollButton.text = "Cancel"
            rollDisabledLabel.text = m_options.requireCostDiscountAfterRoll
            rollDisabledLabel:SetClass("collapsed-anim", false)
        elseif m_costGate.acceptShown then
            m_costGate.acceptShown = false
            proceedAfterRollButton.text = g_acceptResultText
            rollDisabledLabel:SetClass("collapsed-anim", true)
        end
        --A phone player's Accept is off while the roll is held: tell the phone when that changes.
        if wasHeld ~= m_costGate.acceptShown then
            BroadcastDialogState()
        end
    end

    --True once some target's "modifiers used" list (the lists the cast pays from)
    --holds one of the discounts this cast is waiting for.
    m_costGate.DiscountUsed = function()
        local wanted = {}
        for _, guid in ipairs(m_options.requireCostDiscountGuids or {}) do
            wanted[guid] = true
        end
        for _, target in ipairs(m_multitargets or {}) do
            for _, usedModifier in ipairs(target.modifiersUsed or {}) do
                if wanted[usedModifier:try_get("guid", "")] then
                    return true
                end
            end
        end
        return false
    end

    --Decides whether the roll is held (or warned about), so it goes ahead freely exactly
    --when the discount will be charged. Once the dice are thrown only the held Accept
    --(requireCostDiscountAfterRoll) can still apply.
    m_costGate.Recompute = function()
        local rolled = resultPanel:HasClass("rolling") or resultPanel:HasClass("finishedRolling")
        local discountMissing = m_options ~= nil and not m_costGate.DiscountUsed()
        local waiting = discountMissing and not rolled
        local afterRoll = m_options ~= nil and m_options.requireCostDiscountAfterRoll ~= nil
        --A roll that accepts itself the moment it lands leaves no time for a trigger's edge,
        --so it is held before the throw.
        local acceptsItself = afterRoll and RollAcceptsItself()
        --Two banes rule out an edge however many edges the roll has (a double edge is the
        --most it can have). With too many banes on every target, a trigger's edge can't
        --give the discount, so there is no point throwing the dice: hold the roll now.
        local maxBanes = afterRoll and m_options.requireCostDiscountMaxBanes or nil
        local edgeOutOfReach = maxBanes ~= nil and m_costGate.fewestBanes ~= nil and m_costGate.fewestBanes > maxBanes
        m_costGate.blocked = waiting and (m_options.requireCostDiscount ~= nil or acceptsItself or edgeOutOfReach)
        m_costGate.warning = waiting and not m_costGate.blocked and (m_options.costDiscountWarning ~= nil or afterRoll)
        m_costGate.acceptHeld = discountMissing and rolled and afterRoll and not acceptsItself
        m_costGate.Show()
    end

    --Every press of Accept Result comes through here (the button, the phone's Accept, an
    --automatic accept). While the roll is held for its discount, the press cancels the cast
    --unpaid instead and returns true.
    m_costGate.CancelIfAcceptHeld = function()
        if not m_costGate.acceptHeld then
            return false
        end
        --Cancel once: a second press before the card has closed must not cancel or keep the
        --dice again, as the dialog may already belong to the next roll.
        if not m_costGate.cancelled then
            m_costGate.cancelled = true
            --Under "Strictly Enforce Rolls" the thrown dice stand: in combat the caster's next
            --power roll this turn lands on them, so cancelling can't buy a fresh roll.
            if m_strictRolls and m_options.keepThrownDice ~= nil and m_rollInfo ~= nil then
                m_options.keepThrownDice(m_rollInfo)
            end
            resultPanel.data.Cancel()
        end
        return true
    end

    --Cancel button removed: cancelling is now done via the close (X) button in
    --the top-right of the ability card. ESC still cancels via resultPanel's own
    --captureEscape/escape handler (-> data.Cancel -> CancelRollDialog).

    rollDisabledLabel = gui.Label {
        classes = { 'explanation', "collapsed-anim" },
        color = "#ffaaaaff",
        valign = "top",
    }

    --One player asked to roll the same request for several creatures (a
    --resistance roll hitting four heroes): ticked, rolling or cancelling this
    --one does the same to the rest. Shown only when options.numPrompts > 1.
    rollAllPromptsCheck = gui.Check {
        classes = { "collapsedWhenRolling", "hideWhenAI", "hideWhenMinimized", "collapsed" },
        text = "Roll all prompts",
        value = true,
        halign = "left",
        valign = "top",
        tmargin = 4,
        bmargin = 4,
    }

    --pingButtons: another player clicked a ghost copy of one of these
    --buttons, so the real one pulses in their colour.
    local pingWatcher = gui.Panel {
        floating = true,
        width = 1,
        height = 1,
        interactable = false,
        monitorGame = CharacterPanel.RollButtonPingDocPath(),
        refreshGame = function(element)
            if m_options == nil or not m_options.pingButtons then
                return
            end
            for _, ping in ipairs(CharacterPanel.TakeRollButtonPings(resultPanel.data.rollid, m_pingSince, m_pingSeen)) do
                CharacterPanel.PulseRollButton(cond(ping.button == "reroll", rollAgainButton, proceedAfterRollButton), ping.userid)
            end
        end,
    }

    --A phone player's action on the roll card (PhoneRolls.lua), done through
    --the same control a click would use, so the dialog's own rules decide.
    local ApplyPhoneInput = function(input)
        if m_options == nil then
            return
        end
        local op = input.op
        local preparing = not m_rerolling and not resultPanel:HasClass("finishedRolling")
        local finished = resultPanel:HasClass("finishedRolling") and not m_rerolling
        if op == "edges" then
            local v = tonumber(input.value)
            if preparing and boonBar ~= nil and not m_strictRolls and v ~= nil and v >= -2 and v <= 2 then
                local entry = boonBar.children[math.floor(v) + 3]
                if entry ~= nil then
                    entry:FireEvent("press")
                end
            end
        elseif op == "modifier" then
            if not preparing then
                return
            end
            local key = tonumber(input.key)
            for _, check in ipairs(modifierChecks) do
                if check.valid and check.data ~= nil and check.data.modifierIndex == key then
                    if (check.value == true) ~= (input.value == true) then
                        check:FireEvent("press")
                    end
                    break
                end
            end
        elseif op == "roll" or op == "virtual" then
            if preparing and rollDiceButton ~= nil and not rollDiceButton:HasClass("hidden") then
                SetPhoneView(false)
                --Dice the roll must land on (kept dice, a Double Strike's second strike, a Turn
                --Rewind replay) stand: the phone's own dice don't replace them.
                local presetDice = m_options.forcedDice ~= nil and not m_options.phoneRolled
                if not presetDice then
                    if op == "roll" then
                        local forcedDice = PhoneRolls.ForcedDice(input.faces)
                        if forcedDice == nil then
                            return
                        end
                        m_options.forcedDice = forcedDice
                    else
                        m_options.forcedDice = nil
                    end
                end
                m_options.phoneRolled = true
                rollDiceButton:FireEvent("press")
            end
        elseif op == "reroll" then
            if finished and rollAgainButton ~= nil and not rollAgainButton:HasClass("collapsed") then
                m_phoneRerollDice = PhoneRolls.ForcedDice(input.faces)
                rollAgainButton:FireEvent("press")
                --a rule that bought something else never reached PerformReroll.
                m_phoneRerollDice = nil
            end
        elseif op == "accept" then
            --While a roll is held for its discount this press would cancel the cast, and the
            --phone's button can't say so: only the Cancel on the card does that.
            if finished and m_acceptBound and not m_costGate.acceptHeld and proceedAfterRollButton ~= nil and not proceedAfterRollButton:HasClass("collapsed") then
                proceedAfterRollButton:FireEvent("press")
            end
        elseif op == "target" then
            --the target tile a click would press: shows that target's modifiers.
            local tile = multitokenContainer.children[tonumber(input.key) or 0]
            if tile ~= nil and m_multitargets ~= nil and #m_multitargets > 1 then
                tile:FireEvent("press")
            end
        elseif op == "surges" then
            local value = tonumber(input.value)
            if value == nil or m_rerolling or resultPanel:HasClass("rolling") or not m_surgeDamageAllowed then
                return
            end
            value = math.floor(value)
            local row = tonumber(input.key)
            if row ~= nil and m_multitargets ~= nil and #m_multitargets > 1 then
                local target = m_multitargets[row]
                if target == nil or value < 0 or value > PhoneSurgesAvailable(row) then
                    return
                end
                --what a target tile's surge icon does.
                target.surges = value
                RecalculateMultiTargets()
            else
                --press the main row's icon: an unlit one lights up to its count,
                --a lit one goes out down to one below it.
                local now = PhoneMainSurges()
                local icon = nil
                if value > now then
                    icon = m_surgeIcons[value]
                elseif value < now then
                    icon = m_surgeIcons[value + 1]
                end
                if icon ~= nil and icon.valid and not icon:HasClass("collapsed") then
                    icon:FireEvent("press")
                end
            end
        elseif op == "cancel" then
            if preparing and resultPanel.data.Cancel ~= nil then
                resultPanel.data.Cancel()
            end
        end
    end

    local phoneInputWatcher = gui.Panel {
        floating = true,
        width = 1,
        height = 1,
        interactable = false,
        monitorGame = rawget(_G, "PhoneRolls") ~= nil and PhoneRolls.InputsDocPath() or nil,
        refreshGame = function(element)
            if rawget(_G, "PhoneRolls") == nil then
                return
            end
            for _, input in ipairs(PhoneRolls.TakeInputs(resultPanel.data.rollid, m_phoneInputsSeen)) do
                ApplyPhoneInput(input)
            end
        end,
    }

    local buttonPanel = gui.Panel {
        styles = {
            {
                selectors = { "button" },
                halign = "right",
                valign = "center",
            },
            {
                selectors = { "button", "minimized" },
                halign = "center",
                transitionTime = 0.2,
                uiscale = 0.4,
            },
        },
        classes = { 'buttonPanel' },
        flow = "none",
        valign = "top",
        children = {
            m_triggerProgressDice,
            rollAgainButton,
            rollDiceButton,
            proceedAfterRollButton,
            pingWatcher,
            phoneInputWatcher,
        },
    }

    --"Re-roll for 1 Intel": a campaign option (The Condemned's Intel Tracker).
    --It rides the same "shownWhenPending" gate as the native Re-roll button,
    --and additionally hides itself whenever the party has no Intel to spend --
    --so in campaigns that do not use Intel (pool always 0) it never appears.
    --It shows only where IntelTracker.Enabled() (CampaignTrackerPanel.lua): the
    --campaign has switched the tracker on, or the "dev:trackintel" flag is set.
    --On press it spends 1 Intel, then drives the existing reroll path.
    --Intel buys a re-rolled TEST only, so it is offered on the roll types below
    --(characteristic, skill, reactive and opposed tests), never on an
    --ability's power roll, damage or a table roll.
    local INTEL_REROLL_TYPES = {
        test_power_roll = true,
        resistance_power_roll = true,
        opposed_power_roll = true,
    }
    local intelRerollButton = gui.PrettyButton {
        text = "Re-roll for 1 Intel",
        classes = { "shownWhenPending", "collapsed", "hideWhenAI" },
        width = 200,
        height = 26,
        fontSize = 16,
        halign = "center",
        tmargin = 2,
        bmargin = 2,
        monitorGame = (rawget(_G, "IntelTracker") ~= nil) and IntelTracker.Path() or nil,
        refreshGame = function(element)
            element:FireEvent("refreshIntel")
        end,
        create = function(element)
            element:FireEvent("refreshIntel")
        end,
        multimonitor = { "dev:trackintel" },
        monitor = function(element)
            element:FireEvent("refreshIntel")
        end,
        refreshIntel = function(element)
            local it = rawget(_G, "IntelTracker")
            local pool = (it ~= nil) and it.Pool() or 0
            --hide entirely when the tracker is off in this campaign or there is
            --no Intel to spend (also the "not this campaign" case). The
            --shownWhenPending style handles the rest.
            local enabled = (it ~= nil and it.Enabled ~= nil and it.Enabled()) and true or false
            local isTest = INTEL_REROLL_TYPES[rollType] == true
            element:SetClass("collapsed", (not enabled) or pool < 1 or (not isTest) or StackedWithoutAmend())
        end,
        press = function(element)
            local it = rawget(_G, "IntelTracker")
            if it == nil then return end
            if m_activeRoll == nil or not m_activeRoll.amendable then return end
            if INTEL_REROLL_TYPES[rollType] ~= true then return end
            if it.Spend(1, "Re-rolled a test") then
                --Intel has already been paid, so skip the rule's own gate and
                --cost -- but count it, because "you must use the new roll"
                --holds however the new roll was bought.
                PerformReroll(true)
            end
        end,
    }

    -- gui.DicePreview is a dedicated dice-preview cage panel type; fall back to a plain
    -- gui.Panel on an older binary (Lua-only reload) that predates it. (gui is engine
    -- userdata, so index via pcall rather than rawget.)
    local diceCageCtor = gui.Panel
    pcall(function() diceCageCtor = gui.DicePreview or gui.Panel end)

    local mainPanel = gui.Panel {
        classes = { 'main-panel' },
        children = {
            promptHeaderLabel,
            alternateRollsBar,
            gui.Panel {
                classes = {"rollPanel"},
                width = "100%",
                height = "auto",
                flow = "vertical",
                bgimage = true,
                styles = ThemeEngine.MergeTokens{
                    {
                        selectors = {"rollPanel"},
                        bgcolor = g_timelineHighlightColor,
                    },
                    {
                        selectors = {"rollPanel", "rolling"},
                        bgcolor = "clear",
                    },
                    {
                        selectors = {"rollPanel", "finishedRolling"},
                        bgcolor = "clear",
                    },
                },

                --tab panel
                gui.Panel{

                    classes = {"tab", "bgAccent", "collapsedWhenRolling"},
                    x = -39,
                    floating = true,
                    valign = "top",
                    halign = "left",
                    height = 176*0.8,
                    width = 33*0.8,
                    bgimage = ActivatedAbility.TabBGImage(),

                    gui.Label{
                        color = "black",
                        width = "auto",
                        height = "auto",
                        fontSize = 22,
                        bold = true,
                        text = "Roll Dice",
                        y = -18,
                        rotate = 90,
                        halign = "center",
                        valign = "center",
                    },
                },

                diceCageCtor{
                    styles = {
                        gui.Style{
                            opacity = 0,
                        },
                    },
                    width = "85%",
                    height = 120,
                    halign = "center",
                    bgimage = true,
                    bgcolor = "white",
                    draggable = true,
                    dragMove = false,

                    thinkTime = 0.01,

                    --holds the landed dice once a roll settles (ShowDiceFaces).
                    children = { DiceFacesPlaceholder() },

                    create = function(element)
                        --diceCageCtor is gui.DicePreview.
                        ---@cast element DicePreview
                        m_diceCagePanel = element
                        element:SetAsDicePreviewPanel(true)

                        --Dice thrown out of this cage roll across the WHOLE screen, like a
                        --plain /roll, instead of being clamped to a tight box around this
                        --little panel. The cage still anchors the RESTING preview dice here
                        --(that is what makes them sit in the dialog and follow it around);
                        --the per-panel flag only opts the thrown dice out of the tight
                        --SimUpdate box (DiceHarness.PreviewScreenBoundsFor). Per-panel
                        --rather than the global dice.SetPreviewRollScreenBounds so it can
                        --never leak into the shop/dock cages that coexist with this dialog.
                        --pcall-guarded so a Lua-only reload against an older binary (without
                        --the field) degrades to the old constrained behaviour.
                        pcall(function() element.dicePreviewScreenBounds = true end)
                    end,

                    --Clear the global dice-preview panel when this dialog is torn down.
                    --DiceHarness.dicePreviewPanel is a static; if it keeps pointing at this
                    --destroyed panel, the next plain /roll inherits a stale (fake-null) panel
                    --reference and its dice get destroyed the moment they settle instead of
                    --resting and fading out.
                    destroy = function(element)
                        element:SetAsDicePreviewPanel(false)
                    end,

                    --Route hover/click/drag through the panel-scoped DicePreview* methods so
                    --they only touch THIS dialog's resting dice. The legacy dice.MouseEnter/
                    --Click/DragThink/DragEnd statics act on ALL preview dice, which made the
                    --Dice dock panel's tile dice wobble and roll along with the dialog's.
                    --pcall-guarded so a Lua-only reload against an older binary (without the
                    --panel-scoped methods) degrades gracefully.
                    hover = function(element)
                        pcall(function() element:DicePreviewMouseEnter() end)
                    end,

                    dehover = function(element)
                        pcall(function() element:DicePreviewMouseLeave() end)
                    end,

                    think = function(element)
                        if element:HasClass("hover") then
                            --dice.MouseEnter()
                        end
                    end,

                    click = function(element)
                        ---@cast element DicePreview
                        pcall(function() element:DicePreviewClick() end)
                    end,

                    dragging = function(element)
                        pcall(function() element:DicePreviewDragThink() end)
                    end,

                    drag = function(element)
                        pcall(function() element:DicePreviewDragEnd() end)
                    end,
                },

                boonBar,

                modifiersPanel,
                multitokenContainer,
            },
            surgesBar,
            m_tableContainer,
            rollInputContainer,
            m_rollTotalLabel,
            afterRollModifiersPanel,
            m_rollResults,
            triggersWithTabContainer,
            rollDisabledLabel,
            rollAllPromptsCheck,
            buttonPanel,
            intelRerollButton,
        }
    }

    DuplicateTriggerToMultiTargets = function(triggerInfo)
        if m_multitargets == nil or triggerInfo.modifier:try_get("multitarget", "one") ~= "all" then
            return
        end

        triggerInfo.duplicated = true

        for i, target in ipairs(m_multitargets) do
            for j, trigger in ipairs(target.triggers) do
                if trigger ~= triggerInfo and trigger.modifier.guid == triggerInfo.modifier.guid and trigger.charid == triggerInfo.charid then
                    target.triggers[j] = DeepCopy(triggerInfo)
                end
            end
        end


        resultPanel:FireEventTree("dispatchTriggerUpdates")
    end

    --Cached per-defender modifier copies, keyed "<modifier guid>/<defender charid>".
    local m_defenderAfterRollCopies = {}

    --Pass 3 of the after-roll modifier collection: the defender's own "Enemy
    --Ability Rolls vs Us" modifiers, e.g. "an enemy who scores a tier 1 against
    --you becomes frightened of you". Passes 1 and 2 only ever ask the roller.
    --Scans every target, not just the one on display: the list is dialog-wide but
    --gets rebuilt inside the per-target cycle in RecalculateMultiTargets.
    local CollectDefenderAfterRollModifiers = function(result)
        --"Enemy Ability Rolls vs Us" only pairs with an ability power roll; the
        --gate keeps these out of the damage and test dialogs that share this code.
        if rollType ~= "ability_power_roll" then
            return
        end

        local defenderTokens = {}
        if m_multitargets ~= nil then
            for _, t in ipairs(m_multitargets) do
                defenderTokens[#defenderTokens + 1] = t.token
            end
        elseif targetCreature ~= nil then
            defenderTokens[1] = dmhub.LookupToken(targetCreature)
        end

        for _, defenderToken in ipairs(defenderTokens) do
            if defenderToken ~= nil and defenderToken.valid and defenderToken.properties ~= creature then
                local defenderMods = defenderToken.properties:GetAfterRollModifiersForPowerRoll(
                    "enemy_ability_power_roll", {
                        ability = m_options.ability,
                        target  = defenderToken.properties,
                        caster  = creature,
                        title   = m_options.title or "",
                        symbols = m_symbols,
                    })

                for _, mod in ipairs(defenderMods) do
                    --casterCharid names the defender as the acting creature, which
                    --the dialog otherwise defaults to the roller. Copied so the
                    --shared class-feature modifier is left alone, and cached so the
                    --entry merge keeps the player's checkbox state across passes.
                    local key = tostring(mod.modifier:try_get("guid", "")) .. "/" .. defenderToken.charid
                    local modifier = m_defenderAfterRollCopies[key]
                    if modifier == nil then
                        modifier = DeepCopy(mod.modifier)
                        modifier.casterCharid = defenderToken.charid
                        m_defenderAfterRollCopies[key] = modifier
                    end

                    --Not modFromTarget: that flag prefixes the row with "Target
                    --is", which reads wrong for the defender's own feature.
                    result[#result + 1] = {
                        modifier    = modifier,
                        context     = { mod = modifier },
                        hint        = mod.hint,
                        isAfterRoll = true,
                    }
                end
            end
        end
    end

    RecalculateMultiTargets = function()
        if m_multitargets == nil or rollProperties == nil then
            return
        end

        rollInput:SetClass("manualEdit", false)

        -- Rows keep their order when a retarget swaps one to a new creature, so
        -- the current row's position still finds it if the old creature is gone.
        local previousIndex = GetCurrentMultiTarget()

        if m_CalculateMultiTargets ~= nil then
            m_multitargets = m_CalculateMultiTargets()
        end

        local index = nil
        for i, target in ipairs(m_multitargets) do
            if MultiTargetIsFor(target, targetCreature) then
                index = i
                break
            end
        end

        if index == nil and previousIndex ~= nil and previousIndex <= #m_multitargets then
            index = previousIndex
        end

        if index == nil then
            return
        end

        local needReroll = false


        for i = 1, #m_multitargets do
            index = index + 1
            if index > #m_multitargets then
                index = 1
            end

            targetCreature = m_multitargets[index].token.properties
            m_options.targetCreature = targetCreature
            m_options.modifiers = table.shallow_copy(m_multitargets[index].modifiers)

            --Triggers apply in the order they were used, not the order they are listed: a later
            --one reacts to the roll as the earlier ones left it (Turnabout is Fair Play turning
            --a bane, made by another Turnabout, back into an edge).
            local triggers = {}
            for _, trigger in ipairs(m_multitargets[index].triggers or {}) do
                if trigger.triggered then
                    if m_triggerUseOrder[trigger] == nil then
                        m_triggerUseCount = m_triggerUseCount + 1
                        m_triggerUseOrder[trigger] = m_triggerUseCount
                    end
                    triggers[#triggers + 1] = trigger
                else
                    m_triggerUseOrder[trigger] = nil
                end
            end
            table.sort(triggers, function(first, second) return m_triggerUseOrder[first] < m_triggerUseOrder[second] end)

            for j, trigger in ipairs(triggers) do
                if trigger.triggered then
                    local powerRollModifier = trigger.modifier.powerRollModifier

                    local triggerer = dmhub.GetTokenById(trigger.charid)

                    local additionalModifiers = (triggerer and triggerer.valid and triggerer.properties:GetAdditionalCostModifiersForPowerTableTrigger(trigger.modifier)) or
                    {}

                    --An active additional cost option is copied fresh each time the dialog recalculates. Copy the
                    --player's dropdown choice (e.g. damage type) over from the last copy, or it resets as soon as it is made.
                    local previousModifier = trigger.triggerInfo ~= nil and trigger.triggerInfo.modifier or nil
                    local previousAugmentationIndex = trigger.augmentationIndex
                    trigger.augmentationIndex = nil
                    local augmentations = trigger.augmentations or {}
                    for j = #additionalModifiers, 1, -1 do
                        if augmentations[j] then
                            local additionalModifier = DeepCopy(additionalModifiers[j])
                            --Only carry choices over to the same option; a different option has its own dropdown.
                            if previousModifier ~= nil and previousAugmentationIndex == j then
                                additionalModifier:CopyRollTimeChoicesFrom(previousModifier)
                            end
                            trigger.augmentationIndex = j
                            additionalModifier.baseModifier = powerRollModifier
                            powerRollModifier = additionalModifier
                            break
                        end
                    end

                    if trigger.modifier:try_get("forceReroll") and (not trigger.forcedReroll) then
                        trigger.forcedReroll = true
                        trigger.notakeback = true
                        trigger.forceupdate = true
                        trigger.dismissed = true
                        needReroll = true
                    end

                    --mark this modifier as coming from a trigger.
                    powerRollModifier._tmp_trigger = true
                    powerRollModifier._tmp_triggerCharid = trigger.charid

                    --Install cast symbols on the trigger's powerRollModifier so
                    --formulas like `Caster.Intuition` resolve when the trigger's
                    --modifyRollProperties runs. Without this, GoblinScript fields
                    --that reference the inflicting caster evaluate to 0.
                    powerRollModifier:InstallSymbolsFromContext{
                        caster = creature,
                        target = targetCreature,
                    }

                    trigger.triggerInfo = {
                        hint = { result = true, justification = {} },
                        context = { mod = powerRollModifier },
                        modifier = powerRollModifier,
                    }
                    m_options.modifiers[#m_options.modifiers + 1] = trigger.triggerInfo
                end
            end

            --A trigger whose powerRollModifier sets applyToAllTargets extends to
            --every target of the roll, not just the row it was activated on
            --(e.g. Cannonfall's Buss Buffer: "the damage is halved for the
            --cannonfall and each target also affected by the triggering
            --ability"). Mirror only the modifier application onto this row;
            --cost payment, reroll handling, and triggerInfo bookkeeping stay
            --with the row that owns the trigger.
            for otherIndex, other in ipairs(m_multitargets) do
                if otherIndex ~= index then
                    for _, trigger in ipairs(other.triggers or {}) do
                        if trigger.triggered then
                            local powerRollModifier = trigger.modifier:try_get("powerRollModifier")
                            if powerRollModifier ~= nil and powerRollModifier:try_get("applyToAllTargets", false) then
                                powerRollModifier._tmp_trigger = true
                                powerRollModifier._tmp_triggerCharid = trigger.charid
                                powerRollModifier:InstallSymbolsFromContext{
                                    caster = creature,
                                    target = targetCreature,
                                }
                                m_options.modifiers[#m_options.modifiers + 1] = {
                                    hint = { result = true, justification = {} },
                                    context = { mod = powerRollModifier },
                                    modifier = powerRollModifier,
                                }
                            end
                        end
                    end
                end
            end

            --A triggered modifier can also take others off this row (removeModifiers).
            ActiveTrigger.RemoveModifiersForTriggers(m_options.modifiers)

            -- Re-inject after-roll modifier entries so they survive this recalculation.
            -- The same entry objects are reused, preserving any mod.override values set by the user.
            if m_afterRollModifierEntries ~= nil then
                for _, entry in ipairs(m_afterRollModifierEntries) do
                    m_options.modifiers[#m_options.modifiers + 1] = entry
                end
            end

            resultPanel:FireEventTree('prepare', m_options)
            local roll = CalculateRollText {
                surges = m_multitargets[index].surges or 0,
            }

            local rollInfo = dmhub.ParseRoll(roll, m_multitargets[index].token.properties)

            m_multitargets[index].modifiersUsed = DeepCopy(m_activeModifiers)
            m_multitargets[index].edgeSources = m_edgeSources
            m_multitargets[index].damageSources = m_damageSources
            m_multitargets[index].rollProperties = DeepCopy(rollProperties)
            m_multitargets[index].rollProperties.multitargets = nil
            m_multitargets[index].boons = (rollInfo.boons or 0)
            m_multitargets[index].banes = (rollInfo.banes or 0)
            m_multitargets[index].tiersDelta = (rollInfo.tiers or 0)
            --Tier-forcing flags (Tier 1/2/3, Not Tier 1/3 roll mods). After the dice
            --land the roll's own flags are fixed, so a trigger's only path to the
            --tier is here (E8TWPX8B).
            m_multitargets[index].autosuccess = rollInfo.autosuccess or nil
            m_multitargets[index].autofailure = rollInfo.autofailure or nil
            m_multitargets[index].nottierone = rollInfo.nottierone or nil
            m_multitargets[index].nottierthree = rollInfo.nottierthree or nil

            -- Check roll requirements for triggers so they hide/show dynamically.
            -- If a trigger is already activated, skip the check -- its own effect
            -- may change the roll state (e.g. turning a bane into an edge) which
            -- would otherwise invalidate the requirement it already satisfied.
            local enabledMods = GetEnabledModifiers()
            for _, trigger in ipairs(m_multitargets[index].triggers) do
                local powerMod = trigger.modifier.powerRollModifier
                if powerMod ~= nil and powerMod:try_get("rollRequirement", "none") ~= "none" then
                    if trigger.triggered then
                        trigger.failsRequirement = nil
                    else
                        local passes = powerMod:CheckRollRequirement(rollInfo, enabledMods, rollProperties)
                        trigger.failsRequirement = not passes
                    end
                else
                    trigger.failsRequirement = nil
                end
            end

            -- Re-evaluate after-roll conditions using the effective (post-modifier) roll.
            -- Modifier toggles may change the effective tier, which affects conditions like Cast.Tier = 3.
            -- Only runs after pending has fired (m_afterRollModifierEntries ~= nil).
            if m_afterRollModifierEntries ~= nil
                    and m_symbols ~= nil and m_symbols.cast ~= nil then
                -- rollInfo here is from ParseRoll which does not carry a 'total' field.
                -- Build a combined rollInfo using the corrected dice total and the
                -- per-target boons/banes/tiers from ParseRoll so DiceResultToTier works correctly.
                -- On re-rolls the engine's m_rollInfo.total is stale; recompute
                -- from naturalRoll + stored modifier (same logic as pending callback).
                local correctedTotal = 0
                if m_rollInfo ~= nil then
                    local natRoll = m_rollInfo.naturalRoll or 0
                    if natRoll > 0 and m_rollNonDiceModifier ~= nil then
                        correctedTotal = natRoll + m_rollNonDiceModifier
                    else
                        correctedTotal = m_rollInfo.total or 0
                    end
                end
                local effectiveRollInfo = {
                    total        = correctedTotal,
                    naturalRoll  = m_rollInfo and m_rollInfo.naturalRoll or correctedTotal,
                    boons        = rollInfo.boons,
                    banes        = rollInfo.banes,
                    tiers        = rollInfo.tiers,
                    autosuccess  = rollInfo.autosuccess,
                    autofailure  = rollInfo.autofailure,
                    nottierone   = rollInfo.nottierone,
                    nottierthree = rollInfo.nottierthree,
                }
                -- Keep all three cast symbols in sync so condition scripts see consistent
                -- values regardless of when RecalculateMultiTargets fires relative to pending.
                if m_rollInfo ~= nil then
                    local natRoll = m_rollInfo.naturalRoll or 0
                    m_symbols.cast.roll = correctedTotal
                    m_symbols.cast.naturalRoll = natRoll > 0 and natRoll or correctedTotal
                end
                m_symbols.cast.tier = (rollProperties and rollProperties:try_get("overrideTier"))
                                       or RollUtils.DiceResultToTier(effectiveRollInfo)

                -- Re-run full collection (Pass 1 + Pass 2) with updated symbols.
                local recollected = {}
                if creature ~= nil then
                    local creatureMods = creature:GetAfterRollModifiersForPowerRoll(rollType, {
                        ability  = m_options.ability,
                        target   = m_options.targetCreature,
                        caster   = m_options.creature,
                        title    = m_options.title or "",
                        symbols  = m_symbols,
                    })
                    for _, mod in ipairs(creatureMods) do
                        mod.isAfterRoll = true
                        recollected[#recollected + 1] = mod
                    end
                end
                if m_options.ability ~= nil then
                    for _, behavior in ipairs(m_options.ability.behaviors or {}) do
                        if behavior.typeName == "ActivatedAbilityModifyPowerRollBehavior" then
                            local modifier = behavior.modifier
                            if type(modifier:try_get("activationAfterRoll", false)) == "string" then
                                local modContext = { mod = modifier }
                                local hint = modifier:HintModifyPowerRollsAfter(modContext, creature, rollType, {
                                    ability  = m_options.ability,
                                    target   = m_options.targetCreature,
                                    caster   = m_options.creature,
                                    title    = m_options.title or "",
                                    symbols  = m_symbols,
                                })
                                if hint ~= nil then
                                    recollected[#recollected + 1] = {
                                        modifier = modifier,
                                        context  = modContext,
                                        hint     = hint,
                                        isAfterRoll = true,
                                    }
                                end
                            end
                        end
                    end
                end

                -- Pass 3: the targets' own "Enemy Ability Rolls vs Us" after-roll modifiers.
                CollectDefenderAfterRollModifiers(recollected)

                -- Merge with existing entries to preserve any user override values.
                local existingByModifier = {}
                for _, e in ipairs(m_afterRollModifierEntries) do
                    existingByModifier[e.modifier] = e
                end
                local newEntries = {}
                local changed = (#recollected ~= #m_afterRollModifierEntries)
                for _, rec in ipairs(recollected) do
                    local existing = existingByModifier[rec.modifier]
                    if existing then
                        if existing.hint == nil
                                or existing.hint.result ~= rec.hint.result then
                            existing.hint = rec.hint
                            changed = true
                        end
                        newEntries[#newEntries + 1] = existing
                    else
                        newEntries[#newEntries + 1] = rec
                        changed = true
                    end
                end

                if changed then
                    -- Rebuild m_options.modifiers: strip old entries, append new entries.
                    local oldEntrySet = {}
                    for _, e in ipairs(m_afterRollModifierEntries) do
                        oldEntrySet[e] = true
                    end
                    local filtered = {}
                    for _, mod in ipairs(m_options.modifiers) do
                        if not oldEntrySet[mod] then
                            filtered[#filtered + 1] = mod
                        end
                    end
                    m_afterRollModifierEntries = newEntries
                    for _, entry in ipairs(m_afterRollModifierEntries) do
                        filtered[#filtered + 1] = entry
                    end
                    m_options.modifiers = filtered
                    -- CalculateRollText fires 'prepare' internally (at the start of its
                    -- rollProperties block), so a separate prepare call here is redundant.
                    -- Re-running CalculateRollText ensures m_activeModifiers, surge counts,
                    -- and rollProperties reflect the updated modifier state. Without this,
                    -- modifiersUsed is captured before the modifier becomes active, so its
                    -- effects (surges etc.) are never applied on roll acceptance.
                    CalculateRollText{surges = m_multitargets[index].surges or 0}
                    m_multitargets[index].modifiersUsed = DeepCopy(m_activeModifiers)
                    m_multitargets[index].edgeSources = m_edgeSources
                    m_multitargets[index].damageSources = m_damageSources
                    m_multitargets[index].rollProperties = DeepCopy(rollProperties)
                end
            end
        end

        --make sure the rollProperties have the correct multitargets.
        rollProperties.multitargets = {}
        for _, target in ipairs(m_multitargets) do
            --a source's modifier is only for building its hover text, which CopyHoverTexts
            --brings over when the roll is accepted: set it aside so the copy skips it.
            local heldMods = {}
            for _, field in ipairs({"edgeSources", "damageSources"}) do
                for _, source in ipairs(target[field] or {}) do
                    if source.hovermod ~= nil then
                        heldMods[source] = source.hovermod
                        source.hovermod = nil
                    end
                end
            end
            local t = DeepCopy(target)
            for source, hovermod in pairs(heldMods) do
                source.hovermod = hovermod
            end
            t.tokenid = target.token.charid
            t.token = nil
            rollProperties.multitargets[#rollProperties.multitargets + 1] = t
        end

        --Read before the targets' banes are made relative to the selected target below.
        m_costGate.fewestBanes = nil
        for _, target in ipairs(m_multitargets) do
            if m_costGate.fewestBanes == nil or (target.banes or 0) < m_costGate.fewestBanes then
                m_costGate.fewestBanes = target.banes or 0
            end
        end

        --the 'index' refers to the 'main'/selected target which everything else is normalized against.
        --a multitarget's "boons" is relative to the boons for the roll.
        local normalizedBoons = m_multitargets[index].boons
        local normalizedBanes = m_multitargets[index].banes
        local normalizedTiers = m_multitargets[index].tiersDelta or 0
        if m_rollInfo ~= nil then
            --if the roll has already started then the roll defines the normalized boons.
            normalizedBoons = (m_rollInfo.boons or 0)
            normalizedBanes = (m_rollInfo.banes or 0)
            normalizedTiers = (m_rollInfo.tiers or 0)
        end
        for i = 1, #m_multitargets do
            m_multitargets[i].boons = m_multitargets[i].boons - normalizedBoons
            m_multitargets[i].banes = m_multitargets[i].banes - normalizedBanes
            m_multitargets[i].tiersDelta = (m_multitargets[i].tiersDelta or 0) - normalizedTiers
            rollProperties.multitargets[i].boons = m_multitargets[i].boons
            rollProperties.multitargets[i].banes = m_multitargets[i].banes
            rollProperties.multitargets[i].tiersDelta = m_multitargets[i].tiersDelta
        end

        resultPanel:FireEventTree("recalculatedMultiTargets", m_multitargets, rollProperties)

        --Every target's used modifiers are now current: settle Roll Dice / Cancel.
        if m_costGate.Recompute ~= nil then
            m_costGate.Recompute()
        end

        -- Now that every target's rollProperties/boons/banes have been updated
        -- for the current modifier set, refresh all targeting-ray labels using
        -- the fresh per-target data. Individual UpdateCurrentTargetArrowLabel
        -- calls made during the loop above read target.boons/banes that are
        -- written only at the end of each iteration, so the labels would
        -- otherwise lag one modifier-toggle behind.
        if resultPanel.valid and resultPanel:HasClass("finishedRolling") then
            UpdateArrowLabelsWithTierResults()
        end

        if needReroll then
            --The system is forcing this one (a forceReroll modifier), so it
            --goes straight to the mechanics: no rule gate, nothing to pay, and
            --it does not eat the roller's own one re-roll.
            PerformReroll(false)
            return true
        end
    end

    local delayRoll = 0
    local rollIsSilent = false

    local showDialogDuringRoll = false

    --Table-roll mode: when ShowDialog gets options.tableRef we collapse
    --mainPanel and show tableModePanel instead. It is dressed like an ability
    --card (title band + close X, the gold "Roll Dice" panel with real dice in
    --a cage, tier-style rows, full-width buttons) so a table roll such as the
    --Conduit's prayer looks like every other roll in the timeline.
    --Modifier/trigger/multi-target/tier UI doesn't apply to table rolls.
    local m_tableRoll_state = {
        --true from ShowTableDialog until the table dialog hides.
        active = false,
        options = nil,
        guid = nil,
        table = nil,
        tableRef = nil,
        rolls = nil,
        diceFaces = nil,
        --true once the dice have been thrown; cancelling is withdrawn from then on.
        hasClosed = false,
        lastRollInfo = nil,
        lastRollProperties = nil,
        rollModifier = 0,
        --true while resting dice in the cage are armed to throw this roll.
        armed = false,
        --bumped on every arm, so a stale armed roll's cancel callback is ignored.
        armId = 0,
    }

    --The table card's title (the table's name), in the color-keyed band.
    local m_tableRoll_titleLabel = gui.Label{
        classes = { "abilityName" },
        width = "auto",
        maxWidth = "100%-30",
        height = "auto",
        fontSize = 24,
        fontFace = "Newzald",
        minFontSize = 14,
        fontWeight = "Light",
        markdown = true,
    }

    --Forward-declared so closures below capture them as proper upvalues.
    local m_tableRoll_table
    local m_tableRoll_rollButton
    local m_tableRoll_proceedButton
    local m_tableRoll_choicePanel
    local m_tableRoll_formulaLabel
    local tableModePanel

    local phoneNoticeLabel = gui.Label {
        classes = { "sizeM" },
        width = "100%",
        height = "auto",
        textAlignment = "center",
        text = "",
    }
    local phoneNoticePanel = gui.Panel {
        classes = { "collapsed" },
        width = "100%",
        height = "auto",
        flow = "vertical",
        vpad = 8,
        phoneNoticeLabel,
        gui.PrettyButton {
            text = "Roll Here",
            width = 140,
            height = 30,
            fontSize = 18,
            halign = "center",
            tmargin = 6,
            press = function(element)
                m_phoneOverridden = true
                m_phoneDriven = false
                local phoneRolls = rawget(_G, "PhoneRolls")
                if phoneRolls ~= nil then
                    phoneRolls.Close(resultPanel.data.rollid, "taken")
                end
                SetPhoneView(false)
            end,
        },
    }
    SetPhoneView = function(on)
        if not phoneNoticePanel.valid then
            return
        end
        if on then
            local name = creature ~= nil and _G.creature.TokenDisplayName(dmhub.LookupToken(creature)) or ""
            phoneNoticeLabel.text = string.format("%s is rolling on their phone.", name)
        end
        phoneNoticePanel:SetClass("collapsed", not on)
        mainPanel:SetClass("collapsed", on)
        --real 3D resting dice draw over all UI; drawn virtually they hide
        --with the collapsed cage.
        if m_diceCagePanel ~= nil and m_diceCagePanel.valid then
            local cage = m_diceCagePanel
            pcall(function() cage.dicePreviewVirtual = on end)
        end
    end
    local DoTableRoll
    local ArmTableDice
    local SetProceedForRollInfo
    local OverrideToRow
    local OnShowTable
    local OnHideTable
    local CancelTableRoll

    --This dialog's table-mode dice cage (assigned in its create handler). It is
    --only registered as a dice-preview cage while a table roll is shown: the
    --most recently registered cage is where chat-driven preview dice land, so
    --registering it for every dialog would steal the main roll's dice.
    local m_tableRoll_cage = nil

    local function PopulateTableRollRows()
        local t = m_tableRoll_state.table
        if t == nil then
            m_tableRoll_table.children = {}
            return
        end
        local rollInfo = t:CalculateRollInfo()
        local rows = {}
        for i, row in ipairs(t.rows) do
            local text = row.value:ToString()
            local creature = m_tableRoll_state.options ~= nil and m_tableRoll_state.options.creature
            if creature ~= nil then
                text = StringInterpolateGoblinScript(text, creature)
            end

            local rangeText = "-"
            if rollInfo ~= nil then
                rangeText = RollTable.FormatRange(rollInfo.rollRanges[i])
            end

            local hideRow = t.visibility == "hidden" or (t.visibility == "reveal" and row.revealed == false)
            local secretText
            if hideRow then
                secretText = gui.Label{
                    classes = { "tableRollCell" },
                    width = "auto",
                    height = "auto",
                    text = "???",
                    showSecret = function(element)
                        element:SetClass("secret", true)
                    end,
                }
            end

            local rowIndex = i
            local rowPanel = gui.TableRow{
                --Click to override the result; OverrideToRow ignores it until the
                --table is "selectable".
                press = function(element)
                    if OverrideToRow ~= nil then
                        OverrideToRow(rowIndex)
                    end
                end,
                children = {
                    --The row's die range, boxed like the tier badges on a power roll.
                    gui.Label{
                        classes = { "tableRollRange" },
                        text = rangeText,
                    },
                    gui.MarkdownLabel{
                        classes = { "tableRollCell", cond(hideRow, "secret") },
                        width = "100%-64",
                        height = "auto",
                        --Row spacing lives on the cell: the table stacks rows by
                        --their content and ignores padding on the row itself.
                        tmargin = 4,
                        bmargin = 4,
                        text = text,
                        secretText,
                        showSecret = function(element)
                            element:SetClass("secret", false)
                        end,
                    },
                },
            }

            rows[#rows+1] = rowPanel
        end

        m_tableRoll_table.children = rows
        m_tableRoll_table.data.previewIndex = nil
    end

    --Rows follow the power roll tier rows (MCDMAbilityRollBehavior): plain
    --background, the accent-gold fill on the result, an accent outline on hover
    --once the result can be overridden.
    m_tableRoll_table = gui.Table{
        width = "100%",
        height = "auto",
        flow = "vertical",
        halign = "center",
        valign = "top",
        styles = ThemeEngine.MergeTokens{
            {
                selectors = { "row" },
                bgimage = "panels/square.png",
                bgcolor = "@bg",
                height = "auto",
                width = "100%",
            },
            {
                selectors = { "row", "previewHighlight" },
                bgcolor = "@accent",
                brightness = 0.6,
            },
            {
                selectors = { "row", "highlighted" },
                bgcolor = "@accent",
            },
            {
                selectors = { "row", "flash" },
                brightness = 3,
                transitionTime = 1,
            },
            --Hover outline while the table is "selectable", to advertise override.
            {
                selectors = { "row", "parent:selectable", "hover", "~highlighted" },
                borderWidth = 1,
                borderColor = "@accent",
            },
            {
                selectors = { "tableRollRange" },
                width = 48,
                height = 20,
                lmargin = 4,
                rmargin = 8,
                valign = "center",
                fontSize = 14,
                bold = true,
                textAlignment = "center",
                color = "@fg",
                bgimage = "panels/square.png",
                bgcolor = "clear",
                border = 1,
                borderColor = "@fg",
                cornerRadius = 4,
            },
            {
                selectors = { "tableRollCell" },
                height = "auto",
                minHeight = 18,
                textWrap = true,
                fontSize = 15,
                textAlignment = "left",
                color = "@fg",
                valign = "center",
            },
            --Full black on the accent-gold result row, as on the power roll rows.
            --The highlight classes are set on the whole row tree (SetClassTree):
            --the row text is a MarkdownLabel whose actual labels sit several
            --levels down, out of reach of a parent: selector.
            {
                selectors = { "label", "highlighted" },
                color = "#000000",
                priority = 5,
            },
            {
                selectors = { "label", "previewHighlight" },
                color = "#000000",
                priority = 5,
            },
            {
                selectors = { "tableRollRange", "highlighted" },
                borderColor = "#000000",
            },
            {
                selectors = { "tableRollRange", "previewHighlight" },
                borderColor = "#000000",
            },
            {
                selectors = { "tableRollCell", "secret" },
                color = "clear",
                transitionTime = 0.5,
            },
        },

        data = {
            previewIndex = nil,
        },

        previewRoll = function(element, index)
            local rowsList = element.children
            if element.data.previewIndex ~= nil and element.data.previewIndex <= #rowsList then
                rowsList[element.data.previewIndex]:SetClassTree("previewHighlight", false)
            end

            if index ~= nil and index >= 1 and index <= #rowsList then
                rowsList[index]:SetClassTree("previewHighlight", true)
                element.data.previewIndex = index
            end
        end,

        completeRollHighlight = function(element, rollInfo)
            local rowsList = element.children
            if element.data.previewIndex ~= nil and element.data.previewIndex <= #rowsList then
                rowsList[element.data.previewIndex]:SetClassTree("previewHighlight", false)
            end

            local t = m_tableRoll_state.table
            if t == nil then return end

            local rowIndex = t:RowIndexFromDiceResult(rollInfo.total)
            if rowIndex ~= nil and rowIndex >= 1 and rowIndex <= #rowsList then
                rowsList[rowIndex]:SetClassTree("highlighted", true)
                rowsList[rowIndex]:PulseClass("flash")

                if t.visibility == "reveal" and m_tableRoll_state.tableRef ~= nil then
                    t.rows[rowIndex].revealed = true
                    m_tableRoll_state.tableRef:TryUpload(t)
                    rowsList[rowIndex]:FireEventTree("showSecret")
                end
            end
        end,
    }

    --The dice expression for the current table, with the table's optional
    --GoblinScript modifier applied (evaluated against the rolling creature). A
    --numeric result is appended as a flat offset (and tracked in rollModifier
    --so the live dice preview lines up); a result that still carries dice is
    --appended as a sub-roll whose dice fold into the preview total naturally.
    local function TableRollFormula()
        local options = m_tableRoll_state.options
        local t = m_tableRoll_state.table
        if options == nil or t == nil then return nil end

        local rollInfo = t:CalculateRollInfo()
        if rollInfo == nil then return nil end

        local rollFormula = rollInfo.roll
        m_tableRoll_state.rollModifier = 0
        local modScript = t:try_get("rollModifier", "")
        if type(modScript) == "string" and trim(modScript) ~= "" and options.creature ~= nil then
            local evaluated = dmhub.EvalGoblinScript(modScript, options.creature:LookupSymbol(options.symbols or {}), string.format("Modifier for %s", t.name))
            if evaluated ~= nil and trim(tostring(evaluated)) ~= "" then
                local numeric = tonumber(evaluated)
                if numeric ~= nil then
                    local n = math.tointeger(round(numeric))
                    if n ~= nil and n ~= 0 then
                        m_tableRoll_state.rollModifier = n
                        rollFormula = string.format("%s %+d", rollInfo.roll, n)
                    end
                else
                    rollFormula = string.format("(%s) + (%s)", rollInfo.roll, evaluated)
                end
            end
        end

        return rollFormula
    end

    local function SelectTableRef(tableRef)
        m_tableRoll_state.tableRef = tableRef
        m_tableRoll_state.table = tableRef:GetTable()
        PopulateTableRollRows()
        --A choice table's options can roll different dice: re-seed the cage.
        if m_tableRoll_state.active and ArmTableDice ~= nil then
            ArmTableDice()
        end
    end

    --Wire Proceed to call completeRoll with the given rollInfo, then close.
    --Used by the dmhub.Roll complete callback, the OnBeforeTableRoll synthetic
    --path, and the override flow.
    SetProceedForRollInfo = function(rollInfo)
        --The dialog can be destroyed while the dice are still physically rolling
        --("RollDialog:: DESTROY" with the roll still in flight). The completion
        --path then ran straight into the dead panel here -- SetClass, SetFocus
        --and .data all threw -- so the Proceed handler below was never installed
        --and NOTHING could resume the cast waiting on this roll: no button to
        --press and no error the player could see. That parked the cast coroutine
        --alive forever, which in turn starved every deferred trigger on the
        --client. The roll itself did complete, so hand the result straight to
        --completeRoll instead; consumers only record it (see the `rollComplete`
        --spin in AbilityReplenish, which otherwise yields for the whole session).
        if m_tableRoll_proceedButton == nil or not m_tableRoll_proceedButton.valid then
            local deadOptions = m_tableRoll_state ~= nil and m_tableRoll_state.options or nil
            if deadOptions ~= nil and deadOptions.completeRoll ~= nil then
                deadOptions.completeRoll(rollInfo)
            end
            return
        end

        m_tableRoll_proceedButton:SetClass("collapsed", false)
        gui.SetFocus(m_tableRoll_proceedButton)
        local options = m_tableRoll_state.options
        m_tableRoll_proceedButton.data.onclick = function()
            if options ~= nil and options.completeRoll ~= nil then
                options.completeRoll(rollInfo)
            end
            if rollInfo.rolls ~= nil then
                for _, roll in ipairs(rollInfo.rolls) do
                    local events = chat.DiceEvents(roll.guid)
                    if events ~= nil then events:Unlisten(tableModePanel) end
                end
            end
            resultPanel:SetClass("hidden", true)
            OnHideTable()
        end

        --AI-driven (see ShowTableDialog): accept the result once players have seen it.
        if m_tableRoll_state.aiDriven then
            local proceed = m_tableRoll_proceedButton
            local onclick = proceed.data.onclick
            dmhub.Schedule(1.0, function()
                if proceed.valid and proceed.data.onclick == onclick then
                    proceed:FireEvent("press")
                end
            end)
        end
    end

    --Override the rolled result to point at a different row. Like the power-roll
    --tier override, one "selectable" class both shows the hover and allows the click.
    OverrideToRow = function(rowIndex)
        if not m_tableRoll_table:HasClass("selectable") then return end
        local last = m_tableRoll_state.lastRollInfo
        local t = m_tableRoll_state.table
        if last == nil or t == nil then return end
        if rowIndex == nil or rowIndex < 1 or rowIndex > #t.rows then return end

        local rollInfo = t:CalculateRollInfo()
        if rollInfo == nil then return end
        local range = rollInfo.rollRanges[rowIndex]
        if range == nil or range.invalid then return end

        local rowsList = m_tableRoll_table.children
        for _, r in ipairs(rowsList) do
            r:SetClassTree("highlighted", false)
        end

        if rowIndex <= #rowsList then
            rowsList[rowIndex]:SetClassTree("highlighted", true)
            rowsList[rowIndex]:PulseClass("flash")

            if t.visibility == "reveal" and m_tableRoll_state.tableRef ~= nil then
                t.rows[rowIndex].revealed = true
                m_tableRoll_state.tableRef:TryUpload(t)
                rowsList[rowIndex]:FireEventTree("showSecret")
            end
        end

        --Synthetic rollInfo: only .total drives row/outcome lookup; preserve
        --the rest so callers reading rolls/boons/banes still see natural dice.
        --Built field-by-field because the real rollInfo is a C++ wrapper that
        --pairs() can't iterate.
        local overrideMessage = string.format("%s overrode the result", dmhub.userDisplayName)
        --rolledTotal and overrideMessage are for a record of play (History): what the
        --dice said, and who changed it.
        local synthetic = {
            total = range.min,
            boons = last.boons,
            banes = last.banes,
            rolls = last.rolls,
            properties = last.properties,
            rolledTotal = last.total,
            overrideMessage = overrideMessage,
        }

        --Push override to chat so the action log re-renders with the new row.
        --RollOnTableProperties:GetOutcome and :CustomPanel both honor
        --overrideRollTotal.
        if m_tableRoll_state.lastRollProperties ~= nil then
            m_tableRoll_state.lastRollProperties.overrideRollTotal = range.min
            m_tableRoll_state.lastRollProperties.overrideMessage = overrideMessage

            if type(last) == "userdata" then
                last:UploadProperties(m_tableRoll_state.lastRollProperties)
            end
        end

        SetProceedForRollInfo(synthetic)
    end

    --Drop the cage's resting dice (if any) without rolling them.
    local function DisarmTableDice()
        m_tableRoll_state.armed = false
        m_tableRoll_state.armId = m_tableRoll_state.armId + 1
        if m_tableRoll_cage ~= nil and m_tableRoll_cage.valid then
            pcall(function() m_tableRoll_cage:CancelDicePreviewRoll() end)
        end
    end

    --Bespoke show/hide instead of the dialog's generic OnShow/OnHide because
    --those push chat.events, which traps downstream Cast-continuation chat
    --output (e.g. "gained heroic resource") in the preview stack.
    local m_tableRoll_listening = false
    OnShowTable = function()
        if not m_tableRoll_listening then
            chat.events:Listen(resultPanel)
            m_tableRoll_listening = true
        end
    end
    OnHideTable = function()
        m_tableRoll_state.active = false
        DisarmTableDice()
        --Unregister the cage so a later chat preview cannot land in it, and so
        --the dice controller is free to clear the settled dice of this roll.
        if m_tableRoll_cage ~= nil and m_tableRoll_cage.valid then
            pcall(function() m_tableRoll_cage:SetAsDicePreviewPanel(false) end)
        end
        if m_tableRoll_listening then
            chat.PreviewChat('')
            chat.events:Unlisten(resultPanel)
            m_tableRoll_listening = false
        end
    end

    --The close (X) / ESC path for a table roll. Withdrawn once the dice are
    --thrown: from then on the only way out is accepting the result, so the cast
    --waiting on this roll always hears back.
    CancelTableRoll = function()
        if m_tableRoll_state.hasClosed then
            return
        end
        if cancelRoll ~= nil then
            cancelRoll()
        end
        resultPanel:SetClass("hidden", true)
        OnHideTable()
    end

    local function ChoicePanelPress(element)
        for _, child in ipairs(element.parent.children) do
            child:SetClass("selected", child == element)
        end
        if element.data.tableRef ~= nil then
            SelectTableRef(element.data.tableRef)
        end
    end

    m_tableRoll_choicePanel = gui.Panel{
        styles = Styles.AdvantageBar,
        classes = { "advantage-bar", "collapsedWhenRolling" },
        valign = "top",
        halign = "center",
        bmargin = 8,
        initChoices = function(element)
            local t = m_tableRoll_state.table
            if t == nil or not t:IsChoice() then
                element:SetClassTree("hidden", true)
                element.children = {}
                return
            end

            element:SetClassTree("hidden", false)

            local children = {}
            for _, row in ipairs(t.rows) do
                local str = row.value.items[1]:ToString()
                local ref = nil
                for _, item in ipairs(row.value.items) do
                    ref = item:TableRef()
                    if ref ~= nil then break end
                end

                children[#children+1] = gui.Label{
                    classes = { "advantage-element" },
                    data = {
                        tableRef = ref,
                    },
                    text = str,
                    press = ChoicePanelPress,
                }
            end

            element.children = children
            if #children > 0 then
                ChoicePanelPress(children[1])
            end
        end,
    }

    --The dice expression read-out under the dice, like the power roll's "2d10+2".
    m_tableRoll_formulaLabel = gui.Label{
        width = "auto",
        height = "auto",
        halign = "left",
        valign = "top",
        lmargin = 6,
        tmargin = 6,
        bmargin = 4,
        fontSize = 14,
        bold = true,
    }

    --Full-width primary action, as on the power roll. Throws the resting dice
    --in the cage, exactly as clicking them would.
    m_tableRoll_rollButton = gui.PrettyButton{
        classes = { "collapsedWhenRolling" },
        text = "Roll Dice",
        width = "100%",
        height = 50,
        halign = "center",
        valign = "top",
        tmargin = 8,
        fontSize = 22,
        events = {
            press = function(element)
                if m_tableRoll_state.armed and m_tableRoll_cage ~= nil and m_tableRoll_cage.valid then
                    local ok = pcall(function() m_tableRoll_cage:DicePreviewClick() end)
                    if ok then
                        return
                    end
                end
                --No armed dice (an OnBeforeTableRoll hook is installed, or the
                --cage is not built yet): roll directly.
                DoTableRoll()
            end,
            enter = function(element)
                element:FireEvent("press")
            end,
        },
    }

    m_tableRoll_proceedButton = gui.PrettyButton{
        classes = { "collapsed" },
        text = "Proceed",
        width = "100%",
        height = 50,
        halign = "center",
        valign = "top",
        tmargin = 8,
        fontSize = 22,
        data = {
            onclick = nil,
        },
        events = {
            press = function(element)
                if element.data.onclick ~= nil then
                    element.data.onclick()
                end
            end,
            enter = function(element)
                element:FireEvent("press")
            end,
        },
    }

    --Close (X) in the title band; replaces the old Cancel button. ESC still
    --cancels through resultPanel's escape handler (data.Cancel).
    local m_tableRoll_closeButton = gui.CloseButton{
        classes = { "collapsedWhenRolling" },
        width = 18,
        height = 18,
        valign = "center",
        escapeActivates = false,
        click = function(element)
            CancelTableRoll()
        end,
    }

    --The band, card frame and roll panel styling. The band reuses the ability
    --card's own rules (SpellRenderStyles in MCDMActivatedAbility) so the two
    --stay identical.
    local tableCardStyles = {
        {
            selectors = { "tableRollCard" },
            bgimage = "panels/square.png",
            bgcolor = "@bgAlt",
            border = 1,
            borderColor = "@border",
            cornerRadius = 6,
        },
        --Mounted inside an ability card, the card already supplies the frame
        --and the title.
        {
            selectors = { "tableRollCard", "inAbilityCard" },
            bgcolor = "clear",
            border = 0,
        },
        {
            selectors = { "abilityHeadBand", "parent:inAbilityCard" },
            collapsed = 1,
        },
        {
            selectors = { "tableRollPanel" },
            bgcolor = g_timelineHighlightColor,
        },
        {
            selectors = { "tableRollPanel", "rolling" },
            bgcolor = "clear",
        },
        {
            selectors = { "tableRollPanel", "finishedRolling" },
            bgcolor = "clear",
        },
    }
    for _, rule in ipairs(SpellRenderStyles) do
        local selectors = rule.selectors
        if type(selectors) == "table" and (table.contains(selectors, "abilityHeadBand") or table.contains(selectors, "abilityName")) then
            tableCardStyles[#tableCardStyles+1] = rule
        end
    end

    tableModePanel = gui.Panel{
        classes = { "collapsed", "tableRollCard" },
        styles = ThemeEngine.MergeTokens(tableCardStyles),
        width = "100%",
        height = "auto",
        halign = "center",
        valign = "center",
        flow = "vertical",

        --Title band: the table's name and the close (X), keyed with the "other"
        --action color since a table roll is not an action.
        gui.Panel{
            classes = { "abilityHeadBand", "ms-action-other" },
            m_tableRoll_titleLabel,
            gui.Panel{
                width = "auto",
                height = "auto",
                flow = "horizontal",
                floating = true,
                halign = "right",
                valign = "center",
                m_tableRoll_closeButton,
            },
        },

        --Card body, inset like the ability card's (14px each side).
        gui.Panel{
            width = "100%",
            height = "auto",
            flow = "vertical",
            tmargin = 8,
            bmargin = 8,
            hpad = 14,
            borderBox = true,

            gui.Panel{
                width = "100%-12",
                height = "auto",
                halign = "center",
                flow = "vertical",

                m_tableRoll_choicePanel,

                --The gold roll panel with its "Roll Dice" bookmark tab and the dice.
                gui.Panel{
                    classes = { "tableRollPanel" },
                    width = "100%",
                    height = "auto",
                    flow = "vertical",
                    bgimage = true,

                    gui.Panel{
                        classes = { "tab", "bgAccent", "collapsedWhenRolling" },
                        x = -39,
                        floating = true,
                        valign = "top",
                        halign = "left",
                        height = 176*0.8,
                        width = 33*0.8,
                        bgimage = ActivatedAbility.TabBGImage(),

                        gui.Label{
                            color = "black",
                            width = "auto",
                            height = "auto",
                            fontSize = 22,
                            bold = true,
                            text = "Roll Dice",
                            y = -18,
                            rotate = 90,
                            halign = "center",
                            valign = "center",
                        },
                    },

                    --Real dice rest here; click or drag them to roll. Same cage
                    --setup as the power roll's (see mainPanel above).
                    diceCageCtor{
                        styles = {
                            gui.Style{
                                opacity = 0,
                            },
                        },
                        width = "85%",
                        height = 120,
                        halign = "center",
                        bgimage = true,
                        bgcolor = "white",
                        draggable = true,
                        dragMove = false,

                        children = { DiceFacesPlaceholder() },

                        create = function(element)
                            ---@cast element DicePreview
                            m_tableRoll_cage = element
                            pcall(function() element.dicePreviewScreenBounds = true end)
                            --A table roll shown before this cage was built arms it now.
                            if m_tableRoll_state.active then
                                pcall(function() element:SetAsDicePreviewPanel(true) end)
                                ArmTableDice()
                            end
                        end,

                        destroy = function(element)
                            ---@cast element DicePreview
                            pcall(function() element:SetAsDicePreviewPanel(false) end)
                        end,

                        hover = function(element)
                            ---@cast element DicePreview
                            pcall(function() element:DicePreviewMouseEnter() end)
                        end,

                        dehover = function(element)
                            ---@cast element DicePreview
                            pcall(function() element:DicePreviewMouseLeave() end)
                        end,

                        click = function(element)
                            ---@cast element DicePreview
                            pcall(function() element:DicePreviewClick() end)
                        end,

                        dragging = function(element)
                            ---@cast element DicePreview
                            pcall(function() element:DicePreviewDragThink() end)
                        end,

                        drag = function(element)
                            ---@cast element DicePreview
                            pcall(function() element:DicePreviewDragEnd() end)
                        end,
                    },
                },

                m_tableRoll_formulaLabel,

                gui.Panel{
                    width = "100%",
                    height = "auto",
                    maxHeight = 520,
                    halign = "center",
                    valign = "top",
                    vscroll = true,
                    m_tableRoll_table,
                },

                m_tableRoll_rollButton,
                m_tableRoll_proceedButton,
            },
        },

        diceface = function(element, guid, num)
            if m_tableRoll_state.rolls == nil or m_tableRoll_state.diceFaces == nil then
                return
            end

            m_tableRoll_state.diceFaces[guid] = num
            local total = 0
            for _, roll in ipairs(m_tableRoll_state.rolls) do
                local face = m_tableRoll_state.diceFaces[roll.guid]
                if face == nil then return end
                total = total + face

                if roll.partnerguid ~= nil then
                    local pface = m_tableRoll_state.diceFaces[roll.partnerguid]
                    if pface == nil then return end
                    total = total + pface
                end
            end

            local t = m_tableRoll_state.table
            if t ~= nil then
                total = total + (m_tableRoll_state.rollModifier or 0)
                m_tableRoll_table:FireEvent("previewRoll", t:RowIndexFromDiceResult(total))
            end
        end,
    }

    --The landed dice, drawn in the cage once the roll settles (as the power
    --roll does with ShowDiceFaces).
    local function ShowTableDiceFaces(rollInfo)
        if m_tableRoll_cage == nil or not m_tableRoll_cage.valid then
            return
        end
        local row = RollDiceFaces.Panel(RollDiceFaces.Collect(rollInfo), RollDiceFaces.Style(rollInfo), {
            floating = true,
            height = "100%",
        })
        m_tableRoll_cage.children = { row or DiceFacesPlaceholder() }
    end

    --The dice have been thrown (from the cage or the Roll Dice button).
    local function OnTableRollBegin(rollInfoArg)
        m_tableRoll_state.armed = false
        m_tableRoll_state.hasClosed = true
        m_tableRoll_state.diceFaces = {}
        m_tableRoll_state.rolls = rollInfoArg.rolls
        if not tableModePanel.valid then
            return
        end
        --Once thrown the roll stands: ESC and the X no longer cancel it.
        resultPanel.data.cancelWithdrawn = true
        tableModePanel:SetClassTree("rolling", true)
        for _, roll in ipairs(rollInfoArg.rolls) do
            local events = chat.DiceEvents(roll.guid)
            if events ~= nil then events:Listen(tableModePanel) end
            if roll.partnerguid ~= nil then
                local pe = chat.DiceEvents(roll.partnerguid)
                if pe ~= nil then pe:Listen(tableModePanel) end
            end
        end
    end

    local function OnTableRollComplete(rollInfoArg, rollProperties)
        m_tableRoll_state.lastRollInfo = rollInfoArg
        m_tableRoll_state.lastRollProperties = rollProperties
        --Dialog destroyed mid-roll: SetProceedForRollInfo still hands the result on.
        if tableModePanel.valid then
            tableModePanel:SetClassTree("rolling", false)
            tableModePanel:SetClassTree("finishedRolling", true)
            ShowTableDiceFaces(rollInfoArg)
            --Highlight the result and allow click-to-override, except under
            --Strictly Enforce Rolls, where the dice result stands.
            m_tableRoll_table:FireEvent("completeRollHighlight", rollInfoArg)
            m_tableRoll_table:SetClass("selectable", not m_strictRolls)
        end
        SetProceedForRollInfo(rollInfoArg)
    end

    --The dmhub.Roll arguments for the current table, or nil if there is nothing
    --to roll.
    local function TableRollArgs()
        local options = m_tableRoll_state.options
        local t = m_tableRoll_state.table
        if options == nil or t == nil then return nil end

        local rollFormula = TableRollFormula()
        if rollFormula == nil then return nil end

        local tokenid = nil
        if options.creature ~= nil then
            tokenid = dmhub.LookupTokenId(options.creature)
        end

        local rollProperties = options.rollProperties or RollOnTableProperties.new{
            tableRef = m_tableRoll_state.tableRef,
        }
        rollProperties.tableRef = m_tableRoll_state.tableRef

        return {
            guid = m_tableRoll_state.guid,
            description = string.format("Roll on %s", t.name),
            tokenid = tokenid,
            roll = rollFormula,
            silent = false,
            dmonly = false,
            creature = options.creature,
            properties = rollProperties,
            begin = OnTableRollBegin,
            complete = function(rollInfoArg)
                OnTableRollComplete(rollInfoArg, rollProperties)
            end,
        }
    end

    --Seed resting dice in the cage, armed so a click or drag on them (or the
    --Roll Dice button) throws this table's roll. Re-run whenever the table
    --changes. Not used while an OnBeforeTableRoll hook is installed: that hook
    --may take the roll over (external dice), so the button rolls directly.
    ArmTableDice = function()
        DisarmTableDice()

        local formula = TableRollFormula()
        if m_tableRoll_formulaLabel ~= nil and m_tableRoll_formulaLabel.valid then
            m_tableRoll_formulaLabel.text = formula or ""
        end

        if RollDialog.OnBeforeTableRoll then
            return
        end
        if m_tableRoll_cage == nil or not m_tableRoll_cage.valid or not m_tableRoll_state.active then
            return
        end

        local args = TableRollArgs()
        if args == nil then
            return
        end

        local armId = m_tableRoll_state.armId
        args.preview = true
        args.previewPanel = m_tableRoll_cage
        args.cancel = function()
            if armId == m_tableRoll_state.armId then
                m_tableRoll_state.armed = false
            end
        end
        dmhub.Roll(args)
        m_tableRoll_state.armed = true
    end

    --Roll without the cage's resting dice: the OnBeforeTableRoll hook path, and
    --the fallback when no dice are armed.
    DoTableRoll = function()
        local args = TableRollArgs()
        if args == nil then return end

        DisarmTableDice()
        m_tableRoll_state.diceFaces = {}
        m_tableRoll_state.rolls = nil
        m_tableRoll_state.hasClosed = true

        local t = m_tableRoll_state.table
        ---@cast t -nil
        local rollProperties = args.properties

        --External-mod hook preserved from the legacy modal.
        if RollDialog.OnBeforeTableRoll then
            local hookResult = RollDialog.OnBeforeTableRoll({
                roll = args.roll,
                description = args.description,
                creature = args.creature,
                tokenid = args.tokenid,
                properties = rollProperties,
                tableRef = m_tableRoll_state.tableRef,
                tableName = t.name,
                guid = m_tableRoll_state.guid,
                completeWithResult = function(total)
                    local syntheticRollInfo = {
                        total = total,
                        boons = 0,
                        banes = 0,
                        rolls = {},
                        properties = rollProperties,
                    }
                    OnTableRollComplete(syntheticRollInfo, rollProperties)
                end,
            })
            if hookResult == "intercept" then
                --The hook rolls elsewhere; hide the button so it is not pressed twice.
                if m_tableRoll_rollButton.valid then
                    m_tableRoll_rollButton:SetClass("collapsed", true)
                end
                chat.PreviewChat('')
                return
            end
        end

        dmhub.Roll(args)

        chat.PreviewChat('')
    end

    local function ShowTableDialog(options)
        m_tableRoll_state.active = true
        m_tableRoll_state.options = options
        m_tableRoll_state.guid = dmhub.GenerateGuid()
        m_tableRoll_state.tableRef = options.tableRef
        m_tableRoll_state.table = options.tableRef:GetTable()
        m_tableRoll_state.hasClosed = false
        m_tableRoll_state.diceFaces = nil
        m_tableRoll_state.rolls = nil
        m_tableRoll_state.lastRollInfo = nil
        m_tableRoll_state.lastRollProperties = nil
        m_tableRoll_table:SetClass("selectable", false)
        resultPanel.data.cancelWithdrawn = false

        --Outer-closure cancelRoll is read by CancelTableRoll.
        cancelRoll = options.cancelRoll

        resultPanel:SetClassTree("rolling", false)
        resultPanel:SetClassTree("finishedRolling", false)
        resultPanel:SetClassTree("rollPending", false)
        ClearDiceFaces()
        if m_tableRoll_cage ~= nil and m_tableRoll_cage.valid then
            m_tableRoll_cage.children = { DiceFacesPlaceholder() }
        end

        mainPanel:SetClass("collapsed", true)
        tableModePanel:SetClass("collapsed", false)

        --Mounted in an ability card (rather than the standalone host) the card
        --already has the frame and title, so drop ours.
        local inAbilityCard = CharacterPanel ~= nil and CharacterPanel.FindEmbeddedRollDialog ~= nil
            and CharacterPanel.FindEmbeddedRollDialog() == resultPanel
        tableModePanel:SetClassTree("inAbilityCard", inAbilityCard)

        if not inAbilityCard then
            --Ability-card width, on the card's right-hand spot (the standalone
            --host is wider and shares the ability sidebar's right margin).
            resultPanel.width = 360
            resultPanel.selfStyle.halign = "right"
        end

        local t = m_tableRoll_state.table
        if t ~= nil then
            m_tableRoll_titleLabel.text = string.format("<b>%s</b>", t.name)
        else
            m_tableRoll_titleLabel.text = "<b>Roll on Table</b>"
        end

        m_tableRoll_rollButton:SetClass("collapsed", false)
        m_tableRoll_proceedButton:SetClass("collapsed", true)
        m_tableRoll_proceedButton.data.onclick = nil

        --The cage takes the dice from here on (see m_tableRoll_cage).
        if m_tableRoll_cage ~= nil and m_tableRoll_cage.valid then
            pcall(function() m_tableRoll_cage:SetAsDicePreviewPanel(true) end)
        end

        --Choice tables populate their rows via the choice picker's first-pick
        --callback (which also arms the dice); non-choice tables need a direct
        --populate.
        m_tableRoll_choicePanel:FireEvent("initChoices")
        if t == nil or not t:IsChoice() then
            PopulateTableRollRows()
            ArmTableDice()
        end

        --A roll the Monster AI plays (aiRoll, see ShowDialog) or one for a token
        --the AI controls: pick the choice, throw the dice, and Proceed with no
        --click. MonsterAI.ChooseTableRow picks a choice table's row (nil = the
        --first); the Hero AI answers it for the Conduit's prayer.
        local creatureForAI = options.creature
        m_tableRoll_state.aiDriven = options.aiRoll == true
            or (creatureForAI ~= nil and creatureForAI:IsAIControlled())
        if m_tableRoll_state.aiDriven then
            if t ~= nil and t:IsChoice() then
                local monsterAI = rawget(_G, "MonsterAI")
                local chooser = monsterAI ~= nil and rawget(monsterAI, "ChooseTableRow") or nil
                local rowIndex = nil
                if chooser ~= nil then
                    local ok, result = pcall(chooser, creatureForAI, t)
                    if ok then
                        rowIndex = tonumber(result)
                    end
                end
                local choice = rowIndex ~= nil and m_tableRoll_choicePanel.children[rowIndex] or nil
                if choice ~= nil then
                    ChoicePanelPress(choice)
                end
            end
            local guid = m_tableRoll_state.guid
            dmhub.Schedule(0.1, function()
                if m_tableRoll_rollButton.valid and m_tableRoll_state.guid == guid and not m_tableRoll_state.hasClosed then
                    m_tableRoll_rollButton:FireEvent("press")
                end
            end)
        end

        resultPanel:SetClass("hidden", false)
        --See the note on the same call in ShowDialog: a table roll mounted in the
        --ability card has to reveal that card too.
        if CharacterPanel ~= nil and CharacterPanel.RevealAbilityCard ~= nil then
            CharacterPanel.RevealAbilityCard(resultPanel)
        end
        OnShowTable()
        gui.SetFocus(m_tableRoll_rollButton)

        return m_tableRoll_state.guid
    end

    resultPanel = gui.Panel {
        classes = { 'hidden', "embeddedRollDialog" },
        width = 340,
        height = "auto",
        halign = "center",
        valign = "center",

        styles = styles,

        captureEscape = true,
        escapePriority = EscapePriority.EXIT_ROLL_DIALOG,

        mainPanel,
        tableModePanel,
        phoneNoticePanel,

        data = {

            rollid = nil,

            coroutineOwner = nil,

            --stacked: a trigger interrupted another roll and this dialog sits on top
            --of it. suspended: this is the interrupted dialog, hidden underneath.
            stacked = false,
            suspended = false,

            --Called when the stacked trigger roll over this dialog is gone. Pull the
            --live state of every trigger we offered first, and hold off re-sending
            --our copies for the usual interval, so changes made while we were
            --frozen (a trigger switching itself off) are not overwritten.
            Resume = function()
                if m_openedTriggers ~= nil then
                    for _, trigger in pairs(m_openedTriggers) do
                        trigger._tmp_refreshTime = dmhub.Time()
                    end
                end
                if triggersContainer.valid then
                    triggersContainer:FireEvent("charactersUpdated")
                end
            end,

            --True while a trigger this dialog offered, owned by the creature with
            --this charid, is accepted and still resolving its before-action (a free
            --strike, or Parry's shift).
            ResolvingTriggerOwnedBy = function(charid)
                if m_openedTriggers == nil or charid == nil then
                    return false
                end
                for _, trigger in pairs(m_openedTriggers) do
                    if trigger._tmp_tokenid == charid then
                        local token = dmhub.GetTokenById(charid)
                        local live = token ~= nil and token.properties:GetAvailableTriggers() or nil
                        local liveTrigger = live ~= nil and live[trigger.id] or nil
                        if liveTrigger ~= nil and liveTrigger.resolving then
                            return true
                        end
                    end
                end
                return false
            end,

            UpdateArrowLabels = function()
                UpdateArrowLabelsWithTierResults()
            end,

            ShowDialog = function(options)
                if not resultPanel.valid then
                    return
                end
                m_phoneInputsSeen = {}
                m_phoneRerollDice = nil
                m_acceptBound = false
                m_phoneDriven = false
                m_phoneOverridden = false
                SetPhoneView(false)

                print("RollDialog:: SHOW", options)

                --if we are using an ability and we have cast info and it is the creature
                --taking this roll then record any resources they've committed to using.
                if options.creature ~= nil then
                    local castInfo = ActivatedAbility.CurrentCastInfo()
                    if castInfo ~= nil and dmhub.LookupTokenId(options.creature) == castInfo.casterToken.charid then
                        options.expectedCostOfCurrentCast = options.expectedCostOfCurrentCast or
                        ActivatedAbility.ExpectedResourceConsumptionFromCurrentCast()
                    end
                end

                --While the Monster AI runs it plays every Director-run creature, so
                --their rolls (a Loyalty Collar exploding on a hero's turn) roll and
                --accept on their own. rawget: the Monster AI module may not be loaded.
                if options.aiRoll == nil and options.creature ~= nil then
                    local monsterAI = rawget(_G, "MonsterAI")
                    local rollsForCreature = monsterAI ~= nil and rawget(monsterAI, "RollsForCreature") or nil
                    if rollsForCreature ~= nil and rollsForCreature(options.creature) then
                        options.aiRoll = true
                    end
                end

                if coroutine.GetCurrentId() ~= nil then
                    if resultPanel.data.coroutineOwner == nil then
                        resultPanel.data.coroutineOwner = coroutine.GetCurrentId()
                    else
                        while resultPanel.valid and resultPanel.data.coroutineOwner ~= coroutine.GetCurrentId() and coroutine.IsCoroutineWithIdStillRunning(resultPanel.data.coroutineOwner) do
                            coroutine.yield(0.01)
                        end

                        if resultPanel.valid then
                            resultPanel.data.coroutineOwner = coroutine.GetCurrentId()
                        end
                    end
                end

                --Set before the delay below, so the card's close (X) is not
                --shown while a roll that cannot be cancelled waits to appear.
                if options.noCancel == true then
                    resultPanel.data.cancelWithdrawn = true
                end

                if options.delay ~= nil then
                    local a, b = coroutine.running()
                    local delay = options.delay

                    if dmhub.inCoroutine then
                        local t = dmhub.Time()
                        while dmhub.Time() < t + delay do
                            coroutine.yield(0.02)
                        end
                    else

                        local optionsCopy = {}
                        for k, v in pairs(options) do
                            optionsCopy[k] = v
                        end

                        optionsCopy.rollid = dmhub.GenerateGuid()
                        optionsCopy.delay = nil

                        dmhub.Schedule(delay, function()
                            if resultPanel.valid then
                                resultPanel.data.ShowDialog(optionsCopy)
                            end
                        end)


                        return optionsCopy.rollid
                    end
                end

                print("RollDialog:: inCoroutine", dmhub.inCoroutine)
                if dmhub.inCoroutine then
                    while true do
                        if resultPanel == nil or (not resultPanel.valid) then
                            return
                        end
                        if resultPanel:HasClass("hidden") then
                            break
                        end
                        coroutine.yield(0.02)
                    end
                elseif not resultPanel:HasClass("hidden") then
                    local rollid = dmhub.GenerateGuid()
                    --not in a coroutine so just reschedule this.
                    dmhub.Schedule(1.0, function()
                        if resultPanel.valid then
                            local optionsCopy = {}
                            for k, v in pairs(options) do
                                optionsCopy[k] = v
                            end

                            optionsCopy.rollid = rollid

                            resultPanel.data.ShowDialog(optionsCopy)
                        end
                    end)

                    return rollid
                end

                m_rollInfo = nil

                print("RollDialog:: deterministic =", dmhub.IsRollDeterministic(options.roll), "from", options.roll)
                if options.skipDeterministic and dmhub.IsRollDeterministic(options.roll) then
                    --this is a quick, happy path that we try to take if the roll is deterministic and we don't need to show the dialog.
                    --This is used to avoid the significant performance cost of creating the UI elements.
                    print("RollDialog:: RESOLVING DETERMINISTIC...")

                    local activeModifiers = false
                    for _, mod in ipairs(options.modifiers or {}) do
                        if mod.modifier then
                            local ischecked = false
                            local force = mod.modifier:try_get("force", false)
                            if force then
                                ischecked = true
                            elseif mod.hint ~= nil then
                                ischecked = mod.hint.result
                            end

                            if ischecked then
                                activeModifiers = true
                                break
                            end
                        end
                    end

                    if not activeModifiers then
                        local guid = dmhub.GenerateGuid()

                        local tokenid = nil
                        if options.creature ~= nil then
                            --options.creature, not the creature upvalue: that is only
                            --assigned further down and still holds the previous roll's.
                            tokenid = dmhub.LookupTokenId(options.creature)
                        end

                        --insert the castid into this roll so that we know
                        --which cast this roll is associated with.
                        if m_symbols ~= nil and options.rollProperties then
                            options.rollProperties.castid = m_symbols.castid
                        end

                        --we take care not to call something that could yield in the complete() function.
                        --Instead call it after.
                        local rollInfo = nil
                        dmhub.Roll {
                            guid = guid,
                            description = options.description,
                            tokenid = tokenid,
                            silent = true,
                            instant = true,
                            roll = options.roll,
                            creature = options.creature,
                            properties = options.rollProperties,
                            complete = function(rollInfoArg)
                                rollInfo = rollInfoArg
                            end
                        }

                        RelinquishPanel()

                        print("INVOKE:: DETERMINISTIC ROLL COMPLETE", rollInfo)
                        if rollInfo ~= nil and options.completeRoll ~= nil then
                            print("INVOKE:: CALLING COMPLETE ROLL")
                            options.completeRoll(rollInfo)
                        end

                        return guid
                    end
                end

                if options.tableRef ~= nil then
                    return ShowTableDialog(options)
                end

                showDialogDuringRoll = options.showDialogDuringRoll

                --ensure these buttons are shown when showing the dialog.
                resultPanel:SetClassTree("rolling", false)
                resultPanel:SetClassTree("finishedRolling", false)
                resultPanel:SetClassTree("rollPending", false)
                ClearDiceFaces()

                if options.PopulateTable ~= nil then
                    m_tableContainer:SetClass("collapsed", false)
                    options.PopulateTable(m_tableContainer)
                else
                    m_tableContainer:SetClass("collapsed", true)
                end

                if options.PopulateCustom ~= nil then
                    m_rollResults:SetClass("collapsed", false)
                    options.PopulateCustom(m_customContainer, options.creature, options)
                else
                    m_rollResults:SetClass("collapsed", true)
                end

                rollDiceButton.hasFocus = true

                m_symbols = options.symbols
                m_rollNonDiceModifier = nil
                m_rerolling = false

                resultPanel.data.rollid = options.rollid or dmhub.GenerateGuid()
                rollIsSilent = false
                delayRoll = 0

                local richStatus = "Rolling dice"
                if options.type == "ability_power_roll" then
                    if options.ability ~= nil then
                        richStatus = string.format("Rolling power for %s", options.ability.name)
                    else
                        richStatus = "Rolling power"
                    end
                elseif options.title then
                    richStatus = string.format("Rolling %s", options.title)
                end

                if resultPanel:HasClass('hidden') then
                    resultPanel:SetClass('hidden', false)
                    OnShow(richStatus)
                end

                --The ability card hosting this dialog may have been built invisible
                --(CharacterPanel.AcquireAbilityRollDialog); this is the moment a roll
                --is definitely going to be seen, so it is safe to fade the card in.
                if CharacterPanel ~= nil and CharacterPanel.RevealAbilityCard ~= nil then
                    CharacterPanel.RevealAbilityCard(resultPanel)
                end

                if not options.nofadein then
                    resultPanel:PulseClass("fadein")
                end

                m_options = options

                --A reused dialog must not carry the last roll's cost hold or warning over;
                --RecalculateMultiTargets below decides them again for this roll.
                m_costGate.blocked = false
                m_costGate.warning = false
                m_costGate.acceptHeld = false
                m_costGate.cancelled = false
                m_costGate.fewestBanes = nil
                if m_costGate.acceptShown then
                    m_costGate.acceptShown = false
                    proceedAfterRollButton.text = g_acceptResultText
                end

                --this dialog is reused: a fresh roll can be backed out of
                --until its dice are thrown (see submit), unless it was shown
                --with noCancel.
                resultPanel.data.cancelWithdrawn = options.noCancel == true

                targetHints = options.targetHints

                rollType = options.type
                rollSubtype = options.subtype
                rollProperties = options.rollProperties

                creature = options.creature
                targetCreature = options.targetCreature
                m_multitargets = options.multitargets
                m_CalculateMultiTargets = options.CalculateMultiTargets
                m_triggerUseOrder = {}
                m_triggerUseCount = 0

                --How this roll is allowed to be re-rolled: the roll's own
                --`rerollRule`, else the game system's default for a roll of
                --this kind, else nil for the plain unlimited Re-roll button.
                m_rerollRule = RollDialog.ResolveRerollRule(options)
                m_rerollsUsed = 0
                m_rerollGhost = nil
                m_pingSince = dmhub.serverTime
                m_pingSeen = {}
                rollAgainButton:FireEvent("refreshRerollRule")
                --this dialog is reused: re-check the Intel button for the new roll's type.
                intelRerollButton:FireEvent("refreshIntel")


                rollInput:SetClass("manualEdit", false)

                rollAllPrompts = options.rollAllPrompts
                if options.numPrompts ~= nil and options.numPrompts > 1 and rollAllPrompts ~= nil then
                    rollAllPromptsCheck.value = true
                    rollAllPromptsCheck.data.SetText(string.format("Roll all %d prompts", options.numPrompts))
                    rollAllPromptsCheck:SetClass("collapsed", false)
                else
                    rollAllPromptsCheck.value = false
                    rollAllPromptsCheck:SetClass("collapsed", true)
                end
                rollActive = options.rollActive
                beginRoll = options.beginRoll
                completeRoll = options.completeRoll
                cancelRoll = options.cancelRoll

                m_boons = 0

                --Dice override: an activated dice slot matching this roll, or the
                --rolled token's own customized dice. Always called -- a nil result
                --clears any override left over from an earlier roll -- and before
                --CalculateRollText below so the dialog's preview cage already spawns
                --with the right dice.
                SetRollDiceOverride(ComputeRollDiceOverride(creature, rollProperties))

                resultPanel:FireEventTree('prepare', options)

                baseRoll = options.roll
                CalculateRollText()

                RecalculateMultiTargets()

                --Monster-AI-driven roll: the AI rolls and accepts the result
                --itself, so suppress the controls a human would have driven it
                --with (see the "hideWhenAI" style rule) and the tier rows'
                --click-to-override affordance (read off this class by the power
                --table rows in ActivatedAbilityPowerRollBehavior).
                --SetClassTree, not SetClass: the custom result panel populated by
                --options.PopulateCustom above tests for it on its own rows.
                resultPanel:SetClassTree("aiDriven", (creature ~= nil and creature:IsAIControlled()) or options.aiRoll == true)

                if options.skipDeterministic and dmhub.IsRollDeterministic(rollInput.text) and dmhub.IsRollDeterministic(options.roll) then
                    rollIsSilent = true
                    if options.delayInstant ~= nil then
                        delayRoll = options.delayInstant
                    end
                    rollDiceButton:FireEventTree("press")
                elseif options.autoroll == true or dmhub.GetSettingValue("autorollall") or options.aiRoll or (options.creature ~= nil and options.creature:IsAIControlled()) then
                    if options.delayInstant ~= nil then
                        delayRoll = options.delayInstant or 0
                    else
                        delayRoll = 0
                    end

                    --TODO: Work out why this small delay seems necessary. The dice rolls are really funky/physics is weird if we don't have it.
                    local delay = 0.1
                    if options.creature ~= nil and options.creature:IsAIControlled() then
                        --delay = 3.0
                    end
                    dmhub.Schedule(delay, function()
                        rollDiceButton:FireEventTree("press")
                    end)
                elseif options.autoroll == "cancel" then
                    CancelRollDialog()
                elseif options.autoroll ~= nil then
                    local autoroll = dmhub.GetSettingValue(string.format("%s:autoroll", options.autoroll.id))

                    if autoroll then
                        rollDiceButton:FireEventTree("press")
                    end
                else
                    autoRollId = nil
                end

                return resultPanel.data.rollid
            end,

            IsShown = function()
                return not resultPanel:HasClass('hidden')
            end,

            Cancel = function()
                --A table roll has its own cancel: CancelRollDialog would pop a
                --chat.events level table mode never pushed, and miss its cage.
                if m_tableRoll_state.active then
                    CancelTableRoll()
                    return
                end
                CancelRollDialog()
            end,
        },

        events = {
            create = function(element)
                --element.data.hideactionbar = dmhub.GetSettingValue("hideactionbar")
                --dmhub.SetSettingValue("hideactionbar", true)
            end,
            destroy = function(element)
                --dmhub.SetSettingValue("hideactionbar", element.data.hideactionbar)

                --Backstop: never let a dice override outlive the dialog that set it
                --(the complete/cancel paths normally clear it).
                SetRollDiceOverride(nil)

                --DIAG: the embedded roll dialog has been seen to vanish mid-roll,
                --leaving orphaned, unresponsive preview dice. Log the Lua call
                --path that tore the panel down so the destroyer can be pinned.
                --Pairs with the OnShow/OnHide "RICH:: Push/Pop" traces: a DESTROY
                --with wasShown=true and no preceding Pop means the dialog was
                --torn down out from under an active roll. Safe to keep.
                local shown = element.data ~= nil and element.data.IsShown ~= nil and element.data.IsShown()
                local castco = element.data ~= nil and element.data.castCoroutine
                print(string.format("RollDialog:: DESTROY castCoroutine=%s wasShown=%s\n%s",
                    tostring(castco), tostring(shown), debug.traceback()))

                --Backstop for that exact failure: if the dialog is torn down while its
                --unsubmitted preview dice are still armed (destroy-while-shown -- e.g. the
                --cast/invoke coroutine was cancelled and destroyed the panel WITHOUT going
                --through CancelRollDialog), the preview dice are orphaned. They pin the
                --transient __previewdice=true, which locks the action bar in preview-dice
                --mode for the REST OF THE SESSION with no error and no player recovery
                --(report 53GJ582S: a cancelled "Aspect of the Wild" invoke destroyed this
                --dialog mid-preview and stranded __previewdice=true for ~17000 log lines).
                --Mirror CancelRollDialog's clear so NO teardown path can leak preview dice.
                --Gated on __previewdice so a normal completed-roll teardown (dice already
                --consumed) is a no-op. SCOPED to this dialog's own cage first so the Dice
                --dock's tile dice survive; the global fallback only runs on an old binary
                --that lacks CancelDicePreviewRoll (a dead bar is worse than a dock rebuild).
                if dmhub.GetSettingValue("__previewdice") then
                    local cleared = false
                    if m_diceCagePanel ~= nil and m_diceCagePanel.valid then
                        cleared = pcall(function() m_diceCagePanel:CancelDicePreviewRoll() end)
                    end
                    if not cleared then
                        dmhub.CancelCurrentRoll()
                    end
                end

                --Destroyed without OnHide: release this dialog's place in the shown
                --count, or the stranded-dice clear would never run again this session.
                if m_shown > 0 then
                    while m_shown > 0 do
                        m_shown = m_shown - 1
                        RollDialog.NoteHidden()
                    end
                    RollDialog.ClearStrandedPreviewDice()
                end

                --Backstop: if this dialog dies mid-roll, the cast that normally
                --removes the targeting arrows can get stuck waiting forever, so
                --remove them here too. Destroying twice is safe.
                if m_options ~= nil and m_options.markLineOfSight ~= nil then
                    local marks = m_options.markLineOfSight
                    if type(marks) ~= "table" then
                        marks = {marks}
                    end
                    for _, mark in pairs(marks) do
                        pcall(function() mark:DestroyLineOfSight() end)
                    end
                end
            end,
            broadcastDialogState = function(element)
                BroadcastDialogState()
            end,
            escape = function(element)
                --ESC is the keyboard twin of the card's close (X); under
                --"Strictly Enforce Rolls" both are withdrawn once the cast has
                --committed to paying. data.Cancel itself stays unguarded --
                --system teardown paths call it directly.
                if not RollDialogCancelOffered(element) then
                    return
                end
                --Hidden under a stacked trigger roll: ESC belongs to that one.
                if element.data.suspended then
                    return
                end
                element.data.Cancel()
            end,
            submit = function(element)
                --A held roll cannot be thrown, from the cage or by autoroll: cancel the cast unpaid.
                if m_costGate.blocked then
                    element.data.Cancel()
                    return
                end
                --The dice are being thrown (Roll Dice and a hurl from the cage
                --both land here). A roll that must stand once thrown loses its
                --close (X) and ESC now (RollDialogCancelOffered), so a landed
                --result can only be accepted. A Monster AI roll always stands
                --once thrown: cancelling it aborted the cast unpaid and the AI
                --cast again with fresh dice, a free reroll (6JTC7RYJ).
                --Under "Strictly Enforce Rolls" every roll stands once thrown:
                --Turn History will not rewind past a dice roll, so a cancel
                --threw the result away for good (N79Z7Q5Y lost a Ferocity roll).
                local aiDriven = (creature ~= nil and creature:IsAIControlled()) or (m_options ~= nil and m_options.aiRoll == true)
                if (m_options ~= nil and m_options.noCancelOnceThrown) or aiDriven or StrictRollsEnforced() then
                    resultPanel.data.cancelWithdrawn = true
                end

                if not rollInput:HasClass("manualEdit") then
                    RecalculateMultiTargets()
                end

                RemoveTargetHints()

                local showingDialog = showDialogDuringRoll

                --A ticked "Roll Twice, Keep Best" option (Expert Artisan): a roll that
                --closes once thrown is thrown again after it lands, and the higher
                --total is handed on. A roll that stays open for Accept rolls once.
                local rollTwiceName = nil
                if not showingDialog then
                    for _, entry in ipairs(GetEnabledModifiers()) do
                        if entry.modifier ~= nil and entry.modifier:try_get("modtype", "none") == "rolltwice" then
                            rollTwiceName = entry.modifier:try_get("name", "")
                            break
                        end
                    end
                end

                local completeFunction

                if showingDialog then
                    resultPanel:SetClassTree("rolling", true)
                    resultPanel:SetClassTree("finishedRolling", false)
                    ClearDiceFaces()
                    --the dice are thrown: a cost warning ("or 2 with an edge") no longer applies.
                    m_costGate.Recompute()
                    g_rollHolders[resultPanel] = true
                    BroadcastDialogState()


                    proceedAfterRollButton.events.press = function()
                        if m_costGate.CancelIfAcceptHeld() then
                            return
                        end
                        resultPanel:SetClass('hidden', true)
                        RelinquishPanel()
                        showingDialog = false
                    end

                    --aiRoll: a roll the running Monster AI plays (see ShowDialog)
                    --waits out hero triggers and proceeds the same way.
                    local aiProceeds = (creature ~= nil and creature:IsAIControlled()) or (m_options ~= nil and m_options.aiRoll == true)
                    print("AI:: SETTING UP EVENT", aiProceeds)
                    if aiProceeds then
                        --An AI roller's surges, chosen by CharacterPanel.aiSurgeChooser (set by
                        --Hero AI) once the dice and triggers have settled, just before the roll
                        --is accepted. Applied through ApplyPhoneInput, so the dialog's own surge
                        --rules (availability, per-roll cap, damage-only) decide.
                        local function SpendAISurges()
                            local chooser = rawget(CharacterPanel, "aiSurgeChooser")
                            if chooser == nil or creature == nil or not m_surgeDamageAllowed or m_rollInfo == nil
                                or rollProperties == nil or rollProperties.typeName ~= "RollPropertiesPowerTable" then
                                return
                            end
                            local multi = m_multitargets ~= nil and #m_multitargets > 1
                            local rows = {}
                            local function AddRow(key, target, token)
                                if token == nil or not token.valid then
                                    return
                                end
                                local roll = EffectiveRollForTarget(target)
                                local props = (target ~= nil and target.rollProperties) or rollProperties
                                local tiers = props ~= nil and props:try_get("tiers") or nil
                                if roll ~= nil and tiers ~= nil then
                                    rows[#rows+1] = {key = key, token = token, tierText = tiers[RollUtils.DiceResultToTier(roll)]}
                                end
                            end
                            if multi then
                                for i, target in ipairs(m_multitargets or {}) do
                                    AddRow(i, target, target.token)
                                end
                            else
                                local target = m_multitargets ~= nil and m_multitargets[1] or nil
                                local token = target ~= nil and target.token or nil
                                if token == nil and targetCreature ~= nil then
                                    token = dmhub.LookupToken(targetCreature)
                                end
                                AddRow(nil, target, token)
                            end
                            if #rows == 0 then
                                return
                            end
                            local ok, choice = pcall(chooser, creature, rows, {
                                available = creature:GetAvailableSurges() + rollProperties:try_get("surges", 0),
                                maxPerTarget = creature:GetMaxSurgeCount(),
                                surgeDamage = creature:HighestCharacteristic(),
                            })
                            if not ok then
                                print("AI:: aiSurgeChooser failed:", choice)
                                return
                            end
                            for _, row in ipairs(rows) do
                                local count = type(choice) == "table" and tonumber(choice[row.key or 0]) or nil
                                if count ~= nil and count > 0 then
                                    ApplyPhoneInput{op = "surges", key = row.key, value = count}
                                end
                            end
                        end

                        local TryToProceed
                        local m_timerState = nil
                        --wait state for an accepted trigger whose before-action
                        --(e.g. Vanguard's Parry shift) is still resolving on the
                        --owner's client. Separate from m_timerState so the decision
                        --window and the resolution wait each get their own clock.
                        local m_resolveState = nil


                        TryToProceed = function()
                            if resultPanel.valid and showingDialog then

                                local tokens = dmhub.allTokens
                                local haveTriggers = false
                                local resolvingTrigger = nil
                                local resolvingToken = nil


                                for _,tok in ipairs(tokens) do
                                    if tok.playerControlled then
                                        --include dismissed records: an accepted trigger-before
                                        --trigger is dismissed from the panel but still resolving.
                                        local triggers = tok.properties:GetAvailableTriggers()
                                        for _,trigger in pairs(triggers or {}) do
                                            if trigger.powerRollModifier then
                                                if trigger.resolving then
                                                    resolvingTrigger = trigger
                                                    resolvingToken = tok
                                                elseif not trigger.dismissed and not trigger.triggered then
                                                    --an activated trigger is answered: once every
                                                    --prompt is activated or dismissed the roll goes on.
                                                    haveTriggers = true
                                                end
                                            end
                                        end
                                    end
                                end

                                --check to make sure we don't need to reroll.
                                if (not haveTriggers) and resolvingTrigger == nil then
                                    triggersContainer:FireEvent("charactersUpdated")
                                    CalculateRollText()
                                    local rerolling = RecalculateMultiTargets()
                                    if rerolling then
                                        --we need to reroll.
                                        dmhub.Schedule(3.0, function()
                                            TryToProceed()
                                        end)
                                        return
                                    end
                                end


                                if resolvingTrigger ~= nil and (m_resolveState == nil or (dmhub.Time() < m_resolveState.expire) or m_resolveState.paused) then
                                    --hold the roll while the accepted trigger's before-action
                                    --plays out, so it lands before damage and forced movement.
                                    --A 30s clock backstops a player who never finishes it; the
                                    --Director can click the dice to pause or push through.
                                    local t = dmhub.Time()
                                    if m_resolveState == nil then
                                        --set together with resolvingTrigger, checked above.
                                        ---@cast resolvingToken -nil
                                        local ownerName = resolvingToken.name
                                        if ownerName == nil or ownerName == "" then
                                            ownerName = "a player"
                                        end
                                        local triggerName = nil
                                        if resolvingTrigger.powerRollModifier then
                                            triggerName = resolvingTrigger.powerRollModifier:try_get("name")
                                        end
                                        local waitText
                                        if triggerName ~= nil and triggerName ~= "" then
                                            waitText = string.format("Waiting for %s's %s trigger...", ownerName, triggerName)
                                        else
                                            waitText = string.format("Waiting for %s's trigger...", ownerName)
                                        end
                                        m_resolveState = {
                                            start = t,
                                            current = t,
                                            expire = t + 30,
                                            text = waitText .. " Click to pause.",
                                            callback = function()
                                                if m_resolveState ~= nil then
                                                    if m_resolveState.paused then
                                                        UpdateTriggerReactionPanel(nil)
                                                        if proceedAfterRollButton.valid then
                                                            SpendAISurges()
                                                            proceedAfterRollButton:FireEventTree("press")
                                                        end
                                                        return
                                                    else
                                                        m_resolveState.text = waitText .. " Click to proceed."
                                                        m_resolveState.paused = true
                                                        UpdateTriggerReactionPanel(m_resolveState)
                                                    end
                                                end
                                            end,
                                        }
                                    end

                                    m_resolveState.current = t
                                    UpdateAITriggerHint(nil)
                                    UpdateTriggerReactionPanel(m_resolveState)
                                    dmhub.Schedule(0.2, function()
                                        TryToProceed()
                                    end)
                                    return
                                elseif m_resolveState ~= nil and resolvingTrigger == nil then
                                    --the before-action finished (or was cancelled): drop the
                                    --wait state so a later one starts a fresh clock, and fall
                                    --through to the normal decision below.
                                    m_resolveState = nil
                                end

                                if haveTriggers and (m_timerState == nil or (dmhub.Time() < m_timerState.expire) or m_timerState.paused) then
                                    local t = dmhub.Time()
                                    if m_timerState == nil then
                                        print("AI:: SET TIMER STATE")
                                        --Shown as a Tip banner notice with a "Dismiss Triggers" button (see
                                        --UpdateAITriggerHint). Encounter of the Week: no countdown, the roll
                                        --waits until the heroes act or someone dismisses. Elsewhere the roll
                                        --proceeds after 5s. pcall-guarded: the EotW codemod may not be loaded.
                                        local eotw = false
                                        pcall(function() eotw = EncounterOfTheWeekGame.IsEotwGame() end)
                                        m_timerState = {
                                            start = t,
                                            expire = t + 5,
                                            paused = eotw or nil,
                                            callback = function()
                                                UpdateAITriggerHint(nil)
                                                if proceedAfterRollButton.valid then
                                                    SpendAISurges()
                                                    proceedAfterRollButton:FireEventTree("press")
                                                end
                                            end,
                                        }
                                    end

                                    local hintText = "Triggers available."
                                    if not m_timerState.paused then
                                        hintText = string.format("Triggers available. Proceeding in %ds.", math.max(1, math.ceil(m_timerState.expire - t)))
                                    end
                                    UpdateAITriggerHint{ text = hintText, callback = m_timerState.callback }
                                    dmhub.Schedule(0.2, function()
                                        TryToProceed()
                                    end)
                                else
                                    UpdateTriggerReactionPanel(nil)
                                    UpdateAITriggerHint(nil)
                                    SpendAISurges()
                                    proceedAfterRollButton:FireEventTree("press")
                                end
                            end
                        end
                        --AI controlled creature, we auto-press the proceed button after a short delay.
                        dmhub.Schedule(3.0, function()
                            TryToProceed()
                        end)
                    end
                else
                    resultPanel:SetClass('hidden', true)
                    RelinquishPanel()
                end

                OnHide()

                local rollVisibility = GetRollVisibility()
                --a roll that demands the Dice Tower (options.dicetower, e.g. a requested
                --roll with Dice Tower ticked) goes there whatever the roller's own setting.
                local dicetower = rollVisibility == "dicetower" or (m_options ~= nil and m_options.dicetower == true)
                local dmonly = rollVisibility == "dm" and not dicetower
                local instant = false

                NotifyRollAllPrompts()

                --we must save off anything from the surrounding scope since this dialog might be reused after this.
                local activeRollFn = rollActive
                local beginRollFn = beginRoll
                local completeRollFn = completeRoll
                local creatureUsed = creature
                local modifiersUsed = DeepCopy(m_activeModifiers)
                local multitargetsUsed = m_multitargets

                local tokenid = nil

                if creature ~= nil then
                    tokenid = dmhub.LookupTokenId(creature)
                end

                rollProperties = rollProperties or RollProperties.new {}

                completeFunction = function(rollInfo)
                    --The roll is accepted and done with the dice: release any dice
                    --override. (Re-rolls and triggers happen before this; a follow-up
                    --roll re-resolves in ShowDialog.)
                    SetRollDiceOverride(nil)

                    -- After-roll choices are not present when the dice are
                    -- submitted. Snapshot again at acceptance so single-target
                    -- costs and triggers include the accepted choices.
                    modifiersUsed = DeepCopy(m_activeModifiers)

                    local resourceConsumed = false

                    local surgesUsed = 0

                    local surgesNote = nil

                    local freeSurgeNotes = {}

                    local triggerCostsPaid = {}

                    local modifiersAccountedFor = {}

                    local consumeOnceModifiers = {}

                    if multitargetsUsed ~= nil then
                        for i, target in ipairs(multitargetsUsed) do
                            for j, trigger in ipairs(target.triggers or {}) do
                                if trigger.triggered and trigger.modifier.powerRollModifier:try_get("changeTarget") and type(trigger.retargetid) == "string" and m_symbols ~= nil and m_symbols.cast ~= nil and not IsOtherStrikeTarget(multitargetsUsed, trigger.retargetid, target) then
                                    --an "all" retarget is usually already recorded live
                                    --(SyncLiveRetargets), which also swapped this row to
                                    --the new target; record from the original target.
                                    local fromid = target.originalid or target.token.charid
                                    local retargetType = trigger.modifier.powerRollModifier:try_get("changeTargetEffect", "all")
                                    if not m_symbols.cast:HasRetarget(fromid, trigger.retargetid, retargetType) then
                                        m_symbols.cast:RecordRetarget { casterid = trigger.charid, tokenid = fromid, retargetid = trigger.retargetid, retargetType = retargetType }
                                    end
                                end
                            end

                            local thisTargetSurgesUsed = 0
                            local thisTargetSurgesGained = 0
                            local thisTargetNonWastedSurgesGained = 0

                            if target.rollProperties ~= nil then
                                thisTargetSurgesGained = target.rollProperties:try_get("surges", 0)
                                thisTargetNonWastedSurgesGained = target.rollProperties:try_get("nonwastedSurges", 0)
                            end

                            if target.surges ~= nil and target.surges > 0 then
                                thisTargetSurgesUsed = target.surges
                            end


                            thisTargetSurgesUsed = thisTargetSurgesUsed - thisTargetSurgesGained
                            if thisTargetSurgesUsed < -thisTargetNonWastedSurgesGained then
                                thisTargetSurgesUsed = -thisTargetNonWastedSurgesGained
                            end

                            --Only counts above 0 are recorded below, so first clear what an earlier
                            --roll on this cast (an invoked or repeated strike) recorded for this target.
                            --The other per-target roll records are cleared in the power roll's Cast.
                            if m_symbols ~= nil and m_symbols.cast ~= nil then
                                m_symbols.cast:ClearTargetRollRecords(target.token.charid, ActivatedAbilityCast.targetDialogSurgeFields)
                            end

                            --Record free surges a modifier granted just for this strike, so the
                            --action log shows them (they never touch the surge pool otherwise).
                            local freeGranted = thisTargetSurgesGained - thisTargetNonWastedSurgesGained
                            if freeGranted > 0 then
                                local effective = target.surges
                                if effective == nil then
                                    effective = thisTargetSurgesGained
                                end
                                local freeUsed = math.min(math.max(effective, 0), freeGranted)
                                local sourceNames = {}
                                --each source's hover text, for History (nil where it says nothing past its name).
                                local sourceHovers = {}
                                for _, usedMod in ipairs(target.modifiersUsed or {}) do
                                    if usedMod:try_get("surges", "") ~= "" and not usedMod:try_get("surgesCanBeKept", false) then
                                        sourceNames[#sourceNames + 1] = trim(usedMod.name)
                                        sourceHovers[#sourceNames] = RecordedHoverText({modifier = usedMod})
                                    end
                                end
                                --_G.creature is the creature type: the local `creature` here is the roller.
                                --Spawned monsters have no token name, so this falls back to their type.
                                local targetName = _G.creature.GetTokenDescription(target.token)
                                freeSurgeNotes[#freeSurgeNotes + 1] = string.format("%s: %d free %s for %s, %d used%s",
                                    cond(#sourceNames > 0, table.concat(sourceNames, ", "), "Modifier"), freeGranted,
                                    cond(freeGranted > 1, "surges", "surge"), targetName, freeUsed,
                                    cond(freeUsed < freeGranted, " (unused surge forfeited)", ""))
                                --and on the cast, for a record of play (History).
                                if freeUsed > 0 and m_symbols ~= nil and m_symbols.cast ~= nil then
                                    m_symbols.cast:get_or_add("targetFreeSurges", {})[target.token.charid] = {count = freeUsed, sources = sourceNames, hovers = sourceHovers}
                                end
                            end
                            --surges a modifier gave to keep ("you gain 1 surge"), for the same record.
                            if thisTargetNonWastedSurgesGained > 0 and m_symbols ~= nil and m_symbols.cast ~= nil then
                                local keptNames = {}
                                local keptHovers = {}
                                for _, usedMod in ipairs(target.modifiersUsed or {}) do
                                    if usedMod:try_get("surges", "") ~= "" and usedMod:try_get("surgesCanBeKept", false) then
                                        keptNames[#keptNames + 1] = trim(usedMod.name)
                                        keptHovers[#keptNames] = RecordedHoverText({modifier = usedMod})
                                    end
                                end
                                m_symbols.cast:get_or_add("targetGainedSurges", {})[target.token.charid] = {count = thisTargetNonWastedSurgesGained, sources = keptNames, hovers = keptHovers}
                            end

                            surgesUsed = surgesUsed + thisTargetSurgesUsed
                            if thisTargetSurgesUsed > 0 then
                                if surgesNote == nil then
                                    surgesNote = string.format("Used %d %s attacking %s", thisTargetSurgesUsed,
                                        cond(thisTargetSurgesUsed > 1, "surges", "surge"), target.token.name)
                                else
                                    surgesNote = string.format("%s, %d %s attacking %s", surgesNote, thisTargetSurgesUsed,
                                        cond(thisTargetSurgesUsed > 1, "surges", "surge"), target.token.name)
                                end
                            elseif thisTargetSurgesUsed < 0 then
                                if surgesNote == nil then
                                    surgesNote = string.format("Gained %d %s attacking %s", -thisTargetSurgesUsed,
                                        cond(-thisTargetSurgesUsed > 1, "surges", "surge"), target.token.name)
                                else
                                    surgesNote = string.format("%s, gained %d %s attacking %s", surgesNote,
                                        -thisTargetSurgesUsed, cond(-thisTargetSurgesUsed > 1, "surges", "surge"),
                                        target.token.name)
                                end
                            end

                            for i, modifier in ipairs(target.modifiersUsed or {}) do
                                local c = creatureUsed

                                --see if this modifier is associated with a trigger, in which case it's that creature that consumes resources.
                                for _, trigger in ipairs(target.triggers or {}) do
                                    local token = dmhub.GetTokenById(trigger.charid)
                                    if token ~= nil and token.valid and trigger.triggered and trigger.modifier.powerRollModifier.guid == modifier.guid then
                                        c = token.properties
                                        if trigger.duplicated and triggerCostsPaid[trigger.modifier.guid] then
                                            --this is a duplicate trigget already accounted for.
                                            c = nil
                                        end
                                        break
                                    end

                                    if token ~= nil and token.valid and trigger.triggered then
                                        local additionalModifiers = token.properties
                                        :GetAdditionalCostModifiersForPowerTableTrigger(trigger.modifier)
                                        for _, additionalModifier in ipairs(additionalModifiers) do
                                            if additionalModifier.guid == modifier.guid then
                                                local token = dmhub.GetTokenById(trigger.charid)
                                                if token ~= nil then
                                                    c = token.properties
                                                    if trigger.duplicated and triggerCostsPaid[trigger.modifier.guid] then
                                                        --this is a duplicate trigget already accounted for.
                                                        c = nil
                                                    end
                                                    break
                                                end
                                            end
                                        end
                                    end
                                end

                                --if the modifier is coded to have a specific caster responsible for it.
                                if modifier:try_get("casterCharid") ~= nil then
                                    if modifiersAccountedFor[modifier.guid] then
                                        --this is a duplicate modifier already accounted for.
                                        c = nil
                                    else
                                        local token = dmhub.GetTokenById(modifier.casterCharid)
                                        if token ~= nil then
                                            c = token.properties
                                        end
                                        modifiersAccountedFor[modifier.guid] = true
                                    end
                                end

                                -- Roll-wide modifiers can be copied into every
                                -- target snapshot. Keep their effect on every
                                -- target but bill the resource only once.
                                if c ~= nil and modifier:try_get("consumeOncePerRoll", false) then
                                    local onceKey = modifier:try_get("guid")
                                        or modifier:try_get("resourceCost")
                                        or modifier:try_get("name")
                                    if consumeOnceModifiers[onceKey] then
                                        c = nil
                                    else
                                        consumeOnceModifiers[onceKey] = true
                                    end
                                end

                                --A squad's strike: each minion strikes its own target, so the roller's
                                --own modifier (Steady Aim's edge) is used, and fires its trigger, as the
                                --minion that struck this target -- not the minion the squad cast from.
                                if c ~= nil and c == creatureUsed and target.token ~= nil and m_symbols ~= nil
                                        and m_symbols.cast ~= nil and m_symbols.targetPairs ~= nil then
                                    local rollerToken = dmhub.LookupToken(creatureUsed)
                                    local striker = m_symbols.cast:MainAttackerForTarget(m_symbols, target.token, rollerToken)
                                    if striker ~= nil and striker.valid and rollerToken ~= nil and striker.charid ~= rollerToken.charid then
                                        c = striker.properties
                                    end
                                end

                                if c ~= nil then
                                    local tokenUsed = dmhub.LookupToken(c)
                                    if tokenUsed ~= nil then
                                        local targetProperties = target.token ~= nil and target.token.properties or nil
                                        local rollSymbols
                                        if rollProperties ~= nil and targetProperties ~= nil then
                                            rollSymbols = rollProperties:GetSymbols(m_rollInfo, targetProperties)
                                        end
                                        --Every caller of a multi-target roll passes the roller as options.creature.
                                        ---@cast creatureUsed -nil
                                        modifier:InstallSymbolsFromContext {
                                            triggerer = c:LookupSymbol {},
                                            abilitytarget = targetProperties ~= nil and targetProperties:LookupSymbol {} or nil,
                                            abilitycaster = creatureUsed:LookupSymbol {},
                                            tier = rollSymbols,
                                        }
                                        tokenUsed:ModifyProperties {
                                            description = "Consume resources",
                                            undoable = false,
                                            execute = function()
                                                --this also triggers the modifier's custom trigger
                                                --filed under the cast, so History shows the cost on the action's row.
                                                local consume = false
                                                GameSystem.ForCast(m_symbols ~= nil and m_symbols.cast or nil, function()
                                                    consume = modifier:ConsumeResource(c)
                                                end)
                                                resourceConsumed = consume or resourceConsumed
                                            end,
                                        }
                                    end
                                end
                            end

                            for _, trigger in ipairs(target.triggers or {}) do
                                if trigger.triggered and ((not trigger.duplicated) or (not triggerCostsPaid[trigger.modifier.guid])) then
                                    --TriggerPayCost uploads the properties.
                                    trigger.modifier:TriggerPayCost(trigger)
                                    triggerCostsPaid[trigger.modifier.guid] = true
                                end
                            end
                        end
                    elseif creatureUsed ~= nil then
                        for i, modifier in ipairs(modifiersUsed) do
                            local tokenUsed = dmhub.LookupToken(creatureUsed)
                            if tokenUsed ~= nil then
                                tokenUsed:ModifyProperties {
                                    description = "Consume resources",
                                    undoable = false,
                                    execute = function()
                                        --filed under the cast, so History shows the cost on the action's row.
                                        local consume = false
                                        GameSystem.ForCast(m_symbols ~= nil and m_symbols.cast or nil, function()
                                            consume = modifier:ConsumeResource(creatureUsed)
                                        end)
                                        resourceConsumed = consume or resourceConsumed
                                    end,
                                }
                            end
                        end
                    end

                    if #freeSurgeNotes > 0 then
                        local roller = creatureUsed
                        local tokenUsed = roller ~= nil and dmhub.LookupToken(roller) or nil
                        local surgeid = CharacterResource.nameToId["Surges"]
                        if roller ~= nil and tokenUsed ~= nil and surgeid ~= nil then
                            tokenUsed:ModifyProperties {
                                description = "Record free surges",
                                undoable = false,
                                execute = function()
                                    --A zero change records the note in the Surges history without moving the pool.
                                    roller:AddUnboundedResource(surgeid, 0, table.concat(freeSurgeNotes, "; "))
                                end,
                            }
                        end
                    end

                    if surgesUsed ~= 0 then
                        --Only multi-target rolls spend surges, and every caller of
                        --one passes the roller as options.creature.
                        ---@cast creatureUsed -nil
                        resourceConsumed = true
                        local tokenUsed = dmhub.LookupToken(creatureUsed)
                        if tokenUsed ~= nil then
                            tokenUsed:ModifyProperties {
                                description = "Consume surges",
                                undoable = false,
                                execute = function()
                                    --filed under the cast, so History shows it on the action's row.
                                    GameSystem.ForCast(m_symbols ~= nil and m_symbols.cast or nil, function()
                                        creatureUsed:ConsumeSurges(surgesUsed, surgesNote, "damage")
                                    end)
                                end,
                            }
                        end
                        local classInfo = nil
                        if creatureUsed:IsHero() then
                            --IsHero is only true on a character.
                            classInfo = (creatureUsed --[[@as character]]):GetClass()
                        end
                        track("resource_change", {
                            resource = "surge",
                            change = -surgesUsed,
                            source = m_options and m_options.description or "unknown",
                            class = classInfo and classInfo.name or "unknown",
                            dailyLimit = 50,
                        })
                    end

                    local ongoingEffects = {}
                    for i, modifier in ipairs(modifiersUsed) do
                        local newOngoingEffects = modifier:ApplyOngoingEffectsToSelfOnRoll(creature)
                        if newOngoingEffects ~= nil then
                            for j, c in ipairs(newOngoingEffects) do
                                ongoingEffects[#ongoingEffects + 1] = c
                            end
                        end
                    end

                    --Resources and surges were uploaded by their own ModifyProperties above; this
                    --only has the ongoing effects the used modifiers apply to the roller to send.
                    if creatureUsed ~= nil and #ongoingEffects > 0 then
                        local roller = creatureUsed
                        local creatureToken = dmhub.LookupToken(roller)
                        if creatureToken ~= nil then
                            creatureToken:ModifyProperties {
                                description = "Used resource",
                                undoable = false,
                                execute = function()
                                    for i, cond in ipairs(ongoingEffects) do
                                        roller:ApplyOngoingEffect(cond.ongoingEffect, cond.duration, nil, {
                                            untilEndOfTurn = cond.durationUntilEndOfTurn,
                                        })
                                    end
                                end,
                            }
                        end
                    end

                    if completeRollFn ~= nil then
                        --the second argument says what gave the roll its edges, banes and
                        --bonuses, and whether it went in the Dice Tower, for a record of play
                        --(History); callers may ignore it.
                        ResolveHoverTexts(m_edgeSources)
                        ResolveHoverTexts(m_damageSources)
                        for _, target in ipairs(m_multitargets or {}) do
                            ResolveHoverTexts(target.edgeSources)
                            ResolveHoverTexts(target.damageSources)
                        end
                        CopyHoverTexts(rollProperties ~= nil and rollProperties:try_get("multitargets") or nil)
                        local rolled = rollInfo ~= nil and rollInfo.properties or nil
                        --The ability resolves from the roll's chat message, which can miss an
                        --edge or bane pressed while the dice were still rolling (or while this
                        --dialog was hidden). Copy this dialog's target rows over when they differ.
                        local liveRows = rollProperties ~= nil and rollProperties:try_get("multitargets") or nil
                        if rolled ~= nil and rolled ~= rollProperties and liveRows ~= nil
                            and TargetRowsDiffer(rolled:try_get("multitargets") or {}, liveRows) then
                            rolled.multitargets = DeepCopy(liveRows)
                            local ok, err = pcall(function() rollInfo:UploadProperties(rolled) end)
                            if not ok then
                                print("ROLL:: could not upload edges and banes to the roll:", err)
                            end
                        end
                        if rolled ~= nil and rolled ~= rollProperties then
                            CopyHoverTexts(rolled:try_get("multitargets"))
                        end
                        completeRollFn(rollInfo, {edgeSources = m_edgeSources, dicetower = dicetower})
                    end
                end

                --insert the castid into this roll so that we know
                --which cast this roll is associated with.
                if m_symbols ~= nil and m_options.rollProperties then
                    m_options.rollProperties.castid = m_symbols.castid
                end

                print("ROLL:: SET CASTID", m_symbols ~= nil, m_symbols and m_symbols.castid)

                local activeRoll
                -- Crows (and any game system with GameSystem.RollDialogAutoProceed)
                -- resolves the roll automatically in the `pending` callback the
                -- moment the dice land -- there is no manual Accept / Re-roll.
                -- This guards against `complete` (or an AI auto-proceed) applying
                -- the result a second time.
                local m_crowsResolved = false
                local ThrowSecondRoll
                local rollArgs = {
                    guid = resultPanel.data.rollid,
                    description = m_options.description,
                    --On an older engine a stacked trigger roll is never amendable: that engine
                    --keeps every amendable roll open while any dialog holds one, and the roll
                    --under it is still held.
                    amendable = m_options.amendable and not StackedWithoutAmend(),
                    --Newer engines ask this roll alone whether to stay open, so a
                    --stacked roll and the roll under it each finish on their own.
                    --Older engines ignore it and use dmhub.HoldAmendableRollOpen.
                    holdOpen = g_perRollHold and function()
                        return DialogHoldsRoll(resultPanel)
                    end or nil,
                    tokenid = tokenid,
                    silent = rollIsSilent,
                    delay = delayRoll,
                    dmonly = dmonly,
                    dicetower = dicetower,
                    instant = instant,
                    roll = rollInput.text,
                    --nil normally. A caller that must reuse earlier dice (the second
                    --strike of Double Strike) passes the faces; the dice land on them.
                    forcedDice = m_options.forcedDice,
                    creature = creature,
                    properties = rollProperties,
                    --nil normally. An interrupted roll (an Encounter of the Week
                    --fake test) fades its dice this many seconds into the throw
                    --and never lands: `complete` never fires, `interrupted` does.
                    interruptAfter = m_options.interruptAfter,
                    interrupted = cond(m_options.interruptAfter ~= nil, function(rollInfo)
                        print("ROLL:: INTERRUPTED")
                        m_rerolling = false
                        resultPanel:SetClass('hidden', true)
                        RelinquishPanel()
                        if m_activeRoll == activeRoll then
                            m_activeRoll = nil
                        end
                        if m_options ~= nil and m_options.interrupted ~= nil then
                            m_options.interrupted(rollInfo)
                        end
                    end, nil),
                    begin = function(rollInfo)
                        print("ROLL:: BEGIN", rollInfo, rollIsSilent, instant)
                        m_rollInfo = rollInfo
                        if beginRollFn ~= nil then
                            beginRollFn(rollInfo)
                        end

                        resultPanel:FireEventTree("beginRoll", rollInfo, resultPanel.data.rollid)

                        -- Broadcast now that m_rollInfo is set so remote
                        -- clients receive the highlighted tier immediately.
                        BroadcastDialogState()
                    end,
                    pending = function(rollInfo)
                        --nil when the roll's chat message is gone (a game-server
                        --restart can drop it); `complete` cancels the roll.
                        if rollInfo == nil then
                            print("ROLL:: PENDING WITH NO ROLL INFO (chat message lost)")
                            return
                        end
                        m_rollInfo = rollInfo
                        m_rerolling = false

                        -- On re-rolls the engine provides a fresh naturalRoll but a
                        -- stale total.  Compute the non-dice modifier once (first
                        -- pending, where total IS accurate) then reuse it.
                        local natRoll = rollInfo.naturalRoll or 0
                        local correctedTotal
                        if natRoll > 0 then
                            if m_rollNonDiceModifier == nil then
                                m_rollNonDiceModifier = (rollInfo.total or 0) - natRoll
                            end
                            correctedTotal = natRoll + m_rollNonDiceModifier
                        else
                            correctedTotal = rollInfo.total or 0
                        end

                        m_rollTotalLabel.text = tostring(correctedTotal)

                        if m_symbols ~= nil and m_symbols.cast ~= nil then
                            m_symbols.cast.roll = correctedTotal
                            m_symbols.cast.naturalRoll = natRoll > 0 and natRoll or correctedTotal
                            local tierRollInfo = {
                                total        = correctedTotal,
                                naturalRoll  = natRoll > 0 and natRoll or correctedTotal,
                                boons        = rollInfo.boons,
                                banes        = rollInfo.banes,
                                tiers        = rollInfo.tiers,
                                autosuccess  = rollInfo.autosuccess,
                                autofailure  = rollInfo.autofailure,
                                nottierone   = rollInfo.nottierone,
                                nottierthree = rollInfo.nottierthree,
                            }
                            local tier = (rollProperties and rollProperties:try_get("overrideTier"))
                                         or RollUtils.DiceResultToTier(tierRollInfo)
                            m_symbols.cast.tier = tier
                        end

                        if showingDialog then
                            resultPanel:SetClassTree("rolling", false)
                            resultPanel:SetClassTree("finishedRolling", true)
                            ShowDiceFaces(rollInfo)
                            UpdateArrowLabelsWithTierResults()
                            --Accept is bound (above, when the dice were thrown).
                            m_acceptBound = true
                            BroadcastDialogState()
                            resultPanel:SetClassTree("rollPending", true)
                            --The result is now known; a rule that depends on it
                            --(Hero Token "Succeed Instead") re-dresses the button.
                            rollAgainButton:FireEvent("refreshRerollRule")
                            if m_triggerProgressDice ~= nil then
                                m_triggerProgressDice:FireEvent("pending")
                            else
                                rollAgainButton:SetClass("collapsed", false)
                                proceedAfterRollButton:SetClass("collapsed", false)
                                BroadcastDialogState()
                            end

                            -- On re-roll, strip any stale after-roll entries that were
                            -- re-injected by RecalculateMultiTargets before the new dice were thrown.
                            if m_afterRollModifierEntries ~= nil and m_options.modifiers ~= nil then
                                local oldEntries = {}
                                for _, entry in ipairs(m_afterRollModifierEntries) do
                                    oldEntries[entry] = true
                                end
                                local filtered = {}
                                for _, mod in ipairs(m_options.modifiers) do
                                    if not oldEntries[mod] then
                                        filtered[#filtered + 1] = mod
                                    end
                                end
                                m_options.modifiers = filtered
                            end

                            -- Collect after-roll modifier entries into a persistent table so
                            -- they survive RecalculateMultiTargets calls (which rebuild m_options.modifiers).
                            m_afterRollModifierEntries = {}

                            -- Pass 1: creature-level modifiers (conditions, features) via GetActiveModifiers()
                            if creature ~= nil then
                                local creatureMods = creature:GetAfterRollModifiersForPowerRoll(rollType, {
                                    ability  = m_options.ability,
                                    target   = m_options.targetCreature,
                                    caster   = m_options.creature,
                                    title    = m_options.title or "",
                                    symbols  = m_symbols,
                                })
                                for _, mod in ipairs(creatureMods) do
                                    mod.isAfterRoll = true
                                    m_afterRollModifierEntries[#m_afterRollModifierEntries + 1] = mod
                                end
                            end

                            -- Pass 2: ActivatedAbilityModifyPowerRollBehavior modifiers on the active ability.
                            -- These are NOT in GetActiveModifiers() so must be iterated directly.
                            if m_options.ability ~= nil then
                                for _, behavior in ipairs(m_options.ability.behaviors or {}) do
                                    if behavior.typeName == "ActivatedAbilityModifyPowerRollBehavior" then
                                        local modifier = behavior.modifier
                                        if type(modifier:try_get("activationAfterRoll", false)) == "string" then
                                            local modContext = { mod = modifier }
                                            local hint = modifier:HintModifyPowerRollsAfter(modContext, creature, rollType, {
                                                ability  = m_options.ability,
                                                target   = m_options.targetCreature,
                                                caster   = m_options.creature,
                                                title    = m_options.title or "",
                                                symbols  = m_symbols,
                                            })
                                            if hint ~= nil then
                                                m_afterRollModifierEntries[#m_afterRollModifierEntries + 1] = {
                                                    modifier = modifier,
                                                    context  = modContext,
                                                    hint     = hint,
                                                    isAfterRoll = true,
                                                }
                                            end
                                        end
                                    end
                                end
                            end

                            -- Pass 3: the targets' own "Enemy Ability Rolls vs Us" after-roll modifiers.
                            CollectDefenderAfterRollModifiers(m_afterRollModifierEntries)

                            if #m_afterRollModifierEntries > 0 then
                                m_options.modifiers = m_options.modifiers or {}
                                for _, entry in ipairs(m_afterRollModifierEntries) do
                                    m_options.modifiers[#m_options.modifiers + 1] = entry
                                end
                                resultPanel:FireEventTree('prepare', m_options)
                                CalculateRollText{}

                                --Acceptance consumes each target's modifiersUsed
                                --snapshot, taken before the dice landed, so the
                                --entries just added need a fresh pass to be seen.
                                if m_multitargets ~= nil then
                                    RecalculateMultiTargets()
                                end
                            end

                            -- Auto-resolve for game systems with no manual Accept /
                            -- Re-roll step (Crows). The dice have just landed, so
                            -- apply the result now -- its effects land together with
                            -- any dice-synced attack animation -- collapse the
                            -- buttons, and let the result linger a moment before the
                            -- dialog dismisses itself. RelinquishPanel/closedialog
                            -- free the coroutine but do NOT hide the panel, so the
                            -- result stays on screen until the scheduled hide. The
                            -- m_crowsResolved guard stops `complete` (or an AI
                            -- auto-proceed) from applying the result a second time.
                            local fn = GameSystem:try_get("RollDialogAutoProceed")
                            if (not m_crowsResolved) and fn ~= nil and type(fn) == "function" and fn(m_options, {
                                    rollInfo = rollInfo,
                                    afterRollModifiers = m_afterRollModifierEntries,
                                }) then
                                m_crowsResolved = true
                                rollAgainButton:SetClass("collapsed", true)
                                proceedAfterRollButton:SetClass("collapsed", true)
                                RelinquishPanel()
                                completeFunction(rollInfo)
                                local dismissDelay = GameSystem.RollDialogDismissDelay or 1.25
                                dmhub.Schedule(dismissDelay, function()
                                    if resultPanel ~= nil and resultPanel.valid then
                                        resultPanel:SetClass('hidden', true)
                                    end
                                end)
                            end
                        end
                    end,
                    complete = function(rollInfo)
                        print("ROLL:: COMPLETE")
                        -- Crows already resolved this roll in `pending`; do not
                        -- re-apply it.
                        if m_crowsResolved then
                            return
                        end
                        --nil when the roll's chat message is gone: a game-server
                        --restart can lose the last few seconds of writes, and the
                        --reconnect snapshot no longer has it (6689VA6U). There is no
                        --result to apply, so cancel the roll as the Cancel button would;
                        --that releases the waiting cast instead of leaving it hung.
                        if rollInfo == nil then
                            print("ROLL:: COMPLETE WITH NO ROLL INFO (chat message lost); cancelling")
                            m_rerolling = false
                            CancelRollDialog()
                            if m_activeRoll == activeRoll then
                                m_activeRoll = nil
                            end
                            return
                        end
                        m_rollInfo = rollInfo
                        m_rerolling = false
                        m_rollTotalLabel.text = tostring(rollInfo.total or 0)

                        resultPanel:SetClassTree("rolling", false)
                        --A stacked roll on an older engine completes as soon as its dice
                        --land (it is not amendable) but still waits on Accept Result,
                        --which only shows while pending.
                        resultPanel:SetClassTree("rollPending", showingDialog and StackedWithoutAmend())
                        resultPanel:SetClassTree("finishedRolling", true)
                        if showingDialog then
                            ShowDiceFaces(rollInfo)
                        end
                        BroadcastDialogState()

                            print("AI:: IS COMPLETE, SHOWING DIALOG:", showingDialog)
                        if showingDialog then
                            proceedAfterRollButton.events.press = function()
                                print("AI:: PRESSED PROCEED AFTER ROLL")
                                if m_costGate.CancelIfAcceptHeld() then
                                    return
                                end
                                resultPanel:SetClass('hidden', true)
                                RelinquishPanel()

                                completeFunction(rollInfo)
                            end
                            --Accept works from here on; tell the phone card.
                            m_acceptBound = true
                            BroadcastDialogState()

                            print("AI:: ROLL COMPLETE...")
                            --A roll nobody presses Accept on proceeds on its own.
                            if RollAcceptsItself() then
                            print("AI:: ROLL PRESS PROCEED...")
                                proceedAfterRollButton:FireEvent("press")
                            end

                            return
                        end

                        if rollTwiceName ~= nil then
                            ThrowSecondRoll(rollInfo)
                        else
                            completeFunction(rollInfo)
                        end


                        if m_activeRoll == activeRoll then
                            m_activeRoll = nil
                print("ROLL:: ACTIVE ROLL CANCEL")
                        end
                    end
                }

                if rollTwiceName ~= nil then
                    local description = rollArgs.description or ""
                    rollArgs.description = string.format("%s (%s 1 of 2)", description, rollTwiceName)

                    --The second throw gets its own chat message and callbacks, so
                    --nothing on the dialog follows it; the better roll completes.
                    ThrowSecondRoll = function(firstInfo)
                        local secondArgs = {}
                        for k, v in pairs(rollArgs) do
                            secondArgs[k] = v
                        end
                        secondArgs.guid = dmhub.GenerateGuid()
                        secondArgs.description = string.format("%s (%s 2 of 2)", description, rollTwiceName)
                        secondArgs.delay = nil
                        secondArgs.begin = nil
                        secondArgs.pending = nil
                        secondArgs.complete = function(secondInfo)
                            local kept = firstInfo
                            if secondInfo ~= nil and (secondInfo.total or 0) > (firstInfo.total or 0) then
                                kept = secondInfo
                            end
                            completeFunction(kept)
                        end

                        --hooks such as physical dice see this throw like the first.
                        if RollDialog.OnBeforeRoll then
                            local secondHook = RollDialog.OnBeforeRoll({
                                rollArgs = secondArgs,
                                roll = secondArgs.roll,
                                description = secondArgs.description,
                                creature = secondArgs.creature,
                                tokenid = secondArgs.tokenid,
                                properties = secondArgs.properties,
                                dmonly = secondArgs.dmonly,
                                dicetower = secondArgs.dicetower,
                                instant = secondArgs.instant,
                                silent = secondArgs.silent,
                                delay = secondArgs.delay,
                                guid = secondArgs.guid,
                                modifiers = modifiersUsed,
                                multitargets = multitargetsUsed,
                                boons = m_boons,
                                setActiveRoll = function(roll)
                                end,
                            })
                            if secondHook == "intercept" then
                                return
                            end
                        end

                        dmhub.Roll(secondArgs)
                    end
                end

                m_activeRollArgs = rollArgs
                m_activeRollArgs.originalRoll = rollArgs.roll

                -- Hook for external mods to intercept rolls. Not for dice the
                -- phone already rolled, or dice the roll must land on (kept dice,
                -- a Double Strike's second strike): those are the roll.
                local hookResult = nil
                if RollDialog.OnBeforeRoll and not m_options.phoneRolled and m_options.forcedDice == nil then
                    hookResult = RollDialog.OnBeforeRoll({
                        rollArgs = rollArgs,
                        roll = rollArgs.roll,
                        description = rollArgs.description,
                        creature = rollArgs.creature,
                        tokenid = rollArgs.tokenid,
                        properties = rollArgs.properties,
                        dmonly = rollArgs.dmonly,
                        dicetower = rollArgs.dicetower,
                        instant = rollArgs.instant,
                        silent = rollArgs.silent,
                        delay = rollArgs.delay,
                        guid = rollArgs.guid,
                        modifiers = modifiersUsed,
                        multitargets = multitargetsUsed,
                        boons = m_boons,
                        setActiveRoll = function(roll)
                            activeRoll = roll
                            m_activeRoll = roll
                            if activeRollFn ~= nil then
                                activeRollFn(roll)
                            end
                        end,
                    })
                end

                if hookResult == "intercept" then
                    return
                end

                activeRoll = dmhub.Roll(rollArgs)
                print("ROLL:: ACTIVE ROLL FROM", rollArgs, "HAVE", activeRoll)

                m_activeRoll = activeRoll

                if activeRollFn ~= nil then
                    activeRollFn(activeRoll)
                end

                chat.PreviewChat('')
                RollDialog.ClearStrandedPreviewDice()
            end,
        },
    }

    return resultPanel
end


if GameHud.instance and rawget(GameHud.instance, "rollDialog") then
    local children = GameHud.instance.parentPanel.children
    local index = nil
    for i,child in ipairs(children) do
        if child == GameHud.instance.rollDialog then
            index = i
            break
        end
    end

    if index ~= nil then
        GameHud.instance.rollDialog = GameHud.instance:CreateRollDialog()
        children[index] = GameHud.instance.rollDialog
        GameHud.instance.parentPanel.children = children
    end
end

