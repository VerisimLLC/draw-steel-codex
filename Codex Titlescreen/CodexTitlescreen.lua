
local mod = dmhub.GetModLoading()

--The titlescreen is only built on the first load (TitlescreenVersion guard
--below), but this file re-runs when the codex reloads on entering the lobby
--game. Adopt the existing root so TitlescreenHeroes.Edit/Create keep working.
local g_titlescreen = rawget(_G, "CodexTitlescreenRoot")

--Launched with --gameid: no titlescreen until we leave that game. The engine
--loads this file again then, with launchedIntoGame false.
if dmhub.launchedIntoGame then
    return
end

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

--A Local (Offline) game whose data lives on another computer cannot be
--entered from here: connecting would make the local server create a fresh
--empty game.db and serve an empty game, which bounces back to the
--titlescreen -- and once that empty db exists, hasLocalData reports the
--game as present on this machine, so the play gate never engages again.
--Every EnterGame call site must check this before entering.
local function GameHasNoLocalData(game)
    return game ~= nil and game.storage == 3 and not game.hasLocalData
end

--Horizontal alpha mask for the loading-quote banner: opaque middle, fading to
--clear over the outer 20% each side. UI blending happens in linear color space,
--so a linear alpha ramp looks like a hard edge over bright art. Each stop's
--alpha is chosen so the visible darkening follows a smoothstep instead.
local function LoadingQuoteFadeGradient()
    local fadeWidth = 0.2
    local steps = 8
    local stops = {}
    local function AddStop(position, t)
        local darkening = t * t * (3 - 2 * t)
        local alpha = 1 - (1 - darkening) ^ 2.2
        stops[#stops + 1] = {position = position, color = core.Color{r = 1, g = 1, b = 1, a = alpha}}
    end
    for i = 0, steps do
        AddStop(fadeWidth * i / steps, i / steps)
    end
    for i = steps, 0, -1 do
        AddStop(1 - fadeWidth * i / steps, i / steps)
    end
    return gui.Gradient{
        point_a = {x = 0, y = 0},
        point_b = {x = 1, y = 0},
        stops = stops,
    }
end

local function FindLobbyGame(gameid)
    if gameid == nil then
        return nil
    end
    for _, g in ipairs(lobby.games or {}) do
        if g.gameid == gameid then
            return g
        end
    end
    return nil
end

--Framed-panel modal for titlescreen messages, following the stall-modal /
--ShowPromoteLocalGameDialog pattern (gui.ShowModal() doesn't show up in the
--titlescreen's own modal stack). Used for the offline-game-on-another-
--computer explanation and for errors fired from C# via ShowTitlescreenError.
local function ShowTitlescreenMessageDialog(root, title, message)
    if root == nil or not root.valid then
        return
    end

    local modal
    modal = gui.Panel {
        floating = true,
        width = "100%",
        height = "100%",
        bgimage = "panels/square.png",
        bgcolor = "#000000b0",

        gui.Panel {
            classes = { "framedPanel" },
            styles = {
                Styles.Default,
                Styles.Panel,
            },
            bgimage = true,
            halign = "center",
            valign = "center",
            width = 640,
            height = "auto",
            minHeight = 280,
            flow = "vertical",
            vpad = 24,

            gui.Label {
                text = title,
                fontSize = 36,
                bold = true,
                width = "auto",
                height = "auto",
                halign = "center",
                valign = "top",
                color = "white",
                tmargin = 12,
            },

            gui.Label {
                text = message,
                fontSize = 20,
                width = "80%",
                height = "auto",
                halign = "center",
                textAlignment = "center",
                color = "white",
                vmargin = 16,
            },

            gui.Button {
                text = "Close",
                halign = "center",
                valign = "bottom",
                bmargin = 12,
                escapeActivates = true,
                click = function(element)
                    modal:DestroySelf()
                end,
            },
        },
    }

    root:AddChild(modal)
end

local OUT_OF_DATE_TITLE = "Update Required"
local OUT_OF_DATE_MESSAGE = "This version is out of date. You need to update to a new version."

--Blocking, quit-only dialog for builds older than the 'previous' channel in
--/AppVersions (dmhub.versionStatus.status == "unsupported"). There is no close
--and no escape: the only way out is Quit. Builds that predate
--dmhub.versionStatus see nil there and never reach this.
local function ShowOutOfDateDialog(root)
    if root == nil or not root.valid then
        return
    end

    if root.data.outOfDateDialog ~= nil and root.data.outOfDateDialog.valid then
        return
    end

    local detail = ""
    local status = dmhub.versionStatus
    if status ~= nil and status.latestVersion ~= nil then
        detail = string.format("You are running version %s. The current version is %s.", status.version, status.latestVersion)
    end

    local modal = gui.Panel {
        floating = true,
        width = "100%",
        height = "100%",
        bgimage = "panels/square.png",
        bgcolor = "#000000d0",

        gui.Panel {
            classes = { "framedPanel" },
            styles = {
                Styles.Default,
                Styles.Panel,
            },
            bgimage = true,
            halign = "center",
            valign = "center",
            width = 640,
            height = "auto",
            minHeight = 280,
            flow = "vertical",
            vpad = 24,

            gui.Label {
                text = OUT_OF_DATE_TITLE,
                fontSize = 36,
                bold = true,
                width = "auto",
                height = "auto",
                halign = "center",
                valign = "top",
                color = "white",
                tmargin = 12,
            },

            gui.Label {
                text = OUT_OF_DATE_MESSAGE,
                fontSize = 20,
                width = "80%",
                height = "auto",
                halign = "center",
                textAlignment = "center",
                color = "white",
                vmargin = 16,
            },

            gui.Label {
                classes = { cond(detail == "", "collapsed") },
                text = detail,
                fontSize = 16,
                width = "80%",
                height = "auto",
                halign = "center",
                textAlignment = "center",
                color = "#cccccc",
                bmargin = 16,
            },

            gui.Button {
                text = "Quit",
                halign = "center",
                valign = "bottom",
                bmargin = 12,
                click = function(element)
                    dmhub.QuitApplication()
                end,
            },
        },
    }

    root.data.outOfDateDialog = modal
    root:AddChild(modal)
end

--Called when the titlescreen is created and again whenever the engine's
--/AppVersions read lands (the 'appVersionStatus' event).
local function CheckAppVersion(root)
    local status = dmhub.versionStatus
    if status ~= nil and status.status == "unsupported" then
        ShowOutOfDateDialog(root)
    end
end

local OFFLINE_GAME_ELSEWHERE_TITLE = "Game Data Not On This Computer"
local OFFLINE_GAME_ELSEWHERE_MESSAGE =
    "This offline game keeps its data on the computer where it was created, " ..
    "so it can't be played from here. Open the game on that computer and " ..
    "press Invite Players to deploy it online so you can access it anywhere."

--Mirror of CodexTitleBar.lua's "dev:storepreview" setting. Settings are
--keyed by id, so re-declaring it here just gives read access to the same
--value. Gates the store banner on the selection screen along with the rest
--of the shop UI.
local g_devStorePreviewSetting = setting{
    id = "dev:storepreview",
    default = false,
    storage = "preference",
}

--Selection-screen layout when the store banner is shown: the Director/Player
--card container (normally 1200 wide = two 500-wide cards + a 200 gap) narrows
--to pull the cards closer together, shrinks, and shifts up. The banner's
--width is derived from the container's scaled width so its edges always align
--exactly with the cards' outer edges.
local g_selectionCardsBannerWidth = 1133 --500+500 cards + 133 gap (2/3 of the normal 200)
local g_selectionCardsBannerScale = 0.92
local g_selectionCardsBannerY = -86

--Selection-screen layout when Encounter of the Week is enabled: a third card
--(EotW) joins Director and Player, all three the same 500x700 card, evenly
--spaced in one row. The whole row is scaled down a little to fit, and the
--store banner (when shown) widens to match the row's scaled width, so its edges
--line up with the outer cards. In the banner layout the row sits so its gap
--above the banner equals the (scaled) gap between the cards. The container's
--scale pivots on its top edge (measured live), so its bottom edge lands at
--(1080 - 700) / 2 + y + 700 * scale; the banner's top is 1080 - bmargin 60 -
--height 200.
local g_eotwRowGap = 120
local g_eotwRowWidth = 500 * 3 + g_eotwRowGap * 2
local g_eotwRowScale = 0.8
local g_eotwRowBannerY = (1080 - 60 - 200) - g_eotwRowGap * g_eotwRowScale - 700 * g_eotwRowScale - (1080 - 700) / 2

--Whether the Encounter of the Week card (and so the three-card row) is shown:
--every user has the mode, so only whether its code is loaded matters.
--rawget rather than a bare global read: globals are strict here, so a plain
--read would raise if load order ever put this file first.
local function EotwCardEnabled()
    return rawget(_G, "EncounterOfTheWeek") ~= nil
end

--The EotW card shows a centred, unstretched slice of the Custom Campaign art
--(1920x1275): crop the width to the card's 500x700 aspect ratio.
local g_eotwCardArtAspect = 1920 / 1275
local g_eotwCardCrop = (500 / 700) / g_eotwCardArtAspect
local g_eotwCardX1 = (1 - g_eotwCardCrop) / 2
local g_eotwCardX2 = 1 - g_eotwCardX1
local g_selectionBannerWidth = math.floor(g_selectionCardsBannerWidth * g_selectionCardsBannerScale + 0.5)
local g_selectionBannerHeight = 200
local g_selectionBannerEotwWidth = math.floor(g_eotwRowWidth * g_eotwRowScale + 0.5)

--The banner art (1044x202) is drawn for the two-card banner. The wider
--three-card banner shows a centred horizontal band of it instead of stretching
--it: yFrac is the fraction of the art's height that fits, and the Hover rect
--is the same band zoomed in 2%, matching the other cards' hover zoom.
local g_storeBannerEotwYFrac = (1044 / 202) / (g_selectionBannerEotwWidth / g_selectionBannerHeight)
local g_storeBannerEotwRect = {
    x1 = 0, x2 = 1,
    y1 = (1 - g_storeBannerEotwYFrac) / 2,
    y2 = 1 - (1 - g_storeBannerEotwYFrac) / 2,
}
local g_storeBannerEotwHoverRect = {
    x1 = 0.02, x2 = 0.98,
    y1 = g_storeBannerEotwRect.y1 + 0.02 * g_storeBannerEotwYFrac,
    y2 = g_storeBannerEotwRect.y2 - 0.02 * g_storeBannerEotwYFrac,
}

--Dice sets showcased in the store banner's mini dice preview (assetids from
--the shop's Dice items). Each is rendered as its own idle-spinning preview die
--via a "#DicePreview:<assetid>:<seq>" bgimage (the same pooled mechanism the
--shop tiles use), so no shared preview scene is involved and the two sets spin
--independently. Noxa is the larger, forward-center die; Circle of Spring is
--the smaller one tucked in behind it, so the pair reads as an overlapping arc.
local g_storeBannerDiceNoxa = "62e2ade2-95a6-493b-81bb-3f9f08cc8312"
local g_storeBannerDiceCircleOfSpring = "95153059-bf2d-4dce-8a68-c3e3c007f863"

--Per-set banner art, and also the list of sets the banner features: the
--rollable d10 on the banner's right only seeds sets listed here (see
--StoreBannerRollableDiceItems), and the banner's background cross-fades to
--the seeded set's art. Keyed by the dice set assetid. The images live in
--Assets/UIImages/panels/shop/ (1044x202) and ship via import-ui-images.ps1
--+ a build, like any other UI image. The default art shows until the d10
--seeds its first set.
local g_storeBannerDefaultArt = "panels/shop/noxa-banner.png"
local g_storeBannerArtByAsset = {
    ["e1417db4-9b74-4ad4-802d-728007f7becd"] = "panels/shop/wode-banner.png",             --Heart of the Wode
    ["62e2ade2-95a6-493b-81bb-3f9f08cc8312"] = "panels/shop/noxa-banner.png",             --Noxa
    ["53110e52-aa49-466d-bdda-d80663636899"] = "panels/shop/radenwight-banner.png",       --Radenwight
    ["95153059-bf2d-4dce-8a68-c3e3c007f863"] = "panels/shop/circle-of-spring-banner.png", --Circle of Spring
    ["3989799f-b4b4-409c-b2db-9c19b1d5d043"] = "panels/shop/lightbending-banner.png",     --Lightbending
}

--Builds one spinning, drag-to-spin preview die for the store banner showcase.
--opts: assetid (dice set), size (px, square), and placement (halign/valign/x/y).
--The die idle-spins on its own (pooled preview scene); grabbing it spins it
--from the cursor via dice.SetPreviewDragging -- mirroring the shop banner die
--(CodexShopScreen's spinnable dieHit). The SetPreviewDragging call is
--pcall-guarded so a Lua-only reload against an older binary still shows the
--spinning die, just not draggable.
local function MakeStoreBannerDie(opts)
    --Key shared by the bgimage and the drag calls: "<assetid>:<seq>". The seq
    --("storebanner") only needs to keep this preview's pooled entry distinct;
    --the two dice already differ by assetid.
    local key = string.format("%s:storebanner", opts.assetid)
    return gui.Panel{
        floating = true,
        interactable = true,
        draggable = true,
        --Spin only -- never reposition the panel on drag (the die spins in place).
        dragMove = false,
        --Keep the normal cursor while draggable so it doesn't flash the
        --"forbidden" drag cursor (a draggable panel with no drop target).
        hoverCursor = "default",
        --Pooled preview RT: transparent outside the die, premultiplied alpha
        --(needs bgcolor set and blend = "premultiplied", like the shop banner die).
        bgimage = "#DicePreview:" .. key,
        bgcolor = "white",
        blend = "premultiplied",
        width = opts.size,
        height = opts.size,
        halign = opts.halign or "center",
        valign = opts.valign or "center",
        x = opts.x or 0,
        y = opts.y or 0,

        beginDrag = function(element)
            --Grabbing a banner die to spin it. deduplicate collapses a burst of
            --regrabs while fidgeting into a single event.
            track("shopTitleBannerDiceSpin", {
                assetid = opts.assetid,
                deduplicate = 5,
            })
            pcall(function() dice.SetPreviewDragging(key, true) end)
        end,
        --Release: stop feeding cursor input; the spin coasts and decays to idle.
        drag = function(element)
            pcall(function() dice.SetPreviewDragging(key, false) end)
        end,
    }
end

--The Dice shop items with banner art in g_storeBannerArtByAsset: the pool the
--banner's rollable d10 rotates through. They need not be on sale yet, so the
--featured sets can be shown ahead of their launch. Recomputed on every
--(re)seed, and returns {} until the shop items have downloaded (the
--cage's think below just retries until the pool is non-empty). Sorted by
--name (id tiebreak) so the rotation order is deterministic regardless of
--the engine's shop-item iteration order.
local function StoreBannerRollableDiceItems()
    local result = {}
    pcall(function()
        for _, item in pairs(assets.shopItems) do
            if item.itemType == "Dice" and item.assetid ~= nil and g_storeBannerArtByAsset[tostring(item.assetid)] ~= nil then
                result[#result + 1] = item
            end
        end
        table.sort(result, function(a, b)
            if a.name ~= b.name then
                return a.name < b.name
            end
            return a.id < b.id
        end)
    end)
    return result
end

--Whether the titlescreen itself is on screen at all, as opposed to having been
--dismissed into a game. Maintained alongside the titlescreen content panel's own
--'hidden' class (see the endLoading/returnFromGameComplete handlers on it), which
--is the authority on this -- so the flag cannot drift out of step with what is
--actually drawn, whatever order the loading events arrive in. Starts true because
--neither loading event fires during app startup: the titlescreen is simply up.
local g_storeBannerTitlescreenVisible = true

--Whether the store banner's rollable die should have a live resting die
--right now. The resting preview die is a real 3D object compositing over
--the whole UI, so it must be cleared whenever the banner isn't visibly on
--screen: once we leave for a game, on the games screen, while the titlescreen
--is hidden behind the character sheet, while the banner is collapsed
--(dev:storepreview off), and while a full-screen shop dialog covers it.
--
--The starting screen ("press any key") is the deliberate exception. Building a
--real 3D die costs ~350ms of main thread, and paying that on the click into the
--selection screen was the single biggest stall on the titlescreen (measured
--~450ms total, dropping to ~90ms when the die is already built). So the die is
--seeded EARLY, while the starting screen is still up and a stall is invisible,
--and simply revealed when the banner appears. That is only safe when
--dicePreviewVirtual took: it renders the resting die inside the panel instead of
--compositing it over the whole UI, so a die seeded behind the starting screen
--stays out of sight. On a binary without it we keep the old behaviour and seed
--on arrival.
local function StoreBannerDieEligible(element)
    if not element.valid then
        return false
    end
    --The resting die is a real 3D object owned by the engine's dice harness, and that
    --harness only exists while a game context is live -- on the titlescreen that is the
    --lobby game, which loads asynchronously after login. The early seed below runs behind
    --the starting screen, i.e. exactly the window where the lobby game may not be up yet,
    --and every dice call made then hits a harness that does not exist: the engine logs an
    --error and no die is ever created, yet seedBannerDie has already recorded seeded =
    --true, so the reconcile retires and the banner stays dieless for the whole session.
    --Treat "no game context" like "shop items haven't downloaded": stay ineligible and let
    --the 0.5s retry/think seed the die the moment the lobby game arrives.
    if not dmhub.inGame then
        return false
    end
    local earlySeed = element:HasClass("starting-screen") and element.data.virtualDie
    if not (element:HasClass("selection-screen") or earlySeed) then
        return false
    end
    if not g_storeBannerTitlescreenVisible then
        return false
    end
    if not g_devStorePreviewSetting:Get() then
        return false
    end
    --a white label showing its own front page hides the banner (CodexFrontPage.UseCustom)
    if element:HasClass("customFrontPage") then
        return false
    end
    if g_titlescreen ~= nil and g_titlescreen.valid and g_titlescreen:HasClass("titlescreenHidden") then
        return false
    end
    local shopOpen = false
    pcall(function() shopOpen = ShopDiceBanner.ShopScreenOpen() end)
    return not shopOpen
end

--Drives the early (behind-the-starting-screen) seed of the store banner's roll
--die. The banner is hidden until the selection screen (the king-panel styles set
--hidden = 1 until parent:selection-screen), and a hidden panel does not think --
--so the cage's own 0.5s reconcile cannot run yet, and the create-time reconcile
--is usually too early (the shop item list has not downloaded). This retries off
--the global scheduler, which keeps ticking regardless of visibility, and retires
--as soon as the die is seeded or the starting screen is over (from then on the
--banner is visible and its own think takes over).
--attemptsLeft bounds the loop so it can never tick forever (e.g. dev:storepreview
--off, so the die is never eligible). It retires early once the die is seeded, or
--once the banner has become visible on the selection screen and its own think has
--taken over. Note it must NOT retire on "not starting-screen": the titlescreen's
--state classes are applied by SetTitlescreenState in the ROOT's create, which can
--run after this cage's create, so the class is not reliably set on the first call.
local function StoreBannerEarlySeedRetry(element, attemptsLeft)
    if mod.unloaded or element == nil or not element.valid then
        return
    end
    element.data.earlySeedAttempts = (element.data.earlySeedAttempts or 0) + 1
    element:FireEvent("reconcileBannerDie")
    if element.data.seeded or element:HasClass("selection-screen") or attemptsLeft <= 0 then
        return
    end
    dmhub.Schedule(0.5, function()
        StoreBannerEarlySeedRetry(element, attemptsLeft - 1)
    end)
end

--Builds the rollable d10 for the store banner's right-side black area: an
--invisible dice-preview cage (like the shop details view's "try dice"
--cages) with a "Drag to Roll" caption. A real 3D d10 rests on the cage; a
--click or drag throws a full-screen preview roll. The FIRST seed of the
--session picks a random on-sale dice set; after that, each executed roll
--reseeds with the NEXT set in the name-sorted live-store rotation, so
--repeated rolls walk the whole catalog deterministically. Reseeds that
--are not rolls -- the banner coming back into view, too-weak drags --
--keep the current set. Every executed roll is tracked
--(shopTitleBannerDiceRoll) with the dice set that was rolled.
--
--The cage seeds/clears itself to match the banner's actual visibility (see
--StoreBannerDieEligible): the titlescreenStateChanged event fired by
--SetTitlescreenState covers screen switches instantly, the dev:storepreview
--monitor covers the banner's collapse gate, and a slow think reconciles the
--rest (shop dialogs opening/closing over the banner, the shop-item list
--arriving after the core assets download). All engine calls are
--pcall-guarded so a Lua-only reload against an older binary degrades
--gracefully rather than erroring.
local function MakeStoreBannerRollDie()
    --gui.DicePreview is the dedicated dice-preview cage panel type (the
    --DicePreview* input methods and previewPanel roll-scoping only work on
    --it); fall back to a plain panel on an older binary (Lua-only reload).
    --(gui is engine userdata, so index via pcall rather than rawget.)
    local diceCageCtor = gui.Panel
    pcall(function() diceCageCtor = gui.DicePreview or gui.Panel end)

    return gui.Panel{
        floating = true,
        halign = "right",
        valign = "center",
        rmargin = 12,
        width = 240,
        height = "100%",
        flow = "vertical",

        styles = {
            { selectors = {"bannerTryDie"}, transitionTime = 0.1 },
            { selectors = {"bannerTryDie", "hover"}, scale = 1.15, brightness = 1.25 },
        },

        diceCageCtor{
            classes = {"bannerTryDie"},
            bgimage = true,
            bgcolor = "white",
            --Oversized invisible cage: the die renders over it and anchors to
            --its world centre, so a bigger panel just widens the click/drag
            --hitbox without moving the die. Lifted slightly (negative y = up)
            --so the die sits above the caption label instead of covering it.
            width = 150,
            height = 108,
            halign = "center",
            valign = "center",
            y = -14,
            floating = true,
            draggable = true,
            dragMove = false,
            --Keep the normal cursor while draggable (no drop target), like
            --the showcase dice on the banner's left.
            hoverCursor = "default",
            --virtualDie records whether dicePreviewVirtual actually took on this
            --binary (it is pcall-guarded below). StoreBannerDieEligible only allows
            --the early, behind-the-starting-screen seed when it did, since without
            --it the resting die would composite over the whole UI.
            data = { item = nil, seeded = false, reseedPending = false, virtualDie = false },

            --Invisible-but-interactable cage: the real 3D die renders over it.
            styles = {
                gui.Style{ opacity = 0 },
            },

            create = function(element)
                --Built by gui.DicePreview; the gui.Panel fallback (older binary)
                --lacks these members, which is why every use is pcall-guarded.
                ---@cast element DicePreview
                pcall(function() element:SetAsDicePreviewPanel(true) end)
                --Thrown dice roll out to the real screen edges rather than a
                --tight box around the cage (panel-scoped, unlike the shop's
                --process-global SetPreviewRollScreenBounds, so it never leaks
                --into other cages).
                pcall(function() element.dicePreviewScreenBounds = true end)
                --Pick up + drag lifts the die a little; a gentle release (no
                --hurl) drops it from that altitude so it lands with an impact.
                --A quick flick still tosses a full roll.
                pcall(function() element.dicePreviewLiftDrop = true end)
                --On binaries that support it, the resting die renders inside
                --the panel (so dialogs opened over the banner cover it) and
                --becomes a real 3D die while hovered, dragged or rolling.
                --Remember whether it took: the early seed behind the starting
                --screen depends on it (see StoreBannerDieEligible).
                pcall(function()
                    element.dicePreviewVirtual = true
                    element.data.virtualDie = true
                end)
                element:FireEvent("reconcileBannerDie")
                --Keep trying while the starting screen is up: the banner is
                --hidden there, so nothing else will. 60 attempts x 0.5s covers a
                --slow core-assets download without ticking indefinitely.
                StoreBannerEarlySeedRetry(element, 60)
            end,
            destroy = function(element)
                pcall(function() element:CancelDicePreviewRoll() end)
                pcall(function() element:SetAsDicePreviewPanel(false) end)
            end,

            --Slow reconciliation: catches shop dialogs opening/closing over
            --the banner (nothing fires an event for those) and retries
            --seeding until the shop-item list has downloaded.
            thinkTime = 0.5,
            think = function(element)
                element:FireEvent("reconcileBannerDie")
            end,

            --Instant reconciliation on titlescreen screen switches (fired
            --tree-wide by SetTitlescreenState)...
            titlescreenStateChanged = function(element)
                element:FireEvent("reconcileBannerDie")
            end,
            --...and on the lobby game coming up, which is what makes the dice
            --harness exist at all (see StoreBannerDieEligible). Both the first
            --load and the re-entry after returning from a game are announced
            --tree-wide by the titlescreen, so the die is seeded the instant a
            --dice context exists instead of up to 0.5s later off the think --
            --and the early seed still lands behind the starting screen even
            --when the lobby outlasts the retry budget (e.g. terms of service
            --held EnterLobbyGame back until the user accepted).
            lobbyGameLoaded = function(element)
                element:FireEvent("reconcileBannerDie")
            end,
            returnFromGameComplete = function(element)
                element:FireEvent("reconcileBannerDie")
            end,
            --...and on the dev:storepreview gate that collapses the banner.
            multimonitor = { "dev:storepreview" },
            monitor = function(element)
                element:FireEvent("reconcileBannerDie")
            end,

            reconcileBannerDie = function(element)
                local eligible = StoreBannerDieEligible(element)
                if eligible == element.data.seeded then
                    return
                end
                if eligible then
                    element:FireEvent("seedBannerDie")
                else
                    element:FireEvent("clearBannerDie")
                end
            end,

            --Seed a resting d10, armed so a click or drag executes this
            --same local/silent roll (previewPanel scopes the seed and the
            --armed roll to this cage, leaving any other cage's dice alone).
            --advance is true when the reseed follows an executed roll: it
            --rotates to the next set; every other path keeps the current
            --set (or picks the random starting set on the very first seed).
            seedBannerDie = function(element, advance)
                if not element.valid then
                    return
                end
                element.data.reseedPending = false
                if not StoreBannerDieEligible(element) then
                    element:FireEvent("clearBannerDie")
                    return
                end

                local items = StoreBannerRollableDiceItems()
                if #items == 0 then
                    --Shop items haven't downloaded yet; the think retries.
                    element.data.seeded = false
                    return
                end

                --Deterministic rotation through the live store dice: find
                --the previous set in the name-sorted pool, then step to the
                --next one when this reseed follows an executed roll, or
                --stay put for non-roll reseeds (visibility flips, cancelled
                --drags). data.item survives clear/seed cycles, so the
                --rotation also holds across the banner hiding and coming
                --back. Taking the fresh pool entry (rather than reusing
                --prev) keeps the item's fields current with the store.
                local item = nil
                local prev = element.data.item
                if prev ~= nil then
                    for i, candidate in ipairs(items) do
                        if candidate.id == prev.id then
                            if advance then
                                item = items[i % #items + 1]
                            else
                                item = candidate
                            end
                            break
                        end
                    end
                end
                if item == nil then
                    --Very first seed of the session -- or the previous set
                    --has left the store: start (or re-anchor) at random.
                    item = items[math.random(#items)]
                end
                element.data.item = item

                --Tell the banner which set now rests on the cage, so its
                --background art can cross-fade to that set's banner art
                --(handled by storeBannerSetSeeded on the banner panel).
                element:FireEventOnParents("storeBannerSetSeeded", item)

                --Clear any existing resting die first so the freshly seeded
                --die always picks up the new set's look. diceModel skins only
                --this local roll in the store set (unowned sets included);
                --every other roll keeps the player's own dice.
                pcall(function() element:CancelDicePreviewRoll() end)
                element.data.seeded = true
                dmhub.Roll{
                    preview = true, ["local"] = true, silent = true,
                    previewPanel = element,
                    diceModel = item.assetid,
                    numDice = 1, numFaces = 10, numKeep = 0, description = "Try Dice",
                    complete = function()
                        --The seeded preview roll only executes when the user
                        --clicks or drags the cage, so a completion here is a
                        --real banner roll (cancel covers the too-weak-drag
                        --and teardown paths). Only a real roll advances the
                        --set rotation.
                        track("shopTitleBannerDiceRoll", {
                            itemid = item.id,
                            assetid = item.assetid,
                            setName = item.name,
                            dice = "1d10",
                        })
                        if element.valid then element:FireEvent("requestReseed", true) end
                    end,
                    cancel = function()
                        if element.valid then element:FireEvent("requestReseed") end
                    end,
                }
            end,

            clearBannerDie = function(element)
                element.data.seeded = false
                element.data.reseedPending = false
                pcall(function() element:CancelDicePreviewRoll() end)
            end,

            --advance passes through to seedBannerDie: true when the reseed
            --follows an executed roll (rotate to the next set).
            requestReseed = function(element, advance)
                if not element.valid or element.data.reseedPending then
                    return
                end
                element.data.reseedPending = true
                element:ScheduleEvent("seedBannerDie", 0.6, advance)
            end,

            --Hover wobble + click/drag-to-roll, routed through the
            --panel-scoped DicePreview* methods so they only touch THIS
            --cage's die. The click handler consumes the click, so unlike
            --the banner background a click on the die rolls it rather than
            --opening the store.
            hover = function(element)
                pcall(function() element:DicePreviewMouseEnter() end)
            end,
            dehover = function(element)
                pcall(function() element:DicePreviewMouseLeave() end)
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

        gui.Label{
            text = "Drag to Roll",
            floating = true,
            halign = "center",
            valign = "bottom",
            width = "auto",
            height = "auto",
            fontSize = 16,
            fontFace = "book",
            color = "#cfcfcf",
            bmargin = 16,
        },
    }
end

local function ScaleDimensions(dim)
    return dim * math.max(1, (dmhub.screenDimensions.x / dmhub.screenDimensions.y) / (1920 / 1080))
end

local function ScaleDimensionsToFill(dim)
    local a = dmhub.screenDimensions.x / dmhub.screenDimensions.y
    local b = 1920 / 1080
    return dim * math.max(a/b, b/a)
end

--Text for a loading-screen quote: the quote in italics. The speaker is shown
--by a separate label under it (see LoadingQuoteSpeaker).
local function FormatLoadingQuote(quote)
    if quote == nil then
        return ""
    end
    return string.format("<i>%s</i>", quote.quote)
end

--The attribution under a loading-screen quote, or "" for none. A speaker may
--span several lines (a newline in the speaker string); each line stacks.
local function LoadingQuoteSpeaker(quote)
    if quote == nil or quote.speaker == nil then
        return ""
    end
    return quote.speaker
end

--imageLoaded handler for the loading-screen art panel: crops the art so it
--fills the panel without stretching.
local function FitLoadingScreenArt(element)
    if element.bgsprite == nil then
        return
    end

    local src_w = element.bgsprite.dimensions.x
    local src_h = element.bgsprite.dimensions.y

    local dst_w = ScaleDimensionsToFill(1920)
    local dst_h = ScaleDimensions(1080)


    if dst_w/dst_h > src_w/src_h then
        --the destination is wider than the source. Fit to width.
        local new_src_h = src_w * (dst_h / dst_w)
        local letterbox = 1 - new_src_h/src_h

        local rect = {
            x1 = 0,
            y1 = letterbox*0.5,
            x2 = 1,
            y2 = 1 - letterbox*0.5,
        }

        element.selfStyle.imageRect = rect

    elseif dst_w/dst_h < src_w/src_h then
        --the destination is taller than the source. Fit to height.
        local new_src_w = src_h * (dst_w / dst_h)
        local letterbox = 1 - new_src_w/src_w
        local rect = {
            x1 = letterbox*0.5,
            y1 = 0,
            x2 = 1 - letterbox*0.5,
            y2 = 1,
        }

        element.selfStyle.imageRect = rect
    else
        element.selfStyle.imageRect = {
            x1 = 0,
            y1 = 0,
            x2 = 1,
            y2 = 1,
        }
    end
end

--The quote banner along the bottom of the loading screen, for a CodexQuotes
--entry (or nil). Fire "setLoadingQuote" on it with another entry to swap it.
local function CreateLoadingQuoteBanner(quote)
    -- Viewport-sized container so the loading-quote banner stays
    -- in the visible screen area at any aspect ratio. loadingScreen
    -- is oversized by ScaleDimensionsToFill on widescreens, which
    -- would otherwise push this bottom-anchored banner below the
    -- screen. (Mirrors the ProgressDice container in beginLoading.)
    return gui.Panel {
        floating = true,
        width = 1080 * (dmhub.screenDimensions.x / dmhub.screenDimensions.y),
        height = 1080,
        halign = "center",
        valign = "center",

        gui.Panel {
            flow = "vertical",
            width = 1200,
            height = "auto",
            halign = "center",
            valign = "bottom",
            bmargin = 80,

            -- Sits just above the banner's dark fill, mirroring the
            -- bottom divider. Overlapping it hides the line under
            -- the banner, which draws later.
            gui.Divider {
                vmargin = 0,
                height = 2,
                y = -0.5,
            },

            gui.Panel {
                classes = { "loadingQuoteBanner" },
                -- Theme-aware banner: the scheme's @bg paints in the
                -- middle of a horizontal alpha mask, darkening the
                -- cover art behind the quote and fading smoothly to
                -- clear at the edges. Label color falls through to the theme
                -- default ({label} -> @fgStrong) for legibility.
                styles = ThemeEngine.MergeStyles{
                    {
                        selectors = { "loadingQuoteBanner" },
                        bgimage = "panels/square.png",
                        bgcolor = "@bg",
                        gradient = LoadingQuoteFadeGradient(),
                    },
                },

                halign = "center",
                height = "auto",
                vpad = 15,
                minHeight = 60,
                vmargin = 0,
                width = "68%",

                --Quote and attribution as one block: the attribution sits
                --under the quote at its right edge, its lines left-aligned.
                gui.Panel {
                    flow = "vertical",
                    width = "auto",
                    height = "auto",
                    halign = "center",
                    valign = "center",

                    gui.Label {
                        text = FormatLoadingQuote(quote),
                        fontSize = 20,
                        width = "auto",
                        height = "auto",
                        textAlignment = "left",
                        halign = "left",
                        maxWidth = 600,
                        markdown = true,
                        setLoadingQuote = function(element, newQuote)
                            element.text = FormatLoadingQuote(newQuote)
                        end,
                    },

                    gui.Label {
                        text = LoadingQuoteSpeaker(quote),
                        fontSize = 20,
                        width = "auto",
                        height = "auto",
                        textAlignment = "left",
                        halign = "right",
                        tmargin = 4,
                        maxWidth = 600,
                        classes = { cond(LoadingQuoteSpeaker(quote) == "", "collapsed", nil) },
                        setLoadingQuote = function(element, newQuote)
                            local speaker = LoadingQuoteSpeaker(newQuote)
                            element.text = speaker
                            element:SetClass("collapsed", speaker == "")
                        end,
                    },
                },
            },

            gui.Divider {
                vmargin = 0,
                height = 2,
                y = -3.5,
            },
        },
    }
end

--Developer > Loading Screen Quotes: a full-screen copy of the loading screen
--for stepping through every quote, in the order the quote files register them.
LoadingQuotesPreview = {}

function LoadingQuotesPreview.Show()
    local quotes = rawget(_G, "CodexQuotes")
    if quotes == nil or quotes.ordered == nil or #quotes.ordered == 0 then
        print("LoadingQuotesPreview: no quotes registered")
        return
    end
    local ids = quotes.ordered

    --The real loading screen shows the cover art of the game being entered;
    --use this game's art, else the Encounter of the Week loading art.
    local art = nil
    pcall(function() art = game.coverart end)
    if type(art) ~= "string" or art == "" then
        art = "panels/backgrounds/delian-tomb-bg.png"
    end

    local index = 1
    local modalLayer = nil
    local banner = CreateLoadingQuoteBanner(nil)
    local counterLabel

    local function Close()
        if modalLayer ~= nil then
            gui.CloseModalInLayer(modalLayer)
            modalLayer = nil
        end
    end

    local function ShowQuote(i)
        index = ((i - 1) % #ids) + 1
        local id = ids[index]
        banner:FireEventTree("setLoadingQuote", quotes.quotes[id])
        counterLabel.text = string.format("%d / %d   %s", index, #ids, id)
    end

    counterLabel = gui.Label {
        text = "",
        fontSize = 18,
        width = 320,
        height = "auto",
        textAlignment = "center",
        valign = "center",
        hmargin = 12,
    }

    local backdrop = gui.Panel {
        width = "100%",
        height = "100%",
        bgimage = "panels/square.png",
        bgcolor = "#000000ff",
        styles = ThemeEngine.GetStyles(),
        escape = function(element)
            Close()
        end,
        escapeActivates = true,
        escapePriority = EscapePriority.EXIT_MODAL_DIALOG,

        gui.Panel {
            floating = true,
            width = ScaleDimensionsToFill(1920),
            height = ScaleDimensionsToFill(1080),
            halign = "center",
            valign = "center",
            bgimage = art,
            bgimageAlpha = "panels/gamescreen/loadingscreen4.png",
            bgcolor = "#ffffffff",
            --The loading screen's resting state once its fade-in finishes.
            alphaThreshold = 1,
            alphaThresholdFade = 0.1,
            imageLoaded = FitLoadingScreenArt,
        },

        banner,

        gui.Panel {
            floating = true,
            flow = "horizontal",
            width = "auto",
            height = "auto",
            halign = "center",
            valign = "top",
            tmargin = 40,
            pad = 10,
            borderBox = true,
            bgimage = "panels/square.png",
            bgcolor = "#000000cc",

            gui.Button {
                text = "Previous",
                valign = "center",
                click = function(element)
                    ShowQuote(index - 1)
                end,
            },
            counterLabel,
            gui.Button {
                text = "Next",
                valign = "center",
                click = function(element)
                    ShowQuote(index + 1)
                end,
            },
            gui.Button {
                text = "Close",
                valign = "center",
                lmargin = 24,
                click = function(element)
                    Close()
                end,
            },
        },
    }

    modalLayer = gui.ShowModal(backdrop)
    ShowQuote(1)
end

local resistanceCurve = function(x)
    x = x * 2
    local negative = x < 0
    x = math.abs(x)
    local y = 1 - (1 - x) ^ 2
    if negative then
        y = -y
    end

    return y
end

local g_setRecommendedGraphics = setting{
    id = "setrecommendedgraphicssettings",
    storage = "preference",
    default = false,
}

if not g_setRecommendedGraphics:Get() then
    g_setRecommendedGraphics:Set(true)

    dmhub.SetSettingValue("backgroundfps", false)
    dmhub.SetSettingValue("perf:hdr", true)
    dmhub.SetSettingValue("perf:castshadows", true)
    local systemPower = dmhub.systemHardwareRating
    if systemPower < 1 then
        print("Setting recommended graphics settings for a low power system")
        dmhub.SetSettingValue("perf:postprocess", false)
        dmhub.SetSettingValue("perf:msaa", false)
        dmhub.SetSettingValue("blackbarsoff", false)
        dmhub.SetSettingValue("vsync", 0)
        dmhub.SetSettingValue("fps", 30)
    else
        print("Setting recommended graphics settings for a high power system")
        dmhub.SetSettingValue("perf:postprocess", true)
        dmhub.SetSettingValue("perf:msaa", true)
        dmhub.SetSettingValue("blackbarsoff", true)
        dmhub.SetSettingValue("vsync", 1)
        dmhub.SetSettingValue("fps", 60)
    end

    -- On Mac retina displays, default hidef off unless the system is clearly
    -- powerful. Apple Silicon always registers as integrated in systemPower,
    -- so use a more permissive threshold than the main systemPower < 1 gate.
    local pixelCount = dmhub.screenDimensions.x * dmhub.screenDimensions.y
    if dmhub.platform == "macOS" and pixelCount > 3000000 and systemPower < 1.2 then
        dmhub.SetSettingValue("hidef", false)
    else
        dmhub.SetSettingValue("hidef", true)
    end

end

local g_directorGamePageSetting = setting {
    id = "dirgamepage",
    storage = "preference",
    default = 1,
}

-- When enabled, the "Create New Campaign" dialog offers community game
-- types (e.g. Crows) in addition to the built-in Draw Steel options. These
-- install a community-authored module on top of the Draw Steel system module.
-- Stored as a per-user preference so it shows in the Settings panel.
local g_allowCommunityGameTypes = setting{
    id = "allowcommunitygametypes",
    description = "Allow Community Game Types",
    help = "When enabled, the Create New Campaign screen offers community-authored game types (such as Crows) in addition to the built-in Draw Steel campaigns. These install an extra community module on top of the standard Draw Steel rules.",
    storage = "preference",
    section = "General",
    editor = "check",
    default = false,
}

local g_playerGamePageSetting = setting {
    id = "playergamepage",
    storage = "preference",
    default = 1,
}

local g_streamerModeSetting = setting {
    id = "streamermode",
    description = "Streamer Mode",
    help = "When enabled, game codes are hidden",
    editor = "check",
    storage = "preference",
    section = "general",
    default = false,
}

local g_gamePageSetting = g_playerGamePageSetting

--The HEROES column shows this many cards (MakeHeroPanel slots) per page.
local HEROES_PER_PAGE = 8

local g_heroPageSetting = setting {
    id = "playerheropage",
    storage = "preference",
    default = 1,
}

-- Maximum number of games a user may participate in at once. Admin
-- accounts get a higher cap (48); everyone else is limited to 24.
local function MaxGamesAllowed()
    if dmhub.isAdminAccount then
        return 48
    end
    return 24
end

local function TooManyGamesDialog(element)
    local modal
    modal = gui.Panel {
        classes = { "framedPanel" },
        styles = {
            Styles.Default,
            Styles.Panel,
        },
        width = 600,
        height = 300,
        halign = "center",
        valign = "center",
        bgimage = true,
        flow = "vertical",
        floating  = true,

        gui.Label {
            classes = { "title" },
            text = "Too Many Games",
            fontSize = 20,
            width = "auto",
            halign = "center",
            valign = "top",
            bold = true,
        },

        gui.Label {
            classes = { "dialogMessage" },
            text = "You are already participating in too many games. Leave or delete some games before creating more.",
            fontSize = 20,
            width = "auto",
            maxWidth = 500,
            textAlignment = "center",
            halign = "center",
        },


        gui.Button {
            classes = { "dialogButton" },
            text = "Close",
            halign = "center",
            valign = "bottom",
            scale = 1.4,
            bmargin = 15,
            click = function(element)
                modal:DestroySelf()
            end,
        },

    }

    element.root:AddChild(modal)
end


--The titlescreen HEROES roster in slot order (HEROES_PER_PAGE per page). Ranked,
--not filtered: module NPCs that a lobby picked up before InstallModuleCo learned
--to skip them carry no ctime, so a plain ctime sort ties them at 0 and pushes the
--player's own heroes off the first page. Filtering
--them out instead would hide monster-typed heroes, which are legitimate (see
--HeroIsUnstarted).
local function LobbyHeroes()
    local entries = {}
    for _, c in ipairs(table.values(dmhub.GetAllCharacters())) do
        local props = c.properties
        --Encounter of the Week town heroes (Codex Titlescreen/EotwRoster.lua)
        --are working copies of heroes stored in the Blackbottom city; they
        --live in the lobby game too but are never titlescreen heroes.
        --An unfinished EotW hero (eotwDraft) is the town builder's, too.
        local townHero = EotwRoster.IsTownCharacter(c)
        local ctime = props ~= nil and rawget(props, "ctime") or nil
        if type(ctime) ~= "number" then
            --Absent on module content; a non-number errors the comparator mid-sort.
            ctime = 0
        end

        local rank = 2
        if props ~= nil and rawget(props, "creatorid") == dmhub.userid then
            --Stamped by CreateHero and ImportForgeSteel: unambiguously ours.
            rank = 0
        elseif ctime ~= 0 then
            --Made by character.CreateNew back before creatorid was recorded.
            rank = 1
        end

        if not townHero then
            entries[#entries+1] = { char = c, rank = rank, ctime = ctime }
        end
    end

    table.sort(entries, function(a, b)
        if a.rank ~= b.rank then
            return a.rank < b.rank
        end
        if a.ctime ~= b.ctime then
            return a.ctime < b.ctime
        end
        return tostring(a.char.charid) < tostring(b.char.charid)
    end)

    local chars = {}
    for i, entry in ipairs(entries) do
        chars[i] = entry.char
    end

    return chars
end

--A hero the player abandoned in the builder without building anything: no
--name, no class, and no portrait. CreateHero has to commit the character to
--the lobby before the builder can open it (the builder edits a real character
--by id), so without this check backing out of the builder leaves a permanent
--empty shell in the lobby roster -- one that still shows up later as a
--claimable hero, and whose null portraitId broke the local-character autosave.
--Ancestry and level are deliberately NOT part of the test: a freshly created
--hero already reports "Human" and level 1 by default, so neither can tell an
--untouched hero apart from a deliberately chosen one.
local function HeroIsUnstarted(character)
    if character == nil or not character.valid then
        return false
    end

    local props = character.properties
    --Monster-typed heroes have creature properties, which have no GetClass.
    --Never discard one: we cannot tell whether it was started.
    if props == nil or props.typeName ~= "character" then
        return false
    end

    if character.name ~= nil and character.name ~= "" then
        return false
    end

    if character.appearance ~= nil and character.appearance.portraitId ~= nil then
        return false
    end

    if props:GetClass() ~= nil then
        return false
    end

    return true
end

--onClosed (optional) runs when the builder closes, before the create is
--tracked. Returning true means it discarded the character, which suppresses
--the tracking -- a hero that was thrown away was never created.
local function EditHero(element, character, onClosed)
    -- Lobby characters never have a token on a map, so creature:RefreshToken
    -- (the usual ValidateAndRepair trigger) never fires for them. Heal any
    -- invalid state here so the character sheet doesn't open on corrupt data.
    if character.properties ~= nil and not character.properties:IsValid() then
        character:ModifyProperties{
            description = "Repair character",
            execute = function()
                character.properties:ValidateAndRepair(true)
            end,
        }
    end

    character:ShowSheet()

    g_titlescreen:SetClass("titlescreenHidden", true)
    print("TITLESCREEN:: HIDE")

    local handler
    handler = dmhub.RegisterEventHandler("characterSheetClosed", function()
        --Heroes open in the Hero sheet window, and the old sheet closes itself
        --(firing this event) as it hands over. Wait for the window to close.
        local heroSheet = rawget(_G, "HeroSheet")
        if heroSheet ~= nil and heroSheet.IsShowing(character.charid) then
            return false
        end

        g_titlescreen:SetClass("titlescreenHidden", false)
        dmhub.DeregisterEventHandler(handler)
        print("TITLESCREEN:: SHOW")
        handler = nil

        local c = character

        local discarded = false
        if onClosed ~= nil then
            discarded = onClosed(c) == true
        end

        -- Track character_create after the builder closes so ancestry/class/kit
        -- reflect the player's actual choices, not the defaults.
        if discarded == false and c ~= nil and c.valid then
            -- Monster-typed heroes have creature properties, which have no GetClass.
            local classInfo = c.properties.typeName == "character" and c.properties:GetClass() or nil
            local kitTable = dmhub.GetTable("kits")
            local kitId = c.properties:try_get("kitid")
            track("character_create", {
                ancestry = c.properties:RaceOrMonsterType() or "",
                class = classInfo and classInfo.name or "",
                kit = (kitId and kitTable[kitId]) and kitTable[kitId].name or "",
                method = "titlescreen",
                dailyLimit = 5,
            })
        end
    end)
end

local function ImportForgeSteel(element)
    FSCIImporter.ImportCharacter(function(c)
        c:ModifyProperties {
            description = "Create Character",
            execute = function()
                c.properties.mtime = ServerTimestamp()
                c.properties.creatorid = dmhub.userid
            end,
        }
    end)
end

--Imports a hero from a Codex JSON file (the character sheet's Export -> Codex JSON).
local function ImportCodexJson(element)
    CharSheetPDFExport.ImportCharacterFromFile(function(c)
        c:ModifyProperties {
            description = "Create Character",
            execute = function()
                c.properties.mtime = ServerTimestamp()
                c.properties.creatorid = dmhub.userid
                --The file carries the source hero's id; this copy has a new one.
                c.properties.originalid = c.charid
                --A file exported from an Encounter of the Week hero keeps these
                --flags, which would hide it from the lobby list.
                c.properties.eotwHero = nil
                c.properties.eotwDraft = nil
            end,
        }
    end)
end

--onCreated (optional) runs once the builder closes on a hero that was kept
--(not discarded as unstarted), with the character.
local function CreateHero(element, onCreated)
    local heroType = nil
    local characterTypes = dmhub.GetTable(CharacterType.tableName)
    for k, v in pairs(characterTypes) do
        if (not (rawget(v, "hidden"))) and v.name == "Hero" then
            heroType = k
            break
        end
    end

    if heroType ~= nil then
        local charid = game.CreateCharacter("character", heroType)

        dmhub.Coroutine(function()
            for i = 1, 100 do
                local c = dmhub.GetCharacterById(charid)
                if c ~= nil then
                    if element ~= nil and element.valid then
                        c:ModifyProperties {
                            description = "Create Character",
                            execute = function()
                                c.properties.mtime = ServerTimestamp()
                                c.properties.originalid = charid
                                c.properties.creatorid = dmhub.userid
                            end,
                        }
                        EditHero(element, c, function(character)
                            if HeroIsUnstarted(character) == false then
                                if onCreated ~= nil then
                                    onCreated(character)
                                end
                                return false
                            end

                            print("TITLESCREEN:: discarding unstarted hero", charid)
                            game.DeleteCharacters({ charid })
                            return true
                        end)
                    end
                    return
                end

                coroutine.yield(0.01)
            end
        end)
    end
end

-- Developer join codes, handed out by the internal dashboard's ticket page:
-- "bug:<gameid>:<reportId>". Admin accounts only. The dashboard only issues one
-- when the reporter allowed game entry (the app cannot read bug reports, so the
-- consent check lives there). Returns gameid, reportId, or nil for anything else.
-- Keep in step with internal-dashboards/src/dashboards/devJoin.js.
local function ParseDevJoinCode(text)
    if not dmhub.isAdminAccount then
        return nil
    end
    local gameid, reportId = string.match(text, "^%s*bug:([^:%s]+):([^:%s]+)%s*$")
    return gameid, reportId
end

--Wraps the function that pastes a hero into the game being entered. In an
--Encounter of the Week game it runs once the player's Hero modules
--(HeroModules.lua) are installed there too, so the hero's class and ancestry
--exist when it lands. Any other game gets no automatic installs: its Director
--adds modules from the module browser (the inventory is listed under My
--Modules). The wrapper runs in the destination game, after this file may have
--unloaded, so HeroModules is looked up there rather than captured here.
--A module with code only the game's owner can add, so the owner's client is
--asked to (HeroModules.ServeOwnerRequests). The hero is pasted after at most
--8 s of waiting for that answer -- an owner who is away adds it when they next
--enter -- and the player is warned if the hero is missing its class.
--- @param paste fun(): nil|string Pastes the hero; returns its charid.
--- @return fun()
local function AfterHeroModulesInstalled(paste)
    return function()
        local heroModules = rawget(_G, "HeroModules")
        local eotw = rawget(_G, "EncounterOfTheWeekGame")
        local isEotw = false
        if eotw ~= nil and eotw.IsEotwGame ~= nil then
            pcall(function()
                isEotw = eotw.IsEotwGame() == true
            end)
        end
        if isEotw and heroModules ~= nil and heroModules.InstallIntoGame ~= nil then
            heroModules.InstallIntoGame(function()
                local charid = paste()
                if charid ~= nil and heroModules.WarnIfHeroesMissingContent ~= nil then
                    heroModules.WarnIfHeroesMissingContent({ charid })
                end
            end, nil, { askOwner = true, ownerWaitSeconds = 8 })
        else
            paste()
        end
    end
end

local function CreateJoinGameModal(tokenToImport)
    local resultPanel

    local function AlreadyInGame(gameid)
        local games = lobby.games
        for _, game in ipairs(games) do
            if game.gameid == gameid then
                return true
            end
        end

        return false
    end

    local m_password = ""

    -- Set while the invite code box holds a developer join code: {reportId = ...}.
    -- Skips the game password and posts a chat notice on entry.
    ---@type {reportId: string}|nil
    local m_devJoin = nil

    -- Dialog-internal layout rules: every label is 80%-wide, left-aligned,
    -- 16pt; every input fills 80%-16 to leave room for the border. Theme
    -- tokens for font/color/border come from the {label} / {input} base
    -- rules that GetStyles() ships -- we only override geometry here.
    local m_dialogStylesExtras = {
        {
            selectors = { "label" },
            width = "80%",
            height = "auto",
            textAlignment = "left",
            halign = "center",
            fontSize = 16,
            vmargin = 4,
        },
        {
            selectors = { "input" },
            width = "80%-16",
            halign = "center",
            fontSize = 16,
        },
    }

    resultPanel = gui.Panel {
        width = "100%",
        height = "100%",
        bgimage = true,
        bgcolor = "clear",
        floating = true,
        gui.Panel {
            styles = ThemeEngine.MergeStyles(m_dialogStylesExtras),
            classes = { "framedPanel" },
            width = 800,
            height = 900,
            halign = "center",
            valign = "center",
            flow = "vertical",

            -- Live re-theming: MergeStyles is a one-shot snapshot; subscribe
            -- so the dialog recolors when the active theme/scheme changes
            -- without requiring re-open. Guard with .valid so the callback
            -- no-ops after the dialog closes.
            create = function(element)
                ThemeEngine.OnThemeChanged(mod, function()
                    if element.valid then
                        element.styles = ThemeEngine.MergeStyles(m_dialogStylesExtras)
                    end
                end)
            end,

            gui.Label {
                classes = { "dialogTitle" },
                text = "Join Game",
                halign = "center",
                valign = "top",
                width = "auto",
                height = "auto",
                fontSize = 32,
                textAlignment = "center",
            },

            gui.Divider {
                tmargin = 4,
                bmargin = 8,
            },

            gui.Label {
                text = "Invite Code:",
            },

            gui.Input {
                text = "",
                placeholderText = "Enter Invite Code...",
                fontSize = 18,
                vpad = 8,
                editlag = 0.25,
                change = function(element)
                end,
                edit = function(element)
                    if element.text ~= "" then
                        resultPanel:FireEventTree("searchingForGame")

                        local text = element.text
                        local devGameid, devReportId = ParseDevJoinCode(text)
                        lobby:LookupGame(devGameid or text, function(gameInfo)
                            if text == element.text then
                                m_devJoin = cond(devGameid ~= nil, { reportId = devReportId }, nil)
                                resultPanel:FireEventTree("lookupGame", gameInfo, text)
                            end
                        end)
                    else
                        resultPanel:FireEventTree("clearLookup")
                    end
                end,
            },

            gui.Label {
                text = "(Ask your Director for this code)",
            },

            gui.Label {
                classes = { "collapsed" },
                valign = "center",
                fontSize = 16,
                text = "Searching",
                data = {
                    n = 0,
                },
                thinkTime = 0.1,
                think = function(element)
                    element.data.n = element.data.n + 1
                    element.text = "Searching" .. string.rep(".", element.data.n % 4)
                end,
                searchingForGame = function(element)
                    element:SetClass("collapsed", false)
                end,
                lookupGame = function(element)
                    element:SetClass("collapsed", true)
                end,
                clearLookup = function(element)
                    element:SetClass("collapsed", true)
                end,
            },

            gui.Label {
                classes = { "collapsed" },
                valign = "center",
                fontSize = 16,
                text = "This game could not be found. Please check the invite code and try again.",
                searchingForGame = function(element)
                    element:SetClass("collapsed", true)
                end,
                lookupGame = function(element, gameInfo)
                    element:SetClass("collapsed", false)
                    if gameInfo == nil then
                        element.text = "This game could not be found. Please check the invite code and try again."
                    elseif gameInfo.deleted then
                        element.text = "This game has been deleted."
                    elseif AlreadyInGame(gameInfo.gameid) then
                        element.text = "You are already in this game."
                    else
                        element:SetClass("collapsed", true)
                    end
                end,
                clearLookup = function(element)
                    element:SetClass("collapsed", true)
                end,
            },

            gui.Panel {
                classes = { "collapsed" },
                halign = "center",
                valign = "center",
                flow = "vertical",
                height = "auto",
                width = "80%",
                lookupGame = function(element, gameInfo)
                    element:SetClass("collapsed", gameInfo == nil or gameInfo.deleted or AlreadyInGame(gameInfo.gameid))
                end,
                searchingForGame = function(element)
                    element:SetClass("collapsed", true)
                end,
                clearLookup = function(element)
                    element:SetClass("collapsed", true)
                end,

                gui.Label {
                    fontSize = 28,
                    bold = true,
                    width = "100%",
                    textAlignment = "left",
                    lookupGame = function(element, gameInfo)
                        if gameInfo == nil then
                            return
                        end

                        element.text = gameInfo.description
                    end,
                },

                gui.Label {
                    fontSize = 16,
                    bold = true,
                    width = "100%",
                    textAlignment = "left",
                    lookupGame = function(element, gameInfo)
                        if gameInfo == nil then
                            return
                        end

                        element.text = string.format("Directed by %s", gameInfo.ownerDisplayName)
                    end,
                },

                -- Capped and scrollable so a long description can't push the
                -- Join Game button out of the fixed-height dialog.
                gui.Panel {
                    flow = "vertical",
                    width = "100%",
                    height = "auto",
                    maxHeight = 180,
                    vscroll = true,
                    vmargin = 4,

                    gui.Label {
                        fontSize = 20,
                        width = "100%",
                        textAlignment = "left",
                        vmargin = 0,
                        lookupGame = function(element, gameInfo)
                            if gameInfo == nil then
                                return
                            end

                            element.text = gameInfo.descriptionDetails
                        end,
                    },
                },

                gui.Panel {
                    bgcolor = "white",
                    width = "100%",
                    height = "56.25% width", --16:9 aspect ratio
                    lookupGame = function(element, gameInfo)
                        if gameInfo == nil then
                            return
                        end

                        element.data.coverart = gameInfo.coverart
                        element.thinkTime = 0.01
                    end,

                    think = function(element)
                        if element.data.coverart ~= nil then
                            element.bgimage = element.data.coverart
                        end
                    end,
                },
            },

            gui.Panel {
                classes = { "hidden" },
                flow = "horizontal",
                width = "80%",
                height = "auto",
                halign = "center",
                lookupGame = function(element, gameInfo)
                    element:SetClass("hidden",
                        gameInfo == nil or gameInfo.deleted or AlreadyInGame(gameInfo.gameid) or gameInfo.password == nil or
                        gameInfo.password == "" or m_devJoin ~= nil)
                end,
                gui.Label {
                    fontSize = 16,
                    width = "auto",
                    minWidth = 140,
                    text = "Password:",
                    textAlignment = "left",
                    halign = "left",
                },
                gui.Input {
                    password = true,
                    width = 180,
                    height = 20,
                    placeholderText = "Enter Password...",
                    fontSize = 16,
                    halign = "left",
                    lookupGame = function(element, gameInfo)
                        if gameInfo == nil then
                            return
                        end

                        m_password = ""
                        element.text = ""
                    end,
                    edit = function(element)
                        m_password = element.text
                        element.parent.parent:FireEventTree("passwordUpdated")
                    end,
                },
            },

            gui.Label {
                classes = { "collapsed" },
                fontSize = 16,
                lookupGame = function(element, gameInfo)
                    local show = m_devJoin ~= nil and gameInfo ~= nil and not gameInfo.deleted
                    element:SetClass("collapsed", not show)
                    if show and m_devJoin ~= nil then
                        element.text = string.format(
                            "Developer join for bug report %s. The game password is skipped, and a notice is posted in the game's chat when you enter. Use Leave Game on the game card when you are done.",
                            m_devJoin.reportId)
                    end
                end,
                searchingForGame = function(element)
                    element:SetClass("collapsed", true)
                end,
                clearLookup = function(element)
                    element:SetClass("collapsed", true)
                end,
            },

            gui.Button {
                text = "Join Game",
                classes = { "hidden" },
                fontSize = 22,
                width = "auto",
                height = "auto",
                hpad = 12,
                vpad = 8,
                halign = "center",
                valign = "bottom",
                lookupGame = function(element, gameInfo)
                    element:SetClass("hidden",
                        gameInfo == nil or gameInfo.deleted or AlreadyInGame(gameInfo.gameid) or
                        (m_devJoin == nil and gameInfo.password ~= nil and gameInfo.password ~= "" and gameInfo.password ~= m_password))
                    element.data.gameInfo = gameInfo
                end,
                passwordUpdated = function(element)
                    local gameInfo = element.data.gameInfo
                    if gameInfo == nil then
                        return
                    end
                    element:SetClass("hidden",
                        gameInfo == nil or gameInfo.deleted or AlreadyInGame(gameInfo.gameid) or
                        (m_devJoin == nil and gameInfo.password ~= nil and gameInfo.password ~= "" and gameInfo.password ~= m_password))
                end,
                searchingForGame = function(element)
                    element:SetClass("hidden", true)
                end,
                clearLookup = function(element)
                    element:SetClass("hidden", true)
                end,
                press = function(element)
                    local gameid = element.data.gameInfo.gameid

                    if GameHasNoLocalData(element.data.gameInfo) then
                        ShowTitlescreenMessageDialog(element.root, OFFLINE_GAME_ELSEWHERE_TITLE, OFFLINE_GAME_ELSEWHERE_MESSAGE)
                        return
                    end

                    if tokenToImport ~= nil then
                        tokenToImport:ModifyProperties {
                            description = "Joining Game",
                            execute = function()
                                tokenToImport.properties.mtime = ServerTimestamp()
                                tokenToImport.properties.joinedCampaign = gameid
                            end,
                        }
                    end

                    lobby:JoinGame(gameid)
                    local root = element.root
                    local devJoin = m_devJoin

                    dmhub.Coroutine(function()
                        for i = 1, 100 do
                            local games = lobby.games
                            for _, game in ipairs(games) do
                                if game.gameid == gameid then
                                    if root ~= nil and root.valid then
                                        local callback
                                        if tokenToImport ~= nil then
                                            dmhub.CopyTokenToClipboard(tokenToImport)
                                            callback = AfterHeroModulesInstalled(function()
                                                return dmhub.PasteTokenFromClipboard(core.Loc { x = 0, y = 0 })
                                            end)
                                        end
                                        if devJoin ~= nil then
                                            -- Tell the table why a stranger just walked in.
                                            local baseCallback = callback
                                            callback = function()
                                                if baseCallback ~= nil then
                                                    baseCallback()
                                                end
                                                chat.Send(string.format(
                                                    "Hi! I'm from the Codex team, here to look into your bug report (%s). I'll leave when I'm done.",
                                                    devJoin.reportId))
                                            end
                                        end
                                        root:FireEventTree("overrideLoadingScreenArt", game.coverart, game.gameid)
                                        lobby:EnterGame(game.gameid, callback)
                                    end
                                    return
                                end
                            end

                            coroutine.yield(0.1)
                        end
                    end)

                    resultPanel:DestroySelf()
                end,
            },

            gui.Button {
                text = "Add Character to Game",
                classes = { "hidden" },
                fontSize = 22,
                width = "auto",
                height = "auto",
                hpad = 12,
                vpad = 8,
                halign = "center",
                valign = "bottom",
                lookupGame = function(element, gameInfo)
                    element:SetClass("hidden",
                        tokenToImport == nil or
                        gameInfo == nil or gameInfo.deleted or
                        (not AlreadyInGame(gameInfo.gameid)))
                    element.data.gameInfo = gameInfo
                end,
                searchingForGame = function(element)
                    element:SetClass("hidden", true)
                end,
                clearLookup = function(element)
                    element:SetClass("hidden", true)
                end,
                press = function(element)
                    local gameInfo = element.data.gameInfo
                    if gameInfo == nil or tokenToImport == nil then
                        return
                    end

                    if GameHasNoLocalData(gameInfo) then
                        ShowTitlescreenMessageDialog(element.root, OFFLINE_GAME_ELSEWHERE_TITLE, OFFLINE_GAME_ELSEWHERE_MESSAGE)
                        return
                    end

                    local gameid = gameInfo.gameid
                    -- Treat any DM (owner or co-DM) as adding "for the party" since
                    -- they have no player slot of their own to own the token.
                    local addingAsDM = gameInfo:IsDM()

                    tokenToImport:ModifyProperties {
                        description = "Joining Game",
                        execute = function()
                            tokenToImport.properties.mtime = ServerTimestamp()
                            tokenToImport.properties.joinedCampaign = gameid
                        end,
                    }

                    dmhub.CopyTokenToClipboard(tokenToImport)
                    local root = element.root
                    local callback = AfterHeroModulesInstalled(function()
                        local newCharId = dmhub.PasteTokenFromClipboard(core.Loc { x = 0, y = 0 })
                        print("AddCharacterToGame:: pasted charid =", tostring(newCharId), "addingAsDM =", tostring(addingAsDM))
                        if not addingAsDM or newCharId == nil then
                            return newCharId
                        end
                        -- The C# paste path clears partyid+ownerId on cross-game pastes
                        -- and only re-sets ownerId for non-DMs. For a DM-added lobby
                        -- character we route it to the player party so it isn't
                        -- orphaned as an unowned NPC. Retry briefly because the patch
                        -- and parties table can settle a tick after the load callback.
                        dmhub.Coroutine(function()
                            for i = 1, 50 do
                                local newToken = dmhub.GetCharacterById(newCharId)
                                local partyid = GetDefaultPartyID()
                                if newToken ~= nil and partyid ~= nil and partyid ~= "players" then
                                    newToken.partyId = partyid
                                    newToken:UploadToken("Add Character to Game")
                                    print("AddCharacterToGame:: assigned to player party", partyid)
                                    return
                                end
                                coroutine.yield(0.1)
                            end
                            print("AddCharacterToGame:: gave up waiting for token/party to settle")
                        end)
                        return newCharId
                    end)

                    if root ~= nil and root.valid then
                        root:FireEventTree("overrideLoadingScreenArt", gameInfo.coverart, gameid)
                    end
                    lobby:EnterGame(gameid, callback)

                    resultPanel:DestroySelf()
                end,
            },

            gui.Button {
                classes = { "closeButton" },
                floating = true,
                halign = "right",
                valign = "top",
                press = function(element)
                    resultPanel:DestroySelf()
                end,
            }
        }
    }

    return resultPanel
end

-- The Draw Steel adventures offered on the "Create New Campaign" screen, in
-- display order. Each is a published module; the first one selected becomes
-- the game's startingModule (it supplies the starting map) and the rest are
-- installed alongside it through additionalModules. Entries with `store`
-- are sold in the shop: they show as buyable when the user does not own them
-- (only while the shop lists them), and their cover art, price and blurb come
-- from the shop item. `free` entries never need buying. `default` entries
-- start selected. The user's favorite modules (ModuleFavorites, starred in
-- the module browser) are appended at runtime.
local g_adventureOptions = {
    {
        id = "venla-deliantomb",
        text = "The Delian Tomb",
        descriptionDetails =
        "This is the classic starter adventure from Matt Colville's Running the Game series, expanded and updated for MCDM's new fantasy RPG Draw Steel! The Delian Tomb includes everything you need to get started including a step-by-step tutorial for both players and directors!",
        coverart = "panels/backgrounds/delian-tomb-bg.png",
        -- Built-in art: gui.GetImageDimensionsCallback does not answer for
        -- bundled UI images, so the size is recorded here for the cover fit.
        coverWidth = 3840,
        coverHeight = 2160,
        free = true,
        default = true,
    },
    {
        id = "codex-redroad",
        text = "The Red Road",
        -- Cover painting by Brian Terrero (a core image asset, 1920x992 WebP),
        -- in place of the store page's key art.
        coverart = "5911fa1a-175e-441c-b9c3-6ebdbb5fe92e",
        coverWidth = 1920,
        coverHeight = 992,
        store = true,
    },
    {
        id = "codex-darkheart",
        text = "The Dark Heart of the Wood",
        store = true,
    },
    {
        id = "codex-condemned",
        text = "The Condemned",
        store = true,
    },
}

-- What a Draw Steel campaign starts from when no adventure is selected: the
-- starter map's tavern, with just the core rules.
local g_customCampaignOption = {
    id = "mcdm-startermap",
    text = "Custom Campaign",
    descriptionDetails =
    "Forge your own adventure! We'll start you in a tavern with all the Draw Steel rules and you can take it from there.",
    coverart = "panels/backgrounds/mcdm-cinematic.jpeg",
}

-- Community game types, only offered when the "Allow Community Game Types"
-- preference is enabled. Each entry's id is the module that gets installed as
-- the game's starting module (CreateGameDialog defaults startingModule to the
-- option's id), so it must be a published module that contains a starter map.
-- By default the Draw Steel system module (mcdm-drawsteel) is auto-injected
-- underneath so the community module layers on top of the base game; set
-- noSystemModule = true on an entry to suppress that injection and install the
-- community module standalone.
local g_communityModuleOptions = {
    {
        id = "codex-crowdex",
        text = "Crows",
        -- Crows ships as a self-contained game system, so we suppress the
        -- mcdm-drawsteel system-module injection and install only crowdex.
        noSystemModule = true,
        descriptionDetails =
        "Installs the community Crows module as a standalone game system. (Community playtest content.)",
        coverart = "panels/backgrounds/mcdm-cinematic.jpeg",
    },
}

-- The Crows white label (dmhub.whiteLabel == "crows") has its own campaign
-- setup: Crows is the only game mode, and its adventures are listed here, never
-- the Draw Steel ones above or the user's Codex favorites. Entries take the
-- same fields as g_adventureOptions. While it is empty the Create New Campaign
-- dialog is just its Create Campaign button.
local g_crowsAdventureOptions = {}

-- What a Crows campaign starts from when no adventure is selected: the Crows
-- game system module on its own, with no Draw Steel system module under it.
-- No cover art, so the Crows Campaigns page gives it one of its paintings.
local g_crowsCampaignOption = {
    id = "codex-crowdex",
    text = "Crows",
    noSystemModule = true,
}

local function CreateGameEditor(options)
    local mode = options.mode or "create"
    local resultPanel

    local m_game = options.game

    local m_uploadCoverArt = nil

    -- Dialog-internal layout rules: every label is 80%-wide, left-aligned,
    -- 16pt; every input fills 80%-16 to leave room for the border. Theme
    -- tokens for font/color/border come from the {label} / {input} base
    -- rules that GetStyles() ships -- we only override geometry here.
    local m_dialogStylesExtras = {
        {
            selectors = { "label" },
            width = "80%",
            height = "auto",
            textAlignment = "left",
            halign = "center",
            fontSize = 16,
            vmargin = 4,
        },
        {
            selectors = { "input" },
            width = "80%-16",
            halign = "center",
            fontSize = 16,
        },
    }

    print("CREATE EDITOR")

    resultPanel = gui.Panel {
        width = "100%",
        height = "100%",
        bgimage = true,
        bgcolor = "clear",
        floating = true,
        gui.Panel {
            styles = ThemeEngine.MergeStyles(m_dialogStylesExtras),
            classes = { "framedPanel" },
            width = 800,
            height = 900,
            halign = "center",
            valign = "center",
            flow = "vertical",

            -- Live re-theming: MergeStyles is a one-shot snapshot; subscribe
            -- so the dialog recolors when the active theme/scheme changes
            -- without requiring re-open. Guard with .valid so the callback
            -- no-ops after the dialog closes.
            create = function(element)
                ThemeEngine.OnThemeChanged(mod, function()
                    if element.valid then
                        element.styles = ThemeEngine.MergeStyles(m_dialogStylesExtras)
                    end
                end)
            end,

            gui.Label {
                classes = { "dialogTitle" },
                text = cond(mode == "create", "Create New Campaign", "Edit Campaign"),
                halign = "center",
                valign = "top",
                width = "auto",
                height = "auto",
                fontSize = 32,
                textAlignment = "center",
            },

            gui.Divider {
                tmargin = 4,
                bmargin = 8,
            },

            gui.Label {
                text = "Campaign Name:",
            },

            gui.Input {
                text = m_game.description,
                placeholderText = "Enter Campaign Name",
                fontSize = 22,
                vpad = 4,
                change = function(element)
                    m_game.description = element.text
                end,
            },

            gui.Label {
                text = "Campaign Description:",
                tmargin = 8,
            },

            gui.Input {
                text = m_game.descriptionDetails,
                placeholderText = "Enter Campaign Details",
                fontSize = 16,
                multiline = true,
                height = 60,
                characterLimit = 240,
                textAlignment = "topleft",
                change = function(element)
                    m_game.descriptionDetails = element.text
                end,
            },

            gui.Label {
                text = "Cover Art:",
                tmargin = 8,
            },

            --cover art
            gui.Panel {
                id = "coverart",
                bgimage = true,
                bgcolor = "clear",
                width = "80%",
                height = "56.25% width", --16:9 aspect ratio
                halign = "center",
                valign = "top",
                hmargin = 32,

                press = function(element)
                    dmhub.OpenFileDialog {
                        id = "CoverArt",
                        extensions = { "jpeg", "jpg", "png", "mp4", "webm", "webp" },
                        prompt = string.format("Choose image or video to use for your game's cover art"),
                        open = function(path)
                            local imageid
                            imageid = m_game:UploadCoverArt {
                                path = path,
                                upload = function()
                                end,
                                error = function(message)
                                    local modal
                                    modal = gui.Panel {
                                        classes = { "framedPanel" },
                                        styles = ThemeEngine.GetStyles(),
                                        width = 600,
                                        height = 600,
                                        floating = true,
                                        halign = "center",
                                        valign = "center",

                                        create = function(element)
                                            ThemeEngine.OnThemeChanged(mod, function()
                                                if element.valid then
                                                    element.styles = ThemeEngine.GetStyles()
                                                end
                                            end)
                                        end,

                                        gui.Label {
                                            classes = { "modalTitle" },
                                            text = "Error Uploading Cover Art",
                                        },

                                        gui.Label {
                                            classes = { "modalMessage" },
                                            text = message,
                                        },

                                        gui.Panel {
                                            width = "auto",
                                            height = "auto",
                                            halign = "center",
                                            valign = "bottom",
                                            vmargin = 16,
                                            gui.Button {
                                                text = "Close",
                                                halign = "center",
                                                click = function(element)
                                                    modal:DestroySelf()
                                                end,
                                            },
                                        },
                                    }

                                    element.root:AddChild(modal)
                                end,
                            }
                        end,


                    }
                end,

                styles = {
                    {
                        transitionTime = 0.1,
                        selectors = { "hover" },
                        brightness = 0.5,
                    },
                },

                gui.Panel{
                    interactable = false,
                    width = "100%",
                    height = "100%",
                    bgcolor = "white",
                    bgimage = m_game.coverart or "panels/backgrounds/delian-tomb-bg.png",
                    refreshGames = function(element)
                        element.bgimage = m_game.coverart or "panels/backgrounds/delian-tomb-bg.png"
                    end,
                },

                gui.Label {
                    gui.Label {
                        fontSize = 10,
                        floating = true,
                        bold = true,
                        valign = "bottom",
                        halign = "center",
                        text = "Ideal Image Size: 1920x1080",
                        color = "white",
                        opacity = 0.5,
                        vmargin = 2,
                        width = "auto",
                        height = "auto",
                    },
                    id = "coverartBand",
                    interactable = false,
                    width = "100%",
                    height = "25%",
                    valign = "center",
                    bgimage = "panels/square.png",
                    bgcolor = "black",
                    opacity = 0.9,
                    color = "white",
                    textAlignment = "center",
                    fontSize = 24,
                    text = "Choose Cover Art",
                    styles = {
                        {
                            selectors = { "#coverartBand" },
                            hidden = 1,
                        },
                        {
                            transitionTime = 0.1,
                            selectors = { "#coverartBand", "parent:hover" },
                            hidden = 0,
                        },
                    },
                },
            },

            -- Local games don't have a shareable invite code -- they live on
            -- a server process tied to this user's machine. Show "Offline
            -- Game" + a Deploy Online button in place of the copy-the-code
            -- panel. The deploy button kicks off the same local->DO promote
            -- flow the titlescreen's Invite Players button uses.
            gui.Label {
                tmargin = 8,
                text = cond(m_game.storage == 3, "Offline Game", "Invite Code:"),
            },

            -- Lua `and`/`or` short-circuits, so only the chosen branch's
            -- panel constructor actually runs here. Using cond() would
            -- eagerly evaluate both and leak an unattached panel.
            (m_game.storage == 3 and (
                -- IIFE so the Deploy Online button can share locals with
                -- its inline progress bar + status label for the promote
                -- flow. Clicking the button hides it, reveals the progress
                -- controls, and drives lobby:PromoteLocalGame. On success
                -- the surrounding editor is destroyed and a fresh editor
                -- for the newly-deployed online game replaces it, so the
                -- settings dialog naturally refreshes to the cloud variant
                -- (invite-code panel, etc.) without us having to shuffle
                -- individual fields.
                (function()
                    local deployButton
                    local progressLabel
                    local progressBar
                    local container

                    local function startDeploy()
                        deployButton:SetClass("hidden", true)
                        progressLabel:SetClass("hidden", false)
                        progressBar:SetClass("hidden", false)

                        lobby:PromoteLocalGame {
                            gameid = m_game.gameid,
                            progress = function(status, pct)
                                if container == nil or not container.valid then return end
                                if progressLabel.valid then progressLabel.text = status end
                                if progressBar.valid then progressBar:SetValue(pct or 0) end
                            end,
                            complete = function(success, newGameid, err)
                                if container == nil or not container.valid then return end
                                if success then
                                    if progressLabel.valid then progressLabel.text = "Done! Opening deployed game..." end
                                    if progressBar.valid then progressBar:SetValue(1) end
                                    dmhub.Schedule(0.5, function()
                                        if resultPanel == nil or not resultPanel.valid then return end
                                        local newGame = nil
                                        for _, g in ipairs(lobby.games or {}) do
                                            if g.gameid == newGameid then
                                                newGame = g
                                                break
                                            end
                                        end
                                        if newGame ~= nil then
                                            resultPanel.root:AddChild(CreateGameEditor { game = newGame })
                                        end
                                        resultPanel:DestroySelf()
                                    end)
                                else
                                    if progressLabel.valid then
                                        progressLabel.text = "Deployment failed: " .. (err or "unknown error")
                                        progressLabel:SetClass("danger", true)
                                    end
                                    if progressBar.valid then progressBar:SetClass("hidden", true) end
                                    if deployButton.valid then deployButton:SetClass("hidden", false) end
                                end
                            end,
                        }
                    end

                    deployButton = gui.Button {
                        text = "Deploy Online",
                        width = 360,
                        height = 36,
                        fontSize = 18,
                        halign = "center",
                        click = function(element) startDeploy() end,
                    }
                    progressLabel = gui.Label {
                        classes = { "hidden" },
                        text = "Preparing...",
                        fontSize = 12,
                        halign = "center",
                        textAlignment = "center",
                        width = 360,
                        height = "auto",
                        vmargin = 2,
                    }
                    progressBar = gui.ProgressBar {
                        classes = { "hidden" },
                        width = 360,
                        height = 24,
                        value = 0,
                        halign = "center",
                    }
                    container = gui.Panel {
                        width = 360,
                        height = "auto",
                        halign = "center",
                        vmargin = 0,
                        flow = "vertical",
                        deployButton,
                        progressLabel,
                        progressBar,
                    }
                    return container
                end)()
            )) or (
                gui.Panel {
                    -- Custom invite-code panel: themed @border for the frame
                    -- and @fg for the icon tint. The {bordered} class would
                    -- skip cornerRadius + beveledcorners, so we keep this as
                    -- a per-instance MergeStyles block routed through the
                    -- parent ThemeEngine cascade.
                    styles = ThemeEngine.MergeStyles{
                        {
                            selectors = { "infoPanel" },
                            bgimage = "panels/square.png",
                            bgcolor = "clear",
                            height = 60,
                            borderColor = "@border",
                            borderWidth = 2,
                            cornerRadius = 8,
                            beveledcorners = true,
                        },
                        {
                            selectors = { "infoPanel", "selectable", "hover" },
                            transitionTime = 0.2,
                            brightness = 1.5,
                        },
                        {
                            selectors = { "infoLabel" },
                            fontSize = 32,
                            minFontSize = 12,
                            textAlignment = "right",
                            hmargin = 24,
                            halign = "right",
                            valign = "center",
                            width = "60%",
                            height = "auto",
                        },
                        {
                            selectors = { "infoIcon" },
                            height = "70%",
                            width = "100% height",
                            bgcolor = "@fg",
                            halign = "left",
                            valign = "center",
                            hmargin = 16,
                        },
                        {
                            selectors = { "infoIcon", "parentSelectable", "parent:hover" },
                            brightness = 1.5,
                            transitionTime = 0.1,
                        },

                    },


                    classes = { "infoPanel", "selectable" },
                    height = 30,
                    width = "80%",
                    halign = "center",
                    vmargin = 0,
                    click = function(element)
                        local tooltip = gui.Tooltip { text = "Copied to Clipboard", valign = "top", borderWidth = 0 } (
                            element)
                        dmhub.CopyToClipboard(m_game.gameid)
                    end,

                    gui.Label {
                        classes = { "infoLabel" },
                        fontSize = 16,
                        minFontSize = 16,
                        width = "70%",
                        textAlignment = "center",
                        halign = "center",
                        text = m_game.gameid,
                    },

                    gui.Panel {
                        classes = { "infoIcon", "selectable", "parentSelectable" },
                        halign = "right",
                        bgimage = "icons/icon_app/icon_app_108.png",
                        hmargin = 8,
                        height = "70%",
                        width = "100% height",
                    },
                }
            ),

            gui.Label {
                tmargin = 8,
                text = "Password:",
            },

            gui.Input {
                characterLimit = lobby.maxGamePasswordLength,
                placeholderText = "(Optional) Enter a password here...",
                password = true,

                change = function(element)
                    m_game.password = element.text
                end,
            },

            gui.Panel {
                width = "80%",
                height = "auto",
                halign = "center",
                valign = "bottom",
                vmargin = 16,
                gui.Button {
                    text = "Confirm",
                    halign = "center",
                    height = 48,
                    width = 140,
                    fontSize = 26,
                    bold = true,
                    press = function(element)
                        if mode == "create" then
                            element.root:FireEventTree("overrideLoadingScreenArt", m_game.coverart, m_game.gameid)
                            lobby:EnterGame(m_game.gameid)
                        end
                        resultPanel:DestroySelf()
                    end,
                },

                gui.Button {
                    text = "Migrate to Durable Objects",
                    halign = "left",
                    valign = "bottom",
                    fontSize = 16,
                    height = 32,
                    width = 220,
                    -- Only visible to dev users on Firebase-backed games
                    hidden = (not dmhub.GetSettingValue("dev")) or (m_game.storage ~= 0),
                    press = function(element)
                        local migrateButton = element
                        local statusLabel
                        local modal
                        modal = gui.Panel {
                            classes = { "framedPanel" },
                            floating = true,
                            width = 600,
                            height = 240,
                            halign = "center",
                            valign = "center",
                            flow = "vertical",
                            styles = ThemeEngine.GetStyles(),

                            create = function(element)
                                ThemeEngine.OnThemeChanged(mod, function()
                                    if element.valid then
                                        element.styles = ThemeEngine.GetStyles()
                                    end
                                end)
                            end,

                            gui.Label {
                                classes = { "modalTitle" },
                                text = "Migrating to Durable Objects",
                                width = "auto",
                                fontSize = 24,
                                vmargin = 12,
                            },

                            gui.Label {
                                id = "migrationStatus",
                                text = "Starting...",
                                width = "auto",
                                height = "auto",
                                halign = "center",
                                valign = "center",
                                fontSize = 16,
                                create = function(element)
                                    statusLabel = element
                                end,
                            },

                            gui.Panel {
                                halign = "center",
                                valign = "bottom",
                                vmargin = 16,
                                width = "auto",
                                height = "auto",
                                gui.Button {
                                    id = "closeMigrationBtn",
                                    text = "Close",
                                    fontSize = 16,
                                    width = 120,
                                    height = 32,
                                    halign = "center",
                                    interactable = false,
                                    click = function(element)
                                        modal:DestroySelf()
                                        resultPanel:DestroySelf()
                                    end,
                                },
                            },
                        }

                        element.root:AddChild(modal)

                        -- Disable the migrate button while running
                        migrateButton.interactable = false

                        lobby:MigrateGameToDurableObjects(m_game.gameid, {
                            progress = function(status, pct)
                                if statusLabel ~= nil and statusLabel.valid then
                                    statusLabel.text = string.format("%s (%d%%)", status, math.floor(pct * 100))
                                end
                            end,
                            complete = function(success, err)
                                if statusLabel ~= nil and statusLabel.valid then
                                    if success then
                                        statusLabel.text = "Migration complete!"
                                        statusLabel:SetClass("success", true)
                                    else
                                        statusLabel.text = string.format("Migration failed: %s", err or "unknown")
                                        statusLabel:SetClass("danger", true)
                                    end
                                end
                                local closeBtn = modal:Get("closeMigrationBtn")
                                if closeBtn ~= nil then
                                    closeBtn.interactable = true
                                end
                            end,
                        })
                    end,
                },

                gui.Button {
                    text = "Restore Old Version...",
                    halign = "left",
                    valign = "bottom",
                    fontSize = 16,
                    height = 32,
                    width = 180,
                    -- PITR rollback is only wired up for Durable-Object-backed
                    -- games (release + staging). Local games don't run the
                    -- rollback endpoints, and Firebase games don't have PITR.
                    hidden = m_game.storage ~= 1 and m_game.storage ~= 2,
                    press = function(element)
                        RunRestoreOldVersionDialog(element.root, m_game)
                    end,
                },

                gui.Button {
                    text = "Delete Game",
                    halign = "right",
                    valign = "bottom",
                    fontSize = 16,
                    height = 32,
                    width = 116,
                    press = function(element)
                        local modal
                        modal = gui.Panel {
                            classes = { "framedPanel" },
                            floating = true,
                            width = 600,
                            height = 600,
                            halign = "center",
                            valign = "center",
                            flow = "none",
                            styles = ThemeEngine.GetStyles(),

                            create = function(element)
                                ThemeEngine.OnThemeChanged(mod, function()
                                    if element.valid then
                                        element.styles = ThemeEngine.GetStyles()
                                    end
                                end)
                            end,

                            gui.Label {
                                classes = { "modalTitle" },
                                text = "Delete Game?",
                                vmargin = 8,
                            },

                            gui.Label {
                                classes = { "modalMessage" },
                                text = "Do you really want to delete this game?",
                            },

                            gui.Panel {
                                valign = "bottom",
                                halign = "center",
                                flow = "horizontal",
                                width = "80%",
                                height = "auto",
                                vmargin = 8,
                                gui.Button {
                                    width = "auto",
                                    height = "auto",
                                    fontSize = 18,
                                    vpad = 6,
                                    hpad = 8,
                                    text = "Delete",
                                    halign = "center",
                                    click = function(element)
                                        m_game:Delete()
                                        modal:DestroySelf()
                                        resultPanel:DestroySelf()
                                    end,
                                },
                                gui.Button {
                                    width = "auto",
                                    height = "auto",
                                    fontSize = 18,
                                    vpad = 6,
                                    hpad = 8,
                                    text = "Cancel",
                                    halign = "center",
                                    escapeActivates = true,
                                    click = function(element)
                                        modal:DestroySelf()
                                    end,
                                },
                            },
                        }

                        element.root:AddChild(modal)
                    end,
                }
            },

            gui.Button {
                classes = { "closeButton" },
                floating = true,
                halign = "right",
                valign = "top",
                press = function(element)
                    resultPanel:DestroySelf()
                end,
            }
        }
    }

    return resultPanel
end



-- Show a modal dialog that runs MigrateGameToDurableObjects for the given
-- game and reports progress. Called from both the game-details panel
-- "Migrate to Durable Objects" button and the dev/admin context menu on
-- the game card. `root` is the root panel to attach the modal to.
function RunMigrateToDOModal(root, game)
    local statusLabel
    local modal
    modal = gui.Panel {
        classes = { "framedPanel" },
        floating = true,
        width = 600,
        height = 240,
        halign = "center",
        valign = "center",
        bgimage = true,
        flow = "vertical",
        styles = { Styles.Default, Styles.Panel },

        gui.Label {
            text = "Migrating to Durable Objects",
            width = "auto", height = "auto",
            halign = "center", valign = "top",
            fontSize = 24, vmargin = 12,
        },

        gui.Label {
            id = "migrationStatus",
            text = "Starting...",
            width = "auto", height = "auto",
            halign = "center", valign = "center",
            fontSize = 16,
            create = function(element) statusLabel = element end,
        },

        gui.Panel {
            halign = "center", valign = "bottom", vmargin = 16,
            width = "auto", height = "auto",
            gui.Button {
                id = "closeMigrationBtn",
                text = "Close",
                fontSize = 16, width = 120, height = 32,
                halign = "center", interactable = false,
                click = function(element) modal:DestroySelf() end,
            },
        },
    }
    root:AddChild(modal)

    lobby:MigrateGameToDurableObjects(game.gameid, {
        progress = function(status, pct)
            if statusLabel ~= nil and statusLabel.valid then
                statusLabel.text = string.format("%s (%d%%)", status, math.floor(pct * 100))
            end
        end,
        complete = function(success, err)
            if statusLabel ~= nil and statusLabel.valid then
                if success then
                    statusLabel.text = "Migration complete!"
                    statusLabel.color = "#88ff88"
                else
                    statusLabel.text = string.format("Migration failed: %s", err or "unknown")
                    statusLabel.color = "#ff8888"
                end
            end
            local closeBtn = modal:Get("closeMigrationBtn")
            if closeBtn ~= nil then closeBtn.interactable = true end
        end,
    })
end

-- Show the "Restore Old Version..." dialog. Lets the user pick a point in
-- the past (preset duration or custom day/time) OR a previously-saved
-- named bookmark, then performs a Cloudflare PITR rollback via
-- lobby:PerformRollback. The two-call rollback/finalize round-trip is
-- handled inside the C# bridge; this dialog only drives the target
-- selection and surfaces progress.
--
-- Cloudflare's PITR window is 30 days, so durations longer than that are
-- rejected up front with a friendly error message.
function RunRestoreOldVersionDialog(root, game)
    local DURATION_OPTIONS = {
        { id = "5m",    text = "5 minutes ago",  seconds = 5 * 60 },
        { id = "10m",   text = "10 minutes ago", seconds = 10 * 60 },
        { id = "20m",   text = "20 minutes ago", seconds = 20 * 60 },
        { id = "30m",   text = "30 minutes ago", seconds = 30 * 60 },
        { id = "1h",    text = "1 hour ago",     seconds = 60 * 60 },
        { id = "2h",    text = "2 hours ago",    seconds = 2 * 60 * 60 },
        { id = "3h",    text = "3 hours ago",    seconds = 3 * 60 * 60 },
        { id = "4h",    text = "4 hours ago",    seconds = 4 * 60 * 60 },
        { id = "6h",    text = "6 hours ago",    seconds = 6 * 60 * 60 },
        { id = "8h",    text = "8 hours ago",    seconds = 8 * 60 * 60 },
        { id = "12h",   text = "12 hours ago",   seconds = 12 * 60 * 60 },
        { id = "18h",   text = "18 hours ago",   seconds = 18 * 60 * 60 },
        { id = "1d",    text = "1 day ago",      seconds = 86400 },
        { id = "2d",    text = "2 days ago",     seconds = 2 * 86400 },
        { id = "3d",    text = "3 days ago",     seconds = 3 * 86400 },
        { id = "4d",    text = "4 days ago",     seconds = 4 * 86400 },
        { id = "5d",    text = "5 days ago",     seconds = 5 * 86400 },
        { id = "6d",    text = "6 days ago",     seconds = 6 * 86400 },
        { id = "7d",    text = "7 days ago",     seconds = 7 * 86400 },
        { id = "2w",    text = "2 weeks ago",    seconds = 14 * 86400 },
        { id = "3w",    text = "3 weeks ago",    seconds = 21 * 86400 },
        { id = "4w",    text = "4 weeks ago",    seconds = 28 * 86400 },
        { id = "custom",text = "Custom time...", seconds = nil },
    }
    local MAX_AGE_SECONDS = 30 * 86400

    ---@type string|nil nil while a bookmark row is selected instead
    local m_selectedDurationId = "5m"
    local m_customDate = nil           -- table {year, month, day, hour, min} when "custom" picked
    local m_selectedBookmarkId = nil   -- numeric id from the bookmarks list (overrides duration)

    local configurePanel
    local progressPanel
    local progressLabel
    local statusLabel
    local closeButton
    local submitButton
    local customDateRow
    local bookmarksList
    local bookmarksSection
    local modal

    -- Build the date input row. Returns the row panel + a closure that
    -- reads the current values into a table {year, month, day, hour, min}
    -- or returns nil + error string if invalid.
    local function MakeCustomDateRow()
        local nowTbl = os.date("*t")
        local yearInput, monthInput, dayInput, hourInput, minInput

        local function makeNumberInput(initial, w)
            return gui.Input {
                text = tostring(initial),
                fontSize = 16,
                width = w,
                height = 28,
                halign = "left",
                vmargin = 0,
                hmargin = 4,
            }
        end

        yearInput  = makeNumberInput(nowTbl.year,  64)
        monthInput = makeNumberInput(nowTbl.month, 40)
        dayInput   = makeNumberInput(nowTbl.day,   40)
        hourInput  = makeNumberInput(nowTbl.hour,  40)
        minInput   = makeNumberInput(nowTbl.min,   40)

        local function readCustomDate()
            local y = tonumber(yearInput.text)
            local mo = tonumber(monthInput.text)
            local d = tonumber(dayInput.text)
            local h = tonumber(hourInput.text)
            local mi = tonumber(minInput.text)
            if y == nil or mo == nil or d == nil or h == nil or mi == nil then
                return nil, "Please enter numbers in every date/time field."
            end
            if mo < 1 or mo > 12 then return nil, "Month must be between 1 and 12." end
            if d < 1 or d > 31 then return nil, "Day must be between 1 and 31." end
            if h < 0 or h > 23 then return nil, "Hour must be between 0 and 23." end
            if mi < 0 or mi > 59 then return nil, "Minute must be between 0 and 59." end
            return { year = y, month = mo, day = d, hour = h, min = mi }
        end

        local panel = gui.Panel {
            width = "80%",
            height = "auto",
            halign = "center",
            flow = "horizontal",
            vmargin = 6,
            classes = { "hidden" },

            gui.Label { text = "Year",  width = "auto", height = "auto", fontSize = 14, valign = "center" },
            yearInput,
            gui.Label { text = "Mo",    width = "auto", height = "auto", fontSize = 14, valign = "center", hmargin = 4 },
            monthInput,
            gui.Label { text = "Day",   width = "auto", height = "auto", fontSize = 14, valign = "center", hmargin = 4 },
            dayInput,
            gui.Label { text = "Hour",  width = "auto", height = "auto", fontSize = 14, valign = "center", hmargin = 4 },
            hourInput,
            gui.Label { text = "Min",   width = "auto", height = "auto", fontSize = 14, valign = "center", hmargin = 4 },
            minInput,
        }
        return panel, readCustomDate
    end

    local readCustomDate
    customDateRow, readCustomDate = MakeCustomDateRow()

    -- Build the list of named bookmarks (filled in by an async call after
    -- the dialog opens). Each row is clickable and selects that bookmark
    -- as the rollback target; selecting a row clears the duration choice.
    bookmarksList = gui.Panel {
        -- {bordered} supplies bgimage = true + 1px @border frame; we override
        -- the corner radius for the rounded-pocket look. The translucent
        -- black bgcolor stays inline as a deliberate keep -- there's no
        -- theme token for "inset pocket overlay," it's an aesthetic shadow
        -- under the scroll region.
        classes = { "bordered" },
        width = "80%",
        height = 140,
        halign = "center",
        flow = "vertical",
        vscroll = true,
        bgcolor = "#00000040",
        cornerRadius = 4,

        gui.Label {
            classes = { "fgMuted" },
            id = "bookmarksLoading",
            text = "Loading saved bookmarks...",
            width = "auto",
            height = "auto",
            halign = "center",
            valign = "center",
            fontSize = 14,
        },
    }

    local function FormatBookmarkTimestamp(ms)
        if ms == nil then return "?" end
        local secs = math.floor(ms / 1000)
        return os.date("%Y-%m-%d %H:%M:%S", secs)
    end

    local function PopulateBookmarks(rows, err)
        if bookmarksList == nil or not bookmarksList.valid then return end
        -- A 404 from the bookmarks endpoint means the server has no bookmark
        -- store for this game -- not a real error, just "no bookmarks." Hide
        -- the whole bookmark section so the user only sees the duration picker.
        if err ~= nil and string.find(tostring(err), "HTTP 404", 1, true) ~= nil then
            if bookmarksSection ~= nil and bookmarksSection.valid then
                bookmarksSection:SetClass("hidden", true)
            end
            return
        end
        local newChildren = {}
        if err ~= nil then
            newChildren[#newChildren + 1] = gui.Label {
                classes = { "danger" },
                text = "Could not load bookmarks: " .. tostring(err),
                width = "auto",
                height = "auto",
                halign = "center",
                fontSize = 14,
            }
        elseif rows == nil or #rows == 0 then
            newChildren[#newChildren + 1] = gui.Label {
                classes = { "fgMuted" },
                text = "No saved bookmarks for this game.",
                width = "auto",
                height = "auto",
                halign = "center",
                fontSize = 14,
            }
        else
            for _, bm in ipairs(rows) do
                local bmId = bm.id
                local kind = bm.kind or "user"
                local label = string.format("%s  -  %s%s",
                    bm.name or "(unnamed)",
                    FormatBookmarkTimestamp(bm.createdAt),
                    kind == "auto-undo" and "  [auto-undo]" or "")
                local row
                row = gui.Panel {
                    -- {hoverable} brightens the row on hover (token-free,
                    -- theme-tracking). The selected-state fill stays as a
                    -- translucent accent overlay -- there is no theme token
                    -- for a "row highlight tint" so it is a deliberate keep.
                    classes = { "hoverable" },
                    width = "95%",
                    height = 24,
                    halign = "left",
                    flow = "horizontal",
                    hpad = 6,
                    borderBox = true,
                    bgimage = "panels/square.png",
                    bgcolor = "clear",
                    styles = {
                        { selectors = { "selected" }, bgcolor = "#5588cc60" },
                    },
                    click = function(element)
                        -- Clear duration selection, mark this row selected.
                        m_selectedBookmarkId = bmId
                        m_selectedDurationId = nil
                        if bookmarksList ~= nil and bookmarksList.valid then
                            for _, child in ipairs(bookmarksList.children) do
                                child:SetClass("selected", child == element)
                            end
                        end
                        if statusLabel ~= nil and statusLabel.valid then
                            statusLabel.text = "Bookmark selected. Press Submit to roll back."
                            statusLabel:SetClass("danger", false)
                            statusLabel:SetClass("info", true)
                        end
                    end,

                    gui.Label {
                        -- interactable=false so the click reaches the row
                        -- Panel above instead of being swallowed by the label.
                        -- Auto-undo bookmarks get the themed `info` accent so
                        -- they stand out from regular user bookmarks.
                        classes = { kind == "auto-undo" and "info" or nil },
                        interactable = false,
                        text = label,
                        width = "auto",
                        height = "auto",
                        fontSize = 14,
                        valign = "center",
                    },
                }
                newChildren[#newChildren + 1] = row
            end
        end
        bookmarksList.children = newChildren
    end

    -- Build the timestamp (in ms since epoch) that we'll roll back to,
    -- given the current dialog state. Returns (ms, nil) on success or
    -- (nil, errorString) on validation failure.
    local function ResolveTimestampMs()
        local opt = nil
        for _, o in ipairs(DURATION_OPTIONS) do
            if o.id == m_selectedDurationId then opt = o break end
        end
        if opt == nil then
            return nil, "Pick a rollback time."
        end
        local nowSecs = os.time()
        if opt.id == "custom" then
            local date, err = readCustomDate()
            if date == nil then return nil, err end
            local targetSecs = os.time(date)
            if targetSecs == nil then
                return nil, "Could not parse that date. Try different values."
            end
            if targetSecs >= nowSecs then
                return nil, "Custom time must be in the past."
            end
            if (nowSecs - targetSecs) > MAX_AGE_SECONDS then
                return nil, "Rollback can only go back up to 30 days."
            end
            return targetSecs * 1000, nil
        else
            local targetSecs = nowSecs - opt.seconds
            return targetSecs * 1000, nil
        end
    end

    -- Submit handler. Builds the rollback options table and kicks off
    -- lobby:PerformRollback. Hides the configure controls, shows the
    -- progress panel until completion.
    local function DoSubmit()
        local options
        if m_selectedBookmarkId ~= nil then
            options = {
                bookmarkId = m_selectedBookmarkId,
                note = "Rollback initiated from settings dialog",
            }
        else
            local ms, err = ResolveTimestampMs()
            if ms == nil then
                statusLabel.text = err or "Invalid selection"
                statusLabel:SetClass("info", false)
                statusLabel:SetClass("danger", true)
                return
            end
            options = {
                timestampMs = ms,
                note = "Rollback initiated from settings dialog",
            }
        end

        configurePanel:SetClass("hidden", true)
        progressPanel:SetClass("hidden", false)
        progressLabel.text = "Starting rollback..."
        progressLabel:SetClass("success", false)
        progressLabel:SetClass("danger", false)
        submitButton:SetClass("hidden", true)
        closeButton.interactable = false
        closeButton.text = "Close"

        options.progress = function(status, pct)
            if progressLabel ~= nil and progressLabel.valid then
                progressLabel.text = string.format("%s (%d%%)", status, math.floor((pct or 0) * 100))
            end
        end
        options.complete = function(success, detail)
            if progressLabel ~= nil and progressLabel.valid then
                if success then
                    progressLabel.text = "Rollback complete!"
                    progressLabel:SetClass("danger", false)
                    progressLabel:SetClass("success", true)
                else
                    progressLabel.text = "Rollback failed: " .. tostring(detail or "unknown error")
                    progressLabel:SetClass("success", false)
                    progressLabel:SetClass("danger", true)
                end
            end
            if closeButton ~= nil and closeButton.valid then
                closeButton.interactable = true
            end
        end

        lobby:PerformRollback(game.gameid, options)
    end

    local explanation = gui.Label {
        text = "This restores the game to an earlier point in time using Cloudflare's " ..
               "point-in-time recovery. Choose how far back to go (up to 30 days) or " ..
               "pick a saved bookmark. Any changes made since that point will be lost. " ..
               "An 'undo' bookmark of the current state will be saved automatically so " ..
               "you can recover from a mistaken rollback.",
        width = "80%",
        height = "auto",
        halign = "center",
        textAlignment = "left",
        fontSize = 14,
        vmargin = 8,
    }

    local durationDropdown = gui.Dropdown {
        width = "80%",
        height = 32,
        halign = "center",
        fontSize = 16,
        options = DURATION_OPTIONS,
        idChosen = m_selectedDurationId,
        change = function(element)
            ---@cast element Dropdown
            m_selectedDurationId = element.idChosen --[[@as string]]
            m_selectedBookmarkId = nil
            customDateRow:SetClass("hidden", element.idChosen ~= "custom")
            if bookmarksList ~= nil and bookmarksList.valid then
                for _, child in ipairs(bookmarksList.children) do
                    child:SetClass("selected", false)
                end
            end
        end,
    }

    statusLabel = gui.Label {
        text = "",
        width = "80%",
        height = "auto",
        halign = "center",
        fontSize = 14,
        vmargin = 4,
    }

    configurePanel = gui.Panel {
        width = "100%",
        height = "auto",
        halign = "center",
        flow = "vertical",
        vmargin = 4,

        explanation,

        gui.Label {
            text = "Roll back to:",
            width = "80%", height = "auto", halign = "center",
            fontSize = 16, textAlignment = "left", tmargin = 4,
        },
        durationDropdown,
        customDateRow,

        -- Header + list grouped so they can be hidden together if the server
        -- has no bookmark store for this game (404 on /admin/bookmarks/...).
        gui.Panel {
            width = "100%",
            height = "auto",
            halign = "center",
            flow = "vertical",
            create = function(element) bookmarksSection = element end,

            gui.Label {
                text = "Or restore to a saved bookmark (click a row, then press Submit):",
                width = "80%", height = "auto", halign = "center",
                fontSize = 16, textAlignment = "left", tmargin = 12,
            },
            bookmarksList,
        },

        statusLabel,
    }

    progressLabel = gui.Label {
        text = "",
        width = "80%",
        height = "auto",
        halign = "center",
        valign = "center",
        textAlignment = "center",
        fontSize = 18,
    }

    progressPanel = gui.Panel {
        width = "100%",
        height = "auto",
        halign = "center",
        valign = "center",
        flow = "vertical",
        classes = { "hidden" },

        progressLabel,
    }

    submitButton = gui.Button {
        text = "Submit",
        halign = "center",
        height = 40,
        width = 140,
        fontSize = 20,
        bold = true,
        hmargin = 8,
        click = function(element)
            DoSubmit()
        end,
    }

    closeButton = gui.Button {
        text = "Cancel",
        halign = "center",
        height = 40,
        width = 140,
        fontSize = 18,
        hmargin = 8,
        escapeActivates = true,
        click = function(element)
            modal:DestroySelf()
        end,
    }

    -- Dialog-internal extras: the date-number inputs need auto width and
    -- 16pt sizing; the {input} theme rule provides border/font/color via
    -- @tokens, so we only override geometry here.
    local m_dialogStylesExtras = {
        {
            selectors = { "input" },
            width = "auto",
            fontSize = 16,
        },
    }

    modal = gui.Panel {
        floating = true,
        width = "100%",
        height = "100%",
        bgcolor = "clear",
        bgimage = true,
        styles = ThemeEngine.MergeStyles(m_dialogStylesExtras),

        -- Live re-theming: MergeStyles is a one-shot snapshot; subscribe so
        -- the dialog recolors when the active theme/scheme changes. Guard
        -- with .valid so the callback no-ops after the dialog closes.
        create = function(element)
            ThemeEngine.OnThemeChanged(mod, function()
                if element.valid then
                    element.styles = ThemeEngine.MergeStyles(m_dialogStylesExtras)
                end
            end)
        end,

        gui.Panel {
            classes = { "framedPanel" },
            width = 800,
            height = 900,
            halign = "center",
            valign = "center",
            flow = "vertical",

            gui.Label {
                classes = { "dialogTitle" },
                text = "Restore Old Version",
                halign = "center",
                valign = "top",
                width = "auto",
                height = "auto",
                fontSize = 32,
                textAlignment = "center",
            },

            gui.Divider {
                tmargin = 4,
                bmargin = 8,
            },

            configurePanel,
            progressPanel,

            gui.Panel {
                width = "80%",
                height = "auto",
                halign = "center",
                valign = "bottom",
                flow = "horizontal",
                vmargin = 16,
                submitButton,
                closeButton,
            },

            gui.Button {
                classes = { "closeButton" },
                floating = true,
                halign = "right",
                valign = "top",
                press = function(element)
                    modal:DestroySelf()
                end,
            },
        },
    }

    root:AddChild(modal)

    -- Fire off the bookmark list query. Callback resolves asynchronously.
    lobby:ListRollbackBookmarks(game.gameid, function(rows, err)
        PopulateBookmarks(rows, err)
    end)
end

-- Show a modal dialog that runs MigrateGameToStagingDurableObjects for the
-- given game and reports progress. Used by the dev/admin context menu on
-- the game card. Unlike RunCloneToStagingModal, this migrates the existing
-- game (same gameid) to staging rather than creating a new copy.
function RunMigrateToStagingModal(root, game)
    local statusLabel
    local modal
    modal = gui.Panel {
        classes = { "framedPanel" },
        floating = true,
        width = 600,
        height = 240,
        halign = "center",
        valign = "center",
        bgimage = true,
        flow = "vertical",
        styles = { Styles.Default, Styles.Panel },

        gui.Label {
            text = "Migrating to Staging DO",
            width = "auto", height = "auto",
            halign = "center", valign = "top",
            fontSize = 24, vmargin = 12,
        },

        gui.Label {
            id = "migrationStatus",
            text = "Starting...",
            width = "auto", height = "auto",
            halign = "center", valign = "center",
            fontSize = 16,
            create = function(element) statusLabel = element end,
        },

        gui.Panel {
            halign = "center", valign = "bottom", vmargin = 16,
            width = "auto", height = "auto",
            gui.Button {
                id = "closeMigrationBtn",
                text = "Close",
                fontSize = 16, width = 120, height = 32,
                halign = "center", interactable = false,
                click = function(element) modal:DestroySelf() end,
            },
        },
    }
    root:AddChild(modal)

    lobby:MigrateGameToStagingDurableObjects(game.gameid, {
        progress = function(status, pct)
            if statusLabel ~= nil and statusLabel.valid then
                statusLabel.text = string.format("%s (%d%%)", status, math.floor(pct * 100))
            end
        end,
        complete = function(success, err)
            if statusLabel ~= nil and statusLabel.valid then
                if success then
                    statusLabel.text = "Migration to staging complete!"
                    statusLabel.color = "#88ff88"
                else
                    statusLabel.text = string.format("Migration failed: %s", err or "unknown")
                    statusLabel.color = "#ff8888"
                end
            end
            local closeBtn = modal:Get("closeMigrationBtn")
            if closeBtn ~= nil then closeBtn.interactable = true end
        end,
    })
end

-- Show a modal dialog that runs CloneGameToLocal for the given game,
-- producing a new offline (Local) game. Source may be Firebase, DO, or
-- DO Staging. Used by the dev/admin context menu.
function RunCloneToLocalModal(root, game)
    local statusLabel
    local modal
    modal = gui.Panel {
        classes = { "framedPanel" },
        floating = true,
        width = 600,
        height = 240,
        halign = "center",
        valign = "center",
        bgimage = true,
        flow = "vertical",
        styles = { Styles.Default, Styles.Panel },

        gui.Label {
            text = "Cloning to Offline Game",
            width = "auto", height = "auto",
            halign = "center", valign = "top",
            fontSize = 24, vmargin = 12,
        },

        gui.Label {
            id = "cloneStatus",
            text = "Starting...",
            width = "auto", height = "auto",
            halign = "center", valign = "center",
            fontSize = 16,
            create = function(element) statusLabel = element end,
        },

        gui.Panel {
            halign = "center", valign = "bottom", vmargin = 16,
            width = "auto", height = "auto",
            gui.Button {
                id = "closeCloneBtn",
                text = "Close",
                fontSize = 16, width = 120, height = 32,
                halign = "center", interactable = false,
                click = function(element) modal:DestroySelf() end,
            },
        },
    }
    root:AddChild(modal)

    lobby:CloneGameToLocal(game.gameid, {
        progress = function(status, pct)
            if statusLabel ~= nil and statusLabel.valid then
                statusLabel.text = string.format("%s (%d%%)", status, math.floor(pct * 100))
            end
        end,
        complete = function(success, newGameid, err)
            if statusLabel ~= nil and statusLabel.valid then
                if success then
                    statusLabel.text = string.format("Clone complete! New game: %s", newGameid or "?")
                    statusLabel.color = "#88ff88"
                else
                    statusLabel.text = string.format("Clone failed: %s", err or "unknown")
                    statusLabel.color = "#ff8888"
                end
            end
            local closeBtn = modal:Get("closeCloneBtn")
            if closeBtn ~= nil then closeBtn.interactable = true end
        end,
    })
end

-- Show a modal dialog that runs CloneDOGameToOtherEnvironment for the given
-- DO-backed game. The clone goes to the OTHER DO environment (release ->
-- staging, or staging -> release). Used by the dev/admin context menu.
function RunCloneDOToOtherEnvModal(root, game)
    -- storage: 1 = DurableObjects, 2 = DurableObjectsStaging
    local targetLabel
    if game.storage == 1 then
        targetLabel = "Staging DO"
    elseif game.storage == 2 then
        targetLabel = "Durable Objects"
    else
        targetLabel = "other DO env"
    end

    local statusLabel
    local modal
    modal = gui.Panel {
        classes = { "framedPanel" },
        floating = true,
        width = 600,
        height = 240,
        halign = "center",
        valign = "center",
        bgimage = true,
        flow = "vertical",
        styles = { Styles.Default, Styles.Panel },

        gui.Label {
            text = "Cloning to " .. targetLabel,
            width = "auto", height = "auto",
            halign = "center", valign = "top",
            fontSize = 24, vmargin = 12,
        },

        gui.Label {
            id = "cloneStatus",
            text = "Starting...",
            width = "auto", height = "auto",
            halign = "center", valign = "center",
            fontSize = 16,
            create = function(element) statusLabel = element end,
        },

        gui.Panel {
            halign = "center", valign = "bottom", vmargin = 16,
            width = "auto", height = "auto",
            gui.Button {
                id = "closeCloneBtn",
                text = "Close",
                fontSize = 16, width = 120, height = 32,
                halign = "center", interactable = false,
                click = function(element) modal:DestroySelf() end,
            },
        },
    }
    root:AddChild(modal)

    lobby:CloneDOGameToOtherEnvironment(game.gameid, {
        progress = function(status, pct)
            if statusLabel ~= nil and statusLabel.valid then
                statusLabel.text = string.format("%s (%d%%)", status, math.floor(pct * 100))
            end
        end,
        complete = function(success, newGameid, err)
            if statusLabel ~= nil and statusLabel.valid then
                if success then
                    statusLabel.text = string.format("Clone complete! New game: %s", newGameid or "?")
                    statusLabel.color = "#88ff88"
                else
                    statusLabel.text = string.format("Clone failed: %s", err or "unknown")
                    statusLabel.color = "#ff8888"
                end
            end
            local closeBtn = modal:Get("closeCloneBtn")
            if closeBtn ~= nil then closeBtn.interactable = true end
        end,
    })
end

-- Show a modal dialog that runs CloneFirebaseGameToStagingDO for the given
-- game and reports progress. Used by both the game-details panel button
-- and the dev/admin context menu on the game card.
function RunCloneToStagingModal(root, game)
    local statusLabel
    local modal
    modal = gui.Panel {
        classes = { "framedPanel" },
        floating = true,
        width = 600,
        height = 240,
        halign = "center",
        valign = "center",
        bgimage = true,
        flow = "vertical",
        styles = { Styles.Default, Styles.Panel },

        gui.Label {
            text = "Cloning to Staging DO",
            width = "auto", height = "auto",
            halign = "center", valign = "top",
            fontSize = 24, vmargin = 12,
        },

        gui.Label {
            id = "cloneStatus",
            text = "Starting...",
            width = "auto", height = "auto",
            halign = "center", valign = "center",
            fontSize = 16,
            create = function(element) statusLabel = element end,
        },

        gui.Panel {
            halign = "center", valign = "bottom", vmargin = 16,
            width = "auto", height = "auto",
            gui.Button {
                id = "closeCloneBtn",
                text = "Close",
                fontSize = 16, width = 120, height = 32,
                halign = "center", interactable = false,
                click = function(element) modal:DestroySelf() end,
            },
        },
    }
    root:AddChild(modal)

    lobby:CloneFirebaseGameToStagingDO(game.gameid, {
        progress = function(status, pct)
            if statusLabel ~= nil and statusLabel.valid then
                statusLabel.text = string.format("%s (%d%%)", status, math.floor(pct * 100))
            end
        end,
        complete = function(success, newGameid, err)
            if statusLabel ~= nil and statusLabel.valid then
                if success then
                    statusLabel.text = string.format("Clone complete! New game: %s", newGameid or "?")
                    statusLabel.color = "#88ff88"
                else
                    statusLabel.text = string.format("Clone failed: %s", err or "unknown")
                    statusLabel.color = "#ff8888"
                end
            end
            local closeBtn = modal:Get("closeCloneBtn")
            if closeBtn ~= nil then closeBtn.interactable = true end
        end,
    })
end


--The "Leave Game?" dialog: leaving takes the game off your list. Used by a Player card's X
--and by CodexFrontPage.LeaveGame.
local function ShowLeaveGameDialog(root, game)
    local modal
    modal = gui.Panel {
        classes = { "framedPanel" },
        floating = true,
        width = 600,
        height = 600,
        halign = "center",
        valign = "center",
        flow = "none",
        styles = ThemeEngine.GetStyles(),

        create = function(element)
            ThemeEngine.OnThemeChanged(mod, function()
                if element.valid then
                    element.styles = ThemeEngine.GetStyles()
                end
            end)
        end,

        gui.Label {
            classes = { "modalTitle" },
            text = "Leave Game?",
            vmargin = 8,
        },

        gui.Label {
            classes = { "modalMessage" },
            text = "Do you really want to leave this game?",
        },

        gui.Panel {
            valign = "bottom",
            halign = "center",
            flow = "horizontal",
            width = "80%",
            height = "auto",
            vmargin = 8,
            gui.Button {
                width = "auto",
                height = "auto",
                fontSize = 18,
                vpad = 6,
                hpad = 8,
                text = "Leave Game",
                halign = "center",
                click = function(element)
                    game:Leave()
                    element.root:FireEventTree("refreshLobby")
                    modal:DestroySelf()
                end,
            },

            gui.Button {
                width = "auto",
                height = "auto",
                fontSize = 18,
                vpad = 6,
                hpad = 8,
                text = "Cancel",
                halign = "center",
                escapeActivates = true,
                click = function(element)
                    modal:DestroySelf()
                end,
            },
        },
    }

    root:AddChild(modal)
end


local function MakeGamePanel(gameIndex)
    --Typed non-optional: it is nil only while the card is hidden, when the card's
    --refreshGames halts propagation to its children and hidden panels take no
    --input. The few readers that can run before that check for nil themselves.
    ---@type LuaGameInfo
    local m_game = nil

    local addGameButton = gui.Panel {
        classes = { "hidden" },
        bgimage = true,
        bgcolor = "black",
        opacity = 0.9,
        width = "100%",
        height = "100%",

        press = function(element)
            element.root:FireEventTree("titlescreenCreateGame")
            audio.FireSoundEvent("Mouse.Click")
        end,

        hover = function ()
            audio.FireSoundEvent("Mouse.Hover")
        end,

        gui.Panel {
            bgimage = "ui-icons/Plus.png",
            bgcolor = "white",
            width = 96,
            height = 96,
            halign = "center",
            valign = "center",
            styles = {
                {
                    brightness = 0.8,
                },
                {
                    selectors = { "parent:hover" },
                    scale = 1.1,
                    brightness = 1,
                    transitionTime = 0.1,
                }
            }

        }
    }

    --make game king panel
    local gamePanel = gui.Panel {

        bgimage = true,
        bgcolor = "black",
        opacity = 0.9,
        width = "100%",
        height = "100%",


        flow = "horizontal",

        hover = function(element)
            element:SetClassTree("hovergame", true)
        end,

        dehover = function(element)
            element:SetClassTree("hovergame", false)
        end,

        -- Dev/admin context menu. Gives access to Clone-to-Staging and
        -- Migrate-to-DO from any game card, including games where the
        -- user is just a player (the regular buttons are only exposed
        -- from the game-details panel that only game owners can open).
        rightClick = function(element)
            if m_game == nil then return end
            if not (dmhub.GetSettingValue("dev") or dmhub.isAdminAccount) then return end

            local entries = {}

            if m_game.storage == 0 then
                -- Firebase-backed: offer clone and migrate
                table.insert(entries, {
                    text = "Clone to Staging DO",
                    click = function()
                        RunCloneToStagingModal(element.root, m_game)
                    end,
                })
                table.insert(entries, {
                    text = "Migrate to Staging DO",
                    click = function()
                        RunMigrateToStagingModal(element.root, m_game)
                    end,
                })
                table.insert(entries, {
                    text = "Migrate to Durable Objects",
                    click = function()
                        RunMigrateToDOModal(element.root, m_game)
                    end,
                })
            elseif m_game.storage == 1 then
                -- Release DO: offer cloning a copy to Staging DO
                table.insert(entries, {
                    text = "Clone to Staging DO",
                    click = function()
                        RunCloneDOToOtherEnvModal(element.root, m_game)
                    end,
                })
            elseif m_game.storage == 2 then
                -- Staging DO: offer cloning a copy to release Durable Objects
                table.insert(entries, {
                    text = "Clone to Durable Objects",
                    click = function()
                        RunCloneDOToOtherEnvModal(element.root, m_game)
                    end,
                })
            end

            -- Clone to an offline (Local) game is available from any online
            -- backend: Firebase, DO, or DO Staging.
            if m_game.storage == 0 or m_game.storage == 1 or m_game.storage == 2 then
                table.insert(entries, {
                    text = "Clone to Offline Game",
                    click = function()
                        RunCloneToLocalModal(element.root, m_game)
                    end,
                })
            end

            if #entries == 0 then return end

            element.popup = gui.ContextMenu {
                width = 260,
                entries = entries,
                click = function() element.popup = nil end,
            }
        end,

        refreshGames = function(element, orderedGames, baseIndex)
            local index = baseIndex + gameIndex
            --a campaign still downloading shows loadingPanel instead.
            local loading = CampaignRearrange.IsPlaceholder(orderedGames[index])
            m_game = orderedGames[index]
            if loading then
                --nil while the card is hidden, as its declaration says.
                ---@diagnostic disable-next-line: cast-local-type
                m_game = nil
            end
            if m_game == nil then
                element:SetClass("hidden", true)
                addGameButton:SetClass("hidden", loading or #lobby.games >= MaxGamesAllowed())
                element:HaltEventPropagation()
                return
            end

            addGameButton:SetClass("hidden", true)
            element:SetClass("hidden", false)
        end,

        --game image panel
        gui.Panel {

            bgcolor = "white",
            width = "177.778% height",
            height = "100%",


            refreshGames = function(element)
                element.bgimage = m_game.coverart
            end,

            gui.Panel {
                -- playCampaignButton class supplies the @fg bgcolor tint
                -- via the Campaigns column's MergeStyles extras (multiplies
                -- the button.png texture with the active scheme's @fg).
                -- Hover/press brightness multipliers stay local to this
                -- panel.
                classes = { "playCampaignButton" },
                styles = {
                    {
                        selectors = { "~hovergame" },
                        opacity = 0,
                        transitionTime = 0.1,
                    },
                    {
                        selectors = { "hover", "~label" },
                        brightness = 1.4,
                        scale = 1.04,
                    },
                    {
                        selectors = { "press" },
                        brightness = 0.7,
                    },
                },

                bgimage = "panels/titlescreen/button.png",

                height = 131 * 0.4,
                width = 632 * 0.4,

                halign = "center",
                valign = "bottom",

                bmargin = 3,

                -- Hide Play for a local game whose data lives on another
                -- computer. Entering it would have the local server create a
                -- fresh empty game.db and serve an empty game.
                refreshGames = function(element)
                    element:SetClass("collapsed", m_game ~= nil and m_game.storage == 3 and not m_game.hasLocalData)
                end,

                hover = function ()

                    audio.FireSoundEvent("Mouse.Hover")

                end,

                press = function(element)
                    if m_game.storage == 3 and not m_game.hasLocalData then
                        return
                    end
                    element.root:FireEventTree("overrideLoadingScreenArt", m_game.coverart, m_game.gameid)
                    lobby:EnterGame(m_game.gameid)
                    audio.FireSoundEvent("Mouse.Click")
                end,

                gui.Label {
                    -- playCampaignLabel class supplies @fgInverse text
                    -- color via the Campaigns column's MergeStyles extras
                    -- (contrasts against the @fg-tinted button below).
                    classes = { "playCampaignLabel" },
                    text = "PLAY CAMPAIGN",
                    fontSize = 18,
                    fontFace = "newzald",
                    halign = "center",
                    valign = "center",
                    width = "auto",
                    height = "auto",
                    textAlignment = "center",
                    y = 2,
                }
            }
        },

        --game info king panel
        gui.Panel {

            halign = "right",
            width = "62%",
            height = "100%",

            gui.Panel {

                width = "100%",
                height = "100%",

                flow = "vertical",


                gui.Panel {

                    width = "100%",
                    height = "20%",

                    flow = "horizontal",
                    tmargin = 0,

                    gui.Label {

                        refreshGames = function(element)
                            element.text = string.upper(m_game.description)
                        end,

                        text = "The Delian Tomb",
                        fontSize = 30,
                        minFontSize = 12,
                        fontFace = "newzald",
                        bold = true,

                        halign = "left",
                        hpad = 5,
                        valign = "center",
                        textAlignment = "left",

                        width = "100%-100",
                        height = "100%",

                        flow = "horizontal",
                    },

                    --time the game has taken.
                    gui.Panel {
                        width = "auto",
                        height = "100%",
                        halign = "right",
                        flow = "horizontal",
                        hpad = 5,
                        gui.Label {
                            refreshGames = function(element)
                                element.text = CampaignRearrange.FormatTimePlayed(m_game.timePlayed)
                            end,
                            hmargin = 4,
                            fontSize = 25,
                            bold = true,
                            fontFace = "newzald",
                            halign = "center",
                            valign = "center",
                            textAlignment = "center",
                            width = "auto",
                            height = "auto",
                        },
                    }
                },

                gui.Label {
                    classes = { "fgMuted" },
                    refreshGames = function(element)
                        element:SetClass("collapsed", m_game.owner == dmhub.loginUserid)
                        element.text = string.format(tr("<i>directed by</i> <b>%s</b>"), m_game.ownerDisplayName)
                    end,
                    fontSize = 14,
                    tmargin = -8,
                    halign = "left",
                    valign = "top",
                    width = "auto",
                    height = "auto",
                    bold = false,
                    hpad = 5,
                    vpad = 2,
                },

                gui.Label {
                    classes = { "info" },
                    hidden = not dmhub.GetSettingValue("dev"),
                    refreshGames = function(element)
                        local storage = m_game.storage
                        local backend
                        if storage == 1 then
                            backend = "Durable Objects"
                        elseif storage == 2 then
                            backend = "Durable Objects (Staging)"
                        elseif storage == 3 then
                            backend = "Offline"
                        else
                            backend = "Firebase"
                        end
                        element.text = string.format("Backend: %s", backend)
                    end,
                    fontSize = 12,
                    halign = "left",
                    valign = "top",
                    width = "auto",
                    height = "auto",
                    hpad = 5,
                    tmargin = -4,
                },

                gui.Label {
                    refreshGames = function(element)
                        element.text = m_game.descriptionDetails
                    end,

                    text = "The Delian Tomb",
                    fontSize = 16,
                    fontFace = "newzald",

                    halign = "left",
                    hpad = 5,
                    valign = "top",
                    textAlignment = "topleft",

                    -- The card is a fixed 176px box but line height tracks
                    -- the Font Size setting, so a fixed fraction cannot fit
                    -- the blurb at every setting: the old "30%" (52.8px) is
                    -- 3 lines at 80%, 2 at 100% and only 1 at 140%, while
                    -- leaving dead space above the bottom-aligned pill.
                    -- "available" instead claims whatever the card has left
                    -- after the title row, backend line and bottom pill, so
                    -- the blurb gets every line that actually fits (and it
                    -- adapts to whichever bottom control this card shows).
                    -- TMP then ellipsizes the remainder: overflow mode is a
                    -- plain assignment to the TextMeshPro component, so it
                    -- fits whole wrapped lines and truncates, never shrinks.
                    -- Do NOT add minFontSize here: an autoshrink floor wins
                    -- over the overflow mode and squeezes the blurb down to
                    -- unreadable instead of truncating it.
                    textOverflow = "Ellipsis",

                    width = "100%",
                    height = "100% available",

                    flow = "horizontal",
                },

                gui.Label {
                    -- gameIdPill class supplies @fg text color, @border
                    -- frame, and @surfaceLinear gradient via the Campaigns
                    -- column's MergeStyles extras. The rule re-resolves on
                    -- theme/scheme change via the column's OnThemeChanged.
                    classes = { "gameIdPill" },
                    textAlignment = "center",
                    fontSize = 14,
                    -- Fixed 360x36 pill: let the long gameid autoshrink at
                    -- large Font Size settings instead of overflowing.
                    minFontSize = 10,
                    bold = true,
                    width = 360,
                    height = 36,
                    bgimage = true,
                    bgcolor = "white",                 -- image-tint-neutral so the gradient paints
                    borderWidth = 1,
                    beveledcorners = true,
                    cornerRadius = 10,
                    multimonitor = { "streamermode" },
                    valign = "bottom",
                    vmargin = 4,
                    hmargin = 4,
                    monitor = function(element)
                        element:FireEvent("refreshGames")
                    end,
                    refreshGames = function(element)
                        if m_game ~= nil then
                            -- Hide the gameid copy label for local games; the
                            -- id is a local-only GUID that nobody can join.
                            -- The "Invite Players" button shows in its place.
                            -- Must be "collapsed", not "hidden": a hidden
                            -- panel still occupies its 36px + margins, which
                            -- stacks with the Invite button and steals two
                            -- lines from the blurb above (height is
                            -- "100% available", so it only gets what the
                            -- bottom controls leave behind).
                            element:SetClass("collapsed", m_game.storage == 3)

                            local gameid = m_game.gameid
                            if g_streamerModeSetting:Get() then
                                -- Mask the gameid with asterisks tinted to
                                -- @fg so the obscured text adapts to scheme.
                                -- ResolveTokens substitutes the literal hex
                                -- of the active @fg into the markup string.
                                gameid = ThemeEngine.ResolveTokens(string.format(
                                    "<alpha=#FF><mark=@fg><color=@fg>%s</alpha></mark></color>",
                                    string.rep("*", #m_game.gameid)))
                            end
                            element.text = gameid
                        end
                    end,

                    click = function(element)
                        local tooltip = gui.Tooltip { text = "Copied to Clipboard", valign = "top", borderWidth = 0 } (
                            element)
                        dmhub.CopyToClipboard(m_game.gameid)
                    end,

                    gui.Panel {
                        -- gameIdPillIcon class supplies @fg tint via the
                        -- Campaigns column's MergeStyles extras.
                        classes = { "gameIdPillIcon" },
                        halign = "left",
                        valign = "center",
                        height = "50%",
                        width = "100% height",
                        hmargin = 12,
                        bgimage = "icons/icon_app/icon_app_108.png",
                    },
                },

                -- "Invite Players" button that replaces the gameid-copy label
                -- for local games. Clicking it starts the promote-to-DO flow.
                -- Only shown when this machine actually has the game's data --
                -- a local game created on another computer (listed here from
                -- Firebase metadata but with no local data) can't be promoted
                -- from here; the message below is shown in its place.
                gui.Button {
                    text = "Invite Players",
                    width = 360,
                    height = 36,
                    fontSize = 18,
                    valign = "bottom",
                    y = -16,
                    hmargin = 4,
                    refreshGames = function(element)
                        element:SetClass("collapsed", m_game == nil or m_game.storage ~= 3 or not m_game.hasLocalData)
                    end,
                    click = function(element)
                        ShowPromoteLocalGameDialog(m_game, element.root)
                    end,
                },

                -- Shown in place of the Invite Players button for a local game
                -- whose data lives on a different computer. The local-only
                -- gameid is useless to anyone else, so instead of offering a
                -- non-functional Play/Invite we explain how to make the game
                -- reachable from here.
                gui.Label {
                    classes = { "fgMuted" },
                    text = "This game was created on a different computer. Press Invite Players from that computer to deploy it online so you can access it anywhere.",
                    fontSize = 14,
                    width = 460,
                    height = "auto",
                    textAlignment = "center",
                    halign = "center",
                    valign = "bottom",
                    y = -8,
                    hmargin = 4,
                    refreshGames = function(element)
                        element:SetClass("collapsed", m_game == nil or m_game.storage ~= 3 or m_game.hasLocalData)
                    end,
                },


            },


        },

        gui.Button {
            classes = { "settingsButton" },
            styles = {
                {
                    selectors = { "~hovergame" },
                    opacity = 0,
                    hidden = 1,
                    transitionTime = 0.1,
                },
                {
                    selectors = { "~titlescreenDirector" },
                    hidden = 1,
                },
            },

            halign = "right",
            valign = "bottom",
            width = 24,
            height = 24,
            hmargin = 4,
            vmargin = 4,
            floating = true,
            press = function(element)
                local panel = CreateGameEditor {
                    game = m_game,
                    mode = "edit",
                }

                element.root:AddChild(panel)
            end,
        },

        gui.Button {
            classes = { "deleteButton" },
            styles = {
                {
                    selectors = { "~titlescreenPlayer" },
                    hidden = 1,
                },
                {
                    selectors = { "~hovergame" },
                    hidden = 1,
                },
            },

            halign = "right",
            valign = "bottom",
            width = 16,
            height = 16,
            hmargin = 4,
            vmargin = 4,
            floating = true,
            press = function(element)
                ShowLeaveGameDialog(element.root, m_game)
            end,
        },



    }

    --Holds the slot of a campaign whose summary is still downloading, so the
    --pages keep their positions while the list fills in.
    local loadingPanel = gui.Panel {
        classes = { "hidden" },
        bgimage = true,
        bgcolor = "black",
        opacity = 0.9,
        width = "100%",
        height = "100%",

        refreshGames = function(element, orderedGames, baseIndex)
            local entry = (orderedGames or {})[(baseIndex or 0) + gameIndex]
            element:SetClass("hidden", not CampaignRearrange.IsPlaceholder(entry))
        end,

        gui.Label {
            classes = { "fgMuted" },
            text = "Loading...",
            fontSize = 20,
            fontFace = "newzald",
            width = "auto",
            height = "auto",
            halign = "center",
            valign = "center",
        },
    }

    local resultPanel = gui.Panel {
        width = "100%",
        height = 176,
        bmargin = 10,
        gamePanel,
        addGameButton,
        loadingPanel,
    }

    return resultPanel
end

--- Shows the "Deploy Game Online" confirmation dialog and, on confirm,
--- kicks off the local-to-DO promotion flow. Uses the framed-panel modal
--- pattern from the titlescreen (same as the "Leave Game?" dialog), because
--- gui.ShowModal() doesn't show up in the titlescreen's own modal stack.
---
--- The modal morphs in place between two phases -- confirm (title + body +
--- Deploy/Cancel) and progress (title + status + progress bar + Close) --
--- rather than destroying itself and spawning a separate loading screen,
--- which would flicker and briefly leave nothing on screen.
function ShowPromoteLocalGameDialog(game, root)
    if game == nil or game.storage ~= 3 then
        return
    end

    local gameid = game.gameid

    local modal
    local confirmPhase
    local progressPhase
    local statusLabel
    local progressBar
    local closeButton

    local function startDeploy()
        confirmPhase:SetClass("hidden", true)
        progressPhase:SetClass("hidden", false)

        lobby:PromoteLocalGame {
            gameid = gameid,
            progress = function(status, pct)
                if modal == nil or not modal.valid then return end
                if statusLabel ~= nil and statusLabel.valid then
                    statusLabel.text = status
                end
                if progressBar ~= nil and progressBar.valid then
                    progressBar:SetValue(pct or 0)
                end
            end,
            complete = function(success, newGameid, err)
                if modal == nil or not modal.valid then return end
                if success then
                    if statusLabel ~= nil and statusLabel.valid then
                        statusLabel.text = "Done! Opening new game..."
                    end
                    if progressBar ~= nil and progressBar.valid then
                        progressBar:SetValue(1)
                    end
                    dmhub.Schedule(0.5, function()
                        if modal == nil or not modal.valid then return end
                        local parent = modal.root
                        local games = lobby.games or {}
                        for _, g in ipairs(games) do
                            if g.gameid == newGameid then
                                parent:AddChild(CreateGameEditor { game = g })
                                break
                            end
                        end
                        modal:DestroySelf()
                    end)
                else
                    if statusLabel ~= nil and statusLabel.valid then
                        statusLabel.text = "Deployment failed: " .. (err or "unknown error")
                        statusLabel.selfStyle.color = "red"
                    end
                    if progressBar ~= nil and progressBar.valid then
                        progressBar:SetClass("hidden", true)
                    end
                    if closeButton ~= nil and closeButton.valid then
                        closeButton:SetClass("hidden", false)
                    end
                end
            end,
        }
    end

    confirmPhase = gui.Panel {
        width = "100%",
        height = "100%",
        halign = "center",
        valign = "center",
        flow = "vertical",

        gui.Label {
            text = "Deploy Game Online?",
            width = "auto",
            height = "auto",
            halign = "center",
            fontSize = 28,
            valign = "top",
            vmargin = 16,
        },

        gui.Label {
            text = "Inviting players will deploy this game online to Durable Objects. " ..
                "The game will get a new game ID, and all its data will be copied to the cloud. " ..
                "The local copy will be deleted once the online copy is verified.",
            width = "80%",
            height = "auto",
            halign = "center",
            valign = "center",
            textAlignment = "center",
            textWrap = true,
            fontSize = 16,
        },

        gui.Panel {
            valign = "bottom",
            halign = "center",
            flow = "horizontal",
            width = "80%",
            height = "auto",
            vmargin = 16,
            gui.Button {
                width = "auto",
                height = "auto",
                fontSize = 18,
                vpad = 6,
                hpad = 12,
                text = "Deploy Online",
                halign = "center",
                hmargin = 12,
                click = function(element) startDeploy() end,
            },

            gui.Button {
                width = "auto",
                height = "auto",
                fontSize = 18,
                vpad = 6,
                hpad = 12,
                text = "Cancel",
                halign = "center",
                hmargin = 12,
                escapeActivates = true,
                click = function(element)
                    modal:DestroySelf()
                end,
            },
        },
    }

    progressPhase = gui.Panel {
        classes = { "hidden" },
        width = "100%",
        height = "100%",
        halign = "center",
        valign = "center",
        flow = "vertical",

        gui.Label {
            text = "Deploying Game Online",
            textAlignment = "center",
            fontSize = 24,
            bold = true,
            width = "auto",
            height = "auto",
            halign = "center",
            vmargin = 16,
        },

        gui.Label {
            text = "Preparing...",
            textAlignment = "center",
            fontSize = 12,
            width = "80%",
            height = 40,
            halign = "center",
            valign = "center",
            create = function(element) statusLabel = element end,
        },

        gui.ProgressBar {
            width = 480,
            height = 24,
            value = 0,
            halign = "center",
            vmargin = 8,
            create = function(element) progressBar = element end,
        },

        gui.Button {
            classes = { "hidden" },
            width = "auto",
            height = "auto",
            fontSize = 18,
            vpad = 6,
            hpad = 12,
            text = "Close",
            halign = "center",
            valign = "bottom",
            vmargin = 12,
            create = function(element) closeButton = element end,
            click = function(element)
                modal:DestroySelf()
            end,
        },
    }

    modal = gui.Panel {
        classes = { "framedPanel" },
        floating = true,
        width = 640,
        height = 360,
        halign = "center",
        valign = "center",
        bgimage = true,
        flow = "none",
        styles = {
            Styles.Default,
            Styles.Panel,
        },

        confirmPhase,
        progressPhase,
    }

    root:AddChild(modal)
end

function CreateGameLoadingScreen(moduleInfo, backend)
    local resultPanel

    resultPanel = gui.Panel {
        width = "100%",
        height = "100%",
        bgimage = true,
        bgcolor = "clear",
        floating = true,
        gui.Panel {
            styles = {
                Styles.Default,
                Styles.Panel,
            },

            classes = { "framedPanel" },
            bgimage = true,
            width = 800,
            height = 900,
            halign = "center",
            valign = "center",
            flow = "vertical",

            gui.Label {
                halign = "center",
                valign = "center",
                width = 160,
                height = "auto",
                fontSize = 18,
                textAlignment = "center",
                text = "Creating Game",
                data = {
                    n = 0,
                },
                createdGame = function(element, gameid)
                    element.data.gameid = gameid
                end,
                thinkTime = 0.2,
                think = function(element)
                    -- Once an error is showing, stop animating: the ticker below
                    -- rewrites element.text every tick and would otherwise wipe the
                    -- message out before the user could read it.
                    if element.data.errorMessage ~= nil then
                        return
                    end

                    element.data.n = (element.data.n + 1) % 4
                    local dots = string.rep(".", element.data.n)
                    element.text = "Creating Game" .. dots

                    if element.data.gameid ~= nil then
                        local gameid = element.data.gameid

                        local games = lobby.games or {}
                        for i, game in ipairs(games) do
                            print("CreateGame: Checking game", game.gameid, game.description, "vs", gameid)
                            if game.gameid == gameid then
                                local panel = CreateGameEditor {
                                    game = game,
                                }

                                print("CreateGame: Add panel")
                                resultPanel.root:AddChild(panel)
                                resultPanel:DestroySelf()

                                return
                            end
                        end
                    end
                end,
                error = function(element, message)
                    -- The engine's failure path passes the (empty) gameid rather than
                    -- a reason, so fall back to something readable.
                    if message == nil or message == "" then
                        message = "The game could not be created. Please try again."
                    end
                    element.data.errorMessage = message
                    -- The label is sized for "Creating Game..."; a sentence needs room.
                    element.selfStyle.width = 600
                    element.text = message
                    element.selfStyle.color = "red"
                end,
            },

            gui.Button{
				classes = {"closeButton"},
                floating = true,
                halign = "right",
                valign = "top",
                press = function(element)
                    resultPanel:DestroySelf()
                end,
            },
        }
    }


    lobby:CreateGame {
        description = moduleInfo.text,
        descriptionDetails = moduleInfo.descriptionDetails,
        coverart = moduleInfo.coverart,
        -- The "No Module" option carries an explicit empty startingModule (an
        -- empty string is truthy in Lua, so it wins over the id fallback) plus
        -- noSystemModule = true to suppress the mcdm-drawsteel injection.
        startingModule = moduleInfo.startingModule or moduleInfo.id,
        noSystemModule = moduleInfo.noSystemModule == true,
        -- Multi-select on the create screen: further adventures to install
        -- alongside the starting module. Engines that predate this ignore it.
        additionalModules = moduleInfo.additionalModules or {},
        backend = backend or "local",
        create = function(gameid)
            if resultPanel == nil or not resultPanel.valid then
                return
            end
            print("CreateGame: Callback in lua called", gameid)

            resultPanel:FireEventTree("createdGame", gameid)
        end,
        error = function(message)
            if resultPanel ~= nil and resultPanel.valid then
                resultPanel:FireEventTree("error", message)
            end
        end,
    }

    return resultPanel
end

function CreateGameDialog()
    -- Layout constants for the adventure covers.
    local CARD_WIDTH = 236
    local CARD_HEIGHT = 340
    local CARD_MARGIN = 12
    local CARD_BORDER = 3
    -- Hover pan: how far the cover window drifts from centre (fraction of
    -- the slack the image has beyond the box) and how fast (radians/sec).
    local PAN_AMPLITUDE = 0.8
    local PAN_SPEED = 0.7
    local CARDS_PER_ROW = 5

    local GOLD = "#e8c46a"
    local GOLD_DIM = "#a88a3c"

    local resultPanel

    -- The Crows white label offers only Crows, with its own adventure list.
    local m_crows = dmhub.whiteLabel == "crows"
    local m_adventureOptions = g_adventureOptions
    local m_defaultOption = g_customCampaignOption
    if m_crows then
        m_adventureOptions = g_crowsAdventureOptions
        m_defaultOption = g_crowsCampaignOption
    end

    ---------------------------------------------------------------------------
    -- Game modes. "Draw Steel" is the only mode most users have, in which case
    -- the selector is not shown at all: they just pick adventures. Community
    -- game types (Crows) appear when the user has opted in, and the admin-only
    -- "No Module" mode for admin accounts. None of these are offered in the
    -- Crows white label.
    ---------------------------------------------------------------------------
    local m_modes = {
        {
            id = "drawsteel",
            text = "Draw Steel",
        },
    }
    if m_crows then
        m_modes = {
            {
                id = "crows",
                text = "Crows",
            },
        }
    elseif g_allowCommunityGameTypes:Get() then
        for _, option in ipairs(g_communityModuleOptions) do
            m_modes[#m_modes + 1] = {
                id = option.id,
                text = option.text,
                module = option,
            }
        end
    end
    if dmhub.isAdminAccount and not m_crows then
        m_modes[#m_modes + 1] = {
            id = "__nomodule__",
            text = "No Module (Admin)",
            module = {
                id = "__nomodule__",
                text = "No Module (Admin)",
                descriptionDetails = "Admin only: create an empty game with no starting map and no game-system module. The game enters a blank map with zero modules installed.",
                coverart = "panels/square.png",
                startingModule = "",
                noSystemModule = true,
            },
        }
    end

    local m_modeid = m_modes[1].id
    local function GetMode()
        for _, mode in ipairs(m_modes) do
            if mode.id == m_modeid then
                return mode
            end
        end
        return m_modes[1]
    end

    ---------------------------------------------------------------------------
    -- Adventure cards. Built fresh on every refresh from the static option
    -- list, the store, and the user's favorites, so a purchase made from the
    -- store we send them to (or a module info download landing) re-renders
    -- correctly.
    ---------------------------------------------------------------------------

    -- Selection state: adventure id -> true. Only owned adventures can be
    -- selected; the default is The Delian Tomb.
    local m_selected = {}
    for _, option in ipairs(m_adventureOptions) do
        if option.default then
            m_selected[option.id] = true
        end
    end

    -- The cards currently displayed, in display order.
    local m_cards = {}

    -- Module info downloads in flight for favorites not in the local cache.
    local m_downloading = {}

    local function ListContains(list, id)
        for _, v in ipairs(list or {}) do
            if v == id then
                return true
            end
        end
        return false
    end

    local function ShopItemForModule(moduleid)
        local codexShop = rawget(_G, "CodexShop")
        if codexShop == nil then
            return nil
        end
        return codexShop.ItemForModule(moduleid)
    end

    local function ShopItemVisible(item)
        local codexShop = rawget(_G, "CodexShop")
        if codexShop == nil or item == nil then
            return false
        end
        return codexShop.ItemVisibleInShop(item)
    end

    -- The art a store adventure shows: the key art from its adventure page
    -- (the wide painting behind the store page's title, rather than the book
    -- cover), then the tile image, then nothing.
    local function ShopItemCoverImage(item)
        if item == nil then
            return nil
        end
        local adventurePage = rawget(_G, "AdventurePage")
        if adventurePage ~= nil then
            local cfg = adventurePage.Read(item)
            if type(cfg) == "table" and type(cfg.heroImage) == "string" and cfg.heroImage ~= "" then
                return cfg.heroImage
            end
        end
        local codexShop = rawget(_G, "CodexShop")
        if codexShop == nil then
            return nil
        end
        local image = codexShop.ItemImageForRole(item, "tileImage")
        if image == nil or image == "" then
            return nil
        end
        return image
    end

    -- Whether this account may install the module without buying it: a store
    -- purchase, a Patreon grant, or the module record itself saying so.
    local function ModuleOwned(moduleid, shopItem)
        if shopItem ~= nil and shop:ItemInInventory(shopItem.id) then
            return true
        end
        if ListContains(module.GetOurPurchasedModules(), moduleid) or ListContains(module.GetOurPatreonModules(), moduleid) then
            return true
        end
        local info = module.GetModule(moduleid)
        if info ~= nil and info.owned then
            return true
        end
        return false
    end

    -- Resolves one adventure option into a card record, or nil if the user
    -- can neither install it nor buy it.
    --   id, text, description, cover, owned, shopItem, favorite
    local function BuildCard(option, favorite)
        local info = module.GetModule(option.id)
        local shopItem = ShopItemForModule(option.id)

        local card = {
            id = option.id,
            text = option.text or (info ~= nil and info.name) or option.id,
            description = option.descriptionDetails,
            cover = option.coverart,
            coverWidth = option.coverWidth,
            coverHeight = option.coverHeight,
            shopItem = shopItem,
            favorite = favorite,
        }

        if card.description == nil or card.description == "" then
            if shopItem ~= nil and shopItem.details ~= nil and shopItem.details ~= "" then
                card.description = shopItem.details
            elseif info ~= nil then
                card.description = info.details
            end
        end
        if card.description == nil or card.description == "" then
            card.description = card.text
        end

        if card.cover == nil then
            card.cover = ShopItemCoverImage(shopItem)
        end
        if card.cover == nil and info ~= nil and info.coverart ~= nil and info.coverart ~= "" then
            card.cover = info.coverart
        end

        if option.free then
            card.owned = true
        elseif favorite and info ~= nil and not info.premium then
            -- A favorite that is not premium installs for anyone.
            card.owned = true
        else
            card.owned = ModuleOwned(option.id, shopItem)
        end

        if not card.owned then
            -- Not ours: only worth showing if the store will sell it.
            if shopItem == nil or not ShopItemVisible(shopItem) then
                return nil
            end
        end

        return card
    end

    local function BuildCards()
        local cards = {}
        local seen = {}

        for _, option in ipairs(m_adventureOptions) do
            local card = BuildCard(option, false)
            if card ~= nil then
                cards[#cards + 1] = card
                seen[card.id] = true
            end
        end

        -- Favorites starred in the module browser. A favorite whose module
        -- record is not cached locally is downloaded and the cards rebuilt
        -- when it lands. Not in Crows: favorites are Codex modules.
        local favorites = rawget(_G, "ModuleFavorites")
        if favorites ~= nil and not m_crows then
            for _, moduleid in ipairs(favorites.List()) do
                if not seen[moduleid] then
                    if module.GetModule(moduleid) == nil then
                        if not m_downloading[moduleid] then
                            m_downloading[moduleid] = true
                            module.DownloadModuleInfo{
                                moduleid = moduleid,
                                success = function(info)
                                    if resultPanel ~= nil and resultPanel.valid then
                                        resultPanel:FireEventTree("refreshAdventures")
                                    end
                                end,
                                failure = function(err)
                                    printf("CreateGameDialog: could not download favorite module %s: %s", moduleid, tostring(err))
                                end,
                            }
                        end
                    else
                        local card = BuildCard({ id = moduleid }, true)
                        if card ~= nil then
                            cards[#cards + 1] = card
                            seen[moduleid] = true
                        end
                    end
                end
            end
        end

        return cards
    end

    -- The window onto an image that fills a box without stretching: the
    -- fraction of the image shown on each axis, and the rect for a given
    -- position u/v in [0,1] along the axis that has slack (0.5 = centred).
    local function CoverWindow(imageW, imageH, boxW, boxH)
        local boxAspect = boxW / boxH
        local imageAspect = imageW / imageH
        local wFrac, hFrac
        if imageAspect > boxAspect then
            hFrac = 1
            wFrac = boxAspect / imageAspect
        else
            wFrac = 1
            hFrac = imageAspect / boxAspect
        end
        return wFrac, hFrac
    end

    local function CoverRect(wFrac, hFrac, u, v)
        local left = (1 - wFrac) * u
        local top = (1 - hFrac) * v
        return { x1 = left, x2 = left + wFrac, y1 = 1 - top - hFrac, y2 = 1 - top }
    end

    -- Apply the centred window to a cover panel and remember the geometry
    -- for the hover pan. The cover stays invisible until this runs, so an
    -- image whose size is still unknown never shows stretched.
    local function ApplyCoverFit(element, imageW, imageH, boxW, boxH)
        local wFrac, hFrac = CoverWindow(imageW, imageH, boxW, boxH)
        element.data.wFrac = wFrac
        element.data.hFrac = hFrac
        element.data.pos = 0.5
        element.selfStyle.imageRect = CoverRect(wFrac, hFrac, 0.5, 0.5)
        element:SetClass("fitted", true)
    end

    -- Cover-fit an image into the card's cover box, using the size given by
    -- the card when known (built-in art) and otherwise asking the engine.
    local function FitCover(element, card, boxW, boxH)
        local imageid = card.cover
        element.bgimage = imageid
        if imageid == nil then
            return
        end
        if card.coverWidth ~= nil and card.coverHeight ~= nil and card.coverWidth > 0 and card.coverHeight > 0 then
            ApplyCoverFit(element, card.coverWidth, card.coverHeight, boxW, boxH)
            return
        end
        local adventurePage = rawget(_G, "AdventurePage")
        if adventurePage == nil then
            -- No way to learn the size; show it as-is rather than nothing.
            element:SetClass("fitted", true)
            return
        end
        adventurePage.ImageDimensions(imageid, function(dims)
            if not element.valid or element.bgimage ~= imageid then
                return
            end
            if dims == nil or (dims.width or 0) <= 0 or (dims.height or 0) <= 0 then
                element:SetClass("fitted", true)
                return
            end
            ApplyCoverFit(element, dims.width, dims.height, boxW, boxH)
        end)
    end

    -- One tick of the hover pan: while hovered the window drifts back and
    -- forth along whichever axis the image has slack on; after the pointer
    -- leaves it eases back to centre and the ticking stops.
    local function PanCoverTick(element)
        local data = element.data
        if data.wFrac == nil then
            element.thinkTime = nil
            return
        end
        local target = 0.5
        if data.hoverStart ~= nil then
            local t = dmhub.Time() - data.hoverStart
            target = 0.5 + 0.5 * PAN_AMPLITUDE * math.sin(t * PAN_SPEED)
        end
        local pos = data.pos or 0.5
        pos = pos + (target - pos) * 0.08
        data.pos = pos
        if data.wFrac < 1 then
            element.selfStyle.imageRect = CoverRect(data.wFrac, data.hFrac, pos, 0.5)
        elseif data.hFrac < 1 then
            element.selfStyle.imageRect = CoverRect(data.wFrac, data.hFrac, 0.5, pos)
        else
            element.thinkTime = nil
            return
        end
        if data.hoverStart == nil and math.abs(pos - 0.5) < 0.002 then
            data.pos = 0.5
            element.selfStyle.imageRect = CoverRect(data.wFrac, data.hFrac, 0.5, 0.5)
            element.thinkTime = nil
        end
    end

    local function OpenStoreForItem(shopItem)
        if shopItem == nil then
            return
        end
        if CodexTitlescreenRoot ~= nil and CodexTitlescreenRoot.valid then
            CodexTitlescreenRoot:AddChild(CreateShopScreen{ titlescreen = CodexTitlescreenRoot, inventory = false, itemid = shopItem.id })
        end
    end

    local function PriceText(item)
        if item == nil or item.price == nil or item.price <= 0 then
            return "FREE"
        end
        --What it costs now, sale included (see ShopSale.lua).
        return ShopSale.PriceText(item, { plain = true })
    end

    local cardStyles = {
        {
            selectors = { "adventureCard" },
            bgcolor = "#0c0c10",
        },
        {
            selectors = { "adventureCover" },
            bgcolor = "white",
            saturation = 1,
            opacity = 0,
            transitionTime = 0.15,
        },
        {
            selectors = { "adventureCover", "fitted" },
            opacity = 1,
        },
        {
            selectors = { "adventureCover", "parent:hover" },
            brightness = 1.1,
        },
        {
            selectors = { "adventureCover", "locked" },
            saturation = 0.35,
            brightness = 0.7,
        },
        {
            selectors = { "adventureCover", "locked", "parent:hover" },
            saturation = 0.7,
            brightness = 0.9,
        },
        -- The border is a floating overlay drawn above the cover, so it is
        -- never hidden behind the art.
        {
            selectors = { "adventureBorder" },
            bgcolor = "clear",
            borderWidth = CARD_BORDER,
            borderColor = "#3a3a44",
            transitionTime = 0.15,
        },
        {
            selectors = { "adventureBorder", "parent:hover" },
            borderColor = "#b0b0c0",
        },
        {
            selectors = { "adventureBorder", "parent:selected" },
            borderColor = GOLD,
        },
        {
            selectors = { "adventureBorder", "parent:selected", "parent:hover" },
            borderColor = "#fff0b0",
        },
        {
            selectors = { "adventureTitleScrim" },
            bgcolor = "#000000b4",
        },
        {
            selectors = { "adventureTitle" },
            color = "#f0f0f0",
        },
        {
            selectors = { "adventureTitle", "selected" },
            color = GOLD,
        },
        {
            selectors = { "adventureBadge" },
            opacity = 0,
            transitionTime = 0.15,
        },
        {
            selectors = { "adventureBadge", "selected" },
            opacity = 1,
        },
        {
            selectors = { "adventureStar" },
            bgcolor = GOLD,
        },
        {
            selectors = { "adventurePrice" },
            bgcolor = "#000000cc",
        },
        {
            selectors = { "adventurePrice", "parent:hover" },
            bgcolor = GOLD_DIM,
        },
        {
            selectors = { "modeButton" },
            bgcolor = "#1a1a22",
            borderWidth = 1,
            borderColor = "#3a3a44",
            transitionTime = 0.1,
        },
        {
            selectors = { "modeButton", "hover" },
            bgcolor = "#2a2a34",
        },
        {
            selectors = { "modeButton", "selected" },
            bgcolor = "#3a3220",
            borderColor = GOLD,
        },
        {
            selectors = { "modeLabel" },
            color = "#cccccc",
        },
        {
            selectors = { "modeLabel", "parent:selected" },
            color = GOLD,
            bold = true,
        },
    }

    local function MakeAdventureCard(card)
        local selected = card.owned and m_selected[card.id] == true

        local coverPanel = gui.Panel{
            classes = { "adventureCover", cond(not card.owned, "locked") },
            width = "100%",
            height = "100%",
            bgimage = card.cover or "panels/square.png",
            bgcolor = cond(card.cover ~= nil, "white", "#202028"),
            interactable = false,
            data = {
                wFrac = nil,
                hFrac = nil,
                pos = 0.5,
                hoverStart = nil,
            },
            create = function(element)
                if card.cover ~= nil then
                    FitCover(element, card, CARD_WIDTH, CARD_HEIGHT)
                else
                    element:SetClass("fitted", true)
                end
            end,
            startPan = function(element)
                element.data.hoverStart = dmhub.Time()
                element.thinkTime = 0.03
            end,
            stopPan = function(element)
                element.data.hoverStart = nil
                element.thinkTime = 0.03
            end,
            think = PanCoverTick,
        }

        local titleLabel = gui.Label{
            classes = { "adventureTitle", cond(selected, "selected") },
            width = "100%",
            height = "auto",
            fontFace = "display",
            fontSize = 24,
            textAlignment = "center",
            textWrap = true,
            hpad = 10,
            vpad = 10,
            text = card.text,
            interactable = false,
        }

        local checkBadge = gui.Panel{
            classes = { "adventureBadge", cond(selected, "selected") },
            floating = true,
            halign = "right",
            valign = "top",
            width = 36,
            height = 36,
            hmargin = 10,
            vmargin = 10,
            bgimage = "ui-icons/module-checkmark.png",
            bgcolor = GOLD,
            interactable = false,
        }

        local cardArgs = {
            classes = { "adventureCard", cond(selected, "selected") },
            width = CARD_WIDTH,
            height = CARD_HEIGHT,
            hmargin = CARD_MARGIN,
            vmargin = 8,
            bgimage = "panels/square.png",
            data = {
                card = card,
            },

            coverPanel,

            -- Title across the foot of the art, on a translucent scrim, in
            -- the MCDM display face used on the book covers.
            gui.Panel{
                classes = { "adventureTitleScrim" },
                floating = true,
                halign = "center",
                valign = "bottom",
                width = "100%",
                height = "auto",
                bgimage = "panels/square.png",
                interactable = false,

                titleLabel,
            },

            -- Selected checkmark, top right.
            checkBadge,
        }

        -- Favorite star, top left.
        if card.favorite then
            cardArgs[#cardArgs + 1] = gui.Panel{
                classes = { "adventureStar" },
                floating = true,
                halign = "left",
                valign = "top",
                width = 28,
                height = 28,
                hmargin = 10,
                vmargin = 10,
                bgimage = "ui-icons/ph-star-fill.png",
                interactable = false,
            }
        end

        -- Price ribbon across the top of the art for adventures the user
        -- still has to buy (a locked card is never selected, so it does not
        -- collide with the checkmark).
        if not card.owned then
            cardArgs[#cardArgs + 1] = gui.Panel{
                classes = { "adventurePrice" },
                floating = true,
                halign = "center",
                valign = "top",
                width = "100%",
                height = 40,
                flow = "horizontal",
                bgimage = "panels/square.png",
                interactable = false,

                gui.Panel{
                    width = 24,
                    height = 24,
                    halign = "center",
                    valign = "center",
                    hmargin = 6,
                    bgimage = "icons/icon_shopping/shopping-cart.png",
                    bgcolor = "white",
                    interactable = false,
                },
                gui.Label{
                    width = "auto",
                    height = "auto",
                    halign = "center",
                    valign = "center",
                    fontSize = 18,
                    bold = true,
                    color = "white",
                    text = string.format("Buy - %s", PriceText(card.shopItem)),
                    interactable = false,
                },
            }
        end

        -- Border overlay, last so it draws above everything.
        cardArgs[#cardArgs + 1] = gui.Panel{
            classes = { "adventureBorder" },
            floating = true,
            halign = "center",
            valign = "center",
            width = "100%",
            height = "100%",
            bgimage = "panels/square.png",
            interactable = false,
        }

        cardArgs.hover = function(element)
            audio.FireSoundEvent("Mouse.Hover")
            coverPanel:FireEvent("startPan")
            element:FireEvent("showDescription")
        end

        cardArgs.dehover = function(element)
            coverPanel:FireEvent("stopPan")
        end

        -- Selection restyles in place; the pan and tooltip carry on.
        cardArgs.refreshSelection = function(element)
            local isSelected = card.owned and m_selected[card.id] == true
            element:SetClass("selected", isSelected)
            titleLabel:SetClass("selected", isSelected)
            checkBadge:SetClass("selected", isSelected)
        end

        cardArgs.showDescription = function(element)
            if element.tooltip ~= nil then
                return
            end
            local text = card.description
            if not card.owned then
                text = string.format("%s\n\n<i>Available in the store for %s. Select it to open the store.</i>", text, PriceText(card.shopItem))
            elseif card.favorite then
                text = string.format("%s\n\n<i>One of your favorite modules.</i>", text)
            end
            gui.Tooltip{
                text = text,
                maxWidth = 460,
                fontSize = 16,
                halign = "center",
                valign = "top",
            }(element)
        end

        cardArgs.press = function(element)
            audio.FireSoundEvent("Mouse.Click")
            if not card.owned then
                OpenStoreForItem(card.shopItem)
                return
            end
            m_selected[card.id] = not m_selected[card.id]
            resultPanel:FireEventTree("refreshSelection")
        end

        return gui.Panel(cardArgs)
    end

    ---------------------------------------------------------------------------
    -- What gets created.
    ---------------------------------------------------------------------------

    -- Whether a card's module brings maps, so it can be the game's starting
    -- module. The built-in adventures always do. A favorite counts only if its
    -- module record lists maps: a code mod or token pack has none, and a game
    -- started from one has no map to load (PVZS7GFU).
    local function CardHasMaps(card)
        if not card.favorite then
            return true
        end
        local info = module.GetModule(card.id)
        if info == nil then
            return false
        end
        for _, entry in ipairs(info.contentSummary or {}) do
            local kind = string.lower(tostring(entry.type or ""))
            if (kind == "map" or kind == "maps") and type(entry.items) == "table" and next(entry.items) ~= nil then
                return true
            end
        end
        return false
    end

    -- The module description handed to CreateGameLoadingScreen for the
    -- current selection.
    local function BuildCreateInfo()
        local mode = GetMode()
        if mode.module ~= nil then
            local result = {}
            for k, v in pairs(mode.module) do
                result[k] = v
            end
            return result
        end

        local chosen = {}
        for _, card in ipairs(m_cards) do
            if card.owned and m_selected[card.id] then
                chosen[#chosen + 1] = card
            end
        end

        -- The starting module supplies the game's first map, so it is the
        -- first chosen module that has maps. With none, the game starts in the
        -- tavern and every chosen module is installed alongside it.
        local primary = nil
        for _, card in ipairs(chosen) do
            if CardHasMaps(card) then
                primary = card
                break
            end
        end

        local result
        if primary == nil then
            result = {}
            for k, v in pairs(m_defaultOption) do
                result[k] = v
            end
            if m_crows then
                result.descriptionDetails = UIText.T("titlescreen.crows.newCampaignDescription")
            end
        else
            result = {
                id = primary.id,
                text = primary.text,
                descriptionDetails = primary.description,
                coverart = primary.cover or m_defaultOption.coverart,
            }
        end

        local extras = {}
        -- A Crows adventure is installed on the Crows system module rather
        -- than on the Draw Steel one.
        if m_crows and primary ~= nil then
            result.noSystemModule = true
            extras[#extras + 1] = g_crowsCampaignOption.id
        end
        for _, card in ipairs(chosen) do
            if card ~= primary then
                extras[#extras + 1] = card.id
            end
        end
        result.additionalModules = extras
        return result
    end

    local function CountSelected()
        local n = 0
        for _, card in ipairs(m_cards) do
            if card.owned and m_selected[card.id] then
                n = n + 1
            end
        end
        return n
    end

    ---------------------------------------------------------------------------
    -- Layout.
    ---------------------------------------------------------------------------

    -- Nothing to choose (Crows before it has adventures): the dialog shrinks to
    -- its title and the Create Campaign button.
    local m_plain = #m_modes <= 1 and #m_adventureOptions == 0

    local modeButtons = {}
    for _, mode in ipairs(m_modes) do
        modeButtons[#modeButtons + 1] = gui.Panel{
            classes = { "modeButton" },
            width = 220,
            height = 44,
            hmargin = 4,
            bgimage = "panels/square.png",
            data = { modeid = mode.id },

            gui.Label{
                classes = { "modeLabel" },
                width = "100%",
                height = "100%",
                fontSize = 20,
                textAlignment = "center",
                text = mode.text,
                interactable = false,
            },

            refreshMode = function(button)
                button:SetClass("selected", m_modeid == mode.id)
            end,

            hover = function(button)
                audio.FireSoundEvent("Mouse.Hover")
            end,

            press = function(button)
                audio.FireSoundEvent("Mouse.Click")
                m_modeid = mode.id
                resultPanel:FireEventTree("refreshMode")
            end,
        }
    end

    local modeButtonRow = gui.Panel{
        width = "auto",
        height = "auto",
        halign = "center",
        flow = "horizontal",
        children = modeButtons,
    }

    local modeSelector = gui.Panel{
        classes = { cond(#m_modes <= 1, "collapsed") },
        width = "auto",
        height = "auto",
        halign = "center",
        flow = "vertical",
        vmargin = 6,

        gui.Label{
            text = "Game Mode",
            width = "auto",
            height = "auto",
            halign = "center",
            fontSize = 16,
            color = "#aaaaaa",
            bmargin = 6,
        },

        modeButtonRow,
    }

    -- The adventure picker (Draw Steel mode).
    local adventureRow = gui.Panel{
        width = "auto",
        height = "auto",
        halign = "center",
        flow = "vertical",
        refreshAdventures = function(element)
            m_cards = BuildCards()
            local rows = {}
            local row = nil
            for i, card in ipairs(m_cards) do
                if row == nil or #row >= CARDS_PER_ROW then
                    row = {}
                    rows[#rows + 1] = row
                end
                row[#row + 1] = MakeAdventureCard(card)
            end
            local children = {}
            for _, cards in ipairs(rows) do
                children[#children + 1] = gui.Panel{
                    width = "auto",
                    height = "auto",
                    halign = "center",
                    flow = "horizontal",
                    children = cards,
                }
            end
            element.children = children
        end,
    }

    local adventureSummary = gui.Label{
        width = "90%",
        height = "auto",
        halign = "center",
        fontSize = 16,
        textAlignment = "center",
        color = "#bbbbbb",
        vmargin = 6,
        refreshSelection = function(element)
            element:FireEvent("refreshAdventures")
        end,
        refreshAdventures = function(element)
            local n = CountSelected()
            if n == 0 then
                element.text = "No adventure selected: your campaign begins in a tavern with the full Draw Steel rules, ready for a story of your own."
            else
                local names = {}
                for _, card in ipairs(m_cards) do
                    if card.owned and m_selected[card.id] then
                        names[#names + 1] = card.text
                    end
                end
                element.text = string.format("Installing: %s. The Draw Steel core rules are always included. Select more than one adventure to install them all.", table.concat(names, ", "))
            end
        end,
    }

    local adventurePanel = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
        halign = "center",

        gui.Label{
            text = "Choose Your Adventures",
            width = "auto",
            height = "auto",
            halign = "center",
            fontSize = 22,
            bold = true,
            tmargin = 6,
        },
        gui.Label{
            text = "Select every adventure to install in this campaign. Adventures you do not own yet can be bought from the store.",
            width = "90%",
            height = "auto",
            halign = "center",
            fontSize = 15,
            color = "#aaaaaa",
            textAlignment = "center",
            bmargin = 4,
        },

        adventureRow,
        adventureSummary,

        refreshMode = function(element)
            element:SetClass("collapsed", GetMode().module ~= nil)
        end,
    }

    -- Single-module modes (Crows, No Module): one cover with its description.
    local modePanel = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
        halign = "center",

        gui.Label{
            width = "auto",
            height = "auto",
            halign = "center",
            fontSize = 26,
            bold = true,
            tmargin = 10,
            refreshMode = function(element)
                local mode = GetMode()
                if mode.module ~= nil then
                    element.text = mode.module.text
                end
            end,
        },

        gui.Panel{
            width = 640,
            height = 360,
            halign = "center",
            vmargin = 8,
            bgcolor = "white",
            refreshMode = function(element)
                local mode = GetMode()
                if mode.module ~= nil then
                    element.bgimage = mode.module.coverart
                end
            end,
        },

        gui.Label{
            width = "80%",
            height = "auto",
            halign = "center",
            fontSize = 16,
            textAlignment = "center",
            refreshMode = function(element)
                local mode = GetMode()
                if mode.module ~= nil then
                    element.text = mode.module.descriptionDetails
                end
            end,
        },

        refreshMode = function(element)
            element:SetClass("collapsed", GetMode().module == nil)
        end,
    }

    resultPanel = gui.Panel{
        width = "100%",
        height = "100%",
        bgimage = true,
        bgcolor = "clear",
        floating = true,
        data = {
            backend = nil,
        },

        create = function(element)
            -- A purchase made from the store we send the user to lands as an
            -- inventory refresh; re-read ownership so the bought adventure
            -- becomes selectable without reopening this dialog.
            shop.events:Listen(element)
        end,

        refreshInventory = function(element)
            element:FireEventTree("refreshAdventures")
        end,

        gui.Panel{
            styles = ThemeEngine.MergeStyles(cardStyles),
            classes = { "framedPanel" },
            width = cond(m_plain, 640, 1400),
            height = cond(m_plain, "auto", 880),
            halign = "center",
            valign = "center",
            flow = "vertical",

            -- Live re-theming: GetStyles() is a one-shot snapshot; subscribe
            -- so the dialog recolors when the active theme/scheme changes
            -- without requiring re-open. Guard with .valid so the callback
            -- no-ops after the dialog closes.
            create = function(element)
                ThemeEngine.OnThemeChanged(mod, function()
                    if element.valid then
                        element.styles = ThemeEngine.MergeStyles(cardStyles)
                    end
                end)
            end,

            gui.Label{
                classes = { "dialogTitle" },
                text = "Create New Campaign",
                halign = "center",
                valign = "top",
                width = "auto",
                height = "auto",
                fontSize = 32,
                textAlignment = "center",
            },

            gui.Divider {
                tmargin = 4,
                bmargin = 8,
            },

            modeSelector,

            -- Body: whichever of the two panels the mode wants. The reserved
            -- height leaves room for the title, divider, mode selector, the
            -- dev backend row and the Create button around it.
            gui.Panel{
                classes = { cond(m_plain, "collapsed") },
                width = "100%",
                height = "100%-270",
                flow = "vertical",
                halign = "center",
                vscroll = true,

                adventurePanel,
                modePanel,
            },

            gui.Panel {
                width = "80%",
                height = 32,
                halign = "center",
                flow = "horizontal",
                vmargin = 4,
                hidden = not dmhub.GetSettingValue("dev"),
                classes = {"collapsed"},

                gui.Label {
                    text = "Storage Backend:",
                    width = "auto",
                    height = "auto",
                    fontSize = 16,
                    valign = "center",
                    rmargin = 8,
                },
                gui.Dropdown {
                    width = 200,
                    height = 28,
                    fontSize = 16,
                    valign = "center",
                    options = { { id = "local", text = "Offline" }, { id = "durableobjects", text = "Durable Objects" }, { id = "durableobjects-staging", text = "Durable Objects (Staging)" }, { id = "firebase", text = "Firebase" } },
                    idChosen = "local",
                    create = function(element)
                        if dmhub.GetSettingValue("dev") then
                            resultPanel.data.backend = "local"
                        end
                    end,
                    change = function(element)
                        ---@cast element Dropdown
                        resultPanel.data.backend = element.idChosen
                    end,
                },
            },

            gui.Button {
                halign = "center",
                valign = "bottom",
                width = 260,
                height = 44,
                fontSize = 24,
                vmargin = 8,
                bold = true,
                text = "Create Campaign",
                click = function(element)
                    local backend = resultPanel.data and resultPanel.data.backend or "local"
                    local loadingScreen = CreateGameLoadingScreen(BuildCreateInfo(), backend)
                    element.root:AddChild(loadingScreen)
                    resultPanel:DestroySelf()
                end,
            },

            gui.Button {
                classes = { "closeButton" },
                floating = true,
                halign = "right",
                valign = "top",
                press = function(element)
                    resultPanel:DestroySelf()
                end,
            },
        }
    }

    resultPanel:FireEventTree("refreshMode")
    resultPanel:FireEventTree("refreshAdventures")
    return resultPanel
end

local function MakeHeroPanel(heroIndex)
    local resultPanel

    ---@type CharacterToken|nil
    local m_character = nil


    local addIcon = gui.Panel {
        classes = { "hiddenWithCharacter" },
        bgimage = "ui-icons/Plus.png",
        bgcolor = "white",
        floating = true,
        width = 96,
        height = 96,
        halign = "center",
        valign = "center",
        styles = {
            {
                brightness = 0.8,
            },
            {
                selectors = { "parent:hover" },
                scale = 1.1,
                brightness = 1,
                transitionTime = 0.1,
            }
        },

        hover = function ()
            audio.FireSoundEvent("Mouse.Hover")
        end,

        press = function ()
            audio.FireSoundEvent("Mouse.Click")
        end,

    }


    local avatarPanel = gui.Panel {
        classes = { "hiddenWithNoCharacter" },
        bgimage = true,
        bgcolor = "white",
        width = string.format("%f%% height", Styles.portraitWidthPercentOfHeight),
        height = "100%",
        refreshCharacter = function(element, character)
            local portrait = character.offTokenPortrait
            element.bgimage = portrait
            element.selfStyle.imageRect = CardPortraitRect(character, Styles.portraitWidthPercentOfHeight * 0.01,
                portrait)
        end,

        gui.Panel {
            -- viewHeroButton class supplies @fg bgcolor tint (multiplies
            -- the narrow button.png texture). Hover/press brightness
            -- multipliers stay local. Mirror of playCampaignButton.
            classes = { "viewHeroButton" },
            styles = {
                {
                    selectors = { "~hoverchar" },
                    opacity = 0,
                    transitionTime = 0.1,
                },
                {
                    selectors = { "hover", "~label" },
                    brightness = 1.4,
                    scale = 1.04,
                },
                {
                    selectors = { "press" },
                    brightness = 0.7,
                },
            },

            bgimage = "panels/titlescreen/button-narrow.png",

            height = 131 * 0.4,
            width = 336 * 0.4,
            halign = "center",
            valign = "bottom",

            bmargin = 3,

            press = function(element)
                EditHero(element, m_character)
                audio.FireSoundEvent("Mouse.Click")
            end,

            hover = function ()
                audio.FireSoundEvent("Mouse.Hover")
            end,

            gui.Label {
                -- viewHeroLabel class supplies @fgStrong text color
                -- for contrast against the dark center of the tinted
                -- button.png below.
                classes = { "viewHeroLabel" },
                text = "VIEW",
                fontSize = 18,
                fontFace = "newzald",
                halign = "center",
                valign = "center",
                width = "auto",
                height = "auto",
                textAlignment = "center",
                y = 2,
            }
        }
    }

    local nameLabel = gui.Label {
        classes = { "hiddenWithNoCharacter" },
        width = "100%-32",
        height = "auto",
        lmargin = 4,
        fontSize = 24,
        minFontSize = 8,
        bold = true,
        uppercase = true,
        valign = "top",
        halign = "left",
        textAlignment = "left",
        refreshCharacter = function(element, character)
            element.text = character.name or "Unnamed"
        end,
    }

    local detailsLabel = gui.Label {
        classes = { "hiddenWithNoCharacter" },
        width = "100%-32",
        height = "auto",
        lmargin = 4,
        fontSize = 16,
        minFontSize = 8,
        valign = "top",
        halign = "left",
        textAlignment = "left",
        refreshCharacter = function(element, token)

            local ancestry = token.properties:RaceOrMonsterType()

            local className = ""
            local subclassName = ""
            local classesTable = dmhub.GetTable('classes')

            local classes = token.properties:get_or_add("classes", {})
            for i, entry in ipairs(classes) do
                local classInfo = classesTable[entry.classid]
                if classInfo ~= nil then
                    className = classInfo.name
                    break
                end
            end

            local classes = token.properties:GetSubclasses()
            for i, entry in ipairs(classes) do
                subclassName = entry.name
                break
            end

            element.text = string.format("%s\n%s\n%s", ancestry, className, subclassName)
        end,
    }

    local joinGameButton = gui.Button {
        classes = { "hiddenWithNoCharacter" },
        width = "90%",
        fontSize = 18,
        height = 30,
        halign = "center",
        valign = "bottom",
        text = "JOIN A CAMPAIGN",
        click = function(element)
            element.root:FireEventTree("titlescreenCreateGame", m_character)
        end,
        refreshCharacter = function(element, token, game)
            element:SetClass("collapsed", game ~= nil)
        end,
    }

    local playingInCampaignBanner = gui.Panel {
        -- playingInCampaignBanner class supplies @bgAlt bgcolor via the
        -- Heroes column's MergeStyles extras. The {banner} class stays
        -- for the existing hover-brightness rules below.
        classes = { "collapsed", "banner", "playingInCampaignBanner", "hiddenWithNoCharacter" },
        width = "94%",
        height = "20% width",
        bgimage = true,
        valign = "bottom",
        halign = "center",
        flow = "horizontal",
        styles = {
            {
                selectors = { "hover", "banner" },
                brightness = 1.5,
            },
            {
                selectors = { "parent:hover", "parent:banner" },
                brightness = 1.5,
            },
        },
        press = function(element)
            if element.data.game then
                if GameHasNoLocalData(element.data.game) then
                    ShowTitlescreenMessageDialog(element.root, OFFLINE_GAME_ELSEWHERE_TITLE, OFFLINE_GAME_ELSEWHERE_MESSAGE)
                    return
                end
                element.root:FireEventTree("overrideLoadingScreenArt", element.data.game.coverart, element.data.game.gameid)
                lobby:EnterGame(element.data.game.gameid)
            end
        end,
        refreshCharacter = function(element, token, game)
            element.data.game = game
            element:SetClass("collapsed", game == nil)
        end,
        gui.Panel {
            width = string.format("%f%% height", (1920 / 1080) * 100),
            height = "100%",
            halign = "left",
            bgcolor = "white",
            bgimage = true,
            refreshCharacter = function(element, token, game)
                if game ~= nil then
                    element.bgimage = game.coverart
                end
            end,
        },
        gui.Panel {
            width = "60%",
            height = "100%",
            flow = "vertical",
            gui.Label {
                classes = { "playingInCampaignBannerTitle" },
                text = "Playing in Campaign",
                fontSize = 16,
                minFontSize = 8,
                width = "auto",
                height = "auto",
                valign = "center",
            },
            gui.Label {
                classes = { "playingInCampaignBannerName" },
                fontSize = 16,
                minFontSize = 8,
                valign = "center",
                textWrap = false,
                maxWidth = "100%",
                width = "auto",
                height = "auto",
                refreshCharacter = function(element, token, game)
                    if game ~= nil then
                        element.text = game.description
                    end
                end,
            }
        }
    }

    local deleteButton = gui.Button {
        classes = { "deleteButton", "parentHover", "hiddenWithNoCharacter" },
        floating = true,
        width = 16,
        height = 16,
        halign = "right",
        valign = "top",
        rmargin = 2,
        tmargin = 2,
        press = function(element)
            --The button is hiddenWithNoCharacter, so a press means a hero is shown.
            ---@cast m_character -nil
            local modal
            modal = gui.Panel {
                classes = { "framedPanel" },
                floating = true,
                styles = ThemeEngine.GetStyles(),
                width = 600,
                height = 600,
                halign = "center",
                valign = "center",

                create = function(element)
                    ThemeEngine.OnThemeChanged(mod, function()
                        if element.valid then
                            element.styles = ThemeEngine.GetStyles()
                        end
                    end)
                end,

                gui.Label {
                    classes = { "modalTitle" },
                    text = "Delete Character?",
                    vmargin = 8,
                },

                gui.Label {
                    classes = { "modalMessage" },
                    text = "Do you want to delete this character? This action cannot be undone.",
                },

                gui.Panel {
                    halign = "center",
                    valign = "bottom",
                    flow = "horizontal",
                    width = "80%",
                    height = "auto",
                    gui.Button {
                        text = "Cancel",
                        fontSize = 24,
                        halign = "center",
                        click = function(element)
                            modal:DestroySelf()
                        end,
                    },
                    gui.Button {
                        text = "Delete",
                        fontSize = 24,
                        halign = "center",
                        click = function(element)
                            -- The roster can refresh while this dialog is open and empty the slot.
                            if m_character == nil then
                                modal:DestroySelf()
                                return
                            end
                            -- Monster-typed heroes have creature properties, which have no GetClass.
                            local props = m_character.properties
                            local classInfo = props.typeName == "character" and (props --[[@as character]]):GetClass() or nil
                            track("character_delete", {
                                class = classInfo and classInfo.name or "",
                                ancestry = m_character.properties:RaceOrMonsterType() or "",
                                level = m_character.properties:CharacterLevel(),
                                dailyLimit = 5,
                            })
                            game.DeleteCharacters({ m_character.charid })
                            modal:DestroySelf()
                        end,
                    },
                },
            }

            element.root:AddChild(modal)
            print("Delete Character:", m_character.charid)
        end,
    }

    resultPanel = gui.Panel {
        width = "48%",
        height = 176,
        halign = "center",
        bmargin = 10,
        bgimage = true,
        bgcolor = "black",
        opacity = 0.9,
        flow = "horizontal",

        styles = {
            {
                selectors = { "hiddenWithNoCharacter", "nocharacter" },
                hidden = 1,
            },
            {
                selectors = { "hiddenWithCharacter", "~nocharacter" },
                hidden = 1,
            },
        },

        press = function(element)
            if element:HasClass("nocharacter") then
                CreateHero(element)
            end
        end,

        -- Dev/admin right-click menu: opens the live data debug console
        -- focused on this character. Only shown for admins or when the
        -- "dev" setting is on. The titlescreen gives no other way to
        -- inspect the token data behind a character card, so this fills
        -- the "(Debug) Open Token Data" gap that exists in-game.
        rightClick = function(element)
            if m_character == nil then return end
            if not (dmhub.GetSettingValue("dev") or dmhub.isAdminAccount) then return end

            element.popup = gui.ContextMenu {
                width = 260,
                entries = {
                    {
                        text = "Open Token Data",
                        click = function()
                            dmhub.OpenDebugConsole("/characters/" .. m_character.charid, "game")
                        end,
                    },
                },
                click = function() element.popup = nil end,
            }
        end,

        hover = function(element)
            element:SetClassTree("hoverchar", true)
        end,
        dehover = function(element)
            element:SetClassTree("hoverchar", false)
        end,

        characters = function(element, chars, games)
            local c = chars[heroIndex]
            m_character = c


            element:SetClassTree("nocharacter", c == nil)
            if c ~= nil then
                local joinedCampaign = rawget(c.properties, "joinedCampaign")
                local joinedGame = nil
                for _, game in ipairs(games) do
                    if game.gameid == joinedCampaign then
                        joinedGame = game
                        break
                    end
                end


                element:FireEventTree("refreshCharacter", c, joinedGame)
            end
        end,


        addIcon,
        avatarPanel,
        gui.Panel {
            flow = "vertical",
            halign = "right",
            width = "67%",
            height = "100%",

            nameLabel,
            detailsLabel,
            joinGameButton,
            playingInCampaignBanner,
        },
        deleteButton,
    }

    return resultPanel
end

----------------------------------------------------------------------------
--"You have new items": announces Patreon promo grants -- store items a
--creator gave to its patrons ("Patreon Promo Grants" in
--cloud-functions/CLOUD_FUNCTIONS.md). The engine lists the grants this
--account has not acknowledged yet; the dialog walks through their items one
--at a time over each item's key art, and acknowledges all of them when the
--user dismisses it, so each grant is announced once per account.
--
--Offered when the selection screen appears, and whenever the inventory
--changes while the titlescreen is up -- a grant lands seconds after the user
--links Patreon in Settings. It waits for the infernal contract rather than
--stacking on top of it; the contract offers it again when it closes.
----------------------------------------------------------------------------

local g_promoDialog = nil

--true while OfferInfernalContract is still deciding whether to open (it
--waits on a cloud read), so the two dialogs never open on top of each other.
local g_infernalContractDeciding = false

local CreatePromoGrantDialog = function(titlescreen, entries)
	local dialog = titlescreen.data.dialog

	--palette and type from the adventure store page (AdventurePage.lua), so
	--the gift reads as the same product the user would have bought. Gold is
	--the shop's own accent.
	local ACCENT = "srgb:#f6ddb6"
	local TEXT_STRONG = "#f3ecdfff"
	local TEXT_BODY = "#d9d2c5ff"
	local TEXT_MUTED = "#9a958cff"
	local CARD_BG = "#1c1c1eff"

	local CARD_W = 1000
	local CARD_H = 660
	--the art sits inside the framedPanel border, 4px in on every side.
	local ART_W = CARD_W - 8
	local ART_H = 380
	local BODY_PAD = 44

	local m_acknowledged = false
	local m_artItemId = nil

	local promoDialog
	local art
	local kicker
	local counter
	local itemName
	local tagline
	local message
	local nextButton

	--acknowledges every instance this dialog announces, not just the ones
	--paged to: dismissing the dialog is the user saying "seen it".
	local function Acknowledge()
		if m_acknowledged then
			return
		end
		m_acknowledged = true
		local ids = {}
		for _, entry in ipairs(entries) do
			ids[#ids + 1] = entry.instanceid
		end
		shop:AcknowledgeInventoryItems(ids)
	end

	local function ShowEntry(index)
		local entry = entries[index]
		local item = entry.item
		local cfg = AdventurePage.Read(item)

		kicker.text = string.upper(cond(entry.grant.title ~= "", entry.grant.title, "A gift for you"))
		counter.text = string.format("%d of %d", index, #entries)
		itemName.text = item.name or ""

		local line = ""
		if cfg ~= nil and type(cfg.tagline) == "string" then
			line = cfg.tagline
		end
		tagline.text = line
		tagline:SetClass("collapsed", line == "")

		message.text = entry.grant.message
		message:SetClass("collapsed", entry.grant.message == "")

		nextButton:SetClass("collapsed", index >= #entries)
		nextButton.data.index = index

		art:FireEvent("showArt", item, cfg)
	end

	--the item's key art, cover-cropped to the strip exactly as the adventure
	--page's hero does it. Transparent until the size is known, so a slow
	--download shows the card background rather than a stretched image.
	art = gui.Panel{
		floating = true,
		width = ART_W,
		height = ART_H,
		bgimage = "panels/square.png",
		bgcolor = "#ffffff00",
		interactable = false,

		showArt = function(element, item, cfg)
			element.selfStyle.bgcolor = "#ffffff00"
			local itemid = item.id
			m_artItemId = itemid
			AdventurePage.PickHeroImage(item, cfg or {}, function(imageid)
				--a later ShowEntry may have moved on before this resolved.
				if mod.unloaded or not element.valid or imageid == nil or m_artItemId ~= itemid then
					return
				end
				element.bgimage = imageid
				AdventurePage.ImageDimensions(imageid, function(dims)
					if mod.unloaded or not element.valid or element.bgimage ~= imageid then
						return
					end
					if dims == nil or (dims.width or 0) <= 0 or (dims.height or 0) <= 0 then
						return
					end
					element.selfStyle.imageRect = AdventurePage.CoverWindow(ART_W, ART_H, dims.width, dims.height, 1, 0.5, 0.25)
					element.selfStyle.bgcolor = "#ffffffff"
				end)
			end)
		end,
	}

	--dark from the left so the title always reads over bright art.
	--bgcolor gives the hue, the gradient the alpha.
	local sideScrim = gui.Panel{
		floating = true,
		width = ART_W,
		height = ART_H,
		interactable = false,
		bgimage = "panels/square.png",
		bgcolor = CARD_BG,
		gradient = gui.Gradient{
			point_a = {x = 0, y = 0.5},
			point_b = {x = 1, y = 0.5},
			stops = {
				{position = 0, color = core.Color{r = 1, g = 1, b = 1, a = 0.9}},
				{position = 0.35, color = core.Color{r = 1, g = 1, b = 1, a = 0.6}},
				{position = 0.7, color = core.Color{r = 1, g = 1, b = 1, a = 0}},
			},
		},
	}

	--melts the art's bottom edge into the card. Gradient position 0 is the
	--BOTTOM of the panel.
	local bottomScrim = gui.Panel{
		floating = true,
		width = ART_W,
		height = math.floor(ART_H * 0.5),
		valign = "bottom",
		interactable = false,
		bgimage = "panels/square.png",
		bgcolor = CARD_BG,
		gradient = gui.Gradient{
			point_a = {x = 0.5, y = 0},
			point_b = {x = 0.5, y = 1},
			stops = {
				{position = 0, color = core.Color{r = 1, g = 1, b = 1, a = 1}},
				{position = 1, color = core.Color{r = 1, g = 1, b = 1, a = 0}},
			},
		},
	}

	--small dark chip riding the art's top corners: the promo's title on the
	--left (with the titlescreen's gold diamond), "2 of 3" on the right.
	local Chip = function(halign, children)
		return gui.Panel{
			floating = true,
			flow = "horizontal",
			width = "auto",
			height = "auto",
			halign = halign,
			valign = "top",
			hmargin = 20,
			vmargin = 20,
			hpad = 14,
			vpad = 7,
			borderBox = true,
			bgimage = "panels/square.png",
			bgcolor = "#000000a6",
			borderWidth = 1,
			borderColor = "#ffffff26",
			cornerRadius = 4,
			interactable = false,
			table.unpack(children),
		}
	end

	kicker = gui.Label{
		fontSize = 14,
		fontWeight = "semibold",
		color = ACCENT,
		width = "auto",
		height = "auto",
		valign = "center",
		lmargin = 10,
		text = "",
	}

	counter = gui.Label{
		fontSize = 14,
		color = TEXT_BODY,
		width = "auto",
		height = "auto",
		valign = "center",
		text = "",
	}

	itemName = gui.Label{
		--the MCDM display face, as on the adventure page's hero.
		fontFace = "display",
		fontSize = 50,
		color = TEXT_STRONG,
		width = 640,
		height = "auto",
		textAlignment = "left",
		text = "",
	}

	tagline = gui.Label{
		fontSize = 18,
		fontWeight = "light",
		color = TEXT_BODY,
		width = 560,
		height = "auto",
		textAlignment = "left",
		tmargin = 8,
		text = "",
	}

	local hero = gui.Panel{
		width = ART_W,
		height = ART_H,
		halign = "center",
		valign = "top",
		flow = "none",
		clip = true,
		bgimage = "panels/square.png",
		bgcolor = CARD_BG,

		art,
		sideScrim,
		bottomScrim,

		Chip("left", {
			gui.Panel{
				bgimage = "panels/square.png",
				rotate = 45,
				width = 9,
				height = 9,
				bgcolor = ACCENT,
				valign = "center",
			},
			kicker,
		}),

		(function()
			local chip = Chip("right", {counter})
			chip:SetClass("collapsed", #entries <= 1)
			return chip
		end)(),

		gui.Panel{
			floating = true,
			flow = "vertical",
			width = 660,
			height = "auto",
			halign = "left",
			valign = "bottom",
			x = BODY_PAD,
			y = -18,

			itemName,
			AdventurePage.MakeTitleRule(),
			tagline,
		},
	}

	message = gui.Label{
		color = TEXT_BODY,
		fontSize = 17,
		width = "100%",
		height = "auto",
		halign = "left",
		tmargin = 8,
		text = "",
	}

	local function Close()
		Acknowledge()
		promoDialog:DestroySelf()
	end

	nextButton = gui.Button{
		text = "Show Next",
		width = 180,
		height = 38,
		fontSize = 18,
		halign = "right",
		valign = "center",
		lmargin = 12,
		data = {index = 1},
		click = function(element)
			ShowEntry(element.data.index + 1)
		end,
	}

	promoDialog = gui.Panel{
		id = "promoGrantDialog",
		floating = true,
		halign = "center",
		valign = "center",
		width = dialog.width,
		height = dialog.height,
		bgimage = "panels/square.png",
		--the same near-opaque frosted scrim as the infernal contract.
		bgcolor = "#000000ee",
		blurBackground = true,

		styles = {
			Styles.Default,
			Styles.Panel,
			--the legacy {label,button} style carries hmargin = 8; take it off so
			--text and buttons share clean edges (see the infernal contract).
			{
				selectors = {"label", "button"},
				hmargin = 0,
			},
			--the main action in the shop's gold. A class, not inline color:
			--inline color beats the legacy hover rule, which inverts to a light
			--fill and left the gold text invisible on it. Hover fills with the
			--gold under dark text, like the shop's checkout button.
			{
				selectors = {"label", "button", "promoPrimary"},
				color = ACCENT,
				borderColor = ACCENT,
			},
			{
				selectors = {"label", "button", "promoPrimary", "hover"},
				color = "#222222",
				bgcolor = ACCENT,
			},
		},

		captureEscape = true,
		escape = function(element)
			Close()
		end,

		destroy = function(element)
			if g_promoDialog == element then
				g_promoDialog = nil
			end
		end,

		gui.Panel{
			classes = {"framedPanel"},
			width = CARD_W,
			height = CARD_H,
			halign = "center",
			valign = "center",

			--a solid page inset 4px inside the frame: the frame keeps its border,
			--and the art's scrims fade into a flat color with no seam (the
			--frame's own background is a gradient).
			gui.Panel{
				width = CARD_W - 8,
				height = CARD_H - 8,
				halign = "center",
				valign = "center",
				flow = "vertical",
				bgimage = "panels/square.png",
				bgcolor = CARD_BG,

				hero,

				gui.Panel{
					flow = "vertical",
					width = "100%",
					height = "auto",
					hpad = BODY_PAD,
					borderBox = true,
					tmargin = 10,

					gui.Label{
						color = TEXT_STRONG,
						fontFace = "book",
						fontSize = 22,
						width = "100%",
						height = "auto",
						halign = "left",
						text = cond(#entries == 1, "YOU HAVE A NEW ITEM IN YOUR INVENTORY", string.format("YOU HAVE %d NEW ITEMS IN YOUR INVENTORY", #entries)),
					},
					message,
				},

				--Close on the left; paging and the way to the inventory on the
				--right, with the inventory in the shop's gold as the main action.
				gui.Panel{
					flow = "horizontal",
					width = "100%",
					height = "auto",
					valign = "bottom",
					hpad = BODY_PAD,
					borderBox = true,
					bmargin = 28,

					gui.Button{
						text = "Close",
						width = 140,
						height = 38,
						fontSize = 18,
						halign = "left",
						valign = "center",
						click = function(element)
							Close()
						end,
					},

					gui.Panel{
						flow = "horizontal",
						width = "auto",
						height = "auto",
						halign = "right",
						valign = "center",

						nextButton,

						gui.Button{
							classes = {"promoPrimary"},
							text = "View in Inventory",
							width = 220,
							height = 38,
							fontSize = 18,
							halign = "right",
							valign = "center",
							lmargin = 12,
							click = function(element)
								Close()
								if titlescreen.valid then
									titlescreen:AddChild(CreateShopScreen{ titlescreen = titlescreen, inventory = true })
								end
							end,
						},
					},
				},
			},
		},
	}

	ShowEntry(1)

	return promoDialog
end

--Shows the dialog if this account has unannounced promo grants and nothing
--else is in the way. Safe to call as often as we like.
local OfferPromoGrants = function(titlescreen)
	if titlescreen == nil or (not titlescreen.valid) or titlescreen:HasClass("starting-screen") then
		return
	end

	if g_promoDialog ~= nil and g_promoDialog.valid then
		return
	end

	--one modal at a time: the contract calls us again when it closes.
	if g_infernalContractDeciding or titlescreen:Get("infernalContract") ~= nil then
		return
	end

	--an item whose store entry has not loaded yet cannot be shown; it stays
	--unacknowledged and is picked up on a later offer. assets.shopItems, not
	--instance.shopItem: the latter is the raw engine object and reads as nil.
	local entries = {}
	for _, grant in ipairs(shop:GetUnacknowledgedPromoGrants()) do
		for _, granted in ipairs(grant.items) do
			local item = assets.shopItems[granted.itemid]
			if item ~= nil then
				entries[#entries + 1] = {grant = grant, instanceid = granted.instanceid, item = item}
			end
		end
	end

	if #entries == 0 then
		return
	end

	g_promoDialog = CreatePromoGrantDialog(titlescreen, entries)
	titlescreen:AddChild(g_promoDialog)
end

----------------------------------------------------------------------------
--"A little infernal contract for you to sign..." -- the first-run offer for
--what we want from a new player: a linked Patreon account, a confirmed email
--address and (in builds with Discord, while the hidden "discordsocial"
--preference is on) a linked Discord account. Shown once,
--the first time the selection screen comes up, and gated on the hidden
--"patreonsub" preference because the whole Patreon feature is still in
--development.
--
--It is an offer, not a nag: it is shown AT MOST ONCE per user, ever. The
--session flag stops a second offer within one launch; the preference below
--stops it on every launch after the one that showed it. A finished ask shows
--as a done row, and if every ask is already done the dialog never opens at
--all (and the preference is left alone, so a user who has nothing to be
--asked for is still offered it if that ever changes).
--
--Discord was added after the dialog first shipped, so it has its own "shown"
--preference: someone who already had their look at the Patreon/email offer
--gets the dialog once more with ONLY the Discord card.
----------------------------------------------------------------------------

local g_infernalContractOffered = false

--Hidden (no editor/section, so it never appears in the Settings panel): set
--the moment the dialog is actually put on screen, and checked before we go to
--the trouble of asking the cloud whether their email is confirmed.
local g_infernalContractShownSetting = setting{
	id = "titlescreen:infernalcontractshown",
	storage = "preference",
	default = false,
}

--Hidden, like the one above: set when the Discord card is put on screen, in
--the full dialog or the Discord-only one.
local g_infernalContractDiscordShownSetting = setting{
	id = "titlescreen:infernalcontractdiscordshown",
	storage = "preference",
	default = false,
}

--The Discord account state from dmhub.discordStatus: "notlinked", "linking",
--"connecting", "ready", "error", or "off"/"unsupported" where this build or
--this user's settings have no Discord. "provisional" is "ready" on a
--provisional account: signed in to Discord, but no Discord account linked.
--pcall: an older engine has no such property.
local function DiscordAccountState()
	local result = "off"
	pcall(function()
		local s = dmhub.discordStatus
		result = s.account or "off"
		if result == "ready" and s.provisional == true then
			result = "provisional"
		end
	end)
	return result
end

--Discord linking can be offered: an MCDM build on Windows/macOS with the
--Discord Integration setting on, and the hidden "discordsocial" preference on
--while the feature is in development.
local function DiscordLinkAvailable(state)
	if dmhub.GetSettingValue("discordsocial") ~= true then
		return false
	end
	return state ~= "off" and state ~= "unsupported"
end

--"connecting" counts as linked: a linked user's token is still being fetched
--when the titlescreen comes up.
local function DiscordAccountLinked(state)
	return state == "ready" or state == "connecting"
end

--pcall: an older engine build has no such property.
local function PatreonAccountLinked()
	local result = false
	pcall(function()
		result = dmhub.patreonUserId ~= nil and dmhub.patreonUserId ~= ""
	end)
	return result
end

--the OAuth link flow is published as a global by SettingsScreen, which is a
--different mod (mod.shared is per-mod). rawget so a partial load degrades to
--"no Patreon button" rather than erroring on an unset global.
local function PatreonAccountGlobal()
	return rawget(_G, "PatreonAccount")
end

--basic sanity check, same rule the settings screen uses.
local function LooksLikeEmail(email)
	email = email or ""
	return string.len(email) >= 4 and string.find(email, "@") ~= nil and string.find(email, "%.") ~= nil
end

local CreateInfernalContractDialog = function(titlescreen, args)
	local dialog = titlescreen.data.dialog

	local m_link = nil          --in-flight PatreonAccount.BeginLink handle.
	local m_emailSending = false
	local m_emailWaiting = false

	--completion state drives which face each section shows (the ask vs the
	--compact done row) and the Close/Done button label.
	local m_patreonDone = args.patreonLinked == true
	local m_emailDone = args.emailConfirmed == true
	local m_discordDone = args.discordLinked == true

	--which cards this showing has: discordOnly is the follow-up for someone
	--who already saw the Patreon/email offer; offerDiscord adds the Discord
	--card to the full dialog.
	local m_discordOnly = args.discordOnly == true
	local m_offerDiscord = m_discordOnly or args.offerDiscord == true

	--true from the Link Discord click until the link finishes or fails; the
	--Discord card polls dmhub.discordStatus while it is set.
	local m_discordWaiting = false

	local contractDialog
	local patreonSection
	local patreonAsk
	local patreonDoneRow
	local patreonButton
	local patreonStatus
	local emailSection
	local emailAsk
	local emailDoneRow
	local emailInput
	local emailButton
	local emailRetryLink
	local emailStatus
	local discordSection
	local discordAsk
	local discordDoneRow
	local discordButton
	local discordStatus
	local closeButton

	local STATUS_ERROR_COLOR = "#ff6666"
	local STATUS_GOOD_COLOR = "#88ff88"

	--accents sampled from the Codex logo: the hexagon ring's orange for
	--Patreon, the d20 faces' blue for the news signup. The FRAME shades
	--are the same hues dimmed for 1px card borders.
	local PATREON_ACCENT = "#E54B25"
	local PATREON_FRAME = "#89301A"
	local EMAIL_ACCENT = "#1B7196"
	local EMAIL_FRAME = "#0F4258"
	--Discord's own blurple, so the card reads as Discord at a glance.
	local DISCORD_ACCENT = "#5865F2"
	local DISCORD_FRAME = "#2F3784"

	--swap a section between its ask panel and its done row, and let the
	--Close button read "Done" once nothing is left to ask for. In the
	--Discord-only dialog the Patreon and email cards are never shown, so
	--only Discord counts.
	local function RefreshSections()
		patreonAsk:SetClass("collapsed", m_patreonDone)
		patreonDoneRow:SetClass("collapsed", not m_patreonDone)
		emailAsk:SetClass("collapsed", m_emailDone)
		emailDoneRow:SetClass("collapsed", not m_emailDone)
		discordAsk:SetClass("collapsed", m_discordDone)
		discordDoneRow:SetClass("collapsed", not m_discordDone)

		local allDone = (m_discordDone or not m_offerDiscord)
		if not m_discordOnly then
			allDone = allDone and m_patreonDone and m_emailDone
		end
		if allDone then
			closeButton.text = "Done"
		end
	end

	local function SetDiscordStatus(text, isError)
		discordStatus.text = text or ""
		discordStatus:SetClass("collapsed", text == nil or text == "")
		discordStatus.selfStyle.color = cond(isError, STATUS_ERROR_COLOR, STATUS_GOOD_COLOR)
	end

	local function SetPatreonStatus(text, isError)
		patreonStatus.text = text or ""
		patreonStatus:SetClass("collapsed", text == nil or text == "")
		patreonStatus.selfStyle.color = cond(isError, STATUS_ERROR_COLOR, STATUS_GOOD_COLOR)
	end

	local function SetEmailStatus(text, isError)
		emailStatus.text = text or ""
		emailStatus:SetClass("collapsed", text == nil or text == "")
		emailStatus.selfStyle.color = cond(isError, STATUS_ERROR_COLOR, STATUS_GOOD_COLOR)
	end

	--the titlescreen display face, same as the dialog title: display type
	--for structure, serif for reading. Set in caps to match the title and
	--the CAMPAIGNS/HEROES headers.
	local SectionHeading = function(text)
		return gui.Label{
			color = Styles.textColor,
			fontFace = "book",
			fontSize = 20,
			width = "100%",
			height = "auto",
			halign = "left",
			vmargin = 4,
			bmargin = 6,
			text = text,
		}
	end

	local BodyLabel = function(text)
		return gui.Label{
			color = Styles.textColor,
			fontSize = 17,
			width = "100%",
			height = "auto",
			halign = "left",
			text = text,
		}
	end

	--each ask lives in its own bordered card with a gold diamond riding the
	--top border -- the titlescreen's "distinct action" motif (see the
	--DIRECTOR/PLAYER buttons) -- so the two asks read as two separate
	--decisions rather than one run-on column.
	--children ride the constructor literal via table.unpack, NOT appended
	--to the args table afterwards: post-construction integer inserts land
	--in the table's hash part (the literal sized the array part at 1), and
	--the engine walks children with pairs(), which returns hash-part keys
	--in undefined order -- the headings visibly shuffled to the bottom.
	--Frame geometry: the card draws left/right/bottom borders itself (edge
	--convention: y1 is the BOTTOM edge -- zeroing y1 loses the bottom
	--border, and a full y2 top border silently bridges the notch gap); the
	--top edge is two floating half-width lines meeting a chevron notch (a
	--45-degree square bordered on its two lower edges only -- the drawer
	--diamond recipe from MCDMInitiativeBar) that the frame "dips" through,
	--with the diamond sitting in the notch. Floating children anchor to
	--the CONTENT box (inside pad), so x/y offsets of -pad reach the card's
	--true edges. Chevron 24px: horizontal diagonal ~34px, so each border
	--run is content-50% minus 3px, and the diamond keeps a ~5px margin.
	local CARD_PAD = 14

	local AskCard = function(children, diamondColor, frameColor)
		return gui.Panel{
			flow = "vertical",
			width = "100%",
			height = "auto",
			vmargin = 12,
			bgimage = true,
			bgcolor = "#101010",
			--border table only, no borderWidth: a blanket borderWidth
			--overrides the per-edge widths and re-draws all four edges.
			border = {x1 = 1, x2 = 1, y1 = 1, y2 = 0},
			borderColor = frameColor,
			pad = CARD_PAD,
			borderBox = true,

			gui.Panel{
				floating = true,
				halign = "left",
				valign = "top",
				x = -CARD_PAD,
				y = -CARD_PAD,
				width = "50%-3",
				height = 1,
				bgimage = true,
				bgcolor = frameColor,
			},
			gui.Panel{
				floating = true,
				halign = "right",
				valign = "top",
				x = CARD_PAD,
				y = -CARD_PAD,
				width = "50%-3",
				height = 1,
				bgimage = true,
				bgcolor = frameColor,
			},
			--the notch: bordered on the two edges that read as a chevron
			--pointing DOWN after the 45-degree rotation.
			gui.Panel{
				floating = true,
				halign = "center",
				valign = "top",
				y = -CARD_PAD - 12,
				width = 24,
				height = 24,
				rotate = 45,
				bgimage = true,
				bgcolor = "clear",
				border = {x1 = 1, y1 = 1, x2 = 0, y2 = 0},
				borderColor = frameColor,
			},
			--the diamond itself, nested in the notch.
			gui.Panel{
				floating = true,
				bgimage = "panels/square.png",
				rotate = 45,
				width = 14,
				height = 14,
				bgcolor = diamondColor,
				halign = "center",
				valign = "top",
				y = -CARD_PAD - 7,
			},

			table.unpack(children),
		}
	end

	--a satisfied ask collapses to this instead of vanishing: the card
	--acknowledges what is already done rather than opening lopsided. The
	--check wears the card's accent so the two-color system holds.
	local DoneRow = function(text, accentColor)
		return gui.Panel{
			flow = "horizontal",
			width = "100%",
			height = "auto",
			vmargin = 4,

			gui.Panel{
				bgimage = "phosphor/check-bold.png",
				bgcolor = accentColor,
				width = 18,
				height = 18,
				halign = "left",
				valign = "center",
			},
			gui.Label{
				color = Styles.textColor,
				fontSize = 18,
				width = "auto",
				height = "auto",
				halign = "left",
				valign = "center",
				lmargin = 8,
				text = text,
			},
		}
	end

	patreonStatus = gui.Label{
		classes = {"collapsed"},
		fontSize = 15,
		italics = true,
		width = "100%",
		height = "auto",
		halign = "left",
		vmargin = 2,
		text = "",
	}

	patreonButton = gui.Button{
		classes = {"patreonAccent"},
		text = "Link Patreon Account",
		width = 220,
		height = 34,
		fontSize = 16,
		halign = "left",
		vmargin = 6,
		click = function(element)
			local patreon = PatreonAccountGlobal()
			if patreon == nil or patreon.BeginLink == nil then
				return
			end

			element:SetClass("collapsed", true)

			m_link = patreon.BeginLink{
				alive = function() return contractDialog.valid end,
				progress = function(text)
					SetPatreonStatus(text, false)
				end,
				linked = function(data)
					m_link = nil
					m_patreonDone = true
					RefreshSections()
				end,
				failed = function(msg)
					m_link = nil
					SetPatreonStatus(msg, true)
					patreonButton:SetClass("collapsed", PatreonAccountLinked())
				end,
			}
		end,
	}

	patreonAsk = gui.Panel{
		flow = "vertical",
		width = "100%",
		height = "auto",

		BodyLabel("Get access to in-development adventures, character options and more by linking your MCDM Patreon account."),
		patreonButton,
		patreonStatus,
	}

	patreonDoneRow = DoneRow("Your Patreon account is linked. Thank you!", PATREON_ACCENT)

	patreonSection = AskCard({
		SectionHeading("LINK YOUR PATREON"),
		patreonAsk,
		patreonDoneRow,
	}, PATREON_ACCENT, PATREON_FRAME)

	emailStatus = gui.Label{
		classes = {"collapsed"},
		fontSize = 15,
		italics = true,
		width = "100%",
		height = "auto",
		halign = "left",
		vmargin = 2,
		text = "",
	}

	--the button is always visible so the section always shows its action;
	--it is merely disabled until the text looks like an address. It only
	--collapses while we are waiting on a sent confirmation link, when the
	--retry link takes over as the section's action. The blue accent is the
	--"ready" signal: neutral while disabled, blue once sendable.
	local RefreshEmailButton = function()
		local canSend = (not m_emailSending) and LooksLikeEmail(emailInput.text)
		emailButton:SetClass("collapsed", m_emailWaiting)
		emailButton.interactable = canSend
		emailButton:SetClass("disabled", not canSend)
		emailButton.selfStyle.color = cond(canSend, EMAIL_ACCENT, Styles.textColor)
		emailButton.selfStyle.borderColor = cond(canSend, EMAIL_ACCENT, Styles.textColor)
	end

	local SubmitEmail = function()
		if m_emailSending then
			return
		end

		if LooksLikeEmail(emailInput.text) == false then
			SetEmailStatus("Please enter a valid email address.", true)
			return
		end

		local address = emailInput.text
		m_emailSending = true
		emailButton.interactable = false
		SetEmailStatus("Sending...", false)

		emailConfirmation.RequestEmail{
			email = address,
			complete = function(result)
				if not contractDialog.valid then
					return
				end

				m_emailSending = false
				emailButton.interactable = true

				if result ~= nil and result.ok and result.status == "sent" then
					m_emailWaiting = true
					emailInput:SetClass("collapsed", true)
					emailRetryLink:SetClass("collapsed", false)
					RefreshEmailButton()
					SetEmailStatus(string.format("We've emailed a confirmation link to %s. Click the link in that email to finish.", address), false)
				elseif result ~= nil and (result.httpStatus == 429 or result.error == "rate_limited") then
					local secs = result.retryAfterSeconds or 60
					SetEmailStatus(string.format("Too many attempts. Please try again in %d seconds.", math.floor(secs)), true)
				elseif result ~= nil and (result.httpStatus == 400 or result.error == "invalid_email") then
					SetEmailStatus("That doesn't look like a valid email address.", true)
				elseif result ~= nil and (result.httpStatus == 401 or result.error == "invalid_token") then
					SetEmailStatus("Your session has expired. Please try again.", true)
				else
					SetEmailStatus("Something went wrong. Please try again.", true)
				end
			end,
		}
	end

	emailInput = gui.Input{
		placeholderText = "Enter your email address...",
		characterLimit = 64,
		width = "58%",
		--27 + the border chrome renders at the button's measured 33px
		--visual height (the 2px border draws outside the declared rect).
		height = 27,
		fontSize = 17,
		bgimage = "panels/square.png",
		borderWidth = 2,
		borderColor = EMAIL_ACCENT,
		halign = "left",
		valign = "center",
		--`edit` (per keystroke), not `change`: change also fires on focus loss,
		--which would fire off a confirmation mail to a half-typed address when
		--the user clicks Close. Only the button and Enter send.
		edit = function(element)
			RefreshEmailButton()
		end,
		enter = function(element)
			SubmitEmail()
		end,
	}

	emailButton = gui.Button{
		classes = {"disabled"},
		interactable = false,
		text = "Send Confirmation",
		width = "36%-8",
		height = 34,
		fontSize = 16,
		halign = "left",
		valign = "center",
		lmargin = 8,
		click = function(element)
			SubmitEmail()
		end,
	}

	--escape hatch for a typo'd address: restores the input so the user can
	--correct and resend instead of being stuck on "we emailed you".
	emailRetryLink = gui.Label{
		classes = {"collapsed"},
		fontSize = 15,
		underline = true,
		color = Styles.textColor,
		width = "auto",
		height = "auto",
		halign = "left",
		vmargin = 4,
		text = "Wrong address? Try again",
		click = function(element)
			m_emailWaiting = false
			element:SetClass("collapsed", true)
			emailInput:SetClass("collapsed", false)
			SetEmailStatus(nil, false)
			RefreshEmailButton()
		end,
	}

	emailAsk = gui.Panel{
		flow = "vertical",
		width = "100%",
		height = "auto",

		BodyLabel("Enter your email to receive news, updates, and special offers. We won't share your email with third parties."),
		--input and send button share one row; both collapse while a
		--confirmation is pending and the retry link takes over.
		gui.Panel{
			flow = "horizontal",
			width = "100%",
			height = "auto",
			vmargin = 6,
			emailInput,
			emailButton,
		},
		emailRetryLink,
		emailStatus,
	}

	emailDoneRow = DoneRow("Your email address is confirmed. Thank you!", EMAIL_ACCENT)

	emailSection = AskCard({
		SectionHeading("SIGN UP FOR NEWS"),
		emailAsk,
		emailDoneRow,
	}, EMAIL_ACCENT, EMAIL_FRAME)

	discordStatus = gui.Label{
		classes = {"collapsed"},
		fontSize = 15,
		italics = true,
		width = "100%",
		height = "auto",
		halign = "left",
		vmargin = 2,
		text = "",
	}

	--Discord's approval opens in the Discord app or a browser, so the result
	--arrives later through dmhub.discordStatus; the card polls it while
	--m_discordWaiting. Clicking again while still waiting abandons that
	--attempt and starts over (the approval can go missing in a closed tab).
	discordButton = gui.Button{
		classes = {"discordAccent"},
		text = "Link Discord",
		width = 220,
		height = 34,
		fontSize = 16,
		halign = "left",
		vmargin = 6,
		click = function(element)
			if not dmhub.DiscordLink() then
				SetDiscordStatus("Discord is not available right now.", true)
				return
			end
			m_discordWaiting = true
			element.text = "Try again"
			SetDiscordStatus("Approve Codex in the Discord window or browser tab that opened. Nothing opened? Click Try again.", false)
		end,
	}

	discordAsk = gui.Panel{
		flow = "vertical",
		width = "100%",
		height = "auto",

		thinkTime = 0.5,
		think = function(element)
			if not m_discordWaiting then
				return
			end

			local state = DiscordAccountState()
			if state == "ready" then
				m_discordWaiting = false
				m_discordDone = true
				SetDiscordStatus(nil, false)
				RefreshSections()
			elseif state == "connecting" then
				SetDiscordStatus("Connecting to Discord...", false)
			elseif state == "error" or state == "provisional" then
				--"provisional": the sign-in failed but the provisional account is still up.
				m_discordWaiting = false
				discordButton.text = "Link Discord"
				local message = nil
				pcall(function() message = dmhub.discordStatus.accountError end)
				SetDiscordStatus(message or "Discord sign-in did not complete. Please try again.", true)
			elseif state ~= "linking" then
				--abandoned elsewhere (unlinked, or Discord switched off).
				m_discordWaiting = false
				discordButton.text = "Link Discord"
				SetDiscordStatus(nil, false)
			end
		end,

		BodyLabel("Link your Discord account to talk with your party over Discord voice in the Codex, and let your Discord friends see what you're playing and ask to join you."),
		discordButton,
		discordStatus,
	}

	discordDoneRow = DoneRow("Your Discord account is linked. Thank you!", DISCORD_ACCENT)

	--the heading carries Discord's logo so the card is recognizable before
	--it is read. Same face as SectionHeading, sized to its text.
	local discordHeading = gui.Label{
		color = Styles.textColor,
		fontFace = "book",
		fontSize = 20,
		width = "auto",
		height = "auto",
		halign = "left",
		valign = "center",
		lmargin = 8,
		text = "LINK YOUR DISCORD",
	}

	discordSection = AskCard({
		gui.Panel{
			flow = "horizontal",
			width = "100%",
			height = "auto",
			--SectionHeading's spacing, moved to the row.
			vmargin = 4,
			bmargin = 6,

			gui.Panel{
				bgimage = "phosphor/discord-logo-fill.png",
				bgcolor = DISCORD_ACCENT,
				width = 26,
				height = 26,
				halign = "left",
				valign = "center",
			},
			discordHeading,
		},
		discordAsk,
		discordDoneRow,
	}, DISCORD_ACCENT, DISCORD_FRAME)

	--only the cards this showing asks about are on screen.
	patreonSection:SetClass("collapsed", m_discordOnly)
	emailSection:SetClass("collapsed", m_discordOnly)
	discordSection:SetClass("collapsed", not m_offerDiscord)

	--the card grows or shrinks with the number of asks; 560 fits two.
	local cardCount = cond(m_discordOnly, 1, cond(m_offerDiscord, 3, 2))
	local cardHeight = cond(cardCount == 1, 400, cond(cardCount == 3, 740, 560))

	--the art keeps the same zoom at every card height, showing more or less of
	--the figure below the face. The crop must match the panel's aspect or the
	--engine stretches it: source 1564x2048, panel 418 x (cardHeight - 8), and
	--a crop 0.5 of the source tall at the original 552px panel.
	local artHeight = cardHeight - 8
	local cropHeight = 0.5 * artHeight / 552
	local cropWidth = cropHeight * (418 * 2048) / (1564 * artHeight)
	local artRect = {x1 = 0.5 - cropWidth / 2, y1 = 0.925 - cropHeight, x2 = 0.5 + cropWidth / 2, y2 = 0.925}

	contractDialog = gui.Panel{
		id = "infernalContract",
		floating = true,
		halign = "center",
		valign = "center",
		width = dialog.width,
		height = dialog.height,
		bgimage = "panels/square.png",
		--near-opaque scrim + frosted blur so the busy titlescreen behind
		--the modal recedes completely while it is up.
		bgcolor = "#000000ee",
		blurBackground = true,

		styles = {
			Styles.Default,
			Styles.Panel,
			--the titlescreen's legacy styles have no disabled-button look, so
			--the Send button (disabled until the address validates) needs one
			--locally or it reads as clickable.
			{
				selectors = {"button", "disabled"},
				opacity = 0.4,
			},
			--the legacy {label,button} style carries hmargin = 8, which
			--staggers every button 8px right of the flush-left text and
			--input. One shared left edge for the whole column. Two selectors,
			--NOT {"button"} alone: a one-selector rule loses to the legacy
			--two-selector rule on specificity regardless of cascade order.
			{
				selectors = {"label", "button"},
				hmargin = 0,
			},
			--the Patreon orange as a class, not inline color: inline color
			--beats the legacy hover rule, which inverts to a light fill and left
			--the orange text unreadable on it. Hover fills with the orange.
			{
				selectors = {"label", "button", "patreonAccent"},
				color = PATREON_ACCENT,
				borderColor = PATREON_ACCENT,
			},
			{
				selectors = {"label", "button", "patreonAccent", "hover"},
				color = "#ffffff",
				bgcolor = PATREON_ACCENT,
			},
			--the same treatment in Discord's blurple.
			{
				selectors = {"label", "button", "discordAccent"},
				color = DISCORD_ACCENT,
				borderColor = DISCORD_ACCENT,
			},
			{
				selectors = {"label", "button", "discordAccent", "hover"},
				color = "#ffffff",
				bgcolor = DISCORD_ACCENT,
			},
		},

		captureEscape = true,
		escape = function(element)
			element:FireEvent("closeContract")
		end,

		closeContract = function(element)
			element:DestroySelf()

			--closing without linking is declining Discord: the player goes on
			--with a provisional account, so voice and friends still work, and can
			--link later. Does nothing while a link is under way.
			if m_offerDiscord and not m_discordDone and DiscordAccountState() == "notlinked" then
				pcall(function()
					if dmhub.discordStatus.provisionalUnavailable ~= true then
						dmhub.DiscordUseProvisional()
					end
				end)
			end

			--anything the new-items dialog held back while we were up.
			dmhub.Schedule(0.3, function()
				if not mod.unloaded then
					OfferPromoGrants(titlescreen)
				end
			end)
		end,

		--live status: the confirmation link is clicked in a browser, so the
		--only way this dialog learns it succeeded is the cloud document. We do
		--NOT open our own listener for it: OfferInfernalContract already has
		--one open on that document, and a second monitor of the same path
		--opened moments after the first is silently dropped by the engine's
		--per-path connect throttle -- it never connects and never retries, so
		--the dialog would sit on "we emailed you" forever. The offer keeps its
		--listener alive for us and fires this event instead.
		emailConfirmedFromCloud = function(element)
			m_emailWaiting = false
			m_emailDone = true
			RefreshSections()
		end,

		destroy = function(element)
			if m_link ~= nil then
				m_link:Cancel()
				m_link = nil
			end

			--hand the shared listener back so it can be shut down.
			if args.releaseMonitor ~= nil then
				args.releaseMonitor()
			end
		end,

		gui.Panel{
			classes = {"framedPanel"},
			width = 1040,
			height = cardHeight,
			halign = "center",
			valign = "center",
			flow = "horizontal",

			--the art bleeds the full height of the card on the left; the
			--offer reads down the column on the right. The 4px inset on
			--every side (lmargin + the -8 height) keeps the framedPanel
			--border visible -- without lmargin the art covers the left
			--border and the frame looks cut off.
			gui.Panel{
				bgimage = "panels/titlescreen/infernal-contract.png",
				bgcolor = "white",
				width = 418,
				height = "100%-8",
				halign = "left",
				valign = "center",
				lmargin = 4,
				--portrait zoom on the upper-center of the art. imageRect y
				--is BOTTOM-up, so y2 is the crop's top edge. See artRect.
				imageRect = artRect,
			},

			gui.Panel{
				flow = "vertical",
				width = 570,
				height = "100%",
				halign = "left",
				valign = "center",
				hmargin = 16,

				--the title wears the titlescreen's display face (the
				--"CAMPAIGNS" header font) and anchors to the top of the
				--card; the flavor tail tucks under its right end like a
				--signature line.
				gui.Label{
					color = Styles.textColor,
					fontSize = 38,
					fontFace = "book",
					width = "100%",
					height = "auto",
					halign = "center",
					textAlignment = "center",
					tmargin = 16,
					text = "AN INFERNAL CONTRACT",
				},
				gui.Label{
					color = Styles.textColor,
					fontSize = 19,
					italics = true,
					width = "100%",
					height = "auto",
					halign = "right",
					textAlignment = "right",
					bmargin = 10,
					text = cond(m_discordOnly, "...with one more clause.", "...for you to sign."),
				},

				patreonSection,
				emailSection,
				discordSection,

				(function()
					closeButton = gui.Button{
						text = "Close",
						width = 200,
						height = 36,
						fontSize = 20,
						halign = "right",
						valign = "bottom",
						bmargin = 20,
						click = function(element)
							contractDialog:FireEvent("closeContract")
						end,
					}
					return closeButton
				end)(),
			},

			--conventional dismiss affordance in the corner, alongside the
			--Close button and escape. escapeActivates off: the dialog root
			--already owns escape via captureEscape.
			gui.CloseButton{
				floating = true,
				escapeActivates = false,
				width = 24,
				height = 24,
				halign = "right",
				valign = "top",
				hmargin = 10,
				vmargin = 10,
				press = function(element)
					contractDialog:FireEvent("closeContract")
				end,
			},
		},
	}

	RefreshSections()

	return contractDialog
end

--Called when the selection screen first appears. Answers "is there anything
--left to ask for?" before building anything: the Patreon half is a local read,
--but the email half only exists in the cloud, so a short-lived listener has to
--answer it first.
local OfferInfernalContract = function(titlescreen)
	if g_infernalContractOffered then
		return
	end

	if dmhub.GetSettingValue("patreonsub") ~= true then
		return
	end

	--the Discord card is wanted where this build has Discord and it has not
	--been shown to this user yet.
	local offerDiscord = DiscordLinkAvailable(DiscordAccountState()) and not g_infernalContractDiscordShownSetting:Get()

	--already had their one look at the Patreon/email offer on a previous
	--launch: what is left is the Discord card on its own, if they have not
	--linked Discord already. No cloud read is needed for that.
	if g_infernalContractShownSetting:Get() then
		if offerDiscord and not DiscordAccountLinked(DiscordAccountState()) then
			g_infernalContractOffered = true
			g_infernalContractDiscordShownSetting:Set(true)
			titlescreen:AddChild(CreateInfernalContractDialog(titlescreen, {
				discordOnly = true,
			}))
		end
		return
	end

	g_infernalContractOffered = true

	--hold the new-items dialog until we know whether we are opening. A
	--safety release in case the cloud read never answers (offline).
	g_infernalContractDeciding = true
	dmhub.Schedule(15, function()
		if g_infernalContractDeciding and not mod.unloaded then
			g_infernalContractDeciding = false
			OfferPromoGrants(titlescreen)
		end
	end)

	--ONE listener does both jobs: it answers the opening question, and then --
	--if a dialog opens -- stays alive to tell it when the confirmation link is
	--clicked in the browser. The dialog must not open its own: two monitors on
	--the same path in the same frame collide with the engine's per-path connect
	--throttle and the second one never connects.
	local probe = {answered = false, handle = nil, dialog = nil}

	local Release = function()
		probe.dialog = nil
		if probe.handle ~= nil then
			probe.handle:Stop()
			probe.handle = nil
		end
	end

	probe.handle = emailConfirmation.MonitorStatus(function(state)
		local emailConfirmed = state ~= nil and state.emailConfirmed == true

		if probe.answered then
			--a later update on the open dialog: the browser confirmation landed.
			if emailConfirmed and probe.dialog ~= nil and probe.dialog.valid then
				probe.dialog:FireEvent("emailConfirmedFromCloud")
			end
			return
		end
		probe.answered = true

		--deferred a frame: MonitorStatus can call back synchronously, before
		--probe.handle has been assigned, and we need the handle to stop it.
		dmhub.Schedule(0, function()
			g_infernalContractDeciding = false

			if mod.unloaded or (not titlescreen.valid) then
				Release()
				return
			end

			local patreonLinked = PatreonAccountLinked()
			local discordLinked = DiscordAccountLinked(DiscordAccountState())

			--nothing left to ask for.
			if patreonLinked and emailConfirmed and (discordLinked or not offerDiscord) then
				Release()
				OfferPromoGrants(titlescreen)
				return
			end

			--recorded here, not at the top: a launch where there was nothing
			--to ask for has not spent their one showing.
			g_infernalContractShownSetting:Set(true)
			if offerDiscord then
				g_infernalContractDiscordShownSetting:Set(true)
			end

			probe.dialog = CreateInfernalContractDialog(titlescreen, {
				patreonLinked = patreonLinked,
				emailConfirmed = emailConfirmed,
				offerDiscord = offerDiscord,
				discordLinked = discordLinked,
				releaseMonitor = Release,
			})

			titlescreen:AddChild(probe.dialog)
		end)
	end)
end

function CreateTitlescreen(dialog, options)
    local titlescreen

    local m_loadingScreenArt = nil
    local m_loadingGameId = nil

    local m_currentSearch = nil

    --the campaigns page the list was on when a search began, restored when
    --the search is cleared (a search always shows its own first page).
    local m_pageBeforeSearch = nil

    local m_states = { "starting-screen", "selection-screen", "games-screen" }
    local function SetTitlescreenState(state)
        for _, s in ipairs(m_states) do
            titlescreen:SetClassTree(s, s == state)
        end

        --Let panels that manage live state keyed off the current screen
        --react immediately (the store banner's rollable die seeds/clears
        --its real 3D resting die on this).
        titlescreen:FireEventTree("titlescreenStateChanged", state)

        if m_currentSearch ~= nil and m_pageBeforeSearch ~= nil then
            g_gamePageSetting:Set(m_pageBeforeSearch)
        end
        m_currentSearch = nil
        m_pageBeforeSearch = nil

        --first arrival at the Director/Player cards is where we make the
        --Patreon/email offer, if there is anything left to offer.
        if state == "selection-screen" then
            OfferInfernalContract(titlescreen)

            --store items granted to this account (a Patreon promo) that it
            --has not been told about yet. Holds back if the contract opens.
            OfferPromoGrants(titlescreen)

            --A debug Encounter of the Week player window (launched with
            ----eotw) goes straight to the EotW screen, once. rawget: see
            --the eotwTitlescreenLink note on load order.
            local eotw = rawget(_G, "EncounterOfTheWeek")
            if eotw ~= nil and eotw.WantsAutoOpen ~= nil and eotw.WantsAutoOpen() then
                eotw.ShowScreen()
            end
        end

        TopBar.UninstallSearchHandler(titlescreen.data.searchHandler)
        titlescreen.data.searchHandler = nil
        if state == "games-screen" then
            titlescreen.data.searchHandler = TopBar.InstallSearchHandler(function(text)
                local search = text
                if search == "" then
                    search = nil
                end
                if search ~= m_currentSearch then
                    --the page setting persists, so without this a search
                    --opened on whatever page the full list was last left on.
                    if m_currentSearch == nil then
                        m_pageBeforeSearch = g_gamePageSetting:Get()
                    end
                    if search == nil then
                        g_gamePageSetting:Set(m_pageBeforeSearch or 1)
                        m_pageBeforeSearch = nil
                    else
                        g_gamePageSetting:Set(1)
                    end
                end
                m_currentSearch = search
                titlescreen:FireEventTree("refreshLobby")
            end)
        else
        end
    end

    --What the Director and Player cards do: show that role's games. Also reached through
    --CodexFrontPage (below) by a white label's own front page.
    local function OpenGames(asDirector)
        g_gamePageSetting = cond(asDirector, g_directorGamePageSetting, g_playerGamePageSetting)
        SetTitlescreenState("games-screen")
        titlescreen:SetClassTree("titlescreenDirector", asDirector)
        titlescreen:SetClassTree("titlescreenPlayer", not asDirector)
        titlescreen:FireEventTree("refreshLobby")
        audio.FireSoundEvent("Mouse.Click")
    end

    local m_games = {}

    local function DirectorMode()
        return titlescreen:HasClass("titlescreenDirector")
    end

    local function GetNumPages()
        return math.ceil(#m_games / 4)
    end

    --the stored page clamped to the pages that exist now: the setting
    --persists and can be past the end of a shorter (e.g. filtered) list.
    local function CurrentPage()
        return clamp(round(g_gamePageSetting:Get()), 1, math.max(1, GetNumPages()))
    end

    local function PageBaseIndex()
        return (CurrentPage() - 1) * 4
    end

    local RefreshAllPanels
    RefreshAllPanels = function(t)
        t.selfStyle = t.selfStyle --force style recompute
        t.children = t.children
        for i, panel in ipairs(t.children) do
            RefreshAllPanels(panel)
        end
    end

    titlescreen = gui.Panel {
        id = "titlescreenRoot",
        classes = { 'main-panel', 'starting-screen' },

        styles = {
            Styles.Default,
            {
                selectors = { "hideOnStartingScreen", "starting-screen" },
                hidden = 1,
            },
            {
                selectors = { "hideOnSelectionScreen", "selection-screen" },
                hidden = 1,
            },
            {
                selectors = { "hideOnDirector", "titlescreenDirector" },
                hidden = 1,
            },
            {
                selectors = { "parent:main-panel", "parent:titlescreenHidden" },
                hidden = 1,
            }
        },

        width = 1920 * (dmhub.screenDimensions.x / dmhub.screenDimensions.y),
        height = 1080,

        screenResized = function(element)
            RefreshAllPanels(element)
            element.selfStyle.width = 1920 * (dmhub.screenDimensions.x / dmhub.screenDimensions.y)
        end,

        halign = 'center',
        valign = 'bottom',


        --brightness = 0.3,


        flow = "vertical",

        create = function(element)
            SetTitlescreenState("starting-screen")
            --element:SetClassTree("starting-screen", false)
            --element:SetClass("selection-screen", false)
            --element:SetClass("games-screen", true)

            --Builds older than the 'previous' channel may only quit. Check
            --the cached status now and again when the live read lands.
            local versionEvents = dmhub.versionStatusEvent
            if versionEvents ~= nil then
                versionEvents:Listen(element)
            end
            CheckAppVersion(element)

            --a promo grant arrives as an inventory refresh, often seconds
            --after the user links Patreon in Settings.
            shop.events:Listen(element)
        end,

        refreshInventory = function(element)
            OfferPromoGrants(element)
        end,

        appVersionStatus = function(element)
            CheckAppVersion(element)
        end,

        destroy = function(element)
            TopBar.UninstallSearchHandler(element.data.searchHandler)
            element.data.searchHandler = nil
        end,

        titlescreenCreateGame = function(element, tokenToImport)
            if #lobby.games >= MaxGamesAllowed() then
                TooManyGamesDialog(element)
                return
            end

            if DirectorMode() then
                local loadingScreen = CreateGameDialog()
                element.root:AddChild(loadingScreen)
            else
                local modal = CreateJoinGameModal(tokenToImport)
                element.root:AddChild(modal)
            end
        end,


        overrideLoadingScreenArt = function(element, artid, gameid)
            if artid ~= nil then
                m_loadingScreenArt = artid
            end
            if gameid ~= nil then
                m_loadingGameId = gameid
            end
            print("EVENT::: overrideLoadingScreenArt", artid, gameid)
        end,

        loginFailed = function(element, message)
            print("EVENT::: loginFailed")
        end,


        beginLoading = function(element)
            print("EVENT::: beginLoading")
            -- Leaving the titlescreen to enter a game: drop the live metadata
            -- monitors for the page's games (they'll be re-established from
            -- refreshLobby when we return).
            lobby:SetVisibleGames({})
            if element.data.searchHandler ~= nil then
                TopBar.UninstallSearchHandler(element.data.searchHandler)
                element.data.searchHandler = nil
            end

            if m_loadingScreenArt ~= nil then
                if element.data.loadingScreen ~= nil then
                    element.data.loadingScreen:DestroySelf()
                    element.data.loadingScreen = nil
                end

                local loadingQuote = CodexQuotes.SelectQuote()

                -- Show an error with Retry/Cancel if the load stalls past this many seconds.
                -- The outer watcher panel must stay active (no "hidden" class) so its think
                -- keeps firing: SheetPanel.cs disables gameObject for any panel with hidden>=1,
                -- and SheetManager.cs only calls Think() on panels with activeInHierarchy.
                -- The visible error modal is a child with the "hidden" class, unhidden on stall.
                local STALL_TIMEOUT_SECONDS = 60
                local stallPanel
                stallPanel = gui.Panel {
                    floating = true,
                    halign = "center",
                    valign = "center",
                    width = "100%",
                    height = "100%",
                    bgimage = "panels/square.png",
                    bgcolor = "#00000000",
                    interactable = false,

                    data = {
                        elapsed = 0,
                        shown = false,
                    },

                    thinkTime = 1,
                    think = function(element)
                        if element.data.shown then return end
                        element.data.elapsed = element.data.elapsed + 1
                        if element.data.elapsed >= STALL_TIMEOUT_SECONDS then
                            element.data.shown = true
                            element.bgcolor = "#000000b0"
                            element.interactable = true
                            local modal = element:Get("stallModal")
                            if modal ~= nil then
                                modal:SetClass("hidden", false)
                            end
                        end
                    end,

                    gui.Panel {
                        id = "stallModal",
                        classes = { "framedPanel", "hidden" },
                        styles = {
                            Styles.Default,
                            Styles.Panel,
                        },
                        bgimage = true,
                        halign = "center",
                        valign = "center",
                        width = 640,
                        height = "auto",
                        minHeight = 320,
                        flow = "vertical",
                        vpad = 24,

                        gui.Label {
                            text = "Couldn't Load Game",
                            fontSize = 36,
                            bold = true,
                            width = "auto",
                            height = "auto",
                            halign = "center",
                            valign = "top",
                            color = "white",
                            tmargin = 12,
                        },

                        gui.Label {
                            text = "We couldn't reach the game server. Check your internet connection and try again.",
                            fontSize = 20,
                            width = "80%",
                            height = "auto",
                            halign = "center",
                            textAlignment = "center",
                            color = "white",
                            vmargin = 16,
                        },

                        gui.Panel {
                            width = "auto",
                            height = "auto",
                            halign = "center",
                            valign = "bottom",
                            flow = "horizontal",
                            bmargin = 12,

                            gui.Button {
                                text = "Retry",
                                halign = "center",
                                hmargin = 12,
                                click = function(btn)
                                    --Retrying a Local game whose data lives on
                                    --another computer would just recreate an
                                    --empty local db and stall again; leave and
                                    --explain instead.
                                    if GameHasNoLocalData(FindLobbyGame(m_loadingGameId)) then
                                        ShowTitlescreenMessageDialog(btn.root, OFFLINE_GAME_ELSEWHERE_TITLE, OFFLINE_GAME_ELSEWHERE_MESSAGE)
                                        dmhub.LeaveGame()
                                        return
                                    end
                                    local modal = stallPanel:Get("stallModal")
                                    if modal ~= nil then
                                        modal:SetClass("hidden", true)
                                    end
                                    stallPanel.bgcolor = "#00000000"
                                    stallPanel.interactable = false
                                    stallPanel.data.elapsed = 0
                                    stallPanel.data.shown = false
                                    if m_loadingGameId ~= nil then
                                        lobby:EnterGame(m_loadingGameId)
                                    end
                                end,
                            },

                            gui.Button {
                                text = "Cancel",
                                halign = "center",
                                hmargin = 12,
                                click = function(btn)
                                    dmhub.LeaveGame()
                                end,
                            },
                        },
                    },
                }

                local loadingScreen = gui.Panel {
                    classes = { "loadingScreen" },
                    width = ScaleDimensionsToFill(1920),
                    height = ScaleDimensionsToFill(1080),

                    imageLoaded = FitLoadingScreenArt,
                    halign = "center",
                    valign = "center",
                    floating = true,
                    bgimage = m_loadingScreenArt,
                    bgimageAlpha = "panels/gamescreen/loadingscreen4.png",
                    fadeAwayAndDie = function(element)
                        element:SetClass("dying", true)
                        element:ScheduleEvent("destroySelf", 0.4)
                    end,
                    destroySelf = function(element)
                        element:DestroySelf()
                    end,

                    styles = {
                        {
                            selectors = { "loadingScreen" },
                            bgcolor = "#ffffffff",
                            alphaThresholdFade = 0.1,
                            alphaThreshold = 1,
                        },

                        {
                            classes = { "loadingScreen", "create" },
                            bgcolor = "#ffffff00",
                            alphaThreshold = -0.1,
                            transitionTime = 0.3,
                        },
                        {
                            classes = { "loadingScreen", "dying" },
                            bgcolor = "#ffffff00",
                            alphaThreshold = -0.1,
                            transitionTime = 0.4,
                        },
                    },


                    CreateLoadingQuoteBanner(loadingQuote),

                    -- Viewport-sized container so the ProgressDice stays
                    -- in the visible screen area at any aspect ratio.
                    gui.Panel {
                        floating = true,
                        width = 1080 * (dmhub.screenDimensions.x / dmhub.screenDimensions.y),
                        height = 1080,
                        halign = "center",
                        valign = "center",

                        gui.ProgressDice{
                            floating = true,
                            halign = "right",
                            valign = "bottom",
                            hmargin = 28,
                            vmargin = 28,
                            width = 96,
                            height = 96,
                            thinkTime = 0.01,
                            think = function(element)
                                local progress = dmhub.gameLoadingProgress or 0
                                element:FireEventTree("progress", progress)
                            end,
                        },
                    },

                    stallPanel,
                }

                titlescreen:AddChild(loadingScreen)
                element.data.loadingScreen = loadingScreen
            end
        end,

        endLoading = function(element)
            print("EVENT::: endLoading")
            if element.data.loadingScreen ~= nil then
                element.data.loadingScreen:FireEvent("fadeAwayAndDie")
                element.data.loadingScreen = nil
            end
        end,

        returnFromGame = function(element)
            --make the loading screen show.
            element:FireEvent("beginLoading")
        end,

        returnFromGameComplete = function(element)
            element:FireEvent("endLoading")
        end,

        --Fired from C# via GameHarness.ShowTitlescreenError (e.g. the
        --malformed-game bounce). This used to be a print-only stub, so load
        --failures bounced back to the titlescreen with no visible
        --explanation.
        error = function(element, message)
            print("EVENT::: ERROR", message)
            if message ~= nil and message ~= "" then
                ShowTitlescreenMessageDialog(titlescreen, "Couldn't Load Game", message)
            end
        end,

        gui.Panel {
            width = 1920,
            height = 1080,
            halign = "center",
            valign = "center",
            flow = "vertical",
            --This panel's 'hidden' class IS whether the titlescreen content is on
            --screen, so g_storeBannerTitlescreenVisible is maintained right here
            --rather than inferred elsewhere -- the two can never disagree. The
            --store banner's resting die is a real 3D object, so it must not
            --outlive the titlescreen when we leave for a game; the reconcile
            --clears it immediately instead of leaving it to the cage's 0.5s think.
            --beginLoading covers the window where the loading screen is up but
            --this panel has not hidden yet (entering a game, and the first half of
            --returning from one -- returnFromGameComplete puts it back).
            beginLoading = function(element)
                g_storeBannerTitlescreenVisible = false
                element:FireEventTree("reconcileBannerDie")
            end,
            endLoading = function(element)
                element:SetClass("hidden", true)
                g_storeBannerTitlescreenVisible = false
                element:FireEventTree("reconcileBannerDie")
            end,
            returnFromGameComplete = function(element)
                element:SetClass("hidden", false)
                g_storeBannerTitlescreenVisible = true
                element:FireEventTree("reconcileBannerDie")
            end,
            gui.Panel {
                classes = { "background" },

                bgimage = "panels/backgrounds/delian-tomb-bg.png",
                bgcolor = 'white',

                autosizeimage = true,
                width = 1.05 * ScaleDimensionsToFill(1920),
                height = 1.05 * ScaleDimensionsToFill(1080),

                screenResized = function(element)
                    element.selfStyle.width = 1.05 * ScaleDimensionsToFill(1920)
                    element.selfStyle.height = 1.05 * ScaleDimensionsToFill(1080)
                end,

                halign = 'center',
                valign = 'center',

                floating = true,

                thinkTime = 0.01,
                think = function(element)
                    local x = clamp(resistanceCurve(element.parent.mousePoint.x - 0.5), -1, 1)
                    local y = clamp(resistanceCurve(-(element.parent.mousePoint.y - 0.5)), -1, 1)

                    x = x * 6
                    y = y * 6

                    if element.data.x == nil then
                        element.data.x = x
                        element.data.y = y
                    end

                    element.data.x = element.data.x * 0.9 + x * 0.1
                    element.data.y = element.data.y * 0.9 + y * 0.1


                    local t = math.min(1, element.aliveTime)

                    if element.data.endtime == nil and not element:HasClass("starting-screen") then
                        element.data.endtime = element.aliveTime
                    end

                    if element.data.endtime ~= nil then
                        local dt = element.aliveTime - element.data.endtime
                        t = math.max(0, 1 - dt / 2)
                        if t <= 0 then
                            element.thinkTime = nil
                        end
                    end

                    element.x = element.data.x * t
                    element.y = element.data.y * t
                end,

                gui.Panel {
                    classes = { "starting-screen" },
                    bgimage = "panels/backgrounds/delian-tomb-bg-blur.png",
                    bgcolor = 'white',
                    width = "100%",
                    height = "100%",
                    brightness = 0.3,
                    click = function(element)
                        element.root:FireEventTree("titlescreenClick")
                    end,
                    styles = {
                        {
                            selectors = { "starting-screen" },
                            opacity = 0,
                            transitionTime = 1,
                        },
                        {
                            opacity = 1,
                            transitionTime = 0.4,
                        },
                    },
                },
            },

            gui.Button {
                -- Scoped ThemeEngine cascade so the {button} class picks up
                -- @bg/@border/@fg tokens (matches the Dropdown pattern in this
                -- file). The parent titlescreen root still uses Styles.Default.
                styles = ThemeEngine.GetStyles("default", "default"),
                classes = { "hideOnStartingScreen", "hideOnSelectionScreen" },
                halign = "left",
                valign = "top",
                floating = true,
                text = "<<Back",
                width = "auto",
                height = "auto",
                pad = 6,
                borderBox = true,
                hmargin = 8,
                vmargin = 24,
                captureEscape = true,
                escape = function(element)
                    element:FireEvent("press")
                end,
                press = function(element)
                    SetTitlescreenState("selection-screen")
                end,
            },

            --top king panel
            gui.Panel {

                classes = { 'king-panel' },

                bgimage = true,

                width = "100%",
                height = "10%",

                flow = "horizontal",

                styles = {

                    {
                        classes = { 'king-panel' },
                        hidden = 1,
                    },

                    {
                        classes = { 'parent:starting-screen', 'king-panel' },
                        hidden = 0,
                    },

                    --hidden when a white label shows its own starting screen
                    {
                        classes = { 'king-panel', 'customStartingScreen' },
                        hidden = 1,
                        priority = 10,
                    },

                },

                --empty
                gui.Panel {


                    width = "30%",
                    height = "100%",


                },

                --top title "tactical heroic fantasy"
                gui.Panel {

                    bgimage = true,

                    width = "40%",
                    height = "100%",


                    gui.Panel {

                        bgimage = "panels/titlescreen/tacticaltext.png",
                        bgcolor = "white",

                        halign = "center",
                        valign = "bottom",
                        width = 1150 * 0.5,
                        height = 60 * 0.5,



                    },



                },


                --buttons
                gui.Panel {


                    width = "30%",
                    height = "100%",


                },


            },

            --draw steel king panel
            gui.Panel {

                classes = { 'king-panel' },


                width = "100%",
                height = "13%",

                styles = {

                    {
                        classes = { 'king-panel' },
                        hidden = 1,
                    },

                    {
                        classes = { 'parent:starting-screen', 'king-panel' },
                        hidden = 0,
                    },

                    --hidden when a white label shows its own starting screen
                    {
                        classes = { 'king-panel', 'customStartingScreen' },
                        hidden = 1,
                        priority = 10,
                    },

                },

                gui.Panel {

                    bgimage = "panels/titlescreen/drawsteeltext.png",
                    bgcolor = "white",

                    halign = "center",
                    valign = "bottom",
                    width = 1670 * 0.5,
                    height = 235 * 0.5,




                },


            },

            --codex and swords king panel
            gui.Panel {

                classes = { 'king-panel' },

                bgimage = true,

                width = "100%",
                height = "7%",

                flow = "horizontal",

                styles = {

                    {
                        classes = { 'king-panel' },
                        hidden = 1,
                    },

                    {
                        classes = { 'parent:starting-screen', 'king-panel' },
                        hidden = 0,
                    },

                    --hidden when a white label shows its own starting screen
                    {
                        classes = { 'king-panel', 'customStartingScreen' },
                        hidden = 1,
                        priority = 10,
                    },

                },

                gui.Panel {


                    width = "35%",
                    height = "100%",



                },

                gui.Panel {

                    bgimage = true,

                    width = "30%",
                    height = "100%",


                    gui.Panel {

                        bgimage = "panels/titlescreen/sword2.png",
                        bgcolor = "white",

                        halign = "right",

                        width = 304 * 0.5,
                        height = 177 * 0.5,



                    },

                    gui.Panel {

                        bgimage = "panels/titlescreen/codextext.png",
                        bgcolor = "white",

                        halign = "center",
                        width = 608 * 0.5,
                        height = 177 * 0.5,




                    },

                    gui.Panel {

                        bgimage = "panels/titlescreen/sword1.png",
                        bgcolor = "white",

                        halign = "left",

                        width = 304 * 0.5,
                        height = 177 * 0.5,



                    },



                },


                gui.Panel {


                    width = "35%",
                    height = "100%",



                },

            },

            --middle empty panel
            gui.Panel {


                width = "100%",
                height = "60%",



            },

            --bottom king panel
            gui.Panel {

                classes = { 'king-panel' },
                bgimage = true,

                width = "100%",
                height = "10%",

                flow = "horizontal",

                styles = {

                    {
                        classes = { 'king-panel' },
                        hidden = 1,
                    },

                    {
                        classes = { 'parent:starting-screen', 'king-panel' },
                        hidden = 0,
                    },


                },







            },

            gui.Panel {

                --eotwRow is also set on the children (SetClassTree below) so
                --the Player card can re-align itself for the three-card row.
                --Its cond never yields nil ("twoCardRow" is a placeholder) so
                --it cannot truncate the array before the banner class.
                classes = { 'king-panel', cond(EotwCardEnabled(), "eotwRow", "twoCardRow"), cond(g_devStorePreviewSetting:Get(), "makeRoomForShopBanner") },

                bgimage = true,
                --bgcolor = "white",

                --width lives in the styles below (not inline) so the
                --makeRoomForShopBanner variant can narrow it; inline
                --properties always override styles.
                height = 700,

                floating = true,

                halign = "center",
                valign = "center",

                --When the store banner is shown at the bottom of the screen,
                --pull the Director/Player cards closer together, shrink them
                --a little, and shift them to make room for it.
                multimonitor = { "dev:storepreview" },
                monitor = function(element)
                    element:SetClass("makeRoomForShopBanner", g_devStorePreviewSetting:Get())
                    element:SetClassTree("eotwRow", EotwCardEnabled())
                end,

                styles = {

                    {
                        classes = { 'king-panel' },
                        hidden = 1,
                        width = 1200,
                    },

                    {
                        classes = { 'parent:selection-screen', 'king-panel' },
                        hidden = 0,
                    },

                    --hidden when a white label shows its own front page here
                    --(CodexFrontPage.UseCustom)
                    {
                        classes = { 'king-panel', 'customFrontPage' },
                        hidden = 1,
                        priority = 10,
                    },

                    {
                        classes = { 'king-panel', 'makeRoomForShopBanner' },
                        width = g_selectionCardsBannerWidth,
                        scale = g_selectionCardsBannerScale,
                        y = g_selectionCardsBannerY,
                    },

                    --Three-card row (Encounter of the Week enabled). Listed
                    --after the banner variant so it wins over it.
                    {
                        classes = { 'king-panel', 'eotwRow' },
                        width = g_eotwRowWidth,
                        scale = g_eotwRowScale,
                    },

                    {
                        classes = { 'king-panel', 'eotwRow', 'makeRoomForShopBanner' },
                        width = g_eotwRowWidth,
                        scale = g_eotwRowScale,
                        y = g_eotwRowBannerY,
                    },


                },

                gui.Panel {

                    bgimage = "panels/titlescreen/directorsselect.png",
                    bgcolor = "white",
                    width = 500,
                    height = 700,

                    floating = true,

                    halign = "left",
                    valign = "center",


                    border = 1.5,
                    borderColor = "white",
                    cornerRadius = 2,

                    flow = "vertical",

                    classes = { "directorsselectsparent" },
                    styles = {
                        {
                            selectors = { "directorsselectsparent", "hover" },
                            --scale = 1.015,
                            transitionTime = 0.12,
                            imageRect = { x1 = 0.02, x2 = 0.98, y1 = 0.02, y2 = 0.98 },
                        }
                    },

                    hover = function ()
                    
                        audio.FireSoundEvent("Mouse.Hover")

                    end,

                    click = function(element)
                        OpenGames(true)
                    end,

                    gui.Panel {

                        bgimage = true,

                        height = "85%",
                        width = "100%",

                    },

                    gui.Panel {

                        bgimage = true,

                        height = "15%",
                        width = "100%",

                        gui.Panel {

                            bgimage = "panels/titlescreen/button.png",
                            bgcolor = "white",

                            height = 131 * 0.6,
                            width = 632 * 0.6,

                            halign = "center",
                            valign = "bottom",

                            bmargin = 3,

                            


                            gui.Label {

                                text = "DIRECTOR",
                                fontSize = 30,
                                fontFace = "newzald",
                                color = "white",
                                halign = "center",
                                valign = "center",
                                textAlignment = "center",
                                y = 5,
                                width = "auto",
                            }

                        }

                    }



                },

                gui.Panel {

                    bgimage = "panels/titlescreen/playersselect.png",
                    bgcolor = "white",
                    width = 500,
                    height = 700,

                    floating = true,

                    --halign lives in styles: centred in the three-card row.
                    valign = "center",


                    border = 1.5,
                    borderColor = "white",
                    cornerRadius = 2,

                    hover = function ()
                        audio.FireSoundEvent("Mouse.Hover")
                    end,

                    click = function(element)
                        OpenGames(false)
                    end,

                    flow = "vertical",

                    classes = { "playersselectparent", cond(EotwCardEnabled(), "eotwRow") },
                    styles = {
                        {
                            selectors = { "playersselectparent" },
                            halign = "right",
                        },
                        {
                            selectors = { "playersselectparent", "eotwRow" },
                            halign = "center",
                        },
                        {
                            selectors = { "playersselectparent", "hover" },
                            --scale = 1.015,
                            transitionTime = 0.12,
                            imageRect = { x1 = 0.02, x2 = 0.98, y1 = 0.02, y2 = 0.98 },
                        },
                    },

                    gui.Panel {

                        bgimage = true,

                        height = "85%",
                        width = "100%",

                    },

                    gui.Panel {

                        bgimage = true,

                        height = "15%",
                        width = "100%",



                        gui.Panel {

                            bgimage = "panels/titlescreen/button.png",
                            bgcolor = "white",

                            height = 131 * 0.6,
                            width = 632 * 0.6,

                            halign = "center",
                            valign = "bottom",

                            bmargin = 3,

                            gui.Label {

                                text = "PLAYER",
                                fontSize = 30,
                                fontFace = "newzald",
                                color = "white",
                                width = "auto",
                                halign = "center",
                                valign = "center",
                                textAlignment = "center",
                                y = 5,
                            }

                        }

                    }



                },


                --Encounter of the Week card: the third card of the row,
                --matching Director and Player. Everything else about the mode
                --lives in EncounterOfTheWeek.lua -- this card just opens its
                --screen. The 'collapsed' cond is listed last so a nil (card
                --shown) cannot truncate the classes array.
                gui.Panel {

                    id = "eotwTitlescreenLink",

                    bgimage = g_customCampaignOption.coverart,
                    bgcolor = "white",
                    width = 500,
                    height = 700,

                    floating = true,

                    halign = "right",
                    valign = "center",

                    border = 1.5,
                    borderColor = "white",
                    cornerRadius = 2,

                    flow = "vertical",

                    classes = { "eotwselectparent", cond(EotwCardEnabled(), nil, "collapsed") },
                    --imageRect lives in styles (not inline) so the hover
                    --zoom can override it; inline properties beat styles.
                    styles = {
                        {
                            selectors = { "eotwselectparent" },
                            imageRect = { x1 = g_eotwCardX1, x2 = g_eotwCardX2, y1 = 0, y2 = 1 },
                        },
                        {
                            selectors = { "eotwselectparent", "hover" },
                            transitionTime = 0.12,
                            imageRect = {
                                x1 = g_eotwCardX1 + 0.02 * g_eotwCardCrop,
                                x2 = g_eotwCardX2 - 0.02 * g_eotwCardCrop,
                                y1 = 0.02,
                                y2 = 0.98,
                            },
                        },
                    },

                    hover = function()
                        audio.FireSoundEvent("Mouse.Hover")
                    end,

                    click = function(element)
                        audio.FireSoundEvent("Mouse.Click")
                        local eotw = rawget(_G, "EncounterOfTheWeek")
                        if eotw ~= nil then
                            eotw.ShowScreen()
                        end
                    end,

                    gui.Panel {

                        bgimage = true,

                        height = "85%",
                        width = "100%",

                        --Admins only: which game server the town and new EotW games
                        --use (see EotwRoster.UseStaging; everyone else is always on
                        --release). Takes effect the next time the town opens.
                        gui.Dropdown {
                            classes = cond(dmhub.isAdminAccount, {}, { "collapsed" }),
                            width = 200,
                            height = 30,
                            fontSize = 16,
                            halign = "right",
                            valign = "top",
                            tmargin = 8,
                            rmargin = 8,
                            options = {
                                { id = "release", text = "Release server" },
                                { id = "staging", text = "Staging server" },
                            },
                            idChosen = "release",
                            --Dropdowns open on press and have no click handler, so
                            --the click would bubble to the card and enter EotW.
                            --Handling it here swallows it.
                            click = function() end,
                            --The open menu takes its styles from the nearest ancestor
                            --with `styles`, here the card, which has no dropdown menu
                            --rules. Carry the theme here so the menu is styled.
                            styles = ThemeEngine.GetStyles(),
                            create = function(element)
                                ---@cast element Dropdown
                                ThemeEngine.OnThemeChanged(mod, function()
                                    if element.valid then
                                        element.styles = ThemeEngine.GetStyles()
                                    end
                                end)
                                local chosen = dmhub.GetSettingValue("eotw:server")
                                if chosen == "staging" and element.idChosen ~= "staging" then
                                    element.idChosen = "staging"
                                end
                            end,
                            change = function(element)
                                ---@cast element Dropdown
                                if dmhub.GetSettingValue("eotw:server") ~= element.idChosen then
                                    dmhub.SetSettingValue("eotw:server", element.idChosen)
                                end
                            end,
                        },

                        --How many players are in Blackbottom right now, read over
                        --HTTP so being on the titlescreen does not count you as in
                        --town. Collapsed until the first answer, and while nobody is there.
                        gui.Label {
                            classes = { "collapsed" },
                            bgimage = true,
                            bgcolor = "#000000aa",
                            cornerRadius = 4,
                            fontSize = 20,
                            fontFace = "newzald",
                            color = "white",
                            width = "auto",
                            height = "auto",
                            hpad = 12,
                            vpad = 4,
                            borderBox = true,
                            halign = "center",
                            valign = "bottom",
                            bmargin = 10,
                            text = "",

                            data = { fetching = false },

                            create = function(element)
                                element:FireEvent("think")
                            end,

                            --An admin switched servers: show that town's count.
                            multimonitor = { "eotw:server" },
                            monitor = function(element)
                                element.data.fetching = false
                                element:SetClass("collapsed", true)
                                element:FireEvent("think")
                            end,

                            thinkTime = 60,
                            think = function(element)
                                local roster = rawget(_G, "EotwRoster")
                                if element.data.fetching or roster == nil or not EotwCardEnabled() then
                                    return
                                end
                                element.data.fetching = true
                                local server = dmhub.GetSettingValue("eotw:server")
                                roster.FetchHeadcount(function(count)
                                    if mod.unloaded or not element.valid or server ~= dmhub.GetSettingValue("eotw:server") then
                                        return
                                    end
                                    element.data.fetching = false
                                    if count == nil then
                                        --keep the last good count through a failed poll.
                                        return
                                    end
                                    element:SetClass("collapsed", count < 1)
                                    element.text = string.format("%d adventurer%s in Blackbottom", count, cond(count == 1, "", "s"))
                                end)
                            end,
                        },

                    },

                    gui.Panel {

                        bgimage = true,

                        height = "15%",
                        width = "100%",

                        gui.Panel {

                            bgimage = "panels/titlescreen/button.png",
                            bgcolor = "white",

                            height = 131 * 0.6,
                            width = 632 * 0.6,

                            halign = "center",
                            valign = "bottom",

                            bmargin = 3,

                            gui.Label {

                                text = "ENCOUNTER OF THE WEEK",
                                fontSize = 30,
                                fontFace = "newzald",
                                color = "white",
                                width = "auto",
                                halign = "center",
                                valign = "center",
                                textAlignment = "center",
                                y = 5,
                            }

                        }

                    }

                },
            },

            --Store banner across the bottom of the selection screen. Plain
            --white placeholder for now until real advertising art is ready.
            --Gated behind the same dev:storepreview flag as the rest of the
            --shop UI; the Director/Player card container above makes room for
            --it (makeRoomForShopBanner) under the same gate.
            gui.Panel {

                --'storeBannerZoom' drives the hover zoom below; it is listed
                --before the cond so a nil (storepreview on) can't truncate the
                --array and drop it. eotwRow (three-card row: wider banner) never
                --yields nil, so it can sit before the collapsed cond.
                classes = { 'king-panel', 'shop-banner', 'storeBannerZoom', cond(EotwCardEnabled(), "eotwRow", "twoCardRow"), cond(g_devStorePreviewSetting:Get(), nil, "collapsed") },

                bgimage = g_storeBannerDefaultArt,
                bgcolor = "white",

                --The banner art currently committed to our own bgimage (or
                --being faded to). Used to skip no-op fades when the newly
                --seeded set maps to the art already showing (e.g. two
                --consecutive sets that both fall back to the default art).
                data = { bannerArt = g_storeBannerDefaultArt },

                --The rollable d10 seeded a new dice set (fired up from the
                --cage via FireEventOnParents): cross-fade the banner art to
                --that set's banner, when it has one and it isn't already up.
                storeBannerSetSeeded = function(element, item)
                    local art = g_storeBannerArtByAsset[tostring(item.assetid)] or g_storeBannerDefaultArt
                    if art == element.data.bannerArt then
                        return
                    end
                    element.data.bannerArt = art
                    element:FireEventTree("storeBannerArtChanged", art)
                end,

                borderWidth = 1.5,
                borderColor = "white",


                --width lives in the styles below so the three-card row can
                --widen it; inline properties always override styles.
                height = g_selectionBannerHeight,

                floating = true,

                halign = "center",
                valign = "bottom",
                bmargin = 60,

                --eotwRow is set on the whole tree so the cross-fade art layer
                --crops the same way as the banner's own art.
                multimonitor = { "dev:storepreview" },
                monitor = function(element)
                    element:SetClass("collapsed", not g_devStorePreviewSetting:Get())
                    element:SetClassTree("eotwRow", EotwCardEnabled())
                end,

                --The whole banner is a button into the store. A click anywhere on
                --it (background, the STORE button, or a tap on the showcase dice)
                --bubbles here and opens the shop, hosted on the titlescreen root
                --the same way CodexTitleBar's OpenShopScreen does at the title
                --screen. Dragging a showcase die fires beginDrag/drag (never
                --click), so spinning the dice does NOT open the store. The
                --rollable d10 on the right has its own click handler (a click
                --rolls it), so it never opens the store either.
                hover = function(element)
                    audio.FireSoundEvent("Mouse.Hover")
                end,

                click = function(element)
                    track("shopTitleBannerClick", {})
                    audio.FireSoundEvent("Mouse.Click")
                    titlescreen:AddChild(CreateShopScreen{ titlescreen = titlescreen, inventory = false })
                end,

                styles = {

                    {
                        classes = { 'king-panel' },
                        hidden = 1,
                    },

                    {
                        classes = { 'parent:selection-screen', 'king-panel' },
                        hidden = 0,
                    },

                    --hidden when a white label shows its own front page here
                    --(CodexFrontPage.UseCustom)
                    {
                        classes = { 'king-panel', 'customFrontPage' },
                        hidden = 1,
                        priority = 10,
                    },

                    --Hover zoom, mirroring the Director/Player cards: inset the
                    --bgimage UVs a touch so the art scales up to fill, eased over
                    --a short transition. Only the background art zooms; the dice,
                    --gradient and border are unaffected.
                    {
                        selectors = { "storeBannerZoom", "hover" },
                        transitionTime = 0.12,
                        imageRect = { x1 = 0.02, x2 = 0.98, y1 = 0.02, y2 = 0.98 },
                    },

                    { selectors = { "shop-banner" }, width = g_selectionBannerWidth },

                    --Three-card row: as wide as the row, art cropped (not
                    --stretched) to the wider shape.
                    {
                        selectors = { "shop-banner", "eotwRow" },
                        width = g_selectionBannerEotwWidth,
                        imageRect = g_storeBannerEotwRect,
                    },
                    {
                        selectors = { "storeBannerZoom", "eotwRow", "hover" },
                        transitionTime = 0.12,
                        imageRect = g_storeBannerEotwHoverRect,
                    },
                },

                --Cross-fade art layer: a full-banner floating panel sitting
                --over the banner's own bgimage and under everything else on
                --the banner (first child = drawn behind all later siblings).
                --On a set change the incoming art loads here at opacity 0
                --(invisible panels still load their bgimage, so this doubles
                --as a preload), fades in over the outgoing art, and once
                --fully opaque is committed to the banner's own bgimage --
                --identical pixels, so releasing this layer afterwards causes
                --no visible change regardless of how the opacity eases back.
                gui.Panel{
                    --eotwRow from the start, matching the banner: without it
                    --the layer stretches the art instead of cropping it, and
                    --the image jumps when the fade commits.
                    classes = { "storeBannerFadeLayer", cond(EotwCardEnabled(), "eotwRow", nil) },
                    floating = true,
                    interactable = false,
                    width = "100%",
                    height = "100%",
                    halign = "center",
                    valign = "center",
                    bgimage = g_storeBannerDefaultArt,
                    bgcolor = "white",
                    --No gradient: the layer must draw exactly like the
                    --banner's own bgimage, or the fade is not a true
                    --cross-fade and the commit visibly jumps.

                    --fadeSeq stamps each art change; the scheduled fade
                    --begin/commit events carry the stamp and bail when a
                    --newer change has superseded them, so a stale commit can
                    --never overwrite a newer fade's art.
                    data = { art = nil, fadeSeq = 0 },

                    styles = {
                        { selectors = { "storeBannerFadeLayer" }, opacity = 0 },
                        {
                            selectors = { "storeBannerFadeLayer", "bannerFadeIn" },
                            opacity = 1,
                            transitionTime = 0.6,
                        },
                        --Track the banner's hover zoom (storeBannerZoom above)
                        --so the two art layers stay pixel-aligned when a fade
                        --crosses a hover.
                        {
                            selectors = { "storeBannerFadeLayer", "parent:hover" },
                            transitionTime = 0.12,
                            imageRect = { x1 = 0.02, x2 = 0.98, y1 = 0.02, y2 = 0.98 },
                        },
                        --Three-card row: the same crop as the banner's own art.
                        {
                            selectors = { "storeBannerFadeLayer", "eotwRow" },
                            imageRect = g_storeBannerEotwRect,
                        },
                        {
                            selectors = { "storeBannerFadeLayer", "eotwRow", "parent:hover" },
                            transitionTime = 0.12,
                            imageRect = g_storeBannerEotwHoverRect,
                        },
                    },

                    storeBannerArtChanged = function(element, art)
                        element.data.art = art
                        element.data.fadeSeq = element.data.fadeSeq + 1
                        --Snap invisible and swap in the new art while
                        --transparent, then start the fade a beat later so the
                        --texture has a few frames to decode (a same-frame
                        --swap-and-show can flash stale white).
                        element:SetClass("bannerFadeIn", false)
                        element.bgimage = art
                        element:ScheduleEvent("bannerFadeBegin", 0.1, element.data.fadeSeq)
                    end,

                    bannerFadeBegin = function(element, seq)
                        if seq ~= element.data.fadeSeq then
                            return
                        end
                        element:SetClass("bannerFadeIn", true)
                        --Commit shortly after the 0.6s opacity transition
                        --has landed.
                        element:ScheduleEvent("bannerFadeCommit", 0.7, seq)
                    end,

                    bannerFadeCommit = function(element, seq)
                        if seq ~= element.data.fadeSeq then
                            return
                        end
                        --Fully opaque: commit the art to the banner's own
                        --bgimage (already decoded here, so no load flash)
                        --and release this layer back to invisible.
                        local banner = element.parent
                        if banner ~= nil and banner.valid then
                            banner.bgimage = element.data.art
                        end
                        element:SetClass("bannerFadeIn", false)
                    end,
                },

                gui.Panel{
                    halign = "left",
                    width = "30%",
                    height = "100%",

                    flow = "vertical",
                    --Mini dice showcase: two independent spinning preview dice
                    --arranged as an arc -- Noxa forward and centered (the larger
                    --die), Circle of Spring smaller, up-and-right, and drawn behind
                    --it. Both idle-spin and can be grabbed to spin (see
                    --MakeStoreBannerDie). The container is transparent; the
                    --floating dice are allowed to sit within it.
                    gui.Panel{
                        width = "100%",
                        height = "60%",
                        valign = "center",
                        clip = false,

                        --Back die first so it draws behind the front die.
                        --Tucked in close to the larger front die and a little
                        --lower, so the two overlap and the front die reads as
                        --sitting in front of it.
                        MakeStoreBannerDie{
                            assetid = g_storeBannerDiceCircleOfSpring,
                            size = 123,
                            halign = "center",
                            valign = "center",
                            x = 42,
                            y = -13,
                        },
                        MakeStoreBannerDie{
                            assetid = g_storeBannerDiceNoxa,
                            size = 173,
                            halign = "center",
                            valign = "center",
                            x = -27,
                            y = 15,
                        },
                    },
                    gui.Label{
                        valign = "bottom",
                        halign = "center",
                        width = "auto",
                        height = "auto",
                        fontSize = 24,
                        fontFace = "book",
                        text = "5 NEW DICE!",
                        bmargin = 8,
                    },
                },

                --Store button: a labelled affordance styled like the
                --DIRECTOR/PLAYER card buttons (panels/titlescreen/button.png at
                --the same 0.6 scale). It has no click of its own -- a click here
                --bubbles up to the banner's click above (which opens the store),
                --so there is a single open-store handler and no double-open.
                gui.Panel{
                    floating = true,
                    bgimage = "panels/titlescreen/button.png",
                    bgcolor = "white",
                    height = 131 * 0.6,
                    width = 632 * 0.6,
                    halign = "center",
                    valign = "bottom",
                    hmargin = 28,
                    bmargin = 0,

                    gui.Label{
                        text = "STORE",
                        fontSize = 30,
                        fontFace = "newzald",
                        color = "white",
                        halign = "center",
                        valign = "center",
                        textAlignment = "center",
                        y = 5,
                        width = "auto",
                        interactable = false,
                    },
                },

                --Rollable d10 in the black gradient area on the right: a real
                --3D die resting on an invisible dice-preview cage. Starts in a
                --random on-sale dice set; click or drag throws a full-screen
                --roll, and each roll rotates to the next live-store set.
                MakeStoreBannerRollDie(),

            },

            gui.Panel {


                classes = { 'king-panel' },

                flow = "vertical",

                width = 1900,
                height = 980,

                valign = "center",
                halign = "center",
                floating = true,
                styles = {

                    {
                        classes = { 'king-panel' },
                        hidden = 1,
                    },

                    {
                        classes = { 'parent:games-screen', 'king-panel' },
                        hidden = 0,
                    },


                },

                gui.Panel {

                    width = "100%",
                    height = "8%",


                },


                gui.Panel {

                    bgimage = true,
                    bgcolor = "clear",
                    width = "100%",
                    height = "88%",
                    halign = "center",

                    flow = "horizontal",

                    (function()
                        -- Heroes column extras layered on top of the base
                        -- theme via MergeStyles. Mirrors the Campaigns column
                        -- pattern: shared header-icon rule + per-card VIEW
                        -- button rules + banner rules. Re-themes live via
                        -- the column's OnThemeChanged below.
                        local m_heroesExtras = {
                            -- + icon in the HEROES header strip (mirror of
                            -- Campaigns' headerActionIcon rule; we redefine
                            -- here because we're a separate cascade root).
                            {
                                selectors = { "panel", "headerActionIcon" },
                                bgcolor = "@fg",
                            },
                            {
                                selectors = { "panel", "headerActionIcon", "parent:hover" },
                                bgcolor = "@fgInverse",
                            },
                            -- VIEW button on each hero card: same scheme as
                            -- PLAY CAMPAIGN -- button.png (narrow variant)
                            -- multiplied by @fg, label in @fgStrong for
                            -- contrast against the dark button center.
                            {
                                selectors = { "panel", "viewHeroButton" },
                                bgcolor = "@fg",
                            },
                            {
                                selectors = { "label", "viewHeroLabel" },
                                color = "@fgStrong",
                            },
                            -- "Playing in Campaign" banner: dark themed
                            -- surface with a strong title and accent-colored
                            -- campaign name. @info reads warm-gold in default
                            -- (close to the legacy #bc9b7b) and adapts.
                            {
                                selectors = { "panel", "playingInCampaignBanner" },
                                bgcolor = "@bgAlt",
                            },
                            {
                                selectors = { "label", "playingInCampaignBannerTitle" },
                                color = "@fgStrong",
                            },
                            {
                                selectors = { "label", "playingInCampaignBannerName" },
                                color = "@info",
                            },
                        }

                        --Hero paging state. The list panel works out the page
                        --count on each refresh; the pager shows it.
                        local m_numHeroPages = 1
                        ---@type Panel|nil
                        local m_heroList = nil
                        ---@type Panel|nil
                        local m_heroPager = nil

                        --The stored page clamped to the pages that exist now: the
                        --setting persists and heroes can be deleted.
                        local function CurrentHeroPage()
                            return clamp(round(g_heroPageSetting:Get()), 1, m_numHeroPages)
                        end

                        return gui.Panel {
                        classes = { "hideOnDirector" },

                        -- Scoped ThemeEngine cascade for the Heroes column,
                        -- mirrors the Campaigns column. Catches the HEROES
                        -- header strip and the page of 8 hero cards below.
                        styles = ThemeEngine.MergeStyles(m_heroesExtras),

                        bgimage = true,
                        bgcolor = "clear",
                        width = "44%",
                        height = "100%",
                        halign = "center",

                        flow = "vertical",

                        -- Live re-theming: MergeStyles is a one-shot
                        -- snapshot; subscribe so the column recolors when
                        -- the active theme/scheme changes.
                        create = function(element)
                            ThemeEngine.OnThemeChanged(mod, function()
                                if element.valid then
                                    element.styles = ThemeEngine.MergeStyles(m_heroesExtras)
                                end
                            end)
                        end,

                        gui.Panel {

                            width = "100%",
                            height = "15%",

                            flow = "horizontal",

                            gui.Label {

                                text = "HEROES",
                                fontSize = 70,
                                fontFace = "book",

                                halign = "center",
                                valign = "center",
                                textAlignment = "center",

                                width = "85%",
                                height = "100%",

                                flow = "horizontal",

                                --add hero button.
                                gui.Button {
                                    width = 48,
                                    height = 48,
                                    halign = "right",
                                    valign = "center",
                                    beveledcorners = true,
                                    cornerRadius = 8,
                                    y = -10,

                                    hover = function(element)
                                        gui.Tooltip("Create a Hero")(element)
                                    end,

                                    press = CreateHero,

                                    gui.Panel {
                                        -- See Campaigns column: headerActionIcon
                                        -- class supplies @fg rest / @fgInverse
                                        -- hover via the Heroes column's
                                        -- MergeStyles extras.
                                        classes = { "headerActionIcon" },
                                        width = "80%",
                                        height = "80%",
                                        halign = "center",
                                        valign = "center",
                                        bgimage = "ui-icons/Plus.png",
                                    },

                                },

                                --FS import button.
                                gui.Button {
                                    width = 48,
                                    height = 48,
                                    halign = "right",
                                    valign = "center",
                                    beveledcorners = true,
                                    cornerRadius = 8,
                                    text = "FS",
                                    fontSize = 30,
                                    y = -10,

                                    hover = function(element)
                                        gui.Tooltip("Import a Hero from Forge Steel")(element)
                                    end,

                                    press = ImportForgeSteel,
                                },

                                --Codex JSON import button.
                                gui.Button {
                                    width = 48,
                                    height = 48,
                                    halign = "right",
                                    valign = "center",
                                    beveledcorners = true,
                                    cornerRadius = 8,
                                    y = -10,

                                    hover = function(element)
                                        gui.Tooltip("Import a Hero from a Codex JSON file")(element)
                                    end,

                                    press = ImportCodexJson,

                                    gui.Panel {
                                        classes = { "headerActionIcon" },
                                        width = "70%",
                                        height = "70%",
                                        halign = "center",
                                        valign = "center",
                                        bgimage = "game-icons/cloud-upload.png",
                                    },
                                },
                            }
                        },


                        gui.Panel {
                            flow = "horizontal",
                            wrap = true,
                            width = "100%",
                            height = "auto",

                            styles = {
                                {
                                    selectors = { "parentHover" },
                                    hidden = 1,
                                },
                                {
                                    selectors = { "parent:hover", "parentHover" },
                                    hidden = 0,
                                },
                            },

                            lobbyGameLoaded = function(element)
                                element.monitorGame = "/characters"
                                element:FireEvent("refreshGame")
                            end,

                            --the same thing, on the other way in: returning from a
                            --game. This fires from inside the EnterLobbyGame callback
                            --(see startMonitoring), i.e. once the lobby game really is
                            --the current game, which is the only point at which
                            --dmhub.GetAllCharacters() is guaranteed to be the lobby's
                            --roster rather than the campaign's.
                            returnFromGameComplete = function(element)
                                element:FireEvent("lobbyGameLoaded")
                            end,

                            refreshGame = function(element)
                                --In a campaign, GetAllCharacters() is the campaign's
                                --roster, not the lobby's (see startMonitoring), and the
                                --title screen is hidden; refreshLobby still fans out on
                                --every game-info revision, which cost ~30 ms per bump
                                --in a game with 1500 characters. returnFromGameComplete
                                --refreshes the list on the way back.
                                if dmhub.inGame and not dmhub.isLobbyGame then
                                    return
                                end
                                local chars = LobbyHeroes()
                                local games = lobby.games
                                m_numHeroPages = math.max(1, math.ceil(#chars / HEROES_PER_PAGE))

                                --The slots index into this page's slice of the roster.
                                local base = (CurrentHeroPage() - 1) * HEROES_PER_PAGE
                                local pageChars = {}
                                for i = 1, HEROES_PER_PAGE do
                                    pageChars[i] = chars[base + i]
                                end
                                element:FireEventTree("characters", pageChars, games)

                                if m_heroPager ~= nil and m_heroPager.valid then
                                    m_heroPager:FireEventTree("refreshHeroPages", CurrentHeroPage(), m_numHeroPages)
                                end
                            end,

                            beginLoading = function(element)
                                element.monitorGame = nil
                            end,

                            returnFromGame = function(element)
                                --start the lobby game now: the engine holds it until the
                                --game being left has been torn down.
                                element:FireEvent("startMonitoring")
                            end,

                            startMonitoring = function(element)
                                --NOTE: do not set monitorGame here. Until this callback
                                --runs the campaign we just left is still the current
                                --game, and a live /characters monitor refreshes this
                                --list from dmhub.GetAllCharacters() -- which enumerates
                                --the current game -- filling the hero slots with the
                                --campaign's monsters and NPCs. The monitor is
                                --established in returnFromGameComplete instead.
                                lobby:EnterLobbyGame(function()
                                    print("LOBBYGAME:: ENTERED!")
                                    g_titlescreen:FireEventTree("returnFromGameComplete")
                                    --Hero modules may have been added or switched off elsewhere.
                                    HeroModules.SyncLobby()
                                end)
                            end,

                            refreshLobby = function(element)
                                element:FireEvent("refreshGame")
                            end,

                            create = function(element)
                                m_heroList = element
                            end,


                            MakeHeroPanel(1),
                            MakeHeroPanel(2),
                            MakeHeroPanel(3),
                            MakeHeroPanel(4),
                            MakeHeroPanel(5),
                            MakeHeroPanel(6),
                            MakeHeroPanel(7),
                            MakeHeroPanel(8),
                        },

                        --Hero paging panel: same look as the CAMPAIGNS one, under
                        --the right edge of the hero cards. Hidden with one page.
                        gui.Panel {
                            styles = ThemeEngine.GetStyles(),
                            classes = {"bgAlt", "hidden"},
                            floating = true,
                            minWidth = 100,
                            width = "auto",
                            height = 60,
                            flow = "horizontal",
                            halign = "right",
                            valign = "bottom",
                            y = 68,
                            opacity = 0.8,

                            create = function(element)
                                m_heroPager = element
                            end,

                            refreshHeroPages = function(element, page, numPages)
                                element:SetClass("hidden", numPages <= 1)
                            end,

                            gui.Button {
                                classes = {"pagingArrow", "sizeL"},
                                valign = "center",
                                halign = "center",
                                refreshHeroPages = function(element, page, numPages)
                                    element:SetClass("hidden", page <= 1)
                                end,
                                press = function(element)
                                    g_heroPageSetting:Set(CurrentHeroPage() - 1)
                                    if m_heroList ~= nil and m_heroList.valid then
                                        m_heroList:FireEvent("refreshGame")
                                    end
                                end,
                            },

                            gui.Label {
                                textAlignment = "center",
                                width = "auto",
                                minWidth = 60,
                                height = 50,
                                fontSize = 20,
                                halign = "center",
                                valign = "center",
                                refreshHeroPages = function(element, page, numPages)
                                    element.text = string.format("Page\n%d/%d", page, numPages)
                                end,
                            },

                            gui.Button {
                                classes = {"pagingArrow", "right", "sizeL"},
                                halign = "center",
                                valign = "center",
                                refreshHeroPages = function(element, page, numPages)
                                    element:SetClass("hidden", page >= numPages)
                                end,
                                press = function(element)
                                    g_heroPageSetting:Set(CurrentHeroPage() + 1)
                                    if m_heroList ~= nil and m_heroList.valid then
                                        m_heroList:FireEvent("refreshGame")
                                    end
                                end,
                            },
                        },
                    }
                    end)(),

                    gui.Panel {

                        bgimage = true,
                        bgcolor = "clear",
                        width = "6%",
                        height = "100%",
                        halign = "center",

                        flow = "vertical",


                    },

                    (function()
                        -- Column-scoped extras layered on top of the base
                        -- theme via MergeStyles. The gameid invite-code pill
                        -- in MakeGamePanel adopts these (4 instances; class
                        -- routing lets them re-theme live via the column's
                        -- OnThemeChanged below rather than each pill carrying
                        -- its own subscription).
                        local m_campaignsExtras = {
                            -- Pill background: @surfaceLinear matches the
                            -- framedPanel sheen (closest theme analogue to the
                            -- legacy rich-black gradient). @border for the
                            -- frame, @fg for the text.
                            {
                                selectors = { "label", "gameIdPill" },
                                color = "@fg",
                                borderColor = "@border",
                                gradient = "@surfaceLinear",
                            },
                            -- App icon inside the pill: tinted to @fg so it
                            -- matches the pill text.
                            {
                                selectors = { "panel", "gameIdPillIcon" },
                                bgcolor = "@fg",
                            },
                            -- + / search icons in the CAMPAIGNS header.
                            -- These need an explicit class so the rule beats
                            -- the base {panel} rule (DefaultStyles.lua:223)
                            -- on specificity -- otherwise the icon paints
                            -- @bg (same as the button background) and reads
                            -- invisible at rest.
                            {
                                selectors = { "panel", "headerActionIcon" },
                                bgcolor = "@fg",
                            },
                            {
                                selectors = { "panel", "headerActionIcon", "parent:hover" },
                                bgcolor = "@fgInverse",
                            },
                            -- PLAY CAMPAIGN button on each game card: the
                            -- panels/titlescreen/button.png texture is
                            -- multiplied by @fg so it tints with the active
                            -- scheme. The button.png has a dark center
                            -- (designed for light text), so the label sits
                            -- on top in @fgStrong (the lightest foreground
                            -- token) -- @fgInverse would be near-black-on-
                            -- dark and disappear. Hover/press brightness
                            -- multipliers stay on the panel itself.
                            {
                                selectors = { "panel", "playCampaignButton" },
                                bgcolor = "@fg",
                            },
                            {
                                selectors = { "label", "playCampaignLabel" },
                                color = "@fgStrong",
                            },
                        }

                        return gui.Panel {

                        -- Scoped ThemeEngine cascade for the Campaigns
                        -- column: themes the CAMPAIGNS header strip and the
                        -- 4 game cards (MakeGamePanel) below. The
                        -- titlescreen root above us is still legacy
                        -- Styles.Default; this root catches everything in
                        -- the column without altering anything else.
                        styles = ThemeEngine.MergeStyles(m_campaignsExtras),

                        width = "44%",
                        height = "100%",
                        halign = "center",

                        flow = "vertical",

                        -- Live re-theming: MergeStyles is a one-shot
                        -- snapshot; subscribe so the column recolors when
                        -- the active theme/scheme changes. Guard with
                        -- .valid so the callback no-ops if the column has
                        -- been destroyed.
                        create = function(element)
                            element:FireEvent("think")
                            ThemeEngine.OnThemeChanged(mod, function()
                                if element.valid then
                                    element.styles = ThemeEngine.MergeStyles(m_campaignsExtras)
                                end
                            end)
                        end,

                        data = {
                            updateid = -1,
                        },

                        -- Report the games on the current page to the engine so
                        -- it keeps a live metadata subscription open only for
                        -- what's visible (the other games were pulled once at
                        -- startup). Fires on every list rebuild (refreshLobby)
                        -- and page change, since both broadcast refreshGames.
                        refreshGames = function(element, games, baseIndex)
                            games = games or {}
                            baseIndex = baseIndex or 0
                            local visible = {}
                            for i = 1, 4 do
                                local g = games[baseIndex + i]
                                if g ~= nil then
                                    visible[#visible + 1] = g.gameid
                                end
                            end
                            lobby:SetVisibleGames(visible)
                        end,

                        refreshLobby = function(element)
                            local orderedGames = {}
                            local directorMode = DirectorMode()

                            --campaigns still downloading keep their slot as a
                            --placeholder; a search cannot match them yet.
                            local viewGames = CampaignRearrange.OrderGames(CampaignRearrange.ViewEntries(directorMode), directorMode)
                            for _, entry in ipairs(viewGames) do
                                if m_currentSearch == nil then
                                    orderedGames[#orderedGames + 1] = entry
                                elseif not CampaignRearrange.IsPlaceholder(entry) then
                                    local game = entry --[[@as LuaGameInfo]]
                                    if game:MatchesSearch(m_currentSearch) then
                                        orderedGames[#orderedGames + 1] = game
                                    end
                                end
                            end

                            m_games = orderedGames
                            element.root:FireEventTree("refreshGames", orderedGames, PageBaseIndex())
                        end,

                        gui.Panel {

                            width = "100%",
                            height = "15%",

                            flow = "horizontal",

                            gui.Label {

                                text = "CAMPAIGNS",
                                fontSize = 70,
                                -- Autoshrink at large Font Size settings so
                                -- the magnified title does not run under the
                                -- +/search buttons packed to its right.
                                minFontSize = 40,
                                fontFace = "book",

                                halign = "center",
                                valign = "center",
                                textAlignment = "center",

                                -- Complement width leaving room for the three
                                -- 48px buttons, which are SIBLINGS rather
                                -- than children: as children they sat inside
                                -- the text area, so the autoshrink measurement
                                -- could not see them and the title ran under.
                                width = "100%-165",
                                height = "100%",
                            },

                            --add game button.
                                gui.Button {
                                    width = 48,
                                    height = 48,
                                    halign = "right",
                                    valign = "center",
                                    beveledcorners = true,
                                    cornerRadius = 8,
                                    y = -10,

                                    press = function(element)
                                        if #lobby.games >= MaxGamesAllowed() then
                                            TooManyGamesDialog(element)

                                            return
                                        end

                                        element.root:FireEventTree("titlescreenCreateGame")
                                    end,

                                    gui.Panel {
                                        -- headerActionIcon class supplies
                                        -- @fg rest / @fgInverse hover via
                                        -- the Campaigns column's MergeStyles
                                        -- extras (class selector beats the
                                        -- base {panel} rule on specificity).
                                        classes = { "headerActionIcon" },
                                        width = "80%",
                                        height = "80%",
                                        halign = "center",
                                        valign = "center",
                                        bgimage = "ui-icons/Plus.png",
                                    },

                                },

                                --search button.
                                gui.Button {
                                    width = 48,
                                    height = 48,
                                    halign = "right",
                                    valign = "center",
                                    beveledcorners = true,
                                    cornerRadius = 8,
                                    y = -10,

                                    press = function(element)
                                        print("LOBBYGAME:: ENTERING...")
                                        TopBar.FocusSearchBar()
                                        --lobby:EnterLobbyGame(function()
                                        --    print("LOBBYGAME:: ENTERED!!")
                                        --end)
                                    end,

                                    gui.Panel {
                                        -- See the + button above:
                                        -- headerActionIcon class supplies
                                        -- @fg rest / @fgInverse hover via
                                        -- the Campaigns column's
                                        -- MergeStyles extras.
                                        classes = { "headerActionIcon" },
                                        width = "80%",
                                        height = "80%",
                                        halign = "center",
                                        valign = "center",
                                        bgimage = "icons/icon_tool/icon_tool_42.png",
                                    },

                                },

                                --rearrange campaigns button.
                                gui.Button {
                                    width = 48,
                                    height = 48,
                                    halign = "right",
                                    valign = "center",
                                    beveledcorners = true,
                                    cornerRadius = 8,
                                    y = -10,
                                    tooltip = "Rearrange Campaigns",

                                    refreshGames = function(element)
                                        element:SetClass("collapsed", #CampaignRearrange.ViewGames(DirectorMode()) < 2)
                                    end,

                                    press = function(element)
                                        CampaignRearrange.Show {
                                            parent = titlescreen,
                                            directorMode = DirectorMode(),
                                            saved = function()
                                                titlescreen:FireEventTree("refreshLobby")
                                            end,
                                        }
                                    end,

                                    gui.Panel {
                                        classes = { "headerActionIcon" },
                                        width = "80%",
                                        height = "80%",
                                        halign = "center",
                                        valign = "center",
                                        bgimage = "phosphor/squares-four-light.png",
                                    },

                                },

                        },

                        MakeGamePanel(1),
                        MakeGamePanel(2),
                        MakeGamePanel(3),
                        MakeGamePanel(4),
                    }
                    end)(),

                    --paging panel
                    gui.Panel {
                        styles = ThemeEngine.GetStyles(),
                        classes = {"bgAlt"},
                        floating = true,
                        minWidth = 100,
                        width = "auto",
                        height = 60,
                        flow = "horizontal",
                        halign = "right",
                        valign = "bottom",
                        rmargin = 20,
                        y = 68,
                        opacity = 0.8,
                        refreshGames = function(element, games, baseIndex)
                            if GetNumPages() <= 1 then
                                element:SetClass("hidden", true)
                            else
                                element:SetClass("hidden", false)
                            end
                        end,

                        gui.Button {
                            classes = {"pagingArrow", "sizeL"},
                            valign = "center",
                            halign = "center",
                            refreshGames = function(element, games, baseIndex)
                                local numPages = GetNumPages()
                                local npage = clamp(round(g_gamePageSetting:Get()), 1, numPages)
                                print("REFRESH::", npage, "/", numPages)
                                element:SetClass("hidden", npage <= 1)
                            end,
                            press = function(element)
                                g_gamePageSetting:Set(CurrentPage() - 1)
                                element.root:FireEventTree("refreshGames", m_games, PageBaseIndex())
                            end,
                        },

                        gui.Label {
                            textAlignment = "center",
                            width = "auto",
                            minWidth = 60,
                            height = 50,
                            fontSize = 20,
                            halign = "center",
                            valign = "center",
                            refreshGames = function(element)
                                local numPages = GetNumPages()
                                local npage = clamp(round(g_gamePageSetting:Get()), 1, numPages)
                                print("REFRESH::", npage, "/", numPages)
                                element.text = string.format("Page\n%d/%d", npage, numPages)
                            end,
                        },

                        gui.Button {
                            classes = {"pagingArrow", "right", "sizeL"},
                            halign = "center",
                            valign = "center",
                            refreshGames = function(element)
                                local numPages = GetNumPages()
                                local npage = clamp(round(g_gamePageSetting:Get()), 1, numPages)
                                element:SetClass("hidden", npage >= numPages)
                            end,
                            press = function(element)
                                g_gamePageSetting:Set(CurrentPage() + 1)
                                element.root:FireEventTree("refreshGames", m_games, PageBaseIndex())
                            end,
                        },
                    },

                },
            },

            --[[hacky debug log panel
            gui.Panel {
                bgimage = true,
                bgcolor = "black",
                floating = true,
                vmargin = 32,
                width = 500,
                height = 300,
                vscroll = true,
                valign = "bottom",
                gui.Label {
                    halign = "left",
                    valign = "top",
                    width = 500,
                    height = "auto",
                    fontSize = 14,
                    thinkTime = 0.1,
                    think = function(element)
                        local log = dmhub.debugLog
                        if #log == element.data.nlog then
                            return
                        end

                        element.data.nlog = #log

                        local startIndex = 1
                        if #log > 100 then
                            startIndex = #log - 100
                        end

                        local res = ""
                        for i = startIndex, #log do
                            local s = log[i]
                            if type(s) == "table" then
                                s = s.message
                            end
                            res = res .. s .. "\n"
                        end
                        element.text = res
                    end,
                },
            }
            --]]
        },
    }

    local initialScreen
    initialScreen = gui.Panel {
        bgimage = "panels/backgrounds/delian-tomb-bg.png",
        nostretch = true,
        floating = true,

        autosizeimage = true,
        width = 1.05 * ScaleDimensionsToFill(1920),
        height = 1.05 * ScaleDimensionsToFill(1080),

        screenResized = function(element)
            element.selfStyle.width = 1.05 * (1920 / dmhub.uiVerticalScale)
            element.selfStyle.height = "56.25% width"
        end,

        lobbyGameLoaded = function(element)
            dmhub.Schedule(0.7, function()
                if initialScreen ~= nil and initialScreen.valid then
                    initialScreen:SetClassTree("destroying", true)
                end
            end)


            dmhub.Schedule(1, function()
                if initialScreen ~= nil and initialScreen.valid then
                    initialScreen:DestroySelf()
                    initialScreen = nil
                end
            end)
        end,


        valign = "center",
        halign = "center",
        --saturation = 0.5,
        bgcolor = '#888888ff',
        styles = {
            {
                selectors = { "destroying" },
                transitionTime = 0.3,
                opacity = 0,
            },
            --a white label's own starting screen covers the loading itself
            {
                selectors = { "customStartingScreen" },
                hidden = 1,
            },
        }
    }

    titlescreen:AddChild(initialScreen)

    local progressDice = gui.ProgressDice{
        styles = {
            {
                selectors = {"loaded", "hover"},
                brightness = 1.2,
            },
            {
                selectors = {"fade"},
                transitionTime = 0.2,
                opacity = 0,
                uiscale = 2,
            },
            --a white label's own starting screen draws its own loading and prompt; the
            --die stays (invisible) because its think is what waits for the key press
            {
                selectors = {"customStartingScreen"},
                opacity = 0,
                priority = 10,
            },

        },
        floating = true,
        width = 128,
        height = 128,
        halign = "center",
        valign = "center",
        progress = 0.0,
        thinkTime = 0.01,
        think = function(element)
            local progress = dmhub.gameLoadingProgress or 0
            element:FireEventTree("progress", progress)
            if progress >= 1 then
                if element.data.loadingFinished == nil then
                    element.data.loadingFinished = element.aliveTime
                end

                -- Any-key-to-continue: require one frame of no keys depressed
                -- after loading finishes, then fire press on next key down.
                if not element.data.triggered then
                    local key = dmhub.DetectBindableKeystroke()
                    if element.data.keyReleased then
                        if key ~= nil then
                            element:FireEvent("press")
                        end
                    elseif key == nil then
                        element.data.keyReleased = true
                    end
                end

                local t = element.aliveTime - element.data.loadingFinished
                element:SetClass("loaded", true)
                if element:HasClass("hover") then
                    element.selfStyle.scale = 1.05
                else
                    element.selfStyle.scale = 1 + math.sin(t * 10) * 0.05
                end
            end
        end,

        titlescreenClick = function(element)
            element:FireEvent("press")
        end,

        press = function(element)
            if (dmhub.gameLoadingProgress or 0) >= 1 and not element.data.triggered then
                element.data.triggered = true
                SetTitlescreenState("selection-screen")
                element:SetClassTree("fade", true)
                if element.data.pressAnyKeyLabel ~= nil then
                    element.data.pressAnyKeyLabel:SetClass("fade", true)
                    element.data.pressAnyKeyLabel.thinkTime = nil
                end
                element:ScheduleEvent("destroySelf", 0.2)
                element.thinkTime = nil
                audio.FireSoundEvent("Mouse.Click")
            end
        end,

        hover = function ()
            audio.FireSoundEvent("Mouse.Hover")
        end,

        destroySelf = function(element)
            element:DestroySelf()
        end,
    }

    titlescreen:AddChild(progressDice)

    local pressAnyKeyLabel = gui.Label{
        bgimage = true,
        bgcolor = "white",
        gradient = gui.Gradient{
            point_a = {x = 0, y = 0},
            point_b = {x = 1, y = 0},
            stops = {
                {
                    position = 0,
                    color = "#00000000",
                },
                {
                    position = 0.2,
                    color = "#000000DD",
                },
                {
                    position = 0.8,
                    color = "#000000DD",
                },
                {
                    position = 1,
                    color = "#00000000",
                },
            }

        },
        hpad = 160,
        vpad = 40,
        floating = true,
        text = "PRESS ANY KEY",
        fontFace = "Book",
        fontSize = 60,
        color = "white",
        halign = "center",
        valign = "bottom",
        vmargin = 80,
        width = "auto",
        height = "auto",
        interactable = false,
        styles = {
            {
                opacity = 0,
            },
            {
                selectors = {"loaded"},
                transitionTime = 0.5,
                opacity = 1,
            },
            {
                selectors = {"fade"},
                transitionTime = 0.2,
                opacity = 0,
                hidden = 1,
            },
            --a white label's own starting screen shows its own prompt
            {
                selectors = {"customStartingScreen"},
                hidden = 1,
                priority = 10,
            },
        },
        thinkTime = 0.1,
        think = function(element)
            if (dmhub.gameLoadingProgress or 0) >= 1 then
                element:SetClass("loaded", true)
            end
        end,
    }

    titlescreen:AddChild(pressAnyKeyLabel)

    -- Fade the label when the user advances past the titlescreen.
    progressDice.data.pressAnyKeyLabel = pressAnyKeyLabel

    --A slot for the Directorless Adventures button (CodexAdventuresScreen.lua),
    --top-right below the Discord button. It comes before the Discord layer so
    --the Discord friends panel, which opens over the same spot, draws on top.
    --That file usually loads after this titlescreen is built, so it fills the
    --slot itself when it loads; fill it here when it loaded first.
    local adventuresSlot = gui.Panel{
        id = "adventuresSlot",
        floating = true,
        width = "100%",
        height = "100%",
        flow = "none",
    }
    titlescreen:AddChild(adventuresSlot)
    local adventuresScreen = rawget(_G, "AdventuresScreen")
    if adventuresScreen ~= nil then
        adventuresScreen.FillTitlescreenSlot(titlescreen)
    end

    --The Discord friends button (DiscordFriends.lua) in the top-right corner of
    --the visible screen, past the press-any-key screen. The root is wider than
    --the screen, so the button and its panel sit in a screen-sized layer. When
    --no Discord account is linked the button opens the Discord link offer.
    --Gated on the hidden "discordsocial" preference while the feature is in development.
    local discordFriends = rawget(_G, "DiscordFriends")
    local discordLayer = nil
    if discordFriends ~= nil and dmhub.GetSettingValue("discordsocial") == true then
        discordLayer = gui.Panel{
            classes = {"hideOnStartingScreen"},
            floating = true,
            width = 1080 * (dmhub.screenDimensions.x / dmhub.screenDimensions.y),
            height = 1080,
            halign = "center",
            valign = "center",
            flow = "none",
            create = function(element)
                element:SetClass("starting-screen", titlescreen:HasClass("starting-screen"))
            end,
            screenResized = function(element)
                element.selfStyle.width = 1080 * (dmhub.screenDimensions.x / dmhub.screenDimensions.y)
            end,
        }
        local button = discordFriends.CreateButton{
            parent = discordLayer,
            x = -20,
            y = 20,
            panelX = -20,
            panelY = 72,
            offerLink = function()
                if titlescreen:Get("infernalContract") == nil then
                    titlescreen:AddChild(CreateInfernalContractDialog(titlescreen, {discordOnly = true}))
                end
            end,
        }
        discordLayer:AddChild(button)
        titlescreen:AddChild(discordLayer)
    end

    --For a white label that draws its own front page (the screen after the splash):
    --UseCustom(true) hides the Codex's cards and store banner there, and the Open
    --functions do what the Director and Player cards do. Rebound to each new title screen.
    if rawget(_G, "CodexFrontPage") == nil then
        CodexFrontPage = {}
    end
    CodexFrontPage.UseCustom = function(on)
        titlescreen:SetClassTree("customFrontPage", on)
        --the store banner's 3D die draws even with its banner hidden, so it is
        --cleared (or brought back) to match
        titlescreen:FireEventTree("reconcileBannerDie")
    end
    CodexFrontPage.OpenDirectorGames = function()
        OpenGames(true)
    end
    CodexFrontPage.OpenPlayerGames = function()
        OpenGames(false)
    end
    --The same for the starting screen (the "press any key" screen while the app loads):
    --UseCustomStartingScreen(true) hides the Codex's art, title, die and prompt there.
    --A key press still moves on as usual; Continue() is what a click there does.
    CodexFrontPage.UseCustomStartingScreen = function(on)
        titlescreen:SetClassTree("customStartingScreen", on)
    end
    --For a white label that doesn't offer Discord friends (yet): ShowDiscordButton(false)
    --hides the Discord button in the top-right corner, and its panel with it.
    CodexFrontPage.ShowDiscordButton = function(on)
        if discordLayer ~= nil and discordLayer.valid then
            discordLayer:SetClass("collapsed", not on)
        end
    end
    CodexFrontPage.Continue = function()
        titlescreen:FireEventTree("titlescreenClick")
    end
    --For a white label's own character page: the lobby's heroes as the Player page lists
    --them (oldest first), and what its hero cards do: create (then the builder), open,
    --join a campaign with one, delete.
    CodexFrontPage.LobbyHeroes = function()
        return LobbyHeroes()
    end
    CodexFrontPage.CreateHero = function(element, onCreated)
        CreateHero(element, onCreated)
    end
    CodexFrontPage.OpenHero = function(element, character)
        EditHero(element, character)
    end
    CodexFrontPage.JoinGameWithHero = function(element, character)
        if #lobby.games >= MaxGamesAllowed() then
            TooManyGamesDialog(element)
            return
        end
        element.root:AddChild(CreateJoinGameModal(character))
    end
    --For a white label's own campaign page, drawn over the games screen: what a game
    --card's gear (edit a game you run) and X (leave a game you play in) do, and the
    --games screen's Back.
    CodexFrontPage.EditGame = function(element, game)
        element.root:AddChild(CreateGameEditor{game = game, mode = "edit"})
    end
    CodexFrontPage.LeaveGame = function(element, game)
        ShowLeaveGameDialog(element.root, game)
    end
    CodexFrontPage.CloseGames = function()
        SetTitlescreenState("selection-screen")
    end

    dialog.sheet = titlescreen
    titlescreen.data.dialog = dialog
    g_titlescreen = titlescreen
    _G.CodexTitlescreenRoot = titlescreen
end

local ShowTermsOfService = function(titlescreen, args)
    local dialog = titlescreen.data.dialog
	args = args or {}
	local forceAccept = args.forceAccept

	local termsDialog
	termsDialog = gui.Panel{
        id = "termsOfService",
        floating = true,
		halign = "center",
		valign = "center",
		width = dialog.width,
		height = dialog.height,

		styles = {
            Styles.Default,
			Styles.Panel,
		},
		classes = {"framedPanel"},

		flow = "vertical",

		gui.Label{
			color = Styles.textColor,
			fontSize = 28,
			width = "auto",
			height = "auto",
			halign = "center",
			valign = "center",
            text = "Terms of Service",
			--text = cond(forceAccept, "We've updated our Terms of Use...", "Draw Steel Codex Terms of Service"),
		},

		gui.Panel{
			width = "80%",
			height = "60%",
			vscroll = true,
			halign = "center",
			valign = "center",
			gui.Label{
				textAlignment = "topleft",
				markdown = true,
				fontSize = 16,
				width = "100%-16",
				height = "auto",
				halign = "left",
				valign = "top",
				text = termsAndOngoingEffectsText,
			},
		},

		gui.Panel{
			halign = "center",
			valign = "center",
			flow = "horizontal",
			width = 600,

			gui.Button{
				classes = {"loginButton", cond(not forceAccept, "collapsed")},
				text = "Decline & Exit",
                halign = "center",
                fontSize = 24,
                width = 240,
                height = 30,
				click = function(element)
					termsDialog:DestroySelf()
					dmhub.QuitApplication()
				end,
			},

			gui.Button{
				classes = {"loginButton"},
				text = cond(forceAccept, "I Agree", "Close"),
                halign = "center",
                fontSize = 24,
                width = 240,
                height = 30,
				click = function(element)
					termsDialog:DestroySelf()
					if args.onaccept then
						args.onaccept()
					end
				end,
			},

		}
	}

	titlescreen:AddChild(termsDialog)
end


if rawget(_G, "TitlescreenVersion") ~= 2 then
    TitlescreenVersion = 2

    dmhub.debugLog = {}


    print("LOBBYGAME:: ENTERING...")
    dmhub.RecreateTitlescreen()

    if dmhub.termsOfServiceUpToDate then
        lobby:EnterLobbyGame(function()
            dmhub.TermsOfServiceAccepted()
            g_titlescreen:FireEventTree("lobbyGameLoaded")
            HeroModules.SyncLobby()
        end)
    else
        ShowTermsOfService(g_titlescreen, {
            forceAccept = true,
            onaccept = function()
                lobby:EnterLobbyGame(function()
                    dmhub.TermsOfServiceAccepted()
                    g_titlescreen:FireEventTree("lobbyGameLoaded")
                    HeroModules.SyncLobby()
                end)
            end,
        })
    end

end

--Hero creation for other titlescreen screens (the Encounter of the Week town,
--Codex Titlescreen/EncounterOfTheWeek.lua): the same builder round trip the
--titlescreen's own "+" uses. Create(onCreated) builds a new lobby hero and
--calls onCreated(character) if it was kept; Edit(character, onClosed) opens an
--existing one, calling onClosed(character) when the sheet closes.
TitlescreenHeroes = {
    Create = function(onCreated)
        CreateHero(g_titlescreen, onCreated)
    end,
    Edit = function(character, onClosed)
        EditHero(g_titlescreen, character, function(c)
            if onClosed ~= nil then
                onClosed(c)
            end
            return false
        end)
    end,
    --The heroes in the titlescreen's HEROES slots, in slot order across every
    --page of LobbyHeroes(), minus abandoned empty shells. The EotW Guild offers
    --these to copy into town.
    List = function()
        local result = {}
        local chars = LobbyHeroes()
        for i = 1, #chars do
            if not HeroIsUnstarted(chars[i]) then
                result[#result+1] = chars[i]
            end
        end
        return result
    end,
}
