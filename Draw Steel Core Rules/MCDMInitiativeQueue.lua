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

-- The InitiativeQueue records the initiative of any tokens that have been given initiative. It is
-- stored in the Game Document and thus networked between systems. The initiative queue can be nil,
-- which means that there is currently no initiative and players move with free movement.
--
-- The core part of the InitiativeQueue is the entries, which are keyed by 'Initiative ID'.
-- Initiative ID is a string which can be either:
--   - a token id, in which case the initiative entry is for a single token, normally used for characters; or,
--   - a monster type name, with a MONSTER- prefix. In this case the initiative entry represents all monsters of that type.
--
-- The Initiative Queue also stores the current 'round', starting at 1. Generally when the initiative queue is created, it
-- will start at round 1, representing the first round of combat. Initiative entries store the round at which the associated tokens
-- get to move. The "current initiative entry" -- aka whose turn it is -- is the highest initiative that is eligible to move this round.
-- When a token ends their turn, their initiative entry has the current round incremented.

--- @class InitiativeQueue: GameType
--- @field new fun(o?: table): InitiativeQueue
--- @field priorityids? table<string, boolean> Initiative ids that must act before anyone else this round; cleared each round.
--- @field _tmp_prestartInitiativeId? string Initiative id whose prestartturn trigger is firing; set only for that window.
--- @field turnNumber integer Turns started in this combat so far. turn starts again at 1 each round; this does not.
InitiativeQueue = RegisterGameType("InitiativeQueue")

--- @class InitiativeQueueEntry: GameType
--- @field new fun(o?: table): InitiativeQueueEntry
--- @field player? boolean True for a hero entry, false for a monster entry.
--- @field startTurnTimestamp? number|string When this entry's turn began: the ServerTimestamp() sentinel until the server resolves it to a number.
InitiativeQueueEntry = RegisterGameType("InitiativeQueueEntry")

function InitiativeQueue:GameModeInfo()
    return self.GameModesById[self.gameMode] or self.GameModesById["exploration"]
end

--The queue's game mode id, normalised. A saved game can still name a mode that
--has since been removed (Downtime), so anything reading the id rather than the
--info table goes through here or it acts on a mode that no longer exists.
function InitiativeQueue:GameModeId()
    return self:GameModeInfo().id
end

InitiativeQueue.GameModes = {}
InitiativeQueue.GameModesById = {}
InitiativeQueue.gameMode = "exploration"
InitiativeQueue.playersGoFirst = true
InitiativeQueue.playersTurn = false

--The live encounter (a LiveEncounter object, see MCDMEncounter.lua) associated
--with this initiative queue, or false if there is no live encounter. How the
--queue actually acquires a LiveEncounter is handled in a subsequent step.
InitiativeQueue.liveEncounter = false

function InitiativeQueue.RegisterGameMode(info)
    local targetIndex = #InitiativeQueue.GameModes + 1
    for i,mode in ipairs(InitiativeQueue.GameModes) do
        if mode.id == info.id then
            targetIndex = i
            break
        end
    end

    InitiativeQueue.GameModes[targetIndex] = info
    InitiativeQueue.GameModesById[info.id] = info
end

InitiativeQueue.RegisterGameMode{
    id = "exploration",
    text = "Exploration",
}

InitiativeQueue.RegisterGameMode{
    id = "combat",
    hasinitiative = true,
    text = "Draw Steel!",
}

InitiativeQueue.RegisterGameMode{
    id = "respite",
    text = "Respite",
}

dmhub.TokensAreFriendly = function(a,b)
	local initiative = dmhub.initiativeQueue
	if initiative == nil or initiative.hidden then
		return nil
	end

	local playera = initiative:IsEntryPlayer(InitiativeQueue.GetInitiativeId(a))
	local playerb = initiative:IsEntryPlayer(InitiativeQueue.GetInitiativeId(b))

	if playera == nil or playerb == nil then
		return nil
	end

	return playera == playerb
end

InitiativeQueue.turnNumber = 0

--just some default InitiativeQueueEntry values.
InitiativeQueueEntry.round = 0
InitiativeQueueEntry.turn = 0
InitiativeQueueEntry.initiative = 0
InitiativeQueueEntry.dexterity = 0
InitiativeQueueEntry.turnsPerRound = 1
InitiativeQueueEntry.turnsTaken = 0

