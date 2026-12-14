local mod = dmhub.GetModLoading()

--Game-side logic for the Encounter of the Week game mode. This codemod ships
--with the mcdm-encounteroftheweek module, so it loads only inside EotW games
--(and the source game the module is authored in). Setup never runs on its
--own: the titlescreen EotW screen ("Codex Titlescreen/EncounterOfTheWeek.lua")
--hands it over, parking the arrival args in a global before entering the game
--and stamping them ready from the engine's lobby:EnterGame arrival callback.
--Whichever side loads second runs SetupOnArrival off that handoff -- see "the
--arrival handoff" at the foot of this file. It stays an explicit handoff, so
--entering the authoring game normally never triggers EotW setup. All other
--load-time behavior is passive: registering the EotW map-script builtin and
--the Director-UI filter, both inert until IsEotwGame() is true.
--Design/plan doc: EncounterOfTheWeek/EncounterOfTheWeek.md.

EncounterOfTheWeekGame = {}

--Launch-timing marker: grep Player.log for "[EOTWPROF]" (the titlescreen
--side logs the same way; server= is shared by every client). Never throws.
local function EotwProf(fmt, ...)
    local args = table.pack(...)
    pcall(function()
        printf("[EOTWPROF] server=%.3f app=%.3f " .. fmt, dmhub.serverTimeMilliseconds * 0.001, dmhub.Time(), table.unpack(args, 1, args.n))
    end)
end

--The per-game shared state document. Shape:
--  data.eotw          = true  (host-stamped at setup: this is an EotW game)
--  data.expectedUsers = { userid, ... }  (players with claimed heroes at
--                       launch; the encounter waits for all of them)
--  data.arrived       = { [userid] = serverTime }  (each member on arrival)
--  data.placedHeroes  = { [userid] = { [kind..":"..heroid] = charid } }
--                       (re-entering the game never duplicates heroes)
--  data.combatStarted = true  (host-stamped when the initiative queue first
--                       goes live; permanently lifts the start-zone
--                       confinement on every client)
--  data.proceedRequested = serverTime  (a player pressed Proceed on the
--                       victory screen; the host tick runs the teardown and
--                       clears it)
--  data.alreadyCompleted = { [charid] = true }  (heroes whose owners'
--                       town says they already won this encounter; each
--                       owner stamps its own at arrival. The automatic
--                       Victory award skips them.)
--  data.practice      = true  (host-stamped at setup: a Proving Pits game.
--                       Practice only -- no Victory, no treasure, no
--                       outcome goes home; players debrief it in town.)
--  data.challenge     = true  (host-stamped at setup, or by an authoring
--                       test: the party plays the encounter's Challenge Mode.
--                       In it alreadyCompleted means "won the challenge".)
--  data.notch         = n  (host-stamped once at setup: the admin's difficulty
--                       notches for this encounter, from its pool entry; nil
--                       = 0. Challenge Mode adds one more, see Notches.)
--  data.completedNormal = { [charid] = true }  (Challenge Mode: heroes whose
--                       owners' town says they have won the normal mode, so
--                       the challenge is worth one Victory to them, not two.)
--  data.completedChallenge = { [charid] = true }  (Deadly Mode: heroes who
--                       have won the challenge, so Deadly pays them one less.)
--  data.completionChecked = { [userid] = runId }  (a continued series part:
--                       that player's client has the City's answer on which
--                       of its heroes already won the part. The host holds
--                       the Victory award briefly for a missing one.)
--  data.abilityBusy   = { [userid] = serverTime }  (that client has an
--                       ability cast/prompt in flight; refreshed while busy,
--                       cleared when idle. The host defers the
--                       victory/defeat award while any stamp is fresh, so
--                       the outcome screen never interrupts a prompt.)
local STATE_DOC_ID = "eotwstate"

--Hidden escape hatch: "/toggle eotw:showdirectorui" in chat restores the
--Director UI on an EotW host client (debugging, or manual recovery when the
--automated combat flow gets stuck).
setting{
    id = "eotw:showdirectorui",
    description = "Show Director UI in Encounter of the Week games",
    default = false,
    storage = "preference",
}

--A debug Director window: this client was launched with `--director` (the
--"New Director Window" command on a dev+admin player host does this). The
--engine seeds dmhub.playerHostModeSuppressed from the same flag, so the
--client is the Director from its first frame; the Lua side must agree or the
--hatch driver below would switch it straight back off. Read once: a launch
--flag cannot change.
local m_isDirectorDebugWindow = nil
function EncounterOfTheWeekGame.IsDirectorDebugWindow()
    if m_isDirectorDebugWindow == nil then
        m_isDirectorDebugWindow = false
        pcall(function()
            for _,arg in ipairs(dmhub.commandLineArguments) do
                if arg == "--director" then
                    m_isDirectorDebugWindow = true
                end
            end
        end)
    end
    return m_isDirectorDebugWindow
end

--Should this client show the Director experience in an EotW game? The
--"/toggle eotw:showdirectorui" hatch or the --director launch flag.
function EncounterOfTheWeekGame.ShowDirectorUI()
    return dmhub.GetSettingValue("eotw:showdirectorui") == true
        or EncounterOfTheWeekGame.IsDirectorDebugWindow()
end

--Handoff to the titlescreen: set to the finished game's id just before this
--client exits at encounter conclusion. The titlescreen EotW screen (which
--re-declares this setting for read access) destroys the game / clears the
--account slot and resets it on its next refresh -- a finished game is never
--offered for resume.
setting{
    id = "eotw:concludedgame",
    default = "",
    storage = "preference",
}

--Handoff to the titlescreen: the player chose to go straight on to a
--series' next part (the victory screen's invitation). JSON { [userid] =
--{ key, at } }; back in town, Form a Party opens on that part once the city
--says it is open (titlescreen, "continue a series").
setting{
    id = "eotw:continueSeries",
    default = "",
    storage = "preference",
}

--Set when the player abandons this game (EncounterPresence.Abandon): JSON
--{ gameid }. The titlescreen's next refresh abandons it there: the
--eotwAbandonGame cloud function deletes the game when no other member
--still holds it, and the player leaves it either way. Declared again, with
--the same id, by the titlescreen.
setting{
    id = "eotw:abandonedgame",
    default = "",
    storage = "preference",
}

--Handoff to the town: what a decided encounter means for each of this
--machine's town heroes, written before leaving the game and applied by the
--town once the player is back (EotwRoster.ApplyPendingOutcomes: the
--Victory onto the roster hero, then the city's record-outcome, or for a
--hero with outcome.died, record-outcome {died} to bury them). JSON text:
--{ [userid] = { ["<gameid>|<heroid>"] = {gameid, heroid, outcome, stage} } }.
--Machine-local so it survives the game switch and a crash on the way home.
--The titlescreen re-declares it.
setting{
    id = "eotw:pendingOutcomes",
    default = "",
    storage = "preference",
}

--Handoff to the town after a Proving Pits game: the town asks the player to
--debrief it (vote, feedback for its creator, next week's nomination). JSON
--text: { [userid] = {gameid, encounter, result} }, one game per player.
--Machine-local; the titlescreen re-declares it.
setting{
    id = "eotw:pendingDebrief",
    default = "",
    storage = "preference",
}

--Handoff to the town after any finished EotW game (won, lost, abandoned)
--while EotW is in beta: the town invites the player to the beta survey.
--JSON text: { [userid] = {gameid, encounter, kind, outcome, minutes,
--players, heroes} }, one game per player. Machine-local; the titlescreen
--re-declares it.
setting{
    id = "eotw:pendingSurvey",
    default = "",
    storage = "preference",
}

--Seconds this machine has spent in each EotW game, across sittings, so a
--resumed game counts its earlier play toward the survey's minimum.
--JSON text: { [gameid] = {seconds, at} }; entries a month old are dropped.
setting{
    id = "eotw:playtime",
    default = "",
    storage = "preference",
}

--Handoff to the town: Hall of Heroes entries this machine (as a game's host)
--has not yet seen the city accept. The host sends each one at the victory
--and drops it once the city answers; one still here when the game closes is
--sent by the town (EotwRoster). JSON text: { [userid] = { [gameid] = args
--of the city's hall-record } }. The titlescreen re-declares it.
setting{
    id = "eotw:pendingHall",
    default = "",
    storage = "preference",
}

--- Is the current game an Encounter of the Week game? ----------------------

--The gameid last confirmed as EotW: a yes must not carry over to the next game.
---@type string|false
local m_isEotwGame = false

--A "no" is re-checked at most once a second, per game: the panel rail asks
--many times per tick, and each full check fetches the state doc (a fresh
--table when the doc does not exist yet). The host's stamp can still land
--later, so the answer is not cached forever.
--A field, not a local: this file's main chunk is at Lua's 200-local ceiling.
EncounterOfTheWeekGame._notEotw = { gameid = nil, untilTime = 0 }

function EncounterOfTheWeekGame._notEotw.ReadSlotGameid()
    return lobby.eotwGameid
end

function EncounterOfTheWeekGame._notEotw.ReadStateMarked()
    return mod:GetDocumentSnapshot(STATE_DOC_ID).data.eotw == true
end

--True in real EotW games only, on every member's client. Two signals, either
--suffices: the game occupies this account's dedicated EotW slot (set by the
--create/join flows on the titlescreen), or the host stamped the shared state
--doc at setup (covers a client whose slot has since moved on). The authoring
--game has neither, so it always presents normally.
function EncounterOfTheWeekGame.IsEotwGame()
    if m_isEotwGame == dmhub.gameid then
        return true
    end

    local now = dmhub.Time()
    local check = EncounterOfTheWeekGame._notEotw
    if check.gameid ~= dmhub.gameid or now >= check.untilTime then
        local okSlot, slotid = pcall(check.ReadSlotGameid)
        if okSlot and slotid ~= nil and slotid == dmhub.gameid then
            m_isEotwGame = dmhub.gameid
            return true
        end

        local okMarked, marked = pcall(check.ReadStateMarked)
        if okMarked and marked then
            m_isEotwGame = dmhub.gameid
            return true
        end

        check.gameid = dmhub.gameid
        check.untilTime = now + 1
    end

    --an authoring test (see "the authoring test"): this client plays the
    --encounter as a player host, so it gets the whole EotW game for as long
    --as the test runs. Never cached -- the test ends.
    return EncounterOfTheWeekGame.IsTestPlayer()
end

--True in a directorless adventure's game (AdventureRunner.lua) once its run
--has begun. It is an EotW game with no town: nothing is carried home, and
--the end of the adventure goes back to the titlescreen.
function EncounterOfTheWeekGame.IsAdventureGame()
    local runner = rawget(_G, "AdventureRunner")
    local result = false
    if runner ~= nil then
        pcall(function() result = runner.IsRun() end)
    end
    return result
end

--Settings > General > Encounter of the Week. Each player's own choice. Off,
--nothing moves this machine's camera on its own during EotW: the Monster AI's
--turn focus and end-of-turn recentre (published per machine in EotW games,
--never SyncCamera, so each player can opt out), its villain-action pan, and
--the framing of the heroes when combat starts. Arrival on a new part still
--frames the heroes. (A field, not a local: this file's main chunk is at
--Lua's 200-local limit.)
EncounterOfTheWeekGame.cameraPansSetting = setting{
    id = "eotw:camerapans",
    description = "Camera Pans to the Action",
    help = "Move your camera to whoever is acting.",
    storage = "preference",
    section = "EncounterOfTheWeek",
    editor = "check",
    default = true,
}

--- True in an EotW game when this player turned "Camera Pans to the Action"
--- off: automatic camera moves are skipped on this machine.
--- @return boolean
function EncounterOfTheWeekGame.CameraPansOff()
    return EncounterOfTheWeekGame.cameraPansSetting:Get() == false
        and EncounterOfTheWeekGame.IsEotwGame()
end

--- the authoring test: shared state ---------------------------------------
--The Director of an authoring game can play the encounter on the current map
--as its players will (Game menu > Test Encounter, the rest of it is under
--"the authoring test" near the foot of this file). The test lives in the
--state doc as data.test:
--  { phase = "setup"|"running"|"ending", mode = "start"|"montage"|"combat",
--    by = userid, startedAt, mapid, heroes = { source charid, ... },
--    placed = { pasted copy charid, ... }, saved = { settings, heroTokens } }

--The test record, or nil.
function EncounterOfTheWeekGame.GetTest()
    local test = nil
    pcall(function()
        local t = mod:GetDocumentSnapshot(STATE_DOC_ID).data.test
        if type(t) == "table" then
            test = t
        end
    end)
    return test
end

--Is a test playing (heroes placed, the script handed to the host tick)?
function EncounterOfTheWeekGame.IsTestRunning()
    local test = EncounterOfTheWeekGame.GetTest()
    return test ~= nil and test.phase == "running"
end

--Is THIS client playing the running test? Only a client in player-host mode
--does: the tester. Anyone else in the authoring game keeps their normal view.
function EncounterOfTheWeekGame.IsTestPlayer()
    return dmhub.playerHostMode == true and EncounterOfTheWeekGame.IsTestRunning()
end

--Hide Director-facing UI in EotW games: the host keeps Director status
--internally (monster control, encounter spawning, the map-script host
--election all need it) but presents as a player. pcall-guarded so an engine
--running an older core codex without the hook just shows the Director UI.
pcall(function()
    GameHud.RegisterDirectorUIFilter(function()
        if not EncounterOfTheWeekGame.IsEotwGame() then
            return true
        end
        return EncounterOfTheWeekGame.ShowDirectorUI()
    end)
end)

local function HeroKey(heroEntry)
    return string.format("%s:%s", heroEntry.kind or "?", heroEntry.id or "?")
end

local function GetPlacedHeroes(userid)
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    local placed = doc.data.placedHeroes
    if placed ~= nil and placed[userid] ~= nil then
        return placed[userid]
    end
    return {}
end

--this client's last recorded placedHeroes entry, so KeepMyArrivalRecorded can
--put it back if another client's write wipes it.
local m_myPlacedHeroes = nil

local function RecordPlacedHeroes(userid, mine)
    if userid == dmhub.loginUserid then
        m_myPlacedHeroes = mine
    end
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    doc:BeginChange()
    doc.data.placedHeroes = doc.data.placedHeroes or {}
    doc.data.placedHeroes[userid] = mine
    doc:CompleteChange("Encounter of the Week: heroes placed", {undoable = false})
end

--Host only, at setup: stamp the game as EotW and record which players the
--encounter must wait for before entering combat (the launch roster's
--hero-claiming userids, computed on the titlescreen).
--the host's expectedUsers as written, so KeepMyArrivalRecorded can put it back.
local m_myExpectedUsers = nil

local function RecordExpectedUsers(members)
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    doc:BeginChange()
    doc.data.eotw = true
    if type(members) == "table" and #members > 0 then
        doc.data.expectedUsers = members
        m_myExpectedUsers = members
    end
    doc:CompleteChange("Encounter of the Week: expected players", {undoable = false})
    m_isEotwGame = dmhub.gameid
end

--Host only, at setup: record which encounter this game plays (its encounter
--KEY, see ParseEncounterKey) and the id of the map it resolved to, so members
--who arrive after the lobby roster record has expired -- and every resume --
--still land on the same map. The id matters for a community encounter: its
--module can ship a map with the same name as one of the official module's.
local function RecordEncounterMap(key, mapid)
    if type(key) ~= "string" or key == "" then
        return
    end
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    if doc.data.encounterMap == key and doc.data.encounterMapId == mapid then
        return
    end
    doc:BeginChange()
    doc.data.encounterMap = key
    doc.data.encounterMapId = mapid
    doc:CompleteChange("Encounter of the Week: encounter map", {undoable = false})
end

--Host only, at setup: stamp one of the party's modes from the arrival --
--"practice" (a party from the Proving Pits; the town decides, from the
--week's schedule) or "challenge" (the encounter's Challenge Mode, which the
--town offers once the host has won the normal mode). Only ever set, never
--cleared: a resume has no arrival flag and keeps the stamp.
local function RecordPartyMode(field, on, description)
    if on ~= true then
        return
    end
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    if doc.data[field] == true then
        return
    end
    doc:BeginChange()
    doc.data[field] = true
    doc:CompleteChange(description, {undoable = false})
end

--Host, at setup: stamp the admin's difficulty notches for this encounter.
--Only the first arrival stamps it, so a resume keeps the difficulty the game
--began with even if an admin has changed the setting since. (A table field:
--this file's main chunk is at the 200-local limit.)
function EncounterOfTheWeekGame.RecordPartyNotch(notch)
    notch = math.floor(tonumber(notch) or 0)
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    if notch == 0 or doc.data.notch ~= nil then
        return
    end
    doc:BeginChange()
    doc.data.notch = notch
    doc:CompleteChange("Encounter of the Week: difficulty", {undoable = false})
    printf("EotW: this encounter plays %+d difficulty notch(es)", notch)
end

--Is this a Proving Pits game? Practice only: the host awards no Victory,
--nothing goes home, and each player debriefs the encounter back in town.
function EncounterOfTheWeekGame.IsPracticeGame()
    local practice = false
    pcall(function() practice = mod:GetDocumentSnapshot(STATE_DOC_ID).data.practice == true end)
    return practice
end

--Is this game the encounter's Challenge Mode? It plays one difficulty notch
--harder (Notches: combat balances for one more hero, or levels up the
--monsters by a hero's worth for a full party; the montage gets one more threat), its consequences
--cost more (EncounterMontage), and the win is worth an extra Victory.
function EncounterOfTheWeekGame.IsChallenge()
    local challenge = false
    pcall(function() challenge = mod:GetDocumentSnapshot(STATE_DOC_ID).data.challenge == true end)
    return challenge
end

--Is this game the encounter's Deadly Mode (offered once the host has won its
--Challenge Mode, and on the Forge's siege board)? A Deadly game is a Challenge game too
--(IsChallenge), and every monster is one Level higher on top (DeadlyLevels).
function EncounterOfTheWeekGame.IsDeadly()
    local deadly = false
    pcall(function()
        local data = mod:GetDocumentSnapshot(STATE_DOC_ID).data
        deadly = data.deadly == true and data.challenge == true
    end)
    return deadly
end

--Is this game the encounter's Casual Mode? It plays easier: one montage
--threat fewer (EncounterMontage.Notches), 2 less Malice each round (the
--Malice gain at the start of combat too), and monsters take no maneuvers
--except Stand Up and Escape Grab (the ActivatedAbility:CanAfford wrapper
--refuses the rest). Its win is a normal win:
--the same Victory, completion and unlocks. Never with Challenge Mode.
function EncounterOfTheWeekGame.IsCasual()
    local casual = false
    pcall(function()
        local data = mod:GetDocumentSnapshot(STATE_DOC_ID).data
        casual = data.casual == true and data.challenge ~= true
    end)
    return casual
end

--The Malice the monsters gain each round is this much smaller in Casual Mode.
EncounterOfTheWeekGame.CASUAL_MALICE_REDUCTION = 2

--Is this game only the script's fight? A project siege (the Great Forge's
--demons) plays the encounter's combat with none of its story: no opening
--narrative or montage, nothing after the fight, no Conclusion text.
function EncounterOfTheWeekGame.IsCombatOnly()
    local combatOnly = false
    pcall(function() combatOnly = mod:GetDocumentSnapshot(STATE_DOC_ID).data.combatOnly == true end)
    return combatOnly
end

--How many difficulty notches this game plays at: the admin's setting for the
--encounter (data.notch, stamped by the host at setup from the pool entry)
--plus one for Challenge Mode (Deadly Mode too: its extra is DeadlyLevels).
--Positive is harder, 0 plays as authored.
---@return integer
function EncounterOfTheWeekGame.Notches()
    local notch = 0
    pcall(function() notch = math.floor(tonumber(mod:GetDocumentSnapshot(STATE_DOC_ID).data.notch) or 0) end)
    return notch + cond(EncounterOfTheWeekGame.IsChallenge(), 1, 0)
end

--The Levels Deadly Mode adds to every hostile monster, over Challenge Mode's
--notch: 1 in a Deadly game, else 0.
---@return integer
function EncounterOfTheWeekGame.DeadlyLevels()
    return cond(EncounterOfTheWeekGame.IsDeadly(), 1, 0)
end

--How the monsters are balanced for this many heroes: returns the hero count
--to balance for and the extra Levels for the strongest monsters (see
--LevelBoost). Each notch balances for one hero more (or fewer). Past a full
--party (nobody authors a 7-hero setup) or below one hero, each notch left
--over levels the monsters instead, by about one hero's worth of EV: a
--monster's EV is k x (Level + 2), so 1/6 more EV is (Level + 2) / 6 Levels
--(half a Level for Level 1 heroes, a whole one at Level 4).
---@param numHeroes number|nil
---@return number heroes, number extraLevels
function EncounterOfTheWeekGame.DifficultyBalance(numHeroes)
    --encounters are balanced for parties of up to this many heroes.
    local MAX_BALANCED_HEROES = 6
    numHeroes = tonumber(numHeroes) or 5
    local wanted = numHeroes + EncounterOfTheWeekGame.Notches()
    --only the notches are clamped: a party already past the range keeps its size.
    local heroes = math.max(math.min(1, numHeroes), math.min(math.max(MAX_BALANCED_HEROES, numHeroes), wanted))
    if wanted == heroes then
        return heroes, 0
    end
    --the monsters are levelled to the party's Level, so that is the Level a notch scales by.
    local level = EncounterOfTheWeekGame.PartyLevel() or EncounterOfTheWeekGame.TargetHeroLevel()
    return heroes, (wanted - heroes) * (level + 2) / MAX_BALANCED_HEROES
end

--- level balancing ----------------------------------------------------
--Each encounter is balanced for a hero Level (its script's "Level:" line under
--"# Encounter", else 1). A hero's Encounter Strength is 2 x (Level + 2) and
--every monster's EV is k x (Level + 2) (MCDMMonsterScaling), so levelling the
--monsters by the party's average Level minus the encounter's keeps the
--authored difficulty. A fractional part levels the strongest monsters by one
--more until that fraction of the EV is levelled. Design: EncounterOfTheWeek.md.

--The hero Level the current map's encounter (or series part) is balanced for.
---@return integer
function EncounterOfTheWeekGame.TargetHeroLevel()
    local level = EncounterScript.DEFAULT_HERO_LEVEL
    pcall(function()
        local montage = rawget(_G, "EncounterMontage")
        if montage ~= nil then
            level = EncounterScript.FindHeroLevel(montage.FindMapScript().parse)
        end
    end)
    return level
end

--The Victories every hero counts as having at least in the part being played:
--its script's "Minimum Victories:" line, else 0. Only in an EotW game or an
--authoring test. Read through the rules' "Victories" (creature:
--GetVictoriesWithBonus), never stored on the hero, so the town only ever sees
--the Victories the outcome awards. Cached for the frame: the rules may ask
--for every hero many times while a turn resolves.
--(In a do block: this file is at Lua's 200-local limit.)
do
local m_minVictoriesFrame = -1
local m_minVictories = 0
---@return integer
function EncounterOfTheWeekGame.MinimumVictories()
    local frame = dmhub.FrameCount()
    if frame == m_minVictoriesFrame then
        return m_minVictories
    end
    m_minVictoriesFrame = frame
    m_minVictories = 0
    if not (EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestRunning()) then
        return 0
    end
    pcall(function()
        local montage = rawget(_G, "EncounterMontage")
        if montage ~= nil then
            m_minVictories = EncounterScript.FindMinimumVictories(montage.FindMapScript().parse)
        end
    end)
    return m_minVictories
end
end

creature.RegisterMinimumVictories("eotw-minimum-victories", function(c)
    local minimum = EncounterOfTheWeekGame.MinimumVictories()
    if minimum <= 0 then
        return nil
    end
    local hero = false
    pcall(function() hero = c:IsHero() end)
    return cond(hero, minimum, nil)
end)

--What happens to a hero who dies in this game: "retreat" (home, healed, no
--Victory or treasure), "death" (buried) or "lost" (in the Graveyard for
--good). The current part's line for the mode being played ("Consequence in
--Deadly Mode: Lost"), else its "Consequence:" line, else Retreat. Deadly Mode
--is lethal: its own line may make it Lost, but a hero who falls never retreats.
---@return string
function EncounterOfTheWeekGame.Consequence()
    local mode = "normal"
    if EncounterOfTheWeekGame.IsDeadly() then
        mode = "deadly"
    elseif EncounterOfTheWeekGame.IsChallenge() then
        mode = "challenge"
    end
    local consequence, fromModeLine = EncounterScript.DEFAULT_CONSEQUENCE, false
    pcall(function()
        local montage = rawget(_G, "EncounterMontage")
        if montage ~= nil then
            consequence, fromModeLine = EncounterScript.FindConsequence(montage.FindMapScript().parse, mode)
        end
    end)
    if mode == "deadly" and (not fromModeLine or consequence == "retreat") then
        return "death"
    end
    return consequence
end

--The average Level of the heroes on the map, or nil when there are none.
---@return number|nil
function EncounterOfTheWeekGame.PartyLevel()
    local total, count = 0, 0
    local montage = rawget(_G, "EncounterMontage")
    if montage == nil then
        return nil
    end
    for _, hero in ipairs(montage.Heroes()) do
        local level = nil
        pcall(function() level = tonumber(hero.token.properties:CharacterLevel()) end)
        if level ~= nil then
            total = total + level
            count = count + 1
        end
    end
    if count == 0 then
        return nil
    end
    return total / count
end

--How many Levels the monsters move: the party's average Level minus the
--encounter's. Negative for a party below it (monsters level down). 0 with
--no heroes on the map.
---@return number
function EncounterOfTheWeekGame.LevelDelta()
    local party = EncounterOfTheWeekGame.PartyLevel()
    if party == nil then
        return 0
    end
    return party - EncounterOfTheWeekGame.TargetHeroLevel()
end

--The level boost for a set of monsters spawned together: LevelDelta, plus
--the extra Levels difficulty notches give past a full party (DifficultyBalance),
--plus Deadly Mode's Level for every monster.
---@param extraLevels number|nil
---@return number
function EncounterOfTheWeekGame.LevelBoost(extraLevels)
    return EncounterOfTheWeekGame.LevelDelta() + (tonumber(extraLevels) or 0) + EncounterOfTheWeekGame.DeadlyLevels()
end

--Host: level a set of monsters spawned together (the opening fight, or one
--reinforcement wave) by `boost` Levels. Every monster moves by the whole
--part; the fraction levels the strongest by one more, strongest EV first,
--until at least that fraction of the set's EV is levelled. A minion squad is
--one unit (a minion counts 1/minionsPerSquad of its EV, as the encounter
--builder counts it).
--Safe to run again with a new boost (heroes joining late): each monster
--remembers the Level and EV it spawned with (eotwBaseLevel / eotwBaseEV) and
--is set from those, never from its current Level. Returns the number of
--monsters whose Level changed.
---@param charids string[]
---@param boost number
---@param reason string|nil for the console line
---@return integer
function EncounterOfTheWeekGame.ApplyLevelBoost(charids, boost, reason)
    boost = tonumber(boost) or 0
    --the small epsilon keeps 2.9999999 (a float average) from flooring to 2.
    local whole = math.floor(boost + 1e-6)
    local frac = boost - whole
    if frac < 1e-6 then
        frac = 0
    end

    local units = {}
    local unitByKey = {}
    local total = 0
    for _, charid in ipairs(charids or {}) do
        local token = dmhub.GetTokenById(charid)
        --a directorless host's GetTokenById misses tokens hidden from players
        --(hidden ambushers), so look those up on this map directly.
        if token == nil then
            local character = dmhub.GetCharacterById(charid)
            if character ~= nil and not character.despawned and character.mapid == game.currentMapId then
                token = character
            end
        end
        local props = token ~= nil and token.properties or nil
        local entry = nil
        local ok = props ~= nil and pcall(function()
            if not props:IsMonster() then
                return
            end
            local storedLevel = props:try_get("eotwBaseLevel")
            local baseEV = tonumber(props:try_get("eotwBaseEV")) or tonumber(props:EV()) or 0
            entry = {
                token = token,
                ev = baseEV,
                baseEV = baseEV,
                baseLevel = tonumber(storedLevel) or round(tonumber((props --[[@as monster]]).cr) or 1),
                stored = storedLevel ~= nil,
                minion = props.minion == true,
                squad = props:try_get("minionSquad"),
            }
        end)
        if ok and entry ~= nil then
            local key = charid
            if entry.minion then
                entry.ev = entry.ev / GameSystem.minionsPerSquad
                if entry.squad ~= nil then
                    key = "squad:" .. tostring(entry.squad)
                end
            end
            local unit = unitByKey[key]
            if unit == nil then
                unit = { key = key, ev = 0, entries = {} }
                unitByKey[key] = unit
                units[#units + 1] = unit
            end
            unit.ev = unit.ev + entry.ev
            unit.entries[#unit.entries + 1] = entry
            total = total + entry.ev
        end
    end
    --ties broken by key, so running this again picks the same monsters.
    table.sort(units, function(a, b)
        if math.abs(a.ev - b.ev) > 1e-6 then
            return a.ev > b.ev
        end
        return a.key < b.key
    end)

    local target = total * frac
    local extraEV = 0
    local changed = 0
    for _, unit in ipairs(units) do
        local extra = 0
        if frac > 0 and extraEV < target - 1e-6 then
            extra = 1
            extraEV = extraEV + unit.ev
        end
        for _, entry in ipairs(unit.entries) do
            local want = entry.baseLevel + whole + extra
            want = math.max(MCDMMonsterScaling.minLevel, math.min(MCDMMonsterScaling.maxLevel, want))
            local token = entry.token
            local current = round(tonumber(token.properties.cr) or 1)
            if want ~= current then
                local okLevel, err = pcall(function()
                    token:ModifyProperties{
                        description = "Encounter of the Week: monster Level",
                        undoable = false,
                        execute = function()
                            local props = token.properties
                            if props:try_get("eotwBaseLevel") == nil then
                                props.eotwBaseLevel = entry.baseLevel
                                props.eotwBaseEV = entry.baseEV
                            end
                            props:SetLevelAdjustment(want)
                        end,
                    }
                end)
                if okLevel then
                    changed = changed + 1
                else
                    printf("EotW level balance: could not level %s: %s", tostring(token.name), tostring(err))
                end
            end
        end
    end
    printf("EotW level balance (%s): boost %.2f (party Level %s, encounter Level %d): %d monsters changed; all +%d, +1 more on EV %.1f of %.1f",
        tostring(reason or "spawn"), boost, tostring(EncounterOfTheWeekGame.PartyLevel()), EncounterOfTheWeekGame.TargetHeroLevel(),
        changed, whole, extraEV, total)
    return changed
end

--An encounter group can mark monsters "invisible to players", a switch only a
--Director turns off. EotW has no Director, and its host cannot see those tokens
--either, so the Monster AI never plays them and they never appear. Here they
--start Hidden instead: they come out on their first turn, or when a hero is
--next to them. Returns the group itself when none are marked, else a copy to
--spawn from (the encounter's own record is never changed).
---@param group table an encounter group
---@return table
function EncounterOfTheWeekGame.HiddenNotInvisible(group)
    local invisible = group.invisibleToPlayers
    if type(invisible) ~= "table" then
        return group
    end
    local marked = false
    for _, value in pairs(invisible) do
        if value == true then
            marked = true
            break
        end
    end
    if not marked then
        return group
    end
    local copy = DeepCopy(group)
    copy.startsHidden = copy.startsHidden or {}
    for slot, value in pairs(invisible) do
        if value == true then
            copy.startsHidden[slot] = true
        end
    end
    copy.invisibleToPlayers = nil
    return copy
end

--A monster an enemy summons mid-fight moves by LevelDelta rounded to a whole
--Level, halves rounding up: a Level 1.5 party in a Level 1 encounter meets
--Level 2 summons. Deadly Mode adds its Level on top. Called through the summon behavior's hook
--(ActivatedAbilitySummonBehavior.RegisterSummonHook) on the summoner's
--client, before the new token's first upload, so it sets properties directly.
---@param casterToken CharacterToken
---@param token CharacterToken
function EncounterOfTheWeekGame.LevelSummon(casterToken, token)
    if not EncounterOfTheWeekGame.IsEotwGame() then
        return
    end
    local props = token.properties
    if props == nil or casterToken == nil or casterToken.properties == nil then
        return
    end
    --only the heroes' enemies: a hero's own summons (and a monster fighting
    --for the heroes) keep their Level.
    local casterIsHero = false
    pcall(function() casterIsHero = casterToken.properties:IsHero() end)
    if casterIsHero or casterToken.playerControlled then
        return
    end
    local isMonster = false
    pcall(function() isMonster = props:IsMonster() end)
    if not isMonster then
        return
    end
    local shift = math.floor(EncounterOfTheWeekGame.LevelDelta() + 0.5) + EncounterOfTheWeekGame.DeadlyLevels()
    if shift == 0 then
        return
    end
    --IsMonster said so above.
    local monsterProps = props --[[@as monster]]
    local ok, err = pcall(function()
        local base = round(tonumber(monsterProps.cr) or 1)
        monsterProps.eotwBaseLevel = base
        monsterProps:SetLevelAdjustment(base + shift)
    end)
    if ok then
        printf("EotW level balance: summoned %s moves %+d Level(s)", tostring(token.name), shift)
    else
        printf("EotW level balance: could not level summoned %s: %s", tostring(token.name), tostring(err))
    end
end
ActivatedAbilitySummonBehavior.RegisterSummonHook("eotw-level", function(casterToken, token)
    EncounterOfTheWeekGame.LevelSummon(casterToken, token)
end)


--Host only, at setup: the party's Hero Tokens for the session. Draw Steel
--hands the party a number of Hero Tokens equal to the number of heroes at
--the start of every game session, and one EotW game IS one session -- so
--the pool is seeded here, since there is no Director to do it by hand.
--
--Stamped once in the state doc so a resume (or the host reconnecting and
--running setup a second time) never refunds tokens the party has spent; a
--game whose combat has already begun is left alone outright, which also
--covers games that launched before this existed.
local function SeedHeroTokens(numHeroes)
    numHeroes = tonumber(numHeroes) or 0
    if numHeroes <= 0 then
        return
    end

    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    if doc.data.heroTokensSeeded == true or doc.data.combatStarted == true then
        return
    end

    --written before the stamp: a write that somehow fails leaves the seed
    --pending rather than silently swallowing the party's tokens.
    local ok = pcall(function()
        CharacterResource.SetGlobalResource(CharacterResource.heroTokenId, numHeroes, UIText.T("encounter.arrival.hero_tokens_note"))
    end)
    if not ok then
        printf("EotW: could not seed the party's Hero Tokens")
        return
    end

    printf("EotW: seeded %d Hero Tokens for the session", numHeroes)

    doc:BeginChange()
    doc.data.heroTokensSeeded = true
    doc:CompleteChange("Encounter of the Week: hero tokens seeded", {undoable = false})
end

--- the players' party --------------------------------------------------

--Where a stray module pregen should be parked: the party the week's OTHER
--pregens already live in. Decided by a majority vote over module-content
--characters that sit outside the players' party, so it needs no hardcoded
--guid and no module download -- in mcdm-encounteroftheweek that elects
--"Delian Tomb Pregens", where 7 of the 9 pregens are authored. Ties break on
--the party id so repeated runs agree with each other. Returns nil when the
--game has no such party, in which case the sweep leaves the strays alone
--rather than inventing somewhere to put them.
local function PregenPartyID(defaultParty)
    local counts = {}
    for partyid,_ in pairs(dmhub.GetTable(Party.tableName) or {}) do
        if partyid ~= defaultParty then
            local n = 0
            for _,charid in ipairs(dmhub.GetCharacterIdsInParty(partyid)) do
                if module.IsCharacterAvailableInModule(charid) then
                    n = n + 1
                end
            end
            if n > 0 then
                counts[partyid] = n
            end
        end
    end

    local best, bestCount = nil, 0
    for partyid,n in pairs(counts) do
        if n > bestCount or (n == bestCount and best ~= nil and partyid < best) then
            best, bestCount = partyid, n
        end
    end

    return best
end

--Host only, at setup: the players' party holds the heroes the players
--brought, and nothing else.
--
--A module's characters are installed verbatim, party and all, and
--mcdm-encounteroftheweek itself authors two of its nine pregens (High Elf
--Tactician, Human Null) with partyId = the default Players guid -- the
--modules descend from the same source game, so the guid matches exactly and
--they land in the live party. Every EotW game therefore listed two extra
--unclaimed heroes nobody chose. Any other installed module that shares that
--lineage can do the same, so the sweep is written against the general case.
--
--Only MODULE CONTENT is touched: a hero placed by EotW is a paste with a
--fresh guid, so IsCharacterAvailableInModule is false for it, and a claimed
--hero carries its owner's userid rather than "PARTY". Both tests must fail
--for a record to move, and the pristine module character is only re-partied,
--never deleted -- PlaceMyHeroes duplicates it when a player claims that
--pregen. Cheap and idempotent, so it runs on every setup rather than being
--stamped: a module can finish installing after the first pass.
local function SweepPlayersParty()
    local defaultParty = GetDefaultPartyID()
    if defaultParty == nil then
        return
    end

    local strays = {}
    for _,charid in ipairs(dmhub.GetCharacterIdsInParty(defaultParty)) do
        if module.IsCharacterAvailableInModule(charid) then
            local token = dmhub.GetCharacterById(charid)
            local owner = token ~= nil and token.ownerId or nil
            if token ~= nil and (owner == nil or owner == "PARTY") then
                strays[#strays+1] = token
            end
        end
    end

    if #strays == 0 then
        return
    end

    local pregenParty = PregenPartyID(defaultParty)
    if pregenParty == nil then
        printf("EotW: %d unclaimed module character(s) in the players' party, but no pregen party to move them to", #strays)
        return
    end

    for _,token in ipairs(strays) do
        --the partyId setter force-writes ownerId = "PARTY", which is what
        --these already are, so no ownership is lost here.
        token.partyId = pregenParty
        token:UploadToken("Encounter of the Week: move unclaimed pregen out of the players' party")
        printf("EotW: moved unclaimed pregen %s out of the players' party", tostring(token.name))
    end
end

--- the encounter map ---------------------------------------------------

--An encounter module may ship several encounter maps: one named exactly
--this (the default) and any number named "<this>: <title>". Mirrored by the
--titlescreen's EncounterOfTheWeek.IsEncounterMapName and the publisher's
--is_encounter_map_name -- keep the three in step.
local DEFAULT_ENCOUNTER_MAP = "Encounter"

--Every EotW game is created from this module (it carries this codemod).
local OFFICIAL_MODULE = "mcdm-encounteroftheweek"

--The host picks an encounter from the town's pool in the Form a Party
--dialog, and the choice travels as an encounter KEY: the map name for one of
--the official module's maps ("Encounter: Goblin Ambush"), or
--"<moduleid>|<map name>" for a community Encounter of the Week module's
--(map ids change with every publish; names do not). A SERIES (one map
--played as several encounters, see "Encounter series" in the design doc)
--names its later parts with a "#<n>" suffix: "Encounter: The Crypt#2". Part
--1 is the bare key. Map names can never hold "#", so the suffix is never
--part of a name. Returns moduleid, map name, part; nil or "" is the official
--default map. A copy of the titlescreen's EncounterOfTheWeek.ParseEncounterKey
---- keep the two in step.
local function ParseEncounterKey(key)
    if type(key) ~= "string" or key == "" then
        return OFFICIAL_MODULE, DEFAULT_ENCOUNTER_MAP, 1
    end
    local part = 1
    local base, number = key:match("^(.-)#(%d+)$")
    if base ~= nil then
        key = base
        part = math.max(1, tonumber(number) or 1)
    end
    local moduleid, mapName = key:match("^([^|]+)|(.+)$")
    if moduleid == nil then
        return OFFICIAL_MODULE, key, part
    end
    return moduleid, mapName, part
end

--Helpers and state for series parts, kept in one table so this file stays
--under Lua's limit of 200 local variables. testPart is the part a test is
--setting up; arrivalKey is the encounter this client arrived for.
local Series = {}

--A series part can have its own map: "Encounter: The Crypt (Part 2)".
--A part without one plays on "Encounter: The Crypt".
--The town and both publishers have copies of these two; keep them the same.
function Series.PartMapName(seriesMapName, part)
    return string.format("%s (Part %d)", seriesMapName, part)
end

--The series map's name and the part, if `name` is a part map's name.
function Series.SplitPartMapName(name)
    local base, number = string.match(name or "", "^(.-) %(Part (%d+)%)$")
    if base == nil or base == "" then
        return nil, nil
    end
    return base, tonumber(number)
end

--What this game plays, for the Codex > About Encounter of the Week dialog
--(EncounterOfTheWeekHud.lua): { title, mapid, moduleid }, or nil when no
--encounter map is up. title is the map's name without "Encounter: ", plus the
--part for a series. moduleid is the module the encounter came from (nil in an
--authoring test, which plays the authoring game's own map).
--- @return nil|{title: string, mapid: string, moduleid: nil|string}
function EncounterOfTheWeekGame.EncounterInfo()
    local mapid = game.currentMapId
    local map = mapid ~= nil and game.GetMap(mapid) or nil
    if map == nil then
        return nil
    end
    local name = tostring(map.description or "")
    --a part map is titled as its series.
    name = Series.SplitPartMapName(name) or name
    local title = string.match(name, "^[^:]+:%s*(.+)$") or name

    --a series names the part: "The Crypt -- Part 2: The Ossuary".
    pcall(function()
        local montage = rawget(_G, "EncounterMontage")
        local script = montage ~= nil and montage.FindMapScript() or nil
        local part = script ~= nil and script.parse ~= nil and script.parse.part or nil
        if part ~= nil then
            local partName = UIText.T("encounter.about.part", { number = part.number })
            if part.title ~= nil then
                partName = UIText.T("encounter.about.part_named", { number = part.number, title = part.title })
            end
            title = UIText.T("encounter.about.title_with_part", { title = title, part = partName })
        end
    end)

    local moduleid = nil
    if not EncounterOfTheWeekGame.IsTestRunning() then
        pcall(function()
            local key = mod:GetDocumentSnapshot(STATE_DOC_ID).data.encounterMap
            if type(key) == "string" and key ~= "" then
                moduleid = ParseEncounterKey(key)
            end
        end)
    end
    return { title = title, mapid = mapid, moduleid = moduleid }
end

--Which part of a series this game plays: the test's choice, else the part in
--the game's encounter key (the host's stamp, else the key this client
--arrived with). 1 for every encounter that is not a series. The script, its
--encounter island, and so the region and start area all follow it.
function EncounterOfTheWeekGame.ActivePart()
    if Series.testPart ~= nil then
        return Series.testPart
    end
    local data = nil
    pcall(function() data = mod:GetDocumentSnapshot(STATE_DOC_ID).data end)
    if data ~= nil then
        if type(data.test) == "table" and tonumber(data.test.part) ~= nil then
            return math.floor(tonumber(data.test.part) or 1)
        end
        if type(data.encounterMap) == "string" and data.encounterMap ~= "" then
            local _, _, part = ParseEncounterKey(data.encounterMap)
            return part
        end
    end
    if type(Series.arrivalKey) == "string" and Series.arrivalKey ~= "" then
        local _, _, part = ParseEncounterKey(Series.arrivalKey)
        return part
    end
    --authoring on a part map: that map's part.
    local partOfMap = nil
    pcall(function()
        local _, n = Series.SplitPartMapName(game.currentMap.description)
        partOfMap = n
    end)
    if partOfMap ~= nil and partOfMap >= 1 then
        return math.floor(partOfMap)
    end
    return 1
end

local function FindMapByName(name)
    for _,map in pairs(game.maps or {}) do
        if map.description == name then
            return map
        end
    end
    return nil
end

--The map a part plays on: its own part map if the series has one, else the
--plain-named map (every encounter that is not a series).
function Series.FindPartMap(seriesMapName, part)
    local map = FindMapByName(Series.PartMapName(seriesMapName, part or 1))
    if map ~= nil then
        return map
    end
    return FindMapByName(seriesMapName)
end

--The part after this one, even if it is marked "Coming soon". Returns its
--entry, its number and this game's encounter key, or nil. A field, not a
--local: this file is at Lua's 200-local limit.
function Series.FindNextPart()
    local key = nil
    pcall(function() key = mod:GetDocumentSnapshot(STATE_DOC_ID).data.encounterMap end)
    if type(key) ~= "string" or key == "" then
        return nil
    end
    local _, mapName, part = ParseEncounterKey(key)
    local number = part + 1
    local found = nil
    for _, p in ipairs(EncounterOfTheWeekGame.SeriesParts()) do
        if p.number == number then
            found = p
        end
    end
    if found == nil then
        --the next part on its own part map: read that map's script.
        local partMap = FindMapByName(Series.PartMapName(mapName, number))
        if partMap == nil then
            return nil
        end
        found = { number = number }
        pcall(function()
            for _, script in ipairs(EncounterMontage.ScriptForMap(partMap.id).parts or {}) do
                local p = script.parse.part
                if p.number == number then
                    found = { number = number, title = p.title, comingSoon = p.comingSoon ~= nil,
                        comingSoonMark = p.comingSoon, restFree = p.restFree == true }
                end
            end
        end)
    end
    return found, number, key
end

--The part after the one this game plays, when its series has one:
--{ number, title, key } (title nil when only its part map is known), else
--nil. Its script is on this map (SeriesParts), or it has its own part map.
function Series.NextPart()
    local found, number, key = Series.FindNextPart()
    if found == nil then
        return nil
    end
    ---@cast number integer
    ---@cast key string
    --a "Coming soon" part cannot be played yet, so it is not offered. One
    --marked "at the Town Gate" still plays in the Proving Pits.
    if EncounterScript.ComingSoonLocks(found.comingSoonMark, EncounterOfTheWeekGame.IsPracticeGame()) then
        return nil
    end
    local seriesKey = key:match("^(.-)#%d+$") or key
    return { number = number, title = found.title, restFree = found.restFree == true, key = string.format("%s#%d", seriesKey, number) }
end

--At the Town Gate, the next part when it is marked "Coming soon at the Town
--Gate": not offered here until its release, but already playable in the
--Proving Pits, so the victory screen points the player there. Else nil.
--Returns { number, title } for Series.PartLabel.
function Series.NextPartPitsOnly()
    if EncounterOfTheWeekGame.IsPracticeGame() then
        return nil
    end
    local found, number = Series.FindNextPart()
    if found == nil or found.comingSoonMark == nil or found.comingSoonMark.board ~= "gate" then
        return nil
    end
    return { number = number, title = found.title }
end

--"Part 2: Lush Garden" (or "Part 2") for Series.NextPart's answer.
function Series.PartLabel(nextPart)
    if nextPart.title ~= nil then
        return UIText.T("encounter.story.part_named", { number = nextPart.number, title = nextPart.title })
    end
    return UIText.T("encounter.story.part", { number = nextPart.number })
end

--Record (key) or forget (nil) that this player goes straight on to a
--series' next part (eotw:continueSeries, read by the titlescreen).
function Series.SetContinue(key)
    local all = {}
    pcall(function()
        local parsed = dmhub.FromJson(dmhub.GetSettingValue("eotw:continueSeries"))
        if type(parsed) == "table" and parsed.success and type(parsed.result) == "table" then
            all = parsed.result
        end
    end)
    all[dmhub.loginUserid] = cond(key ~= nil, { key = key, at = os.time() }, nil)
    dmhub.SetSettingValue("eotw:continueSeries", dmhub.ToJson(all))
end

--The id the town and the City know this part's play by. A game starts with
--its own id; a party that goes straight on to the next part in the same game
--(Series.StartNextPart) gets "<gameid>-part<n>", so the City records each
--part's outcomes, Hall entry and debrief separately (all are once per id).
function Series.RunId()
    local runId = nil
    pcall(function() runId = mod:GetDocumentSnapshot(STATE_DOC_ID).data.runId end)
    if type(runId) == "string" and runId ~= "" then
        return runId
    end
    return dmhub.gameid
end

local function FindMapById(mapid)
    if type(mapid) ~= "string" or mapid == "" then
        return nil
    end
    for _,map in pairs(game.maps or {}) do
        if map.id == mapid then
            return map
        end
    end
    return nil
end

--How long the host waits for a community encounter module to install and
--its encounter map to appear in the game.
local MODULE_INSTALL_TIMEOUT_SECONDS = 120

--Host only: remember which community module this game installed, so a
--re-entry does not install it again.
local function RecordEncounterModule(moduleid)
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    if doc.data.encounterModule == moduleid then
        return
    end
    doc:BeginChange()
    doc.data.encounterModule = moduleid
    doc:CompleteChange("Encounter of the Week: encounter module", {undoable = false})
end

--A just-installed module's journal documents -- its script and the
--encounter island that holds the region and the hero start tiles -- load
--after its map does. Wait (inside a coroutine) until one is filed under the
--map, or give up after a while: a map whose encounter is an info bubble has
--none. Without this the play area reads empty on arrival (BBNAFSHD).
local MODULE_DOCUMENTS_TIMEOUT_SECONDS = 10
local function WaitForMapDocuments(mapid)
    local waited = 0
    while waited < MODULE_DOCUMENTS_TIMEOUT_SECONDS do
        --an adventure's documents are filed in its own folder, not under the
        --map: its Start of Adventure arriving is the signal instead.
        local runner = rawget(_G, "AdventureRunner")
        if runner ~= nil and runner.FindStartDocument() ~= nil then
            return
        end
        for _, doc in unhidden_pairs(dmhub.GetTable("documents") or {}) do
            if doc.typeName == "MarkdownDocument" and CustomDocument.IsDocInAccessibleRoot(doc, { [mapid] = true }) then
                if waited > 0 then
                    printf("EotW: the encounter map's documents arrived after %.1fs", waited)
                end
                return
            end
        end
        --short polls: this is on the loading screen's critical path.
        coroutine.yield(0.05)
        waited = waited + 0.05
    end
    printf("EotW: no documents arrived for the encounter map within %d seconds", MODULE_DOCUMENTS_TIMEOUT_SECONDS)
end

--Host only, inside the setup coroutine: install a community encounter's
--module into this game, on top of the official module the game was created
--from, and return its encounter map (nil on failure, which is logged). The
--map is told apart from a same-named official map by being NEW: the map ids
--present before the install are snapshotted. On a re-entry, with the module
--already installed, the id stamped by RecordEncounterMap is used instead.
--`part` picks a series part's own map when the module has one (FindPartMap).
local function EnsureEncounterModule(moduleid, mapName, part)
    part = part or 1
    local data = mod:GetDocumentSnapshot(STATE_DOC_ID).data
    if data.encounterModule == moduleid then
        local map = FindMapById(data.encounterMapId) or Series.FindPartMap(mapName, part)
        if map ~= nil then
            return map
        end
    end

    local before = {}
    for _,map in pairs(game.maps or {}) do
        before[map.id] = true
    end

    printf("EotW: installing the encounter module %s", moduleid)
    local installed = false
    local failure = nil
    --the module's info download was usually started first thing in setup
    --(EncounterOfTheWeekGame.PrefetchEncounterModuleInfo), ahead of the Hero
    --module queries that would otherwise queue in front of it.
    EncounterOfTheWeekGame.WithEncounterModuleInfo(moduleid, function(info, message)
        if info == nil then
            failure = message or "the module was not found"
            return
        end
        local ok, err = pcall(function()
            info:Install{
                success = function()
                    installed = true
                end,
                error = function(message)
                    failure = message or "the install failed"
                end,
            }
        end)
        if not ok then
            failure = tostring(err)
        end
    end)

    --the install's success can land before its maps reach game.maps, so
    --wait for the map itself, with a grace period after a success.
    --Prefer the part's own map. For a series, give it a few seconds to
    --arrive before settling for the plain-named map.
    local partMapName = Series.PartMapName(mapName, part)
    local waited = 0
    local sinceInstalled = 0
    local sincePlainMap = nil
    while waited < MODULE_INSTALL_TIMEOUT_SECONDS do
        local plainMap = nil
        local isSeries = part >= 2
        for _,map in pairs(game.maps or {}) do
            if not before[map.id] then
                if map.description == partMapName then
                    RecordEncounterModule(moduleid)
                    printf("EotW: installed %s; part %d's map is %s", moduleid, part, map.id)
                    WaitForMapDocuments(map.id)
                    return map
                end
                if map.description == mapName then
                    plainMap = map
                elseif Series.SplitPartMapName(map.description) == mapName then
                    isSeries = true
                end
            end
        end
        if plainMap ~= nil and (not isSeries or (sincePlainMap ~= nil and sincePlainMap > 3)) then
            RecordEncounterModule(moduleid)
            printf("EotW: installed %s; its encounter map is %s", moduleid, plainMap.id)
            WaitForMapDocuments(plainMap.id)
            return plainMap
        end
        if plainMap ~= nil then
            sincePlainMap = (sincePlainMap or 0) + 0.05
        end
        if failure ~= nil then
            printf("EotW: could not install the encounter module %s: %s", moduleid, tostring(failure))
            return nil
        end
        if installed then
            sinceInstalled = sinceInstalled + 0.05
            if sinceInstalled > 10 then
                --installed but no new map: the module was already in the
                --game (its maps keep their ids), so take its map by name.
                local map = Series.FindPartMap(mapName, part)
                if map ~= nil then
                    RecordEncounterModule(moduleid)
                end
                return map
            end
        end
        coroutine.yield(0.05)
        waited = waited + 0.05
    end
    printf("EotW: the encounter module %s did not install within %d seconds", moduleid, MODULE_INSTALL_TIMEOUT_SECONDS)
    return nil
end

--True when this client is already on the map an official-module encounter
--key names (lobby:EnterGame's startMap put it there). A community module's
--map only exists once the host's setup installs it, so that never counts.
local function OnRequestedEncounterMap(requested)
    if type(requested) ~= "string" or requested == "" then
        return false
    end
    local moduleid, name, part = ParseEncounterKey(requested)
    if moduleid ~= OFFICIAL_MODULE then
        return false
    end
    local map = Series.FindPartMap(name, part)
    return map ~= nil and game.currentMapId == map.id
end

--Make sure this client is on the chosen encounter map, travelling there if
--not. Runs on every member's client on arrival, BEFORE hero placement: the
--engine's own choice of map on entry (the module's lowest-ord map, or the
--map your own token stands on) is only right by luck once the module ships
--more than one. Must run inside a coroutine -- it waits for the switch to
--land so callers see the new map's floors and Start zone.
--  requested: the encounter key from the lobby record (nil/"" = not chosen).
--Resolution order for the key: requested -> the host's stamp in the state
--doc (a resume after the lobby record expired) -> the default. For a
--community encounter the host first installs its module
--(EnsureEncounterModule); everyone else finds the map by the id the host
--stamped. A series part plays on its own part map when there is one
--(FindPartMap). A key with no matching map falls back to the official
--default map; with no default either we stay put.
--Returns the encounter key now in play and its map id (nil, nil if no map
--was found).
local function EnsureOnEncounterMap(requested)
    local stampedKey, stampedId, wentOn = nil, nil, false
    pcall(function()
        local data = mod:GetDocumentSnapshot(STATE_DOC_ID).data
        stampedKey = data.encounterMap
        stampedId = data.encounterMapId
        wentOn = type(data.seriesContinue) == "table"
    end)

    local key = requested
    --a party that went on to a later part in this game (Series.StartNextPart)
    --is playing that part; the lobby record still names the first.
    if type(key) ~= "string" or key == "" or (wentOn and type(stampedKey) == "string" and stampedKey ~= "") then
        key = stampedKey
    end
    if type(key) ~= "string" or key == "" then
        key = DEFAULT_ENCOUNTER_MAP
    end
    local moduleid, name, part = ParseEncounterKey(key)

    local map = nil
    if key == stampedKey then
        map = FindMapById(stampedId)
    end
    if map == nil and moduleid ~= OFFICIAL_MODULE and IsDMOrPlayerHost() then
        map = EnsureEncounterModule(moduleid, name, part)
    end
    if map == nil then
        map = Series.FindPartMap(name, part)
    end
    if map == nil and key ~= DEFAULT_ENCOUNTER_MAP then
        printf("EotW: this game has no map for the encounter \"%s\"; falling back to \"%s\"", key, DEFAULT_ENCOUNTER_MAP)
        key = DEFAULT_ENCOUNTER_MAP
        name = DEFAULT_ENCOUNTER_MAP
        map = FindMapByName(name)
    end
    if map == nil then
        printf("EotW: this game has no map named \"%s\"; staying on the current map", name)
        return nil, nil
    end

    if game.currentMapId == map.id then
        return key, map.id
    end

    printf("EotW: travelling to the encounter map \"%s\"", tostring(map.description))
    map:Travel()

    --the animated switch syncs the map's details first, so give it a
    --generous window; a switch that never lands is logged, not fatal.
    local waited = 0
    while game.currentMapId ~= map.id and waited < 60 do
        coroutine.yield(0.03)
        waited = waited + 0.03
    end
    if game.currentMapId ~= map.id then
        printf("EotW: travel to \"%s\" did not complete; continuing on the current map", name)
        return nil, nil
    end

    --let the new map's floors and markup settle before anyone reads them.
    --The switch has already synced the map's details, so a few frames do;
    --this was 0.5s, all of it spent behind the loading screen.
    coroutine.yield(0.2)
    return key, map.id
end

--Every member, after their heroes are placed: I am in the game. Re-entry
--refreshes the timestamp, which just extends the pre-combat grace beat.
local function RecordArrival()
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    doc:BeginChange()
    doc.data.arrived = doc.data.arrived or {}
    doc.data.arrived[dmhub.loginUserid] = dmhub.serverTime
    doc:CompleteChange("Encounter of the Week: player arrived", {undoable = false})
end

--True once every expected player has arrived (and the newest arrival has had
--a moment to settle, so the last client in actually sees the Draw Steel
--banner appear rather than loading into mid-roll).
--skipSettle: true for the loading-screen reveal, which needs everyone in but not
--the 3 s settle (that holds back the encounter's start, not the view of the map).
function EncounterOfTheWeekGame.AllPlayersArrived(skipSettle)
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    local expected = doc.data.expectedUsers
    if type(expected) ~= "table" or #expected == 0 then
        return false
    end
    local arrived = doc.data.arrived
    if type(arrived) ~= "table" then
        return false
    end

    local newest = nil
    for _,userid in ipairs(expected) do
        local t = arrived[userid]
        if t == nil then
            return false
        end
        if type(t) == "number" and (newest == nil or t > newest) then
            newest = t
        end
    end

    --math.abs guards server-time rebasing, the map-script presence rule.
    --No settle while an opening stage beat waits on the party: every
    --player's loading screen is held until that beat opens (RevealReady), so
    --nobody can load into the middle of anything.
    if newest ~= nil and not skipSettle and not EncounterOfTheWeekGame.OpeningStageArriving() and math.abs(dmhub.serverTime - newest) < 3 then
        return false
    end
    return true
end

--Every client, after recording its arrival: until the whole party is in, put
--this client's entries back if they go missing -- its arrival and placed
--heroes, and on the host the expectedUsers list. Two clients writing the
--state doc at the same moment can overwrite each other (seen 2026-10-08:
--arrivals 76ms apart left only the later one; another time a member's first
--write erased the whole doc), and every loading screen then waits forever.
--A member can arrive before the host writes expectedUsers, so a member
--repairs nothing until it appears. Stops on leaving the game.
local ARRIVAL_REPAIR_SECONDS = 120
local function KeepMyArrivalRecorded()
    local userid = dmhub.loginUserid
    local gameid = dmhub.gameid
    local waited = 0
    while waited < ARRIVAL_REPAIR_SECONDS and not mod.unloaded do
        coroutine.yield(1)
        waited = waited + 1
        if dmhub.gameid ~= gameid then
            return
        end

        local data = mod:GetDocumentSnapshot(STATE_DOC_ID).data
        if type(data.expectedUsers) ~= "table" and m_myExpectedUsers ~= nil then
            printf("EotW: the expected players went missing from the shared state; recording them again")
            RecordExpectedUsers(m_myExpectedUsers)
            data = mod:GetDocumentSnapshot(STATE_DOC_ID).data
        end
        if type(data.expectedUsers) == "table" then
            if type(data.arrived) ~= "table" or data.arrived[userid] == nil then
                printf("EotW: this client's arrival went missing from the shared state; recording it again")
                RecordArrival()
            end
            if m_myPlacedHeroes ~= nil and (type(data.placedHeroes) ~= "table" or data.placedHeroes[userid] == nil) then
                printf("EotW: this client's placed heroes went missing from the shared state; recording them again")
                RecordPlacedHeroes(userid, m_myPlacedHeroes)
            end
            if EncounterOfTheWeekGame.AllPlayersArrived() then
                return
            end
        end
    end
end

--True while a narrative or montage beat is up but not yet opened: the host
--tick opens it once the whole party has arrived, applying the beat's first
--unlocks with it.
function EncounterOfTheWeekGame.OpeningStageArriving()
    local arriving = false
    pcall(function()
        local montage = rawget(_G, "EncounterMontage")
        local m = montage ~= nil and montage.GetState() or nil
        if m ~= nil and m.phase == "arriving" then
            arriving = true
        end
        local narrative = rawget(_G, "EncounterNarrative")
        local n = narrative ~= nil and narrative.GetState() or nil
        if n ~= nil and n.phase == "arriving" then
            arriving = true
        end
    end)
    return arriving
end

--Whether a held loading screen may be released: the whole party is in (its
--heroes placed) and the opening beat has opened, so what the screen reveals
--is complete -- every hero, and the features the beat unlocked -- rather
--than the host's own heroes with the rest popping in a few seconds later.
function EncounterOfTheWeekGame.RevealReady()
    return not EncounterOfTheWeekGame.OpeningStageArriving()
end

--- Start zone ---------------------------------------------------------

--Every tile of every "Start" markup zone on the current map, as placeable
--core.Loc values. Zone records store their rasterized tiles in .locs, so no
--per-tile aura queries are needed. Matches by keyword id, with the record's
--keywordName as a fallback (the same heal-by-name rule MapMarkup uses).
--
--A montage clause can open further zone types to start in ("the Start2 zone
--becomes a starting area", EncounterZones.UnlockedStartZones): their tiles
--join the result, so the confinement and its outline grow to cover them.
--Pass baseOnly = true for the Start zone alone (where heroes are placed),
--or the zone a "start only in" line chose instead of it.
--
--The encounter's own play area comes first (EncounterOfTheWeekGame.PlayArea):
--hero start tiles drawn in the encounter builder replace the Start zone, and
--a region keeps only the zone tiles inside it. That is how each part of a
--series starts in its own corner of a shared map.
local function StartZoneLocs(baseOnly)
    local map = game.currentMap
    if map == nil then
        return {}
    end

    local area = nil
    pcall(function() area = EncounterOfTheWeekGame.PlayArea() end)
    local function InRegion(x, y)
        local region = area ~= nil and area.region or nil
        return region == nil or (x >= region.x1 and x <= region.x2 and y >= region.y1 and y <= region.y2)
    end

    local startNames = { start = true }
    local result = {}
    --"the heroes start only in the Ridge zone": that zone is the start area,
    --instead of the Start zone and the builder's start tiles.
    local onlyNames = {}
    local zones = rawget(_G, "EncounterZones")
    if zones ~= nil and zones.OnlyStartZones ~= nil then
        onlyNames = zones.OnlyStartZones()
    end
    if #onlyNames > 0 then
        startNames = {}
        for _, name in ipairs(onlyNames) do
            startNames[string.lower(name)] = true
        end
    elseif area ~= nil and #area.startLocs > 0 then
        --the builder's start tiles stand in for the Start zone.
        startNames = {}
        for _, l in ipairs(area.startLocs) do
            result[#result+1] = l
        end
    end
    if not baseOnly and #onlyNames == 0 then
        if zones ~= nil and zones.UnlockedStartZones ~= nil then
            for _, name in ipairs(zones.UnlockedStartZones()) do
                startNames[string.lower(name)] = true
            end
        end
    end

    local startIds = {}
    for k,v in unhidden_pairs(dmhub.GetTable("environmentalKeywords") or {}) do
        if v.name ~= nil and startNames[string.lower(v.name)] then
            startIds[k] = true
        end
    end

    for _,floor in ipairs(map.floors or {}) do
        local zones = nil
        local floorIndex = nil
        pcall(function()
            zones = floor.markupZones
            floorIndex = floor.floorIndex
        end)
        if zones ~= nil and floorIndex ~= nil and floorIndex >= 0 then
            for _,record in pairs(zones) do
                --zone records have no category; surfaces and holes do.
                if type(record) == "table" and record.category == nil
                   and (startIds[record.keyword]
                        or (record.keywordName ~= nil and startNames[string.lower(record.keywordName)])) then
                    for _,l in ipairs(record.locs or {}) do
                        local x, y = math.floor(l.x), math.floor(l.y)
                        if InRegion(x, y) then
                            result[#result+1] = core.Loc{ x = x, y = y, floorIndex = floorIndex }
                        end
                    end
                end
            end
        end
    end
    return result
end

--The tile heroes fan out from: the Start-zone tile nearest the zone's center
--(paste placement is vacancy-aware, so one anchor serves the whole party).
--nil when the map has no Start zone; callers fall back to the camera.
local function StartZoneAnchor()
    local locs = StartZoneLocs(true)
    if #locs == 0 then
        return nil
    end
    local sx, sy = 0, 0
    for _,l in ipairs(locs) do
        sx = sx + l.x
        sy = sy + l.y
    end
    local cx, cy = sx / #locs, sy / #locs
    local best = nil
    local bestDist = nil
    for _,l in ipairs(locs) do
        local d = (l.x - cx) * (l.x - cx) + (l.y - cy) * (l.y - cy)
        if bestDist == nil or d < bestDist then
            best = l
            bestDist = d
        end
    end
    return best
end

--- lobby requests -----------------------------------------------------

--Must match the titlescreen's connection (Codex Titlescreen/EotwRoster.lua):
--the Blackbottom city, which holds the parties roster, on the server the
--titlescreen chose. Admins may pick staging there; everyone else is always on
--release. Declared there too.
local LOBBY_ID = "blackbottom"

setting{
    id = "eotw:server",
    default = "release",
    storage = "preference",
}

--Same rule as EotwRoster.UseStaging, which this mod cannot rely on being loaded:
--a --eotw-staging / --eotw-release launch flag (a debug player window
--following its parent's server) wins over the account's own choice.
local function EotwLobbyOptions()
    local staging = dmhub.isAdminAccount == true and dmhub.GetSettingValue("eotw:server") == "staging"
    for _,arg in ipairs(dmhub.commandLineArguments or {}) do
        if arg == "--eotw-staging" then
            staging = true
        elseif arg == "--eotw-release" then
            staging = false
        end
    end
    return { staging = staging, route = "city" }
end

--Send one request to the EotW lobby over a transient connection of our own
--(the titlescreen's connection closed when its screen was destroyed during
--the game switch). Requests fail immediately while the connection is still
--opening, so poll for auth first (give up after ~30s). onDone(ok, result)
--is optional; the connection is dropped either way.
--Every lobby request and the late-join watcher (EncounterPresence) share one
--connection, counted by its users: the engine hands every lobbies:Connect for
--the same city the SAME underlying connection, so one user's Disconnect would
--close it under the others. The last Release disconnects.
--  conn      the shared connection, or nil
--  users     how many users hold it
--  prewarmed a user taken ahead of time by PrewarmLobbyConnection, handed to
--            the next SendLobbyRequest so it does not wait on a cold connect
---@type {conn: LuaLobbyConnection|nil, users: integer, prewarmed: boolean}
local m_lobbyShare = { conn = nil, users = 0, prewarmed = false }

---@return LuaLobbyConnection|nil
function EncounterOfTheWeekGame.AcquireLobbyConnection()
    local lobbies = rawget(_G, "lobbies")
    if lobbies == nil then
        return nil
    end
    --a connection the engine closed for good never reconnects.
    if m_lobbyShare.conn ~= nil and m_lobbyShare.conn.status == "closed" then
        m_lobbyShare.conn:Disconnect()
        m_lobbyShare.conn = nil
    end
    if m_lobbyShare.conn == nil then
        m_lobbyShare.conn = lobbies:Connect(LOBBY_ID, EotwLobbyOptions())
        if m_lobbyShare.conn == nil then
            return nil
        end
    end
    m_lobbyShare.users = m_lobbyShare.users + 1
    return m_lobbyShare.conn
end

function EncounterOfTheWeekGame.ReleaseLobbyConnection()
    m_lobbyShare.users = math.max(0, m_lobbyShare.users - 1)
    if m_lobbyShare.users == 0 and m_lobbyShare.conn ~= nil then
        m_lobbyShare.conn:Disconnect()
        m_lobbyShare.conn = nil
    end
end

local function PrewarmLobbyConnection()
    if m_lobbyShare.prewarmed then
        return
    end
    if EncounterOfTheWeekGame.AcquireLobbyConnection() ~= nil then
        m_lobbyShare.prewarmed = true
    end
end

--Send one request to the EotW lobby over the shared connection above (the
--titlescreen's connection closed when its screen was destroyed during the
--game switch). Requests fail immediately while the connection is still
--opening, so poll for auth first (give up after ~30s). onDone(ok, result)
--is optional; this request's use of the connection ends either way.
local function SendLobbyRequest(action, args, onDone)
    local conn = nil
    if m_lobbyShare.prewarmed and m_lobbyShare.conn ~= nil then
        m_lobbyShare.prewarmed = false
        conn = m_lobbyShare.conn
    else
        conn = EncounterOfTheWeekGame.AcquireLobbyConnection()
    end
    if conn == nil then
        printf("EotW: no lobby connection; cannot send %s", tostring(action))
        return
    end

    dmhub.Coroutine(function()
        for _ = 1, 300 do
            if mod.unloaded then
                return
            end
            if conn.connected then
                break
            end
            coroutine.yield(0.1)
        end

        if not conn.connected then
            printf("EotW: lobby connection never became ready; %s not sent", tostring(action))
            EncounterOfTheWeekGame.ReleaseLobbyConnection()
            return
        end

        EotwProf("lobby connection ready; sending %s", tostring(action))
        conn:Request{
            action = action,
            args = args,
            success = function(result)
                EncounterOfTheWeekGame.ReleaseLobbyConnection()
                if onDone ~= nil then
                    onDone(true, result)
                end
            end,
            error = function(err)
                EncounterOfTheWeekGame.ReleaseLobbyConnection()
                if onDone ~= nil then
                    onDone(false, err)
                end
            end,
        }
    end)
end

--- pre-combat start-zone confinement ----------------------------------

--From arrival until the initiative queue goes live (the waiting-for-players
--stretch plus the Draw Steel roll), heroes may reposition within the Start
--zone but not leave it. Each client installs the engine's Movement
--Restriction Mode locally and outlines the zone so players can see where
--they may move. Once combat has started (host-stamped combatStarted in the
--state doc) the confinement never returns -- a resume mid- or post-combat is
--not confined.

--Seconds between the victory screen dismissing and this client leaving for
--the titlescreen: covers the screen's 0.7s fade plus the 1-3s GameDetails
--write coalescing, so the host's end-of-combat writes flush before the
--socket closes.
local EXIT_DELAY = 4

local m_restrictionInstalled = false
--- @type LuaMultiObjectReference[]|nil
local m_zoneMarker = nil
--defined with the beat machine below; see there.
local MontageStageExpected
--the map the restriction/outline were built for, and the markup-zone
--revision they were read at. The game loads on whatever map the engine picks
--first (lowest ord) and EnsureOnEncounterMap travels to the chosen map
--AFTER the 1s driver has already confined to the first map's Start zone, so
--the confinement must follow the current map or every encounter inherits
--the first map's starting area.
local m_restrictionMapId = nil
local m_restrictionZonesSeq = nil
--when a Start-zone outline that failed to draw may be tried again.
local m_zoneMarkerRetryAt = 0
local m_outcomeSeen = false
local m_exitScheduled = false
--set the moment THIS user presses Proceed on the victory/defeat screen; the
--auto-exit below never fires without it, whatever the other clients do.
local m_localProceeded = false

local function ClearStartZoneConfinement()
    if m_restrictionInstalled then
        m_restrictionInstalled = false
        pcall(function() dmhub.ClearMovementRestriction() end)
    end
    m_restrictionMapId = nil
    m_restrictionZonesSeq = nil
    for _, marker in ipairs(m_zoneMarker or {}) do
        pcall(function() marker:Destroy() end)
    end
    m_zoneMarker = nil
    GameHud.SetTooltipsSuppressed("eotw", false)
end

local function UpdateStartZoneConfinement()
    local desired = false
    if EncounterOfTheWeekGame.IsEotwGame() then
        local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
        if doc.data.combatStarted ~= true then
            local queue = dmhub.initiativeQueue
            if queue == nil or queue.hidden then
                desired = true
            end
        end
    end

    --Tooltips -- the token-drag movement tooltip and its cross-section diagram
    --above all -- are noise while players shuffle around the start zone, and
    --the phase has nothing a tooltip would explain. Silence them for exactly as
    --long as the confinement lasts. Done before the Start-zone lookup below so
    --a map with no Start zone (no confinement possible) still gets the quiet.
    --NOT while a montage or narrative stage covers the map, though: the stage
    --has tooltips of its own (the item haul, the stat chips) and no token
    --shuffle to keep quiet for.
    local stageUp = false
    if MontageStageExpected ~= nil then
        stageUp = MontageStageExpected()
    end
    GameHud.SetTooltipsSuppressed("eotw", desired and not stageUp)

    if not desired then
        ClearStartZoneConfinement()
        return
    end

    local mapid = game.currentMapId
    local zonesSeq = nil
    pcall(function() zonesSeq = dmhub.markupZonesSeq end)
    --an unlocked extra start zone changes the area too.
    pcall(function()
        local zones = rawget(_G, "EncounterZones")
        if zones ~= nil and zones.UnlockedStartZones ~= nil then
            zonesSeq = tostring(zonesSeq) .. "|" .. table.concat(zones.UnlockedStartZones(), ",")
        end
    end)
    --and so does the play area (a series' part, its region and start tiles).
    pcall(function()
        local area = EncounterOfTheWeekGame.PlayArea()
        local r = area.region
        zonesSeq = string.format("%s|p%d|%s|%d", tostring(zonesSeq), area.part,
            r ~= nil and string.format("%d,%d,%d,%d", r.x1, r.y1, r.x2, r.y2) or "-", #area.startLocs)
    end)

    if m_restrictionInstalled then
        if m_restrictionMapId == mapid and m_restrictionZonesSeq == zonesSeq
           and (m_zoneMarker ~= nil or dmhub.Time() < m_zoneMarkerRetryAt) then
            return
        end
        --the map changed under us (EnsureOnEncounterMap travelling to the
        --chosen encounter, or a resume landing elsewhere), the zones were
        --edited, or the outline failed to draw: tear down and rebuild for what
        --is now on screen.
        ClearStartZoneConfinement()
        GameHud.SetTooltipsSuppressed("eotw", true)
    end

    local locs = StartZoneLocs()
    if #locs == 0 then
        --no Start zone on this map; nothing to confine to.
        return
    end

    m_restrictionInstalled = true
    m_restrictionMapId = mapid
    m_restrictionZonesSeq = zonesSeq
    --pcall: an engine build without the Movement Restriction API degrades to
    --no confinement (the zone outline below still draws).
    --teleportBetweenAreas: when the start zones are separate areas, a hero
    --dragged onto another one hops there (older engines ignore the flag).
    pcall(function() dmhub.SetMovementRestriction{ locs = locs, teleportBetweenAreas = true } end)
    --One outline per floor: the engine draws a whole MarkLocs call on one
    --floor, so a start zone on another floor would appear on the wrong one.
    --Read the floor with loc.floor: floorIndex is only a core.Loc{} argument,
    --and reading it back gives nil.
    local markers = {}
    local ok, err = pcall(function()
        local byFloor = {}
        for _, loc in ipairs(locs) do
            local floorLocs = byFloor[loc.floor]
            if floorLocs == nil then
                floorLocs = {}
                byFloor[loc.floor] = floorLocs
            end
            floorLocs[#floorLocs + 1] = loc
        end
        for _, floorLocs in pairs(byFloor) do
            markers[#markers + 1] = dmhub.MarkLocs{
                locs = floorLocs,
                color = "#79d2a0",
                style = "dashed",
            }
        end
    end)
    --m_zoneMarker stays nil on a failure, so the next retry draws it again.
    if not ok then
        for _, marker in ipairs(markers) do
            pcall(function() marker:Destroy() end)
        end
        m_zoneMarkerRetryAt = dmhub.Time() + 10
        error(err, 0)
    end
    m_zoneMarker = markers
end

--- coming home ---------------------------------------------------------

--The encounter builder's "Victories awarded", read at award time because a script can change it mid-fight (ctx:SetVictories).
---@param live? LiveEncounter
---@return integer
local function EncounterVictories(live)
    local victories = 1
    pcall(function()
        if live == nil then
            live = dmhub.initiativeQueue:try_get("liveEncounter")
        end
        if type(live) == "table" then
            victories = tonumber(live:try_get("victories", 1)) or 1
        end
    end)
    return math.max(0, math.floor(victories))
end

--"victory" or "defeat": the outcome this client saw on the victory screen.
local m_outcomeKind = nil

--Has this game's encounter been decided (won or lost)? The game is ending
--then, so leaving it needs no "you can resume later" confirmation.
function EncounterOfTheWeekGame.OutcomeDecided()
    return m_outcomeSeen
end
local m_outcomesRecorded = false

--{charid = true}: heroes who had already won this encounter on arrival.
local function AlreadyCompletedHeroes()
    local result = {}
    pcall(function()
        local stamped = mod:GetDocumentSnapshot(STATE_DOC_ID).data.alreadyCompleted
        if type(stamped) == "table" then
            result = stamped
        end
    end)
    return result
end

--The extra Victory Challenge Mode is worth; the script validator reads it too.
EncounterOfTheWeekGame.CHALLENGE_VICTORIES = 1

--Famous Relative (complication): a hero who summons their relative earns no
--Victory from the encounter, and can't summon them again until they gain a
--Level. The summon stamps the hero with this encounter's run id; the outcome
--carries the spent charge home, since the next encounter starts from the
--town's copy of the hero (EotwRoster ApplyOutcome).
EncounterOfTheWeekGame.FAMOUS_RELATIVE_ABILITY = "b20bf63a-3bca-4c37-ac9a-b1708c89a2f3"
EncounterOfTheWeekGame.RELATIVE_FIELD = "eotwRelativeSummoned"

--Duplicate hook: stamp a hero who just summoned their famous relative.
---@param casterToken CharacterToken
---@param ability ActivatedAbility
function EncounterOfTheWeekGame.NoteRelativeSummoned(casterToken, ability)
    if not EncounterOfTheWeekGame.IsEotwGame() or casterToken == nil or casterToken.properties == nil then
        return
    end
    if ability:try_get("guid") ~= EncounterOfTheWeekGame.FAMOUS_RELATIVE_ABILITY and ability.name ~= "Summon Famous Relative" then
        return
    end
    local stamp = { runid = Series.RunId(), resourceid = ability:GetUsageLimitOptions().resourceid }
    casterToken:ModifyProperties{
        description = "Summoned famous relative",
        execute = function()
            casterToken.properties[EncounterOfTheWeekGame.RELATIVE_FIELD] = stamp
        end,
    }
    printf("EotW: %s summoned their famous relative; no Victory from this encounter", tostring(casterToken.name))
end
ActivatedAbilitySummonBehavior.RegisterDuplicateHook("eotw-famous-relative", function(casterToken, token, ability)
    EncounterOfTheWeekGame.NoteRelativeSummoned(casterToken, ability)
end)

--This hero's famous-relative stamp if they summoned the relative in THIS
--encounter (an earlier series part played in this game does not count), else nil.
---@param charid string
---@return nil|{runid: string, resourceid: string}
function EncounterOfTheWeekGame.RelativeSummoned(charid)
    local stamp = nil
    pcall(function()
        local tok = dmhub.GetCharacterById(charid)
        local s = tok ~= nil and tok.properties ~= nil and rawget(tok.properties, EncounterOfTheWeekGame.RELATIVE_FIELD) or nil
        if type(s) == "table" and s.runid == Series.RunId() then
            stamp = s
        end
    end)
    return stamp
end

--The Victories this hero's win is worth: the encounter's Victories the first
--time; in Challenge Mode one more for the challenge's first win, and in
--Deadly Mode one more again for Deadly's. A win pays every mode up to it that
--the hero has not won yet, all at once: Deadly first is worth the same as
--Normal, then Challenge, then Deadly. Nothing for a hero who has won this mode.
function EncounterOfTheWeekGame.VictoryAward(charid)
    if AlreadyCompletedHeroes()[charid] or EncounterOfTheWeekGame.RelativeSummoned(charid) ~= nil then
        return 0
    end
    local encounterVictories = EncounterVictories()
    if not EncounterOfTheWeekGame.IsChallenge() then
        return encounterVictories
    end
    local bonus = EncounterOfTheWeekGame.CHALLENGE_VICTORIES
    --what the hero's owner's town says they have won (RecordCompletedHeroes).
    local wonNormal, wonChallenge = false, false
    pcall(function()
        local data = mod:GetDocumentSnapshot(STATE_DOC_ID).data
        wonNormal = type(data.completedNormal) == "table" and data.completedNormal[charid] == true
        wonChallenge = type(data.completedChallenge) == "table" and data.completedChallenge[charid] == true
    end)
    local award = bonus
    if not wonNormal then
        award = award + encounterVictories
    end
    if EncounterOfTheWeekGame.IsDeadly() and not wonChallenge then
        award = award + bonus
    end
    return award
end

--This player's wins of encounter `key` that have not gone home yet
--(eotw:pendingOutcomes), by town hero id: { [heroid] = { challenge = bool } }.
--A party can set out again before the town has recorded the last game.
function Series.PendingWins(key)
    local result = {}
    if type(key) ~= "string" or key == "" then
        return result
    end
    pcall(function()
        local text = dmhub.GetSettingValue("eotw:pendingOutcomes")
        if type(text) ~= "string" or text == "" then
            return
        end
        --FromJson answers {success, result}, not the decoded value.
        local parsed = dmhub.FromJson(text)
        local mine = type(parsed) == "table" and parsed.success and type(parsed.result) == "table" and parsed.result[dmhub.loginUserid] or nil
        local runId = Series.RunId()
        for _, entry in pairs(type(mine) == "table" and mine or {}) do
            local o = type(entry) == "table" and entry.outcome or nil
            --this part's own outcome (saved at its victory) is not an earlier win.
            if type(o) == "table" and o.completed == true and o.encounter == key and entry.gameid ~= runId and type(entry.heroid) == "string" then
                local won = result[entry.heroid] or { challenge = false, deadly = false }
                won.challenge = won.challenge or o.challenge == true
                won.deadly = won.deadly or o.deadly == true
                result[entry.heroid] = won
            end
        end
    end)
    return result
end

--After hero placement: stamp which of MY heroes the town says already won
--this encounter (the city marks them `completed` in the party roster), so
--the host's Victory award skips them and their victory card says why. In
--Challenge Mode `completed` is the challenge, and `completedNormal` marks the
--heroes who won the normal mode (one Victory for them instead of two).
--key: the encounter being played (default: the one stamped on the game).
--checkedRunId: set by a continued series part, whose host holds the award
--until every player's answer is in (data.completionChecked).
local function RecordCompletedHeroes(heroes, key, checkedRunId)
    local placed = GetPlacedHeroes(dmhub.loginUserid)
    local completed = {}
    local completedNormal = {}
    --Deadly Mode: heroes who have won the challenge.
    local completedChallenge = {}
    local any = false
    for _, h in ipairs(heroes or {}) do
        local charid = placed["lobby:" .. tostring(h.id)]
        if h.completed == true and charid ~= nil then
            completed[charid] = true
            any = true
        end
        if h.completedNormal == true and charid ~= nil then
            completedNormal[charid] = true
            any = true
        end
        if h.completedChallenge == true and charid ~= nil then
            completedChallenge[charid] = true
            any = true
        end
    end
    --wins still waiting on this machine to go home: the town does not know
    --them yet, so it could not have marked them.
    if key == nil then
        pcall(function() key = mod:GetDocumentSnapshot(STATE_DOC_ID).data.encounterMap end)
    end
    local pending = Series.PendingWins(key)
    local challenge = EncounterOfTheWeekGame.IsChallenge()
    local deadly = EncounterOfTheWeekGame.IsDeadly()
    for placedKey, charid in pairs(placed) do
        local won = pending[string.match(placedKey, "^lobby:(.+)$") or ""]
        if won ~= nil then
            printf("EotW: a win of %s is still waiting to go home; its hero is not paid again", tostring(key))
            any = true
            if not challenge or (deadly and won.deadly) or (not deadly and won.challenge) then
                completed[charid] = true
            end
            if challenge then
                completedNormal[charid] = true
            end
            --a Deadly win completes the challenge too.
            if deadly and (won.challenge or won.deadly) then
                completedChallenge[charid] = true
            end
        end
    end
    if not any and checkedRunId == nil then
        return
    end
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    doc:BeginChange()
    if checkedRunId ~= nil then
        doc.data.completionChecked = doc.data.completionChecked or {}
        doc.data.completionChecked[dmhub.loginUserid] = checkedRunId
    end
    doc.data.alreadyCompleted = doc.data.alreadyCompleted or {}
    for charid in pairs(completed) do
        doc.data.alreadyCompleted[charid] = true
    end
    if next(completedNormal) ~= nil then
        doc.data.completedNormal = doc.data.completedNormal or {}
        for charid in pairs(completedNormal) do
            doc.data.completedNormal[charid] = true
        end
    end
    if next(completedChallenge) ~= nil then
        doc.data.completedChallenge = doc.data.completedChallenge or {}
        for charid in pairs(completedChallenge) do
            doc.data.completedChallenge[charid] = true
        end
    end
    doc:CompleteChange("Encounter of the Week: heroes who already won", {undoable = false})
end

--Host, while the victory screen is up: award the encounter's Victory the
--way the Director's Award button would, once the cards have had time to
--fade in (or at once, `now`, when someone is already pressing Proceed).
--Dead heroes get nothing; heroes who won this encounter before get
--"Already Completed" on their card instead.
local VICTORY_AWARD_DELAY = 3
local m_victorySeenAt = nil
--defined with the play clock below (it needs the encounter key and the
--host's play time); see "the Hall of Heroes".
local RecordHallOfHeroes
local function AutoAwardVictories(live, now)
    if live:try_get("victoriesAwarded", false) then
        return
    end
    --the Proving Pits award nothing that lasts.
    if EncounterOfTheWeekGame.IsPracticeGame() then
        return
    end
    if m_victorySeenAt == nil then
        m_victorySeenAt = dmhub.serverTime
    end
    local waited = math.abs(dmhub.serverTime - m_victorySeenAt)
    if not now and waited < VICTORY_AWARD_DELAY then
        return
    end
    --a continued series part: wait a little for players whose "already won
    --this part" answer has not come back, or they would be paid again.
    if not now and waited < Series.COMPLETION_CHECK_HOLD and Series.AwaitingCompletionChecks() then
        return
    end
    local completed = AlreadyCompletedHeroes()
    local exemptions = {}
    --Challenge Mode: each hero's own count (1 or 2; see VictoryAward).
    local amounts = {}
    for _, token in ipairs(live:GetBattleHeroTokens()) do
        local props = token.properties
        if props == nil or props:IsDead() then
            exemptions[token.charid] = ""
        elseif completed[token.charid] then
            exemptions[token.charid] = UIText.T("encounter.victory.already_completed")
        elseif EncounterOfTheWeekGame.RelativeSummoned(token.charid) ~= nil then
            exemptions[token.charid] = UIText.T("encounter.victory.famous_relative")
        else
            amounts[token.charid] = EncounterOfTheWeekGame.VictoryAward(token.charid)
        end
    end
    printf("EotW: awarding Victories to the heroes%s", cond(EncounterOfTheWeekGame.IsChallenge(), " (Challenge Mode)", ""))
    --elevated: the award writes every player's heroes, and the host is a
    --player in an EotW game.
    ElevateToHostPermissions()
    local ok, err = pcall(DSVictoryScreen.AwardVictories, live, EncounterVictories(live), exemptions, amounts)
    DropHostPermissions()
    if not ok then
        printf("EotW: the Victory award failed: %s", tostring(err))
        return
    end
    --the victory screen is complete now (award included): enter it in the
    --town's Hall of Heroes while combat is still live.
    local hallOk, hallErr = pcall(RecordHallOfHeroes, live)
    if not hallOk then
        printf("EotW: could not record the Hall of Heroes entry: %s", tostring(hallErr))
    end
end

--- treasure: what the heroes carry home ----------------------------------
--Consumables stay in the encounter; every other item a hero GAINED here
--(a montage reward, a chest on the map) goes home with them. "Gained" is
--measured against a snapshot of every hero's items the host takes once all
--players have arrived, before the first beat (state doc arrivalItems).

--Every item a creature holds, inventory and equipment slots together:
--{ [itemid] = count }.
local function ItemCounts(props)
    local counts = {}
    pcall(function()
        for itemid, entry in pairs(props:try_get("inventory", {})) do
            local q = type(entry) == "table" and tonumber(entry.quantity) or 0
            if q ~= nil and q > 0 then
                counts[itemid] = (counts[itemid] or 0) + q
            end
        end
    end)
    pcall(function()
        for itemid, q in pairs(props:GetEquipmentInAllSlots()) do
            counts[itemid] = (counts[itemid] or 0) + q
        end
    end)
    return counts
end

--Host, once: what every hero on the map carries at the start. Each record
--carries `_snapshot` so an empty inventory still reads back as a record (a
--hero with NO record -- a late arrival -- is never credited with treasure,
--or their whole pack would be counted as gained).
local function EnsureArrivalItems()
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    if doc.data.arrivalItems ~= nil then
        return
    end
    local snapshot = {}
    for _, token in ipairs(dmhub.allTokens) do
        local isHero = false
        pcall(function() isHero = token.valid and token.properties ~= nil and token.properties:IsHero() end)
        if isHero then
            local counts = ItemCounts(token.properties)
            counts._snapshot = 1
            snapshot[token.charid] = counts
        end
    end
    doc:BeginChange()
    doc.data.arrivalItems = snapshot
    doc:CompleteChange("Encounter of the Week: items on arrival", {undoable = false})
end

EncounterOfTheWeekGame.EnsureArrivalItems = EnsureArrivalItems

--- the end-of-combat sweep ---------------------------------------------------
--User direction 2026-11-23 (survey: Dazed, Slowed, Snared, Wet and bleeding
--carried into the next part of a series): when an EotW fight ends, every
--condition and every combat-length ongoing effect comes off every creature.
--Kept: effects that last until a respite, effects a hero brought from town
--(the arrival record below), and effects with their own end-of-encounter
--trigger (Doomed: the hero dies then), which are left for that trigger.
--Fields, not locals: this file is at Lua's 200-local limit.

--Host, once per game: the ongoing effects each hero arrived with,
--arrivalEffects[charid] = { [effectid] = true }.
function EncounterOfTheWeekGame.EnsureArrivalEffects()
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    if doc.data.arrivalEffects ~= nil then
        return
    end
    local snapshot = {}
    for _, token in ipairs(dmhub.allTokens) do
        pcall(function()
            if token.valid and token.properties ~= nil and token.properties:IsHero() then
                --_snapshot keeps the table non-empty, as in arrivalItems.
                local ids = { _snapshot = true }
                for _, inst in ipairs(token.properties:try_get("ongoingEffects", {})) do
                    ids[inst.ongoingEffectid] = true
                end
                snapshot[token.charid] = ids
            end
        end)
    end
    doc:BeginChange()
    doc.data.arrivalEffects = snapshot
    doc:CompleteChange("Encounter of the Week: effects on arrival", {undoable = false})
end

--Whether an ongoing effect is one the sweep keeps, whoever has it: it lasts
--until a respite, or it acts at the end of the encounter itself.
function EncounterOfTheWeekGame.SweepKeepsEffect(inst)
    if inst.removeOnShortRest or inst.removeOnLongRest then
        return true
    end
    local keep = false
    pcall(function()
        local def = GetTableCached("characterOngoingEffects")[inst.ongoingEffectid]
        for _, modifier in ipairs(def:try_get("modifiers", {})) do
            local trigger = modifier:try_get("triggeredAbility")
            if trigger ~= nil and trigger:try_get("trigger") == "endcombat" then
                keep = true
            end
        end
    end)
    return keep
end

--Host, when a fight ends. A hero with an arrival record also sheds effects
--with no duration (Wet) they did not bring; a creature without one
--(monsters, allies, a hero who joined late) keeps those, since a monster's
--own no-duration effects can be part of its stat block.
function EncounterOfTheWeekGame.SweepCombatEffects()
    local arrival = mod:GetDocumentSnapshot(STATE_DOC_ID).data.arrivalEffects
    if type(arrival) ~= "table" then
        arrival = {}
    end
    ElevateToHostPermissions()
    for _, token in ipairs(dmhub.allTokens) do
        local ok, err = pcall(function()
            if not token.valid or token.properties == nil then
                return
            end
            local props = token.properties
            local brought = arrival[token.charid]
            props:RemoveMatchingCondition(function() return true end)
            props:RemoveMatchingOngoingEffects(function(inst)
                if EncounterOfTheWeekGame.SweepKeepsEffect(inst) then
                    return false
                end
                local timed = inst.removeOnSave or inst.removeOnEoE or inst.removeOnEoEOrDying
                    or inst.removeAtNextTurnEnd ~= false or inst.removeAtRoundEnd ~= false
                    or inst:try_get("duration") ~= nil
                if timed then
                    return true
                end
                return type(brought) == "table" and not brought[inst.ongoingEffectid]
            end)
        end)
        if not ok then
            printf("EotW: end-of-combat sweep failed for %s: %s", tostring(token.charid), tostring(err))
        end
    end
    DropHostPermissions()
    printf("EotW: the fight is over; conditions and combat effects cleared")
end

--The treasure a hero gained in this game: non-consumable items they hold
--now beyond what they arrived with, { { itemid, name, quantity }, ... }
--sorted by name. Empty for a hero with no arrival record.
function EncounterOfTheWeekGame.TreasureGained(token)
    local result = {}
    if token == nil or not token.valid or token.properties == nil then
        return result
    end
    local arrival = nil
    pcall(function()
        local all = mod:GetDocumentSnapshot(STATE_DOC_ID).data.arrivalItems
        if type(all) == "table" then
            arrival = all[token.charid]
        end
    end)
    if type(arrival) ~= "table" then
        return result
    end
    local gear = dmhub.GetTable("tbl_Gear") or {}
    for itemid, count in pairs(ItemCounts(token.properties)) do
        local gained = count - (tonumber(arrival[itemid]) or 0)
        local item = gear[itemid]
        if gained > 0 and item ~= nil and not EquipmentCategory.IsConsumable(item) then
            result[#result + 1] = { itemid = itemid, name = item.name, quantity = gained }
        end
    end
    table.sort(result, function(a, b) return a.name < b.name end)
    return result
end

--- auto-equip: treasure found is put on while there is room ----------------
--User direction 2026-10-19: a hero who gains an equippable treasure (a
--montage reward, a delve or map chest, a hand-over) wears it at once when
--they have a free slot, by the EotW hero sheet's rules (EotwHeroSheet.
--EquipSlot: trinket slots, the leveled-treasure cap). Watching the items
--rather than hooking each grant catches every way an item can arrive.
--
--State doc autoEquip[charid][itemid] = how many gained units were already
--handled (equipped, or found no room), so an item the player takes off
--is never put back on, and a full hero does not equip it later out of the
--blue. Host only, every script tick once the arrival snapshot exists.
local function AutoEquipTreasure()
    local sheet = rawget(_G, "EotwHeroSheet")
    if sheet == nil or sheet.EquipInPlace == nil then
        return
    end
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    local arrivalAll = doc.data.arrivalItems
    if type(arrivalAll) ~= "table" then
        return
    end
    local handledAll = type(doc.data.autoEquip) == "table" and doc.data.autoEquip or {}
    local gear = dmhub.GetTable("tbl_Gear") or {}
    local updates = {}

    for _, token in ipairs(dmhub.allTokens) do
        local arrival = token.valid and arrivalAll[token.charid] or nil
        local isHero = false
        pcall(function() isHero = token.properties ~= nil and token.properties:IsHero() end)
        if isHero and type(arrival) == "table" then
            local handled = type(handledAll[token.charid]) == "table" and handledAll[token.charid] or {}
            local changes = nil
            for itemid, count in pairs(ItemCounts(token.properties)) do
                local item = gear[itemid]
                local gained = count - (tonumber(arrival[itemid]) or 0)
                local done = tonumber(handled[itemid]) or 0
                if item ~= nil and EquipmentCategory.IsEquippable(item) then
                    if gained < done then
                        --handed away or lost: a later gain is a new find.
                        changes = changes or {}
                        changes[itemid] = math.max(0, gained)
                    elseif gained > done then
                        local equipped = {}
                        ElevateToHostPermissions()
                        local ok, err = pcall(function()
                            token:ModifyProperties{
                                description = "Equip treasure",
                                undoable = false,
                                execute = function()
                                    for _ = done + 1, gained do
                                        local slot = sheet.EquipInPlace(token, itemid)
                                        if slot ~= nil then
                                            equipped[#equipped + 1] = slot
                                        end
                                    end
                                end,
                            }
                        end)
                        DropHostPermissions()
                        if not ok then
                            printf("EotW: auto-equip of %s on %s failed: %s", tostring(item.name), tostring(token.name), tostring(err))
                        elseif #equipped > 0 then
                            printf("EotW: %s equips %s (%s)", tostring(token.name), tostring(item.name), table.concat(equipped, ", "))
                        end
                        changes = changes or {}
                        changes[itemid] = gained
                    end
                end
            end
            if changes ~= nil then
                updates[token.charid] = changes
            end
        end
    end

    if next(updates) == nil then
        return
    end
    doc:BeginChange()
    doc.data.autoEquip = doc.data.autoEquip or {}
    for charid, changes in pairs(updates) do
        doc.data.autoEquip[charid] = doc.data.autoEquip[charid] or {}
        for itemid, n in pairs(changes) do
            doc.data.autoEquip[charid][itemid] = n
        end
    end
    doc:CompleteChange("Encounter of the Week: treasure equipped", {undoable = false})
end

EncounterOfTheWeekGame.AutoEquipTreasure = AutoEquipTreasure

--"Bastion Belt" / "Bastion Belt x2, Ward Token".
local function DescribeTreasure(list)
    local parts = {}
    for _, t in ipairs(list) do
        parts[#parts + 1] = cond(t.quantity > 1, string.format("%s x%d", t.name, t.quantity), t.name)
    end
    return table.concat(parts, ", ")
end

--The victory card names the treasure each living hero is taking home.
pcall(function()
    --no IsEotwGame() gate: without the arrival snapshot (taken only by an EotW
    --host or the dev drivers) there is no treasure to name.
    DSVictoryScreen.RegisterHeroCardNote("eotw-treasure", function(live, token)
        if token == nil or token.properties == nil then
            return nil
        end
        local outcome = nil
        pcall(function() outcome = live:GetAwardedOutcome() end)
        if outcome ~= "victory" or token.properties:IsDead() then
            return nil
        end
        --practice: nothing found here goes home (see "eotw-practice").
        if EncounterOfTheWeekGame.IsPracticeGame() then
            return nil
        end
        local treasure = EncounterOfTheWeekGame.TreasureGained(token)
        if #treasure == 0 then
            return nil
        end
        return UIText.T("encounter.victory.treasure_note", { treasure = DescribeTreasure(treasure) })
    end)
end)

--A hero who died says what that means for them, unless it is Death (their
--card already shows them dead). Nothing in the Proving Pits.
pcall(function()
    DSVictoryScreen.RegisterHeroCardNote("eotw-consequence", function(live, token)
        if token == nil or token.properties == nil or not EncounterOfTheWeekGame.IsEotwGame()
            or EncounterOfTheWeekGame.IsPracticeGame() then
            return nil
        end
        local dead = false
        pcall(function() dead = token.properties:IsDead() end)
        if not dead then
            return nil
        end
        local consequence = EncounterOfTheWeekGame.Consequence()
        if consequence == "retreat" then
            return UIText.T("encounter.victory.retreat_note")
        elseif consequence == "lost" then
            return UIText.T("encounter.victory.lost_note")
        end
        return nil
    end)
end)

--In the Proving Pits every hero's card says why nothing was awarded.
pcall(function()
    DSVictoryScreen.RegisterHeroCardNote("eotw-practice", function(live, token)
        if not EncounterOfTheWeekGame.IsPracticeGame() then
            return nil
        end
        return UIText.T("encounter.victory.practice_note")
    end)
end)

--The framed notice under the victory screen for a series' next part: a
--title and a line of explanation, without a button.
function Series.NoticePanel(title, body)
    return gui.Panel{
        width = 640,
        height = "auto",
        flow = "vertical",
        halign = "center",
        pad = 16,
        borderBox = true,
        bgimage = "panels/square.png",
        bgcolor = "#120f0bdd",
        border = 1,
        borderColor = "#d9b56a",
        cornerRadius = 8,
        gui.Label{
            text = title,
            fontSize = 26,
            bold = true,
            color = "#ffd66b",
            width = "100%",
            height = "auto",
            textAlignment = "center",
        },
        gui.Label{
            text = body,
            fontSize = 16,
            color = "#efe4cc",
            width = "100%",
            height = "auto",
            tmargin = 4,
            textAlignment = "center",
            textWrap = true,
        },
    }
end

--A won series part invites the party straight on to the next one. When it
--plays on this map the party stays in this game, and the HOST chooses for
--everyone (Series.ChooseContinue): the other players see who decides and no
--button. Otherwise each player's choice goes to the town (Series.SetContinue),
--where the part stays open only until their next respite (the inn warns too).
--The button presses Proceed, and the story screen offers the same choice.
pcall(function()
    DSVictoryScreen.RegisterFooterPanel("eotw-series-next", function(outcome, pressProceed)
        if outcome ~= "victory" or not EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestPlayer() then
            return nil
        end
        local nextPart = Series.NextPart()
        if nextPart == nil then
            --the next part is not out at the Town Gate yet: say where it
            --can be played meanwhile, instead of saying nothing.
            local pitsPart = Series.NextPartPitsOnly()
            if pitsPart ~= nil then
                return Series.NoticePanel(
                    UIText.T("encounter.series_next.gate_soon_title", { part = Series.PartLabel(pitsPart) }),
                    UIText.T("encounter.series_next.gate_soon_body", { part = Series.PartLabel(pitsPart) }))
            end
            return nil
        end
        local here = Series.ContinuesHere(nextPart)
        local label = Series.PartLabel(nextPart)
        local chosen = false
        --in this game only the host decides.
        local decides = not here or IsDMOrPlayerHost()
        local body = UIText.T(cond(nextPart.restFree, "encounter.series_next.body_rest_free", "encounter.series_next.body"))
        if here then
            body = cond(decides, UIText.T("encounter.series_next.body_here"),
                UIText.T("encounter.series_next.body_member", { host = Series.HostName() }))
        end
        return gui.Panel{
            width = 640,
            height = "auto",
            flow = "vertical",
            halign = "center",
            pad = 16,
            borderBox = true,
            bgimage = "panels/square.png",
            bgcolor = "#120f0bdd",
            border = 1,
            borderColor = "#d9b56a",
            cornerRadius = 8,
            gui.Label{
                text = UIText.T(cond(here, "encounter.series_next.title_here", "encounter.series_next.title"), { part = label }),
                fontSize = 26,
                bold = true,
                color = "#ffd66b",
                width = "100%",
                height = "auto",
                textAlignment = "center",
            },
            gui.Label{
                text = body,
                fontSize = 16,
                color = "#efe4cc",
                width = "100%",
                height = "auto",
                tmargin = 4,
                textAlignment = "center",
                textWrap = true,
            },
            gui.Button{
                classes = {"sizeM", cond(decides, nil, "collapsed")},
                text = UIText.T("encounter.series_next.button", { part = label }),
                width = 320,
                height = 44,
                halign = "center",
                tmargin = 10,
                click = function(element)
                    if chosen then
                        return
                    end
                    chosen = true
                    audio.FireSoundEvent("Mouse.Click")
                    if here then
                        Series.ChooseContinue(nextPart.key)
                    else
                        Series.SetContinue(nextPart.key)
                    end
                    pressProceed()
                end,
            },
        }
    end)
end)

--A surviving hero's wounds, to carry home (Downtime: nothing heals on the
--way back to town; a respite at the Blue Fish Inn does). Stamina lost and
--Recoveries spent, as the town applies them: absolute values, since this
--copy started the encounter from the town's working copy.
local function HeroWounds(tok)
    local wounds = nil
    pcall(function()
        local props = tok.properties
        local id = CharacterResource.recoveryResourceId
        --the town's copy has no Growth Potion: count the damage as it stands once
        --such effects end (the end-of-fight sweep may not have run yet).
        local okDamage, damage = pcall(props.DamageTakenAfterStaminaFloorEffects, props)
        if not okDamage then
            printf("EotW: could not settle Growth-style Stamina for the town: %s", tostring(damage))
            damage = props.damage_taken
        end
        wounds = {
            damage = math.max(0, math.floor(tonumber(damage) or 0)),
            recoveriesUsed = math.max(0, math.floor(tonumber(props:GetResourceUsage(id, "long")) or 0)),
        }
    end)
    return wounds
end

--What only this game saw about a hero's death, for the City to decide whether
--they can be awakened (Hakaan, Revenant, Vampire, or the Back From the Grave
--title rise 12 hours later; fire ends a Revenant; a doomed Hakaan never returns).
--A field, not a local: this file is at Lua's 200-local limit.
function EncounterOfTheWeekGame.DeathFacts(tok)
    --the Back From the Grave title and the Hakaan's Doomed effect (compendium ids).
    local BACK_FROM_THE_GRAVE_TITLE = "a19d104d-985d-4160-9ab2-b5885e0711bb"
    local DOOMED_EFFECT = "e8cdab8b-7417-4ed8-957c-3ddf027dc425"
    local facts = { diedAt = math.floor(dmhub.serverTimeMilliseconds) }
    pcall(function()
        local props = tok.properties
        facts.killedByFire = props:try_get("killingDamageType", "") == "fire"
        facts.undyingTitle = props:GetTitles()[BACK_FROM_THE_GRAVE_TITLE] == true
        for _, effect in ipairs(props:ActiveOngoingEffects()) do
            if effect.ongoingEffectid == DOOMED_EFFECT then
                facts.doomed = true
            end
        end
    end)
    return facts
end

--The id of this fight's match replay (EncounterReplay stamps it in the state
--document when it starts recording), or nil. The town links to /r/<id> from
--the Hall of Heroes and the Guild's Past Encounters while it is kept.
--- @return string|nil
function EncounterOfTheWeekGame.MatchReplayId()
    local id = nil
    pcall(function()
        local replay = mod:GetDocumentSnapshot(STATE_DOC_ID).data.replay
        if type(replay) == "table" and type(replay.id) == "string" and not replay.failed then
            id = replay.id
        end
    end)
    return id
end

--What this decided encounter means for each of a player's town heroes:
--{ { heroid, outcome }, ... } (heroid = the town roster id), for the town to
--apply once the player is home (see eotw:pendingOutcomes). `result` is
--"victory" or "defeat". A hero who is fully dead (not merely dying) at the
--end meets the encounter's consequence (EncounterOfTheWeekGame.Consequence),
--at a victory or a defeat: Death buries them (outcome.died); Lost buries them
--for good (outcome.died + outcome.lost); Retreat sends them home at full
--Stamina and Recoveries with nothing else (outcome.retreated). A survivor of a
--victory takes the Victory home (0 if they had won it before); every
--survivor, of a victory or a defeat, takes their wounds home
--(outcome.wounds). The player's own client sends these home; for a
--player who was away at the end, the host offers them through the city
--(OfferAbsentOutcomes).
local function OutcomesFor(userid, encounter, result)
    local completed = AlreadyCompletedHeroes()
    --heroes who fell in an earlier part played in this game were buried then.
    local buried = {}
    pcall(function() buried = mod:GetDocumentSnapshot(STATE_DOC_ID).data.buriedHeroes or {} end)
    local entries = {}
    for key, charid in pairs(GetPlacedHeroes(userid)) do
        if buried[charid] then
            goto continue
        end
        --town heroes travel as "lobby:<heroid>" (see PlaceMyHeroes).
        local heroid = string.match(key, "^lobby:(.+)$")
        --a dead hero is usually despawned into a corpse by the Hero Death
        --rule; GetCharacterById still finds the despawned token.
        local tok = heroid ~= nil and dmhub.GetCharacterById(charid) or nil
        local before = #entries
        local alive, dead = false, false
        pcall(function()
            if tok ~= nil and tok.properties ~= nil then
                dead = tok.properties:IsDead()
                alive = not dead
            end
        end)
        local consequence = dead and EncounterOfTheWeekGame.Consequence() or nil
        if consequence == "retreat" then
            printf("EotW: %s fell in %s and retreats to town", tostring(tok ~= nil and tok.name or heroid), tostring(encounter))
            --no Victory, no treasure; healed in town: no damage, no Recoveries spent.
            entries[#entries + 1] = {
                heroid = heroid,
                outcome = { encounter = encounter, result = result, retreated = true, wounds = { damage = 0, recoveriesUsed = 0 } },
            }
        elseif dead then
            printf("EotW: %s fell in %s (%s)", tostring(tok ~= nil and tok.name or heroid), tostring(encounter), tostring(consequence))
            local outcome = {
                encounter = encounter,
                result = result,
                died = true,
                --the mode rides along: a project siege credits the player's
                --win by it even when this hero fell winning.
                challenge = cond(EncounterOfTheWeekGame.IsChallenge(), true, nil),
                deadly = cond(EncounterOfTheWeekGame.IsDeadly(), true, nil),
                --Lost: the City digs a grave nothing can raise them from.
                lost = cond(consequence == "lost", true, nil),
            }
            for key, value in pairs(EncounterOfTheWeekGame.DeathFacts(tok)) do
                outcome[key] = value
            end
            entries[#entries + 1] = { heroid = heroid, outcome = outcome }
        elseif alive and result == "victory" then
            local outcome = {
                encounter = encounter,
                result = "victory",
                victories = cond(completed[charid], 0, EncounterOfTheWeekGame.VictoryAward(charid)),
                completed = true,
            }
            --a Challenge Mode win completes the challenge too (the City
            --records both, so the hero earns neither again).
            if EncounterOfTheWeekGame.IsChallenge() then
                outcome.challenge = true
            end
            --a Deadly Mode win completes Deadly, the challenge and the encounter.
            if EncounterOfTheWeekGame.IsDeadly() then
                outcome.deadly = true
            end
            --the non-consumable treasure the hero won here travels home with
            --the outcome; the town adds it to their pack (EotwRoster).
            local treasure = EncounterOfTheWeekGame.TreasureGained(tok)
            if #treasure > 0 then
                outcome.treasures = treasure
                printf("EotW: %s takes home %s", tostring(tok ~= nil and tok.name or heroid), DescribeTreasure(treasure))
            end
            outcome.wounds = HeroWounds(tok)
            entries[#entries + 1] = { heroid = heroid, outcome = outcome }
        elseif alive then
            --a defeat's survivors bring nothing but their wounds home.
            entries[#entries + 1] = {
                heroid = heroid,
                outcome = { encounter = encounter, result = result, wounds = HeroWounds(tok) },
            }
        end
        --Secret Twin: the assassin came for this hero here, so the town
        --clears their mark (EotwRoster ApplyOutcome).
        local montage = rawget(_G, "EncounterMontage")
        if #entries > before and montage ~= nil and montage.AssassinSent(charid) then
            entries[#entries].outcome.assassinMet = true
        end
        --Famous Relative summoned here: the town spends the charge on its copy.
        local relative = EncounterOfTheWeekGame.RelativeSummoned(charid)
        if #entries > before and relative ~= nil then
            entries[#entries].outcome.relativeSummoned = relative.resourceid
        end
        ::continue::
    end
    local replay = EncounterOfTheWeekGame.MatchReplayId()
    if replay ~= nil then
        for _, e in ipairs(entries) do
            e.outcome.replay = replay
        end
    end
    return entries
end

--The encounter key this game plays, or nil (logged) when none was stamped.
local function RecordedEncounter()
    --an adventure has no town to tell.
    if EncounterOfTheWeekGame.IsAdventureGame() then
        return nil
    end
    local encounter = nil
    pcall(function() encounter = mod:GetDocumentSnapshot(STATE_DOC_ID).data.encounterMap end)
    if type(encounter) ~= "string" or encounter == "" then
        printf("EotW: no encounter name recorded; the town will not hear of this outcome")
        return nil
    end
    return encounter
end

--Note this client's heroes' outcomes (`result` "victory" or "defeat") for
--the town. Once per game.
local function RecordPendingOutcomes(result)
    if m_outcomesRecorded then
        return
    end
    m_outcomesRecorded = true

    --a Proving Pits game sends nothing home, not even a death: the debrief
    --replaces it.
    if EncounterOfTheWeekGame.IsPracticeGame() then
        return
    end

    local encounter = RecordedEncounter()
    if encounter == nil then
        return
    end

    local runId = Series.RunId()
    local entries = {}
    for _, e in ipairs(OutcomesFor(dmhub.loginUserid, encounter, result)) do
        entries[#entries + 1] = {
            gameid = runId,
            heroid = e.heroid,
            stage = "new",
            outcome = e.outcome,
        }
    end
    if #entries == 0 then
        return
    end

    local all = {}
    local text = dmhub.GetSettingValue("eotw:pendingOutcomes")
    if type(text) == "string" and text ~= "" then
        --FromJson answers {success, result}, not the decoded value.
        local parsed = dmhub.FromJson(text)
        if type(parsed) == "table" and parsed.success and type(parsed.result) == "table" then
            all = parsed.result
        end
    end
    local mine = all[dmhub.loginUserid]
    if type(mine) ~= "table" then
        mine = {}
        all[dmhub.loginUserid] = mine
    end
    for _, entry in ipairs(entries) do
        --an earlier part of this game that is still waiting to go home took
        --the hero's wounds then; this part's are the ones they come home with.
        if runId ~= dmhub.gameid then
            for _, older in pairs(mine) do
                if type(older) == "table" and older.heroid == entry.heroid and type(older.outcome) == "table"
                    and older.gameid ~= runId
                    and (older.gameid == dmhub.gameid or string.sub(tostring(older.gameid), 1, #dmhub.gameid + 5) == dmhub.gameid .. "-part") then
                    older.outcome.wounds = nil
                end
            end
        end
        mine[entry.gameid .. "|" .. entry.heroid] = entry
    end
    dmhub.SetSettingValue("eotw:pendingOutcomes", dmhub.ToJson(all))
    printf("EotW: %d hero outcome(s) saved for the town", #entries)
end

--Host, at a victory or defeat: players who left without abandoning are not
--here to send their heroes' outcomes home (Victories, and burial for the
--dead), so leave them with the city as offers; each player accepts or
--ignores them in town ("While You Were Away"), and an ignored death buries
--no one. A player who abandoned gets nothing (user decision 2026-10-09).
local m_absentOffered = false
local function OfferAbsentOutcomes(result)
    if m_absentOffered or not IsDMOrPlayerHost() or EncounterOfTheWeekGame.IsPracticeGame() then
        return
    end
    m_absentOffered = true
    local presence = rawget(_G, "EncounterPresence")
    if presence == nil then
        return
    end
    local encounter = RecordedEncounter()
    if encounter == nil then
        return
    end
    for userid, rec in pairs(presence.GetData().away or {}) do
        if type(rec) == "table" and not rec.abandoned and not presence.HasAbandoned(userid) then
            local entries = OutcomesFor(userid, encounter, result)
            if #entries > 0 then
                SendLobbyRequest("offer-outcomes", { userid = userid, gameid = Series.RunId(), entries = entries }, function(ok, result)
                    if ok then
                        printf("EotW: left %d hero result(s) with the city for %s, who was away", #entries, tostring(userid))
                    else
                        printf("EotW: could not leave results for %s: %s", tostring(userid), tostring(result))
                    end
                end)
            end
        end
    end
end

--After a Proving Pits game, ask the town to have this player debrief it
--(eotw:pendingDebrief). Victory or defeat alike; a later game replaces it.
local function RecordPendingDebrief(outcome)
    if not EncounterOfTheWeekGame.IsPracticeGame() then
        return
    end
    local encounter = nil
    pcall(function() encounter = mod:GetDocumentSnapshot(STATE_DOC_ID).data.encounterMap end)
    if type(encounter) ~= "string" or encounter == "" then
        return
    end
    local all = {}
    local text = dmhub.GetSettingValue("eotw:pendingDebrief")
    if type(text) == "string" and text ~= "" then
        --FromJson answers {success, result}, not the decoded value.
        local parsed = dmhub.FromJson(text)
        if type(parsed) == "table" and parsed.success and type(parsed.result) == "table" then
            all = parsed.result
        end
    end
    all[dmhub.loginUserid] = {
        gameid = Series.RunId(),
        encounter = encounter,
        result = outcome or "",
        --a won challenge is recorded under its own key too, which opens
        --this encounter's Deadly Mode in the Proving Pits.
        challenge = EncounterOfTheWeekGame.IsChallenge(),
    }
    dmhub.SetSettingValue("eotw:pendingDebrief", dmhub.ToJson(all))
    printf("EotW: Proving Pits debrief of %s waiting for the town", encounter)
end

--- the beta survey -------------------------------------------------------
--While EotW is in beta, every finished game (won, lost or abandoned) of at
--least SURVEY_MIN_SECONDS leaves eotw:pendingSurvey, and back in town the
--player is invited to a short survey they can answer or decline (the town's
--ShowSurveyDialog; the city keeps both). Set EOTW_BETA_SURVEY false to stop
--inviting when EotW leaves beta.
local EOTW_BETA_SURVEY = true
local SURVEY_MIN_SECONDS = 10 * 60

--Play clock: seconds spent in this game on this machine, banked into
--eotw:playtime so a resumed game keeps counting from where it left off.
local m_playClockAt = nil
local m_playUnbanked = 0
local PLAYTIME_BANK_SECONDS = 30
local PLAYTIME_KEEP_SECONDS = 30 * 24 * 60 * 60

local function ReadPlaytime()
    local text = dmhub.GetSettingValue("eotw:playtime")
    if type(text) ~= "string" or text == "" then
        return {}
    end
    --FromJson answers {success, result}, not the decoded value.
    local parsed = dmhub.FromJson(text)
    if type(parsed) ~= "table" or not parsed.success or type(parsed.result) ~= "table" then
        return {}
    end
    return parsed.result
end

local function BankPlaytime()
    if m_playUnbanked <= 0 then
        return
    end
    local all = ReadPlaytime()
    local now = dmhub.serverTime
    local entry = all[dmhub.gameid]
    local seconds = (type(entry) == "table" and tonumber(entry.seconds) or 0) + m_playUnbanked
    all[dmhub.gameid] = { seconds = seconds, at = now }
    for gameid, e in pairs(all) do
        if type(e) ~= "table" or (tonumber(e.at) or 0) < now - PLAYTIME_KEEP_SECONDS then
            all[gameid] = nil
        end
    end
    m_playUnbanked = 0
    dmhub.SetSettingValue("eotw:playtime", dmhub.ToJson(all))
end

--Called from the 1s driver. Counts only real EotW games, never a test; a
--long gap (the app frozen, or asleep) adds at most a few seconds. Runs
--whether or not the survey is on: analytics reports the minutes too.
local function UpdatePlayClock()
    if not EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestPlayer() then
        m_playClockAt = nil
        return
    end
    local now = dmhub.Time()
    if m_playClockAt ~= nil then
        m_playUnbanked = m_playUnbanked + math.min(math.max(0, now - m_playClockAt), 5)
    end
    m_playClockAt = now
    if m_playUnbanked >= PLAYTIME_BANK_SECONDS then
        BankPlaytime()
        EotwAnalytics.UpdateMinutes(EncounterOfTheWeekGame.PlaySeconds())
    end
end

--Seconds this machine has spent in the current game, all sittings.
function EncounterOfTheWeekGame.PlaySeconds()
    local entry = ReadPlaytime()[dmhub.gameid]
    return (type(entry) == "table" and tonumber(entry.seconds) or 0) + m_playUnbanked
end

--- the Hall of Heroes ------------------------------------------------------
--Every party that wins an Encounter of the Week gets an entry in the town's
--Hall of Heroes: who played, when, the host's play time, rounds of combat,
--deaths, and the victory screen they saw (DSVictoryScreen.SavedSnapshot), so
--the town can show it again. The host sends it once the Victory award has
--landed; the city only accepts scheduled encounters, and the Proving Pits
--never get this far (no award there). The entry waits in eotw:pendingHall
--until the city answers, so one the game closes on is sent from the town.

local function ReadPendingHall()
    local text = dmhub.GetSettingValue("eotw:pendingHall")
    if type(text) ~= "string" or text == "" then
        return {}
    end
    --FromJson answers {success, result}, not the decoded value.
    local parsed = dmhub.FromJson(text)
    if type(parsed) ~= "table" or not parsed.success or type(parsed.result) ~= "table" then
        return {}
    end
    return parsed.result
end

--Set (entry) or clear (nil) this account's pending entry for a game.
local function SetPendingHall(gameid, entry)
    local all = ReadPendingHall()
    local mine = all[dmhub.loginUserid]
    if type(mine) ~= "table" then
        mine = {}
        all[dmhub.loginUserid] = mine
    end
    mine[gameid] = entry
    if next(mine) == nil then
        all[dmhub.loginUserid] = nil
    end
    dmhub.SetSettingValue("eotw:pendingHall", cond(next(all) == nil, "", dmhub.ToJson(all)))
end

--A character's still portrait image id, or nil ("#..." ids are live renders
--of a token on this machine, and "anim:" ids are animations; neither loads
--in town).
--A custom avatar is a cloud asset id only its owner's games can resolve, so
--it is recorded as its public "md5:<blob>" form, which any client loads
--(as AdventurePage.PortableImageId does). Videos keep their asset id: an
--md5: id loads as a still image.
local function StillPortrait(tok)
    local portrait = nil
    pcall(function()
        for _, p in ipairs({ tok.offTokenPortrait, tok.portrait }) do
            if portrait == nil and type(p) == "string" and p ~= "" and string.sub(p, 1, 1) ~= "#" and string.sub(p, 1, 5) ~= "anim:" then
                portrait = p
            end
        end
    end)
    if portrait ~= nil and string.sub(portrait, 1, 4) ~= "md5:" then
        pcall(function()
            local asset = assets.imagesTable[portrait]
            local blob = asset ~= nil and not asset.isVideo and asset.imageid or nil
            if type(blob) == "string" and blob ~= "" then
                portrait = "md5:" .. blob
            end
        end)
    end
    return portrait
end

--Rounds of combat in this game: the fight still on screen plus every earlier
--one in the battle log (the current one is logged only at Proceed).
local function GameRounds()
    local q = dmhub.initiativeQueue
    local rounds = (q ~= nil and tonumber(q.round)) or 0
    local currentId = q ~= nil and q:try_get("guid") or nil
    --battles of earlier parts played in this game (Series.StartNextPart).
    local prior = {}
    pcall(function()
        local list = mod:GetDocumentSnapshot(STATE_DOC_ID).data.priorBattles
        if type(list) == "table" then
            prior = list
        end
    end)
    local battleLog = rawget(_G, "BattleLog")
    if battleLog ~= nil then
        pcall(function()
            for _, battle in ipairs(battleLog.GetBattles()) do
                if battle.id ~= currentId and not prior[battle.id] then
                    rounds = rounds + (tonumber(battle.rounds) or 0)
                end
            end
        end)
    end
    return rounds
end

--The party as the Hall lists it: every placed hero with its player, and the
--players in the order their first hero appears. Also how many heroes died.
local function HallParty()
    local heroes, players, seen, deaths = {}, {}, {}, 0
    local placed, buried = {}, {}
    pcall(function()
        local data = mod:GetDocumentSnapshot(STATE_DOC_ID).data
        placed = data.placedHeroes or {}
        --fell in an earlier part of this game: not of this part's party.
        buried = data.buriedHeroes or {}
    end)
    local roster = rawget(_G, "EotwRoster")
    for userid, mine in pairs(placed) do
        for _, charid in pairs(type(mine) == "table" and mine or {}) do
            local tok = dmhub.GetCharacterById(charid)
            if tok ~= nil and not buried[charid] then
                local dead = false
                pcall(function() dead = tok.properties:IsDead() end)
                if dead then
                    deaths = deaths + 1
                end
                local playerName = dmhub.GetDisplayName(userid) or "?"
                local hero = { name = tok.name or UIText.T("encounter.hall.hero_fallback"), userid = userid, player = playerName, died = dead, portrait = StillPortrait(tok) }
                if roster ~= nil then
                    pcall(function()
                        local className, ancestry, level = roster.HeroDetails(tok)
                        hero.className, hero.ancestry, hero.level = className, ancestry, level
                    end)
                end
                heroes[#heroes + 1] = hero
                if not seen[userid] then
                    seen[userid] = true
                    players[#players + 1] = { userid = userid, name = playerName }
                end
            end
        end
    end
    return heroes, players, deaths
end

--Send one entry to the city; clear it from the pending list once the city
--has answered (accepted, already had it, or refused it for good).
local function SendHallEntry(entry)
    SendLobbyRequest("hall-record", entry, function(ok, result)
        if ok then
            printf("EotW: entered in the Hall of Heroes")
        else
            printf("EotW: the Hall of Heroes refused this game: %s", tostring(result))
        end
        SetPendingHall(entry.gameid, nil)
    end)
end

--Host, once, at the award (see AutoAwardVictories): build and send this
--game's Hall of Heroes entry. Real Town Gate games only.
local m_hallRecorded = false
RecordHallOfHeroes = function(live)
    if m_hallRecorded or not IsDMOrPlayerHost() or not EncounterOfTheWeekGame.IsEotwGame()
        or EncounterOfTheWeekGame.IsPracticeGame() or EncounterOfTheWeekGame.IsTestPlayer() then
        return
    end
    m_hallRecorded = true
    local encounter = RecordedEncounter()
    if encounter == nil then
        return
    end

    local snapshot = DSVictoryScreen.SavedSnapshot(DSVictoryScreen.CaptureSnapshot(live, "victory", { afterAward = true }))
    local heroes, players, deaths = HallParty()
    local title = nil
    pcall(function()
        title = string.match(game.currentMap.description or "", "^[^:]+:%s*(.+)$")
    end)
    BankPlaytime()
    --a part played on in the same game counts from where it began.
    local partStart = 0
    pcall(function() partStart = tonumber(mod:GetDocumentSnapshot(STATE_DOC_ID).data.partStartSeconds) or 0 end)
    local entry = {
        gameid = Series.RunId(),
        encounter = encounter,
        seconds = math.max(0, math.floor(EncounterOfTheWeekGame.PlaySeconds() - partStart)),
        rounds = GameRounds(),
        deaths = deaths,
        summary = { title = title, heroes = heroes, players = players, replay = EncounterOfTheWeekGame.MatchReplayId() },
        snapshot = snapshot,
    }
    SetPendingHall(entry.gameid, entry)
    printf("EotW: Hall of Heroes entry for %s: %d heroes, %d rounds, %d deaths, %d s", encounter, #heroes, entry.rounds, deaths, entry.seconds)
    SendHallEntry(entry)
end

--Leave a survey invitation for the town after this game. outcome is
--"victory", "defeat" or "abandoned". Skipped in tests, outside EotW, and
--for games shorter than SURVEY_MIN_SECONDS. A later game replaces it, and
--the town drops it if the app is restarted before it is shown.
function EncounterOfTheWeekGame.RecordPendingSurvey(outcome)
    if not EOTW_BETA_SURVEY or not EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestPlayer() then
        return
    end
    if outcome ~= "victory" and outcome ~= "defeat" and outcome ~= "abandoned" then
        return
    end
    BankPlaytime()
    local seconds = EncounterOfTheWeekGame.PlaySeconds()
    if seconds < SURVEY_MIN_SECONDS then
        printf("EotW: no survey for a %d second game", math.floor(seconds))
        return
    end

    local encounter, players, heroes = "", 0, 0
    --which parts of the encounter this game reached: the town asks only
    --about those.
    local narrative, combat = false, false
    pcall(function()
        local data = mod:GetDocumentSnapshot(STATE_DOC_ID).data
        if type(data.encounterMap) == "string" then
            encounter = data.encounterMap
        end
        local parts = data.surveyParts
        if type(parts) == "table" then
            narrative = parts.narrative == true
            combat = parts.combat == true
        end
        combat = combat or EncounterOfTheWeekGame.CombatStarted()
        for _,_ in pairs(data.expectedUsers or {}) do
            players = players + 1
        end
        for _,placed in pairs(data.placedHeroes or {}) do
            for _,_ in pairs(placed) do
                heroes = heroes + 1
            end
        end
    end)

    local all = {}
    local text = dmhub.GetSettingValue("eotw:pendingSurvey")
    if type(text) == "string" and text ~= "" then
        local parsed = dmhub.FromJson(text)
        if type(parsed) == "table" and parsed.success and type(parsed.result) == "table" then
            all = parsed.result
        end
    end
    all[dmhub.loginUserid] = {
        gameid = dmhub.gameid,
        encounter = encounter,
        kind = cond(EncounterOfTheWeekGame.IsPracticeGame(), "danger", "week"),
        outcome = outcome,
        minutes = math.floor(seconds / 60 + 0.5),
        players = players,
        heroes = heroes,
        parts = { narrative = narrative, combat = combat },
        --when this run of the app started (unix seconds): the town only
        --invites in the same run, never after a restart.
        appStart = math.floor(os.time() - dmhub.Time()),
    }
    dmhub.SetSettingValue("eotw:pendingSurvey", dmhub.ToJson(all))
    printf("EotW: beta survey (%s, %d min) waiting for the town", outcome, math.floor(seconds / 60))
end

--A series part's recap under its Conclusion: the montage outcome, the
--round the fight was won in, and every shown track (D14), e.g.
--"Montage: Partial success." / "Won in round 4." / "Renown rose to 2."
--nil for anything that is not a won series part.
function Series.SeriesRecap(script)
    local OUTCOME_LABELS = { total = "Total success", partial = "Partial success", failure = "Failure" }
    local montage = rawget(_G, "EncounterMontage")
    if montage == nil or montage.Story == nil or script == nil or script.parse == nil or script.parse.part == nil then
        return nil
    end
    local result = nil
    pcall(function() result = montage.GetDoc().data.seriesResult end)
    if type(result) ~= "table" then
        return nil
    end
    local lines = {}
    for _, b in ipairs(script.parse.beats or {}) do
        if b.kind == "montage" then
            lines[#lines + 1] = string.format("Montage: %s.", OUTCOME_LABELS[result.outcome] or tostring(result.outcome))
            break
        end
    end
    if tonumber(result.rounds) ~= nil then
        lines[#lines + 1] = string.format("Won in round %d.", math.floor(tonumber(result.rounds) or 0))
    end
    local story = montage.Story()
    local shares = {}
    for _, share in pairs(result.tracks or {}) do
        if type(share) == "table" and share.key ~= nil then
            shares[share.key] = tonumber(share.value) or 0
        end
    end
    for _, decl in ipairs(script.parse.tracks or {}) do
        if not decl.hidden then
            local share = shares[decl.key] or 0
            local verb = cond(share > 0, "rose to", cond(share < 0, "fell to", "stays at"))
            local line = string.format("%s %s %g", decl.name, verb, story.tracks[decl.key] or 0)
            if decl.description ~= nil then
                line = line .. " -- " .. decl.description
            end
            lines[#lines + 1] = line .. "."
        end
    end
    if #lines == 0 then
        return nil
    end
    return table.concat(lines, "\n")
end

--- analytics ---------------------------------------------------------------
--The run lifecycle (Codex Titlescreen/EotwAnalytics.lua): every client opens
--its own run here and closes it on the way out. Phases are the HOST's to
--report (one eotw_phase per transition for the whole party); the host also
--stamps the phase on the state doc, and every client mirrors it into its run
--record, so a member's eotw_run_end still says where they were. Tests never
--count.

--The week number the town sent with the arrival (the game cannot read it).
local m_analyticsWeek = nil

local function AnalyticsActive()
    return EncounterOfTheWeekGame.IsEotwGame() and not EncounterOfTheWeekGame.IsTestPlayer()
        and not EncounterOfTheWeekGame.IsAdventureGame()
end

--This player's heroes in this game: classes, ancestries and levels, as
--comma lists, and how many.
local function AnalyticsMyHeroes()
    local classes, ancestries, levels, count = {}, {}, {}, 0
    for _, charid in pairs(GetPlacedHeroes(dmhub.loginUserid)) do
        local tok = dmhub.GetCharacterById(charid)
        if tok ~= nil and tok.properties ~= nil then
            --town heroes are always characters.
            local props = tok.properties --[[@as character]]
            count = count + 1
            local className, ancestry, level = "?", "?", 0
            pcall(function()
                local classInfo = props:GetClass()
                if classInfo ~= nil then
                    className = classInfo.name
                end
            end)
            pcall(function() ancestry = props:RaceOrMonsterType() or "?" end)
            pcall(function() level = props:Level() or 0 end)
            classes[#classes + 1] = className
            ancestries[#ancestries + 1] = ancestry
            levels[#levels + 1] = tostring(level)
        end
    end
    return {
        heroCount = count,
        heroClasses = table.concat(classes, ","),
        heroAncestries = table.concat(ancestries, ","),
        heroLevels = table.concat(levels, ","),
    }
end

--Open this client's run once the host has stamped the encounter and this
--player's heroes are down. Called after arrival and from the 1s driver (the
--backstop for a game entered without an arrival, e.g. a relaunch into it).
local function EnsureAnalyticsRun()
    --a later part played on in this game is its own run (also on a resume).
    pcall(function()
        local runId = Series.RunId()
        if runId ~= dmhub.gameid then
            EotwAnalytics.SetRunId(runId)
        end
    end)
    if not AnalyticsActive() or EotwAnalytics.InRun() then
        return
    end
    local data = nil
    pcall(function() data = mod:GetDocumentSnapshot(STATE_DOC_ID).data end)
    if data == nil or type(data.encounterMap) ~= "string" or data.encounterMap == "" then
        return
    end
    if next(GetPlacedHeroes(dmhub.loginUserid)) == nil then
        return
    end

    local players, partyHeroes = 0, 0
    for _, _ in pairs(data.expectedUsers or {}) do
        players = players + 1
    end
    for _, placed in pairs(data.placedHeroes or {}) do
        for _, _ in pairs(placed) do
            partyHeroes = partyHeroes + 1
        end
    end
    local report = AnalyticsMyHeroes()
    report.players = players
    report.partyHeroes = partyHeroes
    report.combatStarted = data.combatStarted == true

    EotwAnalytics.BeginRun{
        encounter = data.encounterMap,
        board = cond(EncounterOfTheWeekGame.IsPracticeGame(), "pits", "gate"),
        week = m_analyticsWeek,
        part = EncounterOfTheWeekGame.ActivePart(),
        practice = EncounterOfTheWeekGame.IsPracticeGame(),
        host = IsDMOrPlayerHost(),
        report = report,
        --a later series part times itself from here, on this machine's clock
        --(the host's partStartSeconds would be wrong for the other players).
        startSeconds = cond(Series.RunId() == dmhub.gameid, 0, EncounterOfTheWeekGame.PlaySeconds()),
    }
    --a resume picks the phase back up from the host's stamp.
    if type(data.analyticsPhase) == "string" then
        EotwAnalytics.NotePhase(data.analyticsPhase)
    end
end

--Host only: the party moved into a new phase ("gathering", "montage",
--"narrative", "prep", "combat", "victory", "defeat"). beat is the script
--beat index, which tells two montages apart; detail rides the event. A
--repeat is ignored, so the host tick can call it every time it runs. The
--time in the previous phase comes from the doc's server-time stamp, so it
--survives a host migration. Never throws: the host tick that runs the whole
--encounter calls it, and bookkeeping must not be able to stall a game.
local function AnalyticsPhaseImpl(phase, beat, detail)
    if not AnalyticsActive() or not IsDMOrPlayerHost() then
        return
    end
    local key = string.format("%s:%s", phase, tostring(beat or ""))
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    if doc.data.analyticsPhaseKey == key then
        return
    end
    local now = dmhub.serverTime
    local fromPhase = doc.data.analyticsPhase
    local fromAt = tonumber(doc.data.analyticsPhaseAt)
    doc:BeginChange()
    doc.data.analyticsPhaseKey = key
    doc.data.analyticsPhase = phase
    doc.data.analyticsPhaseAt = now
    doc:CompleteChange("Encounter of the Week: phase", {undoable = false})

    EotwAnalytics.NotePhase(phase)
    local fields = {}
    for k, v in pairs(detail or {}) do
        fields[k] = v
    end
    fields.phase = phase
    fields.beat = beat
    fields.fromPhase = fromPhase
    if fromAt ~= nil then
        fields.fromSeconds = math.max(0, math.floor(now - fromAt))
    end
    pcall(function()
        local q = dmhub.initiativeQueue
        if q ~= nil and not q.hidden then
            fields.round = q.round
        end
    end)
    EotwAnalytics.Track("eotw_phase", fields)
end

---@param phase string
---@param beat? number
---@param detail? table
function EncounterOfTheWeekGame.AnalyticsPhase(phase, beat, detail)
    local ok, err = pcall(AnalyticsPhaseImpl, phase, beat, detail)
    if not ok then
        printf("EotW analytics: phase %s not recorded: %s", tostring(phase), tostring(err))
    end
end

--Every client: follow the host's phase stamp into this run's record.
local function MirrorAnalyticsPhase()
    if not EotwAnalytics.InRun() then
        return
    end
    local phase = nil
    pcall(function() phase = mod:GetDocumentSnapshot(STATE_DOC_ID).data.analyticsPhase end)
    if type(phase) == "string" then
        EotwAnalytics.NotePhase(phase)
    end
end

--What this player's heroes came out with, for eotw_run_end.
local function AnalyticsHeroOutcomes(result)
    local died, survived, victories, treasures, retreated, lost = 0, 0, 0, 0, 0, 0
    pcall(function()
        for _, entry in ipairs(OutcomesFor(dmhub.loginUserid, "", result)) do
            local o = entry.outcome or {}
            --heroesDied counts every hero who fell, whatever the consequence.
            if o.died or o.retreated then
                died = died + 1
                retreated = retreated + cond(o.retreated, 1, 0)
                lost = lost + cond(o.lost, 1, 0)
            else
                survived = survived + 1
            end
            victories = victories + (tonumber(o.victories) or 0)
            treasures = treasures + #(o.treasures or {})
        end
    end)
    return {
        heroesDied = died, heroesSurvived = survived, victoriesEarned = victories, treasuresEarned = treasures,
        heroesRetreated = retreated, heroesLost = lost, consequence = EncounterOfTheWeekGame.Consequence(),
    }
end

--Close this client's run. outcome "victory" | "defeat" | "abandoned"; how
--says what ended it ("conclusion", "abandon").
function EncounterOfTheWeekGame.AnalyticsEndRun(outcome, how)
    if not EotwAnalytics.InRun() then
        return
    end
    pcall(BankPlaytime)
    local fields = AnalyticsHeroOutcomes(outcome)
    pcall(function()
        local q = dmhub.initiativeQueue
        fields.rounds = q ~= nil and q.round or nil
        fields.combatStarted = mod:GetDocumentSnapshot(STATE_DOC_ID).data.combatStarted == true
    end)
    EotwAnalytics.EndRun(outcome, how, fields, EncounterOfTheWeekGame.PlaySeconds())
end

--The script's story section for an outcome ("# Conclusion" after a victory,
--"# Defeat" after a defeat), or nil. Its text is read for the story so far
--(a series part's "If ...:" blocks), and a won series part adds its recap.
--The section returned is a copy; the parse is never changed.
local function OutcomeStory(outcome)
    --a combat-only game has no story: the victory or defeat screen says it all.
    if EncounterOfTheWeekGame.IsCombatOnly() then
        return nil
    end
    local section, script = nil, nil
    pcall(function()
        local montage = rawget(_G, "EncounterMontage")
        if montage ~= nil then
            script = montage.FindMapScript()
            local story = script.parse.story or {}
            section = story[cond(outcome == "defeat", "defeat", "conclusion")]
        end
    end)
    if section == nil or section.text == nil then
        return nil
    end
    local text = section.text
    pcall(function()
        local montage = rawget(_G, "EncounterMontage")
        if section.storyBlocks ~= nil and montage ~= nil and montage.Story ~= nil then
            text = EncounterScript.ResolveStoryText(section, montage.Story())
        end
        if outcome == "victory" then
            local recap = Series.SeriesRecap(script)
            if recap ~= nil then
                text = cond(text == "", recap, text .. "\n\n" .. recap)
            end
        end
    end)
    if text == "" then
        return nil
    end
    local copy = {}
    for k, v in pairs(section) do
        copy[k] = v
    end
    copy.text = text
    return copy, script
end

--This client has seen an awarded outcome on the live queue: note it for the
--conclusion watcher below, and once the Victory has landed, for the town.
--Also called by the host just before it tears combat down for a relayed
--Proceed, since that can happen before the 1s watcher ever sees the outcome
--(8KRBSRC2: the host was then never sent home).
function Series.NoteOutcome(live, outcome)
    local awarded = false
    pcall(function() awarded = live:try_get("victoriesAwarded", false) == true end)
    if outcome ~= nil and not m_outcomeSeen then
        m_outcomeSeen = true
        m_outcomeKind = outcome
        if outcome == "victory" then
            OfferAbsentOutcomes(outcome)
        end
    end
    --and in the game itself, so a client that quits after the fight and
    --resumes the game (combat already torn down, nothing left in memory)
    --still reaches the conclusion: the next-part offer or the trip home
    --(J8N2HK6N). Keyed by run, so a part played on in this game starts
    --undecided. An authoring test is reset by EndTest instead.
    if outcome ~= nil and not EncounterOfTheWeekGame.IsTestPlayer() then
        pcall(function()
            local runId = Series.RunId()
            local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
            local decided = doc.data.decided
            if type(decided) ~= "table" or decided.runId ~= runId or decided.outcome ~= outcome then
                doc:BeginChange()
                doc.data.decided = { runId = runId, outcome = outcome }
                doc:CompleteChange("Encounter of the Week: encounter decided", {undoable = false})
            end
        end)
    end
    --the Victory has landed: note it for the town now, not only on the
    --way out, so a crash on the victory screen does not lose it. A
    --defeat waits for the way out: a hero's Recovery on Death prompt can
    --still be open under the defeat screen, and must not bury them.
    if outcome == "victory" and awarded and not EncounterOfTheWeekGame.IsTestPlayer() then
        RecordPendingOutcomes(outcome)
    end
end

--Watch the encounter conclude: once this client has seen the victory/defeat
--screen (an awarded outcome on the live queue), the local user has pressed
--Proceed, and the queue has hidden (combat torn down), leave for the
--titlescreen -- by way of the script's Conclusion / Defeat story screen
--when it has one. Another client's Proceed tears combat down but leaves this
--client's screen held until its own press. Clients that never saw an awarded
--outcome (mid-join, or a combat ended through the Director escape hatch)
--never auto-exit.
local function UpdateEncounterConclusion()
    if m_exitScheduled or not EncounterOfTheWeekGame.IsEotwGame() then
        return
    end
    --an authoring test has no town to carry anything home to, and its
    --"leaving" is the end of the test, back to the Director.
    local testing = EncounterOfTheWeekGame.IsTestPlayer()
    --nor has an adventure (AdventureRunner.lua): its chapters play on like a
    --test's, and leaving goes back to the titlescreen.
    local adventureRun = not testing and EncounterOfTheWeekGame.IsAdventureGame()

    local queue = dmhub.initiativeQueue
    if queue ~= nil and not queue.hidden then
        pcall(function()
            local live = queue:try_get("liveEncounter")
            if type(live) == "table" then
                Series.NoteOutcome(live, live:GetAwardedOutcome())
            end
        end)
        return
    end

    --The script ended this part without a fight, so there is no victory
    --screen to Proceed from: go straight to the Conclusion or Defeat story.
    --A test does the same, and a resumed game reads the same record.
    if not m_outcomeSeen then
        local ending = nil
        pcall(function() ending = EncounterMontage.GetDoc().data.scriptEnding end)
        if type(ending) == "table" and ending.handled and not ending.fought
            and (ending.outcome == "victory" or ending.outcome == "defeat") then
            printf("EotW: the part ended without a fight (%s); on to its story", ending.outcome)
            m_outcomeSeen = true
            m_outcomeKind = ending.outcome
            m_localProceeded = true
        end
    end

    --a resumed game whose fight was decided before this client left: the
    --outcome and this player's Proceed were only in memory, so take them
    --back from the state doc and carry on to the conclusion (J8N2HK6N).
    if not m_outcomeSeen and not testing then
        local decided = nil
        pcall(function() decided = mod:GetDocumentSnapshot(STATE_DOC_ID).data.decided end)
        if type(decided) == "table" and decided.runId == Series.RunId()
            and (decided.outcome == "victory" or decided.outcome == "defeat") then
            printf("EotW: resumed after the encounter was decided (%s); picking up at its conclusion", decided.outcome)
            m_outcomeSeen = true
            m_outcomeKind = decided.outcome
            m_localProceeded = true
        end
    end

    --a won fight with script beats after it: they play on the stage first,
    --and the Conclusion (or the end of a test) waits for them.
    if m_outcomeSeen and m_localProceeded and EncounterOfTheWeekGame.AfterEncounterPending() then
        return
    end

    if m_outcomeSeen and m_localProceeded and (testing or adventureRun) then
        m_exitScheduled = true
        --what the story screen's own button does: end the test, or leave the
        --adventure for the titlescreen.
        local adventureRunner = rawget(_G, "AdventureRunner")
        local finish = EncounterOfTheWeekGame.EndTest
        if adventureRun then
            printf("EotW: adventure chapter concluded (%s)", tostring(m_outcomeKind))
            finish = adventureRunner.LeaveRun
        else
            printf("EotW test: encounter concluded; ending the test")
        end
        local section, script = OutcomeStory(m_outcomeKind)
        local stage = rawget(_G, "EncounterMontageStage")
        --an adventure's chapter with a next one: go on to it (AdventureRunner).
        local choice = nil
        if m_outcomeKind == "victory" and adventureRunner ~= nil then
            local choiceOk, choiceErr = pcall(function() choice = adventureRunner.NextChapterChoice() end)
            if not choiceOk then
                printf("EotW: could not offer the next chapter: %s", tostring(choiceErr))
            end
        end
        if section == nil and choice ~= nil then
            --no Conclusion text: the screen is still where the choice is made.
            section = { text = choice.storyText }
        end
        if section == nil or stage == nil or stage.ShowStoryScreen == nil then
            finish()
            return
        end
        dmhub.Schedule(0.8, function()
            if mod.unloaded then
                return
            end
            local title = nil
            pcall(function()
                title = string.match(game.currentMap.description or "", "^[^:]+:%s*(.+)$")
            end)
            local ok, result = pcall(stage.ShowStoryScreen, {
                outcome = m_outcomeKind,
                title = title,
                section = section,
                script = script,
                choice = choice,
                buttonText = UIText.T(cond(adventureRun, "encounter.adventure.leave_button", "encounter.test.story_end_button")),
                busyText = UIText.T(cond(adventureRun, "encounter.adventure.leaving", "encounter.test.story_ending")),
                onContinue = finish,
            })
            if ok then
                Series.storyScreen = result
            else
                printf("EotW: could not show the %s story: %s", tostring(m_outcomeKind), tostring(result))
                finish()
            end
        end)
        return
    end

    if m_outcomeSeen and m_localProceeded then
        m_exitScheduled = true
        Series.concludedAt = dmhub.Time()

        --a victory whose award this client never saw (the host tore combat
        --down in the same moment) is still a victory for the town; a defeat
        --is noted here, once the screen has been dismissed (see above).
        if m_outcomeKind == "victory" or m_outcomeKind == "defeat" then
            RecordPendingOutcomes(m_outcomeKind)
            OfferAbsentOutcomes(m_outcomeKind)
        end

        --a won series part whose next part plays on this map can be played
        --on in this game: what only a departure does waits until this
        --player chooses to go home (Series.LeaveForTown).
        local nextPart = cond(m_outcomeKind == "victory", Series.NextPart(), nil)
        local here = nextPart ~= nil and Series.ContinuesHere(nextPart)
        if here then
            ---@cast nextPart -nil
            printf("EotW: part won; the party may go straight on to %s", nextPart.key)
            Series.offered = nextPart
        else
            printf("EotW: encounter concluded; returning to the titlescreen")
            Series.ConcludeForTown()
        end

        local section, script = OutcomeStory(m_outcomeKind)
        local stage = rawget(_G, "EncounterMontageStage")
        if here and section == nil then
            --no Conclusion text: the screen is still where the choice is made.
            ---@cast nextPart -nil
            section = { text = UIText.T("encounter.series_next.no_story", { part = Series.PartLabel(nextPart) }) }
        end
        if section == nil or stage == nil or stage.ShowStoryScreen == nil then
            Series.LeaveForTown()
            return
        end

        --after the victory screen's fade, the story screen; pressing on
        --from it is what takes the player home.
        local storyRunId = Series.RunId()
        dmhub.Schedule(0.8, function()
            if mod.unloaded then
                return
            end
            --the host took the party on to the next part meanwhile:
            --Series.OnNewPart had no screen to close yet, so none may open.
            if Series.RunId() ~= storyRunId then
                printf("EotW: the party went on before the story screen opened; not showing it")
                return
            end
            --"Encounter: Goblin Ambush" reads as "Goblin Ambush". The stamp
            --is an encounter key, so a community module's id comes off too.
            local title = nil
            pcall(function()
                local _, name = ParseEncounterKey(mod:GetDocumentSnapshot(STATE_DOC_ID).data.encounterMap)
                title = string.match(name or "", "^[^:]+:%s*(.+)$")
                --a series names the part: "The Crypt -- Part 2: The Ossuary".
                local part = script ~= nil and script.parse ~= nil and script.parse.part or nil
                if part ~= nil then
                    local partName = UIText.T("encounter.story.part", { number = part.number })
                    if part.title ~= nil then
                        partName = UIText.T("encounter.story.part_named", { number = part.number, title = part.title })
                    end
                    title = cond(title ~= nil, UIText.T("encounter.story.title_with_part", { title = title or "", part = partName }), partName)
                end
            end)
            --a won series part offers the next one (see "eotw-series-next"):
            --in this game when it plays here, else through the town.
            local choice = nil
            if nextPart ~= nil then
                local label = Series.PartLabel(nextPart)
                if here and IsDMOrPlayerHost() then
                    --the host chooses for the whole party.
                    choice = {
                        text = UIText.T("encounter.series_next.button", { part = label }),
                        note = UIText.T("encounter.series_next.story_note_here", { part = label }),
                        busyText = UIText.T("encounter.series_next.waiting_button"),
                        stay = true,
                        chosen = Series.MyChoice(nextPart.key) == "continue",
                        status = function()
                            return Series.WaitingText(nextPart)
                        end,
                        onChoose = function()
                            Series.ChooseContinue(nextPart.key)
                        end,
                    }
                elseif here then
                    --everyone else follows the host: no button, a line that
                    --says who decides (or that they went home).
                    choice = {
                        note = UIText.T("encounter.series_next.story_note_member", { host = Series.HostName(), part = label }),
                        status = function()
                            return Series.WaitingText(nextPart)
                        end,
                    }
                else
                    choice = {
                        text = UIText.T("encounter.series_next.button", { part = label }),
                        note = UIText.T(cond(nextPart.restFree, "encounter.series_next.story_note_rest_free", "encounter.series_next.story_note"), { part = label }),
                        onChoose = function()
                            Series.SetContinue(nextPart.key)
                        end,
                    }
                end
            end
            local ok, result = pcall(stage.ShowStoryScreen, {
                outcome = m_outcomeKind,
                title = title,
                section = section,
                script = script,
                choice = choice,
                onContinue = Series.LeaveForTown,
            })
            if ok then
                Series.storyScreen = result
            else
                printf("EotW: could not show the %s story: %s", tostring(m_outcomeKind), tostring(result))
                Series.LeaveForTown()
            end
        end)
    end
end

--- ability-activity mirror --------------------------------------------

--The victory/defeat award must not interrupt an ability mid-prompt (a roll
--dialog awaiting Accept, forced-movement placement, a spend-recovery modal,
--a trigger card...). Those prompts are LOCAL to the prompting client, so
--each client mirrors "I have ability activity in flight" into the state doc
--and the host defers the award while any mirror stamp is fresh.

--How often a busy client refreshes its stamp, and how old a stamp may be
--before the host ignores it (a crashed client must not hold the award
--hostage; a live one clears its stamp the second it goes idle anyway).
local BUSY_REFRESH_INTERVAL = 5
local BUSY_STALE_SECONDS = 15

local m_busyStampTime = nil

--True while THIS client has any ability cast, targeting session, roll
--dialog, modal prompt, or unanswered trigger prompt in flight. Composed
--from the exact predicates the invoke pipeline (AbilityInvokeAbility.lua),
--the Monster AI's WaitForAbilityIdle, and the death gate
--(AbilityRemoveCreature.lua) already trust. Every probe is pcall-guarded.
--The second return names what is busy, for the award-held log line.
local function AbilityActivityInFlight()
    --any live cast coroutine (covers post-roll prompts, forced-movement
    --placement, spend-recovery, invoked sub-abilities). On the host this
    --also covers Monster AI casts, which run there.
    local activeCasts = 0
    pcall(function() activeCasts = ActivatedAbility.CountActiveCasts() end)
    if activeCasts > 0 then
        return true, "an ability cast"
    end

    --the action bar is targeting / awaiting Confirm. The new bar returns
    --the ability OBJECT, the legacy bar a boolean -- test truthy.
    local casting = nil
    pcall(function()
        if gamehud ~= nil and gamehud.actionBarPanel ~= nil and gamehud.actionBarPanel.valid then
            casting = gamehud.actionBarPanel.data.IsCastingSpell()
        end
    end)
    if casting ~= nil and casting ~= false then
        return true, "action bar targeting"
    end

    --any of the three roll surfaces (legacy singleton, embedded ability
    --dialog, standalone roll host).
    local rolling = false
    pcall(function() rolling = CharacterPanel.AnyRollDialogShown() end)
    if rolling then
        return true, "a roll dialog"
    end

    --a modal prompt is up (recovery selection, confer condition, fall...).
    local modal = nil
    pcall(function() modal = gui.GetModal() end)
    if modal ~= nil then
        return true, "a modal prompt"
    end

    --an unanswered trigger / invocation prompt card on a creature this
    --MACHINE is responsible for: the user's own heroes, and on the host the
    --monsters its Monster AI answers for. tok.canControl is elevation-aware
    --(false for monsters in the host's un-elevated tick), so ask under host
    --permissions -- a state read, no UI. Hostile prompts never age out, so
    --they must not block forever (same carve-out as the death gate), and
    --any other prompt blocks only while it is fresh: a prompt raised again
    --every turn (My Life For Yours) is never answered, and with no limit it
    --held a won fight open for good (WNQZG7EW).
    local TRIGGER_PROMPT_HOLD_SECONDS = 30
    local pending = nil
    ElevateToHostPermissions()
    for _,tok in ipairs(dmhub.allTokens) do
        if tok.valid and tok.canControl and tok.properties ~= nil then
            local triggers = nil
            pcall(function() triggers = tok.properties:GetAvailableTriggers(true) end)
            if triggers ~= nil then
                for _,t in pairs(triggers) do
                    local age = nil
                    pcall(function() age = EventTimestampAge(t.timestamp) end)
                    if not t.hostile and age ~= nil and age < TRIGGER_PROMPT_HOLD_SECONDS then
                        pending = string.format("%s's trigger prompt", tok.name or "a creature")
                        break
                    end
                end
            end
        end
        if pending ~= nil then
            break
        end
    end
    DropHostPermissions()

    return pending ~= nil, pending
end

local function WriteBusyStamp()
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    doc:BeginChange()
    doc.data.abilityBusy = doc.data.abilityBusy or {}
    doc.data.abilityBusy[dmhub.loginUserid] = dmhub.serverTime
    doc:CompleteChange("Encounter of the Week: ability activity", {undoable = false})
    m_busyStampTime = dmhub.serverTime
end

local function ClearBusyStamp()
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    if doc.data.abilityBusy ~= nil and doc.data.abilityBusy[dmhub.loginUserid] ~= nil then
        doc:BeginChange()
        doc.data.abilityBusy[dmhub.loginUserid] = nil
        doc:CompleteChange("Encounter of the Week: ability activity ended", {undoable = false})
    end
    m_busyStampTime = nil
end

--Per-client, from the 1s driver: mirror local ability activity into the
--state doc while combat is live, and while the heroes arrange (a Catch
--Breath or Null Field in flight holds the start of combat; see
--ArrangeHostTick). Writes only on transitions plus a BUSY_REFRESH_INTERVAL
--keep-alive, so idle ticks cost nothing.
local function UpdateBusyMirror()
    if not EncounterOfTheWeekGame.IsEotwGame() then
        return
    end
    local arranging = false
    pcall(function()
        local arrange = mod:GetDocumentSnapshot(STATE_DOC_ID).data.arrange
        arranging = type(arrange) == "table" and arrange.phase == "arranging"
    end)
    local queue = dmhub.initiativeQueue
    if (queue == nil or queue.hidden) and not arranging then
        if m_busyStampTime ~= nil then
            ClearBusyStamp()
        end
        return
    end

    if AbilityActivityInFlight() then
        if m_busyStampTime == nil or math.abs(dmhub.serverTime - m_busyStampTime) >= BUSY_REFRESH_INTERVAL then
            WriteBusyStamp()
        end
    elseif m_busyStampTime ~= nil then
        ClearBusyStamp()
    end
end

--Host-side award gate: true while this client is busy (checked live, so AI
--casts on the host are always fresh) or any other client's mirror stamp is
--recent. The second return names what is busy.
local function AnyClientAbilityBusy()
    local localBusy, localReason = AbilityActivityInFlight()
    if localBusy then
        return true, localReason
    end
    local stamps = mod:GetDocumentSnapshot(STATE_DOC_ID).data.abilityBusy
    if type(stamps) == "table" then
        local myUserid = dmhub.loginUserid
        for userid,t in pairs(stamps) do
            if userid ~= myUserid and type(t) == "number" and math.abs(dmhub.serverTime - t) < BUSY_STALE_SECONDS then
                return true, "ability activity on client " .. tostring(userid)
            end
        end
    end
    return false, nil
end

--Player-host mode is NOT switched on from here. EotW games are created
--directorless (GameInfo.directorless, via lobby:CreateGame{directorless=true}),
--so the engine already has the host in player-host mode when the game loads --
--player vision, player UI, strict rules -- on every entry path, with no
--in-session switch and so no reload. All this driver does is keep the
--"/toggle eotw:showdirectorui" debug hatch in sync, which deliberately DOES
--refresh: it is a debugging action. (A --director debug window is already
--suppressed by the engine from launch, so for it this is a no-op -- unless
--the engine predates the flag, in which case it refreshes once here.)
--
--Engine builds without the flag ignore it at creation and report
--playerHostModeSuppressed as nil; there the Director-UI filter above remains
--the (weaker) fallback presentation.
local function UpdateDirectorUIHatch()
    if dmhub.playerHostModeSuppressed == nil then
        return
    end
    if not EncounterOfTheWeekGame.IsEotwGame() then
        return
    end
    --an authoring test is a Director playing as a player host on purpose;
    --End Test is its way back, so the hatch preference must not undo it.
    if EncounterOfTheWeekGame.IsTestPlayer() then
        return
    end
    local suppress = EncounterOfTheWeekGame.ShowDirectorUI()
    if dmhub.playerHostModeSuppressed ~= suppress then
        printf("EncounterOfTheWeek: Director UI hatch %s", tostring(suppress))
        dmhub.playerHostModeSuppressed = suppress
    end
end

--- arranging the heroes -------------------------------------------------
--Once the initiative is decided (by a montage, or by the die), the Draw Steel
--banner announces it and then HOLDS the start of combat: the party may move
--their heroes anywhere inside the start zone (plus any zone a clause
--unlocked) before the first turn. Each player presses Ready; when every
--voter is ready, or ARRANGE_SECONDS have passed, the host creates the
--initiative queue and the winning side goes first. The heroes get this
--even when they lose or are surprised, so a start zone the montage opened
--can still be used.
--
--State doc: data.arrange = nil | { phase = "arranging"|"done", startedAt,
--deadline, heroesWin, ready = { [voterKey] = { at } }, endedAt }. See
--ArrangeHeroesWin for a doc with no heroesWin. Voter keys are the
--narrative's (EncounterNarrative.Voters): one per player who owns heroes,
--"PARTY" for party-owned heroes. Players write only their own key.
local ARRANGE_SECONDS = 120

--The banner's begin() for the held combat (host only). Lost on a Lua reload;
--the host tick then starts combat again with the heroes forced first.
local m_arrangeBegin = nil

--True while /eotwencounter is running the encounter beat in an authoring
--game, where IsEotwGame() is false but the arrangement panel should show.
local m_devEncounter = false

local function ArrangeState()
    local state = nil
    pcall(function() state = mod:GetDocumentSnapshot(STATE_DOC_ID).data.arrange end)
    if type(state) == "table" then
        return state
    end
    return nil
end

--True when the heroes won the initiative for this arrangement. Older docs
--have no heroesWin: back then only a win was held, so nil means a win.
local function ArrangeHeroesWin(state)
    return state.heroesWin ~= false
end

--The only abilities players may use while arranging (David, 2026-11-05),
--by ability guid. A table field, not a local: this file is at Lua's
--200-local limit.
EncounterOfTheWeekGame.ARRANGE_ABILITY_IDS = {
    ["ca322ca9-4729-46b2-81bc-d3ac4098fc47"] = true, --Catch Breath (global rule mod)
    ["8dbe876d-7e72-4e8c-8d11-ab51bffe9bd6"] = true, --Null Field (Null class feature)
}

--Until combat starts (arrival, waiting for players, montages, the arrangement),
--a player's hero may prepare but not fight: every other ability is greyed with
--the reason below (core cast gate; binds only players under strict rules,
--which EotW forces). Without this a hero could teleport-strike the monsters
--before initiative. Catch Breath is limited only by Recoveries:
--with no initiative queue a maneuver is never used up.
ActivatedAbility.RegisterCastGate("eotw-arrange", function(ability, casterCreature, casterToken)
    --any live queue means combat is on (an "arranging" doc with one is stale).
    local queue = dmhub.initiativeQueue
    if queue ~= nil and not queue.hidden then
        return nil
    end
    --Real games and authoring tests are gated until combat starts; the
    --/eotwencounter dev command only while the heroes arrange.
    local preCombat = EncounterOfTheWeekGame.IsEotwGame() and not EncounterOfTheWeekGame.CombatStarted()
    if not preCombat then
        local state = ArrangeState()
        if state == nil or state.phase ~= "arranging" then
            return nil
        end
    end
    local guid = ability:try_get("guid")
    if guid ~= nil and EncounterOfTheWeekGame.ARRANGE_ABILITY_IDS[guid] then
        return nil
    end
    return UIText.T("encounter.arrange.cast_blocked")
end)

--Once a victory is announced (LiveEncounter.victoryPendingAt, set only by
--EncounterOfTheWeekGame.SetVictoryPending), heroes start nothing new while the
--abilities already running get their last few seconds.
ActivatedAbility.RegisterCastGate("eotw-victory", function(ability, casterCreature, casterToken)
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return nil
    end
    local live = queue:try_get("liveEncounter")
    if type(live) ~= "table" or (tonumber(live:try_get("victoryPendingAt", 0)) or 0) <= 0 then
        return nil
    end
    return UIText.T("encounter.victory.cast_blocked")
end)

local function ArrangeVoters()
    local voters = {}
    pcall(function() voters = EncounterNarrative.Voters(nil) end)
    return voters or {}
end

--This user's voter key, or nil for a user with no heroes in the fight.
local function ArrangeVoterKey()
    local key = nil
    pcall(function() key = EncounterNarrative.VoterKeyForUser(dmhub.loginUserid) end)
    return key
end

--Every voter has pressed Ready (or is played by the AI), or the time is up.
local function ArrangeComplete(state)
    --True when the Hero AI plays every one of this voter's heroes: nobody is
    --there to press Ready for them, so they count as ready.
    local function VoterIsAIOnly(voter)
        local monsterAI = rawget(_G, "MonsterAI")
        if monsterAI == nil or #(voter.heroids or {}) == 0 then
            return false
        end
        local allAI = true
        local ok = pcall(function()
            for _, charid in ipairs(voter.heroids) do
                if not monsterAI.IsAIHeroAssigned(dmhub.GetCharacterById(charid)) then
                    allAI = false
                    return
                end
            end
        end)
        return ok and allAI
    end

    if state.deadline ~= nil and dmhub.serverTime >= state.deadline then
        return true
    end
    local voters = ArrangeVoters()
    if #voters == 0 then
        return true
    end
    for _, voter in ipairs(voters) do
        if (state.ready or {})[voter.key] == nil and not VoterIsAIOnly(voter) then
            return false
        end
    end
    return true
end

--Mark (or unmark) this user's party as arranged.
function EncounterOfTheWeekGame.SetArrangeReady(ready)
    local key = ArrangeVoterKey()
    local state = ArrangeState()
    if key == nil or state == nil or state.phase ~= "arranging" then
        return
    end
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    doc:BeginChange()
    doc.data.arrange.ready = doc.data.arrange.ready or {}
    if ready then
        doc.data.arrange.ready[key] = { at = dmhub.serverTime }
    else
        doc.data.arrange.ready[key] = nil
    end
    doc:CompleteChange("Encounter of the Week: heroes arranged", {undoable = false})
end

--The banner resolved: hold for the arrangement, whichever side won (see
--StartEncounterCombat).
local function HoldForArrangement(heroesWin, begin)
    m_arrangeBegin = begin
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    doc:BeginChange()
    doc.data.arrange = {
        phase = "arranging",
        startedAt = dmhub.serverTime,
        deadline = dmhub.serverTime + ARRANGE_SECONDS,
        heroesWin = heroesWin == true,
        ready = {},
    }
    doc:CompleteChange("Encounter of the Week: arrange the heroes", {undoable = false})
    printf("EotW: the %s won the initiative; the heroes may arrange themselves for %ds",
        cond(heroesWin, "heroes", "monsters"), ARRANGE_SECONDS)
end

--- the arrangement panel (every client) -----------------------------------

local m_arrangePanel = nil

--"Kira", "Kira and Brann", "Kira, Brann and Osk".
local function JoinNames(names)
    if #names <= 1 then
        return names[1] or ""
    end
    return UIText.T("encounter.arrange.names_and", { names = table.concat(names, ", ", 1, #names - 1), last = names[#names] })
end

local function CreateArrangePanel()
    local statusLabel = gui.Label{
        classes = {"fg"},
        text = "",
        width = "100%",
        height = "auto",
        halign = "center",
        tmargin = 8,
        textAlignment = "center",
        textWrap = true,
        fontSize = 14,
    }
    local readyButton = gui.Button{
        text = UIText.T("encounter.arrange.ready_button"),
        halign = "center",
        tmargin = 12,
        width = 200,
        height = 40,
        fontSize = 18,
        click = function(element)
            audio.FireSoundEvent("Mouse.Click")
            local state = ArrangeState()
            local key = ArrangeVoterKey()
            local mine = state ~= nil and key ~= nil and (state.ready or {})[key] ~= nil
            EncounterOfTheWeekGame.SetArrangeReady(not mine)
        end,
    }

    local function Refresh()
        local state = ArrangeState()
        if state == nil then
            return
        end
        local key = ArrangeVoterKey()
        local ready = state.ready or {}
        local waiting = {}
        for _, voter in ipairs(ArrangeVoters()) do
            if ready[voter.key] == nil and voter.key ~= key then
                waiting[#waiting + 1] = voter.name
            end
        end
        local left = math.max(0, math.ceil((state.deadline or dmhub.serverTime) - dmhub.serverTime))
        local timeText = UIText.T("encounter.arrange.time_left", { time = string.format("%d:%02d", math.floor(left / 60), left % 60) })
        local mine = key ~= nil and ready[key] ~= nil
        if mine and #waiting > 0 then
            statusLabel.text = UIText.T("encounter.arrange.status_ready_waiting", { names = JoinNames(waiting), time = timeText })
        elseif mine then
            statusLabel.text = UIText.T("encounter.arrange.status_everyone_ready")
        elseif #waiting > 0 then
            statusLabel.text = UIText.T("encounter.arrange.status_also_waiting", { names = JoinNames(waiting), time = timeText })
        else
            statusLabel.text = UIText.T("encounter.arrange.status_not_ready", { time = timeText })
        end
        readyButton.text = cond(mine, UIText.T("encounter.arrange.not_ready_button"), UIText.T("encounter.arrange.ready_button"))
    end

    local panel = gui.Panel{
        --an explicit backing: the HUD layer this mounts in does not render the
        --themed panel surfaces, and the text has to read over the map.
        classes = {"border"},
        bgimage = "panels/square.png",
        bgcolor = "#0c0f14e6",
        width = 560,
        height = "auto",
        --at the top, clear of the starting area the camera centres on. Not at
        --the bottom: it covered the action bar's menus and cast prompt, and
        --heroes may Catch Breath / raise Null Field while arranging.
        halign = "center",
        valign = "top",
        tmargin = 80,
        flow = "vertical",
        hpad = 20,
        vpad = 16,
        borderBox = true,
        cornerRadius = 8,
        borderWidth = 1,
        thinkTime = 0.5,
        think = function(element)
            Refresh()
        end,
        create = function(element)
            Refresh()
        end,
        children = {
            gui.Label{
                classes = {"info"},
                text = UIText.T("encounter.arrange.title"),
                width = "100%",
                height = "auto",
                halign = "center",
                textAlignment = "center",
                fontSize = 22,
                fontWeight = "bold",
                uppercase = true,
            },
            gui.Label{
                classes = {"fg"},
                text = cond(ArrangeHeroesWin(ArrangeState() or {}),
                    UIText.T("encounter.arrange.intro"), UIText.T("encounter.arrange.intro_lost")),
                width = "100%",
                height = "auto",
                halign = "center",
                tmargin = 8,
                textAlignment = "center",
                textWrap = true,
                fontSize = 16,
            },
            gui.Label{
                classes = {"fg"},
                text = UIText.T("encounter.arrange.prepare_hint"),
                width = "100%",
                height = "auto",
                halign = "center",
                tmargin = 4,
                textAlignment = "center",
                textWrap = true,
                fontSize = 14,
                opacity = 0.8,
            },
            statusLabel,
            readyButton,
        },
    }
    return panel
end

--Tiles of room kept round the heroes when the view frames them.
EncounterOfTheWeekGame.HERO_FRAME_MARGIN = 3

--- The view that shows every hero on this map, zoomed out, and none of the
--- black past the map's edge (David, 2026-11-29): the heroes' squares plus a
--- margin, widened to the screen's shape, then shrunk and slid until the
--- whole screen (not just the part between the docks; in a map window on
--- the table, the window) is on the map. If the
--- heroes spread wider than the map allows, the map's edge wins. World units,
--- the shape dmhub.FrameMapArea{world} takes; nil when there are no heroes
--- here or the view cannot be read. A pure function of its arguments.
--- @param heroes {x: number, y: number, size: number}[] tile locs (size in tiles)
--- @param map {x1: number, y1: number, x2: number, y2: number} the area to stay inside (the encounter's region, else the map's dimensions) in tiles, x2/y2 exclusive
--- @param usable {x1: number, y1: number, x2: number, y2: number} dmhub.cameraUsableBounds
--- @param full {x1: number, y1: number, x2: number, y2: number} dmhub.cameraBounds
--- @param margin number tiles round the heroes
--- @return nil|{x1: number, y1: number, x2: number, y2: number}
function EncounterOfTheWeekGame.HeroFrame(heroes, map, usable, full, margin)
    if #heroes == 0 then
        return nil
    end
    local uw, uh = usable.x2 - usable.x1, usable.y2 - usable.y1
    if uw <= 0 or uh <= 0 then
        return nil
    end
    --a tile's square in world units runs from x - 0.5 to x + 0.5.
    local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
    for _, h in ipairs(heroes) do
        local s = math.max(1, h.size or 1)
        x1 = math.min(x1, h.x - 0.5)
        y1 = math.min(y1, h.y - 0.5)
        x2 = math.max(x2, h.x - 0.5 + s)
        y2 = math.max(y2, h.y - 0.5 + s)
    end
    x1, y1, x2, y2 = x1 - margin, y1 - margin, x2 + margin, y2 + margin
    --widen the short side to the usable view's shape, about the middle.
    local aspect = uw / uh
    local cx, cy = (x1 + x2) / 2, (y1 + y2) / 2
    local w, h = x2 - x1, y2 - y1
    if w / h < aspect then w = h * aspect else h = w / aspect end
    --the whole screen round that usable view, as fractions of it.
    local left, right = (usable.x1 - full.x1) / uw, (full.x2 - usable.x2) / uw
    local below, above = (usable.y1 - full.y1) / uh, (full.y2 - usable.y2) / uh
    local mx1, my1, mx2, my2 = map.x1 - 0.5, map.y1 - 0.5, map.x2 - 0.5, map.y2 - 0.5
    local fw, fh = w * (1 + left + right), h * (1 + below + above)
    local shrink = math.min(1, (mx2 - mx1) / fw, (my2 - my1) / fh)
    w, h, fw, fh = w * shrink, h * shrink, fw * shrink, fh * shrink
    --slide the whole screen onto the map.
    local fx1 = cx - w / 2 - left * w
    local fy1 = cy - h / 2 - below * h
    fx1 = math.max(mx1, math.min(fx1, mx2 - fw))
    fy1 = math.max(my1, math.min(fy1, my2 - fh))
    local ux1, uy1 = fx1 + left * w, fy1 + below * h
    return { x1 = ux1, y1 = uy1, x2 = ux1 + w, y2 = uy1 + h }
end

--Bumped by every FrameHeroes call, so a newer framing stops a glide. (A
--field, not a local: this file's main chunk is at Lua's 200-local limit.)
EncounterOfTheWeekGame.frameGeneration = 0

--- Glide the view from where it is to frame over duration seconds, easing in
--- and out. Size changes geometrically so the zoom reads as steady.
--- @param frame {x1: number, y1: number, x2: number, y2: number} world units
--- @param duration number seconds
function EncounterOfTheWeekGame.GlideToFrame(frame, duration)
    local start = dmhub.cameraUsableBounds
    local generation = EncounterOfTheWeekGame.frameGeneration
    local sx, sy = (start.x1 + start.x2) / 2, (start.y1 + start.y2) / 2
    local sw, sh = start.x2 - start.x1, start.y2 - start.y1
    local ex, ey = (frame.x1 + frame.x2) / 2, (frame.y1 + frame.y2) / 2
    local ew, eh = frame.x2 - frame.x1, frame.y2 - frame.y1
    if sw <= 0 or sh <= 0 or duration <= 0 then
        dmhub.FrameMapArea{ world = frame }
        return
    end
    local began = dmhub.Time()
    dmhub.Coroutine(function()
        while true do
            if mod.unloaded or generation ~= EncounterOfTheWeekGame.frameGeneration then
                return
            end
            local t = math.min(1, (dmhub.Time() - began) / duration)
            local k = t * t * (3 - 2 * t)
            local cx, cy = sx + (ex - sx) * k, sy + (ey - sy) * k
            local w = sw * (ew / sw) ^ k
            local h = sh * (eh / sh) ^ k
            dmhub.FrameMapArea{ world = { x1 = cx - w / 2, y1 = cy - h / 2, x2 = cx + w / 2, y2 = cy + h / 2 } }
            if t >= 1 then
                return
            end
            coroutine.yield(0.01)
        end
    end)
end

--- Frame every hero on this map (EncounterOfTheWeekGame.HeroFrame). Falls
--- back to centring on the start area when there are no heroes to frame.
--- @param anchor nil|{x: number, y: number} the start area, for the fallback
--- @param glide nil|number seconds to glide there; nil moves at once
function EncounterOfTheWeekGame.FrameHeroes(anchor, glide)
    EncounterOfTheWeekGame.frameGeneration = EncounterOfTheWeekGame.frameGeneration + 1
    local framed = false
    pcall(function()
        local heroes = {}
        for _, token in ipairs(dmhub.allTokens) do
            local ok = false
            pcall(function()
                ok = token.valid and not token.despawned and token.properties ~= nil and token.properties:IsHero()
            end)
            if ok then
                local loc = token.loc
                heroes[#heroes + 1] = { x = loc.x, y = loc.y, size = token.tileSize or 1 }
            end
        end
        --in a map window on the table only the window shows the map, and
        --the table covers the rest of the camera's view.
        local usable = dmhub.cameraUsableBounds
        local full = dmhub.cameraBounds
        local windowed = false
        pcall(function() windowed = Tabletop.LiveWindowId() ~= nil end)
        if windowed then
            full = usable
        end
        --a map's dimensions can run well past its art into empty black, so
        --keep to the encounter's region where it has one.
        local bounds = game.currentMap.dimensions
        pcall(function()
            local r = EncounterOfTheWeekGame.PlayArea().region
            if r ~= nil then
                --regions are inclusive tile ranges.
                bounds = { x1 = math.min(r.x1, r.x2), y1 = math.min(r.y1, r.y2),
                    x2 = math.max(r.x1, r.x2) + 1, y2 = math.max(r.y1, r.y2) + 1 }
            end
        end)
        local frame = EncounterOfTheWeekGame.HeroFrame(heroes, bounds,
            usable, full, EncounterOfTheWeekGame.HERO_FRAME_MARGIN)
        if frame ~= nil then
            if glide ~= nil then
                EncounterOfTheWeekGame.GlideToFrame(frame, glide)
            else
                dmhub.FrameMapArea{ world = frame }
            end
            framed = true
        end
    end)
    if not framed and anchor ~= nil then
        dmhub.CenterOnLoc{ x = anchor.x, y = anchor.y, smooth = true }
    end
end

--Show the arrangement panel to every player with heroes while the heroes
--are arranging, and take it down when the arrangement ends or combat is
--already running (Y8US7UC9, EZ5XMXFA: the panel blocked the action bar).
--An arrangement always ends before the queue is created, so an "arranging"
--doc with a live queue is stale.
local function UpdateArrangePanel()
    local state = ArrangeState()
    local queue = dmhub.initiativeQueue
    local want = (EncounterOfTheWeekGame.IsEotwGame() or m_devEncounter) and state ~= nil
        and state.phase == "arranging" and ArrangeVoterKey() ~= nil
        and (queue == nil or queue.hidden)
    local shown = m_arrangePanel ~= nil and m_arrangePanel.valid
    if want and not shown then
        if GameHud.instance ~= nil and GameHud.instance.parentPanel ~= nil then
            m_arrangePanel = CreateArrangePanel()
            GameHud.instance.parentPanel:AddChild(m_arrangePanel)
            --bring the heroes into view: that is where the moving happens.
            --Usually already there from the Draw Steel banner's glide.
            if not EncounterOfTheWeekGame.CameraPansOff() then
                pcall(function()
                    EncounterOfTheWeekGame.FrameHeroes(StartZoneAnchor(), 1)
                end)
            end
        end
    elseif not want and shown then
        ---@cast m_arrangePanel -nil
        m_arrangePanel:DestroySelf()
        m_arrangePanel = nil
    end
end

--Seconds the view takes to glide in to the heroes as the Draw Steel banner
--comes up.
EncounterOfTheWeekGame.BANNER_GLIDE = 2.5

--Every client: when the Draw Steel banner that starts combat appears, glide
--in to the heroes while it plays (Lisa, 2026-11-30), rather than waiting for
--the roll. A per-round reroll banner (combat already running) is left alone.
dmhub.Coroutine(function()
    local wasActive = false
    while true do
        coroutine.yield(0.1)
        if mod.unloaded then
            return
        end
        local active = false
        pcall(function() active = Encounter.DrawSteelBannerActive() end)
        if active and not wasActive then
            local queue = dmhub.initiativeQueue
            if (EncounterOfTheWeekGame.IsEotwGame() or m_devEncounter)
                and (queue == nil or queue.hidden)
                and not EncounterOfTheWeekGame.CameraPansOff() then
                pcall(function()
                    EncounterOfTheWeekGame.FrameHeroes(StartZoneAnchor(), EncounterOfTheWeekGame.BANNER_GLIDE)
                end)
            end
        end
        wasActive = active
    end
end)

--The per-client driver: a cheap 1s poll self-heals across Lua reloads, the
--late IsEotwGame flip (the host stamps the doc during setup), and map loads.
dmhub.Coroutine(function()
    --One step's error must not stop the others. Each distinct error is logged
    --once per Lua load, as the driver runs every second.
    local logged = {}
    local function Step(name, fn)
        local ok, err = pcall(fn)
        if not ok then
            local line = string.format("EotW: %s failed: %s", name, tostring(err))
            if not logged[line] then
                logged[line] = true
                printf("%s", line)
            end
        end
    end

    while true do
        coroutine.yield(1)
        if mod.unloaded then
            ClearStartZoneConfinement()
            return
        end
        Step("Director UI hatch", UpdateDirectorUIHatch)
        --EotW allows no undo but Turn Rewind: the ordinary undo stack is per client
        --and blind to other players' writes, so one Ctrl+Z could delete the whole
        --combat (FM2VP7AK). Follows IsEotwGame, so it lifts when an authoring test ends.
        Step("undo lock", function()
            local want = EncounterOfTheWeekGame.IsEotwGame()
            if dmhub.undoDisabled ~= want then
                dmhub.undoDisabled = want
            end
        end)
        Step("start zone", UpdateStartZoneConfinement)
        Step("arrange panel", UpdateArrangePanel)
        Step("busy mirror", UpdateBusyMirror)
        Step("victory cancel", function() EncounterOfTheWeekGame.CancelCastsOnVictory() end)
        --a won series part going straight on to the next one in this game.
        --Before the conclusion: on the tick the host's new part arrives, the
        --conclusion would read the new part with the old part's outcome and
        --send this player home over it (XVBYZ89V).
        Step("next-part tick", function() Series.ContinueTick() end)
        Step("encounter conclusion", UpdateEncounterConclusion)
        Step("play clock", UpdatePlayClock)
        Step("analytics run", EnsureAnalyticsRun)
        Step("analytics phase", MirrorAnalyticsPhase)
        Step("map script", function() EncounterOfTheWeekGame.EnsureMapScriptRunning() end)
        --an authoring test waiting to be set up after its player-host refresh.
        Step("pending test", function() EncounterOfTheWeekGame.ConsumePendingTest() end)
        --a montage turn that is this user's to roll (the stage's own think
        --also polls this; the driver is the backstop when the stage is not
        --mounted yet).
        Step("montage tick", function()
            local montage = rawget(_G, "EncounterMontage")
            if montage ~= nil then
                montage.ClientTick()
                local negotiation = rawget(_G, "EncounterNegotiation")
                if negotiation ~= nil then
                    negotiation.ClientTick()
                end
            end
        end)
        --zones the script revealed: this client's zone overlay shows them.
        Step("revealed zones", function()
            local zones = rawget(_G, "EncounterZones")
            if zones ~= nil then
                zones.ClientTick()
            end
        end)
    end
end)

--Note the outcome this client's Proceed is leaving. The host's own press
--tears combat down at once, and the 1s conclusion watcher only notes an
--outcome while the queue is up: without this the host was never sent home
--and the win never reached town (64ZUS6XT). The live queue is read first;
--once combat is gone (a held screen) the shown screen's outcome stands in.
function Series.NoteLocalProceedOutcome()
    pcall(function()
        local live = nil
        local outcome = nil
        local queue = dmhub.initiativeQueue
        if queue ~= nil then
            local l = queue:try_get("liveEncounter")
            if type(l) == "table" then
                live = l
                outcome = l:GetAwardedOutcome()
            end
        end
        if outcome == nil then
            local snapshot = DSVictoryScreen.GetShownSnapshot()
            if snapshot ~= nil then
                outcome = cond(snapshot.outcome == "defeat", "defeat", "victory")
            end
        end
        if outcome ~= nil then
            Series.NoteOutcome(live, outcome)
        end
    end)
end

--Open the victory screen's Proceed button to every player in an EotW game.
--The HOST pressing runs the normal Director teardown (battle log, role
--history, analytics are Director-gated); a PLAYER pressing relays the
--request through the state doc for the host tick to execute. pcall: a core
--codex without the hook keeps the Director-only button.
--
--The screen is dismissed PER CLIENT: it stays up on this client, whatever
--the other clients or the host do, until the local user presses Proceed
--(holdUntilLocalProceed). Only that press releases this client's auto-exit.
pcall(function()
    DSVictoryScreen.RegisterProceedOverride{
        canProceed = function()
            --an observer gets the button once a player has ended the combat.
            return EncounterOfTheWeekGame.IsEotwGame() and not EncounterNarrative.LocalUserIsObserver()
        end,
        holdUntilLocalProceed = function()
            --once this user has pressed Proceed the screen may close with
            --the queue as normal (that close is what triggers the exit).
            return EncounterOfTheWeekGame.IsEotwGame() and not m_localProceeded
        end,
        proceed = function(defaultProceed, alreadyEnded)
            if not EncounterOfTheWeekGame.IsEotwGame() then
                return false
            end
            if not alreadyEnded and EncounterNarrative.LocalUserIsObserver() then
                return true
            end
            m_localProceeded = true
            if alreadyEnded then
                --combat was torn down while this screen was held; the
                --driver below exits now that the local press has happened.
                Series.NoteLocalProceedOutcome()
                return true
            end
            --the HOST (a player host: real hosting status, presented as a
            --player) falls through to the default teardown -- battle log,
            --role history and analytics must run on the host machine. A
            --Proceed pressed before the automatic Victory award awards first.
            if IsDMOrPlayerHost() then
                pcall(function()
                    local live = dmhub.initiativeQueue:try_get("liveEncounter")
                    if type(live) == "table" and live:GetAwardedOutcome() == "victory" then
                        AutoAwardVictories(live, true)
                    end
                end)
                --after the award, so the Victory is recorded for town too.
                Series.NoteLocalProceedOutcome()
                --a test fight is not a real one: end it without the
                --default teardown's battle log and analytics.
                if EncounterOfTheWeekGame.IsTestPlayer() then
                    EncounterOfTheWeekGame.EndTestCombat()
                    return true
                end
                return false
            end
            --the host may tear combat down before this client's watcher runs.
            Series.NoteLocalProceedOutcome()
            local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
            doc:BeginChange()
            doc.data.proceedRequested = dmhub.serverTime
            doc:CompleteChange("Encounter of the Week: proceed requested", {undoable = false})
            return true
        end,
    }
end)

--- the map's journal encounter ----------------------------------------

--Find the [[encounter]] island on this map's journal. Encounters harvested
--from info bubbles are on the current map by construction; document-sourced
--ones are kept only when the document lives in the map's own journal folder
--(parentFolder chain rooted at the map id), so a rules doc that happens to
--embed an encounter can never be picked up.
--
--On a SERIES map every part has its own script and its own island, so only
--the documents of the part being played count (EncounterMontage.ScriptDocuments),
--and info-bubble encounters never do. FindMapScript itself falls back on this
--for a map with no script document, hence the re-entry guard.
local m_findingMapEncounter = false

--A fight with variants: the first [[encounter]] island whose "When" line
--holds for the story so far, under the fight beat the party reached. nil
--when no island has a "When" line and the script has only one fight (the
--map's first island is then the fight, as it always was).
function Series.GatedIslandEntry(script)
    local beat = EncounterOfTheWeekGame.FightBeat(script)
    local fights = EncounterOfTheWeekGame.FightCount(script)
    local gated = false
    for _, island in ipairs((beat ~= nil and beat.islands) or {}) do
        if island.gate ~= nil then
            gated = true
        end
    end
    local reinforcements = rawget(_G, "EncounterReinforcements")
    if reinforcements == nil or beat == nil or #(beat.islands or {}) == 0 then
        return nil
    end
    --a branching script's fights each sit under their own beat, so the
    --island must come from the beat reached even when none is gated.
    if not gated and fights < 2 then
        return nil
    end
    local story = EncounterMontage.Story()
    local chosen = nil
    for _, island in ipairs(beat.islands) do
        if island.gate == nil or EncounterScript.EvalStoryCondition(island.gate.cond, story) then
            chosen = island
            break
        end
    end
    chosen = chosen or beat.islands[1]
    local encounter, tag = reinforcements.IslandEncounter(script, chosen)
    if encounter == nil then
        return nil
    end
    local src = script.parse.sources ~= nil and script.parse.sources[chosen.line] or nil
    return { encounter = encounter, richEncounter = tag, docid = src ~= nil and src.docid or nil }
end

local function FindMapEncounter()
    local partDocs = nil
    local gatedEntry = nil
    local montage = rawget(_G, "EncounterMontage")
    if not m_findingMapEncounter and montage ~= nil and montage.ScriptDocuments ~= nil then
        m_findingMapEncounter = true
        pcall(function()
            local script = montage.FindMapScript()
            --an adventure chapter (AdventureRunner.lua) fights only its own
            --islands too: the map's journal is the Director's, not the chapter's.
            if #(script.seriesParts or {}) > 0 or script.chapter ~= nil then
                partDocs = montage.ScriptDocuments(script)
            end
            gatedEntry = Series.GatedIslandEntry(script)
        end)
        m_findingMapEncounter = false
    end
    if gatedEntry ~= nil then
        return gatedEntry
    end

    --hostAccess: EotW games are directorless, so the host's dmhub.isDM is false
    --and the map's journal folder is not in their viewing roots -- without this
    --the encounter is invisible to the very client that has to spawn it.
    local entries = Encounter.GetEncountersOnCurrentMap(true)
    local mapid = game.currentMapId
    local docsTable = dmhub.GetTable("documents") or {}
    for _,entry in ipairs(entries) do
        if partDocs ~= nil then
            if entry.docid ~= nil and partDocs[entry.docid] then
                return entry
            end
        elseif entry.bubbleid ~= nil then
            return entry
        elseif entry.docid ~= nil then
            local doc = docsTable[entry.docid]
            if doc ~= nil and CustomDocument.IsDocInAccessibleRoot(doc, { [mapid] = true }) then
                return entry
            end
        end
    end
    return nil
end
EncounterOfTheWeekGame.FindMapEncounter = FindMapEncounter

--- the play area -----------------------------------------------------

--Where this encounter is played, from its island's encounter as drawn in the
--encounter builder: `region`, the rectangle of the map the fight is bounded
--to ({x1, y1, x2, y2}, tiles, inclusive), and `startLocs`, the tiles heroes
--start on (core.Loc on the current map). Either may be nil/empty: no region
--= the whole map; no start tiles = the map's Start zone. This is what lets a
--series play its parts on different parts of one map. Cached for a couple of
--seconds -- the 1s drivers ask -- and keyed by map and part.
---@class EotwPlayArea
---@field mapid string|nil
---@field part integer
---@field at number when it was worked out (dmhub.Time)
---@field region EncounterRegion|nil
---@field startLocs Loc[]
---@field encounter Encounter|nil the part's island encounter

---@type EotwPlayArea|nil
local m_playArea = nil

--Log, once per map and part, when every hero start tile of the encounter is
--on a floor this map does not have, so they are used on the current floor
--instead. A table field, not a local: this file is at Lua's 200-local limit.
do
    local logged = {}
    function EncounterOfTheWeekGame.LogOrphanedStartLocs(mapid, part, startLocs)
        local key = tostring(mapid) .. "|" .. tostring(part)
        if logged[key] or #startLocs == 0 then
            return
        end
        if Encounter.CountStartLocsOffMap(startLocs) < #startLocs then
            return
        end
        logged[key] = true
        printf("EotW: all %d hero start tiles are on floors this map does not have (floor %s); using them on the current floor", #startLocs, tostring(startLocs[1].floor))
    end
end

local PLAY_AREA_CACHE_SECONDS = 2

--- @return EotwPlayArea
function EncounterOfTheWeekGame.PlayArea()
    local mapid = game.currentMapId
    local part = EncounterOfTheWeekGame.ActivePart()
    local now = dmhub.Time()
    if m_playArea ~= nil and m_playArea.mapid == mapid and m_playArea.part == part
        and now - m_playArea.at < PLAY_AREA_CACHE_SECONDS then
        return m_playArea
    end

    ---@type EotwPlayArea
    local area = { mapid = mapid, part = part, at = now, region = nil, startLocs = {} }
    pcall(function()
        local entry = FindMapEncounter()
        if entry == nil or entry.encounter == nil then
            return
        end
        area.encounter = entry.encounter
        area.region = entry.encounter:GetRegion()
        area.startLocs = Encounter.StartLocsOnCurrentMap(entry.encounter:GetHeroStartLocs(), game.currentFloorIndex)
        EncounterOfTheWeekGame.LogOrphanedStartLocs(mapid, part, entry.encounter:GetHeroStartLocs())
    end)
    --A member cannot read the map's journal folder, where the encounter
    --lives, so it uses the copy the host shared (Series.SharePlayArea).
    local shared = nil
    if area.encounter == nil then
        pcall(function()
            local stamp = mod:GetDocumentSnapshot(STATE_DOC_ID).data.playArea
            if type(stamp) == "table" and stamp.mapid == mapid and stamp.part == part then
                shared = stamp
                if type(stamp.region) == "table" and stamp.region.x1 ~= nil then
                    area.region = { x1 = stamp.region.x1, y1 = stamp.region.y1, x2 = stamp.region.x2, y2 = stamp.region.y2 }
                end
                area.startLocs = Encounter.StartLocsOnCurrentMap(stamp.startLocs, game.currentFloorIndex)
            end
        end)
    end
    --an encounter not found yet is never cached: a freshly installed module's
    --documents land after its map, and a cached miss would place the heroes
    --at the camera even once they had arrived (BBNAFSHD).
    if area.encounter ~= nil or shared ~= nil then
        m_playArea = area
    else
        m_playArea = nil
    end
    return area
end

--Is the tile inside the play area's region (always true with no region)?
function EncounterOfTheWeekGame.InPlayRegion(x, y)
    local region = EncounterOfTheWeekGame.PlayArea().region
    if region == nil then
        return true
    end
    return x >= region.x1 and x <= region.x2 and y >= region.y1 and y <= region.y2
end

--Host (or the authoring test): bound the map to the play area's region for
--the whole game, not just from combat on, so the heroes never see or reach
--the rest of the map. The core restores the original bounds only when told
--(hold) -- an EotW game is thrown away afterwards; an authoring test puts
--them back at its end (ReleasePlayRegion).
--Host: copy the play area's region and start tiles into the state doc. Only
--the host can read the encounter (it lives in the map's journal folder), so
--without this a member's heroes land at its camera with no start area to
--see or move in. Written before RecordSetupReady, which members wait for.
---@param area EotwPlayArea
function Series.SharePlayArea(area)
    if area.encounter == nil then
        return
    end
    local region = area.region
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    doc:BeginChange()
    doc.data.playArea = {
        mapid = area.mapid,
        part = area.part,
        region = region ~= nil and { x1 = region.x1, y1 = region.y1, x2 = region.x2, y2 = region.y2 } or nil,
        startLocs = DeepCopy(area.encounter:GetHeroStartLocs()),
    }
    doc:CompleteChange("Encounter of the Week: the play area", {undoable = false})
end

local function ApplyPlayRegion()
    local area = EncounterOfTheWeekGame.PlayArea()
    pcall(Series.SharePlayArea, area)
    if area.region == nil or area.encounter == nil then
        return
    end
    ElevateToHostPermissions()
    local ok, err = pcall(Encounter.ApplyRegion, area.encounter, { hold = true, anyMap = true })
    DropHostPermissions()
    if ok then
        printf("EotW: the map is bounded to the encounter's region (%d,%d)-(%d,%d)",
            area.region.x1, area.region.y1, area.region.x2, area.region.y2)
    else
        printf("EotW: could not bound the map to the encounter's region: %s", tostring(err))
    end
end
EncounterOfTheWeekGame.ApplyPlayRegion = ApplyPlayRegion

local function ReleasePlayRegion()
    pcall(Encounter.RestoreRegionBounds, game.currentMapId)
    m_playArea = nil
end

--- monster spawning ---------------------------------------------------

--Spawn the start-of-combat monsters from the map's [[encounter]] island,
--scaled to numHeroes, at their banked positions. Mirrors the island's own
--"Place on Map" flow but uses Encounter.SpawnGroupForReal (the combat-grade
--walk: stable slot order, fallback grid instead of silent skips). Wave
--groups are left for reinforcements. Records the spawned charids on the
--island (so its Run Encounter / Save and Remove buttons work) and readies
--the encounter for the combat-setup dialog.
--Returns true if monsters are (now or already) on the map, else false+error.
--options.async: spawn one group per frame in a coroutine instead of all in
--this frame (a big encounter froze the screen for ~0.7 s at the montage's end).
--It then returns false, EncounterOfTheWeekGame.SPAWNING until the coroutine
--has recorded the spawns; call again (each host tick) to learn when it has.
EncounterOfTheWeekGame.SPAWNING = "spawning"
--The async spawn under way: { gameid, mapid, finished }. A table field: this
--file's main chunk is at the 200-local limit.
EncounterOfTheWeekGame.spawnJob = nil
function EncounterOfTheWeekGame.SpawnEncounterMonsters(numHeroes, options)
    --difficulty notches balance for more (or fewer) heroes, or level (DifficultyBalance).
    local extraLevels
    numHeroes, extraLevels = EncounterOfTheWeekGame.DifficultyBalance(numHeroes)
    local entry = FindMapEncounter()
    if entry == nil then
        return false, "This map's journal has no encounter to spawn."
    end

    local richEncounter = entry.richEncounter

    --already spawned (by us or another client)? GetTokenById is nil for
    --deleted AND despawned characters, so stale ids never trip this.
    for _,charid in ipairs(richEncounter:try_get("spawns", {})) do
        if dmhub.GetTokenById(charid) ~= nil then
            return true
        end
    end

    --an async spawn is still placing groups (its spawns are recorded at the end).
    local job = EncounterOfTheWeekGame.spawnJob
    if job ~= nil and not job.finished and job.gameid == dmhub.gameid and job.mapid == game.currentMapId then
        return false, EncounterOfTheWeekGame.SPAWNING
    end

    local async = options ~= nil and options.async == true
    if async then
        job = { gameid = dmhub.gameid, mapid = game.currentMapId, finished = false }
        EncounterOfTheWeekGame.spawnJob = job
        dmhub.Coroutine(function()
            local ok, err = pcall(EncounterOfTheWeekGame.SpawnEncounterGroups, entry, numHeroes, extraLevels, job)
            if not ok then
                printf("EotW: encounter spawn failed: %s", tostring(err))
            end
            job.finished = true
        end)
        return false, EncounterOfTheWeekGame.SPAWNING
    end

    EncounterOfTheWeekGame.SpawnEncounterGroups(entry, numHeroes, extraLevels, nil)
    return true
end

--The body of SpawnEncounterMonsters: place every non-wave group, then record
--the spawns on the island. With a job (inside a coroutine), yields a frame
--after each group and gives up if the game or map changed meanwhile.
function EncounterOfTheWeekGame.SpawnEncounterGroups(entry, numHeroes, extraLevels, job)
    local richEncounter = entry.richEncounter
    Encounter.SetReadiedEncounter(entry.encounter)

    local spawns = {}
    --every spawned token tagged with its (group, slot), so monsters saved riding
    --another monster get seated once the whole encounter is down.
    local mountEntries = {}
    --what each group placed, so heroes joining late can be met with more
    --(EncounterOfTheWeekGame.RebalanceForLateHeroes).
    local balance = { heroes = numHeroes, extraLevels = extraLevels, part = tostring(EncounterOfTheWeekGame.ActivePart()), groups = {} }
    for groupIndex,group in ipairs(entry.encounter.groups) do
        if job ~= nil and #spawns > 0 then
            coroutine.yield()
            if mod.unloaded or dmhub.gameid ~= job.gameid or game.currentMapId ~= job.mapid then
                printf("EotW: the encounter spawn stopped: the game or map changed")
                return
            end
        end
        if group.wave == nil and Encounter.AdjustedGroupCount(group, numHeroes) > 0 then
            local anchor = (group.spawnlocs or {})[1] or dmhub.cameraPosition
            local groupid, charids, entries = Encounter.SpawnGroupForReal(EncounterOfTheWeekGame.HiddenNotInvisible(group), numHeroes, anchor)
            local counts = {}
            for monsterid, quantity in pairs(group.monsters or {}) do
                counts[monsterid] = Encounter.AdjustedMonsterQuantity(group, monsterid, quantity, numHeroes)
            end
            balance.groups[EncounterOfTheWeekGame.BalanceGroupKey(groupIndex)] = { groupid = groupid, counts = counts }
            for _,charid in ipairs(charids) do
                spawns[#spawns+1] = charid
            end
            for _,e in ipairs(entries) do
                mountEntries[#mountEntries+1] = { group = groupIndex, slot = e.slot, token = e.token }
            end
        end
    end

    --monsters that fled the previous part of a series (the encounter's
    --"Monsters Fled from Last Fight" script and Stragglers Zone).
    local fledOk, fled = pcall(EncounterReinforcements.SpawnRetreatedJoining, entry.encounter, numHeroes,
        ((entry.encounter.groups[1] or {}).spawnlocs or {})[1])
    if fledOk then
        for _, charid in ipairs(fled) do
            spawns[#spawns+1] = charid
        end
    else
        printf("EotW: the monsters that fled an earlier part failed to join: %s", tostring(fled))
    end

    entry.encounter:RestoreMounts(mountEntries)

    --level the monsters for the party's Level (and Challenge Mode's full
    --party); remembered so heroes joining late can re-level them.
    EncounterOfTheWeekGame.ApplyLevelBoost(spawns, EncounterOfTheWeekGame.LevelBoost(extraLevels), "spawn")
    balance.monsters = spawns

    --frames have passed in an async spawn, and a journal update in between
    --replaces the island's annotation object: record on the current one.
    if job ~= nil then
        local fresh = FindMapEncounter()
        if fresh ~= nil and fresh.richEncounter ~= nil then
            richEncounter = fresh.richEncounter
        end
    end
    richEncounter.spawns = spawns
    richEncounter:UploadDocument()
    game.UpdateCharacterTokens()

    EncounterOfTheWeekGame.RecordSpawnBalance(balance)
end

--- hero placement -----------------------------------------------------

--Bring a placed hero up to a FULL Level, keeping the Level they have.
--
--Heroes Level up in Blackbottom (the Training Grounds, or a respite before
--those are built), so a town hero plays at its own Level. Until 2026-11-04
--this clamped every hero to exactly Level 1, because the weekly encounter
--is tuned for a Level-1 party; that clamp is off (David's decision). The
--monsters are leveled to the party instead: see LevelDelta / ApplyLevelBoost.
--What remains is the "slow start" track: Draw Steel's level 1 with
--extraLevelInfo.encounter = 1..4 (the "First Encounter".."Fourth
--Encounter" rungs) grants only part of a level-1 hero's features, and
--clearing .encounter promotes such a hero to a full Level.
--The owner's original hero (in their lobby game or campaign) is never
--touched: this runs on the pasted duplicate that lives in the EotW game.
--Mirrors the character builder's level dropdown (Draw Steel Character
--Builder/CharacterPanel.lua).
local function NormalizeHeroLevel(token)
    local props = token.properties
    if props == nil then
        return
    end

    --decide first, so a hero with nothing to fix (every well-authored pregen
    --and town hero) costs nothing and leaves no upload behind.
    local extra = props:ExtraLevelInfo()
    if extra.encounter == nil then
        return
    end

    token:ModifyProperties{
        --setup, not a player action: an undo must not put the hero back on
        --the slow-start track.
        description = "Encounter of the Week: full level",
        undoable = false,
        execute = function()
            --the field existed, so this is the stored table and not
            --try_get's throwaway default; write it back to persist the
            --clear.
            local info = props:ExtraLevelInfo()
            info.encounter = nil
            props.extraLevelInfo = info
        end,
    }
end

--Detach the pasted copy from the engine's lobby hero sync. CreateHero
--stamps every lobby hero with properties.originalid (its lobby charid) and
--properties.creatorid (its owner); both ride inside properties, so the paste
--carries them into the EotW copy. With them present, the engine periodically
--saves the owner's primary character to char-cache/{originalid}.json
--(CharacterToken.SaveLocally, gated by creatorid == me) and the next lobby
--load PUTs that file over the ORIGINAL lobby hero (SerializedCharacterInfo.
--LoadLocally) -- which is how EotW stamina, recoveries, conditions and the
--level-1 clamp leaked home (ticket 3GJJQYJV). That sync is right for campaign
--copies and wrong for a disposable weekly copy, so clear both stamps here.
--creatorid is the gate, originalid the file name: clear BOTH, since a copy
--with creatorid but no originalid would save to a nameless file.
local function DetachFromLobbySync(token)
    local props = token.properties
    if props == nil then
        return
    end

    local hasOriginal = props:try_get("originalid") ~= nil
    local hasCreator = props:try_get("creatorid") ~= nil
    if not (hasOriginal or hasCreator) then
        return
    end

    token:ModifyProperties{
        description = "Encounter of the Week: detach from lobby hero",
        undoable = false,
        execute = function()
            props.originalid = nil
            props.creatorid = nil
        end,
    }
end

--Claim a freshly pasted hero for the local player: owner, default (friendly)
--party. Cross-game pastes by the DM arrive ownerless and partyless (which
--reads as a hostile NPC), and module pregens carry whatever the author had,
--so both get the same fix-up. Retries briefly: pasted characters can take a
--tick to become resolvable.
local function ClaimPastedHero(charid, description)
    dmhub.Coroutine(function()
        for i = 1, 50 do
            if mod.unloaded then
                return
            end
            local token = dmhub.GetCharacterById(charid)
            if token ~= nil then
                --partyId FIRST: its setter force-writes ownerId = "PARTY" as
                --a side effect, so setting it after ownerId would clobber the
                --player's ownership. The ownerId setter preserves partyid.
                token.partyId = GetDefaultPartyID()
                token.ownerId = dmhub.loginUserid
                token:UploadToken(description or "Encounter of the Week hero")
                --properties patches, issued after the token upload: cut the
                --copy loose from the lobby hero it was pasted from, then
                --finish a slow-start hero's level (NormalizeHeroLevel).
                DetachFromLobbySync(token)
                NormalizeHeroLevel(token)
                return
            end
            coroutine.yield(0.1)
        end
        printf("EotW: pasted hero %s never resolved; ownership not set", tostring(charid))
    end)
end

--Block (yielding; callers run inside a coroutine) until every pasted charid
--resolves in the local game mirror, then materialize their live token
--objects. A paste round-trips through the game server before it appears in
--gameDetails, so immediately after a paste call the new characters are
--INVISIBLE to the next paste's vacancy scan (charactersByLoc only holds live
--token objects) -- pasting again without this wait stacks heroes on the
--anchor tile. UpdateCharacterTokens alone is NOT enough: it reads the same
--mirror, so before the server echo it has nothing to materialize.
local function WaitForPastedCharacters(charids)
    if charids == nil or #charids == 0 then
        return
    end
    for _ = 1, 50 do
        if mod.unloaded then
            return
        end
        local allResolved = true
        for _,charid in ipairs(charids) do
            if dmhub.GetCharacterById(charid) == nil then
                allResolved = false
                break
            end
        end
        if allResolved then
            break
        end
        coroutine.yield(0.1)
    end
    --create the live token objects at their tiles (registers them in the
    --engine's occupancy map, which the next paste's vacancy scan reads).
    game.UpdateCharacterTokens()
end

--Start-zone tiles ordered by distance from the anchor (ties by x then y):
--the shared spreading order every client agrees on.
local function StartZoneTilesByDistance(anchor)
    local tiles = StartZoneLocs()
    local ax, ay = anchor.x, anchor.y
    table.sort(tiles, function(a, b)
        local da = (a.x - ax) * (a.x - ax) + (a.y - ay) * (a.y - ay)
        local db = (b.x - ax) * (b.x - ax) + (b.y - ay) * (b.y - ay)
        if da ~= db then
            return da < db
        end
        if a.x ~= b.x then
            return a.x < b.x
        end
        return a.y < b.y
    end)
    return tiles
end

--The nth (1-based) tile in ordered that no token occupies, or nil.
local function NthFreeStartTile(ordered, n)
    local count = 0
    for _,loc in ipairs(ordered) do
        if game.GetTokensAtLoc(loc) == nil then
            count = count + 1
            if count == n then
                return loc
            end
        end
    end
    return nil
end

--The free Start-zone tile nearest loc, or nil when the map has no Start
--zone or it is full. Used by the montage runtime to seat an ally beside
--its hero (EncounterMontage.lua).
function EncounterOfTheWeekGame.FreeStartTileNear(loc)
    if loc == nil then
        return nil
    end
    return NthFreeStartTile(StartZoneTilesByDistance(loc), 1)
end

--how long to wait for other clients' pastes to echo back before checking
--for stacked heroes, and how many check/repair rounds to run.
local UNSTACK_WAIT = 1.0
local UNSTACK_ROUNDS = 3

--Tile-set key for a Loc, so tiles can be looked up by position. A Loc
--exposes its floor as .floor (core.Loc{floorIndex=...} constructs it, but
--the field reads back as .floor).
local function LocKey(loc)
    return string.format("%d,%d,%d", math.floor(loc.x), math.floor(loc.y), loc.floor or 0)
end

--Every hero token on the current map standing outside the Start zone, sorted
--by charid: the shared order every client agrees on when spreading them
--back in. startSet is keyed by LocKey.
local function HeroesOutsideStartZone(startSet)
    local ids = {}
    for _,token in ipairs(dmhub.allTokens) do
        if token.valid and token.playerControlled and token.properties ~= nil then
            local isHero = false
            pcall(function() isHero = token.properties:IsHero() end)
            if isHero and not startSet[LocKey(token.loc)] then
                ids[#ids+1] = token.charid
            end
        end
    end
    table.sort(ids)
    return ids
end

--Repair heroes this client just pasted that did not end up alone on a
--Start-zone tile.
--
--Outside the zone: the engine's paste fans out from the anchor by distance
--alone (anchor, its neighbours, then rings), with no idea a markup zone
--exists, so a zone narrower than a 3x3 block around the anchor -- a
--corridor, an L -- spills heroes over its edge. SeatPastedHeroes fixes this
--client's before arrival; this is the backstop. Every such hero (any
--client's) is ranked by charid and takes that rank's free Start-zone tile.
--
--Stacked: the paste's vacancy scan cannot see a paste another client sent
--in the same instant (both echo back after both have chosen), so two
--arrivals can land on the anchor tile together. After the echoes land every
--client sees the same pile, so the repair is deterministic: the lowest
--charid keeps the tile and each other member takes the next free Start-zone
--tile in the shared distance order -- two clients repairing the same pile at
--once therefore pick different tiles.
--
--Re-checks a few times to catch echoes that arrive late. Yields; runs
--inside PlaceMyHeroes' coroutine.
local function UnstackPlacedHeroes(charids, anchor)
    if charids == nil or #charids == 0 then
        return
    end
    local ordered = StartZoneTilesByDistance(anchor)
    if #ordered == 0 then
        --no Start zone: nothing to spread across.
        return
    end
    local startSet = {}
    for _,loc in ipairs(ordered) do
        startSet[LocKey(loc)] = true
    end

    for _ = 1, UNSTACK_ROUNDS do
        coroutine.yield(UNSTACK_WAIT)
        if mod.unloaded then
            return
        end
        game.UpdateCharacterTokens()

        local moved = false
        local outside = nil
        for _,charid in ipairs(charids) do
            local token = dmhub.GetCharacterById(charid)
            if token ~= nil and not startSet[LocKey(token.loc)] then
                outside = outside or HeroesOutsideStartZone(startSet)
                local rank = 0
                for i,id in ipairs(outside) do
                    if id == charid then
                        rank = i
                    end
                end
                local dest = rank > 0 and NthFreeStartTile(ordered, rank) or nil
                if dest ~= nil then
                    printf("EotW: hero %s landed outside the Start zone at %s; moving it to %s", charid, tostring(token.loc), tostring(dest))
                    token:ChangeLocation(dest.withGroundAltitude)
                    moved = true
                else
                    printf("EotW: hero %s is outside the Start zone but it has no free tile", charid)
                end
            elseif token ~= nil then
                local stacked = game.GetTokensAtLoc(token.loc) or {}
                if #stacked > 1 then
                    local ids = {}
                    for _,t in ipairs(stacked) do
                        ids[#ids+1] = t.charid
                    end
                    table.sort(ids)
                    local rank = 0
                    for i,id in ipairs(ids) do
                        if id == charid then
                            rank = i - 1
                        end
                    end
                    if rank > 0 then
                        local dest = NthFreeStartTile(ordered, rank)
                        if dest ~= nil then
                            printf("EotW: hero %s shares %s with %d other token(s); moving it to %s", charid, tostring(token.loc), #stacked - 1, tostring(dest))
                            token:ChangeLocation(dest.withGroundAltitude)
                            moved = true
                        else
                            printf("EotW: hero %s is stacked but the Start zone has no free tile", charid)
                        end
                    end
                end
            end
        end

        if not moved then
            return
        end
    end
end

--Move each hero this client just pasted that landed outside the Start zone
--onto a free Start-zone tile, nearest the anchor first. The paste fans out
--from the anchor with no idea the zone exists, so a narrow zone spills
--heroes over its edge. PlaceMyHeroes runs this before the arrival is
--recorded, so no one sees the spill and then a jump; UnstackPlacedHeroes is
--the backstop. Returns true when it moved anyone. A table field, not a
--local: this file is at Lua's 200-local limit.
function EncounterOfTheWeekGame.SeatPastedHeroes(charids, anchor)
    if charids == nil or #charids == 0 or anchor == nil then
        return false
    end
    local ordered = StartZoneTilesByDistance(anchor)
    if #ordered == 0 then
        return false
    end
    local startSet = {}
    for _,loc in ipairs(ordered) do
        startSet[LocKey(loc)] = true
    end

    --tiles are only walked forward, so a tile given to one hero is never
    --offered again even before its move shows in the occupancy map.
    local nextTile = 1
    local moved = false
    for _,charid in ipairs(charids) do
        local token = dmhub.GetCharacterById(charid)
        if token ~= nil and token.valid and not startSet[LocKey(token.loc)] then
            local dest = nil
            while dest == nil and nextTile <= #ordered do
                local loc = ordered[nextTile]
                nextTile = nextTile + 1
                if game.GetTokensAtLoc(loc) == nil then
                    dest = loc
                end
            end
            if dest == nil then
                printf("EotW: hero %s landed outside the Start zone and the zone has no free tile", charid)
            else
                printf("EotW: hero %s landed outside the Start zone at %s; seating it at %s before arrival", charid, tostring(token.loc), tostring(dest))
                token:ChangeLocation(dest.withGroundAltitude)
                moved = true
            end
        end
    end
    return moved
end

--Host, on arrival once the region is up: move every hero that cannot play
--where it stands onto a free start tile -- one outside the region always (it
--can be neither seen nor reached), and before combat one off the start tiles
--(the arrangement confinement would trap it). Repairs a game whose heroes
--were placed before the encounter's documents had loaded (BBNAFSHD). Heroes
--are taken in charid order, tiles in the shared distance order.
local function MoveStrayHeroesIntoPlay()
    local anchor = StartZoneAnchor()
    if anchor == nil then
        return
    end
    local ordered = StartZoneTilesByDistance(anchor)
    local startSet = {}
    for _,loc in ipairs(ordered) do
        startSet[LocKey(loc)] = true
    end
    local region = EncounterOfTheWeekGame.PlayArea().region
    local beforeCombat = mod:GetDocumentSnapshot(STATE_DOC_ID).data.combatStarted ~= true

    local stray = {}
    for _,token in ipairs(dmhub.allTokens) do
        if token.valid and token.playerControlled and token.properties ~= nil then
            local isHero = false
            pcall(function() isHero = token.properties:IsHero() end)
            if isHero then
                local x, y = math.floor(token.loc.x), math.floor(token.loc.y)
                local outsideRegion = region ~= nil
                    and (x < region.x1 or x > region.x2 or y < region.y1 or y > region.y2)
                if outsideRegion or (beforeCombat and not startSet[LocKey(token.loc)]) then
                    stray[#stray+1] = token
                end
            end
        end
    end
    if #stray == 0 then
        return
    end
    table.sort(stray, function(a, b) return a.charid < b.charid end)

    --another player's hero is moved too, so act with the host's authority.
    ElevateToHostPermissions()
    pcall(function()
        local nextTile = 1
        for _,token in ipairs(stray) do
            local dest = nil
            while dest == nil and nextTile <= #ordered do
                local loc = ordered[nextTile]
                nextTile = nextTile + 1
                if game.GetTokensAtLoc(loc) == nil then
                    dest = loc
                end
            end
            if dest == nil then
                printf("EotW: hero %s is outside the play area but no start tile is free", token.charid)
                return
            end
            printf("EotW: hero %s at %s is outside the play area; moving it to %s", token.charid, tostring(token.loc), tostring(dest))
            token:ChangeLocation(dest.withGroundAltitude)
        end
    end)
    DropHostPermissions()
end

--Put the companion of each beastheart this client just placed onto the free
--Start-zone tile nearest its hero, so it starts the encounter with the party
--(and inside the arrangement confinement). Runs once the heroes have
--settled (after UnstackPlacedHeroes), and only for fresh placements, so a
--resume never brings back a companion that died. The summon copies the
--hero's owner, so wait for ClaimPastedHero to have made the hero ours.
--Yields; runs inside the arrival coroutine. A table field, not a local:
--this file is at Lua's 200-local limit.
function EncounterOfTheWeekGame.DeployMyCompanions(charids)
    for _, charid in ipairs(charids or {}) do
        local token = nil
        for _ = 1, 50 do
            if mod.unloaded then
                return
            end
            token = dmhub.GetCharacterById(charid)
            if token ~= nil and token.ownerId == dmhub.loginUserid then
                break
            end
            coroutine.yield(0.1)
        end
        if token ~= nil and token.valid and token.properties ~= nil
                and token.properties:GetCompanionType() ~= nil then
            local existing = token.properties:GetCompanionToken()
            if existing == nil or not existing.loc.isOnMap then
                --nil (no Start zone, or it is full) summons beside the hero.
                local dest = EncounterOfTheWeekGame.FreeStartTileNear(token.loc)
                local ok, result = pcall(function()
                    return token.properties:SummonCompanionAt(token, dest)
                end)
                if not ok or result == nil then
                    printf("EotW: could not deploy the companion of %s: %s", charid, tostring(result))
                else
                    printf("EotW: deployed the companion of %s at %s", charid, tostring(result.loc))
                end
            end
        end
    end
end

--Seconds to wait for the encounter map's terrain before placing heroes anyway.
EncounterOfTheWeekGame.TERRAIN_WAIT = 10

--Wait until the current map's terrain (its heightmap) has reached this
--client. A map just entered reads as flat ground at altitude 0 until then,
--so heroes pasted onto a raised or sunken Start zone would float above it
--or stand inside it. Yields; call from a coroutine.
function EncounterOfTheWeekGame.WaitForMapTerrain()
    local waited = 0
    while not game.currentMap.terrainLoaded do
        if mod.unloaded then
            return
        end
        if waited >= EncounterOfTheWeekGame.TERRAIN_WAIT then
            printf("EotW: the map's terrain has not loaded after %ds; placing heroes anyway", EncounterOfTheWeekGame.TERRAIN_WAIT)
            return
        end
        coroutine.yield(0.1)
        waited = waited + 0.1
    end
    if waited > 0 then
        printf("EotW: waited %.1fs for the map's terrain", waited)
    end
end

--Stand a token on the ground under it when it shows the terrain race: placed
--while the map's terrain had not loaded, it sits at altitude 0 over ground
--that is not at 0. Anything else is left alone -- a token flying, riding,
--on a platform deck (a bridge) or over water is where it means to be, and
--withGroundAltitude ignores decks and the water surface. Moving another
--player's token needs the host's authority (ElevateToHostPermissions).
--  tokens: CharacterToken[]; reason: for the log.
function EncounterOfTheWeekGame.GroundTokens(tokens, reason)
    local water = game.currentMap ~= nil and game.currentMap.water or nil
    for _, token in ipairs(tokens or {}) do
        if token ~= nil and token.valid and token.properties ~= nil and token.loc.isOnMap
                and token.loc.altitude == 0
                and (token.mountedOn == nil or token.mountedOn == "")
                and token.loc.platformAltitude ~= 0
                and not token.properties:IsFlying() then
            local ground = token.loc.withGroundAltitude
            local underWater = water ~= nil and ground.altitude < water.level
            if ground.altitude ~= 0 and not underWater then
                printf("EotW: %s (%s) stood at altitude %d over ground at %d; grounding it (%s)",
                    tostring(token.name), token.charid, token.loc.altitude, ground.altitude, tostring(reason))
                local ok, err = pcall(function() token:ChangeLocation(ground) end)
                if not ok then
                    printf("EotW: could not ground %s: %s", token.charid, tostring(err))
                end
            end
        end
    end
end

--Place the local player's claimed heroes into the Start zone.
--  heroes:       full claim list, {kind, id, name} each, in claim order.
--  clipboardIds: ids of the "lobby" heroes copied to the token clipboard at
--                the titlescreen, in copy order -- the paste result aligns
--                index-for-index with this list.
--Heroes recorded as placed in the state doc are skipped (re-entry safe).
local function PlaceMyHeroes(heroes, clipboardIds)
    local userid = dmhub.loginUserid
    local placed = GetPlacedHeroes(userid)
    local mine = {}
    for k,v in pairs(placed) do
        mine[k] = v
    end

    local anchor = StartZoneAnchor()

    --the paste stands each hero on the ground under its tile, which reads as
    --altitude 0 until the map's terrain arrives.
    EncounterOfTheWeekGame.WaitForMapTerrain()

    if anchor == nil then
        --No start tiles and no Start zone. The camera can be anywhere, even
        --outside the walls (HKF2PSU4), so first ask the engine for open ground
        --(it needs the terrain, hence after the wait), then the region's centre.
        local floor = game.currentFloorIndex
        local spot = nil
        pcall(function() spot = game.FindOpenArea(floor) end)
        local area = nil
        pcall(function() area = EncounterOfTheWeekGame.PlayArea() end)
        local region = area ~= nil and area.region or nil
        if spot ~= nil then
            printf("EotW: no hero start tiles and no Start zone; placing heroes at the most open ground (clearance %d)", spot.clearance or 0)
            --square grids put a tile's centre at its x,y in world units.
            anchor = core.Loc{ x = round(spot.x), y = round(spot.y), floorIndex = floor }
        elseif region ~= nil then
            printf("EotW: no hero start tiles, no Start zone and no open ground found; placing heroes at the centre of the encounter's region")
            anchor = core.Loc{ x = math.floor((region.x1 + region.x2) / 2), y = math.floor((region.y1 + region.y2) / 2), floorIndex = floor }
        else
            printf("EotW: no hero start tiles in the encounter and no Start zone on this map; placing heroes at the camera")
            --the paste APIs need a Loc (a Vector2 fails the engine's cast); world
            --coordinates map 1:1 to tile coordinates.
            local cam = dmhub.cameraPosition
            anchor = core.Loc{ x = round(cam.x), y = round(cam.y), floorIndex = floor }
        end
    end

    local changed = false
    --every hero this call put on the map, for the stacking repair below.
    local myPasted = {}

    --lobby heroes travel via the token clipboard, loaded before EnterGame.
    clipboardIds = clipboardIds or {}
    if #clipboardIds > 0 then
        local anyNew = false
        for _,heroid in ipairs(clipboardIds) do
            if mine["lobby:" .. heroid] == nil then
                anyNew = true
            end
        end

        if anyNew then
            local pastedIds = {}
            local multiPaste = nil
            pcall(function() multiPaste = dmhub.PasteTokensFromClipboard end)
            if multiPaste ~= nil then
                pastedIds = dmhub.PasteTokensFromClipboard(anchor)
            else
                --engine without the batch API: the clipboard holds one hero.
                local charid = dmhub.PasteTokenFromClipboard(anchor)
                if charid ~= nil then
                    pastedIds = { charid }
                end
            end

            --wait for the paste to land in the local mirror BEFORE touching
            --the ids: claims and duplicate-deletes need resolvable
            --characters, and the pregen pastes below need these heroes
            --visible to their vacancy scans.
            EotwProf("lobby heroes pasted (%d); waiting for the echo", #pastedIds)
            WaitForPastedCharacters(pastedIds)
            EotwProf("lobby heroes resolved")

            for i,charid in ipairs(pastedIds) do
                local heroid = clipboardIds[i]
                local key = heroid ~= nil and ("lobby:" .. heroid) or nil
                if key == nil then
                    --more pastes than copied ids should not happen; keep the
                    --token rather than guessing, but do not record it.
                    printf("EotW: pasted hero %d has no matching claim entry", i)
                    ClaimPastedHero(charid)
                    myPasted[#myPasted+1] = charid
                elseif mine[key] ~= nil then
                    --this hero was placed on an earlier entry; the batch paste
                    --recreated it, so delete the duplicate.
                    game.DeleteCharacters({charid})
                else
                    ClaimPastedHero(charid)
                    myPasted[#myPasted+1] = charid
                    mine[key] = charid
                    changed = true
                end
            end
        end
    end

    --pregens are module characters, already present (unplaced) in the game:
    --duplicate them onto the map with one same-game batch copy/paste and one
    --wait, like the lobby heroes. This must run AFTER the batch paste above --
    --copying wipes the clipboard.
    local entries, tokens = {}, {}
    for _,heroEntry in ipairs(heroes or {}) do
        if heroEntry.kind == "pregen" and mine[HeroKey(heroEntry)] == nil then
            local sourceToken = dmhub.GetCharacterById(heroEntry.id)
            if sourceToken == nil then
                printf("EotW: pregen %s (%s) not found in this game", tostring(heroEntry.name), tostring(heroEntry.id))
            else
                entries[#entries+1] = heroEntry
                tokens[#tokens+1] = sourceToken
            end
        end
    end
    if #tokens > 0 then
        dmhub.CopyTokensToClipboard(tokens)
        local pastedIds = dmhub.PasteTokensFromClipboard(anchor) or {}
        WaitForPastedCharacters(pastedIds)
        for i,charid in ipairs(pastedIds) do
            local heroEntry = entries[i]
            ClaimPastedHero(charid)
            myPasted[#myPasted+1] = charid
            if heroEntry ~= nil then
                mine[HeroKey(heroEntry)] = charid
                changed = true
            end
        end
    end

    --a narrow Start zone spills the paste over its edge: seat those heroes
    --now, behind the loading screen. The yield lets the moves upload ahead
    --of the arrival record, which is what reveals the map to the others.
    if EncounterOfTheWeekGame.SeatPastedHeroes(myPasted, anchor) then
        coroutine.yield(0)
    end

    if changed then
        game.UpdateCharacterTokens()
        RecordPlacedHeroes(userid, mine)
    end

    --another client arriving in the same instant may have pasted onto the
    --same tiles: the caller spreads any pile with UnstackPlacedHeroes once
    --it has recorded its arrival (the repair waits on other clients' pastes,
    --and the arrival is what the whole party's loading screens wait on).
    return myPasted, anchor
end

--Dev helper: forget every recorded hero placement so the next
--SetupOnArrival places heroes again. Does not touch tokens on the map.
function EncounterOfTheWeekGame.ResetPlacedHeroes()
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    doc:BeginChange()
    doc.data.placedHeroes = nil
    doc:CompleteChange("Encounter of the Week: reset placed heroes", {undoable = false})
end

--Dev helper: a copy of the shared state doc's data, for inspection from the
--debug console / MCP (the doc is mod-scoped, so outside code cannot reach it).
function EncounterOfTheWeekGame.DebugGetState()
    return DeepCopy(mod:GetDocumentSnapshot(STATE_DOC_ID).data)
end

--Dev helper: clear the EotW game marker and arrival tracking (e.g. after
--accidentally running SetupOnArrival in the authoring game, which would
--otherwise hide its Director UI forever).
function EncounterOfTheWeekGame.ClearEotwMarker()
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    doc:BeginChange()
    doc.data.eotw = nil
    doc.data.expectedUsers = nil
    doc.data.arrived = nil
    doc.data.heroTokensSeeded = nil
    doc:CompleteChange("Encounter of the Week: clear game marker", {undoable = false})
    m_isEotwGame = false
end

--- the Encounter of the Week map script ---------------------------------

--The weekly encounter's automation runs as a Map Script (Draw Steel Core
--Rules/MapScript.lua) attached to the Encounter map by the host at setup.
--The script itself is a thin shim: MapScript compiles its code string in a
--bare environment, so all real logic lives here on EncounterOfTheWeekGame
--and the script just forwards its host tick. What the map-script layer
--buys us: a single elected writer (the host is the game's only Director,
--so election always picks a live host client, surviving host reconnects),
--plus per-map shared state and run-once bookkeeping.
local MAP_SCRIPT_ID = "builtin:eotw-encounter"

local function RegisterMapScriptBuiltin()
    local ms = rawget(_G, "MapScript")
    if ms == nil then
        --core codex without the Map Script system loaded; AttachMapScript
        --will report it when setup actually needs it.
        return
    end
    ms.RegisterBuiltin{
        id = MAP_SCRIPT_ID,
        name = UIText.T("encounter.map_script.name"),
        description = UIText.T("encounter.map_script.description"),
        code = [==[
return {
    name = "Encounter of the Week",
    description = "Enters combat when all players have arrived and keeps the Monster AI running. Managed by the Encounter of the Week game mode.",

    hostThink = function(ctx)
        local eotw = rawget(_G, "EncounterOfTheWeekGame")
        if eotw ~= nil and eotw.MapScriptHostThink ~= nil then
            eotw.MapScriptHostThink(ctx)
        end
    end,
    --0.5s: a montage turn (drag, choose, roll) should answer promptly.
    hostThinkInterval = 0.5,

    --another client took over hosting (or this one lost its host status):
    --stand down what only the host runs, so two Monster AIs never play the
    --same monsters.
    onLoseHost = function(ctx)
        local eotw = rawget(_G, "EncounterOfTheWeekGame")
        if eotw ~= nil and eotw.MapScriptLoseHost ~= nil then
            eotw.MapScriptLoseHost(ctx)
        end
    end,
}
]==],
    }
end
RegisterMapScriptBuiltin()

--Attach the EotW map script to the current map if it is not already there
--(host only -- the attachment list is a Director-writable map setting; it
--replicates to every client and persists with the game).
local function AttachMapScript()
    local ms = rawget(_G, "MapScript")
    if ms == nil then
        printf("EotW: the Map Script system is not loaded; combat automation will not run")
        return
    end

    local records = ms.GetAttachedRecords()
    for _,rec in ipairs(records) do
        if rec.scriptid == MAP_SCRIPT_ID then
            return
        end
    end

    records[#records+1] = ms.CreateRecordFromLibrary(MAP_SCRIPT_ID)
    ms.SetAttachedRecords(records)
    printf("EotW: attached the Encounter of the Week map script to the map")
end

--Self-healing, from every client's 1s driver. A mid-game Lua reload once
--killed a live encounter: Core Rules reloaded AFTER this mod, MapScript's
--fresh builtin registry no longer knew "builtin:eotw-encounter", the attached
--record stopped resolving, the driver tore the instance down and the host
--tick (combat entry, AI supervision, victory detection) silently stopped.
--So, every tick: (1) any client re-registers the builtin if the registry
--lost it; (2) the HOST of an EotW game makes sure the record is attached to
--the current map and reports (once) if it still is not running. Cheap when
--healthy: a table lookup and a walk of a one-entry list.
local m_reportedScriptNotRunning = false
function EncounterOfTheWeekGame.EnsureMapScriptRunning()
    local ms = rawget(_G, "MapScript")
    if ms == nil then
        return
    end
    if ms.GetBuiltin(MAP_SCRIPT_ID) == nil then
        printf("EotW: the map script builtin was missing; re-registering it")
        RegisterMapScriptBuiltin()
    end

    if not (EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestRunning()) or not IsDMOrPlayerHost() then
        return
    end
    if game.currentMapId == nil or game.currentMapId == "" then
        return
    end

    local record = nil
    for _,rec in ipairs(ms.GetAttachedRecords()) do
        if rec.scriptid == MAP_SCRIPT_ID then
            record = rec
            break
        end
    end
    if record == nil then
        printf("EotW: the map script was not attached to the map; attaching it")
        AttachMapScript()
        return
    end

    --the map-script driver reconciles attachments every 0.5s, so a record
    --whose code resolves runs on its own; if it still does not, say so once
    --rather than every second.
    local running = true
    if ms.IsRecordRunning ~= nil then
        running = ms.IsRecordRunning(record.guid)
    end
    if running then
        m_reportedScriptNotRunning = false
    elseif not m_reportedScriptNotRunning then
        m_reportedScriptNotRunning = true
        local code = ms.GetRecordCode(record)
        printf("EotW: the map script is attached but not running (code resolves: %s)", tostring(code ~= nil and code ~= ""))
    end
end

--- combat entry ---------------------------------------------------------

--The names the script's "# Encounter" beat declares as bystanders
--("Civilian tokens stay out of initiative"), lower-cased, or {}.
local function BystanderNames()
    local names = {}
    pcall(function()
        local montage = rawget(_G, "EncounterMontage")
        if montage == nil then
            return
        end
        --only the fight this path reaches: a fight on another path may name
        --other bystanders.
        local beat = EncounterOfTheWeekGame.FightBeat(montage.FindMapScript())
        if beat ~= nil then
            for _, instruction in ipairs(beat.setup or {}) do
                if instruction.kind == "bystanders" then
                    for _, name in ipairs(instruction.names or {}) do
                        names[#names + 1] = string.lower(name)
                    end
                end
            end
        end
    end)
    return names
end

--Is this token one of the script's bystanders? A name matches the token's
--name, a token named "<name> <anything>" ("Civilian" covers "Civilian 2"),
--or the bestiary type of a monster token.
function EncounterOfTheWeekGame.IsBystander(token, names)
    names = names or BystanderNames()
    if #names == 0 or token == nil or not token.valid then
        return false
    end
    local tokenName = string.lower(token.name or "")
    local monsterType = nil
    pcall(function() monsterType = string.lower(token.properties:try_get("monster_type") or "") end)
    for _, name in ipairs(names) do
        if tokenName == name or string.sub(tokenName, 1, #name + 1) == name .. " " or monsterType == name then
            return true
        end
    end
    return false
end

--The Monster AI's "eotw" behavior source, kept in its own block because this
--file is near Lua's 200-local ceiling.
do
    --The script's "Monster AI:" lines ("Monster AI: Bully on for Goblin Sniper"),
    --in order, from every "# Encounter" beat; each { behavior, enabled, names }
    --with names lower-cased (nil = every monster). Cached per game update: the
    --Monster AI asks once per creature per behavior as it plans.
    local m_aiBehaviorLines = nil
    local m_aiBehaviorUpdate = nil
    local function AIBehaviorLines()
        if m_aiBehaviorLines ~= nil and m_aiBehaviorUpdate == dmhub.ngameupdate then
            return m_aiBehaviorLines
        end
        local lines = {}
        pcall(function()
            local montage = rawget(_G, "EncounterMontage")
            if montage == nil then
                return
            end
            --only the fight this path reaches: a fight on another path may
            --set other AI lines.
            local beat = EncounterOfTheWeekGame.FightBeat(montage.FindMapScript())
            if beat ~= nil then
                for _, instruction in ipairs(beat.setup or {}) do
                    if instruction.kind == "aibehavior" then
                        local names = nil
                        if instruction.names ~= nil then
                            names = {}
                            for _, name in ipairs(instruction.names) do
                                names[#names + 1] = string.lower(name)
                            end
                        end
                        lines[#lines + 1] = { behavior = instruction.behavior, enabled = instruction.enabled, names = names }
                    end
                end
            end
        end)
        m_aiBehaviorLines = lines
        m_aiBehaviorUpdate = dmhub.ngameupdate
        return lines
    end

    --The Monster AI's "eotw" behavior source: whether the script switches this
    --behavior on (true) or off (false) for this creature, or nil when it says
    --nothing. The last matching line wins. Only in EotW games and tests.
    local function ScriptAIBehaviorSetting(token, behaviorId)
        if not (EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestRunning()) then
            return nil
        end
        local result = nil
        for _, line in ipairs(AIBehaviorLines()) do
            --IsBystander is only the script's name match here (token name,
            --"<name> 2", or bestiary type), the same rule bystander lines use.
            local behavior = MonsterAI.FindBehavior(line.behavior)
            if behavior ~= nil and behavior.id == behaviorId
                and (line.names == nil or EncounterOfTheWeekGame.IsBystander(token, line.names)) then
                result = line.enabled
            end
        end
        --Deadly Mode: every monster (any creature whose initiative entry is
        --not the players') Bullies unless the script says otherwise.
        if result == nil and behaviorId == "Bully" and EncounterOfTheWeekGame.IsDeadly() then
            local monster = false
            pcall(function()
                local q = dmhub.initiativeQueue
                if q ~= nil and not q.hidden then
                    monster = q:IsEntryPlayer(InitiativeQueue.GetInitiativeId(token)) == false
                else
                    monster = not token.properties:IsHero()
                end
            end)
            if monster then
                result = true
            end
        end
        return result
    end

    --Monster AI loads before this mod; without it the lines just do nothing.
    local registeredAIBehaviors = pcall(function()
        MonsterAI.RegisterBehaviorSource("eotw", ScriptAIBehaviorSetting)
    end)
    if not registeredAIBehaviors then
        print("EotW: Monster AI behavior source not registered; script 'Monster AI:' lines will be ignored")
    end
end

--Bystanders stand outside the fight: they make no opportunity attacks and
--provoke none. Both the movement dispatch (creature:OnMove) and the token
--HUD's opportunity-attack preview ask creature:CanOpportunityAttack, so
--failing it here covers both. Only EotW games and authoring tests pay for
--the lookup (it scans the map's documents); the names are cached per game
--update because the dispatch asks once per observer per step.
local m_oaBystanderNames = nil
local m_oaBystanderUpdate = nil
local g_baseCanOpportunityAttack = creature.CanOpportunityAttack
function creature:CanOpportunityAttack(observerToken, moverToken)
    if not g_baseCanOpportunityAttack(self, observerToken, moverToken) then
        return false
    end

    if not (EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestRunning()) then
        return true
    end

    if m_oaBystanderNames == nil or m_oaBystanderUpdate ~= dmhub.ngameupdate then
        m_oaBystanderNames = BystanderNames()
        m_oaBystanderUpdate = dmhub.ngameupdate
    end
    if EncounterOfTheWeekGame.IsBystander(observerToken, m_oaBystanderNames)
        or EncounterOfTheWeekGame.IsBystander(moverToken, m_oaBystanderNames) then
        return false
    end
    return true
end

--Casual Mode's rules for the monsters (IsCasual). In a do block: this file's
--main chunk is at the 200-local limit.
do
    --Is Casual Mode in force here: an EotW game or authoring test playing it?
    local function CasualInForce()
        return (EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestRunning())
            and EncounterOfTheWeekGame.IsCasual()
    end
    --The Monster AI asks this to spare heroes (MonsterAI.CasualInForce).
    EncounterOfTheWeekGame.CasualInForce = CasualInForce
    --...and this to go for the kill (MonsterAI.DeadlyInForce).
    function EncounterOfTheWeekGame.DeadlyInForce()
        return (EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestRunning())
            and EncounterOfTheWeekGame.IsDeadly()
    end

    --Less Malice: the round's gain (and the start of combat's, which adds the
    --same gain) is CASUAL_MALICE_REDUCTION smaller, never below nothing.
    local baseMaliceGain = InitiativeQueue.CalculateMaliceGain
    function InitiativeQueue:CalculateMaliceGain(notes)
        local gain = baseMaliceGain(self, notes)
        if CasualInForce() then
            gain = math.max(0, gain - EncounterOfTheWeekGame.CASUAL_MALICE_REDUCTION)
        end
        return gain
    end

    --No maneuvers: a monster cannot afford an ability that costs a maneuver
    --(or a free maneuver). The Monster AI checks CanAfford before it plans or
    --casts anything, so this keeps every maneuver out of its turns. "Monster"
    --is any creature whose initiative entry is not the players'. Standing up and
    --escaping a grab stay allowed, so heroes cannot pin a monster for the whole
    --fight (David, 2026-12-07).
    local casualAllowedManeuvers = {["Stand Up"] = true, ["Escape Grab"] = true}
    local baseCanAfford = ActivatedAbility.CanAfford
    function ActivatedAbility:CanAfford(casterToken, options)
        if not baseCanAfford(self, casterToken, options) then
            return false
        end
        local resource = self:ActionResource()
        if resource ~= CharacterResource.maneuverResourceId and resource ~= CharacterResource.freeManeuverResourceId then
            return true
        end
        if casualAllowedManeuvers[self.name] then
            return true
        end
        if not CasualInForce() then
            return true
        end
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            return true
        end
        local monster = false
        pcall(function()
            monster = q:IsEntryPlayer(InitiativeQueue.GetInitiativeId(casterToken)) == false
        end)
        return not monster
    end
end

--A monster the players control (one that joined a hero, so token.playerControlled)
--feeds the enemy when it pays Malice: the cost is ADDED to the shared pool instead
--of taken from it, and it may pay any amount whatever the pool holds. In a do
--block: this file's main chunk is at the 200-local limit.
do
    --How much a player's monster can pay for one use, on top of the pool. Only a
    --cap because most channeled Malice abilities have no channel limit, and the
    --action bar shows one cost button per affordable step.
    local PLAYER_MONSTER_MALICE_ALLOWANCE = 20

    --Is this creature a Malice user the players control, in an EotW game or test?
    --A summon that shares its summoner's heroic resource reports that resource
    --instead, so it is left alone and its spends still go to the summoner.
    local function IsPlayerMaliceMonster(props)
        if mod.unloaded or props == nil
            or not (EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestRunning()) then
            return false
        end
        local result = false
        pcall(function()
            local token = dmhub.LookupToken(props)
            result = token ~= nil and token.valid and token.playerControlled
                and props:GetHeroicOrMaliceId() == CharacterResource.maliceResourceId
        end)
        return result
    end

    --Paying: every ability, trigger and roll-modifier payment reaches the pool
    --through ConsumeResource with the "global" refresh type. Hand edits of the
    --pool (the character panel) go through it too and are left as they are.
    local baseConsumeResource = creature.ConsumeResource
    function creature:ConsumeResource(key, refreshType, quantity, note)
        quantity = quantity or 1
        if key ~= CharacterResource.maliceResourceId
            or refreshType ~= "global"
            or quantity == 0
            or GameSystem.IsHandEdit()
            or not IsPlayerMaliceMonster(self) then
            return baseConsumeResource(self, key, refreshType, quantity, note)
        end

        --Inverted: a spend (quantity > 0) raises the pool, and a refund (a
        --cancelled cast passes a negative quantity) takes that back out.
        CharacterResource.SetMalice(math.max(0, CharacterResource.GetMalice() + quantity), note)

        --Still a Malice spend as far as triggers watching for one are concerned.
        local resourceInfo = dmhub.GetTable(CharacterResource.tableName)[key]
        if resourceInfo ~= nil and quantity > 0 then
            self:DispatchEvent("useresource", {
                resource = string.lower(resourceInfo.name),
                quantity = quantity,
                spenton = "", -- only surge spends fill this in
            })
        end
    end

    --Affording: abilities (ActivatedAbility:GetCost and the action bar) add this
    --allowance to what the pool holds when they test a global resource.
    local baseAllowResourceBelowZero = CharacterResource.AllowResourceBelowZero
    function CharacterResource:AllowResourceBelowZero(caster)
        local allowance = baseAllowResourceBelowZero(self, caster)
        if self == dmhub.GetTable(CharacterResource.tableName)[CharacterResource.maliceResourceId]
            and IsPlayerMaliceMonster(caster) then
            allowance = allowance + PLAYER_MONSTER_MALICE_ALLOWANCE
        end
        return allowance
    end

    --...triggers and roll-dialog additions ask this...
    local baseAvailableToSpend = creature.GetHeroicOrMaliceResourcesAvailableToSpend
    function creature:GetHeroicOrMaliceResourcesAvailableToSpend()
        local available = baseAvailableToSpend(self)
        if IsPlayerMaliceMonster(self) then
            available = available + PLAYER_MONSTER_MALICE_ALLOWANCE
        end
        return available
    end

    --...and power-roll modifiers paid with Malice ask this.
    local baseModifierHasResources = CharacterModifier.HasResourcesAvailable
    function CharacterModifier:HasResourcesAvailable(creatureProperties)
        local costType = self:try_get("resourceCostType", "none")
        if costType ~= "none" and costType ~= "surges" and costType ~= "epic"
            and IsPlayerMaliceMonster(creatureProperties) then
            local cost = tonumber(ExecuteGoblinScript(
                self:try_get("resourceCostAmount", "1"),
                creatureProperties:LookupSymbol(self:try_get("_tmp_symbols", {})),
                0)) or 0
            return cost <= creatureProperties:GetHeroicOrMaliceResources() + PLAYER_MONSTER_MALICE_ALLOWANCE
        end
        return baseModifierHasResources(self, creatureProperties)
    end
end

--Everything on the map sorted into sides for the initiative roll: heroes
--(IsHero) vs monsters. Returns nil while either side is empty -- the caller
--retries on a later tick rather than burning its run-once. Bystanders the
--script names (hostages to rescue) are left out of both sides: they take no
--turns, and a monster AI with no initiative entry for them never attacks them.
local function GatherCombatSides()
    local playerTokens = {}
    local monsterTokens = {}
    local bystanders = BystanderNames()
    for _,token in ipairs(dmhub.allTokens) do
        if token.valid and token.properties ~= nil and not EncounterOfTheWeekGame.IsBystander(token, bystanders) then
            local isHero = false
            pcall(function() isHero = token.properties:IsHero() end)
            if isHero then
                playerTokens[#playerTokens+1] = token
            elseif token.playerControlled then
                --a monster that joined a hero during the montage (owned by
                --the player) fights on the heroes' side.
                local isMonster = false
                pcall(function() isMonster = token.properties:IsMonster() end)
                if isMonster then
                    playerTokens[#playerTokens+1] = token
                end
            else
                local isMonster = false
                pcall(function() isMonster = token.properties:IsMonster() end)
                if isMonster then
                    monsterTokens[#monsterTokens+1] = token
                end
            end
        end
    end

    if #playerTokens == 0 or #monsterTokens == 0 then
        return nil
    end
    return { playerTokens = playerTokens, monsterTokens = monsterTokens }
end

--Enter combat exactly the way a Director would: the Draw Steel banner with
--the normal claim-the-die roll, every hero on the players' side, every
--monster on the monsters' side, and the map's authored encounter (when it
--is discoverable) driving victory conditions and rewards.
--options.forceHeroes: the heroes go first, no die (the arrangement's
--fallback when the banner's continuation was lost); options.forceResult:
--"heroes" | "monsters" go first, no die (a die that already landed, see
--RecoverLostCombatStart); options.noArrange: no arrangement hold.
local function StartEncounterCombat(sides, options)
    options = options or {}
    local encounterEntry = FindMapEncounter()
    local encounter = nil
    if encounterEntry ~= nil then
        encounter = encounterEntry.encounter
    end

    --Surprise is read from its OWN sticky flags, not from the initiative
    --outcome: the outcome is last-one-wins, so a montage that handed out
    --"you begin the encounter surprised" and then "you lose initiative"
    --keeps only the second, and deriving surprise from it lost the
    --condition entirely.
    local partySurprised, enemySurprised = nil, nil
    pcall(function()
        partySurprised, enemySurprised = EncounterMontage.GetSurprisedSides()
    end)

    --A montage clause may have decided initiative: "win"/"lose" skip the
    --die. Older cores ignore the extra args and just roll.
    local immediateResult = nil
    local outcome, outcomeEntry = nil, nil
    pcall(function()
        outcome, outcomeEntry = EncounterMontage.GetInitiativeOutcome()
    end)
    if outcome == "win" or outcome == "surprise" then
        immediateResult = "heroes"
    elseif outcome == "lose" or outcome == "surprised" then
        immediateResult = "monsters"
    end
    if outcome ~= nil then
        printf("EotW: montage (%s) decided initiative: %s", tostring(outcomeEntry), tostring(outcome))
    end

    --Being surprised IMPLIES losing the initiative, and it outranks a plain
    --win/lose clause however late that clause landed: "the heroes begin the
    --encounter surprised" and then "the heroes win initiative" must not put
    --a surprised party first. Only a montage that surprised BOTH sides
    --falls back to the last outcome, there being no side to favour. This
    --holds even under surprise immunity -- the heroes still lose the die,
    --they just do not take the condition (see HasSurpriseImmunity).
    if partySurprised ~= nil and enemySurprised == nil and immediateResult ~= "monsters" then
        printf("EotW: montage (%s) surprised the heroes; they lose the initiative", tostring(partySurprised.entryName))
        immediateResult = "monsters"
    elseif enemySurprised ~= nil and partySurprised == nil and immediateResult ~= "heroes" then
        printf("EotW: montage (%s) surprised the enemy; the heroes win the initiative", tostring(enemySurprised.entryName))
        immediateResult = "heroes"
    end

    --The heroes already took the condition when the clause landed
    --(EncounterMontage applies it on the spot); re-applying here is
    --idempotent and catches montage allies, who did not exist yet.
    local surprisedTokens = nil
    if partySurprised ~= nil then
        --"You cannot be surprised" (a montage boon): the heroes still lose
        --the initiative, but nobody on their side takes the condition.
        local immune, immuneEntry = false, nil
        pcall(function() immune, immuneEntry = EncounterMontage.HasSurpriseImmunity() end)
        if immune then
            printf("EotW: montage (%s) made the party immune to Surprised; they lose initiative only", tostring(immuneEntry))
        else
            surprisedTokens = surprisedTokens or {}
            for _, token in ipairs(sides.playerTokens) do
                surprisedTokens[#surprisedTokens + 1] = token
            end
            printf("EotW: montage (%s) surprised the heroes", tostring(partySurprised.entryName))
        end
    end
    if enemySurprised ~= nil then
        surprisedTokens = surprisedTokens or {}
        for _, token in ipairs(sides.monsterTokens) do
            surprisedTokens[#surprisedTokens + 1] = token
        end
        printf("EotW: montage (%s) surprised the enemy", tostring(enemySurprised.entryName))
    end

    --"PC is surprised": only those heroes take the condition. If that leaves
    --every creature on the heroes' side surprised (allies included), the
    --monsters go first, as in Draw Steel.
    local surprisedHeroes = {}
    pcall(function() surprisedHeroes = EncounterMontage.GetSurprisedHeroes() end)
    if partySurprised == nil and next(surprisedHeroes) ~= nil then
        local immune = false
        pcall(function() immune = EncounterMontage.HasSurpriseImmunity() end)
        if immune then
            printf("EotW: some heroes were surprised, but the party cannot be surprised")
        else
            local everyone = #sides.playerTokens > 0
            for _, token in ipairs(sides.playerTokens) do
                if surprisedHeroes[token.charid] ~= nil then
                    surprisedTokens = surprisedTokens or {}
                    surprisedTokens[#surprisedTokens + 1] = token
                else
                    everyone = false
                end
            end
            if everyone and enemySurprised == nil and immediateResult ~= "monsters" then
                printf("EotW: every hero was surprised one by one; they lose the initiative")
                immediateResult = "monsters"
            end
        end
    end

    if options.forceHeroes then
        immediateResult = "heroes"
    elseif options.forceResult == "heroes" or options.forceResult == "monsters" then
        immediateResult = options.forceResult
    end

    --Once the initiative is decided -- by a montage or by the die -- the
    --heroes get the arrangement pause whether they won or lost: they place
    --themselves in the start area (and any zone a montage opened) knowing who
    --acts first, then press Ready.
    local holdBeforeQueue = nil
    if not options.noArrange then
        holdBeforeQueue = HoldForArrangement
    end

    --last chance to fix a hero left at the wrong height (placed before the
    --map's terrain loaded, or moved by a resume repair): no one is flying
    --or diving yet. Every player's tokens, so with the host's authority.
    ElevateToHostPermissions()
    EncounterOfTheWeekGame.GroundTokens(sides.playerTokens, "combat start")
    DropHostPermissions()

    --elevated: the surprised condition goes on monsters too, and the host
    --is a player in an EotW game.
    ElevateToHostPermissions()
    local ok, started, err = pcall(function()
        return Encounter.StartCombatWithTokens{
            playerTokens = sides.playerTokens,
            monsterTokens = sides.monsterTokens,
            encounter = encounter,
            immediateResult = immediateResult,
            surprisedTokens = surprisedTokens,
            holdBeforeQueue = holdBeforeQueue,
        }
    end)
    DropHostPermissions()
    if not ok then
        printf("EotW: combat start unavailable: %s", tostring(started))
    elseif started ~= true then
        printf("EotW: combat did not start: %s", tostring(err))
    else
        printf("EotW: Draw Steel! %d heroes vs %d monsters", #sides.playerTokens, #sides.monsterTokens)
    end
end

--Host, every pre-combat tick: while the heroes are arranging, wait; once
--everyone is ready (or the time is up) start the held combat. Returns true
--while the arrangement owns the tick (the script beats must not run).
local function ArrangeHostTick()
    local state = ArrangeState()
    if state == nil or state.phase ~= "arranging" then
        return false
    end
    if not ArrangeComplete(state) then
        return true
    end
    --a Catch Breath or Null Field still being cast finishes first, but for
    --at most 30s past the deadline so a stuck prompt can't hold the fight.
    local overtime = state.deadline ~= nil and dmhub.serverTime >= state.deadline + 30
    if not overtime then
        local busy, busyReason = AnyClientAbilityBusy()
        if busy then
            printf("EotW: the heroes are in position; waiting for %s before combat", tostring(busyReason))
            return true
        end
    end
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    doc:BeginChange()
    doc.data.arrange.phase = "done"
    doc.data.arrange.endedAt = dmhub.serverTime
    doc:CompleteChange("Encounter of the Week: the heroes are in position", {undoable = false})

    local begin = m_arrangeBegin
    m_arrangeBegin = nil
    if begin ~= nil then
        printf("EotW: the heroes are in position; Draw Steel!")
        begin()
    else
        --the banner's continuation died with a Lua reload: start again,
        --the same side first, with no second arrangement.
        local first = cond(ArrangeHeroesWin(state), "heroes", "monsters")
        printf("EotW: the arrangement's combat start was lost; starting combat again with the %s first", first)
        local sides = GatherCombatSides()
        if sides ~= nil then
            StartEncounterCombat(sides, { forceResult = first, noArrange = true })
        end
    end
    return true
end

--The encounter beat starts combat only once (a RunOnce watermark), so a Draw
--Steel banner that never creates the initiative queue -- its controller torn
--down mid-roll (KPM5CV7T), or killed by a Lua reload -- left the fight unable
--to begin, even after reloading. Host, every pre-combat tick after that
--start: once no banner has been on screen for LOST_START_GRACE seconds and
--there is still no queue, start combat again, keeping the side the die
--already chose when one landed.
local LOST_START_GRACE = 6
local LOST_START_RETRY = 20
local m_lostStartSince = nil
local m_lostStartTried = nil

local function RecoverLostCombatStart(sides)
    --a core without the banner queries: no way to tell a live roll from a
    --lost one, so never restart.
    local ok, bannerActive = pcall(function() return Encounter.DrawSteelBannerActive() end)
    if not ok then
        return
    end
    local arrange = ArrangeState()
    if bannerActive or (arrange ~= nil and arrange.phase == "arranging") then
        m_lostStartSince = nil
        return
    end

    local now = dmhub.Time()
    if m_lostStartSince == nil then
        m_lostStartSince = now
        return
    end
    if now - m_lostStartSince < LOST_START_GRACE then
        return
    end
    if m_lostStartTried ~= nil and now - m_lostStartTried < LOST_START_RETRY then
        return
    end
    m_lostStartTried = now
    m_lostStartSince = nil

    local outcome = nil
    pcall(function() outcome = Encounter.DrawSteelRollOutcome(sides.playerTokens) end)
    if outcome ~= nil then
        --the die was rolled: keep its side, and still let the heroes arrange.
        printf("EotW: combat never started after the Draw Steel roll; starting it now with the %s first", outcome)
        StartEncounterCombat(sides, { forceResult = outcome })
    else
        printf("EotW: combat never started; showing the Draw Steel banner again")
        StartEncounterCombat(sides)
    end
end

--- dev driver: the encounter beat in an authoring game ---------------------
--/eotwencounter start runs the "# Encounter" beat outside a real EotW game,
--the way the host tick would: the setup instructions, the spawn (for the
--staging "numheroes" count), pending zone and object reveals, then Draw
--Steel through StartEncounterCombat -- so the montage's initiative outcome,
--the bystanders, the arrangement pause and the encounter's own scripts all
--run. The Director plays the party-owned heroes and starts the Monster AI.
--/eotwmontage reset puts the map back.
local function DevEncounterStart()
    local montage = rawget(_G, "EncounterMontage")
    if montage == nil then
        print("EotW encounter: the EotW code is not loaded")
        return
    end
    local q = dmhub.initiativeQueue
    if q ~= nil and not q.hidden then
        print("EotW encounter: combat is already running")
        return
    end
    local script = montage.FindMapScript(true)
    local beat = EncounterOfTheWeekGame.FightBeat(script)
    if beat == nil then
        print("EotW encounter: this map's script has no # Encounter beat")
        return
    end
    local zones = rawget(_G, "EncounterZones")
    if zones ~= nil then
        pcall(zones.RunEncounterSetup, beat)
    end
    local numHeroes = tonumber(dmhub.GetSettingValue("numheroes")) or 5
    local ok, err = EncounterOfTheWeekGame.SpawnEncounterMonsters(numHeroes)
    if not ok then
        printf("EotW encounter: spawn failed: %s", tostring(err))
        return
    end
    if zones ~= nil then
        pcall(zones.ApplyPendingReveals)
        if zones.ApplyPendingObjectReveals ~= nil then
            pcall(zones.ApplyPendingObjectReveals)
        end
    end
    m_devEncounter = true
    dmhub.Coroutine(function()
        --the stage (if a driver left one up) goes first, then the spawned
        --monsters need a moment to appear in allTokens.
        for _ = 1, 50 do
            local gone = true
            pcall(function() gone = montage.DismissStage() end)
            if gone then
                break
            end
            coroutine.yield(0.2)
        end
        local sides = nil
        for _ = 1, 50 do
            sides = GatherCombatSides()
            if sides ~= nil then
                break
            end
            coroutine.yield(0.2)
        end
        if sides == nil then
            print("EotW encounter: no heroes or no monsters on the map")
            m_devEncounter = false
            return
        end
        StartEncounterCombat(sides)
        --stand in for the host tick's arrangement handling until the
        --initiative queue exists.
        while not mod.unloaded and m_devEncounter do
            local queue = dmhub.initiativeQueue
            if queue ~= nil and not queue.hidden then
                break
            end
            pcall(ArrangeHostTick)
            coroutine.yield(0.5)
        end
        m_devEncounter = false
        print("EotW encounter: combat is live")
    end)
end

pcall(function()
    Commands.RegisterMacro{
        name = "eotwencounter",
        summary = "run the Encounter of the Week encounter beat in an authoring game",
        doc = "Usage: /eotwencounter start | stop | state\nstart runs the map script's # Encounter beat here: setup instructions, the monster spawn for the numheroes setting, pending reveals, then Draw Steel -- including the montage's initiative outcome, bystanders and the heroes' arrangement pause (won or lost). stop abandons a pending arrangement. state prints the arrangement and the bystanders. /eotwmontage reset puts the map back.",
        command = function(str)
            local arg = string.lower(string.gsub(str or "", "^%s*(.-)%s*$", "%1"))
            if arg == "start" then
                DevEncounterStart()
            elseif arg == "stop" then
                m_devEncounter = false
                m_arrangeBegin = nil
                local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
                doc:BeginChange()
                doc.data.arrange = nil
                doc:CompleteChange("Encounter of the Week: arrangement abandoned", {undoable = false})
                print("EotW encounter: stopped")
            else
                local names = BystanderNames()
                local tokens = {}
                for _, token in ipairs(dmhub.allTokens) do
                    if EncounterOfTheWeekGame.IsBystander(token, names) then
                        tokens[#tokens + 1] = tostring(token.name)
                    end
                end
                print(json{ arrange = ArrangeState(), bystanderNames = names, bystanders = tokens,
                    devEncounter = m_devEncounter, holding = m_arrangeBegin ~= nil })
            end
        end,
    }
end)

--pcall-guarded AI control: an EotW game always bundles the Monster AI
--codemod, but never let a version mismatch break the host tick.
local function EnsureAIRunning()
    pcall(function()
        if not MonsterAI.IsAIRunning() then
            printf("EotW: starting the Monster AI")
            MonsterAI.StartAI()
        end
    end)
end

local function EnsureAIStopped()
    pcall(function()
        if MonsterAI.active == true or MonsterAI.IsAIRunning() then
            printf("EotW: stopping the Monster AI")
            MonsterAI.StopAI()
        end
    end)
end

--This client is no longer the elected host (the map script's onLoseHost):
--its Monster AI stops; the new host's tick starts its own.
function EncounterOfTheWeekGame.MapScriptLoseHost(ctx)
    printf("EotW: this client is no longer the host")
    EnsureAIStopped()
end

--Host only: permanently record that combat has begun. Read by every client's
--confinement driver -- once stamped, the start-zone confinement never
--returns, so a resume mid- or post-combat is unrestricted.
local function RecordCombatStarted()
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    if doc.data.combatStarted == true then
        return
    end
    doc:BeginChange()
    doc.data.combatStarted = true
    doc:CompleteChange("Encounter of the Week: combat started", {undoable = false})
    EncounterOfTheWeekGame.NoteSurveyPart("combat")
    --the beat index the way GetBeatIndex (declared further down) reads it.
    local beat = nil
    pcall(function() beat = EncounterMontage.GetDoc().data.beat end)
    EncounterOfTheWeekGame.AnalyticsPhase("combat", beat)
end

--Host only: note that this game reached a part the beta survey asks about
--("narrative" for any narrative, montage or negotiation beat; "combat").
--Unlike combatStarted it survives a series' next part, so the survey at the
--end covers the whole run.
function EncounterOfTheWeekGame.NoteSurveyPart(part)
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    local parts = doc.data.surveyParts
    if type(parts) == "table" and parts[part] == true then
        return
    end
    doc:BeginChange()
    doc.data.surveyParts = doc.data.surveyParts or {}
    doc.data.surveyParts[part] = true
    doc:CompleteChange("Encounter of the Week: survey part", {undoable = false})
end

--Has this game's combat begun, on any client: the host's permanent stamp,
--or (before the stamp replicates) a live initiative queue. The HUD's
--Encounter Rules button appears on it.
function EncounterOfTheWeekGame.CombatStarted()
    if mod:GetDocumentSnapshot(STATE_DOC_ID).data.combatStarted == true then
        return true
    end
    local queue = dmhub.initiativeQueue
    return queue ~= nil and not queue.hidden
end

--Consecutive host ticks the met outcome condition has been observed with
--every client ability-idle; the award waits for AWARD_HOLD_TICKS of them so
--the fight visibly settles (and any just-started prompt's busy stamp has
--time to replicate) before the screen takes over. heldLoggedFor is the
--m_outcomeMetTime whose held award was logged, so the "award held by" line
--prints once per met outcome rather than every tick. metTime is when the
--outcome now on screen was first met (m_outcomeMetTime, kept past the award),
--so a Proceed stamped before it is known to be stale (8KRBSRC2). One table,
--not more locals: this file's main chunk is at Lua's 200-local limit.
---@type {holdTicks: integer, heldLoggedFor: number|nil, metTime: number|nil}
local m_award = {holdTicks = 0, heldLoggedFor = nil, metTime = nil}
local AWARD_HOLD_TICKS = 2

--When the outcome condition was FIRST observed met (whether or not clients
--were still ability-busy), so the award can linger a dramatic beat after the
--killing blow before the banner takes over. This runs concurrently with the
--prompt wait above -- a fight whose final prompts take longer than the
--linger pays no extra delay. Reset whenever the condition reads unmet.
local m_outcomeMetTime = nil
local OUTCOME_LINGER_SECONDS = 5

--Heroes in the initiative queue that are not dead. Dying heroes count as
--living (see the defeat check below); a hero with no token on the map is
--ignored, like CountLiveCombatants does.
local function CountLivingHeroes(queue)
    local count = 0
    local seen = {}
    for initiativeid, _ in pairs(queue.entries) do
        local tokens = InitiativeQueue.GetTokensForInitiativeId(initiativeid)
        for _, token in ipairs(tokens or {}) do
            if token ~= nil and not seen[token.charid] then
                seen[token.charid] = true
                local props = token.properties
                if props ~= nil and props:IsHero() and not props:IsDead() then
                    count = count + 1
                end
            end
        end
    end
    return count
end

--Host only, every tick while combat is live: award victory/defeat once the
--encounter's conditions are met (the existing evaluators the Director's
--objective strip uses) AND no client has an ability prompting -- the
--victory screen must never interrupt a roll dialog or prompt mid-ability.
--While an outcome is on screen, execute a player's relayed Proceed.
--Everything is pcall-guarded: a rules hiccup must never kill the host tick.
local function CheckEncounterOutcome(queue)
    local live = nil
    pcall(function()
        local l = queue:try_get("liveEncounter")
        if type(l) == "table" then
            live = l
        end
    end)
    if live == nil then
        return
    end

    local outcome = nil
    pcall(function() outcome = live:GetAwardedOutcome() end)
    if outcome ~= nil then
        --the victory/defeat screen is up everywhere. A player pressing
        --Proceed stamps proceedRequested (see the proceed override); run the
        --full Director teardown on their behalf -- after the Victory award,
        --which must never be skipped by a quick Proceed.
        local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
        local requested = doc.data.proceedRequested
        --a stamp from before this outcome was first met belongs to an earlier
        --screen (a lagging client's late press on the last series part's
        --victory, 8KRBSRC2); acting on it would end this fight unseen. Drop it.
        --m_award.metTime is nil after a host reload: trust the stamp then.
        local metTime = m_award.metTime
        if type(requested) == "number" and metTime ~= nil and requested < metTime then
            printf("EotW: ignoring a stale Proceed request (%.1fs before this outcome)", metTime - requested)
            doc:BeginChange()
            doc.data.proceedRequested = nil
            doc:CompleteChange("Encounter of the Week: stale proceed dropped", {undoable = false})
            requested = nil
        end
        if outcome == "victory" then
            AutoAwardVictories(live, requested ~= nil)
        end
        if requested ~= nil then
            printf("EotW: a player pressed Proceed; ending the encounter")
            --the teardown below can come before this client's 1s conclusion
            --watcher has seen the outcome; note it now, or the host is never
            --sent home.
            pcall(function() Series.NoteOutcome(live, outcome) end)
            pcall(function() DSVictoryScreen.ProceedEndCombat() end)
            doc:BeginChange()
            doc.data.proceedRequested = nil
            doc:CompleteChange("Encounter of the Week: proceed handled", {undoable = false})
        end
        return
    end

    local victory = false
    pcall(function() victory = live:CheckVictory() == true end)
    --the script's "Victory: every Dwarf on the map is defeated" line wins
    --too, whatever the encounter's own condition says.
    if not victory then
        local reinforcements = rawget(_G, "EncounterReinforcements")
        if reinforcements ~= nil then
            pcall(function() victory = reinforcements.ClearMapVictory() == true end)
        end
    end

    local defeat = false
    if not victory then
        --defeat = a script-declared defeat condition, or every hero DEAD.
        --Deliberately not CountLiveCombatants: that counts hitpoints > 0,
        --so a DYING hero (0 or less, above the death threshold) reads as
        --down there -- but a dying hero still takes turns in Draw Steel
        --and can win the fight, so only actual deaths count here.
        pcall(function()
            if live:CheckDefeat() == true then
                defeat = true
            elseif CountLivingHeroes(queue) <= 0 then
                defeat = true
            end
        end)
    end

    if not victory and not defeat then
        m_award.holdTicks = 0
        m_outcomeMetTime = nil
        --a death trigger or a late arrival undid an announced victory.
        EncounterOfTheWeekGame.SetVictoryPending(live, false)
        return
    end

    --the condition is met: stamp when we first saw it (the linger clock runs
    --from here, busy or not), then wait until no client has an ability
    --prompting (local check is live; remote clients via their mirror
    --stamps), and hold for AWARD_HOLD_TICKS consecutive idle ticks.
    if m_outcomeMetTime == nil then
        m_outcomeMetTime = dmhub.serverTime
    end

    --a victory is announced at once: players can start no new ability and
    --the Monster AI no new turn (LiveEncounter:OutcomeDecided).
    EncounterOfTheWeekGame.SetVictoryPending(live, victory)

    local busy = false
    local busyReason = nil
    pcall(function() busy, busyReason = AnyClientAbilityBusy() end)

    --abilities already running get VICTORY_MAX_WAIT_SECONDS from the killing
    --blow; then the screen goes up and every client cancels what is left
    --(EncounterOfTheWeekGame.CancelCastsOnVictory).
    if victory and math.abs(dmhub.serverTime - m_outcomeMetTime) >= EncounterOfTheWeekGame.VICTORY_MAX_WAIT_SECONDS then
        if busy then
            printf("EotW: victory met %.1fs ago; not waiting for %s any longer", dmhub.serverTime - m_outcomeMetTime, tostring(busyReason))
        end
        EncounterOfTheWeekGame.HostAwardOutcome(queue, live, true)
        return
    end

    if busy then
        m_award.holdTicks = 0
        if m_award.heldLoggedFor ~= m_outcomeMetTime then
            m_award.heldLoggedFor = m_outcomeMetTime
            printf("EotW: %s met; award held by %s", victory and "victory" or "defeat", tostring(busyReason))
        end
        return
    end

    m_award.holdTicks = m_award.holdTicks + 1
    if m_award.holdTicks < AWARD_HOLD_TICKS then
        return
    end
    --cap the counter so later ticks re-enter here while the linger holds.
    m_award.holdTicks = AWARD_HOLD_TICKS

    --idle hold satisfied; also let the moment breathe -- the banner waits
    --OUTCOME_LINGER_SECONDS from the killing blow. math.abs so a serverTime
    --rebase releases the wait rather than wedging it.
    if math.abs(dmhub.serverTime - m_outcomeMetTime) < OUTCOME_LINGER_SECONDS then
        return
    end

    EncounterOfTheWeekGame.HostAwardOutcome(queue, live, victory)
end

--Host: put the victory (victory = true) or defeat screen up for everyone.
--Shared by the condition check above and the Developer menu's forced outcome.
--(A module field, not a local: this file is at Lua's 200-local limit.)
---@param victory boolean
function EncounterOfTheWeekGame.HostAwardOutcome(queue, live, victory)
    m_award.holdTicks = 0
    m_award.metTime = m_outcomeMetTime or dmhub.serverTime
    m_outcomeMetTime = nil
    --the award replaces the announcement (uploaded with it below).
    live.victoryPendingAt = 0

    if victory then
        printf("EotW: victory condition met; showing the victory screen")
        --a series part decides what it carries forward now, once: the
        --montage outcome, the round, "# Results" (practice games too).
        pcall(function()
            local montage = rawget(_G, "EncounterMontage")
            if montage ~= nil then
                local numHeroes = tonumber(dmhub.GetSettingValue("numheroes")) or 5
                montage.DecideSeriesResult(montage.FindMapScript(), true, numHeroes, tonumber(queue.round))
            end
        end)
        live.victoryAwarded = true
        dmhub:UploadInitiativeQueue()
    else
        printf("EotW: the heroes are defeated; showing the defeat screen")
        live.defeatAwarded = true
        dmhub:UploadInitiativeQueue()
    end

    local living = nil
    pcall(function() living = CountLivingHeroes(queue) end)
    EncounterOfTheWeekGame.AnalyticsPhase(cond(victory, "victory", "defeat"), nil, { livingHeroes = living })
end

--How long abilities still resolving when the fight is won may run before the
--victory screen goes up and they are cancelled (David, 2026-12-01).
EncounterOfTheWeekGame.VICTORY_MAX_WAIT_SECONDS = 6

--Host: announce (pending = true) or withdraw a victory that is about to be
--awarded. Writes only on a change. The first announcement shows the Victory
--banner to everyone; the "eotw-victory" cast gate and the Monster AI read it.
---@param live LiveEncounter
---@param pending boolean
function EncounterOfTheWeekGame.SetVictoryPending(live, pending)
    local was = (tonumber(live:try_get("victoryPendingAt", 0)) or 0) > 0
    if was == pending then
        return
    end
    live.victoryPendingAt = cond(pending, dmhub.serverTime, 0)
    dmhub:UploadInitiativeQueue()
    if pending then
        printf("EotW: victory condition met; announced, no new abilities or monster turns")
        pcall(function()
            DramaticBanner.Show{ text = UIText.T("encounter.victory.banner") }
        end)
    else
        printf("EotW: the victory condition is no longer met; play goes on")
    end
end

--Every client, from the 1s driver: when an announced victory is awarded,
--cancel the abilities this client still has running (the host stopped
--waiting for them). Once, on that change only, so a cast started later (the
--end-of-combat teardown) is left alone. A victory the Director or the
--developer menu awards with no announcement cancels nothing.
function EncounterOfTheWeekGame.CancelCastsOnVictory()
    local state = "none"
    pcall(function()
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            return
        end
        local live = q:try_get("liveEncounter")
        if type(live) ~= "table" then
            return
        end
        if live:GetAwardedOutcome() == "victory" then
            state = "awarded"
        elseif (tonumber(live:try_get("victoryPendingAt", 0)) or 0) > 0 then
            state = "pending"
        end
    end)
    local previous = EncounterOfTheWeekGame._victoryCastState
    EncounterOfTheWeekGame._victoryCastState = state
    if state == "awarded" and previous == "pending" then
        ActivatedAbility.CancelAllCasts("Encounter of the Week victory")
    end
end

--Game-scoped settings every EotW game forces to a fixed value.
--
--Strict rules: every "Strict..." Rules Enforcement option, plus the
--engine's "Strictly Enforce Movement Rules". All of these gate on
--(not dmhub.isDM) -- which, under player-host mode, reads false on the
--HOST too, so the rules bind every human in the game. The Monster AI is
--unaffected: its capability paths read IsDMOrPlayerHost.
--
--Automatic Rule Adjudication sits in the same section but is not a
--restriction: the game makes table calls (e.g. Black Ash Teleport's "do you
--have cover to hide?") itself, for everyone, so a directorless game never
--leaves them to the players' honour.
--
--Monster stamina: players always see every monster's stamina BAR, but
--not the exact amount. The "lifebar" status bar reaches a player through
--its showToEnemies rung (TokenUI.lua ShouldShowElement), which
--enemystambardisplay turns off at its "none" default; "bar" shows the bar
--with no value or percentage, and the minion squad HUD (MCDMMinion.lua)
--reads the same setting. Bars are shown outside combat too
--(hpbarsonlyincombat off) so the monsters' stamina is visible from the
--moment the heroes arrive, not only once the map script opens initiative.
--
--Monster Info: the feature is always on in EotW (monsterinfo, declared in
--Draw Steel Core Rules/MonsterKnowledge.lua) with automatic learning
--(monsterinfoautolearn), so players learn the monsters' stat blocks by
--fighting them -- the one sanctioned route to exact stamina (third kill).
--
--Game-scoped settings are only editable from the dmonly Game settings tab,
--so nobody in a player-host game can flip them; the host tick re-asserts
--them regardless.
local g_forcedGameSettings = {
    { id = "strictmovementrules", value = true },  --Strictly Enforce Movement Rules (engine)
    { id = "strict:movement", value = true },      --Strictly Enforce Ability Movement Rules
    { id = "strict:targeting", value = true },     --Strictly Enforce Targeting Rules
    { id = "strict:resources", value = true },     --Strictly Enforce Action Economy and Resource Costs
    { id = "strict:inventory", value = true },     --Strict Inventory Management
    { id = "strict:rolls", value = true },         --Strictly Enforce Rolls
    { id = "strict:autoadjudicate", value = true }, --Automatic Rule Adjudication
    { id = "enemystambardisplay", value = "bar" }, --enemy stamina bars: bar only, no value
    { id = "hpbarsonlyincombat", value = false },  --stamina bars shown outside combat too
    { id = "monsterinfo", value = true },          --Monster Info: players learn monster stat blocks
    { id = "monsterinfoautolearn", value = true }, --...automatically, from combat events
    { id = "strict:hiddeninvisible", value = true }, --Hidden Creatures are Invisible (to players and the player host)
}

--Force every forced game setting to its value, writing only the ones not
--already there (these are game-scoped settings, so each write replicates).
--
--"enemystambardisplay" is the one that is not a constant: a week that
--unlocked Intelligence sells the enemy's health on the Tactical Preparation
--screen, so the level the party bought decides what the bars show (nothing
--at all until they buy the first notch). Weeks without the feature keep the
--game mode's own "bar only" (EncounterPrep.EnemyStaminaDisplay).
local function EnforceStrictRules()
    for _,entry in ipairs(g_forcedGameSettings) do
        local value = entry.value
        if entry.id == "enemystambardisplay" then
            local prep = rawget(_G, "EncounterPrep")
            if prep ~= nil then
                pcall(function() value = prep.EnemyStaminaDisplay() end)
            end
        end
        if dmhub.GetSettingValue(entry.id) ~= value then
            dmhub.SetSettingValue(entry.id, value)
        end
    end

    --a "Parallax: Slight" line under the script's "# Encounter" fixes the
    --game's Parallax for the part being played (each part of a series reads
    --its own script). With no line the game's setting is left alone.
    local parallax = nil
    pcall(function()
        local montage = rawget(_G, "EncounterMontage")
        if montage ~= nil then
            parallax = EncounterScript.FindParallaxInstruction(montage.FindMapScript().parse)
        end
    end)
    --(compared with a tolerance in case the value comes back as a float.)
    if parallax ~= nil and math.abs((tonumber(dmhub.GetSettingValue("parallaxratio")) or -1) - parallax.ratio) > 0.001 then
        dmhub.SetSettingValue("parallaxratio", parallax.ratio)
    end
end

--- a series' story --------------------------------------------------------

--Host: the story this series part starts from ("Carrying the story
--forward"): `carried` is the City's story for the host's account (arrival
--args) or a test's Story so far, nil for Part 1 or when nothing came. A
--story already seeded for this part (a resumed host) is kept.
function Series.SeedSeriesStory(carried)
    local montage = rawget(_G, "EncounterMontage")
    if montage == nil or montage.SeedStory == nil then
        return
    end
    --the part's When and Results boons need their effect assets made now,
    --long before they apply (a part may open straight on its fight).
    pcall(function() montage.PrepareBoonAssets(nil, montage.FindMapScript()) end)
    local ok, err = pcall(function()
        local part = EncounterOfTheWeekGame.ActivePart()
        local doc = montage.GetDoc()
        local story = doc.data.story
        if type(story) == "table" and story.seeded and tonumber(story.part) == part then
            return
        end
        doc:BeginChange()
        local seeded, seedErr = pcall(montage.SeedStory, doc, part, carried)
        doc:CompleteChange("Encounter of the Week: the story so far", { undoable = false })
        if not seeded then
            error(seedErr)
        end
        printf("EotW story: part %d starts with %s", part, carried ~= nil and "the story so far" or "no story carried")
    end)
    if not ok then
        printf("EotW story: seeding failed: %s", tostring(err))
    end
end

--- the script's beats --------------------------------------------------

--The current beat index, host-stamped in the montage runtime's document so
--late joiners and resumes agree on where the script is.
local function GetBeatIndex()
    local index = 1
    pcall(function()
        local v = EncounterMontage.GetDoc().data.beat
        if type(v) == "number" then
            index = v
        end
    end)
    return index
end

local function SetBeatIndex(index)
    local doc = EncounterMontage.GetDoc()
    doc:BeginChange()
    doc.data.beat = index
    doc:CompleteChange("Encounter of the Week: script beat", { undoable = false })
end

--- branching: which beat plays next ------------------------------------------
--A beat may leave by a "Go to:" (another beat, Conclusion or Defeat), and a
--beat whose "Only if:" is false is skipped. These read only the shared
--script document, so the host and every client agree.

--Where beat `index` was told to go next ({ key, name }), or nil to carry on
--to the next beat: a narrative's last route, a negotiation deal's own
--"Go to:" else the negotiation's, any other beat's own "Go to:".
function EncounterOfTheWeekGame.BeatExitTaken(script, index)
    local beat = script.parse.beats[index]
    if beat == nil then
        return nil
    end
    if beat.kind == "narrative" then
        local state = EncounterMontage.GetState()
        if state ~= nil and state.beatIndex == index and type(state.exitTarget) == "table" then
            return state.exitTarget
        end
        return nil
    elseif beat.kind == "negotiation" then
        local negotiation = rawget(_G, "EncounterNegotiation")
        local state = negotiation ~= nil and negotiation.GetState() or nil
        local result = (state ~= nil and state.beatIndex == index) and state.result or nil
        if type(result) == "table" and (result.outcome == "deal" or result.outcome == "nodeal") then
            local offer = (beat.offers or {})[(tonumber(result.interest) or -1) + 1]
            if offer ~= nil and offer.exit ~= nil then
                return offer.exit
            end
        end
    end
    return beat.exit
end

--What plays after beat `index`: a beat index, "conclusion" / "defeat", or
--nil when the script has run out.
function EncounterOfTheWeekGame.NextBeatAfter(script, index)
    return EncounterScript.NextBeat(script.parse, index, EncounterOfTheWeekGame.BeatExitTaken(script, index), EncounterMontage.Story())
end

--Host: a "Go to: Conclusion" / "Go to: Defeat" ends the part. It is noted in
--the montage document and the beat index moves past the last beat, so the
--script stops. The ending itself plays on the next host tick.
function EncounterOfTheWeekGame.RequestScriptEnding(script, kind)
    local pastEnd = #script.parse.beats + 1
    local doc = EncounterMontage.GetDoc()
    doc:BeginChange()
    if doc.data.scriptEnding == nil then
        doc.data.scriptEnding = { kind = kind, fought = doc.data.fought == true }
    end
    doc.data.beat = pastEnd
    doc:CompleteChange("Encounter of the Week: the part ends", { undoable = false })
    printf("EotW: the script sends the party to its %s", tostring(kind))
end

--Host, every tick while a "Go to: Conclusion" / "Go to: Defeat" has ended
--the part before any fight. The first call decides it as the end of a fight
--would: the series result (no rounds) and "# Results" for a victory. Then the
--stage dissolves over the next ticks; once it is gone the ending is marked
--handled, which is what every client waits for before showing the Conclusion
--or Defeat story. Returns nil when the script has not ended the part,
--"waiting" while the stage is still dissolving, and "done" once it is over.
--It is not called after a fight: there the beats after the fight end the part.
function EncounterOfTheWeekGame.HostFinishScriptEnding(script)
    local doc = EncounterMontage.GetDoc()
    local ending = doc.data.scriptEnding
    if type(ending) ~= "table" then
        return nil
    end
    if ending.handled then
        return "done"
    end
    local victory = ending.kind == "conclusion"
    if not ending.decided then
        if victory then
            local ok, err = pcall(function()
                local numHeroes = tonumber(dmhub.GetSettingValue("numheroes")) or 5
                EncounterMontage.DecideSeriesResult(script, true, numHeroes, nil, false)
            end)
            if not ok then
                printf("EotW: the series result for a part won without a fight failed: %s", tostring(err))
            end
        end
        printf("EotW: the part ends without a fight: %s", cond(victory, "victory", "defeat"))
        EncounterOfTheWeekGame.AnalyticsPhase(cond(victory, "victory", "defeat"), nil, { fought = false })
        doc:BeginChange()
        doc.data.scriptEnding.decided = true
        doc:CompleteChange("Encounter of the Week: the part is decided", { undoable = false })
    end
    --the stage has to dissolve on every screen first; DismissStage takes it
    --down over several ticks and says when it is gone.
    local gone = true
    local dismissed, result = pcall(EncounterMontage.DismissStage)
    if dismissed then
        gone = result == true
    end
    if not gone then
        return "waiting"
    end
    doc:BeginChange()
    doc.data.scriptEnding.handled = true
    doc.data.scriptEnding.outcome = cond(victory, "victory", "defeat")
    doc:CompleteChange("Encounter of the Week: the part has ended", { undoable = false })
    return "done"
end

--Host: move on from beat `index` without playing it (no runtime for it, or
--an unknown kind): the next beat that would play, as if it ran on.
function EncounterOfTheWeekGame.SkipBeat(script, index)
    local nextIndex = EncounterScript.NextBeat(script.parse, index, nil, EncounterMontage.Story())
    SetBeatIndex(nextIndex or (#script.parse.beats + 1))
end

--- after the fight ----------------------------------------------------------
--The beats that follow the fight on the party's path play once the fight is
--WON: the victory screen's Proceed tears combat down, the host tick moves
--the script on to them (stage "aftermath"), and every client holds its
--Conclusion screen (in a test, the end of the test) until they are done. A
--defeat skips them. Only one fight is played on any path.

--How many "# Encounter" beats the script has (a branching script may have
--several, one per path).
function EncounterOfTheWeekGame.FightCount(script)
    local count = 0
    for _, beat in ipairs((script ~= nil and script.parse ~= nil and script.parse.beats) or {}) do
        if beat.kind == "encounter" then
            count = count + 1
        end
    end
    return count
end

--The part's fight beat index: the last fight on the path, else the current
--beat if it is a fight, else the first fight written; nil when there is none.
function EncounterOfTheWeekGame.FightBeatIndex(script)
    local beats = (script ~= nil and script.parse ~= nil and script.parse.beats) or {}
    local found = nil
    pcall(function()
        for _, rec in ipairs(EncounterMontage.GetDoc().data.path or {}) do
            local beat = type(rec) == "table" and beats[rec.index] or nil
            if beat ~= nil and beat.kind == "encounter" then
                found = rec.index
            end
        end
    end)
    if found ~= nil then
        return found
    end
    --play is on a fight beat it has not noted yet (its setup is starting).
    local current = beats[GetBeatIndex()]
    if current ~= nil and current.kind == "encounter" then
        return GetBeatIndex()
    end
    for i, beat in ipairs(beats) do
        if beat.kind == "encounter" then
            return i
        end
    end
    return nil
end

--The part's fight beat (see FightBeatIndex) and its index, or nil.
function EncounterOfTheWeekGame.FightBeat(script)
    script = script or EncounterMontage.FindMapScript()
    local index = EncounterOfTheWeekGame.FightBeatIndex(script)
    if index == nil then
        return nil, nil
    end
    return script.parse.beats[index], index
end

--The index of the first stage beat played after the part's fight, or nil
--when nothing follows it (it leaves by Conclusion, or the script ends).
function EncounterOfTheWeekGame.AfterEncounterBeat(script)
    --a combat-only game ends with its fight.
    if EncounterOfTheWeekGame.IsCombatOnly() then
        return nil
    end
    local fight = EncounterOfTheWeekGame.FightBeatIndex(script)
    if fight == nil then
        return nil
    end
    local target = EncounterOfTheWeekGame.NextBeatAfter(script, fight)
    if type(target) ~= "number" then
        return nil
    end
    local nextBeat = script.parse.beats[target]
    if nextBeat == nil or nextBeat.kind == "encounter" then
        return nil
    end
    return target
end

--This client: after a won fight, are the beats after it still to play (or
--playing)? The Conclusion waits while this is true. A host that never moves
--the script on (it left, or runs older code) is waited out after
--30 seconds, so nobody is stuck on the map. (A literal, not a local: this
--file is near Lua's 200-local ceiling.)
function EncounterOfTheWeekGame.AfterEncounterPending()
    if m_outcomeKind ~= "victory" then
        return false
    end
    --a part the script ended without a fight has no beats after a fight.
    local ending = nil
    pcall(function() ending = EncounterMontage.GetDoc().data.scriptEnding end)
    if type(ending) == "table" and not ending.fought then
        return false
    end
    local pending = false
    local notStarted = false
    pcall(function()
        local montage = rawget(_G, "EncounterMontage")
        if montage == nil then
            return
        end
        local script = montage.FindMapScript()
        local first = EncounterOfTheWeekGame.AfterEncounterBeat(script)
        if first == nil then
            return
        end
        local index = GetBeatIndex()
        local beat = script.parse.beats[index]
        if index == EncounterOfTheWeekGame.FightBeatIndex(script) then
            --the host has not moved the script on yet.
            pending = true
            notStarted = true
        elseif beat ~= nil and beat.kind ~= "encounter" then
            pending = true
        elseif montage.IsPresented() then
            --the last one is over; let its stage dissolve first.
            pending = true
        end
    end)
    if not notStarted then
        Series.afterEncounterWaitSince = nil
        Series.afterEncounterGaveUp = nil
        return pending
    end
    Series.afterEncounterWaitSince = Series.afterEncounterWaitSince or dmhub.Time()
    if dmhub.Time() - Series.afterEncounterWaitSince > 30 then
        if not Series.afterEncounterGaveUp then
            Series.afterEncounterGaveUp = true
            printf("EotW: the beats after the fight never started; concluding without them")
        end
        return false
    end
    return pending
end

--Host, every tick before combat: play the map's script. Each "# Montage"
--beat runs through EncounterMontage until it reports done; the
--"# Encounter" beat spawns the journal encounter's monsters (idempotent)
--and starts combat once, exactly as the pre-script flow did. A script with
--no montage therefore behaves as before, except that the spawn now happens
--here, on the first tick after every player has arrived, instead of during
--the host's arrival setup. Unknown beats are skipped.
--The runtime that plays a narrative beat: the montage engine, by
--EncounterGauntlet's rules (nil when the montage runtime is not loaded).
---@diagnostic disable-next-line: unused-local
function EncounterOfTheWeekGame.NarrativeRuntime(index)
    if rawget(_G, "EncounterGauntlet") == nil or rawget(_G, "EncounterMontage") == nil then
        return nil
    end
    return EncounterMontage
end

--Finish a stage beat (a montage or a narrative -- the two that own the
--full-screen stage) and open the next one. When the next beat is also a
--stage beat we do NOT hide: we seed it and present it under the same dialog
--id, so the stage's content swaps in place (and, because both beats usually
--name the same [[scene]], the backdrop does not even blink). Its first tick
--runs here too, so the new beat opens on its first section/round instead of
--sitting in "arriving" until the next tick. Only a beat that hands back to
--the map -- the encounter, or the end of the script -- hides the stage.
local function AdvanceFromStageBeat(script, index, montage)
    --the beat that really plays next: this beat's "Go to:", else the next
    --written beat, skipping any whose "Only if:" is false.
    local target = EncounterOfTheWeekGame.NextBeatAfter(script, index)
    if type(target) == "string" then
        EncounterOfTheWeekGame.RequestScriptEnding(script, target)
        return
    end
    local nextIndex = target or (#script.parse.beats + 1)
    local nextBeat = script.parse.beats[nextIndex]
    local narrative = EncounterOfTheWeekGame.NarrativeRuntime(nextIndex)

    --Order matters: SEED the next beat's state first, and only then stamp the
    --beat index. The stage picks its body from the beat index, so stamping it
    --first would leave one refresh in which the new body renders the PREVIOUS
    --beat's state -- a flash of the wrong section. Seeding first just means
    --the old body draws its own (finished) state for one more refresh, which
    --is what is already on screen.
    if nextBeat ~= nil and nextBeat.kind == "montage" then
        montage.Begin(script, nextBeat, nextIndex)
        SetBeatIndex(nextIndex)
        pcall(montage.HostTick, script, nextBeat, nextIndex)
        return
    end
    if nextBeat ~= nil and nextBeat.kind == "narrative" and narrative ~= nil then
        narrative.Begin(script, nextBeat, nextIndex)
        SetBeatIndex(nextIndex)
        pcall(narrative.HostTick, script, nextBeat, nextIndex)
        return
    end
    local negotiation = rawget(_G, "EncounterNegotiation")
    if nextBeat ~= nil and nextBeat.kind == "negotiation" and negotiation ~= nil then
        negotiation.Begin(script, nextBeat, nextIndex)
        SetBeatIndex(nextIndex)
        pcall(negotiation.HostTick, script, nextBeat, nextIndex)
        return
    end

    --Not a stage beat: the surface has to go, but NOT here. The encounter
    --beat dismisses it once its monsters are placed, so the spawn happens
    --behind the scene and the dissolve reveals a battlefield that is already
    --set; a script that simply ends dismisses it from the "no such beat"
    --branch of RunScriptBeat. Hiding here would snap it away instead.
    SetBeatIndex(nextIndex)
end

local m_reportedBeat = nil
--Host: one eotw_montage_end per finished montage beat -- its length in
--rounds, how many tests and how they landed (tier counts), and what the
--party won or let slip. Read from the montage's own state before the
--script moves on.
local m_montageReported = {}
local function AnalyticsMontageEnd(montage, index, beat)
    if m_montageReported[index] then
        return
    end
    m_montageReported[index] = true
    pcall(function()
        local m = montage.GetDoc().data.montage or {}
        local tiers = { 0, 0, 0 }
        local tests, unrolled, delves, knacks = 0, 0, 0, 0
        for _, line in ipairs(m.log or {}) do
            if line.delve then
                delves = delves + 1
            else
                tests = tests + 1
                local tier = tonumber(line.tier)
                if tier ~= nil and tiers[tier] ~= nil then
                    tiers[tier] = tiers[tier] + 1
                else
                    unrolled = unrolled + 1
                end
                if line.knack ~= nil then
                    knacks = knacks + 1
                end
            end
        end
        local function Count(t)
            local n = 0
            for _, v in pairs(t or {}) do
                if v then
                    n = n + 1
                end
            end
            return n
        end
        EotwAnalytics.Track("eotw_montage_end", {
            beat = index,
            title = beat.title,
            rounds = m.round,
            tests = tests,
            tier1 = tiers[1],
            tier2 = tiers[2],
            tier3 = tiers[3],
            unrolled = unrolled,
            knacks = knacks,
            delves = delves,
            vanquished = Count(m.vanquished),
            taken = Count(m.taken),
            consequences = #(m.consequences or {}),
        })
    end)
end

local function RunScriptBeat(ctx)
    local montage = rawget(_G, "EncounterMontage")
    if montage == nil then
        --older module without the montage runtime: the pre-script flow.
        local sides = GatherCombatSides()
        if sides == nil then
            return
        end
        ctx:RunOnce("draw-steel", function()
            StartEncounterCombat(sides)
        end)
        return
    end

    local script = montage.FindMapScript()
    --A part marked "Coming soon" never plays in a real game, even if a party
    --somehow reached it. Tests can still play it, and so can the Proving
    --Pits when it is only "Coming soon at the Town Gate".
    if script.parse.part ~= nil and not EncounterOfTheWeekGame.IsTestRunning()
        and EncounterScript.ComingSoonLocks(script.parse.part.comingSoon, EncounterOfTheWeekGame.IsPracticeGame()) then
        if not Series.reportedComingSoon then
            Series.reportedComingSoon = true
            printf("EotW: Part %d is marked 'Coming soon', so it does not run outside a test", script.parse.part.number)
        end
        return
    end
    local beats = script.parse.beats
    local index = GetBeatIndex()
    local beat = beats[index]
    if beat == nil then
        --the script has run out: dissolve the stage away if it is still up.
        pcall(montage.DismissStage)
        if m_reportedBeat ~= index then
            m_reportedBeat = index
            if #beats == 0 then
                printf("EotW: this map has no script and no encounter; nothing to run")
            else
                printf("EotW: the script has ended (beat %d of %d) without an encounter", index, #beats)
            end
        end
        return
    end
    --a beat whose "Only if:" is false is skipped before it begins. The beat
    --before it normally skips past it already; this catches a beat play
    --starts on (the first beat, a test, /eotwstartat). Once the beat has
    --begun it is not checked again: the beat may change what it reads.
    local begun = false
    pcall(function() begun = montage.PathHasBeat(montage.GetDoc(), index) end)
    if beat.playIf ~= nil and not begun then
        local landed = EncounterScript.LandOnBeat(script.parse, index, montage.Story())
        if landed ~= index then
            printf("EotW: skipping beat %d (%s): its 'Only if' is false", index, EncounterScript.BeatLabel(beat))
            SetBeatIndex(landed or (#beats + 1))
            return
        end
    end

    if beat.kind == "montage" then
        EncounterOfTheWeekGame.AnalyticsPhase("montage", index, { title = beat.title })
        EncounterOfTheWeekGame.NoteSurveyPart("narrative")
        local status = montage.HostTick(script, beat, index)
        if status == "done" then
            printf("EotW: montage beat %d complete", index)
            AnalyticsMontageEnd(montage, index, beat)
            AdvanceFromStageBeat(script, index, montage)
        end
        return
    end

    if beat.kind == "narrative" then
        local narrative = EncounterOfTheWeekGame.NarrativeRuntime(index)
        if narrative == nil then
            --an older module without the narrative runtime: skip the beat
            --rather than stalling the script forever.
            printf("EotW: skipping narrative beat %d (this client has no narrative runtime)", index)
            EncounterOfTheWeekGame.SkipBeat(script, index)
            return
        end
        EncounterOfTheWeekGame.AnalyticsPhase("narrative", index, { title = beat.title })
        EncounterOfTheWeekGame.NoteSurveyPart("narrative")
        local status = narrative.HostTick(script, beat, index)
        if status == "done" then
            printf("EotW: narrative beat %d complete", index)
            AdvanceFromStageBeat(script, index, montage)
        end
        return
    end

    if beat.kind == "negotiation" then
        local negotiation = rawget(_G, "EncounterNegotiation")
        if negotiation == nil then
            printf("EotW: skipping negotiation beat %d (this client has no negotiation runtime)", index)
            EncounterOfTheWeekGame.SkipBeat(script, index)
            return
        end
        EncounterOfTheWeekGame.AnalyticsPhase("negotiation", index, { title = beat.title })
        EncounterOfTheWeekGame.NoteSurveyPart("narrative")
        local status = negotiation.HostTick(script, beat, index)
        if status == "done" then
            printf("EotW: negotiation beat %d complete", index)
            AdvanceFromStageBeat(script, index, montage)
        end
        return
    end

    if beat.kind ~= "encounter" then
        printf("EotW: skipping unknown script beat %d (%s)", index, tostring(beat.title))
        EncounterOfTheWeekGame.SkipBeat(script, index)
        return
    end

    --the encounter beat. First, when the week unlocked Intelligence, the
    --Tactical Preparation screen: the party spends what they learned on
    --surprise, the traps and the enemy's health. It runs BEFORE the setup
    --below because what they buy decides it -- a trap reveal is banked here
    --and applied with the rest when the zones go down.
    local zones = rawget(_G, "EncounterZones")
    local numHeroes = tonumber(dmhub.GetSettingValue("numheroes")) or 5

    --The battlefield, behind the stage: the When lines, the script's setup
    --instructions (traps placed in their zones, the spare zones trimmed away)
    --and the spawn. All idempotent, so every tick may call it; the spawn
    --runs one group per frame (async) and reports SPAWNING until it is done.
    local function ReadyBattlefield()
        --note the fight on the path, once, so "the party went to" and
        --"there was no fight" see it.
        local okPath, errPath = pcall(function()
            local doc = montage.GetDoc()
            if doc.data.fought ~= true then
                doc:BeginChange()
                local noted, noteErr = pcall(montage.NotePathBeat, doc, beat, index)
                doc:CompleteChange("Encounter of the Week: fight begins", { undoable = false })
                if not noted then
                    error(noteErr)
                end
                --with several fights the arrival bounded the map to the first
                --one written; bound it (and share it) for this one instead,
                --after dropping the play area cached for that first fight.
                if EncounterOfTheWeekGame.FightCount(script) > 1 then
                    m_playArea = nil
                    ApplyPlayRegion()
                end
            end
        end)
        if not okPath then
            printf("EotW: noting the fight on the path failed: %s", tostring(errPath))
        end
        --a series part's "When <condition>:" lines (more Malice for a rite
        --gone further), once, before anything is set up.
        if beat.when ~= nil and #beat.when > 0 then
            local okWhen, errWhen = pcall(function()
                local doc = montage.GetDoc()
                if not (doc.data.whenApplied or {})["b" .. tostring(index)] then
                    doc:BeginChange()
                    local applied, applyErr = pcall(montage.ApplyWhenLines, doc, beat, index, nil)
                    doc:CompleteChange("Encounter of the Week: When lines", { undoable = false })
                    if not applied then
                        error(applyErr)
                    end
                end
            end)
            if not okWhen then
                printf("EotW story: When lines failed: %s", tostring(errWhen))
            end
        end
        if zones ~= nil then
            local okSetup, errSetup = pcall(zones.RunEncounterSetup, beat)
            if not okSetup then
                printf("EotW: encounter zone setup failed: %s", tostring(errSetup))
            end
        end
        return EncounterOfTheWeekGame.SpawnEncounterMonsters(numHeroes, { async = true })
    end

    local prep = rawget(_G, "EncounterPrep")
    if prep ~= nil and prep.Required() then
        EncounterOfTheWeekGame.AnalyticsPhase("prep", index)
        local status = prep.HostTick(script, beat, index)
        if status ~= "done" then
            --the party has bought what they will: get the battlefield ready
            --behind the result screen, so it is waiting when that screen ends.
            local state = nil
            pcall(function() state = prep.GetState() end)
            if type(state) == "table" and state.phase == "resolved" then
                ReadyBattlefield()
            end
            return
        end
    end

    local ok, err = ReadyBattlefield()
    if not ok then
        if err ~= EncounterOfTheWeekGame.SPAWNING and m_reportedBeat ~= index then
            m_reportedBeat = index
            printf("EotW: encounter spawn failed: %s", tostring(err))
        end
        return
    end

    local sides = GatherCombatSides()
    if sides == nil then
        return
    end

    --A montage that revealed the traps: the zones turn player-visible now,
    --behind the stage, so they are on the map when it comes through.
    if zones ~= nil then
        pcall(zones.ApplyPendingReveals)
        --and any object a clause revealed ("reveal the Treasure Chest
        --object") switches on with them.
        if zones.ApplyPendingObjectReveals ~= nil then
            pcall(zones.ApplyPendingObjectReveals)
        end
    end

    --The monsters were placed behind the stage, so nothing popped in on a bare
    --map. Now dissolve the stage away and let the battlefield come through it;
    --only once it is really gone does Draw Steel roll, so the banner plays
    --over the map rather than over a scene nobody can see past.
    if not montage.DismissStage() then
        return
    end

    local started = ctx:RunOnce(string.format("draw-steel-%d", index), function()
        StartEncounterCombat(sides)
    end)
    if not started then
        RecoverLostCombatStart(sides)
    end
end

--- developer: skip to combat ----------------------------------------------

--The index of the encounter beat a "Skip to Combat" would jump to, or nil
--when there is nothing to skip: the script must be on a montage or narrative
--beat, before combat, with an encounter beat somewhere after it.
local function SkipToCombatTarget()
    if not (EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestRunning()) then
        return nil
    end
    local queue = dmhub.initiativeQueue
    if queue ~= nil and not queue.hidden then
        return nil
    end
    local montage = rawget(_G, "EncounterMontage")
    if montage == nil then
        return nil
    end
    local target = nil
    pcall(function()
        local script = montage.FindMapScript()
        local beats = script.parse.beats
        local index = GetBeatIndex()
        local beat = beats[index]
        if beat == nil or (beat.kind ~= "montage" and beat.kind ~= "narrative" and beat.kind ~= "negotiation") then
            return
        end
        --follow the path from here with the story so far, each beat by its
        --own "Go to:"; if a later choice still decides it, take the first
        --fight written after this beat.
        local at = index
        for _ = 1, #beats do
            local nextIndex = EncounterOfTheWeekGame.NextBeatAfter(script, at)
            if type(nextIndex) ~= "number" then
                break
            end
            if beats[nextIndex].kind == "encounter" then
                target = nextIndex
                return
            end
            at = nextIndex
        end
        for i = index + 1, #beats do
            if beats[i].kind == "encounter" then
                printf("EotW: skip to combat: no fight on the path from here yet; taking the first written one, %s", EncounterScript.BeatLabel(beats[i]))
                target = i
                return
            end
        end
    end)
    return target
end

--Abandon the montage/narrative where it stands and point the script at its
--encounter beat. The host tick then plays that beat the normal way (prep,
--trap setup, spawn, stage dissolve, Draw Steel). Consequences and rewards of
--the skipped beats are NOT applied.
function EncounterOfTheWeekGame.DevSkipToCombat()
    local target = SkipToCombatTarget()
    if target == nil then
        print("EotW: nothing to skip -- the script is not on a montage or narrative before its encounter")
        return false
    end
    local doc = EncounterMontage.GetDoc()
    doc:BeginChange()
    --mark the stage beats finished (and drop any pending roll) so no client
    --keeps treating them as live.
    if type(doc.data.montage) == "table" then
        doc.data.montage.phase = "done"
        doc.data.montage.turn = nil
    end
    if type(doc.data.narrative) == "table" then
        doc.data.narrative.phase = "done"
    end
    doc.data.beat = target
    doc:CompleteChange("Encounter of the Week: skip to combat", { undoable = false })
    printf("EotW: developer skipped to the encounter beat (%d)", target)
    return true
end

--Host, at setup: a combat-only game (IsCombatOnly) points the script at its
--first encounter beat before anything has started, so no narrative or
--montage opens; the host tick then plays that beat the normal way. Does
--nothing on a resume (the script has moved already) or with no fight.
function EncounterOfTheWeekGame.StartAtCombat()
    if not EncounterOfTheWeekGame.IsCombatOnly() or GetBeatIndex() ~= 1 then
        return
    end
    local montage = rawget(_G, "EncounterMontage")
    if montage == nil then
        return
    end
    local target = nil
    pcall(function()
        for i, beat in ipairs(montage.FindMapScript().parse.beats) do
            if beat.kind == "encounter" then
                target = i
                return
            end
        end
    end)
    if target == nil then
        printf("EotW: a combat-only game found no encounter in its script")
        return
    end
    local doc = montage.GetDoc()
    if target == 1 or doc.data.montage ~= nil or doc.data.narrative ~= nil then
        return
    end
    doc:BeginChange()
    doc.data.beat = target
    doc:CompleteChange("Encounter of the Week: combat only", { undoable = false })
    printf("EotW: combat only -- starting on the encounter beat (%d)", target)
end

--- conceding, and the developer's forced victory / defeat ------------------

--do...end keeps these helpers out of the file's 200 top-level locals.
do
--The live encounter an outcome could be awarded to now, or nil: on the client
--running the map script's host tick, in an EotW fight whose victory/defeat
--screen is not up yet. The award must come from that client: it alone drives
--the screen's Proceed and the teardown that follows.
local function LiveFightOnHost()
    if not (EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestRunning()) then
        return nil
    end
    local isHost = false
    pcall(function() isHost = MapScript.IsElectedHost(game.currentMapId) == true end)
    if not isHost then
        return nil
    end
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return nil
    end
    local live = nil
    pcall(function()
        local l = queue:try_get("liveEncounter")
        if type(l) == "table" and l:GetAwardedOutcome() == nil then
            live = l
        end
    end)
    if live == nil then
        return nil
    end
    return queue, live
end

--The fight a developer's forced outcome would end: as above, admins in dev mode only.
local function ForceOutcomeTarget()
    if not (devmode() and dmhub.isAdminAccount) then
        return nil
    end
    return LiveFightOnHost()
end

--True while the host can concede: a live EotW fight with no outcome up yet.
--Only the host's client qualifies (always so in a solo game).
---@return boolean
function EncounterOfTheWeekGame.CanConcede()
    return LiveFightOnHost() ~= nil
end

--The host gives up the fight: the defeat screen comes up for everyone at once,
--and the encounter ends exactly as a defeat would (no wait for open prompts).
---@return boolean conceded false when there was no fight to concede
function EncounterOfTheWeekGame.Concede()
    local queue, live = LiveFightOnHost()
    if queue == nil or live == nil then
        print("EotW: nothing to concede -- needs a live EotW encounter on the host, before its outcome")
        return false
    end
    print("EotW: the host conceded defeat")
    EncounterOfTheWeekGame.HostAwardOutcome(queue, live, false)
    return true
end

--End the current fight at once as a victory (true) or defeat (false), with no
--wait for open ability prompts or the usual linger after the last blow. The
--rest runs as for a real outcome: awards, series carry-over, story, exit.
---@param victory boolean
---@return boolean forced false when there was no fight to end
function EncounterOfTheWeekGame.DevForceOutcome(victory)
    local queue, live = ForceOutcomeTarget()
    if queue == nil or live == nil then
        print("EotW: no fight to end -- needs a live EotW encounter on the host, before its outcome")
        return false
    end
    printf("EotW: developer forced a %s", cond(victory, "victory", "defeat"))
    EncounterOfTheWeekGame.HostAwardOutcome(queue, live, victory)
    return true
end

--Rows for the title bar's Developer menu (CodexTitleBar.lua appends them).
function EncounterOfTheWeekGame.DeveloperMenuItems()
    if not devmode() then
        return {}
    end
    local items = {}
    if SkipToCombatTarget() ~= nil then
        items[#items+1] = {
            text = "Skip to Combat",
            click = function()
                EncounterOfTheWeekGame.DevSkipToCombat()
            end,
        }
    end
    if ForceOutcomeTarget() ~= nil then
        items[#items+1] = {
            text = "Force Victory",
            click = function()
                EncounterOfTheWeekGame.DevForceOutcome(true)
            end,
        }
        items[#items+1] = {
            text = "Force Defeat",
            click = function()
                EncounterOfTheWeekGame.DevForceOutcome(false)
            end,
        }
    end
    return items
end
end

--The map script's host tick: runs only on the elected host client (the game
--host -- the game's one Director). Drives the encounter state machine, with
--the current stage mirrored into the script's shared state:
--  (nil)      -> waiting for every expected player to arrive, then Draw Steel
--  "combat"   -> combat is live; watch for victory/defeat and keep the
--                Monster AI playing the monsters
--  "aftermath" -> a won fight's script beats after the encounter play
--                (narratives, montages, negotiations), then "complete"
--  "complete" -> combat ended; the AI is stopped and the script goes idle
--                (clients that saw the outcome exit to the titlescreen on
--                their own -- see UpdateEncounterConclusion)
function EncounterOfTheWeekGame.MapScriptHostThink(ctx)
    --a running authoring test plays wherever the election puts the host
    --tick, even on a client that is not the tester.
    if not (EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestRunning()) then
        return
    end

    --keep the forced game settings (strict rules, monster stamina
    --visibility) asserted for the life of the game (no-op writes are
    --skipped, so this is free when nothing changed).
    EnforceStrictRules()

    --a player who leaves hands their heroes to the host until they return
    --(EncounterPresence.lua). Not in an authoring test: one player.
    local presence = rawget(_G, "EncounterPresence")
    if presence ~= nil and not EncounterOfTheWeekGame.IsTestRunning() then
        local ok, err = pcall(presence.HostTick)
        if not ok then
            printf("EotW: presence tick failed: %s", tostring(err))
        end
    end

    --heroes who joined the game under way get room made for them.
    do
        local ok, err = pcall(EncounterOfTheWeekGame.LateHeroesHostTick)
        if not ok then
            printf("EotW: late join tick failed: %s", tostring(err))
        end
    end

    --equippable treasure a hero just gained goes on while there is room.
    do
        local ok, err = pcall(AutoEquipTreasure)
        if not ok then
            printf("EotW: auto-equip tick failed: %s", tostring(err))
        end
    end

    local queue = dmhub.initiativeQueue
    local queueLive = queue ~= nil and not queue.hidden
    local shared = ctx:GetShared()

    if queueLive then
        if shared.stage ~= "combat" then
            ctx:ModifyShared(function(s) s.stage = "combat" end)
        end
        --stamped independently of the stage flip so a host handover between
        --the flip and the stamp still lifts the players' confinement.
        RecordCombatStarted()
        --an arrangement still "arranging" now can never finish (ArrangeHostTick
        --only runs before combat): a queue started before the hold, or a server
        --reset lost the "done" write. Close it, and drop the held begin() so it
        --cannot start a second queue.
        do
            local ok, err = pcall(function()
                local arrange = ArrangeState()
                if arrange == nil or arrange.phase ~= "arranging" then
                    return
                end
                m_arrangeBegin = nil
                local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
                doc:BeginChange()
                doc.data.arrange.phase = "done"
                doc.data.arrange.endedAt = dmhub.serverTime
                doc:CompleteChange("Encounter of the Week: arrangement closed, combat is live", {undoable = false})
                printf("EotW: closed an arrangement left open after combat began")
            end)
            if not ok then
                printf("EotW: arrangement heal failed: %s", tostring(err))
            end
        end
        --surges the montage banked can only be granted with a live queue
        --(they are a clearOutsideOfCombat resource); this is a no-op once
        --the bank is empty.
        pcall(EncounterMontage.ApplyPendingCombatBoons)
        EnsureAIRunning()
        CheckEncounterOutcome(queue)
        --the script's reinforcements arrive at the start of their rounds --
        --but never while a won or lost fight is waiting for its screen, so
        --clearing the map just before a new round still wins.
        local reinforcements = rawget(_G, "EncounterReinforcements")
        if reinforcements ~= nil and m_outcomeMetTime == nil then
            ---@cast queue -nil
            local ok, err = pcall(function()
                local live = queue:try_get("liveEncounter")
                if type(live) ~= "table" then
                    live = nil
                end
                if live == nil or live:GetAwardedOutcome() == nil then
                    reinforcements.HostTick(queue, live)
                end
            end)
            if not ok then
                printf("EotW: reinforcements tick failed: %s", tostring(err))
            end
        end
        return
    end

    if shared.stage == "combat" then
        --combat just ended: stand the AI down. A won fight with beats after
        --it plays them now ("aftermath"); otherwise the script goes idle.
        EnsureAIStopped()
        do
            local ok, err = pcall(EncounterOfTheWeekGame.SweepCombatEffects)
            if not ok then
                printf("EotW: end-of-combat sweep failed: %s", tostring(err))
            end
        end
        local after = nil
        if m_outcomeKind == "victory" then
            pcall(function()
                after = EncounterOfTheWeekGame.AfterEncounterBeat(EncounterMontage.FindMapScript())
            end)
        end
        if after ~= nil then
            printf("EotW: the fight is won; playing the script's beats after it (from beat %d)", after)
            SetBeatIndex(after)
            ctx:ModifyShared(function(s) s.stage = "aftermath" end)
        else
            ctx:ModifyShared(function(s) s.stage = "complete" end)
        end
        return
    end

    if shared.stage == "aftermath" then
        --the beats after a won fight play like the ones before it, without
        --the arrival gate. They end at the end of the script or at a second
        --encounter (only one fight is played); the stage dissolves away and
        --each client's Conclusion follows (AfterEncounterPending).
        local beat = nil
        pcall(function()
            beat = EncounterMontage.FindMapScript().parse.beats[GetBeatIndex()]
        end)
        if beat == nil or beat.kind == "encounter" then
            local dismissed = true
            pcall(function() dismissed = EncounterMontage.DismissStage() end)
            if dismissed then
                printf("EotW: the beats after the fight are done")
                ctx:ModifyShared(function(s) s.stage = "complete" end)
            end
            return
        end
        RunScriptBeat(ctx)
        return
    end

    if shared.stage == "complete" then
        return
    end

    --pre-combat: wait until every expected player is in the game with their
    --heroes on the map, then play the map's script beat by beat (see
    --RunScriptBeat): montages first, then the encounter beat spawns the
    --monsters and rolls into combat exactly once.
    if not EncounterOfTheWeekGame.AllPlayersArrived() then
        return
    end

    --the script ended the part with "Go to: Conclusion" / "Defeat": no more
    --beats play, and every client goes on to the Conclusion or Defeat story.
    local ending = nil
    local okEnding, errEnding = pcall(function()
        ending = EncounterOfTheWeekGame.HostFinishScriptEnding(EncounterMontage.FindMapScript())
    end)
    if not okEnding then
        printf("EotW: ending the part failed: %s", tostring(errEnding))
    elseif ending == "done" then
        ctx:ModifyShared(function(s) s.stage = "complete" end)
        return
    elseif ending == "waiting" then
        return
    end

    --what every hero carries before the script hands anything out, so the
    --end of the game knows what treasure they won.
    pcall(EnsureArrivalItems)
    --and the effects they bring from town, which the end-of-combat sweep keeps.
    pcall(EncounterOfTheWeekGame.EnsureArrivalEffects)

    --Once per part, a few seconds after the last player arrived (so their own
    --placement repairs have settled): any hero still off the start tiles is
    --moved onto them. The host's arrival-time repair ran before members landed.
    --A branching fight elsewhere on the map, or a "start only in" zone, gives
    --a new start area; the key changes and the heroes are moved again.
    local strayKey = tostring(dmhub.gameid) .. "|" .. tostring(EncounterOfTheWeekGame.ActivePart())
    pcall(function()
        strayKey = strayKey .. "|" .. tostring(EncounterOfTheWeekGame.FightBeatIndex(EncounterMontage.FindMapScript()))
        local zones = rawget(_G, "EncounterZones")
        if zones ~= nil and zones.OnlyStartZones ~= nil then
            strayKey = strayKey .. "|" .. table.concat(zones.OnlyStartZones(), ",")
        end
    end)
    if Series.strayRepairKey ~= strayKey then
        Series.strayRepairAt = Series.strayRepairAt or dmhub.Time()
        if dmhub.Time() - Series.strayRepairAt >= 5 then
            Series.strayRepairKey = strayKey
            Series.strayRepairAt = nil
            local ok, err = pcall(MoveStrayHeroesIntoPlay)
            if not ok then
                printf("EotW: stray hero repair failed: %s", tostring(err))
            end
        end
    end

    --the heroes are arranging after the initiative was decided: the held
    --combat starts from here once they are ready.
    local arranging, arrangeResult = pcall(ArrangeHostTick)
    if not arranging then
        printf("EotW: arrangement tick failed: %s", tostring(arrangeResult))
    elseif arrangeResult then
        return
    end

    RunScriptBeat(ctx)
end

--- heroes joining a game under way --------------------------------------
--A public game takes newcomers while it plays: the host accepts or declines
--each request (EncounterPresence, "joining a game under way"). Heroes may
--join before combat and in combat round 1; from round 2 newcomers may only
--watch. A latecomer's client places their heroes in the Start zone on
--arrival like anyone's (SetupOnArrival). The host's tick below then makes
--room for each hero who arrives once the party was in: the Number of Heroes
--setting (read by the spawn, reinforcements and series scoring), a Hero
--Token, a montage recount, more monsters for the larger party, and in
--combat a place in the initiative.
--
--Document "eotwlatejoin" (the host is its only writer):
--  data.known   = { [charid] = true } every hero counted so far: the party
--                 once everyone was in, then each latecomer
--  data.late    = { [charid] = { at, owner, phase, combat } } the latecomers;
--                 combat = the guid of the combat they were put into
--  data.balance = { heroes, extraLevels, part, groups = { ["g<index>"] = { groupid,
--                 counts = { [monsterid] = quantity } } } } what the
--                 encounter's spawn placed (SpawnEncounterMonsters), raised as
--                 latecomers are met with more monsters
--Design: EncounterOfTheWeek.md, "Joining a game under way".

--(a do-block, so its helpers do not count against the main chunk's 200
--locals.)
do
local LATE_DOC_ID = "eotwlatejoin"

local function LateDoc()
    return mod:GetDocumentSnapshot(LATE_DOC_ID)
end

--The key of a group's entry in data.balance.groups. Not the bare index: the
--document stores keys "1", "2", ... as a list, and reloads it as one.
---@param groupIndex integer
---@return string
function EncounterOfTheWeekGame.BalanceGroupKey(groupIndex)
    return "g" .. tostring(groupIndex)
end

--Host, from SpawnEncounterMonsters: what the encounter's spawn placed.
---@param balance table
function EncounterOfTheWeekGame.RecordSpawnBalance(balance)
    local doc = LateDoc()
    doc:BeginChange()
    doc.data.balance = balance
    doc:CompleteChange("Encounter of the Week: the encounter's spawn", { undoable = false })
end

--What a newcomer may do now: "join" (bring heroes), "observe" (watch only)
--or "closed" (the encounter is decided).
---@return "join"|"observe"|"closed"
function EncounterOfTheWeekGame.LateJoinPhase()
    if m_outcomeSeen or Series.concluded then
        return "closed"
    end
    local queue = dmhub.initiativeQueue
    if queue ~= nil and not queue.hidden then
        --round is 1 in the first round (GetCombatRound counts from 0).
        if (tonumber(queue.round) or 1) <= 1 then
            return "join"
        end
        return "observe"
    end
    if EncounterOfTheWeekGame.CombatStarted() then
        return "observe"
    end
    return "join"
end

--New minions join a squad of their kind already in the group (the smallest),
--rather than the lone squad SpawnPrepMonsters starts when it cannot tell
--which of the group's monsters are of that kind.
---@param charids string[]
---@param existing CharacterToken[]
local function JoinExistingSquads(charids, existing)
    for _, charid in ipairs(charids) do
        local tok = dmhub.GetTokenById(charid)
        local props = tok ~= nil and tok.properties or nil
        if props ~= nil and props.minion then
            local sizes = {}
            for _, other in ipairs(existing) do
                local op = other.properties
                if op ~= nil and op.minion and op.monster_type == props.monster_type then
                    local squad = op:try_get("minionSquad")
                    if squad ~= nil then
                        sizes[squad] = (sizes[squad] or 0) + 1
                    end
                end
            end
            local best, bestSize = nil, nil
            for squad, n in pairs(sizes) do
                if bestSize == nil or n < bestSize then
                    best, bestSize = squad, n
                end
            end
            if best ~= nil and props:try_get("minionSquad") ~= best then
                ---@cast tok -nil
                tok:ModifyProperties{
                    description = "Encounter of the Week: reinforcing a squad",
                    undoable = false,
                    execute = function()
                        tok.properties.minionSquad = best
                    end,
                }
            end
        end
    end
end

--Host only. Bring the encounter's monsters up to what numHeroes calls for:
--each group gets the difference between its count for the larger party and
--what it placed, beside its own monsters and in its own initiative. Monsters
--already fallen are not replaced and nothing is removed. Before the spawn
--this does nothing (the spawn reads the Number of Heroes setting itself).
--Returns the number of monsters spawned.
---@param numHeroes number
---@return number
function EncounterOfTheWeekGame.RebalanceForLateHeroes(numHeroes)
    local doc = LateDoc()
    local balance = doc.data.balance
    --a series part's balance says nothing about the next part's encounter.
    if type(balance) ~= "table" or type(balance.groups) ~= "table"
            or balance.part ~= tostring(EncounterOfTheWeekGame.ActivePart()) then
        return 0
    end
    local target = EncounterOfTheWeekGame.DifficultyBalance(numHeroes)
    if target <= (tonumber(balance.heroes) or 0) then
        return 0
    end
    local entry = FindMapEncounter()
    if entry == nil then
        return 0
    end
    local queue = dmhub.initiativeQueue
    local queueLive = queue ~= nil and not queue.hidden
    local spawned = {}
    local placedNow = {}

    ElevateToHostPermissions()
    local ok, err = pcall(function()
        for groupIndex, group in ipairs(entry.encounter.groups) do
            local key = EncounterOfTheWeekGame.BalanceGroupKey(groupIndex)
            local placed = balance.groups[key]
            if group.wave == nil and Encounter.AdjustedGroupCount(group, target) > 0 then
                local groupid = placed ~= nil and placed.groupid or nil
                local existing = {}
                if groupid ~= nil then
                    for _, tok in ipairs(dmhub.allTokens) do
                        if tok ~= nil and tok.valid and tok.properties ~= nil and tok.properties:try_get("initiativeGrouping") == groupid then
                            existing[#existing + 1] = tok
                        end
                    end
                end
                local counts = {}
                for monsterid, quantity in pairs(placed ~= nil and placed.counts or {}) do
                    counts[monsterid] = quantity
                end
                local monsterids = {}
                for monsterid, _ in pairs(group.monsters or {}) do
                    monsterids[#monsterids + 1] = monsterid
                end
                table.sort(monsterids)
                local anchor = (group.spawnlocs or {})[1] or dmhub.cameraPosition
                local groupSpawned = {}
                for _, monsterid in ipairs(monsterids) do
                    local want = Encounter.AdjustedMonsterQuantity(group, monsterid, group.monsters[monsterid], target)
                    local have = tonumber(counts[monsterid]) or 0
                    if want > have then
                        local charids = Encounter.SpawnPrepMonsters(group, monsterid, want - have, target, existing, false,
                            { x = anchor.x, y = anchor.y })
                        JoinExistingSquads(charids, existing)
                        for _, charid in ipairs(charids) do
                            spawned[#spawned + 1] = charid
                            groupSpawned[#groupSpawned + 1] = charid
                            --the group's next monster type takes its
                            --initiative from these (a group the smaller
                            --party never met has no other monsters yet).
                            local tok = dmhub.GetTokenById(charid)
                            if tok ~= nil then
                                existing[#existing + 1] = tok
                            end
                        end
                        counts[monsterid] = want
                    end
                end
                --a group the smaller party never met has its own new initiative.
                if groupid == nil and #groupSpawned > 0 then
                    local first = dmhub.GetTokenById(groupSpawned[1])
                    groupid = first ~= nil and first.properties:try_get("initiativeGrouping") or nil
                end
                if queueLive and groupid ~= nil and #groupSpawned > 0 then
                    ---@cast queue -nil
                    if not queue:HasInitiative(groupid) then
                        queue:SetInitiative(groupid, 0, 0)
                    end
                end
                placedNow[key] = { groupid = groupid, counts = counts }
            elseif placed ~= nil then
                placedNow[key] = placed
            end
        end
    end)
    DropHostPermissions()
    if not ok then
        printf("EotW late join: rebalancing for %d heroes failed: %s", numHeroes, tostring(err))
    end

    if queueLive then
        ---@cast queue -nil
        pcall(function()
            local live = queue:try_get("liveEncounter")
            if type(live) == "table" and #spawned > 0 then
                live:RecordOnsetMonsterGroups(spawned)
            end
        end)
        pcall(function() dmhub:UploadInitiativeQueue() end)
    end
    game.UpdateCharacterTokens()

    doc = LateDoc()
    doc:BeginChange()
    doc.data.balance.heroes = target
    doc.data.balance.groups = placedNow
    --the newcomers' monsters are levelled with the rest (RelevelForLateHeroes).
    local monsters = {}
    for _, charid in ipairs(doc.data.balance.monsters or {}) do
        monsters[#monsters + 1] = charid
    end
    for _, charid in ipairs(spawned) do
        monsters[#monsters + 1] = charid
    end
    doc.data.balance.monsters = monsters
    doc:CompleteChange("Encounter of the Week: monsters for the larger party", { undoable = false })
    printf("EotW late join: %d monsters join the encounter for %d heroes", #spawned, target)
    return #spawned
end

--Host only, after heroes join late: level the opening fight's monsters again
--for the new average party Level (and Challenge Mode's full party, which a
--late hero can complete). Monsters already set from their spawn Level are
--re-set, so nothing levels twice. Returns the number of monsters changed.
---@param numHeroes number
---@return integer
function EncounterOfTheWeekGame.RelevelForLateHeroes(numHeroes)
    local balance = LateDoc().data.balance
    if type(balance) ~= "table" or balance.part ~= tostring(EncounterOfTheWeekGame.ActivePart()) then
        return 0
    end
    local monsters = {}
    for _, charid in ipairs(balance.monsters or {}) do
        monsters[#monsters + 1] = charid
    end
    if #monsters == 0 then
        return 0
    end
    local _, extraLevels = EncounterOfTheWeekGame.DifficultyBalance(numHeroes)
    ElevateToHostPermissions()
    local ok, changed = pcall(EncounterOfTheWeekGame.ApplyLevelBoost, monsters, EncounterOfTheWeekGame.LevelBoost(extraLevels), "late join")
    DropHostPermissions()
    if not ok then
        printf("EotW late join: re-levelling failed: %s", tostring(changed))
        return 0
    end
    game.UpdateCharacterTokens()
    return changed
end

--Host only: count heroes who arrived after the party was in, and make room.
---@param newcomers {charid: string, token: CharacterToken, name: string, ownerId: string}[]
local function AdmitLateHeroes(newcomers)
    local phase = EncounterOfTheWeekGame.LateJoinPhase()
    local doc = LateDoc()
    doc:BeginChange()
    doc.data.late = doc.data.late or {}
    local charids = {}
    for _, h in ipairs(newcomers) do
        doc.data.known[h.charid] = true
        doc.data.late[h.charid] = { at = dmhub.serverTime, owner = h.ownerId, phase = phase }
        charids[#charids + 1] = h.charid
    end
    doc:CompleteChange("Encounter of the Week: heroes joined", { undoable = false })

    local count = #newcomers
    --the setting only accepts 3..7.
    local numHeroes = math.max(3, math.min(7, (tonumber(dmhub.GetSettingValue("numheroes")) or 5) + count))
    dmhub.SetSettingValue("numheroes", numHeroes)

    --one Hero Token per hero, as the party's were seeded (SeedHeroTokens).
    local ok, err = pcall(function()
        local have = tonumber(CharacterResource.GetGlobalResource(CharacterResource.heroTokenId)) or 0
        CharacterResource.SetGlobalResource(CharacterResource.heroTokenId, have + count,
            UIText.T("encounter.late.hero_tokens_note", { count = count }))
    end)
    if not ok then
        printf("EotW late join: could not add Hero Tokens: %s", tostring(err))
    end

    local montage = rawget(_G, "EncounterMontage")
    if montage ~= nil and montage.OnHeroesJoined ~= nil then
        local okJoin, restored, twice = pcall(montage.OnHeroesJoined, charids)
        if not okJoin then
            printf("EotW late join: montage recount failed: %s", tostring(restored))
        elseif twice then
            local names = {}
            for _, h in ipairs(newcomers) do
                names[#names + 1] = h.name
            end
            local presence = rawget(_G, "EncounterPresence")
            if presence ~= nil and presence.AnnounceLateHeroes ~= nil then
                pcall(presence.AnnounceLateHeroes, names)
            end
        end
    end

    if phase == "join" then
        ok, err = pcall(EncounterOfTheWeekGame.RebalanceForLateHeroes, numHeroes)
        if not ok then
            printf("EotW late join: rebalance failed: %s", tostring(err))
        end
        --the newcomers change the party's average Level even when no
        --monsters are added.
        ok, err = pcall(EncounterOfTheWeekGame.RelevelForLateHeroes, numHeroes)
        if not ok then
            printf("EotW late join: re-level failed: %s", tostring(err))
        end
    end

    --a stage redraws its heroes (and votes) only when the script document
    --changes, which heroes arriving do not do; touch it once the newcomers'
    --ownership has landed.
    dmhub.Schedule(3, function()
        if mod.unloaded or montage == nil then
            return
        end
        local scriptDoc = montage.GetDoc()
        scriptDoc:BeginChange()
        scriptDoc.data.heroesJoinedAt = dmhub.serverTime
        scriptDoc:CompleteChange("Encounter of the Week: heroes joined", { undoable = false })
    end)
    printf("EotW late join: %d heroes joined (%s); the party now counts %d", count, phase, numHeroes)
end

--Host only, in combat: each latecomer takes a place in the initiative, once
--per combat (a hero who later leaves the fight is not put back).
local function AddLateHeroesToInitiative()
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return
    end
    local late = LateDoc().data.late
    if type(late) ~= "table" then
        return
    end
    local combat = queue.guid
    local added = {}
    for charid, rec in pairs(late) do
        if type(rec) == "table" and rec.combat ~= combat then
            local tok = dmhub.GetTokenById(charid)
            local id = tok ~= nil and tok.valid and InitiativeQueue.GetInitiativeId(tok) or nil
            if id ~= nil then
                if not queue:HasInitiative(id) then
                    local entry = queue:SetInitiative(id, 0, 0)
                    entry.player = true
                end
                added[#added + 1] = charid
            end
        end
    end
    if #added == 0 then
        return
    end
    pcall(function() dmhub:UploadInitiativeQueue() end)
    local doc = LateDoc()
    doc:BeginChange()
    for _, charid in ipairs(added) do
        doc.data.late[charid].combat = combat
    end
    doc:CompleteChange("Encounter of the Week: latecomers join the initiative", { undoable = false })
    printf("EotW late join: %d heroes join the initiative", #added)
end

--Host, every map-script tick of a real game.
function EncounterOfTheWeekGame.LateHeroesHostTick()
    if EncounterOfTheWeekGame.IsTestRunning() or not EncounterOfTheWeekGame.IsEotwGame() then
        return
    end
    local montage = rawget(_G, "EncounterMontage")
    if montage == nil then
        return
    end
    local heroes = montage.Heroes()
    local doc = LateDoc()
    local known = doc.data.known
    if type(known) ~= "table" then
        --the party as it was once everyone was in is the baseline; the
        --heroes who turn up after it are the latecomers.
        if not (EncounterOfTheWeekGame.AllPlayersArrived() or EncounterOfTheWeekGame.CombatStarted()) then
            return
        end
        doc:BeginChange()
        doc.data.known = {}
        for _, h in ipairs(heroes) do
            doc.data.known[h.charid] = true
        end
        --a member's hero tokens can reach the host after their arrival does
        --(different stores), so also count every hero the party recorded as
        --placed; otherwise those heroes would be taken for latecomers.
        local placedHeroes = mod:GetDocumentSnapshot(STATE_DOC_ID).data.placedHeroes
        if type(placedHeroes) == "table" then
            for _, mine in pairs(placedHeroes) do
                if type(mine) == "table" then
                    for _, charid in pairs(mine) do
                        if type(charid) == "string" then
                            doc.data.known[charid] = true
                        end
                    end
                end
            end
        end
        doc:CompleteChange("Encounter of the Week: the party is in", { undoable = false })
        return
    end

    local newcomers = {}
    for _, h in ipairs(heroes) do
        if not known[h.charid] then
            newcomers[#newcomers + 1] = h
        end
    end
    if #newcomers > 0 then
        AdmitLateHeroes(newcomers)
    end
    AddLateHeroesToInitiative()
end
end

--- lobby ready signal -------------------------------------------------

--Tell the lobby this game is fully set up: the server flips the roster
--record "launched" -> "ready". Waiting members only enter the game when
--they see "ready" (the host enters on "launched" and runs setup first),
--so no joiner ever loads a half-initialized game. Safe to call when no
--roster record exists (a resume): the server answers "not registered",
--which we just log.
--Host only, at setup: the members may set up now. Written once the encounter
--map is chosen and stamped and the opening stage beat has begun, which is
--everything a member's own setup reads from the host. With a fast launch the
--members entered alongside the host and wait for this (WaitForHostSetup).
local function RecordSetupReady()
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    if doc.data.setupReady ~= nil then
        return
    end
    doc:BeginChange()
    doc.data.setupReady = dmhub.serverTime
    doc:CompleteChange("Encounter of the Week: setup ready", {undoable = false})
end

--Members of a fast launch: wait (behind the held loading screen) until the
--host has stamped setupReady. The engine's loading screen hold times out
--after 20s unless renewed, so renew it while waiting. Gives up after
--HOST_SETUP_TIMEOUT_SECONDS and carries on, as a late joiner would.
--Installs this player's switched-on Hero modules (HeroModules.lua) into the
--game, from inside the arrival coroutine. Each client installs its own, so a
--member's modules arrive with the member. Renews the loading screen hold while
--it waits; HeroModules gives up after HERO_MODULES_TIMEOUT_SECONDS.
--Returns a function to call on every wait-loop pass: it renews the engine's
--loading-screen hold once ~5 s of REAL time have passed. The engine's 20 s
--backstop runs on real time, but coroutine.yield(0.1) waits game time, which
--barely moves through long frames, so loops that counted their yields renewed
--too late and the screen was force-cleared mid-setup (7 of 545 real entries,
--Oct-Nov 2026 bug-report logs). A table field, not a local: this file's main
--chunk is at Lua's 200-local limit.
function EncounterOfTheWeekGame.LoadingScreenHoldRenewer()
    local watch = dmhub.Stopwatch()
    return function()
        if watch.milliseconds >= 5000 then
            pcall(function() dmhub.HoldLoadingScreen() end)
            watch = dmhub.Stopwatch()
        end
    end
end

local HERO_MODULES_TIMEOUT_SECONDS = 20

--Starts bringing this player's Hero modules into the game and returns the
--handle InstallMyHeroModules waits on. Setup starts it early, so the installs
--run while the encounter module installs and the map travels, instead of
--after them. A table field: this file's main chunk is at the 200-local limit.
function EncounterOfTheWeekGame.StartHeroModuleInstall()
    local started = { done = false }
    local heroModules = rawget(_G, "HeroModules")
    if heroModules == nil or heroModules.InstallIntoGame == nil then
        started.done = true
        return started
    end
    --a member can't add a module with code to the host's game, so it asks
    --the host's client to (HeroModules.ServeOwnerRequests) -- A9C9NGB8.
    heroModules.InstallIntoGame(function()
        started.done = true
    end, HERO_MODULES_TIMEOUT_SECONDS, { askOwner = true })
    return started
end

--Waits (inside the setup coroutine) for the installs StartHeroModuleInstall
--began, starting them now if nothing did.
local function InstallMyHeroModules(started)
    started = started or EncounterOfTheWeekGame.StartHeroModuleInstall()
    local renewHold = EncounterOfTheWeekGame.LoadingScreenHoldRenewer()
    while not started.done and not mod.unloaded do
        renewHold()
        coroutine.yield(0.03)
    end
end

--The community encounter module's info, downloaded once per game:
--{ moduleid, gameid, info, message, done, waiters }.
EncounterOfTheWeekGame.encounterModuleInfo = nil

--Host, first thing in setup: start downloading a community encounter's
--module info, so it is not queued behind the Hero module queries (the
--engine runs only a few downloads at once). Does nothing for an official
--encounter or one already installed in this game.
function EncounterOfTheWeekGame.PrefetchEncounterModuleInfo(encounterKey)
    if type(encounterKey) ~= "string" or encounterKey == "" then
        return
    end
    local moduleid = ParseEncounterKey(encounterKey)
    if moduleid == nil or moduleid == OFFICIAL_MODULE then
        return
    end
    if mod:GetDocumentSnapshot(STATE_DOC_ID).data.encounterModule == moduleid then
        return
    end
    local entry = { moduleid = moduleid, gameid = dmhub.gameid, done = false, waiters = {} }
    EncounterOfTheWeekGame.encounterModuleInfo = entry
    local function Land(info, message)
        entry.info = info
        entry.message = message
        entry.done = true
        local waiters = entry.waiters
        entry.waiters = {}
        for _, waiter in ipairs(waiters) do
            waiter(info, message)
        end
    end
    module.DownloadModuleInfo{
        moduleid = moduleid,
        success = function(info)
            Land(info, nil)
        end,
        failure = function(message)
            Land(nil, message)
        end,
    }
end

--Calls callback(info) or callback(nil, message) with the module's info: the
--prefetched download when there is one for this game, else a new one.
function EncounterOfTheWeekGame.WithEncounterModuleInfo(moduleid, callback)
    local entry = EncounterOfTheWeekGame.encounterModuleInfo
    EncounterOfTheWeekGame.encounterModuleInfo = nil
    if entry ~= nil and entry.moduleid == moduleid and entry.gameid == dmhub.gameid then
        if entry.done then
            callback(entry.info, entry.message)
        else
            entry.waiters[#entry.waiters + 1] = callback
        end
        return
    end
    module.DownloadModuleInfo{
        moduleid = moduleid,
        success = function(info)
            callback(info, nil)
        end,
        failure = function(message)
            callback(nil, message)
        end,
    }
end

local HOST_SETUP_TIMEOUT_SECONDS = 120
local function WaitForHostSetup()
    local waited = 0
    local renewHold = EncounterOfTheWeekGame.LoadingScreenHoldRenewer()
    while waited < HOST_SETUP_TIMEOUT_SECONDS do
        if mod.unloaded then
            return
        end
        local ready = false
        pcall(function()
            ready = mod:GetDocumentSnapshot(STATE_DOC_ID).data.setupReady ~= nil
        end)
        if ready then
            return
        end
        renewHold()
        coroutine.yield(0.1)
        waited = waited + 0.1
    end
    printf("EotW: the host's setup was not ready after %d seconds; continuing", HOST_SETUP_TIMEOUT_SECONDS)
end

local function SignalGameReady()
    local gameid = dmhub.gameid
    EotwProf("host: SignalGameReady (opening lobby connection)")
    SendLobbyRequest("ready-game", { gameid = gameid }, function(ok, result)
        EotwProf("host: ready-game acked ok=%s", tostring(ok))
        if ok then
            printf("EotW: signaled ready-to-enter for game %s", gameid)
        else
            --"not registered" just means there is no roster record (a
            --resume long after launch); anything else is worth seeing.
            printf("EotW: ready-game signal not accepted: %s", tostring(result))
        end
    end)
end

--- arrival entry point ------------------------------------------------

--Called by the titlescreen EotW screen from the lobby:EnterGame arrival
--callback (fires after the game is fully loaded: map, floors, markup zones
--and tokens are all valid). args:
--  heroes:       the local player's claimed heroes, {kind, id, name} each.
--  clipboardIds: ids of the lobby heroes copied to the token clipboard, in
--                copy order (see PlaceMyHeroes).
--  numHeroes:    total filled hero slots in the game (from the lobby roster).
--  members:      userids of every player with claimed heroes at launch (from
--                the lobby roster; nil on a resume with no record).
--  encounterMap: the encounter KEY the host chose at create time (see
--                ParseEncounterKey; from the lobby roster record; nil/"" =
--                not chosen, so the host's stamp in the state doc or the
--                default map is used).
--Every member first makes sure they are on the chosen encounter map, then
--places their own heroes and records their arrival; the host
--additionally stamps the game state, sets the "Number of Heroes" setting,
--spawns the encounter monsters, and attaches the EotW map script that then
--runs the encounter (combat entry + Monster AI).
--- the loading-screen hold ---------------------------------------------

--The titlescreen holds the loading screen for every EotW entry
--(dmhub.HoldLoadingScreen, before lobby:EnterGame), so the engine runs the
--arrival callback -- and so SetupOnArrival -- behind it. Someone on this
--side has to let it go: the montage stage does, in its create event, when
--the week opens on a montage; otherwise SetupOnArrival does, right after
--hero placement. The engine's 20s timeout backstops both.
local function ReleaseLoadingScreen()
    pcall(function() dmhub.ReleaseLoadingScreen() end)
end

--How long a client's loading screen waits on the rest of the party before
--revealing the game anyway (a player who never arrives must not trap the
--others behind it).
local REVEAL_WAIT_MAX_SECONDS = 45

--Host: open the opening stage beat the moment the last player arrives,
--rather than on the map script's tick -- the script driver takes a few of
--its 0.5s ticks to elect this client and run its first host tick, and every
--player's loading screen is waiting on the opening (RevealReady). Does what
--that tick would (the arrival items, then the beat's HostTick, which moves
--it out of "arriving" and applies its unlocks); later ticks carry on as
--normal. Gives up quietly if the map script opens it first.
local function OpenOpeningBeatWhenPartyIn()
    local waited = 0
    while waited < REVEAL_WAIT_MAX_SECONDS and not mod.unloaded do
        if not EncounterOfTheWeekGame.OpeningStageArriving() then
            return
        end
        if EncounterOfTheWeekGame.AllPlayersArrived() then
            pcall(EnsureArrivalItems)
            pcall(EncounterOfTheWeekGame.EnsureArrivalEffects)
            local ok, err = pcall(function()
                local montage = rawget(_G, "EncounterMontage")
                local script = montage.FindMapScript()
                local index = GetBeatIndex()
                local beat = script.parse.beats[index]
                if beat == nil then
                    return
                end
                local narrative = EncounterOfTheWeekGame.NarrativeRuntime(index)
                if beat.kind == "montage" then
                    montage.HostTick(script, beat, index)
                elseif beat.kind == "narrative" and narrative ~= nil then
                    narrative.HostTick(script, beat, index)
                elseif beat.kind == "negotiation" and rawget(_G, "EncounterNegotiation") ~= nil then
                    EncounterNegotiation.HostTick(script, beat, index)
                end
            end)
            if not ok then
                printf("EotW: could not open the opening beat: %s", tostring(err))
            end
            return
        end
        coroutine.yield(0.1)
        waited = waited + 0.1
    end
end

--No opening stage: release the held loading screen once every expected
--player has arrived (or after REVEAL_WAIT_MAX_SECONDS), renewing the hold
--while waiting.
local function WaitForPartyThenRelease()
    local waited = 0
    local renewHold = EncounterOfTheWeekGame.LoadingScreenHoldRenewer()
    while waited < REVEAL_WAIT_MAX_SECONDS and not mod.unloaded do
        local arrived = false
        --no settle here: once everyone is in, show them the map; the encounter
        --itself still waits out the settle before it starts (the bug-report
        --logs had every no-stage entry sitting ~3 s on a finished load).
        pcall(function() arrived = EncounterOfTheWeekGame.AllPlayersArrived(true) end)
        if arrived then
            break
        end
        renewHold()
        coroutine.yield(0.1)
        waited = waited + 0.1
    end
    EotwProf("party in; releasing the loading screen")
    ReleaseLoadingScreen()
end

--True when a script stage is (or is about to be) on screen for this client:
--a live montage or narrative state whose beat belongs to this map's script.
--(Forward-declared above UpdateStartZoneConfinement, which also needs it.)
MontageStageExpected = function()
    local expected = false
    pcall(function()
        local montage = rawget(_G, "EncounterMontage")
        if montage ~= nil then
            local m = montage.GetState()
            if m ~= nil and m.phase ~= "done" and montage.CurrentBeat() ~= nil then
                expected = true
            end
        end
        local narrative = rawget(_G, "EncounterNarrative")
        if narrative ~= nil then
            local n = narrative.GetState()
            if n ~= nil and n.phase ~= "done" and narrative.CurrentBeat() ~= nil then
                expected = true
            end
        end
    end)
    return expected
end

--Host, during arrival setup and BEFORE its heroes are placed: if the map's
--script opens on a montage or a narrative and the script has not started,
--seed and present it (Begin -- the "arriving" phase, which the host tick
--opens once the party is in). Resuming mid-beat re-presents the stage. So
--the stage, not the map, is what every loading screen reveals.
local function BeginOpeningMontage()
    local montage = rawget(_G, "EncounterMontage")
    if montage == nil or montage.Begin == nil then
        return
    end
    local narrative = rawget(_G, "EncounterNarrative")
    local ok, err = pcall(function()
        local m = montage.GetState()
        if m ~= nil and m.phase ~= "done" and montage.CurrentBeat() ~= nil then
            if not montage.IsPresented() then
                montage.Present(m.beatIndex)
            end
            return
        end
        if narrative ~= nil then
            local n = narrative.GetState()
            if n ~= nil and n.phase ~= "done" and narrative.CurrentBeat() ~= nil then
                if not narrative.IsPresented() then
                    narrative.Present(n.beatIndex)
                end
                return
            end
        end
        if m ~= nil or (narrative ~= nil and narrative.GetState() ~= nil) then
            --a finished beat is still on the document: the host tick moves
            --the script on, it does not restart here.
            return
        end
        if GetBeatIndex() ~= 1 then
            return
        end
        local script = montage.FindMapScript(true)
        local beat = script.parse.beats[1]
        if beat == nil then
            return
        end
        --a first beat with an "Only if:" waits for the host tick, which
        --checks it once the story is ready (RunScriptBeat).
        if beat.playIf ~= nil then
            return
        end
        if beat.kind == "montage" then
            montage.Begin(script, beat, 1)
        elseif beat.kind == "narrative" and EncounterOfTheWeekGame.NarrativeRuntime(1) ~= nil then
            EncounterOfTheWeekGame.NarrativeRuntime(1).Begin(script, beat, 1)
        elseif beat.kind == "negotiation" and rawget(_G, "EncounterNegotiation") ~= nil then
            EncounterNegotiation.Begin(script, beat, 1)
        end
    end)
    if not ok then
        printf("EotW: could not begin the opening beat: %s", tostring(err))
    end
end

function EncounterOfTheWeekGame.SetupOnArrival(args)
    args = args or {}
    dmhub.Coroutine(function()
        if mod.unloaded then
            ReleaseLoadingScreen()
            return
        end

        EotwProf("SetupOnArrival begin (%s)", IsDMOrPlayerHost() and "host" or "member")

        --a community encounter's module info first: its install and the map
        --travel after it are what the loading screen waits on.
        if IsDMOrPlayerHost() then
            pcall(EncounterOfTheWeekGame.PrefetchEncounterModuleInfo, args.encounterMap)
        end

        --the Hero modules' info downloads (InstallMyHeroModules, below) start
        --now, so they overlap the map travel and the encounter install instead
        --of adding to them.
        pcall(function()
            local heroModules = rawget(_G, "HeroModules")
            if heroModules ~= nil and heroModules.PrefetchInventory ~= nil then
                heroModules.PrefetchInventory()
            end
        end)

        --what KeepMyArrivalRecorded restores belongs to this game only.
        m_myExpectedUsers = nil
        m_myPlacedHeroes = nil
        --a series' part rides the key; until the host stamps it, this is
        --where ActivePart reads it (a member placing heroes early).
        Series.arrivalKey = args.encounterMap
        m_analyticsWeek = tonumber(args.week)

        if IsDMOrPlayerHost() and args.fastLaunch then
            --ready-game goes out as soon as the stage is up; have the lobby
            --connection authenticated by then.
            PrewarmLobbyConnection()
        end

        --a member who entered alongside the host waits for the host's setup
        --stamp: the map choice and the opening stage are the host's. When it
        --already started on the party's map (an official encounter, named
        --at entry), only the stage is outstanding, so it places its heroes
        --first and waits after.
        local waitForHost = not IsDMOrPlayerHost() and args.fastLaunch
        if waitForHost and not OnRequestedEncounterMap(args.encounterMap) then
            WaitForHostSetup()
            EotwProf("member: host setup ready")
            waitForHost = false
        end

        --this player's Hero modules install from now on, alongside the
        --encounter module install and the map travel below; hero placement
        --waits for them (InstallMyHeroModules).
        local heroModuleInstall = EncounterOfTheWeekGame.StartHeroModuleInstall()

        --the host is the game's owner and keeps real hosting status
        --(IsDMOrPlayerHost -- true even in player-host mode, when dmhub.isDM
        --reads false), so it identifies exactly one client to run game-wide
        --setup.
        if IsDMOrPlayerHost() then
            --stamp the game and record who the encounter waits for, BEFORE
            --any hero placement, so every later joiner sees an EotW game.
            --A resume brings no roster; a game that never recorded one waits
            --for the host alone rather than for nobody, forever (MZXR5BYM).
            local members = args.members
            local recorded = mod:GetDocumentSnapshot(STATE_DOC_ID).data.expectedUsers
            if (type(members) ~= "table" or #members == 0) and type(recorded) ~= "table" then
                members = { dmhub.loginUserid }
            end
            --a later part played on in this game waits only for the players
            --who went on with it, not the whole launch roster.
            if type(recorded) == "table" and type(mod:GetDocumentSnapshot(STATE_DOC_ID).data.seriesContinue) == "table" then
                members = recorded
            end
            RecordExpectedUsers(members)

            --install the Hero modules members ask for (a module with code
            --only the owner can add), from before any member can arrive and
            --ask. A module's pregens come with it: re-sweep after each.
            pcall(function()
                local heroModules = rawget(_G, "HeroModules")
                if heroModules ~= nil and heroModules.ServeOwnerRequests ~= nil then
                    heroModules.ServeOwnerRequests(function()
                        SweepPlayersParty()
                    end)
                end
            end)

            --a party whose host chose Voice (Communication, in Form a Party)
            --has Discord voice on for everyone in it (Draw Steel V/DiscordVoice.lua);
            --its members are in the call already, from town. Once per game, so
            --it stays off across resumes if someone switches it off later.
            --(The flag's name dates from when every admin-hosted game had voice.)
            if args.voice == true then
                local stateDoc = mod:GetDocumentSnapshot(STATE_DOC_ID)
                if stateDoc.data.adminVoiceEnabled ~= true then
                    stateDoc:BeginChange()
                    stateDoc.data.adminVoiceEnabled = true
                    stateDoc:CompleteChange("Encounter of the Week: Discord voice", {undoable = false})
                    dmhub.SetSettingValue("discordvoice", true)
                end
            end

            --NOTE: nothing here switches on player-host mode. The game was
            --created directorless, so the engine already had it on before this
            --client finished loading.
        end

        --onto the chosen encounter map (a switch waits for the map to load),
        --before any hero placement or Start-zone reads.
        local encounterKey, encounterMapId = EnsureOnEncounterMap(args.encounterMap)
        EotwProf("on encounter map")
        --a directorless adventure (AdventureRunner.lua): the key installed its
        --module and named its first chapter's map; the run starts there, before
        --the region, the opening beat and the heroes, which all read the chapter.
        if IsDMOrPlayerHost() and type(args.adventure) == "table" then
            local runner = rawget(_G, "AdventureRunner")
            if runner == nil or not runner.BeginRun(args.adventure) then
                printf("EotW: the adventure %s could not begin; playing the map's own script", tostring(args.adventure.moduleid))
            else
                encounterMapId = game.currentMapId
            end
        end
        if IsDMOrPlayerHost() then
            --stamp it, so members arriving after the lobby record expires,
            --and every resume, land on the same map.
            RecordEncounterMap(encounterKey, encounterMapId)
            RecordPartyMode("practice", args.practice, "Encounter of the Week: Proving Pits practice")
            RecordPartyMode("challenge", args.challenge, "Encounter of the Week: Challenge Mode")
            RecordPartyMode("deadly", args.deadly, "Encounter of the Week: Deadly Mode")
            RecordPartyMode("casual", args.casual == true and args.challenge ~= true, "Encounter of the Week: Casual Mode")
            RecordPartyMode("combatOnly", args.combatOnly, "Encounter of the Week: combat only")
            EncounterOfTheWeekGame.RecordPartyNotch(args.notch)

            --a series part starts from the story the earlier parts left
            --(the City's, for the host's account): before the region, which
            --a fight with variants picks by it, and before the opening beat.
            Series.SeedSeriesStory(args.story)

            --the encounter's region bounds the map from now on (a series'
            --part plays in its own corner of the map). Before any hero lands.
            ApplyPlayRegion()
            --a resumed game's heroes may stand outside it (BBNAFSHD).
            MoveStrayHeroesIntoPlay()

            --a combat-only game (a project siege) starts on its fight: the
            --script's beat moves to the encounter before any stage can open.
            EncounterOfTheWeekGame.StartAtCombat()
            --an opening montage goes up before the heroes land, so it is
            --the stage that the held loading screen reveals.
            BeginOpeningMontage()
            EotwProf("host: opening montage begun")

            --the members can set up from here on. Signal ready now rather
            --than after this client's own hero placement and the game-wide
            --writes below, none of which a member waits on.
            RecordSetupReady()
            --an adventure's party has no record on the town's lobby server.
            if type(args.adventure) ~= "table" then
                SignalGameReady()
            end

            --the map script's host tick opens the opening beat once the
            --whole party has arrived; have it running from now, not from the
            --end of this client's own setup.
            AttachMapScript()
        end

        --a hero built with a class or ancestry from one of this player's Hero
        --modules needs the module in this game before it lands.
        InstallMyHeroModules(heroModuleInstall)
        EotwProf("hero modules installed")

        local myPasted, anchor = PlaceMyHeroes(args.heroes, args.clipboardIds)
        --a hero whose Hero module could not be added would otherwise just
        --show 0 Stamina: tell the player why, once the game is revealed.
        pcall(function()
            local heroModules = rawget(_G, "HeroModules")
            if heroModules ~= nil and heroModules.WarnIfHeroesMissingContent ~= nil then
                local charids = {}
                for _,charid in pairs(GetPlacedHeroes(dmhub.loginUserid)) do
                    charids[#charids+1] = charid
                end
                heroModules.WarnIfHeroesMissingContent(charids)
            end
        end)
        --the party record says who won its first part; a later part played
        --on in this game was stamped when it began (Series.OnNewPart).
        if type(mod:GetDocumentSnapshot(STATE_DOC_ID).data.seriesContinue) ~= "table" then
            RecordCompletedHeroes(args.heroes)
        end
        EotwProf("heroes placed")

        if IsDMOrPlayerHost() then
            local numHeroes = tonumber(args.numHeroes) or 0
            if numHeroes <= 0 then
                --no slot count supplied (resuming an in-progress game with
                --no lobby record): keep the game's existing setting rather
                --than clobbering it with a fresh clamp.
                numHeroes = tonumber(dmhub.GetSettingValue("numheroes")) or 5
            else
                --the numheroes setting only accepts 3..7 (the lobby sends 4..6).
                if numHeroes < 3 then numHeroes = 3 end
                if numHeroes > 7 then numHeroes = 7 end
                dmhub.SetSettingValue("numheroes", numHeroes)
            end

            --the players' party lists the heroes the players brought, and
            --nothing else: park any unclaimed pregen the week's module
            --authored into it with the rest of the pregens. After hero
            --placement, so a hero of this client's is never mistaken for
            --one, and late enough that the module has finished installing.
            SweepPlayersParty()

            --the party starts the session with one Hero Token per hero.
            SeedHeroTokens(numHeroes)

            --the monsters are spawned by the host tick when the script's
            --encounter beat begins (after any montage), not here.

            --there is no Director in an EotW game: every player may control
            --initiative (select turns, advance rounds) for their side.
            dmhub.SetSettingValue("permission:playersinitiative", true)

            --EotW games always strictly enforce the game rules, and
            --players always see the monsters' stamina.
            EnforceStrictRules()
        end

        --arrival is recorded once this client's heroes are on the map (and,
        --on the host, the game-wide settings above are written): once every
        --expected player's arrival is visible, the party is complete, so the
        --host tick opens the opening beat and the map script's combat entry
        --never fires on a half-placed party.
        RecordArrival()
        EotwProf("arrival recorded")

        --analytics: this player's run opens now their heroes are down; the
        --host's first one also starts the party's clock (waiting for the
        --rest of the party is the "gathering" phase).
        pcall(EnsureAnalyticsRun)
        if IsDMOrPlayerHost() then
            pcall(function()
                if mod:GetDocumentSnapshot(STATE_DOC_ID).data.analyticsPhase == nil then
                    EncounterOfTheWeekGame.AnalyticsPhase("gathering")
                end
            end)
        end
        dmhub.Coroutine(KeepMyArrivalRecorded)

        if waitForHost then
            WaitForHostSetup()
            EotwProf("member: host setup ready")
        end

        if IsDMOrPlayerHost() and MontageStageExpected() then
            dmhub.Coroutine(OpenOpeningBeatWhenPartyIn)
        end

        --another client pasting in the same instant may have landed on the
        --same tiles: spread any pile. After the arrival -- the repair waits a
        --beat for the other clients' pastes, and the opening stage covers
        --the map while it moves anyone.
        UnstackPlacedHeroes(myPasted, anchor)
        EotwProf("unstack done")

        --a beastheart brings their companion.
        EncounterOfTheWeekGame.DeployMyCompanions(myPasted)

        --heroes pasted after the terrain wait gave up stand at the wrong height.
        local myTokens = {}
        for _, charid in ipairs(myPasted) do
            myTokens[#myTokens + 1] = dmhub.GetCharacterById(charid)
        end
        EncounterOfTheWeekGame.GroundTokens(myTokens, "arrival")

        --the loading screen stays up until the whole party is in. With an
        --opening stage, the stage releases it once the beat has opened
        --(EncounterOfTheWeekGame.RevealReady); without one, release once
        --every expected player has arrived.
        if MontageStageExpected() then
            printf("EotW: leaving the loading screen to the montage stage")
        else
            WaitForPartyThenRelease()
        end
        EotwProf("SetupOnArrival done")
    end)
end

--- going straight on to a series' next part ----------------------------
--User direction 2026-10-26: when a series' next part plays on the same map,
--a party that wins a part goes straight on to the next one in THIS game,
--with no trip to the town, no new party and no survey in between. The HOST
--chooses for the party, on the story screen (or the victory screen's
--button): "Continue to Part N" takes everyone still in the game straight on
--(Series.StartNextPart), whatever screen they are on; "Return to
--Blackbottom" ends the game, and the others are told the host went home and
--press their own Return. Any other player may still go home alone with
--their own Return button; their heroes leave with them.
--A next part with its own part map still goes through the town.

Series.NEXT_PART_DOC_PREFIX = "eotwnext-"

--A player's choice for the part `key`: "continue", "home" or nil. Each
--player writes only their own document, so choices never collide.
function Series.ChoiceOf(userid, key)
    local choice = nil
    pcall(function()
        local data = mod:GetDocumentSnapshot(Series.NEXT_PART_DOC_PREFIX .. userid).data
        if data.key == key then
            choice = data.choice
        end
    end)
    return choice
end

function Series.MyChoice(key)
    return Series.ChoiceOf(dmhub.loginUserid, key)
end

function Series.WriteNextPartChoice(key, choice)
    local doc = mod:GetDocumentSnapshot(Series.NEXT_PART_DOC_PREFIX .. dmhub.loginUserid)
    if doc.data.key == key and doc.data.choice == choice then
        return
    end
    doc:BeginChange()
    doc.data.key = key
    doc.data.choice = choice
    doc.data.at = dmhub.serverTime
    doc:CompleteChange("Encounter of the Week: next part choice", {undoable = false})
    printf("EotW: chose %s for %s", tostring(choice), tostring(key))
end

function Series.ChooseContinue(key)
    Series.WriteNextPartChoice(key, "continue")
end

--Does `nextPart` (Series.NextPart) play on in this game? Its map must be
--the one the party is on, and the party must have a hero still standing.
function Series.ContinuesHere(nextPart)
    if nextPart == nil then
        return false
    end
    local _, mapName = ParseEncounterKey(nextPart.key)
    local map = Series.FindPartMap(mapName, nextPart.number)
    if map == nil or map.id ~= game.currentMapId then
        return false
    end
    local placed = {}
    pcall(function() placed = mod:GetDocumentSnapshot(STATE_DOC_ID).data.placedHeroes or {} end)
    for _, mine in pairs(placed) do
        for _, charid in pairs(type(mine) == "table" and mine or {}) do
            local tok = dmhub.GetCharacterById(charid)
            local alive = false
            pcall(function() alive = tok ~= nil and tok.valid and tok.properties ~= nil and not tok.properties:IsDead() end)
            if alive then
                return true
            end
        end
    end
    return false
end

--The host's userid, as the presence tick last recorded it.
function Series.HostUserid()
    local presence = rawget(_G, "EncounterPresence")
    local host = presence ~= nil and presence.GetData().host or nil
    if type(host) == "string" then
        return host
    end
    return nil
end

--The host's display name, for "X chooses whether the party goes on".
function Series.HostName()
    local name = nil
    pcall(function()
        local host = Series.HostUserid()
        if host ~= nil then
            name = dmhub.GetDisplayName(host)
        end
    end)
    if name == nil or name == "" then
        return UIText.T("encounter.series_next.host_fallback")
    end
    return name
end

--Who goes on with the host to the part `key`: every expected player still in
--the game, except one who chose to go home (or abandoned).
function Series.PartyGoingOn(key)
    local going = {}
    local expected = {}
    local placedHeroes = {}
    pcall(function()
        local data = mod:GetDocumentSnapshot(STATE_DOC_ID).data
        expected = data.expectedUsers or {}
        placedHeroes = data.placedHeroes or {}
    end)
    --expectedUsers is the launch roster only; a late joiner is known by the
    --heroes they placed. Leaving them out deleted their heroes (EYGAUEM8).
    local candidates = {}
    local seen = {}
    for _, userid in ipairs(expected) do
        if not seen[userid] then
            seen[userid] = true
            candidates[#candidates + 1] = userid
        end
    end
    local latecomers = {}
    for userid, _ in pairs(placedHeroes) do
        if type(userid) == "string" and not seen[userid] then
            seen[userid] = true
            latecomers[#latecomers + 1] = userid
        end
    end
    table.sort(latecomers)
    for _, userid in ipairs(latecomers) do
        candidates[#candidates + 1] = userid
    end
    local presence = rawget(_G, "EncounterPresence")
    for _, userid in ipairs(candidates) do
        local here = userid == dmhub.loginUserid
        if not here and presence ~= nil then
            pcall(function() here = presence.IsOnline(userid) and not presence.HasAbandoned(userid) end)
        end
        if here and Series.ChoiceOf(userid, key) ~= "home" then
            going[#going + 1] = userid
        end
    end
    return going
end

--The line above the story screen's buttons, or nil to keep the note: on the
--host, once they chose to go on, that the part is starting; on everyone
--else, that the host went home instead.
function Series.WaitingText(nextPart)
    if IsDMOrPlayerHost() then
        if Series.MyChoice(nextPart.key) == "continue" then
            return UIText.T("encounter.series_next.starting", { part = Series.PartLabel(nextPart) })
        end
        return nil
    end
    local host = Series.HostUserid()
    if host ~= nil and Series.ChoiceOf(host, nextPart.key) == "home" then
        return UIText.T("encounter.series_next.host_went_home", { host = Series.HostName() })
    end
    return nil
end

--What only a departure does: the Proving Pits debrief, the beta survey, the
--end of this player's analytics run, the game handed to the titlescreen to
--clear, and leaving the lobby roster. Once.
function Series.ConcludeForTown()
    if Series.concluded then
        return
    end
    Series.concluded = true
    RecordPendingDebrief(m_outcomeKind)
    EncounterOfTheWeekGame.RecordPendingSurvey(m_outcomeKind)
    pcall(EncounterOfTheWeekGame.AnalyticsEndRun, m_outcomeKind, "conclusion")

    --hand the finished game to the titlescreen: it destroys the game /
    --clears the account slot on its next refresh, so a decided
    --encounter is never offered for resume.
    pcall(function() dmhub.SetSettingValue("eotw:concludedgame", dmhub.gameid) end)

    --and drop out of the lobby roster now: the HOST's leave removes the
    --game's record (and its chat) for the whole lobby, and members'
    --leaves stop their returning screens' heartbeats from keeping a
    --stale record alive. Best-effort -- the titlescreen cleanup sends
    --leave-game again if this one loses the race with LeaveGame.
    Series.leaveSentAt = dmhub.Time()
    SendLobbyRequest("leave-game", { gameid = dmhub.gameid }, function(ok, result)
        Series.leaveAnswered = true
        if not ok then
            printf("EotW: conclusion leave-game not accepted: %s", tostring(result))
        end
    end)
end

--Go home to the town. Never before EXIT_DELAY after the conclusion, so the
--host's end-of-combat writes still flush. A player turning down the next
--part says so first, so the party does not wait for them.
function Series.LeaveForTown()
    if Series.leaving then
        return
    end
    Series.leaving = true
    if Series.offered ~= nil then
        Series.WriteNextPartChoice(Series.offered.key, "home")
        Series.ConcludeForTown()
    end
    --and, when leave-game went out only now, until the lobby has had it (at
    --most LEAVE_ANSWER_SECONDS): LeaveGame drops the connection carrying it,
    --and a host's lost leave leaves the party's record up in the town.
    local LEAVE_ANSWER_SECONDS = 4
    local leaveAt = (Series.concludedAt or dmhub.Time()) + EXIT_DELAY
    local function TryLeave()
        if mod.unloaded then
            return
        end
        local now = dmhub.Time()
        local waitingForLobby = Series.leaveSentAt ~= nil and not Series.leaveAnswered
            and now < Series.leaveSentAt + LEAVE_ANSWER_SECONDS
        if now < leaveAt or waitingForLobby then
            dmhub.Schedule(0.2, TryLeave)
            return
        end
        dmhub.LeaveGame()
    end
    dmhub.Schedule(0.2, TryLeave)
end

--The story so far, in the shape SeedStory takes, with the part just won
--added: what the next part starts from.
function Series.CarriedStory()
    local carried = { parts = {}, tracks = {} }
    local montage = rawget(_G, "EncounterMontage")
    if montage == nil then
        return carried
    end
    local story = montage.Story()
    for n, p in pairs(story.parts or {}) do
        carried.parts[n] = p
    end
    if story.this ~= nil then
        carried.parts[EncounterOfTheWeekGame.ActivePart()] = story.this
    end
    local raw = montage.GetDoc().data.story
    for _, rec in pairs(type(raw) == "table" and raw.tracks or {}) do
        if type(rec) == "table" and rec.key ~= nil then
            carried.tracks[rec.key] = tonumber(rec.value) or 0
        end
    end
    return carried
end

--Host, inside a coroutine: clear the part just won and set up `nextPart`
--on this map for the players in `continuing`. Errors are raised.
function Series.StartNextPartNow(nextPart, continuing)
    local montage = EncounterMontage
    for _ = 1, 50 do
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            break
        end
        coroutine.yield(0.2)
    end
    local q = dmhub.initiativeQueue
    if q ~= nil and not q.hidden then
        error("combat is still running")
    end

    local state = mod:GetDocumentSnapshot(STATE_DOC_ID)
    local fromKey = state.data.encounterMap
    local fromRunId = Series.RunId()
    local carried = Series.CarriedStory()

    --the earlier fights stay in the battle log; the Hall of Heroes counts
    --only this part's rounds.
    local priorBattles = {}
    pcall(function()
        for id, _ in pairs(state.data.priorBattles or {}) do
            priorBattles[id] = true
        end
        local battleLog = rawget(_G, "BattleLog")
        if battleLog ~= nil then
            for _, battle in ipairs(battleLog.GetBattles()) do
                if battle.id ~= nil then
                    priorBattles[battle.id] = true
                end
            end
        end
    end)

    --who goes on: their heroes stay where they are for now. The fallen
    --stay listed (a resume must not paste them in again) but are noted as
    --buried, which the part just won did. Heroes of a player who went home
    --leave with them.
    local going = {}
    for _, userid in ipairs(continuing) do
        going[userid] = true
    end
    local buried = {}
    for charid, _ in pairs(state.data.buriedHeroes or {}) do
        buried[charid] = true
    end
    local placed, remove, removed = {}, {}, {}
    local living = 0
    for userid, mine in pairs(state.data.placedHeroes or {}) do
        for _, charid in pairs(type(mine) == "table" and mine or {}) do
            local tok = dmhub.GetCharacterById(charid)
            local dead = true
            if tok ~= nil then
                pcall(function() dead = tok.properties == nil or tok.properties:IsDead() end)
            end
            if going[userid] then
                if dead then
                    buried[charid] = true
                else
                    living = living + 1
                end
            elseif tok ~= nil and not dead then
                remove[#remove + 1] = charid
                removed[charid] = true
            end
        end
        if going[userid] then
            placed[userid] = mine
        end
    end
    for _, tok in ipairs(dmhub.allTokens) do
        local companion = false
        pcall(function() companion = tok.valid and removed[tok.summonerid] and tok.properties ~= nil and tok.properties:IsCompanion() end)
        if companion then
            remove[#remove + 1] = tok.charid
        end
    end

    --everything the finished part put on the map, its script state, the
    --combat flags, the malice and the map script. The heroes keep their
    --wounds: no respite between parts. No yield from here until the new
    --part is stamped, so the map script cannot restart on the old part.
    if not montage.ResetTest({ keepHeroes = true }) then
        error("the finished part could not be cleared")
    end
    if #remove > 0 then
        ElevateToHostPermissions()
        local ok, err = pcall(game.DeleteCharacters, remove)
        DropHostPermissions()
        if ok then
            printf("EotW: %d heroes went home with their players", #remove)
        else
            printf("EotW: could not remove the heroes of players who went home: %s", tostring(err))
        end
    end

    local now = dmhub.serverTime
    local arrived = {}
    for _, userid in ipairs(continuing) do
        arrived[userid] = now
    end
    local _, _, toPart = ParseEncounterKey(nextPart.key)
    state:BeginChange()
    local data = state.data
    data.encounterMap = nextPart.key
    data.encounterMapId = game.currentMapId
    data.runId = string.format("%s-part%d", dmhub.gameid, toPart)
    data.seriesContinue = { from = fromKey, fromRunId = fromRunId, to = nextPart.key, at = now }
    data.partStartSeconds = EncounterOfTheWeekGame.PlaySeconds()
    data.priorBattles = priorBattles
    data.expectedUsers = continuing
    data.placedHeroes = placed
    data.buriedHeroes = buried
    data.arrived = arrived
    data.arrange = nil
    data.combatStarted = nil
    data.proceedRequested = nil
    data.arrivalItems = nil
    data.arrivalEffects = nil
    data.autoEquip = nil
    data.alreadyCompleted = nil
    data.completedNormal = nil
    data.completedChallenge = nil
    data.abilityBusy = nil
    data.heroTokensSeeded = nil
    data.analyticsPhase = nil
    data.analyticsPhaseKey = nil
    data.analyticsPhaseAt = nil
    state:CompleteChange("Encounter of the Week: on to the next part", {undoable = false})
    m_myExpectedUsers = continuing
    m_myPlacedHeroes = placed[dmhub.loginUserid]
    printf("EotW: the party goes on from %s to %s (%d players)", tostring(fromKey), nextPart.key, #continuing)

    --the part's own setup, as at arrival: its story, its region, the
    --heroes onto its start tiles, the party's size and Hero Tokens, and its
    --opening beat.
    Series.SeedSeriesStory(carried)
    ApplyPlayRegion()
    MoveStrayHeroesIntoPlay()
    ElevateToHostPermissions()
    pcall(function()
        for _, tok in ipairs(dmhub.allTokens) do
            local companion = false
            pcall(function() companion = tok.valid and tok.properties ~= nil and tok.properties:IsCompanion() end)
            local hero = companion and dmhub.GetCharacterById(tok.summonerid) or nil
            if hero ~= nil and hero.valid then
                local dest = EncounterOfTheWeekGame.FreeStartTileNear(hero.loc)
                if dest ~= nil then
                    tok:ChangeLocation(dest.withGroundAltitude)
                end
            end
        end
    end)
    DropHostPermissions()

    local numHeroes = math.max(3, math.min(7, living))
    dmhub.SetSettingValue("numheroes", numHeroes)
    SeedHeroTokens(numHeroes)

    BeginOpeningMontage()

    --the reset detached the map script; let that land before it attaches
    --fresh, so the script starts again from the new part's first beat.
    coroutine.yield(1.5)
    AttachMapScript()
    if MontageStageExpected() then
        OpenOpeningBeatWhenPartyIn()
    end
end

function Series.StartNextPart(nextPart, continuing)
    if Series.starting ~= nil then
        return
    end
    Series.starting = nextPart.key
    dmhub.Coroutine(function()
        local ok, err = pcall(Series.StartNextPartNow, nextPart, continuing)
        if not ok then
            printf("EotW: could not start %s in this game: %s", nextPart.key, tostring(err))
            --try again on a later tick.
            Series.starting = nil
        end
    end)
end

--This player's heroes who have already won the part now being played,
--from the City (the town sends them with a new party; here there is none):
--the Victory award skips them, as at an arrival.
--Asked again until the City answers (Series.stamp tracks the part in hand):
--a lost answer used to pay the part's Victories a second time.
Series.STAMP_RETRY_SECONDS = 5
Series.STAMP_NO_ANSWER_SECONDS = 40
Series.STAMP_MAX_ATTEMPTS = 12
--How long the host's award waits for the answers (AutoAwardVictories).
Series.COMPLETION_CHECK_HOLD = 15

function Series.StampCompletedForPart(key, attempt)
    if next(GetPlacedHeroes(dmhub.loginUserid)) == nil then
        return
    end
    attempt = attempt or 1
    local runId = Series.RunId()
    local stamp = Series.stamp
    if attempt == 1 or stamp == nil or stamp.runId ~= runId then
        stamp = { runId = runId, done = false, attempt = attempt }
        Series.stamp = stamp
    end
    stamp.attempt = attempt

    --ask again unless this attempt was answered, the party moved on, or the
    --attempts ran out.
    local function Retry(after, why)
        dmhub.Schedule(after, function()
            if mod.unloaded or stamp.done or Series.stamp ~= stamp or stamp.attempt ~= attempt or Series.RunId() ~= runId then
                return
            end
            if attempt >= Series.STAMP_MAX_ATTEMPTS then
                printf("EotW: gave up asking which heroes already won %s (%s)", tostring(key), why)
                return
            end
            printf("EotW: asking again which heroes already won %s (%s; attempt %d)", tostring(key), why, attempt + 1)
            Series.StampCompletedForPart(key, attempt + 1)
        end)
    end
    --SendLobbyRequest never calls back when the connection cannot be made.
    Retry(Series.STAMP_NO_ANSWER_SECONDS, "no answer")

    local challenge = EncounterOfTheWeekGame.IsChallenge()
    local deadly = EncounterOfTheWeekGame.IsDeadly()
    SendLobbyRequest("list-heroes", {}, function(ok, result)
        if stamp.done or Series.stamp ~= stamp or Series.RunId() ~= runId then
            return
        end
        if not ok or type(result) ~= "table" then
            printf("EotW: could not read which heroes already won %s: %s", tostring(key), tostring(result))
            if stamp.attempt == attempt then
                Retry(Series.STAMP_RETRY_SECONDS, "the request failed")
            end
            return
        end
        stamp.done = true
        local heroes = {}
        for _, h in pairs(result.heroes or {}) do
            if type(h) == "table" and type(h.heroid) == "string" then
                local won = {}
                for _, k in pairs(h.completed or {}) do
                    won[tostring(k)] = true
                end
                local entry = { id = h.heroid }
                if deadly then
                    entry.completed = won[key .. "!deadly"] == true
                    entry.completedNormal = won[key] == true
                    entry.completedChallenge = won[key .. "!challenge"] == true
                elseif challenge then
                    entry.completed = won[key .. "!challenge"] == true
                    entry.completedNormal = won[key] == true
                else
                    entry.completed = won[key] == true
                end
                heroes[#heroes + 1] = entry
            end
        end
        RecordCompletedHeroes(heroes, key, runId)
    end)
end

--Host: in a continued part, is a player with heroes here still waiting on
--the City's "already won" answer? (Each client stamps data.completionChecked.)
function Series.AwaitingCompletionChecks()
    local waiting = nil
    pcall(function()
        local data = mod:GetDocumentSnapshot(STATE_DOC_ID).data
        if type(data.seriesContinue) ~= "table" then
            return
        end
        local runId = Series.RunId()
        local checked = type(data.completionChecked) == "table" and data.completionChecked or {}
        for userid, mine in pairs(data.placedHeroes or {}) do
            if type(mine) == "table" and next(mine) ~= nil and checked[userid] ~= runId then
                waiting = userid
            end
        end
    end)
    if waiting ~= nil and Series.awaitLoggedFor ~= Series.RunId() then
        Series.awaitLoggedFor = Series.RunId()
        printf("EotW: holding the Victory award for %s's already-won check", tostring(waiting))
    end
    return waiting ~= nil
end

--Every client, when the host has moved the game on to the next part: start
--this client's end-of-encounter bookkeeping afresh and put the story screen
--away.
function Series.OnNewPart(data)
    printf("EotW: the party goes on to %s in this game", tostring(data.encounterMap))
    local from = type(data.seriesContinue) == "table" and data.seriesContinue or {}

    --the finished part's analytics run closes; the driver opens the next
    --one (EnsureAnalyticsRun) under the new run id.
    pcall(EncounterOfTheWeekGame.AnalyticsEndRun, "victory", "continue")
    pcall(function() EotwAnalytics.SetRunId(Series.RunId()) end)

    m_outcomeSeen = false
    m_outcomeKind = nil
    m_outcomesRecorded = false
    m_exitScheduled = false
    m_localProceeded = false
    m_victorySeenAt = nil
    m_award.holdTicks = 0
    m_award.metTime = nil
    m_outcomeMetTime = nil
    m_absentOffered = false
    m_hallRecorded = false
    m_arrangeBegin = nil
    m_reportedBeat = nil
    m_montageReported = {}
    Series.offered = nil
    Series.leaving = false
    Series.concluded = false
    Series.concludedAt = nil
    Series.starting = nil

    --a player still on the victory screen goes on with the party too.
    pcall(function() DSVictoryScreen.DismissHeld() end)
    local screen = Series.storyScreen
    Series.storyScreen = nil
    if screen ~= nil and screen.valid then
        pcall(function()
            if gui.GetModal() == screen then
                gui.CloseModal()
            else
                screen:DestroySelf()
            end
        end)
    end

    if EncounterOfTheWeekGame.IsPracticeGame() then
        --the town's debrief would have counted the won part for this
        --account; with no trip home, say so here.
        if type(from.from) == "string" then
            local keys = { from.from }
            --a won challenge counts under its own key too (opens Deadly Mode).
            if data.challenge == true then
                keys[#keys+1] = from.from .. "!challenge"
            end
            for _, key in ipairs(keys) do
                SendLobbyRequest("record-practice-win", { encounter = key, gameid = from.fromRunId or dmhub.gameid }, function(ok, result)
                    if not ok then
                        printf("EotW: could not record the Proving Pits win of %s: %s", tostring(key), tostring(result))
                    end
                end)
            end
        end
    elseif type(data.encounterMap) == "string" then
        Series.StampCompletedForPart(data.encounterMap)
    end

    dmhub.Schedule(1.5, function()
        if mod.unloaded then
            return
        end
        EncounterOfTheWeekGame.FrameHeroes(StartZoneAnchor())
    end)
end

--Every client, from the 1s driver: notice the move to a new part; on the
--host, start it once the party has chosen; on a member, follow a host who
--went home.
function Series.ContinueTick()
    if not EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestPlayer() then
        return
    end
    local data = mod:GetDocumentSnapshot(STATE_DOC_ID).data
    local runId = Series.RunId()
    if Series.seenRunId == nil then
        Series.seenRunId = runId
    elseif Series.seenRunId ~= runId then
        Series.seenRunId = runId
        Series.OnNewPart(data)
        return
    end

    --a client that reloaded during a continued part before its "already
    --won" answer landed asks again (OnNewPart only runs at the move).
    if type(data.seriesContinue) == "table" and type(data.encounterMap) == "string"
        and not EncounterOfTheWeekGame.IsPracticeGame() and not m_outcomeSeen
        and (Series.stamp == nil or Series.stamp.runId ~= runId)
        and (type(data.completionChecked) ~= "table" or data.completionChecked[dmhub.loginUserid] ~= runId) then
        Series.StampCompletedForPart(data.encounterMap)
    end

    local offered = Series.offered
    if offered == nil or Series.leaving then
        return
    end
    --the host decides for everyone; the rest follow when it starts.
    if not IsDMOrPlayerHost() or Series.starting ~= nil then
        return
    end
    if Series.MyChoice(offered.key) == "continue" then
        Series.StartNextPart(offered, Series.PartyGoingOn(offered.key))
    end
end

--- the authoring test --------------------------------------------------
--The Director of an authoring game plays the encounter on the current map the
--way its players will (EncounterTest.lua holds the menu rows, the hero
--picker and the test bar; this is the machinery):
--
--  1. StartTest parks the request in a global and switches this client into
--     player-host mode (dmhub.playerHostModeForced). That refreshes the game.
--  2. After the refresh, the 1s driver's ConsumePendingTest runs the test's
--     arrival: a clean slate (EncounterMontage.ResetTest), copies of the
--     chosen heroes pasted into the Start zone as this user's own heroes, the
--     settings a real EotW host writes (saved first), the party marked as
--     arrived, the chosen beat started, and the map script attached.
--  3. The test record turns "running": IsEotwGame() is now true on this
--     client, so the EotW interface, the start-zone confinement, the strict
--     rules and the host tick all behave as in a real game.
--  4. EndTest (the test bar, the Game menu, or the end of the encounter)
--     ends any combat, puts the map back (ResetTest, the hero copies deleted,
--     the saved settings and hero tokens restored), clears the record and
--     switches player-host mode off, refreshing back to the Director.

--Where each kind of test starts: the first beat, the first montage beat, or
--the encounter beat (whatever follows a beat plays on, as in a real game).
EncounterOfTheWeekGame.TEST_MODES = {
    { id = "start", name = UIText.T("encounter.test.mode_start"), beatKind = nil },
    { id = "montage", name = UIText.T("encounter.test.mode_montage"), beatKind = "montage" },
    { id = "combat", name = UIText.T("encounter.test.mode_combat"), beatKind = "encounter" },
}

local function TestMode(id)
    for _, m in ipairs(EncounterOfTheWeekGame.TEST_MODES) do
        if m.id == id then
            return m
        end
    end
    return nil
end

--A test can also start at one narrative section. Its mode id is
--"section:<beat index>:<section id>", e.g. "section:2:s3-the-crossroads".
--Returns the beat index and section id, or nil for any other mode.
--- @param modeid any
--- @return integer|nil, string|nil
function EncounterOfTheWeekGame.ParseSectionTestMode(modeid)
    if type(modeid) ~= "string" then
        return nil, nil
    end
    local index, sectionId = string.match(modeid, "^section:(%d+):(.+)$")
    if index == nil then
        return nil, nil
    end
    return tonumber(index), sectionId
end

--One "Start at" choice per section of every narrative in this script, in
--script order: { {id, text}, ... }. The test dialog lists them after the
--fixed modes.
function EncounterOfTheWeekGame.NarrativeSectionTestModes(script)
    local result = {}
    local beats = script ~= nil and script.parse ~= nil and script.parse.beats or {}
    for index, beat in ipairs(beats) do
        if beat.kind == "narrative" then
            for _, section in ipairs(EncounterScript.GauntletSections(beat)) do
                result[#result + 1] = {
                    id = string.format("section:%d:%s", index, section.id),
                    text = UIText.T("encounter.test.mode_section", { section = section.name or section.id }),
                }
            end
        end
    end
    return result
end

--The beat a test of this mode starts on: index, beat -- or nil, reason.
--A section mode (see ParseSectionTestMode) also returns the section id.
function EncounterOfTheWeekGame.TestStartBeat(script, modeid)
    local sectionBeat, sectionId = EncounterOfTheWeekGame.ParseSectionTestMode(modeid)
    if sectionBeat ~= nil then
        local beats = script ~= nil and script.parse ~= nil and script.parse.beats or {}
        local beat = beats[sectionBeat]
        if beat ~= nil and beat.kind == "narrative" and EncounterScript.FindGauntletSection(beat, sectionId) ~= nil then
            return sectionBeat, beat, sectionId
        end
        return nil, UIText.T("encounter.test.no_section")
    end
    local mode = TestMode(modeid)
    if mode == nil then
        return nil, UIText.T("encounter.test.unknown_mode")
    end
    local beats = script ~= nil and script.parse ~= nil and script.parse.beats or {}
    if #beats == 0 then
        return nil, UIText.T("encounter.test.no_script")
    end
    if mode.beatKind == nil then
        return 1, beats[1]
    end
    for i, beat in ipairs(beats) do
        if beat.kind == mode.beatKind then
            return i, beat
        end
    end
    if mode.beatKind == "montage" then
        return nil, UIText.T("encounter.test.no_montage_beat")
    end
    return nil, UIText.T("encounter.test.no_encounter_beat")
end

--The current map's series parts, { {number, title}, ... } in order, or an
--empty list when it is not a series (EncounterMontage.FindMapScript).
function EncounterOfTheWeekGame.SeriesParts()
    local parts = {}
    pcall(function() parts = EncounterMontage.FindMapScript().seriesParts or {} end)
    return parts
end

--May the local user start a test of this mode on the current map? true, or
--false + a reason (the menu rows hide on false). part: a series' part to
--test (default 1).
function EncounterOfTheWeekGame.CanStartTest(modeid, part)
    if part ~= nil and EncounterOfTheWeekGame.GetTest() == nil then
        --the script that would play is that part's.
        Series.testPart = tonumber(part) or 1
        local ok, a, b = pcall(EncounterOfTheWeekGame.CanStartTest, modeid)
        Series.testPart = nil
        if not ok then
            return false, tostring(a)
        end
        return a, b
    end
    if not dmhub.isDM then
        return false, UIText.T("encounter.test.director_only")
    end
    if EncounterOfTheWeekGame.IsEotwGame() then
        return false, UIText.T("encounter.test.in_eotw_game")
    end
    if EncounterOfTheWeekGame.GetTest() ~= nil then
        return false, UIText.T("encounter.test.already_running")
    end
    local q = dmhub.initiativeQueue
    if q ~= nil and not q.hidden then
        return false, UIText.T("encounter.test.end_combat_first")
    end
    local montage = rawget(_G, "EncounterMontage")
    if montage == nil then
        return false, UIText.T("encounter.test.code_not_loaded")
    end
    local script = nil
    local ok = pcall(function() script = montage.FindMapScript() end)
    if not ok or script == nil then
        return false, UIText.T("encounter.test.no_script")
    end
    local index, reason = EncounterOfTheWeekGame.TestStartBeat(script, modeid)
    if index == nil then
        return false, reason
    end
    return true
end

--The heroes a test party can be picked from: every hero character in the game
--that is not on the current map. Module pregens first, then by name.
--{ { charid, name, token, pregen }, ... }
function EncounterOfTheWeekGame.TestCandidates()
    local onMap = {}
    for _, tok in ipairs(dmhub.allTokens) do
        onMap[tok.charid] = true
    end
    local result = {}
    for charid, tok in pairs(dmhub.GetAllCharacters() or {}) do
        if not onMap[charid] and tok.properties ~= nil then
            local isHero = false
            pcall(function() isHero = tok.properties:IsHero() end)
            if isHero then
                local pregen = false
                pcall(function() pregen = module.IsCharacterAvailableInModule(charid) end)
                result[#result + 1] = {
                    charid = charid,
                    name = EncounterMontage.HeroDisplayName(tok),
                    token = tok,
                    pregen = pregen,
                }
            end
        end
    end
    table.sort(result, function(a, b)
        if a.pregen ~= b.pregen then
            return a.pregen
        end
        if a.name ~= b.name then
            return a.name < b.name
        end
        return a.charid < b.charid
    end)
    return result
end

--Heroes already standing on the current map: they join any test too (the
--montage and combat take every hero on the map), so the picker names them.
function EncounterOfTheWeekGame.HeroesOnMap()
    local result = {}
    for _, hero in ipairs(EncounterMontage.Heroes()) do
        result[#result + 1] = hero.name
    end
    return result
end

--Start a test: options = { mode = "start"|"montage"|"combat", heroes = {
--charid, ... }, part = n (a series' part; default 1) } (characters from
--TestCandidates). Returns true, or false + a reason. The game refreshes into
--player-host mode; the setup runs after.
function EncounterOfTheWeekGame.StartTest(options)
    local ok, reason = EncounterOfTheWeekGame.CanStartTest(options.mode, options.part)
    if not ok then
        return false, reason
    end
    if type(options.heroes) ~= "table" or #options.heroes == 0 then
        return false, UIText.T("encounter.test.choose_hero")
    end
    --parked in a global: the refresh rebuilds the game (and this codemod)
    --but not the Lua state, so the request crosses it -- the same way the
    --titlescreen hands a real arrival over (EotwPendingArrival).
    _G.EotwPendingTest = {
        gameid = dmhub.gameid,
        --the refresh loads a player-host onto the map of a token it owns, else
        --the first map in the list, so the setup travels back to this one.
        mapid = game.currentMapId,
        mode = options.mode,
        part = tonumber(options.part) or 1,
        heroes = options.heroes,
        challenge = options.challenge == true,
        casual = options.casual == true and options.challenge ~= true,
        --a series part's Story so far (EncounterTest's editor), or nil.
        story = options.story,
        at = dmhub.Time(),
    }
    printf("EotW test: starting a %s test of part %d with %d heroes", tostring(options.mode), tonumber(options.part) or 1, #options.heroes)
    --the Director becomes a player host. This forces a refresh; the 1s
    --driver of the reloaded game picks the request up.
    dmhub.playerHostModeForced = true
    return true
end

--Back into a test that is still on the record after this client left player-
--host mode (an app restart): switch it on again; the record carries the rest.
function EncounterOfTheWeekGame.ResumeTest()
    dmhub.playerHostModeForced = true
end

--Every game setting a test overrides, saved at the start and put back at the
--end: the forced EotW settings, plus what SetupOnArrival writes.
local function TestSettingIds()
    --parallaxratio: a script's "Parallax:" line changes it (EnforceStrictRules).
    local ids = { "numheroes", "permission:playersinitiative", "parallaxratio" }
    for _, entry in ipairs(g_forcedGameSettings) do
        ids[#ids + 1] = entry.id
    end
    return ids
end

--Settings are registered by the codemods as they load, so straight after the
--test's refresh some may not exist yet (touching one logs "Could not find
--setting"). The setup waits for them all.
local function TestSettingsRegistered()
    for _, id in ipairs(TestSettingIds()) do
        if not dmhub.HasSetting(id) then
            return false
        end
    end
    return true
end

local function WriteTest(fn, description)
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    doc:BeginChange()
    fn(doc.data)
    doc:CompleteChange(description, {undoable = false})
end

--Corpses and loot drops: map objects made from the "corpse" keyword's
--blueprint (ActivatedAbilityRemoveCreatureBehavior's LeaveCorpse/DropLoot,
--run by Monster Death and Hero Death). A test notes the ones already on the
--map and End Test destroys every other, so the deaths leave nothing behind
--while corpses the author placed stay. { [objid] = obj } on the current map.
--
--The same goes for objects an ability made (Create Object can only make
--"summonable" objects, e.g. the Grasping Hands of The Grasping, the Hungry).
local function ObjectsWithKeyword(keyword)
    local result = {}
    local assetids = {}
    pcall(function()
        for _, asset in ipairs(assets:GetObjectsWithKeyword(keyword)) do
            assetids[asset.id] = true
        end
    end)

    --GetObjectsWithKeyword misses some blueprints (it does not list the
    --Grasping Hands), so also read the keywords on each placed object's own
    --blueprint, the way the Create Object editor does.
    local function AssetHasKeyword(assetid)
        --objects with no blueprint (auras, markup) have a nil assetid; a nil
        --table key would raise and end the whole floor's scan (C7HESFBQ).
        if assetid == nil or assetid == "" then
            return false
        end
        if assetids[assetid] == nil then
            local found = false
            pcall(function()
                local asset = assets.allObjects[assetid]
                for _, field in ipairs(asset.components["CORE"].fields) do
                    if field.id == "keywords" and table.contains(field.currentValue or {}, keyword) then
                        found = true
                    end
                end
            end)
            assetids[assetid] = found
        end
        return assetids[assetid]
    end

    local map = game.currentMap
    for _, floor in ipairs((map and map.floors) or {}) do
        pcall(function()
            for objid, obj in pairs(floor.objects or {}) do
                if AssetHasKeyword(obj.assetid) then
                    result[objid] = obj
                end
            end
        end)
    end
    return result
end

--What was on the map when a test starts, so End Test can put it back as it
--was. Kept in its own document: the records are big and eotwstate is watched
--by every client.
--  * every token (bystanders, authored monsters, heroes left standing there),
--    as full character records: position, conditions, stamina -- whatever the
--    fight or the map's own scripts did to it (a hostage script that frees and
--    walks the Civilians).
--  * every object and markup zone: an object destroyed at 0 Stamina (Aixco
--    Hollow's Ritual Basin) comes back under its old id, a damaged one is
--    mended, and a zone an object's trigger removed (the basin's ward) returns.
--  data.records = { [charid] = ExportCharacter record (JSON text) }
--  data.floors = { [floorid] = { objects = { [objid] = obj:ToJson() text },
--                                zones = { [zoneid] = markup zone record } } }
local SNAPSHOT_DOC_ID = "eotwtestsnapshot"

--Returns how many tokens were noted. exclude = { [charid] = true } leaves
--those tokens out (an adventure test's heroes, already on the map).
local function SnapshotMap(exclude)
    local records = {}
    local n = 0
    local function Add(tok)
        if tok == nil or tok.charid == nil or records[tok.charid] ~= nil or (exclude ~= nil and exclude[tok.charid]) then
            return
        end
        local exported = dmhub.ExportCharacter(tok)
        if exported ~= nil then
            records[tok.charid] = exported.record
            n = n + 1
        end
    end
    for _, tok in ipairs(dmhub.allTokens) do
        Add(tok)
    end
    for _, tok in ipairs(dmhub.despawnedTokens or {}) do
        Add(tok)
    end

    local floors = {}
    local map = game.currentMap
    for _, floor in ipairs((map and map.floors) or {}) do
        local entry = { objects = {}, zones = {} }
        for objid, obj in pairs(floor.objects or {}) do
            entry.objects[objid] = obj:ToJson()
        end
        for zoneid, record in pairs(floor.markupZones or {}) do
            entry.zones[zoneid] = dmhub.DeepCopy(record)
        end
        floors[floor.floorid] = entry
    end

    local doc = mod:GetDocumentSnapshot(SNAPSHOT_DOC_ID)
    doc:BeginChange()
    doc.data.records = records
    doc.data.floors = floors
    doc:CompleteChange("Encounter test: map noted", {undoable = false})
    return n
end

--Write every noted record back over its character (re-creating any the test
--deleted); put back every noted object and zone that is missing or changed,
--and remove the zones the test added; then forget the notes. Objects the test
--added are left to the corpse and ability-made object cleanup. Returns how
--many tokens, objects and zones were restored (or, for zones, removed).
local function RestoreMap()
    local doc = mod:GetDocumentSnapshot(SNAPSHOT_DOC_ID)
    local ntokens, nobjects, nzones = 0, 0, 0

    local records = doc.data.records
    if type(records) == "table" then
        for charid, record in pairs(records) do
            if type(record) == "string" and dmhub.ImportCharacter{ record = record, charid = charid } ~= nil then
                ntokens = ntokens + 1
            end
        end
    end

    local floors = doc.data.floors
    local map = game.currentMap
    if type(floors) == "table" then
        for _, floor in ipairs((map and map.floors) or {}) do
            local entry = floors[floor.floorid]
            if type(entry) == "table" then
                for objid, json in pairs(entry.objects or {}) do
                    local current = floor.objects[objid]
                    if current == nil or current:ToJson() ~= json then
                        floor:CreateObject(json, objid)
                        nobjects = nobjects + 1
                    end
                end
                --a floor with no zones comes back from the document with no zones key.
                local saved = entry.zones or {}
                local live = floor.markupZones or {}
                for zoneid, record in pairs(saved) do
                    if live[zoneid] == nil or not dmhub.DeepEqual(live[zoneid], record) then
                        floor:SetMarkupZone(zoneid, dmhub.DeepCopy(record))
                        nzones = nzones + 1
                    end
                end
                for zoneid, _ in pairs(live) do
                    if saved[zoneid] == nil then
                        floor:RemoveMarkupZone(zoneid)
                        nzones = nzones + 1
                    end
                end
            end
        end
    end

    doc:BeginChange()
    doc.data.records = nil
    doc.data.floors = nil
    doc:CompleteChange("Encounter test: map restored", {undoable = false})
    return ntokens, nobjects, nzones
end

--Note what is on the current map into the test record's `saved`, so End Test
--can put it back: the corpses, ability-made objects and ground auras already
--there, and every token (SnapshotMap; exclude as there). Fields, not locals:
--this file is at Lua's 200-local limit.
function EncounterOfTheWeekGame.TestNoteMap(saved, exclude)
    saved.corpses = {}
    for objid, _ in pairs(ObjectsWithKeyword("corpse")) do
        saved.corpses[objid] = true
    end
    saved.summoned = {}
    for objid, _ in pairs(ObjectsWithKeyword("summonable")) do
        saved.summoned[objid] = true
    end
    --auras left on the ground (an Angulotl Slink's Adhesive Sludge); the
    --ones the author placed are noted so End Test keeps them.
    saved.auras = {}
    Aura.InvalidateMapAnchoredAuras()
    for _, entry in ipairs(Aura.GetMapAnchoredAuras()) do
        saved.auras[entry.guid] = true
    end
    saved.tokens = SnapshotMap(exclude)
end

--Put the current map back as TestNoteMap noted it (`saved` = the test
--record's): remove the corpses, ability-made objects and ground auras the
--test left, then restore the noted tokens, objects and zones. Run with host
--permissions. The hero copies are the caller's.
function EncounterOfTheWeekGame.TestPutMapBack(saved)
    --the corpses and loot the test's deaths left (a record from before
    --corpses were noted has no list, and then nothing is touched).
    if type(saved) == "table" and type(saved.corpses) == "table" then
        local n = 0
        for objid, obj in pairs(ObjectsWithKeyword("corpse")) do
            if not saved.corpses[objid] then
                obj:Destroy()
                n = n + 1
            end
        end
        if n > 0 then
            printf("EotW test: removed %d corpse/loot objects", n)
        end
    end
    --the objects abilities made during the test (an older record has no
    --list, and then nothing is touched).
    if type(saved) == "table" and type(saved.summoned) == "table" then
        local n = 0
        for objid, obj in pairs(ObjectsWithKeyword("summonable")) do
            if not saved.summoned[objid] then
                obj:Destroy()
                n = n + 1
            end
        end
        if n > 0 then
            printf("EotW test: removed %d ability-made objects", n)
        end
    end
    --the map-anchored auras the fight left (before the casters are
    --restored, so each goes through its caster's copy when it has one).
    if type(saved) == "table" and type(saved.auras) == "table" then
        Aura.InvalidateMapAnchoredAuras()
        local leftover = {}
        for _, entry in ipairs(Aura.GetMapAnchoredAuras()) do
            if not saved.auras[entry.guid] then
                leftover[#leftover + 1] = entry
            end
        end
        for _, entry in ipairs(leftover) do
            Aura.RemoveMapAnchoredAura(entry)
        end
        if #leftover > 0 then
            printf("EotW test: removed %d map auras", #leftover)
        end
    end
    --the tokens, objects and zones that were on the map before the test,
    --exactly as they were.
    local tokensRestored, objectsRestored, zonesRestored = RestoreMap()
    if tokensRestored + objectsRestored + zonesRestored > 0 then
        printf("EotW test: restored %d map tokens, %d map objects and %d zones", tokensRestored, objectsRestored, zonesRestored)
    end
end

--The state-doc keys a real arrival and its combat write. A test starts and
--ends with none of them (ResetTest clears the combat ones).
local function ClearTestArrival(data)
    data.placedHeroes = nil
    data.expectedUsers = nil
    data.arrived = nil
    data.arrange = nil
    data.combatStarted = nil
    data.proceedRequested = nil
    data.arrivalItems = nil
    data.arrivalEffects = nil
    data.autoEquip = nil
    data.alreadyCompleted = nil
    data.completedNormal = nil
    data.completedChallenge = nil
    data.abilityBusy = nil
    data.practice = nil
    data.challenge = nil
    data.casual = nil
    data.notch = nil
end

--The test's arrival (host, inside a coroutine, already in player-host mode).
--Errors are raised; RunTestSetup ends the test on one.
local function TestArrival(pending)
    local userid = dmhub.loginUserid
    local montage = EncounterMontage
    --a series: the part under test picks the script (and so the island,
    --region and start tiles) until data.test carries it.
    Series.testPart = tonumber(pending.part) or 1
    local script = montage.FindMapScript(true)
    local index, beat, startSection = EncounterOfTheWeekGame.TestStartBeat(script, pending.mode)
    if index == nil then
        error(beat)
    end

    --a clean slate: whatever a previous test or a dev driver left behind.
    if not montage.ResetTest() then
        error("combat is running")
    end
    m_arrangeBegin = nil

    local saved = { settings = {}, heroTokens = 0 }
    for _, id in ipairs(TestSettingIds()) do
        if dmhub.HasSetting(id) then
            saved.settings[id] = dmhub.GetSettingValue(id)
        end
    end
    pcall(function() saved.heroTokens = CharacterResource.GetGlobalResource(CharacterResource.heroTokenId) end)
    --after the clean-slate reset (so a previous run's leftovers are not
    --noted) and before the hero copies arrive.
    EncounterOfTheWeekGame.TestNoteMap(saved, nil)

    WriteTest(function(data)
        ClearTestArrival(data)
        data.test = {
            phase = "setup",
            mode = pending.mode,
            by = userid,
            startedAt = dmhub.serverTime,
            mapid = game.currentMapId,
            part = Series.testPart,
            heroes = pending.heroes,
            saved = saved,
        }
        --a test of the encounter's Challenge Mode plays it as a real one would.
        if pending.challenge == true then
            data.challenge = true
        elseif pending.casual == true then
            data.casual = true
        end
    end, "Encounter test: setting up")
    Series.testPart = nil

    --a series part: the Story so far the tester set (nil = nothing
    --carried). Before the region, which a fight with variants picks by it.
    Series.SeedSeriesStory(pending.story)

    --bounded to the encounter's region like a real game (released at the
    --end of the test).
    ApplyPlayRegion()

    --copies of the chosen heroes, pasted into the Start zone and claimed as
    --this user's own -- the real arrival's pregen path.
    local entries = {}
    for _, charid in ipairs(pending.heroes) do
        entries[#entries + 1] = { kind = "pregen", id = charid }
    end
    PlaceMyHeroes(entries, {})
    local placed = {}
    for _, charid in pairs(GetPlacedHeroes(userid)) do
        placed[#placed + 1] = charid
    end
    WriteTest(function(data)
        data.test.placed = placed
    end, "Encounter test: heroes placed")
    if #placed == 0 then
        error("none of the chosen heroes could be placed")
    end
    EncounterOfTheWeekGame.DeployMyCompanions(placed)

    --what a real EotW host writes at setup.
    local numHeroes = math.max(3, math.min(7, #placed))
    dmhub.SetSettingValue("numheroes", numHeroes)
    CharacterResource.SetGlobalResource(CharacterResource.heroTokenId, #placed, UIText.T("encounter.test.hero_tokens_start_note"))
    dmhub.SetSettingValue("permission:playersinitiative", true)
    EnforceStrictRules()

    --the whole party is here (just this user); the host tick waits the usual
    --3s settle from this stamp.
    WriteTest(function(data)
        data.expectedUsers = { userid }
        data.arrived = { [userid] = dmhub.serverTime }
    end, "Encounter test: arrived")

    --the chosen beat. Stage beats go up now; the encounter beat starts on
    --the host tick.
    local narrative = EncounterOfTheWeekGame.NarrativeRuntime(index)
    if beat.kind == "montage" then
        montage.Begin(script, beat, index)
    elseif beat.kind == "narrative" and narrative ~= nil then
        --a section test opens the narrative on that section instead of its first.
        narrative.Begin(script, beat, index, { startSection = startSection })
    elseif beat.kind == "negotiation" and rawget(_G, "EncounterNegotiation") ~= nil then
        EncounterNegotiation.Begin(script, beat, index)
    end
    SetBeatIndex(index)

    AttachMapScript()

    WriteTest(function(data)
        data.test.phase = "running"
    end, "Encounter test: running")
    printf("EotW test: running from beat %d (%s) with %d heroes", index, tostring(beat.kind), #placed)
end

local m_testSetupRunning = false

--When this copy of the file loaded. The test's refresh reloads the codemods,
--and only a copy loaded after StartTest may run the setup: the copy from
--before the refresh can see a map and a hud mid-reload, while the core
--files (and the settings they register) are still loading.
local m_loadedAt = dmhub.Time()

local function RunTestSetup(pending)
    m_testSetupRunning = true
    dmhub.Coroutine(function()
        --the refresh rebuilds the game: give it a moment to begin, then wait
        --for it to finish loading and for the map and the hud to come up.
        for _ = 1, 300 do
            if mod.unloaded then
                return
            end
            local progress = dmhub.gameLoadingProgress
            if dmhub.Time() - (tonumber(pending.at) or 0) > 2 and (progress == nil or progress >= 1)
                and game.currentMap ~= nil and GameHud.instance and TestSettingsRegistered() then
                break
            end
            coroutine.yield(0.2)
        end
        coroutine.yield(1)
        --the request stays parked until here: playerHostMode reads true the
        --moment the switch is set, BEFORE the refresh, so the instance that
        --started this may be the one the refresh unloads. Its successor
        --then finds the request still waiting.
        if mod.unloaded or rawget(_G, "EotwPendingTest") ~= pending then
            return
        end
        _G.EotwPendingTest = nil
        --back onto the map the test was started from (see StartTest), and
        --wait for it to finish loading.
        if pending.mapid ~= nil and game.currentMapId ~= pending.mapid then
            local map = game.GetMap(pending.mapid)
            if map ~= nil then
                game.ChangeMap(map)
                for _ = 1, 150 do
                    if mod.unloaded then
                        return
                    end
                    local progress = dmhub.gameLoadingProgress
                    if game.currentMapId == pending.mapid and game.currentMap ~= nil and (progress == nil or progress >= 1) then
                        break
                    end
                    coroutine.yield(0.2)
                end
                coroutine.yield(1)
            end
        end
        local ok, err = pcall(TestArrival, pending)
        m_testSetupRunning = false
        if not ok then
            printf("EotW test: could not start the test: %s", tostring(err))
            EncounterOfTheWeekGame.EndTest()
        end
    end)
end

--The 1s driver: run a test request parked by StartTest once this client is
--in player-host mode (after the refresh the switch caused). A request whose
--switch never took -- no hosting status -- is dropped after a while.
function EncounterOfTheWeekGame.ConsumePendingTest()
    local pending = rawget(_G, "EotwPendingTest")
    if type(pending) ~= "table" or m_testSetupRunning then
        return
    end
    if pending.gameid ~= dmhub.gameid then
        _G.EotwPendingTest = nil
        return
    end
    if dmhub.playerHostMode ~= true then
        if dmhub.Time() - (tonumber(pending.at) or 0) > 30 then
            _G.EotwPendingTest = nil
            dmhub.playerHostModeForced = false
            printf("EotW test: this client never became a player host; the test was not started")
        end
        return
    end
    --leave it for the copy the refresh loads (see m_loadedAt); only if no
    --reload ever comes does this copy take it.
    if m_loadedAt < (tonumber(pending.at) or 0) and dmhub.Time() - (tonumber(pending.at) or 0) < 15 then
        return
    end
    RunTestSetup(pending)
end

--End a test's combat with no victory screen and none of the real teardown's
--battle log or analytics (the proceed override uses it after a test's
--victory screen too).
function EncounterOfTheWeekGame.EndTestCombat()
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then
        return
    end
    ElevateToHostPermissions()
    local ok, err = pcall(function()
        local live = q:try_get("liveEncounter")
        if type(live) == "table" then
            live.victoryAwarded = false
            live.defeatAwarded = false
        end
        q.hidden = true
        q.gameMode = "exploration"
        dmhub:UploadInitiativeQueue()
        CharacterResource.SetMalice(0, UIText.T("encounter.test.malice_end_note"))
        ActivatedAbilitySummonBehavior.RemoveSummonsAtEndOfCombat()
        Aura.RemoveExpiredMapAnchoredAurasAtEndOfCombat()
    end)
    DropHostPermissions()
    if not ok then
        printf("EotW test: could not end combat: %s", tostring(err))
    end
end

--Put the map back as authored (inside a coroutine; see EndTest).
local function TestTeardown()
    local test = EncounterOfTheWeekGame.GetTest()
    if test ~= nil then
        WriteTest(function(data)
            data.test.phase = "ending"
        end, "Encounter test: ending")
    end

    m_arrangeBegin = nil
    EnsureAIStopped()
    EncounterOfTheWeekGame.EndTestCombat()
    for _ = 1, 25 do
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            break
        end
        coroutine.yield(0.2)
    end

    --the script's state, its allies and spawns, the traps and zones, malice
    --(and it detaches the map script).
    EncounterMontage.ResetTest()

    --the map's own bounds back, if the encounter's region shrank them.
    ElevateToHostPermissions()
    ReleasePlayRegion()
    DropHostPermissions()
    Series.testPart = nil

    --the hero copies, and the settings and hero tokens the test overrode.
    local copies = {}
    local seen = {}
    local function AddCopy(charid)
        if type(charid) == "string" and not seen[charid] and dmhub.GetCharacterById(charid) ~= nil then
            seen[charid] = true
            copies[#copies + 1] = charid
        end
    end
    if test ~= nil then
        for _, charid in ipairs(test.placed or {}) do
            AddCopy(charid)
        end
    end
    for _, charid in pairs(GetPlacedHeroes(dmhub.loginUserid)) do
        AddCopy(charid)
    end
    --and the companions DeployMyCompanions summoned for them.
    for _, tok in ipairs(dmhub.allTokens) do
        if tok.valid and seen[tok.summonerid] and tok.properties ~= nil and tok.properties:IsCompanion() then
            AddCopy(tok.charid)
        end
    end

    ElevateToHostPermissions()
    local ok, err = pcall(function()
        if #copies > 0 then
            game.DeleteCharacters(copies)
            printf("EotW test: removed %d hero copies", #copies)
        end
        local saved = test ~= nil and test.saved or nil
        EncounterOfTheWeekGame.TestPutMapBack(saved)
        if type(saved) == "table" then
            for id, value in pairs(saved.settings or {}) do
                if dmhub.GetSettingValue(id) ~= value then
                    dmhub.SetSettingValue(id, value)
                end
            end
            CharacterResource.SetGlobalResource(CharacterResource.heroTokenId, tonumber(saved.heroTokens) or 0, UIText.T("encounter.test.hero_tokens_end_note"))
        end
    end)
    DropHostPermissions()
    if not ok then
        printf("EotW test: cleanup failed: %s", tostring(err))
    end

    WriteTest(function(data)
        ClearTestArrival(data)
        data.test = nil
        --the next test records a replay of its own (EncounterReplay).
        data.replay = nil
    end, "Encounter test: ended")

    --an adventure test (AdventureRunner.lua): its chapter stops playing.
    local adventureRunner = rawget(_G, "AdventureRunner")
    if adventureRunner ~= nil then
        local adventureOk, adventureErr = pcall(adventureRunner.OnTestEnded)
        if not adventureOk then
            printf("EotW test: could not clear the adventure chapter: %s", tostring(adventureErr))
        end
    end

    --this client's own end-of-encounter bookkeeping, in case no refresh
    --follows to reset it.
    m_outcomeSeen = false
    m_outcomeKind = nil
    m_outcomesRecorded = false
    m_exitScheduled = false
    m_localProceeded = false
    m_victorySeenAt = nil
    m_award.holdTicks = 0
    m_award.metTime = nil
    m_outcomeMetTime = nil
end

local m_testEnding = false

--End the test: put the map back and return this client to the Director.
--Safe to call with no test running (it then only leaves player-host mode).
function EncounterOfTheWeekGame.EndTest()
    if m_testEnding then
        return
    end
    m_testEnding = true
    _G.EotwPendingTest = nil
    dmhub.Coroutine(function()
        local ok, err = pcall(TestTeardown)
        if not ok then
            printf("EotW test: ending the test failed: %s", tostring(err))
        end
        m_testEnding = false
        print("EotW test: ended; back to the Director")
        dmhub.playerHostModeForced = false
    end)
end

--An adventure going on to its next chapter (AdventureRunner.lua), which may
--play on another map: an authoring test, or a real run's host. The chapter
--just won is cleared (in a test, its map is also put back as the test found
--it); the heroes still standing go on as they are (wounds, Victories, no
--respite) to `map`'s Start zone; switchChapter() makes the next chapter the
--active script once that map is up; and the chapter starts there as a
--series' next part does. A test's record moves with the party, so End Test
--puts the new map back. Inside a coroutine; errors are raised.
---@param map table|nil the next chapter's map (nil: stay on this one)
---@param switchChapter function
---@param arrival {x: number, y: number, floor: integer}|nil where on that map the heroes land before they are placed (nil: its ground floor's origin)
function EncounterOfTheWeekGame.ContinueChapterOnMap(map, switchChapter, arrival)
    local test = EncounterOfTheWeekGame.GetTest()
    local testing = test ~= nil and test.phase == "running"
    --the test's record, read only when testing.
    local testRecord = test or {}
    if not testing and not (EncounterOfTheWeekGame.IsAdventureGame() and IsDMOrPlayerHost()) then
        error("no test or adventure is running here")
    end
    local montage = EncounterMontage

    m_arrangeBegin = nil
    EnsureAIStopped()
    if testing then
        EncounterOfTheWeekGame.EndTestCombat()
    end
    for _ = 1, 25 do
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            break
        end
        coroutine.yield(0.2)
    end
    local queue = dmhub.initiativeQueue
    if queue ~= nil and not queue.hidden then
        error("combat is still running")
    end

    local carried = Series.CarriedStory()

    --who goes on: the heroes still standing (a test's hero copies, or every
    --player's placed heroes), and their companions. The fallen stay where
    --they are (End Test deletes a test's with the rest).
    local placedIds = {}
    if testing then
        placedIds = testRecord.placed or {}
    else
        local placed = mod:GetDocumentSnapshot(STATE_DOC_ID).data.placedHeroes
        for _, mine in pairs(type(placed) == "table" and placed or {}) do
            for _, charid in pairs(type(mine) == "table" and mine or {}) do
                placedIds[#placedIds + 1] = charid
            end
        end
    end
    local heroes, heroSet = {}, {}
    for _, charid in ipairs(placedIds) do
        local tok = dmhub.GetCharacterById(charid)
        local dead = true
        pcall(function() dead = tok == nil or tok.properties == nil or tok.properties:IsDead() end)
        if not dead then
            heroes[#heroes + 1] = charid
            heroSet[charid] = true
        end
    end
    if #heroes == 0 then
        error("no hero is left standing")
    end
    local companions = {}
    for _, tok in ipairs(dmhub.allTokens) do
        local companion = false
        pcall(function()
            companion = tok.valid and heroSet[tok.summonerid] == true and tok.properties ~= nil
                and tok.properties:IsCompanion() and not tok.properties:IsDead()
        end)
        if companion then
            companions[#companions + 1] = tok
            heroSet[tok.charid] = true
        end
    end

    --the chapter just won: its spawns and script state, its region, and the
    --map as the test found it (the heroes are not on the test's notes).
    if not montage.ResetTest({ keepHeroes = true }) then
        error("the finished chapter could not be cleared")
    end
    ElevateToHostPermissions()
    local ok, err = pcall(function()
        ReleasePlayRegion()
        if testing then
            EncounterOfTheWeekGame.TestPutMapBack(testRecord.saved)
        end
    end)
    DropHostPermissions()
    if not ok then
        printf("EotW: could not release the finished chapter's map: %s", tostring(err))
    end

    --on to the next chapter's map. The heroes go first: a player-host client
    --follows its own tokens, so changing map while they are still here
    --sends this client straight back. They are placed properly below.
    if map ~= nil and map.id ~= game.currentMapId then
        local ids = {}
        for charid, _ in pairs(heroSet) do
            ids[#ids + 1] = charid
        end
        local point = arrival or { x = 0, y = 0, floor = tonumber(map.groundLevel) or 0 }
        ElevateToHostPermissions()
        ok, err = pcall(game.SendTokensToMap, ids, map.id, point.x, point.y, point.floor)
        DropHostPermissions()
        if not ok then
            error(string.format("could not send the heroes to '%s': %s", tostring(map.description), tostring(err)))
        end
        game.ChangeMap(map)
        for _ = 1, 150 do
            if mod.unloaded then
                error("the codemod unloaded")
            end
            local progress = dmhub.gameLoadingProgress
            if game.currentMapId == map.id and game.currentMap ~= nil and (progress == nil or progress >= 1) then
                break
            end
            coroutine.yield(0.2)
        end
        coroutine.yield(1)
        if game.currentMapId ~= map.id then
            error(string.format("could not move to the map '%s'", tostring(map.description)))
        end
    end

    --the next chapter is now the script; a clean slate on its map, noted
    --(without the heroes) so End Test can put it back.
    switchChapter()
    --the play area is cached by map and part only, and was just worked out
    --here for the chapter that ended; the new chapter has its own encounter.
    m_playArea = nil
    if not montage.ResetTest({ keepHeroes = true }) then
        error("the next chapter's map could not be cleared")
    end
    if testing then
        local saved = testRecord.saved or {}
        EncounterOfTheWeekGame.TestNoteMap(saved, heroSet)
        WriteTest(function(data)
            data.test.mapid = game.currentMapId
            data.test.saved = saved
            data.arrived = { [dmhub.loginUserid] = dmhub.serverTime }
            data.arrange = nil
            data.combatStarted = nil
            data.proceedRequested = nil
            data.abilityBusy = nil
        end, "Encounter test: on to the next chapter")
    else
        --the game's per-fight flags start afresh; everyone who was here still
        --is, and the fight just won is no longer the one a resume picks up.
        local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
        doc:BeginChange()
        local arrived = {}
        for userid, _ in pairs(type(doc.data.arrived) == "table" and doc.data.arrived or {}) do
            arrived[userid] = dmhub.serverTime
        end
        arrived[dmhub.loginUserid] = dmhub.serverTime
        doc.data.arrived = arrived
        doc.data.arrange = nil
        doc.data.combatStarted = nil
        doc.data.proceedRequested = nil
        doc.data.abilityBusy = nil
        doc.data.decided = nil
        doc:CompleteChange("Adventure: on to the next chapter", {undoable = false})
    end

    Series.SeedSeriesStory(carried)
    ApplyPlayRegion()

    --the heroes onto the Start zone, nearest its middle first; Teleport
    --brings a token over from another map.
    local anchor = StartZoneAnchor()
    if anchor == nil then
        error("the next chapter's map has no Start zone")
    end
    local tiles = StartZoneTilesByDistance(anchor)
    local used = {}
    local function FreeTile()
        for _, loc in ipairs(tiles) do
            local key = LocKey(loc)
            if not used[key] and game.GetTokensAtLoc(loc) == nil then
                used[key] = true
                return loc
            end
        end
        return anchor
    end
    ElevateToHostPermissions()
    ok, err = pcall(function()
        for _, charid in ipairs(heroes) do
            local tok = dmhub.GetCharacterById(charid)
            if tok ~= nil then
                tok:Teleport(FreeTile().withGroundAltitude)
            end
        end
        for _, tok in ipairs(companions) do
            tok:Teleport(FreeTile().withGroundAltitude)
        end
    end)
    DropHostPermissions()
    if not ok then
        printf("EotW: could not bring every hero to the next chapter: %s", tostring(err))
    end
    coroutine.yield(0.5)
    MoveStrayHeroesIntoPlay()

    local numHeroes = math.max(3, math.min(7, #heroes))
    dmhub.SetSettingValue("numheroes", numHeroes)

    --this client's end-of-encounter bookkeeping starts afresh (as
    --Series.OnNewPart does), and the story screen goes.
    m_outcomeSeen = false
    m_outcomeKind = nil
    m_outcomesRecorded = false
    m_exitScheduled = false
    m_localProceeded = false
    m_victorySeenAt = nil
    m_award.holdTicks = 0
    m_award.metTime = nil
    m_outcomeMetTime = nil
    m_reportedBeat = nil
    m_montageReported = {}
    pcall(function() DSVictoryScreen.DismissHeld() end)
    local screen = Series.storyScreen
    Series.storyScreen = nil
    if screen ~= nil and screen.valid then
        pcall(function()
            if gui.GetModal() == screen then
                gui.CloseModal()
            else
                screen:DestroySelf()
            end
        end)
    end

    BeginOpeningMontage()
    --the resets detached the map script; let that land before it attaches
    --fresh, so the chapter starts from its first beat.
    coroutine.yield(1.5)
    AttachMapScript()
    if MontageStageExpected() then
        OpenOpeningBeatWhenPartyIn()
    end
    EncounterOfTheWeekGame.FrameHeroes(StartZoneAnchor())
    printf("EotW: on to the next chapter on %s with %d heroes", tostring(game.currentMap and game.currentMap.description), #heroes)
end

--- the arrival handoff --------------------------------------------------

--Setup is handed over from the titlescreen: it parks the arrival args in a
--global before entering the game, then calls in here from the engine's
--arrival callback ("Codex Titlescreen/EncounterOfTheWeek.lua"). The two can
--land in either order. The engine fires that callback the instant the
--loading screen clears, while this codemod's id rides in on the /games
--record -- which can arrive a beat later, in which case the callback found
--EncounterOfTheWeekGame still nil and silently skipped setup, leaving the
--member on the engine's default map choice with no heroes placed, and so
--with no vision at all: a black screen showing nothing but the Start zone
--outline (bug 32UW4UQB). So whichever side gets here second runs the setup,
--exactly once.
--
--.ready is the callback's stamp. The engine fires it only once the game has
--finished loading, so it is also this side's guarantee that travelling maps
--and pasting tokens is safe now; without it we would be acting on a
--half-loaded game.
local m_arrivalStarted = false

function EncounterOfTheWeekGame.ConsumePendingArrival()
    if m_arrivalStarted then
        return
    end

    local pending = rawget(_G, "EotwPendingArrival")
    if type(pending) ~= "table" or pending.ready ~= true then
        return
    end

    --only a POSITIVE mismatch rejects: an unreadable gameid must not be what
    --swallows the handoff all over again. Entry overwrites the global every
    --time, and only the callback for the game being entered stamps it ready,
    --so a leftover from another game needs both reads to disagree to matter.
    local currentGame = nil
    pcall(function() currentGame = dmhub.gameid end)
    if pending.gameid ~= nil and currentGame ~= nil and pending.gameid ~= currentGame then
        --parked for a different game; leave it for that game's client.
        return
    end

    m_arrivalStarted = true
    _G.EotwPendingArrival = nil
    EncounterOfTheWeekGame.SetupOnArrival(pending)
end

--The load-time half of the handoff: pick up an arrival the titlescreen's
--callback could not deliver because this codemod had not loaded yet. A no-op
--in every other case -- entering the authoring game, a Lua reload
--mid-session, or the normal ordering where the callback lands second.
EncounterOfTheWeekGame.ConsumePendingArrival()
