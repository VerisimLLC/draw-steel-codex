local mod = dmhub.GetModLoading()

--- Directorless adventures ---------------------------------------------------
--
--A published adventure (the Delian Tomb...) played with no Director, on the
--Encounter of the Week runtime. Design: DIRECTORLESS_ADVENTURES_PLAN.md in the
--dmhub repo root.
--
--An adventure is a journal folder holding:
--  * "Start of Adventure": settings (heroes, level, the first chapter...) and
--    the adventure's own Introduction / Conclusion / Defeat text;
--  * chapter documents: ordinary EotW scripts with a "# Chapter" heading
--    (EncounterScript.ReadChapterParagraph), each played on one map.
--
--While a chapter is active, EncounterMontage.FindMapScript plays that
--chapter's document instead of the map's own journal script. The active
--chapter lives in the shared "adventurestate" document.
--
--Played two ways, both on the whole EotW game:
--  * the authoring test (/adventuretest) in the game the adventure is
--    written in;
--  * a real run: the titlescreen's Adventures page (CodexAdventuresScreen.lua)
--    creates a directorless game from the Encounter of the Week module, the
--    host's arrival setup installs the adventure's module on top, and
--    BeginRun starts its first chapter.
--A won chapter with a Next: line offers "Continue to <chapter>" on its story
--screen, which carries the heroes to the next chapter's map
--(EncounterOfTheWeekGame.ContinueChapterOnMap).

---@class AdventureRunner
AdventureRunner = {}

local STATE_DOC_ID = "adventurestate"
local START_DOC_NAME = "start of adventure"

--How long a test that is still starting keeps its chapter active without a
--test record: the refresh into player-host mode, then the arrival.
local TEST_START_GRACE_SECONDS = 120

local function trim(s)
    return (string.gsub(tostring(s or ""), "^%s*(.-)%s*$", "%1"))
end

--- Start of Adventure -----------------------------------------------------
--
--  # Start of Adventure
--  Title: The Delian Tomb -- Part 1
--  Heroes: 3-6 (5 recommended)
--  Players: 1-5
--  Hero Level: 1
--  Slow Start: on
--  AI Heroes: allowed
--  Consequence: Retreat
--  Track: Violet's Fate (Hidden)
--  Begin: [Into the Silver Wood]
--
--  # Introduction / # Hero Selection / # Conclusion / # Defeat
--  (text)

---@class AdventureStart
---@field title string|nil
---@field heroesMin integer
---@field heroesMax integer
---@field heroesRecommended integer|nil
---@field playersMin integer
---@field playersMax integer
---@field level integer
---@field slowStart boolean
---@field aiHeroes boolean
---@field consequence string|nil
---@field begin string|nil the first chapter's document name
---@field tracks table[] EncounterScript.ParseTrackDeclaration results
---@field sections table<string, string> introduction / heroselection / conclusion / defeat text
---@field warnings string[]

local SECTION_KEYS = {
    ["start of adventure"] = "settings",
    ["introduction"] = "introduction",
    ["hero selection"] = "heroselection",
    ["conclusion"] = "conclusion",
    ["defeat"] = "defeat",
}

--"3-6 (5 recommended)" -> 3, 6, 5; "4" -> 4, 4, nil.
local function ParseRange(value)
    local lo, hi = string.match(value, "^(%d+)%s*%-%s*(%d+)")
    if lo == nil then
        lo = string.match(value, "^(%d+)")
        hi = lo
    end
    local rec = string.match(value, "%((%d+)%s+[Rr]ecommended%)")
    return tonumber(lo), tonumber(hi), tonumber(rec)
end