--Create a new empty initiative queue. Called when the DM starts initiative.
function InitiativeQueue.Create()
	local playersGoFirst = math.random(1, 2) == 1

	-- New encounter -> clear per-encounter villain action consumption.
	if VillainActionState ~= nil then
		VillainActionState.ResetAll()
	end

	return InitiativeQueue.new{
		guid = dmhub.GenerateGuid(),
        playersGoFirst = playersGoFirst,
		playersTurn = playersGoFirst,
		currentTurn = false,
		turn = 1,
		round = 1,
		hidden = false,
        gameMode = "combat",
		entries = CreateTable(),
		--every new queue carries at least a basic empty live encounter (see
		--LiveEncounter.CreateEmpty), so combat systems can rely on the field
		--being a LiveEncounter. The "Draw Steel!" flow replaces it with one
		--built from the chosen authored encounter, or with a seeded empty one
		--for Custom combats (DSInitiativeRoll.lua). Old queues from before
		--this change can still hold false/nil, so readers stay defensive.
		liveEncounter = LiveEncounter.CreateEmpty(),
	}
end

--True when nobody holds the turn and the next one is up for grabs. A currentTurn
--that names an entry no longer in the queue (e.g. left behind by an old Group
--Initiative) counts as nobody, so a wedged queue recovers instead of locking up.
function InitiativeQueue:ChoosingTurn()
	if self.currentTurn == false then
		return true
	end
	return self.entries[self.currentTurn] == nil
end

local ComputeTokensForInitiativeId

