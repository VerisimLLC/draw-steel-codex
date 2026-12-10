local mod = dmhub.GetModLoading()

--Published anthem playback state, for other panels (the Audio panel's anthem
--node + the now-playing duck badge) to poll. This is LOCAL UI state only -- the
--anthem itself plays per-client via asset:Play(), so this just mirrors what this
--client is currently sounding. `tokenid` is the charid whose anthem is playing
--(nil if none); `duckActive` is true while the music duck is held for it.
--rawget avoids the runtime's uninitialized-global read error while still
--preserving the value across a hot-reload so the badge does not flicker.
g_drawSteelAnthemState = rawget(_G, "g_drawSteelAnthemState") or { tokenid = nil, duckActive = false }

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

--Shared by the two initiative-bar "End Combat" menu items (the gear-button
--dropdown and the initiative bubble's close menu). Hides the initiative queue,
--clears malice, and fires endcombat on every token. Networked via
--UploadInitiativeQueue. Re-fetches the live queue itself so it stays correct
--when invoked asynchronously from the confirmation modal below.
local function PerformEndCombat()
	local q = dmhub.initiativeQueue
	if q == nil then
		return
	end

	UploadDayNightInfo()

	local monsterCount = 0
	for initiativeid,_ in pairs(q.entries) do
		local tokens = GameHud.instance:GetTokensForInitiativeId(GameHud.instance.initiativeInterface, initiativeid)
		for _,tok in ipairs(tokens) do
			if not tok.properties:IsHero() then
				monsterCount = monsterCount + 1
			end
		end
	end

	track("malice_at_combat_end", {
		maliceRemaining = CharacterResource.GetMalice(),
		roundCount = q.round,
		monsterCount = monsterCount,
		dailyLimit = 10,
	})

	--Permanent battle log entry + the encounter_complete analytics event, for a
	--combat that ended without the director awarding victory or defeat (the
	--outcome screen's Proceed covers those; see DSVictoryScreen.ProceedEndCombat).
	--Must run before the queue is hidden -- it reads the live round and entries.
	--Director-only, single-fire, and it no-ops for a queue that was never a fight,
	--so respite/downtime queues ending through here record nothing.
	LiveEncounter.CompleteEncounter("ended")

	q.hidden = true
	q.gameMode = "exploration"
	dmhub:UploadInitiativeQueue()

	CharacterResource.SetMalice(0, "End of Combat")

	--summons don't outlive the encounter.
	ActivatedAbilitySummonBehavior.RemoveSummonsAtEndOfCombat()

	Aura.RemoveExpiredMapAnchoredAurasAtEndOfCombat()

	for initiativeid,_ in pairs(q.entries) do
		local tokens = GameHud.instance:GetTokensForInitiativeId(GameHud.instance.initiativeInterface, initiativeid)
		for _,tok in ipairs(tokens) do
			tok.properties:EndCombat()
			tok.properties:DispatchEvent("endcombat", {})
		end
	end

	--map objects have no initiative entry, so the loop above misses them.
	TargetableObject.DispatchToObjects("endcombat")
end

--Flip the networked victory flag so the full-screen victory screen takes over on
--every client. The victory screen handles the actual end-of-combat teardown when
--it is dismissed (see DSVictoryScreen ProceedEndCombat). Falls back to a plain
--end-combat when there is no live encounter to award victory for.
local function ShowVictoryScreen()
	local q = dmhub.initiativeQueue
	if q == nil then
		return
	end

	local liveEncounter = q:try_get("liveEncounter")
	if type(liveEncounter) == "table" then
		liveEncounter.victoryAwarded = true
		dmhub:UploadInitiativeQueue()
	else
		--No encounter to award victory for; just end combat.
		PerformEndCombat()
	end
end

--Prompt the DM before ending combat: present the Victory Screen, end with no
--victory, or cancel. Shared by both initiative-bar "End Combat" menu items and
--the game menu's "End Combat" command (via the g_drawSteelPromptEndCombat
--export below).
local function PromptEndCombat()
	GameHud.instance:ModalMessage{
		title = "End Combat",
		message = "Do you want to present the Victory Screen?",
		options = {
			{
				text = "Show Victory Screen",
				execute = function()
					ShowVictoryScreen()
				end,
			},
			{
				text = "End Combat, No Victory",
				execute = function()
					PerformEndCombat()
				end,
			},
			{
				text = "Cancel",
				execute = function()
				end,
			},
		},
	}
end

--Exported for MCDMCommands.lua's game-menu "End Combat" command, which loads
--before this file and resolves the export at click time.
g_drawSteelPromptEndCombat = PromptEndCombat

--Exported for EncounterPanel.lua's "New Encounter" choice, which ends the
--running combat (no Victory Screen) before starting another encounter.
g_drawSteelEndCombat = PerformEndCombat

local g_triggeredResourceId = "b9bc06dd-80f1-4f33-bc55-25c114e3300c"

--DJ delegation (audio): these game-scoped audio settings are operated by the
--Director OR a granted DJ (full-parity decision 3), so the blunt dmonly class
--is replaced by a visible() predicate routed through the audio module's export.
--Audio.lua loads after this file, so the export is resolved at CALL time via
--rawget; falls back to plain isDM if it is somehow absent.
local function CanControlAudioSetting()
    local bar = rawget(_G, "g_drawSteelAudioBar")
    if bar ~= nil and bar.CanControlAudio ~= nil then
        return bar.CanControlAudio()
    end
    return dmhub.isDM
end

local anthemLimited = setting{
    id = "anthemlimited",
    description = "Limit Anthem Lengths",
    editor = "check",
    default = true,
    ord = 101,
    storage = "game",
    section = "audio",
    visible = CanControlAudioSetting,
}

local anthemDuration = setting{
    id = "anthemlength",
    description = "Anthem Duration",
    editor = "slider",
    min = 1,
    max = 30,
    default = 10,
    ord = 100,
    labelFormat = "%d",

	storage = "game",
	section = "audio",

	monitorVisible = {'anthemlimited'},
	visible = function()
		return CanControlAudioSetting() and dmhub.GetSettingValue('anthemlimited')
	end
}

--Whether a playing anthem ducks (dips) the music mix group. Game-scoped/DM-owned
--like the other anthem settings: the duck is applied locally on every client, so
--a per-user pref would only quiet the DM's own mix while players still heard the
--dip. Game storage makes the toggle authoritative for the whole table. Surfaced
--as a checkbox on the Audio panel's Expanded view (read/written by id there).
local anthemDuckMusic = setting{
    id = "anthemduckmusic",
    description = "Anthem Ducks Music",
    editor = "check",
    default = true,
    ord = 102,
    storage = "game",
    section = "audio",
    visible = CanControlAudioSetting,
}

--Single source for the duck default literals, shared with the Audio Studio "Ducking"
--card (Audio.lua reads this via rawget so its `or <default>` fallbacks never drift from
--the setting registrations below). Published as a global since Audio.lua loads after
--this file but should not have to reach into MCDMInitiativeBar's locals.
local anthemDuckDefaults = { depth = 0.15, fadeIn = 1.0, fadeOut = 2.5 }
g_drawSteelAnthemDuckDefaults = anthemDuckDefaults

--How far the music mix group dips (0..1 target level) while an anthem plays. The DM
--controls this from the Audio Studio "Ducking" card; the anthem hook reads it below.
--Game-scoped/DM-owned like the on/off toggle above so the whole table dips together.
--Panel-only (no Settings editor); default is the ear-tested interim value (see
--anthemDuckDefaults above).
local anthemDuckDepth = setting{
    id = "anthemduckdepth",
    description = "Anthem Duck Depth",
    default = anthemDuckDefaults.depth,
    ord = 103,
    storage = "game",
    visible = CanControlAudioSetting,
}

--How fast the music dips when an anthem starts (fade-in, seconds) and how slowly it
--swells back when the anthem ends (fade-out, seconds). Fed to DuckGroup's fadeDown/fadeUp.
--DM controls both from the Audio Studio "Ducking" card. Asymmetric by default (quick dip,
--slow swell); game-scoped/DM-owned like the toggle + depth above.
local anthemDuckFadeIn = setting{
    id = "anthemduckfadein",
    description = "Anthem Duck Fade In",
    default = anthemDuckDefaults.fadeIn,
    ord = 104,
    storage = "game",
    visible = CanControlAudioSetting,
}

local anthemDuckFadeOut = setting{
    id = "anthemduckfadeout",
    description = "Anthem Duck Fade Out",
    default = anthemDuckDefaults.fadeOut,
    ord = 105,
    storage = "game",
    visible = CanControlAudioSetting,
}

--Per-client anthem volume multipliers, keyed by token charid (0..1, missing = 1).
--Lets each user locally turn down or mute a specific creature's anthem without
--affecting what anyone else hears. Edited from the speaker icon on the center
--initiative card.
local anthemLocalVolumes = setting{
    id = "anthemlocalvolumes",
    description = "Per-token anthem volume multipliers",
    storage = "preference",
    default = {},
}

local GetLocalAnthemVolume = function(charid)
    if charid == nil then
        return 1
    end
    local t = anthemLocalVolumes:Get()
    if type(t) ~= "table" or type(t[charid]) ~= "number" then
        return 1
    end
    return t[charid]
end

local SetLocalAnthemVolume = function(charid, volume)
    if charid == nil then
        return
    end
    --copy-on-write so we never mutate the table the setting system handed out.
    local result = {}
    local t = anthemLocalVolumes:Get()
    if type(t) == "table" then
        for k,v in pairs(t) do
            result[k] = v
        end
    end
    result[charid] = volume
    anthemLocalVolumes:Set(result)
end

local playersControlInitiativeSetting = setting{
	id = "permission:playersinitiative",
	description = "Players can control initiative",
	editor = "check",
	default = false,

	storage = "game",
	section = "game",
	classes = {"dmonly"},
}

local CanControlInitiative = function()
	return dmhub.isDM or (playersControlInitiativeSetting:Get() and not InitiativeQueue.LocalUserIsWatching())
end

--True in Encounter of the Week games. pcall-guarded: the EotW codemod may not be
--loaded in this game.
--- @return boolean
local function IsEotwGame()
	local eotw = false
	pcall(function() eotw = EncounterOfTheWeekGame.IsEotwGame() end)
	return eotw
end

--Manual overrides of the initiative bar: moving cards between sides, switching
--the acting side, picking who goes first, skipping rounds, ending combat, removing
--cards or marking them moved. EotW turns players-run-initiative on so they can
--claim turns, but the game runs everything else, so none of this is offered there.
--- @return boolean
local function CanRearrangeInitiative()
	return CanControlInitiative() and not IsEotwGame()
end

--Revert Turn. While the queue is between turns, a client showing the Director UI keeps a
--snapshot of the board (backup.CreateCombatCheckpoint); the Revert Turn buttons restore it
--to undo everything the current turn did. One snapshot, held in memory on that client.
--- @class TurnCheckpointRecord
--- @field checkpoint CombatCheckpoint
--- @field turn number q.turn when taken; SelectTurn moves it on by one as the turn starts.
--- @field round number
--- @field guid string The combat (initiative queue) the snapshot belongs to.
--- @field seq number dmhub.checkpointContentSeq when taken.
--- @field t number dmhub.serverTimeMilliseconds when taken: History marks what came after it Reverted.
TurnCheckpoint = {
	--- @type TurnCheckpointRecord|nil
	current = nil,

	--dmhub.checkpointContentSeq as last seen, and dmhub.Time() when it last changed.
	seenSeq = -1,
	seenTime = 0,
}

--How long game data must have been unchanged (with no cast running on this client)
--before a between-turn re-snapshot, so a half-applied end-of-turn effect is not captured.
local g_turnCheckpointQuietSeconds = 0.5

--- @param q InitiativeQueue
function TurnCheckpoint.Capture(q)
	TurnCheckpoint.current = {
		checkpoint = backup.CreateCombatCheckpoint(),
		turn = q.turn,
		round = q.round,
		guid = q.guid,
		seq = dmhub.checkpointContentSeq,
		t = dmhub.serverTimeMilliseconds,
	}
end

--Polled while the queue is between turns. Snapshots on entering the gap, then again
--whenever game data changes and settles -- end-of-turn saves, start-of-round effects
--(42V3R7VV: Surprised came back), reactions resolved on other clients -- so the snapshot
--is the board as it stood when the next turn was picked.
--- @param q InitiativeQueue
function TurnCheckpoint.TrackBetweenTurns(q)
	local now = dmhub.Time()
	local seq = dmhub.checkpointContentSeq
	if seq ~= TurnCheckpoint.seenSeq then
		TurnCheckpoint.seenSeq = seq
		TurnCheckpoint.seenTime = now
	end

	local cur = TurnCheckpoint.current
	if cur == nil or cur.turn ~= q.turn or cur.round ~= q.round or cur.guid ~= q.guid then
		TurnCheckpoint.Capture(q)
	elseif cur.seq ~= seq
		and now - TurnCheckpoint.seenTime >= g_turnCheckpointQuietSeconds
		and not ActivatedAbility.IsCasting() then
		TurnCheckpoint.Capture(q)
	end
end

--Called by InitiativeQueue:SelectTurn just before this client starts a turn, so a turn
--picked faster than the polling above (the Monster AI, a quick click) still reverts to
--the board as it was at that moment.
--- @param q InitiativeQueue
function TurnCheckpoint.BeforeSelectTurn(q)
	if q.hidden or not q:ChoosingTurn() or not GameHud.DirectorUIVisible() then
		return
	end

	local cur = TurnCheckpoint.current
	if cur ~= nil and cur.turn == q.turn and cur.round == q.round and cur.guid == q.guid
		and cur.seq == dmhub.checkpointContentSeq then
		return
	end

	TurnCheckpoint.Capture(q)
end

--The snapshot to revert the current turn to, or nil. It only belongs to the turn that
--began right after it was taken: same combat, same round, and q.turn exactly one past.
--A turn that started while this client never saw the gap gets nil, rather than a revert
--that would silently undo the previous turn too.
--- @param q InitiativeQueue|nil
--- @return CombatCheckpoint|nil
function TurnCheckpoint.ForCurrentTurn(q)
	local cur = TurnCheckpoint.current
	if cur == nil or q == nil or q.hidden or q:ChoosingTurn() then
		return nil
	end
	if cur.guid ~= q.guid or cur.round ~= q.round or q.turn ~= cur.turn + 1 then
		return nil
	end
	return cur.checkpoint
end

--False in Encounter of the Week games, which offer no Revert Turn: players undo with
--Turn Rewind (Ctrl+Z) instead. The snapshot is still kept, as Turn Rewind reuses it.
--pcall-guarded: the EotW codemod may not be loaded in this game.
--- @return boolean
function TurnCheckpoint.RevertAllowed()
	return not IsEotwGame()
end

--Restores checkpoint, telling the user when it could not be done.
--- @param checkpoint CombatCheckpoint
function TurnCheckpoint.Revert(checkpoint)
	--the turn being undone, read before the restore puts the queue back between turns.
	local queue = dmhub.initiativeQueue
	local turn = nil
	if queue ~= nil and not queue.hidden then
		turn = {encounter = queue.guid, round = queue.round, turn = queue.turnNumber}
	end
	local err = checkpoint:Restore()
	if err ~= nil then
		gui.ModalMessage{
			title = "Could Not Revert Turn",
			message = err,
		}
		return
	end
	audio.DispatchSoundEvent("Notify.Director_Undo")
	--a record of play (History) marks what the turn did Reverted, on this client only.
	local cur = TurnCheckpoint.current
	if cur ~= nil and cur.checkpoint == checkpoint then
		GameSystem.NotifyPlayObservers("turnreverted", {since = cur.t, turn = turn})
	end
end

--Turn Rewind (prototype), on by default; the hidden dev:rewind preference turns it off (/toggle dev:rewind).
--While this client plays the current turn it keeps a history of combat checkpoints --
--before the turn, then before and after each ability and each move -- and the Turn
--History dialog (/rewind) rolls the board back or forward to any of them. No checkpoint
--is taken while an ability is resolving: a cast's coroutine cannot be restored.
local g_rewindSetting = setting{
	id = "dev:rewind",
	description = "Turn Rewind prototype: checkpoint your turn and roll it back with /rewind.",
	default = true,
	storage = "preference",
}

--Something that happened during the turn. The Turn History dialog lists these as plain
--text between the checkpoint buttons; rolls show in red, since rewinding past one and
--rolling again is a re-roll.
--- @class TurnRewindAction
--- @field text string
--- @field roll boolean|nil

--- @class TurnRewindEntry
--- @field label string What had just happened (or was about to), e.g. "After Move"; the button's tooltip.
--- @field checkpoint CombatCheckpoint
--- @field seq number dmhub.checkpointContentSeq while the board matched this entry.
--- @field t number dmhub.serverTimeMilliseconds when the checkpoint was taken.
--- @field actions TurnRewindAction[] What happened between the previous entry and this one.
--- @field replay TurnRewindReplay|nil Set on a roll point: going here restores the board from before the ability and replays it up to this roll.

--A roll point: an ability's power roll whose dice had landed. A cast's coroutine cannot be
--restored, so going back to one restores the board from before the ability and casts it
--again with the same targets and choices; its power rolls up to this one land on the same
--dice, with the same edges, banes and modifiers picked before rolling.
--- @class TurnRewindReplay
--- @field record TurnRewindCastRecord
--- @field index integer Which of the cast's power rolls this is (1 = its first).

--Everything needed to cast an ability again as it was cast.
--- @class TurnRewindCastRecord
--- @field turnKey string The turn the cast happened in.
--- @field ability ActivatedAbility
--- @field casterId string
--- @field targets table[] The targets as Cast received them, each with tokenid added.
--- @field options table A copy of Cast's options, taken before Cast changed them.
--- @field clearCaster boolean True if options.symbols.caster was the caster's own creature, to be looked up again.
--- @field entry TurnRewindEntry The entry for the board just before the cast.
--- @field rolls TurnRewindRoll[] The cast's power rolls, in the order they were thrown.

--- @class TurnRewindRoll
--- @field dice {numFaces: integer, result: integer}[] Every die, in order, dropped ones included.
--- @field rows table<string, {boonsOverride: number|nil, mods: {name: string|nil, override: boolean|nil}[]}> Each target row's pre-roll choices, by target charid.

--One cast being followed: the record it fills (or replays from) and how many of its power
--rolls have been thrown so far. Lives on the cast's options and on its symbols.cast, both
--as _tmp_rewindRun (DeepCopy shares _tmp_ tables rather than copying them), so abilities
--it invokes, which share the cast, find it too.
--- @class TurnRewindRun
--- @field record TurnRewindCastRecord
--- @field replayUpTo integer Power rolls up to this one land on the recorded dice; 0 when not a replay.
--- @field count integer

TurnRewind = {
	--initiative guid:round:turn of the turn the history belongs to.
	--- @type string|nil
	turnKey = nil,
	--- @type TurnRewindEntry[]
	entries = {},
	--The entry the board currently matches. Entries after it were rewound past and can be
	--rolled forward to, until the player does something new.
	position = 0,
	--Actions since the current entry, waiting for the next entry to take them.
	--- @type TurnRewindAction[]
	pendingActions = {},
	--Label of the checkpoint to take once the current action settles, e.g. "After Move".
	--- @type string|nil
	pendingAfter = nil,
	--True from a restore until the board settles, so the restored state's seq is learned.
	restoring = false,
	--dmhub.checkpointContentSeq and dmhub.Time() when the restore was sent. The restore
	--reaches this client as a game update, later than the call when it travels over the
	--network, and the board only matches the entry once it has arrived.
	restoreFromSeq = -1,
	restoreTime = 0,
	--True when this client's last restore rolled the board forward (a redo), so the
	--restoreFromBackup handler shows "FORWARD" instead of "REWIND". Cleared once shown.
	restoreForward = false,
	--Set when a restore cancelled abilities that were still resolving. A cancelled cast
	--keeps running until its next step and writes as it unwinds (refunds, costs, the end
	--of a half-applied effect), all after the restore. Once those casts are gone, the
	--checkpoint is restored a second time to undo whatever they wrote.
	--- @type {index: integer}|nil
	cancelPass = nil,
	--True when this client started the turn (InitiativeQueue:SelectTurn ran here).
	selectedHere = false,
	--charid of the token whose move is waiting for its "after" checkpoint. A move's new
	--location is only committed once the token has walked its path, so the board is not
	--settled while it is still moving.
	--- @type string|nil
	movingTokenId = nil,
	--The Turn History dialog while it is open.
	--- @type Panel|nil
	dialog = nil,
	--The Turn History dialog's list while it is open, so Ctrl+Z/Ctrl+Y can refresh it.
	--- @type Panel|nil
	dialogList = nil,
	--The initiative bar's Ctrl+Z / Ctrl+Y listener (see CreateUndoListener).
	--- @type Panel|nil
	undoListener = nil,
	--True while HandleUndoKey is sending a key on to the ordinary undo.
	passingKeyOn = false,
	--A roll point gone to, waiting for its restore to land before its ability is cast again.
	--- @type TurnRewindReplay|nil
	pendingReplay = nil,
	--The run of the replay started last, while it may still be at its roll point.
	--- @type TurnRewindRun|nil
	replayRun = nil,
	--dmhub.Time() when a power roll this file already noted was thrown; the DiceRoll event
	--that follows it straight away is not noted again.
	--- @type number|nil
	skipRollNoteAt = nil,
	--True if the last poll found this client playing the current turn, so the next
	--poll can tell when that turn ends.
	wasTracking = false,
	seenSeq = -1,
	seenTime = 0,
}

--How long game data must be unchanged, with nothing resolving here, before an action
--counts as finished and its "after" checkpoint is taken.
local g_rewindQuietSeconds = 0.75

--How long the cancel pass waits for cancelled casts to unwind before restoring again
--anyway. Every client withdraws its cancelled casts' roll requests and force-closes any
--still stuck after 8s (the restoreFromBackup handler in ActivatedAbility.lua), so this
--leaves time for those closes, and the writes their FinishCast makes, to arrive.
local g_rewindCancelPassTimeout = 10

--Roll guids already counted this turn (see the DiceRoll handler).
local g_rewindRollsSeen = {}

--- @param q InitiativeQueue
--- @param turn number|nil defaults to q.turn
--- @return string
local function RewindTurnKey(q, turn)
	return string.format("%s:%s:%s", tostring(q.guid), tostring(q.round), tostring(turn or q.turn))
end

--Shown, and returned by GoTo, while the Monster AI is playing a turn on this client.
local g_rewindAIBusyMessage = "Must wait for monster AI to finish"

--The Monster AI module, or nil if it is not loaded. It loads after this file, hence
--rawget at call time.
local function MonsterAIModule()
	return rawget(_G, "MonsterAI")
end

--A function on the Monster AI module, or nil if the module or the function is missing.
--Monster AI ships as its own codemod and can lag behind this one (76C77DP6); MonsterAI
--is a game type, so reading a field it lacks raises instead of returning nil.
--- @param name string
--- @return function|nil
local function MonsterAIFunction(name)
	local ai = MonsterAIModule()
	if ai == nil then
		return nil
	end
	local fn = rawget(ai, name)
	if type(fn) ~= "function" then
		return nil
	end
	return fn
end

--True if the Monster AI, on any client, plays initiativeid's turns (it plays every turn
--that is not the players'). The AI runs on the hosting machine and publishes that it is
--running, so every client knows (MonsterAI.IsAIRunningAnywhere).
--- @param q InitiativeQueue
--- @param initiativeid any
--- @return boolean
local function AIPlaysInitiative(q, initiativeid)
	local running = MonsterAIFunction("IsAIRunningAnywhere")
	return type(initiativeid) == "string" and running ~= nil and running() == true and q:IsEntryPlayer(initiativeid) == false
end

--True while the Monster AI, on any client, is playing a monster's turn or is in the
--middle of something (a monster's triggered ability during another turn). Rewinding
--then would pull the board out from under it, so Turn History refuses until it is done.
--- @param q InitiativeQueue|nil
--- @return boolean
function TurnRewind.MonsterAIBusy(q)
	local busy = MonsterAIFunction("IsAIBusyAnywhere")
	return q ~= nil and not q.hidden and busy ~= nil and busy() == true
end

--True if this client plays initiativeid's turn. The Director can control every token,
--but a hero a player owns is that player's to play: the Director only keeps a history
--for it when the Director started the turn (playing for a player who is not there).
--A turn the Monster AI plays gets no history: it cannot be rewound.
--- @param initiativeid any
--- @param selectedHere boolean|nil
--- @return boolean
local function ClientPlaysInitiative(initiativeid, selectedHere)
	if type(initiativeid) ~= "string" or not GameHud.instance then
		return false
	end
	local q = dmhub.initiativeQueue
	if q ~= nil and AIPlaysInitiative(q, initiativeid) then
		return false
	end
	for _,tok in ipairs(GameHud.instance:GetTokensForInitiativeId(GameHud.instance.initiativeInterface, initiativeid)) do
		if TokenControlledByUser(tok) and (selectedHere or not dmhub.isDM or not tok.playerControlled) then
			return true
		end
	end
	return false
end

--True while the current turn is one this client plays.
--- @param q InitiativeQueue|nil
--- @return boolean
local function RewindTracking(q)
	if not g_rewindSetting:Get() or q == nil or q.hidden or q:ChoosingTurn() then
		return false
	end
	local selectedHere = TurnRewind.selectedHere and TurnRewind.turnKey == RewindTurnKey(q)
	return ClientPlaysInitiative(q.currentTurn, selectedHere)
end

local function NothingResolving()
	return ActivatedAbility.CountActiveCasts() == 0 and not ActivatedAbility.IsCasting()
end

--True while the queue is between turns and the turn this history covers is still the
--last one: it has ended (or was rewound to before it started) and no other turn has
--started since. The player can still go back into it then; once another turn starts,
--they cannot.
--- @param q InitiativeQueue
--- @return boolean
local function RewindTurnIsLatest(q)
	local key = TurnRewind.turnKey
	if key == nil or not q:ChoosingTurn() then
		return false
	end
	--Ended (SelectTurn moved q.turn on; ending it does not), or rewound to before it began.
	if key == RewindTurnKey(q) or key == RewindTurnKey(q, q.turn + 1) then
		return true
	end
	--It was the last turn of its round: the round has advanced and nothing has started in
	--the new one yet (the next SelectTurn makes q.turn 2).
	local prevRound = type(q.round) == "number" and q.round - 1 or nil
	return prevRound ~= nil and q.turn == 1 and string.starts_with(key, string.format("%s:%s:", tostring(q.guid), tostring(prevRound)))
end

--- @param turnKey string|nil
function TurnRewind.Reset(turnKey)
	TurnRewind.turnKey = turnKey
	TurnRewind.entries = {}
	TurnRewind.position = 0
	TurnRewind.pendingActions = {}
	TurnRewind.pendingAfter = nil
	TurnRewind.restoring = false
	TurnRewind.cancelPass = nil
	TurnRewind.selectedHere = false
	TurnRewind.movingTokenId = nil
	TurnRewind.pendingReplay = nil
	TurnRewind.replayRun = nil
	g_rewindRollsSeen = {}
end

--Starts a fresh history when the current turn is not the one the history is for.
--- @param q InitiativeQueue
local function RewindEnsureTurn(q)
	local key = RewindTurnKey(q)
	if key ~= TurnRewind.turnKey then
		TurnRewind.Reset(key)
	end
end

--Drops the entries after the current position: once the player does something new,
--the turn they had rewound away from can no longer be rolled forward to.
local function RewindTruncateForward()
	for i = #TurnRewind.entries, TurnRewind.position + 1, -1 do
		TurnRewind.entries[i] = nil
	end
end

--Records the board as it is now, unless it has not changed since the current entry
--(which then already describes it).
--- @param label string
--- @param checkpoint CombatCheckpoint|nil a snapshot already taken of exactly this state
--- @param takenAt number|nil when that snapshot was taken (dmhub.serverTimeMilliseconds)
local function RewindAddEntry(label, checkpoint, takenAt)
	RewindTruncateForward()
	local seq = dmhub.checkpointContentSeq
	local cur = TurnRewind.entries[TurnRewind.position]
	if cur ~= nil and cur.seq == seq then
		return
	end
	local point = {
		label = label,
		checkpoint = checkpoint or backup.CreateCombatCheckpoint(),
		seq = seq,
		t = (checkpoint ~= nil and takenAt) or dmhub.serverTimeMilliseconds,
		actions = TurnRewind.pendingActions,
	}
	TurnRewind.entries[#TurnRewind.entries+1] = point
	GameSystem.NotifyPlayObservers("rewindpoint", point)
	TurnRewind.pendingActions = {}
	TurnRewind.position = #TurnRewind.entries
end

--Notes something that happened, for the dialog. It goes before the next checkpoint.
--- @param text string
--- @param roll boolean|nil
local function RewindNoteAction(text, roll)
	local actions = TurnRewind.pendingActions
	actions[#actions+1] = {text = text, roll = roll}
end

--Checkpoint at the start of an action. If the previous action's "after" checkpoint is
--still waiting for the board to settle, this state is that one, so it takes that label.
--- @param beforeLabel string
--- @param afterLabel string
--- @param actionText string the action as the dialog lists it, e.g. "Shadow moved"
local function RewindBeginAction(beforeLabel, afterLabel, actionText)
	RewindAddEntry(TurnRewind.pendingAfter or beforeLabel)
	RewindNoteAction(actionText)
	TurnRewind.pendingAfter = afterLabel
	--The action's own changes have not arrived yet: measure the quiet period from now,
	--or the next poll would take the "after" checkpoint before anything happened.
	TurnRewind.seenTime = dmhub.Time()
end

--Called by InitiativeQueue:SelectTurn just before this client starts a turn.
--- @param q InitiativeQueue
--- @param initiativeid string
function TurnRewind.BeforeSelectTurn(q, initiativeid)
	if not g_rewindSetting:Get() or q.hidden or not q:ChoosingTurn() or not ClientPlaysInitiative(initiativeid, true) then
		return
	end

	--SelectTurn moves q.turn on by one; key the history by the turn about to start.
	local key = RewindTurnKey(q, q.turn + 1)
	if key ~= TurnRewind.turnKey then
		TurnRewind.Reset(key)
	end
	TurnRewind.selectedHere = true

	--Revert Turn has usually just snapshotted this exact state; reuse it.
	local reuse = nil
	local reuseTime = nil
	local tc = TurnCheckpoint.current
	if tc ~= nil and tc.seq == dmhub.checkpointContentSeq and tc.guid == q.guid and tc.round == q.round and tc.turn == q.turn then
		reuse = tc.checkpoint
		reuseTime = tc.t
	end

	RewindAddEntry("Before the turn started", reuse, reuseTime)
	RewindNoteAction("Turn started")
	TurnRewind.pendingAfter = "Start of turn"
	TurnRewind.seenTime = dmhub.Time()
end

--Checkpoint before an ability this client's turn token uses. Nested casts (invoked
--abilities, triggers firing mid-cast) are skipped: something is already resolving.
ActivatedAbility.RegisterCastStartHandler(function(ability, casterToken, options, targets)
	local q = dmhub.initiativeQueue
	if q == nil or not RewindTracking(q) or not NothingResolving() then
		return
	end
	if casterToken == nil or not TokenControlledByUser(casterToken) then
		return
	end
	RewindEnsureTurn(q)
	if not ability:CountsAsRegularAbilityCast() then
		--Triggered and hidden casts (start-of-turn triggers, fall damage after a move)
		--are not actions of their own: just make sure a checkpoint follows them.
		RewindNoteAction(ability.name)
		TurnRewind.pendingAfter = TurnRewind.pendingAfter or ("After " .. ability.name)
		TurnRewind.seenTime = dmhub.Time()
		return
	end
	if options ~= nil and options._tmp_rewindRun ~= nil then
		--A roll point being replayed: the board is the roll point's own "before" board and
		--the ability is already listed above it, so only wait for its "after" checkpoint.
		RewindTruncateForward()
		TurnRewind.pendingAfter = "After " .. ability.name
		TurnRewind.seenTime = dmhub.Time()
	else
		RewindBeginAction("Before " .. ability.name, "After " .. ability.name,
			string.format("%s used %s", creature.GetTokenDescription(casterToken), ability.name))
	end

	--Record the cast so its power rolls can be gone back to (roll points). A replay
	--already carries the record it replays.
	if options ~= nil and options._tmp_rewindRun == nil then
		local entry = TurnRewind.entries[TurnRewind.position]
		if entry ~= nil then
			---@type TurnRewindRun
			options._tmp_rewindRun = {
				record = TurnRewind.RecordCast(ability, casterToken, targets, options, entry),
				replayUpTo = 0,
				count = 0,
			}
		end
	end
end)

--A copy of Cast's options to cast again from. Cast and its behaviors write into options,
--its symbols and symbols.cast as the ability resolves, so those are copied; everything
--else is shared.
--- @param options table
--- @return table
local function RewindCopyCastOptions(options)
	local copy = table.shallow_copy(options)
	copy._tmp_rewindRun = nil
	if type(options.symbols) == "table" then
		local symbols = table.shallow_copy_with_meta(options.symbols)
		local cast = rawget(options.symbols, "cast")
		if type(cast) == "table" then
			symbols.cast = table.shallow_copy_with_meta(cast)
			symbols.cast._tmp_rewindRun = nil
		end
		copy.symbols = symbols
	end
	if type(options.OnFinishCastHandlers) == "table" then
		copy.OnFinishCastHandlers = table.shallow_copy(options.OnFinishCastHandlers)
	end
	if type(options.costOverride) == "table" then
		copy.costOverride = DeepCopy(options.costOverride)
	end
	return copy
end

--- Records an ability as it starts, so it can be cast again from a roll point.
--- @param ability ActivatedAbility
--- @param casterToken CharacterToken
--- @param castTargets AbilityTarget[]|nil
--- @param options table Cast's options, before Cast has changed them.
--- @param entry TurnRewindEntry The entry for the board as it is now, before the cast.
--- @return TurnRewindCastRecord
function TurnRewind.RecordCast(ability, casterToken, castTargets, options, entry)
	--Cast may add to its list, and behaviors may change the entries: keep copies, with the
	--token's id so the token can be looked up again after the board is restored.
	local targets = {}
	for _,target in ipairs(castTargets or {}) do
		local copy = table.shallow_copy(target)
		if target.token ~= nil and target.token.valid then
			copy.tokenid = target.token.charid
		end
		targets[#targets+1] = copy
	end
	local symbols = options.symbols
	---@type TurnRewindCastRecord
	local record = {
		turnKey = TurnRewind.turnKey or "",
		ability = ability,
		casterId = casterToken.charid,
		targets = targets,
		options = RewindCopyCastOptions(options),
		clearCaster = type(symbols) == "table" and rawequal(rawget(symbols, "caster"), casterToken.properties),
		entry = entry,
		rolls = {},
	}
	return record
end

--The run following the cast these options belong to, or nil. An invoked ability has
--options of its own but shares its invoker's symbols.cast, which carries the run.
--- @param options table|nil
--- @return TurnRewindRun|nil
local function RewindRunFor(options)
	if type(options) ~= "table" then
		return nil
	end
	local run = rawget(options, "_tmp_rewindRun")
	if run == nil and type(options.symbols) == "table" then
		local cast = rawget(options.symbols, "cast")
		if type(cast) == "table" then
			run = rawget(cast, "_tmp_rewindRun")
		end
	end
	if run == nil or run.record.turnKey ~= TurnRewind.turnKey then
		return nil
	end
	return run
end

--Cast creates symbols.cast after the start handlers run; put the run on it as soon as it
--exists, so abilities the cast invokes find it.
GameSystem.RegisterPlayObserver("turnrewind", {
	began = function(ability, casterToken, targets, options)
		local run = type(options) == "table" and rawget(options, "_tmp_rewindRun") or nil
		local cast = run ~= nil and type(options.symbols) == "table" and rawget(options.symbols, "cast") or nil
		if type(cast) == "table" and rawget(cast, "_tmp_rewindRun") == nil then
			cast._tmp_rewindRun = run
		end
	end,
})

--- @class TurnRewindRollStart
--- @field run TurnRewindRun
--- @field index integer
--- @field dice {numFaces: integer, result: integer}[]|nil The dice to land on when replaying.

--- Called by a power roll as its roll dialog is about to open. Counts the roll, and when
--- the cast is replaying to a roll point, puts back the edges, banes and modifiers picked
--- on each target row before the roll and returns the dice it must land on.
--- @param options table The cast's options.
--- @param rows table[] The roll's target rows (multitargets).
--- @return TurnRewindRollStart|nil
function TurnRewind.PowerRollStarting(options, rows)
	local run = RewindRunFor(options)
	if run == nil then
		return nil
	end
	run.count = run.count + 1
	local index = run.count
	local record = run.record
	local roll = index <= run.replayUpTo and record.rolls[index] or nil
	if roll == nil then
		--A new roll: the rolls the record had after it belonged to what was rewound away.
		for i = #record.rolls, index, -1 do
			record.rolls[i] = nil
		end
		return {run = run, index = index}
	end

	for _,row in ipairs(rows or {}) do
		local saved = row.token ~= nil and roll.rows[row.token.charid] or nil
		if saved ~= nil then
			row.boonsOverride = saved.boonsOverride
			for j,mod in ipairs(saved.mods) do
				local entry = row.modifiers ~= nil and row.modifiers[j] or nil
				if entry ~= nil and entry.modifier ~= nil and entry.modifier.name == mod.name then
					entry.override = mod.override
				end
			end
		end
	end
	return {run = run, index = index, dice = DeepCopy(roll.dice)}
end

--- Called by a power roll when its dice are thrown (the first time; not for re-rolls).
--- A new roll is saved on the cast's record with the choices made before it, and becomes
--- a roll point in the history.
--- @param start TurnRewindRollStart What PowerRollStarting returned.
--- @param ability ActivatedAbility
--- @param rollInfo table The thrown roll (ChatMessageDiceRollInfoLua).
--- @param rows table[] The roll's target rows (multitargets).
--- @param description string The roll's description, as the dialog lists dice rolls.
function TurnRewind.PowerRollThrown(start, ability, rollInfo, rows, description)
	--The DiceRoll event for this roll follows at once: it is noted here, or (a replay's
	--recorded dice) not at all, since it rolls nothing new.
	TurnRewind.skipRollNoteAt = dmhub.Time()

	if start.dice ~= nil then
		return
	end
	local record = start.run.record
	if record.turnKey ~= TurnRewind.turnKey then
		return
	end

	---@type TurnRewindRoll
	local roll = {dice = {}, rows = {}}
	for _,die in ipairs(rollInfo.rolls or {}) do
		if die.numFaces ~= nil and die.result ~= nil then
			roll.dice[#roll.dice+1] = {numFaces = die.numFaces, result = die.result}
		end
	end
	for _,row in ipairs(rows or {}) do
		if row.token ~= nil and row.token.valid then
			local mods = {}
			for j,entry in ipairs(row.modifiers or {}) do
				mods[j] = {name = entry.modifier ~= nil and entry.modifier.name or nil, override = entry.override}
			end
			roll.rows[row.token.charid] = {boonsOverride = row.boonsOverride, mods = mods}
		end
	end
	record.rolls[start.index] = roll

	RewindNoteAction("Dice roll: " .. description, true)
	RewindTruncateForward()
	local total = nil
	pcall(function() total = rollInfo.total end)
	---@type TurnRewindEntry
	local point = {
		label = cond(type(total) == "number", string.format("%s rolled %s", ability.name, tostring(total)), string.format("%s rolled", ability.name)),
		--The board from before the ability: the cast is replayed from there.
		checkpoint = record.entry.checkpoint,
		seq = dmhub.checkpointContentSeq,
		t = record.entry.t,
		actions = TurnRewind.pendingActions,
		replay = {record = record, index = start.index},
	}
	TurnRewind.entries[#TurnRewind.entries+1] = point
	TurnRewind.pendingActions = {}
	TurnRewind.position = #TurnRewind.entries
end

--- Called by a power roll when its result is accepted. The history lists it after the
--- roll point, so it is clear what came after the roll.
--- @param start TurnRewindRollStart What PowerRollStarting returned.
function TurnRewind.PowerRollAccepted(start)
	if start.run.record.turnKey ~= TurnRewind.turnKey then
		return
	end
	RewindNoteAction("Accepted roll")
end

--The entry whose board a restore to entry puts back: a roll point's board is the one from
--before its ability. History marks what came after that entry Reverted.
--- @param entry TurnRewindEntry
--- @return TurnRewindEntry
local function RewindBoardEntry(entry)
	if entry.replay ~= nil then
		return entry.replay.record.entry
	end
	return entry
end

--Casts a roll point's ability again, once its board is back: same caster, targets and
--options, its power rolls up to the roll point landing on the recorded dice.
--- @param replay TurnRewindReplay
function TurnRewind.StartReplay(replay)
	local record = replay.record
	local caster = dmhub.GetTokenById(record.casterId)
	if caster == nil or not caster.valid then
		print("TurnRewind:: cannot replay " .. record.ability.name .. ": the caster is gone")
		return
	end

	local targets = {}
	for _,saved in ipairs(record.targets) do
		local target = table.shallow_copy(saved)
		target.tokenid = nil
		if saved.tokenid ~= nil then
			target.token = dmhub.GetTokenById(saved.tokenid)
		end
		if saved.tokenid == nil or (target.token ~= nil and target.token.valid) then
			targets[#targets+1] = target
		end
	end

	local options = RewindCopyCastOptions(record.options)
	if record.clearCaster and type(options.symbols) == "table" then
		--Cast fills it in with the caster's creature as it is now.
		options.symbols.caster = nil
	end
	---@type TurnRewindRun
	local run = {record = record, replayUpTo = replay.index, count = 0}
	options._tmp_rewindRun = run
	TurnRewind.replayRun = run

	--Not from inside the poll's coroutine: Cast would run the ability inline in it and
	--hold the poll up until the ability finished.
	dmhub.Schedule(0.01, function()
		if mod.unloaded then
			return
		end
		print(string.format("TurnRewind:: replaying %s to its roll %d", record.ability.name, replay.index))
		record.ability:Cast(caster, targets, options)
	end)
end

--Checkpoint before a move of a token this client controls. creature:OnMove runs on the
--moving client before the new location is committed.
local g_rewindBaseOnMove = creature.OnMove
function creature:OnMove(path)
	--no checkpoint for the empty moves the engine reports for every token when heights change
	if creature.IsPhantomMove(path) then
		return g_rewindBaseOnMove(self, path)
	end
	local ok, err = pcall(function()
		local q = dmhub.initiativeQueue
		if q == nil or not RewindTracking(q) or not NothingResolving() then
			return
		end
		local token = dmhub.LookupToken(self)
		if token == nil or not TokenControlledByUser(token) then
			return
		end
		RewindEnsureTurn(q)
		local name = creature.GetTokenDescription(token)
		RewindBeginAction(string.format("Before %s moved", name), string.format("After %s moved", name), string.format("%s moved", name))
		TurnRewind.movingTokenId = token.charid
	end)
	if not ok then
		print("TurnRewind:: move checkpoint failed:", err)
	end
	return g_rewindBaseOnMove(self, path)
end

--Every roll seen while a history is kept is noted for the dialog, which shows it in red.
--Accepting a result raises DiceRoll again with no dice in it, so only events carrying
--dice count, once per roll guid.
dmhub.RegisterEventHandler("DiceRoll", function(info)
	if TurnRewind.turnKey == nil or not g_rewindSetting:Get() then
		return
	end
	local rolls = info.rolls
	local first = rolls ~= nil and rolls[1] or nil
	if first == nil or first.guid == nil or g_rewindRollsSeen[first.guid] then
		return
	end
	g_rewindRollsSeen[first.guid] = true
	--A power roll that PowerRollThrown just noted (or that replays recorded dice).
	local skipAt = TurnRewind.skipRollNoteAt
	TurnRewind.skipRollNoteAt = nil
	if skipAt ~= nil and dmhub.Time() - skipAt < 1 then
		return
	end
	local description = info.description
	if type(description) == "string" and description ~= "" then
		RewindNoteAction("Dice roll: " .. description, true)
	else
		RewindNoteAction("Dice roll", true)
	end
end)

--Polled every 0.1s: starts the history when a turn of ours begins, and takes the
--"after" checkpoint once the current action has settled.
function TurnRewind.Poll()
	local now = dmhub.Time()
	local seq = dmhub.checkpointContentSeq
	if seq ~= TurnRewind.seenSeq then
		TurnRewind.seenSeq = seq
		TurnRewind.seenTime = now
	end

	local q = dmhub.initiativeQueue
	if q == nil or q.hidden then
		if TurnRewind.turnKey ~= nil then
			TurnRewind.Reset(nil)
		end
		return
	end

	--A token still walking its path has not committed its move yet; start the quiet
	--period again from when it stops.
	local moverId = TurnRewind.movingTokenId
	if moverId ~= nil then
		local mover = dmhub.GetTokenById(moverId)
		if mover == nil or not mover.isMoving then
			TurnRewind.movingTokenId = nil
		end
		TurnRewind.seenTime = now
	end

	local settled = NothingResolving() and now - TurnRewind.seenTime >= g_rewindQuietSeconds

	--A restore landed: from now on the entry restored to is the board's state. Wait for
	--the restore's own update to arrive (5s at most) before trusting the quiet.
	if TurnRewind.restoring then
		--A restore can hand the turn back or end it again; neither is the turn ending.
		TurnRewind.wasTracking = false
		local arrived = seq ~= TurnRewind.restoreFromSeq or now - TurnRewind.restoreTime > 5

		--The restore cancelled abilities that were resolving. Once they have unwound (or
		--the wait times out), restore again to undo what they wrote while unwinding.
		local cancelPass = TurnRewind.cancelPass
		if cancelPass ~= nil then
			local timedOut = now - TurnRewind.restoreTime > g_rewindCancelPassTimeout
			if (arrived and settled) or timedOut then
				TurnRewind.cancelPass = nil
				local entry = TurnRewind.entries[cancelPass.index]
				if entry ~= nil then
					if timedOut and not NothingResolving() then
						print(string.format("TurnRewind:: %d cancelled cast(s) still running after %ds; restoring again anyway", ActivatedAbility.CountActiveCasts(), g_rewindCancelPassTimeout))
					end
					TurnRewind.restoreFromSeq = seq
					TurnRewind.restoreTime = now
					--quiet: the rewind's effects already played for the first restore.
					local err = entry.checkpoint:Restore{quiet = true}
					if err ~= nil then
						print("TurnRewind:: cancel pass restore failed:", err)
					else
						--the cancelled casts' own lines came after the first report: mark them too.
						GameSystem.NotifyPlayObservers("turnreverted", {since = entry.t, turnkey = TurnRewind.turnKey, point = RewindBoardEntry(entry)})
					end
				end
				--Rolls and actions noted while the casts unwound were cancelled with them.
				TurnRewind.pendingActions = {}
				TurnRewind.pendingAfter = nil
			end
			return
		end

		if arrived and settled then
			local cur = TurnRewind.entries[TurnRewind.position]
			if cur ~= nil then
				cur.seq = seq
			end
			TurnRewind.restoring = false
			--A roll point: its board is back, so cast its ability again up to the roll.
			local replay = TurnRewind.pendingReplay
			TurnRewind.pendingReplay = nil
			if replay ~= nil and cur ~= nil and cur.replay == replay then
				TurnRewind.StartReplay(replay)
			end
		end
		return
	end

	local tracking = RewindTracking(q)
	local wasTracking = TurnRewind.wasTracking
	TurnRewind.wasTracking = tracking

	if not tracking then
		if TurnRewind.turnKey == nil then
			return
		end
		if q:ChoosingTurn() then
			if not RewindTurnIsLatest(q) then
				--Another turn has come and gone: this history's turn can no longer be rewound.
				TurnRewind.Reset(nil)
				return
			end
			if wasTracking then
				--Our turn just ended. Until another turn starts, the player can still go
				--back into it, so the end gets a checkpoint of its own to redo to.
				RewindNoteAction("Turn ended")
				TurnRewind.pendingAfter = "After the turn ended"
				TurnRewind.seenTime = now
			end
		elseif RewindTurnKey(q) ~= TurnRewind.turnKey then
			--Another turn has started (a monster's, another hero's): the turn this
			--history covers, and everything before it, can no longer be rewound.
			TurnRewind.Reset(nil)
			return
		else
			--Still our turn, but this client cannot play it right now.
			return
		end
	elseif RewindTurnKey(q) ~= TurnRewind.turnKey then
		--A turn of ours began without SelectTurn running here (e.g. the Director picked it).
		TurnRewind.Reset(RewindTurnKey(q))
		RewindNoteAction("Turn started")
		TurnRewind.pendingAfter = "Start of turn"
	end

	local label = TurnRewind.pendingAfter
	if settled and label ~= nil then
		TurnRewind.pendingAfter = nil
		RewindAddEntry(label)
	end
end

dmhub.Coroutine(function()
	while not mod.unloaded do
		local ok, err = pcall(TurnRewind.Poll)
		if not ok then
			print("TurnRewind:: poll failed:", err)
		end
		coroutine.yield(0.1)
	end
end)

--True when the board has changed since the entry it last matched (the player acted and
--its "after" checkpoint is not taken yet, or something else changed it).
--- @return boolean
function TurnRewind.BoardMovedOn()
	if TurnRewind.restoring then
		return false
	end
	local cur = TurnRewind.entries[TurnRewind.position]
	return cur == nil or cur.seq ~= dmhub.checkpointContentSeq
end

--Shown, and returned by GoTo, when strict rules stop a rewind past a dice roll.
local g_rewindRollBarMessage = "Strict rules: you cannot rewind to before a dice roll."

--Under Strictly Enforce Action Economy and Resource Costs a player may still undo, but
--not to before a dice roll: that would let them roll it again. Returns the earliest entry
--this client may rewind to, or nil when nothing is barred (no roll, or not bound by it).
--An entry's actions happened just before it, so a roll there bars every earlier entry; a
--roll not yet followed by a checkpoint bars them all.
--- @return integer|nil
function TurnRewind.RollFloor()
	if not StrictActionEconomyEnforced() then
		return nil
	end
	for _,action in ipairs(TurnRewind.pendingActions) do
		if action.roll then
			return TurnRewind.position + 1
		end
	end
	for i = math.min(TurnRewind.position, #TurnRewind.entries), 1, -1 do
		for _,action in ipairs(TurnRewind.entries[i].actions) do
			if action.roll then
				return i
			end
		end
	end
	return nil
end

--Rolls the board back (or forward) to entry index. Abilities still resolving are
--cancelled: the restore sets their abort flag on every client (the restoreFromBackup
--handler in ActivatedAbility.lua), and a cancel pass restores again once they unwind.
--- @param index integer
--- @return string|nil error why it could not, or nil on success
function TurnRewind.GoTo(index)
	local entry = TurnRewind.entries[index]
	if entry == nil then
		return nil
	end

	if TurnRewind.MonsterAIBusy(dmhub.initiativeQueue) then
		return g_rewindAIBusyMessage
	end

	local rollFloor = TurnRewind.RollFloor()
	if rollFloor ~= nil and index < rollFloor then
		return g_rewindRollBarMessage
	end

	--If the board has moved on from the current entry, keep it as a new entry so the
	--player can come back to it. Forward entries are no longer valid in that case.
	local diverged = TurnRewind.BoardMovedOn()
	local resolving = not NothingResolving()
	--A roll point is never "already there": going to it casts its ability again.
	if index == TurnRewind.position and not diverged and not resolving and entry.replay == nil then
		return nil
	end

	if diverged then
		if index > TurnRewind.position then
			RewindTruncateForward()
			return "The turn has moved on since then, so there is nothing to roll forward to."
		end
		if resolving then
			--A board caught mid-ability cannot be come back to (the cast cannot be
			--restored with it), so it is not kept as an entry.
			RewindTruncateForward()
		else
			RewindAddEntry(TurnRewind.pendingAfter or "Latest")
		end
		TurnRewind.pendingAfter = nil
	end

	local forward = index > TurnRewind.position
	local restoreFromSeq = dmhub.checkpointContentSeq
	local err = entry.checkpoint:Restore()
	if err ~= nil then
		return err
	end
	TurnRewind.restoreForward = forward
	TurnRewind.position = index
	TurnRewind.pendingAfter = nil
	TurnRewind.pendingActions = {}
	TurnRewind.restoring = true
	TurnRewind.restoreFromSeq = restoreFromSeq
	TurnRewind.restoreTime = dmhub.Time()
	TurnRewind.cancelPass = cond(resolving, {index = index}, nil)
	--A roll point casts its ability again once the restore has landed (see Poll).
	TurnRewind.pendingReplay = entry.replay
	TurnRewind.replayRun = nil
	if resolving then
		print(string.format("TurnRewind:: rewinding to %d cancels %d resolving cast(s)", index, ActivatedAbility.CountActiveCasts()))
	end
	audio.DispatchSoundEvent("Notify.Director_Undo")
	--a record of play (History) marks what came after this point Reverted, and clears the
	--mark from what rolling forward brings back. One line for the whole turn's rewinds.
	GameSystem.NotifyPlayObservers("turnreverted", {since = entry.t, turnkey = TurnRewind.turnKey, point = RewindBoardEntry(entry)})
	return nil
end

--How long the rewind's full-screen VCR effect and "REWIND" label last. The tokens it moves
--slide back over 0.6s (CharacterToken.RewindSlideSeconds), inside this.
local g_rewindEffectSeconds = 1.1

--The on-screen "<< REWIND" / ">> FORWARD" label shown with the effect, while it is up.
--- @type Panel|nil
local g_rewindOsd = nil

--A VCR-style on-screen display in the top-left corner for the length of the effect.
--- @param forward boolean true for a redo (rolling the board forward)
local function ShowRewindOsd(forward)
	if g_rewindOsd ~= nil and g_rewindOsd.valid then
		g_rewindOsd:DestroySelf()
	end

	local osd
	osd = gui.Label{
		floating = true,
		interactable = false,
		halign = "left",
		valign = "top",
		x = 48,
		y = 96,
		width = "auto",
		height = "auto",
		fontSize = 40,
		bold = true,
		color = "white",
		textAlignment = "left",
		text = cond(forward, ">> FORWARD", "<< REWIND"),
		create = function(element)
			element:ScheduleEvent("expire", g_rewindEffectSeconds)
		end,
		expire = function(element)
			element:DestroySelf()
		end,
		destroy = function(element)
			if g_rewindOsd == element then
				g_rewindOsd = nil
			end
		end,
	}
	g_rewindOsd = osd
	gui.ShowDialog(mod, osd)
end

--Every checkpoint restore -- Turn Rewind or Revert Turn, from any client -- plays the VCR
--rewind effect here, except a quiet follow-up restore (the Turn Rewind cancel pass), which
--would otherwise play it a second time a moment later.
dmhub.RegisterEventHandler("restoreFromBackup", function(info)
	if mod.unloaded or (type(info) == "table" and info.quiet) then
		return
	end
	--Only the client that restored knows the direction; a stale flag (its own restore
	--never arrived) is ignored after a few seconds.
	local forward = TurnRewind.restoreForward and dmhub.Time() - TurnRewind.restoreTime < 5
	TurnRewind.restoreForward = false
	--Settings > Accessibility can turn the distortion off; the label below still shows.
	if not dmhub.GetSettingValue("accessibility:norewindeffect") then
		dmhub.PlayScreenEffect("vcrRewind", g_rewindEffectSeconds)
	end
	local ok, err = pcall(ShowRewindOsd, forward)
	if not ok then
		print("TurnRewind:: rewind label failed:", err)
	end
end)

--The abilities resolving on this client, oldest first, as "Caster: Ability". Rewinding
--cancels every one of them, whoever cast it.
--- @return string[]
function TurnRewind.CastsUnderway()
	local casts = {}
	for co,info in pairs(ActivatedAbility.coroutineStorage) do
		if coroutine.status(co) ~= "dead" and info.ability ~= nil then
			local caster = info.casterToken
			local text = info.ability.name
			if caster ~= nil and caster.valid then
				text = string.format("%s: %s", creature.GetTokenDescription(caster), info.ability.name)
			end
			casts[#casts+1] = {text = text, startTime = info.startTime or 0}
		end
	end
	table.sort(casts, function(a, b) return a.startTime < b.startTime end)

	local result = {}
	for _,cast in ipairs(casts) do
		result[#result+1] = cast.text
	end
	return result
end

--The Turn History dialog, a narrow panel at the side of the map so the board stays in
--view. Checkpoints are buttons that roll the board back (or forward) to them; between
--them, plain text lists what happened, with dice rolls in red (going back past a roll
--and rolling again is a re-roll). "Now" marks where the board is.
function TurnRewind.ShowDialog()
	local existing = TurnRewind.dialog
	if existing ~= nil and existing.valid then
		local list = TurnRewind.dialogList
		if list ~= nil and list.valid then
			list:FireEvent("refreshRewind")
		end
		return
	end

	local listPanel
	local dialog

	local function BuildRows()
		local rows = {}
		local entries = TurnRewind.entries
		local position = TurnRewind.position
		local pending = TurnRewind.pendingActions
		local movedOn = TurnRewind.BoardMovedOn()
		local underway = TurnRewind.CastsUnderway()
		--Rewinding now would cancel the abilities underway, so even an unchanged board's
		--checkpoint is worth a button. Not while a restore is already cancelling them.
		local canCancel = #underway > 0 and not TurnRewind.restoring
		--While the Monster AI is playing, every button is disabled.
		local aiBusy = TurnRewind.MonsterAIBusy(dmhub.initiativeQueue)
		--Under strict rules, checkpoints before this one are behind a dice roll.
		local rollFloor = TurnRewind.RollFloor()

		--- @param action TurnRewindAction
		--- @param undone boolean
		local function ActionRow(action, undone)
			local classes = {"label", "sizeS"}
			if action.roll then
				classes[#classes+1] = "danger"
			elseif undone then
				classes[#classes+1] = "fgMuted"
			end
			rows[#rows+1] = gui.Label{
				classes = classes,
				width = "100%",
				height = "auto",
				hpad = 12,
				vmargin = 1,
				borderBox = true,
				text = action.text,
				linger = action.roll and gui.Tooltip(cond(rollFloor ~= nil, g_rewindRollBarMessage, "Rewinding to a checkpoint above this undoes the roll.")) or nil,
			}
		end

		local function NowRow()
			rows[#rows+1] = gui.Label{
				classes = {"label", "sizeS", "bold"},
				width = "100%",
				height = "auto",
				vmargin = 4,
				textAlignment = "center",
				text = "Now",
			}
		end

		--- @param index integer
		local function CheckpointButton(index)
			local forward = index > position
			local barred = rollFloor ~= nil and index < rollFloor
			local disabled = aiBusy or barred
			rows[#rows+1] = gui.Button{
				classes = cond(disabled, {"sizeS", "disabled"}, {"sizeS"}),
				interactable = not disabled,
				width = "100%",
				height = 26,
				vmargin = 3,
				borderBox = true,
				text = cond(forward, "Redo to here", "Rewind to here"),
				linger = gui.Tooltip(cond(barred, entries[index].label .. "\n" .. g_rewindRollBarMessage, entries[index].label)),
				click = function(element)
					local err = TurnRewind.GoTo(index)
					if err ~= nil then
						gui.ModalMessage{title = "Could Not Rewind", message = err}
					elseif dialog ~= nil and dialog.valid then
						--Done with the history once the board has moved; Ctrl+Z reopens it.
						dialog:DestroySelf()
						return
					end
					if listPanel ~= nil and listPanel.valid then
						listPanel:FireEvent("refreshRewind")
					end
				end,
			}
		end

		if not g_rewindSetting:Get() then
			rows[#rows+1] = gui.Label{classes = {"label", "sizeS"}, width = "100%", height = "auto",
				text = "Turn Rewind is off. Turn it on with /toggle dev:rewind."}
		elseif aiBusy then
			rows[#rows+1] = gui.Label{classes = {"label", "sizeS", "bold", "warning"}, width = "100%", height = "auto",
				bmargin = 6, text = g_rewindAIBusyMessage}
		elseif rollFloor ~= nil then
			rows[#rows+1] = gui.Label{classes = {"label", "sizeS", "warning"}, width = "100%", height = "auto",
				bmargin = 6, text = g_rewindRollBarMessage}
		end
		if g_rewindSetting:Get() and #entries == 0 and not aiBusy then
			rows[#rows+1] = gui.Label{classes = {"label", "sizeS"}, width = "100%", height = "auto",
				text = "No checkpoints yet. They are taken during turns you play, and last until another turn starts."}
		end

		for i,entry in ipairs(entries) do
			for _,action in ipairs(entry.actions) do
				ActionRow(action, i > position)
			end

			if i ~= position then
				CheckpointButton(i)
			elseif movedOn or canCancel or entry.replay ~= nil then
				--The board has changed since this checkpoint, or abilities are underway
				--that rewinding would cancel, so it can be rewound to, and "Now" comes
				--after what happened. A change no action accounts for (the Director
				--editing a token, say) still gets a line, so the button is not right next
				--to "Now" with nothing to say what it undoes. A roll point always has one:
				--going to it casts its ability again.
				CheckpointButton(i)
				for _,action in ipairs(pending) do
					ActionRow(action, false)
				end
				if #pending == 0 and movedOn then
					ActionRow({text = "Other changes"}, true)
				end
				NowRow()
			else
				--The board is exactly this checkpoint, so going to it would do nothing:
				--no button. Anything noted since (a roll, an ability still resolving)
				--has not changed the board yet.
				for _,action in ipairs(pending) do
					ActionRow(action, false)
				end
				NowRow()
			end
		end

		--The abilities still resolving, so it is clear what a rewind would cancel (or,
		--during a restore, what is being cancelled).
		if #underway > 0 then
			rows[#rows+1] = gui.Label{
				classes = {"label", "sizeS", "bold", "warning"},
				width = "100%",
				height = "auto",
				tmargin = 8,
				vmargin = 1,
				text = cond(TurnRewind.restoring, "Cancelling:", "Underway (rewinding cancels):"),
			}
			for _,text in ipairs(underway) do
				rows[#rows+1] = gui.Label{
					classes = {"label", "sizeS", "warning"},
					width = "100%",
					height = "auto",
					hpad = 12,
					vmargin = 1,
					borderBox = true,
					text = text,
				}
			end
		end

		return rows
	end

	--What the list shows depends on these; the list rebuilds when one changes.
	local function Signature()
		local last = TurnRewind.entries[#TurnRewind.entries]
		return string.format("%s|%d|%d|%d|%s|%s|%s|%s|%s|%s|%s", tostring(TurnRewind.turnKey), #TurnRewind.entries,
			TurnRewind.position, #TurnRewind.pendingActions, tostring(TurnRewind.BoardMovedOn()),
			tostring(last ~= nil and last.seq), tostring(g_rewindSetting:Get()),
			tostring(TurnRewind.restoring), table.concat(TurnRewind.CastsUnderway(), ";"),
			tostring(TurnRewind.MonsterAIBusy(dmhub.initiativeQueue)), tostring(TurnRewind.RollFloor()))
	end

	listPanel = gui.Panel{
		width = "100%",
		height = "auto",
		maxHeight = 520,
		flow = "vertical",
		vscroll = true,
		data = {signature = ""},
		thinkTime = 0.25,
		think = function(element)
			if Signature() ~= element.data.signature then
				element:FireEvent("refreshRewind")
			end
		end,
		refreshRewind = function(element)
			element.data.signature = Signature()
			element.children = BuildRows()
		end,
		create = function(element)
			element:FireEvent("refreshRewind")
		end,
	}

	dialog = gui.Panel{
		styles = ThemeEngine.GetStyles(),
		classes = {"framedPanel"},
		halign = "right",
		valign = "center",
		hmargin = 16,
		width = 240,
		height = "auto",
		hpad = 10,
		vpad = 8,
		borderBox = true,
		flow = "vertical",

		draggable = true,
		drag = function(element)
			element.x = element.xdrag
			element.y = element.ydrag
		end,

		destroy = function(element)
			if TurnRewind.dialog == element then
				TurnRewind.dialog = nil
				TurnRewind.dialogList = nil
			end
		end,

		gui.Label{
			classes = {"label", "bold"},
			width = "100%",
			height = "auto",
			bmargin = 6,
			text = "Turn History",
		},

		gui.Button{
			classes = {"closeButton", "sizeXs"},
			halign = "right",
			valign = "top",
			floating = true,
			escapeActivates = true,
			escapePriority = EscapePriority.EXIT_DIALOG,
			click = function(element)
				dialog:DestroySelf()
			end,
		},

		listPanel,
	}
	TurnRewind.dialog = dialog
	TurnRewind.dialogList = listPanel

	gui.ShowDialogOverMap(mod, dialog)
end

--True while Ctrl+Z should open Turn History: during a turn this client plays, or after
--that turn ended (or was rewound to before it started) while no other turn has started.
--Also while the Monster AI here is playing, so Ctrl+Z shows why nothing can be rewound
--instead of undoing an edit out from under the AI.
--- @param q InitiativeQueue|nil
--- @return boolean
function TurnRewind.UndoAvailable(q)
	if not g_rewindSetting:Get() or q == nil or q.hidden then
		return false
	end
	if TurnRewind.MonsterAIBusy(q) then
		return true
	end
	if #TurnRewind.entries == 0 then
		return false
	end
	if q:ChoosingTurn() then
		return RewindTurnIsLatest(q)
	end
	return RewindTracking(q)
end

--Ctrl+Z opens the Turn History dialog; while it is open, Ctrl+Z and Ctrl+Y step one
--entry back or forward.
--- @param direction integer -1 for back, 1 for forward
function TurnRewind.StepOrOpen(direction)
	local list = TurnRewind.dialogList
	if list == nil or not list.valid then
		if direction < 0 then
			TurnRewind.ShowDialog()
		end
		return
	end

	--Back from a board that has moved on, or with an ability underway, returns to the
	--latest entry first (cancelling the ability).
	local target = TurnRewind.position + direction
	if direction < 0 and (TurnRewind.BoardMovedOn() or not NothingResolving()) then
		target = TurnRewind.position
		--Except while the roll point just gone to is being replayed: going to it again
		--would only replay it again, so step on past it.
		local cur = TurnRewind.entries[TurnRewind.position]
		local run = TurnRewind.replayRun
		if cur ~= nil and cur.replay ~= nil and run ~= nil and run.record == cur.replay.record and run.replayUpTo == cur.replay.index then
			target = TurnRewind.position - 1
		end
	end
	if TurnRewind.entries[target] ~= nil then
		local err = TurnRewind.GoTo(target)
		if err ~= nil then
			print("TurnRewind:: " .. err)
		end
	end
	list:FireEvent("refreshRewind")
end

--Encounter of the Week has no ordinary undo, so Ctrl+Z / Ctrl+Y belongs to Turn Rewind
--alone. A press that cannot rewind says why on the tip banner instead of doing nothing.
local g_rewindNotYourTurnMessage = "Can only rewind during your turn"
local g_rewindResolvingMessage = "Cannot rewind during ability resolution"
local g_rewindHintId = "turn-rewind-refused"
local g_rewindHintSeconds = 3

--- @type {text: string, untilTime: number}|nil
local g_rewindHint = nil

--Registered by direct table insert so this file does not depend on GameHud.lua having
--loaded first (GameHud.lua keeps an existing Tip.notices table).
Tip = rawget(_G, "Tip") or {}
Tip.notices = Tip.notices or {}
Tip.notices[g_rewindHintId] = {
	id = g_rewindHintId,
	--above the Monster AI's "waiting on a player" notice: the player just pressed the key.
	priority = 2000,
	text = function()
		if mod.unloaded or g_rewindHint == nil or dmhub.Time() > g_rewindHint.untilTime then
			return nil
		end
		return g_rewindHint.text
	end,
}

--- @param text string
local function ShowRewindHint(text)
	g_rewindHint = {text = text, untilTime = dmhub.Time() + g_rewindHintSeconds}
	local gh = GameHud.instance
	if not gh then
		return
	end
	--a Dismiss of the last hint must not hide this one.
	local dismissed = gh:try_get("_noticeDismissed")
	if dismissed ~= nil and dismissed.id == g_rewindHintId then
		gh._noticeDismissed = nil
	end
	--show it now rather than at the banner's next poll (once a second).
	local ok, err = pcall(function() gh:_TipDriverTick() end)
	if not ok then
		print("TurnRewind:: showing the hint failed:", err)
	end
end

--In an Encounter of the Week combat, why Ctrl+Z / Ctrl+Y cannot rewind right now, or nil
--when it can (or when this is not an EotW combat, where the key goes to the ordinary undo).
--Only the key is refused mid-ability: the Turn History dialog's buttons can still cancel it.
--- @param q InitiativeQueue|nil
--- @return string|nil
function TurnRewind.EotwRefusal(q)
	if not g_rewindSetting:Get() or q == nil or q.hidden or not IsEotwGame() then
		return nil
	end
	--Turn History opens and explains that the Monster AI is playing.
	if TurnRewind.MonsterAIBusy(q) then
		return nil
	end
	if not TurnRewind.UndoAvailable(q) then
		return g_rewindNotYourTurnMessage
	end
	if not NothingResolving() then
		return g_rewindResolvingMessage
	end
	return nil
end

--A Ctrl+Z / Ctrl+Y a listener panel caught. A panel listener always consumes the key,
--so if Turn History does not apply -- the think has not caught up yet, or this is a
--listener left behind by an initiative bar that has since been rebuilt -- it unregisters
--and sends the key on (to the next listener, ending at the ordinary undo).
--- @param element Panel
--- @param direction integer
function TurnRewind.HandleUndoKey(element, direction)
	local refusal = element == TurnRewind.undoListener and TurnRewind.EotwRefusal(dmhub.initiativeQueue) or nil
	if refusal ~= nil then
		print(string.format("TurnRewind:: %s key refused: %s", cond(direction < 0, "undo", "redo"), refusal))
		ShowRewindHint(refusal)
		return
	end

	local available = element == TurnRewind.undoListener and TurnRewind.UndoAvailable(dmhub.initiativeQueue)
	print(string.format("TurnRewind:: %s key, turn history %s", cond(direction < 0, "undo", "redo"), cond(available, "handles it", "passes it on")))
	if available then
		TurnRewind.StepOrOpen(direction)
		return
	end
	element.data.listening = false
	element.inputEvents = nil

	--Guard against the key coming straight back to a listener that is still registered.
	if TurnRewind.passingKeyOn then
		return
	end
	TurnRewind.passingKeyOn = true
	local ok, err = pcall(function()
		if direction < 0 then
			dmhub.Undo()
		else
			dmhub.Redo()
		end
	end)
	TurnRewind.passingKeyOn = false
	if not ok then
		print("TurnRewind:: passing the key on failed:", err)
	end
end

--An invisible panel in the initiative bar that takes Ctrl+Z / Ctrl+Y ahead of the
--ordinary undo, but only while Turn History applies; the rest of the time it lets them
--through.
--- @return Panel
function TurnRewind.CreateUndoListener()
	local panel
	panel = gui.Panel{
		width = 1,
		height = 1,
		floating = true,
		interactable = false,
		thinkTime = 0.2,
		data = {listening = false},
		think = function(element)
			--only the newest initiative bar's listener ever listens. In an EotW combat it
			--also listens when it cannot rewind, to say why.
			local q = dmhub.initiativeQueue
			local want = element == TurnRewind.undoListener and (TurnRewind.UndoAvailable(q) or TurnRewind.EotwRefusal(q) ~= nil)
			if want ~= element.data.listening then
				element.data.listening = want
				if want then
					element.inputEvents = {"undo", "redo"}
				else
					element.inputEvents = nil
				end
			end
		end,
		destroy = function(element)
			element.inputEvents = nil
		end,
		undo = function(element)
			TurnRewind.HandleUndoKey(element, -1)
		end,
		redo = function(element)
			TurnRewind.HandleUndoKey(element, 1)
		end,
	}
	TurnRewind.undoListener = panel
	return panel
end

Commands.RegisterMacro{
	name = "rewind",
	summary = "turn history",
	doc = "Usage: /rewind\nOpens the Turn History dialog (unless turned off with /toggle dev:rewind): roll your turn back or forward to any checkpoint.",
	command = function(str)
		TurnRewind.ShowDialog()
	end,
}

local function CreateDrawSteelBubble()

    local ShouldShowEndTurn = function()
        if dmhub.initiativeQueue == nil or dmhub.initiativeQueue.hidden then
            return false
        end

        local currentInitiativeId = dmhub.initiativeQueue.currentTurn
		if currentInitiativeId == nil or dmhub.initiativeQueue.currentTurn == false or dmhub.initiativeQueue:ChoosingTurn() then
            return false
		else
			--Find the list of tokens for the first entry in the initiative queue. If we have control of any of them show
			--the button, otherwise don't.
			--TokenControlledByUser, not tok.canControl: on a player host
			--(a directorless game, e.g. Encounter of the Week) canControl is
			--host-wide, so the monsters the Monster AI is running would let
			--the host end their turn out from under the AI.
			local tokens = GameHud.instance:GetTokensForInitiativeId(GameHud.instance.initiativeInterface, currentInitiativeId)
			local foundControllable = false
			for i,tok in ipairs(tokens) do
				if TokenControlledByUser(tok) then
					foundControllable = true
					break
				end
			end

			--An orphaned turn: the entry whose turn it is no longer resolves to
			--any token on the map (e.g. a hero killed on their own turn and then
			--removed from the battlefield by the Hero Death rule, a monster group
			--wiped mid-turn). Nobody controls a token that isn't there, so
			--without this nobody without Director UI could ever end the turn and
			--the combat sat on "Hero Turn" forever. Anyone allowed to run
			--initiative may close it out. Removal normally auto-ends the turn
			--(ActivatedAbilityRemoveCreatureBehavior); this is the safety net.
			if #tokens == 0 and CanControlInitiative() then
				return true
			end

			--note that the dm always shows entries, and doesn't auto-remove entries since they might be for a different map.
			--(DirectorUIVisible: a Director presenting as a player only sees End Turn for tokens they control.)
			return foundControllable or GameHud.DirectorUIVisible()
		end
    end

    local bubblePanel

    local playerArrow = gui.Panel {
        bgimage = mod.images.bubblearrow,
        bgcolor = "white",
        width = 71,
        height = 36,
        rotate = 90,

        x = -44,
        y = 38,

        classes = "arrow",

        press = function(element)
            if not element:HasClass("selected") and CanRearrangeInitiative() and dmhub.initiativeQueue:ChoosingTurn() then
                dmhub.initiativeQueue.playersTurn = true
                dmhub:UploadInitiativeQueue()
                bubblePanel:FireEventTree("refresh")
            end
        end,

        refresh = function(self)
            if dmhub.initiativeQueue == nil or dmhub.initiativeQueue.hidden then
                self:SetClass("selected", false)
                return
            end

            local isPlayersTurn = dmhub.initiativeQueue:IsPlayersTurn()

            if isPlayersTurn then
                self:SetClass("selected", true)
            else
                self:SetClass("selected", false)
            end
        end,
    }


    local enemyArrow = gui.Panel {

        bgimage = mod.images.bubblearrow,
        bgcolor = "white",
        width = 71,
        height = 36,
        rotate = 270,

        x = 93,
        y = 38,

        classes = { "arrow", "selected" },

        press = function(element)
            if not element:HasClass("selected") and CanRearrangeInitiative() and dmhub.initiativeQueue:ChoosingTurn() then
                dmhub.initiativeQueue.playersTurn = false
                dmhub:UploadInitiativeQueue()
                bubblePanel:FireEventTree("refresh")
            end
        end,

        refresh = function(self)
            if dmhub.initiativeQueue == nil or dmhub.initiativeQueue.hidden then
                self:SetClass("selected", false)
                return
            end

            local isPlayersTurn = dmhub.initiativeQueue:IsPlayersTurn()

            if isPlayersTurn then
                self:SetClass("selected", false)
            else
                self:SetClass("selected", true)
            end
        end,
    }

    --bubble king panel
    bubblePanel = gui.Panel{

        bgimage = true,
        bgcolor = "clear",
        uiscale = 0.8,
        width = 120,
        height = 120,
        halign = "center",
		valign = "top",
        y = 50,



		styles = {

			{
				selectors = {"arrow"},
				opacity = 0,
			},

			{
				selectors = {"arrow", "hover"},
				opacity = 0.3,
				transitionTime = 0.3,
			},

			{
				selectors = {"arrow", "selected"},
				opacity = 1,
				transitionTime = 0.1,
			},

			{
				selectors = {"glow"},
				opacity = 0,
			},

			{
				selectors = {"glow", "selected"},
				opacity = 1,
                transitionTime = 0.3,
			},

			{
				selectors = {"text"},
				opacity = 0,
                transitionTime = 0,
			},


			{
				selectors = {"text", "selected"},
				opacity = 1,
                transitionTime = 0,
			},
            {
                selectors = {"text", "clickable"},
                fontSize = 22,
            },
            {
                selectors = {"text", "clickable", "parent:hover"},
                fontSize = 24,
                transitionTime = 0,
                soundEvent = "Mouse.Hover",
            },
            {
                selectors = {"text", "clickable", "parent:press"},
                soundEvent = "Mouse.Click",
            },



		},

        hover = function(element)
            if ShouldShowEndTurn() or not dmhub.initiativeQueue:ChoosingTurn() then
                element:SetClass("highlightSwords", false)
                return
            end

            local canSelectToken = false
            --onBoard: a creature selected off the board (a tabletop card) has no token or turn here.
            local token = dmhub.selectedOrPrimaryTokens[1]
            if token ~= nil and token.onBoard and TokenControlledByUser(token) then
                local initiativeid = InitiativeQueue.GetInitiativeId(token)
                if initiativeid ~= nil and dmhub.initiativeQueue:IsEntryPlayer(initiativeid) and dmhub.initiativeQueue:HasHadTurn(initiativeid) == false and token.topsheet ~= nil then
                    canSelectToken = true
                end
            end

            if not canSelectToken then
                element:FireEvent("dehover")
                element:SetClass("highlightSwords", false)
                return
            end

            element:SetClass("highlightSwords", true)

            local tokens = dmhub.allTokens
            for _,tok in ipairs(tokens) do
                if tok.topsheet ~= nil then
                    local swords = tok.topsheet:GetChildrenWithClassRecursive("swords")[1]
                    if swords ~= nil then
                        swords:SetClass("highlight", tok.charid == token.charid)
                        swords:SetClass("highlightActive", true)
                    end
                end
            end
        end,

        dehover = function(element)
            if element:HasClass("highlightSwords") == false and ShouldShowEndTurn() or not dmhub.initiativeQueue:ChoosingTurn() then
                element:SetClass("highlightSwords", false)
                return
            end

            element:SetClass("highlightSwords", false)

            local tokens = dmhub.allTokens
            for _,token in ipairs(tokens) do
                if token.topsheet ~= nil then
                    local swords = token.topsheet:GetChildrenWithClassRecursive("swords")[1]
                    if swords ~= nil then
                        swords:SetClass("highlight", false)
                        swords:SetClass("highlightActive", false)
                    end
                end
            end
        end,
        
        press = function(self)
            if ShouldShowEndTurn() then
				GameHud.instance:NextInitiative(function()
				    dmhub:UploadInitiativeQueue()
                    bubblePanel:FireEventTree("refresh")
                end)

                return
            end

            if not dmhub.initiativeQueue:ChoosingTurn() then
                return
            end

            local token = dmhub.selectedOrPrimaryTokens[1]
            if token ~= nil and token.onBoard and TokenControlledByUser(token) then
                local initiativeid = InitiativeQueue.GetInitiativeId(token)
                --HasHadTurn: with nothing selected, selectedOrPrimaryTokens falls back to
                --the last hero used, who may already have gone this round (QM6XE5YN).
                if initiativeid ~= nil and (dmhub.initiativeQueue:IsEntryPlayer(initiativeid) == dmhub.initiativeQueue:IsPlayersTurn()) and dmhub.initiativeQueue:HasHadTurn(initiativeid) == false and token.topsheet ~= nil then
                    local nameplate = token.topsheet:GetChildrenWithClassRecursive("nameplate")[1]
                    if nameplate ~= nil then
                        nameplate:FireEvent("press")
                    end
                    return
                end
            end
        end,

		rightClick = function (self)

			if not CanRearrangeInitiative() then
				return
			end

            local playersGoFirst = dmhub.initiativeQueue.playersGoFirst
			
			local closeMenu = {
                {
                    text = cond(dmhub.initiativeQueue.playersTurn, "Switch to Monster Turn", "Switch to Player Turn"),
                    click = function()
                        self.popup = nil
                        dmhub.initiativeQueue.playersTurn = not dmhub.initiativeQueue.playersTurn
                        dmhub:UploadInitiativeQueue()
                        bubblePanel:FireEventTree("refresh")
                    end,
                    hidden = not dmhub.initiativeQueue:BothSidesHaveUnmovedEntries(),
                },

                {
                    text = cond(playersGoFirst, "Set Monsters to Go First Each Round", "Set Players to Go First Each Round"),
                    click = function()
                        self.popup = nil
					    dmhub.initiativeQueue.playersGoFirst = not playersGoFirst
					    dmhub:UploadInitiativeQueue()
                    end,
                },
                {
                    text = "Skip to Next Round",
                    click = function()
                        self.popup = nil
						if dmhub.initiativeQueue ~= nil then
                            local nextRound = function()
                                dmhub.initiativeQueue:NextRound()
                                GameHud.instance:NewRound()
                                dmhub:UploadInitiativeQueue()
                            end
                            if ShouldShowEndTurn() then
                                bubblePanel:FireEventTree("press")
                                dmhub.Schedule(0.3, nextRound)
                            else
                                nextRound()
                            end
						end
                    end,
                },

				{
					text = "End Combat",
					click = function ()
						self.popup = nil
						PromptEndCombat()
					end
				}

			}


			--(debug) DM/dev-only link to where this encounter's stats live on the
			--server, mirroring the token right-click "Open Token Data". Only shown
			--when a live encounter is present, under the same dev/admin gate. Appended
			--at the end of the menu so it sits below the normal initiative controls.
			local liveEncounter = dmhub.initiativeQueue:try_get("liveEncounter")
			if type(liveEncounter) == "table" and (dmhub.GetSettingValue("dev") or dmhub.isAdminAccount) then
				closeMenu[#closeMenu+1] = {
					text = "Open Encounter Stats",
					click = function()
						self.popup = nil
						dmhub.OpenDebugConsole(string.format("/initiativeQueues/%s/liveEncounter/stats", game.currentMapId), "game")
					end,
				}
			end

			self.popup = gui.ContextMenu{entries = closeMenu}



		end,

        --bubblebg
        gui.Panel{

            bgimage = mod.images.bubblebg,
            bgcolor = "white",
            width = 116,
            height = 116,
            halign = "center",


			

        },

        gui.Panel{

            bgimage = mod.images.bubbleglow,
            width = 112,
            height = 112,
            halign = "center",
            bgcolor = "#1194FF",
            brightness = 2,

			classes = "glow",

            claiming = function(element, prompt)
                element:SetClass("prompt", prompt)
            end,

			switch = function(self)
				self:SetClass("selected", not self:HasClass("selected"))
			end,

			refresh = function (self)
                if dmhub.initiativeQueue == nil or dmhub.initiativeQueue.hidden then
                    self:SetClass("selected", false)
                    return
                end

				local isPlayersTurn = dmhub.initiativeQueue:IsPlayersTurn()

				if isPlayersTurn then
					self:SetClass("selected", true)
				else
					self:SetClass("selected", false)
				end
				
			end,

        },

		gui.Label{

            fontFace = "Book",
            text = "Hero\n<size=90%>Turn</size>",
            textAlignment = "center",
            brightness = 2,
            width = "auto",
            height = "auto",
            minWidth = 120,
            --bgimage = mod.images.heroturntext,
            bgcolor = "white",
            --width = 69,
            --height = 39,
            vmargin = 10,
            halign = "center",
			valign = "center",
            y = 26,

			classes = {"text", "clickable", "selected"},

            claiming = function(element, val)
                element:SetClass("hidden", val)
            end,

			refresh = function (element)
                if dmhub.initiativeQueue == nil or dmhub.initiativeQueue.hidden then
                    element:SetClass("selected", false)
                    return
                end

                if ShouldShowEndTurn() then
                    element:SetClass("selected", false)
                    return
                end

				local isPlayersTurn = dmhub.initiativeQueue:IsPlayersTurn()

				if not isPlayersTurn then
					element:SetClass("selected", false)
                elseif not element:HasClass("selected") then
                    local delay = 0
                    if dmhub.initiativeQueue.turn == 1 and dmhub.initiativeQueue.round ~= 1 then
                        delay = 1.5
                    end
                    audio.FireSoundEvent("UI.TurnStart_Hero", {delay = delay})
					element:SetClass("selected", true)
				end
			end,
        },

		gui.Label{

            fontFace = "Book",
            text = "Claim\n<size=80%>Turn</size>",
            textAlignment = "center",
            width = "auto",
            height = "auto",
            minWidth = 120,
            --bgimage = mod.images.heroturntext,
            bgcolor = "white",
            --width = 69,
            --height = 39,
            y = 26,
            halign = "center",
			valign = "center",

			classes = {"text", "clickable", "selected"},

            claiming = function(element, prompt)
                element:SetClass("hidden", not prompt)
                if not prompt then
                    element:SetClass("big", false)
                    element.data.bigTime = nil
                    element.selfStyle.scale = 1
                else
                    local t = dmhub.Time()
                    local r = math.sin(t*2*math.pi)
                    if element.parent:HasClass("hover") then
                        r = 1
                    end
                    element.selfStyle.scale = 1 + (r * 0.05)
                end
            end,

            think = function(element)
                if not dmhub.initiativeQueue:ChoosingTurn() then
                    element.parent:FireEventTree("claiming", false)
                    return
                end

                local token = dmhub.selectedOrPrimaryTokens[1]
                if token ~= nil and token.onBoard and TokenControlledByUser(token) then
                    local initiativeid = InitiativeQueue.GetInitiativeId(token)
                    if initiativeid ~= nil and (dmhub.initiativeQueue:IsEntryPlayer(initiativeid) == dmhub.initiativeQueue:IsPlayersTurn()) and dmhub.initiativeQueue:HasHadTurn(initiativeid) == false then
                        element.parent:FireEventTree("claiming", true)
                        return
                    end
                end

                element.parent:FireEventTree("claiming", false)
            end,

			refresh = function (element)
                if dmhub.initiativeQueue == nil or dmhub.initiativeQueue.hidden then
                    element:SetClass("selected", false)
                    element.thinkTime = nil
                    element.parent:FireEventTree("claiming", false)
                    return
                end

                if ShouldShowEndTurn() then
                    element:SetClass("selected", false)
                    element.thinkTime = nil
                    element.parent:FireEventTree("claiming", false)
                    return
                end

                if not element:HasClass("selected") then
                    local delay = 0
                    if dmhub.initiativeQueue.turn == 1 and dmhub.initiativeQueue.round ~= 1 then
                        delay = 1.5
                    end
					element:SetClass("selected", true)
                    element.thinkTime = 0.01
                    element:FireEvent("think")
                else
                    element.thinkTime = 0.01
                    element:FireEvent("think")
				end
			end,
        },



        gui.Panel{

            width = 1,
            height = 172,
            halign = "center",
            valign = "center",
            thinkTime = 0.2,
            think = function(element)
                local q = dmhub.initiativeQueue
                if q == nil or q.hidden or (not GameHud.instance) then
                    element:SetClass("invisible", true)
                    element.thinkTime = 0.2
                    playerArrow:SetClass("hidden", false)
                    enemyArrow:SetClass("hidden", false)
                    return
                end

                local initiativeid = q:CurrentInitiativeId()
                if initiativeid == nil then
                    element:SetClass("invisible", true)
                    element.thinkTime = 0.2
                    playerArrow:SetClass("hidden", false)
                    enemyArrow:SetClass("hidden", false)
                    return
                end


                local tokens = GameHud.instance:GetTokensForInitiativeId(GameHud.instance.initiativeInterface, initiativeid)
                if tokens == nil or #tokens == 0 then
                    element:SetClass("invisible", true)
                    element.thinkTime = 0.2
                    playerArrow:SetClass("hidden", false)
                    enemyArrow:SetClass("hidden", false)
                    return
                end

                element:SetClass("invisible", false)
                playerArrow:SetClass("hidden", true)
                enemyArrow:SetClass("hidden", true)

                local pos = {x = 0, y = 0}
                for _,tok in ipairs(tokens) do
                    local p = tok.posWithParallax
                    pos.x = pos.x + p.x
                    pos.y = pos.y + p.y
                end
                pos.x = pos.x / #tokens
                pos.y = pos.y / #tokens

                local worldPos = element.positionInWorldSpace

                local deltax = pos.x - worldPos.x
                local deltay = pos.y - worldPos.y

                local angle = math.atan(deltay, deltax)
                local angleDegrees = math.deg(angle)
                element.selfStyle.rotateNumber = angleDegrees - 90

                element.thinkTime = 0.01
            end,
            gui.Panel{

                styles = {
                    {
                        opacity = 1,
                    },
                    {
                        selectors = {"parent:invisible"},
                        priority = 100,
                        opacity = 0,
                    },
                    {
                        selectors = {"hover"},
                        brightness = 2,
                    },
                    {
                        selectors = {"press"},
                        brightness = 0.5,
                    },
                },

                swallowPress = true,

                press = function(element)
                    local q = dmhub.initiativeQueue
                    if q == nil or q.hidden or (not GameHud.instance) then
                        return
                    end
                    local initiativeid = q:CurrentInitiativeId()
                    if initiativeid == nil then
                        return
                    end
                    local tokens = GameHud.instance:GetTokensForInitiativeId(GameHud.instance.initiativeInterface,
                        initiativeid)
                    if tokens == nil or #tokens == 0 then
                        return
                    end

                    dmhub.CenterOnToken(tokens[1].charid, {smooth = true})
                end,

                bgimage = mod.images.bubblearrow,
                bgcolor = "white",
                width = 71,
                height = 36,
                valign = "top",
                halign = "center",
            }
        },

        playerArrow,

        gui.Panel{
			
            bgimage = mod.images.bubbleglow,
            bgcolor = "#DE1E47",
            brightness = 2,
            width = 112,
            height = 112,
            halign = "center",
			scale = {x = -1, y = 1},

			classes = {"glow", "selected"},

			refresh = function (element)
                if dmhub.initiativeQueue == nil or dmhub.initiativeQueue.hidden then
                    element:SetClass("selected", false)
                    return
                end

				local isPlayersTurn = dmhub.initiativeQueue:IsPlayersTurn()

				if isPlayersTurn then
					element:SetClass("selected", false)
				else
					element:SetClass("selected", true)
				end
				
			end,

        },

		gui.Label{

            --bgimage = mod.images.enemyturntext,
            fontFace = "Book",
            text = "Enemy\n<size=90%>Turn</size>",
            textAlignment = "center",
            bgcolor = "white",
            width = "auto",
            height = "auto",
            halign = "center",
			valign = "center",
            y = 26,


			classes = {"text", "clickable", "selected"},

            claiming = function(element, val)
                element:SetClass("hidden", val)
            end,

			refresh = function (self)
                if dmhub.initiativeQueue == nil or dmhub.initiativeQueue.hidden then
                    self:SetClass("selected", false)
                    return
                end

                if ShouldShowEndTurn() then
                    self:SetClass("selected", false)
                    return
                end

				local isPlayersTurn = dmhub.initiativeQueue:IsPlayersTurn()

				if isPlayersTurn then
					self:SetClass("selected", false)
                elseif not self:HasClass("selected") then
                    local delay = 0
                    if dmhub.initiativeQueue.turn == 1 and dmhub.initiativeQueue.round ~= 1 then
                        delay = 1.5
                    end
                    audio.FireSoundEvent("UI.TurnStart_Enemy", {delay = delay})
					self:SetClass("selected", true)
				end
			end,

        },

        enemyArrow,

		gui.Label{
            --bgimage = mod.images.enemyturntext,
            fontFace = "Book",
            text = "End\n<size=80%>Turn</size>",
            textAlignment = "center",
            bgcolor = "white",
            width = "auto",
            height = "auto",
            halign = "center",
			valign = "bottom",
            vmargin = 10,
            textWrap = false,
            interactable = false,

			classes = {"text", "clickable", "selected"},

			refresh = function(element)
                element:SetClass("hidden", not ShouldShowEndTurn())
			end,
        },
    }

    return bubblePanel
end


--Functions which control the GameHud's handling of the initiative bar.
--This drives the display of the initiative bar at the top of the screen.

--the card width as a percentage of the height
local CardWidthPercent = Styles.portraitWidthPercentOfHeight

local function AddInitiativeEntryPanel (element, info, playerControlled)
	local parentElement = element
	local tokens = dmhub.GetTokens{
		playerControlled = playerControlled
	}

	local count = 0
	local entries = {}

	for _,tok in ipairs(tokens) do
		local initiativeId = InitiativeQueue.GetInitiativeId(tok)
		--nil for a token without properties; it has no initiative entry to add.
		if initiativeId ~= nil and info.initiativeQueue ~= nil and not info.initiativeQueue:HasInitiative(initiativeId) then
			if entries[initiativeId] == nil then
				count = count + 1
			end
			entries[initiativeId] = entries[initiativeId] or {}
			local list = entries[initiativeId]
			list[#list+1] = tok
		end
	end

	if count > 0 then
		local allKey = {}
		local allTokens = {}
		for key,list in pairs(entries) do
			allKey[#allKey+1] = key
			for _,item in ipairs(list) do
				allTokens[#allTokens+1] = item
			end
		end

		entries[allKey] = allTokens

	end

	local panels = {}

	for key,list in pairs(entries) do

		local ord = 0

		local tok = list[1]
		local text = creature.TokenDisplayName(tok)
		if (text == nil or text == "") and tok.properties:GetMonsterType() ~= nil then
			text = tok.properties:GetMonsterType()
		end

		if text == nil or text == "" then
			text = "Unnamed Token"
		end

		if type(key) == "table" then
			text = "All"
			ord = -1
		end

		local tokens = {}
		for i,tok in ipairs(list) do
			tokens[#tokens+1] = gui.CreateTokenImage(tok, {
				width = 32,
				height = 32,
				x = (i-1)*48 / #list,
				halign = "left",
				valign = "center",
				floating = true,
			})
		end

		local panel = gui.Panel{
			classes = {"entryPanel"},
			bgimage = "panels/square.png",
			data = {
				ord = ord,
			},
			click = function(element)
				if type(key) == "table" then
					for _,k in ipairs(key) do
						info.initiativeQueue:SetInitiative(k, 0, 0)
					end
				else
					info.initiativeQueue:SetInitiative(key, 0, 0)
				end
				info.UploadInitiative()

				parentElement.popup = nil
			end,
			gui.Panel{
				flow = "horizontal",
				width = 24 + 48,
				height = 32,
				valign = "center",
				children = tokens,
				halign = "left",
			},
			gui.Label{
				width = 180,
				height = 32,
				fontSize = 16,
				halign = "left",
				valign = "center",
				textAlignment = "left",
				text = text,
				color = Styles.textColor,
			}
		}

		panels[#panels+1] = panel
	end

	table.sort(panels, function(a,b)
		return a.data.ord < b.data.ord
	end)

	if #panels == 0 then
		panels[#panels+1] = gui.Label{
			text = "No entries",
			width = "auto",
			height = "auto",
			color = Styles.textColor,
			fontSize = 16,
		}
	end

	element.popup = gui.TooltipFrame(
		gui.Panel{
			styles = {
				Styles.Default,

				{
					selectors = {"entryPanel"},
					flow = "horizontal",
					height = 48,
					width = "100%",
					bgcolor = "clear",
				},
				{
					selectors = {"entryPanel", "hover"},
					bgcolor = "#ff444466",
				},
			},

			vscroll = true,
			flow = "vertical",
			width = 300,
			height = "auto",
			maxHeight = 600,

			children = panels,
		},

		{
			halign = "center",
			valign = "bottom",
		}
	)
end

-- =====================================================================
-- Villain Action strip
-- A director-only panel that floats in the monster-side band of the
-- initiative bar when the active encounter contains a Leader or Solo
-- (or any monster) with abilities whose `villainAction` field is set.
-- Three drawer buttons, one per VA slot (I / II / III), each showing
-- the ability name. Drawers grey out when consumed this encounter and
-- the whole strip is gated by the per-round VA budget. Available drawers
-- pulse between turns to nudge the director; clicking one pans the camera
-- to the owner, plays a Dramatic Banner, then casts the ability off-turn.
-- When more than one VA owner is present the portrait acts as a selector
-- to cycle between them.
-- =====================================================================

local function HasVillainActionKey(abilities)
    for _, ab in ipairs(abilities or {}) do
        local key = ab:try_get("villainAction")
        if key ~= nil and key ~= "" then
            return true
        end
    end
    return false
end

-- Cheap check before the full scan: GetActivatedAbilities clones and modifies
-- every ability (~2 ms per creature) and the strip rescans on every game update,
-- so only creatures whose own ability sources carry a villainAction slot pay for
-- it. Stat block, kit and stolen abilities are seen; a villain action granted
-- only through a modifier is not.
local function MayOwnVillainActions(props)
    if HasVillainActionKey(props:try_get("innateActivatedAbilities")) then
        return true
    end

    local ok, kitHasVA = pcall(function()
        local kit = props:Kit()
        return kit ~= nil and HasVillainActionKey(kit:SignatureAbilities())
    end)
    if ok and kitHasVA then
        return true
    end

    for _, cond in ipairs(props:try_get("ongoingEffects") or {}) do
        local stolen = cond:try_get("stolenAbility")
        if stolen ~= nil and HasVillainActionKey({stolen}) and not cond:Expired() then
            return true
        end
    end

    return false
end

-- Return { ["Villain Action 1"] = ability, ... } for a token, or nil.
local g_reportedVillainActionScanError = false
local function GetVillainActionAbilities(token)
    if token == nil or token.properties == nil then return nil end
    if not MayOwnVillainActions(token.properties) then return nil end
    --Containment: GetActivatedAbilities runs a huge pass over authored data
    --(modifiers, items, triggers, module content). A throw here used to
    --propagate out of the refreshGame dispatch and abort the refresh of every
    --remaining HUD panel, including the action bar. Drop just this token from
    --the villain-action scan instead (mirrors DrawSteelActionBar.lua's
    --containment for report Q3Y6HTZ4).
    local ok, abilities = pcall(function()
        return token.properties:GetActivatedAbilities()
    end)
    if not ok then
        if not g_reportedVillainActionScanError then
            g_reportedVillainActionScanError = true
            dmhub.CloudError(string.format("Villain action scan failed for token; skipping it: %s", tostring(abilities)))
        end
        return nil
    end
    if abilities == nil then return nil end
    local result
    for _, ab in ipairs(abilities) do
        local key = ab:try_get("villainAction")
        if key ~= nil and key ~= "" then
            result = result or {}
            result[key] = ab
        end
    end
    return result
end

-- Returns all tokens in the active encounter that own villainAction
-- abilities. Deduped by charid and sorted by name for stable display.
local function FindAllVillainActionOwnersInEncounter()
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then return {} end
    if GameHud.instance == nil or GameHud.instance.initiativeInterface == nil then return {} end
    local result = {}
    local seen = {}
    for initiativeid, _ in pairs(q.entries) do
        local tokens = GameHud.instance:GetTokensForInitiativeId(GameHud.instance.initiativeInterface, initiativeid)
        for _, tok in ipairs(tokens or {}) do
            if tok.valid and not seen[tok.charid] and GetVillainActionAbilities(tok) ~= nil then
                seen[tok.charid] = true
                result[#result+1] = tok
            end
        end
    end
    table.sort(result, function(a, b) return (a.name or "") < (b.name or "") end)
    return result
end

-- Hand-rolled strip + drawers. Visual cues borrow the actionBarDrawer
-- aesthetic (uppercase title, beveled corners, @border / @disabled
-- transition for consumed state).
local g_vaStripStyles = {
    -- Strip is a transparent layout container; no chrome on the wrapper
    -- itself. Header label sits above, drawer row sits below.
    {
        selectors = {"villainActionStrip"},
        bgcolor = "clear",
        vmargin = 4,
    },

    -- Label row above the drawers. Plain text labels, no panel chrome.
    {
        selectors = {"vaStripLabelRow"},
        flow = "horizontal",
        width = "auto",
        height = "auto",
        halign = "center",
        valign = "top",
        bmargin = 4,
        hpad = 4,
        vpad = 4,
        bgimage = "panels/square.png",
        bgcolor = "#000000bb",
        borderWidth = 10,
        borderColor = "#000000bb",
        borderFade = true,
    },
    -- Header text: VILLAIN ACTIONS (uppercase) and the creature name in
    -- Title Case. Both use @fgStrong so the subheader stays readable; the
    -- case difference does the visual differentiation work. Compact sizes
    -- for the right-side band placement.
    {
        selectors = {"vaStripHeader"},
        fontSize = 12,
        bold = true,
        color = "@fgStrong",
        uppercase = true,
        width = "auto",
        height = "auto",
    },
    {
        selectors = {"vaStripSeparator"},
        fontSize = 12,
        bold = true,
        color = "@fgStrong",
        width = "auto",
        height = "auto",
        hmargin = 6,
    },
    {
        selectors = {"vaStripSubHeader"},
        fontSize = 12,
        color = "@fgStrong",
        width = "auto",
        height = "auto",
    },

    -- Drawer row container - horizontal flow, hugs content.
    {
        selectors = {"vaDrawerRow"},
        flow = "horizontal",
        width = "auto",
        height = "auto",
        halign = "center",
        valign = "top",
    },

    -- Owner portrait. Aligned left of the drawer row at the same height
    -- as a drawer so the strip reads as one row. bgcolor=white is
    -- image-tint-neutral so the creature portrait paints at its native
    -- colours. Border is straight-edged (no corner radius / bevel) so the
    -- portrait reads as a distinct creature card, not another drawer.
    -- Clickable when multiple VA owners are in the encounter (the
    -- "cyclable" class is toggled by refresh).
    {
        selectors = {"vaOwnerPortrait"},
        width = 40,
        height = 40,
        halign = "center",
        valign = "center",
        hmargin = 6,
        bgcolor = "white",
        borderColor = "@border",
        borderWidth = 2,
        cornerRadius = 0,
    },
    {
        selectors = {"vaOwnerPortrait", "cyclable", "hover"},
        brightness = 1.5,
        transitionTime = 0.1,
    },

    -- Individual drawer: compact variant for the right-side band placement.
    -- Cloned from Styles.ActionBar's actionBarDrawer chrome (beveled corners,
    -- raised feel, border contrast) but shrunk toward the monster-card scale.
    {
        selectors = {"vaDrawer"},
        width = 132,
        height = 40,
        halign = "center",
        valign = "bottom",
        bgimage = true,
        bgcolor = "@bg",
        flow = "vertical",
        cornerRadius = 8,
        beveledcorners = true,
        borderColor = "@border",
        borderWidth = 2,
        hmargin = 3,
    },
    {
        selectors = {"vaDrawer", "~available"},
        borderColor = "@disabled",
        transitionTime = 0.2,
    },
    {
        selectors = {"vaDrawer", "available", "hover"},
        brightness = 1.5,
        transitionTime = 0.1,
    },
    -- Roman numeral. Stacked tight with the ability name to keep the
    -- accent line below clear of the text. tmargin adds breathing room
    -- between the drawer's top border and the numeral.
    {
        selectors = {"vaDrawerTitle"},
        fontSize = 13,
        bold = true,
        color = "@fgStrong",
        width = "100%",
        height = 15,
        textAlignment = "center",
        tmargin = 2,
    },
    {
        selectors = {"vaDrawerTitle", "parent:~available"},
        color = "@fgMuted",
    },
    -- Ability name immediately under the numeral.
    {
        selectors = {"vaDrawerSummary"},
        fontSize = 10,
        bold = true,
        color = "@fg",
        width = "100%",
        height = 12,
        textAlignment = "center",
        tmargin = -1,
    },
    {
        selectors = {"vaDrawerSummary", "parent:~available"},
        color = "@fgMuted",
    },

    -- Filled diamond at the top of the drawer + horizontal accent lines on
    -- either side that dip around the diamond outline. This is the visual
    -- that gives the action bar drawer its "raised" look (a bright accent
    -- line along the top inner edge plus the bevel cut around the diamond).
    -- All hide when the drawer is ~available.
    {
        selectors = {"vaDrawerDiamond"},
        bgcolor = "@accent",
        bgimage = true,
        width = 12,
        height = 12,
    },
    {
        selectors = {"vaDrawer", "~available"},
        borderColor = "@disabled",
    },
    {
        selectors = {"vaDrawerDiamond", "~available"},
        scale = 0,
        transitionTime = 0.2,
    },
    {
        selectors = {"vaDrawerDiamondAccent", "~available"},
        scale = { x = 1, y = 0 },
        transitionTime = 0.2,
    },
    {
        selectors = {"vaDrawerDiamondAccentLine"},
        bgcolor = "@accent",
    },
    {
        selectors = {"vaDrawerDiamondAccentDot"},
        borderColor = "@accent",
        bgcolor = "clear",
    },

    -- Flashing nudge: when it's between turns and the director can fire
    -- a VA, the available drawers' whole surface pulses to @accent. The
    -- pulse is driven by the "on" class toggled on the strip every
    -- thinkTime; scoped via the compound selector so non-flashing drawers
    -- are unaffected. (Tokenised rather than a hardcoded red so it tracks
    -- the active scheme / the in-progress re-theme. Swap @accent -> @bgAlt
    -- here for a subtler pulse.)
    {
        selectors = {"vaDrawer", "flashing"},
        borderColor = "@accent",
    },
    {
        selectors = {"vaDrawer", "flashing", "on"},
        bgcolor = "@accent",
        transitionTime = 0.7,
        easing = "easeInOutSine",
    },
    {
        selectors = {"vaDrawer", "flashing", "~on"},
        bgcolor = "@bg",
        transitionTime = 0.7,
        easing = "easeInOutSine",
    },
}

-- Fire a villain action's ability off-turn: pan to the caster, show the
-- dramatic banner, then invoke the ability via the action bar after the
-- banner finishes. Shared by the drawer's normal click (gated) and the
-- right-click "Use anyway" override (ungated), so both paths run the exact
-- same cast pipeline.
local function InvokeVillainAction(token, ability)
    if token == nil or ability == nil or not token.valid then return end

    -- Pan camera to the caster (fire-and-forget; near-instant).
    dmhub.CenterOnToken(token.charid, {smooth=true})

    -- Build subtitle from the villainAction field with roman numerals.
    local subtitle = ability:try_get("villainAction") or ""
    subtitle = string.gsub(subtitle, "3", "III")
    subtitle = string.gsub(subtitle, "2", "II")
    subtitle = string.gsub(subtitle, "1", "I")

    DramaticBanner.Show{
        tokenid = token.charid,
        text = ability.name or "",
        subtitle = subtitle,
    }

    -- After the banner finishes, invoke the ability off-turn via the action
    -- bar's invokeAbility event. This pushes the caster onto the action bar's
    -- caster stack and runs the normal cast pipeline (target selection,
    -- behaviors) without advancing the initiative queue's currentTurn.
    local delay = DramaticBanner.TimeUntilDone() + 0.2
    dmhub.Schedule(delay, function()
        if mod.unloaded then return end
        if token == nil or not token.valid then return end
        if gamehud == nil or gamehud.actionBarPanel == nil then return end
        gamehud.actionBarPanel:FireEventTree("invokeAbility", token, ability, {}, nil, {})
    end)
end

local function CreateVillainActionDrawer(slotKey, slotNumeral)
    local m_token = nil
    local m_ability = nil

    local summaryLabel = gui.Label{
        classes = {"vaDrawerSummary"},
        text = "",
    }

    return gui.Panel{
        classes = {"vaDrawer", "available"},

        -- Floating diamond at the BOTTOM edge - pokes down into open space
        -- under the strip. Visible when available, hidden when used.
        gui.Panel{
            classes = {"vaDrawerDiamond"},
            floating = true,
            halign = "center",
            valign = "bottom",
            bmargin = -6,
            rotate = 45,
        },

        -- Accent strip along the bottom inner edge with a diamond-outline
        -- notch tracing the upper edge of the floating diamond. Mirrors the
        -- action bar's top-edge raised treatment, flipped to the bottom.
        gui.Panel{
            classes = {"vaDrawerDiamondAccent"},
            width = "100%-20",
            height = 6,
            floating = true,
            bmargin = 5,
            halign = "center",
            valign = "bottom",

            gui.Panel{
                classes = {"vaDrawerDiamondAccentLine"},
                width = "50%-6",
                halign = "left",
                valign = "bottom",
                height = 1,
                bgimage = true,
            },
            gui.Panel{
                classes = {"vaDrawerDiamondAccentLine"},
                width = "50%-6",
                halign = "right",
                valign = "bottom",
                height = 1,
                bgimage = true,
            },
            -- Border on the bottom + right edges. When the square is
            -- rotated 45 degrees those edges become the two diagonals
            -- forming a v shape (chevron pointing down), tracing the
            -- upper edge of the diamond from above.
            gui.Panel{
                classes = {"vaDrawerDiamondAccentDot"},
                halign = "center",
                valign = "bottom",
                y = 5,
                width = 10,
                height = 10,
                rotate = 45,
                border = { x1 = 0, y1 = 0, x2 = 1, y2 = 1 },
                bgimage = true,
            },
        },

        gui.Label{
            classes = {"vaDrawerTitle"},
            text = slotNumeral,
        },
        summaryLabel,

        refreshVA = function(element, token, ability)
            m_token = token
            m_ability = ability
            local hasAbility = ability ~= nil
            element:SetClass("collapsed", not hasAbility)
            if not hasAbility then return end

            summaryLabel.text = ability.name or ""

            local consumed = VillainActionState.HasUsed(token.charid, slotKey)
            -- SetClassTree propagates the available/~available state to the
            -- diamond child so its `~available` style rule fires.
            element:SetClassTree("available", not consumed)
        end,

        hover = function(element)
            if m_token == nil or m_ability == nil or not m_token.valid then return end

            -- Always show the full ability preview card. When the drawer is
            -- gated, append a danger-tinted footer note to the card explaining
            -- why, rather than replacing the preview with a bare text tooltip.
            local footerNote = nil
            if VillainActionState.HasUsed(m_token.charid, slotKey) then
                footerNote = (m_ability.name or "This Villain Action") .. " has already been used this encounter."
            elseif CharacterResource.GetVillainActions() <= 0 then
                footerNote = "You have already used a Villain Action this round."
            end

            local tooltip = CreateAbilityTooltip(m_ability, {token = m_token, width = 480, footerNote = footerNote})
            if tooltip ~= nil then
                element.tooltip = tooltip
            else
                gui.Tooltip{text = m_ability.name or ""}(element)
            end
        end,

        click = function(element)
            if m_token == nil or m_ability == nil or not m_token.valid then return end

            -- Gate: drawer is unavailable if this VA is already consumed
            -- this encounter, or if the per-round VA budget is spent.
            -- The hover tooltip above explains which gate is blocking.
            -- Right-click "Use anyway" bypasses both gates (see below).
            if VillainActionState.HasUsed(m_token.charid, slotKey) then return end
            if CharacterResource.GetVillainActions() <= 0 then return end

            InvokeVillainAction(m_token, m_ability)
        end,

        -- Right-click override menu (director only). Gives a way out of the
        -- "already used this encounter" / spent-budget state when a cast
        -- failed to resolve or needs to be redone, without removing the
        -- normal gating. "Use anyway" fires regardless of the gates; "Reset"
        -- un-consumes the slot so the drawer lights up and left-click works
        -- again (the monitored VillainActionState doc auto-refreshes it).
        rightClick = function(element)
            if m_token == nil or m_ability == nil or not m_token.valid then return end
            if not CanControlInitiative() then return end

            local token = m_token
            local ability = m_ability
            local consumed = VillainActionState.HasUsed(token.charid, slotKey)

            element.popup = gui.ContextMenu{
                entries = {
                    {
                        text = "Use anyway",
                        click = function()
                            element.popup = nil
                            InvokeVillainAction(token, ability)
                        end,
                    },
                    {
                        text = "Mark as Used",
                        click = function()
                            element.popup = nil
                            -- Mirror the engine's normal consumption hook
                            -- (the cast-cleanup path in ActivatedAbility):
                            -- mark this slot used for the encounter and spend
                            -- the per-round Villain Action budget, without
                            -- firing the ability. Both writes are undoable.
                            VillainActionState.MarkUsed(token.charid, slotKey)
                            if CharacterResource.GetVillainActions() > 0 then
                                CharacterResource.SetVillainActions(0, "Villain Action used")
                            end
                        end,
                        hidden = consumed,
                    },
                    {
                        text = "Reset this Villain Action",
                        click = function()
                            element.popup = nil
                            -- Un-consume the encounter slot...
                            VillainActionState.ClearUsed(token.charid, slotKey)
                            -- ...and restore the per-round VA budget if it
                            -- was spent, so the drawer is fully clickable
                            -- again via the normal path rather than just lit.
                            if CharacterResource.GetVillainActions() <= 0 then
                                CharacterResource.SetVillainActions(1, "Villain Action reset")
                            end
                        end,
                        hidden = not consumed,
                    },
                },
            }
        end,
    }
end

local function CreateVillainActionStrip(self, info)
    local drawer1 = CreateVillainActionDrawer("Villain Action 1", "I")
    local drawer2 = CreateVillainActionDrawer("Villain Action 2", "II")
    local drawer3 = CreateVillainActionDrawer("Villain Action 3", "III")

    local headerLabel = gui.Label{
        classes = {"vaStripHeader"},
        text = "VILLAIN ACTIONS",
    }
    local subHeaderLabel = gui.Label{
        classes = {"vaStripSubHeader"},
        text = "",
    }

    local portraitPanel = gui.Panel{
        classes = {"vaOwnerPortrait"},
        refreshPortrait = function(element, token, isMulti)
            if token == nil then
                element.bgimage = nil
            else
                -- Match the initiative bar pattern: prefer the creature
                -- portrait (offTokenPortrait) and crop with the per-aspect
                -- rect so the framing is correct.
                local portrait = token.offTokenPortrait
                element.bgimage = portrait
                if portrait ~= token.portrait and not token.popoutPortrait then
                    element.selfStyle.imageRect = nil
                else
                    element.selfStyle.imageRect = CardPortraitRect(token, 1.0, portrait)
                end
            end
            element:SetClass("cyclable", isMulti)
        end,
        click = function(element)
            local strip = element:FindParentWithClass("villainActionStrip")
            if strip == nil then return end
            local count = strip.data.ownerCount or 0
            if count <= 1 then return end
            strip.data.activeOwnerIndex = (strip.data.activeOwnerIndex % count) + 1
            strip:FireEvent("refresh")
        end,
        hover = function(element)
            local strip = element:FindParentWithClass("villainActionStrip")
            if strip == nil or (strip.data.ownerCount or 0) <= 1 then return end
            gui.Tooltip{text = "Click to change Villain"}(element)
        end,
    }

    return gui.Panel{
        classes = {"villainActionStrip"},
        styles = { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(g_vaStripStyles) },
        -- A plain container that just sizes to its content; placement is handled by
        -- the parent container (see the monster-side strip container in the bar).
        flow = "vertical",
        width = "auto",
        height = "auto",

        -- Label row: "VILLAIN ACTIONS - Demon Chorogaunt" or with "(1/2)" suffix when multi.
        gui.Panel{
            classes = {"vaStripLabelRow"},
            headerLabel,
            gui.Label{ classes = {"vaStripSeparator"}, text = "-" },
            subHeaderLabel,
        },

        -- Drawer row: portrait on the left, then the 3 drawers.
        gui.Panel{
            classes = {"vaDrawerRow"},
            portraitPanel,
            drawer1, drawer2, drawer3,
        },

        monitorGame = VillainActionState.GetDocPath(),
        refreshGame = function(element)
            element:FireEvent("refresh")
        end,

        -- activeOwnerIndex selects which VA owner the strip currently shows
        -- when 2+ Leader/Solo with VAs are in the encounter (ownerCount is
        -- the size of that list, read by the portrait selector handlers).
        -- lastActiveTurn / lastActiveTurnRound / previousCurrentTurn /
        -- previousRound power the flash gating; anyFlashing lets think skip
        -- the pulse work when nothing is flashing. See the refresh and think
        -- handlers below for the state-machine.
        data = {
            activeOwnerIndex = 1,
            ownerCount = 0,
            anyFlashing = false,
            lastActiveTurn = nil,
            lastActiveTurnRound = nil,
            previousCurrentTurn = nil,
            previousRound = nil,
            themeListener = nil,
        },

        refresh = function(element)
            if not GameHud.DirectorUIVisible() then
                element:SetClass("collapsed", true)
                return
            end

            local owners = FindAllVillainActionOwnersInEncounter()
            element.data.ownerCount = #owners
            if #owners == 0 then
                element.data.anyFlashing = false
                element:SetClass("collapsed", true)
                return
            end

            -- Clamp activeOwnerIndex (creatures may have left the encounter).
            if element.data.activeOwnerIndex < 1 or element.data.activeOwnerIndex > #owners then
                element.data.activeOwnerIndex = 1
            end

            local owner = owners[element.data.activeOwnerIndex]
            local vaMap = GetVillainActionAbilities(owner)
            if vaMap == nil then
                element.data.anyFlashing = false
                element:SetClass("collapsed", true)
                return
            end

            element:SetClass("collapsed", false)

            -- Header text: append "(i/N)" when multiple VA owners exist so
            -- the cycle affordance is discoverable.
            if #owners > 1 then
                subHeaderLabel.text = string.format("%s (%d/%d)", owner.name or "", element.data.activeOwnerIndex, #owners)
            else
                subHeaderLabel.text = owner.name or ""
            end

            portraitPanel:FireEvent("refreshPortrait", owner, #owners > 1)

            -- Flash gating. Pulse only when ALL of:
            --   - it's between turns (currentTurn == false)
            --   - the per-round VA budget is unspent
            --   - a turn actually ended IN THE CURRENT ROUND (not a
            --     leftover from a previous round, e.g. just after NextRound)
            --   - the just-finished turn wasn't the VA owner's own
            --
            -- currentTurn is an initiative ID, NOT a charid. We compare
            -- against owner's initiative ID via InitiativeQueue.GetInitiativeId.
            local q = dmhub.initiativeQueue
            local currentTurn = q and q.currentTurn
            local currentRound = q and q.round
            local betweenTurns = (currentTurn == false)
            local justFinished = element.data.lastActiveTurn
            if currentTurn ~= false and currentTurn ~= nil then
                element.data.lastActiveTurn = currentTurn
                element.data.lastActiveTurnRound = currentRound
            end
            local ownerInitiativeId = InitiativeQueue.GetInitiativeId(owner)
            local selfTurnJustEnded = (justFinished ~= nil and ownerInitiativeId ~= nil and justFinished == ownerInitiativeId)
            local turnEndedThisRound = (justFinished ~= nil and element.data.lastActiveTurnRound == currentRound)
            local budgetAvailable = CharacterResource.GetVillainActions() > 0
            local stripCanFlash = betweenTurns and budgetAvailable and turnEndedThisRound and (not selfTurnJustEnded)

            -- Per-drawer flash: drawer must also be available (not consumed
            -- this encounter and the ability slot is actually filled).
            local function drawerShouldFlash(slot)
                local ab = vaMap[slot]
                if ab == nil then return false end
                if VillainActionState.HasUsed(owner.charid, slot) then return false end
                return stripCanFlash
            end

            local flash1 = drawerShouldFlash("Villain Action 1")
            local flash2 = drawerShouldFlash("Villain Action 2")
            local flash3 = drawerShouldFlash("Villain Action 3")
            element.data.anyFlashing = flash1 or flash2 or flash3

            drawer1:SetClass("flashing", flash1)
            drawer2:SetClass("flashing", flash2)
            drawer3:SetClass("flashing", flash3)

            drawer1:FireEvent("refreshVA", owner, vaMap["Villain Action 1"])
            drawer2:FireEvent("refreshVA", owner, vaMap["Villain Action 2"])
            drawer3:FireEvent("refreshVA", owner, vaMap["Villain Action 3"])
        end,

        -- Pulse driver + currentTurn change detector. Every 0.7s:
        --   1. Read currentTurn off the live queue; if it changed since the
        --      last tick, fire refresh so flash gating + self-suppression
        --      stay accurate. The shared-doc monitor alone doesn't fire on
        --      initiative changes, so this poll fills the gap.
        --   2. Toggle the "on" class on the subtree for the brightness pulse,
        --      but only when something is actually flashing (otherwise the
        --      subtree walk is wasted work).
        -- Players never have the strip, so bail immediately for them.
        thinkTime = 0.7,
        think = function(element)
            if not GameHud.DirectorUIVisible() then return end

            local q = dmhub.initiativeQueue
            local currentTurn = q and q.currentTurn
            local currentRound = q and q.round
            if currentTurn ~= element.data.previousCurrentTurn or currentRound ~= element.data.previousRound then
                element.data.previousCurrentTurn = currentTurn
                element.data.previousRound = currentRound
                element:FireEvent("refresh")
            end

            if element.data.anyFlashing then
                element:SetClassTree("on", not element:HasClass("on"))
            end
        end,

        create = function(element)
            -- Re-resolve themed styles when the user switches theme / scheme
            -- (MergeTokens captures a one-shot snapshot). Mirrors the action
            -- bar's live re-theming hookup.
            element.data.themeListener = ThemeEngine.OnThemeChanged(mod, function()
                if element.valid then
                    element.styles = { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(g_vaStripStyles) }
                end
            end)
            element:FireEvent("refresh")
        end,

        destroy = function(element)
            if element.data.themeListener ~= nil then
                element.data.themeListener:Deregister()
                element.data.themeListener = nil
            end
        end,
    }
end

-- A single reinforcement button. Reuses the villain-action drawer chrome
-- (vaDrawer / vaDrawerTitle / vaDrawerSummary classes) so reinforcements read as
-- the same family of buttons. Clicking deploys the wave; right-click dismisses it.
local function CreateReinforcementButton(info, wave)
    return gui.Panel{
        classes = {"vaDrawer", "available", "reinforcementButton"},
        data = { waveid = wave.id },

        gui.Label{
            classes = {"vaDrawerTitle"},
            fontSize = 12,
            minFontSize = 8,
            text = wave.name,
        },
        gui.Label{
            classes = {"vaDrawerSummary"},
            text = Encounter.WaveRoundText(wave),
        },

        hover = function(element)
            gui.Tooltip{
                text = string.format("Deploy %s (%s). Right-click to dismiss.", wave.name, Encounter.WaveRoundText(wave)),
            }(element)
        end,

        click = function(element)
            local q = info.initiativeQueue
            if q == nil then return end
            local liveEncounter = q:try_get("liveEncounter")
            if type(liveEncounter) ~= "table" then return end

            liveEncounter:DeployWave(wave.id, q)
            info.UploadInitiative()

            local strip = element:FindParentWithClass("reinforcementsStrip")
            if strip ~= nil then
                strip:FireEvent("refresh")
            end
        end,

        rightClick = function(element)
            element.popup = gui.ContextMenu{
                entries = {
                    {
                        text = "Dismiss",
                        click = function()
                            element.popup = nil
                            local q = info.initiativeQueue
                            if q == nil then return end
                            local liveEncounter = q:try_get("liveEncounter")
                            if type(liveEncounter) ~= "table" then return end

                            liveEncounter:MarkWaveDeployed(wave.id)
                            info.UploadInitiative()

                            local strip = element:FindParentWithClass("reinforcementsStrip")
                            if strip ~= nil then
                                strip:FireEvent("refresh")
                            end
                        end,
                    },
                },
            }
        end,
    }
end

-- Reinforcements strip: a DM-only band, mounted just below the villain action
-- strip, that surfaces a deploy button for each reinforcement wave whose arrival
-- round has been reached and that has not yet been deployed/dismissed. The set of
-- live waves lives on the initiative queue's LiveEncounter (see
-- Draw Steel Core Rules/LIVE_ENCOUNTER.md), so this polls the queue and rebuilds its
-- buttons only when the available set actually changes.
local function CreateReinforcementsStrip(self, info)
    local buttonsRow = gui.Panel{
        classes = {"vaDrawerRow"},
    }

    return gui.Panel{
        classes = {"reinforcementsStrip"},
        styles = { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(g_vaStripStyles) },
        -- A plain container that just sizes to its content; placement is handled by
        -- the parent container (see the monster-side strip container in the bar).
        flow = "vertical",
        width = "auto",
        height = "auto",

        gui.Panel{
            classes = {"vaStripLabelRow"},
            gui.Label{
                classes = {"vaStripHeader"},
                text = "REINFORCEMENTS",
            },
        },

        buttonsRow,

        data = {
            currentSignature = nil,
            themeListener = nil,
        },

        refresh = function(element)
            if not GameHud.DirectorUIVisible() then
                element:SetClass("collapsed", true)
                return
            end

            local q = info.initiativeQueue
            if q == nil or q.hidden then
                element:SetClass("collapsed", true)
                element.data.currentSignature = nil
                return
            end

            local liveEncounter = q:try_get("liveEncounter")
            if type(liveEncounter) ~= "table" then
                element:SetClass("collapsed", true)
                element.data.currentSignature = nil
                return
            end

            local available = liveEncounter:GetAvailableWaves(q.round or 0)
            if #available == 0 then
                element:SetClass("collapsed", true)
                element.data.currentSignature = nil
                buttonsRow.children = {}
                return
            end

            element:SetClass("collapsed", false)

            --Only rebuild the buttons when the available set changes; rebuilding
            --every poll would destroy event subscriptions and flicker.
            local sig = ""
            for _, wave in ipairs(available) do
                sig = string.format("%s%s|%s;", sig, wave.id, wave.name)
            end
            if sig == element.data.currentSignature then
                return
            end
            element.data.currentSignature = sig

            local buttons = {}
            for _, wave in ipairs(available) do
                buttons[#buttons + 1] = CreateReinforcementButton(info, wave)
            end
            buttonsRow.children = buttons
        end,

        thinkTime = 0.7,
        think = function(element)
            if not GameHud.DirectorUIVisible() then return end
            element:FireEvent("refresh")
        end,

        create = function(element)
            element.data.themeListener = ThemeEngine.OnThemeChanged(mod, function()
                if element.valid then
                    element.styles = { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(g_vaStripStyles) }
                end
            end)
            element:FireEvent("refresh")
        end,

        destroy = function(element)
            if element.data.themeListener ~= nil then
                element.data.themeListener:Deregister()
                element.data.themeListener = nil
            end
        end,
    }
end

-- A single scene-cue banner button. Reuses the villain-action drawer chrome
-- so cues read as the same family as reinforcements. Clicking opens the
-- cue's fire popup (description + optional one-tap group test + Mark Fired);
-- right-click dismisses without firing.
local function CreateCueButton(info, cue)
    local function MarkFiredAndRefresh(element)
        local q = info.initiativeQueue
        if q == nil then return end
        local liveEncounter = q:try_get("liveEncounter")
        if type(liveEncounter) ~= "table" then return end

        liveEncounter:MarkCueFired(cue.id)
        info.UploadInitiative()

        local strip = element:FindParentWithClass("cuesStrip")
        if strip ~= nil then
            strip:FireEvent("refresh")
        end
    end

    return gui.Panel{
        classes = {"vaDrawer", "available", "cueButton"},
        data = { cueid = cue.id },

        gui.Label{
            classes = {"vaDrawerTitle"},
            fontSize = 12,
            minFontSize = 8,
            text = cue.name,
        },
        gui.Label{
            classes = {"vaDrawerSummary"},
            text = Encounter.CueRoundText(cue),
        },

        hover = function(element)
            gui.Tooltip{
                text = string.format("Fire %s (%s). Right-click to dismiss.", cue.name, Encounter.CueRoundText(cue)),
            }(element)
        end,

        click = function(element)
            if element.popup ~= nil then
                element.popup = nil
                return
            end

            --count living heroes who have not yet acted this round, for the
            --"activations" step (mid-round collapses activate that many
            --monster groups). Mirrors CalculateMaliceGain's entry walk.
            local function CountHeroesYetToAct()
                local q = info.initiativeQueue
                if q == nil then return 0 end
                local count = 0
                local allTokens = dmhub.allTokens
                for k, v in pairs(q.entries) do
                    if q:IsEntryPlayer(k) and v.round <= q.round then
                        local tokens = q.GetTokensForInitiativeId(k, allTokens)
                        for _, tok in ipairs(tokens) do
                            if tok.properties:IsHero() and not tok.properties:IsDead() then
                                count = count + 1
                            end
                        end
                    end
                end
                return count
            end

            local function GroupTestButton(step)
                return gui.Button{
                    classes = {"sizeM"},
                    halign = "left",
                    text = step.title or "Roll the Group Test",
                    click = function()
                        LaunchablePanel.LaunchPanelByName("Request Rolls", {
                            title = step.title,
                            powerRollTable = PowerRollTable.Create{
                                tiers = step.tiers or {},
                            },
                            characteristics = step.characteristics or {},
                            skills = {},
                        })
                    end,
                }
            end

            --one step row: number + content. Manual steps get a checkbox the
            --Director can tick as they work down the list (visual only; the
            --popup is the worksheet, firing is what persists).
            local function StepRow(index, contentPanel)
                return gui.Panel{
                    flow = "horizontal",
                    width = "100%",
                    height = "auto",
                    tmargin = 6,

                    gui.Label{
                        classes = {"fgMuted", "bold"},
                        width = 22,
                        height = "auto",
                        fontSize = 13,
                        text = string.format("%d.", index),
                    },
                    contentPanel,
                }
            end

            local function StepLabel(text)
                return gui.Label{
                    classes = {"fg"},
                    width = "100%-22",
                    height = "auto",
                    fontSize = 13,
                    text = text,
                }
            end

            local children = {}

            children[#children + 1] = gui.Label{
                classes = {"fgStrong", "bold"},
                width = "100%",
                height = "auto",
                fontSize = 16,
                text = cue.name,
            }

            if cue.text ~= nil and cue.text ~= "" then
                children[#children + 1] = gui.Label{
                    classes = {"fg"},
                    width = "100%",
                    height = "auto",
                    fontSize = 13,
                    tmargin = 6,
                    text = cue.text,
                }
            end

            --steps walkthrough. The legacy single "check" field renders as a
            --lone grouptest step so older cues keep working.
            local steps = cue.steps
            if steps == nil and cue.check ~= nil then
                steps = { { type = "grouptest",
                    title = cue.check.title,
                    characteristics = cue.check.characteristics,
                    tiers = cue.check.tiers } }
            end

            for i, step in ipairs(steps or {}) do
                local content = nil
                if step.type == "note" then
                    content = StepLabel(step.text or "")
                elseif step.type == "activations" then
                    local n = CountHeroesYetToAct()
                    content = StepLabel(string.format("%s (heroes yet to act: %d)", step.text or "", n))
                elseif step.type == "grouptest" then
                    content = GroupTestButton(step)
                elseif step.type == "malice" then
                    local value = step.value or 0
                    content = gui.Panel{
                        flow = "vertical",
                        width = "100%-22",
                        height = "auto",
                        step.text ~= nil and StepLabel(step.text) or nil,
                        gui.Button{
                            classes = {"sizeM"},
                            halign = "left",
                            tmargin = 4,
                            text = string.format("Set Malice to %d", value),
                            click = function(btn)
                                CharacterResource.SetMalice(value, string.format("%s: Malice set to %d", cue.name, value))
                                btn.text = string.format("Malice set to %d", value)
                                btn.interactable = false
                            end,
                        },
                    }
                elseif step.type == "opendoc" then
                    content = gui.Button{
                        classes = {"sizeM"},
                        halign = "left",
                        text = step.text or "Open the page",
                        click = function()
                            local doc = (dmhub.GetTable(CustomDocument.tableName) or {})[step.docid]
                            if doc ~= nil then
                                doc:ShowDocument()
                            end
                        end,
                    }
                else
                    content = StepLabel(step.text or "")
                end
                children[#children + 1] = StepRow(i, content)
            end

            children[#children + 1] = gui.Button{
                classes = {"sizeM"},
                halign = "center",
                tmargin = 10,
                text = "Mark Fired",
                click = function()
                    element.popup = nil
                    MarkFiredAndRefresh(element)
                end,
            }

            element.popupsInheritStyles = true
            element.popup = gui.Panel{
                width = "auto",
                height = "auto",
                gui.Panel{
                    classes = {"bordered", "bg"},
                    flow = "vertical",
                    width = 420,
                    height = "auto",
                    borderBox = true,
                    pad = 10,
                    children = children,
                },
            }
        end,

        rightClick = function(element)
            element.popup = gui.ContextMenu{
                entries = {
                    {
                        text = "Dismiss",
                        click = function()
                            element.popup = nil
                            MarkFiredAndRefresh(element)
                        end,
                    },
                },
            }
        end,
    }
end

-- Cues strip: a DM-only band below the reinforcements strip that surfaces a
-- banner for each scene cue whose round has been reached and that has not yet
-- been fired/dismissed. Mirrors the reinforcements strip: polls the queue and
-- rebuilds its buttons only when the available set changes.
local function CreateCuesStrip(self, info)
    local buttonsRow = gui.Panel{
        classes = {"vaDrawerRow"},
    }

    return gui.Panel{
        classes = {"cuesStrip"},
        styles = { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(g_vaStripStyles) },
        flow = "vertical",
        width = "auto",
        height = "auto",

        gui.Panel{
            classes = {"vaStripLabelRow"},
            gui.Label{
                classes = {"vaStripHeader"},
                text = "CUES",
            },
        },

        buttonsRow,

        data = {
            currentSignature = nil,
            themeListener = nil,
        },

        refresh = function(element)
            if not GameHud.DirectorUIVisible() then
                element:SetClass("collapsed", true)
                return
            end

            local q = info.initiativeQueue
            if q == nil or q.hidden then
                element:SetClass("collapsed", true)
                element.data.currentSignature = nil
                return
            end

            local liveEncounter = q:try_get("liveEncounter")
            if type(liveEncounter) ~= "table" then
                element:SetClass("collapsed", true)
                element.data.currentSignature = nil
                return
            end

            local available = liveEncounter:GetAvailableCues(q.round or 0)
            if #available == 0 then
                element:SetClass("collapsed", true)
                element.data.currentSignature = nil
                buttonsRow.children = {}
                return
            end

            element:SetClass("collapsed", false)

            local sig = ""
            for _, cue in ipairs(available) do
                sig = string.format("%s%s|%s;", sig, cue.id, cue.name)
            end
            if sig == element.data.currentSignature then
                return
            end
            element.data.currentSignature = sig

            local buttons = {}
            for _, cue in ipairs(available) do
                buttons[#buttons + 1] = CreateCueButton(info, cue)
            end
            buttonsRow.children = buttons
        end,

        thinkTime = 0.7,
        think = function(element)
            if not GameHud.DirectorUIVisible() then return end
            element:FireEvent("refresh")
        end,

        create = function(element)
            element.data.themeListener = ThemeEngine.OnThemeChanged(mod, function()
                if element.valid then
                    element.styles = { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(g_vaStripStyles) }
                end
            end)
            element:FireEvent("refresh")
        end,

        destroy = function(element)
            if element.data.themeListener ~= nil then
                element.data.themeListener:Deregister()
                element.data.themeListener = nil
            end
        end,
    }
end

-- A single custom encounter-action button: a script-driven button the live
-- encounter carries (LiveEncounter.customButtons -- see LIVE_ENCOUNTER.md).
-- Clicking executes the button's command line via dmhub.Execute; one-shot
-- buttons (the default) remove themselves first so a slow interactive command
-- cannot be double-fired. Right-click dismisses without executing. Reuses the
-- villain-action drawer chrome so these read as the same family as
-- reinforcements and cues.
--
-- Buttons with a malice cost (button.malice > 0) show the action bar's malice
-- cost diamond overlapping the drawer's top edge; the strip's refresh hides
-- them entirely while the Director cannot afford the cost, and clicking spends
-- the malice (before running the command). Buttons with `confirm` set ask
-- Confirm / Cancel in a dialog before doing any of that.
local function CreateEncounterActionButton(info, button)
    local function RemoveAndRefresh(element)
        local q = info.initiativeQueue
        if q == nil then return end
        local liveEncounter = q:try_get("liveEncounter")
        if type(liveEncounter) ~= "table" then return end

        liveEncounter:RemoveCustomButton(button.id)
        info.UploadInitiative()

        local strip = element:FindParentWithClass("encounterActionsStrip")
        if strip ~= nil then
            strip:FireEvent("refresh")
        end
    end

    --Runs the button. It is looked up again here, so a confirmation answered
    --late still runs the current version, or nothing if the button is gone.
    local function Activate(element)
        local q = info.initiativeQueue
        if q == nil then return end
        local liveEncounter = q:try_get("liveEncounter")
        if type(liveEncounter) ~= "table" then return end

        local current = liveEncounter:GetCustomButton(button.id)
        if current == nil then return end

        --re-check affordability at click time (the strip hides
        --unaffordable malice buttons, but malice can change between
        --refreshes).
        local cost = tonumber(current.malice) or 0
        if cost > 0 and not CharacterResource.CanSpendMalice(cost) then
            return
        end

        if not current.sticky then
            liveEncounter:RemoveCustomButton(current.id)
            info.UploadInitiative()
        end

        if cost > 0 then
            CharacterResource.SpendMalice(cost, current.name or "Encounter action")
        end

        if current.command ~= nil and current.command ~= "" then
            dmhub.Execute(current.command)
        end

        --the strip may have rebuilt (and destroyed this button) while a
        --confirmation was open.
        if element.valid then
            local strip = element:FindParentWithClass("encounterActionsStrip")
            if strip ~= nil then
                strip:FireEvent("refresh")
            end
        end
    end

    local summaryLabel = nil
    if button.summary ~= nil and button.summary ~= "" then
        summaryLabel = gui.Label{
            classes = {"vaDrawerSummary"},
            text = button.summary,
        }
    end

    --Malice cost diamond: the same rotated-square + inner-diamond visual the
    --action bar's malice drawer uses (classes from Styles.ActionMenu), shrunk
    --to the compact vaDrawer scale and floated half above the top edge.
    local maliceDiamond = nil
    local maliceCost = tonumber(button.malice) or 0
    if maliceCost > 0 then
        maliceDiamond = gui.Panel{
            classes = {"costDiamond", "malice"},
            styles = { Styles.ActionMenu },
            floating = true,
            interactable = false,
            rotate = 135,
            width = 22,
            height = 22,
            halign = "center",
            valign = "top",
            hmargin = 0,
            vmargin = -9,
            bgcolor = "white",
            border = { x1 = 0, y1 = 2, x2 = 2, y2 = 0 },
            gradient = Styles.Ability.maliceDiamondGradient,

            gui.Panel{
                classes = {"costInnerDiamond", "malice"},
                interactable = false,

                gui.Label{
                    interactable = false,
                    text = string.format("%d", maliceCost),
                    rotate = -135,
                    width = "auto",
                    height = "auto",
                    halign = "center",
                    valign = "center",
                    textAlignment = "center",
                    fontSize = 12,
                    bold = true,
                    color = "white",
                },
            },
        }
    end

    return gui.Panel{
        classes = {"vaDrawer", "available", "encounterActionButton"},
        data = { buttonid = button.id },

        gui.Label{
            classes = {"vaDrawerTitle"},
            fontSize = 12,
            minFontSize = 8,
            text = button.name or "Action",
        },
        summaryLabel,
        maliceDiamond,

        hover = function(element)
            local text = button.tooltip
            if text == nil or text == "" then
                text = string.format("%s. Right-click to dismiss.", button.name or "Execute")
            end
            gui.Tooltip{ text = text }(element)
        end,

        click = function(element)
            local q = info.initiativeQueue
            if q == nil then return end
            local liveEncounter = q:try_get("liveEncounter")
            if type(liveEncounter) ~= "table" then return end
            local current = liveEncounter:GetCustomButton(button.id)
            if current == nil then return end

            --Opt-in (off by default): a button with `confirm` set asks first.
            --confirm = true asks "Are you sure?"; a string asks that instead.
            local question = current.confirm
            if question == true then
                question = "Are you sure?"
            end
            if type(question) ~= "string" or question == "" then
                Activate(element)
                return
            end
            GameHud.instance:ModalMessage{
                title = current.name or "Encounter Action",
                message = question,
                owner = element,
                width = 520,
                height = "auto",
                options = {
                    { text = "Confirm", execute = function() Activate(element) end },
                    { text = "Cancel" },
                },
            }
        end,

        rightClick = function(element)
            element.popup = gui.ContextMenu{
                entries = {
                    {
                        text = "Dismiss",
                        click = function()
                            element.popup = nil
                            RemoveAndRefresh(element)
                        end,
                    },
                },
            }
        end,
    }
end

-- Encounter Actions strip: a DM-only band below the cues strip that surfaces
-- the live encounter's script-driven custom buttons (see
-- LiveEncounter:GetCustomButtons and LIVE_ENCOUNTER.md). Mirrors the
-- reinforcements strip: polls the queue and rebuilds its buttons only when the
-- button set actually changes.
local function CreateEncounterActionsStrip(self, info)
    local buttonsRow = gui.Panel{
        classes = {"vaDrawerRow"},
    }

    return gui.Panel{
        classes = {"encounterActionsStrip"},
        styles = { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(g_vaStripStyles) },
        flow = "vertical",
        width = "auto",
        height = "auto",

        gui.Panel{
            classes = {"vaStripLabelRow"},
            gui.Label{
                classes = {"vaStripHeader"},
                text = "ENCOUNTER ACTIONS",
            },
        },

        buttonsRow,

        data = {
            currentSignature = nil,
            themeListener = nil,
        },

        refresh = function(element)
            if not GameHud.DirectorUIVisible() then
                element:SetClass("collapsed", true)
                return
            end

            local q = info.initiativeQueue
            if q == nil or q.hidden then
                element:SetClass("collapsed", true)
                element.data.currentSignature = nil
                return
            end

            local liveEncounter = q:try_get("liveEncounter")
            if type(liveEncounter) ~= "table" then
                element:SetClass("collapsed", true)
                element.data.currentSignature = nil
                return
            end

            --malice-cost buttons are only offered while the Director can
            --afford them; a button dropping in or out of the visible set
            --changes the signature, so affordability flips rebuild the strip.
            local buttons = {}
            for _, button in ipairs(liveEncounter:GetCustomButtons()) do
                local cost = tonumber(button.malice) or 0
                if cost <= 0 or CharacterResource.CanSpendMalice(cost) then
                    buttons[#buttons + 1] = button
                end
            end

            if #buttons == 0 then
                element:SetClass("collapsed", true)
                element.data.currentSignature = nil
                buttonsRow.children = {}
                return
            end

            element:SetClass("collapsed", false)

            local sig = ""
            for _, button in ipairs(buttons) do
                sig = string.format("%s%s|%s|%s|%s;", sig, button.id, button.name or "", button.summary or "", tostring(button.malice or ""))
            end
            if sig == element.data.currentSignature then
                return
            end
            element.data.currentSignature = sig

            local panels = {}
            for _, button in ipairs(buttons) do
                panels[#panels + 1] = CreateEncounterActionButton(info, button)
            end
            buttonsRow.children = panels
        end,

        thinkTime = 0.7,
        think = function(element)
            if not GameHud.DirectorUIVisible() then return end
            element:FireEvent("refresh")
        end,

        create = function(element)
            element.data.themeListener = ThemeEngine.OnThemeChanged(mod, function()
                if element.valid then
                    element.styles = { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(g_vaStripStyles) }
                end
            end)
            element:FireEvent("refresh")
        end,

        destroy = function(element)
            if element.data.themeListener ~= nil then
                element.data.themeListener:Deregister()
                element.data.themeListener = nil
            end
        end,
    }
end

-- Public hook: mount the cues strip outside the initiative bar (the Run
-- panel's Rail surfaces cue banners in its NOW zone). The shim info
-- resolves the initiative queue dynamically on every poll, mirroring
-- what the bar's own info table provides.
Cues = rawget(_G, "Cues") or {}

local g_railCueInfo = setmetatable({
    UploadInitiative = function()
        dmhub:UploadInitiativeQueue()
    end,
}, {
    __index = function(t, k)
        if k == "initiativeQueue" then
            return dmhub.initiativeQueue
        end
        return nil
    end,
})

function Cues.CreateRailStrip()
    return CreateCuesStrip(nil, g_railCueInfo)
end

-- Eye icon that toggles whether players can see the objective. Mirrors the character
-- sheet's privacyIcon: closed eye when hidden (director only), open eye ("shown"
-- class) when revealed to players. @fgStrong is resolved via MergeTokens.
local g_victoryIconStyles = {
    {
        selectors = {"objectiveVisibilityIcon"},
        valign = "center",
        width = 14,
        height = 14,
        hmargin = 6,
        bgimage = "ui-icons/eye-closed.png",
        bgcolor = "@fgStrong",
    },
    {
        selectors = {"objectiveVisibilityIcon", "hover"},
        brightness = 1.5,
    },
    {
        selectors = {"objectiveVisibilityIcon", "shown"},
        bgimage = "ui-icons/eye.png",
    },
    --marks an objective that has a custom rules document (hover shows it).
    {
        selectors = {"objectiveDocIcon"},
        valign = "center",
        width = 14,
        height = 14,
        lmargin = 6,
        bgimage = "phosphor/book-open.png",
        bgcolor = "@fgStrong",
    },
    {
        selectors = {"objectiveDocIcon", "hover"},
        brightness = 1.5,
    },
}

local OBJECTIVE_DOC_WIDTH = 420
local OBJECTIVE_DOC_MAX_HEIGHT = 560

--True when the objective strip has something to show for this live encounter:
--monsters to track, the "Destroy the Thing!" objective (which tracks objects,
--not monsters, so it can have no onset monsters at all), or an encounter
--script's victory/defeat condition or status (which need not involve monsters).
--Every EotW encounter has one: its card lists the map's zones even when there
--is nothing else to say.
--- @param liveEncounter LiveEncounter
--- @param status table the script status entries (LiveEncounter:GetScriptStatus)
--- @return boolean
local function EncounterHasObjective(liveEncounter, status)
    return IsEotwGame() or
        liveEncounter:try_get("onsetMonsterCount", 0) > 0 or
        (liveEncounter:try_get("victoryCondition") == "destroy_thing" and
         liveEncounter:try_get("onsetDestroyObjectCount", 0) > 0) or
        liveEncounter:ScriptVictoryText() ~= nil or
        liveEncounter:ScriptDefeatText() ~= nil or
        #status > 0
end

--The objective rules tip: in an EotW combat with an objective, the tip banner asks the player to hover the objective and
--a frame blinks around it until they do; there is no Dismiss. Hovering ends it
--for this app session; after three sessions it is learned for good (the Tip
--registry's sessions field). holdsMonsterAI: the Monster AI plays no monster
--turn while this client still has the tip to learn.
--Registered by direct insert so this file does not depend on GameHud.lua having
--loaded first; GameHud.lua keeps an existing Tip.registry.
local OBJECTIVE_TIP_ID = "eotw-objective-rules"
Tip.registry = Tip.registry or {}
Tip.registry[OBJECTIVE_TIP_ID] = {
    id = OBJECTIVE_TIP_ID,
    --above the first-session tips (camera 100): the monsters wait on this one.
    priority = 200,
    target = "all",
    sessions = 3,
    holdsMonsterAI = true,
    noDismiss = true,
    text = "Hover over the encounter objectives to see the encounter rules",
    eligible = function()
        if mod.unloaded or not IsEotwGame() then
            return false
        end
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            return false
        end
        --every EotW encounter has an objective card (ObjectiveUsesCard), with
        --or without a custom document.
        local liveEncounter = q:try_get("liveEncounter")
        if type(liveEncounter) ~= "table" then
            return false
        end
        return EncounterHasObjective(liveEncounter, liveEncounter:GetScriptStatus())
            and not liveEncounter:CheckVictory()
    end,
}

--True while the tip banner is showing the objective rules tip.
--- @return boolean
local function ObjectiveTipShowing()
    local gh = GameHud.instance
    if not gh then
        return false
    end
    local activeTipId = gh:try_get("activeTipId")
    --- @type Panel|nil
    local banner = gh:try_get("tipBanner")
    if activeTipId ~= OBJECTIVE_TIP_ID or banner == nil or not banner.valid then
        return false
    end
    return banner:HasClass("visible")
end

--The player hovered the objective: the tip is done for this session, whether
--or not the banner had come up yet.
local function CompleteObjectiveTip()
    if Tip.IsPending ~= nil and Tip.IsPending(OBJECTIVE_TIP_ID) then
        Tip.Clear(OBJECTIVE_TIP_ID)
    end
end

--True when the objective shows the full card (ObjectiveCardChildren) on
--hover and can be clicked to pin it: in every EotW encounter, and wherever
--the encounter links a custom objective document.
--- @param liveEncounter LiveEncounter
--- @return boolean
local function ObjectiveUsesCard(liveEncounter)
    return IsEotwGame() or liveEncounter:ObjectiveDocument() ~= nil
end

--The zone types players can see on the current map, or {} when the title bar
--(which owns the zone list) is not loaded.
--- @return {keywordid: string, name: string, color: string|nil, angleRadians: number|nil}[]
local function PlayerZoneTypes()
    local titleBar = rawget(_G, "CodexTitleBar")
    if titleBar == nil or titleBar.PlayerZoneTypesOnMap == nil then
        return {}
    end
    local result = {}
    pcall(function() result = titleBar.PlayerZoneTypesOnMap() end)
    return result
end

--The objective card's contents: the encounter's custom objective document
--(else the generated explanation of the victory condition), any live lines
--its scripts' objective functions supplied, and the zones players can see on
--the map. pinned: the clicked-open card, where each zone has a checkbox that
--keeps it shown on the map; otherwise a hover tooltip on a dark frame.
--- @param liveEncounter LiveEncounter
--- @param pinned boolean
--- @return Panel[]
local function ObjectiveCardChildren(liveEncounter, pinned)
    --- @type Panel[]
    local children = {}
    --tooltips sit on a fixed dark frame; the pinned card follows the theme.
    local textColor = cond(pinned, nil, "#f2ede1")
    local textClasses = cond(pinned, {"sizeS", "fgStrong"}, {"sizeS"})

    local doc = liveEncounter:ObjectiveDocument()
    if doc ~= nil then
        --the document as it reads. pcall: a document type's read panel is its
        --own code, and a card that fails should fall back to the lines alone.
        local readPanel = nil
        --typed loosely: the base CustomDocument:DisplayPanel takes no options,
        --but the document types an objective links (MarkdownDocument) do.
        local displayDoc = doc --[[@as any]]
        pcall(function()
            readPanel = displayDoc:DisplayPanel{
                width = "100%",
                height = "auto",
                vscroll = false,
                noninteractive = not pinned,
            }
        end)
        if readPanel ~= nil then
            local page = readPanel --[[@as Panel]]
            --sized to the document from its first layout, capped and clipped
            --for a long one. The engine places a tooltip once, at the size it
            --has then, so a box that resized afterwards would jump and leave a
            --gap. The pinned card scrolls a long document instead.
            children[#children + 1] = gui.Panel{
                width = "100%",
                height = "auto",
                maxHeight = OBJECTIVE_DOC_MAX_HEIGHT,
                valign = "top",
                bgimage = "panels/square.png",
                clip = true,
                clipHidden = true,
                vscroll = pinned,
                flow = "vertical",
                page,
            }
        end
    else
        children[#children + 1] = gui.Label{
            classes = textClasses,
            text = liveEncounter:GetObjectiveTooltip(),
            fontSize = 14,
            color = textColor,
            width = "100%",
            height = "auto",
            textWrap = true,
        }
    end

    for i, line in ipairs(liveEncounter:GetScriptObjectiveLines()) do
        children[#children + 1] = gui.Label{
            classes = textClasses,
            text = line,
            fontSize = 14,
            color = textColor,
            width = "100%",
            height = "auto",
            textWrap = true,
            --a gap between the document and the first live line.
            tmargin = cond(i == 1, 10, 2),
        }
    end

    local zoneTypes = PlayerZoneTypes()
    local titleBar = rawget(_G, "CodexTitleBar")
    if #zoneTypes > 0 and titleBar ~= nil and titleBar.CreateZoneRow ~= nil then
        children[#children + 1] = gui.Label{
            classes = cond(pinned, {"sizeXs", "fgMuted"}, {"sizeXs"}),
            text = "Zones",
            fontSize = 12,
            color = cond(pinned, nil, "#bdb6a6"),
            width = "100%",
            height = "auto",
            tmargin = 10,
            bmargin = 2,
        }
        for _, zoneType in ipairs(zoneTypes) do
            --each zone's rules sit under its row, so the card needs no hover.
            if pinned then
                children[#children + 1] = titleBar.CreateZoneRow(zoneType, { showRules = true })
            else
                children[#children + 1] = titleBar.CreateZoneRow(zoneType, { noCheck = true, textColor = textColor, rulesColor = "#bdb6a6", showRules = true })
            end
        end
    end

    return children
end

--Show the objective card (ObjectiveCardChildren) as element's tooltip.
--- @param element Panel
--- @param liveEncounter LiveEncounter
local function ShowObjectiveCardTooltip(element, liveEncounter)
    local children = ObjectiveCardChildren(liveEncounter, false)
    if #children == 0 then
        return
    end
    --clicking the objective pins this card, with checkboxes for the zones.
    children[#children + 1] = gui.Label{
        classes = {"sizeXs"},
        text = "Click to Configure",
        fontSize = 12,
        italics = true,
        color = "#bdb6a6",
        width = "100%",
        height = "auto",
        tmargin = 10,
    }

    local tooltip = gui.TooltipFrame(gui.Panel{
        flow = "vertical",
        width = OBJECTIVE_DOC_WIDTH,
        height = "auto",
        children = children,
    }, {
        interactable = false,
    })
    element.tooltip = tooltip
    tooltip:MakeNonInteractiveRecursive()
end

-- Boss bar styles: a wide Stamina bar shown below the combat tracker for a Solo
-- creature (see LiveEncounter:GetBossToken). The frame is a dark rounded slab; the fill
-- is a red gradient whose pixel width tracks the boss's current/maximum Stamina; the
-- name floats centered over both. Fixed red palette (not theme-driven) so the boss
-- always reads as a threat regardless of UI theme.
local g_bossBarWidth = 600
local g_bossBarStyles = {
    {
        selectors = {"bossBarFrame"},
        flow = "none",
        valign = "center",
        halign = "center",
        width = g_bossBarWidth,
        height = 30,
        bgimage = "panels/square.png",
        bgcolor = "#000000aa",
        cornerRadius = 4,
        borderWidth = 2,
        borderColor = "#000000bb",
    },
    {
        selectors = {"bossBarFill"},
        halign = "left",
        valign = "center",
        height = "100%",
        bgimage = "panels/square.png",
        bgcolor = "white",
        cornerRadius = 4,
        gradient = gui.Gradient{
            type = "linear",
            point_a = { x = 0, y = 0 },
            point_b = { x = 0, y = 1 },
            stops = {
                { position = 0, color = "#880000" },
                { position = 0.5, color = "#ff0000" },
                { position = 1, color = "#880000" },
            },
        },
    },
    {
        selectors = {"bossBarName"},
        width = "100%",
        height = "auto",
        halign = "center",
        valign = "center",
        textAlignment = "center",
        fontSize = 16,
        bold = true,
        color = "#FFFFFF",
    },
}

-- Encounter-script status rows under the objective (LiveEncounter:GetScriptStatus):
-- a title, a hover tooltip and an optional segmented clock countdown.
local g_scriptStatusStyles = {
    {
        selectors = {"scriptStatusTimer"},
        width = 20,
        height = 20,
        valign = "center",
        rmargin = 6,
        bgimage = "panels/square.png",
        bgcolor = "@accent",
        cornerRadius = 10,
        borderWidth = 1,
        borderColor = "@accent",
    },
}

--Conic gradients for the clock, cached by "remaining/total". Lit segments are
--white and spent ones dark grey; the panel's bgcolor tints both, so a spent
--segment is a dark shade of the clock's colour. Spent turns darken clockwise
--from twelve o'clock, like a clock hand sweeping round. The shader smooths the
--segment edges and draws the dividers between segments.
local g_timerGradients = {}

--- @param remaining integer
--- @param total integer
local function TimerGradient(remaining, total)
    local key = string.format("%d/%d", remaining, total)
    local cached = g_timerGradients[key]
    if cached ~= nil then
        return cached
    end
    local lit = "#ffffffff"
    local spent = "#2e2e2eff"
    local edge = 0.0005
    local stops = {}
    for i = 0, total - 1 do
        local color = (i >= total - remaining) and lit or spent
        stops[#stops + 1] = { position = i / total + edge, color = color }
        stops[#stops + 1] = { position = (i + 1) / total - edge, color = color }
    end
    local result = gui.Gradient{
        type = "conic",
        --clockwise from twelve o'clock (gradient y runs up: y = 1 is the top).
        point_a = { x = 0.5, y = 0.5 },
        point_b = { x = 0.5, y = 1 },
        stops = stops,
        dividers = (total > 1) and { count = total, width = 1.5, color = "#0b0f14" } or nil,
    }
    g_timerGradients[key] = result
    return result
end

--One status row: the clock (collapsed when the entry has no timer) and the title.
local function CreateScriptStatusRow()
    local timer = gui.Panel{
        classes = {"scriptStatusTimer"},
        interactable = false,
    }
    local title = gui.Label{
        classes = {"vaStripSubHeader"},
        interactable = false,
        text = "",
    }
    return gui.Panel{
        classes = {"vaStripLabelRow"},
        data = { tooltip = nil },
        timer,
        title,
        setStatus = function(element, entry)
            element.data.tooltip = entry.tooltip
            title.text = entry.title
            local t = entry.timer
            timer:SetClass("collapsed", t == nil)
            if t == nil then
                return
            end
            timer.selfStyle.gradient = TimerGradient(t.remaining, t.total)
            --nil falls back to the theme accent in g_scriptStatusStyles.
            timer.selfStyle.bgcolor = t.color
            timer.selfStyle.borderColor = t.color
        end,
        hover = function(element)
            if element.data.tooltip ~= nil then
                gui.Tooltip{ text = element.data.tooltip }(element)
            end
        end,
    }
end

-- Award Victory strip: a band on the player side, analogous to the Reinforcements
-- strip on the monster side and sharing its drawer styling. While the encounter is in
-- progress it shows a short "Objective: Defeat X/Y monsters to win" label (full
-- reasoning in a hover tooltip) with an eye icon to reveal it to players; once the
-- configured victory condition is met (LiveEncounter:CheckVictory) the director's view
-- swaps to a "VICTORY" header + "Award Victory" button. Polls the queue like the
-- other strips. The objective is director-only until revealed via the eye icon.
--
-- When an attached encounter script declares a defeat condition, a second
-- "Defeat: ..." line shows beneath the objective (revealed to players by the same
-- eye icon). Once the defeat check passes (LiveEncounter:CheckDefeat) the
-- director's view swaps to a "DEFEAT" header + "Declare Defeat" button, which
-- (after a confirm) announces the outcome in chat and ends combat.
local function CreateAwardVictoryStrip(self, info)
    local function strFor()
        return { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(g_vaStripStyles), ThemeEngine.MergeTokens(g_victoryIconStyles), ThemeEngine.MergeTokens(g_scriptStatusStyles) }
    end

    local awardButton = gui.Panel{
        classes = {"vaDrawer", "available", "awardVictoryButton"},

        gui.Label{
            classes = {"vaDrawerTitle"},
            fontSize = 12,
            minFontSize = 8,
            valign = "center",
            text = "Award Victory",
        },

        hover = function(element)
            gui.Tooltip{ text = "The victory condition has been met. Click to award victory." }(element)
        end,

        click = function(element)
            local q = info.initiativeQueue
            local liveEncounter = q and q:try_get("liveEncounter")
            if type(liveEncounter) ~= "table" then return end
            --Flip the networked victory flag. Every client polls the live encounter and
            --switches into the victory state: the initiative bar hides and the
            --full-screen victory screen (DSVictoryScreen) takes over.
            liveEncounter.victoryAwarded = true
            info.UploadInitiative()
            local strip = element:FindParentWithClass("awardVictoryStrip")
            if strip ~= nil then
                strip:FireEvent("refresh")
            end
        end,
    }

    --The objective rules tip (OBJECTIVE_TIP_ID): while the tip banner shows it,
    --a frame blinks around the objective row. The strip's refresh turns it on
    --and off; a hover turns it off at once.
    local tipActive = false
    local objectiveTipFrame = gui.Panel{
        classes = {"collapsed"},
        floating = true,
        interactable = false,
        --sized in pixels from the row in think: a percentage on a floating
        --child of an auto-sized row does not measure against the row.
        width = 1,
        height = 1,
        halign = "center",
        valign = "center",
        bgimage = "panels/square.png",
        bgcolor = "#00000000",
        border = 2,
        borderColor = "#ffffffff",
        cornerRadius = 4,
        opacity = 0,
        --selfStyle is write-mostly: keep the last opacity written in data and
        --only write when it changes.
        data = { opacity = 0, w = 0, h = 0 },
        thinkTime = 0.05,
        think = function(element)
            local row = element.parent
            if row ~= nil and row.valid then
                local w = math.floor((row.renderedWidth or 0) + 6)
                local h = math.floor((row.renderedHeight or 0) + 6)
                if w ~= element.data.w or h ~= element.data.h then
                    element.data.w = w
                    element.data.h = h
                    element.selfStyle.width = w
                    element.selfStyle.height = h
                end
            end
            --the same pulse as the EotW feature-unlock blink.
            local alpha = 0.2 + 0.8 * ((math.sin(dmhub.Time() * 2 * math.pi / 0.9) + 1) / 2)
            if math.abs(alpha - element.data.opacity) > 0.01 then
                element.data.opacity = alpha
                element.selfStyle.opacity = alpha
            end
        end,
    }

    local function SetObjectiveTip(active)
        if active == tipActive then return end
        tipActive = active
        objectiveTipFrame:SetClass("collapsed", not active)
    end

    --- @return LiveEncounter|nil
    local function CurrentLiveEncounter()
        local q = info.initiativeQueue
        local liveEncounter = q and q:try_get("liveEncounter")
        if type(liveEncounter) ~= "table" then return nil end
        return liveEncounter
    end

    --The objective's tooltip: the full card (custom document or generated
    --explanation, plus the map's zones) in EotW or when a document is linked,
    --else the generated explanation alone.
    local function ShowObjectiveTooltip(element)
        local liveEncounter = CurrentLiveEncounter()
        if liveEncounter == nil then return end
        if ObjectiveUsesCard(liveEncounter) then
            CompleteObjectiveTip()
            SetObjectiveTip(false)
            ShowObjectiveCardTooltip(element, liveEncounter)
            return
        end
        gui.Tooltip{ text = liveEncounter:GetObjectiveTooltip() }(element)
    end

    --While the objective is hovered, every zone players can see is drawn on
    --the map (a preview on top of their own choices; nothing is saved).
    local previewing = false
    local function StopZonePreview()
        if not previewing then return end
        previewing = false
        local markup = rawget(_G, "MapMarkup")
        if markup ~= nil and markup.SetZoneOverlayPreview ~= nil then
            markup.SetZoneOverlayPreview(nil)
        end
    end
    local function StartZonePreview()
        local markup = rawget(_G, "MapMarkup")
        if markup == nil or markup.SetZoneOverlayPreview == nil then return end
        local ids = {}
        for _, zoneType in ipairs(PlayerZoneTypes()) do
            ids[#ids + 1] = zoneType.keywordid
        end
        previewing = true
        markup.SetZoneOverlayPreview(ids)
    end

    --Clicking the objective pins its card under the strip until its X is
    --clicked; there the zones have checkboxes that keep them shown on the map
    --(the same mapoverlay:shownzones choices as the title bar's map menu).
    --pinnedKey is the pinned encounter's onsetTimestamp, so a pin never
    --carries over into the next fight; pinnedSignature tells when the card's
    --contents changed and it must be rebuilt.
    local pinnedKey = nil
    local pinnedSignature = nil
    --- @type Panel
    local pinnedCard

    local function Unpin()
        pinnedKey = nil
        pinnedSignature = nil
        pinnedCard:SetClass("collapsed", true)
        pinnedCard.children = {}
    end

    --What the pinned card shows, as a string: rebuilt only when this changes,
    --so a scrolled document or a hovered checkbox is not torn down every tick.
    --- @param liveEncounter LiveEncounter
    --- @return string
    local function PinnedSignature(liveEncounter)
        local parts = {}
        if liveEncounter:ObjectiveDocument() ~= nil then
            parts[#parts + 1] = "doc:" .. tostring(liveEncounter:try_get("objectiveDocId", ""))
        else
            parts[#parts + 1] = liveEncounter:GetObjectiveTooltip()
        end
        for _, line in ipairs(liveEncounter:GetScriptObjectiveLines()) do
            parts[#parts + 1] = line
        end
        for _, zoneType in ipairs(PlayerZoneTypes()) do
            parts[#parts + 1] = "zone:" .. tostring(zoneType.keywordid) .. "=" .. tostring(zoneType.name)
        end
        return table.concat(parts, "\n")
    end

    --- @param liveEncounter LiveEncounter
    local function RefreshPinnedCard(liveEncounter)
        local signature = PinnedSignature(liveEncounter)
        if signature == pinnedSignature then return end
        pinnedSignature = signature
        --the whole child list is replaced (not a slot's children): a late
        --child added to an empty slot panel is never laid out.
        pinnedCard.children = {
            --room for the X, which floats in the top right corner.
            gui.Panel{
                width = "100%",
                height = 14,
            },
            gui.Button{
                classes = {"closeButton", "sizeXs"},
                halign = "right",
                valign = "top",
                floating = true,
                click = function(element)
                    Unpin()
                end,
            },
            gui.Panel{
                flow = "vertical",
                width = "100%",
                height = "auto",
                children = ObjectiveCardChildren(liveEncounter, true),
            },
        }
    end

    --- @param liveEncounter LiveEncounter
    local function Pin(liveEncounter)
        pinnedKey = liveEncounter:try_get("onsetTimestamp", 0)
        pinnedSignature = nil
        StopZonePreview()
        CompleteObjectiveTip()
        SetObjectiveTip(false)
        RefreshPinnedCard(liveEncounter)
        pinnedCard:SetClass("collapsed", false)
        --place it now rather than on its first think, so it never shows a
        --frame on top of the rows.
        pinnedCard:FireEvent("think")
    end

    --Floating, so opening it never widens the strip: the strip sizes to its
    --rows, and a wider strip would move them. think keeps it just below the
    --strip's rows, whose height changes as they update.
    pinnedCard = gui.Panel{
        classes = {"bg", "collapsed"},
        floating = true,
        cornerRadius = 10,
        width = OBJECTIVE_DOC_WIDTH + 24,
        height = "auto",
        pad = 12,
        borderBox = true,
        halign = "center",
        valign = "top",
        flow = "vertical",
        data = { y = 0 },
        thinkTime = 0.05,
        think = function(element)
            local strip = element.parent
            if strip == nil or not strip.valid then return end
            local y = math.floor((strip.renderedHeight or 0) + 4)
            if y ~= element.data.y then
                element.data.y = y
                element.selfStyle.y = y
            end
        end,
    }

    -- Shown while the encounter is in progress: the current objective + progress.
    -- Not interactable: the row (objectivePanel) takes the hover and the click.
    local objectiveLabel = gui.Label{
        classes = {"vaStripSubHeader"},
        text = "Objective:",
        interactable = false,
    }

    -- Book icon: shown when the objective has a card to read (ObjectiveUsesCard).
    local objectiveDocIcon = gui.Panel{
        classes = {"objectiveDocIcon", "collapsed"},
        interactable = false,
    }

    -- Shown beneath the objective when an attached encounter script declares a
    -- defeat condition: "Defeat: <live progress text>".
    local defeatLabel = gui.Label{
        classes = {"vaStripSubHeader"},
        text = "Defeat:",
        hover = function(element)
            local q = info.initiativeQueue
            local liveEncounter = q and q:try_get("liveEncounter")
            if type(liveEncounter) ~= "table" then return end
            local tip = liveEncounter:GetDefeatTooltip()
            if tip == nil then return end
            gui.Tooltip{ text = tip }(element)
        end,
    }

    local defeatRow = gui.Panel{
        classes = {"vaStripLabelRow"},
        defeatLabel,
    }

    -- Rules and countdowns the encounter's scripts report (a script
    -- definition's status function), one row per entry.
    local statusRows = {}
    local statusPanel = gui.Panel{
        flow = "vertical",
        width = "auto",
        height = "auto",
        halign = "left",
    }

    local function RefreshStatus(entries)
        for i, entry in ipairs(entries) do
            local row = statusRows[i]
            if row == nil then
                row = CreateScriptStatusRow()
                statusRows[i] = row
                statusPanel:AddChild(row)
            end
            row:SetClass("collapsed", false)
            row:FireEvent("setStatus", entry)
        end
        for i = #entries + 1, #statusRows do
            statusRows[i]:SetClass("collapsed", true)
        end
        statusPanel:SetClass("collapsed", #entries == 0)
    end

    -- Eye icon: director-only; toggles objectiveVisible on the live encounter so the
    -- objective also shows on the players' bars.
    local visibilityIcon = gui.Panel{
        classes = {"objectiveVisibilityIcon"},
        swallowPress = true,
        hover = function(element)
            gui.Tooltip{ text = "Toggle whether players can see this objective." }(element)
        end,
        press = function(element)
            local q = info.initiativeQueue
            local liveEncounter = q and q:try_get("liveEncounter")
            if type(liveEncounter) ~= "table" then return end
            liveEncounter.objectiveVisible = not liveEncounter:try_get("objectiveVisible", false)
            info.UploadInitiative()
            local strip = element:FindParentWithClass("awardVictoryStrip")
            if strip ~= nil then
                strip:FireEvent("refresh")
            end
        end,
    }

    local objectivePanel = gui.Panel{
        classes = {"vaStripLabelRow"},
        objectiveLabel,
        objectiveDocIcon,
        visibilityIcon,
        objectiveTipFrame,

        hover = function(element)
            local liveEncounter = CurrentLiveEncounter()
            --pinned: the card is already open below.
            if liveEncounter == nil or pinnedKey ~= nil then return end
            ShowObjectiveTooltip(element)
            if ObjectiveUsesCard(liveEncounter) then
                StartZonePreview()
            end
        end,

        dehover = function(element)
            StopZonePreview()
        end,

        click = function(element)
            --the Director's eye icon sits in this row and has its own press.
            if visibilityIcon:HasClass("hover") then return end
            local liveEncounter = CurrentLiveEncounter()
            if liveEncounter == nil or not ObjectiveUsesCard(liveEncounter) then return end
            if pinnedKey ~= nil then
                Unpin()
                return
            end
            element.tooltip = nil
            Pin(liveEncounter)
        end,
    }

    -- Shown to the director once victory is achieved.
    local victoryPanel = gui.Panel{
        flow = "vertical",
        width = "auto",
        height = "auto",
        halign = "left",

        gui.Panel{
            classes = {"vaStripLabelRow"},
            gui.Label{
                classes = {"vaStripHeader"},
                text = "VICTORY",
            },
        },

        gui.Panel{
            classes = {"vaDrawerRow"},
            awardButton,
        },
    }

    -- Shown to the director once a script-set defeat condition is met. Declaring
    -- defeat announces the outcome in chat and flips the networked defeatAwarded
    -- flag, so the full-screen DEFEAT screen (DSVictoryScreen in defeat mode)
    -- takes over on every client; combat actually ends when the director presses
    -- Proceed there.
    local declareDefeatButton = gui.Panel{
        classes = {"vaDrawer", "available", "awardVictoryButton"},

        gui.Label{
            classes = {"vaDrawerTitle"},
            fontSize = 12,
            minFontSize = 8,
            valign = "center",
            text = "Declare Defeat",
        },

        hover = function(element)
            gui.Tooltip{ text = "The defeat condition has been met. Click to declare defeat." }(element)
        end,

        click = function(element)
            local q = info.initiativeQueue
            local liveEncounter = q and q:try_get("liveEncounter")
            if type(liveEncounter) ~= "table" then return end
            local defeatText = liveEncounter:ScriptDefeatText()
            GameHud.instance:ModalMessage{
                title = "Declare Defeat",
                message = "Declare the encounter lost? This announces the outcome and shows the defeat screen to everyone.",
                options = {
                    {
                        text = "Declare Defeat",
                        execute = function()
                            if defeatText ~= nil then
                                pcall(function() chat.Send(string.format("The encounter ends in defeat: %s", defeatText)) end)
                            else
                                pcall(function() chat.Send("The encounter ends in defeat.") end)
                            end
                            liveEncounter.defeatAwarded = true
                            info.UploadInitiative()
                        end,
                    },
                    {
                        text = "Cancel",
                        execute = function()
                        end,
                    },
                },
            }
        end,
    }

    local defeatPanel = gui.Panel{
        flow = "vertical",
        width = "auto",
        height = "auto",
        halign = "left",

        gui.Panel{
            classes = {"vaStripLabelRow"},
            gui.Label{
                classes = {"vaStripHeader"},
                text = "DEFEAT",
            },
        },

        gui.Panel{
            classes = {"vaDrawerRow"},
            declareDefeatButton,
        },
    }

    local function RefreshStrip(element)
        local q = info.initiativeQueue
        if q == nil or q.hidden then
            element:SetClass("collapsed", true)
            return
        end

        local liveEncounter = q:try_get("liveEncounter")
        if type(liveEncounter) ~= "table" then
            element:SetClass("collapsed", true)
            return
        end
        local status = liveEncounter:GetScriptStatus()
        if not EncounterHasObjective(liveEncounter, status) then
            element:SetClass("collapsed", true)
            return
        end

        local isDM = GameHud.DirectorUIVisible()
        --EotW has no Director to reveal the objective, so players always see it.
        local eotw = IsEotwGame()
        local visible = eotw or liveEncounter:try_get("objectiveVisible", false)
        local won = liveEncounter:CheckVictory()
        local lost = (not won) and liveEncounter:CheckDefeat()
        local defeatText = liveEncounter:GetDefeatText()
        objectiveDocIcon:SetClass("collapsed", not ObjectiveUsesCard(liveEncounter))
        local tipShowing = ObjectiveTipShowing()

        if not isDM then
            --players only ever see the objective/defeat labels, and only when
            --revealed and not yet won.
            if not visible or won then
                element:SetClass("collapsed", true)
                return
            end
            element:SetClass("collapsed", false)
            objectivePanel:SetClass("collapsed", false)
            SetObjectiveTip(tipShowing)
            defeatRow:SetClass("collapsed", defeatText == nil)
            RefreshStatus(status)
            victoryPanel:SetClass("collapsed", true)
            defeatPanel:SetClass("collapsed", true)
            visibilityIcon:SetClass("collapsed", true)
            objectiveLabel.text = liveEncounter:GetObjectiveText()
            if defeatText ~= nil then
                defeatLabel.text = defeatText
            end
            return
        end

        --director view. Victory wins a tie; the defeat header replaces the
        --defeat progress line while the objective stays visible above it.
        element:SetClass("collapsed", false)
        objectivePanel:SetClass("collapsed", won)
        SetObjectiveTip(tipShowing and not won)
        defeatRow:SetClass("collapsed", won or lost or defeatText == nil)
        RefreshStatus(won and {} or status)
        victoryPanel:SetClass("collapsed", not won)
        defeatPanel:SetClass("collapsed", not lost or won)
        visibilityIcon:SetClass("collapsed", won or eotw)
        visibilityIcon:SetClass("shown", visible)
        if not won then
            objectiveLabel.text = liveEncounter:GetObjectiveText()
            if defeatText ~= nil then
                defeatLabel.text = defeatText
            end
        end
    end

    --After each refresh: a pin ends when its objective goes away or the next
    --fight starts, and a zone preview ends if the row lost its hover without a
    --dehover (collapsed or rebuilt under the mouse).
    local function AfterRefresh(element)
        local liveEncounter = CurrentLiveEncounter()
        local shown = liveEncounter ~= nil and not element:HasClass("collapsed")
            and not objectivePanel:HasClass("collapsed")
        if pinnedKey ~= nil then
            if (not shown) or liveEncounter == nil
                or liveEncounter:try_get("onsetTimestamp", 0) ~= pinnedKey
                or not ObjectiveUsesCard(liveEncounter) then
                Unpin()
            else
                RefreshPinnedCard(liveEncounter)
            end
        end
        if previewing and ((not shown) or not objectivePanel:HasClass("hover")) then
            StopZonePreview()
        end
    end

    return gui.Panel{
        classes = {"awardVictoryStrip"},
        styles = strFor(),
        -- A plain container that just sizes to its content; placement is handled by
        -- the parent container (see the player-side strip container in the bar).
        flow = "vertical",
        width = "auto",
        height = "auto",

        objectivePanel,
        defeatRow,
        statusPanel,
        victoryPanel,
        defeatPanel,
        pinnedCard,

        data = { themeListener = nil },

        refresh = function(element)
            RefreshStrip(element)
            AfterRefresh(element)
        end,

        thinkTime = 0.7,
        think = function(element)
            element:FireEvent("refresh")
        end,

        create = function(element)
            element.data.themeListener = ThemeEngine.OnThemeChanged(mod, function()
                if element.valid then
                    element.styles = strFor()
                end
            end)
            element:FireEvent("refresh")
        end,

        destroy = function(element)
            StopZonePreview()
            if element.data.themeListener ~= nil then
                element.data.themeListener:Deregister()
                element.data.themeListener = nil
            end
        end,
    }
end

--Director-side kill switch for the boss bar. Players are governed by the eye icon.
local displayBossBarSetting = setting{
    id = "displaybossbar",
    description = "Display Boss Bar",
    help = "Show the Solo/Leader Stamina bar below the combat tracker on the Director's screen.",
    editor = "check",
    default = true,
    storage = "preference",
    section = "general",
    classes = {"dmonly"},
}

-- Boss bar: a wide Stamina bar shown centered below the combat tracker whenever the
-- live encounter designates a Solo "boss" creature (LiveEncounter:GetBossToken). The
-- fill width tracks the boss's current Stamina; an eye icon to its right (director-only)
-- toggles whether players see it, mirroring the objective strip. Director-only until
-- revealed; polls the queue like the other strips so it appears/updates without an
-- explicit refresh trigger.
local function CreateBossBarStrip(self, info)
    local function strFor()
        return { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(g_bossBarStyles), ThemeEngine.MergeTokens(g_victoryIconStyles) }
    end

    --Stamina fill. Width is set in pixels and eased toward the target as Stamina
    --changes. Monitors the boss token so a hit updates the bar promptly; the strip's
    --poll also re-fires it as a fallback.
    local fill = gui.Panel{
        classes = {"bossBarFill"},
        width = g_bossBarWidth,
        interactable = false,
        blocksGameInteraction = false,
        data = { tokenid = nil },
        refreshGame = function(element)
            element:FireEvent("refreshFill")
        end,
        refreshFill = function(element)
            local tokenid = element.data.tokenid
            if tokenid == nil then return end
            local token = dmhub.GetTokenById(tokenid)
            if token == nil or token.properties == nil then return end
            local maxhp = token.properties:MaxHitpoints()
            local frac = 0
            if maxhp > 0 then
                frac = token.properties:CurrentHitpoints() / maxhp
            end
            if frac < 0 then frac = 0 end
            if frac > 1 then frac = 1 end
            TransitionStyle(element, 0.35, { width = math.floor(g_bossBarWidth * frac) })
        end,
    }

    local nameLabel = gui.Label{
        classes = {"bossBarName"},
        interactable = false,
        blocksGameInteraction = false,
        text = "",
    }

    local frame = gui.Panel{
        classes = {"bossBarFrame"},
        interactable = false,
        blocksGameInteraction = false,
        fill,
        nameLabel,
    }

    --Eye icon: director-only; toggles bossBarVisible on the live encounter so the boss
    --bar also shows on the players' bars.
    local visibilityIcon = gui.Panel{
        classes = {"objectiveVisibilityIcon"},
        swallowPress = true,
        hover = function(element)
            gui.Tooltip{ text = "Toggle whether players can see the boss bar." }(element)
        end,
        press = function(element)
            local q = info.initiativeQueue
            local liveEncounter = q and q:try_get("liveEncounter")
            if type(liveEncounter) ~= "table" then return end
            liveEncounter.bossBarVisible = not liveEncounter:try_get("bossBarVisible", false)
            info.UploadInitiative()
            local strip = element:FindParentWithClass("bossBarStrip")
            if strip ~= nil then
                strip:FireEvent("refresh")
            end
        end,
    }

    return gui.Panel{
        classes = {"bossBarStrip"},
        styles = strFor(),
        floating = true,
        flow = "horizontal",
        width = "auto",
        height = "auto",
        halign = "center",
        valign = "top",
        --below the cards and the center round-tracker bubble (which extends to ~146px),
        --with extra clearance so it doesn't overlap the villain action panel.
        y = 182,

        frame,
        visibilityIcon,

        data = { themeListener = nil },

        refresh = function(element)
            local q = info.initiativeQueue
            if q == nil or q.hidden then
                element:SetClass("collapsed", true)
                return
            end

            local liveEncounter = q:try_get("liveEncounter")
            if type(liveEncounter) ~= "table" or liveEncounter:GetAwardedOutcome() ~= nil then
                element:SetClass("collapsed", true)
                return
            end

            local bossToken = liveEncounter:GetBossToken()
            if bossToken == nil then
                element:SetClass("collapsed", true)
                return
            end

            local isDM = GameHud.DirectorUIVisible()
            local visible = liveEncounter:try_get("bossBarVisible", false)

            if isDM and not displayBossBarSetting:Get() then
                element:SetClass("collapsed", true)
                return
            end

            --players only see the bar once it has been revealed. With no Director
            --(e.g. Encounter of the Week) nobody can press the eye, so show it outright.
            if not isDM and not visible and not dmhub.directorlessPlay then
                element:SetClass("collapsed", true)
                return
            end

            element:SetClass("collapsed", false)
            visibilityIcon:SetClass("collapsed", not isDM)
            visibilityIcon:SetClass("shown", visible)

            nameLabel.text = Encounter.GetBossTokenName(bossToken)

            if fill.data.tokenid ~= bossToken.charid then
                fill.data.tokenid = bossToken.charid
                fill.monitorGame = bossToken.monitorPath
            end
            fill:FireEvent("refreshFill")
        end,

        thinkTime = 0.7,
        think = function(element)
            element:FireEvent("refresh")
        end,

        create = function(element)
            element.data.themeListener = ThemeEngine.OnThemeChanged(mod, function()
                if element.valid then
                    element.styles = strFor()
                end
            end)
            element:FireEvent("refresh")
        end,

        destroy = function(element)
            if element.data.themeListener ~= nil then
                element.data.themeListener:Deregister()
                element.data.themeListener = nil
            end
        end,
    }
end

--Create the initiative bar.
--   self: the GameHud object
--   info: the dmhub info object which gives us access to important game information. Some parameters we use here:
--      info.initiativeQueue: this is the initiative queue data. See initiative-queue.lua for the definition of this object. It is
--                            networked between systems.
--      info.UploadInitiative(): Whenever we change info.initiativeQueue we must call this to ensure that initiativeQueue gets networked.
--      info.tokens: This contains a table of tokens currently in the game. We scan this to check that we can see tokens and should show their initiative.
--      info.selectedOrPrimaryTokens: This contains a table of tokens that are selected, which we use to choose which tokens to roll dice for.
function GameHud.CreateInitiativeBar(self, info)

	self.initiativeInterface = info

	local mainInitiativeBar = nil
	local choiceInitiativeBar = nil
	local respiteBar = nil

	choiceInitiativeBar = self:CreateInitiativeBarChoicePanel(info)
	self.choiceInitiativeBar = choiceInitiativeBar

	respiteBar = self:CreateRespiteBar(info)
	self.respiteBar = respiteBar

    local resetTurnButton = nil

    if GameHud.DirectorUIVisible() then
        --Combat settings button: visible whenever the initiative bar is up. Click
        --opens a dropdown that includes "Revert Turn" (when a checkpoint exists),
        --plus the menu items that used to live behind the bubble's right-click.
        --It rides along with the game-mode readout in the title bar's status
        --area, as an ordinary child in that row -- it used to float off the
        --right edge of the label back when the readout sat over the map.
        resetTurnButton = gui.Panel {
            bgimage = "panels/hud/gear.png",
            bgcolor = "#ffffffaa",
            valign = "center",
            width = 24,
            height = 24,
            classes = {"unavailable"},

            data = {
                checkpointReason = "Revert Turn",
                checkpointReasonTurn = nil,
            },

            styles = {
                {
                    selectors = {"hover"},
                    brightness = 2,
                    bgcolor = "white",
                    transitionTime = 0.2,
                },
                {
                    selectors = {"unavailable"},
                    opacity = 0,
                },
            },

            thinkTime = 0.1,
            think = function(element)
                local q = dmhub.initiativeQueue
                if q == nil or q.hidden then
                    --Combat is over -- hide the button entirely.
                    element:SetClass("unavailable", true)
                    return
                end
                --Combat is active -- show the settings button.
                element:SetClass("unavailable", false)

                --Keep the pre-turn snapshot that Revert Turn restores. It must be taken
                --between turns: mid-turn would miss the turn selection itself and
                --anything done in the turn's first frame.
                if q:ChoosingTurn() then
                    TurnCheckpoint.TrackBetweenTurns(q)
                    element.data.checkpointReason = "Revert Turn"
                    element.data.checkpointReasonTurn = nil
                else
                    --Mid-turn: q.currentTurn is now set, so we can build a label
                    --like "Revert to start of <Name>'s turn" for the dropdown.
                    if element.data.checkpointReasonTurn ~= q.currentTurn then
                        element.data.checkpointReasonTurn = q.currentTurn
                        local tokens = self:GetTokensForInitiativeId(info, q.currentTurn)
                        table.sort(tokens, function(a,b)
                            return creature.ScoreTokenImportance(a) < creature.ScoreTokenImportance(b)
                        end)
                        if #tokens > 0 then
                            element.data.checkpointReason = string.format("Revert to start of %s's turn", creature.GetTokenDescription(tokens[1]))
                        else
                            element.data.checkpointReason = "Revert Turn"
                        end
                    end
                end
            end,

            hover = function(element)
                gui.Tooltip("Combat Settings")(element)
            end,

            press = function(element)
                local q = dmhub.initiativeQueue
                if q == nil or q.hidden then return end
                if not CanControlInitiative() then return end

                local entries = {}

                --Revert Turn -- only when there is a snapshot from just before this turn.
                local checkpoint = TurnCheckpoint.ForCurrentTurn(q)
                if checkpoint ~= nil and TurnCheckpoint.RevertAllowed() then
                    entries[#entries+1] = {
                        text = element.data.checkpointReason,
                        click = function()
                            element.popup = nil
                            TurnCheckpoint.Revert(checkpoint)
                        end,
                    }
                end

                --Switch to the other side's turn (only when both sides still have entries).
                if q:BothSidesHaveUnmovedEntries() then
                    entries[#entries+1] = {
                        text = cond(q.playersTurn, "Switch to Monster Turn", "Switch to Player Turn"),
                        click = function()
                            element.popup = nil
                            q.playersTurn = not q.playersTurn
                            dmhub:UploadInitiativeQueue()
                        end,
                    }
                end

                --Set which side goes first each round.
                local playersGoFirst = q.playersGoFirst
                entries[#entries+1] = {
                    text = cond(playersGoFirst, "Set Monsters to Go First Each Round", "Set Players to Go First Each Round"),
                    click = function()
                        element.popup = nil
                        q.playersGoFirst = not playersGoFirst
                        dmhub:UploadInitiativeQueue()
                    end,
                }

                --Skip to Next Round -- if a turn is in progress, end it first.
                entries[#entries+1] = {
                    text = "Skip to Next Round",
                    click = function()
                        element.popup = nil
                        local nextRound = function()
                            q:NextRound()
                            GameHud.instance:NewRound()
                            dmhub:UploadInitiativeQueue()
                        end
                        if not q:ChoosingTurn() then
                            GameHud.instance:NextInitiative(function() end)
                            dmhub.Schedule(0.3, nextRound)
                        else
                            nextRound()
                        end
                    end,
                }

                --Award Victory / Declare Defeat -- manually flip the networked
                --outcome flags so the full-screen outcome screen takes over. The
                --automatic strips only appear once a configured condition is met;
                --these let the director settle the encounter at any point during
                --combat. Hidden once an outcome has already been awarded.
                local liveEncounter = q:try_get("liveEncounter")
                if type(liveEncounter) == "table" and liveEncounter:GetAwardedOutcome() == nil then
                    entries[#entries+1] = {
                        text = "Award Victory",
                        click = function()
                            element.popup = nil
                            liveEncounter.victoryAwarded = true
                            dmhub:UploadInitiativeQueue()
                        end,
                    }
                    entries[#entries+1] = {
                        text = "Declare Defeat",
                        click = function()
                            element.popup = nil
                            liveEncounter.defeatAwarded = true
                            dmhub:UploadInitiativeQueue()
                        end,
                    }
                end

                --End Combat.
                entries[#entries+1] = {
                    text = "End Combat",
                    click = function()
                        element.popup = nil
                        PromptEndCombat()
                    end,
                }

                element.popup = gui.ContextMenu{entries = entries}
            end,
        }
    end

	local addCharacters
	local addMonsters

	--True exactly when ShowGameModeMenu will do something: you can control
	--initiative, and combat is not currently running. The readout uses this to
	--decide whether to present itself as a clickable menu item.
	local function GameModeMenuAvailable()
		return CanControlInitiative() and (info.initiativeQueue == nil or info.initiativeQueue.hidden)
	end

	--Opens the game-mode menu (Exploration / Combat / Downtime / Respite ...).
	--Shared by the bar itself and by the game-mode label, which now lives in
	--the title bar's status area rather than over the map -- the label is the
	--only thing in the bar that was ever hit-testable, so without this the
	--menu would have moved out of reach along with it.
	--
	--anchorPanel = true drops the menu under the element and flush with its
	--left edge, the way the title bar's own File/Edit/View menus drop -- this
	--is CreateCodexMenuItem's recipe verbatim (it needs the element to carry
	--popupPositioning = 'panel'). The map-overlay initiative bubble is not a
	--menu strip item, so it keeps the plain cursor-anchored popup.
	local function ShowGameModeMenu(element, anchorPanel)
		if not GameModeMenuAvailable() then
			return
		end
		local entries = {}
		for i=1,#InitiativeQueue.GameModes do
			local mod = InitiativeQueue.GameModes[i]
			entries[#entries+1] = {
				text = mod.text,
				click = function()
					element.popup = nil

					--The Respite is being rebuilt as a wizard of its own, so
					--this entry raises that window instead of putting the game
					--into respite mode. Setting the mode is deliberately left
					--undone here for now: GameHud:BeginRespiteMode() below is
					--what did it and is untouched, so the wizard can drive it
					--once it owns the whole flow.
					if mod.id == "respite" then
						local respite = rawget(_G, "RSPConstants")
						if respite ~= nil then
							LaunchablePanel.LaunchPanelByName(respite.panelName)
						end
						return
					end

					--Combat runs the Game menu's "Draw Steel!" path verbatim: rollinitiative only
					--opens the setup dialog while the queue is hidden, so we must not clear it first.
					if mod.hasinitiative then
						Commands.rollinitiative()
						return
					end

					UploadDayNightInfo()
					if info.initiativeQueue == nil then
						info.initiativeQueue = InitiativeQueue.Create()
					end
					--Combat returned above, so every mode reaching here is one without
					--initiative and wants its queue kept out of sight.
					info.initiativeQueue.gameMode = mod.id
					info.initiativeQueue.hidden = not mod.hasinitiative
					info.UploadInitiative()

				end,
			}
		end

		if anchorPanel then
			element.popup = gui.Panel{
				width = "auto",
				height = "auto",
				halign = "right",
				valign = "bottom",
				gui.ContextMenu{
					width = 300,
					x = -element.renderedWidth,
					entries = entries,
					click = function()
						element.popup = nil
					end,
				},
			}
			return
		end

		element.popup = gui.ContextMenu{
			entries = entries,
		}
	end

	--The game-mode / round readout. Built here because its click menu and the
	--combat-settings gear anchored to it need this file's helpers, but mounted
	--into the title bar's status area (left of the map name) further down --
	--it used to float over the top of the map behind a dark blurred plate.
	local gameModePanel = gui.Panel{
		halign = "left",
		valign = "center",
		width = "auto",
		height = "100%",
		flow = "horizontal",

		--The readout is a title-bar menu item like File/Edit/View beside it:
		--the "menuItem" class supplies the invisible-at-rest plate plus the
		--inverted (@fg) hover fill, and the inner "menuLabel" flips its text to
		--@bg on parent:hover. Structure has to match that pattern -- the fill
		--and the click live on the wrapper, the label is interactable = false
		--so the hover lands on the wrapper rather than on the text.
		gui.Panel{
			classes = {"menuItem"},
			popupPositioning = 'panel',
			width = "auto",
			height = "100%",
			valign = "center",
			flow = "horizontal",
			--Inline (not left to the menuItem style) so the readout does not
			--shift sideways on the frames where the class is dropped below.
			hpad = 8,

			click = function(element)
				ShowGameModeMenu(element, true)
			end,

			gui.Label{
				classes = {"menuLabel"},
				minFontSize = 10,
				--menuLabel is 16 for the main menu strip; the status cluster
				--this sits in runs at the default 14, so match the neighbours.
				fontSize = 14,
				width = "auto",
				maxWidth = 260,
				height = "100%",
				valign = "center",
				textAlignment = "left",
				textWrap = false,
				textOverflow = "ellipsis",
				interactable = false,
				text = "",

				--The title bar is outside the hud's refresh cascade, so this cannot
				--ride on `refresh` the way it did over the map. The queue document
				--monitor does the real work; the slow think is just a backstop for
				--state the monitor does not cover (map switches carry their own
				--queue), and it only touches .text when the string actually changed.
				monitorGame = "/initiativeQueue",
				create = function(element)
					element:FireEvent("refreshGame")
				end,
				thinkTime = 0.5,
				think = function(element)
					element:FireEvent("refreshGame")
				end,
				refreshGame = function(element)
					local text
					local queue = dmhub.initiativeQueue
					if queue == nil then
						text = "Exploration"
					elseif queue.hidden then
						text = queue:GameModeInfo().text
					else
						text = string.format('Round %d', queue.round)
						local liveEncounter = queue:try_get("liveEncounter")
						if type(liveEncounter) == "table" then
							local name = liveEncounter:GetName()
							if name ~= nil and name ~= "" then
								text = string.format('%s - %s', name, text)
							end
						end
					end

					if element.text ~= text then
						element.text = text
					end

					--Only advertise the hover affordance when the menu would
					--actually open: ShowGameModeMenu bails out for players who
					--cannot control initiative, and during a visible combat.
					--Dropping "menuItem" also drops the wrapper's bgimage, so
					--it stops being a raycast target at the same time.
					if element.parent ~= nil then
						element.parent:SetClass("menuItem", GameModeMenuAvailable())
					end
				end,
			},
		},

		--The combat-settings gear travels with the readout. In its old home it
		--floated off the label's right edge; here it is just the next thing in
		--the row. Out of combat it goes to opacity 0 rather than collapsing --
		--its own think handler is what clears the "unavailable" class, and a
		--collapsed panel stops thinking, so collapsing would be a one-way trip.
		--The reserved 24px also stops the bar from reflowing when combat starts.
		resetTurnButton,
	}

	--Guarded: the title bar module owns the mount point, and rawget keeps this
	--from erroring if the codex is ever loaded without it.
	local titleBar = rawget(_G, "CodexTitleBar")
	if titleBar ~= nil and titleBar.MountInitiativeStatusPanel ~= nil then
		titleBar.MountInitiativeStatusPanel(gameModePanel)
	end

	--The parent / top-level initiative bar.
	return gui.Panel({
		floating = true,
		selfStyle = {
			valign = 'top',
			halign = 'center',
		},

		className = 'initiative-panel',
        height = 200,
        width = 500,
        tmargin = 0,

		styles = {
			{
				width = 600,
				height = 120,
				bgcolor = 'white',
			},
			{
				selectors = {'initiative-panel'},
				inherit_selectors = true,
				bgcolor = 'black',
			},
			{
				selectors = { 'initiative-panel', 'no-initiative' },
				--y = -300,
				transitionTime = 0,
			},

			--make it so the close button on child panels are on the right, unless
			--the panel is on the left side of the carousel in which case it goes on the left.
			{
				selectors = {'close-button'},
				priority = 5,
				halign = "right",
			},

			{
				selectors = {'close-button', 'parent:hadTurn'},
				priority = 5,
				halign = "left",
			},

			{
				selectors = {'initiativeArrow'},
				bgimage = "panels/initiative-arrow.png",
				bgcolor = "white",
				y = -40,
				width = 63,
				height = 45,
				valign = "top",
				opacity = 0,
				hidden = 1,
			},
			{
				selectors = {'initiativeArrow', 'parent:turn'},
				y = 10,
				transitionTime = 0,
				opacity = 1,
				hidden = 0,
			},

			{
				selectors = {"initiativeEntryPanel"},
				height = 72,
				width = tostring(CardWidthPercent) .. "% height",
				valign = 'center',
				halign = 'center',
				flow = 'none',
			},

			{
				selectors = {"initiativeEntryPanel", "turn"},
                transitionTime = 0,
			},

			{
				selectors = {"initiativeEntryBackground"},
				width = "100%",
				height = "100%",
				valign = "center",
				halign = "center",
				borderWidth = 0,
			},

			{
				selectors = {"initiativeEntryBorder"},
				bgcolor = "clear",
				width = "100%",
				height = "100%",
				border = 2,
				borderColor = Styles.textColor,
				opacity = 1,
			},

			{
				selectors = {"initiativeEntryBorder", "parent:turn"},
				brightness = 2.0,
				transitionTime = 0,
			},

			{
				selectors = {"initiativeEntryBorder", "parent:hadTurn"},
				brightness = 0.3,
				transitionTime = 0,
			},
			{
				selectors = {"initiativeEntryBorder", "parent:selected"},
                borderColor = "yellow",
				transitionTime = 0,
			},

		},

		events = {

			refresh = function(element)
				--detect if we are using initiative. If we aren't, then hide the initiative bar completely for players
				--and simply show a slither of it for the DM so they can click on it to activate initiative.
				element:SetClass('no-initiative', info.initiativeQueue == nil or info.initiativeQueue.hidden)
			end,

			click = function(element)
				ShowGameModeMenu(element)
			end,
		},

		children = {
			--background shadow
			--[[gui.Panel{
				id = "initiativeShadow",
				interactable = false,
				bgimage = 'panels/initiative/shadow.png',
				width = "160%",
				height = 400,
				valign = "top",
				halign = "center",
			},]]



			mainInitiativeBar,
			choiceInitiativeBar,
			respiteBar,
			TurnRewind.CreateUndoListener(),
		},
	})
end

function GameHud.CreateInitiativeBarChoicePanel(self, info)

	local choicePanel

	--Gradients for the thin underline bar beneath each card. Blue for unmoved heroes,
	--red for unmoved enemies, gray (via the shared grayscaleGradient) for cards that
	--have already taken their turn. Colors match the player/enemy bubble accents.
	local heroBarGradient = gui.Gradient{
		point_a = {x = 0, y = 0},
		point_b = {x = 1, y = 0},
		stops = {
			{position = 0,   color = "#0a4d8a"},
			{position = 0.5, color = "#1194FF"},
			{position = 1,   color = "#0a4d8a"},
		},
	}
	local enemyBarGradient = gui.Gradient{
		point_a = {x = 0, y = 0},
		point_b = {x = 1, y = 0},
		stops = {
			{position = 0,   color = "#7a0f26"},
			{position = 0.5, color = "#DE1E47"},
			{position = 1,   color = "#7a0f26"},
		},
	}

	--anthem data.
	local m_anthemEventInstance = nil
	local m_anthemTokenId = nil
	local m_anthemDuckActive = false

	--Audio event log (chunk L): reach Audio.lua's logger via rawget since module load
	--order between the two files is not guaranteed. Anthem playback is per-client local
	--audio (this recompute runs on every client), so the logger's own dmhub.isDM gate
	--is what keeps this to a single DM-posted chat line rather than one per client.
	local function AudioLog() return rawget(_G, "g_drawSteelAudioLog") end

	--Tracks whether the current anthem has been announced in the log but not yet ended,
	--so an end line fires exactly ONCE regardless of how the anthem stops: a turn change,
	--a time-limited natural expiry (detected in the think poll below), or its token being
	--deleted. Guards against double-logging across those paths.
	local m_anthemLogged = false
	local function LogAnthemStart(name, ducked)
		local L = AudioLog()
		if L ~= nil then L.AnthemStart(name, ducked) end
		m_anthemLogged = true
	end
	local function LogAnthemEnd()
		if not m_anthemLogged then return end
		m_anthemLogged = false
		local L = AudioLog()
		if L ~= nil then L.AnthemEnd() end
	end

	--Speaker icon shown in the top right of the center card while the active
	--creature's anthem is playing. Created alongside the center container below.
	local anthemIcon

	local UpdateAnthemIcon = function()
		if anthemIcon ~= nil and anthemIcon.valid then
			anthemIcon:SetClass("hidden", m_anthemEventInstance == nil or not m_anthemEventInstance.playing)
		end
	end

	local StopAnthem = function()
		if m_anthemDuckActive then
			audio.ReleaseDuck("music")
			m_anthemDuckActive = false
		end
		if m_anthemEventInstance ~= nil then
			m_anthemEventInstance:Stop()
			m_anthemEventInstance = nil
			m_anthemTokenId = nil

			choicePanel.monitorGame = nil
		end
		g_drawSteelAnthemState.tokenid = nil
		g_drawSteelAnthemState.duckActive = false
		UpdateAnthemIcon()
	end

	local entries = {}

	local CreateContainer = function(playerside)
		local m_label = gui.Label{

			styles = {
				{
					color = Styles.textColor,
				},
				{
					selectors = {"inactive"},
					color = "#666666",
				},
				{
					selectors = {"inactive", "hover"},
					color = "#ffffff",
				},
			},

			press = function(element)
				if element:HasClass("inactive") and CanRearrangeInitiative() then
					info.initiativeQueue.playersTurn = not info.initiativeQueue.playersTurn
					info.UploadInitiative()
				end
			end,

			bgimage = "panels/square.png",
			bgcolor = "#000000bb",
			cornerRadius = 6,
			pad = 2,
			fontSize = 16,
			width = "auto",
			height = "auto",
			text = cond(playerside, "Player's Turn", "Monster's Turn"),
		}

		local m_wonInitiativeIndicator = gui.Panel{
			bgimage = "panels/initiative/initiative-icon2.png",
			bgcolor = "white",
			width = 16,
			height = 16,
			halign = "left",
			valign = "center",
			hmargin = 6,
			linger = function(element)
				gui.Tooltip(string.format("%s %s Initiative", cond(playerside, "Players", "Monsters"), cond(info.initiativeQueue.playersGoFirst == playerside, "Won", "Lost")))(element)
			end,

			press = function(element)
				if CanRearrangeInitiative() and (not element:HasClass("won")) then
					info.initiativeQueue.playersGoFirst = playerside
					info.UploadInitiative()

					element.tooltip = nil
				end
			end,

			styles = {
				{
					selectors = {"won"},
					brightness = 2.0,
				},
				{
					selectors = {"~won"},
					brightness = 0.2,
				},
				{
					selectors = {"~won", "hover"},
					brightness = 0.6,
				},
			}
		}

		--Underline bar: one per side, floating below the cards. Holds two segments
		--(gray for hadTurn, colored for unmoved) with a small spacer between them
		--mirroring the gap between cards. Widths set in refresh. Each segment owns
		--a floating label that only appears when this side is the one choosing.
		local m_hadTurnLabel = gui.Label{
			classes = {"initiativeBarLabel", "hadTurn"},
			floating = true,
			halign = "center",
			valign = "bottom",
			y = 16,
			fontSize = 12,
			width = "auto",
			height = "auto",
			textAlignment = "center",
			text = "Already Moved",
		}
		local m_unmovedLabel = gui.Label{
			classes = {"initiativeBarLabel", "unmoved", cond(playerside, "player", "monster")},
			floating = true,
			halign = "center",
			valign = "bottom",
			y = 16,
			fontSize = 12,
			width = "auto",
			height = "auto",
			textAlignment = "center",
			--Director overview P2-b: for the Director the monster-side label
			--is an action ("Select All" - field test: "Ready Monsters" did
			--not read as clickable); players and the hero side keep the
			--plain status wording.
			text = cond(playerside, "Ready Heroes", cond(dmhub.isDM, "Select All", "Ready Monsters")),

			--Director overview P2-b (DIRECTOR_ENCOUNTER_OVERVIEW_DESIGN.md,
			--Decision 39): on the monster side, the Director can click this
			--label to select every ready monster on the map at once - the
			--multi-selection the "Unique Abilities" overview reads. Selection
			--only; it never claims a turn or opens the folder.
			hover = function(element)
				if playerside or not dmhub.isDM then
					return
				end
				gui.Tooltip("Click to select every ready monster on the map")(element)
			end,
			press = function(element)
				if playerside or not dmhub.isDM then
					return
				end
				local selectAll = rawget(_G, "DrawSteelActionBar")
				if selectAll == nil or selectAll.SelectReadyMonsters == nil then
					return
				end
				--Snapshot the selection so a SECOND click (selection already
				--the ready set) opens the Unique Abilities menu instead -
				--saves the trip to the bottom of the screen.
				local before = {}
				local beforeCount = 0
				for _, tok in ipairs(dmhub.selectedTokens or {}) do
					before[tok.charid] = true
					beforeCount = beforeCount + 1
				end
				selectAll.SelectReadyMonsters()
				local same = true
				local afterCount = 0
				for _, tok in ipairs(dmhub.selectedTokens or {}) do
					afterCount = afterCount + 1
					if not before[tok.charid] then
						same = false
					end
				end
				if same and afterCount == beforeCount and afterCount > 0
					and selectAll.OpenUniqueMenu ~= nil then
					selectAll.OpenUniqueMenu()
				end
			end,
		}
		local m_hadTurnSegment = gui.Panel{
			classes = {"initiativeBarSegment", "hadTurn"},
			height = "100%",
			width = 0,
			m_hadTurnLabel,
		}
		local m_unmovedSegment = gui.Panel{
			classes = {"initiativeBarSegment", "unmoved", cond(playerside, "player", "monster")},
			height = "100%",
			width = 0,
			m_unmovedLabel,
		}
		local m_segmentSpacer = gui.Panel{
			classes = {"initiativeBarSpacer"},
			height = "100%",
			width = 0,
			bgcolor = "clear",
		}
		local m_bar = gui.Panel{
			classes = {"initiativeBar"},
			floating = true,
			halign = cond(playerside, "right", "left"),
			valign = "bottom",
			y = 0,
			height = 5,
			width = "auto",
			flow = "horizontal",
			children = (playerside
				and {m_hadTurnSegment, m_segmentSpacer, m_unmovedSegment}
				or {m_unmovedSegment, m_segmentSpacer, m_hadTurnSegment}),
		}

		--Notebook button in the monster container's upper-left corner: opens
		--the Encounter Wrangler window (Director only, and only when the
		--"dev:encounterwrangler" flag is on; see EncounterWrangler.lua).
		--A construction-time floating child: the refresh handler must re-include
		--it (via data.wranglerButton) whenever it reassigns .children, the same
		--contract m_bar and the label panel rely on.
		local m_wranglerButton = nil
		if not playerside then
			m_wranglerButton = gui.Panel{
				classes = {"initiativeWranglerButton", "hidden"},
				styles = {
					{
						selectors = {"initiativeWranglerButton"},
						bgcolor = "#ffffffcc",
					},
					{
						selectors = {"initiativeWranglerButton", "hover"},
						bgcolor = "white",
						transitionTime = 0.1,
					},
					{
						selectors = {"initiativeWranglerButton", "press"},
						bgcolor = "#ffffff88",
					},
				},
				floating = true,
				halign = "left",
				valign = "top",
				--negative x floats it just OUTSIDE the container's left edge,
				--in the gap beside the leftmost card, so it never overlaps
				--card art (floating children are not clipped by the parent).
				x = -28,
				y = 4,
				width = 24,
				height = 24,
				bgimage = "phosphor/notebook.png",
				swallowPress = true,
				linger = function(element)
					gui.Tooltip("Encounter Wrangler")(element)
				end,
				press = function(element)
					local wrangler = rawget(_G, "EncounterWrangler")
					if wrangler ~= nil then
						wrangler.Open()
					end
				end,
			}
		end

		local containerPanel = gui.Panel{
			styles = {
				{
					selectors = {"initiativeEntryContainer"},
					bgcolor = "clear",
				},
				{
					selectors = {"initiativeEntryContainer", "drag-target"},
					bgcolor = "#ffffff22",
					borderWidth = 2,
					borderColor = "white",
				},
				{
					selectors = {"initiativeEntryContainer", "drag-target-hover"},
					bgcolor = "#ffffff44",
					borderColor = "yellow",
				},
			},
			dragTarget = true,
			classes = {"initiativeEntryContainer"},
            bgimage = true,
			halign = cond(playerside, "left", "right"),
			width = 480,
			height = 80,
			flow = "horizontal",
			data = {
				player = playerside,
				label = m_label,
				wonInitiativeIndicator = m_wonInitiativeIndicator,
				bar = m_bar,
				hadTurnSegment = m_hadTurnSegment,
				unmovedSegment = m_unmovedSegment,
				segmentSpacer = m_segmentSpacer,
				hadTurnLabel = m_hadTurnLabel,
				unmovedLabel = m_unmovedLabel,
				wranglerButton = m_wranglerButton,
			},

			gui.Panel{
				floating = true,
				flow = "horizontal",
				height = "auto",
				width = "auto",
				halign = "center",
				valign = "bottom",
				y = 32,
				m_wonInitiativeIndicator,
				m_label,

				classes = "hidden",
			},

			--The bar is attached here at construction so its segments/labels aren't
			--orphaned before the first refresh. The refresh handler does NOT include
			--m_bar when it reassigns .children -- it relies on the construction-time
			--attachment to keep the bar alive without re-attach churn.
			m_bar,
		}

		--Attached after construction rather than positionally: it is nil on
		--the player side, and a nil in a positional constructor truncates
		--the child list after it.
		if m_wranglerButton ~= nil then
			containerPanel:AddChild(m_wranglerButton)
		end

		return containerPanel
	end

    
	local playerContainer = CreateContainer(true)
	local monsterContainer = CreateContainer(false)

	--Radial gradients used to tint the center slot's background based on whose
	--turn it currently is. Bright accent at the middle, dark at the edge.
	--Radial gradients must be plain tables with type = "radial" -- gui.Gradient{}
	--is for linear gradients and would silently drop the type field.
	local heroCenterGradient = gui.Gradient{
		type = "radial",
		point_a = {x = 2.0, y = 0.5},
		point_b = {x = 0.0, y = 0.7},
		stops = {
			{position = 0,   color = "#1194FF"},
			{position = 0.6, color = "#0a3b66"},
			{position = 1,   color = "#04101c"},
		},
	}
	local enemyCenterGradient = gui.Gradient{
		type = "radial",
		point_a = {x = 2.0, y = 0.5},
		point_b = {x = 0.0, y = 0.7},
		stops = {
			{position = 0,   color = "#DE1E47"},
			{position = 0.6, color = "#5c0a1d"},
			{position = 1,   color = "#1c0309"},
		},
	}

	--Scaled-up slot for the currently active turn card. Sits in the middle, over the bubble.
	--Always present: when no turn is chosen the slot is empty and acts as a drop target
	--so a card can be dragged in to claim that turn.
	--Prompt shown inside the empty center slot while we're choosing the next turn.
	--Tells the user where to drop a card; side ("Hero"/"Monster") is set in refresh.
	local centerPromptLabel = gui.Label{
		classes = {"initiativeCenterPrompt"},
		floating = true,
		halign = "center",
		valign = "center",
		width = "85%",
		height = "auto",
		fontSize = 14,
		bold = true,
		color = "#ffffff80",
		textAlignment = "center",
		textWrap = true,
		text = "Drag Hero Here",
	}

	--Speaker icon in the top right of the center card, shown while the active
	--creature's anthem is playing (see UpdateAnthemIcon above). Appended last
	--to centerChildren in refresh so it draws above the card.
	--The icon is a white speaker over a slightly larger black copy of the same
	--image, which reads as an outline and keeps it visible over any card art.
	anthemIcon = gui.Panel{
		classes = {"initiativeAnthemIcon", "hidden"},
		floating = true,
		halign = "right",
		valign = "top",
		hmargin = 3,
		vmargin = 3,
		width = 20,
		height = 20,
		flow = "none",
		bgimage = true,
		bgcolor = "clear",
		linger = function(element)
			local text = "Playing anthem"
			if m_anthemTokenId ~= nil then
				local tok = dmhub.GetTokenById(m_anthemTokenId)
				if tok ~= nil and tok.name ~= nil and tok.name ~= "" then
					text = string.format("Playing %s's anthem", tok.name)
				end
			end
			gui.Tooltip(text .. "\n(click to adjust volume for yourself)")(element)
		end,

		--Click to adjust this token's anthem volume, locally only. The slider
		--edits a per-client multiplier (anthemLocalVolumes) on top of the
		--anthemVolume the token's owner set, so each user can quiet a specific
		--creature's anthem without affecting anyone else.
		press = function(element)
			if element.popup ~= nil then
				element.popup = nil
				return
			end
			local charid = m_anthemTokenId
			if charid == nil then
				return
			end

			local tok = dmhub.GetTokenById(charid)
			local name = (tok ~= nil and tok.name ~= nil and tok.name ~= "") and tok.name or "Anthem"

			element.popupPositioning = "panel"
			element.popup = gui.TooltipFrame(
				gui.Panel{
					styles = {
						Styles.Default,
						--The default slider track uses a theme token that is
						--nearly invisible on this dark popup; force a red
						--track and a brighter red fill so it reads clearly.
						{
							selectors = {"sliderNotch"},
							bgimage = true,
							bgcolor = "#a01010",
							width = "100%",
							halign = "center",
						},
						{
							selectors = {"sliderFill"},
							bgimage = true,
							bgcolor = "#ff4040",
							height = 4,
						},
					},
					pad = 8,
					width = "auto",
					height = "auto",
					flow = "vertical",
					halign = "center",
					valign = "top",

					gui.Label{
						text = string.format("%s's Anthem Volume (just for you)", name),
						fontSize = 14,
						width = "auto",
						height = "auto",
						halign = "center",
						color = Styles.textColor,
					},

					gui.Slider{
						width = 180,
						height = 20,
						vmargin = 6,
						halign = "center",
						sliderWidth = 140,
						notchHeight = 4,
						labelFormat = "percent",
						minValue = 0,
						maxValue = 1,
						value = GetLocalAnthemVolume(charid),

						--live preview while dragging.
						change = function(slider)
							if m_anthemEventInstance ~= nil and m_anthemTokenId == charid then
								local t = dmhub.GetTokenById(charid)
								local base = (t ~= nil and t.anthemVolume) or 1
								m_anthemEventInstance.volume = base * slider.value
							end
						end,

						confirm = function(slider)
							SetLocalAnthemVolume(charid, slider.value)
							if m_anthemEventInstance ~= nil and m_anthemTokenId == charid then
								local t = dmhub.GetTokenById(charid)
								local base = (t ~= nil and t.anthemVolume) or 1
								m_anthemEventInstance.volume = base * slider.value
							end
						end,
					},
				},
				{
					halign = "center",
					valign = "top",
				}
			)
		end,

		gui.Panel{
			bgimage = "ui-icons/AudioVolumeButton.png",
			bgcolor = "black",
			halign = "center",
			valign = "center",
			width = 20,
			height = 20,
		},
		gui.Panel{
			bgimage = "ui-icons/AudioVolumeButton.png",
			bgcolor = "white",
			halign = "center",
			valign = "center",
			width = 16,
			height = 16,
		},
	}

	local centerContainer = gui.Panel{
		halign = "center",
		valign = "center",
		width = 90,
		height = 120,
        y = 6,
		flow = "none",
		dragTarget = true,
		classes = {"initiativeCenterContainer"},
		styles = {
			{
				selectors = {"initiativeCenterContainer"},
				bgimage = "panels/square.png",
				bgcolor = "white",
				border = 2,
				borderColor = "#ffffff66",
				gradient = heroCenterGradient,
			},
			{
				selectors = {"initiativeCenterContainer", "monster"},
				gradient = enemyCenterGradient,
			},
			{
				selectors = {"initiativeCenterContainer", "drag-target"},
				borderColor = "white",
			},
			{
				selectors = {"initiativeCenterContainer", "drag-target-hover"},
				borderColor = "yellow",
			},
			{
				selectors = {"initiativeCenterPrompt"},
				hidden = 1,
			},
			{
				selectors = {"initiativeCenterPrompt", "parent:choosing"},
				hidden = 0,
			},
		},
		data = {
			promptLabel = centerPromptLabel,
		},

		centerPromptLabel,
		anthemIcon,
	}

    local drawSteelBubble = CreateDrawSteelBubble()

	choicePanel = gui.Panel{
		width = 1140,
		height = 96,
		y = 30,
		flow = "none",
        halign = "center",

		styles = {
			{
				selectors = {"initiativeEntryPanel"},

			},
			{
				selectors = {"initiativeEntryBackground"},
				width = "100%",
				height = "100%",
				valign = "center",
				halign = "center",
				borderWidth = 0,
			},
			{
				selectors = {"initiativeEntryBorder"},
				bgcolor = "clear",
				width = "100%",
				height = "100%",
				border = 2,
				borderColor = Styles.textColor,
				opacity = 1,
			},
			{
				selectors = {"initiativeEntryBorder", "~parent:unselectable", "parent:hover"},
				brightness = 1.5,
				transitionTime = 0.5,
			},
			{
				selectors = {"initiativeEntryBorder", "parent:hadTurn"},
				brightness = 0.3,
				transitionTime = 0.5,
			},

			{
				selectors = {"avatar", "parent:hadTurn"},
				saturation = 0.2,
			},

            {
                selectors = {"initiativeEntryParent"},
                lmargin = 0,
                rmargin = 0,
                --transitionTime = 0.5,
                moveTime = 0.5,
            },

            {
                selectors = {"initiativeEntryParent", "repel"},
                lmargin = 0,
                rmargin = 0,
                --transitionTime = 0.5,
                moveTime = 0.5,
            },

			--One bar per side, positioned a little below the cards. Made of two
			--horizontally-packed segments: a gray segment under the cards that have
			--taken their turn, and a colored segment (blue/red) under the cards still
			--to act. The segment widths are recomputed each refresh from card counts.
			{
				selectors = {"initiativeBarSegment"},
				bgimage = "panels/square.png",
				bgcolor = "white",
				saturation = 0.75,
			},
			{
				selectors = {"initiativeBarSegment", "parent:active"},
				saturation = 1,
			},
			{
				selectors = {"initiativeBarSegment", "hadTurn"},
				gradient = Styles.grayscaleGradient,
			},
			{
				selectors = {"initiativeBarSegment", "unmoved", "player"},
				gradient = heroBarGradient,
			},
			{
				selectors = {"initiativeBarSegment", "unmoved", "monster"},
				gradient = enemyBarGradient,
			},

			--Side labels under each bar segment: only visible when the segment's
			--owning side is the one currently choosing a turn. The dark backdrop
			--with a faded border gives the colored text enough contrast against
			--the busy battlemap behind it.
			{
				selectors = {"initiativeBarLabel"},
				hidden = 1,
				bold = true,
				bgimage = "panels/square.png",
				bgcolor = "#000000bb",
				borderWidth = 10,
				borderColor = "#000000bb",
				borderFade = true,
				hpad = 6,
				vpad = 2,
			},
			{
				selectors = {"initiativeBarLabel", "parent:active"},
				hidden = 0,
			},
			{
				selectors = {"initiativeBarLabel", "unmoved", "player"},
				color = "#80C8FF",
			},
			{
				selectors = {"initiativeBarLabel", "unmoved", "monster"},
				color = "#FF6680",
			},
			{
				selectors = {"initiativeBarLabel", "hadTurn"},
				color = "#E5E5E5",
			},

            Styles.TriggerStyles,
		},

		playerContainer,
        drawSteelBubble,
		monsterContainer,
		centerContainer,

		-- Monster-side strip container: holds the Villain Action strip and the
		-- Reinforcements strip stacked vertically. This container owns the placement
		-- (floating, right-aligned into the monster-side band, dropped below the
		-- monster cards which occupy the top ~80px) so the two strips inside it are
		-- just plain content-sized containers. Floating so it never reflows the bar /
		-- round tracker.
		gui.Panel{
			floating = true,
			flow = "vertical",
			halign = "right",
			valign = "top",
			width = 480,
			height = "auto",
			y = 100,

			CreateVillainActionStrip(self, info),
			CreateReinforcementsStrip(self, info),
			CreateCuesStrip(self, info),
			CreateEncounterActionsStrip(self, info),
		},

		-- Player-side strip container: mirror of the monster-side container,
		-- left-aligned, holding the Award Victory strip. Floating so it never
		-- reflows the bar / round tracker.
		gui.Panel{
			floating = true,
			flow = "vertical",
			halign = "left",
			valign = "top",
			width = 480,
			height = "auto",
			y = 100,

			CreateAwardVictoryStrip(self, info),
		},

		--Boss bar: centered Stamina bar below the tracker for a Solo "boss" creature.
		--Floating so it never reflows the bar.
		CreateBossBarStrip(self, info),

		refresh = function(element)

            local initiativeQueue = info.initiativeQueue
			if initiativeQueue == nil or initiativeQueue.hidden then
				--initiative queue is inactive so just hide this.
				element:SetClass('hidden', true)
				return
			else
				element:SetClass('hidden', false)
			end

			--Once an outcome (victory or defeat) has been awarded the initiative
			--display is removed; the full-screen outcome screen (DSVictoryScreen)
			--takes over for everyone.
			local liveEncounterForVictory = initiativeQueue:try_get("liveEncounter")
			if type(liveEncounterForVictory) == "table" and liveEncounterForVictory:GetAwardedOutcome() ~= nil then
				element:SetClass('hidden', true)
				return
			end

			--Ignore a currentTurn whose entry is gone: it is nobody's turn, and
			--treating it as live would make End Turn act on a phantom entry.
			local liveTurn = initiativeQueue.currentTurn or nil
			if liveTurn ~= nil and initiativeQueue.entries[liveTurn] == nil then
				liveTurn = nil
			end
			self.currentInitiativeId = liveTurn

			local isPlayersTurn = initiativeQueue:IsPlayersTurn()

			playerContainer.data.label:SetClass("inactive", not isPlayersTurn)
			monsterContainer.data.label:SetClass("inactive", isPlayersTurn)

			playerContainer.data.wonInitiativeIndicator:SetClass("won", initiativeQueue.playersGoFirst)
			monsterContainer.data.wonInitiativeIndicator:SetClass("won", not initiativeQueue.playersGoFirst)

            local initiativeids = {}
            local tokens = dmhub.selectedTokens
            for _,token in ipairs(tokens) do
                local initiativeid = InitiativeQueue.GetInitiativeId(token)
                --nil for a token without properties.
                if initiativeid ~= nil then
                    initiativeids[initiativeid] = true
                end
            end

			local playerChildren = {playerContainer.data.label.parent, playerContainer.data.bar}
			local monsterChildren = {monsterContainer.data.label.parent, monsterContainer.data.bar}
			--Seed centerChildren with the prompt label so reassigning .children on
			--the center container doesn't dispose it.
			local centerChildren = {centerContainer.data.promptLabel}
			local playerCards = {}
			local monsterCards = {}
			local centerCards = {}
			local newEntries = {}

			--Split entries into player/monster lists, then sort so cards that have
			--already taken their turn are pushed to the outer edge of each side:
			--player hadTurn first (left), monster hadTurn last (right). Within the same
			--unmoved bucket we preserve a stable order by initiative id.
			local playerList = {}
			local monsterList = {}
			for k,v in pairs(initiativeQueue.entries) do
				local rec = { k = k, v = v, unmoved = initiativeQueue:EntryUnmoved(v) }
				if initiativeQueue:IsEntryPlayer(k) then
					playerList[#playerList+1] = rec
				else
					monsterList[#monsterList+1] = rec
				end
			end
			table.sort(playerList, function(a, b)
				if a.unmoved ~= b.unmoved then return not a.unmoved end
				return a.k < b.k
			end)
			table.sort(monsterList, function(a, b)
				if a.unmoved ~= b.unmoved then return a.unmoved end
				return a.k < b.k
			end)

			local processEntry = function(k, v, isplayer)
				--A card's wrapper can't cleanly move between containers via .children
				--reassignment, so if the desired container for this card has changed since
				--the last refresh we must recreate the entry. Otherwise the wrapper gets
				--orphaned and the card isn't visible until the next refresh.
				local turn = initiativeQueue.currentTurn == k
				local desiredContainer = turn and "center" or (isplayer and "player" or "monster")
				local cached = entries[k]
				local cacheHit = cached ~= nil
					and cached.data ~= nil
					and cached.data.isplayer == isplayer
					and cached.data.container == desiredContainer

				--Determine whether this entry has any token the local player can see.
				--Entries with no visible tokens are excluded from the *Cards lists so
				--FitCards and the underline bar ignore them for sizing.
				local visible = false
				local entryTokens = self:GetTokensForInitiativeId(info, k)
				for _,tok in ipairs(entryTokens) do
					if tok.canSee or tok.playerControlled then
						visible = true
						break
					end
				end

				--No card yet and nothing to show: do not build one. A card would only
				--collapse itself in its own refresh, and a queue can hold many entries
				--with no token on this map (55 of 60 in one game, ~600 panels). This
				--same refresh pass builds the card once a token becomes visible.
				if not visible and not cacheHit then
					return
				end

				if cacheHit then
					newEntries[k] = cached
				else
					newEntries[k] = self:CreateInitiativeEntry(info, k, {
						selectinitiative = function(element)
							--The whole claim sequence (gate, SelectTurn, upload, BeginTurn
							--per token, start-of-turn chat card) lives in
							--InitiativeQueue.ClaimTurn so other surfaces can reuse it. It
							--reads the LIVE queue and uses the loop key k as the initiative
							--id (group entries do not populate v.initiativeid).
							--In EotW only the players' normal claim applies (no monster or
							--out-of-turn claims), as on the EotW hero sheet.
							InitiativeQueue.ClaimTurn(k, {canControlInitiative = CanRearrangeInitiative()})
						end,
					})
					newEntries[k]:SetClass("player", isplayer)
					newEntries[k]:SetClass("monster", not isplayer)

					--parent this panel to a new panel so we can center it.
					--Explicit pixel sizes (not "auto") so cards pack flush; FitCards updates these.
					gui.Panel{
                        classes = {"initiativeEntryParent"},
						halign = cond(isplayer, "right", "left"),
						valign = "center",
						height = 72,
						width = 54,
                        hmargin = 2,
						newEntries[k],
					}
				end

				local panel = newEntries[k]
				panel.data.isplayer = isplayer
				panel.data.container = desiredContainer

				local unmoved = initiativeQueue:EntryUnmoved(v)
				panel:SetClass("turn", turn)
				panel.parent:SetClass("repel", turn)
				panel:SetClass("unmoved", unmoved)
				panel:SetClass("hadTurn", not unmoved)
				panel:SetClass("unselectable", (not unmoved) or (isPlayersTurn ~= isplayer))
                panel:SetClass("selected", initiativeids[k])
				--Propagate state classes to the wrapper so the underline bar style can match.
				panel.parent:SetClass("player", isplayer)
				panel.parent:SetClass("monster", not isplayer)
				panel.parent:SetClass("unmoved", unmoved)
				panel.parent:SetClass("hadTurn", not unmoved)

				--An existing card whose tokens went out of view stays in children; its
				--own refresh collapses its wrapper.
				if turn then
					centerChildren[#centerChildren+1] = panel.parent
					if visible then centerCards[#centerCards+1] = panel end
				elseif isplayer then
					playerChildren[#playerChildren+1] = panel.parent
					if visible then playerCards[#playerCards+1] = panel end
				else
					monsterChildren[#monsterChildren+1] = panel.parent
					if visible then monsterCards[#monsterCards+1] = panel end
				end
			end

			for _,e in ipairs(playerList) do processEntry(e.k, e.v, true) end
			for _,e in ipairs(monsterList) do processEntry(e.k, e.v, false) end

			--The Encounter Wrangler button is a construction-time floating child;
			--re-include it in every reassignment or it gets disposed. Appended
			--AFTER the cards so it renders above them (children render in list
			--order; seeding it before the cards buried it under the leftmost
			--card). Director only.
			--Gated behind the per-user "dev:encounterwrangler" flag (declared in
			--EncounterWrangler.lua, deliberately absent from the settings UI;
			--toggle with "/toggle dev:encounterwrangler" in chat).
			if monsterContainer.data.wranglerButton ~= nil then
				monsterChildren[#monsterChildren+1] = monsterContainer.data.wranglerButton
				local wranglerEnabled = dmhub.isDM and dmhub.GetSettingValue("dev:encounterwrangler") == true
				monsterContainer.data.wranglerButton:SetClass("hidden", not wranglerEnabled)
			end

			--The anthem speaker icon goes last so it renders above the centered card.
			--It must be included in every reassignment or it gets disposed.
			centerChildren[#centerChildren+1] = anthemIcon

			--Assign the destination container first to reduce the chance the wrapper
			--gets destroyed in transit when it moves between containers.
			centerContainer.children = centerChildren
			playerContainer.children = playerChildren
			monsterContainer.children = monsterChildren

			--Apply the scaled-up size to the active (centered) card. Override both
			--width and height explicitly -- the class-style "75% height" width formula
			--resolves against the class height, not selfStyle, so width must be pinned.
			--Sized to fully fill the centerContainer (which is 90x120, same 0.75 aspect).
			local centerCardH = 120
			local centerCardW = centerCardH * (CardWidthPercent * 0.01)
			local centerIsPlayer = nil
			for _,card in ipairs(centerCards) do
				card.selfStyle.height = centerCardH
				card.selfStyle.width = centerCardW
				card.selfStyle.valign = "center"
				card.parent.selfStyle.height = centerCardH
				card.parent.selfStyle.width = centerCardW
				card.parent.selfStyle.halign = "center"
				if centerIsPlayer == nil then
					centerIsPlayer = card.data.isplayer
				end
			end
			--Tint the center container based on whose turn it is (blue/red gradient).
			--During ChoosingTurn there is no centered card yet -- fall back to whichever
			--side is currently picking so the gradient still shows the right color.
			local choosing = initiativeQueue:ChoosingTurn()
			if centerIsPlayer == nil and choosing then
				centerIsPlayer = initiativeQueue:IsPlayersTurn()
			end
			centerContainer:SetClass("player", centerIsPlayer == true)
			centerContainer:SetClass("monster", centerIsPlayer == false)

			--Empty-slot prompt: visible only while choosing a turn (no card in center).
			centerContainer:SetClass("choosing", choosing and #centerCards == 0)
			centerContainer.data.promptLabel.text = (centerIsPlayer == false)
				and "Drag Monster Here"
				or "Drag Hero Here"

			--Shrink cards uniformly if the row would otherwise overflow the container.
			--Container is 480w x 80h; cards are 75% of container height by default,
			--and width is CardWidthPercent% of card height (square aspect ratio).
			--We set explicit pixel dimensions on the wrapper too, because the card's
			--"75% height" width formula breaks "auto" sizing on the parent.
			local containerW = 480
			local containerH = 80
			--Cards default to 90% of the side container's height (~20% bigger than
			--the previous 75% baseline). The centered card uses its own size.
			local baseFactor = 0.9
			local aspect = CardWidthPercent * 0.01
			local desiredH = containerH * baseFactor
			local desiredW = desiredH * aspect
			--Cards in the same bucket pack with the normal hmargin (4px between them).
			--At the boundary between hadTurn and unmoved we add bucketGapExtra extra
			--pixels of left margin on the first card of the second bucket so there's
			--a visible separation between "already moved" and "ready" cards.
			local bucketGapExtra = 8
			local FitCards = function(cards, isplayer)
				local n = #cards
				if n == 0 then return end
				local totalW = n * desiredW
				local finalH = desiredH
				if totalW > containerW then
					finalH = desiredH * (containerW / totalW)
				end
				local finalW = finalH * aspect
				local halign = cond(isplayer, "right", "left")
				local prevBucket = nil
				for _,card in ipairs(cards) do
					local bucket = card:HasClass("hadTurn") and "hadTurn" or "unmoved"
					local isBoundary = prevBucket ~= nil and prevBucket ~= bucket
					prevBucket = bucket
					card.selfStyle.height = finalH
					card.selfStyle.width = finalW
					card.selfStyle.valign = "center"
					card.parent.selfStyle.height = finalH
					card.parent.selfStyle.width = finalW
					card.parent.selfStyle.halign = halign
					card.parent.selfStyle.lmargin = isBoundary and (2 + bucketGapExtra) or nil
				end
			end
			FitCards(playerCards, true)
			FitCards(monsterCards, false)

			--Size the per-side underline bar segments to span the cards above them.
			--Each card wrapper has hmargin = 2, so the per-card horizontal slot is
			--cardW + 2 * hmargin wide -- the bar segments need to include that gap.
			--A side is "active" when it's the side currently choosing whose turn goes
			--next; the active side's bar shows at full saturation, the other at 50%.
			local cardHMargin = 2
			local choosingPlayer = false
			local choosingMonster = false
			if initiativeQueue:ChoosingTurn() then
				if initiativeQueue:IsPlayersTurn() then
					choosingPlayer = true
				else
					choosingMonster = true
				end
			end
			local SizeBar = function(container, cards, active)
				--cards is already filtered to entries the local player can see.
				local n = #cards
				local cardW = desiredW
				if n > 0 then
					local totalW = n * desiredW
					local finalH = desiredH
					if totalW > containerW then
						finalH = desiredH * (containerW / totalW)
					end
					cardW = finalH * aspect
				end
				local slotW = cardW + 2 * cardHMargin
				local hadTurnCount, unmovedCount = 0, 0
				for _,c in ipairs(cards) do
					if c:HasClass("hadTurn") then
						hadTurnCount = hadTurnCount + 1
					else
						unmovedCount = unmovedCount + 1
					end
				end
				--Segments include the outer margins of their edge cards. When both
				--segments are present, the spacer takes the place of one card's outer
				--margin (2px) from each side, so we subtract cardHMargin from each
				--segment to keep the visible bar-gap aligned with the card-to-card gap.
				local showBoth = hadTurnCount > 0 and unmovedCount > 0
				local hadTurnW = hadTurnCount * slotW
				local unmovedW = unmovedCount * slotW
				if showBoth then
					hadTurnW = hadTurnW - cardHMargin
					unmovedW = unmovedW - cardHMargin
				end
				--Wrap segment/label updates in pcall: when the container's .children
				--gets reassigned during a refresh, the engine can dispose the old
				--bar/segment panels even though the Lua references in `data` still
				--point at them, which makes the next selfStyle access raise a C#
				--NullReferenceException. Skipping silently is fine -- next refresh
				--will see fresh panels.
				pcall(function()
					container.data.hadTurnSegment.selfStyle.width = hadTurnW
					container.data.unmovedSegment.selfStyle.width = unmovedW
					--Spacer matches the card-to-card visible gap: 4px normal + bucketGapExtra
					--at the bucket boundary, so the bar's break lines up with the card gap.
					container.data.segmentSpacer.selfStyle.width = showBoth and (2 * cardHMargin + bucketGapExtra) or 0
					container.data.bar:SetClass("active", active)
					--Labels use parent:active to show themselves; parent is the segment.
					container.data.hadTurnSegment:SetClass("active", active)
					container.data.unmovedSegment:SetClass("active", active)
					--Shorten the label text when the segment is only one card wide so it
					--still fits beneath the bar.
					container.data.hadTurnLabel.text = (hadTurnCount == 1) and "Moved" or "Already Moved"
					--Director overview P2-b: the Director's monster-side label
					--is the "Select All" action (see the label's press); keep
					--the plain status wording for players and the hero side.
					if container.data.player then
						container.data.unmovedLabel.text = (unmovedCount == 1) and "Ready" or "Ready Heroes"
					elseif dmhub.isDM then
						container.data.unmovedLabel.text = "Select All"
					else
						container.data.unmovedLabel.text = (unmovedCount == 1) and "Ready" or "Ready Monsters"
					end
					--Labels only show when this side is currently choosing the next turn,
					--and the bucket has at least one card to label.
					--Director overview P2-b: the Director's monster-side "Select All"
					--is an ACTION, not a status, so it stays available whenever unmoved
					--monsters exist - including during the heroes' turn, which is
					--exactly when the Director preps the next activation (browsing the
					--overview off-turn never claims; field test 16).
					local showUnmoved = unmovedCount > 0 and (active or (dmhub.isDM and not container.data.player))
					container.data.hadTurnLabel.selfStyle.hidden = (active and hadTurnCount > 0) and 0 or 1
					container.data.unmovedLabel.selfStyle.hidden = showUnmoved and 0 or 1
				end)
			end
			SizeBar(playerContainer, playerCards, choosingPlayer)
			SizeBar(monsterContainer, monsterCards, choosingMonster)

			entries = newEntries


			--calculate anthem of the currently playing token.
            local currentInitiativeId = self:try_get("currentInitiativeId")
            if currentInitiativeId == nil then
                StopAnthem()
                LogAnthemEnd()
            elseif currentInitiativeId ~= element.data.anthemInitiativeId then
                local anthemToken = nil
                if currentInitiativeId ~= nil then
                    local tokens = self:GetTokensForInitiativeId(info, self.currentInitiativeId)
                    for i,tok in ipairs(tokens) do
                        local anthem = tok.anthem
                        if anthem ~= nil and anthem ~= "" then
                            anthemToken = tok
                        end
                    end
                end

                if anthemToken ~= nil and (anthemDuration:Get() >= 1 or not anthemLimited:Get()) then
                    if anthemToken.charid ~= m_anthemTokenId then
                        StopAnthem()
                        m_anthemTokenId = anthemToken.charid
                        local asset = assets.audioTable[anthemToken.anthem]
                        if asset ~= nil then
                            m_anthemEventInstance = asset:Play()
                            if m_anthemEventInstance ~= nil then
                                m_anthemEventInstance.volume = anthemToken.anthemVolume * GetLocalAnthemVolume(anthemToken.charid)
                                --Route the anthem through its own mix group so the Anthem panel
                                --fader (GroupShared) and personal anthem trim apply. The anthem
                                --group is not a duck target, so the anthem itself is never ducked.
                                m_anthemEventInstance.mixGroupId = "anthem"
                                g_drawSteelAnthemState.tokenid = anthemToken.charid
                                --Ducking is opt-out (DM "Anthem Ducks Music" setting). When off,
                                --the anthem still plays + reports now-playing, but music is not
                                --dipped (and duckActive stays false so the panel badge is hidden).
                                --Duck depth + fades are DM-tunable game settings (Audio Studio
                                --"Ducking" card); defaults live in anthemDuckDefaults above.
                                --Asymmetric by default: music dips fast as the anthem starts,
                                --then swells back slowly on release.
                                if anthemDuckMusic:Get() then
                                    audio.DuckGroup("music", anthemDuckDepth:Get(), anthemDuckFadeIn:Get(), anthemDuckFadeOut:Get())
                                    m_anthemDuckActive = true
                                    g_drawSteelAnthemState.duckActive = true
                                end
                                if anthemLimited:Get() then
                                    m_anthemEventInstance:SetStopAfter(anthemDuration:Get())
                                end
                                element.monitorGame = anthemToken.monitorPath

                                local anthemName = anthemToken.name
                                if anthemName == nil or anthemName == "" then anthemName = "Creature" end
                                LogAnthemStart(anthemName, anthemDuckMusic:Get())
                            end
                        end
                    end
                else
                    StopAnthem()
                    LogAnthemEnd()
                end
            end

            --only recalculate anthems once per change of turn.
            element.data.anthemInitiativeId = currentInitiativeId

            UpdateAnthemIcon()

		end,


		disable = function(element)
			StopAnthem()
		end,

		--Mirrors disable above: if the panel is torn down without disable firing (HUD
		--rebuild, map change, hot-reload) the music duck would otherwise leak forever.
		--StopAnthem is a local closure in scope here, so this is safe even if the panel
		--never finished initializing.
		destroy = function(element)
			StopAnthem()
		end,

		--Lightweight poll so the bar is removed promptly when victory is awarded mid-round
		--(the heavy card refresh above only runs on turn transitions, which don't happen
		--during the victory moment). Only ever force-hides on victory; the normal show/hide
		--is owned by refresh.
		thinkTime = 0.3,
		think = function(element)
			--Keep the anthem speaker icon in sync with actual playback, so it
			--hides when a time-limited anthem finishes without a turn change.
			UpdateAnthemIcon()

			--Log an anthem end when a time-limited anthem finishes on its own (default
			--config: "Limit Anthem Lengths" on), since no turn change funnels it through
			--the end branches above. m_anthemLogged makes this fire once and never
			--double-log with a later turn-change end.
			if m_anthemLogged and (m_anthemEventInstance == nil or not m_anthemEventInstance.playing) then
				LogAnthemEnd()
			end

			--Release the music duck if a time-limited anthem finished without a
			--turn change (it would not otherwise funnel through StopAnthem).
			if m_anthemDuckActive and (m_anthemEventInstance == nil or not m_anthemEventInstance.playing) then
				audio.ReleaseDuck("music")
				m_anthemDuckActive = false
				g_drawSteelAnthemState.tokenid = nil
				g_drawSteelAnthemState.duckActive = false
			end

			local q = info.initiativeQueue
			if q == nil or q.hidden then return end
			local live = q:try_get("liveEncounter")
			if type(live) == "table" and live:GetAwardedOutcome() ~= nil then
				element:SetClass("hidden", true)
			end
		end,

		--fired when the token playing the anthem changes. Will update the volume of the anthem.
		refreshGame = function(element)
			if m_anthemEventInstance ~= nil and m_anthemTokenId ~= nil then
				local tok = dmhub.GetTokenById(m_anthemTokenId)
				if tok ~= nil then
					m_anthemEventInstance.volume = tok.anthemVolume * GetLocalAnthemVolume(m_anthemTokenId)
				else
					StopAnthem()
					LogAnthemEnd()
				end
			end
		end,
	}

	return choicePanel
end

--Begin the respite game mode. Shared by the game-mode selector and the
--"Game > Respite" menu item so both paths behave identically.
function GameHud:BeginRespiteMode()
	local info = self.initiativeInterface
	if info == nil or not CanControlInitiative() then return end
	--only start from a non-active-initiative state, matching the selector guard.
	if info.initiativeQueue ~= nil and (not info.initiativeQueue.hidden) then return end

	UploadDayNightInfo()
	if info.initiativeQueue == nil then
		info.initiativeQueue = InitiativeQueue.Create()
	end
	--A fresh queue is born visible, and visible is what the app reads as combat.
	--Only a map with no queue yet reaches the Create above, so this bites the
	--first respite on a map that has never had a fight.
	info.initiativeQueue.gameMode = "respite"
	info.initiativeQueue.hidden = true
	info.UploadInitiative()

	--"Until Respite" ongoing effects end when the respite begins, not when it ends.
	local groupid = dmhub.GenerateGuid()
	for _, token in pairs(dmhub.GetTokens({playerControlled = true})) do
		token:ModifyProperties{
			description = "Begin Respite",
			combine = true,
			groupid = groupid,
			execute = function()
				token.properties:RemoveOngoingEffectsOnRest("long")
			end,
		}
		token.properties:DispatchEvent("startrespite", {})
	end
end

function GameHud.CreateRespiteBar(self, info)
	--Hours of game time to elapse when the respite ends. Configured via the
	--"Set Time Lapse" popup and applied by the "End Respite" button.
	local timeLapseHours = 24

	return gui.Panel{
		classes = { "hidden" },
		width = 400,
		height = 60,
		y = 40,
		halign = "center",
		valign = "top",

		refresh = function(element)
			--The Respite wizard owns starting and ending a Respite now, and it
			--is the only thing that may: this bar's End Respite rested every
			--player-controlled token on the map for a flat 24 hours, ignoring
			--who actually took the Respite. It stays built but never shows --
			--the body below is the reference for what the wizard reproduces.
			element:SetClass("hidden", true)
		end,

		gui.Panel{
			flow = "horizontal",
			width = "auto",
			height = "auto",
			halign = "center",
			valign = "bottom",

			gui.Button{
				text = "Set Time Lapse",
				halign = "center",
				valign = "bottom",
				fontSize = 22,
				hmargin = 8,
				popupPositioning = "panel",
				click = function(element)
					if not CanControlInitiative() then return end

					if element.popup ~= nil then
						element.popup = nil
						return
					end

					local hoursInput
					hoursInput = gui.Input{
						classes = {"input"},
						text = tostring(timeLapseHours),
						width = 80,
						height = 26,
						valign = "center",
						textAlignment = "center",
					}

					--Self-contained themed popup so it paints its own bordered
					--background and follows the active color scheme, dropped
					--below the button (halign center / valign bottom). The
					--input+label row is width "auto" + halign center so the
					--group centers on the popup's cross axis.
					element.popup = gui.Panel{
						classes = {"bordered", "bg"},
						styles = ThemeEngine.GetStyles(),
						flow = "vertical",
						width = "auto",
						height = "auto",
						halign = "center",
						valign = "bottom",
						pad = 12,

						gui.Panel{
							flow = "horizontal",
							width = "auto",
							height = "auto",
							halign = "center",

							hoursInput,

							gui.Label{
								classes = {"label"},
								width = "auto",
								height = "auto",
								valign = "center",
								lmargin = 6,
								text = "Hours",
							},
						},

						gui.Button{
							classes = {"sizeS"},
							text = "Set",
							halign = "center",
							tmargin = 10,
							click = function()
								local amount = tonumber(hoursInput.text)
								if amount ~= nil then
									timeLapseHours = amount
								end
								element.popup = nil
							end,
						},
					}
				end,
			},

			gui.Button{
				text = "End Respite",
				halign = "center",
				valign = "bottom",
				fontSize = 22,
				hmargin = 8,
				press = function(element)
	                local groupid = dmhub.GenerateGuid()
					if not CanControlInitiative() then return end

					--Advance game time by the configured time lapse.
					MoveGameTime(timeLapseHours / 24)

					if info.initiativeQueue ~= nil then
						info.initiativeQueue.gameMode = "exploration"
						info.UploadInitiative()
						for _, token in pairs(dmhub.GetTokens({playerControlled = true})) do
							local currentXp = token.properties:try_get("xp", 0)
	                        token:ModifyProperties{
	                            description = "Respite",
	                            combine = true,
	                            groupid = groupid,
	                            execute = function()
									--Keep ongoing effects: BeginRespiteMode already ended the
									--"until rest" ones when the respite started. Clearing them
									--again here would wipe anything gained during this respite,
									--like a respite activity's bonus.
							        token.properties:Rest("long", true)
	                            end,
	                        }
							local newXp = token.properties:try_get("xp", 0)

							token.properties:DispatchEvent("endrespite", {xpgained = newXp - currentXp})

						end
					end
				end,
			},
		}
	}
end

local g_betweenTurnHandlers = {}
local g_betweenTurnTransitionInProgress = false

-- Register work that must happen after EndTurn events but before the initiative
-- queue marks the finished entry as moved. Handlers are keyed so hot reloads
-- replace an existing registration instead of adding a duplicate.
function GameHud.RegisterBetweenTurnHandler(args)
	if args == nil or type(args.id) ~= "string" or type(args.run) ~= "function" then
		return
	end
	g_betweenTurnHandlers[args.id] = args
end

function GameHud.BetweenTurnTransitionInProgress()
	return g_betweenTurnTransitionInProgress
end

local function RunBetweenTurnHandler(handler, context)
	-- Isolate each handler in its own coroutine. This lets handlers yield while
	-- abilities resolve without allowing an error to strand initiative forever.
	local handlerThread = coroutine.create(function()
		handler.run(context)
	end)

	while coroutine.status(handlerThread) ~= "dead" do
		local ok, delay = coroutine.resume(handlerThread)
		if not ok then
			print(string.format("BetweenTurnHandler[%s] error: %s", handler.id, tostring(delay)))
			return
		end

		if coroutine.status(handlerThread) ~= "dead" then
			coroutine.yield(type(delay) == "number" and delay or 0.1)
		end
	end
end

--How long the ended turn stays current while this client's own casts finish
--before the transition gives up and advances anyway. This is a stranded-turn
--backstop, not a gameplay timer: the trigger prompt expiry in Creature.lua
--and the Monster AI's reaction-marker expiry use the same 10-minute scale.
local END_TURN_CAST_WAIT_SECONDS = 600

--Casts must be idle this long before the turn is released. A cast that ends
--by starting another (a deferred trigger cast launched from the finishing
--cast's atexit, or one queued for the next frame) leaves a momentary gap in
--coroutineStorage; a single-frame "no casts" reading must not slip through it.
local END_TURN_CAST_IDLE_SECONDS = 0.3

--Hold the ended turn open while casts its end-of-turn events started are still
--resolving on this client.
--
--A mandatory endturn trigger whose invoked ability prompts the player
--(Revitalizing Limerick: "choose allies to spend a Recovery"; the Tactician's
--and Conduit's end-of-turn recovery grants work the same way) fires inline
--from EndTurn in NextInitiative and then sits in ActivatedAbility.coroutineStorage
--waiting for the choice. NextInitiative used to mark the entry moved 0.1s
--after EndTurn regardless, so every other client -- including the Monster AI
--host, which gates on queue:IsPlayersTurn() and CurrentInitiativeId() -- saw
--the monsters' side arrive and the AI claimed a turn while the player was
--still choosing. Keeping the ended entry current until this client's casts
--settle is a wait every remote client already respects, so no cross-client
--marker is needed: the initiative bar simply keeps showing the hero's turn
--until their prompt is answered or cancelled.
--
--Waits on every live cast on this client, not just the ended tokens': the
--invoked ability may be cast BY an ally token this player controls (the
--Tactician's grant), and any cast this user has open when their turn ends is
--theirs to finish before the monsters act. Bounded so a cast that never
--finishes cannot strand initiative; the abandon is logged the way the
--deferred-cast machinery logs its own (see CASTSTALL in ActivatedAbility.lua).
--
--Returns true when casts became idle, false when the deadline released it.
function GameHud.WaitForEndTurnCasts(context)
	local deadline = dmhub.Time() + END_TURN_CAST_WAIT_SECONDS
	local idleSince = nil
	local lastLog = dmhub.Time()
	while true do
		local activeCasts = ActivatedAbility.CountActiveCasts()
		if activeCasts <= 0 then
			idleSince = idleSince or dmhub.Time()
			if dmhub.Time() - idleSince >= END_TURN_CAST_IDLE_SECONDS then
				return true
			end
		else
			idleSince = nil
			if dmhub.Time() >= deadline then
				printf("ENDTURN:: releasing turn %s with %d cast(s) still live after %ds",
					tostring(context ~= nil and context.endedInitiativeId or "?"), activeCasts,
					END_TURN_CAST_WAIT_SECONDS)
				return false
			end
			if dmhub.Time() - lastLog >= 30 then
				lastLog = dmhub.Time()
				printf("ENDTURN:: holding turn %s open for %d live cast(s)",
					tostring(context ~= nil and context.endedInitiativeId or "?"), activeCasts)
			end
		end
		coroutine.yield(0.1)
	end
end

--Runs first: the Monster AI's villain-action window (priority 50) and the
--queue advance both belong after the ending creature's own prompts resolve.
GameHud.RegisterBetweenTurnHandler{
	id = "End Turn Casts",
	priority = 0,
	run = function(context)
		GameHud.WaitForEndTurnCasts(context)
	end,
}

--After the ending creature's casts settle: minion deaths its attacks owe but
--nobody chose are chosen now, so the Monster AI is not left waiting on them
--(SUGSV6JZ). Then wait again for the Monster Death removals those start.
GameHud.RegisterBetweenTurnHandler{
	id = "End Turn Minion Deaths",
	priority = 10,
	run = function(context)
		if TokenHud.ChooseOwedMinionDeathsAtTurnEnd == nil then
			return
		end
		if TokenHud.ChooseOwedMinionDeathsAtTurnEnd(context) > 0 then
			GameHud.WaitForEndTurnCasts(context)
		end
	end,
}

--The current queue if it is still the combat `queue` belongs to, else nil
--(combat ended, or the map changed). Match on guid, not the object: a
--reconnect re-sends the whole game and rebuilds dmhub.initiativeQueue as a new
--object for the same combat. The handoff took that for the turn moving on and
--never advanced initiative, so the Monster AI stalled (SASGFH6V).
---@param queue InitiativeQueue|nil
---@return InitiativeQueue|nil
function GameHud.LiveInitiativeQueue(queue)
	local live = dmhub.initiativeQueue
	if queue == nil or live == nil then
		return nil
	end
	if live == queue then
		return live
	end
	local guid = queue:try_get("guid")
	if guid ~= nil and guid == live:try_get("guid") then
		return live
	end
	return nil
end

function GameHud:NextInitiative(oncomplete)
	local info = self.initiativeInterface
	local mainInitiativeBar = self.choiceInitiativeBar

	--End the turn in initiative queue data and upload the changes.
	if self:has_key('currentInitiativeId') and not g_betweenTurnTransitionInProgress then
		local currentInitiativeId = self.currentInitiativeId
		local tokens = self:GetTokensForInitiativeId(info, currentInitiativeId)
		local initiativeQueue = info.initiativeQueue
		g_betweenTurnTransitionInProgress = true

		--An ability still being targeted on this client's action bar for a creature
		--whose turn is ending would hold every later invoke (3VAQJS4A, YYK97NNG).
		if DrawSteelActionBar ~= nil and DrawSteelActionBar.CancelUncastAbilityForEndingTurn ~= nil then
			DrawSteelActionBar.CancelUncastAbilityForEndingTurn(tokens)
		end

        --we have to dispatch end turn BEFORE we change to the next turn,
        --otherwise effects that block until end of turn will not work for any end turn
        --events. e.g. if a creature is immune from damage for its turn but then
        --damage is done in the end turn event it still shouldn't take damage.
		for i,tok in ipairs(tokens) do
			if tok.properties ~= nil then
                if tok.properties:IsTurnSkipped(tok) then
                    -- Suppress EndTurn: save-ends and end-of-turn effects do not trigger.
                else
                    --a throw here would skip clearing g_betweenTurnTransitionInProgress
                    --below and leave End Turn dead on this client until a reload
                    --(XSDSMXVD). The rest of that creature's end-of-turn work is lost.
                    local ok, err = pcall(tok.properties.EndTurn, tok.properties, tok)
                    if not ok then
                        dmhub.Error(string.format("ENDTURN:: EndTurn threw for %s: %s", tostring(tok.charid), tostring(err)))
                    end
                end
			end
		end

		-- Give end-turn events a frame to start, then run ordered asynchronous
		-- handlers while the old round and current-turn state are still intact.
		dmhub.Coroutine(function()
			local delayUntil = dmhub.Time() + 0.1
			while dmhub.Time() < delayUntil do
				coroutine.yield(0.05)
			end

			local handlers = {}
			for _,handler in pairs(g_betweenTurnHandlers) do
				handlers[#handlers+1] = handler
			end
			table.sort(handlers, function(a, b)
				return (a.priority or 0) < (b.priority or 0)
			end)

			local context = {
				initiativeQueue = initiativeQueue,
				round = initiativeQueue.round,
				endedInitiativeId = currentInitiativeId,
				endedTokens = tokens,
			}
			for _,handler in ipairs(handlers) do
				--A reconnect during an earlier handler may have rebuilt the queue.
				context.initiativeQueue = GameHud.LiveInitiativeQueue(context.initiativeQueue) or context.initiativeQueue
				RunBetweenTurnHandler(handler, context)
			end

			local newRound = false
			local liveQueue = GameHud.LiveInitiativeQueue(initiativeQueue)
			if liveQueue ~= nil and liveQueue ~= initiativeQueue then
				print(string.format("ENDTURN:: initiative queue reloaded during the handoff of %s (reconnect); advancing the reloaded queue", tostring(currentInitiativeId)))
				initiativeQueue = liveQueue
			end
			if liveQueue ~= nil and initiativeQueue.entries[currentInitiativeId] ~= nil then
				local claimedBy = initiativeQueue:try_get("currentTurn")
				if not claimedBy then
					--another client already ended this turn while the handlers above
					--held the handoff open (the Monster AI and a hero's player both
					--ending a monster turn whose group a triggered ability wiped).
					--NextTurn would flip the side a second time and hand the same
					--side two turns in a row (D8TQCTS3).
					print(string.format("ENDTURN:: %s's turn was already ended elsewhere during the handoff; not advancing", tostring(currentInitiativeId)))
				elseif claimedBy ~= currentInitiativeId then
					--another entry took the turn while the handlers above held the
					--handoff open (Hesitation is Weakness, once it gives up waiting for
					--it: WaitToClaimTurn in TriggeredAbility.lua). NextTurn would end that
					--claimed turn and flip the side (KC6TUXEY), so only record that
					--the ended entry has acted; the claimant's own End Turn advances.
					local priorityids = initiativeQueue:try_get("priorityids")
					local endedHadPriority = initiativeQueue:HasPriority(currentInitiativeId)
					if priorityids ~= nil and currentInitiativeId ~= nil then
						priorityids[currentInitiativeId] = nil
					end
					--Skipping NextTurn also skips this turn handing the pick to the other side. A priority
					--claimant won't hand it over when it ends, so do it now, unless this was a priority turn too.
					if initiativeQueue:HasPriority(claimedBy) and not endedHadPriority then
						initiativeQueue.playersTurn = not initiativeQueue.playersTurn
					end
					InitiativeQueue.SetTurnTaken(initiativeQueue, initiativeQueue.entries[currentInitiativeId])
					print(string.format("ENDTURN:: %s's turn was claimed by %s during the handoff; not advancing", tostring(currentInitiativeId), tostring(claimedBy)))
				else
					newRound = initiativeQueue:NextTurn(currentInitiativeId)
				end
			end

			g_betweenTurnTransitionInProgress = false
			if newRound then
				self:NewRound()
			end

			creature.ClearLapsedEffectsOnAllTokens("endturn")

			--recalculate self.currentInitiativeId
			mainInitiativeBar:FireEvent("refresh")
			if oncomplete ~= nil then
				oncomplete()
			end
		end)

	end
end

local g_beginRoundStyles = {
    gui.Style{
        selectors = {"leftSword","new"},
        transitionTime = 0.5,
        x = 50,
        opacity = 0,
    },
    gui.Style{
        selectors = {"rightSword","new"},
        transitionTime = 0.5,
        x = -50,
        opacity = 0,
    },
    gui.Style{
        selectors = {"label", "new"},
        transitionTime = 0.5,
        opacity = 0,
        scale = {x = 0, y = 1},
    }
}

--- @class BeginRoundChatMessage: GameType
--- @field new fun(o?: table): BeginRoundChatMessage
BeginRoundChatMessage = RegisterGameType("BeginRoundChatMessage")
BeginRoundChatMessage.round = 0
function BeginRoundChatMessage.Render(self, message)

    local isNew = true
    local newStyle = cond(isNew, "new")

    local resultPanel

    resultPanel = gui.Panel{
        styles = g_beginRoundStyles,
        classes = {"chat-message-panel"},
        flow = "vertical",
        width = "100%",
        height = "auto",
        vmargin = 6,

        gui.Panel{
            flow = "horizontal",
            width = "100%",
            height = "auto",
            halign = "center",
            bgimage = "panels/square.png",
            bgcolor = "#111111",
            cornerRadius = 4,
            vpad = 4,

            gui.Panel{
                classes = {"leftSword", newStyle},
                bgimage = "panels/initiative/drawsteel-sword.png",
                bgcolor = "white",
                width = 60,
                height = "50% width",
                valign = "center",
                halign = "center",
            },

            gui.Label{
                classes = {newStyle,"chat-message-text"},
                text = cond(self.round == 1, "Draw Steel!", string.format("ROUND %d", self.round)),
                bold = true,
                width = "auto",
                height = "auto",
                fontSize = 16,
                color = "white",
                valign = "center",
                halign = "center",
                hmargin = 8,
            },

            gui.Panel{
                classes = {"rightSword", newStyle},
                bgimage = "panels/initiative/drawsteel-sword.png",
                bgcolor = "white",
                width = 60,
                height = "50% width",
                valign = "center",
                halign = "center",
                scale = {x = -1, y = 1},
            },
        },
    }

    resultPanel:SetClassTree("new", false)

    return resultPanel
end

--- @class StartOfTurnChatMessage: GameType
--- @field new fun(o?: table): StartOfTurnChatMessage
StartOfTurnChatMessage = RegisterGameType("StartOfTurnChatMessage")
StartOfTurnChatMessage.tokenids = {}

function StartOfTurnChatMessage.Render(self, message)
    local tokens = {}
    for _,charid in ipairs(self.tokenids) do
        local tok = dmhub.GetCharacterById(charid)
        if tok ~= nil and tok.valid then
            tokens[#tokens+1] = tok
        end
    end

    local primaryToken = tokens[1]
    if primaryToken == nil then
        return gui.Panel{width = 0, height = 0}
    end

    local card = CreateActionLogCard{
        token = primaryToken,
        content = {
            gui.Label{
                classes = {"action-log-subtext", "sizeXxs", "fgMuted"},
                text = "Start of Turn",
            },
        },
    }

    local resultPanel = gui.Panel{
        classes = {"chat-message-panel"},
        flow = "vertical",
        width = "100%",
        height = "auto",
        refreshMessage = function(element, message)
        end,
        card,
    }

    return resultPanel
end


function GameHud:NewRound()
	local info = self.initiativeInterface

	for initiativeid,_ in pairs(info.initiativeQueue.entries) do
		local tokens = self:GetTokensForInitiativeId(info, initiativeid)
		for _,tok in ipairs(tokens) do
            tok.properties:EndRound(tok)
		end
	end

    --Map objects (a ticking grenade) get the same Begin Round moment, which
    --fires as the previous round ends.
    TargetableObject.DispatchToObjects("beginround")

    Aura.CheckObjectAuraExpirationEndOfRound()

    --A dead or despawned caster never begins another turn, so its turn-scoped auras
    --have to be expired here instead of from the caster's own turn boundary.
    Aura.RemoveOrphanedTurnScopedAuras()

    --covers every round change, including "Skip to Next Round" and "Set Has Moved",
    --which never go through NextInitiative.
    creature.ClearLapsedEffectsOnAllTokens("endround")

    local message = BeginRoundChatMessage.new{
        round = info.initiativeQueue.round,
    }
    chat.SendCustom(message)
end


local function CreateBossTurnsPanel()
	local m_panels = {}
	return gui.Panel{
		width = "auto",
		height = "auto",
		flow = "horizontal",
		halign = "left",
		valign = "bottom",
		margin = 4,
		floating = true,

		refreshBossTurns = function(element, initiativeQueue, entry)
			local total = entry.turnsPerRound
			local consumed = entry.turnsTaken
			if entry.round < initiativeQueue.round then
				consumed = 0
			elseif entry.round > initiativeQueue.round then
				consumed = total
			end

			if total ~= #m_panels then
				while total < #m_panels do
					m_panels[#m_panels] = nil
				end

				while total > #m_panels do
					m_panels[#m_panels+1] = gui.Panel{
						bgimage = "panels/square.png",
						bgcolor = "white",
						borderWidth = 1,
						borderColor = "white",
						width = 10,
						height = 10,
						cornerRadius = 5,
						hmargin = 2,
					}
				end

				element.children = m_panels
			end

			for i,p in ipairs(m_panels) do
				local isConsumed = i > total - consumed
				p.selfStyle.bgcolor = cond(isConsumed, "black", "white")
			end

		end,
	}
end

--Creates a single initiative entry. This consists of a panel with an image, a display of the initiative number, etc.
--Count how many "creatures" an initiative entry stands for. A minion squad
--counts as ONE creature however many minions it has; everything else counts
--per token.
local function CountInitiativeUnits(tokens)
    local count = 0
    local squadsSeen = {}
    for _,tok in ipairs(tokens) do
        local squad = nil
        if tok.properties ~= nil and tok.properties.minion then
            squad = tok.properties:MinionSquad()
        end
        if squad == nil then
            count = count + 1
        elseif not squadsSeen[squad] then
            squadsSeen[squad] = true
            count = count + 1
        end
    end
    return count
end

--Split an initiative entry that stands for several creatures into one entry
--per creature, carrying the old entry's side (player/monster), its
--moved/unmoved state and any priority flag across to each new entry.
--
--Every token has its initiativeGrouping cleared rather than given a fresh
--guid: a squad minion then falls back to the shared MONSTER-<squad> id (so a
--squad stays one entry), and any other token falls back to its own token id,
--which IsEntryPlayer/DescribeEntry can resolve without extra bookkeeping.
local function UngroupInitiativeEntry(info, initiativeid)
    local q = info.initiativeQueue
    if q == nil or q.hidden then
        return
    end

    local oldEntry = q.entries[initiativeid]
    if oldEntry == nil then
        return
    end

    local tokens = InitiativeQueue.GetTokensForInitiativeId(initiativeid, dmhub.allTokens)

    --Capture the effective side before the entry goes away: the old entry may
    --carry no explicit player flag (a hero grouped with its retainer resolves
    --by token), and a retainer's own token is not player controlled, so a
    --recreated entry would otherwise land on the monster side.
    local player = q:IsEntryPlayer(initiativeid)
    local priorityids = q:try_get("priorityids")
    local hadPriority = priorityids ~= nil and priorityids[initiativeid] == true

    local newIds = {}
    local newIdSeen = {}
    for _,tok in ipairs(tokens) do
        if tok.properties ~= nil and tok.properties.initiativeGrouping then
            tok:ModifyProperties{
                description = "Ungroup Initiative",
                execute = function()
                    tok.properties.initiativeGrouping = false
                end,
            }
        end

        local newid = InitiativeQueue.GetInitiativeId(tok)
        if newid ~= nil and not newIdSeen[newid] then
            newIdSeen[newid] = true
            newIds[#newIds+1] = newid
        end
    end

    --Remove first, then recreate: one of the new ids may equal the old one
    --(a hero grouped with its retainer keeps the hero's id) and we want that
    --entry rebuilt with the same copied state as its siblings.
    q:RemoveInitiative(initiativeid)
    if hadPriority then
        priorityids[initiativeid] = nil
    end

    for _,newid in ipairs(newIds) do
        local entry = q:SetInitiative(newid, 0, 0)
        entry.player = player
        entry.round = oldEntry.round
        if hadPriority then
            priorityids[newid] = true
        end
    end

    info.UploadInitiative()
end

function GameHud.CreateInitiativeEntry(self, info, initiativeid, options)

	options = options or {}

	--A function which will conveniently return the token for this entry. If there are multiple tokens (because it's a monster entry)
	--it will just return the first one.
	local GetMatchingToken = function()
		local tokens = self:GetTokensForInitiativeId(info, initiativeid)
		if #tokens > 0 then
			return tokens[1]
		else
			return nil
		end
	end

	local token = GetMatchingToken()
	--if token == nil and not dmhub.isDM then
	--	return nil
	--end

	--this label shows how many tokens this entry represents. Will just be empty text if there is only one token.
	local quantityLabel = gui.Label({
				text = '',
				y = 2,
				margin = 4,
				style = {
					valign = 'bottom',
					halign = 'right',
					textAlignment = 'center',
					hpad = 0,
					width = 'auto',
					height = 'auto',
					fontSize = '30%',
				}
			})

	local bgnameLabel = gui.Label{
		fontFace = "Book",
		halign = "center",
		valign = "bottom",
		vmargin = 0,
		width = "auto",
		height = "auto",
		maxWidth = 64,
		textWrap = false,
		fontSize = 16,
		minFontSize = 6,
	}
	--[[local nameLabel = gui.Label{
		fontFace = "Book",
		halign = "center",
		valign = "bottom",
		vmargin = 0,
		width = "auto",
		height = "auto",
		maxWidth = 64,
		textWrap = false,
		fontSize = 16,
		minFontSize = 6,
		refresh = function(element)
			if token ~= nil and token.properties ~= nil and (token.canControl or not token.namePrivate) then
				element:SetClass("collapsed", false)
				bgnameLabel:SetClass("collapsed", false)

				local bglabel = bgnameLabel

				local textColor = nil
				local squad = token.properties:MinionSquad()
				if squad ~= nil then
				   textColor = DrawSteelMinion.GetSquadColor(squad)
				else
					textColor = token.playerColor
				end

				local text = token:GetNameMaxLength(30)

				if text ~= nil then
					local offsetScale = 0.85 ^ math.max(0, #text - 10)
					bglabel.x = 1.5 * offsetScale
					bglabel.y = 4 - 1.5 * offsetScale
				end

				element.selfStyle.italics = token.namePrivate
				element.selfStyle.brightness = cond(token.namePrivate, 0.8, 1)
				element.text = text

				bglabel.selfStyle.italics = token.namePrivate
				bglabel.selfStyle.brightness = cond(token.namePrivate, 0.8, 1)
				bglabel.text = text

				local lightbg = TokenHud.UseLightBackgroundColor(core.Color(textColor))
				if lightbg then
					bglabel.selfStyle.color = textColor
					element.selfStyle.color = "white"
				else
					bglabel.selfStyle.color = "black"
					element.selfStyle.color = textColor
				end
			else
				element:SetClass("collapsed", true)
				bgnameLabel:SetClass("collapsed", true)
			end
		end,
	}]]

    local m_triggeredActionPanels = {}

    local triggerPanel = gui.Panel{
        halign = "left",
        valign = "bottom",
        flow = "vertical",
        uiscale = 0.8,
        hmargin = 2,
        vmargin = 3,
        width = 24,
        height = 60,
		refresh = function(element)
			if token == nil or (not token.valid) or token.properties.minion then
				element:SetClass("collapsed", true)
				return
			end

			element:SetClass("collapsed", false)

            local charid = token.charid

			local resources = token.properties:GetResources()
			local usage = token.properties:GetResourceUsage(g_triggeredResourceId, "round")
			local expended = (usage >= (resources[g_triggeredResourceId] or 0))

            local children = {}
            local newTriggeredActionPanels = {}
            local triggeredActions = token.properties:GetTriggeredActions()
            for _,action in ipairs(triggeredActions) do
                if action.type == "trigger" then
                    local p = m_triggeredActionPanels[action.guid] or gui.TriggerPanel{
                        classes = {action.type, cond(expended, "expended")},
                        width = 20,
                        height = 20,
                        valign = "bottom",
                        lmargin = 2,
                        vmargin = 1,
                        hover = function(element)
                            element.tooltip = gui.TooltipFrame(action:Render{
                                token = dmhub.GetTokenById(charid),
                            }, {
                                halign = "center",
                                valign = "bottom",
                            })
                        end,
                    }

                    p:SetClass("expended", expended)

                    newTriggeredActionPanels[action.guid] = p
                    children[#children+1] = p
                end
            end

            m_triggeredActionPanels = newTriggeredActionPanels
            element.children = children
        end,
    }

	local closeButton = nil

	--Revert-turn button: only visible while this entry is the current turn.
	--Pressed -> cancels the turn (sends us back to the choose-next-turn state).
	if CanControlInitiative() and TurnCheckpoint.RevertAllowed() then

		closeButton = gui.Button{
            classes = {"closeButton", "revertTurnButton"},
			halign = "right",
			valign = "top",
			hmargin = 2,
			vmargin = 2,
			-- The closeButton kind class auto-binds Escape (escapeActivates=true).
			-- Reverting the current turn from a stray Escape press is far too
			-- destructive, so opt this specific button out of escape activation.
			escapeActivates = false,

			styles = {
				{
					selectors = {"revertTurnButton"},
					hidden = 1,
				},
				{
					selectors = {"revertTurnButton", "parent:turn"},
					hidden = 0,
				},
			},

			hover = gui.Tooltip("Revert Turn"),

			events = {
				click = function(element)
					--Prefer a full checkpoint restore (same as the settings menu's
					--Revert Turn), which undoes any in-turn changes. Fall back to
					--CancelTurn when no snapshot from just before this turn exists.
					local checkpoint = TurnCheckpoint.ForCurrentTurn(info.initiativeQueue)
					if checkpoint ~= nil then
						TurnCheckpoint.Revert(checkpoint)
					elseif info.initiativeQueue ~= nil then
						info.initiativeQueue:CancelTurn(initiativeid)
						info.UploadInitiative()
					end
				end,
			},
		}
	end

	local playerColor = "black"
	if token ~= nil then
		playerColor = token.playerColor.tostring
	end

	local m_bossTurnsPanel = nil
    local m_containerPanel = nil

	--Players can normally only drag initiative cards when they have full control of
	--the initiative bar (the DM, or the "players control initiative" setting). As a
	--special case we also let a non-DM player drag a hero card onto the center
	--"Drag Hero Here" slot to claim that hero's turn. Reassigning an entry between
	--containers stays DM-only, and is never allowed in EotW (CanRearrangeInitiative).
	--
	--We make the card draggable under EXACTLY the conditions selectinitiative accepts
	--the drop (heroes' choose-a-turn phase, an unmoved hero entry) -- NOT token
	--ownership. In Draw Steel any player picks which hero acts next on the heroes'
	--turn, and token.canControl is false for hero tokens that aren't player-controlled
	--(playerControlled=false), which is what was blocking the drag entirely.
	--
	--draggable must be recomputed live (see the refresh handler below): the card is
	--created then cached across refreshes, and eligibility changes as the initiative
	--phase changes, so a value frozen at creation would be wrong.
	local CanDragEntry = function()
		if CanRearrangeInitiative() then
			return true
		end

		local q = dmhub.initiativeQueue
		if q == nil or q.hidden then
			return false
		end

		if not (q:ChoosingTurn() and q:IsPlayersTurn() and q:IsEntryPlayer(initiativeid)) then
			return false
		end

		if InitiativeQueue.LocalUserIsWatching() then
			return false
		end

		local entry = q.entries[initiativeid]
		return entry ~= nil and q:EntryUnmoved(entry)
	end

	--this is the initiative entry panel.
	return gui.Panel({

		classes = {"initiativeEntryPanel"},

		draggable = CanDragEntry(),
		drag = function(element, target)
			if target == nil then
				return
			end

			--Dropping on the center slot claims the turn (same effect as clicking the card
			--when it's eligible to take its turn).
			if target:HasClass("initiativeCenterContainer") then
				if options.selectinitiative ~= nil then
					options.selectinitiative(element)
				end
				return
			end

			--Reassigning an entry between containers is a DM-only reorganization.
			if not CanRearrangeInitiative() then
				return
			end

			if not target:HasClass("initiativeEntryContainer") then
				return
			end

			local entry = info.initiativeQueue.entries[initiativeid]
			if entry ~= nil and entry:try_get("player") ~= target.data.player then
				entry.player = target.data.player
				info.UploadInitiative()
			end
		end,
		canDragOnto = function(element, target)
			if target == nil then
				return false
			end

			--Anyone allowed to drag can drop on the center slot to claim a turn.
			if target:HasClass("initiativeCenterContainer") then
				return true
			end

			--Only DMs (or when players control initiative) may move an entry between
			--containers by dropping on another entry container.
			if CanRearrangeInitiative() and target:HasClass("initiativeEntryContainer") then
				return true
			end

			return false
		end,

		events = {
			click = function(element)

				local tokens = self:GetTokensForInitiativeId(info, initiativeid)
				if tokens ~= nil and #tokens > 0 then
					for i,tok in ipairs(tokens) do
						if i == 1 then
							dmhub.SelectToken(tok.id)
							dmhub.CenterOnToken(tok.id)
						else
							dmhub.AddTokenToSelection(tok.id)
						end
					end
				end
			end,

            rightClick = function(element)
                local q = info.initiativeQueue
                if q == nil or q.hidden or IsEotwGame() then
                    return
                end

                local entry = q.entries[initiativeid]
                if entry == nil then
                    return
                end

                local entries = {}

                if q.currentTurn ~= initiativeid then
                    entries[#entries+1] = {
                        text = "Remove from Initiative",
                        click = function()
                            element.popup = nil
                            info.initiativeQueue:RemoveInitiative(initiativeid)
                            --Removing the last unmoved entry ends the round just as
                            --surely as it taking its turn does.
                            local newRound = info.initiativeQueue:AdvanceRoundIfComplete()
                            info.UploadInitiative()
                            if newRound then
                                self:NewRound()
                            end
                        end,
                    }
                end

                --"Ungroup Initiative" splits a card that stands for several
                --creatures into one card each. Only offered off-turn (splitting
                --the acting entry would orphan currentTurn) and to whoever may
                --reorganize the bar, the same gate as dragging cards between
                --sides. A minion squad counts as a single creature.
                if q.currentTurn ~= initiativeid and CanRearrangeInitiative() then
                    local groupTokens = self:GetTokensForInitiativeId(info, initiativeid)
                    if CountInitiativeUnits(groupTokens) > 1 then
                        entries[#entries+1] = {
                            text = "Ungroup Initiative",
                            click = function()
                                element.popup = nil
                                UngroupInitiativeEntry(info, initiativeid)
                            end,
                        }
                    end
                end

                if q.currentTurn == initiativeid then
                    if TurnCheckpoint.RevertAllowed() then
                        entries[#entries+1] = {
                            text = "Revert Turn",
                            click = function()
                                element.popup = nil
                                --Prefer the full pre-turn snapshot so heroic resources,
                                --stamina, and other start-of-turn side effects are undone
                                --too. CancelTurn alone only rewinds the initiative pointer.
                                local checkpoint = TurnCheckpoint.ForCurrentTurn(q)
                                if checkpoint ~= nil then
                                    TurnCheckpoint.Revert(checkpoint)
                                else
                                    q:CancelTurn(initiativeid)
                                    info.UploadInitiative()
                                end
                            end,
                        }
                    end
                elseif q:EntryUnmoved(entry) then
                    entries[#entries+1] = {
                        text = "Set Has Moved",
                        click = function()
                            element.popup = nil
                            q:SetTurnTaken(entry)
                            --Clearing the last unmoved entry ends the round, so run the
                            --same round-rollover the normal end-of-turn path does.
                            local newRound = q:AdvanceRoundIfComplete()
                            info.UploadInitiative()
                            if newRound then
                                self:NewRound()
                            end
                        end,
                    }
                else
                    entries[#entries+1] = {
                        text = "Set Has Not Moved",
                        click = function()
                            element.popup = nil
                            q:SetTurnNotTaken(entry)
                            info.UploadInitiative()
                        end,
                    }
                end

                element.popup = gui.ContextMenu{
                    entries = entries,
                }
            end,

			refresh = function(element)
				--check if the token still exists. If it doesn't we collapse this entry
				token = GetMatchingToken()
				if token == nil or info.initiativeQueue == nil then
					element.parent:AddClass('collapsed')
                    return
				else
					element.parent:RemoveClass('collapsed')
				end

				--Recompute draggability now that token is resolved: a player can drag
				--a hero card they control onto the center slot to claim its turn, even
				--though the card was created (and cached) while token was still nil.
				element.draggable = CanDragEntry()

				local entry = info.initiativeQueue.entries[initiativeid]
				element:SetClassTree("turntaken", entry ~= nil and entry.round == info.initiativeQueue.round+1)

				if entry ~= nil and entry.turnsPerRound > 1 then
					if m_bossTurnsPanel == nil then
						m_bossTurnsPanel = CreateBossTurnsPanel()
						element:AddChild(m_bossTurnsPanel)
					end

					m_bossTurnsPanel:FireEvent("refreshBossTurns", info.initiativeQueue, entry)
				elseif m_bossTurnsPanel ~= nil then
					m_bossTurnsPanel:DestroySelf()
					m_bossTurnsPanel = nil
				end
			end,

            highlightTokens = function(element, tokens)
                local highlighted = {}
                if tokens ~= nil and #tokens > 0 then
                    for _,token in ipairs(tokens) do
                        highlighted[token.charid] = true
                        dmhub.PulseHighlightToken(token.charid)

                        if token.bottomsheet ~= nil then
                            token.bottomsheet:SetClassTree("highlighted", true)
                        end
                    end
                end

                element.data.highlighted = highlighted
            end,

            dehighlightTokens = function(element)
                local highlighted = element.data.highlighted or {}
                for charid,_ in pairs(highlighted) do
                    local token = dmhub.GetTokenById(charid)
                    if token ~= nil and token.valid and token.bottomsheet ~= nil then
                        token.bottomsheet:SetClassTree("highlighted", false)
                    end
                end
                element.data.highlighted = {}
            end,

			--If we're the DM and the close button is available, then show/hide it when we hover or dehover this panel.
			hover = function(element)
                element:FireEvent("dehighlightTokens")
				local tokens = self:GetTokensForInitiativeId(info, initiativeid)
				if tokens ~= nil and #tokens > 0 then
					for _,tok in ipairs(tokens) do
						dmhub.PulseHighlightToken(tok.id)
					end

                    element:FireEvent("highlightTokens", tokens)
				end

				local tooltip = nil
				if token ~= nil then
					if token.canLocalPlayerSeeName then
						tooltip = creature.TokenDisplayName(token)
					end

					if tooltip == nil or tooltip == '' or token.properties:MinionSquad() ~= nil then
						if dmhub.isDM and token.properties ~= nil and token.properties:GetMonsterType() ~= nil then
							tooltip = token.properties:GetMonsterType()

							if token.properties:MinionSquad() ~= nil and #tokens > 1 then
								local minionType = nil
								local captainType = nil

								for i,tok in ipairs(tokens) do
									if tok.properties ~= nil then
										if tok.properties.minion then
											minionType = tok.properties:GetMonsterType()
										else
											captainType = tok.properties:GetMonsterType()
										end
									end
								end

								if minionType ~= nil then
									tooltip = token.properties:MinionSquad()
									if captainType ~= nil then
										tooltip = string.format("%s\nCaptain: %s", tooltip, captainType)
									end
								end

							end
						else
							tooltip = 'NPC/Monster'
						end
					else
						local playerName = token.playerName
						if playerName ~= tooltip then
							tooltip = string.format('%s (%s)', tooltip, playerName)
						end
					end
				end

				if tooltip ~= nil and tooltip ~= "" then
					gui.Tooltip(tooltip)(element)
				end
			end,

			dehover = function(element)
                element:FireEvent("dehighlightTokens")
			end,
		},

		children = {
			gui.Panel{
				classes = {"initiativeEntryBackground"},
				bgimage = "panels/square.png",
		
				selfStyle = {
					bgcolor = 'white',

					--make the background a nice gradient that is in the player's color.
					gradient = {
						type = 'radial',
						point_a = { x = 0.5, y = 0.8, },
						point_b = { x = 0.5, y = 0, },
						stops = {
							{
								position = 0,
								color = playerColor,
							},

							{
								position = 1,
								color = '#000000',
							},
						}
					},
				},
			},

			--an image which will display the avatar of the token for this initiative entry.
			gui.Panel{
				classes = {"avatar"},
				bgimage = 'panels/square.png',
				height = "100%",
				width = "100%",
				valign = 'top',
				halign = 'center',
				bgcolor = 'white',

				refresh = function(element)
                    m_containerPanel = m_containerPanel or element:FindParentWithClass("initiativeEntryParent")

					--find which token this represents and display their avatar.
					--Also count the number of tokens so we can display the quantity.
					local tokens = self:GetTokensForInitiativeId(info, initiativeid)
					local found = false
					local quantity = 0

					for i,tok in ipairs(tokens) do
						if tok.canSee or tok.playerControlled then

							if found == false then
								token = tok

								--set the image shown here with the current portion of the image.
                                local portrait = token.offTokenPortrait
								element.bgimage = portrait
                                if portrait ~= token.portrait and not token.popoutPortrait then
                                    element.selfStyle.imageRect = nil
                                else
								    element.selfStyle.imageRect = CardPortraitRect(token, CardWidthPercent*0.01, portrait)
                                end
								found = true
							end

							quantity = quantity+1
						end
					end

                    if m_containerPanel ~= nil then
                        m_containerPanel:SetClass("collapsed", not found)
                    end

					--display the quantity here.
					if quantity <= 1 then
						quantityLabel.text = ''
					else
						quantityLabel.text = string.format("x%d", quantity)
					end
				end,

				gui.Panel{

					bgimage = true,
					bgcolor = "#A90004",
					opacity = 0.7,
					width = "100%",
					height = "60%",
					valign = "bottom",

					refresh = function(element)

						local tokens = self:GetTokensForInitiativeId(info, initiativeid)
						if tokens == nil or #tokens == 0 or #tokens > 1 then
							element.selfStyle.height = "0%"
							return
						end

                        if (not tokens[1].canControl) and not tokens[1].isFriendOfPlayer then
							element.selfStyle.height = "0%"
							return
                        end

						--- @type CharacterToken
						local token = tokens[1]
						local healthCalc = 100-(token.properties:CurrentHitpoints()/token.properties:MaxHitpoints())*100
						if healthCalc > 100 then 
							healthCalc = 100
						end
						local health = string.format("%f%%", healthCalc)
						

						element.selfStyle.height = health
						


					end,

				},

			},

			gui.Panel{
				classes = {"initiativeEntryBorder"},
				bgimage = "panels/square.png",
			},

			quantityLabel,
			bgnameLabel,
			--nameLabel,
            triggerPanel,


			--[[gui.Panel{
				classes = {"initiativeArrow"},
				floating = true,
				press = function(element)
				end,
			},]]
		

			closeButton,
		}
	})
end

--This utility function is given an initiative ID and finds the list of tokens that match that initiative ID.
--For a character this will give back that single character token.
--For monsters it will give back all monsters of that type.
function GameHud.GetTokensForInitiativeId(self, info, initiativeid)
    return InitiativeQueue.GetTokensForInitiativeId(initiativeid, dmhub.allTokens)
end

--automatically rebuilds with each save. turn off for graphical work
dmhub.RebuildGameHud()

--a dummy bubble for development:
--gui.ShowDialog(mod, CreateDrawSteelBubble())