--Parse a Start of Adventure document's text. Pure Lua apart from
--EncounterScript.ParseTrackDeclaration (used when loaded).
---@param text string
---@return AdventureStart
function AdventureRunner.ParseStart(text)
    ---@type AdventureStart
    local result = {
        heroesMin = 3, heroesMax = 6, heroesRecommended = 4,
        playersMin = 1, playersMax = 6,
        level = 1, slowStart = false, aiHeroes = true,
        tracks = {}, sections = {}, warnings = {},
    }
    local function Warn(lineIndex, fmt, ...)
        result.warnings[#result.warnings + 1] = string.format("line %d: ", lineIndex) .. string.format(fmt, ...)
    end
    local section = nil
    local lineIndex = 0
    for line in string.gmatch(tostring(text or "") .. "\n", "(.-)\r?\n") do
        lineIndex = lineIndex + 1
        local heading = string.match(line, "^#%s+(.-)%s*$")
        if heading ~= nil then
            section = SECTION_KEYS[string.lower(heading)]
            if section == nil then
                Warn(lineIndex, "'# %s' is not a Start of Adventure section; its text is ignored", heading)
            elseif section ~= "settings" then
                result.sections[section] = result.sections[section] or ""
            end
        elseif section == "settings" then
            local t = trim(line)
            local key, value = string.match(t, "^([%a ]-)%s*:%s*(.-)%s*$")
            key = key ~= nil and string.lower(trim(key)) or nil
            if t == "" then
                --blank
            elseif key == "title" then
                result.title = value ~= "" and value or nil
            elseif key == "heroes" then
                local lo, hi, rec = ParseRange(value)
                if lo == nil then
                    Warn(lineIndex, "'Heroes:' needs a range (write 'Heroes: 3-6 (5 recommended)'); ignored")
                else
                    result.heroesMin, result.heroesMax = math.max(1, lo), math.max(lo, hi or lo)
                    result.heroesRecommended = rec
                end
            elseif key == "players" then
                local lo, hi = ParseRange(value)
                if lo == nil then
                    Warn(lineIndex, "'Players:' needs a range (write 'Players: 1-5'); ignored")
                else
                    result.playersMin, result.playersMax = math.max(1, lo), math.max(lo, hi or lo)
                end
            elseif key == "hero level" then
                local n = tonumber(value)
                if n == nil or n < 1 then
                    Warn(lineIndex, "'Hero Level:' needs a level (write 'Hero Level: 1'); ignored")
                else
                    result.level = math.floor(n)
                end
            elseif key == "slow start" then
                result.slowStart = string.lower(value) == "on" or string.lower(value) == "yes"
            elseif key == "ai heroes" then
                result.aiHeroes = not (string.lower(value) == "off" or string.lower(value) == "no")
            elseif key == "consequence" then
                result.consequence = value
            elseif key == "begin" then
                local target = EncounterScript.ChapterLinkTarget(value)
                if target == nil then
                    Warn(lineIndex, "'Begin:' needs a chapter document (write 'Begin: [Into the Silver Wood]'); ignored")
                else
                    result.begin = target
                end
            elseif key == "track" then
                local decl = nil
                pcall(function() decl = EncounterScript.ParseTrackDeclaration(value) end)
                if decl == nil then
                    Warn(lineIndex, "'Track:' needs a name (write 'Track: Violet's Fate'); ignored")
                else
                    result.tracks[#result.tracks + 1] = decl
                end
            else
                Warn(lineIndex, "'%s' is not a Start of Adventure line; ignored", t)
            end
        elseif section ~= nil then
            local prev = result.sections[section]
            result.sections[section] = prev == "" and line or (prev .. "\n" .. line)
        end
    end
    for key, value in pairs(result.sections) do
        result.sections[key] = trim(value)
    end
    return result
end

--- finding the adventure's documents ---------------------------------------

local function IsMarkdown(doc)
    return type(doc) == "table" and doc.typeName == "MarkdownDocument"
end

local function DocText(doc)
    local text = ""
    pcall(function() text = doc:GetTextContent() or "" end)
    return text
end

--The game's Start of Adventure document: docid, doc (nil when there is none).
--With several, the lowest id wins (one adventure per game for now).
---@return string|nil, table|nil
function AdventureRunner.FindStartDocument()
    local best = nil
    for docid, doc in unhidden_pairs(dmhub.GetTable("documents") or {}) do
        if IsMarkdown(doc) and string.lower(trim(doc.description)) == START_DOC_NAME
            and (best == nil or docid < best) then
            best = docid
        end
    end
    if best == nil then
        return nil, nil
    end
    return best, dmhub.GetTable("documents")[best]
end

---@class AdventureInfo
---@field docid string the Start of Adventure document
---@field folder string|nil the journal folder holding it (and its chapters)
---@field start AdventureStart

--Load an adventure from its Start of Adventure document (default: the game's).
---@param startDocid string|nil
---@return AdventureInfo|nil
function AdventureRunner.LoadAdventure(startDocid)
    local doc = nil
    if startDocid ~= nil then
        doc = (dmhub.GetTable("documents") or {})[startDocid]
    else
        startDocid, doc = AdventureRunner.FindStartDocument()
    end
    if startDocid == nil or doc == nil then
        return nil
    end
    return { docid = startDocid, folder = doc.parentFolder, start = AdventureRunner.ParseStart(DocText(doc)) }
end

--A chapter document by name: one in the adventure's folder first, else
--wherever the journal's own link resolution finds it. Returns docid or nil.
---@param name string
---@param adventure AdventureInfo|nil
---@return string|nil
function AdventureRunner.FindChapterDocument(name, adventure)
    local key = string.lower(trim(name))
    local docsTable = dmhub.GetTable("documents") or {}
    local best = nil
    for docid, doc in unhidden_pairs(docsTable) do
        if IsMarkdown(doc) and string.lower(trim(doc.description)) == key
            and (adventure == nil or doc.parentFolder == adventure.folder)
            and (best == nil or docid < best) then
            best = docid
        end
    end
    if best ~= nil then
        return best
    end
    local found = EncounterMontage.ResolveScriptInclude(name, nil)
    return found ~= nil and found.id or nil
end

--The adventure's first chapter: its Begin: line, else the first document in
--its folder (by name) with a "# Chapter" heading. Returns docid or nil.
---@param adventure AdventureInfo
---@return string|nil
function AdventureRunner.FirstChapter(adventure)
    if adventure.start.begin ~= nil then
        return AdventureRunner.FindChapterDocument(adventure.start.begin, adventure)
    end
    local candidates = {}
    for docid, doc in unhidden_pairs(dmhub.GetTable("documents") or {}) do
        if IsMarkdown(doc) and doc.parentFolder == adventure.folder and docid ~= adventure.docid then
            candidates[#candidates + 1] = { docid = docid, name = string.lower(doc.description or "") }
        end
    end
    table.sort(candidates, function(a, b)
        if a.name ~= b.name then
            return a.name < b.name
        end
        return a.docid < b.docid
    end)
    for _, c in ipairs(candidates) do
        local script = EncounterMontage.LoadScript(c.docid, nil)
        if script ~= nil and script.parse.chapter ~= nil then
            return c.docid
        end
    end
    return nil
end

--A map by its name, or nil.
---@param name string
function AdventureRunner.FindMap(name)
    local key = string.lower(trim(name))
    for _, map in pairs(game.maps or {}) do
        if string.lower(trim(map.description)) == key then
            return map
        end
    end
    return nil
end

--- adventure state -------------------------------------------------------
--
--"adventurestate" (host-written):
--  { mode = "adventure", adventure = <Start of Adventure docid>,
--    chapter = <chapter docid>, test = true (an authoring test), at,
--    history = { { chapter, outcome, at }, ... } (the chapters won so far),
--    -- a real run only:
--    moduleid = <the adventure's module>,
--    seats = { { kind = "pregen"|"lobby", id, name, ai }, ... } (as chosen
--      on the titlescreen; ai is not acted on until Hero AI loads here) }

function AdventureRunner.GetState()
    local data = nil
    pcall(function() data = mod:GetDocumentSnapshot(STATE_DOC_ID).data end)
    return data or {}
end

local function WriteState(fn, description)
    local doc = mod:GetDocumentSnapshot(STATE_DOC_ID)
    doc:BeginChange()
    fn(doc.data)
    doc:CompleteChange(description, { undoable = false })
end

--Set while /adventuretest is between writing the chapter and parking the
--EotW test request, so the test's own checks already see the chapter.
AdventureRunner.starting = false

--Set while LeaveRun waits to leave the game.
AdventureRunner.leaving = false

--The chapter document being played, or nil. An authoring test's chapter
--counts only while that test exists (starting, pending or on the record),
--so an abandoned one never takes over the map's own script.
---@return string|nil
function AdventureRunner.ActiveChapter()
    local state = AdventureRunner.GetState()
    if type(state.chapter) ~= "string" then
        return nil
    end
    if state.test ~= true then
        return state.chapter
    end
    if AdventureRunner.starting or rawget(_G, "EotwPendingTest") ~= nil then
        return state.chapter
    end
    local eotw = rawget(_G, "EncounterOfTheWeekGame")
    if eotw ~= nil and eotw.GetTest() ~= nil then
        return state.chapter
    end
    local at = tonumber(state.at) or 0
    if dmhub.serverTime - at < TEST_START_GRACE_SECONDS then
        return state.chapter
    end
    return nil
end

--True in a real adventure game (not an authoring test) once its run has
--begun (BeginRun).
---@return boolean
function AdventureRunner.IsRun()
    local state = AdventureRunner.GetState()
    return state.mode == "adventure" and state.test ~= true and type(state.chapter) == "string"
end

--Called by EncounterMontage.FindMapScript on a freshly parsed chapter.
--  * The adventure's first chapter opens with the adventure's Introduction,
--    read before the chapter's own first beat.
--  * The last chapter (no Next:) ends with the adventure's own Conclusion and
--    Defeat after the chapter's.
--Changes only this parse.
function AdventureRunner.DecorateChapterScript(script)
    local chapter = script.parse ~= nil and script.parse.chapter or nil
    if chapter == nil then
        return
    end
    local adventure = AdventureRunner.LoadAdventure(AdventureRunner.GetState().adventure)
    if adventure == nil then
        return
    end

    local intro = adventure.start.sections["introduction"]
    local first = script.parse.beats ~= nil and script.parse.beats[1] or nil
    if intro ~= nil and intro ~= "" and first ~= nil and (first.kind == "montage" or first.kind == "narrative")
        and script.docid ~= nil and AdventureRunner.FirstChapter(adventure) == script.docid then
        first.intro = (first.intro == nil or first.intro == "") and intro or (intro .. "\n\n" .. first.intro)
    end

    if chapter.next ~= nil then
        return
    end
    script.parse.story = script.parse.story or {}
    for _, key in ipairs({ "conclusion", "defeat" }) do
        local extra = adventure.start.sections[key]
        local own = script.parse.story[key]
        if extra ~= nil and extra ~= "" then
            if own == nil then
                script.parse.story[key] = { kind = "story", key = key, title = key == "conclusion" and "Conclusion" or "Defeat", text = extra, line = 0 }
            elseif own.storyBlocks == nil then
                local merged = {}
                for k, v in pairs(own) do
                    merged[k] = v
                end
                merged.text = (own.text or "") == "" and extra or (own.text .. "\n\n" .. extra)
                script.parse.story[key] = merged
            else
                --"If ...:" blocks in the chapter's own text: leave them as they are.
                printf("Adventure: chapter %s has conditional %s text; the adventure's is not added", tostring(script.docid), key)
            end
        end
    end
end

--- going on to the next chapter ---------------------------------------------

--The chapter that follows the active one (its Next: line): docid, its parsed
--script and its map (nil = the same map), or nil when it is the last one or
--cannot be found (said in the log).
---@return string|nil, table|nil, table|nil
function AdventureRunner.NextChapter()
    local state = AdventureRunner.GetState()
    local current = AdventureRunner.ActiveChapter()
    if current == nil then
        return nil, nil, nil
    end
    local script = EncounterMontage.LoadScript(current, nil)
    local chapter = script ~= nil and script.parse.chapter or nil
    if chapter == nil or chapter.next == nil then
        return nil, nil, nil
    end
    local adventure = AdventureRunner.LoadAdventure(state.adventure)
    local docid = AdventureRunner.FindChapterDocument(chapter.next, adventure)
    local nextScript = docid ~= nil and EncounterMontage.LoadScript(docid, nil) or nil
    if docid == nil or nextScript == nil or nextScript.parse.chapter == nil then
        printf("Adventure: the next chapter '%s' is not a chapter document in this game", tostring(chapter.next))
        return nil, nil, nil
    end
    local map = nil
    if nextScript.parse.chapter.map ~= nil then
        map = AdventureRunner.FindMap(nextScript.parse.chapter.map)
        if map == nil then
            printf("Adventure: chapter '%s' plays on '%s', which is not a map in this game", tostring(chapter.next), nextScript.parse.chapter.map)
            return nil, nil, nil
        end
    end
    return docid, nextScript, map
end

--The chapter's name for buttons: its "# Chapter: <title>", else its document's.
local function ChapterLabel(script)
    local title = script.parse.chapter ~= nil and script.parse.chapter.title or nil
    if title == nil or title == "" then
        title = script.doc ~= nil and script.doc.description or "?"
    end
    return title
end

--The story screen's "Continue to <chapter>" choice after a won chapter
--(EncounterOfTheWeek.lua UpdateEncounterConclusion), or nil when the chapter
--is the adventure's last. In a real run only the host chooses, for the
--party. The party waits on the screen while the next chapter is set up;
--ContinueChapterOnMap closes it.
function AdventureRunner.NextChapterChoice()
    local state = AdventureRunner.GetState()
    if state.test ~= true and not (AdventureRunner.IsRun() and dmhub.isDMOrPlayerHost) then
        return nil
    end
    local docid, script = AdventureRunner.NextChapter()
    if docid == nil or script == nil then
        return nil
    end
    local label = ChapterLabel(script)
    local chosen = false
    return {
        text = UIText.T("encounter.series_next.button", { part = label }),
        busyText = UIText.T("encounter.series_next.waiting_button"),
        storyText = UIText.T("encounter.series_next.no_story", { part = label }),
        stay = true,
        onChoose = function()
            if chosen then
                return
            end
            chosen = true
            AdventureRunner.Continue()
        end,
    }
end

--Where the party lands on the next chapter's map before it is placed there:
--the first hero start tile of the chapter's [[encounter]], as
--{x, y, floor = floor index}. nil when the encounter has none (a painted Start
--zone cannot be read off a map this client has not loaded).
---@param script table the chapter's parsed script (EncounterMontage.LoadScript)
---@param map table|nil the chapter's map
---@return {x: number, y: number, floor: integer}|nil
function AdventureRunner.ArrivalPoint(script, map)
    if map == nil or script.doc == nil then
        return nil
    end
    local result = nil
    pcall(function()
        local annotation = script.doc.annotations ~= nil and script.doc.annotations["encounter"] or nil
        local encounter = annotation ~= nil and annotation.encounter or nil
        local locs = encounter ~= nil and rawget(encounter, "heroStartLocs") or nil
        local loc = type(locs) == "table" and locs[1] or nil
        if loc == nil then
            return
        end
        local floorIndex = tonumber(map.groundLevel) or 0
        for i, floor in ipairs(map.floors or {}) do
            if floor.floorid == loc.floor then
                floorIndex = i - 1
            end
        end
        result = { x = loc.x, y = loc.y, floor = floorIndex }
    end)
    return result
end

--Go on from the won chapter to the next one, on its map: an authoring test,
--or (the host of) a real run.
function AdventureRunner.Continue()
    local testing = AdventureRunner.GetState().test == true
    local docid, script, map = AdventureRunner.NextChapter()
    if docid == nil or script == nil then
        printf("Adventure: no next chapter to go on to")
        return
    end
    local from = AdventureRunner.ActiveChapter()
    local arrival = AdventureRunner.ArrivalPoint(script, map)
    printf("Adventure: going on to chapter '%s'", ChapterLabel(script))
    dmhub.Coroutine(function()
        local ok, err = pcall(EncounterOfTheWeekGame.ContinueChapterOnMap, map, function()
            WriteState(function(data)
                data.history = data.history or {}
                data.history[#data.history + 1] = { chapter = from, outcome = "victory", at = dmhub.serverTime }
                data.chapter = docid
                data.at = dmhub.serverTime
            end, "Adventure: next chapter")
        end, arrival)
        if not ok then
            printf("Adventure: could not go on to the next chapter: %s", tostring(err))
            if testing then
                EncounterOfTheWeekGame.EndTest()
            end
        end
    end)
end

--- a real run ----------------------------------------------------------------

--Host, inside the arrival setup's coroutine (EncounterOfTheWeekGame.
--SetupOnArrival), once the adventure's module is installed: start the run at
--the adventure's first chapter and make sure this client is on its map.
--A resumed run keeps the chapter it is on. Returns false (logged) when the
--game holds no adventure to run.
---@param args {moduleid: string, seats: table[]|nil}
---@return boolean
function AdventureRunner.BeginRun(args)
    if AdventureRunner.IsRun() then
        printf("Adventure: resuming at chapter %s", tostring(AdventureRunner.GetState().chapter))
        return true
    end

    --the module's documents can land a beat after its maps.
    local adventure = nil
    for _ = 1, 100 do
        adventure = AdventureRunner.LoadAdventure(nil)
        if adventure ~= nil or mod.unloaded then
            break
        end
        coroutine.yield(0.1)
    end
    if adventure == nil then
        printf("Adventure: no Start of Adventure document arrived with %s", tostring(args.moduleid))
        return false
    end
    for _, w in ipairs(adventure.start.warnings) do
        printf("Adventure: Start of Adventure %s", w)
    end
    local chapterDocid = AdventureRunner.FirstChapter(adventure)
    local script = chapterDocid ~= nil and EncounterMontage.LoadScript(chapterDocid, nil) or nil
    if chapterDocid == nil or script == nil or script.parse.chapter == nil then
        printf("Adventure: %s has no first chapter to begin with", tostring(args.moduleid))
        return false
    end

    WriteState(function(data)
        data.mode = "adventure"
        data.adventure = adventure.docid
        data.chapter = chapterDocid
        data.moduleid = args.moduleid
        data.seats = args.seats
        data.history = nil
        data.test = nil
        data.at = dmhub.serverTime
    end, "Adventure: begun")
    printf("Adventure: begun at chapter '%s'", ChapterLabel(script))

    --the arrival key normally lands the host on this map already.
    local map = script.parse.chapter.map ~= nil and AdventureRunner.FindMap(script.parse.chapter.map) or nil
    if map ~= nil and map.id ~= game.currentMapId then
        printf("Adventure: travelling to the first chapter's map '%s'", tostring(map.description))
        map:Travel()
        local waited = 0
        while game.currentMapId ~= map.id and waited < 60 and not mod.unloaded do
            coroutine.yield(0.05)
            waited = waited + 0.05
        end
        coroutine.yield(0.2)
    end
    return true
end

--Leave the adventure game for the titlescreen. The run stays in the game,
--so it can be gone back into from the campaigns list.
function AdventureRunner.LeaveRun()
    if AdventureRunner.leaving then
        return
    end
    AdventureRunner.leaving = true
    --a beat for the host's end-of-chapter writes to go out.
    dmhub.Schedule(1.5, function()
        AdventureRunner.leaving = false
        dmhub.LeaveGame()
    end)
end

--- the authoring test ------------------------------------------------------

--End of an EotW authoring test (EncounterOfTheWeek.lua TestTeardown): the
--test's chapter stops playing.
function AdventureRunner.OnTestEnded()
    local state = AdventureRunner.GetState()
    if state.test == true and state.chapter ~= nil then
        WriteState(function(data)
            data.chapter = nil
            data.test = nil
            data.history = nil
        end, "Adventure test: ended")
        printf("Adventure test: ended")
    end
end

--Play an adventure's first chapter as its players will, in an authoring
--game: options = { heroes = { charid, ... } } (default: the first 4 pregens
--the EotW test picker offers), chapter = docid (default: the first chapter).
--Moves to the chapter's map, then starts an EotW authoring test there.
--Calls options.done(ok, message) when it has started or failed.
function AdventureRunner.StartTest(options)
    options = options or {}
    local function Done(ok, message)
        printf("Adventure test: %s", message)
        if options.done ~= nil then
            options.done(ok, message)
        end
    end
    local adventure = AdventureRunner.LoadAdventure(nil)
    if adventure == nil then
        Done(false, "this game has no Start of Adventure document")
        return
    end
    for _, w in ipairs(adventure.start.warnings) do
        printf("Adventure: Start of Adventure %s", w)
    end
    local chapterDocid = options.chapter or AdventureRunner.FirstChapter(adventure)
    if chapterDocid == nil then
        Done(false, "the adventure has no chapter to begin with (add a Begin: line, or a '# Chapter' document in its folder)")
        return
    end
    local script = EncounterMontage.LoadScript(chapterDocid, nil)
    if script == nil or script.parse.chapter == nil then
        Done(false, string.format("%s has no '# Chapter' heading", tostring(chapterDocid)))
        return
    end
    for _, w in ipairs(script.parse.warnings or {}) do
        printf("Adventure: chapter %s: %s", tostring(script.doc.description), tostring(w))
    end

    local heroes = options.heroes
    if heroes == nil then
        heroes = {}
        for _, c in ipairs(EncounterOfTheWeekGame.TestCandidates()) do
            if c.pregen and #heroes < 4 then
                heroes[#heroes + 1] = c.charid
            end
        end
    end
    if #heroes == 0 then
        Done(false, "no heroes to play with")
        return
    end

    local map = nil
    if script.parse.chapter.map ~= nil then
        map = AdventureRunner.FindMap(script.parse.chapter.map)
        if map == nil then
            Done(false, string.format("chapter %s plays on '%s', which is not a map in this game", tostring(script.doc.description), script.parse.chapter.map))
            return
        end
    end

    dmhub.Coroutine(function()
        if map ~= nil and game.currentMapId ~= map.id then
            game.ChangeMap(map)
            for _ = 1, 150 do
                if mod.unloaded then
                    return
                end
                local progress = dmhub.gameLoadingProgress
                if game.currentMapId == map.id and game.currentMap ~= nil and (progress == nil or progress >= 1) then
                    break
                end
                coroutine.yield(0.2)
            end
            coroutine.yield(1)
            if game.currentMapId ~= map.id then
                Done(false, string.format("could not move to the map '%s'", tostring(map.description)))
                return
            end
        end

        WriteState(function(data)
            data.mode = "adventure"
            data.adventure = adventure.docid
            data.chapter = chapterDocid
            data.history = nil
            data.test = true
            data.at = dmhub.serverTime
        end, "Adventure test: starting")

        AdventureRunner.starting = true
        local ok, started, reason = pcall(EncounterOfTheWeekGame.StartTest, { mode = "start", heroes = heroes })
        AdventureRunner.starting = false
        if not ok or not started then
            WriteState(function(data)
                data.chapter = nil
                data.test = nil
            end, "Adventure test: could not start")
            Done(false, string.format("could not start: %s", tostring(ok and reason or started)))
            return
        end
        Done(true, string.format("starting chapter '%s' on %s with %d heroes", tostring(script.doc.description),
            tostring(game.currentMap and game.currentMap.description), #heroes))
    end)
end

--/adventuretest [n]: test the game's adventure from its first chapter with
--the first n pregens (default 4). /adventuretest end: end the test.
Commands.adventuretest = function(str)
    local arg = trim(str)
    if string.lower(arg) == "end" then
        EncounterOfTheWeekGame.EndTest()
        return
    end
    local n = tonumber(arg)
    local options = {}
    if n ~= nil then
        options.heroes = {}
        for _, c in ipairs(EncounterOfTheWeekGame.TestCandidates()) do
            if c.pregen and #options.heroes < n then
                options.heroes[#options.heroes + 1] = c.charid
            end
        end
    end
    AdventureRunner.StartTest(options)
end

--/adventurecheck: parse the game's adventure and its chapters, printing what
--each says and every warning.
Commands.adventurecheck = function(str)
    local adventure = AdventureRunner.LoadAdventure(nil)
    if adventure == nil then
        print("Adventure: this game has no Start of Adventure document")
        return
    end
    local s = adventure.start
    printf("Adventure: %s; heroes %d-%d (%s recommended), players %d-%d, level %d, slow start %s, AI heroes %s, begin %s",
        tostring(s.title), s.heroesMin, s.heroesMax, tostring(s.heroesRecommended), s.playersMin, s.playersMax,
        s.level, tostring(s.slowStart), tostring(s.aiHeroes), tostring(s.begin))
    for key, text in pairs(s.sections) do
        printf("Adventure: # %s (%d characters)", key, #text)
    end
    for _, w in ipairs(s.warnings) do
        printf("Adventure: WARNING %s", w)
    end
    local docid = AdventureRunner.FirstChapter(adventure)
    local seen = {}
    while docid ~= nil and not seen[docid] do
        seen[docid] = true
        local script = EncounterMontage.LoadScript(docid, nil)
        local chapter = script ~= nil and script.parse.chapter or nil
        if chapter == nil then
            printf("Adventure: %s is not a chapter", tostring(docid))
            break
        end
        ---@cast script -nil
        local map = chapter.map ~= nil and AdventureRunner.FindMap(chapter.map) or nil
        printf("Adventure: chapter '%s' (%s): map %s%s, start %s, slow start %s, next %s, %d beats",
            tostring(script.doc.description), tostring(chapter.title), tostring(chapter.map),
            (chapter.map ~= nil and map == nil) and " (NOT FOUND)" or "", tostring(chapter.start),
            tostring(chapter.slowStart), tostring(chapter.next), #script.parse.beats)
        for _, w in ipairs(script.parse.warnings or {}) do
            printf("Adventure:   WARNING %s", tostring(w))
        end
        docid = chapter.next ~= nil and AdventureRunner.FindChapterDocument(chapter.next, adventure) or nil
    end
end
