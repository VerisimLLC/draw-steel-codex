local mod = dmhub.GetModLoading()

--Encounter of the Week: a dev-gated game mode where groups of players fight
--an AI-run encounter on a weekly map. This file holds the dev setting gate,
--the global entry point, and the titlescreen screen. The titlescreen's
--top-right link (CodexTitlescreen.lua) calls EncounterOfTheWeek.ShowScreen().
--Design/plan doc: EncounterOfTheWeek/EncounterOfTheWeek.md.
--
--This lives in the Codex Titlescreen module (NOT the EncounterOfTheWeek mod)
--because separate dev codemods only load in games that install them -- the
--titlescreen runs in the local lobby game, which loads only the core codex.
--It must be registered before CodexTitlescreen.lua, which reads the global.
--
--The screen is the town of Blackbottom: the town map with clickable
--locations (the Hero's Guild, the Town Gate, the Graveyard) and the player's
--active heroes along the bottom. It connects to the Blackbottom City -- a
--server-arbitrated lobby (chat, presence, the parties roster) that also
--stores every account's heroes -- through the engine's lobbies bridge
--(lobbies:Connect, route "city"). All city state is written server-side;
--this UI renders the document and sends typed requests. The roster, the
--Guild and the Graveyard live in EotwRoster.lua; the hero cards in
--EotwHeroCard.lua.

EncounterOfTheWeek = {}

local T = UIText.T
local TP = UIText.Plural

--Analytics: the town is open (Codex Titlescreen/EotwAnalytics.lua). Tags
--every event sent while it is up as EotW, and closes any run this player
--left by quitting or crashing that they can no longer resume (the slot game
--is the one they still can).
local function AnalyticsTownOpened()
    pcall(function()
        EotwAnalytics.TownOpened()
        local slot = nil
        pcall(function() slot = lobby.eotwGameid end)
        EotwAnalytics.ReconcileRuns(slot)
    end)
end

--Launch-timing marker: grep Player.log for "[EOTWPROF]". server= is
--dmhub.serverTime, which every client shares, so the host's and the members'
--logs line up on one clock. The game-side codemod logs the same way. Never
--throws: it runs inside the arrival callback, which must not fail.
local function EotwProf(fmt, ...)
    local args = table.pack(...)
    pcall(function()
        printf("[EOTWPROF] server=%.3f app=%.3f " .. fmt, dmhub.serverTimeMilliseconds * 0.001, dmhub.Time(), table.unpack(args, 1, args.n))
    end)
end

--Fast launch: members enter the game on "launched", loading alongside the
--host, and wait behind the loading screen for the host's setup stamp; every
--client starts directly on the encounter map. Off = the old order (members
--enter on "ready", after the host has loaded and set up). No editor entry;
--kept for timing the two against each other: /toggle eotw:fastlaunch
EncounterOfTheWeek.fastLaunchSetting = setting{
    id = "eotw:fastlaunch",
    default = true,
    storage = "preference",
}

function EncounterOfTheWeek.FastLaunch()
    return dmhub.GetSettingValue("eotw:fastlaunch") ~= false
end

--Debug "New Player Window" (the Codex menu while this screen is open, admin
--accounts only; see EncounterOfTheWeek.CodexMenuItems): launches a second
--copy of the app logged in as the secondary account with `--eotw`. That
--child opens this screen on reaching the titlescreen and is from then on an
--ordinary separate player -- its own roster, heroes and parties -- so the
--multiplayer flow can be exercised from one machine.
EncounterOfTheWeek.autoOpen = false
do
    for _,str in ipairs(dmhub.commandLineArguments) do
        if str == "--eotw" then
            EncounterOfTheWeek.autoOpen = true
        end
    end
end

--One shot: true the first time it is asked in a child launched with --eotw.
--The titlescreen calls ShowScreen for it on reaching the selection screen
--(the arg bypasses the dev gate, so the secondary account needs no setup).
function EncounterOfTheWeek.WantsAutoOpen()
    local result = EncounterOfTheWeek.autoOpen
    EncounterOfTheWeek.autoOpen = false
    return result
end

--Set by the game-side EotW codemod just before it exits a finished game
--(victory/defeat concluded): holds that game's id, or "". The screen's
--resume refresh destroys the finished game / clears the account slot and
--resets this -- a decided encounter is never offered for resume. Same
--setting id as the game codemod's declaration (settings are keyed globally).
setting{
    id = "eotw:concludedgame",
    default = "",
    storage = "preference",
}

--Set by the game-side EotW codemod when the player abandons a game: JSON
--{ gameid }. The resume refresh abandons that game (AbandonGame: deleted
--when nobody else still holds it, otherwise left to the others) and resets
--this. Same setting id as the game codemod's declaration.
setting{
    id = "eotw:abandonedgame",
    default = "",
    storage = "preference",
}

--Set by the game-side EotW codemod after a Proving Pits game: the debrief
--this player owes, { [userid] = {gameid, encounter, result} } as JSON. The
--town asks for it (ShowDebriefDialog) and clears it. Same id as the game
--codemod's declaration.
setting{
    id = "eotw:pendingDebrief",
    default = "",
    storage = "preference",
}

--Set by the game-side EotW codemod when the player chooses "Continue to Part
--N" after winning a series part: { [userid] = {key, at} } as JSON. The town
--opens Form a Party on that part once it is open, then clears it. Same id as
--the game codemod's declaration.
setting{
    id = "eotw:continueSeries",
    default = "",
    storage = "preference",
}
--How long that choice waits for the part to open (os.time seconds).
local CONTINUE_SERIES_SECONDS = 600

--Set by the game-side EotW codemod after a finished game while EotW is in
--beta: the survey invitation this player has waiting, { [userid] = {gameid,
--encounter, kind, outcome, minutes, players, heroes, appStart} } as JSON.
--The town invites them once (ShowSurveyDialog clears it as it opens), and
--drops one left by an earlier run of the app. Same id as the game
--codemod's declaration.
setting{
    id = "eotw:pendingSurvey",
    default = "",
    storage = "preference",
}

--The accounts on this machine that have accepted the town's welcome dialog
--(ShowWelcomeDialog), as JSON text: { [userid] = true }. Machine-local, so a
--player on a second machine sees it once more. A new id for the full release,
--so accounts that accepted an older welcome (eotw:welcomed,
--eotw:welcomedPlaytest, neither read any more) see this one too.
setting{
    id = "eotw:welcomedRelease",
    default = "",
    storage = "preference",
}

--Whether this account has accepted the Proving Pits intro (ShowProvingPitsIntro).
--Account storage, so a player sees it once, not once per machine.
setting{
    id = "eotw:provingPitsIntroAccepted",
    default = false,
    storage = "account",
}

--The newest chat message this player has seen in the town's chat drawer,
--per channel ("town", or a party's gameid), in server ms. Drives the
--drawer's New divider.
setting{
    id = "eotw:chatlastviewed",
    default = {},
    storage = "preference",
}

--Whether the account's EotW slot game ever set out, as { gameid, launched }.
--The slot is filled when a party is formed or joined, long before Begin, so
--a player who quits during hero selection comes back to a game that was
--never set up; resuming it waits for the party forever (MZXR5BYM). Account
--storage, so it follows the player to another machine.
local g_slotLaunchSetting = setting{
    id = "eotw:slotlaunch",
    default = {},
    storage = "account",
}

--Record the slot game: launched = false when the party is formed or joined,
--true once we enter it from a launched party.
---@param gameid string
---@param launched boolean
local function MarkSlotGame(gameid, launched)
    g_slotLaunchSetting:Set({ gameid = gameid, launched = launched })
end

--True only for a game we formed or joined that never launched. A game with
--no entry (from before this was recorded) counts as launched, so a game
--already under way stays resumable.
---@param gameid string|nil
---@return boolean
local function SlotGameNeverLaunched(gameid)
    if gameid == nil then
        return false
    end
    local stored = g_slotLaunchSetting:Get()
    return type(stored) == "table" and stored.gameid == gameid and stored.launched == false
end

--The town's city (see EotwRoster.lua). Its server is EotwRoster.CityOptions(),
--read at each connect.
local LOBBY_ID = EotwRoster.CITY_ID

--The town map: Miska Fredman's Blackbottom map with its grid and labels
--removed, as a core image asset. PLACEHOLDER: a psd-tools render, slightly
--washed out next to Photoshop's -- replace with a Photoshop export at the
--same 4096x2980 (see the design doc) and update this id.
local CITY_MAP_IMAGE = "39beb163-c5b5-408d-be3c-191825776239"
local CITY_MAP_ASPECT = 4096 / 2980

--Art for the locations that take over the whole screen when opened (see
--LocationScene in CreateScreen): Czepeku Scenes stills (3840x2160) uploaded
--as core image assets, tagged with their creator so the scene credits them
--(DMHub Core UI/CreatorCredit.lua). A scene's art may also be a video id.
local GUILD_ART = "db897e57-df62-48f0-a241-87add567824c" --Viking Longhouse, Original Day
local GATE_ART = "db5bcf88-00fc-4e0b-89c9-5ddb98d1a772" --Market Streets, Original Day
CreatorCredit.RegisterArt(GUILD_ART, "czepeku")
CreatorCredit.RegisterArt(GATE_ART, "czepeku")

--The Proving Pits' art: the front cover of Draw Steel: Monsters, rendered
--from the cover PSD with its title text, spine and text shadow hidden, and
--cropped to a 16:9 band (3840x2160) around the beholder. MCDM's own art, so
--no creator credit. Sources in C:/dev/eotw/art/ (danger-rooms-*).
local DANGER_ART = "92f3f806-327b-498c-9705-49972311c3e3"

--The Blue Fish Inn: Czepeku Scenes' "Ages of the Vale Pt. 3" (Original Day),
--a 30s looping 1080p video of a tavern's hearth, over its first frame as the
--still. Sources in C:/dev/eotw/art/ (blue-fish-inn-*).
local INN_VIDEO = "07d3b304-792c-4b5c-8340-814c9da9f864"
local INN_ART = "e9f0c6ae-2041-476b-ba46-e945b374fa6b"
CreatorCredit.RegisterArt(INN_VIDEO, "czepeku")
CreatorCredit.RegisterArt(INN_ART, "czepeku")

--The Arcane Market: Czepeku Scenes' "Black Market Streets" (Original Day), a
--30s looping 1080p video, over its first frame as the still. Sources in
--C:/dev/eotw/art/ (arcane-market-*).
local MARKET_VIDEO = "2d82c3b6-de21-47f0-bfd2-f17708bf4c85"
local MARKET_ART = "a2a30693-a725-48fc-90cd-dfd028e58dc8"
CreatorCredit.RegisterArt(MARKET_VIDEO, "czepeku")
CreatorCredit.RegisterArt(MARKET_ART, "czepeku")

--The Hall of Heroes, which the whole town builds together (the community
--project Build the Hall of Heroes, EotwDowntime.lua). While it is being
--built the location is the Construction, over Czepeku Scenes' "Train Station
--Approach" (the Town Square still); once built, the Hall plays the same
--scene's "Original Day" 30s 1080p loop over its first frame. Core image
--assets uploaded 2026-10-22; sources in C:/dev/eotw/art/ (hall-*).
local CONSTRUCTION_ART = "c9e0c66f-4f10-441d-8acf-3f4bdb17b373" --Town Square still, 3840x2160
local HALL_VIDEO = "7d454b91-a9f0-495a-94e2-8754b33fa619"
local HALL_ART = "e35b71f8-8fb4-4e4d-ae59-0e9fb3814e72" --the video's first frame, 1920x1080
CreatorCredit.RegisterArt(CONSTRUCTION_ART, "czepeku")
CreatorCredit.RegisterArt(HALL_VIDEO, "czepeku")
CreatorCredit.RegisterArt(HALL_ART, "czepeku")

--The two faces of the Hall's location; OpenLocation picks one as its scene.
local CONSTRUCTION_SCENE = {
    art = CONSTRUCTION_ART,
    aspect = 16 / 9,
    focusX = 0.5,
    title = T("eotw.locations.construction.title"),
    tagline = T("eotw.locations.construction.tagline"),
}
local HALL_SCENE = {
    art = HALL_ART,
    video = HALL_VIDEO,
    aspect = 16 / 9,
    focusX = 0.5,
    title = T("eotw.locations.hall.title"),
    tagline = T("eotw.locations.hall.tagline"),
}

--The Town Hall, which the town also builds together (Build the Town Hall,
--EotwDowntime.lua): a building site, then the Town Hall's votes and
--petitions (EotwTownHall.lua). Built, it plays Czepeku Scenes' "Court of
--Justice" (Original Day) 30s 1080p loop over its first frame (core image
--assets uploaded 2026-10-26; source C:/dev/eotw/art/town-hall-*). The
--building site still reuses the Hall of Heroes' Construction still.
local TOWN_HALL_VIDEO = "9fdf38ac-0d7b-407a-8fd6-f595e5f88d05"
local TOWN_HALL_ART = "636a931d-8c2d-481b-ac52-96584f04438b" --the video's first frame, 1920x1080
CreatorCredit.RegisterArt(TOWN_HALL_VIDEO, "czepeku")
CreatorCredit.RegisterArt(TOWN_HALL_ART, "czepeku")
local TOWN_HALL_SCENES = {
    site = {
        art = CONSTRUCTION_ART,
        aspect = 16 / 9,
        focusX = 0.5,
        title = T("eotw.locations.town_hall_site.title"),
        tagline = T("eotw.locations.town_hall_site.tagline"),
    },
    built = {
        art = TOWN_HALL_ART,
        video = TOWN_HALL_VIDEO,
        aspect = 16 / 9,
        focusX = 0.5,
        title = T("eotw.locations.town_hall.title"),
        tagline = T("eotw.locations.town_hall.tagline"),
    },
}

--The Training Grounds, the town's third shared build (Build the Training
--Grounds, EotwDowntime.lua): a building site, then the place heroes Level up
--(EotwTrainingGrounds.lua). Built, it plays Czepeku Scenes' "Jousting
--Tournament" (Original Day) loop over its first frame (source
--C:/dev/eotw/art/training-grounds-jousting-tournament-day.webm; core image
--assets uploaded 2026-11-04). The
--building site reuses the Hall of Heroes' Construction still.
local TRAINING_GROUNDS_VIDEO = "c07dedf7-5fb4-46bf-bad7-dc70398cdc38"
local TRAINING_GROUNDS_ART = "f5beda93-8e05-4c4b-8045-037286245106" --the video's first frame, 1920x1080
CreatorCredit.RegisterArt(TRAINING_GROUNDS_VIDEO, "czepeku")
CreatorCredit.RegisterArt(TRAINING_GROUNDS_ART, "czepeku")
local TRAINING_GROUNDS_SCENES = {
    site = {
        art = CONSTRUCTION_ART,
        aspect = 16 / 9,
        focusX = 0.5,
        title = T("eotw.locations.training_grounds_site.title"),
        tagline = T("eotw.locations.training_grounds_site.tagline"),
    },
    built = {
        art = TRAINING_GROUNDS_ART,
        video = TRAINING_GROUNDS_VIDEO,
        aspect = 16 / 9,
        focusX = 0.5,
        title = T("eotw.locations.training_grounds.title"),
        tagline = T("eotw.locations.training_grounds.tagline"),
    },
}

--The Great Forge, the town's fourth shared build, raised with the
--Tinkerer's Guild (Build the Great Forge, EotwDowntime.lua). Both the
--building site and the finished Forge play Czepeku Scenes' "Alchemy
--Dungeon" (Original Day HD) loop over its first frame (source
--C:/dev/eotw/art/great-forge-alchemy-dungeon-day.webm; core image assets
--uploaded 2026-11-10). What the built Forge does is not designed yet.
local GREAT_FORGE_VIDEO = "df4a22af-6369-4fa9-a0d2-efe2a0f43f3c"
local GREAT_FORGE_ART = "7bffe83d-058f-4c90-a211-8ee548550209" --the video's first frame, 1920x1080
CreatorCredit.RegisterArt(GREAT_FORGE_VIDEO, "czepeku")
CreatorCredit.RegisterArt(GREAT_FORGE_ART, "czepeku")
--The Temple's art, Czepeku's "Peaceful Village Church" interior (core image
--assets): abandoned while the town rebuilds it, then by day once restored.
local TEMPLE_SITE_ART = "e1b87a55-1479-4355-819b-778aa602c662"
local TEMPLE_ART = "f8bb7eaf-f178-4ef8-af55-50470ab8aca7"
CreatorCredit.RegisterArt(TEMPLE_SITE_ART, "czepeku")
CreatorCredit.RegisterArt(TEMPLE_ART, "czepeku")
local TEMPLE_SCENES = {
    site = {
        art = TEMPLE_SITE_ART,
        aspect = 16 / 9,
        focusX = 0.5,
        title = T("eotw.locations.temple_site.title"),
        tagline = T("eotw.locations.temple_site.tagline"),
    },
    built = {
        art = TEMPLE_ART,
        aspect = 16 / 9,
        focusX = 0.5,
        title = T("eotw.locations.temple.title"),
        tagline = T("eotw.locations.temple.tagline"),
    },
}

local GREAT_FORGE_SCENES = {
    site = {
        art = GREAT_FORGE_ART,
        video = GREAT_FORGE_VIDEO,
        aspect = 16 / 9,
        focusX = 0.5,
        title = T("eotw.locations.great_forge_site.title"),
        tagline = T("eotw.locations.great_forge_site.tagline"),
    },
    built = {
        art = GREAT_FORGE_ART,
        video = GREAT_FORGE_VIDEO,
        aspect = 16 / 9,
        focusX = 0.5,
        title = T("eotw.locations.great_forge.title"),
        tagline = T("eotw.locations.great_forge.tagline"),
    },
    --the siege, from half way until it is built: a portal has opened and
    --demons attack (EotwDowntime.SiegeActive). Czepeku Scenes' "Alchemy
    --Dungeon" (Summoning) still, 3840x2160 (core image asset uploaded
    --2026-11-15; source C:/dev/eotw/art/great-forge-siege-alchemy-dungeon-summoning.jpeg).
    siege = {
        art = "419cb47b-e2df-41df-bf03-f9fc65be67f7",
        aspect = 16 / 9,
        focusX = 0.5,
        title = T("eotw.locations.great_forge_siege.title"),
        tagline = T("eotw.locations.great_forge_siege.tagline"),
    },
}
CreatorCredit.RegisterArt(GREAT_FORGE_SCENES.siege.art, "czepeku")

--Why a building site will not open: a player works on (and is greeted at) a
--site through a hero, so one must be at home (not away with a party). nil
--when it may open. (A field: this file is near Lua's 200-local limit.)
function EncounterOfTheWeek.SiteLockedReason()
    local home = EotwRoster.HeroAtHome()
    if home == nil then
        return T("eotw.locations.locked.checking_roster")
    end
    if EotwRoster.LivingCount() == 0 then
        return T("eotw.locations.locked.need_hero_build")
    end
    if not home then
        return T("eotw.locations.locked.heroes_away")
    end
    return nil
end

--The town's locations, as fractions of the map image (so they survive a
--re-export at another size). open(ctx) runs on click; locked(ctx) returns
--the reason the location is closed, or nil; hidden(ctx), if given, takes the
--location off the map entirely while it returns true. lead, if given, keeps it
--off the map until the player learns that lead (EotwLeads; the City's
--LOCATION_LEADS refuses what is done there until then too), and the node
--beckons when it appears. A location with a scene opens
--full screen over its art instead of as a dialog over the map; focusX is
--where to crop the art on screens that are not 16:9.
local CITY_LOCATIONS = {
    {
        id = "guild",
        label = T("eotw.locations.guild.label"),
        icon = "phosphor/shield-star-fill.png",
        x = 0.44,
        y = 0.42,
        scene = {
            art = GUILD_ART,
            aspect = 16 / 9,
            focusX = 0.5,
            title = T("eotw.locations.guild.title"),
            tagline = T("eotw.locations.guild.tagline"),
        },
        open = function(ctx) ctx.OpenGuild() end,
    },
    {
        id = "gate",
        label = T("eotw.locations.gate.label"),
        icon = "phosphor/sword-fill.png",
        x = 0.53,
        y = 0.135,
        scene = {
            art = GATE_ART,
            aspect = 16 / 9,
            focusX = 0.35,
            title = T("eotw.locations.gate.title"),
            tagline = T("eotw.locations.gate.tagline"),
        },
        locked = function(ctx)
            if EotwRoster.GetHeroes() == nil then
                return T("eotw.locations.locked.checking_roster")
            end
            if EotwRoster.LivingCount() == 0 then
                return T("eotw.locations.locked.need_hero_venture")
            end
            return nil
        end,
        open = function(ctx) ctx.OpenGate() end,
    },
    --Downtime (EotwDowntime.lua): a respite turns Victories into XP and
    --Downtime Activities and heals every hero at home.
    {
        id = "inn",
        label = T("eotw.locations.inn.label"),
        icon = "phosphor/beer-stein-fill.png",
        --the canal-side building west of the Guild: level with it, so the
        --hero cards along the bottom of the screen do not cover it (it was
        --at the "Drunken Fool" tavern, (0.335, 0.575), until 2026-10-11).
        x = 0.235,
        y = 0.455,
        scene = {
            art = INN_ART,
            video = INN_VIDEO,
            aspect = 16 / 9,
            focusX = 0.65,
            title = T("eotw.locations.inn.title"),
            tagline = T("eotw.locations.inn.tagline"),
        },
        --not on the map at all until heroes first come home from the Town
        --Gate; the town then plays its reveal (PlayInnReveal).
        hidden = function(ctx) return not ctx.InnShown() end,
        locked = function(ctx)
            if EotwRoster.GetHeroes() == nil then
                return T("eotw.locations.locked.checking_roster")
            end
            if EotwRoster.LivingCount() == 0 then
                return T("eotw.locations.locked.need_hero_rest")
            end
            return nil
        end,
        open = function(ctx) ctx.OpenInn() end,
    },
    --Consumable treasures (EotwMarket.lua): each hero makes a Presence test
    --to find what is on offer and buys up to their Wealth, once between
    --encounters. Not on the map until the player finds it: a lead heard
    --carousing at the inn, then the Find the Arcane Market project
    --(EotwLeads.lua); RevealFoundLocations shows it the moment it is found.
    {
        id = "market",
        label = T("eotw.locations.market.label"),
        icon = "phosphor/storefront-fill.png",
        --the shop the map's own "Front and Back" label points at.
        x = 0.695,
        y = 0.18,
        scene = {
            art = MARKET_ART,
            video = MARKET_VIDEO,
            aspect = 16 / 9,
            focusX = 0.5,
            title = T("eotw.locations.market.title"),
            tagline = T("eotw.locations.market.tagline"),
        },
        hidden = function(ctx) return not EotwRoster.MarketUnlocked() end,
        locked = function(ctx)
            if EotwRoster.GetHeroes() == nil then
                return T("eotw.locations.locked.checking_roster")
            end
            if EotwRoster.LivingCount() == 0 then
                return T("eotw.locations.locked.need_hero_shop")
            end
            return nil
        end,
        open = function(ctx) ctx.OpenMarket() end,
    },
    --Where new, untried encounters made by the town's own players are run:
    --practice, with nothing kept. Not on the map until the account has won an
    --Encounter of the Week (the city decides; see EotwRoster.DangerRoomsUnlocked),
    --then there for good.
    {
        id = "danger",
        label = T("eotw.locations.danger.label"),
        icon = "phosphor/skull-fill.png",
        --level with the Guild: anything much lower sits under the hero
        --cards along the bottom of the screen.
        x = 0.74,
        y = 0.42,
        scene = {
            art = DANGER_ART,
            aspect = 16 / 9,
            focusX = 0.3,
            title = T("eotw.locations.danger.title"),
            tagline = T("eotw.locations.danger.tagline"),
        },
        --also hidden while the roster is still being listed (nil).
        hidden = function(ctx) return EotwRoster.DangerRoomsUnlocked() ~= true end,
        locked = function(ctx)
            if EotwRoster.GetHeroes() == nil then
                return T("eotw.locations.locked.checking_roster")
            end
            if EotwRoster.LivingCount() == 0 then
                return T("eotw.locations.locked.need_hero_venture")
            end
            return nil
        end,
        open = function(ctx) ctx.OpenDangerRooms() end,
    },
    --Off the map until the player hears of it carousing (a tier 1 lead) or
    --one of their heroes falls.
    {
        id = "graveyard",
        lead = "graveyard",
        label = T("eotw.locations.graveyard.label"),
        icon = "phosphor/hands-praying-fill.png",
        --the south-east corner, just north of the southern river and clear of
        --the hero cards (moved 2026-11-06 from the Cathedral's churchyard,
        --(0.31, 0.86), which the cards covered).
        x = 0.89,
        y = 0.86,
        open = function(ctx) ctx.OpenGraveyard() end,
    },
    --The Construction, until the whole town has built the Hall of Heroes
    --(EotwRoster.HallBuilt); then the Hall: every party that won an
    --Encounter of the Week, and the victory screen each saw. The Hall is
    --open to all; the Construction only with a hero at home
    --(SiteLockedReason). label and icon follow which it is (LocationNode).
    --Off the map until the player hears of it carousing (a tier 1 lead).
    {
        id = "hall",
        lead = "hall-of-heroes",
        label = function(ctx) return cond(EotwRoster.HallBuilt(), T("eotw.locations.hall.label"), T("eotw.locations.construction.label")) end,
        icon = function(ctx) return cond(EotwRoster.HallBuilt(), "phosphor/trophy-fill.png", "phosphor/hammer-fill.png") end,
        x = 0.33,
        y = 0.2,
        --replaced by OpenLocation each time it opens.
        scene = CONSTRUCTION_SCENE,
        --an admin can hide the project (Community Projects...), site and Hall alike.
        hidden = function(ctx) return EotwDowntime.CommunityProjectHidden("build-hall-of-heroes") end,
        locked = function(ctx)
            if EotwRoster.HallBuilt() then
                return nil
            end
            return EncounterOfTheWeek.SiteLockedReason()
        end,
        open = function(ctx) ctx.OpenHall() end,
    },
    --The Town Hall's building site until the town has built it
    --(EotwRoster.TownHallBuilt); then the Town Hall: town votes and
    --petitions. The Town Hall is open to all, even with no hero yet (taking
    --part needs one); the site only with a hero at home. Off the map until
    --the player hears of it carousing (a tier 1 lead).
    {
        id = "townhall",
        lead = "town-hall",
        label = function(ctx) return cond(EotwRoster.TownHallBuilt(), T("eotw.locations.town_hall.label"), T("eotw.locations.town_hall_site.label")) end,
        icon = function(ctx) return cond(EotwRoster.TownHallBuilt(), "phosphor/scroll-fill.png", "phosphor/hammer-fill.png") end,
        --PLACEHOLDER spot, between the Gate and the Proving Pits: check it
        --against the art.
        x = 0.6,
        y = 0.3,
        --replaced by OpenLocation each time it opens.
        scene = TOWN_HALL_SCENES.site,
        --an admin can hide the project (Community Projects...), site and Town Hall alike.
        hidden = function(ctx) return EotwDowntime.CommunityProjectHidden("build-town-hall") end,
        locked = function(ctx)
            if EotwRoster.TownHallBuilt() then
                return nil
            end
            return EncounterOfTheWeek.SiteLockedReason()
        end,
        open = function(ctx) ctx.OpenTownHall() end,
    },
    --The Training Grounds' building site until the town has built them
    --(EotwRoster.TrainingGroundsBuilt); then the Training Grounds, where
    --heroes Level up. Open to all, even with no hero yet; the site only with
    --a hero at home. Off the map until the player hears of them carousing
    --(a tier 1 lead).
    {
        id = "traininggrounds",
        lead = "training-grounds",
        label = function(ctx) return cond(EotwRoster.TrainingGroundsBuilt(), T("eotw.locations.training_grounds.label"), T("eotw.locations.training_grounds_site.label")) end,
        --built: crossed swords (game-icons.net "crossed-swords" by Lorc, CC BY
        --3.0), a core image asset since the engine's game-icons/ set lacks it.
        icon = function(ctx) return cond(EotwRoster.TrainingGroundsBuilt(), "618787aa-ef05-4311-addd-6e5a59b38fd9", "phosphor/hammer-fill.png") end,
        --the open square in the east district, clear of the other buildings
        --(chosen from the map art 2026-11-04).
        x = 0.905,
        y = 0.44,
        --replaced by OpenLocation each time it opens.
        scene = TRAINING_GROUNDS_SCENES.site,
        --Hidden until the City lists its project: a game server without
        --build-training-grounds would refuse every roll at the site. Also
        --hidden while the projects are still being listed, and when an admin
        --hides the project (TrainingGroundsBuilt is then false too).
        hidden = function(ctx)
            return not EotwRoster.TrainingGroundsBuilt() and EotwDowntime.GetProject("build-training-grounds") == nil
        end,
        locked = function(ctx)
            if EotwRoster.TrainingGroundsBuilt() then
                return nil
            end
            return EncounterOfTheWeek.SiteLockedReason()
        end,
        open = function(ctx) ctx.OpenTrainingGrounds() end,
    },
    --The Great Forge's building site until the town has built it
    --(EotwRoster.GreatForgeBuilt); then the Great Forge. The site needs a
    --hero at home, except under siege once the player has seen it begin: a
    --hero in a forming siege party is "away", and the party board is here.
    {
        id = "greatforge",
        label = function(ctx)
            if EotwRoster.GreatForgeBuilt() then
                return T("eotw.locations.great_forge.label")
            end
            --past half way, until it is built: the demons' siege.
            if EotwDowntime.SiegeActive("build-great-forge") then
                return T("eotw.locations.great_forge_siege.label")
            end
            return T("eotw.locations.great_forge_site.label")
        end,
        icon = function(ctx) return cond(EotwRoster.GreatForgeBuilt(), "phosphor/flame-fill.png", "phosphor/hammer-fill.png") end,
        --PLACEHOLDER spot: check it against the map art.
        x = 0.5,
        y = 0.62,
        --replaced by OpenLocation each time it opens.
        scene = GREAT_FORGE_SCENES.site,
        --Hidden until the City lists its project (a server without
        --build-great-forge would refuse every roll), while the projects are
        --still being listed, and when an admin hides it.
        hidden = function(ctx)
            return not EotwRoster.GreatForgeBuilt() and EotwDowntime.GetProject("build-great-forge") == nil
        end,
        locked = function(ctx)
            if EotwRoster.GreatForgeBuilt() then
                return nil
            end
            if EotwDowntime.SiegeActive("build-great-forge") and EotwDowntime.SiegeSeen() then
                return nil
            end
            return EncounterOfTheWeek.SiteLockedReason()
        end,
        --once built, a talk with Giddlebrick that went badly closes it to
        --this player for a while (EotwForge.lua).
        lockedUntil = function(ctx)
            return EotwForge.LockedUntil()
        end,
        open = function(ctx) ctx.OpenGreatForge() end,
    },
    --The Destroyed Temple until the town restores it
    --(EotwRoster.TempleBuilt); then the Temple, where fallen heroes are raised.
    --Off the map until the player hears of it carousing (a tier 2 lead).
    {
        id = "temple",
        lead = "temple",
        label = function(ctx) return cond(EotwRoster.TempleBuilt(), T("eotw.locations.temple.label"), T("eotw.locations.temple_site.label")) end,
        icon = function(ctx) return cond(EotwRoster.TempleBuilt(), "phosphor/sun.png", "phosphor/hammer-fill.png") end,
        --PLACEHOLDER spot near the Graveyard (0.89, 0.86): check it against the map art.
        x = 0.80,
        y = 0.78,
        scene = TEMPLE_SCENES.site,
        --Hidden until the City lists its project, and when an admin hides it.
        hidden = function(ctx)
            return not EotwRoster.TempleBuilt() and EotwDowntime.GetProject("restore-temple") == nil
        end,
        open = function(ctx) ctx.OpenTemple() end,
    },
}

--The CITY_LOCATIONS row with this id.
--- @param id string
--- @return table
local function CityLocation(id)
    for _,loc in ipairs(CITY_LOCATIONS) do
        if loc.id == id then
            return loc
        end
    end
    error("EotW: no town location " .. id)
end

--Is this location off the map now: its lead not yet learned, or its own
--hidden test says so?
--- @param loc table
--- @param ctx table
--- @return boolean
local function LocationHidden(loc, ctx)
    if loc.lead ~= nil and not EotwLeads.Knows(loc.lead) then
        return true
    end
    return loc.hidden ~= nil and loc.hidden(ctx) == true
end

--Pulse a town node's halo three times: it has just appeared on the map.
--- @param node table
--- @param id string
local function BeckonNode(node, id)
    for i = 0, 2 do
        dmhub.Schedule(0.5 + i * 1.5, function()
            if mod.unloaded or node == nil or not node.valid then
                return
            end
            local halo = node:Get("eotwTownHalo-" .. id)
            if halo ~= nil then
                halo:PulseClass("beckon")
            end
        end)
    end
end

--Whether each lead-gated town location (CITY_LOCATIONS' `lead`) was known
--when last seen, { [locationid] = boolean }: a change to known beckons it.
--Reset each time the town opens.
local m_leadLocationsKnown = {}

--Style pack for gui.Check in the create dialog. The titlescreen's legacy
--cascade has no checkbox rules (they live in the themed default styles), so
--without these the check square never paints and the label wraps into a
--sliver. Same pattern and values as ModShare.lua's g_CheckboxStyles.
local g_CheckboxStyles = {
    {
        selectors = {"checkbox"},
        bgimage = true,
        flow = "horizontal",
        bgcolor = "clear",
        height = 30,
        width = "auto",
        minWidth = 200,
        hpad = 4,
    },
    {
        selectors = {"checkBackground"},
        bgimage = true,
        bgcolor = "#080B09",
        halign = "left",
        valign = "center",
        height = "70%",
        width = "100% height",
        rmargin = 6,
        borderColor = "#DFDFDF",
        borderWidth = 2,
    },
    {
        selectors = {"checkMark"},
        bgimage = true,
        bgcolor = "#CECECE",
        halign = "center",
        valign = "center",
        width = "50%",
        height = "50%",
    },
    {
        selectors = {"checkboxLabel"},
        halign = "left",
        valign = "center",
        textAlignment = "left",
        borderWidth = 0,
        width = "auto",
        height = "auto",
        fontSize = 18,
    },
}

--What EotW games are created with. The real starting module is
--codex-encounteroftheweek (Phase 5 -- not yet authored/published), so until
--it exists we stand in the Custom Campaign starter so created games are
--playable. Games live on the same server as the town (EotwRoster.GameBackend()).
local STARTING_MODULE = "mcdm-encounteroftheweek"

--Art for the standard game loading screen shown while entering an EotW game
--(and recorded as the game's cover art at create time). Same image the
--Delian Tomb adventure uses; update alongside the weekly encounter.
local LOADING_SCREEN_ART = "panels/backgrounds/delian-tomb-bg.png"

--The week's module ships one or more encounter maps: one named exactly
--this (the default) and any number named "<this>: <title>". The create-game
--dialog lists them and the choice rides on the lobby roster record as the
--map's NAME (ids change weekly; names do not). Mirrored by the publisher
--(tools/eotw_publish, is_encounter_map_name) and the game-side resolver in
--EncounterOfTheWeek/EncounterOfTheWeek.lua -- keep the three in step.
local ENCOUNTER_MAP_NAME = "Encounter"

--The party size an EotW game allows: Begin needs MIN_HEROES filled slots and
--a game holds at most MAX_HEROES. The lobby server enforces both
--(MIN_HEROES_TO_LAUNCH / SLOTS_TOTAL in cloudflare-game-server/src/lobby-core.ts);
--these only drive the UI, so keep them in step with it.
local MIN_HEROES = 4
local MAX_HEROES = 6

--How long to let the loading screen dissolve in before this screen ducks
--out from under it. The titlescreen's loading screen fades in over 0.3s
--(the "loadingScreen"/"create" style pair in CodexTitlescreen.lua); hiding
--any sooner makes the player watch this screen blink out and the loading
--art transition in over the bare titlescreen instead.
local LOADING_SCREEN_FADE_IN_SECONDS = 0.35

--Hero card geometry (3:4 portrait aspect, matching the character panel's
--portrait frame) and the entrance-animation timing for new heroes.
local HERO_CARD_WIDTH = 176
local HERO_CARD_HEIGHT = 235
local HERO_CARD_ASPECT = HERO_CARD_WIDTH / HERO_CARD_HEIGHT
local HERO_CARD_GROW_TIME = 0.3

--Portrait warm-up cadence (see the warm-up section below). The eligible
--set grows asynchronously -- the pregen snapshot lands after the screen
--opens, and its art has to be re-registered after returning from a game --
--so the warmer re-scans a few times rather than assuming one pass sees
--everything. It stops early once the pregen cache has landed and a pass
--finds nothing new.
local PORTRAIT_WARM_RESCAN_SECONDS = 2
local PORTRAIT_WARM_PASSES = 8
--Warming is amortized: mounting every portrait panel in one tick made the
--engine decode a dozen textures inside a single frame, which was most of
--the hitch a cold open used to show. A handful per tick spreads that over
--frames. The first pass now starts as soon as the screen is built, which
--is UNDER the loading veil: the veil waits for the warm-up to settle before
--it reveals (see PortraitWarmupSettled), so those decodes are spent on a
--deliberate loading screen instead of hitching a screen the player is
--already looking at.
local PORTRAIT_WARM_BATCH = 3
local PORTRAIT_WARM_BATCH_SECONDS = 0.05
local PORTRAIT_WARM_START_SECONDS = 0.05

--Opening the screen is not free: building the panel tree, connecting to
--the lobby and pulling the first textures cost a beat or two, and doing
--all of it inline meant the screen appeared and then froze mid-paint for
--a second or more. So a cheap veil (text only -- nothing that has to
--stream) goes up first, the real screen is built behind it, and the two
--cross-fade once the build has settled. Every delay below is measured
--from the moment the preceding step FINISHED -- ScheduleEvent is
--wall-clock, so a build that stalls the frame pushes the reveal back
--instead of uncovering a half-drawn screen.
local VEIL_FADE_IN_SECONDS = 0.12
--let the veil paint and finish fading in before the build stalls a frame.
local VEIL_BUILD_DELAY_SECONDS = 0.15
--after the build returns, a beat for layout before we start asking whether
--the screen's art has arrived.
local VEIL_SETTLE_SECONDS = 0.35
local VEIL_CROSSFADE_SECONDS = 0.3

--After that beat the veil WAITS for the screen's streamed art (the
--portraits, warmed by CreatePortraitWarmer) instead of revealing on a
--timer, so the texture decodes land behind the veil rather than hitching a
--screen the player is already looking at. Two escape hatches keep that
--from inheriting the worst case of the slowest -- or a never-arriving --
--image, which is exactly what sank the rejected Add-a-Hero cover: a
--stretch with NO progress at all counts as settled, and a hard deadline
--reveals regardless.
local VEIL_WAIT_POLL_SECONDS = 0.1
local VEIL_WAIT_IDLE_SECONDS = 0.5
local VEIL_WAIT_MAX_SECONDS = 4

--- the encounter pool ------------------------------------------------
--Every encounter a party can set out to face, for the Form a Party dialog.
--It comes from two kinds of module:
--  * the official module (STARTING_MODULE). Every EotW game is created from
--    it, because it carries the EotW and Monster AI codemods, the Start
--    keyword and the Hero Death rule. Its own encounter maps are in the pool.
--  * community "Encounter of the Week" modules: any module published Public
--    or Unlisted (both are in the index) with moduleType == EncounterOfTheWeek.MODULE_TYPE (the publish dialog,
--    DMHub Core Panels/ModShare.lua). When a party picks one of these, the
--    host installs that module on top of the official one during setup
--    (EncounterOfTheWeek/EncounterOfTheWeek.lua, EnsureEncounterModule).
--Both are read from module records -- contentSummary lists the maps and
--publishingProperties.eotwEncounters the "# Town Gate" text -- so listing
--the pool downloads no module content. A map counts only if it follows the
--encounter naming rule below.

EncounterOfTheWeek.OFFICIAL_MODULE = STARTING_MODULE
EncounterOfTheWeek.MODULE_TYPE = "eotw"

--nil until loaded; then the pool, a list of entries
--  { key, moduleid, mapName, title, official, moduleName, author, townGate }
--with the official module's first (its default map leading), then each
--community module's, grouped, modules ordered by name.
local m_encounters = nil
local m_encountersFetching = false
--key -> entry, for the same entries.
local m_encounterByKey = {}
--Every community EotW module the last fetch saw, pulled ones included, for
--the admin pool dialog: list of { moduleid, name, author, pulled, count }.
local m_poolModules = {}
--callbacks waiting on the fetch in flight (EncounterOfTheWeek.RefreshPool).
local m_poolCallbacks = {}

--The naming rule: exactly ENCOUNTER_MAP_NAME, or "ENCOUNTER_MAP_NAME: <title>".
function EncounterOfTheWeek.IsEncounterMapName(name)
    if type(name) ~= "string" then
        return false
    end
    return name == ENCOUNTER_MAP_NAME or name:sub(1, #ENCOUNTER_MAP_NAME + 2) == ENCOUNTER_MAP_NAME .. ": "
end

--A series part can have its own map: "Encounter: The Crypt (Part 2)". The
--town lists it as "Encounter: The Crypt", never as an encounter of its own.
--The game side and both publishers have copies of these two; keep them the same.
function EncounterOfTheWeek.PartMapName(seriesMapName, part)
    return string.format("%s (Part %d)", seriesMapName, part)
end

--The series map's name and the part, if `name` is a part map's name.
function EncounterOfTheWeek.SplitPartMapName(name)
    local base, number = string.match(name or "", "^(.-) %(Part (%d+)%)$")
    if base == nil or base == "" then
        return nil, nil
    end
    return base, tonumber(number)
end

--An encounter is named by a KEY string. For the official module it is the
--map name ("Encounter: Goblin Ambush"), which is all party records and
--completions carried before the pool existed. For a community module it is
--"<moduleid>|<map name>", so two modules can each ship an "Encounter".
--The key rides the party record (`encounter`), the game's state doc, the
--outcome log and the City's completions (one Victory per hero per key).
--The game side parses it with its own copy of ParseEncounterKey
--(EncounterOfTheWeek/EncounterOfTheWeek.lua); keep the two in step.
function EncounterOfTheWeek.EncounterKey(moduleid, mapName)
    if moduleid == nil or moduleid == "" or moduleid == STARTING_MODULE then
        return mapName
    end
    return moduleid .. "|" .. mapName
end

--A SERIES is one encounter map played as several encounters, unlocked one
--after another ("# Part N" scripts; see "Encounter series" in
--EncounterOfTheWeek.md). Its parts are keyed off the map's key: part 1 is the
--bare key, a later part adds "#<n>" ("Encounter: The Crypt#2"). Map names
--can never hold "#". The bare key also names the whole series: the schedule,
--the Proving Pits rows and votes all use it.
--key -> the series' key (the bare key), part number (1 when none).
function EncounterOfTheWeek.SplitPartKey(key)
    if type(key) ~= "string" then
        return key, 1
    end
    local base, number = key:match("^(.-)#(%d+)$")
    if base == nil then
        return key, 1
    end
    return base, math.max(1, tonumber(number) or 1)
end

--The key of a series' part n.
function EncounterOfTheWeek.PartKey(seriesKey, n)
    if n == nil or n <= 1 then
        return seriesKey
    end
    return string.format("%s#%d", seriesKey, n)
end

--key -> moduleid, map name, part. nil or "" is the official module's default map.
function EncounterOfTheWeek.ParseEncounterKey(key)
    if type(key) ~= "string" or key == "" then
        return STARTING_MODULE, ENCOUNTER_MAP_NAME, 1
    end
    local part
    key, part = EncounterOfTheWeek.SplitPartKey(key)
    local moduleid, mapName = key:match("^([^|]+)|(.+)$")
    if moduleid == nil then
        return STARTING_MODULE, key, part
    end
    return moduleid, mapName, part
end

--"Encounter: Goblin Ambush" -> "Goblin Ambush". The bare default map reads
--as its own name.
function EncounterOfTheWeek.MapTitle(mapName)
    if type(mapName) ~= "string" then
        return ENCOUNTER_MAP_NAME
    end
    return mapName:match("^" .. ENCOUNTER_MAP_NAME .. ":%s*(.+)$") or mapName
end

--A key as a player should read it: the official module's map names as they
--always were, and "<title> (<module name>)" for a community encounter. Uses
--the module id when the pool has not loaded (or no longer lists it).
--A series' part reads "<that> -- Part 2: The Ossuary".
function EncounterOfTheWeek.EncounterDisplayName(key)
    local moduleid, mapName = EncounterOfTheWeek.ParseEncounterKey(key)
    local seriesKey = EncounterOfTheWeek.SplitPartKey(key)
    local partName = EncounterOfTheWeek.PartName(key)
    local suffix = ""
    if partName ~= nil then
        suffix = " -- " .. partName
    end
    if moduleid == STARTING_MODULE then
        return mapName .. suffix
    end
    local entry = m_encounterByKey[seriesKey]
    local moduleName = moduleid
    if entry ~= nil and entry.moduleName ~= nil and entry.moduleName ~= "" then
        moduleName = entry.moduleName
    end
    local title = EncounterOfTheWeek.MapTitle(mapName)
    --a module named after its one encounter would read "X (X)".
    if moduleName == title then
        return title .. suffix
    end
    return string.format("%s (%s)%s", title, moduleName, suffix)
end

--The hover text on a part the author marked "Coming soon" without saying more.
local COMING_SOON_TEXT = "Coming soon."

--The parts of a series map from its module record's eotwEncounters entry:
--{ {number, title, townGate, mapName, comingSoon, comingSoonBoard}, ... }
--sorted by number, or nil when the map is not a series. mapName is set for a
--part on its own part map. Parts listed under comingSoonParts come back with
--comingSoon set to the hover text: as locked placeholders, or, for one marked
--gateOnly ("Coming soon at the Town Gate"), with comingSoonBoard "gate" and
--its townGate, mapName and restFree, so the Proving Pits can play it
--(see PartLockedOn).
--Read leniently: Firebase may hand a list back keyed "0", "1".
local function ReadSeriesParts(story)
    if type(story) ~= "table" then
        return nil
    end
    local parts = {}
    local numbers = {}
    for _, p in pairs(type(story.parts) == "table" and story.parts or {}) do
        if type(p) == "table" and tonumber(p.number) ~= nil then
            local title, townGate = nil, nil
            if type(p.title) == "string" and p.title ~= "" then
                title = p.title
            end
            if type(p.townGate) == "string" and p.townGate ~= "" then
                townGate = p.townGate
            end
            local mapName = nil
            if type(p.map) == "string" and p.map ~= "" then
                mapName = p.map
            end
            local number = math.floor(tonumber(p.number) or 0)
            numbers[number] = true
            parts[#parts+1] = { number = number, title = title, townGate = townGate, mapName = mapName, restFree = p.restFree == true }
        end
    end
    for _, p in pairs(type(story.comingSoonParts) == "table" and story.comingSoonParts or {}) do
        local number = type(p) == "table" and tonumber(p.number) or nil
        if number ~= nil and not numbers[math.floor(number)] then
            local title = nil
            if type(p.title) == "string" and p.title ~= "" then
                title = p.title
            end
            local text = COMING_SOON_TEXT
            if type(p.text) == "string" and p.text ~= "" then
                text = p.text
            end
            local part = { number = math.floor(number), title = title, comingSoon = text }
            --"Coming soon at the Town Gate": locked at the Gate only, so it
            --carries what the Proving Pits need to play it.
            if p.gateOnly == true then
                part.comingSoonBoard = "gate"
                if type(p.townGate) == "string" and p.townGate ~= "" then
                    part.townGate = p.townGate
                end
                if type(p.map) == "string" and p.map ~= "" then
                    part.mapName = p.map
                end
                part.restFree = p.restFree == true
            end
            parts[#parts+1] = part
        end
    end
    if #parts == 0 then
        return nil
    end
    table.sort(parts, function(a, b) return a.number < b.number end)
    return parts
end

--A series' part n as the pool lists it ({number, title, townGate}), or nil.
--key may name any part of the series; n defaults to the part it names.
function EncounterOfTheWeek.GetPart(key, n)
    local seriesKey, part = EncounterOfTheWeek.SplitPartKey(key)
    local entry = m_encounterByKey[seriesKey or ""]
    if entry == nil or entry.parts == nil then
        return nil
    end
    for _, p in ipairs(entry.parts) do
        if p.number == (n or part) then
            return p
        end
    end
    return nil
end

--"Part 2: The Ossuary" (or "Part 2") for a key naming a series' part --
--part 1 too, which shares the series' bare key -- else nil (not a series,
--or the pool has not loaded).
function EncounterOfTheWeek.PartName(key)
    local p = EncounterOfTheWeek.GetPart(key)
    if p == nil then
        return nil
    end
    if p.title ~= nil then
        return T("eotw.series.part_titled", { number = p.number, title = p.title })
    end
    return T("eotw.series.part", { number = p.number })
end

--Is this part (an entry from GetPart) locked as "Coming soon" on this board
--("gate" or "practice")? A plain mark locks both boards; one marked
--"Coming soon at the Town Gate" (comingSoonBoard "gate") only the Gate.
function EncounterOfTheWeek.PartLockedOn(entry, board)
    if entry == nil or entry.comingSoon == nil then
        return false
    end
    return entry.comingSoonBoard ~= "gate" or board == "gate"
end

--May this account form a party for this key? Part 1 of a series (and any
--encounter that is not a series) always; part n while part n-1 is OPEN on
--the same board: won by the account since its last respite
--(EotwRoster.PartOpen; Catching Breath keeps it open). At the Town Gate any
--of its heroes' wins count, in the Proving Pits its practice wins. A Proving
--Pits win does not carry over to the Gate. A part marked "Coming soon" stays
--locked for everyone; one marked "Coming soon at the Town Gate" only at the
--Gate (the Proving Pits unlock it as usual).
--Returns true, or false + the reason to show.
function EncounterOfTheWeek.PartUnlocked(key)
    local seriesKey, part = EncounterOfTheWeek.SplitPartKey(key)
    local entry = EncounterOfTheWeek.GetPart(key)
    if entry ~= nil and EncounterOfTheWeek.PartLockedOn(entry, EncounterOfTheWeek.PartBoard(key)) then
        return false, entry.comingSoon
    end
    if part <= 1 then
        return true
    end
    local previous = EncounterOfTheWeek.PartKey(seriesKey, part - 1)
    local won = EncounterOfTheWeek.PartWon(previous)
    local open = EotwRoster.PartOpen(previous, EncounterOfTheWeek.PartBoard(previous))
    --a city from before the respite rule sends no open parts: any win counts.
    --So does a part whose script says "Rest does not lock this part".
    if open == nil or (entry ~= nil and entry.restFree) then
        open = won
    end
    if open then
        return true
    end
    if won then
        return false, T("eotw.series.part_closed_by_respite", { part = part - 1 })
    end
    return false, T("eotw.series.part_locked", { part = part - 1 })
end

--The board a key is played from, as the city files its open parts: "practice"
--in the Proving Pits, else "gate". Decided per part: a scheduled series' part
--marked "Coming soon at the Town Gate" plays in the Pits (IsDangerRoomEncounter).
function EncounterOfTheWeek.PartBoard(key)
    if EncounterOfTheWeek.IsDangerRoomEncounter(key) then
        return "practice"
    end
    return "gate"
end

--Has this account won this part on the board it is played from?
function EncounterOfTheWeek.PartWon(key)
    if EncounterOfTheWeek.IsDangerRoomEncounter(key) then
        return EotwRoster.PracticeWon(key)
    end
    return EotwRoster.AccountCompleted(key)
end

--Challenge Mode: an especially lethal version of every encounter (and of
--every series part), offered once the normal mode is won on the board it is
--played from -- the same rule as a series' next part. Winning it is a
--completion of its own under this key; the City builds the same one
--(challengeKey in cloudflare-game-server/src/city-core.ts).
local CHALLENGE_KEY_SUFFIX = "!challenge"

--The completion key for winning this encounter's (or part's) Challenge Mode.
function EncounterOfTheWeek.ChallengeKey(key)
    return tostring(key or "") .. CHALLENGE_KEY_SUFFIX
end

--May this account set out for this encounter's Challenge Mode? Once it has
--won the normal mode: at the Town Gate any of its heroes' wins, in the
--Proving Pits its practice wins.
function EncounterOfTheWeek.ChallengeUnlocked(key)
    if type(key) ~= "string" or key == "" then
        return false
    end
    return EncounterOfTheWeek.PartWon(key)
end

--Deadly Mode: Challenge Mode with every monster one Level higher, one more
--Victory than Challenge, and lethal (a hero who falls dies; in the Proving
--Pits it is practice like the rest). Offered for an encounter once its
--Challenge Mode is won, and on the Great Forge's siege board.
--Winning it is a completion of its own under this key, as the City builds it
--(deadlyKey in city-core.ts); a Deadly party record carries challenge too.
function EncounterOfTheWeek.DeadlyKey(key)
    return tostring(key or "") .. "!deadly"
end

--May this account set out for this encounter's Deadly Mode? Once it has won
--its Challenge Mode: at the Town Gate any of its heroes' challenge wins, in
--the Proving Pits its practice challenge wins (the town records those under
--the challenge key, MaybeShowDebrief).
function EncounterOfTheWeek.DeadlyUnlocked(key)
    if type(key) ~= "string" or key == "" then
        return false
    end
    --Pick the board from the plain key: the "!challenge" key is never on the
    --schedule, so PartWon would always read it as a Proving Pits encounter.
    local challenge = EncounterOfTheWeek.ChallengeKey(key)
    if EncounterOfTheWeek.IsDangerRoomEncounter(key) then
        return EotwRoster.PracticeWon(challenge)
    end
    return EotwRoster.AccountCompleted(challenge)
end

--The Great Forge's siege fight (city-core.ts GREAT_FORGE_SIEGE_ENCOUNTER):
--the encounter key the City names in the project's listing, or the one it
--ships with before the first listing. It is fought only from the Forge's
--own party board, never at the Gate or in the Proving Pits.
EncounterOfTheWeek.SIEGE_ENCOUNTER_DEFAULT = "erekgita-demonportal|Encounter: Demon Portal"

function EncounterOfTheWeek.SiegeEncounterKey()
    local siege = nil
    if EotwDowntime ~= nil and EotwDowntime.Siege ~= nil then
        siege = EotwDowntime.Siege("build-great-forge")
    end
    if siege ~= nil and type(siege.encounter) == "string" and siege.encounter ~= "" then
        return siege.encounter
    end
    return EncounterOfTheWeek.SIEGE_ENCOUNTER_DEFAULT
end

--Is this the siege fight's encounter (plain, Challenge or Deadly)?
function EncounterOfTheWeek.IsSiegeEncounter(key)
    if type(key) ~= "string" or key == "" then
        return false
    end
    return EncounterOfTheWeek.SplitPartKey(key) == EncounterOfTheWeek.SiegeEncounterKey()
end

--Casual Mode's colours: the difficulty slider's track, and its text (the
--slider's level name, the party's Casual note).
EncounterOfTheWeek.CASUAL_COLOR = "#5f9e6e"
EncounterOfTheWeek.CASUAL_TEXT_COLOR = "#8fcf9c"

--A party record's encounter name with its mode: "Goblin Ambush (Challenge
--Mode)", "Demon Portal (Deadly Mode)", "Goblin Ambush (Casual Mode)".
function EncounterOfTheWeek.WithModeSuffix(record, name)
    if record ~= nil and record.deadly == true and record.challenge == true then
        return T("eotw.party.deadly_suffix", { encounter = name })
    elseif record ~= nil and record.challenge == true then
        return T("eotw.party.challenge_suffix", { encounter = name })
    elseif record ~= nil and record.casual == true then
        return T("eotw.party.casual_suffix", { encounter = name })
    end
    return name
end

--The location each party board belongs to (the town's PartyMode).
EncounterOfTheWeek.PARTY_LOCATIONS = { gate = "gate", danger = "danger", forge = "greatforge" }

--The board an encounter key is played on, as analytics name it.
function EncounterOfTheWeek.AnalyticsBoard(key)
    if type(key) == "string" and EncounterOfTheWeek.IsSiegeEncounter(key) then
        return "forge"
    end
    if type(key) == "string" and EncounterOfTheWeek.IsDangerRoomEncounter(key) then
        return "pits"
    end
    return "gate"
end

--The part a party for this series should set out for by default: the first
--unlocked part this account has not won yet, else the last unlocked one. key
--may name any part; returns a part key (key itself when not a series).
--board ("gate" or "practice", default the board key is played from) skips
--parts played on the other one, so the Proving Pits never pick a Gate part.
function EncounterOfTheWeek.NextPartKey(key, board)
    local seriesKey = EncounterOfTheWeek.SplitPartKey(key)
    local entry = m_encounterByKey[seriesKey or ""]
    if entry == nil or entry.parts == nil then
        return key
    end
    board = board or EncounterOfTheWeek.PartBoard(key)
    local last = nil
    for _, p in ipairs(entry.parts) do
        local partKey = EncounterOfTheWeek.PartKey(seriesKey, p.number)
        if EncounterOfTheWeek.PartBoard(partKey) == board then
            --the board's first part, even locked, so the dialog can say why.
            last = last or partKey
            if not EncounterOfTheWeek.PartUnlocked(partKey) then
                break
            end
            last = partKey
            if not EncounterOfTheWeek.PartWon(partKey) then
                return partKey
            end
        end
    end
    return last or key
end

--The series parts a respite would close (or, given the city's closedParts,
--did close): for each open part (EotwRoster.OpenParts, or `list` =
--{ {board, encounter}, ... }) whose series has a playable next part on that
--board, { series, won, next } -- the series' title and the two part names.
function EncounterOfTheWeek.PartsHeldOpen(list)
    if list == nil then
        list = {}
        for _, board in ipairs({ "gate", "practice" }) do
            for _, key in ipairs(EotwRoster.OpenParts(board)) do
                list[#list+1] = { board = board, encounter = key }
            end
        end
    end
    local result = {}
    for _, item in ipairs(list) do
        local key = type(item) == "table" and item.encounter or nil
        if type(key) == "string" and EncounterOfTheWeek.PartBoard(key) == item.board then
            local seriesKey, part = EncounterOfTheWeek.SplitPartKey(key)
            local nextPart = EncounterOfTheWeek.GetPart(seriesKey, part + 1)
            local nextKey = EncounterOfTheWeek.PartKey(seriesKey, part + 1)
            --a rest-free next part stays unlocked, so the inn has nothing to warn about.
            --The next part's own board: a Gate win can hold open a Pits part.
            if nextPart ~= nil and not nextPart.restFree
                and not EncounterOfTheWeek.PartLockedOn(nextPart, EncounterOfTheWeek.PartBoard(nextKey)) then
                result[#result+1] = {
                    series = EncounterOfTheWeek.EncounterTitle(seriesKey),
                    won = EncounterOfTheWeek.PartName(key),
                    next = EncounterOfTheWeek.PartName(nextKey),
                    nextKey = nextKey,
                }
            end
        end
    end
    return result
end

--Author previews: moduleid -> { maps, eotwEncounters }, shown in town in
--place of what the module has published. Nothing is uploaded, and it is
--gone when the app restarts.
local m_stagedModules = {}

--The pool entries one module record offers, default map first, then by title.
local function ModuleEncounters(info, moduleid)
    local official = moduleid == STARTING_MODULE
    local summary, published, name, author = nil, nil, nil, nil
    pcall(function() summary = info.contentSummary end)
    pcall(function() published = info.publishingProperties.eotwEncounters end)
    --an admin's difficulty notches, { [map name] = n } (SetEncounterNotch).
    local notches = nil
    pcall(function() notches = info.publishingProperties.eotwNotches end)
    local staged = m_stagedModules[moduleid]
    if staged ~= nil then
        summary = { { type = "map", items = staged.maps or {} } }
        published = staged.eotwEncounters
    end
    pcall(function() name = info.name end)
    pcall(function() author = info.authorid end)
    --published from this account: its creator reads the Proving Pits feedback.
    local ours = false
    pcall(function() ours = info.ourModule == true end)

    local result = {}
    local seen = {}
    for _,entry in ipairs(summary or {}) do
        local kind = string.lower(tostring(entry.type or ""))
        if kind == "map" or kind == "maps" then
            for _,mapItem in ipairs(entry.items or {}) do
                --A part map is listed once, under its series' name.
                local item = EncounterOfTheWeek.SplitPartMapName(mapItem) or mapItem
                if EncounterOfTheWeek.IsEncounterMapName(item) and not seen[item] then
                    seen[item] = true
                    local townGate = nil
                    local story = type(published) == "table" and published[item] or nil
                    if type(story) == "table" and type(story.townGate) == "string" and story.townGate ~= "" then
                        townGate = story.townGate
                    end
                    --a series lists its parts (nil otherwise).
                    local parts = ReadSeriesParts(story)
                    result[#result+1] = {
                        key = EncounterOfTheWeek.EncounterKey(moduleid, item),
                        moduleid = moduleid,
                        mapName = item,
                        title = EncounterOfTheWeek.MapTitle(item),
                        official = official,
                        moduleName = name,
                        author = author,
                        townGate = townGate,
                        ours = ours,
                        parts = parts,
                        notch = math.floor(tonumber(type(notches) == "table" and notches[item] or nil) or 0),
                    }
                end
            end
        end
    end
    table.sort(result, function(a, b)
        if (a.mapName == ENCOUNTER_MAP_NAME) ~= (b.mapName == ENCOUNTER_MAP_NAME) then
            return a.mapName == ENCOUNTER_MAP_NAME
        end
        return a.title < b.title
    end)
    return result
end

--A community module record's pool standing: "pool" if its encounters are
--offered, "pulled" if an admin took it out, or nil if it does not belong
--(not an EotW module, not Public, deleted or deprecated). The index the
--candidates come from is an incrementally updated local cache that never
--hears about a module leaving it, so this is always asked of a fresh record.
local function PoolStanding(info)
    local standing = nil
    pcall(function()
        if info.moduleType ~= EncounterOfTheWeek.MODULE_TYPE or not info.published or info.deleted or info.deprecated then
            return
        end
        if info.publishingProperties.eotwPulled == true then
            standing = "pulled"
        else
            standing = "pool"
        end
    end)
    return standing
end

--Kick off (or re-kick after a failure) the pool fetch. Safe to call any
--time; no-ops while a fetch is in flight or once loaded, unless force.
function EncounterOfTheWeek.CacheEncounters(force)
    if m_encountersFetching then
        return
    end
    if m_encounters ~= nil and not force then
        return
    end
    if module.DownloadModuleInfo == nil then
        m_encounters = {}
        return
    end

    m_encountersFetching = true

    local officialEntries = nil
    --moduleid -> { info, standing, entries } for each community module.
    local community = {}
    --one for the official record and one for the index query; each
    --community record fetched adds one.
    local pending = 2

    local Finish = function()
        pending = pending - 1
        if pending > 0 then
            return
        end
        m_encountersFetching = false
        local callbacks = m_poolCallbacks
        m_poolCallbacks = {}
        if mod.unloaded then
            return
        end

        if officialEntries ~= nil then
            local list = {}
            for _,entry in ipairs(officialEntries) do
                list[#list+1] = entry
            end

            local modules = {}
            for moduleid,c in pairs(community) do
                local name = nil
                pcall(function() name = c.info.name end)
                local author = nil
                pcall(function() author = c.info.authorid end)
                modules[#modules+1] = {
                    moduleid = moduleid,
                    name = name or moduleid,
                    author = author,
                    pulled = c.standing == "pulled",
                    count = #c.entries,
                    entries = c.entries,
                }
            end
            table.sort(modules, function(a, b)
                if a.name ~= b.name then
                    return a.name < b.name
                end
                return a.moduleid < b.moduleid
            end)
            for _,m in ipairs(modules) do
                if not m.pulled then
                    for _,entry in ipairs(m.entries) do
                        list[#list+1] = entry
                    end
                end
                m.entries = nil
            end

            local byKey = {}
            for _,entry in ipairs(list) do
                byKey[entry.key] = entry
            end
            m_encounters = list
            m_encounterByKey = byKey
            m_poolModules = modules
            printf("EotW: the pool holds %d encounter(s): %d official, the rest from %d community module(s)", #list, #officialEntries, #modules)
        end
        --else the official record failed: m_encounters stays as it was
        --(nil on a first fetch), so the next open retries.

        for _,callback in ipairs(callbacks) do
            callback()
        end
    end

    module.DownloadModuleInfo{
        moduleid = STARTING_MODULE,
        success = function(info)
            officialEntries = ModuleEncounters(info, STARTING_MODULE)
            Finish()
        end,
        failure = function(msg)
            printf("EotW: could not fetch the official module record for the encounter pool: %s", tostring(msg))
            Finish()
        end,
    }

    module.QueryModuleIndex{
        index = "all",
        success = function(index)
            local ids = {}
            index:Search{
                text = "",
                maxResults = 1000000,
                success = function(result)
                    for _,item in ipairs(result.items or {}) do
                        local moduleType, id = nil, nil
                        pcall(function()
                            moduleType = item.moduleType
                            id = item.fullid
                        end)
                        if moduleType == EncounterOfTheWeek.MODULE_TYPE and type(id) == "string" and id ~= STARTING_MODULE then
                            ids[#ids+1] = id
                        end
                    end
                end,
            }
            pending = pending + #ids
            for _,id in ipairs(ids) do
                module.DownloadModuleInfo{
                    moduleid = id,
                    success = function(info)
                        local standing = PoolStanding(info)
                        if standing ~= nil then
                            community[id] = { info = info, standing = standing, entries = ModuleEncounters(info, id) }
                        end
                        Finish()
                    end,
                    failure = function(msg)
                        printf("EotW: could not fetch pool module %s: %s", id, tostring(msg))
                        Finish()
                    end,
                }
            end
            Finish()
        end,
        failure = function(msg)
            printf("EotW: could not query the module index for the encounter pool: %s", tostring(msg))
            Finish()
        end,
    }
end

--Developer tool: show a module in town as it would look after its next
--publish. Pass nil to clear it. Parties still play the published version.
function EncounterOfTheWeek.StagePoolModule(moduleid, staged)
    if not dmhub.GetSettingValue("dev") then
        printf("EotW: staging a module preview needs developer mode")
        return
    end
    m_stagedModules[moduleid] = staged
    EncounterOfTheWeek.RefreshPool()
end

--Re-fetch the pool now (it is otherwise fetched once per app run), then
--call callback() when it lands. Used by the admin pool dialog, and by Form a
--Party so a module published since the town opened shows up.
function EncounterOfTheWeek.RefreshPool(callback)
    if callback ~= nil then
        m_poolCallbacks[#m_poolCallbacks+1] = callback
    end
    EncounterOfTheWeek.CacheEncounters(true)
end

--nil while unavailable/loading; otherwise the pool's entries (see m_encounters).
function EncounterOfTheWeek.GetEncounters()
    EncounterOfTheWeek.CacheEncounters()
    return m_encounters
end

--The pool entry for a key, or nil (not loaded, pulled, or unknown). A
--series' part key gives the series' entry.
function EncounterOfTheWeek.GetEncounter(key)
    if key == nil or key == "" then
        key = ENCOUNTER_MAP_NAME
    end
    return m_encounterByKey[EncounterOfTheWeek.SplitPartKey(key)]
end

--Every community EotW module the last fetch saw, pulled ones included:
--a list of { moduleid, name, author, pulled, count }.
function EncounterOfTheWeek.GetPoolModules()
    return m_poolModules
end

--An encounter's backstory (its script's "# Town Gate" text), or nil. key is
--an encounter key as the party record carries it; "" or nil is the default map.
--A series' part has its own; the bare key is part 1's.
function EncounterOfTheWeek.GetTownGateText(key)
    local part = EncounterOfTheWeek.GetPart(key)
    if part ~= nil then
        return part.townGate
    end
    local entry = EncounterOfTheWeek.GetEncounter(key)
    if entry == nil then
        return nil
    end
    return entry.townGate
end

--- the week's schedule ------------------------------------------------
--One encounter at a time is THE Encounter of the Week. The Town Gate offers
--it, and the past ones, and nothing else. Every other community encounter in
--the pool plays in the Proving Pits, for practice. Official-module maps that
--are not on the schedule (Angry Dwarves) are retired: offered nowhere. The
--schedule lives in the City (/city/week = {week, current, past, since}, keys
--as above); an admin rotates it with EncounterOfTheWeek.SetWeek, from the
--Codex menu's "Encounter of the Week..." dialog, or with the city's
--/admin/city/blackbottom/week route.

--A key as the schedule stores it: "" / nil is the official default map, and
--a series' part is its series (the schedule holds whole series).
local function NormalizeKey(key)
    if key == nil or key == "" then
        return ENCOUNTER_MAP_NAME
    end
    return (EncounterOfTheWeek.SplitPartKey(key))
end

--The schedule, or nil before the city has one (or before the town connected).
function EncounterOfTheWeek.GetWeek()
    local conn = EotwRoster.Connection()
    if conn == nil then
        return nil
    end
    local week = conn:GetPath("/city/week")
    if type(week) ~= "table" or type(week.current) ~= "string" or week.current == "" then
        return nil
    end
    return week
end

--This week's encounter key, or nil.
function EncounterOfTheWeek.CurrentEncounterKey()
    local week = EncounterOfTheWeek.GetWeek()
    if week == nil then
        return nil
    end
    return week.current
end

--The earlier Encounters of the Week, newest first.
function EncounterOfTheWeek.PastEncounterKeys()
    local week = EncounterOfTheWeek.GetWeek()
    local result = {}
    if week ~= nil and type(week.past) == "table" then
        for _,key in ipairs(week.past) do
            if type(key) == "string" and key ~= week.current then
                result[#result+1] = key
            end
        end
    end
    return result
end

--Every Encounter of the Week up to this week, newest first: this week's,
--then the past ones. Each entry is {key, week}: week counts from 1 for the
--oldest, so week N offers N encounters. (The city's own week counter also
--counts re-sets and repairs, so it can run ahead of the list.)
function EncounterOfTheWeek.ScheduledEncounters()
    local week = EncounterOfTheWeek.GetWeek()
    if week == nil then
        return {}
    end
    local keys = { week.current }
    for _,key in ipairs(EncounterOfTheWeek.PastEncounterKeys()) do
        keys[#keys+1] = key
    end
    local result = {}
    for i,key in ipairs(keys) do
        result[i] = { key = key, week = #keys - i + 1 }
    end
    return result
end

--Has any of this account's heroes defeated this scheduled encounter? A series
--counts once every part played at the Town Gate is won; parts still "Coming
--soon" there, or played only in the Proving Pits, do not count. Before the
--pool has loaded a series reads as its first part.
function EncounterOfTheWeek.AccountDefeated(key)
    local entry = EncounterOfTheWeek.GetEncounter(key)
    local parts = entry ~= nil and entry.parts or nil
    if parts == nil then
        return EotwRoster.AccountCompleted(key)
    end
    for _,p in ipairs(parts) do
        local partKey = EncounterOfTheWeek.PartKey(key, p.number)
        if not EncounterOfTheWeek.PartLockedOn(p, "gate") and EncounterOfTheWeek.PartBoard(partKey) == "gate"
                and not EotwRoster.AccountCompleted(partKey) then
            return false
        end
    end
    return true
end

--The encounter the Town Gate presents to this account: the newest Encounter
--of the Week it has not defeated, or this week's once it has defeated them
--all. Returns key, week number (see ScheduledEncounters); nil before a week
--is set.
function EncounterOfTheWeek.GatePresentedEncounter()
    local scheduled = EncounterOfTheWeek.ScheduledEncounters()
    if #scheduled == 0 then
        return nil
    end
    for _,s in ipairs(scheduled) do
        if not EncounterOfTheWeek.AccountDefeated(s.key) then
            return s.key, s.week
        end
    end
    return scheduled[1].key, scheduled[1].week
end

--Is this the Encounter of the Week, or a past one?
function EncounterOfTheWeek.IsScheduledEncounter(key)
    key = NormalizeKey(key)
    if key == EncounterOfTheWeek.CurrentEncounterKey() then
        return true
    end
    for _,past in ipairs(EncounterOfTheWeek.PastEncounterKeys()) do
        if past == key then
            return true
        end
    end
    return false
end

--Does this encounter (or series part) play in the Proving Pits? A community
--encounter that has never been an Encounter of the Week does; so does a
--scheduled series' part marked "Coming soon at the Town Gate", which the Gate
--holds back -- the Pits are the only place to try it.
function EncounterOfTheWeek.IsDangerRoomEncounter(key)
    --the Forge's siege is fought at the Forge, whatever module holds it.
    if EncounterOfTheWeek.IsSiegeEncounter(key) then
        return false
    end
    local moduleid = EncounterOfTheWeek.ParseEncounterKey(key)
    if moduleid == STARTING_MODULE then
        return false
    end
    if not EncounterOfTheWeek.IsScheduledEncounter(key) then
        return true
    end
    local part = EncounterOfTheWeek.GetPart(key)
    return part ~= nil and part.comingSoon ~= nil and part.comingSoonBoard == "gate"
end

--The part keys of a series that the Proving Pits play although the series
--itself is on the schedule (see IsDangerRoomEncounter); empty for any other
--entry.
function EncounterOfTheWeek.PitsOnlyPartKeys(entry)
    local result = {}
    if entry == nil or entry.parts == nil or EncounterOfTheWeek.IsDangerRoomEncounter(entry.key) then
        return result
    end
    for _, p in ipairs(entry.parts) do
        local partKey = EncounterOfTheWeek.PartKey(entry.key, p.number)
        if EncounterOfTheWeek.IsDangerRoomEncounter(partKey) then
            result[#result+1] = partKey
        end
    end
    return result
end

--The key a Proving Pits debrief is filed under. A series is voted on as a
--whole (its bare key), except a scheduled series, whose Pits parts are each
--filed under their own key: the series itself is not a Proving Pits encounter.
function EncounterOfTheWeek.DebriefKey(key)
    local seriesKey = EncounterOfTheWeek.SplitPartKey(key)
    if EncounterOfTheWeek.IsScheduledEncounter(seriesKey) then
        return key
    end
    return seriesKey
end

--The pool's Proving Pits encounters, grouped by module as the pool lists them.
--A scheduled series is listed when some of its parts play there.
function EncounterOfTheWeek.GetDangerRoomEncounters()
    local result = {}
    for _,entry in ipairs(EncounterOfTheWeek.GetEncounters() or {}) do
        if EncounterOfTheWeek.IsDangerRoomEncounter(entry.key) or #EncounterOfTheWeek.PitsOnlyPartKeys(entry) > 0 then
            result[#result+1] = entry
        end
    end
    return result
end

--An encounter's title ("Goblin Ambush"), whether or not the pool lists it.
function EncounterOfTheWeek.EncounterTitle(key)
    local entry = EncounterOfTheWeek.GetEncounter(key)
    if entry ~= nil then
        return entry.title
    end
    local _, mapName = EncounterOfTheWeek.ParseEncounterKey(key)
    return EncounterOfTheWeek.MapTitle(mapName)
end

--"From the module <name> by <author>" for a community encounter, else nil.
function EncounterOfTheWeek.EncounterCredit(key)
    local entry = EncounterOfTheWeek.GetEncounter(key)
    if entry == nil or entry.official then
        return nil
    end
    if entry.author ~= nil and entry.author ~= "" then
        return T("eotw.encounter.credit_by", { module = entry.moduleName or entry.moduleid, author = entry.author })
    end
    return T("eotw.encounter.credit", { module = entry.moduleName or entry.moduleid })
end

--One request to the city: over the town's connection while the town is
--open, otherwise over a short-lived connection of its own (so the admin
--calls below also work from a game, or over MCP from a script or skill).
--callback(ok, resultOrMessage).
local function CityRequest(action, args, callback)
    local conn = EotwRoster.Connection()
    if conn ~= nil and conn.connected then
        conn:Request{
            action = action,
            args = args,
            success = function(result) callback(true, result) end,
            error = function(message) callback(false, message) end,
        }
        return
    end
    local lobbiesApi = rawget(_G, "lobbies")
    if lobbiesApi == nil then
        callback(false, "this build has no lobbies API")
        return
    end
    local own = lobbiesApi:Connect(LOBBY_ID, EotwRoster.CityOptions())
    dmhub.Coroutine(function()
        --requests fail while the connection is still opening; give it ~30s.
        for _ = 1, 300 do
            if mod.unloaded or own.connected then
                break
            end
            coroutine.yield(0.1)
        end
        if mod.unloaded or not own.connected then
            own:Disconnect()
            callback(false, "could not reach the city")
            return
        end
        own:Request{
            action = action,
            args = args,
            success = function(result)
                own:Disconnect()
                callback(true, result)
            end,
            error = function(message)
                own:Disconnect()
                callback(false, message)
            end,
        }
    end)
end

EncounterOfTheWeek.CityRequest = CityRequest

--Admin: make `key` the Encounter of the Week. The current one moves to the
--past and the week's nominations start over (the city's set-week, which
--checks the caller is a city admin). callback(ok, resultOrMessage), optional.
function EncounterOfTheWeek.SetWeek(key, callback)
    CityRequest("set-week", { current = NormalizeKey(key) }, function(ok, result)
        if ok then
            printf("EotW: the Encounter of the Week is now %s", NormalizeKey(key))
        else
            printf("EotW: could not set the Encounter of the Week: %s", tostring(result))
        end
        if callback ~= nil then
            callback(ok, result)
        end
    end)
end

--Admin: the weekly assessment from the city: { week, encounters = {
--{encounter, up, down, plays, feedback = {{name, userid, vote, feedback, at}}} },
--nominations = { {encounter, count, userids} } }. callback(ok, reportOrMessage).
function EncounterOfTheWeek.DangerReport(callback)
    CityRequest("danger-report", nil, callback)
end

--Admin: take a community module out of the pool (pulled = true) or put it
--back. Flips publishingProperties.eotwPulled on the module's own record; the
--database rules let an admin write any module record, and the author's next
--publish keeps the flag (the publish dialog only rewrites the properties it
--owns). callback(ok, message) when done.
function EncounterOfTheWeek.SetModulePulled(moduleid, pulled, callback)
    module.DownloadModuleInfo{
        moduleid = moduleid,
        success = function(info)
            local ok, err = pcall(function()
                info.publishingProperties.eotwPulled = cond(pulled, true, nil)
                info:Upload{
                    success = function()
                        printf("EotW: module %s %s the encounter pool", moduleid, cond(pulled, "pulled from", "restored to"))
                        if callback ~= nil then
                            callback(true)
                        end
                    end,
                    failure = function(msg)
                        if callback ~= nil then
                            callback(false, msg)
                        end
                    end,
                }
            end)
            if not ok and callback ~= nil then
                callback(false, tostring(err))
            end
        end,
        failure = function(msg)
            if callback ~= nil then
                callback(false, msg)
            end
        end,
    }
end

--The author: take their own module out of the encounter pool by making it
--Private, exactly as choosing Private under Listing Status in the publish
--dialog does (published off, the EotW Unlisted flag cleared; Upload then
--drops it from /ModuleIndex). Publishing it again as Public or Unlisted puts
--it back. Unlike an admin's eotwPulled this is the author's own choice, so it
--does not survive their next publish. callback(ok, message) when done.
function EncounterOfTheWeek.WithdrawModule(moduleid, callback)
    local function Fail(msg)
        if callback ~= nil then
            callback(false, msg)
        end
    end
    module.DownloadModuleInfo{
        moduleid = moduleid,
        success = function(info)
            local ok, err = pcall(function()
                if not info.ourModule then
                    Fail("not your module")
                    return
                end
                info.published = false
                info.publishingProperties.eotwUnlisted = nil
                info:Upload{
                    success = function()
                        printf("EotW: module %s withdrawn from the encounter pool by its author", moduleid)
                        if callback ~= nil then
                            callback(true)
                        end
                    end,
                    failure = Fail,
                }
            end)
            if not ok then
                Fail(tostring(err))
            end
        end,
        failure = Fail,
    }
end

--Admins can set an encounter this many notches harder or easier, at most.
EncounterOfTheWeek.MAX_NOTCHES = 3

--Admin: play an encounter `notch` difficulty notches harder (negative:
--easier; 0: as authored). Each notch is what Challenge Mode adds (see
--EncounterOfTheWeekGame.Notches). Stored on the module's own record as
--publishingProperties.eotwNotches[mapName], like eotwPulled, so it needs no
--server change; games formed from then on play it, games already under way
--keep the difficulty they began with. callback(ok, message) when done.
function EncounterOfTheWeek.SetEncounterNotch(moduleid, mapName, notch, callback)
    local max = EncounterOfTheWeek.MAX_NOTCHES
    notch = math.max(-max, math.min(max, math.floor(tonumber(notch) or 0)))
    module.DownloadModuleInfo{
        moduleid = moduleid,
        success = function(info)
            local ok, err = pcall(function()
                local notches = info.publishingProperties.eotwNotches
                if type(notches) ~= "table" then
                    notches = {}
                end
                notches[mapName] = cond(notch ~= 0, notch, nil)
                info.publishingProperties.eotwNotches = cond(next(notches) ~= nil, notches, nil)
                info:Upload{
                    success = function()
                        printf("EotW: %s / %s now plays %+d difficulty notch(es)", moduleid, mapName, notch)
                        if callback ~= nil then
                            callback(true)
                        end
                    end,
                    failure = function(msg)
                        if callback ~= nil then
                            callback(false, msg)
                        end
                    end,
                }
            end)
            if not ok and callback ~= nil then
                callback(false, tostring(err))
            end
        end,
        failure = function(msg)
            if callback ~= nil then
                callback(false, msg)
            end
        end,
    }
end

-- pregen hero cache ------------------------------------------------
--The codex-encounteroftheweek module ships premade heroes as module
--characters. We eagerly download its content snapshot (engine API
--module.DownloadModuleSnapshot; the snapshot is permanently disk-cached,
--so this is one network fetch per module version) and keep a light list
--for the slot-filling picker.

local PREGEN_MODULE_ID = "mcdm-encounteroftheweek"

--nil until loaded; then a sorted list of {id, name, className, ancestry, level}.
local m_pregens = nil
--tokens from the snapshot keyed by id, for later use (portraits, launch).
local m_pregenTokens = nil
local m_pregensFetching = false

--Pregens from the player's Hero modules (see "Hero module pregens" below).
--nil until loaded; then a sorted list of {id, name, className, ancestry, level, source}.
local m_heroPregens = nil
local m_heroPregenTokens = {}
--moduleid -> {token, version}: one of its pregens, to tell when its art needs registering again.
local m_heroPregenArtSample = {}
--the installed Hero modules the cache was built from (InstalledHeroModulesKey).
local m_heroPregensKey = nil
local m_heroPregensFetching = false
local CacheHeroModulePregens

--Best-effort class name for display; works for lobby hero tokens and for
--detached module-snapshot tokens alike. pcall because token.properties
--shapes vary (and game-typed instances raise on unknown members).
local function GetHeroClassName(token)
    local result = ""
    pcall(function()
        local classesTable = dmhub.GetTable("classes")
        local classes = token.properties:try_get("classes")
        if classes ~= nil then
            for _,entry in ipairs(classes) do
                local info = classesTable[entry.classid]
                if info ~= nil and info.name ~= nil then
                    result = info.name
                end
            end
        end
    end)
    return result
end

--Best-effort ancestry name for display (e.g. "Wode Elf"); "" when the
--token's properties cannot answer.
local function GetHeroAncestry(token)
    local result = ""
    pcall(function()
        local text = token.properties:RaceOrMonsterType()
        if type(text) == "string" then
            result = text
        end
    end)
    return result
end

--Best-effort hero level for display; nil when unknown.
local function GetHeroLevel(token)
    local result = nil
    pcall(function()
        local level = token.properties:CharacterLevel()
        if type(level) == "number" and level >= 1 then
            result = math.floor(level)
        end
    end)
    return result
end

--"Level 2 Wode Elf Troubadour" from whichever display parts are known.
local function FormatHeroDetails(level, ancestry, className)
    local parts = {}
    if level ~= nil then
        parts[#parts+1] = T("eotw.hero.level", { level = level })
    end
    if ancestry ~= nil and ancestry ~= "" then
        parts[#parts+1] = ancestry
    end
    if className ~= nil and className ~= "" then
        parts[#parts+1] = className
    end
    return table.concat(parts, " ")
end

--True when an image id is a cloud-asset GUID whose asset record is not
--loaded -- such an id cannot render (bgimage falls through to nothing).
--Non-GUID ids (md5:/thumb:/#special, icon paths, userdata portraits)
--resolve through other pipelines and are never flagged.
local function IsUnresolvableAssetId(id)
    if type(id) ~= "string" then
        return false
    end
    if string.match(id, "^%x+%-%x+%-%x+%-%x+%-%x+$") == nil then
        return false
    end
    local known = false
    pcall(function() known = assets.allAssets[id] ~= nil end)
    return not known
end

--Entering any game clears module asset stores (engine ClearModules), so
--after returning to the titlescreen the cached pregen tokens' portrait
--GUIDs can no longer resolve. Re-invoking the snapshot download makes the
--engine re-register the module's image assets (its streamed payload is
--disk-cached -- no network); on engine builds without that registration
--this is a cheap no-op and the cards fall back to silhouettes.
local m_pregenArtFetching = false
local function EnsurePregenArt()
    if m_pregenArtFetching or m_pregens == nil or module.DownloadModuleSnapshot == nil then
        return
    end
    local sample = nil
    for _,tok in pairs(m_pregenTokens or {}) do
        pcall(function() sample = tok.offTokenPortrait end)
        if sample ~= nil then
            break
        end
    end
    if not IsUnresolvableAssetId(sample) then
        return
    end
    m_pregenArtFetching = true
    module.DownloadModuleSnapshot{
        moduleid = PREGEN_MODULE_ID,
        success = function()
            m_pregenArtFetching = false
        end,
        failure = function()
            m_pregenArtFetching = false
        end,
    }
end

--Kick off (or re-kick after a failure) the pregen snapshot download.
--Safe to call any time; no-ops while a fetch is in flight or done (though
--a completed cache still re-checks that the pregen ART is registered --
--see EnsurePregenArt).
function EncounterOfTheWeek.CachePregens()
    --Warm the Hero module pregens too, so the recruit picker has them on its first open.
    CacheHeroModulePregens()
    if m_pregens ~= nil then
        EnsurePregenArt()
        return
    end
    if m_pregensFetching then
        return
    end
    --Engine builds without the snapshot API: quietly do nothing (the
    --picker shows pregens as unavailable). Unknown members on userdata
    --read as nil, so this probe is safe.
    if module.DownloadModuleSnapshot == nil then
        return
    end

    m_pregensFetching = true
    module.DownloadModuleSnapshot{
        moduleid = PREGEN_MODULE_ID,
        success = function(snapshot)
            m_pregensFetching = false
            if mod.unloaded then
                return
            end
            local result = {}
            local tokens = {}
            for charid,tok in pairs(snapshot.characters or {}) do
                --the snapshot holds EVERY character in the module,
                --including monsters placed on its maps and stray blanks;
                --only real heroes belong in the pregen picker.
                local isHero = false
                pcall(function() isHero = tok.properties:IsHero() == true end)
                if isHero then
                    tokens[charid] = tok
                    result[#result+1] = {
                        id = charid,
                        name = tok.name or T("eotw.hero.fallback_name"),
                        className = GetHeroClassName(tok),
                        ancestry = GetHeroAncestry(tok),
                        level = GetHeroLevel(tok),
                    }
                end
            end
            --A snapshot with zero heroes means something upstream was not
            --ready (e.g. the eager boot-time warm can run before the codex
            --rules that define IsHero are loaded, so every pcall probe
            --fails). Do not commit an empty cache -- leaving m_pregens nil
            --lets the next GetPregens/ShowScreen call retry.
            if #result == 0 then
                printf("EotW: pregen snapshot yielded no heroes; will retry")
                return
            end
            table.sort(result, function(a,b) return a.name < b.name end)
            m_pregenTokens = tokens
            m_pregens = result
        end,
        failure = function(msg)
            --The module may simply not be published yet; allow a retry
            --the next time the screen opens.
            m_pregensFetching = false
            printf("EotW: could not fetch pregen module: %s", tostring(msg))
        end,
    }
end

--nil while unavailable/loading; otherwise the {id, name, className, ...}
--list: the week's official pregens, then those from the player's Hero
--modules (which carry source = the module's name).
function EncounterOfTheWeek.GetPregens()
    EncounterOfTheWeek.CachePregens()
    CacheHeroModulePregens()
    if m_pregens == nil then
        return nil
    end
    if m_heroPregens == nil or #m_heroPregens == 0 then
        return m_pregens
    end
    local result = {}
    for _, entry in ipairs(m_pregens) do
        result[#result+1] = entry
    end
    for _, entry in ipairs(m_heroPregens) do
        result[#result+1] = entry
    end
    return result
end

-- Hero module pregens ----------------------------------------------
--Heroes shipped inside the player's Hero modules (classes and ancestries
--from their inventory, see HeroModules.lua) are pregens too. Only modules
--actually installed in the lobby count: that is every switched-on module the
--player may use, and only once its code (if any) is approved -- so a pregen's
--class is always there to recruit it with. Each comes from the snapshot of the
--INSTALLED version (a newer one may still await review), and the list is
--rebuilt whenever that set changes.

--"fullid@version" of every Hero module installed in the lobby, sorted.
local function InstalledHeroModulesKey()
    local parts = {}
    for _, info in ipairs(module.GetLoadedModules()) do
        if info.isHeroModule and info.installedVersion ~= nil then
            parts[#parts+1] = string.format("%s@%s", info.fullid, info.installedVersion)
        end
    end
    table.sort(parts)
    return table.concat(parts, ",")
end

CacheHeroModulePregens = function()
    if not dmhub.isLobbyGame or module.DownloadModuleSnapshot == nil then
        return
    end

    local key = InstalledHeroModulesKey()
    if m_heroPregensFetching or key == m_heroPregensKey then
        --built from this set: just check the art is still registered
        --(entering a game clears module art; the snapshot download redoes it).
        for moduleid, sample in pairs(m_heroPregenArtSample) do
            local portrait = nil
            pcall(function() portrait = sample.token.offTokenPortrait end)
            if IsUnresolvableAssetId(portrait) then
                m_heroPregenArtSample[moduleid] = nil
                module.DownloadModuleSnapshot{ moduleid = moduleid, version = sample.version, success = function() end, failure = function() end }
            end
        end
        return
    end

    m_heroPregensFetching = true
    local result = {}
    local tokens = {}
    local artSamples = {}
    local pending = 0
    local Finish = function()
        if pending > 0 then
            return
        end
        table.sort(result, function(a,b) return a.name < b.name end)
        m_heroPregens = result
        m_heroPregenTokens = tokens
        m_heroPregenArtSample = artSamples
        m_heroPregensKey = key
        m_heroPregensFetching = false
    end

    for _, info in ipairs(module.GetLoadedModules()) do
        if info.isHeroModule and info.installedVersion ~= nil then
            pending = pending + 1
            local fullid = info.fullid
            local version = info.installedVersion
            local source = info.name or fullid
            module.DownloadModuleSnapshot{
                moduleid = fullid,
                version = version,
                success = function(snapshot)
                    for charid, tok in pairs(snapshot.characters or {}) do
                        local isHero = false
                        pcall(function() isHero = tok.properties:IsHero() == true end)
                        if isHero then
                            tokens[charid] = tok
                            artSamples[fullid] = { token = tok, version = version }
                            result[#result+1] = {
                                id = charid,
                                name = tok.name or T("eotw.hero.fallback_name"),
                                className = GetHeroClassName(tok),
                                ancestry = GetHeroAncestry(tok),
                                level = GetHeroLevel(tok),
                                source = source,
                            }
                        end
                    end
                    pending = pending - 1
                    Finish()
                end,
                failure = function(msg)
                    printf("EotW: could not fetch Hero module %s for its pregens: %s", fullid, tostring(msg))
                    pending = pending - 1
                    Finish()
                end,
            }
        end
    end
    Finish()
end

--True once GetPregens has nothing left to add: the official list is loaded
--and the Hero module pregens match the modules installed in the lobby now.
--Does not start any download (GetPregens does).
function EncounterOfTheWeek.PregensSettled()
    if m_pregens == nil then
        return false
    end
    if not dmhub.isLobbyGame or module.DownloadModuleSnapshot == nil then
        return true
    end
    return not m_heroPregensFetching and m_heroPregensKey == InstalledHeroModulesKey()
end

--The snapshot token for a pregen id, official or from a Hero module (nil
--until its cache is loaded).
function EncounterOfTheWeek.GetPregenToken(id)
    if m_pregenTokens ~= nil and m_pregenTokens[id] ~= nil then
        return m_pregenTokens[id]
    end
    return m_heroPregenTokens[id]
end

--== portrait warm-up ==================================================
--The Add-a-Hero picker's cards carry streamed portrait art, so a grid
--built cold paints in halves: some cards drawn, a hitch while the rest
--decode, then the remainder popping in. Nothing in the engine preloads an
--image on request -- a texture streams because a live panel references it
--(ImageDownloader.SetImageByIdentifier, see Assets/IMAGE_MANAGEMENT.md) --
--so opening the EotW screen mounts a warmer instead: one 1x1 panel per
--eligible portrait, stacked invisibly in the screen's top-left corner,
--whose only job is to make the engine fetch the texture. By the time the
--player reaches the picker the images are resident and the grid paints in
--one pass. Nothing blocks on this: a portrait that has not arrived yet
--just behaves as it does today.
--
--Eligible = the heroes the picker can actually offer: this machine's
--titlescreen heroes and the module's pregens. Other players' heroes are
--skipped deliberately -- their portraits are per-game cloud assets that do
--not resolve here at all, which is why those cards show a silhouette.
--
--Image ids resolve by id alone; panel size selects no mip and no
--thumbnail, so a 1x1 panel warms exactly the texture the full-size card
--will later use.

--Every image id the picker could need, deduped. Reads are pcall'd because
--lobby tokens and detached snapshot tokens vary in shape, and ids are not
--always strings (userdata portraits resolve through their own pipeline),
--so the dedupe key is the id itself rather than a string.
local function EligiblePortraitImageIds()
    local seen = {}
    local result = {}

    local Add = function(id)
        if id == nil or id == "" or seen[id] ~= nil then
            return
        end
        --An unregistered cloud GUID cannot stream at all; skip it rather
        --than queue a fetch that never resolves. Left unmarked, so a later
        --pass picks it up once the module's art registers.
        if IsUnresolvableAssetId(id) then
            return
        end
        seen[id] = true
        result[#result+1] = id
    end

    local AddToken = function(tok)
        if tok == nil then
            return
        end
        pcall(function()
            local p = tok.offTokenPortrait
            --spine portraits are skeletons loaded through addressables,
            --not streamed textures; instantiating one offscreen would cost
            --more than it saves.
            if p ~= nil and not p.hasSpineAnimation then
                Add(p)
            end
        end)
        pcall(function()
            Add(tok.portraitBackground)
        end)
    end

    for _,tok in ipairs(table.values(dmhub.GetAllCharacters())) do
        AddToken(tok)
    end
    for _,tok in pairs(m_pregenTokens or {}) do
        AddToken(tok)
    end
    for _,tok in pairs(m_heroPregenTokens) do
        AddToken(tok)
    end

    return result
end

--Town hero portraits that cannot render yet because their asset records
--have not loaded. Town heroes are lobby characters (EotwRoster working
--copies) whose art lives in the lobby's own asset store, so unlike module or
--other players' art these records ARE coming: re-entering the lobby loads
--them a few seconds after the characters. The veil waits for them; any id
--still missing at the veil's deadline is given up on until the codemods
--next reload (i.e. the next return from a game).
local m_abandonedTownPortraits = {}
local function AwaitedTownPortraitIds()
    local result = {}
    for _,tok in ipairs(table.values(dmhub.GetAllCharacters())) do
        pcall(function()
            if rawget(tok.properties, "eotwHero") == true then
                local p = tok.offTokenPortrait
                if IsUnresolvableAssetId(p) and m_abandonedTownPortraits[p] == nil then
                    result[#result+1] = p
                end
            end
        end)
    end
    return result
end

--How the warm-up is going, for the loading veil to wait on (see
--PortraitWarmupSettled). Replaced wholesale by each new warmer; the veil
--only ever looks at the current screen's.
local m_warmState = nil

--The warmer panel. Floating and 1x1, so it takes part in no layout.
local function CreatePortraitWarmer()
    --ids already given a panel; a warm panel is never removed, so the
    --texture stays resident for as long as the screen is open.
    local m_warmed = {}

    --Progress for this screen. 'changed' is stamped by anything that counts
    --as progress -- a panel mounted, a texture arrived -- so the veil can
    --tell "still streaming" from "nothing is ever going to arrive".
    local warmState = {
        mounted = 0,
        ready = 0,
        drained = false,
        changed = dmhub.Time(),
    }
    m_warmState = warmState

    --how long the warmer keeps rescanning for town portrait records (see
    --AwaitedTownPortraitIds): as long as the veil could possibly wait.
    local recordDeadline = dmhub.Time() + VEIL_BUILD_DELAY_SECONDS + VEIL_SETTLE_SECONDS + VEIL_WAIT_MAX_SECONDS

    return gui.Panel{
        id = "eotwPortraitWarmer",
        interactable = false,
        floating = true,
        halign = "left",
        valign = "top",
        width = 1,
        height = 1,
        flow = "none",

        --deferred rather than fired inline: the first pass adds children,
        --and doing that while the panel is still starting is asking for
        --trouble. The delay is long enough to clear the screen's opening
        --cross-fade too, so no texture decode lands during the reveal.
        create = function(element)
            element:ScheduleEvent("warmPortraits", PORTRAIT_WARM_START_SECONDS, PORTRAIT_WARM_PASSES)
        end,

        --One pass = mount panels for the ids found this scan, but only
        --PORTRAIT_WARM_BATCH of them per tick: each panel makes the engine
        --stream and decode a texture, and doing a dozen at once costs a
        --visible frame. A pass that fills its batch comes straight back for
        --the rest; a pass with room to spare has drained the current
        --eligible set and waits out the rescan interval.
        warmPortraits = function(element, passesLeft)
            local added = 0
            for _,id in ipairs(EligiblePortraitImageIds()) do
                if added >= PORTRAIT_WARM_BATCH then
                    break
                end
                if m_warmed[id] == nil then
                    m_warmed[id] = true
                    added = added + 1
                    warmState.mounted = warmState.mounted + 1
                    warmState.changed = dmhub.Time()

                    --reported once per panel: imageLoaded fires on create
                    --for a texture that is already resident and again if
                    --the panel's image is later re-initialized.
                    local reported = false
                    element:AddChild(gui.Panel{
                        interactable = false,
                        width = 1,
                        height = 1,
                        halign = "left",
                        valign = "top",
                        bgimage = id,
                        bgcolor = "white",
                        imageLoaded = function(warmPanel)
                            if reported then
                                return
                            end
                            reported = true
                            warmState.ready = warmState.ready + 1
                            warmState.changed = dmhub.Time()
                        end,
                    })
                end
            end

            --more waiting in this scan: keep going without spending a pass.
            if added >= PORTRAIT_WARM_BATCH then
                element:ScheduleEvent("warmPortraits", PORTRAIT_WARM_BATCH_SECONDS, passesLeft)
                return
            end

            --town portrait records still loading: look again soon, without
            --spending a pass, so their art is warmed under the veil.
            if dmhub.Time() < recordDeadline and #AwaitedTownPortraitIds() > 0 then
                element:ScheduleEvent("warmPortraits", VEIL_WAIT_POLL_SECONDS, passesLeft)
                return
            end

            --Done: the pregen cache has landed and this pass found nothing
            --new, so the eligible set is complete. While m_pregens is still
            --nil the snapshot (or its art registration) is in flight, so
            --keep looking until the passes run out. Either way there is no
            --more warming to come, which is what 'drained' tells the veil:
            --from here on, only the mounted panels' textures are pending.
            if m_pregens ~= nil and added == 0 then
                warmState.drained = true
                return
            end
            if passesLeft > 1 then
                element:ScheduleEvent("warmPortraits", PORTRAIT_WARM_RESCAN_SECONDS, passesLeft - 1)
            else
                warmState.drained = true
            end
        end,
    }
end

--Whether the warm-up has quiesced, which is what the loading veil holds
--for: every panel the warmer has mounted has reported its texture and the
--eligible set is drained, OR nothing at all has moved for
--VEIL_WAIT_IDLE_SECONDS. The idle rule is what makes this safe to gate the
--UI on. An image whose record exists but whose texture never arrives fires
--no imageLoaded and would otherwise hold the veil until the deadline every
--single time -- the exact failure that sank the rejected Add-a-Hero cover
--(see the design doc). If nothing is arriving, the screen is as loaded as
--it is ever going to be, so reveal it.
local function PortraitWarmupSettled()
    --town hero art whose records are on their way: not settled, however
    --idle the warmer looks (the veil's deadline still bounds the wait).
    if #AwaitedTownPortraitIds() > 0 then
        return false
    end
    local st = m_warmState
    if st == nil then
        --no warmer mounted: nothing to wait for.
        return true
    end
    if st.drained and st.ready >= st.mounted then
        return true
    end
    return dmhub.Time() - st.changed >= VEIL_WAIT_IDLE_SECONDS
end

--Eagerly warm the cache shortly after the titlescreen loads (deferred so
--boot-time systems are up), and whenever the dev gate turns on. Waits until
--the titlescreen's lobby game has loaded (isLobbyGame stays false until its
--details download): when a real game is loading instead (direct launch, a fast
--join) the pregen art fetch would parse multi-MB module payloads mid-entry,
--one of them again by the game's own module load. Polling is a flag check.
local function WarmPregensOnTitlescreen()
    if mod.unloaded then
        return
    end
    if not dmhub.isLobbyGame then
        dmhub.Schedule(2, WarmPregensOnTitlescreen)
        return
    end
    EncounterOfTheWeek.CachePregens()
end
dmhub.Schedule(5, WarmPregensOnTitlescreen)

--The currently mounted EotW screen, if any (nil or destroyed when closed).
local m_screen = nil

--The loading veil, while an open is in flight (see CreateLoadingVeil).
local m_veil = nil

local CreateScreen

---- Steam invites -------------------------------------------------------
--Any party member can invite Steam friends ("Invite Steam Friends" in the
--party view), and an open party is each member's Steam "Join Game" target.
--Both carry kind "eotw" and payload "<gameid>:<invite code>"; the code is
--what lets a friend into a private party (the city's invite-code action).

local STEAM_INVITE_KIND = "eotw"

--The party invite this player accepted, { gameid, code }, waiting for the
--town screen to join it (TryAcceptInvite inside CreateScreen).
---@type nil|{gameid: string, code: string}
local m_pendingInvite = nil

--Takes an accepted invite from the engine once we are at the titlescreen
--past its splash, and opens the town to act on it. Accepting does not need
--the beta setting: the invite is the way in. Reschedules itself every
--second for the life of this codemod generation.
local function PollSteamInvite()
    if mod.unloaded then
        return
    end
    dmhub.Schedule(1, PollSteamInvite)

    local root = rawget(_G, "CodexTitlescreenRoot")
    if root == nil or not root.valid or root:HasClass("starting-screen") then
        return
    end
    if dmhub.isLobbyGame ~= true or (dmhub.gameLoadingProgress or 0) < 1 then
        return
    end

    local invite = dmhub.TakeSteamInvite()
    if invite == nil then
        return
    end
    local gameid, code = string.match(invite.payload, "^([%w_%-]+):([%w_%-]+)$")
    if invite.kind ~= STEAM_INVITE_KIND or gameid == nil then
        printf("EotW: ignoring a Steam invite we do not understand (%s)", tostring(invite.kind))
        return
    end
    m_pendingInvite = { gameid = gameid, code = code }
    EncounterOfTheWeek.ShowScreen()
end
dmhub.Schedule(1, PollSteamInvite)

--The veil the screen is built behind. Deliberately cheap: a flat dark
--panel and two labels, no streamed art of its own, so it can be up and
--painted within a frame of the click. It owns the whole opening sequence
--(build, settle, cross-fade) because every step has to be scheduled from
--the end of the previous one -- see the VEIL_* constants.
local function CreateLoadingVeil(root)
    --the screen's authoring scale (same math as CreateScreen), so the
    --veil's title is the size the screen's title will be.
    local dialog = root.data.dialog
    local uiscale = dialog.width / 1920
    if 1920 * (dialog.height / dialog.width) < 1080 then
        uiscale = dialog.height / 1080
    end

    return gui.Panel{
        id = "eotwLoadingVeil",
        classes = { "eotwVeil" },
        floating = true,
        width = "100%",
        height = "100%",
        halign = "center",
        valign = "center",
        flow = "none",
        bgimage = "panels/square.png",

        --swallow clicks on the titlescreen underneath for the length of
        --the open. Escape cancels it outright -- a player who changes
        --their mind should not have to wait for the screen to arrive and
        --then close it.
        captureEscape = true,
        escape = function(element)
            if m_screen ~= nil and m_screen.valid then
                m_screen:DestroySelf()
                m_screen = nil
            end
            element:DestroySelf()
        end,

        styles = {
            Styles.Default,
            {
                selectors = { "eotwVeil" },
                bgcolor = "#08070bfa",
                opacity = 1,
            },
            {
                selectors = { "eotwVeil", "create" },
                opacity = 0,
                transitionTime = VEIL_FADE_IN_SECONDS,
            },
            {
                selectors = { "eotwVeil", "dying" },
                opacity = 0,
                transitionTime = VEIL_CROSSFADE_SECONDS,
            },
        },

        data = { blocker = nil, waitDeadline = 0 },

        create = function(element)
            element:ScheduleEvent("buildScreen", VEIL_BUILD_DELAY_SECONDS)
        end,

        --Build the real screen, hidden, underneath. This is the expensive
        --step and may well stall the frame; the veil is already painted,
        --so that stall is spent on a deliberate loading screen instead of
        --on a half-drawn one.
        buildScreen = function(element)
            if mod.unloaded or root == nil or not root.valid then
                element:DestroySelf()
                return
            end

            --make sure the pregen list is (being) loaded by the time the
            --player reaches a game's slot picker, and the encounter list by
            --the time they open the create-game dialog.
            EncounterOfTheWeek.CachePregens()
            EncounterOfTheWeek.CacheEncounters()

            m_screen = CreateScreen{ titlescreen = root }
            m_screen:SetClass("eotwOpening", true)
            root:AddChild(m_screen)

            --The screen is invisible behind the veil but NOT inert: it has
            --to render, since that is what makes its textures stream, and
            --a live panel takes clicks whatever its opacity. So cap it
            --with a transparent blocker -- added last, so it sits above
            --everything in the screen, including the back button (which
            --lands under the titlescreen link that opened us). The
            --reveal drops it; the self-destruct is the safety net for a
            --reveal that never comes.
            element.data.blocker = gui.Panel{
                id = "eotwOpeningBlocker",
                floating = true,
                width = "100%",
                height = "100%",
                halign = "center",
                valign = "center",
                bgimage = "panels/square.png",
                bgcolor = "clear",
                create = function(blocker)
                    --outlives the longest possible wait, so it is a safety
                    --net for a reveal that never comes and never a race
                    --with one that is merely slow.
                    blocker:ScheduleEvent("destroySelf", VEIL_SETTLE_SECONDS + VEIL_WAIT_MAX_SECONDS + 2)
                end,
                destroySelf = function(blocker)
                    blocker:DestroySelf()
                end,
            }
            m_screen:AddChild(element.data.blocker)

            --The settle beat covers layout and gets the warmer going; after
            --it the veil polls for the art rather than revealing blind.
            element.data.waitDeadline = dmhub.Time() + VEIL_SETTLE_SECONDS + VEIL_WAIT_MAX_SECONDS
            element:ScheduleEvent("waitForImages", VEIL_SETTLE_SECONDS)
        end,

        --Hold the veil while the screen's portraits are still streaming, so
        --the decodes hitch the veil instead of the revealed screen. Both
        --exits out of PortraitWarmupSettled (all-arrived, or nothing moving)
        --are backed by the deadline here, so a trickle of art that keeps
        --reporting progress forever cannot hold the screen hostage either.
        waitForImages = function(element)
            if PortraitWarmupSettled() == false and dmhub.Time() < element.data.waitDeadline then
                element:ScheduleEvent("waitForImages", VEIL_WAIT_POLL_SECONDS)
                return
            end

            --a town portrait record that has not come by now is not coming;
            --never hold a later veil for it.
            for _,id in ipairs(AwaitedTownPortraitIds()) do
                m_abandonedTownPortraits[id] = true
            end

            element:FireEvent("revealScreen")
        end,

        revealScreen = function(element)
            if element.data.blocker ~= nil and element.data.blocker.valid then
                element.data.blocker:DestroySelf()
            end
            element.data.blocker = nil

            --the screen can be gone already (escape, or a game load
            --started under us); either way the veil's job is over.
            if m_screen ~= nil and m_screen.valid then
                m_screen:SetClass("eotwOpening", false)
                AnalyticsTownOpened()
            end
            element:SetClass("dying", true)
            element:ScheduleEvent("destroySelf", VEIL_CROSSFADE_SECONDS + 0.05)
        end,

        destroySelf = function(element)
            element:DestroySelf()
        end,

        destroy = function(element)
            if m_veil == element then
                m_veil = nil
            end
        end,

        gui.Panel{
            width = "auto",
            height = "auto",
            halign = "center",
            valign = "center",
            flow = "vertical",
            uiscale = uiscale,

            gui.Label{
                text = T("eotw.veil.title"),
                fontSize = 48,
                bold = true,
                color = Styles.textColor,
                width = "auto",
                height = "auto",
                halign = "center",
                vmargin = 8,
            },

            --the usual codex loading ticker (see CreateGameLoadingScreen);
            --fixed width so the growing dots do not shuffle it sideways.
            gui.Label{
                text = T("eotw.veil.loading"),
                fontSize = 22,
                color = Styles.textColor,
                opacity = 0.7,
                width = 200,
                height = "auto",
                halign = "center",
                textAlignment = "center",
                data = { n = 0 },
                thinkTime = 0.25,
                think = function(element)
                    element.data.n = (element.data.n + 1) % 4
                    element.text = T("eotw.veil.loading") .. string.rep(".", element.data.n)
                end,
            },
        },
    }
end

--Opens the Encounter of the Week screen over the titlescreen, hosted on
--CodexTitlescreenRoot the same way the shop screen is. No-op if the screen
--is already open (or opening) or we are not at the titlescreen.
function EncounterOfTheWeek.ShowScreen()
    if m_screen ~= nil and m_screen.valid then
        --a screen hidden for a game load (see the beginLoading handler)
        --is still ours: reopen it rather than leave the player with a link
        --that does nothing.
        m_screen.data.loadingUp = false
        m_screen:SetClass("hidden", false)
        return
    end

    --an open already in flight; a second click must not stack a second
    --veil (nor a second screen behind it).
    if m_veil ~= nil and m_veil.valid then
        return
    end

    --an account seen banned this run is asked about before the town loads
    --(the ban shows over the titlescreen; the town opens if it has ended).
    if EotwModeration.HoldEntry(EncounterOfTheWeek.ShowScreen) then
        return
    end

    local root = rawget(_G, "CodexTitlescreenRoot")
    if root == nil or not root.valid then
        return
    end

    m_veil = CreateLoadingVeil(root)
    root:AddChild(m_veil)
end

--Close the town back to the titlescreen, including an open still behind its
--loading veil. A screen hidden for a game load is left alone: the player is
--in a game, and the town is rebuilt when they come back.
function EncounterOfTheWeek.CloseScreen()
    if m_veil ~= nil and m_veil.valid then
        m_veil:DestroySelf()
    end
    m_veil = nil
    if m_screen ~= nil and m_screen.valid and not m_screen:HasClass("hidden") then
        m_screen:FireEvent("closeEncounterOfTheWeek")
        m_screen = nil
    end
end

--True while the screen is up (not closed, and not hidden for a game load).
function EncounterOfTheWeek.IsScreenOpen()
    return m_screen ~= nil and m_screen.valid and not m_screen:HasClass("hidden")
end

local m_quitDialog = nil

--Quit confirmation while the town is up (CodexTitleBar's OnQuitRequested
--asks before any quit: the close button, Alt+F4, Quit to Desktop). Returns
--true when the dialog is up (or already was); proceed() quits if the user
--goes ahead. False when the town is not open, so the quit goes ahead.
--Mounted straight on the screen, not through the town's ModalDialog, so it
--shows over any town dialog that is already open.
---@param proceed function
---@return boolean
function EncounterOfTheWeek.ConfirmQuit(proceed)
    local screen = m_screen
    if screen == nil or not EncounterOfTheWeek.IsScreenOpen() then
        return false
    end
    if m_quitDialog ~= nil and m_quitDialog.valid then
        return true
    end

    local Close = function()
        if m_quitDialog ~= nil and m_quitDialog.valid then
            m_quitDialog:DestroySelf()
        end
        m_quitDialog = nil
    end

    m_quitDialog = gui.Panel{
        floating = true,
        width = 640,
        height = "auto",
        halign = "center",
        valign = "center",
        bgimage = "panels/square.png",
        bgcolor = "#111111ff",
        borderWidth = 2,
        borderColor = Styles.textColor,
        flow = "vertical",
        pad = 16,
        borderBox = true,
        styles = { Styles.Default },

        captureEscape = true,
        escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
        escape = function(element)
            Close()
        end,

        gui.Label{
            text = T("eotw.quit.title"),
            fontSize = 32,
            bold = true,
            color = Styles.textColor,
            width = "auto",
            height = "auto",
            halign = "center",
            vmargin = 8,
        },
        gui.Label{
            text = T("eotw.quit.body"),
            fontSize = 20,
            color = Styles.textColor,
            width = "100%",
            height = "auto",
            textWrap = true,
            textAlignment = "center",
            vmargin = 8,
        },
        gui.Panel{
            width = "auto",
            height = "auto",
            halign = "center",
            flow = "horizontal",
            vmargin = 8,
            gui.Button{
                text = T("eotw.quit.cancel_button"),
                fontSize = 20,
                width = 140,
                height = 42,
                hmargin = 8,
                click = function(element)
                    Close()
                end,
            },
            gui.Button{
                text = T("eotw.quit.quit_button"),
                fontSize = 20,
                width = 140,
                height = 42,
                hmargin = 8,
                click = function(element)
                    Close()
                    proceed()
                end,
            },
        },
    }

    screen:AddChild(m_quitDialog)
    return true
end

--The town screen, for panels that mount over the whole town (the EotW hero
--sheet), or nil while it is not up.
---@return Panel|nil
function EncounterOfTheWeek.TownScreen()
    if EncounterOfTheWeek.IsScreenOpen() then
        return m_screen
    end
    return nil
end

--Extra rows for the titlescreen's Codex menu (CodexTitleBar appends them).
--Everyone gets "About Encounter of the Week" while the town is open (an
--encounter has its own row, in EncounterOfTheWeekHud). Admins also get
--"New Player Window": a second app window logged in as the secondary
--account, which opens straight into this screen (see
--EncounterOfTheWeek.autoOpen). connect = false so the child does not borrow
--this process's lobby game -- it loads the secondary account's own.
function EncounterOfTheWeek.CodexMenuItems()
    if not EncounterOfTheWeek.IsScreenOpen() then
        return {}
    end
    local about = {
        text = EotwAbout.MenuText(),
        icon = "phosphor/info.png",
        click = function()
            EotwAbout.ShowInTown()
        end,
    }
    if not dmhub.isAdminAccount then
        return { about }
    end
    return {
        about,
        {
            text = "New Player Window",
            icon = "phosphor/users-three.png",
            click = function()
                --the child follows this window's server (EotwRoster.LaunchServer).
                local server = cond(EotwRoster.UseStaging(), "--eotw-staging", "--eotw-release")
                dmhub.DuplicateWindowInNewProcess{
                    asplayer = true,
                    connect = false,
                    args = "--eotw " .. server,
                }
            end,
        },
        {
            text = "Encounter Pool...",
            icon = "phosphor/sword-fill.png",
            click = function()
                EncounterOfTheWeek.ShowPoolDialog()
            end,
        },
        {
            text = "Encounter Difficulty...",
            icon = "phosphor/gauge.png",
            click = function()
                EncounterOfTheWeek.ShowDifficultyDialog()
            end,
        },
        {
            text = "Encounter of the Week...",
            icon = "phosphor/trophy-fill.png",
            click = function()
                EncounterOfTheWeek.ShowWeekDialog()
            end,
        },
        {
            text = "Community Projects...",
            icon = "phosphor/hammer-fill.png",
            click = function()
                EncounterOfTheWeek.ShowProjectsDialog()
            end,
        },
        {
            text = "Moderation...",
            icon = "phosphor/shield-star-fill.png",
            click = function()
                EotwModeration.ShowAdminDialog()
            end,
        },
        {
            text = "Achievements...",
            icon = "phosphor/medal-fill.png",
            click = function()
                EotwModeration.ShowAchievementsDialog{}
            end,
        },
        {
            text = "Set Hero Victories...",
            icon = "phosphor/star-fill.png",
            click = function()
                EncounterOfTheWeek.ShowHeroVictoriesDialog()
            end,
        },
    }
end

--Admin debug: set any of this account's town heroes' banked Victories to an
--exact number, to test respites and Level up at the Training Grounds without
--winning encounters. A respite turns Victories into XP; XP fills the Level.
--Writes the hero's working copy and pushes it to the city (DevModifyHero).
function EncounterOfTheWeek.ShowHeroVictoriesDialog()
    if m_screen == nil or not m_screen.valid then
        return
    end

    local dlg
    local listPanel
    local statusLabel

    local SetStatus = function(text, isError)
        if statusLabel ~= nil and statusLabel.valid then
            statusLabel.text = text or ""
            statusLabel.selfStyle.color = cond(isError, "#ff8888", Styles.textColor)
        end
    end

    local Rebuild
    Rebuild = function()
        if listPanel == nil or not listPanel.valid then
            return
        end
        local rows = {}
        for _, hero in ipairs(EotwRoster.GetHeroes() or {}) do
            local tok = dmhub.GetCharacterById(hero.heroid)
            local name = (tok ~= nil and tok.name) or (hero.summary or {}).name or hero.heroid
            local stateText = "Not loaded yet"
            local victories = 0
            if tok ~= nil and tok.properties ~= nil then
                victories = tok.properties:GetVictories() or 0
                stateText = string.format("%d Victories", victories)
                pcall(function()
                    local xp = EotwHeroSheet.XpProgress(tok.properties)
                    stateText = string.format("Level %d, XP %d / %d, %d Victories banked",
                        xp.level, xp.xpIntoLevel, xp.xpPerLevel, victories)
                end)
            end
            local victoriesInput = gui.Input{
                text = tostring(victories),
                fontSize = 16,
                width = 90,
                height = 30,
                valign = "center",
                characterLimit = 4,
            }
            rows[#rows+1] = gui.Panel{
                width = "100%",
                height = "auto",
                flow = "horizontal",
                vmargin = 6,
                gui.Panel{
                    width = "100%-230",
                    height = "auto",
                    flow = "vertical",
                    valign = "center",
                    gui.Label{
                        text = name,
                        fontSize = 20,
                        bold = true,
                        color = Styles.textColor,
                        width = "100%",
                        height = "auto",
                    },
                    gui.Label{
                        text = stateText,
                        fontSize = 15,
                        color = "#e6dcc6",
                        width = "100%",
                        height = "auto",
                    },
                },
                victoriesInput,
                gui.Button{
                    text = "Set",
                    fontSize = 15,
                    width = 100,
                    height = 32,
                    hmargin = 6,
                    valign = "center",
                    click = function(element)
                        local value = math.floor(tonumber(victoriesInput.text) or -1)
                        if value < 0 then
                            SetStatus("Victories must be a whole number of 0 or more.", true)
                            return
                        end
                        local ok = EotwDowntime.DevModifyHero(hero, "Admin: set Victories", function(props)
                            props:SetVictories(value)
                        end)
                        if not ok then
                            SetStatus(string.format("%s is not loaded yet; try again in a moment.", name), true)
                            return
                        end
                        SetStatus(string.format("%s now has %d Victories.", name, value))
                        --rebuild after this click returns: it replaces the row holding this button.
                        dmhub.Schedule(0.05, function()
                            if not mod.unloaded then
                                Rebuild()
                            end
                        end)
                    end,
                },
            }
        end
        if #rows == 0 then
            rows[1] = gui.Label{ text = "You have no heroes in town.", fontSize = 16, color = Styles.textColor, width = "100%", height = "auto" }
        end
        listPanel.children = rows
    end

    --built here, not via create: create has not run yet when Rebuild first fills it.
    listPanel = gui.Panel{
        width = "100%",
        height = "auto",
        maxHeight = 600,
        vscroll = true,
        flow = "vertical",
        vmargin = 8,
        rpad = 12,
        borderBox = true,
    }

    dlg = gui.Panel{
        floating = true,
        width = 640,
        height = "auto",
        halign = "center",
        valign = "center",
        bgimage = "panels/square.png",
        bgcolor = "#111111ff",
        borderWidth = 2,
        borderColor = Styles.textColor,
        flow = "vertical",
        pad = 16,
        borderBox = true,
        styles = { Styles.Default },

        captureEscape = true,
        escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
        escape = function(element)
            element:DestroySelf()
        end,

        gui.Label{
            text = "Set Hero Victories",
            fontSize = 32,
            bold = true,
            color = Styles.textColor,
            width = "auto",
            height = "auto",
            halign = "center",
            vmargin = 8,
        },
        gui.Label{
            text = "Debug: sets your heroes' banked Victories. Take a respite to turn them into XP, then Level up at the Training Grounds.",
            fontSize = 15,
            color = Styles.textColor,
            width = "100%",
            height = "auto",
            textAlignment = "center",
            textWrap = true,
            vmargin = 4,
        },
        listPanel,
        gui.Label{
            text = "",
            fontSize = 16,
            color = Styles.textColor,
            width = "100%",
            height = "auto",
            minHeight = 22,
            textAlignment = "center",
            create = function(element)
                statusLabel = element
            end,
        },
        gui.Button{
            text = "Close",
            fontSize = 20,
            width = 140,
            height = 42,
            halign = "center",
            vmargin = 8,
            click = function(element)
                dlg:DestroySelf()
            end,
        },
    }

    m_screen:AddChild(dlg)
    Rebuild()
end

--Admin: set how far each community project (the Hall of Heroes, the Town
--Hall) has got, on the server this town is connected to only (the City's
--admin-set-project). Points at the goal complete it; Reset forgets it;
--Hide takes it out of the town for everyone (site and building alike) until
--Show. Nothing is posted to Discord. The town re-lists on the City's projectsRev.
function EncounterOfTheWeek.ShowProjectsDialog()
    if m_screen == nil or not m_screen.valid then
        return
    end

    local dlg
    local listPanel
    local statusLabel

    local SetStatus = function(text, isError)
        if statusLabel ~= nil and statusLabel.valid then
            statusLabel.text = text or ""
            statusLabel.selfStyle.color = cond(isError, "#ff8888", Styles.textColor)
        end
    end

    local Load
    --Send one change, then show the new state.
    local Apply = function(title, args)
        SetStatus("Saving " .. title .. "...")
        CityRequest("admin-set-project", args, function(ok, result)
            if not ok then
                SetStatus("Could not change " .. title .. ": " .. tostring(result), true)
                return
            end
            SetStatus(title .. " saved.")
            --resetting the Great Forge, or moving its points, re-arms the
            --first-visit moments this machine remembers: Giddlebrick's
            --intro and the siege banner. The city also forgets this account's
            --talks with Giddlebrick at the built Forge (and its treasures),
            --so his opening conversation plays again.
            if args.projectid == "build-great-forge" and (args.reset == true or args.points ~= nil) then
                EotwLeads.ForgetGiddlebrick()
                EotwDowntime.ForgetSiegeSeen()
                EotwForge.DevReset(function(ok, result)
                    if not ok then
                        print("EotW town (dev): could not forget the Forge talks: " .. tostring(result))
                    end
                end)
            end
            pcall(EotwDowntime.RefreshProjects)
            Load()
        end)
    end

    local Rebuild = function(projects)
        if listPanel == nil or not listPanel.valid then
            return
        end
        local rows = {}
        for _, project in ipairs(projects) do
            local def = EotwDowntime.PROJECTS[project.projectid]
            local title = def ~= nil and def.title or project.projectid
            local maxed = project.maxed == true
            local goal = tonumber(project.goal) or 0
            local points = tonumber(project.points) or 0
            local hidden = project.hidden == true
            local stateText = cond(maxed, "Complete", string.format("%d / %d points (%d%%)", points, goal,
                cond(goal > 0, math.floor(points * 100 / math.max(1, goal)), 0)))
            if hidden then
                stateText = stateText .. " - <b>Hidden from players</b>"
            end
            local pointsInput
            pointsInput = gui.Input{
                text = tostring(cond(maxed, 0, points)),
                fontSize = 16,
                width = 90,
                height = 30,
                valign = "center",
                characterLimit = 6,
            }
            rows[#rows+1] = gui.Panel{
                width = "100%",
                height = "auto",
                flow = "vertical",
                vmargin = 8,
                gui.Label{
                    text = title,
                    fontSize = 20,
                    bold = true,
                    color = Styles.textColor,
                    width = "100%",
                    height = "auto",
                },
                gui.Label{
                    text = stateText,
                    fontSize = 15,
                    color = "#e6dcc6",
                    width = "100%",
                    height = "auto",
                },
                gui.Panel{
                    width = "100%",
                    height = "auto",
                    flow = "horizontal",
                    tmargin = 4,
                    gui.Label{
                        text = "Points:",
                        fontSize = 15,
                        color = Styles.textColor,
                        width = "auto",
                        height = "auto",
                        valign = "center",
                        rmargin = 6,
                    },
                    pointsInput,
                    gui.Button{
                        text = "Set Points",
                        fontSize = 15,
                        width = 120,
                        height = 32,
                        hmargin = 6,
                        valign = "center",
                        click = function(element)
                            local value = math.floor(tonumber(pointsInput.text) or -1)
                            if value < 0 then
                                SetStatus("Points must be a whole number of 0 or more.", true)
                                return
                            end
                            --a set below the goal reopens a finished project.
                            Apply(title, { projectid = project.projectid, completions = 0, points = value })
                        end,
                    },
                    gui.Button{
                        text = "Mark Complete",
                        fontSize = 15,
                        width = 140,
                        height = 32,
                        hmargin = 6,
                        valign = "center",
                        classes = { cond(maxed, "disabled", nil) },
                        click = function(element)
                            if maxed then
                                return
                            end
                            Apply(title, { projectid = project.projectid, completions = tonumber(project.maxCompletions) or 1 })
                        end,
                    },
                    gui.Button{
                        text = "Reset",
                        fontSize = 15,
                        width = 100,
                        height = 32,
                        hmargin = 6,
                        valign = "center",
                        data = { confirming = false },
                        resetConfirm = function(element)
                            element.data.confirming = false
                            element.text = "Reset"
                        end,
                        click = function(element)
                            if not element.data.confirming then
                                element.data.confirming = true
                                element.text = "Confirm?"
                                element:ScheduleEvent("resetConfirm", 4)
                                return
                            end
                            Apply(title, { projectid = project.projectid, reset = true })
                        end,
                    },
                    gui.Button{
                        text = cond(hidden, "Show", "Hide"),
                        fontSize = 15,
                        width = 100,
                        height = 32,
                        hmargin = 6,
                        valign = "center",
                        click = function(element)
                            Apply(title, { projectid = project.projectid, hidden = not hidden })
                        end,
                    },
                },
            }
        end
        if #rows == 0 then
            rows[1] = gui.Label{ text = "The town has no community projects.", fontSize = 16, color = Styles.textColor, width = "100%", height = "auto" }
        end
        listPanel.children = rows
    end

    Load = function()
        --includeHidden: an admin's listing keeps the hidden projects (marked hidden).
        CityRequest("list-projects", { scope = "community", includeHidden = true }, function(ok, result)
            if dlg == nil or not dlg.valid then
                return
            end
            if not ok then
                SetStatus("Could not load the projects: " .. tostring(result), true)
                return
            end
            local projects = {}
            for _, p in pairs(type(result) == "table" and result.projects or {}) do
                if type(p) == "table" then
                    projects[#projects+1] = p
                end
            end
            table.sort(projects, function(a, b) return tostring(a.projectid) < tostring(b.projectid) end)
            Rebuild(projects)
        end)
    end

    local serverName = cond(EotwRoster.CityOptions().staging == true, "staging", "release")
    dlg = gui.Panel{
        floating = true,
        width = 720,
        height = "auto",
        halign = "center",
        valign = "center",
        bgimage = "panels/square.png",
        bgcolor = "#111111ff",
        borderWidth = 2,
        borderColor = Styles.textColor,
        flow = "vertical",
        pad = 16,
        borderBox = true,
        styles = { Styles.Default },

        captureEscape = true,
        escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
        escape = function(element)
            element:DestroySelf()
        end,

        gui.Label{
            text = "Community Projects",
            fontSize = 32,
            bold = true,
            color = Styles.textColor,
            width = "auto",
            height = "auto",
            halign = "center",
            vmargin = 8,
        },
        gui.Label{
            text = string.format("Changes apply to the <b>%s</b> server only, and post nothing to Discord. Points at the goal complete a project.", serverName),
            fontSize = 15,
            color = Styles.textColor,
            width = "100%",
            height = "auto",
            textAlignment = "center",
            textWrap = true,
            vmargin = 4,
        },
        gui.Panel{
            width = "100%",
            height = "auto",
            maxHeight = 600,
            vscroll = true,
            flow = "vertical",
            vmargin = 8,
            rpad = 12,
            borderBox = true,
            create = function(element)
                listPanel = element
            end,
        },
        gui.Label{
            text = "Loading the projects...",
            fontSize = 16,
            color = Styles.textColor,
            width = "100%",
            height = "auto",
            minHeight = 22,
            textAlignment = "center",
            create = function(element)
                statusLabel = element
            end,
        },
        gui.Button{
            text = "Close",
            fontSize = 20,
            width = 140,
            height = 42,
            halign = "center",
            vmargin = 8,
            click = function(element)
                dlg:DestroySelf()
            end,
        },
    }

    m_screen:AddChild(dlg)
    Load()
end

--Admin: the community encounter modules and their standing in the pool, with
--Pull / Restore on each (EncounterOfTheWeek.SetModulePulled). Mounted over
--the town screen; refetches the pool when it opens and after every change.
function EncounterOfTheWeek.ShowPoolDialog()
    if m_screen == nil or not m_screen.valid then
        return
    end

    local dlg
    local listPanel
    local statusLabel

    local SetStatus = function(text, isError)
        if statusLabel ~= nil and statusLabel.valid then
            statusLabel.text = text or ""
            statusLabel.selfStyle.color = cond(isError, "#ff8888", Styles.textColor)
        end
    end

    local Rebuild
    Rebuild = function()
        if listPanel == nil or not listPanel.valid then
            return
        end
        local rows = {}
        local modules = EncounterOfTheWeek.GetPoolModules()
        if #modules == 0 then
            rows[1] = gui.Label{
                text = "No community Encounter of the Week modules are published yet.",
                fontSize = 18,
                italics = true,
                color = Styles.textColor,
                width = "100%",
                height = "auto",
                textAlignment = "center",
                vmargin = 12,
            }
        end
        for _,m in ipairs(modules) do
            local byline = m.moduleid
            if m.author ~= nil and m.author ~= "" then
                byline = string.format("%s, by %s", m.moduleid, m.author)
            end
            rows[#rows+1] = gui.Panel{
                width = "100%",
                height = "auto",
                flow = "horizontal",
                vmargin = 4,
                gui.Panel{
                    width = "100%-150",
                    height = "auto",
                    flow = "vertical",
                    valign = "center",
                    gui.Label{
                        text = m.name,
                        fontSize = 20,
                        bold = true,
                        color = cond(m.pulled, "#888888", Styles.textColor),
                        width = "100%",
                        height = "auto",
                    },
                    gui.Label{
                        text = string.format("%s -- %d encounter%s%s", byline, m.count, cond(m.count == 1, "", "s"), cond(m.pulled, " -- PULLED", "")),
                        fontSize = 14,
                        color = "#b8ad96",
                        width = "100%",
                        height = "auto",
                    },
                },
                gui.Button{
                    text = cond(m.pulled, "Restore", "Pull"),
                    fontSize = 18,
                    width = 130,
                    height = 38,
                    valign = "center",
                    click = function(element)
                        SetStatus(cond(m.pulled, "Restoring ", "Pulling ") .. m.name .. "...")
                        EncounterOfTheWeek.SetModulePulled(m.moduleid, not m.pulled, function(ok, message)
                            if not ok then
                                SetStatus("Could not change the module: " .. tostring(message), true)
                                return
                            end
                            EncounterOfTheWeek.RefreshPool(function()
                                SetStatus("")
                                Rebuild()
                            end)
                        end)
                    end,
                },
            }
        end
        listPanel.children = rows
    end

    dlg = gui.Panel{
        floating = true,
        width = 640,
        height = "auto",
        halign = "center",
        valign = "center",
        bgimage = "panels/square.png",
        bgcolor = "#111111ff",
        borderWidth = 2,
        borderColor = Styles.textColor,
        flow = "vertical",
        pad = 16,
        borderBox = true,
        styles = { Styles.Default },

        captureEscape = true,
        escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
        escape = function(element)
            element:DestroySelf()
        end,

        gui.Label{
            text = "Encounter Pool",
            fontSize = 32,
            bold = true,
            color = Styles.textColor,
            width = "auto",
            height = "auto",
            halign = "center",
            vmargin = 8,
        },
        gui.Label{
            text = "Community modules published Public or Unlisted as Encounter of the Week. A pulled module's encounters are not offered in the Proving Pits (or at the Gate, if one was an Encounter of the Week); games already formed keep playing it.",
            fontSize = 15,
            color = "#b8ad96",
            width = "100%",
            height = "auto",
            textAlignment = "center",
            textWrap = true,
            vmargin = 4,
        },
        gui.Panel{
            width = "100%",
            height = "auto",
            maxHeight = 520,
            vscroll = true,
            flow = "vertical",
            vmargin = 8,
            create = function(element)
                listPanel = element
            end,
        },
        gui.Label{
            text = "Loading the pool...",
            fontSize = 16,
            color = Styles.textColor,
            width = "100%",
            height = "auto",
            minHeight = 22,
            textAlignment = "center",
            create = function(element)
                statusLabel = element
            end,
        },
        gui.Button{
            text = "Close",
            fontSize = 20,
            width = 140,
            height = 42,
            halign = "center",
            vmargin = 8,
            click = function(element)
                dlg:DestroySelf()
            end,
        },
    }

    m_screen:AddChild(dlg)
    EncounterOfTheWeek.RefreshPool(function()
        SetStatus("")
        Rebuild()
    end)
end

--Admin: each pool encounter's difficulty, official and community alike, with
--minus / plus buttons that move it a notch (EncounterOfTheWeek.SetEncounterNotch).
--Mounted over the town screen; refetches the pool when it opens and after
--every change. Encounters from pulled modules are not listed.
function EncounterOfTheWeek.ShowDifficultyDialog()
    if m_screen == nil or not m_screen.valid then
        return
    end

    local dlg
    local listPanel
    local statusLabel
    --one change at a time: the buttons do nothing while a save is in flight.
    local busy = false

    local SetStatus = function(text, isError)
        if statusLabel ~= nil and statusLabel.valid then
            statusLabel.text = text or ""
            statusLabel.selfStyle.color = cond(isError, "#ff8888", Styles.textColor)
        end
    end

    local Rebuild
    local Change = function(entry, delta)
        if busy then
            return
        end
        local max = EncounterOfTheWeek.MAX_NOTCHES
        local target = math.max(-max, math.min(max, (entry.notch or 0) + delta))
        if target == (entry.notch or 0) then
            return
        end
        busy = true
        SetStatus("Saving " .. entry.title .. "...")
        EncounterOfTheWeek.SetEncounterNotch(entry.moduleid, entry.mapName, target, function(ok, message)
            if not ok then
                busy = false
                SetStatus("Could not change the difficulty: " .. tostring(message), true)
                return
            end
            EncounterOfTheWeek.RefreshPool(function()
                busy = false
                SetStatus("")
                Rebuild()
            end)
        end)
    end

    local NotchText = function(notch)
        if notch == 0 then
            return "0"
        end
        return string.format("%+d", notch)
    end

    Rebuild = function()
        if listPanel == nil or not listPanel.valid then
            return
        end
        local rows = {}
        local entries = EncounterOfTheWeek.GetEncounters() or {}
        if #entries == 0 then
            rows[1] = gui.Label{
                text = "The encounter pool is empty.",
                fontSize = 18,
                italics = true,
                color = Styles.textColor,
                width = "100%",
                height = "auto",
                textAlignment = "center",
                vmargin = 12,
            }
        end
        for _,entry in ipairs(entries) do
            local notch = entry.notch or 0
            local byline = cond(entry.official, "Official", entry.moduleName or entry.moduleid)
            if not entry.official and entry.author ~= nil and entry.author ~= "" then
                byline = string.format("%s, by %s", byline, entry.author)
            end
            rows[#rows+1] = gui.Panel{
                width = "100%",
                height = "auto",
                flow = "horizontal",
                vmargin = 4,
                gui.Panel{
                    width = "100%-170",
                    height = "auto",
                    flow = "vertical",
                    valign = "center",
                    gui.Label{
                        text = entry.title,
                        fontSize = 20,
                        bold = true,
                        color = Styles.textColor,
                        width = "100%",
                        height = "auto",
                    },
                    gui.Label{
                        text = byline,
                        fontSize = 14,
                        color = "#b8ad96",
                        width = "100%",
                        height = "auto",
                    },
                },
                gui.Button{
                    text = "-",
                    fontSize = 22,
                    width = 44,
                    height = 38,
                    valign = "center",
                    click = function(element)
                        Change(entry, -1)
                    end,
                },
                gui.Label{
                    text = NotchText(notch),
                    fontSize = 22,
                    bold = true,
                    color = cond(notch > 0, "#ff9966", cond(notch < 0, "#88ccff", Styles.textColor)),
                    width = 60,
                    height = 38,
                    valign = "center",
                    textAlignment = "center",
                },
                gui.Button{
                    text = "+",
                    fontSize = 22,
                    width = 44,
                    height = 38,
                    valign = "center",
                    click = function(element)
                        Change(entry, 1)
                    end,
                },
            }
        end
        listPanel.children = rows
    end

    dlg = gui.Panel{
        floating = true,
        width = 640,
        height = "auto",
        halign = "center",
        valign = "center",
        bgimage = "panels/square.png",
        bgcolor = "#111111ff",
        borderWidth = 2,
        borderColor = Styles.textColor,
        flow = "vertical",
        pad = 16,
        borderBox = true,
        styles = { Styles.Default },

        captureEscape = true,
        escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
        escape = function(element)
            element:DestroySelf()
        end,

        gui.Label{
            text = "Encounter Difficulty",
            fontSize = 32,
            bold = true,
            color = Styles.textColor,
            width = "auto",
            height = "auto",
            halign = "center",
            vmargin = 8,
        },
        gui.Label{
            text = string.format("Move an encounter up to %d notches harder or easier. One notch is what Challenge Mode adds: combat is balanced for one more hero (past six heroes, the monsters gain Levels worth about one more hero) and each montage has one more threat. Easier notches do the reverse. Challenge Mode adds its notch on top. Parties formed from now on play the new difficulty.", EncounterOfTheWeek.MAX_NOTCHES),
            fontSize = 15,
            color = "#b8ad96",
            width = "100%",
            height = "auto",
            textAlignment = "center",
            textWrap = true,
            vmargin = 4,
        },
        gui.Panel{
            width = "100%",
            height = "auto",
            maxHeight = 520,
            vscroll = true,
            flow = "vertical",
            vmargin = 8,
            create = function(element)
                listPanel = element
            end,
        },
        gui.Label{
            text = "Loading the pool...",
            fontSize = 16,
            color = Styles.textColor,
            width = "100%",
            height = "auto",
            minHeight = 22,
            textAlignment = "center",
            create = function(element)
                statusLabel = element
            end,
        },
        gui.Button{
            text = "Close",
            fontSize = 20,
            width = 140,
            height = 42,
            halign = "center",
            vmargin = 8,
            click = function(element)
                dlg:DestroySelf()
            end,
        },
    }

    m_screen:AddChild(dlg)
    EncounterOfTheWeek.RefreshPool(function()
        SetStatus("")
        Rebuild()
    end)
end

--Admin: the weekly assessment and the rotation. Lists every encounter in the
--pool that is not this week's, Proving Pits votes, plays and feedback beside
--each, best net vote first, each with "Make Encounter of the Week" (a second
--click confirms). Mounted over the town screen.
function EncounterOfTheWeek.ShowWeekDialog()
    if m_screen == nil or not m_screen.valid then
        return
    end

    local dlg
    local listPanel
    local headerLabel
    local statusLabel

    local SetStatus = function(text, isError)
        if statusLabel ~= nil and statusLabel.valid then
            statusLabel.text = text or ""
            statusLabel.selfStyle.color = cond(isError, "#ff8888", Styles.textColor)
        end
    end

    local Small = function(text, color)
        return gui.Label{
            text = text,
            fontSize = 14,
            color = color or "#b8ad96",
            width = "100%",
            height = "auto",
            textWrap = true,
        }
    end

    local Rebuild
    Rebuild = function(report)
        if listPanel == nil or not listPanel.valid then
            return
        end
        local current = EncounterOfTheWeek.CurrentEncounterKey()
        local past = EncounterOfTheWeek.PastEncounterKeys()
        local pastTitles = {}
        for _,key in ipairs(past) do
            pastTitles[#pastTitles+1] = EncounterOfTheWeek.EncounterTitle(key)
        end
        if headerLabel ~= nil and headerLabel.valid then
            local week = EncounterOfTheWeek.GetWeek()
            if current == nil then
                headerLabel.text = "No Encounter of the Week is set yet. Choose one below."
            else
                headerLabel.text = string.format("Week %s: <b>%s</b>\nPast: %s", tostring(week ~= nil and week.week or "?"),
                    EncounterOfTheWeek.EncounterTitle(current), cond(#pastTitles > 0, table.concat(pastTitles, ", "), "none"))
            end
        end

        local byKey = {}
        for _,e in ipairs(report ~= nil and report.encounters or {}) do
            byKey[e.encounter] = e
        end
        local entries = {}
        for _,entry in ipairs(EncounterOfTheWeek.GetEncounters() or {}) do
            if entry.key ~= current then
                entries[#entries+1] = entry
            end
        end
        table.sort(entries, function(a, b)
            local ea, eb = byKey[a.key], byKey[b.key]
            local va = ea ~= nil and ((ea.up or 0) - (ea.down or 0)) or 0
            local vb = eb ~= nil and ((eb.up or 0) - (eb.down or 0)) or 0
            if va ~= vb then
                return va > vb
            end
            return a.title < b.title
        end)

        local rows = {}
        for _,entry in ipairs(entries) do
            local stats = byKey[entry.key]
            local kind = "Proving Pits"
            if EncounterOfTheWeek.IsScheduledEncounter(entry.key) then
                kind = "Past Encounter of the Week"
            elseif entry.official then
                kind = "Official module (retired)"
            end
            local details = {
                gui.Label{
                    text = entry.title,
                    fontSize = 20,
                    bold = true,
                    color = Styles.textColor,
                    width = "100%",
                    height = "auto",
                },
                Small(string.format("%s -- %s%s", kind, entry.moduleName or entry.moduleid,
                    cond(entry.author ~= nil and entry.author ~= "", " by " .. tostring(entry.author), ""))),
                Small(string.format("%d up, %d down, %d play%s",
                    stats ~= nil and stats.up or 0, stats ~= nil and stats.down or 0,
                    stats ~= nil and stats.plays or 0, cond(stats ~= nil and stats.plays == 1, "", "s")), "#e6dcc6"),
            }
            for _,f in ipairs(stats ~= nil and stats.feedback or {}) do
                if f.feedback ~= nil and f.feedback ~= "" or (f.vote or 0) ~= 0 then
                    local vote = cond((f.vote or 0) > 0, "up", cond((f.vote or 0) < 0, "down", "no vote"))
                    details[#details+1] = Small(string.format("  %s (%s): %s", f.name or "?", vote, f.feedback or ""), "#d9d0bd")
                end
            end
            rows[#rows+1] = gui.Panel{
                width = "100%",
                height = "auto",
                flow = "horizontal",
                vmargin = 6,
                gui.Panel{
                    width = "100%-230",
                    height = "auto",
                    flow = "vertical",
                    valign = "center",
                    children = details,
                },
                gui.Button{
                    text = "Make Encounter of the Week",
                    fontSize = 15,
                    width = 220,
                    height = 38,
                    valign = "center",
                    data = { confirming = false },
                    resetConfirm = function(element)
                        element.data.confirming = false
                        element.text = "Make Encounter of the Week"
                    end,
                    click = function(element)
                        if not element.data.confirming then
                            element.data.confirming = true
                            element.text = "Click again to confirm"
                            element:ScheduleEvent("resetConfirm", 4)
                            return
                        end
                        SetStatus("Rotating the week...")
                        EncounterOfTheWeek.SetWeek(entry.key, function(ok, result)
                            if not ok then
                                SetStatus("Could not set the week: " .. tostring(result), true)
                                return
                            end
                            SetStatus(entry.title .. " is now the Encounter of the Week.")
                            dmhub.Schedule(0.5, function()
                                if dlg ~= nil and dlg.valid then
                                    EncounterOfTheWeek.DangerReport(function(okReport, newReport)
                                        Rebuild(cond(okReport, newReport, nil))
                                    end)
                                end
                            end)
                        end)
                    end,
                },
            }
        end
        if #rows == 0 then
            rows[1] = Small("The pool holds no other encounters.")
        end
        listPanel.children = rows
    end

    dlg = gui.Panel{
        floating = true,
        width = 860,
        height = "auto",
        halign = "center",
        valign = "center",
        bgimage = "panels/square.png",
        bgcolor = "#111111ff",
        borderWidth = 2,
        borderColor = Styles.textColor,
        flow = "vertical",
        pad = 16,
        borderBox = true,
        styles = { Styles.Default },

        captureEscape = true,
        escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
        escape = function(element)
            element:DestroySelf()
        end,

        gui.Label{
            text = "Encounter of the Week",
            fontSize = 32,
            bold = true,
            color = Styles.textColor,
            width = "auto",
            height = "auto",
            halign = "center",
            vmargin = 8,
        },
        gui.Label{
            text = "",
            fontSize = 17,
            color = Styles.textColor,
            width = "100%",
            height = "auto",
            textAlignment = "center",
            textWrap = true,
            vmargin = 4,
            create = function(element)
                headerLabel = element
            end,
        },
        gui.Panel{
            width = "100%",
            height = "auto",
            maxHeight = 600,
            vscroll = true,
            flow = "vertical",
            vmargin = 8,
            rpad = 12,
            borderBox = true,
            create = function(element)
                listPanel = element
            end,
        },
        gui.Label{
            text = "Loading the week's report...",
            fontSize = 16,
            color = Styles.textColor,
            width = "100%",
            height = "auto",
            minHeight = 22,
            textAlignment = "center",
            create = function(element)
                statusLabel = element
            end,
        },
        gui.Button{
            text = "Close",
            fontSize = 20,
            width = 140,
            height = 42,
            halign = "center",
            vmargin = 8,
            click = function(element)
                dlg:DestroySelf()
            end,
        },
    }

    m_screen:AddChild(dlg)
    EncounterOfTheWeek.RefreshPool(function()
        EncounterOfTheWeek.DangerReport(function(ok, report)
            if dlg == nil or not dlg.valid then
                return
            end
            if ok then
                SetStatus("")
                Rebuild(report)
            else
                SetStatus("Could not load the report: " .. tostring(report), true)
                Rebuild(nil)
            end
        end)
    end)
end

--The town screen's late-join pieces (joining a party under way), filled in
--by CreateScreen for each screen it builds.
local Late = {}

--What a party's host chose when forming it (ShowCreateDialog): who plays,
--whether anyone may watch, and a public party's tag. Records made by older
--clients carry only `public`, and always allowed watchers.
local PartyChoice = {}

--"solo", "friends" or "public".
function PartyChoice.Playing(record)
    local p = record ~= nil and record.playing or nil
    if p == "solo" or p == "friends" or p == "public" then
        return p
    end
    return cond(record ~= nil and record.public == true, "public", "friends")
end

function PartyChoice.Watchable(record)
    return record ~= nil and record.observers ~= false
end

--The host chose voice chat (Discord): its members talk while the party forms
--in town, and on into the game (Draw Steel V/DiscordVoice.lua).
function PartyChoice.Voice(record)
    return record ~= nil and record.communication == "voice"
end

--The "Voice" tag shown after a voice party's name.
function PartyChoice.VoiceTag()
    return "<color=#9aa8ff>" .. T("eotw.party.tag_voice") .. "</color>"
end

--May this user offer voice chat when forming a party? Only those with access
--to Discord voice: admins for now, in a build with Discord.
function PartyChoice.CanOfferVoice()
    local voice = rawget(_G, "DiscordVoice")
    if voice == nil or not dmhub.isAdminAccount then
        return false
    end
    local account = voice.Status().account
    return account ~= "unsupported" and account ~= "off"
end

--What follows a party's name in lists: "(solo)" / "(private)", or a public
--party's tag, then a voice party's Voice tag; "" when there is nothing to
--add. Starts with spaces.
function PartyChoice.NameSuffix(record, privateKey)
    local suffix = ""
    if record.public ~= true then
        if PartyChoice.Playing(record) == "solo" then
            suffix = "  " .. T("eotw.party.row_tag_solo")
        else
            suffix = "  " .. T(privateKey)
        end
    elseif record.partyTag == "beginners" then
        suffix = "  <color=#a9d48a>" .. T("eotw.party.tag_beginners") .. "</color>"
    elseif record.partyTag == "experienced" then
        suffix = "  <color=#ffb27a>" .. T("eotw.party.tag_experienced") .. "</color>"
    end
    if PartyChoice.Voice(record) then
        suffix = suffix .. "  " .. PartyChoice.VoiceTag()
    end
    return suffix
end

--The town screen's social rail (EotwSocialRail.lua) and the layout around
--it, filled in by CreateScreen for each screen it builds: width is the
--rail's current width; the town (map, plaque, hero strip, location scenes)
--lays out in the stage, the space left of it.
local Rail = {}

--Games whose city roster record the town still has to leave (see
--CityLeaves.Leave in CreateScreen). File level so a pending leave outlives
--the screen that queued it.
local CityLeaves = { pending = {} }

--Town chat text helpers (file level: CreateScreen is at the 200-local limit).

--Chat text shown as typed: rich-text tags in it are not applied.
local ChatPlain = function(text)
    return "<noparse>" .. string.gsub(text, "</?[nN][oO][pP][aA][rR][sS][eE]>", "") .. "</noparse>"
end

--Characters a web address may contain. Spaces, quotes and < > are left
--out, so a link ends with its word and can never break the markup.
local URL_CHARS = "[%w%-%._~:/%?#%[%]@!%$&%(%)%*%+,;=%%]"
local URL_PATTERNS = { "https?://" .. URL_CHARS .. "+", "%f[%w]www%." .. URL_CHARS .. "+" }

--ChatPlain, but with each web address turned into a link. Returns the
--rich text and the list of urls. A link's id is its index in that list,
--so the url itself never goes inside a tag.
--- @param text string
--- @param urls? string[] links found are added to this list (a new one if nil)
--- @return string richText
--- @return string[] urls
local ChatLinkify = function(text, urls)
    local parts = {}
    urls = urls or {}
    local pos = 1
    while true do
        local s, e = nil, nil
        for _,pattern in ipairs(URL_PATTERNS) do
            local ps, pe = string.find(text, pattern, pos)
            if ps ~= nil and (s == nil or ps < s) then
                s, e = ps, pe
            end
        end
        if s == nil or e == nil then
            break
        end
        local url = string.sub(text, s, e)
        --punctuation ending a sentence is not part of the address, nor is
        --a ")" closing a bracket that opened before it.
        while #url > 0 do
            local last = string.sub(url, -1)
            local trim = string.find(".,;:!?", last, 1, true) ~= nil
            if last == ")" then
                local _, opens = string.gsub(url, "%(", "")
                local _, closes = string.gsub(url, "%)", "")
                trim = closes > opens
            end
            if not trim then
                break
            end
            url = string.sub(url, 1, -2)
        end
        if s > pos then
            parts[#parts+1] = ChatPlain(string.sub(text, pos, s - 1))
        end
        if string.find(url, "^https?://%w") or string.find(url, "^www%.%w") then
            urls[#urls+1] = url
            parts[#parts+1] = string.format("<link=%d><color=#8fc7ff><u>%s</u></color></link>", #urls, ChatPlain(url))
            pos = s + #url
        else
            --just "http://" or "www." on its own: leave it as text.
            parts[#parts+1] = ChatPlain(string.sub(text, s, e))
            pos = e + 1
        end
    end
    if pos <= #text then
        parts[#parts+1] = ChatPlain(string.sub(text, pos))
    end
    return table.concat(parts), urls
end

--Chat markdown, the subset Discord uses, so a line reads the same in town
--and on Discord. Only these marks become tags; the text itself always goes
--through ChatPlain, so nothing typed can inject rich text.
local ChatMd = {}
ChatMd.TAGS = {
    ["**"] = { "<b>", "</b>" },
    ["__"] = { "<u>", "</u>" },
    ["~~"] = { "<s>", "</s>" },
    ["*"] = { "<i>", "</i>" },
    ["_"] = { "<i>", "</i>" },
}
ChatMd.CODE_OPEN = "<mark=#ffffff1c><color=#f0d9a8>"
ChatMd.CODE_CLOSE = "</color></mark>"
ChatMd.QUOTE = "<color=#ffffff59><b>|</b></color> "
--U+2022 (bullet), written as bytes because sources must stay ASCII.
ChatMd.BULLET = string.char(0xE2, 0x80, 0xA2)
ChatMd.HEADING_SIZES = { 130, 115, 105 }

--One line's inline marks: **bold**, *italic* / _italic_, __underline__,
--~~strike~~, `code`, [label](https://...) and \ before a mark to show it.
--A mark with no closer later on the line shows as typed.
--- @param line string
--- @param urls string[] links found are added here
--- @return string
ChatMd.Inline = function(line, urls)
    local out = {}
    local buf = {}
    ---@type string[]
    local open = {}
    local function Flush()
        if #buf > 0 then
            out[#out+1] = (ChatLinkify(table.concat(buf), urls))
            buf = {}
        end
    end
    local function IsOpen(mark)
        for _,m in ipairs(open) do
            if m == mark then
                return true
            end
        end
        return false
    end
    local i = 1
    local n = #line
    while i <= n do
        local c = string.sub(line, i, i)
        local two = string.sub(line, i, i + 1)
        --a web address is copied whole, so a_b inside it stays text.
        local urlEnd = nil
        if c == "h" or c == "w" then
            for _,pattern in ipairs(URL_PATTERNS) do
                local _, e = string.find(line, "^" .. pattern, i)
                if e ~= nil then
                    urlEnd = e
                    break
                end
            end
        end
        local label, url, afterLink = nil, nil, nil
        if c == "[" then
            label, url, afterLink = string.match(line, "^%[([^%]]+)%]%((https?://[^%s%)]+)%)()", i)
        end
        if urlEnd ~= nil then
            buf[#buf+1] = string.sub(line, i, urlEnd)
            i = urlEnd + 1
        elseif c == "\\" and i < n and string.find(string.sub(line, i + 1, i + 1), "%p") then
            buf[#buf+1] = string.sub(line, i + 1, i + 1)
            i = i + 2
        elseif c == "`" and (string.find(line, "`", i + 2, true) or 0) > i + 1 then
            local close = string.find(line, "`", i + 2, true) --[[@as integer]]
            Flush()
            out[#out+1] = ChatMd.CODE_OPEN .. ChatPlain(string.sub(line, i + 1, close - 1)) .. ChatMd.CODE_CLOSE
            i = close + 1
        elseif label ~= nil and url ~= nil then
            Flush()
            urls[#urls+1] = url
            out[#out+1] = string.format("<link=%d><color=#8fc7ff><u>%s</u></color></link>", #urls, ChatPlain(label))
            i = afterLink --[[@as integer]]
        else
            local mark = nil
            if two == "**" or two == "__" or two == "~~" then
                mark = two
            elseif c == "*" or c == "_" then
                mark = c
            end
            local used = false
            if mark ~= nil then
                local before = string.sub(line, i - 1, i - 1)
                local after = string.sub(line, i + #mark, i + #mark)
                if IsOpen(mark) then
                    --a closer follows text, and _ must end a word (so snake_case stays).
                    if before ~= "" and string.find(before, "%s") == nil and (mark ~= "_" or string.find(after, "%w") == nil) then
                        Flush()
                        --close down to this mark, then reopen the ones above it, so tags nest.
                        local reopen = {}
                        while #open > 0 do
                            local top = table.remove(open)
                            out[#out+1] = ChatMd.TAGS[top][2]
                            if top == mark then
                                break
                            end
                            table.insert(reopen, 1, top)
                        end
                        for _,m in ipairs(reopen) do
                            out[#out+1] = ChatMd.TAGS[m][1]
                            open[#open+1] = m
                        end
                        used = true
                    end
                elseif after ~= "" and string.find(after, "%s") == nil
                    and (mark ~= "_" or string.find(before, "%w") == nil)
                    and string.find(line, mark, i + #mark + 1, true) ~= nil then
                    Flush()
                    out[#out+1] = ChatMd.TAGS[mark][1]
                    open[#open+1] = mark
                    used = true
                end
            end
            local token = mark or c
            if not used then
                buf[#buf+1] = token
            end
            i = i + #token
        end
    end
    Flush()
    for k = #open, 1, -1 do
        out[#out+1] = ChatMd.TAGS[open[k]][2]
    end
    return table.concat(out)
end

--A chat message as rich text, read as Discord markdown: the inline marks
--above plus ```code blocks```, # headings, -# small text, > and >>> quotes
--and - lists. Returns the rich text and its urls, as ChatLinkify does.
--- @param text string
--- @return string richText
--- @return string[] urls
ChatMd.Render = function(text)
    ---@type string[]
    local urls = {}
    local lines = {}
    local inCode = false
    local quoteRest = false
    for line in string.gmatch(text .. "\n", "(.-)\n") do
        local oneLineCode = string.match(line, "^%s*```(.-)```%s*$")
        if oneLineCode ~= nil and not inCode then
            lines[#lines+1] = ChatMd.CODE_OPEN .. ChatPlain(oneLineCode) .. ChatMd.CODE_CLOSE
        elseif string.find(line, "^%s*```") then
            --a fence opens or closes a block; a language name after it is dropped.
            inCode = not inCode
        elseif inCode then
            lines[#lines+1] = ChatMd.CODE_OPEN .. ChatPlain(line) .. ChatMd.CODE_CLOSE
        else
            local prefix, suffix = "", ""
            local body = line
            --">>> " quotes the rest of the message, "> " just its line.
            local quoted = string.match(body, "^>>>%s(.*)$")
            if quoted ~= nil or body == ">>>" then
                quoteRest = true
                body = quoted or ""
            else
                quoted = string.match(body, "^>%s(.*)$")
                if quoted ~= nil then
                    prefix = ChatMd.QUOTE
                    body = quoted
                end
            end
            if quoteRest then
                prefix = ChatMd.QUOTE
            end
            local hashes, heading = string.match(body, "^(#+)%s+(.*)$")
            local small = string.match(body, "^%-#%s+(.*)$")
            if small ~= nil then
                prefix = prefix .. "<size=80%><color=#ffffff99>"
                suffix = "</color></size>"
                body = small
            elseif hashes ~= nil and #hashes <= #ChatMd.HEADING_SIZES then
                prefix = string.format("%s<b><size=%d%%>", prefix, ChatMd.HEADING_SIZES[#hashes])
                suffix = "</size></b>"
                body = heading
            else
                local indent, item = string.match(body, "^(%s*)[%-%*]%s+(.*)$")
                if item ~= nil then
                    prefix = prefix .. string.rep("    ", math.min(math.floor(#indent / 2), 3)) .. "  " .. ChatMd.BULLET .. " "
                    body = item
                end
            end
            lines[#lines+1] = prefix .. ChatMd.Inline(body, urls) .. suffix
        end
    end
    return table.concat(lines, "\n"), urls
end

--Builds the full-screen EotW panel: overview text, the games list driven by
--the lobby's /state/games roster, and the lobby chat + presence column.
CreateScreen = function(args)
    local dialog = args.titlescreen.data.dialog

    --Author at 1920x1080 logical resolution, using the shop screen's scale
    --math: on wider-than-16:9 screens scale by height instead, keeping 1080
    --logical height with the content centering in the extra logical width.
    local uiscale = dialog.width / 1920
    local panelHeight = 1920 * (dialog.height / dialog.width)
    local panelWidth = 1920
    if panelHeight < 1080 then
        uiscale = dialog.height / 1080
        panelHeight = 1080
        panelWidth = dialog.width / uiscale
    end

    Rail.width = EotwSocialRail.WIDTH
    Rail.chatPlaced = false
    Rail.panel = nil
    Rail.stage = nil
    --the town's own width: the screen less the rail.
    Rail.ContentWidth = function()
        return panelWidth - Rail.width
    end
    --a party view's card spans the stage, as the scene's header shrinks to
    --a line (see SceneHeader) to make room for a full party's six heroes.
    Rail.PartyCardWidth = function()
        return Rail.ContentWidth() - 88
    end

    --The lobby connection. nil when the running engine predates the
    --lobbies bridge; the screen then shows a needs-update note instead.
    local lobbiesApi = rawget(_G, "lobbies")
    local m_conn = nil
    if lobbiesApi ~= nil then
        m_conn = lobbiesApi:Connect(LOBBY_ID, EotwRoster.CityOptions())
        EotwRoster.Attach(m_conn)
    end

    --forward-declared refresh targets (assigned when the panels are built).
    local chatMessagesPanel = nil
    local presenceLabel = nil
    local statusLabel = nil
    local chatErrorLabel = nil
    local chatTitleLabel = nil
    local chatTabRow = nil
    local chatInput = nil

    --whether the chat is showing (the social rail is open), and per channel
    --the last-viewed mark taken when it showed: newer messages sit below the
    --New divider until it hides (or we post).
    local m_chatOpen = true
    local m_chatDividers = {}
    --follow new messages to the bottom unless the player has scrolled up
    --to read history; reset on opening the drawer or changing channel.
    local m_chatStickBottom = true
    local m_chatChannel = nil
    --in a party view the drawer has a Town Chat and a Game Chat tab; this
    --is the one showing ("town" or "game"). Entering a party keeps it.
    local m_chatTab = "town"

    --The party boards: the Town Gate's ("gate": the Encounter of the Week
    --and the past ones), the Proving Pits' ("danger") and, during its siege,
    --the Great Forge's ("forge": its fight). Each is the body of its
    --location's scene; the Gate's and the Proving Pits' are built once and
    --kept, the Forge's with its scene. RefreshGames renders each that is
    --built. Per board: { list, title, error, controls, creatorButton,
    --pastButton, cardWidth }.
    local PARTY_MODES = { "gate", "danger", "forge" }
    local m_partyUI = { gate = {}, danger = {}, forge = {} }

    local resultPanel = nil
    ---@type fun(key: string, explicitPart?: boolean, difficulty?: string, board?: string)
    local ShowCreateDialog = nil
    ---@type fun()
    local ShowAllEncountersDialog = nil
    ---@type fun()
    local ShowCreatorFeedbackDialog = nil
    --Proving Pits votes from the city's danger-stats, { [key] = {up, down,
    --plays} }.
    local m_dangerStats = {}

    --When set, the games area shows this game's lobby view (slots + your
    --heroes) instead of the games list, and the chat drawer gains a tab
    --for the game's private chat channel.
    local m_viewGameid = nil

    --The hero-card keys ("userid|kind|id") rendered by the last game-view
    --build. nil right after opening a view, so the first build renders
    --without animation; afterwards any hero not in this set is NEW and its
    --card plays the grow + fade-in entrance.
    local m_knownHeroCards = nil

    --The party whose host is choosing how long to blow the horn for (the
    --button row shows the 2/5/10 minute choices instead), or nil.
    local m_hornPickerFor = nil

    --Milliseconds the party's horn still sounds, or 0. While it sounds the
    --server refuses Begin unless every slot is filled.
    local HornRemainingMs = function(record)
        if type(record.hornUntil) ~= "number" then
            return 0
        end
        return math.max(0, record.hornUntil - dmhub.serverTimeMilliseconds)
    end

    local FormatCountdown = function(ms)
        local secs = math.ceil(ms / 1000)
        return string.format("%d:%02d", math.floor(secs / 60), secs % 60)
    end

    --Other players' roster heroes, read from the City for their cards, keyed
    --"userid|heroid": a detached token once loaded, false while the request
    --is out or after it failed (so each hero is asked for once per screen).
    ---@type table<string, CharacterToken|false>
    local m_remoteHeroTokens = {}

    --forward decls (assigned below; captured by earlier click handlers).
    --OpenGameView is assigned during setup, before any handler can run.
    ---@type fun()
    local RefreshGames = nil
    ---@type fun(gameid: string)
    local OpenGameView = nil
    local CloseGameView = nil
    local BuildGameView = nil
    local ShowAddHeroDialog = nil
    ---@type fun()
    local RefreshChat = nil
    local AttachMonitors = nil

    --the one modal dialog (create-game or add-hero) open over the screen;
    --guards against stacking a second copy from a double click.
    local m_modalDialog = nil

    local ShowGamesError = function(message)
        for _,mode in ipairs(PARTY_MODES) do
            local label = m_partyUI[mode].error
            if label ~= nil and label.valid then
                label:FireEvent("showError", message)
            end
        end
    end

    local AreaTitle = function(text, createfn)
        return gui.Label{
            text = text,
            fontSize = 30,
            bold = true,
            color = Styles.textColor,
            width = "auto",
            height = "auto",
            halign = "center",
            vmargin = 16,
            create = createfn,
        }
    end

    --True when a channel holds someone else's message newer than our
    --last look at it.
    local ChatUnread = function(channel, chat)
        if chat == nil then
            return false
        end
        local viewed = dmhub.GetSettingValue("eotw:chatlastviewed")
        local seen = type(viewed) == "table" and viewed[channel] or 0
        for _,msg in pairs(chat) do
            if type(msg) == "table" and type(msg.ts) == "number" and msg.ts > seen and msg.userid ~= dmhub.loginUserid then
                return true
            end
        end
        return false
    end

    --One of the chat drawer's two tabs; a red NEW marks unread messages.
    local ChatTab = function(tab, text)
        return gui.Label{
            classes = { "chatTab" },
            bgimage = "panels/square.png",
            text = text,
            fontSize = 20,
            bold = true,
            color = Styles.textColor,
            textAlignment = "center",
            width = "50%",
            height = "100%",
            refreshTab = function(element, info)
                element:SetClass("selected", info.selected == tab)
                element.text = cond(info.unread[tab], text .. " <color=#f23f43><size=70%>" .. T("eotw.chat.tab_new") .. "</size></color>", text)
            end,
            press = function(element)
                if m_chatTab ~= tab then
                    m_chatTab = tab
                    RefreshChat()
                end
            end,
        }
    end

    --A board's scene card is narrow over its lists, so the art (the Gate's
    --tower, the Proving Pits' monster) stays clear, and wide in a party view,
    --where a full party's six hero cards need one row. The list panel sits in
    --the board, which sits in the card.
    local CARD_WIDTH_LIST = { gate = 900, danger = 900, forge = 860 }
    local SetCardWidth = function(mode, width)
        local ui = m_partyUI[mode]
        if width == ui.cardWidth or ui.list == nil or not ui.list.valid then
            return
        end
        local body = ui.list.parent
        local card = body ~= nil and body.parent or nil
        if card ~= nil then
            ui.cardWidth = width
            card.selfStyle.width = width
            --the scene's header shrinks to one line beside the party.
            if card.parent ~= nil then
                card.parent:FireEventTree("sceneCompact", width == Rail.PartyCardWidth())
            end
        end
    end

    --A small cream heading over a group of rows in a location's card.
    local ListSectionTitle = function(text)
        return gui.Label{
            text = string.upper(text),
            fontSize = 17,
            bold = true,
            color = "#d9b56a",
            width = "100%",
            height = "auto",
            tmargin = 14,
            bmargin = 6,
        }
    end

    local EmptyNote = function(text)
        return gui.Label{
            text = text,
            fontSize = 20,
            color = Styles.textColor,
            opacity = 0.6,
            width = "90%",
            height = "auto",
            halign = "center",
            textAlignment = "center",
            vmargin = 24,
        }
    end

    --A chat message's time: "3:42 PM" today, "Oct 19, 3:42 PM" before.
    local FormatChatTime = function(ms)
        local secs = math.floor(ms / 1000)
        local t = os.date("*t", secs) --[[@as osdate]]
        local now = os.date("*t") --[[@as osdate]]
        local hour = t.hour % 12
        if hour == 0 then
            hour = 12
        end
        local clock = cond(t.hour < 12, T("eotw.chat.time_am", { time = string.format("%d:%02d", hour, t.min) }), T("eotw.chat.time_pm", { time = string.format("%d:%02d", hour, t.min) }))
        if t.year == now.year and t.yday == now.yday then
            return clock
        end
        return string.format("%s, %s", os.date("%b %d", secs), clock)
    end

    --The red line between unread chat messages and those already seen.
    local ChatNewDivider = function()
        local red = "#f23f43"
        return gui.Panel{
            width = "96%",
            height = 18,
            halign = "left",
            vmargin = 6,
            flow = "horizontal",
            gui.Panel{
                bgimage = "panels/square.png",
                bgcolor = red,
                width = "100%-52",
                height = 1,
                valign = "center",
            },
            gui.Label{
                text = T("eotw.chat.new_divider"),
                fontSize = 12,
                bold = true,
                color = "#ffffff",
                bgimage = "panels/square.png",
                bgcolor = red,
                width = 44,
                height = 16,
                lmargin = 8,
                valign = "center",
                textAlignment = "center",
            },
        }
    end

    -- refreshers: rebuild each region from the lobby document ---------

    --One action button on a game row.
    local RowButton = function(text, clickfn)
        return gui.Button{
            text = text,
            fontSize = 20,
            width = 130,
            height = 40,
            halign = "right",
            valign = "center",
            hmargin = 4,
            click = clickfn,
        }
    end

    --The latest roster record for a game (nil if it vanished).
    local GetGameRecord = function(gameid)
        if m_conn == nil or gameid == nil then
            return nil
        end
        local games = m_conn:GetPath("/state/games")
        return games ~= nil and games[gameid] or nil
    end

    --A mutable copy of our own hero-slot claim in a record.
    local MyHeroesCopy = function(record)
        local result = {}
        local player = record.players ~= nil and record.players[dmhub.loginUserid] or nil
        if player ~= nil and player.heroes ~= nil then
            for _,h in ipairs(player.heroes) do
                result[#result+1] = {
                    kind = h.kind,
                    id = h.id,
                    name = h.name,
                    className = h.className,
                    ancestry = h.ancestry,
                    level = h.level,
                    --the city marks a hero who already won this party's
                    --encounter (in Challenge Mode: its challenge); the game
                    --side skips their Victory.
                    completed = h.completed,
                    --Challenge Mode: the hero has won the normal mode (one
                    --Victory for the challenge, not two).
                    completedNormal = h.completedNormal,
                    --Deadly Mode: the hero has won the challenge (one
                    --Victory less for Deadly).
                    completedChallenge = h.completedChallenge,
                }
            end
        end
        return result
    end

    --Replace our hero claim server-side; the roster broadcast refreshes
    --the view.
    local SetHeroes = function(gameid, heroes)
        if m_conn == nil then
            return
        end
        m_conn:Request{
            action = "set-heroes",
            args = { gameid = gameid, heroes = heroes },
            error = ShowGamesError,
        }
    end

    --The set-heroes entry for one of our roster heroes (a list-heroes view).
    --The city rewrites the display fields from its stored summary anyway;
    --live working-copy values just keep our own view current until it does.
    local RosterHeroSpec = function(hero)
        local summary = hero.summary or {}
        local spec = {
            kind = "roster",
            id = hero.heroid,
            name = summary.name or T("eotw.hero.fallback_name"),
            className = summary.className or "",
            ancestry = summary.ancestry,
            level = summary.level,
        }
        local tok = dmhub.GetCharacterById(hero.heroid)
        if tok ~= nil then
            spec.className, spec.ancestry, spec.level = EotwRoster.HeroDetails(tok)
        end
        return spec, tok
    end

    --Bring our active heroes into a party we just formed or joined (user
    --direction 2026-10-03): as many as fit the open slots and our per-player
    --cap of 4, in roster order. Runs only while we hold no heroes there, so
    --it never undoes a pick. Heroes in another party are skipped, except in
    --leavingGameid, the party we are walking out of (its leave-game was sent
    --first, and the city handles requests in order).
    local ClaimActiveHeroes = function(gameid, leavingGameid)
        if m_conn == nil then
            return
        end
        local record = GetGameRecord(gameid)
        local slotsTotal = MAX_HEROES
        local slotsFilled = 0
        if record ~= nil then
            if #MyHeroesCopy(record) > 0 then
                return
            end
            slotsTotal = math.min(record.slotsTotal or MAX_HEROES, MAX_HEROES)
            slotsFilled = record.slotsFilled or 0
        end
        local space = math.min(4, slotsTotal - slotsFilled)

        local busy = {}
        for otherid,other in pairs(m_conn:GetPath("/state/games") or {}) do
            local player = other.players ~= nil and other.players[dmhub.loginUserid] or nil
            if otherid ~= gameid and otherid ~= leavingGameid and player ~= nil then
                for _,h in ipairs(player.heroes or {}) do
                    busy[h.id] = true
                end
            end
        end

        local heroes = {}
        for _,hero in ipairs(EotwRoster.ActiveHeroes()) do
            if #heroes >= space then
                break
            end
            --a dying hero must rest at the inn before setting out again.
            if hero.status ~= "fallen" and not busy[hero.heroid] and not EotwRoster.IsDying(hero.heroid) then
                heroes[#heroes+1] = (RosterHeroSpec(hero))
            end
        end
        if #heroes == 0 then
            return
        end
        m_conn:Request{
            action = "set-heroes",
            args = { gameid = gameid, heroes = heroes },
            --automatic, so a refusal (a slot taken meanwhile) is not an
            --error to the player: the party is joined either way and the
            --heroes can still be added by hand.
            error = function(message)
                printf("EotW: could not bring in active heroes: %s", tostring(message))
            end,
        }
    end

    ---- one-EotW-game-per-account support --------------------------------
    --Each account keeps at most one EotW game, held in a dedicated account
    --slot (lobby.eotwGameid) rather than the campaigns list. Entering a NEW
    --game destroys the previous one: the host's copy is deleted outright
    --(lobby record marked deleted + the game's Durable Object released);
    --a game someone else hosts is just left. Reads of the new engine APIs
    --are guarded so builds that predate them degrade to the old behavior
    --(unknown members on userdata read as nil, not an error).

    --The slot's gameid, or nil (also nil on engine builds without the slot).
    local EotwSlotGameid = function()
        return lobby.eotwGameid
    end

    --resume-row state, maintained by RefreshResumeState (defined after
    --RefreshGames, which it triggers when the async lookup lands).
    local m_resumeGameid = nil
    local m_resumeInfo = nil
    local RefreshResumeState = nil

    --Give up an EotW game for good. The eotwAbandonGame cloud function
    --deletes it (and releases its storage) only when no other member still
    --holds it in their Encounter of the Week slot -- whoever we are, owner or
    --not, since only the server may delete a game for a non-owner. Then we
    --leave it: off its player list, account slot cleared.
    local AbandonGame = function(gameid, gameinfo)
        local function Leave()
            if gameinfo ~= nil then
                gameinfo:Leave()
            end
        end
        net.Post{
            url = dmhub.cloudFunctionsBaseUrl .. "/eotwAbandonGame",
            data = { gameid = gameid },
            success = function(data)
                if type(data) == "table" and data.ok then
                    printf("EotW: abandoned game %s is deleted (storage released: %s)", gameid, tostring(data.released))
                else
                    --usually "Other players still have this game": they play on.
                    printf("EotW: abandoned game %s stays for the others: %s", gameid,
                        tostring(type(data) == "table" and data.error or "invalid response"))
                end
                Leave()
            end,
            error = function(msg)
                printf("EotW: could not reach eotwAbandonGame for %s: %s", gameid, tostring(msg))
                Leave()
            end,
        }
    end

    --Games whose city roster record we still have to leave. The town cleans
    --up an abandoned or finished game as soon as it opens, usually before
    --the city connection has authenticated, and a request sent then fails
    --at once; left unsent, the record stays listed as under way (with the
    --party "away from town") and our own town heartbeat keeps it alive.
    --Sent again each time the connection comes up. The table is declared
    --at file level: CreateScreen is at Lua's 200-local cap.

    --Leave a game's city roster record (a host leaving drops the record and
    --its game chat), now if connected, else when the connection comes up.
    CityLeaves.Leave = function(gameid)
        if m_conn == nil or not m_conn.connected then
            CityLeaves.pending[gameid] = true
            return
        end
        CityLeaves.pending[gameid] = nil
        m_conn:Request{
            action = "leave-game",
            args = { gameid = gameid },
            error = function(message)
                --dropped before the server answered: try again on reconnect.
                --Any other refusal (not registered, not a member) means
                --there is nothing left to leave.
                if m_conn == nil or not m_conn.connected then
                    CityLeaves.pending[gameid] = true
                else
                    printf("EotW: leave-game %s: %s", gameid, tostring(message))
                end
            end,
        }
    end

    CityLeaves.Flush = function()
        if m_conn == nil or not m_conn.connected then
            return
        end
        local ids = {}
        for gameid,_ in pairs(CityLeaves.pending) do
            ids[#ids+1] = gameid
        end
        for _,gameid in ipairs(ids) do
            printf("EotW: leaving city roster record of %s", gameid)
            CityLeaves.Leave(gameid)
        end
    end

    --Destroy/leave the EotW game we had before entering a new one, and
    --drop any lobby roster record we still hold for it.
    --opts.abandon: walking away from a game others may still be playing --
    --AbandonGame above, rather than the owner deleting it from under them.
    --Without it (a concluded game), the owner deletes and others leave.
    local DestroyPreviousGame = function(prevGameid, opts)
        opts = opts or {}
        if prevGameid == nil then
            return
        end
        --analytics: a run this player still had open in it ends here.
        pcall(EotwAnalytics.CloseRun, prevGameid, opts.how or cond(opts.abandon, "replaced", "cleanup"))
        m_resumeGameid = nil
        m_resumeInfo = nil
        CityLeaves.Leave(prevGameid)
        --its heroes' consumables perish.
        EotwRoster.EndTrip(prevGameid)
        lobby:LookupGame(prevGameid, function(gameinfo)
            if gameinfo == nil then
                --the lobby record is gone entirely; just clear the slot.
                if lobby.ClearEotwGame ~= nil then
                    lobby:ClearEotwGame(prevGameid)
                end
                return
            end
            if opts.abandon then
                AbandonGame(prevGameid, gameinfo)
                return
            end
            if gameinfo.DeleteAndReleaseStorage ~= nil then
                gameinfo:DeleteAndReleaseStorage{
                    complete = function(success, err)
                        if not success then
                            printf("EotW: could not release old game %s storage: %s", prevGameid, tostring(err))
                        end
                    end,
                }
            else
                --engine build without the destroy API: mark it deleted /
                --walk away so it at least stops being offered.
                if gameinfo:IsOwner(nil) then
                    gameinfo:Delete()
                else
                    gameinfo:Leave()
                end
            end
        end)
    end

    --Engine-side join that records the game in the EotW account slot when
    --the engine supports it (falling back to the campaigns list otherwise).
    local EngineJoinEotw = function(gameid)
        if lobby.JoinGameEotw ~= nil then
            lobby:JoinGameEotw(gameid)
        else
            lobby:JoinGame(gameid)
        end
    end

    --Join a listed game: the lobby grants membership first (public + open
    --arbitrated server-side), then the engine-side join adds us to the
    --game's real player list, and we land in the game's lobby view to
    --pick heroes. Joining a game other than our current EotW game destroys
    --the previous one (one EotW game per account). inviteCode (from a Steam
    --invite) is what admits us to a private game.
    ---@param gameid string
    ---@param inviteCode? string
    local JoinGame = function(gameid, inviteCode)
        if m_conn == nil then
            return
        end
        m_conn:Request{
            action = "join-game",
            args = { gameid = gameid, invite = inviteCode },
            success = function()
                local joined = GetGameRecord(gameid)
                EotwAnalytics.Track("eotw_party_join", {
                    runid = gameid,
                    encounter = joined ~= nil and joined.encounter or nil,
                    board = joined ~= nil and type(joined.encounter) == "string" and EncounterOfTheWeek.AnalyticsBoard(joined.encounter) or nil,
                })
                local prev = EotwSlotGameid()
                EngineJoinEotw(gameid)
                MarkSlotGame(gameid, false)
                if prev ~= nil and prev ~= gameid then
                    DestroyPreviousGame(prev, { abandon = true })
                end
                ClaimActiveHeroes(gameid, prev)
                if OpenGameView ~= nil then
                    OpenGameView(gameid)
                end
            end,
            error = ShowGamesError,
        }
    end

    --Invite codes of parties we belong to, by gameid (see the Steam invites
    --note above CreateScreen). A code never changes, so one ask per party.
    ---@type table<string, string>
    local m_inviteCodes = {}
    ---@type table<string, boolean>
    local m_inviteCodeAsked = {}

    --Calls fn(code) with the party's invite code, asking the city for it the
    --first time. onError gets the city's message if it refuses.
    ---@param gameid string
    ---@param fn fun(code: string)
    ---@param onError? fun(message: string)
    local WithInviteCode = function(gameid, fn, onError)
        if m_inviteCodes[gameid] ~= nil then
            fn(m_inviteCodes[gameid])
            return
        end
        if m_conn == nil then
            return
        end
        m_inviteCodeAsked[gameid] = true
        m_conn:Request{
            action = "invite-code",
            args = { gameid = gameid },
            success = function(result)
                if type(result) == "table" and type(result.code) == "string" then
                    m_inviteCodes[gameid] = result.code
                    fn(result.code)
                end
            end,
            error = function(message)
                --a later push may try again (the party may have reopened).
                m_inviteCodeAsked[gameid] = nil
                if onError ~= nil then
                    onError(message)
                end
            end,
        }
    end

    --Inviting friends to one of our parties, by platform. One table rather
    --than a local per platform: this function is at Lua's 200-local limit.
    local InviteFriends = {}

    --Discord friends: the friends panel in invite mode (DiscordFriends.lua),
    --inviting with the party's invite code so it works whatever our presence
    --says, and is kept for friends who are offline until the party sets out.
    InviteFriends.discord = function(gameid)
        local friends = rawget(_G, "DiscordFriends")
        if friends == nil or resultPanel == nil or not resultPanel.valid then
            return
        end
        WithInviteCode(gameid, function(code)
            if not resultPanel.valid then
                return
            end
            friends.OpenInvite(resultPanel, {
                connect = "dshub2:" .. STEAM_INVITE_KIND .. ":" .. gameid .. ":" .. code,
                title = "an Encounter of the Week party",
            }, {x = -24, y = 80})
            EotwAnalytics.Track("eotw_party_invite", { runid = gameid, via = "discord" })
        end, ShowGamesError)
    end

    --Steam friends: the Steam overlay's invite dialog.
    InviteFriends.steam = function(gameid)
        WithInviteCode(gameid, function(code)
            if not dmhub.InviteViaSteam(STEAM_INVITE_KIND, gameid .. ":" .. code) then
                ShowGamesError(T("eotw.invite.no_overlay"))
                return
            end
            EotwAnalytics.Track("eotw_party_invite", { runid = gameid })
        end, ShowGamesError)
    end

    --" -- Encounter: <title>" for a roster record whose host chose an
    --encounter; "" when the record has no choice (the module's default map).
    local EncounterSuffix = function(record)
        if record ~= nil and type(record.encounter) == "string" and record.encounter ~= "" then
            local name = EncounterOfTheWeek.WithModeSuffix(record, EncounterOfTheWeek.EncounterDisplayName(record.encounter))
            return " -- " .. name
        end
        return ""
    end

    --Which board lists a party: the Great Forge's for its siege fight, the
    --Proving Pits' for a Proving Pits encounter, the Gate's for everything
    --else.
    local PartyMode = function(record)
        if record ~= nil and EncounterOfTheWeek.IsSiegeEncounter(record.encounter) then
            return "forge"
        end
        if record ~= nil and EncounterOfTheWeek.IsDangerRoomEncounter(record.encounter) then
            return "danger"
        end
        return "gate"
    end

    --What the Proving Pits mean for the heroes, wherever a party forms there,
    --ending with a <link=url> to the video on making your own encounter.
    local PRACTICE_TEXT = string.format("%s <color=#8fc7ff><u><link=%s>%s</link></u></color>",
        T("eotw.pits.practice_note"), "https://youtu.be/Cv5t3-gNMXc", T("eotw.pits.practice_note_link"))

    local PracticeNote = function(width)
        return gui.Label{
            text = PRACTICE_TEXT,
            fontSize = 17,
            color = "#ffcf8a",
            width = width,
            height = "auto",
            halign = "center",
            textAlignment = "center",
            textWrap = true,
            vmargin = 8,
            links = true,
            press = function(element)
                if element.linkHovered ~= nil then
                    dmhub.OpenURL(element.linkHovered)
                end
            end,
        }
    end

    --Enter the actual game world. Lobby heroes exist only in the local lobby
    --game, so they are copied to the token clipboard BEFORE entering (the
    --clipboard is engine state that survives the game switch); on arrival the
    --game-side EotW codemod pastes them into the Start zone, and on the host
    --it also spawns the weekly encounter scaled to the filled slots. The
    --arrival callback outlives this codemod's unload during the game switch,
    --so it captures only plain data and resolves the game-side global late.
    local EnterWorld = function(gameid)
        local record = GetGameRecord(gameid)
        local myHeroes = {}
        --nil when there is no lobby record (resuming an in-progress game):
        --SetupOnArrival then keeps the game's existing Number of Heroes
        --setting instead of clobbering it with a fresh clamp.
        local slotsFilled = nil
        --userids of every player with claimed heroes: the game-side host
        --setup records these as the players the encounter waits for before
        --entering combat. nil on a resume (no record) so the game keeps its
        --previously recorded roster.
        local members = nil
        --the encounter the host chose at create time: an encounter KEY (see
        --EncounterOfTheWeek.EncounterKey; "" or nil = the default map). nil on
        --a resume: the game-side setup then uses what the host stamped into
        --the game.
        local encounterMap = nil
        if record ~= nil then
            --entering from a launched party: from now on the slot game is
            --one Resume can set up again.
            if record.status ~= "open" then
                MarkSlotGame(gameid, true)
            end
            myHeroes = MyHeroesCopy(record)
            slotsFilled = record.slotsFilled or 0
            if type(record.encounter) == "string" and record.encounter ~= "" then
                encounterMap = record.encounter
            end
            members = {}
            for userid,player in pairs(record.players or {}) do
                local heroCount = 0
                if player.heroes ~= nil then
                    for _,_h in ipairs(player.heroes) do
                        heroCount = heroCount + 1
                    end
                end
                if heroCount > 0 then
                    members[#members+1] = userid
                end
            end
        end

        local clipboardIds = {}
        local lobbyTokens = {}
        for _,h in ipairs(myHeroes) do
            --town roster heroes travel exactly like lobby heroes: the id is
            --the lobby working copy's charid (see EotwRoster.lua).
            if h.kind == "lobby" or h.kind == "roster" then
                local tok = dmhub.GetCharacterById(h.id)
                if tok ~= nil then
                    lobbyTokens[#lobbyTokens+1] = tok
                    clipboardIds[#clipboardIds+1] = h.id
                else
                    printf("EotW: claimed hero %s is not in the local lobby; it will not be placed", tostring(h.id))
                end
            end
        end

        if #lobbyTokens > 0 then
            local multiCopy = nil
            pcall(function() multiCopy = dmhub.CopyTokensToClipboard end)
            if multiCopy ~= nil then
                dmhub.CopyTokensToClipboard(lobbyTokens)
            else
                --engine build without the batch clipboard API: carry the
                --first hero only rather than none.
                dmhub.CopyTokenToClipboard(lobbyTokens[1])
                clipboardIds = { clipboardIds[1] }
            end
        end

        --Arm the titlescreen's standard loading screen (art + quote + progress
        --dice, with the usual fade-in/out transition). The engine fires
        --beginLoading/endLoading around the game switch, and the titlescreen
        --only builds the screen when art was supplied -- without this, EotW
        --entry cut straight to the map. Every entry path (host on Begin,
        --members on ready, resume) funnels through EnterWorld, so all players
        --get the same loading screen, cleared when their client fully loads.
        local titlescreenRoot = rawget(_G, "CodexTitlescreenRoot")
        if titlescreenRoot ~= nil and titlescreenRoot.valid then
            titlescreenRoot:FireEventTree("overrideLoadingScreenArt", LOADING_SCREEN_ART, gameid)
        end

        --The arrival args are ALSO parked in a plain global, not just
        --captured by the callback below. The engine fires that callback the
        --instant the loading screen clears, which can be before the game's
        --own codemods have loaded: the game-side EotW codemod's id rides in
        --on the /games record, and a member whose record update lands a beat
        --late found EncounterOfTheWeekGame still nil and silently skipped
        --setup -- leaving them on the engine's default map choice with no
        --heroes placed, and so with no vision at all: a black screen showing
        --nothing but the Start zone outline (bug 32UW4UQB). A global outlives
        --every codemod load/unload, so the game side can pick the handoff up
        --itself whenever it does load. Keyed by gameid, so a leftover entry
        --can never fire in some other game.
        local arrival = {
            gameid = gameid,
            heroes = myHeroes,
            clipboardIds = clipboardIds,
            numHeroes = slotsFilled,
            members = members,
            encounterMap = encounterMap,
            --a Proving Pits party: the host stamps the game as practice, so
            --no Victory or treasure is awarded and players debrief it in town.
            practice = encounterMap ~= nil and EncounterOfTheWeek.IsDangerRoomEncounter(encounterMap),
            --Challenge Mode: the host stamps it into the game, which plays the
            --encounter's lethal version and awards the challenge's Victories.
            challenge = encounterMap ~= nil and record ~= nil and record.challenge == true,
            --Deadly Mode: Challenge Mode, every monster a Level higher.
            deadly = encounterMap ~= nil and record ~= nil and record.challenge == true and record.deadly == true,
            --Casual Mode: the host stamps it into the game, which plays the
            --encounter easier; its win is an ordinary win.
            casual = encounterMap ~= nil and record ~= nil and record.casual == true and record.challenge ~= true,
            --the Forge's siege is its fight alone: the game starts at the
            --encounter's combat, with none of its story.
            combatOnly = encounterMap ~= nil and EncounterOfTheWeek.IsSiegeEncounter(encounterMap),
            --an admin's difficulty notches for the encounter: the host stamps
            --them into the game on its first arrival.
            notch = encounterMap ~= nil and (EncounterOfTheWeek.GetEncounter(encounterMap) or {}).notch or 0,
            --members entered alongside the host (see fastLaunchSetting): the
            --game side waits for the host's setup stamp before placing heroes.
            fastLaunch = EncounterOfTheWeek.FastLaunch(),
            --for the game's analytics, which cannot read the schedule.
            week = (EncounterOfTheWeek.GetWeek() or {}).week,
            --the host chose voice chat: the host switches on the game's
            --Discord Voice setting, and the party's call carries on in it.
            voice = PartyChoice.Voice(record),
        }
        _G.EotwPendingArrival = arrival
        --a Proving Pits game changes nothing at home: the heroes keep the
        --consumables they took in (David 2026-12-01).
        if #clipboardIds > 0 and not arrival.practice then
            EotwRoster.NoteTrip(gameid, clipboardIds)
        end

        --analytics: the hand-off from town to game. resume = this player
        --already has a run open in it (going back into a game under way).
        local memberCount = 0
        for _,_ in pairs(members or {}) do
            memberCount = memberCount + 1
        end
        EotwAnalytics.Track("eotw_enter_game", {
            runid = gameid,
            encounter = encounterMap,
            board = encounterMap ~= nil and cond(arrival.practice, "pits", "gate") or nil,
            resume = EotwAnalytics.HasOpenRun(gameid),
            members = memberCount,
            slotsFilled = slotsFilled,
            myHeroes = #myHeroes,
            host = record ~= nil and record.hostUserid == dmhub.loginUserid or nil,
            fastLaunch = arrival.fastLaunch,
        })

        --start directly on the encounter map rather than on the module's
        --first map and travelling. Only for the official module's maps: a
        --Proving Pits module is installed by the host's setup, after load.
        --A game already set up ("ready": joining it under way, or going back
        --in) has its module installed whatever it is, and its story may be
        --on screen already: a client arriving on another map would build
        --the stage from that map's script.
        local enterOptions = nil
        local setUp = record ~= nil and record.status == "ready"
        if (arrival.fastLaunch or setUp) and encounterMap ~= nil then
            local moduleid, mapName = EncounterOfTheWeek.ParseEncounterKey(encounterMap)
            if moduleid == STARTING_MODULE or setUp then
                --a series part on its own map starts there.
                local part = EncounterOfTheWeek.GetPart(encounterMap)
                if part ~= nil and part.mapName ~= nil then
                    mapName = part.mapName
                end
                enterOptions = { startMap = mapName }
            end
        end

        --Hold the loading screen through arrival setup: the engine then runs
        --the callback below BEHIND the loading screen and keeps it up until
        --the game side releases it -- once the opening montage stage is on
        --screen, or right after hero placement when the week has no
        --montage -- so nobody watches the map travel and the tokens pop in.
        --A 20s engine timeout backstops a game side that never releases.
        --Older engines lack the call and simply show the map as before.
        pcall(function() dmhub.HoldLoadingScreen() end)

        EotwProf("lobby:EnterGame called game=%s", gameid)
        local onArrive
        onArrive = function()
            --the engine fires this only once the game has finished loading,
            --so the stamp doubles as the game side's guarantee that running
            --setup -- travelling maps, pasting tokens -- is safe now.
            EotwProf("arrival callback (engine load finished) game=%s", gameid)
            arrival.ready = true

            local eotwGame = rawget(_G, "EncounterOfTheWeekGame")
            if eotwGame == nil then
                --not loaded yet; it consumes the parked args on load.
                return
            end

            if eotwGame.ConsumePendingArrival ~= nil then
                eotwGame.ConsumePendingArrival()
            elseif eotwGame.SetupOnArrival ~= nil then
                --a published module older than this handoff.
                _G.EotwPendingArrival = nil
                eotwGame.SetupOnArrival(arrival)
            end
        end
        lobby:EnterGame(gameid, onArrive, enterOptions)
    end

    --The host's Begin marks the roster record "launched" server-side. The
    --HOST alone reacts by entering the world; in-game setup (starting-module
    --install, hero placement, encounter spawn) runs there, and the game-side
    --codemod then sends "ready-game", flipping the record to "ready". Other
    --members enter only when they see "ready", so nobody ever loads a
    --half-initialized game (or races the host's module install). Also pulls
    --in a member who reopens this screen while their game is already
    --launched/ready (possible within the record's 5-minute TTL). Checked
    --from RefreshGames, which runs on every roster change and reconnect.
    local m_enteringWorld = false
    --Record statuses as of the first roster snapshot this screen saw.
    --Auto-entry only fires on a status TRANSITION observed by this screen:
    --a record already launched/ready when the screen opened is a game the
    --player deliberately stepped out of (or is choosing whether to rejoin),
    --so pulling them straight back in would make leaving impossible.
    --Re-entering those goes through the explicit Re-join/Resume buttons.
    local m_initialGameStatus = nil
    local CheckLaunchedGames = function()
        if m_enteringWorld or m_conn == nil then
            return
        end
        local games = m_conn:GetPath("/state/games")
        if games == nil then
            return
        end
        if m_initialGameStatus == nil then
            m_initialGameStatus = {}
            for gameid,record in pairs(games) do
                m_initialGameStatus[gameid] = record.status
            end
        end
        local myUserid = dmhub.loginUserid
        for gameid,record in pairs(games) do
            local isHost = record.hostUserid == myUserid
            local isMember = isHost or (record.players ~= nil and record.players[myUserid] ~= nil)
            local fast = EncounterOfTheWeek.FastLaunch()
            if isMember and (record.status == "ready" or (record.status == "launched" and (isHost or fast)))
                    and m_initialGameStatus[gameid] ~= record.status then
                EotwProf("saw status=%s (%s); entering game=%s", tostring(record.status), isHost and "host" or "member", gameid)
                m_enteringWorld = true
                EnterWorld(gameid)
                return
            end
        end
    end

    ---- joining a party already under way (late join) ---------------------
    --A public party that has set out stays listed while its host plays (the
    --game heartbeats it) and says what newcomers may do: record.lateJoin
    --"join" (bring heroes: before combat, or in combat round 1) or "observe"
    --(watch only). A newcomer asks; the host accepts or declines from inside
    --the game (the city admits a watcher of a public party at once); once
    --accepted we are a member, join the engine game and enter.
    --Design: EncounterOfTheWeek.md, "Joining a game under way".

    --(Late is declared above CreateScreen: this function is at Lua's
    --200-local limit. Its state is reset for each screen built.)
    --Our request waiting for the host: { gameid, mode, acked, sentAt }.
    Late.req = nil
    --The heroes we would bring to a party under way, by gameid (set-heroes specs).
    Late.pick = {}
    --We give up waiting after this long (the city lapses a request after 75s).
    Late.WAIT_SECONDS = 90

    --What a newcomer may do in this party now: "join", "observe" or nil.
    Late.Of = function(record)
        if record == nil or record.status == "open" then
            return nil
        end
        if record.lateJoin == "join" or record.lateJoin == "observe" then
            return record.lateJoin
        end
        return nil
    end

    --How many heroes we could bring: the free slots, at most 4.
    Late.FreeSlots = function(record)
        local total = math.min(record.slotsTotal or MAX_HEROES, MAX_HEROES)
        return math.max(0, math.min(4, total - (record.slotsFilled or 0)))
    end

    --The heroes we would bring: our pick, first filled with our active
    --heroes that are free and fit (as forming a party does).
    Late.Pick = function(gameid, record)
        local pick = Late.pick[gameid]
        if pick == nil then
            pick = {}
            local away = EotwRoster.AwayHeroes()
            local space = Late.FreeSlots(record)
            for _,hero in ipairs(EotwRoster.ActiveHeroes()) do
                if #pick >= space then
                    break
                end
                if hero.status ~= "fallen" and away[hero.heroid] == nil and not EotwRoster.IsDying(hero.heroid) then
                    pick[#pick+1] = (RosterHeroSpec(hero))
                end
            end
            Late.pick[gameid] = pick
        end
        return pick
    end

    Late.SendCancel = function(gameid)
        if m_conn ~= nil then
            m_conn:Request{
                action = "cancel-late-join",
                args = { gameid = gameid },
                error = function() end,
            }
        end
    end

    --Ask the host of a party under way to let us in: mode "join" brings our
    --picked heroes, "observe" brings none.
    Late.Send = function(gameid, mode)
        if m_conn == nil or Late.req ~= nil then
            return
        end
        local record = GetGameRecord(gameid)
        local allowed = Late.Of(record)
        if allowed == nil or (mode == "join" and allowed ~= "join") then
            ShowGamesError(T("eotw.late.closed"))
            return
        end
        ---@cast record -nil
        local heroes = nil
        if mode == "join" then
            heroes = Late.Pick(gameid, record)
            if #heroes == 0 then
                ShowGamesError(T("eotw.late.pick_heroes"))
                return
            end
        end
        local req = { gameid = gameid, mode = mode, acked = false, sentAt = dmhub.Time() }
        Late.req = req
        m_conn:Request{
            action = "request-late-join",
            args = { gameid = gameid, mode = mode, heroes = heroes },
            success = function()
                --the request's broadcast lands before its ack, so from now
                --on its absence from the record means it was answered.
                req.acked = true
                if RefreshGames ~= nil then
                    RefreshGames()
                end
            end,
            error = function(message)
                if Late.req == req then
                    Late.req = nil
                end
                ShowGamesError(message)
                if RefreshGames ~= nil then
                    RefreshGames()
                end
            end,
        }
        EotwAnalytics.Track("eotw_party_late_request", { runid = gameid, encounter = record.encounter, mode = mode })
    end

    Late.Cancel = function()
        local req = Late.req
        Late.req = nil
        if req ~= nil then
            Late.SendCancel(req.gameid)
        end
        if RefreshGames ~= nil then
            RefreshGames()
        end
    end

    --Accepted: join the engine game (one EotW game per account, so the
    --previous one goes, as joining any party does) and enter it.
    Late.Enter = function(gameid)
        if m_enteringWorld then
            return
        end
        m_enteringWorld = true
        local prev = EotwSlotGameid()
        EngineJoinEotw(gameid)
        MarkSlotGame(gameid, false)
        if prev ~= nil and prev ~= gameid then
            DestroyPreviousGame(prev, { abandon = true })
        end
        --the engine join writes us into the game's player list and only then
        --records the account slot. The game server admits listed players
        --only, so enter once the slot shows the join landed (10s at most).
        dmhub.Coroutine(function()
            local waited = 0
            while waited < 10 and EotwSlotGameid() ~= gameid do
                coroutine.yield(0.25)
                waited = waited + 0.25
                if mod.unloaded then
                    return
                end
            end
            --...and the slot change makes the engine fetch the game's record
            --(GamesMonitor) only then. Entering before it lands leaves the
            --engine without the game's details: every isDM read throws while
            --the loading screen is built. The games revision moves when it
            --lands.
            local revision = lobby.gamesRevision
            local revWaited = 0
            while revWaited < 5 and lobby.gamesRevision == revision do
                coroutine.yield(0.25)
                revWaited = revWaited + 0.25
                if mod.unloaded then
                    return
                end
            end
            waited = waited + revWaited
            EotwProf("late join accepted; entering game=%s (slot wait %.1fs)", gameid, waited)
            EnterWorld(gameid)
        end)
    end

    --Follow our waiting request (from RefreshGames, and every second while
    --the waiting note shows): accepted, refused, lapsed, or the party gone.
    Late.Check = function()
        local req = Late.req
        if req == nil or m_conn == nil then
            return
        end
        local record = GetGameRecord(req.gameid)
        if record == nil then
            Late.req = nil
            ShowGamesError(T("eotw.late.gone"))
            return
        end
        local me = dmhub.loginUserid
        if record.players ~= nil and record.players[me] ~= nil then
            Late.req = nil
            Late.pick[req.gameid] = nil
            EotwAnalytics.Track("eotw_party_late_accepted", { runid = req.gameid, encounter = record.encounter, mode = req.mode })
            Late.Enter(req.gameid)
            return
        end
        if not req.acked then
            return
        end
        if (record.requests or {})[me] ~= nil then
            if dmhub.Time() - req.sentAt > Late.WAIT_SECONDS then
                Late.req = nil
                Late.SendCancel(req.gameid)
                ShowGamesError(T("eotw.late.timeout", { host = record.hostName or "?" }))
            end
            return
        end
        Late.req = nil
        local declined = (record.declined or {})[me]
        local reason = type(declined) == "table" and declined.reason or nil
        if reason == "declined" then
            ShowGamesError(T("eotw.late.declined", { host = record.hostName or "?" }))
        elseif reason == "timeout" then
            ShowGamesError(T("eotw.late.timeout", { host = record.hostName or "?" }))
        else
            ShowGamesError(T("eotw.late.closed"))
        end
    end

    --Back in town from a game we only watched: leaving it was leaving it
    --(EncounterPresence.ConfirmExit lets a watcher go unasked), so take us
    --off that party -- and out of our EotW slot -- and the board offers it
    --to us again, to watch or to join. Once per party per screen.
    Late.leftWatching = {}
    Late.LeaveWatched = function()
        if m_conn == nil or m_enteringWorld then
            return
        end
        local me = dmhub.loginUserid
        for gameid,record in pairs(m_conn:GetPath("/state/games") or {}) do
            local player = record.players ~= nil and record.players[me] or nil
            if player ~= nil and player.observer == true and record.status ~= "open"
                    and record.hostUserid ~= me and not Late.leftWatching[gameid] then
                Late.leftWatching[gameid] = true
                printf("EotW: stopped watching %s", gameid)
                DestroyPreviousGame(gameid, { abandon = true, how = "stopped-watching" })
            end
        end
    end

    local MakeGameRow = function(gameid, record)
        local myUserid = dmhub.loginUserid
        local isHost = record.hostUserid == myUserid
        local isMember = isHost or (record.players ~= nil and record.players[myUserid] ~= nil)
        local slotsFilled = record.slotsFilled or 0
        local slotsTotal = math.min(record.slotsTotal or MAX_HEROES, MAX_HEROES)
        local isOpen = record.status == "open"

        local buttons = {}
        if isMember then
            --into the game's lobby view: slots, heroes, private chat.
            buttons[#buttons+1] = RowButton(T("eotw.party.row_open_button"), function()
                if OpenGameView ~= nil then
                    OpenGameView(gameid)
                end
            end)
        elseif isOpen and record.public == true then
            buttons[#buttons+1] = RowButton(T("eotw.party.row_join_button"), function()
                JoinGame(gameid)
            end)
        elseif Late.Of(record) ~= nil then
            --a party under way: Join opens its view to pick the heroes to
            --bring; Watch asks the host straight away (or, for a public
            --party, lets us in).
            if Late.Of(record) == "join" then
                buttons[#buttons+1] = RowButton(T("eotw.party.row_join_button"), function()
                    if OpenGameView ~= nil then
                        OpenGameView(gameid)
                    end
                end)
            end
            --only when its host lets people watch.
            if PartyChoice.Watchable(record) then
                buttons[#buttons+1] = RowButton(T("eotw.late.row_watch_button"), function()
                    Late.Send(gameid, "observe")
                    if OpenGameView ~= nil then
                        OpenGameView(gameid)
                    end
                end)
            end
        end

        local tagText = PartyChoice.NameSuffix(record, "eotw.party.row_tag_private")
        if not isOpen then
            local late = not isMember and Late.Of(record) or nil
            if late == "join" then
                tagText = tagText .. "  " .. T("eotw.late.row_tag_join")
            elseif late == "observe" then
                tagText = tagText .. "  " .. T("eotw.late.row_tag_watch")
            else
                tagText = tagText .. "  " .. T("eotw.party.row_tag_launched")
            end
        end

        return gui.Panel{
            width = "100%",
            height = "auto",
            halign = "center",
            flow = "horizontal",
            bgimage = "panels/square.png",
            bgcolor = "#ffffff0e",
            cornerRadius = 8,
            pad = 10,
            borderBox = true,
            vmargin = 4,

            gui.Panel{
                width = "100%-300",
                height = "auto",
                halign = "left",
                valign = "center",
                flow = "vertical",

                gui.Label{
                    text = string.format("%s%s", record.name or gameid, tagText),
                    fontSize = 24,
                    bold = true,
                    color = Styles.textColor,
                    width = "100%",
                    height = "auto",
                },
                gui.Label{
                    text = T("eotw.party.row_byline", { host = (record.hostName or "?") .. EotwPlayerTags.Inline(record.hostTag), filled = slotsFilled, total = slotsTotal, encounter = EncounterSuffix(record) }),
                    fontSize = 18,
                    color = Styles.textColor,
                    opacity = 0.8,
                    width = "100%",
                    height = "auto",
                },
            },

            gui.Panel{
                width = 290,
                height = "auto",
                halign = "right",
                valign = "center",
                flow = "horizontal",
                children = buttons,
            },
        }
    end

    -- the game lobby view: slots, heroes, membership controls ---------

    --One filled slot row. myIndex is this hero's position in OUR claim
    --list (nil for other players' heroes); it drives the Remove button.
    --kickUserid is set (to the hero owner's userid) only when the viewer
    --is the host looking at another player's hero; it drives Kick, which
    --removes that whole player (and all their heroes) from the roster.
    --The token behind a hero record, when this machine can resolve one:
    --pregens come from the module snapshot cache, and MY roster heroes live
    --in the local lobby game. Another player's roster hero exists only on
    --their machine, so the first ask fetches it from the City (get-hero
    --carries its image records) as a detached token and rebuilds the view
    --when it lands; until then the card shows a silhouette.
    local ResolveHeroToken = function(heroEntry, mine, ownerUserid)
        if heroEntry.kind == "pregen" then
            return EncounterOfTheWeek.GetPregenToken(heroEntry.id)
        end
        --a roster hero's id IS its lobby working copy's charid (EotwRoster).
        if mine then
            return dmhub.GetCharacterById(heroEntry.id)
        end
        if heroEntry.kind ~= "roster" or ownerUserid == nil or heroEntry.id == nil then
            return nil
        end
        local key = string.format("%s|%s", ownerUserid, heroEntry.id)
        local cached = m_remoteHeroTokens[key]
        if cached ~= nil then
            return cached or nil
        end
        if m_conn == nil then
            return nil
        end
        m_remoteHeroTokens[key] = false
        m_conn:Request{
            action = "get-hero",
            args = { userid = ownerUserid, heroid = heroEntry.id, asJson = true },
            success = function(result)
                if mod.unloaded then
                    return
                end
                local tok = dmhub.CreateDetachedCharacter{
                    record = result.record,
                    assets = result.assets,
                }
                if tok == nil then
                    printf("EotW: could not read %s's hero %s from the city", ownerUserid, heroEntry.id)
                    return
                end
                m_remoteHeroTokens[key] = tok
                if m_viewGameid ~= nil then
                    RefreshGames()
                end
            end,
            error = function(message)
                printf("EotW: could not load %s's hero %s: %s", ownerUserid, heroEntry.id, tostring(message))
            end,
        }
        return nil
    end

    local heroCardStyles = {
        {
            selectors = { "heroCard" },
            borderWidth = 2,
            borderColor = "#88775faa",
            cornerRadius = 8,
            transitionTime = 0.15,
        },
        {
            selectors = { "heroCard", "hover" },
            borderColor = Styles.textColor,
            brightness = 1.08,
            transitionTime = 0.15,
        },
        --entrance: cards are created with "born", which is shed a beat
        --later; this rule then ramps out over its transitionTime, fading
        --and zooming the card in while the width tween opens its space.
        {
            selectors = { "heroCard", "born" },
            opacity = 0,
            scale = 0.85,
            transitionTime = 0.35,
        },
        --hover actions (trash/kick) only appear while the card is hovered.
        {
            selectors = { "heroCardAction" },
            opacity = 0,
        },
        {
            selectors = { "heroCardAction", "parent:hover" },
            opacity = 1,
            transitionTime = 0.15,
        },
        {
            selectors = { "heroCardAction", "hover" },
            brightness = 1.5,
            scale = 1.15,
            transitionTime = 0.1,
        },
    }

    --Shared card body: frame + portrait (or silhouette) + bottom identity
    --plate. params: tok (nil ok), name, details, ownerText, chipText, born,
    --click, and extras (floating overlay children like action buttons).
    local MakeCardPanel = function(params)
        local tok = params.tok

        --portrait art + the character's chosen frame background, when a
        --token is resolvable. All reads pcall'd: detached snapshot tokens
        --and lobby tokens vary in shape.
        local portrait = nil
        local portraitRect = nil
        local frameBg = nil
        if tok ~= nil then
            pcall(function()
                local p = tok.offTokenPortrait
                if p ~= nil then
                    portrait = p
                    if not p.hasSpineAnimation then
                        portraitRect = CardPortraitRect(tok, HERO_CARD_ASPECT, p)
                    end
                end
            end)
            pcall(function()
                local bg = tok.portraitBackground
                if bg ~= nil and bg ~= "" then
                    frameBg = bg
                end
            end)
            --a cloud-asset GUID whose record is not loaded cannot render
            --(e.g. pregen art on an engine build that does not register the
            --module's streamed images); drop it so the silhouette shows
            --instead of an empty frame. A remote hero's art is registered
            --as session extras, which assets.allAssets does not list, so
            --artRegistered skips the check.
            if not params.artRegistered then
                if IsUnresolvableAssetId(portrait) then
                    portrait = nil
                    portraitRect = nil
                end
                if IsUnresolvableAssetId(frameBg) then
                    frameBg = nil
                end
            end
        end

        local children = {}

        --the portrait itself, inset so the frame border + corners read.
        if portrait ~= nil then
            children[#children+1] = gui.Panel{
                interactable = false,
                width = "100%-4",
                height = "100%-4",
                halign = "center",
                valign = "center",
                bgimage = portrait,
                bgcolor = "white",
                cornerRadius = 7,
                create = function(element)
                    element.selfStyle.imageRect = portraitRect
                end,
            }
        else
            --silhouette placeholder (a hero another player controls, or a
            --portrait that has not loaded).
            children[#children+1] = gui.Panel{
                interactable = false,
                width = "50%",
                height = "100% width",
                halign = "center",
                valign = "center",
                bgimage = "phosphor/user-fill.png",
                bgcolor = "#ffffff2a",
            }
        end

        if params.chipText ~= nil then
            children[#children+1] = gui.Label{
                interactable = false,
                floating = true,
                halign = "left",
                valign = "top",
                hmargin = 6,
                vmargin = 6,
                width = "auto",
                height = "auto",
                pad = 3,
                bgimage = "panels/square.png",
                bgcolor = "#000000b0",
                cornerRadius = 4,
                text = params.chipText,
                fontSize = 10,
                uppercase = true,
                color = Styles.textColor,
                opacity = 0.9,
            }
        end

        --the identity plate: name / level+ancestry+class / controlled-by,
        --over a translucent backing so the art stays visible behind it.
        local plateLines = {
            gui.Label{
                interactable = false,
                text = params.name or T("eotw.hero.fallback_name"),
                fontSize = 15,
                bold = true,
                color = Styles.textColor,
                width = "100%",
                height = "auto",
                minFontSize = 9,
                textWrap = false,
                textAlignment = "center",
            },
        }
        if params.details ~= nil and params.details ~= "" then
            plateLines[#plateLines+1] = gui.Label{
                interactable = false,
                text = params.details,
                fontSize = 12,
                color = Styles.textColor,
                opacity = 0.9,
                width = "100%",
                height = "auto",
                minFontSize = 8,
                textWrap = false,
                textAlignment = "center",
                vmargin = 1,
            }
        end
        if params.noteText ~= nil then
            --e.g. "Already Completed": this hero won the encounter before,
            --so it earns no Victory this time.
            plateLines[#plateLines+1] = gui.Label{
                interactable = false,
                text = params.noteText,
                fontSize = 12,
                italics = true,
                color = "#9a9a9a",
                width = "100%",
                height = "auto",
                minFontSize = 8,
                textWrap = false,
                textAlignment = "center",
                vmargin = 1,
            }
        end
        if params.ownerText ~= nil then
            plateLines[#plateLines+1] = gui.Label{
                interactable = false,
                text = params.ownerText,
                fontSize = 11,
                color = Styles.textColor,
                opacity = 0.65,
                width = "100%",
                height = "auto",
                minFontSize = 8,
                textWrap = false,
                textAlignment = "center",
                vmargin = 1,
            }
        end
        children[#children+1] = gui.Panel{
            interactable = false,
            width = "100%-4",
            height = "auto",
            halign = "center",
            valign = "bottom",
            bmargin = 2,
            flow = "vertical",
            bgimage = "panels/square.png",
            bgcolor = "#000000c0",
            cornerRadius = 6,
            pad = 5,
            borderBox = true,
            children = plateLines,
        }

        for _,extra in ipairs(params.extras or {}) do
            children[#children+1] = extra
        end

        local frameImage = "panels/square.png"
        local frameColor = "#191921f0"
        if frameBg ~= nil then
            frameImage = frameBg
            frameColor = "white"
        end

        return gui.Panel{
            classes = { "heroCard", cond(params.born, "born", nil) },
            width = HERO_CARD_WIDTH,
            height = HERO_CARD_HEIGHT,
            hmargin = 5,
            vmargin = 5,
            flow = "none",
            bgimage = frameImage,
            bgcolor = frameColor,
            styles = heroCardStyles,
            data = { bornTime = 0 },

            hover = function(element)
                audio.FireSoundEvent("Mouse.Hover")
            end,
            click = params.click,

            --entrance: fade/zoom via the "born" style rule, while a width
            --tween grows the card's footprint so neighbors slide apart to
            --make room (width is not style-animatable, so it is scripted).
            create = function(element)
                if not element:HasClass("born") then
                    return
                end
                element.data.bornTime = dmhub.Time()
                element.selfStyle.width = 16
                element:ScheduleEvent("growCard", 0.01)
                element:ScheduleEvent("shedBorn", 0.05)
            end,
            growCard = function(element)
                local t = (dmhub.Time() - element.data.bornTime) / HERO_CARD_GROW_TIME
                if t >= 1 then
                    element.selfStyle.width = HERO_CARD_WIDTH
                    return
                end
                local ease = 1 - (1 - t) * (1 - t)
                element.selfStyle.width = math.max(16, math.floor(HERO_CARD_WIDTH * ease))
                element:ScheduleEvent("growCard", 0.016)
            end,
            shedBorn = function(element)
                element:SetClass("born", false)
            end,

            children = children,
        }
    end

    --An encounter's backstory: the read-aloud paragraph from its script's
    --"# Town Gate" section, shown wherever a party is formed.
    local BackstoryLabel = function(text, width)
        return gui.Label{
            text = text,
            fontSize = 18,
            italics = true,
            color = "#efe4cc",
            width = width,
            height = "auto",
            halign = "center",
            textAlignment = "center",
            textWrap = true,
            vmargin = 8,
        }
    end

    --A claimed hero's card in the game lobby view. myIndex is this hero's
    --position in OUR claim list (nil for other players' heroes); it drives
    --the trash action. kickUserid is set only when the viewer is the host
    --looking at another player's hero; its action kicks that whole player
    --(and all their heroes) from the roster.
    local MakeHeroCard = function(params)
        local heroEntry = params.heroEntry
        local gameid = params.gameid
        local myIndex = params.myIndex
        local kickUserid = params.kickUserid
        local mine = myIndex ~= nil

        local tok = ResolveHeroToken(heroEntry, mine, params.ownerUserid)

        --prefer live token data; the roster record's display copies are the
        --fallback (all another player's lobby hero can offer).
        local className = heroEntry.className
        local ancestry = heroEntry.ancestry
        local level = heroEntry.level
        if tok ~= nil then
            local s = GetHeroClassName(tok)
            if s ~= "" then
                className = s
            end
            s = GetHeroAncestry(tok)
            if s ~= "" then
                ancestry = s
            end
            level = GetHeroLevel(tok) or level
        end

        local ownerText = nil
        if params.ownerName ~= nil then
            ownerText = T("eotw.party.card_controlled_by", { player = params.ownerName .. EotwPlayerTags.Inline(params.ownerTag) })
        end

        local chipText = nil
        if heroEntry.kind == "pregen" then
            chipText = T("eotw.party.card_pregen_chip")
        end

        local extras = {}
        if mine then
            extras[#extras+1] = gui.Panel{
                classes = { "heroCardAction" },
                floating = true,
                halign = "right",
                valign = "top",
                hmargin = 6,
                vmargin = 6,
                width = 26,
                height = 26,
                bgimage = "phosphor/trash-fill.png",
                bgcolor = "#ff9999",
                linger = function(element)
                    gui.Tooltip(T("eotw.party.card_remove_tooltip"))(element)
                end,
                click = function(element)
                    audio.FireSoundEvent("Mouse.Click")
                    local record = GetGameRecord(gameid)
                    if record == nil then
                        return
                    end
                    local heroes = MyHeroesCopy(record)
                    table.remove(heroes, myIndex)
                    SetHeroes(gameid, heroes)
                end,
            }
        elseif kickUserid ~= nil then
            extras[#extras+1] = gui.Panel{
                classes = { "heroCardAction" },
                floating = true,
                halign = "right",
                valign = "top",
                hmargin = 6,
                vmargin = 6,
                width = 26,
                height = 26,
                bgimage = "phosphor/user-minus-fill.png",
                bgcolor = "#ff9999",
                linger = function(element)
                    gui.Tooltip(params.ownerName ~= nil and T("eotw.party.card_kick_tooltip", { player = params.ownerName }) or T("eotw.party.card_kick_tooltip_unnamed"))(element)
                end,
                click = function(element)
                    audio.FireSoundEvent("Mouse.Click")
                    if m_conn == nil then
                        return
                    end
                    m_conn:Request{
                        action = "kick-player",
                        args = { gameid = gameid, userid = kickUserid },
                        error = ShowGamesError,
                    }
                end,
            }
        end

        return MakeCardPanel{
            tok = tok,
            name = heroEntry.name,
            details = FormatHeroDetails(level, ancestry, className),
            noteText = cond(heroEntry.completed == true, T("eotw.party.card_already_completed"), nil),
            ownerText = ownerText,
            chipText = chipText,
            born = params.born,
            extras = extras,
            --another player's roster hero: CreateDetachedCharacter registered its art.
            artRegistered = not mine and heroEntry.kind == "roster",
            --a lineup card opens its Hero in the EotW hero sheet (a teammate's
            --read-only); nothing while a teammate's Hero is still on its way
            click = function()
                if tok == nil then
                    return
                end
                audio.FireSoundEvent("Mouse.Click")
                EotwHeroSheet.Show{ token = tok, charid = tok.charid, context = "town" }
            end,
        }
    end

    --The "+" card at the end of the lineup. Hidden entirely once the game
    --is full (MAX_HEROES); shown dimmed when only OUR per-player cap (4) is
    --the blocker, so the affordance stays discoverable.
    local MakeAddHeroCard = function(gameid, enabled)
        return gui.Panel{
            classes = { "heroCard" },
            width = HERO_CARD_WIDTH,
            height = HERO_CARD_HEIGHT,
            hmargin = 5,
            vmargin = 5,
            flow = "vertical",
            bgimage = "panels/square.png",
            bgcolor = "#ffffff08",
            styles = heroCardStyles,

            hover = function(element)
                audio.FireSoundEvent("Mouse.Hover")
            end,
            linger = function(element)
                if not enabled then
                    gui.Tooltip(T("eotw.party.add_card_tooltip"))(element)
                end
            end,
            click = function(element)
                audio.FireSoundEvent("Mouse.Click")
                if not enabled then
                    ShowGamesError(T("eotw.party.add_card_full"))
                    return
                end
                if ShowAddHeroDialog ~= nil then
                    ShowAddHeroDialog(gameid)
                end
            end,

            gui.Panel{
                interactable = false,
                bgimage = "ui-icons/Plus.png",
                bgcolor = "white",
                width = 72,
                height = 72,
                halign = "center",
                valign = "center",
                vmargin = 54,
                opacity = cond(enabled, 1, 0.4),
                styles = {
                    {
                        brightness = 0.8,
                    },
                    {
                        selectors = { "parent:hover" },
                        scale = 1.1,
                        brightness = 1,
                        transitionTime = 0.1,
                    },
                },
            },
            gui.Label{
                interactable = false,
                text = T("eotw.party.add_card_label"),
                fontSize = 17,
                color = Styles.textColor,
                opacity = cond(enabled, 0.8, 0.4),
                width = "100%",
                height = "auto",
                halign = "center",
                textAlignment = "center",
            },
        }
    end

    --The whole game lobby view, as a child list for a board's list panel.
    BuildGameView = function(gameid, record)
        local myUserid = dmhub.loginUserid
        local isHost = record.hostUserid == myUserid
        local isMember = isHost or (record.players ~= nil and record.players[myUserid] ~= nil)
        local isOpen = record.status == "open"
        local slotsTotal = math.min(record.slotsTotal or MAX_HEROES, MAX_HEROES)
        local slotsFilled = record.slotsFilled or 0
        local myHeroes = MyHeroesCopy(record)

        local children = {}

        --header: game name, host, privacy, membership summary.
        local tagText = PartyChoice.NameSuffix(record, "eotw.party.view_tag_private")
        if not isOpen then
            tagText = tagText .. "  " .. T("eotw.party.view_tag_launched")
        end
        children[#children+1] = gui.Label{
            text = string.format("%s%s", record.name or gameid, tagText),
            fontSize = 28,
            bold = true,
            color = Styles.textColor,
            width = "96%",
            height = "auto",
            halign = "center",
            vmargin = 4,
        }

        local memberNames = {}
        if record.players ~= nil then
            for _,player in pairs(record.players) do
                memberNames[#memberNames+1] = (player.name or "?") .. EotwPlayerTags.Inline(player.tag)
            end
        end
        table.sort(memberNames)
        children[#children+1] = gui.Label{
            text = #memberNames > 0 and T("eotw.party.view_byline", { host = (record.hostName or "?") .. EotwPlayerTags.Inline(record.hostTag), players = table.concat(memberNames, ", "), encounter = EncounterSuffix(record) })
                or T("eotw.party.view_byline_no_players", { host = (record.hostName or "?") .. EotwPlayerTags.Inline(record.hostTag), encounter = EncounterSuffix(record) }),
            fontSize = 18,
            color = Styles.textColor,
            opacity = 0.8,
            width = "96%",
            height = "auto",
            halign = "center",
        }

        --what the heroes are setting out to do (the script's "# Town Gate").
        local backstory = EncounterOfTheWeek.GetTownGateText(record.encounter)
        if backstory ~= nil and not EncounterOfTheWeek.IsSiegeEncounter(record.encounter) then
            children[#children+1] = BackstoryLabel(backstory, "86%")
        end
        if record.challenge == true then
            children[#children+1] = gui.Label{
                text = cond(record.deadly == true, cond(EncounterOfTheWeek.IsDangerRoomEncounter(record.encounter), T("eotw.party.deadly_note_practice"), T("eotw.party.deadly_note")), T("eotw.party.challenge_note")),
                fontSize = 17,
                color = "#ff9a7a",
                width = "86%",
                height = "auto",
                halign = "center",
                textAlignment = "center",
                textWrap = true,
                vmargin = 6,
            }
        elseif record.casual == true then
            children[#children+1] = gui.Label{
                text = T("eotw.party.casual_note"),
                fontSize = 17,
                color = EncounterOfTheWeek.CASUAL_TEXT_COLOR,
                width = "86%",
                height = "auto",
                halign = "center",
                textAlignment = "center",
                textWrap = true,
                vmargin = 6,
            }
        end
        if PartyMode(record) == "danger" then
            children[#children+1] = PracticeNote("86%")
        end

        --slot list: every claimed hero (host's first), then open slots.
        children[#children+1] = gui.Label{
            text = T("eotw.party.slots_heading", { filled = slotsFilled, total = slotsTotal, needed = MIN_HEROES }),
            fontSize = 22,
            bold = true,
            color = Styles.textColor,
            width = "96%",
            height = "auto",
            halign = "center",
            vmargin = 8,
        }

        local playerIds = {}
        if record.players ~= nil then
            for userid,_ in pairs(record.players) do
                if userid ~= record.hostUserid then
                    playerIds[#playerIds+1] = userid
                end
            end
            table.sort(playerIds)
            if record.players[record.hostUserid] ~= nil then
                table.insert(playerIds, 1, record.hostUserid)
            end
        end

        --the card lineup: every claimed hero (host's players first), then
        --the "+" card. Heroes not present in the previous build of this
        --view are NEW and play the entrance animation; the tracker is nil
        --right after the view opens so the initial roster renders quietly.
        local knownBefore = m_knownHeroCards
        local knownNow = {}
        local cards = {}
        local myIndexCounter = 0
        for _,userid in ipairs(playerIds) do
            local player = record.players[userid]
            local mine = userid == myUserid
            --the host may kick any OTHER player (removing all their heroes).
            local kickUserid = nil
            if isHost and not mine then
                kickUserid = userid
            end
            for _,heroEntry in ipairs(player.heroes or {}) do
                local myIndex = nil
                if mine then
                    myIndexCounter = myIndexCounter + 1
                    myIndex = myIndexCounter
                end
                local key = string.format("%s|%s|%s", userid, heroEntry.kind or "", heroEntry.id or "")
                knownNow[key] = true
                cards[#cards+1] = MakeHeroCard{
                    gameid = gameid,
                    heroEntry = heroEntry,
                    ownerName = player.name,
                    ownerTag = player.tag,
                    ownerUserid = userid,
                    myIndex = myIndex,
                    kickUserid = kickUserid,
                    born = knownBefore ~= nil and not knownBefore[key],
                }
            end
        end
        m_knownHeroCards = knownNow

        --the "+" card: only while more heroes can join the game at all (it
        --disappears at 7/7); dimmed when only our per-player cap blocks us.
        if isMember and isOpen and slotsFilled < slotsTotal then
            cards[#cards+1] = MakeAddHeroCard(gameid, #myHeroes < 4)
        end

        children[#children+1] = gui.Panel{
            width = "96%",
            height = "auto",
            halign = "center",
            flow = "horizontal",
            wrap = true,
            vmargin = 6,
            children = cards,
        }

        --a newcomer to a party under way: the heroes they would bring (click
        --one to leave it behind, "+" to add one), or the wait for the host.
        local late = not isMember and Late.Of(record) or nil
        local waiting = Late.req ~= nil and Late.req.gameid == gameid
        local req = Late.req
        if waiting and req ~= nil then
            local WaitText = function()
                local args = { host = record.hostName or "?", seconds = math.max(0, math.floor(Late.WAIT_SECONDS - (dmhub.Time() - req.sentAt))) }
                if req.mode == "join" then
                    return T("eotw.late.waiting_join", args)
                end
                return T("eotw.late.waiting_watch", args)
            end
            children[#children+1] = gui.Label{
                text = WaitText(),
                fontSize = 18,
                color = "#d9b56a",
                width = "90%",
                height = "auto",
                halign = "center",
                textAlignment = "center",
                vmargin = 10,
                thinkTime = 1,
                think = function(element)
                    element.text = WaitText()
                    local before = Late.req
                    Late.Check()
                    if Late.req ~= before then
                        RefreshGames()
                    end
                end,
            }
        elseif late ~= nil then
            children[#children+1] = gui.Label{
                text = cond(late == "join", T("eotw.late.view_note_join"), T("eotw.late.view_note_watch")),
                fontSize = 18,
                color = Styles.textColor,
                opacity = 0.85,
                width = "86%",
                height = "auto",
                halign = "center",
                textAlignment = "center",
                textWrap = true,
                vmargin = 8,
            }
        end
        if late == "join" and not waiting then
            local pick = Late.Pick(gameid, record)
            local space = Late.FreeSlots(record)
            children[#children+1] = gui.Label{
                text = T("eotw.late.bring_heading", { count = #pick, space = space }),
                fontSize = 22,
                bold = true,
                color = Styles.textColor,
                width = "96%",
                height = "auto",
                halign = "center",
                vmargin = 8,
            }
            --compact chips, not hero cards: a second row of cards pushed the
            --view's buttons out of sight in a smaller window.
            local Chip = function(text, onClick, tooltip)
                return gui.Label{
                    text = text,
                    fontSize = 17,
                    color = Styles.textColor,
                    width = "auto",
                    height = 34,
                    hpad = 12,
                    borderBox = true,
                    hmargin = 4,
                    vmargin = 3,
                    textAlignment = "center",
                    bgimage = "panels/square.png",
                    bgcolor = "#ffffff14",
                    borderWidth = 1,
                    borderColor = "#ffffff40",
                    styles = {
                        { selectors = { "hover" }, bgcolor = "#ffffff30" },
                    },
                    hover = tooltip ~= nil and gui.Tooltip(tooltip) or nil,
                    click = function()
                        audio.FireSoundEvent("Mouse.Click")
                        onClick()
                    end,
                }
            end
            local pickChips = {}
            for index,spec in ipairs(pick) do
                pickChips[#pickChips+1] = Chip(string.format("%s  (%s)  x", spec.name or "?", FormatHeroDetails(spec.level, spec.ancestry, spec.className)),
                    function()
                        table.remove(pick, index)
                        RefreshGames()
                    end, T("eotw.late.card_remove_note"))
            end
            if #pick < space then
                pickChips[#pickChips+1] = Chip(T("eotw.late.add_hero_chip"), function()
                    if ShowAddHeroDialog ~= nil then
                        ShowAddHeroDialog(gameid, function(spec)
                            if #pick < Late.FreeSlots(GetGameRecord(gameid) or record) then
                                pick[#pick+1] = spec
                            end
                            RefreshGames()
                        end, pick)
                    end
                end)
            end
            children[#children+1] = gui.Panel{
                width = "96%",
                height = "auto",
                halign = "center",
                flow = "horizontal",
                wrap = true,
                vmargin = 4,
                children = pickChips,
            }
        end

        --members who joined but claimed no heroes yet fill no slot row,
        --so list them separately -- the host must still be able to see
        --and kick them.
        for _,userid in ipairs(playerIds) do
            local player = record.players[userid]
            if #(player.heroes or {}) == 0 then
                local kickButton = nil
                if isHost and userid ~= myUserid then
                    kickButton = gui.Button{
                        text = T("eotw.party.kick_button"),
                        fontSize = 16,
                        width = 100,
                        height = 32,
                        halign = "right",
                        valign = "center",
                        click = function()
                            if m_conn == nil then
                                return
                            end
                            m_conn:Request{
                                action = "kick-player",
                                args = { gameid = gameid, userid = userid },
                                error = ShowGamesError,
                            }
                        end,
                    }
                end
                children[#children+1] = gui.Panel{
                    width = "96%",
                    height = 44,
                    halign = "center",
                    flow = "horizontal",
                    bgimage = "panels/square.png",
                    bgcolor = "#ffffff08",
                    hpad = 8,
                    borderBox = true,
                    vmargin = 2,

                    gui.Label{
                        text = cond(player.observer == true,
                            T("eotw.late.member_watching", { player = player.name or "?" }),
                            T("eotw.party.member_no_heroes", { player = player.name or "?" })),
                        fontSize = 18,
                        color = Styles.textColor,
                        opacity = 0.6,
                        width = "60%",
                        height = "auto",
                        halign = "left",
                        valign = "center",
                    },
                    kickButton,
                }
            end
        end

        --while the host is inside the game running setup (module install,
        --hero placement, encounter spawn), waiting members see why nothing
        --is happening yet; they enter automatically once the record flips
        --to "ready" (CheckLaunchedGames). Not said to a newcomer looking at
        --a party under way: they enter only once the host lets them in.
        if record.status == "launched" and isMember and not isHost then
            children[#children+1] = gui.Label{
                text = T("eotw.party.starting"),
                fontSize = 18,
                color = Styles.textColor,
                width = "90%",
                height = "auto",
                halign = "center",
                textAlignment = "center",
                vmargin = 10,
            }
        elseif record.status == "ready" and isMember and m_enteringWorld then
            children[#children+1] = gui.Label{
                text = T("eotw.party.entering"),
                fontSize = 18,
                color = Styles.textColor,
                width = "90%",
                height = "auto",
                halign = "center",
                textAlignment = "center",
                vmargin = 10,
            }
        end

        --the horn: a countdown everyone in the party sees while it sounds.
        if isOpen and type(record.hornUntil) == "number" then
            local HornText = function()
                local remaining = HornRemainingMs(record)
                if slotsFilled >= slotsTotal then
                    return T("eotw.party.horn_full")
                elseif remaining <= 0 then
                    return T("eotw.party.horn_sounded")
                end
                return T("eotw.party.horn_waiting", { time = FormatCountdown(remaining) })
            end
            children[#children+1] = gui.Label{
                text = HornText(),
                fontSize = 18,
                color = "#d9b56a",
                width = "90%",
                height = "auto",
                halign = "center",
                textAlignment = "center",
                vmargin = 8,
                thinkTime = 0.5,
                think = function(element)
                    element.text = HornText()
                end,
            }
        end

        --controls. (Adding heroes is the "+" card in the lineup above.)
        local buttons = {}
        --Blow the Horn: host of an open public party, once. The host picks
        --how long to wait; the town chat and Discord hear it.
        local canHorn = isHost and isOpen and record.public == true and record.hornUntil == nil and slotsFilled < slotsTotal
        if canHorn and m_hornPickerFor == gameid then
            for _,minutes in ipairs({ 2, 5, 10 }) do
                buttons[#buttons+1] = gui.Button{
                    text = T("eotw.party.horn_wait_button", { minutes = minutes }),
                    fontSize = 20,
                    width = 140,
                    height = 44,
                    hmargin = 6,
                    click = function()
                        m_hornPickerFor = nil
                        if m_conn == nil then
                            return
                        end
                        EotwAnalytics.Track("eotw_party_horn", {
                            runid = gameid,
                            encounter = record.encounter,
                            minutes = minutes,
                            slotsFilled = slotsFilled,
                        })
                        m_conn:Request{
                            action = "blow-horn",
                            args = { gameid = gameid, minutes = minutes },
                            error = ShowGamesError,
                        }
                    end,
                }
            end
            buttons[#buttons+1] = gui.Button{
                text = T("eotw.party.horn_cancel_button"),
                fontSize = 20,
                width = 120,
                height = 44,
                hmargin = 6,
                click = function()
                    m_hornPickerFor = nil
                    RefreshGames()
                end,
            }
        elseif canHorn then
            buttons[#buttons+1] = gui.Button{
                text = T("eotw.party.horn_button"),
                fontSize = 20,
                width = 180,
                height = 44,
                hmargin = 6,
                hover = gui.Tooltip(T("eotw.party.horn_tooltip")),
                click = function()
                    m_hornPickerFor = gameid
                    RefreshGames()
                end,
            }
        end
        if not isMember and isOpen and (record.public == true or isHost) then
            buttons[#buttons+1] = gui.Button{
                text = T("eotw.party.join_button"),
                fontSize = 20,
                width = 160,
                height = 44,
                hmargin = 6,
                click = function()
                    JoinGame(gameid)
                end,
            }
        end
        --Begin: host-only. Enabled at MIN_HEROES..slotsTotal filled slots
        --(the server re-checks both bounds).
        --A granted launch flips the roster record to "launched": the HOST
        --enters via CheckLaunchedGames and runs setup in-game; members
        --wait for the game-side "ready-game" signal to flip the record to
        --"ready" before entering (see CheckLaunchedGames).
        if isHost and isOpen and m_hornPickerFor ~= gameid then
            local canBegin = slotsFilled >= MIN_HEROES and slotsFilled <= slotsTotal
            --the horn holds Begin until the party is full or time is up.
            local HornHolds = function()
                return slotsFilled < slotsTotal and HornRemainingMs(record) > 0
            end
            buttons[#buttons+1] = gui.Button{
                text = T("eotw.party.begin_button"),
                fontSize = 20,
                width = 160,
                height = 44,
                hmargin = 6,
                opacity = cond(canBegin and not HornHolds(), 1, 0.45),
                thinkTime = 0.5,
                think = function(element)
                    element.selfStyle.opacity = cond(canBegin and not HornHolds(), 1, 0.45)
                end,
                click = function()
                    if HornHolds() then
                        ShowGamesError(T("eotw.party.begin_horn_sounding", { time = FormatCountdown(HornRemainingMs(record)) }))
                        return
                    end
                    if not canBegin then
                        if slotsFilled > slotsTotal then
                            ShowGamesError(T("eotw.party.begin_too_many", { total = slotsTotal, filled = slotsFilled }))
                        else
                            ShowGamesError(T("eotw.party.begin_too_few", { needed = MIN_HEROES, filled = slotsFilled, total = slotsTotal }))
                        end
                        return
                    end
                    if m_conn == nil then
                        return
                    end
                    EotwProf("Begin pressed (launch-game sent) game=%s", gameid)
                    local memberCount = 0
                    for _,_ in pairs(record.players or {}) do
                        memberCount = memberCount + 1
                    end
                    EotwAnalytics.Track("eotw_party_launch", {
                        runid = gameid,
                        encounter = record.encounter,
                        board = EncounterOfTheWeek.AnalyticsBoard(record.encounter),
                        members = memberCount,
                        slotsFilled = slotsFilled,
                        slotsTotal = slotsTotal,
                    })
                    m_conn:Request{
                        action = "launch-game",
                        args = { gameid = gameid },
                        error = ShowGamesError,
                    }
                end,
            }
        end
        --Re-join a game already in progress: any member once it is "ready",
        --or the host while it is still "launched" (their re-entry re-runs
        --the setup, which is re-entry safe). This is the manual path back
        --in -- auto-entry only fires on status transitions this screen saw.
        if isMember and (record.status == "ready" or (record.status == "launched" and isHost)) then
            buttons[#buttons+1] = gui.Button{
                text = T("eotw.party.rejoin_button"),
                fontSize = 20,
                width = 160,
                height = 44,
                hmargin = 6,
                click = function()
                    if m_enteringWorld then
                        return
                    end
                    m_enteringWorld = true
                    --The town roster can still list us after the game itself
                    --dropped us; entering then bounced straight back to the
                    --title screen with no message (K45PAPZE). Check the game.
                    --A lookup that fails or never answers enters as before;
                    --only a record that leaves us out stops the Re-join.
                    local decided = false
                    dmhub.Schedule(8, function()
                        if mod.unloaded or decided then
                            return
                        end
                        decided = true
                        EnterWorld(gameid)
                    end)
                    lobby:LookupGame(gameid, function(gameinfo)
                        if mod.unloaded or decided then
                            return
                        end
                        decided = true
                        if gameinfo == nil then
                            EnterWorld(gameid)
                            return
                        end
                        local me = dmhub.loginUserid
                        local listed = false
                        pcall(function() listed = gameinfo:IsOwner(nil) == true end)
                        for _,userid in ipairs(gameinfo.players or {}) do
                            if userid == me then listed = true end
                        end
                        for _,userid in ipairs(gameinfo.dm or {}) do
                            if userid == me then listed = true end
                        end
                        if not listed then
                            m_enteringWorld = false
                            printf("EotW: Re-join refused, %s no longer lists this player", gameid)
                            --drop the stale roster entry so Re-join stops being offered.
                            CityLeaves.Leave(gameid)
                            ShowGamesError(T("eotw.party.rejoin_removed"))
                            return
                        end
                        EnterWorld(gameid)
                    end)
                end,
            }
        end
        --Any member may invite friends while the party is forming; the
        --invite gets them in even when the party is private. Steam needs its
        --overlay (not there when not launched through Steam, or disabled);
        --Discord needs the Discord features on (DiscordFriends.CanInvite).
        --With both, the button asks which.
        local discordFriends = rawget(_G, "DiscordFriends")
        local canSteam = dmhub.IsSteamOverlayRunning()
        local canDiscord = discordFriends ~= nil and discordFriends.CanInvite()
        --a solo party invites no one.
        if isMember and isOpen and (canSteam or canDiscord) and PartyChoice.Playing(record) ~= "solo" then
            local tooltip = T("eotw.party.invite_tooltip")
            if canSteam and canDiscord then
                tooltip = T("eotw.party.invite_tooltip_both")
            elseif canDiscord then
                tooltip = T("eotw.party.invite_tooltip_discord")
            end
            buttons[#buttons+1] = gui.Button{
                text = T("eotw.party.invite_button"),
                fontSize = 20,
                width = 180,
                height = 44,
                hmargin = 6,
                hover = gui.Tooltip(tooltip),
                click = function(element)
                    if canSteam and canDiscord then
                        --a dropdown hung under the button, the button's width.
                        if element.popup ~= nil then
                            element.popup = nil
                            return
                        end
                        element.popupPositioning = "panel"
                        element.popup = gui.ContextMenu{
                            width = 180,
                            halign = "center",
                            valign = "bottom",
                            entries = {
                                {
                                    text = T("eotw.party.invite_steam"),
                                    click = function()
                                        element.popup = nil
                                        InviteFriends.steam(gameid)
                                    end,
                                },
                                {
                                    text = T("eotw.party.invite_discord"),
                                    click = function()
                                        element.popup = nil
                                        InviteFriends.discord(gameid)
                                    end,
                                },
                            },
                        }
                    elseif canDiscord then
                        InviteFriends.discord(gameid)
                    else
                        InviteFriends.steam(gameid)
                    end
                end,
            }
        end
        --a newcomer to a party under way: ask to come in, or go back.
        if not isMember and not isOpen then
            if waiting then
                buttons[#buttons+1] = gui.Button{
                    text = T("eotw.late.cancel_button"),
                    fontSize = 20,
                    width = 200,
                    height = 44,
                    hmargin = 6,
                    click = function()
                        Late.Cancel()
                    end,
                }
            elseif late ~= nil then
                if late == "join" then
                    local pickCount = #Late.Pick(gameid, record)
                    buttons[#buttons+1] = gui.Button{
                        text = T("eotw.late.ask_join_button"),
                        fontSize = 20,
                        width = 180,
                        height = 44,
                        hmargin = 6,
                        opacity = cond(pickCount > 0, 1, 0.45),
                        click = function()
                            Late.Send(gameid, "join")
                            RefreshGames()
                        end,
                    }
                end
                --a public party lets anyone watch without asking its host;
                --no watching at all when its host turned observers off.
                if PartyChoice.Watchable(record) then
                    buttons[#buttons+1] = gui.Button{
                        text = cond(record.public == true, T("eotw.late.row_watch_button"), T("eotw.late.ask_watch_button")),
                        fontSize = 20,
                        width = 180,
                        height = 44,
                        hmargin = 6,
                        click = function()
                            Late.Send(gameid, "observe")
                            RefreshGames()
                        end,
                    }
                end
            end
            if not waiting then
                buttons[#buttons+1] = gui.Button{
                    text = T("eotw.late.back_button"),
                    fontSize = 20,
                    width = 140,
                    height = 44,
                    hmargin = 6,
                    click = function()
                        if CloseGameView ~= nil then
                            CloseGameView()
                        end
                    end,
                }
            end
        end
        --A party under way stays listed while it plays, so its members see it
        --here: stepping out of it for good is an abandon (the game goes on for
        --the others; it is deleted only when nobody is left), never the
        --host's outright delete of a party still forming.
        if isMember and not isOpen then
            buttons[#buttons+1] = gui.Button{
                text = T("eotw.party.abandon_button"),
                fontSize = 20,
                width = 160,
                height = 44,
                hmargin = 6,
                data = { confirming = false },
                resetConfirm = function(element)
                    element.data.confirming = false
                    element.text = T("eotw.party.abandon_button")
                end,
                click = function(element)
                    if not element.data.confirming then
                        element.data.confirming = true
                        element.text = T("eotw.party.abandon_confirm")
                        element:ScheduleEvent("resetConfirm", 4)
                        return
                    end
                    EotwAnalytics.Track("eotw_party_leave", { runid = gameid, how = "abandon", encounter = record.encounter })
                    DestroyPreviousGame(gameid, { abandon = true, how = "abandon" })
                    if CloseGameView ~= nil then
                        CloseGameView()
                    end
                end,
            }
        elseif isMember then
            --The host's Abandon destroys the game outright (roster record
            --dropped, engine game deleted + storage released, account slot
            --cleared), so it asks for a second click to confirm. A
            --non-host's Leave just gives up their membership.
            buttons[#buttons+1] = gui.Button{
                text = cond(isHost, T("eotw.party.abandon_button"), T("eotw.party.leave_button")),
                fontSize = 20,
                width = 160,
                height = 44,
                hmargin = 6,
                data = { confirming = false },
                resetConfirm = function(element)
                    element.data.confirming = false
                    element.text = T("eotw.party.abandon_button")
                end,
                click = function(element)
                    if isHost then
                        if not element.data.confirming then
                            element.data.confirming = true
                            element.text = T("eotw.party.abandon_confirm")
                            element:ScheduleEvent("resetConfirm", 4)
                            return
                        end
                        EotwAnalytics.Track("eotw_party_leave", { runid = gameid, how = "disband", encounter = record.encounter })
                        DestroyPreviousGame(gameid)
                        if CloseGameView ~= nil then
                            CloseGameView()
                        end
                        return
                    end
                    EotwAnalytics.Track("eotw_party_leave", { runid = gameid, how = "leave", encounter = record.encounter })
                    if m_conn ~= nil then
                        m_conn:Request{
                            action = "leave-game",
                            args = { gameid = gameid },
                            success = function()
                                if CloseGameView ~= nil then
                                    CloseGameView()
                                end
                            end,
                            error = ShowGamesError,
                        }
                    end
                end,
            }
        end

        --Pinned to the bottom of the list panel: a trailing run of
        --valign="bottom" children is packed against the bottom edge, so
        --the control row sits in a fixed place no matter how many slot
        --rows are above it. If the roster ever overflows the panel the
        --engine falls back to normal flow and the row scrolls with it.
        children[#children+1] = gui.Panel{
            width = "auto",
            height = "auto",
            halign = "center",
            valign = "bottom",
            flow = "horizontal",
            vmargin = 12,
            children = buttons,
        }

        return children
    end

    --Row offering to resume the account's in-progress EotW game (shown at
    --the top of the games list when the slot's game still exists and has
    --no live roster record of its own).
    local MakeResumeRow = function()
        local name = T("eotw.resume.fallback_name")
        if m_resumeInfo ~= nil and m_resumeInfo.description ~= nil then
            name = m_resumeInfo.description
        end
        local resumeGameid = m_resumeGameid
        --a party left during hero selection was never set up, so there is
        --nothing to resume: the row offers only Abandon.
        local neverLaunched = SlotGameNeverLaunched(resumeGameid)
        local resumeButton = RowButton(T("eotw.resume.resume_button"), function()
            EnterWorld(resumeGameid)
        end)
        resumeButton:SetClass("collapsed", neverLaunched)
        --forward-declared so the Abandon click can remove the row itself
        --(RefreshGames is declared later in the file and not in scope here).
        local rowPanel
        rowPanel = gui.Panel{
            width = "100%",
            height = "auto",
            halign = "center",
            flow = "horizontal",
            bgimage = "panels/square.png",
            bgcolor = "#334422aa",
            cornerRadius = 8,
            pad = 10,
            borderBox = true,
            vmargin = 4,

            gui.Panel{
                width = "100%-300",
                height = "auto",
                halign = "left",
                valign = "center",
                flow = "vertical",
                gui.Label{
                    text = cond(neverLaunched, T("eotw.resume.unlaunched_heading"), T("eotw.resume.heading")),
                    fontSize = 16,
                    color = Styles.textColor,
                    opacity = 0.7,
                    width = "100%",
                    height = "auto",
                },
                gui.Label{
                    text = name,
                    fontSize = 22,
                    bold = true,
                    color = Styles.textColor,
                    width = "100%",
                    height = "auto",
                },
                gui.Label{
                    classes = { cond(neverLaunched, nil, "collapsed") },
                    text = T("eotw.resume.unlaunched_note"),
                    fontSize = 16,
                    color = Styles.textColor,
                    opacity = 0.7,
                    width = "100%",
                    height = "auto",
                    textWrap = true,
                },
            },

            resumeButton,

            --Abandon gives up the in-progress game: it is deleted (storage
            --released) only when nobody else still holds it (AbandonGame);
            --otherwise we just leave it to the others. Account slot cleared
            --either way; second click confirms.
            gui.Button{
                text = T("eotw.resume.abandon_button"),
                fontSize = 20,
                width = 130,
                height = 40,
                halign = "right",
                valign = "center",
                hmargin = 4,
                data = { confirming = false },
                resetConfirm = function(element)
                    element.data.confirming = false
                    element.text = T("eotw.resume.abandon_button")
                end,
                click = function(element)
                    if not element.data.confirming then
                        element.data.confirming = true
                        element.text = T("eotw.resume.abandon_confirm")
                        element:ScheduleEvent("resetConfirm", 4)
                        return
                    end
                    DestroyPreviousGame(resumeGameid, { abandon = true, how = "resume_abandon" })
                    if rowPanel ~= nil and rowPanel.valid then
                        rowPanel:DestroySelf()
                    end
                end,
            },
        }
        return rowPanel
    end

    --A series' parts as a row of chips: "Part 1: The Gate", a tick on each part
    --this account has won (on this board), a lock on each it may not play yet.
    --With onPick, the unlocked chips are buttons (onPick(partKey)) and
    --currentKey's chip is marked; without it they only show progress. An
    --empty, collapsed panel when parts is nil (not a series), so it can sit
    --in a children list. board ("gate" or "practice", default the board
    --currentKey or the series is played from): parts played on the other
    --board show locked, saying where they are played.
    local SeriesPartChips = function(seriesKey, parts, currentKey, onPick, board)
        if parts == nil then
            return gui.Panel{ classes = { "collapsed" }, width = 0, height = 0 }
        end
        board = board or EncounterOfTheWeek.PartBoard(currentKey or seriesKey)
        local chips = {}
        for _,p in ipairs(parts) do
            local partKey = EncounterOfTheWeek.PartKey(seriesKey, p.number)
            local unlocked, why = EncounterOfTheWeek.PartUnlocked(partKey)
            local won = EncounterOfTheWeek.PartWon(partKey)
            if EncounterOfTheWeek.PartBoard(partKey) ~= board then
                unlocked = false
                if board == "gate" then
                    --a Pits-only part: still "Coming soon" here, and a Pits win does not count.
                    why = p.comingSoon or T("eotw.series.part_in_pits")
                    won = false
                else
                    --a Gate part, ticked if won there (that win opens the next part here).
                    why = T("eotw.series.part_at_gate")
                end
            end
            local text = T("eotw.series.part", { number = p.number })
            if p.title ~= nil then
                text = T("eotw.series.part_titled", { number = p.number, title = p.title })
            end
            local icon = nil
            if won then
                icon = "phosphor/check-bold.png"
            elseif not unlocked then
                icon = "phosphor/lock-simple-fill.png"
            end
            chips[#chips+1] = gui.Panel{
                classes = { "seriesPart", cond(onPick ~= nil and partKey == currentKey, "selected", nil),
                    cond(not unlocked, "locked", nil) },
                width = "auto",
                height = 34,
                hpad = 12,
                borderBox = true,
                hmargin = 4,
                vmargin = 3,
                flow = "horizontal",
                bgimage = "panels/square.png",
                hover = function(element)
                    local tip = why
                    if tip == nil and won then
                        tip = T("eotw.series.part_won_tooltip")
                    end
                    if tip ~= nil then
                        gui.Tooltip(tip)(element)
                    end
                end,
                press = function(element)
                    if onPick == nil or not unlocked or partKey == currentKey then
                        return
                    end
                    audio.FireSoundEvent("Mouse.Click")
                    onPick(partKey)
                end,
                gui.Panel{
                    classes = { cond(icon == nil, "collapsed", nil) },
                    interactable = false,
                    bgimage = icon or "panels/square.png",
                    bgcolor = "#f6ead0",
                    width = 16,
                    height = 16,
                    valign = "center",
                    rmargin = 6,
                },
                gui.Label{
                    interactable = false,
                    text = text,
                    fontSize = 16,
                    color = "#f6ead0",
                    width = "auto",
                    height = "auto",
                    valign = "center",
                },
            }
        end
        return gui.Panel{
            width = "100%",
            height = "auto",
            halign = "center",
            flow = "horizontal",
            wrap = true,
            vmargin = 4,
            styles = {
                {
                    selectors = { "seriesPart" },
                    bgcolor = "#ffffff0e",
                    borderWidth = 1,
                    borderColor = "#8f8a7f88",
                    cornerRadius = 6,
                },
                {
                    selectors = { "seriesPart", "hover" },
                    borderColor = "#e6dcc6",
                },
                {
                    selectors = { "seriesPart", "selected" },
                    bgcolor = "#5a4a2acc",
                    borderColor = "#f6ead0",
                },
                {
                    selectors = { "seriesPart", "locked" },
                    opacity = 0.5,
                },
            },
            children = chips,
        }
    end

    --A small cream overline ("THIS WEEK'S ENCOUNTER").
    local Overline = function(text)
        return gui.Label{
            text = string.format("<cspace=0.25em>%s</cspace>", string.upper(text)),
            fontSize = 15,
            bold = true,
            color = "#e6dcc6",
            width = "auto",
            height = "auto",
        }
    end

    --The Gate's header: the encounter it presents to this account (the newest
    --Encounter of the Week it has not defeated), its backstory (the script's
    --"# Town Gate" text, published with the module) and who made it.
    local WeekBanner = function()
        local key, weekNumber = EncounterOfTheWeek.GatePresentedEncounter()
        local overline = T("eotw.gate.week_overline")
        if key ~= nil and key ~= EncounterOfTheWeek.CurrentEncounterKey() and weekNumber ~= nil then
            overline = T("eotw.gate.earlier_week_overline", { week = weekNumber })
        end
        ---@type Panel[]
        local children = { Overline(overline) }
        if key == nil then
            children[#children+1] = gui.Label{
                text = T("eotw.gate.week_not_posted"),
                fontSize = 20,
                italics = true,
                color = "#efe4cc",
                width = "100%",
                height = "auto",
                tmargin = 8,
            }
        else
            children[#children+1] = gui.Label{
                text = EncounterOfTheWeek.EncounterTitle(key),
                fontFace = "display",
                fontSize = 46,
                color = "#f6ead0",
                width = "100%",
                height = "auto",
            }
            local credit = EncounterOfTheWeek.EncounterCredit(key)
            if credit ~= nil then
                children[#children+1] = gui.Label{
                    text = credit,
                    fontSize = 15,
                    color = "#b8ad96",
                    width = "100%",
                    height = "auto",
                }
            end
            --a series: its parts and how far this account has got.
            local entry = EncounterOfTheWeek.GetEncounter(key)
            children[#children+1] = SeriesPartChips(key, entry ~= nil and entry.parts or nil)
            local backstory = EncounterOfTheWeek.GetTownGateText(key)
            children[#children+1] = gui.Label{
                text = backstory or "",
                fontSize = 19,
                italics = true,
                color = "#efe4cc",
                width = "100%",
                height = "auto",
                textWrap = true,
                tmargin = 8,
                classes = { cond(backstory == nil, "collapsed", nil) },
            }
        end
        return gui.Panel{
            width = "100%",
            height = "auto",
            flow = "vertical",
            bgimage = "panels/square.png",
            bgcolor = "#ffffff0c",
            borderWidth = 1,
            borderColor = "#e6dcc644",
            cornerRadius = 10,
            pad = 16,
            borderBox = true,
            vmargin = 4,
            children = children,
            --the account's wins arrive from the city after the board is
            --built (and change after a game): rebuild when they move the
            --presented encounter on.
            thinkTime = 1,
            think = function(element)
                if EncounterOfTheWeek.GatePresentedEncounter() ~= key and RefreshGames ~= nil then
                    RefreshGames()
                end
            end,
        }
    end

    --One encounter on the Proving Pits' board: its title, maker, votes so
    --far, backstory, and a Form a Party for it.
    local DangerEncounterRow = function(entry)
        local stats = m_dangerStats[entry.key]
        --a scheduled series' Pits parts are voted on one by one: add them up.
        for _,partKey in ipairs(EncounterOfTheWeek.PitsOnlyPartKeys(entry)) do
            local s = m_dangerStats[partKey]
            if s ~= nil then
                local sum = stats or {}
                stats = { up = (sum.up or 0) + (s.up or 0), down = (sum.down or 0) + (s.down or 0),
                    plays = (sum.plays or 0) + (s.plays or 0) }
            end
        end
        local statsText = T("eotw.pits.row_not_tried")
        if stats ~= nil then
            statsText = TP("eotw.pits.row_stats", stats.plays or 0, { up = stats.up or 0, down = stats.down or 0 })
        end
        local byline = entry.moduleName or entry.moduleid
        if entry.author ~= nil and entry.author ~= "" then
            byline = T("eotw.pits.row_byline", { module = byline, author = entry.author })
        end
        return gui.Panel{
            width = "100%",
            height = "auto",
            flow = "horizontal",
            bgimage = "panels/square.png",
            bgcolor = "#ffffff0e",
            cornerRadius = 8,
            pad = 12,
            borderBox = true,
            vmargin = 4,

            gui.Panel{
                width = "100%-190",
                height = "auto",
                valign = "center",
                flow = "vertical",
                gui.Label{
                    text = entry.title,
                    fontSize = 24,
                    bold = true,
                    color = Styles.textColor,
                    width = "100%",
                    height = "auto",
                },
                gui.Label{
                    text = byline,
                    fontSize = 15,
                    color = "#b8ad96",
                    width = "100%",
                    height = "auto",
                },
                gui.Label{
                    text = statsText,
                    fontSize = 15,
                    color = "#e6dcc6",
                    width = "100%",
                    height = "auto",
                },
                SeriesPartChips(entry.key, entry.parts, nil, nil, "practice"),
                gui.Label{
                    text = entry.townGate or "",
                    fontSize = 16,
                    italics = true,
                    color = "#efe4cc",
                    width = "100%",
                    height = "auto",
                    textWrap = true,
                    tmargin = 4,
                    classes = { cond(entry.townGate == nil, "collapsed", nil) },
                },
            },
            gui.Button{
                text = T("eotw.pits.row_form_party_button"),
                fontSize = 18,
                width = 170,
                height = 42,
                halign = "right",
                valign = "center",
                click = function()
                    ShowCreateDialog(entry.key, false, nil, "practice")
                end,
            },
        }
    end

    --This account's own encounters in the pool (it published the module),
    --whose Proving Pits feedback it may read.
    local MyEncounters = function()
        local result = {}
        for _,entry in ipairs(EncounterOfTheWeek.GetEncounters() or {}) do
            if entry.ours == true and not entry.official then
                result[#result+1] = entry
            end
        end
        return result
    end

    --A board's list mode: its header, then the parties it holds (forming
    --ones first, then those underway), then -- in the Proving Pits -- the
    --encounters to try.
    local BoardChildren = function(mode, games, ids)
        local children = {}
        if mode == "gate" then
            children[#children+1] = WeekBanner()
        elseif mode == "forge" then
            --the siege fight, at three difficulties, each worth Project
            --Points once per account (the City's siege.earned).
            local key = EncounterOfTheWeek.SiegeEncounterKey()
            local siege = EotwDowntime.Siege("build-great-forge") or {}
            local earned = type(siege.earned) == "table" and siege.earned or {}
            local points = type(siege.points) == "table" and siege.points or {}
            children[#children+1] = gui.Label{
                text = T("eotw.forge.siege_note"),
                fontSize = 17,
                color = "#efe4cc",
                width = "96%",
                height = "auto",
                halign = "center",
                textWrap = true,
                vmargin = 4,
            }
            children[#children+1] = ListSectionTitle(T("eotw.forge.defend_title"))
            --each mode opens once this account has beaten the one before in
            --THIS siege (the City's siege wins), not from older wins of the
            --encounter, so resetting the project locks them again.
            local unlocked = {
                normal = true,
                challenge = earned.normal == true,
                deadly = earned.challenge == true,
            }
            for _,difficulty in ipairs({ "normal", "challenge", "deadly" }) do
                local status
                if earned[difficulty] == true then
                    status = T("eotw.forge.row_earned")
                elseif not unlocked[difficulty] then
                    status = cond(difficulty == "deadly", T("eotw.forge.row_locked_deadly"), T("eotw.forge.row_locked_challenge"))
                else
                    status = T("eotw.forge.row_" .. difficulty)
                end
                children[#children+1] = gui.Panel{
                    width = "100%",
                    height = "auto",
                    flow = "horizontal",
                    bgimage = "panels/square.png",
                    bgcolor = cond(difficulty == "deadly", "#5a1a1440", "#ffffff0a"),
                    cornerRadius = 8,
                    pad = 12,
                    borderBox = true,
                    vmargin = 4,
                    opacity = cond(unlocked[difficulty], 1, 0.6),
                    gui.Panel{
                        width = "100%-190",
                        height = "auto",
                        valign = "center",
                        flow = "vertical",
                        gui.Label{
                            text = EotwDowntime.SiegeDifficultyName(difficulty),
                            fontSize = 22,
                            bold = true,
                            color = cond(difficulty == "deadly", "#ff9a7a", Styles.textColor),
                            width = "100%",
                            height = "auto",
                        },
                        gui.Label{
                            text = T("eotw.forge.row_points", { points = TP("tribute.points", tonumber(points[difficulty]) or 0) }),
                            fontSize = 16,
                            color = "#d9b56a",
                            width = "100%",
                            height = "auto",
                        },
                        gui.Label{
                            text = status,
                            fontSize = 15,
                            italics = true,
                            color = "#b8ad96",
                            width = "100%",
                            height = "auto",
                            textWrap = true,
                        },
                    },
                    gui.Button{
                        classes = { cond(unlocked[difficulty], nil, "collapsed") },
                        text = T("eotw.forge.form_party_button"),
                        fontSize = 18,
                        width = 170,
                        height = 42,
                        halign = "right",
                        valign = "center",
                        click = function()
                            ShowCreateDialog(key, false, difficulty)
                        end,
                    },
                }
            end
        else
            children[#children+1] = PracticeNote("96%")
        end
        --the account's in-progress game, unless it also has a live roster
        --record below (then the richer roster row covers it).
        if m_resumeGameid ~= nil and (games == nil or games[m_resumeGameid] == nil) then
            children[#children+1] = MakeResumeRow()
        end

        local forming = {}
        local underway = {}
        for _,gameid in ipairs(ids) do
            ---@cast games -nil
            local record = games[gameid]
            --private games are listed only for their members (the host, and
            --friends who joined through a Steam invite).
            local isMember = record.hostUserid == dmhub.loginUserid or (record.players ~= nil and record.players[dmhub.loginUserid] ~= nil)
            if PartyMode(record) == mode and (record.public == true or isMember) then
                if record.status == "open" then
                    forming[#forming+1] = MakeGameRow(gameid, record)
                else
                    underway[#underway+1] = MakeGameRow(gameid, record)
                end
            end
        end

        children[#children+1] = ListSectionTitle(T("eotw.board.parties_forming"))
        if #forming == 0 then
            children[#children+1] = EmptyNote(cond(mode == "gate",
                T("eotw.gate.no_parties"),
                cond(mode == "forge", T("eotw.forge.no_parties"), T("eotw.pits.no_parties"))))
        end
        for _,row in ipairs(forming) do
            children[#children+1] = row
        end
        if #underway > 0 then
            children[#children+1] = ListSectionTitle(T("eotw.board.underway"))
            for _,row in ipairs(underway) do
                children[#children+1] = row
            end
        end

        if mode == "danger" then
            children[#children+1] = ListSectionTitle(T("eotw.pits.encounters_to_try"))
            local encounters = EncounterOfTheWeek.GetDangerRoomEncounters()
            if EncounterOfTheWeek.GetEncounters() == nil then
                children[#children+1] = EmptyNote(T("eotw.pits.gathering"))
            elseif #encounters == 0 then
                children[#children+1] = EmptyNote(T("eotw.pits.none_submitted"))
            end
            for _,entry in ipairs(encounters) do
                children[#children+1] = DangerEncounterRow(entry)
            end
        end
        return children
    end

    RefreshGames = function()
        EotwSocialRail.CityChanged(Rail.panel)
        local any = false
        for _,mode in ipairs(PARTY_MODES) do
            local list = m_partyUI[mode].list
            if list ~= nil and list.valid then
                any = true
                if m_conn == nil then
                    list.children = { EmptyNote(T("eotw.board.engine_update")) }
                end
            end
        end
        if not any or m_conn == nil then
            return
        end

        --a launched game we belong to pulls us into the world; the lists
        --still re-render below while the game switch spins up. A late-join
        --request the host accepted does the same.
        Late.Check()
        CheckLaunchedGames()
        Late.LeaveWatched()

        --game lobby view mode: the viewed party renders on its own board
        --(the other board keeps its lists); if it vanished (abandoned,
        --expired, or we left it) both boards show their lists.
        local viewRecord = nil
        if m_viewGameid ~= nil then
            viewRecord = GetGameRecord(m_viewGameid)
            if viewRecord == nil then
                m_viewGameid = nil
                ShowGamesError(T("eotw.party.gone"))
                RefreshChat()
            end
        end
        local viewMode = viewRecord ~= nil and PartyMode(viewRecord) or nil

        local games = m_conn:GetPath("/state/games")
        local ids = {}
        if games ~= nil then
            for gameid,_ in pairs(games) do
                ids[#ids+1] = gameid
            end
        end
        table.sort(ids)

        for _,mode in ipairs(PARTY_MODES) do
            local ui = m_partyUI[mode]
            if ui.list ~= nil and ui.list.valid then
                local inView = mode == viewMode
                if inView then
                    ---@cast viewRecord -nil
                    SetCardWidth(mode, Rail.PartyCardWidth())
                    ui.list.children = BuildGameView(m_viewGameid, viewRecord)
                else
                    SetCardWidth(mode, CARD_WIDTH_LIST[mode])
                    ui.list.children = BoardChildren(mode, games, ids)
                end
                if ui.title ~= nil and ui.title.valid then
                    local title = cond(mode == "gate", T("eotw.gate.board_title"), cond(mode == "forge", T("eotw.forge.board_title"), T("eotw.pits.board_title")))
                    if inView then
                        ---@cast viewRecord -nil
                        local member = viewRecord.hostUserid == dmhub.loginUserid
                            or (viewRecord.players ~= nil and viewRecord.players[dmhub.loginUserid] ~= nil)
                        title = cond(member, T("eotw.party.board_title"), T("eotw.late.board_title"))
                    end
                    ui.title.text = title
                end
                --no back button in a party view: leaving the party
                --(Abandon/Leave) is the way back to the lists. The collapsed
                --controls free their space to the view.
                if ui.controls ~= nil and ui.controls.valid then
                    ui.controls:SetClass("collapsed", inView)
                end
                if ui.creatorButton ~= nil and ui.creatorButton.valid then
                    ui.creatorButton:SetClass("collapsed", #MyEncounters() == 0)
                end
                if ui.pastButton ~= nil and ui.pastButton.valid then
                    ui.pastButton:SetClass("collapsed", EncounterOfTheWeek.CurrentEncounterKey() == nil)
                end
            end
        end
    end

    --Look up the account's EotW slot: a still-existing game becomes the
    --resume row; a deleted/missing one clears the slot. Async -- the games
    --list re-renders when the lookup lands.
    RefreshResumeState = function()
        --a game the game-side codemod marked finished (encounter decided,
        --players auto-exited) gets destroyed instead of offered for resume:
        --the host's machine deletes it and releases its storage, a member's
        --machine leaves it -- both clear the account slot and drop any
        --lingering lobby roster record.
        --a game the player abandoned from inside (EncounterPresence.Abandon)
        --is left behind for the others, or deleted when nobody else still
        --holds it (AbandonGame).
        local abandonedText = dmhub.GetSettingValue("eotw:abandonedgame")
        if type(abandonedText) == "string" and abandonedText ~= "" then
            dmhub.SetSettingValue("eotw:abandonedgame", "")
            local parsed = dmhub.FromJson(abandonedText)
            local abandoned = (type(parsed) == "table" and parsed.success) and parsed.result or nil
            if type(abandoned) == "table" and type(abandoned.gameid) == "string" then
                printf("EotW: cleaning up abandoned game %s", abandoned.gameid)
                DestroyPreviousGame(abandoned.gameid, { abandon = true })
                if EotwSlotGameid() == abandoned.gameid then
                    m_resumeGameid = nil
                    m_resumeInfo = nil
                    return
                end
            end
        end

        local concluded = dmhub.GetSettingValue("eotw:concludedgame")
        if concluded ~= nil and concluded ~= "" then
            dmhub.SetSettingValue("eotw:concludedgame", "")
            printf("EotW: cleaning up finished game %s", concluded)
            DestroyPreviousGame(concluded)
            if EotwSlotGameid() == concluded then
                m_resumeGameid = nil
                m_resumeInfo = nil
                return
            end
        end

        local gameid = EotwSlotGameid()
        if gameid == nil then
            m_resumeGameid = nil
            m_resumeInfo = nil
            return
        end
        lobby:LookupGame(gameid, function(gameinfo)
            if gameinfo == nil or gameinfo.deleted then
                if lobby.ClearEotwGame ~= nil then
                    lobby:ClearEotwGame(gameid)
                end
                m_resumeGameid = nil
                m_resumeInfo = nil
            else
                m_resumeGameid = gameid
                m_resumeInfo = gameinfo
            end
            RefreshGames()
        end)
    end

    --The line under the chat tabs: how many are in town (or in the party, on the
    --Game Chat tab). Hovering it lists them, each name followed by its plaque.
    local RefreshPresence = function()
        if presenceLabel == nil or not presenceLabel.valid or m_conn == nil then
            return
        end
        local presence = m_conn:GetPath("/presence")
        ---@type EotwTagNameListPerson[]
        local people = {}
        local text
        if m_viewGameid ~= nil and m_chatTab == "game" then
            local record = m_conn:GetPath("/state/games/" .. m_viewGameid)
            for userid,player in pairs(record ~= nil and record.players or {}) do
                local away = presence == nil or presence[userid] == nil
                people[#people+1] = { name = ChatPlain(player.name or "?"), tag = player.tag, note = cond(away, T("eotw.chat.presence_away"), nil) }
            end
            text = TP("eotw.chat.presence_party", #people)
        else
            for _,entry in pairs(presence or {}) do
                people[#people+1] = { name = ChatPlain(entry.name or "?"), tag = entry.tag }
            end
            text = TP("eotw.chat.presence_town", #people)
        end
        table.sort(people, function(a, b) return a.name < b.name end)
        if #people == 0 then
            text = T("eotw.chat.presence_empty")
        end
        --the hover list is built from this when the mouse arrives.
        presenceLabel.data.people = people
        if presenceLabel.text ~= text then
            presenceLabel.text = text
        end
    end

    RefreshChat = function()
        if chatMessagesPanel == nil or not chatMessagesPanel.valid then
            return
        end
        if m_conn == nil then
            chatMessagesPanel.children = { EmptyNote(T("eotw.chat.engine_update")) }
            return
        end

        --the line above the messages follows the tab: town or party.
        RefreshPresence()

        --in a party view the tabs pick the town or the party's private
        --channel; otherwise the drawer is the town chat alone.
        local townChat = m_conn:GetPath("/chat")
        local gameChat = nil
        if m_viewGameid ~= nil then
            gameChat = m_conn:GetPath("/gamechat/" .. m_viewGameid)
        end
        local gameTab = m_viewGameid ~= nil and m_chatTab == "game"
        local chat = townChat
        local channel = "town"
        if gameTab then
            chat = gameChat
            channel = m_viewGameid --[[@as string]] --gameTab implies a party view
        end
        if chatTitleLabel ~= nil and chatTitleLabel.valid then
            chatTitleLabel:SetClass("collapsed", m_viewGameid ~= nil)
        end
        if chatTabRow ~= nil and chatTabRow.valid then
            chatTabRow:SetClass("collapsed", m_viewGameid == nil)
            if m_viewGameid ~= nil then
                chatTabRow:FireEventTree("refreshTab", {
                    selected = m_chatTab,
                    unread = {
                        town = gameTab and ChatUnread("town", townChat),
                        game = (not gameTab) and ChatUnread(m_viewGameid, gameChat),
                    },
                })
            end
        end
        --players must know when what they type also shows on Discord.
        if chatInput ~= nil and chatInput.valid then
            local mirrored = channel == "town" and m_conn:GetPath("/city/discordBridge") == true
            chatInput.placeholderText = cond(mirrored, T("eotw.chat.placeholder_discord"), T("eotw.chat.placeholder"))
        end
        local ids = {}
        local newestTs = nil
        if chat ~= nil then
            for msgid,msg in pairs(chat) do
                ids[#ids+1] = msgid
                if type(msg.ts) == "number" and (newestTs == nil or msg.ts > newestTs) then
                    newestTs = msg.ts
                end
            end
        end
        --msgids sort chronologically: oldest at the top, newest at the bottom.
        table.sort(ids)
        if channel ~= m_chatChannel then
            m_chatChannel = channel
            m_chatStickBottom = true
        end

        --while the drawer is open everything shown counts as seen, but the
        --divider stays where it was when the drawer opened. false = no
        --divider (first visit to this channel).
        local divider = nil
        if m_chatOpen then
            local viewed = dmhub.GetSettingValue("eotw:chatlastviewed")
            if type(viewed) ~= "table" then
                viewed = {}
            end
            if m_chatDividers[channel] == nil then
                m_chatDividers[channel] = viewed[channel] or false
            end
            divider = m_chatDividers[channel]
            local lastViewed = viewed[channel] --[[@as number|nil]]
            if newestTs ~= nil and (lastViewed == nil or newestTs > lastViewed) then
                --keep only the town and the party in view: party chats come and go.
                local keep = { town = viewed.town }
                if m_viewGameid ~= nil then
                    keep[m_viewGameid] = viewed[m_viewGameid]
                end
                keep[channel] = newestTs
                dmhub.SetSettingValue("eotw:chatlastviewed", keep)
            end

            --posting clears the divider, as in Discord.
            if divider and chat ~= nil then
                for _,msg in pairs(chat) do
                    if msg.userid == dmhub.loginUserid and type(msg.ts) == "number" and msg.ts > divider then
                        divider = false
                        m_chatDividers[channel] = newestTs
                        break
                    end
                end
            end
        end

        local children = {}
        local seenAbove = false
        for _,msgid in ipairs(ids) do
            --ids is empty unless chat is non-nil.
            ---@cast chat -nil
            local msg = chat[msgid]
            local ts = type(msg.ts) == "number" and msg.ts or nil
            if divider and ts ~= nil then
                if ts <= divider then
                    seenAbove = true
                elseif seenAbove then
                    children[#children+1] = ChatNewDivider()
                    seenAbove = false
                    divider = false
                end
            end
            local stamp = ""
            if ts ~= nil then
                stamp = string.format("<color=#ffffff80><size=80%%>%s</size></color>  ", FormatChatTime(ts))
            end
            --messages bridged in from the Discord channel carry a tag.
            local name = string.format("<b>%s:</b>", ChatPlain(msg.name or "?"))
            if msg.source == "discord" then
                name = string.format("<color=#8c9eff><b>%s</b> <size=70%%>%s</size>:</color>", ChatPlain(msg.name or "?"), T("eotw.chat.discord_tag"))
            end
            local edited = ""
            if msg.edited then
                edited = " <color=#ffffff80><size=80%>" .. T("eotw.chat.edited") .. "</size></color>"
            end
            local body, urls = ChatMd.Render(msg.text or "")
            --a horn's announcement reads as one gold line: "Aria blows the horn! ...",
            --as does its close (horn-launched / horn-canceled / horn-expired).
            local isHorn = type(msg.kind) == "string" and (msg.kind == "horn" or msg.kind:sub(1, 5) == "horn-")
            if isHorn then
                name = string.format("<color=#d9b56a><b>%s</b>", ChatPlain(msg.name or "?"))
                body = body .. "</color>"
            end
            --a player showing a Player Tag: the plaque sits beside their name on a
            --header row, and the message wraps underneath.
            local badge = nil
            if msg.source ~= "discord" and not isHorn then
                badge = EotwPlayerTags.Badge(msg.tag, { fontSize = 12, maxWidth = 200 })
            end
            local lineText = string.format("%s%s %s%s", stamp, name, body, edited)
            if badge ~= nil then
                lineText = body .. edited
            end
            --admins: right-click a player's name or line to warn or ban them
            --(not lines bridged in from Discord, which have no account here).
            local ShowLineMenu = function(element)
                if msg.source == "discord" then
                    return
                end
                local entries = EotwModeration.ChatLineMenu(msg.userid, msg.name)
                if #entries == 0 then
                    return
                end
                element.popup = gui.ContextMenu{
                    width = 260,
                    entries = entries,
                    click = function() element.popup = nil end,
                }
            end
            --a reply bridged in from Discord: who it answers, and a quote of
            --what they said, on a small line above it.
            local replyLabel = nil
            local replyTo = msg.replyTo
            if type(replyTo) == "table" and type(replyTo.name) == "string" then
                local quote = ""
                if type(replyTo.text) == "string" and replyTo.text ~= "" then
                    quote = ": " .. (ChatMd.Render(replyTo.text))
                end
                replyLabel = gui.Label{
                    text = string.format("<color=#ffffff80><size=85%%>%s%s</size></color>",
                        T("eotw.chat.reply_to", { name = "<b>" .. ChatPlain(replyTo.name) .. "</b>" }), quote),
                    fontSize = 16,
                    color = Styles.textColor,
                    width = "100%-12",
                    height = "auto",
                    halign = "left",
                    lmargin = 12,
                    textWrap = false,
                    textOverflow = "ellipsis",
                }
            end
            --a badge or a reply line stacks rows in a panel; else the line stands alone.
            local stacked = badge ~= nil or replyLabel ~= nil
            local line = gui.Label{
                text = lineText,
                fontSize = 16,
                color = Styles.textColor,
                width = cond(stacked, "100%", "96%"),
                height = "auto",
                halign = "left",
                vmargin = cond(stacked, 0, 2),
                --pressing a link opens it. Approved sites open at once; for
                --any other the engine asks the player first.
                links = #urls > 0,
                press = function(element)
                    local url = urls[tonumber(element.linkHovered or "")]
                    if url == nil then
                        return
                    end
                    if string.find(url, "^www%.") then
                        url = "https://" .. url
                    end
                    dmhub.OpenURL(url)
                end,
                rightClick = ShowLineMenu,
            }
            if stacked then
                local rows = {}
                if replyLabel ~= nil then
                    rows[#rows+1] = replyLabel
                end
                if badge ~= nil then
                    rows[#rows+1] = gui.Panel{
                        width = "100%",
                        height = "auto",
                        flow = "horizontal",
                        bmargin = 1,
                        gui.Label{
                            text = string.format("%s<b>%s</b>", stamp, ChatPlain(msg.name or "?")),
                            fontSize = 16,
                            color = Styles.textColor,
                            width = "auto",
                            height = "auto",
                            valign = "center",
                            textWrap = false,
                            rmargin = 6,
                            rightClick = ShowLineMenu,
                        },
                        badge,
                    }
                end
                rows[#rows+1] = line
                children[#children+1] = gui.Panel{
                    width = "96%",
                    height = "auto",
                    halign = "left",
                    flow = "vertical",
                    vmargin = cond(badge ~= nil, 3, 2),
                    children = rows,
                }
            else
                children[#children+1] = line
            end
        end
        chatMessagesPanel.children = children
        if m_chatStickBottom then
            --set again once layout has measured the new children. Laying
            --them out reports scrolls of its own (from the top), which are
            --not the player's: they are ignored for a moment.
            Rail.chatSettleUntil = dmhub.Time() + 0.5
            chatMessagesPanel.vscrollPosition = 0
            chatMessagesPanel:ScheduleEvent("moveToBottom", 0.05)
            chatMessagesPanel:ScheduleEvent("moveToBottom", 0.3)
        end
    end

    local RefreshStatus = function()
        if statusLabel == nil or not statusLabel.valid then
            return
        end
        if m_conn == nil then
            statusLabel.text = T("eotw.status.engine_update")
            return
        end
        local status = m_conn.status
        if status == "connected" then
            statusLabel.text = ""
        elseif status == "closed" then
            statusLabel.text = T("eotw.status.disconnected")
        else
            statusLabel.text = T("eotw.status.connecting")
        end
    end

    local RefreshAll = function()
        RefreshGames()
        RefreshPresence()
        RefreshChat()
        RefreshStatus()
    end

    OpenGameView = function(gameid)
        m_viewGameid = gameid
        m_knownHeroCards = nil
        RefreshGames()
        RefreshChat()
    end

    CloseGameView = function()
        m_viewGameid = nil
        m_chatTab = "town"
        m_knownHeroCards = nil
        RefreshGames()
        RefreshChat()
    end

    -- add-hero picker -------------------------------------------------
    --Fills one of our (up to 4) slots with a hero: either one of the
    --local titlescreen heroes, or a pregen from the weekly module.

    --onPick/picked (optional): hand the choice to onPick instead of claiming
    --it in the party, offering none of the heroes in picked (a newcomer
    --choosing what to bring to a party under way).
    ShowAddHeroDialog = function(gameid, onPick, picked)
        if m_conn == nil or resultPanel == nil or not resultPanel.valid then
            return
        end
        if m_modalDialog ~= nil and m_modalDialog.valid then
            return
        end
        local record = GetGameRecord(gameid)
        if record == nil then
            return
        end

        --assigned below, before any of its click handlers can fire.
        ---@type Panel
        local dlg = nil

        --ids we have already claimed, so the lists offer each hero once.
        local claimed = {}
        for _,h in ipairs(MyHeroesCopy(record)) do
            claimed[h.id] = true
        end
        for _,h in ipairs(picked or {}) do
            claimed[h.id] = true
        end

        local AddHero = function(spec)
            if onPick ~= nil then
                if dlg ~= nil and dlg.valid then
                    dlg:DestroySelf()
                end
                onPick(spec)
                return
            end
            local freshRecord = GetGameRecord(gameid)
            if freshRecord == nil then
                return
            end
            local heroes = MyHeroesCopy(freshRecord)
            if #heroes >= 4 then
                return
            end
            heroes[#heroes+1] = spec
            SetHeroes(gameid, heroes)
            if dlg ~= nil and dlg.valid then
                dlg:DestroySelf()
            end
        end

        local SectionTitle = function(text)
            return gui.Label{
                text = text,
                fontSize = 24,
                bold = true,
                color = Styles.textColor,
                width = "94%",
                height = "auto",
                halign = "center",
                vmargin = 8,
            }
        end

        --One selectable hero card in the grid: the shared card body with a
        --click that claims the hero. spec carries the display copies that
        --ride to the server in set-heroes; tok drives the portrait art.
        local PickerCard = function(spec, tok, noteText)
            local chipText = nil
            if spec.kind == "pregen" then
                chipText = T("eotw.party.card_pregen_chip")
            end
            return MakeCardPanel{
                tok = tok,
                name = spec.name,
                details = FormatHeroDetails(spec.level, spec.ancestry, spec.className),
                noteText = noteText,
                chipText = chipText,
                click = function()
                    audio.FireSoundEvent("Mouse.Click")
                    AddHero(spec)
                end,
            }
        end

        --a wrapping grid holding one section's cards.
        local CardGrid = function(cards)
            return gui.Panel{
                width = "98%",
                height = "auto",
                halign = "center",
                flow = "horizontal",
                wrap = true,
                children = cards,
            }
        end

        local rows = {}

        --the heroes of our town roster (EotwRoster): every living hero not
        --already in this party or away with another one. The city checks
        --the same rules when the party changes.
        rows[#rows+1] = SectionTitle(T("eotw.add_hero.your_heroes"))
        local away = EotwRoster.AwayHeroes()
        local active = {}
        for _,hero in ipairs(EotwRoster.ActiveHeroes()) do
            active[hero.heroid] = true
        end
        local heroes = {}
        local dyingNames = {}
        for _,hero in ipairs(EotwRoster.GetHeroes() or {}) do
            if not claimed[hero.heroid] and away[hero.heroid] == nil then
                --a dying hero must rest at the Blue Fish Inn first (the city
                --refuses the claim too).
                if EotwRoster.IsDying(hero.heroid) then
                    dyingNames[#dyingNames+1] = (hero.summary or {}).name or T("eotw.add_hero.dying_fallback_name")
                else
                    heroes[#heroes+1] = hero
                end
            end
        end
        --active heroes first: they are the ones adventuring in town.
        table.sort(heroes, function(x, y)
            if (active[x.heroid] == true) ~= (active[y.heroid] == true) then
                return active[x.heroid] == true
            end
            return (x.summary.name or "") < (y.summary.name or "")
        end)
        local myCards = {}
        for _,hero in ipairs(heroes) do
            local spec, tok = RosterHeroSpec(hero)
            local noteText = nil
            local completedKey = record.encounter ~= "" and record.encounter or ENCOUNTER_MAP_NAME
            if record.challenge == true and record.deadly == true then
                completedKey = EncounterOfTheWeek.DeadlyKey(completedKey)
            elseif record.challenge == true then
                completedKey = EncounterOfTheWeek.ChallengeKey(completedKey)
            end
            if EotwRoster.HasCompleted(hero, completedKey) then
                noteText = T("eotw.party.card_already_completed")
            end
            myCards[#myCards+1] = PickerCard(spec, tok, noteText)
        end
        if #myCards == 0 then
            rows[#rows+1] = EmptyNote(T("eotw.add_hero.none_free"))
        else
            rows[#rows+1] = CardGrid(myCards)
        end
        if #dyingNames > 0 then
            rows[#rows+1] = EmptyNote(TP("eotw.add_hero.dying", #dyingNames, { names = table.concat(dyingNames, ", ") }))
        end

        dlg = gui.Panel{
            floating = true,
            width = 1040,
            height = 740,
            halign = "center",
            valign = "center",
            bgimage = "panels/square.png",
            bgcolor = "#111111ff",
            borderWidth = 2,
            borderColor = Styles.textColor,
            flow = "vertical",
            styles = { Styles.Default },

            captureEscape = true,
            --above the town's own escape (see the screen below).
            escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
            escape = function(element)
                element:DestroySelf()
            end,

            gui.Label{
                text = T("eotw.add_hero.title"),
                fontSize = 32,
                bold = true,
                color = Styles.textColor,
                width = "auto",
                height = "auto",
                halign = "center",
                vmargin = 12,
            },

            gui.Panel{
                width = "94%",
                height = "100%-140",
                halign = "center",
                flow = "vertical",
                vscroll = true,
                rpad = 12,
                borderBox = true,
                children = rows,
            },

            gui.Button{
                text = T("eotw.add_hero.cancel_button"),
                fontSize = 20,
                width = 160,
                height = 44,
                halign = "center",
                valign = "bottom",
                vmargin = 12,
                click = function()
                    dlg:DestroySelf()
                end,
            },
        }

        m_modalDialog = dlg
        resultPanel:AddChild(dlg)
    end

    -- create-game dialog ----------------------------------------------
    --The two-layer create flow: reserve with the lobby (one hosted game per
    --user, arbitrated server-side), create the real DMHub game through the
    --engine, then confirm the gameid so the lobby publishes the roster
    --record, and claim the host's first hero slot.

    --explicitPart: encounterKey names the part to play. Otherwise a series'
    --key opens on the next part this account has to play (NextPartKey).
    --difficulty (the Forge's board): "normal", "challenge" or "deadly",
    --chosen on the board, so the dialog offers no difficulty slider.
    --board: "practice" from the Proving Pits, so a scheduled series opens on
    --one of its Pits parts; default the board encounterKey is played from.
    ShowCreateDialog = function(encounterKey, explicitPart, difficulty, board)
        if m_conn == nil or resultPanel == nil or not resultPanel.valid then
            return
        end
        if m_modalDialog ~= nil and m_modalDialog.valid then
            return
        end
        if encounterKey == nil or encounterKey == "" then
            return
        end

        --A series sets out for one of its parts. The part chips below re-open
        --this dialog on the part clicked; a locked part cannot be chosen.
        local seriesEntry = EncounterOfTheWeek.GetEncounter(encounterKey)
        local seriesParts = seriesEntry ~= nil and seriesEntry.parts or nil
        local seriesKey = EncounterOfTheWeek.SplitPartKey(encounterKey)
        if seriesParts ~= nil and not explicitPart then
            encounterKey = EncounterOfTheWeek.NextPartKey(encounterKey, board)
        end
        local partUnlocked, partLockedWhy = EncounterOfTheWeek.PartUnlocked(encounterKey)

        --Who the party plays with: "solo" (no one else joins or is invited),
        --"friends" (private, invites) or "public". Watchers and a public
        --party's tag ("beginners" / "experienced") are separate choices.
        local m_playing = "solo"
        local m_observers = false
        --"text" or "voice" (Discord), offered to players with voice access
        --for a party others join (not solo).
        local voiceOffered = PartyChoice.CanOfferVoice()
        local m_communication = "text"
        ---@type string|nil
        local m_partyTag = nil
        --The difficulty slider (Casual, Normal, Challenging, Deadly): shown
        --unless the board already chose the difficulty. Casual and Normal are
        --always open, Challenging once this account has won the normal mode
        --(a Casual win counts), Deadly once it has won the challenge.
        local sliderShown = difficulty == nil
        local challengeOffered = sliderShown and EncounterOfTheWeek.ChallengeUnlocked(encounterKey)
        local deadlyOffered = challengeOffered and EncounterOfTheWeek.DeadlyUnlocked(encounterKey)
        local m_casual = false
        local m_challenge = difficulty == "challenge" or difficulty == "deadly"
        local challengeAllowed = challengeOffered or difficulty ~= nil
        local m_deadly = difficulty == "deadly"
        local deadlyAllowed = deadlyOffered or difficulty == "deadly"
        local m_busy = false
        ---@type Input
        local nameInput = nil
        local dialogStatusLabel = nil
        --assigned below, before any of its click handlers can fire.
        ---@type Panel
        local dlg = nil

        --The party sets out for one encounter, chosen where it was formed:
        --the Encounter of the Week (or a past one) at the Gate, a Proving Pits
        --encounter in the Proving Pits. It rides the party record as its
        --encounter KEY (the town keys who has already won an encounter by it).
        local m_encounter = encounterKey
        local practice = EncounterOfTheWeek.IsDangerRoomEncounter(m_encounter)
        local credit = EncounterOfTheWeek.EncounterCredit(m_encounter)
        local backstory = EncounterOfTheWeek.GetTownGateText(m_encounter)
        --the siege is its fight alone: no story to tell.
        if EncounterOfTheWeek.IsSiegeEncounter(m_encounter) then
            backstory = nil
        end

        --default the game name to the creator's name ("David's Party"),
        --prefilled so it can be edited or cleared.
        local defaultName = T("eotw.create.default_name")
        local myName = dmhub.GetDisplayName(dmhub.loginUserid)
        if myName ~= nil and myName ~= "" then
            defaultName = T("eotw.create.default_name_player", { player = myName })
        end

        local SetDialogStatus = function(message, isError)
            if dialogStatusLabel ~= nil and dialogStatusLabel.valid then
                dialogStatusLabel.text = message or ""
                dialogStatusLabel.selfStyle.color = cond(isError, "#ff8888", Styles.textColor)
            end
        end

        local DoCreate = function()
            if m_busy or m_conn == nil then
                return
            end
            if not partUnlocked then
                SetDialogStatus(partLockedWhy or T("eotw.create.part_locked"), true)
                return
            end
            local name = (nameInput.text or ""):match("^%s*(.-)%s*$")
            if name == "" then
                name = defaultName
            end
            m_busy = true
            SetDialogStatus(T("eotw.create.reserving"))

            --public stays for servers that predate `playing`.
            local isPublic = m_playing == "public"
            local partyTag = cond(isPublic, m_partyTag, nil)
            local communication = cond(voiceOffered and m_playing ~= "solo", m_communication, "text")
            m_conn:Request{
                action = "create-game",
                args = {
                    name = name,
                    public = isPublic,
                    playing = m_playing,
                    observers = m_observers,
                    partyTag = partyTag,
                    communication = communication,
                    encounter = m_encounter,
                    challenge = m_challenge and challengeAllowed,
                    deadly = m_deadly and deadlyAllowed,
                    casual = m_casual and sliderShown,
                },
                success = function()
                    --sent once the game exists, so it carries the party's
                    --runid like the join and launch events.
                    local createEvent = {
                        encounter = m_encounter,
                        board = EncounterOfTheWeek.AnalyticsBoard(m_encounter),
                        public = isPublic,
                        playing = m_playing,
                        observers = m_observers,
                        partyTag = partyTag,
                        communication = communication,
                        challenge = m_challenge and challengeAllowed,
                        deadly = m_deadly and deadlyAllowed,
                        casual = m_casual and sliderShown,
                    }
                    SetDialogStatus(T("eotw.create.creating"))
                    --one EotW game per account: capture the current slot
                    --value now -- creating the new game overwrites it --
                    --and destroy that game once the new one exists.
                    local prev = EotwSlotGameid()
                    lobby:CreateGame{
                        description = name,
                        coverart = LOADING_SCREEN_ART,
                        startingModule = STARTING_MODULE,
                        backend = EotwRoster.GameBackend(),
                        accountSlot = "eotw",
                        --Every EotW game is directorless: the host's machine
                        --hosts, but the host plays as a player. Recorded on the
                        --game itself, so every client agrees and every entry
                        --(create, join, resume) is already in the mode -- no
                        --in-session switch and so no reload. Ignored by engine
                        --builds without the flag, which fall back to the
                        --in-game Director-UI filter.
                        directorless = true,
                        create = function(gameid)
                            createEvent.runid = gameid
                            EotwAnalytics.Track("eotw_party_create", createEvent)
                            MarkSlotGame(gameid, false)
                            if prev ~= nil and prev ~= gameid then
                                DestroyPreviousGame(prev, { abandon = true })
                            end
                            --Confirm even if the dialog was closed meanwhile:
                            --the engine game now exists, and only a confirm
                            --gets it listed (otherwise the reservation just
                            --expires and the game sits unlisted).
                            if m_conn == nil then
                                return
                            end
                            m_conn:Request{
                                action = "confirm-game",
                                args = { gameid = gameid },
                                success = function()
                                    if m_conn ~= nil then
                                        m_conn:Request{
                                            action = "join-game",
                                            args = { gameid = gameid },
                                            success = function()
                                                ClaimActiveHeroes(gameid, prev)
                                                --straight into the new game's
                                                --lobby view to pick heroes.
                                                if OpenGameView ~= nil then
                                                    OpenGameView(gameid)
                                                end
                                            end,
                                            error = ShowGamesError,
                                        }
                                    end
                                    if dlg ~= nil and dlg.valid then
                                        dlg:DestroySelf()
                                    end
                                end,
                                error = function(message)
                                    m_busy = false
                                    SetDialogStatus(T("eotw.create.list_failed", { message = tostring(message) }), true)
                                end,
                            }
                        end,
                        error = function(message)
                            m_busy = false
                            if message == nil or message == "" then
                                message = T("eotw.create.create_failed")
                            end
                            SetDialogStatus(message, true)
                        end,
                    }
                end,
                error = function(message)
                    m_busy = false
                    SetDialogStatus(message, true)
                end,
            }
        end

        --The town's dialog look (as EotwTownHall's dialogs): an opaque dark
        --panel with a bronze border, gold section headings, cream text, and
        --choice cards that select like the series part chips.
        local TEXT = "#efe4cc"
        local CREAM = "#f6ead0"
        local DIM = "#b8ad96"
        local GOLD = "#d9b56a"
        local RULE = "#e6dcc622"
        local DIALOG_WIDTH = 640
        local BODY_WIDTH = 600
        --shorter in the Proving Pits, whose practice note makes the dialog tall.
        local BANNER_HEIGHT = cond(practice, 96, 140)
        local CARD_WIDTH = 193
        --the tag row's slot keeps its height when the row is hidden, so the
        --dialog does not change size as the Playing choice changes.
        local TAG_SLOT_HEIGHT = 84
        local createStyles = {
            {
                selectors = { "playCard" },
                bgcolor = "#ffffff0e",
                borderWidth = 1,
                borderColor = "#8f8a7f88",
                cornerRadius = 6,
            },
            {
                selectors = { "playCard", "hover" },
                borderColor = "#e6dcc6",
            },
            {
                selectors = { "playCard", "selected" },
                bgcolor = "#5a4a2acc",
                borderColor = CREAM,
            },
            {
                selectors = { "playIcon" },
                bgcolor = "#8f8a7f",
            },
            {
                selectors = { "playIcon", "parent:selected" },
                bgcolor = CREAM,
            },
            {
                selectors = { "tagChip" },
                bgcolor = "#ffffff0e",
                borderWidth = 1,
                borderColor = "#8f8a7f88",
                cornerRadius = 6,
            },
            {
                selectors = { "tagChip", "hover" },
                borderColor = "#e6dcc6",
            },
            {
                selectors = { "tagChip", "selected" },
                bgcolor = "#5a4a2acc",
                borderColor = CREAM,
            },
            {
                selectors = { "tagChipIcon" },
                bgcolor = DIM,
            },
            {
                selectors = { "tagChipIcon", "parent:selected" },
                bgcolor = CREAM,
            },
            {
                selectors = { "optionRow" },
                bgcolor = "#00000000",
            },
            {
                selectors = { "optionRow", "hover" },
                bgcolor = "#ffffff0a",
            },
            {
                selectors = { "switchTrack" },
                bgcolor = "#0b0907",
                borderWidth = 1,
                borderColor = "#8f8a7f88",
                cornerRadius = 12,
            },
            {
                selectors = { "switchTrack", "on" },
                bgcolor = GOLD,
                borderColor = GOLD,
            },
            {
                selectors = { "switchTrack", "on", "danger" },
                bgcolor = "#e8743e",
                borderColor = "#e8743e",
            },
            {
                selectors = { "switchKnob" },
                bgcolor = "#8f8a7f",
            },
            {
                selectors = { "switchKnob", "parent:on" },
                bgcolor = "#14110d",
            },
        }

        --the banner: where the party forms (the Gate, the Proving Pits, the
        --Great Forge's siege), cropped to a strip.
        local bannerArt = GATE_ART
        if EncounterOfTheWeek.IsSiegeEncounter(m_encounter) then
            bannerArt = GREAT_FORGE_SCENES.siege.art
        elseif practice then
            bannerArt = DANGER_ART
        end
        local bannerHalf = (16 / 9) / (BODY_WIDTH / BANNER_HEIGHT) / 2

        --A gold heading over a group of controls (as the boards' ListSectionTitle).
        local SectionTitle = function(text)
            return gui.Label{
                text = string.upper(text),
                fontSize = 17,
                bold = true,
                color = GOLD,
                width = "auto",
                height = "auto",
                halign = "left",
            }
        end

        local Rule = function()
            return gui.Panel{ bgimage = "panels/square.png", bgcolor = RULE, width = BODY_WIDTH, height = 1 }
        end

        --The three "Playing" cards; RefreshChoices marks the chosen one.
        local playCards = {}
        local tagChips = {}
        local tagRow = nil
        local commChips = {}
        local commRow = nil
        local observersSwitch = nil
        --the difficulty slider's parts (DifficultySlider), restyled by RefreshChoices.
        local difficultyParts = nil
        local createButton = nil

        local RefreshChoices = function()
            for _,card in ipairs(playCards) do
                card:SetClass("selected", card.data.playing == m_playing)
            end
            for _,chip in ipairs(tagChips) do
                chip:SetClass("selected", chip.data.tag == m_partyTag)
            end
            if tagRow ~= nil then
                tagRow:SetClass("collapsed", m_playing ~= "public")
            end
            for _,chip in ipairs(commChips) do
                chip:SetClass("selected", chip.data.communication == m_communication)
            end
            if commRow ~= nil then
                commRow:SetClass("collapsed", m_playing == "solo")
            end
            if observersSwitch ~= nil then
                observersSwitch:FireEvent("setOn", m_observers)
            end
            if difficultyParts ~= nil then
                difficultyParts.Refresh()
            end
            if createButton ~= nil then
                createButton.text = cond(m_playing == "solo", T("eotw.create.begin_button"), T("eotw.create.create_button"))
            end
        end

        local PlayCard = function(playing, icon, title)
            return gui.Panel{
                classes = { "playCard" },
                bgimage = "panels/square.png",
                width = CARD_WIDTH,
                height = 92,
                flow = "vertical",
                data = { playing = playing },
                create = function(element)
                    playCards[#playCards+1] = element
                end,
                click = function(element)
                    m_playing = playing
                    RefreshChoices()
                end,
                gui.Panel{
                    classes = { "playIcon" },
                    bgimage = icon,
                    width = 32,
                    height = 32,
                    halign = "center",
                    tmargin = 14,
                    interactable = false,
                },
                gui.Label{
                    text = title,
                    fontSize = 19,
                    bold = true,
                    color = TEXT,
                    width = CARD_WIDTH - 12,
                    height = "auto",
                    halign = "center",
                    textAlignment = "center",
                    tmargin = 8,
                    interactable = false,
                },
            }
        end

        local TagChip = function(tag, icon, text)
            return gui.Panel{
                classes = { "tagChip" },
                bgimage = "panels/square.png",
                width = "auto",
                height = 38,
                hpad = 14,
                borderBox = true,
                flow = "horizontal",
                rmargin = 10,
                data = { tag = tag },
                create = function(element)
                    tagChips[#tagChips+1] = element
                end,
                --a second click on the chosen tag clears it: a tag is optional.
                click = function(element)
                    if m_partyTag == tag then
                        m_partyTag = nil
                    else
                        m_partyTag = tag
                    end
                    RefreshChoices()
                end,
                gui.Panel{
                    classes = { "tagChipIcon" },
                    bgimage = icon,
                    width = 16,
                    height = 16,
                    valign = "center",
                    rmargin = 8,
                    interactable = false,
                },
                gui.Label{
                    text = text,
                    fontSize = 17,
                    color = TEXT,
                    width = "auto",
                    height = "auto",
                    valign = "center",
                    interactable = false,
                },
            }
        end

        --A Communication choice: one of two, so a click always selects.
        local CommChip = function(communication, icon, text)
            return gui.Panel{
                classes = { "tagChip" },
                bgimage = "panels/square.png",
                width = "auto",
                height = 38,
                hpad = 14,
                borderBox = true,
                flow = "horizontal",
                rmargin = 10,
                data = { communication = communication },
                create = function(element)
                    commChips[#commChips+1] = element
                end,
                click = function(element)
                    m_communication = communication
                    RefreshChoices()
                end,
                gui.Panel{
                    classes = { "tagChipIcon" },
                    bgimage = icon,
                    width = 16,
                    height = 16,
                    valign = "center",
                    rmargin = 8,
                    interactable = false,
                },
                gui.Label{
                    text = text,
                    fontSize = 17,
                    color = TEXT,
                    width = "auto",
                    height = "auto",
                    valign = "center",
                    interactable = false,
                },
            }
        end

        --A whole-row switch: icon, label, and an on/off track on the right.
        --Click the row to flip it, or drag the knob across (it lands on
        --whichever side is nearer; args.set receives true/false). onCreate
        --receives the track: fire "setOn" on it with the current value.
        local SWITCH_OFF_X = 4
        local SWITCH_ON_X = 24
        local SWITCH_KNOB_Y = 4
        local SwitchRow = function(args)
            --set when a knob drag starts, so a click the drag ends in is not
            --also read as a flip; cleared by the next press.
            local dragged = false
            local knob = gui.Panel{
                classes = { "switchKnob" },
                bgimage = "panels/square.png",
                floating = true,
                x = SWITCH_OFF_X,
                y = SWITCH_KNOB_Y,
                width = 16,
                height = 16,
                cornerRadius = 8,
                draggable = true,
                dragInPlace = true,
                dragThreshold = 2,
                swallowPress = true,
                --dragBounds counts y upward (the reverse of y), as gui.Slider's does.
                dragBounds = { x1 = SWITCH_OFF_X, y1 = -SWITCH_KNOB_Y, x2 = SWITCH_ON_X, y2 = -SWITCH_KNOB_Y },
                press = function(element)
                    dragged = false
                end,
                beginDrag = function(element)
                    dragged = true
                end,
                drag = function(element)
                    local on = element.xdrag >= (SWITCH_OFF_X + SWITCH_ON_X) / 2
                    element.x = cond(on, SWITCH_ON_X, SWITCH_OFF_X)
                    args.set(on)
                end,
            }
            return gui.Panel{
                classes = { "optionRow", cond(args.hidden, "collapsed", nil) },
                bgimage = "panels/square.png",
                width = BODY_WIDTH,
                height = 50,
                flow = "horizontal",
                borderWidth = 0,
                linger = args.tooltip ~= nil and gui.Tooltip(args.tooltip) or nil,
                press = function(element)
                    dragged = false
                end,
                click = function(element)
                    if dragged then
                        dragged = false
                        return
                    end
                    args.click(element)
                end,
                gui.Panel{
                    bgimage = args.icon,
                    bgcolor = args.iconColor,
                    width = 22,
                    height = 22,
                    valign = "center",
                    lmargin = 6,
                    rmargin = 12,
                    interactable = false,
                },
                gui.Label{
                    text = args.text,
                    fontSize = 19,
                    color = TEXT,
                    width = BODY_WIDTH - 120,
                    height = "auto",
                    valign = "center",
                    interactable = false,
                },
                gui.Panel{
                    classes = { "switchTrack", cond(args.danger, "danger", nil) },
                    bgimage = "panels/square.png",
                    width = 44,
                    height = 24,
                    valign = "center",
                    halign = "right",
                    rmargin = 6,
                    --clicks pass through to the row; only the knob takes them.
                    interactable = false,
                    create = args.onCreate,
                    setOn = function(element, on)
                        element:SetClass("on", on == true)
                        if not knob.dragging then
                            knob.x = cond(on == true, SWITCH_ON_X, SWITCH_OFF_X)
                        end
                    end,
                    knob,
                },
            }
        end

        --The difficulty slider: the Allow Observers switch made four notches
        --wide (Casual, Normal, Challenging, Deadly). The track takes the chosen
        --level's colour, the chosen level is named under it, and Casual and
        --Deadly add a line about themselves there. Challenging shows a lock
        --until the normal mode is won, Deadly until the challenge is. Click a
        --notch to pick it, or drag the knob.
        local DIFFICULTY_LEVELS = 4
        local DIFFICULTY_NORMAL = 2
        local DIFFICULTY_COLORS = { EncounterOfTheWeek.CASUAL_COLOR, GOLD, "#ff6a1a", "#b3121b" }
        --the name under the track: deep red is too dark to read as text.
        local DIFFICULTY_TEXT_COLORS = { EncounterOfTheWeek.CASUAL_TEXT_COLOR, GOLD, "#ff6a1a", "#e8424a" }
        local DIFFICULTY_TRACK_WIDTH = 150
        local DIFFICULTY_KNOB = 16
        --the knob's left edge at each notch: 4px in from either end.
        local DifficultyKnobX = function(i)
            return 4 + (i - 1) * (DIFFICULTY_TRACK_WIDTH - 8 - DIFFICULTY_KNOB) / (DIFFICULTY_LEVELS - 1)
        end
        local DifficultyLevel = function()
            if m_deadly then
                return 4
            elseif m_challenge then
                return 3
            elseif m_casual then
                return 1
            end
            return DIFFICULTY_NORMAL
        end
        local DifficultySlider = function()
            local names = { T("eotw.create.difficulty_casual"), T("eotw.create.difficulty_normal"), T("eotw.create.difficulty_challenging"), T("eotw.create.difficulty_deadly") }
            --each locked level's tooltip; nil = open.
            local lockedWhy = {
                [3] = cond(challengeOffered, nil, T("eotw.create.challenge_locked")),
                [4] = cond(deadlyOffered, nil, T("eotw.create.deadly_locked")),
            }
            --the knob cannot be dragged onto a locked level (they lock in order).
            local maxLevel = cond(deadlyOffered, 4, cond(challengeOffered, 3, 2))
            local notches = {}
            local zones = {}
            --set below, once the panels it restyles exist.
            ---@type fun(level: integer)
            local paint
            --the level whose notch is nearest a knob x.
            local NearestLevel = function(x)
                local step = DifficultyKnobX(2) - DifficultyKnobX(1)
                local level = math.floor((x - DifficultyKnobX(1)) / step + 0.5) + 1
                return math.max(1, math.min(maxLevel, level))
            end
            local SetLevel = function(level)
                m_casual = level == 1
                m_challenge = level >= 3
                m_deadly = level == 4
                RefreshChoices()
            end
            for i = 1, DIFFICULTY_LEVELS do
                local locked = lockedWhy[i] ~= nil
                local size = cond(locked, 14, 8)
                notches[i] = gui.Panel{
                    floating = true,
                    bgimage = cond(locked, "phosphor/lock-simple-fill.png", "panels/square.png"),
                    bgcolor = cond(locked, "#14110d", "#14110dcc"),
                    width = size,
                    height = size,
                    cornerRadius = cond(locked, 0, size / 2),
                    x = DifficultyKnobX(i) + (DIFFICULTY_KNOB - size) / 2,
                    y = 12 - size / 2,
                    interactable = false,
                }
                --click anywhere in a notch's share of the track to pick it.
                zones[i] = gui.Panel{
                    floating = true,
                    bgimage = "panels/square.png",
                    bgcolor = "#00000000",
                    x = (i - 1) * DIFFICULTY_TRACK_WIDTH / DIFFICULTY_LEVELS,
                    y = 0,
                    width = DIFFICULTY_TRACK_WIDTH / DIFFICULTY_LEVELS,
                    height = 24,
                    linger = locked and gui.Tooltip(lockedWhy[i]) or nil,
                    click = function(element)
                        if locked then
                            return
                        end
                        SetLevel(i)
                    end,
                }
            end
            --drawn over the click zones, so pressing the knob drags it; it
            --follows the mouse and lands on the nearest notch when let go.
            local knob = gui.Panel{
                floating = true,
                bgimage = "panels/square.png",
                bgcolor = "#14110d",
                width = DIFFICULTY_KNOB,
                height = DIFFICULTY_KNOB,
                cornerRadius = DIFFICULTY_KNOB / 2,
                x = DifficultyKnobX(DIFFICULTY_NORMAL),
                y = 12 - DIFFICULTY_KNOB / 2,
                draggable = true,
                dragInPlace = true,
                dragThreshold = 2,
                swallowPress = true,
                --dragBounds counts y upward (the reverse of y), as gui.Slider's does.
                dragBounds = { x1 = DifficultyKnobX(1), y1 = DIFFICULTY_KNOB / 2 - 12, x2 = DifficultyKnobX(maxLevel), y2 = DIFFICULTY_KNOB / 2 - 12 },
                dragging = function(element)
                    --colour the track for the notch the knob is over.
                    paint(NearestLevel(element.xdrag))
                end,
                drag = function(element)
                    local level = NearestLevel(element.xdrag)
                    element.x = DifficultyKnobX(level)
                    SetLevel(level)
                end,
            }
            local track = gui.Panel{
                bgimage = "panels/square.png",
                bgcolor = GOLD,
                borderWidth = 1,
                borderColor = GOLD,
                cornerRadius = 12,
                width = DIFFICULTY_TRACK_WIDTH,
                height = 24,
                valign = "center",
                halign = "right",
                rmargin = 6,
                interactable = false,
                notches[1],
                notches[2],
                notches[3],
                notches[4],
                zones[1],
                zones[2],
                zones[3],
                zones[4],
                knob,
            }
            local skull = gui.Panel{
                bgimage = "phosphor/skull-fill.png",
                bgcolor = GOLD,
                width = 22,
                height = 22,
                valign = "center",
                lmargin = 6,
                rmargin = 12,
                interactable = false,
            }
            local nameLabel = gui.Label{
                text = names[DIFFICULTY_NORMAL],
                fontSize = 17,
                bold = true,
                color = GOLD,
                width = "100%",
                height = "auto",
                interactable = false,
            }
            --always laid out, shown only for Casual and Deadly (each with its
            --own line), so the dialog keeps its height when the level changes.
            local descriptions = { [1] = T("eotw.create.casual_description"), [4] = T("eotw.create.deadly_description") }
            local deadlyLabel = gui.Label{
                text = T("eotw.create.deadly_description"),
                fontSize = 15,
                color = TEXT,
                width = "100%",
                height = "auto",
                tmargin = 2,
                opacity = 0,
                interactable = false,
            }
            --show a level: the track, skull and name in its colour, and its
            --line if it has one. The knob is placed unless it is being dragged.
            paint = function(level)
                local color = DIFFICULTY_COLORS[level]
                track.selfStyle.bgcolor = color
                track.selfStyle.borderColor = color
                skull.selfStyle.bgcolor = color
                if not knob.dragging then
                    knob.x = DifficultyKnobX(level)
                end
                nameLabel.text = names[level]
                nameLabel.selfStyle.color = DIFFICULTY_TEXT_COLORS[level]
                if descriptions[level] ~= nil then
                    deadlyLabel.text = descriptions[level]
                end
                deadlyLabel.selfStyle.opacity = cond(descriptions[level] ~= nil, 1, 0)
            end
            local parts = {}
            parts.Refresh = function()
                paint(DifficultyLevel())
            end
            difficultyParts = parts
            return gui.Panel{
                classes = { cond(not sliderShown, "collapsed", nil) },
                width = BODY_WIDTH,
                height = "auto",
                flow = "vertical",
                gui.Panel{
                    width = BODY_WIDTH,
                    height = 50,
                    flow = "horizontal",
                    skull,
                    gui.Label{
                        text = T("eotw.create.difficulty_label"),
                        fontSize = 19,
                        color = TEXT,
                        width = BODY_WIDTH - 46 - DIFFICULTY_TRACK_WIDTH,
                        height = "auto",
                        valign = "center",
                        interactable = false,
                    },
                    track,
                },
                --under the label: the level's name, then Deadly's warning.
                gui.Panel{
                    width = BODY_WIDTH - 40,
                    height = "auto",
                    halign = "right",
                    flow = "vertical",
                    bmargin = 10,
                    nameLabel,
                    deadlyLabel,
                },
            }
        end

        dlg = gui.Panel{
            floating = true,
            width = DIALOG_WIDTH,
            height = "auto",
            halign = "center",
            valign = "center",
            bgimage = "panels/square.png",
            --opaque: near-opaque alphas still let the scene show through.
            bgcolor = "#14110dff",
            borderWidth = 2,
            borderColor = "#8c7a55",
            cornerRadius = 10,
            flow = "vertical",
            pad = 20,
            borderBox = true,
            styles = { Styles.Default, createStyles },

            captureEscape = true,
            --above the town's own escape (see the screen below).
            escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
            escape = function(element)
                element:DestroySelf()
            end,

            --the banner: the location's art, with the title over it the way
            --the town's scenes title themselves.
            gui.Panel{
                width = BODY_WIDTH,
                height = BANNER_HEIGHT,
                halign = "center",
                bgimage = bannerArt,
                bgcolor = "#ffffff",
                cornerRadius = 8,
                imageRect = { x1 = 0, x2 = 1, y1 = 0.5 - bannerHalf, y2 = 0.5 + bannerHalf },
                --a shade so the title reads on any art.
                gui.Panel{
                    width = "100%",
                    height = "100%",
                    bgimage = "panels/square.png",
                    bgcolor = "#0e0b08a8",
                    borderWidth = 1,
                    borderColor = "#e6dcc644",
                    cornerRadius = 8,
                    flow = "vertical",
                    gui.Panel{
                        width = "auto",
                        height = "auto",
                        halign = "center",
                        valign = "center",
                        flow = "vertical",
                        gui.Label{
                            text = string.format("<cspace=0.25em>%s</cspace>", string.upper(T("eotw.create.title"))),
                            fontSize = 15,
                            bold = true,
                            color = "#e6dcc6",
                            width = "auto",
                            height = "auto",
                            halign = "center",
                        },
                        gui.Label{
                            text = EncounterOfTheWeek.EncounterTitle(m_encounter),
                            fontFace = "display",
                            fontSize = 40,
                            color = CREAM,
                            width = BODY_WIDTH - 40,
                            height = "auto",
                            halign = "center",
                            textAlignment = "center",
                        },
                    },
                },
            },

            gui.Label{
                classes = { cond(credit == nil, "collapsed", nil) },
                text = credit or "",
                fontSize = 15,
                color = DIM,
                width = BODY_WIDTH,
                height = "auto",
                halign = "center",
                textAlignment = "center",
                textWrap = true,
                tmargin = 8,
            },
            --the difficulty the board chose (the Forge's siege).
            gui.Label{
                classes = { cond(difficulty == nil, "collapsed", nil) },
                text = difficulty ~= nil and EotwDowntime.SiegeDifficultyName(difficulty) or "",
                fontSize = 22,
                bold = true,
                color = cond(difficulty == "normal", "#d9b56a", "#ff9a7a"),
                width = BODY_WIDTH,
                height = "auto",
                halign = "center",
                textAlignment = "center",
                vmargin = 2,
            },
            --a series: which part (won parts say so; locked ones cannot be picked).
            SeriesPartChips(seriesKey, seriesParts, m_encounter, function(partKey)
                if dlg ~= nil and dlg.valid then
                    dlg:DestroySelf()
                end
                m_modalDialog = nil
                ShowCreateDialog(partKey, true)
            end),
            gui.Panel{
                classes = { cond(backstory == nil, "collapsed", nil) },
                width = BODY_WIDTH,
                height = "auto",
                halign = "center",
                BackstoryLabel(backstory or "", BODY_WIDTH),
            },
            gui.Panel{
                classes = { cond(not practice, "collapsed", nil) },
                width = BODY_WIDTH,
                height = "auto",
                halign = "center",
                PracticeNote(BODY_WIDTH),
            },

            --the party's name.
            SectionTitle(T("eotw.create.name_label")),
            gui.Input{
                width = BODY_WIDTH,
                height = 40,
                borderBox = true,
                tmargin = 6,
                fontSize = 20,
                characterLimit = 80,
                placeholderText = T("eotw.create.name_placeholder"),
                create = function(element)
                    ---@cast element Input
                    nameInput = element
                    element.text = defaultName
                end,
            },

            --who the party plays with.
            gui.Panel{ width = 1, height = 14 },
            SectionTitle(T("eotw.create.playing_label")),
            gui.Panel{
                width = BODY_WIDTH,
                height = "auto",
                tmargin = 8,
                flow = "horizontal",
                PlayCard("solo", "phosphor/user-fill.png", T("eotw.create.playing_solo")),
                gui.Panel{ width = 10, height = 1 },
                PlayCard("friends", "phosphor/users-fill.png", T("eotw.create.playing_friends")),
                gui.Panel{ width = 10, height = 1 },
                PlayCard("public", "phosphor/flag-banner-fill.png", T("eotw.create.playing_public")),
            },

            --a public party's optional tag. The slot keeps its height when
            --the row inside it is collapsed.
            gui.Panel{
                width = BODY_WIDTH,
                height = TAG_SLOT_HEIGHT,
                flow = "vertical",
                gui.Panel{
                    classes = { "collapsed" },
                    width = BODY_WIDTH,
                    height = "auto",
                    flow = "vertical",
                    tmargin = 14,
                    create = function(element)
                        tagRow = element
                    end,
                    gui.Panel{
                        width = "auto",
                        height = "auto",
                        flow = "horizontal",
                        SectionTitle(T("eotw.create.tag_label")),
                        gui.Label{
                            text = T("eotw.create.tag_optional"),
                            fontSize = 15,
                            italics = true,
                            color = DIM,
                            width = "auto",
                            height = "auto",
                            valign = "center",
                            lmargin = 8,
                        },
                    },
                    gui.Panel{
                        width = BODY_WIDTH,
                        height = "auto",
                        tmargin = 6,
                        flow = "horizontal",
                        TagChip("beginners", "phosphor/plant-fill.png", T("eotw.create.tag_beginners")),
                        TagChip("experienced", "phosphor/sword-fill.png", T("eotw.create.tag_experienced")),
                    },
                },
            },

            --how the party talks: only for players with voice access, and
            --only for a party others join. Like the tag, its slot keeps its
            --height when the row inside is collapsed.
            gui.Panel{
                classes = { cond(not voiceOffered, "collapsed", nil) },
                width = BODY_WIDTH,
                height = TAG_SLOT_HEIGHT,
                flow = "vertical",
                gui.Panel{
                    classes = { "collapsed" },
                    width = BODY_WIDTH,
                    height = "auto",
                    flow = "vertical",
                    create = function(element)
                        commRow = element
                    end,
                    SectionTitle(T("eotw.create.communication_label")),
                    gui.Panel{
                        width = BODY_WIDTH,
                        height = "auto",
                        tmargin = 6,
                        flow = "horizontal",
                        CommChip("text", "phosphor/chat-circle-dots-fill.png", T("eotw.create.communication_text")),
                        CommChip("voice", "phosphor/microphone-fill.png", T("eotw.create.communication_voice")),
                    },
                },
            },

            --the switches.
            Rule(),
            SwitchRow{
                icon = "phosphor/eye-fill.png",
                iconColor = GOLD,
                text = T("eotw.create.observers_check"),
                onCreate = function(element)
                    observersSwitch = element
                end,
                click = function(element)
                    m_observers = not m_observers
                    RefreshChoices()
                end,
                set = function(on)
                    m_observers = on
                    RefreshChoices()
                end,
            },
            Rule(),
            --unless the board chose the difficulty (the Forge's siege).
            DifficultySlider(),
            gui.Panel{
                classes = { cond(not sliderShown, "collapsed", nil) },
                bgimage = "panels/square.png",
                bgcolor = RULE,
                width = BODY_WIDTH,
                height = 1,
            },

            gui.Label{
                text = "",
                fontSize = 18,
                color = Styles.textColor,
                width = BODY_WIDTH,
                height = "auto",
                minHeight = 24,
                halign = "center",
                textAlignment = "center",
                textWrap = true,
                vmargin = 8,
                create = function(element)
                    dialogStatusLabel = element
                    --pre-flight notice: one EotW game per account, so
                    --creating a new one destroys the current one.
                    if EotwSlotGameid() ~= nil then
                        element.text = T("eotw.create.replace_warning")
                        element.selfStyle.color = "#ffcc66"
                    end
                end,
            },

            gui.Panel{
                width = "auto",
                height = "auto",
                halign = "center",
                flow = "horizontal",
                gui.Button{
                    text = T("eotw.create.begin_button"),
                    fontSize = 22,
                    width = 180,
                    height = 46,
                    hmargin = 8,
                    create = function(element)
                        createButton = element
                        RefreshChoices()
                    end,
                    click = function(element)
                        DoCreate()
                    end,
                },
                gui.Button{
                    text = T("eotw.create.cancel_button"),
                    fontSize = 22,
                    width = 160,
                    height = 46,
                    hmargin = 8,
                    click = function(element)
                        dlg:DestroySelf()
                    end,
                },
            },
        }

        m_modalDialog = dlg
        resultPanel:AddChild(dlg)
    end

    --A modal over the town with the house frame, a title and a scrolling body.
    --Returns the dialog (already mounted) or nil when one is already up.
    local ModalDialog = function(args)
        if resultPanel == nil or not resultPanel.valid then
            return nil
        end
        if m_modalDialog ~= nil and m_modalDialog.valid then
            return nil
        end
        local dlg
        dlg = gui.Panel{
            floating = true,
            width = args.width or 860,
            height = "auto",
            halign = "center",
            valign = "center",
            bgimage = "panels/square.png",
            bgcolor = "#111111ff",
            borderWidth = 2,
            borderColor = Styles.textColor,
            flow = "vertical",
            pad = 16,
            borderBox = true,
            styles = { Styles.Default },

            captureEscape = true,
            escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
            escape = function(element)
                if args.escape ~= nil then
                    args.escape(element)
                else
                    element:DestroySelf()
                end
            end,

            gui.Label{
                text = args.title,
                fontSize = 32,
                bold = true,
                color = Styles.textColor,
                width = "auto",
                height = "auto",
                halign = "center",
                vmargin = 8,
            },
            gui.Panel{
                width = "100%",
                height = "auto",
                maxHeight = args.maxBodyHeight or 640,
                vscroll = true,
                flow = "vertical",
                rpad = 12,
                borderBox = true,
                vmargin = 8,
                children = args.children,
            },
            gui.Panel{
                width = "auto",
                height = "auto",
                halign = "center",
                flow = "horizontal",
                vmargin = 8,
                children = args.buttons or {
                    gui.Button{
                        text = T("eotw.dialog.close_button"),
                        fontSize = 20,
                        width = 140,
                        height = 42,
                        click = function(element)
                            dlg:DestroySelf()
                        end,
                    },
                },
            },
        }
        m_modalDialog = dlg
        resultPanel:AddChild(dlg)
        return dlg
    end

    --The Gate's All Encounters: every Encounter of the Week up to this week,
    --newest first, with its week and whether this account has defeated it.
    --Each is still playable (and still worth its Victory, once a hero).
    ShowAllEncountersDialog = function()
        local rows = {}
        local dlg = nil
        local scheduled = EncounterOfTheWeek.ScheduledEncounters()
        if #scheduled == 0 then
            rows[1] = EmptyNote(T("eotw.gate.week_not_posted"))
        end
        for _,s in ipairs(scheduled) do
            local key = s.key
            local credit = EncounterOfTheWeek.EncounterCredit(key)
            local backstory = EncounterOfTheWeek.GetTownGateText(key)
            local defeated = EncounterOfTheWeek.AccountDefeated(key)
            local weekLine = nil
            if s.week ~= nil then
                weekLine = T(cond(defeated, "eotw.all.week_defeated", "eotw.all.week"), { week = s.week })
            elseif defeated then
                weekLine = T("eotw.all.defeated")
            end
            rows[#rows+1] = gui.Panel{
                width = "100%",
                height = "auto",
                flow = "horizontal",
                bgimage = "panels/square.png",
                bgcolor = "#ffffff0e",
                cornerRadius = 8,
                pad = 12,
                borderBox = true,
                vmargin = 4,
                gui.Panel{
                    width = "100%-190",
                    height = "auto",
                    valign = "center",
                    flow = "vertical",
                    gui.Label{
                        classes = { cond(weekLine == nil, "collapsed", nil) },
                        text = string.format("<cspace=0.2em>%s</cspace>", string.upper(weekLine or "")),
                        fontSize = 13,
                        bold = true,
                        color = cond(defeated, "#9fc88a", "#b8ad96"),
                        width = "100%",
                        height = "auto",
                    },
                    gui.Label{
                        text = EncounterOfTheWeek.EncounterTitle(key),
                        fontSize = 24,
                        bold = true,
                        color = Styles.textColor,
                        width = "100%",
                        height = "auto",
                    },
                    gui.Label{
                        classes = { cond(credit == nil, "collapsed", nil) },
                        text = credit or "",
                        fontSize = 15,
                        color = "#b8ad96",
                        width = "100%",
                        height = "auto",
                    },
                    SeriesPartChips(key, (EncounterOfTheWeek.GetEncounter(key) or {}).parts),
                    gui.Label{
                        classes = { cond(backstory == nil, "collapsed", nil) },
                        text = backstory or "",
                        fontSize = 16,
                        italics = true,
                        color = "#efe4cc",
                        width = "100%",
                        height = "auto",
                        textWrap = true,
                        tmargin = 4,
                    },
                },
                gui.Button{
                    text = T("eotw.all.form_party_button"),
                    fontSize = 18,
                    width = 170,
                    height = 42,
                    halign = "right",
                    valign = "center",
                    click = function()
                        if dlg ~= nil and dlg.valid then
                            dlg:DestroySelf()
                        end
                        m_modalDialog = nil
                        ShowCreateDialog(key)
                    end,
                },
            }
        end
        dlg = ModalDialog{ title = T("eotw.all.title"), children = rows }
    end

    --A creator's view of what Proving Pits players said about their
    --encounters: the votes so far and every piece of feedback, newest first.
    ShowCreatorFeedbackDialog = function()
        local mine = MyEncounters()
        if #mine == 0 or m_conn == nil then
            return
        end
        local keys = {}
        local titles = {}
        --Withdraw acts on a whole module, so its button goes on the module's
        --first encounter only. A module with an encounter that is or was the
        --Encounter of the Week gets none: withdrawing it would break the Gate.
        local withdrawOn = {}
        local moduleNames = {}
        local scheduled = {}
        for _,entry in ipairs(mine) do
            keys[#keys+1] = entry.key
            titles[entry.key] = entry.title
            --a scheduled series' Pits parts are debriefed under their own keys.
            for _,partKey in ipairs(EncounterOfTheWeek.PitsOnlyPartKeys(entry)) do
                keys[#keys+1] = partKey
                titles[partKey] = (entry.title or "") .. " -- " .. (EncounterOfTheWeek.PartName(partKey) or "")
            end
            if not EncounterOfTheWeek.IsDangerRoomEncounter(entry.key) then
                scheduled[entry.moduleid] = true
            end
            if moduleNames[entry.moduleid] == nil then
                moduleNames[entry.moduleid] = entry.moduleName or entry.moduleid
                withdrawOn[entry.key] = entry.moduleid
            end
        end
        for key,moduleid in pairs(withdrawOn) do
            if scheduled[moduleid] then
                withdrawOn[key] = nil
            end
        end

        --An encounter's heading. Clicking the arrow or title folds the encounter's
        --feedback (entriesPanel) away, so a long list doesn't bury the encounters
        --below it. Carries the Withdraw button when the encounter has one: it asks
        --for a second click, then makes the module Private.
        local EncounterHeading = function(key, entriesPanel)
            local moduleid = withdrawOn[key]
            local collapsed = false
            --Points right when folded, down when open.
            local arrow = gui.ExpandoArrow{
                classes = { "expanded" },
                bgcolor = "#d9b56a",
                width = 8,
                height = 8,
                lmargin = 0,
                rmargin = 10,
                valign = "center",
                styles = {
                    {
                        selectors = { "parent:hover" },
                        bgcolor = "#f2dca0",
                    },
                },
            }
            --The Withdraw button sits beside this panel, not inside it, so
            --clicking the button never folds the feedback.
            local toggle = gui.Panel{
                --Leaves room for the 200-wide Withdraw button when there is one.
                width = cond(moduleid == nil, "100%", "100%-200"),
                height = "auto",
                flow = "horizontal",
                halign = "left",
                tmargin = 14,
                bmargin = 6,
                bgimage = "panels/square.png",
                bgcolor = "clear",
                press = function()
                    collapsed = not collapsed
                    entriesPanel:SetClass("collapsed", collapsed)
                    arrow:SetClass("expanded", not collapsed)
                end,
                arrow,
                --ListSectionTitle's look, narrowed by the arrow (8 wide + 10 margin).
                gui.Label{
                    text = string.upper(titles[key] or ""),
                    fontSize = 17,
                    bold = true,
                    color = "#d9b56a",
                    width = "100%-18",
                    height = "auto",
                    valign = "center",
                },
            }
            if moduleid == nil then
                return toggle
            end
            local moduleName = moduleNames[moduleid]
            return gui.Panel{
                width = "100%",
                height = "auto",
                flow = "horizontal",
                toggle,
                gui.Button{
                    text = T("eotw.feedback.withdraw_button"),
                    fontSize = 16,
                    width = 200,
                    height = 34,
                    halign = "right",
                    valign = "center",
                    tmargin = 8,
                    data = { confirming = false, busy = false },
                    linger = function(element)
                        gui.Tooltip(T("eotw.feedback.withdraw_tooltip", { module = moduleName }))(element)
                    end,
                    resetConfirm = function(element)
                        if element.data.busy then
                            return
                        end
                        element.data.confirming = false
                        element.text = T("eotw.feedback.withdraw_button")
                    end,
                    click = function(element)
                        if element.data.busy then
                            return
                        end
                        if not element.data.confirming then
                            element.data.confirming = true
                            element.text = T("eotw.feedback.withdraw_confirm")
                            element:ScheduleEvent("resetConfirm", 4)
                            return
                        end
                        element.data.busy = true
                        element.text = T("eotw.feedback.withdrawing")
                        EncounterOfTheWeek.WithdrawModule(moduleid, function(ok, message)
                            if mod.unloaded or not element.valid then
                                return
                            end
                            if not ok then
                                element.data.busy = false
                                element.data.confirming = false
                                element.text = T("eotw.feedback.withdraw_button")
                                gui.Tooltip(T("eotw.feedback.withdraw_failed", { message = tostring(message) }))(element)
                                return
                            end
                            --stays busy: the module is gone, nothing more to click.
                            element.text = T("eotw.feedback.withdrawn")
                            EncounterOfTheWeek.RefreshPool(function()
                                if not mod.unloaded and RefreshGames ~= nil then
                                    RefreshGames()
                                end
                            end)
                        end)
                    end,
                },
            }
        end

        local body = nil
        local dlg = ModalDialog{
            title = T("eotw.feedback.title"),
            children = {
                gui.Panel{
                    width = "100%",
                    height = "auto",
                    flow = "vertical",
                    create = function(element)
                        body = element
                    end,
                    EmptyNote(T("eotw.feedback.loading")),
                },
            },
        }
        if dlg == nil then
            return
        end
        m_conn:Request{
            action = "danger-feedback-for",
            args = { encounters = keys },
            success = function(result)
                if body == nil or not body.valid then
                    return
                end
                local rows = {}
                for _,key in ipairs(keys) do
                    local stats = (result.stats or {})[key]
                    local entries = {}
                    entries[#entries+1] = gui.Label{
                        text = cond(stats == nil, T("eotw.feedback.not_tried"),
                            TP("eotw.feedback.stats", stats ~= nil and stats.plays or 0, { up = stats ~= nil and stats.up or 0,
                                down = stats ~= nil and stats.down or 0 })),
                        fontSize = 16,
                        color = "#e6dcc6",
                        width = "100%",
                        height = "auto",
                    }
                    for _,f in ipairs(result.feedback or {}) do
                        if f.encounter == key then
                            local vote = cond((f.vote or 0) > 0, T("eotw.feedback.vote_up"), cond((f.vote or 0) < 0, T("eotw.feedback.vote_down"), T("eotw.feedback.no_vote")))
                            entries[#entries+1] = gui.Label{
                                text = (f.feedback ~= nil and f.feedback ~= "") and T("eotw.feedback.entry", { player = f.name or "?", vote = vote, feedback = tostring(f.feedback) })
                                    or T("eotw.feedback.entry_no_text", { player = f.name or "?", vote = vote }),
                                fontSize = 16,
                                color = Styles.textColor,
                                width = "100%",
                                height = "auto",
                                textWrap = true,
                                vmargin = 3,
                            }
                        end
                    end
                    local entriesPanel = gui.Panel{
                        width = "100%",
                        height = "auto",
                        flow = "vertical",
                        children = entries,
                    }
                    rows[#rows+1] = EncounterHeading(key, entriesPanel)
                    rows[#rows+1] = entriesPanel
                end
                body.children = rows
            end,
            error = function(message)
                if body ~= nil and body.valid then
                    body.children = { EmptyNote(T("eotw.feedback.load_failed", { message = tostring(message) })) }
                end
            end,
        }
    end

    --The Proving Pits' votes so far, for the board.
    local FetchDangerStats = function()
        if m_conn == nil or not m_conn.connected then
            return
        end
        m_conn:Request{
            action = "danger-stats",
            success = function(result)
                if mod.unloaded then
                    return
                end
                m_dangerStats = result.stats or {}
                RefreshGames()
            end,
            error = function(message)
                printf("EotW: could not read the Proving Pits' votes: %s", tostring(message))
            end,
        }
    end

    --- the Proving Pits debrief -------------------------------------------
    --After a Proving Pits game the game side leaves eotw:pendingDebrief; back
    --in town the player is asked to vote and give the creator feedback.
    --Sending or skipping clears it.

    local ReadPendingDebrief = function()
        local text = dmhub.GetSettingValue("eotw:pendingDebrief")
        if type(text) ~= "string" or text == "" then
            return nil
        end
        --FromJson answers {success, result}, not the decoded value.
        local parsed = dmhub.FromJson(text)
        if type(parsed) ~= "table" or not parsed.success or type(parsed.result) ~= "table" then
            return nil
        end
        local entry = parsed.result[dmhub.loginUserid]
        if type(entry) ~= "table" or type(entry.encounter) ~= "string" or type(entry.gameid) ~= "string" then
            return nil
        end
        return entry
    end

    local ClearPendingDebrief = function(gameid)
        local text = dmhub.GetSettingValue("eotw:pendingDebrief")
        local parsed = type(text) == "string" and text ~= "" and dmhub.FromJson(text) or nil
        if type(parsed) ~= "table" or not parsed.success or type(parsed.result) ~= "table" then
            dmhub.SetSettingValue("eotw:pendingDebrief", "")
            return
        end
        local all = parsed.result
        local entry = all[dmhub.loginUserid]
        if type(entry) == "table" and entry.gameid == gameid then
            all[dmhub.loginUserid] = nil
            dmhub.SetSettingValue("eotw:pendingDebrief", dmhub.ToJson(all))
        end
    end

    local m_debriefOpen = false
    --{gameid -> true}: Proving Pits wins sent this session (record-practice-win).
    local m_practiceWinSent = {}

    local ShowDebriefDialog = function(entry)
        local m_vote = 0
        local m_feedback = ""
        local m_sending = false
        local voteButtons = {}
        ---@type Label
        local debriefStatus = nil
        local dlg = nil

        local SetDebriefStatus = function(text, isError)
            if debriefStatus ~= nil and debriefStatus.valid then
                debriefStatus.text = text or ""
                debriefStatus.selfStyle.color = cond(isError, "#ff8888", Styles.textColor)
            end
        end

        local Close = function()
            m_debriefOpen = false
            if dlg ~= nil and dlg.valid then
                dlg:DestroySelf()
            end
        end

        local VoteButton = function(vote, icon, text)
            local button
            button = gui.Panel{
                classes = { "debriefVote" },
                width = 200,
                height = 50,
                hmargin = 10,
                flow = "horizontal",
                bgimage = "panels/square.png",
                styles = {
                    {
                        selectors = { "debriefVote" },
                        bgcolor = "#ffffff0e",
                        borderWidth = 2,
                        borderColor = "#8f8a7f88",
                        cornerRadius = 8,
                        transitionTime = 0.12,
                    },
                    {
                        selectors = { "debriefVote", "hover" },
                        borderColor = "#e6dcc6",
                    },
                    {
                        selectors = { "debriefVote", "selected" },
                        bgcolor = cond(vote > 0, "#3f6b3acc", "#7a3434cc"),
                        borderColor = "#f6ead0",
                    },
                },
                press = function(element)
                    audio.FireSoundEvent("Mouse.Click")
                    m_vote = cond(m_vote == vote, 0, vote)
                    for v,b in pairs(voteButtons) do
                        if b.valid then
                            b:SetClass("selected", v == m_vote)
                        end
                    end
                end,
                gui.Panel{
                    interactable = false,
                    bgimage = icon,
                    bgcolor = "#f6ead0",
                    width = 26,
                    height = 26,
                    valign = "center",
                    lmargin = 34,
                    rmargin = 10,
                },
                gui.Label{
                    interactable = false,
                    text = text,
                    fontSize = 20,
                    bold = true,
                    color = "#f6ead0",
                    width = "auto",
                    height = "auto",
                    valign = "center",
                },
            }
            voteButtons[vote] = button
            return button
        end

        local resultText = cond(entry.result == "victory", T("eotw.debrief.result_victory"),
            cond(entry.result == "defeat", T("eotw.debrief.result_defeat"), T("eotw.debrief.result_left")))

        local Label = function(text, size, color)
            return gui.Label{
                text = text,
                fontSize = size,
                color = color or Styles.textColor,
                width = "100%",
                height = "auto",
                textAlignment = "center",
                textWrap = true,
                vmargin = 4,
            }
        end

        dlg = ModalDialog{
            title = T("eotw.debrief.title"),
            width = 720,
            maxBodyHeight = 720,
            --closing with Escape counts as Skip.
            escape = function(element)
                ClearPendingDebrief(entry.gameid)
                Close()
            end,
            children = {
                gui.Label{
                    text = EncounterOfTheWeek.EncounterTitle(entry.encounter),
                    fontFace = "display",
                    fontSize = 34,
                    color = "#f6ead0",
                    width = "100%",
                    height = "auto",
                    textAlignment = "center",
                },
                Label(resultText, 17, "#ffcf8a"),
                Label(T("eotw.debrief.how_was_it"), 20),
                gui.Panel{
                    width = "auto",
                    height = "auto",
                    halign = "center",
                    flow = "horizontal",
                    vmargin = 6,
                    VoteButton(1, "phosphor/thumbs-up-fill.png", T("eotw.debrief.upvote")),
                    VoteButton(-1, "phosphor/thumbs-down-fill.png", T("eotw.debrief.downvote")),
                },
                Label(T("eotw.debrief.feedback_heading"), 18),
                gui.Input{
                    width = "94%",
                    height = 110,
                    halign = "center",
                    fontSize = 17,
                    multiline = true,
                    textAlignment = "topleft",
                    characterLimit = 2000,
                    placeholderText = T("eotw.debrief.feedback_placeholder"),
                    change = function(element)
                        m_feedback = element.text or ""
                    end,
                },
                gui.Label{
                    text = "",
                    fontSize = 16,
                    color = Styles.textColor,
                    width = "100%",
                    height = "auto",
                    minHeight = 22,
                    textAlignment = "center",
                    vmargin = 4,
                    create = function(element)
                        ---@cast element Label
                        debriefStatus = element
                    end,
                },
            },
            buttons = {
                gui.Button{
                    text = T("eotw.debrief.send_button"),
                    fontSize = 20,
                    width = 160,
                    height = 44,
                    hmargin = 8,
                    click = function(element)
                        if m_sending or m_conn == nil then
                            return
                        end
                        m_sending = true
                        SetDebriefStatus(T("eotw.debrief.sending"))
                        m_conn:Request{
                            action = "danger-feedback",
                            args = {
                                --a series is voted on as a whole, a scheduled series part by part.
                                encounter = EncounterOfTheWeek.DebriefKey(entry.encounter),
                                gameid = entry.gameid,
                                vote = m_vote,
                                feedback = m_feedback,
                            },
                            success = function()
                                EotwAnalytics.Track("eotw_debrief", {
                                    action = "send",
                                    runid = entry.gameid,
                                    encounter = entry.encounter,
                                    result = entry.result,
                                    vote = m_vote,
                                    hasFeedback = type(m_feedback) == "string" and m_feedback:match("%S") ~= nil,
                                })
                                ClearPendingDebrief(entry.gameid)
                                Close()
                                FetchDangerStats()
                            end,
                            error = function(message)
                                m_sending = false
                                SetDebriefStatus(T("eotw.debrief.send_failed", { message = tostring(message) }), true)
                            end,
                        }
                    end,
                },
                gui.Button{
                    text = T("eotw.debrief.skip_button"),
                    fontSize = 20,
                    width = 160,
                    height = 44,
                    hmargin = 8,
                    click = function(element)
                        EotwAnalytics.Track("eotw_debrief", {
                            action = "skip",
                            runid = entry.gameid,
                            encounter = entry.encounter,
                            result = entry.result,
                        })
                        ClearPendingDebrief(entry.gameid)
                        Close()
                    end,
                },
            },
        }
        if dlg == nil then
            m_debriefOpen = false
        end
    end

    --Ask for a Proving Pits debrief owed from the last game, once the town is
    --connected and the pool (which names the encounter) has loaded.
    local MaybeShowDebrief = function()
        if m_debriefOpen or m_conn == nil or not m_conn.connected then
            return
        end
        local entry = ReadPendingDebrief()
        if entry == nil then
            return
        end
        if m_modalDialog ~= nil and m_modalDialog.valid then
            return
        end
        m_debriefOpen = true
        --a won Proving Pits game counts for the account, whatever the player does
        --with the debrief: it unlocks a series' next part there. Idempotent.
        if entry.result == "victory" and not m_practiceWinSent[entry.gameid] then
            m_practiceWinSent[entry.gameid] = true
            --a won challenge is recorded under its challenge key too, which
            --opens the encounter's Deadly Mode here (DeadlyUnlocked).
            local keys = { entry.encounter }
            if entry.challenge == true then
                keys[#keys+1] = EncounterOfTheWeek.ChallengeKey(entry.encounter)
            end
            for _, key in ipairs(keys) do
                m_conn:Request{
                    action = "record-practice-win",
                    args = { encounter = key, gameid = entry.gameid },
                    success = function(result)
                        EotwRoster.SetPracticeWins(result.practiceWins)
                        EotwRoster.SetOpenParts(result.openParts)
                        if RefreshGames ~= nil then
                            RefreshGames()
                        end
                    end,
                    error = function(message)
                        m_practiceWinSent[entry.gameid] = nil
                        printf("EotW: could not record the Proving Pits win: %s", tostring(message))
                    end,
                }
            end
        end
        EncounterOfTheWeek.RefreshPool(function()
            if mod.unloaded or resultPanel == nil or not resultPanel.valid then
                m_debriefOpen = false
                return
            end
            ShowDebriefDialog(entry)
        end)
    end

    ---- results left while we were away ------------------------------------

    --A game this player left WITHOUT abandoning went on with their heroes as
    --free agents; when it was won or lost, its host left the heroes' results
    --with the city (offer-outcomes). Back in town the player chooses: accept
    --them (the usual pending-outcome queue brings the Victories home and
    --buries the heroes who fell) or count the game as abandoned and drop
    --them. One game at a time; asked once a connection.
    local m_offersAsked = false
    local m_offersOpen = false

    local function ShowOfferedOutcomes(games, index)
        local game = games[index]
        if game == nil or resultPanel == nil or not resultPanel.valid then
            m_offersOpen = false
            return
        end

        local encounter = nil
        local defeat = false
        local anyFell = false
        local lines = {}
        for _, hero in ipairs(game.heroes or {}) do
            local outcome = type(hero.outcome) == "table" and hero.outcome or {}
            encounter = encounter or outcome.encounter
            if outcome.result == "defeat" then
                defeat = true
            end
            local parts = {}
            local victories = tonumber(outcome.victories) or 0
            if outcome.died == true then
                anyFell = true
                parts[#parts + 1] = cond(outcome.lost == true, T("eotw.away.hero_lost"), T("eotw.away.hero_fell"))
            elseif outcome.retreated == true then
                --the encounter's consequence was Retreat: home, healed.
                parts[#parts + 1] = T("eotw.away.hero_retreated")
            elseif victories > 0 then
                parts[#parts + 1] = TP("eotw.away.hero_victories", victories)
            elseif outcome.completed then
                parts[#parts + 1] = T("eotw.away.hero_no_victory")
            end
            local found = {}
            for _, t in ipairs(type(outcome.treasures) == "table" and outcome.treasures or {}) do
                found[#found + 1] = tostring(t.name or T("eotw.away.item_fallback"))
            end
            if #found > 0 then
                parts[#parts + 1] = T("eotw.away.hero_found", { items = table.concat(found, ", ") })
            end
            local wounds = type(outcome.wounds) == "table" and outcome.wounds or {}
            if (tonumber(wounds.damage) or 0) > 0 or (tonumber(wounds.recoveriesUsed) or 0) > 0 then
                parts[#parts + 1] = T("eotw.away.hero_wounded")
            end
            local name = (hero.name ~= nil and hero.name ~= "") and hero.name or T("eotw.away.hero_fallback_name")
            lines[#lines + 1] = #parts > 0 and T("eotw.away.hero_line", { hero = name, results = table.concat(parts, "; ") }) or T("eotw.away.hero_line_nothing", { hero = name })
        end
        local title = encounter ~= nil and EncounterOfTheWeek.EncounterTitle(encounter) or T("eotw.away.encounter_fallback")

        local hint = T("eotw.away.hint_victory")
        if defeat then
            hint = cond(anyFell, T("eotw.away.hint_defeat"), T("eotw.away.hint_defeat_none_fell"))
        elseif anyFell then
            hint = T("eotw.away.hint_victory_fallen")
        end

        local dlg = nil
        local busy = false
        local function Done(claim)
            if busy then
                return
            end
            busy = true
            EotwAnalytics.Track("eotw_offered_outcome", {
                runid = game.gameid,
                claim = claim == true,
                heroes = #(game.heroes or {}),
            })
            if claim then
                local entries = {}
                for _, hero in ipairs(game.heroes or {}) do
                    entries[#entries + 1] = { gameid = game.gameid, heroid = hero.heroid, outcome = hero.outcome }
                end
                EotwRoster.AddPendingOutcomes(entries)
            end
            local function Next()
                if dlg ~= nil and dlg.valid then
                    dlg:DestroySelf()
                end
                ShowOfferedOutcomes(games, index + 1)
            end
            if m_conn == nil then
                Next()
                return
            end
            m_conn:Request{
                action = "resolve-offered-outcomes",
                args = { gameid = game.gameid },
                success = function() Next() end,
                --the offer stays for next time; a claim already queued is
                --not doubled by a second one (one outcome per hero a game).
                error = function(err)
                    printf("EotW town: could not settle the results of %s: %s", tostring(game.gameid), tostring(err))
                    Next()
                end,
            }
        end

        dlg = ModalDialog{
            title = T("eotw.away.title"),
            width = 760,
            escape = function() end,
            children = {
                gui.Label{
                    text = cond(defeat, T("eotw.away.intro_defeat", { encounter = title }), T("eotw.away.intro_victory", { encounter = title })),
                    fontSize = 20,
                    color = Styles.textColor,
                    width = "100%",
                    height = "auto",
                    textWrap = true,
                    vmargin = 6,
                },
                gui.Label{
                    text = table.concat(lines, "\n"),
                    fontSize = 18,
                    color = Styles.textColor,
                    width = "100%",
                    height = "auto",
                    textWrap = true,
                    vmargin = 6,
                },
                gui.Label{
                    text = hint,
                    fontSize = 16,
                    color = Styles.textColor,
                    opacity = 0.7,
                    width = "100%",
                    height = "auto",
                    textWrap = true,
                    vmargin = 6,
                },
            },
            buttons = {
                gui.Button{
                    text = cond(defeat, T("eotw.away.accept_defeat_button"), T("eotw.away.claim_victory_button")),
                    fontSize = 20,
                    width = 240,
                    height = 44,
                    hmargin = 8,
                    click = function()
                        Done(true)
                    end,
                },
                gui.Button{
                    text = T("eotw.away.abandon_button"),
                    fontSize = 20,
                    width = 240,
                    height = 44,
                    hmargin = 8,
                    click = function()
                        Done(false)
                    end,
                },
            },
        }
        if dlg == nil then
            --another dialog is up: ask again on the next refresh.
            m_offersOpen = false
            m_offersAsked = false
        end
    end

    local MaybeShowOfferedOutcomes = function()
        if m_offersAsked or m_offersOpen or m_debriefOpen or m_conn == nil or not m_conn.connected then
            return
        end
        if m_modalDialog ~= nil and m_modalDialog.valid then
            return
        end
        m_offersAsked = true
        m_offersOpen = true
        m_conn:Request{
            action = "list-offered-outcomes",
            args = {},
            success = function(result)
                if mod.unloaded or resultPanel == nil or not resultPanel.valid then
                    m_offersOpen = false
                    return
                end
                local games = type(result) == "table" and result.games or nil
                if type(games) ~= "table" or #games == 0 then
                    m_offersOpen = false
                    return
                end
                ShowOfferedOutcomes(games, 1)
            end,
            error = function(err)
                m_offersOpen = false
                printf("EotW town: could not list results left while away: %s", tostring(err))
            end,
        }
    end

    --- the beta survey -----------------------------------------------------
    --After a finished game of ten minutes or more the game side leaves
    --eotw:pendingSurvey; back in town, once nothing else is asking, the
    --player is invited to a short survey. Sending it or declining it ("No
    --thanks", or Escape) is recorded in the city (eotw-survey) and clears the
    --invitation. The questions live here; the city stores choice ids and
    --text and tallies them for the admins (survey-report).

    --Bump when the questions change, so the report keeps the sets apart.
    local SURVEY_ID = "eotw-beta-3"

    --Each question: an id, a prompt, choices ({id, text}), an optional hint
    --under the prompt, and optionally a comment box. The box shows once a
    --choice is picked: any choice in `showFor` if given, else any choice
    --other than `hideFor`.

    --(Built in a do block: this function is at Lua's 200-local limit.)
    local SURVEY_LEAVE_QUESTION
    local SURVEY_QUESTIONS
    do
    --A 1-to-5 rating question (choice ids "1".."5"). lowComment asks for a
    --comment when the rating is 3 or lower.
    --part ("narrative" or "combat") hides the question when the game did
    --not reach that part.
    local RatingQuestion = function(id, part, lowComment)
        local choices = {}
        for i = 1, 5 do
            choices[#choices+1] = { id = tostring(i), text = tostring(i) }
        end
        local comment = nil
        if lowComment then
            comment = {
                showFor = { ["1"] = true, ["2"] = true, ["3"] = true },
                placeholder = T("eotw.survey.low_rating_comment_placeholder"),
            }
        end
        return {
            id = id,
            part = part,
            prompt = T("eotw.survey." .. id .. ".prompt"),
            hint = T("eotw.survey.scale_hint"),
            choices = choices,
            comment = comment,
        }
    end
    SURVEY_LEAVE_QUESTION = {
        id = "leave",
        prompt = T("eotw.survey.leave.prompt"),
        choices = {
            { id = "time", text = T("eotw.survey.leave.time") },
            { id = "not_fun", text = T("eotw.survey.leave.not_fun") },
            { id = "bugs", text = T("eotw.survey.leave.bugs") },
            { id = "doomed", text = T("eotw.survey.leave.doomed") },
            { id = "other", text = T("eotw.survey.leave.other") },
        },
        comment = { placeholder = T("eotw.survey.leave.comment_placeholder") },
    }
    SURVEY_QUESTIONS = {
        --the narrative part
        RatingQuestion("narrative_fun", "narrative"),
        {
            id = "narrative_length",
            part = "narrative",
            prompt = T("eotw.survey.narrative_length.prompt"),
            choices = {
                { id = "too_short", text = T("eotw.survey.narrative_length.too_short") },
                { id = "just_right", text = T("eotw.survey.narrative_length.just_right") },
                { id = "too_long", text = T("eotw.survey.narrative_length.too_long") },
            },
        },
        RatingQuestion("narrative_presentation", "narrative"),
        RatingQuestion("narrative_story", "narrative"),
        {
            id = "narrative_stakes",
            part = "narrative",
            prompt = T("eotw.survey.narrative_stakes.prompt"),
            choices = {
                { id = "too_punishing", text = T("eotw.survey.narrative_stakes.too_punishing") },
                { id = "just_right", text = T("eotw.survey.narrative_stakes.just_right") },
                { id = "too_easy", text = T("eotw.survey.narrative_stakes.too_easy") },
            },
        },
        --the combat part
        RatingQuestion("combat_fun", "combat"),
        RatingQuestion("combat_ai", "combat", true),
        {
            id = "combat_difficulty",
            part = "combat",
            prompt = T("eotw.survey.combat_difficulty.prompt"),
            choices = {
                { id = "too_easy", text = T("eotw.survey.combat_difficulty.too_easy") },
                { id = "just_right", text = T("eotw.survey.combat_difficulty.just_right") },
                { id = "too_hard", text = T("eotw.survey.combat_difficulty.too_hard") },
            },
        },
        RatingQuestion("combat_design", "combat", true),
        --the session as a whole
        {
            id = "length",
            prompt = T("eotw.survey.length.prompt"),
            choices = {
                { id = "too_short", text = T("eotw.survey.length.too_short") },
                { id = "about_right", text = T("eotw.survey.length.about_right") },
                { id = "too_long", text = T("eotw.survey.length.too_long") },
            },
        },
        {
            id = "difficulty",
            prompt = T("eotw.survey.difficulty.prompt"),
            choices = {
                { id = "too_easy", text = T("eotw.survey.difficulty.too_easy") },
                { id = "satisfied", text = T("eotw.survey.difficulty.satisfied") },
                { id = "too_hard", text = T("eotw.survey.difficulty.too_hard") },
            },
        },
        {
            id = "objectives_clear",
            prompt = T("eotw.survey.objectives_clear.prompt"),
            choices = {
                { id = "yes", text = T("eotw.survey.objectives_clear.yes") },
                { id = "no", text = T("eotw.survey.objectives_clear.no") },
            },
            comment = { showFor = { no = true }, placeholder = T("eotw.survey.objectives_clear.comment_placeholder") },
        },
        {
            id = "bugs",
            prompt = T("eotw.survey.bugs.prompt"),
            choices = {
                { id = "none", text = T("eotw.survey.bugs.none") },
                { id = "minor", text = T("eotw.survey.bugs.minor") },
                { id = "disruptive", text = T("eotw.survey.bugs.disruptive") },
                { id = "ruined", text = T("eotw.survey.bugs.ruined") },
            },
            comment = { hideFor = "none", placeholder = T("eotw.survey.bugs.comment_placeholder") },
        },
        {
            id = "ui",
            prompt = T("eotw.survey.ui.prompt"),
            choices = {
                { id = "clear", text = T("eotw.survey.ui.clear") },
                { id = "mostly", text = T("eotw.survey.ui.mostly") },
                { id = "confusing", text = T("eotw.survey.ui.confusing") },
            },
            comment = { hideFor = "clear", placeholder = T("eotw.survey.ui.comment_placeholder") },
        },
        {
            id = "again",
            prompt = T("eotw.survey.again.prompt"),
            choices = {
                { id = "yes", text = T("eotw.survey.again.yes") },
                { id = "maybe", text = T("eotw.survey.again.maybe") },
                { id = "no", text = T("eotw.survey.again.no") },
            },
        },
    }
    end

    local ClearPendingSurvey = function(gameid)
        local text = dmhub.GetSettingValue("eotw:pendingSurvey")
        local parsed = type(text) == "string" and text ~= "" and dmhub.FromJson(text) or nil
        if type(parsed) ~= "table" or not parsed.success or type(parsed.result) ~= "table" then
            dmhub.SetSettingValue("eotw:pendingSurvey", "")
            return
        end
        local all = parsed.result
        local entry = all[dmhub.loginUserid]
        if type(entry) == "table" and entry.gameid == gameid then
            all[dmhub.loginUserid] = nil
            dmhub.SetSettingValue("eotw:pendingSurvey", dmhub.ToJson(all))
        end
    end

    local ReadPendingSurvey = function()
        local text = dmhub.GetSettingValue("eotw:pendingSurvey")
        if type(text) ~= "string" or text == "" then
            return nil
        end
        --FromJson answers {success, result}, not the decoded value.
        local parsed = dmhub.FromJson(text)
        if type(parsed) ~= "table" or not parsed.success or type(parsed.result) ~= "table" then
            return nil
        end
        local entry = parsed.result[dmhub.loginUserid]
        if type(entry) ~= "table" or type(entry.gameid) ~= "string" or type(entry.outcome) ~= "string" then
            return nil
        end
        --the survey belongs to leaving the encounter: one left by an earlier
        --run of the app (or by a build before appStart) is dropped unseen.
        --Launches are always minutes apart (a game must run ten), so a few
        --seconds of clock slack cannot mistake one run for another.
        local appStart = os.time() - dmhub.Time()
        if type(entry.appStart) ~= "number" or math.abs(entry.appStart - appStart) > 30 then
            printf("EotW: dropping the survey invitation for %s from an earlier run", entry.gameid)
            ClearPendingSurvey(entry.gameid)
            return nil
        end
        return entry
    end

    local m_surveyOpen = false

    local SURVEY_CHOICE_STYLES = {
        {
            selectors = { "surveyChoice" },
            bgcolor = "#ffffff0e",
            borderWidth = 2,
            borderColor = "#8f8a7f88",
            cornerRadius = 8,
            transitionTime = 0.12,
        },
        {
            selectors = { "surveyChoice", "hover" },
            borderColor = "#e6dcc6",
        },
        {
            selectors = { "surveyChoice", "selected" },
            bgcolor = "#38386ecc",
            borderColor = "#f6ead0",
        },
    }

    --nil for an empty table: an empty Lua table can go out as a JSON array,
    --which the city refuses where it wants an object.
    local NonEmpty = function(t)
        if t == nil or next(t) == nil then
            return nil
        end
        return t
    end

    --The eotw-survey request for this invitation: answers/comments, or a decline.
    local SurveyArgs = function(entry, declined, answers, comments)
        return {
            survey = SURVEY_ID,
            gameid = entry.gameid,
            kind = cond(entry.kind == "danger", "danger", "week"),
            outcome = entry.outcome,
            encounter = entry.encounter or "",
            declined = declined,
            answers = NonEmpty(answers),
            comments = NonEmpty(comments),
            context = {
                minutes = tonumber(entry.minutes) or 0,
                players = tonumber(entry.players) or 0,
                heroes = tonumber(entry.heroes) or 0,
                --which parts were asked about (the rest were never shown).
                narrative = type(entry.parts) == "table" and entry.parts.narrative == true,
                combat = type(entry.parts) == "table" and entry.parts.combat == true,
                version = dmhub.version,
            },
        }
    end

    local ShowSurveyDialog = function(entry)
        local m_answers = {}
        local m_comments = {}
        local m_sending = false
        ---@type Label
        local surveyStatus = nil
        local dlg = nil

        local SetSurveyStatus = function(text, isError)
            if surveyStatus ~= nil and surveyStatus.valid then
                surveyStatus.text = text or ""
                surveyStatus.selfStyle.color = cond(isError, "#ff8888", Styles.textColor)
            end
        end

        local Close = function()
            m_surveyOpen = false
            if dlg ~= nil and dlg.valid then
                dlg:DestroySelf()
            end
        end

        --Declining is recorded too (best-effort: the invitation goes either way).
        local Decline = function()
            if m_sending then
                return
            end
            ClearPendingSurvey(entry.gameid)
            Close()
            EotwAnalytics.Track("eotw_survey", {
                action = "decline",
                runid = entry.gameid,
                encounter = entry.encounter,
                outcome = entry.outcome,
                minutes = entry.minutes,
            })
            if m_conn ~= nil then
                m_conn:Request{
                    action = "eotw-survey",
                    args = SurveyArgs(entry, true),
                    error = function(message)
                        printf("EotW: could not record the declined survey: %s", tostring(message))
                    end,
                }
            end
        end

        --One question: its prompt, a row of choices and (optionally) a comment box.
        local Question = function(q)
            local choicePanels = {}
            local commentInput = nil
            --whether the comment box waits for a qualifying answer.
            local conditionalComment = q.comment ~= nil and (q.comment.hideFor ~= nil or q.comment.showFor ~= nil)
            if q.comment ~= nil then
                commentInput = gui.Input{
                    classes = { cond(conditionalComment, "collapsed", nil) },
                    width = "96%",
                    height = 64,
                    halign = "center",
                    fontSize = 16,
                    multiline = true,
                    textAlignment = "topleft",
                    characterLimit = 2000,
                    placeholderText = q.comment.placeholder,
                    vmargin = 4,
                    change = function(element)
                        m_comments[q.id] = element.text or ""
                    end,
                }
            end
            for _,choice in ipairs(q.choices) do
                local panel
                panel = gui.Panel{
                    classes = { "surveyChoice" },
                    width = "auto",
                    height = "auto",
                    hpad = 14,
                    vpad = 8,
                    borderBox = true,
                    margin = 4,
                    bgimage = "panels/square.png",
                    styles = SURVEY_CHOICE_STYLES,
                    press = function(element)
                        audio.FireSoundEvent("Mouse.Click")
                        if m_answers[q.id] == choice.id then
                            m_answers[q.id] = nil
                        else
                            m_answers[q.id] = choice.id
                        end
                        for id,p in pairs(choicePanels) do
                            if p.valid then
                                p:SetClass("selected", m_answers[q.id] == id)
                            end
                        end
                        if commentInput ~= nil and conditionalComment then
                            local picked = m_answers[q.id]
                            local show
                            if picked == nil then
                                show = false
                            elseif q.comment.showFor ~= nil then
                                show = q.comment.showFor[picked] == true
                            else
                                show = picked ~= q.comment.hideFor
                            end
                            commentInput:SetClass("collapsed", not show)
                        end
                    end,
                    gui.Label{
                        interactable = false,
                        text = choice.text,
                        fontSize = 17,
                        color = "#f6ead0",
                        width = "auto",
                        height = "auto",
                    },
                }
                choicePanels[choice.id] = panel
            end
            local choiceRow = gui.Panel{
                width = "100%",
                height = "auto",
                flow = "horizontal",
                wrap = true,
                halign = "center",
                children = (function()
                    local list = {}
                    for _,choice in ipairs(q.choices) do
                        list[#list+1] = choicePanels[choice.id]
                    end
                    return list
                end)(),
            }
            return gui.Panel{
                width = "100%",
                height = "auto",
                flow = "vertical",
                vmargin = 6,
                gui.Label{
                    text = q.prompt,
                    fontSize = 19,
                    bold = true,
                    color = Styles.textColor,
                    width = "100%",
                    height = "auto",
                    textWrap = true,
                },
                gui.Label{
                    classes = { cond(q.hint == nil, "collapsed", nil) },
                    text = q.hint or "",
                    fontSize = 14,
                    italics = true,
                    color = "#c8bfae",
                    width = "100%",
                    height = "auto",
                },
                choiceRow,
                commentInput,
            }
        end

        local questions = {}
        if entry.outcome == "abandoned" then
            questions[#questions+1] = SURVEY_LEAVE_QUESTION
        end
        --a question about one part is asked only if the game reached it.
        local parts = type(entry.parts) == "table" and entry.parts or {}
        for _,q in ipairs(SURVEY_QUESTIONS) do
            if q.part == nil or parts[q.part] == true then
                questions[#questions+1] = q
            end
        end

        local resultText = cond(entry.outcome == "victory", T("eotw.survey.intro_victory"),
            cond(entry.outcome == "defeat", T("eotw.survey.intro_defeat"), T("eotw.survey.intro_left")))
        local encounterTitle = ""
        if type(entry.encounter) == "string" and entry.encounter ~= "" then
            encounterTitle = EncounterOfTheWeek.EncounterTitle(entry.encounter)
        end

        ---@type Panel[]
        local children = {
            gui.Label{
                classes = { cond(encounterTitle == "", "collapsed", nil) },
                text = encounterTitle,
                fontFace = "display",
                fontSize = 30,
                color = "#f6ead0",
                width = "100%",
                height = "auto",
                textAlignment = "center",
            },
            gui.Label{
                text = resultText,
                fontSize = 17,
                color = "#ffcf8a",
                width = "100%",
                height = "auto",
                textAlignment = "center",
                textWrap = true,
                vmargin = 6,
            },
        }
        for _,q in ipairs(questions) do
            children[#children+1] = Question(q)
        end
        children[#children+1] = gui.Panel{
            width = "100%",
            height = "auto",
            flow = "vertical",
            vmargin = 6,
            gui.Label{
                text = T("eotw.survey.anything_else"),
                fontSize = 19,
                bold = true,
                color = Styles.textColor,
                width = "100%",
                height = "auto",
            },
            gui.Input{
                width = "96%",
                height = 80,
                halign = "center",
                fontSize = 16,
                multiline = true,
                textAlignment = "topleft",
                characterLimit = 2000,
                placeholderText = T("eotw.survey.anything_else_placeholder"),
                vmargin = 4,
                change = function(element)
                    m_comments.comments = element.text or ""
                end,
            },
        }
        children[#children+1] = gui.Label{
            text = "",
            fontSize = 16,
            color = Styles.textColor,
            width = "100%",
            height = "auto",
            minHeight = 22,
            textAlignment = "center",
            vmargin = 4,
            create = function(element)
                ---@cast element Label
                surveyStatus = element
            end,
        }

        dlg = ModalDialog{
            title = T("eotw.survey.title"),
            width = 780,
            maxBodyHeight = 680,
            --closing with Escape counts as No thanks.
            escape = function(element)
                Decline()
            end,
            children = children,
            buttons = {
                gui.Button{
                    text = T("eotw.survey.send_button"),
                    fontSize = 20,
                    width = 160,
                    height = 44,
                    hmargin = 8,
                    click = function(element)
                        if m_sending or m_conn == nil then
                            return
                        end
                        m_sending = true
                        SetSurveyStatus(T("eotw.survey.sending"))
                        m_conn:Request{
                            action = "eotw-survey",
                            args = SurveyArgs(entry, false, m_answers, m_comments),
                            success = function()
                                --the answers are choice ids (the city keeps
                                --the comment text; analytics only notes one).
                                local hasComment = false
                                for _, text in pairs(m_comments or {}) do
                                    if type(text) == "string" and text:match("%S") ~= nil then
                                        hasComment = true
                                    end
                                end
                                EotwAnalytics.Track("eotw_survey", {
                                    action = "send",
                                    runid = entry.gameid,
                                    encounter = entry.encounter,
                                    outcome = entry.outcome,
                                    minutes = entry.minutes,
                                    surveyId = SURVEY_ID,
                                    answers = m_answers,
                                    hasComment = hasComment,
                                })
                                ClearPendingSurvey(entry.gameid)
                                Close()
                            end,
                            error = function(message)
                                m_sending = false
                                SetSurveyStatus(T("eotw.survey.send_failed", { message = tostring(message) }), true)
                            end,
                        }
                    end,
                },
                gui.Button{
                    text = T("eotw.survey.no_thanks_button"),
                    fontSize = 20,
                    width = 160,
                    height = 44,
                    hmargin = 8,
                    click = function(element)
                        Decline()
                    end,
                },
            },
        }
        if dlg == nil then
            m_surveyOpen = false
        else
            --offered once: closing the town or the app with it unanswered
            --does not bring it back.
            ClearPendingSurvey(entry.gameid)
        end
    end

    --Invite the player to a survey owed from the last game, once the town is
    --connected and nothing else (a debrief, results left while away, another
    --dialog) is asking. Polled by the town's watcher.
    local MaybeShowSurvey = function()
        if m_surveyOpen or m_debriefOpen or m_offersOpen or m_conn == nil or not m_conn.connected then
            return
        end
        if m_modalDialog ~= nil and m_modalDialog.valid then
            return
        end
        --a Proving Pits debrief goes first.
        if ReadPendingDebrief() ~= nil then
            return
        end
        local entry = ReadPendingSurvey()
        if entry == nil then
            return
        end
        m_surveyOpen = true
        --the pool names the encounter in the dialog's title.
        EncounterOfTheWeek.RefreshPool(function()
            if mod.unloaded or resultPanel == nil or not resultPanel.valid then
                m_surveyOpen = false
                return
            end
            if m_modalDialog ~= nil and m_modalDialog.valid then
                m_surveyOpen = false
                return
            end
            ShowSurveyDialog(entry)
        end)
    end

    -- the town ----------------------------------------------------------

    --The map covers the screen (it is wider than tall but not as wide as
    --16:9) and pans by dragging. Everything on it -- the location nodes --
    --is a child of the map panel, so it moves with it.
    --The map spans the stage (the screen less the social rail) and is at
    --least as tall as the screen: it is re-sized when the rail opens or
    --collapses (Rail.FitMap), so it always fills the width left of the rail.
    local mapW = math.max(Rail.ContentWidth(), panelHeight * CITY_MAP_ASPECT)
    local mapH = mapW / CITY_MAP_ASPECT
    --start with the town gate and the guild in view.
    local m_panX = (mapW - Rail.ContentWidth()) / 2
    local m_panY = 0
    local m_dragStartX = 0
    local m_dragStartY = 0
    local mapPanel = nil
    local nodeLayer = nil
    --- @type Panel
    local chatPanel = nil

    --The location open full screen over the map ("guild", "gate"), or nil
    --on the map. The town's own furniture (map, plaque, hero strip) hides
    --while one is open. The Gate's scene is built once and kept, because its
    --games list must stay live (RefreshGames is what notices a launched
    --game and takes us into it); the Guild's is built on each visit.
    local m_locationId = nil
    --when the open location was opened (dmhub.Time), for its analytics.
    local m_locationOpenedAt = nil
    --true from the moment the Blue Fish Inn's reveal shows its node until the
    --reveal is recorded (see PlayInnReveal).
    local m_innRevealing = false
    --true for the whole reveal, dialog included; the guild holds its own
    --beckon meanwhile so the only thing pulsing is the inn.
    local m_innRevealActive = false
    --the map's location nodes, by location id.
    local m_nodePanels = {}
    local m_guildScene = nil
    local m_innScene = nil
    local m_marketScene = nil
    --the Construction or the Hall of Heroes, whichever was opened.
    local m_hallScene = nil
    --the Town Hall's building site or the Town Hall, whichever was opened.
    local m_townHallScene = nil
    --location id -> its open scene, for the Training Grounds and the Great
    --Forge (building site or building). One table, not a local each: this
    --function is at Lua's 200-local limit.
    local m_buildingScenes = {}
    local gateScene = nil
    local dangerScene = nil
    --- @type Panel
    local locationHost = nil
    local townViewport = nil
    local townPlaque = nil
    ---@type fun(id: string, silent?: boolean)
    local OpenLocation = nil
    ---@type fun(silent?: boolean)
    local CloseLocation = nil

    local ApplyPan = function()
        m_panX = math.max(0, math.min(mapW - Rail.ContentWidth(), m_panX))
        m_panY = math.max(0, math.min(mapH - panelHeight, m_panY))
        for _,layer in ipairs({ mapPanel, nodeLayer }) do
            if layer ~= nil and layer.valid then
                layer.selfStyle.x = -m_panX
                layer.selfStyle.y = -m_panY
            end
        end
    end

    --Fit the map to the stage's width (the rail opened or collapsed): the
    --map and its node layer take the new size, the nodes move with it, and
    --the view keeps the same part of the town in the middle.
    Rail.FitMap = function()
        local newW = math.max(Rail.ContentWidth(), panelHeight * CITY_MAP_ASPECT)
        if newW == mapW then
            return
        end
        local scale = newW / mapW
        mapW = newW
        mapH = newW / CITY_MAP_ASPECT
        m_panX = m_panX * scale
        m_panY = m_panY * scale
        for _,layer in ipairs({ mapPanel, nodeLayer }) do
            if layer ~= nil and layer.valid then
                layer.selfStyle.width = mapW
                layer.selfStyle.height = mapH
            end
        end
        for _,node in pairs(m_nodePanels) do
            if node.valid then
                node:FireEvent("placeOnMap")
            end
        end
        ApplyPan()
    end

    local townContext = {
        OpenGuild = function()
            OpenLocation("guild")
        end,
        OpenGate = function()
            OpenLocation("gate")
        end,
        OpenDangerRooms = function()
            OpenLocation("danger")
        end,
        OpenInn = function()
            OpenLocation("inn")
        end,
        OpenMarket = function()
            OpenLocation("market")
        end,
        InnShown = function()
            return m_innRevealing or EotwRoster.InnRevealed()
        end,
        OpenGraveyard = function()
            EotwRoster.ShowGraveyard(resultPanel)
        end,
        OpenHall = function()
            OpenLocation("hall")
        end,
        OpenTownHall = function()
            OpenLocation("townhall")
        end,
        OpenTrainingGrounds = function()
            OpenLocation("traininggrounds")
        end,
        OpenGreatForge = function()
            OpenLocation("greatforge")
        end,
        OpenTemple = function()
            OpenLocation("temple")
        end,
    }

    --One location on the map: a round icon over a name plaque. A locked
    --location dims and says why instead of opening. loc.locked(ctx) returns
    --the reason (or nil); loc.lockedUntil(ctx) returns a dmhub.Time() at which
    --a timed lock ends (or nil): until then the location is locked for this
    --player and shows a clock and the time left under its name.
    local LocationNode = function(loc)
        local NODE_WIDTH = 200
        --a location's label and icon may be functions of the town (the Hall
        --of Heroes reads "Construction" until it is built).
        local function LocValue(v)
            if type(v) == "function" then
                return v(townContext)
            end
            return v
        end
        return gui.Panel{
            classes = { "eotwTownNode" },
            floating = true,
            halign = "left",
            valign = "top",
            x = loc.x * mapW - NODE_WIDTH / 2,
            y = loc.y * mapH - 40,
            --the map was re-sized (Rail.FitMap).
            --(x and y are the panel's own offsets; selfStyle.x/y would add to them.)
            placeOnMap = function(element)
                element.x = loc.x * mapW - NODE_WIDTH / 2
                element.y = loc.y * mapH - 40
            end,
            width = NODE_WIDTH,
            height = "auto",
            flow = "vertical",
            --a panel with no bgimage is not hit-tested.
            bgimage = "panels/square.png",
            bgcolor = "clear",
            swallowPress = true,
            data = { lockedReason = nil, nextBeckon = 0 },
            thinkTime = 0.5,
            --loc.hidden is applied by ApplyLocationVisibility, not here: a
            --collapsed panel gets no think, so a node could never un-hide itself.
            think = function(element)
                local reason = nil
                if loc.locked ~= nil then
                    reason = loc.locked(townContext)
                end
                local countdown = element:Get("eotwTownCountdown-" .. loc.id)
                local untilTime = nil
                if loc.lockedUntil ~= nil then
                    untilTime = loc.lockedUntil(townContext)
                end
                local left = untilTime ~= nil and math.ceil(untilTime - dmhub.Time()) or 0
                if left > 0 then
                    local hours = math.floor(left / 3600)
                    local minutes = math.floor((left % 3600) / 60)
                    local clock = string.format("%d:%02d:%02d", hours, minutes, left % 60)
                    if hours == 0 then
                        clock = string.format("%d:%02d", minutes, left % 60)
                    end
                    reason = reason or T("eotw.locations.locked_for", { time = clock })
                    if countdown ~= nil then
                        countdown:SetClass("collapsed", false)
                        local label = countdown:Get("eotwTownCountdownText-" .. loc.id)
                        if label ~= nil then
                            label.text = clock
                        end
                    end
                elseif countdown ~= nil then
                    countdown:SetClass("collapsed", true)
                end
                element.data.lockedReason = reason
                element:SetClass("locked", reason ~= nil)
                if type(loc.label) == "function" or type(loc.icon) == "function" then
                    --compared with what was last set, not read back from the panels.
                    local text = LocValue(loc.label)
                    local icon = LocValue(loc.icon)
                    if element.data.shownLabel ~= text or element.data.shownIcon ~= icon then
                        element.data.shownLabel = text
                        element.data.shownIcon = icon
                        local label = element:Get("eotwTownLabel-" .. loc.id)
                        if label ~= nil then
                            label.text = text
                        end
                        local glyph = element:Get("eotwTownGlyph-" .. loc.id)
                        if glyph ~= nil then
                            glyph.bgimage = icon
                        end
                    end
                end

                --while the hero strip says no hero is active, the guild
                --icon pulses to point the player at it.
                if loc.id == "guild" and EotwRoster.GetHeroes() ~= nil and not m_innRevealActive then
                    local anyActive = false
                    for _,hero in ipairs(EotwRoster.ActiveHeroes()) do
                        if dmhub.GetCharacterById(hero.heroid) ~= nil then
                            anyActive = true
                        end
                    end
                    local now = dmhub.Time()
                    if not anyActive and now >= element.data.nextBeckon then
                        element.data.nextBeckon = now + 1.5
                        local halo = element:Get("eotwTownHalo-" .. loc.id)
                        if halo ~= nil then
                            halo:PulseClass("beckon")
                        end
                    end
                end
            end,
            create = function(element)
                m_nodePanels[loc.id] = element
                element:SetClass("collapsed", LocationHidden(loc, townContext))
                element:FireEvent("think")
            end,
            hover = function(element)
                audio.FireSoundEvent("Mouse.Hover")
            end,
            linger = function(element)
                if element.data.lockedReason ~= nil then
                    gui.Tooltip(element.data.lockedReason)(element)
                end
            end,
            press = function(element)
                if element.data.lockedReason ~= nil then
                    audio.FireSoundEvent("Mouse.Click")
                    return
                end
                audio.FireSoundEvent("Mouse.Click")
                loc.open(townContext)
            end,

            gui.Panel{
                classes = { "eotwTownNodeIcon" },
                interactable = false,
                halign = "center",
                --a halo ring, invisible until the think above pulses it
                --(only the guild's does). First child, so the glyph draws
                --over it.
                gui.Panel{
                    id = "eotwTownHalo-" .. loc.id,
                    classes = { "eotwTownNodeHalo" },
                    floating = true,
                    interactable = false,
                },
                gui.Panel{
                    id = "eotwTownGlyph-" .. loc.id,
                    classes = { "eotwTownNodeGlyph" },
                    interactable = false,
                    bgimage = LocValue(loc.icon),
                },
            },
            gui.Label{
                id = "eotwTownLabel-" .. loc.id,
                classes = { "eotwTownNodeLabel" },
                interactable = false,
                text = LocValue(loc.label),
            },
            --a timed lock's clock and time left (see loc.lockedUntil).
            gui.Panel{
                id = "eotwTownCountdown-" .. loc.id,
                classes = { "eotwTownCountdown", "collapsed" },
                interactable = false,
                gui.Panel{
                    classes = { "eotwTownCountdownIcon" },
                    interactable = false,
                },
                gui.Label{
                    id = "eotwTownCountdownText-" .. loc.id,
                    classes = { "eotwTownCountdownText" },
                    interactable = false,
                    text = "",
                },
            },
        }
    end

    local nodes = {}
    for _,loc in ipairs(CITY_LOCATIONS) do
        nodes[#nodes+1] = LocationNode(loc)
    end

    --Show or hide each location that has a hidden test (the Proving Pits
    --while locked, say). Run from the town's watcher think, which never
    --collapses, so a location hidden at open appears once it unlocks.
    local ApplyLocationVisibility = function()
        for _,loc in ipairs(CITY_LOCATIONS) do
            local node = m_nodePanels[loc.id]
            if (loc.hidden ~= nil or loc.lead ~= nil) and node ~= nil and node.valid then
                node:SetClass("collapsed", LocationHidden(loc, townContext))
            end
        end
    end

    local townStyles = {
        {
            selectors = { "eotwTownNodeIcon" },
            width = 64,
            height = 64,
            cornerRadius = 32,
            bgimage = "panels/square.png",
            bgcolor = "#1b140cee",
            borderWidth = 3,
            borderColor = "#d9b56a",
            transitionTime = 0.15,
        },
        {
            selectors = { "eotwTownNodeIcon", "parent:hover" },
            scale = 1.12,
            borderColor = "#ffe9b0",
            brightness = 1.2,
        },
        --A ring around the icon. It rests large and fully transparent;
        --PulseClass("beckon") snaps it to the {beckon} rule (icon-sized,
        --bright) and eases back to rest over that rule's transitionTime,
        --so each pulse is a ring that swells outward and fades.
        {
            selectors = { "eotwTownNodeHalo" },
            width = 64,
            height = 64,
            halign = "center",
            valign = "center",
            cornerRadius = 32,
            bgimage = "panels/square.png",
            bgcolor = "clear",
            borderWidth = 4,
            borderColor = "#ffe9b000",
            scale = 1.9,
        },
        {
            selectors = { "eotwTownNodeHalo", "beckon" },
            borderColor = "#ffe9b0ff",
            scale = 1.05,
            transitionTime = 1.2,
            --a pulse eases on the REMAINING weight (1 -> 0), so the curve
            --runs backwards: easeIn here plays as a fast burst that settles.
            easing = "easeInCubic",
        },
        {
            selectors = { "eotwTownNodeGlyph" },
            width = 34,
            height = 34,
            halign = "center",
            valign = "center",
            bgcolor = "#f3dfae",
        },
        {
            selectors = { "eotwTownNodeLabel" },
            fontSize = 20,
            bold = true,
            color = "#f6ead0",
            width = "auto",
            height = "auto",
            halign = "center",
            tmargin = 4,
            hpad = 10,
            vpad = 3,
            bgimage = "panels/square.png",
            bgcolor = "#120d08dd",
            cornerRadius = 6,
            borderBox = true,
        },
        {
            selectors = { "eotwTownNode", "locked" },
            saturation = 0.15,
            brightness = 0.7,
        },
        --a timed lock's clock (loc.lockedUntil), under the name plaque.
        {
            selectors = { "eotwTownCountdown" },
            width = "auto",
            height = "auto",
            flow = "horizontal",
            halign = "center",
            tmargin = 3,
            hpad = 8,
            vpad = 2,
            bgimage = "panels/square.png",
            bgcolor = "#120d08dd",
            cornerRadius = 6,
            borderBox = true,
        },
        {
            selectors = { "eotwTownCountdownIcon" },
            width = 16,
            height = 16,
            valign = "center",
            rmargin = 5,
            bgimage = "phosphor/clock-fill.png",
            bgcolor = "#ffd66b",
        },
        {
            selectors = { "eotwTownCountdownText" },
            fontSize = 16,
            bold = true,
            color = "#ffd66b",
            width = "auto",
            height = "auto",
            valign = "center",
        },
        {
            selectors = { "eotwPlaque" },
            bgimage = "panels/square.png",
            bgcolor = "#120d08e0",
            cornerRadius = 10,
            borderWidth = 2,
            borderColor = "#8c7a55",
            pad = 14,
            borderBox = true,
        },
    }

    ---- the Blue Fish Inn's reveal ----

    --A new player's town has no inn (EotwRoster.InnUnlocked). The first time
    --the town finds it unlocked -- heroes just came home from the Town Gate --
    --the map pans to the tavern, a returning hero says, in the montage's
    --dialog box, that it is time to rest, and the inn's node drops onto the
    --map from large. Played once per account on this machine.
    local INN_PAN_SECONDS = 0.9
    local INN_TYPE_CPS = 45
    --the node starts this many times its size, fades in over the first part
    --of the drop and lands with a small bounce and a jolt of the map.
    local INN_DROP_SCALE = 5
    local INN_DROP_SECONDS = 0.85
    local INN_DROP_FADE = 0.35
    local INN_SETTLE_SECONDS = 0.4
    local INN_SETTLE_BOUNCE = 0.14
    local INN_SHAKE_PX = 6
    --the speaker's figure on the dialog box (the montage stage's sizes).
    local INN_PORTRAIT_WIDTH = 230
    local INN_PORTRAIT_HEIGHT = 300
    local INN_PORTRAIT_FADE = 0.15
    local INN_LINE = T("eotw.inn_reveal.line")

    local m_innRevealQueuedAt = nil

    --Who announces the inn: of the heroes who came home this session, the
    --one who lost the most Stamina. With none (an account that adventured
    --before the inn was hidden), the most wounded hero at home, active first.
    local PickInnSpeaker = function()
        local best = nil
        for _,h in ipairs(EotwRoster.Homecomings()) do
            if EotwRoster.FindHero(h.heroid) ~= nil and dmhub.GetCharacterById(h.heroid) ~= nil then
                if best == nil or h.damage > best.damage then
                    best = h
                end
            end
        end
        if best ~= nil then
            return best.heroid
        end
        local bestid, bestScore = nil, nil
        for _,hero in ipairs(EotwRoster.GetHeroes() or {}) do
            local tok = dmhub.GetCharacterById(hero.heroid)
            if tok ~= nil then
                local damage = 0
                pcall(function() damage = tonumber(tok.properties.damage_taken) or 0 end)
                local score = damage + cond(hero.active == true, 100000, 0)
                if bestScore == nil or score > bestScore then
                    bestid, bestScore = hero.heroid, score
                end
            end
        end
        return bestid
    end

    --Set opacity on a panel and everything inside it (opacity is not inherited).
    local function SetTreeOpacity(element, opacity)
        element.selfStyle.opacity = opacity
        for _,child in ipairs(element.children or {}) do
            SetTreeOpacity(child, opacity)
        end
    end

    --The hero's off-token portrait cropped to the figure's shape, its bottom
    --band trimmed so the foot stays crisp under the edge fade (the montage
    --stage's SetPortraitFrom).
    local function InnSpeakerPortrait(tok)
        local aspect = INN_PORTRAIT_WIDTH / INN_PORTRAIT_HEIGHT
        return gui.Panel{
            width = INN_PORTRAIT_WIDTH,
            height = INN_PORTRAIT_HEIGHT,
            hmargin = 40,
            halign = "left",
            bgimage = "panels/square.png",
            bgcolor = "#00000000",
            --set on the panel itself: edgeFade from a class rule is not applied.
            edgeFade = INN_PORTRAIT_FADE,
            interactable = false,
            create = function(element)
                local portrait = nil
                pcall(function() portrait = tok.offTokenPortrait end)
                if portrait == nil or portrait == "" then
                    return
                end
                element.bgimage = portrait
                element.selfStyle.bgcolor = "white"
                local rect = nil
                pcall(function() rect = CardPortraitRect(tok, aspect * (1 - INN_PORTRAIT_FADE), portrait) end)
                if rect ~= nil then
                    local y1 = math.max(INN_PORTRAIT_FADE, rect.y1 + (rect.y2 - rect.y1) * INN_PORTRAIT_FADE)
                    rect = { x1 = rect.x1, y1 = y1, x2 = rect.x2, y2 = rect.y2 }
                end
                element.selfStyle.imageRect = rect
            end,
        }
    end

    local PlayInnReveal = function(heroid)
        local tok = dmhub.GetCharacterById(heroid)
        local node = m_nodePanels["inn"]
        if tok == nil or node == nil or not node.valid or resultPanel == nil or not resultPanel.valid then
            return
        end
        local inn = CityLocation("inn")
        m_innRevealActive = true
        --the hero strip would sit under the dialog box: hide it meanwhile.
        --"hidden", not "collapsed" (that one belongs to ApplyLocationMode).
        local strip = resultPanel:Get("eotwTownHeroStrip")
        if strip ~= nil then
            strip:SetClass("hidden", true)
        end

        --pan so the inn sits in the upper part of the screen, clear of the
        --dialog box.
        local fromX, fromY = m_panX, m_panY
        local toX = math.max(0, math.min(mapW - Rail.ContentWidth(), inn.x * mapW - Rail.ContentWidth() / 2))
        local toY = math.max(0, math.min(mapH - panelHeight, inn.y * mapH - panelHeight * 0.32))

        --"pan" -> "type" -> "drop" -> "settle" -> "wait" (for a click) -> "closing"
        local phase = "pan"
        local phaseStart = dmhub.Time()
        --- @type Panel
        local overlay
        --- @type Panel
        local textLabel
        --- @type Panel
        local prompt
        --- @type Panel
        local stage

        local function Enter(newPhase)
            phase = newPhase
            phaseStart = dmhub.Time()
        end

        local function StartDrop()
            textLabel.text = INN_LINE
            m_innRevealing = true
            node:SetClass("collapsed", false)
            node.selfStyle.scale = INN_DROP_SCALE
            SetTreeOpacity(node, 0)
            audio.FireSoundEvent("DiceImp.Whoosh_MetalBlade")
            Enter("drop")
        end

        local function Close()
            if phase == "closing" then
                return
            end
            Enter("closing")
            if strip ~= nil and strip.valid then
                strip:SetClass("hidden", false)
            end
            EotwRoster.MarkInnRevealed()
            m_innRevealing = false
            audio.FireSoundEvent("Mouse.Click")
            stage:SetClassTree("innSpeechOff", true)
            overlay:SetClass("innSpeechOff", true)
            dmhub.Schedule(0.4, function()
                if mod.unloaded then
                    return
                end
                if overlay ~= nil and overlay.valid then
                    overlay:DestroySelf()
                end
                if m_modalDialog == overlay then
                    m_modalDialog = nil
                end
            end)
            --a few beckoning pulses point the player at their new destination.
            for i = 0, 2 do
                dmhub.Schedule(0.5 + i * 1.5, function()
                    if mod.unloaded or node == nil or not node.valid then
                        return
                    end
                    local halo = node:Get("eotwTownHalo-inn")
                    if halo ~= nil then
                        halo:PulseClass("beckon")
                    end
                end)
            end
            --the guild may beckon again once the inn's last pulse has faded.
            dmhub.Schedule(5, function()
                m_innRevealActive = false
            end)
        end

        --a click (or Escape) hurries the line along, and once the inn has
        --landed, closes the dialog.
        local function Advance()
            if phase == "pan" or phase == "type" then
                ApplyPan()
                StartDrop()
            elseif phase == "wait" then
                Close()
            end
        end

        textLabel = gui.Label{
            classes = { "innSpeechText" },
            text = "",
            interactable = false,
        }
        prompt = gui.Panel{
            classes = { "innSpeechPrompt", "collapsed" },
            floating = true,
            width = 18,
            height = 18,
            halign = "right",
            valign = "bottom",
            bgimage = "phosphor/caret-down-fill.png",
            interactable = false,
            thinkTime = 0.6,
            think = function(element)
                element:SetClass("dimmed", not element:HasClass("dimmed"))
            end,
        }

        stage = gui.Panel{
            classes = { "innSpeechStage" },
            floating = true,
            width = 1000,
            height = "auto",
            halign = "center",
            valign = "bottom",
            bmargin = 30,
            flow = "vertical",
            interactable = false,
            InnSpeakerPortrait(tok),
            gui.Panel{
                classes = { "innSpeechBox" },
                width = "100%",
                height = 150,
                bgimage = "panels/square.png",
                pad = 18,
                borderBox = true,
                flow = "vertical",
                interactable = false,
                gui.Label{
                    classes = { "innSpeechSpeaker" },
                    text = tok.name or "",
                    interactable = false,
                },
                textLabel,
                prompt,
            },
        }

        overlay = gui.Panel{
            classes = { "innSpeechOverlay" },
            floating = true,
            width = "100%",
            height = "100%",
            --a clear background still catches clicks, so the map and its
            --nodes cannot be used until the dialog is done.
            bgimage = "panels/square.png",
            bgcolor = "clear",
            styles = {
                --born with "innSpeechOff" (on the whole stage subtree), so the
                --figure and box fade and rise in; Close puts it back.
                {
                    selectors = { "innSpeechOff" },
                    opacity = 0,
                    transitionTime = 0.35,
                },
                {
                    selectors = { "innSpeechStage", "innSpeechOff" },
                    y = 30,
                    transitionTime = 0.35,
                    easing = "easeOutCubic",
                },
                --the montage stage's dialog box (EncounterMontageStage.lua).
                {
                    selectors = { "innSpeechBox" },
                    --opaque, unlike the montage's: the town map is busy behind it.
                    bgcolor = "#06080cff",
                    border = 2,
                    borderColor = "#ffffff60",
                    cornerRadius = 8,
                },
                {
                    selectors = { "innSpeechSpeaker" },
                    fontSize = 16,
                    bold = true,
                    color = "#ffd66b",
                    width = "100%",
                    height = "auto",
                    textAlignment = "left",
                    bmargin = 4,
                },
                {
                    selectors = { "innSpeechText" },
                    fontSize = 19,
                    color = "#ffffff",
                    width = "100%",
                    height = "auto",
                    textAlignment = "left",
                },
                {
                    selectors = { "innSpeechPrompt" },
                    bgcolor = "#ffd66b",
                },
                {
                    selectors = { "innSpeechPrompt", "dimmed" },
                    opacity = 0.25,
                },
            },
            captureEscape = true,
            escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
            escape = function(element)
                Advance()
            end,
            press = function(element)
                Advance()
            end,

            stage,

            thinkTime = 0.02,
            think = function(element)
                local t = dmhub.Time() - phaseStart
                if phase == "pan" then
                    local p = math.min(1, t / INN_PAN_SECONDS)
                    --ease in and out.
                    local e = cond(p < 0.5, 4 * p * p * p, 1 - ((-2 * p + 2) ^ 3) / 2)
                    m_panX = fromX + (toX - fromX) * e
                    m_panY = fromY + (toY - fromY) * e
                    ApplyPan()
                    if p >= 1 then
                        Enter("type")
                    end
                elseif phase == "type" then
                    local n = math.floor(t * INN_TYPE_CPS)
                    if n >= #INN_LINE then
                        StartDrop()
                    else
                        textLabel.text = string.sub(INN_LINE, 1, n)
                    end
                elseif phase == "drop" then
                    local p = math.min(1, t / INN_DROP_SECONDS)
                    --hangs large, then accelerates down onto the map.
                    node.selfStyle.scale = 1 + (INN_DROP_SCALE - 1) * (1 - p * p)
                    SetTreeOpacity(node, math.min(1, p / INN_DROP_FADE))
                    if p >= 1 then
                        node.selfStyle.scale = 1
                        local halo = node:Get("eotwTownHalo-inn")
                        if halo ~= nil then
                            halo:PulseClass("beckon")
                        end
                        audio.FireSoundEvent("Foot.Generic_Stone")
                        Enter("settle")
                    end
                elseif phase == "settle" then
                    local q = math.min(1, t / INN_SETTLE_SECONDS)
                    node.selfStyle.scale = 1 + INN_SETTLE_BOUNCE * math.sin(math.pi * q)
                    --the map jolts as it lands, dying away.
                    local shake = INN_SHAKE_PX * (1 - q)
                    for _,layer in ipairs({ mapPanel, nodeLayer }) do
                        if layer ~= nil and layer.valid then
                            layer.selfStyle.x = -m_panX + math.random(-100, 100) / 100 * shake
                            layer.selfStyle.y = -m_panY + math.random(-100, 100) / 100 * shake
                        end
                    end
                    if q >= 1 then
                        node.selfStyle.scale = 1
                        ApplyPan()
                        prompt:SetClass("collapsed", false)
                        Enter("wait")
                    end
                end
            end,
        }

        --the overlay counts as the town's modal, so no other dialog stacks on it.
        m_modalDialog = overlay
        resultPanel:AddChild(overlay)
        stage:SetClassTreeImmediate("innSpeechOff", true)
        dmhub.Schedule(0.03, function()
            if mod.unloaded or stage == nil or not stage.valid then
                return
            end
            stage:SetClassTree("innSpeechOff", false)
        end)
    end

    --Start the reveal once the inn is unlocked and the town is quiet: on the
    --map, nothing else up, every returning hero's outcome carried home, and
    --that state held for a moment so the last homecoming can land.
    local MaybePlayInnReveal = function()
        --what the reveal is waiting on, kept in EncounterOfTheWeek.innRevealWaitingOn
        --for debugging over MCP (nil once it has played or is playing).
        local waiting = nil
        if resultPanel == nil or not resultPanel.valid or resultPanel:HasClass("hidden") or resultPanel:HasClass("eotwOpening") then
            waiting = "screen"
        elseif EotwRoster.InnRevealed() or m_innRevealing then
            waiting = nil
        elseif EotwRoster.InnUnlocked() ~= true then
            waiting = "unlock"
        elseif m_locationId ~= nil then
            waiting = "location"
        elseif m_debriefOpen or m_offersOpen or (m_modalDialog ~= nil and m_modalDialog.valid) then
            waiting = "dialog"
        elseif EotwRoster.OutcomesInFlight() then
            waiting = "outcomes"
        end
        EncounterOfTheWeek.innRevealWaitingOn = waiting
        local ready = waiting == nil and not m_innRevealing and not EotwRoster.InnRevealed()
        if not ready then
            m_innRevealQueuedAt = nil
            return
        end
        local now = dmhub.Time()
        if m_innRevealQueuedAt == nil then
            m_innRevealQueuedAt = now
            return
        end
        if now - m_innRevealQueuedAt < 1.5 then
            return
        end
        m_innRevealQueuedAt = nil
        local heroid = PickInnSpeaker()
        if heroid == nil then
            EncounterOfTheWeek.innRevealWaitingOn = "speaker"
            return
        end
        printf("EotW town: the Blue Fish Inn reveal starts (speaker %s)", heroid)
        PlayInnReveal(heroid)
    end

    --- the welcome dialog --------------------------------------------------
    --Until an account accepts it on this machine (eotw:welcomedRelease), the
    --town opens with the welcome. Accepting needs the "I have read"
    --box ticked; Cancel (or Escape) closes the town, and it asks again next
    --time. It is a ModalDialog, so the inn's reveal, the debrief and the
    --survey all wait for it to close.

    local DISCORD_URL = "https://discord.gg/q7kg5AVSfj"

    local LoadWelcomed = function()
        local text = dmhub.GetSettingValue("eotw:welcomedRelease")
        if type(text) == "string" and text ~= "" then
            local parsed = dmhub.FromJson(text)
            if type(parsed) == "table" and parsed.success and type(parsed.result) == "table" then
                return parsed.result
            end
        end
        return {}
    end

    local MarkWelcomed = function()
        local all = LoadWelcomed()
        all[dmhub.loginUserid] = true
        dmhub.SetSettingValue("eotw:welcomedRelease", dmhub.ToJson(all))
    end

    --Also reachable over MCP for testing: EncounterOfTheWeek.ShowWelcomeDialog().
    --Analytics event eotw_welcome, action = shown / accepted / cancelled /
    --discord; dialog = "release" tells these apart from the older welcomes'
    --(the playtest's was "playtest").
    local ShowWelcomeDialog = function()
        local dlg = nil
        local goButton = nil
        local understood = false
        local Track = function(action)
            EotwAnalytics.Track("eotw_welcome", { action = action, dialog = "release" })
        end
        local Cancel = function()
            Track("cancelled")
            if dlg ~= nil and dlg.valid then
                dlg:DestroySelf()
            end
            EncounterOfTheWeek.CloseScreen()
        end
        --<link=url> spans in the text open their url when pressed.
        local Paragraph = function(text)
            return gui.Label{
                text = text,
                fontSize = 19,
                color = "#efe4cc",
                width = "100%",
                height = "auto",
                textWrap = true,
                vmargin = 8,
                links = true,
                press = function(element)
                    if element.linkHovered ~= nil then
                        dmhub.OpenURL(element.linkHovered)
                    end
                end,
            }
        end
        dlg = ModalDialog{
            title = T("eotw.welcome.title"),
            width = 760,
            escape = function(element)
                Cancel()
            end,
            children = {
                Paragraph(T("eotw.welcome.intro")),
                Paragraph(T("eotw.welcome.discord", { link = string.format("<color=#8fc7ff><u><link=%s>%s</link></u></color>", DISCORD_URL, T("eotw.welcome.discord_link")) })),
                Paragraph(T("eotw.welcome.be_kind")),
                gui.Check{
                    text = T("eotw.welcome.understood_check"),
                    value = false,
                    fontSize = 20,
                    styles = g_CheckboxStyles,
                    halign = "center",
                    vmargin = 12,
                    change = function(element)
                        understood = element.value == true
                        if goButton ~= nil and goButton.valid then
                            goButton:SetClass("disabled", not understood)
                        end
                    end,
                },
            },
            buttons = {
                gui.Button{
                    text = T("eotw.welcome.discord_button"),
                    fontSize = 20,
                    width = 200,
                    height = 44,
                    hmargin = 8,
                    click = function(element)
                        dmhub.OpenURL(DISCORD_URL)
                        Track("discord")
                    end,
                },
                gui.Button{
                    classes = { "disabled" },
                    --the town's Styles.Default has no disabled look for buttons.
                    styles = {
                        { selectors = { "disabled" }, opacity = 0.35 },
                    },
                    text = T("eotw.welcome.go_button"),
                    fontSize = 20,
                    width = 160,
                    height = 44,
                    hmargin = 8,
                    create = function(element)
                        goButton = element
                    end,
                    click = function(element)
                        if not understood then
                            return
                        end
                        MarkWelcomed()
                        Track("accepted")
                        if dlg ~= nil and dlg.valid then
                            dlg:DestroySelf()
                        end
                    end,
                },
                gui.Button{
                    text = T("eotw.welcome.cancel_button"),
                    fontSize = 20,
                    width = 160,
                    height = 44,
                    hmargin = 8,
                    click = function(element)
                        Cancel()
                    end,
                },
            },
        }
        if dlg ~= nil then
            Track("shown")
        end
        return dlg
    end
    EncounterOfTheWeek.ShowWelcomeDialog = ShowWelcomeDialog

    --Welcome an account that has not accepted yet when it reaches the town
    --map: the screen up and settled, no location open and no other dialog.
    --Marked only on accept, so a quit or Cancel with it up shows it again.
    local MaybeShowWelcome = function()
        if resultPanel == nil or not resultPanel.valid or resultPanel:HasClass("hidden") or resultPanel:HasClass("eotwOpening") then
            return
        end
        if m_locationId ~= nil or m_innRevealing or m_debriefOpen or m_offersOpen or m_surveyOpen then
            return
        end
        if m_modalDialog ~= nil and m_modalDialog.valid then
            return
        end
        if LoadWelcomed()[dmhub.loginUserid] == true then
            return
        end
        ShowWelcomeDialog()
    end

    --- the Proving Pits intro ----------------------------------------------
    --Shown over the Proving Pits each time they open until the account accepts
    --it (eotw:provingPitsIntroAccepted). Enter needs the box ticked; Back (or
    --Escape) returns to the town map, and it asks again next time.
    --Also reachable over MCP for testing: EncounterOfTheWeek.ShowProvingPitsIntro().
    --Analytics: eotw_welcome with dialog = "provingpits".
    --A table field, not a local: this function is at Lua's 200-local limit.
    EncounterOfTheWeek.ShowProvingPitsIntro = function()
        local videoUrl = "https://www.youtube.com/watch?v=Cv5t3-gNMXc"
        local dlg = nil
        local enterButton = nil
        local understood = false
        local Track = function(action)
            EotwAnalytics.Track("eotw_welcome", { action = action, dialog = "provingpits" })
        end
        local Back = function()
            Track("cancelled")
            if dlg ~= nil and dlg.valid then
                dlg:DestroySelf()
            end
            if m_locationId == "danger" then
                CloseLocation()
            end
        end
        --<link=url> spans in the text open their url when pressed.
        local Paragraph = function(text)
            return gui.Label{
                text = text,
                fontSize = 19,
                color = "#efe4cc",
                width = "100%",
                height = "auto",
                textWrap = true,
                vmargin = 8,
                links = true,
                press = function(element)
                    if element.linkHovered ~= nil then
                        dmhub.OpenURL(element.linkHovered)
                        Track("video")
                    end
                end,
            }
        end
        dlg = ModalDialog{
            title = T("eotw.provingpits_intro.title"),
            width = 760,
            escape = function(element)
                Back()
            end,
            children = {
                Paragraph(T("eotw.provingpits_intro.body")),
                Paragraph(T("eotw.provingpits_intro.video", { link = string.format("<color=#8fc7ff><u><link=%s>%s</link></u></color>", videoUrl,T("eotw.provingpits_intro.video_link")) })),
                gui.Check{
                    text = T("eotw.provingpits_intro.understood_check"),
                    value = false,
                    fontSize = 20,
                    styles = g_CheckboxStyles,
                    halign = "center",
                    vmargin = 12,
                    change = function(element)
                        understood = element.value == true
                        if enterButton ~= nil and enterButton.valid then
                            enterButton:SetClass("disabled", not understood)
                        end
                    end,
                },
            },
            buttons = {
                gui.Button{
                    classes = { "disabled" },
                    --the town's Styles.Default has no disabled look for buttons.
                    styles = {
                        { selectors = { "disabled" }, opacity = 0.35 },
                    },
                    text = T("eotw.provingpits_intro.enter_button"),
                    fontSize = 20,
                    width = 160,
                    height = 44,
                    hmargin = 8,
                    create = function(element)
                        enterButton = element
                    end,
                    click = function(element)
                        if not understood then
                            return
                        end
                        dmhub.SetSettingValue("eotw:provingPitsIntroAccepted", true)
                        Track("accepted")
                        if dlg ~= nil and dlg.valid then
                            dlg:DestroySelf()
                        end
                    end,
                },
                gui.Button{
                    text = T("eotw.provingpits_intro.back_button"),
                    fontSize = 20,
                    width = 160,
                    height = 44,
                    hmargin = 8,
                    click = function(element)
                        Back()
                    end,
                },
            },
        }
        if dlg ~= nil then
            Track("shown")
        end
        return dlg
    end

    ---- Steam invites (see the note above CreateScreen) -----------------

    local InviteNotice = function(title, text)
        ModalDialog{
            title = title,
            width = 640,
            children = {
                gui.Label{
                    text = text,
                    fontSize = 20,
                    color = Styles.textColor,
                    width = "100%",
                    height = "auto",
                    textWrap = true,
                    textAlignment = "center",
                    vmargin = 8,
                },
            },
        }
    end

    --True when we host, or have joined, this roster record.
    ---@param record table
    local IsMemberOf = function(record)
        local myUserid = dmhub.loginUserid
        return record.hostUserid == myUserid or (record.players ~= nil and record.players[myUserid] ~= nil)
    end

    --Act on an accepted invite (m_pendingInvite) once the town is up and the
    --lobby snapshot has arrived: open the party's board and join it, first
    --asking if that means leaving a party we are already in.
    local TryAcceptInvite = function()
        local invite = m_pendingInvite
        if invite == nil or m_conn == nil or not m_conn.connected or m_enteringWorld then
            return
        end
        if resultPanel == nil or not resultPanel.valid or resultPanel:HasClass("hidden") or resultPanel:HasClass("eotwOpening") then
            return
        end
        --we are always present ourselves, so an empty /presence means the
        --snapshot (and with it the party list) has not arrived yet.
        if next(m_conn:GetPath("/presence") or {}) == nil then
            return
        end
        if m_modalDialog ~= nil and m_modalDialog.valid then
            return
        end
        m_pendingInvite = nil

        local gameid = invite.gameid
        local record = GetGameRecord(gameid)
        if record == nil then
            InviteNotice(T("eotw.invite.not_found_title"), T("eotw.invite.not_found_text"))
            return
        end
        local mode = PartyMode(record)
        if IsMemberOf(record) then
            OpenLocation(EncounterOfTheWeek.PARTY_LOCATIONS[mode] or "gate")
            OpenGameView(gameid)
            return
        end
        if record.status ~= "open" then
            InviteNotice(T("eotw.invite.set_out_title"), record.hostName ~= nil and T("eotw.invite.set_out_text", { host = record.hostName }) or T("eotw.invite.set_out_text_unnamed"))
            return
        end

        local Join = function()
            EotwAnalytics.Track("eotw_party_invite_accept", { runid = gameid })
            OpenLocation(mode)
            JoinGame(gameid, invite.code)
        end

        --joining replaces the party we are in (JoinGame leaves our EotW slot
        --game, disbanding it if we host it), so ask first.
        local current = nil
        for otherid,other in pairs(m_conn:GetPath("/state/games") or {}) do
            if otherid ~= gameid and IsMemberOf(other) then
                current = other
            end
        end
        if current == nil then
            Join()
            return
        end

        local consequence
        if current.hostUserid == dmhub.loginUserid then
            consequence = T("eotw.invite.consequence_hosting")
        else
            consequence = current.hostName ~= nil and T("eotw.invite.consequence_leave", { host = current.hostName }) or T("eotw.invite.consequence_leave_unnamed")
        end
        local dlg
        dlg = ModalDialog{
            title = T("eotw.invite.join_title"),
            width = 680,
            children = {
                gui.Label{
                    text = record.hostName ~= nil and T("eotw.invite.join_text", { host = record.hostName, consequence = consequence })
                        or T("eotw.invite.join_text_unnamed", { consequence = consequence }),
                    fontSize = 20,
                    color = Styles.textColor,
                    width = "100%",
                    height = "auto",
                    textWrap = true,
                    textAlignment = "center",
                    vmargin = 8,
                },
            },
            buttons = {
                gui.Button{
                    text = T("eotw.invite.join_button"),
                    fontSize = 20,
                    width = 140,
                    height = 42,
                    hmargin = 6,
                    click = function()
                        if dlg ~= nil then
                            dlg:DestroySelf()
                        end
                        Join()
                    end,
                },
                gui.Button{
                    text = T("eotw.invite.cancel_button"),
                    fontSize = 20,
                    width = 140,
                    height = 42,
                    hmargin = 6,
                    click = function()
                        if dlg ~= nil then
                            dlg:DestroySelf()
                        end
                    end,
                },
            },
        }
    end

    --Our forming party is our Steam "Join Game" target, so friends can join
    --from the Steam friends list too. The engine forgets it 10s after the
    --last push, so a closed or hidden town stops advertising on its own.
    local PushSteamJoinTarget = function()
        if m_conn == nil or not m_conn.connected then
            dmhub.SetSteamJoinTarget(nil)
            return
        end
        local party = nil
        local partyid = nil
        for gameid,record in pairs(m_conn:GetPath("/state/games") or {}) do
            if record.status == "open" and IsMemberOf(record) and (partyid == nil or gameid == m_viewGameid) then
                party = record
                partyid = gameid
            end
        end
        if party == nil or partyid == nil then
            dmhub.SetSteamJoinTarget(nil)
            return
        end
        local code = m_inviteCodes[partyid]
        if code == nil then
            if not m_inviteCodeAsked[partyid] then
                WithInviteCode(partyid, function() end)
            end
            return
        end
        local members = 0
        for _,_ in pairs(party.players or {}) do
            members = members + 1
        end
        if party.players == nil or party.players[party.hostUserid] == nil then
            members = members + 1
        end
        dmhub.SetSteamJoinTarget(STEAM_INVITE_KIND, partyid .. ":" .. code, partyid, members)
    end

    --Was the Arcane Market found when the roster was last listed? nil until
    --then. A hidden node is collapsed, and a collapsed panel stops thinking,
    --so it cannot show itself again: this watcher does it.
    local m_marketFound = nil

    --Put the Arcane Market on the map once the player finds it (the Find
    --the Arcane Market project completes). Found while the town is open, it
    --beckons a few times; already found when the town opened, it just shows.
    m_leadLocationsKnown = {}

    local RevealFoundLocations = function()
        --ApplyLocationVisibility puts the nodes on the map; this only beckons.
        if EotwRoster.GetHeroes() == nil then
            return
        end
        --usually found at the inn: beckon once the player is back on the map.
        if m_locationId ~= nil then
            return
        end
        local node = m_nodePanels["market"]
        if node ~= nil and node.valid then
            local found = EotwRoster.MarketUnlocked()
            if found and m_marketFound == false then
                BeckonNode(node, "market")
            end
            m_marketFound = found
        end
        for _, loc in ipairs(CITY_LOCATIONS) do
            local leadNode = m_nodePanels[loc.id]
            if loc.lead ~= nil and leadNode ~= nil and leadNode.valid then
                local known = EotwLeads.Knows(loc.lead)
                if known and m_leadLocationsKnown[loc.id] == false and not LocationHidden(loc, townContext) then
                    BeckonNode(leadNode, loc.id)
                end
                m_leadLocationsKnown[loc.id] = known
            end
        end
    end

    --Re-list the projects whenever the City says a community one changed
    --(/city/projectsRev): someone in town worked on the Hall of Heroes or the Town Hall.
    local m_projectsRevSeen = nil
    local WatchCommunityProjects = function()
        local conn = EotwRoster.Connection()
        if m_conn == nil or conn == nil or not conn.connected then
            return
        end
        local rev = m_conn:GetPath("/city/projectsRev")
        if rev ~= m_projectsRevSeen then
            m_projectsRevSeen = rev
            EotwDowntime.RefreshProjects()
        end
    end

    --The moment the town finishes a community building (the Hall of Heroes,
    --the Town Hall): its open building site becomes the building (after the
    --builders' banner has had its moment), and the node beckons once the
    --player is back on the map. Already built when the town opened, nothing
    --plays. Returns the function the town's think calls. atLocation(), if
    --given, replaces the swap for a player who is at the location then.
    local function BuildingReveal(locId, isBuilt, builtScene, atLocation)
        local wasBuilt = nil
        local swapScheduled = false
        return function()
            if EotwRoster.GetHeroes() == nil then
                return
            end
            local built = isBuilt()
            if built and wasBuilt == false then
                if m_locationId == locId and not swapScheduled and atLocation ~= nil then
                    atLocation()
                elseif m_locationId == locId and not swapScheduled then
                    swapScheduled = true
                    dmhub.Schedule(4, function()
                        swapScheduled = false
                        if mod.unloaded or m_locationId ~= locId or CityLocation(locId).scene == builtScene then
                            return
                        end
                        CloseLocation()
                        OpenLocation(locId)
                    end)
                end
                --still in a location: keep wasBuilt false so the node
                --beckons once the player is back on the map.
                if m_locationId ~= nil then
                    return
                end
                local node = m_nodePanels[locId]
                for i = 0, 2 do
                    dmhub.Schedule(0.5 + i * 1.5, function()
                        if mod.unloaded or node == nil or not node.valid then
                            return
                        end
                        local halo = node:Get("eotwTownHalo-" .. locId)
                        if halo ~= nil then
                            halo:PulseClass("beckon")
                        end
                    end)
                end
            end
            wasBuilt = built
        end
    end
    --one per building the town builds together (one local: this function
    --is at Lua's 200-local limit).
    local m_buildingReveals = {
        BuildingReveal("hall", EotwRoster.HallBuilt, HALL_SCENE),
        BuildingReveal("townhall", EotwRoster.TownHallBuilt, TOWN_HALL_SCENES.built),
        BuildingReveal("traininggrounds", EotwRoster.TrainingGroundsBuilt, TRAINING_GROUNDS_SCENES.built),
        BuildingReveal("greatforge", EotwRoster.GreatForgeBuilt, GREAT_FORGE_SCENES.built),
        --the Forge's siege beginning (someone's roll took it past half way):
        --the building site becomes the siege and its fight's board.
        BuildingReveal("greatforge", function()
            --nil until the project is listed, so a siege already under way
            --when the town opened does not play as if it just began.
            if EotwDowntime.GetProject("build-great-forge") == nil then
                return nil
            end
            return EotwDowntime.SiegeActive("build-great-forge") and not EotwRoster.GreatForgeBuilt()
        end, GREAT_FORGE_SCENES.siege, function()
            --a player at the Forge as the portal opens: once any roll in
            --a project dialog has finished (and been seen), every dialog
            --closes and the moment plays (PlayForgeSiege).
            local function Try(tries)
                if mod.unloaded or m_locationId ~= "greatforge" then
                    return
                end
                if EotwDowntime.DialogBusy() and tries < 120 then
                    dmhub.Schedule(0.5, function() Try(tries + 1) end)
                    return
                end
                EotwDowntime.CloseDialogs()
                if EotwDowntime.SiegeSeen() or not EncounterOfTheWeek.PlayForgeSiege(false) then
                    --seen before, or no hero at home: just show the siege.
                    CloseLocation()
                    OpenLocation("greatforge")
                end
            end
            dmhub.Schedule(1.5, function() Try(0) end)
        end),
        BuildingReveal("temple", EotwRoster.TempleBuilt, TEMPLE_SCENES.built),
    }

    ---- locations: full-screen scenes over the map ----

    --The card holding a location's controls sits on the right of the stage
    --(left of the social rail), clear of the creator credit below it.
    local SCENE_CARD_TOP = 76
    local SCENE_CARD_BOTTOM = 104
    local SCENE_CARD_MARGIN = 40
    --The creator badge's inset from a scene's right edge.
    local SCENE_BADGE_HMARGIN = 28

    local sceneStyles = {
        {
            selectors = { "eotwSceneCard" },
            bgimage = "panels/square.png",
            --translucent on purpose: the art should read through the card.
            bgcolor = "#0e0b08dc",
            borderWidth = 1,
            borderColor = "#d9b56a55",
            cornerRadius = 12,
        },
        {
            selectors = { "eotwSceneBack" },
            bgimage = "panels/square.png",
            bgcolor = "#0b0907b0",
            borderWidth = 1,
            borderColor = "#d9b56a66",
            cornerRadius = 20,
            transitionTime = 0.12,
        },
        {
            selectors = { "eotwSceneBack", "hover" },
            bgcolor = "#3a2e1ad0",
            borderColor = "#d9b56a",
        },
        {
            selectors = { "eotwSceneBackIcon" },
            bgcolor = "#d9b56a",
        },
        {
            selectors = { "eotwSceneBackIcon", "parent:hover" },
            bgcolor = "#ffe9b0",
        },
    }

    --A cream-edged "<- text" pill: the way back out of a scene, and out of
    --the town itself. Carries sceneStyles' eotwSceneBack rules, so it can
    --sit outside a scene panel.
    local BackButton = function(text, press)
        return gui.Panel{
            classes = { "eotwSceneBack" },
            styles = sceneStyles,
            width = "auto",
            height = 40,
            hpad = 16,
            borderBox = true,
            flow = "horizontal",
            hover = function(element)
                audio.FireSoundEvent("Mouse.Hover")
            end,
            press = function(element)
                audio.FireSoundEvent("Mouse.Click")
                press(element)
            end,
            gui.Panel{
                classes = { "eotwSceneBackIcon" },
                interactable = false,
                bgimage = "phosphor/arrow-left-bold.png",
                width = 18,
                height = 18,
                valign = "center",
                rmargin = 10,
            },
            gui.Label{
                interactable = false,
                text = text,
                fontSize = 17,
                bold = true,
                color = "#f6ead0",
                width = "auto",
                height = "auto",
                valign = "center",
            },
        }
    end

    --The top-left of a scene: the way back to the map, then the place's
    --name over a cream rule and a line about it. In a party view (the
    --sceneCompact event) the name moves up beside the back button and the
    --rest folds away, so the party's card can span the scene.
    local SceneHeader = function(scene, side)
        return gui.Panel{
            floating = true,
            halign = side or "left",
            valign = "top",
            hmargin = 56,
            vmargin = 40,
            width = 620,
            height = "auto",
            flow = "vertical",
            sceneCompact = function(element, compact)
                element.selfStyle.vmargin = cond(compact, 18, 40)
                element.selfStyle.width = cond(compact, 1200, 620)
            end,

            gui.Panel{
                width = "100%",
                height = "auto",
                flow = "horizontal",
                BackButton(T("eotw.scene.back_to_town"), function()
                    CloseLocation()
                end),
                gui.Label{
                    classes = { "collapsed" },
                    text = "<cspace=0.2em><size=60%>" .. T("eotw.scene.overline") .. "</size></cspace>   " .. scene.title,
                    fontFace = "display",
                    fontSize = 30,
                    color = "#f6ead0",
                    width = "auto",
                    height = "auto",
                    valign = "center",
                    lmargin = 20,
                    sceneCompact = function(element, compact)
                        element:SetClass("collapsed", not compact)
                    end,
                },
            },

            gui.Label{
                text = "<cspace=0.3em>" .. T("eotw.scene.overline") .. "</cspace>",
                fontSize = 15,
                bold = true,
                color = "#d9b56a",
                width = "auto",
                height = "auto",
                tmargin = 34,
                sceneCompact = function(element, compact)
                    element:SetClass("collapsed", compact)
                end,
            },
            gui.Label{
                sceneCompact = function(element, compact)
                    element:SetClass("collapsed", compact)
                end,
                text = scene.title,
                fontFace = "display",
                fontSize = 68,
                color = "#f6ead0",
                --the header's width: a long name ("Training Grounds
                --Construction") wraps instead of running under the card.
                width = "100%",
                height = "auto",
            },
            --a cream rule, fading out to the right.
            gui.Panel{
                sceneCompact = function(element, compact)
                    element:SetClass("collapsed", compact)
                end,
                width = 340,
                height = 2,
                tmargin = 6,
                bgimage = "panels/square.png",
                bgcolor = "#d9b56a",
                gradient = gui.Gradient{
                    point_a = { x = 0, y = 0.5 },
                    point_b = { x = 1, y = 0.5 },
                    stops = {
                        { position = 0, color = core.Color{ r = 1, g = 1, b = 1, a = 1 } },
                        { position = 0.5, color = core.Color{ r = 1, g = 1, b = 1, a = 0.8 } },
                        { position = 1, color = core.Color{ r = 1, g = 1, b = 1, a = 0 } },
                    },
                },
            },
            gui.Label{
                sceneCompact = function(element, compact)
                    element:SetClass("collapsed", compact)
                end,
                text = scene.tagline,
                fontSize = 20,
                italics = true,
                color = "#ece3cf",
                width = 560,
                height = "auto",
                tmargin = 16,
            },
        }
    end

    --A location's full-screen scene: its art (credited to its creator by
    --CreatorCredit.Backdrop; scene.video loops over the still), a shade down
    --the header's side for it to read on, the header, and a card holding
    --content -- on the right, or on the left when scene.cardSide = "left"
    --(the header then moves right). `side` (optional) goes in the free space
    --under the header, at the bottom of the header's side (the Guild's
    --project under way). The scene is opaque, so the map behind it takes no
    --clicks.
    local LocationScene = function(loc, cardWidth, content, side)
        local scene = loc.scene
        local cardLeft = scene.cardSide == "left"
        local headerSide = cond(cardLeft, "right", "left")
        local fadeFrom, fadeTo = 0, 1
        if cardLeft then
            fadeFrom, fadeTo = 1, 0
        end
        return CreatorCredit.Backdrop{
            --the stage: the screen less the social rail.
            width = Rail.ContentWidth(),
            height = panelHeight,
            image = scene.art,
            video = scene.video,
            aspect = scene.aspect,
            focusX = scene.focusX,
            --every EotW scene shows the creator's logo white.
            badge = { hmargin = SCENE_BADGE_HMARGIN, vmargin = 24, light = true },
            children = {
                gui.Panel{
                    floating = true,
                    halign = headerSide,
                    valign = "top",
                    width = 1000,
                    height = panelHeight,
                    interactable = false,
                    bgimage = "panels/square.png",
                    bgcolor = "black",
                    gradient = gui.Gradient{
                        point_a = { x = fadeFrom, y = 0.5 },
                        point_b = { x = fadeTo, y = 0.5 },
                        stops = {
                            { position = 0, color = core.Color{ r = 1, g = 1, b = 1, a = 0.78 } },
                            { position = 0.4, color = core.Color{ r = 1, g = 1, b = 1, a = 0.45 } },
                            { position = 1, color = core.Color{ r = 1, g = 1, b = 1, a = 0 } },
                        },
                    },
                },
                gui.Panel{
                    styles = sceneStyles,
                    floating = true,
                    width = "100%",
                    height = "100%",
                    flow = "none",
                    SceneHeader(scene, headerSide),
                    gui.Panel{
                        floating = true,
                        halign = headerSide,
                        valign = "bottom",
                        hmargin = 56,
                        bmargin = 90,
                        width = "auto",
                        height = "auto",
                        children = { side },
                    },
                    gui.Panel{
                        classes = { "eotwSceneCard" },
                        floating = true,
                        halign = cond(cardLeft, "left", "right"),
                        valign = "top",
                        hmargin = SCENE_CARD_MARGIN,
                        tmargin = SCENE_CARD_TOP,
                        width = cardWidth,
                        height = panelHeight - SCENE_CARD_TOP - SCENE_CARD_BOTTOM,
                        pad = 24,
                        borderBox = true,
                        flow = "vertical",
                        content,
                    },
                },
            },
        }
    end

    --The active heroes along the bottom: the hero cards the montage uses
    --(EotwHeroCard), one per active roster hero whose working copy has
    --loaded. Clicking a card opens that hero's sheet.
    local m_stripSignature = nil
    local m_stripRefreshAt = 0
    local heroStrip = gui.Panel{
        id = "eotwTownHeroStrip",
        floating = true,
        halign = "center",
        valign = "bottom",
        bmargin = 14,
        width = "auto",
        height = "auto",
        flow = "horizontal",
        styles = ThemeEngine.MergeTokens(EotwHeroCard.rules),
        thinkTime = 0.25,
        think = function(element)
            local active = EotwRoster.ActiveHeroes()
            --the listed state and living count pick the placeholder text.
            local parts = { tostring(EotwRoster.GetHeroes() ~= nil), tostring(EotwRoster.LivingCount()) }
            for _,hero in ipairs(active) do
                parts[#parts+1] = string.format("%s:%s", hero.heroid, tostring(dmhub.GetCharacterById(hero.heroid) ~= nil))
            end
            local signature = table.concat(parts, "|")
            if signature ~= m_stripSignature then
                m_stripSignature = signature
                local cards = {}
                for _,hero in ipairs(active) do
                    local heroid = hero.heroid
                    if dmhub.GetCharacterById(heroid) ~= nil then
                        cards[#cards+1] = gui.Panel{
                            width = "auto",
                            height = "auto",
                            hmargin = 10,
                            valign = "bottom",
                            EotwHeroCard.CreateHeroCard({
                                charid = heroid,
                                mine = true,
                                name = (hero.summary or {}).name or T("eotw.hero.fallback_name"),
                            }, {
                                halign = "center",
                                showStats = true,
                                --in town: characteristics, stamina and
                                --recoveries, but no skills or heroic resource.
                                showSkills = false,
                                showResources = false,
                                --the hammer chip: Downtime Activities to spend.
                                showDowntime = true,
                                subtitle = function(tok)
                                    local className, ancestry, level = EotwRoster.HeroDetails(tok)
                                    local text = EotwRoster.FormatDetails(level, ancestry, className)
                                    if EotwRoster.TokenIsDying(tok) then
                                        text = "<color=#ff8f7a>" .. T("eotw.town.strip_dying") .. "</color>"
                                    end
                                    return text
                                end,
                                --the town's cards open the EotW hero sheet
                                click = function()
                                    audio.FireSoundEvent("Mouse.Click")
                                    EotwHeroSheet.Show{ charid = heroid, context = "town" }
                                end,
                                --back to the guild: inactive, not deleted.
                                dismiss = {
                                    tooltip = T("eotw.town.strip_dismiss_tooltip"),
                                    click = function()
                                        EotwRoster.SetActive(heroid, false)
                                    end,
                                },
                            }),
                        }
                    end
                end
                if #cards == 0 and EotwRoster.GetHeroes() ~= nil then
                    cards[1] = gui.Label{
                        classes = { "eotwPlaque" },
                        text = cond(EotwRoster.LivingCount() == 0,
                            T("eotw.town.strip_no_heroes"),
                            T("eotw.town.strip_none_active")),
                        fontSize = 20,
                        color = "#f6ead0",
                        width = "auto",
                        height = "auto",
                        maxWidth = 900,
                        styles = townStyles,
                    }
                end
                element.children = cards
                m_stripRefreshAt = 0
            end
            --the cards repaint from their characters on refreshCard.
            local now = dmhub.Time()
            if now >= m_stripRefreshAt then
                m_stripRefreshAt = now + 1
                element:FireEventTree("refreshCard")
            end
        end,
    }

    --A party board, the body of the Gate's or the Proving Pits' scene: its
    --title, the list RefreshGames renders (the week's encounter or the
    --Proving Pits encounters, parties forming and underway, or a party's own
    --view while you are in it), an error line and the board's controls.
    local PartyBoard = function(mode)
        local ui = m_partyUI[mode]
        local controls
        if mode == "gate" then
            controls = {
                gui.Button{
                    text = T("eotw.gate.form_party_button"),
                    fontSize = 22,
                    width = 240,
                    height = 48,
                    hmargin = 8,
                    click = function(element)
                        local key = EncounterOfTheWeek.GatePresentedEncounter()
                        if key == nil then
                            ShowGamesError(T("eotw.gate.week_not_posted_error"))
                            return
                        end
                        ShowCreateDialog(key)
                    end,
                },
                gui.Button{
                    --shown by RefreshGames once an Encounter of the Week is set.
                    classes = { "collapsed" },
                    text = T("eotw.gate.all_button"),
                    fontSize = 22,
                    width = 240,
                    height = 48,
                    hmargin = 8,
                    create = function(element)
                        ui.pastButton = element
                    end,
                    click = function(element)
                        ShowAllEncountersDialog()
                    end,
                },
            }
        elseif mode == "forge" then
            controls = {}
        else
            controls = {
                gui.Button{
                    classes = { "collapsed" },
                    text = T("eotw.pits.creator_feedback_button"),
                    fontSize = 20,
                    width = 340,
                    height = 48,
                    hmargin = 8,
                    create = function(element)
                        ui.creatorButton = element
                    end,
                    click = function(element)
                        ShowCreatorFeedbackDialog()
                    end,
                },
            }
        end

        return gui.Panel{
            width = "100%",
            height = "100%",
            flow = "vertical",

            gui.Label{
                text = "",
                fontSize = 26,
                bold = true,
                color = "#efe4cc",
                width = "100%",
                height = "auto",
                bmargin = 4,
                create = function(element)
                    ui.title = element
                end,
            },

            gui.Panel{
                width = "100%",
                height = "100%-110",
                flow = "vertical",
                vscroll = true,
                rpad = 12,
                borderBox = true,
                create = function(element)
                    ui.list = element
                    RefreshGames()
                    if mode == "gate" then
                        RefreshResumeState()
                    end
                end,
            },

            --error line for rejected roster requests (join on a full game, a
            --hero already in another party, etc).
            gui.Label{
                fontSize = 16,
                color = "#ff8888",
                width = "100%",
                height = 22,
                textAlignment = "center",
                text = "",
                create = function(element)
                    ui.error = element
                end,
                clearError = function(element)
                    element.text = ""
                end,
                showError = function(element, message)
                    element.text = tostring(message)
                    element:ScheduleEvent("clearError", 5)
                end,
            },

            --hidden while a party view is open (RefreshGames collapses it);
            --leaving the party is the way back to the lists.
            gui.Panel{
                width = "auto",
                height = "auto",
                halign = "center",
                valign = "bottom",
                flow = "horizontal",
                create = function(element)
                    ui.controls = element
                end,
                children = controls,
            },
        }
    end

    gateScene = LocationScene(CityLocation("gate"), CARD_WIDTH_LIST.gate, PartyBoard("gate"))
    gateScene:SetClass("collapsed", true)
    dangerScene = LocationScene(CityLocation("danger"), CARD_WIDTH_LIST.danger, PartyBoard("danger"))
    dangerScene:SetClass("collapsed", true)

    --Hides the town's own furniture while a scene is up.
    local ApplyLocationMode = function()
        local inLocation = m_locationId ~= nil
        for _,p in ipairs({ townViewport, townPlaque, heroStrip }) do
            if p ~= nil and p.valid then
                p:SetClass("collapsed", inLocation)
            end
        end
    end

    --silent: closed only to be rebuilt (the rail resized), so no analytics.
    CloseLocation = function(silent)
        if m_locationId == nil then
            return
        end
        if m_locationOpenedAt ~= nil and not silent then
            EotwAnalytics.Track("eotw_location_close", {
                location = m_locationId,
                seconds = math.floor(dmhub.Time() - m_locationOpenedAt),
            })
            m_locationOpenedAt = nil
        end
        for _,scene in ipairs({ gateScene, dangerScene }) do
            if scene ~= nil and scene.valid then
                scene:SetClass("collapsed", true)
            end
        end
        if m_guildScene ~= nil and m_guildScene.valid then
            m_guildScene:DestroySelf()
        end
        m_guildScene = nil
        if m_innScene ~= nil and m_innScene.valid then
            m_innScene:DestroySelf()
        end
        m_innScene = nil
        if m_marketScene ~= nil and m_marketScene.valid then
            m_marketScene:DestroySelf()
        end
        m_marketScene = nil
        if m_hallScene ~= nil and m_hallScene.valid then
            m_hallScene:DestroySelf()
        end
        m_hallScene = nil
        if m_townHallScene ~= nil and m_townHallScene.valid then
            m_townHallScene:DestroySelf()
        end
        m_townHallScene = nil
        for _,scene in pairs(m_buildingScenes) do
            if scene.valid then
                scene:DestroySelf()
            end
        end
        m_buildingScenes = {}
        m_locationId = nil
        ApplyLocationMode()
    end

    --silent: reopened after a rebuild (the rail resized), so no analytics.
    --The Forge's siege beginning (EotwLeads.PlaySiegeEvent), over the open
    --building site: arriving is true for a player who has just walked in,
    --false for one who was here when the portal opened. When it is over the
    --site reopens as the siege, then the siege banner. Returns false, playing
    --nothing, when no hero is at home. A field, not a local: this function
    --is at Lua's 200-local limit.
    EncounterOfTheWeek.PlayForgeSiege = function(arriving)
        local scene = m_buildingScenes.greatforge
        if m_locationId ~= "greatforge" or scene == nil or not scene.valid then
            return false
        end
        return EotwLeads.PlaySiegeEvent(resultPanel, {
            arriving = arriving,
            backdrop = scene,
            aspect = Rail.ContentWidth() / panelHeight,
            art = GREAT_FORGE_SCENES.siege.art,
            artAspect = GREAT_FORGE_SCENES.siege.aspect,
            onDone = function()
                if mod.unloaded or resultPanel == nil or not resultPanel.valid then
                    return
                end
                if m_locationId == "greatforge" then
                    CloseLocation(true)
                    OpenLocation("greatforge", true)
                end
                EotwDowntime.UI.ShowBanner(resultPanel, T("downtime.projects.build_great_forge.siege_banner"),
                    T("downtime.projects.build_great_forge.siege_subtitle"), nil, nil, "malice")
            end,
        })
    end

    OpenLocation = function(id, silent)
        if m_locationId == id or locationHost == nil or not locationHost.valid then
            return
        end
        CloseLocation()
        m_locationId = id
        if not silent then
            m_locationOpenedAt = dmhub.Time()
            EotwAnalytics.Track("eotw_location_open", { location = id })
        end
        if id == "gate" then
            gateScene:SetClass("collapsed", false)
            CreatorCredit.ReplayFade(gateScene)
            --re-check the resume row too: the lookup made when the screen
            --was built can come back empty if the lobby was not ready yet.
            RefreshResumeState()
            RefreshGames()
            --pick up encounter modules published since the town opened (a
            --community Encounter of the Week needs its backstory from it).
            EncounterOfTheWeek.RefreshPool(function()
                if not mod.unloaded and resultPanel ~= nil and resultPanel.valid then
                    RefreshGames()
                end
            end)
        elseif id == "danger" then
            dangerScene:SetClass("collapsed", false)
            CreatorCredit.ReplayFade(dangerScene)
            RefreshGames()
            FetchDangerStats()
            --the encounters on offer come from the pool: catch new ones.
            EncounterOfTheWeek.RefreshPool(function()
                if not mod.unloaded and resultPanel ~= nil and resultPanel.valid then
                    RefreshGames()
                end
            end)
            if dmhub.GetSettingValue("eotw:provingPitsIntroAccepted") ~= true then
                EncounterOfTheWeek.ShowProvingPitsIntro()
            end
        elseif id == "guild" then
            m_guildScene = LocationScene(CityLocation("guild"), 860, EotwRoster.GuildPanel(resultPanel),
                --the guild's project under way, if any, in the space on the left.
                EotwDowntime.ProjectSidePanel(resultPanel, "expand-guild", 620))
            locationHost:AddChild(m_guildScene)
        elseif id == "inn" then
            m_innScene = LocationScene(CityLocation("inn"), 820, EotwDowntime.InnPanel(resultPanel, function(where)
                OpenLocation(where)
            end),
                --the hunt for the Arcane Market, while it is under way.
                EotwDowntime.ProjectSidePanel(resultPanel, "find-arcane-market", 620))
            locationHost:AddChild(m_innScene)
            EotwRoster.Refresh()
        elseif id == "market" then
            m_marketScene = LocationScene(CityLocation("market"), 820, EotwMarket.MarketPanel(resultPanel))
            locationHost:AddChild(m_marketScene)
            EotwRoster.Refresh()
        elseif id == "hall" then
            --the Construction until the town has built the Hall, then the Hall.
            local loc = CityLocation("hall")
            if EotwRoster.HallBuilt() then
                loc.scene = HALL_SCENE
                m_hallScene = LocationScene(loc, 900, EotwRoster.HallPanel(resultPanel))
            else
                loc.scene = CONSTRUCTION_SCENE
                m_hallScene = LocationScene(loc, 820, EotwDowntime.ConstructionPanel(resultPanel))
            end
            locationHost:AddChild(m_hallScene)
            EotwRoster.Refresh()
        elseif id == "townhall" then
            --the building site until the town has built it, then the Town Hall.
            local loc = CityLocation("townhall")
            if EotwRoster.TownHallBuilt() then
                loc.scene = TOWN_HALL_SCENES.built
                m_townHallScene = LocationScene(loc, 900, EotwTownHall.Panel(resultPanel))
            else
                loc.scene = TOWN_HALL_SCENES.site
                m_townHallScene = LocationScene(loc, 820, EotwDowntime.TownHallConstructionPanel(resultPanel))
            end
            locationHost:AddChild(m_townHallScene)
            EotwRoster.Refresh()
        elseif id == "traininggrounds" then
            --the building site until the town has built it, then the
            --Training Grounds, where heroes Level up.
            local loc = CityLocation("traininggrounds")
            if EotwRoster.TrainingGroundsBuilt() then
                loc.scene = TRAINING_GROUNDS_SCENES.built
                m_buildingScenes.traininggrounds = LocationScene(loc, 860, EotwTrainingGrounds.Panel(resultPanel))
            else
                loc.scene = TRAINING_GROUNDS_SCENES.site
                m_buildingScenes.traininggrounds = LocationScene(loc, 820, EotwDowntime.TrainingGroundsConstructionPanel(resultPanel))
            end
            locationHost:AddChild(m_buildingScenes.traininggrounds)
            EotwRoster.Refresh()
        elseif id == "greatforge" then
            --the building site until the town has built it, under siege
            --from half way. Built, it is the workshop (EotwForge.lua), and
            --Giddlebrick decides who may use it.
            local loc = CityLocation("greatforge")
            local built = EotwRoster.GreatForgeBuilt()
            if built then
                loc.scene = GREAT_FORGE_SCENES.built
                local forgeOpts = { backdrop = GREAT_FORGE_SCENES.built.art }
                local function closeForge()
                    if m_locationId == "greatforge" then
                        CloseLocation()
                    end
                end
                --the finished project and its Tribute stay on the left,
                --as the construction showed them.
                m_buildingScenes.greatforge = LocationScene(loc, 860, EotwForge.Panel(resultPanel, forgeOpts, closeForge),
                    EotwDowntime.GreatForgeSiegeSide(resultPanel, 620))
                locationHost:AddChild(m_buildingScenes.greatforge)
                EotwForge.OnOpen(resultPanel, forgeOpts, closeForge)
            elseif EotwDowntime.SiegeActive("build-great-forge") and not EotwDowntime.SiegeSeen()
                and EotwLeads.CanPlaySiegeEvent() then
                --the first visit since the portal opened: the building site
                --as it was, then the moment it opens; that reopens this as
                --the siege (EncounterOfTheWeek.PlayForgeSiege).
                loc.scene = GREAT_FORGE_SCENES.site
                m_buildingScenes.greatforge = LocationScene(loc, 820, EotwDowntime.GreatForgeConstructionPanel(resultPanel))
                locationHost:AddChild(m_buildingScenes.greatforge)
                EncounterOfTheWeek.PlayForgeSiege(true)
            elseif EotwDowntime.SiegeActive("build-great-forge") then
                --the siege: its fight's party board is the card, the project
                --(closed to rolls) and the Tribute are on the left.
                loc.scene = GREAT_FORGE_SCENES.siege
                m_partyUI.forge = {}
                m_buildingScenes.greatforge = LocationScene(loc, CARD_WIDTH_LIST.forge, PartyBoard("forge"), gui.Panel{
                    width = "auto",
                    height = "auto",
                    --a party view's wide card covers this side.
                    sceneCompact = function(element, compact)
                        element:SetClass("collapsed", compact)
                    end,
                    EotwDowntime.GreatForgeSiegeSide(resultPanel, 620),
                })
                locationHost:AddChild(m_buildingScenes.greatforge)
                RefreshGames()
                --the fight comes from the pool: catch it if it is new.
                EncounterOfTheWeek.RefreshPool(function()
                    if not mod.unloaded and resultPanel ~= nil and resultPanel.valid then
                        RefreshGames()
                    end
                end)
                --the moment the portal opened, for a player who was not here
                --for it (the hero whose roll opened it saw it then).
                if not EotwDowntime.SiegeSeen() then
                    EotwDowntime.MarkSiegeSeen()
                    EotwDowntime.UI.ShowBanner(resultPanel, T("downtime.projects.build_great_forge.siege_banner"), T("downtime.projects.build_great_forge.siege_subtitle"), nil, nil, "malice")
                end
            else
                loc.scene = GREAT_FORGE_SCENES.site
                m_buildingScenes.greatforge = LocationScene(loc, 820, EotwDowntime.GreatForgeConstructionPanel(resultPanel))
                locationHost:AddChild(m_buildingScenes.greatforge)
                --the first visit while it is still being planned:
                --Giddlebrick of the Tinkerer's Guild greets the heroes.
                local state = EotwDowntime.GetProject("build-great-forge")
                if state ~= nil and not EotwLeads.MetGiddlebrick()
                    and (tonumber(state.points) or 0) < 0.5 * (tonumber(state.goal) or 0) then
                    EotwLeads.ShowGiddlebrickIntro(resultPanel)
                end
            end
            EotwRoster.Refresh()
        elseif id == "temple" then
            --the ruin until the town has restored it; then the Temple of Saint Llewellyn.
            local loc = CityLocation("temple")
            if EotwRoster.TempleBuilt() then
                loc.scene = TEMPLE_SCENES.built
                m_buildingScenes.temple = LocationScene(loc, 860, EotwTemple.Panel(resultPanel))
            else
                loc.scene = TEMPLE_SCENES.site
                m_buildingScenes.temple = LocationScene(loc, 820, EotwDowntime.TempleConstructionPanel(resultPanel))
            end
            locationHost:AddChild(m_buildingScenes.temple)
            EotwRoster.Refresh()
        end
        ApplyLocationMode()
    end

    --Town chat + who is in town: the bottom section of the social rail,
    --which sizes it (see EotwSocialRail.lua).
    chatPanel = gui.Panel{
        width = "100%",
        height = "100%",
        flow = "vertical",

        gui.Label{
            text = string.upper(T("eotw.chat.title")),
            fontSize = 15,
            bold = true,
            color = "#d9b56a",
            width = "94%",
            height = 34,
            halign = "center",
            textAlignment = "left",
            create = function(element)
                chatTitleLabel = element
            end,
        },

        --in a party view the title gives way to Town Chat | Game Chat tabs.
        gui.Panel{
            classes = { "collapsed" },
            width = "94%",
            height = 34,
            halign = "center",
            vmargin = 6,
            flow = "horizontal",
            styles = {
                {
                    selectors = { "chatTab" },
                    bgcolor = "#ffffff0e",
                    borderWidth = 1,
                    borderColor = "#8f8a7f88",
                    opacity = 0.7,
                },
                {
                    selectors = { "chatTab", "hover" },
                    borderColor = "#e6dcc6",
                    opacity = 1,
                },
                {
                    selectors = { "chatTab", "selected" },
                    bgcolor = "#5a4a2acc",
                    borderColor = "#f6ead0",
                    opacity = 1,
                },
            },
            create = function(element)
                chatTabRow = element
            end,
            ChatTab("town", T("eotw.chat.tab_town")),
            ChatTab("game", T("eotw.chat.tab_game")),
        },

        gui.Label{
            text = "",
            fontSize = 16,
            color = Styles.textColor,
            opacity = 0.7,
            width = "94%",
            height = 24,
            halign = "center",
            textAlignment = "left",
            textWrap = false,
            textOverflow = "ellipsis",
            ---@type {people: EotwTagNameListPerson[]}
            data = { people = {} },
            create = function(element)
                presenceLabel = element
                RefreshPresence()
            end,
            hover = function(element)
                local people = element.data.people
                if #people == 0 then
                    return
                end
                element.tooltip = gui.TooltipFrame(gui.Panel{
                    width = 360,
                    height = "auto",
                    flow = "horizontal",
                    wrap = true,
                    children = EotwPlayerTags.NameList(nil, people, { fontSize = 16, color = Styles.textColor, rowHeight = 22, badgeMaxWidth = 160 }),
                }, { halign = "left", valign = "center" })
            end,
        },

        gui.Panel{
            width = "94%",
            height = "100%-140",
            halign = "center",
            flow = "vertical",
            vscroll = true,
            rpad = 12,
            borderBox = true,
            vmargin = 8,
            create = function(element)
                chatMessagesPanel = element
                RefreshChat()
            end,
            moveToBottom = function(element)
                if m_chatStickBottom then
                    element.vscrollPosition = 0
                end
            end,
            scroll = function(element)
                if dmhub.Time() < (Rail.chatSettleUntil or 0) then
                    return
                end
                m_chatStickBottom = element.vscrollPosition <= 0.02
            end,
        },

        --error line for rejected sends (rate limit etc).
        gui.Label{
            fontSize = 15,
            color = "#ff8888",
            width = "94%",
            height = 20,
            halign = "center",
            text = "",
            create = function(element)
                chatErrorLabel = element
            end,
            clearError = function(element)
                element.text = ""
            end,
            showError = function(element, message)
                element.text = message
                element:ScheduleEvent("clearError", 5)
            end,
        },

        gui.Input{
            width = "94%",
            height = 34,
            halign = "center",
            vmargin = 6,
            fontSize = 18,
            placeholderText = T("eotw.chat.placeholder"),
            characterLimit = 400,
            create = function(element)
                chatInput = element
            end,
            change = function(element)
                local text = (element.text or ""):match("^%s*(.-)%s*$")
                if text == "" or m_conn == nil then
                    return
                end
                element.text = ""
                --on the Game Chat tab the send targets that party's channel.
                local args = { text = text }
                if m_viewGameid ~= nil and m_chatTab == "game" then
                    args.gameid = m_viewGameid
                end
                m_conn:Request{
                    action = "chat",
                    args = args,
                    error = function(message)
                        if chatErrorLabel ~= nil and chatErrorLabel.valid then
                            chatErrorLabel:FireEvent("showError", message)
                        end
                    end,
                }
            end,
        },
    }

    --The chat shows whenever the social rail is open; hiding it (collapsing
    --the rail) forgets the dividers, so the next look places them afresh.
    local SetChatOpen = function(open)
        m_chatOpen = open
        m_chatDividers = {}
        m_chatStickBottom = true
        RefreshChat()
    end

    --One party as the social rail shows it (in Public Games, or as what a
    --friend is doing): its encounter, a line of detail, and the buttons the
    --boards would offer us.
    Rail.DescribeGame = function(gameid, record)
        local member = IsMemberOf(record)
        local isOpen = record.status == "open"
        local filled = record.slotsFilled or 0
        local total = math.min(record.slotsTotal or MAX_HEROES, MAX_HEROES)
        local encounter = record.name or "?"
        if type(record.encounter) == "string" and record.encounter ~= "" then
            encounter = EncounterOfTheWeek.WithModeSuffix(record, EncounterOfTheWeek.EncounterDisplayName(record.encounter))
        end
        local public = record.public == true
        local slots = { host = record.hostName or "?", filled = filled, total = total }
        local detail = cond(public, T("eotw.rail.party_detail_public", slots), T("eotw.rail.party_detail_private", slots))
        --a public party's tag ("Beginners Welcome") and a voice party's Voice
        --tag, when it has them. The rail gives them a line of their own: they
        --get cut off at the end of detail. (detail already says private.)
        ---@type string|nil
        local tag = nil
        if (public and record.partyTag ~= nil) or PartyChoice.Voice(record) then
            if public then
                tag = trim(PartyChoice.NameSuffix(record, "eotw.party.row_tag_private"))
            else
                tag = PartyChoice.VoiceTag()
            end
            if tag == "" then
                tag = nil
            end
        end

        local buttons = {}
        local joinable = false
        if member then
            buttons[#buttons+1] = { text = T("eotw.rail.open_button"), click = function() Rail.ShowParty(gameid, record) end }
        elseif isOpen then
            if public and filled < total then
                joinable = true
                buttons[#buttons+1] = { text = T("eotw.rail.join_button"), click = function()
                    Rail.ShowParty(gameid, record, true)
                    JoinGame(gameid)
                end }
            end
        else
            --under way: joining opens its view to pick the heroes to bring.
            --Watching a public party lets us straight in; a private party's
            --host is asked first.
            local late = Late.Of(record)
            if late ~= nil then
                joinable = true
                if late == "join" then
                    buttons[#buttons+1] = { text = cond(public, T("eotw.rail.join_button"), T("eotw.rail.ask_join_button")), click = function()
                        Rail.ShowParty(gameid, record)
                    end }
                end
                if PartyChoice.Watchable(record) then
                    buttons[#buttons+1] = { text = cond(public, T("eotw.rail.watch_button"), T("eotw.rail.ask_watch_button")), click = function()
                        Late.Send(gameid, "observe")
                        Rail.ShowParty(gameid, record)
                    end }
                end
            end
        end
        return { encounter = encounter, detail = detail, tag = tag, buttons = buttons, member = member, joinable = joinable }
    end

    --Into a party's board (the Gate's or the Proving Pits') and its view.
    --listOnly opens the board alone (a Join opens the view once it lands).
    Rail.ShowParty = function(gameid, record, listOnly)
        OpenLocation(EncounterOfTheWeek.PARTY_LOCATIONS[PartyMode(record)] or "gate")
        if not listOnly then
            OpenGameView(gameid)
        end
    end

    --The rail opened or collapsed: the stage takes the rest of the screen,
    --and the scenes (built to the stage's width) are rebuilt.
    Rail.Relayout = function()
        if Rail.stage == nil or not Rail.stage.valid then
            return
        end
        Rail.stage.selfStyle.width = Rail.ContentWidth()
        Rail.FitMap()
        ApplyPan()
        local openId = m_locationId
        CloseLocation(true)
        for _,mode in ipairs(PARTY_MODES) do
            m_partyUI[mode] = {}
        end
        if gateScene ~= nil and gateScene.valid then
            gateScene:DestroySelf()
        end
        if dangerScene ~= nil and dangerScene.valid then
            dangerScene:DestroySelf()
        end
        gateScene = LocationScene(CityLocation("gate"), CARD_WIDTH_LIST.gate, PartyBoard("gate"))
        gateScene:SetClass("collapsed", true)
        dangerScene = LocationScene(CityLocation("danger"), CARD_WIDTH_LIST.danger, PartyBoard("danger"))
        dangerScene:SetClass("collapsed", true)
        locationHost:AddChild(gateScene)
        locationHost:AddChild(dangerScene)
        if openId ~= nil then
            OpenLocation(openId, true)
        end
    end

    resultPanel = gui.Panel{
        id = "encounterOfTheWeekScreen",
        classes = { "framedPanel" },
        floating = true,
        width = panelWidth,
        height = panelHeight,
        uiscale = uiscale,
        halign = "center",
        valign = "center",
        flow = "none",
        bgimage = "panels/square.png",
        bgcolor = "#0b0907",
        styles = {
            Styles.Default,
            Styles.Panel,
            --The opening cross-fade. The screen is BUILT carrying
            --"eotwOpening" (so it starts invisible with no transition to
            --play), and the veil sheds the class once the build has
            --settled; this rule's transitionTime is what the ramp back to
            --full opacity then runs over. See CreateLoadingVeil.
            {
                selectors = { "framedPanel", "eotwOpening" },
                opacity = 0,
                transitionTime = VEIL_CROSSFADE_SECONDS,
            },
        },

        captureEscape = true,
        --Above the titlescreen's own escape (3) and below the hero builder
        --(5, see EotwBuilder.lua), which mounts over this screen. The town's
        --dialogs sit at EXIT_MODAL_DIALOG.
        escapePriority = 4,
        escape = function(element)
            --close the topmost town panel first: an open location, then
            --the town itself.
            if m_locationId ~= nil then
                CloseLocation()
                return
            end
            element:FireEvent("closeEncounterOfTheWeek")
        end,

        closeEncounterOfTheWeek = function(element)
            element:DestroySelf()
        end,

        --Entering a game raises the titlescreen's loading screen, but this
        --screen is a FLOATING sibling of it on the titlescreen root, so it
        --kept drawing on top of the loading art -- and stayed there until
        --C# deactivated the whole titlescreen a second after the load
        --finished. So hide it for the load -- but only once the loading
        --screen has finished dissolving in, otherwise the player watches
        --this screen vanish first and the art fade in over the bare
        --titlescreen. Hidden panels still receive events, so we can come
        --back. And hidden, never destroyed: SweepStaleScreen uses a
        --surviving screen on the root as the record that the player was
        --here when they left, and replaces it with a live one on return.
        data = {
            loadingUp = false,
        },

        beginLoading = function(element)
            element.data.loadingUp = true
            pcall(EotwAnalytics.TownClosed, "enter_game")
            element:ScheduleEvent("hideBehindLoadingScreen", LOADING_SCREEN_FADE_IN_SECONDS)
        end,

        hideBehindLoadingScreen = function(element)
            --a return that completed inside the fade window leaves us
            --visible on purpose; don't hide behind a screen that is gone.
            if not element.data.loadingUp then
                return
            end
            element:SetClass("hidden", true)
        end,

        --Safety net for a return that does NOT reload the titlescreen
        --codemods: the sweep would never run and this screen would stay
        --hidden forever (ShowScreen no-ops while it is alive).
        returnFromGameComplete = function(element)
            element.data.loadingUp = false
            element:SetClass("hidden", false)
            --a stale screen from an unloaded generation is about to be swept
            --and replaced; the replacement reports the visit.
            if not mod.unloaded then
                AnalyticsTownOpened()
            end
        end,

        --Keep our roster records alive: the city expires a game 5 minutes
        --after its last heartbeat, so while this screen is open we beat
        --every game we host or occupy (well inside the 60s cadence the
        --server expects).
        thinkTime = 30,
        think = function(element)
            --Self-heal a terminally closed connection: the C# side never
            --reconnects a Close()d connection, so open a fresh one and
            --rebind our watchers to it. (Transient drops reconnect on
            --their own and never reach the "closed" status.)
            if m_conn ~= nil and lobbiesApi ~= nil and m_conn.status == "closed" then
                m_conn = lobbiesApi:Connect(LOBBY_ID, EotwRoster.CityOptions())
                EotwRoster.Attach(m_conn)
                m_initialGameStatus = nil
                if AttachMonitors ~= nil then
                    AttachMonitors()
                end
                RefreshAll()
            end
            if m_conn == nil or not m_conn.connected then
                return
            end
            CityLeaves.Flush()
            local games = m_conn:GetPath("/state/games")
            if games == nil then
                return
            end
            local myUserid = dmhub.loginUserid
            for gameid,record in pairs(games) do
                if record.hostUserid == myUserid or (record.players ~= nil and record.players[myUserid] ~= nil) then
                    m_conn:Request{
                        action = "heartbeat",
                        args = { gameid = gameid },
                    }
                end
            end
        end,

        --fires on DestroySelf and on titlescreen teardown alike; the C#
        --side drops its handler refs and closes the shared connection.
        destroy = function(element)
            dmhub.SetSteamJoinTarget(nil)
            if m_conn ~= nil then
                EotwRoster.Detach(m_conn)
                m_conn:Disconnect()
                m_conn = nil
            end
            --a no-op when the town already closed for a game load; skipped
            --for a stale screen swept on return (its generation is unloaded).
            if not mod.unloaded then
                pcall(EotwAnalytics.TownClosed, "close")
            end
        end,

        --the stage: the town, left of the social rail.
        gui.Panel{
            floating = true,
            halign = "left",
            valign = "top",
            width = Rail.ContentWidth(),
            height = "100%",
            flow = "none",
            create = function(element)
                Rail.stage = element
            end,

            --the map, pannable by dragging anywhere that is not a location.
            gui.Panel{
                floating = true,
                width = "100%",
                height = "100%",
                halign = "center",
                valign = "center",
                flow = "none",
                clip = true,
                bgimage = "panels/square.png",
                --must be opaque: a clip panel whose own background is fully
                --transparent hides all of its children.
                bgcolor = "black",
                draggable = true,
                dragMove = false,
                dragThreshold = 4,
                --Keep the normal cursor while draggable so panning doesn't show the
                --"forbidden" drag cursor (a draggable panel with no drop target).
                hoverCursor = "default",
                styles = townStyles,
                create = function(element)
                    townViewport = element
                end,
                events = {
                    press = function(element)
                        m_dragStartX = m_panX
                        m_dragStartY = m_panY
                    end,
                    dragging = function(element)
                        local dd = element.dragDelta
                        m_panX = m_dragStartX - dd.x
                        m_panY = m_dragStartY - dd.y
                        ApplyPan()
                    end,
                },

                gui.Panel{
                    floating = true,
                    halign = "left",
                    valign = "top",
                    width = mapW,
                    height = mapH,
                    flow = "none",
                    bgimage = CITY_MAP_IMAGE,
                    bgcolor = "white",
                    interactable = false,
                    create = function(element)
                        mapPanel = element
                        ApplyPan()
                    end,
                },
                --the nodes ride on their own layer over the map, moved with it
                --(the map image panel is not interactable, so its children
                --would not be either).
                gui.Panel{
                    floating = true,
                    halign = "left",
                    valign = "top",
                    width = mapW,
                    height = mapH,
                    flow = "none",
                    create = function(element)
                        nodeLayer = element
                        ApplyPan()
                    end,
                    children = nodes,
                },
            },

            --top-left: the way back to the titlescreen, then the town's name
            --plaque, who is here, and the connection state. Collapsed together
            --while a scene (with its own back button) is up.
            gui.Panel{
                floating = true,
                halign = "left",
                valign = "top",
                hmargin = 20,
                vmargin = 20,
                width = 440,
                height = "auto",
                flow = "vertical",
                create = function(element)
                    townPlaque = element
                end,

                BackButton(T("eotw.town.back_to_title"), function(element)
                    element:FireEventOnParents("closeEncounterOfTheWeek")
                end),

                gui.Panel{
                    classes = { "eotwPlaque" },
                    tmargin = 12,
                    width = 440,
                    height = "auto",
                    flow = "vertical",
                    styles = townStyles,
                    gui.Label{
                        text = T("eotw.town.plaque_name"),
                        fontSize = 40,
                        bold = true,
                        color = "#f6ead0",
                        width = "auto",
                        height = "auto",
                    },
                    gui.Label{
                        text = T("eotw.town.plaque_subtitle"),
                        fontSize = 18,
                        italics = true,
                        color = "#c9bfa9",
                        width = "auto",
                        height = "auto",
                    },
                    gui.Label{
                        fontSize = 16,
                        color = "#c9bfa9",
                        width = "100%",
                        height = "auto",
                        tmargin = 6,
                        text = "",
                        data = { seen = nil },
                        thinkTime = 1,
                        think = function(element)
                            if m_conn == nil then
                                return
                            end
                            local presence = m_conn:GetPath("/presence")
                            --Presence is everyone connected to the city, and
                            --a party's host stays connected during its game
                            --(the late-join watcher), so split out anyone in
                            --a game that has started.
                            local adventuring = {}
                            for _,record in pairs(m_conn:GetPath("/state/games") or {}) do
                                if type(record) == "table" and record.status ~= "open" then
                                    if record.hostUserid ~= nil then
                                        adventuring[record.hostUserid] = true
                                    end
                                    for userid,_ in pairs(record.players or {}) do
                                        adventuring[userid] = true
                                    end
                                end
                            end
                            local n = 0
                            local away = 0
                            for userid,_ in pairs(presence or {}) do
                                n = n + 1
                                if adventuring[userid] then
                                    away = away + 1
                                end
                            end
                            --we are always present ourselves, so 0 means the
                            --snapshot has not arrived yet: stay blank until it does.
                            if n == 0 then
                                element.text = ""
                                return
                            end
                            local inTown = TP("eotw.town.plaque_adventurers", n - away)
                            if away == 0 then
                                element.text = inTown
                            else
                                element.text = T("eotw.town.plaque_counts", {
                                    town = inTown,
                                    away = TP("eotw.town.plaque_away", away),
                                })
                            end
                        end,
                    },
                    --connection status line (blank while healthy).
                    gui.Label{
                        fontSize = 16,
                        color = "#ffcc66",
                        width = "100%",
                        height = "auto",
                        create = function(element)
                            statusLabel = element
                            RefreshStatus()
                        end,
                    },
                },
            },

            heroStrip,

            --the open location's full-screen scene, over the town (the social
            --rail stays beside it; see OpenLocation).
            gui.Panel{
                floating = true,
                width = "100%",
                height = "100%",
                flow = "none",
                create = function(element)
                    locationHost = element
                end,
                gateScene,
                dangerScene,
            },
        },

        --friends, public games and the chat, down the right edge.
        EotwSocialRail.Create{
            height = panelHeight,
            created = function(panel)
                Rail.panel = panel
            end,
            conn = function()
                return m_conn
            end,
            chat = chatPanel,
            DescribeGame = Rail.DescribeGame,
            OnWidthChanged = function(width)
                Rail.width = width
                Rail.Relayout()
            end,
            OnChatShown = function(shown)
                SetChatOpen(shown)
            end,
            --a resize keeps the newest messages in view (unless the player
            --scrolled up to read). The first sizing always lands on them: the
            --list laid out before it reports a scroll at the top, which reads
            --as the player having scrolled away.
            OnChatResized = function()
                if not Rail.chatPlaced then
                    Rail.chatPlaced = true
                    m_chatStickBottom = true
                end
                if chatMessagesPanel ~= nil and chatMessagesPanel.valid and m_chatStickBottom then
                    Rail.chatSettleUntil = dmhub.Time() + 0.5
                    chatMessagesPanel.vscrollPosition = 0
                    chatMessagesPanel:ScheduleEvent("moveToBottom", 0.05)
                    chatMessagesPanel:ScheduleEvent("moveToBottom", 0.3)
                end
            end,
            ChatUnread = function()
                return m_conn ~= nil and ChatUnread("town", m_conn:GetPath("/chat"))
            end,
            CloseTown = function()
                if resultPanel ~= nil and resultPanel.valid then
                    resultPanel:FireEvent("closeEncounterOfTheWeek")
                end
            end,
        },

        --watches for the moment to play the Blue Fish Inn's reveal.
        gui.Panel{
            floating = true,
            width = 1,
            height = 1,
            interactable = false,
            thinkTime = 0.5,
            think = function(element)
                TryAcceptInvite()
                MaybeShowWelcome()
                MaybePlayInnReveal()
                ApplyLocationVisibility()
                RevealFoundLocations()
                WatchCommunityProjects()
                for _, reveal in ipairs(m_buildingReveals) do
                    reveal()
                end
                EotwRoster.AnnounceReturns(resultPanel)
                EotwPlayerTags.AnnounceEarned(resultPanel)
                --the beta survey waits for the inn's reveal to finish.
                if not m_innRevealActive then
                    MaybeShowSurvey()
                end
            end,
        },

        --Voice chat for a voice party we belong to while it forms (and in
        --the moments between its launch and our entering the game, whose
        --call it is: the call carries on into the game). DiscordVoice keeps
        --the call only while this keeps asking, so leaving the party or the
        --town ends it. (Inline: CreateScreen is at Lua's 200-local limit.)
        gui.Panel{
            floating = true,
            width = 1,
            height = 1,
            interactable = false,
            thinkTime = 0.5,
            think = function(element)
                local voice = rawget(_G, "DiscordVoice")
                if voice == nil then
                    return
                end
                local partyid = nil
                if m_conn ~= nil and m_conn.connected then
                    local carried = voice.CarriedGameId()
                    for gameid,record in pairs(m_conn:GetPath("/state/games") or {}) do
                        if PartyChoice.Voice(record) and IsMemberOf(record) and (record.status == "open" or gameid == carried) then
                            if partyid == nil or gameid == m_viewGameid then
                                partyid = gameid
                            end
                        end
                    end
                end
                voice.SetPartyVoice(partyid)
            end,
        },

        --keeps our forming party advertised as our Steam "Join Game".
        gui.Panel{
            floating = true,
            width = 1,
            height = 1,
            interactable = false,
            thinkTime = 3,
            think = function(element)
                PushSteamJoinTarget()
            end,
        },

        --continue a series: the player chose "Continue to Part N" on the
        --victory screen (eotw:continueSeries, set by the game codemod). Once
        --the city says that part is open (the win has reached it) and nothing
        --else is on screen, Form a Party opens on it. A choice older than
        --CONTINUE_SERIES_SECONDS is dropped: the win never arrived.
        gui.Panel{
            floating = true,
            width = 1,
            height = 1,
            interactable = false,
            thinkTime = 1,
            data = {},
            think = function(element)
                local all = {}
                pcall(function()
                    local parsed = dmhub.FromJson(dmhub.GetSettingValue("eotw:continueSeries"))
                    if type(parsed) == "table" and parsed.success and type(parsed.result) == "table" then
                        all = parsed.result
                    end
                end)
                local pending = all[dmhub.loginUserid]
                if type(pending) ~= "table" or type(pending.key) ~= "string" then
                    return
                end
                local drop = function()
                    all[dmhub.loginUserid] = nil
                    dmhub.SetSettingValue("eotw:continueSeries", dmhub.ToJson(all))
                end
                if os.time() - (tonumber(pending.at) or 0) > CONTINUE_SERIES_SECONDS then
                    printf("EotW: the party for %s was not opened: it never unlocked", pending.key)
                    drop()
                    return
                end
                --the player went straight on, so they come home to the part's
                --board (the Proving Pits or the Gate), not the town map: the
                --debrief, Form a Party and the party itself all happen there.
                --Once per choice, so backing out to the town is not undone.
                if element.data.locationFor ~= pending.at and EncounterOfTheWeek.GetEncounter(pending.key) ~= nil
                    and resultPanel ~= nil and resultPanel.valid and not resultPanel:HasClass("hidden") then
                    element.data.locationFor = pending.at
                    OpenLocation(cond(EncounterOfTheWeek.PartBoard(pending.key) == "practice", "danger", "gate"))
                end
                if EotwRoster.GetHeroes() == nil or EncounterOfTheWeek.GetEncounter(pending.key) == nil
                    or m_debriefOpen or (m_modalDialog ~= nil and m_modalDialog.valid)
                    or not EncounterOfTheWeek.PartUnlocked(pending.key) then
                    return
                end
                drop()
                ShowCreateDialog(pending.key, true)
            end,
        },
    }

    --Watch the lobby document + connection state. Handlers are dropped by
    --Disconnect (destroy above); guard panel validity anyway since C#
    --dispatches these outside the gui event flow. A function (rather than
    --inline registration) so the think's self-heal can rebind the watchers
    --after replacing a terminally closed connection.
    AttachMonitors = function()
        if m_conn == nil then
            return
        end
        m_conn:MonitorChanges(function(path)
            if mod.unloaded or resultPanel == nil or not resultPanel.valid then
                return
            end
            if path == "/" then
                RefreshAll()
                EotwRoster.Refresh()
                MaybeShowDebrief()
                MaybeShowOfferedOutcomes()
            elseif path == "/moderation" then
                --a warning or ban was just issued to (or lifted from) us:
                --the city pushes this to our own sockets only.
                EotwModeration.CheckArrival(m_conn)
            elseif string.starts_with(path, "/city/week") then
                --the week rotated: the boards re-sort the encounters, and
                --the Proving Pits may have opened (an earlier win of the
                --new past encounter counts).
                RefreshGames()
                EotwRoster.Refresh()
            elseif path == "/presence/" .. dmhub.loginUserid then
                --our presence entry carries our roster revision: a change
                --made on this or another machine re-lists the roster.
                RefreshPresence()
                EotwRoster.Refresh()
            elseif string.starts_with(path, "/chat") then
                RefreshChat()
            elseif string.starts_with(path, "/gamechat") then
                RefreshChat()
            elseif string.starts_with(path, "/presence") then
                --who is in town: the rail's friends read it.
                EotwSocialRail.CityChanged(Rail.panel)
                RefreshPresence()
            elseif string.starts_with(path, "/state") then
                --roster changes can also end a game lobby view (record
                --dropped) or change the slots on show there.
                RefreshGames()
                RefreshPresence()
            end
        end)
        m_conn:MonitorStatus(function(status)
            if mod.unloaded or resultPanel == nil or not resultPanel.valid then
                return
            end
            RefreshStatus()
            if status == "connected" then
                --first, so a banned player is sent back before anything else opens.
                EotwModeration.CheckArrival(m_conn)
                CityLeaves.Flush()
                RefreshAll()
                EotwRoster.Refresh()
                MaybeShowDebrief()
                MaybeShowOfferedOutcomes()
                --a respite or project roll the last connection did not finish.
                dmhub.Schedule(2, function()
                    if not mod.unloaded then
                        EotwDowntime.ResumePending()
                    end
                end)
            end
        end)
    end
    AttachMonitors()

    --Start streaming the picker's portraits now, while the player is
    --reading the overview and the games list, so the Add-a-Hero grid is
    --warm by the time they open it.
    resultPanel:AddChild(CreatePortraitWarmer())

    return resultPanel
end

-- stale-screen sweep --------------------------------------------------
--Returning from a game reloads the titlescreen codemods but PRESERVES the
--titlescreen's panel tree -- including any EotW screen that was open when
--the game was entered (which is always the case for a game launched from
--this screen). That surviving screen belongs to the previous codemod
--generation: its lobby connection was closed during the game switch and is
--never reopened, so every control on it fails with "Not connected to the
--lobby". Replace it with a freshly built screen, which connects anew and
--renders the current lobby state -- including the Resume/Abandon row for
--the game the player just left.
--
--m_screen is nil in a freshly loaded generation, so any screen found on
--the root here is by definition stale. If the reload happened while inside
--a real game (titlescreen hidden), rebuilding waits until we are actually
--back at the titlescreen, then gives up quietly after a few tries.
local function SweepStaleScreen(retriesLeft)
    if mod.unloaded then
        return
    end
    local root = rawget(_G, "CodexTitlescreenRoot")
    if root == nil or not root.valid then
        return
    end
    if m_screen ~= nil and m_screen.valid then
        --this generation owns a live screen; nothing stale to sweep.
        return
    end
    --A veil from the previous generation is stale by the same argument,
    --and worse than a stale screen: its scheduled build bails on
    --mod.unloaded, so left alone it sits there opaque and inert. Sweep it
    --whether or not a stale screen turned up.
    for _,ch in ipairs(root.children) do
        if ch.id == "eotwLoadingVeil" and ch.valid and ch ~= m_veil then
            ch:DestroySelf()
        end
    end

    local found = false
    for _,ch in ipairs(root.children) do
        if ch.id == "encounterOfTheWeekScreen" and ch.valid then
            found = true
        end
    end
    if not found then
        return
    end
    --"At the titlescreen" must mean the LOBBY game is the active game. The old
    --check also accepted "not in a game", which is true during a real game's
    --LOADING phase -- so the engine's mid-session hard refresh (e.g. arming
    --player-host mode) made this sweep rebuild the screen and SHOW it over the
    --game the player was still in. A real return to the titlescreen re-enters
    --the lobby game and reloads these codemods, so the sweep re-arms there.
    local atTitlescreen = false
    pcall(function() atTitlescreen = (dmhub.isLobbyGame == true) end)
    if not atTitlescreen then
        if retriesLeft > 0 then
            dmhub.Schedule(2, function()
                SweepStaleScreen(retriesLeft - 1)
            end)
        end
        return
    end
    for _,ch in ipairs(root.children) do
        if ch.id == "encounterOfTheWeekScreen" and ch.valid then
            ch:DestroySelf()
        end
    end
    EncounterOfTheWeek.ShowScreen()
end

dmhub.Schedule(1, function()
    SweepStaleScreen(5)
end)
