local mod = dmhub.GetModLoading()

--------------------------------------------------------------------------------
--Directorless Adventures: the titlescreen page that lists the adventures the
--account owns and builds the party for one (Hero Selection). The design is
--DIRECTORLESS_ADVENTURES_PLAN.md at the DMHub repo root.
--
--Phase 1 (this file): the dev-gated corner button, the shelf, and a solo Hero
--Selection screen (pregens from the adventure's module, the player's own
--titlescreen heroes, a new hero, and an "AI in combat" switch per seat).
--Begin (AdventuresScreen.Launch) creates a directorless game and enters it
--with the party; the game side (EncounterOfTheWeek/AdventureRunner.lua) runs
--the chapters. The "AI in combat" choice is recorded but not acted on until
--Hero AI loads in adventure games.
--
--Not AdventurePage: that global is the shop's storefront page.
--------------------------------------------------------------------------------

--Dev gate while the mode is built: a Settings > General checkbox, shown only
--in Developer Mode (or /toggle dev:adventures).
local g_devAdventuresSetting = setting{
    id = "dev:adventures",
    description = "Adventures (Developer)",
    help = "Show the Adventures button on the title screen.",
    section = "General",
    editor = "check",
    default = false,
    storage = "preference",
    monitorVisible = { "dev" },
    visible = function()
        return dmhub.GetSettingValue("dev") == true
    end,
}

---@class AdventureCatalogEntry
---@field id string
---@field moduleid string The module whose ownership unlocks it.
---@field pregenModule string The module whose snapshot holds its pregens.
---@field title string
---@field subtitle string
---@field intro string
---@field cover string
---@field free boolean
---@field heroesMin integer
---@field heroesMax integer
---@field heroesRecommended integer
---@field aiHeroes boolean
---@field adventureModule string The directorless module the game installs (its chapters, documents and map copies).
---@field firstMap string The first chapter's map in that module.

--The adventures this build knows. Phase 1 hard-codes them; once a directorless
--module is published its Start of Adventure settings come from the module's
--publishingProperties.adventure instead (plan section A2).
---@type AdventureCatalogEntry[]
local g_catalog = {
    {
        id = "delian-tomb-part1",
        moduleid = "venla-deliantomb",
        pregenModule = "venla-deliantomb",
        title = "The Delian Tomb",
        subtitle = "Part 1: Into the Tomb",
        intro = "Goblins have taken Violet into an old tomb in the Silver Wood. Get her back.",
        cover = "panels/backgrounds/delian-tomb-bg.png",
        free = true,
        heroesMin = 3,
        heroesMax = 6,
        heroesRecommended = 5,
        aiHeroes = true,
        adventureModule = "codex-delian_adventure",
        firstMap = "Goblin Guardians (Adventure)",
    },
}

--Every adventure game is created from the Encounter of the Week module: it
--carries the directorless runtime (EotW, Montage, Monster AI codemods) and the
--pregens, and the host's arrival setup installs the adventure's module on top.
local STARTING_MODULE = "mcdm-encounteroftheweek"

local ACCENT = "#d6b46a"
local TEXT = "#f4ecdc"
local DIM = "#b9ae99"

local ADVENTURE_CARD_WIDTH = 480
local ADVENTURE_CARD_HEIGHT = 300
local SEAT_WIDTH = 210
local SEAT_HEIGHT = 330
local PICK_CARD_WIDTH = 170
local PICK_CARD_HEIGHT = 252

AdventuresScreen = {}

--------------------------------------------------------------------------------
--Ownership
--------------------------------------------------------------------------------

---@param entry AdventureCatalogEntry
---@return boolean
local function IsOwned(entry)
    if entry.free then
        return true
    end
    for _,list in ipairs({ module.GetOurPurchasedModules(), module.GetOurPatreonModules() }) do
        for _,moduleid in ipairs(list or {}) do
            if moduleid == entry.moduleid then
                return true
            end
        end
    end
    local owned = false
    pcall(function()
        local m = module.GetModule(entry.moduleid)
        owned = m ~= nil and m.owned == true
    end)
    return owned
end

--------------------------------------------------------------------------------
--Pregens: the named heroes in an adventure module's snapshot. The snapshot is
--disk-cached by the engine, so only the first open downloads anything.
--------------------------------------------------------------------------------

---@class AdventurePregen
---@field id string
---@field name string
---@field details string
---@field portrait string|nil
---@field tok CharacterToken

--moduleid -> {status = "loading"|"ready"|"failed", list = AdventurePregen[], waiting = function[]}
local g_pregens = {}

