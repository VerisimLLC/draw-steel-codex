local mod = dmhub.GetModLoading()

--The Encounter of the Week authoring test, the parts a Director touches: the
--Game menu rows that start, resume and end a test, the hero picker they
--open, the title-bar item (what is being tested, and End Test) shown for
--the length of a test, and the /eotwtest chat command. The machinery (player-host mode, placing the
--heroes, the clean-up) is EncounterOfTheWeekGame's, in EncounterOfTheWeek.lua
--under "the authoring test".
--Design/plan doc: EncounterOfTheWeek/EncounterOfTheWeek.md ("The authoring test").

EncounterTest = {}

local T = UIText.T
local TP = UIText.Plural

--The last party picked, so the next test opens with it already chosen.
--Machine-local: a per-author convenience, not game state.
setting{
    id = "eotw:testheroes",
    description = "Heroes last chosen for an Encounter of the Week test",
    default = "",
    storage = "preference",
}

--An Encounter of the Week party is 4-6 heroes; a test allows fewer (a quick
--check needs only one) but not more.
local MAX_TEST_HEROES = 6

local function ModeName(modeid)
    for _, m in ipairs(EncounterOfTheWeekGame.TEST_MODES) do
        if m.id == modeid then
            return m.name
        end
    end
    --a narrative section start: its name, from the script now playing.
    if EncounterOfTheWeekGame.ParseSectionTestMode(modeid) ~= nil then
        local name = nil
        pcall(function()
            for _, option in ipairs(EncounterOfTheWeekGame.NarrativeSectionTestModes(EncounterMontage.FindMapScript())) do
                if option.id == modeid then
                    name = option.text
                end
            end
        end)
        if name ~= nil then
            return name
        end
    end
    return tostring(modeid)
end

local function RememberedHeroes()
    local result = {}
    local text = dmhub.GetSettingValue("eotw:testheroes")
    if type(text) == "string" then
        for charid in string.gmatch(text, "[^,]+") do
            result[charid] = true
        end
    end
    return result
end

local function RememberHeroes(charids)
    dmhub.SetSettingValue("eotw:testheroes", table.concat(charids, ","))
end