--Per-pass results for the whole-hud refresh: one pass asked ~170 times for 13 entries (each
--initiative card, the objective strip's live-combatant counts, whose turn it is).
local g_passTokens = {}
local g_passTokensPass = -1

function InitiativeQueue.GetTokensForInitiativeId(initiativeid, allTokens)
    local allTokensNow = dmhub.allTokens
    if allTokens == nil then
        allTokens = allTokensNow
    end

    --only inside a hud refresh pass (see GameHud.inRefreshPass), and only for the full token
    --list: game logic changes initiativeGrouping and asks again within the same frame.
    local hud = rawget(_G, "GameHud")
    if hud ~= nil and hud.inRefreshPass and allTokens == allTokensNow then
        if g_passTokensPass ~= hud.refreshPass then
            g_passTokensPass = hud.refreshPass
            g_passTokens = {}
        end
        local cached = g_passTokens[initiativeid]
        if cached == nil then
            cached = ComputeTokensForInitiativeId(initiativeid, allTokens)
            g_passTokens[initiativeid] = cached
        end
        --a copy: callers may sort or trim the list they get.
        return { table.unpack(cached) }
    end

    return ComputeTokensForInitiativeId(initiativeid, allTokens)
end

ComputeTokensForInitiativeId = function(initiativeid, allTokens)
	local result = {}

	if string.starts_with(initiativeid, 'MONSTER-') then
		local monsterType = string.sub(initiativeid, 9, -1)

		for k,tok in pairs(allTokens) do
			--IsDMOrPlayerHost: this list is also the mechanical token set for
			--turn processing and the Monster AI on the host, so an invisible
			--monster must not drop out of it there. (Trade-off: the player
			--host's own initiative bar can show an invisible monster's face.)
			--Skip grouped tokens: initiativeGrouping wins in GetInitiativeId, and
			--the grouping scan below collects them. Matching them here too put a
			--squad folded onto its summoner's initiative on its stale MONSTER-
			--entry as well: two cards, one never clearable (report H9EJABBF).
			if tok.properties ~= nil and not tok.properties.initiativeGrouping and (tok.properties:GetMonsterType() == monsterType or tok.properties:MinionSquad() == monsterType) and (IsDMOrPlayerHost() or not tok.invisibleToPlayers) then
				result[#result+1] = tok
			end
		end
    end

    local token = dmhub.GetTokenById(initiativeid)
    if token ~= nil and token.properties ~= nil and token.properties.initiativeGrouping ~= initiativeid then
        result[#result+1] = token
    end

    for k,tok in pairs(allTokens) do
        if tok.properties ~= nil and tok.properties.initiativeGrouping == initiativeid then
            result[#result+1] = tok
        end
    end

    --Every display surface (initiative bar card, turn tooltip, center-on,
    --action-log start-of-turn card) uses result[1] as the group's face, but
    --the list is built in pairs() order, so a group entry could wear any
    --member's portrait - a Goblin Monarch grouped with its Runners showed a
    --Runner as "whose turn it is", a hero showed its retainer. Order the
    --group so its leader comes first: heroes, then the entry's own token,
    --then non-minions, then organization weight (solo/leader above
    --elite/platoon/horde), then name/id so the pick is at least
    --deterministic. Callers that iterate the whole list are unaffected; no
    --caller could rely on the old order, since pairs() never guaranteed one.
    if #result > 1 then
        local orgWeight = { solo = 6, leader = 5, elite = 4, platoon = 3, horde = 2, minion = 1 }
        local function DisplayRank(tok)
            local rank = 0
            --a hero's retainers and summons copy the hero's initiative id into
            --initiativeGrouping, so without these two the monster ranking below
            --ties at 10 and an alphabetical name compare hands over the card.
            if tok.properties.IsHero ~= nil and tok.properties:IsHero() then
                rank = rank + 100
            end
            if tok.charid == initiativeid then
                rank = rank + 50
            end
            pcall(function()
                if not tok.properties.minion then
                    rank = rank + 10
                end
                local org = tok.properties:Organization()
                rank = rank + (orgWeight[org] or 0)
            end)
            return rank
        end
        local ranks = {}
        for _, tok in ipairs(result) do
            ranks[tok.charid] = DisplayRank(tok)
        end
        table.sort(result, function(a, b)
            local ra, rb = ranks[a.charid], ranks[b.charid]
            if ra ~= rb then
                return ra > rb
            end
            if a.name ~= b.name then
                return (a.name or "") < (b.name or "")
            end
            return a.charid < b.charid
        end)
    end

	return result
end

function InitiativeQueue:EntriesUnmoved()

    local allTokens = dmhub.allTokens
	local result = {}
	for k,entry in pairs(self.entries) do
		if entry.round <= self.round and #self.GetTokensForInitiativeId(k, allTokens) > 0 then
			result[k] = entry
		end
	end

    --if we have priorityids then list them as the only ids remaining until
    --they are cleared.
    local priorityids = self:try_get("priorityids")
    if priorityids ~= nil then
        local havePriority = false
        for k,entry in pairs(result) do
            if priorityids[k] == true then
                havePriority = true
                break
            end
        end

        if havePriority then
            for k,entry in pairs(result) do
                if not priorityids[k] then
                    result[k] = nil
                end
            end
        end
    end

	return result
end

function InitiativeQueue:EntryUnmoved(entry)
	return entry.round <= self.round
end

function InitiativeQueue:BothSidesHaveUnmovedEntries()
	local entriesUnmoved = self:EntriesUnmoved()
    local hasPlayers = false
    local hasMonsters = false
    for k,entry in pairs(entriesUnmoved) do
        if self:IsEntryPlayer(k) then
            hasPlayers = true
        else
            hasMonsters = true
        end
    end

    return hasPlayers and hasMonsters
end

--True when the entry has at least one token that is not dead: the same test
--AdvanceRoundIfComplete uses. Dead tokens stay on the map, so EntriesUnmoved
--still lists a wiped group even though it can never take its turn.
local function EntryHasLiveToken(initiativeid, allTokens)
	for _,tok in ipairs(InitiativeQueue.GetTokensForInitiativeId(initiativeid, allTokens)) do
		if tok.properties ~= nil and not tok.properties:IsDead() then
			return true
		end
	end
	return false
end

function InitiativeQueue:IsPlayersTurn()
	local hasPlayers = false
	local hasMonsters = false
	local allTokens = dmhub.allTokens
	local entriesUnmoved = self:EntriesUnmoved()
	for k,entry in pairs(entriesUnmoved) do
		--A wiped group must not hold its side open. With heroes still to act
		--the side would pass to it and nobody would take the turn: EotW has
		--no Director, and the Monster AI only plays groups with someone alive
		--(BYG3QSCH).
		if EntryHasLiveToken(k, allTokens) then
			if self:IsEntryPlayer(k) then
				hasPlayers = true
			else
				hasMonsters = true
			end
		end
	end

	if hasPlayers and not hasMonsters then
		return true
	end

	if hasMonsters and not hasPlayers then
		return false
	end

	return self.playersTurn
end

function InitiativeQueue:SelectTurn(initiativeid)
	local entry = self.entries[initiativeid]
	if entry == nil then
		print("Error: Initiativeid not found", initiativeid)
		return
	end

	--Revert Turn's snapshot (and Turn Rewind's first entry) must be of the board
	--before this turn starts.
	TurnCheckpoint.BeforeSelectTurn(self)
	--Turn Rewind is a prototype: a failure in it must never stop the turn starting (76C77DP6).
	local ok, err = pcall(TurnRewind.BeforeSelectTurn, self, initiativeid)
	if not ok then
		print("TurnRewind:: BeforeSelectTurn failed:", err)
	end

	entry.turn = self.turn
	self.turn = self.turn + 1
	self.turnNumber = self.turnNumber + 1
	entry.startTurnTimestamp = ServerTimestamp()

	self.currentTurn = initiativeid

	--timers counted by the turn counter (an effect made between turns) run out here.
	creature.ClearLapsedEffectsOnAllTokens("endturn")
end

--for a token give the initiative id. This is the token id if the token is a
--unique character, or the monster type if the token is a monster.
function InitiativeQueue.GetInitiativeId(token)
    if token == nil or token.properties == nil then
        return nil
    end

    --initiativeGrouping wins so the DM can deliberately put several squads (or a
    --squad plus other tokens) on a single shared initiative. Forming a squad
    --clears initiativeGrouping on its members so they fall through to the shared
    --squad id below unless explicitly grouped again.
    if token.properties.initiativeGrouping then
        return token.properties.initiativeGrouping
    end

	local squadid = token.properties:MinionSquad()
	if squadid ~= nil then
		return 'MONSTER-' .. dmhub.SanitizeDatabaseKey(squadid)
	end

	return token.id
end

function InitiativeQueue:CancelTurn(initiativeid)
	local entry = self.entries[initiativeid]
	if entry ~= nil then
		entry.turn = self.turn + 1
	end

	self.turn = self.turn-1
	self.turnNumber = self.turnNumber - 1
	self.currentTurn = false
end

function InitiativeQueue:SetPriority(initiativeid)
    local priorityids = self:get_or_add("priorityids", {})
    priorityids[initiativeid] = true
end

--True while this entry holds a turn given out of order (SetPriority) that it hasn't ended yet.
---@param initiativeid string|nil
---@return boolean
function InitiativeQueue:HasPriority(initiativeid)
    local priorityids = self:try_get("priorityids")
    return priorityids ~= nil and initiativeid ~= nil and priorityids[initiativeid] == true
end

function InitiativeQueue.SetTurnNotTaken(self, entry)
    entry.round = self.round
end

function InitiativeQueue.SetTurnTaken(self, entry)
	--A card shared by a solo and its minions takes the solo's turns. Reading
	--each member in turn let whichever came last decide, often a 1-turn minion.
	local tokens = self.GetTokensForInitiativeId(entry.initiativeid)
	if tokens ~= nil and #tokens > 0 then
		local mostTurns = nil
		for _,tok in ipairs(tokens) do
			if tok ~= nil and tok.properties ~= nil then
				local turns = tok.properties:TurnsPerRound()
				if mostTurns == nil or turns > mostTurns then
					mostTurns = turns
				end
			end
		end
		if mostTurns ~= nil and mostTurns ~= entry.turnsPerRound then
			entry.turnsPerRound = mostTurns
		end
	end

	entry.endTurnTimestamp = ServerTimestamp()
	if entry.turnsPerRound > 1 then
		if entry.round < self.round then
			entry.turnsTaken = 0
			entry.round = self.round
		end
		entry.turnsTaken = entry.turnsTaken + 1
		if entry.turnsTaken >= entry.turnsPerRound then
			entry.round = self.round+1
			entry.turnsTaken = 0
		end
	else
		entry.round = self.round+1
	end
end

--End a token's turn and go to the next turn.
function InitiativeQueue.NextTurn(self, initiativeid)
    local priorityids = self:try_get("priorityids")
    local hadPriority = self:HasPriority(initiativeid)
    if priorityids ~= nil then
        priorityids[initiativeid] = nil
    end

	--find this entry and increment the round it moves at.
	local entry = self.entries[initiativeid]
	if entry ~= nil then
        local startTimestamp = entry:try_get("startTurnTimestamp")
        local turnDuration = (startTimestamp ~= nil and type(startTimestamp) == "number") and TimestampAgeInSeconds(startTimestamp) or nil

        local isPlayer = self:IsEntryPlayer(initiativeid)
        local tokenName = "unknown"
        local isHero = false
        local tokens = self.GetTokensForInitiativeId(initiativeid)
        if tokens ~= nil and #tokens > 0 then
            local tok = tokens[1]
            if tok.properties:IsHero() then
                isHero = true
                local classInfo = tok.properties:GetClass()
                tokenName = classInfo and classInfo.name or "hero"
            else
                tokenName = tok.properties:try_get("monster_type", "monster")
            end
        end

        --Connected users right now (same test encounter_complete uses), so a
        --turn from a solo test can be told apart from one in a live session.
        local usercount = 0
        pcall(function() usercount = CountLoggedInUsers() end)

        track("turn_end", {
            --the join key to encounter_complete / hero_role_fallback.
            battleid = self:try_get("guid"),
            usercount = usercount,
            turnDurationSeconds = turnDuration and math.floor(turnDuration) or nil,
            tokenName = tokenName,
            isHero = isHero,
            isDirector = isPlayer == false,
            roundNumber = self.round,
            turnInRound = entry.turn,
            dailyLimit = 100,
        })

        InitiativeQueue.SetTurnTaken(self, entry)

        --Per-encounter monster-group stat: this group completed a real turn.
        --Runs once here (on the client that ends the turn) for non-player
        --entries only; the "Set Has Moved" skip path calls SetTurnTaken
        --directly and so deliberately records nothing, which is what lets the
        --victory screen detect groups that died before ever acting.
        if self:IsEntryPlayer(initiativeid) == false then
            LiveEncounter.TrackMonsterGroupTurn(initiativeid)
        end
	end

	self.currentTurn = false

	--A priority turn (e.g. the kobolds' Set the Initiative) is slotted in out of order, so it
	--doesn't use up a side's pick: the side due to pick next still picks.
	if not hadPriority then
		self.playersTurn = not self.playersTurn
	end

	return self:AdvanceRoundIfComplete()
end

--Are there any entries still to move this round? If not, increment the round.
--Returns true if the round was advanced.
--
--Any code path that marks an entry as having moved -- or removes it from the
--queue -- must call this, not just NextTurn: otherwise the last outstanding
--entry can be cleared with the round counter left behind (and NextRound's
--malice/villain-action/round-start side effects never fire).
--
--An entry only holds the round open if it has at least one LIVE token. Dead
--tokens are still returned by GetTokensForInitiativeId (they stay on the map),
--so a wiped monster group would otherwise block the round forever -- which is
--what forces Directors to reach for "Set Has Moved" in the first place.
--creature:IsDead defaults to false, so an unrecognised token type is treated as
--live and blocks the round rather than being silently skipped.
function InitiativeQueue:AdvanceRoundIfComplete()
	local allTokens = dmhub.allTokens
	local haveLiveEntries = false

	for k,v in pairs(self.entries) do
		local live = false
		for _,tok in ipairs(self.GetTokensForInitiativeId(k, allTokens)) do
			if tok.properties ~= nil and not tok.properties:IsDead() then
				live = true
				break
			end
		end

		if live then
			if v.round <= self.round then
				return false
			end
			haveLiveEntries = true
		end
	end

	--Everything in the queue is dead or gone: combat is over, so don't award
	--malice or announce a new round.
	if not haveLiveEntries then
		return false
	end

	self:NextRound()
	return true
end

function InitiativeQueue.NextRound(self)
	self.playersTurn = self.playersGoFirst
	self.round = self.round+1
	self.turn = 1
    self.priorityids = nil

    local maliceInfo = {}
    local maliceGain = self:CalculateMaliceGain(maliceInfo)
    
    CharacterResource.SetMalice(CharacterResource.GetMalice() + maliceGain, string.format("+%d malice (Round %d, %d heroes present)", maliceGain, maliceInfo.round, maliceInfo.numHeroes))
    CharacterResource.SetVillainActions(1)

    audio.DispatchSoundEvent("UI.RoundStart")
end

function InitiativeQueue:CalculateMaliceGain(notes)
    local numHeroes = 0
    local allTokens = dmhub.allTokens
	for k,v in pairs(self.entries) do
        if self:IsEntryPlayer(k) then
            local tokens = self.GetTokensForInitiativeId(k, allTokens)
            for _,tok in ipairs(tokens) do
                if tok.properties:IsHero() and not tok.properties:IsDead() then
                    numHeroes = numHeroes + 1
                end
            end
        end
    end

    if notes ~= nil then
        notes.numHeroes = numHeroes
        notes.round = self.round
    end

    return numHeroes + self.round
end

--does this initiative id have an entry?
function InitiativeQueue.HasInitiative(self, initiativeid)
	local entry = self.entries[initiativeid]
	return entry ~= nil
end

function InitiativeQueue:IsEntryPlayer(initiativeid)
	local entry = self.entries[initiativeid]
	if entry == nil then
		return nil
	end

	if entry:has_key("player") then
		return entry.player
	end

	if string.starts_with(entry.initiativeid, 'MONSTER-') then
		return false
	end

	local token = dmhub.GetCharacterById(entry.initiativeid)
	if token == nil then
        if string.starts_with(entry.initiativeid, 'PLAYERS-') then
            return true
        end
		return false
	end

	return token.playerControlled
end

function InitiativeQueue:DescribeEntry(initiativeid)
	local entry = self.entries[initiativeid]
	if entry == nil or entry:has_key("description") == false then
		--use the key, not entry.initiativeid: entry is nil on the first branch.
		if string.startswith(initiativeid, 'MONSTER-') then
			return string.sub(initiativeid, 9)
		else
			local token = dmhub.GetCharacterById(initiativeid)
			if token ~= nil then
				return (token.isObject and creature.TokenDisplayName(token)) or token.description
			end
		end
		return "Unknown, possibly deleted character"
	end

	return entry.description
end

--set the initiative for a given initiative id, creating an entry if necessary.
--also optionally set the token's dexterity, which is used for tie breakers.
function InitiativeQueue.SetInitiative(self, initiativeid, value, dexterity)
	local entry = self.entries[initiativeid]
	if entry == nil then
		entry = InitiativeQueueEntry.new{
			round = self.round,
			initiativeid = initiativeid,
			initiative = value,
			dexterity = dexterity or 0,
		}

		if GameHud.instance and GameHud.instance:has_key("initiativeInterface") then
			local tokens = self.GetTokensForInitiativeId(initiativeid)
			if tokens ~= nil and #tokens > 0 then
				--A map object's token is named after its art; show the object's own Name field instead.
				entry.description = (tokens[1].isObject and creature.TokenDisplayName(tokens[1])) or tokens[1].description

				local turnsPerRound = tokens[1].properties:TurnsPerRound()
				if turnsPerRound ~= InitiativeQueueEntry.turnsPerRound then
					entry.turnsPerRound = turnsPerRound
				end
			end
		end
	else
		entry.initiative = value
		if dexterity ~= nil then
			entry.dexterity = value
		end
	end

	self.entries[initiativeid] = entry
    return self.entries[initiativeid]
end

--remove an initiative entry, if it exists.
function InitiativeQueue.RemoveInitiative(self, initiativeid)
	self.entries[initiativeid] = nil
end

--given an entry in the initiative queue, return 'ord', a number which is higher
--the closer to the front of the initiative queue the entry is.
function InitiativeQueue:GetEntryOrd(entry)
    if entry == nil then
        return 0
    end
	local currentTurn = entry.initiativeid == self.currentTurn
	return cond(currentTurn, 10000000, 0) + -entry.round*1000 + self:GetEntryOrdAbsolute(entry)
end

function InitiativeQueue:GetEntryOrdAbsolute(entry)
    if entry == nil then
        return 0
    end
	local currentTurn = entry.initiativeid == self.currentTurn
	return entry.round + cond(currentTurn, 0.001, 0) - entry.turn*0.0001
end

--get the entry for the first item in the initiative queue -- i.e. whose turn it currently is.
function InitiativeQueue:GetFirstInitiativeEntry()
	return self.entries[self.currentTurn]
end

function InitiativeQueue:HasHadTurn(initiativeid)
	local entry = self.entries[initiativeid]
	if entry == nil then
		return nil
	end

	return entry.round > self.round
end

--LocalUserIsWatching(): true for an observer of an Encounter of the Week game
--(in control of no hero, and not the host), who runs no part of the combat.
--- @return boolean
function InitiativeQueue.LocalUserIsWatching()
	local eotw = rawget(_G, "EncounterOfTheWeekGame")
	local narrative = rawget(_G, "EncounterNarrative")
	return eotw ~= nil and narrative ~= nil and eotw.IsEotwGame() and narrative.LocalUserIsObserver()
end

--Claim-turn helpers.
--
--Historically the whole "claim this entry's turn" sequence lived inline in the
--initiative bar's per-entry click closure (MCDMInitiativeBar selectinitiative),
--so nothing else could reuse it. It is pulled out here so other surfaces (e.g.
--the Director's multi-monster overview) can gate and perform a claim through
--one code path. The bar now calls these; the observable behaviour is unchanged.
--
--Claiming is a BROADCAST and is not reversible: it uploads the queue to every
--client, runs BeginTurn (start-of-turn triggers) for every token in the entry,
--and posts a player-visible start-of-turn chat card. Callers must therefore only
--claim at a genuine commit point, never from a browse/preview click.
--
--CanClaimTurn(initiativeid, options): true when a claim of this entry is legal
--right now. Mirrors the bar's gate exactly: with control of initiative the
--claim is always allowed; without it, the queue must be choosing a turn, it must
--be the players' side to act, the entry must be unmoved this round, and the
--entry must be a player entry. options.canControlInitiative lets the caller
--supply the control check (the bar's setting-backed one); it defaults to
--dmhub.isDM.
function InitiativeQueue.CanClaimTurn(initiativeid, options)
	local q = dmhub.initiativeQueue
	if q == nil or q.hidden then
		return false
	end

	--default is the real hosting check: programmatic callers (the AI, the
	--EotW host automation) pass no options and must be able to claim monster
	--entries on a player host. UI callers all pass the setting-backed check.
	local canControl = IsDMOrPlayerHost()
	if options ~= nil and options.canControlInitiative ~= nil then
		canControl = options.canControlInitiative
	end

	if canControl == false and ((not q:ChoosingTurn()) or (not q:IsPlayersTurn()) or (not q:EntriesUnmoved()[initiativeid]) or (not q:IsEntryPlayer(initiativeid))) then
		return false
	end

	if canControl == false and InitiativeQueue.LocalUserIsWatching() then
		return false
	end

	return true
end

--ClaimTurn(initiativeid, options): performs the claim. Returns true if the claim
--was carried out, false if CanClaimTurn refused it. Uses the live queue
--(dmhub.initiativeQueue), never a captured one, because a captured queue can be
--stale after a turn transition and would make SelectTurn a silent no-op.
--options.canControlInitiative is forwarded to CanClaimTurn.
function InitiativeQueue.ClaimTurn(initiativeid, options)
	if not InitiativeQueue.CanClaimTurn(initiativeid, options) then
		return false
	end

	local q = dmhub.initiativeQueue
	--CanClaimTurn above returned false for a nil queue.
	---@cast q -nil
	q:SelectTurn(initiativeid)
	dmhub:UploadInitiativeQueue()

	InitiativeQueue.BeginTurnForEntry(initiativeid)

	return true
end

--BeginTurnForEntry(initiativeid): the start-of-turn half of a claim. Runs
--BeginTurn (start-of-turn triggers, heroic resource gains, aura/effect expiry)
--for every token in the entry and posts the start-of-turn chat card. Call it
--right after SelectTurn + UploadInitiativeQueue; any path that selects a turn
--without it silently skips everything that happens at the start of a turn.
function InitiativeQueue.BeginTurnForEntry(initiativeid)
	--Every token sharing this initiative id begins its turn (a minion squad or
	--monster group claims as one). Use the initiative id itself rather than any
	--per-entry initiativeid field: group entries do not populate the latter.
	local tokens = InitiativeQueue.GetTokensForInitiativeId(initiativeid, dmhub.allTokens)
	local tokenIds = {}
	for _,tok in ipairs(tokens) do
		if tok.properties ~= nil then
			tok.properties:BeginTurn()
			tokenIds[#tokenIds+1] = tok.charid
		end
	end

	if #tokenIds > 0 and StartOfTurnChatMessage ~= nil then
		chat.SendCustom(StartOfTurnChatMessage.new{
			tokenids = tokenIds,
		})
	end
end

function InitiativeQueue:CurrentInitiativeId()
	if self.hidden or self:ChoosingTurn() then
		return nil
	end

	local entry = self:GetFirstInitiativeEntry()
	if entry ~= nil then
		return entry.initiativeid
	end

	return nil
end

--get the tokenid of the character whose turn it is currently.
function InitiativeQueue:CurrentPlayer()
	if self.hidden then
		return nil
	end

	local entry = self:GetFirstInitiativeEntry()

	if entry == nil or string.startswith(entry.initiativeid, 'MONSTER-') then
		return nil
	end

	return entry.initiativeid
end

--gets a unique ID for the round of combat this token considers it to be.
--This controls when resources for the token are refreshed. In DS they refresh on a round
--basis so it's just the round ID.
function InitiativeQueue:GetRoundIdForToken(token)
	if self.hidden then
		return nil
	end

	return self:GetRoundId()
end

--gets a unique ID for this round in this combat.
function InitiativeQueue:GetRoundId()
	if self.hidden then
		return nil
	end

	return string.format('%s-%d', self.guid, self.round)
end

--gets a unique ID for this turn in this combat.
function InitiativeQueue:GetTurnId()
	if self.hidden then
		return nil
	end

	local entry = self:GetFirstInitiativeEntry()
	if entry == nil or entry.initiativeid == nil then
		return nil
	end

	return string.format("%s-%s-%d", self:GetRoundId(), entry.initiativeid, entry.turnsTaken)
end

--called by DMHub to query the current combat round. zero-based result.
function GetCombatRound(initiativeQueue)
	if initiativeQueue == nil or initiativeQueue.hidden then
		return 0
	end

	return initiativeQueue.round - 1
end


--make it so when we adde from the bestiary if initiative is active we roll initiative for them.
dmhub.RegisterEventHandler("spawnFromBestiary", function(charids)
    if dmhub.initiativeQueue ~= nil and not dmhub.initiativeQueue.hidden then

        local attempts = 20

        local addToInitiative
        addToInitiative = function()
            local tokens = {}
            for _,charid in ipairs(charids) do
                local token = dmhub.GetTokenById(charid)
                print("SPAWN:: FIND:", charid, token)
                if token == nil then
                    if attempts <= 0 then
                        return
                    end

                    attempts = attempts - 1
                    dmhub.Schedule(0.1, addToInitiative)
                    return
                end
                tokens[#tokens+1] = token
            end

            if #tokens > 0 then
                dmhub.selectedTokens = tokens
                Commands.rollinitiative()
            end
        end

        addToInitiative()
    end 
end)

--Per-client combat performance: every machine in a fight measures its own frame
--times from combat start to combat end and sends one `encounter_perf` event,
--joined to the Director's encounter_complete on battleid. encounter_complete is
--only ever sent from the Director's machine, so it cannot say how the players'
--machines fared; this can, and records which hero classes this client was
--playing and how busy the map got. A slow poll rather than a panel monitor, so it
--runs whatever UI is up.
local g_perfWindowKey = "encounter"
local g_perfBattle = nil --{battleid, round, joinedRound, peakTokens, peakHeroes, peakSummoned, classes}

local function SampleEncounterPerf(battle, queue)
    battle.round = queue.round
    local tokens, heroes, summoned = 0, 0, 0
    for _, tok in pairs(dmhub.allTokens or {}) do
        tokens = tokens + 1
        if tok.summonerid ~= nil then
            summoned = summoned + 1
        end
        local props = tok.properties
        if props ~= nil and props:IsHero() then
            heroes = heroes + 1
            if tok.ownerId == dmhub.userid then
                --IsHero() means the properties are a character.
                local hero = props --[[@as character]]
                local classInfo = hero:GetClass()
                battle.classes[classInfo and classInfo.name or "hero"] = true
            end
        end
    end
    battle.peakTokens = math.max(battle.peakTokens, tokens)
    battle.peakHeroes = math.max(battle.peakHeroes, heroes)
    battle.peakSummoned = math.max(battle.peakSummoned, summoned)
end

local function FinishEncounterPerf(battle)
    local stats = dmhub.EndPerfWindow(g_perfWindowKey)
    --a combat opened and closed again, or one this client barely watched.
    if stats == nil or stats.focusedSeconds < 30 then
        return
    end

    local classes = {}
    for name, _ in pairs(battle.classes) do
        classes[#classes + 1] = name
    end
    table.sort(classes)

    local usercount = 0
    pcall(function() usercount = CountLoggedInUsers() end)

    track("encounter_perf", {
        battleid = battle.battleid,
        director = dmhub.isDM,
        host = dmhub.isDMOrPlayerHost,
        heroClasses = table.concat(classes, ","),
        heroesControlled = #classes,
        rounds = battle.round,
        --joined (or reloaded) after round 1: the window missed the start.
        joinedRound = battle.joinedRound,
        usercount = usercount,
        peakTokens = battle.peakTokens,
        peakHeroes = battle.peakHeroes,
        peakSummoned = battle.peakSummoned,
        seconds = math.floor(stats.seconds),
        focusedSeconds = math.floor(stats.focusedSeconds),
        frames = stats.frames,
        meanMs = stats.meanMs,
        p50Ms = stats.p50Ms,
        p90Ms = stats.p90Ms,
        p95Ms = stats.p95Ms,
        p99Ms = stats.p99Ms,
        maxMs = stats.maxMs,
        hitches = stats.hitches,
        hitchSeconds = stats.hitchSeconds,
        slowFrames = stats.slowFrames,
        refreshRate = stats.refreshRate,
        vsyncCount = stats.vsyncCount,
        targetFrameRate = stats.targetFrameRate,
        dailyLimit = 20,
    })
end

local function PollEncounterPerf()
    local queue = dmhub.initiativeQueue
    if queue ~= nil and (queue.hidden or dmhub.isLobbyGame or dmhub.harnessMode ~= nil) then
        queue = nil
    end
    local battleid = queue ~= nil and queue:try_get("guid") or nil

    if g_perfBattle ~= nil and g_perfBattle.battleid ~= battleid then
        FinishEncounterPerf(g_perfBattle)
        g_perfBattle = nil
    end

    if queue ~= nil and battleid ~= nil then
        if g_perfBattle == nil then
            dmhub.BeginPerfWindow(g_perfWindowKey)
            g_perfBattle = {
                battleid = battleid,
                round = queue.round,
                joinedRound = queue.round,
                peakTokens = 0,
                peakHeroes = 0,
                peakSummoned = 0,
                classes = {},
            }
        end
        SampleEncounterPerf(g_perfBattle, queue)
    end

    dmhub.Schedule(2, PollEncounterPerf)
end

dmhub.Schedule(2, PollEncounterPerf)