--A character's portrait id, or nil.
---@param tok CharacterToken|nil
---@return string|nil
local function PortraitOf(tok)
    local portrait = nil
    pcall(function()
        if tok == nil then return end
        local p = tok.offTokenPortrait
        if type(p) == "string" then
            portrait = p
        end
    end)
    return portrait
end

--"Level 1 Human Censor", from the EotW roster's helpers when they are loaded.
---@param tok CharacterToken
---@return string
local function DetailsOf(tok)
    local roster = rawget(_G, "EotwRoster")
    local details = ""
    if roster ~= nil then
        pcall(function()
            local className, ancestry, level = roster.HeroDetails(tok)
            details = roster.FormatDetails(level, ancestry, className) or ""
        end)
    end
    return details
end

--The module's pregens, or nil while they load. onready runs once when they land.
---@param moduleid string
---@param onready nil|fun()
---@return AdventurePregen[]|nil
local function GetPregens(moduleid, onready)
    local entry = g_pregens[moduleid]
    if entry == nil or entry.status == "failed" then
        entry = { status = "loading", list = {}, waiting = {} }
        g_pregens[moduleid] = entry
        module.DownloadModuleSnapshot{
            moduleid = moduleid,
            success = function(snapshot)
                local list = {}
                for charid,tok in pairs(snapshot.characters or {}) do
                    --the snapshot holds every character in the module: monsters,
                    --NPCs and blank sheets too. Only named heroes are pregens.
                    local isHero = false
                    pcall(function() isHero = tok.properties:IsHero() == true end)
                    local name = tok.name
                    if isHero and type(name) == "string" and name ~= "" then
                        list[#list+1] = {
                            id = charid,
                            name = name,
                            details = DetailsOf(tok),
                            portrait = PortraitOf(tok),
                            tok = tok,
                        }
                    end
                end
                table.sort(list, function(a, b) return a.name < b.name end)
                entry.list = list
                entry.status = "ready"
                for _,fn in ipairs(entry.waiting) do
                    fn()
                end
                entry.waiting = {}
            end,
            failure = function(message)
                print("Adventures: could not load pregens for", moduleid, message)
                entry.status = "failed"
                for _,fn in ipairs(entry.waiting) do
                    fn()
                end
                entry.waiting = {}
            end,
        }
    end

    if entry.status == "ready" then
        return entry.list
    end
    if onready ~= nil and entry.status == "loading" then
        entry.waiting[#entry.waiting+1] = onready
    end
    return nil
end

--------------------------------------------------------------------------------
--The party being built, kept for the session so closing the page and coming
--back keeps the choices.
--------------------------------------------------------------------------------

---@class AdventureSeat
---@field kind "pregen"|"mine"
---@field id string Character id: in the pregen module's snapshot, or in the lobby game.
---@field name string
---@field details string
---@field portrait string|nil
---@field ai boolean Fights with Hero AI; the player still runs it in montages.

--adventure id -> AdventureSeat|false per seat index (false = empty)
---@type table<string, (AdventureSeat|false)[]>
local g_parties = {}

---@param entry AdventureCatalogEntry
---@return (AdventureSeat|false)[]
local function PartyFor(entry)
    local party = g_parties[entry.id]
    if party == nil then
        party = {}
        for i = 1, entry.heroesMax do
            party[i] = false
        end
        g_parties[entry.id] = party
    end
    return party
end

---@param party (AdventureSeat|false)[]
---@return integer filled, integer ai
local function CountSeats(party)
    local filled, ai = 0, 0
    for _,seat in ipairs(party) do
        if seat then
            filled = filled + 1
            if seat.ai then
                ai = ai + 1
            end
        end
    end
    return filled, ai
end

---@param party (AdventureSeat|false)[]
---@param id string
---@return boolean
local function InParty(party, id)
    for _,seat in ipairs(party) do
        if seat and seat.id == id then
            return true
        end
    end
    return false
end

--A new seat fights with AI unless it is the first hero the player controls.
---@param entry AdventureCatalogEntry
---@param party (AdventureSeat|false)[]
---@return boolean
local function DefaultAI(entry, party)
    if not entry.aiHeroes then
        return false
    end
    for _,seat in ipairs(party) do
        if seat and not seat.ai then
            return true
        end
    end
    return false
end

--------------------------------------------------------------------------------
--Styles
--------------------------------------------------------------------------------

local g_styles = {
    {
        selectors = { "label" },
        fontFace = "Inter",
        color = TEXT,
    },
    {
        selectors = { "advTitle" },
        fontFace = "Berling",
        fontSize = 56,
        width = "auto",
        height = "auto",
    },
    {
        selectors = { "advSubtitle" },
        fontSize = 18,
        color = DIM,
        width = "auto",
        height = "auto",
    },
    {
        selectors = { "advHeading" },
        fontFace = "Berling",
        fontSize = 28,
        color = ACCENT,
        width = "auto",
        height = "auto",
    },
    {
        selectors = { "advBody" },
        fontSize = 18,
        color = TEXT,
        textWrap = true,
        width = "100%",
        height = "auto",
    },
    {
        selectors = { "advNote" },
        fontSize = 15,
        italics = true,
        color = DIM,
        textWrap = true,
        width = "100%",
        height = "auto",
    },
    {
        selectors = { "advCard" },
        bgcolor = "#1b1814",
        borderWidth = 1,
        borderColor = "#00000000",
        cornerRadius = 4,
    },
    {
        selectors = { "advCard", "hover" },
        borderWidth = 2,
        borderColor = ACCENT,
        brightness = 1.1,
        transitionTime = 0.12,
    },
    {
        selectors = { "advCard", "press" },
        brightness = 0.85,
    },
    {
        selectors = { "advCard", "taken" },
        opacity = 0.35,
    },
    {
        selectors = { "advCardName" },
        fontFace = "Berling",
        fontSize = 20,
        textAlignment = "center",
        textWrap = true,
        width = "100%-12",
        height = "auto",
        halign = "center",
    },
    {
        selectors = { "advCardDetails" },
        fontSize = 13,
        color = DIM,
        textAlignment = "center",
        textWrap = true,
        width = "100%-12",
        height = "auto",
        halign = "center",
    },
    {
        selectors = { "advIcon" },
        bgcolor = DIM,
    },
    {
        selectors = { "advIcon", "parent:hover" },
        bgcolor = ACCENT,
    },
    {
        selectors = { "advRemoveBack" },
        bgcolor = "#000000b0",
        cornerRadius = 14,
        width = 28,
        height = 28,
    },
    {
        selectors = { "advRemoveBack", "hover" },
        bgcolor = "#000000e0",
        scale = 1.1,
    },
    {
        selectors = { "advRemove" },
        bgcolor = TEXT,
        width = 16,
        height = 16,
    },
    {
        selectors = { "advRemove", "parent:hover" },
        bgcolor = ACCENT,
    },
    {
        selectors = { "advFrame" },
        bgcolor = "#1b1814",
        borderWidth = 2,
        borderColor = "#d6b46a88",
        cornerRadius = 4,
    },
    {
        selectors = { "advCornerButton" },
        bgcolor = "#15120ecc",
        borderWidth = 1,
        borderColor = "#d6b46a66",
        cornerRadius = 6,
    },
    {
        selectors = { "advCornerButton", "hover" },
        borderColor = ACCENT,
        brightness = 1.2,
        transitionTime = 0.12,
    },
}

--------------------------------------------------------------------------------
--Small pieces
--------------------------------------------------------------------------------

--A portrait (or a placeholder silhouette) filling its parent's width.
---@param portrait string|nil
---@param height number
local function Portrait(portrait, height)
    if portrait == nil then
        return gui.Panel{
            width = "100%",
            height = height,
            bgimage = true,
            bgcolor = "#2a251e",
            interactable = false,
            gui.Panel{
                classes = { "advIcon" },
                bgimage = "phosphor/user.png",
                width = 64,
                height = 64,
                halign = "center",
                valign = "center",
                interactable = false,
            },
        }
    end
    return gui.Panel{
        width = "100%",
        height = height,
        bgimage = portrait,
        bgcolor = "white",
        imageRect = { x1 = 0, y1 = 0.3, x2 = 1, y2 = 1 },
        interactable = false,
    }
end

--A clickable hero card for the picker. taken greys it out and ignores clicks.
---@param portrait string|nil
---@param name string
---@param details string
---@param taken boolean
---@param press fun()
local function PickCard(portrait, name, details, taken, press)
    return gui.Panel{
        classes = { "advCard", cond(taken, "taken", nil) },
        bgimage = true,
        flow = "vertical",
        width = PICK_CARD_WIDTH,
        height = PICK_CARD_HEIGHT,
        hmargin = 8,
        vmargin = 8,
        click = function(element)
            if taken then
                return
            end
            audio.FireSoundEvent("Mouse.Click")
            press()
        end,
        hover = function(element)
            audio.FireSoundEvent("Mouse.Hover")
        end,
        Portrait(portrait, 150),
        gui.Label{
            classes = { "advCardName" },
            text = name,
            tmargin = 8,
            interactable = false,
        },
        gui.Label{
            classes = { "advCardDetails" },
            text = details,
            tmargin = 2,
            interactable = false,
        },
    }
end

---@param cards Panel[]
local function CardGrid(cards)
    return gui.Panel{
        width = "100%",
        height = "auto",
        flow = "horizontal",
        wrap = true,
        children = cards,
    }
end

---@param text string
local function Heading(text)
    return gui.Label{
        classes = { "advHeading" },
        text = text,
        tmargin = 16,
        bmargin = 6,
    }
end

--------------------------------------------------------------------------------
--The hero picker: a modal over the screen for one seat.
--------------------------------------------------------------------------------

---@param screen Panel The Adventures screen (the modal's parent).
---@param entry AdventureCatalogEntry
---@param party (AdventureSeat|false)[]
---@param seatIndex integer
---@param onPicked fun()
local function ShowHeroPicker(screen, entry, party, seatIndex, onPicked)
    local modal

    local function choose(seat)
        party[seatIndex] = seat
        modal:DestroySelf()
        onPicked()
    end

    local function BuildSections()
        local sections = {}

        sections[#sections+1] = Heading("Pregenerated heroes")
        local pregens = GetPregens(entry.pregenModule, function()
            if modal ~= nil and modal.valid then
                modal:FireEvent("rebuild")
            end
        end)
        if pregens == nil then
            sections[#sections+1] = gui.Label{ classes = { "advNote" }, text = "Loading heroes..." }
        else
            local cards = {}
            for _,pregen in ipairs(pregens) do
                cards[#cards+1] = PickCard(pregen.portrait, pregen.name, pregen.details, InParty(party, pregen.id), function()
                    choose{
                        kind = "pregen",
                        id = pregen.id,
                        name = pregen.name,
                        details = pregen.details,
                        portrait = pregen.portrait,
                        ai = DefaultAI(entry, party),
                    }
                end)
            end
            sections[#sections+1] = CardGrid(cards)
        end

        sections[#sections+1] = Heading("Your heroes")
        local mine = {}
        local titlescreenHeroes = rawget(_G, "TitlescreenHeroes")
        if titlescreenHeroes ~= nil then
            for _,tok in ipairs(titlescreenHeroes.List()) do
                local name = tok.name
                if name == nil or name == "" then
                    name = "Unnamed hero"
                end
                local portrait = PortraitOf(tok)
                local details = DetailsOf(tok)
                mine[#mine+1] = PickCard(portrait, name, details, InParty(party, tok.charid), function()
                    choose{
                        kind = "mine",
                        id = tok.charid,
                        name = name,
                        details = details,
                        portrait = portrait,
                        ai = DefaultAI(entry, party),
                    }
                end)
            end

            --a new hero goes through the full builder, then takes the seat.
            mine[#mine+1] = gui.Panel{
                classes = { "advCard" },
                bgimage = true,
                flow = "vertical",
                width = PICK_CARD_WIDTH,
                height = PICK_CARD_HEIGHT,
                hmargin = 8,
                vmargin = 8,
                --the builder hides the whole titlescreen while it is open and
                --calls back only for a hero that was kept, so the picker just
                --waits underneath it.
                click = function(element)
                    audio.FireSoundEvent("Mouse.Click")
                    titlescreenHeroes.Create(function(character)
                        if not modal.valid then
                            return
                        end
                        if character ~= nil then
                            local name = character.name
                            if name == nil or name == "" then
                                name = "Unnamed hero"
                            end
                            choose{
                                kind = "mine",
                                id = character.charid,
                                name = name,
                                details = DetailsOf(character),
                                portrait = PortraitOf(character),
                                ai = DefaultAI(entry, party),
                            }
                        end
                    end)
                end,
                gui.Panel{
                    classes = { "advIcon" },
                    bgimage = "phosphor/plus-bold.png",
                    width = 56,
                    height = 56,
                    halign = "center",
                    valign = "center",
                    interactable = false,
                },
                gui.Label{
                    classes = { "advCardName" },
                    text = "Create a hero",
                    valign = "bottom",
                    bmargin = 20,
                    interactable = false,
                },
            }
        end
        sections[#sections+1] = CardGrid(mine)

        return sections
    end

    local body = gui.Panel{
        width = "100%",
        height = "100% available",
        vscroll = true,
        gui.Panel{
            width = "100%",
            height = "auto",
            flow = "vertical",
            children = BuildSections(),
        },
    }

    modal = gui.Panel{
        floating = true,
        width = "100%",
        height = "100%",
        bgimage = true,
        bgcolor = "#000000c0",
        captureEscape = true,
        escapePriority = EscapePriority.EXIT_DIALOG,
        escape = function(element)
            element:DestroySelf()
        end,
        click = function(element)
            element:DestroySelf()
        end,
        rebuild = function(element)
            body.children = {
                gui.Panel{
                    width = "100%",
                    height = "auto",
                    flow = "vertical",
                    children = BuildSections(),
                },
            }
        end,
        gui.Panel{
            classes = { "advFrame" },
            bgimage = true,
            flow = "vertical",
            width = 1180,
            height = 820,
            halign = "center",
            valign = "center",
            pad = 24,
            borderBox = true,
            --clicks inside the frame must not close the modal.
            click = function(element) end,

            gui.Label{
                classes = { "advTitle" },
                text = "Choose a hero",
                fontSize = 36,
                halign = "center",
                bmargin = 8,
            },
            body,
            gui.Button{
                text = "Cancel",
                fontSize = 18,
                width = 140,
                height = 40,
                halign = "center",
                tmargin = 12,
                click = function(element)
                    modal:DestroySelf()
                end,
            },
        },
    }

    screen:AddChild(modal)
end

--------------------------------------------------------------------------------
--The detail page: the adventure on the left, the party on the right.
--------------------------------------------------------------------------------

---@param screen Panel
---@param entry AdventureCatalogEntry
local function CreateDetailPage(screen, entry)
    local party = PartyFor(entry)
    local seatsPanel
    local statusLabel
    local beginButton

    local function refresh()
        if seatsPanel ~= nil and seatsPanel.valid then
            seatsPanel:FireEvent("rebuild")
        end
    end

    ---@param index integer
    local function SeatCard(index)
        local seat = party[index]
        if not seat then
            return gui.Panel{
                classes = { "advCard" },
                bgimage = true,
                flow = "vertical",
                width = SEAT_WIDTH,
                height = SEAT_HEIGHT,
                hmargin = 8,
                vmargin = 8,
                opacity = cond(index <= entry.heroesMin, 1, 0.7),
                click = function(element)
                    audio.FireSoundEvent("Mouse.Click")
                    ShowHeroPicker(screen, entry, party, index, refresh)
                end,
                hover = function(element)
                    audio.FireSoundEvent("Mouse.Hover")
                end,
                gui.Panel{
                    classes = { "advIcon" },
                    bgimage = "phosphor/plus-bold.png",
                    width = 48,
                    height = 48,
                    halign = "center",
                    valign = "center",
                    interactable = false,
                },
                gui.Label{
                    classes = { "advCardDetails" },
                    text = "Add a hero",
                    fontSize = 16,
                    valign = "bottom",
                    bmargin = 24,
                    interactable = false,
                },
            }
        end

        local card = gui.Panel{
            classes = { "advCard" },
            bgimage = true,
            flow = "vertical",
            width = SEAT_WIDTH,
            height = SEAT_HEIGHT,
            hmargin = 8,
            vmargin = 8,
            click = function(element)
                audio.FireSoundEvent("Mouse.Click")
                ShowHeroPicker(screen, entry, party, index, refresh)
            end,
            Portrait(seat.portrait, 180),
            gui.Label{
                classes = { "advCardName" },
                text = seat.name,
                tmargin = 8,
                interactable = false,
            },
            gui.Label{
                classes = { "advCardDetails" },
                text = seat.details,
                tmargin = 2,
                interactable = false,
            },
            gui.Check{
                classes = { cond(entry.aiHeroes, nil, "collapsed") },
                text = "AI in combat",
                value = seat.ai,
                halign = "center",
                valign = "bottom",
                bmargin = 10,
                fontSize = 15,
                linger = function(element)
                    gui.Tooltip("Fights on its own. You still play it in montages.")(element)
                end,
                change = function(element)
                    seat.ai = element.value
                    refresh()
                end,
                --the check toggles on press; swallow the click so it does not
                --reach the card and open the hero picker.
                click = function(element) end,
            },
            gui.Panel{
                classes = { "advRemoveBack" },
                bgimage = true,
                floating = true,
                halign = "right",
                valign = "top",
                hmargin = 6,
                vmargin = 6,
                linger = function(element)
                    gui.Tooltip("Remove")(element)
                end,
                click = function(element)
                    party[index] = false
                    refresh()
                end,
                gui.Panel{
                    classes = { "advRemove" },
                    bgimage = "phosphor/x.png",
                    halign = "center",
                    valign = "center",
                    interactable = false,
                },
            },
        }
        return card
    end

    statusLabel = gui.Label{
        classes = { "advNote" },
        text = "",
        width = "100%",
        tmargin = 10,
    }

    beginButton = gui.Button{
        text = "Begin",
        fontSize = 22,
        width = 200,
        height = 48,
        tmargin = 16,
        click = function(element)
            if element:HasClass("disabled") then
                return
            end
            local seats = {}
            for _,seat in ipairs(party) do
                if seat then
                    seats[#seats+1] = seat
                end
            end
            AdventuresScreen.Launch(entry, seats, function(text)
                if statusLabel.valid then
                    statusLabel.text = text
                end
            end)
        end,
    }

    seatsPanel = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "horizontal",
        wrap = true,
        rebuild = function(element)
            local cards = {}
            for i = 1, entry.heroesMax do
                cards[#cards+1] = SeatCard(i)
            end
            element.children = cards

            local filled, ai = CountSeats(party)
            local ready = filled >= entry.heroesMin
            beginButton:SetClass("disabled", not ready)
            if ready then
                statusLabel.text = string.format("%d heroes, %d with AI in combat.", filled, ai)
            else
                statusLabel.text = string.format("Choose at least %d heroes.", entry.heroesMin)
            end
        end,
    }
    seatsPanel:FireEvent("rebuild")

    return gui.Panel{
        flow = "horizontal",
        width = 1640,
        height = "100%",
        halign = "center",
        valign = "top",
        tmargin = 40,

        --left: the adventure.
        gui.Panel{
            flow = "vertical",
            width = 520,
            height = "auto",
            valign = "top",
            gui.Panel{
                width = 520,
                height = 325,
                bgimage = entry.cover,
                bgcolor = "white",
                cornerRadius = 4,
            },
            gui.Label{
                classes = { "advTitle" },
                text = entry.title,
                fontSize = 44,
                tmargin = 16,
            },
            gui.Label{
                classes = { "advSubtitle" },
                text = entry.subtitle,
                fontSize = 22,
                color = ACCENT,
            },
            gui.Label{
                classes = { "advBody" },
                text = entry.intro,
                tmargin = 16,
            },
            gui.Label{
                classes = { "advNote" },
                text = string.format("%d to %d heroes. Best with %d.", entry.heroesMin, entry.heroesMax, entry.heroesRecommended),
                tmargin = 12,
            },
        },

        --right: the party.
        gui.Panel{
            flow = "vertical",
            width = 1060,
            height = "auto",
            valign = "top",
            lmargin = 60,
            gui.Label{
                classes = { "advHeading" },
                text = "Your party",
                fontSize = 34,
                bmargin = 8,
            },
            seatsPanel,
            statusLabel,
            beginButton,
        },
    }
end

--------------------------------------------------------------------------------
--The shelf: one card per adventure the account owns.
--------------------------------------------------------------------------------

---@param screen Panel
local function CreateShelfPage(screen)
    local cards = {}
    for _,entry in ipairs(g_catalog) do
        if IsOwned(entry) then
            cards[#cards+1] = gui.Panel{
                classes = { "advCard" },
                bgimage = true,
                flow = "vertical",
                width = ADVENTURE_CARD_WIDTH,
                height = "auto",
                hmargin = 20,
                vmargin = 20,
                click = function(element)
                    audio.FireSoundEvent("Mouse.Click")
                    screen:FireEvent("showAdventure", entry)
                end,
                hover = function(element)
                    audio.FireSoundEvent("Mouse.Hover")
                end,
                gui.Panel{
                    width = ADVENTURE_CARD_WIDTH,
                    height = ADVENTURE_CARD_HEIGHT,
                    bgimage = entry.cover,
                    bgcolor = "white",
                    interactable = false,
                },
                gui.Label{
                    classes = { "advCardName" },
                    text = entry.title,
                    fontSize = 26,
                    tmargin = 12,
                    interactable = false,
                },
                gui.Label{
                    classes = { "advCardDetails" },
                    text = entry.subtitle,
                    fontSize = 16,
                    bmargin = 14,
                    interactable = false,
                },
            }
        end
    end

    local children = {
        gui.Label{
            classes = { "advTitle" },
            text = "Adventures",
            halign = "center",
            tmargin = 48,
        },
        gui.Label{
            classes = { "advSubtitle" },
            text = "Play an adventure with no Director.",
            halign = "center",
            tmargin = 4,
            bmargin = 28,
        },
    }
    if #cards == 0 then
        children[#children+1] = gui.Label{
            classes = { "advNote" },
            text = "You don't own any adventures yet.",
            width = "auto",
            halign = "center",
        }
    else
        children[#children+1] = gui.Panel{
            flow = "horizontal",
            wrap = true,
            width = 1600,
            height = "auto",
            halign = "center",
            children = cards,
        }
    end

    return gui.Panel{
        flow = "vertical",
        width = "100%",
        height = "100%",
        children = children,
    }
end

--------------------------------------------------------------------------------
--The screen
--------------------------------------------------------------------------------

--Builds the Adventures screen. args.host must carry .data.dialog (for sizing),
--like the Library's host.
---@param args {host: Panel}
---@return Panel
function AdventuresScreen.Create(args)
    local dialog = args.host.data.dialog

    --same scaling as the Library: a 1920-wide logical canvas, or 1080 tall on
    --screens wider than 16:9.
    local uiscale = dialog.width / 1920
    local panelHeight = 1920 * (dialog.height / dialog.width)
    local panelWidth = 1920
    if panelHeight < 1080 then
        uiscale = dialog.height / 1080
        panelHeight = 1080
        panelWidth = dialog.width / uiscale
    end

    local content
    local screen
    screen = gui.Panel{
        id = "adventuresScreen",
        floating = true,
        width = panelWidth,
        height = panelHeight,
        uiscale = uiscale,
        halign = "center",
        valign = "center",
        bgimage = "panels/storebg2.png",
        bgcolor = "white",
        styles = {
            ThemeEngine.GetStyles(),
            g_styles,
        },
        data = { page = "shelf" },

        closeAdventures = function(element)
            element:DestroySelf()
        end,
        showShelf = function(element)
            element.data.page = "shelf"
            content.children = { CreateShelfPage(element) }
        end,
        showAdventure = function(element, entry)
            element.data.page = "adventure"
            content.children = { CreateDetailPage(element, entry) }
        end,

        --darkens the background art.
        gui.Panel{
            floating = true,
            bgimage = true,
            bgcolor = "#0b0907d9",
            width = "100%",
            height = "100%",
            interactable = false,
        },
    }

    content = gui.Panel{
        width = "100%",
        height = "100%",
    }
    screen:AddChild(content)

    --back to the shelf from an adventure, closed from the shelf.
    screen:AddChild(gui.Button{
        classes = { "closeButton", "sizeL" },
        floating = true,
        halign = "left",
        valign = "top",
        hmargin = 16,
        vmargin = 16,
        escapeActivates = true,
        escapePriority = EscapePriority.EXIT_DIALOG,
        click = function(element)
            if screen.data.page == "shelf" then
                screen:FireEvent("closeAdventures")
            else
                screen:FireEvent("showShelf")
            end
        end,
    })

    screen:FireEvent("showShelf")
    screen:PulseClass("fadein")
    return screen
end

--------------------------------------------------------------------------------
--Starting an adventure: create its game, then enter it with the party.
--------------------------------------------------------------------------------

local g_launching = false

--Enter an adventure game with the chosen seats, using Encounter of the Week's
--arrival handoff: the player's own (lobby) heroes ride the token clipboard,
--pregens are named by id (the EotW module the game is made from carries
--them), and the arrival args are parked in EotwPendingArrival for the game's
--EotW codemod (EncounterOfTheWeekGame.SetupOnArrival), whichever of it and
--the engine's arrival callback lands second.
---@param entry AdventureCatalogEntry
---@param seats AdventureSeat[]
---@param gameid string
local function EnterAdventureGame(entry, seats, gameid)
    local heroes, clipboardIds, lobbyTokens, seatRecords = {}, {}, {}, {}
    for _,seat in ipairs(seats) do
        local kind = cond(seat.kind == "pregen", "pregen", "lobby")
        heroes[#heroes+1] = { kind = kind, id = seat.id, name = seat.name }
        seatRecords[#seatRecords+1] = { kind = kind, id = seat.id, name = seat.name, ai = seat.ai == true }
        if kind == "lobby" then
            local tok = dmhub.GetCharacterById(seat.id)
            if tok ~= nil then
                lobbyTokens[#lobbyTokens+1] = tok
                clipboardIds[#clipboardIds+1] = seat.id
            else
                printf("Adventures: %s is not in the lobby; it will not come along", tostring(seat.name))
            end
        end
    end
    if #lobbyTokens > 0 then
        dmhub.CopyTokensToClipboard(lobbyTokens)
    end

    local root = rawget(_G, "CodexTitlescreenRoot")
    if root ~= nil and root.valid then
        root:FireEventTree("overrideLoadingScreenArt", entry.cover, gameid)
    end

    local arrival = {
        gameid = gameid,
        heroes = heroes,
        clipboardIds = clipboardIds,
        numHeroes = #seats,
        members = { dmhub.loginUserid },
        --installs the adventure's module and lands on its first chapter's map.
        encounterMap = entry.adventureModule .. "|" .. entry.firstMap,
        adventure = {
            moduleid = entry.adventureModule,
            seats = seatRecords,
        },
    }
    _G.EotwPendingArrival = arrival

    --the loading screen stays up through the arrival setup; the opening
    --stage (or the setup itself) releases it.
    pcall(function() dmhub.HoldLoadingScreen() end)

    lobby:EnterGame(gameid, function()
        arrival.ready = true
        local eotwGame = rawget(_G, "EncounterOfTheWeekGame")
        if eotwGame ~= nil then
            eotwGame.ConsumePendingArrival()
        end
    end)
end

--Begin: create a directorless game for the adventure, then enter it with the
--party. status(text) reports progress and failures on the Hero Selection page.
---@param entry AdventureCatalogEntry
---@param seats AdventureSeat[]
---@param status fun(text: string)
function AdventuresScreen.Launch(entry, seats, status)
    if g_launching then
        return
    end
    g_launching = true
    status("Creating the adventure...")
    local backend = "durableobjects"
    local roster = rawget(_G, "EotwRoster")
    if roster ~= nil then
        pcall(function() backend = roster.GameBackend() end)
    end
    printf("Adventures: creating a game for %s with %d heroes", entry.id, #seats)
    lobby:CreateGame{
        description = string.format("%s: %s", entry.title, entry.subtitle),
        coverart = entry.cover,
        startingModule = STARTING_MODULE,
        backend = backend,
        directorless = true,
        create = function(gameid)
            g_launching = false
            printf("Adventures: created game %s; entering", tostring(gameid))
            status("Entering the adventure...")
            EnterAdventureGame(entry, seats, gameid)
        end,
        error = function(message)
            g_launching = false
            printf("Adventures: could not create the game: %s", tostring(message))
            status("The adventure could not be created. Try again.")
        end,
    }
end

--Opens the Adventures screen over the titlescreen. Titlescreen only.
function AdventuresScreen.Open()
    local root = rawget(_G, "CodexTitlescreenRoot")
    if root == nil or not root.valid then
        return
    end
    if root:Get("adventuresScreen") ~= nil then
        return
    end
    root:AddChild(AdventuresScreen.Create{ host = root })
end

--The top-right button the titlescreen adds, in a screen-sized layer because the
--titlescreen root is wider than the screen. Shown past the press-any-key
--screen while dev:adventures is on; the toggle shows or hides it live.
---@param titlescreen Panel The titlescreen root.
---@return Panel
function AdventuresScreen.CreateCornerButton(titlescreen)
    local layer
    layer = gui.Panel{
        classes = { "hideOnStartingScreen", cond(g_devAdventuresSetting:Get(), nil, "collapsed") },
        floating = true,
        width = 1080 * (dmhub.screenDimensions.x / dmhub.screenDimensions.y),
        height = 1080,
        halign = "center",
        valign = "center",
        flow = "none",
        styles = { g_styles },
        multimonitor = { "dev:adventures" },
        monitor = function(element)
            element:SetClass("collapsed", not g_devAdventuresSetting:Get())
        end,
        create = function(element)
            element:SetClass("starting-screen", titlescreen:HasClass("starting-screen"))
        end,
        screenResized = function(element)
            element.selfStyle.width = 1080 * (dmhub.screenDimensions.x / dmhub.screenDimensions.y)
        end,

        gui.Panel{
            classes = { "advCornerButton" },
            bgimage = true,
            flow = "horizontal",
            width = "auto",
            height = 40,
            --just below the top-right Discord Friends button (40 high at y 20).
            halign = "right",
            valign = "top",
            x = -20,
            y = 72,
            hpad = 14,
            borderBox = true,
            click = function(element)
                audio.FireSoundEvent("Mouse.Click")
                AdventuresScreen.Open()
            end,
            hover = function(element)
                audio.FireSoundEvent("Mouse.Hover")
            end,
            gui.Panel{
                classes = { "advIcon" },
                bgimage = "phosphor/compass.png",
                width = 22,
                height = 22,
                valign = "center",
                interactable = false,
            },
            gui.Label{
                text = "Adventures",
                fontSize = 16,
                width = "auto",
                height = "auto",
                valign = "center",
                lmargin = 8,
                interactable = false,
            },
        },
    }
    return layer
end

--Puts the button into the titlescreen's "adventuresSlot", once. The
--titlescreen calls this when this file loaded first; otherwise the load-time
--call below does it.
---@param titlescreen Panel|nil The titlescreen root.
function AdventuresScreen.FillTitlescreenSlot(titlescreen)
    if titlescreen == nil or not titlescreen.valid then
        return
    end
    local slot = titlescreen:Get("adventuresSlot")
    if slot == nil or #slot.children > 0 then
        return
    end
    slot:AddChild(AdventuresScreen.CreateCornerButton(titlescreen))
end

AdventuresScreen.FillTitlescreenSlot(rawget(_G, "CodexTitlescreenRoot"))
