local mod = dmhub.GetModLoading()


--This file implements the important Creature type, which is a base type for both characters and monsters.

--- @class GameSystem: GameType
--- @field new fun(o?: table): GameSystem
GameSystem = RegisterGameType("GameSystem")

--Observers of play, by id, so a reload of the observing mod replaces its observer
--instead of adding a second one.
local g_playObservers = {}

--- Registers functions told about things that happen in play, for code that keeps a
--- record of it. handlers holds a function per moment, any of:
---   began(ability, casterToken, targets, options): a cast has its castid and its
---     symbols.cast, before anything is paid or resolved. A triggered ability whose steps
---     are all instant reports began and finished together, after its steps have run.
---   finished(ability, casterToken, options): a cast ended. options.abort means it
---     was cancelled and options.atexit that it stopped with an error.
---   damage(creature, info): Stamina or temporary Stamina was hit. info: landed, lost,
---     raw, damagetype, source, cast, startofturn.
---   heal(creature, regained, note, recovered): Stamina went up by regained. recovered is
---     "winded" or "dying" if that ended it.
---   resource(creature, key, before, after, refreshType, note): a resource a record of
---     play follows changed on a creature.
---   globalresource(resourceid, before, after, note): a shared resource changed.
---   forcedmove(creature, info): another creature moved it. info: kind, distance, falling,
---     collision, walls, path (a list of {x, y, floor, altitude}, start first), cast,
---     collidewithobject (it hit an object or wall), collidedwith (the creatures it hit),
---     stability (nil or {requested, stability, ignored}). A move that never happened has
---     distance 0 and stopped = true, plus immune = true, or requested and stability (numbers)
---     when stability took off the whole move.
---   teleported(creature, info): an ability teleported it. info: distance, cast.
---   fell(creature, info): it landed from a fall. info: distance, in squares. This comes a
---     moment after the move that caused it, outside any cast.
---   threshold(creature, state, info): the creature became "winded", "dying" or "killed".
---     info: source, cast.
---   minionsdied(creature, info): minion deaths were confirmed. info: squad, killed, left, cast,
---     damage (all types together), each (one minion's Stamina).
---   temporarystamina(creature, before, after, note): the pool grew.
---   staminaset(creature, before, after, note): Stamina was set to a number, not dealt
---     or healed (a sheet field, a Set Stamina step).
---   wavedeployed(info): reinforcements arrived. info: name (the wave's), tokens (the
---     tokens spawned). Only on the client that deployed them.
---   spoilerrevealed(info): the Director revealed a spoilered roll modifier to players.
---     info: key, name, description, tokenid (whose modifier, or nil).
---   spoilervisibility(key, revealed): the Director's eye shows or hides such a modifier.
---   turnreverted(info): Revert Turn or Turn Rewind restored the board, on the client that
---     did it. info: since (server ms the checkpoint was taken), turnkey (Turn Rewind only:
---     the turn, so stepping back and forward within it is one record), turn (Revert Turn
---     only: {encounter, round, turn} of the turn undone), point (Turn Rewind only: the
---     rewindpoint table it went back to).
---   rewindpoint(point): Turn Rewind recorded a point it can go back to, on the client
---     keeping the rewind. An observer may remember what it needs by the point table.
---   effectstarted(creature, info): a condition or ongoing effect began. info: conditionid
---     or ongoingeffectid, duration, source; renewed = true when the creature already had
---     it and this application only renewed it; instanceid = an ongoing effect's instance.
---   effectsended(creature, ended, cause): conditions and ongoing effects ended. ended is
---     a list of {conditionid} or {ongoingeffectid}; cause is what EndingEffects was told.
---   conditionimmune(creature, conditionid, source): an infliction was stopped by immunity. source:
---     the name of the modifier granting it, or nil. A silent immunity is not reported.
---   resisted(creature, text, stopped): a potency test was resisted. text and stopped are
---     as in potency's info.
---   captain(creature, info): the Director made a creature a squad's captain. info: squad.
---   potency(creature, info): a potency test was made, resisted or not. info: attrid,
---     letter (M, A, R, I, P), value (the creature's), gate, resisted, text (what it gates),
---     stopped (gated text another behavior applies, after a "#").
---   typedmessage(text): an ability step posted the note its author typed (its chatMessage),
---     inside the cast that ran it.
---   note(creature, title, detail): a note card was posted for a creature (an Action Log
---     Note step, a bonus a modifier added), inside a cast or not.
---   saved(creature, info): a saving throw landed. info: name, passed, total, target,
---     atturnend, options (the options of the cast that rolled it), rollInfo and details
---     (the finished roll, which say who may see it).
---   tested(creature, info): a test was rolled. info: name, total, tier, dice, natural,
---     edges, banes, characteristic ({name, value} or nil), sources, privacy, cause (cast id),
---     overridden (nil or {by, dicetier} when someone chose the tier after the roll).
---   opposed(creature, info): an opposed roll against this target. info: attacker,
---     defender (the two totals), cast.
---   tablerolled(roller, info): a roll on a table finished; roller may be nil. info: table,
---     rolled, dice, result, overridden, cause, project, rollInfo, details.
---   diceroll(rollInfo, kind): a free roll from chat (kind "chat") or the Dice panel
---     ("power", "d3", "d6", "d10" or "custom"), on the client that rolled.
---   awarded(creature, info): it was awarded something, on the client that gave it.
---     info.kind: "victories", "renown" or "wealth" (with before, after), "item" (name,
---     quantity) or "title" (name).
---   persistenceended(creature, abilityname, reason): a persistent ability stopped. reason:
---     "chose", "targetsgone" or "damage" (Persistent Magic's 5 times Reason in one turn).
---   combatbegan(info): combat started. info: queue (the initiative queue), mapid,
---     heroesFirst, rolled (the Draw Steel die, or nil when no die decided it).
---   encounterended(creature): runs for each creature as combat ends.
---   turnended(creature): a creature's turn ended.
---   resting(creature), rested(creature): a long rest is about to start, and has ended.
---   montage(info): info.kind: "counter" (the Director moved one: name, counter, before,
---     after, limit), "test" (heroid, total, tier, entry, option), "threat" (name, applied)
---     or "ended" (successes, failures, unvanquished, tests).
---   downtime(info): points on a downtime project. info: kind ("roll" or "adjust"), project,
---     ownerid, total, before, after, goal, milestone, completed; a roll adds rollerid,
---     rollername, followerid, natural.
---   negotiation(info): a moment in a negotiation. info: kind, npc, raw, interest, patience
---     and bands (each {before, after}), plus what that kind adds (see NegotiationRun.Note).
--- None may yield. Any may fail: a broken observer is logged and play carries on.
--- @param id string Unique name for this observer.
--- @param handlers table<string, function>
function GameSystem.RegisterPlayObserver(id, handlers)
	g_playObservers[id] = handlers
end

--How many GameSystem.HandEdit calls are running (they can nest).
local g_handEditDepth = 0

--- Runs a change a person made by hand (a sheet field, the Stamina bar, the condition
--- menu) so play observers can tell it from one the rules made: while fn runs,
--- GameSystem.IsHandEdit() is true. Wrap only the change itself; fn must not yield.
--- @param fn function
function GameSystem.HandEdit(fn)
	g_handEditDepth = g_handEditDepth + 1
	--xpcall with a traceback, so an error from fn still reaches the log with its stack.
	local ok, err = xpcall(fn, debug.traceback)
	g_handEditDepth = g_handEditDepth - 1
	if not ok then
		error(err, 0)
	end
end

--- True while a change made by hand (GameSystem.HandEdit) is running.
--- @return boolean
function GameSystem.IsHandEdit()
	return g_handEditDepth > 0
end

--The cast a GameSystem.ForCast call is running on behalf of, if any.
local g_scopedCast = nil

--- Runs fn as part of a cast from outside its coroutine, e.g. a roll dialog spending surges
--- when its Roll button is clicked, so play observers can file the change under that cast
--- (ActivatedAbility.CurrentCastInfo() only sees the cast's own coroutine). fn must not yield.
--- @param cast table|nil The cast (symbols.cast); nil runs fn as is.
--- @param fn function
function GameSystem.ForCast(cast, fn)
	local outer = g_scopedCast
	g_scopedCast = cast or outer
	--xpcall with a traceback, so an error from fn still reaches the log with its stack.
	local ok, err = xpcall(fn, debug.traceback)
	g_scopedCast = outer
	if not ok then
		error(err, 0)
	end
end

--- The cast the running GameSystem.ForCast call names, or nil outside one.
--- @return table|nil
function GameSystem.ScopedCast()
	return g_scopedCast
end

--- Tells every observer that something happened. Safe in hot code: it costs a table
--- lookup per observer, and a failure in one stops nothing.
--- @param moment string
function GameSystem.NotifyPlayObservers(moment, ...)
	for id,handlers in pairs(g_playObservers) do
		local fn = handlers[moment]
		if fn ~= nil then
			local ok, err = pcall(fn, ...)
			if not ok then
				print("GameSystem:: play observer failed:", id, moment, err)
			end
		end
	end
end

--- @class StatHistoryEntry
--- @field note nil|string
--- @field disposition nil|string
--- @field set nil|number|string
--- @field timestamp number
--- @field userid string
--- @field attackerid nil|string
--- @field refreshid nil|string

--- @class StatHistory: GameType Keeps history of a stat.
--- @field new fun(o?: table): StatHistory
--- @field entries StatHistoryEntry[] The list of entries the stat history has.
--- @field _tmp_owner nil|creature Set while a history from GetStatHistory is not yet attached to its creature.
--- @field _tmp_key nil|string The property key the history attaches under on _tmp_owner.
StatHistory = RegisterGameType("StatHistory")

function StatHistory.Create()
	return StatHistory.new{
		entries = {}
	}
end

--- append a stat history entry. data is a table which might include note = string description and set = value.
--- timestamp and userid are filled in here.
--- @param data table
function StatHistory:Append(data)
	--A new history from GetStatHistory is only stored on its creature here, at its first
	--entry. That happens inside the caller's ModifyProperties, so the whole record uploads.
	local owner = self:try_get("_tmp_owner")
	if owner ~= nil then
		local key = self._tmp_key --[[@as string]]
		local existing = owner:try_get(key)
		--Two reads of the same stat can each make an unsaved history. Whichever appends
		--first is saved, and later appends go to the saved one.
		if existing ~= nil and existing ~= self and existing.typeName == "StatHistory" then
			existing:Append(data)
			return
		end
		self._tmp_owner = nil
		self._tmp_key = nil
		owner[key] = self
	end

	data["timestamp"] = ServerTimestamp()
	data["userid"] = dmhub.userid

	--we have a limit of 8 entries, so evict the oldest one.
	local maxEntries = 8
	local evictKey = nil
	local evictTime = nil
	for k,v in pairs(self.entries) do
		maxEntries = maxEntries-1
		if type(v.timestamp) == "number" and (evictKey == nil or v.timestamp < evictTime) then
			evictTime = v.timestamp
			evictKey = k
		end
	end

	if evictKey ~= nil and maxEntries <= 0 then
		self.entries[evictKey] = nil
	end

	self.entries[dmhub.GenerateGuid()] = data
end

--- Gets a formatted history display.
--- @return {color: string, when: string, who: string, value: number, note: string}
function StatHistory:GetHistory()
	local orderedEntries = {}
	for k,v in pairs(self.entries) do
		orderedEntries[#orderedEntries+1] = v
	end

	table.sort(orderedEntries,
		function(a,b)
			if type(a.timestamp) == "number" and type(b.timestamp) == "number" then
				return a.timestamp < b.timestamp
			end

			return type(b.timestamp) == "number"
		end
	)

	local result = {}
	for i,v in ipairs(orderedEntries) do
		local color = '#ccccccff'
		if v.disposition == 'good' then
			color = '#ccffccff'
		elseif v.disposition == 'bad' then
			color = '#ffccccff'
		end
		result[#result+1] = {
			who = dmhub.GetDisplayName(v.userid),
			color = color,
			when = DescribeServerTimestamp(v.timestamp),
			value = v.set,
			note = v.note or "Manually set",
		}
	end

	return result
end

--- The history entries.
--- @return StatHistoryEntry[]
function StatHistory:Entries()
	return self.entries
end

--- Get the timestamp of the most recent entry with the given attackerid and disposition.
--- @param attackerid string
--- @param disposition string
--- @return nil|number
function StatHistory:MostRecentTimestamp(attackerid, disposition)
	local timestamp = nil
	for _,entry in pairs(self.entries) do
		if entry.attackerid == attackerid and entry.disposition == disposition then
			if timestamp == nil or entry.timestamp > timestamp then
				timestamp = entry.timestamp
			end
		end
	end

	return timestamp
end

--- @class CharacterAttribute: GameType
--- @field new fun(o?: table): CharacterAttribute
--- @field baseValue nil|number Base (unmodified) value of this attribute.
--- @field id nil|string Attribute id (e.g. "str", "dex", "int").
--- @field name nil|string Display name (e.g. "Strength").
CharacterAttribute = RegisterGameType("CharacterAttribute")


--- Given a number of a modifier returns it as a string, with a + or - on the front as appropriate.
--- @param num number
--- @return string
function ModifierStr(num)
	if num >= 0 then
		return string.format("+%d", math.tointeger(num))
	else
		return string.format("%d", math.tointeger(num))
	end
end

CharacterAttribute.baseValue = 10

--- Gets the value of the attribute
--- @return number
function CharacterAttribute:Value()
	return math.floor(self.baseValue)
end

--- Gets the modifier for the attribute
--- @return number
function CharacterAttribute:Modifier()
	local n = CharacterAttribute.Value(self)
	return GameSystem.CalculateAttributeModifier(self, n)
end

--- Gets the modifier string for the attribute.
--- @return string
function CharacterAttribute.ModifierStr(self)
	local result = CharacterAttribute.Modifier(self)
	if result > 0 then
		return '+' .. result
	else
		return '' .. result
	end
end

--- @class creature: GameType
--- @field new fun(o?: table): creature
--- @field max_hitpoints number The creature's maximum hitpoints (stamina in Draw Steel).
--- @field temporary_hitpoints nil|number Current temporary hitpoints.
--- @field damage_taken nil|number Total damage taken so far.
--- @field currentMoveType string The creature's active movement mode (e.g. "walk", "fly", "swim").
--- @field ceilingCling boolean True while clinging upside down to the ceiling (only meaningful while currentMoveType is "climb").
--- @field creatureSize nil|string The creature's size override, or nil to use default.
--- @field selectedLoadout integer The currently active loadout index.
--- @field numLoadouts integer Total number of available loadouts.
--- @field walkingSpeed nil|number Optional explicit walking speed override.
--- @field movementSpeeds table<string, number> Map of movement type id to speed (for non-walk modes).
--- @field attributes table<string, CharacterAttribute> The creature's attribute objects keyed by attribute id.
--- @field innateActivatedAbilities ActivatedAbility[] Abilities this creature always has.
--- @field innateLegendaryActions any[] Legendary actions this creature always has.
--- @field innateLanguages table<string, boolean> Languages this creature innately knows, keyed by language id.
--- @field innateEquipmentProficiencies table<string, {proficiency: string}> Innate equipment proficiencies.
--- @field innateAttacks AttackDefinition[] Innate attack definitions for this creature.
--- @field monster_category nil|string|string[] The monster category or categories for this creature.
--- @field nameGenerator string The name generator table id to use for this creature.
--- @field footprintStyle nil|string Body trait: the footprint style id this creature picked (nil = its ancestry's, else Feet). Read via GetBodyTrait.
--- @field bloodColor nil|string Body trait: "red", "green" or "none" (nil = its ancestry's, else red). Read via GetBodyTrait.
--- @field disguiseTraits nil|table<string, string> Body traits of the creature this one last disguised itself as; used while the disguised attribute is up.
--- @field sizes string[] Available creature sizes, populated by the game system.
--- @field sizeToNumber table<string, number> Maps size id to a numeric size index.
--- @field proficientWithAllWeapons boolean If true the creature is proficient with all weapons.
--- @field movementTypeInfo {id: string, name: string, tense: string, verb: string, icon: string}[] Ordered list of movement type descriptors.
--- @field movementTypeById table<string, {id: string, name: string, tense: string, verb: string, icon: string}> Movement type descriptors keyed by id.
--- @field movementTypes string[] Ordered list of movement type ids.
--- @field movementTypesTable table<string, boolean> Set of valid movement type ids.
--- @field attributesInfo table<string, {id: string, description: string, order: number}> Registered attribute metadata keyed by attribute id.
--- @field attributeIds string[] Ordered list of registered attribute ids.
--- @field attributeDropdownOptions {id: string, text: string}[] Attribute options for use in dropdowns.
--- @field attributeDropdownOptionsWithNone {id: string, text: string}[] Attribute options including a leading "None" entry.
--- @field savingThrowInfo table<string, SavingThrowInfo> Registered saving throw metadata keyed by id.
--- @field savingThrowIds string[] Ordered list of registered saving throw ids.
--- @field savingThrowDropdownOptions {id: string, text: string, order: number}[] Saving throw options for use in dropdowns.
--- @field SavingThrowMod fun(self: creature, saveid: string): number Total saving throw modifier. Implemented by character and monster (not TargetableObject).
--- @field SavingThrowProficiency fun(self: creature, saveid: string): string Proficiency key for a saving throw. Implemented by character and monster.
--- @field HasSavingThrowProficiency fun(self: creature, saveid: string): boolean Implemented by character and monster.
--- @field SkillMod fun(self: creature, skillInfo: nil|{id: string, attribute: string}): number Total skill modifier. Implemented by character and monster.
--- @field HasSkillProficiency fun(self: creature, skillInfo: {id: string}): boolean|string|nil Truthy when proficient. Implemented by character and monster.
--- @field resourceid string Id of this creature's heroic (character) or malice (monster) resource; a class default on both.
--- @field monster_type? string Monsters: the specific monster type, e.g. "Goblin Sniper".
--- @field monster_subtype? string Monsters: optional free-text subtype.
--- @field playerName? string Monsters: a player-given name that overrides monster_type as the naming basis.
--- @field keywords? table<string, boolean> Monsters: keyword set (e.g. Humanoid=true).
--- @field role? string Monsters: role, e.g. "Elite Controller"; "follower" for followers.
--- @field groupid? string Monsters: MonsterGroup (band) id, or "none".
--- @field followerType? string Followers: "artisan", "sage" or "retainer".
--- @field availableRolls? integer Followers: downtime rolls available.
--- @field creatureTemplates? string[] Monsters: ids of creatureTemplates rows applied to this creature.
--- @field skillRatings? table<string, boolean|number> Monsters: skill id -> true (proficient) or a fixed rating.
--- @field savingThrowRatings? table<string, number> Monsters: saving throw id -> rating.
--- @field negotiation? MCDMNegotiation Negotiation stats, added on demand to NPCs.
--- @field minionSquad? string Name of the minion squad this monster (minion or captain) belongs to.
--- @field squadpos? {x: number, y: number} Minions: locked squad-formation offset.
--- @field damage_taken_seq? integer Minions: sequence stamp of the last squad damage write.
--- @field damage_taken_minion_count? integer Minions: squad size when damage_taken_seq was stamped.
--- @field minHeroes? integer Encounter monsters: only appears with at least this many heroes.
--- @field encounterPlacementId? string Encounter builder: placement id of the staged group this token was spawned for.
--- @field encounterSpawnSlot? integer Encounter builder/waves: flat spawn slot within the group.
--- @field encounterSpawnMonster? string Encounter builder: bestiary id spawned into this slot.
--- @field encounterStaged? boolean Encounter builder: true while the token is a staged (not yet started) placement.
--- @field encounterStagedBy? string Encounter builder: userid of the Director who staged it.
--- @field encounterSourceId? string Encounter prep: id of the saved encounter whose play spawned this token.
--- @field encounterWaveId? string Encounter waves: id of the wave that spawned this token.
--- @field encounterGroupIndex? integer Encounter waves: index of the group within the authored encounter.
--- @field isDuplicate? boolean Set on tokens created by the Duplicate summon behavior.
--- @field duplicateSourceId? string Duplicates: charid of the token that was duplicated.
--- @field hiddenInvisibilityApplied? boolean Legacy: true when the old Hidden sync set invisibleToPlayers; cleared (and the token revealed) by the host on refresh.
--- @field eotwAllyOf? string Encounter of the Week: charid of the hero this ally belongs to.
--- @field eotwReinforcement? string Encounter of the Week: id of the reinforcements section this monster arrived with.
--- @field eotwBaseLevel? integer Encounter of the Week: the Level this monster spawned at, before level balancing (ApplyLevelBoost).
--- @field eotwBaseEV? number Encounter of the Week: this monster's EV when it spawned, for level balancing's strongest-first order.
--- @field eotwMarket? table|false Encounter of the Week town heroes: the hero's Arcane Market visit since their last encounter (EotwMarket.lua).
--- @field eotwPerished? table<string, boolean> Encounter of the Week town heroes: the games whose consumables have already perished.
--- @field followers? table Characters: follower entries (legacy shape, migrated by validation).
--- @field levelOverride? integer Characters: minimum character level (slow start / level picker).
--- @field levelUpSeen? integer Heroes: Level up has shown pages up to this Level; it shows one for each Level above (set when a respite raises the Level; HeroBuildPools.lua).
--- @field rungSeen? integer Heroes: how far through the slow-start steps of 1st Level Level up has shown them (2-4 = that step, 5 = all of 1st Level; set when the Director's /slowstartlevel chat command moves a Hero).
--- @field extraLevelInfo? table Characters: additional level data; read via ExtraLevelInfo().
--- @field mtime? number|string Characters: ServerTimestamp when the character was created (the placeholder string until the server resolves it).
--- @field originalid? string Characters: the charid the character was created with.
--- @field characterFeatures? CharacterFeature[] Custom features added directly to this creature.
--- @field availableTriggers? table<string, ActiveTrigger> Triggered abilities currently offered to this creature, keyed by id.
--- @field inventory? table<string, {quantity: number, slots: nil|{slot: number, quantity: nil|number}[], price: nil|number}> Map of item id to quantity info.
--- @field equipment? table<string, string> Map of equipment slot id to item id.
--- @field resources? table<string, CharacterResource> Resource usage keyed by resource id.
--- @field persistentAbilities? Persistence[] Persistent abilities this creature is maintaining.
--- @field damageEntries? table<string, {id: string, damage: number, heal: nil|number, attackerid: nil|string, damage_type: nil|string, sound: nil|string, timestamp: number|string, seq: nil|integer}> Recent damage records keyed by id.
--- @field concentrationList? Concentration[] Active concentration entries.
--- @field activeReactions? {guid: string, ability: string, targets: table, timestamp: number|string}[] Recently activated reactions (creature:ActivateReaction); entries older than 60s are pruned on the next activation.
--- @field temporary_hitpoints_effect? string Ongoing effect id that granted the current temporary hitpoints.
--- @field tempHitpointsEndEffect? boolean End temporary_hitpoints_effect when the temporary hitpoints run out.
--- @field temporary_hitpoints_source? string Tokenid of whoever granted the current temporary stamina.
--- @field innateConditionImmunities? table<string, boolean> Condition ids this creature is innately immune to.
--- @field customAlignment? string Free-text alignment (5e sheet / importer).
--- @field customInnateLanguage? string Free-text extra innate language (5e sheet).
--- @field monsterSpellcasting? CharacterModifier Monster spellcasting modifier (5e sheet / importer).
--- @field actionbar? table<string, table<string, integer>> Action bar ordering: tab -> ability id -> slot index.
--- @field languageSpeaking? string Language id the creature is currently speaking in chat.
--- @field gold? number Legacy gold amount; read via GetGold (0 when absent).
--- @field pendingFinishLater? table<string, FinishLaterRecord> Abilities used this turn with targets left to finish (Double Strike), keyed by ability guid. See "Finish targets later" in MCDMActivatedAbility.lua.
--- @field _tmp_freeMovement? boolean Transient: movement in progress is not charged against speed.
--- @field _tmp_suppressTeleportEvent? boolean Transient: suppress the teleport event for the next teleport.
--- @field _tmp_portalForcedMoveDest? string Transient: loc string a forced move is taking this creature to through a portal.
--- @field _tmp_forcedMovementCast? ActivatedAbilityCast Transient: the cast forcing this creature's current movement.
--- @field _tmp_squadParticipants? table<string, boolean> Transient: charids of squad members joining the current squad invoke.
--- @field _tmp_hiddenFromPlayers? boolean Transient: read by the engine; players (not the Director or its controllers) do not see the token (CharacterToken.hiddenFromLocalViewer).
--- @field _tmp_squadParticipantsTurn? string Transient: turn key _tmp_squadParticipants was stamped on.
--- @field _tmp_aiReactionOutbox? table<string, string> Transient: AI reaction requests awaiting delivery, id -> JSON.
--- @field _tmp_runawayStacks? integer Transient: Runaway Expansion growth stacks.
--- @field _tmp_runawayGrewRound? integer Transient: round the Runaway Expansion last grew.
creature = RegisterGameType("creature")

--- @class monster:creature
--- @field new fun(o?: table): monster
--- @field description string Display name for the monster type (e.g. "Monster").
--- @field savingThrowRatings table<string, number> Saving throw id -> rating (set by monster.CreateNew).
monster = RegisterGameType("monster", "creature")

--- @alias Creature creature
--- @alias Monster monster

creature._tmp_debug = false
creature._tmp_concealed = false

--ngameupdate stamp of the last update in which an invisibility modifier marked this
--creature as concealed. Lets GetActiveModifiers count invisibility toward "Concealed"
--when filtering modifiers, even though invisibility can only stamp from OnTokenRefresh,
--which runs after the modifier list is rebuilt.
creature._tmp_concealedInvisibleUpdate = -10

creature.max_hitpoints = 1
creature.temporary_hitpoints = 0

--these will be populated by the game system.
creature.sizes = {
}
creature.sizeToNumber = {}

creature.proficientWithAllWeapons = false
creature.treatAsObject = false

dmhub.SetTokenSize = function(tok, sizeid)
	if tok.properties == nil then
		return
	end

	tok:ModifyProperties{
		description = "Resized token",
		execute = function()
			tok.properties:SetSizeOverride(sizeid)
		end,
	}
end

--- Override the creature's size.
--- @param sizeid string
function creature:SetSizeOverride(sizeid)
	self.creatureSize = sizeid
end

creature.movementTypeInfo = {

	{
		id = "walk",
		text = "Walk",
		name = "Walk",
		tense = "Walks",
		verb = "Walking",
		icon = "panels/character-sheet/walking-boot.png",
	},

	{
		id = "swim",
		text = "Swim",
		name = "Swim",
		tense = "Swims",
		verb = "Swimming",
		icon = "icons/icon_sport/icon_sport_70.png",
		hasAltitude = true,
	},

	{
		id = "fly",
		text = "Fly",
		name = "Fly",
		tense = "Flies",
		verb = "Flying",
		icon = "panels/character-sheet/fluffy-wing.png",
		hasAltitude = true,
	},

	{
		id = "climb",
		text = "Climb",
		name = "Climb",
		tense = "Climbs",
		verb = "Climbing",
		icon = "icons/icon_sport/icon_sport_69.png",
		hasAltitude = true,
	},

	{
		id = "burrow",
		text = "Burrow",
		name = "Burrow",
		tense = "Burrows",
		verb = "Burrowing",
		icon = "panels/character-sheet/burrow.png",
		hasAltitude = true,
	},
    {
        id = "teleport",
        text = "Teleport",
        name = "Teleport",
        tense = "Teleports",
        verb = "Teleporting",
		icon = "game-icons/teleport.png",
    },
}

creature.damage_taken = 0
creature.movementTypeById = {}
creature.movementTypes = {}
creature.movementTypesTable = {}

for _,info in ipairs(creature.movementTypeInfo) do
	creature.movementTypes[#creature.movementTypes+1] = info.id
	creature.movementTypesTable[info.id] = true
	creature.movementTypeById[info.id] = info
end

creature.currentMoveType = "walk"

--Set by the engine when a climber at the ceiling tries to climb higher; see IsClingingToCeiling.
creature.ceilingCling = false

creature.innateActivatedAbilities = {}
creature.innateLegendaryActions = {}

--- Returns itself.
--- @return Creature
function creature:GetCreature()
	return self
end


--- returns a list of categories the monster is in. Returns at least one category.
--- @param base_only boolean|nil
--- @return string[]
function creature:GetMonsterCategoryList(base_only)
	local cat = self:try_get("monster_category")
	local result
	if cat == nil or (type(cat) == "table" and #cat == 0) then
		result = {"monster"}
	elseif type(cat) == "string" then
		result = {cat}
	else
		result = cat
	end


    if not base_only then
        local mods = self:GetActiveModifiers()
        local symbols = GenerateSymbols(self)
        for i,mod in ipairs(mods) do
            result = mod.mod:ModifyCreatureTypes(mod, symbols, result)
        end
    end

	return result
end

--- Gets information about the creature's current movement type.
--- @return {id: string, name: string, tense: string, verb: string, icon:string}
function creature:CurrentMoveTypeInfo()
	return creature.movementTypeById[self:CurrentMoveType()]
end

--- The creature's movement type.
--- @return string
function creature:CurrentMoveType()
    --The ground move type (walk vs swim) is derived from the token's position, so the cache must
    --expire whenever the token could have moved. Invalidate() clears it, but that path is gated to
    --once per dmhub.ngameupdate (see RefreshToken) and is skipped when another refresh already ran
    --this tick -- which left the swim/walk icon stale by one move when entering/leaving water. Stamp
    --the cache with dmhub.ngameupdate and recompute whenever the stamp is out of date: ngameupdate
    --only advances on a game-state change (every move is one) and never while idle, so this recomputes
    --exactly when the position could have changed and is otherwise free.
    local groundMoveType = rawget(self, "_tmp_groundMoveType")
    if groundMoveType == nil or rawget(self, "_tmp_groundMoveTypeUpdate") ~= dmhub.ngameupdate then
        local token = dmhub.LookupToken(self)
        groundMoveType = "walk"
        if token ~= nil then
            --for now we just prefer ground over water. This check to get the speed of each is pretty expensive.
            local preferWater = false -- self:GetSpeed("swim") >= self:GetSpeed("walk")
            groundMoveType = token:GetGroundMoveType(preferWater)
            self._tmp_groundMoveType = groundMoveType
            self._tmp_groundMoveTypeUpdate = dmhub.ngameupdate
        end
    end

	if self.currentMoveType ~= "walk" and self.currentMoveType ~= "swim" and self:GetSpeed(self.currentMoveType) <= 0 and self:GetSpeed("walk") > 0 then
		return groundMoveType
	end

    if self.currentMoveType == "walk" or self.currentMoveType == "swim" then
        return groundMoveType
    end

	return self.currentMoveType
end

--- Set the creature's current movement type.
--- @param movetype string
function creature:SetCurrentMoveType(movetype)
	self.currentMoveType = movetype

	--clinging is a kind of climbing, so any other move type lets go of the ceiling.
	if movetype ~= "climb" and self:try_get("ceilingCling") then
		self.ceilingCling = nil
	end
end

--- Set the creature's current movement type and uploads it to the cloud..
--- @param movetype string
function creature:SetAndUploadCurrentMoveType(movetype)
	local tok = dmhub.LookupToken(self)
	if tok ~= nil then
		tok:ModifyProperties{
			description = "Set Move Type",
			undoable = false,
			combine = true,
			execute = function()
				tok.properties:SetCurrentMoveType(movetype)
			end,
		}
	end
end

--- The creature's current movement speed using its current movement type.
--- @return number
function creature:CurrentMovementSpeed()
	local result = self:GetSpeed(self:CurrentMoveType())
	if result == 0 then
		--if we are in a movement mode we can't perform, just return the walking speed.
		--Every foot we move will count as an extra foot though, but that is handled seperately.
		return math.max(0, self:WalkingSpeed())
	end
	return math.max(0, result)
end

--- if we are using this movement type, what will our speed be at it?
--- shown to users but generally not used in rules, as it's not doing the 'proper' thing
--- of making swimming or climbing work like difficult terrain.
--- @param movementType string
--- @return number
function creature:GetEffectiveSpeed(movementType)
	local speed = self:GetSpeed(movementType)
	if speed == 0 then
		return self:WalkingSpeed()/2
	end

	return speed
end

--- something that multiplies our movement based on e.g. dashing or being restrained.
--- @return number
function creature:MovementMultiplier()
	return self:CalculateAttribute("movementMultiplier", 1)
end

--- The creature's base movement speed with the given movement type (nil means walking).
--- @param movementType string|nil
--- @return number
function creature:GetBaseSpeed(movementType)
	if movementType == 'speed' or movementType == 'walk' or movementType == nil then
		return self:BaseWalkingSpeed()
	end

	local result
	if self:has_key('movementSpeeds') then
		result = (self.movementSpeeds[movementType] or 0)*self:MovementMultiplier()
	else
		result = 0
	end

	return result

end

--- If the creature has a fly speed.
--- @return boolean
function creature:CanFly()
	--Set for the moment of a voluntary drop (Drop to Ground): the engine turns
	--any fall into flight for a creature that can fly.
	if self:try_get("_tmp_droppingToGround", false) then
		return false
	end
	return self:GetSpeed("fly") > 0
end

--- If the creature is currently flying.
--- @return boolean
function creature:IsFlying()
	return self:CurrentMoveType() == "fly"
end

--- If the creature has a swim speed.
--- @return boolean
function creature:CanSwim()
	return self:GetSpeed("swim") > 0
end

--- If the creature has a burrow speed.
--- @return boolean
function creature:CanBurrow()
	return self:GetSpeed("burrow") > 0
end

--- If the creature can teleport.
--- @return boolean
--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMCreature.lua:2078
function creature:CanTeleport()
    return false
end
--]==]

--- If the creature can climb at all. (Don't have to have a climb movement type)
--- @return boolean
function creature:CanClimb()
    return not self:try_get("_tmp_prone")
end

--- Determines the fall animation type for this creature at a given height.
--- The engine calls this when a fall begins to decide the animation style.
--- @param height number The fall distance in game units
--- @return string "clumsy" (tumble + impact) or "onfeet" (flip + clean landing)
function creature:GetFallType(height)
    print("FALL::", height)
    if height - self:CalculateNamedCustomAttribute("Fall Reduction") < 2 then
        return "onfeet"
    end

    return "clumsy"
end

--- The maximum number of squares this creature can fall without taking damage
--- or being knocked prone. From the Falling rule a fall of N squares is unsafe
--- iff (N - Fall Reduction) >= 2, so the safe distance is Fall Reduction + 1.
--- Landing in water lowers the effective height by a further 4 squares, so pass
--- inWater = true for a drop that ends in water. A creature immune to fall
--- damage (Stop Fall Damage >= 1) can safely drop any distance.
--- The engine uses this to climb down the unsafe part of a descent and only
--- drop the distance that is safe.
--- @param inWater boolean|nil true if the drop lands in water
--- @return number
function creature:SafeFallDistance(inWater)
    if self:CalculateNamedCustomAttribute("Stop Fall Damage") >= 1 then
        return 1000000
    end
    local safe = self:CalculateNamedCustomAttribute("Fall Reduction") + 1
    --inWater may arrive as a boolean (from Lua) or as 1/0 (marshalled from the engine).
    if inWater == true or inWater == 1 then
        safe = safe + 4
    end
    return safe
end

--- The damage this creature would take from a fall of fallDist squares, per the
--- Falling rule: 2 damage per effective square fallen (capped at 50 before
--- reductions) minus Fall Damage Reduction. Landing in water lowers the
--- effective height by 4 squares. Zero when the fall is within the creature's
--- safe distance or it is immune to fall damage (Stop Fall Damage >= 1).
--- Used by targeting previews to show the predicted damage number; the actual
--- damage is still dealt by the Falling global rule when the fall resolves.
--- @param fallDist number Fall distance in squares
--- @param inWater boolean|nil true if the fall lands in water
--- @return number
function creature:PredictedFallDamage(fallDist, inWater)
    if fallDist == nil or fallDist <= 0 then
        return 0
    end
    if self:CalculateNamedCustomAttribute("Stop Fall Damage") >= 1 then
        return 0
    end
    local speed = fallDist
    if inWater == true or inWater == 1 then
        speed = speed - 4
    end
    local effective = speed - self:CalculateNamedCustomAttribute("Fall Reduction")
    if effective < 2 then
        return 0
    end
    local damage = math.min(50, effective * 2) - self:CalculateNamedCustomAttribute("Fall Damage Reduction")
    if damage < 0 then
        damage = 0
    end
    return damage
end

--- The damage the Collision global rule deals this creature when forced movement slams it
--- into something with `speed` squares of the move left: 1 a square, 2 more against an object
--- or wall plus the pusher's bonus for pushing into objects, less its forced movement damage
--- reduction. Used by previews and the Monster AI; the damage itself is dealt by the rule.
--- @param speed number Squares of the move left at the collision
--- @param withObject boolean It hit an object or a wall rather than a creature
--- @param pusher nil|creature Who made the move
--- @param movementType nil|string "push", "pull", "slide"...; the pusher's bonus is only for "push"
--- @return number
function creature:PredictedCollisionDamage(speed, withObject, pusher, movementType)
    if self:CalculateNamedCustomAttribute("No Damage From Forced Movement") >= 1 then
        return 0
    end
    if withObject and self:CalculateNamedCustomAttribute("NoDamageFromForcedMovementWithObjects") >= 1 then
        return 0
    end
    local damage = speed
    if withObject then
        damage = damage + 2
        if pusher ~= nil and movementType == "push" then
            damage = damage + pusher:CalculateNamedCustomAttribute("BonusPushDamageIntoObjects")
        end
    end
    return math.max(0, damage - self:CalculateNamedCustomAttribute("Forced Movement Damage Reduction"))
end

--- Plays a single footstep sound matching the landing surface type.
--- Called by the engine for on-feet landings on solid ground.
--- @param surfaceType number The surface type ID from TileGameRules
function creature:PlayLandingFootstep(surfaceType)
    local soundName = "Foot.Generic_Generic"
    if AudioSurfaceTypes ~= nil then
        local entry = AudioSurfaceTypes.surfaces[surfaceType]

        --Map Markup footsteps (MapMarkupPanel.lua): a landing on a PAINTED
        --footstep region keeps that surface; on any other ground the map's
        --default footstep surface, when one is set, overrides the
        --tile-derived surface. Mirrors AudioMain's TokenMovingOnPath. The
        --Settings-registry check keeps this quiet (no engine error log)
        --when the MapMarkup module, which registers the setting, isn't
        --loaded.
        --A map with several appearances (map variations) may give the
        --selected one its own default, which stands in for the map-wide
        --default - including 0, "use tile surfaces", so a non-nil variation
        --answer never falls through to the map-wide setting.
        local painted = nil
        local variationDefault = nil
        pcall(function()
            local markup = rawget(_G, "MapMarkupFootsteps")
            local token = dmhub.LookupToken(self)
            if markup ~= nil and token ~= nil and token.loc ~= nil then
                painted = markup.GetPaintedSurfaceAt(token.floorid, token.loc.x, token.loc.y)
            end
            if markup ~= nil and markup.GetVariationDefaultSurface ~= nil and token ~= nil then
                variationDefault = markup.GetVariationDefaultSurface(token.floorid)
            end
        end)
        if painted ~= nil and AudioSurfaceTypes.surfaces[painted] ~= nil then
            entry = AudioSurfaceTypes.surfaces[painted]
        elseif variationDefault ~= nil then
            if AudioSurfaceTypes.surfaces[variationDefault] ~= nil then
                entry = AudioSurfaceTypes.surfaces[variationDefault]
            end
        else
            local settingsTable = rawget(_G, "Settings")
            if settingsTable ~= nil and settingsTable["markup:footstepdefault"] ~= nil then
                local ok, defaultSurface = pcall(function()
                    return tonumber(dmhub.GetSettingValue("markup:footstepdefault"))
                end)
                if ok and defaultSurface ~= nil and AudioSurfaceTypes.surfaces[defaultSurface] ~= nil then
                    entry = AudioSurfaceTypes.surfaces[defaultSurface]
                end
            end
        end

        if entry ~= nil and entry.sound ~= nil then
            soundName = entry.sound
        end
    end
    audio.FireSoundEvent(soundName, { volume = 0.4, tokenid = dmhub.LookupTokenId(self) })
end

--- Whether this creature is a natural climber (climb speed >= walk speed).
--- Used to determine eligibility for climbers-only surfaces.
--- @return boolean
function creature:IsClimber()
    return self:GetSpeed("climb") >= self:GetSpeed("walk")
end


--- Calculates the movement cost to climb a height difference.
--- Positive heightDifference is an ascent: a single step up (a slope) is free,
--- but a climb of 2 or more pays the full cost for EVERY square of height gained
--- (no free first tile) -- 1 per square for a climber, 2 per square otherwise.
--- Negative heightDifference is a descent (climbing down): every tile down costs
--- movement, with no free tile.
--- @param heightDifference number
--- @return number
function creature:CostToClimb(heightDifference)
    if heightDifference < 0 then
        local descent = -heightDifference
        if self:IsClimber() then
            return descent
        else
            return descent*2
        end
    end

    --A single step up (a slope) is free; a climb of 2 or more pays the full cost
    --for every square of height gained, with no free first tile.
    if heightDifference <= 1 then
        return 0
    end

    if self:IsClimber() then
        return heightDifference
    else
        return heightDifference*2
    end
end

--- Get speed with this movement type.
--- @param movementType string
--- @return number
function creature:GetSpeed(movementType)
	if movementType == 'walk' or movementType == nil then
		return self:WalkingSpeed()
	end

    if self:try_get("_tmp_prone") and movementType ~= "teleport" then
        --non-walking movement is not possible while prone.
        return 0
    end

	local result
	if self:has_key('movementSpeeds') then
		result = (self.movementSpeeds[movementType] or 0)
        --in draw steel if you have flying then you can fly at your full speed.
        if result ~= 0 then
            return self:WalkingSpeed()
        end
	else
		result = 0
	end

    local canUseMovementType = self:CalculateAttribute(movementType, result)
    local result = self:WalkingSpeed()

    if (canUseMovementType or 0) <= 0 then
        if movementType == "climb" then
            result = math.floor(result/2)
        else
            result = 0
        end
    end

	return result
end

--- Sets the creature's movement speed.
--- @param movementType string
--- @param value number
function creature:SetSpeed(movementType, value)
	if type(value) ~= "number" then
		local i1,i2,num = string.find(value, "(%d+)ft")
		if num ~= nil then
			value = num
		end
	end

	if movementType == 'walk' then
		self.walkingSpeed = tonumber(value) or self:try_get("walkingSpeed", 0)
		return
	end

	if not self:has_key('movementSpeeds') then
		self.movementSpeeds = {}
	end

	self.movementSpeeds[movementType] = tonumber(value)
end


--- Get a list of modifications to our speed.
--- Returns a list of descriptions of active speed modifications for the given movement type.
--- @param movementType? string nil (or 'walk') describes the base speed.
--- @return {key: string, value: string, previous: number, current: number, temporal: nil|boolean}[]
function creature.DescribeSpeedModifications(self, movementType)
	if movementType == 'walk' or movementType == nil then
		movementType = 'speed'
	end
	return self:DescribeModifications(movementType, self:GetBaseSpeed(movementType))
end

--- Returns movement difficulty level. 0 means no difficulties; positive values indicate extra cost per step.
--- @return number
function creature:MovementDifficulty()
	return self:CalculateAttribute("movementDifficulty", 0)
end

--- Gets a CharacterAttribute with all active modifications applied.
--- @param attrid string
--- @return CharacterAttribute
function creature:GetAttribute(attrid)
	local baseValue = self:GetBaseAttribute(attrid).baseValue

	local val = self:CalculateAttribute(attrid, baseValue)

	local attrAdd = self:try_get("attributesBonusAdd")
	if attrAdd ~= nil and attrAdd[attrid] then
		val = val + attrAdd[attrid]
	end

	local attrOverride = self:try_get("attributesOverride")
	if attrOverride ~= nil and attrOverride[attrid] ~= nil then
		val = attrOverride[attrid]
	end

	return CharacterAttribute.new{
		id = attrid,
		baseValue = val,
	}
end

--- The creature's modifier for the given attribute.
--- @param attrid string
--- @return number
function creature:AttributeMod(attrid)
	return self:GetAttribute(attrid):Modifier()
end

--- @return nil|string
function creature:GetMonsterType()
	return nil
end

--- @param token CharacterToken|MonsterAssetLua|nil Anything with a name and properties; bestiary entries are passed too.
--- @return string
function creature.GetTokenDescription(token)
	if token == nil then
		return '(unknown token)'
	end
	if token.name ~= nil and token.name ~= '' then
		return token.name
	end
	local monsterType = token.properties ~= nil and token.properties:GetMonsterType() or nil
	if monsterType ~= nil then
		return monsterType
	else
		return '(unnamed token)'
	end
end

--- The name to show for a token. A map object's token is named after its art piece,
--- which can't be renamed, so for objects the object editor's own "Name:" field wins
--- when it is set (e.g. a statue that takes turns in initiative).
--- @param token CharacterToken|nil
--- @return string|nil
function creature.TokenDisplayName(token)
	if token == nil then
		return nil
	end
	local objectName = nil
	pcall(function()
		--a removed object's token can still be on screen (an old roll card), and reading its object logs an engine error
		if token.isObject and token.valid then
			objectName = token.objectInstance.name
		end
	end)
	if type(objectName) == "string" and objectName ~= "" then
		return objectName
	end
	return token.name
end

dmhub.DescribeToken = function(token)
    if token == nil then
        return "nil token"
    end
	if token.properties ~= nil and token.properties:GetMonsterType() ~= nil then
		return token.properties:GetMonsterType()
	end

	return nil
end

--- this function is called by dmhub when the creature is created from the bestiary.
--- It is an opportunity to randomize things like hitpoints, name, etc.
--- Called by the engine when the creature is created from the bestiary.
--- Use to randomize hitpoints, name, etc.
--- @param token? CharacterToken The token being created; unused here, read by the monster override.
--- @param groupid? string The spawn group; unused here, read by the monster override.
function creature:OnCreateFromBestiary(token, groupid)
	self.damage_taken = 0

	--belt and braces: OnAddToBestiary should already have stripped these, but an entry
	--authored before that existed (or written by a path that bypasses it, e.g. editing the
	--entry directly in the character sheet) can still carry a previous token's history.
	self:PurgeStatHistory()

	self:ValidateAndRepair(true)
end


--- Clears all registered attributes. Use on the startup of your module if you want to
--- overwrite the creature attributes with your own set.
--- Clears all registered attributes. Call at module startup to define a fresh attribute set.
function creature.ClearAttributes()
	creature.attributesInfo = {
	}

	creature.attributeIds = {}

	creature.attributeDropdownOptions = {}
	creature.attributeDropdownOptionsWithNone = { { id = 'none', text = 'None' } }

	creature.descriptionToAttribute = {}

	creature.attributeDescriptionsWithNone = { 'None' }

	creature.savingThrowInfo = {}
	creature.savingThrowIds = {}
	creature.savingThrowDropdownOptions = {}
end

creature.ClearAttributes()


--- Helper function used to initialize attributes when creating a new creature.
--- @return table<string,CharacterAttribute>
function creature.CreateAttributes()
	local result = {}

	for _,attrid in ipairs(creature.attributeIds) do
		result[attrid] = CharacterAttribute.new{
			id = attrid,
		}
	end

	return result
end

--- Get the attribute object for this attribute id.
--- @param attrid string
--- @return CharacterAttribute
function creature:GetBaseAttribute(attrid)
	local result = self.attributes[attrid]
	if result == nil then
		result = CharacterAttribute.new{
			id = attrid
		}
		self.attributes[attrid] = result
	end

	return result
end

--- Mark that 'targetType' is a type derived from 'derivedType' for GoblinScript.
--- @param targetType table
--- @param derivedType table
function AddGoblinScriptDerived(targetType, derivedType)
	if rawget(targetType, "derivedTypes") == nil then
		targetType.derivedTypes = {}
	end

	targetType.derivedTypes[#targetType.derivedTypes+1] = derivedType
end

--- Register a GoblinScript symbol. It will be a member of targetType, which might be something like 'creature', 'ActivatedAbility', etc.
--- @param targetType table
--- @param info {name: string, type: string, desc: string, deprecated?: boolean, seealso: string[], examples: string[], calculate: function}
function RegisterGoblinScriptSymbol(targetType, info)
	local id = string.lower(string.gsub(info.name, "%s+", ""))
	targetType.lookupSymbols[id] = info.calculate

	targetType.helpSymbols[id] = {
		name = info.name,
		type = info.type,
		desc = info.desc,
		deprecated = info.deprecated,
		seealso = info.seealso,
		examples = info.examples,
	}

	local derivedTypes = rawget(targetType, "derivedTypes")
	if derivedTypes ~= nil then
		for _,t in ipairs(derivedTypes) do
			RegisterGoblinScriptSymbol(t, info)
		end
	end
end

--- Register a creature attribute.
--- @param info {id: string, description: string, order: number}
function creature.RegisterAttribute(info)
	if info.id == nil or info.description == nil then
		printf("RegisterAttribute requires id and description.")
		return
	end

	creature.attributesInfo[info.id] = info
	local index = #creature.attributeIds+1
	for i,attrid in ipairs(creature.attributeIds) do
		if attrid == info.id then
			index = i
		end
	end


	creature.attributeIds[index] = info.id

	table.sort(creature.attributeIds, function(a,b) return (creature.attributesInfo[a].order or 100) < (creature.attributesInfo[b].order or 100) end)

	index = #creature.attributeDropdownOptions+1
	for i,option in ipairs(creature.attributeDropdownOptions) do
		if option.id == info.id then
			index = i
		end
	end

	creature.attributeDropdownOptions[index] = {
		id = info.id,
		text = info.description,
	}

	table.sort(creature.attributeDropdownOptions, function(a,b) return (creature.attributesInfo[a.id].order or 100) < (creature.attributesInfo[b.id].order or 100) end)

	for i,option in ipairs(creature.attributeDropdownOptions) do
		creature.attributeDropdownOptionsWithNone[i+1] = option
	end

	creature.descriptionToAttribute = {}
	for id,attrInfo in pairs(creature.attributesInfo) do
		creature.descriptionToAttribute[attrInfo.description] = id
	end


	--register the attribute in GoblinScript
	local attrid = info.id
	local a = attrid
	local desc = string.lower(creature.attributesInfo[a].description)
	local descModifier = string.format("%smodifier", desc)
	creature.lookupSymbols[a] = function(c)
		return c:GetAttribute(a):Value()
	end
	creature.lookupSymbols[desc] = creature.lookupSymbols[a]
	creature.lookupSymbols[descModifier] = function(c)
		return c:AttributeMod(a)
	end

	creature.helpSymbols[desc] =  {
		name = creature.attributesInfo[a].description,
		type = "number",
		desc = string.format("The %s of the creature.", creature.attributesInfo[a].description),
		seealso = {},
	}

	creature.helpSymbols[descModifier] =  {
		name = string.format("%s Modifier", creature.attributesInfo[a].description),
		type = "number",
		desc = string.format("The %s Modifier of the creature.", creature.attributesInfo[a].description),
		seealso = {},
		examples = {string.format("OBJ.Proficiency Bonus + OBJ.%s Modifier", creature.attributesInfo[a].description)},
	}


	monster.lookupSymbols[a] = creature.lookupSymbols[a]
	character.lookupSymbols[a] = creature.lookupSymbols[a]

	monster.lookupSymbols[desc] = creature.lookupSymbols[desc]
	character.lookupSymbols[desc] = creature.lookupSymbols[desc]

	monster.lookupSymbols[descModifier] = creature.lookupSymbols[descModifier]
	character.lookupSymbols[descModifier] = creature.lookupSymbols[descModifier]

	monster.helpSymbols[desc] = creature.helpSymbols[desc]
	character.helpSymbols[desc] = creature.helpSymbols[desc]

	monster.helpSymbols[descModifier] = creature.helpSymbols[descModifier]
	character.helpSymbols[descModifier] = creature.helpSymbols[descModifier]
end


creature.savingThrowInfo = {}
creature.savingThrowIds = {}
creature.savingThrowDropdownOptions = {}

--- One registered saving throw. A named class rather than an inline table type: with
--- the inline shape LuaLS sometimes compared registrations against a caller's literal
--- (attrid required) instead, depending on which file it diagnosed first.
--- @class SavingThrowInfo
--- @field id string
--- @field attrid? string Characteristic the save rolls with, when it has one.
--- @field description string
--- @field order number

--- Register a saving throw.
--- @param info SavingThrowInfo
function creature.RegisterSavingThrow(info)
	local index = #creature.savingThrowIds+1
	for i,existing in ipairs(creature.savingThrowIds) do
		if existing == info.id then
			index = i
		end
	end

	creature.savingThrowInfo[info.id] = info
	creature.savingThrowIds[index] = info.id

	creature.savingThrowDropdownOptions[#creature.savingThrowDropdownOptions+1] = {
		id = info.id,
		text = info.description,
		order = info.order,
	}

	table.sort(creature.savingThrowIds, function(a, b) return creature.savingThrowInfo[a].order < creature.savingThrowInfo[b].order end)
	table.sort(creature.savingThrowDropdownOptions, function(a, b) return a.order < b.order end)
end

--- Clear saving throws. Do this if you want to start from scratch and register your own saving throws (Or if your game system just doesn't have saving throws.)
function creature.ClearSavingThrows()
	creature.savingThrowInfo = {}
	creature.savingThrowIds = {}
end

--- Get a list of saving throw options ready to go in a dropdown.
--- @return DropdownOption[]
function creature.GetSavingThrowDropdownOptions()
	local result = {}

	for _,id in ipairs(creature.savingThrowIds) do
		result[#result+1] = {
			id = id,
			text = creature.savingThrowInfo[id].description,
		}
	end

	return result
end


creature.nameGenerator = 'Default'

--A function which takes an attribute id and returns an index into the attributeDescriptionsWithNone
--array, or to the 'None' element if the id doesn't match any attribute.
function creature.modifierAttrToDescriptionWithNoneIndex(attrid)
	for i,v in ipairs(creature.attributeIds) do
		if v == attrid then
			return i+1
		end
	end

	return 1
end

function creature.modifierDescriptionToIndexWithNone(attrdesc)
	for i,v in ipairs(creature.attributeDescriptionsWithNone) do
		if v == attrdesc then
			return i
		end
	end

	return 1
end


-----------------
--EQUIPMENT PROFICIENCIES AND LANGUAGES
-----------------

local g_defaultNoneProficiency = {
	id = "none",
	text = "Not Proficient",
	multiplier = 0,
	verboseDescription = tr("You are not proficient in %s."),
}

creature.proficiencyKeyToValue = {}
creature.proficiencyMultiplierToValue = {}

local function InstallProficiencyMetatables()
	setmetatable(creature.proficiencyKeyToValue, {
		__index = function(t, key)
			local result = rawget(creature.proficiencyMultiplierToValue, 0)
			if result == nil then
				return g_defaultNoneProficiency
			else
				return result
			end
		end
	})
	setmetatable(creature.proficiencyMultiplierToValue, {
		__index = function(t, key)
			local result = rawget(t, 0)
			if result == nil then
				return g_defaultNoneProficiency
			else
				return result
			end
		end
	})

end

InstallProficiencyMetatables()

function creature.GetProficiencyDropdownOptions()
	local result = {}

	for key,option in pairs(creature.proficiencyKeyToValue) do
		result[#result+1] = option
	end

	table.sort(result, function(a,b) return a.multiplier < b.multiplier end)

	return result
end

function creature.RegisterProficiency(options)
	creature.proficiencyKeyToValue[options.id] = options
	creature.proficiencyMultiplierToValue[options.multiplier] = options
end

function creature.DeregisterProficiency(id)
	creature.proficiencyKeyToValue[id] = nil
end

function creature.ClearProficiencyLevels()
	creature.proficiencyKeyToValue = {}
	creature.proficiencyMultiplierToValue = {}
	InstallProficiencyMetatables()
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMCreature.lua:3101
--- Inflicts a condition directly on the creature (without an ongoing effect wrapper).
--- @param conditionid string
--- @param args {stacks: nil|number, casterInfo: nil|table}
function creature:InflictCondition(conditionid, args)
    local conditionsTable = GetTableCached(CharacterCondition.tableName)
	local conditionInfo = conditionsTable[conditionid]

	local inflictedConditions = self:get_or_add("inflictedConditions", {})

	local entry = inflictedConditions[conditionid] or {}
	inflictedConditions[conditionid] = entry

	entry.stacks = (entry.stacks or 0) + (args.stacks or 1)

	entry.casterInfo = args.casterInfo

	--the condition expires if it has no stacks.
	if entry.stacks <= 0 then
		inflictedConditions[conditionid] = nil
	end


	self.inflictedConditions = inflictedConditions

    audio.DispatchSoundEvent(conditionInfo:SoundEvent(), {
        tokenid = dmhub.LookupTokenId(self),
        attackerid = args.casterInfo ~= nil and args.casterInfo.tokenid or nil,
    })

    self:DispatchEvent("inflictcondition", {
        condition = conditionInfo.name,
        hasattacker = false,
        attacker = nil,
    })

end
--]==]

function creature:FillCalculatedStatusIcons(result)
	local mods = self:GetActiveModifiers()

    --Concealment from the map or invisibility has no condition entry of its own,
    --so show it as the Concealment condition. A creature that has the condition
    --itself already shows it (as its ongoing effect or a condition below).
    if self._tmp_concealed and not self:HasConcealmentCondition() then
        local conditionInfo = CharacterCondition.conditionsByName["concealment"]
        local token = dmhub.LookupToken(self)
        local source = "From invisibility."
        if token ~= nil and token.hasConcealment then
            source = "From the area this creature is in."
        end
        if conditionInfo ~= nil then
            result[#result+1] = {
                id = "concealed",
                icon = conditionInfo.iconid,
                style = conditionInfo.display,
                hoverText = string.format("%s: %s\n\n<b>%s</b>", conditionInfo.name, conditionInfo.description, source),
                statusIcon = true,
                statusText = conditionInfo.name,
            }
        else
            result[#result+1] = {
                id = "concealed",
                icon = "ui-icons/eye.png",
                hoverText = "Concealment\n\n<b>" .. source .. "</b>",
                statusIcon = true,
                statusText = "Concealment",
            }
        end
    end

	local conditions = self:try_get("_tmp_directConditions")
    local explanations = self:try_get("_tmp_conditionExplanations") or {}
	if conditions ~= nil then
		local conditionsTable = GetTableCached(CharacterCondition.tableName)
		for k,v in pairs(conditions) do
			local quantityText = ""
			if v > 1 then
				quantityText = string.format(" (%d)", v)
			end
            local explanation = explanations[k] or ""
			local conditionInfo = conditionsTable[k]
			result[#result+1] = {
				id = k,
				icon = conditionInfo.iconid,
				style = conditionInfo.display,
				hoverText = string.format("%s%s: %s\n\n<b>%s</b>", conditionInfo.name, quantityText, conditionInfo.description, explanation),
                statusText = conditionInfo.name,
				quantity = v,
				statusIcon = true,
			}
		end
	end

	--inflicted conditions are attached directly to the creature, add them here.
	if self:has_key("inflictedConditions") then
		local conditions = self.inflictedConditions
		local conditionsTable = GetTableCached(CharacterCondition.tableName)
		for k,v in pairs(conditions) do
            local casterid = nil
            local casterInfo = v.casterInfo
            if casterInfo ~= nil then
                casterid = casterInfo.tokenid
            end
			local conditionInfo = conditionsTable[k]
            if conditionInfo ~= nil then
                local sourceDescription = v.sourceDescription or ""
                if sourceDescription ~= "" then
                    sourceDescription = sourceDescription .. " -- "
                end
                local hoverText
                if conditionInfo.stackable then
                    hoverText = string.format("<b>%s</b> (%d): %s%s", conditionInfo.name, v.stacks, sourceDescription, conditionInfo.description)
                else
                    hoverText = string.format("<b>%s</b>: %s%s", conditionInfo.name, sourceDescription, conditionInfo.description)
                end
                result[#result+1] = {
                    id = k,
                    icon = conditionInfo.iconid,
                    style = conditionInfo.display,
                    hoverText = hoverText,
                    statusText = conditionInfo.name,
                    quantity = v.stacks,
                    statusIcon = true,
                    casterid = casterid,
                }

                if conditionInfo:try_get("casterCanDrag", false) and v.casterInfo then
                    local casterToken = dmhub.GetTokenById(v.casterInfo.tokenid)
                    if casterToken ~= nil and casterToken.valid and casterToken.canControl then
                        local tokenid = dmhub.LookupTokenId(self)
                        local casterTokenid = v.casterInfo.tokenid
                        if tokenid ~= nil then
                            local condid = k
                            result[#result].draggable = true
                            result[#result].beginDrag = function()
                                local token = dmhub.GetTokenById(tokenid)
                                if token ~= nil and token.valid then
                                    local condInfo = token.properties:try_get("inflictedConditions", {})[condid]
                                    if condInfo ~= nil and condInfo.casterInfo ~= nil then
                                        local casterToken = dmhub.GetTokenById(condInfo.casterInfo.tokenid)
                                        if casterToken ~= nil and casterToken.valid then
                                            token:BeginDragMovement{
                                                locations = casterToken:GetLocsWithinRadius(1),
                                                overrideText = "Maneuver: Relocate grabbed creature to a space adjacent to you.",
                                            }
                                        end
                                    end
                                end
                            end
                        end
                    end
                end

                if conditionInfo:try_get("casterCanClick", false) and v.casterInfo then
                    local casterToken = dmhub.GetTokenById(v.casterInfo.tokenid)
                    local tokenid = dmhub.LookupTokenId(self)
                    if tokenid ~= nil and casterToken ~= nil and casterToken.valid and casterToken.canControl then
                        local condid = k
                        result[#result].click = function()
                            local token = dmhub.GetTokenById(tokenid)
                            if token ~= nil and token.valid and conditionInfo:has_key("casterClickAbility") then
                                local condInfo = token.properties:try_get("inflictedConditions", {})[condid]
                                if condInfo ~= nil and condInfo.casterInfo ~= nil then
                                    local casterToken = dmhub.GetTokenById(condInfo.casterInfo.tokenid)
                                    if casterToken ~= nil and casterToken.valid and casterToken.canControl then
                                        conditionInfo.casterClickAbility:Cast(casterToken, { { token = token } },
                                        {
                                            symbols = {
                                                mode = 1,
                                            },
                                        }
                                        )
                                    end
                                end
                            end

                        end
                    end
                end
            end
		end
	end


	for i,mod in ipairs(mods) do
		mod.mod:FillStatusIcons(mod, self, result)
	end
end

--- Tallies, per language id, how many times the creature has been granted it minus
--- how many times it has forgotten it. Innate languages and 'language' proficiency
--- modifiers each add 1; 'forgetlanguage' modifiers subtract 1. A language is known
--- while its tally is positive, so a hero who knows Caelian from two sources and
--- forgets it once still knows it.
--- @return table<string, number>
function creature:LanguageCounts()
    local counts = {}

    for k,v in pairs(self:try_get("innateLanguages", {})) do
        if v then
            counts[k] = (counts[k] or 0) + 1
        end
    end

    local mods = self:GetActiveModifiers()
    for i,mod in ipairs(mods) do
        mod.mod:AccumulateLanguages(mod, self, counts)
    end

    return counts
end

--returns a {string -> true} of languages the creature knows.
--- Returns the set of language ids this creature knows.
--- @return table<string, boolean>
function creature:LanguagesKnown()
    if self:has_key("_tmp_languagesKnown") then
        return self._tmp_languagesKnown
    end

    local result = self:try_get("_tmp_languagesKnownReuse")
    if result == nil then
        result = {}
    else
        --the reused table must be emptied first: a language that has since been
        --forgotten or lost would otherwise linger in it for the rest of the session.
        for k,_ in pairs(result) do
            result[k] = nil
        end
    end

    for k,n in pairs(self:LanguageCounts()) do
        if n > 0 then
            result[k] = true
        end
    end

    self._tmp_languagesKnown = result
    self._tmp_languagesKnownReuse = result --stash a copy to re-use

	return result
end

--- The languages this creature knows that still exist in the compendium, sorted by name.
--- Use this to show a creature's languages. LanguagesKnown() also returns the ids of
--- languages deleted since the creature learned them, which should not be listed.
--- @return Language[]
function creature:VisibleLanguagesKnown()
    local languagesTable = dmhub.GetTableVisible(Language.tableName) or {}
    local languages = {}
    for langid,_ in pairs(self:LanguagesKnown()) do
        local language = languagesTable[langid]
        if language ~= nil then
            languages[#languages+1] = language
        end
    end
    table.sort(languages, function(a, b) return a:DisplayName() < b:DisplayName() end)
    return languages
end

--- Returns a map of equipment/category id to proficiency info for all proficiencies this creature has.
--- @return table<string, {proficiency: string}>
function creature:EquipmentProficienciesKnown()
	local mods = self:GetActiveModifiers()
	local result = DeepCopy(self:try_get("innateEquipmentProficiencies", {}))

	for pass=1,2 do
		for i,mod in ipairs(mods) do
			mod.mod:AccumulateEquipmentProficiencies(mod, self, result, pass)
		end
	end

	return result
end

--- Returns true if the creature is proficient with the given item.
--- @param item string|equipment Item id or equipment object.
--- @return boolean
function creature:ProficientWithItem(item)
	return self:ProficiencyLevelWithItem(item).multiplier > 0
end

--- Returns the proficiency level info for the given item.
--- @param item string|equipment Item id or equipment object.
--- @return {multiplier: number, id: string, text: string}
function creature:ProficiencyLevelWithItem(item)
	if type(item) == "string" then
		item = GetTableCached(equipment.tableName)[item]
	end

	if item == nil then
		return GameSystem.NotProficient()
	end

	local profs = self:EquipmentProficienciesKnown()

	local entry = profs[item.id]

	if entry == nil and item:has_key("baseid") then
		entry = profs[item.baseid]
	end

	if entry ~= nil then
		return creature.proficiencyKeyToValue[entry.proficiency]
	end

	local cats = GetTableCached("equipmentCategories") or {}

	local count = 4
	local catid = item:try_get("equipmentCategory")
	while catid ~= nil and cats[catid] and count > 0 do
		if profs[catid] then
			return creature.proficiencyKeyToValue[profs[catid].proficiency]
		end

		catid = cats[catid]:try_get("superset")
		count = count-1
	end

	return GameSystem.NotProficient()
end

function creature:ProficiencyLevelWithCurrentArmor()
	local armor = self:GetArmor()
	if armor ~= nil then
		return self:ProficiencyLevelWithItem(armor)
	end

	local unarmored = EquipmentCategory.GetUnarmoredId()
	if unarmored ~= nil then
		local profs = self:EquipmentProficienciesKnown()
		if profs[unarmored] then
			return creature.proficiencyKeyToValue[profs[unarmored].proficiency]
		end
	end

	return GameSystem.NotProficient()
end

-----------------
--INNATE ACTIVATED ABILITIES
-----------------
--- Adds an innate activated ability to the creature.
--- @param ability ActivatedAbility
function creature:AddInnateActivatedAbility(ability)
	if #self.innateActivatedAbilities == 0 then
		self.innateActivatedAbilities = {}
	end

	self.innateActivatedAbilities[#self.innateActivatedAbilities+1] = ability
end

--- Removes an innate activated ability from the creature.
--- @param ability ActivatedAbility
function creature:RemoveInnateActivatedAbility(ability)
	local newValue = {}
	for i,a in ipairs(self.innateActivatedAbilities) do
		if ability ~= a then
			newValue[#newValue+1] = a
		end
	end

	self.innateActivatedAbilities = newValue
end

-----------------
--LEGENDARY ACTIONS
-----------------
function creature:AddInnateLegendaryAction(ability)
	if #self.innateLegendaryActions == 0 then
		self.innateLegendaryActions = {}
	end

	ability.legendary = true
	self.innateLegendaryActions[#self.innateLegendaryActions+1] = ability
end

function creature:RemoveInnateLegendaryAction(ability)
	local newValue = {}
	for i,a in ipairs(self.innateLegendaryActions) do
		if ability ~= a then
			newValue[#newValue+1] = a
		end
	end

	self.innateLegendaryActions = newValue
end

---------------------
--ATTACKS/WEAPONS
---------------------
function creature.GetAttackFromWeapon(self, weapon, options)
	if weapon.type ~= 'Weapon' then
		return nil
	end

	local melee = cond(EquipmentCategory.meleeWeaponCategories[weapon:try_get("equipmentCategory", "")], true, false)
	local meleeRange = nil

	--attrid can be a string, number, or nil.
	---@type string|number|nil
	local attrid = GameSystem.CalculateAttackBonus(self, weapon, {melee = melee})
	
	if type(attrid) == "string" then
		local mods = self:GetActiveModifiers()
		for _,mod in ipairs(mods) do
			local alternativeAttrid = mod.mod:ModifyAttackAttribute(mod, self, weapon)
			if alternativeAttrid ~= nil and alternativeAttrid ~= attrid then
				if self:GetAttribute(alternativeAttrid):Modifier() >= self:GetAttribute(attrid):Modifier() then
					attrid = alternativeAttrid
				end
			end
		end
	end

	if melee and weapon:HasProperty("thrown") then
		meleeRange = 5
	end

	local attrBonus = 0

	if type(attrid) == "string" then
		attrBonus = self:GetAttribute(attrid):Modifier()
	elseif type(attrid) == "number" then
		attrBonus = attrid
		attrid = nil
	end

	local damageAttrBonus = GameSystem.CalculateDamageBonus(self, weapon, {melee = melee, attackBonus = attrBonus})

	local modifiers = {}

	local actionType = "standardAction"
	if options.offhand and type(attrid) == "string" then
		if damageAttrBonus > 0 and (not GameSystem.IgnoreOffhandWeaponPenalty(self, weapon)) then
			modifiers[#modifiers+1] = CharacterModifier.new{
				behavior = "damage",
				guid = dmhub.GenerateGuid(),
				name = "Ignore offhand weapon penalty",
				source = "Attack",
				description = string.format("Attacks with your offhand don't add your %s bonus to damage", attrid),
				modifyRoll = string.format("+%d", damageAttrBonus),
				damageFilterCondition = false,
			}
			damageAttrBonus = 0
		end

		actionType = 'bonusAction'
	end

	local strAttrBonus = '+' .. damageAttrBonus
	if damageAttrBonus < 0 then
		strAttrBonus = '' .. damageAttrBonus
	end

	local damage = weapon.damage
	if weapon:Versatile() and weapon:has_key('versatileDamage') and options.twohanded then
		local gearTable = GetTableCached('tbl_Gear')

		damage = weapon.versatileDamage
	end

	local hands = nil
	if options.twohanded and (weapon:Versatile() or weapon:TwoHanded()) then
		hands = 2
	end

	local consumeAmmo = nil
	---@type boolean|nil
	local outOfAmmo = false
	local ammoType = nil
	if weapon:HasProperty("ammo") and weapon:has_key("ammunitionType") then
		outOfAmmo = true
		ammoType = weapon.ammunitionType
		
		local ammoRarity = nil
		local gearTable = GetTableCached('tbl_Gear')
		
		for k,entry in pairs(self:try_get("inventory", {})) do
			local gearEntry = gearTable[k]
			if gearEntry:try_get("equipmentCategory") == weapon.ammunitionType and (ammoRarity == nil or gearEntry:RarityOrd() < ammoRarity) then
				consumeAmmo = {}
				consumeAmmo[k] = 1
				outOfAmmo = nil
				ammoRarity = gearEntry:RarityOrd()
			end
		end
	elseif weapon:HasProperty("thrown") then
		consumeAmmo = {}
		consumeAmmo[weapon.id] = 1
	end

	local proficiencyBonus = GameSystem.CalculateWeaponProficiencyBonus(self, weapon)

	return Attack.new{
		iconid = weapon.iconid,
		name = weapon.name,
		range = weapon:Range(),
		melee = melee,
		meleeRange = meleeRange,
		hands = hands,
		hit = attrBonus + proficiencyBonus + weapon:HitBonus(),
		weapon = weapon,
		actionType = actionType,
		modifiers = modifiers,
		consumeAmmo = consumeAmmo,
		outOfAmmo = outOfAmmo,
		ammoType = ammoType,
		attrid = attrid,
		properties = weapon:try_get("properties"),
		damageInstances = {
			DamageInstance.new{
				damage = damage .. strAttrBonus,
				damageType = weapon.damageType,
				damageMagical = weapon:try_get('damageMagical'),
			},
		},
	}
end

function creature.AddInnateAttack(self, attackDef)
	if not self:has_key('innateAttacks') then
		self.innateAttacks = {}
	end

	self.innateAttacks[#self.innateAttacks+1] = attackDef
end

function creature.RemoveInnateAttack(self, attackDef)
	if not self:has_key('innateAttacks') then
		return
	end

	for i,v in ipairs(self.innateAttacks) do
		if v == attackDef then
			table.remove(self.innateAttacks, i)
			return
		end
	end
end


function creature.GetEquipmentAttackActions(self, options)
	local result = {}
	local gearTable = GetTableCached('tbl_Gear')

	for k,itemid in pairs(self:Equipment()) do
		local item = gearTable[itemid]
		if item ~= nil and item.type == 'Weapon' then
			local slotInfo = creature.EquipmentSlots[k]
			if slotInfo.loadout == self.selectedLoadout or (options or {}).allLoadouts then
				local attack = self:GetAttackFromWeapon(item, {twohanded = (slotInfo.otherhand ~= nil and not self:Equipment()[slotInfo.otherhand]), offhand = (slotInfo.offhand == true) })
				if attack ~= nil then
					attack.weaponid = itemid
					result[k] = attack
				end
			end
			
		end
	end

	return result
end

function creature.GetAttackActions(self, options)
	local result
	
	
	if self:EquipmentPrevented() then
		result = {}
	else
		result = self:GetEquipmentAttackActions(options)
	end

	if self:has_key('innateAttacks') then
		for i,attackDefinition in ipairs(self.innateAttacks) do
			local attack = attackDefinition:GenerateAttackInstance(self)
			if attack ~= nil then
				attack.baseAttackIndex = i
				result[attack.name] = attack
			end
		end
	end

	return result
end

function creature:SpellsPrevented()
	for _,mod in ipairs(self:GetActiveModifiers()) do
		if mod.mod:PreventsSpells(mod, self) then
			return true
		end
	end

	return false
end

function creature:EquipmentPrevented()
	for _,mod in ipairs(self:GetActiveModifiers()) do
		if mod.mod:PreventsEquipment(mod, self) then
			return true
		end
	end

	return false
end

--- The creature's initiative bonus after all modifiers.
--- @return number
function creature.InitiativeBonus(self)
	local override = self:InitiativeOverride()
	if override ~= nil then
		return override
	end

	local baseValue = GameSystem.CalculateInitiativeModifier(self)
	return self:CalculateAttribute('initiativeBonus', baseValue)
end

--- The creature's initiative bonus formatted as a string (e.g. "+3").
--- @return string
function creature.InitiativeBonusStr(self)
	return ModifierStr(self:InitiativeBonus())
end

function creature:InitiativeDetails()
	local dexModifier = 0

	if GameSystem.ArmorClassModifierAttrId ~= false then
		self:GetAttribute(GameSystem.ArmorClassModifierAttrId):Modifier()
	end

	local result = {}

	result[#result+1] = { key = "Dexterity", value = ModifierStr(dexModifier) }
	

	local modifierDescriptions = self:DescribeModifications('initiativeBonus', dexModifier)
	for i,mod in ipairs(modifierDescriptions) do
		result[#result+1] = mod
	end

	result[#result+1] = { key = 'Manual Override', value = self:InitiativeOverride(), edit = 'SetInitiativeOverride', showNotes = self:InitiativeOverride() ~= nil }

	result[#result+1] = { key = 'Total Intiative', value = '' .. self:InitiativeBonus() }

	return result
end

--- The creature's base walking speed before modifiers. Override in subclasses.
--- @return number
function creature:BaseWalkingSpeed()
	return 5
end

--- The creature's walking speed after all active speed modifiers are applied.
--- @return number
function creature.WalkingSpeed(self)
	local result = self:BaseWalkingSpeed()
	result = (self:CalculateAttribute('speed', result) or 0) * (self:MovementMultiplier() or 0)
	return result
end

--- Gets the stat history tracker for the given stat id (e.g. "stamina", "max_stamina").
--- When the stat has no history yet this returns an empty one that is NOT stored on the
--- creature: reading it (tooltips do) changes nothing. Its first Append stores it.
--- @param id string
--- @return StatHistory
function creature:GetStatHistory(id)
	local key = id .. '_history'
	local result = self:try_get(key)
	if result == nil or result.typeName ~= "StatHistory" then --for some reason can end up with a raw table that isn't a stat history?
		result = StatHistory.Create()
		result._tmp_owner = self
		result._tmp_key = key
	end
	return result
end

--- Purge every stat history tracker off this creature.
---
--- A stat history ("recent changes to stamina", heroic resource, surges, a companion's
--- rampage, ...) records what happened to one specific token. It has no business riding
--- along into a bestiary entry and then back out onto every future spawn of that monster,
--- so both directions of the bestiary trip purge it.
---
--- Trackers live under the key "<statid>_history". The value is normally a StatHistory, but
--- GetStatHistory above has to cope with a raw table turning up there, so purge on either
--- the type or the key suffix.
function creature:PurgeStatHistory()
	local keys = nil
	for k,v in pairs(self) do
		if type(k) == "string" and type(v) == "table" and (v.typeName == "StatHistory" or string.ends_with(k, "_history")) then
			keys = keys or {}
			keys[#keys+1] = k
		end
	end

	if keys == nil then
		return
	end

	for _,k in ipairs(keys) do
		self[k] = nil
	end
end

--- Called by the engine just before this creature is written into a bestiary entry. A
--- bestiary entry is a template for future spawns rather than a live token, so this is
--- where per-token runtime state gets stripped.
function creature:OnAddToBestiary()
	self:PurgeStatHistory()
end

--- The creature's base maximum hitpoints before modifiers.
--- @return number
function creature:BaseHitpoints()
	local result = toint(self.max_hitpoints)
	return result
end

--- The creature's maximum hitpoints after all active modifiers are applied.
--- @param modifiers nil|CharacterModifier[] Optional modifier list override.
--- @return number
function creature:MaxHitpoints(modifiers)
	local result = self:BaseHitpoints()
    local basehp = result
	result = self:CalculateAttribute("hitpoints", result, modifiers)

	return result
end

--- Sets the creature's maximum hitpoints and records the change in stat history.
--- @param amount number|string|nil A string is parsed with tonumber; anything not a number is ignored.
--- @param note nil|string
function creature.SetMaxHitpoints(self, amount, note)
	if type(amount) == 'string' then
		amount = tonumber(amount)
	end

	if type(amount) ~= 'number' then
		return
	end

	self.max_hitpoints = amount

	self:GetStatHistory("max_stamina"):Append{
		note = note,
		set = amount,
	}
end

--- The creature's current hitpoints (max minus damage taken).
--- @return number
function creature.CurrentHitpoints(self)
    local maxHitpoints = self:MaxHitpoints()
	local result = maxHitpoints - self.damage_taken
	if GameSystem.allowNegativeHitpoints == false then
		result = math.max(0, result)
	end

	return math.floor(result)
end

--- Sets the creature's current hitpoints and records the change in stat history.
--- @param amount number|string|nil A string is parsed with tonumber; anything not a number is ignored.
--- @param note nil|string
function creature.SetCurrentHitpoints(self, amount, note)
	if type(amount) == 'string' then
		amount = tonumber(amount)
	end

	if type(amount) ~= 'number' then
		return
	end

	local max_hitpoints = self:MaxHitpoints()
	if amount > max_hitpoints then
		amount = max_hitpoints
	end

	if amount < 0 and GameSystem.allowNegativeHitpoints == false then
		amount = 0
	end

	self.damage_taken = max_hitpoints - amount

	self:GetStatHistory("stamina"):Append{
		note = note,
		set = amount,
	}

	if self:CurrentHitpoints() > 0 then
		self:ResetDeathSavingThrowStatus()		
	end
end

--- Sets the creature's temporary hitpoints.
--- @param amount number|string|nil A string is parsed with tonumber ("" means 0); anything not a number is ignored.
--- @param note nil|string
--- @param options nil|table
function creature.SetTemporaryHitpoints(self, amount, note, options)
	options = options or {}

	if type(amount) == 'string' then
		if amount == '' then
			--setting temporary hitpoints to an empty string makes it 0.
			amount = '0'
		end
		amount = tonumber(amount)
	end

	if type(amount) ~= 'number' then
		return
	end

	if self:TemporaryHitpoints() <= 0 then
		--clear out any ongoing effect tied to these hitpoints if we didn't start out with temporary hitpoints.
		self.temporary_hitpoints_effect = nil
		self.tempHitpointsEndEffect = nil
	end

	if amount <= 0 and self:has_key("temporary_hitpoints_effect") and self:try_get("tempHitpointsEndEffect", true) then
		self:RemoveOngoingEffect(self.temporary_hitpoints_effect)
		options.temporary_hitpoints_effect = nil
	end

	if amount <= 0 then
		self.temporary_hitpoints = nil
	else

		if amount > self.temporary_hitpoints then
			audio.FireSoundEvent("Notify.TempStamina_Gain", { tokenid = dmhub.LookupTokenId(self) })
		end

		self.temporary_hitpoints = amount

	end

	--if we have an ongoing effect tied to a current temporary hitpoints grant, then remove it.
	if self:has_key("temporary_hitpoints_effect") and options.ongoingeffectid ~= nil and self.temporary_hitpoints_effect ~= options.ongoingeffectid then
		self:RemoveOngoingEffect(self.temporary_hitpoints_effect)
	end

	--mark which effect is tied to these hitpoints.
	if amount > 0 and options.ongoingeffectid then
		self.temporary_hitpoints_effect = options.ongoingeffectid
		if options.tempHitpointsEndEffect ~= nil then
			self.tempHitpointsEndEffect = options.tempHitpointsEndEffect
		else
			self.tempHitpointsEndEffect = true
		end
	end

	self:GetStatHistory("temporary_stamina"):Append{
		note = note,
		set = amount,
	}
end

--removes temporary hitpoints, returning the overflow amount.
function creature:RemoveTemporaryHitpoints(amount, note)
	local temporary_hitpoints = self:TemporaryHitpoints()
	if temporary_hitpoints <= 0 then
		return amount
	end

	temporary_hitpoints = temporary_hitpoints - amount
	self:SetTemporaryHitpoints(temporary_hitpoints, note, { 
		temporary_hitpoints_effect = self:try_get("temporary_hitpoints_effect"),
		tempHitpointsEndEffect = self:try_get("tempHitpointsEndEffect", true)
	})
	if temporary_hitpoints < 0 then
		return -temporary_hitpoints
	else
		return 0
	end
end

function creature.TemporaryHitpoints(self)
	if self:has_key('temporary_hitpoints') then
		if self:has_key("temporary_hitpoints_effect") then
			--check that the effect that grants these hitpoints is still valid.
			local found = false
			for i,effect in ipairs(self:ActiveOngoingEffects()) do
				if effect.ongoingEffectid == self.temporary_hitpoints_effect then
					found = true
				end
			end

			if not found then
				return 0
			end
		end

		return self.temporary_hitpoints
	else
		return 0
	end
end

function creature.TemporaryHitpointsStr(self)
	local temporary_hitpoints = self:TemporaryHitpoints()
	if temporary_hitpoints > 0 then
		return string.format("%d", math.tointeger(temporary_hitpoints))
	else
		return '--'
	end
end

--called by dmhub when a nearby creature moves.
function creature:OnEnemyMove(enemyToken, distances)
end

local g_seenSpeech = {}

--- Returns the speech lines under 10 seconds old that `seen` doesn't have yet, and adds them to it.
--- The token's speech balloons use one shared record; anything else that shows speech (a hero
--- card) passes its own, so the two don't take lines from each other.
--- @param seen? table<string, boolean> guid -> true
function creature:GetAndRemoveSpeech(seen)
    seen = seen or g_seenSpeech
    local speech = self:try_get("speech")
    if speech == nil then
        return nil
    end

    local result = nil

    for _,entry in ipairs(speech) do
        if not seen[entry.guid] and TimestampAgeInSeconds(entry.timestamp) < 10 then
            seen[entry.guid] = true
            result = result or {}
            result[#result+1] = entry
        end
    end

    return result
end

--to make very sure we don't show damage entries multiple times.
local g_seenDamageEntries = {}

--- @return nil|{id: string, attackerid: string|nil, damage: number, damage_type: string|nil, heal: number}[]
function creature:GetAndRemoveDamageEntries()
    local firstTime = not self:has_key("_tmp_seenDamageEntries")
    local handledEntries = self:get_or_add("_tmp_seenDamageEntries", {})
    local result = nil

    if not self:has_key("damageEntries") then
        return nil
    end

    for key,entry in pairs(self.damageEntries) do
        if (not firstTime) and (not handledEntries[key]) and (not g_seenDamageEntries[key]) then
            result = result or {}
            result[#result+1] = entry

            if entry.attackerid and entry.damage > 0 then
                local attackerToken = dmhub.GetCharacterById(entry.attackerid)
                if attackerToken ~= nil then
                    self._tmp_lastattacker = attackerToken.properties
                    self._tmp_lastdamagetype = entry.damage_type
                end
            end
        end

        handledEntries[key] = true
        g_seenDamageEntries[key] = true
    end


    return result
end


function creature:GetLowestDamageEntrySeq()
    local firstTime = not self:has_key("_tmp_seenDamageEntries")
    local handledEntries = self:get_or_add("_tmp_seenDamageEntries", {})
    local result = nil

    if not self:has_key("damageEntries") then
        return nil
    end

    for key,entry in pairs(self.damageEntries) do
        local seq = entry.seq
        if (not firstTime) and (not handledEntries[key]) and (not g_seenDamageEntries[key]) and seq then
            result = math.min(result or seq, seq)
        end
    end

    return result
end

--just make sure that damage entries from the same machine can be ordered.
local g_damageEntrySeq = 1

--- @param options {id: nil|string, damage: number, attackerid: string|nil, damage_type: string|nil, heal: number, sound: nil|string, timestamp?: string|number, seq?: integer}
function creature:RecordDamageEntry(options)
    options.id = options.id or dmhub.GenerateGuid()
    options.timestamp = ServerTimestamp()
    options.seq = g_damageEntrySeq
    g_damageEntrySeq = g_damageEntrySeq + 1
    print("MANDATORY:: RecordDamageEntry", options)

    local entries = self:get_or_add("damageEntries", {})
    for k,entry in pairs(entries) do
        if type(entry.timestamp) == "number" and TimestampAgeInSeconds(entry.timestamp) > 60 then
            entries[k] = nil
        end
    end

    if entries[options.id] ~= nil then
        if options.damage ~= nil then
            entries[options.id].damage = (entries[options.id].damage or 0) + options.damage
        end

        if options.heal ~= nil then
            entries[options.id].heal = (entries[options.id].heal or 0) + options.heal
        end

        entries[options.id].timestamp = options.timestamp
    else
        entries[options.id] = options
    end
end

function creature:LastDamagedBy(enemyid)
	return self:GetStatHistory("stamina"):MostRecentTimestamp(enemyid, "bad")
end

--inflicts a type of damage to the creature, appropriately accounting for
--the damage type and any resistances.
-- symbols: { criticalhit = true/false }
--
-- returns: { damageDealt = number }
--Relentless Taunt (Beastheart Guardian companion ability): resolve the companion that applied
--the Relentless Taunt ongoing effect to this creature (the bearer), so the damage hook in
--InflictDamageInstance can exempt it from the -10 penalty. Returns the caster token, or nil if
--the effect isn't present / its caster can't be resolved. Cheap: only walks the bearer's own
--active ongoing effects.
function creature:RelentlessDamageCaster()
    for _, effectInfo in ipairs(self:ActiveOngoingEffects()) do
        if effectInfo.ongoingEffectid == "df1ad32d-91e6-4fb4-9e54-3c132ef2c96f" then
            if effectInfo:try_get("casterInfo") ~= nil and effectInfo.casterInfo.tokenid ~= nil then
                return dmhub.GetTokenById(effectInfo.casterInfo.tokenid)
            end
        end
    end
    return nil
end

function creature.InflictDamageInstance(self, amount, damageType, keywords, sourceDescription, symbols)
	amount = math.floor(amount)
	local originalAmount = amount

    --continuesInstance = { raw = N, landed = N, sameTurn = bool }: this damage is added onto a hit that
    --already landed (e.g. Tactician's Mark "the ability deals extra damage"), so the
    --two count as ONE damage instance. If the hit landed anything, flat immunity and
    --weakness were fully applied to it already, so the extra goes on unmodified. If it
    --landed nothing, resist the combined raw amount instead (immunity may be left over).
    local continuesInstance = symbols ~= nil and symbols.continuesInstance or nil
    local priorLanded = 0
    local skipResistance = false
    if continuesInstance ~= nil then
        priorLanded = math.max(0, math.floor(continuesInstance.landed or 0))
        if priorLanded > 0 then
            skipResistance = true
        else
            amount = amount + math.max(0, math.floor(continuesInstance.raw or 0))
        end
    end

	local resistanceEntry = self:DamageResistance(damageType, keywords)
    if skipResistance then
        --an empty entry makes every resistance step below a no-op.
        resistanceEntry = {} --[[@as table]]
    end
	local resistance = resistanceEntry.resistance


    local ignoreImmunity = false
    -- ignoreTypeSpecificOnly: set when the attacker has a type-specific "Ignore X Immunity"
    -- custom attribute. Bypasses DR from the specific damage type but NOT from "all"-type immunity.
    local ignoreTypeSpecificOnly = false

    if symbols ~= nil and symbols.cannotBeReduced then
		ignoreImmunity = true
	end

    -- Damage a creature is credited with dealing itself (an ownerless zone's entry effect,
    -- its own burning tick) has no attacker, so its own "Ignore X Immunity" or Relentless
    -- penalty must not turn against it. Compared by token id too, in case the two
    -- properties references differ.
    local attacker = symbols ~= nil and symbols.attacker or nil
    if attacker == self then
        attacker = nil
    elseif attacker ~= nil then
        local selfId = dmhub.LookupTokenId(self)
        if selfId ~= nil and dmhub.LookupTokenId(attacker) == selfId then
            attacker = nil
        end
    end

	if attacker ~= nil and (attacker:CalculateNamedCustomAttribute(string.format("Ignore %s Immunity", damageType)) or 0) > 0 then
        ignoreTypeSpecificOnly = true
    end

    if symbols ~= nil and symbols.cast ~= nil and #symbols.cast:GetParamModifications("ability_ignore_immunity") > 0 then
        ignoreImmunity = true
    end

	local note = string.format('%d damage from %s', originalAmount, sourceDescription)
    --sameTurn: the earlier part is this effect's own damage earlier this turn
    --("One Damage Instance per Turn"), not a hit this damage was added to.
    local sameTurn = continuesInstance ~= nil and continuesInstance.sameTurn
    if skipResistance and sameTurn then
        note = string.format('%s (same instance as its earlier damage this turn; immunity and weakness already applied)', note)
    elseif skipResistance then
        note = string.format('%s (added to a hit; its immunity and weakness already applied)', note)
    elseif sameTurn then
        note = string.format('%s (same instance as its earlier damage this turn, which dealt none; resisted together as %d)', note, amount)
    elseif continuesInstance ~= nil then
        note = string.format('%s (added to a hit that dealt no damage; resisted together as %d)', note, amount)
    end

	if resistanceEntry.percent ~= nil then
		amount = math.floor(amount * resistanceEntry.percent)
		if amount < 0 then
			amount = 0
		end

		if resistanceEntry.percent < 1 then
			note = string.format('%s; Damage Immunity reduced to %d', note, amount)
		elseif resistanceEntry.percent > 1 then
			note = string.format('%s; Damage Amplification increased to %d', note, amount)
		end
	end

    if ignoreImmunity then
        -- Full bypass (cannotBeReduced or ability_ignore_immunity): skip only the positive
        -- (immunity) component. Weakness is negative immunity and always applies, even when
        -- the creature also has an immunity to this type (the net dr can be positive).
        local weakness = resistanceEntry.weaknessDr
        if weakness ~= nil and weakness < 0 then
            amount = amount - weakness
            note = string.format('%s; Damage Vulnerability increased by %d to %d', note, -weakness, amount)
        end
    elseif ignoreTypeSpecificOnly then
        -- Type-specific bypass (e.g. "Ignore Fire Immunity"): skip only the type-specific
        -- immunity component. "all"-type immunity and ALL weakness (type-specific or all)
        -- still apply.
        local applied = (resistanceEntry.allTypeImmunityDr or 0) + (resistanceEntry.weaknessDr or 0)
        if applied ~= 0 then
            amount = amount - applied
            if amount < 0 then
                amount = 0
            end
            if applied > 0 then
                note = string.format('%s; Damage Immunity reduced by %d to %d', note, applied, amount)
            else
                note = string.format('%s; Damage Vulnerability increased by %d to %d', note, -applied, amount)
            end
        end
    else
        -- No bypass: apply full DR.
        if resistanceEntry.dr and resistanceEntry.dr ~= 0 then
            amount = amount - resistanceEntry.dr
            if amount < 0 then
                amount = 0
            end
            if resistanceEntry.dr > 0 then
                note = string.format('%s; Damage Immunity reduced by %d to %d', note, resistanceEntry.dr, amount)
            else
                note = string.format('%s; Damage Vulnerability increased by %d to %d', note, -resistanceEntry.dr, amount)
            end
        end
    end

    -- Relentless Taunt (Beastheart Guardian companion): a creature taunted "this way" deals 10
    -- less damage to any creature EXCEPT the taunting companion (the effect's caster). Gated on
    -- the ATTACKER carrying the "Relentless Damage Penalty" custom attribute, so this whole block
    -- is a no-op for every creature that isn't under the Relentless Taunt effect. Applies to the
    -- already-resistance-reduced amount (like a victim immunity), floored at 0.
    if attacker ~= nil and amount > 0 and not skipResistance then
        local relentlessPenalty = attacker:CalculateNamedCustomAttribute("Relentless Damage Penalty") or 0
        if relentlessPenalty > 0 then
            local exemptToken = attacker:RelentlessDamageCaster()
            local selfToken = dmhub.LookupToken(self)
            local exemptId = exemptToken ~= nil and exemptToken.charid or nil
            if selfToken == nil or exemptId == nil or selfToken.charid ~= exemptId then
                local reduced = amount - relentlessPenalty
                if reduced < 0 then reduced = 0 end
                if reduced ~= amount then
                    note = string.format('%s; Relentless reduced by %d to %d', note, amount - reduced, reduced)
                    amount = reduced
                end
            end
        end
    end

	symbols = symbols or {}
	symbols.rawdamage = originalAmount
	symbols.damagetype = damageType
	symbols.damageimmunity = resistanceEntry
    symbols.damagesound = symbols.damagesound
	symbols.sourcedescription = sourceDescription
    symbols.keywords = StringSet.new{
        strings = table.keys(keywords or {})
    }
	self:TakeDamage(amount, note, symbols)

	return {
		damageDealt = amount
	}
end

function creature:CheckBelowZeroHitpoints()
	if (not GameSystem.allowNegativeHitpoints) and self.damage_taken > self:MaxHitpoints() then
		--can't really have less than 0 hitpoints.
		self.damage_taken = self:MaxHitpoints()
	end
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMCreature.lua:4332
function creature.Heal(self, amount, note)
	if type(amount) == 'string' then
		amount = dmhub.RollInstant(amount)
	end

	if type(amount) ~= 'number' then
		return
	end

	if amount <= 0 then
		return
	end

	self:CheckBelowZeroHitpoints()

	self.damage_taken = self.damage_taken - amount
	if self.damage_taken < 0 then
		self.damage_taken = 0
	end

	self:ResetDeathSavingThrowStatus()

	self:GetStatHistory("stamina"):Append{
		note = note or string.format("%d Healing", amount),
		set = self:CurrentHitpoints(),
		disposition = "good",
	}

	self:RecordDamageEntry{
		heal = amount,
	}


	self:DispatchEvent("regainhitpoints", {})
end
--]==]

function ModStr(result)
	result = tonum(result)
	if result >= 0 then
		return string.format("+%d", math.floor(result))
	else
		return string.format("%d", math.floor(result))
	end
end


function creature.SavingThrowModStr(self, saveid)
	local result = self:SavingThrowMod(saveid)
	return ModStr(result)
end

--------------------------
--ROLLS
--------------------------

function creature:GetAttributeRoll(attr, advantageType, options)
	return string.format("%s+%d %s", GameSystem.BaseSkillRoll, self:AttributeMod(attr), advantageType or '')
end

function creature:GetModifiersForAttributeRoll(attr, options)
	return self:GetModifiersForD20Roll('skill:' .. attr, options)
end

function creature:ConsumeResourcesForD20Roll(rollid, options)
	local modifiersUsed = self:GetModifiersForD20Roll(rollid, options)
	local resourceConsumed = false
	for i,mod in ipairs(modifiersUsed) do
		resourceConsumed = resourceConsumed or mod.modifier:ConsumeResource(self)
	end
	if resourceConsumed then
		local ourToken = dmhub.LookupToken(self)
		if ourToken ~= nil then
			--D&D 5e d20 resource use, outside any ModifyProperties; kept until 5e's future is decided.
			---@diagnostic disable-next-line: deprecated
			ourToken:Upload("used resource")
		end
	end
end

function creature.RollAttributeCheck(self, attr, advantageType)
	local rollStr = self:GetAttributeRoll(attr, advantageType)
	rollStr = self:ApplyModifiersToD20Roll("skill:" .. attr, rollStr)
	self:ConsumeResourcesForD20Roll('skill:' .. attr)

	dmhub.Roll{
		roll = rollStr,
		description = creature.attributesInfo[attr].description .. ' Check',
		tokenid = dmhub.LookupTokenId(self),
	}
end

function creature.ShowAttributeRollDialog(self, attr)
	local attrDesc = creature.attributesInfo[attr].description
	local modifiers = self:GetModifiersForD20Roll('skill:' .. attr, {})

	local rollid
	rollid = GameHud.instance.rollDialog.data.ShowDialog{
		title = string.format("%s Check", attrDesc),
		roll = self:GetAttributeRoll(attr, '', {}),
		description = string.format("%s Check", attrDesc),
		creature = self,

		modifiers = modifiers,
		type = 'check',
		subtype = 'skill:' .. attr,

		completeRoll = function(rollInfo)
		end,

		cancelRoll = function()
		end,
	}

	return rollid
end


function creature.SavingThrowProficiencyLevel(self, saveid)
	return creature.proficiencyKeyToValue[self:SavingThrowProficiency(saveid)]
end

function creature:SavingThrowProficiencyMultiplier(saveid)
	return self:SavingThrowProficiencyLevel(saveid).multiplier
end

function creature:ShowSavingThrowRollDialog(saveid)
	local saveInfo = creature.savingThrowInfo[saveid]
	if saveInfo == nil then
		return
	end

	local attrDesc = saveInfo.description
	
	local proficient = self:HasSavingThrowProficiency(saveid)
	local modifiers = self:GetModifiersForD20Roll('save:' .. saveid, { proficient = proficient })

	local rollStr = string.format("%s + %d", GameSystem.BaseSavingThrowRoll, self:SavingThrowMod(saveid))

	local rollid
	rollid = GameHud.instance.rollDialog.data.ShowDialog{
		title = string.format("%s Saving Throw", attrDesc),
		roll = rollStr,
		description = string.format("%s Saving Throw", attrDesc),
		creature = self,

		modifiers = modifiers,
		type = 'd20',
		subtype = string.format("save:%s", saveid),

		completeRoll = function(rollInfo)
		end,

		cancelRoll = function()
		end,
	}

	return rollid
end

function creature:ProficientInSkill(skillInfo)
	return self:SkillProficiencyMultiplier(skillInfo) >= 1
end

function creature:GetCategorizedSkills()
	local categorizedSkills = {}

	for _,cat in ipairs(Skill.categories) do
		local skills = {}
		for _,skill in ipairs(Skill.SkillsInfo) do
			if skill.category == cat.id and self:ProficientInSkill(skill) then
				skills[#skills+1] = { id = skill.id, name = skill.name }
			end
		end
		table.sort(skills, function(a,b) return a.name < b.name end)
		categorizedSkills[#categorizedSkills+1] = {
			id = cat.id,
			skills = skills,
		}
	end
	table.sort(categorizedSkills, function(a,b) return a.id < b.id end)

	return categorizedSkills
end

function creature:ShowSkillRollDialog(skillInfo, args)
	local attrDesc = skillInfo.name

	local modifiers = self:GetModifiersForD20Roll('skill:' .. skillInfo.id, { proficient = self:ProficientInSkill(skillInfo) })

	local rollStr = string.format("%s + %d + ProficiencyBonus*ProficiencyMultiplier where ProficiencyMultiplier = %f", GameSystem.BaseSkillRoll, self:CalculateAttribute(skillInfo.id, self:GetAttribute(skillInfo.attribute):Modifier()), self:SkillProficiencyMultiplier(skillInfo))

	local params = {
		title = string.format("%s Check", attrDesc),
		roll = rollStr,
		description = string.format("%s Check", attrDesc),
		creature = self,

		modifiers = modifiers,
		type = 'd20',
		subtype = string.format("skill:%s", skillInfo.id),

		completeRoll = function(rollInfo)
		end,

		cancelRoll = function()
		end,
	}

	if args ~= nil then
		for k,v in pairs(args) do
			params[k] = v
		end
	end

	local rollid
	rollid = GameHud.instance.rollDialog.data.ShowDialog(params)

	return rollid
end

function creature:GetSavingThrowRoll(saveid, advantageType, options)
	local rollStr = string.format("%s+%d %s", GameSystem.BaseSavingThrowRoll, self:SavingThrowMod(saveid), advantageType or '')
	return self:ApplyModifiersToD20Roll('save:' .. saveid, rollStr, options)
end

function creature:GetModifiersForSavingThrowRoll(saveid, options)

	options = options or {}

	options.proficient = self:HasSavingThrowProficiency(saveid)

	local modifiers = self:GetModifiersForD20Roll('save:' .. saveid, options)

	if options.casterid ~= nil then
		self.casterid = options.casterid
	end

	if saveid == 'dex' and (not options.nocover) then

		local casterToken = nil
		local ourToken = nil
		if options.casterid then
			casterToken = dmhub.GetTokenById(options.casterid)
			ourToken = dmhub.LookupToken(self)
		end

		local coverTooltip = "Choose the amount of cover you have."
		local coverAmount = "none"

		if casterToken ~= nil and ourToken ~= nil then
			local coverInfo = dmhub.GetCoverInfo(casterToken, ourToken, casterToken.properties:GetPierceWalls())
			if coverInfo ~= nil then
				if coverInfo.cover == 1 then
					coverTooltip = string.format("%s\n<color=#aaffaaff>There is a %s in the way, providing Half Cover.", coverTooltip, coverInfo.description)
					coverAmount = "half"
				elseif coverInfo.cover == 2 then
					coverAmount = "threequarters"
					coverTooltip = string.format("%s\n<color=#aaffaaff>There is a %s in the way, providing Three Quarters Cover.", coverTooltip, coverInfo.description)
				else
					coverAmount = "fullcover"
					coverTooltip = string.format("%s\n<color=#aaffaaff>There is a %s in the way, providing Full Cover.", coverTooltip, coverInfo.description)
				end
			end
		end

		--dex savings throws can have cover.
		modifiers[#modifiers+1] = {
			text = "Cover",
			tooltip = coverTooltip,
			modifierOptions = {
				{
					id = "none",
					text = "No Cover",
					mod = CharacterModifier.StandardModifiers.SavingThrowNoCover,
				},
				{
					id = "half",
					text = "Half Cover",
					mod = CharacterModifier.StandardModifiers.SavingThrowHalfCover,
				},
				{
					id = "threequarters",
					text = "Three Quarters Cover",
					mod = CharacterModifier.StandardModifiers.SavingThrowThreeQuartersCover,
				},
				{
					id = "fullcover",
					text = "Full Cover",
					mod = CharacterModifier.StandardModifiers.SavingThrowThreeQuartersCover,
					disableRoll = "You automatically succeed and don't need to roll since you have full cover.",
				},
			},
			hint = {
				result = coverAmount,
				justification = {"Choose the amount of cover you have."},
			},
		}

	end

	return modifiers
end

function creature.RollSavingThrow(self, saveid, advantageType)
	local rollStr = self:GetSavingThrowRoll(saveid, advantageType)

	self:ConsumeResourcesForD20Roll('save:' .. saveid)

	dmhub.Roll{
		roll = rollStr,
		description = creature.savingThrowInfo[saveid].description .. ' Saving Throw',
		tokenid = dmhub.LookupTokenId(self),
	}
end

--passive modifiers.
function creature.SetBasePassiveModOverride(self, skillInfo, value)
	local passives = self:get_or_add("passives", {})
	passives[skillInfo.id] = value
end

function creature.BasePassiveModNoOverride(self, skillInfo)
	return 10 + self:SkillMod(skillInfo)
end

function creature.BasePassiveModOverride(self, skillInfo)
	local passives = self:try_get("passives")
	if passives == nil then
		return nil
	end

	return passives[skillInfo.id]
end

function creature.BasePassiveMod(self, skillInfo)
	local override = self:BasePassiveModOverride(skillInfo)
	if override ~= nil then
		return override
	end
	return self:BasePassiveModNoOverride(skillInfo)
end

function creature.DescribePassiveModModifications(self, skillInfo)
	return self:DescribeModifications(string.format('PASSIVE-%s', skillInfo.id), self:BasePassiveMod(skillInfo))
end

function creature.PassiveMod(self, skillInfo)
	return self:CalculateAttribute(string.format('PASSIVE-%s', skillInfo.id), self:BasePassiveMod(skillInfo))
end

function creature:GetSkillCheckRoll(skillInfo, advantageType, options)
	local rollStr = string.format("%s+%d %s", GameSystem.BaseSkillRoll, self:SkillMod(skillInfo), advantageType or '')
	return self:ApplyModifiersToD20Roll('skill:' .. skillInfo.id, rollStr, options)
end

function creature:GetModifiersForSkillCheckRoll(skillInfo, options)
	options = options or {}
	options.proficient = self:ProficientInSkill(skillInfo)
	return self:GetModifiersForD20Roll('skill:' .. skillInfo.id, options)
end

function creature.RollSkillCheck(self, skillInfo, advantageType)
	local rollStr = self:GetSkillCheckRoll(skillInfo, advantageType)
	self:ConsumeResourcesForD20Roll('skill:' .. skillInfo.id)
	dmhub.Roll{
		roll = rollStr,
		description = skillInfo.name .. ' Check',
		tokenid = dmhub.LookupTokenId(self),
	}
end

--private function for when we complete initiative.
function creature.CompleteInitiative(self, rollInfo)
	if GameHud.instance and GameHud.instance.tokenInfo.initiativeQueue ~= nil then
		local token = dmhub.LookupToken(self)
		if token ~= nil then
			local initiativeId = InitiativeQueue.GetInitiativeId(token)
			local dexterity = self:GetAttribute('dex'):Value()
			GameHud.instance.tokenInfo.initiativeQueue:SetInitiative(initiativeId, rollInfo.total, dexterity)
			GameHud.instance.tokenInfo.UploadInitiative()

			self:DispatchEvent("rollinitiative", {})
		end
	end
end

--gets when the creature ended its last turn.
function creature:GetEndTurnTimestamp()
	if GameHud.instance and GameHud.instance.tokenInfo.initiativeQueue ~= nil then
		local token = dmhub.LookupToken(self)
		if token ~= nil then
			local initiativeId = InitiativeQueue.GetInitiativeId(token)
			local entry = GameHud.instance.tokenInfo.initiativeQueue.entries[initiativeId]
			if entry ~= nil then
				return rawget(entry, "endTurnTimestamp")
			end
		end
	end

	return nil
end


function creature.ShowInitiativeRollDialog(self)
	local modifiers = self:GetModifiersForD20Roll('initiative', {})
	
	local rollStr = self:GetInitiativeRoll()

	local rollid
	rollid = GameHud.instance.rollDialog.data.ShowDialog{
		title = "Roll for Initiative",
		roll = rollStr,
		description = "Initiative Roll",
		creature = self,

		modifiers = modifiers,
		type = 'check',
		subtype = 'initiative',

		completeRoll = function(rollInfo)
			creature.CompleteInitiative(self, rollInfo)
		end,

		cancelRoll = function()
		end,
	}

	return rollid
end

function creature:GetInitiativeRoll()
	return string.format("%s+%d", GameSystem.BaseInitiativeRoll, self:InitiativeBonus())
end

function creature.RollInitiative(self)


	dmhub.Roll({
		roll = self:ApplyModifiersToD20Roll('initiative', self:GetInitiativeRoll()),
		description = 'Initiative Roll',
		complete = function(rollInfo)
			creature.CompleteInitiative(self, rollInfo)
		end,
		tokenid = dmhub.LookupTokenId(self),
	})
end

function creature:ResetDeathSavingThrowStatus()
	self.deathSavingThrowFailures = 0
	self.deathSavingThrowSuccesses = 0
	self.deathSavingThrowHistory = nil
end

function creature:AddDeathSavingThrowFailure(num)
	if num == nil then
		num = 1
	end
	self.deathSavingThrowFailures = self:GetNumDeathSavingThrowFailures() + num
	local history = self:get_or_add("deathSavingThrowHistory", {})
	history[#history+1] = {
		timestamp = ServerTimestamp(),
		result = "fail",
		num = num,
	}
end

function creature:AddDeathSavingThrowSuccess(num)
	if num == nil then
		num = 1
	end
	self.deathSavingThrowSuccesses = self:GetNumDeathSavingThrowSuccesses() + num
	local history = self:get_or_add("deathSavingThrowHistory", {})
	history[#history+1] = {
		timestamp = ServerTimestamp(),
		result = "success",
		num = num,
	}
end

function creature:GetDeathSavingThrowStatus(index)
	for _,info in ipairs(self:try_get("deathSavingThrowHistory",{})) do
		index = index - info.num
		if index <= 0 then
			return info.result
		end
	end

	return nil
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMCreature.lua:2005
function creature:GetNumDeathSavingThrowFailures()
	if self:CurrentHitpoints() <= 0 then
		return self:try_get('deathSavingThrowFailures', 0)
	else
		return 0
	end
end
--]==]

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMCreature.lua:2001
function creature:GetNumDeathSavingThrowSuccesses()
	if self:CurrentHitpoints() <= 0 then
		return self:try_get('deathSavingThrowSuccesses', 0)
	else
		return 0
	end
end
--]==]

--args : {completefn = function(RollInfo)?}?
function creature:RollDeathSavingThrow(args)

	local thisCreature = self

	local completefn = function(rollInfo)
		local matchingOutcome = rollInfo.properties:GetOutcome(rollInfo)
		if matchingOutcome == nil then
			return
		end

		if matchingOutcome.outcome == 'Critical Fail' then
			self:AddDeathSavingThrowFailure(2)
		elseif matchingOutcome.outcome == 'Fail' then
			self:AddDeathSavingThrowFailure()
		elseif matchingOutcome.outcome == 'Success' then
			self:AddDeathSavingThrowSuccess()
		else
			thisCreature:Heal(1, 'Critical success on death saving throw')
		end

		local token = dmhub.LookupToken(thisCreature)
		if token ~= nil then
			--D&D 5e death saves, outside any ModifyProperties; kept until 5e's future is decided.
			---@diagnostic disable-next-line: deprecated
			token:Upload('Death saving throw result')
		end

		if args ~= nil and args.completefn ~= nil then
			args.completefn(rollInfo)
		end
	end

	local rollProperties = GameSystem.GetRollProperties("deathsave")

	local modifiers = self:GetModifiersForD20Roll('save:death', {})

	local rollid
	rollid = GameHud.instance.rollDialog.data.ShowDialog{
		title = 'Death Saving Throw',
		roll = GameSystem.CalculateDeathSavingThrowRoll(self),
		description = "Death Saving Throw",
		creature = self,
		autoroll = true,


		modifiers = modifiers,
		type = 'd20',
		subtype = 'save:death',

		completeRoll = completefn,

		rollProperties = rollProperties,
	}



--local guid = dmhub.GenerateGuid()
--dmhub.Roll{
--	guid = guid,
--	roll = "1d20",
--	description = "Death Saving Throw",
--	tokenid = dmhub.LookupTokenId(self),
--	complete = completefn,
--	properties = rollProperties,
--}

	return rollid
end

--Lua properties that we attach to a dice roll.
--- @class RollProperties: GameType
--- @field new fun(o?: table): RollProperties
--- @field displayType string How the roll result is displayed: "none", "attack", "damage", etc.
--- @field criticalHitDamage boolean If true, this roll contributes to critical hit extra damage.
--- @field lowerIsBetter boolean If true, lower roll values are treated as better outcomes.
--- @field changeOutcomeOnCriticalRoll number Outcome index adjustment applied on a natural critical.
--- @field changeOutcomeOnFumbleRoll number Outcome index adjustment applied on a natural fumble.
--- @field tableRef? RollTableReference The table whose rows are the outcomes, for a roll on a table.
--- @field multitargets? table[] Per-target state of a roll against several targets ({tokenid, boons, banes, surges, modifiersUsed, ...}); set by the roll dialog.
--- @field castid? string Id of the ability cast this roll belongs to; set by the roll dialog.
--- @field overrideMessage? string Why the result was overridden (e.g. "X overrode the result"); shown on the chat card.
--- @field overrideBy? string Who overrode the result: "Director" or the player's name, for a record of play (History).
--- @field overrideOutcome? table An outcome entry ({outcome = "Hit", value = 8, ...}) that GetOutcome returns instead of matching the roll.
--- Properties attached to a dice roll result to control outcome display and resolution.
RollProperties = RegisterGameType("RollProperties")

RollProperties.displayType = "none"
RollProperties.criticalHitDamage = false
RollProperties.lowerIsBetter = false
RollProperties.changeOutcomeOnCriticalRoll = 0
RollProperties.changeOutcomeOnFumbleRoll = 0

function RollProperties:ResetMods()
end

function RollProperties:CustomPanel(message)
	return nil
end

function RollProperties.UpdateOutcomesAfterEvents(self, castingCreature, targetCreature)
end

function RollProperties:CompareDiceRoll(roll, requirement)
	if self.lowerIsBetter then
		return roll <= requirement
	else
		return roll >= requirement
	end
end

--Allows us to add a possible outcome to a roll. E.g. { outcome = "Hit", value = 8, color = '#00ff00' }.
--value is optional, and always matches if true. We match the last added outcome that
--the dice meet or exceed.
function RollProperties:AddOutcome(outcome)
	local outcomes = self:get_or_add("outcomes", {})
	outcomes[#outcomes+1] = outcome
end

function RollProperties:Outcomes()
	if self:try_get("tableRef") ~= nil then
		local result = {}
		local t = self.tableRef:GetTable()
        if t ~= nil then
            local rollInfo = t:CalculateRollInfo()
            --nil when the rows' weights sum below 1 (e.g. every row at weight 0): no outcomes.
            if rollInfo == nil then
                return result
            end

            for i,row in ipairs(t.rows) do
                result[#result+1] = {
                    outcome = row.value:ToString(),
                    value = rollInfo.rollRanges[i].min,
                    color = "#ffffff",
                }
            end

            return result
        end
	end
	return self:get_or_add("outcomes", {})
end

--find the roll needed to get a certain outcome. e.g. FindOutcomeRequirement("Hit")
function RollProperties:FindOutcomeRequirement(rollInfo, name)
	for _,outcome in ipairs(self:Outcomes()) do
		if outcome.outcome == name then
			return outcome.value
		end
	end

	return nil
end

function RollProperties:HasOutcomes()
	local outcomes = self:Outcomes()
	return #outcomes > 0
end

--Get the outcome that the roll matches.
function RollProperties:GetOutcome(rollInfo)

    if self:has_key("overrideOutcome") then
        return self.overrideOutcome
    end
	
	local result = nil
	local outcomes = self:Outcomes()

	local criticalRoll = rollInfo.nat20
	local fumbleRoll = rollInfo.nat1

	if fumbleRoll then
		for _,outcome in ipairs(outcomes) do
			if outcome.fumbleRoll then
				return outcome
			end
		end
	end

	if criticalRoll then
		for _,outcome in ipairs(outcomes) do
			if outcome.criticalRoll then
				return outcome
			end
		end
	end

	if rollInfo.autofailure then
		for _,outcome in ipairs(outcomes) do
			if outcome.failure and (outcome.degree or 1) == 1 then
				return outcome
			end
		end

		return {
			outcome = "Failure",
			color = '#ff0000',
			failure = true,
		}
	end

	if rollInfo.autosuccess then
		for _,outcome in ipairs(outcomes) do
			if outcome.success and (outcome.degree or 1) == 1 then
				return outcome
			end
		end

		return {
			outcome = "Success",
			color = '#00ff00',
			success = true,
		}
	end

	local resultIndex = nil
	--go through the possible outcomes and return the latest one that we match.
	for i,outcome in ipairs(outcomes) do
		if tonumber(outcome.value) == nil or (tonumber(rollInfo.total) ~= nil and self:CompareDiceRoll(tonumber(rollInfo.total), tonumber(outcome.value))) then
			result = outcome
			resultIndex = i
		end
	end

	if rollInfo.autocrit and result ~= nil and result.success then
		criticalRoll = true
		for _,outcome in ipairs(outcomes) do
			if outcome.criticalRoll then
				return outcome
			end
		end
	end

	if criticalRoll and self.changeOutcomeOnCriticalRoll ~= 0 and resultIndex ~= nil then
		result = outcomes[resultIndex+self.changeOutcomeOnCriticalRoll] or result
	end

	if fumbleRoll and self.changeOutcomeOnFumbleRoll ~= 0 and resultIndex ~= nil then
		result = outcomes[resultIndex+self.changeOutcomeOnFumbleRoll] or result
	end

	return result
end

function RollProperties:GetOutcomeOfValue(val)
	local result = nil
	local outcomes = self:Outcomes()
	--go through the possible outcomes and return the latest one that we match.
	for i,outcome in ipairs(outcomes) do
		if outcome.value == nil or self:CompareDiceRoll(val, outcome.value) then
			result = outcome
		end
	end

	return result
end

--options can include these functions:
--  completeAttackRoll: when the to-hit roll completes rolling this is called
--  completeAttack: when the entire attack is completed (including damage, or including a miss with no damage roll) this is called. bool argument which is true iff the attack hit. Options argument: {criticalHit = true if a critical hit}
--  cancelAttack: When the user cancels out either on the attack roll or the damage roll.
function creature.RollAttackHit(self, attack, target, options)
	local optionsCopy = DeepCopy(options or {})

	--"cast" is the one symbol we want to not deep copy.
	if optionsCopy.symbols ~= nil and optionsCopy.symbols.cast ~= nil then
		optionsCopy.symbols.cast = options.symbols.cast
	end

	options = optionsCopy

	local beginAttack = options.beginAttack
	local completeAttack = options.completeAttack
	local cancelAttack = options.cancelAttack
	local keywords = options.keywords

	options.beginAttack = nil
	options.completeAttack = nil
	options.cancelAttack = nil
	options.keywords = nil

	local completefn
	
	local rollProperties = nil

	local selfToken = dmhub.LookupToken(self)
	local selfName = creature.GetTokenDescription(selfToken)
	local attackName = attack.name
	local targetCreature = nil

	if target ~= nil and target.properties ~= nil then

		targetCreature = target.properties

		rollProperties = GameSystem.GetRollProperties("attack", targetCreature:ArmorClass())

		completefn = function(rollInfo)

			local matchingOutcome = rollInfo.properties:GetOutcome(rollInfo)

			--don't dispatch this event to allow it to immediately alter things.
			targetCreature:TriggerEvent("attacked", {
				outcome = matchingOutcome.outcome,
				roll = rollInfo.total,
				attack = GenerateSymbols(attack),
				attacker = GenerateSymbols(self),
			})

			--update the armor class and make sure this still hits.
			rollInfo.properties:UpdateOutcomesAfterEvents(self, targetCreature)
			matchingOutcome = rollInfo.properties:GetOutcome(rollInfo)

			if options.completeAttackRoll ~= nil then
				options.completeAttackRoll(rollInfo)
				options.completeAttackRoll = nil
			end


			if matchingOutcome ~= nil then
				local args = {
					outcome = matchingOutcome.outcome,
					degree = matchingOutcome.degree,
					attack = GenerateSymbols(attack),
					target = GenerateSymbols(targetCreature),
				}

				self:TriggerEvent("attack", args)

				if matchingOutcome.failure then
					self:TriggerEvent("miss", args)

					if matchingOutcome.degree > 1 then
						self:TriggerEvent("fumble", args)
					end
				end
			end

			if matchingOutcome ~= nil and matchingOutcome.success then

				local criticalHit = matchingOutcome.degree > 1

				options.roll = rollInfo or {}

				--standard modifier descriptions with modifier field and hint.
				local modifiers = self:GetDamageRollModifiers(attack, target, options)

				for _,mod in ipairs(modifiers) do
					if mod.modifier ~= nil then
						mod.modifier:InstallSymbolsFromContext{
							ability = GenerateSymbols(options.ability),
							attack = GenerateSymbols(attack),
						}
					end
				end

				--damage checkboxes can be passed in from the ability. Note that these
				--are not standard modifiers with a "modifier" field. ShowDialog knows what to do with them.
				for _,mod in ipairs(options.damageCheckboxes or {}) do
					modifiers[#modifiers+1] = mod
				end

				local rollid
				rollid = GameHud.instance.rollDialog.data.ShowDialog{
					title = 'Roll for Damage',
					roll = attack:DescribeDamageRoll(),
					description = target:DescribeRollAgainst(string.format("%s Damage Roll", attackName)),
					creature = self,
					targetCreature = targetCreature,

					--hint the target so damage indicators are shown over them.
					targetHints = {
						{
							charid = target.id,
							half = false,
						},
					},
					modifiers = modifiers,
					type = 'damage',
					critical = criticalHit,
					delay = 1,
					completeRoll = function(rollInfo)

						local attackInfo = {
							criticalHit = criticalHit,
							damageRaw = 0,
							damageDealt = 0,
						}

						target:ModifyProperties{
							description = "Damaged",
							execute = function()
								targetCreature:TriggerEvent("hit", {
									attacker = GenerateSymbols(self),
									attack = GenerateSymbols(attack),
								})
								self:RecordDamageEntry{
									id = rollid or dmhub.GenerateGuid(),
									damage = 0,
								}

								for catName,value in pairs(rollInfo.categories) do
									local result = targetCreature:InflictDamageInstance(value, catName, keywords, string.format("%s's %s", selfName, attackName), { criticalhit = rollInfo.properties.criticalHitDamage, attacker = self })
									attackInfo.damageRaw = attackInfo.damageRaw + value
									attackInfo.damageDealt = attackInfo.damageDealt + result.damageDealt
								end

								if targetCreature:HasConcentration() then
									--trigger a concentration roll.
									local saveInfo = GameSystem.ConcentrationSavingThrow(targetCreature, attackInfo.damageDealt)
									if saveInfo ~= nil then
										targetCreature:CheckToMaintainConcentration(saveInfo)
									end
								end

								self:ClearMomentaryOngoingEffects()
								targetCreature:ClearMomentaryOngoingEffects()
							end,
						}

						if completeAttack then
							completeAttack(true, attackInfo)
						end
					end,

					cancelRoll = function()
						if cancelAttack ~= nil then
							cancelAttack()
						end
					end,

				}

			else
				if completeAttack then
					completeAttack(false, {})
				end
			end

			targetCreature:ClearMomentaryOngoingEffects()
			self:ClearMomentaryOngoingEffects()

		end
	end

	local attackSymbols = {
		attack = attack,
		target = targetCreature,
	}

	local modifiers = self:GetModifiersForD20Roll('attack', attackSymbols)

	local attackRanged = attack:IsRanged(selfToken, target) --okay for target of IsRanged to be nil.

	if attackRanged and GameRules.TokenNearEnemies(selfToken) then
		modifiers[#modifiers+1] = {
			modifier = CharacterModifier.DuplicateAndAddContext(CharacterModifier.StandardModifiers.RangedAttackWithEnemiesNearby, attackSymbols),
			hint = {
				result = "true",
				justification = {"Using a ranged weapons with enemies nearby"},
			},
		}

		--clear if there is no modifier for it in our rules.
		if modifiers[#modifiers].modifier == nil then
			modifiers[#modifiers] = nil
		end
	end

	if attackRanged and target ~= nil then
		--only ActivatedAbility passes a target, and it calls this on a live caster token's properties.
		---@cast selfToken -nil
		--D&D 5e long-range check in feet: Distance counts a diagonal as 7 under 5e's 5 units per square.
		---@diagnostic disable-next-line: deprecated
		local range = selfToken:DistanceInFeet(target) - 2.5

		if range > attack:RangeNormal() then
			modifiers[#modifiers+1] = {
				modifier = CharacterModifier.DuplicateAndAddContext(CharacterModifier.StandardModifiers.RangedAttackDistant, attackSymbols),
				hint = {
					result = "true",
					justification = {string.format("This enemy is %d feet away, while the attack's normal range is %d feet.", round(range), round(attack:RangeNormal()))},
				},
			}

			--clear if there is no modifier for it in our rules.
			if modifiers[#modifiers].modifier == nil then
				modifiers[#modifiers] = nil
			end
		end
	end

	if target ~= nil and target.properties ~= nil then
		local targetModifiers = target.properties:GetModifiersForAttackAgainstUs(self, attack)
		dmhub.Debug('TARGET MODIFIERS AGAINST US: ' .. #targetModifiers)
		for i,mod in ipairs(targetModifiers) do
			modifiers[#modifiers+1] = mod
		end
	end

	local rollStr = string.format("%s+%s", GameSystem.BaseAttackRoll, attack.hit)

	local rollDescription
	if targetCreature ~= nil then
		rollDescription = target:DescribeRollAgainst(string.format("%s Attack Roll", attackName))
	else
		rollDescription = string.format("%s Attack Roll", attackName)
	end

	GameHud.instance.rollDialog.data.ShowDialog{
		title = 'Attack With ' .. attack.name,
		description = rollDescription,
		roll = rollStr,
		creature = self,
		targetCreature = targetCreature,
		modifiers = modifiers,
		type = 'd20',
		subtype = 'attack',
		symbols = options.symbols,
		autoroll = options.autoroll,
		beginRoll = beginAttack,
		completeRoll = completefn,

		cancelRoll = function()
			if cancelAttack ~= nil then
				cancelAttack()
			end
		end,
		rollProperties = rollProperties,
	}
end

function creature.RollAttackDamage(self, attack)
	dmhub.Roll({
		roll = attack:DescribeDamageRoll(),
		description = 'Damage With ' .. attack.name,
		tokenid = dmhub.LookupTokenId(self),
	})
end

function creature.SkillModStr(self, skillInfo)
	local result = self:SkillMod(skillInfo)
	return ModStr(result)
end

function creature.SkillProficiencyMultiplier(self, skillInfo)
	return self:SkillProficiencyLevel(skillInfo).multiplier

end

function creature.SkillProficiencyLevel(self, skillInfo)
	return GameSystem.NotProficient()
end

--commands that can be executed on creatures.
creature.commands = {
	initiative = function(self)
		self:RollInitiative()
	end,

	inventory = function(self)
		local tok = dmhub.LookupToken(self)
		if tok ~= nil then
			tok:ShowSheet("Inventory") --'big' inventory
			--gamehud:ShowInventory(tok) --'small' inventory
		end
	end,
}

local ParseAdvantage = function(str)
	if str == nil then
		return nil
	end
	str = string.lower(str)
	if str ~= '' then
		if string.startswith('advantage', str) then
			return 'advantage'
		elseif string.startswith('disadvantage', str) then
			return 'disadvantage'
		end
	end

	return nil
end

for k,v in pairs(creature.attributesInfo) do
	local attr = k
	local commandKey = string.lower(v.description)
	creature.commands[commandKey] = function(self, arg1, arg2)
		local advantage = ParseAdvantage(arg1) or ParseAdvantage(arg2)
		if (arg1 == 'save' or arg2 == 'save') and creature.savingThrowInfo[attr] ~= nil then
			self:RollSavingThrow(attr, advantage)
		else
			self:RollAttributeCheck(attr, advantage)
		end
	end
end

for k,v in pairs(creature.savingThrowInfo) do
	local saveid = k
	local commandKey = string.lower(v.description)
	if creature.attributesInfo[k] == nil then
		creature.commands[commandKey] = function(self, arg1, arg2)
			local advantage = ParseAdvantage(arg1) or ParseAdvantage(arg2)
			self:RollSavingThrow(saveid, advantage)
		end
	end

end

--resistances

--damageType is like 'magic slashing' or 'bludgeoning'.
--Returns { resistance = 'Resistant', 'Vulnerable', 'Immune', or nil, dr = number or nil, percent = number or nil }
--percent is the percent of damage that we will ultimately take.
function creature.DamageResistance(self, damageType, keywords)

	local result = {}

	damageType = string.lower(damageType)
	local magical = false
	if string.startswith(damageType, 'magic ') then
		damageType = string.sub(damageType, 7)
		magical = true
	end
	if string.startswith(damageType, 'magical ') then
		damageType = string.sub(damageType, 9)
		magical = true
	end

    print("RESISTANCE:: KEYWORDS =", keywords)

	--this flag is set if we have a combination of vulnerable and resistance which means we can't have either.
	local resistanceCanceled = false

	for i,entry in ipairs(self:CalculateResistances()) do
		local keywordsMatch = true

        local haveKeywords = keywords ~= nil and entry:try_get("keywords") ~= nil
        if haveKeywords then
            for k,_ in pairs(keywords) do
                haveKeywords = true
                break
            end
            if haveKeywords then
                haveKeywords = false
                for k,_ in pairs(entry.keywords) do
                    haveKeywords = true
                    break
                end
            end
        end

		if haveKeywords then
			keywordsMatch = false
			for keyword,_ in pairs(entry.keywords) do
				if keywords[keyword] then
					keywordsMatch = true
				end
			end
		elseif keywords == nil and (entry:has_key("keywords") and #entry.keywords > 0) then
			keywordsMatch = false
		end

		if keywordsMatch then
			local dr = entry.dr

			if (entry.damageType == damageType or entry.damageType == "all") and (magical == false or (not entry.nonmagic)) then
				if entry.apply == 'Damage Reduction' then
                    if entry.stacks then
                        if dr >= 0 then
                            result.stacking_result = (result.stacking_result or 0) + dr
                        else
                            result.stacking_weakness = (result.stacking_weakness or 0) + dr
                        end
                    elseif dr > 0 then
					    result.dr = math.max((result.dr or 0), dr)
                    else
                        result.weakness = math.min((result.weakness or 0), dr)
                    end
                    -- track "all"-type DR separately so type-specific immunity bypass
                    -- does not accidentally skip immunity-to-all-damage entries
                    if entry.damageType == "all" then
                        if entry.stacks then
                            if dr >= 0 then
                                result.all_stacking_result = (result.all_stacking_result or 0) + dr
                            else
                                result.all_stacking_weakness = (result.all_stacking_weakness or 0) + dr
                            end
                        elseif dr > 0 then
                            result.allTypeDr = math.max((result.allTypeDr or 0), dr)
                        else
                            result.all_weakness = math.min((result.all_weakness or 0), dr)
                        end
                    end
				elseif entry.apply == 'Percent Reduction' then
					if result.percent == nil then
						result.percent = 1
					end
					result.percent = (1 - dr) * result.percent
				else
					if (result.resistance == nil and not resistanceCanceled) or result.resistance == entry.apply then
						result.resistance = entry.apply
					elseif result.resistance == 'Immune' or entry.apply == 'Immune' then
						result.resistance = 'Immune'
					else
						--we have a combination of vulnerable and resistance, which means we can't have either.
						result.resistance = nil
						resistanceCanceled = true
					end
				end
			end
		end
	end

    -- dr/allTypeDr are the NET values (immunity + weakness) for normal damage
    -- application. weaknessDr (negative component) and allTypeImmunityDr (positive
    -- "all"-type component) are kept separate so immunity bypass can skip only the
    -- positive part: weakness is just negative immunity and must never be bypassed.
    local weakness = (result.weakness or 0) + (result.stacking_weakness or 0)
    result.dr = (result.dr or 0) + weakness + (result.stacking_result or 0)
    result.weaknessDr = weakness
    result.weakness = nil
    result.stacking_result = nil
    result.stacking_weakness = nil
    if result.dr == 0 then
        result.dr = nil
    end
    if result.weaknessDr == 0 then
        result.weaknessDr = nil
    end

    local allImmunity = (result.allTypeDr or 0) + (result.all_stacking_result or 0)
    local allWeakness = (result.all_weakness or 0) + (result.all_stacking_weakness or 0)
    result.allTypeDr = allImmunity + allWeakness
    result.allTypeImmunityDr = allImmunity
    result.all_weakness = nil
    result.all_stacking_result = nil
    result.all_stacking_weakness = nil
    if result.allTypeDr == 0 then
        result.allTypeDr = nil
    end
    if result.allTypeImmunityDr == 0 then
        result.allTypeImmunityDr = nil
    end

	return result
end

--calculates the creature's resistances. A combination of innate resistance and from modifiers.
--returns a list of ResistanceEntry objects.
function creature:CalculateResistances()
    local result = rawget(self, "resistances")
    if result ~= nil and #result > 0 then
        result = table.shallow_copy(result)
    else
        result = {}
    end
        
	local mods = self:GetActiveModifiers()
	for i,mod in ipairs(mods) do
		mod.mod:GetResistance(mod, self, result)
	end
	
	return result
end

--gets innate/builtin resistances.
function creature.GetResistances(self)
	return self:try_get('resistances', {})
end

function creature.SetResistances(self, val)
	self.resistances = val
end

function creature.DeleteResistance(self, deleteEntry)
	local newResistance = {}
	local curResistance = self:GetResistances()
	for i,entry in ipairs(curResistance) do
		if entry ~= deleteEntry then
			newResistance[#newResistance+1] = entry
		end
	end

	self:SetResistances(newResistance)
end

function creature:ConditionImmunityDescription()
	local conditionsTable = GetTableCached(CharacterCondition.tableName)

	local items = {}
	local immunities = self:GetConditionImmunities()
	for k,_ in pairs(immunities) do
		local condition = conditionsTable[k]
		if condition ~= nil then
			items[#items+1] = condition.name
		end
	end

	if #items == 0 then
		return ""
	end

	table.sort(items, function(a,b) return a < b end)
	return string.format(tr("Immune to %s."), pretty_join_list(items))
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMCreature.lua:2381
function creature.ResistanceDescription(self)
	local entries = self:CalculateResistances()
	if #entries <= 0 then
		return ""
	end

	local result = ''

	--handle damage reduction portion.
	local damageReductionEntries = {}
	for _,entry in ipairs(entries) do
		if entry.apply == 'Damage Reduction' then
			local matchingEntry = nil
			for _,existing in ipairs(damageReductionEntries) do
				if existing.nonmagic == entry:try_get("nonmagic", false) and existing.dr == entry:try_get("dr", 0) and not existing.damageTypes[entry.damageType] then
					matchingEntry = existing
				end
			end

			if matchingEntry == nil then
				matchingEntry = {
					dr = entry:try_get("dr", 0),
					nonmagic = entry:try_get("nonmagic", false),
					damageTypes = {},
				}
				damageReductionEntries[#damageReductionEntries+1] = matchingEntry
			end

			matchingEntry.damageTypes[entry.damageType] = true
		end
	end

	for _,entry in ipairs(damageReductionEntries) do
		local desc = ""
		if entry.nonmagic then
			desc = desc .. "non-magical "
		end

		local damageTypes = {}
		for k,_ in pairs(entry.damageTypes) do
			damageTypes[#damageTypes+1] = k
		end

		table.sort(damageTypes, function(a,b) return a < b end)

		for i,damageType in ipairs(damageTypes) do
			if i == 1 then
				desc = desc .. damageType
			elseif i == #damageTypes then
				if i > 2 then
					desc = desc .. ", and " .. damageType
				else
					desc = desc .. " and " .. damageType
				end
			else
				desc = desc .. ", " .. damageType
			end
		end

		desc = desc .. " damage is "
		if entry.dr >= 0 then
			desc = desc .. string.format("reduced by %d.\n", round(entry.dr))
		else
			desc = desc .. string.format("increased by %d.\n", round(entry.dr))
		end

		--convert the first character of desc to capital and append.
		result = result .. string.upper(string.sub(desc, 1, 1)) .. string.sub(desc, 2)
	end

	--Now regular resistance
	for _,resistanceType in ipairs(ResistanceEntry.resistanceTypes) do
		local matchingEntries = {}
		local matchingEntriesNonMagical = {}
		for _,entry in ipairs(entries) do
			if entry.apply == resistanceType then
				if entry.nonmagic then
					matchingEntriesNonMagical[#matchingEntriesNonMagical+1] = entry
				else
					matchingEntries[#matchingEntries+1] = entry
				end
			end
		end

		if #matchingEntries > 0 or #matchingEntriesNonMagical > 0 then
			local description = resistanceType .. ' to '
			if #matchingEntries > 0 then
				for i,entry in ipairs(matchingEntries) do
					if i ~= 1 then
						if i == #matchingEntries then
							description = description .. ', and '
						else
							description = description .. ', '
						end
					end

					description = description .. entry.damageType
				end

				if #matchingEntriesNonMagical > 0 then
					description = description .. ' and '
				end
			end

			if #matchingEntriesNonMagical > 0 then
				description = description .. 'non-magical '

				for i,entry in ipairs(matchingEntriesNonMagical) do
					if i ~= 1 then
						if i == #matchingEntriesNonMagical then
							if i == 2 then
								--no oxford comma for lists with just 2 items.
								description = description .. ' and '
							else
								description = description .. ', and '
							end
						else
							description = description .. ', '
						end
					end

					description = description .. entry.damageType
				end
			end

			description = description .. ' damage.'

			if result ~= "" then
				result = result .. '\n'
			end

			result = result .. description
		end
	end

	return result
end
--]==]

function creature:GetGold()
	if self:has_key('gold') == false then
		return 0
	end

	return self.gold
end

function creature:GetCurrency(currencyid)
	local currencyTable = self:try_get("currency", {})
	local currencyEntry = currencyTable[currencyid]
	if currencyEntry ~= nil then
		return currencyEntry.value or 0
	end

	return 0
end

function creature:SetCurrency(currencyid, value, note)
	local currencyTable = self:get_or_add("currency", {})
	local currencyEntry = currencyTable[currencyid]
	if currencyEntry == nil then
		currencyEntry = {
			history = StatHistory.Create(),
		}
		currencyTable[currencyid] = currencyEntry
	end

	currencyEntry.value = value
	currencyEntry.history:Append{
		set = value,
		note = note,
	}
end

-------------------
-- Spells stuff.
-------------------
function creature:CalculateSpellcastingFeatures()
	local cache = rawget(self, "_tmp_spellcastingFeaturesCache")
	if cache ~= nil and cache.ngameupdate == dmhub.ngameupdate then
		return cache.result
	end

	local result = {}

	local modifiers = self:GetActiveModifiers()
	for _,mod in ipairs(modifiers) do
		mod.mod:AccumulateSpellcastingFeatures(self, result)
	end

	for _,mod in ipairs(modifiers) do
		mod.mod:ModifySpellcastingFeatures(self, result)
	end

	self._tmp_spellcastingFeaturesCache = {
		ngameupdate = dmhub.ngameupdate,
		result = result,
	}
	
	return result
end

function creature:SpellLevel()
	return self:CalculateAttribute('spellLevel', 0)
end

--keyType can be spellsPrepared, cantripsPrepared, or spellbookPrepared
function creature:AddPreparedSpellcastingSpell(spellcastingFeature, spellid, index, keyType)
	keyType = keyType or "spellsPrepared"

	local spellcasting = self:get_or_add("spellcasting", {})

	local featureInfo = spellcasting[spellcastingFeature.id]
	if featureInfo == nil then
		featureInfo = {}
		spellcasting[spellcastingFeature.id] = featureInfo
	end

	local list = featureInfo[keyType]
	if list == nil then
		list = {}
		featureInfo[keyType] = list
	end

	while #list < index do
		list[#list+1] = false
	end

	--see if the list already has this spell somewhere.
	local existingIndex = nil
	if spellid ~= nil then
		for i,existing in ipairs(list) do
			if existing == spellid then
				existingIndex = i
				break
			end
		end
	end

	--if we already have the spell then swap the slots.
	if existingIndex ~= nil then
		list[existingIndex] = list[index]
	end

	if spellid == nil then
		spellid = false
	end

	list[index] = spellid

	if keyType == "spellbookCopied" then
		--copied spells get the list minimized.
		for i=#list,1,-1 do
			if list[i] == false then
				table.remove(list, i)
			end
		end
	end
end

function creature:GetPreparedSpellcastingSpells(spellcastingFeature, keyType)
	keyType = keyType or "spellsPrepared"

	local spellcasting = self:try_get("spellcasting")
	if spellcasting == nil then
		return {}
	end

	local featureInfo = spellcasting[spellcastingFeature.id]
	if featureInfo == nil then
		return {}
	end

	return featureInfo[keyType] or {}
end

function creature:AlternativeSpellcastingCosts(spell)
	local result = {}
	local modifiers = self:GetActiveModifiers()
	for _,mod in ipairs(modifiers) do
		mod.mod:AlternativeSpellcastingCosts(mod, self, spell, result)
	end

	return result
end

function creature:AddPreparedSpell(spellid)
	local preparedSpells = self:get_or_add("preparedSpells", {})
	if not preparedSpells[spellid] then
		preparedSpells[spellid] = {
			timestamp = ServerTimestamp(),
		}
	end
end

function creature:RemovePreparedSpell(spellid)
	local preparedSpells = self:get_or_add("preparedSpells", {})
	preparedSpells[spellid] = nil
end

function creature:SwitchPreparedSpellOrder(s1, s2)
	local preparedSpells = self:get_or_add("preparedSpells", {})
	if preparedSpells[s1] ~= nil and preparedSpells[s2] ~= nil then
		local t1 = preparedSpells[s1].timestamp
		local t2 = preparedSpells[s2].timestamp
		preparedSpells[s1].timestamp = t2
		preparedSpells[s2].timestamp = t1
	end
end

local g_spellTypes = {"cantripsPrepared", "spellsPrepared"}

function creature:ListPreparedSpells()
	local features = self:CalculateSpellcastingFeatures()

	local spellsTable = GetTableCached("Spells")

	local result = {}

	for _,feature in ipairs(features) do
		for _,spellType in ipairs(g_spellTypes) do
			local spells = self:GetPreparedSpellcastingSpells(feature, spellType)
			for _,spellid in ipairs(spells) do
				if spellid then
					local id,level = SpellcastingFeature.DecodeSpellId(spellid)

					local spellInfo = spellsTable[id]
					if spellInfo ~= nil then
						spellInfo = DeepCopy(spellInfo)
						spellInfo._tmp_temporaryClone = true
						spellInfo.spellcastingFeature = feature

						if level ~= nil then
							--the spell is encoded to cast at this level by force.
							spellInfo.castingLevel = tonumber(level)
						end

						result[#result+1] = spellInfo
					end
				end
			end
		end

		local grantedSpells = feature.grantedSpells
		for _,grant in ipairs(grantedSpells) do
			local spellid = grant.spellid
			local spellInfo = spellsTable[spellid]
			if spellInfo ~= nil then
				spellInfo = DeepCopy(spellInfo)
				spellInfo._tmp_temporaryClone = true
				spellInfo.spellcastingFeature = feature

				result[#result+1] = spellInfo
			end
		end
	end

	return result

end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMCreature.lua:468
function creature:IsRetainer()
    return false
end
--]==]

function creature:IsActivatedAbilityInnate(ability)
	for i,a in ipairs(self.innateActivatedAbilities) do
		if a == ability or a.guid == ability.guid then
			return a
		end
	end

	return false
end

function creature:RemoveInnateActivatedAbility(ability)
	local abilities = {}
	for i,a in ipairs(self.innateActivatedAbilities) do
		if a ~= ability and a.guid ~= ability.guid then
			abilities[#abilities+1] = a
		end
	end

	self.innateActivatedAbilities = abilities
end


function creature:IsActivatedAbilityLegendary(ability)
	for i,a in ipairs(self.innateLegendaryActions) do
		if a == ability then
			return true
		end
	end

	return false
end

--options:
--  excludeGlobal: no global modifiers.
--  bindCaster: make sure the abilities all have _tmp_boundCaster set so they can resolve who their caster is.
--  allLoadouts: get abilities from all loadouts, not just the equipped loadout.
--
--An important property is that innate abilities are not clones unless bindCaster is true. This allows the character sheet
--and other parts of the app to modify the innate abilities to update the creature.
--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMCreature.lua:2530
function creature:GetActivatedAbilities(options)
	options = options or {}
	local result = {}

	local boundCaster = self
	if not options.bindCaster then
		boundCaster = nil
	end

	for i,a in ipairs(self.innateActivatedAbilities) do
		local ability = a
		if options.bindCaster then
			ability = DeepCopy(a)
			ability._tmp_boundCaster = self
		end
        if ability.categorization == nil then
        end
		result[#result+1] = ability
	end

	if options.legendary or options.legendary == nil then
		for i,a in ipairs(self.innateLegendaryActions) do

			local ability = a
			if options.bindCaster then
				ability = DeepCopy(a)
				ability._tmp_boundCaster = self
			end
			result[#result+1] = ability
		end
	end

	local modifiers = self:GetActiveModifiers()

	local attacks = self:GetAttackActions(options)
	for k,attack in pairs(attacks) do

		local ability = ActivatedAbility.Create{
			weaponid = attack:try_get("weaponid"),
			_tmp_boundCaster = boundCaster,
			name = attack.name,
			iconid = attack.iconid,
			_tmp_temporaryClone = true, --this is local only and can be freely modified.
			attackOverride = attack,
			description = attack:try_get("details", ""),
			targetType = 'target',
			range = attack:RangeNormal(),
			rangeDisadvantage = attack:RangeDisadvantage(),
			actionResourceId = attack:try_get("actionType"),
			behaviors = {
				ActivatedAbilityAttackBehavior.new{
					roll = "",
					attackTriggeredAbility = attack:try_get('attackTriggeredAbility'),
				}
			},
		}


		--if the weapon has ability modifiers, then apply them here.
		if attack:has_key("weapon") then
			attack.weapon:WeaponModifyAbility(self, ability)
		end

		result[#result+1] = ability
	end

	for i,mod in ipairs(modifiers) do
		if (not mod._global) or (not options.excludeGlobal) then
			mod.mod:FillActivatedAbilities(mod, self, result)
		end
	end


	local spellsTable = GetTableCached("Spells")
	local innateSpellcasting = self:GetInnateSpellcasting()
	for _,entry in ipairs(innateSpellcasting) do
		local spell = spellsTable[entry.spellid]
		if spell ~= nil then
			local spellClone = DeepCopy(spell)
			spellClone.usesSpellSlots = false
			spellClone.attributeOverride = entry.attrid
			spellClone._tmp_boundCaster = boundCaster
			spellClone.spellcastingFeature = SpellcastingFeature.new{
				attr = entry.attrid,
			}

			if entry.useResources then
				spellClone.usesSpellSlots = true
			elseif entry.usageLimitOptions ~= nil then
				spellClone.usageLimitOptions = entry.usageLimitOptions
			end

			result[#result+1] = spellClone
		end

	end

	local spells = self:ListPreparedSpells()

	for i,spell in ipairs(spells) do
		local s = DeepCopy(spell)
		s._tmp_boundCaster = boundCaster
		result[#result+1] = s
	end

	if self:has_key("ongoingEffects") then
		for i,cond in ipairs(self.ongoingEffects) do
			if cond:try_get('_tmp_endAbility') ~= nil and not cond:Expired() then
				result[#result+1] = cond._tmp_endAbility
			end
		end
	end

	for i,aura in ipairs(self:try_get("auras", {})) do
		aura:FillActivatedAbilities(self, result)
	end

	--lookup any objects existing with affinity to our character (e.g. auras we control) and see if they provide us with abilities.
	local charid = dmhub.LookupTokenId(self)
	if charid ~= nil then
		local objects = game.GetObjectsWithAffinityToCharacter(charid)
		for _,obj in ipairs(objects) do
			for _,entry in ipairs(obj.attachedRulesObjects) do
				entry:FillActivatedAbilities(self, result)
			end
		end
	end

	local gearTable = GetTableCached('tbl_Gear')
	for k,info in pairs(self:try_get('inventory', {})) do
		local itemInfo = gearTable[k]
		if itemInfo ~= nil and itemInfo:has_key("consumable") then
			local ability = DeepCopy(itemInfo.consumable)
			ability._tmp_boundCaster = self
			result[#result+1] = ability
		end
	end

	local removes = nil

	--let our modifiers modify the abilities we are returning.
	for i=1,#result do
		local ability = result[i]
		for i,mod in ipairs(modifiers) do
			ability = mod.mod:ModifyAbility(mod, self, ability)
			if ability == nil then
				break
			end
		end

		if ability == nil then
			removes = removes or {}
			removes[#removes+1] = i
		else
			result[i] = ability
		end
	end

	if removes ~= nil then
		for i=#removes,1,-1 do
			table.remove(result, removes[i])
		end
	end

	if self:SpellsPrevented() then
		--filter out any spells
		local filtered = {}
		for _,ability in ipairs(result) do
			if not ability.isSpell then
				filtered[#filtered+1] = ability
			end
		end

		result = filtered
	end

	return result
end
--]==]

-----------------------------
-- Custom innate spellcasting
-----------------------------

--returns list of { spellid: string, attrid: string, usageLimitOptions: (optional) {resourceRefreshType: string, charges: number, resourceid: string } }
function creature:GetInnateSpellcasting()
	return self:try_get("innateSpellcasting", {})
end

function creature:SetInnateSpellcasting(index, val)
	local innateSpellcasting = self:get_or_add("innateSpellcasting", {})
	if val == nil then
		table.remove(innateSpellcasting, index)
	else
		innateSpellcasting[index] = val
	end
end

-------------------
-- Inventory stuff.
-------------------

creature.selectedLoadout = 0
creature.numLoadouts = 4


Commands.RegisterMacro{
    name = "loadout",
    summary = "set equipment loadout",
    doc = "Usage: /loadout <number>\nSets the equipment loadout for selected tokens to the given slot number.",
    completions = function(args, argIndex)
        if argIndex ~= 1 then return {} end
        return {{text = "0", summary = "loadout 0"}, {text = "1", summary = "loadout 1"}, {text = "2", summary = "loadout 2"}, {text = "3", summary = "loadout 3"}}
    end,
    command = function(str)
        local loadout = toint(str, 0)
        local tokens = dmhub.selectedTokens
        for _,tok in ipairs(tokens) do
            tok:ModifyProperties{
                description = "Change Loadout",
                execute = function()
                    tok.properties.selectedLoadout = loadout
                end,
            }

            --instantly refresh the token.
            game.Refresh{
                tokens = {tok.charid},
            }
        end
    end,
}

--Toggles the light-source loadout on a single token. Callers are responsible for
--the game.Refresh -- the /light macro batches one refresh across the whole
--selection, while single-token callers (the character panel's light button)
--refresh just their own token.
--
--Shared rather than inlined in the macro because the macro reads the global
--selection: UI that acts on a specific token must not go through it, or it
--toggles whatever happens to be selected instead (or nothing at all, when a DM
--with no primary token has nothing selected).
function creature.ToggleLightSourceOnToken(tok)
    if tok == nil or not tok.valid then
        return
    end

    tok:ModifyProperties{
        description = "Change Loadout to Light",
        execute = function()
            if tok.properties.selectedLoadout == 1 then
                tok.properties.selectedLoadout = 0
                audio.DispatchSoundEvent("Ability.Torch_Off", { tokenid = tok.charid })
            else
                if not tok.properties:try_get("initLight") then
                    --set to our preferred light if we've never made a different explicit choice.
                    local equipment = tok.properties:Equipment()
                    equipment.mainhand1 = tok.properties:GetDefaultLightSource()
                end

                tok.properties.selectedLoadout = 1
                audio.DispatchSoundEvent("Ability.Torch_On", { tokenid = tok.charid })
            end
        end,
    }
end

Commands.RegisterMacro{
    name = "light",
    summary = "toggle light source",
    doc = "Usage: /light\nToggles the light source loadout on selected tokens.",
    command = function(str)
        local tokenids = {}
        for _,tok in ipairs(dmhub.selectedOrPrimaryTokens) do
            tokenids[#tokenids+1] = tok.charid
            creature.ToggleLightSourceOnToken(tok)
        end

        --instantly refresh the token.
        game.Refresh{
            tokens = tokenids
        }
    end,
}

function creature:GetEquippedLightSource()
    if self:try_get("initLight") then
        local equipment = self:Equipment()
        return equipment.mainhand1
    else
        return self:GetDefaultLightSource()
    end
end

creature.EquipmentSlots = {
	armor = { type = 'armor', icon = 'armor', tooltip = "Armor" },
	light = { type = 'light', icon = 'light', light = true, categories = {[EquipmentCategory.LightSourceId] = true} },
	mainhand = { type = 'mainhand', weapon = true, icon = 'hands', otherhand = 'offhand' },
	offhand = { type = 'offhand', shield = true, weapon = true, icon = 'hands',  },

	mainhand1 = { type = 'loadout', loadout = 1, main = true, icon = 'light', otherhand = 'offhand1', tooltip = "Light", categories = {[EquipmentCategory.LightSourceId] = true} },
	offhand1 = { type = 'loadout', loadout = 1, icon = 'hands', offhand = true, otherhand = 'mainhand1', tooltip = "Loadout 1, off hand" },
	mainhand2 = { type = 'loadout', loadout = 2, main = true, icon = 'hands', otherhand = 'offhand2', tooltip = "Loadout 2, main hand" },
	offhand2 = { type = 'loadout', loadout = 2, icon = 'hands', offhand = true, otherhand = 'mainhand2', tooltip = "Loadout 2, off hand" },
	mainhand3 = { type = 'loadout', loadout = 3, main = true, icon = 'hands', otherhand = 'offhand3', tooltip = "Loadout 3, main hand" },
	offhand3 = { type = 'loadout', loadout = 3, icon = 'hands', offhand = true, otherhand = 'mainhand3', tooltip = "Loadout 3, off hand" },

	belt1 = { type = 'belt', accessory = true, icon = 'belt' },
	belt2 = { type = 'belt', accessory = true, icon = 'belt' },
	belt3 = { type = 'belt', accessory = true, icon = 'belt' },
	belt4 = { type = 'belt', accessory = true, icon = 'belt' },

	attune1 = { type = 'attunement', weapon = false, attune = true, icon = 'attunement', tooltip = "Attunement slot for magical items" },
	attune2 = { type = 'attunement', weapon = false, attune = true, icon = 'attunement', tooltip = "Attunement slot for magical items" },
	attune3 = { type = 'attunement', weapon = false, attune = true, icon = 'attunement', tooltip = "Attunement slot for magical items" },
	attune4 = { type = 'attunement', weapon = false, attune = true, icon = 'attunement', tooltip = "Attunement slot for magical items" },
}

for i=1,5 do
    local key = string.format("leveled%d", i)
    creature.EquipmentSlots[key] = { type = 'leveled', leveled = true, tooltip = "Slot for leveled treasures" }
end

for i=1,10 do
    local key = string.format("trinket%d", i)
    creature.EquipmentSlots[key] = { type = 'trinket', trinket = true, tooltip = "Trinket slot" }
end

for slotid,slot in pairs(creature.EquipmentSlots) do
	slot.slotid = slotid
end

function creature.GetMainHandLoadoutSlots()
	local result = {}
	for k,v in pairs(creature.EquipmentSlots) do
		if v.loadout ~= nil and v.main then
			result[#result+1] = v
		end
	end

	table.sort(result, function(a,b) return a.loadout < b.loadout end)
	return result
end

function creature:GetWieldObjects()
	local result = self:GetLoadoutInfo(self.selectedLoadout)
	return result
end

function creature:GetLoadoutInfo(nslot)
	local equip = self:Equipment()
	local belt = {}
	local gearTable = GetTableCached('tbl_Gear')
	for key,slot in pairs(creature.EquipmentSlots) do
		if slot.accessory and equip[key] then
			local gearEntry = gearTable[equip[key]]
			if gearEntry ~= nil and gearEntry:has_key("itemObjectId") and gearEntry:DisplayOnToken() then
				belt[#belt+1] = equip[key]
			end
		end
	end

	local mainhand = equip[string.format("mainhand%d", nslot)]
	local offhand = equip[string.format("offhand%d", nslot)]

	if mainhand ~= nil then
		local gearEntry = gearTable[mainhand]
		if gearEntry == nil or (not gearEntry:DisplayOnToken()) then
			mainhand = nil
		end
	end

	if offhand ~= nil then
		local gearEntry = gearTable[offhand]
		if gearEntry == nil or (not gearEntry:DisplayOnToken()) then
			offhand = nil
		end
	end

	local result = {
		mainhand = mainhand,
		offhand = offhand,
		belt = belt,
	}

	return result
end

function creature:EquipmentInUse()

	local result = {}
	local equip = self:Equipment()
	for k,v in pairs(creature.EquipmentSlots) do
		local item = equip[k]
		if item ~= nil then
			if v.loadout == nil or v.loadout == self.selectedLoadout then
				result[#result+1] = item
			end
		end
	end

	return result
end

--mapping of equipment slots -> itemid
function creature:Equipment()
	return self:get_or_add('equipment', {})
end

--meta information about equipment.
function creature:EquipmentMeta()
	return self:get_or_add('equipmentMeta', {})
end

function creature:ClearEquipmentMetaSlot(slotid)
	local meta = self:get_or_add('equipmentMeta', {})
	meta[slotid] = nil
end

function creature:EquipmentMetaSlot(slotid)
	local meta = self:get_or_add('equipmentMeta', {})
	local result = meta[slotid]
	if result == nil then
		result = {}
		meta[slotid] = result
	end

	return result
end

--unequip an item returning its id.
function creature:Unequip(slotid)

	local metaSlot = self:EquipmentMetaSlot(slotid)
	if metaSlot.twohanded then
		--if we're two handed, then unequip the other hand, be careful not to recurse infinitely.
		metaSlot.twohanded = nil

		local slotInfo = creature.EquipmentSlots[slotid]
		if slotInfo ~= nil and slotInfo.otherhand ~= nil then
			self:EquipmentMetaSlot(slotInfo.otherhand).twohanded = nil

			local itemid = self:Unequip(slotInfo.otherhand)
			if itemid ~= nil then
				return itemid
			end
		end
	end


	local itemid = self:GetEquipmentOrShadowInSlot(slotid)
	if itemid == nil then
		return nil
	end

	if self:HaveNonSharedEquipmentInSlot(slotid, itemid) then
		self:GiveItem(itemid, 1)
	end
	self:SetEquipmentInSlot(slotid, nil)
	self:ClearEquipmentMetaSlot(slotid)
	return itemid
end

function creature:NumberOfWeaponsWielded()
	local item1 = self:GetEquipmentItemInSlot(string.format("mainhand%d", self.selectedLoadout))
	local item2 = self:GetEquipmentItemInSlot(string.format("offhand%d", self.selectedLoadout))

	local result = 0

	if item1 ~= nil and item1.type == "Weapon" then
		result = result+1
	end

	if item2 ~= nil and item2.type == "Weapon" then
		result = result+1
	end

	return result
end

function creature:WieldingTwoHanded()
	local metaSlot = self:EquipmentMetaSlot(string.format("offhand%d", self.selectedLoadout))
	if metaSlot.twohanded then
		return true
	end

	return false
end

--- @return shield|nil
function creature.GetShield(self)
	local shield = self:GetEquipmentItemInSlot(string.format("offhand%d", self.selectedLoadout))
	if shield ~= nil and shield.type == "Shield" then
		--items of type "Shield" are shield game type instances.
		return shield --[[@as shield]]
	end

	return nil
end

function creature.GetArmorCategory(self)
	local armor = self:GetArmor()
	if armor == nil then
		return nil
	end

	local cat = armor:try_get("equipmentCategory")
	if cat ~= nil then
		local catTable = GetTableCached('equipmentCategories') or {}
		local catInfo = catTable[cat]
		if catInfo ~= nil then
			return catInfo.name
		end
	end
	return nil
end

function creature.GetArmor(self)
	local armor = self:GetEquipmentItemInSlot('armor')
	if armor ~= nil then
		return armor
	end

	return nil
end

function creature.SetEquipmentShadowInSlot(self, slotName, item)
	local itemid = nil
	if item ~= nil then
		itemid = item.id
	end

	local metaSlot = self:EquipmentMetaSlot(slotName)
	metaSlot.shadow = item

end

function creature.SetEquipmentInSlot(self, slotName, item)
	local itemid = nil
	if item ~= nil then
		itemid = item.id
	end

	self:Equipment()[slotName] = itemid
	self:EquipmentMetaSlot(slotName).share = nil
end

function creature.GetEquipmentOrShadowInSlot(self, slotName)
	local result = self:Equipment()[slotName]
	if result == nil then
		local metaSlot = self:EquipmentMetaSlot(slotName)
		return metaSlot.shadow
	end

	return result
end

function creature.GetEquipmentShadowOrTwoHandInSlot(self, slotName)
	local result = self:Equipment()[slotName]
	if result == nil then
		local metaSlot = self:EquipmentMetaSlot(slotName)
		if metaSlot.twohanded then
			local slotInfo = creature.EquipmentSlots[slotName]
			result = self:Equipment()[slotInfo.otherhand]
			if result ~= nil then
				return result
			end
		end

		return metaSlot.shadow
	end

	return result
end

function creature.HaveNonSharedEquipmentInSlot(self, slotName, itemid)
	if self:Equipment()[slotName] ~= itemid then
		return false
	end

	if self:IsEquipmentShared(slotName) then
		return false
	end

	return true
end

function creature.IsEquipmentShared(self, slotName)
	if self:GetEquipmentItemInSlot(slotName) == nil then
		return false
	end

	local meta = self:EquipmentMeta()
	if meta == nil or meta[slotName] == nil or meta[slotName].share == nil then
		return false
	end

	local count = 0
	local share = meta[slotName].share
	for k,v in pairs(meta) do
		if v.share == share then
			count = count + 1
		end
	end

	return count > 1
end

function creature.GetEquipmentInSlot(self, slotName)
	return self:Equipment()[slotName]
end

function creature.GetEquipmentItemInSlot(self, slotName)
	local itemid = self:Equipment()[slotName]
	if itemid == nil then
		return nil
	end
	local gearTable = GetTableCached('tbl_Gear')
	return gearTable[itemid]
end

function creature.SetItemQuantity(self, itemid, quantity, slotIndex)
	if not self:has_key('inventory') then
		self.inventory = {}
	end

	if quantity == nil or quantity <= 0 then
		self.inventory[itemid] = nil

	else
		if self.inventory[itemid] == nil then
			local entry = { quantity = quantity }
			if slotIndex ~= nil then
				entry.slots = {
					{
						slot = slotIndex,
					}
				}
			end

			self.inventory[itemid] = entry
		else
			local entry = self.inventory[itemid]
			local delta = quantity - entry.quantity
			entry.quantity = quantity

			if slotIndex ~= nil then
				for _,slot in ipairs(self.inventory[itemid].slots or {}) do
					if slot.slot == slotIndex and slot.quantity ~= nil then
						slot.quantity = slot.quantity + delta
					end
				end
			end
		end
	end

	self:EnsureInventorySlots(itemid)
end

function creature:GetItemQuantityIncludingEquipment(itemid)
	local result = 0
	local entry = self:try_get("inventory", {})[itemid]
	if entry ~= nil then
		result = entry.quantity
	end


	local meta = self:EquipmentMeta() or {}

	local sharesCounted = {}
	for k,equipid in pairs(self:Equipment()) do
		if itemid == equipid then

			local slotInfo = creature.EquipmentSlots[k]
			local metaSlot = meta[k]

			if metaSlot == nil or metaSlot.share == nil or sharesCounted[metaSlot.share] == nil then
				result = result+1
				if metaSlot ~= nil and metaSlot.share ~= nil then
					sharesCounted[metaSlot.share] = true
				end
			end
		end
	end
	
	return result
end

--returns a { itemid -> quantity } table of unique items held in equipment slots.
function creature:GetEquipmentInAllSlots()
	local result = {}
	local sharesCounted = {}
	local meta = self:EquipmentMeta() or {}
	for k,equipid in pairs(self:Equipment()) do
		local hand = nil
		local slotInfo = creature.EquipmentSlots[k]
		if slotInfo.loadout ~= nil then
			hand = cond(slotInfo.main, true, false)
		end

		local metaSlot = meta[k]
		if metaSlot == nil or metaSlot.share == nil or sharesCounted[metaSlot.share] == nil then
			result[equipid] = (result[equipid] or 0) + 1

			if metaSlot ~= nil and metaSlot.share ~= nil then
				sharesCounted[metaSlot.share] = true
			end
		end
	end

	return result
end

--is this creature considered to be 'using' the given equipment slot.
--Generally true if the slot is filled. For light, will only be
--if the light is turned on.
function creature:IsUsingEquipmentSlot(slotid)
	local equip = self:GetEquipmentItemInSlot(slotid)
	if equip == nil then
		return false
	end

	return true
end



--is this creature currently using a light it has equipped?
function creature:IsUsingLight()
	return false
end

function creature:SetUsingLight(val)
	self.lighton = val
end

--get the light the creature is currently emitting.
function creature:GetLight()
	return nil
end

function creature:GetHeight()
	return 6
end

function creature:GetVisionRange(range)
	range = self:CalculateAttribute("visionrange", range)

	return range
end

--get the creature's darkvision radius.
function creature:GetDarkvision()
	local darkvision = self:try_get("darkvision", 0)
	darkvision = self:CalculateAttribute("darkvision", darkvision)
	
	if darkvision <= 0 then
		return nil
	end

	return darkvision
end

--get the creature's custom senses aside from regular vision.
--this is called by DMHub.
-- returns a {{name = string, radius = number, light = bool, dark = bool, penetrateWalls = bool}}
function creature:GetCustomVisionSenses()
	local result = {}
	local darkvision = self:GetDarkvision()
	local pierceWalls = self:GetPierceWalls() > 0

	if darkvision ~= nil then
		result[#result+1] = {
			name = "Darkvision",
			radius = darkvision,
			light = false,
			dark = true,
			penetrateWalls = pierceWalls,
			fieldOfView = true,
		}
	end

	local t = GetTableCached(VisionType.tableName)
	for k,v in pairs(t) do
		if not v.hidden and v.type ~= "none" then
			local radius = self:CalculateCustomVision(v)
			if radius ~= nil and radius > 0 then
				result[#result+1] = {
					name = v.name,
					radius = radius,
					light = true,
					dark = (v.type == "dark"),
					penetrateWalls = v.penetrateWalls or pierceWalls,
					fieldOfView = v.fieldOfView,
				}
			end
		end
	end


	return result
end

creature._tmp_grabbedby = false
creature._tmp_movementcarrier = false

local g_grabbedid = "70504ebe-3899-41d3-9f60-74b52ce35e39"
local g_proneid = "da6867b1-01e3-4570-8d1b-1b94ea1ea343"

--- Whether this creature may cling upside down to a ceiling: natural climbers (the Climb
--- movement keyword, climb speed >= walk speed) that can climb right now and aren't prone.
--- Prone is read from inflictedConditions directly rather than _tmp_prone, which only
--- updates on the next token refresh.
--- @return boolean
function creature:CanClingToCeiling()
    if not self:CanClimb() or not self:IsClimber() then
        return false
    end

    local inflicted = self:try_get("inflictedConditions")
    return inflicted == nil or inflicted[g_proneid] == nil
end

--- True while the creature is clinging upside down to the ceiling. The engine reads this
--- every token refresh: it keeps the creature at ceiling height, restricts its movement to
--- tiles with ceiling overhead, and draws the token upside down.
--- @return boolean
function creature:IsClingingToCeiling()
    return self:try_get("ceilingCling") == true and self.currentMoveType == "climb" and self:CanClingToCeiling()
end

--- Set (true) or clear (false) the ceiling cling and upload it. Called by the engine.
--- @param cling boolean
function creature:SetAndUploadCeilingCling(cling)
    local tok = dmhub.LookupToken(self)
    if tok ~= nil then
        tok:ModifyProperties{
            description = cond(cling, "Cling to Ceiling", "Let Go of Ceiling"),
            undoable = false,
            combine = true,
            execute = function()
                --nil rather than false so a creature that never clung carries no field.
                if cling then
                    tok.properties.ceilingCling = true
                else
                    tok.properties.ceilingCling = nil
                end
            end,
        }
    end
end

---------------------------------------------------------------------------------------
--Per-creature modifier cache (CreatureCache). See CREATURE_CACHE_REFERENCE.md.
--
--A creature's modifier lists (_tmp_modifiers_excluding_auras, _tmp_modifiers) and its
--attribute caches (_tmp_attr, _tmp_calculatedAttributes) used to be valid for one
--dmhub.ngameupdate only, so ANY game update -- another creature moving, a session ping --
--rebuilt every creature on the map. Now each creature keeps them across updates while
--its validity key holds. The key records, when the lists were built:
--  global   -- everything outside character records: initiative, documents, map objects,
--              compendium tables, markup zones, tile rules, the current map.
--  rev      -- this creature's own record revision (dmhub.CharacterRecordRevision).
--  tokenSig -- token state read per update: squeezed, concealment, the auras touching it
--              (with their casters), and the creatures it summoned.
--  deps     -- every other creature read while building or computing an attribute: the
--              engine records token reads (dmhub.BeginDependencyScope) and the accessors
--              below record reads of another creature's modifiers or attributes. A dep is
--              stale if its record changed or it was rebuilt since (its _tmp_ccSerial).
--  wildcard -- a token query ran (all tokens, tokens at a loc, ...): the result can change
--              when ANY character changes, so any character change rebuilds this creature.
--Explicit Invalidate() still forces a rebuild. dev:creaturecacheverify checks every reuse
--against a fresh rebuild and logs CREATURECACHE:: mismatches.
---------------------------------------------------------------------------------------

---@class CreatureCacheKey
---@field charid string
---@field rev integer
---@field global string
---@field charseq integer
---@field wildcard boolean
---@field attrWildcard boolean|nil the token query ran while computing an attribute
---@field tokenSig string
---@field invis boolean
---@field deps table<string, {rev: integer, serial: integer, attr: boolean|nil}> attr: read while computing an attribute
---@field hasFull boolean true once the full list (with auras) was built under this key

---@class CreatureCacheFrame
---@field creature creature|false false for a suspended (recording-off) frame
---@field luaDeps table<table, boolean>
---@field attr boolean|nil an attribute computation's scope (g_cc.BeginScope)

local g_cc = {
    enabled = true,
    verify = false,
    --bumped on every rebuild; each creature's _tmp_ccSerial is the value of its last one.
    serial = 0,
    --bumped by refreshTables-style events that no sequence number covers.
    epoch = 0,
    --NonCharacterSeq: the last dmhub.nonCharacterUpdateSeq sampled, and the value keyed on.
    ---@type integer|nil
    ncSeen = nil,
    ncEffective = 0,
    ---@type CreatureCacheFrame[]
    stack = {},
    --charid -> set of creatures whose key depends on that charid (weak keys).
    ---@type table<string, table<table, boolean>>
    dependents = {},
    validating = {},
    --creatures whose list is being built right now (nesting count).
    building = {},
    globalKeyUpdate = -1,
    globalKey = "",
    summonsUpdate = -1,
    ---@type table<string, CharacterToken[]>
    summons = {},
    ---@type {name: string, fn: fun(token: CharacterToken): string}[]
    signatures = {},
    stats = { hits = 0, partial = 0, rebuilds = 0, kept = 0, uncacheable = 0, reasons = {}, verifyRuns = 0, verifyMismatches = 0 },
}
CreatureCache = g_cc

local g_noSummons = {}

local function CountReason(reason)
    g_cc.stats.reasons[reason] = (g_cc.stats.reasons[reason] or 0) + 1
end

--Runs fn with recording switched off: reads made by cache bookkeeping belong to nobody.
local function Suspended(fn, ...)
    g_cc.stack[#g_cc.stack+1] = { creature = false, luaDeps = {} }
    dmhub.BeginDependencyScope()
    local ok, a, b = pcall(fn, ...)
    dmhub.EndDependencyScope()
    g_cc.stack[#g_cc.stack] = nil
    if not ok then
        error(a, 0)
    end
    return a, b
end

local function CharidOf(c)
    local id = rawget(c, "_tmp_ccCharid")
    if id == nil then
        id = dmhub.LookupTokenId(c) or false
        rawset(c, "_tmp_ccCharid", id)
    end
    return id or nil
end

--The creature table for a charid, on this map or elsewhere in the game.
local function CreatureOf(charid)
    local tok = dmhub.GetTokenById(charid) or dmhub.GetCharacterById(charid)
    if tok == nil then
        return nil
    end
    return tok.properties
end

local function SerialOf(c)
    if c == nil then
        return -1
    end
    return rawget(c, "_tmp_ccSerial") or 0
end

--The serial of c's last modifier rebuild: unchanged while its modifiers and attributes are.
g_cc.SerialOf = SerialOf

--Shared-document writes that no creature's modifiers or attributes read: docid prefix ->
--set of first fields under the document (nil = any). See g_cc.RegisterRulesNeutralDocument.
---@type {prefix: string, fields: table<string, boolean>|nil}[]
local g_neutralDocs = {}

--Declares writes to some fields of a shared document rules-neutral: a heartbeat or a
--status line that only UI and scripts read. Without this, every write rebuilds every
--creature's modifiers on the next update. docidPrefix matches the document id from its
--start ("mapscripts-" covers every map's document); each entry of fields names a top-level
--field of the document, and nil means any field (a write replacing the whole document never
--counts as neutral). Only register what NO modifier build, attribute or token hud reads:
--verify mode cannot see a change it was told to ignore.
---@param docidPrefix string
---@param fields string[]|nil
function g_cc.RegisterRulesNeutralDocument(docidPrefix, fields)
    local set = nil
    if fields ~= nil then
        set = {}
        for _,f in ipairs(fields) do
            set[f] = true
        end
    end
    for _,entry in ipairs(g_neutralDocs) do
        if entry.prefix == docidPrefix then
            entry.fields = set
            return
        end
    end
    g_neutralDocs[#g_neutralDocs+1] = { prefix = docidPrefix, fields = set }
end

--Game data paths that no creature's modifiers or attributes read, as prefixes ending in "/".
---@type string[]
local g_neutralPaths = {}

--Declares every write under a game data path rules-neutral, like RegisterRulesNeutralDocument
--for data outside shared documents. prefix ends in "/" and names a folder, so a write replacing
--the folder itself still counts as a change. Same rule: only what nothing a creature's modifiers,
--attributes or token hud read.
---@param prefix string
function g_cc.RegisterRulesNeutralPath(prefix)
    for _,p in ipairs(g_neutralPaths) do
        if p == prefix then
            return
        end
    end
    g_neutralPaths[#g_neutralPaths+1] = prefix
end

--Audio assets: sound files the table plays, never read by rules. They arrive in bursts while a
--game loads, each one rebuilding every creature.
g_cc.RegisterRulesNeutralPath("/assets/audio/")

--path is a game update path, e.g. /modDocuments/{modguid}/documents/{docid}/{field}/...
local function IsNeutralPath(path)
    for _,prefix in ipairs(g_neutralPaths) do
        if #path > #prefix and string.sub(path, 1, #prefix) == prefix then
            return true
        end
    end
    local docid, field = string.match(path, "^/modDocuments/[^/]+/documents/([^/]+)/([^/]+)")
    if docid == nil then
        return false
    end
    for _,entry in ipairs(g_neutralDocs) do
        if (entry.fields == nil or entry.fields[field]) and string.sub(docid, 1, #entry.prefix) == entry.prefix then
            return true
        end
    end
    return false
end

--dmhub.nonCharacterUpdateSeq, minus the updates that only wrote rules-neutral document
--fields. The engine lists the paths behind its last 16 advances; when every advance since
--the last sample is listed and neutral, the value we key on does not move.
local function NonCharacterSeq()
    local seq = dmhub.nonCharacterUpdateSeq
    if seq == g_cc.ncSeen then
        return g_cc.ncEffective
    end

    local neutral = false
    if #g_neutralDocs > 0 and g_cc.ncSeen ~= nil and seq > g_cc.ncSeen then
        local paths = dmhub.recentNonCharacterPaths or {}
        --the list holds every advance after ncSeen if it is not full yet, or if it still
        --reaches back to an update at or before ncSeen.
        local covered = #paths < 16
        local seenAny = false
        neutral = true
        for _,entry in ipairs(paths) do
            local n, path = string.match(entry, "^(%d+):(.*)$")
            n = tonumber(n)
            if n == nil then
                neutral = false
                break
            elseif n <= g_cc.ncSeen then
                covered = true
            elseif IsNeutralPath(path) then
                seenAny = true
            else
                neutral = false
                break
            end
        end
        neutral = neutral and covered and seenAny
    end

    if not neutral then
        g_cc.ncEffective = g_cc.ncEffective + 1
    end
    g_cc.ncSeen = seq
    return g_cc.ncEffective
end

--Everything outside character records, sampled once per game update like every other
--ngameupdate cache: a change that moves none of these and no update is as invisible as before.
function g_cc.GlobalKey()
    local u = dmhub.ngameupdate
    if g_cc.globalKeyUpdate ~= u then
        g_cc.globalKeyUpdate = u
        g_cc.globalKey = string.format("%d|%d|%d|%d|%s|%s|%d", NonCharacterSeq(), dmhub.tablesUpdateId,
            dmhub.markupZonesSeq, dmhub.terrainRulesSeq, tostring(game.currentMapId), tostring(game.currentFloorId), g_cc.epoch)
    end
    return g_cc.globalKey
end

--Tokens whose summonerid is charid, from one scan per game update. Replaces a scan over
--every token inside each creature's build, which would make every creature wildcard.
function g_cc.SummonsOf(charid)
    local u = dmhub.ngameupdate
    if g_cc.summonsUpdate ~= u then
        local index = {}
        Suspended(function()
            for _,tok in ipairs(dmhub.GetTokens()) do
                local summonerid = tok.valid and tok.summonerid or nil
                if summonerid ~= nil and tok.properties ~= nil then
                    local list = index[summonerid]
                    if list == nil then
                        list = {}
                        index[summonerid] = list
                    end
                    list[#list+1] = tok
                end
            end
        end)
        g_cc.summons = index
        g_cc.summonsUpdate = u
    end
    return g_cc.summons[charid] or g_noSummons
end

local function AuraKey(aura)
    local inst = aura.auraInstance
    if inst == nil then
        return "?", nil
    end
    local casterid = inst:try_get("casterid")
    --a child view (subaura) is rebuilt on demand and has no guid of its own: its identity
    --changes every time, which only costs a rebuild.
    local guid = rawget(inst, "guid") or tostring(inst)
    return string.format("%s:%s", tostring(casterid), tostring(guid)), casterid
end

--Token state the build reads every update that is not (only) in this creature's record.
--casters, if given, collects the charids of the casters of touching auras.
function g_cc.TokenSignature(token, casters)
    local auraParts = {}
    local auras = token:GetAurasTouching()
    if auras ~= nil then
        for _,aura in ipairs(auras) do
            local key, casterid = AuraKey(aura)
            auraParts[#auraParts+1] = key
            if casters ~= nil and casterid ~= nil then
                casters[casterid] = true
            end
        end
        table.sort(auraParts)
    end

    local summonParts = {}
    for _,summon in ipairs(g_cc.SummonsOf(token.charid)) do
        summonParts[#summonParts+1] = summon.charid
    end

    local extraParts = {}
    for _,entry in ipairs(g_cc.signatures) do
        local ok, sig = pcall(entry.fn, token)
        extraParts[#extraParts+1] = ok and tostring(sig) or "?"
    end

    return string.format("%s%s|%s|%s|%s", token.squeezed and "s" or "-", token.hasConcealment and "c" or "-",
        table.concat(auraParts, ","), table.concat(summonParts, ","), table.concat(extraParts, "|"))
end

--For a relationship found by scanning every token once per update (like g_cc.SummonsOf):
--fn(token) returns a string naming the creatures related to this token (say, the
--passengers it carries), and becomes part of every key, so a creature joining or
--leaving the relationship rebuilds the creatures it relates to. Build the index with
--g_cc.Untracked, or the scan makes whichever creature triggered it depend on every token.
---@param name string
---@param fn fun(token: CharacterToken): string
function g_cc.RegisterSignature(name, fn)
    for _,entry in ipairs(g_cc.signatures) do
        if entry.name == name then
            entry.fn = fn
            return
        end
    end
    g_cc.signatures[#g_cc.signatures+1] = { name = name, fn = fn }
end

--Runs fn(...) without recording what it reads into any creature's cache key.
function g_cc.Untracked(fn, ...)
    return Suspended(fn, ...)
end

--The build counts invisibility marked in the previous update toward "Concealed" (see
--GetActiveModifiersExcludingAuras), so whether that mark is current is an input.
function g_cc.InvisibleStamp(c)
    return (rawget(c, "_tmp_concealedInvisibleUpdate") or -10) >= dmhub.ngameupdate - 1
end

--Another creature's computation is reading c's modifiers or attributes: it depends on c.
function g_cc.NoteRead(c)
    local top = g_cc.stack[#g_cc.stack]
    if top ~= nil and top.creature ~= c then
        top.luaDeps[c] = true
    end
end

--Opens a recording scope for a computation of c. Returns nil when c's scope is already the
--innermost one: its reads then go to that scope. An attribute scope (attr) always opens, so
--what attribute formulas read is told apart from what the list build read (see KeepSerial).
---@param attr boolean|nil
---@return CreatureCacheFrame|nil
function g_cc.BeginScope(c, attr)
    local top = g_cc.stack[#g_cc.stack]
    if top ~= nil and top.creature == c and not attr then
        return nil
    end
    ---@type CreatureCacheFrame
    local frame = { creature = c, luaDeps = {}, attr = attr or nil }
    g_cc.stack[#g_cc.stack+1] = frame
    dmhub.BeginDependencyScope()
    return frame
end

--attr: the read happened while computing an attribute (see g_cc.BeginScope).
local function AddDep(key, c, charid, attr)
    if charid == key.charid then
        return
    end
    local existing = key.deps[charid]
    if existing ~= nil then
        if attr then
            existing.attr = true
        end
        return
    end
    key.deps[charid] = { rev = dmhub.CharacterRecordRevision(charid), serial = SerialOf(CreatureOf(charid)), attr = attr or nil }
    local set = g_cc.dependents[charid]
    if set == nil then
        set = setmetatable({}, {__mode = "k"})
        g_cc.dependents[charid] = set
    end
    set[c] = true
end

--Closes frame and adds what it recorded to c's current key.
function g_cc.EndScope(c, frame)
    if frame == nil then
        return
    end
    if g_cc.stack[#g_cc.stack] == frame then
        g_cc.stack[#g_cc.stack] = nil
    end
    local rec = dmhub.EndDependencyScope()

    local key = rawget(c, "_tmp_ccKey")
    if key == nil then
        return
    end

    if rec == nil then
        --the engine discarded the scope: we do not know what was read.
        rawset(c, "_tmp_ccKey", nil)
        return
    end

    Suspended(function()
        if rec.wildcard then
            if g_cc.verify and not key.wildcard and rec.wildcardTrace ~= nil then
                local tok = dmhub.GetTokenById(key.charid)
                print(string.format("CREATURECACHE:: %s depends on every token (a token query ran):%s",
                    tok ~= nil and tostring(tok.name) or key.charid, rec.wildcardTrace))
            end
            key.wildcard = true
            if frame.attr then
                key.attrWildcard = true
            end
        end
        for charid,_ in pairs(rec.tokens) do
            AddDep(key, c, charid, frame.attr)
        end
        for other,_ in pairs(frame.luaDeps) do
            local charid = CharidOf(other)
            if charid ~= nil then
                AddDep(key, c, charid, frame.attr)
            else
                --read a creature that is not a token we can watch: give up caching.
                rawset(c, "_tmp_ccKey", nil)
                return
            end
        end
    end)
end

--State a build leaves on the creature outside its lists, which other creatures can read.
local function DerivedState(c)
    return string.format("%s|%s|%s|%s", tostring(rawget(c, "_tmp_concealed")), tostring(rawget(c, "_tmp_creaturesize")),
        tostring(rawget(c, "_tmp_disguised")), tostring(rawget(c, "_tmp_disguiseKey")))
end

--True if two modifier lists hold the same entries: each pair is one table, or two tables
--whose fields are the same values (modifiers compared by identity, never by content).
local function SameList(a, b)
    if a == nil or b == nil or #a ~= #b then
        return false
    end
    for i = 1, #a do
        local ea, eb = a[i], b[i]
        if not rawequal(ea, eb) then
            if type(ea) ~= "table" or type(eb) ~= "table" then
                return false
            end
            local n = 0
            for k,v in pairs(ea) do
                if not rawequal(v, rawget(eb, k)) then
                    return false
                end
                n = n + 1
            end
            for _ in pairs(eb) do
                n = n - 1
            end
            if n ~= 0 then
                return false
            end
        end
    end
    return true
end

--Whether a rebuild of c may keep its serial, so nothing that read c rebuilds. Only when the
--rebuild was caused by nothing but changes to creatures read in the list build (their record
--or their rebuild) or a list-build token query possibly seeing new tokens (Revalidate stashed
--_tmp_ccPrev this update), and it
--reproduced the same entries and derived state. Its record,
--token, global state and attribute inputs are then unchanged too, so everything readable of
--c is. This is what lets creatures that read each other settle. which: "excl" or "full".
local function KeepSerial(c, prev, which)
    if prev == nil or prev.update ~= dmhub.ngameupdate or rawget(c, "_tmp_ccKey") == nil then
        return false
    end
    if which == "excl" then
        return SameList(prev.excl, rawget(c, "_tmp_modifiers_excluding_auras"))
    end
    return prev.exclSame == true and SameList(prev.full, rawget(c, "_tmp_modifiers")) and prev.derived == DerivedState(c)
end

--c was rebuilt: give it a new serial, and make every creature that read it check again.
--A dependent already rebuilt in this game update keeps its lists until the next one (it
--stays registered, and its key still holds the old serial): creatures that read each other
--(Angulotl "count nearby enemies" and the heroes, ZQ6SMF8D) would otherwise unstamp each
--other on every rebuild and never settle, rebuilding every creature on every read. Before
--the cache every creature was built at most once per update, so this is no staler than that.
local function NotifyRebuilt(c)
    g_cc.serial = g_cc.serial + 1
    rawset(c, "_tmp_ccSerial", g_cc.serial)
    g_cc.stats.rebuilds = g_cc.stats.rebuilds + 1

    local u = dmhub.ngameupdate
    rawset(c, "_tmp_ccRebuiltUpdate", u)

    local charid = CharidOf(c)
    local set = nil
    if charid ~= nil then
        set = g_cc.dependents[charid]
        g_cc.dependents[charid] = nil
    end
    if set ~= nil then
        local kept = nil
        for d,_ in pairs(set) do
            if d ~= c then
                if rawget(d, "_tmp_ccRebuiltUpdate") == u then
                    kept = kept or setmetatable({}, { __mode = "k" })
                    kept[d] = true
                else
                    rawset(d, "_tmp_modifiersRefresh", nil)
                    rawset(d, "_tmp_modifiersRefreshExcludingAuras", nil)
                end
            end
        end
        if kept ~= nil and charid ~= nil then
            g_cc.dependents[charid] = kept
        end
    end
end

--c was rebuilt and came out the same (KeepSerial): its serial stands, so nothing that read it
--has to check again. It still counts as rebuilt this update for NotifyRebuilt.
local function NoteKept(c)
    g_cc.stats.rebuilds = g_cc.stats.rebuilds + 1
    g_cc.stats.kept = g_cc.stats.kept + 1
    rawset(c, "_tmp_ccRebuiltUpdate", dmhub.ngameupdate)
end

--Starts a rebuild of c's modifiers excluding auras: snapshots the inputs into a new key
--BEFORE anything is read, so a change during the build fails the next check.
---@return CreatureCacheFrame|nil
function g_cc.BeginBuild(c)
    local key = nil
    local charid = g_cc.enabled and CharidOf(c) or nil
    if charid ~= nil then
        key = Suspended(function()
            local rev = dmhub.CharacterRecordRevision(charid)
            local token = dmhub.GetTokenById(charid)
            if rev < 0 or token == nil or not token.valid then
                return nil
            end
            local casters = {}
            ---@type CreatureCacheKey
            local k = {
                charid = charid,
                rev = rev,
                global = g_cc.GlobalKey(),
                charseq = dmhub.characterUpdateSeq,
                wildcard = false,
                tokenSig = g_cc.TokenSignature(token, casters),
                invis = g_cc.InvisibleStamp(c),
                deps = {},
                hasFull = false,
            }
            return k, casters
        end)
    end

    if key == nil then
        g_cc.stats.uncacheable = g_cc.stats.uncacheable + 1
    end

    rawset(c, "_tmp_ccKey", key)
    rawset(c, "_tmp_modifiersRefresh", nil)
    rawset(c, "_tmp_attr", nil)
    rawset(c, "_tmp_calculatedAttributes", nil)
    g_cc.building[c] = (g_cc.building[c] or 0) + 1
    return g_cc.BeginScope(c)
end

local function EndBuilding(c)
    local n = (g_cc.building[c] or 1) - 1
    g_cc.building[c] = n > 0 and n or nil
end

--Ends a rebuild started by BeginBuild (ok = false if it errored).
function g_cc.EndBuild(c, frame, ok)
    EndBuilding(c)
    g_cc.EndScope(c, frame)
    local key = rawget(c, "_tmp_ccKey")
    if key ~= nil then
        if not ok then
            rawset(c, "_tmp_ccKey", nil)
        else
            --the auras touching us come from their casters' modifiers.
            Suspended(function()
                local token = dmhub.GetTokenById(key.charid)
                local casters = {}
                if token ~= nil then
                    g_cc.TokenSignature(token, casters)
                end
                for casterid,_ in pairs(casters) do
                    AddDep(key, c, casterid)
                end
            end)
        end
    end
    local prev = rawget(c, "_tmp_ccPrev")
    if ok and KeepSerial(c, prev, "excl") then
        ---@cast prev -nil
        prev.exclSame = true
        NoteKept(c)
    else
        rawset(c, "_tmp_ccPrev", nil)
        NotifyRebuilt(c)
    end
end

--Starts a build of the full list (the aura part) in GetActiveModifiers.
function g_cc.BeginFull(c)
    g_cc.building[c] = (g_cc.building[c] or 0) + 1
    return g_cc.BeginScope(c)
end

--Ends a build of the full list started by BeginFull.
function g_cc.EndFull(c, frame, ok)
    EndBuilding(c)
    g_cc.EndScope(c, frame)
    local key = rawget(c, "_tmp_ccKey")
    if key ~= nil then
        if ok then
            key.hasFull = true
        else
            rawset(c, "_tmp_ccKey", nil)
        end
    end
    local prev = rawget(c, "_tmp_ccPrev")
    rawset(c, "_tmp_ccPrev", nil)
    if ok and KeepSerial(c, prev, "full") then
        NoteKept(c)
    else
        NotifyRebuilt(c)
    end
end

--Runs an attribute computation of c inside a recording scope, so what it reads joins c's key.
function g_cc.Scoped(c, fn, ...)
    if rawget(c, "_tmp_ccKey") == nil then
        return fn(...)
    end
    local frame = g_cc.BeginScope(c, true)
    if frame == nil then
        return fn(...)
    end
    local ok, result = pcall(fn, ...)
    g_cc.EndScope(c, frame)
    if not ok then
        error(result, 0)
    end
    return result
end

---@return integer state, string|nil reason
local function RevalidateInner(c, key)
    if key.global ~= g_cc.GlobalKey() then
        return 0, "global"
    end
    --some character changed and we ran a token query. Like a moved list-build dependency,
    --the rebuild may come out the same, so the other causes are ruled out first.
    local wildcardMoved = key.wildcard and key.charseq ~= dmhub.characterUpdateSeq
    if wildcardMoved and key.attrWildcard then
        return 0, "wildcardattr"
    end
    if dmhub.CharacterRecordRevision(key.charid) ~= key.rev then
        return 0, "own"
    end
    local token = dmhub.GetTokenById(key.charid)
    if token == nil or not token.valid then
        return 0, "token"
    end
    if g_cc.TokenSignature(token) ~= key.tokenSig then
        return 0, "tokensig"
    end
    if g_cc.InvisibleStamp(c) ~= key.invis then
        return 0, "invisible"
    end
    --a dependency that changed but was read only in the list build is the case where the
    --rebuild may come out the same (see KeepSerial), so the scan goes on to rule out every
    --other cause. One read while computing an attribute always rebuilds in full.
    local depRevChanged, depSerialChanged = false, false
    for charid, dep in pairs(key.deps) do
        local revChanged = dmhub.CharacterRecordRevision(charid) ~= dep.rev
        if revChanged and dep.attr then
            return 0, "deprevattr"
        end
        local other = CreatureOf(charid)
        if other ~= nil and other ~= c and not g_cc.validating[other] then
            --bring the dependency up to date before comparing what we saw of it.
            other:GetActiveModifiers()
        end
        local serialChanged = SerialOf(other) ~= dep.serial
        if serialChanged and dep.attr then
            return 0, "depserialattr"
        end
        depRevChanged = depRevChanged or revChanged
        depSerialChanged = depSerialChanged or serialChanged
    end
    if depRevChanged then
        return 0, "deprev"
    end
    if depSerialChanged then
        return 0, "depserial"
    end
    if wildcardMoved then
        return 0, "wildcard"
    end

    local u = dmhub.ngameupdate
    rawset(c, "_tmp_ccRevalidated", u)
    rawset(c, "_tmp_modifiersRefreshExcludingAuras", u)
    if key.hasFull and rawget(c, "_tmp_modifiers") ~= nil then
        rawset(c, "_tmp_modifiersRefresh", u)
        local attr = rawget(c, "_tmp_attr")
        if attr ~= nil then
            attr.nupdate = u
        end
        return 2, nil
    end
    return 1, nil
end

local g_ccVerify --forward declaration: defined below.

--Checks whether c's cached lists are still valid for this game update. Returns 2 if the
--full list (and attribute caches) can be reused, 1 if only the list excluding auras can,
--0 if c must be rebuilt. A valid result restamps the caches with dmhub.ngameupdate.
function g_cc.Revalidate(c)
    if not g_cc.enabled then
        rawset(c, "_tmp_ccPrev", nil)
        return 0
    end
    if g_cc.building[c] ~= nil or g_cc.validating[c] then
        --asked again while its own list is being built or checked: no reuse. (The full
        --build asks for the list excluding auras this way; _tmp_ccPrev is for that build.)
        return 0
    end
    local key = rawget(c, "_tmp_ccKey")
    if key == nil or rawget(c, "_tmp_modifiers_excluding_auras") == nil then
        --leaves _tmp_ccPrev alone: RefreshToken clears the key between the failed check
        --that stashed it and the rebuild that uses it.
        CountReason("nokey")
        return 0
    end

    g_cc.validating[c] = true
    local ok, state, reason = pcall(Suspended, RevalidateInner, c, key)
    g_cc.validating[c] = nil

    if not ok then
        dmhub.CloudError(string.format("CreatureCache: revalidate failed: %s", tostring(state)))
        state, reason = 0, "error"
    end

    if state == 0 then
        CountReason(reason or "?")
        --only a list-build dependency or token query moved: keep what the rebuild must reproduce for the
        --serial to stay (see KeepSerial).
        local prev = nil
        if reason == "depserial" or reason == "deprev" or reason == "wildcard" then
            prev = {
                update = dmhub.ngameupdate,
                excl = rawget(c, "_tmp_modifiers_excluding_auras"),
                full = key.hasFull and rawget(c, "_tmp_modifiers") or nil,
                derived = DerivedState(c),
            }
        end
        rawset(c, "_tmp_ccPrev", prev)
        rawset(c, "_tmp_ccKey", nil)
        rawset(c, "_tmp_modifiersRefresh", nil)
        rawset(c, "_tmp_modifiersRefreshExcludingAuras", nil)
        return 0
    end

    if state == 2 then
        g_cc.stats.hits = g_cc.stats.hits + 1
    else
        g_cc.stats.partial = g_cc.stats.partial + 1
    end

    if g_cc.verify and #g_cc.stack == 0 then
        return g_ccVerify(c, state)
    end
    return state
end

--Fields a still-valid creature keeps through the per-update Invalidate in RefreshToken.
local g_ccKeep = {"_tmp_modifiers", "_tmp_modifiers_excluding_auras", "_tmp_attr", "_tmp_calculatedAttributes",
    "_tmp_creaturesize", "_tmp_ccKey", "_tmp_ccSerial", "_tmp_modifiersRefresh", "_tmp_modifiersRefreshExcludingAuras"}

--Invalidate() everything except the still-valid modifier and attribute caches.
function g_cc.SoftInvalidate(c)
    local saved = {}
    for i,k in ipairs(g_ccKeep) do
        saved[i] = rawget(c, k)
    end
    c:Invalidate()
    for i,k in ipairs(g_ccKeep) do
        rawset(c, k, saved[i])
    end
    rawset(c, "_tmp_ccRevalidated", nil)
end

function g_cc.Reset()
    g_cc.epoch = g_cc.epoch + 1
    g_cc.dependents = {}
    g_cc.globalKeyUpdate = -1
    g_cc.summonsUpdate = -1
end

function g_cc.ResetStats()
    g_cc.stats = { hits = 0, partial = 0, rebuilds = 0, kept = 0, uncacheable = 0, reasons = {}, verifyRuns = 0, verifyMismatches = 0 }
end

--Verification ------------------------------------------------------------------------

local function Field(t, k)
    local ok, v = pcall(function() return rawget(t, k) or t[k] end)
    return ok and v or nil
end

local function ModSig(list)
    local parts = {}
    for i,entry in ipairs(list or {}) do
        local m = entry.mod
        --name + behavior, not guid: some features generate their modifiers (with a new
        --guid) on every build. What the modifiers do is checked through the attributes.
        local id = m ~= nil and string.format("%s#%s", tostring(Field(m, "name")), tostring(Field(m, "behavior"))) or "?"
        local effect = entry.ongoingEffect ~= nil and Field(entry.ongoingEffect, "ongoingEffectid") or ""
        parts[i] = string.format("%s/%s/%s", tostring(id), tostring(entry.stacks or ""), tostring(effect))
    end
    return parts
end

local function DiffSig(a, b)
    if #a ~= #b then
        return string.format("count %d -> %d", #a, #b)
    end
    for i = 1, #a do
        if a[i] ~= b[i] then
            return string.format("#%d %s -> %s", i, a[i], b[i])
        end
    end
    return nil
end

--Rebuilds c from scratch and compares with what the cache would have returned. Leaves the
--fresh state in place, so verification never changes behaviour, only reports.
g_ccVerify = function(c, state)
    g_cc.stats.verifyRuns = g_cc.stats.verifyRuns + 1

    local key = rawget(c, "_tmp_ccKey")
    local oldExcluding = ModSig(rawget(c, "_tmp_modifiers_excluding_auras"))
    local oldFull = state == 2 and ModSig(rawget(c, "_tmp_modifiers")) or nil
    local oldAttr = {}
    local attr = state == 2 and rawget(c, "_tmp_attr") or nil
    local args = attr ~= nil and rawget(attr, "__args") or nil
    if args ~= nil and attr ~= nil then
        for k,v in pairs(args) do
            oldAttr[k] = { name = v[1], base = v[2], value = attr[k] }
        end
    end

    rawset(c, "_tmp_ccKey", nil)
    c:Invalidate()
    local okRebuild, err = pcall(function()
        c:GetActiveModifiersExcludingAuras()
        if state == 2 then
            c:GetActiveModifiers()
        end
    end)
    if not okRebuild then
        print("CREATURECACHE:: verify rebuild failed:", err)
        return state
    end

    local problems = {}
    local d = DiffSig(oldExcluding, ModSig(rawget(c, "_tmp_modifiers_excluding_auras")))
    if d ~= nil then
        problems[#problems+1] = "excluding auras: " .. d
    end
    if oldFull ~= nil then
        d = DiffSig(oldFull, ModSig(rawget(c, "_tmp_modifiers")))
        if d ~= nil then
            problems[#problems+1] = "full: " .. d
        end
        for k,entry in pairs(oldAttr) do
            local okAttr, fresh = pcall(c.CalculateAttribute, c, entry.name, entry.base)
            if okAttr and fresh ~= entry.value and not (type(fresh) == "table" and type(entry.value) == "table") then
                problems[#problems+1] = string.format("attribute %s: %s -> %s", k, tostring(entry.value), tostring(fresh))
            end
        end
    end

    if #problems > 0 then
        g_cc.stats.verifyMismatches = g_cc.stats.verifyMismatches + 1
        local deps = {}
        for charid,_ in pairs(key ~= nil and key.deps or {}) do
            deps[#deps+1] = charid
        end
        local tok = dmhub.LookupToken(c)
        print(string.format("CREATURECACHE:: MISMATCH %s (%s): %s || wildcard=%s deps=%s",
            tok ~= nil and tostring(tok.name) or "?", tostring(key ~= nil and key.charid or "?"),
            table.concat(problems, "; "), tostring(key ~= nil and key.wildcard), table.concat(deps, ",")))
    end

    return rawget(c, "_tmp_modifiersRefresh") == dmhub.ngameupdate and 2 or 1
end

local g_ccSetting
g_ccSetting = setting{
    id = "dev:creaturecache",
    description = "Keep each creature's modifiers across game updates until something they depend on changes",
    default = true,
    storage = "preference",
    onchange = function()
        g_cc.enabled = g_ccSetting:Get() ~= false
        g_cc.Reset()
    end,
}

local g_ccVerifySetting
g_ccVerifySetting = setting{
    id = "dev:creaturecacheverify",
    description = "Check every reused creature modifier cache against a fresh rebuild (CREATURECACHE:: lines)",
    default = false,
    storage = "preference",
    onchange = function()
        g_cc.verify = g_ccVerifySetting:Get() == true
        dmhub.dependencyWildcardTrace = g_cc.verify
    end,
}

pcall(function()
    g_cc.enabled = g_ccSetting:Get() ~= false
    g_cc.verify = g_ccVerifySetting:Get() == true
    dmhub.dependencyWildcardTrace = g_cc.verify
end)

dmhub.RegisterEventHandler("refreshTables", function()
    g_cc.Reset()
end)

Commands.RegisterMacro{
    name = "creaturecache",
    summary = "per-creature modifier cache",
    doc = "Usage: /creaturecache on | off | verify on | verify off | stats | reset\nKeeps each creature's modifiers across game updates until something they depend on changes. verify checks every reuse against a fresh rebuild and prints CREATURECACHE:: mismatches.",
    command = function(str)
        local arg = string.lower(string.gsub(str or "", "^%s*(.-)%s*$", "%1"))
        if arg == "on" or arg == "off" then
            g_ccSetting:Set(arg == "on")
        elseif arg == "verify on" or arg == "verify off" then
            g_ccVerifySetting:Set(arg == "verify on")
        elseif arg == "reset" then
            g_cc.ResetStats()
        end
        local s = g_cc.stats
        local reasons = {}
        for k,v in pairs(s.reasons) do
            reasons[#reasons+1] = string.format("%s=%d", k, v)
        end
        table.sort(reasons)
        print(string.format("CREATURECACHE:: %s, verify %s; hits=%d partial=%d rebuilds=%d (kept serial %d) uncacheable=%d verify runs=%d mismatches=%d; rebuild reasons: %s",
            g_cc.enabled and "on" or "off", g_cc.verify and "on" or "off", s.hits, s.partial, s.rebuilds, s.kept, s.uncacheable,
            s.verifyRuns, s.verifyMismatches, table.concat(reasons, " ")))
    end,
}

function creature:Invalidate()
	self._tmp_ccKey = nil
	self._tmp_ccPrev = nil
	self._tmp_modifiers = nil
	self._tmp_modifiersRefresh = nil
	self._tmp_modifiersRefreshExcludingAuras = nil
	self._tmp_attr = nil
	self._tmp_spellcastingFeaturesCache = nil
	self._tmp_calculatingActiveModifiers = nil
	self._tmp_attributesCalculating = nil
    self._tmp_resources = nil
    self._tmp_languagesKnown = nil
    self._tmp_grabbedby = nil
    self._tmp_movementcarrier = nil
    self._tmp_aggroColor = nil
    self._tmp_suspended = nil
    self._tmp_prone = nil
    self._tmp_conditionExplanations = nil
    self._tmp_groundMoveType = nil
end

--all the languages that creatures controlled by the local player know.
creature.g_languagesKnownLocally = {}

local g_languagesKnownRefresh = nil

--local g_playerColor = core.Color{ r = 1, g = 0.301, b = 0.037, a = 1, }
local g_playerColor = core.Color{ r = 0, g = 0.301, b = 1, a = 1, }
local g_monsterColor = core.Color{ r = 1, g = 0, b = 0, a = 1, }

local g_conditionHiddenId = "31daf7f6-f77c-4f73-8eab-43e2d0f123c0"

local g_profileRefreshToken = dmhub.ProfileMarker("LuaRefreshToken")
local g_profileIsOnToken = dmhub.ProfileMarker("LuaIsOnToken")

--called by dmhub whenever tokens are refreshed with a new game state.
function creature:RefreshToken(token)
    local _ = g_profileRefreshToken.Begin
	self:ValidateAndRepair()

	local refreshed = self:try_get("_tmp_modifiersRefresh") == dmhub.ngameupdate
	if refreshed and rawget(self, "_tmp_ccRevalidated") == dmhub.ngameupdate then
        --reused (not rebuilt) earlier this update. The engine polls every creature's
        --auras BEFORE it rebuilds the aura index, so that check saw the old auras:
        --check again now that the index is current.
        refreshed = false
        rawset(self, "_tmp_modifiersRefresh", nil)
        rawset(self, "_tmp_modifiersRefreshExcludingAuras", nil)
	end
	if not refreshed then
        --only invalidate if we haven't already refreshed this update. Modifier lists whose
        --inputs did not change survive (see CreatureCache above).
        if g_cc.Revalidate(self) > 0 then
            g_cc.SoftInvalidate(self)
        else
            --keep what Revalidate stashed for the rebuild (see KeepSerial).
            local prev = rawget(self, "_tmp_ccPrev")
            self:Invalidate()
            rawset(self, "_tmp_ccPrev", prev)
        end
	end

	local builtinEffects = {}

	if token.squeezed then
		local squeezedEffect = CharacterOngoingEffect.effectsByName["Squeezed"]
		if squeezedEffect ~= nil then
			builtinEffects[#builtinEffects+1] = CharacterOngoingEffectInstance.new{
				ongoingEffectid = squeezedEffect.id,
				duration = 1,
				time = TimePoint.Create(),
			}
		end
	end

	self._tmp_builtinOngoingEffects = builtinEffects

	local modifiers = self:GetActiveModifiers()
    self._tmp_down = self:IsDown()

    self._tmp_concealed = self:IsConcealed()

    for _,modifier in ipairs(modifiers) do
        modifier.mod:OnTokenRefresh(modifier, self, token)
    end

    if dmhub.initiativeQueue ~= nil and (not dmhub.initiativeQueue.hidden) then
        local initiativeid = InitiativeQueue.GetInitiativeId(token)
        local isplayer = dmhub.initiativeQueue:IsEntryPlayer(initiativeid)
        if isplayer then
            self._tmp_aggroColor = g_playerColor
        else
            self._tmp_aggroColor = g_monsterColor
        end
    end

    self._tmp_grabbedby = nil
    self._tmp_movementcarrier = nil
    --Rebuild prone from the current inflicted-condition state on every token refresh.
    --The modifier cache can already be stamped for this game update before
    --this base refresh runs, which skips Invalidate() above; without this
    --explicit reset, removing Prone can leave _tmp_prone stuck true.
    self._tmp_prone = nil

    --check if grabbed.
    local inflictedConditions = self:try_get("inflictedConditions")
    if inflictedConditions ~= nil then
        local grabbed = inflictedConditions[g_grabbedid]
        if grabbed ~= nil and grabbed.casterInfo ~= nil then
            self._tmp_grabbedby = grabbed.casterInfo.tokenid
        end

        if inflictedConditions[g_proneid] ~= nil then
            self._tmp_prone = true
        end
    end

    if CharacterModifier.GetMovementCarrierFromModifiers ~= nil then
        self._tmp_movementcarrier = CharacterModifier.GetMovementCarrierFromModifiers(self, modifiers)
    end

    --Read by the engine's token renderer, which eases toward these (see GameSystem.lua).
    self._tmp_tokenOpacity = self:CalculateAttribute("tokenopacity", 1)
    self._tmp_tokenBrightness = self:CalculateAttribute("tokenbrightness", 1)

    --a summon waiting for its arrival animation stays unseen (see "Summon
    --arrival animation" in AbilitySummon.lua). Looked up at call time.
    if self:try_get("summonEmergeHide", false) then
        local summonBehavior = rawget(_G, "ActivatedAbilitySummonBehavior")
        if summonBehavior ~= nil then
            summonBehavior.RefreshEmergeHide(self, token)
        end
    end

	--check if any inflicted conditions or ongoing effects no longer sustain.
	if token.activeControllerId == nil then
        if self:has_key("inflictedConditions") then
            local removes
            local conditionsTable = GetTableCached(CharacterCondition.tableName)
            for k,v in pairs(self.inflictedConditions) do
                local conditionInfo = conditionsTable[k]
                if conditionInfo ~= nil and conditionInfo.sustainFormula ~= "" then
                    --A caster deleted from the game would make ConditionCaster() return
                    --nil, the formula error, and the error default keep the condition
                    --forever (a grab outliving its grabber). End it instead. A despawned
                    --caster counts as gone too: a killed squad minion is despawned but
                    --still found, and its IsDead() reads the squad's pooled Stamina.
                    local casterInfo = v.casterInfo
                    local casterGone = false
                    if casterInfo ~= nil and type(casterInfo.tokenid) == "string" then
                        local casterToken = dmhub.GetCharacterById(casterInfo.tokenid)
                        casterGone = casterToken == nil or casterToken.despawned == true
                    end
                    local result = 0
                    if not casterGone then
                        result = ExecuteGoblinScript(conditionInfo.sustainFormula, GenerateSymbols(self), 1, "Test ongoing effect sustains")
                    end
                    if not GoblinScriptTrue(result) then
                        removes = removes or {}
                        removes[#removes+1] = k
                    end
                end
            end

            if removes ~= nil then
                token:ModifyProperties{
                    description = "Remove expired inflicted conditions",
                    execute = function()
                        self:EndingEffects(nil, function()
                            for _,conditionid in ipairs(removes) do
                                self.inflictedConditions[conditionid] = nil
                            end
                        end)
                    end,
                }
            end
        end

		local ongoingEffects = self:ActiveOngoingEffects(true)
		if #ongoingEffects > 0 then
			local removes = nil
			local ongoingEffectsTable = GetTableCached("characterOngoingEffects") or {}
			for i,entry in ipairs(ongoingEffects) do
				local ongoingEffectInfo = ongoingEffectsTable[entry.ongoingEffectid]
				if ongoingEffectInfo ~= nil and trim(ongoingEffectInfo.sustainFormula) ~= "" then
					local result = ExecuteGoblinScript(ongoingEffectInfo.sustainFormula, GenerateSymbols(self), 1, "Test ongoing effect sustains")
					if not GoblinScriptTrue(result) then
						if removes == nil then
							removes = {}
						end

						removes[#removes+1] = i
					end
				end
			end

			if removes ~= nil then
				for i=#removes,1,-1 do
					local index = removes[i]
					table.remove(ongoingEffects, index)
				end

				token:ModifyProperties{
					description = "Remove expired ongoing effects",
					execute = function()
						self:EndingEffects(nil, function()
							self.ongoingEffects = ongoingEffects
						end)
					end,
				}
			end
		end
	end

	self:RefreshAnimations(token)

	self:PumpAIReactionEvents()
	self:PumpTriggeredEvents()

    if self:HasCondition(g_conditionHiddenId) then
        local q = dmhub.initiativeQueue
        if q ~= nil and not q.hidden then
            local id = q:GetTurnId()
            self._tmp_hiddenTurnId = id
        end
    end

    if self.currentMoveType == "fly" and (not self:CanFly()) then
        self.currentMoveType = "walk"
    end

    if token.canControl then
        --this token is controlled by the local player, so it contributes toward
        --the languages known by the player.
        if g_languagesKnownRefresh ~= dmhub.ngameupdate then
            g_languagesKnownRefresh = dmhub.ngameupdate
            creature.g_languagesKnownLocally = {}
        end

        for k,_ in pairs(self:LanguagesKnown()) do
            creature.g_languagesKnownLocally[k] = true
        end
    end

	self:PumpRemoteInvokes()
    local _ = g_profileRefreshToken.End
end

function creature:PumpRemoteInvokes()
	local remoteInvokes = self:try_get("remoteInvokes")
	if remoteInvokes == nil or #remoteInvokes == 0 or remoteInvokes[1].userid ~= dmhub.userid then
		return
	end


	if not GameHud.instance then
		return
	end

	if GameHud.instance:AvailableToInteract() == false then
		GameHud.instance:QueueInteraction(function()
			self:PumpRemoteInvokes()
		end)
		return
	end

	local token = dmhub.LookupToken(self)
	if token ~= nil then
		--Resolve "charid:"/"tokenid:" refs written by the sender (see
		--SerializeEventValue in this file and the runOnController path in
		--AbilityInvokeAbility) back to live objects, e.g. the tokens in
		--symbols.cast.targets.
		local invoke = DeserializeEventValue(DeepCopy(remoteInvokes[1]))
		---@cast invoke -nil

		token:ModifyProperties{
			description = "Clear Invoke",
			execute = function()
				if #remoteInvokes == 1 then
					self.remoteInvokes = nil
				else
					table.remove(remoteInvokes, 1)
				end
			end,
		}

		if TimestampAgeInSeconds(invoke.timestamp) < 30 then
			dmhub.Coroutine(function()
				invoke:Invoke()
			end)
		else
			--Dropped as stale: release any Monster AI reaction marker waiting on
			--it, or the AI would sit on the marker until it expired.
			local activityId = invoke:try_get("aiActivityId")
			local reactionId = invoke:try_get("aiReactionId")
			if type(activityId) == "string" and type(reactionId) == "string" then
				self:CompletePendingAIActivityReaction(activityId, reactionId)
			end
			--Release a turn start waiting on this trigger too.
			self:AckEventWait(invoke:try_get("symbols"))
		end
	end
end

function creature:GetBaseCreatureSize()
	return self:try_get("creatureSize")
end

function creature:GetBaseCreatureSizeNumber()
	local key = self:GetBaseCreatureSize()
	if not key then
		return nil
	end

	return creature.sizeToNumber[key]
end

function creature:GetCalculatedCreatureSizeAsNumber()
	local result = self:try_get("_tmp_creaturesize") or self:GetBaseCreatureSize()
	return creature.sizeToNumber[result or "Medium"] or 1
end


local function BuildActiveModifiers(self)
	self._tmp_appearance = nil
	self._tmp_creaturesize = self:GetBaseCreatureSize()
 
	self._tmp_calculatingActiveModifiers = {}
	local res = self:GetActiveModifiersExcludingAuras(self._tmp_calculatingActiveModifiers)
	self._tmp_calculatingActiveModifiers = nil

	local result = {}
	for i,item in ipairs(res) do
		result[#result+1] = item
	end

    --allow this to query while getting modifiers from auras.
	self._tmp_modifiersRefresh = dmhub.ngameupdate
	self._tmp_modifiers = result

	self:FillModifiersFromAuras(result)

	--The list above (excluding auras) can't see a Concealment condition an aura bestows
	--(e.g. Heat Sink), or an aura's immunity to it, so it settles "Concealed" without
	--them. Settle it again now that the aura modifiers are in. Without this the value
	--stayed wrong until RefreshToken next ran, which skips tokens whose list was
	--rebuilt in an update that did not change them.
	local token = dmhub.LookupToken(self)
	local concealedBySurroundings = (token ~= nil and token.hasConcealment) or self._tmp_concealedInvisibleUpdate >= dmhub.ngameupdate - 1
	self._tmp_concealed = (concealedBySurroundings or self:HasConcealmentCondition()) and not self:IsImmuneToConcealment(result)

	for i,mod in ipairs(result) do
		mod.mod:RefreshGameState(mod, self)
	end

	if self:has_key("_tmp_creaturesize") then
		local numCreatureSize = creature.sizeToNumber[self._tmp_creaturesize]
		if numCreatureSize ~= nil then
			numCreatureSize = self:CalculateAttribute("creatureSize", numCreatureSize)
			if creature.sizes[numCreatureSize] ~= nil then
				self._tmp_creaturesize = creature.sizes[numCreatureSize]
			end
		end
	end

    self._tmp_disguised = self:CalculateAttribute("disguised", 0)

    --The newest active Disguise effect decides which stored look the token shows: the
    --engine reads _tmp_disguiseKey. When that effect ends, the next newest one shows again.
    local disguiseKey = nil
    local disguiseTraits = nil
    local newestSeq = nil
    for _,cond in ipairs(self:ActiveOngoingEffects(true)) do
        --A Disguise effect cast on an app build without stored looks turns on the old single
        --disguise slot, even when the effect itself has no Disguised modifier.
        if cond:try_get("disguiseLegacy") and self._tmp_disguised <= 0 then
            self._tmp_disguised = 1
        end
        local key = cond:try_get("disguiseKey")
        if key ~= nil and (newestSeq == nil or cond.seq > newestSeq) then
            newestSeq = cond.seq
            disguiseKey = key
            disguiseTraits = cond:try_get("disguiseTraits")
        end
    end
    self._tmp_disguiseKey = disguiseKey
    self._tmp_disguiseTraits = disguiseTraits

	return result
end

--gets a list of CharacterModifier objects which are currently active on this creature.
function creature:GetActiveModifiers()
	if self:try_get("_tmp_modifiersRefresh") == dmhub.ngameupdate then
		g_cc.NoteRead(self)
		return self._tmp_modifiers
	end

	--protect against recursion.
	if rawget(self, "_tmp_calculatingActiveModifiers") then
		return self._tmp_calculatingActiveModifiers
	end

	g_cc.NoteRead(self)
	if g_cc.Revalidate(self) == 2 then
		return self._tmp_modifiers
	end

	local frame = g_cc.BeginFull(self)
	rawset(self, "_tmp_attr", nil)
	rawset(self, "_tmp_calculatedAttributes", nil)
	local ok, result = pcall(BuildActiveModifiers, self)
	g_cc.EndFull(self, frame, ok)
	if not ok then
		self._tmp_calculatingActiveModifiers = nil
		error(result, 0)
	end
	return result
end

local function BuildActiveModifiersExcludingAuras(self, calculatingModifiers)
	--refresh concealment before modifiers are filtered: filterConditions using the
	--"Concealed" symbol read _tmp_concealed, and it must reflect the token's current
	--location rather than the previous game update's value, or concealment-gated
	--modifiers attach/clear one update late after a move. This must happen here, not
	--in GetActiveModifiers, because GetAuras also triggers this rebuild (before
	--RefreshToken runs) and the stamped list would otherwise keep the stale filter
	--results for the whole update. Invisibility modifiers can only mark concealment
	--from OnTokenRefresh, which runs after this rebuild, so their stamp from the
	--previous update keeps them counted.
	--The map check is inlined rather than calling IsConcealed, whose immunity check
	--would ask for the modifier list this function is building.
	--The Concealment condition counts too. Before the build, a condition bestowed
	--by a modifier is only known from the previous update's list.
	local token = dmhub.LookupToken(self)
	local concealedBySurroundings = (token ~= nil and token.hasConcealment) or self._tmp_concealedInvisibleUpdate >= dmhub.ngameupdate - 1
	self._tmp_concealed = concealedBySurroundings or self:HasConcealmentCondition()

	local modifiers = self:CalculateActiveModifiers(calculatingModifiers)

	--Immunity to Concealment and bestowed Concealment conditions both come from the
	--modifiers, so the final answer is only known once the list exists. When it
	--differs from the guess above, rebuild the list so "Concealed"-gated
	--filterConditions see the corrected value. This only happens on a change.
	local concealed = (concealedBySurroundings or self:HasConcealmentCondition()) and not self:IsImmuneToConcealment(modifiers)
	if concealed ~= self._tmp_concealed then
		self._tmp_concealed = concealed
		if calculatingModifiers ~= nil then
			for i = #calculatingModifiers, 1, -1 do
				calculatingModifiers[i] = nil
			end
		end
		modifiers = self:CalculateActiveModifiers(calculatingModifiers)
	end

	self._tmp_modifiers_excluding_auras = modifiers
	self._tmp_modifiersRefreshExcludingAuras = dmhub.ngameupdate

	return self._tmp_modifiers_excluding_auras
end

function creature:GetActiveModifiersExcludingAuras(calculatingModifiers)
	if self:try_get("_tmp_modifiersRefreshExcludingAuras") == dmhub.ngameupdate then
		g_cc.NoteRead(self)
		return rawget(self, "_tmp_modifiers_excluding_auras")
	end

	g_cc.NoteRead(self)
	if g_cc.Revalidate(self) > 0 then
		return rawget(self, "_tmp_modifiers_excluding_auras")
	end

	local frame = g_cc.BeginBuild(self)
	local ok, result = pcall(BuildActiveModifiersExcludingAuras, self, calculatingModifiers)
	g_cc.EndBuild(self, frame, ok)
	if not ok then
		error(result, 0)
	end
	return result
end

function creature:FillModifiersFromAuras(result)
	local token = dmhub.LookupToken(self)
	if token == nil then
		return
	end

	local auras = self:GetAurasAffecting(token)
	if auras == nil or #auras == 0 then
		return
	end

	local resultCount = #result

	for _,aura in ipairs(auras) do
		local instance = aura.auraInstance
		for _,modifier in ipairs(instance:GetModifiers()) do
			if modifier:PassesFilter(self) then
				result[#result+1] = {
					mod = modifier
				}
			end
		end
	end

	--see if the aura added any conditions and calculated them out.
	local bestowedConditions = {}

	for i=resultCount+1,#result do
		local modifier = result[i]
		if modifier.mod:CanBestowConditions() and modifier.mod:PassesFilter(self, modifier) then
			modifier.mod:BestowConditions(modifier, self, bestowedConditions)
		end
	end


	for k,v in pairs(bestowedConditions) do
		local newCondition = (self._tmp_calculatedConditions[k] or 0) == 0
		self._tmp_directConditions[k] = (self._tmp_directConditions[k] or 0) + v
		self._tmp_calculatedConditions[k] = (self._tmp_calculatedConditions[k] or 0) + v

		if newCondition then
			--add the condition's modifiers here.
			--TODO: add stacks onto existing conditions.
			local conditionsTable = GetTableCached(CharacterCondition.tableName)
			local conditionInfo = conditionsTable[k]
			conditionInfo:EnsureDomains()
			for _,mod in ipairs(conditionInfo.modifiers) do
				result[#result+1] = {
					mod = mod,
					stacks = v,
				}
			end
		end
	end
end

function creature:FillEquipmentModifiers(result)
	local gearTable = GetTableCached('tbl_Gear')
	local equippedIds = {}
	for slotid,itemid in pairs(self:EquipmentInUse()) do
		local item = gearTable[itemid]
		if item then
			equippedIds[itemid] = true
			item:EnsureDomains()
			local features = item:try_get("features")
			if features then
				--consumeItemId: a trigger from a consumable spends the item (TriggerPayCost).
				--sourceItemId: lets game systems check the item a modifier came from.
				local params = {sourceItemId = itemid}
				if EquipmentCategory.IsConsumable(item) then
					params.consumeItemId = itemid
				end
				for i,feature in ipairs(features) do
                    feature:FillModifiers(self, result, params)
				end
			end

			local itemProperties = item:try_get("properties")
			for k,v in pairs(itemProperties or {}) do
				local propInfo = WeaponProperty.Get(k)
				if propInfo ~= nil and propInfo:has_key("features") then
					for _,feature in ipairs(propInfo.features) do
                        feature:FillModifiers(self, result)
					end
				end
			end
		end
	end

	--Consumables can't be equipped, so their magical properties apply while the
	--item is merely carried (e.g. Mirror Token: "while on your person"). Entries
	--are tagged with consumeItemId so a trigger that fires spends one of the item.
	for itemid,entry in pairs(self:try_get("inventory", {})) do
		local item = gearTable[itemid]
		if item ~= nil and (not equippedIds[itemid]) and (entry.quantity or 0) > 0 and EquipmentCategory.IsConsumable(item) then
			local features = item:try_get("features")
			if features ~= nil and #features > 0 then
				item:EnsureDomains()
				for _,feature in ipairs(features) do
					feature:FillModifiers(self, result, {consumeItemId = itemid})
				end
			end
		end
	end

	local armor = self:GetArmor()
	if armor ~= nil then
		armor:FillWornArmorModifiers(self, result)
	end
end

function creature:FillModifiersFromModifiers(modifiers)
	local result = {}
	for i,mod in ipairs(modifiers) do
		mod.mod:FillModifiers(mod, self, result)
	end

	for i,mod in ipairs(result) do
		modifiers[#modifiers+1] = result
	end
end

local g_profileCalculateActiveModifiers = dmhub.ProfileMarker("CalculateActiveModifiers")
local g_profileCalculateActiveModifiersBase = dmhub.ProfileMarker("CalculateActiveModifiers.Base")
local g_profileCalculateActiveModifiersTemporal = dmhub.ProfileMarker("CalculateActiveModifiers.Temporal")
local g_profileCalculateActiveModifiersModifiers = dmhub.ProfileMarker("CalculateActiveModifiers.Modifiers")
local g_profileCalculateActiveModifiersFilters = dmhub.ProfileMarker("CalculateActiveModifiers.Filters")
local g_profileCalculateActiveModifiersCondition = dmhub.ProfileMarker("CalculateActiveModifiers.Condition")

function creature:CalculateActiveModifiers(calculatingModifiers)
    local _ = g_profileCalculateActiveModifiers.Begin
	local result = calculatingModifiers or {}
    local _ = g_profileCalculateActiveModifiersBase.Begin
	self:FillBaseActiveModifiers(result)
    local _ = g_profileCalculateActiveModifiersBase.End
    local _ = g_profileCalculateActiveModifiersTemporal.Begin
	self:FillTemporalActiveModifiers(result)
    local _ = g_profileCalculateActiveModifiersTemporal.End
    local _ = g_profileCalculateActiveModifiersModifiers.Begin
	self:FillModifiersFromModifiers(result)
    local _ = g_profileCalculateActiveModifiersModifiers.End
    local _ = g_profileCalculateActiveModifiersFilters.Begin
	result = self:FilterModifiers(result)
    local _ = g_profileCalculateActiveModifiersFilters.End
    local _ = g_profileCalculateActiveModifiersCondition.Begin
	self:CalculateConditionModifiers(result)
    local _ = g_profileCalculateActiveModifiersCondition.End
    local _ = g_profileCalculateActiveModifiers.End
	return result
end

function creature:FilterModifiers(modifiers)

    local filteringModifiers = {}
    local filteringModifiersIndexes = {}
    local i = 1
    while i <= #modifiers do
        if modifiers[i].mod:HasFilter() then
            filteringModifiersIndexes[#filteringModifiersIndexes+1] = i + #filteringModifiers
            filteringModifiers[#filteringModifiers+1] = modifiers[i]
            table.remove(modifiers, i)
        else
            i = i+1
        end
    end

    self._tmp_attr = nil

    local numFiltered = 0
    for i,mod in ipairs(filteringModifiers) do
        local passed = mod.mod:PassesFilter(self, mod)
        if passed then
            table.insert(modifiers, filteringModifiersIndexes[i] - numFiltered, mod)
        else
            numFiltered = numFiltered + 1
        end
    end

    self._tmp_attr = nil

    return modifiers
end

local g_ZeroHitpointsConditions = {"Unconscious", "Incapacitated", "Prone"}

function creature:CalculateConditionModifiers(modifiers)


	for k,rule in pairs(GameSystem.registeredConditionRules) do
		if rule.rule(self, modifiers) then
			for _,condName in ipairs(rule.conditions) do
				local cond = CharacterCondition.conditionsByName[string.lower(condName)]
				if cond then
					for _,mod in ipairs(cond.modifiers) do
						modifiers[#modifiers+1] = { mod = mod }
					end
				end
			end
		end
	end
end

function creature:GetLevelChoices()
	local result = self:get_or_add("levelChoices", {})
    result.raceid = rawget(self, "raceid")
    return result
end

function creature:AddFeat(featid)
	local feats = self:get_or_add("creatureFeats", {})
	feats[#feats+1] = featid
end

function creature:RemoveFeat(index)
	local feats = self:get_or_add("creatureFeats", {})
	table.remove(feats, index)
end

function creature:AddTemplate(templateid)
	local templates = self:get_or_add("creatureTemplates", {})
	templates[#templates+1] = templateid
end

function creature:RemoveTemplate(index)
	local templates = self:get_or_add("creatureTemplates", {})
	table.remove(templates, index)
end

function creature:GetActiveTemplates()

	local result = {}
	local creatureTemplates = self:try_get("creatureTemplates")
	if creatureTemplates ~= nil and #creatureTemplates > 0 then
		local templatesTable = GetTableCached("creatureTemplates") or {}
		for _,templateid in ipairs(creatureTemplates) do
			local templateInfo = templatesTable[templateid]
			if templateInfo ~= nil then
				result[#result+1] = templateInfo
			end
		end
	end

	return result
end

--system for extensions adding custom ways to add modifiers to creatures.
creature.customFeatureCalculations = {}

function creature.RegisterFeatureCalculation(args)
	creature.customFeatureCalculations[args.id] = args
end

function creature:FillBaseActiveModifiers(result)
	local globalFeatures = {}
    local isretainer = self:IsRetainer()
	local ismonster = (not isretainer) and self:IsMonster()
	local ischaracter = self.typeName == "character"
    --Asked of the creature, not its type name, so a companion subtype gets the companion rules too.
    local iscompanion = self:IsCompanion()

	--global features first, to do base-level rules like critical hits etc. GetActiveRuleMods also
	--folds in the rules from any rule-set attached to the currently-live encounter, so encounter
	--rules are applied here in exactly the same way as global rules.
	for k,mod in ipairs(GlobalRuleMod.GetActiveRuleMods()) do
		if (not mod:try_get("hidden")) and ((ischaracter and mod.applyCharacters) or (ismonster and mod.applyMonsters) or (isretainer and mod.applyRetainers) or (iscompanion and mod.applyCompanions)) then
			mod:FillClassFeatures(self:GetLevelChoices(), globalFeatures)
		end
	end

	for i,feature in ipairs(globalFeatures) do
        feature:FillModifiers(self, result, {_global = true})
	end

	--add features from custom calculations.
	for k,calc in pairs(self.customFeatureCalculations) do
		local features = {}
		calc.FillFeatures(self, features)
		for i,feature in ipairs(features) do
            feature:FillModifiers(self, result)
		end
	end

	--add features from templates. Pass ourselves so template features with
	--prerequisites (e.g. a minimum level) we don't meet are not applied.
	for i,feat in ipairs(self:GetActiveTemplates()) do
		local features = {}
		feat:FillClassFeatures(self:GetLevelChoices(), features, self)
		for i,feature in ipairs(features) do
            feature:FillModifiers(self, result)
		end
	end

	if self:has_key("monsterSpellcasting") then
		result[#result+1] = {
			mod = self.monsterSpellcasting
		}
	end
end

--record a condition into a 'conditions' table passed in which is a {condid -> stacks} table.
--this traces down into underlying conditions.
function creature:RecordCondition(condid, stacks, conditions, maxdepth)
	local dataTable = GetTableCached(CharacterCondition.tableName)
	local conditionInfo = dataTable[condid]

	if conditionInfo == nil then
		return
	end

	conditions[condid] = (conditions[condid] or 0) + stacks

	if maxdepth > 1 then
		for underlyingid,_ in pairs(conditionInfo:GetUnderlyingConditions()) do
			self:RecordCondition(underlyingid, stacks, conditions, maxdepth-1)
		end
	end
end

function creature:DebugFlag()
	local tok = dmhub.LookupToken(self)
	return tok ~= nil and tok.debugFlag
end

local g_grabbedCondition = "70504ebe-3899-41d3-9f60-74b52ce35e39"

function creature:FillTemporalActiveModifiers(result)
    local startIndex = #result+1

	local conditions = {}

	local tok = dmhub.LookupToken(self)
	self._tmp_calculatedConditions = conditions

	local ongoingEffects = self:ActiveOngoingEffects()
	if #ongoingEffects > 0 then
		local stackable = {}
		local ongoingEffectsTable = GetTableCached("characterOngoingEffects") or {}
		for i,cond in ipairs(ongoingEffects) do
			local ongoingEffectInfo = ongoingEffectsTable[cond.ongoingEffectid]

			if ongoingEffectInfo == nil then
				if tok ~= nil then
					dmhub.CloudError(string.format("Invalid ongoing effect: %s -> %s", tok.charid, json(cond)))
					printf(string.format("Invalid ongoing effect: %s -> %s", tok.charid, json(cond)))
				end

			elseif stackable[cond.ongoingEffectid] ~= nil then
				local entry = stackable[cond.ongoingEffectid]
				for j=entry.begin, entry.finish do
					result[j].stacks = result[j].stacks + cond.stacks

				end

				if ongoingEffectInfo.condition ~= 'none' then
					self:RecordCondition(ongoingEffectInfo.condition, cond.stacks, conditions, 4)
				end
			else

				local stackableEntry = nil
				if ongoingEffectInfo.stackable then
					stackableEntry = { begin = #result+1 }
				end

				ongoingEffectInfo:EnsureDomains()
				for i,mod in ipairs(ongoingEffectInfo.modifiers) do
					result[#result+1] = {
						mod = mod,
						ongoingEffect = cond,
						stacks = cond.stacks,
					}
				end

				if stackableEntry ~= nil then
					stackableEntry.finish = #result
					stackable[cond.ongoingEffectid] = stackableEntry
				end

				if cond:has_key("repeatSaveModifier") then
					--if this has a modifier that will allow repeating a saving throw every round to remove it.
					result[#result+1] = {
						mod = cond.repeatSaveModifier
					}
				end

				--if this ongoing effect has an underlying condition then record us having that condition since conditions can also have modifiers.
				if ongoingEffectInfo.condition ~= 'none' then
					self:RecordCondition(ongoingEffectInfo.condition, cond.stacks, conditions, 4)
				end
			end
		end
	end


	for i,feature in ipairs(self:try_get('characterFeatures', {})) do
		if feature.EnsureDomains ~= nil then
			feature:EnsureDomains()
		end
        feature:FillModifiers(self, result)
	end

    local mount = tok ~= nil and tok.valid and tok.mount
    if mount then
        local mountCreature = mount.properties
        for i,mod in ipairs(mountCreature:GetActiveModifiers()) do
            mod.mod:FillRiderModifiers(mod, mountCreature, self, result)
        end
    end

    --any creature that considers this one its summoner (via token.summonerid)
    --can contribute modsummoner-style modifiers back onto us. Symmetric to the
    --mount/rider hook above but in the summon->summoner direction. The recursion
    --guard inside creature:GetActiveModifiers (_tmp_calculatingActiveModifiers)
    --breaks the cycle when summoner and summon ask each other for modifiers
    --mid-calculation (e.g., beastheart <-> companion via modcompanion/modsummoner).
    if tok ~= nil and tok.valid and tok.charid ~= nil and CharacterModifier.FillSummonerModifiers ~= nil then
        local myCharId = tok.charid
        --g_cc.SummonsOf scans the tokens once per update; scanning them here would make
        --every creature's cached modifiers depend on every token.
        for _,summonTok in ipairs(g_cc.SummonsOf(myCharId)) do
            if summonTok.valid and summonTok.summonerid == myCharId and summonTok.properties ~= nil then
                local summonCreature = summonTok.properties
                for _,summonMod in ipairs(summonCreature:GetActiveModifiers()) do
                    summonMod.mod:FillSummonerModifiers(summonMod, summonCreature, self, result)
                end
            end
        end
    end

    --the summoner->summon direction. If this creature is itself a summon (its
    --token.summonerid points at another creature), pull any modsummoner
    --modifiers whose mode == "summons" from that summoner and apply their
    --nested modifiers DOWN onto us. Mirror of the summon->summoner scan above.
    --Re-evaluated every FillTemporalActiveModifiers, so minions summoned after
    --the modifier was applied pick it up on their next refresh. The recursion
    --guard inside creature:GetActiveModifiers (_tmp_calculatingActiveModifiers)
    --breaks the cycle when summoner and summon ask each other for modifiers.
    if tok ~= nil and tok.valid and tok.summonerid ~= nil and CharacterModifier.FillSummonsModifiers ~= nil then
        --summonerid is a CHARACTER id (matched against token.charid in the scan
        --above), so resolve it via GetCharacterById, which returns a token-like
        --object exposing .properties (see the "summoner" GoblinScript symbol).
        local summonerToken = dmhub.GetCharacterById(tok.summonerid)
        if summonerToken ~= nil and summonerToken.properties ~= nil then
            local summonerCreature = summonerToken.properties
            for _,summonerMod in ipairs(summonerCreature:GetActiveModifiers()) do
                summonerMod.mod:FillSummonsModifiers(summonerMod, summonerCreature, self, result)
            end
        end
    end

	local temporaryEffects = self:try_get("_tmp_temporaryEffects", {})
	for i,effect in ipairs(temporaryEffects) do
		for i,mod in ipairs(effect.modifiers) do
			result[#result+1] = {
				mod = mod
			}
		end
	end

	local momentaryEffects = self:try_get("_tmp_momentaryEffects", {})
	for i,effect in ipairs(momentaryEffects) do
		for i,mod in ipairs(effect.modifiers) do
			result[#result+1] = {
				mod = mod
			}
		end
	end

	local persistentAbilityModifiers = self:PersistentAbilities()
	for i,mod in ipairs(persistentAbilityModifiers) do
		result[#result+1] = {
			mod = mod,
			temporal = true
		}
	end

	--if any modifiers we've accumulated so far themselves offer modifiers...
	local additionalModifiers = {}
	for _,mod in ipairs(result) do
		mod.mod:AddModifiers(self, additionalModifiers)
	end

	for _,mod in ipairs(additionalModifiers) do
		result[#result+1] = {
			mod = mod
		}
	end

    local allowEquipment = true
	for _,mod in ipairs(result) do
		if mod.mod:PreventsEquipment(mod, self) then
            allowEquipment = false
		end
	end

    if allowEquipment then
	    self:FillEquipmentModifiers(result)
    end


    self._tmp_numberOfCreaturesGrabbed = 0
    local grabbedTargetIds = {}
    local conditionSourceBestows = {}

    local function AccumulateCarriedCreature(targetToken, countsTowardGrabLimit, useGrabMovementPenalty)
        if targetToken == nil or targetToken.properties == nil then
            return
        end

        if countsTowardGrabLimit then
            self._tmp_numberOfCreaturesGrabbed = self._tmp_numberOfCreaturesGrabbed + 1
        end

        if useGrabMovementPenalty then
	        local ourSize = self:CalculateNamedCustomAttribute("SizeWhenGrabbing")
            local theirSize = targetToken.properties:GetCalculatedCreatureSizeAsNumber()

            if ourSize <= theirSize then
                local grabbingFeature = MCDMImporter.GetStandardFeature("Grabbing")
                if grabbingFeature ~= nil then
                    for _,modifier in ipairs(grabbingFeature.modifiers) do
                        result[#result+1] = {
                            mod = modifier,
                            stacks = 1,
                        }
                    end
                end
            end
        end
    end

    if self:IsCasterOfConditions() then
        --apply slow down if we are grabbing.
        self:VisitConditionCasterSource(function(condid, targetToken)
            if condid == g_grabbedCondition then
                grabbedTargetIds[targetToken.id] = true
                AccumulateCarriedCreature(targetToken, true, true)
            end

            -- Check target's active modifiers for conditionsourcebestow.
            -- This lets any modifier source (item, class, ancestry) on the condition
            -- target bestow conditions on the condition source (the caster).
            local targetMods = targetToken.properties:GetActiveModifiers()
            local casterToken = dmhub.LookupToken(self)
            for _, modEntry in ipairs(targetMods) do
                if modEntry.mod.behavior == "conditionsourcebestow"
                   and modEntry.mod.sourceConditionid == condid
                   and modEntry.mod.conditionid ~= 'none' then
                    local maxRange = modEntry.mod:try_get("maxRange", 0)
                    if maxRange <= 0 or (casterToken ~= nil and casterToken:Distance(targetToken) <= maxRange) then
                        conditionSourceBestows[modEntry.mod.conditionid] =
                            (conditionSourceBestows[modEntry.mod.conditionid] or 0) + 1
                    end
                end
            end
        end)
    end


    if CharacterModifier.VisitMovementCarrierPassengers ~= nil then
        CharacterModifier.VisitMovementCarrierPassengers(self, function(targetToken, modifier)
            if not grabbedTargetIds[targetToken.id] then
                AccumulateCarriedCreature(
                    targetToken,
                    modifier:try_get("countsTowardGrabLimit", true),
                    modifier:try_get("useGrabMovementPenalty", true)
                )
            end
        end)
    end


    self._tmp_conditionExplanations = {}
	self._tmp_directConditions = {}
	for i,modifier in ipairs(result) do
        --note that bestowing is super sensitive to being late in the process if it's filtered.
        --it will get any modifiers added to this point.
		if modifier.mod:CanBestowConditions() and modifier.mod:PassesFilter(self, modifier) then
			modifier.mod:BestowConditions(modifier, self, self._tmp_directConditions, self._tmp_conditionExplanations)
		end
	end

	-- Merge conditions bestowed by condition targets' modifiers onto this creature (the caster).
	for condid, stacks in pairs(conditionSourceBestows) do
		local immunities = self:GetConditionImmunities()
		if not immunities[condid] then
			self._tmp_directConditions[condid] = (self._tmp_directConditions[condid] or 0) + stacks
		end
	end

	for k,v in pairs(self._tmp_directConditions) do
		conditions[k] = (conditions[k] or 0) + v
	end

	--inflicted conditions are attached directly to the creature, calculate them here.
	if self:has_key("inflictedConditions") then
		for k,v in pairs(self.inflictedConditions) do
			conditions[k] = (conditions[k] or 0) + (v.stacks or 1)

            if v.riders ~= nil then
                local ridersTable = GetTableCached(CharacterCondition.ridersTableName)
                for _,riderid in ipairs(v.riders) do
                    local riderInfo = ridersTable[riderid]
                    if riderInfo ~= nil then
                        for i,mod in ipairs(riderInfo.modifiers) do
                            result[#result+1] = {
                                mod = mod,
                                --Carried so the roll dialog can name the inflicting ability.
                                sourceDescription = v.sourceDescription,
                            }
                        end
                    end
                end
            end
		end
	end

	--we have a table of conditions based on ongoing effects, add any of their modifiers.
	local conditionsTable = GetTableCached(CharacterCondition.tableName)
	for k,nstacks in pairs(conditions) do
		local conditionInfo = conditionsTable[k]
        if conditionInfo ~= nil then
            conditionInfo:EnsureDomains()
            for _,mod in ipairs(conditionInfo.modifiers) do
                result[#result+1] = {
                    mod = mod,
                    stacks = nstacks,
                }
            end
        end
	end

    --mark these all as being temporal modifiers.
    for i=startIndex,#result do
        result[i].temporal = true
    end
end


local ComputeAttribute --forward declaration: defined below.

--given the name of an attribute and its base value, calculates all modifiers and provides a final value.
function creature:CalculateAttribute(attributeName, baseValue, mods)

	local cache = nil
	local key = nil

	g_cc.NoteRead(self)

	if mods == nil then
        if not rawget(self, "_tmp_calculatingActiveModifiers") then
            --if we aren't already calculating modifiers, then we can get the modifiers early, here.
            mods = self:GetActiveModifiers()
        end


		cache = rawget(self, "_tmp_attr")
		key = string.format("%s-%s", attributeName, tostring(baseValue))
		if cache ~= nil and cache.nupdate == dmhub.ngameupdate then
			if cache[key] ~= nil then
				return cache[key]
			end
		else
			cache = {nupdate = dmhub.ngameupdate}
			self._tmp_attr = cache
		end

		--the value is cached as long as the modifiers are, so what computing it reads
		--joins this creature's cache key.
		return g_cc.Scoped(self, ComputeAttribute, self, attributeName, baseValue, mods, cache, key)
	end

	return ComputeAttribute(self, attributeName, baseValue, mods, cache, key)
end

ComputeAttribute = function(self, attributeName, baseValue, mods, cache, key)
	if baseValue == nil then
		baseValue = 0
	end

	local attributesCalculating = self:try_get("_tmp_attributesCalculating")
	if attributesCalculating == nil then
		self._tmp_attributesCalculating = {}
		attributesCalculating = self._tmp_attributesCalculating
	end

	if attributesCalculating[attributeName] ~= nil then
        --recursion protection.
        return attributesCalculating[attributeName]
	end

	attributesCalculating[attributeName] = baseValue

	local result = baseValue

	if mods == nil then
		mods = self:GetActiveModifiers()
	end

	mods = CharacterModifier.FilterAttributeModifiersByKeyword(self, mods, attributeName)

	--if a modifier throws we must still clear the recursion guard, or every future
	--calculation of this attribute returns the partial value latched here.
	local ok, err = pcall(function()
		for i,mod in ipairs(mods) do
			result = mod.mod:Modify(mod, self, attributeName, result)
			attributesCalculating[attributeName] = result
		end
	end)

	attributesCalculating[attributeName] = nil

	if not ok then
		error(err, 0)
	end
	if cache ~= nil then
		if rawget(self, "_tmp_calculatingActiveModifiers") then
			--we're in the middle of calculating active modifiers, don't cache this since it will not be completely accurate.
			return result
		end

		--cache and key are assigned together in the mods == nil branch above.
		---@cast key -nil
		cache[key] = result
		if g_cc.verify then
			--what verification needs to recompute this entry.
			local args = rawget(cache, "__args")
			if args == nil then
				args = {}
				cache.__args = args
			end
			args[key] = { attributeName, baseValue }
		end
	end

	return result
end

--given the name of an attribute and its base value, calculate a list of entries describing modifications made along the way.
--will return entries in the form { key = "Ring of Protection", value = "+1", previous = 12, current = 13, temporal = false }
function creature:DescribeModifications(attributeName, baseValue)
	local attributesCalculating = self:try_get("_tmp_attributesCalculatingModifications")
	if attributesCalculating == nil then
		self._tmp_attributesCalculatingModifications = {}
		attributesCalculating = self._tmp_attributesCalculatingModifications
	end

	local result = {}
	if attributesCalculating[attributeName] ~= nil then
		--recursion protection.
		return attributesCalculating[attributeName]
	end

	attributesCalculating[attributeName] = result

	local currentValue = baseValue
	local mods = self:GetActiveModifiers()
	mods = CharacterModifier.FilterAttributeModifiersByKeyword(self, mods, attributeName)
	for i,mod in ipairs(mods) do
		local item = mod.mod:DescribeModification(self, attributeName, currentValue)

		local prevValue = currentValue
		currentValue = mod.mod:Modify(mod, self, attributeName, currentValue)


		if item then
            item = table.shallow_copy(item)
            item.mod = mod.mod
            item.previous = prevValue
            item.current = currentValue
            if mod.temporal then
                item.temporal = true
            end
			result[#result+1] = item
		end
		

		if item then
			if prevValue == currentValue then
				item.unchanged = true
			elseif prevValue > currentValue then
				item.debuff = true
			end
		end

		attributesCalculating[attributeName] = currentValue
	end

	attributesCalculating[attributeName] = nil

	return result
end

function creature:DescribeResourceModifications(resourceid)
    local result = {}
    local resources = {}
	local mods = self:GetActiveModifiers()
	for i,mod in ipairs(mods) do
        local before = resources[resourceid] or 0
		mod.mod:GetNamedResources(mod, self, resources)
        local after = resources[resourceid] or 0
        if before ~= after then
            local entry = {
                key = mod.mod.name,
                value = after - before,
                mod = mod.mod,
                previous = before,
                current = after,
            }

            result[#result+1] = entry
        end
    end

    return result
end

--how high priority this creature is for purposes of determining primary token.
function creature.PrimaryTokenRank(self)
	return 0
end


--function called from dmhub to return a ranking as to how
--likely this token is to be a player's primary token.
dmhub.RankPrimaryToken = function(creature)
	if creature == nil then
		return -1000
	end
	return creature:PrimaryTokenRank()
end

--returns a list of damage roll modifiers in the format { mod = (Modifier), hint = (hint), context = (Modifier with context) }
function creature:GetDamageRollModifiers(attack, target, hitOptions)
	local damageRoll
	
	if attack ~= nil then
		damageRoll = attack:DescribeDamageRoll()
	else
		damageRoll = hitOptions.roll
	end

	local mods = shallow_copy_list(self:GetActiveModifiers())

	if attack ~= nil and attack:try_get("modifiers") then
		for i,mod in ipairs(attack.modifiers) do
			mods[#mods+1] = {
				mod = mod
			}
		end
	end

	local targetCreature = nil
	if target ~= nil then
		targetCreature = target.properties
	end

	local result = {}
	for i,mod in ipairs(mods) do

		local modInfo = mod.mod:DescribeModifyDamageRoll(mod, self, attack, targetCreature, hitOptions)

		if modInfo ~= nil then
			if hitOptions ~= nil and hitOptions.symbols ~= nil then
				modInfo.modifier:InstallSymbolsFromContext(hitOptions.symbols)
			end

			--add in the hint for this.
			modInfo.hint = modInfo.modifier:ShouldApplyDamageModifier(mod, self, attack, target, hitOptions)
			if modInfo.hint ~= nil then
				result[#result+1] = modInfo
			end
		end
	end

	if targetCreature ~= nil then
		local targetModifiers = target.properties:GetModifiersForDamageAgainstUs(self, attack)
		for i,mod in ipairs(targetModifiers) do
			result[#result+1] = mod
		end
	end

	return result
end

function creature:GetModifiersForDamageAgainstUs(attacker, attack)

	local result = {}

	local ourToken = dmhub.LookupToken(self)
	local attackerToken = dmhub.LookupToken(attacker)

	local modifiers = self:GetActiveModifiers()
	for i,mod in ipairs(modifiers) do
		local m = mod.mod:DescribeModifyDamageAgainstUs(mod, self, attacker, attack)
		if m ~= nil then
			m.hint = { result = true, justification = {} }
			result[#result+1] = m
		end
	end
	
	return result

end

--returns a list of { modifier = (CharacterModifier), context = (mod context), modFromTarget = true, hint = { result = true/false, justification = {string} }
function creature:GetModifiersForAttackAgainstUs(attacker, attack)

	local result = {}

	local ourToken = dmhub.LookupToken(self)
	local attackerToken = dmhub.LookupToken(attacker)

	if attack ~= nil and attack:IsRanged(attackerToken, ourToken) then


		local coverAmount = "none"
		local coverTooltip = "The amount of cover the target has affects chance to hit."

		if ourToken ~= nil and attackerToken ~= nil then
			local coverInfo = dmhub.GetCoverInfo(attackerToken, ourToken, attackerToken.properties:GetPierceWalls())
			if coverInfo ~= nil then
				if coverInfo.cover == 1 then
					coverTooltip = string.format("%s\n<color=#ffaaaaff>There is a %s in the way, providing the target Half Cover.", coverTooltip, coverInfo.description)
					coverAmount = "half"
				elseif coverInfo.cover == 2 then
					coverAmount = "threequarters"
					coverTooltip = string.format("%s\n<color=#ffaaaaff>There is a %s in the way, providing the target Three Quarters Cover.", coverTooltip, coverInfo.description)
				else
					coverAmount = "fullcover"
					coverTooltip = string.format("%s\n<color=#ffaaaaff>There is a %s in the way, providing the target Full Cover.", coverTooltip, coverInfo.description)
				end
			else
					coverTooltip = string.format("%s\n<color=#aaffaaff>You have a clear shot at the target.", coverTooltip)
			end
		end

		--ranged attacks have to account for cover.
		result[#result+1] = {
			text = "Cover",
			tooltip = coverTooltip,
			modifierOptions = {
				{
					id = "none",
					text = "No Cover",
					mod = CharacterModifier.StandardModifiers.RangedAttackNoCover,
				},
				{
					id = "half",
					text = "Half Cover",
					mod = CharacterModifier.StandardModifiers.RangedAttackHalfCover,
				},
				{
					id = "threequarters",
					text = "Three Quarters Cover",
					mod = CharacterModifier.StandardModifiers.RangedAttackThreeQuartersCover,
				},
				{
					id = "fullcover",
					text = "Full Cover",
					mod = CharacterModifier.StandardModifiers.RangedAttackThreeQuartersCover,
					disableRoll = "Attacks cannot be made against targets with Full Cover.",
				},
			},
			hint = {
				result = coverAmount,
				justification = {"Choose the amount of cover you have."},
			},
		}
	end


	local modifiers = self:GetActiveModifiers()
	for i,mod in ipairs(modifiers) do
		local m = mod.mod:DescribeModifyAttackAgainstUs(mod, self, attacker, attack)
		if m ~= nil then
			m.hint = { result = true, justification = {} }
			result[#result+1] = m
		end
	end
	
	return result
end

--returns a list of { modifier = (CharacterModifier), context = (ModContext), hint = { result = true/false, justification = {string} }
function creature:GetModifiersForD20Roll(rollType, options)
	options = options or {}
	if options.proficient == nil then
		options.proficient = false
	end
	local result = {}
	local modifiers = self:GetActiveModifiers()

	--Adds in any modifiers targeting this specific roll
	if options.forcedmodifiers ~= nil then
		for i,mod in ipairs(options.forcedmodifiers) do
			modifiers[#modifiers+1] = {mod = mod}
		end		
	end

	for i,mod in ipairs(modifiers) do
		local m = mod.mod:DescribeModifyD20Roll(mod, self, rollType, options) 
		if m ~= nil then
			m.hint = m.modifier:ShouldApplyD20Modifier(mod, self, rollType, options)
			result[#result+1] = m
		end
	end

	return result
end

function creature:ApplyModifiersToD20Roll(rollType, rollStr, options)
	local modifiers = self:GetActiveModifiers()
	for i,mod in ipairs(modifiers) do
		rollStr = mod.mod:ModifyD20RollDefaultBehavior(mod, self, rollType, rollStr, options)
	end
	return rollStr
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMCreature.lua:2010
function creature:IsDeadOrDying()
	return self:IsDown()
end
--]==]

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMCreature.lua:2015
function creature:IsDying()
	return false
end
--]==]

function creature:IsDead()
	return false
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMCreature.lua:2041
function monster:IsDead()
    return self:CurrentHitpoints() <= 0
end
--]==]

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMCreature.lua:2036
function character:IsDead()
    return self:CurrentHitpoints() <= self:MaxHitpoints()/2
end
--]==]

function creature:IsUnconsciousButStable()
	return self:CurrentHitpoints() <= 0 and self:GetNumDeathSavingThrowSuccesses() >= 3
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMCreature.lua:2031
function creature:IsDown()
	return self:IsDead()
end
--]==]

function creature:IsDownCached()
    return self:try_get("_tmp_down", false)
end

--Not everyone dies at 0 Stamina: heroes and retainers die at minus their
--BloodiedThreshold. Deal enough to reach this creature's own kill threshold,
--or a healthy one ends up merely dying instead of dead.
function creature:Destroy(note)
    if self.minion then
        --Minions die at 0, so one member's share of the pool is enough.
        self:TakeDamage(self:SingleMinionMaxStamina(), note, {doesNotTrigger = true})
        return
    end

    --math.max keeps this at least as lethal as the old max-Stamina version.
    local needed = self:CurrentHitpoints() + self:TemporaryHitpoints() - self:KillThresholdStamina()
    self:TakeDamage(math.max(needed, self:MaxHitpoints()), note, {doesNotTrigger = true})
end

function creature:ProficiencyBonus()
	return GameSystem.CalculateProficiencyBonus(self, GameSystem.Proficient())
end

local g_resourcesRecursion = false

function creature:InvalidateResources()
    self._tmp_resources = nil
    self._tmp_resourcesUpdate = nil
end

--gets a table with {resource_id -> quantity} mapping of maximum resources the creature has.
--- @return table<string, number>
function creature:GetResources()


    local cached = self:try_get("_tmp_resources")
    if cached ~= nil and self:try_get("_tmp_resourcesUpdate") == dmhub.ngameupdate then
        return cached
    end

	local result = GameSystem.BaseCreatureResources(self)

	if g_resourcesRecursion then
		return result
	end

	local spellLevel = self:SpellLevel()
	if (spellLevel or 0) > 0 then
		local slots = GameSystem.spellSlotsTable[spellLevel] or GameSystem.spellSlotsTable[#GameSystem.spellSlotsTable]
		for i,quantity in ipairs(slots) do
			local resourceid = CharacterResource.spellSlotIds[i]
			if resourceid ~= nil then
				result[resourceid] = quantity
			end
		end
	end

	self:FillHitDice(result)

	g_resourcesRecursion = true
	local modifiers = self:GetActiveModifiers()
	g_resourcesRecursion = false
	for i,mod in ipairs(modifiers) do
		mod.mod:GetNamedResources(mod, self, result)
	end

    local resourcesTable = GetTableCached(CharacterResource.tableName)

	for key,resource in pairs(self:try_get("resources", {})) do
		if resource.unbounded ~= 0 then
            local resourceEntry = resourcesTable[key]
            local ignore = false
            if resourceEntry ~= nil and resourceEntry.clearOutsideOfCombat then
                local q = dmhub.initiativeQueue
                if q == nil or q.hidden or q.guid ~= resource.combatid then
                    ignore = true
                end
            end
            
            if not ignore then
			    result[key] = (result[key] or 0) + resource.unbounded
            end
		end
	end

	for key,resource in pairs(result) do
		if CharacterResource.resourceToRefreshType[key] == "global" then
			local t = self:GetResourceTable("global")
			local entry = t[key]
			if entry ~= nil then
				result[key] = result[key] + entry.unbounded
			end
		end
	end

    self._tmp_resources = result
    self._tmp_resourcesUpdate = dmhub.ngameupdate
	return result
end

function creature:GetUnboundedResourceQuantity(resourceid)
	local resources = self:try_get("resources", {})
	local entry = resources[resourceid]
	if entry ~= nil and entry.unbounded > 0 then
        local resourcesTable = GetTableCached(CharacterResource.tableName) or {}
        local resourceEntry = resourcesTable[resourceid]
        if resourceEntry == nil then
            return 0
        end

        if resourceEntry.clearOutsideOfCombat then
            local q = dmhub.initiativeQueue
            if q == nil or q.hidden or q.guid ~= entry.combatid then
                return 0
            end
        end

		return entry.unbounded
	end
	
	return 0
end

--Conditions that end the moment their creature teleports.
local g_conditionsEndedByTeleport = {
    "2989a051-204f-442e-967d-edafc2dd5e43", --Restrained
    "70504ebe-3899-41d3-9f60-74b52ce35e39", --Grabbed
}

--- End Restrained and Grabbed on a creature that is teleporting, right away.
--- The conditions' own "teleport" triggers do the same, but triggers wait until
--- every active cast completes, so an ability that teleports a creature and then
--- moves it (Heart of the Beast's shift) found it still restrained (N3HC9WCA).
--- Covers a condition inflicted directly and one carried by an ongoing effect.
function creature:EndConditionsEndedByTeleport()
    local inflicted = self:try_get("inflictedConditions")
    local ongoingEffectsTable = dmhub.GetTable("characterOngoingEffects") or {}

    local condids = {}
    local effectSeqs = {}
    for _,condid in ipairs(g_conditionsEndedByTeleport) do
        if inflicted ~= nil and inflicted[condid] ~= nil then
            condids[#condids+1] = condid
        end
    end
    for _,effect in ipairs(self:ActiveOngoingEffects(true)) do
        local effectInfo = ongoingEffectsTable[effect.ongoingEffectid]
        local effectCondition = effectInfo ~= nil and effectInfo:try_get("condition", "none") or "none"
        if table.contains(g_conditionsEndedByTeleport, effectCondition) then
            effectSeqs[#effectSeqs+1] = effect.seq
        end
    end

    if #condids == 0 and #effectSeqs == 0 then
        return
    end

    local token = dmhub.LookupToken(self)
    if token == nil then
        return
    end

    token:ModifyProperties{
        description = "Teleport ends conditions",
        execute = function()
            for _,condid in ipairs(condids) do
                self:InflictCondition(condid, {purge = true})
            end
            for _,seq in ipairs(effectSeqs) do
                self:RemoveOngoingEffectBySeq(seq)
            end
        end,
    }
end

--called by dmhub when a creature teleports.
function creature:OnTeleport(path)
	if self:try_get("_tmp_suppressTeleportEvent") then
		return
	end

    self:EndConditionsEndedByTeleport()

    if path ~= nil and path.origin ~= nil then
        self:RecordTeleportOrigin(path.origin)
    end

    if path ~= nil and self:IsTeleportMove(path) then
        self:HandleTeleportMove(path)
    end

    local eventArgs = {}
    if path ~= nil then
        local ourToken = dmhub.LookupToken(self)
        local tokenSize = 1
        if ourToken ~= nil then
            tokenSize = ourToken.tileSize
        end
        eventArgs.path = PathMoved.new{
            path = path,
            size = tokenSize,
        }
    end

	self:DispatchEvent("teleport", eventArgs)

    if path ~= nil and path.origin ~= nil and path.destination ~= nil then
        self:DispatchEnterWithinRange({ path.origin, path.destination }, { teleport = true })
    end
end

--Where each creature's latest teleport started, keyed by charid: {x, y, floor, size, turnId,
--time}. Plain numbers, so the synced copy holds no userdata to re-diff on every upload.
--Not a _tmp_ field, because the engine wipes those whenever it rebuilds the aura index.
--time is dmhub.serverTime, so it compares with a record synced from another client.
local g_teleportOrigins = {}

--Out of combat a departure point stays meaningful for this many seconds.
local g_teleportOriginLifetime = 300

local function MakeTeleportOriginRecord(creatureProps, originLoc)
    local tok = dmhub.LookupToken(creatureProps)
    local q = dmhub.initiativeQueue
    return {
        x = originLoc.x,
        y = originLoc.y,
        floor = originLoc.floor,
        size = tok ~= nil and tok.tileSize or 1,
        turnId = (q ~= nil and not q.hidden) and q:GetTurnId() or nil,
        time = dmhub.serverTime,
    }
end

--- Remembers where this creature's latest teleport started, so effects that care about the
--- departure square (Trail of Cinders' passenger, Burning Ash) can measure from it after the
--- creature has already arrived. Kept on this client; a teleport made as movement is also
--- synced (teleportMoveOrigin), so the controller's client can read it when its trigger runs there.
--- @param originLoc Loc
function creature:RecordTeleportOrigin(originLoc)
    local charid = dmhub.LookupTokenId(self)
    if charid ~= nil then
        g_teleportOrigins[charid] = MakeTeleportOriginRecord(self, originLoc)
    end
end

--- The newer of this client's record and the synced one, if it is still current: in combat
--- it lasts until the turn changes, so an old departure point never feeds a later Burning Ash.
--- @return nil|{x: number, y: number, floor: number, size: number, turnId: any, time: number}
function creature:CurrentTeleportOriginRecord()
    local charid = dmhub.LookupTokenId(self)
    local record = charid ~= nil and g_teleportOrigins[charid] or nil
    local synced = self:try_get("teleportMoveOrigin")
    if type(synced) == "table" and synced.x ~= nil and (record == nil or (synced.time or 0) > (record.time or 0)) then
        record = synced
    end
    if record == nil or record.x == nil then
        return nil
    end

    local q = dmhub.initiativeQueue
    if record.turnId ~= nil then
        if q == nil or q.hidden or q:GetTurnId() ~= record.turnId then
            return nil
        end
    elseif dmhub.serverTime - (record.time or 0) > g_teleportOriginLifetime then
        return nil
    end
    return record
end

--- The footprint (one Loc per occupied square) this creature occupied before its latest
--- teleport, or nil if there is none still current.
--- @return nil|Loc[]
function creature:TeleportOriginFootprint()
    local record = self:CurrentTeleportOriginRecord()
    if record == nil then
        return nil
    end

    --core.Loc takes no floor of its own; WithDifferentFloor sets it.
    local origin = core.Loc{ x = record.x, y = record.y }:WithDifferentFloor(record.floor)
    local result = {}
    local size = math.max(1, record.size or 1)
    for i=0,size-1 do
        for j=0,size-1 do
            result[#result+1] = origin:dir(i, j)
        end
    end
    return result
end

--- Distance in squares from another creature's space to the space this creature teleported
--- away from. 1 means the other creature was adjacent to the departure point. Returns 999
--- when there is no recorded teleport or the other creature is this creature.
--- @param other creature
--- @return number
function creature:DistanceToTeleportOrigin(other)
    local footprint = self:TeleportOriginFootprint()
    local otherToken = other ~= nil and dmhub.LookupToken(other) or nil
    if footprint == nil or otherToken == nil or otherToken.properties == self then
        return 999
    end

    local best = 999
    for _,otherLoc in ipairs(otherToken.locsOccupying) do
        for _,originLoc in ipairs(footprint) do
            if otherLoc.floor == originLoc.floor then
                best = math.min(best, originLoc:DistanceInTiles(otherLoc))
            end
        end
    end
    return best
end

--- A teleport that is the creature's own movement: a Ctrl-drag by a player or a directorless
--- game's player host of a creature that can teleport, or anyone's drag of a creature in the
--- Teleport movement mode (the engine sets path.teleportAsMovement; never for the Director's
--- Ctrl-drag), or a relocate flagged "Teleport Counts as Movement".
--- @param path LuaPath
--- @return boolean
function creature:IsTeleportMove(path)
    if path.teleportAsMovement then
        return true
    end
    return self:try_get("_tmp_teleportCountsAsMovement") == true
end

--- Resolve a creature teleporting as its own movement (Cinder Step, an innate teleport speed):
--- spend movement equal to the teleport distance, sync the departure point and fire the
--- "teleportmove" trigger. An ability flagged "Teleport Counts as Movement" always pays:
--- using the ability is the rules action.
--- @param path LuaPath
function creature:HandleTeleportMove(path)
    if path.origin == nil or path.destination == nil then
        return
    end

    local fromAbility = self:try_get("_tmp_teleportCountsAsMovement") and true or false

    local token = dmhub.LookupToken(self)
    if token == nil then
        return
    end

    self:RecordTeleportOrigin(path.origin)

    local distance = creature.TeleportPathDistance(path)
    --A relocate cast marks itself free movement; one flagged "Teleport Counts as Movement" still pays.
    local paysForMovement = fromAbility or not self:try_get("_tmp_freeMovement")
    local charge = distance > 0 and self:IsOurTurn() and paysForMovement
    local syncedOrigin = MakeTeleportOriginRecord(self, path.origin)
    token:ModifyProperties{
        description = "Move Cost",
        execute = function()
            --Synced so a trigger relayed to the controller's client can read it there.
            self.teleportMoveOrigin = syncedOrigin
            if charge then
                self.moveDistance = self:DistanceMovedThisTurn() + distance
                self.moveDistanceRoundId = dmhub.initiativeQueue:GetTurnId()
            end
        end,
    }

    self:DispatchEvent("teleportmove", {
        path = PathMoved.new{
            path = path,
            size = token.tileSize,
        },
    })
end

--- Squares a teleport path covers: the largest single dimension, so a straight climb is
--- charged for its height. Matches the "Teleport: N squares" line in the movement tooltip.
--- @param path LuaPath
--- @return number
function creature.TeleportPathDistance(path)
    local distance = path.origin:DistanceInTiles(path.destination)
    local altitudeDelta = math.abs((path.destination.altitude or 0) - (path.origin.altitude or 0))
    return math.max(distance, altitudeDelta)
end

--Teleport opportunity-attack support. A teleport places the token directly at its
--destination without running OnMove's stepped leaveadjacent dispatch, so teleporting
--out of reach never provokes. These helpers let a creature carrying the "Opportunity
--Attack On Any Movement" custom attribute make an opportunity attack when an enemy
--teleports away from it: capture the flagged enemies adjacent to the origin BEFORE
--the teleport (CaptureTeleportOpportunityAttackers), then dispatch leaveadjacent to
--any no longer adjacent AFTER it (DispatchTeleportOpportunityAttacks). Both are cheap
--no-ops when nobody nearby carries the attribute (result stays nil / observers nil).
--Call the pair around any Lua-level teleport that should provoke.
function creature:CaptureTeleportOpportunityAttackers(originLoc)
    local ourToken = dmhub.LookupToken(self)
    if ourToken == nil or originLoc == nil then
        return nil
    end
    local ourCharid = dmhub.LookupTokenId(self)
    local result = nil
    for _,tok in ipairs(dmhub.allTokens) do
        if tok.valid and tok.charid ~= ourCharid then
            local p = tok.properties
            if p:CalculateNamedCustomAttribute("Opportunity Attack On Any Movement") > 0
               and IsEnemyOf(tok, ourToken)
               and p._tmp_grabbedby ~= ourCharid
               and p:CanUseTriggeredAbilities()
               and p:CanMakeOpportunityAttacks()
               and p:CanOpportunityAttack(tok, ourToken)
               and tok.loc ~= nil
               and originLoc:DistanceInTiles(tok.loc) <= 1 then
                result = result or {}
                result[#result+1] = tok
            end
        end
    end
    return result
end

function creature:DispatchTeleportOpportunityAttacks(observers)
    if observers == nil then
        return
    end
    local ourToken = dmhub.LookupToken(self)
    if ourToken == nil then
        return
    end
    for _,tok in ipairs(observers) do
        --Mirror the OnMove dispatch checks so a teleport can't provoke an OA the
        --stepped path would suppress: no longer adjacent, not a friend, no bane on
        --the generic free strike ("you cannot have a bane on the attack"), and the
        --observer passes the opportunity-attack filter.
        if tok.valid
           and tok.loc ~= nil
           and ourToken.loc:DistanceInTiles(tok.loc) > 1
           and IsEnemyOf(tok, ourToken)
           and not tok.properties:HasBanesOnGenericFreeStrike(ourToken)
           and tok.properties:CanMakeOpportunityAttacks()
           and tok.properties:CanOpportunityAttack(tok, ourToken) then
            tok.properties:DispatchEvent("leaveadjacent", { movingcreature = self })
        end
    end
end

--Squares of height between two bodies: 0 when their heights overlap.
local function EnterRangeVerticalGap(aAltitude, aHeight, bAltitude, bHeight)
    return math.max(0, bAltitude - (aAltitude + aHeight - 1), aAltitude - (bAltitude + bHeight - 1))
end

--The "enterwithinrange" trigger: fires on a creature when another creature
--enters a square within N squares of it, where N is the trigger's subjectRange
--(blank = 1, i.e. "enters an adjacent square"). Called by OnMove for every
--path (willing, shifted, forced) and after every teleport with the squares the
--mover passed through, origin first. A creature that starts within N does not
--count; one that passes through and moves on does. The event goes straight to
--each observer with the mover as its subject and the N it was checked against,
--so the trigger gate (TriggeredAbility:Trigger) needs no distance of its own.
--Symbols: Left Entry Square (the mover ended somewhere other than the first
--square it entered within range), Forced, Teleport.
--- @param stepLocs Loc[]
--- @param options nil|{forced: nil|boolean, teleport: nil|boolean}
function creature:DispatchEnterWithinRange(stepLocs, options)
    if stepLocs == nil or #stepLocs < 2 then
        return
    end
    local ourToken = dmhub.LookupToken(self)
    if ourToken == nil then
        return
    end
    local ourCharid = ourToken.charid
    local ourHeight = math.max(1, ourToken.tileSize or 1)

    local locsAt = {}
    local function LocsAt(i)
        local result = locsAt[i]
        if result == nil then
            local ok, locs = pcall(function() return ourToken:LocsOccupyingWhenAt(stepLocs[i]) end)
            result = (ok and locs ~= nil and #locs > 0) and locs or { stepLocs[i] }
            locsAt[i] = result
        end
        return result
    end

    for _,tok in ipairs(dmhub.allTokens) do
        if tok.valid and tok.charid ~= ourCharid and tok.loc ~= nil then
            local observer = tok.properties
            local ranges = nil
            for _,entry in ipairs(observer:GetActiveModifiers()) do
                if entry.mod:HasTriggeredEvent(observer, "enterwithinrange", true) then
                    local formula = entry.mod.triggeredAbility:try_get("subjectRange", "")
                    local range = 1
                    if formula ~= nil and trim(tostring(formula)) ~= "" then
                        range = tonumber(ExecuteGoblinScript(formula, observer:LookupSymbol{}, 1, "Enter within range")) or 1
                    end
                    ranges = ranges or {}
                    ranges[range] = true
                end
            end

            if ranges ~= nil then
                local tokHeight = math.max(1, tok.tileSize or 1)
                local tokAltitude = tok.floorAltitude
                local distances = {}
                local function DistanceAt(i)
                    local d = distances[i]
                    if d == nil then
                        d = math.huge
                        local step = stepLocs[i]
                        for _,loc in ipairs(LocsAt(i)) do
                            if loc.floor == tok.loc.floor then
                                local ok, flat = pcall(function() return tok:Distance(loc) end)
                                if ok and flat ~= nil then
                                    local gap = EnterRangeVerticalGap(step.altitude or 0, ourHeight, tokAltitude, tokHeight)
                                    d = math.min(d, math.max(flat, gap * dmhub.unitsPerSquare) / dmhub.unitsPerSquare)
                                end
                            end
                        end
                        distances[i] = d
                    end
                    return d
                end

                for range,_ in pairs(ranges) do
                    if DistanceAt(1) > range then
                        for i = 2, #stepLocs do
                            if DistanceAt(i) <= range then
                                local entryLoc = stepLocs[i]
                                local finalLoc = stepLocs[#stepLocs]
                                observer:DispatchEvent("enterwithinrange", {
                                    subject = self,
                                    enterrange = range,
                                    leftentrysquare = not (entryLoc.x == finalLoc.x and entryLoc.y == finalLoc.y and entryLoc.floor == finalLoc.floor),
                                    forced = (options and options.forced) and true or false,
                                    teleport = (options and options.teleport) and true or false,
                                })
                                break
                            end
                        end
                    end
                end
            end
        end
    end
end

--Whether an effect on this creature forbids triggered actions (the "Cannot Use
--Triggered Abilities" custom attribute, set by e.g. the "Can't use triggered
--actions" ongoing effect). This covers triggered AND free triggered actions, as
--the Dazed/Surprised rules do. Consulted by every path that offers a creature a
--reaction: opportunity attacks (below), event-driven triggered abilities
--(CharacterModifier:TriggerEvent) and power-roll/casting triggers
--(PowerTableTriggers). Only abilities whose Action is Triggered Action or Free
--Triggered Action (ActivatedAbility:IsTriggeredAction) are suppressed; triggers
--with no action, mandatory triggers and hostile triggers are not actions the
--creature chooses to take, so they ignore it.
function creature:TriggeredActionsForbidden()
    return self:CalculateNamedCustomAttribute("Cannot Use Triggered Abilities") > 0
end

function creature:CanUseTriggeredAbilities()
    return (not self:IsDead()) and (not self:TriggeredActionsForbidden())
end

--Observer-side gate for opportunity attacks specifically. Deliberately narrower than
--CanUseTriggeredAbilities, which suppresses EVERY triggered action: a creature carrying
--the "Cannot Make Opportunity Attacks" custom attribute can still take other triggered
--actions, and can still take non-OA "moves or shifts away" reactions (the ogre's Swat
--the Fly, which listens on leaveadjacentorshift) -- it just cannot make an opportunity
--attack. Call this alongside CanUseTriggeredAbilities anywhere a leaveadjacent dispatch
--or an opportunity-attack preview is being decided.
function creature:CanMakeOpportunityAttacks()
    return self:CalculateNamedCustomAttribute("Cannot Make Opportunity Attacks") == 0
end

--- Whether this creature (the observer) may make an opportunity attack against the
--- creature leaving its reach. Every gate asks this one question -- the stepped move
--- path, teleports, and the HUD preview -- so they cannot drift apart. The base rule is
--- just the "Can Opportunity Attack" filter; game systems override this to add their own
--- requirements (Draw Steel adds line of effect).
--- @param observerToken CharacterToken this creature's own token
--- @param moverToken CharacterToken the creature leaving our reach
--- @return boolean
function creature:CanOpportunityAttack(observerToken, moverToken)
    if moverToken == nil or moverToken.properties == nil then
        return false
    end

    return self:TargetPassesFilter("opportunityattack", moverToken.properties)
        and self:CanUseAsTrigger(moverToken.properties)
end

CreatureFilter.Register{
    id = "opportunityattack",
    text = "Can Opportunity Attack",
    description = "This filter controls whether a creature can make an opportunity attack against a target. If any of the filters are false, opportunity attacks cannot be made.",
}

CreatureFilter.Register{
    id = "triggersource",
    text = "Can Use As Trigger",
    description = "This filter controls which creatures this creature can use as the trigger for its triggered actions and opportunity attacks. If any of the filters are false for a creature, a triggered action that creature set off is not offered.",
}

--- Whether this creature may take a triggered action that sourceCreature set off. Filter
--- modifiers under "triggersource" bar particular creatures, e.g. Locratix's Flighty:
--- "that enemy can't use Locratix as the trigger for any of their triggered actions",
--- written as the filter Target != ConditionCaster("Flighty").
--- @param sourceCreature nil|creature the creature whose action set the trigger off
--- @return boolean
function creature:CanUseAsTrigger(sourceCreature)
    if sourceCreature == nil or sourceCreature == self then
        return true
    end
    return (self:TargetPassesFilter("triggersource", sourceCreature))
end

creature._tmp_triggeredOpportunityAttacks = 0

--- True for the empty path the engine hands OnMove for every token on the map whenever it
--- recalculates heights (a ground change, a script placing a token): nobody actually moved.
--- @param path LuaPath|nil
--- @return boolean
function creature.IsPhantomMove(path)
    --a path that involves a mount (getting on, getting off or riding) counts even with no steps
    if path == nil or path.numSteps ~= 0 or path.cost ~= 0 or path.forced or path.mount
        or (path.fallDistance or 0) ~= 0 then
        return false
    end
    --a 0-step path that ends on another square or at another height is still a real move
    --(a creature carried along, or lifted straight up)
    local origin, destination = path.origin, path.destination
    return origin ~= nil and destination ~= nil and origin:Equals(destination)
end

--called by dmhub when the creature moves.
function creature:OnMove(path)

    --Nobody moved, so skip it: "the target moves" triggers such as Overwatch would fire for every creature.
    if creature.IsPhantomMove(path) then
        return
    end

    local ourToken = dmhub.LookupToken(self)
    if ourToken == nil then
        return
    end

    local aiActivityId = creature.GetTokenAIActivity(ourToken.charid)
    local function MovementEventInfo(info)
        if aiActivityId ~= nil and aiActivityId ~= false then
            info.aiActivityId = aiActivityId
        end
        return info
    end

	self:DispatchEvent("move", MovementEventInfo{
        path = PathMoved.new{
            path = path,
            size = ourToken.tileSize,
            --Read now: Moved charges this path to moveDistance before any trigger resolves.
            movedBefore = self:DistanceMovedThisTurn(),
        }
    })

    --Aura triggers marked "Forced Movement Only" ("force moved into or within the area").
    --Hooked here rather than on the forced-movement ability path because this is the one
    --place EVERY kind of movement arrives: a Director ALT-dragging a token is forced
    --movement that casts no ability at all. path.forced is the engine's own verdict
    --(an ALT-drag reports forced=true, movementType="pushed").
    if path.forced then
        Aura.FireForcedMovementTriggersForPath(self, ourToken, path)
    end

    --floorAltitude

    -- Forced movement no longer short-circuits the per-step processing -- we
    -- still want to fire `movethrough` events for triggers like Beastheart's
    -- Pushover Trample (which listens for an enemy being pushed through the
    -- beastheart's space). We DO treat forced movement as OA-immune, so the
    -- leaveadjacent / opportunity-attack dispatch loop below skips itself.
    local moverImmuneToOpportunityAttacks = self:CalculateNamedCustomAttribute("Immunity from Opportunity Attack") > 0
    local immuneFromOpportunityAttacks = path.forced or path.shifting or moverImmuneToOpportunityAttacks

    --Shifting suppresses opportunity attacks, but NOT abilities that trigger on a
    --creature "moving or shifting away" (the ogre's Swat the Fly) -- those are
    --triggered actions, not opportunity attacks, so a shift still counts as
    --departing. They listen on the separate `leaveadjacentorshift` event
    --dispatched below, gated identically except for the shift allowance. Forced
    --movement and OA immunity still suppress them.
    local immuneFromDeparture = path.forced or moverImmuneToOpportunityAttacks

    --"Willingly moves away" for the mover-side `departadjacent` dispatch below
    --(the goblin Cunning trait). Deliberately NOT gated by
    --moverImmuneToOpportunityAttacks: a trait that both grants OA immunity and
    --grants a parting attack would otherwise suppress its own second half.
    --Forced movement and shifting are not willing, so they do not count.
    local willingDeparture = (not path.forced) and (not path.shifting)

    local ourTileSize = ourToken.tileSize


    local allTokens = dmhub.allTokens
    local steps = path.steps

    --first we find the bounds of the move. This way we can easily filter tokens that
    --are nowhere near adjacent to it.
    local minx, miny, maxx, maxy
    for _,step in ipairs(steps) do
        local x = step.x
        local y = step.y
        minx = (minx == nil) and x or math.min(minx, x)
        miny = (miny == nil) and y or math.min(miny, y)
        maxx = (maxx == nil) and x or math.max(maxx, x)
        maxy = (maxy == nil) and y or math.max(maxy, y)
    end

    --filter down allTokens to a list of tokens that we move through the adjacent squares of.
    local allTokensFiltered = {}

    local occupyingLocationMap = {}
    local adjacentLocationMap = {}
    local altitudeMap = {}
    local tileSizeMap = {}
    for i,otherToken in ipairs(allTokens) do
        local otherTokenTileSize = otherToken.tileSize
        local otherTokenAltitude = otherToken.floorAltitude

        local adj = otherToken.properties:AdjacentLocations()

        local moveNextTo = false

        for _,a in ipairs(adj) do
            if a.x >= minx and a.x <= maxx + (ourTileSize - 1) and a.y >= miny and a.y <= maxy + (ourTileSize - 1) then
                for _,step in ipairs(steps) do
                    if a.x >= step.x and a.x < step.x + ourTileSize and a.y >= step.y and a.y < step.y + ourTileSize and a.floor == step.floor and (step.altitude + ourTileSize) >= otherTokenAltitude and step.altitude <= (otherTokenAltitude + otherTokenTileSize) then
                        moveNextTo = true
                        break
                    end
                end
                if moveNextTo then
                    break
                end
            end
        end


        if moveNextTo then
            allTokensFiltered[#allTokensFiltered+1] = otherToken
            local occupying = otherToken.locsOccupying
            occupyingLocationMap[#allTokensFiltered] = occupying
            altitudeMap[#allTokensFiltered] = otherTokenAltitude
            tileSizeMap[#allTokensFiltered] = otherTokenTileSize
            --adj is the creature's cached array (AdjacentLocations): extend a
            --copy, or every move check grows the cache.
            local adjAndOccupied = table.shallow_copy(adj)
            for _,loc in ipairs(occupying) do
                adjAndOccupied[#adjAndOccupied+1] = loc
            end

            adjacentLocationMap[#allTokensFiltered] = adjAndOccupied
        end
    end

    allTokens = allTokensFiltered

    local ourCharid = dmhub.LookupTokenId(self)

    local previousAdjacent = {}

    --The altitude at the previous step, i.e. the square a creature is leaving
    --FROM when adjacency is lost. Used by the opportunity-attack reach gate
    --below so vertical departures are judged from where the mover was still in
    --reach, not from its (already out-of-reach) destination altitude.
    local previousStepAltitude = nil

    --Create temp table of creatures we move through
    if not rawget(self, "_tmp_movedThroughTokens") or self:try_get("_tmp_movedThroughRoundId") ~= (dmhub.initiativeQueue and dmhub.initiativeQueue:GetRoundId() or "") then
        self._tmp_movedThroughTokens = {}
        self._tmp_movedThroughRoundId = dmhub.initiativeQueue and dmhub.initiativeQueue:GetRoundId() or ""
    end
    
    local movedThroughTokens = rawget(self, "_tmp_movedThroughTokens")

    -- Tracks whether we've fired "movethrough" yet during THIS move (this single
    -- OnMove call), as opposed to movedThroughTokens above which dedupes per
    -- creature across the whole round. Local to this call, never persisted, so
    -- it resets on every new move -- lets a trigger's conditionFormula check
    -- "First" to fire only for the first creature moved through per move,
    -- without needing a turn-scoped usage charge that would block later moves.
    local firedMoveThroughThisMove = false

    -- Reaping Scythe (Beastheart deinonychus L10): totally inert unless the mover carries the
    -- "Reaping Scythe Damage" custom attribute (> 0 only while rampaging under an L10 beastheart,
    -- set entirely in data via a filterCondition'd attribute modifier whose value is the mover's
    -- Might). When active, the FIRST enemy the mover becomes newly adjacent to (or enters the
    -- space of) each turn takes that much damage. Not on forced movement ("the deinonychus moves").
    local reapDamage = self:CalculateNamedCustomAttribute("Reaping Scythe Damage")
    local reapingActive = reapDamage > 0 and (not path.forced)
    if reapingActive then
        local reapTurnId = dmhub.initiativeQueue and dmhub.initiativeQueue:GetTurnId() or ""
        if self:try_get("_tmp_reapingScytheTurnId") ~= reapTurnId then
            self._tmp_reapingScytheTurnId = reapTurnId
            self._tmp_reapingScytheDealt = false
        end
    end

    for i,step in ipairs(steps) do
        local adjacentTokens = {}
        local locs = ourToken:LocsOccupyingWhenAt(step)

        for j,otherToken in ipairs(allTokens) do
            local grabbedBy = otherToken.properties._tmp_grabbedby == ourCharid

            if not grabbedBy then

                --see if we move through a token.
                if otherToken.charid ~= ourToken.charid then
					--make sure that we're not still overlapping this token
                    local overlapping = false
                    local occupying = occupyingLocationMap[j]
                    for _,adjLoc in ipairs(occupying) do
                        for _,loc in ipairs(locs) do
                            if adjLoc.x == loc.x and adjLoc.y == loc.y and adjLoc.floor == loc.floor then
                                overlapping = true
                                break
                            end
                        end
                        if overlapping then
                            break
                        end
                    end
                    
                    if overlapping and not movedThroughTokens[otherToken.charid] then
                        --we moved through this token for the first time this turn.
                        ourToken.properties:DispatchEvent("movethrough", MovementEventInfo{
                            path = PathMoved.new{
                                path = path,
                                size = ourTileSize,
                            },
                            target = otherToken.properties,
                            first = not firedMoveThroughThisMove,
                        })
                        movedThroughTokens[otherToken.charid] = true
                        firedMoveThroughThisMove = true
                    end
                end

                if otherToken.charid ~= ourToken.charid and otherToken.properties:CanUseTriggeredAbilities() then
                    local adjacent = false
                    local adj = adjacentLocationMap[j]
                    for _,adjLoc in ipairs(adj) do
                        for _,loc in ipairs(locs) do
                            if adjLoc.x == loc.x and adjLoc.y == loc.y and adjLoc.floor == loc.floor then
                                adjacent = true
                                break
                            end
                        end
                    end

                    if adjacent then
                        --The x,y/floor check above ignores altitude, so a flyer
                        --moving straight up/down stays "adjacent" forever and never
                        --triggers leaveadjacent. Require the altitude ranges to
                        --overlap-or-touch as well, mirroring the candidate filter
                        --above, so rising/falling out of reach drops adjacency.
                        local otherTokenAltitude = altitudeMap[j]
                        local otherTokenTileSize = tileSizeMap[j]
                        if (step.altitude + ourTileSize) < otherTokenAltitude or step.altitude > (otherTokenAltitude + otherTokenTileSize) then
                            adjacent = false
                        end
                    end

                    if adjacent then
                        adjacentTokens[otherToken.charid] = otherToken
                    end
                end
            end
        end

        do  -- OA-immunity gate moved per-observer (below) so a creature carrying the
            -- "Opportunity Attack On Any Movement" custom attribute still provokes
            -- when an enemy shifts / is force-moved / uses a no-provoke feature.
            for k,tok in pairs(previousAdjacent) do
                if not adjacentTokens[k] then
                    --Vertical reach gate. This used to live in each opportunity-
                    --attack ability's GoblinScript as
                    --(Moving Creature.Altitude <= Self.Altitude + 1), but that
                    --re-evaluates the moving creature's CURRENT altitude, which for
                    --a straight-up flyer is already out of reach by the time the
                    --reaction resolves -- so the strike appears and then cancels
                    --itself. Doing it here against previousStepAltitude (the square
                    --the creature is leaving from, where it was still in reach) lets
                    --vertical and lateral departures provoke identically. The test
                    --mirrors the altitude overlap-or-touch used by the adjacency
                    --check above (two-sided, so a target far above OR below is out
                    --of reach).
                    local attackerAltitude = tok.floorAltitude
                    local attackerTileSize = tok.tileSize
                    local withinVerticalReach = previousStepAltitude == nil or ((previousStepAltitude + ourTileSize) >= attackerAltitude and previousStepAltitude <= (attackerAltitude + attackerTileSize))

                    --Per-observer OA-immunity gate: normally shift/forced moves and
                    --"Immunity from Opportunity Attack" suppress the dispatch for
                    --everyone. A creature with the "Opportunity Attack On Any
                    --Movement" custom attribute ignores that suppression, so it still
                    --provokes when an enemy shifts, is force-moved, or uses a feature
                    --that normally would not provoke. (Beastheart "Reflexes Perfected".)
                    local anyMovementObserver = tok.properties:CalculateNamedCustomAttribute("Opportunity Attack On Any Movement") > 0
                    local notImmuneForThisObserver = (not immuneFromOpportunityAttacks) or anyMovementObserver
                    local departureNotImmuneForThisObserver = (not immuneFromDeparture) or anyMovementObserver

                    --Only a creature that regards the mover as an enemy gets a free strike (see ALLEGIANCE).
                    if withinVerticalReach and IsEnemyOf(tok, ourToken) and tok.properties._tmp_grabbedby ~= ourCharid and not tok.properties:HasBanesOnGenericFreeStrike(ourToken) and tok.properties:CanOpportunityAttack(tok, ourToken) then
                        if notImmuneForThisObserver and tok.properties:CanMakeOpportunityAttacks() then
                            tok.properties:DispatchEvent("leaveadjacent", MovementEventInfo{ movingcreature = self })
                            self._tmp_triggeredOpportunityAttacks = self._tmp_triggeredOpportunityAttacks + 1
                        end

                        --Fires for a plain move away AND a shift away, so an ability
                        --whose text reads "moves or shifts away" uses this single
                        --trigger rather than needing one of each.
                        if departureNotImmuneForThisObserver then
                            tok.properties:DispatchEvent("leaveadjacentorshift", MovementEventInfo{ movingcreature = self })
                        end
                    end

                    --Mirror of leaveadjacent, dispatched on the MOVER instead of the
                    --creature being left, carrying the enemy just departed. This is
                    --what a "when you willingly move away from an adjacent enemy"
                    --trait needs (goblin Cunning) -- the mover cannot know at
                    --begin-move which enemy it will end up leaving, so the check has
                    --to happen here, per step, where adjacency is actually lost.
                    --Gated only on the mover: the observer-side OA filters above
                    --(banes, opportunityattack target filter, CanMakeOpportunityAttacks)
                    --describe the enemy's reaction, not the mover's own trait.
                    if willingDeparture and withinVerticalReach and IsEnemyOf(ourToken, tok) and self:CanUseTriggeredAbilities() then
                        self:DispatchEvent("departadjacent", MovementEventInfo{ departedcreature = tok.properties })
                    end
                end
            end
        end

        -- Reaping Scythe: an enemy in adjacentTokens but NOT in previousAdjacent is one the
        -- mover just became newly adjacent to this step (the inverse of the leaveadjacent check
        -- above); adjacentLocationMap includes each token's own squares, so entering an enemy's
        -- space counts too. Deal Might damage to the first such enemy, once per turn.
        if reapingActive and not rawget(self, "_tmp_reapingScytheDealt") then
            for k,tok in pairs(adjacentTokens) do
                if (not previousAdjacent[k]) and tok.loc ~= nil and IsFriendForTargeting(ourToken, tok) == false then
                    tok.properties:InflictDamageInstance(reapDamage, "", {}, "Reaping Scythe", { attacker = self })
                    self._tmp_reapingScytheDealt = true
                    break
                end
            end
        end

        previousAdjacent = adjacentTokens
        previousStepAltitude = step.altitude
    end

    --"Comes within N squares" triggers, for willing, shifted and forced paths alike.
    self:DispatchEnterWithinRange(steps, { forced = path.forced })

    -- Check what tokens we're overlapping at our final position
    local finalOverlapping = {}
    if #steps > 0 then
        local finalLocs = ourToken:LocsOccupyingWhenAt(steps[#steps])
        for j,otherToken in ipairs(allTokens) do
            if otherToken.charid ~= ourToken.charid then
                local occupying = occupyingLocationMap[j]
                for _,adjLoc in ipairs(occupying) do
                    for _,loc in ipairs(finalLocs) do
                        if adjLoc.x == loc.x and adjLoc.y == loc.y and adjLoc.floor == loc.floor then
                            finalOverlapping[otherToken.charid] = true
                            break
                        end
                    end
                    if finalOverlapping[otherToken.charid] then
                        break
                    end
                end
            end
        end
    end
    
    -- Clear tracking for any tokens we're no longer overlapping, so we can retrigger if we move back through them
    for charid,_ in pairs(movedThroughTokens) do
        if not finalOverlapping[charid] then
            movedThroughTokens[charid] = nil
        end
    end
end

--- @class PathMoved: GameType
--- @field new fun(o?: table): PathMoved
--- @field path LuaPath The engine path (has no default, so reading it from a bare PathMoved raises).
--- @field movedBefore? number On a "move" event: squares the creature had moved this turn before this path.
PathMoved = RegisterGameType("PathMoved")
PathMoved.size = 1

PathMoved.helpSymbols = {
	__name = "path",
	__sampleFields = {"squares"},
    squares = {
        name = "Squares",
        type = "number",
        desc = "The number of squares this path has moved.",
    },
    shift = {
        name = "Shift",
        type = "boolean",
        desc = "Whether this path was a shift.",
    },
    forced = {
        name = "Forced",
        type = "boolean",
        desc = "Whether this path was a forced move.",
    },
    verticalonly = {
        name = "Vertical Only",
        type = "boolean",
        desc = "Whether this path only moved vertically (no horizontal movement).",
    },
    distancetocreature = {
        name = "Distance to Creature",
        type = "function",
        desc = "A function which given a creature, returns the distance in tiles the closest point on the path came to that creature.",
    },
    startdistancetocreature = {
        name = "Start Distance to Creature",
        type = "function",
        desc = "A function which given a creature, returns the distance in tiles from the space the mover started this path in to that creature.",
        examples = {"Path.Forced and Path.Start Distance to Creature(Self) <= 1"},
    },
}

PathMoved.lookupSymbols = {
	self = function(c)
		return c
	end,

	debuginfo = function(c)
		return string.format("{path: %d}", c.path.numSteps)
	end,

	datatype = function(c)
		return "path"
	end,

    squares = function(c)
        return c.path.numSteps
    end,

    shift = function(c)
        return c.path.shifting
    end,

    forced = function(c)
        return c.path.forced
    end,

    verticalonly = function(c)
        for i,step in ipairs(c.path.steps) do
            if step.x ~= c.path.steps[1].x or step.y ~= c.path.steps[1].y then
                return false
            end
        end

        return true
    end,

    distancetocreature = function(c)
        return function(creature)
            if c.path == nil or c.path.steps == nil then
                return 0
            end

            local other = dmhub.LookupToken(creature)
            if other == nil then
                return 0
            end

            local size = c.size

            local minDistance = math.huge
            for _,step in ipairs(c.path.steps) do
                local distance
                if size == 1 then
                    distance = other:Distance(step)
                    if distance < minDistance then
                        minDistance = distance
                    end
                else
                    for i=1,size do
                        for j=1,size do
                            local loc = step:dir(i-1, j-1)
                            distance = other:Distance(loc)
                            if distance < minDistance then
                                minDistance = distance
                            end
                        end
                    end
                end
            end

            return minDistance
        end
    end,

    startdistancetocreature = function(c)
        return function(creature)
            if c.path == nil or c.path.origin == nil then
                return 0
            end

            local other = dmhub.LookupToken(creature)
            if other == nil then
                return 0
            end

            local origin = c.path.origin
            local size = c.size
            if size == 1 then
                return other:Distance(origin)
            end

            local minDistance = math.huge
            for i=1,size do
                for j=1,size do
                    local distance = other:Distance(origin:dir(i-1, j-1))
                    if distance < minDistance then
                        minDistance = distance
                    end
                end
            end
            return minDistance
        end
    end,
}

--called by DMHub whenever this creature moves.
function creature:Moved(path)

	local token = dmhub.LookupToken(self)
	if token == nil then
		return
	end

    local p = PathMoved.new{
        path = path,
        size = token.tileSize,
    }

	self:DispatchEvent("finishmove", {
        path = PathMoved.new{
            path = path,
            size = token.tileSize,
        }
    })

	if not self:IsOurTurn() then
		return
	end

	printf("CreatureMove:: numSteps = %s; difficult = %s; water = %s; cost = %s", json(path.numSteps), json(path.difficultSteps), json(path.waterSteps), json(path.cost))



	local cost = path.cost/10

	local newDiagonals = cond(cost > math.floor(cost), 1, 0)

	local diagonals = self:DiagonalsMovedThisTurn()

	cost = math.floor(cost)

	if dmhub.GetSettingValue("truediagonals") then
		if newDiagonals > 0 and (diagonals%2) == 1 then
			--pay for a diagonal cost now.
			cost = cost+1
		end
	end

    if not self:try_get("_tmp_freeMovement") then
        token:ModifyProperties{
            description = "Move Cost",
            execute = function()
                if dmhub.GetSettingValue("truediagonals") then self.moveDiag = diagonals + newDiagonals end
                self.moveDistance = self:DistanceMovedThisTurn() + cost
                self.moveDistanceRoundId = dmhub.initiativeQueue:GetTurnId()
            end,
        }
    end
end

function creature:SpendMovementInFeet(moveCost)
	if not self:IsOurTurn() then
		return 0
	end

    local cost = moveCost/dmhub.unitsPerSquare
	self.moveDistance = self:DistanceMovedThisTurn() + cost
	self.moveDistanceRoundId = dmhub.initiativeQueue:GetTurnId()
    return cost
end

function creature:NumberOfMovementActions()
    return self:CalculateNamedCustomAttribute("Number of Movement Actions")
end

function creature:DistanceMovedThisTurnInFeet()
	return self:DistanceMovedThisTurn()*dmhub.unitsPerSquare
end

--tells us how far the creature has moved this turn in tiles. Will return 0 if it's not this creature's turn or not in combat.
function creature:DistanceMovedThisTurn()
    if dmhub.initiativeQueue == nil or dmhub.initiativeQueue.hidden then
        return 0
    end

	if dmhub.initiativeQueue:GetTurnId() ~= self:try_get("moveDistanceRoundId", "") then
		return 0
	end

	return self:try_get("moveDistance", 0)
end

function creature:DiagonalsMovedThisTurn()
	if not self:IsOurTurn() then
		return 0
	end

	if dmhub.initiativeQueue:GetTurnId() ~= self:try_get("moveDistanceRoundId", "") then
		return 0
	end

	return self:try_get("moveDiag", 0)
end

function creature:IsOurTurn()
	if dmhub.initiativeQueue ~= nil and not dmhub.initiativeQueue.hidden then
		local currentInitiative = dmhub.initiativeQueue:GetFirstInitiativeEntry()
		if currentInitiative ~= nil then
			local token = dmhub.LookupToken(self)
			if token ~= nil then
				return InitiativeQueue.GetInitiativeId(token) == currentInitiative.initiativeid
			end
		end
	end

	return false
end

function creature:ApplyOngoingEffect(ongoingEffectid, duration, casterInfo, options)

    --Avoidance (Draw Steel Lightbender trait): a save-ends ongoing effect on a
    --creature with this attribute is downgraded to end-of-next-turn instead.
    if duration == "save_ends" and self:CalculateNamedCustomAttribute("Avoidance Save Ends Conversion") > 0 then
        duration = "end_of_next_turn"
    end

	--use this as an opportunity to clean up any ongoingEffects that are no longer active.
	self.ongoingEffects = self:ActiveOngoingEffects(true)

	--Record where the caster stood when this effect landed. Effects that leash a target
	--to "the caster's position when this ability is used" (Hooked) measure from this
	--point, so it has to be captured now -- the caster is free to walk away afterwards.
	if casterInfo ~= nil and casterInfo.tokenid ~= nil and casterInfo.loc == nil then
		local casterLocToken = dmhub.GetTokenById(casterInfo.tokenid)
		if casterLocToken ~= nil and casterLocToken.valid then
			local casterLoc = casterLocToken.loc
			if casterLoc ~= nil and casterLoc.valid then
				casterInfo.loc = { x = casterLoc.x, y = casterLoc.y, floor = casterLoc.floor }
			end
		end
	end

	options = options or {}

	if options.transformid ~= nil then
		if self:has_key("transformInfo") then
			self:RemoveOngoingEffect(self.transformInfo.ongoingEffect)
			self:Invalidate()
		end

		self.transformInfo = {
			ongoingEffect = ongoingEffectid,
			transformid = options.transformid,
			hitpoints = self:CurrentHitpoints(),
		}
	end

	local ongoingEffects = self:get_or_add('ongoingEffects', {})

	if duration and type(duration) == "number" and duration >= 1 and (not options.untilEndOfTurn) then
		--the way that ongoingEffect accepts duration is that 0 = this turn,
		--while 0.5 is 'until the start of your next turn', 1 would be 'until the end of your next turn'.
		--so if we have 1 or more rounds subtract 0.5. We don't want to do this if we ever have
		--'end of your next turn' behavior.
		duration = duration - 0.5
	end

	local characterOngoingEffects = GetTableCached("characterOngoingEffects")
	local ongoingEffect = characterOngoingEffects[ongoingEffectid]
	if ongoingEffect == nil then
		return nil
	end

	if options.transformid ~= nil and self:has_key("transformInfo") then
		for _, mod in ipairs(ongoingEffect:try_get("modifiers", {})) do
			if mod.behavior == "transform" and mod:try_get("transformSize") ~= false then
				local monsterInfo = assets.monsters[self.transformInfo.transformid]
				if monsterInfo ~= nil then
					self.transformInfo.originalSize = self:try_get("creatureSize")
					self.creatureSize = monsterInfo.properties:GetBaseCreatureSize()
				end
				break
			end
		end
	end

	if ongoingEffect.condition ~= "none" then
		local immunities = self:GetConditionImmunities()
		if immunities[ongoingEffect.condition] then
			--immune to this effect. Do we trigger some effect as a result?
			return nil
		end
	end

	local result = nil

	local highestSeq = 0
	for i,cond in ipairs(ongoingEffects) do
		highestSeq = math.max(highestSeq, cond.seq)
	end

    --- type nil|{string: boolean} a set of caster tokens.
    local casterSet = nil
    if ongoingEffect.casterTracking == "set" then
        casterSet = {}
        if casterInfo ~= nil and type(casterInfo.tokenid) == "string" then
            casterSet[casterInfo.tokenid] = true
        end
    end

    --- type nil|string the guid of the 'bond' this makes with all other creatures with the same bondid.
    local bondid = nil
    if ongoingEffect.casterTracking == "bond" then
        print("BOND::", options.guid)
        bondid = options.guid
    end

	local stolenAbility = nil
	if options.stolenAbility ~= nil then
		stolenAbility = options.stolenAbility
	end

	local found = false
	if ongoingEffect.casterTracking == "multiple" then
		--each caster gets their own independent instance; replace if the same caster already has one.
		if casterInfo ~= nil and type(casterInfo.tokenid) == "string" then
			for i,cond in ipairs(ongoingEffects) do
				if found == false and cond.ongoingEffectid == ongoingEffectid then
					local condCasterInfo = cond:try_get("casterInfo")
					if condCasterInfo ~= nil and condCasterInfo.tokenid == casterInfo.tokenid then
						cond.stolenAbility = stolenAbility
						cond._tmp_endAbility = ongoingEffect:GetEndAbility()
						cond.casterInfo = casterInfo
						cond.seq = highestSeq + 1
						--per-caster tracking decides WHICH instance we land on; once we have it,
						--the effect's own stacking config still governs what happens to its stacks.
						if ongoingEffect.stackable and not ongoingEffect.clearStacksWhenApplying then
							cond.stacks = (cond.stacks or 1) + (options.stacks or 1)
						elseif ongoingEffect.stackable then
							cond.stacks = math.max((cond.stacks or 1), (options.stacks or 1))
						else
							cond.stacks = options.stacks or 1
						end
						cond:Refresh(duration)
						result = cond
						found = true
					end
				end
			end
		end
	elseif not ongoingEffect.stackable then
		for i,cond in ipairs(ongoingEffects) do
			if found == false and cond.ongoingEffectid == ongoingEffectid then

                if casterSet ~= nil and cond:has_key("casterInfo") and type(cond.casterInfo.tokenid) == "string" then
                    casterSet[cond.casterInfo.tokenid] = true
                end
                --keep every earlier caster too, not just the most recent one (casterInfo).
                if casterSet ~= nil then
                    for tokenid,_ in pairs(cond:try_get("casterSet") or {}) do
                        casterSet[tokenid] = true
                    end
                end

                if bondid ~= nil then
                    cond.bondid = bondid
                end

				cond.stolenAbility = stolenAbility
				cond._tmp_endAbility = ongoingEffect:GetEndAbility()
				cond.casterInfo = casterInfo
				cond.seq = highestSeq + 1
				if options.stacks == nil then
					cond.stacks = 1
				else
					cond.stacks = options.stacks
				end
				cond:Refresh(duration)
				result = cond
				found = true
			end
		end
	else --stackable
		for i,cond in ipairs(ongoingEffects) do
			if found == false and cond.ongoingEffectid == ongoingEffectid then
                if casterSet ~= nil and cond:has_key("casterInfo") and type(cond.casterInfo.tokenid) == "string" then
                    casterSet[cond.casterInfo.tokenid] = true
                end
                --keep every earlier caster too, not just the most recent one (casterInfo).
                if casterSet ~= nil then
                    for tokenid,_ in pairs(cond:try_get("casterSet") or {}) do
                        casterSet[tokenid] = true
                    end
                end

                if ongoingEffect.clearStacksWhenApplying then
    				cond.stacks = math.max((cond.stacks or 1), (options.stacks or 1))
                else
    				cond.stacks = (cond.stacks or 1) + (options.stacks or 1)
                end

				cond.stolenAbility = stolenAbility
				cond._tmp_endAbility = ongoingEffect:GetEndAbility()
				cond.casterInfo = casterInfo
                cond.bondid = bondid
				cond.seq = highestSeq + 1
				cond:Refresh(duration)
				result = cond
				found = true
			end
		end
	end

	if found == false then
		ongoingEffects[#ongoingEffects+1] = CharacterOngoingEffectInstance.Create{
			ongoingEffectid = ongoingEffectid,
			duration = duration,
			stolenAbility = stolenAbility,
			casterInfo = casterInfo,
			stacks = cond(options.stacks == nil, 1, options.stacks),
			seq = highestSeq + 1,
            bondid = bondid,
            sourceDescription = options.sourceDescription,
            timestamp = ServerTimestamp(),
		}

		result = ongoingEffects[#ongoingEffects]
		result._tmp_endAbility = ongoingEffect:GetEndAbility()
	end

    result.casterSet = casterSet

	--A Disguise behavior's effect carries the key of its look. Applying the same effect again gives it the new look.
	if options.disguiseKey ~= nil then
		result.disguiseKey = options.disguiseKey
		result.disguiseTraits = options.disguiseTraits
	end
	if options.disguiseLegacy then
		result.disguiseLegacy = true
	end

	if options.temporary_hitpoints ~= nil and options.temporary_hitpoints > 0 then
		--TODO: Work out what happens if they already have temporary stamina
		--and it's more than the new offer. For now we just override
		--any previous temporary stamina grant.
		self:SetTemporaryHitpoints(options.temporary_hitpoints, string.format("Applied %s", ongoingEffect.name), {
			ongoingeffectid = ongoingEffectid,
			tempHitpointsEndEffect = options.tempHitpointsEndEffect,
			--credit the effect's caster as the temp-stamina source (damagePrevention).
			source = casterInfo ~= nil and casterInfo.tokenid or nil,
		})

		self:DispatchEvent("gaintempstamina", {})
	end


	if ongoingEffect.condition ~= "none" and casterInfo ~= nil then
        local conditionInfo = GetTableCached(CharacterCondition.tableName)[ongoingEffect.condition]
        if conditionInfo ~= nil then
            audio.DispatchSoundEvent(conditionInfo:SoundEvent(), {
                tokenid = dmhub.LookupTokenId(self),
                attackerid = casterInfo.tokenid,
            })
        end
        if conditionInfo ~= nil and conditionInfo.trackCaster and ongoingEffect.countsTowardInstanceLimit then
            local limitFormula = conditionInfo:try_get("maxInstancesFormula", "")
            if limitFormula ~= "" then
                local casterToken = dmhub.GetTokenById(casterInfo.tokenid)
                if casterToken ~= nil then
                    local maxInstances = ExecuteGoblinScript(conditionInfo.maxInstancesFormula, casterToken.properties:LookupSymbol{}, 1, "Max instances of condition")

                    casterToken.properties:CheckConditionInstances(ongoingEffect.condition, maxInstances, dmhub.LookupTokenId(self))
                end
            end
        end

        if conditionInfo ~= nil then
            local casterToken = nil
            local caster = nil
            if casterInfo ~= nil and type(casterInfo.tokenid) == "string" then
                casterToken = dmhub.GetTokenById(casterInfo.tokenid)
                if casterToken ~= nil then
                    caster = casterToken.properties
                end
            end
            self:DispatchEvent("inflictcondition", {
                condition = conditionInfo.name,
                hasattacker = caster ~= nil,
                attacker = caster,
            })
        end
    end

	return result
end


--Body traits: what a creature's body leaves on the world beyond its token art -- the
--footprints it walks (footprintStyle, FootprintStyles.lua) and the blood it spills
--(bloodColor, BloodSpatter.lua). Each is a field on the creature; nil = the trait's own
--default (Feet, red). Characters also inherit them from their ancestry (Character.lua).
creature.bodyTraitFields = {"footprintStyle", "bloodColor"}

--- The creature's own or inherited value for a body trait, ignoring any form it has
--- taken: what the Appearance tab shows. nil means the trait's default.
--- @param field string one of creature.bodyTraitFields
--- @return nil|string
function creature:GetNaturalBodyTrait(field)
	local value = self:try_get(field)
	if value ~= nil and value ~= "" then
		return value
	end
	return self:GetDefaultBodyTrait(field)
end

--- What a body trait is when the creature hasn't picked one (Character: its ancestry).
--- @param field string
--- @return nil|string
function creature:GetDefaultBodyTrait(field)
	return nil
end

--- The value of a body trait right now. A form the creature has taken wins outright --
--- a hero's boots don't carry over to their bear form, even when the bear has no
--- setting of its own -- otherwise its natural value. nil means the trait's default.
--- @param field string one of creature.bodyTraitFields
--- @return nil|string
function creature:GetBodyTrait(field)
	local inForm, value = self:GetFormBodyTrait(field)
	if inForm then
		return value
	end
	return self:GetNaturalBodyTrait(field)
end

--- Whether the creature currently wears another creature's body, and that body's value
--- for the trait. Checks the same things that swap the token's art, in order: a Transform
--- modifier showing its creature's visuals, the newest Disguise effect, then the old
--- single disguise while the disguised attribute is up. Disguise traits are captured when
--- the disguise is cast (ActivatedAbilityDisguiseBehavior).
--- @param field string
--- @return boolean inForm, nil|string value
function creature:GetFormBodyTrait(field)
	local activeModifiers = self:GetActiveModifiers()
	if self:has_key("transformInfo") then
		for _,entry in ipairs(activeModifiers) do
			local mod = entry.mod
			if mod.behavior == "transform" and mod:try_get("gainCreatureVisuals") ~= false then
				local monster = assets.monsters[self.transformInfo.transformid]
				if monster ~= nil then
					return true, monster.properties:GetBodyTrait(field)
				end
			end
		end
	end

	--GetActiveModifiers above made sure these are current.
	if rawget(self, "_tmp_disguiseKey") ~= nil then
		local keyedTraits = rawget(self, "_tmp_disguiseTraits")
		return true, keyedTraits ~= nil and keyedTraits[field] or nil
	end

	local traits = self:try_get("disguiseTraits")
	if traits ~= nil and (rawget(self, "_tmp_disguised") or 0) > 0 then
		return true, traits[field]
	end

	return false, nil
end

--- A snapshot of every body trait as it is right now, for a creature disguising itself
--- as this one to carry. Unset traits are left out (= their defaults).
--- @return table<string, string>
function creature:CaptureBodyTraits()
	local result = {}
	for _,field in ipairs(creature.bodyTraitFields) do
		result[field] = self:GetBodyTrait(field)
	end
	return result
end

--Removes the ongoing effect with the given ID. If numStacks is non-nil, it is a number with
--the number of stacks to remove. Otherwise, all stacks are removed.
--If numStacks is given, then it returns the number of stacks remaining to remove.
function creature:RemoveOngoingEffect(ongoingEffectid, numStacks)
	if type(numStacks) == "number" and numStacks <= 0 then
		return 0
	end

	if self:has_key("transformInfo") and self.transformInfo.ongoingEffect == ongoingEffectid then
		if self.transformInfo.originalSize ~= nil then
			self.creatureSize = self.transformInfo.originalSize
		end
		self.transformInfo = nil
	end

	local ongoingEffects = self:get_or_add('ongoingEffects', {})
	local newOngoingEffects = {}
	for i,cond in ipairs(ongoingEffects) do
		if cond.ongoingEffectid ~= ongoingEffectid or (type(numStacks) == "number" and numStacks <= 0) then
			newOngoingEffects[#newOngoingEffects+1] = cond
		elseif numStacks ~= nil then
			if numStacks < cond.stacks then
				cond.stacks = cond.stacks - numStacks
				numStacks = 0
				newOngoingEffects[#newOngoingEffects+1] = cond
			else
				numStacks = numStacks - cond.stacks
			end
		end
	end
	
	self.ongoingEffects = newOngoingEffects

	return numStacks
end

--- Removes the specific ongoing effect instance identified by seq.
--- When numStacks is provided and the instance has more stacks than that,
--- only reduces the stack count rather than removing the instance entirely.
--- @param seq number
--- @param numStacks number|nil
function creature:RemoveOngoingEffectBySeq(seq, numStacks)
	local ongoingEffects = self:get_or_add('ongoingEffects', {})
	local newOngoingEffects = {}
	for i,cond in ipairs(ongoingEffects) do
		if cond.seq ~= seq then
			newOngoingEffects[#newOngoingEffects+1] = cond
		elseif numStacks ~= nil and cond.stacks ~= nil and numStacks < cond.stacks then
			cond.stacks = cond.stacks - numStacks
			newOngoingEffects[#newOngoingEffects+1] = cond
		end
		-- seq matches with no partial removal: drop entry (full removal)
	end
	self.ongoingEffects = newOngoingEffects
end

-- Targeting Group coordination (used by "Let's Take This Outside"). A set of creatures
-- isolated together share a non-zero "Targeting Group" key, each carrying one of the
-- listed isolation effects. When ANY member's isolation effect is removed (the target's
-- save-ends, a purge/free-maneuver end, or death cleanup that routes through these
-- functions), the whole group must end together, so these wraps purge the isolation
-- effects from every creature still sharing that key. Guarded against re-entrancy so the
-- propagation's own removals don't recurse. Fully inert unless a listed effect is removed.
-- Isolation-effect ids that participate in Targeting Group coordination. Add an entry
-- here for any future effect that grants a "Targeting Group" key and should end its whole
-- group together on removal. (The AllowTargeting primitive itself needs no registry.)
local g_targetingGroupEffectIds = {
    ["48f1fc52-ca2d-46a8-9749-9ad39dbfa572"] = true,   -- Let's Take This Outside (target)
    ["eab14011-bed7-4919-9391-2eb3294b38d0"] = true,   -- Let's Take This Outside (Bond)
}
local g_propagatingTargetingGroupEnd = false

local function CreatureHasTargetingGroupEffect(props)
    for _, e in ipairs(props:ActiveOngoingEffects()) do
        if g_targetingGroupEffectIds[e.ongoingEffectid] then
            return true
        end
    end
    return false
end

local function PropagateTargetingGroupEnd(key)
    if key == nil or key == 0 or g_propagatingTargetingGroupEnd then
        return
    end
    g_propagatingTargetingGroupEnd = true
    for _, tok in ipairs(dmhub.allTokens) do
        if tok.valid and tok.properties:CalculateNamedCustomAttribute("Targeting Group") == key then
            for id, _ in pairs(g_targetingGroupEffectIds) do
                tok.properties:RemoveOngoingEffect(id)
            end
        end
    end
    g_propagatingTargetingGroupEnd = false
end

--Creatures an outer EndingEffects call is already watching, so a nested call only runs its change.
local g_endingEffects = {}

--While set, ActiveOngoingEffects reads these instances as active (true) or inactive (false)
--whatever their timers say. Used to measure the Stamina a staminaFloorOnEnd effect gives,
--including one whose time has already run out.
--- @type table<CharacterOngoingEffectInstance, boolean>|nil
local g_activeOverride = nil

--- Maximum Stamina with the given instances forced on or off, rebuilt with no caches.
--- @param self creature
--- @param override table<CharacterOngoingEffectInstance, boolean>
--- @return number
local function MaxStaminaWithOverride(self, override)
    g_activeOverride = override
    self:Invalidate()
    local ok, result = pcall(self.MaxHitpoints, self)
    g_activeOverride = nil
    self:Invalidate()
    if not ok then
        error(result, 0)
    end
    return result
end

--- The ongoing effect instances on this creature whose effect has staminaFloorOnEnd.
--- @param self creature
--- @return CharacterOngoingEffectInstance[]|nil
local function StaminaFloorInstances(self)
    local items = self:try_get("ongoingEffects")
    if items == nil or #items == 0 then
        return nil
    end
    local result = nil
    local effectsTable = GetTableCached("characterOngoingEffects") or {}
    for _,instance in ipairs(items) do
        if instance.typeName == "CharacterOngoingEffectInstance" then
            local info = effectsTable[instance.ongoingEffectid]
            if info ~= nil and info.staminaFloorOnEnd then
                result = result or {}
                result[#result+1] = instance
            end
        end
    end
    return result
end

--- Before an EndingEffects change: maximum Stamina with every staminaFloorOnEnd instance
--- counted, and how much each one adds. Lapsed instances count as active (they stay on
--- the creature until something clears them). Returns nil when there are none, which is
--- the usual case.
--- @param self creature
--- @return nil|{maxStamina: number, bonuses: {instance: CharacterOngoingEffectInstance, bonus: number}[]}
local function MeasureStaminaFloorBonuses(self)
    local instances = StaminaFloorInstances(self)
    if instances == nil or rawget(self, "_tmp_calculatingActiveModifiers") then
        return nil
    end
    local override = {}
    for _,instance in ipairs(instances) do
        override[instance] = true
    end
    local maxAll = MaxStaminaWithOverride(self, override)
    local bonuses = {}
    for _,instance in ipairs(instances) do
        override[instance] = false
        bonuses[#bonuses+1] = {instance = instance, bonus = maxAll - MaxStaminaWithOverride(self, override)}
        override[instance] = true
    end
    return {maxStamina = maxAll, bonuses = bonuses}
end

--- Damage taken once `lost` maximum Stamina is gone under the floor rule: the lost maximum
--- comes off current Stamina as usual, but it can't take it below 1, and Stamina already at 1
--- or less loses nothing. 20/36 losing +18 becomes 2/18; 10/36 becomes 1/18; 0/36 stays 0/18.
--- @param maxStamina number Maximum Stamina with the lost bonus still counted.
--- @param damageTaken number
--- @param lost number
--- @return number
local function FlooredDamageTaken(maxStamina, damageTaken, lost)
    --left alone, damage taken stays put and current Stamina drops by what was lost.
    local before = maxStamina - damageTaken
    local floor = math.min(before, 1)
    local giveBack = floor - (before - lost)
    if giveBack > 0 then
        return math.max(0, damageTaken - giveBack)
    end
    return damageTaken
end

--- After an EndingEffects change: if a measured instance is gone, Stamina settles by the
--- floor rule (FlooredDamageTaken).
--- @param self creature
--- @param measured {maxStamina: number, bonuses: {instance: CharacterOngoingEffectInstance, bonus: number}[]}
local function ApplyStaminaFloor(self, measured)
    local present = {}
    for _,instance in ipairs(self:try_get("ongoingEffects", {})) do
        present[instance] = true
        if instance.id ~= "deprecated" then
            present[instance.id] = true
        end
    end
    local lost = 0
    for _,entry in ipairs(measured.bonuses) do
        local instance = entry.instance
        local stillThere = present[instance] or (instance.id ~= "deprecated" and present[instance.id])
        if not stillThere then
            lost = lost + entry.bonus
        end
    end
    if lost == 0 then
        return
    end
    local damageTaken = FlooredDamageTaken(measured.maxStamina, self.damage_taken or 0, lost)
    if damageTaken ~= self.damage_taken then
        self.damage_taken = damageTaken
    end
end

--- Damage taken as it would stand if every staminaFloorOnEnd effect on this creature ended
--- now (Growth Potion), by the floor rule. Changes nothing. For copying a creature's wounds
--- somewhere its effects don't go: Encounter of the Week sends this home to the town, where
--- the hero has no Growth, so their wounds must not count the Growth bonus.
--- @return number
function creature:DamageTakenAfterStaminaFloorEffects()
    local damageTaken = self.damage_taken or 0
    local measured = MeasureStaminaFloorBonuses(self)
    if measured == nil then
        return damageTaken
    end
    local lost = 0
    for _,entry in ipairs(measured.bonuses) do
        lost = lost + entry.bonus
    end
    if lost == 0 then
        return damageTaken
    end
    return FlooredDamageTaken(measured.maxStamina, damageTaken, lost)
end

--What is on a creature that can end, by a key that is the same before and after.
local function EffectsOn(self)
    local result = {}
    --instances saved before they had ids all read "deprecated": those are told apart by
    --effect and count, so removing one of two still reports one ended.
    local legacy = {}
    for _,instance in ipairs(self:try_get("ongoingEffects", {})) do
        local key = "effect:" .. tostring(instance.id)
        if instance.id == "deprecated" then
            local count = (legacy[instance.ongoingEffectid] or 0) + 1
            legacy[instance.ongoingEffectid] = count
            key = string.format("effect:deprecated:%s:%d", tostring(instance.ongoingEffectid), count)
        end
        result[key] = {ongoingeffectid = instance.ongoingEffectid}
    end
    for conditionid,_ in pairs(self:try_get("inflictedConditions", {})) do
        result["condition:" .. conditionid] = {conditionid = conditionid}
    end
    return result
end

--- Runs fn, which may end conditions or ongoing effects on this creature, then tells play
--- observers what ended. Any code that takes something off a creature goes through this,
--- so what ended is worked out from what changed, not by each caller. A nested call joins
--- the outer one, so the outer cause wins. fn must not yield.
--- @param cause nil|string "endturn", "endround", "dying", "saved", "endofencounter", or words to show.
--- @param fn function
--- @return any ...
function creature:EndingEffects(cause, fn)
    if g_endingEffects[self] then
        return fn()
    end

    --what ended is only news for play observers: if it can't be read, the change still runs.
    local okBefore, before = pcall(EffectsOn, self)
    if not okBefore then
        return fn()
    end

    --a failed measurement only loses the Stamina adjustment, never the change itself.
    local okMeasure, staminaFloor = pcall(MeasureStaminaFloorBonuses, self)
    if not okMeasure then
        dmhub.Error(string.format("EndingEffects: could not measure staminaFloorOnEnd effects: %s", tostring(staminaFloor)))
        staminaFloor = nil
    end

    g_endingEffects[self] = true
    local results = table.pack(xpcall(fn, debug.traceback))
    g_endingEffects[self] = nil
    if not results[1] then
        error(results[2], 0)
    end

    if staminaFloor ~= nil then
        ApplyStaminaFloor(self, staminaFloor)
    end

    local okAfter, after = pcall(EffectsOn, self)
    if not okAfter then
        return table.unpack(results, 2, results.n)
    end
    local ended = nil
    for key,item in pairs(before) do
        if after[key] == nil then
            ended = ended or {}
            ended[#ended+1] = item
        end
    end
    if ended ~= nil then
        GameSystem.NotifyPlayObservers("effectsended", self, ended, cause)
    end
    return table.unpack(results, 2, results.n)
end

local g_baseRemoveOngoingEffect = creature.RemoveOngoingEffect
function creature:RemoveOngoingEffect(ongoingEffectid, numStacks)
    if g_propagatingTargetingGroupEnd or not g_targetingGroupEffectIds[ongoingEffectid] then
        return self:EndingEffects(nil, function()
            return g_baseRemoveOngoingEffect(self, ongoingEffectid, numStacks)
        end)
    end
    local key = self:CalculateNamedCustomAttribute("Targeting Group")
    local result = self:EndingEffects(nil, function()
        return g_baseRemoveOngoingEffect(self, ongoingEffectid, numStacks)
    end)
    if not CreatureHasTargetingGroupEffect(self) then
        PropagateTargetingGroupEnd(key)
    end
    return result
end

local g_baseRemoveOngoingEffectBySeq = creature.RemoveOngoingEffectBySeq
function creature:RemoveOngoingEffectBySeq(seq, numStacks)
    if g_propagatingTargetingGroupEnd then
        return self:EndingEffects(nil, function()
            return g_baseRemoveOngoingEffectBySeq(self, seq, numStacks)
        end)
    end
    local hadGroup = CreatureHasTargetingGroupEffect(self)
    local key = hadGroup and self:CalculateNamedCustomAttribute("Targeting Group") or 0
    local result = self:EndingEffects(nil, function()
        return g_baseRemoveOngoingEffectBySeq(self, seq, numStacks)
    end)
    if hadGroup and not CreatureHasTargetingGroupEffect(self) then
        PropagateTargetingGroupEnd(key)
    end
    return result
end

--- @param excludeTemporary nil|boolean
--- @return CharacterOngoingEffectInstance[]
function creature:ActiveOngoingEffects(excludeTemporary)
	local result = {}

	if not excludeTemporary then
		local builtinEffects = rawget(self, "_tmp_builtinOngoingEffects")
		if builtinEffects ~= nil then
			for _,v in ipairs(builtinEffects) do
				result[#result+1] = v
			end
		end
	end
	local items = self:try_get('ongoingEffects', {})
	--an effect with no definition on this client is kept in the data (see creature.KeepsUnknownEffects)
	--but hidden here, since callers read its definition. Not while the table is still empty (loading).
	local effectsTable = nil
	if #items > 0 then
		effectsTable = GetTableCached("characterOngoingEffects")
		if next(effectsTable) == nil then
			effectsTable = nil
		end
	end
	for i,cond in ipairs(items) do
		if cond.typeName ~= "CharacterOngoingEffectInstance" then
			local tok = dmhub.LookupToken(self)
			--no token when these properties are not bound to any token (e.g. a detached copy).
			local charid = tok ~= nil and tok.charid or "(no token)"
			dmhub.CloudError(string.format("Invalid ongoing effect: %s -> %s", charid, json(cond)))
		elseif effectsTable ~= nil and effectsTable[cond.ongoingEffectid] == nil then
			--skip: definition not loaded on this client
		else
			local override = nil
			if g_activeOverride ~= nil then
				override = g_activeOverride[cond]
			end
			if override == true or (override == nil and not cond:Expired()) then
				result[#result+1] = cond
			end
		end

	end

	return result
end

--- Timed effects lapse with no one removing them: Expired() just starts returning true.
--- This takes lapsed ones off the creature through EndingEffects, so they are reported as
--- ended and staminaFloorOnEnd effects settle Stamina. Call it where time moves on (the turn
--- advancing, combat ending). Does nothing when nothing has lapsed.
--- @param cause nil|string Passed to EndingEffects.
function creature:ClearLapsedOngoingEffects(cause)
	local items = self:try_get("ongoingEffects")
	if items == nil or #items == 0 then
		return
	end
	local lapsed = false
	for _,instance in ipairs(items) do
		if instance.typeName == "CharacterOngoingEffectInstance" and instance:Expired() then
			lapsed = true
			break
		end
	end
	if not lapsed then
		return
	end
	local token = dmhub.LookupToken(self)
	if token == nil then
		return
	end
	token:ModifyProperties{
		description = "Clear lapsed effects",
		undoable = false,
		execute = function()
			self:EndingEffects(cause, function()
				local kept = {}
				for _,instance in ipairs(self:try_get("ongoingEffects", {})) do
					if instance.typeName ~= "CharacterOngoingEffectInstance" or not instance:Expired() then
						kept[#kept+1] = instance
					end
				end
				self.ongoingEffects = kept
			end)
		end,
	}
end

--- ClearLapsedOngoingEffects on every token on the map. Timed effects that ran out as
--- the turn or round moved on are taken off at once, before anyone acts, so Growth
--- Potion and the like settle Stamina at the right moment. Call it wherever the
--- initiative queue's round or turn counter moves.
--- @param cause nil|string Passed to EndingEffects.
function creature.ClearLapsedEffectsOnAllTokens(cause)
	for _,tok in ipairs(dmhub.allTokens) do
		if tok.valid and tok.properties ~= nil then
			local ok, err = pcall(tok.properties.ClearLapsedOngoingEffects, tok.properties, cause)
			if not ok then
				dmhub.Error(string.format("ClearLapsedOngoingEffects threw for %s: %s", tostring(tok.charid), tostring(err)))
			end
		end
	end
end

function creature:ApplyTemporaryEffect(effect)
    local temporaryEffects = self:get_or_add("_tmp_temporaryEffects", {})
    temporaryEffects[#temporaryEffects+1] = effect

    -- Re-entrant: each ApplyTemporaryEffect/cancel pair owns exactly one slot
    -- in _tmp_temporaryEffects. Removing only the first matching reference (via
    -- table.remove) lets the same effect be applied multiple times in parallel
    -- and each cancel undo a single application. table.remove_value (used
    -- here historically) removed ALL matches in one call, which broke abilities
    -- whose buff was applied twice (e.g. eagerly via DrawSteelActionBar's
    -- ApplyOnCasting + again in CastInstantPortion): the early action-bar
    -- destructor would wipe both copies and the buff would be gone before the
    -- non-instant coroutine actually used it.
    local result = {
        cancel = function()
            local list = self:try_get("_tmp_temporaryEffects", {})
            for i, v in ipairs(list) do
                if v == effect then
                    table.remove(list, i)
                    self:Invalidate()
                    return
                end
            end
        end
    }

	self:Invalidate()

    return result
end

--Removes EVERY copy of a temporary effect, unlike the single-slot cancel that
--ApplyTemporaryEffect hands back. Use this when the owner of an effect wants it
--gone regardless of how many times it was applied -- an ability whose cast ran
--more than once can leave a copy behind whose cancel nobody holds any more, and
--_tmp_ state is invisible to the character sheet, so a stray copy is otherwise
--unreachable for the rest of the session.
--- @param effect any the effect object that was passed to ApplyTemporaryEffect
--- @return number how many copies were removed
function creature:PurgeTemporaryEffect(effect)
    local list = self:try_get("_tmp_temporaryEffects")
    if list == nil then
        return 0
    end

    local removed = 0
    for i = #list, 1, -1 do
        if list[i] == effect then
            table.remove(list, i)
            removed = removed + 1
        end
    end

    if removed > 0 then
        self:Invalidate()
    end

    return removed
end

function creature:ApplyMomentaryEffect(effect)
	local momentaryEffects = self:get_or_add("_tmp_momentaryEffects", {})
	momentaryEffects[#momentaryEffects+1] = effect

	--force recalculation of modifiers.
	self:Invalidate()

	--float an effect above this token.
	local floatEffects = self:get_or_add("floatEffects", {})

	local deletes = {}
	for k,v in pairs(floatEffects) do
		if TimestampAgeInSeconds(v.timestamp) > 20 then
			deletes[#deletes+1] = k
		end
	end

	for i,d in ipairs(deletes) do
		floatEffects[d] = nil
	end

	floatEffects[dmhub.GenerateGuid()] = {
		iconid = effect.iconid,
		display = effect.display,
		timestamp = ServerTimestamp(),
	}
end

function creature:ClearMomentaryOngoingEffects()
	if self:try_get("_tmp_momentaryEffects") ~= nil then
		self._tmp_momentaryEffects = nil
		self:Invalidate()
	end
end

function creature:SpellSaveDC(spell)
	return GameSystem.CalculateSpellSaveDC(self, spell)
end

function creature:SpellAttackModifier(spell)
	return GameSystem.CalculateSpellAttackModifier(self, spell)
end

function creature:GetAttributeUsedForAbility(ability)
	if ability ~= nil and ability:has_key("attributeOverride") then
		if ability.attributeOverride == "no_attribute" then
			return "none"
		end

		if ability.attributeOverride == "multiple" then
			local best = nil
			local multi = ability:try_get("attributeOverrideMulti", {})
			local result = nil
			for _,item in ipairs(multi) do
				local val = self:GetAttribute(item):Modifier()
				if result == nil or val > best then
					best = val
					result = item
				end
			end

			return result
		end

		return ability.attributeOverride
		
	end

	return nil
end

function creature:GetSpellcastingAbilityModifierOverride(spell)
	local attrid = self:GetAttributeUsedForAbility(spell)
	if attrid == nil then
		return nil
	end

	if attrid == "none" then
		return 0
	end

	return self:GetAttribute(attrid):Modifier()
end

function creature:SpellcastingAbilityModifier(spell)
	local override = self:GetSpellcastingAbilityModifierOverride(spell)
	if override ~= nil then
		return override
	end

	if spell == nil then
		local features = self:CalculateSpellcastingFeatures()
		if #features == 0 then
			return 0
		end

		return self:GetAttribute(features[1].attr):Modifier()
	end

	local feature = spell:try_get("spellcastingFeature")
	if feature ~= nil then
		return self:GetAttribute(feature.attr):Modifier()
	end

	return 0
end

--called by dmhub to get a descriptive summary of the character.
--[==[ DEAD_CODE - overridden by DMHub Game Rules\Character.lua:840
function creature:GetCharacterSummaryText()
	return "creature"
end
--]==]

--called by dmhub to summarize a creature's info in the lobby.
--[==[ DEAD_CODE - overridden by DMHub Game Rules\Character.lua:888
function creature:GetLobbySummaryText()
	return {}
end
--]==]

function creature:RaceOrMonsterType()
	return ""
end

function creature:GetCustomAttribute(attrInfo)
	local result = attrInfo:CalculateBaseValue(self)

	--note that attrInfo.id will be a guid.
	result = self:CalculateAttribute(attrInfo.id, result)
	return result
end

--[[ ALLEGIANCE: who counts as an ally or an enemy

Allegiance(viewerToken, otherToken) says how viewerToken regards otherToken: "ally",
"enemy" or "neither". Every rules check that asks "is that my ally / my enemy?" should
go through it (or the wrappers below), so an effect that changes allegiance works the
same for targeting, triggers and free strikes. Auras and flanking are the exceptions:
both start from plain IsFriend (same side), so an effect can take a creature out of
an Enemies aura or stop it flanking (e.g. Guise), but can never put an ally into an
Enemies aura or make an ally a flanker.

It starts from the engine's IsFriend (same side), then applies these custom attributes:

  On the creature being looked at (otherToken):
    "Count As Ally To Enemies"  > 0   everyone regards it as an ally.
    "Not Treated As Enemy"      > 0   anyone not already its ally regards it as neither
                                      (Guise).
  On the creature doing the looking (viewerToken); the value is a range in squares:
    "Count Allies as Enemies"   N     its allies within N squares are its enemies
                                      (Memory Thief, tiers 2-3).
    "Count Allies as Neutral"   N     its allies within N squares are neither
                                      (Memory Thief, tier 1).

A creature is always its own ally, and "as enemies" wins over "as neutral". New
content gets these rules by giving a creature one of the attributes in data. Add any
new kind of allegiance change here, not at a single call site.

Which helper to call:
  IsAllyOf(viewer, other)              ally-only checks ("ally" trigger subjects).
  IsEnemyOf(viewer, other)             enemy-only checks ("enemy" trigger subjects,
                                       free strikes, flanking, Enemies auras).
  IsFriendForTargeting(caster, target) choosing targets: true / false / nil (neither).
]]

--- Value of a named custom attribute on a token's creature, 0 when it has none.
--- @param token CharacterToken
--- @param attributeName string
--- @return number
local function AllegianceAttribute(token, attributeName)
    local props = token.properties
    if props == nil then
        return 0
    end
    return props:CalculateNamedCustomAttribute(attributeName) or 0
end

--- True when the viewer's range attribute (e.g. "Count Allies as Enemies") reaches otherToken.
--- @param viewerToken CharacterToken
--- @param otherToken CharacterToken
--- @param attributeName string
--- @return boolean
local function WithinAllegianceRange(viewerToken, otherToken, attributeName)
    local range = AllegianceAttribute(viewerToken, attributeName)
    if range <= 0 then
        return false
    end
    local viewerLoc = viewerToken.loc
    local otherLoc = otherToken.loc
    return viewerLoc ~= nil and otherLoc ~= nil and viewerLoc:DistanceInTiles(otherLoc) <= range
end

--- How viewerToken regards otherToken; see ALLEGIANCE above.
--- @param viewerToken CharacterToken|nil
--- @param otherToken CharacterToken|nil
--- @return "ally"|"enemy"|"neither"
function Allegiance(viewerToken, otherToken)
    if viewerToken == nil or otherToken == nil then
        return "neither"
    end
    if viewerToken.charid == otherToken.charid then
        return "ally"
    end

    --Runs first: a creature protecting itself this way beats the viewer's own effects.
    if AllegianceAttribute(otherToken, "Count As Ally To Enemies") > 0 then
        return "ally"
    end

    if not viewerToken:IsFriend(otherToken) then
        if AllegianceAttribute(otherToken, "Not Treated As Enemy") > 0 then
            return "neither"
        end
        return "enemy"
    end

    if WithinAllegianceRange(viewerToken, otherToken, "Count Allies as Enemies") then
        return "enemy"
    end
    if WithinAllegianceRange(viewerToken, otherToken, "Count Allies as Neutral") then
        return "neither"
    end
    return "ally"
end

--- True when viewerToken regards otherToken as an ally (see ALLEGIANCE).
--- @param viewerToken CharacterToken|nil
--- @param otherToken CharacterToken|nil
--- @return boolean
function IsAllyOf(viewerToken, otherToken)
    return Allegiance(viewerToken, otherToken) == "ally"
end

--- True when viewerToken regards otherToken as an enemy (see ALLEGIANCE).
--- @param viewerToken CharacterToken|nil
--- @param otherToken CharacterToken|nil
--- @return boolean
function IsEnemyOf(viewerToken, otherToken)
    return Allegiance(viewerToken, otherToken) == "enemy"
end

--- Allegiance for choosing targets, as a tri-state: true = ally, false = enemy,
--- nil = neither (not a valid ally target, not an enemy either). Compare strictly
--- (== true / == false): `not result` would read "neither" as an enemy.
--- @param casterToken CharacterToken|nil
--- @param targetToken CharacterToken|nil
--- @return boolean|nil
function IsFriendForTargeting(casterToken, targetToken)
    if casterToken == nil or targetToken == nil then
        return false
    end
    local allegiance = Allegiance(casterToken, targetToken)
    if allegiance == "ally" then
        return true
    elseif allegiance == "enemy" then
        return false
    end
    return nil
end

--Derived states like "winded" that aren't conditions, but which we still want to be
--usable as criteria strings. Game systems fill this in via creature.RegisterMatchString.
creature.matchStringPredicates = {}

--- @param viewingToken nil|CharacterToken
--- @param token nil|CharacterToken
--- @param str string
--- @return boolean
function creature:MatchesString(viewingToken, token, str)

    if string.starts_with(str, "~") then
        str = string.sub(str, 2)
        return not self:MatchesString(viewingToken, token, str)
    end

    str = string.lower(tostring(str))

    if viewingToken ~= nil then
        --IsFriendForTargeting is tri-state (nil = neither): a neutralized ally
        --matches neither "enemy" nor "ally", so both use strict comparisons.
        if str == "enemy" then
            return IsFriendForTargeting(viewingToken, token) == false
        end

        if str == "ally" or str == "friend" then
            return IsFriendForTargeting(viewingToken, token) == true
        end
    end

    if self:has_key("monster_type") and string.lower(self.monster_type) == str then
        return true
    end

    if self:has_key("keywords") then
        if self.keywords[str] then
            return true
        end
        for keyword,_ in pairs(self.keywords) do
            if string.lower(keyword) == str then
                return true
            end
        end
    end

    if str == string.lower(self:RaceOrMonsterType()) then
        return true
    end

    local monsterGroup = self:MonsterGroup()
    if monsterGroup ~= nil and string.find(string.lower(monsterGroup.name), str) then
        return true
    end

    if str == "minion" then
        return self.minion
    end

    local features = self:GetFeatures()
    local modifiers = self:GetActiveModifiers()
    if string.find(str, "*") then
        local pattern = string.gsub(str, "%*", ".*")
        for i=1,#features do
            if regex.Match(string.lower(features[i].name), pattern) then
                return true
            end
        end
        for i=1,#modifiers do
            if regex.Match(string.lower(modifiers[i].mod.name), pattern) then
                return true
            end
        end
    end

    for i=1,#features do
        if string.lower(features[i].name) == str then
            return true
        end
    end

    if str ~= "hidden" then --hack?
        for i=1,#modifiers do
            if string.lower(modifiers[i].mod.name) == str then
                return true
            end
        end
    end

    --Ongoing effects match by their own name, so an effect is found even when its
    --modifiers are named differently or it has none. Same "hidden" exclusion as above.
    if str ~= "hidden" then
        local ongoingEffects = self:ActiveOngoingEffects()
        if #ongoingEffects > 0 then
            local ongoingEffectsTable = GetTableCached("characterOngoingEffects") or {}
            local pattern = nil
            if string.find(str, "*") then
                pattern = string.gsub(str, "%*", ".*")
            end
            for i=1,#ongoingEffects do
                local info = ongoingEffectsTable[ongoingEffects[i].ongoingEffectid]
                if info ~= nil then
                    local effectName = string.lower(info.name)
                    if effectName == str or (pattern ~= nil and regex.Match(effectName, pattern)) then
                        return true
                    end
                end
            end
        end
    end

    local condition = CharacterCondition.conditionsByName[str]
    if condition ~= nil and self:HasCondition(condition.id) then
        return true
    end

    --Last resort: a derived state such as "winded", which isn't a condition and so
    --has to be tested by asking the creature directly.
    local predicate = creature.matchStringPredicates[string.gsub(str, "%s+", "")]
    if predicate ~= nil then
        return predicate(self) == true
    end

    return false
end

function creature:GetFeatures()
    local features = self:try_get("characterFeatures", {})
    return features
end

creature.helpSymbols = {
	__name = "creature",
	__sampleFields = {"hitpoints", "level"},

	self = {
		name = "Self",
		type = "creature",
		desc = "The creature this GoblinScript is running on.",
	},

	name = {
		name = "Name",
		type = "text",
		desc = "The monster type of the creature. For instance, Bandit, Goblin, Adult Red Dragon. Only valid for monsters, not characters.",
		seealso = {"Type","Subtype"},
		examples = {"OBJ.Type is Bandit" },
	},

	id = {
		name = "ID",
		type = "text",
		desc = "A unique identifier for the creature. Not intended to be human readable.",
	},

	type = {
		name = "Type",
		type = "text",
		desc = "The type of the creature. For instance, goblin or demon for monsters, or Elf or Human for characters.",
		seealso = {"Subtype"},
		examples = {"OBJ.Type is not undead", "OBJ.Type is Elf or OBJ.Type is Human" },
	},

	subtype = {
		name = "Subtype",
		type = "text",
		desc = "The subtype of the creature. For instance, Goblinoid or High Elf. Will be empty for creatures with no subtype.",
		seealso = {"Type"},
		examples = {"OBJ.Subtype is Goblinoid"},
	},

    altitudeindecitiles = {
        name = "AltitudeInDeciTiles",
        type = "number",
        desc = "The altitude of the creature measured in tenths of a tile high. This is the distance above ground zero of the bottom floor of the map the creature is on. This means that creatures on different floors can have their altitudes compared.",
        seealso = {"Altitude"},
    },

    x = {
        name = "X",
        type = "number",
        desc = "The X coordinate of the creature on the map, in tiles.",
        seealso = {"Y"},
    },

    y = {
        name = "Y",
        type = "number",
        desc = "The Y coordinate of the creature on the map, in tiles.",
        seealso = {"X"},
    },

    altitude = {
        name = "Altitude",
        type = "number",
        desc = "The altitude of the creature measured in tiles high. This is the distance above ground zero of the bottom floor of the map the creature is on. This means that creatures on different floors can have their altitudes compared.",
        seealso = {"AltitudeInDeciTiles"},
    },

    flooraltitude = {
        name = "Floor Altitude",
        type = "number",
        desc = "The altitude of the creature relative to the ground level of the floor they are on. 0 if the creature is on the ground. Useful for checking if a creature is airborne.",
        seealso = {"Altitude", "AltitudeInDeciTiles"},
    },

    distancebelowground = {
        name = "Distance Below Ground",
        type = "number",
        desc = "How many tiles below the ground or water surface the creature is. Applies to both burrowing and underwater swimming. 0 if the creature is at or above surface level.",
        seealso = {"Altitude", "Movement Type"},
    },

    height = {
        name = "Height",
        type = "number",
        desc = "The height (stature) of the creature measured in tiles tall.",
    },

	hitpoints = {
		name = "Hitpoints",
		type = "number",
		desc = "The current hitpoints of the creature.",
		deprecated = true,
		seealso = {"Maximum Hitpoints", "Temporary Hitpoints"},
		examples = {"OBJ.Hitpoints > 10", "OBJ.Hitpoints < OBJ.Maximum Hitpoints"},
	},

	maximumhitpoints = {
		name = "Maximum Hitpoints",
		type = "number",
		desc = "The maximum hitpoints of the creature.",
		deprecated = true,
		seealso = {"Hitpoints", "Temporary Hitpoints"},
		examples = {"OBJ.Maximum Hitpoints > 10", "OBJ.Hitpoints < OBJ.Maximum Hitpoints"},
	},

	weaponswielded = {
		name = "Weapons Wielded",
		type = "number",
		desc = "The number of weapons the creature is currently wielding in its hands.",
		deprecated = true,
		examples = {"Weapons Wielded = 1"},
	},

	twohanded = {
		name = "Two Handed",
		type = "boolean",
		desc = "True if the creature is currently wielding a two-handed weapon.",
		deprecated = true,
	},

	hasmainhanditem = {
		name = "Has Main Hand Item",
		type = "boolean",
		desc = "True if the creature is wielding an item in its primary hand.",
		deprecated = true,
	},

	hasoffhanditem = {
		name = "Has Off Hand Item",
		type = "boolean",
		desc = "True if the creature is wielding an item in its off hand.",
		deprecated = true,
	},

	mainhanditem = {
		name = "Main Hand Item",
		type = "equipment",
		desc = "The item the creature is wielding in its main hand, if any. Only valid if Has Main Hand Item is true.",
		deprecated = true,
		seealso = {"Has Main Hand Item", "Off Hand Item"},
	},

	offhanditem = {
		name = "Off Hand Item",
		type = "equipment",
		desc = "The item the creature is wielding in its off hand, if any. Only valid if Has Off Hand Item is true.",
		deprecated = true,
		seealso = {"Has Off Hand Item", "Main Hand Item"},
	},

	hasshield = {
		name = "Has Shield",
		type = "boolean",
		desc = "True if the creature has a shield, false otherwise.",
		deprecated = true,
		seealso = {"Light Armor", "Medium Armor", "Heavy Armor", "Unarmored"},
	},

	shield = {
		name = "Shield",
		type = "equipment",
		desc = "The shield the creature is wielding, if any. Only valid if Has Shield is true.",
		deprecated = true,
		seealso = {"Has Shield"},
	},


	shieldbonus = {
		name = "Shield Bonus",
		type = "number",
		desc = "The armor class increase afforded by the shield the creature is currently wielding. Zero if the creature is not using a shield.",
		deprecated = true,
		seealso = {"Shield", "Has Shield"},
	},

	hasarmor = {
		name = "Has Armor",
		type = "boolean",
		desc = "True if the creature is wearing armor, false otherwise.",
		deprecated = true,
		seealso = {"Has Shield", "Light Armor", "Medium Armor", "Heavy Armor", "Unarmored"},
	},

	armor = {
		name = "Armor",
		type = "equipment",
		desc = "The armor the creature is wearing, if any. Only valid if Has Armor is true.",
		deprecated = true,
		seealso = {"Has Armor"},
	},


	lightarmor = {
		name = "Light Armor",
		type = "boolean",
		desc = "True if the creature is wearing Light Armor, false otherwise.",
		seealso = {"Has Shield", "Has Armor", "Medium Armor", "Heavy Armor", "Unarmored"},
	},

	mediumarmor = {
		name = "Medium Armor",
		type = "boolean",
		desc = "True if the creature is wearing Medium Armor, false otherwise.",
		seealso = {"Has Shield", "Has Armor", "Light Armor", "Heavy Armor", "Unarmored"},
	},

	heavyarmor = {
		name = "Heavy Armor",
		type = "boolean",
		desc = "True if the creature is wearing Heavy Armor, false otherwise.",
		seealso = {"Has Shield", "Has Armor", "Light Armor", "Heavy Armor", "Unarmored"},
	},

	unarmored = {
		name = "Unarmored",
		type = "boolean",
		desc = "True if the creature is not wearing armor, false otherwise. If the creature is using a shield but not wearing any armor, this is true.",
		seealso = {"Has Shield", "Has Armor", "Light Armor", "Medium Armor", "Heavy Armor"},
	},

	armorclass = {
		name = "Armor Class",
		type = "number",
		desc = "The Armor Class of the creature.",
		deprecated = true,
		seealso = {},
		examples = {"OBJ.Armor Class > 10"},
	},

	proficiencybonus = {
		name = "Proficiency Bonus",
		type = "number",
		desc = "The Proficiency Bonus of the creature.",
		deprecated = true,
		seealso = {},
		examples = {"OBJ.Strength Modifier + OBJ.Proficiency Bonus"},
	},

	proficiencymodifier = {
		name = "Proficiency Modifier",
		type = "number",
		desc = "Synonym of Proficiency Bonus",
		deprecated = true,
		seealso = {},
		examples = {"OBJ.Strength Modifier + OBJ.Proficiency Modifier"},
	},

	chargedistance = {
		name = "Charge Distance",
		type = "number",
		desc = "The distance this creature has moved in a straight line to get to its current position, in squares. Only counts movement made on the current turn, and will always be 0 when not in combat. A mix of diagonal and straight-line movement will be counted as part of the charge as long as every step takes the creature closer to the target.",
		seealso = {},
		examples = {"Charge Distance >= 4"},
	},

	movementmultiplier = {
		name = "Movement Multiplier",
		type = "number",
		desc = "The creature's current movement multiplier. This multiplies how far they can move this round.",
		seealso = {},
	},

	movementtype = {
		name = "Movement Type",
		type = "text",
		desc = "The creature's current movement type. May be \"Walk\", \"Swim\", \"Fly\" etc",
		examples = {'Movement Type = "Fly"'},
	},

	inventoryweight = {
		name = "Inventory Weight",
		type = "number",
		desc = "The total weight of the creature's inventory items.",
		deprecated = true,
		examples = {"Inventory Weight >= Carrying Capacity"},
	},

	size = {
		name = "Size",
		type = "number",
		desc = "The size of this creature. 1 = 1T, 2 = 1S, 3 = 1M, 4 = 1L, 5 = 2, 6 = 3, 7 = 4, 8 = 5.",
		seealso = {"tilesize"},
		examples = {"Size <= 4"},
	},

    tilesize = {
        name = "Tile Size",
        type = "number",
        desc = "The size of this creature in terms of tiles occupied",
        seealso = {"size"},
    },

	yourturn = {
		name = "Your Turn",
		type = "boolean",
		desc = "True if combat is active and it is this creature's turn.",
		seealso = {},
		examples = {"5 when OBJ.Your Turn else 0"},
	},

	distance = {
		name = "Distance",
		type = "function",
		desc = "A function which is shown another creature and tells us the distance between them in squares.",
		examples = {"OBJ.Distance(target)"},
	},

	countnearbyenemies = {
		name = "Count Nearby Enemies",
		type = "function",
		desc = "A function which is shown a distance in squares and tells us the number of live enemy creatures within that distance of this creature. This can be given additional parameters after the distance to filter the criteria. Criteria can include monster groups, the names of features, ongoing effects, condition names such as \"Prone\", and states such as \"Winded\". Put a ~ in front of a criteria to invert it. Creatures can also be provided as parameters and those specific creatures will be excluded from the match. Additional parameters can also include a number, which acts as a maximum altitude difference in tiles between this creature and the nearby creature.",
		examples = {"OBJ.Count Nearby Enemies(1)", "OBJ.Count Nearby Enemies(1, 1)", "OBJ.Count Nearby Enemies(5, \"Goblin\")", "OBJ.Count Nearby Enemies(10, \"ally\")", "OBJ.Count Nearby Enemies(5, \"enemy\", \"Goblin\")", "OBJ.Count Nearby Enemies(1, \"Winded\")", "OBJ.Count Nearby Enemies(1, \"~Winded\")"},
	},

	countnearbyfriends = {
		name = "Count Nearby Friends",
		type = "function",
		desc = "A function which is shown a distance in squares and tells us the number of live allied creatures within that distance of this creature. This can be given additional parameters after the distance to filter the criteria. Criteria can include monster groups, the names of features, ongoing effects, condition names such as \"Prone\", and states such as \"Winded\". Put a ~ in front of a criteria to invert it. Creatures can also be provided as parameters and those specific creatures will be excluded from the match. Additional parameters can also include a number, which acts as a maximum altitude difference in tiles between this creature and the nearby creature.",
		examples = {"OBJ.Count Nearby Friends(5)", "OBJ.Count Nearby Friends(1, 1)", "OBJ.Count Nearby Friends(5, \"Winded\")"},
	},

	countnearbycreatures = {
		name = "Count Nearby Creatures",
		type = "function",
		desc = "A function which is shown a distance in squares and tells us the number of live creatures within that distance of this creature, counting height too (a creature far above or below is not nearby). This can be given additional parameters after the distance to filter the criteria. 'ally' and 'enemy' work, as do monster groups, the names of features and ongoing effects, condition names such as \"Prone\", and states such as \"Winded\". Put a ~ in front of a criteria to invert it. Creatures can also be provided as parameters and those specific creatures will be excluded from the match. Additional parameters can also include a number, which acts as a maximum altitude difference in tiles between this creature and the nearby creature.",
		examples = {"OBJ.Count Nearby Creatures(5)", "OBJ.Count Nearby Creatures(1, \"Enemy\", \"Goblin\") > 2", "OBJ.Count Nearby Creatures(1, 1, \"Enemy\")", "OBJ.Count Nearby Creatures(2, \"Enemy\", \"Winded\")", "OBJ.Count Nearby Creatures(5, \"Judged\")"},
	},

	countriders = {
		name = "Count Riders",
		type = "function",
		desc = "A function which is given a set of string criteria such as 'goblins' or 'crafty' and tells us how many riders we have that match that filter.",
        seealso = "Count Nearby Creatures",
		examples = {"OBJ.Count Riders('goblin', 'crafty')"},
	},

	includesconditionrider = {
		name = "Includes Condition Rider",
		type = "function",
		desc = "A function given a condition name and a condition rider name; true if the creature has that condition with that rider attached. The rider name may be omitted to test for any rider on the named condition.",
		examples = {"OBJ.Includes Condition Rider(\"Grabbed\", \"Let's Tussle\")"},
	},

	level = {
		name = "Level",
		type = "number",
		desc = "The Level of the creature. For monsters this is their Spellcasting Level.",
		seealso = {"Challenge Rating"},
		examples = {"1 when OBJ.Level < 5 else 2 when OBJ.Level < 12 else 3"},
	},

	challengerating = {
		name = "Challenge Rating",
		type = "number",
		desc = "The Challenge Rating of the creature. For characters this is their Character Level.",
		seealso = {"Level"},
		examples = {"1 when OBJ.Challenge Rating < 5 else 2 when OBJ.Challenge Rating < 12 else 3"},
	},

	cr = {
		name = "CR",
		type = "number",
		desc = "Synonym of Challenge Rating.",
		seealso = {"Level"},
		examples = {"1 when OBJ.CR < 5 else 2 when OBJ.CR < 12 else 3"},
	},

	spellsavedc = {
		name = "Spell Save DC",
		type = "number",
		desc = "The creature's Spellcasting Save DC. For multi-class characters this is the highest spellcasting ability modifier of any class they can cast spells in.",
		deprecated = true,
		seealso = {"Spellcasting Ability Modifier"},
	},

	spellcastingabilitymodifier = {
		name = "Spellcasting Ability Modifier",
		type = "number",
		desc = "The creature's Spellcasting Ability Modifier. For multi-class characters this is the highest spellcasting ability modifier of any class they can cast spells in.",
		deprecated = true,
		seealso = {"Proficiency Bonus"},
		examples = {"8 + OBJ.Proficiency Bonus + OBJ.Spellcasting Ability Modifier"},
	},

	spellcastingclasses = {
		name = "Spellcasting Classes",
		type = "number",
		desc = "The number of classes from which the creature has spellcasting abilities from. For instance, a Paladin 4/Wizard 2 would have a value of 2. This is generally used to ensure rules regarding multiclass spellcasting work correctly.",
		deprecated = true,
	},

	multiclass = {
		name = "Multiclass",
		type = "boolean",
		desc = "True for characters that have levels in multiple different classes.",
		deprecated = true,
		seealso = {"Monoclass"},
	},

	subclasses = {
		name = "Subclasses",
		type = "set",
		desc = "The subclasses this character has taken. None for monsters.",
	},

	summoned = {
		name = "Summoned",
		type = "boolean",
		desc = "True if this creature was summoned by another creature.",
	},

	summoner = {
		name = "Summoner",
		type = "creature",
		desc = "The creature that summoned this creature.\n\n<color=#ffaaaa><i>This field is only available for creatures that were summoned by another creature using a spell or ability.</i></color>",
	},

	conditioncaster = {
		name = "ConditionCaster",
		type = "function",
		desc = "Given the name of a condition or ongoing effect, will return the creature that cast that condition or ongoing effect on this creature.",
	},

    squadcaster = {
        name = "SquadCaster",
        type = "function",
        desc = "Given the name of an ongoing effect, will return the squad that cast that ongoing effect on this creature.",
    },

    squadlivemembers = {
        name = "SquadLiveMembers",
        type = "function",
        desc = "Given the name of a squad, will return the number of members who are alive.",
    },

	conditions = {
		name = "Conditions",
		type = "set",
		desc = "The names of any conditions affecting the creature.",
		examples = {'Conditions has "Poisoned"'},
	},

	ongoingeffects = {
		name = "Ongoing Effects",
		type = "set",
		desc = "The names of any ongoing effects affecting the creature.",
		examples = {'Ongoing Effects has "Rage"'},
	},

	abilitiesusedthisround = {
		name = "Abilities Used This Round",
		type = "set",
		desc = "The names of the abilities the creature has used in the current combat round. Empty outside combat.",
		examples = {'Abilities Used This Round has Ability.Name'},
	},
	
	stacks = {
		name = "Stacks",
		type = "function",
		desc = "Given the name of an ongoing effect, provides the number of stacks of that effect.",
		examples = {},
	},

	itemcount = {
		name = "ItemCount",
		type = "function",
		desc = "Given the name of an item, provides how many of it the creature carries, counting equipped copies.",
		examples = {'ItemCount("Bluepowder Barrel") < Might'},
	},

    casterset = {
        name = "CasterSet",
        type = "function",
        desc = "The set of creatures that cast this ongoing effect on the creature.",
        examples = {"Self.CasterSet('Pain for Pain') has target"},
    },

	proficient = {
		name = "Proficient",
		type = "function",
		desc = "Given the name of a skill, an item, or item category will be true if the creature has proficiency with it, and false otherwise.",
		deprecated = true,
		examples = {'Proficient("Acrobatics")', 'Proficient("Heavy Armor")', 'Proficient("Longsword")', 'Proficient("Lyre")'},
	},

	skillmodifier = {
		name = "Skill Modifier",
		type = "function",
		desc = "Given the name of a skill, will return the creature's modifier for checks made using that skill.",
		deprecated = true,
		examples = {'Skill Modifier("Acrobatics")'},
	},

	savemodifier = {
		name = "Save Modifier",
		type = "function",
		desc = "Given the name of an attribute, will return the creature's modifier for saving throws made using that attribute.",
		deprecated = true,
		examples = {'Save Modifier("dex")'},
	},

	conditionimmunities = {
		name = "Condition Immunities",
		type = "set",
		desc = "The conditions that this creature is immune to.",
		examples = {'Creature.Condition Immunities has "Paralyzed"'},
	},

	combatround = {
		name = "Combat Round",
		type = "number",
		desc = "The number of the current combat round. 0 if not in combat.",
		examples = {'Combat Round = 1'},
	},

	languages = {
		name = "Languages",
		type = "set",
		desc = "The languages this creature knows.",
		examples = {'Languages has "Common"'},
	},

	mounted = {
		name = "Mounted",
		type = "boolean",
		desc = "True if this creature is mounted on another creature.",
	},

	mount = {
		name = "Mount",
		type = "creature",
		desc = "The mount this creature is riding.\n\n<color=#ffaaaa><i>This field is only available for creatures for which the <b>Mounted</b> field is true.</i></color>",
	},

    hiddenthisturn = {
        name = "Hidden This Turn",
        type = "boolean",
        desc = "True if the creature has been hidden this turn.",
    },

	ongoingdc = {
		name = "Ongoing DC",
		type = "text",
		desc = "The DC of the creatures current ongoing effect",
		deprecated = true,
		examples = {"ongoingDC('Stealth') > target.passive(\"perception\")" },
	},

	passive = {
		name = "Passive",
		type = "text",
		desc = "Get a passive mod of a creature",
		deprecated = true,
		examples = {"target.passive(\"perception\") > 25"},
	},

	lastcaster = {
		name = "Last Caster",
		type = "creature",
		desc = "The creature to last cast a spell causing a saving throw on current creature",
	},

	movementspeed = {
		name = "Movement Speed",
		type = "number",
		desc = "The distance this creature can move in a round, in squares.",
	},

	movedthisturn = {
		name = "Moved This Turn",
		type = "number",
		desc = "The distance this creature has moved this turn. This will be 0 when not in combat, and equal to how far you moved on your last turn otherwise.",
	},

	resources = {
		name = "Resources",
		type = "resources",
		desc = "The resources this creature has available.",
		examples = {"Resources.Standard Action > 0"},
	},

    numberofcreaturesgrabbed = {
        name = "Number of Creatures Grabbed",
        type = "number",
        desc = "The number of creatures currently grabbed by this creature.",
    },

    grabbedcreatures = {
        name = "Grabbed Creatures",
        type = "creatureset",
        desc = "The set of creatures currently grabbed by this creature.",
        examples = {'GrabbedCreatures.Highest("Size") >= 2'},
    }
}


--- @param token CharacterToken
--- @param nearby CharacterToken
--- @param criteria string[]
local function NearbyTokenMatchesCriteria(token, nearby, criteria)
    local matches = true
    for j = 1, #criteria do
        if criteria[j] == nil then
            break
        elseif type(criteria[j]) == "string" then
            matches = nearby.properties:MatchesString(token, nearby, criteria[j])
        elseif type(criteria[j]) == "table" then
            --finding a creature means we exclude it from possible targets.
            matches = (criteria[j] ~= nearby.properties)
        elseif type(criteria[j]) == "number" then
            --maximum altitude delta in tiles between this creature and the nearby creature.
            local selfAlt = token.altitudeInDeciTiles or 0
            local nearbyAlt = nearby.altitudeInDeciTiles or 0
            matches = math.abs(selfAlt - nearbyAlt) <= criteria[j] * 10
        end

        if not matches then
            break
        end
    end

    if matches and nearby.properties:IsDead() then
        matches = false
    end

    return matches
end

--Public so the square versions of Count Nearby Friends (in MCDMMonster.lua)
--filter creatures the same way the creature versions below do.
creature.NearbyTokenMatchesCriteria = NearbyTokenMatchesCriteria

local countriders = function(c, criteria)
    return function(distance, x, y, w, z, xx, yy, ww, zz)
        local token = dmhub.LookupToken(c)
        if token == nil then
            return 0
        end

        criteria = criteria or {}
        criteria[#criteria+1] = x
        criteria[#criteria+1] = y
        criteria[#criteria+1] = w
        criteria[#criteria+1] = z
        criteria[#criteria+1] = xx
        criteria[#criteria+1] = yy
        criteria[#criteria+1] = ww
        criteria[#criteria+1] = zz

        for i=1,#criteria do
            if type(criteria[i]) == "function" then
                criteria[i] = criteria[i]("self")
            end
        end

        local count = 0
        local nearbyTokens = dmhub.allTokens
        local charid = token.charid
        for i, nearby in ipairs(nearbyTokens) do
            if nearby.mountedOn == charid then
                local matches = NearbyTokenMatchesCriteria(token, nearby, criteria)
                if matches then
                    count = count + 1
                end
            end
        end

        return count
    end
end



local countnearbycreatures = function(c, criteria)
    return function(distance, x, y, w, z, xx, yy, ww, zz)
        local token = dmhub.LookupToken(c)
        if token == nil then
            return 0
        end

        criteria = criteria or {}
        criteria[#criteria+1] = x
        criteria[#criteria+1] = y
        criteria[#criteria+1] = w
        criteria[#criteria+1] = z
        criteria[#criteria+1] = xx
        criteria[#criteria+1] = yy
        criteria[#criteria+1] = ww
        criteria[#criteria+1] = zz

        for i=1,#criteria do
            if type(criteria[i]) == "function" then
                criteria[i] = criteria[i]("self")
            end
        end

        local count = 0
        local nearbyTokens = token:GetNearbyTokens(distance)

        for i, nearby in ipairs(nearbyTokens) do
            local matches = NearbyTokenMatchesCriteria(token, nearby, criteria)

            if matches then
                count = count + 1
            end
        end

        return count
    end
end


--The lookup symbols mapping a creature to goblinscript.
--also see CustomAttributes which modifies this table on table refresh.
creature.lookupSymbols = {
	self = function(c)
		return c
	end,

	debuginfo = function(c)
		return string.format("creature: %s", creature.GetTokenDescription(dmhub.LookupToken(c)))
	end,

	datatype = function(c)
		return "creature"
	end,

	id = function(c)
		local token = dmhub.LookupToken(c)
		if token ~= nil then
			return Utils.HashGuidToNumber(token.charid)
		end

		return nil
	end,

	always = function(c)
		return 1
	end,

	never = function(c)
		return 0
	end,

	name = function(c)
		return c:try_get("monster_type", "")
	end,

	type = function(c)
        return c:RaceOrMonsterType()
	end,

	subtype = function(c)
		return c:try_get("monster_subtype", "")
	end,

    altitudeindecitiles = function(c)
		local token = dmhub.LookupToken(c)
		if token ~= nil then
			return token.altitudeInDeciTiles
		end

        return 0
    end,

    x = function(c)
        local token = dmhub.LookupToken(c)
        if token ~= nil and token.loc ~= nil then
            return token.loc.x
        end
        return 0
    end,

    y = function(c)
        local token = dmhub.LookupToken(c)
        if token ~= nil and token.loc ~= nil then
            return token.loc.y
        end
        return 0
    end,

    altitude = function(c)
		local token = dmhub.LookupToken(c)
		if token ~= nil then
			return token.altitude
		end

        return 0
    end,

    flooraltitude = function(c)
		local token = dmhub.LookupToken(c)
		if token ~= nil then
			return token.floorAltitude
		end

        return 0
    end,

    distancebelowground = function(c)
        local token = dmhub.LookupToken(c)
        if token ~= nil then
            return token.distanceBelowGround
        end
        return 0
    end,

    height = function(c)
		local token = dmhub.LookupToken(c)
		if token ~= nil then
			return token.characterHeight
		end
        
        return 1
    end,

	resources = function(c)
		return CharacterResourceCollection.CreateFromCreature(c)
	end,

    numberofcreaturesgrabbed = function(c)
        return c:try_get("_tmp_numberOfCreaturesGrabbed", 0)
    end,

    grabbedcreatures = function(c)
        local result = CreatureSet.new{}
        c:VisitConditionCasterSource(function(conditionid, targetToken)
            if conditionid == g_grabbedCondition then
                result:Add(targetToken.properties)
            end
        end)
        return result
    end,

	hitpoints = function(c)
		return c:CurrentHitpoints()
	end,

	maximumhitpoints = function(c)
		return c:MaxHitpoints()
	end,

	temporaryhitpoints = function(c)
		return c:TemporaryHitpoints()
	end,

	weaponswielded = function(c)
		return c:NumberOfWeaponsWielded()
	end,

	twohanded = function(c)
		return c:WieldingTwoHanded()
	end,

	hasmainhanditem = function(c)
		return c:GetEquipmentItemInSlot(string.format("mainhand%d", c.selectedLoadout)) ~= nil
	end,

	hasoffhanditem = function(c)
		return c:GetEquipmentItemInSlot(string.format("offhand%d", c.selectedLoadout)) ~= nil
	end,

	mainhanditem = function(c)
		return c:GetEquipmentItemInSlot(string.format("mainhand%d", c.selectedLoadout))
	end,

	offhanditem = function(c)
		return c:GetEquipmentItemInSlot(string.format("offhand%d", c.selectedLoadout))
	end,

	hasshield = function(c)
		return c:GetShield() ~= nil
	end,

	shield = function(c)
		return c:GetShield()
	end,

	shieldbonus = function(c)
		local shield = c:GetShield()
		if shield == nil then
			return 0
		end

		return shield.armorClassModifier
	end,

	armor = function(c)
		return c:GetArmor()
	end,

	lightarmor = function(c)
		return c:GetArmorCategory() == "Light Armor"
	end,

	mediumarmor = function(c)
		return c:GetArmorCategory() == "Medium Armor"
	end,

	heavyarmor = function(c)
		return c:GetArmorCategory() == "Heavy Armor"
	end,

	unarmored = function(c)
		return c:GetArmorCategory() == nil
	end,

	hasarmor = function(c)
		return c:GetArmorCategory() ~= nil
	end,

	armorclass = function(c)
		return c:ArmorClass()
	end,

	spellsavedc = function(c)
		return GameSystem.CalculateSpellSaveDC(c)
	end,

	spellcastingabilitymodifier = function(c)
		return c:SpellcastingAbilityModifier()
	end,

	spellcastingclasses = function(c)
		local features = c:CalculateSpellcastingFeatures()
		local result = #features
		return c:CalculateAttribute('spellcastingClasses', result)
	end,
	
	proficiencybonus = function(c)
		return c:ProficiencyBonus()
	end,

	--alias of proficiency bonus.
	proficiencymodifier = function(c)
		return c:ProficiencyBonus()
	end,

	chargedistance = function(c)
		local token = dmhub.LookupToken(c)
		if token ~= nil then
			return token.chargeDistance
		end

		return 0
	end,

	movementspeed = function(c)
		return c:CurrentMovementSpeed()
	end,

	movedthisturn = function(c)
		local result = c:DistanceMovedThisTurnInFeet()
		return c:DistanceMovedThisTurnInFeet()
	end,

	movementmultiplier = function(c)
		return c:MovementMultiplier()
	end,

	movementtype = function(c)
		--Walk vs swim comes from where the creature stands, not the stored value.
		--Other stored types are returned as is: CurrentMoveType reads speeds for
		--them, and speed modifiers may test Movement Type (Earth Sink) -- a loop.
		local stored = c.currentMoveType
		if stored == "walk" or stored == "swim" then
			return c:CurrentMoveType()
		end
		return stored
	end,

	inventoryweight = function(c)
		return c:GetInventoryWeight()
	end,

	size = function(c)
		return c:GetCalculatedCreatureSizeAsNumber()
	end,

	tilesize = function(c)
		local token = dmhub.LookupToken(c)
		if token ~= nil and token.valid then
            return token.tileSize
		end

		local num = c:GetBaseCreatureSizeNumber()
		if num ~= nil then
			return math.max(1, num - 3)
		end

		return 3
	end,



	yourturn = function(c)
		return cond(c:IsOurTurn(), 1, 0)
	end,

	distance = function(c)
		return function(other)
			local a = dmhub.LookupToken(c)
			local b = dmhub.LookupToken(other)
			if a == nil or b == nil or (not a.valid) or (not b.valid) then
				return nil
			end

			local result = a:Distance(b)
            return result
		end
	end,

	countnearbyenemies = function(c)
        return countnearbycreatures(c, {"enemy"})
    end,

	countnearbyfriends = function(c)
        return countnearbycreatures(c, {"ally"})
    end,

	countnearbycreatures = countnearbycreatures,

    countriders = countriders,

	includesconditionrider = function(c)
		return function(conditionName, riderName)
			conditionName = string.lower(conditionName)
			riderName = riderName ~= nil and string.lower(riderName) or nil
			local inflicted = c:try_get("inflictedConditions")
			if inflicted == nil then
				return false
			end
			local conditionsTable = GetTableCached(CharacterCondition.tableName)
			local ridersTable = GetTableCached(CharacterCondition.ridersTableName)
			for condid, entry in pairs(inflicted) do
				local condInfo = conditionsTable[condid]
				if condInfo ~= nil and string.lower(condInfo.name) == conditionName and entry.riders ~= nil then
					if riderName == nil then
						return #entry.riders > 0
					end
					for _, riderid in ipairs(entry.riders) do
						local riderInfo = ridersTable[riderid]
						if riderInfo ~= nil and string.lower(riderInfo.name) == riderName then
							return true
						end
					end
				end
			end
			return false
		end
	end,

	summoned = function(c)
		local token = dmhub.LookupToken(c)
		if token == nil then
			return false
		end

		local summonerid = token.summonerid
		return summonerid ~= nil		
	end,

	summoner = function(c)
		local token = dmhub.LookupToken(c)
		if token == nil then
			return nil
		end

		local summonerid = token.summonerid
		if summonerid == nil then
			return nil
		end

		local summoner = dmhub.GetCharacterById(summonerid)
		if summoner ~= nil then
			return summoner.properties
		end

		return nil
	end,

    squadcaster = function(c)
        return function(condname)
			condname = string.lower(condname)

			local seqFound = -1
			local result = nil

			local ongoingEffectsTable = GetTableCached("characterOngoingEffects")
			local ongoingEffects = c:ActiveOngoingEffects()
			local conditionsTable = GetTableCached(CharacterCondition.tableName)
			for i,effectInfo in ipairs(ongoingEffects) do
				if effectInfo.seq > seqFound and effectInfo:try_get("casterInfo") ~= nil then
					local ongoingEffectInfo = ongoingEffectsTable[effectInfo.ongoingEffectid]
					local cond = conditionsTable[ongoingEffectInfo.condition]
					if (cond ~= nil and string.lower(cond.name) == condname) or string.lower(ongoingEffectInfo.name) == condname then
                        return effectInfo.casterInfo.minionSquad
					end
				end
			end

			return result
        end
    end,

    squadlivemembers = function(c)
        return function(squadid)
            local entry = creature.GetMinionSquadInfoForNamedSquad(squadid)
            if entry == nil then
                return 0
            end

            return entry.liveMinions or 0
        end
    end,

	--Casters are looked up with GetCharacterById, not GetTokenById: a dead
	--creature is a despawned corpse, which GetTokenById cannot see, and
	--formulas like "not Grabber.dead" need the dead caster to be found.
	conditioncaster = function(c)
		return function(condname)
			condname = string.lower(condname)

			local seqFound = -1
			local result = nil

			local ongoingEffectsTable = GetTableCached("characterOngoingEffects")
			local ongoingEffects = c:ActiveOngoingEffects()
			local conditionsTable = GetTableCached(CharacterCondition.tableName)
			for i,effectInfo in ipairs(ongoingEffects) do
				if effectInfo.seq > seqFound and effectInfo:try_get("casterInfo") ~= nil then
					local ongoingEffectInfo = ongoingEffectsTable[effectInfo.ongoingEffectid]
					local cond = conditionsTable[ongoingEffectInfo.condition]
					if (cond ~= nil and string.lower(cond.name) == condname) or string.lower(ongoingEffectInfo.name) == condname then
						seqFound = effectInfo.seq
						local casterTok = dmhub.GetCharacterById(effectInfo.casterInfo.tokenid)
						if casterTok ~= nil then
							result = GenerateSymbols(casterTok.properties)
						end
					end
				end
			end

			if result ~= nil then
				return result
			end

			for key,entry in pairs(c:try_get("inflictedConditions") or {}) do
				local cond = conditionsTable[key]
				if cond ~= nil and string.lower(cond.name) == condname  and entry.casterInfo ~= nil then
					local casterTok = dmhub.GetCharacterById(entry.casterInfo.tokenid)
					if casterTok ~= nil then
						result = GenerateSymbols(casterTok.properties)
					end
				end
			end

			return result
		end
	end,

	conditions = function(c)

		local result = {}
		local ongoingEffectConditions = {}
		local ongoingEffects = c:ActiveOngoingEffects()
		if #ongoingEffects > 0 then
			local ongoingEffectsTable = GetTableCached("characterOngoingEffects")
			for i,cond in ipairs(ongoingEffects) do
				local ongoingEffectInfo = ongoingEffectsTable[cond.ongoingEffectid]
				--if this ongoing effect has an underlying condition then record us having that condition since conditions can also have modifiers.
				if ongoingEffectInfo.condition ~= 'none' then
					ongoingEffectConditions[ongoingEffectInfo.condition] = true
				end
			end
		end

		local conditionsTable = GetTableCached(CharacterCondition.tableName)

        --get bestowed conditions and calculated conditions.
        local conditions = rawget(c, "_tmp_directConditions")
        if conditions ~= nil then
            for condid,_ in pairs(conditions) do
                local conditionInfo = conditionsTable[condid]
                if conditionInfo ~= nil then
                    result[#result+1] = conditionInfo.name
                end
            end
        end

        conditions = rawget(c, "_tmp_calculatedConditions")
        if conditions ~= nil then
            for condid,_ in pairs(conditions) do
                local conditionInfo = conditionsTable[condid]
                if conditionInfo ~= nil then
                    result[#result+1] = conditionInfo.name
                end
            end
        end

		--we have a table of conditions based on ongoing effects, add any of their modifiers.
		for k,_ in pairs(ongoingEffectConditions) do
			local conditionInfo = conditionsTable[k]
			if conditionInfo ~= nil then
				result[#result+1] = conditionInfo.name
			end
		end

		local inflictedConditions = c:get_or_add("inflictedConditions", {})
		for condid,_ in pairs(inflictedConditions) do
			local conditionInfo = conditionsTable[condid]
			if conditionInfo ~= nil then
				result[#result+1] = conditionInfo.name
			end
		end

		--the same condition can be reached by several of the paths above, so de-duplicate
		--while preserving the order we first saw each name in.
		local seen = {}
		local uniqueResult = {}
		for _,name in ipairs(result) do
			local key = string.lower(name)
			if seen[key] == nil then
				seen[key] = true
				uniqueResult[#uniqueResult+1] = name
			end
		end

		return StringSet.new{
			strings = uniqueResult,
		}

	end,

	ongoingeffects = function(c)

		local ongoingEffectsTable = GetTableCached("characterOngoingEffects")

		local strings = {}
		for i,effect in ipairs(c:ActiveOngoingEffects()) do
			local info = ongoingEffectsTable[effect.ongoingEffectid]
			if info ~= nil then
				strings[#strings+1] = info.name
			end
		end

		return StringSet.new{
			strings = strings,
		}
	end,

	abilitiesusedthisround = function(c)
		local strings = {}
		for name,_ in pairs(c:AbilitiesUsedThisRound()) do
			strings[#strings+1] = name
		end

		return StringSet.new{
			strings = strings,
		}
	end,

	stacks = function(c)
		return function(name)
			name = string.lower(name)
			local ongoingEffectsTable = GetTableCached("characterOngoingEffects")

			local strings = {}
			for i,effect in ipairs(c:ActiveOngoingEffects()) do
				local info = ongoingEffectsTable[effect.ongoingEffectid]
				if info ~= nil and string.lower(info.name) == name then
					return effect.stacks or 1
				end
			end	

			return 0
		end
	end,

	--Counts carried and equipped items whose name matches, ignoring case.
	itemcount = function(c)
		return function(name)
			if type(name) ~= "string" then
				return 0
			end
			name = string.lower(name)
			local gearTable = GetTableCached(equipment.tableName)

			local itemids = {}
			for itemid,_ in pairs(c:try_get("inventory", {})) do
				itemids[itemid] = true
			end
			for _,equipid in pairs(c:try_get("equipment", {})) do
				if type(equipid) == "string" then
					itemids[equipid] = true
				end
			end

			local total = 0
			for itemid,_ in pairs(itemids) do
				local item = gearTable[itemid]
				if item ~= nil and type(item.name) == "string" and string.lower(item.name) == name then
					total = total + c:GetItemQuantityIncludingEquipment(itemid)
				end
			end
			return total
		end
	end,

    casterset = function(c)
        return function(effectName)
            local result = CreatureSet.new{}
            local ongoingEffects = c:try_get('ongoingEffects')
            if ongoingEffects == nil then
                return result
            end

            effectName = string.lower(effectName)

            local effectid = nil

            local effectsTable = GetTableCached("characterOngoingEffects") or {}
            for key,effect in unhidden_pairs(effectsTable) do
                if string.lower(effect.name) == string.lower(effectName) then
                    effectid = key
                    break
                end
            end

            if effectid == nil then
                return result
            end

            for _,effect in ipairs(ongoingEffects) do
                if effect.ongoingEffectid == effectid and effect:has_key("casterSet") then
                    for key,_ in pairs(effect.casterSet) do
                        local caster = dmhub.GetTokenById(key)
                        if caster ~= nil then
                            result:Add(caster.properties)
                        end
                    end
                end
            end

            return result
        end
    end,

	proficient = function(c)
		return function(skillid)			
			--look to see if it's an item we may be proficient in.
			local itemid = LookupObjectIdInTableByName("tbl_Gear", skillid)
			if itemid ~= nil then
				local gearTable = GetTableCached('tbl_Gear')
				local itemInfo = gearTable[itemid]
				if itemInfo ~= nil then
					return c:ProficientWithItem(itemInfo)
				end
			end

			--maybe it's an equipment category -- we also check for supersets.
			itemid = LookupObjectIdInTableByName(EquipmentCategory.tableName, skillid)
			if itemid ~= nil then
				local profs = c:EquipmentProficienciesKnown()
				local dataTable = GetTableCached(EquipmentCategory.tableName) or {}
				local count = 0
				while dataTable[itemid] ~= nil and count < 4 do
					
					if profs[itemid] then
						return true
					end

					itemid = dataTable[itemid]:try_get("superset")
					count = count+1
				end
			end

			itemid = LookupObjectIdInTableByName(Skill.tableName, skillid)
			if itemid ~= nil then
				local skillsTable = GetTableCached(Skill.tableName)
				if skillsTable[itemid] ~= nil then
					return c:ProficientInSkill(skillsTable[itemid])
				end
			end


			return false
			
		end
	end,

	languages = function(c)
		local langs = c:LanguagesKnown()
		local result = {}
		local languagesTable = GetTableCached("languages")
		for k,_ in pairs(langs) do
			local lang = languagesTable[k]
			if lang ~= nil then
				result[#result+1] = lang.name
			end
		end

		return StringSet.new{
			strings = result,
		}
	end,

	mounted = function(c)
		local token = dmhub.LookupToken(c)
		if token == nil then
			return false
		end

		return token.mount ~= nil
	end,

	mount = function(c)
		local token = dmhub.LookupToken(c)
		if token == nil or token.mount == nil then
			return nil
		end

		return token.mount.properties
	end,

    hiddenthisturn = function(c)
        local hiddenid = c:try_get("_tmp_hiddenTurnId")
        if hiddenid == nil then
            return false
        end

        local q = dmhub.initiativeQueue
        if q ~= nil and not q.hidden then
            local id = q:GetTurnId()
            --Something took away this creature's hidden benefits for the rest of this turn
            --(creature:LoseHiddenBenefits), so it no longer counts as hidden this turn.
            if c:try_get("hiddenBenefitsLostTurnId") == id then
                return false
            end
            return hiddenid == id
        end

        return false
    end,    

	lastcaster = function(c)
		local casterID = c:try_get("casterid", nil)
		if casterID ~= nil then	
			local casterCreature = dmhub.GetTokenById(casterID).properties
			return casterCreature
		end
		return nil
	end,

	ongoingdc = function(c)
		return function(ongoingName)
			local ongoingEffectsTable = GetTableCached("characterOngoingEffects")
	
			local DCout = 0
	
			local strings = {}
			for i, effect in ipairs(c:ActiveOngoingEffects()) do
				local info = ongoingEffectsTable[effect.ongoingEffectid]
				if info ~= nil and info.name == ongoingName then
					DCout = effect:try_get('ongoingDC', DCout)
				end
			end
	
			return DCout
		end
	end,

	passive = function(c)
		return function(passiveName)
			local passiveMod = 0
	
			for i, skillInfo in ipairs(Skill.PassiveSkills) do
				if skillInfo.id == passiveName then
					passiveMod = c:PassiveMod(skillInfo)
				end
			end
	
			return passiveMod
		end
	end,

	skillmodifier = function(c)
		return function(skillName)
			skillName = skillName:gsub("%s+", "")
			skillName = string.lower(skillName)
			for i, skillInfo in ipairs(Skill.SkillsInfo) do
				if skillName == string.lower(skillInfo.name):gsub("%s+", "") then
					return c:SkillMod(skillInfo)
				end
			end

			return 0
		end
	end,

	savemodifier = function(c)
		return function(saveid)
			saveid = string.lower(saveid)
			if creature.savingThrowInfo[saveid] == nil then
				return 0
			end

			return c:SavingThrowMod(saveid)

		end
	end,

	conditionimmunities = function(c)

		local conditionsTable = GetTableCached(CharacterCondition.tableName)
		local items = {}
		local immunities = c:GetConditionImmunities()
		for k,_ in pairs(immunities) do
			local condition = conditionsTable[k]
			if condition ~= nil then
				items[#items+1] = condition.name
			end
		end

		return StringSet.new{
			strings = items
		}
	end,

	combatround = function(c)
		local q = dmhub.initiativeQueue
		if q == nil or q.hidden then
			return 0
		end

		return GetCombatRound(q) + 1
	end,

	__is__ = function(c)
		return function(s)
            if type(s) == "string" then
                local _ = g_profileIsOnToken.Begin
                s = string.lower(s)

                if c:MatchesString(nil, nil, s) then
                local _ = g_profileIsOnToken.End
                    return true
                end
                local _ = g_profileIsOnToken.End
            end
            return false
		end
	end,

}

--add movement types.
for _,movementType in ipairs(creature.movementTypeInfo) do
	local key = string.lower(string.format("%sspeed", movementType.verb))
	local name = string.format("%s Speed", movementType.verb)

	creature.lookupSymbols[key] = function(c)
		return c:GetSpeed(movementType.id)
	end

	local seealso = {}
	for _,otherType in ipairs(creature.movementTypeInfo) do
		local otherName = string.format("%s Speed", otherType.verb)
		seealso[#seealso+1] = otherName
	end

	creature.helpSymbols[key] = {
		name = name,
		type = "number",
		desc = string.format("The %s of the creature, in squares per round. 0 if the creature does not have a %s.", name, name),
		seealso = seealso,
	}
end

--mod tool for making a derived state usable as a criteria string in
--Count Nearby Creatures / Count Nearby Enemies / Count Riders / the "is" operator.
--Use the following fields:
-- name: the criteria string, e.g. "winded"
-- match: function(creature) that returns true if the creature is in that state
function creature.RegisterMatchString(entry)
	local key = string.lower(string.gsub(entry.name, "%s+", ""))
	creature.matchStringPredicates[key] = entry.match
end

--symbols registered with global = true read party/game-wide state (hero
--tokens, malice) rather than the creature they are evaluated on. Consumers
--(e.g. rail script buttons) use this to know a formula still means
--something with no character selected.
creature.globalSymbols = {}

--mod tool for adding new Goblin Script symbols
--Use the following fields:
-- symbol: string symbol name
-- lookup: function to insert in lookupsymbols, runs in GoblinScript
-- help: (optional) corresponding helpsymbols input
-- global: (optional) true if the symbol reads game-wide state, not the creature
function creature.RegisterSymbol(newSymbol)
	local key = newSymbol.symbol
	creature.lookupSymbols[key] = newSymbol.lookup
	if newSymbol.global then
		creature.globalSymbols[key] = true
	end
	if newSymbol.help ~= nil then
		creature.helpSymbols[key] = newSymbol.help
		character.helpSymbols[key] = creature.helpSymbols[key]
		monster.helpSymbols[key] = creature.helpSymbols[key]
	end
	character.lookupSymbols[key] = creature.lookupSymbols[key]
	monster.lookupSymbols[key] = creature.lookupSymbols[key]
end

--called by dmhub to see the symbols this creature has.
function GenerateSymbols(self, symbolTable)
	if self == nil and symbolTable == nil then
		return nil
	end

	return function(symbol)
		if symbolTable ~= nil then
			local sym = symbolTable[symbol]
			if sym ~= nil then
				return sym
			end
		end

		if self == nil then
			return nil
		end

		local fn = self.lookupSymbols[symbol]
		if fn ~= nil then
			return fn(self)
		end

		return nil
	end
end

function creature:GetLevelInClass(classid)
	for i,classEntry in ipairs(self:try_get("classes", {})) do
		if classEntry.classid == classid then
			return classEntry.level
		end
	end

	return 0
end

function creature:LookupSymbol(symbolTable)
	return GenerateSymbols(self, symbolTable)
end

--- Starts this creature's turn: start-of-turn triggers and aura and effect expiry.
--- options is passed only by the Monster AI, which must not act until the turn
--- start has played out:
---   aiActivityId: tags the turn start's events, so a hero prompt they raise holds
---     the AI until the player answers it and the cast it starts finishes.
---   onComplete: called once BeginTurn has finished, even if a trigger errored.
---     Prompts its triggers raised may still be open; the AI waits on those
---     because they carry aiActivityId.
--- @param options? {aiActivityId: string|nil, onComplete: fun()|nil}
function creature:BeginTurn(options)
	local aiActivityId = options ~= nil and options.aiActivityId or nil
	local onComplete = options ~= nil and options.onComplete or nil

	--just in case some linger.
	self:ClearMomentaryOngoingEffects()

	local token = dmhub.LookupToken(self)
    local order = 1
    local initiativeid = nil

    if token ~= nil then
		initiativeid = InitiativeQueue.GetInitiativeId(token)
	    local tokens = InitiativeQueue.GetTokensForInitiativeId(initiativeid)
        if tokens ~= nil then
            for i,tok in ipairs(tokens) do
                if tok.charid == token.charid then
                    order = i
                    break
                end
            end
        end
    end

	dmhub.Coroutine(function()
        --Tell the Monster AI this turn start is over, even if something below errors.
        coroutine.atexit(onComplete)

        --The initiative queue has already advanced to this creature's turn before
        --BeginTurn runs, so effects/auras that expire "at the start of this creature's
        --turn" would otherwise expire the instant the prestartturn (Before Start of
        --Turn) trigger begins. Mark this creature's turn as still pending while the
        --prestartturn trigger fires (consulted by TimePoint:RoundsSince and by the aura
        --pruning below) so those effects remain active through the trigger and only
        --expire afterward. The flag is transient and only needed locally during this
        --window.
        local q = dmhub.initiativeQueue
        if q ~= nil and initiativeid ~= nil then
            q._tmp_prestartInitiativeId = initiativeid
        end

        local ok, err = pcall(function()
            self:DispatchEventAndWait("prestartturn", {aiActivityId = aiActivityId})
        end)

        --Clear the flag even if a trigger handler errored.
        if q ~= nil then
            q._tmp_prestartInitiativeId = nil
        end

        --Now that the prestartturn trigger has completed, expire start-of-turn auras.
        self:CheckAuraExpiration("nextturn")

        --Auras left behind by a creature that died still belong to this initiative -- a
        --summon acts on its summoner's turn -- so expire them on the same boundary.
        Aura.ExpireOrphanedTurnScopedAurasOnTurn(initiativeid, "nextturn")

        if self:has_key("auras") then
            local expires = false
            for i,aura in ipairs(self.auras) do
                if aura:HasExpired() then
                    expires = true
                end
            end

            if expires then
                local newAuras = {}
                for i,aura in ipairs(self.auras) do
                    if aura:HasExpired() then
                        aura:DestroyAura(self)
                    else
                        newAuras[#newAuras+1] = aura
                    end
                end
                self.auras = newAuras
            end
        end

        if token ~= nil then
            --includeAdjacentOnly: creatures merely adjacent to an extended aura
            --(includeAdjacent) still start-of-turn trigger it, with a bane on
            --the entry power roll. EnterAura is told which kind of contact this
            --is; helper via the class table since it is defined further down
            --the file.
            local auras = self:GetAurasAffecting(token, {includeAdjacentOnly = true})
            if auras ~= nil then
                for i,auraInfo in ipairs(auras) do
                    local adjacentOnly = creature.AuraTokenOnlyAdjacent(auraInfo, token)
                    self:EnterAura(auraInfo, adjacentOnly, true)

                    --Move damage that also hits a creature starting its turn inside
                    --(e.g. Wall of Fire). One instance, credited to the aura's caster.
                    local auraInstance = auraInfo.auraInstance
                    if not adjacentOnly and auraInstance.aura:try_get("movedamageStartTurn", false) then
                        local damageInfo = auraInstance:GetDamageInfo()
                        if damageInfo ~= nil and damageInfo.damage > 0 then
                            self:AuraDamage(token, {
                                type = damageInfo.type,
                                amount = damageInfo.damage,
                                instances = 1,
                                aura = auraInstance,
                                startofturn = true,
                            })
                        end
                    end
                end
            end
        end

        self:DispatchEvent("beginturn", {order = order, aiActivityId = aiActivityId})

        --Surface a prestartturn trigger error after cleanup so a buggy trigger does not
        --abort the rest of BeginTurn.
        if not ok then
            dmhub.CloudError(err)
        end
    end)


	if token ~= nil then
		local concentrationList = self:try_get("concentrationList")
		if concentrationList ~= nil then
			local hasExpiration = false
			for i,concentration in ipairs(concentrationList) do
				if concentration:HasExpired() then
					hasExpiration = true
				end
			end

			token:ModifyProperties{
				description = "End Concentration",
				undoable = false,
				execute = function()
					for i=#concentrationList,1,-1 do
						if concentrationList[i]:HasExpired() then
							self:CancelConcentration(concentrationList[i])
						end
					end
				end,
			}
		end
	end
end

--Re-entrancy guard for aura creature filters. A filter is GoblinScript, and it is
--completely reasonable for one to ask about the auras on the creature it is testing --
--e.g. 'not (Target.Auras Affecting has "Basic Halo")' to stop an aura stacking with
--itself. Evaluating that symbol calls back into GetAurasAffecting, which evaluates the
--filters again, with no base case. Worse, the recursion FANS OUT by the number of
--filtered auras touching the creature, so four adjacent minions sharing one such aura is
--4^depth work and the app locks up hard (bug report SJG43VRQ).
--
--So: while we are filtering a creature's auras, a nested query for that same creature
--answers from the auras accepted so far instead of recursing. That makes the example
--above resolve greedily -- the first halo passes, the rest see it and fail, exactly one
--applies -- which is what such a filter is written to mean. g_aurasAffectingDepth is the
--backstop for filters that reach a DIFFERENT creature (caster.Auras Affecting, Squad
--Captain.Auras Affecting), where the per-creature key alone cannot see the cycle; past
--the cap a nested query just gets the unfiltered touching list.
local g_aurasAffectingInProgress = {}
local g_aurasAffectingDepth = 0
local g_maxAurasAffectingDepth = 4

--Aura.TokenOnlyAdjacent is a newer engine method (includeAdjacent auras); on an
--older engine build the member read raises. Probe once with the first real
--query and fall back to "never adjacent-only", which is exactly the old
--behavior since an old engine never builds adjacent extensions either.
local g_hasTokenOnlyAdjacent = nil
local function AuraTokenOnlyAdjacent(aura, token)
	if g_hasTokenOnlyAdjacent == nil then
		local ok, result = pcall(function() return aura:TokenOnlyAdjacent(token) end)
		g_hasTokenOnlyAdjacent = ok
		return ok and result == true
	end

	if g_hasTokenOnlyAdjacent then
		return aura:TokenOnlyAdjacent(token) == true
	end

	return false
end

creature.AuraTokenOnlyAdjacent = AuraTokenOnlyAdjacent

--An "Enemies" aura passes over a creature its caster doesn't regard as an enemy (see
--ALLEGIANCE; e.g. Guise). Returns the auras that still apply, or nil when none do.
local function WithoutEnemyAurasForNonEnemies(token, auras)
    --Stays nil until an aura is dropped, so the usual case hands back the same list.
    local kept = nil
    for index,aura in ipairs(auras) do
        local instance = aura.auraInstance
        local casterToken = nil
        if instance ~= nil and instance:GetApplyTo() == "enemies" then
            --A map zone has no caster; an aura can outlive a caster who has left the map.
            local casterid = instance:try_get("casterid")
            if casterid ~= nil and casterid ~= "" then
                casterToken = dmhub.GetTokenById(casterid) or dmhub.GetCharacterById(casterid)
            end
        end
        if casterToken == nil or IsEnemyOf(casterToken, token) then
            if kept ~= nil then
                kept[#kept+1] = aura
            end
        elseif kept == nil then
            kept = {}
            for earlier = 1, index - 1 do
                kept[earlier] = auras[earlier]
            end
        end
    end
    if kept == nil then
        return auras
    end
    if #kept == 0 then
        return nil
    end
    return kept
end

function creature:GetAurasAffecting(token, options)
    token = token or dmhub.LookupToken(self)
    if token == nil then
        return nil
    end

    local auras = token:GetAurasTouching()
    if auras == nil or #auras == 0 then
        return nil
    end

    --An includeAdjacent aura also reports tokens standing next to it as
    --touching. That adjacency exists only for enter/start-of-turn trigger
    --contact (BeginTurn asks with includeAdjacentOnly); for every other
    --caller -- modifier collection, panels, filters -- adjacent-only contact
    --does not count as being in the aura.
    if options == nil or not options.includeAdjacentOnly then
        local anyAdjacentOnly = false
        for i,aura in ipairs(auras) do
            if AuraTokenOnlyAdjacent(aura, token) then
                anyAdjacentOnly = true
                break
            end
        end

        if anyAdjacentOnly then
            local kept = {}
            for i,aura in ipairs(auras) do
                if not AuraTokenOnlyAdjacent(aura, token) then
                    kept[#kept+1] = aura
                end
            end
            if #kept == 0 then
                return nil
            end
            auras = kept
        end
    end

    auras = WithoutEnemyAurasForNonEnemies(token, auras)
    if auras == nil then
        return nil
    end

    --Fast path: with no filters to run there is nothing to recurse through, so skip the
    --bookkeeping entirely and hand back the engine's list. This is the common case.
    local anyFilter = false
    for i,aura in ipairs(auras) do
        if aura.auraInstance.aura:try_get("creatureFilter", "") ~= "" then
            anyFilter = true
            break
        end
    end

    if not anyFilter then
        return auras
    end

    --charid is always set on a real token, but a nil key would throw right here and take
    --aura filtering down with it, so fall back to the creature table's identity.
    local key = token.charid or self

    local inProgress = g_aurasAffectingInProgress[key]
    if inProgress ~= nil then
        return inProgress
    end

    if g_aurasAffectingDepth >= g_maxAurasAffectingDepth then
        return auras
    end

    local result = {}
    g_aurasAffectingInProgress[key] = result
    g_aurasAffectingDepth = g_aurasAffectingDepth + 1

    --pcall so a filter that throws cannot leave the guard latched on, which would
    --silently disable aura filtering for the rest of the session.
    local ok, err = pcall(function()
        for i,aura in ipairs(auras) do
            if aura.auraInstance.aura:CreaturePassesFilter(self, aura.auraInstance) then
                result[#result+1] = aura
            end
        end
    end)

    g_aurasAffectingDepth = g_aurasAffectingDepth - 1
    g_aurasAffectingInProgress[key] = nil

    if not ok then
        error(err)
    end

    return result
end

-- Companion channel: stream the auras affecting a creature to that creature's
-- open desktop Companion window (if any) whenever GetAurasAffecting recomputes
-- them. These auras are engine/Lua-computed, so the Companion app cannot derive
-- them on its own -- it relies on this push. The set is de-duplicated by a
-- content signature so an unchanged recalculation does not re-send.
-- See docs/superpowers/specs/2026-05-16-codex-companion-channel-design.md.
local g_companionAuraSignatures = {}

local function PushAurasToCompanion(creatureObj, token, auras)
    local channel = dmhub.companionChannel
    if channel == nil or channel:IsAvailable() == false then
        return
    end

    token = token or dmhub.LookupToken(creatureObj)
    if token == nil then
        return
    end

    local charid = token.charid
    if charid == nil or charid == "" then
        return
    end

    local session = channel:GetSession(charid)
    if session == nil then
        return
    end

    local list = {}
    local sigParts = {}
    if auras ~= nil then
        for _,entry in ipairs(auras) do
            local instance = entry.auraInstance
            if instance ~= nil then
                local auraDef = instance:try_get("aura")
                local name = instance:try_get("name")
                if name == nil and auraDef ~= nil then
                    name = auraDef:try_get("name")
                end
                name = name or "Aura"
                local item = {
                    guid = instance:try_get("guid", ""),
                    name = name,
                    description = auraDef ~= nil and auraDef:try_get("description", "") or "",
                    source = auraDef ~= nil and auraDef:try_get("source", "") or "",
                }
                list[#list+1] = item
                sigParts[#sigParts+1] = item.guid .. "/" .. item.name
            end
        end
    end

    local signature = table.concat(sigParts, ";")
    if g_companionAuraSignatures[charid] == signature then
        return
    end
    g_companionAuraSignatures[charid] = signature

    session:SendEvent("creature.auras", { characterId = charid, auras = list })
end

local g_baseGetAurasAffecting = creature.GetAurasAffecting
function creature:GetAurasAffecting(token, options)
    local result = g_baseGetAurasAffecting(self, token, options)
    --Only the default (core-only) view feeds the Companion: pushing the
    --includeAdjacentOnly variant would flap the dedupe signature between the
    --two views of the same state.
    if options == nil or not options.includeAdjacentOnly then
        PushAurasToCompanion(self, token, result)
    end
    return result
end

-- When a Companion (re)connects -- including a reconnect after the desktop app
-- was closed and reopened -- drop the cached aura signature for its character
-- so the next GetAurasAffecting re-pushes the current set to the freshly
-- loaded window, whose display state starts empty.
if dmhub.companionChannel ~= nil then
    dmhub.companionChannel:OnCompanionConnected(function(session)
        if session ~= nil then
            g_companionAuraSignatures[session.characterId] = nil
        end
    end)
end

function creature:EndTurn(token)

    --end turn before ending effects. This makes it so if e.g. you have an ongoing effect
    --that marks us as being immune to damage, and damage happens at the end of the turn
    --we are still immune to that damage.
	token.properties:DispatchEvent("endturn", {})

	if self:has_key("ongoingEffects") then
		local hasRemoves = false
		for _,effectInstance in ipairs(self.ongoingEffects) do
			if effectInstance.removeAtNextTurnEnd then
				hasRemoves = true
			end
		end

		local newOngoingEffects = {}
		for _,effectInstance in ipairs(self.ongoingEffects) do
			local remove = effectInstance.removeAtNextTurnEnd
			--A numeric removeAtNextTurnEnd (e.g. 2 from "end_of_next_turn_from_turnstart")
			--survives this turn-end and counts down, so an effect applied at the START of
			--this creature's own turn expires at the end of their NEXT turn, not this one.
			if (not remove) or type(remove) == "number" then
				if type(remove) == "number" then
					effectInstance.removeAtNextTurnEnd = effectInstance.removeAtNextTurnEnd - 1
					if effectInstance.removeAtNextTurnEnd == 1 then
						effectInstance.removeAtNextTurnEnd = true
					end
				end
				newOngoingEffects[#newOngoingEffects+1] = effectInstance
			end
		end

		token:ModifyProperties{
			description = "Remove ongoing effects",
			execute = function()
				self:EndingEffects("endturn", function()
					self.ongoingEffects = newOngoingEffects
				end)
			end,
		}
	end
	self:CheckAuraExpiration("endturn")

	--Same as the start of the turn: a dead caster's auras expire on the initiative it
	--acted on, which for a summon is its summoner's.
	Aura.ExpireOrphanedTurnScopedAurasOnTurn(InitiativeQueue.GetInitiativeId(token), "endturn")

	GameSystem.NotifyPlayObservers("turnended", self)
end

function creature:EndRound(token)

    --"At the end of each round" triggers see the round as it ended, before
    --round-scoped effects and auras expire below.
    self:DispatchEvent("endround")

    --remove ongoing effects.
	if self:has_key("ongoingEffects") then
		local hasRemoves = false
		for _,effectInstance in ipairs(self.ongoingEffects) do
			if effectInstance.removeAtRoundEnd then
				hasRemoves = true
			end
		end

        if hasRemoves then

            token:ModifyProperties{
                description = "Remove ongoing effects",
                execute = function()
                    local newOngoingEffects = {}
                    for _,effectInstance in ipairs(self.ongoingEffects) do
                        local remove = effectInstance.removeAtRoundEnd
                        if (not remove) or type(remove) == "number" then
                            if type(remove) == "number" then
                                effectInstance.removeAtRoundEnd = effectInstance.removeAtRoundEnd - 1
                                if effectInstance.removeAtRoundEnd == 1 then
                                    effectInstance.removeAtRoundEnd = true
                                end
                            end
                            newOngoingEffects[#newOngoingEffects+1] = effectInstance
                        end
                    end

                    self:EndingEffects("endround", function()
                        self.ongoingEffects = newOngoingEffects
                    end)
                end,
            }
        end
	end

    self:CheckAuraExpiration("endround")

	self:DispatchEvent("beginround")
end

--returns a list in this format:
--{
--    modifier: the modifier this ability is from
--    available: boolean whether this ability can be triggered.
--    resources: text description of resource availability.
--    ability: the TriggeredAbility object.
--}
--
--- @return {modifier: CharacterModifier, available: boolean, resources: string, ability: TriggeredAbility}
--Run the creature's Modify Abilities pass on a single ability, mirroring the
--per-ability loop in GetActivatedAbilities (MCDMCreature.lua) so triggered
--abilities pick up the same modifications as activated ones. Returns the
--(possibly cloned) ability, or nil if a modifier rejected it.
--
--context: optional. "triggered" filters out modifyability mods that do not
--have applyToTriggeredAbilities set (defaults false; must be opted in).
local g_reportedMalformedTriggeredAbility = false
function creature:ApplyAbilityModifiers(ability, modifiers, context)
	--Malformed content (e.g. a triggeredAbility authored/imported as a plain
	--data table) lacks ActivatedAbility methods. Running the Modify Abilities
	--pass on it would error, aborting the caller's entire ability list and
	--killing the action bar and triggers panel. Skip such objects instead.
	--pcall guard: reading a missing method on a game-typed instance raises,
	--so a plain nil-check is not safe here.
	local getVariations = nil
	pcall(function() getVariations = ability.GetVariations end)
	if getVariations == nil then
		if not g_reportedMalformedTriggeredAbility then
			g_reportedMalformedTriggeredAbility = true
			local name = nil
			local typeName = nil
			pcall(function()
				name = rawget(ability, "name")
				typeName = rawget(ability, "typeName") or (getmetatable(ability) or {}).typeName
			end)
			dmhub.CloudError(string.format("ApplyAbilityModifiers: skipping malformed ability with no GetVariations; name=%s typeName=%s", tostring(name), tostring(typeName)))
		end
		return ability
	end

	modifiers = modifiers or self:GetActiveModifiers()
	for _,mod in ipairs(modifiers) do
		local skip = false
		if context == "triggered"
			and mod.mod.behavior == "modifyability"
			and not mod.mod:try_get("applyToTriggeredAbilities", false) then
			skip = true
		end

		if not skip then
			ability = mod.mod:ModifyAbility(mod, self, ability)
			if ability == nil then
				return nil
			end

			local variations = ability:GetVariations()
			if variations ~= nil then
				for i = 1,#variations do
					mod.mod:ModifyAbility(mod, self, variations[i])
				end
			end
		end
	end
	return ability
end

function creature:GetTriggeredAbilities()
	local mods = self:GetActiveModifiers()
	local result = {}

	for i,mod in ipairs(mods) do
		mod.mod:FillTriggeredAbilities(mod, self, result)
	end

	--only the modifiers that can change an ability: the rest would hand every trigger back
	--untouched, and running all ~100 of a hero's over each of its ~25 triggers was most of the cost.
	local abilityMods = CharacterModifier.AbilityModifiers(mods)

	local j = 1
	for i = 1,#result do
		local entry = result[i]
		local modified = self:ApplyAbilityModifiers(entry.ability, abilityMods, "triggered")
		if modified ~= nil then
			entry.ability = modified
			result[j] = entry
			j = j + 1
		end
	end
	while j <= #result do
		result[j] = nil
		j = j + 1
	end

	return result
end

function creature:RemoveOngoingEffectsOnTrigger(eventName, info)
    if info and info.subject ~= nil then
        return false
    end

	--ids of effects the event must not end, e.g. the ones a strike applied to its own target.
	local keepOngoingEffects = info ~= nil and info.keepOngoingEffects or nil

	if self:has_key("ongoingEffects") then
		local ongoingEffectsTable = GetTableCached(CharacterOngoingEffect.tableName)
		local removeIndexes = nil
		for i,effectInstance in ipairs(self.ongoingEffects) do
			local ongoingEffect = ongoingEffectsTable[effectInstance.ongoingEffectid]
			if ongoingEffect ~= nil and ongoingEffect.endTrigger == eventName
				and not (keepOngoingEffects ~= nil and keepOngoingEffects[effectInstance.id]) then
				if removeIndexes == nil then
					removeIndexes = {}
				end

				removeIndexes[#removeIndexes+1] = i
			end
		end

		if removeIndexes ~= nil then
			local token = dmhub.LookupToken(self)
			if token ~= nil then
				token:ModifyProperties{
					description = "Remove ongoing effects",
					undoable = false,
					execute = function()
						self:EndingEffects(eventName == "dying" and "dying" or nil, function()
							for i=#removeIndexes,1,-1 do
								table.remove(self.ongoingEffects, removeIndexes[i])
							end
						end)
					end,
				}
			end

            return true
		end
	end

    return false
end

function creature:DispatchEventOnOthers(eventName, info)
    info = info or {}
    info.subject = self
    local tokens = dmhub.GetTokens()
    for i,token in ipairs(tokens) do
        if token.properties ~= self then
            token.properties:DispatchEvent(eventName, info)
        end
    end
    info.subject = nil
end

function creature:TriggerEventOnOthers(eventName, info)
    info = info or {}
    info.subject = self
    local tokens = dmhub.GetTokens()
    for i,token in ipairs(tokens) do
        if token.properties ~= self then
            token.properties:TriggerEvent(eventName, info, true)
        end
    end
    info.subject = nil
end

creature.debugTriggerHandler = false

--An event's triggers may run on another machine (the one answering this creature's
--prompts), so a wait on the event (MCDMCreature.lua) follows them on the token: each of
--this creature's own triggers registers when it fires and is acknowledged when it resolves.

--The wait id, if `context` (event info or trigger symbols) belongs to a wait on this
--creature's token. Returns the wait id and the token, or nil.
--- @param context any
--- @return string|nil waitid
--- @return CharacterToken|nil token
local function EventWaitOnThisToken(self, context)
    if type(context) ~= "table" then
        return nil, nil
    end
    local waitid = rawget(context, "eventwaitid")
    local charid = rawget(context, "eventwaitcharid")
    if type(waitid) ~= "string" or type(charid) ~= "string" then
        return nil, nil
    end

    local token = dmhub.LookupToken(self)
    if token == nil or not token.valid or token.charid ~= charid then
        return nil, nil
    end
    return waitid, token
end

--Drops entries older than 5 minutes, so these tables stay small. An entry is a
--timestamp, or a table with one.
local function PruneEventWaitEntries(entries)
    for key,entry in pairs(entries) do
        local timestamp = type(entry) == "table" and entry.timestamp or entry
        if type(timestamp) ~= "number" or TimestampAgeInSeconds(timestamp) > 300 then
            entries[key] = nil
        end
    end
end

--A trigger of this creature fired for an event something waits on: give it an id and
--register it, so the wait holds until it resolves. The id rides in `symbols` (that
--trigger's own copy) to every machine that runs its prompt or cast.
--- @param symbols table
function creature:BeginEventWaitFire(symbols)
    local waitid, token = EventWaitOnThisToken(self, symbols)
    if waitid == nil or token == nil then
        return
    end

    local fireid = dmhub.GenerateGuid()
    symbols.eventwaitfireid = fireid
    token:ModifyProperties{
        description = "Trigger Fired",
        undoable = false,
        execute = function()
            local fires = self:get_or_add("eventWaitFires", {})
            PruneEventWaitEntries(fires)
            fires[fireid] = {waitid = waitid, timestamp = dmhub.serverTimeMilliseconds}
        end,
    }
end

--A trigger registered by BeginEventWaitFire has resolved: its cast finished, or it
--ended without one (declined, expired, nothing left to target).
--- @param context any the trigger's symbols
function creature:AckEventWait(context)
    local waitid, token = EventWaitOnThisToken(self, context)
    local fireid = type(context) == "table" and rawget(context, "eventwaitfireid") or nil
    if waitid == nil or token == nil or type(fireid) ~= "string" then
        return
    end

    token:ModifyProperties{
        description = "Acknowledge Event",
        undoable = false,
        execute = function()
            --An ack lives as long as its trigger's entry. Pruned by its own age, it
            --could vanish while a slow answer to another prompt still holds the wait.
            local acks = self:get_or_add("eventWaitAcks", {})
            local fires = self:try_get("eventWaitFires", {})
            for ackedid in pairs(acks) do
                if fires[ackedid] == nil then
                    acks[ackedid] = nil
                end
            end
            acks[fireid] = dmhub.serverTimeMilliseconds
        end,
    }
end

--A pass of TriggerEvent has run this creature's triggers for an event something waits
--on. Every trigger it fired registered first, so once the waiter sees the pass it
--knows every trigger it has to wait for. Local-only triggers run in their own pass.
--- @param info any the event info
--- @param localFilter nil|string the pass's filter (see TriggerEvent)
function creature:RecordEventWaitPass(info, localFilter)
    local waitid, token = EventWaitOnThisToken(self, info)
    if waitid == nil or token == nil then
        return
    end

    local passKey = waitid .. cond(localFilter == "localOnly", ":local", ":main")
    token:ModifyProperties{
        description = "Event Triggers Run",
        undoable = false,
        execute = function()
            local passes = self:get_or_add("eventWaitPasses", {})
            PruneEventWaitEntries(passes)
            passes[passKey] = dmhub.serverTimeMilliseconds
        end,
    }
end

--an event is triggered which could cause triggered abilities to go off.
--localFilter: nil = all triggers, "localOnly" = only local-only triggers, "skipLocal" = skip local-only triggers
--Marks an event with the cast it came out of, so a trigger it sets off can say what
--caused it. A plain id, so it survives the event being sent to another machine.
local function StampEventCause(info)
    if type(info) ~= "table" or info.causecastid ~= nil then
        return
    end
    local running = ActivatedAbility.CurrentCastInfo()
    if running ~= nil and running.options ~= nil and running.options.symbols ~= nil then
        info.causecastid = running.options.symbols.castid
    end
end

--waiter: optional {pending = 0, promptIds = {}}. Each automatic trigger of this creature
--that the event reaches adds 1 and takes it off when it has resolved, so a caller can yield
--until pending is 0; those run inside the caller's cast. A trigger that raises a prompt adds
--the prompt's id to promptIds instead, and its ability runs after the cast as usual.
--- @param waiter? {pending: integer, promptIds: string[]}
function creature:TriggerEvent(eventName, info, alreadyTriggeredOnOthers, localFilter, waiter)
    StampEventCause(info)
    --every other creature hears this event too, with subject set; the copy with no subject
    --is the creature that fell, so the fall is reported once.
    if eventName == "fall" and info ~= nil and info.subject == nil then
        GameSystem.NotifyPlayObservers("fell", self, {distance = info.speed})
    end

    if (not alreadyTriggeredOnOthers) and (info == nil or info.subject == nil) then
        self:TriggerEventOnOthers(eventName, info)
    end

	local mods = self:GetActiveModifiers()
	local result = false

    --Remote (relayed) events always collect the per-ability gate results so
    --the TRIGGERRELAY:: trail shows why a relayed event did or did not prompt.
    local remote = info ~= nil and info.remote == true
    local debugLog = nil
    if creature.debugTriggerHandler or remote then
        debugLog = {}
    end

	for i,mod in ipairs(mods) do
		local triggered = mod.mod:TriggerEvent(self, eventName, info, mod, debugLog, localFilter, waiter)
		if triggered then
			result = true
		end
	end

	--If a turn start waits on this event, record that this pass is done. The triggers
	--it fired have registered by now, so the waiter knows what to wait for.
	self:RecordEventWaitPass(info, localFilter)

	result = self:RemoveOngoingEffectsOnTrigger(eventName, info) or result

    if remote then
        --debugLog is always created above when remote is true.
        ---@cast debugLog -nil
        local parts = {}
        for _,entry in ipairs(debugLog) do
            parts[#parts+1] = string.format("%s -> %s", tostring(entry.name), entry.success and "ok" or tostring(entry.reason))
        end
        local token = dmhub.LookupToken(self)
        print("TRIGGERRELAY:: EVAL", eventName, "on", token and token.name or "?", token and token.charid or "?",
            #parts == 0 and "(no ability reached the gates)" or table.concat(parts, "; "))
    end

    if creature.debugTriggerHandler then
        creature.debugTriggerHandler(self, eventName, info, debugLog)
    end

	if result then
		self:Invalidate()
	end

	return true
end

local g_aiActivityReactionExpirySeconds = 600

--Identifies this run of the app: kept in _G across Lua reloads, new on every
--launch. See creature:CompleteReactionsOrphanedByRestart.
g_appLaunchId = rawget(_G, "g_appLaunchId") or dmhub.GenerateGuid()

--The Monster AI activity (a move or an ability cast) currently in flight on
--this client, or nil. MonsterAI sets it around each action it takes; while it
--is set, every event DispatchEvent raises on a player-controlled creature
--carries it as info.aiActivityId, so a prompt the action provokes -- the
--Talent's Repulsive Ward on the damage a monster strike deals, an opportunity
--attack on its move -- becomes a pending AI reaction the host waits on before
--the AI proceeds (see BeginPendingAIActivityReaction below). Only the client
--running the AI ever sets this; the AI thread clears it on start and stop.
local g_aiActivityInProgress = nil

function creature.SetAIActivityInProgress(activityId)
    if type(activityId) == "string" and activityId ~= "" then
        g_aiActivityInProgress = activityId
    else
        g_aiActivityInProgress = nil
    end
end

function creature.GetAIActivityInProgress()
    return g_aiActivityInProgress
end

--Monster AI control of individual tokens, keyed by charid. It lives here, not
--in _tmp_ fields on the token's properties, because the engine nils every _tmp_
--field on every token whenever it rebuilds the aura index (a markup zone edit,
--dmhub.RefreshMapAuras, an object finishing loading) -- which can land in the
--middle of an AI action, and once made a Malice cast's later prompts and rolls
--fall back to the Director. Only the client running the AI writes these; the
--AI thread clears them on start and stop.
--charid -> {count = integer, promptCallback = function|false}
local g_aiTokenControl = {}
--charid -> the AI activity this token's own movement and casts belong to.
local g_aiTokenActivity = {}

--- Raises the Monster AI's control of a token (it nests) and makes
--- promptCallback answer the prompts its invokes raise. Pair with
--- creature.EndAIControl.
--- @param charid string
--- @param promptCallback function
--- @return function|false previousCallback
function creature.BeginAIControl(charid, promptCallback)
    local control = g_aiTokenControl[charid]
    if control == nil then
        control = {count = 0, promptCallback = false}
        g_aiTokenControl[charid] = control
    end
    local previousCallback = control.promptCallback
    control.count = control.count + 1
    control.promptCallback = promptCallback
    return previousCallback
end

--- Releases one level of creature.BeginAIControl, handing prompts back to
--- previousCallback if promptCallback is still the one answering them.
--- @param charid string
--- @param promptCallback function
--- @param previousCallback function|false
function creature.EndAIControl(charid, promptCallback, previousCallback)
    local control = g_aiTokenControl[charid]
    if control == nil then
        return
    end
    control.count = control.count - 1
    if control.count <= 0 then
        g_aiTokenControl[charid] = nil
    elseif control.promptCallback == promptCallback then
        control.promptCallback = previousCallback
    end
end

--- True while the Monster AI controls the token with this charid.
--- @param charid string|nil
--- @return boolean
function creature.IsTokenAIControlled(charid)
    return charid ~= nil and g_aiTokenControl[charid] ~= nil
end

--- The Monster AI's prompt handler for the token with this charid, or false
--- when the AI does not control it.
--- @param charid string|nil
--- @return function|false
function creature.GetTokenAIPromptCallback(charid)
    local control = charid ~= nil and g_aiTokenControl[charid] or nil
    if control == nil then
        return false
    end
    return control.promptCallback
end

--- True while the Monster AI controls this creature's token.
--- @return boolean
function creature:IsAIControlled()
    --the common case, the AI controlling nothing, skips the token lookup.
    if next(g_aiTokenControl) == nil then
        return false
    end
    return creature.IsTokenAIControlled(dmhub.LookupTokenId(self))
end

--- The AI activity the movement and casts of the token with this charid
--- belong to, or nil.
--- @param charid string|nil
--- @return string|nil
function creature.GetTokenAIActivity(charid)
    if charid == nil then
        return nil
    end
    return g_aiTokenActivity[charid]
end

--- Sets (nil clears) the AI activity the movement and casts of the token with
--- this charid belong to, returning the previous one so a caller can restore it.
--- @param charid string
--- @param activityId string|nil
--- @return string|nil previousActivityId
function creature.SetTokenAIActivity(charid, activityId)
    if charid == nil then
        return nil
    end
    local previousActivityId = g_aiTokenActivity[charid]
    g_aiTokenActivity[charid] = activityId
    return previousActivityId
end

--- Drops all Monster AI token control and token activities. The AI thread
--- calls it on start and stop, so an action abandoned part-way (the AI stopped
--- mid-turn) cannot leave a token looking AI-driven.
function creature.ClearAIControl()
    g_aiTokenControl = {}
    g_aiTokenActivity = {}
end

--Serialization helpers for event payloads that cross the network (the
--triggeredEvents and remoteInvokes queues written via ModifyProperties).
--Event info can hold live objects nested inside tables: e.g. info.cast is an
--ActivatedAbilityCast whose targets[].token are CharacterToken userdata and
--whose ability holds function fields. The engine cannot serialize userdata --
--the write uploads null while the userdata stays in the token's local
--properties copy, which then logs "Could not serialize user data value" on
--every subsequent write to that token until the queue entry expires.
--SerializeEventValue recursively converts tokens to string refs ("tokenid:"
--for CharacterToken userdata, "charid:" for creature properties tables,
--mirroring the top-level convention in DispatchEvent below), drops functions,
--unserializable userdata and _tmp_ fields, and preserves game-type metatables
--so typed objects like the cast round-trip. Userdata types the engine CAN
--serialize natively (the LuaUserTypeBase subclasses in ScriptSerialize.cs,
--identified by metatable __name) pass through untouched -- e.g. the LuaPath
--inside the "move" event's PathMoved. DeserializeEventValue is the inverse,
--applied where the controller consumes the queue (RefreshToken and
--PumpRemoteInvokes).
local g_serializableUserTypes = {
    LuaLoc = true,
    LuaColor = true,
    LuaVector2 = true,
    LuaVector4 = true,
    LuaShape = true,
    LuaUnicodeString = true,
    LuaPath = true,
}

--Age in seconds of a relay record's timestamp. Records are written with
--ServerTimestamp(), so the writer's own copy holds the "__serverTimestamp"
--placeholder string (age 0) until the server echoes the resolved number; both
--forms are live. Anything else is not a timestamp and returns nil.
function EventTimestampAge(timestamp)
    if type(timestamp) == "number" or timestamp == "__serverTimestamp" then
        return TimestampAgeInSeconds(timestamp)
    end
    return nil
end

--Compact one-line description of a relay record for the TRIGGERRELAY:: trail.
local function DescribeRelayEvent(event)
    if type(event) ~= "table" then
        return "<" .. type(event) .. ">"
    end
    local info = event.info
    local keys = {}
    if type(info) == "table" then
        for k,_ in pairs(info) do keys[#keys+1] = tostring(k) end
        table.sort(keys)
    end
    local age = EventTimestampAge(event.timestamp)
    return string.format("event=%s to=%s timestamp=%s age=%s info={%s}",
        tostring(event.eventName), tostring(event.userid), tostring(event.timestamp),
        age ~= nil and string.format("%.1fs", age) or "n/a", table.concat(keys, ","))
end

--- Events can name a creature with a function instead of the creature itself (a forced
--- move's pusher), and a function cannot be sent to another machine. Returns the creature
--- the function names; any other value comes back unchanged. A function that errors is
--- dropped instead of stopping the whole event from being sent.
--- @param value any
--- @return any
local function UnwrapSymbolFunction(value)
    local unwrapped = nil
    pcall(function() unwrapped = Utils.ResolveGoblinScriptObject(value) end)
    return unwrapped
end

function SerializeEventValue(value, visited)
    local valtype = type(value)
    if valtype == "userdata" then
        local id = nil
        pcall(function() id = value.charid end)
        if type(id) == "string" and id ~= "" then
            return "tokenid:" .. id
        end

        local mt = getmetatable(value)
        if type(mt) == "table" and g_serializableUserTypes[rawget(mt, "__name")] then
            return value
        end

        return nil
    end

    if valtype == "function" then
        return nil
    end

    if valtype ~= "table" then
        return value
    end

    local id = dmhub.LookupTokenId(value)
    if id ~= nil then
        return "charid:" .. id
    end

    visited = visited or {}
    if visited[value] ~= nil then
        return visited[value]
    end

    local result = {}
    visited[value] = result
    for k,v in pairs(value) do
        local keytype = type(k)
        if keytype == "number" or (keytype == "string" and not string.starts_with(k, "_tmp_")) then
            result[k] = SerializeEventValue(v, visited)
        end
    end

    setmetatable(result, getmetatable(value))
    return result
end

function DeserializeEventValue(value, visited)
    local valtype = type(value)
    if valtype == "string" then
        if string.starts_with(value, "charid:") then
            local charInfo = dmhub.GetCharacterById(string.sub(value, 8))
            if charInfo == nil then
                return nil
            end
            return charInfo.properties
        end

        if string.starts_with(value, "tokenid:") then
            return dmhub.GetCharacterById(string.sub(value, 9))
        end

        return value
    end

    if valtype ~= "table" then
        return value
    end

    visited = visited or {}
    if visited[value] ~= nil then
        return visited[value]
    end

    local result = {}
    visited[value] = result
    for k,v in pairs(value) do
        result[k] = DeserializeEventValue(v, visited)
    end

    setmetatable(result, getmetatable(value))
    return result
end

--An event is one JSON string, so token diffs cannot recreate a deleted event
--with only its userdata leaves. Requests and receipts have different writers;
--stable IDs and retained receipts prevent a retry from firing an ability twice.
local g_aiReactionDeliverySeconds = 15
local g_aiReactionRetrySeconds = 3

--Records are one JSON string, so the server never sees a ServerTimestamp()
--placeholder inside them and would leave it unresolved. Stamp them with the
--synchronized client clock instead; TimestampAgeInSeconds uses the same units.
local function AIReactionTimestamp()
    return dmhub.serverTimeMilliseconds
end

local function ReadAIReactionMessage(value)
    if type(value) ~= "string" then return nil end
    local ok, result = pcall(dmhub.FromJson, value)
    if ok and type(result) == "table" and result.success and type(result.result) == "table" then return result.result end
end

local function WriteAIReactionMessage(props, field, id, value)
    local token = dmhub.LookupToken(props)
    if token == nil then return end
    local encoded = dmhub.ToJson(value)
    token:ModifyProperties{
        description = "AI Reaction " .. tostring(value.state or "delivery"),
        undoable = false,
        execute = function()
            local messages = props:get_or_add(field, {})
            messages[id] = encoded
            for key,bytes in pairs(messages) do
                local message = ReadAIReactionMessage(bytes)
                if key ~= id and message ~= nil and type(message.timestamp) == "number"
                    and TimestampAgeInSeconds(message.timestamp) > g_aiActivityReactionExpirySeconds then
                    messages[key] = nil
                end
            end
        end,
    }
end

--Drain the relay queue other clients write to via DispatchEvent. Inspect each
--record separately so a bad head or a different recipient never blocks the rest.
--Only records addressed to this user are evaluated; records for other users
--are left alone until they expire. In particular a record this client just
--wrote still carries the "__serverTimestamp" placeholder until the server
--echo -- it is live, not malformed (see EventTimestampAge). Every decision is
--logged with a TRIGGERRELAY:: prefix so a lost prompt can be traced end to end.
--
--Each event has its own random key, and events are only ever added or deleted
--one at a time. Numbering them made events from different players collide,
--and trigger prompts went missing.

--This key stays in the queue so it is never empty. Emptying it rewrites the
--whole queue, which can erase an event another player just added.
local g_triggeredEventsVersionKey = "version"

--Relay events this client already ran (key -> dmhub.Time()). A copy of the queue
--from before our delete can bring an event back; it must not fire a second time.
--Kept outside the creature because a fresh copy of the token loses _tmp_ fields.
local g_handledRelayEvents = {}
--Longer than the 30 seconds a relay record lives, so a returning copy is still caught.
local g_handledRelayEventsKeepSeconds = 120

function creature:PumpTriggeredEvents()
    local token = dmhub.LookupToken(self)
    local events = self:try_get("triggeredEvents")
    if token == nil or events == nil or self:try_get("_tmp_pumpingTriggeredEvents", false) then return end
    self._tmp_pumpingTriggeredEvents = true
    local now = dmhub.Time()
    for key,handledAt in pairs(g_handledRelayEvents) do
        if now - handledAt > g_handledRelayEventsKeepSeconds then
            g_handledRelayEvents[key] = nil
        end
    end
    --The events we handled, by key.
    local consumed = {}
    for key,event in pairs(events) do
        if key ~= g_triggeredEventsVersionKey then
            local age = type(event) == "table" and EventTimestampAge(event.timestamp) or nil
            local valid = type(event) == "table" and type(event.userid) == "string"
                and type(event.eventName) == "string" and age ~= nil
            local mine = valid and event.userid == dmhub.userid
            if not valid then
                --Junk we cannot even address. Old clients wrote records of the same
                --shape, so this only fires for genuinely damaged data.
                consumed[key] = {event = event, result = "malformed relay record"}
                print("TRIGGERRELAY:: DROP malformed on", token.name, token.charid, DescribeRelayEvent(event))
            elseif age >= 30 then
                consumed[key] = {event = event, result = "relay record expired before evaluation"}
                if mine then
                    print("TRIGGERRELAY:: DROP expired on", token.name, token.charid, DescribeRelayEvent(event))
                end
            elseif mine and type(key) == "string" and g_handledRelayEvents[key] ~= nil then
                --Already evaluated: delete it again, never fire it twice.
                consumed[key] = {event = event, result = true, replay = true}
                print("TRIGGERRELAY:: DROP replay on", token.name, token.charid, DescribeRelayEvent(event))
            elseif mine then
                --Only random string keys are unique. Older clients numbered their
                --events, and those numbers repeat, so they are not remembered.
                if type(key) == "string" then
                    g_handledRelayEvents[key] = now
                end
                consumed[key] = {event = event, result = true}
                print("TRIGGERRELAY:: RECV on", token.name, token.charid, DescribeRelayEvent(event))
                --Temporary: the dice a relayed power roll arrives with.
                --Remove once the natural 19-20 bug is confirmed.
                if event.eventName == "rollpower" and type(event.info) == "table" then
                    print("TRIGGERRELAY:: ROLLPOWER key=" .. tostring(key), "natural=" .. tostring(event.info.naturalroll),
                        "high=" .. tostring(event.info.highroll), "low=" .. tostring(event.info.lowroll))
                end
                local ok, err = pcall(function()
                    local info = DeserializeEventValue(event.info or {})
                    info.remote = true
                    self:TriggerEvent(event.eventName, info, true, "skipLocal")
                end)
                if not ok then
                    consumed[key].result = tostring(err)
                    print("TRIGGERRELAY:: EVAL ERROR on", token.name, token.charid, event.eventName, tostring(err))
                end
            end
            --else: addressed to another user; leave it for them.
        end
    end
    if next(consumed) ~= nil then
        token:ModifyProperties{
            description = "Clear Processed Triggers", undoable = false,
            execute = function()
                --Delete only the events we handled. Clearing the whole queue
                --would also erase events another player just added.
                local queue = self:try_get("triggeredEvents")
                if queue ~= nil then
                    for key,_ in pairs(consumed) do
                        queue[key] = nil
                    end
                end
                for _,entry in pairs(consumed) do
                    local event, result = entry.event, entry.result
                    local info = type(event) == "table" and event.info
                    if not entry.replay and type(info) == "table" and type(info.aiReactionDispatchId) == "string" then
                        if result == true then
                            self:CompletePendingAIActivityReaction(info.aiActivityId, info.aiReactionDispatchId)
                        else
                            local pending = self:try_get("pendingAIActivityReactions", {})[info.aiReactionDispatchId]
                            if pending ~= nil then pending.state = "failed"; pending.reason = result end
                        end
                    end
                end
            end,
        }
    end
    self._tmp_pumpingTriggeredEvents = nil
end

function creature:QueueAIReactionEvent(eventName, info, controller, abilityNames)
    local id = dmhub.GenerateGuid()
    --SerializeEventValue drops functions, so a pusher named by one would never arrive.
    local sendable = {}
    for key,value in pairs(info) do
        sendable[key] = UnwrapSymbolFunction(value)
    end
    local message = {
        id = id, activityId = info.aiActivityId, eventName = eventName,
        userid = controller, timestamp = AIReactionTimestamp(), attempt = 1,
        info = SerializeEventValue(sendable), ability = table.concat(abilityNames, ", "),
    }
    --Keep a private intact copy even if the shared request is lost or damaged.
    local outbox = self:get_or_add("_tmp_aiReactionOutbox", {})
    for key,bytes in pairs(outbox) do
        local previous = ReadAIReactionMessage(bytes)
        if previous ~= nil and TimestampAgeInSeconds(previous.timestamp) > g_aiActivityReactionExpirySeconds then
            outbox[key] = nil
        end
    end
    outbox[id] = dmhub.ToJson(message)
    WriteAIReactionMessage(self, "aiReactionRequests", id, message)
end

function creature:PumpAIReactionEvents()
    local token = dmhub.LookupToken(self)
    if token == nil then return end
    local localReceipts = self:get_or_add("_tmp_aiReactionReceipts", {})
    for id,bytes in pairs(localReceipts) do
        local receipt = ReadAIReactionMessage(bytes)
        if receipt ~= nil and type(receipt.timestamp) == "number"
            and TimestampAgeInSeconds(receipt.timestamp) > g_aiActivityReactionExpirySeconds then
            localReceipts[id] = nil
        end
    end
    for id,bytes in pairs(self:try_get("aiReactionRequests", {})) do
        local request = ReadAIReactionMessage(bytes)
        if request ~= nil and request.userid == dmhub.userid then
            local receiptBytes = localReceipts[id] or self:try_get("aiReactionReceipts", {})[id]
            if receiptBytes ~= nil then
                localReceipts[id] = receiptBytes
                --A lost acknowledgment is repaired without repeating evaluation.
                if self:try_get("aiReactionReceipts", {})[id] ~= receiptBytes then
                    local receipt = ReadAIReactionMessage(receiptBytes)
                    if receipt ~= nil then WriteAIReactionMessage(self, "aiReactionReceipts", id, receipt) end
                end
            else
                local receipt = {id = id, activityId = request.activityId,
                    timestamp = AIReactionTimestamp(), state = "evaluating"}
                local valid = request.id == id and type(request.timestamp) == "number"
                    and type(request.activityId) == "string" and type(request.eventName) == "string"
                    and type(request.info) == "table" and request.info.aiActivityId == request.activityId
                if not valid or TimestampAgeInSeconds(request.timestamp) >= g_aiReactionDeliverySeconds then
                    receipt.state = "failed"
                    receipt.reason = valid and "reaction event arrived after its delivery deadline" or "malformed reaction event"
                end
                localReceipts[id] = dmhub.ToJson(receipt)
                WriteAIReactionMessage(self, "aiReactionReceipts", id, receipt)
                if receipt.state == "evaluating" then
                    --The claim is written before evaluation. An interrupted claim
                    --is ambiguous, so a restarted client must never execute it again.
                    local ok, err = pcall(function()
                        local info = DeserializeEventValue(request.info)
                        info.remote = true
                        self:TriggerEvent(request.eventName, info, true, "skipLocal")
                    end)
                    receipt.state = ok and "evaluated" or "failed"
                    receipt.reason = not ok and tostring(err) or nil
                    localReceipts[id] = dmhub.ToJson(receipt)
                    WriteAIReactionMessage(self, "aiReactionReceipts", id, receipt)
                end
            end
        end
    end
end

--Called by the host while waiting. Delivery has a short deadline; real player
--choices and casts remain separate records and are never retried as events.
function creature:GetAIReactionDeliveryStatus(activityId)
    local pending, description, failure = 0, nil, nil
    local requests = table.shallow_copy(self:try_get("aiReactionRequests", {}))
    for id,bytes in pairs(self:try_get("_tmp_aiReactionOutbox", {})) do requests[id] = bytes end
    for id,bytes in pairs(requests) do
        local request = ReadAIReactionMessage(bytes)
        if request ~= nil and request.activityId == activityId then
            local receipt = ReadAIReactionMessage(self:try_get("aiReactionReceipts", {})[id])
            local valid = request.id == id and type(request.timestamp) == "number"
                and type(request.ability) == "string" and type(request.info) == "table"
            local age = valid and TimestampAgeInSeconds(request.timestamp) or math.huge
            if receipt ~= nil and (receipt.id ~= id or receipt.activityId ~= activityId) then receipt = nil end
            if not valid then
                failure = "malformed reaction delivery record"
            elseif receipt ~= nil and receipt.state == "failed" then
                failure = receipt.reason or "reaction event evaluation failed"
            elseif receipt == nil or receipt.state ~= "evaluated" then
                pending = pending + 1
                description = "client to evaluate " .. request.ability
                if age >= g_aiReactionDeliverySeconds then
                    failure = receipt ~= nil and "reaction event evaluation was interrupted"
                        or "no reaction event acknowledgment after 15 seconds"
                elseif receipt == nil and self:try_get("_tmp_aiReactionOutbox", {})[id] ~= nil
                    and age >= (request.attempt or 1)*g_aiReactionRetrySeconds then
                    request.attempt = (request.attempt or 1) + 1
                    self._tmp_aiReactionOutbox[id] = dmhub.ToJson(request)
                    WriteAIReactionMessage(self, "aiReactionRequests", id, request)
                end
            end
        end
    end
    return pending, description, failure
end

--Which TriggerEvent passes an event runs on this creature: local-only triggers fire on this
--machine, the rest ("main") wherever its prompts are answered. Shared with the waits on an
--event (MCDMCreature.lua), so a wait expects exactly the passes DispatchEvent runs.
--- @param eventName string
--- @param info nil|table the event info
--- @return boolean hasLocal
--- @return boolean hasMain
--- @return string[] mainNames names of the main-pass triggers, for the relay log
function creature:EventTriggerPasses(eventName, info)
	local targetsOther = info ~= nil and info.subject ~= nil
	local hasLocal = false
	local hasMain = false
	local mainNames = {}
	for _,entry in ipairs(self:GetActiveModifiers()) do
		if entry.mod:HasTriggeredEvent(self, eventName, targetsOther, "localOnly") then
			hasLocal = true
		end
		if entry.mod:HasTriggeredEvent(self, eventName, targetsOther, "skipLocal") then
			hasMain = true
			mainNames[#mainNames+1] = entry.mod.triggeredAbility.name
		end
	end
	return hasLocal, hasMain, mainNames
end

function creature:DispatchEvent(eventName, info)
    StampEventCause(info)

    --Stamp the Monster AI's in-flight activity on the event so any prompt it
    --raises on a hero is tracked as a reaction the AI waits on. A mover's
    --OnMove stamps its own id ahead of us; the two agree.
    if g_aiActivityInProgress ~= nil and type(info) == "table" and info.aiActivityId == nil then
        info.aiActivityId = g_aiActivityInProgress
    end

    local triggeredOnOthers = false
    if info == nil or info.subject == nil then
        self:DispatchEventOnOthers(eventName, info)
        triggeredOnOthers = true
    end

	local mods = self:GetActiveModifiers()
	local targetsOther = info ~= nil and info.subject ~= nil
	local hasLocalOnlyTrigger, hasTrigger, abilityNames = self:EventTriggerPasses(eventName, info)

	-- Fire local-only triggers immediately on this machine, whoever controls the creature.
	if hasLocalOnlyTrigger then
		self:TriggerEvent(eventName, info, triggeredOnOthers, "localOnly")
	end

	if hasTrigger == false then
		--still remove any ongoing effects.
		if not hasLocalOnlyTrigger then
			self:RemoveOngoingEffectsOnTrigger(eventName, info)
		end
        if creature.debugTriggerHandler then
            creature.debugTriggerHandler(self, eventName, info, false)
        end
		return
	end

	local token = dmhub.LookupToken(self)
	---@cast token -nil
	local activecontroller = TokenPromptControllerId(token)

	--we are the best choice to handle this event.
	if activecontroller == nil then
		self:TriggerEvent(eventName, info, triggeredOnOthers, "skipLocal")
		return
	end

	local aiActivityId = info ~= nil and info.aiActivityId or nil
	if token.playerControlled and type(aiActivityId) == "string" and aiActivityId ~= "" then
		self:QueueAIReactionEvent(eventName, info, activecontroller, abilityNames)
		return
	end

	--A trigger set to "Fire after other abilities finish" waits for abilities running
	--where it is evaluated, and the controller's machine cannot see ones running here, so
	--hold the whole relay (its other triggers wait too), unless something waits on the event.
	local holdRelay = false
	if type(info) ~= "table" or rawget(info, "eventwaitid") == nil then
		for _,entry in ipairs(mods) do
			if entry.mod:HasTriggeredEvent(self, eventName, targetsOther, "skipLocal") then
				local ability = entry.mod.triggeredAbility
				if ability.triggerAfterCasts and ability:MayBePrompted() then
					holdRelay = true
					break
				end
			end
		end
	end

	if holdRelay then
		--Other code can still change the event's table, so relay it as it is now.
		local infoAtFire = info ~= nil and table.shallow_copy_with_meta(info) or nil
		ActivatedAbility.RunWhenCastsComplete(function()
			--The creature may have died and left the map while waiting; then nothing fires.
			if mod.unloaded or not token.valid or token.despawned or token.properties == nil then
				return
			end
			--Who controls the creature may have changed while waiting.
			local controller = TokenPromptControllerId(token)
			if controller == nil then
				token.properties:TriggerEvent(eventName, infoAtFire, triggeredOnOthers, "skipLocal")
			else
				token.properties:RelayEventToController(eventName, infoAtFire, controller, abilityNames)
			end
		end, {casterid = token.charid})
		return
	end

	self:RelayEventToController(eventName, info, activecontroller, abilityNames)
end

--Sends an event to the machine of the user who answers this creature's prompts;
--that machine evaluates the creature's triggers for it.
--- @param eventName string
--- @param info nil|table The event's details; tokens and creatures in it, including a creature
--- named by a function (a forced move's pusher), are sent as charid references.
--- @param activecontroller string The userid of the machine that should evaluate the triggers.
--- @param abilityNames string[] Names of the triggers being relayed, for the log.
function creature:RelayEventToController(eventName, info, activecontroller, abilityNames)
	local token = dmhub.LookupToken(self)
	if token == nil then
		return
	end

    if info ~= nil then
        local serializedInfo = {}
        local visited = {}
        for k,v in pairs(info) do
            v = UnwrapSymbolFunction(v)
            if type(v) == "table" then
                local id = dmhub.LookupTokenId(v)
                if id ~= nil then
                    serializedInfo[k] = "charid:" .. id
                else
                    --Recurse: live objects can hide inside nested tables --
                    --e.g. info.cast holds targets[].token CharacterToken
                    --userdata and an ability with function fields. See
                    --SerializeEventValue above.
                    serializedInfo[k] = SerializeEventValue(v, visited)
                end
            elseif type(v) == "userdata" then
                --Raw engine objects (e.g. a CharacterToken in info.attacker)
                --cannot be serialized: they upload as null while the userdata
                --stays in the local properties copy, which then logs
                --"Could not serialize user data value" on every subsequent
                --write to this token. Convert tokens to charid references
                --(the consumer in RefreshToken resolves these back to
                --properties) and drop anything else.
                local id = nil
                --any engine userdata, not only tokens; the pcall guards the read.
                local ud = v --[[@as any]]
                pcall(function() id = ud.charid end)
                if type(id) == "string" and id ~= "" then
                    serializedInfo[k] = "charid:" .. id
                end
            elseif type(v) ~= "function" then
                serializedInfo[k] = v
            end
        end

        info = serializedInfo
    end

	token:ModifyProperties{
		description = "Dispatch Event",
		undoable = false,
		execute = function()
			local triggeredEvents = self:get_or_add("triggeredEvents", {})
			triggeredEvents[g_triggeredEventsVersionKey] = 2

            --Drop old or broken events, including ones an older version left behind.
            local queued = 0
            for key,event in pairs(triggeredEvents) do
                if key ~= g_triggeredEventsVersionKey then
                    local age = type(event) == "table" and EventTimestampAge(event.timestamp) or nil
                    if age == nil or age > 30 then
                        triggeredEvents[key] = nil
                    else
                        queued = queued + 1
                    end
                end
            end

			triggeredEvents[dmhub.GenerateGuid()] = {
				userid = activecontroller,
				timestamp = ServerTimestamp(),
				eventName = eventName,
				info = info,
			}

            print("TRIGGERRELAY:: SEND", eventName, "for", token.name, token.charid, "to", activecontroller,
                "abilities=" .. table.concat(abilityNames, ", "), "queued=" .. (queued + 1))
		end,
	}
end

function creature:TriggeredAbilityEnabled(ability)
	local activeTriggers = self:try_get("activeTriggers", {})
	local value = activeTriggers[ability.guid]
	if value == nil then
		return true
	end

	return value
end

--sets if a triggered ability is set to auto-activate or not. TODO: Keep for Draw Steel?
function creature:SetTriggeredAbilityEnabled(ability, value)
	local activeTriggers = self:get_or_add("activeTriggers", {})
	if value == true then
		value = nil
	end
	activeTriggers[ability.guid] = value
end

--- @class ActiveTrigger: GameType
--- @field new fun(o?: table): ActiveTrigger
--- @field timestamp number|string Server time once resolved; the ServerTimestamp() placeholder string until then.
--- @field expiryTimestamp number|string As timestamp; 0 on entries made before the field existed.
--- @field id string
--- @field charid string
--- @field free boolean
--- @field hostile boolean
--- @field heroicResourceCost number
--- @field targets string[]
--- @field candidateTargets boolean True when targets are candidates of which the reactor picks one, rather than all being affected.
--- @field chosenTargetId false|string With candidateTargets, the candidate the reactor picked.
--- @field mergeKey false|string Groups prompts one event raised for several subjects, which share a single triggered action.
--- @field mergedInto false|string Set on every prompt of a merged group but the one fronting it; the panel hides these.
--- @field mergeMembers false|table<string,string> On the front prompt of a merged group: subject charid -> the prompt id that owns it.
--- @field powerRollModifier false|CharacterModifier
--- @field triggered boolean|number
--- @field dismissed boolean
--- @field ping false|string
--- @field text string
--- @field retargetid false|string
--- @field rules string
--- @field activateText string The name of mode 1 of a multi-mode trigger.
--- @field activateRules string The rules text of mode 1 of a multi-mode trigger.
--- @field activateModeIndex number The modeList index the trigger's own card runs: 1, unless mode 1's condition failed and a later mode took the card.
--- @field modes {text: string, rules: string, modeIndex: number|nil, unavailable: boolean|nil, conditionReason: string|nil, injectedBy: string|nil, targets: string[]|nil}[] modeIndex is the entry's position in the ability's modeList (see ModeIndexForTriggered). unavailable/conditionReason mark a mode whose condition is not met but which is offered anyway, greyed out, with that reason shown. injectedBy is the TriggerModeMarker of a trigger modifier that added the mode (MCDMModifyTriggers). targets (merged prompts only) are the charids of the subjects whose own prompt offers the mode.
--- @field casterid false|string The id of the caster of the ability that caused the trigger.
--- @field originalAbilityRange number the range of the original ability that caused the trigger.
--- @field abilityGuid false|string The guid of the TriggeredAbility that created this prompt.
--- @field abilityName false|string The name of the TriggeredAbility that created this prompt.
--- @field watcherUserid false|string The user whose session hosts the sustain coroutine watching this prompt.
--- @field auraControllerId false|string
--- @field execSymbols false|table SerializeEventValue-encoded event symbols for orphan recovery.
--- @field execTargets false|table SerializeEventValue-encoded targets for orphan recovery.
--- @field aiActivityId false|string The Monster AI activity (move or cast) waiting for this prompt.
--- @field _tmp_tokenid? string Roll dialog copy only: charid of the token the trigger belongs to.
--- @field _tmp_refreshTime? number Roll dialog copy only: dmhub.Time() of the last send (0 forces a re-send).
--- @field _tmp_triggerIndexes? {targetIndex: number, triggerIndex: number, targetid: string|nil}[] Roll dialog copy only: the power roll rows this prompt covers; read with try_get.
ActiveTrigger = RegisterGameType("ActiveTrigger")
ActiveTrigger.id = ""
ActiveTrigger.charid = ""
ActiveTrigger.free = true
--A hostile trigger is a harmful prompt forced on the creature (e.g. Bleeding
--damage) rather than a beneficial reaction offer. Hostile triggers never age
--out -- they stay until manually activated or dismissed -- and display with a
--red icon instead of the gold/blue trigger colors.
ActiveTrigger.hostile = false
ActiveTrigger.timestamp = 0
ActiveTrigger.heroicResourceCost = 0
ActiveTrigger.epicResourceCost = 0
ActiveTrigger.clearOnDismiss = false
ActiveTrigger.dismissOnTrigger = false
ActiveTrigger.powerRollModifier = false
ActiveTrigger.noDeduplicate = false
ActiveTrigger.targets = {}
--With candidateTargets set, targets are options the reactor picks one of (e.g.
--Parry when one strike damages three allies) and chosenTargetId records the
--pick. Otherwise every target is affected. See NeedsTargetChoice / GetTargetId.
ActiveTrigger.candidateTargets = false
ActiveTrigger.chosenTargetId = false

--One event can raise this prompt for several subjects at once (My Life For
--Yours when a blast damages three allies and the Censor), yet they all spend
--the same single triggered action, so the panel folds them into one card with
--a subject picker. mergeKey groups them; the first prompt on the list fronts
--the group and carries mergeMembers, the rest carry mergedInto and are hidden.
--Accepting the front card routes the pick -- see DispatchAvailableTrigger.
ActiveTrigger.mergeKey = false
ActiveTrigger.mergedInto = false
ActiveTrigger.mergeMembers = false
ActiveTrigger.triggered = false
ActiveTrigger.dismissed = false
ActiveTrigger.ping = false
ActiveTrigger.retargetid = false
--Set when a power-roll trigger with a trigger-before action (e.g. Vanguard's
--Parry shift) is accepted, and cleared when that action finishes resolving on
--the owner's client. While any player trigger has this set, the caster's roll
--dialog holds the roll -- so the before-action completes before the tier
--effects (damage, forced movement) execute.
ActiveTrigger.resolving = false
ActiveTrigger.text = "Trigger"
--A multi-mode trigger (a TriggeredAbility with multipleModes) keeps mode 1 out
--of the modes list: activateText/activateRules are its name and rules, and
--modes holds the remaining modes whose conditions passed. See UsesModeHeading.
ActiveTrigger.activateText = "Activate"
ActiveTrigger.activateRules = ""
ActiveTrigger.activateModeIndex = 1
ActiveTrigger.rules = ""
ActiveTrigger.modes = {}
ActiveTrigger.casterid = false
ActiveTrigger.originalAbilityRange = 0
ActiveTrigger.params = {}

--Orphan-recovery context. A prompt's executor is a session-local coroutine
--(the sustain coroutine in TriggeredAbility.lua), so a prompt that survives a
--restart or reload -- hostile prompts never expire -- comes back with no
--executor. These fields let an accepting client rebuild and run the cast via
--TriggeredAbility.ActivateOrphanedTrigger: abilityGuid/abilityName identify
--the TriggeredAbility on the caster's modifiers, watcherUserid identifies the
--user whose session hosts the live coroutine (only that user may adopt an
--orphan, to avoid double-firing against a coroutine alive on another
--machine), and execSymbols/execTargets are the SerializeEventValue-encoded
--event context.
ActiveTrigger.abilityGuid = false
ActiveTrigger.abilityName = false
ActiveTrigger.watcherUserid = false
ActiveTrigger.auraControllerId = false
ActiveTrigger.execSymbols = false
ActiveTrigger.execTargets = false
ActiveTrigger.aiActivityId = false

--A prompt card that offers an ability invocation rather than a triggered
--ability: a serialization-safe AbilityInvocation record (see
--AbilityInvokeAbility.lua). These cards have no sustain coroutine at all;
--acceptance is consumed by AbilityInvocation.ActivateInvocationPrompt via the
--interaction hook in DispatchAvailableTrigger below, on the accepting client.
--Dispatched by AbilityInvocation.PromptStandardAbility.
ActiveTrigger.invocation = false

--expiryTimestamp is the clock the age-out below runs on. It is separate from
--timestamp (which orders the prompts in the trigger panel) because it gets
--reset on every pending trigger whenever the user interacts with any one of
--them -- see ActiveTrigger.RefreshAllTimers. Entries created before this field
--existed have 0 here and fall back to timestamp.
ActiveTrigger.expiryTimestamp = 0

--An AI activity's event marker is replaced by one marker per prompt on the
--player's token. The AI host can see these records, so it can wait across
--clients without keeping the prompt card alive after the player has made a
--choice. The activity is a monster move (opportunity attacks) or an ability
--cast (Repulsive Ward and other prompts its damage or effects provoke).
--state defaults to "awaiting_choice", which expects a prompt card keyed by
--reactionId in availableTriggers. Pass "resolving" for a reaction the player
--already chose without one -- a power-roll trigger accepted on the monster's
--roll whose effect resolves after the roll -- so the AI does not report the
--marker as having no matching prompt.
--- @param activityId string
--- @param reactionId string
--- @param abilityName string|nil
--- @param state nil|"awaiting_choice"|"resolving"
function creature:BeginPendingAIActivityReaction(activityId, reactionId, abilityName, state)
    if type(activityId) ~= "string" or activityId == "" or type(reactionId) ~= "string" or reactionId == "" then
        return
    end

    local token = dmhub.LookupToken(self)
    if token == nil then
        return
    end

    token:ModifyProperties{
        description = "Begin AI Reaction",
        undoable = false,
        combine = true,
        execute = function()
            self:AddPendingAIActivityReaction(activityId, reactionId, abilityName, state)
        end,
    }
end

--The marker write BeginPendingAIActivityReaction makes, for a caller already
--inside a ModifyProperties that needs the marker in the same write.
--- @param activityId string
--- @param reactionId string
--- @param abilityName string|nil
--- @param state nil|"awaiting_choice"|"resolving"
function creature:AddPendingAIActivityReaction(activityId, reactionId, abilityName, state)
    local pendingReactions = self:get_or_add("pendingAIActivityReactions", {})
    for id,entry in pairs(pendingReactions) do
        if type(entry) == "table" and entry.state == "completed" and entry.timestamp ~= nil
            and TimestampAgeInSeconds(entry.timestamp) > g_aiActivityReactionExpirySeconds then
            pendingReactions[id] = nil
        end
    end
    pendingReactions[reactionId] = {
        activityId = activityId,
        timestamp = ServerTimestamp(),
        state = state or "awaiting_choice",
        ability = abilityName,
    }
end

function creature:CompletePendingAIActivityReaction(activityId, reactionId)
    if type(reactionId) ~= "string" or reactionId == "" then
        return
    end

    local token = dmhub.LookupToken(self)
    local pendingReactions = self:try_get("pendingAIActivityReactions")
    if token == nil or pendingReactions == nil then
        return
    end

    local entry = pendingReactions[reactionId]
    if entry == nil or (type(activityId) == "string" and entry.activityId ~= activityId) then
        return
    end

    token:ModifyProperties{
        description = "Complete AI Reaction",
        undoable = false,
        combine = true,
        execute = function()
            --Retain completion so late callbacks can see that this reaction
            --already ended. A later Begin call collects old terminal records.
            pendingReactions[reactionId] = {activityId = entry.activityId,
                timestamp = ServerTimestamp(), state = "completed", ability = entry.ability}
        end,
    }
end

--Who accepted the reaction and when are stamped on the marker, so a cast that
--never reports back can be told apart from one still running (EMHPEMCY): the
--banner offers Skip once it is old, and the accepter's next launch clears it.
function creature:SetAIActivityReactionResolving(activityId, reactionId)
    local entry = self:try_get("pendingAIActivityReactions", {})[reactionId]
    local token = dmhub.LookupToken(self)
    if token ~= nil and entry ~= nil and entry.activityId == activityId and entry.state ~= "completed" then
        token:ModifyProperties{
            description = "Resolve AI Reaction", undoable = false,
            execute = function()
                entry.state = "resolving"
                entry.resolvingSince = ServerTimestamp()
                entry.resolvingBy = dmhub.userid
                entry.resolvingLaunch = g_appLaunchId
            end,
        }
    end
end

--Completes the "resolving" markers this user accepted in an earlier run of the
--app. Their casts died with that run (a crash or restart mid-roll), so nothing
--else would complete them. Markers from before the stamps were added are left.
function creature:CompleteReactionsOrphanedByRestart()
    for id,entry in pairs(self:try_get("pendingAIActivityReactions", {})) do
        if type(entry) == "table" and entry.state == "resolving" and entry.resolvingBy == dmhub.userid
            and entry.resolvingLaunch ~= nil and entry.resolvingLaunch ~= g_appLaunchId then
            self:CompletePendingAIActivityReaction(entry.activityId, id)
        end
    end
end

--The 4th return is the reaction id the description names. It is also the key
--of the prompt in availableTriggers, so the AI's banner can offer Dismiss on it.
function creature:GetAIActivityReactionStatus(activityId)
    local pending, description, failure = self:GetAIReactionDeliveryStatus(activityId)
    local reactionId = nil
    local triggers = self:try_get("availableTriggers", {})
    for id,entry in pairs(self:try_get("pendingAIActivityReactions", {})) do
        if type(entry) == "table" and entry.activityId == activityId and entry.state ~= "completed" then
            pending = pending + 1
            reactionId = id
            description = entry.state == "resolving" and "reaction to finish: " .. (entry.ability or "reaction")
                or "player to answer " .. (entry.ability or "reaction")
            --The marker is a plain table leaf, so the writer's own copy holds the
            --ServerTimestamp() placeholder until the server echo. That is a live
            --record of age zero, not an expired one (see EventTimestampAge).
            local age = EventTimestampAge(entry.timestamp) or math.huge
            if entry.state == "failed" then
                failure = entry.reason or "reaction evaluation failed"
            elseif age > g_aiActivityReactionExpirySeconds then
                failure = "reaction completion could not be confirmed"
            elseif entry.state ~= "resolving" and triggers[id] == nil and age >= g_aiReactionDeliverySeconds then
                failure = "reaction marker has no matching player prompt"
            end
        end
    end
    return pending, description, failure, reactionId
end

function creature:CountPendingAIActivityReactions(activityId)
    local result = 0
    for _,entry in pairs(self:try_get("pendingAIActivityReactions", {})) do
        if type(entry) == "table" and entry.activityId == activityId and entry.state ~= "completed"
            and EventTimestampAge(entry.timestamp) ~= nil
            and EventTimestampAge(entry.timestamp) <= g_aiActivityReactionExpirySeconds then
            result = result + 1
        end
    end
    return result
end

--When this client first saw each turn-claim marker in its current state, by
--reaction id: {state = ..., at = dmhub.Time()}. TurnClaimResolving ages a
--marker by the larger of its server age and this local age, because the server
--age can stay below the limit for good (YEYM2H54): the writer's own copy keeps
--the ServerTimestamp() placeholder (age 0) when the completion is written
--before the first write's echo, and a client whose server clock has fallen
--behind (a Mac that slept) reads fresh server stamps as minutes in the future.
--- @type table<string, {state: any, at: number}>
local g_turnClaimSeen = {}

--The name of this hero's accepted trigger whose cast may still claim the turn,
--or nil. The prompt card goes the moment it is accepted, but Hesitation Is
--Weakness only moves initiative once its cast runs, so TriggeredAbility.lua
--leaves a "turn-claim" marker in the card's removal write. The Monster AI's turn
--choice must wait on it, or its initiative write crosses the claim's (BR8M9Z2W).
--- @return string|nil
function creature:TurnClaimResolving()
    --Completed markers hold a little longer: the claim's initiative write
    --lands just after the cast finishes. The limit stops a completion lost in
    --transit from holding the table for good.
    local waitSeconds = 60
    local settleSeconds = 2
    local now = dmhub.Time()
    for id,entry in pairs(self:try_get("pendingAIActivityReactions", {})) do
        if type(entry) == "table" and entry.activityId == "turn-claim" then
            local age = EventTimestampAge(entry.timestamp)
            if age ~= nil then
                local seen = g_turnClaimSeen[id]
                if seen == nil or seen.state ~= entry.state then
                    seen = {state = entry.state, at = now}
                    g_turnClaimSeen[id] = seen
                end
                age = math.max(age, now - seen.at)
                local limit = entry.state == "completed" and settleSeconds or waitSeconds
                if age < limit then
                    return type(entry.ability) == "string" and entry.ability or "trigger"
                end
            end
        end
    end
    return nil
end

--Which ability started this creature's turn this round, when one did (Hesitation
--Is Weakness and other "Manipulate Combat Order: Begin Turn" casts). Lets a turn
--claim refuse a turn that the same ability started. Set by RecordTurnClaim.
--- @type false|{combat: string|nil, round: number, ability: string}
creature.turnClaim = false

--Records that `abilityName` started this creature's current turn. Call inside
--ModifyProperties.
--- @param abilityName string
function creature:RecordTurnClaim(abilityName)
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then
        return
    end
    self.turnClaim = {
        combat = q:try_get("guid"),
        round = q.round,
        ability = string.lower(abilityName),
    }
end

--The lower-cased name of the ability that started this creature's turn in the
--current round of the current combat, or nil.
--- @return string|nil
function creature:TurnClaimedBy()
    local claim = self.turnClaim
    local q = dmhub.initiativeQueue
    if not claim or q == nil or q.hidden then
        return nil
    end
    if claim.combat ~= q:try_get("guid") or claim.round ~= q.round then
        return nil
    end
    return claim.ability
end

--How long a trigger prompt stays available before it ages out. This is a
--garbage-collection backstop, not a gameplay timer: in combat the sustain
--coroutine in TriggeredAbility.lua ends a prompt as turns go by
--(TriggeredAbility.PromptTurnWatch), normally long before this fires. The cases that actually reach this
--clock are orphaned entries whose watcher coroutine died (with a reload or a
--previous session), invocation prompt cards (which have no coroutine at all),
--and prompts raised out of combat where the turn id never advances.
local g_triggerExpirySeconds = 600

--Once a trigger has fewer than this many seconds left, the prompt shows a thin
--bar across its top that drains away as the trigger dies.
local g_triggerExpiryWarningSeconds = 20

--Don't bother re-stamping a trigger that was stamped this recently. This keeps
--a mass dispatch (18 gnolls all getting Death Circle in one frame) from
--re-stamping every sibling once per dispatched trigger.
local g_triggerRefreshDebounceSeconds = 2

--Age of a trigger for expiry purposes.
local function TriggerExpiryAge(value)
    local timestamp = value.expiryTimestamp
    if timestamp == nil or timestamp == 0 then
        timestamp = value.timestamp
    end
    return TimestampAgeInSeconds(timestamp)
end

--Whether this trigger has aged out. Hostile triggers never age out: they must
--be manually resolved or dismissed.
local function TriggerExpired(value)
    if value.hostile then
        return false
    end
    return TriggerExpiryAge(value) > g_triggerExpirySeconds
end

--Seconds until this trigger ages out. May be negative.
function ActiveTrigger:SecondsUntilExpiry()
    return g_triggerExpirySeconds - TriggerExpiryAge(self)
end

--Fraction (0-1) of the expiry warning window this trigger has left, or nil if
--it is not close enough to expiry to warn about yet. Drives the draining bar on
--the trigger prompt.
function ActiveTrigger:ExpiryWarningFraction()
    if self.hostile then
        return nil
    end

    local remaining = self:SecondsUntilExpiry()
    if remaining >= g_triggerExpiryWarningSeconds then
        return nil
    end

    if remaining <= 0 then
        return 0
    end

    return remaining/g_triggerExpiryWarningSeconds
end

--Reset the expiry clock on every pending trigger prompt in the game (on tokens
--we have permission to modify). Called whenever the user interacts with a
--trigger: a batch of simultaneous triggers is resolved one at a time, and with
--a single shared window the tail of the batch silently vanished while the
--Director was still working through it.
function ActiveTrigger.RefreshAllTimers()
    for _,tok in ipairs(dmhub.allTokens) do
        if tok.valid and tok.canControl then
            local availableTriggers = tok.properties:try_get("availableTriggers")
            if availableTriggers ~= nil then
                local refreshKeys = nil
                for key,value in pairs(availableTriggers) do
                    local age = TriggerExpiryAge(value)
                    --Only refresh live prompts: an entry that has already aged
                    --out is on its way to being cleared and must not be revived.
                    --Hostile triggers never expire, so they need no re-stamping.
                    if (not value.dismissed) and (not value.hostile) and age > g_triggerRefreshDebounceSeconds and age <= g_triggerExpirySeconds then
                        refreshKeys = refreshKeys or {}
                        refreshKeys[#refreshKeys+1] = key
                    end
                end

                if refreshKeys ~= nil then
                    tok:ModifyProperties{
                        description = "Refresh Triggers",
                        undoable = false,
                        combine = true,
                        execute = function()
                            for _,key in ipairs(refreshKeys) do
                                local value = availableTriggers[key]
                                if value ~= nil then
                                    value.expiryTimestamp = ServerTimestamp()
                                end
                            end
                        end,
                    }
                end
            end
        end
    end
end

--Trigger interactions all happen inside a token:ModifyProperties block, and
--RefreshAllTimers calls ModifyProperties on other tokens, so the refresh is
--deferred out of the caller's block rather than nested inside it. The pending
--flag collapses a burst of interactions (e.g. Dismiss Triggers, which
--re-dispatches every trigger on the token) into one pass.
local g_triggerRefreshPending = false
local function ScheduleTriggerTimerRefresh()
    if g_triggerRefreshPending then
        return
    end

    g_triggerRefreshPending = true
    dmhub.Schedule(0.01, function()
        g_triggerRefreshPending = false
        if mod.unloaded then
            return
        end

        ActiveTrigger.RefreshAllTimers()
    end)
end

function ActiveTrigger:DismissOnTrigger()
    return self.dismissOnTrigger
end

--True while the prompt has several candidate targets and none has been picked.
function ActiveTrigger:NeedsTargetChoice()
    return self.candidateTargets and #self.targets > 1 and not self.chosenTargetId
end

--The charid this prompt applies to: the reactor's pick when there were several
--candidates, otherwise its only target. A multi-candidate prompt accepted
--without a pick (e.g. by the Monster AI) falls back to the first candidate.
--- @return string|nil
function ActiveTrigger:GetTargetId()
    local chosenTargetId = self.chosenTargetId
    if chosenTargetId then
        return chosenTargetId
    end
    return self.targets[1]
end

--- Whether the user may dismiss this prompt without activating it. A hostile
--- prompt is a harmful effect forced on the creature, so under "Strictly
--- Enforce Action Economy and Resource Costs" a player (or a player host)
--- must accept it: the trigger panel withdraws its close button and its
--- Dismiss button. The Director is never restricted.
function ActiveTrigger:CanDismiss()
    return (not self.hostile) or (not StrictActionEconomyEnforced())
end

--- Whether the trigger panel's "Dismiss Triggers" button clears this prompt.
--- Hostile prompts are always left alone, even where CanDismiss lets the player
--- close them one at a time, so clearing optional reactions never throws away
--- Bleeding damage or a saving throw.
function ActiveTrigger:CanDismissInBulk()
    return self:CanDismiss() and not self.hostile
end

function ActiveTrigger:GetText()
	if self.powerRollModifier then
		return self.powerRollModifier.name
	end

	return self.text
end

function ActiveTrigger:GetRulesText()
	if self.powerRollModifier then
		return self.powerRollModifier:try_get("rules", "")
	end

	return self.rules
end

--A multi-mode trigger prompt draws one card per mode: mode 1 is the trigger's
--own card and the rest are the enhancement-option cards below it. When there
--are additional modes the trigger's name and prompt go into heading boxes above
--the whole group and every card carries its own mode's name and rules, so mode
--1 is not anonymised by the trigger's name/prompt -- see DrawSteelTriggerPanel.
--
--This is only for mode-driven triggers. A powerRollModifier trigger's
--"enhancement options" are extra resource spends rather than modes, so its
--single card keeps the trigger's own name and rules.
--The modeList index that a `triggered` value selects, which is what drives
--symbols.mode and so which behaviors run. A mode whose condition fails and
--carries no Condition Reason is never offered, leaving a hole in modes, so an
--option's position here is not its position in modeList -- each entry records
--the index it came from. Prompts serialized before modeIndex existed, and the
--non-numeric `triggered == true` case (mode 1, the trigger's own card), fall
--back to the positional reading. The trigger's own card runs activateModeIndex
--(mode 1 unless its condition failed).
function ActiveTrigger:ModeIndexForTriggered(triggered)
	if type(triggered) ~= "number" then
		return self.activateModeIndex
	end

	local entry = self.modes[triggered]
	if entry ~= nil and entry.modeIndex ~= nil then
		return entry.modeIndex
	end

	return triggered + 1
end

function ActiveTrigger:UsesModeHeading()
	return (not self.powerRollModifier) and #self.modes > 0
end

function ActiveTrigger:IsFreeTriggeredAbility()
    if self.powerRollModifier then
        return self.powerRollModifier.type == "free" or self.powerRollModifier.type == "passive"
    end

    return self.free
end

--- The trigger's pressable options: extra resource spends (priced by cost) for a power roll modifier, else its modes.
--- @param token CharacterToken
--- @return {text: string, rules: string, cost: number|nil, modeIndex: number|nil, unavailable: boolean|nil, conditionReason: string|nil, targets: string[]|nil}[]
function ActiveTrigger:EnhancementOptions(token)

	if self.powerRollModifier then
	    local result = {}
		local additionalModifiers = token.properties:GetAdditionalCostModifiersForPowerTableTrigger(self.powerRollModifier)
		for _,modifier in ipairs(additionalModifiers) do
			local amount = ExecuteGoblinScript(modifier:try_get("resourceCostAmount", 1), token.properties:LookupSymbol{}, 1)
			local text = string.format("%d %s", amount, token.properties:GetHeroicResourceName())
			local rules = modifier:try_get("rulesText", "")
			local available = token.properties:GetHeroicOrMaliceResourcesAvailableToSpend()
			if amount <= available then
				result[#result+1] = {
					text = text,
					rules = rules,
                    cost = amount,
				}
			end
		end
        return result
	end

    return self.modes
end


--Keys of availableTriggers entries already reported as untyped, so a stub that
--lingers until Repair removes it logs once rather than every frame.
local g_reportedUntypedTriggers = {}

--An availableTriggers entry that is not a typed ActiveTrigger (no metatable)
--is a hollow stub: a stale sub-field write that landed after the record was
--cleared, or a same-frame patch fold, recreated the key holding one or two
--fields and no __typeName. It has none of ActiveTrigger's methods, so any
--consumer that calls one on it crashes (report VFB3EC4V: ActivateOrphanedTrigger
--calling record:try_get). Consumers must never see one; creature:Repair
--deletes it on the next validation pass. Logged once per key so the source
--of the stale write can be traced (see TRIGGERGUARD:: lines).
local function IsUntypedTrigger(key, value)
	if type(value) == "table" and getmetatable(value) ~= nil then
		return false
	end

	if not g_reportedUntypedTriggers[key] then
		g_reportedUntypedTriggers[key] = true
		local fields = {}
		if type(value) == "table" then
			for k,_ in pairs(value) do fields[#fields+1] = tostring(k) end
			table.sort(fields)
		end
		printf("TRIGGERGUARD:: untyped availableTriggers entry %s (%s) fields={%s}; ignoring until Repair removes it", tostring(key), type(value), table.concat(fields, ","))
	end
	return true
end

--- @return nil|table<string,ActiveTrigger>
function creature:GetAvailableTriggers(excludeDismissed)
	local availableTriggers = self:try_get("availableTriggers")
	if availableTriggers == nil then
		return nil
	end

	local hasExpired = false
	local hasValid = false
	for key,value in pairs(availableTriggers) do
		if IsUntypedTrigger(key, value) or TriggerExpired(value) or value.id ~= key then
			hasExpired = true
		elseif (not value.dismissed) or (not excludeDismissed) then
			hasValid = true
		end
	end

	if not hasValid then
		return nil
	end

	if not hasExpired then
		return availableTriggers
	end

	local result = {}
	for key,value in pairs(availableTriggers) do
		if (not IsUntypedTrigger(key, value)) and value.id == key and ((not value.dismissed) or (not excludeDismissed)) then
			if not TriggerExpired(value) then
				result[key] = value
			end
		end
	end

	return result
end

--The typed record for a prompt id, or nil if there is none or the stored
--entry is an untyped stub (see IsUntypedTrigger). For readers that must see
--the raw stored record rather than GetAvailableTriggers' filtered view --
--the deferred acceptance consumers, which re-read the record 0.25s after the
--accept was recorded, by which time an echo may have replaced it.
--- @return nil|ActiveTrigger
function creature:GetAvailableTriggerRecord(triggerid)
	local availableTriggers = self:try_get("availableTriggers")
	local record = availableTriggers ~= nil and availableTriggers[triggerid] or nil
	if record == nil or IsUntypedTrigger(triggerid, record) then
		return nil
	end
	return record
end

--Drop one subject from a merged group's front card: that creature has left
--play, so it is no longer a candidate. Returns false once none are left.
local function RemoveMergedCandidate(front, charid)
	if front.mergeMembers == false then
		return true
	end

	local members = {}
	for id,promptid in pairs(front.mergeMembers) do
		if id ~= charid then
			members[id] = promptid
		end
	end
	front.mergeMembers = members

	local targets = {}
	for _,id in ipairs(front.targets) do
		if id ~= charid then
			targets[#targets+1] = id
		end
	end
	front.targets = targets

	local modes = {}
	for _,entry in ipairs(front.modes) do
		local copy = DeepCopy(entry)
		if copy.targets ~= nil then
			local kept = {}
			for _,id in ipairs(copy.targets) do
				if id ~= charid then
					kept[#kept+1] = id
				end
			end
			copy.targets = kept
		end

		--a mode nobody is left to use drops off the card with them.
		if copy.targets == nil or #copy.targets > 0 then
			modes[#modes+1] = copy
		end
	end
	front.modes = modes

	front.candidateTargets = #front.targets > 1
	return #front.targets > 0
end

--The prompt fronting a merged group is going away (its own subject died or
--stopped qualifying). Hand the group to a surviving member so the others keep
--their single card instead of scattering back into one card each. goneCharid
--is a subject leaving play in the same breath, which no heir may inherit.
local function PromoteMergedTriggerGroup(availableTriggers, cleared, goneCharid)
	if cleared == nil or cleared.mergeMembers == false then
		return
	end

	--subjects the departing prompt itself owned; they leave with it.
	local gone = {}
	if goneCharid ~= nil then
		gone[goneCharid] = true
	end
	for charid,id in pairs(cleared.mergeMembers) do
		if id == cleared.id then
			gone[charid] = true
		end
	end

	local heir = nil
	for charid,id in pairs(cleared.mergeMembers) do
		if heir == nil and (not gone[charid]) then
			local other = availableTriggers[id]
			if other ~= nil and (not other.dismissed) and (not other.triggered) then
				heir = other
			end
		end
	end

	if heir == nil then
		return
	end

	local members = {}
	for charid,id in pairs(cleared.mergeMembers) do
		local other = availableTriggers[id]
		if (not gone[charid]) and other ~= nil and (not other.dismissed) then
			members[charid] = id
		end
	end

	local function surviving(list)
		local result = {}
		for _,charid in ipairs(list or {}) do
			if members[charid] ~= nil then
				result[#result+1] = charid
			end
		end
		return result
	end

	--the heir carries the whole group's candidates and modes, so its own
	--`triggered` still reads as a position in this list -- ModeIndexForTriggered
	--maps it back to the ability's modeList either way.
	heir.targets = surviving(cleared.targets)

	local modes = {}
	for _,entry in ipairs(cleared.modes) do
		local copy = DeepCopy(entry)
		copy.targets = surviving(entry.targets)
		if #copy.targets > 0 then
			modes[#modes+1] = copy
		end
	end
	heir.modes = modes

	heir.mergeMembers = members
	heir.candidateTargets = #heir.targets > 1
	heir.mergedInto = false

	for _,id in pairs(members) do
		if id ~= heir.id then
			local other = availableTriggers[id]
			if other ~= nil then
				other.mergedInto = heir.id
			end
		end
	end
end

-- called when another token is deleted.
--- @param charid string The character id of the token being deleted.
function creature:OnTokenDelete(charid)
    local clears = nil
    local shrinks = nil
	local availableTriggers = self:get_or_add("availableTriggers", {})
    for key,value in pairs(availableTriggers) do
        if table.contains(value.targets, charid) then
            --A merged group's front card lists every subject, so one death must take
            --that candidate off the card rather than the whole card with it, which
            --would scatter the group. Only the dead subject's own prompt is cleared.
            if value.mergeMembers ~= false and value.mergeMembers[charid] ~= value.id then
                shrinks = shrinks or {}
                shrinks[#shrinks+1] = value
            else
                clears = clears or {}
                clears[#clears+1] = key
            end
        end
    end

    if clears == nil and shrinks == nil then
        return
    end

    local token = dmhub.LookupToken(self)
    if token ~= nil then
        token:ModifyProperties{
            description = "Clear Available Triggers",
            execute = function()
                for _,front in ipairs(shrinks or {}) do
                    if not RemoveMergedCandidate(front, charid) then
                        availableTriggers[front.id] = nil
                    end
                end

                for _,key in ipairs(clears or {}) do
                    PromoteMergedTriggerGroup(availableTriggers, availableTriggers[key], charid)
                    availableTriggers[key] = nil
                end
            end,
        }
    end
end

--The position in `modes` that selects the ability's modeList entry `modeIndex`,
--as an ActiveTrigger.triggered value. The inverse of ModeIndexForTriggered:
--each prompt of a merged group hides the modes its own subject fails, so one
--mode sits at different positions in different members' lists.
local function TriggeredValueForModeIndex(record, modeIndex)
	if modeIndex == nil or modeIndex == record.activateModeIndex then
		return true
	end

	for i,entry in ipairs(record.modes) do
		if entry.modeIndex == modeIndex then
			return i
		end
	end

	return true
end

--Fold a newly raised prompt into the group of prompts the same event already
--raised for other subjects, if there is one. The new prompt is still stored --
--its own coroutine goes on watching it, and it is what actually runs if its
--subject is the one picked -- but it is marked mergedInto so the panel draws
--only the group's front card. See ActiveTrigger.mergeKey.
local function MergeTriggerIntoGroup(availableTriggers, triggerInfo)
	if triggerInfo.mergeKey == false or availableTriggers[triggerInfo.id] ~= nil then
		return
	end

	local leader = nil
	for _,other in pairs(availableTriggers) do
		if other.mergeKey == triggerInfo.mergeKey and other.mergedInto == false and (not other.dismissed) and (not other.triggered) then
			leader = other
			break
		end
	end

	if leader == nil then
		return
	end

	--The group's front card runs the leader's activate mode for every member, so
	--a prompt whose own card runs a different mode stays a separate card.
	if leader.activateModeIndex ~= triggerInfo.activateModeIndex then
		return
	end

	if leader.mergeMembers == false then
		--First merge into this prompt: it fronts the group from here on. Copy
		--before mutating -- a prompt with no targets or modes of its own reads
		--the game type's shared default table, which must never be written to.
		leader.targets = table.shallow_copy(leader.targets)

		local members = {}
		for _,charid in ipairs(leader.targets) do
			members[charid] = leader.id
		end
		leader.mergeMembers = members
		leader.candidateTargets = true

		local modes = {}
		for i,entry in ipairs(leader.modes) do
			local copy = DeepCopy(entry)
			copy.targets = table.shallow_copy(leader.targets)
			modes[i] = copy
		end
		leader.modes = modes
	end

	local members = leader.mergeMembers
	for _,charid in ipairs(triggerInfo.targets) do
		if members[charid] == nil then
			members[charid] = triggerInfo.id
			leader.targets[#leader.targets+1] = charid
		end
	end

	--A mode's condition is evaluated against each subject, so one member can
	--offer a mode another cannot. Carry the subjects each mode is on offer for:
	--that is what the mode's card shows portraits of, and all its picker offers.
	for _,entry in ipairs(triggerInfo.modes) do
		local existing = nil
		for _,leaderEntry in ipairs(leader.modes) do
			if leaderEntry.modeIndex == entry.modeIndex then
				existing = leaderEntry
				break
			end
		end

		if existing == nil then
			existing = DeepCopy(entry)
			existing.targets = {}
			leader.modes[#leader.modes+1] = existing
		elseif entry.unavailable ~= true and existing.unavailable == true then
			--on offer for at least one subject, so the card is not greyed out.
			existing.unavailable = nil
			existing.conditionReason = nil
		end

		for _,charid in ipairs(triggerInfo.targets) do
			if not table.contains(existing.targets, charid) then
				existing.targets[#existing.targets+1] = charid
			end
		end
	end

	triggerInfo.mergedInto = leader.id
end

--Hand an accepted front card over to the member that owns the picked subject,
--and withdraw the rest of the group. Every prompt in the group has its own
--subject and its own watching coroutine, so the pick decides which one runs;
--the others are dismissed exactly as they would have been had the player
--accepted one of several separate cards. See ActiveTrigger.mergeKey.
local function RouteMergedTriggerAccept(availableTriggers, triggerInfo)
	if triggerInfo.mergeMembers == false or (not triggerInfo.triggered) then
		return
	end

	local targetid = triggerInfo:GetTargetId()
	local memberid = targetid ~= nil and triggerInfo.mergeMembers[targetid] or nil
	local member = nil
	if memberid ~= nil and memberid ~= triggerInfo.id then
		member = availableTriggers[memberid]
	end

	local modeIndex = triggerInfo:ModeIndexForTriggered(triggerInfo.triggered)

	for _,id in pairs(triggerInfo.mergeMembers) do
		local other = availableTriggers[id]
		if other ~= nil and other ~= member and other.id ~= triggerInfo.id and (not other.triggered) then
			other.dismissed = true
		end
	end

	if member == nil then
		--the front card is itself the prompt for the picked subject; it runs.
		return
	end

	member.triggered = TriggeredValueForModeIndex(member, modeIndex)
	triggerInfo.triggered = false
	triggerInfo.dismissed = true
end

--Dismissing any prompt of a merged group declines the whole group: its members
--share the one triggered action. Dismissing only the front prompt promoted the
--next member to a fresh card, and the Monster AI kept waiting on it (W5VTYKV7).
local function RouteMergedTriggerDismiss(availableTriggers, triggerInfo)
	if (not triggerInfo.dismissed) or triggerInfo.triggered then
		return
	end

	local front = triggerInfo
	if triggerInfo.mergedInto ~= false then
		front = availableTriggers[triggerInfo.mergedInto] or triggerInfo
	end
	if front.mergeMembers == false then
		return
	end

	for _,id in pairs(front.mergeMembers) do
		local other = availableTriggers[id]
		if other ~= nil and other.id ~= triggerInfo.id and (not other.triggered) then
			other.dismissed = true
		end
	end
end

--- @param triggerInfo ActiveTrigger
function creature:DispatchAvailableTrigger(triggerInfo)
    print("RECALCULATE:: DISPATCH TRIGGER:", triggerInfo)
    --Before the clearOnDismiss early-out, whose clear would promote a member.
    RouteMergedTriggerDismiss(self:get_or_add("availableTriggers", {}), triggerInfo)
    if triggerInfo.clearOnDismiss and (triggerInfo.dismissed or (self:get_or_add("_tmp_clearedTriggers", {})[triggerInfo.id] == true)) then
        self:ClearAvailableTrigger(triggerInfo)
        return
    end


	local availableTriggers = self:get_or_add("availableTriggers", {})

	if triggerInfo ~= nil then
		RouteMergedTriggerAccept(availableTriggers, triggerInfo)
		MergeTriggerIntoGroup(availableTriggers, triggerInfo)
	end

    --pendingTrigger becomes nil below when it is folded into an existing duplicate.
    ---@type ActiveTrigger|nil
    local pendingTrigger = triggerInfo

    --A dispatch of a trigger that is already on the list is the user interacting
    --with it (activating, dismissing, picking an enhancement, retargeting). That
    --is our cue to give every other pending trigger in the game a fresh window,
    --so a batch being resolved one at a time doesn't age out from under them.
    local isInteraction = pendingTrigger ~= nil and availableTriggers[pendingTrigger.id] ~= nil

	local deletes = {}
	for key,value in pairs(availableTriggers) do
		if TriggerExpired(value) then
			deletes[#deletes+1] = key
		elseif pendingTrigger ~= nil and availableTriggers[pendingTrigger.id] == nil and pendingTrigger.powerRollModifier == false and value.powerRollModifier == false and (not pendingTrigger.noDeduplicate) and (not value.noDeduplicate) then
            --de-duplicate spammy triggers that all do the same thing, e.g. if Tactician Mastermind's Overwatch trigger against the same moving creature.
			if (not value.dismissed) and (not value.triggered) and (value.text == pendingTrigger.text) and (value.rules == pendingTrigger.rules) and dmhub.DeepEqual(value.modes, pendingTrigger.modes) and dmhub.DeepEqual(value.targets, pendingTrigger.targets) then
				--just refresh this trigger instead of creating a new one.
				value.timestamp = ServerTimestamp()
				value.expiryTimestamp = ServerTimestamp()
				pendingTrigger = nil
			end
		end
	end

	for _,key in ipairs(deletes) do
		availableTriggers[key] = nil
	end

    if pendingTrigger ~= nil then
	    pendingTrigger = DeepCopy(pendingTrigger)
	    pendingTrigger.timestamp = ServerTimestamp()
	    pendingTrigger.expiryTimestamp = ServerTimestamp()
	    availableTriggers[pendingTrigger.id] = pendingTrigger
    end

    if isInteraction then
        ScheduleTriggerTimerRefresh()

        --An acceptance is normally consumed by the sustain coroutine that
        --created the prompt (TriggeredAbility.lua); if that coroutine died
        --with a previous session or reload, the acceptance would be recorded
        --and never consumed. Give TriggeredAbility a chance to adopt and
        --execute it from the context persisted on the record. Deferred out of
        --the caller's ModifyProperties block, with enough delay for a live
        --watcher -- here or on another of this user's clients -- to consume
        --the acceptance first (which removes the record and turns the
        --adoption into a no-op).
        --isInteraction needs a non-nil pendingTrigger already listed, and the de-dup loop
        --only clears pendingTrigger when it is not listed.
        ---@cast pendingTrigger -nil
        local stored = availableTriggers[pendingTrigger.id]
        if stored ~= nil and stored.triggered ~= false and (not stored.dismissed) and stored.powerRollModifier == false then
            local token = dmhub.LookupToken(self)
            if token ~= nil then
                local charid = token.charid
                local triggerid = stored.id
                --Invocation prompt cards (see ActiveTrigger.invocation above)
                --never have a watcher coroutine: the acceptance is always
                --consumed here, on the accepting client.
                local isInvocation = stored.invocation ~= false
                dmhub.Schedule(0.25, function()
                    if mod.unloaded then
                        return
                    end
                    if isInvocation then
                        AbilityInvocation.ActivateInvocationPrompt(dmhub.GetCharacterById(charid), triggerid)
                    else
                        TriggeredAbility.ActivateOrphanedTrigger(dmhub.GetCharacterById(charid), triggerid)
                    end
                end)
            end
        end
    end
end

function creature:ClearAvailableTrigger(triggerInfo)
    print("RECALCULATE:: CLEAR TRIGGER:", triggerInfo)
    local clearedTriggers = self:get_or_add("_tmp_clearedTriggers", {})
    clearedTriggers[triggerInfo.id] = true

	local availableTriggers = self:get_or_add("availableTriggers", {})

    --Clearing a trigger the user acted on -- activated or dismissed -- is an
    --interaction, so the remaining prompts get a fresh window. A trigger that
    --simply aged out is not: that path must never revive its siblings. Note
    --that dismissing a clearOnDismiss trigger reaches us straight from
    --DispatchAvailableTrigger's early-out, so this is the only hook that sees it.
    local cleared = availableTriggers[triggerInfo.id]
    local isInteraction = cleared ~= nil and (cleared.triggered ~= false or cleared.dismissed)

	--A declined or expired AI-correlated prompt has no cast completion callback,
	--so clearing the card also completes its pending reaction marker. Accepted
	--prompts keep the marker until their cast reports OnFinish.
	if cleared ~= nil and cleared.aiActivityId ~= false and (cleared.triggered == false or cleared.dismissed) then
		self:CompletePendingAIActivityReaction(cleared.aiActivityId, cleared.id)
	end

	PromoteMergedTriggerGroup(availableTriggers, cleared)

	local deletes = {}
	for key,value in pairs(availableTriggers) do
		if TriggerExpired(value) or key == triggerInfo.id then
			deletes[#deletes+1] = key
		end
	end

	for _,key in ipairs(deletes) do
		availableTriggers[key] = nil
	end

    if isInteraction then
        ScheduleTriggerTimerRefresh()
    end
end

function creature:GetTurnId()
	local turnid = nil
	if GameHud.instance and GameHud.instance.tokenInfo ~= nil and GameHud.instance.tokenInfo.initiativeQueue ~= nil then
		turnid = GameHud.instance.tokenInfo.initiativeQueue:GetTurnId()
	end
	return turnid
end

--called by dmhub to see if entering this aura will halt movement.
--level is the containment depth being entered: 2 = inside the aura, 1 = only
--on the adjacent extension of an includeAdjacent aura. The per-turn
--aurasEntered record stores the deepest level already triggered, so moving
--from adjacent into the aura proper still triggers, while re-entering at the
--same (or a shallower) depth in one turn does not. Records written before
--levels existed hold true, which reads as level 2.
function creature:LegacyAuraEntryAvailable(info, level)
	level = level or 2
	local turnid = self:GetTurnId()
	if turnid ~= nil and turnid == self:try_get("aurasEnteredTurnId") then
		local entered = self.aurasEntered[info.auraInstance.guid]
		if entered == true then
			entered = 2
		end
		if entered ~= nil and entered >= level then
			return false
		end
	end

	return true
end

--- The names of the abilities this creature has used in the current combat
--- round, as {[ability name] = true}. Keyed by name because separate abilities
--- can share a guid (Melee and Ranged Free Strike). Recorded by
--- ActivatedAbility:FireUseAbility and read by rules like the Talent's Flashback
--- ("an ability they've previously used this round"). Empty outside combat.
--- @return table<string, boolean>
function creature:AbilitiesUsedThisRound()
    local q = dmhub.initiativeQueue
    local roundId = q and q:GetRoundId()
    if roundId == nil or self:try_get("abilitiesUsedRoundId") ~= roundId then
        return {}
    end
    return self:try_get("abilitiesUsedThisRound", {})
end

--- Records that this creature used an ability this round. Call inside
--- ModifyProperties. Does nothing outside combat.
--- @param ability ActivatedAbility
function creature:RecordAbilityUsedThisRound(ability)
    local q = dmhub.initiativeQueue
    local roundId = q and q:GetRoundId()
    if roundId == nil then
        return
    end
    if self:try_get("abilitiesUsedRoundId") ~= roundId then
        self.abilitiesUsedRoundId = roundId
        self.abilitiesUsedThisRound = {}
    end
    self.abilitiesUsedThisRound[ability.name] = true
end

--These opt-in triggers keep movement entry independent from turn start.
--Outside combat there is no round limit, so each actual entry remains eligible.
function creature:AuraRoundEntryAvailable(info)
    local q = dmhub.initiativeQueue
    local roundId = q and q:GetRoundId()
    if roundId == nil or self:try_get("auraEntriesRoundId") ~= roundId then
        return true
    end
    return not self:try_get("auraEntriesThisRound", {})[info.auraInstance.guid]
end

local function AuraHasIndependentTriggers(aura)
    local independent = false
    local legacy = aura:try_get("powerRollEnabled", false) or trim(aura:try_get("entryEffectRule", "") or "") ~= ""
    for _, trigger in ipairs(aura.triggers) do
        independent = independent or trigger.trigger == "onfirstenterround" or trigger.trigger == "targetstartturnaura"
        legacy = legacy or trigger.trigger == "onenter"
    end
    return independent, legacy
end

function creature:EnterAuraHaltsMovement(info, level)
    --a one-shot aura whose held creature broke free is gone (see AuraInstance:HoldReleased).
    if info.auraInstance:HoldReleased() then
        return false
    end
    local independent, legacy = AuraHasIndependentTriggers(info.auraInstance.aura)
    if independent and (level or 2) >= 2 then
        for _, trigger in ipairs(info.auraInstance.aura.triggers) do
            if trigger.trigger == "onfirstenterround" and self:AuraRoundEntryAvailable(info) then
                return true
            end
        end
    end
    return (not independent or legacy) and self:LegacyAuraEntryAvailable(info, level)
end

--called by dmhub when a creature enters an aura (adjacentOnly = it is only on
--the adjacent extension of an includeAdjacent aura, not inside it), and from
--BeginTurn for every aura the creature starts its turn touching (fromBeginTurn).
--enteredViaShift is true only when the engine reports that this entry happened
--during a Shift.
--Adjacent-only contact triggers only at the start of a turn -- moving past an
--extended aura neither prompts nor halts -- and rolls the simple power roll
--with a bane. Stored onenter triggers never fire for adjacent-only contact.
--returns true if the aura triggered something, false otherwise.
function creature:EnterAura(info, adjacentOnly, fromBeginTurn, enteredViaShift)

    if info.auraInstance.aura:CreaturePassesFilter(self, info.auraInstance) == false then
        return
    end

    --a one-shot aura whose held creature broke free disappears instead of triggering.
    if info.auraInstance:HoldReleased() then
        info.auraInstance:RemoveFromCaster()
        return false
    end

	local level = 2
	if adjacentOnly then
		level = 1
		if not fromBeginTurn then
			return false
		end
	end

	local result = false
    local independent, legacy = AuraHasIndependentTriggers(info.auraInstance.aura)
    if independent and not adjacentOnly then
        local event = fromBeginTurn and "targetstartturnaura" or "onfirstenterround"
        local eligible = fromBeginTurn or self:AuraRoundEntryAvailable(info)
        if eligible then
            local matching = {}
            for _, trigger in ipairs(info.auraInstance.aura.triggers) do
                if trigger.trigger == event then matching[#matching + 1] = trigger end
            end
            local targetToken = dmhub.LookupToken(self)
            if #matching > 0 and targetToken ~= nil and targetToken.valid then
                local q = dmhub.initiativeQueue
                local roundId = q and q:GetRoundId()
                if not fromBeginTurn and roundId ~= nil then
                    --Reserve before casting: a triggered move can enter another aura.
                    targetToken:ModifyProperties{
                        description = "Enter Aura",
                        execute = function()
                            if self:try_get("auraEntriesRoundId") ~= roundId then
                                self.auraEntriesRoundId = roundId
                                self.auraEntriesThisRound = {}
                            end
                            self.auraEntriesThisRound[info.auraInstance.guid] = true
                        end,
                    }
                end
                local auraCasterToken = info.token
                if auraCasterToken == nil or not auraCasterToken.valid or not auraCasterToken.uploadable then
                    auraCasterToken = targetToken
                end
                for _, trigger in ipairs(matching) do
                    result = true
                    info.auraInstance:FireTriggeredAbility(trigger.ability, self, auraCasterToken)
                    if trigger.destroyaura then info:Destroy() end
                end
            end
        end
    end
	if (independent and not legacy) or self:LegacyAuraEntryAvailable(info, level) == false then
		return result
	end
	local auraGuid = info.auraInstance.guid
	local ignoredShiftEntry = enteredViaShift == true
		and info.auraInstance.aura:try_get("powerRollEnabled", false) == true
		and info.auraInstance.aura:try_get("powerRollShiftEntryMode", "normal") == "ignore"
	--An enter-only roll skipped at the start of a turn must not use up this
	--turn's entry, or walking in later in the turn would not roll.
	local skippedBeginTurnRoll = fromBeginTurn == true
		and info.auraInstance.aura:try_get("powerRollEnabled", false) == true
		and info.auraInstance.aura:try_get("powerRollEnterOnly", false) == true

	if not adjacentOnly then
		for i,triggerInfo in ipairs(info.auraInstance.aura.triggers) do
			--"Forced Movement Only" triggers are NOT resolved here. This runs identically for a
			--shove and a walk-in, it runs during path PLANNING rather than during the move, and
			--it is gated to once per aura per turn -- all three are wrong for "force moved into
			--the area". Aura.FireForcedMovementTriggersForPath owns them instead.
			if triggerInfo.trigger == "onenter" and triggerInfo.movementFilter ~= "forced" then
				local auraCasterToken = info.token
				if auraCasterToken == nil or auraCasterToken.valid == false or (not auraCasterToken.uploadable) then
					auraCasterToken = dmhub.LookupToken(self)
				end
				result = true
				print("AURA:: FIRE")
				--one-shot auras remember the creature this trigger left with their condition.
				local onComplete = nil
				if info.auraInstance:ReleaseCondition() ~= nil then
					local auraInstance = info.auraInstance
					onComplete = function()
						auraInstance:RecordHold(self)
					end
				end
				info.auraInstance:FireTriggeredAbility(triggerInfo.ability, self, auraCasterToken, nil, onComplete)
				if triggerInfo.destroyaura then
					print("AURA:: DESTROY", info)
					info:Destroy()
				end
			end
		end
	end

	--The simple power roll option (powerRollEnabled and friends on the Aura)
	--synthesizes an onenter trigger rather than storing one in aura.triggers,
	--so the roll always reflects the aura's current fields. Adjacent-only
	--contact rolls with a bane.
	local simplePowerRollTrigger = info.auraInstance.aura:GetSimplePowerRollTrigger{
		adjacentOnly = adjacentOnly == true,
		enteredViaShift = enteredViaShift == true,
		fromBeginTurn = fromBeginTurn == true,
	}
	if simplePowerRollTrigger ~= nil then
		local auraCasterToken = info.token
		if auraCasterToken == nil or auraCasterToken.valid == false or (not auraCasterToken.uploadable) then
			auraCasterToken = dmhub.LookupToken(self)
		end
		result = true
		info.auraInstance:FireTriggeredAbility(simplePowerRollTrigger.ability, self, auraCasterToken)
	end

	--The flat entry effect (entryEffectRule, e.g. Burning Oil's "3 fire damage;
	--burning (save ends)") is synthesized the same way; it never fires for
	--adjacent-only contact.
	local simpleEntryEffectTrigger = info.auraInstance.aura:GetSimpleEntryEffectTrigger{
		adjacentOnly = adjacentOnly == true,
	}
	if simpleEntryEffectTrigger ~= nil then
		local auraCasterToken = info.token
		if auraCasterToken == nil or auraCasterToken.valid == false or (not auraCasterToken.uploadable) then
			auraCasterToken = dmhub.LookupToken(self)
		end
		result = true
		info.auraInstance:FireTriggeredAbility(simpleEntryEffectTrigger.ability, self, auraCasterToken)
	end

	--A shifted entry whose simple roll mode is "ignore" must leave a later
	--ordinary re-entry available when the aura has no stored onenter trigger. If
	--a combined aura does have a stored onenter trigger, that trigger still fires
	--and consumes the shared aura-level record; the record cannot independently
	--track its stored trigger and synthesized roll. Preserve the old bookkeeping
	--for every other kind of entry, including inert auras.
	local turnid = self:GetTurnId()
	local consumeEntry = result or not (ignoredShiftEntry or skippedBeginTurnRoll)
	if consumeEntry and turnid ~= nil and info.token ~= nil and info.token.valid then
		info.token:ModifyProperties{
			description = "Enter Aura",
			execute = function()
				if self:try_get("aurasEnteredTurnId") ~= turnid then
					self.aurasEnteredTurnId = turnid
					self.aurasEntered = {}
				end

				local entered = self.aurasEntered[auraGuid]
				if entered == true then
					entered = 2
				end
				if entered == nil or entered < level then
					self.aurasEntered[auraGuid] = level
				end
			end,
		}
	end

	return result
end

--Remove ongoing effects that expire on a rest of the given type. Called when
--a respite begins, and also from Rest() for instant-respite flows.
function creature:RemoveOngoingEffectsOnRest(restType)
	if self:has_key("ongoingEffects") then
		--EndingEffects tells play observers (History) what this took off, with the cause "rest".
		self:EndingEffects("rest", function()
			local newOngoingEffects = {}
			for _,effectInstance in ipairs(self.ongoingEffects) do
				local remove = effectInstance.removeOnShortRest or (effectInstance.removeOnLongRest and restType == 'long')
				if not remove then
					newOngoingEffects[#newOngoingEffects+1] = effectInstance
				end
			end

			self.ongoingEffects = newOngoingEffects
		end)
	end
end

--Apply a rest to this creature. Pass keepOngoingEffects = true when the caller
--already cleared "until rest" effects itself -- the respite game mode clears them
--when the respite begins, so ending that respite must not clear them a second time
--and wipe anything gained during it (e.g. a respite activity's bonus).
--Pass keepLevel = true to bank the XP without raising the Level: Encounter of
--the Week levels a Hero at its Training Grounds instead (EotwRoster.LevelUpHero).
function creature:Rest(restType, keepOngoingEffects, keepLevel)
	local restid = dmhub.GenerateGuid()

	--Play observers (History) note what the creature has before a long rest, and what
	--changed once it is over ("rested", at the end of this function).
	if restType == 'long' then
		GameSystem.NotifyPlayObservers("resting", self)
	end

	if restType == 'long' then
		if self.damage_taken > 0 then
			self:Heal(self.damage_taken, "Respite")
		end

		local victories = self:try_get("victories", 0)
		if victories > 0 then
			local curXp = self:try_get("xp", 0)
			local level = self:CharacterLevel()
			local xpPerLevel = toint(dmhub.GetSettingValue("xpperlevel") or 16)
			if xpPerLevel == 0 then xpPerLevel = 16 end

			--A directly-set level can leave xp below what that level implies.
			local xpFloorForLevel = (level - 1) * xpPerLevel
			if curXp < xpFloorForLevel then
				curXp = xpFloorForLevel
			end

			local newXp = curXp + victories
			local xpNextLevel = level * xpPerLevel
			local newLevel = level
			local levelingUp = newXp >= xpNextLevel and not keepLevel
			if levelingUp then
				--Stop at the top Level a Hero can reach (10 in Draw Steel); XP keeps counting.
				--Only classes[1].level is written below, so monsters (Level = cr) are untouched.
				newLevel = math.min(math.floor(newXp / xpPerLevel) + 1, GameSystem.numLevels)
				if newLevel > level then
					local classes = self:try_get("classes", {})
					if classes and #classes > 0 then
						classes[1].level = newLevel
					end
				end
			end
			self.xp = newXp
			self.victories = 0
		end

		self.longRestId = restid
	end

	self.shortRestId = restid

	if not keepOngoingEffects then
		self:RemoveOngoingEffectsOnRest(restType)
	end

	if restType == 'long' then
		GameSystem.NotifyPlayObservers("rested", self)
	end
end

function creature:HasConcentration()
	return self:try_get("concentrationList") ~= nil and #self.concentrationList > 0
end

function creature:MostRecentConcentrationId()
	local concentration = self:MostRecentConcentration()
	if concentration == nil then
		return nil
	end

	return concentration.id
end

function creature:MostRecentConcentration()
	if not self:HasConcentration() then
		return nil
	end

	return self.concentrationList[#self.concentrationList]
end

function creature:CancelConcentration(item)
	if self:try_get("concentrationList") == nil  or #self.concentrationList == 0 then
		return
	end

	for i=#self.concentrationList,1,-1 do
		local concentration = self.concentrationList[i]
		if item == nil or concentration == item then
			table.remove(self.concentrationList, i)

			if concentration:has_key("auraid") then
				self:RemoveAura(concentration.auraid)
			end


			for _,objref in ipairs(concentration:try_get("objects", {})) do
				local obj = game.LookupObject(objref.floorid, objref.objid)
				if obj ~= nil then
					obj:Destroy()
				end
			end

			if concentration:has_key("summonid") then
				game.UnsummonTokens(concentration.summonid)
			end
		end
	end
end

function creature:GetConcentrationById(id)
	for _,concentration in ipairs(self:try_get("concentrationList", {})) do
		if concentration.id == id then
			return concentration
		end
	end

	return nil
end

function creature:BeginConcentration(name)
	if GameSystem.AllowMultipleConcentration == false then
		self:CancelConcentration()
	end

	local concentrationList = self:get_or_add("concentrationList", {})

	local concentration = Concentration.new{
		id = dmhub.GenerateGuid(),
		name = name,
		time = TimePoint.Create()
	}

	concentrationList[#concentrationList+1] = concentration

	return concentration
end

function creature:CheckToMaintainConcentration(saveInfo)
	dmhub.Coroutine(creature.CheckToMaintainConcentrationCo, self, saveInfo)
end

function creature:CheckToMaintainConcentrationCo(saveInfo)

	if saveInfo.autosuccess then
		return
	end

	local dc = saveInfo.dc
	if type(dc) ~= "number" then
		return
	end

	local token = dmhub.LookupToken(self)
	if token == nil then
		return
	end

	if saveInfo.autofailure then
		if token.valid then
			token:ModifyProperties{
				description = "Lose Concentration",
				execute = function()
					token.properties:CancelConcentration()
				end,
			}
		end
		return
	end

	local tokid = token.charid

	local tokenInfo = {}
	tokenInfo[tokid] = {}

	local rollArgs = {
		type = "save",
		id = "con",
		dc = dc,

		text = "Concentration",
		explanation = string.format("DC %d %s check to maintain concentration", dc, string.upper(saveInfo.id or "con")),
		silent = true,
		options = {
			condition = "concentration"
		},
	}

	for k,v in pairs(saveInfo) do
		rollArgs[k] = v
	end

	local actionid = dmhub.SendActionRequest(RollRequest.new{
		checks = {
			RollCheck.new(rollArgs),
		},
		tokens = tokenInfo,
		silent = true, --this makes it so the dialog isn't shown to the requester, since it's an automated action.
	})
	ActivatedAbility.TrackCastActionRequest(actionid)
	
	local result = AwaitRequestedActionCoroutine(actionid)
	if result.result and result.action ~= nil then
		local info = result.action.info.tokens[tokid]
		if info ~= nil and info.result ~= nil and info.result < dc then
			--concentration lost.

			if token.valid then
				token:ModifyProperties{
					description = "Lose Concentration",
					execute = function()
						token.properties:CancelConcentration()
					end,
				}
			end
		end
	end
end

local g_defaultAuraDisplaySettings = {
    hide = false,
    opacity = 1,
}

--- @param name string
--- @return {hide: boolean, opacity: number, bgcolor: nil|string} bgcolor is an optional colour override set from the character panel.
function creature:GetAuraDisplaySetting(name)
    local settings = rawget(self, "auraDisplaySettings")
    if settings == nil then
        return g_defaultAuraDisplaySettings
    end

    return settings[name] or g_defaultAuraDisplaySettings
end

--- @param name string
--- @param info nil|{hide: boolean, opacity: number, bgcolor: nil|string}
function creature:SetAuraDisplaySetting(name, info)
    local settings = self:get_or_add("auraDisplaySettings", {})
    settings[name] = info
end

--this is called by DMHub to get the auras currently controlled by an object. 
--returns a list of AuraInstance objects.
function creature:GetAuras()
	local generatedAuras = {}

	self._tmp_calculatingActiveModifiers = {}
	local modifiers = self:GetActiveModifiersExcludingAuras(self._tmp_calculatingActiveModifiers)
	self._tmp_calculatingActiveModifiers = nil

	for i,mod in ipairs(modifiers) do
		mod.mod:FillAuras(mod, self, generatedAuras)
	end

	local result

	if not self:has_key("auras") then
		result = generatedAuras
	else

		if #generatedAuras == 0 then
			result = self.auras
		else
			for _,aura in ipairs(self.auras) do
				generatedAuras[#generatedAuras+1] = aura
			end
			result = generatedAuras
		end
	end

	if #result > 0 then
		local filteredResult = {}
		for _,item in ipairs(result) do
			if rawget(item, "object") == nil or game.LookupObject(item.object.floorid, item.object.objid).valid then
				filteredResult[#filteredResult+1] = item
			end
		end

		result = filteredResult
	end

	--Append transient sub-aura views for token-attached auras so the engine registers them.
	--Object-backed auras get their children registered by the engine's object component path
	--instead. When #result == 0 the filter block above didn't run and result may alias the
	--live self.auras table, but then there are no parents to append children for.
	local numParents = #result
	for i = 1, numParents do
		if rawget(result[i], "tokenAttached") then
			for _,child in ipairs(result[i]:GetChildInstances()) do
				result[#result+1] = child
			end
		end
	end

    for _,auraInstance in ipairs(result) do
        local settings = self:GetAuraDisplaySetting(auraInstance.name)
        if settings ~= nil then
            auraInstance._tmp_displaySettings = settings
        end
    end

	return result
end

function creature:HasInspiration()
	return self:has_key("inspiration")
end

function creature:SetInspiration(val)
	self.inspiration = cond(val, true, nil)
end

function creature:GetConditionImmunities()
    local result = rawget(self, "innateConditionImmunities")
    if result ~= nil then
        result = table.shallow_copy(result)
    else
        result = {}
    end
	local modifiers = self:GetActiveModifiers()
	for i,mod in ipairs(modifiers) do
		mod.mod:FillConditionImmunities(mod, self, result)
	end
	return result
end

--- Returns a custom in-character immunity message for a condition, if any active
--- modifier that grants immunity to that condition also specifies an
--- immunityMessage. Used to override the default immunity speech (e.g. an
--- Olothec transformation effect grants Hidden-immunity but wants to say
--- "I can't hide from that Olothec right now" instead of "I can't be Hidden!").
--- Returns the first non-empty message found, or nil when none applies.
--- @param condid string
--- @return string|nil
function creature:GetConditionImmunityMessage(condid)
	local modifiers = self:GetActiveModifiers()
	for i,mod in ipairs(modifiers) do
		local m = mod.mod
		if m.behavior == "conditionimmunity" then
			local message = m:try_get("immunityMessage")
			if message ~= nil and message ~= "" then
				for j,c in ipairs(m:try_get("conditions", {})) do
					if c == condid then
						return message
					end
				end
			end
		end
	end
	return nil
end




-----------------
--ARMOR CLASS
-----------------
function creature:DexModifierForArmorClass()
	local dexModifier = 0
	if GameSystem.ArmorClassModifierAttrId ~= false then
		self:GetAttribute(GameSystem.ArmorClassModifierAttrId):Modifier()
	end

	if self:Equipment().armor then
		local gearTable = GetTableCached('tbl_Gear')
		local armor = gearTable[self:Equipment().armor] --[[@as armor]] --the armor slot holds Armor rows
		if armor:has_key('dexterityLimit') and armor.dexterityLimit < dexModifier then
			dexModifier = armor.dexterityLimit
			if armor.dexterityLimit == 0 then
				return nil
			end
		end
	end

	return dexModifier
end

function creature:ArmorClassDetails()
	local baseArmorClass = self:try_get("armorClass", GameSystem.BaseArmorClass)
	local gearTable = GetTableCached('tbl_Gear')
	local dexModifier = 0
	
	if GameSystem.ArmorClassModifierAttrId then
		dexModifier = self:GetAttribute(GameSystem.ArmorClassModifierAttrId):Modifier()
	end

	local result = {}
	

	if self:Equipment().armor then
		local armor = gearTable[self:Equipment().armor] --[[@as armor|nil]] --the armor slot holds Armor rows
		if armor ~= nil then
			baseArmorClass = armor.armorClass
			result[#result+1] = { key = armor.name, value = '' .. baseArmorClass }

			if armor:has_key('dexterityLimit') and armor.dexterityLimit < dexModifier then
				dexModifier = armor.dexterityLimit --[[@as number]] --present: has_key checked above
			end
		end
	else
		result[#result+1] = { key = cond(self:IsMonster(), 'Natural Armor', 'No Armor'), value = '' .. baseArmorClass, edit = cond(self:IsMonster() and (not self:has_key("armorClassOverride")), "SetBaseArmorClass") }
	end

	if self:has_key("armorClass") == false then
		result[#result+1] = { key = 'Dexterity', value = ModifierStr(dexModifier) }
	end

	baseArmorClass = self:DefaultBaseArmorClass()
	local mods = self:GetActiveModifiers()

	for i,mod in ipairs(mods) do
		local altArmorClass = mod.mod:AlterBaseArmorClass(mod, self, baseArmorClass)
		if altArmorClass ~= baseArmorClass then
			baseArmorClass = altArmorClass
			result[#result+1] = { key = mod.mod.name, value = '' .. baseArmorClass }
		end
	end

	local shield = self:GetShield()
	if shield then
		result[#result+1] = { key = shield.name, value = ModifierStr(shield:ArmorClassModifier()) }
	end

	result[#result+1] = { key = 'Manual Override', value = self:ArmorClassOverride(), edit = 'SetArmorClassOverride', showNotes = self:ArmorClassOverride() ~= nil }

	local modifierDescriptions = self:DescribeModifications('armorClass', self:BaseArmorClass())
	for i,mod in ipairs(modifierDescriptions) do
		result[#result+1] = mod
	end


	result[#result+1] = { key = 'Total Armor Class', value = string.format("%d", self:ArmorClass()) }

	return result
end

function creature:DefaultBaseArmorClass()

	local baseArmorClass = self:try_get("armorClass", GameSystem.BaseArmorClass)
	local gearTable = GetTableCached('tbl_Gear')
	local dexModifier = 0

	--if we have armorClass set then dex modifier is already baked in.
	if self:has_key("armorClass") then
		dexModifier = 0
	elseif GameSystem.ArmorClassModifierAttrId ~= false then
		dexModifier = self:GetAttribute(GameSystem.ArmorClassModifierAttrId):Modifier()
	end


	if self:Equipment().armor then
		local armor = gearTable[self:Equipment().armor] --[[@as armor|nil]] --the armor slot holds Armor rows
		if armor ~= nil and armor.isArmor then
			baseArmorClass = armor.armorClass
			if armor:has_key('dexterityLimit') and (armor.dexterityLimit < dexModifier or armor.dexterityLimit == 0) then
				dexModifier = armor.dexterityLimit
			end
		end
	end

	return baseArmorClass + dexModifier
end

--- Sets the creature's base armor class override.
--- @param val number
function creature:SetBaseArmorClass(val)
	local n = tonumber(val)
	self.armorClass = n
end

--protection against recursion in calculating base armor class.
local g_calculatingBaseArmorClass = false

--- The creature's base armor class before modifiers.
--- @return number
function creature:BaseArmorClass()

	local baseArmorClass = self:DefaultBaseArmorClass()

	if g_calculatingBaseArmorClass == false then

		g_calculatingBaseArmorClass = true

		local mods = self:GetActiveModifiers()

		for i,mod in ipairs(mods) do
			baseArmorClass = mod.mod:AlterBaseArmorClass(mod, self, baseArmorClass)
		end

		g_calculatingBaseArmorClass = false
	end

	local shield = self:GetShield()
	if shield then
		baseArmorClass = baseArmorClass + shield:ArmorClassModifier()
	end

	return baseArmorClass
end


--- The creature's effective armor class after all modifiers.
--- @return number
function creature:ArmorClass()
	local result
	local override = self:ArmorClassOverride()
	if override ~= nil then
		result = override
	else
		result = self:BaseArmorClass()
	end

	result = self:CalculateAttribute('armorClass', result)
	return toint(result)
end

--- Returns the manual armor class override, or nil if none is set.
--- @return nil|number
function creature:ArmorClassOverride()
	if self:has_key('armorClassOverride') then
		return self.armorClassOverride
	end

	return nil
end

function creature:SetArmorClassOverride(amount)
	if amount ~= nil then
		amount = tonumber(amount)
	end
	self.armorClassOverride = amount

	self.armorClass = nil --this is to clear out old monster armor class overrides.
end

function creature:ArmorClassNotes()
	if self:has_key('armorClassNotes') then
		return self.armorClassNotes
	end

	return ''
end

function creature:SetArmorClassNotes(notes)
	self.armorClassNotes = notes
end

function creature:InitiativeOverride()
	if self:has_key('initiativeOverride') then
		return self.initiativeOverride
	end

	return nil
end

function creature:SetInitiativeOverride(amount)
	if amount ~= nil then
		amount = tonumber(amount)
	end
	self.initiativeOverride = amount
end


function creature:InitiativeNotes()
	if self:has_key('initiativeNotes') then
		return self.initiativeNotes
	end

	return ''
end

function creature:SetInitiativeNotes(notes)
	self.initiativeNotes = notes
end

----------------------------------------------
-- Per-token dice preference.
--
-- A token can carry its own dice loadout rather than simply rolling with whatever
-- the rolling player has equipped in their own inventory (the diceequipped /
-- diceequipped2 / diceequippedd6 account settings). Edited from the character
-- sheet's Appearance > Effects tab; consumed by the embedded roll dialog, which
-- hands the resolved loadout to the engine via dice.SetRollLoadout.
--
-- Stored on the creature as 'diceLoadout'. The property is ABSENT for a token that
-- has not been customized -- which is the default, and means "use the roller's own
-- dice" -- so an uncustomized token costs nothing. When present it is a table with
-- the same three-part shape as the account loadout, and the same rules for reading
-- it (see GameConfig.ResolveDiceModelForDie engine-side):
--   model    -- required. The token's dice: the first power d10, and every die
--               another field does not override.
--   model2   -- optional. A DIFFERENT second d10, so a Draw Steel 2d10 power roll
--               shows a mixed pair. Absent = both power dice are 'model'.
--   modelD6  -- optional. A different set for d3- and d6-shaped dice.
--               Absent = they use 'model' too.
--
-- Entitlement: resolution happens on the ROLLING player's client, and a set that
-- player does not own is dropped -- an unowned 'model' falls the whole token back
-- to that player's own dice, an unowned model2/modelD6 falls that die back to
-- 'model'. So a DM can never push dice onto a player who has not bought them.
----------------------------------------------

--The three slots of a dice loadout, in display order. Keys into a diceLoadout
--table and, deliberately, the same names DiceMaterialInfo uses engine-side.
--'model' is the primary; the other two are optional overrides of it.
creature.diceLoadoutSlots = { "model", "model2", "modelD6" }

--- The dice-set asset ids this client's account may roll with, as a set keyed by
--- asset id. "Default" (the stock dice) is always available.
--- dice.GetAvailableDice walks the account's shop inventory and is the same
--- authority the diceequipped setting's dropdown uses, so this is exactly the
--- ownership test the rest of the app applies.
--- @return table<string, boolean>
function creature.OwnedDiceSets()
	local result = { Default = true }
	--pcall: an engine build without the bridge just leaves everyone on Default.
	local ok, list = pcall(function() return dice.GetAvailableDice() end)
	if ok and type(list) == "table" then
		for _,entry in ipairs(list) do
			if entry ~= nil and entry.value ~= nil and entry.value ~= "" then
				result[entry.value] = true
			end
		end
	end
	return result
end

--- This creature's dice loadout as a plain copy safe to read from UI (mutating it
--- does not change the creature -- go through SetDiceLoadoutSlot inside a
--- token:ModifyProperties block for that). An empty table means the token is not
--- customized and rolls with the rolling player's own dice.
--- @return table<string, string>
function creature:GetDiceLoadout()
	local result = {}
	local loadout = self:try_get("diceLoadout")
	if type(loadout) ~= "table" then
		return result
	end

	for _,key in ipairs(creature.diceLoadoutSlots) do
		local id = loadout[key]
		if type(id) == "string" and id ~= "" then
			result[key] = id
		end
	end

	--model2/modelD6 only mean anything as overrides OF a primary set, so a table
	--that somehow lost its primary is no customization at all.
	if result.model == nil then
		return {}
	end

	return result
end

--- True if this creature carries its own dice rather than using the roller's.
--- @return boolean
function creature:HasCustomDice()
	return self:GetDiceLoadout().model ~= nil
end

--- Sets one slot of this creature's dice loadout. key is one of
--- creature.diceLoadoutSlots; assetid is a cloud dice id, or nil/"" to clear that
--- slot -- clearing "model" drops the whole loadout (the token goes back to using
--- the roller's own dice), clearing "model2"/"modelD6" makes those dice use
--- "model". Must be called inside a token:ModifyProperties block.
--- @param key string
--- @param assetid string|nil
function creature:SetDiceLoadoutSlot(key, assetid)
	if key == "model" and (assetid == nil or assetid == "") then
		self:ClearDiceLoadout()
		return
	end

	local loadout = self:GetDiceLoadout()

	if assetid == nil or assetid == "" then
		loadout[key] = nil
	else
		loadout[key] = assetid
	end

	if loadout.model == nil then
		self:ClearDiceLoadout()
	else
		self.diceLoadout = loadout
	end
end

--- Drops this creature's dice loadout, so its rolls use the rolling player's own
--- equipped dice again. Must be called inside a token:ModifyProperties block.
function creature:ClearDiceLoadout()
	self.diceLoadout = nil
end

--- The loadout to actually roll for this creature, or nil when it carries no dice
--- the local player may use and the roller's own equipped loadout should apply
--- unchanged.
---
--- Ready to hand straight to dice.SetRollLoadout: model2/modelD6 come back as ""
--- when this token does not override them, which the engine reads as "same as
--- model" exactly as it does for the account loadout. Any slot naming a set the
--- LOCAL player does not own is dropped as though it had never been set.
--- @return {model: string, model2: string, modelD6: string}|nil
function creature:ResolveDiceLoadout()
	local loadout = self:GetDiceLoadout()
	if loadout.model == nil then
		return nil
	end

	--Entitlement: the player about to roll must own the set. An unowned primary
	--means this token gives them nothing and they roll their own dice.
	local owned = creature.OwnedDiceSets()
	if not owned[loadout.model] then
		return nil
	end

	local function Override(key)
		local id = loadout[key]
		if id == nil or not owned[id] then
			return ""
		end
		return id
	end

	return {
		model = loadout.model,
		model2 = Override("model2"),
		modelD6 = Override("modelD6"),
	}
end

----------------------------------------------
-- Expected damage roll.
----------------------------------------------
function creature:ExpectDamage(guid, roll)
	local expectedDamage = self:get_or_add("expectedDamage", {})

	expectedDamage[guid] = {
		roll = roll,
		timestamp = ServerTimestamp(),
		dice = {
			set = dmhub.GetSettingValue("diceequipped"),
			color = dmhub.GetSettingValue("playercolor").tostring,
		},
	}
end

function creature:RemoveExpectedDamage(guid)
	local expectedDamage = self:get_or_add("expectedDamage", {})
	expectedDamage[guid] = nil
	
end

function creature.UploadExpectedCreatureDamage(charid, guid, roll)
	local token = dmhub.GetCharacterById(charid)
	if token ~= nil then
		token:ModifyProperties{
			description = "Expect damage",
			execute = function()
				--remove any damage that is more than 2 minutes old
				local expectedDamage = token.properties:get_or_add("expectedDamage", {})
				local removes = {}
				for k,entry in pairs(expectedDamage) do
					if TimestampAgeInSeconds(entry.timestamp) > 120 then
						removes[#removes+1] = k
					end
				end

				for _,k in ipairs(removes) do
					expectedDamage[k] = nil
				end

				if roll ~= nil then
					token.properties:ExpectDamage(guid, roll)
				else
					token.properties:RemoveExpectedDamage(guid)
				end
			end,
		}
	end
end

function creature:GetNameGeneratorTable()
	return nil
end

--called by dmhub when an image is dropped onto this token.
function creature:EventDropImage(path)
	dmhub.Debug("DROP ON TOKEN... " .. path)
	local token = dmhub.LookupToken(self)
	if token == nil then
		return false
	end

	local rollback = {
		portrait = token.portrait,
		portraitOffset = token.portraitOffset,
		portraitZoom = token.portraitZoom,
	}

	local snapshot = token:PrepareUploadAppearance()

	assets:UploadImageAsset{
		path = path,
		imageType = "Avatar",
		error = function(text)
			token = dmhub.LookupToken(self)
			if token ~= nil then
				token.portrait = rollback.portrait
				token.portraitOffset = rollback.portraitOffset
				token.portraitZoom = rollback.portraitZoom
			end

			gui.ModalMessage{
				title = 'Error loading image',
				message = text,
			}
		end,
		upload = function(imageid)
			dmhub.AddAndUploadImageToLibrary("Avatar", imageid)

			token.portrait = imageid
			token.portraitOffset = core.Vector2(0, 0)
			token.portraitZoom = 1
			token:UploadAppearance(snapshot)
			dmhub.Debug("COMPLETED PASTE")
		end,
		addlocal = function(imageid)
			dmhub.AddImageToLibraryLocally("Avatar", imageid)
			token.portrait = imageid
			token.portraitOffset = core.Vector2(0, 0)
			token.portraitZoom = 1
			token:RefreshAppearanceLocally()
			dmhub.Debug("ADD LOCAL")
		end,
	}

end

--called by dmhub when a 'paste' event gets triggered on this creature (e.g. press ctrl+v while having the token selected.)
function creature:EventPaste()
	local token = dmhub.LookupToken(self)
	if token == nil then
		return false
	end

	if not dmhub.HaveImageInClipboard() then
		return false
	end

	local rollback = {
		portrait = token.portrait,
		portraitOffset = token.portraitOffset,
		portraitZoom = token.portraitZoom,
	}

	dmhub.Debug("PASTING CREATURE...")

	local snapshot = token:PrepareUploadAppearance()

	assets:UploadImageAsset{
		path = "CLIPBOARD",
		imageType = "Avatar",
		error = function(text)
			if token ~= nil then
				token.portrait = rollback.portrait
				token.portraitOffset = rollback.portraitOffset
				token.portraitZoom = rollback.portraitZoom
			end

			gui.ModalMessage{
				title = 'Error loading image',
				message = text,
			}
		end,
		upload = function(imageid)
			dmhub.AddAndUploadImageToLibrary("Avatar", imageid)

			token.portrait = imageid
			token.portraitOffset = core.Vector2(0, 0)
			token.portraitZoom = 1
			token:UploadAppearance(snapshot)
			dmhub.Debug("COMPLETED PASTE")
		end,
		addlocal = function(imageid)
			dmhub.AddImageToLibraryLocally("Avatar", imageid)

			token.portrait = imageid
			token.portraitOffset = core.Vector2(0, 0)
			token.portraitZoom = 1
			token:RefreshAppearanceLocally()
		end
	}

	--make multi-select work.
	return false
end

function creature:DescribeAlignment()
	if self:try_get("customAlignment") then
		return self.customAlignment
	end

	local alignmentid = self:try_get("alignment", "unaligned")
	local alignment = rules.alignments[alignmentid]
	if alignment == nil then
		return alignmentid
	end

	return alignment.name
end

--render a 'statblock' for the creature.
function creature:Render(args, options)
	args = args or {}

	local summary = args.summary
	args.summary = nil

	local asset = options.asset
	options.asset = nil

	local token = options.token
	options.token = nil
	
	if asset == nil and token == nil then
		return
	end

	if token == nil then
		token = asset.info
	end

	local alignmentText = self:DescribeAlignment()

	local speedText = string.format("<b>Speed</b> %s %s", MeasurementSystem.NativeToDisplayString(self:WalkingSpeed()), MeasurementSystem.Abbrev())

	for k,v in pairs(self:try_get("movementSpeeds", {})) do
		if k ~= "walk" then
			local speed = self:GetSpeed(k)
			speedText = string.format("%s, %s %s %s.", speedText, tr(k), MeasurementSystem.NativeToDisplayString(speed), MeasurementSystem.Abbrev())
		end
	end

	local charName
	if asset ~= nil then
		charName = asset.name
	else
		charName = token.name
	end

	--calculate a line that is like Large Dragon, Chaotic Evil for monsters and like Level 3 Hill Dwarf Life Cleric/Fighter for characters.
	local summaryLine
	if self:IsMonster() then
		if charName == "" or charName == nil then
			charName = self:try_get("monster_type")
		end
		summaryLine = string.format("%s %s, %s", self:GetBaseCreatureSize() or token.creatureSize, self:RaceOrMonsterType(), alignmentText)
	else
		summaryLine = self:GetCharacterSummaryText()
	end


	--Actions.
	local actionsTitle = nil
	local reactionsTitle = nil
	local legendaryTitle = nil
	local actionsPanel = nil
	local reactionsPanel = nil
	local legendaryPanel = nil
	
	if self:IsMonster() then
		local abilities = self:GetActivatedAbilities{excludeGlobal = true, allLoadouts = true, bindCaster = true}
		local normalActions = {}
		local reactionActions = {}
		local legendaryActions = {}
		for _,ability in ipairs(abilities) do
			if not ability.isSpell then
				local recharge = ability:try_get("recharge")
				local rechargeStr = ""
				if recharge ~= nil then
					rechargeStr = string.format(" (Recharge %d-6)", recharge)
				end
				local text = string.format("<b>%s%s.</b>  %s", ability.name, rechargeStr, ability:GenerateTextDescription(token))
				local panel = gui.Label{
					vmargin = 10,
					text = text,
				}

				if ability.legendary then
					legendaryActions[#legendaryActions+1] = panel
				elseif ability:ActionResource() == "reaction" then
					reactionActions[#reactionActions+1] = panel
				else
					normalActions[#normalActions+1] = panel
				end
			end
		end

		if #normalActions > 0 then
			actionsTitle = gui.Label{
				classes = {"subheading"},
				text = "Actions",
			}

			actionsPanel = gui.Panel{
				flow = "vertical",
				height = "auto",
				width = "100%",
				children = normalActions,
			}
		end

		if #reactionActions > 0 then
			reactionsTitle = gui.Label{
				classes = {"subheading"},
				text = "Reactions",
			}

			reactionsPanel = gui.Panel{
				flow = "vertical",
				height = "auto",
				width = "100%",
				children = reactionActions,
			}
		end

		if #legendaryActions > 0 then
			legendaryTitle = gui.Label{
				classes = {"subheading"},
				text = "Legendary Actions",
			}

			legendaryPanel = gui.Panel{
				flow = "vertical",
				height = "auto",
				width = "100%",
				children = legendaryActions,
			}
		end

	end
		
	local options = {
		width = 500,
		height = "auto",
		flow = "vertical",
		styles = {Styles.Default, SpellRenderStyles},

		gui.Panel{
			width = "100%",
			height = "auto",
			flow = "horizontal",

			gui.Panel{
				flow = "vertical",
				width = "100%-132",
				height = "auto",
				halign = "left",

				gui.Label{
					id = "spellName",
					text = charName,
					width = "100%",
				},

				gui.Label{
					id = "spellSummary",
					width = "100%",
					text = summaryLine,
				},


				gui.Panel{
					classes = "divider",
				},

				gui.Label{
					classes = {"description", cond(self:ArmorClass() == 0, "collapsed")},
					text = string.format("<b>Armor Class</b> %d", self:ArmorClass()),
				},

				gui.Label{
					classes = "description",
					create = function(element)

						element.text = string.format("<b>%s</b> %d", GameSystem.HitpointsName, self:MaxHitpoints())
					end,
				},

				gui.Label{
					classes = "description",
					text = speedText,
				},


			},

			gui.Panel{
				id = "portrait",
				halign = "right",
				valign = "top",
				autosizeimage = true,
				width = "auto",
				height = "auto",
				maxWidth = 128,
				maxHeight = 128,
				bgcolor = "white",
				bgimage = (token.offTokenPortrait ~= nil and token.offTokenPortrait ~= "") and token.offTokenPortrait or token.portrait,

				loadingImage = function(element)
					element:AddChild(gui.LoadingIndicator{})
				end,
			},
		},

		gui.Panel{
			classes = "divider",
		},

		gui.Panel{
			flow = "horizontal",
			height = "auto",
			width = "100%",
			create = function(element)
				local children = {}

				for i,attrid in ipairs(creature.attributeIds) do
					children[#children+1] = gui.Panel{
						flow = "vertical",
						width = 50,
						height = "auto",
						halign = "center",
						gui.Label{
							halign = "center",
							width = "auto",
							height = "auto",
							text = "<b>" .. string.upper(attrid) .. "</b>",
						},
						gui.Label{
							halign = "center",
							width = "auto",
							height = "auto",
							text = string.format("%s (%s)", self:GetAttribute(attrid):Value(), ModifierStr(self:AttributeMod(attrid))),
						}
					}
				end

				element.children = children
			end,
		},

		gui.Panel{
			classes = "divider",
		},

		--skills.
		gui.Label{
			classes = "description",
			create = function(element)
				local text = ""

				local skillsTable = GetTableCached(Skill.tableName)
				local items = {}
				for k,skillInfo in pairs(skillsTable) do

					local skillMod = self:SkillModStr(skillInfo)
					local attrMod = ModStr(self:GetAttribute(skillInfo.attribute):Modifier())
					if skillMod ~= attrMod then
						items[#items+1] = skillInfo.name
					end
				end

				if #items == 0 then
					element:SetClass("collapsed", true)
				else
					table.sort(items)
					element.text = string.format("<b>Skills</b> %s", string.join(items, ", "))
				end
			end,
		},

		--resistances.
		gui.Label{
			classes = "description",
			create = function(element)
				local text = self:ResistanceDescription()
				if text == "" then
					element:SetClass("collapsed", true)
				else
					element.text = text
				end
			end,
		},


		--condition immunities.
		gui.Label{
			classes = "description",
			create = function(element)
				local text = self:ConditionImmunityDescription()
				if text == "" then
					element:SetClass("collapsed", true)
				else
					element.text = text
				end
			end,
		},


		--languages.
		gui.Label{
			classes = "description",
			--with plain language names on, hovering lists the in-world names.
			hover = function(element)
				local known = {}
				local languagesTable = GetTableCached(Language.tableName)
				for langid,b in pairs(self:LanguagesKnown()) do
					known[#known+1] = languagesTable[langid]
				end
				local hover = Language.ListTooltipHover(known)
				if hover ~= nil then
					hover(element)
				end
			end,
			create = function(element)
				local textItems = {}
				local languagesTable = GetTableCached(Language.tableName)
				for langid,b in pairs(self:LanguagesKnown()) do
					local lang = languagesTable[langid]
					if lang ~= nil then
						textItems[#textItems+1] = lang:DisplayName()
					end
				end

				if self:try_get("customInnateLanguage") ~= nil then
					textItems[#textItems+1] = self.customInnateLanguage
				end

				local text = "None"
				if #textItems > 0 then
					text = string.join(textItems, ", ")
				end

				element.text = string.format("<b>Languages</b> %s", text)
			end,
		},

		--Challenge.
		gui.Label{
			classes = "description",
			create = function(element)
				if self:IsMonster() then
					--IsMonster() is true only on monster instances.
					local monsterSelf = self --[[@as monster]]
					element.text = string.format("<b>%s</b> %s", GameSystem.ChallengeName, monsterSelf:PrettyCR())
				else
					element.text = string.format("<b>Level</b> %d", self:CharacterLevel())
				end
			end,
		},

		gui.Panel{
			classes = "divider",
		},

		gui.Panel{
			flow = "vertical",
			height = "auto",
			width = "100%",
			create = function(element)
				local children = {}
				for _,note in ipairs(self:try_get("notes", {})) do
					children[#children+1] = gui.Label{
						vmargin = 10,
						text = string.format("<b>%s.</b>  %s", note.title, note.text)
					}
				end

				element.children = children
			end,
		},

		actionsTitle,

		actionsPanel,

		reactionsTitle,

		reactionsPanel,

		legendaryTitle,

		legendaryPanel,

	}

	for k,v in pairs(args or {}) do
		options[k] = v
	end

	return gui.Panel(options)
end

--called by DMHub to see if this creature can block enemy movement.
--we say it can unless the creature is unconscious/dead.
function creature:CanBlockEnemyMovement()
    if self.minion then
        --minions block enemy movement -- they'll be removed anyway if they are dead.
        return true
    end
	return self:MaxHitpoints() > self.damage_taken
end


--Admin functions.
creature.AdminFunctions = {"RepairInventorySlots"}
function creature:RepairInventorySlots()
	local tok = dmhub.LookupToken(self)
	--only run from the engine's admin context menu on a token on the map.
	---@cast tok -nil
	local maxslot = 0
	for k,info in pairs(self:try_get('inventory', {})) do
		for _,entry in ipairs(info.slots or {}) do
			maxslot = math.max(entry.slot, maxslot)
		end
	end
	local ncorrections = 0
	local nslots = 0
	tok:ModifyProperties{
		description = "Repair Inventory",
		execute = function()
			for k,info in pairs(self:try_get('inventory', {})) do
				for _,entry in ipairs(info.slots or {}) do
					if entry.slot == nil or entry.slot <= 0 then
						printf("Repair: Corrected slot %s -> %d", json(entry.slot), maxslot+1)
						entry.slot = maxslot+1
						maxslot = maxslot+1
						ncorrections = ncorrections+1
					end

					nslots = nslots+1

				end
			end
		end,
	}

	printf("Repair: repaired %d/%d slots", ncorrections, nslots)
end

--- True when this client must leave alone an ongoing effect whose definition it cannot find:
--- the creature has a token this client may not control. Such an effect is real (a hero module
--- or game effect this client failed to load); only a client that controls the creature may
--- decide to remove it. ActiveOngoingEffects hides it meanwhile. (playtest 2026-11-28 N6)
--- @param c creature
--- @return boolean
function creature.KeepsUnknownEffects(c)
	local tok = dmhub.LookupToken(c)
	return tok ~= nil and not tok.canControl
end

function creature:ValidateAndRepair(localOnly)
	if not self:IsValid() then
		printf("Creature validation: Creature is invalid")
		self:Repair(localOnly)
	end
end

--detects if there are any errors in this creature.
function creature:IsValid()
    if not self:has_key("attributes") then
        return false
    end

    if self.typeName == "character" and (rawget(self, "characterDescription") == nil or self.characterDescription.typeName == nil) then
        return false
    end

    if getmetatable(self.culture) == nil and self:try_get("culture") ~= nil then
        printf("Creature validation: culture is invalid")
        return false
    end

    if not self:has_key("skillProficiencies") then
        print("Creature validation: skillProficiencies is invalid")
        return false
    end

	local remoteInvokes = self:try_get("remoteInvokes")
    if remoteInvokes ~= nil and getmetatable(remoteInvokes[1]) == nil then
        printf("Creature validation: remoteInvokes is invalid")
        return false
    end

	for i,feature in ipairs(self:try_get('characterFeatures', {})) do
		if CharacterFeature.IsValid(feature) == false then
			printf("Creature validation: invalid feature in creature")
			return false
		end
	end

	local ongoingEffectsTable = GetTableCached("characterOngoingEffects")
	for i,ongoingEffectInstance in ipairs(self:try_get("ongoingEffects", {})) do
		if getmetatable(ongoingEffectInstance) == nil or ongoingEffectInstance.typeName ~= "CharacterOngoingEffectInstance" then
			return false
		end
		if ongoingEffectsTable[ongoingEffectInstance.ongoingEffectid] == nil and not creature.KeepsUnknownEffects(self) then
			return false
		end
	end

	for _,resistanceEntry in ipairs(self:try_get("resistances", {})) do
		if getmetatable(resistanceEntry) == nil then
			return false
		end
	end

	for k,info in pairs(self:try_get('inventory', {})) do
		if type(info) ~= "table" or type(info.quantity) ~= "number" then
			return false
		end
	end

	for _,ability in ipairs(self:try_get("innateActivatedAbilities", {})) do
		if type(ability) ~= "table" or getmetatable(ability) == nil then
			return false
		end
	end

    for _,a in ipairs(self:try_get("persistentAbilities", {})) do
        if a.ability ~= nil and (type(a.ability) ~= "table" or getmetatable(a.ability) == nil) then
            return false
        end
    end

	for k,resource in pairs(self:try_get("resources", {})) do
		if type(resource) ~= "table" or getmetatable(resource) == nil then
			return false
		end
	end

    for _,aura in ipairs(self:try_get("auras", {})) do
        if type(aura) ~= "table" or getmetatable(aura) == nil then
            return false
        end
    end

    for k,trigger in pairs(self:try_get("availableTriggers", {})) do
        if type(trigger) ~= "table" or getmetatable(trigger) == nil then
            return false
        end
    end

    --The trigger queue is not checked here. Repairing it used to delete
    --prompts players were still waiting for.

	if self:try_get("complicationid") ~= nil then
		return false
	end

	-- TODO: Remove at early access
	for i, k in pairs(self:GetFollowers()) do
		if k ~= true then
			return false
		end
	end

	return true
end

function creature:Repair(localOnly)
	local tok = nil
	local charid = "none"
	--effects with no definition here are kept on a creature we may not control (see KeepsUnknownEffects).
	local keepUnknownEffects = creature.KeepsUnknownEffects(self)
	if not localOnly then
		tok = dmhub.LookupToken(self)
		if tok ~= nil and not tok.canControl then
			--Only a client that may control the creature uploads a repair. A spectator whose copy
			--lacked a hero module's effects once uploaded the removal of a hero's dragon form this
			--way (playtest 2026-11-28 N6). Everyone else fixes their own copy.
			printf("Creature validation: %s is not ours to control; repairing our copy only (user %s)", tok.charid, tostring(dmhub.userid))
			charid = tok.charid
			tok = nil
			localOnly = true
		elseif tok ~= nil then
			charid = tok.charid
			printf("Creature validation: repairing creature %s", tok.charid)
			tok:BeginChanges()
		else
			printf("Creature validation: cannot find token for creature.")
		end
	end

    if self.typeName == "character" and (rawget(self, "characterDescription") == nil or self.characterDescription.typeName == nil) then
        self.characterDescription = CharacterDescription.new{}
        printf("Creature validation: characterDescription missing %s, resetting. localOnly = %s new type = %s", charid, tostring(localOnly), self.characterDescription.typeName)
    end

    --repair culture that is just a data table.
    if rawget(self, "culture") ~= nil and getmetatable(self.culture) == nil then
        printf("Creature validation: culture is data only, repairing.")
        self.culture = Culture.new{
            aspects = dmhub.DeepCopy(self.culture.aspects or {}),
            aggregate = self.culture.aggregate or "",
        }
    end

    --check there are attributes
    if not self:has_key("attributes") then
        printf("Creature validation: attributes missing, resetting.")
        self.attributes = {}
    end

    if not self:has_key("skillProficiencies") then
        print("Creature validation: repair skill proficiencies")
        self.skillProficiencies = {}
    end

	local remoteInvokes = self:try_get("remoteInvokes")
    while remoteInvokes ~= nil and getmetatable(remoteInvokes[1]) == nil do
        table.remove(remoteInvokes, 1)
        if #remoteInvokes == 0 then
            remoteInvokes = nil
            self.remoteInvokes = nil
        end
    end

	--remove any character features that are invalid.
	local deleteList = {}
	for i,feature in ipairs(self:try_get('characterFeatures', {})) do
		if CharacterFeature.IsValid(feature) == false then
			deleteList[#deleteList+1] = i
		end
	end

	for i=#deleteList,1,-1 do
		printf("Creature validation: removing invalid feature from character %s", charid)
		table.remove(self.characterFeatures, deleteList[i])
	end

	deleteList = {}
	local ongoingEffectsTable = GetTableCached("characterOngoingEffects")
	for i,ongoingEffectInstance in ipairs(self:try_get("ongoingEffects", {})) do
		if getmetatable(ongoingEffectInstance) == nil or ongoingEffectInstance.typeName ~= "CharacterOngoingEffectInstance" then
			deleteList[#deleteList+1] = i
		elseif ongoingEffectsTable[ongoingEffectInstance.ongoingEffectid] == nil then
			if keepUnknownEffects then
				printf("Creature validation: keeping ongoing effect %s on character %s; no definition in this client's table (table has %d effects; user %s)",
					tostring(ongoingEffectInstance.ongoingEffectid), charid, table.count_elements(ongoingEffectsTable), tostring(dmhub.userid))
			else
				deleteList[#deleteList+1] = i
			end
		end
	end

	for i=#deleteList,1,-1 do
		--name the effect and why: an effect whose definition is merely missing on this client
		--(a module or custom effect not loaded yet) is a real effect, and this removes it.
		local inst = self.ongoingEffects[deleteList[i]]
		local effectid = type(inst) == "table" and rawget(inst, "ongoingEffectid") or nil
		local reason = (getmetatable(inst) == nil or inst.typeName ~= "CharacterOngoingEffectInstance") and "not an effect instance" or "no definition in this client's table"
		printf("Creature validation: removing ongoing effect %s from character %s (%s; table has %d effects; uploading %s; user %s)",
			tostring(effectid), charid, reason, table.count_elements(ongoingEffectsTable), tostring(not localOnly), tostring(dmhub.userid))
		table.remove(self.ongoingEffects, deleteList[i])
	end

	deleteList = {}

	for i,resistanceEntry in ipairs(table.shallow_copy(self:try_get("resistances", {}))) do
		if getmetatable(resistanceEntry) == nil then
			if type(resistanceEntry) == "table" then
				printf("Creature validation: repair resistance for %s by adding ResistanceEntry for character %s", json(resistanceEntry), charid)
				self.resistances[i] = ResistanceEntry.new(resistanceEntry)
			else
				--unrecognized resistances, just dump them.
				printf("Creature validation: invalid resistances for %s, purging them.", charid)
				self.resistances = {}
                break
			end
		end
	end

	deleteList = {}

	for _,ability in ipairs(self:try_get("innateActivatedAbilities", {})) do
		if type(ability) ~= "table" or getmetatable(ability) == nil then
			printf("Creature validation: repair innate ability for %s by removing it.", charid)
			deleteList[#deleteList+1] = ability
		end
	end

	for _,ability in ipairs(deleteList) do
		self:RemoveInnateActivatedAbility(ability)
	end

    deleteList = {}

    for i,a in ipairs(self:try_get("persistentAbilities", {})) do
        if a.ability ~= nil and (type(a.ability) ~= "table" or getmetatable(a.ability) == nil) then
            deleteList[#deleteList+1] = i
        end
    end

    for i=#deleteList,1,-1 do
        printf("Creature validation: removing invalid persistent ability from character %s", charid)
        table.remove(self.persistentAbilities, deleteList[i])
    end

	deleteList = {}

	for k,info in pairs(self:try_get('inventory', {})) do
		if type(info) ~= "table" then
			deleteList[#deleteList+1] = k
		elseif type(info.quantity) ~= "number" then
			printf("Creature validation: repair quantity entry for inventory: set character %s itemid %s to 1 quantity.", charid, k)
			info.quantity = 1
		end
	end

	for _,itemid in ipairs(deleteList) do
		printf("Creature validation: remove character %s itemid %s due to corrupt entry.", charid, itemid)
		self.inventory[itemid] = nil
	end

	deleteList = {}
	for k,info in pairs(self:try_get("resources", {})) do
		if type(info) ~= "table" or getmetatable(info) == nil then
			printf("Creature validation: repair resource for %s by removing it.", k)
			deleteList[#deleteList+1] = k
		end
	end

	for _,key in ipairs(deleteList) do
		self.resources[key] = nil
	end

    deleteList = {}
    for i,aura in ipairs(self:try_get("auras", {})) do
        if type(aura) ~= "table" or getmetatable(aura) == nil then
            deleteList[#deleteList+1] = i
        end
    end

    for i=#deleteList,1,-1 do
        printf("Creature validation: removing invalid aura from character %s", charid)
        table.remove(self.auras, deleteList[i])
    end

    deleteList = {}
    for k,trigger in pairs(self:try_get("availableTriggers", {})) do
        if type(trigger) ~= "table" or getmetatable(trigger) == nil then
            deleteList[#deleteList+1] = k
        end
    end

    for _,key in ipairs(deleteList) do
        self.availableTriggers[key] = nil
    end

	if self:try_get("complicationid") ~= nil then
		printf("Creature validation: repairing complicationid on character %s", charid)
		self:AddComplication(self.complicationid)
		self.complicationid = nil
	end

	-- TODO: Remove at early access
	for i, k in pairs(self:GetFollowers()) do
		if k ~= true then
			local followerToken = rawget(k, "followerToken")
			if followerToken == nil then
				followerToken = k.retainerToken
			end

			if followerToken and followerToken ~= "none" then
				--creature:GetFollowers returns {} for non-characters, so only characters reach here.
				---@cast self character
				-- Add the follower using the new structure
				self:AddFollowerToMentor(followerToken)
				-- Remove the old entry
				self.followers[i] = nil
            elseif rawget(k, "type") ~= nil then
				-- No valid token found, attempt to create a follower token
				local opts = { open = false }
				if tok == nil then
					tok = dmhub.LookupToken(self)
					if tok then
						tok:ModifyProperties{
							description = "Translate followers",
							undoable = false,
							execute = function()
								CreateFollowerMonster(k, k.type, tok, opts)
							end,
						}
					end
				else
					CreateFollowerMonster(k, k.type, tok, opts)
				end
				self.followers[i] = nil
            else
                --unrecognized follower entry, just remove it.
                self.followers[i] = nil
			end
		end
	end

	if not localOnly then
	    if tok ~= nil then
	    	tok:CompleteChanges("Repair character")
	    end
    end
end

function creature:CalculateCustomVision(visionInfo)
	local baseValue = visionInfo.defaultValue
	local overrides = self:try_get("customVision")
	if overrides ~= nil and overrides[visionInfo.id] ~= nil then
		baseValue = overrides[visionInfo.id]
	end

	local result = self:CalculateAttribute(visionInfo.id, baseValue)
	return result
end

--- Returns true if the creature has a condition matching the given display name (case-insensitive).
--- @param conditionName string
--- @return boolean
function creature:HasNamedCondition(conditionName)
    conditionName = string.lower(conditionName)
    local conditionsTable = GetTableCached(CharacterCondition.tableName) or {}
    for condid,condition in unhidden_pairs(conditionsTable) do
        if string.lower(condition.name) == conditionName and self:HasCondition(condid) then
            return true
        end
    end

    return false
end

--if the creature has a condition with a known caster, returns the id of the caster.
--otherwise returns true if the creature has the condition, or false otherwise.
---@param conditionid string
---@return boolean|string
function creature:HasCondition(conditionid)

    local inflictedConditions = self:try_get("inflictedConditions")
    if inflictedConditions ~= nil then
        local info = inflictedConditions[conditionid]
        if info ~= nil then
            if info.casterInfo ~= nil then
                return info.casterInfo.tokenid or true
            else
                return true
            end
        end
    end


	local seqFound = -1
	local result = false

	local ongoingEffectsTable = GetTableCached("characterOngoingEffects")
	local ongoingEffects = self:ActiveOngoingEffects()
	local conditionsTable = GetTableCached(CharacterCondition.tableName)
	for i=1,#ongoingEffects do
        local effectInfo = ongoingEffects[i]
		if effectInfo.seq > seqFound then
			local ongoingEffectInfo = ongoingEffectsTable[effectInfo.ongoingEffectid]
            if ongoingEffectInfo ~= nil and ongoingEffectInfo.condition == conditionid then
                local casterInfo = effectInfo:try_get("casterInfo")
				seqFound = effectInfo.seq
                result = (casterInfo and casterInfo.tokenid) or true
            end
		end
	end

    if result then
        return result
    end

    local conditions = rawget(self, "_tmp_directConditions")
    if conditions ~= nil and conditions[conditionid] then
        return true
    end

    conditions = rawget(self, "_tmp_calculatedConditions")
    if conditions ~= nil and conditions[conditionid] then
        return true
    end

    return false

end

local function ScoreTokenSeniority(token)
    if token.properties.minion then
        return 0
    end

    if token.properties:IsMonster() then
        return 1
    end

    local level = token.properties:Level()

    if token.primaryCharacter then
        return level + 1000
    end

    return level
end

--- returns the most 'senior' from a list of tokens.
--- @param tokens CharacterToken[]
--- @return CharacterToken|nil nil when tokens is nil or empty.
function creature.GetSeniorToken(tokens)
    if tokens == nil or #tokens == 0 then
        return nil
    end

    local senior = tokens[1]
    local seniorScore = ScoreTokenSeniority(senior)
    for i=2,#tokens do
        local score = ScoreTokenSeniority(tokens[i])
        if score > seniorScore then
            senior = tokens[i]
            seniorScore = score
        end
    end

    return senior
end

--- Returns false for base creatures (characters); overridden to true for monsters.
--- @return boolean
function creature:IsMonster()
    return false
end

--- @return boolean
function monster:IsMonster()
    return true
end

--- Returns false for most creatures; a hero's companion type (the Beastheart's
--- AnimalCompanion and its subtypes) overrides it to true.
--- @return boolean
function creature:IsCompanion()
    return false
end