--The parts of the current map a test of this mode can play. On a series map
--each part is its own script, so a mode (e.g. Montage) may exist in Part 2
--and not in Part 1. A plain map counts as part 1. Returns the part numbers
--(empty when none can) and, when empty, the reason.
--- @param modeid string
--- @return integer[], string|nil
local function TestableParts(modeid)
    local parts = EncounterOfTheWeekGame.SeriesParts()
    if #parts == 0 then
        local ok, reason = EncounterOfTheWeekGame.CanStartTest(modeid)
        if ok then
            return { 1 }, nil
        end
        return {}, reason
    end
    local result = {}
    local reason = nil
    for _, p in ipairs(parts) do
        local ok, why = EncounterOfTheWeekGame.CanStartTest(modeid, p.number)
        if ok then
            result[#result + 1] = p.number
        elseif reason == nil then
            reason = why
        end
    end
    return result, reason
end

--The script one part plays: that part's own on a series map, else the map's.
local function PartScript(part)
    local result = nil
    pcall(function()
        local found = EncounterMontage.ScriptForMap(game.currentMapId)
        for _, script in ipairs(found.parts or {}) do
            if script.parse.part ~= nil and script.parse.part.number == part then
                result = script
            end
        end
        if result == nil then
            result = EncounterMontage.FindMapScript()
        end
    end)
    return result
end

--The "Start at" choices for one part: the test modes whose beat its script has.
--The story tracks a part's script declares ({name, key, hidden}); empty when
--it declares none.
local function PartTracks(part)
    local script = PartScript(part)
    return (script ~= nil and script.parse ~= nil and script.parse.tracks) or {}
end

local STORY_OUTCOMES = {
    { id = "none", text = "Not recorded" },
    { id = "total", text = "Total success" },
    { id = "partial", text = "Partial success" },
    { id = "failure", text = "Failure" },
}

--The fixed modes the part's script can start at, then one choice per
--narrative section, so the author can test any section without playing up to it.
--- @param part integer
--- @return {id: string, text: string}[]
local function ModeOptionsForPart(part)
    local options = {}
    for _, m in ipairs(EncounterOfTheWeekGame.TEST_MODES) do
        if EncounterOfTheWeekGame.CanStartTest(m.id, part) then
            options[#options + 1] = { id = m.id, text = m.name }
        end
    end
    --no fixed mode means this part can't be tested at all (no script, not the Director),
    --so its sections can't either.
    if #options > 0 then
        for _, option in ipairs(EncounterOfTheWeekGame.NarrativeSectionTestModes(PartScript(part))) do
            options[#options + 1] = option
        end
    end
    return options
end

--- the hero picker ---------------------------------------------------------

--Open the picker for a test of this mode ("start", "montage" or "combat").
--The mode can still be changed in the dialog, including to a narrative section.
function EncounterTest.ShowDialog(modeid)
    local testable, reason = TestableParts(modeid)
    if #testable == 0 then
        printf("EotW test: %s", tostring(reason))
        return
    end

    local gamehud = GameHud.instance
    --false (not nil) until the hud is built.
    if not gamehud then
        return
    end

    local candidates = EncounterOfTheWeekGame.TestCandidates()
    local remembered = RememberedHeroes()
    local chosen = {}
    local count = 0
    for _, c in ipairs(candidates) do
        if remembered[c.charid] and count < MAX_TEST_HEROES then
            chosen[c.charid] = true
            count = count + 1
        end
    end

    local chosenMode = modeid
    --a series map: which part to play (each part is its own script). Opens on
    --the first part that has the mode asked for.
    local seriesParts = EncounterOfTheWeekGame.SeriesParts()
    local chosenPart = testable[1]
    --test the encounter's Challenge Mode instead of its normal one.
    local chosenChallenge = false
    --Casual Mode; ignored when Challenge Mode is ticked too.
    local chosenCasual = false
    --the Start at choices for chosenPart; rebuilt when the part changes.
    local partModes = ModeOptionsForPart(chosenPart)
    local statusLabel
    local startButton

    --A series' Story so far (Part 2 and later): what the earlier parts left,
    --as a real party would carry it from the City. Kept across part changes:
    --earlier[k] = { outcome = "none"|"total"|"partial"|"failure", score, rounds, retreats },
    --trackValues[track key] = value.
    local earlier = {}
    local trackValues = {}
    local storyPanel = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
    }

    --The story the test starts from, in the City's shape, or nil for Part 1.
    local function ChosenStory()
        if chosenPart <= 1 then
            return nil
        end
        local story = { parts = {}, tracks = {} }
        for k = 1, chosenPart - 1 do
            local e = earlier[k] or {}
            if e.outcome ~= nil and e.outcome ~= "none" then
                story.parts[k] = { outcome = e.outcome, score = tonumber(e.score) or 0, rounds = tonumber(e.rounds), retreats = tonumber(e.retreats) or 0 }
            else
                story.parts[k] = "not recorded"
            end
        end
        for _, decl in ipairs(PartTracks(chosenPart)) do
            story.tracks[decl.name] = tonumber(trackValues[decl.key]) or 0
        end
        return story
    end

    local function SmallInput(text, placeholder, onChange)
        return gui.Input{
            classes = { "sizeS", "bordered" },
            width = 60,
            height = 26,
            valign = "center",
            lmargin = 6,
            characterLimit = 8,
            placeholderText = placeholder,
            text = text or "",
            change = function(element)
                onChange(element.text)
            end,
        }
    end

    local function SmallLabel(text, width)
        return gui.Label{
            classes = { "sizeS" },
            width = width or "auto",
            height = "auto",
            valign = "center",
            lmargin = 6,
            text = text,
        }
    end

    local function RebuildStory()
        local children = {}
        if chosenPart > 1 then
            children[#children + 1] = gui.Label{
                classes = { "sizeS", "bold" },
                width = "100%",
                height = "auto",
                tmargin = 12,
                text = "Story so far",
            }
            children[#children + 1] = gui.Label{
                classes = { "sizeXs", "fgMuted" },
                width = "100%",
                height = "auto",
                textWrap = true,
                bmargin = 4,
                text = "What the earlier parts left, as a real party would bring it. Score is per hero.",
            }
            for k = 1, chosenPart - 1 do
                local part = k
                earlier[part] = earlier[part] or { outcome = "none" }
                local e = earlier[part]
                children[#children + 1] = gui.Panel{
                    width = "100%",
                    height = 30,
                    flow = "horizontal",
                    SmallLabel(string.format("Part %d", part), 60),
                    gui.Dropdown{
                        classes = { "sizeS" },
                        width = 160,
                        height = 26,
                        valign = "center",
                        options = STORY_OUTCOMES,
                        idChosen = e.outcome,
                        change = function(element)
                            ---@cast element Dropdown
                            e.outcome = element.idChosen --[[@as string]]
                        end,
                    },
                    SmallLabel("score"),
                    SmallInput(e.score ~= nil and tostring(e.score) or "", "0", function(text) e.score = tonumber(text) end),
                    SmallLabel("won in round"),
                    SmallInput(e.rounds ~= nil and tostring(e.rounds) or "", "-", function(text) e.rounds = tonumber(text) end),
                }
                --its own line: the row above already fills the dialog's width.
                children[#children + 1] = gui.Panel{
                    width = "100%",
                    height = 30,
                    flow = "horizontal",
                    SmallLabel("", 60),
                    SmallLabel("monsters that retreated"),
                    SmallInput(e.retreats ~= nil and tostring(e.retreats) or "", "0", function(text) e.retreats = tonumber(text) end),
                }
            end
            for _, decl in ipairs(PartTracks(chosenPart)) do
                local key = decl.key
                children[#children + 1] = gui.Panel{
                    width = "100%",
                    height = 30,
                    flow = "horizontal",
                    SmallLabel(string.format("%s%s", decl.name, cond(decl.hidden, " (hidden)", ""))),
                    SmallInput(trackValues[key] ~= nil and tostring(trackValues[key]) or "", "0", function(text) trackValues[key] = tonumber(text) end),
                }
            end
        end
        storyPanel.children = children
    end

    local function ChosenList()
        local list = {}
        for _, c in ipairs(candidates) do
            if chosen[c.charid] then
                list[#list + 1] = c.charid
            end
        end
        return list
    end

    local function Refresh()
        if statusLabel == nil or startButton == nil then
            return
        end
        local n = #ChosenList()
        local text
        if #partModes == 0 then
            --cannot happen from the menu, but a part may have no script beats.
            local _, why = EncounterOfTheWeekGame.CanStartTest(chosenMode, chosenPart)
            statusLabel.text = T("author.test.picker.part_untestable", { part = chosenPart, reason = tostring(why) })
            startButton:SetClass("disabled", true)
            return
        elseif n == 0 then
            text = T("author.test.picker.status_none")
        elseif n > MAX_TEST_HEROES then
            text = T("author.test.picker.status_too_many", { count = n, max = MAX_TEST_HEROES })
        elseif n < 4 then
            text = TP("author.test.picker.status_few", n)
        else
            text = T("author.test.picker.status_ok", { count = n })
        end
        statusLabel.text = text
        startButton:SetClass("disabled", n == 0 or n > MAX_TEST_HEROES)
    end

    local rows = {}
    if #candidates == 0 then
        rows[1] = gui.Label{
            classes = { "sizeS", "fgMuted" },
            width = "100%",
            height = "auto",
            textWrap = true,
            vmargin = 12,
            text = T("author.test.picker.no_heroes"),
        }
    end
    local lastGroup = nil
    for _, c in ipairs(candidates) do
        local candidate = c
        if candidate.pregen ~= lastGroup then
            lastGroup = candidate.pregen
            rows[#rows + 1] = gui.Label{
                classes = { "sizeXs", "fgMuted", "bold" },
                width = "100%",
                height = "auto",
                tmargin = cond(#rows == 0, 0, 10),
                bmargin = 2,
                uppercase = true,
                text = cond(candidate.pregen, T("author.test.picker.group_pregens"), T("author.test.picker.group_other")),
            }
        end
        rows[#rows + 1] = gui.Panel{
            width = "100%",
            height = 44,
            flow = "horizontal",
            vmargin = 2,
            gui.CreateTokenImage(candidate.token, {
                width = 40,
                height = 40,
                valign = "center",
                rmargin = 8,
            }),
            gui.Check{
                classes = { "sizeS" },
                width = "100%-60",
                height = 26,
                valign = "center",
                text = candidate.name,
                value = chosen[candidate.charid] == true,
                change = function(element)
                    chosen[candidate.charid] = element.value == true or nil
                    Refresh()
                end,
            },
        }
    end

    local heroesOnMap = EncounterOfTheWeekGame.HeroesOnMap()
    local partOptions = {}
    for _, p in ipairs(seriesParts) do
        local text = T("author.test.picker.part_option", { number = p.number })
        if p.title ~= nil then
            text = T("author.test.picker.part_option_titled", { number = p.number, title = p.title })
        end
        partOptions[#partOptions + 1] = { id = tostring(p.number), text = text }
    end
    local modeDropdown = gui.Dropdown{
        classes = { "sizeS" },
        width = 200,
        height = 26,
        valign = "center",
        options = partModes,
        idChosen = chosenMode,
        change = function(element)
            ---@cast element Dropdown
            chosenMode = element.idChosen --[[@as string]]
        end,
    }

    --The part changed: offer only its modes, keeping the chosen one when it
    --has it, else its first.
    local function PartChanged()
        partModes = ModeOptionsForPart(chosenPart)
        local keep = false
        for _, o in ipairs(partModes) do
            if o.id == chosenMode then
                keep = true
            end
        end
        if not keep and #partModes > 0 then
            chosenMode = partModes[1].id
        end
        modeDropdown.options = partModes
        modeDropdown.idChosen = chosenMode
        RebuildStory()
        Refresh()
    end

    statusLabel = gui.Label{
        classes = { "sizeS" },
        width = "100%",
        height = "auto",
        tmargin = 10,
        textWrap = true,
        text = "",
    }

    startButton = gui.Button{
        classes = { "sizeL", "selected" },
        width = "100%",
        halign = "center",
        tmargin = 12,
        text = T("author.test.picker.start_button"),
        click = function(element)
            if element:HasClass("disabled") then
                return
            end
            local list = ChosenList()
            RememberHeroes(list)
            gamehud:CloseModal()
            local started, why = EncounterOfTheWeekGame.StartTest{ mode = chosenMode, heroes = list, part = chosenPart, story = ChosenStory(), challenge = chosenChallenge, casual = chosenCasual }
            if not started then
                printf("EotW test: %s", tostring(why))
            end
        end,
    }

    local dialog = gui.Panel{
        width = "100%",
        height = "100%",
        flow = "none",
        bgimage = "panels/square.png",
        bgcolor = "#000000c0",
        styles = ThemeEngine.GetStyles(),

        captureEscape = true,
        escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
        escape = function(element)
            gamehud:CloseModal()
        end,

        gui.Panel{
            classes = { "framedPanel" },
            width = 560,
            height = "auto",
            halign = "center",
            valign = "center",
            flow = "vertical",
            pad = 20,
            borderBox = true,

            gui.Label{
                classes = { "sizeXl", "bold" },
                width = "100%",
                height = "auto",
                text = T("author.test.picker.title"),
            },
            gui.Label{
                classes = { "sizeS", "fgMuted" },
                width = "100%",
                height = "auto",
                tmargin = 2,
                text = tostring(game.currentMap ~= nil and game.currentMap.description or ""),
            },
            gui.Label{
                classes = { "sizeS" },
                width = "100%",
                height = "auto",
                tmargin = 10,
                textWrap = true,
                text = T("author.test.picker.intro"),
            },
            gui.Panel{
                width = "100%",
                height = 30,
                flow = "horizontal",
                tmargin = 12,
                gui.Label{
                    classes = { "sizeS", "bold" },
                    width = "auto",
                    height = "auto",
                    valign = "center",
                    rmargin = 8,
                    text = T("author.test.picker.start_at"),
                },
                modeDropdown,
            },
            --only on a series map: the part to play.
            gui.Panel{
                classes = { cond(#partOptions == 0, "collapsed", nil) },
                width = "100%",
                height = 30,
                flow = "horizontal",
                tmargin = 6,
                gui.Label{
                    classes = { "sizeS", "bold" },
                    width = "auto",
                    height = "auto",
                    valign = "center",
                    rmargin = 8,
                    text = T("author.test.picker.part"),
                },
                gui.Dropdown{
                    classes = { "sizeS" },
                    width = 320,
                    height = 26,
                    valign = "center",
                    options = partOptions,
                    idChosen = tostring(chosenPart),
                    change = function(element)
                        ---@cast element Dropdown
                        chosenPart = tonumber(element.idChosen) or 1
                        PartChanged()
                    end,
                },
            },
            --only for Part 2 and later of a series.
            storyPanel,
            gui.Check{
                classes = { "sizeS" },
                width = "100%",
                height = 26,
                tmargin = 6,
                text = T("author.test.picker.challenge"),
                value = false,
                linger = gui.Tooltip(T("author.test.picker.challenge_tooltip")),
                change = function(element)
                    chosenChallenge = element.value == true
                end,
            },
            gui.Check{
                classes = { "sizeS" },
                width = "100%",
                height = 26,
                text = T("author.test.picker.casual"),
                value = false,
                linger = gui.Tooltip(T("author.test.picker.casual_tooltip")),
                change = function(element)
                    chosenCasual = element.value == true
                end,
            },
            gui.Label{
                classes = { "sizeS", "bold" },
                width = "100%",
                height = "auto",
                tmargin = 12,
                bmargin = 4,
                text = T("author.test.picker.heroes_heading"),
            },
            gui.Panel{
                width = "100%",
                height = "auto",
                maxHeight = 360,
                vscroll = true,
                flow = "vertical",
                children = rows,
            },
            gui.Label{
                classes = { "sizeXs", "fgMuted", cond(#heroesOnMap == 0, "collapsed", nil) },
                width = "100%",
                height = "auto",
                tmargin = 8,
                textWrap = true,
                text = T("author.test.picker.already_on_map", { heroes = table.concat(heroesOnMap, ", ") }),
            },
            statusLabel,
            startButton,
            gui.Button{
                classes = { "sizeS" },
                width = "100%",
                height = 30,
                halign = "center",
                tmargin = 6,
                text = T("author.test.picker.cancel_button"),
                click = function(element)
                    gamehud:CloseModal()
                end,
            },
        },
    }

    RebuildStory()
    Refresh()
    gamehud:ShowModal(dialog)
end

--- the title-bar item ------------------------------------------------------
--What is being tested and the way out, as an item in the title bar's
--status area (the EotW interface's titlebarPanels hook, so it is there
--exactly while the tester sees the EotW interface and never covers the
--initiative bar or the stage). After an app restart mid-test this client is
--a Director again with no EotW interface; the Game menu's Resume / End rows
--cover that.

local function TestOwnedHere()
    local test = EncounterOfTheWeekGame.GetTest()
    if test == nil or test.by ~= dmhub.loginUserid then
        return nil
    end
    return test
end

--The title-bar item: "Encounter Test: Combat" and END TEST.
function EncounterTest.CreateTitlebarItem()
    local titleLabel = gui.Label{
        classes = { "sizeXs", "bold" },
        width = "auto",
        height = "auto",
        valign = "center",
        rmargin = 10,
        uppercase = true,
        text = T("author.test.titlebar.title_initial"),
    }
    local endButton = gui.Button{
        classes = { "sizeXs", "selected" },
        width = 90,
        height = 22,
        valign = "center",
        text = T("author.test.titlebar.end_button"),
        click = function(element)
            element.text = T("author.test.titlebar.ending_button")
            element:SetClass("disabled", true)
            EncounterOfTheWeekGame.EndTest()
        end,
    }

    local function Refresh()
        local test = TestOwnedHere()
        if test == nil then
            return
        end
        local text = T("author.test.titlebar.title", { mode = ModeName(test.mode) })
        if test.phase == "ending" then
            text = T("author.test.titlebar.title_ending", { mode = ModeName(test.mode) })
        end
        titleLabel.text = text
        endButton:SetClass("collapsed", test.phase ~= "running")
    end

    return gui.Panel{
        styles = ThemeEngine.GetStyles(),
        width = "auto",
        height = "100%",
        flow = "horizontal",
        lmargin = 12,
        rmargin = 12,
        thinkTime = 0.5,
        create = function(element)
            Refresh()
        end,
        think = function(element)
            Refresh()
        end,
        titleLabel,
        endButton,
    }
end

--- the Game menu -----------------------------------------------------------
--One row per test mode for the Director while the current map's script (any
--part's, on a series map) has that beat and nothing is running, and End
--Encounter Test while the local user's test is on. Not dmonly: that is
--decided once, when this file loads, and a test reloads it as a player.

for _, m in ipairs(EncounterOfTheWeekGame.TEST_MODES) do
    local modeid = m.id
    Commands.Register{
        name = "Test Encounter: " .. m.name,
        identifier = "eotwtest-" .. modeid,
        icon = "panels/initiative/initiative-icon.png",
        menu = "game",
        group = "eotwtest",
        execute = function()
            EncounterTest.ShowDialog(modeid)
        end,
        filtered = function()
            local count = 0
            pcall(function() count = #TestableParts(modeid) end)
            return count == 0
        end,
    }
end

Commands.Register{
    name = "Resume Encounter Test",
    identifier = "eotwtest-resume",
    icon = "panels/initiative/initiative-icon.png",
    menu = "game",
    group = "eotwtest",
    execute = function()
        EncounterOfTheWeekGame.ResumeTest()
    end,
    filtered = function()
        local test = TestOwnedHere()
        return test == nil or test.phase ~= "running" or dmhub.playerHostMode == true
    end,
}

Commands.Register{
    name = "End Encounter Test",
    identifier = "eotwtest-end",
    icon = "panels/initiative/initiative-icon.png",
    menu = "game",
    group = "eotwtest",
    execute = function()
        EncounterOfTheWeekGame.EndTest()
    end,
    filtered = function()
        return TestOwnedHere() == nil
    end,
}

--"/eotwtest start|montage|combat|end|state": the same from chat (and MCP).
pcall(function()
    Commands.RegisterMacro{
        name = "eotwtest",
        summary = "play-test this map's Encounter of the Week encounter as a player",
        doc = "Usage: /eotwtest start | montage | combat | end | state\nstart, montage and combat open the hero picker for a test from the first beat, the montage, or the encounter; end ends the running test and returns you to the Director; state prints the test record.",
        command = function(str)
            local arg = string.lower(string.gsub(str or "", "^%s*(.-)%s*$", "%1"))
            if arg == "start" or arg == "montage" or arg == "combat" then
                EncounterTest.ShowDialog(arg)
            elseif arg == "end" then
                EncounterOfTheWeekGame.EndTest()
            else
                print(json(EncounterOfTheWeekGame.GetTest() or {}))
                print(string.format("playerHostMode = %s, playerHostModeForced = %s", tostring(dmhub.playerHostMode), tostring(dmhub.playerHostModeForced)))
            end
        end,
    }
end)
