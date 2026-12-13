local mod = dmhub.GetModLoading()

--True once a token is gone from the map (deleted, or a dead minion removed).
--Its reference lives on, but it has no properties and engine calls on it
--(Distance) throw. A dying creature still on the map does not count.
---@param token CharacterToken|nil
---@return boolean
local function TokenLeftMap(token)
    return token == nil or not token.valid or token.properties == nil
end

---@class MonsterAI: GameType
--- @field new fun(o?: table): MonsterAI
MonsterAI = RegisterGameType("MonsterAI")
MonsterAI.moves = {} --a table of registered moves the ai can choose from.
MonsterAI.prompts = {} --a table of prompted abilities the ai knows how to use.
--Squares the AI picked for creatures an ability is about to shift, by charid.
--A creature listed here shifts to its square when prompted, not a random one.
MonsterAI.plannedShiftDestinations = {}
MonsterAI.triggerHandlersByGuid = {}
MonsterAI.triggerHandlersByMonsterAbility = {}
MonsterAI.triggerHandlersByAbility = {}
MonsterAI.triggerHandlersByMonsterText = {}
MonsterAI.triggerHandlersByText = {}
MonsterAI.token = false
MonsterAI.squadMembers = {}
MonsterAI.chargeProbeCache = false --per-frame memo used by ChargeProbe.
MonsterAI.chargeProbeCacheTime = -1
MonsterAI.squadCaptain = false
--A minion squad moves as one: each member sets off this many seconds after the one before.
MonsterAI.squadMoveStagger = 0.2
--The squad's battle cry: the caller's line, then two or three members shout an answer.
MonsterAI.squadCallLines = {
    melee = {"Attack together!", "Strike as one!", "Get 'em, boys!"},
    ranged = {"Fire at will!", "Take them down!", "Shoot them down like dogs!"},
}
MonsterAI.squadAnswerLines = {"Raaah!", "Get 'em!", "Together!", "Hyaaah!", "Now!", "Yes, boss!"}
MonsterAI.abilities = {}
MonsterAI.tactics = {}
MonsterAI.behaviors = {} --switchable behavior modules (RegisterBehavior).
MonsterAI.behaviorSources = {} --per-encounter behavior switches (RegisterBehaviorSource).
MonsterAI.maliceAbilities = {}
MonsterAI.villainActions = {}
MonsterAI.deferredTriggerLog = {}
MonsterAI.paths = false
MonsterAI.log = {}
MonsterAI.active = false
MonsterAI.reactionStatus = false
MonsterAI.reactionFailure = false
--When the AI started waiting on nothing but minion deaths (nil when it isn't).
--The token HUD reads it.
---@type number|nil
MonsterAI.minionDeathWaitSince = nil

--Hero AI hooks ------------------------------------------------------------
--The Hero AI module (Hero AI/HeroAI.lua) replaces IsAIHero so the AI can play
--heroes. Everything here that means "a person answers for this creature" asks
--IsHumanPlayed, not token.playerControlled, so an AI-run hero is answered by
--the AI instead of waited on. Without Hero AI loaded both behave as before.

--- True when the Hero AI plays this hero. Hero AI overrides it.
--- @param token CharacterToken|nil
--- @return boolean
function MonsterAI.IsAIHero(token)
    return false
end

--- True when the Hero AI is set to play this hero, even before the AI has
--- started (EotW starts it only once combat is live). Hero AI overrides it.
--- @param token CharacterToken|nil
--- @return boolean
function MonsterAI.IsAIHeroAssigned(token)
    return false
end

--- The Hero AI's turn hooks (Enabled, PlaysEntry, ChooseTurn). False until the
--- Hero AI module replaces it; declared here so the check does not raise.
--- @type false|{Enabled: (fun(): boolean), PlaysEntry: (fun(initiativeid: string): boolean), ChooseTurn: (fun(queue: any): string|nil)}
MonsterAI.heroSide = false

--- True when a person answers for this creature: a player's hero the AI does
--- not play.
--- @param token CharacterToken|nil
--- @return boolean
function MonsterAI.IsHumanPlayed(token)
    return token ~= nil and token.playerControlled == true and not MonsterAI.IsAIHero(token)
end

--- True when a person plays some live hero on the map. False when the Hero AI
--- plays every hero, so nothing waits for a player to press a button.
--- @return boolean
function MonsterAI.AnyHumanPlayedHero()
    for _,token in ipairs(dmhub.allTokens) do
        if MonsterAI.IsHumanPlayed(token) and MonsterAI.TokenIsLiveCombatant(token) then
            return true
        end
    end
    return false
end

--- True when the Hero AI is set to play every live player-controlled
--- creature on the map (and at least one): an AI-only fight. Nobody needs to
--- roll the Draw Steel die, press Ready or read the AI's plans, so those run
--- without waiting. True before the AI has started too (IsAIHeroAssigned).
--- @return boolean
function MonsterAI.OnlyAIHeroes()
    local anyAI = false
    for _,token in ipairs(dmhub.allTokens) do
        if token.playerControlled == true and MonsterAI.TokenIsLiveCombatant(token) then
            if not MonsterAI.IsAIHeroAssigned(token) then
                return false
            end
            anyAI = true
        end
    end
    return anyAI
end

--"The AI is waiting on a player" notice ----------------------------------
--
--Only the host's AI knows it is waiting (a hero's turn-claim trigger, an
--opportunity attack after a move, a trigger prompt holding a cast open), so
--it publishes what it waits on to this shared document and EVERY client
--shows it on the tip banner through the notice channel (Tip.notices in
--GameHud.lua): "Waiting for Shadow's Hesitation Is Weakness". The wait
--sites call SetWaiting/ClearWaiting; both are idempotent against the
--document so a wait loop can call them every iteration without churning
--writes. AI start and stop clear it so a crashed host never leaves a stale
--notice behind.
local WAITING_DOC = "monsterAIWaiting"

--Seconds a notice must persist before clients show it, so a wait that
--resolves instantly (a prompt answered at once) never flashes the banner.
local NOTICE_GRACE_SECONDS = 1

--subject (optional) names the hero being waited on: {charid, triggerid}.
--triggerid is the key of the hero's prompt in availableTriggers, when the
--wait is on one. The banner uses it to offer that hero's player Select and
--Dismiss buttons.
---@param subject nil|{charid: string, triggerid: nil|string}
function MonsterAI.SetWaiting(key, text, subject)
    if type(text) ~= "string" or text == "" then
        MonsterAI.ClearWaiting()
        return
    end
    local charid = subject ~= nil and subject.charid or nil
    local triggerid = subject ~= nil and subject.triggerid or nil
    local doc = mod:GetDocumentSnapshot(WAITING_DOC)
    if doc.data.key == key and doc.data.text == text
        and doc.data.charid == charid and doc.data.triggerid == triggerid then
        return
    end
    doc:BeginChange()
    doc.data.key = key
    doc.data.text = text
    doc.data.charid = charid
    doc.data.triggerid = triggerid
    doc:CompleteChange("Monster AI waiting: " .. text, {undoable = false})
end

function MonsterAI.ClearWaiting()
    local doc = mod:GetDocumentSnapshot(WAITING_DOC)
    if doc.data.key == nil and doc.data.text == nil and doc.data.charid == nil then
        return
    end
    doc:BeginChange()
    doc.data.key = nil
    doc.data.text = nil
    doc.data.charid = nil
    doc.data.triggerid = nil
    doc:CompleteChange("Monster AI waiting cleared", {undoable = false})
end

--The Monster AI panel's diagnostic status reads "Waiting for Shadow's player
--to answer Opportunity Attack" / "... reaction to finish: Opportunity
--Attack" (creature:GetAIActivityReactionStatus). The banner wants the
--player-facing "Waiting for Shadow's Opportunity Attack".
local function NoticeTextFromReactionStatus(status)
    if type(status) ~= "string" then
        return nil
    end
    local text = status:gsub("player to answer ", "")
    text = text:gsub("client to evaluate ", "")
    text = text:gsub("reaction to finish: (.*)$", "%1 to finish")
    return text
end

--Name a hero's undismissed trigger prompt while a monster's cast is held
--open by it: "Waiting for Shadow's Opportunity Attack", plus the notice
--subject (see SetWaiting). nil when no hero holds a prompt.
local function FindPlayerTriggerPromptNotice()
    for _,token in ipairs(dmhub.allTokens) do
        if MonsterAI.IsHumanPlayed(token) and token.properties ~= nil
            and MonsterAI.TokenIsLiveCombatant(token) then
            for key,trigger in pairs(token.properties:GetAvailableTriggers(true) or {}) do
                if not trigger.dismissed and not trigger.triggered
                    and type(trigger.abilityName) == "string" then
                    return string.format("Waiting for %s's %s", token.name or "a hero", trigger.abilityName),
                        {charid = token.charid, triggerid = key}
                end
            end
        end
    end
    return nil
end

--Client side: every client (players included) polls the document through
--the tip banner's notice channel. Registered by direct table insert so this
--file does not depend on GameHud.lua having loaded first; GameHud.lua
--preserves an existing Tip.notices table.
Tip = rawget(_G, "Tip") or {}
Tip.notices = Tip.notices or {}
local m_noticeText = nil
local m_noticeSince = 0

--Which ability a trigger prompt is for: its guid when it carries one, else
--its ability name, else the card's text.
--- @param trigger ActiveTrigger
--- @return string
local function AbilityKeyOfTrigger(trigger)
    if trigger.abilityGuid then
        return "guid:" .. tostring(trigger.abilityGuid)
    end
    if trigger.abilityName then
        return "name:" .. tostring(trigger.abilityName)
    end
    return "text:" .. tostring(trigger:GetText())
end

--Seconds an accepted save or reaction may go unfinished before the banner
--offers to stop waiting. Long enough for a normal roll and damage to land.
local STUCK_SAVE_SKIP_SECONDS = 30
local STUCK_REACTION_SKIP_SECONDS = 30

--Seconds a hero's prompt card may sit unanswered before the host (when the host
--is not the one answering it) is offered Dismiss on it.
local HOST_DISMISS_SECONDS = 30

--After the host dismisses another player's card, seconds to let that player's
--client act on it (run its On Dismiss steps, complete the AI's marker) before
--the host assumes the client is gone and clears the card and marker itself.
local HOST_DISMISS_FALLBACK_SECONDS = 10

--The waits whose banner subject names a reaction marker (triggerid is a key of
--the hero's pendingAIActivityReactions) and the Skip text each offers.
local SKIPPABLE_WAITS = {
    save = {text = "Skip save", seconds = STUCK_SAVE_SKIP_SECONDS},
    reaction = {text = "Stop waiting", seconds = STUCK_REACTION_SKIP_SECONDS},
}

--Skip for a save or reaction that was accepted but whose cast has not reported
--back ("Waiting for Reyne's Opportunity Attack to finish"): its client crashed,
--disconnected or errored mid-roll, or a player walked away from a roll. The card
--is already gone, so without this nobody has a button and the AI waits
--(EMHPEMCY). Offered to the host and the hero's controller. Skipping only
--releases the AI: the cast is not undone or aborted, a roll still running
--resolves normally, and a skipped save's effect stays for the next save.
---@param doc table the monsterAIWaiting document snapshot
---@param token CharacterToken the hero being waited on
---@return nil|{text: string, press: fun()}
local function StuckReactionSkip(doc, token)
    local reactionId = doc.data.triggerid
    local wait = SKIPPABLE_WAITS[doc.data.key]
    if wait == nil or type(reactionId) ~= "string" then
        return nil
    end
    if not (IsDMOrPlayerHost() or token.canControlAsUser) then
        return nil
    end
    local entry = token.properties:try_get("pendingAIActivityReactions", {})[reactionId]
    if type(entry) ~= "table" or entry.state ~= "resolving"
        or token.properties:try_get("availableTriggers", {})[reactionId] ~= nil then
        return nil
    end
    --Markers from before resolvingSince existed only carry the card's post time.
    local age = EventTimestampAge(entry.resolvingSince or entry.timestamp)
    if age == nil or age < wait.seconds then
        return nil
    end
    return {
        text = wait.text,
        press = function()
            token.properties:CompletePendingAIActivityReaction(entry.activityId, reactionId)
        end,
    }
end

--Whether this user may dismiss the hero's open prompt from the banner.
--answering: this user is the one who answers the hero's prompts (they get
--Dismiss at once). Otherwise the host gets it once the card has sat unanswered
--for HOST_DISMISS_SECONDS, so a player who has gone quiet cannot hold the table.
---@param token CharacterToken
---@param trigger ActiveTrigger the open card
---@param answering boolean
---@return boolean
local function MayDismissWaitedPrompt(token, trigger, answering)
    if trigger.dismissed or trigger.triggered or not trigger:CanDismiss() then
        return false
    end
    if answering then
        return true
    end
    if not IsDMOrPlayerHost() then
        return false
    end
    local age = EventTimestampAge(trigger.timestamp)
    return age ~= nil and age >= HOST_DISMISS_SECONDS
end

--Dismiss the hero's open prompt (and same-ability stacked copies). The client
--that posted the card sees the dismissal, runs its On Dismiss steps and releases
--the AI. byHost: the host dismissed another player's card; if that player's
--client has not acted on it after HOST_DISMISS_FALLBACK_SECONDS (it is gone),
--the host clears the card and completes the AI's marker for it itself.
---@param token CharacterToken
---@param triggerid string
---@param byHost boolean
local function DismissWaitedPrompt(token, triggerid, byHost)
    token:ModifyProperties{
        undoable = false,
        description = "Trigger",
        execute = function()
            local triggers = token.properties:try_get("availableTriggers", {})
            local live = triggers[triggerid]
            if live == nil or live.dismissed or live.triggered then
                return
            end
            live.triggered = false
            live.dismissed = true
            token.properties:DispatchAvailableTrigger(live)

            --one event can stack several prompts of the same ability on a
            --hero (4x The Breath of Dawn Remembered); the AI waits on each
            --in turn, so Dismiss clears them all, not just the one named
            --in the banner (ERRA5PCR). Hidden members of a merged prompt
            --are left to their front card.
            local key = AbilityKeyOfTrigger(live)
            for id,other in pairs(triggers) do
                if id ~= triggerid and not other.dismissed and not other.triggered
                    and not other.mergedInto and other:CanDismiss()
                    and AbilityKeyOfTrigger(other) == key then
                    other.triggered = false
                    other.dismissed = true
                    token.properties:DispatchAvailableTrigger(other)
                end
            end
        end,
    }

    if not byHost then
        return
    end
    dmhub.Schedule(HOST_DISMISS_FALLBACK_SECONDS, function()
        if mod.unloaded or TokenLeftMap(token) then
            return
        end
        local props = token.properties
        local live = props:try_get("availableTriggers", {})[triggerid]
        if live == nil or not live.dismissed then
            --The card's own client handled it.
            return
        end
        local entry = props:try_get("pendingAIActivityReactions", {})[triggerid]
        token:ModifyProperties{
            undoable = false,
            description = "Clear Trigger",
            execute = function()
                props:ClearAvailableTrigger({id = triggerid})
            end,
        }
        if type(entry) == "table" and entry.state ~= "completed" then
            props:CompletePendingAIActivityReaction(entry.activityId, triggerid)
        end
    end)
end

--The banner buttons (see the notice channel in GameHud.lua). The player who
--answers the waited-on hero's prompts gets "Select <hero>" while the hero is
--not selected, and Dismiss when the wait is on a prompt they can dismiss,
--which dismisses the prompt itself. The host gets Dismiss on a card left
--unanswered (MayDismissWaitedPrompt), and the host and the hero's controller
--get Skip on a stuck save or reaction (StuckReactionSkip).
local function WaitingNoticeControls(doc)
    local controls = {}
    local charid = doc.data.charid
    if type(charid) ~= "string" then
        return controls
    end
    local token = dmhub.GetTokenById(charid)
    if token == nil or not token.valid or token.properties == nil then
        return controls
    end
    local skip = StuckReactionSkip(doc, token)
    if skip ~= nil then
        controls.action = skip
        return controls
    end

    local triggerid = doc.data.triggerid
    local trigger = type(triggerid) == "string"
        and token.properties:try_get("availableTriggers", {})[triggerid] or nil

    --activeControllerId is nil when this user is the one best suited to
    --answer the token's prompts; canControlAsUser rules out a player host
    --whose control comes only from hosting the game.
    local answering = token.canControlAsUser and token.activeControllerId == nil
    if not answering then
        if trigger ~= nil and MayDismissWaitedPrompt(token, trigger, false) then
            ---@cast triggerid string
            controls.dismiss = function()
                DismissWaitedPrompt(token, triggerid, true)
            end
        end
        return controls
    end

    local selected = false
    for _,tok in ipairs(dmhub.selectedTokens or {}) do
        if tok.charid == charid then
            selected = true
            break
        end
    end
    if not selected then
        controls.action = {
            text = string.format("Select %s", token.name or "hero"),
            press = function()
                dmhub.SelectToken(charid)
            end,
        }
    end

    if trigger ~= nil and MayDismissWaitedPrompt(token, trigger, true) then
        ---@cast triggerid string
        controls.dismiss = function()
            DismissWaitedPrompt(token, triggerid, false)
        end
    end
    return controls
end

Tip.notices["monster-ai-waiting"] = {
    id = "monster-ai-waiting",
    priority = 1000,
    text = function()
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            m_noticeText = nil
            return nil
        end
        local doc = mod:GetDocumentSnapshot(WAITING_DOC)
        --Every client polls this, so the hero's own client is the one to notice
        --that the save or reaction the AI waits on was accepted by its previous run.
        if SKIPPABLE_WAITS[doc.data.key] ~= nil and type(doc.data.charid) == "string" then
            local waitedOn = dmhub.GetTokenById(doc.data.charid)
            if waitedOn ~= nil and waitedOn.valid and waitedOn.properties ~= nil then
                waitedOn.properties:CompleteReactionsOrphanedByRestart()
            end
        end
        local text = doc.data.text
        if type(text) ~= "string" or text == "" then
            m_noticeText = nil
            return nil
        end
        if text ~= m_noticeText then
            m_noticeText = text
            m_noticeSince = dmhub.Time()
        end
        if dmhub.Time() - m_noticeSince < NOTICE_GRACE_SECONDS then
            return nil
        end
        return text, WaitingNoticeControls(doc)
    end,
}

--"Is the AI running / busy" flag ------------------------------------------
--
--The AI runs only on the machine hosting the game, so no other client can see
--it. The host publishes a small status to this shared document, on change only,
--so every client can ask MonsterAI.IsAIRunningAnywhere / IsAIBusyAnywhere.
--Turn Rewind uses it to refuse rewinding while the AI plays. Not registered for
--checkpoints: a rewind must never roll it back.
--  running: the AI process is running on the publisher's machine
--  busy:    it is playing a monster's turn or is in the middle of an action
--  userid:  who published it (a status from a user who has gone offline, or
--           from this user's own crashed session, is ignored)
local STATUS_DOC = "monsterAIStatus"

--Seconds since a publisher's last contact before its status is treated as stale.
--Same recipe as the online roster (OnlineUsers.lua).
local STATUS_ONLINE_SECONDS = 140

--- @return boolean
local function AIRunningHere()
    return MonsterAI.active == true and MonsterAI.IsAIRunning ~= nil and MonsterAI.IsAIRunning() == true
end

--True while the current turn belongs to a non-player entry, which the AI plays
--whenever it is running.
--- @param q InitiativeQueue|nil
--- @return boolean
local function MonsterTurnUnderway(q)
    return q ~= nil and not q.hidden and not q:ChoosingTurn() and q:IsEntryPlayer(q.currentTurn) == false
end

--- True while the AI running on THIS client is playing a monster's turn or is in
--- the middle of an action (e.g. a monster's triggered free strike on a hero's turn).
--- @return boolean
function MonsterAI.BusyHere()
    if not AIRunningHere() then
        return false
    end
    if creature.GetAIActivityInProgress() ~= nil then
        return true
    end
    return MonsterTurnUnderway(dmhub.initiativeQueue)
end

--The status another client published, or nil if none is live. This client's own
--state is read directly, never from the document.
--- @return table|nil
local function RemoteStatus()
    local data = mod:GetDocumentSnapshot(STATUS_DOC).data
    local userid = data.userid
    if data.running ~= true or type(userid) ~= "string" or userid == dmhub.userid then
        return nil
    end
    local info = dmhub.GetSessionInfo(userid)
    if info == nil or info.loggedOut or (info.timeSinceLastContact or 0) >= STATUS_ONLINE_SECONDS then
        return nil
    end
    return data
end

--- True if the Monster AI is running on any client in the game.
--- @return boolean
function MonsterAI.IsAIRunningAnywhere()
    return AIRunningHere() or RemoteStatus() ~= nil
end

--- True while the Monster AI, on any client, is playing a monster's turn or is in
--- the middle of an action.
--- @return boolean
function MonsterAI.IsAIBusyAnywhere()
    if MonsterAI.BusyHere() then
        return true
    end
    local status = RemoteStatus()
    if status == nil then
        return false
    end
    --A monster turn can start a moment before the host's busy flag arrives.
    return status.busy == true or MonsterTurnUnderway(dmhub.initiativeQueue)
end

--Host side: publish the status whenever it changes. Any client whose own status is
--still in the document after its AI stopped (or after a crash and reload) clears it.
local function PublishStatus()
    local doc = mod:GetDocumentSnapshot(STATUS_DOC)
    local data = doc.data
    local running = AIRunningHere()
    if running then
        local busy = MonsterAI.BusyHere()
        if data.running == true and data.userid == dmhub.userid and (data.busy == true) == busy then
            return
        end
        doc:BeginChange()
        doc.data.running = true
        doc.data.busy = busy
        doc.data.userid = dmhub.userid
        doc:CompleteChange(cond(busy, "Monster AI busy", "Monster AI running"), {undoable = false})
    elseif data.running == true and data.userid == dmhub.userid then
        doc:BeginChange()
        doc.data.running = false
        doc.data.busy = false
        doc:CompleteChange("Monster AI stopped", {undoable = false})
    end
end

dmhub.Coroutine(function()
    while not mod.unloaded do
        local ok, err = pcall(PublishStatus)
        if not ok then
            print("MonsterAI:: status publish failed:", err)
        end
        coroutine.yield(0.2)
    end
end)

--Plan preview ("show me what the monster will do, then wait") ---------------
--
--Before each unit of a monster's turn (one move cycle: "run in and Sword Stab",
--then "run off and Hide"; or a whole minion squad's strike) the host publishes
--the plan to this shared document and waits. Every client shows it from the
--document: a ghost of each monster where it will stand, movement arrows there,
--orange attack arrows from there to its targets, and a preview card in the
--ability sidebar (who acts, how far they move, whom they target, the ability's
--card, then Proceed / Play Entire Turn and the "Monsters Pause Before Acting"
--check). Any player may press the buttons.
--Not registered for checkpoints: a rewind must never bring a preview back.
--  seq:       unique per preview
--  userid:    the host publishing it
--  actorName: who acts ("Clawfish Squad 1", "Goblin Assassin")
--  actors:    charids of the acting monsters (their portraits)
--  attacking: true when the unit attacks ("Advance" rather than "Move")
--  ability:   {charid, name} the ability whose card to show, or nil
--  moves:     {charid, to = loc.str, via = nil|loc.str} movement arrows
--  attacks:   {charid, from = loc.str, target = charid, label, friendly}
--             attack arrows (green for an ally, orange for an enemy)
--  targets:   charids of everyone the action affects, for the card
--  malice:    {cost, pool} for a Malice ability: what it spends of the pool
--  area:      an area ability's {shape = "Cube", locs = loc.str[], caught =
--             charids, x, y (the square to centre the camera on)}, or nil
--  continued: the seq of the preview someone pressed Proceed on
--  playTurn:  the seq of the preview someone pressed Play Entire Turn on
local PREVIEW_DOC = "monsterAIPreview"

--"Monsters Pause Before Acting" unchecked (on the preview card or in Settings):
--no previews for anyone until someone checks it again.
--  by:  the userid who unchecked it
--  run: g_runId of that user's client when they did
--It lapses when that user leaves or restarts the app, so pauses come back on
--each session. (Games from before this held {queue = guid}; that is ignored.)
local PREVIEW_OFF_DOC = "monsterAIPreviewOff"

--These four documents are read only by the AI and its UI, never by a creature's modifiers,
--so their frequent writes must not rebuild every creature (ZQ6SMF8D).
for _,docid in ipairs{WAITING_DOC, STATUS_DOC, PREVIEW_DOC, PREVIEW_OFF_DOC} do
    CreatureCache.RegisterRulesNeutralDocument(docid)
end

--Tells this run of the app apart from earlier ones (a Lua reload makes a new one too).
local g_runId = dmhub.GenerateGuid()

--When the AI previews its plans. Read on the host, where the AI runs.
local g_previewSetting = setting{
    id = "monsterai:previewplans",
    description = "Show the Monster AI's plans and wait for Proceed",
    storage = "preference",
    default = "eotw",
    enum = {
        {value = "eotw", text = "In Encounter of the Week"},
        {value = "always", text = "Always"},
        {value = "never", text = "Never"},
    },
}

--Type it on the host: the AI runs there, and the setting is that machine's preference.
Commands.RegisterMacro{
    name = "aipreview",
    summary = "show the Monster AI's plans before it acts",
    doc = "Usage: /aipreview eotw | always | never\nBefore each monster action the AI shows its movement, its targets and the ability, and waits for anyone to press Proceed. eotw (the default) does this only in Encounter of the Week games. Type it on the machine hosting the game.",
    command = function(str)
        local arg = string.lower(string.gsub(str or "", "^%s*(.-)%s*$", "%1"))
        if arg == "on" then
            arg = "always"
        elseif arg == "off" then
            arg = "never"
        end
        if arg == "eotw" or arg == "always" or arg == "never" then
            g_previewSetting:Set(arg)
        end
        print(string.format("Monster AI plan previews: %s (now %s here); usage /aipreview eotw|always|never",
            g_previewSetting:Get(), MonsterAI.PreviewPlansEnabled() and "on" or "off"))
    end,
}

--- True when the AI on this client should preview each plan and wait for Proceed.
--- @return boolean
function MonsterAI.PreviewPlansEnabled()
    local value = g_previewSetting:Get()
    if value == "always" then
        return true
    elseif value == "never" then
        return false
    end
    --EncounterOfTheWeek loads after this mod, so look it up when asked.
    local eotw = rawget(_G, "EncounterOfTheWeekGame")
    local isEotw = false
    if eotw ~= nil then
        pcall(function() isEotw = eotw.IsEotwGame() == true end)
    end
    return isEotw
end

--- True when someone unchecked "Monsters Pause Before Acting" and it still holds:
--- they are still in the game, in the same run of the app.
--- @return boolean
function MonsterAI.PausesOff()
    local data = mod:GetDocumentSnapshot(PREVIEW_OFF_DOC).data
    local userid = data.by
    if type(userid) ~= "string" then
        return false
    end
    if userid == dmhub.userid then
        return data.run == g_runId
    end
    local info = dmhub.GetSessionInfo(userid)
    return info ~= nil and not info.loggedOut and (info.timeSinceLastContact or 0) < STATUS_ONLINE_SECONDS
end

--- Turn the pauses off (or back on) for everyone. Off lasts until someone turns
--- them back on, or this user leaves or restarts.
--- @param off boolean
function MonsterAI.SetPausesOff(off)
    local doc = mod:GetDocumentSnapshot(PREVIEW_OFF_DOC)
    if off and MonsterAI.PausesOff() then
        return
    end
    if not off and doc.data.by == nil and doc.data.queue == nil then
        return
    end
    doc:BeginChange()
    doc.data.queue = nil
    if off then
        doc.data.by = dmhub.userid
        doc.data.run = g_runId
    else
        doc.data.by = nil
        doc.data.run = nil
    end
    doc:CompleteChange(off and "Monsters stop pausing before acting" or "Monsters pause before acting",
        {undoable = false})
end

--The same switch in Settings > General > Encounter of the Week, so it can be
--changed at any time, not only while a preview card is up. Transient: the
--shared document is the real value, and the loop below keeps the two in step.
local g_pauseSetting
g_pauseSetting = setting{
    id = "monsterai:pausebeforeacting",
    description = "Monsters Pause Before Acting",
    help = "Before each monster action, show what the monster will do and wait for someone to press Proceed. Turning it off turns it off for the whole table until someone turns it back on.",
    storage = "transient",
    section = "EncounterOfTheWeek",
    editor = "check",
    default = true,
    onchange = function()
        MonsterAI.SetPausesOff(g_pauseSetting:Get() ~= true)
    end,
}

dmhub.Coroutine(function()
    while not mod.unloaded do
        local ok, err = pcall(function()
            --our own "off" from before a restart: pauses come back this session.
            local data = mod:GetDocumentSnapshot(PREVIEW_OFF_DOC).data
            if data.by == dmhub.userid and data.run ~= g_runId then
                MonsterAI.SetPausesOff(false)
            end
            local on = not MonsterAI.PausesOff()
            if (g_pauseSetting:Get() == true) ~= on then
                g_pauseSetting:Set(on)
            end
        end)
        if not ok then
            print("MonsterAI:: pause setting sync failed:", err)
        end
        coroutine.yield(0.2)
    end
end)

--Play Entire Turn: the rest of the current initiative entry's turn plays with
--no pauses. Kept on the host, keyed by the turn, so the next turn pauses again.
local g_playTurnKey = nil

local function CurrentTurnKey()
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then
        return nil
    end
    return string.format("%s:%s:%s", tostring(q.guid), tostring(q.round), tostring(q:CurrentInitiativeId()))
end

--- True when the AI should stop and preview its next plan: it runs as the
--- background process on this client, previews are enabled, nobody turned the
--- pauses off, this turn is not being played through, and some hero is played
--- by a person (an AI-only fight has nobody to read the plans).
--- Checked before a preview is built, because building one costs planning work.
--- @return boolean
function MonsterAI.PlanPreviewsOn()
    if not AIRunningHere() or not MonsterAI.PreviewPlansEnabled() or MonsterAI.PausesOff() then
        return false
    end
    if MonsterAI.OnlyAIHeroes() then
        return false
    end
    return g_playTurnKey == nil or g_playTurnKey ~= CurrentTurnKey()
end

--- Host: play the rest of the current turn without pausing (Play Entire Turn).
function MonsterAI.PlayRestOfTurnWithoutPauses()
    g_playTurnKey = CurrentTurnKey()
end

--- Take down whatever preview this client published. Safe to call any time.
function MonsterAI.ClearPlanPreview()
    local doc = mod:GetDocumentSnapshot(PREVIEW_DOC)
    if doc.data.seq == nil then
        return
    end
    doc:BeginChange()
    for k in pairs(doc.data) do
        doc.data[k] = nil
    end
    doc:CompleteChange("Monster AI plan preview cleared", {undoable = false})
end

--- The plan preview on the table now (its seq), or nil once nobody shows one
--- or someone pressed Proceed on it. Any client may ask (narration banners
--- stay up until the preview they played over goes).
--- @return string|nil
function MonsterAI.ShowingPlanPreview()
    local data = mod:GetDocumentSnapshot(PREVIEW_DOC).data
    if data.seq == nil or data.continued == data.seq then
        return nil
    end
    return data.seq
end

--True when the players cannot see the token, so previewing it would give it away.
local function HiddenFromPlayers(token)
    if TokenLeftMap(token) then
        return true
    end
    if token.invisibleToPlayers then
        return true
    end
    local hidden = false
    pcall(function() hidden = token.properties:HasNamedCondition("Hidden") end)
    return hidden
end

local function PreviewName(token)
    local name = nil
    if token ~= nil and token.valid then
        name = token.name
        if (type(name) ~= "string" or name == "") and token.properties ~= nil then
            name = token.properties:try_get("monster_type")
        end
    end
    if type(name) ~= "string" or name == "" then
        return "A monster"
    end
    return name
end

--Plans hold their targets as a token, {token = t, charge = loc}, or a list of
--either. Returns a list of {token, charge}.
local function PreviewTargets(value)
    local result = {}
    local function Add(entry)
        if type(entry) == "userdata" then
            result[#result+1] = {token = entry}
        elseif type(entry) == "table" and type(entry.token) == "userdata" then
            result[#result+1] = {token = entry.token, charge = entry.charge}
        end
    end
    if type(value) == "table" and value.token == nil then
        for _,entry in ipairs(value) do
            Add(entry)
        end
    else
        Add(value)
    end
    return result
end

--Answer the preview on screen: Proceed, or Play Entire Turn (playTurn).
local function AnswerPlanPreview(seq, playTurn)
    local doc = mod:GetDocumentSnapshot(PREVIEW_DOC)
    if doc.data.seq ~= seq or doc.data.continued == seq then
        return
    end
    doc:BeginChange()
    doc.data.continued = seq
    if playTurn then
        doc.data.playTurn = seq
    end
    doc:CompleteChange(playTurn and "Play the monsters' turn" or "Proceed with the monster's action",
        {undoable = false})
end

--The preview that should be on screen now, or nil. A preview left behind by a
--host whose AI has stopped (or crashed) is ignored.
local function LivePlanPreview()
    local data = mod:GetDocumentSnapshot(PREVIEW_DOC).data
    if type(data.seq) ~= "string" or data.continued == data.seq then
        return nil
    end
    if not MonsterAI.IsAIRunningAnywhere() then
        return nil
    end
    return data
end

--The preview card -------------------------------------------------------------
--Sits where the ability card appears when the cast starts (the ability sidebar
--on the right), at that card's width and in the same card style, so the
--preview reads as the top of the ability card.
local PREVIEW_CARD_WIDTH = 346

local g_previewStyles = {
    {
        selectors = {"aiPreviewCard"},
        width = "100%",
        height = "auto",
        flow = "vertical",
        bgcolor = "@bgAlt",
        border = 1,
        borderColor = "@border",
        cornerRadius = 6,
        vmargin = 4,
        hpad = 14,
        vpad = 10,
        borderBox = true,
    },
    {
        selectors = {"aiPreviewRow"},
        width = "100%",
        height = "auto",
        flow = "horizontal",
        vmargin = 4,
    },
    {
        selectors = {"label", "aiPreviewName"},
        fontFace = "Newzald",
        fontSize = 22,
        color = "@fgStrong",
        --not "100% available": a hover relayout measured the label's height at a
        --near-zero width (nine wrapped lines), the card grew under the cursor,
        --the button slid away and unhovered, and the card flickered.
        width = "auto",
        maxWidth = 180,
        height = "auto",
        valign = "center",
        lmargin = 8,
        minFontSize = 14,
    },
    {
        selectors = {"label", "aiPreviewKey"},
        fontSize = 12,
        color = "@fgMuted",
        width = 80,
        height = "auto",
        valign = "center",
        bold = true,
    },
    {
        selectors = {"label", "aiPreviewValue"},
        fontSize = 16,
        color = "@fg",
        width = "100%-80",
        height = "auto",
        valign = "center",
    },
}

--Small token portraits in a wrapping row, named in their tooltips.
local function PreviewPortraits(charids, size)
    local children = {}
    for _,charid in ipairs(charids) do
        local token = dmhub.GetTokenById(charid)
        if token ~= nil and token.valid then
            local name = token.canLocalPlayerSeeName and token.name or nil
            local options = {
                width = size,
                height = size,
                rmargin = 4,
                bmargin = 2,
                valign = "center",
            }
            --set at creation: this runs in the preview coroutine, where writing
            --image.events afterwards would go through LuaStringMap's metamethods.
            if type(name) == "string" and name ~= "" then
                options.hover = function(element)
                    gui.Tooltip(name)(element)
                end
            end
            children[#children+1] = gui.CreateTokenImage(token, options)
        end
    end
    return children
end

--"Advance 4/3/1/1 spaces" from each arrow's path length, in squares.
local function PreviewMovementText(data, steps)
    if #steps == 0 then
        return data.attacking and "None: strikes from where it stands" or "None"
    end
    local counts = {}
    local total = 0
    for _,n in ipairs(steps) do
        counts[#counts+1] = tostring(n)
        total = total + n
    end
    local verb = data.attacking and "Advance" or "Move"
    local unit = (#steps == 1 and total == 1) and "space" or "spaces"
    return string.format("%s %s %s", verb, table.concat(counts, "/"), unit)
end

--The ability's own card, as the sidebar shows it when the cast begins.
local function PreviewAbilityCard(abilityInfo)
    if type(abilityInfo) ~= "table" or type(abilityInfo.charid) ~= "string" then
        return nil
    end
    local token = dmhub.GetTokenById(abilityInfo.charid)
    if token == nil or not token.valid or token.properties == nil then
        return nil
    end
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == abilityInfo.name then
            --Show the melee or ranged version the AI said it will cast. Previews from
            --older versions don't say, so fall back to the creature's chosen stance.
            local shown = ability:GetActiveVariation(token)
            if ability.meleeAndRanged and abilityInfo.variation == "melee" then
                shown = ability.meleeVariation
            elseif ability.meleeAndRanged and abilityInfo.variation == "ranged" then
                shown = ability.rangedVariation
            end
            local ok, card = pcall(CreateAbilityTooltip, shown, {
                token = token,
                width = PREVIEW_CARD_WIDTH,
                maxHeight = math.max(200, dmhub.screenDimensionsBelowTitlebar.y - 420),
            })
            if ok and card ~= nil then
                card:MakeNonInteractiveRecursive()
                return card
            end
            return nil
        end
    end
    return nil
end

local function BuildPlanPreviewPanel(data, steps)
    local seq = data.seq

    --Targets, in order, once each: the full list when the host sent one (it
    --includes a caster acting on itself), else the attack arrows' targets.
    local targetIds = {}
    local seen = {}
    for _,charid in ipairs(type(data.targets) == "table" and data.targets or {}) do
        if type(charid) == "string" and not seen[charid] then
            seen[charid] = true
            targetIds[#targetIds+1] = charid
        end
    end
    for _,attack in ipairs(data.attacks or {}) do
        if type(attack.target) == "string" and not seen[attack.target] then
            seen[attack.target] = true
            targetIds[#targetIds+1] = attack.target
        end
    end

    local infoRows = {
        --who acts
        gui.Panel{
            classes = {"aiPreviewRow"},
            gui.Panel{
                width = "auto",
                height = "auto",
                maxWidth = 150,
                flow = "horizontal",
                wrap = true,
                valign = "center",
                children = PreviewPortraits(data.actors or {}, 32),
            },
            gui.Label{
                classes = {"aiPreviewName"},
                text = data.actorName or "Monster",
            },
        },
    }
    --a Malice ability that moves no one has no movement to describe.
    if #steps > 0 or type(data.malice) ~= "table" then
        infoRows[#infoRows+1] = gui.Panel{
            classes = {"aiPreviewRow"},
            gui.Label{classes = {"aiPreviewKey"}, text = "MOVEMENT"},
            gui.Label{classes = {"aiPreviewValue"}, text = PreviewMovementText(data, steps)},
        }
    end
    local malice = data.malice
    if type(malice) == "table" and type(malice.cost) == "number" then
        local text = string.format("Spends %d", malice.cost)
        if type(malice.pool) == "number" then
            text = string.format("Spends %d (%d left)", malice.cost, math.max(0, malice.pool - malice.cost))
        end
        infoRows[#infoRows+1] = gui.Panel{
            classes = {"aiPreviewRow"},
            gui.Label{classes = {"aiPreviewKey"}, text = "MALICE"},
            gui.Label{classes = {"aiPreviewValue"}, text = text},
        }
    end
    local area = data.area
    if type(area) == "table" and type(area.locs) == "table" then
        --"Cube target": click it to look at the area; then whoever it catches.
        local centerx, centery = area.x, area.y
        local children = {
            gui.Panel{
                classes = {"bordered", "hoverable"},
                bgimage = true,
                width = "auto",
                height = "auto",
                hpad = 8,
                vpad = 3,
                rmargin = 6,
                bmargin = 2,
                borderBox = true,
                valign = "center",
                click = function()
                    if type(centerx) == "number" and type(centery) == "number" then
                        dmhub.CenterOnLoc{x = centerx, y = centery, smooth = true}
                    end
                end,
                gui.Label{
                    classes = {"aiPreviewValue"},
                    width = "auto",
                    text = string.format("%s target", area.shape or "Area"),
                },
            },
        }
        for _,portrait in ipairs(PreviewPortraits(area.caught or {}, 40)) do
            children[#children+1] = portrait
        end
        infoRows[#infoRows+1] = gui.Panel{
            classes = {"aiPreviewRow"},
            gui.Label{classes = {"aiPreviewKey"}, text = "TARGETS"},
            gui.Panel{
                width = "100%-80",
                height = "auto",
                flow = "horizontal",
                wrap = true,
                valign = "center",
                children = children,
            },
        }
    elseif #targetIds > 0 then
        infoRows[#infoRows+1] = gui.Panel{
            classes = {"aiPreviewRow"},
            gui.Label{classes = {"aiPreviewKey"}, text = "TARGETS"},
            gui.Panel{
                width = "100%-80",
                height = "auto",
                flow = "horizontal",
                wrap = true,
                valign = "center",
                children = PreviewPortraits(targetIds, #targetIds > 8 and 28 or 40),
            },
        }
    end

    return gui.Panel{
        styles = ThemeEngine.MergeStyles(g_previewStyles),
        width = PREVIEW_CARD_WIDTH,
        height = "auto",
        flow = "vertical",
        halign = "center",
        valign = "center",

        gui.Panel{
            classes = {"aiPreviewCard"},
            bgimage = "panels/square.png",
            children = infoRows,
        },

        PreviewAbilityCard(data.ability),

        gui.Panel{
            classes = {"aiPreviewCard"},
            bgimage = "panels/square.png",
            gui.Check{
                text = "Monsters Pause Before Acting",
                value = true,
                width = "100%",
                change = function(element)
                    if not element.value then
                        --off for everyone until someone checks it again (here or in
                        --Settings); this action goes ahead too.
                        MonsterAI.SetPausesOff(true)
                        AnswerPlanPreview(seq, false)
                    end
                end,
            },
            gui.Panel{
                classes = {"aiPreviewRow"},
                tmargin = 8,
                gui.Button{
                    classes = {"sizeM"},
                    text = "Proceed",
                    halign = "left",
                    click = function()
                        AnswerPlanPreview(seq, false)
                    end,
                },
                gui.Button{
                    classes = {"sizeM"},
                    text = "Play Entire Turn",
                    halign = "right",
                    click = function()
                        AnswerPlanPreview(seq, true)
                    end,
                },
            },
        },
    }
end

--What this client shows for the current preview, so it can take it down.
local g_previewDrawn = {seq = nil, markers = {}, panel = nil}

local function ClearDrawnPlanPreview()
    for _,marker in ipairs(g_previewDrawn.markers) do
        pcall(function() marker:Destroy() end)
    end
    local panel = g_previewDrawn.panel
    if panel ~= nil and panel.valid then
        panel:DestroySelf()
    end
    g_previewDrawn = {seq = nil, markers = {}, panel = nil}
end

local function DrawPlanPreview(data)
    local steps = {}
    for _,move in ipairs(data.moves or {}) do
        local token = dmhub.GetTokenById(move.charid)
        if token ~= nil and token.valid and type(move.to) == "string" then
            local to = core.Loc(move.to)
            --separate: each monster gets an arrow of its own (a whole squad shows
            --at once) instead of the one shared arrow a drag uses.
            local options = {separate = true}
            if type(move.via) == "string" then
                options.waypoints = {core.Loc(move.via)}
            end
            pcall(function()
                local result = token:MarkMovementArrow(to, options)
                if result ~= nil then
                    if result.marker ~= nil then
                        g_previewDrawn.markers[#g_previewDrawn.markers+1] = result.marker
                    end
                    if result.path ~= nil and result.path.numSteps > 0 then
                        steps[#steps+1] = result.path.numSteps
                    end
                end
            end)
            --a ghost of the monster where it will stand when it acts.
            pcall(function()
                local ghost = token:CreateGhost(to)
                if ghost ~= nil then
                    g_previewDrawn.markers[#g_previewDrawn.markers+1] = ghost
                end
            end)
        end
    end
    for _,attack in ipairs(data.attacks or {}) do
        local attacker = dmhub.GetTokenById(attack.charid)
        local target = dmhub.GetTokenById(attack.target)
        if attacker ~= nil and attacker.valid and target ~= nil and target.valid then
            pcall(function()
                local fromLoc = type(attack.from) == "string" and core.Loc(attack.from) or nil
                --orange, so attacks read apart from the red movement arrows;
                --green for an ally (a buff or a heal).
                local marker = dmhub.MarkLineOfSight(attacker, target,
                    attacker.properties:GetPierceWalls(), attack.friendly and "green" or "orange", nil, fromLoc)
                if marker ~= nil then
                    if type(attack.label) == "string" and attack.label ~= "" then
                        marker:AddLabel(attack.label, attack.friendly and "buff" or "debuff")
                    end
                    g_previewDrawn.markers[#g_previewDrawn.markers+1] = marker
                end
            end)
        end
    end

    --an area ability's area, outlined in the attack arrows' orange.
    local area = data.area
    if type(area) == "table" and type(area.locs) == "table" and #area.locs > 0 then
        pcall(function()
            local locs = {}
            for _,str in ipairs(area.locs) do
                locs[#locs+1] = core.Loc(str)
            end
            local marker = dmhub.MarkLocs{locs = locs, color = "#ff9a1a", style = "solid"}
            if marker ~= nil then
                g_previewDrawn.markers[#g_previewDrawn.markers+1] = marker
            end
        end)
    end

    --the card, in the ability sidebar.
    local gh = rawget(GameHud, "instance")
    local host = gh ~= nil and rawget(gh, "abilityDisplayPanel") or nil
    if host ~= nil and host.valid then
        local ok, panel = pcall(BuildPlanPreviewPanel, data, steps)
        if ok and panel ~= nil then
            host:AddChild(panel)
            g_previewDrawn.panel = panel
        elseif not ok then
            print("MonsterAI:: plan preview card failed:", panel)
        end
    end
end

--A roll this client must make (a trigger's roll prompted mid-preview, say)
--mounts in the same ability sidebar as the preview card, so the two would
--overlap. rawget: CharacterPanel belongs to the codex, not this mod.
local function RollDialogShown()
    local characterPanel = rawget(_G, "CharacterPanel")
    if characterPanel == nil or characterPanel.AnyRollDialogShown == nil then
        return false
    end
    local ok, shown = pcall(characterPanel.AnyRollDialogShown)
    return ok and shown == true
end

--Every client, the host included, shows the preview from the document.
dmhub.Coroutine(function()
    while not mod.unloaded do
        local ok, err = pcall(function()
            local data = LivePlanPreview()
            local seq = data ~= nil and data.seq or nil
            if seq ~= g_previewDrawn.seq then
                ClearDrawnPlanPreview()
                if data ~= nil then
                    g_previewDrawn.seq = seq
                    DrawPlanPreview(data)
                end
            end
            --the card steps aside while the roll is up and comes back after it;
            --the arrows stay on the map.
            local panel = g_previewDrawn.panel
            if panel ~= nil and panel.valid then
                panel:SetClass("collapsed", RollDialogShown())
            end
        end)
        if not ok then
            print("MonsterAI:: plan preview draw failed:", err)
        end
        coroutine.yield(0.1)
    end
    ClearDrawnPlanPreview()
end)

MonsterAI.maliceAbilityMinimumScore = 0.65
MonsterAI.maliceAbilityRepeatPenalty = 0.20
MonsterAI.areaTelegraphBlinks = 3
MonsterAI.areaTelegraphOnTime = 0.35
MonsterAI.areaTelegraphOffTime = 0.15

MonsterAI.activeTactics = {}

local g_moveResultExecuted = "executed"
local g_moveResultFailed = "failed"
local g_moveResultUnsafe = "unsafe"
local g_moveResultNone = "none"

--------------------------------------------------------------------------------
-- Profiler (dev only): where does Monster AI thinking time go?
-- Turn it on with /aiprofile on (the dev:aiprofile preference). Each monster
-- turn then prints an "AIPERF::" report to Player.log covering the initiative
-- choice that picked it and the turn itself. It measures:
--  * sections: named blocks that never yield (ProfBegin/ProfEnd), kept as a
--    call tree plus a flat list ranked by self time (time not spent inside a
--    nested section).
--  * slices: each stretch the AI runs before it yields back to the engine.
--    Nothing else on the main thread runs during a slice, so the longest
--    slice is the hitch a player sees.
--  * phases: wall-clock spans that may yield (the turn, one actor, one move's
--    execution), with the AI compute spent inside each.
--  * frames: the real interval between frames while a phase is open.
-- os.clock is wall time on Windows at 1ms resolution: one short call reads
-- as 0 or 1ms, but totals over many calls average out correctly.
--------------------------------------------------------------------------------
local function ProfNow()
    return os.clock()*1000
end

local function NewProfNode(name)
    return {name = name, count = 0, total = 0, self = 0, max = 0, children = {}}
end

--Everything gathered since the last report.
---@class MonsterAIProfile
---@field enabled boolean
---@field startedAt number
---@field root table call tree: {name, count, total, self, max, children}
---@field flat table<string, table> section name -> {count, total, self, max}
---@field counters table<string, number>
---@field stack table[] open sections, innermost last
---@field sliceDepth number 1 while the outermost AI resume is running
---@field sliceStart number
---@field sliceTop table<string, number>|nil top-level section time in this slice
---@field computeTotal number
---@field slices table
---@field openPhases table[]
---@field timeline table[]
---@field frames table
---@field pendingReport string|nil

---@param enabled boolean
---@return MonsterAIProfile
local function NewProfile(enabled)
    return {
        enabled = enabled,
        startedAt = ProfNow(),
        root = NewProfNode("all"),
        flat = {},
        counters = {},
        stack = {},
        sliceDepth = 0,
        sliceStart = 0,
        sliceTop = nil,
        computeTotal = 0,
        slices = {count = 0, total = 0, max = 0, over16 = 0, over50 = 0, over100 = 0, over250 = 0, longest = {}},
        openPhases = {},
        timeline = {},
        frames = {count = 0, total = 0, max = 0, over50 = 0, over100 = 0, over250 = 0},
        pendingReport = nil,
    }
end

local g_prof = NewProfile(false)
---@type string|nil
local g_lastProfileReport = nil
local g_frameMonitorRunning = false

local function ResetProfile()
    g_prof = NewProfile(g_prof.enabled)
end

local g_profileSetting
g_profileSetting = setting{
    id = "dev:aiprofile",
    description = "Profile the Monster AI (AIPERF:: reports in Player.log)",
    default = false,
    storage = "preference",
    onchange = function()
        g_prof.enabled = g_profileSetting:Get() == true
    end,
}
pcall(function()
    g_prof.enabled = g_profileSetting:Get() == true
end)

--Open a named section. A section must not yield; close it with ProfEnd.
--Returns nil when profiling is off, and ProfEnd accepts that.
---@param name string
---@return table|nil
local function ProfBegin(name)
    local prof = g_prof
    if not prof.enabled then
        return nil
    end
    local stack = prof.stack
    local parent = stack[#stack]
    local parentNode = parent ~= nil and parent.node or prof.root
    local node = parentNode.children[name]
    if node == nil then
        node = NewProfNode(name)
        parentNode.children[name] = node
    end
    local frame = {name = name, node = node, start = ProfNow(), child = 0, open = true}
    stack[#stack+1] = frame
    return frame
end

local function ProfAccumulate(entry, elapsed, selfTime)
    entry.count = entry.count + 1
    entry.total = entry.total + elapsed
    entry.self = entry.self + selfTime
    if elapsed > entry.max then
        entry.max = elapsed
    end
end

--Close a section. Also closes sections an error left open inside it. Safe to
--call more than once, so every exit path of a function can call it.
---@param frame table|nil
local function ProfEnd(frame)
    if frame == nil or not frame.open then
        return
    end
    local prof = g_prof
    local stack = prof.stack
    local now = ProfNow()
    while #stack > 0 do
        local top = stack[#stack]
        stack[#stack] = nil
        top.open = false
        local elapsed = now - top.start
        ProfAccumulate(top.node, elapsed, elapsed - top.child)
        local flat = prof.flat[top.name]
        if flat == nil then
            flat = {count = 0, total = 0, self = 0, max = 0}
            prof.flat[top.name] = flat
        end
        ProfAccumulate(flat, elapsed, elapsed - top.child)
        local parent = stack[#stack]
        if parent ~= nil then
            parent.child = parent.child + elapsed
        elseif prof.sliceTop ~= nil then
            prof.sliceTop[top.name] = (prof.sliceTop[top.name] or 0) + elapsed
        end
        if top == frame then
            break
        end
    end
end

--Add n to a named counter (tiles searched, probes fired, cache hits...).
---@param name string
---@param n? number
local function ProfCount(name, n)
    local prof = g_prof
    if prof.enabled then
        prof.counters[name] = (prof.counters[name] or 0) + (n or 1)
    end
end

--AI compute so far, including the slice now running.
local function ProfComputeNow()
    local prof = g_prof
    local result = prof.computeTotal
    if prof.sliceDepth > 0 then
        result = result + (ProfNow() - prof.sliceStart)
    end
    return result
end

--Open a wall-clock phase. Unlike a section, a phase may yield.
---@param name string
---@return table|nil
local function ProfPhaseBegin(name)
    local prof = g_prof
    if not prof.enabled then
        return nil
    end
    local entry = {name = name, depth = #prof.openPhases, wall = nil, compute = 0, maxSlice = 0, slices = 0}
    prof.timeline[#prof.timeline+1] = entry
    local phase = {
        prof = prof,
        entry = entry,
        start = ProfNow(),
        computeStart = ProfComputeNow(),
        slicesStart = prof.slices.count,
        maxSlice = 0,
    }
    prof.openPhases[#prof.openPhases+1] = phase
    return phase
end

---@param phase table|nil
---@param detail? string
local function ProfPhaseEnd(phase, detail)
    if phase == nil or phase.prof ~= g_prof or phase.closed then
        return
    end
    local prof = g_prof
    --close phases an error left open inside this one first.
    while #prof.openPhases > 0 and prof.openPhases[#prof.openPhases] ~= phase do
        ProfPhaseEnd(prof.openPhases[#prof.openPhases], "left open")
    end
    phase.closed = true
    if prof.openPhases[#prof.openPhases] == phase then
        prof.openPhases[#prof.openPhases] = nil
    end
    local entry = phase.entry
    entry.wall = ProfNow() - phase.start
    entry.compute = ProfComputeNow() - phase.computeStart
    entry.slices = prof.slices.count - phase.slicesStart
    entry.maxSlice = phase.maxSlice
    if prof.sliceDepth > 0 then
        entry.maxSlice = math.max(entry.maxSlice, ProfNow() - prof.sliceStart)
    end
    entry.detail = detail
end

--Sample real frame intervals while a phase is open. One coroutine at most.
local function EnsureFrameMonitor()
    if g_frameMonitorRunning then
        return
    end
    g_frameMonitorRunning = true
    dmhub.Coroutine(function()
        local last = ProfNow()
        while not mod.unloaded and g_prof.enabled do
            coroutine.yield(0)
            local now = ProfNow()
            local dt = now - last
            last = now
            if #g_prof.openPhases > 0 then
                local frames = g_prof.frames
                frames.count = frames.count + 1
                frames.total = frames.total + dt
                frames.max = math.max(frames.max, dt)
                if dt > 50 then frames.over50 = frames.over50 + 1 end
                if dt > 100 then frames.over100 = frames.over100 + 1 end
                if dt > 250 then frames.over250 = frames.over250 + 1 end
            end
        end
        g_frameMonitorRunning = false
    end)
end

local function ProfReportNow(label)
    local prof = g_prof
    local lines = {}
    local function add(fmt, ...)
        lines[#lines+1] = "AIPERF:: " .. string.format(fmt, ...)
    end

    local slices = prof.slices
    local frames = prof.frames
    add("===== Monster AI profile: %s =====", tostring(label))
    add("AI compute %.0fms in %d slices over %.1fs wall; longest slice %.0fms; slices >16ms: %d, >50ms: %d, >100ms: %d, >250ms: %d",
        slices.total, slices.count, (ProfNow() - prof.startedAt)/1000, slices.max,
        slices.over16, slices.over50, slices.over100, slices.over250)
    if frames.count > 0 then
        add("frames %d, mean %.1fms, longest %.0fms; >50ms: %d, >100ms: %d, >250ms: %d",
            frames.count, frames.total/frames.count, frames.max, frames.over50, frames.over100, frames.over250)
    end

    add("--- longest slices (the hitches) ---")
    for _,slice in ipairs(slices.longest) do
        add("%7.0fms  during [%s]  top: %s", slice.ms, slice.phase, slice.top)
    end

    add("--- phases (wall includes animation and waits; compute is AI work) ---")
    for _,entry in ipairs(prof.timeline) do
        add("%s%-60s wall %7.0fms  compute %7.0fms  slices %4d  longest slice %6.0fms%s",
            string.rep("  ", entry.depth), entry.name, entry.wall or -1, entry.compute,
            entry.slices, entry.maxSlice, entry.detail ~= nil and ("  " .. entry.detail) or "")
    end

    add("--- sections by self time (ms) ---")
    local flatNames = {}
    for name,_ in pairs(prof.flat) do
        flatNames[#flatNames+1] = name
    end
    table.sort(flatNames, function(a, b) return prof.flat[a].self > prof.flat[b].self end)
    add("%9s %9s %8s %7s %8s  %s", "self", "total", "count", "max", "avg(us)", "section")
    for i=1,math.min(40, #flatNames) do
        local entry = prof.flat[flatNames[i]]
        add("%9.0f %9.0f %8d %7.0f %8.1f  %s", entry.self, entry.total, entry.count, entry.max,
            entry.count > 0 and entry.total*1000/entry.count or 0, flatNames[i])
    end

    local counterNames = {}
    for name,_ in pairs(prof.counters) do
        counterNames[#counterNames+1] = name
    end
    table.sort(counterNames)
    if #counterNames > 0 then
        add("--- counters ---")
        for _,name in ipairs(counterNames) do
            add("%10d  %s", prof.counters[name], name)
        end
    end

    --The call tree, pruned to nodes worth at least 0.5% of the measured time.
    local rootTotal = 0
    for _,child in pairs(prof.root.children) do
        rootTotal = rootTotal + child.total
    end
    local threshold = math.max(2, rootTotal*0.005)
    add("--- call tree (inclusive ms / self ms / calls), nodes >= %.0fms ---", threshold)
    local function walk(node, depth)
        local children = {}
        for _,child in pairs(node.children) do
            if child.total >= threshold then
                children[#children+1] = child
            end
        end
        table.sort(children, function(a, b) return a.total > b.total end)
        for _,child in ipairs(children) do
            add("%s%s  %.0f / %.0f / %d", string.rep("  ", depth), child.name, child.total, child.self, child.count)
            if depth < 12 then
                walk(child, depth + 1)
            end
        end
    end
    walk(prof.root, 0)

    g_lastProfileReport = table.concat(lines, "\n")
    for _,line in ipairs(lines) do
        print(line)
    end
    ResetProfile()
end

--Ask for a report. Inside a slice it waits for the slice to end, so the
--slice's own time is counted and nothing is reset under running code.
---@param label string
local function ProfRequestReport(label)
    local prof = g_prof
    if not prof.enabled then
        return
    end
    if prof.sliceDepth > 0 then
        prof.pendingReport = label
    else
        ProfReportNow(label)
    end
end

--Called around each coroutine.resume of the AI. Only the outermost resume
--counts: nested RunYieldingFunction calls resume within the same slice.
local function ProfSliceBegin()
    local prof = g_prof
    if prof.sliceDepth > 0 or not prof.enabled then
        return false
    end
    EnsureFrameMonitor()
    prof.sliceDepth = 1
    prof.sliceStart = ProfNow()
    prof.sliceTop = {}
    prof.stack = {}
    return true
end

local function ProfSliceEnd()
    local prof = g_prof
    if prof.sliceDepth == 0 then
        return
    end
    --close anything left open across a yield or by an error.
    if #prof.stack > 0 then
        ProfEnd(prof.stack[1])
    end
    local elapsed = ProfNow() - prof.sliceStart
    prof.sliceDepth = 0
    prof.computeTotal = prof.computeTotal + elapsed
    local slices = prof.slices
    slices.count = slices.count + 1
    slices.total = slices.total + elapsed
    slices.max = math.max(slices.max, elapsed)
    if elapsed > 16 then slices.over16 = slices.over16 + 1 end
    if elapsed > 50 then slices.over50 = slices.over50 + 1 end
    if elapsed > 100 then slices.over100 = slices.over100 + 1 end
    if elapsed > 250 then slices.over250 = slices.over250 + 1 end
    for _,phase in ipairs(prof.openPhases) do
        phase.maxSlice = math.max(phase.maxSlice, elapsed)
    end

    local longest = slices.longest
    if elapsed >= 5 and (#longest < 12 or elapsed > longest[#longest].ms) then
        local topNames = {}
        for name,_ in pairs(prof.sliceTop or {}) do
            topNames[#topNames+1] = name
        end
        table.sort(topNames, function(a, b) return prof.sliceTop[a] > prof.sliceTop[b] end)
        local parts = {}
        for i=1,math.min(4, #topNames) do
            parts[#parts+1] = string.format("%s %.0fms", topNames[i], prof.sliceTop[topNames[i]])
        end
        local phase = prof.openPhases[#prof.openPhases]
        longest[#longest+1] = {
            ms = elapsed,
            phase = phase ~= nil and phase.entry.name or "no phase",
            top = #parts > 0 and table.concat(parts, ", ") or "no sections",
        }
        table.sort(longest, function(a, b) return a.ms > b.ms end)
        while #longest > 12 do
            longest[#longest] = nil
        end
    end
    prof.sliceTop = nil

    if prof.pendingReport ~= nil then
        local label = prof.pendingReport
        prof.pendingReport = nil
        ProfReportNow(label)
    end
end

--Wrap a method so each call is a section. Only for methods that never yield.
local function ProfWrapMethod(tbl, key, name)
    local fn = tbl[key]
    if type(fn) ~= "function" then
        return
    end
    tbl[key] = function(...)
        if not g_prof.enabled then
            return fn(...)
        end
        local frame = ProfBegin(name)
        local results = table.pack(fn(...))
        ProfEnd(frame)
        return table.unpack(results, 1, results.n)
    end
end

--Exported for the panel thread and band files.
MonsterAI.ProfBegin = ProfBegin
MonsterAI.ProfEnd = ProfEnd
MonsterAI.ProfCount = ProfCount
MonsterAI.ProfPhaseBegin = ProfPhaseBegin
MonsterAI.ProfPhaseEnd = ProfPhaseEnd
MonsterAI.ProfRequestReport = ProfRequestReport

---@return string|nil
function MonsterAI.ProfLastReport()
    return g_lastProfileReport
end

---@return boolean
function MonsterAI.ProfEnabled()
    return g_prof.enabled
end

Commands.RegisterMacro{
    name = "aiprofile",
    summary = "profile the Monster AI",
    doc = "Usage: /aiprofile on | off | report | reset\nWhile on, each monster turn prints an AIPERF:: timing report to Player.log (the initiative choice plus the turn). report prints what has been gathered so far; reset discards it.",
    command = function(str)
        local arg = string.lower(string.gsub(str or "", "^%s*(.-)%s*$", "%1"))
        if arg == "on" or arg == "off" then
            g_profileSetting:Set(arg == "on")
            g_prof.enabled = arg == "on"
            print(string.format("AIPERF:: profiling %s", arg))
        elseif arg == "report" then
            ProfReportNow("manual report")
        elseif arg == "reset" then
            ResetProfile()
            print("AIPERF:: profile reset")
        else
            print(string.format("AIPERF:: profiling is %s; usage /aiprofile on|off|report|reset",
                g_prof.enabled and "on" or "off"))
        end
    end,
}

-- Shared across per-turn AI instances, but never saved or synchronized.
local g_maliceEncounterId = nil
local g_maliceAbilitiesUsed = {}

local function MaliceAbilityHistory(queue)
    local encounterId = queue ~= nil and not queue.hidden and queue.guid or nil
    if encounterId ~= g_maliceEncounterId then
        g_maliceEncounterId = encounterId
        g_maliceAbilitiesUsed = {}
    end
    return g_maliceAbilitiesUsed
end

local function MaliceAbilityHistoryKey(ability)
    return ability:try_get("guid") or ability.name
end

local g_aiLogFieldOrder = {
    "turn",
    "round",
    "cycle",
    "actor",
    "actorId",
    "monster",
    "category",
    "move",
    "ability",
    "action",
    "prompt",
    "trigger",
    "score",
    "threshold",
    "reason",
    "plan",
    "from",
    "to",
    "targets",
    "result",
    "duration",
}

local g_aiLogCategoryNames = {
    ["Main Actions"] = "Main Action",
    ["Basic Strikes"] = "Basic Strike",
    ["Maneuvers"] = "Maneuver",
    ["Malice Abilities"] = "Malice Ability",
    ["Villain Actions"] = "Villain Action",
    ["Tactics"] = "Tactic",
    ["Behaviors"] = "Behavior",
}

local function AILogText(value)
    local result = tostring(value or "")
    result = string.gsub(result, "[\r\n\t]+", " ")
    result = string.gsub(result, "|", "/")
    result = string.gsub(result, '"', '\\"')
    return result
end

local function AILogValue(value)
    if type(value) == "number" then
        if value == math.floor(value) then
            return tostring(value)
        end
        return string.format("%.3f", value)
    elseif type(value) == "boolean" then
        return tostring(value)
    end
    return string.format('"%s"', AILogText(value))
end

function MonsterAI.TokenLogName(token)
    if token == nil then
        return "none"
    end

    local result = nil
    pcall(function()
        result = creature.GetTokenDescription(token)
    end)
    if result == nil or result == "" then
        result = token.charid or "unknown token"
    end
    return AILogText(result)
end

function MonsterAI.LocLogName(loc)
    if loc == nil then
        return "none"
    end

    local result = nil
    pcall(function()
        result = string.format("(%d,%d,%d)", loc.x, loc.y, loc.altitude or 0)
    end)
    return result or "unknown location"
end

function MonsterAI.TargetsLogName(targets)
    local result = {}
    for _,targetInfo in ipairs(targets or {}) do
        local token = nil
        local loc = nil
        pcall(function()
            token = targetInfo.token
            loc = targetInfo.loc
        end)
        if token == nil then
            local charid = nil
            pcall(function() charid = targetInfo.charid end)
            if charid ~= nil then
                token = targetInfo
            end
        end

        if token ~= nil and token.charid ~= nil then
            result[#result+1] = string.format("%s [%s]",
                MonsterAI.TokenLogName(token), AILogText(token.charid))
        elseif loc ~= nil then
            result[#result+1] = MonsterAI.LocLogName(loc)
        end
    end
    if #result == 0 then
        return "none"
    end
    return table.concat(result, ", ")
end

function MonsterAI.TargetScoresLogName(targets)
    local result = {}
    for _,targetInfo in ipairs(targets or {}) do
        if targetInfo.token ~= nil then
            local detail = string.format("%s edges=%s",
                MonsterAI.TokenLogName(targetInfo.token), tostring(targetInfo.edges or 0))
            if targetInfo.edgeReasons ~= nil and #targetInfo.edgeReasons > 0 then
                detail = detail .. " [" .. table.concat(targetInfo.edgeReasons, ", ") .. "]"
            end
            result[#result+1] = detail
        end
    end
    if #result == 0 then
        return "none"
    end
    return table.concat(result, "; ")
end

function MonsterAI.AbilitiesLogName(abilities)
    local result = {}
    for _,ability in ipairs(abilities or {}) do
        local abilityName = nil
        if type(ability) == "string" then
            abilityName = ability
        else
            pcall(function() abilityName = ability.name end)
        end
        result[#result+1] = AILogText(abilityName or ability)
    end
    if #result == 0 then
        return "none"
    end
    return table.concat(result, ", ")
end

function MonsterAI.AbilityActionLogName(ability)
    if ability == nil then
        return "Unknown Action"
    end
    if ability:try_get("villainAction") ~= nil or ability.categorization == "Villain Action" then
        return "Villain Action"
    end

    local resourceid = ability:ActionResource()
    if resourceid == CharacterResource.actionResourceId then
        return "Main Action"
    elseif resourceid == CharacterResource.maneuverResourceId then
        return "Maneuver"
    elseif resourceid == CharacterResource.freeManeuverResourceId then
        return "Free Maneuver"
    elseif resourceid == CharacterResource.triggerResourceId then
        return "Triggered Action"
    elseif resourceid == CharacterResource.villainActionId then
        return "Villain Action"
    elseif ability.categorization == "Malice" then
        return "Malice Ability"
    elseif ability.categorization == "Move" then
        return "Move"
    elseif resourceid == nil then
        return "Free Action"
    end

    local resources = dmhub.GetTable(CharacterResource.tableName) or {}
    local resourceInfo = resources[resourceid]
    if resourceInfo ~= nil and resourceInfo.name ~= nil then
        return resourceInfo.name
    end
    return string.format("Other Action (%s)", tostring(resourceid))
end

function MonsterAI.AbilityActionsLogName(abilities)
    local result = {}
    local seen = {}
    for _,ability in ipairs(abilities or {}) do
        local name = MonsterAI.AbilityActionLogName(ability)
        if not seen[name] then
            seen[name] = true
            result[#result+1] = name
        end
    end
    if #result == 0 then
        return "No Ability Action"
    end
    return table.concat(result, ", ")
end

function MonsterAI.MoveCategoryLogName(move)
    if move == nil then
        return "Unknown Move"
    end
    return g_aiLogCategoryNames[move.category] or move.category or "Main Action"
end

function MonsterAI.ScoringPlanLogName(scoringInfo)
    if type(scoringInfo) ~= "table" then
        return "none"
    end

    local result = {}
    if scoringInfo.loc ~= nil then
        result[#result+1] = "move-to " .. MonsterAI.LocLogName(scoringInfo.loc)
    end
    if scoringInfo.targetLoc ~= nil then
        result[#result+1] = "aim-at " .. MonsterAI.LocLogName(scoringInfo.targetLoc)
    elseif scoringInfo.center ~= nil then
        result[#result+1] = "center-on " .. MonsterAI.LocLogName(scoringInfo.center)
    end
    if scoringInfo.targets ~= nil then
        result[#result+1] = "targets " .. MonsterAI.TargetsLogName(scoringInfo.targets)
    end
    if scoringInfo.enemies ~= nil or scoringInfo.allies ~= nil then
        result[#result+1] = string.format("enemies=%s allies=%s",
            tostring(scoringInfo.enemies or 0), tostring(scoringInfo.allies or 0))
    end
    if scoringInfo.mode ~= nil then
        result[#result+1] = "mode=" .. tostring(scoringInfo.mode)
    end
    if scoringInfo.reason ~= nil then
        result[#result+1] = AILogText(scoringInfo.reason)
    end
    if #result == 0 then
        return "no additional plan details"
    end
    return table.concat(result, "; ")
end

function MonsterAI:LogDecision(event, fields)
    if self:try_get("_tmp_suppressDecisionLogs", false) then
        return
    end

    fields = fields or {}
    local values = {}
    local context = self:try_get("_tmp_aiLogContext") or {}
    for key,value in pairs(context) do
        values[key] = value
    end
    for key,value in pairs(fields) do
        values[key] = value
    end

    local parts = {"AI:: " .. event}
    local written = {}
    for _,key in ipairs(g_aiLogFieldOrder) do
        if values[key] ~= nil then
            parts[#parts+1] = string.format("%s=%s", key, AILogValue(values[key]))
            written[key] = true
        end
    end

    local remaining = {}
    for key,_ in pairs(values) do
        if not written[key] then
            remaining[#remaining+1] = key
        end
    end
    table.sort(remaining)
    for _,key in ipairs(remaining) do
        parts[#parts+1] = string.format("%s=%s", key, AILogValue(values[key]))
    end

    print(table.concat(parts, " | "))
end

function MonsterAI:SetLogContext(token, fields)
    local context = {}
    for key,value in pairs(fields or {}) do
        context[key] = value
    end
    if token ~= nil then
        context.actor = self.TokenLogName(token)
        context.actorId = token.charid
        if token.properties ~= nil then
            context.monster = token.properties:try_get("monster_type", "")
        end
    end
    self._tmp_aiLogContext = context
end

function MonsterAI:SetMoveLogContext(token, move)
    local context = {}
    for key,value in pairs(self:try_get("_tmp_aiLogContext") or {}) do
        context[key] = value
    end
    context.category = self.MoveCategoryLogName(move)
    context.move = move ~= nil and move.id or nil
    self:SetLogContext(token, context)
end

local function AIAbilityUnavailableReason(token, ability)
    local cost = ability:GetCost(token)
    local unavailable = {}
    local resources = dmhub.GetTable(CharacterResource.tableName) or {}
    for _,detail in ipairs(cost.details or {}) do
        if detail.canAfford == false then
            local resourceInfo = resources[detail.cost]
            local resourceName = resourceInfo ~= nil and resourceInfo.name or detail.cost or "resource"
            unavailable[#unavailable+1] = string.format("%s x%s",
                tostring(resourceName), tostring(detail.quantity or 1))
        end
    end
    if #unavailable > 0 then
        return "cannot afford " .. table.concat(unavailable, ", ")
    end
    return "ability:CanAfford returned false"
end

--A heroic cost the caster can't pay counts as affordable when a roll modifier's
--discount (the Shadow's "1 less Insight with an edge") would cover it. The roll
--card then holds the roll until the discount applies and the AI's press cancels
--it, so the AI must only cast it when the roll will earn the discount.

--- Would a power roll by casterToken against targetToken earn one of these
--- discount modifiers? Gathers the attacker's and defender's power-roll modifiers
--- as the roll card does, applies the ones that are on, and asks each discount
--- modifier whether the resulting edges and banes meet its requirement.
--- Triggers and minion squad partners are not counted.
--- @param casterToken CharacterToken
--- @param ability ActivatedAbility
--- @param targetToken CharacterToken
--- @param guids string[] the discount modifiers' guids (GetCost's conditionalDiscount.guids)
--- @return boolean
function MonsterAI.RollEarnsCostDiscount(casterToken, ability, targetToken, guids)
    local caster = casterToken.properties
    local target = targetToken.properties
    if caster == nil or target == nil then
        return false
    end
    local wanted = {}
    for _,guid in ipairs(guids or {}) do
        wanted[guid] = true
    end

    local candidates = {}
    for _,mod in ipairs(caster:GetActiveModifiers()) do
        local m = mod.mod:DescribeModifyPowerRoll(mod, caster, "ability_power_roll", {ability = ability, caster = caster, target = target})
        if m ~= nil then
            m.hint = m.modifier:HintModifyPowerRolls(mod, caster, "ability_power_roll", {ability = ability, target = target})
            if m.hint ~= nil then
                candidates[#candidates+1] = m
            end
        end
    end
    if targetToken.charid ~= casterToken.charid then
        for _,mod in ipairs(target:GetActiveModifiers()) do
            local m = mod.mod:DescribeModifyPowerRoll(mod, target, "enemy_ability_power_roll", {ability = ability, caster = caster, target = target})
            if m ~= nil then
                m.hint = m.modifier:HintModifyPowerRolls(mod, target, "enemy_ability_power_roll", {ability = ability, caster = caster, target = target})
                if m.hint ~= nil then
                    candidates[#candidates+1] = m
                end
            end
        end
    end

    local roll = "2d10"
    local enabled = {}
    for _,m in ipairs(candidates) do
        if m.hint.result then
            enabled[#enabled+1] = m
            roll = m.modifier:ModifyPowerRolls(m.context, caster, "ability_power_roll", roll, {ability = ability, target = target})
        end
    end
    local rollInfo = dmhub.ParseRoll(roll)

    for _,m in ipairs(enabled) do
        if wanted[m.modifier:try_get("guid", "")] then
            local requirement = m.modifier:try_get("rollRequirement", "none")
            --surges are spent after the dice land, so they can't be counted on here.
            if requirement ~= "surges" and m.modifier:CheckRollRequirement(rollInfo, enabled, nil) then
                return true
            end
        end
    end
    return false
end

--- Why the AI must not cast this: nil when it can, else the reason. Only a cast
--- that needs a conditional discount is ever refused, and only when its roll
--- against none of the targets would earn it.
--- @param casterToken CharacterToken
--- @param ability ActivatedAbility
--- @param targets table[] {token = CharacterToken} entries
--- @param mode number|nil
--- @return string|nil
function MonsterAI.UnearnedCostDiscountReason(casterToken, ability, targets, mode)
    local cost = ability:GetCost(casterToken, {mode = mode or 1})
    local conditional = cost.conditionalDiscount
    if conditional == nil then
        return nil
    end
    for _,target in ipairs(targets or {}) do
        if target.token ~= nil and target.token.valid then
            local ok, earns = pcall(MonsterAI.RollEarnsCostDiscount, casterToken, ability, target.token, conditional.guids)
            --a prediction that fails must not stop the cast; the roll card still decides.
            if not ok or earns then
                return nil
            end
        end
    end
    return string.format("affordable only at %d with %s, which the roll would not earn",
        conditional.discountedCost, table.concat(conditional.names or {}, " or "))
end

creature._tmp_ai_aidAttack = false

Commands.RegisterMacro{
    name = "playai",
    summary = "play AI turn",
    doc = "Usage: /playai\nPlays an AI turn for the current initiative entry. Requires an active initiative queue.",
    command = function(str)

        local ai = MonsterAI.new{}
        local queue = dmhub.initiativeQueue
        if queue == nil or queue.hidden then
            ai:LogDecision("TURN ABORTED", {reason = "no initiative queue is active"})
            return
        end

        local initiativeid = dmhub.initiativeQueue:CurrentInitiativeId()
        if not initiativeid then
            ai:LogDecision("TURN ABORTED", {reason = "initiative queue has no current entry"})
            return
        end

        ai:PlayTurn(initiativeid)
    end,
}

function MonsterAI.Sleep(seconds)
    if seconds <= 0 then
        return
    end
    local endTime = dmhub.Time() + seconds
    while dmhub.Time() < endTime do
        coroutine.yield(0.1)
    end
end

--Dev gate for the monster-turn camera fixes below (2026-11-28): sync every
--new actor, sync villain actions, show every hero yet to act at the end of
--a monster turn. Off, the camera behaves as it did before them. No editor
--entry, so it never shows in the settings UI; toggle from chat on the
--machine that runs the AI with /toggle dev:aicamera.
local g_cameraSetting = setting{
    id = "dev:aicamera",
    default = false,
    storage = "preference",
}

--- Whether the monster-turn camera fixes are on here (dev:aicamera).
--- @return boolean
function MonsterAI.CameraFixesOn()
    return g_cameraSetting:Get() == true
end

--- Whether this is an Encounter of the Week game. There the AI never pulls
--- every view with SyncCamera; it publishes shots (CAMERA_DOC) so each
--- player's "Camera Pans to the Action" setting can leave their view alone.
--- @return boolean
function MonsterAI.InEotwGame()
    local eotw = rawget(_G, "EncounterOfTheWeekGame")
    return eotw ~= nil and eotw.IsEotwGame() == true
end

--- True when this player turned "Camera Pans to the Action" off in an EotW game.
--- @return boolean
function MonsterAI.EotwCameraPansOff()
    local eotw = rawget(_G, "EncounterOfTheWeekGame")
    return eotw ~= nil and eotw.CameraPansOff ~= nil and eotw.CameraPansOff() == true
end

--With dev:aicamera on, the AI does not pull every player's view with
--SyncCamera. It publishes each shot here instead, and every machine moves
--its own camera if its player's "Follow monster turns" choice says so.
--  seq:     bumped for each shot, so a machine acts on each one once
--  at:      dmhub.serverTime when it was published; old shots are ignored
--  kind:    "actor" a monster starts acting; "villain" a villain action;
--           "beat" a move about to run; "heroes" the heroes yet to act
--  big:     true for the big moments: turn start, villain action, Malice
--  charids: the creature(s) for actor, villain and heroes
--  tiles, world: for a beat, its squares (x2/y2 exclusive) and the world
--           rectangle round the same things (see BeatSquares)
local CAMERA_DOC = "monsterAICamera"
CreatureCache.RegisterRulesNeutralDocument(CAMERA_DOC)

--A shot older than this when a machine sees it (a reconnect, a reload) is
--left alone rather than yanking the view to something long finished.
local CAMERA_FOCUS_MAX_AGE = 10

--Each player's own choice, read on their machine. No editor entry while the
--camera work is a dev feature; set it from chat with /aicamera.
local g_followSetting = setting{
    id = "monsterai:followcamera",
    description = "Follow monster turns",
    storage = "preference",
    default = "every",
    enum = {
        {value = "every", text = "Every beat"},
        {value = "big", text = "Big moments"},
        {value = "off", text = "Off"},
    },
}

--- This player's "Follow monster turns" choice: "every", "big" or "off".
--- @return string
function MonsterAI.FollowChoice()
    local value = g_followSetting:Get()
    if value == "big" or value == "off" then
        return value
    end
    return "every"
end

--- Whether a player with this choice follows this shot.
--- @param choice string "every", "big" or "off"
--- @param focus table a CAMERA_DOC shot
--- @return boolean
function MonsterAI.FollowsFocus(choice, focus)
    if choice == "off" then
        return false
    elseif choice == "big" then
        return focus.big == true
    end
    return true
end

Commands.RegisterMacro{
    name = "aicamera",
    summary = "choose when your camera follows monster turns",
    doc = "Usage: /aicamera every | big | off\nWhen the Director has dev:aicamera on, the Monster AI points the camera at each monster's turn. every (the default) follows every beat: each monster, each move and strike, and the heroes still to act. big follows only a monster starting its turn, villain actions and Malice. off leaves your view alone. Your own choice, on this machine.",
    command = function(str)
        local arg = string.lower(string.gsub(str or "", "^%s*(.-)%s*$", "%1"))
        if arg == "every" or arg == "big" or arg == "off" then
            g_followSetting:Set(arg)
        end
        print(string.format("Follow monster turns: %s; usage /aicamera every|big|off", MonsterAI.FollowChoice()))
    end,
}

--- Host: publish a shot for every machine to follow (see CAMERA_DOC).
--- @param focus {kind: string, big: nil|boolean, charids: nil|string[], tiles: nil|table, world: nil|table}
function MonsterAI.PublishCameraFocus(focus)
    local doc = mod:GetDocumentSnapshot(CAMERA_DOC)
    doc:BeginChange()
    doc.data.seq = (tonumber(doc.data.seq) or 0) + 1
    doc.data.at = dmhub.serverTime
    doc.data.kind = focus.kind
    doc.data.big = focus.big == true
    doc.data.charids = focus.charids
    doc.data.tiles = focus.tiles
    doc.data.world = focus.world
    doc:CompleteChange("Monster AI camera", {undoable = false})
end

--- Move this machine's camera for a shot, judged against this machine's own
--- view: nothing moves when what it shows is already in frame.
--- @param focus table a CAMERA_DOC shot
--- @return string what the camera did: "stay", "center", "pan", "zoom" or "none"
function MonsterAI.ApplyCameraFocus(focus)
    local frame = MonsterAI.SharedCameraFrame(dmhub.cameraUsableBounds)
    local kind = focus.kind
    local charids = focus.charids or {}
    if kind == "actor" or kind == "villain" then
        local token = charids[1] ~= nil and dmhub.GetTokenById(charids[1]) or nil
        if token == nil then
            return "none"
        end
        --a villain action's banner always brings the camera to the villain.
        if kind == "actor" and MonsterAI.FrameHoldsToken(frame, token) then
            return "stay"
        end
        dmhub.CenterOnToken(token.charid, {smooth = true})
        return "center"
    elseif kind == "beat" then
        if type(focus.tiles) ~= "table" or type(focus.world) ~= "table" then
            return "none"
        end
        local shot = MonsterAI.BeatShot(focus.tiles, focus.world, frame)
        if shot == nil or shot.kind == "hold" then
            return shot == nil and "none" or "stay"
        elseif shot.kind == "pan" then
            dmhub.CenterOnLoc{x = shot.x, y = shot.y, smooth = true}
        else
            dmhub.FrameMapArea{x1 = shot.rect.x1, y1 = shot.rect.y1, x2 = shot.rect.x2, y2 = shot.rect.y2}
        end
        return shot.kind
    elseif kind == "heroes" then
        local tokens = {}
        for _,charid in ipairs(charids) do
            local token = dmhub.GetTokenById(charid)
            if token ~= nil then
                tokens[#tokens+1] = token
            end
        end
        if #tokens == 0 then
            return "none"
        end
        for _,token in ipairs(tokens) do
            if not MonsterAI.FrameHoldsToken(frame, token) then
                local middle = MonsterAI.TokenNearestMiddle(tokens)
                if middle == nil then
                    return "none"
                end
                dmhub.CenterOnToken(middle.charid, {smooth = true})
                return "center"
            end
        end
        return "stay"
    end
    return "none"
end

--- One look at CAMERA_DOC: follow a shot this machine has not seen yet, if
--- it is recent and this player's choice follows it. The first look only
--- notes where the sequence is, so joining a game replays nothing.
--- @param state {seen: nil|number}
--- @return nil|string what the camera did, nil when there was nothing new
function MonsterAI.WatchCameraFocus(state)
    local data = mod:GetDocumentSnapshot(CAMERA_DOC).data
    local seq = tonumber(data.seq) or 0
    if state.seen == nil then
        state.seen = seq
        return nil
    end
    if seq == state.seen then
        return nil
    end
    state.seen = seq
    if type(data.at) == "number" and dmhub.serverTime - data.at > CAMERA_FOCUS_MAX_AGE then
        return nil
    end
    if not MonsterAI.FollowsFocus(MonsterAI.FollowChoice(), data) or MonsterAI.EotwCameraPansOff() then
        return "off"
    end
    return MonsterAI.ApplyCameraFocus(data)
end

dmhub.Coroutine(function()
    local state = {}
    while not mod.unloaded do
        local ok, err = pcall(MonsterAI.WatchCameraFocus, state)
        if not ok then
            print("MonsterAI:: camera focus failed:", err)
        end
        coroutine.yield(0.1)
    end
end)

--The part of the Director's view the players can be trusted to share: the
--largest 16:9 frame centred in the usable map view (world units). The
--Director's own screen is often wider, so a token at its edge can be out of
--a player's or a stream's view. nil without a usable view.
---@param bounds nil|{x1: number, y1: number, x2: number, y2: number}
---@return nil|{x1: number, y1: number, x2: number, y2: number}
function MonsterAI.SharedCameraFrame(bounds)
    if bounds == nil then
        return nil
    end
    local width = bounds.x2 - bounds.x1
    local height = bounds.y2 - bounds.y1
    if width <= 0 or height <= 0 then
        return nil
    end
    local frameHeight = math.min(height, width*9/16)
    local frameWidth = frameHeight*16/9
    local cx = (bounds.x1 + bounds.x2)*0.5
    local cy = (bounds.y1 + bounds.y2)*0.5
    return {
        x1 = cx - frameWidth*0.5, y1 = cy - frameHeight*0.5,
        x2 = cx + frameWidth*0.5, y2 = cy + frameHeight*0.5,
    }
end

--True when the whole token is inside the frame.
---@param frame nil|{x1: number, y1: number, x2: number, y2: number}
---@param token CharacterToken
---@return boolean
function MonsterAI.FrameHoldsToken(frame, token)
    local pos = token.pos
    if frame == nil or pos == nil or not token.hasTokenOnThisMap then
        return false
    end
    local halfSize = (token.tileSize or 1)*0.5
    return pos.x - halfSize >= frame.x1 and pos.x + halfSize <= frame.x2
        and pos.y - halfSize >= frame.y1 and pos.y + halfSize <= frame.y2
end

--Brings the camera to a new actor. Shared initiatives can contain monsters
--on opposite sides of the map, so each distinct actor is focused.
--With dev:aicamera on, the AI publishes the shot (a big moment) and each
--machine follows it by its player's own choice, judged against its own view
--(ApplyCameraFocus); the wait is longer when the Director's own shared frame
--did not already hold the actor. Off, an actor anywhere in the Director's
--usable view is left alone, and otherwise every player's view is synced.
function MonsterAI:FocusCameraOnActor(token)
    if not self.TokenIsLiveCombatant(token)
        or self:try_get("_tmp_focusedActorId") == token.charid then
        return false
    end

    self._tmp_focusedActorId = token.charid
    if self.CameraFixesOn() then
        self.PublishCameraFocus{kind = "actor", big = true, charids = {token.charid}}
        if self.FrameHoldsToken(self.SharedCameraFrame(dmhub.cameraUsableBounds), token) then
            self.Sleep(0.5)
            return false
        end
        self.Sleep(1)
        return true
    end

    if self.FrameHoldsToken(dmhub.cameraUsableBounds, token) then
        return false
    end

    --EotW: each machine centres itself (ApplyCameraFocus), unless its player
    --turned "Camera Pans to the Action" off.
    if self.InEotwGame() then
        self.PublishCameraFocus{kind = "actor", big = true, charids = {token.charid}}
        self.Sleep(1)
        return true
    end

    if not dmhub.CenterOnToken(token.charid, {smooth = true}) then
        self._tmp_focusedActorId = nil
        return false
    end

    dmhub.SyncCamera{
        speed = 1,
    }
    self.Sleep(1)
    return true
end

--Of the tokens on this map, the one nearest the middle of them all, so a
--camera centred on it shows as many of them as it can. nil when none are.
---@param tokens CharacterToken[]
---@return nil|CharacterToken
function MonsterAI.TokenNearestMiddle(tokens)
    local onMap = {}
    local sx, sy = 0, 0
    for _, token in ipairs(tokens) do
        if token.hasTokenOnThisMap and token.pos ~= nil then
            onMap[#onMap+1] = token
            sx = sx + token.pos.x
            sy = sy + token.pos.y
        end
    end
    if #onMap == 0 then
        return nil
    end
    local mx, my = sx/#onMap, sy/#onMap
    local best, bestDist = nil, nil
    for _, token in ipairs(onMap) do
        local dx, dy = token.pos.x - mx, token.pos.y - my
        local dist = dx*dx + dy*dy
        if bestDist == nil or dist < bestDist then
            best, bestDist = token, dist
        end
    end
    return best
end

--After a monster turn, shows the players the heroes who have yet to act:
--they choose who goes next, so no one hero is the right one to jump to.
--Published for each machine to follow (every beat, not a big moment): its
--camera stays put when all of them are already in its frame, and centres on
--the hero nearest their middle otherwise (ApplyCameraFocus). Returns false
--when no hero is left to act this round.
---@param tokens CharacterToken[] the live tokens of hero entries yet to act
---@return boolean
function MonsterAI.ShowHeroesYetToAct(tokens)
    if #tokens == 0 then
        return false
    end
    local charids = {}
    for _, token in ipairs(tokens) do
        charids[#charids+1] = token.charid
    end
    MonsterAI.PublishCameraFocus{kind = "heroes", big = false, charids = charids}
    return true
end

-- A mounted rider plans and performs ordinary AI movement with the creature
-- carrying it. The rider remains the caster for every ability and target test.
function MonsterAI:GetMovementToken(token)
    if token == nil or not token.valid then
        return token
    end

    local movementToken = token.selfOrMount
    if movementToken ~= nil and movementToken.valid then
        return movementToken
    end

    return token
end

-- The game permits sufficiently different creature sizes to share a space.
-- AI movement may pass through creatures, but should not deliberately end there.
function MonsterAI:MovementLocOverlapsCreature(token, loc)
    local movementToken = self:GetMovementToken(token)
    if movementToken == nil or not movementToken.valid or loc == nil then
        return false
    end

    if movementToken.loc.str == loc.str then
        return false
    end

    --Altitude 0 is ambiguous: absolute 0, or "on the ground" (charge segments and
    --straight-line walks pass that). Span both readings. Reading it only as absolute
    --missed a hero down in a pit at -1, and a charge ended on them (PJFTCBSE).
    local ourBottom = loc.altitude
    local ourTop = loc.altitude
    if loc.altitude == 0 then
        local groundAltitude = loc.withGroundAltitude.altitude
        ourBottom = math.min(0, groundAltitude)
        ourTop = math.max(0, groundAltitude)
    end
    ourTop = ourTop + movementToken.tileSize - 1
    for _,occupiedLoc in ipairs(movementToken:LocsOccupyingWhenAt(loc)) do
        for _,other in ipairs(dmhub.GetTokensAtLoc(occupiedLoc) or {}) do
            if other.valid and not other.isObject and other.properties ~= nil
                and not other.properties:IsDead() then
                local otherMovementToken = self:GetMovementToken(other)
                local movesWithUs = otherMovementToken ~= nil
                    and otherMovementToken.valid
                    and otherMovementToken.charid == movementToken.charid
                local verticallyOverlaps = other.altitude <= ourTop
                    and other.altitude + other.tileSize - 1 >= ourBottom
                if not movesWithUs and verticallyOverlaps then
                    return true, other
                end
            end
        end
    end

    return false
end

--Monster AI zone directives (an Environmental Keyword's "Monster AI
--Directives"): which squares lie in a zone whose type has a given directive.
--Results are memoised per frame: the AI plans within a frame (see PlanningMemo).
local g_zoneDirectiveNames = {"avoid", "forceInto", "hold", "retreat"}
local g_zoneDirectives = {time = -1}

local function ZoneDirectivesFrame()
    local now = dmhub.Time()
    if g_zoneDirectives.time ~= now then
        --filters: directive -> keyword id -> its entries' creature filters ("" = everyone).
        --accepts: directive -> charid -> set of keyword ids whose filters accept that creature.
        --zoneSquares: Hold or Retreat keyword id -> every square of its zones on the map.
        local frame = {time = now, any = {}, keywordIds = {}, squares = {}, movers = {},
            filters = {}, accepts = {}, zoneSquares = {}, encounterRetreat = false}
        for _,name in ipairs(g_zoneDirectiveNames) do
            frame.keywordIds[name] = {}
            frame.filters[name] = {}
            frame.accepts[name] = {}
            --square key -> aura instances of this directive's zones there.
            frame.squares[name] = {}
        end
        for id,keyword in unhidden_pairs(dmhub.GetTable(EnvironmentalKeyword.tableName) or {}) do
            for _,entry in ipairs(keyword:GetAIDirectives()) do
                local name = entry.directive
                if frame.keywordIds[name] ~= nil then
                    frame.keywordIds[name][id] = true
                    frame.any[name] = true
                    local filters = frame.filters[name][id] or {}
                    filters[#filters+1] = trim(entry.filter or "")
                    frame.filters[name][id] = filters
                end
            end
        end
        g_zoneDirectives = frame
    end
    return g_zoneDirectives
end

local function DirectiveFootprint(token, loc)
    local dims = token.creatureDimensions
    if dims.x <= 1 and dims.y <= 1 then
        return {loc}
    end
    return token:LocsOccupyingWhenAt(loc)
end

local function DirectiveInstancesAt(frame, directive, loc)
    local cache = frame.squares[directive]
    local key = loc.xyfloorOnly.str
    local result = cache[key]
    if result == nil then
        result = {}
        local keywordIds = frame.keywordIds[directive]
        for _,instance in ipairs(EnvironmentalKeyword.AuraInstancesCoveringSquare(loc)) do
            local auraDef = instance:try_get("aura")
            local keywordid = auraDef ~= nil and auraDef:try_get("environmentalKeywordId") or nil
            if keywordid ~= nil and keywordIds[keywordid] then
                result[#result+1] = instance
            end
        end
        cache[key] = result
    end
    return result
end

local function InstanceKeywordId(instance)
    local auraDef = instance:try_get("aura")
    return auraDef ~= nil and auraDef:try_get("environmentalKeywordId") or nil
end

local function DirectiveFilterAccepts(filter, token)
    if filter == "" then
        return true
    end
    if token.properties == nil then
        return false
    end
    local ok, value = pcall(ExecuteGoblinScript, filter,
        token.properties:LookupSymbol{}, 0, "Monster AI directive filter")
    return ok and GoblinScriptTrue(value)
end

--The keyword ids whose entries for this directive apply to the creature. For
--Avoid, a mount also takes its riders' entries, since they steer it.
local function DirectiveKeywordsFor(frame, directive, token)
    local byChar = frame.accepts[directive]
    local result = byChar[token.charid]
    if result == nil then
        result = {}
        local subjects = {token}
        if directive == "avoid" then
            for _,rider in ipairs(token.riders or {}) do
                if rider.valid then
                    subjects[#subjects+1] = rider
                end
            end
        end
        for keywordid,filters in pairs(frame.filters[directive]) do
            for _,filter in ipairs(filters) do
                local accepted = false
                for _,subject in ipairs(subjects) do
                    if DirectiveFilterAccepts(filter, subject) then
                        accepted = true
                        break
                    end
                end
                if accepted then
                    result[keywordid] = true
                    break
                end
            end
        end
        byChar[token.charid] = result
    end
    return result
end

--- True when any zone type has this directive ("avoid", "forceInto", "hold"),
--- or, given subject, has one whose filter accepts that creature.
--- @param directive string
--- @param subject? CharacterToken
--- @return boolean
function MonsterAI.AnyDirectiveZones(directive, subject)
    local frame = ZoneDirectivesFrame()
    if frame.any[directive] ~= true then
        return false
    end
    return subject == nil or next(DirectiveKeywordsFor(frame, directive, subject)) ~= nil
end

--- True when the token, standing at loc (default: where it is), would be in
--- a zone whose type has the named Monster AI directive for subject.
--- @param directive string "avoid", "forceInto" or "hold"
--- @param token CharacterToken whose footprint is placed at loc
--- @param loc? Loc
--- @param subject? CharacterToken the AI creature whose directive filters are checked (default token)
--- @return boolean
function MonsterAI.InDirectiveZone(directive, token, loc, subject)
    local frame = ZoneDirectivesFrame()
    if not frame.any[directive] then
        return false
    end
    local keywords = DirectiveKeywordsFor(frame, directive, subject or token)
    if next(keywords) == nil then
        return false
    end
    for _,square in ipairs(DirectiveFootprint(token, loc or token.loc)) do
        for _,instance in ipairs(DirectiveInstancesAt(frame, directive, square)) do
            if keywords[InstanceKeywordId(instance)] then
                return true
            end
        end
    end
    return false
end

--"Avoid": a creature the AI drives treats every square of an Avoid zone as
--impassable, except the zones it already stands in, so it can still walk out
--of one. The block rides the engine's MoveToLocPermitted hook, which every
--non-forced path search consults (CalculatePathfindingArea, Move, charge
--routes, jumps), so forced movement can still put the creature there.

--A mount counts as AI-driven when the AI drives it or its rider.
local function AvoidDrivenByAI(token)
    if creature.IsTokenAIControlled(token.charid) then
        return true
    end
    for _,rider in ipairs(token.riders or {}) do
        if rider.valid and creature.IsTokenAIControlled(rider.charid) then
            return true
        end
    end
    return false
end

--Whether the AI drives this creature, the Avoid zone types whose filters
--accept it, and the zones of those it stands in now (re-read when its loc
--changes, as ExecuteWithTheoreticalMovementLoc does).
local function AvoidMoverState(frame, c)
    local state = frame.movers[c]
    if state == nil then
        local token = dmhub.LookupToken(c)
        state = {token = token, active = false, keywords = {}}
        if token ~= nil and token.valid and AvoidDrivenByAI(token) then
            state.keywords = DirectiveKeywordsFor(frame, "avoid", token)
            state.active = next(state.keywords) ~= nil
        end
        frame.movers[c] = state
    end
    if state.active then
        --active is only set when the token was found.
        local token = state.token --[[@as CharacterToken]]
        local locStr = token.loc.str
        if state.locStr ~= locStr then
            state.locStr = locStr
            state.standingIn = {}
            for _,square in ipairs(DirectiveFootprint(token, token.loc)) do
                for _,instance in ipairs(DirectiveInstancesAt(frame, "avoid", square)) do
                    state.standingIn[instance] = true
                end
            end
        end
    end
    return state
end

--"Hold": a zone type's Hold directive makes its zones a post for the creatures
--that entry's filter accepts (an empty filter accepts every creature the AI
--drives). A creature that can reach its post this turn only plans to end its
--movement there; one that cannot heads back before advancing on anyone.

--The Hold keyword ids whose filter accepts this creature.
local function HoldKeywordsFor(frame, token)
    return DirectiveKeywordsFor(frame, "hold", token)
end

--Every square of the map's zones of one zone type, read from the zone records.
local function HoldZoneSquares(frame, keywordid)
    local result = frame.zoneSquares[keywordid]
    if result == nil then
        result = {}
        local map = game.currentMap
        for _,floor in ipairs(map ~= nil and map.floors or {}) do
            local zones, floorIndex = nil, nil
            pcall(function()
                zones = floor.markupZones
                floorIndex = floor.floorIndex
            end)
            if zones ~= nil and floorIndex ~= nil and floorIndex >= 0 then
                for _,record in pairs(zones) do
                    --zone records have no category; surfaces and holes do.
                    if type(record) == "table" and record.category == nil and record.keyword == keywordid then
                        for _,l in ipairs(record.locs or {}) do
                            result[#result+1] = core.Loc{x = math.floor(l.x), y = math.floor(l.y), floorIndex = floorIndex}
                        end
                    end
                end
            end
        end
        frame.zoneSquares[keywordid] = result
    end
    return result
end

--- Every square of the zones holding this creature: empty when no Hold zone
--- type accepts it or the map has no zone of one.
--- @param token CharacterToken
--- @return Loc[]
function MonsterAI.HoldSquares(token)
    local frame = ZoneDirectivesFrame()
    local result = {}
    if not frame.any.hold then
        return result
    end
    for keywordid,_ in pairs(HoldKeywordsFor(frame, token)) do
        for _,loc in ipairs(HoldZoneSquares(frame, keywordid)) do
            result[#result+1] = loc
        end
    end
    return result
end

--- True when a Hold zone on this map holds the creature.
--- @param token CharacterToken
--- @return boolean
function MonsterAI.Holds(token)
    local frame = ZoneDirectivesFrame()
    if not frame.any.hold then
        return false
    end
    for keywordid,_ in pairs(HoldKeywordsFor(frame, token)) do
        if #HoldZoneSquares(frame, keywordid) > 0 then
            return true
        end
    end
    return false
end

--- True when the creature, standing at loc (default: where it is), would be on
--- its post: in a zone of a Hold zone type that holds it.
--- @param token CharacterToken whose Hold filter is checked
--- @param loc? Loc
--- @param footprintToken? CharacterToken whose footprint is placed at loc (its mount; default token)
--- @return boolean
function MonsterAI.InHoldZone(token, loc, footprintToken)
    local frame = ZoneDirectivesFrame()
    if not frame.any.hold then
        return false
    end
    local keywords = HoldKeywordsFor(frame, token)
    if next(keywords) == nil then
        return false
    end
    footprintToken = footprintToken or token
    for _,square in ipairs(DirectiveFootprint(footprintToken, loc or footprintToken.loc)) do
        for _,instance in ipairs(DirectiveInstancesAt(frame, "hold", square)) do
            if keywords[InstanceKeywordId(instance)] then
                return true
            end
        end
    end
    return false
end

--- For movement planned outside the path search (jumps, shifts, teleports):
--- false when loc would take a creature off the post it stands on. A creature
--- already off its post may go anywhere.
--- @param token CharacterToken
--- @param loc Loc
--- @return boolean
function MonsterAI.HoldPermits(token, loc)
    if not MonsterAI.InHoldZone(token) then
        return true
    end
    return MonsterAI.InHoldZone(token, loc)
end

--"Retreat": where a creature an Encounter Script wants to retreat runs to,
--and where it leaves the map (ExecuteRetreat): the encounter's Retreat Zone,
--or a zone type with the Retreat directive. Monsters never retreat without
--both a script that says so and such a zone on the map.

--The encounter's own Retreat Zone (drawn in the encounter builder), cached per
--frame: {list = Loc[], keys = set of loc.xyfloorOnly.str}. It applies to every
--creature; the encounter's script decides who retreats.
local function EncounterRetreatTiles(frame)
    local tiles = frame.encounterRetreat
    if not tiles then
        tiles = {list = {}, keys = {}}
        local scripts = rawget(_G, "EncounterScript")
        if scripts ~= nil and scripts.LiveRetreatLocs ~= nil then
            for _,loc in ipairs(scripts.LiveRetreatLocs()) do
                local key = loc.xyfloorOnly.str
                if not tiles.keys[key] then
                    tiles.keys[key] = true
                    tiles.list[#tiles.list+1] = loc
                end
            end
        end
        frame.encounterRetreat = tiles
    end
    return tiles
end

--- Every square of the Retreat zones this creature may escape through.
--- @param token CharacterToken
--- @return Loc[]
--- (the encounter's Retreat Zone, then Retreat zone types on the map).
function MonsterAI.RetreatSquares(token)
    local frame = ZoneDirectivesFrame()
    local result = {}
    for _,loc in ipairs(EncounterRetreatTiles(frame).list) do
        result[#result+1] = loc
    end
    if not frame.any.retreat then
        return result
    end
    for keywordid,_ in pairs(DirectiveKeywordsFor(frame, "retreat", token)) do
        for _,loc in ipairs(HoldZoneSquares(frame, keywordid)) do
            result[#result+1] = loc
        end
    end
    return result
end

--- True when the creature, standing at loc (default: where it is), would be
--- in a Retreat zone it may escape through.
--- @param token CharacterToken whose Retreat filter is checked
--- @param loc? Loc
--- @param footprintToken? CharacterToken whose footprint is placed at loc (its mount; default token)
--- @return boolean
function MonsterAI.InRetreatZone(token, loc, footprintToken)
    local mover = footprintToken or token
    local tiles = EncounterRetreatTiles(ZoneDirectivesFrame())
    if #tiles.list > 0 then
        for _,square in ipairs(DirectiveFootprint(mover, loc or mover.loc)) do
            if tiles.keys[square.xyfloorOnly.str] then
                return true
            end
        end
    end
    return MonsterAI.InDirectiveZone("retreat", mover, loc, token)
end

--- True when the creature wants to retreat: an attached Encounter Script's
--- retreat function says so and the map has a Retreat zone for it. Runs the
--- script on this client, so ask it on the AI host only.
--- @param token CharacterToken
--- @return boolean
function MonsterAI.WantsToRetreat(token)
    if not MonsterAI.TokenIsLiveCombatant(token) or token.playerControlled then
        return false
    end
    local scripts = rawget(_G, "EncounterScript")
    if scripts == nil or scripts.MonsterWantsToRetreat == nil or not scripts.AnyRetreatScripts() then
        return false
    end
    if #MonsterAI.RetreatSquares(token) == 0 then
        return false
    end
    return scripts.MonsterWantsToRetreat(token) == true
end

local g_baseMoveToLocPermitted = creature.MoveToLocPermitted
function creature:MoveToLocPermitted(loc, fromLoc, flags)
    if not g_baseMoveToLocPermitted(self, loc, fromLoc, flags) then
        return false
    end
    local frame = ZoneDirectivesFrame()
    if not frame.any.avoid then
        return true
    end
    local state = AvoidMoverState(frame, self)
    if not state.active then
        return true
    end
    for _,square in ipairs(DirectiveFootprint(state.token, loc)) do
        for _,instance in ipairs(DirectiveInstancesAt(frame, "avoid", square)) do
            if not state.standingIn[instance] and state.keywords[InstanceKeywordId(instance)] then
                return false
            end
        end
    end
    return true
end

--The engine skips the per-step MoveToLocPermitted call when this is false, so
--it must be true whenever the Avoid block above might refuse a square.
local g_baseHasMoveToLocRestrictions = creature.HasMoveToLocRestrictions
function creature:HasMoveToLocRestrictions()
    if g_baseHasMoveToLocRestrictions(self) then
        return true
    end
    local frame = ZoneDirectivesFrame()
    if not frame.any.avoid then
        return false
    end
    return AvoidMoverState(frame, self).active
end

--Avoid Opportunity Attacks ---------------------------------------------------
--A creature with this behavior (RegisterBehavior in MonsterAITactics.lua) plans
--its moves so it does not walk out of an enemy's reach, unless the plan that
--does is worth far more than the best one that does not.
--
--The engine counts the attacks along each route (OpportunityAttackThreat):
--every square of a movement area comes with the route there that provokes the
--fewest opportunity attacks the movement allows, and how many that is
--(pathInfo.provokes). The move then follows such a route (MoveToken passes
--Move's avoidOpportunityAttacks), so walking past a hero is avoided whenever a
--way around fits the creature's movement. Only heroes who could actually strike
--count: not one with a bane on the strike, one who cannot use triggered
--abilities, or one the creature is grabbing (OpportunityAttackCapableEnemies).
MonsterAI.avoidOpportunityAttacksBehavior = "Avoid Opportunity Attacks"
--What each provoked opportunity attack costs a plan, in move score (a standard
--signature move scores 1.0, a free strike 0.2).
MonsterAI.opportunityAttackPenalty = 0.8

--- What one provoked opportunity attack costs this creature's plan. Hero AI
--- overrides it for the heroes it plays, whose plans are scored differently.
--- @param token CharacterToken
--- @return number
function MonsterAI.OpportunityAttackPenaltyFor(token)
    return MonsterAI.opportunityAttackPenalty
end
--What each provoked attack weighs against movement when the engine ranks routes
--to one square, in tenths of a square. Far more than any move costs, so a route
--that provokes fewer attacks always wins when the movement allows it. It is
--never spent as movement.
MonsterAI.opportunityAttackRoutePenalty = 1000
--Minion squads don't use this penalty: a free strike kills a minion, so squad
--members never strike from a square that provokes one, or charge along a line
--that does (OpportunityAttacksAlongCharge).

--- Every live enemy who could make an opportunity attack on this moving
--- creature were it to walk out of their reach, wherever they stand.
--- Mirrors the observer checks in creature:OnMove (Creature.lua).
--- @param mover CharacterToken the token that moves (a mount, not its rider)
--- @return CharacterToken[]
function MonsterAI:OpportunityAttackCapableEnemies(mover)
    local moverImmune = (mover.properties:CalculateNamedCustomAttribute("Immunity from Opportunity Attack") or 0) > 0
    local result = {}
    for _,enemy in ipairs(self:try_get("enemyTokens", {})) do
        if self.TokenIsLiveCombatant(enemy) and not enemy:IsFriend(mover) then
            local p = enemy.properties
            local anyMovement = (p:CalculateNamedCustomAttribute("Opportunity Attack On Any Movement") or 0) > 0
            if (not moverImmune or anyMovement)
                and p:try_get("_tmp_grabbedby") ~= mover.charid
                and p:CanUseTriggeredAbilities()
                and p:CanMakeOpportunityAttacks()
                and not p:HasBanesOnGenericFreeStrike(mover)
                and p:CanOpportunityAttack(enemy, mover) then
                result[#result+1] = enemy
            end
        end
    end
    return result
end

--- What the engine's path searches need to route this creature around
--- opportunity attacks (CalculatePathfindingArea's and Move's
--- avoidOpportunityAttacks): every enemy who could make one, wherever they
--- stand. Nil when there are none or the creature does not have the Avoid
--- Opportunity Attacks behavior.
--- @param token CharacterToken
--- @return {attackers: CharacterToken[], penalty: number}|nil
function MonsterAI:OpportunityAttackThreat(token)
    if not MonsterAI.HasBehavior(token, MonsterAI.avoidOpportunityAttacksBehavior) then
        return nil
    end
    local mover = self:GetMovementToken(token)
    if TokenLeftMap(mover) then
        return nil
    end
    local memo = self:PlanningMemo()
    local key = token.charid .. "@" .. mover.loc.str
    local cached = memo.opportunityAttackThreat[key]
    if cached ~= nil then
        return cached or nil
    end

    local attackers = self:OpportunityAttackCapableEnemies(mover)
    if #attackers == 0 then
        memo.opportunityAttackThreat[key] = false
        return nil
    end
    local threat = {attackers = attackers, penalty = MonsterAI.opportunityAttackRoutePenalty}
    memo.opportunityAttackThreat[key] = threat
    return threat
end

--- How many opportunity attacks a move ending at loc provokes: the engine's
--- count along the route when loc is one of `paths` (a movement area), else
--- the estimate from where the creature starts and ends.
--- @param token CharacterToken
--- @param paths table|boolean|nil self.paths, which is false when unset
--- @param loc Loc|nil
--- @return integer
function MonsterAI:OpportunityAttacksForPlan(token, paths, loc)
    if loc == nil then
        return 0
    end
    for _,info in pairs(type(paths) == "table" and paths or {}) do
        local pathLoc = info.loc
        if pathLoc.x == loc.x and pathLoc.y == loc.y and pathLoc.floor == loc.floor then
            return info.provokes or 0
        end
    end
    return self:OpportunityAttacksProvokedAt(token, loc, self:OpportunityAttackers(token))
end

--- The enemies who could make an opportunity attack if this creature walked
--- out of their reach now, or nil when there are none or it does not have the
--- Avoid Opportunity Attacks behavior. Mirrors the observer checks in
--- creature:OnMove (Creature.lua) and the token HUD's preview. Only used to
--- estimate plans that end outside the movement area the engine counted.
--- @param token CharacterToken
--- @return CharacterToken[]|nil
function MonsterAI:OpportunityAttackers(token)
    if not MonsterAI.HasBehavior(token, MonsterAI.avoidOpportunityAttacksBehavior) then
        return nil
    end
    local mover = self:GetMovementToken(token)
    if TokenLeftMap(mover) then
        return nil
    end
    local memo = self:PlanningMemo()
    local key = token.charid .. "@" .. mover.loc.str
    local cached = memo.opportunityAttackers[key]
    if cached ~= nil then
        return cached or nil
    end

    local result = {}
    for _,enemy in ipairs(self:OpportunityAttackCapableEnemies(mover)) do
        if MonsterAI.TargetDistance(mover, enemy) <= 1 then
            result[#result+1] = enemy
        end
    end
    if #result == 0 then
        memo.opportunityAttackers[key] = false
        return nil
    end
    memo.opportunityAttackers[key] = result
    return result
end

--- How many opportunity attacks a move ending at loc provokes: one for each
--- of `attackers` (from OpportunityAttackers) the creature is no longer next to.
--- @param token CharacterToken
--- @param loc Loc|nil
--- @param attackers CharacterToken[]|nil
--- @return integer
function MonsterAI:OpportunityAttacksProvokedAt(token, loc, attackers)
    if attackers == nil or loc == nil or self:MovementTokenIsAtLoc(token, loc) then
        return 0
    end
    local mover = self:GetMovementToken(token)
    local count = 0
    for _,enemy in ipairs(attackers) do
        if self:TargetDistanceFromLoc(mover, enemy, loc) > 1 then
            count = count + 1
        end
    end
    return count
end

--- How many opportunity attacks a charge from `from` to `to` provokes. A
--- charge is a walk, so each enemy whose reach its straight line leaves gets
--- one. The line's middle squares are rounded from the slope, close to the
--- engine's line. 0 when threat (from OpportunityAttackThreat) is nil.
--- @param token CharacterToken
--- @param from Loc where the charge starts
--- @param to Loc where it lands
--- @param threat {attackers: CharacterToken[], penalty: number}|nil
--- @return integer
function MonsterAI:OpportunityAttacksAlongCharge(token, from, to, threat)
    if threat == nil then
        return 0
    end
    local dx, dy = to.x - from.x, to.y - from.y
    local length = math.max(math.abs(dx), math.abs(dy))
    local steps = {from}
    for i=1,length-1 do
        steps[#steps+1] = from:dir(math.floor(dx*i/length + 0.5), math.floor(dy*i/length + 0.5))
    end
    steps[#steps+1] = to
    return self:OpportunityAttacksAlongRoute(token, steps, threat.attackers)
end

--- Choose a move for a creature avoiding opportunity attacks. Moves are scored
--- twice: first from only the squares that provoke nothing, then from every
--- square. The second pass's plan is taken only when it ends on a square that
--- provokes and still beats the first pass after paying
--- opportunityAttackPenalty for each attack. Otherwise the safe squares stay
--- in force while the chosen move executes, so it cannot re-plan onto one
--- that provokes. Returns what ScoreMoves returns.
--- @param token CharacterToken
--- @param attackers CharacterToken[]
--- @param scoreMoves fun(): table, table|nil, table|nil
--- @return table bestScore
--- @return table|nil bestMove
--- @return table|nil synthesizedMove
function MonsterAI:ChooseAvoidingOpportunityAttacks(token, attackers, scoreMoves)
    local allPaths = self.paths
    local safePaths = {}
    for key,info in pairs(allPaths or {}) do
        if (info.provokes or 0) == 0 then
            safePaths[key] = info
        end
    end

    local attackerTargets = {}
    for _,enemy in ipairs(attackers) do
        attackerTargets[#attackerTargets+1] = {token = enemy}
    end
    local context = {}
    for key,value in pairs(self:try_get("_tmp_aiLogContext") or {}) do
        context[key] = value
    end
    local function SetPass(name)
        local passContext = {}
        for key,value in pairs(context) do
            passContext[key] = value
        end
        passContext.oaPass = name
        self:SetLogContext(token, passContext)
    end

    self:LogDecision("AVOID OPPORTUNITY ATTACKS", {
        targets = self.TargetsLogName(attackerTargets),
        reason = "scoring moves from squares that provoke nothing, then from every square",
    })

    SetPass("safe")
    self.paths = safePaths
    self._tmp_oaSafeOnly = token.charid
    local ok, safeScore, safeMove, safeSynthesized = pcall(scoreMoves)
    self.paths = allPaths
    self._tmp_oaSafeOnly = nil
    if not ok then
        self:SetLogContext(token, context)
        error(safeScore)
    end

    SetPass("any")
    local riskyScore, riskyMove, riskySynthesized = scoreMoves()
    self:SetLogContext(token, context)

    --a pass's choice, by the caller's rule: the synthesized move only when it
    --scores strictly higher than the best registered one.
    local function Choice(score, move, synthesized)
        if synthesized ~= nil and synthesized.score > score.score then
            return synthesized.score, synthesized.loc
        end
        return score.score, move ~= nil and score.loc or nil
    end
    local safeValue = Choice(safeScore, safeMove, safeSynthesized)
    local riskyValue, riskyLoc = Choice(riskyScore, riskyMove, riskySynthesized)
    local provokes = self:OpportunityAttacksForPlan(token, allPaths, riskyLoc)
    local penalized = riskyValue - MonsterAI.OpportunityAttackPenaltyFor(token)*provokes

    if provokes > 0 and penalized > safeValue then
        self:LogDecision("AVOID OPPORTUNITY ATTACKS", {
            score = penalized,
            to = self.LocLogName(riskyLoc),
            result = string.format("provokes %d: worth %.3f before the penalty, beats the best safe plan (%.3f)",
                provokes, riskyValue, safeValue),
        })
        return riskyScore, riskyMove, riskySynthesized
    end

    self:LogDecision("AVOID OPPORTUNITY ATTACKS", {
        score = safeValue,
        result = provokes > 0
            and string.format("stays safe: the plan that provokes %d is worth %.3f after the penalty", provokes, penalized)
            or "stays safe: no better plan provokes",
    })
    self.paths = safePaths
    self._tmp_oaSafeOnly = token.charid
    return safeScore, safeMove, safeSynthesized
end

--- True when walking would cost this creature its main action: it is Dazed
--- (the condition's move trigger spends the main action and maneuver) and
--- has not used its main action yet. Such a creature plans its action from
--- where it stands, and only walks when it has nothing worth doing there.
--- @param token CharacterToken
--- @return boolean
function MonsterAI.MovingCostsMainAction(token)
    local props = token ~= nil and token.properties or nil
    if props == nil then
        return false
    end
    local result = false
    pcall(function()
        if props:HasNamedCondition("Dazed") then
            local rid = CharacterResource.actionResourceId
            result = ((props:GetResources()[rid] or 0) - (props:GetResourceUsage(rid, "turn") or 0)) > 0
        end
    end)
    return result
end

--- True when the path search is for a shift that is part of an ability, which
--- acting in place still plans in full: it is the ability moving the creature.
local function PathFlagsAreShift(flags)
    for _,flag in ipairs(flags or {}) do
        if flag == "shift" then
            return true
        end
    end
    return false
end

--The engine's movement area (CalculatePathfindingArea) for a creature from
--where it stands, remembered in the planning memo: every move scored in a pass
--asks for the same area, and one search costs tens of milliseconds. Returns a
--fresh copy each time, because callers drop and annotate squares.
--- @param movementToken CharacterToken
--- @param movementAllowanceDecis number
--- @param flags? string[]
--- @param threat? {attackers: CharacterToken[], penalty: number} from OpportunityAttackThreat: each square's route avoids opportunity attacks and carries provokes
--- @return table<{x: number, y: number}, {loc: Loc, cost: number, provokes?: number}>
function MonsterAI:PathfindingArea(movementToken, movementAllowanceDecis, flags, threat)
    local flagNames = {}
    for _,flag in pairs(flags or {}) do
        flagNames[#flagNames+1] = tostring(flag)
    end
    table.sort(flagNames)
    --ngameupdate as well, in case the board changed without the memo being cleared.
    local key = table.concat({movementToken.charid, movementToken.loc.str,
        tostring(movementAllowanceDecis), dmhub.ngameupdate, table.concat(flagNames, ","),
        threat ~= nil and "oa" or ""}, "|")

    local memo = self:PlanningMemo()
    local area = memo.pathfindingAreas[key]
    if area == nil then
        local prof = ProfBegin("engine: CalculatePathfindingArea")
        local options = threat ~= nil and {avoidOpportunityAttacks = threat} or nil
        area = movementToken:CalculatePathfindingArea(movementAllowanceDecis, flags or {}, options)
        ProfEnd(prof)
        memo.pathfindingAreas[key] = area
    else
        ProfCount("pathfinding area memo hits")
    end

    local result = {}
    for square,info in pairs(area) do
        result[{square[1], square[2]}] = {loc = info.loc, cost = info.cost, provokes = info.provokes}
    end
    return result
end

function MonsterAI:CalculateMovementPaths(token, movementAllowanceDecis, flags)
    local movementToken = self:GetMovementToken(token)

    --Acting in place (a Dazed creature, see MovingCostsMainAction): the only
    --square it may plan to end on is the one it stands on, whichever move asks.
    if self:try_get("_tmp_inPlaceOnly") == token.charid and not PathFlagsAreShift(flags) then
        local here = movementToken.loc
        return {[{here.x, here.y}] = {loc = here, cost = 0}}
    end

    --A shift never provokes, so only a walk's area is searched for routes
    --around opportunity attacks.
    local threat = nil
    if not PathFlagsAreShift(flags) then
        threat = self:OpportunityAttackThreat(token)
    end
    local paths = self:PathfindingArea(movementToken, movementAllowanceDecis, flags, threat)

    --Staying put is always a plan. The engine drops every square the full
    --creature cannot fit at, its own included, so a creature boxed in or left
    --squeezed beside an obstacle got no squares at all and passed every turn
    --with heroes beside it (7V75VX52, E7ZM6G6F). Its exact loc makes the move
    --a no-op (MoveToken skips a destination it is already at).
    local here = movementToken.loc
    local haveHere = false
    for _,pathInfo in pairs(paths) do
        local loc = pathInfo.loc
        if loc.x == here.x and loc.y == here.y and loc.floor == here.floor then
            haveHere = true
            break
        end
    end
    if not haveHere then
        paths[{here.x, here.y}] = {loc = here, cost = 0}
    end
    local prof = ProfBegin("path overlap filter")
    local rejectedKeys = {}
    local numPaths = 0
    for key,pathInfo in pairs(paths) do
        numPaths = numPaths + 1
        if self:MovementLocOverlapsCreature(token, pathInfo.loc) then
            rejectedKeys[#rejectedKeys+1] = key
        end
    end
    for _,key in ipairs(rejectedKeys) do
        paths[key] = nil
    end
    ProfEnd(prof)

    --Never plan to end inside an Avoid zone. The path search already keeps
    --the AI out of them, but one it stands in stays walkable so it can get
    --out; drop those squares unless nowhere outside is reachable.
    local insideKeys = {}
    local anyOutside = false
    for key,pathInfo in pairs(paths) do
        if MonsterAI.InDirectiveZone("avoid", movementToken, pathInfo.loc) then
            insideKeys[#insideKeys+1] = key
        else
            anyOutside = true
        end
    end
    if anyOutside then
        for _,key in ipairs(insideKeys) do
            paths[key] = nil
        end
        numPaths = numPaths - #insideKeys
    end

    --Hold: a creature that stands on its post, or can reach it, only plans to
    --end its movement there.
    if MonsterAI.Holds(token) then
        local offPostKeys = {}
        local onPost = MonsterAI.InHoldZone(token, nil, movementToken)
        for key,pathInfo in pairs(paths) do
            if MonsterAI.InHoldZone(token, pathInfo.loc, movementToken) then
                onPost = true
            else
                offPostKeys[#offPostKeys+1] = key
            end
        end
        if onPost then
            for _,key in ipairs(offPostKeys) do
                paths[key] = nil
            end
            numPaths = numPaths - #offPostKeys
            self:PlanningMemo().holdActive[token.charid] = true
        end
    end

    --Avoid Opportunity Attacks: each square carries how many opportunity attacks
    --the engine's best route there provokes (none for staying put). While this
    --creature's moves are limited to safe squares
    --(ChooseAvoidingOpportunityAttacks), the squares that provoke are dropped.
    if threat ~= nil then
        local safeOnly = self:try_get("_tmp_oaSafeOnly") == token.charid
        local provokingKeys = {}
        for key,pathInfo in pairs(paths) do
            pathInfo.provokes = pathInfo.provokes or 0
            if pathInfo.provokes > 0 then
                provokingKeys[#provokingKeys+1] = key
            end
        end
        if safeOnly then
            for _,key in ipairs(provokingKeys) do
                paths[key] = nil
            end
            numPaths = numPaths - #provokingKeys
        end
    end

    ProfCount("pathfinding areas", 1)
    ProfCount("pathfinding area tiles", numPaths - #rejectedKeys)
    return paths
end

function MonsterAI:CalculateRemainingMovementPaths(token, flags)
    local movementToken = self:GetMovementToken(token)
    local remainingMovement = math.max(0,
        movementToken.properties:CurrentMovementSpeed()
        - movementToken.properties:DistanceMovedThisTurn())
    return self:CalculateMovementPaths(token, remainingMovement*10, flags)
end

--The 4th return is the notice subject (see SetWaiting) for the hero the
--status names.
function MonsterAI:CountPendingActivityReactions(activityId)
    local result = 0
    local status, failure, subject
    for _,token in ipairs(dmhub.allTokens) do
        if token.valid and token.playerControlled and token.properties ~= nil then
            local ok, pending, description, err, reactionId = pcall(token.properties.GetAIActivityReactionStatus, token.properties, activityId)
            if not ok then err = "could not inspect reaction state: " .. tostring(pending); pending = 1; reactionId = nil end
            result = result + pending
            --A disguised hero (Fury's Hybrid Form: Corven) has no token name.
            --A nil concat here once killed the wait and stranded its banner (PWGUJAAP).
            local name = token.name
            if type(name) ~= "string" or name == "" then
                name = "a hero"
            end
            if pending > 0 then
                status = "Waiting for " .. name .. "'s " .. (description or "reaction")
                subject = {charid = token.charid, triggerid = reactionId}
            end
            if err ~= nil then failure = name .. ": " .. tostring(err) end
        end
    end
    return result, status, failure, subject
end

--Count squad deaths that still need a player confirmation. This mirrors the
--red-skull eligibility in DrawSteelTokenHud, except that an available trigger
--does not hide the debt here: after the skull is clicked, death triggers and
--the Monster Death removal must finish before movement can continue.
function MonsterAI:CountPendingMinionDeathConfirmations()
    local countedSquads = {}
    local result = 0
    --minions whose chosen death is stuck (MarkStuckMinionDeaths) no longer
    --count against their squad's debt.
    local stuckBySquad = {}
    for _,token in ipairs(dmhub.GetTokens{haveProperties = true}) do
        local props = token.properties
        if token.valid and props ~= nil and props.minion and props:has_key("_tmp_minionSquad")
            and MonsterAI.IsMinionDeathStuck(token) then
            stuckBySquad[props._tmp_minionSquad] = (stuckBySquad[props._tmp_minionSquad] or 0) + 1
        end
    end
    for _,token in ipairs(dmhub.GetTokens{haveProperties = true}) do
        local props = token.properties
        if token.valid and props ~= nil and props.minion and not props.minionDead
            and props:has_key("_tmp_minionSquad") then
            local squad = props._tmp_minionSquad
            local healthSingle = squad.health_single or 0
            local damageTaken = squad.damage_taken or 0
            local gated = (props:CalculateNamedCustomAttribute("Gated Minion Deaths") or 0) > 0
            if not countedSquads[squad] and not gated and healthSingle > 0
                and damageTaken >= healthSingle then
                local deathOverflows = damageTaken
                    >= ((squad.num_recently_damaged or 0) + 1) * healthSingle
                local isDirectTarget = props.minionDamageTime == squad.damage_time

                --While damage timestamps are still arriving, the HUD withholds
                --the skull. Treat that as pending too so a cross-client update
                --cannot briefly look settled and release the movement barrier.
                if squad.damage_time_pending or isDirectTarget or deathOverflows then
                    countedSquads[squad] = true
                    local deathsOwed = math.floor(damageTaken / healthSingle)
                    local liveMinions = math.max(1, squad.liveMinions or deathsOwed)
                    result = result + math.max(0, math.min(liveMinions, deathsOwed) - (stuckBySquad[squad] or 0))
                end
            end
        end
    end
    return result
end

function MonsterAI:WaitForMovementActivity(movementToken, activityId)
    while movementToken.valid and movementToken.isMoving do
        coroutine.yield(0.05)
    end
    return self:WaitForActivityReactions(activityId)
end

--Hold the AI until every player prompt the activity provoked is answered and
--resolved (and any minion death confirmations are in), publishing what it
--waits on through the shared notice. The activity is a monster move
--(opportunity attacks) or an ability cast (Repulsive Ward on the damage it
--dealt). Returns true when clear; false plus a reason when the AI was stopped
--or a reaction could not be confirmed (the AI is stopped with a modal).
--An error inside the wait is re-raised after the shared "Waiting for ..."
--notice is cleared, so a failed wait can never leave its banner up (PWGUJAAP).
function MonsterAI:WaitForActivityReactions(activityId)
    local completed, reason
    local ok, err = self:RunYieldingFunction(function()
        completed, reason = self:WaitForActivityReactionsUnguarded(activityId)
    end)
    --Cleared here so every way out of the wait, error or not, clears it.
    MonsterAI.minionDeathWaitSince = nil
    if not ok then
        MonsterAI.reactionStatus = false
        MonsterAI.ClearWaiting()
        error(err, 0)
    end
    return completed, reason
end

--Answer the trigger prompts of AI-run minions while a squad owes deaths. A
--minion offered a trigger (an angulotl's Leapfrog) shows no death skull, and
--the panel's trigger poll cannot answer it until this turn ends, so the wait
--below could never finish (QNT42FK4). Each prompt is tried once per wait; one
--with no AI handler is left to the "Choose for me" banner in DrawSteelTokenHud.
--Minions are matched by minionDead, not IsDead: a doomed minion's squad pool
--may already read as dead.
---@param answered table<string, boolean> prompts already tried this wait
function MonsterAI:AnswerMinionTriggersDuringWait(answered)
    self:AnswerAITriggersDuringWait(answered, true)
end

--Answer the trigger prompts of every AI-run (non-player) creature while the AI
--thread is blocked in a wait, so its own trigger poll cannot run. The turn-start
--wait uses this: a monster whose Before Start of Turn trigger is a prompt holds
--its BeginTurn open until the prompt is answered. minionsOnly limits it to
--minions (the minion-death wait above); dyingOnly to recent prompts on
--creatures at 0 Stamina still on the map; hostileOf to the hostile prompts
--(Bleeding's Stamina loss) of that one creature. Each prompt is tried once per
--wait. Returns how many prompts it tried this call.
---@param answered table<string, boolean> prompts already tried this wait
---@param minionsOnly? boolean
---@param dyingOnly? boolean
---@param hostileOf? CharacterToken
---@return integer
function MonsterAI:AnswerAITriggersDuringWait(answered, minionsOnly, dyingOnly, hostileOf)
    local work = {}
    for _,token in ipairs(dmhub.allTokens) do
        local props = token.valid and token.properties or nil
        local eligible = false
        if props ~= nil and not MonsterAI.IsHumanPlayed(token) then
            if hostileOf ~= nil then
                eligible = token.charid == hostileOf.charid
            elseif dyingOnly then
                eligible = MonsterAI.TokenIsDyingOnMap(token)
            elseif props.minion then
                eligible = not props.minionDead
            elseif not minionsOnly then
                eligible = not props:IsDead()
            end
        end
        if eligible then
            ---@cast props creature
            for _,trigger in pairs(props:GetAvailableTriggers(true) or {}) do
                local key = string.format("%s:%s", tostring(token.charid), tostring(trigger.id))
                --Hidden members of a merged prompt (My Life For Yours when a blast
                --hits several allies) share one triggered action: answer only the
                --front card, whose accept runs the picked subject and dismisses the rest.
                if not answered[key] and not trigger.triggered and not trigger.dismissed
                    and trigger:try_get("mergedInto", false) == false
                    and (not dyingOnly or MonsterAI.IsRecentPrompt(trigger))
                    and (hostileOf == nil or trigger.hostile == true) then
                    answered[key] = true
                    work[#work+1] = {token = token, trigger = trigger}
                end
            end
        end
    end

    --Answered after the scan: answering one rewrites availableTriggers.
    for _,item in ipairs(work) do
        local token, trigger = item.token, item.trigger
        if token.valid and token.properties ~= nil then
            local responder = MonsterAI.new{token = token}
            local ok, err = responder:RunYieldingFunction(function()
                local handled = responder:HandleAvailableTrigger(token, trigger)
                --directorless: nobody else will answer an unhandled one (MonsterAIPanel.lua).
                if not handled then
                    MonsterAI.DismissUnhandledDirectorlessTrigger(responder, token, trigger)
                end
            end)
            if not ok then
                --Same recovery as the panel's trigger poll: dismiss it so the
                --skull comes back instead of the wait hanging on it.
                pcall(function()
                    token:ModifyProperties{
                        description = "AI Trigger Recovery",
                        undoable = false,
                        execute = function()
                            local liveTrigger = (token.properties:GetAvailableTriggers() or {})[trigger.id]
                            if liveTrigger ~= nil and not liveTrigger.triggered
                                and not liveTrigger.dismissed then
                                liveTrigger.dismissed = true
                                token.properties:DispatchAvailableTrigger(liveTrigger)
                            end
                        end,
                    }
                end)
                pcall(function()
                    responder:LogDecision("TRIGGER ERROR", {
                        category = "Triggered Action",
                        ability = trigger.abilityName,
                        reason = tostring(err),
                        result = "trigger dismissed while the AI was waiting",
                    })
                end)
            end
        end
    end
    return #work
end

--True while an AI-run creature at 0 Stamina has a death trigger waiting for
--running abilities to finish before it prompts.
---@return boolean
local function DyingCreatureTriggerQueued()
    for _,token in ipairs(dmhub.allTokens) do
        if not MonsterAI.IsHumanPlayed(token) and MonsterAI.TokenIsDyingOnMap(token)
            and ActivatedAbility.HasDeferredCastFor(token) then
            return true
        end
    end
    return false
end

--Answers the prompts of AI-run creatures at 0 Stamina (a War Dog's Loyalty
--Collar) so the blast lands before the AI acts again. These prompts only appear
--once the killing ability has finished, and the AI's between-turns trigger
--check does not run during a turn. Returns 0 at once when nothing is pending,
--else how many prompts it answered.
---@param timeout? number seconds, default 20
---@return integer
function MonsterAI:ResolveDyingCreatureTriggers(timeout)
    local deadline = dmhub.Time() + (timeout or 20)
    local answered = {}
    local total = 0
    while not mod.unloaded do
        local count = self:AnswerAITriggersDuringWait(answered, false, true)
        total = total + count
        --Every open prompt was just tried, so only a queued one can still come.
        if count == 0 and not DyingCreatureTriggerQueued() then
            return total
        end
        if dmhub.Time() >= deadline then
            self:LogDecision("DEATH TRIGGER WAIT TIMEOUT", {
                category = "Triggered Action",
                result = "continuing with a dying creature's trigger still pending",
            })
            return total
        end
        coroutine.yield(0.1)
    end
    return total
end

--Answers an AI-run creature's own hostile prompts (Bleeding's Stamina loss after
--a main action) now. Left to the between-turns trigger check they would wait
--until End Turn, where the saving throw can end Bleeding first and its damage
--step then finds nothing to hit (N11, 2026-11-28 playtest). Returns how many it
--answered; each answer waits for the cast it starts to finish.
---@param token CharacterToken
---@param timeout? number seconds, default 10
---@return integer
function MonsterAI:ResolveOwnHostileTriggers(token, timeout)
    if token == nil or not token.valid or MonsterAI.IsHumanPlayed(token) then
        return 0
    end
    local deadline = dmhub.Time() + (timeout or 10)
    local answered = {}
    local total = 0
    while not mod.unloaded do
        local count = self:AnswerAITriggersDuringWait(answered, false, false, token)
        total = total + count
        if count == 0 and not ActivatedAbility.HasDeferredCastFor(token) then
            return total
        end
        if dmhub.Time() >= deadline then
            return total
        end
        coroutine.yield(0.1)
    end
    return total
end

function MonsterAI:WaitForActivityReactionsUnguarded(activityId)
    local pending, status, failure = self:CountPendingActivityReactions(activityId)
    local pendingMinionDeaths = self:CountPendingMinionDeathConfirmations()
    if pending == 0 and pendingMinionDeaths == 0 and failure == nil then
        return true
    end

    self:LogDecision("PLAYER REACTION WAIT START", {
        activity = activityId,
        pendingPlayerPrompts = pending,
        pendingMinionDeaths = pendingMinionDeaths,
        result = "waiting for player prompts and minion death confirmations",
    })

    local startedAt = dmhub.Time()
    local idleSince = nil
    local deathsOnlySince = nil
    local answeredTriggers = {}
    local isAIRunning = rawget(MonsterAI, "IsAIRunning")
    local cancelWhenAIStops = MonsterAI.active and isAIRunning ~= nil
        and isAIRunning()
    while true do
        if mod.unloaded or (cancelWhenAIStops and not MonsterAI.active) then
            MonsterAI.reactionStatus = false
            MonsterAI.ClearWaiting()
            return false, mod.unloaded and "Monster AI module unloaded"
                or "Monster AI stop requested"
        end

        local subject
        pending, status, failure, subject = self:CountPendingActivityReactions(activityId)
        if failure ~= nil then
            MonsterAI.reactionStatus = false
            MonsterAI.ClearWaiting()
            MonsterAI.reactionFailure = "AI paused: " .. failure .. ". Check the reaction manually before restarting AI."
            self:LogDecision("PLAYER REACTION FAILED", {activity = activityId,
                reason = failure, result = "AI stopped; initiative remains on this monster"})
            MonsterAI.StopAI()
            pcall(function()
                gui.ModalMessage{title = "Monster AI Paused", message = MonsterAI.reactionFailure}
            end)
            return false, failure
        end
        pendingMinionDeaths = self:CountPendingMinionDeathConfirmations()
        local deathsStatus = nil
        if status == nil and pendingMinionDeaths > 0 then
            --Name the player who has to click the skulls, so nobody else
            --wonders what the monsters are waiting for (SUGSV6JZ).
            local chooser = self:MinionDeathChooserName()
            deathsStatus = chooser ~= nil
                and string.format("Waiting for %s to choose which minions die", chooser)
                or "Waiting for minion death confirmations"
        end
        MonsterAI.reactionStatus = status or deathsStatus or false
        MonsterAI.SetWaiting("reaction", NoticeTextFromReactionStatus(MonsterAI.reactionStatus),
            status ~= nil and subject or nil)
        if pending == 0 and pendingMinionDeaths == 0 then
            idleSince = idleSince or dmhub.Time()
            if dmhub.Time() - idleSince >= 0.3 then
                break
            end
        else
            idleSince = nil
            if pending == 0 then
                self:AnswerMinionTriggersDuringWait(answeredTriggers)
                --Choose which minions our attacks killed now: this wait can't end
                --until someone chooses them.
                self:ResolvePendingMinionDeaths(0)
                self:MarkStuckMinionDeaths()
                deathsOnlySince = deathsOnlySince or dmhub.Time()
            else
                deathsOnlySince = nil
            end
        end
        --After a few seconds of waiting only on minion deaths, the token HUD
        --offers "Choose for me".
        MonsterAI.minionDeathWaitSince = deathsOnlySince
        coroutine.yield(0.1)
    end

    self:LogDecision("PLAYER REACTION WAIT FINISHED", {
        activity = activityId,
        result = "all player prompts and minion death confirmations resolved",
        duration = dmhub.Time() - startedAt,
    })
    MonsterAI.reactionStatus = false
    MonsterAI.ClearWaiting()
    return true
end

--Seconds to wait for the turn's creatures to finish starting their turn. This
--is normally instant; the cap stops a turn start that never finishes from
--holding the table for good.
local g_turnStartWaitSeconds = 30

--- Holds a monster turn the AI just began until its start has played out, so
--- the monsters do not act while a hero is still answering, or still resolving,
--- a trigger that fired when the monster started its turn.
--- turnStart is what the AI recorded when it began the turn:
---   activityId: the id passed to BeginTurn, which tags the turn start's events.
---   pending.count: how many of the turn's creatures have not finished BeginTurn.
--- Returns true when the turn may go ahead; false (plus a reason) when the AI
--- was stopped, or a hero's reaction could not be confirmed (the AI is paused).
--- Stops waiting on a creature that has not reported back after g_turnStartWaitSeconds.
--- @param turnStart {activityId: string, pending: {count: integer}}
--- @return boolean, string|nil
function MonsterAI:WaitForTurnStart(turnStart)
    if turnStart.pending.count > 0 then
        self:LogDecision("TURN START WAIT", {activity = turnStart.activityId,
            result = "waiting for start-of-turn triggers to fire"})
    end
    local startedAt = dmhub.Time()
    local answeredTriggers = {}
    while turnStart.pending.count > 0 do
        if mod.unloaded or not MonsterAI.active then
            MonsterAI.ClearWaiting()
            return false, "Monster AI stop requested"
        end
        --The panel's trigger poll cannot run while this waits, and a monster's
        --own Before Start of Turn prompt holds its BeginTurn open until answered.
        self:AnswerAITriggersDuringWait(answeredTriggers)
        if turnStart.pending.count <= 0 then
            break
        end
        if dmhub.Time() - startedAt >= g_turnStartWaitSeconds then
            self:LogDecision("TURN START WAIT TIMEOUT", {activity = turnStart.activityId,
                pending = turnStart.pending.count, result = "playing the turn anyway"})
            break
        end
        MonsterAI.SetWaiting("turnstart", "Waiting for start-of-turn effects")
        coroutine.yield(0.1)
    end
    MonsterAI.ClearWaiting()

    --BeginTurn reports back as soon as its triggers have started, not when they
    --finish. A hero's start-of-turn resource cast (a Conduit's prayer: a choice,
    --a roll, then the Piety) runs on for several seconds, and the hero once cast
    --Healing Grace before its Piety arrived (2026-12-05). Wait for every cast
    --this turn start set off.
    local function TurnStartCastRunning()
        for co,info in pairs(ActivatedAbility.coroutineStorage) do
            local castSymbols = info.options ~= nil and info.options.symbols or nil
            if coroutine.status(co) ~= "dead" and castSymbols ~= nil
                and castSymbols.aiActivityId == turnStart.activityId then
                return info
            end
        end
        return nil
    end
    local running = TurnStartCastRunning()
    if running ~= nil then
        self:LogDecision("TURN START WAIT", {activity = turnStart.activityId,
            ability = running.ability ~= nil and running.ability.name or nil,
            result = "waiting for start-of-turn casts to finish"})
    end
    while running ~= nil do
        if mod.unloaded or not MonsterAI.active then
            MonsterAI.ClearWaiting()
            return false, "Monster AI stop requested"
        end
        self:AnswerAITriggersDuringWait(answeredTriggers)
        if dmhub.Time() - startedAt >= g_turnStartWaitSeconds then
            self:LogDecision("TURN START WAIT TIMEOUT", {activity = turnStart.activityId,
                ability = running.ability ~= nil and running.ability.name or nil,
                result = "playing the turn anyway"})
            break
        end
        MonsterAI.SetWaiting("turnstart", "Waiting for start-of-turn effects")
        coroutine.yield(0.1)
        running = TurnStartCastRunning()
    end
    MonsterAI.ClearWaiting()

    --A trigger fired while another cast is resolving posts its prompt only once
    --that cast ends, so let casts settle before counting the heroes' prompts.
    self:WaitForAbilityIdle(5)
    return self:WaitForActivityReactions(turnStart.activityId)
end

--- Move options for a walk by a creature avoiding opportunity attacks: adds
--- Move's avoidOpportunityAttacks, budgeted at what the planned route to loc
--- costs (plannedPaths, else self.paths), so the creature walks a route as safe
--- as the one it was planned with and never further than planned. A
--- destination outside that area gets no budget: the engine then keeps to the
--- shortest route's length. Straight-line and forced moves are left alone; the
--- engine ignores it for a shift.
--- @param token CharacterToken
--- @param loc Loc
--- @param options table|nil
--- @param plannedPaths? table the movement area loc was planned in. Defaults to self.paths, which belongs to the creature whose turn it is, so a squad-mate must pass its own.
--- @return table|nil
function MonsterAI:OpportunityAttackMoveOptions(token, loc, options, plannedPaths)
    if options ~= nil and (options.straightline or options.forced) then
        return options
    end
    local threat = self:OpportunityAttackThreat(token)
    if threat == nil then
        return options
    end

    local budget = nil
    for _,info in pairs(plannedPaths or self:try_get("paths") or {}) do
        local pathLoc = info.loc
        if pathLoc.x == loc.x and pathLoc.y == loc.y and pathLoc.floor == loc.floor then
            budget = info.cost
            break
        end
    end

    local result = {}
    for key,value in pairs(options or {}) do
        result[key] = value
    end
    result.avoidOpportunityAttacks = {attackers = threat.attackers, penalty = threat.penalty, budget = budget}
    return result
end

--plannedPaths: the movement area loc was chosen from, when that is not
--self.paths (a squad-mate's own area). See OpportunityAttackMoveOptions.
function MonsterAI:MoveToken(token, loc, options, continueIfActorDies, plannedPaths)
    --before the memo is cleared: the threat is read from the planning answers.
    options = self:OpportunityAttackMoveOptions(token, loc, options, plannedPaths)
    --the board is about to change; forget planning answers (see PlanningMemo).
    self._tmp_planningMemo = nil
    local movementToken = self:GetMovementToken(token)
    local fromLoc = movementToken ~= nil and movementToken.loc or nil
    --Plans often keep the creature where it stands (movement-cost 0). Never ask
    --the engine to move there: it is not a move, and it used to nudge size 2+
    --creatures a square (NYQSV5BJ). No path is returned, as for a refused move.
    if self:MovementTokenIsAtLoc(token, loc) then
        self:LogDecision("MOVEMENT SKIPPED", {
            actor = self.TokenLogName(token),
            actorId = token ~= nil and token.charid or nil,
            to = self.LocLogName(loc),
            movementToken = movementToken ~= token and self.TokenLogName(movementToken) or nil,
            reason = "already at the destination",
        })
        return nil, true
    end
    local overlapsCreature, overlappingCreature = self:MovementLocOverlapsCreature(token, loc)
    if overlapsCreature then
        self:LogDecision("MOVEMENT REJECTED", {
            actor = self.TokenLogName(token),
            actorId = token ~= nil and token.charid or nil,
            from = self.LocLogName(fromLoc),
            to = self.LocLogName(loc),
            movementToken = movementToken ~= token and self.TokenLogName(movementToken) or nil,
            targets = self.TargetsLogName({{token = overlappingCreature}}),
            reason = "destination footprint overlaps another live creature",
        })
        if not continueIfActorDies then
            self._tmp_moveFailure = "movement destination overlaps another creature"
        end
        return nil, true
    end
    self:LogDecision("MOVEMENT START", {
        actor = self.TokenLogName(token),
        actorId = token ~= nil and token.charid or nil,
        from = self.LocLogName(fromLoc),
        to = self.LocLogName(loc),
        movementToken = movementToken ~= token and self.TokenLogName(movementToken) or nil,
        freeMovement = options ~= nil and options.freeMovement == true or nil,
    })
    local activityId = dmhub.GenerateGuid()
    local previousActivityId = creature.SetTokenAIActivity(movementToken.charid, activityId)
    local moveOk, result = pcall(function()
        return movementToken:Move(loc, options)
    end)
    creature.SetTokenAIActivity(movementToken.charid, previousActivityId)
    if not moveOk then
        error(result)
    end
    self:LogDecision("MOVEMENT ISSUED", {
        actor = self.TokenLogName(token),
        actorId = token ~= nil and token.charid or nil,
        from = self.LocLogName(fromLoc),
        to = self.LocLogName(loc),
        result = result ~= nil and "path accepted" or "no path returned",
    })

    if result ~= nil then
        local completed, reason = self:WaitForMovementActivity(movementToken, activityId)
        if not completed then
            self._tmp_abortTurn = reason
            error(reason)
        end
        --An opportunity attack may have killed the mover; its death trigger
        --(Loyalty Collar) fires now, not after the turn. During a cast it can't
        --go off until that cast ends, and the cast waits for it then.
        if creature.GetAIActivityInProgress() == nil then
            self:ResolveDyingCreatureTriggers()
        end
        if not self.TokenIsLiveCombatant(token) then
            if continueIfActorDies then
                self:LogDecision("MOVEMENT ACTOR LOST", {
                    actor = self.TokenLogName(token),
                    actorId = token ~= nil and token.charid or nil,
                    reason = "actor is no longer a live combatant after a player reaction",
                    result = "caller may continue with other actors",
                })
                return result, false
            end
            self._tmp_actorInterrupted = "actor is no longer a live combatant after a player reaction"
            error(self._tmp_actorInterrupted)
        end
    end
    if not continueIfActorDies and (options == nil or not options.straightline)
        and not self:MovementTokenIsAtLoc(token, loc) then
        self._tmp_moveFailure = "movement did not reach the planned destination"
        --It moved but was stopped early (a trap, a reaction), so the move may
        --still work from where it stands: HandleMoveExecutionFailure re-plans it.
        local mover = self:GetMovementToken(token)
        if fromLoc ~= nil and mover ~= nil and mover.loc.str ~= fromLoc.str then
            self._tmp_moveFellShort = true
        end
    end
    return result, true
end

--- True when the creature has line of effect to the square at loc, aura walls
--- included. Use this to aim an area's centre: GetLineOfSight with a square
--- ignores walls made by auras, such as a Walking Boulder's Pile Up.
--- @param token CharacterToken
--- @param loc Loc
--- @param pierceWalls? number How many thin walls the line may pass through.
--- @return boolean
function MonsterAI.HasLineOfEffectToSquare(token, loc, pierceWalls)
    return token:GetLineOfSightToSpace(loc, pierceWalls) > 0
end

-- Engine Distance measures only the horizontal footprint. Draw Steel uses
-- free diagonals in 3D, measured between the creatures' occupied squares.
-- Absolute altitude includes floor elevation and mounted riders.
function MonsterAI.TargetDistance(actor, target)
    local actorBottom, targetBottom = actor.altitude, target.altitude
    local actorTop = actorBottom + math.max(1, actor.tileSize) - 1
    local targetTop = targetBottom + math.max(1, target.tileSize) - 1
    local vertical = math.max(0, targetBottom - actorTop, actorBottom - targetTop)
    return math.max(actor:Distance(target), vertical * dmhub.unitsPerSquare)
end

-- Use the real token volume (including riders) at a proposed destination.
function MonsterAI:TargetDistanceFromLoc(actor, target, loc)
    local distance
    self:ExecuteWithTheoreticalMovementLoc(actor, loc, function()
        distance = self.TargetDistance(actor, target)
    end)
    return distance
end

function MonsterAI:ExecuteWithTheoreticalMovementLoc(token, loc, fn)
    local movementToken = self:GetMovementToken(token)
    return movementToken:ExecuteWithTheoreticalLoc(loc, fn)
end

--True when the creature, or the mount it rides, is on loc's square, floor and altitude.
--Tiny-creature slots ("x,y,floor|4") are ignored: the engine can tag any token's loc
--with one, even a size 2 creature's.
function MonsterAI:MovementTokenIsAtLoc(token, loc)
    if loc == nil then
        return false
    end
    local here = self:GetMovementToken(token).loc
    return here.xyfloorOnly.str == loc.xyfloorOnly.str and here.altitude == loc.altitude
end

local function OrderMountedRidersFirst(tokens)
    local tokensById = {}
    local ridersByMountId = {}
    for _,token in ipairs(tokens) do
        tokensById[token.charid] = token
    end

    for _,token in ipairs(tokens) do
        local mountId = token.mountedOn
        if mountId ~= nil and tokensById[mountId] ~= nil then
            ridersByMountId[mountId] = ridersByMountId[mountId] or {}
            ridersByMountId[mountId][#ridersByMountId[mountId]+1] = token
        end
    end

    local result = {}
    local emitted = {}
    local visiting = {}
    local function EmitToken(token)
        if emitted[token.charid] or visiting[token.charid] then
            return
        end

        visiting[token.charid] = true
        for _,rider in ipairs(ridersByMountId[token.charid] or {}) do
            EmitToken(rider)
        end
        visiting[token.charid] = nil
        emitted[token.charid] = true
        result[#result+1] = token
    end

    for _,token in ipairs(tokens) do
        EmitToken(token)
    end

    return result
end

-- Choose the leader for a shared initiative. Non-minions outrank minions,
-- squad captains outrank other non-minions, and EV breaks remaining ties.
function MonsterAI:FindMostSeniorInitiativeGroupMember(tokens)
    local best = nil
    local bestNonMinion = false
    local bestCaptain = false
    local bestEV = -math.huge

    for _,token in ipairs(tokens or {}) do
        if token ~= nil and token.valid and token.properties ~= nil
            and not token.properties:IsDead() then
            local nonMinion = not token.properties.minion
            local captain = nonMinion and token.properties:MinionSquad() ~= nil
            local ev = token.properties:EV()
            if best == nil
                or (nonMinion and not bestNonMinion)
                or (nonMinion == bestNonMinion and captain and not bestCaptain)
                or (nonMinion == bestNonMinion and captain == bestCaptain and ev > bestEV) then
                best = token
                bestNonMinion = nonMinion
                bestCaptain = captain
                bestEV = ev
            end
        end
    end

    return best
end

function MonsterAI:TelegraphAreaAbility(ability, area, symbols)
    local label = ability.name or "Area Ability"
    if symbols ~= nil and symbols.spellname ~= nil then
        label = symbols.spellname
    end

    for i = 1, self.areaTelegraphBlinks do
        local marker = area:Mark{
            color = "white",
            video = "divinationline.webm",
            label = label,
        }
        self.Sleep(self.areaTelegraphOnTime)
        marker:Destroy()
        self.Sleep(self.areaTelegraphOffTime)
    end
end

--- True when a prompt the AI could not answer belongs to a hero played on
--- this machine, so it should be shown here even with no Director.
--- A hero played on another machine gets the prompt on that machine, and
--- the host must never choose for someone else's hero.
--- @param casterToken nil|CharacterToken
--- @return boolean
function MonsterAI.PromptBelongsToLocalHero(casterToken)
    return casterToken ~= nil and casterToken.valid == true
        and MonsterAI.IsHumanPlayed(casterToken)
        and TokenPromptControllerId(casterToken) == nil
end

--- Answer a prompt for an AI-run hero that no registered handler answered.
--- Returns "inherit", "skip" or "prompt" as HandlePrompt does, or nil to let
--- HandlePrompt carry on. Hero AI replaces it.
--- @return string|nil
function MonsterAI:HeroPromptFallback(invokerToken, casterToken, abilityClone, symbols, options)
    return nil
end

--Returns "skip" when the caster has left the map (or the invoker, if checkInvoker
--is true), nil otherwise. "skip" ends the invoke unused, as if it were declined.
--The engine also stops an invoke whose invoker is gone; checking here as well keeps
--us from reading the invoker's missing properties first.
local function SkipPromptForMissingToken(ai, abilityClone, invokerToken, casterToken, checkInvoker)
    local casterGone = TokenLeftMap(casterToken)
    local invokerGone = checkInvoker and TokenLeftMap(invokerToken)
    if not casterGone and not invokerGone then
        return nil
    end
    ai:LogDecision("PROMPT SKIPPED", {
        ability = abilityClone.name,
        actorId = casterToken ~= nil and casterToken.charid or nil,
        reason = casterGone and "the caster has left the map" or "the invoker has left the map",
        result = "skipped",
    })
    return "skip"
end

--Placed areas a prompt answer can aim with one square (the same shapes BuildPlanArea builds).
local g_promptAreaTargetTypes = {cube = true, line = true, cone = true, sphere = true, cylinder = true}

--The area an AI prompt answer put on a parent cast's shared options, keyed by that
--options table. Every invoke of one cast shares the table, so Fire Solo's cube would
--otherwise reach the Roar cast after it. Weak keys: the tables go with their casts.
local g_aiPromptAreas = setmetatable({}, {__mode = "k"})

--- True when a planned answer (SetTargetsForExpectedPrompt) is for this prompt.
--- A seed naming an ability waits for that prompt. An unnamed seed is taken by the
--- next prompt, except a caster burst (`all`): it has nothing to aim, and taking the
--- seed left Chorus of Destruction's shift without its destination.
--- @param entry table the seed
--- @param abilityClone ActivatedAbility the prompt's ability
--- @return boolean
function MonsterAI.ExpectedPromptMatches(entry, abilityClone)
    if entry.abilityName ~= nil then
        return trim(entry.abilityName) == trim(abilityClone.name or "")
    end
    return abilityClone.targetType ~= "all"
end

--- Every live creature a caster burst (`all`) reaches: within its range and passing
--- its filter, as ExecuteAbility gathers them for a direct cast.
--- @param casterToken CharacterToken
--- @param abilityClone ActivatedAbility
--- @param symbols nil|table
--- @return {token: CharacterToken}[]
function MonsterAI:PromptBurstTargets(casterToken, abilityClone, symbols)
    local result = {}
    local range = abilityClone:GetRange(casterToken.properties, symbols)
    local source = abilityClone:GetRangeSource(casterToken)
    for _,token in ipairs(dmhub.allTokens) do
        if self.TokenIsLiveCombatant(token)
            and MonsterAI.TargetDistance(source, token) <= range
            and abilityClone:TargetPassesFilter(casterToken, token, symbols or {}) then
            result[#result+1] = {token = token}
        end
    end
    return result
end

--- Fill in the creatures an AI prompt answer leaves out. The cast's power roll only
--- rolls against targets with a token, so a square alone hits nobody (Fire Solo,
--- 2026-11-29 playtest).
--- * A caster burst (`all`) answered with a square, or not answered at all, gets every
---   creature it reaches. With none it is declined. An answer naming creatures, or an
---   explicit empty list, is the handler's choice and is kept.
--- * A placed area answered with only a square gets the shape aimed there, as
---   targetArea, and the creatures inside it.
--- Anything else, and answers that already name creatures, come back unchanged.
--- @param casterToken CharacterToken
--- @param abilityClone ActivatedAbility
--- @param symbols nil|table the invoke's symbols; a built area is added to them
--- @param answer nil|table the handler's or seed's answer
--- @return nil|table answer
function MonsterAI:CompletePromptAreaAnswer(casterToken, abilityClone, symbols, answer)
    local namesCreature = false
    local aimedLoc = nil
    for _,target in ipairs(answer ~= nil and answer.targets or {}) do
        if target.token ~= nil then
            namesCreature = true
        elseif target.loc ~= nil and aimedLoc == nil then
            aimedLoc = target.loc
        end
    end

    if abilityClone.targetType == "all" then
        --An explicit empty list is the handler's own choice (the War Dog Amalgamite
        --turns its rider down that way), so only no answer or a square is filled in.
        if namesCreature or (answer ~= nil and aimedLoc == nil) then
            return answer
        end
        local targets = self:PromptBurstTargets(casterToken, abilityClone, symbols)
        if #targets == 0 then
            return {decline = true, reason = "no creature in the burst passes its filter"}
        end
        local result = answer ~= nil and table.shallow_copy(answer) or {}
        result.targets = targets
        result.targetArea = nil
        result.targetAreaList = nil
        self:LogDecision("PROMPT AREA TARGETS", {
            ability = abilityClone.name,
            targets = self.TargetsLogName(targets),
            result = "every creature the burst reaches",
        })
        return result
    end

    if answer == nil or namesCreature or aimedLoc == nil or answer.targetArea ~= nil
        or answer.targetAreaList ~= nil or not g_promptAreaTargetTypes[abilityClone.targetType] then
        return answer
    end

    local area = self:BuildPlanArea(casterToken, abilityClone, {center = aimedLoc})
    if area == nil then
        self:LogDecision("PROMPT AREA TARGETS", {
            ability = abilityClone.name,
            to = self.LocLogName(aimedLoc),
            result = "could not build the area; the square is passed on as it is",
        })
        return answer
    end

    local filterSymbols = table.shallow_copy(symbols or {})
    filterSymbols.targetArea = area
    local targets = {}
    for _,token in pairs(dmhub.tokenInfo.TokensInShape(area)) do
        if self.TokenIsLiveCombatant(token)
            and abilityClone:TargetPassesFilter(casterToken, token, filterSymbols) then
            targets[#targets+1] = {token = token}
        end
    end
    if symbols ~= nil then
        symbols.targetArea = area
    end
    local result = table.shallow_copy(answer)
    result.targets = targets
    result.targetArea = area
    self:LogDecision("PROMPT AREA TARGETS", {
        ability = abilityClone.name,
        to = self.LocLogName(aimedLoc),
        targets = self.TargetsLogName(targets),
        result = "the creatures in the area aimed at the planned square",
    })
    return result
end

--- Put an AI prompt answer on the parent cast's options, first removing an area an
--- earlier AI answer left there (see g_aiPromptAreas). An area the cast itself
--- placed is left alone.
--- @param options table
--- @param answer table
function MonsterAI.ApplyPromptAnswer(options, answer)
    local stale = g_aiPromptAreas[options]
    if stale ~= nil then
        if stale.targetArea ~= nil and options.targetArea == stale.targetArea then
            options.targetArea = nil
        end
        if stale.targetAreaList ~= nil and options.targetAreaList == stale.targetAreaList then
            options.targetAreaList = nil
        end
        g_aiPromptAreas[options] = nil
    end
    --A creature target also carries its square, as the action bar's targets
    --do: a swap (Maniple Tactics, Elemental Swap) reads the square, not the
    --token, and a handler that answered with the token alone broke the cast.
    if type(answer.targets) == "table" then
        for _,target in ipairs(answer.targets) do
            if type(target) == "table" and target.loc == nil and target.token ~= nil and target.token.valid then
                target.loc = target.token.loc
            end
        end
    end
    for k,v in pairs(answer) do
        options[k] = v
    end
    if answer.targetArea ~= nil or answer.targetAreaList ~= nil then
        g_aiPromptAreas[options] = {targetArea = answer.targetArea, targetAreaList = answer.targetAreaList}
    end
end

function MonsterAI:HandlePrompt(invokerToken, casterToken, abilityClone, symbols, options)
    local skipped = SkipPromptForMissingToken(self, abilityClone, invokerToken, casterToken, true --[[checkInvoker]])
    if skipped ~= nil then
        --This prompt will not run, so drop the targets planned for it; otherwise
        --the invoker's next prompt in this action would pick them up.
        local expectedEntry = self:try_get("_tmp_expectedPromptTarget")
        if expectedEntry ~= nil and invokerToken ~= nil and expectedEntry.casterid == invokerToken.charid then
            self._tmp_expectedPromptTarget = nil
        end
        return skipped
    end
    local invokerMonsterType = invokerToken.properties:try_get("monster_type", "")
    self:LogDecision("PROMPT RECEIVED", {
        actor = self.TokenLogName(casterToken),
        actorId = casterToken ~= nil and casterToken.charid or nil,
        ability = abilityClone.name,
        prompt = string.format("%s:%s", invokerMonsterType, abilityClone.name),
        invoker = self.TokenLogName(invokerToken),
    })

    --the ability directly inserted the expected targets.
    local expectedEntry = self:try_get("_tmp_expectedPromptTarget")
    if expectedEntry ~= nil and expectedEntry.casterid == invokerToken.charid
        and MonsterAI.ExpectedPromptMatches(expectedEntry, abilityClone) then
        self._tmp_expectedPromptTarget = nil

        --The expected targets were chosen for the position the caster PLANNED
        --to reach; if the preceding movement stopped short (collision, blocked
        --path), some may now be out of range and striking them would violate
        --the rules. Keep only targets legal from the caster's actual position.
        --If none remain, fall through to the registered prompt handler / DM.
        local targets = {}
        local range = abilityClone:GetRange(casterToken.properties)
        for _,target in ipairs(expectedEntry.targets or {}) do
            if target.token == nil or MonsterAI.TargetDistance(abilityClone:GetRangeSource(casterToken), target.token) <= range then
                targets[#targets+1] = target
            else
                self:LogDecision("PROMPT TARGET REJECTED", {
                    ability = abilityClone.name,
                    targets = self.TargetsLogName({target}),
                    reason = "planned target is now out of range",
                })
            end
        end

        local answer = nil
        if #targets > 0 then
            answer = self:CompletePromptAreaAnswer(casterToken, abilityClone, symbols, {targets = targets})
                or {targets = targets}
            if answer.decline == true then
                self:LogDecision("PROMPT DECLINED", {
                    ability = abilityClone.name,
                    prompt = "expected targets",
                    reason = answer.reason,
                })
                return "skip"
            end
            targets = answer.targets or {}
        end

        if answer ~= nil then
            --line-of-sight rays so viewers can see who is being struck, the
            --same feedback ExecuteAbility draws for direct casts. The prompt
            --path has no cast-finished hook, so clean them up on a timer.
            local rays = {}
            for _,target in ipairs(targets) do
                if target.token ~= nil then
                    rays[#rays+1] = dmhub.MarkLineOfSight(casterToken, target.token, casterToken.properties:GetPierceWalls())
                end
            end
            if #rays > 0 then
                dmhub.Schedule(6, function()
                    for _,ray in ipairs(rays) do
                        ray:DestroyLineOfSight()
                    end
                end)
            end

            if expectedEntry.sleep then
                self.Sleep(expectedEntry.sleep)
            end
            MonsterAI.ApplyPromptAnswer(options, {
                targets = targets,
                targetArea = answer.targetArea,
                targetAreaList = answer.targetAreaList,
            })
            self:LogDecision("PROMPT RESOLVED", {
                ability = abilityClone.name,
                prompt = "expected targets",
                targets = self.TargetsLogName(targets),
                result = "automatic",
            })
            return "inherit"
        end
    end

    --The invoker can be an object token (e.g. a wall voxel prompting for a
    --target near it), whose TargetableObject properties have no monster_type
    --field; AIMonsterTypes copes with that.
    --Monster-qualified handlers get the first chance to answer shared wrapper
    --names (the invoker's own type, then its "similar to" type). A nil result
    --can then fall through to the generic handler.
    local handlers = {}
    local qualifiedHandlers = {}
    for _,monsterType in ipairs(MonsterAI.AIMonsterTypes(invokerToken.properties)) do
        local qualifiedPrompt = string.format("%s:%s", monsterType, abilityClone.name)
        local qualifiedHandler = self.prompts[qualifiedPrompt]
        if qualifiedHandler ~= nil and not qualifiedHandlers[qualifiedHandler] then
            qualifiedHandlers[qualifiedHandler] = true
            handlers[#handlers+1] = {
                handler = qualifiedHandler,
                name = qualifiedHandler.id or qualifiedPrompt,
            }
        end
    end
    local genericHandler = self.prompts[abilityClone.name]
    if genericHandler ~= nil and not qualifiedHandlers[genericHandler] then
        handlers[#handlers+1] = {
            handler = genericHandler,
            name = genericHandler.id or abilityClone.name,
        }
    end

    local attemptedHandlers = {}
    for _,entry in ipairs(handlers) do
        local handler = entry.handler
        attemptedHandlers[#attemptedHandlers+1] = entry.name
        local result = handler.handler(self, invokerToken, casterToken, abilityClone, symbols, options)
        --A handler can pause (the Free Strike handler shows a speech line and waits for
        --hero reactions), and a minion killed meanwhile is off the map when it returns.
        --Only the caster matters now: the cast can still go ahead without its invoker.
        skipped = SkipPromptForMissingToken(self, abilityClone, invokerToken, casterToken, false --[[checkInvoker]])
        if skipped ~= nil then
            return skipped
        end
        --{decline = true} turns the offer down, as a player's Skip would. Needed for
        --self-targeted abilities, which still resolve on the caster when given no targets.
        if result ~= nil and result.decline == true then
            self:LogDecision("PROMPT DECLINED", {
                ability = abilityClone.name,
                prompt = entry.name,
                reason = result.reason,
            })
            return "skip"
        end
        if result ~= nil then
            local selectedAbility = result.abilityOverride or abilityClone
            if selectedAbility.targetType == "target" then
                local range = selectedAbility:GetRange(casterToken.properties, symbols)
                for _,target in ipairs(result.targets or {}) do
                    if target.token ~= nil and self.TargetDistance(selectedAbility:GetRangeSource(casterToken), target.token) > range then
                        self:LogDecision("PROMPT TARGET REJECTED", {
                            ability = selectedAbility.name,
                            reason = "target is outside range including altitude",
                        })
                        result = nil
                        break
                    end
                end
            end
        end
        if result ~= nil and result.abilityOverride == nil then
            result = self:CompletePromptAreaAnswer(casterToken, abilityClone, symbols, result)
            if result ~= nil and result.decline == true then
                self:LogDecision("PROMPT DECLINED", {
                    ability = abilityClone.name,
                    prompt = entry.name,
                    reason = result.reason,
                })
                return "skip"
            end
        end
        if result ~= nil then
            MonsterAI.ApplyPromptAnswer(options, result)

            self:LogDecision("PROMPT RESOLVED", {
                ability = abilityClone.name,
                prompt = entry.name,
                targets = self.TargetsLogName(result.targets),
                result = result.abilityOverride ~= nil
                    and string.format("automatic with ability %s", result.abilityOverride.name)
                    or "automatic",
            })
            return "inherit"
        end
    end

    --A caster burst (`all`) needs no choice: it hits everyone it reaches, as it
    --does for a player who confirms it. Roar and Ram's Defiance had no handler and
    --were skipped (2026-11-29 playtest). A hero's own burst stays with its player.
    if abilityClone.targetType == "all" and not MonsterAI.IsHumanPlayed(casterToken) then
        local answer = self:CompletePromptAreaAnswer(casterToken, abilityClone, symbols, nil)
        if answer == nil or answer.decline == true then
            self:LogDecision("PROMPT DECLINED", {
                ability = abilityClone.name,
                prompt = "caster burst",
                reason = answer ~= nil and answer.reason or nil,
            })
            return "skip"
        end
        MonsterAI.ApplyPromptAnswer(options, answer)
        self:LogDecision("PROMPT RESOLVED", {
            ability = abilityClone.name,
            prompt = "caster burst",
            targets = self.TargetsLogName(answer.targets),
            result = "automatic",
        })
        return "inherit"
    end

    --An AI-run hero has no player to ask: Hero AI answers what no handler did.
    if MonsterAI.IsAIHero(casterToken) then
        local answer = self:HeroPromptFallback(invokerToken, casterToken, abilityClone, symbols, options)
        if answer ~= nil then
            return answer
        end
    elseif MonsterAI.UsesMonsterPromptFallback(casterToken) then
        --likewise a monster's prompt no band handler answered.
        local answer = self:MonsterPromptFallback(invokerToken, casterToken, abilityClone, symbols, options)
        if answer ~= nil then
            return answer
        end
    end

    --Nobody plays the Director here, so a Director prompt would go to the
    --host, who is one of the players: they were handed the Minotaur's
    --retaliatory strike to choose (R6ATBX7P). Skip the choice instead; the
    --invoke ends as if it were declined.
    if dmhub.directorlessPlay == true then
        --A hero played on this machine is the exception: that choice belongs
        --to the hero's player, not to the Director.
        if MonsterAI.PromptBelongsToLocalHero(casterToken) then
            self:LogDecision("PROMPT DEFERRED", {
                ability = abilityClone.name,
                actor = self.TokenLogName(casterToken),
                result = "prompt: the caster is a hero played on this machine",
            })
            return "prompt"
        end
        self:LogDecision("PROMPT SKIPPED", {
            ability = abilityClone.name,
            prompt = #attemptedHandlers > 0 and table.concat(attemptedHandlers, ", ")
                or string.format("%s:%s", invokerMonsterType, abilityClone.name),
            reason = #attemptedHandlers > 0 and "registered handlers returned no automatic choice"
                or "no registered AI prompt handler",
            result = "skipped: no Director to ask",
        })
        return "skip"
    end

    if #attemptedHandlers > 0 then
        self:LogDecision("PROMPT DEFERRED", {
            ability = abilityClone.name,
            prompt = table.concat(attemptedHandlers, ", "),
            reason = "registered handlers returned no automatic choice",
            result = "Director prompt",
        })
    else
        self:LogDecision("PROMPT DEFERRED", {
            ability = abilityClone.name,
            prompt = string.format("%s:%s", invokerMonsterType, abilityClone.name),
            reason = "no registered AI prompt handler",
            result = "Director prompt",
        })
    end

    return "prompt"
end

--AI actions yield while movement, casts, and prompts resolve. Drive them in a
--child coroutine so an error can be returned without killing the AI process.
local function RunYieldingFunction(fn)
    local thread = coroutine.create(fn)
    while coroutine.status(thread) ~= "dead" do
        local outermostSlice = ProfSliceBegin()
        local ok, delay = coroutine.resume(thread)
        if outermostSlice then
            ProfSliceEnd()
        end
        if not ok then
            local err = delay
            pcall(function()
                err = debug.traceback(thread, tostring(delay))
            end)
            return false, err
        end
        if coroutine.status(thread) ~= "dead" then
            coroutine.yield(type(delay) == "number" and delay or 0.1)
        end
    end
    return true
end

function MonsterAI:RunYieldingFunction(fn)
    return RunYieldingFunction(fn)
end

--Run several yielding actions side by side and return once all have finished,
--starting each one `stagger` seconds after the one before. A minion squad uses
--this to move together. An error in one action does not abandon the others,
--whose tokens may be mid-move. With onError(i, message), each action's error
--(with its traceback) is handed to it and RunConcurrently returns normally;
--without it, the first error is raised once all are done.
function MonsterAI:RunConcurrently(fns, stagger, onError)
    stagger = stagger or 0
    local threads, wakeAt = {}, {}
    local start = dmhub.Time()
    for i,fn in ipairs(fns) do
        threads[i] = coroutine.create(fn)
        wakeAt[i] = start + (i-1)*stagger
    end
    local firstError = nil
    while true do
        local now = dmhub.Time()
        local nextWake = nil
        for i,thread in ipairs(threads) do
            if coroutine.status(thread) ~= "dead" and now >= wakeAt[i] then
                local ok, delay = coroutine.resume(thread)
                if not ok then
                    local message = tostring(delay)
                    pcall(function()
                        message = debug.traceback(thread, tostring(delay))
                    end)
                    if onError ~= nil then
                        onError(i, message)
                    elseif firstError == nil then
                        firstError = message
                    end
                elseif coroutine.status(thread) ~= "dead" then
                    wakeAt[i] = now + (type(delay) == "number" and delay or 0.1)
                end
            end
            if coroutine.status(thread) ~= "dead" then
                nextWake = math.min(nextWake or wakeAt[i], wakeAt[i])
            end
        end
        if nextWake == nil then
            break
        end
        coroutine.yield(math.max(0.01, nextWake - dmhub.Time()))
    end
    if firstError ~= nil then
        error(firstError, 0)
    end
end

--The control is kept in Creature.lua (creature.BeginAIControl), not on the
--token's properties, where an engine aura rebuild would wipe it mid-action.
function MonsterAI:BeginTokenControl(token)
    local promptCallback = function(invokerToken, casterToken, abilityClone, symbols, options)
        return self:HandlePrompt(invokerToken, casterToken, abilityClone, symbols, options)
    end

    local previousCallback = creature.BeginAIControl(token.charid, promptCallback)

    return {
        charid = token.charid,
        promptCallback = promptCallback,
        previousCallback = previousCallback,
    }
end

function MonsterAI:EndTokenControl(token, controlInfo)
    --keyed by the charid recorded at Begin, so a token that became invalid
    --mid-action still releases its control.
    creature.EndAIControl(controlInfo.charid, controlInfo.promptCallback, controlInfo.previousCallback)
end

function MonsterAI:FindTriggerHandler(token, triggerInfo)
    local function MatchingHandler(handler)
        if handler ~= nil and self.MoveMatchesMonster(token, handler, true) then
            return handler
        end
    end

    if type(triggerInfo.abilityGuid) == "string" then
        local handler = MatchingHandler(self.triggerHandlersByGuid[triggerInfo.abilityGuid])
        if handler ~= nil then
            return handler
        end
    end

    --Trimmed: some stat blocks carry a stray space ("End Effect " on the Human
    --Blackguard, Bandit Chief, Dame Cornelia and War Dog Ground Commander),
    --which would miss the handler registered under the plain name.
    if type(triggerInfo.abilityName) == "string" then
        local abilityName = string.match(triggerInfo.abilityName, "^%s*(.-)%s*$")
        --own monster type first, then its "similar to" type.
        for _,monsterType in ipairs(MonsterAI.AIMonsterTypes(token.properties)) do
            local qualifiedName = string.format("%s:%s", monsterType, abilityName)
            local handler = MatchingHandler(self.triggerHandlersByMonsterAbility[qualifiedName])
            if handler ~= nil then
                return handler
            end
        end

        local handler = MatchingHandler(self.triggerHandlersByAbility[abilityName])
        if handler ~= nil then
            return handler
        end
    end

    local triggerText = triggerInfo:GetText()
    if type(triggerText) == "string" then
        triggerText = string.match(triggerText, "^%s*(.-)%s*$")
        for _,monsterType in ipairs(MonsterAI.AIMonsterTypes(token.properties)) do
            local qualifiedText = string.format("%s:%s", monsterType, triggerText)
            local handler = MatchingHandler(self.triggerHandlersByMonsterText[qualifiedText])
            if handler ~= nil then
                return handler
            end
        end

        return MatchingHandler(self.triggerHandlersByText[triggerText])
    end
end

--Triggers some AI coroutine is answering right now, "charid:triggerid" -> true.
--The turn thread and Hero AI's reaction responder can both reach the same card.
MonsterAI.triggersBeingAnswered = {}

--A creature has one triggered action a round. The rules enforce it by closing a
--card once its cost can no longer be paid, but a card raised by damage from an
--AI cast only casts after that cast ends, so the AI could accept several before
--any of them paid (five My Life For Yours heals in one round, 2026-12-04). The AI
--remembers the round it committed each creature's triggered action in and
--declines later cards that would spend it again. charid -> "<queue guid>:<round>".
MonsterAI.triggeredActionCommitted = {}

--- "<queue guid>:<round>" for the combat in progress, or nil out of combat.
--- @return string|nil
function MonsterAI.TriggeredActionRoundKey()
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then
        return nil
    end
    return string.format("%s:%s", tostring(q.guid), tostring(q.round))
end

--- An AI-run hero's trigger that no registered handler covers. Hero AI
--- replaces it to return a handler ({id=..., handler=function(ai, token,
--- triggerInfo)}), so an AI hero never leaves a card waiting.
--- @return table|nil
function MonsterAI:HeroTriggerFallback(token, triggerInfo)
    return nil
end

--Monster trigger fallback ---------------------------------------------------------
--A monster's optional triggered ability with no registered handler (a free strike
--when an enemy moves away, a grab, halving damage, an escape) was left to the
--Director, or dismissed with none. Monsters' triggers are written to help their
--side, so the AI now takes one whenever it costs no Malice; one that costs Malice
--is turned down, as the generic AI never spends Malice on its own. A registered
--handler still decides first, and the one-triggered-action-a-round rule still
--applies (HandleAvailableTriggerClaimed). Set false to leave them to the Director.
MonsterAI.monsterTriggerFallback = true

--- Malice a card would cost: its trigger cost, or what its ability spends through a
--- Replenish "expend" behavior.
--- @param token CharacterToken
--- @param triggerInfo table ActiveTrigger
--- @return number
local function TriggerMaliceCost(token, triggerInfo)
    local cost = tonumber(triggerInfo:try_get("heroicResourceCost", 0)) or 0
    local guid = triggerInfo:try_get("abilityGuid", false)
    local name = triggerInfo:try_get("abilityName", false)
    pcall(function()
        for _,entry in ipairs(token.properties:GetActiveModifiers() or {}) do
            local ability = entry.mod:try_get("triggeredAbility")
            if ability ~= nil and ((guid ~= false and ability:try_get("guid") == guid)
                or (guid == false and name ~= false and ability.name == name)) then
                for _,behavior in ipairs(ability:try_get("behaviors", {})) do
                    if behavior.typeName == "ActivatedAbilityReplenishBehavior"
                        and behavior:try_get("mode") == "expend"
                        and behavior:try_get("resourceid") == CharacterResource.maliceResourceId then
                        cost = cost + (tonumber(behavior:try_get("quantity", "0")) or 1)
                    end
                end
                break
            end
        end
    end)
    return cost
end

local g_monsterTriggerFallback = {
    id = "Monster AI Default",
    handler = function(ai, token, triggerInfo)
        local cost = TriggerMaliceCost(token, triggerInfo)
        if cost > 0 then
            ai:LogDecision("TRIGGER DECLINED", {
                category = "Triggered Action",
                ability = triggerInfo.abilityName,
                reason = string.format("costs %s Malice (the generic trigger policy spends none)", tostring(cost)),
            })
            return {dismiss = true}
        end
        return {activate = true}
    end,
}

--- The generic decision for an AI-run monster's trigger card no handler covers, or nil.
--- @param token CharacterToken
--- @param triggerInfo table ActiveTrigger
--- @return table|nil
function MonsterAI:MonsterTriggerFallback(token, triggerInfo)
    if MonsterAI.monsterTriggerFallback ~= true or not MonsterAI.UsesMonsterPromptFallback(token) then
        return nil
    end
    return g_monsterTriggerFallback
end

function MonsterAI:HandleAvailableTrigger(token, triggerInfo)
    if triggerInfo == nil or triggerInfo.triggered or triggerInfo.dismissed then
        return false
    end
    local answerKey = string.format("%s:%s", tostring(token.charid), tostring(triggerInfo.id))
    if MonsterAI.triggersBeingAnswered[answerKey] then
        return false
    end

    local registeredTrigger = self:FindTriggerHandler(token, triggerInfo)
    --Hostile cards are forced rules debts such as Bleeding damage and saves.
    --Human players get a red prompt, but an AI creature has no choice to make.
    local mandatoryTrigger = triggerInfo.hostile == true
    if registeredTrigger == nil and not mandatoryTrigger and MonsterAI.IsAIHero(token) then
        registeredTrigger = self:HeroTriggerFallback(token, triggerInfo)
    elseif registeredTrigger == nil and not mandatoryTrigger then
        registeredTrigger = self:MonsterTriggerFallback(token, triggerInfo)
    end
    if registeredTrigger == nil and not mandatoryTrigger then
        return false
    end

    MonsterAI.triggersBeingAnswered[answerKey] = true
    local ok, result = pcall(self.HandleAvailableTriggerClaimed, self, token, triggerInfo, registeredTrigger, mandatoryTrigger)
    MonsterAI.triggersBeingAnswered[answerKey] = nil
    if not ok then
        error(result)
    end
    return result
end

function MonsterAI:HandleAvailableTriggerClaimed(token, triggerInfo, registeredTrigger, mandatoryTrigger)

    local triggerHandlerId = mandatoryTrigger and "Mandatory Trigger" or registeredTrigger.id

    self.token = token
    self:SetLogContext(token)
    local triggerText = triggerInfo:GetText()
    local triggerLogKey = string.format("%s:%s", token.charid, tostring(triggerInfo.id))
    self:LogDecision("TRIGGER CONSIDERED", {
        category = "Triggered Action",
        move = triggerHandlerId,
        ability = triggerInfo.abilityName,
        trigger = triggerText,
    })
    local decision = mandatoryTrigger and {activate = true}
        or registeredTrigger.handler(self, token, triggerInfo)
    if decision == true then
        decision = {activate = true}
    end

    if type(decision) ~= "table" or (not decision.activate and not decision.dismiss) then
        if not self.deferredTriggerLog[triggerLogKey] then
            self.deferredTriggerLog[triggerLogKey] = true
            self:LogDecision("TRIGGER DEFERRED", {
                category = "Triggered Action",
                move = triggerHandlerId,
                ability = triggerInfo.abilityName,
                trigger = triggerText,
                reason = "handler returned no activate or dismiss decision",
                result = "Director decision",
            })
        end
        return false
    end
    self.deferredTriggerLog[triggerLogKey] = nil

    --free = false: the card spends the creature's triggered action (see
    --MonsterAI.triggeredActionCommitted). Hostile cards are forced, not chosen.
    local roundKey = MonsterAI.TriggeredActionRoundKey()
    if decision.activate and not mandatoryTrigger and roundKey ~= nil
        and triggerInfo:try_get("free", true) == false then
        if MonsterAI.triggeredActionCommitted[token.charid] == roundKey then
            self:LogDecision("TRIGGER DECLINED", {
                category = "Triggered Action",
                move = triggerHandlerId,
                ability = triggerInfo.abilityName,
                trigger = triggerText,
                reason = "triggered action already used this round",
            })
            decision = {dismiss = true}
        else
            MonsterAI.triggeredActionCommitted[token.charid] = roundKey
        end
    end

    self:LogDecision("TRIGGER DECIDED", {
        category = "Triggered Action",
        move = triggerHandlerId,
        ability = triggerInfo.abilityName,
        trigger = triggerText,
        targets = decision.expectedPrompt ~= nil
            and self.TargetsLogName(decision.expectedPrompt.targets) or nil,
        result = decision.dismiss and "dismiss" or "activate",
        mode = decision.mode,
    })

    if decision.expectedPrompt ~= nil then
        local expectedPrompt = table.shallow_copy(decision.expectedPrompt)
        expectedPrompt.casterid = expectedPrompt.casterid or token.charid
        self:SetTargetsForExpectedPrompt(expectedPrompt)
    end

    local startedAt = dmhub.Time()
    local ok, err = self:RunWithTokenControl(token, function()
        token:ModifyProperties{
            description = string.format("AI Trigger: %s", triggerHandlerId),
            undoable = false,
            execute = function()
                if decision.dismiss then
                    triggerInfo.dismissed = true
                elseif type(decision.mode) == "number" and decision.mode > 1 then
                    --ActiveTrigger stores alternate modes zero-based relative to the
                    --ability's mode list: true selects mode 1, 1 selects mode 2, etc.
                    triggerInfo.triggered = decision.mode - 1
                else
                    triggerInfo.triggered = true
                end
                --a power roll trigger that changes the strike's target names the
                --creature here, as the trigger panel's picker would.
                if not decision.dismiss and type(decision.retargetid) == "string" then
                    triggerInfo.retargetid = decision.retargetid
                end
                --a prompt offering several subjects (a merged group's front card)
                --names the one picked, as the card's subject picker would.
                if not decision.dismiss and type(decision.chosenTargetId) == "string" then
                    triggerInfo.chosenTargetId = decision.chosenTargetId
                end

                token.properties:DispatchAvailableTrigger(triggerInfo)
            end,
        }

        --An accepted trigger may wait for the cast that caused it to finish before
        --starting its own cast. Keep AI prompt control installed until the prompt is
        --gone and all casts have been idle for a short grace period.
        local deadline = dmhub.Time() + 45
        local idleSince = nil
        while token.valid and token.properties ~= nil and dmhub.Time() < deadline do
            local availableTriggers = token.properties:GetAvailableTriggers() or {}
            local triggerPending = availableTriggers[triggerInfo.id] ~= nil
            local castPending = ActivatedAbility.CountActiveCasts() > 0
            if not triggerPending and not castPending then
                idleSince = idleSince or dmhub.Time()
                if dmhub.Time() - idleSince >= 0.3 then
                    break
                end
            else
                idleSince = nil
            end

            coroutine.yield(0.1)
        end
    end)

    if not ok then
        self:LogDecision("TRIGGER ERROR", {
            category = "Triggered Action",
            move = triggerHandlerId,
            ability = triggerInfo.abilityName,
            trigger = triggerText,
            reason = "execution failed: " .. tostring(err),
        })
        error(err)
    end

    self:LogDecision("TRIGGER FINISHED", {
        category = "Triggered Action",
        move = triggerHandlerId,
        ability = triggerInfo.abilityName,
        trigger = triggerText,
        result = decision.dismiss and "dismissed" or "activated",
        duration = dmhub.Time() - startedAt,
    })
    return true
end

function MonsterAI:PlayTurn(initiativeid)
    dmhub.Coroutine(function()
        --Everything a turn does -- moving monsters, casting their abilities --
        --is the HOST acting, not the user playing, so run the whole turn with
        --host permissions. On a player host (Encounter of the Week) this is
        --what keeps player rules enforcement from binding the AI; the engine
        --parks the elevation whenever this coroutine yields, so the user still
        --sees player vision and player UI throughout.
        ElevateToHostPermissions()
        self:PlayTurnSafely(initiativeid)
        DropHostPermissions()
    end)
end

function MonsterAI:PlayTurnSafely(initiativeid)
    local turnPhase = ProfPhaseBegin("turn")
    local ok, err = RunYieldingFunction(function()
        self:PlayTurnCoroutine(initiativeid)
    end)
    ProfPhaseEnd(turnPhase, ok and "completed" or ("error: " .. tostring(err)))
    ProfRequestReport(string.format("turn %s, round %s", tostring(initiativeid),
        tostring(dmhub.initiativeQueue ~= nil and dmhub.initiativeQueue.round or "?")))
    if ok then
        return true
    end

    local queue = dmhub.initiativeQueue
    pcall(function()
        self:SetLogContext(nil, {
            turn = initiativeid,
            round = queue ~= nil and queue.round or nil,
        })
        self:LogDecision("TURN ERROR", {
            reason = tostring(err),
            result = "recovering and advancing initiative",
        })
    end)

    --A failed action can leave a cast finishing asynchronously. Give it a short
    --grace period before advancing, but never let it strand the initiative.
    local idle = false
    RunYieldingFunction(function()
        idle = self:WaitForAbilityIdle(5)
    end)
    if not idle then
        pcall(function()
            self:LogDecision("TURN RECOVERY", {
                reason = "ability casts did not become idle within 5 seconds",
                result = "advancing initiative anyway",
            })
        end)
    end

    queue = dmhub.initiativeQueue
    if queue ~= nil and not queue.hidden and queue:CurrentInitiativeId() == initiativeid then
        local advanceOk, advanceErr = pcall(function()
            GameHud.instance:NextInitiative(function()
                dmhub:UploadInitiativeQueue()
            end)
        end)
        if not advanceOk then
            pcall(function()
                self:LogDecision("TURN RECOVERY ERROR", {
                    reason = tostring(advanceErr),
                    result = "initiative could not be advanced",
                })
            end)
        end
    end

    return false, err
end

function MonsterAI:FindSquadActionToken()
    --A critical hit may belong to a different minion than the squad's first actor.
    for _,member in ipairs(self.squadMembers) do
        if self.TokenIsLiveCombatant(member.token) then
            for _,ability in ipairs(member.token.properties:GetActivatedAbilities()) do
                if MonsterAI.IsMinionSignatureAbility(ability) and ability:CanAfford(member.token) then
                    return member.token
                end
            end
        end
    end
end

--- True when a minion squad may use this ability as its signature: it is tagged
--- "Signature Ability" and costs a main action, as every Draw Steel signature does.
--- The cost check keeps out maneuvers mis-tagged as signatures, such as the Quick
--- Snack a pollywog's aura grants its allies, which minions used to cast at heroes
--- once their real signature had spent the main action.
--- @param ability ActivatedAbility
--- @return boolean
function MonsterAI.IsMinionSignatureAbility(ability)
    return ability.categorization == "Signature Ability"
        and ability:ActionResource() == CharacterResource.actionResourceId
end

--- How a creature's signature ability reaches: "melee" (Melee keyword only),
--- "ranged" (Ranged only), "both", or nil with no signature or neither
--- keyword. Generic choices (which free strike, whether to close in after a
--- ranged attack) follow it, since the signature is how the monster fights.
--- @param token CharacterToken
--- @return "melee"|"ranged"|"both"|nil
function MonsterAI.SignatureReach(token)
    local props = token ~= nil and token.properties or nil
    if props == nil then
        return nil
    end
    local signature = nil
    for _,ability in ipairs(props:GetActivatedAbilities()) do
        if ability.categorization == "Signature Ability" then
            --a main-action signature over a maneuver mis-tagged as one.
            if MonsterAI.IsMinionSignatureAbility(ability) then
                signature = ability
                break
            end
            signature = signature or ability
        end
    end
    if signature == nil then
        return nil
    end
    local melee = signature:HasKeyword("Melee")
    local ranged = signature:HasKeyword("Ranged")
    if melee and ranged then
        return "both"
    elseif melee then
        return "melee"
    elseif ranged then
        return "ranged"
    end
    return nil
end

--The turn can move to another entry while the AI is mid-turn (a turn-grab
--ability, a host clicking the initiative bar). Once it has, the AI must stop:
--acting on would overlap the new creature's turn, and NextInitiative would
--end that creature's turn rather than this one (6TTFJWFP).
local g_abortTurnTaken = "the turn moved to another initiative entry"

local function TurnStillCurrent(initiativeid)
    local q = dmhub.initiativeQueue
    return q ~= nil and not q.hidden and q:CurrentInitiativeId() == initiativeid
end

--Once the fight is won or lost the turn stops where it is. Initiative is not
--advanced, so if the win is withdrawn (a death trigger) the turn plays again.
local g_abortOutcomeDecided = "the encounter's outcome is decided"

--- True once the live encounter's outcome is decided (LiveEncounter:OutcomeDecided):
--- awarded, or a victory announced and about to be. The AI then starts no turn,
--- move or villain action.
--- @return boolean
function MonsterAI.EncounterOutcomeDecided()
    local decided = false
    pcall(function()
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            return
        end
        local live = q:try_get("liveEncounter")
        if type(live) == "table" then
            decided = live:OutcomeDecided()
        end
    end)
    return decided
end

--Stops the turn (sets _tmp_abortTurn) once the encounter's outcome is decided.
---@return boolean
function MonsterAI:StopForOutcome()
    if not MonsterAI.EncounterOutcomeDecided() then
        return false
    end
    if self:try_get("_tmp_abortTurn") == nil then
        self._tmp_abortTurn = g_abortOutcomeDecided
    end
    return true
end

--Checked just before a chosen move executes. Choosing yields for a while, and
--a hero who takes the turn meanwhile must stop the move, not watch it happen
--on their turn (9RF3TMVV). Sets _tmp_abortTurn, so the turn pauses after.
--A fight won meanwhile stops it too.
---@return boolean
function MonsterAI:TurnTakenBeforeMove()
    local initiativeid = self:try_get("_tmp_turnInitiativeId")
    if initiativeid == nil then
        return false
    end
    if TurnStillCurrent(initiativeid) and not self:StopForOutcome() then
        return false
    end
    if self:try_get("_tmp_abortTurn") == nil then
        self._tmp_abortTurn = g_abortTurnTaken
    end
    self:LogDecision("MOVE ABORTED", {
        reason = self._tmp_abortTurn,
        result = "move not executed",
    })
    return true
end

--A monster that sat out a turn hidden is dull to play against, so every hidden monster
--the AI is about to play reveals itself first and then acts. Hidden This Turn still gives
--it the edge for the rest of the turn. Hiding again later in the turn works as usual.
--- @param tokens CharacterToken[]
function MonsterAI:RevealHiddenActors(tokens)
    local revealed = {}
    for _, token in ipairs(tokens) do
        if self.TokenIsLiveCombatant(token) and not token.playerControlled and not MonsterAI.IsAIHero(token)
            and token.properties:HasNamedCondition("Hidden") then
            token:ModifyProperties{
                description = "Reveal at start of turn",
                execute = function()
                    token.properties:LoseHidden()
                end,
            }
            revealed[#revealed+1] = {token = token}
        end
    end

    if #revealed > 0 then
        self:LogDecision("REVEAL HIDDEN", {
            targets = self.TargetsLogName(revealed),
        })
        --give players a beat to see who appeared before anyone moves, and let an
        --ambush banner (shown 0.4s after a reveal from hiding) play out.
        MonsterAI.Sleep(0.6)
        local bannerWait = DramaticBanner.TimeUntilDone()
        if bannerWait > 0 then
            MonsterAI.Sleep(bannerWait + 0.2)
        end
    end
end

function MonsterAI:PlayTurnCoroutine(initiativeid)
    local queue = dmhub.initiativeQueue
	self._tmp_abortTurn = nil
    self._tmp_turnInitiativeId = initiativeid
    self._tmp_rangedStrikers = {}

    self.log.analysis = self:Analysis()

    if queue ~= nil and (not queue.hidden) and initiativeid == queue:CurrentInitiativeId() then

        local tokens = InitiativeQueue.GetTokensForInitiativeId(initiativeid)
        tokens = OrderMountedRidersFirst(tokens or {})
        local turnTargets = {}
        for _,turnToken in ipairs(tokens) do
            turnTargets[#turnTargets+1] = {token = turnToken}
        end
        self:SetLogContext(nil, {
            turn = initiativeid,
            round = queue.round,
        })
        self:LogDecision("TURN START", {
            targets = self.TargetsLogName(turnTargets),
            tokenCount = #tokens,
        })

        self:RevealHiddenActors(tokens)

        --an AI hero's turn (Hero AI) has no Malice to spend.
        if queue:IsEntryPlayer(initiativeid) ~= true then
            self:HandleMaliceAbilityStartOfTurn(initiativeid, tokens, queue)
        end
        self:SetLogContext(nil, {
            turn = initiativeid,
            round = queue.round,
        })

        local processedSquads = {}
        for i=1,#tokens do
            --stopped already: the start-of-turn Malice preview was abandoned.
            if self:try_get("_tmp_abortTurn") ~= nil then
                break
            end
            if not TurnStillCurrent(initiativeid) then
                self._tmp_abortTurn = g_abortTurnTaken
                break
            end
            if self:StopForOutcome() then
                break
            end
            local token = tokens[i]
            local alreadyProcessed = false
            local squadMembers = {}
            local squadid = nil
            self.squadCaptain = false
            self.squadMembers = squadMembers
            self.activeTactics = {}
            if self.TokenIsLiveCombatant(token) and token.properties.minion then
                squadid = token.properties:MinionSquad()
                local squadKey = squadid or token.charid
                if processedSquads[squadKey] then
                    self:SetLogContext(token, {
                        turn = initiativeid,
                        round = queue.round,
                    })
                    self:LogDecision("ACTOR SKIPPED", {
                        reason = "minion squad action was already processed",
                    })
                    alreadyProcessed = true
                else
                    --The coordinated action belongs to the squad, so remember it
                    --independently of whichever minion happens to start the work.
                    processedSquads[squadKey] = true
                    for j=1,#tokens do
                        local otherToken = tokens[j]
                        if self.TokenIsLiveCombatant(otherToken) and otherToken.properties.minion
                            and otherToken.properties:MinionSquad() == squadid then
                            squadMembers[#squadMembers+1] = {token = otherToken}
                        end
                    end
                end
            end

            if #squadMembers > 0 then
                for j=1,#tokens do
                    if self.TokenIsLiveCombatant(tokens[j]) and not tokens[j].properties.minion then
                        local minionSquad = tokens[j].properties:MinionSquad()
                        if minionSquad == squadid then
                            self.squadCaptain = tokens[j]
                            break
                        end
                    end
                end
            end

            if self.TokenIsLiveCombatant(token) and (not alreadyProcessed) then
                local controls = {}
                local actorPhase = ProfPhaseBegin(string.format("actor: %s%s", self.TokenLogName(token),
                    #squadMembers > 0 and string.format(" (squad of %d)", #squadMembers) or ""))
                local ok, actorErr = RunYieldingFunction(function()
                    self.token = token
                    self:SetLogContext(token, {
                        turn = initiativeid,
                        round = queue.round,
                    })
                    self:FocusCameraOnActor(token)
                    self.squad = squadMembers

                    if token.properties.minion then
                        self.squad = {}
                    else
                        self.squad = false
                    end

                    if #self.squadMembers > 0 then
                        for _,member in ipairs(self.squadMembers) do
                            if self.TokenIsLiveCombatant(member.token) then
                                controls[#controls+1] = {
                                    token = member.token,
                                    info = self:BeginTokenControl(member.token),
                                }
                            end
                        end
                    else
                        controls[#controls+1] = {
                            token = token,
                            info = self:BeginTokenControl(token),
                        }
                    end

                    self:SetupCombatants(token, queue)
                    self._tmp_synthesizedAbilitiesUsed = {}
                    self._tmp_synthesizedPlanningFailed = false
                    self._tmp_failedMoves = {}
                    self._tmp_shortMoveRetries = {}
                    self._tmp_failedChargePlans = {}
                    self._tmp_dashDecision = nil
					self._tmp_actorInterrupted = nil

                    local tacticNames = table.keys(self.activeTactics)
                    table.sort(tacticNames)
                    self:LogDecision("ACTOR START", {
                        abilities = self.AbilitiesLogName(self.abilities),
                        activeTactics = #tacticNames > 0 and table.concat(tacticNames, ", ") or "none",
                        allies = #self.allyTokens,
                        enemies = #self.enemyTokens,
                        minion = token.properties.minion,
                        squadMembers = #self.squadMembers,
                    })

                    --A creature an Encounter Script wants to retreat runs for a
                    --Retreat zone instead of fighting (ExecuteRetreat). A minion
                    --squad's members each run on their own; one of them shouts.
                    local retreated = false
                    local runners = {token}
                    if #self.squadMembers > 0 then
                        runners = {}
                        for _,member in ipairs(self.squadMembers) do
                            runners[#runners+1] = member.token
                        end
                    end
                    if MonsterAI.WantsToRetreat(runners[1]) then
                        for i,runner in ipairs(runners) do
                            if self.TokenIsLiveCombatant(runner) and self:try_get("_tmp_abortTurn") == nil then
                                self.token = runner
                                self:SetLogContext(runner, {
                                    turn = initiativeid,
                                    round = queue.round,
                                })
                                self:SetupCombatants(runner, queue)
                                if self:ExecuteRetreat(runner, i == 1) then
                                    retreated = true
                                end
                            end
                        end
                        self.token = token
                    end

                    for cycle=1,(retreated and 0 or 6) do
                        local actingToken = token
                        if #self.squadMembers > 0 then
                            actingToken = self:FindSquadActionToken()
                            if actingToken == nil then
                                self:LogDecision("MOVE SEARCH FINISHED", {
                                    reason = "no surviving squad member has an affordable Signature Ability",
                                    result = "no legal move",
                                })
                                break
                            end
                        end
                        local cyclePhase = ProfPhaseBegin(string.format("cycle %d", cycle))
                        self:SetLogContext(actingToken, {
                            turn = initiativeid,
                            round = queue.round,
                            cycle = cycle,
                        })
                        self:SetupCombatants(actingToken, queue)
                        self.paths = self:CalculateRemainingMovementPaths(actingToken)
                        self:LogDecision("MOVE CYCLE START", {
                            reachableLocations = #table.values(self.paths),
                        })

                        local result = self:FindAndExecuteMove()
                        --a move limited to safe squares (or to where a Dazed
                        --creature stands) is done with them.
                        self._tmp_oaSafeOnly = nil
                        self._tmp_inPlaceOnly = nil
                        ProfPhaseEnd(cyclePhase, tostring(result))
                        self:LogDecision("MOVE CYCLE FINISHED", {
                            result = result,
                        })
                        if self:try_get("_tmp_abortTurn") == nil and not TurnStillCurrent(initiativeid) then
                            self._tmp_abortTurn = g_abortTurnTaken
                        end
                        self:StopForOutcome()
                        if self:try_get("_tmp_abortTurn") ~= nil
                            or result == g_moveResultNone or result == g_moveResultUnsafe then
                            break
                        end
                    end
                end)
                ProfPhaseEnd(actorPhase, ok and "ok" or "error")

                for _,control in ipairs(controls) do
                    pcall(function()
                        self:EndTokenControl(control.token, control.info)
                    end)
                end
                self._tmp_expectedPromptTarget = nil

                pcall(function()
                    self:SetLogContext(token, {
                        turn = initiativeid,
                        round = queue.round,
                    })
                    if ok then
                        self:LogDecision("ACTOR FINISHED", {
                            result = self.TokenIsLiveCombatant(token)
                                and "completed" or "token became invalid",
                        })
                    else
                        self:LogDecision("ACTOR ERROR", {
                            reason = tostring(actorErr),
                            result = "remaining actions skipped; continuing turn",
                        })
                    end
                end)
            else
                if not alreadyProcessed then
                    self:SetLogContext(token, {
                        turn = initiativeid,
                        round = queue.round,
                    })
                    self:LogDecision("ACTOR SKIPPED", {
                        reason = not token.valid and "token is no longer valid"
                            or token.properties == nil and "token has no properties"
                            or "token is dead",
                    })
                end
            end

			if self:try_get("_tmp_abortTurn") ~= nil then
				break
			end
        end

        self:SetLogContext(nil, {
            turn = initiativeid,
            round = queue.round,
        })
		--A hero's critical hit on this turn (an opportunity attack that killed the
		--last monster) gives them a main action to take now. The grant lasts only
		--until this turn ends, so the turn waits for it (EQ8KSCYK).
		if self:try_get("_tmp_abortTurn") == nil and TurnStillCurrent(initiativeid)
			and MonsterAI.PendingHeroImmediateAction() ~= nil then
			local completed, reason = self:WaitForHeroCasts()
			if not completed then
				self._tmp_abortTurn = reason
			end
		end
		if self:try_get("_tmp_abortTurn") == nil and not TurnStillCurrent(initiativeid) then
			self._tmp_abortTurn = g_abortTurnTaken
		end
		if self:try_get("_tmp_abortTurn") ~= nil then
			self:LogDecision("TURN PAUSED", {
				reason = self._tmp_abortTurn,
				result = self._tmp_abortTurn == g_abortTurnTaken
					and "initiative left with the entry that took the turn"
					or "initiative left on the current monster",
			})
			return
		end
        --Any hostile prompt still open on the turn's creatures (Bleeding after an
        --action the AI did not cast itself) is paid before End Turn's saving throws.
        for _,turnToken in ipairs(tokens) do
            if self.TokenIsLiveCombatant(turnToken) then
                self:ResolveOwnHostileTriggers(turnToken)
            end
        end
        self:LogDecision("TURN FINISHED", {
            result = "advancing initiative",
        })
        GameHud.instance:NextInitiative(function()
            dmhub:UploadInitiativeQueue()
        end)
        
        coroutine.yield(0.5)
    else
        self:SetLogContext(nil, {turn = initiativeid})
        self:LogDecision("TURN ABORTED", {
            --the `or` arms only run once queue == nil was false.
            reason = queue == nil and "no initiative queue"
                or (queue --[[@as InitiativeQueue]]).hidden and "initiative queue is hidden"
                or "initiative entry is no longer current",
        })
    end
end

local function FindAbilityByName(abilities, name)
    for _,ability in ipairs(abilities) do
        if ability.name == name then
            return ability
        end
    end

    return nil
end 

--Score weights (see MonsterAI.ScoreWeights): a copy of a move's scoring info
--with its score multiplied by weight. A copy, because a score function may
--hand back a table it keeps.
local function WeightedScoringInfo(info, weight)
    local result = {}
    for key,value in pairs(info) do
        result[key] = value
    end
    result.unweightedScore = info.score
    result.scoreWeight = weight
    result.score = info.score*weight
    return result
end

--"" when the weight is 1, else " (weight 150%)", for the logs.
local function ScoreWeightLogSuffix(weight)
    if weight == 1 then
        return ""
    end
    return string.format(" (weight %d%%)", math.floor(weight*100 + 0.5))
end

local function FindMaliceAbilityByName(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == name and ability.categorization == "Malice" then
            return ability
        end
    end
end

function MonsterAI.TokenIsLiveCombatant(token)
    return token ~= nil and token.valid and token.properties ~= nil
        and not token.properties:IsDead()
end

--- True for a creature at 0 Stamina that is still on the map. Death triggers
--- set to "Fire after other abilities finish" (a War Dog's Loyalty Collar) keep
--- their creature there and prompt on it, which live-combatant checks skip.
--- A minion reads its squad's shared Stamina, so it often still looks alive
--- here; its prompts are answered by the AI's wait for minion deaths and its
--- between-turns trigger check instead.
--- This is also true for any body left on the map, so the AI answers only
--- recent prompts on these creatures (see IsRecentPrompt below).
--- @param token CharacterToken|nil
--- @return boolean
function MonsterAI.TokenIsDyingOnMap(token)
    if token == nil or not token.valid or token.despawned or token.properties == nil then
        return false
    end
    local props = token.properties
    if props.minion and props:try_get("minionDead", false) then
        return false
    end
    return props:IsDead() or props:CurrentHitpoints() <= 0
end

--- True for a prompt younger than the age at which ordinary prompts expire.
--- A body left on the map can keep an old prompt the Director chose not to
--- answer; the AI leaves those alone.
--- @param trigger ActiveTrigger
--- @return boolean
function MonsterAI.IsRecentPrompt(trigger)
    return trigger:SecondsUntilExpiry() > 0
end

function MonsterAI:RefreshCombatants(queue, referenceToken)
    self.enemyTokens = {}
    self.allyTokens = {}
    local token = referenceToken or self.token
    if not self.TokenIsLiveCombatant(token) then
        return
    end

    for _,other in ipairs(dmhub.allTokens) do
        local initiativeid = InitiativeQueue.GetInitiativeId(other)
        if self.TokenIsLiveCombatant(other) and initiativeid ~= nil
            and queue ~= nil and queue.entries[initiativeid] ~= nil then
            if dmhub.TokensAreFriendly(token, other) then
                self.allyTokens[#self.allyTokens+1] = other
            else
                self.enemyTokens[#self.enemyTokens+1] = other

                local hasAidAttack = false
                for _,effect in ipairs(other.properties:ActiveOngoingEffects()) do
                    if effect.ongoingEffectid == "e234f1f4-9953-43bd-894c-d96adbb63f84" then
                        hasAidAttack = true
                        break
                    end
                end
                other.properties._tmp_ai_aidAttack = hasAidAttack
            end
        end
    end
end

function MonsterAI:SetupCombatants(token, queue)
    self.token = token
    local prof = ProfBegin("GetActivatedAbilities")
    self.abilities = token.properties:GetActivatedAbilities()
    ProfEnd(prof)
    self.activeTactics = {}

    for id,tactic in pairs(self.tactics) do
        if self.MoveMatchesMonster(token, tactic) then
            self.activeTactics[id] = tactic
        end
    end

    self:RefreshCombatants(queue)
end

local function InitiativeEntryHasLiveToken(initiativeid)
    for _,token in ipairs(InitiativeQueue.GetTokensForInitiativeId(initiativeid) or {}) do
        if token.valid and token.properties ~= nil and not token.properties:IsDead() then
            return true
        end
    end
    return false
end

--- True when this entry takes several turns a round (a solo's Solo Turns) and the
--- turn that just ended was its own. Solos can't take turns consecutively, so the
--- AI must not pick it again until another creature has taken a turn.
--- Only within a round: a solo that took the last turn of one round may take
--- the first turn of the next.
--- @param queue InitiativeQueue
--- @param initiativeid string
--- @return boolean
function MonsterAI.TookPreviousTurn(queue, initiativeid)
    local entry = queue.entries[initiativeid]
    if entry == nil or (entry.turnsPerRound or 1) <= 1 or (entry.turnsTaken or 0) <= 0
        or entry.round ~= queue.round then
        return false
    end
    local ended = rawget(entry, "endTurnTimestamp")
    if type(ended) ~= "number" then
        return false
    end
    for otherid,other in pairs(queue.entries) do
        local otherEnded = rawget(other, "endTurnTimestamp")
        if otherid ~= initiativeid and type(otherEnded) == "number" and otherEnded > ended then
            return false
        end
    end
    return true
end

local function CountFutureVillainActionWindows(queue, endedInitiativeId, ownerInitiativeId)
    local result = 0
    for initiativeid,entry in pairs(queue.entries) do
        if initiativeid ~= endedInitiativeId and initiativeid ~= ownerInitiativeId
            and entry.round <= queue.round and InitiativeEntryHasLiveToken(initiativeid) then
            result = result + 1
        end
    end
    return result
end

function MonsterAI:RunWithTokenControl(token, fn)
    local controlInfo = self:BeginTokenControl(token)
    local ok, err = RunYieldingFunction(fn)
    local cleanupOk, cleanupErr = pcall(function()
        self:EndTokenControl(token, controlInfo)
    end)
    self._tmp_expectedPromptTarget = nil
    if not cleanupOk then
        if ok then
            return false, cleanupErr
        end
        return false, string.format("%s; token control cleanup failed: %s",
            tostring(err), tostring(cleanupErr))
    end
    return ok, err
end

function MonsterAI:WaitForAbilityIdle(timeout)
    local deadline = dmhub.Time() + (timeout or 45)
    local idleSince = nil
    --While a cast is held open by a hero's trigger prompt, tell the table
    --whose prompt it is. Scanned at most twice a second; cleared on exit.
    local lastPromptScan = -math.huge
    local waitingSet = false
    while dmhub.Time() < deadline do
        if ActivatedAbility.CountActiveCasts() <= 0 then
            idleSince = idleSince or dmhub.Time()
            if dmhub.Time() - idleSince >= 0.3 then
                if waitingSet then MonsterAI.ClearWaiting() end
                return true
            end
        else
            idleSince = nil
            if dmhub.Time() - lastPromptScan >= 0.5 then
                lastPromptScan = dmhub.Time()
                local notice, subject = FindPlayerTriggerPromptNotice()
                if notice ~= nil then
                    MonsterAI.SetWaiting("cast", notice, subject)
                    waitingSet = true
                elseif waitingSet then
                    MonsterAI.ClearWaiting()
                    waitingSet = false
                end
            end
        end
        coroutine.yield(0.1)
    end
    if waitingSet then MonsterAI.ClearWaiting() end
    return false
end

--A hero's cast still running on this client (its coroutineStorage record), or
--nil. A trigger chained off a hero's reaction (Metakinetic Mastery's Knockback
--after Inertial Shield) runs as the hero's own cast with no reaction marker, so
--WaitForActivityReactions cannot see it (C7YTDXC6). Only player heroes count:
--an outer AI cast held open by nested casts must not stall the AI.
--excludeCo skips one cast coroutine: the hero cast the AI is answering a prompt
--inside, which cannot finish until the AI returns (SGR7XHNR).
--- @param excludeCo? thread
function MonsterAI.LiveHeroCast(excludeCo)
    for co,info in pairs(ActivatedAbility.coroutineStorage) do
        local caster = info.casterToken
        if co ~= excludeCo and coroutine.status(co) ~= "dead" and caster ~= nil and caster.valid
            and MonsterAI.IsHumanPlayed(caster) and not creature.IsTokenAIControlled(caster.charid) then
            return info
        end
    end
    return nil
end

--A hero (not AI run) holding an immediate action grant -- a critical hit off
--turn lets them take a main action now (creature:GrantImmediateAction in
--MCDMActivatedAbility.lua). Shaped like LiveHeroCast's info, or nil. Synced
--through the token, so it also covers heroes played on other clients.
function MonsterAI.PendingHeroImmediateAction()
    for _,token in ipairs(dmhub.allTokens) do
        if MonsterAI.IsHumanPlayed(token) and token.valid and token.properties ~= nil
            and not creature.IsTokenAIControlled(token.charid) then
            local grants = token.properties:GetImmediateActionGrants(true)
            if #grants > 0 then
                local source = grants[1].source
                if source == nil or source == "" then
                    source = "extra action"
                end
                return {
                    casterToken = token,
                    ability = {name = source},
                    --the banner: why the monsters have stopped.
                    waitText = string.format("%s Waiting for %s to take a main action", source, token.name or "a hero"),
                }
            end
        end
    end
    return nil
end

--- A trigger's cast (Collision, a reaction) by any creature, AI-run or not,
--- that started at or after `since` and is still running here, or nil. Every
--- collision a slide causes is its own cast, and they resolve one after another
--- behind their roll cards, after the cast that slid them reports finished.
--- LiveHeroCast skips AI-run casters, so with AI-played heroes (or a collision
--- on a monster) nothing held the AI back: Toxic Winds' last collisions
--- resolved while the Stinker was already walking (2026-12-05). A cast that
--- started before `since` (an outer cast holding this one open) is never counted.
--- @param since number dmhub.Time() when the AI's cast began
--- @param excludeCo? thread
--- @return table|nil
function MonsterAI.LiveTriggeredCast(since, excludeCo)
    for co,info in pairs(ActivatedAbility.coroutineStorage) do
        if co ~= excludeCo and coroutine.status(co) ~= "dead" and (info.startTime or 0) >= since
            and info.ability ~= nil and info.ability.typeName == "TriggeredAbility"
            and info.casterToken ~= nil and info.casterToken.valid then
            return info
        end
    end
    return nil
end

--- True while a cast that began before `since` is still running here, such as
--- a hero's cast whose prompt the AI is answering (To the Death!'s free strike).
--- A trigger deferred until casts finish waits for that cast too, so it cannot
--- go off before the AI's answer returns; waiting for it would only stall.
--- Casts parked on AWAITING_TRIGGERS_ACTIVITY don't hold triggers back, so they
--- don't count.
--- @param since number dmhub.Time() when the AI's cast began
--- @return boolean
function MonsterAI.OuterCastRunning(since)
    for co,info in pairs(ActivatedAbility.coroutineStorage) do
        if coroutine.status(co) ~= "dead" and (info.startTime or 0) < since
            and info.activity ~= ActivatedAbility.AWAITING_TRIGGERS_ACTIVITY then
            return true
        end
    end
    return false
end

--After an AI cast, wait while a hero's cast it set off is still running here,
--so the next monster does not act, and roll dice, under the hero's target
--prompt or roll. A player can take their time, so the limit is generous, as
--for end-of-turn casts. Returns false, reason when the AI is stopped meanwhile.
--excludeCo: a cast coroutine not to wait for (see LiveHeroCast).
--since: when the AI's cast began; trigger casts started since then (by anyone,
--see LiveTriggeredCast) are waited for too.
--- @param timeout? number
--- @param excludeCo? thread
--- @param since? number
function MonsterAI:WaitForHeroCasts(timeout, excludeCo, since)
    local function Pending()
        return MonsterAI.LiveHeroCast(excludeCo) or MonsterAI.PendingHeroImmediateAction()
            or (since ~= nil and MonsterAI.LiveTriggeredCast(since, excludeCo) or nil)
    end
    if Pending() == nil then
        return true
    end

    local startedAt = dmhub.Time()
    local deadline = startedAt + (timeout or 600)
    self:LogDecision("HERO CAST WAIT START", {
        result = "waiting for a hero's cast to finish before acting again",
    })

    local idleSince = nil
    local isAIRunning = rawget(MonsterAI, "IsAIRunning")
    local cancelWhenAIStops = MonsterAI.active and isAIRunning ~= nil
        and isAIRunning()
    while true do
        if mod.unloaded or (cancelWhenAIStops and not MonsterAI.active) then
            MonsterAI.ClearWaiting()
            return false, mod.unloaded and "Monster AI module unloaded"
                or "Monster AI stop requested"
        end

        local info = Pending()
        if info == nil then
            idleSince = idleSince or dmhub.Time()
            if dmhub.Time() - idleSince >= 0.3 then
                break
            end
        else
            idleSince = nil
            if dmhub.Time() >= deadline then
                self:LogDecision("HERO CAST WAIT TIMEOUT", {
                    ability = info.ability ~= nil and info.ability.name or nil,
                    result = "continuing the turn with the hero's cast still open",
                    duration = dmhub.Time() - startedAt,
                })
                break
            end
            local caster = info.casterToken
            MonsterAI.SetWaiting("cast", info.waitText or string.format("Waiting for %s's %s",
                caster.name or "a hero", info.ability ~= nil and info.ability.name or "ability"),
                {charid = caster.charid})
        end
        coroutine.yield(0.1)
    end

    MonsterAI.ClearWaiting()
    self:LogDecision("HERO CAST WAIT FINISHED", {
        duration = dmhub.Time() - startedAt,
    })
    return true
end

local g_aiMinionDeathPendingTimeout = 125

--charid -> the confirmation time it was marked for: minions whose death the AI
--chose that are still on the map long after, with no prompt or cast left that
--could remove them (SK2TESPC: Prevent Death from a summoner who had died). The
--minion-death waits stop counting them, so one cannot hold a turn forever. A
--new confirmation (a different time) clears the mark.
local g_stuckMinionDeaths = {}
local STUCK_MINION_DEATH_SECONDS = 20

--- @param token CharacterToken|nil
--- @return boolean
function MonsterAI.IsMinionDeathStuck(token)
    if token == nil or token.properties == nil then
        return false
    end
    local marked = g_stuckMinionDeaths[token.charid]
    return marked ~= nil and marked == token.properties:try_get("_tmp_minionDeathPending")
end

local function AIMinionDeathPending(creatureProps)
    local confirmedAt = creatureProps:try_get("_tmp_minionDeathPending")
    return confirmedAt ~= nil and dmhub.Time() - confirmedAt < g_aiMinionDeathPendingTimeout
end

--True when nothing could still be resolving a minion's death: no cast running
--(other than this coroutine) and no player prompt open anywhere (a hero's
--Pixie Dust offer to save the minion is a prompt on the summoner).
local function NothingCouldRemoveMinions()
    local running = coroutine.running()
    for co, _ in pairs(ActivatedAbility.coroutineStorage) do
        if co ~= running then
            return false
        end
    end
    for _, tok in ipairs(dmhub.allTokens) do
        if tok.valid and MonsterAI.IsHumanPlayed(tok) and tok.properties ~= nil then
            for _, t in pairs(tok.properties:GetAvailableTriggers(true) or {}) do
                if not t.hostile then
                    return false
                end
            end
        end
    end
    return true
end

--Mark minions whose AI-confirmed death has been stuck for
--STUCK_MINION_DEATH_SECONDS (see g_stuckMinionDeaths). Called from the
--minion-death wait; logs each one.
function MonsterAI:MarkStuckMinionDeaths()
    local now = dmhub.Time()
    local quiet = nil
    for _, token in ipairs(dmhub.GetTokens{haveProperties = true}) do
        local props = token.properties
        if token.valid and props ~= nil and props.minion and not props.minionDead
            and not MonsterAI.IsMinionDeathStuck(token) then
            local confirmedAt = props:try_get("_tmp_minionDeathPending")
            if confirmedAt ~= nil and now - confirmedAt >= STUCK_MINION_DEATH_SECONDS
                and props:GetAvailableTriggers(true) == nil
                and not ActivatedAbility.HasDeferredCastFor(token) then
                if quiet == nil then
                    quiet = NothingCouldRemoveMinions()
                end
                if not quiet then
                    return
                end
                g_stuckMinionDeaths[token.charid] = confirmedAt
                self:LogDecision("MINION DEATH STUCK", {
                    targets = self.TargetsLogName({{token = token}}),
                    duration = now - confirmedAt,
                    result = "death chosen but the minion was never removed; no longer waited on",
                })
                dmhub.Error(string.format("MonsterAI: minion %s still on the map %.0fs after its death was chosen; the turn goes on without it",
                    tostring(token.charid), now - confirmedAt))
            end
        end
    end
end

local function GetMinionLastAttacker(creatureProps)
    local attacker = creatureProps:try_get("_tmp_lastattacker")
    if type(attacker) == "function" then
        attacker = attacker("self")
    end
    return attacker
end

local function IsAIControlledAttacker(attacker)
    if attacker == nil then
        return false
    end

    local aiControlled = false
    pcall(function()
        aiControlled = attacker:IsAIControlled() == true
            or MonsterAI.IsAIHero(dmhub.LookupToken(attacker))
    end)
    return aiControlled
end

--- Display name of the player who must choose the minion deaths the AI is
--- waiting on (whoever controls the hero whose attack owes them), so the banner
--- everyone sees can say who the table is waiting for. nil when no owed death
--- has a person-controlled attacker (the AI chooses those itself) or the name
--- is unknown.
--- @return string|nil
function MonsterAI:MinionDeathChooserName()
    for _,token in ipairs(dmhub.GetTokens{haveProperties = true}) do
        local props = token.properties
        if token.valid and props ~= nil and props.minion and not props.minionDead
            and props:has_key("_tmp_minionSquad") and props:try_get("_tmp_minionDeathPending") == nil
            and TokenHud.MinionDeathOwed(token) then
            local attacker = GetMinionLastAttacker(props)
            if attacker ~= nil and not IsAIControlledAttacker(attacker) then
                local attackerToken = dmhub.LookupToken(attacker)
                if attackerToken ~= nil and attackerToken.valid then
                    local userid = TokenPromptControllerId(attackerToken) or dmhub.userid
                    local name = nil
                    pcall(function() name = dmhub.GetDisplayName(userid) end)
                    if type(name) == "string" and name ~= "" then
                        return name
                    end
                end
            end
        end
    end
    return nil
end

--- True when the AI should choose the deaths a squad owes when nothing records
--- who damaged it (the engine wipes _tmp_lastattacker whenever it rebuilds the
--- aura index). Off here: such a choice is left to the Director's skulls.
--- Hero AI turns it on while every hero on the map is AI-played.
--- @return boolean
function MonsterAI.ChoosesUnattributedMinionDeaths()
    return false
end

--- Which row of a choice table (a table whose rows are options, such as the
--- Conduit's Pray / Do Not Pray) an AI-played creature picks before rolling.
--- Asked by the table roll dialog (Timeline/EmbeddedRollDialog.lua). nil keeps
--- the first row. Hero AI overrides it.
--- @param creatureProps creature|nil the creature rolling
--- @param rollTable RollTable the choice table
--- @return integer|nil
function MonsterAI.ChooseTableRow(creatureProps, rollTable)
    return nil
end

local function ConfirmAIMinionDeath(token, attacker)
    if TokenLeftMap(token)
        or not token.properties.minion or token.properties.minionDead
        or AIMinionDeathPending(token.properties) then
        return false
    end

    token.properties._tmp_minionDeathPending = dmhub.Time()

    attacker = attacker or GetMinionLastAttacker(token.properties)
    if attacker ~= nil then
        --An overflow death can legally choose a squad member that was not the
        --direct damage target. Carry the killing attacker onto that minion so
        --kill triggers and the corpse attribution match the actual cast.
        token.properties._tmp_lastattacker = attacker
    end
    if attacker ~= nil then
        attacker:TriggerEvent("kill", {
            victim = token.properties,
            hasattacker = true,
            attacker = attacker,
        })
    end

    token.properties:TriggerEvent("creaturedeath", {
        hasattacker = attacker ~= nil,
        attacker = attacker,
    })
    token.properties:MinionDeath()
    return true
end

--Minion damage reduces the squad's shared Stamina pool, but the attacker must
--still choose the individual minions that die. Normally the Director does that
--by clicking the skulls created in DrawSteelTokenHud. AI casts have no ability
--prompt for that choice, so mirror the skull's eligibility and confirmation
--rules here while the attacking creatures are still under AI control.
function MonsterAI:ResolvePendingMinionDeaths(timeout)
    local deadline = dmhub.Time() + (timeout or 5)

    while true do
        local squads = {}
        for _,token in ipairs(dmhub.GetTokens{haveProperties = true}) do
            if token.valid and token.properties ~= nil and token.properties.minion
                and not token.properties.minionDead
                and token.properties:has_key("_tmp_minionSquad") then
                local squad = token.properties._tmp_minionSquad
                local entry = squads[squad]
                if entry == nil then
                    entry = {
                        squad = squad,
                        tokens = {},
                        attacker = nil,
                        attackerToken = nil,
                        --some member records an attacker (AI-run or not)
                        attributed = false,
                    }
                    squads[squad] = entry
                end

                entry.tokens[#entry.tokens+1] = token
                local attacker = GetMinionLastAttacker(token.properties)
                if attacker ~= nil then
                    entry.attributed = true
                end
                if IsAIControlledAttacker(attacker) then
                    entry.attacker = attacker
                    entry.attackerToken = dmhub.LookupToken(attacker)
                end
            end
        end

        local choices = {}
        local waiting = false
        for _,entry in pairs(squads) do
            local squad = entry.squad
            local healthSingle = squad.health_single or 0
            local damageTaken = squad.damage_taken or 0
            local deathsOwed = 0
            if healthSingle > 0 then
                deathsOwed = math.min(#entry.tokens, math.floor(damageTaken / healthSingle))
            end

            local chooses = entry.attacker ~= nil
                or (not entry.attributed and MonsterAI.ChoosesUnattributedMinionDeaths())
            if chooses and deathsOwed > 0 then
                local pendingDeaths = 0
                for _,token in ipairs(entry.tokens) do
                    if AIMinionDeathPending(token.properties) or MonsterAI.IsMinionDeathStuck(token) then
                        pendingDeaths = pendingDeaths + 1
                    end
                end

                local deathsToChoose = deathsOwed - pendingDeaths
                if deathsToChoose > 0 then
                    if squad.damage_time_pending then
                        waiting = true
                    else
                        local candidates = {}
                        local numRecentlyDamaged = squad.num_recently_damaged or 0
                        local deathOverflows = damageTaken >= (numRecentlyDamaged + 1) * healthSingle

                        for _,token in ipairs(entry.tokens) do
                            local props = token.properties
                            local isDirectTarget = props.minionDamageTime == squad.damage_time
                            local gated = (props:CalculateNamedCustomAttribute("Gated Minion Deaths") or 0) > 0
                            local triggers = props:GetAvailableTriggers(true)
                            if not AIMinionDeathPending(props) and not MonsterAI.IsMinionDeathStuck(token) and not gated
                                and (isDirectTarget or deathOverflows) and triggers == nil then
                                local distance = 999999
                                if entry.attackerToken ~= nil and entry.attackerToken.valid then
                                    distance = entry.attackerToken:Distance(token)
                                end
                                candidates[#candidates+1] = {
                                    token = token,
                                    direct = isDirectTarget,
                                    distance = distance,
                                }
                            end
                        end

                        table.sort(candidates, function(a, b)
                            if a.direct ~= b.direct then
                                return a.direct
                            end
                            if a.distance ~= b.distance then
                                return a.distance < b.distance
                            end
                            return a.token.charid < b.token.charid
                        end)

                        for i=1,math.min(deathsToChoose, #candidates) do
                            choices[#choices+1] = {
                                token = candidates[i].token,
                                attacker = entry.attacker,
                            }
                        end

                        if #candidates < deathsToChoose then
                            waiting = true
                        end
                    end
                end
            end
        end

        if #choices > 0 then
            for _,choice in ipairs(choices) do
                if ConfirmAIMinionDeath(choice.token, choice.attacker) then
                    self:LogDecision("MINION DEATH SELECTED", {
                        targets = self.TargetsLogName({{token = choice.token}}),
                        reason = "squad damage requires a minion death",
                    })
                end
            end
            self.Sleep(0.1)
        elseif waiting and dmhub.Time() < deadline then
            coroutine.yield(0.1)
        else
            return
        end
    end
end

local function GroupIsListed(group, groupNamesOrIds)
    if group == nil then
        return false
    end
    for _,groupNameOrId in ipairs(groupNamesOrIds) do
        if group.name == groupNameOrId or group.id == groupNameOrId then
            return true
        end
    end
    return false
end

function MonsterAI.MaliceAbilityMatchesMonster(token, maliceAbility, includeDisabled)
    if TokenLeftMap(token) then
        return false
    end

    local monsterType = token.properties:try_get("monster_type", "")
    if not includeDisabled and maliceAbility.disabledForMonsters ~= nil
        and maliceAbility.disabledForMonsters[monsterType] then
        return false
    end

    if maliceAbility.monsterGroups ~= nil then
        --its own group, or the group of the monster it is "similar to".
        return GroupIsListed(token.properties:MonsterGroup(), maliceAbility.monsterGroups)
            or GroupIsListed(MonsterAI.SimilarMonsterGroup(token.properties), maliceAbility.monsterGroups)
    end

    return MonsterAI.MoveMatchesMonster(token, maliceAbility, includeDisabled)
end

function MonsterAI:HandleMaliceAbilityStartOfTurn(initiativeid, actingTokens, queue)
    local phase = ProfPhaseBegin("malice window")
    local result = self:HandleMaliceAbilityStartOfTurnInternal(initiativeid, actingTokens, queue)
    ProfPhaseEnd(phase)
    return result
end

function MonsterAI:HandleMaliceAbilityStartOfTurnInternal(initiativeid, actingTokens, queue)
    local usedAbilities = MaliceAbilityHistory(queue)
    if queue == nil or queue.hidden or initiativeid ~= queue:CurrentInitiativeId() then
        return false
    end

    self:SetLogContext(nil, {
        turn = initiativeid,
        round = queue.round,
    })
    self:LogDecision("MALICE WINDOW START", {
        malice = CharacterResource.GetMalice(),
        registrations = #table.values(self.maliceAbilities),
    })

    local bestCandidate = nil
    for _,registration in pairs(self.maliceAbilities) do
        local groupTokens = {}
        local eligibleCasters = {}
        for _,token in ipairs(actingTokens) do
            if token.valid and token.properties ~= nil and not token.properties:IsDead()
                and self.MaliceAbilityMatchesMonster(token, registration, true) then
                groupTokens[#groupTokens+1] = token
                if self.MaliceAbilityMatchesMonster(token, registration) then
                    eligibleCasters[#eligibleCasters+1] = token
                end
            end
        end

        if #groupTokens > 0 and #eligibleCasters == 0 then
            self:LogDecision("MALICE REJECTED", {
                category = self.MoveCategoryLogName(registration),
                move = registration.id,
                ability = registration.abilities ~= nil and registration.abilities[1] or nil,
                reason = "registration is disabled for every matching acting monster",
            })
        elseif #eligibleCasters > 0 and registration.abilities ~= nil and registration.abilities[1] ~= nil then
            local caster = nil
            ---@type ActivatedAbility
            local ability = nil
            local unavailableReasons = {}
            local unavailableByToken = {}
            local function RecordUnavailable(token, reason)
                if not unavailableByToken[token.charid] then
                    unavailableByToken[token.charid] = true
                    unavailableReasons[#unavailableReasons+1] = string.format("%s %s",
                        self.TokenLogName(token), reason)
                end
            end
            for pass=1,2 do
                for _,token in ipairs(eligibleCasters) do
                    if pass == 2 or not token.properties.minion then
                        local candidateAbility = FindMaliceAbilityByName(token, registration.abilities[1])
                        --the band shares its Malice: a monster weighted 0% for
                        --this one never spends it, but another member may.
                        if MonsterAI.ScoreWeight(token.properties, registration.id) <= 0 then
                            RecordUnavailable(token, "has a 0% score weight for it")
                        elseif candidateAbility == nil then
                            RecordUnavailable(token, "lacks " .. registration.abilities[1])
                        elseif not candidateAbility:CanAfford(token) then
                            RecordUnavailable(token, AIAbilityUnavailableReason(token, candidateAbility))
                        else
                            local filterFailure = candidateAbility:AbilityFilterFailureMessage(token.properties)
                            if filterFailure ~= nil then
                                RecordUnavailable(token, "blocked: " .. tostring(filterFailure))
                            else
                                caster = token
                                ability = candidateAbility
                                break
                            end
                        end
                    end
                end
                if caster ~= nil then
                    break
                end
            end

            if caster ~= nil then
                self:SetLogContext(caster, {
                    turn = initiativeid,
                    round = queue.round,
                })
                self:SetupCombatants(caster, queue)
                local context = {
                    actingTokens = actingTokens,
                    allyTokens = self.allyTokens,
                    enemyTokens = self.enemyTokens,
                    groupTokens = groupTokens,
                    initiativeId = initiativeid,
                    initiativeQueue = queue,
                    malice = CharacterResource.GetMalice(),
                    round = queue.round,
                }

                local scoreProf = ProfBegin("malice score: " .. tostring(registration.id))
                local ok, scoringInfo, scoringReason = pcall(
                    registration.score, registration, self, caster, ability, context)
                ProfEnd(scoreProf)
                if not ok then
                    self:LogDecision("MALICE ERROR", {
                        category = self.MoveCategoryLogName(registration),
                        move = registration.id,
                        ability = ability.name,
                        reason = "scoring failed: " .. tostring(scoringInfo),
                    })
                    self:LogMove(caster.properties.monster_type, registration.id, "Scoring failed: " .. tostring(scoringInfo))
                else
                    if type(scoringInfo) == "number" then
                        scoringInfo = {score = scoringInfo}
                    end

                    if type(scoringInfo) == "table" and type(scoringInfo.score) == "number" then
                        --the caster's score weight applies after the 0-1 clamp, so
                        --a favored ability can clear the threshold more often.
                        local weight = MonsterAI.ScoreWeight(caster.properties, registration.id)
                        local score = math.max(0, math.min(1, scoringInfo.score))*weight
                        if weight ~= 1 then
                            scoringInfo = WeightedScoringInfo(scoringInfo, weight)
                            scoringInfo.score = score
                        end
                        local minimumScore = tonumber(registration.minimumScore) or self.maliceAbilityMinimumScore
                        local repeatPenalty = usedAbilities[MaliceAbilityHistoryKey(ability)]
                            and self.maliceAbilityRepeatPenalty or 0
                        local selectionScore = score - repeatPenalty
                        self:LogMove(caster.properties.monster_type, registration.id,
                            string.format("Score %.2f%s; threshold %.2f; repeat penalty %.2f; selection %.2f",
                                score, ScoreWeightLogSuffix(weight), minimumScore, repeatPenalty, selectionScore))
                        self:LogDecision("MALICE CANDIDATE", {
                            category = self.MoveCategoryLogName(registration),
                            move = registration.id,
                            ability = ability.name,
                            action = self.AbilityActionLogName(ability),
                            score = score,
                            weight = weight ~= 1 and weight or nil,
                            repeatPenalty = repeatPenalty,
                            selectionScore = selectionScore,
                            threshold = minimumScore,
                            plan = self.ScoringPlanLogName(scoringInfo),
                            result = score >= minimumScore and "eligible" or "below threshold",
                        })

                        -- Keep the quality threshold on the original score so repetition
                        -- remains an option when there is no worthwhile alternative.
                        if score >= minimumScore and (bestCandidate == nil or selectionScore > bestCandidate.score
                            or (selectionScore == bestCandidate.score and registration.id < bestCandidate.registration.id)) then
                            bestCandidate = {
                                ability = ability,
                                caster = caster,
                                context = context,
                                registration = registration,
                                score = selectionScore,
                                scoringInfo = scoringInfo,
                            }
                        end
                    else
                        self:LogMove(caster.properties.monster_type, registration.id,
                            "Could not use at the start of this turn", {onlyIfEmpty = true})
                        self:LogDecision("MALICE REJECTED", {
                            category = self.MoveCategoryLogName(registration),
                            move = registration.id,
                            ability = ability.name,
                            reason = scoringReason or "score callback returned no legal plan",
                        })
                    end
                end
            else
                self:LogDecision("MALICE REJECTED", {
                    category = self.MoveCategoryLogName(registration),
                    move = registration.id,
                    ability = registration.abilities[1],
                    reason = #unavailableReasons > 0
                        and table.concat(unavailableReasons, "; ")
                        or "no eligible caster has a legal, affordable ability",
                })
            end
        end
    end

    if bestCandidate == nil then
        self:SetLogContext(nil, {
            turn = initiativeid,
            round = queue.round,
        })
        self:LogDecision("MALICE WINDOW FINISHED", {
            result = "no Malice ability selected",
        })
        return false
    end

    local registration = bestCandidate.registration
    local caster = bestCandidate.caster
    self:SetLogContext(caster, {
        turn = initiativeid,
        round = queue.round,
        category = self.MoveCategoryLogName(registration),
        move = registration.id,
    })
    self:LogDecision("MALICE SELECTED", {
        ability = bestCandidate.ability.name,
        action = self.AbilityActionLogName(bestCandidate.ability),
        score = bestCandidate.score,
        plan = self.ScoringPlanLogName(bestCandidate.scoringInfo),
    })
    self:FocusCameraOnActor(caster)
    self:SetupCombatants(caster, queue)
    if self.BeatPreviewsOn() and not self:AwaitPlanPreview(
        self:BuildMalicePreview(caster, bestCandidate.ability, bestCandidate.scoringInfo)) then
        self:LogDecision("MALICE FINISHED", {
            ability = bestCandidate.ability.name,
            result = "not used: the turn stopped during its preview",
        })
        return false
    end
    local execute = registration.execute or function(_, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability)
    end
    --Read now: the ability may destroy its own caster (Fodder Run spends the
    --minion that cast it), leaving caster.properties nil afterwards.
    local casterType = caster.properties.monster_type
    local ok, err = self:RunWithTokenControl(caster, function()
        execute(registration, self, caster, bestCandidate.scoringInfo, bestCandidate.ability, bestCandidate.context)
    end)

    if not ok then
        self:LogDecision("MALICE ERROR", {
            ability = bestCandidate.ability.name,
            reason = "execution failed: " .. tostring(err),
        })
        self:LogMove(casterType, registration.id, "Execution failed: " .. tostring(err))
        return false
    end

    self:WaitForAbilityIdle()
    self:LogMove(casterType, registration.id, "Executed at the start of the turn")
    self:LogDecision("MALICE FINISHED", {
        ability = bestCandidate.ability.name,
        result = "executed",
    })
    return true
end

function MonsterAI:ExecuteVillainActionCandidate(candidate)
    ---@type CharacterToken?
    local token = candidate.token
    local ability = candidate.ability
    local action = candidate.action
    self:SetLogContext(token, {
        turn = candidate.context.endedInitiativeId,
        round = candidate.context.round,
        category = self.MoveCategoryLogName(action),
        move = action.id,
    })
    if not self.active or token == nil or not token.valid or token.properties:IsDead() then
        self:LogDecision("VILLAIN ACTION CANCELLED", {
            ability = ability ~= nil and ability.name or nil,
            --the later `or` arms only run once token == nil was false.
            reason = not self.active and "Monster AI stopped"
                or token == nil and "caster is missing"
                or not (token --[[@as CharacterToken]]).valid and "caster is invalid"
                or "caster is dead",
        })
        return false
    end
    if CharacterResource.GetVillainActions() <= 0
        or VillainActionState.HasUsed(token.charid, candidate.slot)
        or not ability:CanAfford(token) then
        self:LogDecision("VILLAIN ACTION CANCELLED", {
            ability = ability.name,
            reason = CharacterResource.GetVillainActions() <= 0 and "no villain action budget remains"
                or VillainActionState.HasUsed(token.charid, candidate.slot) and "this villain action was already used"
                or AIAbilityUnavailableReason(token, ability),
        })
        return false
    end

    self:LogDecision("VILLAIN ACTION SELECTED", {
        ability = ability.name,
        action = self.AbilityActionLogName(ability),
        score = candidate.score,
        plan = self.ScoringPlanLogName(candidate.scoringInfo),
        slot = candidate.slot,
    })
    self:NarrateAndWait{actor = token, ability = ability, villain = true, title = PreviewName(token) .. ": " .. ability.name}

    --The banner plays on every screen. With dev:aicamera on, it is a big
    --moment each machine's camera follows by its player's choice.
    if MonsterAI.CameraFixesOn() then
        MonsterAI.PublishCameraFocus{kind = "villain", big = true, charids = {token.charid}}
    elseif not MonsterAI.EotwCameraPansOff() then
        dmhub.CenterOnToken(token.charid, {smooth = true})
    end
    local subtitle = string.gsub(candidate.slot, "3", "III")
    subtitle = string.gsub(subtitle, "2", "II")
    subtitle = string.gsub(subtitle, "1", "I")
    DramaticBanner.Show{
        tokenid = token.charid,
        text = ability.name or "",
        subtitle = subtitle,
    }
    self.Sleep(DramaticBanner.TimeUntilDone() + 0.2)

    if not self.active or not token.valid or CharacterResource.GetVillainActions() <= 0 then
        return false
    end

    self:SetupCombatants(token, candidate.context.initiativeQueue)
    --Read before the cast: a villain that dies during its own action can leave
    --the map, and its token then has no properties.
    local monsterType = token.properties:try_get("monster_type", "")
    local ok, err = self:RunWithTokenControl(token, function()
        action.execute(action, self, token, candidate.scoringInfo, ability, candidate.context)
    end)

    if not ok then
        self:LogDecision("VILLAIN ACTION ERROR", {
            ability = ability.name,
            reason = "execution failed: " .. tostring(err),
        })
        self:LogMove(monsterType, action.id, "Execution failed: " .. tostring(err))
        return false
    end

    self:WaitForAbilityIdle()
    self:LogMove(monsterType, action.id, "Executed villain action")
    self:LogDecision("VILLAIN ACTION FINISHED", {
        ability = ability.name,
        result = "executed",
    })
    return true
end

function MonsterAI:HandleVillainActionWindow(context)
    if not self.active or context == nil or context.initiativeQueue ~= dmhub.initiativeQueue then
        return
    end
    if CharacterResource.GetVillainActions() <= 0 or MonsterAI.EncounterOutcomeDecided() then
        return
    end

    local round = context.round
    if type(round) ~= "number" or round < 1 then
        return
    end
    self:SetLogContext(nil, {
        turn = context.endedInitiativeId,
        round = round,
    })
    self:LogDecision("VILLAIN ACTION WINDOW START", {
        budget = CharacterResource.GetVillainActions(),
    })

    -- End-turn triggers get a short grace period to start and finish before a
    -- villain action is scored in the same between-turn window.
    self:WaitForAbilityIdle()
    if not self.active or CharacterResource.GetVillainActions() <= 0 or MonsterAI.EncounterOutcomeDecided() then
        return
    end

    self.log.analysis = self:Analysis()
    local candidates = {}
    for _,token in ipairs(dmhub.allTokens) do
        local ownerInitiativeId = InitiativeQueue.GetInitiativeId(token)
        if token.valid and token.properties ~= nil and not token.properties:IsDead()
            and ownerInitiativeId ~= nil and ownerInitiativeId ~= context.endedInitiativeId
            and context.initiativeQueue.entries[ownerInitiativeId] ~= nil
            and context.initiativeQueue:IsEntryPlayer(ownerInitiativeId) == false then
            local abilities = token.properties:GetActivatedAbilities()
            --Villain actions may be used in any order, but are meant to go 1, 2, 3:
            --this villain's unused ones are tried lowest first.
            local options = {}
            for _,action in pairs(self.villainActions) do
                if self.MoveMatchesMonster(token, action) then
                    local ability = FindAbilityByName(abilities, action.abilities[1])
                    local abilitySlot = ability ~= nil and ability:try_get("villainAction") or nil
                    --Skip an empty slot: casting it never marks it used, so it could fire every round.
                    if type(abilitySlot) == "string" and abilitySlot ~= ""
                        and not VillainActionState.HasUsed(token.charid, abilitySlot) then
                        options[#options+1] = {
                            action = action,
                            ability = ability,
                            slot = abilitySlot,
                            --a slot name with no number is tried after the numbered ones.
                            order = tonumber(string.match(abilitySlot, "%d+")) or math.huge,
                        }
                    end
                end
            end
            table.sort(options, function(first, second)
                if first.order ~= second.order then
                    return first.order < second.order
                end
                return tostring(first.action.id) < tostring(second.action.id)
            end)
            for optionIndex,option in ipairs(options) do
                --Before round 3 only the next one in order is tried, so the ult can't
                --jump ahead of the crowd-control action. From round 3 on, any will do.
                if optionIndex > 1 and round < 3 then
                    break
                end
                local action = option.action
                local ability = option.ability --[[@as ActivatedAbility]]
                local slot = option.slot
                if ability:CanAfford(token) then
                    self:SetLogContext(token, {
                        turn = context.endedInitiativeId,
                        round = round,
                    })
                    self:SetupCombatants(token, context.initiativeQueue)
                    local ok, scoringInfo, scoringReason = pcall(
                        action.score, action, self, token, ability, context)
                    if ok and type(scoringInfo) == "number" then
                        scoringInfo = {score = scoringInfo}
                    elseif not ok then
                        self:LogDecision("VILLAIN ACTION ERROR", {
                            category = self.MoveCategoryLogName(action),
                            move = action.id,
                            ability = ability.name,
                            reason = "scoring failed: " .. tostring(scoringInfo),
                        })
                        scoringInfo = nil
                    end

                    if type(scoringInfo) == "table" and type(scoringInfo.score) == "number" then
                        local score = math.max(0, math.min(1, scoringInfo.score))
                        local futureWindows = CountFutureVillainActionWindows(
                            context.initiativeQueue,
                            context.endedInitiativeId,
                            ownerInitiativeId)
                        local windowsIncludingNow = futureWindows + 1
                        local chance = 1 - math.pow(1 - score, 1 / windowsIncludingNow)
                        local roll = math.random()
                        local candidate = {
                            action = action,
                            ability = ability,
                            context = context,
                            forced = futureWindows == 0,
                            ownerInitiativeId = ownerInitiativeId,
                            roll = roll,
                            score = score,
                            scoringInfo = scoringInfo,
                            slot = slot,
                            token = token,
                            chance = chance,
                        }
                        candidates[#candidates+1] = candidate
                        self:LogMove(token.properties.monster_type, action.id, string.format(
                            "Score %.2f; chance %.2f; roll %.2f; %d window(s) including now%s",
                            score, chance, roll, windowsIncludingNow, cond(candidate.forced, "; forced", "")))
                        self:LogDecision("VILLAIN ACTION CANDIDATE", {
                            category = self.MoveCategoryLogName(action),
                            move = action.id,
                            ability = ability.name,
                            action = self.AbilityActionLogName(ability),
                            score = score,
                            plan = self.ScoringPlanLogName(scoringInfo),
                            chance = chance,
                            roll = roll,
                            remainingWindows = windowsIncludingNow,
                            result = candidate.forced and "forced in final window"
                                or roll <= chance and "passed use roll"
                                or "failed use roll",
                        })
                        break
                    elseif ok then
                        self:LogDecision("VILLAIN ACTION REJECTED", {
                            category = self.MoveCategoryLogName(action),
                            move = action.id,
                            ability = ability.name,
                            reason = scoringReason or "score callback returned no legal plan",
                        })
                    end
                else
                    self:SetLogContext(token, {
                        turn = context.endedInitiativeId,
                        round = round,
                    })
                    self:LogDecision("VILLAIN ACTION REJECTED", {
                        category = self.MoveCategoryLogName(action),
                        move = action.id,
                        ability = ability.name,
                        reason = AIAbilityUnavailableReason(token, ability),
                    })
                end
            end
        end
    end

    local bestCandidate = nil
    local haveForcedCandidate = false
    for _,candidate in ipairs(candidates) do
        if candidate.forced then
            if not haveForcedCandidate or bestCandidate == nil or candidate.score > bestCandidate.score then
                bestCandidate = candidate
            end
            haveForcedCandidate = true
        elseif not haveForcedCandidate and candidate.roll <= candidate.chance then
            local candidateValue = candidate.score + math.random() * 0.05
            if bestCandidate == nil or candidateValue > bestCandidate.selectionValue then
                candidate.selectionValue = candidateValue
                bestCandidate = candidate
            end
        end
    end

    if bestCandidate ~= nil then
        self:ExecuteVillainActionCandidate(bestCandidate)
    else
        self:SetLogContext(nil, {
            turn = context.endedInitiativeId,
            round = round,
        })
        self:LogDecision("VILLAIN ACTION WINDOW FINISHED", {
            result = "no villain action selected",
        })
    end
end

function MonsterAI:FindClosestEnemy()
    local closestEnemy = nil
    local closestDistance = nil
    for _,enemy in ipairs(self.enemyTokens) do
        if self.TokenIsLiveCombatant(enemy) then
            local dist = MonsterAI.TargetDistance(self.token, enemy)
            if closestDistance == nil or dist < closestDistance then
                closestDistance = dist
                closestEnemy = enemy
            end
        end
    end

    return closestEnemy
end

-- Charge targets are empty landing squares, with absolute ground altitudes.
-- The generic straight-line arrow instead treats altitude as a vertical offset.
function MonsterAI:ChargeProbe(movementToken, enemy, distance, range)
    local memo = self:PlanningMemo()
    local origin = movementToken.loc
    local originStr = origin.str
    local cacheKey = table.concat({movementToken.id, originStr, enemy.id,
        enemy.loc.str, distance, range}, "|")
    local cached = memo.chargeProbes[cacheKey]
    if cached ~= nil then
        ProfCount("ChargeProbe cache hits")
        return cached or nil
    end
    ProfCount("ChargeProbe cache misses")

    --Every working no-jump route to a square within range of the enemy,
    --cheapest first. Enemies standing together share landing squares, so the
    --memo's route cache plans each route once.
    if not memo.chargeRoutes then
        memo.chargeRoutes = dmhub.CreateChargeRouteCache()
    end
    local prof = ProfBegin("engine: FindChargeRoutes")
    local routes = movementToken:FindChargeRoutes(enemy, range + movementToken.creatureDimensions.x,
        range, distance, memo.chargeRoutes)
    ProfEnd(prof)

    --The cheapest route whose landing truly reaches the enemy (height counts)
    --and that has not already failed this turn.
    local best = nil
    local failed = self:try_get("_tmp_failedChargePlans", {})
    local holdsPost = self:HoldConstrains(movementToken)
    for _,route in ipairs(routes) do
        local dest = route.dest
        local key = movementToken.id .. "|" .. originStr .. "|" .. dest.str
        if not failed[key] and self:TargetDistanceFromLoc(movementToken, enemy, dest) <= range
            and (not holdsPost or MonsterAI.InHoldZone(movementToken, dest)) then
            best = {dest = dest, chargeDist = dest:DistanceInTiles(origin), cost = route.cost}
            break
        end
    end
    memo.chargeProbes[cacheKey] = best or false
    return best
end

--Planning results that hold until the AI next yields or acts: target filters,
--line of sight and charge routes. The engine resumes the AI at most once a
--frame and nothing else runs while it plans, so an answer found earlier in
--the same frame is still right. The AI's own moves and casts can change the
--board without a yield, so MoveToken and ExecuteAbility clear it too.
function MonsterAI:PlanningMemo()
    local now = dmhub.Time()
    if self:try_get("_tmp_planningMemoTime") ~= now or self:try_get("_tmp_planningMemo") == nil then
        self._tmp_planningMemoTime = now
        self._tmp_planningMemo = {
            filters = {},
            lineOfSight = {},
            chargeProbes = {},
            --a LuaChargeRouteCache, made when the first charge is probed.
            chargeRoutes = false,
            --"charid@loc" -> OpportunityAttackers' answer (false for none).
            opportunityAttackers = {},
            --"charid@loc" -> OpportunityAttackThreat's answer (false for none).
            opportunityAttackThreat = {},
            --charid -> true once a path search kept that holder on its post.
            holdActive = {},
            --PathfindingArea's engine results, by creature, spot, allowance and flags.
            pathfindingAreas = {},
            --Casual Mode target factors: ability -> "striker>target" -> {factor, reason}.
            casualFactors = {},
            --Deadly Mode target edges: ability -> "striker>target" -> {edges, reason}.
            deadlyBonuses = {},
        }
    end
    return self._tmp_planningMemo
end

function MonsterAI:InvalidatePlanningMemo()
    self._tmp_planningMemo = nil
end

-- Revalidate immediately before moving, then use the planner's ground-relative
-- segment destination. Never feed an absolute altitude to straight-line Move.
function MonsterAI:ExecuteChargeMovement(token, dest, continueIfActorDies)
    local mover = self:GetMovementToken(token)
    --The actor (or its mount) can die between planning the charge and making
    --it: a squad-mate's move provokes an opportunity attack, say. That is a
    --charge that did not survive, not a failed route.
    if not self.TokenIsLiveCombatant(token) or mover == nil or not mover.valid or mover.loc == nil then
        return false, false
    end
    local key = mover.id .. "|" .. mover.loc.str .. "|" .. dest.str
    local distance = mover.properties:CurrentMovementSpeed()
    local previousFailure = self:try_get("_tmp_moveFailure")
    local plan = mover:PlanCharge(dest, {
        chargeDistance = distance, chargeJumpDistance = 0, chargeJumpHeight = 0,
    })
    if plan ~= nil and plan.validCharge and not plan.requiresRoll
        and plan.path.destination.str == dest.str and #plan.chargeSegments == 1
        and not plan.chargeSegments[1].jump then
        local path, survived = self:MoveToken(token, plan.chargeSegments[1].loc, {
            straightline = true, movementType = "walk", moveThroughFriends = false,
            chargeDistance = distance, freeMovement = true, ignoreFalling = false,
        }, continueIfActorDies)
        if not survived then return false, false end
        if path ~= nil and self:MovementTokenIsAtLoc(token, dest) then
            self._tmp_moveFailure = previousFailure
            return true, true
        end
    end
    self._tmp_failedChargePlans = self:try_get("_tmp_failedChargePlans", {})
    self._tmp_failedChargePlans[key] = true
    self:InvalidatePlanningMemo()
    if not continueIfActorDies then
        self._tmp_moveFailure = "charge route failed validation or movement did not reach its landing square"
    end
    return false, true
end

-- Legacy straight-line probe for synthetic leap combos, which execute their own jump.
function MonsterAI:LeapProbe(movementToken, enemy)
    local now = dmhub.Time()
    if self.chargeProbeCacheTime ~= now then
        self.chargeProbeCache = {}
        self.chargeProbeCacheTime = now
    end

    local from = movementToken.loc
    local to = enemy.loc
    local key = string.format("%s|%d,%d,%d,%d|%d,%d,%d,%d", movementToken.id,
        from.x, from.y, from.floor, from.altitude,
        to.x, to.y, to.floor, to.altitude)

    local cached = self.chargeProbeCache[key]
    if cached ~= nil then
        if cached == false then
            return nil
        end
        return cached
    end

    --false (not nil) is stored for "no charge line", so a negative result is
    --remembered rather than re-probed on every lookup.
    ---@type false|{dest: Loc, chargeDist: number}
    local probe = false
    local movementInfo = movementToken:MarkMovementArrow(to, {straightline = true, ignorecreatures = false, moveThroughFriends = true})
    if movementInfo ~= nil then
        local path = movementInfo.path
        --check that the move doesn't make us fall down.
        local altitude = game.currentFloor:GetAltitudeAtLoc(path.origin)
        local falls = false
        for _,step in ipairs(path.steps) do
            local fallDistance = altitude - game.currentFloor:GetAltitudeAtLoc(step)
            if fallDistance > 1 then
                falls = true
                break
            end
        end

        if not falls then
            probe = {
                dest = path.destination,
                chargeDist = path.destination:DistanceInTiles(path.origin),
            }
        end
    end

    self.chargeProbeCache[key] = probe
    if probe == false then
        return nil
    end
    return probe
end

--The reach a strike has at the end of a charge. Dual melee/ranged strikes
--must charge into their melee range.
function MonsterAI.StrikeChargeRange(token, ability, range)
    if ability.meleeAndRanged then
        return ability.meleeVariation:GetRange(token.properties)
    elseif ability:HasKeyword("Melee") and ability:HasKeyword("Ranged") then
        return ability:try_get("meleeRange", 1)
    end
    return range
end

--A Charge moves the creature once, to one landing square, and every target is
--struck from there. FindValidTargetsOfStrike plans a landing per target, so
--two targets of one strike could need two charges (NYQSV5BJ). This returns the
--candidates one plan can hit together: those in reach without charging, or
--those in reach of one shared landing (all given that landing as `charge`).
--The group whose best numTargets score highest wins, ties going to no charge.
--scoreOf(targetInfo) defaults to 1 + edges*0.1. Members come back best first;
--candidates that already agree on where to strike from are returned as given.
function MonsterAI:SelectChargeTargets(token, ability, candidates, numTargets, scoreOf, range)
    numTargets = numTargets or ability:GetNumTargets(token)
    if numTargets <= 1 or #candidates <= 1 then
        return candidates
    end

    local function LandingKey(target)
        return target.charge ~= nil and target.charge.str or ""
    end
    local firstKey = LandingKey(candidates[1])
    local agree = true
    for i=2,#candidates do
        if LandingKey(candidates[i]) ~= firstKey then
            agree = false
            break
        end
    end
    if agree then
        return candidates
    end

    scoreOf = scoreOf or function(target) return 1 + (target.edges or 0)*0.1 end
    range = range or ability:GetRange(token.properties)
    local chargeRange = MonsterAI.StrikeChargeRange(token, ability, range)
    local pierceWalls = token.properties:GetPierceWalls()

    --The first group strikes without charging; the rest each share a landing.
    local groups = {{members = {}}}
    local groupsByLanding = {}
    for _,target in ipairs(candidates) do
        if target.charge == nil then
            groups[1].members[#groups[1].members+1] = target
        elseif groupsByLanding[target.charge.str] == nil then
            local group = {landing = target.charge, members = {}}
            groupsByLanding[target.charge.str] = group
            groups[#groups+1] = group
        end
    end

    --A target planned from elsewhere joins a landing it can be struck from.
    for i=2,#groups do
        local group = groups[i]
        local landing = group.landing
        self:ExecuteWithTheoreticalMovementLoc(token, landing, function()
            for _,target in ipairs(candidates) do
                if LandingKey(target) == landing.str then
                    group.members[#group.members+1] = target
                elseif target.token ~= nil
                    and MonsterAI.TargetDistance(token, target.token) <= chargeRange
                    and token:GetLineOfSight(target.token, pierceWalls) > 0 then
                    local joined = shallow_copy_table(target)
                    joined.charge = landing
                    group.members[#group.members+1] = joined
                end
            end
        end)
    end

    local best, bestScore = nil, nil
    for _,group in ipairs(groups) do
        if #group.members > 0 then
            table.sort(group.members, function(a, b) return scoreOf(a) > scoreOf(b) end)
            local score = 0
            for i=1,math.min(numTargets, #group.members) do
                score = score + scoreOf(group.members[i])
            end
            if bestScore == nil or score > bestScore then
                best, bestScore = group, score
            end
        end
    end
    return best ~= nil and best.members or {}
end

function MonsterAI:FindValidTargetsOfStrike(token, ability, loc, range)

    local meleeAbility = ability:HasKeyword("Melee")
    local rangedAbility = ability:HasKeyword("Ranged")

    --Which enemies the ability may target is decided where the token really
    --stands, before it is moved to loc, so the answer is the same for every
    --square a planner tries. Work it out once per ability, enemy list and spot.
    local memo = self:PlanningMemo()
    local filtersByEnemyList = memo.filters[ability]
    if filtersByEnemyList == nil then
        filtersByEnemyList = {}
        memo.filters[ability] = filtersByEnemyList
    end
    local filtersBySpot = filtersByEnemyList[self.enemyTokens]
    if filtersBySpot == nil then
        filtersBySpot = {}
        filtersByEnemyList[self.enemyTokens] = filtersBySpot
    end
    local spotKey = token.charid .. "@" .. token.loc.str
    local filteredTokens = filtersBySpot[spotKey]
    if filteredTokens == nil then
        filteredTokens = {}
        for i=1,#self.enemyTokens do
            local enemy = self.enemyTokens[i]
            if self.TokenIsLiveCombatant(enemy) then
                --TargetPassesFilter already leaves out Hidden enemies this creature cannot spot. It measures
                --from where the creature stands now, not from where it might move to strike.
                local filterProf = ProfBegin("TargetPassesFilter")
                local canTarget = ability:TargetPassesFilter(token, enemy, {})
                ProfEnd(filterProf)
                if canTarget then
                    filteredTokens[#filteredTokens+1] = enemy
                end
            end
        end
        filtersBySpot[spotKey] = filteredTokens
    end

    --Line of sight from each square, shared by every ability and move planned
    --there. Keyed by the square's string: each move's path search hands out new
    --Loc objects for the same squares.
    local sightByLoc = memo.lineOfSight[token.charid]
    if sightByLoc == nil then
        sightByLoc = {}
        memo.lineOfSight[token.charid] = sightByLoc
    end
    local locKey = loc.str
    local sightFromLoc = sightByLoc[locKey]
    if sightFromLoc == nil then
        sightFromLoc = {}
        sightByLoc[locKey] = sightFromLoc
    end

    ProfCount("strike target evaluations (tile x enemy)", #filteredTokens)
    --a retreating creature's parting strike (RetreatStrikeInPlace) never
    --charges, nor does a creature acting in place (Dazed: the AI walks a charge
    --before casting it, and the walk would spend the main action).
    local hasCharge = (ability:HasKeyword("Charge") or ability.name == "Melee Free Strike")
        and not self:try_get("_tmp_noCharge", false)
        and self:try_get("_tmp_inPlaceOnly") ~= token.charid
    range = range or ability:GetRange(token.properties)
    local chargeRange = MonsterAI.StrikeChargeRange(token, ability, range)
    local result = {}
    local movementToken = self:GetMovementToken(token)
    self:ExecuteWithTheoreticalMovementLoc(token, loc, function()
        --A charge is only possible when the enemy is within movement + charge
        --range. The probe's destination always lies on the straight line from
        --here toward the enemy, so the acceptance test below (chargeDist <=
        --maxChargeDistance and targetDist <= chargeRange) implies
        --dist <= maxChargeDistance + chargeRange by the triangle inequality:
        --anything failing this gate could never have been accepted. It is worth
        --gating because probes are expensive and most of them are hopeless --
        --in a measured dwarf encounter 86% of the probes this function fired
        --were aimed at targets too far away to ever charge.
        local maxChargeDistance = ability:try_get("chargeDistanceOverride", movementToken.properties:CurrentMovementSpeed()) or 0
        local chargeReach = maxChargeDistance + chargeRange

        for i=1,#filteredTokens do
            local enemy = filteredTokens[i]
            local dist = MonsterAI.TargetDistance(token, enemy)

            local chargeLoc = nil
            if hasCharge and dist <= chargeReach then
                local probe
                if ability:try_get("chargeDistanceOverride") ~= nil then
                    -- Leap combos use this synthetic strike only to choose a jump target.
                    probe = self:LeapProbe(movementToken, enemy)
                else
                    probe = self:ChargeProbe(movementToken, enemy, maxChargeDistance, chargeRange)
                end
                if probe ~= nil then
                    local targetDist = self:TargetDistanceFromLoc(token, enemy, probe.dest)
                    -- A stopped or zero-length arrow is not a charge. Dual-mode
                    -- strikes must also finish inside their melee variation's range.
                    if probe.chargeDist > 0
                        and probe.chargeDist <= maxChargeDistance
                        and targetDist <= chargeRange then
                        dist = targetDist
                        chargeLoc = probe.dest
                    end
                end
            end

            --The filter above checked a Hidden enemy from where this creature stands now. A strike
            --made after moving or charging needs the Hidden rule to allow it from that square too.
            local inReach = dist <= range
            if inReach and enemy.properties:HasNamedCondition("Hidden") then
                self:ExecuteWithTheoreticalMovementLoc(token, chargeLoc or loc, function()
                    inReach = GameSystem.AllowTargeting(token, enemy, ability) == true
                end)
            end

            if inReach then
                local los = sightFromLoc[enemy.charid]
                if los == nil then
                    local losProf = ProfBegin("engine: GetLineOfSight")
                    --Seismic Step / Seismic Sense: no line of effect needed to a target on the ground.
                    los = RuleUtils.IgnoresLineOfEffectTo(token, enemy) and 1 or token:GetLineOfSight(enemy, token.properties:GetPierceWalls())
                    ProfEnd(losProf)
                    sightFromLoc[enemy.charid] = los
                else
                    ProfCount("line of sight memo hits")
                end
                if los > 0 then

                    local edges = 0
                    local edgeReasons = {}

                    --obstruction.
                    if los < 1 then
                        edges = edges - 1
                        edgeReasons[#edgeReasons+1] = "obstruction -1"
                    end

                    local tokenLoc = chargeLoc or loc

                    for tacticid,tactic in pairs(self.activeTactics) do
                        local tacticProf = ProfBegin("tactic: " .. tacticid)
                        local score = tactic.score(self, token, tokenLoc, enemy, ability) or 0
                        ProfEnd(tacticProf)
                        edges = edges + score
                        if score ~= 0 then
                            edgeReasons[#edgeReasons+1] = string.format("%s %+.2f", tacticid, score)
                        end
                    end

                    --nearby enemies with ranged penalty
                    if rangedAbility and not meleeAbility then
                        local adjacentProf = ProfBegin("ranged adjacency check")
                        local hasNearbyEnemies = false
                        for _,enemyToken in ipairs(self.enemyTokens) do
                            if self:TargetDistanceFromLoc(token, enemyToken, tokenLoc) <= 1 then
                                hasNearbyEnemies = true
                                break
                            end
                        end
                        ProfEnd(adjacentProf)

                        if hasNearbyEnemies then
                            edges = edges - 1
                            edgeReasons[#edgeReasons+1] = "ranged while adjacent -1"
                        end
                    end

                    --Casual Mode: a hero this strike could kill or drop to dying
                    --is worth a fraction of a target (last, as it scales the rest).
                    local casualEdges, casualReason = self:CasualTargetEdges(token, enemy, ability, edges)
                    if casualEdges ~= 0 then
                        edges = edges + casualEdges
                        edgeReasons[#edgeReasons+1] = string.format("casual: %s %+.2f", casualReason, casualEdges)
                    end
                    --Deadly Mode: a hero this strike may drop or kill is worth more.
                    local deadlyEdges, deadlyReason = self:DeadlyTargetEdges(token, enemy, ability)
                    if deadlyEdges ~= 0 then
                        edges = edges + deadlyEdges
                        edgeReasons[#edgeReasons+1] = string.format("deadly: %s %+.2f", deadlyReason, deadlyEdges)
                    end

                    result[#result+1] = {
                        token = enemy,
                        loc = enemy.loc,
                        charge = chargeLoc,
                        edges = edges,
                        edgeReasons = edgeReasons,
                    }
                end
            end
        end

    end)

    if hasCharge then
        movementToken:ClearMovementArrow()
    end

    table.sort(result, function(a,b) return a.edges > b.edges end)

    return result
end

--Squad reservations ---------------------------------------------------------
--
--A squad plans every member before any of them moves, then they all move at
--once. So no two members end on the same square, and nobody charges through
--a square a squad-mate is heading for, each planned member claims squares here.
--`squares` are where members stand (a charger's start and landing); `lanes`
--are the squares a charge sweeps. Keys are "x,y,floor": altitude is ignored,
--which only errs toward keeping minions apart.

---@class MonsterAISquadReservations
---@field squares table<string, boolean>
---@field lanes table<string, boolean>

---@return MonsterAISquadReservations
function MonsterAI.NewSquadReservations()
    return {squares = {}, lanes = {}}
end

local function SquadSquareKey(x, y, floor)
    return string.format("%d,%d,%s", x, y, tostring(floor))
end

--The squares a token covers, as offsets from its anchor square. They are the
--same wherever it stands, so they are worked out once per member.
function MonsterAI:SquadFootprintOffsets(token)
    local mover = self:GetMovementToken(token)
    local offsets = {}
    for _,occupied in ipairs(mover:LocsOccupyingWhenAt(mover.loc)) do
        offsets[#offsets+1] = {occupied.x - mover.loc.x, occupied.y - mover.loc.y}
    end
    if #offsets == 0 then
        offsets[1] = {0, 0}
    end
    return offsets
end

local function SquadFootprintKeys(offsets, loc, keys)
    keys = keys or {}
    for _,offset in ipairs(offsets) do
        keys[#keys+1] = SquadSquareKey(loc.x + offset[1], loc.y + offset[2], loc.floor)
    end
    return keys
end

--The squares a straight charge from start to landing sweeps, footprint included.
local function SquadChargeLaneKeys(offsets, start, landing)
    local keys = {}
    local dx, dy = landing.x - start.x, landing.y - start.y
    local steps = math.max(1, 4*math.max(math.abs(dx), math.abs(dy)))
    for i=0,steps do
        local x = math.floor(start.x + dx*i/steps + 0.5)
        local y = math.floor(start.y + dy*i/steps + 0.5)
        for _,offset in ipairs(offsets) do
            keys[#keys+1] = SquadSquareKey(x + offset[1], y + offset[2], start.floor)
        end
    end
    return keys
end

local function AnySquadKeyReserved(set, keys)
    for _,key in ipairs(keys) do
        if set[key] then
            return true
        end
    end
    return false
end

--True when a member can end at destLoc, and charge from there to chargeLoc,
--without landing on or charging through a square a squad-mate has claimed.
function MonsterAI.SquadOptionIsFree(reserved, offsets, destLoc, chargeLoc)
    local destKeys = SquadFootprintKeys(offsets, destLoc)
    if AnySquadKeyReserved(reserved.squares, destKeys) or AnySquadKeyReserved(reserved.lanes, destKeys) then
        return false
    end
    if chargeLoc ~= nil then
        if AnySquadKeyReserved(reserved.squares, SquadChargeLaneKeys(offsets, destLoc, chargeLoc)) then
            return false
        end
        if AnySquadKeyReserved(reserved.lanes, SquadFootprintKeys(offsets, chargeLoc)) then
            return false
        end
    end
    return true
end

--Claim a planned member's squares: where it stops and, for a charge, its lane and landing.
function MonsterAI:ReserveSquadOption(reserved, token, option)
    local offsets = self:SquadFootprintOffsets(token)
    for _,key in ipairs(SquadFootprintKeys(offsets, option.loc)) do
        reserved.squares[key] = true
    end
    if option.charge ~= nil then
        for _,key in ipairs(SquadFootprintKeys(offsets, option.charge)) do
            reserved.squares[key] = true
        end
        for _,key in ipairs(SquadChargeLaneKeys(offsets, option.loc, option.charge)) do
            reserved.lanes[key] = true
        end
    end
end

--Each reachable target's cheapest strike option for one squad member. With
--`reserved`, squares and charge lanes squad-mates have claimed are skipped.
---@param reserved? MonsterAISquadReservations
function MonsterAI:FindSquadMemberStrikeOptions(squadMember, ability, reserved)
    squadMember.possibleTargets = {}
    local range = ability:GetRange(squadMember.token.properties)
    local numTargets = ability:GetNumTargets(squadMember.token)
    local offsets = reserved ~= nil and self:SquadFootprintOffsets(squadMember.token) or nil
    local threat = self:OpportunityAttackThreat(squadMember.token)
    for _,info in pairs(squadMember.paths) do
        local destLoc = info.loc

        local targets = {}
        --A free strike kills a minion, so a squad member never strikes from a
        --square that would provoke one, nor charges along a line that would
        --(below). With no safe target left, it stays put and sits this strike out.
        local provokes = (info.provokes or 0) > 0
        if (not provokes) and (offsets == nil or self.SquadOptionIsFree(reserved, offsets, destLoc, nil)) then
            targets = self:FindValidTargetsOfStrike(squadMember.token, ability, destLoc, range)
        end
        for _,target in ipairs(targets) do
            --a charge from here that would cross a squad-mate's square is left out;
            --other squares can still reach this target.
            local blockedCharge = offsets ~= nil and target.charge ~= nil
                and not self.SquadOptionIsFree(reserved, offsets, destLoc, target.charge)
            local cost = info.cost
            cost = cost - target.edges * 5 --we love to get edges
            if target.charge ~= nil then
                --if charging, prefer to move in line with the charge
                local deltaMove = {x = target.charge.x - squadMember.token.loc.x, y = target.charge.y - squadMember.token.loc.y}
                local deltaCharge = {x = target.token.loc.x - target.charge.x, y = target.token.loc.y - target.charge.y}
                local dotProduct = deltaMove.x * deltaCharge.x + deltaMove.y * deltaCharge.y
                cost = cost - dotProduct*0.5
            end
            local existing = squadMember.possibleTargets[target.token.charid]
            --Counted only for an option that would be kept, since it costs a
            --distance check per square of the line and enemy.
            local provokingCharge = target.charge ~= nil and not blockedCharge
                and (existing == nil or existing.cost > cost)
                and self:OpportunityAttacksAlongCharge(squadMember.token, destLoc, target.charge, threat) > 0
            if blockedCharge or provokingCharge then
                --skipped
            elseif existing == nil then
                squadMember.possibleTargets[target.token.charid] = {
                    token = target.token,
                    charge = target.charge,
                    loc = destLoc,
                    cost = cost,
                }
            elseif existing.cost > cost then
                existing.loc = destLoc
                existing.cost = cost
                existing.charge = target.charge
            end
        end
    end

    return squadMember.possibleTargets
end

function MonsterAI:ExecuteSquadStrike(ability)
    local abilityName = ability.name
    local monsterType = self.token.properties:try_get("monster_type", "Minion")
    self:LogDecision("MOVE SELECTED", {
        category = "Main Action",
        move = "Minion Signature Ability",
        ability = abilityName,
        action = self.AbilityActionLogName(ability),
        result = string.format("coordinating %d minion(s)", #self.squadMembers),
    })
    local logMessage = nil
    local rays = {}
    local targetPairs = {}
    local assignedTargets = {}
    local assignedTargetIds = {}
    local advanced = false
    --Casual Mode: minions avoid the heroes their volley could kill or drop.
    local casualSpares = self:CasualSparesHeroes(self.token)
    --Deadly Mode: minions pile onto the heroes their volley can drop or kill.
    local deadlySeeks = self:DeadlySeeksKills(self.token)

    local function AffordableMemberAbility(memberToken)
        if not self.TokenIsLiveCombatant(memberToken) then
            return nil
        end
        local prof = ProfBegin("squad: AffordableMemberAbility")
        local memberAbility = FindAbilityByName(memberToken.properties:GetActivatedAbilities(), abilityName)
        if memberAbility ~= nil and memberAbility:CanAfford(memberToken) then
            ProfEnd(prof)
            return memberAbility
        end
        ProfEnd(prof)
    end

    --Reactions to a later member's movement can kill an attacker that already
    --has a pairing. Keep the shared plan limited to creatures still on the map.
    local function RefreshAssignments()
        local livePairs = {}
        local liveAssignedTargets = {}
        assignedTargetIds = {}
        for _,pair in ipairs(targetPairs) do
            local attacker = dmhub.GetTokenById(pair.a)
            local target = dmhub.GetTokenById(pair.b)
            if AffordableMemberAbility(attacker) ~= nil and self.TokenIsLiveCombatant(target) then
                --TokenIsLiveCombatant is false for a nil token.
                ---@cast target -nil
                livePairs[#livePairs+1] = pair
                liveAssignedTargets[pair.b] = (liveAssignedTargets[pair.b] or 0) + 1
                assignedTargetIds[#assignedTargetIds+1] = target.charid
            end
        end
        targetPairs = livePairs
        assignedTargets = liveAssignedTargets
    end

    --Choose where one member moves and whom it strikes, against the board as it
    --stands before anyone moves. Squad-mates planned earlier this round have
    --claimed their squares in `reserved`, and their pairs already count toward
    --the target limit. Never yields. Returns a plan, or nil and the reason:
    --"assigned" (already in the volley), "unable", "capped" or "unreachable".
    local function PlanMember(squadMember, reserved)
        local planProf = ProfBegin("squad: plan member")
        local memberToken = squadMember.token
        local memberAbility = AffordableMemberAbility(memberToken)
        for _,pair in ipairs(targetPairs) do
            if pair.a == memberToken.charid then
                ProfEnd(planProf)
                return nil, "assigned"
            end
        end
        if memberAbility == nil then
            ProfEnd(planProf)
            self:LogDecision("MINION ASSIGNMENT CANCELLED", {
                actor = self.TokenLogName(memberToken),
                actorId = memberToken ~= nil and memberToken.charid or nil,
                category = "Main Action",
                move = "Minion Signature Ability",
                ability = abilityName,
                reason = "squad member is dead or cannot afford the signature ability",
                result = "continuing with eligible squad members",
            })
            return nil, "unable"
        end

        local memberName = self.TokenLogName(memberToken)
        local memberId = memberToken.charid
        local queue = dmhub.initiativeQueue
        if queue ~= nil and not queue.hidden then
            --A reaction can remove cached allies while the squad is moving.
            --Rebuild the lists before planning.
            self:RefreshCombatants(queue, memberToken)
        end
        --A Dazed member would spend its main action walking, so it strikes only
        --from where it stands, with no charge; with no target there it advances
        --with the members who could reach none.
        local inPlace = MonsterAI.MovingCostsMainAction(memberToken)
        if inPlace then
            self._tmp_inPlaceOnly = memberId
        end
        --Extra main actions do not restore movement already spent this turn.
        squadMember.paths = self:CalculateRemainingMovementPaths(memberToken)

        local options = self:FindSquadMemberStrikeOptions(squadMember, memberAbility, reserved)
        if inPlace then
            self._tmp_inPlaceOnly = nil
            self:LogDecision("DAZED ACTS IN PLACE", {
                actor = memberName,
                actorId = memberId,
                result = "squad member strikes only from where it stands",
            })
        end
        local bestOption = nil
        local bestScore = nil
        local bestCasualReason = nil
        local bestDeadlyReason = nil
        local targetLimitReached = false
        for _,option in pairs(options) do
            local assignedCount = assignedTargets[option.token.charid] or 0
            --Use the same repeat-target rule as manual squad targeting,
            --including abilities and creatures that waive the minion limit.
            if assignedCount > 0 and not memberAbility:CanTargetAdditionalTimes(
                memberToken, {targetPairs = targetPairs}, assignedTargetIds, option.token) then
                targetLimitReached = true
            else
                local score = option.cost + 10000*assignedCount
                --Casual Mode: the squad's hit on a hero who could die or drop
                --to dying costs more (never forbidden: it may be the only one).
                local casualReason = nil
                if casualSpares then
                    local penalty
                    penalty, casualReason = MonsterAI.CasualSquadPenalty(memberToken, memberAbility, option.token, assignedCount)
                    score = score + penalty
                end
                --Deadly Mode: a hit that makes the volley likelier to drop
                --or kill the hero costs less.
                local deadlyReason = nil
                if deadlySeeks then
                    local bonus
                    bonus, deadlyReason = MonsterAI.DeadlySquadBonus(memberToken, memberAbility, option.token, assignedCount)
                    score = score - bonus
                end
                if bestOption == nil or score < bestScore then
                    bestOption = option
                    bestScore = score
                    bestCasualReason = casualReason
                    bestDeadlyReason = deadlyReason
                end
            end
        end

        if bestOption == nil then
            ProfEnd(planProf)
            self:LogDecision("MINION ASSIGNMENT REJECTED", {
                actor = memberName,
                actorId = memberId,
                category = "Main Action",
                move = "Minion Signature Ability",
                ability = abilityName,
                reason = targetLimitReached and "all reachable targets have reached the squad target limit"
                    or "no legal target can be reached",
            })
            return nil, targetLimitReached and "capped" or "unreachable"
        end

        self:LogDecision("MINION ASSIGNMENT", {
            actor = memberName,
            actorId = memberId,
            category = "Main Action",
            move = "Minion Signature Ability",
            ability = abilityName,
            from = self.LocLogName(memberToken.loc),
            to = self.LocLogName(bestOption.loc),
            targets = self.TargetsLogName({{token = bestOption.token}}),
            plan = bestOption.charge ~= nil
                and string.format("charge through %s", self.LocLogName(bestOption.charge))
                or "strike from destination",
            reason = (bestCasualReason ~= nil
                and string.format("casual: volley %s; best option left", bestCasualReason))
                or (bestDeadlyReason ~= nil and string.format("deadly: %s", bestDeadlyReason))
                or nil,
        })

        --Hold the square and the target slot now, so members planned after
        --this one go elsewhere. A pair that fails after movement is dropped.
        self:ReserveSquadOption(reserved, memberToken, bestOption)
        local pair = {a = memberId, b = bestOption.token.charid}
        targetPairs[#targetPairs+1] = pair
        assignedTargets[pair.b] = (assignedTargets[pair.b] or 0) + 1
        assignedTargetIds[#assignedTargetIds+1] = pair.b
        ProfEnd(planProf)
        return {
            token = memberToken,
            ability = memberAbility,
            option = bestOption,
            --the member's own movement area, which budgets its walk (MoveToken).
            paths = squadMember.paths,
            pair = pair,
            survived = true,
        }
    end

    --One member's move or charge failing (an error, often because the member
    --died to a reaction while a squad-mate moved) drops only that member: the
    --rest still confirm and strike. ConfirmPlan rejects a plan that did not survive.
    local function DropFailedPlan(plan, phase, message)
        plan.survived = false
        pcall(function()
            self:LogDecision("MINION MOVE ERROR", {
                actor = self.TokenLogName(plan.token),
                actorId = plan.token ~= nil and plan.token.charid or nil,
                category = "Main Action",
                move = "Minion Signature Ability",
                ability = abilityName,
                reason = phase .. " failed: " .. tostring(message),
                result = "member dropped; continuing with surviving squad members",
            })
        end)
    end

    --Every planned member moves together, each a beat after the last. Chargers
    --first move to where their charge starts, then all shout and charge together.
    local function MovePlans(plans)
        local moves, movers = {}, {}
        for _,plan in ipairs(plans) do
            --a member already in place (a sniper, or a charger starting where it
            --stands) has no move to make and would only delay the stagger.
            if not self:MovementTokenIsAtLoc(plan.token, plan.option.loc) then
                movers[#moves+1] = plan
                moves[#moves+1] = function()
                    local _, survived = self:MoveToken(plan.token, plan.option.loc,
                        {maxCost = 10000, ignoreFalling = false}, true, plan.paths)
                    plan.survived = survived
                end
            end
        end
        if #moves > 0 then
            self:RunConcurrently(moves, self.squadMoveStagger, function(i, message)
                DropFailedPlan(movers[i], "move", message)
            end)
            self.Sleep(0.4)
        end

        local charges, chargers = {}, {}
        for _,plan in ipairs(plans) do
            if plan.survived and plan.option.charge ~= nil and self.TokenIsLiveCombatant(plan.token) then
                self:SpeakNow(plan.token, self:VoiceLines(plan.token, "charge", "Charge!"))
                chargers[#charges+1] = plan
                charges[#charges+1] = function()
                    --A Charge's movement is part of the ability, not the creature's
                    --move action, so it does not consume the remaining move budget.
                    local reached, survived = self:ExecuteChargeMovement(plan.token, plan.option.charge, true)
                    plan.survived = survived and reached
                end
            end
        end
        if #charges > 0 then
            self.Sleep(0.3)
            self:RunConcurrently(charges, self.squadMoveStagger, function(i, message)
                DropFailedPlan(chargers[i], "charge", message)
            end)
            self.Sleep(0.6)
        end
    end

    --After movement, keep the member's pair only if it can still make the strike.
    local function ConfirmPlan(plan)
        local memberToken = plan.token
        local targetToken = plan.option.token
        local rejectionReason = nil
        local distance, range, lineOfSight
        if not plan.survived or not self.TokenIsLiveCombatant(memberToken) then
            rejectionReason = "attacker died or charge failed while movement resolved"
        elseif not self.TokenIsLiveCombatant(targetToken) then
            rejectionReason = "target is no longer a live combatant"
        else
            distance = MonsterAI.TargetDistance(memberToken, targetToken)
            range = plan.ability:GetRange(memberToken.properties)
            lineOfSight = RuleUtils.IgnoresLineOfEffectTo(memberToken, targetToken) and 1 or memberToken:GetLineOfSight(targetToken, memberToken.properties:GetPierceWalls())
            if distance > range then
                rejectionReason = "target is out of range after movement"
            elseif lineOfSight <= 0 then
                rejectionReason = "target has no line of sight after movement"
            end
        end

        if rejectionReason == nil then
            dmhub.Schedule(0.8, function()
                if self.TokenIsLiveCombatant(memberToken)
                    and self.TokenIsLiveCombatant(targetToken) then
                    --Keyed like ExecuteAbility's arrows; a member planned again
                    --in round 2 replaces its old arrow.
                    local key = string.format("%s-%s", memberToken.charid, targetToken.charid)
                    if rays[key] ~= nil then
                        rays[key]:DestroyLineOfSight()
                    end
                    rays[key] = dmhub.MarkLineOfSight(memberToken, targetToken,
                        memberToken.properties:GetPierceWalls())
                end
            end)
            return
        end

        for i,pair in ipairs(targetPairs) do
            if pair == plan.pair then
                table.remove(targetPairs, i)
                break
            end
        end
        RefreshAssignments()
        self:LogDecision("MINION ASSIGNMENT CANCELLED", {
            actor = self.TokenLogName(memberToken),
            actorId = memberToken.charid,
            category = "Main Action",
            move = "Minion Signature Ability",
            ability = abilityName,
            targets = self.TargetsLogName({{token = targetToken}}),
            reason = rejectionReason,
            from = self.LocLogName(memberToken.loc),
            to = self.LocLogName(plan.option.loc),
            distance = distance,
            range = range,
            lineOfSight = lineOfSight,
            result = "continuing with surviving squad members",
        })
    end

    --Round 1 plans the whole squad, calls the attack, and moves everyone at once.
    --Round 2 gives members that advanced, or whose plan failed (or whose target
    --slot a fallen squad-mate freed), a second chance to join the same volley
    --rather than save their action for a later one.
    local announced = false
    local turnTaken = false
    for round=1,2 do
        RefreshAssignments()
        local reserved = self.NewSquadReservations()
        local plans = {}
        local advancers = {}
        for _,squadMember in ipairs(self.squadMembers) do
            local plan, outcome = PlanMember(squadMember, reserved)
            if plan ~= nil then
                plans[#plans+1] = plan
            elseif outcome == "unreachable" and round == 1 then
                advancers[#advancers+1] = squadMember.token
            end
        end

        --The whole squad's plan is shown before anyone moves; members planned
        --again in round 2 (after the squad moved) go without another pause.
        if round == 1 and (#plans > 0 or #advancers > 0) and self.BeatPreviewsOn() then
            if not self:AwaitPlanPreview(self:BuildSquadPreview(plans, advancers, ability)) then
                return false
            end
        end

        --Planning the squad yields; a hero may have taken the turn meanwhile.
        if self:TurnTakenBeforeMove() then
            turnTaken = true
            break
        end

        if #plans > 0 then
            if not announced then
                announced = true
                self:AnnounceSquadStrike(plans, ability)
            end
            MovePlans(plans)
            for _,plan in ipairs(plans) do
                ConfirmPlan(plan)
            end
        end

        for _,memberToken in ipairs(advancers) do
            advanced = self:ExecuteAdvanceFallback(memberToken, true) or advanced
        end
    end
    RefreshAssignments()
    local casterToken = nil
    local castAbility = nil
    for _,pair in ipairs(targetPairs) do
        local candidate = dmhub.GetTokenById(pair.a)
        if self.TokenIsLiveCombatant(candidate) then
            --TokenIsLiveCombatant is false for a nil token.
            ---@cast candidate -nil
            castAbility = FindAbilityByName(candidate.properties:GetActivatedAbilities(), abilityName)
            if castAbility ~= nil and castAbility:CanAfford(candidate) then
                casterToken = candidate
                break
            end
        end
    end

    local executed = false
    if turnTaken or self:TurnTakenBeforeMove() then
        logMessage = "Stopped: " .. g_abortTurnTaken
    elseif #targetPairs > 0 and casterToken ~= nil then
        --casterToken is only set once castAbility was found non-nil, and the loop then breaks.
        ---@cast castAbility -nil
        --The battle cry was called before the squad moved (AnnounceSquadStrike).
        local symbols = {
            targetPairs = targetPairs,
        }

        self.Sleep(1)

        local targetsAdded = {}
        local targets = {}
        for _,pair in ipairs(targetPairs) do
            if not targetsAdded[pair.b] then
                local targetToken = dmhub.GetTokenById(pair.b)
                targets[#targets+1] = { token = targetToken }
                targetsAdded[pair.b] = true
            end
        end

        self:ExecuteAbility(casterToken, castAbility, targets, {symbols = symbols, sleep = 2.0, squadRays = rays})
        executed = true
        logMessage = string.format("Executed on %d targets", #targets)
    elseif #targetPairs > 0 then
        logMessage = "No surviving attacker could cast the signature ability"
    else
        logMessage = "Could not find any targets"
    end

    for _,ray in pairs(rays) do
        ray:DestroyLineOfSight()
    end

    if logMessage then
        self:LogMove(monsterType, "Minion Signature Ability", logMessage)
    end

    local finalTargets = {}
    for _,pair in ipairs(targetPairs) do
        finalTargets[#finalTargets+1] = {token = dmhub.GetTokenById(pair.b)}
    end
    self:LogDecision("MOVE FINISHED", {
        category = "Main Action",
        move = "Minion Signature Ability",
        ability = abilityName,
        targets = self.TargetsLogName(finalTargets),
        result = logMessage,
    })

    return executed or advanced
end

--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param scorefn? fun(targetToken: CharacterToken, edges: number|nil): number Value of striking targetToken with this many edges.
function MonsterAI:FindBestMoveToUseStrike(token, ability, scorefn)
    if scorefn ~= nil then
        --Memoise per target AND edge count: a target's edges change with the
        --square the monster strikes from, so the score can too.
        local scoreCache = {}
        local scoreInternal = scorefn
        scorefn = function(tok, edges)
            local key = tok.charid .. ":" .. tostring(edges)
            local score = scoreCache[key]
            if score == nil then
                score = scoreInternal(tok, edges)
                scoreCache[key] = score
            end
            return score
        end
    end
    local range = ability:GetRange(token.properties)
    local numTargets = ability:GetNumTargets(token)
    local bestScore = 0
    local bestMove = nil
    local bestTargets = nil
    local bestCost = nil
    for _,info in pairs(self.paths) do
        local destLoc = info.loc

        local targets = self:FindValidTargetsOfStrike(token, ability, destLoc, range)
        targets = self:SelectChargeTargets(token, ability, targets, numTargets,
            scorefn ~= nil and function(target) return scorefn(target.token, target.edges) end or nil, range)

        local score = math.min(numTargets, #targets)
        if scorefn ~= nil then
            score = 0
            table.sort(targets, function(a,b)
                return scorefn(a.token, a.edges) > scorefn(b.token, b.edges)
            end)
            for i=1,math.min(numTargets, #targets) do
                score = score + scorefn(targets[i].token, targets[i].edges)
            end
        else
            local maxEdges = nil
            for _,target in ipairs(targets) do
                if maxEdges == nil or target.edges > maxEdges then
                    maxEdges = target.edges
                end
            end

            score = score + (maxEdges or 0)*0.1
        end

        score = score - info.cost*0.001

        if score > bestScore then
            bestScore = score
            bestMove = destLoc
            bestTargets = targets
            bestCost = info.cost
        end
    end

    if bestMove ~= nil then
        local selectedTargets = {}
        for i=1,math.min(numTargets, #(bestTargets or {})) do
            --the loop runs zero times when bestTargets is nil.
            ---@cast bestTargets -nil
            selectedTargets[#selectedTargets+1] = bestTargets[i]
        end
        --Kept for the plan preview, which must show these targets rather than
        --guess its own (see FindAndExecuteMove).
        local strikePlans = self:try_get("_tmp_strikePlans")
        if strikePlans ~= nil then
            strikePlans[ability] = strikePlans[ability] or {}
            strikePlans[ability][bestMove.str] = selectedTargets
        end
        self:LogDecision("TARGET PLAN", {
            ability = ability.name,
            action = self.AbilityActionLogName(ability),
            score = bestScore,
            plan = string.format("move-to %s; movement-cost=%s; %s",
                self.LocLogName(bestMove), tostring(bestCost or 0),
                self.TargetScoresLogName(selectedTargets)),
            targets = self.TargetsLogName(selectedTargets),
            result = "legal strike plan",
        })
    else
        self:LogDecision("TARGET PLAN REJECTED", {
            ability = ability.name,
            action = self.AbilityActionLogName(ability),
            reason = "no reachable location has a legal strike target",
        })
    end

    return bestMove, bestScore
end

function MonsterAI:FindBestMoveToUseBurst(token, ability, scorefn)
    scorefn = scorefn or function() return 1 end
    local range = ability:GetRange(token.properties)
    local bestScore = nil
    local bestCost = nil
    local bestMove = nil
    local bestTargets = nil
    local allTokens = dmhub.allTokens
    local symbols = {mode = 1}
    for _,info in pairs(self.paths) do
        local score = 0
        local destLoc = info.loc
        local targets = {}

        self:ExecuteWithTheoreticalMovementLoc(token, destLoc, function()
            for _,targetToken in ipairs(allTokens) do
                if targetToken.valid and MonsterAI.TargetDistance(targetToken, token) <= range and ability:TargetPassesFilter(token, targetToken, symbols) then
                    score = score + scorefn(targetToken)
                    targets[#targets+1] = {token = targetToken}
                end
            end
        end)

        local cost = info.cost or 0
        if bestScore == nil or score > bestScore or (score == bestScore and cost < bestCost) then
            bestScore = score
            bestCost = cost
            bestMove = destLoc
            bestTargets = targets
        end
    end


    if bestMove ~= nil then
        self:LogDecision("TARGET PLAN", {
            ability = ability.name,
            action = self.AbilityActionLogName(ability),
            score = bestScore,
            plan = string.format("move-to %s; movement-cost=%s; burst",
                self.LocLogName(bestMove), tostring(bestCost or 0)),
            targets = self.TargetsLogName(bestTargets),
            result = "best burst plan",
        })
    else
        self:LogDecision("TARGET PLAN REJECTED", {
            ability = ability.name,
            action = self.AbilityActionLogName(ability),
            reason = "no reachable burst location",
        })
    end

    return bestMove, bestScore
end

-- Find the highest-scoring line area from a set of candidate endpoints.
-- Candidates can be tokens, locations, or tables containing targetLoc and an
-- optional locOverride. The latter supports placed lines whose origin differs
-- from the caster without making their candidate-generation rules generic.
function MonsterAI:FindBestLinePlan(token, ability, options)
    options = options or {}
    local candidates = options.candidates or self.enemyTokens or {}
    local scorefn = options.scorefn or function(target, candidate, symbols) return 1 end
    local symbols = options.symbols or {}
    local checklos = options.checklos
    if checklos == nil then
        checklos = true
    end

    local range = options.range or ability:GetRange(token.properties, symbols)
    local radius = options.radius or ability:GetRadius(token.properties, symbols)
    local best = nil

    for _,candidate in ipairs(candidates) do
        local targetLoc = candidate.targetLoc or candidate.loc or candidate
        local locOverride = candidate.locOverride or options.locOverride
        if targetLoc ~= nil and targetLoc.valid and targetLoc.isOnMap then
            local originLoc = locOverride or token.loc
            local area = dmhub.CalculateShape{
                shape = "line",
                targetPoint = token:PosAtLoc(targetLoc),
                token = token,
                range = range,
                radius = radius,
                locOverride = locOverride,
                checklos = checklos,
                altitude = originLoc.altitude * dmhub.unitsPerSquare,
            }

            local areaSymbols = {}
            for key,value in pairs(symbols) do
                areaSymbols[key] = value
            end
            areaSymbols.targetArea = area

            local targets = {}
            local score = 0
            for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
                if target.valid and ability:TargetPassesFilter(token, target, areaSymbols) then
                    targets[#targets+1] = {token = target}
                    score = score + (scorefn(target, candidate, areaSymbols) or 0)
                end
            end

            if best == nil or score > best.score then
                best = {
                    targetLoc = targetLoc,
                    locOverride = locOverride,
                    targets = targets,
                    numTargets = #targets,
                    score = score,
                    candidate = candidate,
                }
            end
        end
    end

    if options.logPlan ~= false and best ~= nil then
        self:LogDecision("TARGET PLAN", {
            ability = ability.name,
            action = self.AbilityActionLogName(ability),
            score = best.score,
            plan = string.format("line aimed at %s", self.LocLogName(best.targetLoc)),
            targets = self.TargetsLogName(best.targets),
            result = "best line plan",
        })
    elseif options.logPlan ~= false then
        self:LogDecision("TARGET PLAN REJECTED", {
            ability = ability.name,
            action = self.AbilityActionLogName(ability),
            reason = "no candidate line produced a legal area",
        })
    end

    return best
end

-- Synthesized moves are intentionally conservative. They are only considered
-- for fully automated offensive abilities whose targeting can be planned by
-- the generic AI without asking a player to make a semantic choice.
local g_synthesizedAbilityMinimumConfidence = 0.90
local g_synthesizedAbilitySupportedTargets = {
    target = true,
    all = true,
    cube = true,
    line = true,
}
local g_synthesizedAbilityExcludedCategories = {
    Malice = true,
    ["Malice Ability"] = true,
    Trigger = true,
    ["Triggered Ability"] = true,
    ["Villain Action"] = true,
}

local function SynthesizedAbilityKey(ability)
    return ability:GetID() or ability.name
end

local function SynthesizedMoveId(ability)
    return string.format("Synthesized: %s", ability.name)
end

local function TextDescribesDamage(text)
    if type(text) ~= "string" then
        return false
    end
    return string.find(string.lower(text), "%f[%a]damage%f[%A]") ~= nil
end

local function ResolveInvokedAbility(behavior)
    local abilityType = behavior:try_get("abilityType", "custom")
    if abilityType == "standard" then
        local abilities = dmhub.GetTable("standardAbilities") or {}
        return abilities[behavior:try_get("standardAbility", "")]
    end
    --Custom Ability's own ability, or a module-registered type's preview; nil for the rest.
    return behavior:HeldAbility(nil)
end

local function BehaviorAppliesHarmToTargets(behavior)
    local applyto = behavior:try_get("applyto", "targets")
    return applyto == "targets"
        or applyto == "enemies"
        or applyto == "original_targets"
        or applyto == "hit_targets"
        or applyto == "failed_save_targets"
        or applyto == "passed_save_targets"
end

local function SynthesizedHarmConfidence(ability, visited)
    visited = visited or {}
    if visited[ability] then
        return nil
    end
    visited[ability] = true

    --A mode view that dropped some of its source's behaviors (Shield Bash's "Target
    --Ally" mode leaves out the strike's damage) keeps the Strike keyword, so for
    --those only the behaviors it still has can show it does harm.
    if ability:HasKeyword("Strike") and not ability:try_get("_tmp_aiModeDroppedBehaviors", false) then
        return 0.99, "Strike keyword"
    end

    local bestConfidence = nil
    local bestReason = nil
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        local typeName = behavior.typeName
        local confidence = nil
        local reason = nil
        if typeName == "ActivatedAbilityDamageBehavior"
            and BehaviorAppliesHarmToTargets(behavior) then
            confidence = 0.97
            reason = "damage behavior"
        elseif typeName == "ActivatedAbilityPowerRollBehavior"
            and BehaviorAppliesHarmToTargets(behavior) then
            for _,tier in ipairs(behavior:try_get("tiers", {})) do
                if TextDescribesDamage(tier) then
                    confidence = 0.95
                    reason = "damaging power roll"
                    break
                end
            end
        elseif typeName == "ActivatedAbilityDrawSteelCommandBehavior"
            and BehaviorAppliesHarmToTargets(behavior)
            and TextDescribesDamage(behavior:try_get("rule", "")) then
            confidence = 0.93
            reason = "damage command"
        elseif typeName == "ActivatedAbilityInvokeAbilityBehavior" then
            local invokedAbility = ResolveInvokedAbility(behavior)
            local targeting = behavior:try_get("targeting", "prompt")
            if invokedAbility ~= nil and targeting ~= "self" then
                local invokedConfidence = SynthesizedHarmConfidence(invokedAbility, visited)
                if invokedConfidence ~= nil then
                    confidence = invokedConfidence - 0.03
                    reason = "damaging invoked ability"
                end
            end
        end

        if confidence ~= nil and (bestConfidence == nil or confidence > bestConfidence) then
            bestConfidence = confidence
            bestReason = reason
        end
    end

    return bestConfidence, bestReason
end

--- fallbackAnswers: true when a fallback answers any targeting prompt with no
--- registered handler (MonsterAI:HeroPromptFallback, for heroes the AI plays);
--- "monster" when the monster fallback answers the prompts it can
--- (MonsterAI.MonsterFallbackAnswers).
--- @param fallbackAnswers boolean|"monster"|nil
function MonsterAI:SynthesizedAbilityPromptsAreHandled(ability, visited, fallbackAnswers)
    visited = visited or {}
    if visited[ability] then
        return true
    end
    visited[ability] = true

    if ability:RequiresPromptWhenCast() then
        return false, "requires a cast-time choice"
    end

    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityInvokeAbilityBehavior" then
            --the monster fallback resolves the targets in the order listed
            --(MonsterAI.AnswerTargetChoiceForAI).
            if behavior:try_get("promptWhenResolving", false) and fallbackAnswers ~= "monster" then
                return false, "requires choosing invocation order"
            end
            --An AI hero's fallback answers a delegated choice that comes back to
            --this machine (an ally hero the AI plays); a choice another player or
            --the Director makes runs as usual there.
            if behavior:try_get("runOnController", false) and not fallbackAnswers then
                return false, "delegates an invoked ability to another controller"
            end

            local abilityType = behavior:try_get("abilityType", "custom")
            if abilityType == "named" or abilityType == "chooseClassAbility" then
                return false, "selects an invoked ability dynamically"
            end

            local invokedAbility = ResolveInvokedAbility(behavior)
            if invokedAbility == nil then
                return false, "has an unresolved invoked ability"
            end

            local targeting = behavior:try_get("targeting", "prompt")
            if targeting == "prompt" or targeting == "prompt_inherit" then
                local prompt = self.prompts[invokedAbility.name]
                --HandlePrompt answers a caster burst (`all`) itself: everyone it reaches.
                --The monster fallback answers only the shapes it knows.
                local answered = fallbackAnswers == true
                    or (fallbackAnswers == "monster" and MonsterAI.MonsterFallbackAnswers(invokedAbility))
                if prompt == nil and invokedAbility.targetType ~= "all" and not answered then
                    return false, string.format("has no AI prompt handler for %s", invokedAbility.name)
                end
            end

            --A handler flagged resolvesInvokedAbility carries out the invoked
            --ability itself, so the invoked ability's own prompts never come up.
            local resolvedByPrompt = false
            if targeting == "prompt" or targeting == "prompt_inherit" then
                local prompt = self.prompts[invokedAbility.name]
                resolvedByPrompt = prompt ~= nil and prompt.resolvesInvokedAbility == true
            end
            --An ability chooser ("make a signature strike") asks which ability to
            --use; an AI hero's fallback answers with the ability and its target,
            --so the chooser's own prompt never comes up.
            if not resolvedByPrompt and fallbackAnswers == true then
                for _,invokedBehavior in ipairs(invokedAbility:try_get("behaviors", {})) do
                    if invokedBehavior.typeName == "ActivatedAbilityAugmentedAbilityBehavior" then
                        resolvedByPrompt = true
                    end
                end
            end
            if not resolvedByPrompt then
                local handled, reason = self:SynthesizedAbilityPromptsAreHandled(invokedAbility, visited, fallbackAnswers)
                if not handled then
                    return false, reason
                end
            end
        end
    end

    return true
end


--Monster prompt fallback -----------------------------------------------------------
--A monster's ability can raise a prompt no band registered a handler for: the grab
--after a strike, "an ally regains Stamina", the square a teleport lands on. With no
--Director such a prompt was skipped, and with one it waited for them. Instead the AI
--answers it with a plain policy: healing goes to the most hurt ally, help (a free
--strike, a shift) to allies next to an enemy, anything else at enemies, and the
--caster's own relocation to a square it can strike from. Registered handlers still
--come first. Set MonsterAI.monsterPromptFallback = false to turn it off.
MonsterAI.monsterPromptFallback = true

--- True when the fallback answers this creature's prompts: a creature the AI plays
--- as a monster (not a hero, not an object). Heroes the AI plays have their own
--- fallback (HeroPromptFallback).
--- @param token CharacterToken|nil
--- @return boolean
function MonsterAI.UsesMonsterPromptFallback(token)
    if MonsterAI.monsterPromptFallback ~= true or token == nil or token.properties == nil
        or token.playerControlled == true or token.isObject == true then
        return false
    end
    --A hero the Director holds (pregens on a party of their own are not
    --playerControlled) is still the Director's to decide for, not a monster's.
    return not token.properties:IsHero()
end

--Does the ability restore Stamina? Then it goes to the ally most in need of it.
local function PromptAbilityHeals(ability)
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityHealBehavior" then
            return true
        end
    end
    return false
end

--Abilities that help allies say so in their names ("Ally Shift", "2 Allies Free
--Strike vs Targets"); the data has no other mark for "this goes to a friend".
local function PromptAbilityNamesAllies(ability)
    local name = string.lower(ability.name or "")
    return string.find(name, "all[yi]") ~= nil or string.find(name, "friend") ~= nil
end

--The relocation behavior of an ability that puts its caster on a chosen square.
local function PromptSelfRelocation(ability)
    if ability.targetType ~= "emptyspace" and ability.targetType ~= "anyspace" then
        return nil
    end
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityRelocateCreatureBehavior" then
            return behavior
        end
    end
    return nil
end

--Share of its Stamina a creature has lost (0 healthy .. 1 at 0 or below).
local function StaminaLost(token)
    local props = token.properties
    local current, maximum = 0, 1
    pcall(function()
        current = props:CurrentHitpoints()
        maximum = math.max(1, props:MaxHitpoints())
    end)
    return math.max(0, math.min(1, 1 - current/maximum))
end

--- The square a creature should take when one of its abilities moves it to a
--- square of its choice (a teleport, a shift inside an ability): one it can strike
--- from. A melee creature wants to end next to an enemy, a ranged one within 5
--- squares of an enemy and next to none. Never its own square; nil when no other
--- square suits it better than where it stands.
--- @param casterToken CharacterToken
--- @param ability ActivatedAbility the relocation being cast
--- @param relocation ActivatedAbilityRelocateCreatureBehavior
--- @param symbols table|nil
--- @return Loc|nil
function MonsterAI:BestRelocationSquare(casterToken, ability, relocation, symbols)
    local range = tonumber(ability:GetRange(casterToken.properties, symbols)) or 1
    if range <= 0 then
        return nil
    end
    local movementType = relocation:try_get("movementType", "teleport")
    local candidates = {}
    if movementType == "teleport" or movementType == "relocate" then
        candidates = casterToken:GetLocsWithinRadius(math.min(range, 20)) or {}
    else
        local flags = movementType == "shift" and {"shift"} or nil
        for _,info in pairs(casterToken:CalculatePathfindingArea(range*10, flags) or {}) do
            candidates[#candidates+1] = info.loc
        end
    end

    local enemies = {}
    for _,token in ipairs(dmhub.allTokens) do
        if MonsterAI.TokenIsLiveCombatant(token) and not token:IsFriend(casterToken) then
            enemies[#enemies+1] = token
        end
    end
    if #enemies == 0 then
        return nil
    end

    local reach = MonsterAI.SignatureReach(casterToken)
    local ranged = reach == "ranged"
    local predicate = ability:TargetLocPassesFilterPredicate(casterToken, symbols or {}) or function(_) return true end
    local here = casterToken.loc

    --How well a square suits the caster's next strike: higher is better.
    local function SquareScore(loc)
        local nearest = nil
        local adjacent = 0
        for _,enemy in ipairs(enemies) do
            local distance = self:TargetDistanceFromLoc(casterToken, enemy, loc)
            if distance ~= nil then
                if nearest == nil or distance < nearest then
                    nearest = distance
                end
                if distance <= 1 then
                    adjacent = adjacent + 1
                end
            end
        end
        if nearest == nil then
            return nil
        end
        local score
        if ranged then
            score = (nearest <= 5 and 1 or -nearest*0.1) - adjacent*0.5
        else
            score = nearest <= 1 and 1 or -nearest*0.1
        end
        --a fall of 2 squares or more is a step to avoid.
        if here.altitude - loc.altitude >= 2 then
            score = score - MonsterAI.shiftDropPenalty
        end
        return score
    end

    local stay = SquareScore(here) or -999
    local hereKey = here.xyfloorOnly.str
    local best, bestScore = nil, stay
    for _,loc in ipairs(candidates) do
        if loc.xyfloorOnly.str ~= hereKey and predicate(loc)
            and not self:MovementLocOverlapsCreature(casterToken, loc) then
            local score = SquareScore(loc)
            if score ~= nil then
                --prefer the shorter move between equal squares.
                score = score - here:DistanceInTiles(loc)*0.001
                if score > bestScore + 0.0001 then
                    best, bestScore = loc, score
                end
            end
        end
    end
    return best
end

--- True when MonsterPromptFallback can answer a prompt for this invoked ability:
--- a self ability, a creature target, or the caster's own relocation.
--- @param ability ActivatedAbility
--- @return boolean
function MonsterAI.MonsterFallbackAnswers(ability)
    if MonsterAI.monsterPromptFallback ~= true then
        return false
    end
    --an ability chooser ("make a free strike or a signature strike") needs its own handler.
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityAugmentedAbilityBehavior" then
            return false
        end
    end
    local targetType = ability.targetType
    return targetType == "self" or targetType == "target" or PromptSelfRelocation(ability) ~= nil
end

--- Answer a monster's prompt that no registered handler answered (see "Monster
--- prompt fallback" above). Returns "inherit" with the answer put on options,
--- "skip" to turn the offer down, or nil to leave it to the Director.
--- @return string|nil
function MonsterAI:MonsterPromptFallback(invokerToken, casterToken, abilityClone, symbols, options)
    local function Resolved(prompt, targets)
        self:LogDecision("PROMPT RESOLVED", {
            ability = abilityClone.name,
            prompt = prompt,
            targets = targets ~= nil and self.TargetsLogName(targets) or nil,
            result = "automatic (monster fallback)",
        })
        return "inherit"
    end
    local function Declined(prompt, reason)
        self:LogDecision("PROMPT DECLINED", {ability = abilityClone.name, prompt = prompt, reason = reason})
        return "skip"
    end

    if not MonsterAI.MonsterFallbackAnswers(abilityClone) then
        return nil
    end
    local targetType = abilityClone.targetType
    if targetType == "self" then
        --Name the caster: "inherit" alone keeps an earlier answer's targets on the
        --cast (Shadow Cloak's shift square), and the effect then has no creature.
        local targets = {{token = casterToken}}
        MonsterAI.ApplyPromptAnswer(options, {targets = targets})
        return Resolved("monster self", targets)
    end

    --the caster moves itself to a square of its choice.
    local relocation = PromptSelfRelocation(abilityClone)
    if relocation ~= nil then
        local loc = self:BestRelocationSquare(casterToken, abilityClone, relocation, symbols)
        if loc == nil then
            return Declined("monster relocation", "no square suits it better than where it stands")
        end
        MonsterAI.ApplyPromptAnswer(options, {targets = {{loc = loc}}})
        self:LogDecision("PROMPT RESOLVED", {
            ability = abilityClone.name,
            prompt = "monster relocation",
            loc = MonsterAI.LocLogName(loc),
            result = "automatic (monster fallback)",
        })
        return "inherit"
    end

    local heals = PromptAbilityHeals(abilityClone)
    local helps = heals or PromptAbilityNamesAllies(abilityClone)
    local range = tonumber(abilityClone:GetRange(casterToken.properties, symbols)) or 1
    local source = abilityClone:GetRangeSource(casterToken)
    local picks = {}
    for _,token in ipairs(dmhub.allTokens) do
        if MonsterAI.TokenIsLiveCombatant(token)
            and MonsterAI.TargetDistance(source, token) <= range
            and abilityClone:TargetPassesFilter(casterToken, token, symbols) then
            local friend = token.charid == casterToken.charid or token:IsFriend(casterToken)
            if friend == helps then
                local value
                if heals then
                    value = StaminaLost(token)
                elseif helps then
                    --an ally next to an enemy can use the free strike or shift it gets.
                    local nearEnemy = 0
                    for _,other in ipairs(dmhub.allTokens) do
                        if MonsterAI.TokenIsLiveCombatant(other) and not other:IsFriend(casterToken)
                            and MonsterAI.TargetDistance(token, other) <= 1 then
                            nearEnemy = 1
                            break
                        end
                    end
                    value = nearEnemy + StaminaLost(token)*0.1
                else
                    --enemies: the most worn down first, then the nearest.
                    value = StaminaLost(token) - MonsterAI.TargetDistance(source, token)*0.01
                end
                picks[#picks+1] = {token = token, value = value}
            end
        end
    end
    if heals then
        --a heal that would restore nothing is turned down.
        picks = table.filter(picks, function(pick) return pick.value > 0 end)
    end
    if #picks == 0 then
        return Declined("monster fallback",
            helps and "no ally in range needs it" or "no enemy in range passes its filter")
    end
    table.sort(picks, function(a, b) return a.value > b.value end)

    local count = math.max(1, tonumber(abilityClone:GetNumTargets(casterToken, symbols)) or 1)
    local targets = {}
    for i=1,math.min(count, #picks) do
        targets[#targets+1] = {token = picks[i].token}
    end
    MonsterAI.ApplyPromptAnswer(options, {targets = targets})
    return Resolved(heals and "monster heal" or helps and "monster ally help" or "monster target", targets)
end

--- Answer a "choose the next target" prompt for a cast whose caster the AI plays
--- (an Invoke Ability or Power Table Effect with "Prompt When Resolving", the
--- action bar's chooseTargetToken): resolve the candidates in the order listed.
--- Returns true when it answered.
--- @param options {sourceToken: CharacterToken|nil, targets: CharacterToken[]|nil, prompt: string|nil, choose: fun(token: CharacterToken), cancel: fun()|nil}
--- @return boolean
function MonsterAI.AnswerTargetChoiceForAI(options)
    local caster = options.sourceToken
    if caster == nil or not AIRunningHere()
        or not (MonsterAI.UsesMonsterPromptFallback(caster) or MonsterAI.IsAIHero(caster)) then
        return false
    end
    for _,token in ipairs(options.targets or {}) do
        if token ~= nil and token.valid and not token.despawned then
            printf("AI:: TARGET ORDER caster=%s next=%s prompt=%s", tostring(caster.name),
                tostring(token.name), tostring(options.prompt))
            options.choose(token)
            return true
        end
    end
    if options.cancel ~= nil then
        options.cancel()
    end
    return true
end


--Modes -----------------------------------------------------------------------------
--An ability with modes ("Normal" or "2 Malice", Shield Bash's enemy or ally,
--Haymaker's variation) asks the caster for a mode when cast, so the generic AI
--cannot plan it whole. Instead each mode becomes its own planning view: a copy
--with only that mode's behaviors (or the mode's own variation ability), its cost
--worked out for that mode, and no mode prompt. The planner scores the views like
--any other ability, and MonsterAI:ExecuteAbility casts a view as its source
--ability in that mode (symbols.mode). Used for monsters and AI heroes alike.

--- Planning views per source ability, rebuilt when the source changes (a new
--- GetActivatedAbilities list). Weak keys: they go with their abilities.
local g_modeViews = setmetatable({}, {__mode = "k"})

--- True when casting the ability asks for a mode: Multiple Modes or
--- Variations, with two or more modes. A planning view never does.
--- @param ability ActivatedAbility
--- @return boolean
function MonsterAI.HasCastModes(ability)
    local multipleModes = ability.multipleModes
    if multipleModes ~= true and multipleModes ~= "variations" then
        return false
    end
    local modeList = ability:try_get("modeList")
    return modeList ~= nil and #modeList >= 2 and ability:try_get("_tmp_aiModeSource") == nil
end

--Malice a mode spends through an "expend" Replenish behavior rather than the
--ability's cost (Thorn Dragon's Spinous Tail Swing, Trickshot's Trick Crossbow).
--The cost check never sees it, so the planner adds it to the view's Malice cost.
local function ModeExpendedMalice(token, behaviors)
    local total = 0
    for _,behavior in ipairs(behaviors) do
        if behavior.typeName == "ActivatedAbilityReplenishBehavior"
            and behavior:try_get("mode") == "expend"
            and behavior:try_get("resourceid") == CharacterResource.maliceResourceId then
            local quantity = behavior:try_get("quantity", "0")
            local amount = tonumber(quantity)
            if amount == nil then
                pcall(function()
                    amount = tonumber(ExecuteGoblinScript(quantity, token.properties:LookupSymbol{}, 0,
                        "AI mode Malice"))
                end)
            end
            total = total + (amount or 0)
        end
    end
    return total
end

--- The planning view of one mode of a multi-mode ability.
--- @param token CharacterToken
--- @param source ActivatedAbility
--- @param mode integer
--- @return ActivatedAbility
local function BuildModeView(token, source, mode)
    local entry = source.modeList[mode]
    local view
    if entry.hasAbility and entry.variation ~= nil then
        view = DeepCopy(source:SwitchModes(mode))
    else
        view = DeepCopy(source)
    end
    view._tmp_temporaryClone = true
    --a variation is rated by its parent ability (the editor rates the whole
    --ability), so one with no rating of its own takes the parent's.
    if view:try_get("implementation") == nil and source:try_get("implementation") ~= nil then
        view.implementation = source.implementation
    end
    view.multipleModes = false
    view.modeList = nil
    --only the behaviors the cast runs in this mode (ActivatedAbilityBehavior:SkippedInMode).
    local allBehaviors = view:try_get("behaviors", {})
    local behaviors = {}
    for _,behavior in ipairs(allBehaviors) do
        local selected = behavior:try_get("modesSelected")
        if selected == nil or #selected == 0 or table.contains(selected, mode) then
            behaviors[#behaviors+1] = behavior
        end
    end
    view.behaviors = behaviors
    view._tmp_aiModeDroppedBehaviors = #behaviors < #allBehaviors
    view._tmp_aiModeMaliceExpend = ModeExpendedMalice(token, behaviors)
    --a cost written per mode ("3 when Mode = 2 else 0") is fixed to this mode's.
    if type(source:try_get("resourceNumber")) == "string" then
        local ok, n = pcall(function()
            return ExecuteGoblinScript(source.resourceNumber, token.properties:LookupSymbol{mode = mode}, 0,
                "AI mode cost for " .. source.name)
        end)
        if ok and tonumber(n) ~= nil then
            view.resourceNumber = tostring(n)
        end
    end
    view._tmp_aiMode = mode
    view._tmp_aiModeSource = source
    view._tmp_aiModeName = entry.text
    return view
end

--- The planning views of every mode of an ability with cast modes, indexed by
--- mode, whether or not the caster can use each mode now; nil for an ability
--- without modes. A mode whose view fails to build has no entry.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @return nil|table<integer, ActivatedAbility>
function MonsterAI.ModeViews(token, ability)
    if not MonsterAI.HasCastModes(ability) then
        return nil
    end
    local views = g_modeViews[ability]
    if views == nil then
        views = {}
        for mode=1,#ability.modeList do
            local ok, view = pcall(BuildModeView, token, ability, mode)
            if ok then
                views[mode] = view
            end
        end
        g_modeViews[ability] = views
    end
    return views
end

--- abilities with every multi-mode ability replaced by a planning view per mode
--- the creature can use now (the mode's caster condition passes and it can pay
--- for it). Others pass through unchanged.
--- @param token CharacterToken
--- @param abilities ActivatedAbility[]
--- @return ActivatedAbility[]
function MonsterAI.ExpandModes(token, abilities)
    local result = {}
    for _,ability in ipairs(abilities) do
        local views = MonsterAI.ModeViews(token, ability)
        if views == nil then
            result[#result+1] = ability
        else
            for mode=1,#ability.modeList do
                local view = views[mode]
                if view ~= nil then
                    local available = false
                    pcall(function()
                        available = ability:ModeAvailableForTarget(token, nil, mode)
                            and ability:CanAfford(token, {mode = mode})
                    end)
                    if available then
                        result[#result+1] = view
                    end
                end
            end
        end
    end
    return result
end

--- The generic AI's profile for an ability, trying each mode of a multi-mode
--- ability when it has modes: the first mode with the highest confidence wins.
--- Returns profile, reason (when nil) and the winning mode's name. For reports
--- (the bestiary assessment, the analysis panel); the planner itself scores
--- every mode view the creature can use now.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param options? {ignoreImplementation: boolean}
--- @return table|nil profile
--- @return string|nil reason
--- @return string|nil modeName
function MonsterAI:GetSynthesizedProfileAnyMode(token, ability, options)
    local views = MonsterAI.ModeViews(token, ability)
    if views == nil then
        local profile, reason = self:GetSynthesizedAbilityProfile(token, ability, options)
        return profile, reason, nil
    end
    local best, bestName, firstReason = nil, nil, nil
    for mode=1,#ability.modeList do
        local view = views[mode]
        if view ~= nil then
            local profile, reason = self:GetSynthesizedAbilityProfile(token, view, options)
            if profile ~= nil then
                if best == nil or profile.confidence > best.confidence then
                    best = profile
                    bestName = view:try_get("_tmp_aiModeName")
                end
            elseif firstReason == nil then
                firstReason = reason
            end
        end
    end
    if best == nil then
        return nil, firstReason or "requires a cast-time choice", nil
    end
    return best, nil, bestName
end


--- options.ignoreImplementation skips the Gold-automation check, so the
--- bestiary assessment (MonsterAISupport.lua) can tell when automation is the
--- only thing keeping an ability from the generic AI.
--- @param options? {ignoreImplementation: boolean}
function MonsterAI:GetSynthesizedAbilityProfile(token, ability, options)
    local ignoreImplementation = options ~= nil and options.ignoreImplementation
    if not ignoreImplementation
        and ability:try_get("implementation", gui.ImplementationStatus.Unimplemented) < gui.ImplementationStatus.Gold then
        return nil, "is not fully automated"
    end
    if #ability:try_get("behaviors", {}) == 0 then
        return nil, "has no automated behaviors"
    end
    if not ability:IsDirectlyCastable() then
        return nil, "must synthesize its own sub-abilities"
    end
    if not g_synthesizedAbilitySupportedTargets[ability.targetType] then
        return nil, string.format("uses unsupported target type %s", tostring(ability.targetType))
    end
    if g_synthesizedAbilityExcludedCategories[ability.categorization] then
        return nil, string.format("is a %s", ability.categorization)
    end
    if ability:try_get("villainAction") ~= nil then
        return nil, "is a villain action"
    end

    local actionResource = ability:ActionResource()
    if actionResource == CharacterResource.triggerResourceId then
        return nil, "uses the triggered-action resource"
    elseif actionResource == CharacterResource.villainActionId then
        return nil, "uses the villain-action resource"
    end

    local fallbackAnswers = nil
    if token ~= nil and MonsterAI.IsAIHero(token) then
        fallbackAnswers = true
    elseif MonsterAI.UsesMonsterPromptFallback(token) then
        fallbackAnswers = "monster"
    end
    local promptsHandled, promptReason = self:SynthesizedAbilityPromptsAreHandled(ability, nil, fallbackAnswers)
    if not promptsHandled then
        return nil, promptReason
    end

    local confidence, reason = SynthesizedHarmConfidence(ability)
    if confidence == nil then
        return nil, "has no confidently harmful effect"
    end
    if ability.targetType ~= "target" then
        confidence = confidence - 0.02
    end
    if confidence < g_synthesizedAbilityMinimumConfidence then
        return nil, string.format("effect confidence %.2f is below threshold", confidence)
    end

    return {
        actionResource = actionResource,
        confidence = confidence,
        reason = reason,
        targetType = ability.targetType,
    }
end


function MonsterAI:GetClaimedAbilityNames(token)
    local result = {}
    for _,move in pairs(self.moves) do
        -- Disabled custom moves still claim their abilities. Otherwise disabling
        -- a handcrafted behavior would unexpectedly turn the ability back on
        -- through the fallback.
        if self.MoveMatchesMonster(token, move, true) then
            for _,abilityName in ipairs(move.abilities or {}) do
                result[abilityName] = true
            end
        end
    end
    return result
end


--The default target scores lean slightly toward the enemy with the most
--Stamina left, so monsters spread damage instead of focusing down a hero who
--is nearly out. It is current Stamina (temporary Stamina included), not a
--fraction of the maximum, so a full-health tank outranks a full-health
--squishy hero. The bonus grows targetStaminaBiasPerPoint per Stamina and stops
--at targetStaminaBiasMax, which is two edges' worth.
MonsterAI.targetStaminaBiasPerPoint = 0.004
MonsterAI.targetStaminaBiasMax = 0.2

---@param target CharacterToken
---@return number
function MonsterAI.TargetStaminaBias(target)
    if target.isObject or target.properties == nil then
        return 0
    end
    local stamina = math.max(0, target.properties:CurrentHitpoints())
    return math.min(MonsterAI.targetStaminaBiasMax,
        stamina*MonsterAI.targetStaminaBiasPerPoint)
end

--Casual Mode: monsters spare heroes ------------------------------------------
--In an Encounter of the Week game on Casual, a monster's strike that could kill
--a hero is worth casualKillFactor of its usual value, and one likely to drop a
--hero to 0 Stamina or below (dying) casualDyingFactor. Both stay positive: with
--nothing better the monster still makes the strike. Three places use it:
--  * each strike target's edges (FindValidTargetsOfStrike), so every planner
--    and every band's target ranking prefers a safer hero;
--  * a registered or synthesized move's score, when its plan still has to
--    strike such a hero (CasualMoveScore), so another move can win;
--  * a minion squad's target choice, counting the extra free strike damage of
--    each squad-mate already on that hero (CasualSquadPenalty).
--"Could kill": the best tier's damage plus casualKillMargin takes the hero to
--its death threshold (KillThresholdStamina: minus half its max Stamina).
--"Dying": the average hit takes it to 0 or below. A hero already dying is
--never demoted for that, only for a hit that could kill it.
MonsterAI.casualKillFactor = 0.2
MonsterAI.casualDyingFactor = 0.6
MonsterAI.casualKillMargin = 2
--Squad assignment costs (lower is better; each squad-mate already on a target
--adds 10000, at most 3 per target, 6 for two-strike minions). A Winded hero
--(Stamina at or below half) costs more than any pile-up, so minions stack on
--a hero who is not Winded rather than hit one who is. A hit that would drop a
--hero to dying costs more than that, and one that could kill more still.
--None forbids the hit when nothing else is left.
MonsterAI.casualSquadWindedPenalty = 100000
MonsterAI.casualSquadDyingPenalty = 1000000
MonsterAI.casualSquadKillPenalty = 10000000

--Tier weights for an average roll: tier 2 is the most common result.
local g_casualTierWeights = {0.3, 0.45, 0.25}
local g_casualCharacteristicLetters = {M = "mgt", A = "agl", R = "rea", I = "inu", P = "prs"}

--- True when Casual Mode is in force (an EotW game or authoring test on
--- Casual). EncounterOfTheWeek loads after this mod, so look it up when asked.
--- @return boolean
function MonsterAI.CasualInForce()
    local eotw = rawget(_G, "EncounterOfTheWeekGame")
    local result = false
    if eotw ~= nil then
        pcall(function()
            result = eotw.CasualInForce ~= nil and eotw.CasualInForce() == true
        end)
    end
    return result
end

--- True when this attacker spares heroes: Casual is in force and it is a
--- monster (not a hero, nor a hero the Hero AI plays). Casual is read once
--- per MonsterAI (one turn).
--- @param token CharacterToken
--- @return boolean
function MonsterAI:CasualSparesHeroes(token)
    local inForce = self:try_get("_tmp_casualInForce")
    if inForce == nil then
        inForce = MonsterAI.CasualInForce()
        self._tmp_casualInForce = inForce
    end
    if not inForce or token == nil or token.properties == nil or MonsterAI.IsAIHero(token) then
        return false
    end
    local isHero = false
    pcall(function() isHero = token.properties:IsHero() end)
    return not isHero
end

--Damage a tier text deals: "7 damage", "5 fire damage; M<1 bleeding",
--"push 2; 4 damage", "2 + M damage" (the best characteristic named is added).
--nil when the text deals no damage.
local function CasualTierDamage(props, text)
    if type(text) ~= "string" then
        return nil
    end
    local damagePart = string.match(text, "^(.-)damage")
    if damagePart == nil then
        return nil
    end
    --only the clause that deals the damage ("push 2; 5 damage").
    damagePart = string.match(damagePart, "([^;]*)$") or damagePart
    local total = nil
    for number in string.gmatch(damagePart, "%d+") do
        total = (total or 0) + (tonumber(number) or 0)
    end
    local best = nil
    for letter in string.gmatch(damagePart, "%f[%a](%u)%f[%A]") do
        local attrid = g_casualCharacteristicLetters[letter]
        if attrid ~= nil then
            local value = nil
            pcall(function() value = props:GetAttribute(attrid):Modifier() end)
            if type(value) == "number" and (best == nil or value > best) then
                best = value
            end
        end
    end
    if total == nil and best == nil then
        return nil
    end
    return (total or 0) + (best or 0)
end

--- Damage of one hit of a strike for this caster: {best = tier 3, average =
--- weighted toward tier 2}. A free strike is its flat free strike damage.
--- nil when the damage is not known (no damage tiers).
--- @param casterToken CharacterToken
--- @param ability ActivatedAbility
--- @return {best: number, average: number}|nil
function MonsterAI.CasualStrikeDamage(casterToken, ability)
    local strike = MonsterAI.StrikeTierDamages(casterToken, ability)
    if strike == nil then
        return nil
    end
    local best = 0
    local average = 0
    for i=1,3 do
        best = math.max(best, strike.damages[i])
        average = average + strike.damages[i]*g_casualTierWeights[i]
    end
    return {best = best, average = average}
end

local g_characteristicNames = {might = "mgt", agility = "agl", reason = "rea", intuition = "inu", presence = "prs"}

--- The damage of each tier of a strike for this caster, {d1, d2, d3}, and the
--- flat bonus its power roll adds to 2d10: the best characteristic its roll
--- names ("2d10 + Might"), else a plain number ("2d10 + 2"). A free strike
--- deals its flat free strike damage with no roll (`rolled` false). nil when
--- the damage is not known (no damage tiers).
--- @param casterToken CharacterToken
--- @param ability ActivatedAbility
--- @return {damages: number[], bonus: number, rolled: boolean}|nil
function MonsterAI.StrikeTierDamages(casterToken, ability)
    local props = casterToken.properties
    if ability.name == "Melee Free Strike" or ability.name == "Ranged Free Strike" then
        local flat = nil
        pcall(function() flat = props:OpportunityAttack() end)
        if type(flat) == "number" and flat > 0 then
            return {damages = {flat, flat, flat}, bonus = 0, rolled = false}
        end
        return nil
    end
    local candidates = {ability}
    local meleeVariation = ability:try_get("meleeVariation")
    if meleeVariation ~= nil then
        candidates[#candidates+1] = meleeVariation
    end
    for _,candidate in ipairs(candidates) do
        for _,behavior in ipairs(candidate.behaviors or {}) do
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                local tiers = behavior:try_get("tiers") or {}
                local damages = {}
                local any = false
                for i=1,3 do
                    damages[i] = CasualTierDamage(props, tiers[i])
                    any = any or damages[i] ~= nil
                end
                if any then
                    for i=1,3 do
                        damages[i] = damages[i] or 0
                    end
                    local roll = string.lower(tostring(behavior:try_get("roll") or ""))
                    local bonus = nil
                    for word in string.gmatch(roll, "%a+") do
                        local attrid = g_characteristicNames[word]
                        if attrid ~= nil then
                            local value = nil
                            pcall(function() value = props:GetAttribute(attrid):Modifier() end)
                            if type(value) == "number" and (bonus == nil or value > bonus) then
                                bonus = value
                            end
                        end
                    end
                    bonus = bonus or tonumber(string.match(roll, "2d10%s*%+%s*(%d+)")) or 0
                    return {damages = damages, bonus = bonus, rolled = true}
                end
            end
        end
    end
    return nil
end

--Probability of each tier for 2d10 + bonus with net edges (one edge +2, two
--or more a tier up; banes likewise). A natural 19 or 20 is always tier 3.
--The same rule as HeroAI.TierOdds (Hero AI loads after this mod). Memoized.
local g_tierOdds = {}

--- @param bonus number
--- @param edges? number net edges (negative for banes)
--- @return number[] {p1, p2, p3}
function MonsterAI.PowerRollTierOdds(bonus, edges)
    edges = math.max(-2, math.min(2, math.floor(edges or 0)))
    bonus = math.floor(bonus or 0)
    local key = bonus*10 + edges
    local cached = g_tierOdds[key]
    if cached ~= nil then
        return cached
    end
    local counts = {0, 0, 0}
    local flat = bonus + (edges == 1 and 2 or 0) + (edges == -1 and -2 or 0)
    for a=1,10 do
        for b=1,10 do
            local total = a + b + flat
            local tier = total <= 11 and 1 or (total <= 16 and 2 or 3)
            if edges >= 2 then
                tier = math.min(3, tier + 1)
            elseif edges <= -2 then
                tier = math.max(1, tier - 1)
            end
            if a + b >= 19 then
                tier = 3
            end
            counts[tier] = counts[tier] + 1
        end
    end
    local result = {counts[1]/100, counts[2]/100, counts[3]/100}
    g_tierOdds[key] = result
    return result
end

--- The chances one hit of a strike sends this hero to dying (from above 0 to
--- 0 or below, but not dead) and kills it (to its death threshold,
--- KillThresholdStamina: minus half its max Stamina). extraDamage is added to
--- every tier (a minion squad's other attackers). 0, 0 for a target that is
--- not a hero, an ability that is not a strike, or unknown damage. Net edges
--- are taken as 0: the real ones are not known while planning.
--- @param casterToken CharacterToken
--- @param target CharacterToken
--- @param ability ActivatedAbility
--- @param extraDamage? number
--- @return number dyingChance, number killChance
function MonsterAI.HeroStrikeOdds(casterToken, target, ability, extraDamage)
    if target == nil or target.isObject or target.properties == nil then
        return 0, 0
    end
    local isHero = false
    pcall(function() isHero = target.properties:IsHero() end)
    if not isHero or not MonsterAI.CasualIsStrike(ability) then
        return 0, 0
    end
    local strike = MonsterAI.StrikeTierDamages(casterToken, ability)
    if strike == nil then
        return 0, 0
    end
    local odds = strike.rolled and MonsterAI.PowerRollTierOdds(strike.bonus, 0) or {0, 0, 1}
    local props = target.properties
    local stamina = props:CurrentHitpoints()
    local temporary = 0
    pcall(function() temporary = props:TemporaryHitpoints() or 0 end)
    local killAt = 0
    pcall(function() killAt = props:KillThresholdStamina() end)
    local dying, kill = 0, 0
    for i=1,3 do
        local after = stamina + temporary - (strike.damages[i] + (extraDamage or 0))
        if after <= killAt then
            kill = kill + odds[i]
        elseif after <= 0 and stamina > 0 then
            dying = dying + odds[i]
        end
    end
    return dying, kill
end

--- A strike ability, as Casual Mode counts them: the Strike keyword or a
--- free strike.
--- @param ability ActivatedAbility
--- @return boolean
function MonsterAI.CasualIsStrike(ability)
    return ability.name == "Melee Free Strike" or ability.name == "Ranged Free Strike"
        or ability:HasKeyword("Strike")
end

--- How much Casual Mode lowers striking this target with this ability: 1 when
--- safe, casualDyingFactor when the average hit likely drops a hero to dying,
--- casualKillFactor when the best hit could kill one. extraDamage is added to
--- the hit (a minion squad's other attackers). The second return names why.
--- Does not check that Casual is in force: see CasualSparesHeroes.
--- @param casterToken CharacterToken
--- @param target CharacterToken
--- @param ability ActivatedAbility
--- @param extraDamage? number
--- @return number factor, string|nil reason
function MonsterAI.CasualTargetFactor(casterToken, target, ability, extraDamage)
    if target == nil or target.isObject or target.properties == nil then
        return 1, nil
    end
    local isHero = false
    pcall(function() isHero = target.properties:IsHero() end)
    if not isHero or not MonsterAI.CasualIsStrike(ability) then
        return 1, nil
    end
    local damage = MonsterAI.CasualStrikeDamage(casterToken, ability)
    if damage == nil then
        return 1, nil
    end
    local extra = extraDamage or 0
    local props = target.properties
    local stamina = props:CurrentHitpoints()
    --temporary Stamina is lost first, so it shields the hero.
    local temporary = 0
    pcall(function() temporary = props:TemporaryHitpoints() or 0 end)
    local killAt = 0
    pcall(function() killAt = props:KillThresholdStamina() end)
    local best = damage.best + extra + MonsterAI.casualKillMargin
    if stamina + temporary - best <= killAt then
        return MonsterAI.casualKillFactor, "could kill"
    end
    --a hero already dying passes the dying check.
    if stamina > 0 and stamina + temporary - (damage.average + extra) <= 0 then
        return MonsterAI.casualDyingFactor, "would drop to dying"
    end
    return 1, nil
end

--- The edges to add to a strike target so its score (1 + 0.1 per edge) is
--- multiplied by its Casual factor, and the reason; 0 when unchanged. Minions
--- are left to the squad planner, which counts the whole squad's damage.
--- @param token CharacterToken the striker
--- @param enemy CharacterToken
--- @param ability ActivatedAbility
--- @param edges number the target's edges so far
--- @return number, string|nil
function MonsterAI:CasualTargetEdges(token, enemy, ability, edges)
    --known to be off this turn (CasualSparesHeroes caches it): skip the memo.
    if token.properties.minion or self:try_get("_tmp_casualInForce") == false then
        return 0, nil
    end
    --asked per square and enemy; the answer holds until the AI acts.
    local memo = self:PlanningMemo()
    local cache = memo.casualFactors
    if cache == nil then
        cache = {}
        memo.casualFactors = cache
    end
    local byAbility = cache[ability]
    if byAbility == nil then
        byAbility = {}
        cache[ability] = byAbility
    end
    local key = token.charid .. ">" .. enemy.charid
    local entry = byAbility[key]
    if entry == nil then
        entry = {factor = 1}
        if self:CasualSparesHeroes(token) then
            entry.factor, entry.reason = MonsterAI.CasualTargetFactor(token, enemy, ability)
        end
        byAbility[key] = entry
    end
    local factor, reason = entry.factor, entry.reason
    local value = 1 + 0.1*edges
    if factor >= 1 or value <= 0 then
        return 0, nil
    end
    return 10*(factor*value - 1) - edges, reason
end

--- The heroes and other creatures a move's plan strikes, each with the ability
--- that strikes it: the strike planner's choice from the move's square
--- (strikePlans), and the scoring info's own targets/target (with its ability,
--- or the move's first). A list of {ability, target}.
--- @param abilities ActivatedAbility[] the move's abilities
--- @param scoringInfo table
--- @param strikePlans table|nil ability -> loc string -> target entries
--- @return {ability: ActivatedAbility, target: CharacterToken}[]
local function PlannedStrikeTargets(abilities, scoringInfo, strikePlans)
    local result = {}
    local function Add(ability, entry)
        --an entry is a token or a {token = ...} target entry.
        local target = entry
        if type(entry) == "table" and entry.token ~= nil then
            target = entry.token
        end
        if ability ~= nil and target ~= nil and target.properties ~= nil then
            result[#result+1] = {ability = ability, target = target}
        end
    end
    local function AddList(ability, list)
        if type(list) == "table" and list.token == nil then
            for _,entry in ipairs(list) do
                Add(ability, entry)
            end
        elseif list ~= nil then
            Add(ability, list)
        end
    end

    local loc = scoringInfo.loc
    for ability,byLoc in pairs(strikePlans or {}) do
        if loc ~= nil then
            AddList(ability, byLoc[loc.str])
        else
            --no square named: count it only when the planner found just one.
            local only, count = nil, 0
            for _,targets in pairs(byLoc) do
                only, count = targets, count + 1
            end
            if count == 1 then
                AddList(ability, only)
            end
        end
    end
    local ability = scoringInfo.ability
    if type(ability) ~= "table" then
        ability = abilities[1]
    end
    AddList(ability, scoringInfo.targets)
    AddList(ability, scoringInfo.target)
    return result
end

--A copy of a move's scoring info with a new score, since a score function
--may hand back a table it keeps.
local function RescoredInfo(scoringInfo, score)
    local result = {}
    for key,value in pairs(scoringInfo) do
        result[key] = value
    end
    result.score = score
    return result
end

--- A registered move's scoring info after Casual Mode: when its plan strikes a
--- hero the strike could kill or drop to dying (PlannedStrikeTargets), the
--- score is multiplied by the worst target's factor. Returns the info, or a
--- changed copy.
--- @param token CharacterToken
--- @param abilities ActivatedAbility[] the move's abilities
--- @param scoringInfo table
--- @param strikePlans table|nil ability -> loc string -> target entries
--- @return table
function MonsterAI:CasualMoveScore(token, abilities, scoringInfo, strikePlans)
    if not self:CasualSparesHeroes(token) then
        return scoringInfo
    end
    local worst, worstReason, worstTarget = 1, nil, nil
    for _,planned in ipairs(PlannedStrikeTargets(abilities, scoringInfo, strikePlans)) do
        local factor, reason = MonsterAI.CasualTargetFactor(token, planned.target, planned.ability)
        if factor < worst then
            worst, worstReason, worstTarget = factor, reason, planned.target
        end
    end
    if worst >= 1 then
        return scoringInfo
    end
    local result = RescoredInfo(scoringInfo, scoringInfo.score*worst)
    result.casualFactor = worst
    self:LogDecision("CASUAL SPARE", {
        ability = self.AbilitiesLogName(abilities),
        targets = self.TargetsLogName({{token = worstTarget}}),
        score = result.score,
        reason = string.format("strike %s a hero: score x%.2f", worstReason, worst),
    })
    return result
end

--- A synthesized (generic AI) strike plan's score after Casual Mode, as
--- CasualMoveScore does for registered moves.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param plan table its targets are {token=...} entries
--- @return number
function MonsterAI:CasualSynthesizedScore(token, ability, plan)
    if type(plan.targets) ~= "table" or #plan.targets == 0 then
        return plan.score
    end
    local info = self:CasualMoveScore(token, {ability},
        {score = plan.score, ability = ability, targets = plan.targets}, nil)
    return info.score
end

--- The extra assignment cost Casual Mode puts on a minion striking this hero
--- as one of a squad, where `assigned` squad-mates already strike it (each
--- adds its free strike damage to the hit): the volley could kill it, would
--- drop it to dying, or it is Winded. 0 when none, and the reason.
--- @param memberToken CharacterToken
--- @param ability ActivatedAbility
--- @param target CharacterToken
--- @param assigned number
--- @return number, string|nil
function MonsterAI.CasualSquadPenalty(memberToken, ability, target, assigned)
    local extra = 0
    if assigned > 0 then
        local freeStrike = 0
        pcall(function() freeStrike = memberToken.properties:OpportunityAttack() or 0 end)
        extra = freeStrike*assigned
    end
    local factor, reason = MonsterAI.CasualTargetFactor(memberToken, target, ability, extra)
    if factor <= MonsterAI.casualKillFactor then
        return MonsterAI.casualSquadKillPenalty, reason
    elseif factor < 1 then
        return MonsterAI.casualSquadDyingPenalty, reason
    end
    local windedHero = false
    if target ~= nil and not target.isObject and target.properties ~= nil and MonsterAI.CasualIsStrike(ability) then
        pcall(function() windedHero = target.properties:IsHero() and target.properties:IsWinded() end)
    end
    if windedHero then
        return MonsterAI.casualSquadWindedPenalty, "hits a Winded hero"
    end
    return 0, nil
end

--Deadly Mode: monsters go for the kill ---------------------------------------
--In an Encounter of the Week game on Deadly (where a fallen hero is buried), a
--monster weighs each strike by its real chance to send a hero to dying or to
--kill one (HeroStrikeOdds: 2d10 + the roll bonus, tier by tier). For each hero
--struck it adds deadlyDyingBonus x the dying chance + deadlyKillBonus x the
--kill chance:
--  * to the target's value (FindValidTargetsOfStrike, as edges), so every
--    planner and band ranking goes for the hero most likely to fall;
--  * to a registered or synthesized move's score (DeadlyMoveScore). Moves
--    score about 0.2 to 3, so a sure kill (+4) beats any move that kills no
--    one, and a sure drop to dying (+1.5) beats most moves that drop no one;
--  * to a minion squad's choice, as the chance this minion's share of the
--    volley adds (DeadlySquadBonus), so a squad piles onto a hero it can drop.
--Bully is on as well (the EotW behavior source), leaning toward hurt heroes.
MonsterAI.deadlyDyingBonus = 1.5
MonsterAI.deadlyKillBonus = 4
--Squad assignment costs are lower-is-better and each squad-mate already on a
--target adds 10000: a minion that takes the volley from no chance to a sure
--drop (or kill) outweighs doubling up.
MonsterAI.deadlySquadDyingBonus = 20000
MonsterAI.deadlySquadKillBonus = 50000

--- True when Deadly Mode is in force (an EotW game or authoring test on
--- Deadly). EncounterOfTheWeek loads after this mod, so look it up when asked.
--- @return boolean
function MonsterAI.DeadlyInForce()
    local eotw = rawget(_G, "EncounterOfTheWeekGame")
    local result = false
    if eotw ~= nil then
        pcall(function()
            result = eotw.DeadlyInForce ~= nil and eotw.DeadlyInForce() == true
        end)
    end
    return result
end

--- True when this attacker goes for the kill: Deadly is in force and it is a
--- monster (not a hero, nor a hero the Hero AI plays). Deadly is read once per
--- MonsterAI (one turn).
--- @param token CharacterToken
--- @return boolean
function MonsterAI:DeadlySeeksKills(token)
    local inForce = self:try_get("_tmp_deadlyInForce")
    if inForce == nil then
        inForce = MonsterAI.DeadlyInForce()
        self._tmp_deadlyInForce = inForce
    end
    if not inForce or token == nil or token.properties == nil or MonsterAI.IsAIHero(token) then
        return false
    end
    local isHero = false
    pcall(function() isHero = token.properties:IsHero() end)
    return not isHero
end

--- What striking this hero is worth to Deadly Mode: deadlyDyingBonus x the
--- dying chance + deadlyKillBonus x the kill chance (0 for anything else),
--- then both chances.
--- @param casterToken CharacterToken
--- @param target CharacterToken
--- @param ability ActivatedAbility
--- @param extraDamage? number
--- @return number bonus, number dyingChance, number killChance
function MonsterAI.DeadlyStrikeBonus(casterToken, target, ability, extraDamage)
    local dying, kill = MonsterAI.HeroStrikeOdds(casterToken, target, ability, extraDamage)
    return MonsterAI.deadlyDyingBonus*dying + MonsterAI.deadlyKillBonus*kill, dying, kill
end

--"dying 45% kill 10%", for the logs.
local function DeadlyChancesLogName(dying, kill)
    return string.format("dying %d%% kill %d%%", math.floor(dying*100 + 0.5), math.floor(kill*100 + 0.5))
end

--- The edges to add to a strike target for Deadly Mode (10 per point of
--- DeadlyStrikeBonus, as a target is worth 1 + 0.1 per edge), and the reason;
--- 0 when the strike cannot drop or kill it. Minions are left to the squad
--- planner, which counts the whole volley.
--- @param token CharacterToken the striker
--- @param enemy CharacterToken
--- @param ability ActivatedAbility
--- @return number, string|nil
function MonsterAI:DeadlyTargetEdges(token, enemy, ability)
    --known to be off this turn (DeadlySeeksKills caches it): skip the memo.
    if token.properties.minion or self:try_get("_tmp_deadlyInForce") == false then
        return 0, nil
    end
    --asked per square and enemy; the answer holds until the AI acts.
    local memo = self:PlanningMemo()
    local cache = memo.deadlyBonuses
    if cache == nil then
        cache = {}
        memo.deadlyBonuses = cache
    end
    local byAbility = cache[ability]
    if byAbility == nil then
        byAbility = {}
        cache[ability] = byAbility
    end
    local key = token.charid .. ">" .. enemy.charid
    local entry = byAbility[key]
    if entry == nil then
        entry = {edges = 0}
        if self:DeadlySeeksKills(token) then
            local bonus, dying, kill = MonsterAI.DeadlyStrikeBonus(token, enemy, ability)
            if bonus > 0 then
                entry.edges = 10*bonus
                entry.reason = DeadlyChancesLogName(dying, kill)
            end
        end
        byAbility[key] = entry
    end
    return entry.edges, entry.reason
end

--- A registered move's scoring info after Deadly Mode: for each hero its plan
--- strikes (PlannedStrikeTargets; a hero struck twice counts once, at its
--- best), DeadlyStrikeBonus is added to the score. Only a move that already
--- scores above 0. Returns the info, or a changed copy (deadlyBonus).
--- @param token CharacterToken
--- @param abilities ActivatedAbility[] the move's abilities
--- @param scoringInfo table
--- @param strikePlans table|nil ability -> loc string -> target entries
--- @return table
function MonsterAI:DeadlyMoveScore(token, abilities, scoringInfo, strikePlans)
    if scoringInfo.score <= 0 or not self:DeadlySeeksKills(token) then
        return scoringInfo
    end
    local byTarget = {}
    local order = {}
    for _,planned in ipairs(PlannedStrikeTargets(abilities, scoringInfo, strikePlans)) do
        local bonus, dying, kill = MonsterAI.DeadlyStrikeBonus(token, planned.target, planned.ability)
        if bonus > 0 then
            local key = planned.target.charid
            local best = byTarget[key]
            if best == nil then
                order[#order+1] = key
            end
            if best == nil or bonus > best.bonus then
                byTarget[key] = {bonus = bonus, dying = dying, kill = kill, target = planned.target}
            end
        end
    end
    if #order == 0 then
        return scoringInfo
    end
    local total = 0
    local targets, chances = {}, {}
    for _,key in ipairs(order) do
        local best = byTarget[key]
        total = total + best.bonus
        targets[#targets+1] = {token = best.target}
        chances[#chances+1] = DeadlyChancesLogName(best.dying, best.kill)
    end
    local result = RescoredInfo(scoringInfo, scoringInfo.score + total)
    result.deadlyBonus = total
    self:LogDecision("DEADLY KILL SEEK", {
        ability = self.AbilitiesLogName(abilities),
        targets = self.TargetsLogName(targets),
        score = result.score,
        reason = string.format("%s: score +%.2f", table.concat(chances, ", "), total),
    })
    return result
end

--- A synthesized (generic AI) strike plan's score after Deadly Mode, as
--- DeadlyMoveScore does for registered moves.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param plan table its targets are {token=...} entries
--- @return number
function MonsterAI:DeadlySynthesizedScore(token, ability, plan)
    if type(plan.targets) ~= "table" or #plan.targets == 0 then
        return plan.score
    end
    local info = self:DeadlyMoveScore(token, {ability},
        {score = plan.score, ability = ability, targets = plan.targets}, nil)
    return info.score
end

--- True when Deadly Mode may lift this move's score above its maxScore (it
--- uses a strike), so the "cannot beat the best" shortcut must not skip it.
--- @param token CharacterToken
--- @param abilities ActivatedAbility[]
--- @return boolean
function MonsterAI:DeadlyMayRaise(token, abilities)
    if not self:DeadlySeeksKills(token) then
        return false
    end
    for _,ability in ipairs(abilities) do
        if MonsterAI.CasualIsStrike(ability) then
            return true
        end
    end
    return false
end

--- How much Deadly Mode lowers a minion's cost of striking this hero as one
--- of a squad, where `assigned` squad-mates already strike it: the dying and
--- kill chance this minion's free strike damage adds to the volley (the
--- rules add one free strike per extra attacker to the one roll). 0 when it
--- adds none, and the chances with it.
--- @param memberToken CharacterToken
--- @param ability ActivatedAbility
--- @param target CharacterToken
--- @param assigned number
--- @return number, string|nil
function MonsterAI.DeadlySquadBonus(memberToken, ability, target, assigned)
    local freeStrike = 0
    pcall(function() freeStrike = memberToken.properties:OpportunityAttack() or 0 end)
    local function Odds(attackers)
        if attackers <= 0 then
            return 0, 0
        end
        return MonsterAI.HeroStrikeOdds(memberToken, target, ability, freeStrike*(attackers - 1))
    end
    local dyingBefore, killBefore = Odds(assigned)
    local dying, kill = Odds(assigned + 1)
    local bonus = MonsterAI.deadlySquadDyingBonus*(dying - dyingBefore)
        + MonsterAI.deadlySquadKillBonus*(kill - killBefore)
    if bonus <= 0 then
        return 0, nil
    end
    return bonus, "volley " .. DeadlyChancesLogName(dying, kill)
end

--- Plan a strike that cares where it is made from (a pull wants the target
--- 2+ squares away): try each square the monster can reach and each target
--- from there, and keep the best.
--- A target scores 1 + 0.1 per edge + the stamina bias (an object 0.1 + 0.1
--- per edge), plus opts.targetBonus(target, distance) for a creature.
--- A square costs 0.001 per movement, opts.leavePenalty per adjacent enemy
--- (opts.adjacentEnemies) when it is not the current square, and
--- opts.squarePenalty(loc). opts.paths replaces ai.paths.
--- Returns {loc, target, score}, or nil when nothing can be struck.
---@class StrikeFromRangeOptions
---@field targetBonus? fun(target: CharacterToken, distance: number): number
---@field squarePenalty? fun(loc: Loc): number
---@field leavePenalty? number
---@field adjacentEnemies? number
---@field paths? table

---@class StrikeFromRangePlan
---@field loc Loc
---@field target CharacterToken
---@field score number
---@field [string] any callers add their own fields (targets, ...)

---@param ai MonsterAI
---@param token CharacterToken
---@param ability ActivatedAbility
---@param opts StrikeFromRangeOptions
---@return StrikeFromRangePlan|nil
function MonsterAI.PlanStrikeFromRange(ai, token, ability, opts)
    local range = ability:GetRange(token.properties)
    local hereKey = token.loc.xyfloorOnly.str
    local leave = (opts.leavePenalty or 0)*(opts.adjacentEnemies or 0)
    local best = nil
    for _,info in pairs(opts.paths or ai.paths or {}) do
        local squareScore = -(info.cost or 0)*0.001
        if info.loc.xyfloorOnly.str ~= hereKey then
            squareScore = squareScore - leave
        end
        if opts.squarePenalty ~= nil then
            squareScore = squareScore - opts.squarePenalty(info.loc)
        end
        for _,targetInfo in ipairs(ai:FindValidTargetsOfStrike(token, ability, info.loc, range)) do
            local target = targetInfo.token
            local score = squareScore + (targetInfo.edges or 0)*0.1
            if target.isObject or target.properties == nil then
                score = score + 0.1
            else
                score = score + 1 + MonsterAI.TargetStaminaBias(target)
                if opts.targetBonus ~= nil then
                    score = score + opts.targetBonus(target, ai:TargetDistanceFromLoc(token, target, info.loc))
                end
            end
            if best == nil or score > best.score then
                best = {loc = info.loc, target = target, score = score}
            end
        end
    end
    return best
end

local function SynthesizedDefaultTargetScore(targetInfo)
    local target = targetInfo.token
    if target.isObject or target.properties == nil then
        return 0.1
    end
    return 1 + (targetInfo.edges or 0)*0.1 + MonsterAI.TargetStaminaBias(target)
end

--- The per-target score the synthesized planner ranks targets by for this
--- actor and ability. Hero AI replaces it for heroes, who focus fire.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @return fun(targetInfo: table): number
function MonsterAI:SynthesizedTargetScorer(token, ability)
    return SynthesizedDefaultTargetScore
end

--- How good an area plan (burst, cube, line) is: by default one per enemy
--- caught, minus 3 per ally, minus a little per square walked. Hero AI
--- replaces it for heroes to weigh what each enemy is worth.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param targets table[] {token=...} entries the area catches
--- @param enemies number
--- @param allies number
--- @param pathCost number|nil
--- @return number
function MonsterAI:SynthesizedAreaUtility(token, ability, targets, enemies, allies, pathCost)
    return enemies - allies*3 - (pathCost or 0)*0.001
end

--- The final score of a synthesized plan. defaultScore is the Monster AI's
--- own (0.38 to 0.94 by action type). Hero AI replaces it for heroes.
--- @return number
function MonsterAI:SynthesizedPlanScore(token, ability, profile, plan, defaultScore)
    return defaultScore
end

--- A last adjustment to a registered move's scoring info for this actor,
--- after its score weight. Returns the scoring info (a copy if changed).
--- Unchanged for monsters; Hero AI charges a bleeding hero for a main action.
--- @param token CharacterToken
--- @param move table the registration
--- @param abilities ActivatedAbility[] the move's required abilities
--- @param scoringInfo table
--- @return table
function MonsterAI:AdjustMoveScore(token, move, abilities, scoringInfo)
    return scoringInfo
end

--- True when the actor should not spend its main action on getting closer
--- (the advance fallback's Use Move Action). Always false for monsters; Hero AI
--- returns true for a bleeding hero, whom a main action costs Stamina.
--- @param token CharacterToken
--- @return boolean
function MonsterAI:AvoidsMainAction(token)
    return false
end

--- What standing at loc is worth to the actor, added to a synthesized plan's
--- utility for the square it is cast from (and kept as plan.locValue). 0 for
--- monsters; Hero AI uses it so heroes pick squares by role, height and danger.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param loc Loc
--- @return number
function MonsterAI:SynthesizedLocValue(token, ability, loc)
    return 0
end

--- True when the actor should not run the "Advance toward enemy" fallback this
--- cycle: it has acted and chose where to stand. Always false for monsters;
--- Hero AI's Reposition move picks a hero's square instead.
--- @param token CharacterToken
--- @return boolean
function MonsterAI:KeepsPositionAfterActing(token)
    return false
end

function MonsterAI:FindSynthesizedTargetPlan(token, ability)
    local range = ability:GetRange(token.properties)
    local numTargets = ability:GetNumTargets(token)
    local best = nil
    local scorer = self:SynthesizedTargetScorer(token, ability)

    for _,pathInfo in pairs(self.paths or {}) do
        local candidates = {}
        local valid = self:FindValidTargetsOfStrike(token, ability, pathInfo.loc, range)
        valid = self:SelectChargeTargets(token, ability, valid, numTargets, scorer, range)
        for _,targetInfo in ipairs(valid) do
            candidates[#candidates+1] = {
                info = targetInfo,
                score = scorer(targetInfo),
            }
        end
        table.sort(candidates, function(a, b)
            return a.score > b.score
        end)

        local targets = {}
        local utility = 0
        for i=1,math.min(numTargets, #candidates) do
            targets[#targets+1] = candidates[i].info
            utility = utility + candidates[i].score
        end
        if #targets > 0 then
            local locValue = self:SynthesizedLocValue(token, ability, pathInfo.loc)
            utility = utility - (pathInfo.cost or 0)*0.001 + locValue
            if best == nil or utility > best.utility then
                best = {
                    loc = pathInfo.loc,
                    targets = targets,
                    enemies = #targets,
                    utility = utility,
                    locValue = locValue,
                }
            end
        end
    end

    return best
end


local function IsLiveSynthesizedTarget(target)
    return target ~= nil and target.valid and target.properties ~= nil
        and (target.isObject or not target.properties:IsDead())
end

local function CountSynthesizedTargets(token, targets)
    local enemies = 0
    local allies = 0
    for _,targetInfo in ipairs(targets or {}) do
        local target = targetInfo.token
        if IsLiveSynthesizedTarget(target) and not target.isObject then
            if target:IsFriend(token) then
                allies = allies + 1
            else
                enemies = enemies + 1
            end
        end
    end
    return enemies, allies
end

function MonsterAI:FindSynthesizedBurstPlan(token, ability)
    local range = ability:GetRange(token.properties)
    local symbols = {mode = 1}
    local best = nil

    for _,pathInfo in pairs(self.paths or {}) do
        local targets = {}
        self:ExecuteWithTheoreticalMovementLoc(token, pathInfo.loc, function()
            for _,target in ipairs(dmhub.allTokens) do
                if IsLiveSynthesizedTarget(target)
                    and MonsterAI.TargetDistance(target, token) <= range
                    and ability:TargetPassesFilter(token, target, symbols) then
                    targets[#targets+1] = {token = target}
                end
            end
        end)

        local enemies, allies = CountSynthesizedTargets(token, targets)
        local locValue = self:SynthesizedLocValue(token, ability, pathInfo.loc)
        local utility = self:SynthesizedAreaUtility(token, ability, targets, enemies, allies, pathInfo.cost) + locValue
        if enemies > 0 and allies == 0
            and (best == nil or utility > best.utility) then
            best = {
                loc = pathInfo.loc,
                targets = targets,
                enemies = enemies,
                allies = allies,
                utility = utility,
                locValue = locValue,
            }
        end
    end

    return best
end

function MonsterAI:SynthesizedBurstTargetsAtCurrentLoc(token, ability)
    local range = ability:GetRange(token.properties)
    local symbols = {mode = 1}
    local targets = {}
    for _,target in ipairs(dmhub.allTokens) do
        if IsLiveSynthesizedTarget(target)
            and MonsterAI.TargetDistance(target, token) <= range
            and ability:TargetPassesFilter(token, target, symbols) then
            targets[#targets+1] = {token = target}
        end
    end
    local enemies, allies = CountSynthesizedTargets(token, targets)
    return targets, enemies, allies
end


local function BuildSynthesizedArea(token, ability, shape, targetLoc, locOverride)
    local originLoc = locOverride or token.loc
    return dmhub.CalculateShape{
        shape = shape,
        targetPoint = token:PosAtLoc(targetLoc),
        token = token,
        range = ability:GetRange(token.properties),
        radius = ability:GetRadius(token.properties),
        locOverride = locOverride,
        checklos = shape == "line",
        altitude = cond(shape == "cube", targetLoc.altitude, originLoc.altitude) * dmhub.unitsPerSquare,
    }
end

function MonsterAI:SynthesizedTargetsInArea(token, ability, area)
    local targets = {}
    local symbols = {mode = 1, targetArea = area}
    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
        if IsLiveSynthesizedTarget(target)
            and ability:TargetPassesFilter(token, target, symbols) then
            targets[#targets+1] = {token = target}
        end
    end
    local enemies, allies = CountSynthesizedTargets(token, targets)
    return targets, enemies, allies
end

function MonsterAI:FindSynthesizedCubePlan(token, ability)
    local best = nil
    local range = ability:GetRange(token.properties)
    local pierceWalls = token.properties:GetPierceWalls()

    for _,pathInfo in pairs(self.paths or {}) do
        local checked = {}
        self:ExecuteWithTheoreticalMovementLoc(token, pathInfo.loc, function()
            for _,enemy in ipairs(self.enemyTokens or {}) do
                --The caster needs line of effect to the cube's centre from the planned
                --spot, aura walls included; targets inside are then filtered from that centre.
                if IsLiveSynthesizedTarget(enemy)
                    and MonsterAI.TargetDistance(token, enemy) <= range
                    and not checked[enemy.loc.str]
                    and MonsterAI.HasLineOfEffectToSquare(token, enemy.loc, pierceWalls) then
                    checked[enemy.loc.str] = true
                    local area = BuildSynthesizedArea(token, ability, "cube", enemy.loc, pathInfo.loc)
                    local targets, enemies, allies = self:SynthesizedTargetsInArea(token, ability, area)
                    local locValue = self:SynthesizedLocValue(token, ability, pathInfo.loc)
                    local utility = self:SynthesizedAreaUtility(token, ability, targets, enemies, allies, pathInfo.cost) + locValue
                    if enemies > 0 and allies == 0
                        and (best == nil or utility > best.utility) then
                        best = {
                            loc = pathInfo.loc,
                            center = enemy.loc,
                            targets = targets,
                            enemies = enemies,
                            allies = allies,
                            utility = utility,
                            locValue = locValue,
                        }
                    end
                end
            end
        end)
    end

    return best
end


function MonsterAI:FindSynthesizedLinePlan(token, ability)
    local best = nil
    for _,pathInfo in pairs(self.paths or {}) do
        local candidates = {}
        for _,enemy in ipairs(self.enemyTokens or {}) do
            if IsLiveSynthesizedTarget(enemy) then
                candidates[#candidates+1] = {
                    targetLoc = enemy.loc,
                    locOverride = pathInfo.loc,
                }
            end
        end

        local plan = self:FindBestLinePlan(token, ability, {
            candidates = candidates,
            logPlan = false,
            scorefn = function(target)
                if target.isObject then
                    return 0
                end
                return cond(target:IsFriend(token), -3, 1)
            end,
        })
        if plan ~= nil then
            local enemies, allies = CountSynthesizedTargets(token, plan.targets)
            local locValue = self:SynthesizedLocValue(token, ability, pathInfo.loc)
            local utility = self:SynthesizedAreaUtility(token, ability, plan.targets, enemies, allies, pathInfo.cost) + locValue
            if enemies > 0 and allies == 0
                and (best == nil or utility > best.utility) then
                best = {
                    loc = pathInfo.loc,
                    targetLoc = plan.targetLoc,
                    targets = plan.targets,
                    enemies = enemies,
                    allies = allies,
                    utility = utility,
                    locValue = locValue,
                }
            end
        end
    end
    return best
end


function MonsterAI:FindSynthesizedAbilityPlan(token, ability, profile)
    if profile.targetType == "target" then
        return self:FindSynthesizedTargetPlan(token, ability)
    elseif profile.targetType == "all" then
        return self:FindSynthesizedBurstPlan(token, ability)
    elseif profile.targetType == "cube" then
        return self:FindSynthesizedCubePlan(token, ability)
    elseif profile.targetType == "line" then
        return self:FindSynthesizedLinePlan(token, ability)
    end
end


local function SynthesizedMaliceCost(token, ability)
    --a mode view's Malice spent by a behavior rather than the cost (BuildModeView).
    local result = ability:try_get("_tmp_aiModeMaliceExpend", 0)
    local cost = ability:GetCost(token)
    for _,detail in ipairs(cost.details or {}) do
        if detail.cost == CharacterResource.maliceResourceId then
            result = result + (tonumber(detail.quantity) or 0)
        else
            for _,payment in ipairs(detail.paymentOptions or {}) do
                if payment.resourceid == CharacterResource.maliceResourceId then
                    result = result + (tonumber(payment.quantity) or 0)
                    break
                end
            end
        end
    end
    return result
end

local function ScoreSynthesizedAbilityPlan(token, ability, profile, plan)
    local score = 0.72
    if profile.actionResource == CharacterResource.actionResourceId then
        score = 0.80
    elseif profile.actionResource == CharacterResource.maneuverResourceId
        or profile.actionResource == CharacterResource.freeManeuverResourceId then
        score = 0.48
    elseif profile.actionResource == nil or profile.actionResource == "none" then
        score = 0.38
    end

    if ability.categorization == "Signature Ability" then
        score = math.max(score, 0.84)
    elseif ability.categorization == "Heroic Ability" then
        score = math.max(score, 0.81)
    end

    score = score + math.min(0.12, math.max(0, (plan.enemies or 1) - 1)*0.05)
    score = score + math.max(0, profile.confidence - g_synthesizedAbilityMinimumConfidence)*0.1
    score = score - math.min(0.18, SynthesizedMaliceCost(token, ability)*0.015)
    -- Handcrafted signature moves conventionally score 1.0. Keep fallback
    -- plans below that while still ranking them above generic free strikes.
    return math.min(0.94, score)
end

--- A synthesized ability is normally used once per turn, so one with no action
--- cost cannot repeat forever. One that costs a main action or maneuver may be
--- used again whenever that action can be paid for again (a critical hit's extra
--- main action): CanAfford is what limits it.
--- @param ability ActivatedAbility
--- @return boolean
function MonsterAI.SynthesizedAbilityMayRepeat(ability)
    local resource = ability:ActionResource()
    return resource == CharacterResource.actionResourceId
        or resource == CharacterResource.maneuverResourceId
end

function MonsterAI:FindBestSynthesizedAbilityMove(token, abilities, claimedAbilities)
    --a multi-mode ability is planned as one view per usable mode (see "Modes").
    abilities = MonsterAI.ExpandModes(token, abilities)
    local best = nil
    local used = self:try_get("_tmp_synthesizedAbilitiesUsed", {})
    local failedMoves = self:try_get("_tmp_failedMoves", {})
    local scoreWeights = MonsterAI.ScoreWeights(token.properties)

    for _,ability in ipairs(abilities) do
        local key = SynthesizedAbilityKey(ability)
        local moveid = SynthesizedMoveId(ability)
        local weight = scoreWeights[moveid] or 1
        local usedUp = used[key] and not MonsterAI.SynthesizedAbilityMayRepeat(ability)
        if weight <= 0 and not claimedAbilities[ability.name] then
            self:SetMoveLogContext(token, {id = moveid, category = "Main Actions"})
            self:LogMove(token.properties:try_get("monster_type", ""), moveid, "Score weight is 0%", {onlyIfEmpty = true})
            self:LogDecision("MOVE REJECTED", {
                ability = ability.name,
                reason = "its score weight is 0% for this monster",
            })
        elseif usedUp and not claimedAbilities[ability.name] and not failedMoves[moveid] then
            self:SetMoveLogContext(token, {id = moveid, category = "Main Actions"})
            self:LogDecision("MOVE REJECTED", {
                ability = ability.name,
                action = self.AbilityActionLogName(ability),
                reason = "already used this turn, and it has no action cost to limit repeats",
            })
        elseif not claimedAbilities[ability.name] and not usedUp and not failedMoves[moveid] then
            local profile, profileReason = self:GetSynthesizedAbilityProfile(token, ability)
            local registration = {
                id = moveid,
                category = "Main Actions",
            }
            self:SetMoveLogContext(token, registration)
            if profile ~= nil then
                if profile.actionResource == CharacterResource.maneuverResourceId
                    or profile.actionResource == CharacterResource.freeManeuverResourceId then
                    registration.category = "Maneuvers"
                    self:SetMoveLogContext(token, registration)
                end
                if not ability:CanAfford(token) then
                    self:LogMove(token.properties:try_get("monster_type", ""), moveid, "Could not afford", {onlyIfEmpty = true})
                    self:LogDecision("MOVE REJECTED", {
                        ability = ability.name,
                        action = self.AbilityActionLogName(ability),
                        reason = AIAbilityUnavailableReason(token, ability),
                    })
                else
                    local plan = self:FindSynthesizedAbilityPlan(token, ability, profile)
                    local maliceCost = SynthesizedMaliceCost(token, ability)
                    -- Without effect-specific knowledge, do not spend shared
                    -- Malice on an area ability that only reaches one enemy.
                    if plan ~= nil and not (profile.targetType ~= "target"
                        and maliceCost > 0 and (plan.enemies or 0) < 2) then
                        plan.score = self:SynthesizedPlanScore(token, ability, profile, plan,
                            ScoreSynthesizedAbilityPlan(token, ability, profile, plan))*weight
                        if profile.targetType == "target" then
                            plan.score = self:CasualSynthesizedScore(token, ability, plan)
                            plan.score = self:DeadlySynthesizedScore(token, ability, plan)
                        end
                        plan.ability = ability
                        plan.profile = profile
                        self:LogMove(token.properties:try_get("monster_type", ""), moveid, string.format(
                            "Score: %.2f%s (confidence %.2f; %s)",
                            plan.score, ScoreWeightLogSuffix(weight), profile.confidence, profile.reason))
                        self:LogDecision("MOVE CANDIDATE", {
                            ability = ability.name,
                            mode = ability:try_get("_tmp_aiModeName"),
                            action = self.AbilityActionLogName(ability),
                            score = plan.score,
                            weight = weight ~= 1 and weight or nil,
                            plan = self.ScoringPlanLogName(plan),
                            reason = string.format("synthesized at %.2f confidence from %s",
                                profile.confidence, profile.reason),
                            result = "legal synthesized candidate",
                        })
                        if best == nil or plan.score > best.score then
                            best = plan
                        end
                    else
                        self:LogMove(token.properties:try_get("monster_type", ""), moveid,
                            "Could not find a safe, worthwhile target plan", {onlyIfEmpty = true})
                        self:LogDecision("MOVE REJECTED", {
                            ability = ability.name,
                            action = self.AbilityActionLogName(ability),
                            reason = "could not find a safe, worthwhile synthesized target plan",
                        })
                    end
                end
            else
                self:LogDecision("MOVE REJECTED", {
                    ability = ability.name,
                    action = self.AbilityActionLogName(ability),
                    reason = "not eligible for synthesized AI: " .. tostring(profileReason),
                })
            end
        end
    end

    return best
end


local function MoveForSynthesizedPlan(ai, token, loc)
    if loc == nil or ai:MovementTokenIsAtLoc(token, loc) then
        ai.Sleep(0.2)
        return false
    end
    ai:MoveToken(token, loc, {maxCost = 10000, ignoreFalling = false})
    ai.Sleep(0.6)
    return true
end

function MonsterAI:ExecuteSynthesizedAbilityPlan(token, plan)
    local ability = plan.ability
    self._tmp_synthesizedAbilitiesUsed = self:try_get("_tmp_synthesizedAbilitiesUsed", {})
    self._tmp_synthesizedAbilitiesUsed[SynthesizedAbilityKey(ability)] = true

    local moved = MoveForSynthesizedPlan(self, token, plan.loc)
    if plan.profile.targetType == "target" then
        local scorer = self:SynthesizedTargetScorer(token, ability)
        local candidates = self:FindValidTargetsOfStrike(token, ability, token.loc)
        candidates = self:SelectChargeTargets(token, ability, candidates, nil, scorer)
        table.sort(candidates, function(a, b)
            return scorer(a) > scorer(b)
        end)
        local targets = {}
        for i=1,math.min(ability:GetNumTargets(token), #candidates) do
            targets[#targets+1] = candidates[i]
        end
        if #targets == 0 then
            return moved
        end
        self:ExecuteAbility(token, ability, targets)
        return true
    elseif plan.profile.targetType == "all" then
        local _, enemies, allies = self:SynthesizedBurstTargetsAtCurrentLoc(token, ability)
        if enemies == 0 or allies > 0 then
            return moved
        end
        self:ExecuteAbility(token, ability)
        return true
    end

    local targetLoc = cond(plan.profile.targetType == "cube", plan.center, plan.targetLoc)
    local area = BuildSynthesizedArea(token, ability, plan.profile.targetType, targetLoc)
    local targets, enemies, allies = self:SynthesizedTargetsInArea(token, ability, area)
    if enemies == 0 or allies > 0 then
        return moved
    end

    local abilityClone = DeepCopy(ability)
    self:ExecuteAbility(token, abilityClone, targets, {
        symbols = {targetArea = area},
        targetArea = area,
    })
    return true
end

--Registered move ids in the order to score them. Moves that declare a
--maxScore come last, so a move that can no longer beat the best found is
--skipped instead of scored (a tie never replaces the best, so skipping it
--changes nothing). Each group keeps the order pairs() gives it.
function MonsterAI:MovesInScoringOrder()
    local uncapped = {}
    local capped = {}
    for moveid,move in pairs(self.moves) do
        if move.maxScore ~= nil then
            capped[#capped+1] = moveid
        else
            uncapped[#uncapped+1] = moveid
        end
    end
    for _,moveid in ipairs(capped) do
        uncapped[#uncapped+1] = moveid
    end
    return uncapped
end

--"Similar to" ------------------------------------------------------------
--A monster's properties can name another monster type in `aiSimilarTo`, and
--the AI then plays it like that monster: a reskinned or homebrew stat block
--borrows the hand-written AI of the one it is based on. Registrations listing
--either the monster's own type or the similar type apply, and band code that
--asks "what is this monster?" gets the similar type (AIMonsterType). Band
--Malice written for a monster group also applies when the similar monster is
--in that group (SimilarMonsterGroup), so a reskin filed in a homebrew group
--still spends it. The Monster AI panel's per-type switches stay keyed by the
--monster's own type.
--Set in the Monster AI tab of the character sheet in an EotW authoring game.
--When it is not set, a monster whose ability names clearly match one
--hand-written type plays as that type (KitSimilarMonsterType, below).

--Stored in aiSimilarTo to keep a monster on its own AI even when its ability
--names match another type ("None" in the Monster AI tab).
MonsterAI.similarToOwnAI = "(own)"

--- The aiSimilarTo value its author set (possibly MonsterAI.similarToOwnAI),
--- or nil when it is not set.
--- @param props any
--- @return string|nil
function MonsterAI.ChosenSimilarMonsterType(props)
    if props == nil then
        return nil
    end
    local similar = nil
    --try_get: object tokens' properties are not creatures.
    pcall(function() similar = props:try_get("aiSimilarTo") end)
    if type(similar) == "string" and similar ~= "" then
        return similar
    end
    return nil
end

--- The monster type this creature plays as for AI purposes: the "similar
--- to" type its author set, else the hand-written type its ability names
--- match, or nil for neither.
--- @param props any creature properties (a bestiary entry's work too)
--- @return string|nil
function MonsterAI.SimilarMonsterType(props)
    local chosen = MonsterAI.ChosenSimilarMonsterType(props)
    if chosen == MonsterAI.similarToOwnAI then
        return nil
    end
    if chosen ~= nil then
        return chosen
    end
    return MonsterAI.KitSimilarMonsterType(props)
end

--- The monster type the AI plays this creature as: its "similar to" type when
--- it has one, else its own monster_type ("" when it has neither).
--- @param props any
--- @return string
function MonsterAI.AIMonsterType(props)
    local similar = MonsterAI.SimilarMonsterType(props)
    if similar ~= nil then
        return similar
    end
    local monsterType = ""
    pcall(function() monsterType = props:try_get("monster_type", "") end)
    return monsterType or ""
end

--- The monster types registrations are matched against: the creature's own
--- monster_type first, then its "similar to" type when it differs.
--- @param props any
--- @return string[]
function MonsterAI.AIMonsterTypes(props)
    local own = ""
    pcall(function() own = props:try_get("monster_type", "") end)
    own = own or ""
    local similar = MonsterAI.SimilarMonsterType(props)
    if similar ~= nil and similar ~= own then
        return {own, similar}
    end
    return {own}
end

--Malice matching asks for the similar group once per registration per acting
--monster each turn, and finding it walks the whole bestiary, so answers are
--remembered for this many seconds.
MonsterAI.similarGroupCacheSeconds = 10
local g_similarGroupCache = {}

--- The monster group of the bestiary monster this creature is "similar to",
--- or nil when it names no similar type or no bestiary monster of that type
--- has a group.
--- @param props any
--- @return MonsterGroup|nil
function MonsterAI.SimilarMonsterGroup(props)
    local similar = MonsterAI.SimilarMonsterType(props)
    if similar == nil then
        return nil
    end
    local now = dmhub.Time()
    local cached = g_similarGroupCache[similar]
    if cached ~= nil and now - cached.time < MonsterAI.similarGroupCacheSeconds then
        return cached.group
    end
    local group = nil
    for _, asset in pairs(assets.monsters) do
        pcall(function()
            if asset.properties:try_get("monster_type") == similar then
                group = asset.properties:MonsterGroup()
            end
        end)
        if group ~= nil then
            break
        end
    end
    g_similarGroupCache[similar] = {group = group, time = now}
    return group
end

--"Similar to" from the kit. A homebrew monster built from a book stat block
--usually keeps that monster's ability names, but its author may never set
--"similar to" (the Prince of Slime is a Human Blackguard by every ability
--name, and without it never used a villain action). This finds the
--hand-written monster type whose registered abilities it shares the most,
--and with no "similar to" set the AI plays the monster as that type. The
--assessment and the Monster AI tab say so, and the tab can turn it off.

--A suggestion needs at least this many shared registered ability names, and
--no other type may share as many.
MonsterAI.similarSuggestMinimumMatches = 3

--Names in the monster's own kit: innate abilities, its traits, and what the
--traits grant or fire. Standard abilities every creature has are left out.
--- @param props any
--- @return table<string, boolean>
local function OwnKitNames(props)
    local names = {}
    local function Add(item)
        local name = nil
        pcall(function() name = item.name end)
        if type(name) == "string" then
            name = string.match(name, "^%s*(.-)%s*$")
            if name ~= "" then
                names[name] = true
            end
        end
    end
    pcall(function()
        for _, ability in ipairs(props:try_get("innateActivatedAbilities", {})) do
            Add(ability)
        end
        for _, feature in ipairs(props:try_get("characterFeatures", {})) do
            Add(feature)
            for _, modifier in ipairs(feature:try_get("modifiers", {})) do
                Add(modifier:try_get("activatedAbility"))
                Add(modifier:try_get("triggeredAbility"))
                Add(modifier:try_get("ability"))
            end
        end
    end)
    return names
end

--Ability and trigger names that hand-written registrations name, by monster
--type: moves, villain actions, and monster-qualified trigger handlers.
--- @return table<string, table<string, boolean>>
local function RegisteredNamesByMonsterType()
    local result = {}
    local function Add(monsterType, name)
        if type(monsterType) ~= "string" or monsterType == "" or type(name) ~= "string" then
            return
        end
        result[monsterType] = result[monsterType] or {}
        result[monsterType][name] = true
    end
    for _, registry in ipairs({ MonsterAI.moves or {}, MonsterAI.villainActions or {} }) do
        for _, registration in pairs(registry) do
            for _, monsterType in ipairs(registration.monsters or {}) do
                for _, name in ipairs(registration.abilities or {}) do
                    Add(monsterType, name)
                end
            end
        end
    end
    --keys look like "Human Blackguard:Parry!".
    for _, registry in ipairs({ MonsterAI.triggerHandlersByMonsterAbility or {}, MonsterAI.triggerHandlersByMonsterText or {} }) do
        for key, _ in pairs(registry) do
            local monsterType, name = string.match(key, "^(.-):(.+)$")
            Add(monsterType, name)
        end
    end
    return result
end

--- The hand-written monster type this monster's kit matches best, judged by
--- the ability names they share, or nil when none matches clearly or its own
--- type has hand-written AI.
--- @param props any creature properties (a bestiary entry's work too)
--- @return string|nil monsterType
--- @return string[] shared The shared names, sorted.
function MonsterAI.SuggestSimilarMonsterType(props)
    if props == nil then
        return nil, {}
    end
    local own = ""
    pcall(function() own = props:try_get("monster_type", "") end)
    local kit = OwnKitNames(props)

    --the types sharing the most names. Types listed together in the same
    --registrations (Goblin Assassin and Goblin Pirate Assassin) tie with the
    --same names; that is no real choice, so the first alphabetically is taken.
    local registered = RegisteredNamesByMonsterType()
    if registered[own] ~= nil then
        --it has hand-written AI of its own.
        return nil, {}
    end
    local topCount, top = 0, {}
    for monsterType, names in pairs(registered) do
        if monsterType ~= own then
            local shared = {}
            for name, _ in pairs(names) do
                if kit[name] then
                    shared[#shared + 1] = name
                end
            end
            table.sort(shared)
            if #shared > topCount then
                topCount, top = #shared, {}
            end
            if #shared == topCount and #shared > 0 then
                top[#top + 1] = {monsterType = monsterType, shared = shared, key = table.concat(shared, "\n")}
            end
        end
    end
    if topCount < MonsterAI.similarSuggestMinimumMatches then
        return nil, {}
    end
    table.sort(top, function(a, b) return a.monsterType < b.monsterType end)
    for i = 2, #top do
        if top[i].key ~= top[1].key then
            return nil, {}
        end
    end
    return top[1].monsterType, top[1].shared
end

--Registration matching asks for a monster's types once per registration, so
--kit matches are remembered by monster type for similarGroupCacheSeconds.
local g_kitSimilarCache = {}

--- SuggestSimilarMonsterType for AI use: remembered per monster type, and
--- nil for creatures with no monster type (heroes, objects).
--- @param props any
--- @return string|nil
function MonsterAI.KitSimilarMonsterType(props)
    if props == nil then
        return nil
    end
    local own = ""
    pcall(function() own = props:try_get("monster_type", "") end)
    if type(own) ~= "string" or own == "" then
        return nil
    end
    local now = dmhub.Time()
    local cached = g_kitSimilarCache[own]
    if cached ~= nil and now - cached.time < MonsterAI.similarGroupCacheSeconds then
        return cached.monsterType
    end
    local monsterType = MonsterAI.SuggestSimilarMonsterType(props)
    g_kitSimilarCache[own] = {time = now, monsterType = monsterType}
    return monsterType
end

--- Forget remembered kit matches (after a monster's kit or the registrations change).
function MonsterAI.ClearSimilarCache()
    g_kitSimilarCache = {}
end

--- Does a registration's `monsters` list name any of these types?
--- @param monsters string[]
--- @param types string[]
--- @return boolean
function MonsterAI.ListsAnyMonsterType(monsters, types)
    for i=1,#monsters do
        for j=1,#types do
            if monsters[i] == types[j] then
                return true
            end
        end
    end
    return false
end

--Score weights -----------------------------------------------------------
--A monster's properties can carry `aiScoreWeights`, a list of
--{move = <move id>, weight = <multiplier>}. When the AI picks what to do on
--its turn it multiplies that move's score by the weight, so an author can make
--a monster favor a move (above 1) or avoid it (below 1; 0 = never use it).
--Abilities the generic AI plans by itself use the id "Synthesized: <ability
--name>" (MonsterAI.SynthesizedMoveId). Stored as a list rather than a map
--keyed by id because move ids can hold characters a database key cannot.
--Set in the Monster AI tab of the character sheet in an EotW authoring game.
--Malice registrations are weighted by their id too, with the weight of the
--monster that would spend it (HandleMaliceAbilityStartOfTurnInternal).
--Villain actions and minion squad strikes are not weighted.

MonsterAI.SynthesizedMoveId = SynthesizedMoveId

--- The score weights set on a creature's properties, by move id. A move that
--- is not in the result weighs 1.
--- @param props any creature properties (a bestiary entry's work too)
--- @return table<string, number>
function MonsterAI.ScoreWeights(props)
    local result = {}
    local list = nil
    if props ~= nil then
        --try_get: object tokens' properties are not creatures.
        pcall(function() list = props:try_get("aiScoreWeights") end)
    end
    if type(list) ~= "table" then
        return result
    end
    for _,entry in ipairs(list) do
        if type(entry) == "table" and type(entry.move) == "string"
            and type(entry.weight) == "number" and entry.weight >= 0 then
            result[entry.move] = entry.weight
        end
    end
    return result
end

--- One move's score weight on a creature's properties (1 when none is set).
--- @param props any
--- @param moveid string
--- @return number
function MonsterAI.ScoreWeight(props, moveid)
    return MonsterAI.ScoreWeights(props)[moveid] or 1
end

--- Set one move's score weight on a creature's properties; 1 removes it.
--- Outside the character sheet, call it inside token:ModifyProperties.
--- @param props any
--- @param moveid string
--- @param weight number
function MonsterAI.SetScoreWeight(props, moveid, weight)
    local list = {}
    local weights = MonsterAI.ScoreWeights(props)
    for id,value in pairs(weights) do
        if id ~= moveid then
            list[#list+1] = {move = id, weight = value}
        end
    end
    if weight ~= 1 then
        list[#list+1] = {move = moveid, weight = math.max(0, weight)}
    end
    --a stable order, so an unchanged list does not upload as a change.
    table.sort(list, function(a, b) return a.move < b.move end)
    if #list == 0 then
        props.aiScoreWeights = nil
    else
        props.aiScoreWeights = list
    end
end

function MonsterAI.MoveMatchesMonster(token, move, includeDisabled)
    if move.id == "Minion Signature Ability" then
        --minion signatures cannot be disabled.
        includeDisabled = true
    end
    if move.behavior then
        --behaviors are off unless switched on (see RegisterBehavior).
        return MonsterAI.HasBehavior(token, move.id, includeDisabled)
    end
    --Hero AI registrations set heroes = true (and maybe actorFilter) so they
    --never match a monster; a move listing monster types never matches a hero.
    local isHero = MonsterAI.IsAIHero(token)
    if move.heroes then
        return isHero and (move.actorFilter == nil or move.actorFilter(token) == true)
    end
    if isHero and (move.monsters ~= nil or move.monstersOnly) then
        return false
    end
    local monster_type = token.properties:try_get("monster_type", "")
    if not includeDisabled then
        if move.disabledForMonsters ~= nil and move.disabledForMonsters[monster_type] then
            return false
        end
    end
    if move.monsters ~= nil then
        return MonsterAI.ListsAnyMonsterType(move.monsters, MonsterAI.AIMonsterTypes(token.properties))
    else
        return true
    end
end

--Initiative choice --------------------------------------------------------
--Before every monster turn the AI picks which waiting initiative group goes
--next (MonsterAIThread in MonsterAIPanel.lua). That runs over every group
--still waiting, before every monster turn, so it checks reach rather than
--planning moves:
--  * a group that can strike an enemy this turn goes before one that cannot;
--  * among those, minion squads and creatures near death bid high;
--  * a random factor of 1 to 1.5 varies the order of similar groups.

--What a minion bids, and what a creature at death's door bids on top of the 1
--any other creature bids, so both outrank healthy creatures.
MonsterAI.initiativeMinionPriority = 4
MonsterAI.initiativeNearDeathPriority = 3
--A creature that cannot strike anyone this turn keeps this share of its bid,
--which puts it behind every creature that can (the lowest such bid is 1).
MonsterAI.initiativeCannotStrikeFactor = 0.1

--How close to death a creature is: 0 at 13 + twice its level Stamina or more,
--rising to 1 at 4 + its level.
function MonsterAI.TurnUrgency(token)
    local level = tonumber(token.properties:CharacterLevel()) or 1
    local urgencyStartsAt = 13 + level*2
    local fullyUrgentAt = 4 + level
    local stamina = token.properties:CurrentHitpoints()
    return math.max(0, math.min(1,
        (urgencyStartsAt - stamina) / (urgencyStartsAt - fullyUrgentAt)))
end

--A creature's bid to act next, before reach and randomness: a minion bids
--initiativeMinionPriority, anyone else 1 plus up to initiativeNearDeathPriority
--as it nears death.
function MonsterAI.TurnPriority(token)
    if token.properties.minion then
        return MonsterAI.initiativeMinionPriority
    end
    return 1 + MonsterAI.initiativeNearDeathPriority*MonsterAI.TurnUrgency(token)
end

--Whether the creature could strike an enemy this turn: from where it stands,
--after its remaining movement, or by moving and then charging. It ignores line
--of sight and anything that would block a charge, so it can be optimistic; the
--turn's own planning decides what really happens. Straight-line distance
--settles most creatures, and only those in between pay for a pathfinding area.
--Call SetupCombatants for the token first. Returns the answer and a reason.
---@param token CharacterToken
---@return boolean canStrike
---@return string reason
function MonsterAI:CanStrikeThisTurn(token)
    local props = token.properties
    local mover = self:GetMovementToken(token)
    local speed = mover.properties:CurrentMovementSpeed()
    local remainingMovement = math.max(0, speed - mover.properties:DistanceMovedThisTurn())

    --The farthest any affordable strike reaches without moving first; a charge
    --(as FindValidTargetsOfStrike plans one) adds the creature's speed.
    local reach = nil
    for _,ability in ipairs(self.abilities) do
        local isStrike = ability:HasKeyword("Strike") or ability.name == "Melee Free Strike"
            or ability.name == "Ranged Free Strike"
        if isStrike and ability:CanAfford(token) then
            local range = ability:GetRange(props)
            reach = math.max(reach or 0, range)
            if ability:HasKeyword("Charge") or ability.name == "Melee Free Strike" then
                local chargeRange = range
                if ability.meleeAndRanged then
                    chargeRange = ability.meleeVariation:GetRange(props)
                elseif ability:HasKeyword("Melee") and ability:HasKeyword("Ranged") then
                    chargeRange = ability:try_get("meleeRange", 1)
                end
                reach = math.max(reach, speed + chargeRange)
            end
        end
    end
    if reach == nil then
        return false, "no affordable strike"
    end

    local nearest = nil
    for _,enemy in ipairs(self.enemyTokens) do
        if self.TokenIsLiveCombatant(enemy) then
            local distance = MonsterAI.TargetDistance(token, enemy)
            if nearest == nil or distance < nearest then
                nearest = distance
            end
        end
    end
    if nearest == nil then
        return false, "no live enemies"
    end
    if nearest <= reach then
        return true, "an enemy is in reach where it stands"
    end
    --No route is shorter than the straight line, so this is out of reach.
    if nearest > remainingMovement + reach then
        return false, "every enemy is too far to reach this turn"
    end

    for _,info in pairs(self:CalculateRemainingMovementPaths(token)) do
        for _,enemy in ipairs(self.enemyTokens) do
            if self.TokenIsLiveCombatant(enemy)
                and self:TargetDistanceFromLoc(token, enemy, info.loc) <= reach then
                return true, "an enemy is in reach after moving"
            end
        end
    end
    return false, "no square it can move to has an enemy in reach"
end

--fellShort: the creature moved but stopped before its planned square. The
--move then gets one more try, re-scored from where it stands next cycle; a
--second shortfall quarantines it like any other failure.
function MonsterAI:HandleMoveExecutionFailure(moveid, abilityName, err, fellShort)
    self._tmp_failedMoves = self:try_get("_tmp_failedMoves", {})
    local retried = self:try_get("_tmp_shortMoveRetries", {})
    self._tmp_shortMoveRetries = retried
    local replan = fellShort == true and not retried[moveid]
    if replan then
        retried[moveid] = true
    else
        self._tmp_failedMoves[moveid] = true
    end
    self._tmp_expectedPromptTarget = nil

	if self:try_get("_tmp_abortTurn") ~= nil then
		self:LogDecision("MOVE ABORTED", {
			ability = abilityName,
			reason = self._tmp_abortTurn,
			result = "remaining turn paused",
		})
		return g_moveResultUnsafe
	end

	if self:try_get("_tmp_actorInterrupted") ~= nil then
		local reason = self._tmp_actorInterrupted
		self._tmp_actorInterrupted = nil
		self:LogDecision("MOVE INTERRUPTED", {
			ability = abilityName,
			reason = reason,
			result = "remaining actions skipped for this actor",
		})
		return g_moveResultUnsafe
	end

    pcall(function()
        self:LogMove(self.token.properties:try_get("monster_type", ""), moveid,
            "Execution failed: " .. tostring(err))
    end)
    pcall(function()
        self:LogDecision("MOVE ERROR", {
            ability = abilityName,
            reason = "execution failed: " .. tostring(err),
            result = replan and "move re-planned from where the actor stopped"
                or "move quarantined for this actor",
        })
    end)

    if not self:WaitForAbilityIdle(5) then
        self:LogDecision("MOVE RECOVERY ERROR", {
            ability = abilityName,
            reason = "ability casts did not become idle within 5 seconds",
            result = "remaining actions skipped for this actor",
        })
        return g_moveResultUnsafe
    end

    return g_moveResultFailed
end

-- Compare complete routes to legal spaces beside enemies, then take the furthest
-- affordable step on the winning route. Straight-line distance would get stuck
-- on the wrong side of walls and can prefer an enemy we cannot actually reach.
function MonsterAI:FindAdvancePlan(token, paths)
    local mover = self:GetMovementToken(token)
    local reachable = {}
    local canMove = false
    for _,info in pairs(paths) do
        --advancing is never worth an opportunity attack to a creature that
        --avoids them (CalculateMovementPaths marks provokes).
        if (info.provokes or 0) == 0 then
            reachable[info.loc.xyfloorOnly.str] = info
            if info.cost > 0 then canMove = true end
        end
    end
    if not canMove then return nil end
    --The searches below all start from where the mover stands, so they share one
    --memoized move-cost function. It lives only for this call: nothing between
    --the searches changes the board.
    local pathCache = dmhub.CreateChargeRouteCache()
    local best = nil
    for _,enemy in ipairs(self.enemyTokens) do
        if self.TokenIsLiveCombatant(enemy) then
            if MonsterAI.TargetDistance(mover, enemy) <= 1 and mover:GetLineOfSight(enemy) > 0 then
                mover:ClearMovementArrow()
                return nil
            end
            local size = math.max(1, mover.tileSize)
            local enemySize = math.max(1, enemy.tileSize)
            for x = -size,enemySize do
                for y = -size,enemySize do
                    if x == -size or x == enemySize or y == -size or y == enemySize then
                        local goal = enemy.loc:dir(x, y)
                        if not self:MovementLocOverlapsCreature(token, goal) then
                            --The path MarkMovementArrow(goal, {}) would draw, without drawing it.
                            local pathProf = ProfBegin("engine: FindPreviewPath")
                            local path = mover:FindPreviewPath(goal, pathCache)
                            ProfEnd(pathProf)
                            local reachableGoal = false
                            if path ~= nil and path.destination.xyfloorOnly.str == goal.xyfloorOnly.str then
                                self:ExecuteWithTheoreticalMovementLoc(token, path.destination, function()
                                    reachableGoal = MonsterAI.TargetDistance(mover, enemy) <= 1 and mover:GetLineOfSight(enemy) > 0
                                end)
                            end
                            if reachableGoal then
                                --reachableGoal is only set inside the path ~= nil branch above.
                                ---@cast path -nil
                                -- Engine previews reuse their path object. Keep only value locations.
                                local dest = nil
                                for _,step in ipairs(path.steps) do
                                    local info = reachable[step.xyfloorOnly.str]
                                    if info ~= nil and info.cost > 0 then dest = info.loc end
                                end
                                if dest ~= nil and (best == nil or path.cost < best.cost) then
                                    best = {loc = dest, enemy = enemy, cost = path.cost}
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    mover:ClearMovementArrow()
    return best
end

--previewed: the caller has already shown this advance (a squad strike shows its
--advancing members with the rest of the squad), so it is not previewed again.
function MonsterAI:ExecuteAdvanceFallback(token, previewed)
    local mover = self:GetMovementToken(token)
    local paths = self:CalculateRemainingMovementPaths(token)
    local plan = self:FindAdvancePlan(token, paths)
    local advance = nil
    if plan == nil then
        advance = FindAbilityByName(token.properties:GetActivatedAbilities(), "Use Move Action")
        if advance == nil or not advance:CanAfford(token) or self:AvoidsMainAction(token) then return false end
        plan = self:FindAdvancePlan(token,
            self:CalculateMovementPaths(token, math.max(0, mover.properties:CurrentMovementSpeed())*10))
    end
    if plan == nil then return false end

    if not previewed and self.BeatPreviewsOn() then
        --an advance attacks no one, whatever Use Move Action's targeting says.
        local preview = self:BuildPlanPreview(token, {advance}, {loc = plan.loc}, function() return {} end)
        preview.title = string.format("%s advances toward %s", PreviewName(token), PreviewName(plan.enemy))
        preview.moveOnly = true
        if not self:AwaitPlanPreview(preview) then
            return false
        end
    end

    self:LogDecision("ADVANCE FALLBACK", {
        actor = self.TokenLogName(token),
        ability = advance ~= nil and advance.name or nil,
        to = self.LocLogName(plan.loc),
        targets = self.TargetsLogName({{token = plan.enemy}}),
        plan = advance ~= nil and "convert main action to Advance" or "use remaining movement",
    })
    local origin = mover.loc.str
    if advance == nil then
        --token may be a squad-mate, so its walk is budgeted from its own area.
        self:MoveToken(token, plan.loc, {maxCost = 10000, ignoreFalling = false}, true, paths)
    else
        -- Advance invokes Move Speed. Use the real cast to pay the main action,
        -- and track its movement reactions just as MoveToken does.
        local activityId = dmhub.GenerateGuid()
        local previous = creature.SetTokenAIActivity(mover.charid, activityId)
        self:SetTargetsForExpectedPrompt{casterid = token.charid, targets = {{loc = plan.loc}}}
        local ok, err = RunYieldingFunction(function()
            self:ExecuteAbility(token, advance, {{token = token}}, {symbols = {mode = 1}})
        end)
        creature.SetTokenAIActivity(mover.charid, previous)
        self._tmp_expectedPromptTarget = nil
        if not ok then error(err) end
        local completed, reason = self:WaitForMovementActivity(mover, activityId)
        if not completed then
            self._tmp_abortTurn = reason
            error(reason)
        end
    end
    self.Sleep(0.5)
    return mover.valid and mover.loc.str ~= origin
end

--Dash or shoot ---------------------------------------------------------------
--A monster that cannot reach any enemy with a melee strike this turn picks
--between a ranged attack now (a ranged strike or a ranged free strike, both a
--main action) and spending the main action on Use Move Action to close in
--for next turn's melee. It dashes when the ranged attack is worth less than
--dashOrShootRatio of its best melee strike. Damage is read from the tiers.
MonsterAI.dashOrShootRatio = 0.6

--Tier weights for a rough average roll: tier 2 is the most common result.
local g_dashTierWeights = {0.3, 0.45, 0.25}

---@param ability ActivatedAbility
---@return boolean
local function IsMeleeStrike(ability)
    return (ability:HasKeyword("Strike") and ability:HasKeyword("Melee")) or ability.name == "Melee Free Strike"
end

---@param ability ActivatedAbility
---@return boolean
local function IsRangedStrike(ability)
    return (ability:HasKeyword("Strike") or ability.name == "Ranged Free Strike") and ability:HasKeyword("Ranged")
end

--- Rough damage of one hit from the tiers' damage numbers ("5 fire damage"),
--- weighted toward tier 2. 0 for an ability with no damage tiers.
---@param ability ActivatedAbility
---@return number
function MonsterAI.ExpectedStrikeDamage(ability)
    for _,behavior in ipairs(ability.behaviors or {}) do
        if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
            local total = 0
            for i,tier in ipairs(behavior:try_get("tiers") or {}) do
                local n = tonumber(string.match(tier or "", "(%d+)%s+%a*%s*damage"))
                total = total + (n or 0)*(g_dashTierWeights[i] or 0)
            end
            return total
        end
    end
    return 0
end

--- Should this actor dash toward melee instead of attacking at range? Decided
--- once per turn, at its first move search (before it has moved), and kept.
---@param token CharacterToken
---@param abilities ActivatedAbility[]
---@return boolean
function MonsterAI:ShouldDashInsteadOfShooting(token, abilities)
    local decided = self:try_get("_tmp_dashDecision")
    if decided ~= nil then
        return decided
    end
    --a hero's ranged abilities are its real attacks, not a weak fallback.
    if MonsterAI.IsAIHero(token) then
        self._tmp_dashDecision = false
        return false
    end
    local function Decide(dash, reason, details)
        self._tmp_dashDecision = dash
        local entry = {reason = reason, result = dash and "dash toward melee" or "attack as usual"}
        for k,v in pairs(details or {}) do
            entry[k] = v
        end
        self:LogDecision("DASH OR SHOOT", entry)
        return dash
    end

    --cheap checks first: most monsters stop at one of these.
    local meleeStrikes = {}
    local melee = 0
    for _,ability in ipairs(abilities) do
        if IsMeleeStrike(ability) and ability:CanAfford(token) then
            meleeStrikes[#meleeStrikes+1] = ability
            melee = math.max(melee, MonsterAI.ExpectedStrikeDamage(ability))
        end
    end
    if melee <= 0 then
        return Decide(false, "no melee strike worth closing in for")
    end
    local dashAbility = FindAbilityByName(token.properties:GetActivatedAbilities(), "Use Move Action")
    if dashAbility == nil or not dashAbility:CanAfford(token) then
        return Decide(false, "cannot use Use Move Action")
    end

    --a melee strike that reaches an enemy this turn: no need to dash.
    for _,ability in ipairs(meleeStrikes) do
        local range = ability:GetRange(token.properties)
        for _,info in pairs(self.paths or {}) do
            if #self:FindValidTargetsOfStrike(token, ability, info.loc, range) > 0 then
                return Decide(false, "a melee strike reaches an enemy this turn")
            end
        end
    end

    --its best ranged attack now: damage times the targets it would hit.
    local ranged = 0
    for _,ability in ipairs(abilities) do
        if IsRangedStrike(ability) and ability:CanAfford(token) then
            local damage = MonsterAI.ExpectedStrikeDamage(ability)
            local numTargets = ability:GetNumTargets(token)
            local range = ability:GetRange(token.properties)
            for _,info in pairs(self.paths or {}) do
                local hits = math.min(numTargets, #self:FindValidTargetsOfStrike(token, ability, info.loc, range))
                ranged = math.max(ranged, damage*hits)
            end
        end
    end
    if ranged <= 0 then
        return Decide(false, "no ranged attack this turn; the advance handles it")
    end

    local details = {ranged = ranged, melee = melee}
    if ranged >= melee*MonsterAI.dashOrShootRatio then
        return Decide(false, "the ranged attack is worth taking", details)
    end
    --dashing must actually get it closer.
    local mover = self:GetMovementToken(token)
    local dashPaths = self:CalculateMovementPaths(token, math.max(0, mover.properties:CurrentMovementSpeed())*10)
    if self:FindAdvancePlan(token, dashPaths) == nil then
        return Decide(false, "a dash would not get it closer", details)
    end
    return Decide(true, "its ranged attack is weak next to its melee", details)
end

--- Abilities without the strikes a dashing actor gives up (both kinds: no
--- melee strike reaches this turn, and the ranged ones are not worth it).
---@param abilities ActivatedAbility[]
---@return ActivatedAbility[]
local function WithoutStrikes(abilities)
    local result = {}
    for _,ability in ipairs(abilities) do
        if not IsMeleeStrike(ability) and not IsRangedStrike(ability) then
            result[#result+1] = ability
        end
    end
    return result
end

--Move to the cheapest reachable square outside every Avoid zone, using the
--remaining movement. False when there is none.
function MonsterAI:ExecuteLeaveAvoidZone(token)
    local mover = self:GetMovementToken(token)
    local best = nil
    for _,info in pairs(self:CalculateRemainingMovementPaths(token)) do
        if info.cost > 0 and (best == nil or info.cost < best.cost)
            and not MonsterAI.InDirectiveZone("avoid", mover, info.loc) then
            best = info
        end
    end
    if best == nil then return false end

    if self.BeatPreviewsOn() then
        local preview = self:BuildPlanPreview(token, {}, {loc = best.loc}, function() return {} end)
        preview.title = string.format("%s moves out of a zone it avoids", PreviewName(token))
        preview.moveOnly = true
        if not self:AwaitPlanPreview(preview) then
            return false
        end
    end

    self:LogDecision("LEAVE AVOIDED ZONE", {
        actor = self.TokenLogName(token),
        to = self.LocLogName(best.loc),
        plan = "use remaining movement",
    })
    local origin = mover.loc.str
    self:MoveToken(token, best.loc, {maxCost = 10000, ignoreFalling = false}, true)
    self.Sleep(0.5)
    return mover.valid and mover.loc.str ~= origin
end

--Hidden reposition ----------------------------------------------------------
--A monster that is Hidden (it just used Hide) does not advance toward the
--enemy with its leftover movement: that walks it out of cover and gives
--itself away. It moves to a random reachable square where it stays hidden,
--along a route on which every square keeps it hidden, so the heroes cannot
--tell where it went. With nowhere to go it stays put.

--How many candidate destinations have their engine route checked before
--giving up (each check is one path search).
MonsterAI.hiddenRepositionRouteTries = 16

--- True when the creature has the Hidden condition.
--- @param token CharacterToken
--- @return boolean
function MonsterAI.ActorIsHidden(token)
    local hidden = false
    pcall(function() hidden = token.properties:HasNamedCondition("Hidden") == true end)
    return hidden
end

--- True when a live enemy is next to the creature, where it stands now or
--- where ExecuteWithTheoreticalMovementLoc has put it. An adjacent enemy always
--- sees a hidden creature, so hiding there is wasted.
--- @param token CharacterToken
--- @return boolean
function MonsterAI:EnemyAdjacent(token)
    local mover = self:GetMovementToken(token)
    for _,enemy in ipairs(self.enemyTokens) do
        if self.TokenIsLiveCombatant(enemy) and MonsterAI.TargetDistance(mover, enemy) <= 1 then
            return true
        end
    end
    return false
end

--- Whether `token` would stay Hidden standing at `loc`: it has concealment
--- there or cover from every relevant enemy (the Hide maneuver's own test, the
--- canhidehere symbol), and no enemy is adjacent (adjacency reveals it).
--- @param token CharacterToken
--- @param loc Loc
--- @return boolean
function MonsterAI:StaysHiddenAt(token, loc)
    local c = token.properties
    local result = false
    --The cover answer is cached on the creature for half a second; keep the
    --answer for the square it really stands on, not the last one tested.
    local cachedCover = c:try_get("_tmp_coverFromEnemies")
    self:ExecuteWithTheoreticalMovementLoc(token, loc, function()
        if self:EnemyAdjacent(token) then
            return
        end
        result = c:IsConcealed() or c:CalculateCoverFromEnemies(true).all
    end)
    c._tmp_coverFromEnemies = cachedCover
    return result
end

--- A random reachable square (with the remaining movement) where the actor
--- stays hidden, reached by an engine route that keeps it hidden on every
--- square. Returns {loc, cost} or nil.
--- @param token CharacterToken
--- @return nil|{loc: Loc, cost: number}
function MonsterAI:FindHiddenReposition(token)
    local mover = self:GetMovementToken(token)
    local paths = self:CalculateRemainingMovementPaths(token)
    local reachable = {}
    local candidates = {}
    for _,info in pairs(paths) do
        reachable[info.loc.xyfloorOnly.str] = info
        if info.cost > 0 and (info.provokes or 0) == 0 then
            candidates[#candidates+1] = info
        end
    end
    if #candidates == 0 then
        return nil
    end
    --Shuffle (Fisher-Yates) so the choice is random among the hidden squares.
    for i = #candidates,2,-1 do
        local j = math.random(1, i)
        candidates[i], candidates[j] = candidates[j], candidates[i]
    end

    local hiddenCache = {}
    local function Hidden(loc)
        local key = loc.xyfloorOnly.str
        local known = hiddenCache[key]
        if known == nil then
            --a path step carries no altitude data; use the path search's own loc.
            local info = reachable[key]
            known = self:StaysHiddenAt(token, info ~= nil and info.loc or loc)
            hiddenCache[key] = known
        end
        return known
    end

    local origin = mover.loc.xyfloorOnly.str
    local tries = 0
    local chosen = nil
    --the routes all start where the mover stands, so they share move costs.
    local pathCache = dmhub.CreateChargeRouteCache()
    for _,info in ipairs(candidates) do
        if Hidden(info.loc) then
            tries = tries + 1
            local pathProf = ProfBegin("engine: FindPreviewPath")
            local path = mover:FindPreviewPath(info.loc, pathCache)
            ProfEnd(pathProf)
            if path ~= nil and path.destination.xyfloorOnly.str == info.loc.xyfloorOnly.str then
                local covered = true
                for _,step in ipairs(path.steps) do
                    --the square it starts on is where it already hid.
                    if step.xyfloorOnly.str ~= origin and not Hidden(step) then
                        covered = false
                        break
                    end
                end
                if covered then
                    chosen = {loc = info.loc, cost = info.cost}
                    break
                end
            end
            if tries >= MonsterAI.hiddenRepositionRouteTries then
                break
            end
        end
    end
    mover:ClearMovementArrow()
    return chosen
end

--- Spend the remaining movement moving, unseen, to a random hidden square.
--- False when it did not move (no such square: it stays put and hidden).
--- No plan preview and no speech: either would tell the players it moved.
--- @param token CharacterToken
--- @return boolean
function MonsterAI:ExecuteHiddenReposition(token)
    local mover = self:GetMovementToken(token)
    local plan = self:FindHiddenReposition(token)
    if plan == nil then
        self:LogDecision("HIDDEN REPOSITION", {
            actor = self.TokenLogName(token),
            reason = "no reachable square keeps it hidden along the whole route",
            result = "stays put and hidden",
        })
        return false
    end
    self:LogDecision("HIDDEN REPOSITION", {
        actor = self.TokenLogName(token),
        from = self.LocLogName(mover.loc),
        to = self.LocLogName(plan.loc),
        plan = "use remaining movement to a random square, hidden on every square of the route",
    })
    local origin = mover.loc.str
    self:MoveToken(token, plan.loc, {maxCost = 10000, ignoreFalling = false}, true)
    return mover.valid and mover.loc.str ~= origin
end

--- True when the creature must stay on its Hold post this turn: it stands on
--- it, or a path search this frame found it can reach it.
--- @param token CharacterToken
--- @return boolean
function MonsterAI:HoldConstrains(token)
    if not MonsterAI.Holds(token) then
        return false
    end
    return self:PlanningMemo().holdActive[token.charid] == true
        or MonsterAI.InHoldZone(token, nil, self:GetMovementToken(token))
end

--An ability that puts its caster on a chosen empty square (a teleport such as
--a zone's "step to the basin"): targets an empty space and relocates.
local function IsSelfRelocation(ability)
    if ability.targetType ~= "emptyspace" and ability.targetType ~= "anyspace" then
        return false
    end
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityRelocateCreatureBehavior" then
            return true
        end
    end
    return false
end

--A free square of the post within range of a self relocation, nearest an enemy.
local function FindHoldRelocation(self, token, ability, squares)
    local range = ability:GetRange(token.properties)
    local predicate = ability:TargetLocPassesFilterPredicate(token, {}) or function(_) return true end
    local best = nil
    for _,loc in ipairs(squares) do
        if token.loc:DistanceInTiles(loc) <= range and predicate(loc)
            and not self:MovementLocOverlapsCreature(token, loc)
            and MonsterAI.InHoldZone(token, loc) then
            local distance = 999
            for _,enemy in ipairs(self.enemyTokens) do
                if self.TokenIsLiveCombatant(enemy) then
                    distance = math.min(distance, self:TargetDistanceFromLoc(token, enemy, loc))
                end
            end
            if best == nil or distance < best.distance then
                best = {loc = loc, distance = distance}
            end
        end
    end
    return best
end

--Back to the Hold post: walk onto it if it is in reach (the square nearest an
--enemy), else teleport onto it with an affordable self relocation, else walk
--as far as the remaining movement goes along the shortest route to it.
function MonsterAI:ExecuteReturnToHoldZone(token)
    local mover = self:GetMovementToken(token)
    local squares = MonsterAI.HoldSquares(token)
    if #squares == 0 then
        return false
    end

    local paths = self:CalculateRemainingMovementPaths(token)
    local plan = nil
    for _,info in pairs(paths) do
        if info.cost > 0 and MonsterAI.InHoldZone(token, info.loc, mover) then
            local distance = 999
            for _,enemy in ipairs(self.enemyTokens) do
                if self.TokenIsLiveCombatant(enemy) then
                    distance = math.min(distance, self:TargetDistanceFromLoc(token, enemy, info.loc))
                end
            end
            if plan == nil or distance < plan.distance
                or (distance == plan.distance and info.cost < plan.cost) then
                plan = {loc = info.loc, distance = distance, cost = info.cost, how = "walk onto post"}
            end
        end
    end

    if plan == nil and mover == token then
        for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
            if IsSelfRelocation(ability) and ability:CanAfford(token) then
                local found = FindHoldRelocation(self, token, ability, squares)
                if found ~= nil then
                    plan = {loc = found.loc, ability = ability, how = "relocate with " .. ability.name}
                    break
                end
            end
        end
    end

    if plan == nil then
        --the nearest few squares by straight line, then the cheapest real route.
        local reachable = {}
        for _,info in pairs(paths) do
            reachable[info.loc.xyfloorOnly.str] = info
        end
        local byDistance = {}
        for _,loc in ipairs(squares) do
            byDistance[#byDistance+1] = {loc = loc, distance = mover.loc:DistanceInTiles(loc)}
        end
        table.sort(byDistance, function(a, b) return a.distance < b.distance end)
        --the routes all start where the mover stands, so they share move costs.
        local pathCache = dmhub.CreateChargeRouteCache()
        for i=1,math.min(6, #byDistance) do
            local goal = byDistance[i].loc
            if not self:MovementLocOverlapsCreature(token, goal) then
                local path = mover:FindPreviewPath(goal, pathCache)
                if path ~= nil and path.destination.xyfloorOnly.str == goal.xyfloorOnly.str then
                    local dest = nil
                    for _,step in ipairs(path.steps) do
                        local info = reachable[step.xyfloorOnly.str]
                        if info ~= nil and info.cost > 0 then dest = info.loc end
                    end
                    if dest ~= nil and (plan == nil or path.cost < plan.cost) then
                        plan = {loc = dest, cost = path.cost, how = "walk toward post"}
                    end
                end
            end
        end
        mover:ClearMovementArrow()
    end
    if plan == nil then
        return false
    end

    if self.BeatPreviewsOn() then
        local preview = self:BuildPlanPreview(token, plan.ability ~= nil and {plan.ability} or {},
            {loc = plan.loc}, function() return {} end)
        preview.title = string.format("%s returns to the zone it holds", PreviewName(token))
        preview.moveOnly = true
        if not self:AwaitPlanPreview(preview) then
            return false
        end
    end

    self:LogDecision("RETURN TO HELD ZONE", {
        actor = self.TokenLogName(token),
        ability = plan.ability ~= nil and plan.ability.name or nil,
        to = self.LocLogName(plan.loc),
        plan = plan.how,
    })
    local origin = mover.loc.str
    if plan.ability ~= nil then
        self:ExecuteAbility(token, plan.ability, {{loc = plan.loc}}, {sleep = 0.5})
    else
        self:MoveToken(token, plan.loc, {maxCost = 10000, ignoreFalling = false}, true)
        self.Sleep(0.5)
    end
    return mover.valid and mover.loc.str ~= origin
end

--Retreat ---------------------------------------------------------------------
--A creature an Encounter Script wants to retreat (MonsterAI.WantsToRetreat)
--runs for a Retreat zone and leaves the map once it stands in one. Its turn is
--a few steps, each re-planned from where it then stands (PlanRetreat):
--  walk       its move action, keeping the main action for a parting strike;
--  dash       its main action spent on Use Move Action (after any walking);
--  disengage  Disengage (a shift, so no opportunity attacks) then dash.
--A way that reaches the zone this turn beats one that does not; then the one
--provoking the fewest opportunity attacks; then one that keeps the main
--action; then the shortest. With no way in this turn it gets as close as it
--can, still avoiding opportunity attacks first. Opportunity attacks are
--counted along the engine's route, step by step (OpportunityAttacksAlongRoute).

--What a creature shouts as it starts to retreat (one at random).
MonsterAI.retreatSpeech = {"Retreat!", "Run!", "I need to get out of here!"}
--How many Retreat zone squares (nearest first, by straight line) get a route
--checked per starting square. Each check is one engine path search.
MonsterAI.retreatRouteTries = 6

--charid -> queue guid of the combat it shouted in, so each creature shouts once.
local g_retreatAnnounced = {}

--- How many enemies get an opportunity attack on a creature walking (not
--- shifting) along steps: each enemy whose reach a step leaves, once.
--- @param token CharacterToken
--- @param steps Loc[] the route, its first entry where the creature starts
--- @param enemies CharacterToken[] from OpportunityAttackCapableEnemies
--- @return integer
function MonsterAI:OpportunityAttacksAlongRoute(token, steps, enemies)
    local mover = self:GetMovementToken(token)
    local struck = {}
    local count = 0
    for i=2,#steps do
        for _,enemy in ipairs(enemies) do
            if not struck[enemy.charid]
                and self:TargetDistanceFromLoc(mover, enemy, steps[i-1]) <= 1
                and self:TargetDistanceFromLoc(mover, enemy, steps[i]) > 1 then
                struck[enemy.charid] = true
                count = count + 1
            end
        end
    end
    return count
end

--The engine's route from where the mover stands (or is imagined to stand) to
--goal, as plain locs, or nil. cache: the PlanRetreat call's LuaChargeRouteCache.
local function RetreatRoute(mover, goal, cache)
    local pathProf = ProfBegin("engine: FindPreviewPath")
    local path = mover:FindPreviewPath(goal, cache)
    ProfEnd(pathProf)
    if path == nil or path.destination.xyfloorOnly.str ~= goal.xyfloorOnly.str then
        return nil
    end
    local steps = {}
    for _,step in ipairs(path.steps) do
        steps[#steps+1] = step
    end
    return steps
end

--The last step of a route inside an area from CalculateMovementPaths: its
--index and the area's loc there (which carries the altitude a step lacks).
local function FurthestStepInArea(steps, area)
    local index, loc = 1, nil
    for i,step in ipairs(steps) do
        local info = area[step.xyfloorOnly.str]
        if info ~= nil then
            index, loc = i, info.loc
        end
    end
    return index, loc
end

--An area from CalculateMovementPaths keyed by square, for route lookups.
local function AreaBySquare(paths)
    local result = {}
    for _,info in pairs(paths) do
        result[info.loc.xyfloorOnly.str] = info
    end
    return result
end

--Is option a better way out than option b? (see the section comment)
local function BetterRetreat(a, b)
    if b == nil then
        return true
    end
    if a.reaches ~= b.reaches then
        return a.reaches
    end
    if a.provokes ~= b.provokes then
        return a.provokes < b.provokes
    end
    if a.reaches then
        if a.keepsMain ~= b.keepsMain then
            return a.keepsMain
        end
        return a.length < b.length
    end
    if a.remaining ~= b.remaining then
        return a.remaining < b.remaining
    end
    return a.keepsMain and not b.keepsMain
end

--- This creature's best next step toward a Retreat zone, or nil when no
--- route reaches one at all. The plan is
--- { kind = "walk"|"dash"|"disengage", loc = where this step ends,
---   reaches, provokes, keepsMain, remaining, length }.
--- @param token CharacterToken
--- @return table|nil
function MonsterAI:PlanRetreat(token)
    local mover = self:GetMovementToken(token)
    local props = mover.properties
    local abilities = token.properties:GetActivatedAbilities()
    local speed = math.max(0, props:CurrentMovementSpeed())
    local moved = props:DistanceMovedThisTurn()
    local dash = FindAbilityByName(abilities, "Use Move Action")
    local canDash = dash ~= nil and dash:CanAfford(token)
    local disengage = mover == token and FindAbilityByName(abilities, "Disengage") or nil
    local canDisengage = disengage ~= nil and moved <= 0 and canDash and disengage:CanAfford(token)
    local mainLeft = canDash
    local enemies = self:OpportunityAttackCapableEnemies(mover)

    --the Retreat squares to try, nearest first, free of other creatures.
    local goals = {}
    for _,loc in ipairs(MonsterAI.RetreatSquares(token)) do
        if not self:MovementLocOverlapsCreature(token, loc) then
            goals[#goals+1] = {loc = loc, distance = mover.loc:DistanceInTiles(loc)}
        end
    end
    table.sort(goals, function(a, b) return a.distance < b.distance end)

    local walkArea = AreaBySquare(self:CalculateRemainingMovementPaths(token))
    local dashArea = canDash and AreaBySquare(self:CalculateMovementPaths(token,
        (math.max(0, speed - moved) + speed)*10)) or nil

    --Route searches share move costs by the spot they start from; nothing in
    --this call changes the board.
    local pathCache = dmhub.CreateChargeRouteCache()
    local best = nil
    local function Consider(option)
        if BetterRetreat(option, best) then
            best = option
        end
    end

    --walking, then dashing, from where it stands.
    for i=1,math.min(#goals, MonsterAI.retreatRouteTries) do
        local steps = RetreatRoute(mover, goals[i].loc, pathCache)
        if steps ~= nil then
            local walkIndex, walkLoc = FurthestStepInArea(steps, walkArea)
            local walkSteps = {}
            for j=1,walkIndex do walkSteps[j] = steps[j] end
            Consider{
                kind = "walk",
                loc = walkLoc,
                reaches = walkIndex == #steps,
                provokes = self:OpportunityAttacksAlongRoute(token, walkSteps, enemies),
                keepsMain = mainLeft,
                remaining = #steps - walkIndex,
                length = #steps,
            }
            if dashArea ~= nil and walkIndex < #steps then
                local dashIndex = FurthestStepInArea(steps, dashArea)
                if dashIndex > walkIndex then
                    local dashSteps = {}
                    for j=1,dashIndex do dashSteps[j] = steps[j] end
                    Consider{
                        kind = "dash",
                        --the walk first when it gets anywhere; the dash comes next step.
                        loc = walkIndex > 1 and walkLoc or nil,
                        goal = steps[dashIndex],
                        reaches = dashIndex == #steps,
                        provokes = self:OpportunityAttacksAlongRoute(token, dashSteps, enemies),
                        keepsMain = false,
                        remaining = #steps - dashIndex,
                        length = #steps,
                    }
                end
            end
        end
    end

    --Disengage (a shift: no opportunity attacks) to a square out of every
    --enemy's reach where possible, then dash from there.
    if canDisengage then
        ---@cast disengage ActivatedAbility
        local range = disengage:GetRange(token.properties)
        local predicate = disengage:TargetLocPassesFilterPredicate(token, {}) or function(_) return true end
        local shiftArea = AreaBySquare(self:CalculateMovementPaths(token, range*10, {"shift"}))
        for _,info in pairs(shiftArea) do
            local loc = info.loc
            if info.cost > 0 and predicate(loc) and not self:MovementLocOverlapsCreature(token, loc) then
                if MonsterAI.InRetreatZone(token, loc, mover) then
                    Consider{kind = "disengage", loc = loc, reaches = true, provokes = 0,
                        keepsMain = true, remaining = 0, length = 1}
                else
                    self:ExecuteWithTheoreticalMovementLoc(token, loc, function()
                        local area = AreaBySquare(self:CalculateMovementPaths(token, speed*10))
                        for i=1,math.min(#goals, math.max(2, MonsterAI.retreatRouteTries//2)) do
                            local steps = RetreatRoute(mover, goals[i].loc, pathCache)
                            if steps ~= nil then
                                local index = FurthestStepInArea(steps, area)
                                local dashSteps = {}
                                for j=1,index do dashSteps[j] = steps[j] end
                                Consider{
                                    kind = "disengage",
                                    loc = loc,
                                    reaches = index == #steps,
                                    provokes = self:OpportunityAttacksAlongRoute(token, dashSteps, enemies),
                                    keepsMain = false,
                                    remaining = #steps - index,
                                    length = #steps + 1,
                                }
                            end
                        end
                    end)
                end
            end
        end
    end
    mover:ClearMovementArrow()
    return best
end

--- A parting strike from where the creature stands: the best strike the
--- normal move search finds with no movement and no charge. Minions never
--- take one (their strike is the squad's). True when it struck.
--- @param token CharacterToken
--- @return boolean
function MonsterAI:RetreatStrikeInPlace(token)
    if token.properties.minion then
        return false
    end
    local mover = self:GetMovementToken(token)
    local here = mover.loc
    self.token = token
    self.paths = {[{here.x, here.y}] = {loc = here, cost = 0}}
    self._tmp_retreatStrikeOnly = true
    self._tmp_noCharge = true
    local result = nil
    local ok, err = RunYieldingFunction(function()
        result = self:FindAndExecuteMove()
    end)
    self._tmp_retreatStrikeOnly = false
    self._tmp_noCharge = false
    if not ok then
        error(err)
    end
    return result == g_moveResultExecuted
end

--Spend the main action on Use Move Action to move to loc, as the advance
--fallback does, waiting for the movement's reactions.
function MonsterAI:RetreatDashTo(token, loc)
    local mover = self:GetMovementToken(token)
    local dash = FindAbilityByName(token.properties:GetActivatedAbilities(), "Use Move Action")
    if dash == nil or not dash:CanAfford(token) then
        return
    end
    local activityId = dmhub.GenerateGuid()
    local previous = creature.SetTokenAIActivity(mover.charid, activityId)
    self:SetTargetsForExpectedPrompt{casterid = token.charid, targets = {{loc = loc}}}
    local ok, err = RunYieldingFunction(function()
        self:ExecuteAbility(token, dash, {{token = token}}, {symbols = {mode = 1}})
    end)
    creature.SetTokenAIActivity(mover.charid, previous)
    self._tmp_expectedPromptTarget = nil
    if not ok then error(err) end
    local completed, reason = self:WaitForMovementActivity(mover, activityId)
    if not completed then
        self._tmp_abortTurn = reason
        error(reason)
    end
end

--- The creature stands in a Retreat zone: it leaves the map (the engine fades
--- it out) and the escape is noted on the combat (LiveEncounter:RecordRetreat).
--- @param token CharacterToken
function MonsterAI:ExitThroughRetreatZone(token)
    self:LogDecision("RETREAT ESCAPED", {
        actor = self.TokenLogName(token),
        from = self.LocLogName(self:GetMovementToken(token).loc),
        result = "leaves the map",
    })
    local live = rawget(_G, "LiveEncounter")
    if live ~= nil and live.RecordCurrentRetreat ~= nil then
        live.RecordCurrentRetreat(token)
    end
    --despawn, not delete: the creature's record stays, as for a removed monster.
    token.despawned = true
    dmhub:UploadInitiativeQueue()
    self.Sleep(0.6)
end

--- Play a retreating creature's turn. False when it has no way to any
--- Retreat zone, so it fights as usual instead.
--- @param token CharacterToken
--- @param shout boolean whether it may shout as it starts to run
--- @return boolean
function MonsterAI:ExecuteRetreat(token, shout)
    local mover = self:GetMovementToken(token)
    local struck = false

    if not MonsterAI.InRetreatZone(token, nil, mover) and self:PlanRetreat(token) == nil then
        self:LogDecision("RETREAT", {
            actor = self.TokenLogName(token),
            reason = "no route to any Retreat zone",
            result = "fights instead",
        })
        return false
    end

    local q = dmhub.initiativeQueue
    local combat = q ~= nil and tostring(q:try_get("guid")) or ""
    if shout and g_retreatAnnounced[token.charid] ~= combat then
        g_retreatAnnounced[token.charid] = combat
        self:NarrateAndWait{actor = token, retreat = true, title = PreviewName(token) .. " retreats"}
        self:Speech(token, self:VoiceLines(token, "retreat", MonsterAI.retreatSpeech))
    end

    for _=1,6 do
        if not self.TokenIsLiveCombatant(token) or self:try_get("_tmp_abortTurn") ~= nil then
            return true
        end
        if self:TurnTakenBeforeMove() then
            return true
        end
        if MonsterAI.InRetreatZone(token, nil, mover) then
            if not struck then
                struck = true
                self:RetreatStrikeInPlace(token)
            end
            if self.TokenIsLiveCombatant(token) then
                self:ExitThroughRetreatZone(token)
            end
            return true
        end

        local plan = self:PlanRetreat(token)
        if plan == nil then
            break
        end
        self:LogDecision("RETREAT", {
            actor = self.TokenLogName(token),
            plan = plan.kind,
            to = plan.loc ~= nil and self.LocLogName(plan.loc) or (plan.goal ~= nil and self.LocLogName(plan.goal) or nil),
            reason = string.format("%s; %d opportunity attack(s); %d square(s) left after this turn%s",
                plan.reaches and "reaches a Retreat zone this turn" or "cannot reach a Retreat zone this turn",
                plan.provokes, plan.remaining, plan.keepsMain and "; keeps its main action" or ""),
        })

        --a way out that keeps the main action: take the parting strike first.
        if plan.keepsMain and not struck then
            struck = true
            if self:RetreatStrikeInPlace(token) then
                goto continue
            end
        end

        do
            local origin = mover.loc.str
            if plan.kind == "disengage" then
                local disengage = FindAbilityByName(token.properties:GetActivatedAbilities(), "Disengage")
                if disengage == nil then break end
                self:ExecuteAbility(token, disengage, {{loc = plan.loc}}, {sleep = 0.3})
            elseif plan.kind == "dash" and plan.loc == nil then
                self:RetreatDashTo(token, plan.goal)
                self.Sleep(0.3)
            elseif plan.loc ~= nil then
                self:MoveToken(token, plan.loc, {maxCost = 10000, ignoreFalling = false}, true)
                self.Sleep(0.3)
            end
            if not mover.valid or mover.loc.str == origin then
                break
            end
        end
        ::continue::
    end

    --could not get all the way: a parting strike if it still has one.
    if not struck and self.TokenIsLiveCombatant(token) and self:try_get("_tmp_abortTurn") == nil
        and not self:TurnTakenBeforeMove() then
        self:RetreatStrikeInPlace(token)
    end
    return true
end

--Plan preview, host side --------------------------------------------------
--Each unit of a turn is described as a preview before it runs, then
--AwaitPlanPreview shows it to the table (see PREVIEW_DOC) and waits for
--Proceed. A preview is:
--  title:   banner text
--  actor:   the token whose plan it is (its card is shown; hidden actors are not previewed)
--  ability: the ability whose card to show, or nil
--  moves:   {token, to = Loc, via = nil|Loc} movement arrows
--  attacks: {token, from = Loc, target = token, label} attack arrows
--  area, areaCenter: an area ability's LuaShape and the square it is aimed at
--  moveOnly: true when it only moves (an advance), so the ability card alone is not worth a pause
--  variation: "melee"/"ranged" for a dual melee/ranged ability, the half its card shows

--- Which half of a dual melee/ranged ability the cast will use, so the preview
--- card shows that one rather than the creature's stance. Mirrors ExecuteAbility:
--- melee when every target is within melee range of `from`, else ranged.
--- Returns nil for an ordinary ability, or when there are no targets to judge by.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param targets {token: CharacterToken}[]
--- @param from Loc|nil where the creature strikes from
--- @return nil|"melee"|"ranged"
function MonsterAI:PreviewCastVariation(token, ability, targets, from)
    if ability:try_get("isMeleeVariation") then
        return "melee"
    elseif ability:try_get("isRangedVariation") then
        return "ranged"
    elseif not ability.meleeAndRanged or #targets == 0 then
        return nil
    end
    local meleeRange = ability.meleeVariation:GetRange(token.properties)
    for _,target in ipairs(targets) do
        local distance = from ~= nil and self:TargetDistanceFromLoc(token, target.token, from)
            or MonsterAI.TargetDistance(token, target.token)
        if distance > meleeRange then
            return "ranged"
        end
    end
    return "melee"
end

--- Describe one move: the actor goes to plan.loc (unless already there) and
--- uses the last of `abilities` on the plan's targets. A plan that names no
--- targets gets the ones the standard execute picks after moving, or the ones
--- pickTargets(token, ability, loc) returns.
--- @param token CharacterToken
--- @param abilities nil|ActivatedAbility[]
--- @param plan nil|table the move's scoring info
--- @param pickTargets nil|fun(token: CharacterToken, ability: ActivatedAbility, loc: Loc): table|nil nil = use the default search
--- @return table preview
function MonsterAI:BuildPlanPreview(token, abilities, plan, pickTargets)
    abilities = abilities or {}
    local ability = abilities[#abilities]
    local mover = self:GetMovementToken(token) or token
    local planLoc = plan ~= nil and plan.loc or nil
    local moveTo = planLoc
    if moveTo ~= nil and self:MovementTokenIsAtLoc(token, moveTo) then
        moveTo = nil
    end

    local targets = {}
    if plan ~= nil then
        targets = PreviewTargets(plan.targets)
        if #targets == 0 then
            targets = PreviewTargets(plan.target)
        end
        --The targets the strike planner chose from this square while scoring
        --the move; the move's execute picks them the same way.
        --A dual melee/ranged move can plan with one of its variations
        --(the Death Cultist plans Death Scythe ranged), so look there too.
        if #targets == 0 and ability ~= nil and planLoc ~= nil and type(plan.strikePlans) == "table" then
            local planned = {ability}
            if ability.meleeAndRanged then
                planned[2] = ability.rangedVariation
                planned[3] = ability.meleeVariation
            end
            for _,plannedAbility in ipairs(planned) do
                local byLoc = plan.strikePlans[plannedAbility]
                if byLoc ~= nil and byLoc[planLoc.str] ~= nil then
                    targets = PreviewTargets(byLoc[planLoc.str])
                    break
                end
            end
        end
    end
    if #targets == 0 and ability ~= nil then
        local from = planLoc or mover.loc
        local picked = pickTargets ~= nil and pickTargets(token, ability, from) or nil
        if picked ~= nil then
            targets = PreviewTargets(picked)
        elseif ability.targetType == "target" then
            local candidates = self:FindValidTargetsOfStrike(token, ability, from)
            candidates = self:SelectChargeTargets(token, ability, candidates)
            for i=1,math.min(ability:GetNumTargets(token), #candidates) do
                targets[#targets+1] = {token = candidates[i].token, charge = candidates[i].charge}
            end
        elseif ability.targetType == "all" then
            local range = ability:GetRange(token.properties)
            for _,enemy in ipairs(self.enemyTokens or {}) do
                if self.TokenIsLiveCombatant(enemy)
                    and self:TargetDistanceFromLoc(token, enemy, from) <= range then
                    targets[#targets+1] = {token = enemy}
                end
            end
        end
    end

    --A charge moves on from the planned square as part of the ability.
    local chargeLoc = nil
    for _,target in ipairs(targets) do
        if target.charge ~= nil then
            chargeLoc = target.charge
            break
        end
    end

    local preview = {actor = token, actors = {token}, actorName = PreviewName(token),
        ability = ability, moves = {}, attacks = {}, targets = {}, charging = chargeLoc ~= nil}
    if ability ~= nil then
        preview.variation = self:PreviewCastVariation(token, ability, targets, chargeLoc or planLoc or mover.loc)
    end
    if chargeLoc ~= nil then
        preview.moves[1] = {token = mover, to = chargeLoc, via = moveTo}
    elseif moveTo ~= nil then
        preview.moves[1] = {token = mover, to = moveTo}
    end

    --An area ability shows its area, and whoever is caught in it, instead of
    --an attack arrow per target.
    if ability ~= nil then
        preview.area, preview.areaCenter = self:BuildPlanArea(token, ability, plan)
        if preview.area ~= nil then
            targets = {}
        end
    end

    local from = chargeLoc or planLoc or mover.loc
    local names = {}
    for _,target in ipairs(targets) do
        if self.TokenIsLiveCombatant(target.token) then
            if target.token.charid ~= token.charid then
                preview.attacks[#preview.attacks+1] = {
                    token = token,
                    from = from,
                    target = target.token,
                    label = ability ~= nil and ability.name or nil,
                    friendly = dmhub.TokensAreFriendly(token, target.token),
                }
            end
            preview.targets[#preview.targets+1] = target.token
            names[#names+1] = PreviewName(target.token)
        end
    end

    --Tell the card whether this will be cast as melee or ranged, by the same
    --rule the cast uses: melee only when every target is a legal melee strike.
    if ability ~= nil and ability.meleeAndRanged and #preview.targets > 0 then
        preview.variation = "melee"
        self:ExecuteWithTheoreticalMovementLoc(token, from, function()
            for _,target in ipairs(preview.targets) do
                if not self:StrikePairIsLegal(ability.meleeVariation, token, target) then
                    preview.variation = "ranged"
                    break
                end
            end
        end)
    end

    local abilityNames = {}
    for _,a in ipairs(abilities) do
        abilityNames[#abilityNames+1] = a.name
    end
    local title = PreviewName(token)
    if #abilityNames > 0 then
        title = title .. ": " .. table.concat(abilityNames, " + ")
    elseif #preview.moves > 0 then
        title = title .. " moves"
    end
    if #names > 0 then
        title = title .. " on " .. table.concat(names, ", ")
    end
    preview.title = title
    return preview
end

--Area target types the preview can rebuild, and the engine shape for each.
local g_previewAreaShapes = {cube = "cube", line = "line", cone = "cone", sphere = "sphere", cylinder = "cylinder"}

--A plan field that is already the area (a LuaShape), or nil.
local function PlanShapeField(plan)
    for _,key in ipairs({"area", "targetArea"}) do
        local value = plan[key]
        if type(value) == "userdata" then
            --only a LuaShape has locations; anything else fails the read below.
            ---@cast value LuaShape
            local ok, locs = pcall(function() return value.locations end)
            if ok and type(locs) == "table" then
                return value
            end
        end
    end
    return nil
end

--The square a plan aims its area at: the cube centre or the line's end.
local function PlanAreaPoint(plan)
    local point = plan.center or plan.targetLoc
    if point == nil and type(plan.cube) == "table" then
        point = plan.cube.loc
    end
    if point == nil and type(plan.line) == "table" then
        point = plan.line.targetLoc
    end
    return point
end

--- The area an area ability in this plan will cover, or nil when the ability
--- is not a placed area or the plan does not say where it goes. Built the way
--- the AI's own cube and line planners build it, from where the caster will
--- stand (plan.locOverride, else plan.loc) toward the square the plan aims at.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param plan nil|table
--- @return nil|LuaShape area
--- @return nil|Loc center the square it is aimed at, when the plan names one
function MonsterAI:BuildPlanArea(token, ability, plan)
    local shape = g_previewAreaShapes[ability.targetType]
    if shape == nil or plan == nil then
        return nil
    end
    local point = PlanAreaPoint(plan)
    local area = PlanShapeField(plan)
    if area ~= nil then
        return area, point
    end
    if point == nil then
        return nil
    end
    local casterLoc = plan.locOverride or plan.loc
    local altitudeLoc = shape == "cube" and point.withGroundAltitude or (casterLoc or token.loc)
    local ok, result = pcall(dmhub.CalculateShape, {
        shape = shape,
        targetPoint = token:PosAtLoc(point),
        token = token,
        range = ability:GetRange(token.properties),
        radius = ability:GetRadius(token.properties),
        locOverride = casterLoc,
        checklos = shape == "line",
        altitude = altitudeLoc.altitude * dmhub.unitsPerSquare,
    })
    if ok and result ~= nil then
        return result, point
    end
    return nil
end

--- Describe a start-of-turn Malice ability: its card, whom it affects, and
--- the Malice it spends. A plan that names its targets or its area shows
--- those; otherwise the targets are the ones the cast picks when it is given
--- none: everyone the ability's filter accepts (within range for a burst),
--- or the caster for a self ability.
--- @param caster CharacterToken
--- @param ability ActivatedAbility
--- @param scoringInfo nil|table
--- @return table preview
function MonsterAI:BuildMalicePreview(caster, ability, scoringInfo)
    local plan = type(scoringInfo) == "table" and scoringInfo or nil
    local preview = self:BuildPlanPreview(caster, {ability}, plan, function(token, castAbility)
        if castAbility.targetType == "self" then
            return {{token = token}}
        end
        if castAbility.targetType ~= "all" and castAbility.targetType ~= "map" then
            return nil
        end
        local range = nil
        if castAbility.targetType == "all" then
            range = castAbility:GetRange(token.properties)
        end
        local result = {}
        for _,other in ipairs(dmhub.allTokens) do
            if self.TokenIsLiveCombatant(other)
                and castAbility:TargetPassesFilter(token, other, {mode = 1})
                and (range == nil or MonsterAI.TargetDistance(other, token) <= range) then
                result[#result+1] = {token = other}
            end
        end
        return result
    end)
    preview.malice = {
        cost = SynthesizedMaliceCost(caster, ability),
        pool = CharacterResource.GetMalice(),
    }
    return preview
end

--- Describe a minion squad's strike: every member's move into position (and
--- charge), each member's attack, and where the members that cannot reach a
--- target will advance to.
--- @param plans table[] the squad's member plans ({token, ability, option = {loc, token, charge}})
--- @param advancers CharacterToken[] members that will advance instead
--- @param ability ActivatedAbility the squad's signature ability
--- @return table preview
function MonsterAI:BuildSquadPreview(plans, advancers, ability)
    local preview = {ability = ability, actors = {}, moves = {}, attacks = {}}
    local names = {}
    local named = {}
    for _,plan in ipairs(plans) do
        local member = plan.token
        preview.actor = preview.actor or member
        preview.actors[#preview.actors+1] = member
        local mover = self:GetMovementToken(member) or member
        local loc = plan.option.loc
        local moveTo = loc
        if moveTo ~= nil and self:MovementTokenIsAtLoc(member, moveTo) then
            moveTo = nil
        end
        local charge = plan.option.charge
        if charge ~= nil then
            preview.moves[#preview.moves+1] = {token = mover, to = charge, via = moveTo}
        elseif moveTo ~= nil then
            preview.moves[#preview.moves+1] = {token = mover, to = moveTo}
        end
        local target = plan.option.token
        preview.attacks[#preview.attacks+1] = {
            token = member,
            from = charge or loc or mover.loc,
            target = target,
            label = (plan.ability or ability).name,
        }
        if target ~= nil and target.valid and not named[target.charid] then
            named[target.charid] = true
            names[#names+1] = PreviewName(target)
        end
    end
    for _,member in ipairs(advancers) do
        preview.actor = preview.actor or member
        preview.actors[#preview.actors+1] = member
        pcall(function()
            local advancePlan = self:FindAdvancePlan(member, self:CalculateRemainingMovementPaths(member))
            if advancePlan ~= nil and not self:MovementTokenIsAtLoc(member, advancePlan.loc) then
                preview.moves[#preview.moves+1] = {token = self:GetMovementToken(member) or member, to = advancePlan.loc}
            end
        end)
    end

    local kind = nil
    if preview.actor ~= nil and preview.actor.properties ~= nil then
        kind = preview.actor.properties:try_get("monster_type")
    end
    if type(kind) ~= "string" or kind == "" then
        kind = PreviewName(preview.actor)
    end
    --the squad's own name ("Clawfish Squad 1"), as its Stamina bar shows it.
    local squadName = nil
    if preview.actor ~= nil and preview.actor.properties ~= nil then
        pcall(function() squadName = preview.actor.properties:MinionSquad() end)
    end
    preview.actorName = type(squadName) == "string" and squadName or (kind .. " squad")
    --what narration matches on (MonsterAI:NarrateBeat).
    preview.squad = true
    for _,plan in ipairs(plans) do
        if plan.option.charge ~= nil then
            preview.charging = true
        end
    end
    if #plans == 0 then
        preview.title = string.format("%s squad advances", kind)
        preview.moveOnly = true
    else
        preview.title = string.format("%s squad: %s", kind, ability.name)
        if #names > 0 then
            preview.title = preview.title .. " on " .. table.concat(names, ", ")
        end
    end
    return preview
end

--- The area for the preview document: its squares, the creatures caught in
--- it that the players can see, a square to centre the camera on, and the
--- ability's shape name ("Cube").
--- @param area LuaShape
--- @param center nil|Loc the square the area is aimed at (else the middle of its squares)
--- @param ability nil|ActivatedAbility
--- @return table
function MonsterAI:PlanAreaDocument(area, center, ability)
    local locs = {}
    local sumx, sumy = 0, 0
    for _,loc in ipairs(area.locations or {}) do
        locs[#locs+1] = loc.str
        sumx = sumx + loc.x
        sumy = sumy + loc.y
    end
    local caught = {}
    pcall(function()
        for _,other in pairs(dmhub.tokenInfo.TokensInShape(area)) do
            if self.TokenIsLiveCombatant(other) and not HiddenFromPlayers(other) then
                caught[#caught+1] = other.charid
            end
        end
    end)
    local centerx, centery = nil, nil
    if center ~= nil then
        centerx, centery = center.x, center.y
    elseif #locs > 0 then
        centerx, centery = math.floor(sumx/#locs + 0.5), math.floor(sumy/#locs + 0.5)
    end
    local shapeName = ability ~= nil and tostring(ability.targetType) or "area"
    return {
        shape = shapeName:sub(1, 1):upper() .. shapeName:sub(2),
        locs = locs,
        caught = caught,
        x = centerx,
        y = centery,
    }
end

--dev:aicamera frames each beat of a monster turn from its preview: before a
--move runs, the camera fits where its actors stand, where they will move,
--whom they target and the area they hit. A previewed move is the one about
--to execute, so the AI already knows all of this before anything happens.

--- The squares a previewed move involves, as a tile rectangle (x2/y2
--- exclusive) and a world rectangle around the same things, for checking
--- what is already in view. Hidden creatures are left out so the camera
--- never gives one away. Returns nil when nothing the players can see is
--- involved.
--- @param preview table see BuildPlanPreview
--- @return nil|{x1: number, y1: number, x2: number, y2: number} tiles
--- @return nil|{x1: number, y1: number, x2: number, y2: number} world
function MonsterAI:BeatSquares(preview)
    local tiles, world = nil, nil
    local function addTile(loc)
        if loc == nil then
            return
        end
        if tiles == nil then
            tiles = {x1 = loc.x, y1 = loc.y, x2 = loc.x + 1, y2 = loc.y + 1}
        else
            tiles.x1 = math.min(tiles.x1, loc.x)
            tiles.y1 = math.min(tiles.y1, loc.y)
            tiles.x2 = math.max(tiles.x2, loc.x + 1)
            tiles.y2 = math.max(tiles.y2, loc.y + 1)
        end
    end
    local function addWorld(pos, half)
        if pos == nil then
            return
        end
        if world == nil then
            world = {x1 = pos.x - half, y1 = pos.y - half, x2 = pos.x + half, y2 = pos.y + half}
        else
            world.x1 = math.min(world.x1, pos.x - half)
            world.y1 = math.min(world.y1, pos.y - half)
            world.x2 = math.max(world.x2, pos.x + half)
            world.y2 = math.max(world.y2, pos.y + half)
        end
    end
    --a creature where it stands now.
    local function addToken(token)
        if not self.TokenIsLiveCombatant(token) or HiddenFromPlayers(token) then
            return
        end
        local locs = token.locsOccupying
        if locs == nil or #locs == 0 then
            locs = {token.loc}
        end
        for _,loc in ipairs(locs) do
            addTile(loc)
        end
        addWorld(token.pos, (token.tileSize or 1)*0.5)
    end
    --a creature where a move will put it.
    local function addTokenAt(token, loc)
        if loc == nil or token == nil or not token.valid or HiddenFromPlayers(token) then
            return
        end
        for _,occupied in ipairs(token:LocsOccupyingWhenAt(loc) or {loc}) do
            addTile(occupied)
        end
        addWorld(token:PosAtLoc(loc), (token.tileSize or 1)*0.5)
    end

    local actors = preview.actors
    if actors == nil or #actors == 0 then
        actors = {preview.actor}
    end
    for _,actor in ipairs(actors) do
        addToken(actor)
    end
    for _,move in ipairs(preview.moves or {}) do
        addTokenAt(move.token, move.via)
        addTokenAt(move.token, move.to)
    end
    for _,target in ipairs(preview.targets or {}) do
        addToken(target)
    end
    for _,attack in ipairs(preview.attacks or {}) do
        addToken(attack.target)
    end
    local area = preview.area
    local caster = preview.actor
    if area ~= nil and caster ~= nil and caster.valid then
        local ok, locs = pcall(function() return area.locations end)
        if ok and type(locs) == "table" then
            for _,loc in ipairs(locs) do
                addTile(loc)
                addWorld(caster:PosAtLoc(loc), 0.5)
            end
        end
    end
    if tiles == nil or world == nil then
        return nil
    end
    return tiles, world
end

--- The shot for one beat, from the squares it involves (BeatSquares) and the
--- shared frame (SharedCameraFrame). One square of margin goes round them.
---   hold: everything is already in the frame, so the camera stays and only
---         the players are brought to it.
---   pan:  it fits at this zoom, so the camera glides to the square x, y.
---   zoom: it is too big, so the camera fits rect, a 16:9 block of squares.
--- hold is how long to wait for the camera: 0.5 s when it stays, else 1.5 s
--- plus up to 1.5 s more for a camera that travels a frame's width or more.
--- @param tiles {x1: number, y1: number, x2: number, y2: number}
--- @param world {x1: number, y1: number, x2: number, y2: number}
--- @param frame nil|{x1: number, y1: number, x2: number, y2: number}
--- @return nil|{kind: string, x: nil|number, y: nil|number, rect: nil|table, hold: number}
function MonsterAI.BeatShot(tiles, world, frame)
    if frame == nil then
        return nil
    end
    local margin = 1
    local wx1, wy1 = world.x1 - margin, world.y1 - margin
    local wx2, wy2 = world.x2 + margin, world.y2 + margin
    if wx1 >= frame.x1 and wx2 <= frame.x2 and wy1 >= frame.y1 and wy2 <= frame.y2 then
        return {kind = "hold", hold = 0.5}
    end

    local frameWidth, frameHeight = frame.x2 - frame.x1, frame.y2 - frame.y1
    local dx = (wx1 + wx2)*0.5 - (frame.x1 + frame.x2)*0.5
    local dy = (wy1 + wy2)*0.5 - (frame.y1 + frame.y2)*0.5
    local travel = math.sqrt(dx*dx + dy*dy)
    local hold = 1.5 + 1.5*math.min(1, travel/frameWidth)

    if wx2 - wx1 <= frameWidth and wy2 - wy1 <= frameHeight then
        return {
            kind = "pan",
            x = math.floor((tiles.x1 + tiles.x2 - 1)*0.5 + 0.5),
            y = math.floor((tiles.y1 + tiles.y2 - 1)*0.5 + 0.5),
            hold = hold,
        }
    end

    local x1, y1 = tiles.x1 - margin, tiles.y1 - margin
    local x2, y2 = tiles.x2 + margin, tiles.y2 + margin
    local width, height = x2 - x1, y2 - y1
    if width*9 < height*16 then
        width = height*16/9
    else
        height = width*9/16
    end
    local cx, cy = (x1 + x2)*0.5, (y1 + y2)*0.5
    return {
        kind = "zoom",
        rect = {
            x1 = math.floor(cx - width*0.5), y1 = math.floor(cy - height*0.5),
            x2 = math.ceil(cx + width*0.5), y2 = math.ceil(cy + height*0.5),
        },
        hold = math.max(hold, 2),
    }
end

--- dev:aicamera: publish a previewed move as a shot before it runs (each
--- machine frames it from its own view by its player's choice; a Malice
--- move is a big moment), then wait for the cameras. The wait is judged
--- from the Director's shared frame. With plan previews on, the card's
--- Proceed is the wait, so only a moment is spent here. Never throws.
--- @param preview table see BuildPlanPreview
--- @return boolean true when a shot was published
function MonsterAI:FrameBeat(preview)
    local ok, shot = pcall(function()
        local tiles, world = self:BeatSquares(preview)
        if tiles == nil or world == nil then
            return nil
        end
        self.PublishCameraFocus{kind = "beat", big = preview.malice ~= nil, tiles = tiles, world = world}
        return self.BeatShot(tiles, world, self.SharedCameraFrame(dmhub.cameraUsableBounds))
            or {kind = "hold", hold = 0.5}
    end)
    if not ok or shot == nil then
        return false
    end
    self:LogDecision("CAMERA", {
        shot = shot.kind,
        hold = shot.hold,
    })
    local hold = shot.hold
    if MonsterAI.PlanPreviewsOn() then
        hold = math.min(hold, 0.5)
    end
    self.Sleep(hold)
    return true
end

--Narration sources ---------------------------------------------------------
--Something outside the AI (Encounter of the Week's "## Narration:" sections)
--can put read-aloud text up as each monster beat is about to play. A source is
--  {active = fun(): boolean, beat = fun(ai, preview): number|nil}
--active() says whether it has anything for this fight (asked often: keep it
--cheap); beat() gets the beat about to play (a BuildPlanPreview table, with
--`villain` / `retreat` set for those beats) and returns the server time its
--narration finishes, or nil when it shows none. The AI waits for that before
--the beat plays, with or without the preview pause.
--(a plain assignment: reading an unset field of a game type raises.)
MonsterAI.narrationSources = {}

--- @param id string
--- @param source {active: fun(): boolean, beat: fun(ai: MonsterAI, preview: table): number|nil}
function MonsterAI.RegisterNarrationSource(id, source)
    MonsterAI.narrationSources[id] = source
end

--- True when a narration source has something for this fight, so beats must
--- be described (BeatPreviewsOn) even with previews off.
--- @return boolean
function MonsterAI.NarrationActive()
    for _,source in pairs(MonsterAI.narrationSources) do
        local ok, active = pcall(source.active)
        if ok and active == true then
            return true
        end
    end
    return false
end

--- Offer a beat to every narration source. Returns the latest server time a
--- narration it started finishes, or nil. A beat the players cannot see (its
--- actor is hidden from them) is narrated by nobody.
--- @param preview nil|table
--- @return number|nil
function MonsterAI:NarrateBeat(preview)
    if preview == nil or preview.actor == nil or HiddenFromPlayers(preview.actor) then
        return nil
    end
    local endsAt = nil
    for id,source in pairs(MonsterAI.narrationSources) do
        local ok, result = pcall(source.beat, self, preview)
        if not ok then
            print("MonsterAI:: narration source failed:", id, result)
        elseif type(result) == "number" and (endsAt == nil or result > endsAt) then
            endsAt = result
        end
    end
    if endsAt ~= nil then
        self:LogDecision("NARRATION", {
            actor = self.TokenLogName(preview.actor),
            plan = preview.title,
            duration = endsAt - dmhub.serverTime,
        })
    end
    return endsAt
end

--- Wait until the server time `endsAt` (a narration finishing), at most 30s,
--- or until the AI stops.
--- @param endsAt number|nil
function MonsterAI:WaitForNarration(endsAt)
    if endsAt == nil then
        return
    end
    local giveUpAt = dmhub.Time() + 30
    while dmhub.serverTime < endsAt and dmhub.Time() < giveUpAt do
        if mod.unloaded or not MonsterAI.active then
            return
        end
        coroutine.yield(0.1)
    end
end

--- Narrate a beat that shows no preview card (a villain action, a creature
--- starting to retreat) and wait for the narration to finish.
--- @param preview table {actor, actors, ability, villain, retreat}
function MonsterAI:NarrateAndWait(preview)
    if not MonsterAI.NarrationActive() then
        return
    end
    preview.actors = preview.actors or {preview.actor}
    preview.moves = preview.moves or {}
    preview.attacks = preview.attacks or {}
    preview.targets = preview.targets or {}
    self:WaitForNarration(self:NarrateBeat(preview))
end

--- Whether a move should build its preview: to show it (PlanPreviewsOn), to
--- frame it (dev:aicamera), or to narrate it (NarrationActive).
--- @return boolean
function MonsterAI.BeatPreviewsOn()
    return MonsterAI.PlanPreviewsOn() or MonsterAI.CameraFixesOn() or MonsterAI.NarrationActive()
end

--- Narrate `preview` (NarrateBeat), show it to the table and wait until
--- someone presses Proceed (ShowPlanPreviewAndWait), then wait for the
--- narration to finish. Returns false when the turn was stopped meanwhile.
--- @param preview nil|table see BuildPlanPreview
--- @return boolean
function MonsterAI:AwaitPlanPreview(preview)
    local narrationEndsAt = self:NarrateBeat(preview)
    local proceed = self:ShowPlanPreviewAndWait(preview)
    if proceed then
        self:WaitForNarration(narrationEndsAt)
    end
    return proceed
end

--- Show `preview` to the table and wait until someone presses Proceed.
--- Returns true to go ahead, which is immediate when previews are off
--- (PlanPreviewsOn) or nothing the players can see would be shown.
--- Returns false when the AI stopped or the turn moved on while waiting; the
--- turn is then marked aborted so it ends without advancing initiative.
--- @param preview nil|table see BuildPlanPreview
--- @return boolean
function MonsterAI:ShowPlanPreviewAndWait(preview)
    if preview ~= nil and MonsterAI.CameraFixesOn() then
        self:FrameBeat(preview)
    end
    if preview == nil or not MonsterAI.PlanPreviewsOn() then
        return true
    end

    local moves = {}
    for _,move in ipairs(preview.moves or {}) do
        if move.to ~= nil and not HiddenFromPlayers(move.token) then
            moves[#moves+1] = {
                charid = move.token.charid,
                to = move.to.str,
                via = move.via ~= nil and move.via.str or nil,
            }
        end
    end
    local attacks = {}
    for _,attack in ipairs(preview.attacks or {}) do
        if attack.from ~= nil and not HiddenFromPlayers(attack.token)
            and self.TokenIsLiveCombatant(attack.target) then
            attacks[#attacks+1] = {
                charid = attack.token.charid,
                from = attack.from.str,
                target = attack.target.charid,
                label = attack.label,
                friendly = attack.friendly == true,
            }
        end
    end
    --A map-wide ability (Goblin Mode on every goblin) would draw an arrow to
    --half the board; past this many the card's portraits say who it affects.
    if #attacks > 8 then
        attacks = {}
    end
    local actors = {}
    for _,actor in ipairs(preview.actors or {}) do
        if not HiddenFromPlayers(actor) then
            actors[#actors+1] = actor.charid
        end
    end
    local actorHidden = HiddenFromPlayers(preview.actor)
    if actorHidden and #moves == 0 and #attacks == 0 then
        self:LogDecision("PLAN PREVIEW SKIPPED", {
            actor = self.TokenLogName(preview.actor),
            reason = "the players cannot see the acting monster",
        })
        return true
    end

    --every creature it affects, the caster included (an ability on itself).
    local targetIds = {}
    for _,target in ipairs(preview.targets or {}) do
        if not HiddenFromPlayers(target) then
            targetIds[#targetIds+1] = target.charid
        end
    end
    local card = preview.ability
    if actorHidden or preview.moveOnly then
        card = nil
    end
    --Nothing on the board and no card: the card would only say "Movement: None"
    --(an advance with nowhere to go, a squad with no one to strike).
    if #moves == 0 and #attacks == 0 and #targetIds == 0 and preview.area == nil
        and preview.malice == nil and card == nil then
        self:LogDecision("PLAN PREVIEW SKIPPED", {
            actor = self.TokenLogName(preview.actor),
            reason = "nothing to show: no movement, targets or ability",
        })
        return true
    end

    local queue = dmhub.initiativeQueue
    local initiativeid = queue ~= nil and queue:CurrentInitiativeId() or nil
    local seq = dmhub.GenerateGuid()
    local doc = mod:GetDocumentSnapshot(PREVIEW_DOC)
    doc:BeginChange()
    for k in pairs(doc.data) do
        doc.data[k] = nil
    end
    doc.data.seq = seq
    doc.data.userid = dmhub.userid
    doc.data.actorName = preview.actorName or PreviewName(preview.actor)
    doc.data.actors = actors
    doc.data.attacking = #attacks > 0
    --every client finds the ability on the actor by name to show its card.
    card = preview.ability
    if card ~= nil and not actorHidden then
        doc.data.ability = {charid = preview.actor.charid, name = card.name, variation = preview.variation}
    end
    doc.data.moves = moves
    doc.data.attacks = attacks
    if preview.area ~= nil then
        doc.data.area = self:PlanAreaDocument(preview.area, preview.areaCenter, card)
    end
    doc.data.targets = targetIds
    if preview.malice ~= nil then
        doc.data.malice = preview.malice
    end
    doc:CompleteChange("Monster AI plan preview", {undoable = false})

    self:LogDecision("PLAN PREVIEW", {
        actor = self.TokenLogName(preview.actor),
        ability = card ~= nil and card.name or nil,
        plan = preview.title,
        result = "waiting for Proceed",
    })

    local startedAt = dmhub.Time()
    local reason = nil
    while true do
        if mod.unloaded or not MonsterAI.active then
            reason = "Monster AI stop requested"
            break
        end
        local q = dmhub.initiativeQueue
        if initiativeid ~= nil and (q == nil or q.hidden or q:CurrentInitiativeId() ~= initiativeid) then
            reason = g_abortTurnTaken
            break
        end
        local data = mod:GetDocumentSnapshot(PREVIEW_DOC).data
        --Cleared or replaced from under us: the AI restarted, or a second AI
        --thread is previewing too. Never take that as a go-ahead; stop instead.
        if data.seq ~= seq then
            reason = "plan preview was cleared or replaced"
            break
        end
        --Proceed, Play Entire Turn, or pauses turned off (card or Settings).
        if data.continued == seq or MonsterAI.PausesOff() then
            break
        end
        coroutine.yield(0.1)
    end

    local playTurn = mod:GetDocumentSnapshot(PREVIEW_DOC).data.playTurn == seq
    if reason == nil and playTurn then
        MonsterAI.PlayRestOfTurnWithoutPauses()
    end

    --Everything comes down before anything moves: the cast puts the ability's
    --own card up when it gets there. Only our own preview: one that replaced
    --it belongs to someone else.
    if mod:GetDocumentSnapshot(PREVIEW_DOC).data.seq == seq then
        pcall(MonsterAI.ClearPlanPreview)
    end

    self:LogDecision("PLAN PREVIEW FINISHED", {
        actor = self.TokenLogName(preview.actor),
        result = reason ~= nil and "turn stopped" or (playTurn and "play entire turn" or "proceed"),
        reason = reason,
        duration = dmhub.Time() - startedAt,
    })
    if reason ~= nil then
        self._tmp_abortTurn = reason
        return false
    end
    return true
end

function MonsterAI:FindAndExecuteMove()
    --Everything up to a move's execution is planning and never yields. Closed
    --before each RunYieldingFunction below (ProfEnd is safe to repeat).
    local chooseProf = ProfBegin("choose move")
    self._tmp_moveFailure = nil
    self._tmp_moveFellShort = nil
    self._tmp_oaSafeOnly = nil
    self._tmp_inPlaceOnly = nil
    local token = self.token
    local searchContext = {}
    for key,value in pairs(self:try_get("_tmp_aiLogContext") or {}) do
        searchContext[key] = value
    end

    if not self.TokenIsLiveCombatant(token) then
        self:LogDecision("MOVE SEARCH ABORTED", {
            reason = "token is no longer a live combatant",
        })
        ProfEnd(chooseProf)
        return g_moveResultNone
    end

    if not token.properties:has_key("monster_type") and not MonsterAI.IsAIHero(token) then
        self:LogDecision("MOVE SEARCH ABORTED", {
            reason = "token has no monster type",
        })
        ProfEnd(chooseProf)
        return g_moveResultNone
    end

    local abilities = self.abilities
    local failedMoves = self:try_get("_tmp_failedMoves", {})
    self._tmp_failedMoves = failedMoves

    if token.properties.minion then
        local moveid = "Minion Signature Ability"
        if failedMoves[moveid] then
            self:LogDecision("MOVE REJECTED", {
                category = "Main Action",
                move = moveid,
                reason = "move failed earlier during this actor's turn",
            })
            ProfEnd(chooseProf)
            return g_moveResultNone
        end
        for _,ability in ipairs(abilities) do
            if MonsterAI.IsMinionSignatureAbility(ability) then
                if not ability:CanAfford(token) then
                    self:LogDecision("MOVE REJECTED", {
                        category = "Main Action",
                        move = "Minion Signature Ability",
                        ability = ability.name,
                        action = self.AbilityActionLogName(ability),
                        reason = AIAbilityUnavailableReason(token, ability),
                    })
                else
                    self:SetMoveLogContext(token, {
                        id = moveid,
                        category = "Main Actions",
                    })
                    local executed = false
                    ProfEnd(chooseProf)
                    local executePhase = ProfPhaseBegin("squad strike: " .. ability.name)
                    local ok, err = RunYieldingFunction(function()
                        executed = self:ExecuteSquadStrike(ability)
                    end)
                    ProfPhaseEnd(executePhase)
                    if not ok then
                        return self:HandleMoveExecutionFailure(moveid, ability.name, err)
                    end
                    return executed and g_moveResultExecuted or g_moveResultNone
                end
            end
        end

        self:LogDecision("MOVE SEARCH FINISHED", {
            reason = "minion has no affordable Signature Ability",
            result = "no legal move",
        })
        ProfEnd(chooseProf)
        return g_moveResultNone
    end

    --Scores every registered move and the synthesized fallback against
    --self.paths. Run twice for a creature avoiding opportunity attacks
    --(ChooseAvoidingOpportunityAttacks).
    --the author's per-move score multipliers (MonsterAI.ScoreWeights).
    local scoreWeights = MonsterAI.ScoreWeights(token.properties)

    --A retreating creature's parting strike (RetreatStrikeInPlace): only
    --strikes, from where it stands, and no fallback movement afterwards.
    local strikeOnly = self:try_get("_tmp_retreatStrikeOnly", false)
    local function IsStrike(ability)
        return ability:HasKeyword("Strike") or IsMeleeStrike(ability) or IsRangedStrike(ability)
    end

    --Dazed: walking spends the main action, so every move is planned and run
    --from where the creature stands, with no charge (the AI walks a charge
    --before casting it). If nothing scores there, the advance below spends the
    --turn walking instead. EndInPlace runs before any walking fallback.
    local inPlace = MonsterAI.MovingCostsMainAction(token)
    local function EndInPlace()
        if inPlace then
            inPlace = false
            self._tmp_inPlaceOnly = nil
        end
    end
    if inPlace then
        self._tmp_inPlaceOnly = token.charid
        self.paths = self:CalculateMovementPaths(token, 0)
        self:LogDecision("DAZED ACTS IN PLACE", {
            reason = "walking would spend the main action",
            result = "planning every move from where it stands, with no charge",
        })
    end

    local function ScoreMoves()
        local bestScore = {score = 0}
        local bestMove = nil
        --far from melee with only a weak ranged attack: no strikes this
        --turn, so the advance spends the main action on movement. Not while
        --Dazed: a strike from where it stands is its one thing, and with none
        --the advance walks it anyway.
        local dashing = not strikeOnly and not inPlace and self:ShouldDashInsteadOfShooting(token, abilities)
        for _,moveid in ipairs(self:MovesInScoringOrder()) do
            local move = self.moves[moveid]
            local registeredForMonster = self.MoveMatchesMonster(token, move, true)
            local matchesMonster = registeredForMonster and self.MoveMatchesMonster(token, move)
            local weight = scoreWeights[moveid] or 1

            local usingAbilities = {}
            if registeredForMonster and failedMoves[moveid] then
                matchesMonster = false
                self:SetMoveLogContext(token, move)
                self:LogDecision("MOVE REJECTED", {
                    ability = self.AbilitiesLogName(move.abilities),
                    reason = "move failed earlier during this actor's turn",
                })
            elseif registeredForMonster and not matchesMonster then
                self:SetMoveLogContext(token, move)
                self:LogDecision("MOVE REJECTED", {
                    ability = self.AbilitiesLogName(move.abilities),
                    reason = "disabled for this monster in the Monster AI panel",
                })
            elseif matchesMonster and weight <= 0 then
                matchesMonster = false
                self:SetMoveLogContext(token, move)
                self:LogMove(self.token.properties:try_get("monster_type", ""), moveid, "Score weight is 0%", {onlyIfEmpty = true})
                self:LogDecision("MOVE REJECTED", {
                    ability = self.AbilitiesLogName(move.abilities),
                    reason = "its score weight is 0% for this monster",
                })
            elseif matchesMonster and move.abilities ~= nil then
                for i=1,#move.abilities do
                    local ability = FindAbilityByName(abilities, move.abilities[i])
                    if ability == nil then
                        self:SetMoveLogContext(token, move)
                        self:LogDecision("MOVE REJECTED", {
                            ability = move.abilities[i],
                            reason = "required ability is not present on the actor",
                        })
                        matchesMonster = false
                        break
                    end

                    local affordProf = ProfBegin("CanAfford")
                    local canAfford = ability:CanAfford(token)
                    ProfEnd(affordProf)
                    if not canAfford then
                        self:SetMoveLogContext(token, move)
                        self:LogDecision("MOVE REJECTED", {
                            ability = ability.name,
                            action = self.AbilityActionLogName(ability),
                            reason = AIAbilityUnavailableReason(token, ability),
                        })
                        self:LogMove(self.token.properties:try_get("monster_type", ""), moveid, "Could not afford", {onlyIfEmpty = true})
                        matchesMonster = false
                        break
                    end

                    usingAbilities[#usingAbilities+1] = ability
                end
            end

            if matchesMonster and strikeOnly then
                for _,ability in ipairs(usingAbilities) do
                    if not IsStrike(ability) then
                        self:SetMoveLogContext(token, move)
                        self:LogDecision("MOVE REJECTED", {
                            ability = ability.name,
                            reason = "retreating: only a strike from where it stands",
                        })
                        matchesMonster = false
                        break
                    end
                end
            end

            if matchesMonster and dashing then
                for _,ability in ipairs(usingAbilities) do
                    if IsMeleeStrike(ability) or IsRangedStrike(ability) then
                        self:SetMoveLogContext(token, move)
                        self:LogDecision("MOVE REJECTED", {
                            ability = ability.name,
                            reason = "dashing toward melee instead of attacking at range",
                        })
                        matchesMonster = false
                        break
                    end
                end
            end

            --A move only replaces the best when it scores strictly higher.
            --Deadly Mode can lift a strike above its maxScore, so it is scored.
            if matchesMonster and move.maxScore ~= nil and move.maxScore*weight <= bestScore.score
                and not self:DeadlyMayRaise(token, usingAbilities) then
                ProfCount("moves skipped: cannot beat best")
                self:SetMoveLogContext(token, move)
                self:LogDecision("MOVE SKIPPED", {
                    ability = self.AbilitiesLogName(usingAbilities),
                    score = move.maxScore*weight,
                    reason = string.format("its maximum score cannot beat the best so far (%.3f)", bestScore.score),
                })
                self:LogMove(self.token.properties:try_get("monster_type", ""), moveid,
                    string.format("Skipped: cannot beat %.2f", bestScore.score), {onlyIfEmpty = true})
                matchesMonster = false
            end

            if matchesMonster then
                self:SetMoveLogContext(token, move)
                self:LogDecision("MOVE SCORING", {
                    ability = self.AbilitiesLogName(usingAbilities),
                    action = self.AbilityActionsLogName(usingAbilities),
                    result = "all required abilities are present and affordable",
                })
                local scoreProf = ProfBegin("score: " .. tostring(moveid))
                --Score functions often return only {score, loc}, so the strike
                --planner's chosen targets are captured here for the preview.
                local strikePlans = {}
                self._tmp_strikePlans = strikePlans
                local ok, score, scoringReason = pcall(
                    move.score, move, self, token,
                    usingAbilities[1], usingAbilities[2], usingAbilities[3])
                self._tmp_strikePlans = nil
                ProfEnd(scoreProf)
                if ok and weight ~= 1 and type(score) == "table" and type(score.score) == "number" then
                    score = WeightedScoringInfo(score, weight)
                end
                if ok and type(score) == "table" and type(score.score) == "number" then
                    score = self:AdjustMoveScore(token, move, usingAbilities, score)
                    score = self:CasualMoveScore(token, usingAbilities, score, strikePlans)
                    score = self:DeadlyMoveScore(token, usingAbilities, score, strikePlans)
                end
                if not ok then
                    failedMoves[moveid] = true
                    self:LogDecision("MOVE ERROR", {
                        ability = self.AbilitiesLogName(usingAbilities),
                        reason = "scoring failed: " .. tostring(score),
                        result = "move quarantined for this actor",
                    })
                    self:LogMove(self.token.properties:try_get("monster_type", ""), moveid,
                        "Scoring failed: " .. tostring(score))
                elseif type(score) == "table" and type(score.score) == "number" then
                    self:LogMove(self.token.properties:try_get("monster_type", ""), moveid,
                        string.format("Score: %.2f%s", score.score, ScoreWeightLogSuffix(weight)))
                    self:LogDecision("MOVE CANDIDATE", {
                        ability = self.AbilitiesLogName(usingAbilities),
                        action = self.AbilityActionsLogName(usingAbilities),
                        score = score.score,
                        weight = weight ~= 1 and weight or nil,
                        plan = self.ScoringPlanLogName(score),
                        result = score.score > 0 and "legal candidate" or "non-positive score",
                    })
                else
                    self:LogMove(self.token.properties:try_get("monster_type", ""), moveid, "Could not make move", {onlyIfEmpty = true})
                    self:LogDecision("MOVE REJECTED", {
                        ability = self.AbilitiesLogName(usingAbilities),
                        reason = scoringReason or (score == nil
                            and "score callback returned no legal plan"
                            or "score callback returned no numeric score"),
                    })
                end
                if type(score) == "table" and type(score.score) == "number"
                    and score.score > bestScore.score then
                    score.usingAbilities = usingAbilities
                    score.strikePlans = strikePlans
                    bestScore = score
                    bestMove = move
                end
            end
        end

        local synthesizedMove = nil
        local synthesizedAbilities = dashing and WithoutStrikes(abilities) or abilities
        if strikeOnly then
            synthesizedAbilities = {}
            for _,ability in ipairs(abilities) do
                if IsStrike(ability) then
                    synthesizedAbilities[#synthesizedAbilities+1] = ability
                end
            end
        end
        if not self:try_get("_tmp_synthesizedPlanningFailed", false) then
            local synthesizedOk, synthesizedResult = pcall(
                self.FindBestSynthesizedAbilityMove, self,
                token, synthesizedAbilities, self:GetClaimedAbilityNames(token))
            if synthesizedOk then
                synthesizedMove = synthesizedResult
            else
                self._tmp_synthesizedPlanningFailed = true
                self:LogDecision("MOVE ERROR", {
                    move = "Synthesized Abilities",
                    reason = "planning failed: " .. tostring(synthesizedResult),
                    result = "synthesized moves quarantined for this actor",
                })
            end
        end
        return bestScore, bestMove, synthesizedMove
    end

    --Score twice (safe squares, then all) only when some square of the movement
    --area cannot be reached without provoking; otherwise every plan is safe.
    local bestScore, bestMove, synthesizedMove
    local threat = self:OpportunityAttackThreat(token)
    local anyProvokes = false
    if threat ~= nil then
        for _,info in pairs(self.paths or {}) do
            if (info.provokes or 0) > 0 then
                anyProvokes = true
                break
            end
        end
    end
    if threat ~= nil and anyProvokes then
        bestScore, bestMove, synthesizedMove = self:ChooseAvoidingOpportunityAttacks(token, threat.attackers, ScoreMoves)
    else
        bestScore, bestMove, synthesizedMove = ScoreMoves()
    end
    if synthesizedMove ~= nil and synthesizedMove.score > bestScore.score then
        local moveid = SynthesizedMoveId(synthesizedMove.ability)
        local synthesizedRegistration = {
            id = moveid,
            category = "Main Actions",
        }
        if synthesizedMove.profile.actionResource == CharacterResource.maneuverResourceId
            or synthesizedMove.profile.actionResource == CharacterResource.freeManeuverResourceId then
            synthesizedRegistration.category = "Maneuvers"
        else
            synthesizedRegistration.category = "Main Actions"
        end
        self:SetMoveLogContext(token, synthesizedRegistration)
        self:LogDecision("MOVE SELECTED", {
            ability = synthesizedMove.ability.name,
            action = self.AbilityActionLogName(synthesizedMove.ability),
            score = synthesizedMove.score,
            plan = self.ScoringPlanLogName(synthesizedMove),
            result = "synthesized fallback outranked registered moves",
        })
        local executed = false
        ProfEnd(chooseProf)
        if self.BeatPreviewsOn() then
            local synthesizedPreview = self:BuildPlanPreview(token, {synthesizedMove.ability}, synthesizedMove,
                function(actor, ability, loc)
                    if synthesizedMove.profile.targetType ~= "target" then
                        return nil
                    end
                    --the targets ExecuteSynthesizedAbilityPlan picks after moving.
                    local scorer = self:SynthesizedTargetScorer(actor, ability)
                    local candidates = self:FindValidTargetsOfStrike(actor, ability, loc)
                    candidates = self:SelectChargeTargets(actor, ability, candidates, nil, scorer)
                    table.sort(candidates, function(a, b)
                        return scorer(a) > scorer(b)
                    end)
                    local targets = {}
                    for i=1,math.min(ability:GetNumTargets(actor), #candidates) do
                        targets[#targets+1] = candidates[i]
                    end
                    return targets
                end)
            if not self:AwaitPlanPreview(synthesizedPreview) then
                return g_moveResultNone
            end
        end
        if self:TurnTakenBeforeMove() then
            return g_moveResultUnsafe
        end
        local executePhase = ProfPhaseBegin("execute: " .. moveid)
        local ok, err = RunYieldingFunction(function()
            executed = self:ExecuteSynthesizedAbilityPlan(token, synthesizedMove)
        end)
        ProfPhaseEnd(executePhase)
        if not ok then
            return self:HandleMoveExecutionFailure(
                moveid, synthesizedMove.ability.name, err)
        end
        --The cast was refused or cancelled (ExecuteAbility sets _tmp_moveFailure:
        --a roll discount the targets won't give, an aborted cast, a move that fell
        --short). Nothing was spent, so without this the same plan wins every cycle
        --and the turn ends with nothing done (the Shadow's Two Throats at Once,
        --2026-12-05). Quarantine it like a failed registered move.
        if self:try_get("_tmp_moveFailure") ~= nil then
            return self:HandleMoveExecutionFailure(moveid, synthesizedMove.ability.name,
                self:try_get("_tmp_moveFailure"), self:try_get("_tmp_moveFellShort") == true)
        end
        self:LogMove(self.token.properties:try_get("monster_type", ""), moveid,
            cond(executed, "Executed synthesized move", "Synthesized move could not complete"))
        self:LogDecision("MOVE FINISHED", {
            ability = synthesizedMove.ability.name,
            result = executed and "executed" or "could not complete",
        })
        if executed then
            return g_moveResultExecuted
        end
    elseif synthesizedMove ~= nil then
        local moveid = SynthesizedMoveId(synthesizedMove.ability)
        local synthesizedRegistration = {
            id = moveid,
            category = "Main Actions",
        }
        if synthesizedMove.profile.actionResource == CharacterResource.maneuverResourceId
            or synthesizedMove.profile.actionResource == CharacterResource.freeManeuverResourceId then
            synthesizedRegistration.category = "Maneuvers"
        end
        self:SetMoveLogContext(token, synthesizedRegistration)
        self:LogDecision("MOVE NOT SELECTED", {
            ability = synthesizedMove.ability.name,
            score = synthesizedMove.score,
            reason = string.format("score did not exceed selected registered move score %.3f", bestScore.score),
        })
    end

    if bestMove ~= nil then
        self:SetMoveLogContext(token, bestMove)
        self:LogDecision("MOVE SELECTED", {
            ability = self.AbilitiesLogName(bestScore.usingAbilities),
            action = self.AbilityActionsLogName(bestScore.usingAbilities),
            score = bestScore.score,
            plan = self.ScoringPlanLogName(bestScore),
            result = "highest-scoring legal registered move",
        })
        self:LogDecision("MOVE EXECUTION START", {
            ability = self.AbilitiesLogName(bestScore.usingAbilities),
        })
        local executeResult
        ProfEnd(chooseProf)
        if self.BeatPreviewsOn()
            and not self:AwaitPlanPreview(self:BuildPlanPreview(token,
                --a move that picks its own ability (Hero AI's support move) names it as .ability.
                (#bestScore.usingAbilities == 0 and type(bestScore.ability) == "table")
                    and {bestScore.ability} or bestScore.usingAbilities, bestScore)) then
            return g_moveResultNone
        end
        if self:TurnTakenBeforeMove() then
            return g_moveResultUnsafe
        end
        local executePhase = ProfPhaseBegin("execute: " .. bestMove.id)
        local ok, err = RunYieldingFunction(function()
            executeResult = bestMove.execute(bestMove, self, token, bestScore,
                bestScore.usingAbilities[1], bestScore.usingAbilities[2],
                bestScore.usingAbilities[3])
        end)
        ProfPhaseEnd(executePhase)
        if not ok then
            return self:HandleMoveExecutionFailure(
                bestMove.id, self.AbilitiesLogName(bestScore.usingAbilities), err)
        end
        if executeResult == false or self:try_get("_tmp_moveFailure") ~= nil then
            return self:HandleMoveExecutionFailure(bestMove.id,
                self.AbilitiesLogName(bestScore.usingAbilities),
                self:try_get("_tmp_moveFailure", "execution returned false"),
                self:try_get("_tmp_moveFellShort") == true)
        end
        self:LogMove(self.token.properties:try_get("monster_type", ""), bestMove.id, "Executed move")
        self:LogDecision("MOVE FINISHED", {
            ability = self.AbilitiesLogName(bestScore.usingAbilities),
            result = "execution function completed",
        })
        return g_moveResultExecuted
    end

    --A parting strike that found nothing to hit: the retreat does the moving.
    if strikeOnly then
        self:LogDecision("MOVE SEARCH FINISHED", {
            reason = "retreating: no strike from where it stands",
            result = "no legal move",
        })
        ProfEnd(chooseProf)
        return g_moveResultNone
    end

    --Dazed with nothing worth doing from where it stands: walking is its one
    --thing this turn, so the fallbacks below plan with its full movement.
    if inPlace then
        self:LogDecision("DAZED ACTS IN PLACE", {
            result = "nothing to do from where it stands; moving instead",
        })
        EndInPlace()
    end

    --Off the post it holds with nothing better to do: head back before advancing.
    local returnId = "Return to held zone"
    if not failedMoves[returnId] and MonsterAI.Holds(token)
        and not MonsterAI.InHoldZone(token, nil, self:GetMovementToken(token)) then
        self:SetMoveLogContext(token, {id = returnId, category = "Movement"})
        local returned = false
        ProfEnd(chooseProf)
        if self:TurnTakenBeforeMove() then
            return g_moveResultUnsafe
        end
        local executePhase = ProfPhaseBegin("execute: " .. returnId)
        local ok, err = RunYieldingFunction(function()
            returned = self:ExecuteReturnToHoldZone(token)
        end)
        ProfPhaseEnd(executePhase)
        if not ok then
            return self:HandleMoveExecutionFailure(returnId, "Return to Zone", err)
        end
        if returned then return g_moveResultExecuted end
    end

    local advanceId = "Advance toward enemy"
    --A Hidden monster never advances (that walks it out of hiding): it slips
    --to another hidden square instead, once per turn, or stays put.
    local hidden = MonsterAI.ActorIsHidden(token)
    if hidden then
        self:LogDecision("MOVE NOT SELECTED", {
            move = advanceId,
            reason = "it is hidden, so it keeps out of sight instead",
        })
        local hiddenId = "Reposition while hidden"
        local repositioned = self:try_get("_tmp_hiddenRepositioned", {})
        self._tmp_hiddenRepositioned = repositioned
        if not failedMoves[hiddenId] and not repositioned[token.charid] then
            repositioned[token.charid] = true
            self:SetMoveLogContext(token, {id = hiddenId, category = "Movement"})
            local moved = false
            ProfEnd(chooseProf)
            if self:TurnTakenBeforeMove() then
                return g_moveResultUnsafe
            end
            local executePhase = ProfPhaseBegin("execute: " .. hiddenId)
            local ok, err = RunYieldingFunction(function()
                moved = self:ExecuteHiddenReposition(token)
            end)
            ProfPhaseEnd(executePhase)
            if not ok then
                return self:HandleMoveExecutionFailure(hiddenId, "Hidden Reposition", err)
            end
            if moved then return g_moveResultExecuted end
        end
    end
    --A monster that already attacked at range this turn stays back, unless it
    --fights in melee (a melee-only signature): it closes in for next turn.
    local firedAtRange = (self:try_get("_tmp_rangedStrikers") or {})[token.charid] == true
        and MonsterAI.SignatureReach(token) ~= "melee"
    if firedAtRange and not hidden then
        self:LogDecision("MOVE NOT SELECTED", {
            move = advanceId,
            reason = "made a ranged strike this turn, so it keeps its distance",
        })
    end
    local keepsPosition = not firedAtRange and not hidden and self:KeepsPositionAfterActing(token)
    if keepsPosition then
        self:LogDecision("MOVE NOT SELECTED", {
            move = advanceId,
            reason = "has acted and chose where to stand",
        })
    end
    if not failedMoves[advanceId] and not firedAtRange and not hidden and not keepsPosition then
        self:SetMoveLogContext(token, {id = advanceId, category = "Movement"})
        local advanced = false
        ProfEnd(chooseProf)
        if self:TurnTakenBeforeMove() then
            return g_moveResultUnsafe
        end
        local executePhase = ProfPhaseBegin("execute: " .. advanceId)
        local ok, err = RunYieldingFunction(function()
            advanced = self:ExecuteAdvanceFallback(token)
        end)
        ProfPhaseEnd(executePhase)
        if not ok then
            return self:HandleMoveExecutionFailure(advanceId, "Advance", err)
        end
        if advanced then return g_moveResultExecuted end
    end

    --Nothing else to do but still standing in an Avoid zone: step out.
    local leaveId = "Leave avoided zone"
    if not failedMoves[leaveId] and MonsterAI.InDirectiveZone("avoid", self:GetMovementToken(token)) then
        self:SetMoveLogContext(token, {id = leaveId, category = "Movement"})
        local left = false
        if self:TurnTakenBeforeMove() then
            return g_moveResultUnsafe
        end
        local executePhase = ProfPhaseBegin("execute: " .. leaveId)
        local ok, err = RunYieldingFunction(function()
            left = self:ExecuteLeaveAvoidZone(token)
        end)
        ProfPhaseEnd(executePhase)
        if not ok then
            return self:HandleMoveExecutionFailure(leaveId, "Leave Zone", err)
        end
        if left then return g_moveResultExecuted end
    end

    self:SetLogContext(token, searchContext)
    self:LogDecision("MOVE SEARCH FINISHED", {
        reason = "no move scored above zero",
        result = "no legal move",
    })
    ProfEnd(chooseProf)
    return g_moveResultNone
end

function MonsterAI:DistanceFromNearestEnemy(token)
    local result = 999
    for _,enemy in ipairs(self.enemyTokens) do
        if self.TokenIsLiveCombatant(enemy) then
            local dist = MonsterAI.TargetDistance(token, enemy)
            result = math.min(result, dist)
        end
    end
    return result
end

--- Whether `actor` can strike `target` with `ability` from where it stands:
--- both are alive, the target is in range of the ability's range source, the
--- ability's target filter accepts it, and the actor can see it. The cast and
--- the plan preview both use this, so the preview names the same melee or
--- ranged version the cast picks. To test a planned square, call it inside
--- ExecuteWithTheoreticalMovementLoc.
--- @param ability ActivatedAbility
--- @param actor CharacterToken
--- @param target CharacterToken
--- @param symbols nil|table the cast's symbols (mode, targetArea, ...)
--- @return boolean
function MonsterAI:StrikePairIsLegal(ability, actor, target, symbols)
    if not self.TokenIsLiveCombatant(actor)
        or not self.TokenIsLiveCombatant(target) then
        return false
    end
    local range = ability:GetRange(actor.properties, symbols)
    return MonsterAI.TargetDistance(ability:GetRangeSource(actor), target) <= range
        and ability:TargetPassesFilter(actor, target, symbols or {})
        and (RuleUtils.IgnoresLineOfEffectTo(actor, target) or actor:GetLineOfSight(target, actor.properties:GetPierceWalls()) > 0)
end

--The most channel steps the AI considers for one ability; each costs a
--GetCost call while planning.
MonsterAI.maxChannelCharges = 5

--- The most channel steps the creature can pay for now without its resource
--- going below zero. Malice may go negative in the rules engine, so
--- GetCost alone would let the AI spend into debt.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param mode? integer
--- @return integer
function MonsterAI.AffordableChannelCharges(token, ability, mode)
    local resourceid = ability:try_get("channeledResource", "none")
    if resourceid == "none" or token == nil or token.properties == nil then
        return 0
    end
    local info = dmhub.GetTable(CharacterResource.tableName)[resourceid]
    if info == nil then
        return 0
    end
    local creature = token.properties
    local spendable = (creature:GetResources()[resourceid] or 0)
        - creature:GetResourceUsage(resourceid, info.usageLimit)
    --the ability's own cost may come out of the same resource.
    for _, detail in ipairs(ability:GetCost(token, {charges = 0, mode = mode or 1}).details or {}) do
        if detail.cost == resourceid then
            spendable = spendable - (detail.quantity or 0)
        end
    end
    local limit = math.min(MonsterAI.maxChannelCharges, ability:MaxChannel(creature))
    return math.max(0, math.min(limit, math.floor(spendable / ability:ChannelIncrement())))
end

--- @class MonsterAIChannelTargetPlan
--- @field maxCharges integer The most channel steps the creature can afford now.
--- @field maxTargets integer The target count those steps give.
--- @field planAbility ActivatedAbility A clone allowing maxTargets targets, for the strike planners.
--- @field ChargesFor fun(numTargets: integer): integer The fewest steps that allow numTargets targets.

--- For an ability that buys extra targets with a channeled resource ("2+
--- Malice: one more target for every 2 Malice spent", numTargets "1 +
--- Charges"): what the creature can afford now. Plan the strike with
--- planAbility, then cast the real ability with
--- `ExecuteAbility(token, ability, targets, {channelCharges = plan.ChargesFor(#targets)})`,
--- so Malice is only spent on targets the strike actually has.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @return MonsterAIChannelTargetPlan|nil plan nil when channeling would add no target.
function MonsterAI.ChannelTargetPlan(token, ability)
    if ability:try_get("channeledResource", "none") == "none" or ability.targetType ~= "target"
        or token == nil or token.properties == nil then
        return nil
    end
    local function TargetsFor(charges)
        return ability:GetNumTargets(token, {mode = 1, charges = charges})
    end
    local baseTargets = TargetsFor(0)
    local maxCharges = MonsterAI.AffordableChannelCharges(token, ability, 1)
    local maxTargets = TargetsFor(maxCharges)
    if maxCharges == 0 or maxTargets <= baseTargets then
        return nil
    end

    --DeepCopy, not MakeTemporaryClone: the abilities the AI holds are already
    --temporary clones, for which MakeTemporaryClone returns the same object.
    local planAbility = DeepCopy(ability)
    planAbility.numTargets = maxTargets
    return {
        maxCharges = maxCharges,
        maxTargets = maxTargets,
        planAbility = planAbility,
        ChargesFor = function(numTargets)
            for charges = 0, maxCharges do
                if TargetsFor(charges) >= numTargets then
                    return charges
                end
            end
            return maxCharges
        end,
    }
end

function MonsterAI:ExecuteAbility(casterToken, ability, targets, options)
    --the board is about to change; forget planning answers (see PlanningMemo).
    self._tmp_planningMemo = nil
    if self:try_get("_tmp_moveFailure") ~= nil then return false end

    --A planning view of one mode (HeroAI.ExpandModes) casts as its source
    --ability in that mode.
    local modeSource = ability:try_get("_tmp_aiModeSource")
    if modeSource ~= nil then
        local mode = ability._tmp_aiMode
        options = options or {}
        options.symbols = options.symbols or {}
        options.symbols.mode = mode
        ability = modeSource:SwitchModes(mode)
    end
    local castMode = options ~= nil and options.symbols ~= nil and tonumber(options.symbols.mode) or nil

    if not ability:CanAfford(casterToken, {mode = castMode}) then
        self:LogDecision("ABILITY CAST REJECTED", {
            actor = self.TokenLogName(casterToken),
            actorId = casterToken ~= nil and casterToken.charid or nil,
            ability = ability.name,
            action = self.AbilityActionLogName(ability),
            reason = AIAbilityUnavailableReason(casterToken, ability),
        })
        return
    end

    if targets ~= nil then
        local liveTargets = {}
        for _,targetInfo in ipairs(targets) do
            if targetInfo.token == nil or self.TokenIsLiveCombatant(targetInfo.token) then
                liveTargets[#liveTargets+1] = targetInfo
            end
        end
        targets = liveTargets
        if ability.targetType == "target" and #targets == 0 then
            self:LogDecision("ABILITY CAST REJECTED", {
                actor = self.TokenLogName(casterToken),
                actorId = casterToken ~= nil and casterToken.charid or nil,
                ability = ability.name,
                action = self.AbilityActionLogName(ability),
                reason = "no live targets remain",
            })
            return false
        end
    end

    options = options or {}
    local symbols = options.symbols or {}
    symbols.mode = symbols.mode or 1

    --options.channelCharges: extra Malice (or other channeled resource) to put
    --into the ability, in channel steps ("2+ Malice: one more target per 2").
    --ExecuteInvoke prices it into the cast; {Charges} reads it.
    if options.channelCharges ~= nil then
        local charges = options.channelCharges
        if ability:try_get("channeledResource", "none") == "none" or charges <= 0 then
            options.channelCharges = nil
        elseif charges > MonsterAI.AffordableChannelCharges(casterToken, ability, symbols.mode)
            or not ability:GetCost(casterToken, {charges = charges, mode = symbols.mode}).canAfford then
            self:LogDecision("CHANNEL DROPPED", {
                actor = self.TokenLogName(casterToken),
                ability = ability.name,
                charges = charges,
                reason = "cannot afford the channeled cost",
            })
            options.channelCharges = nil
        else
            symbols.charges = charges
        end
    end

    --Target filters read the symbols while cast behaviors read the options.
    --Keep both views on the exact area the AI selected.
    local targetArea = options.targetArea or symbols.targetArea
    if targetArea ~= nil then
        options.targetArea = targetArea
        symbols.targetArea = targetArea
    end
    local hasTargetArea = targetArea ~= nil or options.targetAreaList ~= nil

    if targets == nil then
        targets = {}

        if ability.targetType == "all" or ability.targetType == "map" then
            local range = nil
            if ability.targetType == "all" then
                range = ability:GetRange(casterToken.properties)
            end
            --Map abilities use their target filter across the whole map;
            --burst abilities also restrict targets to their range.
            for _,token in ipairs(dmhub.allTokens) do
                if self.TokenIsLiveCombatant(token)
                    and ability:TargetPassesFilter(casterToken, token, symbols)
                    and (range == nil or MonsterAI.TargetDistance(token, casterToken) <= range) then
                    targets[#targets+1] = { token = token }
                end
            end
        end
    elseif not hasTargetArea then
        --Placed areas already supply every creature inside the shape. Area
        --abilities report one target, so resizing would discard valid targets.
        --The symbols carry any channeled charges ("1 + Charges" targets).
        local numTargets = ability:GetNumTargets(casterToken, symbols)
        --A charge strikes every target from one landing. When a band's target
        --list plans different landings, keep the targets one landing reaches,
        --in the order the caller ranked them.
        if symbols.targetPairs == nil then
            local rankById = {}
            for i,targetInfo in ipairs(targets) do
                if targetInfo.token ~= nil and rankById[targetInfo.token.charid] == nil then
                    rankById[targetInfo.token.charid] = i
                end
            end
            targets = self:SelectChargeTargets(casterToken, ability, targets, numTargets, function(targetInfo)
                local rank = targetInfo.token ~= nil and rankById[targetInfo.token.charid] or #targets
                return 1 - rank*0.001
            end)
        end
        table.resize_array(targets, numTargets)
    end

    --At most one charge per cast: the first landing wins, and any other
    --target's landing is dropped (the legality check below then decides).
    local chargeAttempted = false
    for _,target in ipairs(targets) do
        if target.charge ~= nil and chargeAttempted then
            target.charge = nil
        elseif target.charge ~= nil then
            chargeAttempted = true
            local token = casterToken
            if symbols.targetPairs ~= nil then
                for _,p in ipairs(symbols.targetPairs) do
                    token = dmhub.GetTokenById(p.a)
                end
            end
            local chargeLoc = target.charge
            target.charge = nil

            if not self:MovementTokenIsAtLoc(token, chargeLoc) then
                self.Sleep(1)
                self:Speech(token, self:VoiceLines(token, "charge", "Charge!"))
                self.Sleep(0.5)

                --freeMovement: the Charge's movement is part of the ability, not the
                --creature's move action (see the matching note in ExecuteSquadStrike).
                if not self:ExecuteChargeMovement(token, chargeLoc) then
                    return false
                end
                self.Sleep(1)
            end
        end
    end

    local function PairIsLegal(candidateAbility, actor, target)
        return self:StrikePairIsLegal(candidateAbility, actor, target, symbols)
    end

    local function AbilityTargetsAreLegal(candidateAbility)
        if symbols.targetPairs ~= nil then
            for _,pair in ipairs(symbols.targetPairs) do
                if not PairIsLegal(candidateAbility, dmhub.GetTokenById(pair.a), dmhub.GetTokenById(pair.b)) then
                    return false
                end
            end
            return true
        end

        for _,targetInfo in ipairs(targets) do
            if targetInfo.token ~= nil
                and not PairIsLegal(candidateAbility, casterToken, targetInfo.token) then
                return false
            end
        end
        return true
    end

    --After a charge, strike whoever is still in reach rather than nobody: the
    --landing can differ from the plan, or a band can name a target it misses.
    if chargeAttempted and not ability.meleeAndRanged and symbols.targetPairs == nil
        and not AbilityTargetsAreLegal(ability) then
        local legal = {}
        local dropped = {}
        for _,targetInfo in ipairs(targets) do
            if targetInfo.token == nil or PairIsLegal(ability, casterToken, targetInfo.token) then
                legal[#legal+1] = targetInfo
            else
                dropped[#dropped+1] = targetInfo
            end
        end
        if #legal > 0 then
            self:LogDecision("ABILITY TARGETS DROPPED", {
                actor = self.TokenLogName(casterToken),
                actorId = casterToken ~= nil and casterToken.charid or nil,
                ability = ability.name,
                action = self.AbilityActionLogName(ability),
                targets = self.TargetsLogName(dropped),
                reason = "out of legal range or line of sight after the charge",
            })
            targets = legal
        end
    end

    -- Select the variation from the real post-movement position. A failed
    -- charge may fall back to ranged, but can never authorize a distant melee cast.
    if ability.meleeAndRanged then
        if AbilityTargetsAreLegal(ability.meleeVariation) then
            ability = ability.meleeVariation
        elseif AbilityTargetsAreLegal(ability.rangedVariation) then
            ability = ability.rangedVariation
        else
            self:LogDecision("ABILITY CAST REJECTED", {
                actor = self.TokenLogName(casterToken),
                actorId = casterToken ~= nil and casterToken.charid or nil,
                ability = ability.name,
                action = self.AbilityActionLogName(ability),
                targets = self.TargetsLogName(targets),
                reason = "no melee or ranged variation is legal from the actual position",
            })
            return false
        end
    elseif (chargeAttempted or (ability.targetType == "target" and not hasTargetArea))
        and not AbilityTargetsAreLegal(ability) then
        self:LogDecision("ABILITY CAST REJECTED", {
            actor = self.TokenLogName(casterToken),
            actorId = casterToken ~= nil and casterToken.charid or nil,
            ability = ability.name,
            action = self.AbilityActionLogName(ability),
            targets = self.TargetsLogName(targets),
            reason = "actual position does not leave every target in legal range and line of sight",
        })
        if chargeAttempted then
            self._tmp_moveFailure = "charge left target outside legal range or line of sight"
        end
        return false
    end

    --A multi-mode ability only casts in a mode its rules allow: the mode's caster
    --condition and, for each target, its Target Filter. Moves pick the mode; this
    --stops one that skipped the check (e.g. Heal's save on a creature with nothing to save).
    local modeList = ability.multipleModes == true and ability:try_get("modeList") or nil
    if modeList ~= nil and modeList[symbols.mode] ~= nil then
        local blockedFor = nil
        if not ability:ModeAvailableForTarget(casterToken, nil, symbols.mode) then
            blockedFor = "the caster"
        end
        --The caster half is checked once above; per target only the Target Filter is left.
        for _,targetInfo in ipairs(targets) do
            if blockedFor == nil and targetInfo.token ~= nil
                and not ability:ModeTargetFilterPasses(casterToken, targetInfo.token, symbols.mode) then
                blockedFor = self.TokenLogName(targetInfo.token)
            end
        end
        if blockedFor ~= nil then
            self:LogDecision("ABILITY CAST REJECTED", {
                actor = self.TokenLogName(casterToken),
                actorId = casterToken ~= nil and casterToken.charid or nil,
                ability = ability.name,
                action = self.AbilityActionLogName(ability),
                targets = self.TargetsLogName(targets),
                mode = symbols.mode,
                reason = string.format("mode %s is not available for %s", tostring(symbols.mode), blockedFor),
            })
            return false
        end
    end

    if targetArea ~= nil and options.telegraphArea ~= false then
        self:TelegraphAreaAbility(ability, targetArea, symbols)
    end

    --A voiced monster (undead) may bark as it strikes. Not after a charge, which
    --already shouted, and not for a squad strike, which has its own battle cry.
    if not chargeAttempted and symbols.targetPairs == nil then
        self:VoiceStrikeBark(casterToken, ability)
    end

    --Keyed "<casterId>-<targetId>" like the action bar's arrows, so the roll
    --dialog can find each target's arrow and badge it (Cover, High Ground).
    --A squad strike passes in the arrows its members drew (squadRays).
    local rays = {}
    if symbols.targetPairs == nil then
        for _,target in ipairs(targets) do
            if target.token ~= nil then
                rays[string.format("%s-%s", casterToken.charid, target.token.charid)] =
                    dmhub.MarkLineOfSight(casterToken, target.token, casterToken.properties:GetPierceWalls())
            end
        end
    elseif options.squadRays ~= nil then
        rays = options.squadRays
    end
    options.invokeMarkLineOfSight = rays
    --Every exit below must call this, errors included: an error that skipped
    --it left Dread March's arrows on the map for good (B9NKW8HF). The cast
    --also destroys them when it finishes; destroying twice is safe.
    local function DestroyRays()
        for _,ray in pairs(rays) do
            ray:DestroyLineOfSight()
        end
        rays = {}
    end

    --A strike at a target past melee reach (or one with no melee use) is a
    --ranged attack. Checked here, before the cast moves anyone.
    local rangedStrike = false
    if (ability:HasKeyword("Strike") or ability.name == "Ranged Free Strike") and ability:HasKeyword("Ranged") then
        local reach = ability:HasKeyword("Melee") and ability:try_get("meleeRange", 1) or 0
        for _,target in ipairs(targets) do
            if target.token ~= nil and MonsterAI.TargetDistance(casterToken, target.token) > reach then
                rangedStrike = true
            end
        end
    end

    --Affordable only with a roll discount these targets won't give: the roll card
    --would hold the roll and cancel the cast. Failing the move here keeps the AI
    --from picking it again this turn.
    local unearned = MonsterAI.UnearnedCostDiscountReason(casterToken, ability, targets, symbols.mode)
    if unearned ~= nil then
        DestroyRays()
        self:LogDecision("ABILITY CAST REJECTED", {
            actor = self.TokenLogName(casterToken),
            actorId = casterToken.charid,
            ability = ability.name,
            action = self.AbilityActionLogName(ability),
            targets = self.TargetsLogName(targets),
            reason = unearned,
        })
        self._tmp_moveFailure = "cannot afford " .. ability.name .. ": " .. unearned
        return false
    end

    ability = ability:MakeTemporaryClone()

    --Keep multipleModes intact because behavior mode filters depend on it.
    --The AI already chose symbols.mode above, defaulting to mode 1, so only
    --the mode picker should be bypassed when this ability is invoked.
    options.modeResolved = true

    local startedAt = dmhub.Time()
    self:LogDecision("ABILITY CAST START", {
        actor = self.TokenLogName(casterToken),
        actorId = casterToken ~= nil and casterToken.charid or nil,
        ability = ability.name,
        action = self.AbilityActionLogName(ability),
        targets = self.TargetsLogName(targets),
        mode = symbols.mode,
        targetType = ability.targetType,
    })
    options.symbols = symbols
    options.targets = targets
    options.countsAsCast = true

    local finished = false

    local maliceQueue = dmhub.initiativeQueue
    local maliceHistory = nil
    local maliceKey = nil
    if ability.categorization == "Malice" and maliceQueue ~= nil and not maliceQueue.hidden then
        maliceHistory = MaliceAbilityHistory(maliceQueue)
        maliceKey = MaliceAbilityHistoryKey(ability)
    end

    --Set when the cast actually starts. ExecuteInvoke can return without ever
    --casting (its invoker died first: a hero's reaction killed the squad
    --minion about to strike, KHP6WT3V), and then OnFinishCast never comes.
    local began = false
    local OnBeginCast = ability:try_get("OnBeginCast")
    ability.OnBeginCast = function(ability, options)
        began = true
        if OnBeginCast then
            OnBeginCast(ability, options)
        end
    end

    --Set when the cast ends aborted: its roll card was cancelled (the roll never
    --landed), so nothing happened and its action is still unspent.
    local aborted = false

	local OnFinishCast = ability:try_get("OnFinishCast")
    ability.OnFinishCast = function (ability, options)
        aborted = options.abort == true
        if maliceHistory ~= nil and not options.abort and not options.atexit then
            --maliceKey is set together with maliceHistory above.
            ---@cast maliceKey -nil
            maliceHistory[maliceKey] = true
        end
        if OnFinishCast then
            OnFinishCast(ability, options)
        end
        
        finished = true
    end

    --Every event this cast raises on a hero (the damage it deals, the effects
    --it applies) is stamped with an AI activity by creature:DispatchEvent, so a
    --prompt it provokes -- the Talent's Repulsive Ward -- is a pending reaction
    --the wait below holds the AI on, exactly as an opportunity attack holds a
    --MoveToken. A caller that already opened an activity on the caster
    --(ExecuteAdvanceFallback) keeps its id; its own later wait is then a no-op.
    local previousActivityId = creature.GetTokenAIActivity(casterToken.charid)
    local activityId = previousActivityId or dmhub.GenerateGuid()
    --Casts nest (Dread March runs each marching undead's speech as its own
    --cast), so restore the outer cast's activity afterwards rather than
    --clearing it: cleared, the outer cast's later damage carried no activity
    --and the AI stopped waiting on the heroes' triggers (Ward of Nature's
    --Affection, 2026-10-18 playtest).
    local previousInProgress = creature.GetAIActivityInProgress()
    creature.SetTokenAIActivity(casterToken.charid, activityId)
    creature.SetAIActivityInProgress(activityId)

    local castOk, castErr = RunYieldingFunction(function()
        ActivatedAbilityInvokeAbilityBehavior.ExecuteInvoke(casterToken, ability, casterToken, "inherit", symbols, options)

        --ExecuteInvoke waits out the cast itself, so a cast that never began
        --by the time it returns never will: stop waiting for its finish.
        while not finished and began do
            coroutine.yield(0.1)
        end
    end)

    creature.SetAIActivityInProgress(previousInProgress)
    creature.SetTokenAIActivity(casterToken.charid, previousActivityId)
    if not castOk then
        DestroyRays()
        error(castErr)
    end

    if rangedStrike then
        local strikers = self:try_get("_tmp_rangedStrikers") or {}
        strikers[casterToken.charid] = true
        self._tmp_rangedStrikers = strikers
    end

    self:LogDecision("ABILITY CAST FINISHED", {
        actor = self.TokenLogName(casterToken),
        actorId = casterToken ~= nil and casterToken.charid or nil,
        ability = ability.name,
        action = self.AbilityActionLogName(ability),
        targets = self.TargetsLogName(targets),
        result = cond(not finished, "never began (caster gone or invoke ended)", cond(aborted, "aborted (roll cancelled)", "OnFinishCast received")),
        duration = dmhub.Time() - startedAt,
    })

    --An aborted cast did nothing and left its action unspent, so the same move would
    --win again next cycle and abort again (the Shadow cast Coup de Grace six times,
    --2026-12-05). A failed move is not picked again this turn.
    if aborted and self:try_get("_tmp_moveFailure") == nil then
        self._tmp_moveFailure = ability.name .. " was cancelled before it resolved"
    end

    --When the AI answers a prompt a hero's cast raised (To the Death!'s free
    --strike speaks first), this runs inside that hero's cast coroutine. That
    --cast waits on this answer, so waiting for it here deadlocks (SGR7XHNR).
    local enclosingCo = coroutine.running()

    local completed, reason
    local waitOk, waitErr = RunYieldingFunction(function()
        completed, reason = self:WaitForActivityReactions(activityId)
        --A hero's cast this one set off may still be resolving (C7YTDXC6).
        if completed then
            completed, reason = self:WaitForHeroCasts(nil, enclosingCo, startedAt)
        end
        --Only the outermost cast resolves the triggers below: inside another
        --cast (the AI's own, or a hero's whose prompt it is answering) they
        --can't go off until that cast ends, and waiting stalled up to 30s.
        local outermost = previousInProgress == nil and not MonsterAI.OuterCastRunning(startedAt)
        --A monster this cast killed may explode now (Loyalty Collar).
        if completed and outermost and self:ResolveDyingCreatureTriggers() > 0 then
            completed, reason = self:WaitForHeroCasts(nil, enclosingCo, startedAt)
        end
        --Bleeding costs Stamina right after the action, before the creature does
        --anything else and before End Turn's save can end it.
        if completed and outermost and self:ResolveOwnHostileTriggers(casterToken) > 0 then
            completed, reason = self:WaitForHeroCasts(nil, enclosingCo, startedAt)
        end
    end)
    if not waitOk then
        DestroyRays()
        error(waitErr, 0)
    end
    if not completed then
        self._tmp_abortTurn = reason
        DestroyRays()
        error(reason)
    end
    self.Sleep(options.sleep or 1.0)

    self:ResolvePendingMinionDeaths()

    DestroyRays()
end

--- The cheapest reachable concealed square with no enemy next to it (an
--- adjacent enemy would see through the Hide), or nil.
--- @return Loc|nil
function MonsterAI:FindReachableConcealment()
    local bestLoc = nil
    local bestScore = nil
    for _,info in pairs(self.paths) do
        local destLoc = info.loc

        if bestScore == nil or info.cost < bestScore then
            self:ExecuteWithTheoreticalMovementLoc(self.token, destLoc, function()
                if self.token.properties:IsConcealed() and not self:EnemyAdjacent(self.token) then
                    bestLoc = info.loc
                    bestScore = info.cost
                end
            end)
        end
    end

    return bestLoc
end

--------------------------------------------------------------------------------
-- Speech audiences. A monster talking to its own side (or to itself) speaks its
-- group's tongue, so players whose heroes don't know it see scrambled text. A
-- line meant for the heroes -- a taunt, a threat, rules feedback -- is spoken in
-- the language the most heroes share (Caelian, usually); see
-- creature:LanguageForHeroes. Mark such a line by wrapping it:
--
--   local H = MonsterAI.ToHeroes
--   knockback = {"Knockback!", H"I'll give you a good shove"},
--
-- Plain strings stay in the creature's own tongue. options.to = "heroes" on a
-- Speech/SpeakNow call marks every line of that call; options.language (an id or
-- a name) overrides both.
--------------------------------------------------------------------------------

---@class MonsterAISpeechLine
---@field text string
---@field to string "heroes"

--- Wraps a speech line so it is said to the heroes, in a language they share.
--- @param text string
--- @return MonsterAISpeechLine
function MonsterAI.ToHeroes(text)
    return {text = text, to = "heroes"}
end

--- Picks the line to say from a string, a wrapped line, or a list of either,
--- and who it is for ("heroes", or nil for the creature's own side).
--- @param text string|MonsterAISpeechLine|(string|MonsterAISpeechLine)[]|nil
--- @param options table|nil
--- @return string|nil text
--- @return string|nil to
function MonsterAI.PickSpeechLine(text, options)
    local entry = text
    if type(entry) == "table" and entry.text == nil then
        if #entry == 0 then
            return nil, nil
        end
        entry = entry[math.random(1, #entry)]
    end
    local to = options ~= nil and options.to or nil
    if type(entry) == "table" then
        ---@cast entry MonsterAISpeechLine
        return entry.text, entry.to or to
    end
    ---@cast entry string|nil
    return entry, to
end

--- The language a line is spoken in: options.language when given, the one the
--- heroes share for to = "heroes", else the creature's own (or its voice's).
--- nil when it speaks none.
--- @param token CharacterToken
--- @param to string|nil
--- @param language string|nil
--- @return string|nil
function MonsterAI.SpeechLanguage(token, to, language)
    if language ~= nil then
        local id = MonsterAI.FindLanguageId(language)
        if id ~= nil then
            return id
        end
    end
    local result = nil
    if to == "heroes" then
        result = token.properties:LanguageForHeroes()
    else
        result = token.properties:CurrentlySpokenLanguage()
    end
    return result or MonsterAI.VoiceLanguage(token)
end

local function LogSpeech(token, text, to, language)
    local languageName = "none"
    if language ~= nil then
        local info = (dmhub.GetTable(Language.tableName) or {})[language]
        languageName = info ~= nil and tostring(info.name) or language
    end
    print(string.format("AI:: SPEECH actor=%s to=%s language=%s text=%s",
        MonsterAI.TokenLogName(token), to or "allies", AILogText(languageName), AILogText(text or "")))
end

function MonsterAI:Speech(token, text, options)
    if not token.valid then
        return
    end
    local line, to = MonsterAI.PickSpeechLine(text, options)
    if line == nil then
        return
    end
    local language = MonsterAI.SpeechLanguage(token, to, options ~= nil and options.language or nil)

    --A creature with no language of its own whose voice names one (undead
    --speak Caelian) would only say "..." through the Speech ability, so its
    --line is shown directly, with the same pause the cast would have taken.
    if MonsterAI.VoiceLanguage(token) ~= nil then
        self:SpeakNow(token, line, {to = to, language = language})
        self.Sleep((options ~= nil and options.sleep) or 1.0)
        return
    end
    local ability = MCDMImporter.GetStandardAbility("Speech")
    --nil when the standardAbilities table has no "Speech" row; the speech is cosmetic, so skip it.
    if ability == nil then
        return
    end
    ability = ability:MakeTemporaryClone()

    MCDMUtils.DeepReplace(ability, "<<text>>", line)
    --The Speech ability picks the creature's own language; tell it ours instead.
    if language ~= nil then
        for _,behavior in ipairs(ability.behaviors) do
            if behavior.typeName == "ActivatedAbilityCharacterSpeechBehavior" then
                ---@cast behavior ActivatedAbilityCharacterSpeechBehavior
                behavior.languageOverride = language
            end
        end
    end
    LogSpeech(token, line, to, language)

    local castOptions = {}
    for k,v in pairs(options or {}) do
        if k ~= "to" and k ~= "language" then
            castOptions[k] = v
        end
    end
    self:ExecuteAbility(token, ability, {}, castOptions)
end

--The id of a language given by id or by name (case-insensitive), or nil.
--- @param idOrName string
--- @return string|nil
function MonsterAI.FindLanguageId(idOrName)
    local languages = dmhub.GetTable(Language.tableName) or {}
    if languages[idOrName] ~= nil then
        return idOrName
    end
    local wanted = string.lower(idOrName)
    for id, language in unhidden_pairs(languages) do
        if string.lower(tostring(language.name)) == wanted then
            return id
        end
    end
    return nil
end

--Show a speech bubble over a token straight away. Speech() casts an ability
--and waits for it, so several tokens could not talk at once; this writes the
--bubble directly, as the Character Speech behavior does. A creature that
--speaks no language says "...". Lines and options.to / options.language work
--as for Speech (see "Speech audiences" above). options.dying also lets a
--creature at 0 Stamina that is still on the map speak (its last words before
--a To the Death! strike).
function MonsterAI:SpeakNow(token, text, options)
    local dyingSpeaker = options ~= nil and options.dying and MonsterAI.TokenIsDyingOnMap(token)
    if not dyingSpeaker and not MonsterAI.TokenIsLiveCombatant(token) then
        return
    end
    local line, to = MonsterAI.PickSpeechLine(text, options)
    if line == nil then
        return
    end
    text = line
    local language = MonsterAI.SpeechLanguage(token, to, options ~= nil and options.language or nil)
    if language == nil then
        text = "..."
    end
    LogSpeech(token, text, to, language)
    token:ModifyProperties{
        description = "Speech",
        undoable = false,
        execute = function()
            token.properties:CharacterSpeech{
                text = text,
                langid = language,
            }
        end,
    }
end

--------------------------------------------------------------------------------
-- Voices: how a family of monsters talks. A band registers one to give its
-- creatures a language when they know none, and its own lines for the shouts
-- the framework makes on their behalf (charge, retreat, squad calls, generic
-- moves) plus an occasional bark as they strike. The undead voice is in
-- MonsterAIUndead.lua.
--
-- MonsterAI:RegisterVoice{
--     id = "Undead",
--     match = function(token) return true end,  --which creatures use it
--     language = "Caelian",        --id or name; only used when they know none
--     strikeChance = 0.35,         --chance of a bark on a strike, once per turn
--     lines = function(token, situation) return {"Die!"} end,
-- }
--
-- lines() returns a string or a list of strings, or nil to keep the
-- framework's own line. Situations: "strike", "charge", "retreat",
-- "squadCall", "squadAnswer", "knockback", "grab", "aidAttack".
--------------------------------------------------------------------------------

---@class MonsterAIVoice
---@field id string
---@field match fun(token: CharacterToken): boolean
---@field language? string
---@field strikeChance? number
---@field lines fun(token: CharacterToken, situation: string): string|string[]|nil

---@type MonsterAIVoice[]
MonsterAI.voices = {}

--- @param args MonsterAIVoice
function MonsterAI:RegisterVoice(args)
    for i,voice in ipairs(MonsterAI.voices) do
        if voice.id == args.id then
            MonsterAI.voices[i] = args
            return
        end
    end
    MonsterAI.voices[#MonsterAI.voices+1] = args
end

--The voice a creature speaks with, or nil. The first registered match wins.
--- @param token CharacterToken|nil
--- @return MonsterAIVoice|nil
function MonsterAI.VoiceFor(token)
    if TokenLeftMap(token) then
        return nil
    end
    for _,voice in ipairs(MonsterAI.voices) do
        local ok, matches = pcall(voice.match, token)
        if ok and matches then
            return voice
        end
    end
    return nil
end

--The language a creature's voice gives it, only when it knows none of its own.
--- @param token CharacterToken
--- @return string|nil
function MonsterAI.VoiceLanguage(token)
    local voice = MonsterAI.VoiceFor(token)
    if voice == nil or voice.language == nil then
        return nil
    end
    if token.properties:CurrentlySpokenLanguage() ~= nil then
        return nil
    end
    return MonsterAI.FindLanguageId(voice.language)
end

--The creature's own lines for a situation, or `default` when its voice has none.
--- @param token CharacterToken
--- @param situation string
--- @param default string|string[]|nil
--- @return string|string[]|nil
function MonsterAI:VoiceLines(token, situation, default)
    local voice = MonsterAI.VoiceFor(token)
    if voice ~= nil then
        local ok, lines = pcall(voice.lines, token, situation)
        if ok and lines ~= nil and (type(lines) == "string" or #lines > 0) then
            return lines
        end
    end
    return default
end

--charid -> the turn ("<queue guid>|<round>|<turn>") the creature last barked in.
local g_voiceBarkTurn = {}

local function VoiceTurnKey()
    local q = dmhub.initiativeQueue
    if q == nil then
        return "none"
    end
    return string.format("%s|%s|%s", tostring(q:try_get("guid")), tostring(q:try_get("round")), tostring(q:try_get("turn")))
end

--Maybe bark as a voiced creature strikes: at most once per creature per turn,
--with its voice's strikeChance. Called by ExecuteAbility before a strike's cast.
--- @param token CharacterToken
--- @param ability ActivatedAbility
function MonsterAI:VoiceStrikeBark(token, ability)
    local isStrike = ability:HasKeyword("Strike") or ability.name == "Melee Free Strike" or ability.name == "Ranged Free Strike"
    if not isStrike then
        return
    end
    local voice = MonsterAI.VoiceFor(token)
    if voice == nil or (voice.strikeChance or 0) <= 0 then
        return
    end
    local turnKey = VoiceTurnKey()
    if g_voiceBarkTurn[token.charid] == turnKey then
        return
    end
    local lines = self:VoiceLines(token, "strike", nil)
    if lines == nil or math.random() >= voice.strikeChance then
        return
    end
    g_voiceBarkTurn[token.charid] = turnKey
    self:SpeakNow(token, lines)
    self.Sleep(0.6)
end

--A squad's battle cry before it moves: the captain (or, without one, a
--planned member) calls the attack, then two or three others shout back together.
function MonsterAI:AnnounceSquadStrike(plans, ability)
    local speakers = {}
    for _,plan in ipairs(plans) do
        if self.TokenIsLiveCombatant(plan.token) then
            speakers[#speakers+1] = plan.token
        end
    end
    for i=#speakers,2,-1 do
        local j = math.random(1, i)
        speakers[i], speakers[j] = speakers[j], speakers[i]
    end

    local caller = nil
    if self.squadCaptain and self.TokenIsLiveCombatant(self.squadCaptain) then
        caller = self.squadCaptain
    else
        caller = table.remove(speakers)
    end
    if caller == nil then
        return
    end
    local callLines = ability:HasKeyword("Melee") and self.squadCallLines.melee or self.squadCallLines.ranged
    self:SpeakNow(caller, self:VoiceLines(caller, "squadCall", callLines))

    local answerCount = math.min(#speakers, math.random(2, 3))
    if answerCount > 0 then
        self.Sleep(0.35)
        local lines = {}
        for i,line in ipairs(self.squadAnswerLines) do
            lines[i] = line
        end
        for i=#lines,2,-1 do
            local j = math.random(1, i)
            lines[i], lines[j] = lines[j], lines[i]
        end
        for i=1,answerCount do
            --A voiced member answers with its own lines; the rest share the shuffle.
            self:SpeakNow(speakers[i], self:VoiceLines(speakers[i], "squadAnswer", lines[(i-1) % #lines + 1]))
        end
    end
    self.Sleep(0.8)
end

function MonsterAI:LogMove(monsterType, moveid, message, options)
    options = options or {}
    if self.log.analysis == nil then
        self.log.analysis = self:Analysis()
        self.log.updatedAnalysis = dmhub.GenerateGuid()
    end

    for _,entry in ipairs(self.log.analysis) do
        if entry.monsterType == monsterType then
            for _,move in ipairs(entry.moves) do
                if move.id == moveid then
                    move.log = move.log or {}
                    if #move.log > 0 and options.onlyIfEmpty then
                        return
                    end
                    move.log[#move.log+1] = message
                    return
                end
            end
        end
    end
end

MonsterAI.AbilityCategories = {
    "Malice Abilities",
    "Main Actions",
    "Basic Strikes",
    "Maneuvers",
    "Villain Actions",
    "Tactics",
    "Behaviors",
}

local g_abilityCategoryOrder = {}
for i,cat in ipairs(MonsterAI.AbilityCategories) do
    g_abilityCategoryOrder[cat] = i
end

--- A move, tactic, Malice ability or villain action a monster type can use, as
--- listed in the Monster AI panel's analysis.
--- @class MonsterAIAnalysisMove
--- @field id string
--- @field category string
--- @field abilities string[]
--- @field monsterType? string
--- @field description? string
--- @field enabled? boolean
--- @field synthesized? boolean True for fallback moves generated from ability metadata.
--- @field log? string[] Decision messages appended by MonsterAI:LogMove.

--- @class MonsterAIAnalysisEntry
--- @field monsterType string
--- @field language? Language The language the monster currently speaks.
--- @field moves MonsterAIAnalysisMove[]

--- @return MonsterAIAnalysisEntry[]
function MonsterAI:Analysis()
    local result = {}
    local monstersSeen = {}
    local tokens = dmhub.allTokens
    local queue = dmhub.initiativeQueue
    if queue ~= nil and (not queue.hidden) then
        for _,tok in ipairs(tokens) do
            local monsterType = tok.properties:try_get("monster_type", nil)
            local initiativeid = InitiativeQueue.GetInitiativeId(tok)
            if monsterType ~= nil and initiativeid ~= nil and queue.entries[initiativeid] ~= nil and (not queue:IsEntryPlayer(initiativeid)) and (not monstersSeen[monsterType]) then
                monstersSeen[monsterType] = true

                local languageid = tok.properties:CurrentlySpokenLanguage()
                ---@type Language|nil
                local language = nil
                if languageid then
                    language = dmhub.GetTable(Language.tableName)[languageid]
                end

                local resultEntry = {
                    monsterType = monsterType,
                    language = language,
                    moves = {},
                }
                result[#result+1] = resultEntry

                for moveid,move in pairs(self.moves) do
                    if self.MoveMatchesMonster(tok, move, true) then
                        resultEntry.moves[#resultEntry.moves+1] = {
                            monsterType = monsterType,
                            id = moveid,
                            description = move.description,
                            category = move.category,
                            abilities = move.abilities,
                            enabled = move.enabled ~= false,
                        }
                    end
                end

                if not tok.properties.minion then
                    local claimedAbilities = self:GetClaimedAbilityNames(tok)
                    for _,ability in ipairs(tok.properties:GetActivatedAbilities()) do
                        if not claimedAbilities[ability.name] then
                            local profile = self:GetSynthesizedProfileAnyMode(tok, ability)
                            if profile ~= nil then
                                resultEntry.moves[#resultEntry.moves+1] = {
                                    monsterType = monsterType,
                                    id = SynthesizedMoveId(ability),
                                    description = string.format(
                                        "Fallback AI generated at %.2f confidence from the ability's %s and targeting metadata.",
                                        profile.confidence, profile.reason),
                                    category = cond(profile.actionResource == CharacterResource.maneuverResourceId
                                        or profile.actionResource == CharacterResource.freeManeuverResourceId,
                                        "Maneuvers", "Main Actions"),
                                    abilities = {ability.name},
                                    enabled = true,
                                    synthesized = true,
                                }
                            end
                        end
                    end
                end

                for moveid,move in pairs(self.maliceAbilities) do
                    if self.MaliceAbilityMatchesMonster(tok, move, true) then
                        resultEntry.moves[#resultEntry.moves+1] = {
                            monsterType = monsterType,
                            id = moveid,
                            description = move.description,
                            category = move.category,
                            abilities = move.abilities,
                            enabled = move.enabled ~= false,
                        }
                    end
                end

                for moveid,move in pairs(self.tactics) do
                    --behaviors with target edges sit in tactics too; listed below.
                    if not move.behavior and self.MoveMatchesMonster(tok, move, true) then
                        resultEntry.moves[#resultEntry.moves+1] = {
                            monsterType = monsterType,
                            id = moveid,
                            description = move.description,
                            category = move.category,
                            abilities = {},
                            enabled = move.enabled ~= false,
                        }
                    end
                end

                for behaviorid,behavior in pairs(self.behaviors) do
                    if self.HasBehavior(tok, behaviorid, true) then
                        resultEntry.moves[#resultEntry.moves+1] = {
                            monsterType = monsterType,
                            id = behaviorid,
                            description = behavior.description,
                            category = behavior.category,
                            abilities = {},
                            enabled = true,
                        }
                    end
                end

                for moveid,move in pairs(self.villainActions) do
                    if self.MoveMatchesMonster(tok, move, true) then
                        resultEntry.moves[#resultEntry.moves+1] = {
                            monsterType = monsterType,
                            id = moveid,
                            description = move.description,
                            category = move.category,
                            abilities = move.abilities,
                            enabled = move.enabled ~= false,
                        }
                    end
                end

                table.sort(resultEntry.moves, function(a,b)
                    return (g_abilityCategoryOrder[a.category or "Maneuvers"] or 0) < (g_abilityCategoryOrder[b.category or "Maneuvers"] or 0)
                end)

                if tok.properties.minion then
                    local abilities = tok.properties:GetActivatedAbilities()
                    for _,ability in ipairs(abilities) do
                        if MonsterAI.IsMinionSignatureAbility(ability) then
                            resultEntry.moves[#resultEntry.moves+1] = {
                                id = "Minion Signature Ability",
                                category = "Main Actions",
                                description = "The Squad will move into a position that can maximize their number of targets and then use this ability.",
                                abilities = {ability.name},
                            }
                        end
                    end
                end
            end
        end
    end

    return result
end


--- Plan the answer to the next prompt the caster's cast raises. With abilityName set,
--- only the prompt for that ability takes it (see MonsterAI.ExpectedPromptMatches).
--- @param options {casterid: string, targets: {token: nil|CharacterToken, loc: nil|Loc}[], sleep: nil|number, abilityName: nil|string}
function MonsterAI:SetTargetsForExpectedPrompt(options)
   self._tmp_expectedPromptTarget = options
end

function MonsterAI:IsMoveEnabledForMonster(monsterType, id)
    local move = self.moves[id] or self.tactics[id] or self.behaviors[id] or self.maliceAbilities[id] or self.villainActions[id]
    if move ~= nil then
        if move.disabledForMonsters ~= nil and move.disabledForMonsters[monsterType] then
            return false
        end
        return true
    end
    return false
end

function MonsterAI:SetMoveEnabledForMonster(monsterType, id, enabled)
    local move = self.moves[id] or self.tactics[id] or self.behaviors[id] or self.maliceAbilities[id] or self.villainActions[id]
    if move ~= nil then
        move.disabledForMonsters = move.disabledForMonsters or {}
        move.disabledForMonsters[monsterType] = not enabled
    end
end

--"file.lua:line" of the code that called a Register* function below, kept
--as registeredAt so the bestiary assessment (MonsterAISupport.lua) can point
--at the hand-written AI. Chunk names look like "Monster AI : MonsterAIGoblins".
local function RegistrationCallSite()
    local info = debug.getinfo(3, "Sl")
    if info == nil then
        return nil
    end
    local file = string.match(info.source or "", ":%s*(.-)%s*$") or info.short_src or "?"
    return string.format("%s.lua:%d", file, info.currentline or 0)
end

function MonsterAI:RegisterMove(args)
    if args.category == nil then
        args.category = "Main Actions"
    end
    args.registeredAt = RegistrationCallSite()
    self.moves[args.id] = args
end

function MonsterAI:RegisterMaliceAbility(args)
    args.category = "Malice Abilities"
    args.minimumScore = args.minimumScore or self.maliceAbilityMinimumScore
    args.registeredAt = RegistrationCallSite()
    self.maliceAbilities[args.id] = args
end

function MonsterAI:RegisterVillainAction(args)
    args.category = "Villain Actions"
    args.registeredAt = RegistrationCallSite()
    self.villainActions[args.id] = args
end

function MonsterAI:RegisterPrompt(args)
    args.registeredAt = RegistrationCallSite()
    for _,prompt in ipairs(args.prompts) do
        self.prompts[prompt] = args
    end
end

function MonsterAI:RegisterTrigger(args)
    args.registeredAt = RegistrationCallSite()
    for _,guid in ipairs(args.abilityGuids or {}) do
        self.triggerHandlersByGuid[guid] = args
    end

    for _,abilityName in ipairs(args.abilities or {}) do
        if args.monsters ~= nil then
            for _,monsterType in ipairs(args.monsters) do
                local qualifiedName = string.format("%s:%s", monsterType, abilityName)
                self.triggerHandlersByMonsterAbility[qualifiedName] = args
            end
        else
            self.triggerHandlersByAbility[abilityName] = args
        end
    end

    for _,triggerText in ipairs(args.triggers or {}) do
        if args.monsters ~= nil then
            for _,monsterType in ipairs(args.monsters) do
                local qualifiedText = string.format("%s:%s", monsterType, triggerText)
                self.triggerHandlersByMonsterText[qualifiedText] = args
            end
        else
            self.triggerHandlersByText[triggerText] = args
        end
    end
end

function MonsterAI:RegisterTactic(args)
    args.category = "Tactics"
    self.tactics[args.id] = args
end

--Behavior modules ------------------------------------------------------------
--A behavior is a switchable piece of a monster's personality ("Bully", "Avoid
--Opportunity Attacks"). Unlike a tactic it is OFF unless switched on: by the
--monster types its registration lists (`monsters`, or `allMonsters = true`),
--or by a behavior source such as an Encounter of the Week script.
--
--  MonsterAI:RegisterBehavior{
--      id = "Bully",
--      description = "...",
--      aliases = {"bullies"},      --other names a script may use
--      monsters = {"Gnoll Marauder"},
--      targetEdges = function(self, token, tokenLoc, enemy, ability) ... end,
--  }
--
--`targetEdges` (optional) works exactly like a tactic's `score`: edges added to
--each strike target. A behavior without it is read by the core through
--MonsterAI.HasBehavior(token, id).

--- @class MonsterAIBehavior
--- @field id string
--- @field description string
--- @field aliases? string[]
--- @field monsters? string[]
--- @field allMonsters? boolean
--- @field targetEdges? fun(ai: MonsterAI, token: CharacterToken, tokenLoc: Loc, enemy: CharacterToken, ability: ActivatedAbility): number|nil
--- @field disabledForMonsters? table<string, boolean>
--- @field category? string Set by RegisterBehavior: "Behaviors".
--- @field behavior? boolean Set by RegisterBehavior; marks the tactic entry as a behavior.
--- @field registeredAt? string Set by RegisterBehavior: "file.lua:line".
--- @field score? fun(ai: MonsterAI, token: CharacterToken, tokenLoc: Loc, enemy: CharacterToken, ability: ActivatedAbility): number|nil Set by RegisterBehavior from targetEdges.

--- @param args MonsterAIBehavior
function MonsterAI:RegisterBehavior(args)
    args.category = "Behaviors"
    args.behavior = true
    args.registeredAt = RegistrationCallSite()
    self.behaviors[args.id] = args
    if args.targetEdges ~= nil then
        --a behavior with target edges runs through the tactic machinery, so
        --every strike planner and free strike already picks it up.
        args.score = args.targetEdges
        self.tactics[args.id] = args
    end
end

--Lower-cased letters and digits only, so "Avoid Opportunity Attacks." and
--"avoid opportunity-attacks" name the same behavior.
local function BehaviorKey(name)
    return (string.gsub(string.lower(tostring(name or "")), "[^%a%d]", ""))
end

--- The registered behavior a script or command names (its id or an alias,
--- ignoring case, spaces and punctuation), or nil.
--- @param name string
--- @return MonsterAIBehavior|nil
function MonsterAI.FindBehavior(name)
    local key = BehaviorKey(name)
    for id,behavior in pairs(MonsterAI.behaviors) do
        if BehaviorKey(id) == key then
            return behavior
        end
        for _,alias in ipairs(behavior.aliases or {}) do
            if BehaviorKey(alias) == key then
                return behavior
            end
        end
    end
    return nil
end

--- Add a source of per-encounter behavior switches. `fn(token, behaviorId)`
--- returns true (on), false (off) or nil (no opinion). When several sources
--- answer, the one registered last wins. Re-registering an id replaces it.
--- @param id string
--- @param fn fun(token: CharacterToken, behaviorId: string): boolean|nil
function MonsterAI.RegisterBehaviorSource(id, fn)
    for i,source in ipairs(MonsterAI.behaviorSources) do
        if source.id == id then
            MonsterAI.behaviorSources[i] = {id = id, fn = fn}
            return
        end
    end
    MonsterAI.behaviorSources[#MonsterAI.behaviorSources+1] = {id = id, fn = fn}
end

local function BehaviorSourceSetting(token, behaviorId)
    local result = nil
    for _,source in ipairs(MonsterAI.behaviorSources) do
        local ok, setting = pcall(source.fn, token, behaviorId)
        if ok and setting ~= nil then
            result = setting == true
        end
    end
    return result
end

--- Is this behavior on for this creature? Behavior sources (an encounter's
--- script) decide first, then the registration's monster types. The Monster AI
--- panel's per-type switch can still turn it off unless includeDisabled.
--- @param token CharacterToken
--- @param behaviorId string
--- @param includeDisabled? boolean
--- @return boolean
function MonsterAI.HasBehavior(token, behaviorId, includeDisabled)
    local behavior = MonsterAI.behaviors[behaviorId]
    if behavior == nil or TokenLeftMap(token) then
        return false
    end
    local monsterType = token.properties:try_get("monster_type", "")
    local on = BehaviorSourceSetting(token, behaviorId)
    if on == nil then
        on = behavior.allMonsters == true
            or MonsterAI.ListsAnyMonsterType(behavior.monsters or {}, MonsterAI.AIMonsterTypes(token.properties))
    end
    if not on then
        return false
    end
    if not includeDisabled and behavior.disabledForMonsters ~= nil and behavior.disabledForMonsters[monsterType] then
        return false
    end
    return true
end

--- /testai support: drive the AI machinery for a single named ability on the
--- selected token, without needing an active combat or the AI thread running.

local function TestAIMessage(message)
    print("AI TEST::", message)
    chat.Send("/testai: " .. message)
end

--grant whatever the token is missing to pay for the ability: malice or other
--global pools, action/maneuver/triggered action usage, per-ability charges.
--Returns a list of human readable descriptions of what was granted.
local function TestAIGrantResources(token, ability)
    local resourcesTable = dmhub.GetTable(CharacterResource.tableName)
    local grantedQuantities = {}
    local grantedNames = {}

    for attempt=1,3 do
        local cost = ability:GetCost(token)
        if cost.canAfford then
            break
        end

        local resourcesAvailable = token.properties:GetResources()
        local globalGrants = {}
        local creatureGrants = {}

        for _,detail in ipairs(cost.details or {}) do
            if detail.canAfford == false and detail.cost ~= nil then
                local resourceInfo = resourcesTable[detail.cost]
                local refreshType = detail.refreshType
                if refreshType == nil and resourceInfo ~= nil then
                    refreshType = resourceInfo.usageLimit
                end

                if refreshType ~= nil and refreshType ~= "none" then
                    local max
                    if refreshType == "global" then
                        max = CharacterResource.GetGlobalResource(detail.cost)
                    else
                        max = resourcesAvailable[detail.cost] or 0
                    end
                    if detail.maxCharges ~= nil then
                        max = detail.maxCharges
                    end

                    local usage = token.properties:GetResourceUsage(detail.cost, refreshType)
                    local needed = (detail.quantity or 1) - (max - usage)
                    if needed > 0 then
                        local grant = {
                            resourceid = detail.cost,
                            refreshType = refreshType,
                            quantity = needed,
                        }
                        if resourceInfo ~= nil then
                            grant.name = resourceInfo.name
                        else
                            grant.name = "charges of " .. ability.name
                        end
                        if refreshType == "global" then
                            globalGrants[#globalGrants+1] = grant
                        else
                            creatureGrants[#creatureGrants+1] = grant
                        end
                    end
                end
            end
        end

        if #globalGrants == 0 and #creatureGrants == 0 then
            break
        end

        local function RecordGrant(grant)
            if grantedQuantities[grant.name] == nil then
                grantedNames[#grantedNames+1] = grant.name
            end
            grantedQuantities[grant.name] = (grantedQuantities[grant.name] or 0) + grant.quantity
        end

        for _,grant in ipairs(globalGrants) do
            CharacterResource.SetGlobalResource(grant.resourceid, CharacterResource.GetGlobalResource(grant.resourceid) + grant.quantity, "/testai grant")
            RecordGrant(grant)
        end

        if #creatureGrants > 0 then
            token:ModifyProperties{
                description = "Grant resources for /testai",
                undoable = false,
                execute = function()
                    for _,grant in ipairs(creatureGrants) do
                        token.properties:RefreshResource(grant.resourceid, grant.refreshType, grant.quantity, "/testai grant")
                    end
                end,
            }
            for _,grant in ipairs(creatureGrants) do
                RecordGrant(grant)
            end
        end

        --GetResources() is cached per game-update tick, so a same-frame
        --re-check of GetCost would not see grants that raised a pool
        --(e.g. the villain action budget). Bust the cache before re-checking.
        token.properties:InvalidateResources()
    end

    local granted = {}
    for _,name in ipairs(grantedNames) do
        granted[#granted+1] = string.format("%d %s", grantedQuantities[name], name)
    end
    return granted
end

--out of combat there is no initiative queue to enumerate combatants from, so
--treat every live token on the map as a combatant instead.
local function TestAISetupOutOfCombat(ai, token)
    ai.token = token
    ai.abilities = token.properties:GetActivatedAbilities()
    ai.enemyTokens = {}
    ai.allyTokens = {}
    ai.activeTactics = {}

    for id,tactic in pairs(ai.tactics) do
        if MonsterAI.MoveMatchesMonster(token, tactic) then
            ai.activeTactics[id] = tactic
        end
    end

    for _,other in ipairs(dmhub.allTokens) do
        if other.valid and other.properties ~= nil and not other.properties:IsDead() then
            if dmhub.TokensAreFriendly(token, other) then
                ai.allyTokens[#ai.allyTokens+1] = other
            else
                ai.enemyTokens[#ai.enemyTokens+1] = other
            end
        end
    end
end

local function TestAIExecuteSquadStrike(ai, token, ability)
    local squadid = token.properties:MinionSquad()
    ai.squadMembers = {}
    ai.squadCaptain = false
    if squadid == nil then
        ai.squadMembers[1] = {token = token}
    else
        for _,other in ipairs(dmhub.allTokens) do
            if other.valid and other.properties ~= nil and (not other.properties:IsDead())
                and other.properties:MinionSquad() == squadid then
                if other.properties.minion then
                    ai.squadMembers[#ai.squadMembers+1] = {token = other}
                elseif not ai.squadCaptain then
                    ai.squadCaptain = other
                end
            end
        end
    end

    local controls = {}
    for _,member in ipairs(ai.squadMembers) do
        controls[#controls+1] = {token = member.token, info = ai:BeginTokenControl(member.token)}
    end

    local struck = false
    local ok, err = RunYieldingFunction(function()
        struck = ai:ExecuteSquadStrike(ability)
    end)

    for _,control in ipairs(controls) do
        ai:EndTokenControl(control.token, control.info)
    end
    ai._tmp_expectedPromptTarget = nil

    if not ok then
        TestAIMessage(string.format("squad strike with \"%s\" failed: %s", ability.name, tostring(err)))
    elseif not struck then
        TestAIMessage(string.format("the squad could not find any targets for \"%s\".", ability.name))
    end
end

--used when no registered AI move covers the ability: position with the
--generic strike/burst logic and cast, mirroring the generic fallback moves.
local function TestAIExecuteGeneric(ai, token, ability)
    local ok, err = ai:RunWithTokenControl(token, function()
        if ability.targetType == "all" then
            local loc, score = ai:FindBestMoveToUseBurst(token, ability, function(targetToken)
                if targetToken:IsFriend(token) then
                    return -1
                end
                return 1
            end)
            if loc ~= nil and (score or 0) > 0 then
                ai:MoveToken(token, loc, {maxCost = 10000, ignoreFalling = false})
                ai.Sleep(0.5)
            end
            ai:ExecuteAbility(token, ability)
        elseif ability.targetType == "target" then
            local loc = ai:FindBestMoveToUseStrike(token, ability)
            if loc == nil then
                TestAIMessage(string.format("could not find any position to use \"%s\" from.", ability.name))
                return
            end

            ai:MoveToken(token, loc, {maxCost = 10000, ignoreFalling = false})
            ai.Sleep(0.5)

            local targets = ai:FindValidTargetsOfStrike(token, ability, loc)
            ai:ExecuteAbility(token, ability, targets)
        else
            --self, map, line, cube, emptyspace, etc: cast in place and let
            --any location prompts fall through to the DM to resolve.
            ai:ExecuteAbility(token, ability)
        end
    end)

    if not ok then
        TestAIMessage(string.format("generic execution of \"%s\" failed: %s", ability.name, tostring(err)))
    end
end

Commands.RegisterMacro{
    name = "testai",
    summary = "test the AI with one ability",
    doc = "Usage: /testai <ability name> [tier1|tier2|tier3]\nMakes the Monster AI use the named ability, maneuver, or villain action with the selected token. Works in or out of combat and whether or not the AI is running. Grants any resources needed to execute (malice, actions, maneuvers, the villain action budget and used state, ability charges). Uses the registered AI move for the ability when one exists (even if disabled in the panel); otherwise falls back to a generic strike/burst execution. Minion signature abilities execute as a squad strike. Note: a villain action cast this way is marked used for the encounter by the normal cast pipeline.\n\nAdd tier1, tier2 or tier3 (before or after the ability name) to force every power roll made during the run to that tier -- the same as clicking that row on the power table after the dice land. The dice still roll; the result is overridden.",
    completions = function(args, argIndex)
        local result = {}

        --the tier argument may be given as a second word.
        if argIndex == 2 then
            result[#result+1] = {text = "tier1", summary = "force tier 1"}
            result[#result+1] = {text = "tier2", summary = "force tier 2"}
            result[#result+1] = {text = "tier3", summary = "force tier 3"}
            return result
        end

        if argIndex ~= 1 then return {} end
        local tokens = dmhub.selectedTokens
        if tokens == nil or #tokens == 0 then
            return result
        end
        local token = tokens[1]
        if token.properties == nil then
            return result
        end
        local abilities = nil
        pcall(function() abilities = token.properties:GetActivatedAbilities() end)
        for _,ability in ipairs(abilities or {}) do
            local summary = ability:try_get("villainAction")
            if summary == nil then
                summary = cond(ability.categorization ~= "none", ability.categorization, "ability")
            end
            result[#result+1] = {text = ability.name, summary = summary}
        end
        table.sort(result, function(a, b) return a.text < b.text end)
        return result
    end,
    command = function(str)
        --hosting capability, not chrome: the machine that runs the AI (a
        --player host included) must be able to drive it by hand.
        if not IsDMOrPlayerHost() then
            print("/testai: DM only.")
            return
        end

        local name = trim(str or "")

        --Optional tier1/tier2/tier3 argument, accepted at either end so both
        --`/testai Bury the Point tier3` and `/testai tier3 Bury the Point` work.
        --Parsed BEFORE the quote strip below, so a quoted ability name followed
        --by the tier word still unquotes. Lua patterns have no case-insensitive
        --classes, hence the spelled-out character sets.
        local forcedTier = nil
        local stripped, tierText = string.match(name, "^(.-)%s+[Tt][Ii][Ee][Rr]([123])$")
        if stripped == nil then
            tierText, stripped = string.match(name, "^[Tt][Ii][Ee][Rr]([123])%s+(.-)$")
        end
        if tierText ~= nil then
            forcedTier = tonumber(tierText)
            name = trim(stripped)
        end

        if string.sub(name, 1, 1) == "\"" and string.sub(name, -1) == "\"" and #name >= 2 then
            name = trim(string.sub(name, 2, #name - 1))
        end
        if name == "" then
            TestAIMessage("usage: /testai <ability name> [tier1|tier2|tier3]")
            return
        end

        --the AI plans on the board: a creature selected off it does not count.
        local tokens = {}
        for _, tok in ipairs(dmhub.selectedTokens) do
            if tok.onBoard then
                tokens[#tokens+1] = tok
            end
        end
        if #tokens == 0 then
            TestAIMessage("select a token first.")
            return
        end

        local token = tokens[1]
        if token.properties == nil then
            TestAIMessage("the selected token has no creature properties.")
            return
        end

        local tokenName = token.name
        if tokenName == nil or tokenName == "" then
            tokenName = token.properties:try_get("monster_type", "The selected token")
        end

        local abilities = nil
        pcall(function() abilities = token.properties:GetActivatedAbilities() end)
        abilities = abilities or {}

        local ability = nil
        for _,a in ipairs(abilities) do
            if string.lower(a.name) == string.lower(name) then
                ability = a
                break
            end
        end

        if ability == nil then
            TestAIMessage(string.format("%s has no ability, maneuver, or villain action named \"%s\".", tokenName, name))
            return
        end

        local granted = TestAIGrantResources(token, ability)
        if #granted > 0 then
            TestAIMessage(string.format("granted %s to %s.", table.concat(granted, ", "), tokenName))
        end

        if not ability:CanAfford(token) then
            --diagnose exactly which cost components are still short.
            local cost = ability:GetCost(token)
            local missing = {}
            local resourcesTable = dmhub.GetTable(CharacterResource.tableName)
            for _,detail in ipairs(cost.details or {}) do
                if detail.canAfford == false and detail.cost ~= nil then
                    local rname = detail.cost
                    local rinfo = resourcesTable[detail.cost]
                    if rinfo ~= nil then
                        rname = rinfo.name
                    end
                    missing[#missing+1] = string.format("%s x%s", rname, tostring(detail.quantity or 1))
                end
            end
            if cost.cannotMove then
                missing[#missing+1] = "movement"
            end
            if cost.outOfAmmo then
                missing[#missing+1] = "ammo"
            end
            local missingText = ""
            if #missing > 0 then
                missingText = " Missing: " .. table.concat(missing, ", ") .. "."
            end
            TestAIMessage(string.format("%s still cannot afford \"%s\" even after granting resources; aborting.%s", tokenName, ability.name, missingText))
            return
        end

        local ai = MonsterAI.new{}
        --instance-level flag: this one-shot run is active even when the AI thread is not.
        ai.active = true

        --The run itself. Named rather than inlined into dmhub.Coroutine so the
        --forced-tier flag below can be cleared on every exit path -- the body has
        --several early returns and can also throw.
        local RunTestAI = function()
            local queue = dmhub.initiativeQueue
            if queue ~= nil and queue.hidden then
                queue = nil
            end

            if queue ~= nil then
                ai:SetupCombatants(token, queue)
            else
                TestAISetupOutOfCombat(ai, token)
            end
            ai:SetLogContext(token, {turn = "/testai"})

            ai.log.analysis = ai:Analysis()
            ai.log.updatedAnalysis = dmhub.GenerateGuid()

            ai.paths = ai:CalculateRemainingMovementPaths(token)

            --minion signature abilities execute as a squad strike, like the AI turn loop does.
            if token.properties.minion and MonsterAI.IsMinionSignatureAbility(ability) then
                TestAIMessage(string.format("%s: executing \"%s\" as a squad strike.", tokenName, ability.name))
                TestAIExecuteSquadStrike(ai, token, ability)
                ai:WaitForAbilityIdle()
                return
            end

            local villainSlot = ability:try_get("villainAction")
            local context = nil
            if villainSlot ~= nil then
                local round = nil
                if queue ~= nil then
                    round = queue.round
                end
                round = round or tonumber(string.match(villainSlot, "%d+")) or 1
                context = {
                    initiativeQueue = queue,
                    endedInitiativeId = nil,
                    round = round,
                }

                --clear the used flag and make sure the shared villain action
                --budget is available so the cast pipeline can consume it normally.
                pcall(function()
                    VillainActionState.ClearUsed(token.charid, villainSlot)
                    if CharacterResource.GetVillainActions() <= 0 then
                        CharacterResource.SetVillainActions(1, "/testai grant")
                    end
                end)
            end

            local candidates = {}
            local lowerName = string.lower(ability.name)

            if villainSlot ~= nil then
                for _,action in pairs(ai.villainActions) do
                    if MonsterAI.MoveMatchesMonster(token, action, true) and action.abilities ~= nil
                        and action.abilities[1] ~= nil and string.lower(action.abilities[1]) == lowerName then
                        candidates[#candidates+1] = {move = action, usingAbilities = {ability}, isVillainAction = true}
                    end
                end
            else
                for _,move in pairs(ai.moves) do
                    local usesAbility = false
                    if MonsterAI.MoveMatchesMonster(token, move, true) and move.abilities ~= nil then
                        for i=1,#move.abilities do
                            if string.lower(move.abilities[i]) == lowerName then
                                usesAbility = true
                                break
                            end
                        end
                    end

                    if usesAbility then
                        --like FindAndExecuteMove, every ability the move lists must be
                        --present and affordable -- but grant resources to any that fall short.
                        local usingAbilities = {}
                        for i=1,#move.abilities do
                            local moveAbility = FindAbilityByName(ai.abilities, move.abilities[i])
                            if moveAbility ~= nil and not moveAbility:CanAfford(token) then
                                local comboGranted = TestAIGrantResources(token, moveAbility)
                                if #comboGranted > 0 then
                                    TestAIMessage(string.format("granted %s to %s for \"%s\".", table.concat(comboGranted, ", "), tokenName, moveAbility.name))
                                end
                            end
                            if moveAbility == nil or not moveAbility:CanAfford(token) then
                                usingAbilities = nil
                                break
                            end
                            usingAbilities[#usingAbilities+1] = moveAbility
                        end

                        if usingAbilities ~= nil then
                            candidates[#candidates+1] = {move = move, usingAbilities = usingAbilities}
                        end
                    end
                end
            end

            local best = nil
            for _,candidate in ipairs(candidates) do
                local move = candidate.move
                ai:SetMoveLogContext(token, move)
                ai:LogDecision("MOVE SCORING", {
                    ability = ai.AbilitiesLogName(candidate.usingAbilities),
                    action = ai.AbilityActionsLogName(candidate.usingAbilities),
                    result = "/testai candidate",
                })
                local ok, scoringInfo
                if candidate.isVillainAction then
                    ok, scoringInfo = pcall(move.score, move, ai, token, candidate.usingAbilities[1], context)
                else
                    ok, scoringInfo = pcall(move.score, move, ai, token, candidate.usingAbilities[1], candidate.usingAbilities[2], candidate.usingAbilities[3])
                end

                if not ok then
                    TestAIMessage(string.format("scoring of AI move \"%s\" failed: %s", move.id, tostring(scoringInfo)))
                elseif scoringInfo ~= nil then
                    if type(scoringInfo) == "number" then
                        scoringInfo = {score = scoringInfo}
                    end
                    if type(scoringInfo) == "table" and type(scoringInfo.score) == "number" then
                        candidate.scoringInfo = scoringInfo
                        ai:LogDecision("MOVE CANDIDATE", {
                            ability = ai.AbilitiesLogName(candidate.usingAbilities),
                            action = ai.AbilityActionsLogName(candidate.usingAbilities),
                            score = scoringInfo.score,
                            plan = ai.ScoringPlanLogName(scoringInfo),
                            result = "legal /testai candidate",
                        })
                        if best == nil or scoringInfo.score > best.scoringInfo.score then
                            best = candidate
                        end
                    end
                else
                    ai:LogDecision("MOVE REJECTED", {
                        ability = ai.AbilitiesLogName(candidate.usingAbilities),
                        reason = "score callback returned no legal plan for /testai",
                    })
                end
            end

            if best ~= nil then
                local move = best.move
                TestAIMessage(string.format("%s: executing AI move \"%s\" (score %.2f).", tokenName, move.id, best.scoringInfo.score))
                ai:SetMoveLogContext(token, move)
                ai:LogDecision("MOVE SELECTED", {
                    ability = ai.AbilitiesLogName(best.usingAbilities),
                    action = ai.AbilityActionsLogName(best.usingAbilities),
                    score = best.scoringInfo.score,
                    plan = ai.ScoringPlanLogName(best.scoringInfo),
                    result = "/testai selected this registered move",
                })
                local ok, err = ai:RunWithTokenControl(token, function()
                    if best.isVillainAction then
                        move.execute(move, ai, token, best.scoringInfo, best.usingAbilities[1], context)
                    else
                        move.execute(move, ai, token, best.scoringInfo, best.usingAbilities[1], best.usingAbilities[2], best.usingAbilities[3])
                    end
                end)
                ai:WaitForAbilityIdle()
                if not ok then
                    TestAIMessage(string.format("execution of AI move \"%s\" failed: %s", move.id, tostring(err)))
                    ai:LogDecision("MOVE ERROR", {
                        reason = "execution failed: " .. tostring(err),
                    })
                else
                    ai:LogDecision("MOVE FINISHED", {
                        ability = ai.AbilitiesLogName(best.usingAbilities),
                        result = "/testai execution completed",
                    })
                end
                return
            end

            if #candidates > 0 then
                TestAIMessage(string.format("the AI declined to use \"%s\" right now (no registered move found a valid opportunity).", ability.name))
                return
            end

            TestAIMessage(string.format("%s: no AI move is registered for \"%s\"; using generic execution.", tokenName, ability.name))
            ai:SetMoveLogContext(token, {
                id = "/testai generic: " .. ability.name,
                category = ability:ActionResource() == CharacterResource.maneuverResourceId
                    and "Maneuvers" or "Main Actions",
            })
            ai:LogDecision("MOVE SELECTED", {
                ability = ability.name,
                action = ai.AbilityActionLogName(ability),
                result = "/testai generic execution",
            })
            TestAIExecuteGeneric(ai, token, ability)
            ai:WaitForAbilityIdle()
        end

        dmhub.Coroutine(function()
            --Same as a real AI turn: this drives monsters as the host, so it runs
            --with host permissions (see MonsterAI:PlayTurn).
            ElevateToHostPermissions()

            --test:aiforcetier is read by ActivatedAbilityPowerRollBehavior:Cast
            --as each power roll resolves; it stamps overrideTier onto the roll,
            --which is exactly what clicking that tier row would have done. It
            --applies to every power roll made while set, so keep it set for the
            --run and no longer.
            if forcedTier ~= nil then
                dmhub.SetSettingValue("test:aiforcetier", forcedTier)
                TestAIMessage(string.format("forcing tier %d for every power roll in this run.", forcedTier))
            end

            --RunYieldingFunction drives the body in a nested coroutine and hands
            --back any error rather than letting it escape, so the clear below
            --always runs.
            local ok, err = RunYieldingFunction(RunTestAI)

            if forcedTier ~= nil then
                dmhub.SetSettingValue("test:aiforcetier", 0)
            end

            if not ok then
                TestAIMessage(string.format("run failed: %s", tostring(err)))
            end

            DropHostPermissions()
        end)
    end,
}

--Profiler sections for the planning methods (see the profiler at the top of
--this file). Every method here must never yield. Wrapped last so the wrappers
--see the final definitions; band files call through them by method lookup.
for _,methodName in ipairs{
    "CanStrikeThisTurn",
    "Analysis",
    "SetupCombatants",
    "RefreshCombatants",
    "CalculateMovementPaths",
    "MovementLocOverlapsCreature",
    "ExecuteWithTheoreticalMovementLoc",
    "TargetDistanceFromLoc",
    "FindValidTargetsOfStrike",
    "ChargeProbe",
    "LeapProbe",
    "FindBestMoveToUseStrike",
    "FindBestMoveToUseBurst",
    "FindBestLinePlan",
    "FindSquadMemberStrikeOptions",
    "FindSquadActionToken",
    "FindBestSynthesizedAbilityMove",
    "GetSynthesizedAbilityProfile",
    "GetClaimedAbilityNames",
    "FindAdvancePlan",
    "FindReachableConcealment",
    "LogDecision",
} do
    ProfWrapMethod(MonsterAI, methodName, methodName)
end
