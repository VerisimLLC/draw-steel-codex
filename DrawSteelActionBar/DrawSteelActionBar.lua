local mod = dmhub.GetModLoading()

--- Generic registry of pre-cast controls. Other mods (e.g. Draw Steel Acolyte) can
--- register cast controls that render in the cast panel and hook into the cast lifecycle.
--- DMHub's Lua runs in strict mode -- reading uninitialized globals errors -- so we
--- bootstrap via rawget(_G,...). Other mods (Acolyte) do the same dance so order
--- of load doesn't matter.
DrawSteelActionBar = rawget(_G, "DrawSteelActionBar") or {}
_G.DrawSteelActionBar = DrawSteelActionBar
DrawSteelActionBar._castControls = DrawSteelActionBar._castControls or {}

--- @class DrawSteelActionBarCastControl
--- @field id string Unique id for the control.
--- @field priority number|nil Display order; lower renders first. Defaults to 0.
--- @field appliesTo function|nil predicate(ability) -> boolean; the control only renders when this returns truthy. If nil, control applies to every ability.
--- @field render function|nil render(parent, ability, castState, ctx) -> Panel|nil. Build UI; mutate castState to record toggle/choice. Return value is ignored - just add children to parent. `ctx` is a table with: { symbols = g_currentSymbols (cast already populated), cast = symbols.cast (an ActivatedAbilityCast you may mutate before the cast commits, e.g. cast.invoked = true), refreshTargeting = function() (call after toggling state to re-evaluate numTargets/range/etc and refresh the targeting UI) }.
--- @field onCommit function|nil onCommit(ability, cast, castState, casterToken, symbols). Called right before the cast resolves. cast is options.symbols.cast (pre-built by the action bar at render time, so non-nil for any control whose appliesTo returned true). Apply pre-cast effects and populate cast symbols here.
--- @field onResolve function|nil onResolve(ability, cast, castState, casterToken). Called after the cast finishes resolving (all behaviors done). Post-cast effects.

--- Register a cast control. See DrawSteelActionBarCastControl for the spec shape.
--- @param spec DrawSteelActionBarCastControl
function DrawSteelActionBar.RegisterCastControl(spec)
    if type(spec) ~= "table" or type(spec.id) ~= "string" then
        return
    end
    --replace any existing entry with the same id so hot-reloads don't duplicate.
    for i,existing in ipairs(DrawSteelActionBar._castControls) do
        if existing.id == spec.id then
            DrawSteelActionBar._castControls[i] = spec
            return
        end
    end
    DrawSteelActionBar._castControls[#DrawSteelActionBar._castControls+1] = spec
end

--- Returns the registered cast controls sorted by priority (lower first).
function DrawSteelActionBar.GetCastControls()
    local result = {}
    for _,c in ipairs(DrawSteelActionBar._castControls) do
        result[#result+1] = c
    end
    table.sort(result, function(a,b) return (a.priority or 0) < (b.priority or 0) end)
    return result
end

local ActionMenu
local CreateAbilityController

---  @type function
local CalculateSpellTargeting

--- @type nil|Panel
local g_abilityController = nil

--Bottom-centre prompt a behavior can show while a cast waits on the player.
--- @type nil|Panel
local g_castHintPanel = nil

--args: a string, or { text=, choices = { {text=, disabled=, warn=, charids={}, click=fn} }, cancel=fn }.
--Hovering a choice pulses its charids on the map. Returns true when shown; nil hides it.
function DrawSteelActionBar.ShowCastPrompt(args)
    if g_castHintPanel == nil or not g_castHintPanel.valid then
        return false
    end

    local data = g_castHintPanel.data
    if args == nil then
        data.choices.children = {}
        g_castHintPanel:SetClass("collapsed", true)
        return false
    end
    if type(args) == "string" then
        args = { text = args }
    end

    --The engine flash is brief, so the think re-fires it while hovered.
    local function SetLocate(charids, on)
        for _, charid in ipairs(charids or {}) do
            local tok = dmhub.GetTokenById(charid)
            if tok ~= nil and tok.valid then
                if on then
                    dmhub.PulseHighlightToken(charid)
                end
                if tok.bottomsheet ~= nil and tok.bottomsheet.valid then
                    tok.bottomsheet:SetClassTree("locate", on)
                end
            end
        end
    end

    local buttons = {}
    for _, choice in ipairs(args.choices or {}) do
        buttons[#buttons+1] = gui.Button{
            classes = { "sizeS", cond(choice.disabled, "disabled"), cond(choice.warn, "castPromptWarn") },
            text = choice.text or "",
            width = "auto",
            height = "auto",
            hpad = 12,
            vpad = 4,
            borderBox = true,
            hmargin = 4,
            vmargin = 2,
            data = { pulsing = false },
            thinkTime = 0.6,
            think = function(element)
                if element.data.pulsing then
                    SetLocate(choice.charids, true)
                end
            end,
            hover = function(element)
                element.data.pulsing = true
                SetLocate(choice.charids, true)
            end,
            dehover = function(element)
                element.data.pulsing = false
                SetLocate(choice.charids, false)
            end,
            destroy = function(element)
                if element.data.pulsing then
                    SetLocate(choice.charids, false)
                end
            end,
            click = function(element)
                if choice.disabled then
                    return
                end
                element.data.pulsing = false
                SetLocate(choice.charids, false)
                if choice.click ~= nil then
                    choice.click()
                end
            end,
        }
    end
    if args.cancel ~= nil then
        buttons[#buttons+1] = gui.Button{
            classes = { "sizeS" },
            text = "Cancel",
            width = "auto",
            height = "auto",
            hpad = 12,
            vpad = 4,
            borderBox = true,
            hmargin = 4,
            vmargin = 2,
            click = function()
                args.cancel()
            end,
        }
    end

    data.label.text = args.text or ""
    data.label:SetClass("collapsed", (args.text or "") == "")
    data.choices.children = buttons
    data.choices:SetClass("collapsed", #buttons == 0)
    g_castHintPanel:SetClass("collapsed", false)
    return true
end

function DrawSteelActionBar.ClearCastPrompt()
    DrawSteelActionBar.ShowCastPrompt(nil)
end

function DrawSteelActionBar.ShowCastHint(text)
    return DrawSteelActionBar.ShowCastPrompt(text)
end

function DrawSteelActionBar.ClearCastHint()
    DrawSteelActionBar.ShowCastPrompt(nil)
end

--Set in CreateActionBar, before any handler that reads it can run.
--- @type Panel
local g_triggerPanel = nil

--- @type nil|Panel
local g_actionBar = nil

--- @type string[]
local g_targetsChosen = {}

--- @type boolean True once the player has manually clicked a target during the
--- current cast. Distinguishes interactively-chosen targets from targets that
--- arrived pre-selected (e.g. inherited into an invoked ability): a cast with a
--- promptOverride waits for an explicit Confirm when its targets were
--- pre-selected, but completes normally at the target cap when the player
--- chose the targets by clicking.
local g_manualTargetChosen = false

--- @type nil|string The first target chosen by the player, the charid of this token.
local g_firstTarget = nil

--- Chosen space targets as {loc=, marker=, token=} records, except that a "line"
--- ability stores its start square as a bare Loc at index 1.
--- @type {loc: Loc, marker: nil|LuaMultiObjectReference, token: nil|CharacterToken}[]
local m_positionTargetsChosen = {} --list of Locs for targets. Used on emptyspace targeting.

--- @type nil|ActivatedAbility
local g_currentAbility

--- @type number
local g_range = 0

--- @type table
local g_currentSymbols = {}

--- @type nil|CharacterToken
local g_token

--- @type nil|Creature
local g_creature

--The WHOLE current selection (every selected token that has properties), in
--selection order, captured alongside g_token in the root refresh. g_token stays
--bound to selectedOrPrimaryTokens[1] exactly as before; this list only feeds
--the director's multi-monster overview ("Unique Abilities" drawer).
--- @type CharacterToken[]
local g_selectedTokens = {}

--A creature operating an object (a Field Ballista): the bar is bound to the
--object and lists only its adjacent-creature abilities. The object is the
--caster; the operator's actions pay (ActivatedAbility:GetOperatorToken), and
--the drawers count the operator's actions. `operation` is nil when not
--operating. Started by DrawSteelActionBar.BeginOperating; ends on the stop
--tile, Escape, a new selection, or the operator no longer being adjacent.
--Kept on the global table, with its helpers, because this file's main chunk
--is at Lua's 200-local limit.
--A Lua reload mid-operation would otherwise leave the object stuck as the
--engine's selected-token override (the character panel would keep showing it).
if rawget(DrawSteelActionBar, "_operate") ~= nil and DrawSteelActionBar._operate.operation ~= nil then
    pcall(function() dmhub.tokenInfo:PopSelectedTokenOverride() end)
end
--The selected token's ability list, reused across bar refreshes while nothing it was built
--from has changed. The bar refreshes on every game update that touches any character, and
--GetActivatedAbilities clones and modifies every ability (~8 ms for a hero), so another
--player moving used to rebuild your hero's list. The key: the token, its record revision,
--its modifier serial (CreatureCache), game data other than characters, the objects that
--grant abilities to adjacent creatures, plus any other token the build read (a token query
--means no reuse). Kept on the global table: this file's main chunk is at Lua's 200-local
--limit.
DrawSteelActionBar._abilityList = { key = nil, list = nil, wildcard = true, deps = {} }

--- @param token CharacterToken
--- @return ActivatedAbility[]
function DrawSteelActionBar._abilityList.Get(token)
    local cache = DrawSteelActionBar._abilityList
    local function Build()
        return token.properties:GetActivatedAbilities { bindCaster = true, manualTriggers = true }
    end
    if not CreatureCache.enabled then
        cache.list = nil
        return Build()
    end

    local function DepState(charid)
        local tok = dmhub.GetCharacterById(charid)
        local props = tok and tok.properties
        return string.format("%d:%d", dmhub.CharacterRecordRevision(charid), props and CreatureCache.SerialOf(props) or -1)
    end

    local key = string.format("%s|%d|%d|%s|%s|%s", token.charid, dmhub.CharacterRecordRevision(token.charid),
        CreatureCache.SerialOf(token.properties), CreatureCache.GlobalKey(), tostring(dmhub.isDM),
        ActivatedAbility.GrantingTokensSignature())
    if cache.list ~= nil and cache.key == key and not cache.wildcard then
        local unchanged = true
        for charid, state in pairs(cache.deps) do
            if DepState(charid) ~= state then
                unchanged = false
                break
            end
        end
        if unchanged then
            return cache.list
        end
    end

    cache.list = nil
    dmhub.BeginDependencyScope()
    local ok, result = pcall(Build)
    local rec = dmhub.EndDependencyScope()
    if not ok then
        error(result, 0)
    end

    local deps = {}
    if rec ~= nil then
        for charid, _ in pairs(rec.tokens) do
            if charid ~= token.charid then
                deps[charid] = DepState(charid)
            end
        end
    end
    cache.key = key
    cache.list = result
    cache.wildcard = rec == nil or rec.wildcard
    cache.deps = deps
    return result
end

--- @class ActionBarOperate
--- @field operation nil|{operator: CharacterToken, object: CharacterToken}
--- @field promptShown nil|boolean True while our "Operating X" prompt is up.
--- @field menuPanel nil|Panel The drawer menu; the prompt hides while it is open.
DrawSteelActionBar._operate = { operation = nil }

--Identity of the current selection (charids in selection order). The engine
--only re-fires the bar's "refresh" when the PRIMARY selected token changes;
--adding or removing other tokens behind the same primary is silent (verified
--live 2026-08-17). The root panel compares this at a low poll rate and
--refreshes itself when the set changes, so overview mode tracks the whole
--selection.
local function SelectionSignature()
    local parts = {}
    for _, tok in ipairs(dmhub.selectedOrPrimaryTokens) do
        if tok ~= nil and tok.valid then
            parts[#parts + 1] = tok.charid
        end
    end
    return table.concat(parts, ",")
end

--Is this token one the director's overview is designed for: a monster the
--director runs. Heroes are far more complex than monsters and the overview
--was never designed for them (field test F2-1); followers and hero summons
--are player-side creatures and stay out for now too (they may fit later).
--- @param tok CharacterToken
--- @return boolean
local function IsOverviewCreatureToken(tok)
    if tok == nil or (not tok.valid) or tok.properties == nil then
        return false
    end
    if tok.playerControlled then
        return false
    end
    local props = tok.properties
    local ok = false
    pcall(function()
        ok = props:IsMonster() and (not props:IsFollower()) and (not props:IsHeroSummon())
    end)
    return ok
end

--Overview mode = the local user is the director AND more than one token is
--selected AND every selected token is a director-run monster (a selection
--that includes any hero, follower or hero summon falls back to the classic
--strip; F2-1) AND the selection is not just one minion squad (a squad is a
--single actor, so it keeps the ordinary single-creature strip; Decision 43).
--In this mode the strip shows Trigger | Unique Abilities | Malice: the Main
--Action / Maneuver / Move drawers are identical across creatures so they are
--hidden.
local function InOverviewMode()
    if not dmhub.isDM or DrawSteelActionBar._operate.operation ~= nil then
        return false
    end
    if #g_selectedTokens < 2 then
        return false
    end
    for _, tok in ipairs(g_selectedTokens) do
        if not IsOverviewCreatureToken(tok) then
            return false
        end
    end
    --The squad exception applies only when EVERY selected token is a
    --minion of one squad (that selection is a single acting unit). A
    --captain plus their own squad is two statblocks - field test 27:
    --Subcommander + Tetherites showed the classic strip instead of the
    --overview because the captain reported the squad id too.
    local squad = nil
    local sameSquad = true
    for _, tok in ipairs(g_selectedTokens) do
        local isMinion = false
        pcall(function() isMinion = tok.properties.minion == true end)
        if not isMinion then
            sameSquad = false
            break
        end
        local memberSquad = tok.properties:MinionSquad()
        if memberSquad == nil then
            sameSquad = false
            break
        end
        if squad == nil then
            squad = memberSquad
        elseif memberSquad ~= squad then
            sameSquad = false
            break
        end
    end
    if squad ~= nil and sameSquad then
        return false
    end
    return true
end

--P2-b (Decision 39): select every READY director monster on the current map
--- alive, director-run, and (while an initiative queue is running) not yet
--acted this round; out of combat, every director monster. Sets the selection
--only; it does NOT open the Unique Abilities folder (opening is a separate
--click). Returns the number selected. Called from the initiative bar's
--"Ready Monsters" label (MCDMInitiativeBar.lua) - the one place on screen
--that already means "these monsters have not gone yet".
function DrawSteelActionBar.SelectReadyMonsters()
    if not dmhub.isDM then
        return 0
    end
    local q = dmhub.initiativeQueue
    if q ~= nil and q.hidden then
        q = nil
    end
    local result = {}
    for _, tok in ipairs(dmhub.GetTokens() or {}) do
        if IsOverviewCreatureToken(tok) then
            local ok = true
            pcall(function()
                if tok.properties:IsDown() then
                    ok = false
                end
            end)
            if ok and q ~= nil then
                --Field test 4: only monsters that are actually IN the
                --initiative order. Reinforcements parked in "Ready Monsters"
                --(the A5 Snipers) are not part of the encounter yet and
                --selecting them was noise.
                local initiativeid = nil
                pcall(function() initiativeid = InitiativeQueue.GetInitiativeId(tok) end)
                if initiativeid == nil or q.entries == nil or q.entries[initiativeid] == nil then
                    ok = false
                elseif q:HasHadTurn(initiativeid) then
                    ok = false
                end
            end
            if ok then
                result[#result + 1] = tok
            end
        end
    end
    dmhub.selectedTokens = result
    return #result
end

--Field test 21: second click on the initiative bar's "Select All" opens the
--Unique Abilities menu (saves the trip to the bottom of the screen). Opens
--only - never closes.
function DrawSteelActionBar.OpenUniqueMenu()
    if not GameHud.instance then
        return
    end
    --Mid-rebuild the Hud instance exists but actionBarPanel is not assigned
    --yet, and reading an unset field on a game-typed instance RAISES.
    local barPanel = GameHud.instance:try_get("actionBarPanel")
    if barPanel == nil or not barPanel.valid then
        return
    end
    for _, drawer in ipairs(barPanel:GetChildrenWithClassRecursive("actionBarDrawer")) do
        if drawer.data ~= nil and drawer.data.drawerType == "unique"
            and not drawer:HasClass("collapsed") and not drawer:HasClass("active") then
            drawer:FireEvent("press")
        end
    end
end

--Director overview, slice (e): the implicit claim-turn-at-target-confirm.
--
--A chip press in an overview column records WHO the cast is for here
--({token, initiativeid}); nothing is claimed at that point (Decision 47 -
--claiming is a broadcast and irreversible, see MCDMInitiativeQueue.ClaimTurn).
--OverviewClaimBeforeCast, called from the ONE pre-Cast hook the two Cast
--sites share (right after FireCastControlsOnCommit), consumes the record and
--claims the entry's turn only if that is legal at that instant
--(OverviewClaimGate); otherwise the cast proceeds without touching the queue,
--exactly as an off-turn cast does today (Decision 24). The record is one-shot
--(consumed by the first commit) and is cleared by cancelCasting, which every
--exit funnels through (finishCasting, Skip, Esc, opening another menu,
--controller disable, restoreFromBackup), so a later unrelated cast can never
--claim by accident. Ordinary single-token menus never set it.
local g_overviewCastPending = nil

--Is a claim of this initiative entry legal for the Director right now?
--Returns ok, reason, settled. reason is the newcomer-facing text shown inline
--on the disabled button / tooltip. settled (F3-2) is true when taking the
--turn is no longer an OPTION this round at all - nothing is running, or the
--entry is acting now / has already acted - as opposed to merely blocked for
--the moment (heroes' turn, another creature mid-turn): the footer hides the
--button for settled cases (the signal line already says "acting now" /
--"acted") and keeps the greyed button + reason only for the transient ones,
--where the Director might want to know WHY they cannot act yet.
--Stricter than InitiativeQueue.CanClaimTurn on purpose: the Director CAN
--force any turn from the initiative bar, but the overview only offers a claim
--at the genuine start-of-a-director-turn juncture (Phase 0 resolution:
--ChoosingTurn, not the heroes' side, entry unmoved).
local function OverviewClaimGate(initiativeid)
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then
        return false, "No initiative running", true
    end
    --Transient, not settled: reinforcements waiting in "Ready Monsters" are a
    --real in-play state (A5 Goblin Snipers) and the Director CAN change it by
    --dragging them into the order - the greyed reason is the hint.
    if initiativeid == nil or q.entries == nil or q.entries[initiativeid] == nil then
        return false, "Not in the initiative order", false
    end
    if q.currentTurn == initiativeid then
        return false, "Turn taken - acting now", true
    end
    if q:HasHadTurn(initiativeid) then
        return false, "Already acted this round", true
    end
    if not q:ChoosingTurn() then
        return false, "Another creature's turn is in progress", false
    end
    if q:IsPlayersTurn() then
        return false, "It's the heroes' turn - browse only", false
    end
    if not InitiativeQueue.CanClaimTurn(initiativeid, { canControlInitiative = dmhub.isDM }) then
        return false, "Cannot take turns right now", false
    end
    return true, nil, false
end

--Action economy of a kit ability for the overview column (field test 2:
--"can this monster do two unique things this turn?" must read structurally).
--Returns group, label: group 0 = main action (label "" - main actions stay
--unmarked, they are the default), group 1 = everything that is NOT a main
--action, labelled "Maneuver" / "Free Maneuver" / "Free Action" (no action
--required) so the chip says so in legible text. Triggers / villain actions
--never reach the column (IsUniqueKitAbility).
local function OverviewActionType(ability)
    local rid = nil
    pcall(function() rid = ability.actionResourceId end)
    if rid == CharacterResource.actionResourceId then
        return 0, ""
    elseif rid == CharacterResource.maneuverResourceId then
        return 1, "Maneuver"
    elseif rid == CharacterResource.freeManeuverResourceId then
        return 1, "Free Maneuver"
    elseif rid == "none" or rid == nil then
        return 1, "Free Action"
    end
    --Anything else (respite activity, a custom resource) is not a main action
    --either; show the resource's own name when it has one.
    local name = nil
    pcall(function()
        local resource = dmhub.GetTable(CharacterResource.tableName)[rid]
        name = resource and resource.name
    end)
    return 1, name or "Maneuver"
end

--Perform the claim through the shared helper. Returns true if the turn was
--taken. Never called from a browse/preview click.
local function OverviewClaimTurn(initiativeid)
    local ok = OverviewClaimGate(initiativeid)
    if not ok then
        return false
    end
    print("OVERVIEW:: claiming turn for", initiativeid)
    return InitiativeQueue.ClaimTurn(initiativeid, { canControlInitiative = dmhub.isDM }) == true
end

--The pre-Cast hook (see g_overviewCastPending). casterToken is the g_token the
--Cast is about to run for; the pending record must name the same token so a
--caster swap between chip press and confirm can never claim for the wrong
--creature.
local function OverviewClaimBeforeCast(casterToken)
    local pending = g_overviewCastPending
    g_overviewCastPending = nil
    if pending == nil or pending.token == nil then
        return
    end
    if casterToken == nil or not casterToken.valid or not pending.token.valid or pending.token.charid ~= casterToken.charid then
        return
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(casterToken)
    if initiativeid == nil or initiativeid ~= pending.initiativeid then
        return
    end
    OverviewClaimTurn(initiativeid)
end

--Minion squad coordinated strike: the minion->target assignment is automatic,
--but the player can hard-lock a specific minion to a specific target by
--clicking the minion and then the target. Locks live in MCDMActivatedAbility
--(ActivatedAbility.LockSquadTargetingPair / ClearSquadTargetingState) and are
--honored by GetTargetingRays; the locked minion becomes that creature's main
--attacker.
--- @type nil|CharacterToken  a squad minion that was clicked and is awaiting a target
local g_squadPendingLockMinion = nil

local function SquadStrikeActive()
    return g_currentAbility ~= nil and g_token ~= nil and g_token.valid
        and g_currentAbility:UsesSquadStrike(g_token)
end

--True if tok is an active (alive, not broken-off) minion in the caster's squad.
local function SquadIsActiveMinionToken(tok)
    if tok == nil or g_token == nil or g_token.properties == nil then
        return false
    end
    local squad = g_token.properties:try_get("_tmp_minionSquad")
    if squad == nil or squad.tokens == nil then
        return false
    end
    for _, member in ipairs(squad.tokens) do
        if member ~= nil and member.valid and member.id == tok.id
            and (not member.properties:IsDead()) and member.properties:IsActiveInSquad() then
            return true
        end
    end
    return false
end

--Set in CreateAbilityController, before any handler that reads it can run.
--- @type Panel
local g_channeledResourcePanel

local g_casterTokenStack = {}

--- Point/area targeting preview state; reset to {} whenever targeting ends.
---@class DSActionBarPointTargeting
---@field shapePathEnd nil|LuaShape[]
---@field labelsAtPathEnd nil|(LuaObjectReference|SheetContainer)[]
---@field pathEndOvershoot nil|number
---@field fallingShape nil|LuaObjectReference
---@field fallDamageLabel nil|SheetContainer
---@field fallDamageKey nil|string
---@field teleportLoe nil|{key: string, reason: string, obstructionDist: number} The hovered teleport destination's line-of-effect failure, keyed on the hovered loc; obstructionDist is where (0-1) along the line it is blocked.
---@field chargeJumpLabel nil|LuaTargetingMarkers
---@field chargeJumpLabelKey nil|string
---@field chargeJumpUnreachable nil|boolean
---@field chargeJumpRequiresRoll nil|boolean
---@field labelsAtThroughCreatures nil|(LuaObjectReference|SheetContainer)[]
---@field shapeRequiresConfirm nil|boolean
---@field shapeConfirmedLoc nil|Loc
---@field shape nil|LuaShape
---@field offMapShapeKey nil|string The chosen squares the off-map wall outline was built from, so it is not rebuilt on every hover. Cleared while the pointer is on the map.
---@field label nil|SheetContainer
---@field radius nil|LuaObjectReference
---@field partnerShape nil|LuaShape
---@field partnerRadius nil|LuaObjectReference
---@field partnerCasterToken nil|CharacterToken
---@field partnerBurstRadius nil|number
---@field partnerOnlyTokenIds nil|table<string, boolean>
---@field showingMovementArrow nil|boolean
---@field showingWarningArrows nil|boolean

---@type DSActionBarPointTargeting
local g_pointTargeting = {}

--- Partner burst: pre-create the cast object carrying "caster" retargets for the
--- partner-only targets, so every per-target effect -- taunt source, push
--- direction, prone source -- is sourced from the partner rather than the caster.
--- Both DrawSteelCommandBehavior and PowerRollBehavior consume this via
--- ActivatedAbilityCast:RemapCasterForTarget. Tokens in BOTH bursts get no
--- retarget, leaving them on the original caster ("an enemy in both areas is
--- taunted only by you"). Must be called immediately before EVERY
--- g_currentAbility:Cast site -- there is more than one, and an ability that
--- casts through an uncovered site silently loses the swap.
--- ActivatedAbility:Cast respects a pre-existing options.symbols.cast.
--- @param targets table The resolved target list being cast at.
local function RecordPartnerBurstRetargets(targets)
    if g_pointTargeting.partnerOnlyTokenIds == nil or g_pointTargeting.partnerCasterToken == nil then
        return
    end

    --Attach to the in-flight cast when one already exists. Creating a fresh cast
    --here would discard whatever state that one carries, and refusing outright
    --(the original behaviour) silently dropped the caster swap on every ability
    --whose cast object is built earlier in the flow. RecordRetarget only appends.
    local cast = g_currentSymbols.cast
    if cast == nil then
        cast = ActivatedAbilityCast.new{
            ability = g_currentAbility,
            targets = targets,
            mode = g_currentSymbols.mode or 1,
            _tmp_targetArea = g_currentSymbols.targetArea,
        }
        g_currentSymbols.cast = cast
    end

    for charid, _ in pairs(g_pointTargeting.partnerOnlyTokenIds) do
        cast:RecordRetarget{
            retargetType = "caster",
            tokenid = charid,
            retargetid = charid,
            casterid = g_pointTargeting.partnerCasterToken.charid,
        }
    end
end

--- @type nil|{oncast: nil|function, oncancel: nil|function}
local g_invokerInfo = nil

--tokens we are force targeting based on them being in a radius. A mapping of tokenid -> token
--- @type table<string, CharacterToken>
local g_pointForceTargets = {}

--- @type function[] a list of functions we will call when we cancel casting.
local g_castingDestructors = {}

--Instant "apply on casting" duration effects, keyed by the behavior table that
--produced them. Each entry is { destructor = function|nil }. Tracked separately
--from g_castingDestructors so they can be re-evaluated (applied / removed) when the
--player switches the ability's mode mid-targeting.
--- @type table<table, {destructor: function|nil}>
local g_castingDurationEffects = {}

--Apply (or re-evaluate) the instant "apply on casting" duration effects of the
--current ability. Honors each behavior's filterTarget gate against the current
--`mode` symbol: behaviors whose gate now passes get their effect applied, behaviors
--whose gate no longer passes get their effect removed. Safe to call repeatedly.
local function RefreshCastingDurationEffects()
    if g_currentAbility == nil or g_token == nil then
        return
    end

    --collect the set of behaviors that are still instant duration effects on the
    --current ability, so we can drop tracking for any that no longer exist.
    local liveBehaviors = {}
    for _, behavior in ipairs(g_currentAbility.behaviors) do
        if behavior.typeName == "ActivatedAbilityApplyAbilityDurationEffect" then
            ---@cast behavior ActivatedAbilityApplyAbilityDurationEffect
            liveBehaviors[behavior] = true

            local shouldApply = behavior:CastingFilterPasses(g_token, g_currentSymbols)
            local entry = g_castingDurationEffects[behavior]
            local currentlyApplied = entry ~= nil and entry.destructor ~= nil

            if shouldApply and not currentlyApplied then
                local destructor = behavior:ApplyOnCasting(g_token, g_currentSymbols)
                g_castingDurationEffects[behavior] = { destructor = destructor }
            elseif (not shouldApply) and currentlyApplied then
                entry.destructor()
                g_castingDurationEffects[behavior] = { destructor = nil }
            end
        end
    end

    --tear down any tracked effects whose behavior is no longer present.
    for behavior, entry in pairs(g_castingDurationEffects) do
        if liveBehaviors[behavior] == nil then
            if entry.destructor ~= nil then
                entry.destructor()
            end
            g_castingDurationEffects[behavior] = nil
        end
    end
end

--Remove all instant duration effects and clear tracking. Called when casting ends.
local function ClearCastingDurationEffects()
    --Take the list before running it: a destructor calls game.Refresh, which can re-enter
    --this function (via restoreFromBackup -> cancelCasting) and must find nothing left to run.
    local effects = g_castingDurationEffects
    g_castingDurationEffects = {}
    for behavior, entry in pairs(effects) do
        if entry.destructor ~= nil then
            entry.destructor()
        end
    end
end

function IsCurrentlyUsingAbility()
    return g_currentAbility ~= nil
end

local function GetHeroicResourceOrMaliceCost(ability, symbols)
    symbols = symbols or g_currentSymbols

    local cost = ability:GetCost(g_token, symbols)
    if cost == nil or cost.details == nil then
        return nil
    end

    local heroicResourceEntry = nil
    for _, entry in ipairs(cost.details) do
        if entry.cost == CharacterResource.heroicResourceId or entry.cost == CharacterResource.maliceResourceId then
            heroicResourceEntry = entry
            break
        end
    end

    if heroicResourceEntry == nil then
        return nil
    end

    return heroicResourceEntry.quantity
end

--Consolidated overview constants/state. The file sits AT Lua 5.4's limit of
--200 locals per chunk (the engine REFUSES the file past it - luac 5.5 on the
--dev machine counts differently and misses it), so overview scalars live as
--fields here rather than as top-level locals. Add new module state HERE.
local OVERVIEW = {
    GUIDE_COLOR = "#7AC77A",
    FOOTER_ROWS = 3,
    FOOTER_ROW_POOL = 12,
    --Mini-row name length that still renders without ellipsis at the row
    --font; longer names drop the monster-band prefix (field test 33).
    ROW_NAME_CHARS = 22,
    STATUS_ICONS = 2,
    THREAT_COLOR = "#E06464",
    NOREACH_COLOR = "#E0A050",
    CHIP_CONDITION_ICONS = 2,
    LOCATE_PAN_TIME = 0.55,
    LOCATE_HOLD = 1.4,
    locateGeneration = {},
    tierFacetCache = {},
}

--P2-c1: LENSES (Decisions 8/21/27/31/49, X3). A lens is a FACET filter over
--the overview columns: it hides columns with no matching kit ability, dims
--(never hides) the non-matching chips inside the surviving columns, and sorts
--each column's chips by the lens's natural key. Facets are derived, never
--hand-tagged: keywords, behaviour types and the engine's own tier-text parser
--(ActivatedAbilityDrawSteelCommandBehavior.WalkParsedSegments - the regex
--rule matcher, NEVER substring search: "strained" is inside "restrained").
local OVERVIEW_LENSES = {
    { id = "all",     name = "All" },
    { id = "damage",  name = "Damage" },
    { id = "area",    name = "Area" },
    { id = "forced",  name = "Forced Move" },
    { id = "control", name = "Control" },
    { id = "malice",  name = "Malice" },
}
--Session-scoped: the lens survives menu close/open but not a reload.
local g_overviewLens = "all"

local function OverviewLensInfo(id)
    for _, lens in ipairs(OVERVIEW_LENSES) do
        if lens.id == id then
            return lens
        end
    end
    return OVERVIEW_LENSES[1]
end

local function OverviewLensIndex(id)
    for i, lens in ipairs(OVERVIEW_LENSES) do
        if lens.id == id then
            return i
        end
    end
    return 1
end

--Tier-text facets, cached by the exact text (the parser is regex-heavy and
--the same tier strings recur on every populate).
local function OverviewTierFacets(text)
    if type(text) ~= "string" or text == "" then
        return { damage = nil, forced = nil, control = false }
    end
    local cached = OVERVIEW.tierFacetCache[text]
    if cached ~= nil then
        return cached
    end
    local facets = { damage = nil, forced = nil, forcedVerb = nil, control = false, conditions = {} }
    local segments = nil
    pcall(function()
        segments = ActivatedAbilityDrawSteelCommandBehavior.WalkParsedSegments(text)
    end)
    for _, segment in ipairs(segments or {}) do
        local m = segment.match
        if type(m) == "table" then
            if m.damage ~= nil then
                local n = tonumber(string.match(tostring(m.damage), "^%s*(%d+)"))
                if n ~= nil and (facets.damage == nil or n > facets.damage) then
                    facets.damage = n
                end
            end
            if m.movement ~= nil and m.distance ~= nil then
                local n = tonumber(m.distance)
                if n ~= nil and (facets.forced == nil or n > facets.forced) then
                    facets.forced = n
                    facets.forcedVerb = tostring(m.movement)
                end
            end
            if m.condition ~= nil then
                facets.control = true
                local name = tostring(m.condition)
                name = string.upper(string.sub(name, 1, 1)) .. string.sub(name, 2)
                local seen = false
                for _, existing in ipairs(facets.conditions) do
                    if existing == name then
                        seen = true
                    end
                end
                if not seen then
                    facets.conditions[#facets.conditions + 1] = name
                end
            end
        end
    end
    OVERVIEW.tierFacetCache[text] = facets
    return facets
end

--Facets of one kit ability: booleans per lens plus the lens sort keys.
--  damage / damageValue (tier 2, Decision 21), area / areaSize,
--  forced / forcedDistance, control, malice / maliceCost.
local function OverviewAbilityFacets(ability)
    local facets = {
        damage = false, damageValue = 0,
        area = false, areaSize = 0,
        forced = false, forcedDistance = 0, forcedVerb = nil,
        control = false, conditions = {},
        malice = false, maliceCost = 0,
        multiTarget = false, summon = false, heals = false,
    }
    if ability == nil then
        return facets
    end
    pcall(function()
        facets.multiTarget = (tonumber(ability.numTargets) or 1) > 1 or ability.targetType == "all"
        if ability:HasKeyword("Area") == true then
            facets.multiTarget = false
        end
    end)
    pcall(function()
        facets.area = ability:HasKeyword("Area") == true
        if facets.area then
            facets.areaSize = tonumber(ability:try_get("radius")) or tonumber(ability.range) or 0
        end
    end)
    pcall(function()
        local cost = GetHeroicResourceOrMaliceCost(ability) or 0
        facets.malice = cost > 0
        facets.maliceCost = cost
    end)
    --Field test 21 (Ghoul Leap): effects can hide one level down - an
    --InvokeAbilityBehavior whose customAbility carries the real rule (Leap:
    --"1 damage; prone" in a nested DrawSteelCommandBehavior). The scanner
    --looks up to two levels into the abilities invokes hold (custom or a
    --module's registered type) and parses bare rule commands with the same tier-text parser.
    local scanBehaviors
    scanBehaviors = function(behaviorList, depth)
        for _, behavior in ipairs(behaviorList or {}) do
            local tn = behavior.typeName or ""
            if tn == "ActivatedAbilityPowerRollBehavior" then
                local tiers = behavior:try_get("tiers") or {}
                for i, text in ipairs(tiers) do
                    local f = OverviewTierFacets(text)
                    if f.damage ~= nil then
                        facets.damage = true
                        if i == 2 or (i == #tiers and facets.damageValue == 0) then
                            facets.damageValue = f.damage --[[@as number]] --checked ~= nil above
                        end
                    end
                    if f.forced ~= nil then
                        facets.forced = true
                        if f.forced > facets.forcedDistance then
                            facets.forcedDistance = f.forced
                            facets.forcedVerb = f.forcedVerb
                        end
                    end
                    if f.control then
                        facets.control = true
                        for _, name in ipairs(f.conditions) do
                            local seen = false
                            for _, existing in ipairs(facets.conditions) do
                                if existing == name then
                                    seen = true
                                end
                            end
                            if not seen then
                                facets.conditions[#facets.conditions + 1] = name
                            end
                        end
                    end
                end
            elseif tn == "ActivatedAbilityDamageBehavior" then
                facets.damage = true
            elseif string.find(tn, "Summon", 1, true) ~= nil then
                facets.summon = true
            elseif string.find(tn, "HealBehavior", 1, true) ~= nil
                or string.find(tn, "GrantTemporaryStamina", 1, true) ~= nil then
                --Field test 40 (Ricky): regain-stamina and temp-stamina
                --effects mark the ability (and its owner) as a healer.
                facets.heals = true
            elseif string.find(tn, "ForcedMovement", 1, true) ~= nil then
                facets.forced = true
                local d = tonumber(behavior:try_get("distance"))
                if d ~= nil and d > facets.forcedDistance then
                    facets.forcedDistance = d
                end
            elseif string.find(tn, "InflictCondition", 1, true) ~= nil
                or string.find(tn, "ApplyCondition", 1, true) ~= nil then
                facets.control = true
            elseif tn == "ActivatedAbilityDrawSteelCommandBehavior" then
                --applyto == "caster" is a self-effect (Zombie Dust: "The
                --zombie falls prone") - not something inflicted on targets.
                local rule = behavior:try_get("rule")
                if behavior:try_get("applyto") == "caster" then
                    rule = nil
                end
                if type(rule) == "string" and rule ~= "" then
                    local f = OverviewTierFacets(rule)
                    if f.damage ~= nil then
                        facets.damage = true
                        if facets.damageValue == 0 then
                            facets.damageValue = f.damage --[[@as number]] --checked ~= nil above
                        end
                    end
                    if f.forced ~= nil then
                        facets.forced = true
                        if f.forced > facets.forcedDistance then
                            facets.forcedDistance = f.forced
                            facets.forcedVerb = f.forcedVerb
                        end
                    end
                    if f.control then
                        facets.control = true
                        for _, name in ipairs(f.conditions) do
                            local seen = false
                            for _, existing in ipairs(facets.conditions) do
                                if existing == name then
                                    seen = true
                                end
                            end
                            if not seen then
                                facets.conditions[#facets.conditions + 1] = name
                            end
                        end
                    end
                end
            elseif tn == "ActivatedAbilityInvokeAbilityBehavior" and depth < 3 then
                --HeldAbility, not customAbility: it also covers module-registered invoke
                --types, and ignores a leftover customAbility once the type was changed.
                --The bound caster (when the bar's list bound one) lets a module's preview see who uses it.
                local invoked = behavior:HeldAbility(ability:try_get("_tmp_boundCaster"))
                if invoked ~= nil then
                    scanBehaviors(invoked:try_get("behaviors"), depth + 1)
                end
            elseif string.find(tn, "OngoingEffect", 1, true) ~= nil then
                --Only an ongoing effect that carries a CONDITION is control;
                --plain buffs (Defend's edge, Aid Attack) are not.
                local effectid = behavior:try_get("ongoingEffect")
                local info = nil
                if effectid ~= nil then
                    info = (dmhub.GetTable("characterOngoingEffects") or {})[effectid]
                end
                if info ~= nil and info.condition ~= nil and info.condition ~= "none" then
                    facets.control = true
                    local conditions = dmhub.GetTable(CharacterCondition.tableName) or {}
                    local cond = conditions[info.condition]
                    if cond ~= nil and cond.name ~= nil then
                        local seen = false
                        for _, existing in ipairs(facets.conditions) do
                            if existing == cond.name then
                                seen = true
                            end
                        end
                        if not seen then
                            facets.conditions[#facets.conditions + 1] = cond.name
                        end
                    end
                end
            end
        end
    end
    pcall(function()
        scanBehaviors(ability.behaviors or {}, 1)
    end)
    return facets
end

local function OverviewAbilityMatchesLens(facets, lens)
    if lens == nil or lens == "all" then
        return true
    end
    return facets[lens] == true
end

--Decision 21: Damage = tier-2 damage desc; Area = size desc; Forced Move =
--distance desc; Malice = cost asc; Control has no magnitude -> damage desc.
--ALL ties broken by tier-2 damage desc, then name.
local function OverviewLensLess(lens, a, fa, b, fb)
    if lens == "malice" and fa.maliceCost ~= fb.maliceCost then
        return fa.maliceCost < fb.maliceCost
    elseif lens == "area" and fa.areaSize ~= fb.areaSize then
        return fa.areaSize > fb.areaSize
    elseif lens == "forced" and fa.forcedDistance ~= fb.forcedDistance then
        return fa.forcedDistance > fb.forcedDistance
    end
    if fa.damageValue ~= fb.damageValue then
        return fa.damageValue > fb.damageValue
    end
    return a.name < b.name
end

--X14: the active lens's sort key, printed on a matching chip so the sort is
--legible ("6 damage per target", "Area 3", "Push 3", "Restrained",
--"1 Malice"). nil for the "All" lens or a non-matching chip.
local function OverviewLensKeyText(facets, lens)
    if facets == nil or lens == nil or lens == "all" or not OverviewAbilityMatchesLens(facets, lens) then
        return nil
    end
    if lens == "damage" then
        if facets.damageValue > 0 then
            return string.format("%d damage per target", facets.damageValue)
        end
        return "Damage"
    elseif lens == "area" then
        if facets.areaSize > 0 then
            return string.format("Area %d", facets.areaSize)
        end
        return "Area"
    elseif lens == "forced" then
        local verb = facets.forcedVerb or "Move"
        verb = string.upper(string.sub(verb, 1, 1)) .. string.sub(verb, 2)
        if facets.forcedDistance > 0 then
            return string.format("%s %d", verb, facets.forcedDistance)
        end
        return "Forced movement"
    elseif lens == "control" then
        if #facets.conditions > 0 then
            return table.concat(facets.conditions, ", ")
        end
        return "Applies an effect"
    elseif lens == "malice" then
        return string.format("%d Malice", facets.maliceCost)
    end
    return nil
end

--Decision 45: the token-UI glyph for each condition an ability can apply
--(charConditions iconid + display, powertable entries preferred - the same
--art players see on tokens). From facets.conditions (parser/effect names),
--matched by lowercased name, never substring.
local function OverviewConditionIcons(facets)
    local result = {}
    if facets == nil or facets.conditions == nil or #facets.conditions == 0 then
        return result
    end
    local table_ = dmhub.GetTable(CharacterCondition.tableName) or {}
    for _, name in ipairs(facets.conditions) do
        local wanted = string.lower(name)
        local best = nil
        for _, cond in unhidden_pairs(table_) do
            if string.lower(cond.name or "") == wanted then
                if best == nil or (cond.powertable and not best.powertable) then
                    best = cond
                end
            end
        end
        if best ~= nil and best.iconid ~= nil then
            result[#result + 1] = {
                name = best.name,
                icon = best.iconid,
                bgcolor = (best.display ~= nil and best.display.bgcolor) or "white",
            }
        end
    end
    return result
end

--Movement cross-section diagram during ability movement targeting.
--
--For any ability-driven movement preview -- forced move (push/pull/slide,
--"straightline"), regular movement/shift (pathfind), or teleport (direct) --
--show the same floating tooltip the manual token-drag uses, including the
--side-on movement cross-section diagram. We fire the SAME "tiletooltip" event
--the drag flow uses (handled in GameHud.lua, which builds the tooltip +
--CreateMovementDiagramPanel from movingToken/movingPath). GameHud gates the
--diagram on whether the path has vertically interesting features (elevation
--changes, walls climbed/flown over, falls, tokens crossed) -- see
--DiagramProfileFromPath -- so flat moves show no diagram regardless of type. We
--tear it down with GameHud.FinishTokenMoving.
--
--We deliberately do NOT call GameHud.TokenMoving to build the text: it reads
--many path fields (difficultSteps, squeezeSteps, waterSteps, hazards, ...) that
--are only populated on a real drag/move path. On a MarkMovementArrow move
--PREVIEW path some of those engine getters NRE (return nil), and TokenMoving then
--crashes on math.floor(nil). We only need movingToken/movingPath to reach the
--diagram, so we build a minimal, preview-safe text ourselves. See
--MOVEMENT_CROSS_SECTION_REFERENCE.md.
--Cross-section tooltip state (movement diagram + attack diagram) in ONE table: this
--chunk sits at Lua's 200-local ceiling, so a new top-level local does not parse.
local CrossSection = { movementShown = false, attackShown = false }

--- @param token CharacterToken the moving token
--- @param path LuaPath the previewed movement path
--- @param label nil|string already-translated movement-type noun ("Movement",
---        "Shift", "Teleport", "Forced Movement"); defaults to "Movement".
--- @param alternates nil|{path: LuaPath, label: string, tier: integer, loc: Loc, color: string}[]
---        lower-tier shortfall outcomes for tiered jumps; forwarded through the
---        tiletooltip event as movingPathAlternates so the movement diagram can
---        render ghost outcomes (multi-outcome rendering is engine work; the
---        GameHud handler ignores the arg until then).
--- @param damages nil|{collision: nil|number, fall: nil|number} predicted damage
---        numbers (already computed from the game rules); forwarded through the
---        tiletooltip event as movingPathDamages so the movement diagram draws
---        the same red "-N" annotations the map targeting labels show.
--- @param textOverride nil|string replaces the whole "<label>: <n> squares"
---        first line, for previews that are not a movement at all (a summon
---        placement reads "Goblin Runner appears here"). The elevation suffix is
---        still appended.
local function ShowMovementDiagram(token, path, label, alternates, damages, textOverride)
    --truthiness check: GameHud.instance is false (not nil) while the hud rebuilds.
    if token == nil or path == nil or not GameHud.instance then
        return
    end
    local dialog = GameHud.instance.dialog
    local sheet = dialog and dialog.sheet
    if sheet == nil then
        return
    end

    label = label or tr("Movement")

    --Minimal, preview-path-safe movement text (numSteps / origin / destination
    --are populated on a move preview path; the fields TokenMoving reads are not).
    local text = textOverride
    if text == nil then
        text = label
        if path.numSteps ~= nil then
            local distance = path.numSteps * dmhub.unitsPerSquare
            text = string.format("%s: %s %s", label, MeasurementSystem.NativeToDisplayString(distance), string.lower(MeasurementSystem.UnitName()))
        end
    end

    if path.origin ~= nil and path.destination ~= nil then
        local altitudeDelta = path.destination.altitude - path.origin.altitude
        if altitudeDelta < 0 then
            text = string.format(tr("%s (%d elevation)"), text, round(altitudeDelta))
        elseif altitudeDelta > 0 then
            text = string.format(tr("%s (+%d elevation)"), text, round(altitudeDelta))
        end
    end

    --Anchor outside the path's bounding box rather than at the destination tile,
    --which is exactly where the user is aiming. Same placement as the drag-move tooltip.
    local anchor, halign, valign = GameHud.MovementTooltipPlacement(token, path)

    sheet:FireEvent("tiletooltip", {
        loc = anchor,
        halign = halign,
        valign = valign,
        text = text,
        movingToken = token,
        movingPath = path,
        movingPathAlternates = alternates,
        movingPathDamages = damages,
    })
    CrossSection.movementShown = true
end

--Flight wheel: while a creature that is flying, or can fly and is walking, picks where an
--ability's pathfound move or shift (Advance, Disengage and the like) or willing straight-line
--move (Charge and the rushes) ends, the mouse wheel sets how far above or
--below its current altitude the move ends, as it does when dragging the token (a walker
--takes off for a move that ends in the air). The hover handler turns it on for such a
--pick (active), the poller panel inside the ability controller reads the wheel, and the
--dialed altitude reaches the move via g_currentSymbols.flightAltitude
--(AbilityRelocateCreature passes it to token:Move). Kept on a table: this file's main
--chunk is at Lua's 200-local limit.
DrawSteelActionBar._flight = {
    active = false,  --a flier is picking a pathfound move destination right now
    offset = 0,      --squares above (+) or below (-) its current altitude the move ends at
    adjusted = false, --the wheel moved since the last preview: snap offset to where it clamped
    ability = nil,   --the ability the offset was dialed for; a new cast starts again at 0
}

--- Whether the selected creature can dial a flight altitude: it is flying, or it can fly
--- and is walking (not swimming, burrowing or climbing, which have their own vertical rules,
--- matching the engine's drag wheel).
--- @return boolean
function DrawSteelActionBar._flight.CreatureCanDial()
    if g_token == nil or not g_token.valid then
        return false
    end
    local props = g_token.properties
    return props:IsFlying() or (props:CanFly() and props:CurrentMoveType() == "walk")
end

--- Whether the flight wheel applies to the current pick: a creature that can dial (see
--- CreatureCanDial) on a pathfound move or shift (Disengage and the like). The engine keeps
--- a shift a shift while it climbs, so it still provokes no opportunity attacks.
--- @param movementType nil|string from ActivatedAbility:GetMovementType
--- @return boolean
function DrawSteelActionBar._flight.Applies(movementType)
    return DrawSteelActionBar._flight.CreatureCanDial()
end

--Bottom-of-screen reminder that the wheel flies up or down (InputHint, GameHud.lua): while
--a creature that can fly is drag-moved (an ordinary drag; the engine gives it the wheel for
--the same creatures), or while the flight wheel is on for an ability move.
InputHint.Register{
    id = "flight-wheel",
    priority = 10,
    text = "Use {wheel} to fly up or down",
    visible = function()
        local flight = DrawSteelActionBar._flight
        if flight.active and g_currentAbility ~= nil and flight.ability == g_currentAbility then
            return flight.CreatureCanDial()
        end
        local token = rawget(GameHud, "dragMovingToken")
        if token == nil or not token.valid then
            return false
        end
        local props = token.properties
        return props:IsFlying() or (props:CanFly() and props:CurrentMoveType() == "walk")
    end,
}

--- Whether the flight wheel applies to a straight-line pick: a creature that can dial, on a
--- willing walk or shift along the line (a Charge or rush). Not a push, pull or slide, and not
--- a charge that may jump (its own planner lands it on the ground).
--- @param markOptions table from StraightMoveArrowOptions
--- @param hasCharge boolean StraightMoveArrowOptions added charge-jump options
--- @return boolean
function DrawSteelActionBar._flight.AppliesToStraightMove(markOptions, hasCharge)
    return (not hasCharge) and markOptions.forced ~= true
        and (markOptions.movementType == "walk" or markOptions.movementType == "shift")
        and DrawSteelActionBar._flight.CreatureCanDial()
end

--- Start previewing a move: a new ability starts the dial again at 0, the wheel is on only
--- when it applies, and the result is the absolute altitude to ask the engine for (nil while
--- the dial is at the creature's own altitude).
--- @param applies boolean
--- @return nil|integer
function DrawSteelActionBar._flight.BeginPreview(applies)
    local flight = DrawSteelActionBar._flight
    if flight.ability ~= g_currentAbility then
        flight.ability = g_currentAbility
        flight.offset = 0
    end
    flight.active = applies
    if applies and flight.offset ~= 0 then
        ---@cast g_token -nil
        return g_token.loc.altitude + flight.offset
    end
    return nil
end

--- Finish previewing a move. The engine clamps the climb to the ground and ceiling at the
--- destination; after a wheel turn, take the altitude the move ends at as the dial, so turns
--- past the ground or ceiling are not banked. The cast reads the altitude from the symbols.
--- @param requested nil|integer from BeginPreview
--- @param endAltitude nil|integer where the previewed move ends; nil to leave the dial as it is
function DrawSteelActionBar._flight.EndPreview(requested, endAltitude)
    local flight = DrawSteelActionBar._flight
    g_currentSymbols.flightAltitude = nil
    if requested ~= nil then
        if endAltitude ~= nil and flight.adjusted then
            ---@cast g_token -nil
            flight.offset = endAltitude - g_token.loc.altitude
        end
        g_currentSymbols.flightAltitude = endAltitude or requested
    end
    flight.adjusted = false
end

--- Turn the flight wheel off and forget the dialed height (the cast ended or was cancelled).
function DrawSteelActionBar._flight.Reset()
    local flight = DrawSteelActionBar._flight
    flight.active = false
    flight.offset = 0
    flight.adjusted = false
    flight.ability = nil
    g_currentSymbols.flightAltitude = nil
end

--- A tiny panel that polls the map wheel every frame while the flight wheel is active.
--- It lives in the ability controller, which is collapsed (and so does not think) when
--- nothing is being cast, so the wheel goes back to zooming the camera on its own.
--- @return Panel
function DrawSteelActionBar._flight.CreatePoller()
    return gui.Panel {
        width = 1,
        height = 1,
        thinkTime = 0.01,
        think = function(element)
            local flight = DrawSteelActionBar._flight
            if not flight.active or g_currentAbility == nil or flight.ability ~= g_currentAbility
                or not flight.CreatureCanDial() then
                return
            end

            --claims the wheel (no camera zoom) and returns the notches turned over the map.
            local wheel = dmhub.ConsumeMapWheel()
            if wheel == 0 then
                return
            end

            --A square of climb beyond the squares crossed costs a square of movement, so
            --never dial more than the ability's distance up or down.
            local maxSquares = math.max(0, math.floor(g_range / dmhub.unitsPerSquare))
            local offset = flight.offset + cond(wheel > 0, 1, -1)
            flight.offset = math.max(-maxSquares, math.min(maxSquares, offset))
            flight.adjusted = true

            --redraw the arrow and diagram at the new height.
            if g_abilityController ~= nil and g_abilityController.data.lastHoverLoc ~= nil then
                g_abilityController:FireEvent("maphover", g_abilityController.data.lastHoverLoc,
                    g_abilityController.data.lastHoverPoint)
            end
        end,
    }
end

--Hidden watch: a creature can stop being Hidden while a target is being picked (a charging
--hero lands next to a hidden monster, and the host's reveal arrives after the attack prompt
--opened). The target list is built once, so rebuild it when anyone's Hidden state changes.
DrawSteelActionBar._hiddenWatch = {
    signature = nil, --Hidden state of the map when the target list was last built
    pending = false, --a rebuild is already scheduled
}

--- Lists every creature on the map that is Hidden ("h") or invisible to this client ("!"),
--- as one string, so two calls can be compared to see whether either changed for anyone.
--- @return string
function DrawSteelActionBar._hiddenWatch.Signature()
    local parts = {}
    for _, token in ipairs(dmhub.allTokens) do
        if token.valid and not token.isObject and token.properties ~= nil then
            local hidden = token.properties:IsHidden()
            local invisible = token.hiddenFromLocalViewer
            if hidden or invisible then
                parts[#parts + 1] = token.charid .. (hidden and "h" or "") .. (invisible and "!" or "")
            end
        end
    end
    table.sort(parts)
    return table.concat(parts, ",")
end

--- Rebuilds the target list of the ability being cast, if one still is.
function DrawSteelActionBar._hiddenWatch.Rebuild()
    if g_currentAbility ~= nil and g_token ~= nil and g_token.valid then
        CalculateSpellTargeting()
    end
end

--- A tiny panel in the ability controller that watches creature changes while a target is
--- being picked, and rebuilds the target list when someone's Hidden state changed.
--- @return Panel
function DrawSteelActionBar._hiddenWatch.CreateWatcher()
    return gui.Panel {
        width = 1,
        height = 1,
        monitorGame = "/characters",
        refreshGame = function(element)
            local watch = DrawSteelActionBar._hiddenWatch
            if g_currentAbility == nil or watch.pending or watch.signature == nil then
                return
            end
            watch.pending = true
            --Compares a moment later, not now: the engine decides who this client can see in
            --its own token refresh, which can run after this change arrives.
            dmhub.Schedule(0.1, function()
                watch.pending = false
                if mod.unloaded or g_currentAbility == nil or watch.signature == nil then
                    return
                end
                if watch.Signature() ~= watch.signature then
                    watch.Rebuild()
                end
            end)
        end,
    }
end

local function ClearMovementDiagram()
    if not CrossSection.movementShown then
        return
    end
    CrossSection.movementShown = false
    --truthiness check: GameHud.instance is false (not nil) while the hud rebuilds.
    if GameHud.instance then
        GameHud.instance:FinishTokenMoving()
    end
end

--Attack cross-section: while hovering a target during ability targeting, a side-on
--diagram of the terrain between the attacker and the target with the sightline the
--cover rules used (see MovementCrossSection.SetAttackCrossSection). Only shown when
--the engine reports something vertical worth seeing (the creatures on different
--floors, at different altitudes or airborne, ground rising/falling between them, a solid or height-limited
--wall crossed, or cover that came from the terrain) -- a flat shot shows nothing, so
--ordinary targeting is unchanged. Rides the same "tiletooltip" event + diagram panel
--as the movement diagram (GameHud.lua), anchored outside the attacker/target box so it
--never covers the arrow.
--
--Teardown is deliberately unconditional and called from every exit: unhover, both
--line-of-sight mark helpers (adopt AND clear -- clicking a target adopts the hover
--arrow as a persistent ray without ever unhovering, which used to leave the diagram
--on screen), and cancelCasting. The engine scene is released on every call, not just
--when we believe we own the tooltip, so a lost flag can never strand the render texture.
function CrossSection.ClearAttack()
    dmhub.ClearAttackCrossSection()
    if not CrossSection.attackShown then
        return
    end
    CrossSection.attackShown = false
    --truthiness check: GameHud.instance is false (not nil) while the hud rebuilds.
    if GameHud.instance then
        GameHud.instance:FinishTokenMoving()
    end
end

--- @param sourceToken CharacterToken the attacker (or the relay the arrow is drawn from)
--- @param targetToken CharacterToken the hovered target
function CrossSection.ShowAttack(sourceToken, targetToken)
    if sourceToken == nil or targetToken == nil or not GameHud.instance then
        CrossSection.ClearAttack()
        return
    end
    if not sourceToken.valid or not targetToken.valid or sourceToken.charid == targetToken.charid then
        CrossSection.ClearAttack()
        return
    end
    local dialog = GameHud.instance.dialog
    local sheet = dialog and dialog.sheet
    if sheet == nil then
        CrossSection.ClearAttack()
        return
    end

    local result = dmhub.SetAttackCrossSection{attacker = sourceToken, target = targetToken}
    if result == nil or not result.interesting then
        dmhub.ClearAttackCrossSection()
        CrossSection.ClearAttack()
        return
    end

    local text
    --absolute across floors (token.altitude is relative to the token's own floor).
    local delta = result.altitudeDelta
    if delta > 0 then
        text = string.format(tr("Target is %d higher"), delta)
    elseif delta < 0 then
        text = string.format(tr("Target is %d lower"), -delta)
    else
        text = tr("Line of Effect")
    end

    ---@type nil|string
    local what = result.description
    if what == "ridge" then
        what = tr("the terrain")
    elseif what == "floor" then
        what = tr("the floor")
    elseif what == "none" or what == nil or what == "" then
        what = nil
    end
    if result.cover == 0 then
        text = string.format("%s\n<color=#aaffaaff>%s</color>", text, tr("Clear line of effect"))
    elseif result.cover == 3 then
        text = string.format("%s\n<color=#ffaaaaff>%s</color>", text, cond(what ~= nil, string.format(tr("No line of effect: blocked by %s"), what), tr("No line of effect")))
    else
        text = string.format("%s\n<color=#ffdd88ff>%s</color>", text, cond(what ~= nil, string.format(tr("Cover from %s"), what), tr("Cover")))
    end

    local anchor, halign, valign = GameHud.AttackTooltipPlacement(sourceToken, targetToken)
    sheet:FireEvent("tiletooltip", {
        loc = anchor,
        halign = halign,
        valign = valign,
        text = text,
        attackDiagram = result,
    })
    CrossSection.attackShown = true
end

--Tiered-jump hover state: markers on the tiles where lower-tier (shortfall)
--jumps land, plus the tier the hovered tile requires (read by the confirm
--label) and whether even the top tier cannot reach it. Rebuilt on every
--hover; cleared when the hover moves or targeting ends.
local g_jumpShortfallMarkers = {}
local g_jumpHoverRequiredTier = nil
local g_jumpHoverUnreachable = false

local function ClearJumpShortfallMarkers()
    for _, marker in ipairs(g_jumpShortfallMarkers) do
        marker:Destroy()
    end
    g_jumpShortfallMarkers = {}
    g_jumpHoverRequiredTier = nil
    g_jumpHoverUnreachable = false
end

local function ClearPointTargeting()
    ClearMovementDiagram()
    ClearJumpShortfallMarkers()

    if g_pointTargeting.labelsAtPathEnd ~= nil then
        for _, label in ipairs(g_pointTargeting.labelsAtPathEnd) do
            label:Destroy()
        end
    end

    if g_pointTargeting.fallingShape ~= nil then
        g_pointTargeting.fallingShape:Destroy()
    end

    if g_pointTargeting.fallDamageLabel ~= nil then
        g_pointTargeting.fallDamageLabel:Destroy()
    end

    if g_pointTargeting.chargeJumpLabel ~= nil then
        g_pointTargeting.chargeJumpLabel:Destroy()
    end

    if g_pointTargeting.label ~= nil then
        g_pointTargeting.label:Destroy()
    end

    if g_pointTargeting.radius ~= nil then
        g_pointTargeting.radius:Destroy()
    end

    if g_pointTargeting.partnerRadius ~= nil then
        g_pointTargeting.partnerRadius:Destroy()
    end

    if g_pointTargeting.labelsAtThroughCreatures ~= nil then
        for _, marker in ipairs(g_pointTargeting.labelsAtThroughCreatures) do
            marker:Destroy()
        end
    end

    g_pointTargeting = {}
end

--- Fire movementplan on every token but the caster so opportunity-attack warning
--- arrows can compute during ability-targeted movement. Mirrors the drag broadcast
--- in CharacterToken.cs (FireHudEventRecursive("movementplan", ...)). The token-side
--- handler in DrawSteelTokenHud.lua filters by movementType; teleport/shift/forced
--- are no-ops there.
--- @param caster nil|CharacterToken the moving token
--- @param path nil|LuaPath the planned path; nil clears prior warnings
--- @param movementType nil|string "walk"|"move"|"jump"|"teleport"|"shift"|"forced"|nil
local function BroadcastMovementPlan(caster, path, movementType)
    if caster == nil then
        return
    end
    for _, tok in ipairs(dmhub.allTokens) do
        if tok ~= nil and tok.valid and tok.charid ~= caster.charid and tok.sheet ~= nil then
            tok.sheet:FireEventTree("movementplan", tok, caster, path, movementType)
        end
    end
end

local function PushCasterToken(token)
    if token == nil then
        return
    end

    dmhub.tokenInfo:PushSelectedTokenOverride(token)

    g_casterTokenStack[#g_casterTokenStack + 1] = token
    g_token = token
    print("ActionBar:: push g_token =", g_token)
    g_creature = g_token.properties
end

--The first of the selection with a token on the board. A creature selected
--off the board (a tabletop card's) has no abilities to use here: casting and
--moving need its token.
--- @return nil|CharacterToken
function DrawSteelActionBar._operate.SelectedBoardToken()
    for _, tok in ipairs(dmhub.selectedOrPrimaryTokens) do
        if tok.onBoard then
            return tok
        end
    end
    return nil
end

--The token the bar is bound to when no cast has pushed a caster: the object
--being operated, else the selection.
--- @return nil|CharacterToken
function DrawSteelActionBar._operate.BaseBarToken()
    if DrawSteelActionBar._operate.operation ~= nil then
        return DrawSteelActionBar._operate.operation.object
    end
    return DrawSteelActionBar._operate.SelectedBoardToken()
end

local function TryPopCasterToken()
    if #g_casterTokenStack == 0 then
        return false
    end

    dmhub.tokenInfo:PopSelectedTokenOverride()
    g_token = DrawSteelActionBar._operate.BaseBarToken()
    print("ActionBar:: pop g_token =", g_token)
    g_creature = g_token and g_token.properties or nil

    g_casterTokenStack[#g_casterTokenStack] = nil
    return true
end

--True while the bar is showing an operated object's abilities (and not some
--other caster pushed on top of it by an invoked cast).
--- @return boolean
function DrawSteelActionBar._operate.IsOperatingBound()
    return DrawSteelActionBar._operate.operation ~= nil and g_token ~= nil and g_token.valid and g_token.charid == DrawSteelActionBar._operate.operation.object.charid
end

--The token whose action economy the drawers show and spend: the operator
--while operating, otherwise the bar's own token. Only called while the bar
--is bound to a token.
--- @return CharacterToken
function DrawSteelActionBar._operate.ResourceToken()
    if DrawSteelActionBar._operate.IsOperatingBound() then
        return DrawSteelActionBar._operate.operation.operator
    end
    return g_token --[[@as CharacterToken]]
end

--- @param norefresh nil|boolean true when called from inside the bar's own refresh
function DrawSteelActionBar._operate.EndOperating(norefresh)
    if DrawSteelActionBar._operate.operation == nil then
        return
    end

    --A cast in flight is cancelled first: it may have pushed a caster of its
    --own, which has to come off the override stack before ours does.
    if g_currentAbility ~= nil and g_abilityController ~= nil then
        g_abilityController:FireEvent("cancelCasting")
    end

    DrawSteelActionBar._operate.operation = nil
    dmhub.tokenInfo:PopSelectedTokenOverride()

    if DrawSteelActionBar._operate.promptShown then
        DrawSteelActionBar._operate.promptShown = false
        DrawSteelActionBar.ClearCastPrompt()
    end

    if (not norefresh) and g_actionBar ~= nil and g_actionBar.valid then
        g_actionBar:FireEventTree("closemenu")
        g_actionBar:FireEventTree("refresh")
    end
end

--- Bind the action bar to objectToken's adjacent-creature abilities, with
--- operatorToken spending the actions (a hero firing a Field Ballista). The
--- object becomes the selected-token override, so the character panel shows it.
--- @param operatorToken CharacterToken
--- @param objectToken CharacterToken
--- @return boolean started
function DrawSteelActionBar.BeginOperating(operatorToken, objectToken)
    if not ActivatedAbility.CanOperate(operatorToken, objectToken) then
        return false
    end

    DrawSteelActionBar._operate.EndOperating(true)

    if g_currentAbility ~= nil and g_abilityController ~= nil then
        g_abilityController:FireEvent("cancelCasting")
    end

    DrawSteelActionBar._operate.operation = { operator = operatorToken, object = objectToken }
    dmhub.tokenInfo:PushSelectedTokenOverride(objectToken)

    if g_actionBar ~= nil and g_actionBar.valid then
        g_actionBar:FireEventTree("closemenu")
        g_actionBar:FireEventTree("refresh")
    end
    return true
end

--- Cast an object's only adjacent-creature ability straight from a click on
--- the object (a Candelabra's Throw), without binding the bar to the object.
--- Runs through invokeAbility, so the drawers hide while it is aimed and
--- Escape or cancelling returns the bar to the creature.
--- @param creatureToken CharacterToken the adjacent creature using it
--- @param objectToken CharacterToken
--- @param ability ActivatedAbility from ActivatedAbility.GetSingleAdjacentAbility
function DrawSteelActionBar.CastAdjacentAbility(creatureToken, objectToken, ability)
    if gamehud == nil or gamehud.actionBarPanel == nil then
        return
    end

    DrawSteelActionBar._operate.EndOperating(true)
    if g_currentAbility ~= nil and g_abilityController ~= nil then
        g_abilityController:FireEvent("cancelCasting")
    end

    --a granted ability is the creature's own; an operated one is cast by the
    --object, with the creature paying (operatorTokenId on the clone).
    local caster = cond(ability.grantedToAdjacentCreatures, creatureToken, objectToken)
    gamehud.actionBarPanel:FireEventTree("invokeAbility", caster, ability, {})
end

--- Stop operating an object and return the bar to the operator.
function DrawSteelActionBar.EndOperating()
    DrawSteelActionBar._operate.EndOperating()
end

--- @return nil|{operator: CharacterToken, object: CharacterToken}
function DrawSteelActionBar.GetOperation()
    return DrawSteelActionBar._operate.operation
end

--- Warning text for a channeled-resource chip (e.g. Call Forth's essence) when
--- spending that much would summon a Summoner past their minion limit, else nil.
--- Warn only: the chip stays selectable. Strict rules cap the summons at placement.
--- On the global table: this file is at the 200-local limit.
--- @param ability ActivatedAbility the ability being cast.
--- @param caster creature the casting creature.
--- @param symbols table the cast's current symbols (mode etc.).
--- @param charges number the charges this chip would spend.
--- @return string|nil
function DrawSteelActionBar.MinionLimitWarning(ability, caster, symbols, charges)
    local maxMinions = caster:CalculateNamedCustomAttribute("MaximumMinions") or 0
    if maxMinions <= 0 then
        return nil
    end

    --Only fixed counts are checked; a rolled number of summons is unknown until cast.
    local summonCount = 0
    for _, behavior in ipairs(ability:try_get("behaviors") or {}) do
        --Same mode filter the cast uses: a behavior tied to other modes won't run.
        local behaviorModes = behavior:try_get("modesSelected", {})
        local inMode = (not ability.multipleModes) or #behaviorModes == 0 or table.contains(behaviorModes, symbols.mode)
        if inMode and behavior.typeName == "ActivatedAbilitySummonBehavior" and not behavior:try_get("ignoreSummonerLimits", false) then
            local chipSymbols = { mode = symbols.mode, charges = charges }
            local result = dmhub.EvalGoblinScript(behavior:try_get("numSummons", "1"), GenerateSymbols(caster, chipSymbols), "Minion limit preview for " .. ability.name)
            summonCount = summonCount + math.floor(tonumber(result) or 0)
        end
    end
    if summonCount <= 0 then
        return nil
    end

    --Minions picked to be sacrificed for this cast die before it summons, so they free room.
    local leaving = DrawSteelActionBar._costReducers.MinionsLeaving(symbols)
    local limitInfo = caster:GetSummonerLimitInfo(0, summonCount - leaving)
    if not limitInfo.exceededMinions then
        return nil
    end
    return string.format("You have a minion limit of %d.", limitInfo.maxMinions)
end

--An object caster turning to face its target while an ability with "Turn to
--Face Target" is aimed (a Field Ballista's Release Bolt). The engine eases the
--turn at the object's Turn Speed and streams it live to the other players; the
--final facing is saved when the ability is cast. On the global table: this file
--is at the 200-local limit.
--- @class ActionBarAim
--- @field token nil|CharacterToken The object currently being aimed.
DrawSteelActionBar._aim = { token = nil }

--Where the ability is pointing: its first chosen target, else the token or map
--point under the mouse.
--- @return nil|{x: number, y: number}
function DrawSteelActionBar._aim.TargetPoint()
    local chosen = g_targetsChosen[1]
    if chosen ~= nil then
        local tok = dmhub.GetTokenById(chosen)
        if tok ~= nil and tok.valid then
            return tok.pos
        end
    end
    local hovered = dmhub.tokenHovered
    if hovered ~= nil and hovered.valid and (g_token == nil or hovered.charid ~= g_token.charid) then
        return hovered.pos
    end
    return dmhub.GetMouseWorldPoint()
end

--Polled with the operate upkeep: aims the caster while such an ability is being
--targeted, and lets go (turning back) if the cast is abandoned.
function DrawSteelActionBar._aim.Update()
    local aim = DrawSteelActionBar._aim
    local caster = g_token
    local aiming = g_currentAbility ~= nil and g_currentAbility.aimCasterAtTarget
        and caster ~= nil and caster.valid and caster.isObject and caster.objectComponent ~= nil

    if aim.token ~= nil and ((not aiming) or caster == nil or aim.token.charid ~= caster.charid) then
        if aim.token.valid and aim.token.objectComponent ~= nil then
            aim.token.objectComponent:ClearAim()
        end
        aim.token = nil
    end

    if not aiming or caster == nil then
        return
    end

    local point = aim.TargetPoint()
    if point ~= nil then
        caster.objectComponent:AimAt(point.x, point.y)
        aim.token = caster
    end
end

--Called as the ability is cast: points at the chosen target and keeps that facing.
--- @param casterToken nil|CharacterToken
--- @param targets nil|table The cast's targets ({token=} or {loc=} entries).
function DrawSteelActionBar._aim.Commit(casterToken, targets)
    local aim = DrawSteelActionBar._aim
    if aim.token == nil or casterToken == nil or aim.token.charid ~= casterToken.charid then
        return
    end

    local target = targets ~= nil and targets[1] or nil
    if target ~= nil and target.token ~= nil and target.token.valid then
        casterToken.objectComponent:AimAt(target.token.pos.x, target.token.pos.y)
    end
    casterToken.objectComponent:CommitAim()
    aim.token = nil
end

--Teleport destination check that respects altitude. The engine's requireEmpty
--treats a creature as filling its whole column, which forbade teleporting into
--the air above another creature. Here a space is blocked only when another
--creature's vertical span (altitude up to altitude + height) overlaps the
--mover's span at the chosen landing altitude.
--- @param mover CharacterToken The creature being teleported (never blocks itself).
--- @param locs Loc[] The squares the mover would occupy.
--- @param altitude number The chosen landing altitude, in tiles.
--- @return boolean
function DrawSteelActionBar.TeleportSpaceBlocked(mover, locs, altitude)
    local moverTop = altitude + math.max(1, mover.characterHeight)
    for _, loc in ipairs(locs) do
        for _, tok in ipairs(dmhub.GetTokensAtLoc(loc) or {}) do
            if tok.charid ~= mover.charid then
                local bottom = tok.loc.altitude
                local top = bottom + math.max(1, tok.characterHeight)
                if altitude < top and bottom < moverTop then
                    return true
                end
            end
        end
    end
    return false
end

--Polled by the bar's container, since nothing refreshes the bar when a token
--merely moves. Ends operating once the operator can no longer operate the
--object, and keeps "Operating X [Stop]" in the cast prompt whenever no cast
--is using that prompt.
function DrawSteelActionBar._operate.Upkeep()
    local operate = DrawSteelActionBar._operate
    local operation = operate.operation
    if operation == nil then
        return
    end

    if g_currentAbility ~= nil or #g_casterTokenStack > 0 then
        --A cast may put its own prompt up; ours goes back once it is done.
        operate.promptShown = false
        return
    end

    if not ActivatedAbility.CanOperate(operation.operator, operation.object) then
        operate.EndOperating()
        return
    end

    --Hidden while a drawer menu is open, which it would otherwise sit on top of.
    local menu = operate.menuPanel
    if menu ~= nil and menu.valid and not menu:HasClass("hidden") then
        if operate.promptShown then
            operate.promptShown = false
            DrawSteelActionBar.ClearCastPrompt()
        end
        return
    end

    if not operate.promptShown then
        operate.promptShown = DrawSteelActionBar.ShowCastPrompt{
            --"Using" for an object that only grants abilities (a Candelabra).
            text = string.format("%s %s", cond(ActivatedAbility.HasOperatedAbilities(operation.object), "Operating", "Using"), creature.GetTokenDescription(operation.object)),
            choices = {
                { text = "Stop", click = function() operate.EndOperating() end },
            },
        }
    end
end

--Clicking the creature that is operating an object takes the bar back to it.
if TokenUI ~= nil and TokenUI.RegisterClickHandler ~= nil then
    TokenUI.RegisterClickHandler("operateObject", function(token)
        local operation = DrawSteelActionBar._operate.operation
        if operation == nil or token == nil or token.charid ~= operation.operator.charid then
            return false
        end
        DrawSteelActionBar._operate.EndOperating()
        return true
    end)
end

--- @type nil|string
local g_prevCharid

--- @type table<string, number>
local g_resources

--- @type ActivatedAbility[]
local g_abilities
local g_initiative

--Writes a line to the log when the action bar hides, shows, or ignores a click.
--A player once could not act for the rest of their turn and the log could not say why.
function DrawSteelActionBar._diag(event, detail)
    local tokenName = "nil"
    if g_token ~= nil and g_token.valid then
        tokenName = g_token.name or g_token.charid
    end
    print(string.format("ACTIONBARDIAG:: %s %s token=%s abilities=%d casting=%s stack=%d T=%.2f",
        event, detail or "", tostring(tokenName), g_abilities ~= nil and #g_abilities or -1,
        g_currentAbility ~= nil and g_currentAbility.name or "nil", #g_casterTokenStack, dmhub.Time()))
end

local g_newActionBar = setting {
    id = "newactionbar",
    description = "Use New Action Bar",
    storage = "preference",
    section = "General",
    default = true,
    editor = "check",
}

local g_preferredForcedMovementType = setting {
    id = "preferredforcedmovementtype",
    storage = "preference",
    default = "none",
}

-- Transient highlight for an ability revealed from search (on-map monster
-- ability result). Pulsed via Panel:PulseClass, so the @accent fill applies
-- instantly then fades over transitionTime. Merged into the action bar root
-- cascade so it resolves on the ability headings inside an opened drawer menu.
-- Each reveal pulse fades the accent IN over SEARCH_REVEAL_FADE (eased), HOLDS
-- it, fades OUT over the same time, then a slight SEARCH_REVEAL_GAP pause before
-- the next - a gentle "here I am" breathe rather than a strobe (matches the
-- sheet reveal).
local SEARCH_REVEAL_FADE = 0.8
local SEARCH_REVEAL_HOLD = 0.3
local SEARCH_REVEAL_GAP = 0.1
local SEARCH_REVEAL_PULSES = 3
local SEARCH_REVEAL_RULE = {
    selectors = { "abilityHeading", "searchReveal" },
    bgcolor = "@accent",
    transitionTime = SEARCH_REVEAL_FADE,
    easing = "easeInOutSine",
}

-- True while the director has the game in respite mode. During a respite the
-- initiative queue is hidden and its gameMode is "respite" (same check as the
-- End Respite bar in MCDMInitiativeBar).
--
-- Respite activities are hosted by two different drawers depending on this: the
-- dedicated respite drawer during a respite, and the maneuver drawer outside of
-- one. Every site that routes them has to read the gate the same way, so they
-- all call through here.
local function InRespiteMode()
    local q = dmhub.initiativeQueue
    return q ~= nil and q.hidden and q.gameMode == "respite"
end

-- Which drawer an ability lives in, mirroring the per-type filtering the
-- "menu" event applies to g_abilities. Returns the drawer's `type` string, or
-- nil when the ability is not surfaced by any drawer (then the reveal is a
-- no-op). Used by Search.RevealActionBarAbility below.
local function DrawerTypeForAbility(ability)
    local cat = ability.categorization
    if cat == "Malice" then
        return "malice"
    end
    if cat == "Trigger" or cat == "Villain Action" then
        return "trigger"
    end
    if cat == "Move" then
        return "move"
    end
    local rid = ability.actionResourceId
    if rid == CharacterResource.actionResourceId then
        return "action"
    end
    if rid == CharacterResource.respiteActivityId then
        --Respite activities live in their own drawer during a respite, and under
        --the maneuver drawer outside of one. The novel-ability pip has to follow
        --them, or a newly gained respite activity would flag a hidden drawer.
        if InRespiteMode() then
            return "respite"
        end
        return "maneuver"
    end
    if rid == CharacterResource.maneuverResourceId
        or rid == "none"
        or rid == CharacterResource.freeManeuverResourceId then
        --Free / maneuver abilities all surface in the maneuver drawer.
        return "maneuver"
    end
    return nil
end

-- =============================================================================
-- Novel ability tracking.
--
-- Every time the bar regenerates g_abilities for a creature we diff the list
-- against the last snapshot we took for that creature. Anything that wasn't
-- there before is "novel" and gets flagged, so a hero who just levelled up (or
-- picked up a kit/item, or was granted an ability by an effect mid-combat)
-- gets a nudge toward the new toy instead of having to go hunting for it.
--
-- The record is deliberately temporary: a plain in-memory table, cleared on
-- restart or Lua reload. A creature's FIRST snapshot in a session is a silent
-- baseline - nothing is novel - otherwise every token you select at session
-- start would light up every drawer.
--
-- Three states per ability key:
--   g_seenAbilities[charid][key]   - we have seen this ability before (never
--                                    cleared, so an ability that comes and goes
--                                    with an effect only announces itself once)
--   g_novelAbilities[charid][key]  - novel and unacknowledged. Puts the marker
--                                    on the corner of the owning drawer.
--   g_ackedNovelAbilities[key]     - novel, drawer marker already dismissed by
--                                    opening it. Puts the marker on the ability
--                                    row inside the open menu. Cleared - for
--                                    good - when the menu closes.
-- =============================================================================
local g_seenAbilities = {}
local g_novelAbilities = {}
local g_ackedNovelAbilities = {}
local g_ackedNovelCharid = nil

--Stable per-ability identity. Melee/ranged bifurcations are DeepCopies of one
--parent so they share a guid; the variation flags separate them.
local function NovelAbilityKey(ability)
    local ok, key = pcall(function()
        local guid = ability:try_get("guid") or ability.name
        --Each steal is a fresh arrival, even if the same ability was stolen before.
        local stolenStamp = ability:try_get("stolenStamp")
        if stolenStamp ~= nil then
            guid = guid .. ":stolen:" .. stolenStamp
        end
        if ability:try_get("isMeleeVariation") then
            return guid .. ":melee"
        elseif ability:try_get("isRangedVariation") then
            return guid .. ":ranged"
        end
        return guid
    end)

    if not ok then
        return nil
    end

    return key
end

--Diff the freshly generated ability list against our snapshot for this
--creature. Returns true when the set of drawer markers changed.
local function UpdateNovelAbilities(charid, abilities)
    if charid == nil then
        return false
    end

    local current = {}
    local count = 0
    for _, ability in ipairs(abilities or {}) do
        local key = NovelAbilityKey(ability)
        if key ~= nil then
            current[key] = DrawerTypeForAbility(ability) or false
            count = count + 1
        end
    end

    --A creature mid-load can briefly report no abilities at all. Never take
    --that as a baseline, or everything it really has turns up "novel".
    if count == 0 then
        return false
    end

    local seen = g_seenAbilities[charid]
    if seen == nil then
        --First sighting this session: baseline only.
        g_seenAbilities[charid] = current
        return false
    end

    local novel = g_novelAbilities[charid]
    local changed = false
    for key, drawerType in pairs(current) do
        if seen[key] == nil then
            seen[key] = drawerType
            --Abilities no drawer surfaces (drawerType false) are recorded as
            --seen but never flagged - there would be nowhere to show them.
            if drawerType then
                novel = novel or {}
                if novel[key] == nil and g_ackedNovelAbilities[key] == nil then
                    novel[key] = drawerType
                    changed = true
                end
            end
        end
    end

    --Retire flags for abilities that have since gone away again (a granting
    --effect expired before the player ever opened the drawer). Otherwise the
    --badge would sit there pointing at a menu that no longer lists it.
    if novel ~= nil then
        for key, _ in pairs(novel) do
            if current[key] == nil then
                novel[key] = nil
                changed = true
            end
        end
    end

    g_novelAbilities[charid] = novel

    return changed
end

--Does this drawer currently own any unacknowledged novel abilities?
local function DrawerHasNovelAbilities(charid, drawerType)
    if charid == nil or drawerType == nil then
        return false
    end

    local novel = g_novelAbilities[charid]
    if novel == nil then
        return false
    end

    for _, t in pairs(novel) do
        if t == drawerType then
            return true
        end
    end

    return false
end

local function AbilityIsNovel(ability)
    if g_ackedNovelCharid == nil then
        return false
    end

    local key = NovelAbilityKey(ability)
    return key ~= nil and g_ackedNovelAbilities[key] ~= nil
end

--The menu for this drawer is opening: move its novel abilities from
--"drawer marker" to "ability row marker". Returns true if anything moved.
local function AcknowledgeNovelAbilities(charid, drawerType)
    g_ackedNovelAbilities = {}
    g_ackedNovelCharid = charid

    if charid == nil or drawerType == nil then
        return false
    end

    local novel = g_novelAbilities[charid]
    if novel == nil then
        return false
    end

    local moved = false
    for key, t in pairs(novel) do
        if t == drawerType then
            g_ackedNovelAbilities[key] = true
            novel[key] = nil
            moved = true
        end
    end

    return moved
end

--The menu closed: the acknowledged abilities have now been shown to the
--player, so they stop being novel entirely.
local function ClearAcknowledgedNovelAbilities()
    local hadAny = next(g_ackedNovelAbilities) ~= nil
    g_ackedNovelAbilities = {}
    g_ackedNovelCharid = nil
    return hadAny
end

--Marker pip. Used both on the corner of a drawer and on an ability row; the
--"onAbility" variant sits inside the row rather than overhanging the corner.
--Non-interactable so a click lands on the drawer/row underneath it. Drive it
--with the "setNovel" event.
local function NovelContentMarker(extraClass)
    local resultPanel

    resultPanel = gui.Panel {
        classes = { "novelMarker", "collapsed", extraClass },
        floating = true,
        interactable = false,
        bgimage = "panels/square.png",

        --Slow breathe so it reads as "look here" without strobing. Only ticks
        --while the marker is actually up.
        think = function(element)
            element:SetClass("pulse", not element:HasClass("pulse"))
        end,

        setNovel = function(element, novel)
            if novel == element.data.novel then
                return
            end
            element.data.novel = novel
            element:SetClass("collapsed", not novel)
            element.thinkTime = cond(novel, 0.8, nil)
            if novel then
                element:FireEvent("think")
            else
                element:SetClass("pulse", false)
            end
        end,

        data = { novel = false },
    }

    return resultPanel
end

local NOVEL_MARKER_RULES = {
    {
        --Matches the standard new-content badge (gui.NewContentAlert): a
        --solid red circle so alerts read the same everywhere.
        selectors = { "novelMarker" },
        width = 14,
        height = 14,
        bgcolor = "#ee4444",
        cornerRadius = 7,
        halign = "right",
        valign = "top",
        margin = -4,
    },
    {
        --On an ability row the pip badges the top-left corner of the ability
        --icon. Top-right is taken there by the cost diamond.
        selectors = { "novelMarker", "onAbility" },
        width = 12,
        height = 12,
        cornerRadius = 6,
        halign = "left",
        valign = "top",
        margin = 3,
    },
    {
        selectors = { "novelMarker", "pulse" },
        brightness = 2,
        transitionTime = 0.8,
        easing = "easeInOutSine",
    },
}


--Director multi-monster overview column footer (slice (d)); see the
--OverviewColumnFooter block above ActionSubMenu for the design notes.
--Merged into the action bar root's cascade like NOVEL_MARKER_RULES so
--the rules resolve on columns inside an open action menu.
--Pooled row count: the signals view shows OVERVIEW.FOOTER_ROWS then "+N
--more"; the owner-selection prompt (slice (e)) may show up to this many
--selectable members before its own "+N more".

local OVERVIEW_FOOTER_RULES = {
    {
        selectors = { "overviewFooter" },
        width = 205,
        height = "auto",
        flow = "vertical",
        halign = "center",
        bgimage = true,
        bgcolor = "#1D1D1D",
        borderColor = "#606060",
        borderWidth = 1.5,
        pad = 4,
        borderBox = true,
    },
    {
        selectors = { "overviewFooter", "hover" },
        borderColor = "white",
        brightness = 1.2,
        transitionTime = 0.1,
    },
    {
        selectors = { "overviewFooterHeader" },
        width = "100%",
        height = "auto",
        flow = "horizontal",
        halign = "left",
        valign = "top",
    },
    {
        selectors = { "overviewFooterText" },
        width = "100%-40",
        height = "auto",
        flow = "vertical",
        halign = "left",
        valign = "center",
        lmargin = 6,
    },
    --F2-4: every text in the footer sits at the X11 READ floor (12px) or
    --above; 11px was reported unreadable on a laptop. Names never wrap and
    --ellipsize instead of overflowing the column border.
    --P2-c1 lens bar, field-test-4 restyle: flat and quiet (icon-rail
    --spirit) - no box, no border; a row of text tabs, active = gold with a
    --2px underline, zero-count tabs dimmed but pressable. The row keeps a
    --near-black translucent backing so it reads over any map and eats the
    --click (never a click-through to the map).
    {
        selectors = { "overviewLensBar" },
        width = "auto",
        height = "auto",
        flow = "vertical",
        halign = "center",
        valign = "bottom",
        tmargin = 6,
        bmargin = 0,
    },
    {
        selectors = { "overviewLensRow" },
        width = 6 * 106 + 8,
        height = "auto",
        flow = "horizontal",
        halign = "center",
        valign = "center",
        bgimage = true,
        bgcolor = "#000000D9",
        cornerRadius = 4,
        pad = 2,
        borderBox = false,
    },
    {
        selectors = { "overviewLensTab" },
        width = 106,
        height = "auto",
        halign = "left",
        valign = "center",
        hpad = 4,
        vpad = 3,
        borderBox = true,
        bgcolor = "clear",
    },
    {
        selectors = { "overviewLensTab", "hover" },
        bgcolor = "#ffffff18",
        transitionTime = 0.1,
    },
    {
        selectors = { "overviewLensTabLabel" },
        width = "100%",
        height = "auto",
        fontSize = 13,
        color = Styles.textColor,
        opacity = 0.75,
        textAlignment = "center",
        textWrap = false,
        textOverflow = "ellipsis",
    },
    {
        selectors = { "overviewLensTabLabel", "parent:hover" },
        color = "white",
        opacity = 1,
    },
    {
        selectors = { "overviewLensTabLabel", "parent:active" },
        color = Styles.Ability.goldColor,
        opacity = 1,
        bold = true,
    },
    {
        selectors = { "overviewLensTabLabel", "parent:zero", "~parent:active" },
        opacity = 0.35,
    },
    {
        selectors = { "overviewLensTabLine" },
        width = "100%-8",
        height = 2,
        halign = "center",
        valign = "bottom",
        tmargin = 2,
        bgimage = true,
        bgcolor = Styles.Ability.goldColor,
    },
    {
        selectors = { "overviewLensEmpty" },
        width = "100%",
        height = "auto",
        fontSize = 13,
        color = Styles.textColor,
        textAlignment = "center",
        textWrap = true,
        tmargin = 4,
    },
    --Match side pops (field test 4: the dim alone did not steer the eye to
    --Toxic Winds over Swamp Gas); off-lens dim floors at .45 per X3.
    {
        selectors = { "abilityHeading", "onLens" },
        borderColor = Styles.Ability.goldColor,
        borderWidth = 2.5,
        brightness = 1.15,
    },
    {
        selectors = { "abilityHeading", "offLens" },
        saturation = 0.5,
    },
    --Decision 45 condition glyph row on overview chips (>= 16px, X15).
    {
        selectors = { "overviewConditionRow" },
        width = "100%-20",
        height = 18,
        flow = "horizontal",
        halign = "left",
        valign = "center",
        vmargin = 1,
    },
    {
        selectors = { "overviewConditionIcon" },
        width = 16,
        height = 16,
        halign = "left",
        valign = "center",
        rmargin = 3,
        bgcolor = "white",
    },
    {
        selectors = { "overviewConditionMore" },
        width = "auto",
        height = "auto",
        fontSize = 13,
        color = Styles.textColor,
        halign = "left",
        valign = "center",
    },
    {
        selectors = { "overviewLensKey" },
        fontSize = 13,
        color = "#C9A86A",
        textWrap = false,
        width = "100%-20",
        height = "auto",
        halign = "left",
        valign = "center",
        vmargin = 1,
    },
    {
        selectors = { "overviewLensKey", "expended" },
        color = Styles.textColor,
    },
    --X6 "Everyone can:" - common abilities (Charge, Grab, Knockback...) that
    --satisfy the active lens, dimmed, under the lens bar.
    {
        selectors = { "overviewLensEveryone" },
        width = "100%",
        height = "auto",
        fontSize = 13,
        color = Styles.textColor,
        opacity = 0.75,
        textAlignment = "center",
        textWrap = true,
        tmargin = 4,
    },
    {
        selectors = { "abilityHeading", "offLens" },
        opacity = 0.45,
    },
    --Chip badge row (field tests 10-13): surge = standout damage, twin
    --persons = multi-target (red when damaging), person+plus = summon
    --(green). Clear backings so the chip behind still hovers/presses.
    --The title narrows when badges are up (field test 15: long Rival titles
    --reached the corner) - reserve = badge row width + the 18px diamond
    --clearance; priority 5 to beat the base abilityTitle width.
    {
        selectors = { "abilityTitle", "badges1" },
        priority = 5,
        width = "100%-46",
    },
    {
        selectors = { "abilityTitle", "badges2" },
        priority = 5,
        width = "100%-68",
    },
    {
        selectors = { "overviewBadgeRow" },
        width = "auto",
        height = "auto",
        bgcolor = "clear",
    },
    {
        selectors = { "overviewDmgBadge" },
        width = 18,
        height = 18,
        valign = "center",
        bgcolor = "clear",
    },
    {
        selectors = { "overviewDmgIcon" },
        width = 16,
        height = 16,
        halign = "center",
        valign = "center",
        bgcolor = "#E06464",
    },
    {
        selectors = { "overviewAreaBadge" },
        width = 18,
        height = 18,
        valign = "center",
        bgcolor = "clear",
    },
    {
        selectors = { "overviewAreaIcon" },
        width = 15,
        height = 15,
        halign = "center",
        valign = "center",
        bgcolor = "#E9B86F",
    },
    {
        selectors = { "overviewMultiBadge" },
        width = 20,
        height = 18,
        valign = "center",
        lmargin = 2,
        bgcolor = "clear",
    },
    {
        selectors = { "overviewMultiIcon" },
        width = 12,
        height = 12,
        halign = "left",
        valign = "top",
        bgcolor = "#EDEDED",
    },
    {
        selectors = { "overviewSummonBadge" },
        width = 22,
        height = 18,
        valign = "center",
        lmargin = 2,
        flow = "horizontal",
        bgcolor = "clear",
    },
    {
        selectors = { "overviewSummonIcon" },
        width = 13,
        height = 13,
        halign = "left",
        valign = "center",
        bgcolor = "#7AC77A",
    },
    {
        selectors = { "overviewSummonPlus" },
        width = "auto",
        height = "auto",
        fontSize = 13,
        bold = true,
        color = "#7AC77A",
        halign = "left",
        valign = "center",
    },
    --Field test 21: red villain-action skull beside Near Death (16px; the
    --"small" variant rides member rows on the name line).
    {
        selectors = { "overviewRiskRow" },
        width = "100%",
        height = "auto",
        flow = "horizontal",
        halign = "left",
        valign = "top",
    },
    {
        selectors = { "overviewRiskSkull" },
        width = 16,
        height = 16,
        halign = "left",
        valign = "center",
        rmargin = 3,
        bgcolor = "#E06464",
    },
    {
        selectors = { "overviewRiskSkull", "small" },
        width = 13,
        height = 13,
        valign = "center",
        tmargin = 0,
    },
    --Field test 29: the High-damage / area-window column lines carry the
    --same glyph as the chip badge that earned them (surge / gold "!") as
    --an icon bullet, marrying the creature line to the relevant abilities.
    {
        selectors = { "overviewRiskIcon" },
        width = 16,
        height = 16,
        halign = "left",
        valign = "center",
        rmargin = 3,
    },
    {
        selectors = { "overviewRiskIcon", "surge" },
        bgcolor = "#E06464",
    },
    {
        selectors = { "overviewRiskIcon", "area" },
        width = 15,
        height = 15,
        rmargin = 4,
        bgcolor = "#E9B86F",
    },
    --Field test 39: the High Stamina shield, green = the positive channel.
    {
        selectors = { "overviewRiskIcon", "hs" },
        bgcolor = "#7AC77A",
    },
    --Field test 40: the chip's green heal shield (regain/temp stamina).
    {
        selectors = { "overviewHealBadge" },
        width = 18,
        height = 18,
        valign = "center",
        lmargin = 2,
        bgcolor = "clear",
    },
    {
        selectors = { "overviewHealIcon" },
        width = 15,
        height = 15,
        halign = "center",
        valign = "center",
        bgcolor = "#7AC77A",
    },
    --Field test 31: the amber Likely Target line's label sizes to its text
    --so several debuff glyphs can ride the line as its icon bullets.
    {
        selectors = { "overviewFooterRisk", "likely" },
        width = "auto",
        textWrap = false,
    },
    --Field test 34: risk-box bullet rows indent to the headline's text
    --(19 = 16px skull + 3 rmargin); a debuff bullet's glyph is 14px.
    {
        selectors = { "overviewRiskRow", "bullet" },
        lmargin = 19,
        width = "100%-19",
    },
    {
        selectors = { "overviewRiskIcon", "bullet" },
        width = 14,
        height = 14,
    },
    --Field test 34: a mini-row's trailing debuff glyphs (13px, after the
    --name) - the same symbol as the box bullet, binding fact to owner.
    {
        selectors = { "overviewRowStatusIcon" },
        width = 13,
        height = 13,
        halign = "left",
        valign = "center",
        lmargin = 3,
    },
    --Field test 22: a member row's name yields the skull's width so the
    --inline skull + ellipsized name never overflow the row.
    {
        selectors = { "overviewFooterRowLabel", "withSkull" },
        width = "100%-16",
    },
    --Field test 18: the green relatively-safe line (exception only).
    {
        selectors = { "overviewFooterSafe" },
        width = "100%",
        height = "auto",
        fontSize = 13,
        color = "#7AC77A",
        textAlignment = "left",
        textWrap = false,
        textOverflow = "ellipsis",
    },
    --P2-e threat-estimate line: allowed to wrap (reasons can be long).
    --Field test 29: tmargin 1 seats the text a hair lower so it sits level
    --with the 16px icon bullets (skull / surge / "!") beside it.
    {
        selectors = { "overviewFooterRisk" },
        width = "100%-19",
        height = "auto",
        fontSize = 13,
        tmargin = 1,
        color = Styles.textColor,
        textAlignment = "left",
        textWrap = true,
    },
    --P2-a status strip: the token HUD's status icons at >= 16px (X15);
    --threat flags (hero-applied marks/conditions) carry a red ring.
    {
        selectors = { "overviewFooterPortraitColumn" },
        width = 34,
        height = "auto",
        flow = "vertical",
        halign = "left",
        valign = "top",
    },
    {
        selectors = { "overviewStatusStrip" },
        width = "100%",
        height = "auto",
        flow = "horizontal",
        halign = "center",
        valign = "center",
        tmargin = 3,
    },
    {
        selectors = { "overviewStatusIcon" },
        width = 18,
        height = 18,
        halign = "left",
        valign = "center",
        rmargin = 3,
        bgcolor = "white",
        borderWidth = 0,
    },
    {
        selectors = { "overviewStatusIcon", "threat" },
        borderWidth = 2,
        borderColor = "#E06464",
    },
    {
        selectors = { "overviewStatusIcon", "hover" },
        brightness = 1.3,
    },
    {
        selectors = { "overviewStatusMore" },
        width = "auto",
        height = "auto",
        fontSize = 13,
        color = Styles.textColor,
        halign = "left",
        valign = "center",
    },
    --F2-8 dismiss "x" at the footer's top-right (floating; the name label
    --leaves it room).
    {
        selectors = { "overviewDismiss" },
        width = 14,
        height = 14,
        bgcolor = "#9a9a9a",
        opacity = 0.8,
        halign = "right",
        valign = "top",
    },
    {
        selectors = { "overviewDismiss", "hover" },
        bgcolor = "white",
        opacity = 1,
        transitionTime = 0.1,
    },
    {
        selectors = { "overviewDismiss", "press" },
        bgcolor = "#cccccc",
    },
    {
        selectors = { "overviewFooterNameRow" },
        width = "100%-16",
        height = "auto",
        flow = "horizontal",
        halign = "left",
        valign = "top",
    },
    {
        selectors = { "overviewCaptainIcon" },
        width = 16,
        height = 16,
        halign = "left",
        valign = "center",
        lmargin = 4,
        bgcolor = "white",
    },
    {
        selectors = { "overviewFooterName" },
        width = "auto",
        maxWidth = "100%-22",
        height = "auto",
        fontSize = 14,
        bold = true,
        color = Styles.Ability.goldColor,
        textAlignment = "left",
        textWrap = false,
        textOverflow = "ellipsis",
    },
    {
        selectors = { "overviewFooterLine" },
        width = "100%",
        height = "auto",
        fontSize = 13,
        color = Styles.textColor,
        textAlignment = "left",
        textWrap = false,
        textOverflow = "ellipsis",
    },
    {
        selectors = { "overviewFooterRow" },
        width = "100%",
        height = 32,
        flow = "horizontal",
        halign = "left",
        tmargin = 3,
        bgimage = true,
        bgcolor = "clear",
    },
    {
        selectors = { "overviewFooterRow", "hover" },
        bgcolor = "#ffffff22",
        transitionTime = 0.1,
    },
    {
        selectors = { "overviewFooterRowText" },
        width = "100%-28",
        height = "auto",
        flow = "vertical",
        halign = "left",
        valign = "center",
        lmargin = 4,
    },
    {
        selectors = { "overviewFooterRowLabel" },
        width = "100%",
        height = "auto",
        fontSize = 13,
        color = Styles.textColor,
        textAlignment = "left",
        textWrap = false,
        textOverflow = "ellipsis",
        halign = "left",
    },
    {
        selectors = { "overviewFooterRowSignal" },
        width = "100%",
        height = "auto",
        fontSize = 13,
        color = Styles.textColor,
        opacity = 0.85,
        textAlignment = "left",
        textWrap = false,
        textOverflow = "ellipsis",
        halign = "left",
    },
    {
        selectors = { "overviewFooterMore" },
        width = "100%",
        height = "auto",
        fontSize = 13,
        color = Styles.textColor,
        textAlignment = "left",
        tmargin = 3,
        lmargin = 28,
    },
    --Field test 35: "+N more" is pressable (expand/fold the member list);
    --the hover tint is its affordance.
    {
        selectors = { "overviewFooterMore", "hover" },
        color = "#E9B86F",
        bold = true,
    },
    --Whole-column acted greying (Decision 50 / F2-7): once every member of a
    --column has acted this round, ALL of its chips grey out - title,
    --keywords, icon, action type - so "do not use these" is unmistakable,
    --while the chips stay discoverable and clickable (Decision 4; opacity
    --floor per X3). Driven by an "acted" class tree on each chip (the same
    --mechanism as "expended"); the earlier parent:acted opacity rule was
    --too subtle to see in play.
    {
        selectors = { "abilityHeading", "acted" },
        opacity = 0.55,
        borderColor = "#404040",
    },
    {
        selectors = { "abilityTitle", "acted" },
        color = "#8a8a8a",
    },
    {
        selectors = { "abilityInfoLabel", "acted" },
        color = "#8a8a8a",
    },
    --A reducer's "only affordable if" hint: gold, so it reads as a way in rather than a refusal.
    {
        selectors = { "abilityInfoLabel", "needsReducer" },
        color = "#E9B86F",
    },
    {
        selectors = { "overviewActionType", "acted" },
        color = "#8a8a8a",
    },
    {
        selectors = { "abilityIconPanel", "acted" },
        saturation = 0,
        opacity = 0.6,
    },
    --Action economy on overview chips (field test 2): a legible 12px line
    --under the keywords, gold so it reads as structure, not as a keyword.
    --Community colour coding (field test 4): Maneuver = blue. The WORD is
    --the colour-blind channel (X12) - colour is reinforcement only.
    {
        selectors = { "overviewActionType" },
        fontSize = 13,
        bold = true,
        color = Styles.Ability.goldColor,
        textWrap = false,
        width = "100%-20",
        height = "auto",
        halign = "left",
        valign = "center",
        vmargin = 1,
    },
    {
        selectors = { "overviewActionType", "maneuver" },
        color = "#5B9BD5",
    },
    {
        selectors = { "overviewActionType", "freeaction" },
        color = "#B8B8B8",
    },
    {
        selectors = { "overviewActionType", "expended" },
        color = Styles.textColor,
    },
    --Hairline between a column's main actions (above) and its maneuvers /
    --free actions (below), so "one above + one below" reads at a glance.
    {
        selectors = { "overviewActionDivider" },
        width = 205 - 24,
        height = 2,
        halign = "center",
        vmargin = 5,
        bgimage = true,
        bgcolor = Styles.Ability.goldColor,
        opacity = 0.6,
    },
    --Slice (e): owner-selection prompt (instruction line + selectable member
    --rows) and the "Take <Creature>'s turn" button with its inline reason.
    {
        selectors = { "overviewFooterPrompt" },
        width = "100%",
        height = "auto",
        fontSize = 13,
        bold = true,
        color = Styles.Ability.goldColor,
        textAlignment = "left",
        textWrap = true,
        tmargin = 4,
    },
    {
        selectors = { "overviewFooterRow", "promptOption" },
        bgcolor = "#ffffff11",
        borderColor = "#606060",
        borderWidth = 1,
    },
    {
        selectors = { "overviewFooterRow", "promptOption", "hover" },
        bgcolor = "#ffffff33",
        borderColor = "white",
    },
    {
        selectors = { "overviewTakeTurn" },
        width = "100%",
        height = 26,
        halign = "center",
        tmargin = 6,
        bgimage = true,
        bgcolor = "#2A2A2A",
        borderColor = Styles.Ability.goldColor,
        borderWidth = 1,
        fontSize = 13,
        bold = true,
        color = Styles.Ability.goldColor,
        textAlignment = "center",
        textWrap = false,
        borderBox = true,
        hpad = 4,
    },
    {
        selectors = { "overviewTakeTurn", "hover" },
        bgcolor = "#3A3A3A",
        borderColor = "white",
        transitionTime = 0.1,
    },
    {
        selectors = { "overviewTakeTurn", "disabled" },
        opacity = 0.5,
        color = Styles.textColor,
        borderColor = "#606060",
    },
    {
        selectors = { "overviewTakeTurn", "disabled", "hover" },
        bgcolor = "#2A2A2A",
        borderColor = "#606060",
    },
    {
        selectors = { "overviewTakeTurnReason" },
        width = "100%",
        height = "auto",
        fontSize = 13,
        color = Styles.textColor,
        textAlignment = "center",
        textWrap = true,
        tmargin = 2,
    },
}

local function ActionBarDrawer(args)
    local m_resourceid
    local m_resourceInfo

    local m_moveBar
    local m_rightInfoText

    local m_costDiamond

    local m_glow


    if args.type == "malice" then
        m_glow = gui.Panel {
            blend = "add",
            floating = true,
            bgimage = true,
            width = "90%",
            height = 80,
            halign = "center",
            valign = "top",
            bgcolor = "white",
            y = -80,
            interactable = false,
            gradient = Styles.Ability.maliceGlowGradient,

            refresh = function(element)
                local q = dmhub.initiativeQueue
                if q == nil or q.hidden or q:ChoosingTurn() then
                    element:SetClass("off", true)
                    return
                end

                local malice = CharacterResource.GetMalice()
                local canAfford = false

                for _, ability in ipairs(g_abilities) do
                    if ability.categorization == "Malice" then
                        local cost = GetHeroicResourceOrMaliceCost(ability,
                            { mode = 1, charges = ability:DefaultCharges() })
                        if cost ~= nil and cost <= malice then
                            canAfford = true
                            break
                        end
                    end
                end

                if not canAfford then
                    element:SetClass("off", true)
                    return
                end

                local currentInitiativeId = dmhub.initiativeQueue.currentTurn
                local tokens = GameHud.instance:GetTokensForInitiativeId(GameHud.instance.initiativeInterface,
                currentInitiativeId) or {}
                for _, token in ipairs(tokens) do
                    local usage = token.properties:GetResourceUsage(CharacterResource.actionResourceId, "round")
                    if usage ~= nil and usage > 0 then
                        element:SetClass("off", true)
                        return
                    end

                    local usage = token.properties:GetResourceUsage(CharacterResource.maneuverResourceId, "round")
                    if usage ~= nil and usage > 0 then
                        element:SetClass("off", true)
                        return
                    end
                end

                element:SetClass("off", false)
            end,

            styles = {
                {
                    brightness = 3,
                },
                {
                    selectors = { "on" },
                    brightness = 5,
                    transitionTime = 0.6,
                    easing = "easeInOutSine",
                },
                {
                    selectors = { "off" },
                    transitionTime = 0.5,
                    brightness = 0,
                },
            },

            thinkTime = 0.6,
            think = function(element)
                element:SetClass("on", not element:HasClass("on"))
            end,
        }

        m_rightInfoText = gui.Label {
            maxWidth = 100,
            fontSize = 10,
            minFontSize = 6,
            bold = true,
            color = "white",
            halign = "center",
            valign = "center",
            width = "auto",
            height = "auto",
            rotate = -135,
            events = {},
        }

        m_costDiamond = gui.Panel {
            styles = { Styles.ActionMenu,

                gui.Style {
                    classes = { "costDiamond" },
                    brightness = 1,
                    borderColor = "grey",
                    priority = 5,
                },

                gui.Style {
                    classes = { "costDiamond", "parent:hover" },
                    brightness = 1.5,
                    borderColor = "grey",
                    priority = 5,
                },

            },
            classes = { "costDiamond", "malice" },
            floating = true,
            rotate = 135,

            halign = "center",
            valign = "top",
            vmargin = -13.5,
            bgcolor = "white",

            border = { x1 = 0, y1 = 2, x2 = 2, y2 = 0 },
            --bgcolor = "#10110F",
            gradient = Styles.Ability.maliceDiamondGradient,



            --vback

            gui.Panel {
                classes = { "costInnerDiamond", "malice" },

                --bgcolor = "#e9b86f",
                --borderWidth = 1,
                --borderColor = "white",

                m_rightInfoText,

            },



        }





        m_rightInfoText.editable = true
        m_rightInfoText.numeric = true
        m_rightInfoText.characterLimit = 2
        m_rightInfoText.swallowPress = true
        m_rightInfoText.selfStyle.minWidth = 30
        m_rightInfoText.selfStyle.textAlignment = "center"
        m_rightInfoText.selfStyle.fontSize = 14
        m_rightInfoText.selfStyle.bold = true
        m_rightInfoText.events.change = function(element)
            local value = tonumber(element.text) or 0
            if value < 0 then
                value = 0
            end
            CharacterResource.SetMalice(value, "Manually set")
        end
        m_rightInfoText.events.hover = function(element)
            local history = CharacterResource.GetGlobalResourceHistory(CharacterResource.maliceResourceId)
            element.tooltip = gui.StatsHistoryTooltip { description = "Malice", entries = history }
        end
        m_rightInfoText.events.refresh = function(element)
            element.text = string.format("%d", CharacterResource.GetMalice())
        end
        -- Malice lives in a shared global-resource document, so it can change
        -- from another client or the [[resource:malice]] journal counter without
        -- the action bar firing its own refresh. Monitor that document so the
        -- displayed value updates live in those cases too.
        m_rightInfoText.monitorGame = CharacterResource.GlobalResourcePath()
        m_rightInfoText.events.refreshGame = function(element)
            element.text = string.format("%d", CharacterResource.GetMalice())
        end
    end

    if args.type == "trigger" then
        m_rightInfoText = gui.Label {
            floating = true,
            maxWidth = 100,
            fontSize = 10,
            minFontSize = 6,
            margin = 6,
            bold = true,
            color = Styles.Ability.accentColor,
            halign = "right",
            valign = "top",
            width = "auto",
            height = "auto",
            events = {},
        }
    end

    if args.type == "trigger" then
        m_resourceid = CharacterResource.triggerResourceId
    elseif args.type == "action" then
        m_resourceid = CharacterResource.actionResourceId
    elseif args.type == "maneuver" then
        m_resourceid = CharacterResource.maneuverResourceId
    elseif args.type == "malice" then
        m_resourceid = CharacterResource.maliceResourceId
    elseif args.type == "free" then
        --pass.
    elseif args.type == "respite" then
        --pass. Respite drawer has no resource counter; it just opens its menu.
    elseif args.type == "unique" then
        --pass. The director's multi-monster "Unique Abilities" drawer spans
        --several tokens, so no single resource counter applies.
    else
        local m_segments = {}
        local m_margin = 2
        m_moveBar = gui.Panel {
            floating = true,
            width = "auto",
            height = 6,
            halign = "center",
            valign = "bottom",
            bmargin = 5,
            flow = "horizontal",
            styles = {
                {
                    selectors = { "segment" },
                    bgcolor = Styles.Ability.accentColor,
                },
                {
                    selectors = { "segment", "otherturn" },
                    bgcolor = "#666666",
                },
                {
                    selectors = { "segment", "expended" },
                    bgcolor = "#333333",
                    borderColor = "#666666",
                    borderWidth = 1,
                },
                {
                    selectors = { "segment", "temporarilyBonused" },
                    bgcolor = "#00ffff",
                },
                {
                    selectors = { "segment", "temporarilyBonused", "expended" },
                    bgcolor = "#00ffff",
                    brightness = 0.4,
                    saturation = 0.5,
                },
                {
                    selectors = { "segment", "temporarilyBonused", "otherturn" },
                    bgcolor = "#00ffff",
                    brightness = 0.4,
                    saturation = 0.5,
                },
                {
                    selectors = { "segment", "temporarilyNegated" },
                    bgcolor = "#666666",
                    borderWidth = 1,
                    borderColor = Styles.Ability.forbiddenColor,
                },
            },

            refresh = function(element)
                --Fired from the root refresh, which halts propagation when there is no token.
                ---@cast g_creature -nil
                local movementSpeed = math.max(0, g_creature:CurrentMovementSpeed())
                local moved = g_creature:DistanceMovedThisTurn()

                --find the movement speed base, without temporary modifiers.
                local movementModifications = g_creature:DescribeSpeedModifications()
                local movementSpeedBeforeTemporary = movementSpeed
                for _, info in ipairs(movementModifications) do
                    if info.temporal then
                        movementSpeedBeforeTemporary = info.previous
                    end
                end


                if movementSpeed > 16 then
                    moved = max(0, moved - (movementSpeed - 16))
                    movementSpeed = 16
                end

                local wantedSegments = math.max(movementSpeed, movementSpeedBeforeTemporary)

                if wantedSegments > #m_segments then
                    for i = #m_segments + 1, wantedSegments do
                        m_segments[i] = gui.Panel {
                            classes = { "segment" },
                            width = 6,
                            height = "100%",
                            hmargin = 1,
                            bgimage = true,
                            halign = "center",
                            valign = "center",
                        }
                    end

                    element.children = m_segments
                end

                for i = 1, movementSpeed do
                    m_segments[i]:SetClass("collapsed", false)
                    m_segments[i]:SetClass("temporarilyNegated", false)
                    m_segments[i]:SetClass("temporarilyBonused", i > movementSpeedBeforeTemporary)
                    m_segments[i]:SetClass("otherturn", not g_creature:IsOurTurn())
                    if i <= movementSpeed - moved then
                        m_segments[i]:SetClass("expended", false)
                    else
                        m_segments[i]:SetClass("expended", true)
                    end
                end

                for i = movementSpeed + 1, movementSpeedBeforeTemporary do
                    m_segments[i]:SetClass("collapsed", false)
                    m_segments[i]:SetClass("temporarilyNegated", true)
                end

                for i = wantedSegments + 1, #m_segments do
                    m_segments[i]:SetClass("collapsed", true)
                end
            end,
        }
    end

    if m_resourceid ~= nil then
        m_resourceInfo = dmhub.GetTable(CharacterResource.tableName)[m_resourceid]
        if m_resourceInfo == nil then
            m_resourceid = nil
        end
    end

    args.resourceid = m_resourceid
    args.resourceInfo = m_resourceInfo

    local m_usedAbilityIcon


    if args.type == "trigger" then
        m_usedAbilityIcon = gui.TriggerPanel {
            styles = Styles.TriggerStyles,
            classes = { "hidden" },
            width = 24,
            height = 24,
            halign = "center",
            valign = "center",
        }
    else
        m_usedAbilityIcon = gui.Panel {
            classes = { "hidden" },
            width = 24,
            height = 24,
            halign = "center",
            valign = "center",
        }
    end

    local m_diamond = gui.Panel {
        classes = { "diamond" },
        rotate = 45,
        width = 12,
        height = 12,
        tmargin = -5,
        floating = true,
        halign = "center",
        valign = "top",
        bgimage = true,
    }

    local m_diamondAccent = gui.Panel {
        classes = { "diamondAccent" },
        width = "100%-20",
        height = 6,
        floating = true,
        tmargin = 5,
        halign = "center",
        valign = "top",

        gui.Panel {
            classes = { "diamondAccentLine" },
            width = "50%-6",
            halign = "left",
            valign = "top",
            height = 1,
            bgimage = true,
        },

        gui.Panel {
            classes = { "diamondAccentLine" },
            width = "50%-6",
            halign = "right",
            valign = "top",
            height = 1,
            bgimage = true,
        },


        gui.Panel {
            classes = { "diamondAccentDot" },
            halign = "center",
            valign = "top",
            y = -4,
            width = 10,
            height = 10,
            rotate = 45,
            border = { x1 = 1, y1 = 1, x2 = 0, y2 = 0 },
            bgimage = true,
        },
    }

    local resultPanel

    --Corner pip shown when this drawer holds abilities the creature has only
    --just gained. Cleared when the drawer's menu is opened.
    local m_novelMarker = NovelContentMarker()

    local resultPanelArgs = {
        classes = { "actionBarDrawer" },

        --Stamped so the search reveal can find this drawer by its type.
        data = { drawerType = args.type },

        press = function(element)

            args.drawer = resultPanel
            element:FindParentWithClass("actionBar"):FireEventTree("menu", args)
        end,

        --Fired across the bar whenever the novel-ability set changes.
        refreshNovelAbilities = function(element)
            local charid = nil
            if g_token ~= nil and g_token.valid then
                charid = g_token.charid
            end
            m_novelMarker:FireEvent("setNovel", DrawerHasNovelAbilities(charid, args.type))
        end,

        menuStatus = function(element, menuInfo)
            local active = menuInfo ~= nil and menuInfo.type == args.type
            element:SetClass("active", active)
            element.captureEscape = active
            element.mapfocus = active
            --Field test 12: while the Unique Abilities menu is open, the
            --on-map multi-select buttons (Group Initiative / Make Captain,
            --MCDMMinion.lua) step aside - they appear for exactly the same
            --multi-selection and drew OVER the lens bar.
            if args.type == "unique" then
                DrawSteelActionBar.uniqueMenuOpen = active
            end
        end,

        mappress = function(element, loc, pos)
            element:FireEvent("escape")
        end,

        closemenu = function(element, reason)
            --See the root refresh: a primary-token change alone does not
            --close the overview menu while overview mode persists (F2-8).
            if reason == "primary" and args.type == "unique" and InOverviewMode() then
                return
            end
            if element:HasClass("active") then
                element:FireEvent("press")
            end
        end,

        escapePriority = EscapePriority.CANCEL_ACTION_BAR,
        escape = function(element)
            element:FireEvent("press")
        end,


        refresh = function(element)
            if g_token == nil then return end
            --g_creature is always set alongside g_token (g_token.properties).
            ---@cast g_creature -nil
            local newToken = g_token.charid ~= element.data.lastcharid

            element.data.lastcharid = g_token.charid

            --Operating an object: only Main Action and Maneuver (which also
            --lists free abilities) apply. Trigger and Respite are the drawers
            --no branch below un-collapses, so they are restored here.
            if DrawSteelActionBar._operate.IsOperatingBound() then
                if args.type ~= "action" and args.type ~= "maneuver" then
                    resultPanel:SetClass("collapsed", true)
                    return
                end
                resultPanel:SetClass("collapsed", false)
            elseif args.type == "trigger" or args.type == "respite" then
                resultPanel:SetClass("collapsed", false)
            end

            --Director multi-monster overview: the "unique" drawer exists only
            --in overview mode, and while it is up the per-creature Main
            --Action / Maneuver / Move drawers step aside (Decision 43). All
            --other drawers (Trigger, Malice, Respite) behave exactly as usual.
            local overview = InOverviewMode()
            if args.type == "unique" then
                resultPanel:SetClass("collapsed", not overview)
                if not overview then
                    return
                end

                if newToken then
                    resultPanel:SetClassTreeImmediate("available", true)
                else
                    resultPanel:SetClassTree("available", true)
                end

                return
            elseif args.type == "action" or args.type == "maneuver" or args.type == "move" then
                resultPanel:SetClass("collapsed", overview)
                if overview then
                    return
                end
            end

            if args.type == "respite" then
                --Only show the respite drawer while the game is in respite mode.
                --Outside of a respite these abilities are still reachable: they
                --are listed under the maneuver drawer's "Respite Activities"
                --heading (see the ActionMenu "menu" handler), so this drawer can
                --stay hidden rather than taking up room on the bar.
                local inRespite = InRespiteMode()

                --Even during a respite, a creature with no respite activities
                --(most monsters) has nothing to put in this drawer, so keep it
                --hidden for them too. Matches the menu's own filter below.
                local haveRespiteActivities = false
                if inRespite then
                    for _, ability in ipairs(g_abilities) do
                        if ability.actionResourceId == CharacterResource.respiteActivityId and ability.categorization ~= "Hidden" then
                            haveRespiteActivities = true
                            break
                        end
                    end
                end

                local showDrawer = inRespite and haveRespiteActivities
                resultPanel:SetClass("hidden", not showDrawer)
                if not showDrawer then
                    return
                end

                if newToken then
                    resultPanel:SetClassTreeImmediate("available", true)
                else
                    resultPanel:SetClassTree("available", true)
                end

                return
            end

            if args.type == "free" then
                local haveFree = false
                for _, ability in ipairs(g_abilities) do
                    if ability.actionResourceId == "none" and ability.categorization ~= "Malice" and ability.categorization ~= "Move" and ability.categorization ~= "Hidden" then
                        haveFree = true
                        break
                    end
                end

                resultPanel:SetClass("collapsed", not haveFree)
                if not haveFree then
                    return
                end

                --element.text = "Free actions available"
                if newToken then
                    resultPanel:SetClassTreeImmediate("available", true)
                else
                    resultPanel:SetClassTree("available", true)
                end
            end

            if args.type == "malice" then
                local isMonster = g_creature:IsMonster()
                local isFollower = g_creature:IsFollower()
                local isHeroSummon = g_creature:IsHeroSummon()
                resultPanel:SetClass("collapsed", not isMonster or isFollower or isHeroSummon)
                if not isMonster or isFollower or isHeroSummon then
                    return
                end
            end

            if g_initiative == nil then
                if newToken then
                    resultPanel:SetClassTreeImmediate("available", false)
                else
                    resultPanel:SetClassTree("available", false)
                end

                return
            end

            local resourceProps = DrawSteelActionBar._operate.ResourceToken().properties
            if args.type ~= "trigger" and (not resourceProps:IsOurTurn())
                and not (args.type == "action" and resourceProps:GetImmediateActionGrant(CharacterResource.actionResourceId) ~= nil) then
                if newToken then
                    resultPanel:SetClassTreeImmediate("available", false)
                else
                    resultPanel:SetClassTree("available", false)
                end

                return
            end

            if args.type == "move" then
                local movementSpeed = g_creature:CurrentMovementSpeed()
                local moved = g_creature:DistanceMovedThisTurn()

                if newToken then
                    resultPanel:SetClassTreeImmediate("available", moved < movementSpeed)
                else
                    resultPanel:SetClassTree("available", moved < movementSpeed)
                end

                return
            end

            if args.type == "trigger" then
                local triggersDisabled = g_token.properties:CalculateNamedCustomAttribute(
                    "Cannot Use Triggered Abilities")
                if triggersDisabled > 0 then
                    local reason = "Cannot use triggers"
                    local modifications = g_token.properties:DescribeModificationsToNamedCustomAttribute(
                        "Cannot Use Triggered Abilities")
                    if modifications and #modifications > 0 then
                        reason = string.format("%s: Cannot use triggers", modifications[1].key)
                    end

                    --TODO: find way to show why we can't use triggers.
                    --element.text = reason

                    if newToken then
                        resultPanel:SetClassTreeImmediate("available", false)
                    else
                        resultPanel:SetClassTree("available", false)
                    end

                    return
                end

                local triggers = g_token.properties:GetAvailableTriggers()
                local count = 0
                local freecount = 0
                if triggers ~= nil then
                    for key, trigger in pairs(triggers) do
                        count = count + 1
                        if trigger.free then
                            freecount = freecount + 1
                        end
                    end
                end

                local isAvailable = true
                if m_resourceid ~= nil then
                    --m_resourceid is cleared at construction whenever m_resourceInfo is missing.
                    ---@cast m_resourceInfo -nil
                    local usage = g_creature:GetResourceUsage(m_resourceid, m_resourceInfo.usageLimit)
                    local available = (g_resources[m_resourceid] or 0) - usage
                    isAvailable = count > 0 or available > 0
                end

                if newToken then
                    resultPanel:SetClassTreeImmediate("available", isAvailable)
                else
                    resultPanel:SetClassTree("available", isAvailable)
                end



                --m_usedAbilityIcon:SetClass("free", freecount == count)

                --[[
                if count == 1 then
                    m_usedAbilityIcon:SetClass("hidden", false)
                    m_usedAbilityIcon.text = "!"
                    for key, trigger in pairs(triggers) do
                        if trigger.free then
                            element.text = "Free triggered action available"
                        else
                            element.text = "Triggered action available"
                        end
                        m_rightInfoText.text = trigger.text
                    end
                elseif count > 1 then
                    m_usedAbilityIcon:SetClass("hidden", false)
                    m_usedAbilityIcon.text = "!"
                    m_rightInfoText.text = string.format("%d available", count)

                    if freecount == count then
                        element.text = "Free triggered actions available"
                    else
                        element.text = "Triggered actions available"
                    end
                else
                    m_rightInfoText.text = ""
                    if available > 0 then
                        element.text = "Triggered action available"
                        m_usedAbilityIcon:SetClass("hidden", true)
                    else
                        element.text = "Triggered action used"
                        m_usedAbilityIcon.text = ""
                        m_usedAbilityIcon:SetClass("hidden", false)
                        m_usedAbilityIcon.bgimage = "ui-icons/close.png"
                        m_usedAbilityIcon.selfStyle = {
                            bgcolor = "grey",
                        }
                    end
                end
                --]]
                return
            end

            local hideAbilityIcon = true

            if m_resourceid ~= nil then
                ---@cast m_resourceInfo -nil
                local usage = DrawSteelActionBar._operate.ResourceToken().properties:GetResourceUsage(m_resourceid, m_resourceInfo.usageLimit)
                local available = (g_resources[m_resourceid] or 0) - usage

                if newToken then
                    resultPanel:SetClassTreeImmediate("available", available > 0)
                else
                    resultPanel:SetClassTree("available", available > 0)
                end


                --[[
                if args.type == "malice" then
                    element.text = "Use at start of a monster's turn"
                elseif available == 0 then
                    local setIcon = false
                    hideAbilityIcon = false
                    local text = nil
                    local history = g_creature:GetStatHistory(m_resourceid)
                    if history ~= nil then
                        local timestamp = 0
                        local refreshid = g_creature:GetResourceRefreshId("round")
                        local abilityid = nil
                        for key, entry in pairs(history.entries) do
                            local ts = entry.timestamp or 0
                            if type(ts) == "string" then
                                ts = math.huge
                            end
                            if entry.refreshid == refreshid and ts > timestamp and entry.abilityid ~= nil then
                                timestamp = ts
                                abilityid = entry.abilityid
                            end
                        end

                        if abilityid ~= nil then
                            for _, ability in ipairs(g_abilities) do
                                if ability.guid == abilityid then
                                    text = string.format("Used on <b>%s</b>", ability.name)

                                    m_usedAbilityIcon.bgimage = ability:GetIcon()
                                    m_usedAbilityIcon.selfStyle = ability:GetIconDisplay()
                                    setIcon = true
                                    break
                                end
                            end
                        end
                    end

                    if setIcon == false then
                        --we couldn't find a specific icon to set so just
                        --use a generic one.
                        m_usedAbilityIcon.bgimage = "ui-icons/close.png"
                        m_usedAbilityIcon.selfStyle = {
                            bgcolor = "grey",
                        }
                    end


                    text = text or string.format("Your %s has been used", args.type)
                    element.text = text
                elseif available == 1 then
                    element.text = string.format("You have one %s available", args.type)
                elseif available == 2 then
                    element.text = string.format("You have two %ss available", args.type)
                else
                    element.text = string.format("You have %d %ss available", available, args.type)
                end
                --]]
            end

            --m_usedAbilityIcon:SetClass("hidden", hideAbilityIcon)
        end,

        gui.Panel {
            classes = { "drawerTopPanel", "collapsed" },
            gui.Panel {
                classes = { "drawerIconPanel", "collapsed" },
                m_usedAbilityIcon,
                swallowPress = true,
                press = function(element)
                    if g_creature == nil or g_token == nil then return end
                    if m_resourceid ~= nil then
                        ---@cast m_resourceInfo -nil
                        local tok = DrawSteelActionBar._operate.ResourceToken()
                        local usage = tok.properties:GetResourceUsage(m_resourceid, m_resourceInfo.usageLimit)
                        local available = (g_resources[m_resourceid] or 0) - usage

                        local target = available - 1
                        if target < 0 then
                            target = g_resources[m_resourceid]
                        end

                        local diff = target - available
                        if diff == 0 then
                            return
                        end

                        tok:ModifyProperties {
                            description = "Manually Update Resource",
                            execute = function()
                                if diff > 0 then
                                    tok.properties:RefreshResource(m_resourceid, m_resourceInfo.usageLimit, diff)
                                else
                                    tok.properties:ConsumeResource(m_resourceid, m_resourceInfo.usageLimit, -diff)
                                end
                            end,
                        }
                    end
                end,
            },

        },

        m_glow,

        m_diamond,
        m_diamondAccent,

        gui.Label {
            classes = { "drawerTitle" },
            text = args.name,
        },

        m_moveBar,

        cond(args.type ~= "malice", m_rightInfoText),

        m_costDiamond,

        m_novelMarker,

    }

    if args.panel ~= nil then
        for key, value in pairs(args.panel) do
            resultPanelArgs[key] = value
        end
    end

    resultPanel = gui.Panel(resultPanelArgs)

    resultPanel:SetClassTree("available", true)

    return resultPanel
end

local g_triggerReactionPanel

function UpdateTriggerReactionPanel(options)
    if g_triggerReactionPanel == nil or not g_triggerReactionPanel.valid then
        return
    end

    g_triggerReactionPanel:FireEventTree("refreshTriggerReactions", options)
end

--A Monster AI roll waiting on hero triggers shows this Tip banner notice (text
--plus a "Dismiss Triggers" button) instead of the dice above. The roll dialog
--re-posts it every 0.2s while it waits, so a notice not re-posted for a second
--belongs to a dialog that has gone away and hides itself. The state lives on
--DrawSteelActionBar, not a local: this file's main chunk is at Lua's 200-local limit.
--- @type nil|{text: string, callback: fun(), posted: number}
DrawSteelActionBar._aiTriggerHint = nil

--- @param options nil|{text: string, callback: fun()}
function UpdateAITriggerHint(options)
    if options == nil then
        DrawSteelActionBar._aiTriggerHint = nil
        return
    end

    local wasShown = DrawSteelActionBar._aiTriggerHint ~= nil
    DrawSteelActionBar._aiTriggerHint = { text = options.text, callback = options.callback, posted = dmhub.Time() }
    if not wasShown then
        --the banner polls notices at 1Hz; tick it now so the prompt shows at once.
        local gh = rawget(_G, "GameHud") and GameHud.instance
        if gh ~= nil then
            pcall(function() gh:_TipDriverTick() end)
        end
    end
end

Tip = rawget(_G, "Tip") or {}
Tip.notices = Tip.notices or {}
Tip.notices["ai-roll-triggers"] = {
    id = "ai-roll-triggers",
    --above the Monster AI's "Waiting for..." notice (1000): this is what it waits on.
    priority = 1050,
    text = function()
        local hint = DrawSteelActionBar._aiTriggerHint
        if hint == nil or dmhub.Time() - hint.posted > 1 then
            return nil
        end
        return hint.text, {
            action = {
                text = "Dismiss Triggers",
                press = function()
                    --compare callbacks, not tables: the dialog re-posts a new hint
                    --table every 0.2s, so the one captured here is nearly always stale.
                    local current = DrawSteelActionBar._aiTriggerHint
                    if current ~= nil and current.callback == hint.callback then
                        DrawSteelActionBar._aiTriggerHint = nil
                        hint.callback()
                    end
                end,
            },
        }
    end,
}

local function CreateTriggerReactionPanel()
    local m_stateBaseline = nil
    local m_state = nil
    return gui.Panel{
        classes = {"collapsed"},
        halign = "center",
        valign = "bottom",
        flow = "vertical",
        height = 96,
        width = 400,
        y = -16,
        refreshTriggerReactions = function(element, options)
            m_state = options
            if options == nil then
                element:SetClass("collapsed", true)
                element.thinkTime = nil
                return
            end

            m_stateBaseline = dmhub.Time()
            element:SetClass("collapsed", false)
            element.thinkTime = 0.01
            element:FireEvent("think")
        end,
        think = function(element)
            --thinkTime stays set after the countdown expires and clears m_state.
            if m_state == nil then
                return
            end
            local time = dmhub.Time()
            local elapsed = time - m_stateBaseline
            local r = ((m_state.current + elapsed) - m_state.start)/(m_state.expire - m_state.start)
            if m_state.paused then
                r = 0
            end

            if r >= 1 then
                m_state = nil
                element:SetClass("collapsed", true)
                return
            end
            element:FireEventTree("progress", 1 - r)
        end,
        gui.ProgressDice{
            width = 92,
            height = 92,
            halign = "center",
            thinkTime = 0.01,
            press = function(element)
                if m_state ~= nil then
                    m_state.callback()
                end
            end,
        },
        gui.Label{
            tmargin = 4,
            fontSize = 16,
            width = "100%",
            height = 18,
            textAlignment = "center",
            bgimage = true,
            bgcolor = "black",
            opacity = 0.7,
            refreshTriggerReactions = function(element, options)
                if options == nil then
                    element.text = ""
                    return
                end

                element.text = options.text
            end,
        }
    }
end

--- Opens the given drawer's ability menu (e.g. "action" for Main Action),
--- reopening it if it is already open so its chips are re-evaluated.
--- @param drawerType string
function DrawSteelActionBar.OpenDrawerMenu(drawerType)
    if g_actionBar == nil or not g_actionBar.valid then
        return
    end
    for _, drawer in ipairs(g_actionBar:GetChildrenWithClassRecursive("actionBarDrawer")) do
        if drawer.data ~= nil and drawer.data.drawerType == drawerType and not drawer:HasClass("collapsed") then
            if drawer:HasClass("active") then
                --the menu refuses a second open in the same frame.
                drawer:FireEvent("press")
                dmhub.Schedule(0.05, function()
                    if not mod.unloaded and drawer.valid and not drawer:HasClass("active") then
                        drawer:FireEvent("press")
                    end
                end)
            else
                drawer:FireEvent("press")
            end
            return
        end
    end
end

--- The prompt shown above the bar while the selected creature has an
--- immediate action grant (an off-turn critical hit, see creature:GrantImmediateAction
--- in MCDMActivatedAbility.lua): choose a main action to use now, or decline.
--- @return Panel
function DrawSteelActionBar.CreateImmediateActionPrompt()
    local titleLabel = gui.Label {
        classes = { "sizeL" },
        bold = true,
        width = "auto",
        height = "auto",
        halign = "center",
        text = "",
    }
    local bodyLabel = gui.Label {
        classes = { "sizeS" },
        width = "auto",
        maxWidth = 420,
        height = "auto",
        halign = "center",
        textAlignment = "center",
        textWrap = true,
        vmargin = 4,
        text = "Take a main action now, even though it isn't your turn.",
    }

    local resultPanel
    --- The selected creature's live main-action grant, with its token.
    --- @return CharacterToken|nil, ImmediateActionGrant|nil
    local function Grant()
        local token = resultPanel.data.token --[[@as CharacterToken|nil]]
        if token == nil or not token.valid or token.properties == nil then
            return nil, nil
        end
        return token, token.properties:GetImmediateActionGrant(CharacterResource.actionResourceId)
    end

    --The outer panel is never collapsed or hidden: those stop its think, which
    --is what notices a grant arriving. Only the frame inside is toggled.
    local frame
    resultPanel = gui.Panel {
        classes = { "immediateActionPrompt" },
        floating = true,
        width = "auto",
        height = "auto",
        halign = "center",
        valign = "top",
        --clear of the drawers and the last-used ability icon above them.
        y = -250,
        data = { key = false, token = nil },
        thinkTime = 0.25,
        think = function(element)
            element.data.token = DrawSteelActionBar._operate.SelectedBoardToken()
            local token, grant = Grant()
            local key = nil
            if token ~= nil and grant ~= nil then
                key = token.charid .. ":" .. grant.id
            end
            --out of the way while casting, and while a drawer menu is open (the
            --menu hides the trigger prompts too, so that is the signal).
            frame:SetClass("hidden", g_currentAbility ~= nil or (g_triggerPanel ~= nil and g_triggerPanel:HasClass("hidden")))
            if key == element.data.key then
                return
            end
            element.data.key = key
            frame:SetClass("collapsed", grant == nil)
            if grant ~= nil then
                titleLabel.text = grant.source ~= "" and grant.source or "Immediate Action"
            end
            --re-light the Main Action drawer, unless a cast is in progress.
            if g_currentAbility == nil and #g_casterTokenStack == 0 and g_actionBar ~= nil and g_actionBar.valid then
                g_actionBar:FireEventTree("refresh")
            end
        end,
    }

    frame = gui.Panel {
        classes = { "collapsed" },
        width = "auto",
        height = "auto",
        gui.TooltipFrame(gui.Panel {
            flow = "vertical",
            width = "auto",
            height = "auto",
            halign = "center",
            pad = 8,
            borderBox = true,
            titleLabel,
            bodyLabel,
            gui.Panel {
                flow = "horizontal",
                width = "auto",
                height = "auto",
                halign = "center",
                vmargin = 4,
                gui.Button {
                    classes = { "sizeS" },
                    text = "Choose Main Action",
                    width = "auto",
                    height = "auto",
                    hpad = 12,
                    vpad = 4,
                    borderBox = true,
                    hmargin = 4,
                    press = function(element)
                        local _, grant = Grant()
                        if grant ~= nil then
                            DrawSteelActionBar.OpenDrawerMenu("action")
                        end
                    end,
                },
                gui.Button {
                    classes = { "sizeS" },
                    text = "Decline",
                    width = "auto",
                    height = "auto",
                    hpad = 12,
                    vpad = 4,
                    borderBox = true,
                    hmargin = 4,
                    press = function(element)
                        local token, grant = Grant()
                        if token ~= nil and grant ~= nil then
                            ActivatedAbility.DeclineImmediateAction(token, grant.resourceid)
                        end
                    end,
                },
            },
        }, {}),
    }
    resultPanel:AddChild(frame)
    return resultPanel
end


local function CreateActionBar()
    local resultPanel

    local m_triggerPanel = ActionBarDrawer { name = "Trigger", type = "trigger" }
    local m_actionPanel = ActionBarDrawer { name = "Main Action", type = "action" }
    local m_maneuverPanel = ActionBarDrawer { name = "Maneuver", type = "maneuver" }
    local m_movementPanel = ActionBarDrawer { name = "Move", type = "move" }
    local m_freeActionsPanel = nil --[[ActionBarDrawer { name = "Free Action", type = "free", panel = {
        floating = true,
        halign = "left",
        valign = "bottom",
        y = -70,
        lmargin = 19,
    } }]]

    --Respite activities get their own drawer, floating above and centered over
    --the main bar. The drawer hides itself unless the game is in respite mode
    --AND the selected creature has at least one respite activity to list
    --(see the args.type == "respite" handling in ActionBarDrawer).
    local m_respitePanel = ActionBarDrawer { name = "Respite Activity", type = "respite", panel = {
        floating = true,
        halign = "center",
        valign = "bottom",
        y = -70,
    } }

    local m_malicePanel

    --Director multi-monster overview drawer. Built with the same factory as
    --every other drawer so it is visually identical (Decision 40); it hides
    --itself unless InOverviewMode() (see the drawer's refresh), so the
    --single-selection strip is unchanged. Sits where Main Action sits today,
    --so in overview mode the strip reads Trigger | Unique Abilities | Malice.
    --Created for everyone (players simply never leave the collapsed state,
    --since overview mode requires dmhub.isDM) so the children list below has
    --no extra nil hole.
    local m_uniquePanel = ActionBarDrawer { name = "Unique Abilities", type = "unique", panel = {
        classes = { "actionBarDrawer", "collapsed" },
    } }

    if dmhub.isDM then
        m_malicePanel = ActionBarDrawer { name = "Malice", type = "malice", panel = {
        } }
    end

    local m_actionMenu = ActionMenu()
    DrawSteelActionBar._operate.menuPanel = m_actionMenu

    g_abilityController = CreateAbilityController()

    g_triggerPanel = mod.shared.CreateTriggerPanel()

    --make the permanent triggers panel appear above the drawer.

    local m_triggerDrawerContainer = gui.Panel {
        width = "auto",
        height = "auto",
        halign = "center",
        valign = "bottom",

        g_triggerPanel,
        m_triggerPanel,
    }

    local castHintLabel = gui.Label {
        halign = "center",
        width = "auto",
        minWidth = 200,
        maxWidth = 620,
        textAlignment = "center",
        height = "auto",
        bold = true,
        fontSize = 16,
        textWrap = true,
        text = "",
    }

    local castHintChoices = gui.Panel {
        classes = { "collapsed" },
        flow = "horizontal",
        wrap = true,
        width = "auto",
        maxWidth = 720,
        height = "auto",
        halign = "center",
        vmargin = 4,
        styles = {
            { selectors = { "button", "castPromptWarn" }, color = "@warning" },
            { selectors = { "button", "disabled" }, brightness = 0.5 },
        },
    }

    g_castHintPanel = gui.Panel {
        classes = { "collapsed" },
        data = { label = castHintLabel, choices = castHintChoices },
        floating = true,
        width = "auto",
        height = "auto",
        valign = "bottom",
        halign = "center",
        y = -70,
        gui.TooltipFrame(gui.Panel {
            flow = "vertical",
            width = "auto",
            height = "auto",
            halign = "center",
            castHintLabel,
            castHintChoices,
        }, {}),
    }

    resultPanel = gui.Panel {
        classes = { "actionBar" },
        styles = { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(Styles.ActionBar), ThemeEngine.MergeTokens{ SEARCH_REVEAL_RULE }, ThemeEngine.MergeTokens(NOVEL_MARKER_RULES), ThemeEngine.MergeTokens(OVERVIEW_FOOTER_RULES) },
        width = "100%",
        height = 50,
        halign = "center",
        valign = "bottom",
        flow = "horizontal",
        bmargin = 8,

        data = {},

        create = function(element)
            element.data.themeListener = ThemeEngine.OnThemeChanged(mod, function()
                if element.valid then
                    element.styles = { ThemeEngine.GetStyles(), ThemeEngine.MergeTokens(Styles.ActionBar), ThemeEngine.MergeTokens{ SEARCH_REVEAL_RULE }, ThemeEngine.MergeTokens(NOVEL_MARKER_RULES), ThemeEngine.MergeTokens(OVERVIEW_FOOTER_RULES) }
                end
            end)
        end,

        destroy = function(element)
            if element.data.themeListener ~= nil then
                element.data.themeListener:Deregister()
                element.data.themeListener = nil
            end
        end,

        --Director only: poll the selection so the overview drawer tracks
        --tokens joining/leaving behind an unchanged primary (see
        --SelectionSignature). Not while a caster is pushed or a cast is in
        --flight -- the strip stays put until the cast pops, as it does for
        --invoke prompts today. Players never enter overview mode, so no poll.
        thinkTime = cond(dmhub.isDM, 0.2, nil),
        think = function(element)
            if mod.unloaded or #g_casterTokenStack ~= 0 or g_currentAbility ~= nil then
                return
            end
            if SelectionSignature() ~= element.data.selectionSignature then
                element:FireEventTree("refresh")
                --F2-8: an open Unique Abilities menu follows the selection
                --live (a column dismissed, a token shift-clicked on the map)
                --instead of going stale. No-op unless that menu is up.
                element:FireEventTree("refreshOverview")
            end
        end,

        refresh = function(element)
            --Operating ends when the operator is no longer the selection or can
            --no longer operate (moved away, fell unconscious). Not mid-cast:
            --the stop tile's poll ends it once the cast is over.
            if DrawSteelActionBar._operate.operation ~= nil and #g_casterTokenStack == 0 and g_currentAbility == nil then
                local selected = dmhub.selectedOrPrimaryTokens[1]
                if selected == nil or selected.charid ~= DrawSteelActionBar._operate.operation.operator.charid
                    or not ActivatedAbility.CanOperate(DrawSteelActionBar._operate.operation.operator, DrawSteelActionBar._operate.operation.object) then
                    DrawSteelActionBar._operate.EndOperating(true)
                end
            end

            --Keep the same caster until the ability is cast or cancelled. Dragging
            --a hero while targeting used to make the hero the caster, so the mote's
            --Catalyst removed the hero instead of the mote.
            if #g_casterTokenStack == 0 and g_currentAbility == nil then
                g_token = DrawSteelActionBar._operate.BaseBarToken()
            end

            --Capture the whole selection for the director overview. Only
            --while no caster is pushed: during an invoked/overview cast the
            --engine's selection override makes selectedOrPrimaryTokens report
            --the caster, and the strip should stay put until the cast pops.
            --Not while targeting either, so the bar notices the new selection
            --once the cast ends.
            if #g_casterTokenStack == 0 and g_currentAbility == nil then
                local selected = {}
                for _, tok in ipairs(dmhub.selectedOrPrimaryTokens) do
                    if tok ~= nil and tok.valid and tok.onBoard and tok.properties ~= nil then
                        selected[#selected + 1] = tok
                    end
                end
                g_selectedTokens = selected
                local signature = SelectionSignature()
                if signature ~= element.data.selectionSignature then
                    --Field test 8: a lens is a question about THIS selection;
                    --changing the selection resets to All.
                    g_overviewLens = "all"
                end
                element.data.selectionSignature = signature
            end

            --If the caster is deleted while targeting, cancel the ability.
            --Otherwise the action bar disappears and targeting never ends.
            if g_currentAbility ~= nil and #g_casterTokenStack == 0 and (g_token == nil or not g_token.valid) and g_abilityController ~= nil then
                g_abilityController:FireEvent("cancelCasting", { norefresh = true })
                g_token = DrawSteelActionBar._operate.BaseBarToken()
            end

            if g_token == nil or not g_token.valid then
                g_abilities = {}
                g_prevCharid = nil
                if element.data.diagState ~= "notoken" then
                    element.data.diagState = "notoken"
                    DrawSteelActionBar._diag("hidden", "reason=no-token")
                end
                element:SetClass("hidden", true)
                element:HaltEventPropagation()
                element:FireEventTree("closemenu")
                return
            end

            g_creature = g_token.properties

            --Entering or leaving overview mode swaps which drawers are on the
            --strip; an open menu belonging to a drawer that is about to
            --collapse would otherwise linger. Close it, as a token change does.
            local overview = InOverviewMode()
            if element.data.overviewMode ~= overview then
                element.data.overviewMode = overview
                element:FireEventTree("closemenu")
            end

            --Hide the bar when the selected token is a fixture/object, EXCEPT
            --while an invoked cast is driving us (g_casterTokenStack non-empty)
            --or a creature is operating it.
            if g_creature:try_get("treatAsObject", false) and #g_casterTokenStack == 0 and not DrawSteelActionBar._operate.IsOperatingBound() then
                if element.data.diagState ~= "object" then
                    element.data.diagState = "object"
                    DrawSteelActionBar._diag("hidden", "reason=object")
                end
                element:SetClass("hidden", true)
                element:HaltEventPropagation()
                element:FireEventTree("closemenu")
                return
            end

            element:SetClass("hidden", false)

            if g_prevCharid ~= g_token.charid then
                g_prevCharid = g_token.charid
                --"primary" tells the Unique Abilities drawer/menu to stay up:
                --in overview mode the columns come from the WHOLE selection,
                --so the primary token changing (F2-8 dismissed the primary's
                --column, or a shift-click) is not a reason to close it. Every
                --other menu closes as before.
                element:FireEventTree("closemenu", "primary")
            end

            --Containment: GetResources/GetActivatedAbilities run a huge pass
            --over authored data (modifiers, items, triggers, module content).
            --A throw in there used to abort this refresh right after the bar
            --was unhidden above, leaving a visible but dead action bar -- and
            --left g_abilities holding the PREVIOUS token's list. Fall back to
            --empty lists so the bar always renders (movement and free-action
            --drawers stay usable) and never shows another creature's abilities.
            --While operating, the resources are the operator's (they pay) and
            --the abilities are only the object's adjacent-creature ones.
            local operating = DrawSteelActionBar._operate.IsOperatingBound()
            local okResources, resources = pcall(function()
                return DrawSteelActionBar._operate.ResourceToken().properties:GetResources()
            end)
            g_resources = (okResources and resources) or {}

            local okAbilities, abilitiesOrErr = pcall(function()
                if operating then
                    --The object's whole stat block: abilities it casts, plus
                    --ones it grants the operator (cast by the operator).
                    local operation = DrawSteelActionBar._operate.operation --[[@as {operator: CharacterToken, object: CharacterToken}]]
                    local list = ActivatedAbility.GetOperatedAbilities(operation.object, operation.operator)
                    for _, ability in ipairs(ActivatedAbility.GetGrantedAbilitiesFrom(operation.object, operation.operator)) do
                        list[#list + 1] = ability
                    end
                    return list
                end
                return DrawSteelActionBar._abilityList.Get(g_token)
            end)
            g_abilities = (okAbilities and abilitiesOrErr) or {}

            if (not okResources) or (not okAbilities) then
                if not element.data.reportedRefreshError then
                    element.data.reportedRefreshError = true
                    dmhub.CloudError(string.format("Action bar refresh failed; showing empty ability list: %s",
                        tostring((not okResources) and resources or abilitiesOrErr)))
                end
            end

            --break out melee and ranged, and drop manual trigger copies strict
            --rules take off a player's bar (Hesitation Is Weakness).
            local abilities = {}
            for _, ability in ipairs(g_abilities) do
                if ActivatedAbility.HiddenUnderStrictActionEconomy(ability, g_token) then
                    --left out
                elseif ability.meleeAndRanged then
                    abilities[#abilities + 1] = ability.meleeVariation
                    abilities[#abilities + 1] = ability.rangedVariation
                else
                    abilities[#abilities + 1] = ability
                end
            end

            g_abilities = abilities

            --Only log when this changes, not on every refresh.
            local shownState = "shown:" .. tostring(g_token.charid) .. ":" .. tostring(#g_abilities == 0)
            if element.data.diagState ~= shownState then
                element.data.diagState = shownState
                DrawSteelActionBar._diag("shown")
            end

            --Diff the freshly generated list against what this creature had
            --last time we looked, so newly gained abilities can announce
            --themselves on the drawer that holds them.
            UpdateNovelAbilities(g_token.charid, g_abilities)
            element:FireEventTree("refreshNovelAbilities")

            g_initiative = dmhub.initiativeQueue
            if g_initiative ~= nil and g_initiative.hidden then
                g_initiative = nil
            end
        end,

        gui.Panel {
            floating = true,
            width = "100%",
            height = "100%+8",
            valign = "top",
            bgimage = true,
            --bgcolor = Styles.Ability.blurColor,
            --blurBackground = true,

            bgcolor = "white",
            gradient = Styles.Ability.gradientBar,



        },

        --m_respitePanel floats above-center, where drawer menus also pop up.
        --Drawer menus re-parent into their source drawer (see ActionMenu's "menu"
        --handler), so they paint within the drawer subtrees below. Keep the
        --respite button first among these so those menus render on top of it
        --rather than behind it.
        m_respitePanel,

        m_triggerDrawerContainer,
        m_uniquePanel,
        m_actionPanel,
        m_maneuverPanel,
        m_movementPanel,
        m_freeActionsPanel,
        m_malicePanel,

        m_actionMenu,

        g_abilityController,
    }

    g_actionBar = resultPanel

    resultPanel:FireEventTree("refresh")

    g_triggerReactionPanel = CreateTriggerReactionPanel()

    local m_containerPanel = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
        valign = "bottom",

        --Operating an object: Escape stops (below an open menu or a cast in
        --progress), and the operate state is kept up to date.
        escapePriority = EscapePriority.CANCEL_TOKEN_MENU,
        escape = function(element)
            DrawSteelActionBar._operate.EndOperating()
        end,
        thinkTime = 0.1,
        think = function(element)
            DrawSteelActionBar._operate.Upkeep()
            DrawSteelActionBar._aim.Update()
            element.captureEscape = DrawSteelActionBar._operate.operation ~= nil and g_currentAbility == nil
        end,

        g_triggerReactionPanel,
        resultPanel,
        --Outside resultPanel so it survives the bar hiding itself (no token selected).
        g_castHintPanel,
        --"Critical Hit! Take a main action now" off turn.
        DrawSteelActionBar.CreateImmediateActionPrompt(),
    }

    return m_containerPanel
end

-- Ability Improvements: optional targeting bonuses toggled by the player in the ability sidebar.
--- @type {mod: table, checked: boolean}[]
local m_activeImprovements = {}

--Sight-line arrows for blocked abilities: when an ability is suppressed by an
--abilityFilters entry carrying sightlines = true, hovering its heading draws a
--red line-of-sight arrow from each relevant enemy that has a clear view (no
--cover) of the caster, so the player can see exactly who is blocking them
--(e.g. the Hide maneuver's concealment-or-cover requirement). Arrows are
--freed on dehover and on heading destroy; ownership tracking makes sure a
--newly hovered heading's arrows are not clobbered by the previous heading's
--dehover.
--One table, not three locals: the merged file sits at Lua's 200
--top-level-locals ceiling (same consolidation as g_overviewRisk).
local g_filterSightlines = { rays = {}, owner = nil, MAX = 12 }

--Red links the Chain Reaction hover preview draws (see highlightTargetToken). A table field,
--not a local: this file's main chunk is at the 200-local ceiling.
g_filterSightlines.ClearChainHover = function()
    for _, ray in ipairs(g_filterSightlines.chainHover or {}) do
        pcall(function() ray:Destroy() end)
    end
    g_filterSightlines.chainHover = nil
end

local function ClearFilterSightlineRays()
    for _,ray in ipairs(g_filterSightlines.rays) do
        ray:DestroyLineOfSight()
    end
    g_filterSightlines.rays = {}
    g_filterSightlines.owner = nil
end

local function ShowFilterSightlineRays(ownerElement)
    ClearFilterSightlineRays()

    local token = g_token
    if token == nil or not token.valid or token.properties == nil then
        return
    end

    --A concealed creature cannot be seen; nothing to draw.
    if token.properties:IsConcealed() then
        return
    end

    for _,enemyTok in ipairs(token.properties:GetRelevantEnemyTokens()) do
        if #g_filterSightlines.rays >= g_filterSightlines.MAX then
            break
        end

        local pierce = 0
        if enemyTok.properties ~= nil then
            pierce = enemyTok.properties:GetPierceWalls()
        end

        --nil cover info means the enemy has a clear view of the caster. favorTarget = true
        --matches the hider-favoring bias used by the Hide gate's cover symbols, so the
        --arrows always agree with the gate's verdict.
        local coverInfo = dmhub.GetCoverInfo(enemyTok, token, pierce, true)
        if coverInfo == nil then
            g_filterSightlines.rays[#g_filterSightlines.rays+1] = dmhub.MarkLineOfSight(enemyTok, token, pierce, "red")
        end
    end

    g_filterSightlines.owner = ownerElement
end

--- @param args nil|{casterToken: nil|CharacterToken, ability: nil|ActivatedAbility, instantCast: nil|boolean, targets: nil|table, cast: nil|table, symbols: nil|table, overviewPress: nil|function, synthesized: nil|boolean}
local function AbilityHeading(args)
    local args = args or {}

    local m_ability = nil
    local m_cannotAfford = false
    local m_expended = false
    local m_suppressed = false
    --true when this ability spends a turn-bound action (main action, maneuver,
    --free maneuver, or a Move) and it is not the caster's turn. Under
    --strict:resources a player's press is refused; the chip is shown in the
    --expended style with "Not your turn" so they can still read the ability.
    local m_offTurn = false

    --True when, under strict rules, the player can only afford this ability through a
    --cost reducer (e.g. sacrificing minions). Pressing it opens the reducer's step first.
    local m_needsReducer = false

    --True when the filter suppressing this ability asks for enemy sight-line
    --arrows on hover (sightlines = true on the abilityFilters entry).
    local m_sightlineFilter = false

    local resultPanel

    --The token this chip represents an ability OF. Normally that is the bar's
    --bound token (g_token), but the director's multi-monster overview shows
    --chips for tokens that are NOT the selected one, so an optional
    --args.casterToken overrides it. Resolved through a function rather than
    --captured once: g_token changes on every refresh while this panel is
    --pooled and reused, and args.casterToken can be re-pointed via the
    --"setCasterToken" event below. A caster that has since died/despawned
    --(.valid == false) falls back to g_token so the chip never dereferences a
    --nil .properties.
    --An ability an object grants to the creature operating it is cast by that
    --creature, not by the object the bar is bound to. The "ability" handlers
    --pass the incoming ability, since they run before m_ability is updated.
    local function CasterToken(ability)
        local caster = args.casterToken
        if caster ~= nil and caster.valid then
            return caster
        end
        ability = ability or m_ability
        local granteeid = ability ~= nil and ability:try_get("grantedToTokenId") or nil
        if granteeid ~= nil then
            local grantee = dmhub.GetTokenById(granteeid)
            if grantee ~= nil and grantee.valid then
                return grantee
            end
        end
        return g_token
    end

    --Does this ability spend an action the creature only has on its own
    --turn? Triggers, free actions, malice, respite activities etc. are legal
    --off-turn and are never turn-bound.
    local function AbilityIsTurnBound(ability)
        local rid = ability:try_get("actionResourceId")
        if rid == CharacterResource.actionResourceId or rid == CharacterResource.maneuverResourceId or rid == CharacterResource.freeManeuverResourceId then
            return true
        end
        return ability.categorization == "Move"
    end

    --Off-turn only means something while initiative is live and the
    --caster is a participant whose turn it is not.
    local function AbilityIsOffTurn(ability)
        if not AbilityIsTurnBound(ability) then
            return false
        end
        --A choice offered inside an invoked cast (Furious Change -> Aspect of the
        --Wild's forms) belongs to that cast, which was already allowed off-turn.
        if args.synthesized and args.symbols ~= nil and args.symbols.invoked then
            return false
        end
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            return false
        end
        --An operated object never has a turn; its operator's turn is what counts.
        local caster = ability:GetOperatorToken() or CasterToken(ability)
        if caster == nil or not caster.valid or caster.properties == nil then
            return false
        end
        --an immediate action grant (an off-turn critical hit) lets it act now.
        if caster.properties:GetImmediateActionGrant(ability:try_get("actionResourceId")) ~= nil then
            return false
        end
        return not caster.properties:IsOurTurn()
    end

    local SetCannotAfford = function(cannotAffordResourceCost, expended)
        if cannotAffordResourceCost ~= m_cannotAfford then
            m_cannotAfford = cannotAffordResourceCost
            resultPanel:SetClassTree("cannotAfford", m_cannotAfford)
        end

        if expended ~= m_expended then
            m_expended = expended
            resultPanel:SetClassTree("expended", m_expended)
        end
    end

    --we only show an ability from here if we aren't parented by an action menu.
    local m_showingAbility = false

    --Pip shown on rows the creature has only just gained, once the drawer's
    --marker has been dismissed by opening the menu.
    local m_novelMarker = NovelContentMarker("onAbility")

    --Director-overview chip badges (never on hero chips - only the overview
    --sets them; presses bubble through, so clicking a badge still casts):
    --  * red surge = standout damage (field tests 10/11);
    --  * two person silhouettes = targets more than one creature, red when
    --    the ability does damage (field test 13);
    --  * green person + "+" = brings a new creature into the encounter
    --    (summon - friendly, hence green, field test 13).
    local m_dmgBadge = gui.Panel {
        classes = { "overviewDmgBadge", "collapsed" },
        bgimage = "panels/square.png",
        data = { tooltip = "This ability does high damage" },
        hover = function(element)
            gui.Tooltip{ text = element.data.tooltip, valign = "top" }(element)
        end,
        gui.Panel {
            classes = { "overviewDmgIcon" },
            bgimage = "game-icons/surge.png",
            interactable = false,
        },
    }
    local m_multiIcon1 = gui.Panel {
        classes = { "overviewMultiIcon" },
        bgimage = "e2345ee0-e8e3-412c-bebc-d0dddbafad93",
        interactable = false,
    }
    local m_multiIcon2 = gui.Panel {
        classes = { "overviewMultiIcon" },
        bgimage = "e2345ee0-e8e3-412c-bebc-d0dddbafad93",
        floating = true,
        x = 6,
        y = 3,
        interactable = false,
    }
    local m_multiBadge = gui.Panel {
        classes = { "overviewMultiBadge", "collapsed" },
        bgimage = "panels/square.png",
        hover = gui.Tooltip{ text = "Targets more than one creature", valign = "top" },
        m_multiIcon1,
        m_multiIcon2,
    }
    --Field test 27: the area-window alert is the MCDM trigger "!" tile
    --(gold - an opportunity cue, not the red damage/death channel), shown
    --only while the area could actually catch several heroes; the tooltip
    --names them.
    local m_areaBadge = gui.Panel {
        classes = { "overviewAreaBadge", "collapsed" },
        bgimage = "panels/square.png",
        data = { tooltip = nil },
        hover = function(element)
            if element.data.tooltip ~= nil then
                gui.Tooltip{ text = element.data.tooltip, valign = "top" }(element)
            end
        end,
        gui.Panel {
            classes = { "overviewAreaIcon" },
            bgimage = "e7d55d80-630d-432d-8d3d-33051478bcd9",
            interactable = false,
        },
    }
    local m_summonBadge = gui.Panel {
        classes = { "overviewSummonBadge", "collapsed" },
        bgimage = "panels/square.png",
        hover = gui.Tooltip{ text = "Brings a new creature into the encounter", valign = "top" },
        gui.Panel {
            classes = { "overviewSummonIcon" },
            bgimage = "e2345ee0-e8e3-412c-bebc-d0dddbafad93",
            interactable = false,
        },
        gui.Label {
            classes = { "overviewSummonPlus" },
            text = "+",
            interactable = false,
        },
    }
    --Field test 40: green shield = the ability regains stamina or grants
    --temporary stamina (the same glyph as the footer's High Stamina /
    --Healer lines - green is the positive channel).
    local m_healBadge = gui.Panel {
        classes = { "overviewHealBadge", "collapsed" },
        bgimage = "panels/square.png",
        hover = gui.Tooltip{ text = "This ability can regain and/or grant temporary stamina", valign = "top" },
        gui.Panel {
            classes = { "overviewHealIcon" },
            --The Catch Breath heart-and-cross (abilities library), NOT the
            --High Stamina shield - two green facts, two glyphs (field test 41).
            bgimage = "9d51a1b8-ebec-48fd-b90e-e71aa5a72fb5",
            interactable = false,
        },
    }
    --Field test 14: TOP-right corner - the title row's right side is
    --reliably empty for monster kit names, while the vertical center is the
    --malice cost diamond's zone and the bottom is the keywords line (both
    --collided). The novel pip owns the top-LEFT corner.
    local m_badgeRow = gui.Panel {
        classes = { "overviewBadgeRow", "collapsed" },
        floating = true,
        halign = "right",
        valign = "top",
        --rmargin clears the malice cost diamond, which floats half-out of
        --the right edge and intrudes 15px into the chip (on a SHORT chip its
        --centre rides high enough to reach the top corner - seen live on
        --Get in Here!).
        rmargin = 18,
        tmargin = 3,
        flow = "horizontal",
        m_summonBadge,
        m_healBadge,
        m_multiBadge,
        m_areaBadge,
        m_dmgBadge,
    }

    resultPanel = gui.Panel {
        classes = { "abilityHeading" },

        --Re-point a pooled chip at a different owner. Fire this BEFORE the
        --"ability" event, since "ability" computes suppression/cost from the
        --caster. Pass nil to restore the g_token default.
        --overviewPress (slice (e)) is the column's preview-on-click hook,
        --function(ability, casterToken, commit) -> handled; nil (every
        --ordinary menu) leaves the press path exactly as it was.
        setCasterToken = function(element, casterToken, overviewPress)
            args.casterToken = casterToken
            args.overviewPress = overviewPress
        end,

        setOverviewBadges = function(element, dmg, multi, multiDamaging, summon, dmgTooltip, areaTooltip, heal)
            m_dmgBadge:SetClass("collapsed", dmg ~= true)
            m_dmgBadge.data.tooltip = dmgTooltip or "This ability does high damage"
            m_multiBadge:SetClass("collapsed", multi ~= true)
            local tint = multiDamaging and "#E06464" or "#EDEDED"
            m_multiIcon1.selfStyle.bgcolor = tint
            m_multiIcon2.selfStyle.bgcolor = tint
            m_summonBadge:SetClass("collapsed", summon ~= true)
            local area = areaTooltip ~= nil
            m_areaBadge:SetClass("collapsed", not area)
            m_areaBadge.data.tooltip = areaTooltip
            m_healBadge:SetClass("collapsed", heal ~= true)
            local count = (dmg == true and 1 or 0) + (multi == true and 1 or 0) + (summon == true and 1 or 0) + (area and 1 or 0) + (heal == true and 1 or 0)
            m_badgeRow:SetClass("collapsed", count == 0)
            --Long titles (Rival Tactician's "Dual Targeting Shot") reach the
            --top-right corner, so floating alone cannot guarantee no
            --overlap: the TITLE reserves the badge zone and wraps early
            --instead (class tree; rules on abilityTitle in
            --OVERVIEW_FOOTER_RULES).
            element:SetClassTree("badges1", count == 1)
            element:SetClassTree("badges2", count >= 2)
        end,

        ability = function(element, ability)
            local suppressMessage = ability:try_get("suppressExplanation")
            local suppressFilter = nil
            if suppressMessage == nil then
                suppressMessage, suppressFilter = ability:AbilityFilterFailureMessage(CasterToken(ability).properties)
            end
            m_suppressed = suppressMessage ~= nil
            m_sightlineFilter = m_suppressed and suppressFilter ~= nil and suppressFilter.sightlines == true
            element:SetClassTree("suppressed", m_suppressed)

            m_novelMarker:FireEvent("setNovel", AbilityIsNovel(ability))
        end,

        --Fired when the menu closes and the acknowledged set is dropped.
        refreshNovelAbilities = function(element)
            m_novelMarker:FireEvent("setNovel", m_ability ~= nil and AbilityIsNovel(m_ability))
        end,

        rightClick = function(element)
            --A chip is only shown once its "ability" event has bound m_ability.
            ---@cast m_ability -nil
            local entries = {}
            entries[#entries + 1] = {
                text = 'Share to Chat',
                click = function()
                    element.popup = nil
                    chat.ShareObjectInfo(nil, nil, { charid = CasterToken().charid, ability = m_ability })
                end,
            }

            if m_ability:has_key("sourceReference") then
                if m_ability.sourceReference:url() ~= nil then
                    entries[#entries + 1] = {
                        text = 'View Source',
                        click = function()
                            element.popup = nil
                            dmhub.OpenDocument(m_ability.sourceReference:url())
                        end,
                    }
                end
            end

            if dmhub.isDM then
                --The chip renders a temporary clone, so the edit has to reach the
                --stored copy: an innate ability is this creature's alone and is
                --edited on the token, anything else in the shared compendium entry.
                local casterToken = CasterToken()
                local innateAbility = nil
                if casterToken ~= nil and casterToken.properties ~= nil then
                    innateAbility = casterToken.properties:IsActivatedAbilityInnate(m_ability)
                end

                if innateAbility then
                    ---@cast innateAbility -nil
                    entries[#entries + 1] = {
                        text = 'Edit Ability',
                        click = function()
                            element.popup = nil

                            --The dialog edits a copy, which is swapped in on close. ModifyProperties only
                            --uploads changes made inside execute, so edits made in place would never save.
                            local editCopy = DeepCopy(innateAbility)
                            element.root:AddChild(editCopy:ShowEditActivatedAbilityDialog{
                                close = function()
                                    --The token is looked up when the dialog closes. If another creature
                                    --is selected by then, nothing below matches and nothing is saved.
                                    local token = CasterToken()
                                    if token == nil then
                                        return
                                    end
                                    token:ModifyProperties{
                                        description = "Edit Innate Ability",
                                        execute = function()
                                            local abilities = token.properties.innateActivatedAbilities
                                            for i, ability in ipairs(abilities) do
                                                if ability.guid == editCopy.guid then
                                                    abilities[i] = editCopy
                                                    break
                                                end
                                            end
                                        end,
                                    }
                                end,
                            })
                        end,
                    }
                elseif m_ability:FindCompendiumSource() ~= nil then
                    --Captured now, not read at click time: this panel is pooled
                    --and m_ability is re-pointed on every bar refresh.
                    local editAbility = m_ability
                    entries[#entries + 1] = {
                        text = 'Edit Ability',
                        click = function()
                            element.popup = nil
                            editAbility:ShowEditCompendiumSourceDialog(element)
                        end,
                    }
                end
            end

            element.popup = gui.ContextMenu {
                entries = entries,
            }
        end,

        hover = function(element)
            if dmhub.modKeys['ctrl'] then
                --do not show ability if ctrl is held.
                return
            end
            local menu = element:FindParentWithClass("actionMenu")
            if menu ~= nil then
                print("MENU:: SHOW ABILITY")
                menu:FireEvent("showability", m_ability, CasterToken())
            else
                print("MENU:: DIRECT ABILITY")
                --preview: a choice chip's option is usually Hidden, and must get its
                --own card rather than ride on the previous chip's (moving chip to chip
                --fires this hover before that chip's dehover).
                m_showingAbility = CharacterPanel.DisplayAbility(CasterToken(), m_ability, nil, { preview = true })
            end

            if m_sightlineFilter then
                ShowFilterSightlineRays(element)
            end
        end,

        dehover = function(element)
            if m_showingAbility then
                print("MENU:: DEHOVER")
                CharacterPanel.HideAbility(m_ability)
                m_showingAbility = false
            end

            if g_filterSightlines.owner == element then
                ClearFilterSightlineRays()
            end
        end,

        destroy = function(element)
            if g_filterSightlines.owner == element then
                ClearFilterSightlineRays()
            end
        end,

        press = function(element)
            -- While the Director has the game frozen, players cannot act at
            -- all; the FROZEN banner on screen explains why. Directors bypass.
            if (not dmhub.isDM) and dmhub.frozen then
                DrawSteelActionBar._diag("press-refused", "reason=frozen")
                return
            end

            -- Strict resource enforcement: if a player tries to use an ability
            -- whose icon is greyed out (insufficient resources, action already
            -- expended this round, or the ability filter suppresses it), the
            -- click is silently ignored. Directors bypass this so they can
            -- still demo or override the rules.
            if (not dmhub.isDM) and dmhub.GetSettingValue("strict:resources") then
                if m_cannotAfford or m_expended or m_suppressed or m_offTurn then
                    DrawSteelActionBar._diag("press-refused", string.format("reason=strict ability=%s cannotAfford=%s expended=%s suppressed=%s offTurn=%s",
                        m_ability ~= nil and m_ability.name or "nil", tostring(m_cannotAfford), tostring(m_expended), tostring(m_suppressed), tostring(m_offTurn)))
                    return
                end
            end

            audio.FireSoundEvent("Mouse.Click")
            --this will be adopted by the ability controller
            if g_abilityController == nil then
                DrawSteelActionBar._diag("press-refused", "reason=no-controller")
                return
            end
            local menu = element:FindParentWithClass("actionMenu")
            if menu ~= nil then
                print("MENU:: ONCAST")
                menu:FireEvent("oncast")
            elseif m_showingAbility then
                print("MENU:: CALL DEHOVER")
                element:FireEvent("dehover")
            end

            if m_ability == nil then
                print("MENU:: NO ABILITY")
                return
            end

            if args.instantCast then
                m_ability = m_ability:MakeTemporaryClone()
                m_ability.castImmediately = true
            end

            --Casting on behalf of a token that is not the bar's bound token
            --(director multi-monster overview). Mirrors the invokeAbility path
            --(see "invokeAbility" on the ability controller): PushCasterToken
            --rebinds g_token/g_creature and pushes the engine's selected-token
            --override, then a refresh rebinds g_abilities/resources to the
            --caster. The matching pop is NOT done here: every cast ends through
            --cancelCasting (finishCasting, Skip, Esc, menu open, disable,
            --restoreFromBackup all funnel there), and cancelCasting calls
            --TryPopCasterToken exactly once. If a cast is already in flight we
            --cancel it first so its own pushed caster (if any) is popped before
            --ours goes on; otherwise the stack would end one deeper than the
            --number of casts and the bar would stay bound to a stale token
            --(refresh only re-reads the selection while the stack is empty).
            --The commit tail of the press: (optionally) rebind the bar to
            --the caster, then hand the ability to the controller. Split out
            --so the overview's preview-on-click hook can defer it until the
            --Director has picked WHICH member acts (slice (e)); an ordinary
            --menu (no hook) runs it immediately with the chip's own caster and
            --ability, exactly as before.
            local function commit(casterToken, ability)
                ability = ability or m_ability
                --The caster was removed from the map (e.g. despawned by Monster
                --Death while its death-trigger prompt was open): nothing can be
                --cast for it, so drop the prompt instead of erroring below.
                if casterToken ~= nil and (not casterToken.valid or casterToken.properties == nil) then
                    print("MENU:: CASTER GONE")
                    if g_currentAbility ~= nil then
                        g_abilityController:FireEvent("cancelCasting")
                    end
                    return
                end
                if casterToken ~= nil and (g_token == nil or casterToken.charid ~= g_token.charid) then
                    if g_currentAbility ~= nil then
                        g_abilityController:FireEvent("cancelCasting")
                    end
                    PushCasterToken(casterToken)
                    if g_actionBar ~= nil then
                        g_actionBar:FireEvent("refresh")
                    end
                end

                --Overview chip: remember who this cast is for so the pre-Cast
                --hook can claim their turn at target confirm (only if legal
                --then). Set AFTER any in-flight cancel above (which clears
                --it) and before beginCasting. Ordinary chips never set it.
                if args.overviewPress ~= nil and casterToken ~= nil and casterToken.valid then
                    local initiativeid = nil
                    pcall(function() initiativeid = InitiativeQueue.GetInitiativeId(casterToken) end)
                    g_overviewCastPending = { token = casterToken, initiativeid = initiativeid }
                else
                    g_overviewCastPending = nil
                end

                if menu == nil then
                    print("MENU:: DISPLAY ABILITY NEW")
                    CharacterPanel.DisplayAbility(casterToken, ability, { targets = args.targets, cast = args.cast })
                    m_showingAbility = false
                end

                    print("MENU:: HIGHLIGHT")
                m_activeImprovements = DrawSteelActionBar.CollectAbilityImprovements(casterToken, ability)
                local reducers = ActivatedAbility.CostReducerOffers(casterToken, ability)
                CharacterPanel.HighlightAbilitySection{
                    ability = ability,
                    caster = casterToken,
                    section = "target",
                    improvements = m_activeImprovements,
                    reducers = reducers,
                }

                g_abilityController:FireEventTree("beginCasting", ability, { targets = args.targets, cast = args.cast, symbols = args.symbols, fromui = true })

                if m_needsReducer then
                    DrawSteelActionBar._costReducers.StartForced(reducers)
                end
            end

            local casterToken = CasterToken()
            if args.overviewPress ~= nil and args.casterToken ~= nil then
                if args.overviewPress(m_ability, casterToken, commit) then
                    return
                end
            end
            commit(casterToken)
        end,

        gui.Label {
            classes = { "abilityIconPanel" },
            ability = function(element, ability)
                m_ability = ability
                --Stamped so the search reveal can find this heading by name.
                resultPanel.data.abilityName = ability.name

                if ability:try_get("manualVersionOfTrigger") or ability.categorization == "Trigger" then
                    element.text = "!"
                    element.bgimage = "panels/square.png"
                    element.selfStyle.gradient = cond(ability.actionResourceId == CharacterResource.triggerResourceId,
                        mod.shared.triggerGradient, mod.shared.freeTriggerGradient)
                    element.selfStyle.gradientMapping = false
                    element.selfStyle.bgcolor = "white"
                    element.selfStyle.hueshift = 0
                    element.selfStyle.saturation = 1
                    element.selfStyle.brightness = 1
                else
                    element.text = ""
                    element.bgimage = ability:GetIcon()
                    element.selfStyle = ability:GetIconDisplay()
                    element.selfStyle.gradient = ability:GetIconGradient()
                    element.selfStyle.gradientMapping = true
                end
            end,
        },

        gui.Panel {
            classes = { "costDiamond", "collapsed" },
            floating = true,
            rotate = 135,
            gui.Panel {
                --vback
                classes = { "costInnerDiamond" },
                gui.Label {
                    classes = { "abilityCostLabel" },
                    rotate = -135,


                    ability = function(element, ability)
                        local resource = ability:ActionResource()
                        local cost = GetHeroicResourceOrMaliceCost(ability,
                            { mode = 1, charges = ability:DefaultCharges() })

                        if cost == nil then
                            element.parent.parent:SetClass("collapsed", true)
                            SetCannotAfford(false, false)
                            return
                        end

                        element.parent.parent:SetClass("collapsed", false)

                        element.text = string.format("%d", cost)
                    end,
                },
            },
        },


        gui.Panel {
            classes = { "abilityInfoPanel" },

            gui.Label {
                classes = { "abilityTitle" },
                text = "Ability Name",
                ability = function(element, ability)
                    local text = ability.name
                    --rely on keywords to show melee/ranged.
                    --if ability:try_get("isMeleeVariation") then
                    --    text = text .. " <size=8>(Melee)"
                    --elseif ability:try_get("isRangedVariation") then
                    --    text = text .. " <size=8>(Ranged)"
                    --end
                    element.text = text
                end,
            },


            --[[
            gui.Panel {
                classes = { "abilityTitleArea" },

                gui.Label {
                    classes = { "abilityCostLabel" },
                    text = "",

                    ability = function(element, ability)
                        local cost = GetHeroicResourceOrMaliceCost(ability,
                            { mode = 1, charges = ability:DefaultCharges() })

                        if cost == nil then
                            element:SetClass("collapsed", true)
                            SetCannotAfford(false)
                            return
                        end

                        element:SetClass("collapsed", false)

                        element.text = string.format("%d", cost)
                    end,

                },
            },
--]]
            gui.Label {
                classes = { "abilityInfoLabel" },
                text = "Ability Info",
                ability = function(element, ability)
                    local costInfo = ability:GetCost(CasterToken(ability))

                    --look for heroic resource or malice cost and see if we can afford it.
                    local cannotAfford = false
                    for _, entry in ipairs(costInfo.details or {}) do
                        if entry.cost == CharacterResource.heroicResourceId or entry.cost == CharacterResource.maliceResourceId then
                            cannotAfford = not entry.canAfford
                            break
                        end
                    end

                    --If a cost reducer (e.g. sacrificing minions) could make this affordable, the card says so.
                    --Under strict rules the press is then allowed, but it opens the reducer's step first.
                    local reducerText = nil
                    local reducerCaster = CasterToken(ability)
                    if not costInfo.canAfford and reducerCaster ~= nil then
                        local covered, text = DrawSteelActionBar._costReducers.CanCover(reducerCaster, ability, costInfo)
                        if covered then
                            reducerText = text
                        end
                    end
                    m_needsReducer = reducerText ~= nil and StrictActionEconomyEnforced()
                    if m_needsReducer then
                        cannotAfford = false
                    end
                    element:SetClass("needsReducer", reducerText ~= nil)

                    SetCannotAfford(cannotAfford, not costInfo.canAfford and not m_needsReducer)

                    --offTurn is its own class (styled like expended in
                    --AbilityStyles) so it clears cleanly when a pooled chip is
                    --re-pointed at an on-turn ability.
                    m_offTurn = AbilityIsOffTurn(ability)
                    resultPanel:SetClassTree("offTurn", m_offTurn)
                    if m_offTurn then
                        element.text = "Not your turn"
                        return
                    end

                    if reducerText ~= nil then
                        element.text = reducerText
                        return
                    end

                    for _, entry in ipairs(costInfo.details) do
                        if entry.description ~= nil and (not entry.canAfford) then
                            --this means there is an 'anonymous' cost, e.g. number of times they can use per round.
                            local refreshBase, refreshCount = CharacterResource.ParseRefreshType(entry.refreshType)
                            if refreshBase == "long" then
                                element.text = "Already used since respite"
                            elseif refreshBase == "victory" then
                                if (refreshCount or 1) > 1 then
                                    element.text = string.format("Already used; needs %d Victories", refreshCount)
                                else
                                    element.text = "Already used until next Victory"
                                end
                            else
                                element.text = string.format("Already used this %s", refreshBase)
                            end
                            return
                        end
                    end

                    if ability.categorization == "Villain Action" then
                        element.text = ability:try_get("villainAction")
                        return
                    end

                    local keywords = {}
                    for k,_ in pairs(ability.keywords) do
                        keywords[#keywords+1] = ActivatedAbility.CanonicalKeyword(k)
                    end
                    table.sort(keywords)
                    element.text = string.join(keywords, ", ")
                end,
            },

            --Decision 45 (overview only): the conditions this ability can
            --apply, as the token-UI glyphs, up to two then "+N"; always on,
            --not lens-gated, so the Control lens is discoverable from the
            --chips. Inline under the keywords (the chip's right corner is
            --already the cost diamond's and the novelty pip's).
            gui.Panel {
                classes = { "overviewConditionRow", "collapsed" },
                gui.Panel { classes = { "overviewConditionIcon", "collapsed" }, bgimage = "panels/square.png" },
                gui.Panel { classes = { "overviewConditionIcon", "collapsed" }, bgimage = "panels/square.png" },
                gui.Label { classes = { "overviewConditionMore", "collapsed" }, text = "" },
                ability = function(element, ability)
                    local icons = {}
                    if args.overviewPress ~= nil then
                        icons = OverviewConditionIcons(OverviewAbilityFacets(ability))
                    end
                    local children = element.children
                    local names = {}
                    for _, icon in ipairs(icons) do
                        names[#names + 1] = icon.name
                    end
                    for i = 1, OVERVIEW.CHIP_CONDITION_ICONS do
                        local panel = children[i]
                        local icon = icons[i]
                        if icon == nil then
                            panel:SetClass("collapsed", true)
                        else
                            panel:SetClass("collapsed", false)
                            panel.bgimage = icon.icon
                            panel.selfStyle.bgcolor = icon.bgcolor
                        end
                    end
                    local more = children[OVERVIEW.CHIP_CONDITION_ICONS + 1]
                    if #icons > OVERVIEW.CHIP_CONDITION_ICONS then
                        more.text = string.format("+%d", #icons - OVERVIEW.CHIP_CONDITION_ICONS)
                        more:SetClass("collapsed", false)
                    else
                        more:SetClass("collapsed", true)
                    end
                    element.data.tooltip = table.concat(names, ", ")
                    element:SetClass("collapsed", #icons == 0)
                end,
                data = { tooltip = "" },
                hover = function(element)
                    if element.data.tooltip ~= "" then
                        gui.Tooltip("Can apply: " .. element.data.tooltip)(element)
                    end
                end,
            },

            --Director overview only (args.overviewPress set): the action
            --economy in legible text - "Maneuver" / "Free Maneuver" / "Free
            --Action"; main actions stay unmarked. Ordinary menus never show
            --it (the drawer already says which action the menu is).
            gui.Label {
                classes = { "overviewActionType", "collapsed" },
                text = "",
                ability = function(element, ability)
                    local text = ""
                    if args.overviewPress ~= nil then
                        local _, label = OverviewActionType(ability)
                        text = label or ""
                    end
                    element.text = text
                    element:SetClass("maneuver", text == "Maneuver" or text == "Free Maneuver")
                    element:SetClass("freeaction", text == "Free Action")
                    element:SetClass("collapsed", text == "")
                end,
            },

            --P2-c2 / X14: under an active lens, the lens's sort key on a
            --matching overview chip ("6 damage per target", "Push 3").
            gui.Label {
                classes = { "overviewLensKey", "collapsed" },
                text = "",
                ability = function(element, ability)
                    local text = nil
                    if args.overviewPress ~= nil and g_overviewLens ~= "all" then
                        text = OverviewLensKeyText(OverviewAbilityFacets(ability), g_overviewLens)
                    end
                    element.text = text or ""
                    element:SetClass("collapsed", text == nil)
                end,
            },
        },

        m_novelMarker,
        m_badgeRow,
    }

    if args.ability ~= nil then
        resultPanel:FireEventTree("ability", args.ability)
    end

    return resultPanel
end

local function TriggerPreviewPanel()
    local m_trigger = nil
    local resultPanel

    resultPanel = gui.Panel{
        classes = {"abilityHeading", "nonselectable"},
        hover = function(element)
            if m_trigger ~= nil then
                CharacterPanel.DisplayAbility(g_token, m_trigger, {})
            end
        end,
        dehover = function(element)
            if m_trigger ~= nil then
                CharacterPanel.HideAbility(m_trigger)
            end
        end,

        rightClick = function(element)
            local entries = {}
            entries[#entries + 1] = {
                text = 'Share to Chat',
                click = function()
                    element.popup = nil
                    if g_token == nil then
                        return
                    end
                    chat.ShareObjectInfo(nil, nil, { charid = g_token.charid, ability = m_trigger })
                end,
            }

            element.popup = gui.ContextMenu {
                entries = entries,
            }
        end,

        gui.Label{
            classes = {"abilityIconPanel"},
            trigger = function(element, trigger)
                m_trigger = trigger
                local isPassive = trigger.type == "passive"
                local isFree = trigger.type == "free"
                element.selfStyle.gradient = cond(isPassive, mod.shared.passiveTriggerGradient,
                    cond(isFree, mod.shared.freeTriggerGradient, mod.shared.triggerGradient))
            end,

            text = "!",
            bgimage = "panels/square.png",
            bgcolor = "white",
            hueshift = 0,
            saturation = 1,
            brightness = 1,
        },
        gui.Panel{
            classes = {"abilityInfoPanel"},
            gui.Label{
                classes = {"abilityTitle", "expended"},
                hmargin = 6,
                vmargin = 0,
                tmargin = 0,
                trigger = function(element, trigger)
                    element.text = trigger.name
                end,
            },
            gui.Label{
                classes = {"abilityInfoLabel", "expended"},
                hmargin = 6,
                vmargin = 0,
                tmargin = 0,
                trigger = function(element, trigger)
                    if trigger.type == "passive" then
                        element.text = "Passive"
                    elseif trigger.type == "free" then
                        element.text = "Free Triggered Action"
                    else
                        element.text = "Triggered Action"
                    end
                end,
            },
        }
    }

    return resultPanel
end

local function PowerRollTriggersSubmenu(args)
    local m_children = {
        gui.Label {
            classes = { "submenuHeading" },
            text = "All Triggers",
        }
    }

    local resultPanel

    resultPanel = gui.Panel {
        vpad = -4,

        classes = { "abilitySubMenu" },
        floating = true,
        halign = "right",
        hmargin = -200,
        blurBackground = true,
        triggers = function(element, triggers)
            if #triggers == 0 then
                element:SetClass("collapsed", true)
                return
            end

            element:SetClass("collapsed", false)

            local heading = m_children[#m_children]
            m_children[#m_children] = nil

            table.sort(triggers, function(a, b)
                return (a.type .. a.name) < (b.type .. b.name)
            end)

            for i,trigger in ipairs(triggers) do
                m_children[i] = m_children[i] or TriggerPreviewPanel()
                m_children[i]:FireEventTree("trigger", trigger)
                m_children[i]:SetClass("collapsed", false)
            end

            for i = #triggers + 1, #m_children do
                m_children[i]:SetClass("collapsed", true)
            end

            m_children[#m_children+1] = heading
            element.children = m_children
        end,

        children = m_children,
    }

    return resultPanel
end

--Director multi-monster overview: the column FOOTER BAR (slice (d)).
--
--An overview column (see BuildOverviewColumns / the "unique" menu branch)
--replaces the ordinary "submenuHeading" text label at the foot of the column
--with a bar in the same visual position and palette (solid #1D1D1D, gold
--text) that carries the statblock's identity and per-round SIGNALS - never
--a verdict (Decision 48): the representative token's real portrait, the
--statblock name (+ " xN"), the stat-block role line ("Level 1 Horde
--Harrier", from monster.cr/.role exactly as the stat block header prints it;
--nothing is fabricated when that data is missing), the RAW STAMINA
--("13/15", F2-5 - the earlier Low/Moderate/High band was relative to the
--creature's own max and said nothing useful) and the ACTED state from the
--live initiative queue (InitiativeQueue:HasHadTurn): silent while not yet
--acted, red "Turn already taken" once acted, "Acting now" mid-turn. Everything is text;
--colour is never the only channel (Decision 51/X12); text >= 12px (X11 read
--floor; F2-4 raised it from 11 - too small on a laptop).
--
--When a column has more than one member (Goblin Warrior x2), the footer grows
--one compact MINI-ROW per member - per SQUAD for minions, since a squad is one
--actor sharing one initiative slot and one stamina pool - each with a tiny
--portrait and TWO lines: the member's name (ellipsized, F2-4 - one line
--overflowed the column) and "13/15" (+ the acted state) (X7). At most three rows
--are shown, then "+N more".
--
--Clicking the bar LOCATES the column: dmhub.CenterOnToken on the
--representative and dmhub.PulseHighlightToken on every member; clicking a
--mini-row locates that member. NEVER dmhub.FocusToken (it selects, which
--collapses the overview scope - Decision 51/X5); dmhub.selectedTokens is not
--touched.
--
--When EVERY member of a column has acted this round the whole column is
--dimmed (class "acted" on the abilitySubMenu -> chips at 0.5 opacity, still
--clickable/discoverable per Decision 4); nothing else dims a column.
--
--Pooled-panel rule (Field test log): the footer and its mini-rows are created
--ONCE per ActionSubMenu and updated through the "overviewColumn" event; no
--children list is ever reassigned after construction.
--
--Styling lives in OVERVIEW_FOOTER_RULES (next to NOVEL_MARKER_RULES, merged
--into the action bar root's cascade).

--Raw stamina for a token as "13/15" (+ " +T" temporary stamina when any);
--nil when the creature has no usable stamina numbers. F2-5: the earlier
--qualitative band (Low/Moderate/High, relative to the creature's OWN max)
--told the Director nothing about survivability - a 15-max Warrior and an
--80-max Monarch both read "High" - and in practice nearly every column read
--"High". The raw numbers are cheap and unambiguous (Decision 9's "show raw
--numbers"); the survivability question itself is the Phase 2 threat
--estimate. For a minion, CurrentHitpoints/MaxHitpoints already report the
--SQUAD pool (MCDMCreature.lua ~:172/:4710), so this is the squad's pool.
local function OverviewStaminaText(tok)
    local cur, max, temp = nil, nil, nil
    pcall(function()
        cur = tok.properties:CurrentHitpoints()
        max = tok.properties:MaxHitpoints()
    end)
    pcall(function()
        temp = tok.properties:TemporaryHitpoints()
    end)
    if type(cur) ~= "number" or type(max) ~= "number" or max <= 0 then
        return nil
    end
    local text = string.format("%d/%d", round(cur), round(max))
    if type(temp) == "number" and temp > 0 then
        text = string.format("%s +%d", text, round(temp))
    end
    return text
end

--P2-a: the status entries a token's HUD shows (conditions, ongoing effects,
--registered status icons) via TokenUI.CalculateStatusIcons, each reduced to
--{id, icon, style, name, hoverText, threat, casterName}. THREAT = the
--effect's caster is NOT a director-run monster, i.e. a hero put it there
--(a Tactician's Mark, a Censor's judgment): deterministic and it says who
--the heroes intend to kill (2026-08-18 play observation) - the footer
--draws those with a red ring and mirrors them in red text. Self-applied
--monster buffs and plain conditions stay neutral.

--A registered status icon's hoverText may be a FUNCTION (creature) ->
--string, computed live on hover (the wounded icon in DrawSteelTokenHud).
--Resolve it once here; anything non-string becomes nil.
local function OverviewStatusHoverText(icon, tok)
    local text = icon.hoverText
    if type(text) == "function" then
        local ok, result = pcall(text, tok and tok.properties or nil)
        text = ok and result or nil
    end
    if type(text) ~= "string" then
        return nil
    end
    return text
end

local function OverviewStatusName(icon, hoverText)
    if icon.statusText ~= nil and icon.statusText ~= "" then
        return icon.statusText
    end
    local text = hoverText or icon.id or "Status"
    --"Name: description" / "Name (2): description" -> Name
    text = string.gsub(text, "<[^>]*>", "")
    local name = string.match(text, "^([^:\n]+)") or text
    name = string.gsub(name, "%s*%(%d+%)%s*$", "")
    return trim(name)
end

--Returns entries, captain: the squad-captain crown (status id "captain") is
--split out - it is IDENTITY, not a transient status, and the footer shows it
--beside the name (field test 7), never in the status strip.
local function OverviewStatusEntries(tok)
    local entries = {}
    local captain = nil
    if tok == nil or not tok.valid or tok.properties == nil then
        return entries, captain
    end
    local icons = nil
    pcall(function() icons = TokenUI.CalculateStatusIcons(tok) end)
    for _, icon in ipairs(icons or {}) do
        --Skip the director-only eye and the walk-elevation glyph (an altitude
        --readout, not a status; it is hidden at altitude 0 on the HUD).
        if icon ~= nil and icon.id == "captain" then
            captain = icon
        elseif icon ~= nil and icon.icon ~= nil and icon.id ~= "invisible" and not icon.hideAtZeroAltitude then
            local threat = false
            local casterName = nil
            if icon.casterid ~= nil then
                local caster = dmhub.GetTokenById(icon.casterid)
                if caster ~= nil and caster.valid then
                    threat = not IsOverviewCreatureToken(caster)
                    pcall(function()
                        if caster.canLocalPlayerSeeName then
                            casterName = caster.name
                        end
                    end)
                    casterName = casterName or "a hero"
                end
            end
            local hoverText = OverviewStatusHoverText(icon, tok)
            entries[#entries + 1] = {
                id = icon.id,
                icon = icon.icon,
                style = icon.style,
                name = OverviewStatusName(icon, hoverText),
                hoverText = hoverText,
                threat = threat,
                casterName = casterName,
                ord = #entries + 1,
            }
        end
    end
    --Threat flags first (stable otherwise), so the strip's "+N" never hides
    --one.
    table.sort(entries, function(a, b)
        if a.threat ~= b.threat then
            return a.threat
        end
        return a.ord < b.ord
    end)
    return entries, captain
end

--Red "Marked by Talent" (+N) mirror of a member's threat flags; nil if none.
--prefixLength = the characters already on the line ("14/15 - "); the caster
--is named only while the whole line still fits the 151px footer text column
--(~26 chars at 12px) - the icon's hover text always names it.
local function OverviewThreatText(entries, prefixLength)
    local threats = {}
    for _, entry in ipairs(entries or {}) do
        if entry.threat then
            threats[#threats + 1] = entry
        end
    end
    if #threats == 0 then
        return nil
    end
    local first = threats[1]
    local text = first.name
    if first.casterName ~= nil then
        local long = string.format("%s by %s", text, first.casterName)
        if (prefixLength or 0) + #long <= 26 then
            text = long
        end
    end
    if #threats > 1 then
        text = string.format("%s +%d", text, #threats - 1)
    end
    return string.format("<color=%s>%s</color>", OVERVIEW.THREAT_COLOR, text)
end

--P2-d (X7 / Decision 48 signal): REACH ESTIMATE - how many heroes this
--member could get at this turn: speed + the longest range among its kit
--abilities that target enemies (melee counts 1), measured in straight-line
--squares (Chebyshev, as Draw Steel counts) from the token; walls, terrain
--and difficult ground are ignored, so it is an ESTIMATE and says so. Heroes
--= live tokens on the map that are not director-run monsters.
local function OverviewHeroTokens()
    local heroes = {}
    for _, tok in ipairs(dmhub.GetTokens() or {}) do
        if tok ~= nil and tok.valid and tok.properties ~= nil and not tok.isObject and not IsOverviewCreatureToken(tok) then
            local down = false
            pcall(function() down = tok.properties:IsDown() end)
            if not down then
                heroes[#heroes + 1] = tok
            end
        end
    end
    return heroes
end

local function OverviewKitRange(tok, abilities)
    local best = 1
    for _, ability in ipairs(abilities or {}) do
        pcall(function()
            local tt = ability.targetType
            if tt ~= "self" and tt ~= "emptyspace" and tt ~= "anyspace" and tt ~= "map" then
                local r = tonumber(ability:GetRange(tok.properties))
                if r ~= nil and r > best then
                    best = r
                end
            end
        end)
    end
    return best
end

local function OverviewReach(tok, abilities, heroes)
    if tok == nil or not tok.valid or tok.properties == nil then
        return nil
    end
    local speed = 0
    pcall(function() speed = tonumber(tok.properties:GetSpeed()) or 0 end)
    local range = OverviewKitRange(tok, abilities)
    local reach = speed + range
    local count = 0
    local ok = pcall(function()
        local locs = tok.locsOccupying
        if locs == nil or #locs == 0 then
            locs = { tok.loc }
        end
        for _, hero in ipairs(heroes or {}) do
            local hloc = hero.loc
            local nearest = nil
            for _, loc in ipairs(locs) do
                local d = math.max(math.abs(loc.x - hloc.x), math.abs(loc.y - hloc.y))
                if nearest == nil or d < nearest then
                    nearest = d
                end
            end
            if nearest ~= nil and nearest <= reach then
                count = count + 1
            end
        end
    end)
    if not ok then
        return nil
    end
    return { count = count, reach = reach, speed = speed, range = range }
end

--One local for the whole P2-e feature (the file is near Lua's 200
--top-level-locals limit): constants + the hero-profile cache + the
--pathfinding cache. Declared HERE, above OverviewAreaCatch, its first
--reader - a later local declaration would leave that reference resolving
--to an uninitialized (raising) global.
local g_overviewRisk = {
    allowance = 4,
    red = "#E06464",
    amber = "#E0A050",
    cache = { time = -1, list = {} },
}

--Field test 26: an Area chip earns the twin-person badge POSITIONALLY -
--only when the area could catch two or more heroes somewhere the monster
--can reach this turn. Field test 30 (Ricky: Synlirii Grafts' 1 burst
--flagged a pair no neuronite could legally reach): the MOVEMENT leg now
--uses the engine's real pathfinding (walls + occupied squares) via
--tok:CalculatePathfindingArea(speed x 10 decis), cached per frame per
--token on g_overviewRisk.pathCache - the badge pass and the column pass
--both ask, for every area ability. The cast + area legs stay Chebyshev
--with no walls or line of sight: two heroes are catchable together when
--their mutual distance fits the area's diameter AND some single legal end
--square has BOTH within cast range + area size (a per-axis interval
--argument makes that pair test exact in open field). A burst-style
--ability stores its size in range with no radius, so radius falls back to
--range with 0 cast range. If pathfinding is unavailable the old
--straight-line envelope from the current squares stands in.
local function OverviewAreaCatch(tok, ability)
    if tok == nil or not tok.valid or tok.properties == nil then
        return nil
    end
    local radius = nil
    local castRange = 0
    pcall(function()
        radius = tonumber(ability:try_get("radius"))
        castRange = tonumber(ability.range) or 0
    end)
    if radius == nil or radius <= 0 then
        radius = castRange
        castRange = 0
    end
    if radius == nil or radius <= 0 then
        return nil
    end
    local speed = 0
    pcall(function() speed = tonumber(tok.properties:GetSpeed()) or 0 end)

    local currentSquares = function()
        local result = {}
        pcall(function()
            local locs = tok.locsOccupying
            if locs == nil or #locs == 0 then
                locs = { tok.loc }
            end
            for _, loc in ipairs(locs) do
                result[#result + 1] = loc
            end
        end)
        return result
    end

    --Legal end squares for this token's move this turn (plus its current
    --squares - staying put is always legal), cached per frame per token.
    local now = dmhub.Time()
    if g_overviewRisk.pathCache == nil or g_overviewRisk.pathCache.time ~= now then
        g_overviewRisk.pathCache = { time = now }
    end
    local squares = nil
    local cached = g_overviewRisk.pathCache[tok.id]
    if cached ~= nil then
        squares = cached.squares
    else
        pcall(function()
            local area = tok:CalculatePathfindingArea(speed * 10)
            if area ~= nil then
                squares = {}
                for _, info in pairs(area) do
                    squares[#squares + 1] = info.loc
                end
            end
        end)
        if squares ~= nil then
            for _, loc in ipairs(currentSquares()) do
                squares[#squares + 1] = loc
            end
        end
        g_overviewRisk.pathCache[tok.id] = { squares = squares }
    end

    local reach = castRange + radius
    if squares == nil or #squares == 0 then
        squares = currentSquares()
        reach = speed + castRange + radius
    end
    if #squares == 0 then
        return nil
    end

    local reachable = {}
    local ok = pcall(function()
        for _, hero in ipairs(OverviewHeroTokens()) do
            local hloc = hero.loc
            for _, loc in ipairs(squares) do
                local d = math.max(math.abs(loc.x - hloc.x), math.abs(loc.y - hloc.y))
                if d <= reach then
                    reachable[#reachable + 1] = { loc = hloc, name = hero.name }
                    break
                end
            end
        end
    end)
    if not ok or #reachable < 2 then
        return nil
    end
    --Every hero who appears in at least one catchable pair is "positioned
    --vulnerably"; the tooltip names them (Ricky's wording, field test 27).
    --A pair only counts when ONE legal end square covers both heroes.
    local caught = {}
    for i = 1, #reachable do
        for j = i + 1, #reachable do
            local d = math.max(math.abs(reachable[i].loc.x - reachable[j].loc.x), math.abs(reachable[i].loc.y - reachable[j].loc.y))
            if d <= radius * 2 then
                for _, loc in ipairs(squares) do
                    local di = math.max(math.abs(loc.x - reachable[i].loc.x), math.abs(loc.y - reachable[i].loc.y))
                    local dj = math.max(math.abs(loc.x - reachable[j].loc.x), math.abs(loc.y - reachable[j].loc.y))
                    if di <= reach and dj <= reach then
                        caught[i] = true
                        caught[j] = true
                        break
                    end
                end
            end
        end
    end
    local names = {}
    for i = 1, #reachable do
        if caught[i] then
            names[#names + 1] = reachable[i].name or "A hero"
        end
    end
    if #names < 2 then
        return nil
    end
    return names
end

--"3 heroes in reach" / "1 hero in reach" / "No hero in reach"; short = "3 in
--reach" for the mini-rows.
--Zero reads AMBER + bold (field test 4: white "0 in reach" did not steer -
--zero is the "rule this monster out this turn" cue and must pop the way
--"Turn already taken" does in red).
local function OverviewReachText(reach, short)
    if reach == nil then
        return nil
    end
    --Field test 11 (Ricky's own silent-default rule, applied back at him):
    --being able to reach heroes is the NORMAL state and says nothing worth
    --reading on every chip - only the exception prints. Zero reach = amber
    --"Can't reach any hero" = rule this monster out this turn. This also
    --kills the near-duplicate reading with the risk box's "N heroes within
    --striking range" (that line is the heroes' threat TO the monster and
    --stays, as the WHY under the risk tag).
    if reach.count > 0 then
        return nil
    end
    if short then
        return string.format("<color=%s><b>can reach no hero</b></color>", OVERVIEW.NOREACH_COLOR)
    end
    return string.format("<color=%s><b>Can't reach any hero</b></color>", OVERVIEW.NOREACH_COLOR)
end

--P2-e THREAT ESTIMATE (F2-5c, signed off by Ricky 2026-08-19): "if the
--heroes strike this monster, could it die before it acts?" A risk band with
--REASONS, never a verdict - always "could", crits are luck (Decision 48).
--Silent when safe (never label the default state).
--
--Model, per monster member:
--  * heroes who can STRIKE it: hero speed + the hero's longest damaging
--    range >= straight-line distance (same Chebyshev estimate as P2-d,
--    walls/terrain ignored);
--  * each hero's BURST = best tier-2 damage across their abilities (same
--    parser as the lenses) + a flat RIDER allowance for a triggered action /
--    mark benefit (the Cursespitter died to crit + Mark trigger + a second
--    ability - one hit is never the yardstick);
--  * a hero who has ALREADY ACTED counts at HALF weight, not zero (Ricky:
--    Strike Now can invoke a spent hero, so the risk is lower, not gone);
--  * a monster MARKED/JUDGED by a hero is a declared kill target: red
--    whenever anyone can reach it.
--Bands: RED "High target risk" = marked with a hero in reach, or stamina <=
--best single adjusted burst + rider; AMBER "At risk" = stamina <= the two
--best adjusted bursts + rider, or marked with nobody in reach.
--Hero combat profiles (speed, longest damaging range, best tier-2 burst,
--acted), cached briefly: several columns x members all ask within one
--populate pass, and hero kits do not change mid-frame.
local function OverviewHeroProfiles()
    local now = dmhub.Time()
    if g_overviewRisk.cache.time == now then
        return g_overviewRisk.cache.list
    end
    local q = dmhub.initiativeQueue
    if q ~= nil and q.hidden then
        q = nil
    end
    local list = {}
    for _, hero in ipairs(OverviewHeroTokens()) do
        --Field test 19 (v2, after Ricky's D3 kills beat the signature-only
        --rule): the hero's threat is their best AFFORDABLE hit, priced from
        --the ENGINE's caster-resolved tier text (characteristic and text
        --bonuses included - raw-text parsing dropped "+R"/"+A"), plus the
        --surge damage they are actually holding. Heroics count when the
        --hero could afford them at the start of their turn (held resource
        --+ SURGE/turn-gain assumptions below). Known accepted gaps:
        --roll-time modifiers (fire specialization) and trait immunities.
        local profile = { token = hero, speed = 0, range = 1,
            bestBurst = 0, bestPush = 0, bestSquad = 0,
            bestName = nil, pushName = nil,
            surgeDamage = 0, maxTier3 = 0, maxHit = 0, spent = false }
        --Field test 39: worst-case damage for the green High Stamina tag.
        --Reads a resolved tier line with its DICE MAXED ("2d6 + 19" -> 31);
        --plain numbers pass through. nil when the line has no leading number.
        local function MaxDamageFromResolved(resolved)
            if type(resolved) ~= "string" then
                return nil
            end
            local plain = string.gsub(resolved, "<[^>]*>", "")
            local n, d, bonus = string.match(plain, "^%s*(%d+)[dD](%d+)%s*%+%s*(%d+)")
            if n ~= nil then
                return tonumber(n) * tonumber(d) + tonumber(bonus)
            end
            n, d = string.match(plain, "^%s*(%d+)[dD](%d+)")
            if n ~= nil then
                return tonumber(n) * tonumber(d)
            end
            return tonumber(string.match(plain, "^%s*(%d+)"))
        end
        pcall(function() profile.speed = tonumber(hero.properties:GetSpeed()) or 0 end)
        pcall(function()
            local resources = hero.properties:GetResources() or {}
            local heroicHeld = resources[CharacterResource.heroicResourceId] or 0
            local surges = resources[CharacterResource.surgeResourceId] or 0
            local highest = tonumber(hero.properties:HighestCharacteristic()) or 2
            profile.surgeDamage = math.min(surges, 2) * highest

            local abilities = hero.properties:GetActivatedAbilities { bindCaster = true } or {}
            for _, ability in ipairs(abilities) do
                local variations = { ability }
                if ability.meleeAndRanged then
                    variations = { ability.meleeVariation, ability.rangedVariation }
                end
                for _, variation in ipairs(variations) do
                    local facets = OverviewAbilityFacets(variation)
                    if facets.damage then
                        local affordable = true
                        if variation.categorization == "Heroic Ability" then
                            local cost = GetHeroicResourceOrMaliceCost(variation) or 0
                            affordable = cost <= heroicHeld + 2
                        end
                        if affordable then
                            --Resolve the tier-2 line for THIS caster.
                            local resolved = nil
                            pcall(function()
                                for _, behavior in ipairs(variation.behaviors or {}) do
                                    if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                                        local tiers = behavior:try_get("tiers")
                                        if tiers ~= nil and tiers[2] ~= nil then
                                            resolved = ActivatedAbilityDrawSteelCommandBehavior.DisplayRuleTextForCreature(hero.properties, tiers[2], nil, true)
                                        end
                                    end
                                end
                            end)
                            local dmg = facets.damageValue
                            if type(resolved) == "string" then
                                local n = tonumber(string.match(string.gsub(resolved, "<[^>]*>", ""), "^%s*(%d+)"))
                                if n ~= nil then
                                    dmg = n
                                end
                            end
                            if dmg > profile.bestBurst then
                                profile.bestBurst = dmg
                                profile.bestName = variation.name
                            end
                            local push = dmg + (facets.forcedDistance or 0)
                            if facets.forcedDistance ~= nil and facets.forcedDistance > 0 and push > profile.bestPush then
                                profile.bestPush = push
                                profile.pushName = variation.name
                            end
                            --Field test 27 (Ricky's Two Shot correction):
                            --against a minion squad every target of a
                            --multi-target strike hits the SAME pool, so
                            --the hero's squad threat is dmg x targets.
                            local squadHit = dmg
                            local numTargets = tonumber(variation.numTargets) or 1
                            if variation.targetType == "target" and numTargets > 1 then
                                squadHit = dmg * numTargets
                            end
                            if squadHit > profile.bestSquad then
                                profile.bestSquad = squadHit
                            end
                        end
                        --Field test 39: the High Stamina ceiling ignores
                        --affordability on purpose - crits grant extra turns
                        --and allies grant free strikes, so the worst case
                        --is any ability's MAXED tier-3 line.
                        pcall(function()
                            for _, behavior in ipairs(variation.behaviors or {}) do
                                if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                                    local tiers = behavior:try_get("tiers")
                                    if tiers ~= nil and tiers[3] ~= nil then
                                        local resolved = ActivatedAbilityDrawSteelCommandBehavior.DisplayRuleTextForCreature(hero.properties, tiers[3], nil, true)
                                        local maxDamage = MaxDamageFromResolved(resolved)
                                        if maxDamage ~= nil and maxDamage > profile.maxTier3 then
                                            profile.maxTier3 = maxDamage
                                        end
                                    end
                                end
                            end
                        end)
                        local tt = variation.targetType
                        if tt ~= "self" and tt ~= "emptyspace" and tt ~= "anyspace" and tt ~= "map" then
                            local r = tonumber(variation:GetRange(hero.properties))
                            if r ~= nil and r > profile.range then
                                profile.range = r
                            end
                        end
                    end
                end
            end
            profile.maxHit = profile.maxTier3 + 3 * highest
        end)
        if q ~= nil then
            pcall(function() profile.spent = q:HasHadTurn(InitiativeQueue.GetInitiativeId(hero)) == true end)
        end
        list[#list + 1] = profile
    end
    g_overviewRisk.cache = { time = now, list = list }
    return list
end

--Field test 18 (Ricky's redesign after D3 playtest): ONE state only.
--"NEAR DEATH" (red) = an UNSPENT hero within striking range would drop the
--monster with a tier-2 hit of a SIGNATURE ability. Spent heroes do not
--count at all - they cannot act before the Director's next turn. No amber
--tier, no allowances, no guidance lines: a simple, legible rule (accepted
--trade-off, recorded: combos/crits/heroics can still kill "safe" monsters).
--Cheap forced-movement flag (no wall physics): if the signature alone
--misses the kill but signature + its push distance would reach it, the
--monster still reads Near Death with a "push could finish it" bullet.
--
--Returns risk (nil, or {level="red", text, tooltip}), safeOutside (true
--when NO unspent hero has the monster within striking range - the green
--"Outside reach of heroes" line; recorded exception for later: on the
--Director's last turn of the round, next round's refreshed heroes matter).
local function OverviewThreatEstimate(tok, threats, inCombat)
    if not inCombat or tok == nil or not tok.valid or tok.properties == nil then
        return nil, false
    end
    local cur = nil
    pcall(function() cur = tonumber(tok.properties:CurrentHitpoints()) end)
    if cur == nil or cur <= 0 then
        return nil, false
    end
    local isMinion = false
    pcall(function() isMinion = tok.properties.minion == true end)

    local locs = nil
    pcall(function()
        locs = tok.locsOccupying
        if locs == nil or #locs == 0 then
            locs = { tok.loc }
        end
    end)
    if locs == nil then
        return nil, false
    end

    local killer = nil
    local pushKiller = nil
    local anyUnspentInReach = false
    for _, profile in ipairs(OverviewHeroProfiles()) do
        if not profile.spent then
            local hloc = nil
            pcall(function() hloc = profile.token.loc end)
            if hloc ~= nil then
                local nearest = nil
                for _, loc in ipairs(locs) do
                    local d = math.max(math.abs(loc.x - hloc.x), math.abs(loc.y - hloc.y))
                    if nearest == nil or d < nearest then
                        nearest = d
                    end
                end
                if nearest ~= nil and nearest <= profile.speed + profile.range then
                    anyUnspentInReach = true
                    --A minion squad's stamina is the shared pool, and a
                    --multi-target strike hits it once per target (Two
                    --Shot vs pitlings), so squads face bestSquad.
                    local burst = profile.bestBurst
                    if isMinion and profile.bestSquad > burst then
                        burst = profile.bestSquad
                    end
                    local potential = burst + profile.surgeDamage
                    local pushPotential = profile.bestPush + profile.surgeDamage
                    if burst > 0 and cur <= potential then
                        if killer == nil then
                            killer = profile
                        end
                    elseif profile.bestPush > 0 and cur <= pushPotential then
                        if pushKiller == nil then
                            pushKiller = profile
                        end
                    end
                end
            end
        end
    end

    local safeOutside = not anyUnspentInReach

    --Field test 34 (Ricky): debuff facts are STRUCTURED bullets - each
    --carries the condition's glyph so the footer can render the symbol
    --instead of a "- " and the member rows can repeat the same symbol to
    --show WHO it applies to. Plain bullets (Low Stamina, push) have no
    --glyph. Dedupe by text; cap at `limit` with a "+N more" tail.
    local function ThreatBullets(limit)
        local list = {}
        local seenTag = {}
        local total = 0
        for _, entry in ipairs(threats or {}) do
            local text = entry.name or "Marked"
            if entry.casterName ~= nil then
                text = string.format("%s by %s", text, entry.casterName)
            else
                text = text .. " by a hero"
            end
            if not seenTag[text] then
                seenTag[text] = true
                total = total + 1
                if total <= limit then
                    local bgcolor = nil
                    if type(entry.style) == "table" and entry.style.bgcolor ~= nil then
                        bgcolor = entry.style.bgcolor
                    end
                    list[#list + 1] = { text = text, icon = entry.icon, bgcolor = bgcolor, hoverText = entry.hoverText }
                end
            end
        end
        if total > limit and #list > 0 then
            list[#list].text = string.format("%s +%d more", list[#list].text, total - limit)
        end
        return list
    end

    --Field test 37 (Ricky): horde monsters wear the Squishy tag too. A
    --horde's REAL Near Death still outranks it (unlike minions) so the
    --per-member skulls and the note-first row sort keep pointing at the
    --one that is actually dying.
    local isHorde = false
    pcall(function() isHorde = string.lower(tok.properties:Organization() or "") == "horde" end)

    if isMinion or (killer == nil and pushKiller == nil) then
        if isMinion or isHorde then
            --Field test 28 (Ricky): a minion column ALWAYS reads
            --"Squishy", never "Near Death" - a squishy monster is almost
            --always near death anyway, so one word carries it (his call,
            --recorded as revisitable). squishy does NOT count as dying
            --for DMG badge rule 2 and does NOT put skulls on the squad
            --mini-rows (the headline says it once).
            return {
                level = "red",
                squishy = true,
                headline = "Squishy",
                bullets = ThreatBullets(2),
                tooltip = "Squishies die quickly! Use them before they're gone.",
            }, safeOutside
        end
        return nil, safeOutside
    end

    --Headline + WHY-bullets only (Ricky: no killer names on the chip; the
    --arithmetic and the hero's name live in the tooltip).
    local bullets = { { text = "Low Stamina" } }
    for _, bullet in ipairs(ThreatBullets(2)) do
        bullets[#bullets + 1] = bullet
    end
    if killer == nil and pushKiller ~= nil then
        bullets[#bullets + 1] = { text = "A push could finish it" }
    end

    --Field test 20: the tooltip says the CONCLUSION, not the homework
    --(the earlier version listed the ability, the arithmetic and the
    --methodology - "far too technical" at the table).
    local tooltip
    if killer ~= nil then
        tooltip = "A ready hero nearby could kill this with a single ability."
    else
        tooltip = "A ready hero nearby could kill this by pushing it into something."
    end
    return {
        level = "red",
        headline = "Near Death",
        bullets = bullets,
        tooltip = tooltip,
    }, safeOutside
end

--Acted-this-round from the live initiative queue: true / false, or nil when
--there is no (visible) queue or the token has no entry in it.
local function OverviewActedState(q, tok)
    if q == nil then
        return nil
    end
    local acted = nil
    pcall(function() acted = q:HasHadTurn(InitiativeQueue.GetInitiativeId(tok)) end)
    if acted == true or acted == false then
        return acted
    end
    return nil
end

--F2-9 / Decision 15: one-line PLAY PATTERN per monster role and per
--organization, shown on hover of the footer's role line so the Director can
--pick which column to read first. Paraphrased play guidance, not rules text.
--Keys are the lowercase words monster:Role() / monster:Organization() yield.
--Field test 26: each role takes the colour of its stat block header banner
--in the Book Two PDF (sampled from Draw_Steel_Monsters_v1.01; the montage is
--in the brief). Role-less headers (Solo/Leader organizations) are the PDF's
--neutral grey.
OVERVIEW.ROLE_COLORS = {
    ambusher   = "#FBE48C",
    artillery  = "#D8D4E5",
    brute      = "#B3C9E6",
    controller = "#F8ADA9",
    defender   = "#D6D2B9",
    harrier    = "#EED0D2",
    hexer      = "#E2E9D3",
    mount      = "#CEE6EF",
    support    = "#F7E2D1",
}
OVERVIEW.ROLE_COLOR_DEFAULT = "#D7D9DA"

--The role / organization hover prose is glossary CONTENT, not Lua: the
--glossaryTerms table (data/objectTables/glossaryterms) carries one term per
--role word ("Ambusher", "Horde", ...) holding the Monster Basics text from
--Draw Steel: Monsters p4-5, with a page reference. Field test 36: prose
--composed in code contradicted real kits, so the hover only ever shows
--book text, editable in the compendium like any other glossary entry.
--A role word with no glossary term simply gets no hover prose.
--Cache: lowercase term name -> definition, dropped whenever tables refresh.
OVERVIEW.roleProse = nil
dmhub.RegisterEventHandler("refreshTables", function(keys)
    OVERVIEW.roleProse = nil
end)

local function OverviewRoleProse(word)
    if word == nil then
        return nil
    end
    if OVERVIEW.roleProse == nil then
        local index = {}
        local dataTable = dmhub.GetTable("glossaryTerms")
        if dataTable ~= nil then
            for _, term in unhidden_pairs(dataTable) do
                local definition = term:try_get("definition", "")
                if definition ~= "" then
                    index[string.lower(term.name or "")] = definition
                end
            end
        end
        OVERVIEW.roleProse = index
    end
    return OVERVIEW.roleProse[string.lower(word)]
end

--The stat block's role for the footer: line = the role line with the ROLE
--WORD first and emphasised ("<b>Controller</b>  Level 1 Horde"; a
--Leader/Solo has only the organization, so that word leads), prose = the
--hover play pattern (role + organization lines), plain = the stat block's
--own "Level 1 Horde Controller" text. nil for anything without role data.
--Built from monster.cr / monster.role exactly as the stat block header does
--(MCDMMonster.lua ~:637).
local function OverviewRoleInfo(tok)
    local props = tok.properties
    local role = nil
    local level = nil
    local isMinion = false
    local roleWord = nil
    local orgWord = nil
    pcall(function()
        if props:IsMonster() then
            role = props:try_get("role")
            level = tonumber(props:try_get("cr"))
            isMinion = props.minion == true
            roleWord = props:Role()
            orgWord = props:Organization()
        end
    end)
    if role == nil or role == "" then
        return nil
    end
    local plain = role
    if level ~= nil then
        plain = string.format("Level %d %s", round(level), role)
    end
    if isMinion and string.find(string.lower(role), "minion", 1, true) == nil then
        plain = plain .. " minion"
        orgWord = orgWord or "minion"
    end

    --Field test 8: no level on the chip (the tooltip keeps the full stat
    --block line). Natural order, role word emphasised: "Horde Controller",
    --"Minion Harrier", or just "Leader".
    local line = plain
    if roleWord ~= nil then
        local roleColor = OVERVIEW.ROLE_COLORS[string.lower(roleWord)] or OVERVIEW.ROLE_COLOR_DEFAULT
        local roleText = string.upper(string.sub(roleWord, 1, 1)) .. string.sub(roleWord, 2)
        line = string.format("<b>%s</b>", roleText)
        if orgWord ~= nil then
            line = string.upper(string.sub(orgWord, 1, 1)) .. string.sub(orgWord, 2) .. " " .. line
        end
        line = string.format("<color=%s>%s</color>", roleColor, line)
    elseif orgWord ~= nil then
        line = string.format("<color=%s><b>%s</b></color>", OVERVIEW.ROLE_COLOR_DEFAULT, string.upper(string.sub(orgWord, 1, 1)) .. string.sub(orgWord, 2))
    end

    --The book text opens with the role word itself, so no "Role:" prefix.
    local prose = {}
    local roleProse = OverviewRoleProse(roleWord)
    if roleProse ~= nil then
        prose[#prose + 1] = roleProse
    end
    local orgProse = OverviewRoleProse(orgWord)
    if orgProse ~= nil then
        prose[#prose + 1] = orgProse
    end

    return {
        plain = plain,
        line = line,
        prose = table.concat(prose, "\n"),
    }
end

--Reduce a column record ({tokens, token, name, label}) to its signals:
--  members   = one entry per actor: { token, name, tokens, stamina, acted }
--              (minions of one squad fold into a single entry, its name the
--              squad id, tokens = every selected minion of that squad);
--  actedCount / freshCount over members; allActed = every member acted;
--  inCombat  = a live, non-hidden initiative queue exists.
local function OverviewColumnSignals(column)
    local q = dmhub.initiativeQueue
    if q ~= nil and q.hidden then
        q = nil
    end

    local members = {}
    local byKey = {}
    local heroes = nil
    if q ~= nil then
        heroes = OverviewHeroTokens()
    end
    --Field test 39 (Ricky): the green High Stamina ceiling = TWICE the
    --party's best maxed tier-3 hit + 3 surges (a tier-3 crit grants
    --another turn, so the best ability can land twice). 0 disables the
    --tag (no queue, or no hero damage found).
    local highThreshold = 0
    if q ~= nil then
        for _, profile in ipairs(OverviewHeroProfiles()) do
            local hit = (profile.maxHit or 0) * 2
            if hit > highThreshold then
                highThreshold = hit
            end
        end
    end
    for _, tok in ipairs(column.tokens or {}) do
        if tok ~= nil and tok.valid and tok.properties ~= nil then
            --Field test 33: squad identity only substitutes for MINIONS.
            --A non-minion carrying a squad id is that squad's CAPTAIN
            --(field test 27's rule) - it keeps its own name and row, and
            --never folds into the squad's member entry (Goblin Warrior 8,
            --captain of Spinecleaver Squad 4, showed as "Spinecleaver
            --Squad 4" inside the Warrior column).
            local squad = nil
            pcall(function()
                if tok.properties.minion == true then
                    squad = tok.properties:MinionSquad()
                end
            end)
            local key = squad or tok.charid
            local member = byKey[key]
            if member == nil then
                member = {
                    token = tok,
                    name = squad or creature.TokenDisplayName(tok) or column.name or "Creature",
                    tokens = {},
                    stamina = OverviewStaminaText(tok),
                    --P2-d: only in combat (heroes nil otherwise -> nil).
                    reach = cond(heroes ~= nil, OverviewReach(tok, column.abilities, heroes), nil),
                    risk = nil,
                    acted = OverviewActedState(q, tok),
                    --Slice (e): mid-turn (HasHadTurn only flips at turn
                    --end), so the signal line can read "acting now".
                    acting = false,
                }
                member.statuses, member.captain = OverviewStatusEntries(tok)
                if q ~= nil then
                    pcall(function() member.acting = q.currentTurn == InitiativeQueue.GetInitiativeId(tok) end)
                end
                --P2-e: threat estimate (nil when safe / out of combat).
                local threats = {}
                for _, entry in ipairs(member.statuses or {}) do
                    if entry.threat then
                        threats[#threats + 1] = entry
                    end
                end
                member.risk, member.safe = OverviewThreatEstimate(tok, threats, q ~= nil)
                --High Stamina never co-exists with a risk tag; current
                --stamina must clear the whole party ceiling.
                member.highStamina = false
                if highThreshold > 0 and member.risk == nil then
                    local cur = nil
                    pcall(function() cur = tonumber(tok.properties:CurrentHitpoints()) end)
                    member.highStamina = cur ~= nil and cur > highThreshold
                end
                byKey[key] = member
                members[#members + 1] = member
            end
            member.tokens[#member.tokens + 1] = tok
        end
    end

    local actedCount = 0
    local freshCount = 0
    local knownCount = 0
    for _, member in ipairs(members) do
        if member.acted == true then
            actedCount = actedCount + 1
            knownCount = knownCount + 1
        elseif member.acted == false then
            freshCount = freshCount + 1
            knownCount = knownCount + 1
        end
    end

    return {
        members = members,
        actedCount = actedCount,
        --Only members with a queue entry count as not-yet-acted; a member
        --with no entry (reinforcements in "Ready Monsters") is unknown, and
        --knownCount lets the header stay silent rather than claim "2 of 2
        --not yet acted" about creatures that are not in the order at all.
        freshCount = freshCount,
        knownCount = knownCount,
        allActed = #members > 0 and actedCount == #members,
        inCombat = q ~= nil,
    }
end

--Locate on the map without selecting (Decision 51/X5): pan to one token,
--pulse a set. Never dmhub.FocusToken.
--
--F3-1: the pulse was requested but never SEEN. Two reasons, both measured
--live: dmhub.CenterOnToken{smooth=true} is a fixed ~0.5s eased tween (its
--callback fires synchronously, so it cannot be used to sequence), and the
--engine's PulseHighlightToken is a brief white flash - invisible while the
--camera is still moving, and indistinguishable from the white selection ring
--on a token that is already selected (which every overview token is). So:
--(1) the pulse is deferred until the pan has settled (immediate when the
--camera is already on the token), and (2) it is paired with the sustained
--coloured "locate" ring on the token's bottomsheet (TokenUI.lua), held for
--OVERVIEW.LOCATE_HOLD seconds. A later locate on the same token restarts
--the hold instead of being cut short by the earlier timer.

local function OverviewPulseTokens(tokens)
    for _, tok in ipairs(tokens) do
        if tok ~= nil and tok.valid then
            local charid = tok.charid
            local gen = (OVERVIEW.locateGeneration[charid] or 0) + 1
            OVERVIEW.locateGeneration[charid] = gen
            dmhub.PulseHighlightToken(charid)
            if tok.bottomsheet ~= nil and tok.bottomsheet.valid then
                tok.bottomsheet:SetClassTree("locate", true)
            end
            dmhub.Schedule(OVERVIEW.LOCATE_HOLD, function()
                if mod.unloaded or OVERVIEW.locateGeneration[charid] ~= gen then
                    return
                end
                OVERVIEW.locateGeneration[charid] = nil
                local live = dmhub.GetTokenById(charid)
                if live ~= nil and live.valid and live.bottomsheet ~= nil and live.bottomsheet.valid then
                    live.bottomsheet:SetClassTree("locate", false)
                end
            end)
        end
    end
end

local function OverviewLocate(centerToken, pulseTokens)
    if centerToken == nil or not centerToken.valid then
        return
    end
    local tokens = {}
    for _, tok in ipairs(pulseTokens or { centerToken }) do
        tokens[#tokens + 1] = tok
    end

    --Field test 4: when locating a GROUP (a minion squad's mini-row), pan to
    --the member nearest the group's centroid, not to whichever token happened
    --to be listed first - in A5 one "Squad 4" Sniper is parked with Squad 5,
    --and centering on it read as "panned to the wrong squad".
    if #tokens > 1 then
        local sx, sy, n = 0, 0, 0
        for _, tok in ipairs(tokens) do
            if tok ~= nil and tok.valid then
                pcall(function()
                    sx = sx + tok.loc.x
                    sy = sy + tok.loc.y
                    n = n + 1
                end)
            end
        end
        if n > 0 then
            local cx, cy = sx / n, sy / n
            local best, bestd = nil, nil
            for _, tok in ipairs(tokens) do
                if tok ~= nil and tok.valid then
                    local ok = pcall(function()
                        local d = math.max(math.abs(tok.loc.x - cx), math.abs(tok.loc.y - cy))
                        if bestd == nil or d < bestd then
                            best, bestd = tok, d
                        end
                    end)
                end
            end
            if best ~= nil then
                centerToken = best
            end
        end
    end

    local alreadyThere = false
    pcall(function()
        local cam = dmhub.cameraPosition
        local loc = centerToken.loc
        alreadyThere = math.abs(cam.x - loc.x) < 0.5 and math.abs(cam.y - loc.y) < 0.5
    end)

    dmhub.CenterOnToken(centerToken.charid, { smooth = true })
    if alreadyThere then
        OverviewPulseTokens(tokens)
        return
    end
    dmhub.Schedule(OVERVIEW.LOCATE_PAN_TIME, function()
        if mod.unloaded then
            return
        end
        OverviewPulseTokens(tokens)
    end)
end

--Acted-state copy for one member. Field test 4 (Ricky): NOT having acted
--is the default and is not worth a label - the chips are bright and the
--take-turn button is there; so nil for that case, nil out of combat or with
--no queue entry. Having ACTED is the thing nobody must miss: the column is
--already greyed (F2-7) and the line reads "Turn already taken" in red.
--"Acting now" keeps its own plain text (mid-turn, HasHadTurn not yet set).
local OVERVIEW_ACTED_COLOR = "#E06464"
local function OverviewActedText(member, inCombat)
    if not inCombat then
        return nil
    end
    if member.acting == true then
        return "Acting now"
    elseif member.acted == true then
        return string.format("<color=%s>Turn already taken</color>", OVERVIEW_ACTED_COLOR)
    end
    return nil
end

--"13/15" / "13/15 - Turn already taken" signal text for one member. The stamina is
--the bare current/max readout every token nameplate in the app already uses
--(a "Stamina " prefix pushed the acted state past the 151px text column and
--got it ellipsized - measured live).
--Field test 10: the signal line carries ONLY the acted state. The raw
--stamina number is gone (Low Stamina lives as a risk bullet) and the
--hero-applied effect names live in the risk box bullets - printing either
--here doubled the information.
local function OverviewSignalText(member, inCombat)
    return OverviewActedText(member, inCombat) or ""
end

--Slice (e): the members of a column that could still take a turn, one per
--DISTINCT initiative entry (a minion squad is one member already; several
--tokens sharing an initiativeGrouping fold into one). Each entry is the
--signals member record plus .initiativeid. Empty when no queue is running or
--everyone has acted.
local function OverviewFreshCandidates(signals)
    local result = {}
    if signals == nil or not signals.inCombat then
        return result
    end
    local seen = {}
    for _, member in ipairs(signals.members) do
        if member.acted == false and member.acting ~= true and member.token ~= nil and member.token.valid then
            local initiativeid = nil
            pcall(function() initiativeid = InitiativeQueue.GetInitiativeId(member.token) end)
            if initiativeid ~= nil and not seen[initiativeid] then
                seen[initiativeid] = true
                member.initiativeid = initiativeid
                result[#result + 1] = member
            end
        end
    end
    return result
end

--Slice (e): a column's chips carry the REPRESENTATIVE member's bound copy of
--each ability. When the owner prompt hands the cast to a different member,
--fetch that member's own bound copy of the same ability (same guid, same
--melee/ranged variation) so cost/range/GoblinScript resolve against the
--actual caster. Falls back to the chip's ability if no match is found.
local function OverviewMemberAbility(memberToken, ability)
    if memberToken == nil or not memberToken.valid or memberToken.properties == nil or ability == nil then
        return ability
    end
    local wanted = NovelAbilityKey(ability)
    if wanted == nil then
        return ability
    end
    local found = nil
    pcall(function()
        local kit = memberToken.properties:GetActivatedAbilities { excludeGlobal = true, bindCaster = true }
        for _, candidate in ipairs(kit or {}) do
            local variations = { candidate }
            if candidate.meleeAndRanged then
                variations = { candidate.meleeVariation, candidate.rangedVariation }
            end
            for _, variation in ipairs(variations) do
                if variation ~= nil and NovelAbilityKey(variation) == wanted then
                    found = variation
                    return
                end
            end
        end
    end)
    return found or ability
end

--Plain-English plural of a statblock name for the shared-entry button copy
--("Goblin Assassins'", "Goblin Bosses'", "Harpies'"). Only used in a
--possessive, so the result already carries the apostrophe.
local function OverviewPluralPossessive(name)
    local lower = string.lower(name)
    if string.match(lower, "[sxz]$") or string.match(lower, "[cs]h$") then
        return name .. "es'"
    end
    if string.match(lower, "[^aeiou]y$") then
        return string.sub(name, 1, -2) .. "ies'"
    end
    return name .. "s'"
end

--Field test 25: the button is ALWAYS the generic "Take turn" - long monster
--names (War Dog Subcommander) overflowed the 205px footer, and the column
--already names the creature. The specific phrasing - "Take <Name>'s turn" /
--"Take a <Name>'s turn" (several members with their own entries; the press
--then asks which) / "Take the <Names>' turn" (F2-3: members sharing ONE
--entry via initiativeGrouping act as a unit) - lives in the tooltip.
local function OverviewTakeTurnText(column, memberCount, sharedEntry)
    local name = column.name or "Creature"
    local full
    if memberCount > 1 and sharedEntry then
        full = string.format("Take the %s turn", OverviewPluralPossessive(name))
    elseif memberCount > 1 then
        full = string.format("Take a %s's turn", name)
    else
        full = string.format("Take %s's turn", name)
    end
    return "Take turn", full
end

--One pooled footer bar. Populate/refresh via FireEvent("overviewColumn",
--column, signals) where signals = OverviewColumnSignals(column).
--
--Slice (e) additions, all pooled and created once here:
--  * takeTurnButton + reasonLabel: "Take <Creature>'s turn", enabled only
--    when OverviewClaimGate passes for the representative's entry; when
--    disabled it stays visible, greyed, with the reason inline and in the
--    tooltip. Press: one fresh member -> OverviewClaimTurn directly; several
--    distinct-initiative fresh members -> arm the owner prompt below.
--  * owner-selection prompt (Decisions 32/36): FireEvent("armOwnerPrompt",
--    prompt) with prompt = { members = OverviewFreshCandidates(...), ability
--    = ActivatedAbility|nil, choose = function(member) }, or nil to disarm.
--    While armed the mini-rows list ONLY the fresh members by token name,
--    hovering a row pulses that token, pressing it calls prompt.choose. Esc /
--    click-away close the menu, which disarms (ActionMenu closemenu/toggle),
--    and any repopulate ("overviewColumn") disarms too.
local function OverviewColumnFooter()
    local m_column = nil
    local m_signals = nil
    local m_prompt = nil
    local m_claimId = nil
    local m_claimReason = nil
    local m_takeTurnTooltip = nil

    local portrait = gui.CreateTokenImage(nil, {
        width = 34,
        height = 34,
        halign = "left",
        valign = "center",
        interactable = false,
    })

    local nameLabel = gui.Label {
        classes = { "overviewFooterName" },
        text = "",
    }
    --Field test 7: the squad-captain crown is identity, so it sits beside
    --the name (squad colour preserved), not in the status strip.
    local captainIcon = gui.Panel {
        classes = { "overviewCaptainIcon", "collapsed" },
        bgimage = "panels/hud/crown.png",
        hover = gui.Tooltip("Squad captain"),
    }
    local nameRow = gui.Panel {
        classes = { "overviewFooterNameRow" },
        nameLabel,
        captainIcon,
    }
    --F2-9: role word first and emphasised (overviewFooterRole colours the
    --bold lead via the label's rich text); hover = the role's one-line play
    --pattern (Decision 15). m_roleTooltip is set per column.
    local m_roleTooltip = nil
    local roleLabel = gui.Label {
        classes = { "overviewFooterLine", "overviewFooterRole" },
        text = "",
        hover = function(element)
            if m_roleTooltip ~= nil and m_roleTooltip ~= "" then
                gui.Tooltip(m_roleTooltip)(element)
            end
        end,
    }
    local signalLabel = gui.Label {
        classes = { "overviewFooterLine" },
        text = "",
    }
    --P2-d reach estimate line (single-member columns; mini-rows carry the
    --short form). Hover explains the arithmetic and that it is an estimate.
    local m_reachTooltip = nil
    local reachLabel = gui.Label {
        classes = { "overviewFooterLine", "overviewFooterReach", "collapsed" },
        text = "",
        hover = function(element)
            if m_reachTooltip ~= nil then
                gui.Tooltip(m_reachTooltip)(element)
            end
        end,
    }
    --Field test 18: green "Outside reach of heroes" - shown only when NO
    --unspent hero has this monster within striking range (the parked
    --artillery signal). Hover: relatively safe.
    local safeLabel = gui.Label {
        classes = { "overviewFooterSafe", "collapsed" },
        text = "Outside reach of heroes",
        hover = gui.Tooltip{ text = "Relatively safe; no heroes can target this creature using standard movement", valign = "top" },
    }
    --Field test 39 (Ricky): green "High Stamina" - this creature clears
    --the party's worst-case burst, so there is no rush to use it before
    --the Director's next turn. Green shield = the positive channel.
    local hsRow = gui.Panel {
        classes = { "overviewRiskRow", "collapsed" },
        hover = gui.Tooltip{ text = "This creature is unlikely to die before the start of your next turn", valign = "top" },
        gui.Panel {
            classes = { "overviewRiskIcon", "hs" },
            bgimage = "c86775c1-72d6-4a46-8493-a8b9c341a1ee",
            interactable = false,
        },
        gui.Label {
            classes = { "overviewFooterRisk" },
            text = string.format("<color=%s><b>High Stamina</b></color>", OVERVIEW.GUIDE_COLOR),
            hover = gui.Tooltip{ text = "This creature is unlikely to die before the start of your next turn", valign = "top" },
        },
    }
    --Field test 40 (Ricky): green "Healer" when the kit can regain or
    --grant temporary stamina; the chips carrying those abilities wear the
    --same green shield badge.
    local healerRow = gui.Panel {
        classes = { "overviewRiskRow", "collapsed" },
        hover = gui.Tooltip{ text = "This creature has an ability that can regain and/or grant temporary stamina", valign = "top" },
        gui.Panel {
            classes = { "overviewRiskIcon", "hs" },
            bgimage = "9d51a1b8-ebec-48fd-b90e-e71aa5a72fb5",
            interactable = false,
        },
        gui.Label {
            classes = { "overviewFooterRisk" },
            text = string.format("<color=%s><b>Healer</b></color>", OVERVIEW.GUIDE_COLOR),
            hover = gui.Tooltip{ text = "This creature has an ability that can regain and/or grant temporary stamina", valign = "top" },
        },
    }

    --The Near Death box; collapsed when safe. Hover = one plain sentence.
    --Field test 21/22: a red skull-and-crossbones (Provided By MCDM library)
    --sits beside the headline.
    local m_riskTooltip = nil
    local riskSkull = gui.Panel {
        classes = { "overviewRiskSkull", "collapsed" },
        bgimage = "ebc8b529-f450-4bee-9466-86374c26dc13",
        hover = function(element)
            if m_riskTooltip ~= nil then
                gui.Tooltip(m_riskTooltip)(element)
            end
        end,
    }
    local riskLabel = gui.Label {
        classes = { "overviewFooterRisk", "collapsed" },
        text = "",
        hover = function(element)
            if m_riskTooltip ~= nil then
                gui.Tooltip(m_riskTooltip)(element)
            end
        end,
    }
    local riskRow = gui.Panel {
        classes = { "overviewRiskRow" },
        riskSkull,
        riskLabel,
    }
    --Field test 34 (Ricky): the risk box's bullets are their own pooled
    --rows. A debuff bullet leads with the CONDITION'S GLYPH instead of a
    --"- " (the same glyph its owner's mini-row wears, so the fact prints
    --once and the symbol says who it applies to); plain bullets (Low
    --Stamina, push) keep the "- ". Glyphs hover their own debuff text.
    local m_riskBullets = {}
    for i = 1, 4 do
        local bulletIcon = gui.Panel {
            classes = { "overviewRiskIcon", "bullet", "collapsed" },
            bgimage = "panels/square.png",
            data = { entry = nil },
            hover = function(element)
                local entry = element.data.entry
                if entry ~= nil and entry.hoverText ~= nil and entry.hoverText ~= "" then
                    gui.Tooltip(entry.hoverText)(element)
                end
            end,
        }
        local bulletLabel = gui.Label {
            classes = { "overviewFooterRisk" },
            text = "",
        }
        m_riskBullets[i] = {
            icon = bulletIcon,
            label = bulletLabel,
            row = gui.Panel {
                classes = { "overviewRiskRow", "bullet", "collapsed" },
                bulletIcon,
                bulletLabel,
            },
        }
    end

    --Field test 29 (Ricky): High damage dealer and the area window are
    --their own rows beneath the risk box, each led by the SAME glyph as
    --the chip badge that earned the line (surge / gold trigger "!") - an
    --icon bullet that marries the creature line to the relevant abilities.
    local m_dmgLineTooltip = nil
    local dmgRow = gui.Panel {
        classes = { "overviewRiskRow", "collapsed" },
        hover = function(element)
            if m_dmgLineTooltip ~= nil then
                gui.Tooltip(m_dmgLineTooltip)(element)
            end
        end,
        gui.Panel {
            classes = { "overviewRiskIcon", "surge" },
            bgimage = "game-icons/surge.png",
            interactable = false,
        },
        gui.Label {
            classes = { "overviewFooterRisk" },
            text = string.format("<color=%s><b>High damage dealer</b></color>", g_overviewRisk.red),
            hover = function(element)
                if m_dmgLineTooltip ~= nil then
                    gui.Tooltip(m_dmgLineTooltip)(element)
                end
            end,
        },
    }
    local areaRow = gui.Panel {
        classes = { "overviewRiskRow", "collapsed" },
        hover = gui.Tooltip{ text = "An area ability in this kit could catch several heroes right now", valign = "top" },
        gui.Panel {
            classes = { "overviewRiskIcon", "area" },
            bgimage = "e7d55d80-630d-432d-8d3d-33051478bcd9",
            interactable = false,
        },
        gui.Label {
            classes = { "overviewFooterRisk" },
            text = string.format("<color=%s><b>Heroes vulnerable to area abilities</b></color>", g_overviewRisk.red),
            hover = gui.Tooltip{ text = "An area ability in this kit could catch several heroes right now", valign = "top" },
        },
    }
    --Field test 31 (Ricky, reversing his field-test-29 hold): amber
    --"Likely Target" when the creature carries hero-applied debuffs (mark,
    --judged, a granted edge...) and no red risk box already names them.
    --The debuff glyphs themselves ride the line as its icon bullets;
    --hover = "[conditions] make this creature a likely target".
    local m_likelyTooltip = nil
    local likelyIcons = {}
    for i = 1, 3 do
        --Each glyph answers hover with ITS debuff's own text, exactly like
        --the strip icons did (field test 32); the label and the row's bare
        --ground answer with the explainer.
        likelyIcons[i] = gui.Panel {
            classes = { "overviewRiskIcon", "collapsed" },
            bgimage = "panels/square.png",
            data = { entry = nil },
            hover = function(element)
                local entry = element.data.entry
                if entry ~= nil and entry.hoverText ~= nil and entry.hoverText ~= "" then
                    gui.Tooltip(entry.hoverText)(element)
                end
            end,
        }
    end
    local likelyRow = gui.Panel {
        classes = { "overviewRiskRow", "collapsed" },
        hover = function(element)
            if m_likelyTooltip ~= nil then
                gui.Tooltip(m_likelyTooltip)(element)
            end
        end,
        likelyIcons[1],
        likelyIcons[2],
        likelyIcons[3],
        gui.Label {
            classes = { "overviewFooterRisk", "likely" },
            text = string.format("<color=%s><b>Likely Target</b></color>", g_overviewRisk.amber),
            hover = function(element)
                if m_likelyTooltip ~= nil then
                    gui.Tooltip(m_likelyTooltip)(element)
                end
            end,
        },
    }

    --P2-a: status strip - the token HUD's status icons for a single-member
    --column (>= 16px per X15; threat flags red-ringed, hover = the HUD's own
    --hover text). Pooled icon panels + "+N"; collapsed when empty or when the
    --column has several members (their mini-rows mirror the names instead).
    local statusIcons = {}
    for i = 1, OVERVIEW.STATUS_ICONS do
        statusIcons[i] = gui.Panel {
            classes = { "overviewStatusIcon", "collapsed" },
            bgimage = "panels/square.png",
            data = { entry = nil },
            hover = function(element)
                local entry = element.data.entry
                if entry ~= nil and entry.hoverText ~= nil and entry.hoverText ~= "" then
                    gui.Tooltip(entry.hoverText)(element)
                end
            end,
            setStatus = function(element, entry)
                element.data.entry = entry
                if entry == nil then
                    element:SetClass("collapsed", true)
                    return
                end
                element:SetClass("collapsed", false)
                element.bgimage = entry.icon
                local bgcolor = "white"
                if type(entry.style) == "table" and entry.style.bgcolor ~= nil then
                    bgcolor = entry.style.bgcolor
                end
                element.selfStyle.bgcolor = bgcolor
                element:SetClass("threat", entry.threat == true)
            end,
        }
    end
    local statusMore = gui.Label {
        classes = { "overviewStatusMore", "collapsed" },
        text = "",
    }
    local statusStripChildren = {}
    for _, icon in ipairs(statusIcons) do
        statusStripChildren[#statusStripChildren + 1] = icon
    end
    statusStripChildren[#statusStripChildren + 1] = statusMore
    local statusStrip = gui.Panel {
        classes = { "overviewStatusStrip", "collapsed" },
        children = statusStripChildren,
        setStatuses = function(element, entries)
            if entries == nil or #entries == 0 then
                element:SetClass("collapsed", true)
                for _, icon in ipairs(statusIcons) do
                    icon:FireEvent("setStatus", nil)
                end
                statusMore:SetClass("collapsed", true)
                return
            end
            element:SetClass("collapsed", false)
            for i, icon in ipairs(statusIcons) do
                icon:FireEvent("setStatus", entries[i])
            end
            local overflow = #entries - #statusIcons
            if overflow > 0 then
                statusMore.text = string.format("+%d", overflow)
                statusMore:SetClass("collapsed", false)
            else
                statusMore:SetClass("collapsed", true)
            end
        end,
    }

    --Field test 11: the status glyphs sit DIRECTLY UNDER THE PORTRAIT - the
    --same fact as the risk bullets, on purpose: the image lands faster than
    --the words.
    local header = gui.Panel {
        classes = { "overviewFooterHeader" },
        gui.Panel {
            classes = { "overviewFooterPortraitColumn" },
            portrait,
            statusStrip,
        },
        gui.Panel {
            classes = { "overviewFooterText" },
            nameRow,
            roleLabel,
            signalLabel,
            reachLabel,
            safeLabel,
            hsRow,
            healerRow,
            riskRow,
            m_riskBullets[1].row,
            m_riskBullets[2].row,
            m_riskBullets[3].row,
            m_riskBullets[4].row,
            dmgRow,
            areaRow,
            likelyRow,
        },
    }

    --Instruction line of the owner-selection prompt; collapsed until armed.
    local promptLabel = gui.Label {
        classes = { "overviewFooterPrompt", "collapsed" },
        text = "",
    }

    --Fixed pool of member mini-rows plus the overflow line; created once,
    --collapsed when unused, never re-listed. The signals view uses the first
    --OVERVIEW.FOOTER_ROWS; the owner prompt may use the whole pool.
    local rows = {}
    for i = 1, OVERVIEW.FOOTER_ROW_POOL do
        local rowPortrait = gui.CreateTokenImage(nil, {
            width = 24,
            height = 24,
            halign = "left",
            valign = "center",
            interactable = false,
        })
        --F2-4: two lines - the name alone (ellipsized) and the signals -
        --instead of one long line that overflowed the column border.
        local rowLabel = gui.Label {
            classes = { "overviewFooterRowLabel" },
            text = "",
        }
        local rowSignal = gui.Label {
            classes = { "overviewFooterRowSignal" },
            text = "",
        }
        local rowText
        local rowSkull = gui.Panel {
            classes = { "overviewRiskSkull", "small", "collapsed" },
            bgimage = "ebc8b529-f450-4bee-9466-86374c26dc13",
            hover = gui.Tooltip{ text = "Near Death", valign = "top" },
        }
        --Field test 34: trailing debuff glyphs on the name line - the
        --same symbols as the box's glyph bullets, so the box says the
        --fact once and the row says who it applies to. Hover = the
        --debuff's own text.
        local rowStatusIcons = {}
        for k = 1, 2 do
            rowStatusIcons[k] = gui.Panel {
                classes = { "overviewRowStatusIcon", "collapsed" },
                bgimage = "panels/square.png",
                data = { entry = nil },
                hover = function(element)
                    local entry = element.data.entry
                    if entry ~= nil and entry.hoverText ~= nil and entry.hoverText ~= "" then
                        gui.Tooltip(entry.hoverText)(element)
                    end
                end,
            }
        end
        local rowNameLine = gui.Panel {
            width = "100%",
            height = "auto",
            flow = "horizontal",
            halign = "left",
            rowSkull,
            rowLabel,
            rowStatusIcons[1],
            rowStatusIcons[2],
        }
        rowText = gui.Panel {
            classes = { "overviewFooterRowText" },
            rowNameLine,
            rowSignal,
        }
        local row
        row = gui.Panel {
            classes = { "overviewFooterRow", "collapsed" },
            --Stop the bubble at the row: without this a real click on a
            --mini-row ALSO fired the footer's own locate.
            swallowPress = true,
            data = { member = nil },
            rowPortrait,
            rowText,

            press = function(element)
                local member = element.data.member
                if member == nil then
                    return
                end
                if m_prompt ~= nil then
                    --Owner prompt armed: this row IS the choice.
                    local prompt = m_prompt
                    element:FindParentWithClass("overviewFooter"):FireEvent("armOwnerPrompt", nil)
                    if prompt.choose ~= nil then
                        prompt.choose(member)
                    end
                    return
                end
                OverviewLocate(member.token, member.tokens)
            end,

            --Decision 36: while the prompt is armed, hovering a member pulses
            --that creature on the map so the Director sees who they are about
            --to activate.
            hover = function(element)
                local member = element.data.member
                if m_prompt ~= nil and member ~= nil then
                    for _, tok in ipairs(member.tokens) do
                        if tok ~= nil and tok.valid then
                            dmhub.PulseHighlightToken(tok.charid)
                        end
                    end
                end
            end,

            setMember = function(element, member, inCombat)
                element.data.member = member
                if member == nil then
                    element:SetClass("collapsed", true)
                    element:SetClass("promptOption", false)
                    rowSkull:SetClass("collapsed", true)
                    rowLabel:SetClass("withSkull", false)
                    for _, iconPanel in ipairs(rowStatusIcons) do
                        iconPanel.data.entry = nil
                        iconPanel:SetClass("collapsed", true)
                    end
                    return
                end
                --The member list is snapshotted into m_signals when the column
                --is populated, and LayoutRows re-runs from that cache on every
                --menu open/close (DisarmOverviewPrompts fans out to parked
                --columns too). A member's token can be gone by then (a killed
                --minion cleaned up), and the engine's portraitFrame getter NREs
                --on such a token, so drop the row instead of updating it.
                if member.token == nil or not member.token.valid then
                    element:SetClass("collapsed", true)
                    element:SetClass("promptOption", false)
                    return
                end
                element:SetClass("collapsed", false)
                element:SetClass("promptOption", m_prompt ~= nil)
                local ok = pcall(function()
                    rowPortrait:FireEventTree("token", member.token)
                end)
                if not ok then
                    element:SetClass("collapsed", true)
                    element:SetClass("promptOption", false)
                    return
                end
                --Field test 33 (Ricky): when the row text cannot fit
                --("Goblin Spinecleaver Squad 1" ellipsized the squad
                --NUMBER - the important bit), drop the monster-band
                --prefix from the name (the bestiary group: "Goblin ",
                --"Demon ", "War Dog "...). Solo monsters keep it - the
                --band usually IS the name there (Arrix).
                local text = member.name
                local suffix = ""
                if #member.tokens > 1 then
                    suffix = string.format(" (%d)", #member.tokens)
                end
                if #text + #suffix > OVERVIEW.ROW_NAME_CHARS then
                    pcall(function()
                        local props = member.token.properties
                        local org = string.lower(props:Organization() or "")
                        if org ~= "solo" then
                            local group = props:MonsterGroup()
                            local band = group ~= nil and group.name or nil
                            if band ~= nil and #band > 0 then
                                local lowered = string.lower(text)
                                --try the band as-is, then singular if the
                                --group name is plural ("Goblins" group vs
                                --"Goblin Warrior" statblock)
                                for _, candidate in ipairs({ string.lower(band), (string.lower(band):gsub("s$", "")) }) do
                                    local prefix = candidate .. " "
                                    if #candidate > 0 and string.sub(lowered, 1, #prefix) == prefix then
                                        text = string.sub(text, #prefix + 1)
                                        break
                                    end
                                end
                            end
                        end
                    end)
                end
                rowLabel.text = text .. suffix
                local signal = OverviewSignalText(member, inCombat)
                local reach = OverviewReachText(member.reach, true)
                if reach ~= nil then
                    if signal == "" then
                        signal = reach
                    else
                        signal = signal .. " - " .. reach
                    end
                end
                --Field test 21/22: the row wears the skull inline before the
                --name (mirrors the headline) instead of a text tag.
                local rowRed = member.risk ~= nil and member.risk.squishy ~= true
                rowSkull:SetClass("collapsed", not rowRed)
                rowLabel:SetClass("withSkull", rowRed)
                --Field test 34: this member's debuff glyphs trail the
                --name; the label yields their width so the ellipsis and
                --the glyphs never collide.
                local rowThreats = {}
                for _, status in ipairs(member.statuses or {}) do
                    if status.threat then
                        rowThreats[#rowThreats + 1] = status
                    end
                end
                for k, iconPanel in ipairs(rowStatusIcons) do
                    local entry = rowThreats[k]
                    iconPanel.data.entry = entry
                    if entry ~= nil then
                        iconPanel.bgimage = entry.icon
                        local bgcolor = "white"
                        if type(entry.style) == "table" and entry.style.bgcolor ~= nil then
                            bgcolor = entry.style.bgcolor
                        end
                        iconPanel.selfStyle.bgcolor = bgcolor
                        iconPanel:SetClass("collapsed", false)
                    else
                        iconPanel:SetClass("collapsed", true)
                    end
                end
                local shownGlyphs = math.min(#rowThreats, #rowStatusIcons)
                local reserve = 0
                if rowRed then
                    reserve = reserve + 16
                end
                reserve = reserve + shownGlyphs * 16
                if reserve > 0 then
                    rowLabel.selfStyle.width = string.format("100%%-%d", reserve)
                else
                    rowLabel.selfStyle.width = "100%"
                end
                rowSignal.text = signal
                rowSignal:SetClass("collapsed", signal == "")
            end,
        }
        rows[i] = row
    end

    --Field test 35 (Ricky): "+N more" is a CONTROL, not a caption - press
    --to show every member (each row press already locates its token on
    --the map), press again to fold back to the first three. Expansion
    --resets when the footer binds a different column. LayoutRows is
    --forward-declared because this press handler needs it.
    local m_rowsExpanded = false
    local m_rowsColumnKey = nil
    local LayoutRows
    local moreLabel = gui.Label {
        classes = { "overviewFooterMore", "collapsed" },
        text = "",
        swallowPress = true,
        hover = function(element)
            local text = "Show every member"
            if m_rowsExpanded then
                text = "Show fewer"
            end
            gui.Tooltip{ text = text, valign = "top" }(element)
        end,
        press = function(element)
            m_rowsExpanded = not m_rowsExpanded
            LayoutRows()
        end,
    }

    --"Take <Creature>'s turn" and its inline reason when disabled.
    local takeTurnButton = gui.Label {
        classes = { "overviewTakeTurn", "disabled" },
        swallowPress = true,
        text = "Take turn",

        hover = function(element)
            if m_takeTurnTooltip ~= nil then
                gui.Tooltip(m_takeTurnTooltip)(element)
            end
        end,

        press = function(element)
            if m_column == nil or m_signals == nil then
                return
            end
            local footer = element:FindParentWithClass("overviewFooter")
            if m_prompt ~= nil then
                --Second press while the prompt is up backs out of it.
                footer:FireEvent("armOwnerPrompt", nil)
                return
            end
            if element:HasClass("disabled") or m_claimId == nil then
                return
            end
            audio.FireSoundEvent("Mouse.Click")

            local candidates = OverviewFreshCandidates(m_signals)
            if #candidates > 1 then
                --Several distinct initiative entries share this column
                --(two Goblin Warriors, Sneaky/Dizzy): the Director picks the
                --member whose turn is taken (Decisions 32/36).
                footer:FireEvent("armOwnerPrompt", {
                    members = candidates,
                    ability = nil,
                    choose = function(member)
                        if OverviewClaimTurn(member.initiativeid) then
                            local menu = footer:FindParentWithClass("actionMenu")
                            if menu ~= nil then
                                menu:FireEvent("refreshOverview")
                            end
                        end
                    end,
                })
                return
            end

            --One actor (single monster or a whole minion squad, which shares
            --one initiative id): take the turn now.
            if OverviewClaimTurn(m_claimId) then
                --Confirmation: the column repopulates from the live queue, so
                --the button now reads "Turn taken - acting now" and the
                --signals line flips to acted.
                local menu = footer:FindParentWithClass("actionMenu")
                if menu ~= nil then
                    menu:FireEvent("refreshOverview")
                end
            end
        end,
    }
    local reasonLabel = gui.Label {
        classes = { "overviewTakeTurnReason", "collapsed" },
        text = "",
    }

    --F2-8: dismiss this statblock from the overview - drops the column AND
    --deselects its tokens on the map (the selection poll then repopulates
    --the open menu; with one token left the strip falls back to the classic
    --single-creature bar). A plain panel on purpose, not gui.Button{kind =
    --"closeButton"}: that kind binds Escape, which must keep closing the
    --menu. Floating at the footer's top-right so it never shifts the rows.
    local dismissButton = gui.Panel {
        classes = { "overviewDismiss" },
        swallowPress = true,
        bgimage = "ui-icons/close.png",
        floating = true,
        halign = "right",
        valign = "top",
        hover = gui.Tooltip("Remove from the overview (deselects on the map)"),
        press = function(element)
            if m_column == nil then
                return
            end
            local remove = {}
            for _, tok in ipairs(m_column.tokens or {}) do
                if tok ~= nil and tok.valid then
                    remove[tok.charid] = true
                end
            end
            local remaining = {}
            for _, tok in ipairs(dmhub.selectedTokens or {}) do
                if tok ~= nil and tok.valid and not remove[tok.charid] then
                    remaining[#remaining + 1] = tok
                end
            end
            audio.FireSoundEvent("Mouse.Click")
            dmhub.selectedTokens = remaining
        end,
    }

    local children = { header, promptLabel, dismissButton }
    for _, row in ipairs(rows) do
        children[#children + 1] = row
    end
    children[#children + 1] = moreLabel
    children[#children + 1] = takeTurnButton
    children[#children + 1] = reasonLabel

    --Lay the mini-rows out for the current mode: the signals view (first
    --OVERVIEW.FOOTER_ROWS members, "+N more") or the armed owner prompt
    --(fresh candidates only, whole pool).
    LayoutRows = function()
        if m_signals == nil then
            for _, row in ipairs(rows) do
                row:FireEvent("setMember", nil)
            end
            moreLabel:SetClass("collapsed", true)
            return
        end

        local list = nil
        local cap = OVERVIEW.FOOTER_ROWS
        if m_rowsExpanded then
            cap = #rows
        end
        if m_prompt ~= nil then
            list = m_prompt.members
            cap = #rows
        elseif #m_signals.members > 1 then
            list = m_signals.members
            --Field test 33 (Ricky): a member carrying a note (the
            --near-death skull) sorts to the top so it is never hidden
            --behind "+N more" - he wants to SEE which one is dying.
            --Stable for everyone else; the prompt view keeps its own
            --fresh-candidate order.
            local flagged, plain = {}, {}
            for _, member in ipairs(list) do
                if member.risk ~= nil and member.risk.squishy ~= true then
                    flagged[#flagged + 1] = member
                else
                    plain[#plain + 1] = member
                end
            end
            if #flagged > 0 then
                list = {}
                for _, member in ipairs(flagged) do
                    list[#list + 1] = member
                end
                for _, member in ipairs(plain) do
                    list[#list + 1] = member
                end
            end
        end

        if list == nil then
            for _, row in ipairs(rows) do
                row:FireEvent("setMember", nil)
            end
            moreLabel:SetClass("collapsed", true)
            return
        end

        for i, row in ipairs(rows) do
            if i <= cap then
                row:FireEvent("setMember", list[i], m_signals.inCombat)
            else
                row:FireEvent("setMember", nil)
            end
        end
        local overflow = #list - cap
        if overflow > 0 then
            moreLabel.text = string.format("+%d more", overflow)
            moreLabel:SetClass("collapsed", false)
        elseif m_prompt == nil and m_rowsExpanded and #list > OVERVIEW.FOOTER_ROWS then
            --Expanded and everything fits: the same control folds it back.
            moreLabel.text = "Show fewer"
            moreLabel:SetClass("collapsed", false)
        else
            moreLabel:SetClass("collapsed", true)
        end
    end

    --Recompute the take-turn button from the live queue.
    local function LayoutTakeTurn()
        if m_column == nil or m_signals == nil then
            takeTurnButton:SetClass("collapsed", true)
            reasonLabel:SetClass("collapsed", true)
            m_claimId = nil
            return
        end
        --The entry the button acts on: the one still-fresh member's entry
        --when exactly one remains (which need not be the representative's -
        --the representative can be the member acting NOW), the
        --representative's when none is fresh (so the gate reports WHY), or -
        --when several members are still fresh - the press arms the owner
        --prompt and the button is enabled if ANY of them may claim.
        local candidates = OverviewFreshCandidates(m_signals)
        local ok, reason, settled
        if #candidates > 1 then
            ok = false
            settled = true
            for _, member in ipairs(candidates) do
                local memberOk, memberReason, memberSettled = OverviewClaimGate(member.initiativeid)
                if memberOk then
                    ok = true
                    reason = nil
                    settled = false
                    break
                end
                reason = reason or memberReason
                settled = settled and memberSettled
            end
            m_claimId = candidates[1].initiativeid
        elseif #candidates == 1 then
            m_claimId = candidates[1].initiativeid
            ok, reason, settled = OverviewClaimGate(m_claimId)
        else
            m_claimId = nil
            pcall(function() m_claimId = InitiativeQueue.GetInitiativeId(m_column.token) end)
            ok, reason, settled = OverviewClaimGate(m_claimId)
        end

        --F3-2: once the turn is taken / the creature has acted (or nothing is
        --running), taking the turn is not an option any more - the button is
        --noise, not information. The footer signal line carries the state
        --("acting now" / "acted"); hide the button and its reason outright.
        if not ok and settled then
            takeTurnButton:SetClass("collapsed", true)
            reasonLabel:SetClass("collapsed", true)
            m_claimReason = reason
            m_takeTurnTooltip = nil
            return
        end
        takeTurnButton:SetClass("collapsed", false)

        --F2-3: do the column's members all share ONE initiative entry? Count
        --over EVERY member token, not just the representatives - in A5 a
        --squad's tokens can carry different initiativeGrouping ids.
        local sharedEntry = false
        if #m_signals.members > 1 then
            local distinct = {}
            local count = 0
            for _, member in ipairs(m_signals.members) do
                for _, tok in ipairs(member.tokens) do
                    local initiativeid = nil
                    pcall(function() initiativeid = InitiativeQueue.GetInitiativeId(tok) end)
                    if initiativeid ~= nil and not distinct[initiativeid] then
                        distinct[initiativeid] = true
                        count = count + 1
                    end
                end
            end
            sharedEntry = count == 1
        end

        local short, full = OverviewTakeTurnText(m_column, #m_signals.members, sharedEntry)
        takeTurnButton.text = short
        takeTurnButton:SetClass("disabled", not ok)
        m_claimReason = reason
        if ok then
            m_takeTurnTooltip = full
            reasonLabel:SetClass("collapsed", true)
        else
            m_takeTurnTooltip = string.format("%s: %s", full, reason or "unavailable")
            reasonLabel.text = reason or ""
            reasonLabel:SetClass("collapsed", reason == nil)
        end
    end

    local resultPanel
    resultPanel = gui.Panel {
        classes = { "overviewFooter", "collapsed" },
        children = children,
        --Real presses bubble to ancestors (see the lens tab note); the
        --footer is the last stop before the drawer toggle.
        swallowPress = true,

        press = function(element)
            if m_column == nil or m_signals == nil then
                return
            end
            local pulse = {}
            for _, member in ipairs(m_signals.members) do
                for _, tok in ipairs(member.tokens) do
                    pulse[#pulse + 1] = tok
                end
            end
            OverviewLocate(m_column.token, pulse)
        end,

        --Arm (prompt ~= nil) or disarm (nil) the owner-selection prompt.
        armOwnerPrompt = function(element, prompt)
            if prompt ~= nil and (m_column == nil or m_signals == nil or prompt.members == nil or #prompt.members == 0) then
                prompt = nil
            end
            m_prompt = prompt
            if prompt == nil then
                promptLabel:SetClass("collapsed", true)
                takeTurnButton:SetClass("collapsed", m_column == nil)
                LayoutRows()
                if m_column ~= nil then
                    LayoutTakeTurn()
                end
                return
            end

            --The prompt is dropped above whenever there is no column.
            ---@cast m_column -nil
            local name = m_column.name or "creature"
            if prompt.ability ~= nil then
                promptLabel.text = string.format("Choose which %s uses %s", name, prompt.ability.name)
            else
                promptLabel.text = string.format("Choose which %s takes the turn", name)
            end
            promptLabel:SetClass("collapsed", false)
            takeTurnButton.text = "Cancel"
            takeTurnButton:SetClass("collapsed", false)
            takeTurnButton:SetClass("disabled", false)
            m_takeTurnTooltip = "Back out without choosing"
            reasonLabel:SetClass("collapsed", true)
            LayoutRows()

            --Show every candidate on the map at once.
            for _, member in ipairs(prompt.members) do
                for _, tok in ipairs(member.tokens) do
                    if tok ~= nil and tok.valid then
                        dmhub.PulseHighlightToken(tok.charid)
                    end
                end
            end
        end,

        overviewColumn = function(element, column, signals)
            m_column = column
            m_signals = signals
            m_prompt = nil
            promptLabel:SetClass("collapsed", true)
            --Pooled footer: fold the member list back down when this
            --panel starts showing a DIFFERENT column.
            local columnKey = column ~= nil and (column.name or column.label) or nil
            if columnKey ~= m_rowsColumnKey then
                m_rowsColumnKey = columnKey
                m_rowsExpanded = false
            end
            if column == nil or signals == nil or column.token == nil or not column.token.valid then
                element:SetClass("collapsed", true)
                LayoutRows()
                LayoutTakeTurn()
                return
            end
            element:SetClass("collapsed", false)

            pcall(function()
                portrait:FireEventTree("token", column.token)
            end)
            nameLabel.text = column.label or column.name or ""
            --Crown when the column's single actor is a squad captain (a
            --multi-member statblock column has no single identity to crown).
            local captain = nil
            if #signals.members == 1 and signals.members[1] ~= nil then
                captain = signals.members[1].captain
            end
            if captain ~= nil then
                local bgcolor = "white"
                if type(captain.style) == "table" and captain.style.bgcolor ~= nil then
                    bgcolor = captain.style.bgcolor
                end
                captainIcon.selfStyle.bgcolor = bgcolor
                captainIcon:SetClass("collapsed", false)
            else
                captainIcon:SetClass("collapsed", true)
            end

            local roleInfo = OverviewRoleInfo(column.token)
            roleLabel.text = roleInfo and roleInfo.line or ""
            roleLabel:SetClass("collapsed", roleInfo == nil)
            m_roleTooltip = nil
            if roleInfo ~= nil and roleInfo.prose ~= "" then
                m_roleTooltip = string.format("%s\n%s", roleInfo.plain, roleInfo.prose)
            end

            local members = signals.members
            local text = ""
            if #members <= 1 then
                --Single actor: its own signals on the header line.
                local member = members[1]
                if member ~= nil then
                    text = OverviewSignalText(member, signals.inCombat)
                end
            elseif signals.inCombat and signals.actedCount > 0 then
                --Several actors: the header only speaks up once some of
                --them HAVE acted (field test 4: not-yet-acted is the silent
                --default); one mini-row per actor below (LayoutRows).
                if signals.actedCount == #members then
                    text = string.format("<color=%s>Turn already taken</color>", OVERVIEW_ACTED_COLOR)
                else
                    text = string.format("<color=%s>%d of %d already acted</color>", OVERVIEW_ACTED_COLOR, signals.actedCount, #members)
                end
            end
            signalLabel.text = text
            signalLabel:SetClass("collapsed", text == "")

            --P2-a: status strip for a single actor; mini-rows carry the
            --names when there are several. Field test 32 (Ricky): when the
            --Likely Target row shows the threat glyphs, the strip drops
            --them (they sat side by side, duplicated) and keeps only the
            --other statuses; with a red risk box instead (no Likely row)
            --the strip still shows every status, threats red-ringed
            --(field test 11's twin-channel pairing with the bullets).
            --Contents set below, after the risk/likely computation.
            if #members ~= 1 then
                statusStrip:FireEvent("setStatuses", nil)
            end

            --P2-e: risk line for a single actor; a multi-member column
            --shows the WORST member's line (its rows carry short tags).
            local risk = nil
            local allSafe = #members > 0
            local allHighStamina = #members > 0
            for _, member in ipairs(members) do
                --A real Near Death outranks the standing minion Squishy
                --(a two-squad column shows the worst member's line).
                if member.risk ~= nil then
                    if risk == nil or (risk.squishy == true and member.risk.squishy ~= true) then
                        risk = member.risk
                    end
                end
                if member.safe ~= true then
                    allSafe = false
                end
                if member.highStamina ~= true then
                    allHighStamina = false
                end
            end
            safeLabel:SetClass("collapsed", not (allSafe and signals.inCombat))
            hsRow:SetClass("collapsed", not (allHighStamina and signals.inCombat))
            healerRow:SetClass("collapsed", column.healer ~= true)
            m_riskTooltip = risk and risk.tooltip or nil
            local headline = risk and risk.headline or nil
            riskLabel.text = headline ~= nil and string.format("<color=%s><b>%s</b></color>", g_overviewRisk.red, headline) or ""
            riskLabel:SetClass("collapsed", headline == nil)
            riskRow:SetClass("collapsed", headline == nil)
            riskSkull:SetClass("collapsed", risk == nil or risk.level ~= "red")
            --Field test 34: the box's bullets are the UNION over every
            --member's risk bullets (deduped by text) - one member's mark
            --and another's Low Stamina both print, once each, and the
            --debuff glyphs bind each fact to the rows that wear the same
            --symbol. Plain bullets render "- text"; glyph bullets render
            --[glyph] text.
            local bullets = {}
            if risk ~= nil then
                local seenBullet = {}
                for _, member in ipairs(members) do
                    if member.risk ~= nil then
                        for _, bullet in ipairs(member.risk.bullets or {}) do
                            if not seenBullet[bullet.text] then
                                seenBullet[bullet.text] = true
                                bullets[#bullets + 1] = bullet
                            end
                        end
                    end
                end
            end
            for i, entry in ipairs(m_riskBullets) do
                local bullet = bullets[i]
                if bullet == nil then
                    entry.row:SetClass("collapsed", true)
                    entry.icon.data.entry = nil
                else
                    entry.row:SetClass("collapsed", false)
                    entry.icon.data.entry = bullet
                    if bullet.icon ~= nil then
                        entry.icon.bgimage = bullet.icon
                        entry.icon.selfStyle.bgcolor = bullet.bgcolor or "white"
                        entry.icon:SetClass("collapsed", false)
                        entry.label.text = bullet.text
                    else
                        entry.icon:SetClass("collapsed", true)
                        entry.label.text = "- " .. bullet.text
                    end
                end
            end
            --Field test 29: "High damage dealer" (red - field test 27:
            --gold did not stand out enough) and the area-window line are
            --their own icon-bulleted rows beneath the risk box; together
            --they are the "use this monster now" cue Ricky described.
            m_dmgLineTooltip = nil
            if column.highDamage then
                if risk == nil then
                    m_dmgLineTooltip = "Highest damage of all selected monsters"
                else
                    m_dmgLineTooltip = "Highest damage of selected monsters near death"
                end
            end
            dmgRow:SetClass("collapsed", not column.highDamage)
            areaRow:SetClass("collapsed", not column.areaWindow)

            --Field test 31: amber Likely Target for a single actor with
            --hero-applied debuffs, unless a red risk box already names
            --them in its bullets (Near Death / Squishy). The glyphs are
            --the same status icons as the strip under the portrait.
            local likely = nil
            if #members == 1 and risk == nil then
                local flags = {}
                for _, entry in ipairs(members[1].statuses or {}) do
                    if entry.threat then
                        flags[#flags + 1] = entry
                    end
                end
                if #flags > 0 then
                    likely = flags
                end
            end
            m_likelyTooltip = nil
            for i, icon in ipairs(likelyIcons) do
                local entry = likely ~= nil and likely[i] or nil
                icon.data.entry = entry
                if entry ~= nil then
                    icon.bgimage = entry.icon
                    local bgcolor = "white"
                    if type(entry.style) == "table" and entry.style.bgcolor ~= nil then
                        bgcolor = entry.style.bgcolor
                    end
                    icon.selfStyle.bgcolor = bgcolor
                    icon:SetClass("collapsed", false)
                else
                    icon:SetClass("collapsed", true)
                end
            end
            if likely ~= nil then
                local names = {}
                for _, entry in ipairs(likely) do
                    names[#names + 1] = entry.name or "A condition"
                end
                local joined = names[1]
                if #names == 2 then
                    joined = names[1] .. " and " .. names[2]
                elseif #names > 2 then
                    joined = table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]
                end
                local verb = "make"
                if #names == 1 then
                    verb = "makes"
                end
                m_likelyTooltip = string.format("%s %s this creature a likely target", joined, verb)
            end
            likelyRow:SetClass("collapsed", likely == nil)

            --Field test 32: the strip's contents, now that we know whether
            --the Likely Target row is carrying the threat glyphs.
            if #members == 1 then
                local entries = members[1].statuses
                if likely ~= nil then
                    local filtered = {}
                    for _, entry in ipairs(entries or {}) do
                        if not entry.threat then
                            filtered[#filtered + 1] = entry
                        end
                    end
                    entries = filtered
                end
                statusStrip:FireEvent("setStatuses", entries)
            end

            --P2-d: reach line for a single actor (rows carry it otherwise).
            local reachText = nil
            m_reachTooltip = nil
            if #members == 1 and members[1].reach ~= nil then
                local reach = members[1].reach
                --Field test 38 (Ricky): no formula in the hover - the
                --"standard movement" qualifier carries the uncertainty.
                reachText = OverviewReachText(reach)
                m_reachTooltip = "Not within range of any enemies using standard movement"
            end
            reachLabel.text = reachText or ""
            reachLabel:SetClass("collapsed", reachText == nil)

            LayoutRows()
            LayoutTakeTurn()
        end,
    }

    return resultPanel
end

local function ActionSubMenu(args)
    --The column's foot: the ordinary text heading (every legacy menu) and,
    --for a director-overview column, the identity/signals footer bar (slice
    --(d)) which takes the heading's place. Both are pooled for the life of
    --the column and sit below the chip columns.
    local m_heading = gui.Label {
        classes = { "submenuHeading" },
        abilities = function(element, abilities, grouping)
            if grouping == "Triggers" then
                grouping = "Manual Use Triggers"
            end
            element.text = grouping
        end,
    }
    local m_footer = OverviewColumnFooter()

    --Pooled chips (AbilityHeading, created on demand, never destroyed) and
    --the pooled hairline an overview column shows between its main actions
    --and its maneuvers. m_children is REBUILT from these on every populate
    --(chips, divider at its slot) - see "abilities" below.
    local m_chips = {}
    local m_divider = gui.Panel {
        classes = { "overviewActionDivider", "collapsed" },
        interactable = false,
    }

    local m_children = { m_divider }

    --Chips sit in columns of up to COLUMN_MAX_CHIPS, each with its own
    --background. Extra columns get their own chips, because moving a chip to
    --another panel destroys it. The heading below spans every column.
    local COLUMN_MAX_CHIPS = 8
    local m_firstColumn = gui.Panel {
        classes = { "abilitySubMenuColumn" },
        children = m_children,
    }
    local m_columnsRow = gui.Panel {
        classes = { "abilitySubMenuColumns" },
        children = { m_firstColumn },
    }

    --Extra columns, created on demand and never destroyed: { panel, chips }.
    local m_extraColumns = {}

    local function GetExtraColumn(index)
        local column = m_extraColumns[index]
        if column == nil then
            column = { chips = {} }
            column.panel = gui.Panel {
                classes = { "abilitySubMenuColumn", "framed", "extraColumn" },
                blurBackground = true,
                children = column.chips,
            }
            m_extraColumns[index] = column
            local rowChildren = { m_firstColumn }
            for _, extra in ipairs(m_extraColumns) do
                rowChildren[#rowChildren + 1] = extra.panel
            end
            m_columnsRow.children = rowChildren
        end
        return column
    end

    local function HideExtraColumns()
        for _, column in ipairs(m_extraColumns) do
            column.panel:SetClass("collapsed", true)
        end
    end

    --Shows abilities[first..last] in extra column `index`. Extra columns only
    --ever show ordinary menus, so their chips never need the overview setup
    --(caster, lens marks, badges).
    local function FillExtraColumn(index, abilities, first, last)
        local column = GetExtraColumn(index)
        column.panel:SetClass("collapsed", false)
        local count = last - first + 1
        for k = 1, count do
            if column.chips[k] == nil then
                column.chips[k] = AbilityHeading()
                column.panel.children = column.chips
            end
            column.chips[k]:FireEventTree("ability", abilities[first + k - 1])
            column.chips[k]:SetClass("collapsed", false)
        end
        for k = count + 1, #column.chips do
            column.chips[k]:SetClass("collapsed", true)
        end
    end

    local resultPanel

    --Optional owner override for every chip in this column (director
    --multi-monster overview: one column per statblock, chips cast for that
    --statblock's representative token). nil = the bar's bound token, exactly
    --as before. Set via the "setCasterToken" event BEFORE "abilities", since
    --the chips compute suppression/cost from their caster when populated.
    --m_column is the overview column record ({tokens, token, name, label})
    --passed alongside; nil for every ordinary menu, which keeps the plain
    --heading and no footer/greying.
    local m_casterToken = nil
    local m_column = nil

    --Slice (e): preview-on-click for an overview chip. Installed on every
    --chip of an overview column (nil for ordinary menus, whose press path is
    --byte-for-byte the old one). Called from AbilityHeading's press with the
    --ability, the chip's caster and a commit(casterToken) continuation that
    --runs the ordinary push-caster + beginCasting tail. Returns true when it
    --took over the press.
    --
    --  * Always LOCATE the owner first (CenterOnToken + pulse; never
    --    FocusToken, selection untouched) so the Director sees who is about
    --    to act; the targeting overlay beginCasting draws is the reach
    --    preview for now.
    --  * If several DISTINCT initiative entries in this column are still
    --    fresh (two Goblin Warriors, Sneaky/Dizzy), arm the footer's owner
    --    prompt with the ability remembered: pressing a member re-points the
    --    column at that member and commits the cast for it. Nothing is
    --    claimed here; the claim happens at target confirm if legal
    --    (g_overviewCastPending / OverviewClaimBeforeCast).
    --  * One member (or a minion squad, one initiative id) commits at once.
    local function OverviewChipPress(ability, casterToken, commit)
        if m_column == nil or m_casterToken == nil then
            return false
        end
        local signals = OverviewColumnSignals(m_column)
        local candidates = OverviewFreshCandidates(signals)
        print("OVERVIEW:: chip press", ability and ability.name, "candidates", #candidates)
        if #candidates > 1 then
            m_footer:FireEvent("armOwnerPrompt", {
                members = candidates,
                ability = ability,
                choose = function(member)
                    if member == nil or member.token == nil or not member.token.valid then
                        return
                    end
                    m_column.token = member.token
                    m_casterToken = member.token
                    OverviewLocate(member.token, member.tokens)
                    commit(member.token, OverviewMemberAbility(member.token, ability))
                end,
            })
            return true
        end

        --One (or no) fresh entry: cast for the chip's own caster - the
        --representative, which BuildOverviewColumns already points at the
        --first fresh member - unless the queue moved on since the menu was
        --populated, in which case follow the fresh member.
        local owner = casterToken
        local memberAbility = ability
        local fresh = candidates[1]
        if fresh ~= nil and fresh.token ~= nil and fresh.token.valid and (owner == nil or fresh.token.charid ~= owner.charid) then
            owner = fresh.token
            memberAbility = OverviewMemberAbility(owner, ability)
        end
        if owner ~= nil and owner.valid then
            OverviewLocate(owner, { owner })
        end
        commit(owner, memberAbility)
        return true
    end

    resultPanel = gui.Panel {

        vpad = -4,

        --Columns are built in Lua (see "abilities"), so the engine's wrap
        --from the abilitySubMenu style must stay off.
        wrap = false,

        children = { m_columnsRow, m_heading, m_footer },
        classes = { "abilitySubMenu", "chipColumns" },
        blurBackground = true,
        data = { lensMatchCount = 0 },

        setCasterToken = function(element, casterToken, column)
            m_casterToken = casterToken
            m_column = column
        end,

        --Forwarded to the footer (slice (e) owner prompt); no-op for ordinary
        --menus, whose footer is collapsed and has no column.
        armOwnerPrompt = function(element, prompt)
            m_footer:FireEvent("armOwnerPrompt", prompt)
        end,

        abilities = function(element, abilities)
            HideExtraColumns()

            if abilities == nil or #abilities == 0 then
                element:SetClass("collapsed", true)
                --A pooled overview column parked with no kit drops its
                --footer state too (disarms any prompt).
                if m_column == nil then
                    m_footer:FireEvent("overviewColumn", nil, nil)
                end
                element:HaltEventPropagation()
                return
            end

            element:SetClass("collapsed", false)

            local overview = m_column ~= nil and m_casterToken ~= nil

            --P2-c1: per-ability facets and the active lens (overview only).
            local lens = "all"
            local facetsByAbility = {}
            local lensMatchCount = 0
            if overview then
                lens = g_overviewLens
                for _, ability in ipairs(abilities) do
                    local facets = OverviewAbilityFacets(ability)
                    facetsByAbility[ability] = facets
                    if OverviewAbilityMatchesLens(facets, lens) then
                        lensMatchCount = lensMatchCount + 1
                    end
                end
            end

            if overview then
                --Overview column (field test 2): main actions ABOVE, then
                --maneuvers / free actions BELOW a hairline; within a group,
                --the "All" lens puts signature first, then cost, then name
                --("Monarch = one above + one below, Warrior = two above"
                --reads structurally across columns); an active lens sorts by
                --its natural key instead (Decision 21 / 49), keeping the
                --action-economy partition.
                table.sort(abilities, function(a, b)
                    local groupA = OverviewActionType(a)
                    local groupB = OverviewActionType(b)
                    if groupA ~= groupB then
                        return groupA < groupB
                    end
                    if lens ~= "all" then
                        return OverviewLensLess(lens, a, facetsByAbility[a], b, facetsByAbility[b])
                    end
                    local sigA = a.categorization == "Signature Ability"
                    local sigB = b.categorization == "Signature Ability"
                    if sigA ~= sigB then
                        return sigA
                    end
                    local costA = GetHeroicResourceOrMaliceCost(a) or 0
                    local costB = GetHeroicResourceOrMaliceCost(b) or 0
                    if costA ~= costB then
                        return costA < costB
                    end
                    return a.name < b.name
                end)
            elseif abilities[1].categorization == "Malice" then
                table.sort(abilities, function(a, b)
                    return (GetHeroicResourceOrMaliceCost(a) or 0) < (GetHeroicResourceOrMaliceCost(b) or 0)
                end)
            elseif abilities[1].categorization == "Villain Action" then
                table.sort(abilities, function(a,b) return a:try_get("villainAction","") < b:try_get("villainAction","") end)
            else
                table.sort(abilities, function(a, b)
                    local costA = GetHeroicResourceOrMaliceCost(a) or 0
                    local costB = GetHeroicResourceOrMaliceCost(b) or 0
                    if costA ~= costB then
                        return costA < costB
                    end
                    return a.name < b.name
                end)
            end

            --An overview column is never split; an ordinary menu puts its
            --first COLUMN_MAX_CHIPS chips here and the rest in extra columns.
            local firstCount = #abilities
            if not overview then
                firstCount = math.min(#abilities, COLUMN_MAX_CHIPS)
            end

            for i = 1, firstCount do
                m_chips[i] = m_chips[i] or AbilityHeading()
                --Re-point the pooled chip at this column's owner (nil restores
                --the g_token default) before it computes cost/suppression.
                --The overview press hook rides along (nil for ordinary menus).
                local pressHook = nil
                if overview then
                    pressHook = OverviewChipPress
                end
                m_chips[i]:FireEvent("setCasterToken", m_casterToken, pressHook)
                m_chips[i]:FireEventTree("ability", abilities[i])
                m_chips[i]:SetClass("collapsed", false)
                --P2-c1 lens channel (X3): matching chips get a left tick,
                --non-matching chips dim to .45 but stay (kit context). Both
                --cleared for the "All" lens and for ordinary menus.
                local onLens = false
                local offLens = false
                if overview and lens ~= "all" then
                    onLens = OverviewAbilityMatchesLens(facetsByAbility[abilities[i]], lens)
                    offLens = not onLens
                end
                m_chips[i]:SetClass("onLens", onLens)
                m_chips[i]:SetClass("offLens", offLens)
                --Field test 10: red surge DMG badge on (1) the highest-damage
                --ability displayed and (2) the highest among creatures at red
                --death risk (ties share it). Overview monsters only, and only
                --under the All / Damage lenses.
                local dmgBadge = false
                local dmgTooltip = nil
                local areaTooltip = nil
                local multiBadge, multiDamaging, summonBadge = false, false, false
                local healBadge = false
                if overview then
                    local facets = facetsByAbility[abilities[i]]
                    if facets ~= nil then
                        if (lens == "all" or lens == "damage") and m_column ~= nil and facets.damageValue > 0 then
                            if m_column.dmgMax ~= nil and facets.damageValue >= m_column.dmgMax then
                                dmgBadge = true
                                dmgTooltip = "Highest damage of all selected monsters"
                            elseif m_column.dmgRedMax ~= nil and facets.damageValue >= m_column.dmgRedMax then
                                dmgBadge = true
                                dmgTooltip = "Highest damage of selected monsters near death"
                            end
                        end
                        --Field test 13: multi-target and summon markers ride
                        --every lens, but never on a dimmed (off-lens) chip.
                        --A summon IS a multi-ish ability; the green badge
                        --wins so Get in Here! does not wear both.
                        if not offLens then
                            summonBadge = facets.summon == true
                            multiBadge = (not summonBadge) and facets.multiTarget == true
                            multiDamaging = facets.damage == true
                            --Field test 40: green shield on any chip that
                            --regains stamina or grants temporary stamina.
                            healBadge = facets.heals == true
                            --Field test 27: an area ability wears the gold
                            --"!" window alert only while it could actually
                            --catch several heroes (positional; recomputed
                            --every populate so it follows the tokens); the
                            --tooltip names who is exposed.
                            if (not summonBadge) and facets.area == true then
                                local names = OverviewAreaCatch(m_casterToken, abilities[i])
                                if names ~= nil then
                                    local list = names[1]
                                    if #names == 2 then
                                        list = names[1] .. " and " .. names[2]
                                    elseif #names > 2 then
                                        list = table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]
                                    end
                                    areaTooltip = string.format("%s are positioned vulnerably to this ability", list)
                                end
                            end
                        end
                    end
                end
                m_chips[i]:FireEvent("setOverviewBadges", dmgBadge, multiBadge, multiDamaging, summonBadge, dmgTooltip, areaTooltip, healBadge)
            end

            for i = firstCount + 1, #m_chips do
                m_chips[i]:SetClass("collapsed", true)
            end

            --P2-c1 (Decision 31/49): a column with NO matching ability hides
            --under an active lens; the menu re-centers the survivors because
            --it is halign=center. The column stays populated so flipping the
            --lens back is instant.
            if overview and lens ~= "all" and lensMatchCount == 0 then
                element:SetClass("collapsed", true)
            end
            element.data.lensMatchCount = lensMatchCount

            --Hairline after the last main-action chip, only when the column
            --has chips on both sides of it.
            local dividerAfter = nil
            if overview then
                local lastMain = 0
                for i, ability in ipairs(abilities) do
                    if OverviewActionType(ability) == 0 then
                        lastMain = i
                    end
                end
                if lastMain > 0 and lastMain < #abilities then
                    dividerAfter = lastMain
                end
            end
            m_divider:SetClass("collapsed", dividerAfter == nil)

            --Keep every pooled chip and the divider in the list (a panel left
            --out is destroyed); only re-assign it when the order changed.
            local newChildren = {}
            for i = 1, #m_chips do
                newChildren[#newChildren + 1] = m_chips[i]
                if dividerAfter == i then
                    newChildren[#newChildren + 1] = m_divider
                end
            end
            if dividerAfter == nil then
                newChildren[#newChildren + 1] = m_divider
            end

            local changed = #newChildren ~= #m_children
            if not changed then
                for i = 1, #newChildren do
                    if newChildren[i] ~= m_children[i] then
                        changed = true
                        break
                    end
                end
            end
            m_children = newChildren

            --Overview column: footer bar instead of the text heading, and
            --dim the whole column when every member has acted this round
            --(Decision 50). Ordinary menus: heading shown, footer collapsed,
            --never dimmed - unchanged from before slice (d).
            local allActed = false
            if overview then
                local signals = OverviewColumnSignals(m_column)
                allActed = signals.allActed
                m_footer:FireEvent("overviewColumn", m_column, signals)
            else
                m_footer:FireEvent("overviewColumn", nil, nil)
            end
            m_heading:SetClass("collapsed", overview)
            element:SetClass("acted", overview and allActed)
            --F2-7: grey every chip of an all-acted column (class tree so the
            --title / keywords / icon rules apply); always cleared for
            --ordinary menus, which reuse no overview state.
            for i = 1, firstCount do
                m_chips[i]:SetClassTree("acted", overview and allActed)
            end

            if changed then
                m_firstColumn.children = m_children
            end

            --Overview: one framed panel around chips + footer, never split.
            --Ordinary menus: each column carries its own background instead.
            element:SetClass("chipColumns", not overview)
            element.blurBackground = overview
            m_firstColumn:SetClass("framed", not overview)
            m_firstColumn.blurBackground = not overview

            local columnIndex = 0
            for first = firstCount + 1, #abilities, COLUMN_MAX_CHIPS do
                columnIndex = columnIndex + 1
                FillExtraColumn(columnIndex, abilities, first, math.min(first + COLUMN_MAX_CHIPS - 1, #abilities))
            end

            --Stretch the heading under every column: 205px per column plus the
            --4px gap between them (abilityHeading width, extraColumn lmargin).
            local columns = columnIndex + 1
            m_heading.selfStyle.width = 205 * columns + 4 * (columns - 1)
        end,
    }

    return resultPanel
end



local g_categorizationMapping = {
    ["Basic Attack"] = "Skill",
}

--Director multi-monster overview: does this ability belong in a statblock's
--"unique kit" column? The kit comes from GetActivatedAbilities{excludeGlobal =
--true}, which already drops free strikes, band malice features (MonsterGroup
--maliceAbilities) and every global-modifier ability (Charge/Defend/Grab/Hide,
--Dig, Disengage/Jump...). What remains is filtered again here so the column
--holds ONLY the monster's own turn kit -- signature/heroic/"Ability" main
--actions and maneuvers together (Decision 13):
--  * Trigger / Villain Action are off-turn (Decision 16) and any ability whose
--    action resource is the triggered action goes with them;
--  * Malice-categorized abilities stay in the Malice drawer;
--  * Common Ability / Basic Attack / Move / Hidden are the noise the overview
--    exists to remove (belt-and-braces: excludeGlobal already removes them for
--    every stock monster).
local function IsUniqueKitAbility(ability)
    local cat = ability.categorization
    if cat == "Trigger" or cat == "Villain Action" or cat == "Malice"
        or cat == "Common Ability" or cat == "Basic Attack" or cat == "Move" or cat == "Hidden" then
        return false
    end
    if ability.actionResourceId == CharacterResource.triggerResourceId then
        return false
    end
    return true
end

--Group g_selectedTokens by statblock and build one column description per
--statblock, in order of first appearance in the selection (stable across
--refreshes for as long as the selection stands). Renamed tokens of one
--statblock ("Sneaky"/"Dizzy" Goblin Assassin) share a column. Returns a list
--of { key, label, tokens, token, abilities }:
--  key      = the statblock key (GetMonsterType(), else the token id);
--  label    = statblock name plus " xN" when N > 1 (slice (d) replaces this
--             with the portrait/signals footer bar);
--  tokens   = every selected token of that statblock, selection order;
--  token    = the representative token every chip casts for: the first
--             member that has NOT acted this round (initiative queue
--             HasHadTurn on its initiative id), else the first member;
--  abilities= the representative's unique kit (see IsUniqueKitAbility),
--             melee/ranged bifurcated like g_abilities is.
local function BuildOverviewColumns()
    local columns = {}
    local byKey = {}

    for _, tok in ipairs(g_selectedTokens) do
        if tok ~= nil and tok.valid and tok.properties ~= nil then
            local statblock = nil
            pcall(function() statblock = tok.properties:GetMonsterType() end)
            local key = statblock or tok.charid
            local column = byKey[key]
            if column == nil then
                column = {
                    key = key,
                    name = statblock or creature.TokenDisplayName(tok) or "Creature",
                    tokens = {},
                }
                byKey[key] = column
                columns[#columns + 1] = column
            end
            column.tokens[#column.tokens + 1] = tok
        end
    end

    local q = dmhub.initiativeQueue
    if q ~= nil and q.hidden then
        q = nil
    end

    for _, column in ipairs(columns) do
        --Representative: prefer a member whose turn is still to come.
        local rep = column.tokens[1]
        if q ~= nil then
            for _, tok in ipairs(column.tokens) do
                local acted = false
                pcall(function() acted = q:HasHadTurn(InitiativeQueue.GetInitiativeId(tok)) == true end)
                if not acted then
                    rep = tok
                    break
                end
            end
        end
        column.token = rep

        if #column.tokens > 1 then
            column.label = string.format("%s x%d", column.name, #column.tokens)
        else
            column.label = column.name
        end

        local abilities = {}
        local kit = rep.properties:GetActivatedAbilities { excludeGlobal = true, bindCaster = true }
        for _, ability in ipairs(kit or {}) do
            if IsUniqueKitAbility(ability) then
                --Mirror the root refresh: melee/ranged bifurcations show as
                --two chips.
                local variations = { ability }
                if ability.meleeAndRanged then
                    variations = { ability.meleeVariation, ability.rangedVariation }
                end
                for _, variation in ipairs(variations) do
                    if variation ~= nil and ((not variation:try_get("hideWhenFiltered")) or variation:AbilityFilterFailureMessage(rep.properties) == nil) then
                        abilities[#abilities + 1] = variation
                    end
                end
            end
        end
        column.abilities = abilities
    end

    return columns
end

--The Movement panel at the top of the Move drawer's menu: one button per
--movement mode (unusable ones dimmed, with the reason as a tooltip), the
--current mode and speed, and up/down buttons for modes that change height.
--Kept on DrawSteelActionBar, not a local: this file's main chunk is at Lua's
--200-local limit. The menu fires "showMoveModes" when the Move drawer opens;
--while it is up the panel polls the token so it follows moves and effects.
--- @return Panel
function DrawSteelActionBar._MovementModePanel()
    local T = UIText.T
    local resultPanel

    --The token the panel is showing. Set by "showMoveModes".
    --- @type CharacterToken|nil
    local m_token = nil
    local m_signature = nil

    local function Controllable()
        return m_token ~= nil and m_token.valid and m_token.properties ~= nil and m_token.canControl
    end

    local m_modeButtons = {}
    for _, moveType in ipairs(creature.selectableMoveTypes) do
        local info = creature.movementTypeById[moveType]
        m_modeButtons[#m_modeButtons + 1] = gui.Panel {
            classes = { "moveModeButton", cond(moveType == "teleport", "collapsed", nil) },
            data = { moveType = moveType, reason = nil },
            gui.Panel {
                classes = { "moveModeIcon" },
                bgimage = info.icon,
                interactable = false,
            },
            hover = function(element)
                local tip = element.data.reason or info.name
                gui.Tooltip { text = tip, valign = "top" }(element)
            end,
            press = function(element)
                if element.data.reason ~= nil or not Controllable() then
                    return
                end
                ---@cast m_token -nil
                --Walk and swim both mean "on the ground": CurrentMoveType picks
                --between them from the water under the token.
                local setType = moveType
                if moveType == "swim" then
                    setType = "walk"
                end
                if m_token.properties:CurrentMoveType() ~= moveType then
                    m_token.properties:SetAndUploadCurrentMoveType(setType)
                end
                m_signature = nil
                resultPanel:FireEvent("refreshMoveModes")
            end,
        }
    end

    local m_buttonRow = gui.Panel {
        classes = { "moveModeButtonRow" },
        children = m_modeButtons,
    }

    local m_nameLabel = gui.Label { classes = { "moveModeName" }, text = "" }
    local m_speedLabel = gui.Label { classes = { "moveModeSpeed" }, text = "" }
    local m_altitudeTitle = gui.Label { classes = { "moveModeAltitudeTitle" }, text = "" }
    local m_altitudeValue = gui.Label { classes = { "moveModeAltitudeValue" }, text = "0" }

    --Up (dir 1) or down (dir -1) one square in the current mode.
    local function AltitudeButton(dir)
        return gui.Label {
            classes = { "moveModeAltitudeButton" },
            text = cond(dir > 0, "+", "-"),
            data = { reason = nil },
            hover = function(element)
                local tip = element.data.reason or cond(dir > 0, T("movemode.up"), T("movemode.down"))
                gui.Tooltip { text = tip, valign = "top" }(element)
            end,
            press = function(element)
                if element.data.reason ~= nil or not Controllable() then
                    return
                end
                ---@cast m_token -nil
                local token = m_token
                local target = token.floorAltitude + dir
                if dir < 0 and token.properties:CurrentMoveType() == "burrow" then
                    --a creature that can't drag grabbed creatures underground lets
                    --go first; that waits a game update, hence the coroutine.
                    dmhub.Coroutine(function()
                        ActivatedAbilityDigVerticalBehavior.ReleaseGrabsBeforeGoingUnderground(token)
                        if token.valid then
                            token:MoveVertical(target)
                        end
                    end)
                else
                    token:MoveVertical(target)
                end
            end,
        }
    end

    local m_upButton = AltitudeButton(1)
    local m_downButton = AltitudeButton(-1)

    local m_altitudePanel = gui.Panel {
        classes = { "moveModeAltitude" },
        gui.Panel {
            classes = { "moveModeAltitudeText" },
            m_altitudeTitle,
            m_altitudeValue,
        },
        gui.Panel {
            classes = { "moveModeAltitudeButtons" },
            m_upButton,
            m_downButton,
        },
    }

    resultPanel = gui.Panel {
        classes = { "moveModePanel", "collapsed" },
        --Real presses bubble to every ancestor, and the Move drawer (which
        --toggles this menu on press) is one; stop them here so mode and
        --altitude buttons keep the menu open.
        swallowPress = true,
        styles = {
            {
                selectors = { "moveModePanel" },
                width = 205,
                height = "auto",
                flow = "vertical",
                halign = "center",
                valign = "bottom",
                hmargin = 16,
                bmargin = 8,
                bgimage = true,
                bgcolor = Styles.Ability.blurColor,
            },
            {
                selectors = { "moveModeCard" },
                width = 205,
                height = "auto",
                flow = "vertical",
                vmargin = 4,
                hpad = 8,
                vpad = 6,
                borderBox = true,
                bgimage = true,
                bgcolor = "#00000077",
                borderColor = "#606060",
                borderWidth = 1.5,
            },
            {
                selectors = { "moveModeButtonRow" },
                width = "100%",
                height = 33,
                flow = "horizontal",
            },
            {
                selectors = { "moveModeButton" },
                width = 33,
                height = 33,
                halign = "center",
                bgimage = true,
                bgcolor = "#1D1D1D",
                borderColor = "#606060",
                borderWidth = 1.5,
            },
            {
                --With Teleport showing there are six buttons, and six at 33 overflow the card.
                selectors = { "moveModeButton", "parent:sixModes" },
                width = 31,
                height = 31,
                valign = "center",
            },
            {
                selectors = { "moveModeButton", "hover" },
                borderColor = "white",
                brightness = 1.5,
                transitionTime = 0.1,
            },
            {
                selectors = { "moveModeButton", "selected" },
                borderColor = Styles.Ability.accentColor,
                bgcolor = "#2A2116",
            },
            {
                selectors = { "moveModeButton", "unavailable" },
                bgcolor = "#161616",
                borderColor = "#3A3A3A",
            },
            {
                selectors = { "moveModeButton", "unavailable", "hover" },
                borderColor = "#3A3A3A",
                brightness = 1,
            },
            {
                selectors = { "moveModeIcon" },
                width = 22,
                height = 22,
                halign = "center",
                valign = "center",
                bgcolor = Styles.textColor,
            },
            {
                selectors = { "moveModeIcon", "parent:selected" },
                bgcolor = Styles.Ability.accentColor,
            },
            {
                --Grey out the icon itself: the button's opacity does not reach its children.
                selectors = { "moveModeIcon", "parent:unavailable" },
                bgcolor = "#555555",
            },
            {
                selectors = { "moveModeStatusRow" },
                width = "100%",
                height = 32,
                flow = "horizontal",
                tmargin = 6,
            },
            {
                selectors = { "moveModeStatusText" },
                width = "auto",
                height = "auto",
                flow = "vertical",
                halign = "left",
                valign = "center",
            },
            {
                selectors = { "moveModeName" },
                width = "auto",
                height = "auto",
                fontSize = 14,
                bold = true,
                color = Styles.Ability.accentColor,
            },
            {
                selectors = { "moveModeSpeed" },
                width = "auto",
                height = "auto",
                maxWidth = 120,
                fontSize = 11,
                color = Styles.textColor,
            },
            {
                selectors = { "moveModeAltitude" },
                width = "auto",
                height = "auto",
                flow = "horizontal",
                halign = "right",
                valign = "center",
            },
            {
                selectors = { "moveModeAltitudeText" },
                width = "auto",
                height = "auto",
                flow = "vertical",
                valign = "center",
                rmargin = 6,
            },
            {
                selectors = { "moveModeAltitudeTitle" },
                width = "auto",
                height = "auto",
                halign = "right",
                fontSize = 11,
                color = Styles.textColor,
            },
            {
                selectors = { "moveModeAltitudeValue" },
                width = "auto",
                height = "auto",
                halign = "right",
                fontSize = 16,
                bold = true,
                color = "white",
            },
            {
                selectors = { "moveModeAltitudeButtons" },
                width = "auto",
                height = "auto",
                flow = "vertical",
                valign = "center",
            },
            {
                selectors = { "moveModeAltitudeButton" },
                width = 20,
                height = 15,
                vmargin = 1,
                fontSize = 12,
                bold = true,
                textAlignment = "center",
                color = Styles.textColor,
                bgimage = true,
                bgcolor = "#1D1D1D",
                borderColor = "#606060",
                borderWidth = 1,
            },
            {
                selectors = { "moveModeAltitudeButton", "hover" },
                borderColor = "white",
                brightness = 1.5,
                transitionTime = 0.1,
            },
            {
                selectors = { "moveModeAltitudeButton", "unavailable" },
                opacity = 0.3,
            },
            {
                selectors = { "moveModeAltitudeButton", "unavailable", "hover" },
                borderColor = "#606060",
                brightness = 1,
            },
        },

        showMoveModes = function(element, token)
            m_token = token
            m_signature = nil
            element:FireEvent("refreshMoveModes")
        end,

        thinkTime = 0.2,
        think = function(element)
            --the menu (our parent) hides itself when closed; stop polling then.
            local menu = element.parent
            if element:HasClass("collapsed") or (menu ~= nil and menu:HasClass("hidden")) then
                return
            end
            element:FireEvent("refreshMoveModes")
        end,

        refreshMoveModes = function(element)
            if m_token == nil or not m_token.valid or m_token.properties == nil then
                return
            end
            local props = m_token.properties
            local current = props:CurrentMoveType()

            local reasons = {}
            for i, button in ipairs(m_modeButtons) do
                reasons[i] = props:MoveTypeUnavailableReason(button.data.moveType)
            end
            --Teleport is shown only to a creature that can teleport, not dimmed like the rest.
            local canTeleport = props:CanTeleport()

            local depthMode = current == "swim" or current == "burrow"
            local showAltitude = current == "climb" or depthMode or (current == "fly" and props:CanFlyVertically())
            local altitude = 0
            if depthMode then
                altitude = m_token.distanceBelowGround
            elseif showAltitude then
                altitude = props:HeightAboveGround()
            end

            local speed = props:GetSpeed(current)
            local doubled = false
            if speed <= 0 then
                speed = props:WalkingSpeed()
                doubled = current == "swim"
            end

            --Rebuild only when something shown has changed (this runs 5 times a second).
            local signature = string.format("%s|%s|%s|%s|%s|%s", current, tostring(showAltitude), tostring(altitude), tostring(speed), tostring(doubled), tostring(canTeleport))
            for i = 1, #m_modeButtons do
                signature = signature .. "|" .. (reasons[i] or "")
            end
            if signature == m_signature then
                return
            end
            m_signature = signature

            for i, button in ipairs(m_modeButtons) do
                button.data.reason = reasons[i]
                button:SetClass("unavailable", reasons[i] ~= nil)
                button:SetClass("selected", button.data.moveType == current)
                if button.data.moveType == "teleport" then
                    button:SetClass("collapsed", not canTeleport)
                end
            end
            m_buttonRow:SetClass("sixModes", canTeleport)

            local info = creature.movementTypeById[current] or creature.movementTypeById["walk"]
            m_nameLabel.text = info.verb
            if doubled then
                m_speedLabel.text = T("movemode.speed_doubled", { speed = tostring(speed) })
            else
                m_speedLabel.text = T("movemode.speed", { speed = tostring(speed) })
            end

            m_altitudePanel:SetClass("hidden", not showAltitude)
            m_altitudeTitle.text = cond(depthMode, T("movemode.depth"), T("movemode.altitude"))
            m_altitudeValue.text = tostring(math.floor(altitude + 0.5))

            --Swimming or burrowing can't rise above the surface; flying or climbing
            --can't go below the ground.
            local upReason = nil
            local downReason = nil
            if depthMode and altitude <= 0 then
                upReason = T("movemode.at_surface")
            end
            if (not depthMode) and altitude <= 0 then
                downReason = T("movemode.on_ground")
            end
            m_upButton.data.reason = upReason
            m_upButton:SetClass("unavailable", upReason ~= nil)
            m_downButton.data.reason = downReason
            m_downButton:SetClass("unavailable", downReason ~= nil)
        end,

        gui.Panel {
            classes = { "moveModeCard" },
            m_buttonRow,
            gui.Panel {
                classes = { "moveModeStatusRow" },
                gui.Panel {
                    classes = { "moveModeStatusText" },
                    m_nameLabel,
                    m_speedLabel,
                },
                m_altitudePanel,
            },
        },

        gui.Label {
            classes = { "submenuHeading" },
            text = T("movemode.heading"),
        },
    }

    return resultPanel
end

ActionMenu = function()
    local m_submenus = {}
    --Pooled per-statblock columns for the director overview ("unique"
    --drawer); reused across opens like m_submenus, never rebuilt per frame.
    local m_uniqueColumns = {}
    local m_args
    local resultPanel
    local m_showingAbility = false
    local m_abilitiesSubmenu = nil
    local m_signatureSubmenu = nil
    local m_spacer = nil
    local m_commonSignatureWrapper = nil

    local g_manualSetResourcePanel = gui.Label {
        classes = { "abilityHeading" },
        width = 205,
        height = 20,
        tmargin = 12,
        text = "Set Trigger",
        textAlignment = "center",
        fontSize = 14,
        bold = true,

        press = function(element)
            if g_token == nil then return end
            g_token:ModifyProperties {
                description = "Manually Set Trigger Resource",
                execute = function()
                    local resources = g_token.properties:GetResources()[CharacterResource.triggerResourceId] or 0
                    local resourcesAvailable = resources -
                        g_token.properties:GetResourceUsage(CharacterResource.triggerResourceId, "round")
                    if resourcesAvailable > 0 then
                        g_token.properties:ConsumeResource(CharacterResource.triggerResourceId, "round", 1)
                    else
                        --A trigger charged twice in a round leaves usage above the maximum. Give back
                        --enough that one trigger is free; refreshing only 1 used to need a second click.
                        g_token.properties:RefreshResource(CharacterResource.triggerResourceId, "round", 1 - resourcesAvailable)
                    end
                end,
            }
        end,
    }

    --The Move drawer's Movement panel, above the ability columns.
    local m_moveModePanel = DrawSteelActionBar._MovementModePanel()

    local m_containerPanel = gui.Panel {
        width = "auto",
        height = "auto",
        minHeight = 200,
        maxHeight = 900,
        flow = "horizontal",
        --Decision 31: lens survivors sit centered (the lens bar above is
        --wider than a single surviving column).
        halign = "center",
    }

    --P2-c1: the LENS BAR above the overview columns (Decision 27: fixed
    --width so the cycle arrows never move; label click = dropdown of every
    --lens with counts). Collapsed for every ordinary menu. Counts = matching
    --kit abilities across the selection. m_lensColumns is the last column
    --list PopulateUniqueColumns produced, so a lens change re-runs it.
    local m_lensCounts = {}
    local m_lensEmptyLabel = gui.Label {
        classes = { "overviewLensEmpty", "collapsed" },
        text = "",
    }
    --X6: "Everyone can: Charge, Knockback" - the COMMON abilities (not in any
    --column's unique kit) that satisfy the active lens, read off the first
    --column's representative. Collapsed for "All" and when none match.
    local m_lensEveryoneLabel = gui.Label {
        classes = { "overviewLensEveryone", "collapsed" },
        text = "",
    }
    local function EveryoneCanText(columns, lens)
        if lens == nil or lens == "all" or columns == nil or columns[1] == nil then
            return nil
        end
        local tok = columns[1].token
        if tok == nil or not tok.valid or tok.properties == nil then
            return nil
        end
        local kitKeys = {}
        for _, column in ipairs(columns) do
            for _, ability in ipairs(column.abilities or {}) do
                local key = NovelAbilityKey(ability)
                if key ~= nil then
                    kitKeys[key] = true
                end
            end
        end
        local names = {}
        local seen = {}
        pcall(function()
            local all = tok.properties:GetActivatedAbilities { bindCaster = true } or {}
            for _, ability in ipairs(all) do
                local variations = { ability }
                if ability.meleeAndRanged then
                    variations = { ability.meleeVariation, ability.rangedVariation }
                end
                for _, variation in ipairs(variations) do
                    local key = NovelAbilityKey(variation)
                    local cat = variation.categorization
                    if variation ~= nil and key ~= nil and not kitKeys[key]
                        and cat ~= "Trigger" and cat ~= "Villain Action" and cat ~= "Malice" and cat ~= "Hidden"
                        and OverviewAbilityMatchesLens(OverviewAbilityFacets(variation), lens) then
                        local name = variation.name or "?"
                        if not seen[name] then
                            seen[name] = true
                            names[#names + 1] = name
                        end
                    end
                end
            end
        end)
        if #names == 0 then
            return nil
        end
        table.sort(names)
        local shown = {}
        for i = 1, math.min(4, #names) do
            shown[#shown + 1] = names[i]
        end
        --Field test 4 copy: name the lens, not "everyone".
        local text = string.format("Common %s abilities: %s",
            string.lower(OverviewLensInfo(lens).name), table.concat(shown, ", "))
        if #names > 4 then
            text = string.format("%s +%d", text, #names - 4)
        end
        return text
    end
    local m_lensBar
    --counts = matching ABILITIES per lens (the number on the tab, Decision
    --8); creatureCounts = columns with at least one match (the tooltip
    --speaks in creatures, field test 8).
    local function LensCountsFromColumns(columns)
        local counts = {}
        local creatureCounts = {}
        for _, lens in ipairs(OVERVIEW_LENSES) do
            counts[lens.id] = 0
            creatureCounts[lens.id] = 0
        end
        for _, column in ipairs(columns or {}) do
            local columnHas = {}
            for _, ability in ipairs(column.abilities or {}) do
                local facets = OverviewAbilityFacets(ability)
                for _, lens in ipairs(OVERVIEW_LENSES) do
                    if OverviewAbilityMatchesLens(facets, lens.id) then
                        counts[lens.id] = counts[lens.id] + 1
                        columnHas[lens.id] = true
                    end
                end
            end
            for id, _ in pairs(columnHas) do
                creatureCounts[id] = creatureCounts[id] + 1
            end
        end
        return counts, creatureCounts
    end
    local m_lensTabs = {}
    local function RefreshLensBar(columns)
        local creatureCounts
        m_lensCounts, creatureCounts = LensCountsFromColumns(columns)
        local lens = OverviewLensInfo(g_overviewLens)
        for _, tab in ipairs(m_lensTabs) do
            local id = tab.data.lensid
            local count = m_lensCounts[id] or 0
            tab:FireEventTree("setLensState", string.format("%s (%d)", OverviewLensInfo(id).name, count), id == lens.id, count == 0 and id ~= "all", creatureCounts[id] or 0)
        end
        local empty = lens.id ~= "all" and (m_lensCounts[lens.id] or 0) == 0
        if empty then
            m_lensEmptyLabel.text = string.format("No %s abilities in this selection", string.lower(lens.name))
        end
        m_lensEmptyLabel:SetClass("collapsed", not empty)
        local everyone = EveryoneCanText(columns, lens.id)
        m_lensEveryoneLabel.text = everyone or ""
        m_lensEveryoneLabel:SetClass("collapsed", everyone == nil)
        --Field test 8: these lines sit directly beneath the ACTIVE tab
        --(left edges aligned; the label wraps in the remaining width).
        --CENTRED under the active tab: keep the label full row width and
        --shift its rendering by x (layout untouched; numeric widths only -
        --a %-width child of the auto-width bar collapses to one character
        --per line, seen live).
        local rowWidth = 6 * 106 + 8
        local index = OverviewLensIndex(g_overviewLens)
        local offset = (index - 0.5) * 106 + 4 - rowWidth / 2
        for _, label in ipairs({ m_lensEveryoneLabel, m_lensEmptyLabel }) do
            label.selfStyle.width = rowWidth
            label.selfStyle.x = offset
            label.selfStyle.lmargin = 0
            label.selfStyle.textAlignment = "center"
            label.selfStyle.halign = "center"
        end
    end
    --Set by the unique-menu branch; a lens change re-populates through it.
    local m_relens = nil
    local function SetLens(id)
        if OverviewLensInfo(id).id == g_overviewLens then
            return
        end
        g_overviewLens = OverviewLensInfo(id).id
        audio.FireSoundEvent("Mouse.Click")
        if m_relens ~= nil then
            m_relens()
        end
    end
    --Field test 4 redesign: no box, no arrows, no dropdown - one quiet row
    --of lens tabs in the flat minimalist style of the icon rail. Every tab
    --is a plain panel (the chips' own construction, proven with real
    --clicks); the active tab is gold with an underline, zero-count tabs dim
    --but stay pressable (their empty state explains itself). The old cycle
    --arrows closed the menu for real mouse clicks and the dropdown died with
    --it, so both are gone; hotkeys (X4) can return cycling later.
    for _, lens in ipairs(OVERVIEW_LENSES) do
        local id = lens.id
        local underline = gui.Panel {
            classes = { "overviewLensTabLine", "hidden" },
            interactable = false,
        }
        local label = gui.Label {
            classes = { "overviewLensTabLabel" },
            text = lens.name,
            interactable = false,
        }
        local tab = gui.Panel {
            classes = { "overviewLensTab" },
            bgimage = "panels/square.png",
            --Field test 8 ROOT CAUSE of "changing lens closes the menu":
            --real input presses BUBBLE to every ancestor (engine default),
            --and the Unique drawer is an ancestor of the menu, so the same
            --click also toggled the drawer - twice, with the same-frame
            --reopen swallowed by the shownMenuTime guard, leaving the menu
            --closed. FireEvent("press") never bubbles, which is why every
            --synthetic test passed. swallowPress stops the bubble here.
            swallowPress = true,
            data = { lensid = id, tooltip = nil },
            flow = "vertical",
            label,
            underline,
            hover = function(element)
                if element.data.tooltip ~= nil then
                    --valign top: below the cursor the tooltip covered the
                    --chips and the neighbouring tabs (field test 8).
                    gui.Tooltip{ text = element.data.tooltip, valign = "top" }(element)
                end
            end,
            press = function(element)
                SetLens(id)
            end,
            setLensState = function(element, text, active, zero, creatureCount)
                label.text = text
                element:SetClass("active", active)
                element:SetClass("zero", zero)
                underline:SetClass("hidden", not active)
                --Field test 8 copy (Ricky's wording).
                if id == "all" then
                    element.data.tooltip = string.format("Shows every creature (%d creature%s)", creatureCount or 0, creatureCount == 1 and "" or "s")
                else
                    element.data.tooltip = string.format("Shows only creatures with %s abilities (%d creature%s)", lens.name, creatureCount or 0, creatureCount == 1 and "" or "s")
                end
            end,
        }
        m_lensTabs[#m_lensTabs + 1] = tab
    end
    local lensTabRow = gui.Panel {
        classes = { "overviewLensRow" },
        swallowPress = true,
        children = m_lensTabs,
    }
    m_lensBar = gui.Panel {
        classes = { "overviewLensBar", "collapsed" },
        lensTabRow,
        m_lensEmptyLabel,
        m_lensEveryoneLabel,
    }

    --Slice (e): back out of any armed owner-selection prompt (Esc, click-away
    --and menu switches all land here). Cheap no-op when none is armed.
    local function DisarmOverviewPrompts()
        for _, submenu in ipairs(m_uniqueColumns) do
            submenu:FireEvent("armOwnerPrompt", nil)
        end
    end

    --Populate the pooled overview columns from the current selection and
    --the live initiative queue. Returns the column list and how many have a
    --non-empty kit. Shared by the "unique" menu open and by refreshOverview
    --(after a take-turn press) so the acted/fresh state, representative and
    --take-turn buttons all follow the queue.
    local function PopulateUniqueColumns()
        local columns = BuildOverviewColumns()

        --Field test 9: flag the HIGH DAMAGE DEALER(s) - the column whose kit
        --carries the selection's best tier-2 damage, AND (separately) the
        --best among columns already at red death risk, so when several are
        --dying the Director knows which one to burn for damage first.
        local maxDamage, redMaxDamage = 0, 0
        for _, column in ipairs(columns) do
            local best = 0
            for _, ability in ipairs(column.abilities or {}) do
                local facets = OverviewAbilityFacets(ability)
                if facets.damageValue > best then
                    best = facets.damageValue
                end
            end
            column.bestDamage = best
            --Field test 28: does ANY area ability in this kit have a live
            --window (could catch several heroes right now)? Feeds the red
            --"Heroes vulnerable to area abilities" footer line.
            column.areaWindow = false
            for _, ability in ipairs(column.abilities or {}) do
                local facets = OverviewAbilityFacets(ability)
                if facets.area == true and OverviewAreaCatch(column.token, ability) ~= nil then
                    column.areaWindow = true
                    break
                end
            end
            --Field test 40: any regain/temp-stamina ability in the kit
            --marks the column "Healer" (green footer line, chip shields).
            column.healer = false
            for _, ability in ipairs(column.abilities or {}) do
                if OverviewAbilityFacets(ability).heals == true then
                    column.healer = true
                    break
                end
            end
            column.anyRed = false
            local signals = OverviewColumnSignals(column)
            for _, member in ipairs(signals.members) do
                if member.risk ~= nil and member.risk.level == "red" and member.risk.squishy ~= true then
                    column.anyRed = true
                end
            end
            if best > maxDamage then
                maxDamage = best
            end
            if column.anyRed and best > redMaxDamage then
                redMaxDamage = best
            end
        end
        local redColumns = 0
        for _, column in ipairs(columns) do
            if column.anyRed then
                redColumns = redColumns + 1
            end
        end
        --Field test 18: the among-the-dying rule (badge AND footer bullet)
        --only speaks when it DISAGREES with the overall-best rule and there
        --is a real choice - two or more creatures near death. Otherwise the
        --lone dying creature's own Near Death box already says everything.
        local rule2Active = redColumns >= 2 and redMaxDamage > 0 and redMaxDamage < maxDamage
        for _, column in ipairs(columns) do
            column.highDamage = column.bestDamage > 0
                and (column.bestDamage == maxDamage or (rule2Active and column.anyRed and column.bestDamage == redMaxDamage))
            column.dmgMax = maxDamage > 0 and maxDamage or nil
            column.dmgRedMax = (rule2Active and column.anyRed) and redMaxDamage or nil
        end

        local populated = 0
        for i, column in ipairs(columns) do
            m_uniqueColumns[i] = m_uniqueColumns[i] or ActionSubMenu {}
            local submenu = m_uniqueColumns[i]
            --The column record rides along so the footer bar can show the
            --portrait/name/signals, the take-turn button and the owner
            --prompt, and the column can grey itself when every member has
            --acted (slices (d)/(e)).
            submenu:FireEvent("setCasterToken", column.token, column)
            submenu:FireEventTree("abilities", column.abilities, column.label)
            if #column.abilities > 0 then
                populated = populated + 1
            end
        end
        --Any pooled column beyond this selection's count stays parented but
        --collapsed (and unbound).
        for i = #columns + 1, #m_uniqueColumns do
            m_uniqueColumns[i]:FireEvent("setCasterToken", nil, nil)
            m_uniqueColumns[i]:FireEventTree("abilities", nil, "")
        end

        --Field test 21: MANEUVER ROWS ALIGN across columns. Columns are
        --bottom-anchored and each column's maneuver group sits directly
        --above its footer, so equal footer heights line the maneuvers up.
        --Reset now, measure after layout settles, apply the max.
        for _, submenu in ipairs(m_uniqueColumns) do
            local footer = submenu:GetChildrenWithClassRecursive("overviewFooter")[1]
            if footer ~= nil and footer.valid then
                footer.selfStyle.minHeight = 0
            end
        end
        --Two passes: a first measure can catch the footers mid-layout
        --(seen live: everything read ~100px one frame after populate), so
        --re-measure once more after the layout has fully settled and apply
        --the larger answer.
        local function EqualizeFooters()
            if mod.unloaded then
                return
            end
            local footers = {}
            local maxHeight = 0
            for _, submenu in ipairs(m_uniqueColumns) do
                if submenu.valid and not submenu:HasClass("collapsed") then
                    local footer = submenu:GetChildrenWithClassRecursive("overviewFooter")[1]
                    if footer ~= nil and footer.valid and not footer:HasClass("collapsed") then
                        footers[#footers + 1] = footer
                        local h = footer.renderedHeight
                        if type(h) == "number" and h > maxHeight then
                            maxHeight = h
                        end
                    end
                end
            end
            if maxHeight > 0 then
                for _, footer in ipairs(footers) do
                    footer.selfStyle.minHeight = maxHeight
                end
            end
        end
        dmhub.Schedule(0.15, EqualizeFooters)
        dmhub.Schedule(0.5, EqualizeFooters)
        return columns, populated
    end


    resultPanel = gui.Panel {
        styles = Styles.ActionMenu,
        classes = { "actionMenu", "hidden" },
        floating = true,
        flow = "vertical",
        width = "auto",
        height = "auto",
        --wrap = true,
        halign = "center",
        valign = "bottom",
        y = -50,
        bgimage = true,
        bgcolor = "clear",

        --g_manualSetResourcePanel is the LAST child (below the lens bar); it was
        --listed here as well, putting one panel in children twice.

        --casterToken is optional: an AbilityHeading with an args.casterToken
        --override passes its owner so the card renders for that token; every
        --other caller omits it and gets the bar's bound token as before.
        showability = function(element, ability, casterToken)
            element:FireEvent("dehover")
            local result = CharacterPanel.DisplayAbility(casterToken or g_token, ability)
            if result then
                m_showingAbility = ability
            end
        end,

        hideability = function(element, ability)
            if m_showingAbility == ability or (m_showingAbility and ability and m_showingAbility.typeName == "ActiveTrigger" and ability.typeName == "ActiveTrigger" and m_showingAbility.id == ability.id) then
                CharacterPanel.HideAbility(m_showingAbility)
                m_showingAbility = false
            end
        end,

        oncast = function(element)
            m_showingAbility = false
        end,

        hover = function(element)
        end,

        dehover = function(element)
            if m_showingAbility then
                --destroy fires this during RebuildGameHud, when the
                --CharacterPanel module can be mid-reload and HideAbility
                --briefly nil (seen live: reload while a hover card was up).
                --The card dies with the HUD anyway; never let the guard
                --crash the rebuild.
                if CharacterPanel ~= nil and CharacterPanel.HideAbility ~= nil then
                    CharacterPanel.HideAbility(m_showingAbility)
                end
                m_showingAbility = false
            end
        end,

        destroy = function(element)
            element:FireEvent("dehover")
            ClearAcknowledgedNovelAbilities()
        end,

        closemenu = function(element, reason)
            --Matches the drawer: the Unique Abilities menu rides out a
            --primary-token change in overview mode (F2-8); only its prompts
            --are disarmed, since the columns are about to repopulate.
            if reason == "primary" and m_args ~= nil and m_args.type == "unique" and InOverviewMode() and not element:HasClass("hidden") then
                DisarmOverviewPrompts()
                return
            end
            g_triggerPanel:SetClass("hidden", false)
            ClearAcknowledgedNovelAbilities()
            DisarmOverviewPrompts()
        end,

        --Slice (e): re-read the queue into the open Unique Abilities menu
        --(after a take-turn press). No-op unless that menu is up.
        refreshOverview = function(element)
            if element:HasClass("hidden") or m_args == nil or m_args.type ~= "unique" then
                return
            end
            local columns = PopulateUniqueColumns()
            RefreshLensBar(columns)
        end,

        menu = function(element, args)
            if element.data.shownMenuTime == dmhub.Time() or g_token == nil then
                DrawSteelActionBar._diag("menu-refused", string.format("drawer=%s sameFrame=%s", tostring(args.type), tostring(element.data.shownMenuTime == dmhub.Time())))
                return
            end

            DisarmOverviewPrompts()

            --Any menu interaction retires the previously acknowledged novel
            --set: those rows have been shown to the player, so they stop being
            --novel for good. Rows are re-marked below if the menu we are about
            --to open has novel abilities of its own. (Headings always get a
            --fresh "ability" event when a menu opens, so nothing goes stale.)
            ClearAcknowledgedNovelAbilities()

            -- Strict-resources hides the manual "Mark Trigger as Used/Unused"
            -- override from players, since it's a way to bypass the action
            -- economy. Directors keep it.
            local strictResources = (not dmhub.isDM) and dmhub.GetSettingValue("strict:resources")
            if args.type ~= "trigger" or strictResources then
                g_manualSetResourcePanel:SetClass("collapsed", args.type ~= "trigger")
                g_manualSetResourcePanel:SetClass("hidden", strictResources)
            else
                g_manualSetResourcePanel:SetClass("collapsed", false)
                g_manualSetResourcePanel:SetClass("hidden", false)

                local resources = g_token.properties:GetResources()[CharacterResource.triggerResourceId] or 0
                local resourcesAvailable = resources -
                    g_token.properties:GetResourceUsage(CharacterResource.triggerResourceId, "round")
                if resourcesAvailable > 0 then
                    g_manualSetResourcePanel.text = "Mark Trigger as Used"
                else
                    g_manualSetResourcePanel.text = "Mark Trigger as Unused"
                end
            end

            element.data.shownMenuTime = dmhub.Time()

            if (not element:HasClass("hidden")) and m_args ~= nil and m_args.drawer == args.drawer then
                DrawSteelActionBar._diag("menu-closed", "drawer=" .. tostring(args.type))
                element:SetClass("hidden", true)
                element:HaltEventPropagation()
                element:FindParentWithClass("actionBar"):FireEventTree("menuStatus")
                g_triggerPanel:SetClass("hidden", false)
                return
            end

            g_triggerPanel:SetClass("hidden", true)

            if g_abilityController ~= nil then g_abilityController:FireEvent("cancelCasting") end

            --parent to the drawer firing us.
            element:Unparent()
            args.drawer:AddChild(element)

            m_args = args

            --Only the Move drawer shows the Movement panel. Its menu drops the
            --container's minimum height so its abilities sit right under it.
            local isMove = args.type == "move"
            m_moveModePanel:SetClass("collapsed", not isMove)
            m_containerPanel.selfStyle.minHeight = cond(isMove, 0, 200)
            if isMove then
                m_moveModePanel:FireEvent("showMoveModes", g_token)
            end

            --Director multi-monster overview: one column per statblock in
            --the selection, each chip casting for that statblock's
            --representative token (AbilityHeading casterToken override).
            --Nothing here claims a turn; a chip press goes through the
            --ordinary AbilityHeading press path (PushCasterToken +
            --beginCasting).
            if args.type == "unique" then
                local columns, populated = PopulateUniqueColumns()
                --P2-c1: lens bar up, counts from this selection; a lens
                --change re-populates the same columns.
                m_relens = function()
                    local relensed = PopulateUniqueColumns()
                    RefreshLensBar(relensed)
                end
                RefreshLensBar(columns)
                m_lensBar:SetClass("collapsed", false)
                local children = {}
                --EVERY pooled column goes in the list (the ones past this
                --selection's count are collapsed by PopulateUniqueColumns);
                --leaving one out would orphan it - see the pooled-panel rule.
                for _, submenu in ipairs(m_uniqueColumns) do
                    children[#children + 1] = submenu
                end

                if populated == 0 then
                    element:SetClass("hidden", true)
                    element:HaltEventPropagation()
                    element:FindParentWithClass("actionBar"):FireEventTree("menuStatus")
                    return
                end

                element:SetClass("hidden", false)

                --Assigning m_containerPanel.children re-parents: any pooled
                --panel left OUT of the list is orphaned and destroyed by the
                --engine, and the next menu that reaches for it crashes on a
                --dead panel (its .data is nil). The ordinary menu path keeps
                --every pooled submenu in the list and merely collapses the
                --unused ones; do the same here so the two menu kinds can be
                --opened alternately without poisoning each other's pools.
                for _, submenu in pairs(m_submenus) do
                    submenu:SetClass("collapsed", true)
                    children[#children + 1] = submenu
                end
                if m_commonSignatureWrapper ~= nil then
                    m_commonSignatureWrapper:SetClass("collapsed", true)
                    children[#children + 1] = m_commonSignatureWrapper
                end
                if element.data.triggerPanel ~= nil then
                    element.data.triggerPanel:SetClass("collapsed", true)
                    children[#children + 1] = element.data.triggerPanel
                end

                m_containerPanel.children = children

                local actionBar = element:FindParentWithClass("actionBar")
                actionBar:FireEventTree("menuStatus", args)
                actionBar:FireEventTree("refreshNovelAbilities")

                element:SetClassTree("malice", g_token.properties:IsMonster())
                return
            end

            local abilities = {}
            if args.type == "malice" then
                for _, ability in ipairs(g_abilities) do
                    if ability.categorization == "Malice" then
                        abilities[#abilities + 1] = ability
                    end
                end
            elseif args.type == "free" then
                for _, ability in ipairs(g_abilities) do
                    if ability.actionResourceId == "none" and ability.categorization ~= "Malice" and ability.categorization ~= "Move" and ability.categorization ~= "Hidden" and ability.categorization ~= "Trigger" then
                        abilities[#abilities + 1] = ability
                    end
                end
            elseif args.type == "move" then
                for _, ability in ipairs(g_abilities) do
                    if ability.actionResourceId == "none" and ability.categorization == "Move" then
                        abilities[#abilities + 1] = ability
                    end
                end
            elseif args.type == "trigger" then
                for _, ability in ipairs(g_abilities) do
                    if ability.categorization == "Trigger" or ability.categorization == "Villain Action" then
                        abilities[#abilities + 1] = ability
                    end
                end
            elseif args.type == "respite" then
                for _, ability in ipairs(g_abilities) do
                    if ability.actionResourceId == CharacterResource.respiteActivityId and ability.categorization ~= "Hidden" then
                        abilities[#abilities + 1] = ability
                    end
                end
            else
                --Outside of a respite the respite drawer is hidden, so the
                --maneuver drawer hosts respite activities instead. The grouping
                --pass below files them under their own "Respite Activities"
                --heading, so they read as a separate section rather than as
                --maneuvers. The filter matches the respite drawer's own above
                --(everything but "Hidden"), so the same set of abilities shows up
                --either way -- only the host drawer changes.
                local includeRespite = args.type == "maneuver" and (not InRespiteMode())
                for _, ability in ipairs(g_abilities) do
                    local isRespiteActivity = ability.actionResourceId == CharacterResource.respiteActivityId
                    if (ability.actionResourceId == args.resourceid or (args.type == "maneuver" and (ability.actionResourceId == "none" or ability.actionResourceId == CharacterResource.freeManeuverResourceId) and ability.categorization ~= "Malice" and ability.categorization ~= "Move" and ability.categorization ~= "Trigger") or (includeRespite and isRespiteActivity)) and ability.categorization ~= "Malice" and ability.categorization ~= "Hidden" then
                        abilities[#abilities + 1] = ability
                    end
                end
            end

            --Some maneuvers (e.g. Dig) ask to be fully hidden -- rather than
            --greyed out -- when their ability filter is not satisfied. Drop those
            --here so they never appear in the menu while the caster is ineligible.
            --This runs every time the menu opens, so it tracks live state such as
            --the caster's altitude or whether it currently has a burrow speed.
            if #abilities > 0 then
                local visibleAbilities = {}
                for _, ability in ipairs(abilities) do
                    if (not ability:try_get("hideWhenFiltered")) or ability:AbilityFilterFailureMessage(g_token.properties) == nil then
                        visibleAbilities[#visibleAbilities + 1] = ability
                    end
                end
                abilities = visibleAbilities
            end

            local triggers = {}
            if args.type == "trigger" then
                triggers = g_token.properties:GetTriggeredActions()
            end

            --The Move menu opens even with no move abilities: it still has the
            --Movement panel.
            if #abilities == 0 and #triggers == 0 and args.type ~= "move" then
                DrawSteelActionBar._diag("menu-empty", "drawer=" .. tostring(args.type))
                element:SetClass("hidden", true)
                element:HaltEventPropagation()
                element:FindParentWithClass("actionBar"):FireEventTree("menuStatus")
                return
            end

            DrawSteelActionBar._diag("menu-opened", string.format("drawer=%s shown=%d triggers=%d", tostring(args.type), #abilities, #triggers))
            element:SetClass("hidden", false)

            --This drawer is opening, so its corner marker has done its job.
            --Hand its novel abilities over to the rows below, which pick them
            --up in the "ability" events fired when the submenus populate.
            AcknowledgeNovelAbilities(g_token.charid, args.type)

            local abilitiesByGrouping = {}

            for _, ability in ipairs(abilities) do
                local grouping = GameSystem.GetAbilityCategoryInfo(ability.categorization).grouping or "Abilities"
                if g_token.properties.typeName == "monster" and grouping == "Heroic Abilities" then
                    grouping = "Abilities"
                end
                if grouping == "Common Abilities" and ability.actionResourceId == CharacterResource.freeManeuverResourceId then
                    grouping = "Free Maneuvers"
                end
                if grouping == "Common Abilities" and ability.actionResourceId == "none" then
                    grouping = "No Action Required"
                end
                if ability.actionResourceId == CharacterResource.respiteActivityId then
                    grouping = "Respite Activities"
                end
                abilitiesByGrouping[grouping] = abilitiesByGrouping[grouping] or {}
                abilitiesByGrouping[grouping][#abilitiesByGrouping[grouping] + 1] = ability
            end

            for catid, abilities in pairs(abilitiesByGrouping) do
                if catid ~= "Abilities" and catid ~= "Signature Abilities" then
                    m_submenus[catid] = m_submenus[catid] or ActionSubMenu {}
                end
            end

            local children = {}
            for grouping, submenu in pairs(m_submenus) do
                submenu:FireEventTree("abilities", abilitiesByGrouping[grouping], grouping)
                submenu.data.ord = GameSystem.ActionBarGroupings[grouping] or 1000
                children[#children + 1] = submenu
            end

            table.sort(children, function(a, b)
                return a.data.ord < b.data.ord
            end)

            -- Stack Abilities on top of Signature Abilities in one column
            if m_commonSignatureWrapper == nil then
                m_abilitiesSubmenu = ActionSubMenu {}
                m_signatureSubmenu = ActionSubMenu {}
                m_spacer = gui.Panel {
                    width = 205,
                    height = 16,
                    bgimage = true,
                    bgcolor = "clear",
                }
                m_commonSignatureWrapper = gui.Panel {
                    flow = "vertical",
                    width = "auto",
                    height = "auto",
                    valign = "bottom",
                }
                m_commonSignatureWrapper.children = { m_abilitiesSubmenu, m_spacer, m_signatureSubmenu }
            end
            --All three are created together with m_commonSignatureWrapper above.
            ---@cast m_abilitiesSubmenu -nil
            ---@cast m_signatureSubmenu -nil
            ---@cast m_spacer -nil
            m_abilitiesSubmenu:FireEventTree("abilities", abilitiesByGrouping["Abilities"], "Abilities")
            m_signatureSubmenu:FireEventTree("abilities", abilitiesByGrouping["Signature Abilities"], "Signature Abilities")
            m_spacer:SetClass("collapsed", abilitiesByGrouping["Signature Abilities"] == nil)
            --The overview ("unique") branch parks this wrapper collapsed; the
            --two submenus inside re-open themselves on their "abilities"
            --event but the wrapper is a plain panel and does not, so it must
            --be re-opened here or a single-token Main Action menu opened after
            --any overview menu loses its Abilities / Signature Abilities
            --column (field test F2-2).
            m_commonSignatureWrapper:SetClass("collapsed", false)

            local wrapperOrd = GameSystem.ActionBarGroupings["Signature Abilities"] or 1000
            local inserted = false
            local result = {}
            for _, child in ipairs(children) do
                if not inserted and wrapperOrd < child.data.ord then
                    result[#result + 1] = m_commonSignatureWrapper
                    inserted = true
                end
                result[#result + 1] = child
            end
            if not inserted then
                result[#result + 1] = m_commonSignatureWrapper
            end
            children = result

            if element.data.triggerPanel == nil then
                element.data.triggerPanel = PowerRollTriggersSubmenu()
            end
            children[#children+1] = element.data.triggerPanel

            if args.type == "trigger" then
                element.data.triggerPanel:FireEventTree("triggers", triggers)
            else
                element.data.triggerPanel:SetClass("collapsed", true)
            end

            --Keep the overview's pooled columns parented (collapsed) so an
            --ordinary menu opened after a Unique Abilities menu does not
            --destroy them. Mirror of the same rule in the "unique" branch.
            for _, submenu in ipairs(m_uniqueColumns) do
                submenu:SetClass("collapsed", true)
                children[#children + 1] = submenu
            end
            m_lensBar:SetClass("collapsed", true)

            m_containerPanel.children = children

            local actionBar = element:FindParentWithClass("actionBar")
            actionBar:FireEventTree("menuStatus", args)
            --Drop this drawer's corner marker now that its menu is up.
            actionBar:FireEventTree("refreshNovelAbilities")

            if g_token.properties:IsMonster() then
                element:SetClassTree("malice", true)
            else
                element:SetClassTree("malice", false)
            end
        end,

        m_moveModePanel,
        m_containerPanel,
        m_lensBar,
        g_manualSetResourcePanel,
    }

    return resultPanel
end

-- Check if an ability deals damage (has Strike keyword, damage behavior, or power roll tiers with damage).
local function AbilityDoesDamage(ability)
    if ability:HasKeyword("Strike") then
        return true
    end

    for _, behavior in ipairs(ability.behaviors) do
        if behavior.typeName == "ActivatedAbilityDamageBehavior" then
            return true
        end
        if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
            for _, entry in ipairs(behavior.tiers) do
                if regex.MatchGroups(entry, " damage") ~= nil then
                    return true
                end
            end
        end
    end

    return false
end

-- Determine arrow color based on the ability and the relationship between caster and target.
-- Red = abilities that deal damage, Green = ally-targeting non-damage abilities, Black = other.
local function GetArrowColor(ability, sourceToken, targetToken)
    if ability == nil or sourceToken == nil or targetToken == nil then
        return "red"
    end

    if AbilityDoesDamage(ability) then
        return "red"
    end

    -- Non-damage ability targeting a friend = green.
    local isFriend = sourceToken:IsFriend(targetToken)
    if isFriend then
        return "green"
    end

    return "black"
end

-- True when a casting-origin relay (a summon or ally carrying the modifier)
-- puts the target in range even though the caster does not. The white range
-- boxes and the targeting block already measure from the relay, so the arrow
-- greying and the "Out of Range" label have to as well or they contradict a
-- target the player can legally click.
--
-- Only call this once the caster has already failed its own range test:
-- resolving relays walks every token on the map.
local function CastingOriginCoversTarget(ability, casterToken, targetToken, range)
    if ability == nil or casterToken == nil or targetToken == nil or range == nil then
        return false
    end

    -- The modifier isn't loaded (mod disabled), so there are no relays.
    if ActivatedAbility.IsTargetInRangeOfCastingOrigins == nil then
        return false
    end

    -- An explicit range source is the complete origin contract. Relays still
    -- apply to ordinary casts, but must not widen an invoked ability centered
    -- on its parent cast's primary target.
    if ability:GetRangeSource(casterToken) ~= casterToken then
        return false
    end

    return ability:IsTargetInRangeOfCastingOrigins(casterToken, targetToken, range)
end

-- The token the targeting arrow should actually spring from: the caster, or a
-- casting-origin relay if one stands closer to the target. The ability really
-- does originate at the relay, so drawing from the hero over its head reads as
-- a much longer shot than the one being taken.
--
-- Closest wins rather than first-in-range so the arrow matches the reach the
-- player is being shown, and so hovering with several relays out is stable
-- instead of picking whichever token happened to be enumerated first.
local function ResolveArrowOrigin(ability, casterToken, targetToken)
    if ability == nil or casterToken == nil or targetToken == nil then
        return casterToken
    end

    -- The modifier isn't loaded (mod disabled), so there are no relays.
    if ActivatedAbility.GetCastingOriginTokens == nil then
        return casterToken
    end

    -- An explicit range source is the complete origin contract; see above.
    if ability:GetRangeSource(casterToken) ~= casterToken then
        return casterToken
    end

    local origin = casterToken
    local bestDist = targetToken:Distance(casterToken)
    for _, relayToken in ipairs(ability:GetCastingOriginTokens(casterToken)) do
        local dist = targetToken:Distance(relayToken)
        if dist < bestDist then
            origin = relayToken
            bestDist = dist
        end
    end

    return origin
end

-- The token range and line of effect are measured from. An invoked ability can
-- reach from another creature, such as its parent's target, while its arrow is
-- still drawn from the caster. A table field because this file has no locals left.
function DrawSteelActionBar.RangeMeasureOrigin(ability, casterToken, targetToken)
    if ability ~= nil and casterToken ~= nil then
        local rangeSource = ability:GetRangeSource(casterToken)
        if rangeSource ~= casterToken then
            return rangeSource
        end
    end
    return ResolveArrowOrigin(ability, casterToken, targetToken)
end

-- Proximity Targeting: once a target is chosen, the next one is measured from
-- the first target (or, with Proximity Chain, the last target chosen) at the
-- proximity range, for range and line of effect alike. Returns that token and
-- range, or nil when the target is measured from the caster: no target chosen yet,
-- or targetToken is the first one chosen.
-- A target already chosen is measured by its place in the list: the first from the
-- caster, the rest from the first target (with a chain, from the target just before
-- it). So after a deselect the others re-link to whoever now comes first or just
-- before them.
-- Defined on DrawSteelActionBar rather than as a local because this file has hit
-- Lua's limit of 200 locals.
function DrawSteelActionBar.ProximityTargetingOrigin(ability, casterToken, targetToken)
    if ability == nil or casterToken == nil or not ability.proximityTargeting or g_firstTarget == nil then
        return nil
    end

    local chain = ability:try_get("proximityChain")
    local originId = g_firstTarget
    --where the target first appears in the chosen list (a target can be picked twice).
    local position = nil
    if targetToken ~= nil then
        for index, chosenId in ipairs(g_targetsChosen) do
            if chosenId == targetToken.id then
                position = index
                break
            end
        end
    end
    if position ~= nil then
        if position == 1 then
            return nil
        end
        if chain then
            originId = g_targetsChosen[position - 1]
        end
    elseif chain and #g_targetsChosen > 0 then
        originId = g_targetsChosen[#g_targetsChosen]
    end
    local originToken = dmhub.GetTokenById(originId)
    if originToken == nil then
        return nil
    end

    local range = ExecuteGoblinScript(ability.proximityRange, casterToken.properties:LookupSymbol(),
        dmhub.unitsPerSquare, "Calculate proximity")
    return originToken, range
end

-- For arrow greying: returns the smaller of the ability range and any active
-- per-creature line-of-effect cap on either token (e.g. Dazzled). LoE limits
-- are stored as a square count, so they're scaled to dmhub units to match
-- range. Returns nil only if range is also nil.
--
-- Draw Steel uses "free diagonals" -- Chebyshev distance in 3D, where the
-- distance between two points is max(|dx|, |dy|, |dz|). So altitude separation
-- by itself does not eat into horizontal reach; it only matters when it alone
-- exceeds the range, at which point the target is out of range entirely
-- regardless of horizontal distance. Return 0 in that case so the arrow greys
-- fully.
local function EffectiveArrowRange(sourceToken, targetToken, range, ability)
    local function loeUnits(tok)
        if tok == nil or tok.properties == nil then return nil end
        local limit = tok.properties:CalculateNamedCustomAttribute("Line Of Effect Limit") or 0
        if limit <= 0 then return nil end
        return limit * dmhub.unitsPerSquare
    end
    local effective = range

    -- When range is measured from another creature, the arrow from the caster
    -- can't show where the range ends, so it is either clear or fully grey.
    if range ~= nil and ability ~= nil and sourceToken ~= nil and targetToken ~= nil then
        local measureToken = ability:GetRangeSource(sourceToken)
        if measureToken ~= sourceToken then
            local altDiffUnits = RuleUtils.VerticalGapInTiles(measureToken, targetToken) * dmhub.unitsPerSquare
            if math.max(targetToken:Distance(measureToken), altDiffUnits) >= range + dmhub.unitsPerSquare then
                return 0
            end
            return nil
        end
    end

    -- Measured from a relay instead of the caster, the target is in range, so
    -- the arrow must not grey. Line-of-effect caps below still apply.
    if effective ~= nil and sourceToken ~= nil and targetToken ~= nil
        and not (range + dmhub.unitsPerSquare > targetToken:Distance(sourceToken))
        and CastingOriginCoversTarget(ability, sourceToken, targetToken, range) then
        effective = nil
    end

    local sourceUnits = loeUnits(sourceToken)
    local targetUnits = loeUnits(targetToken)
    if sourceUnits ~= nil and (effective == nil or sourceUnits < effective) then
        effective = sourceUnits
    end
    if targetUnits ~= nil and (effective == nil or targetUnits < effective) then
        effective = targetUnits
    end
    if effective ~= nil and sourceToken ~= nil and targetToken ~= nil then
        local altDiffUnits = RuleUtils.VerticalGapInTiles(sourceToken, targetToken) * dmhub.unitsPerSquare
        if altDiffUnits >= effective + dmhub.unitsPerSquare then
            effective = 0
        end
    end
    return effective
end

-- Obstruction descriptions the engine gives to ordinary geometry and creatures.
-- Anything else came from an aura's GetCoverDescription (its name).
DrawSteelActionBar.GenericObstructions = {
    none = true, wall = true, floor = true, ridge = true,
    Creature = true, ["Area of Effect"] = true,
}

-- "No Line of Effect", or "Blocked by X" naming the aura in the way when one blocks it.
-- Kept short: arrow labels truncate at TargetingArrow.MaxLabelChars (28).
--- @param description string|nil the engine's obstruction description
--- @return string
function DrawSteelActionBar.NoLineOfEffectText(description)
    if type(description) == "string" and description ~= "" and not DrawSteelActionBar.GenericObstructions[description] then
        return string.format("Blocked by %s", description)
    end
    return "No Line of Effect"
end

-- Why targetToken is outside line of effect, or nil when the ability can reach
-- it. originToken is where the ability reaches from (the caster, or a
-- casting-origin relay); sourceToken is the caster. The arrow label and the
-- strict-targeting click block both read this, so a target whose arrow says
-- "No Line of Effect" is exactly one a player can't pick. A table field rather
-- than a local: this file's main chunk is at Lua's 200-local limit.
function DrawSteelActionBar.LineOfEffectFailReason(sourceToken, targetToken, originToken)
    originToken = originToken or sourceToken

    local pierceWalls = originToken.properties:GetPierceWalls()
    --Seismic Step / Seismic Sense: no line of effect needed to a target on the ground.
    local needsLineOfEffect = not RuleUtils.IgnoresLineOfEffectTo(originToken, targetToken)
    if needsLineOfEffect and originToken:GetLineOfSight(targetToken, pierceWalls) == 0 then
        local coverInfo = dmhub.GetCoverInfo(originToken, targetToken, pierceWalls)
        return DrawSteelActionBar.NoLineOfEffectText(coverInfo ~= nil and coverInfo.description or nil)
    end

    -- Per-creature line-of-effect cap (e.g. the Dazzled condition's "line of
    -- effect only within 1 square"). Fires for either token, since LoE is
    -- mutual: a Dazzled caster can't reach distant targets, and distant
    -- attackers can't reach a Dazzled target.
    local function loeLimit(tok)
        if tok == nil or tok.properties == nil then return 0 end
        return tok.properties:CalculateNamedCustomAttribute("Line Of Effect Limit") or 0
    end
    local sourceLoeLimit = loeLimit(sourceToken)
    local targetLoeLimit = loeLimit(targetToken)
    if sourceLoeLimit > 0 or targetLoeLimit > 0 then
        local distSquares = originToken:Distance(targetToken) / dmhub.unitsPerSquare
        if (sourceLoeLimit > 0 and distSquares > sourceLoeLimit) or
           (targetLoeLimit > 0 and distSquares > targetLoeLimit) then
            return "Beyond Line of Effect"
        end
    end

    return nil
end

-- originToken is where the ability actually reaches from -- the caster, or a
-- casting-origin relay standing in for it. Everything geometric (line of sight,
-- line of effect, range) measures from there; the modifier list still comes off
-- sourceToken, since edges and banes belong to the caster either way.
-- Pass skipRelays when measuring from a proximity target. A casting-origin
-- relay doesn't extend that reach, so it must not hide "Out of Range".
local function AddModifierLabelsToMarker(markers, sourceToken, targetToken, ability, range, originToken, skipRelays)
    if markers == nil or ability == nil or sourceToken == nil or targetToken == nil then
        return
    end

    originToken = originToken or sourceToken
    -- Measure from the creature the ability reaches from. A creature next to the
    -- target used to be labelled Out of Range when the caster was far away.
    local rangeSource = ability:GetRangeSource(sourceToken)
    if rangeSource ~= sourceToken then
        originToken = rangeSource
    end

    local loeFailReason = DrawSteelActionBar.LineOfEffectFailReason(sourceToken, targetToken, originToken)
    if loeFailReason ~= nil then
        markers:AddLabel(loeFailReason, "forbidden")
        return
    end

    -- Match the validity check in CalculateSpellTargetFocusing: failReason
    -- fires when distance >= range + unitsPerSquare (i.e. `not (range+1 > d)`).
    -- Draw Steel "free diagonals" makes the 3D distance Chebyshev:
    -- max(horizDist, altDiff). A target on the same floor-plan tile but well
    -- above/below is out of range only when the altitude separation alone
    -- exceeds range; otherwise the horizontal distance is what matters.
    -- altDiff counts how tall each creature is (RuleUtils.VerticalGapInTiles).
    if range ~= nil then
        local horizDist = targetToken:Distance(originToken)
        local altDiffUnits = RuleUtils.VerticalGapInTiles(originToken, targetToken) * dmhub.unitsPerSquare
        if math.max(horizDist, altDiffUnits) >= range + dmhub.unitsPerSquare
            and (skipRelays or not CastingOriginCoversTarget(ability, sourceToken, targetToken, range)) then
            markers:AddLabel("Out of Range", "forbidden")
            return
        end
    end

    local modifiers = sourceToken.properties:DescribeModifiersOnTarget(ability, targetToken)
    for _,m in ipairs(modifiers) do
        local modInfo = ActivatedAbilityPowerRollBehavior.s_modificationTypesById[m.modifier:try_get("modtype", "none")]
        local labelType = "neutral"
        if modInfo ~= nil and (modInfo.value or 0) > 0 then
            labelType = "buff"
        elseif modInfo ~= nil and (modInfo.value or 0) < 0 then
            labelType = "debuff"
        end
        markers:AddLabel(m.modifier.name, labelType)
    end
end

local m_targetLineOfSightRays = {}

local function FreeTargetLineOfSightRays()
    for key, ray in pairs(m_targetLineOfSightRays) do
        ray:DestroyLineOfSight()
    end

    m_targetLineOfSightRays = {}
end

local function SetTargetLineOfSightRayForKey(key, ray)
    if m_targetLineOfSightRays[key] ~= nil then
        m_targetLineOfSightRays[key]:DestroyLineOfSight()
    end

    m_targetLineOfSightRays[key] = ray
end

---@param rays {a: CharacterToken, b: CharacterToken, locked: nil|boolean}[]
---@param ability ActivatedAbility|nil
---@param range number|nil
local function ReplaceTargetLineOfSightRays(rays, ability, range)
    local t = {}
    for i, ray in ipairs(rays) do
        local key = string.format("%s-%s", ray.a.charid, ray.b.charid)
        --One minion can hold two slots on the same creature (gang-up), so rays
        --can repeat a pair. Without this guard the second pass overwrites t[key]
        --and the first marker leaks -- nothing can ever destroy it again.
        if t[key] == nil then
            if m_targetLineOfSightRays[key] ~= nil then
                t[key] = m_targetLineOfSightRays[key]
            else
                t[key] = dmhub.MarkLineOfSight(ray.a, ray.b, ray.a.properties:GetPierceWalls(), GetArrowColor(ability, ray.a, ray.b), EffectiveArrowRange(ray.a, ray.b, range, ability))
                AddModifierLabelsToMarker(t[key], ray.a, ray.b, ability, range)
                --Mark player-locked attacker->target pairings so they stand out
                --from the auto-assigned ones.
                if ray.locked then
                    t[key]:AddLabel("Locked", "buff")
                end
            end
            m_targetLineOfSightRays[key] = nil
        end
    end

    FreeTargetLineOfSightRays()
    m_targetLineOfSightRays = t
end

--Removes the arrows to a deselected target. With includeArrowsFromIt, also the arrows that
--start at it: under proximity targeting a later target's arrow is drawn from an earlier one.
local function RemoveLineOfSightRaysForToken(tokenid, includeArrowsFromIt)
    local destroyKeys = {}
    for key, ray in pairs(m_targetLineOfSightRays) do
        if string.ends_with(key, tokenid) or (includeArrowsFromIt and string.starts_with(key, tokenid .. "-")) then
            ray:DestroyLineOfSight()
            destroyKeys[#destroyKeys + 1] = key
        end
    end

    for _, key in ipairs(destroyKeys) do
        m_targetLineOfSightRays[key] = nil
    end
end

--- Draws the current ability's arrow to targetToken from where the target is measured:
--- the caster (or a casting-origin relay closer to the target), or under proximity
--- targeting the earlier target it is measured from, at the proximity range.
--- Defined on DrawSteelActionBar rather than as a local because this file has hit
--- Lua's limit of 200 locals.
--- @param targetToken CharacterToken
--- @param range number the ability's range, used when the arrow starts at the caster
--- @return nil|LuaTargetingMarkers ray
--- @return CharacterToken originToken where the arrow starts
function DrawSteelActionBar.MarkTargetArrow(targetToken, range)
    local originToken = ResolveArrowOrigin(g_currentAbility, g_token, targetToken)
    local proximityOrigin, proximityRange = DrawSteelActionBar.ProximityTargetingOrigin(g_currentAbility, g_token, targetToken)
    if proximityOrigin ~= nil then
        originToken = proximityOrigin
        range = proximityRange or range
    end
    local ray = dmhub.MarkLineOfSight(originToken, targetToken, originToken.properties:GetPierceWalls(), GetArrowColor(g_currentAbility, g_token, targetToken), EffectiveArrowRange(originToken, targetToken, range, g_currentAbility))
    if ray ~= nil then
        AddModifierLabelsToMarker(ray, g_token, targetToken, g_currentAbility, range, originToken, proximityOrigin ~= nil)
    end
    return ray, originToken
end

--After a proximity target is deselected, the targets that were measured from it are
--measured from another one and have lost their arrow. This draws a new arrow, from
--where each is now measured, for every chosen target left without one.
--Defined on DrawSteelActionBar rather than as a local because this file has hit
--Lua's limit of 200 locals.
function DrawSteelActionBar.RedrawProximityArrows()
    if g_token == nil or not g_token.valid or g_currentAbility == nil then
        return
    end
    local range = g_currentAbility:GetRange(g_token.properties, g_currentSymbols)
    for _, tokenid in ipairs(g_targetsChosen) do
        local hasArrow = false
        for key, _ in pairs(m_targetLineOfSightRays) do
            if string.ends_with(key, "-" .. tokenid) then
                hasArrow = true
                break
            end
        end
        local targetToken = dmhub.GetTokenById(tokenid)
        if not hasArrow and targetToken ~= nil and targetToken.valid then
            --The caster as the first target is measured from itself: there is no arrow to draw.
            local measuredFromItself = tokenid == g_token.charid and DrawSteelActionBar.ProximityTargetingOrigin(g_currentAbility, g_token, targetToken) == nil
            if not measuredFromItself then
                local ray, originToken = DrawSteelActionBar.MarkTargetArrow(targetToken, range)
                if ray ~= nil then
                    SetTargetLineOfSightRayForKey(string.format("%s-%s", originToken.charid, tokenid), ray)
                end
            end
        end
    end
end

--objects to mark line of sight.

--- @type nil|LuaTargetingMarkers
local m_markLineOfSight = nil

--- @type nil|CharacterToken
local m_markLineOfSightSourceToken = nil

--- @type nil|CharacterToken
local m_markLineOfSightToken = nil

--if m_markLineOfSight is set, it will be adopted as a persistent marking.
local function AdoptLineOfSightMark()
    --The hover arrow becomes a persistent ray, so the hover is over even though no
    --unhighlight fires (the cursor never left the token). The attack cross-section
    --belongs to the hover, so it goes now.
    CrossSection.ClearAttack()
    if m_markLineOfSight == nil then
        return
    end
    --Both tokens are assigned together with m_markLineOfSight.
    ---@cast m_markLineOfSightSourceToken -nil
    ---@cast m_markLineOfSightToken -nil
    SetTargetLineOfSightRayForKey(string.format("%s-%s", m_markLineOfSightSourceToken.charid, m_markLineOfSightToken.charid),
        m_markLineOfSight)
    m_markLineOfSight = nil
    m_markLineOfSightToken = nil
    m_markLineOfSightSourceToken = nil
end

local function ClearLineOfSightMark()
    --Before the early return: the diagram can outlive the arrow (a path that nils the
    --mark by hand leaves nothing for this to destroy, but the tooltip is still up).
    CrossSection.ClearAttack()
    --Same for a chain preview: a cast can end with the cursor still on its target.
    g_filterSightlines.ClearChainHover()
    if m_markLineOfSight == nil then
        return
    end

    m_markLineOfSight:Destroy()
    m_markLineOfSight = nil
    m_markLineOfSightToken = nil
    m_markLineOfSightSourceToken = nil
end

-- Casting Triggers.
--Assigned together with a non-empty m_castingTriggers, the only state it is read in.
--- @type table<string, boolean>
local m_castingTriggersCache = nil
local m_castingTriggers = nil
local m_castingTriggersOwnerPanel = nil


--- Applies checked improvement params, re-runs CalculateSpellTargeting
--- Rebuilds g_currentCostProposal from scratch so improvement resource costs are included.
--- Each param's registered apply() temporarily patches the ability
local function AppendImprovementCosts(costProposal)
    if g_token == nil or costProposal == nil then return end
    local resourceTable = dmhub.GetTable("characterResources")
    for _, entry in ipairs(m_activeImprovements) do
        if entry.checked then
            local costType = entry.mod:try_get("resourceCostType", "none")
            if costType ~= "none" then
                local looksym = g_token.properties:LookupSymbol{ability = g_currentAbility}
                local costAmt = tonumber(ExecuteGoblinScript(
                    entry.mod:try_get("resourceCostAmount", "1"),
                    looksym, 1)) or 1
                if costAmt > 0 then
                    local resourceId = cond(costType == "epic",
                        CharacterResource.epicResourceId,
                        g_token.properties.resourceid)
                    local resourceInfo = resourceTable[resourceId]
                    if resourceInfo ~= nil then
                        local creature = g_token.properties
                        local max = (resourceInfo.usageLimit == "global")
                            and CharacterResource.GetGlobalResource(resourceId)
                            or (creature:GetResources()[resourceId] or 0)
                        local usage = creature:GetResourceUsage(resourceId, resourceInfo.usageLimit)
                        local available = (max - usage) + resourceInfo:AllowResourceBelowZero(creature)
                        local canAfford = available >= costAmt
                        costProposal.canAfford = costProposal.canAfford and canAfford
                        costProposal.details[#costProposal.details + 1] = {
                            cost = resourceId,
                            quantity = costAmt,
                            canAfford = canAfford,
                            refreshType = resourceInfo.usageLimit,
                            paymentOptions = cond(canAfford,
                                {{resourceid = resourceId, quantity = costAmt}}, {}),
                            expendedOptions = cond(not canAfford,
                                {{resourceid = resourceId, quantity = costAmt}}, {}),
                        }
                    end
                end
            end
        end
    end
end

local ApplyImprovements = function()
    if g_token == nil or g_currentAbility == nil then return end

    -- Rebuild the base cost proposal, then append costs for each checked improvement.
    g_currentCostProposal = g_currentAbility:GetCost(g_token, g_currentSymbols)
    AppendImprovementCosts(g_currentCostProposal)

    -- Reset all improvement bonus fields so each call starts fresh.
    g_currentSymbols.abilityRangeBonus = nil
    g_currentSymbols.abilityRadiusBonus = nil
    g_currentSymbols.numtargetsoverride = nil
    g_currentSymbols._abilityTargetCountBonus = nil

    for _, entry in ipairs(m_activeImprovements) do
        if entry.checked then
            local looksym = g_token.properties:LookupSymbol{ability = g_currentAbility}
            for _, param in ipairs(entry.mod:try_get("params", {})) do
                local info = CharacterModifier.ImprovementParamsById[param.id]
                if info ~= nil and info.accumulate ~= nil and param.value ~= nil and param.value ~= "" then
                    local value = ExecuteGoblinScript(param.value, looksym, 0)
                    if value ~= 0 then
                        info.accumulate(g_currentAbility, value, g_token, g_currentSymbols)
                    end
                end
            end
        end
    end

    CalculateSpellTargeting()

    -- Re-fire maphover so point-placed AoE shapes (cube, cone, line, etc.) are
    -- redrawn immediately using the bonus values now in g_currentSymbols.
    if g_abilityController ~= nil then
        local data = g_abilityController.data
        if data.lastHoverLoc ~= nil then
            g_abilityController:FireEvent("maphover", data.lastHoverLoc, data.lastHoverPoint)
        end
    end
end

local ClearCastingTriggers = function()
    if m_castingTriggersOwnerPanel ~= nil and m_castingTriggersOwnerPanel.valid then
        m_castingTriggersOwnerPanel:FireEvent("clearCastingTriggers")
    end
    if m_castingTriggers == nil then
        return
    end

    for _, trigger in ipairs(m_castingTriggers) do
        local controllingToken = dmhub.GetTokenById(trigger.charid)
        if controllingToken ~= nil then
            controllingToken:ModifyProperties {
                description = "Clear casting trigger",
                undoable = false,
                execute = function()
                    controllingToken.properties:ClearAvailableTrigger(trigger)
                end,
            }
        end
    end

    m_castingTriggers = nil
    DrawSteelActionBar._castingTriggerCards.Refresh()
end

--Casting-trigger cards: a prompt this cast raised on ANOTHER creature the local
--user controls (Harmonize on a Troubadour while you cast with a second hero) is
--offered in the targeting controls. Otherwise it sits in that creature's trigger
--panel, which nobody can open mid-cast because selection is locked.
--Kept on a table, not in locals: this file's main chunk is at Lua's 200-local limit.
--- @class ActionBarCastingTriggerCards
--- @field panel nil|Panel The row of cards in the ability controller.
DrawSteelActionBar._castingTriggerCards = { panel = nil }

--- True if a casting trigger owned by this token should get a card in the local
--- user's cast controls. A Director does not get cards for heroes another player
--- owns: that player answers in their own trigger panel.
--- @param owner CharacterToken
--- @return boolean
function DrawSteelActionBar._castingTriggerCards.ShowsFor(owner)
    if not owner.canControlAsUser then
        return false
    end
    if dmhub.isDM and owner.playerControlled and owner.ownerId ~= dmhub.userid then
        return false
    end
    return true
end

--- Builds the card for one pending (or just used) casting trigger.
--- @param owner CharacterToken The creature the trigger belongs to.
--- @param trigger ActiveTrigger The live prompt on that creature.
--- @return Panel
function DrawSteelActionBar._castingTriggerCards.CreateCard(owner, trigger)
    local name = trigger:GetText() or ""
    local cost = trigger.heroicResourceCost
    local costText = ""
    if cost ~= nil and cost ~= 0 then
        costText = string.format(" (%d %s)", cost, owner.properties:GetHeroicResourceName())
    elseif (trigger.epicResourceCost or 0) ~= 0 then
        costText = string.format(" (%d)", trigger.epicResourceCost)
    end

    local used = trigger.triggered and true or false
    local triggerid = trigger.id
    local ownerid = owner.charid

    return gui.Panel{
        width = "auto",
        height = "auto",
        flow = "horizontal",
        halign = "center",
        valign = "center",
        hmargin = 4,
        gui.CreateTokenImage(owner, {
            width = 32,
            height = 32,
            halign = "left",
            valign = "center",
            rmargin = 4,
        }),
        gui.Button{
            classes = {cond(used, "selected")},
            width = "auto",
            minWidth = 140,
            hpad = 12,
            borderBox = true,
            text = cond(used, string.format("%s used", name), name .. costText),
            --The owner's full triggered-action card (cost, distance, trigger,
            --effect), as the character sheet shows it.
            hover = function(element)
                local tok = dmhub.GetTokenById(ownerid)
                local action = nil
                if tok ~= nil and tok.valid then
                    action = tok.properties:GetTriggeredActionInfo(name)
                end
                if action ~= nil then
                    element.tooltip = gui.TooltipFrame(action:Render{token = tok}, {width = 500, halign = "center", valign = "top", pad = 8})
                else
                    gui.Tooltip(string.format("%s's triggered action.", owner.name or name))(element)
                end
            end,
            press = function(element)
                if used then
                    return
                end
                local tok = dmhub.GetTokenById(ownerid)
                if tok == nil or not tok.valid then
                    return
                end
                --The same write the trigger panel's Activate makes: the cast's own
                --character watcher (refreshCharacters) then applies the trigger, and
                --the roll charges its owner when it completes.
                tok:ModifyProperties{
                    undoable = false,
                    description = "Trigger",
                    execute = function()
                        local live = (tok.properties:GetAvailableTriggers() or {})[triggerid]
                        if live == nil or live.triggered then
                            return
                        end
                        live.triggered = true
                        live.dismissed = live:DismissOnTrigger()
                        tok.properties:DispatchAvailableTrigger(live)
                    end,
                }
            end,
        },
    }
end

--- Rebuilds the cards from the cast's casting triggers. Cheap to call often: it
--- only rebuilds when the set of prompts or their used state changes.
function DrawSteelActionBar._castingTriggerCards.Refresh()
    local cards = DrawSteelActionBar._castingTriggerCards
    local panel = cards.panel
    if panel == nil or not panel.valid then
        return
    end

    local entries = {}
    local signature = {}
    if m_castingTriggers ~= nil and g_token ~= nil and g_token.valid then
        for _, castingTrigger in ipairs(m_castingTriggers) do
            local owner = dmhub.GetTokenById(castingTrigger.charid)
            if owner ~= nil and owner.valid and owner.charid ~= g_token.charid and cards.ShowsFor(owner) then
                local live = (owner.properties:GetAvailableTriggers() or {})[castingTrigger.id]
                if live ~= nil and (live.triggered or not live.dismissed) then
                    entries[#entries+1] = {owner = owner, trigger = live}
                    signature[#signature+1] = string.format("%s:%s", live.id, tostring(live.triggered))
                end
            end
        end
    end

    local key = table.concat(signature, ",")
    if panel.data.key == key then
        return
    end
    panel.data.key = key

    local children = {}
    for _, entry in ipairs(entries) do
        children[#children+1] = cards.CreateCard(entry.owner, entry.trigger)
    end
    panel.children = children
    panel:SetClass("collapsed", #children == 0)
end

--- The ability controller's row of casting-trigger cards.
--- @return Panel
function DrawSteelActionBar._castingTriggerCards.CreatePanel()
    local panel = gui.Panel{
        classes = {"collapsed"},
        width = "auto",
        height = "auto",
        flow = "horizontal",
        halign = "center",
        vmargin = 4,
        data = {
            key = "",
        },
    }
    DrawSteelActionBar._castingTriggerCards.panel = panel
    return panel
end

--- The caster's ability improvements that apply to this ability, each unchecked,
--- for the ability card's improvement pills.
--- @param casterToken nil|CharacterToken
--- @param ability ActivatedAbility
--- @return {mod: CharacterModifier, checked: boolean}[]
function DrawSteelActionBar.CollectAbilityImprovements(casterToken, ability)
    local result = {}
    if casterToken ~= nil then
        for _, activeMod in ipairs(casterToken.properties:GetActiveModifiers()) do
            if activeMod.mod.behavior == "abilityimprovement" then
                local improvMod = activeMod.mod
                local passes = true

                -- Keyword filter: if any keywords set, ability must have at least one match.
                local keywords = improvMod:try_get("keywords", {})
                local hasKeywords = false
                for _ in pairs(keywords) do hasKeywords = true; break end
                if hasKeywords then
                    local abilityMatch = false
                    for keyword, _ in pairs(keywords) do
                        if ability.keywords ~= nil and ability.keywords[keyword] then
                            abilityMatch = true
                            break
                        end
                    end
                    if not abilityMatch then passes = false end
                end

                -- Ability condition filter.
                if passes then
                    local abilityFilter = improvMod:try_get("abilityFilter", "")
                    if abilityFilter ~= "" then
                        local symbols = casterToken.properties:LookupSymbol{ability = ability}
                        passes = GoblinScriptTrue(ExecuteGoblinScript(abilityFilter, symbols, 1, "Ability improvement filter"))
                    end
                end

                if passes then
                    result[#result + 1] = {
                        mod = improvMod,
                        checked = false,
                    }
                end
            end
        end
    end
    return result
end

--Cost reducers (see ActivatedAbility.RegisterCostReducer): the ability card shows a
--pill for each reducer that applies to the cast. Pressing it puts the cast on hold for
--a map targeting step with the reducer's own ability (pick, Confirm), then reopens the
--ability with its heroic resource cost lowered. The reducer's price (e.g. minions
--dying) is paid once the ability resolves and pays, or earlier when a summon needs the room.
--Kept on a table, not in locals: this file's main chunk is at Lua's 200-local limit.
--- @class ActionBarCostReducers
--- @field choosing nil|{guid: string, state: table, states: CostReducerStates, confirmed: boolean} the targeting step in progress.
--- @field pending nil|{id: string, states: CostReducerStates} reducers to resolve when the reopened cast finishes.
DrawSteelActionBar._costReducers = { choosing = nil, pending = nil }

--- Whether this ability is affordable only because a reducer could lower its cost.
--- True when the heroic resource cost is the only thing the caster can't pay and the
--- reducers' best discount would cover it. Strict rules then let a player start it.
--- @param casterToken CharacterToken
--- @param ability ActivatedAbility
--- @param costInfo table the ability's cost, as GetCost returns it.
--- @return boolean covered
--- @return string|nil text the hint for the ability card, when covered.
function DrawSteelActionBar._costReducers.CanCover(casterToken, ability, costInfo)
    if #ActivatedAbility.CostReducers == 0 or costInfo.canAfford then
        return false
    end
    for _, entry in ipairs(costInfo.details or {}) do
        if not entry.canAfford and entry.cost ~= CharacterResource.heroicResourceId then
            return false
        end
    end
    local states = ActivatedAbility.CostReducerOffers(casterToken, ability)
    local most = ActivatedAbility.CostReducerDiscount(states, true)
    if most <= 0 then
        return false
    end
    --Only the heroic resource matters here: everything else was affordable above.
    for _, entry in ipairs(ability:GetCost(casterToken, { costdiscount = most }).details or {}) do
        if entry.cost == CharacterResource.heroicResourceId and not entry.canAfford then
            return false
        end
    end
    --The card's hint comes from the first reducer that can help.
    for _, state in ipairs(states) do
        if state.reducer.MaxDiscount(state) > 0 and state.reducer.needsText ~= nil then
            return true, state.reducer.needsText
        end
    end
    return true, "Reduce the cost to afford"
end

--- Starts a cast that the player can only afford with a reducer: goes straight to
--- the first useful reducer's targeting step. Escaping it cancels the whole cast.
--- @param states CostReducerStates the cast's reducer states.
function DrawSteelActionBar._costReducers.StartForced(states)
    states.forced = true
    for _, state in ipairs(states) do
        if state.reducer.MaxDiscount(state) > 0 then
            DrawSteelActionBar._costReducers.StartChoosing(state, states)
            return
        end
    end
end

--- Pressed on a reducer's pill: puts the cast on hold and starts the reducer's map
--- targeting step, starting from its current choices.
--- @param state table the reducer state whose pill was pressed.
--- @param states CostReducerStates all of the cast's reducer states, to reopen the cast with.
function DrawSteelActionBar._costReducers.StartChoosing(state, states)
    local casterToken = state.casterToken
    if casterToken == nil or not casterToken.valid then
        return
    end
    local chooser = state.reducer.ChooserAbility(state)
    if chooser == nil then
        return
    end

    local choosing = { guid = chooser.guid, state = state, states = states, confirmed = false }
    DrawSteelActionBar._costReducers.choosing = choosing
    --Remember the cast's mode and channeled amount: reopening it starts from mode 1.
    if g_currentAbility ~= nil then
        states.mode = g_currentSymbols.mode
        states.charges = g_currentSymbols.charges
    end
    if g_abilityController ~= nil then
        g_abilityController:FireEvent("cancelCasting")
    end
    gamehud.actionBarPanel:FireEventTree("invokeAbility", casterToken, chooser, {}, {
        --Runs when the step ends, by Confirm or by Escape. Reopen the ability on the
        --next frame, once the step's own cleanup has finished. Escaping a forced
        --step drops the cast: the player couldn't afford it without the reducer.
        oncancel = function()
            dmhub.Schedule(0.05, function()
                if mod.unloaded then
                    return
                end
                DrawSteelActionBar._costReducers.choosing = nil
                if states.forced and not choosing.confirmed then
                    return
                end
                DrawSteelActionBar._costReducers.Resume(states)
            end)
        end,
    }, { targets = state.reducer.Preset(state) })
end

--- True while ability is a reducer's targeting step. Targeting uses it to skip the
--- "cannot target objects" markers: only the reducer's own targets matter here.
--- @param ability nil|ActivatedAbility
--- @return boolean
function DrawSteelActionBar._costReducers.IsChooser(ability)
    local choosing = DrawSteelActionBar._costReducers.choosing
    return choosing ~= nil and ability ~= nil and ability.guid == choosing.guid
end

--- Called just before the action bar casts. When the cast is a reducer's targeting
--- step, hands the targets to the reducer instead of casting, and returns true.
--- @param ability ActivatedAbility the ability about to be cast.
--- @param targets AbilityTarget[]
--- @return boolean
function DrawSteelActionBar._costReducers.InterceptCast(ability, targets)
    local choosing = DrawSteelActionBar._costReducers.choosing
    if choosing == nil or not DrawSteelActionBar._costReducers.IsChooser(ability) then
        return false
    end
    choosing.state.reducer.SetChoices(choosing.state, targets)
    choosing.confirmed = true
    return true
end

--- Reopens the held ability after a targeting step, the way the action bar menu opens
--- it, with its pills showing the choices and the cost lowered.
--- @param states CostReducerStates the cast's reducer states.
function DrawSteelActionBar._costReducers.Resume(states)
    local first = states[1]
    if first == nil or g_abilityController == nil then
        return
    end
    local casterToken = first.casterToken
    local ability = first.ability
    if casterToken == nil or not casterToken.valid then
        return
    end

    --The discount rides along in the cast's symbols. The id lets the finished cast find
    --these reducers again, so the chosen minions die only once it has paid.
    local id = dmhub.GenerateGuid()
    DrawSteelActionBar._costReducers.pending = { id = id, states = states }
    local symbols = {
        costreducerid = id,
        costdiscount = ActivatedAbility.CostReducerDiscount(states),
        costforced = states.forced == true,
        charges = states.charges,
    }

    CharacterPanel.DisplayAbility(casterToken, ability, {})
    m_activeImprovements = DrawSteelActionBar.CollectAbilityImprovements(casterToken, ability)
    CharacterPanel.HighlightAbilitySection{
        ability = ability,
        caster = casterToken,
        section = "target",
        improvements = m_activeImprovements,
        reducers = states,
    }
    --The targeting step can leave nothing selected, and a cast with no caster stops
    --silently. Push the caster, as an invoke does; ending the cast pops it.
    PushCasterToken(casterToken)
    if g_actionBar ~= nil then
        g_actionBar:FireEvent("refresh")
    end
    g_abilityController:FireEventTree("beginCasting", ability, { fromui = true, symbols = symbols })
    --Put back the mode the player had picked (e.g. Call Forth's All Other Minions).
    if (states.mode or 1) ~= 1 then
        g_abilityController:FireEvent("selectCastMode", states.mode)
    end
end

--- How many of the caster's minions this cast's reducers will remove (e.g. minions
--- picked to be sacrificed), or 0 when the cast has no reducers waiting on it.
--- @param symbols nil|table the cast's symbols.
--- @return number
function DrawSteelActionBar._costReducers.MinionsLeaving(symbols)
    local pending = DrawSteelActionBar._costReducers.pending
    if pending == nil or symbols == nil or symbols.costreducerid ~= pending.id then
        return 0
    end
    local count = 0
    for _, state in ipairs(pending.states) do
        if state.reducer.MinionsRemoved ~= nil then
            count = count + state.reducer.MinionsRemoved(state)
        end
    end
    return count
end

--- Under strict rules, a player who started an ability they could only afford with a
--- reducer can't cast it until their choices bring the cost within reach.
--- @param casterToken nil|CharacterToken
--- @param cost nil|table the cast's cost proposal.
--- @param symbols nil|table the cast's symbols.
--- @return boolean
function DrawSteelActionBar._costReducers.BlocksCast(casterToken, cost, symbols)
    if symbols == nil or not symbols.costforced or cost == nil or not StrictActionEconomyEnforced() then
        return false
    end
    for _, entry in ipairs(cost.details or {}) do
        if entry.cost == CharacterResource.heroicResourceId and not entry.canAfford then
            if casterToken ~= nil and casterToken.valid and casterToken.properties ~= nil then
                casterToken.properties:FloatLabel("Can't afford it yet", "#ff8822ff")
            end
            return true
        end
    end
    return false
end

--- Takes the reducers waiting on this cast (set by Resume), if this is that cast.
--- Returns the two hooks the action bar's Cast passes along:
---  resolveNow: pays the reducers' price straight away (e.g. kills the sacrificed
---    minions). A summon calls it before counting minions, so the ones being
---    sacrificed don't take up room under the minion limit. Runs once; nil when
---    there is nothing to resolve.
---  onFinish: a finish handler that pays the price once the cast has resolved and
---    paid, unless resolveNow already did. When resolveNow has not run, a cast
---    cancelled before it pays resolves nothing.
--- @param ability nil|ActivatedAbility the ability being cast.
--- @param symbols nil|table the cast's symbols.
--- @return {resolveNow: nil|fun(), onFinish: fun(ability: ActivatedAbility, casterToken: CharacterToken, options: table)}
function DrawSteelActionBar._costReducers.TakePending(ability, symbols)
    local pending = DrawSteelActionBar._costReducers.pending
    if ability == nil or pending == nil or symbols == nil or symbols.costreducerid ~= pending.id then
        return { resolveNow = nil, onFinish = function() end }
    end
    DrawSteelActionBar._costReducers.pending = nil

    local resolved = false
    local function ResolveAll()
        if resolved or mod.unloaded then
            return
        end
        resolved = true
        for _, state in ipairs(pending.states) do
            local ok, err = pcall(state.reducer.Resolve, state)
            if not ok then
                print("CostReducer:: resolve failed:", state.reducer.id, err)
            end
        end
    end

    local function ResolveNow()
        local MAX_WAIT_SECONDS = 2
        local POLL_SECONDS = 0.05
        ResolveAll()
        --The price can take a moment to take effect, so inside a cast wait up to 2 seconds
        --for each reducer to report it is done, before the summon counts minions.
        if not dmhub.inCoroutine then
            return
        end
        local waited = 0
        while waited < MAX_WAIT_SECONDS do
            local done = true
            for _, state in ipairs(pending.states) do
                if state.reducer.Resolved ~= nil and not state.reducer.Resolved(state) then
                    done = false
                end
            end
            if done then
                return
            end
            coroutine.yield(POLL_SECONDS)
            waited = waited + POLL_SECONDS
        end
    end

    local function OnFinish(_, _, options)
        if resolved then
            return
        end
        --Only a cast that went ahead and paid counts. Escaping early (e.g. cancelling
        --a targeting step before anything happens) never pays.
        if options == nil or options.abort or not (options.pay or options.alreadyPaid) then
            return
        end
        --Start after this cast's own cleanup has finished.
        dmhub.Schedule(0.1, ResolveAll)
    end

    return { resolveNow = ResolveNow, onFinish = OnFinish }
end




--guards against a single physical click on stacked object tokens (wall voxel
--columns) being dispatched once per overlapping token: {time, key}, where key
--identifies the tile and time is the frame timestamp of the last object add.
local m_objectClickGuard = nil

local function CreateTargetInfo(spell)
    local targetInfo = {
        type = string.lower(spell.typeName),
        guid = dmhub.GenerateGuid(),
        action = spell,
        execute = function(targetToken, info) --info has {targetEffect = {list of effect panels}}
            --Target reticules only exist while a cast is being targeted.
            ---@cast g_token -nil
            ---@cast g_currentAbility -nil
            -- Squad coordinated strike: clicking a squad minion arms a lock for
            -- that minion (click again to disarm); the next enemy click locks
            -- the pair, making that minion the creature's main attacker.
            -- Clicking a target with no minion armed is normal, auto-assigned
            -- targeting (falls through below).
            if SquadStrikeActive() then
                if SquadIsActiveMinionToken(targetToken) then
                    if g_squadPendingLockMinion ~= nil and g_squadPendingLockMinion.charid == targetToken.charid then
                        g_squadPendingLockMinion = nil
                    else
                        g_squadPendingLockMinion = targetToken
                    end
                    CalculateSpellTargeting()
                    return
                elseif g_squadPendingLockMinion ~= nil then
                    local locksOnTarget = ActivatedAbility.LockSquadTargetingPair(g_squadPendingLockMinion, targetToken)
                    g_squadPendingLockMinion = nil

                    --Adopt the hover preview arrow (drawn from the armed
                    --minion, with its Locked label) as the persistent ray for
                    --this pairing so it doesn't flicker on recompute.
                    AdoptLineOfSightMark()

                    -- Make sure the creature has a target slot for each lock
                    -- aimed at it.
                    local slots = 0
                    for _, id in ipairs(g_targetsChosen) do
                        if id == targetToken.id then
                            slots = slots + 1
                        end
                    end
                    while slots < locksOnTarget do
                        g_targetsChosen[#g_targetsChosen + 1] = targetToken.id
                        if g_firstTarget == nil then
                            g_firstTarget = targetToken.id
                        end
                        slots = slots + 1
                    end

                    CalculateSpellTargeting()
                    return
                end
            end

            -- Stacked object tokens (wall voxel columns): the engine dispatches a
            -- single physical click to EVERY overlapping token's reticule, so one
            -- click on a 2-high wall column arrives here once per cube. Swallow
            -- ALL duplicate dispatches for the same tile within the same frame --
            -- unconditionally, or the duplicate dispatch for a token the first
            -- dispatch just selected would toggle it straight back off. When the
            -- clicked token is unselected, redirect the click to the TOPMOST
            -- not-yet-chosen voxel on the tile (clicking again on a later frame
            -- selects the next cube down, and deselect clicks on a fully-chosen
            -- column fall through to the toggle path). The synthetic deselect
            -- click fired by the over-cap swap below is unaffected: it targets a
            -- tile that was not clicked this frame, so the guard passes it.
            if targetToken.isObject then
                local loc = targetToken.loc
                if loc ~= nil then
                    local clickKey = string.format("%d,%d,%d", loc.x, loc.y, loc.floor)
                    local now = dmhub.Time()
                    if m_objectClickGuard == nil or m_objectClickGuard.time ~= now then
                        m_objectClickGuard = { time = now, keys = {} }
                    end
                    if m_objectClickGuard.keys[clickKey] then
                        return
                    end
                    m_objectClickGuard.keys[clickKey] = true

                    if not list_contains(g_targetsChosen, targetToken.id) then
                        local voxelFloor = game.currentMap:GetFloorFromLoc(loc)
                        local voxels = voxelFloor ~= nil and voxelFloor:GetWallVoxelsAt(loc) or nil
                        if voxels ~= nil and #voxels > 0 then
                            for i = #voxels, 1, -1 do
                                local targetable = voxels[i]:GetComponent("Targetable")
                                if targetable ~= nil and targetable.properties ~= nil then
                                    local voxelToken = dmhub.LookupToken(targetable.properties)
                                    if voxelToken ~= nil and voxelToken.valid and not list_contains(g_targetsChosen, voxelToken.charid) then
                                        targetToken = voxelToken
                                        break
                                    end
                                end
                            end
                        end
                    end
                end
            end

            --An object marked only to say why this ability can't target it: hovering shows
            --the reason, and a click does nothing, even for the Director.
            if targetToken.sheet ~= nil and targetToken.sheet.data.targetBlocked == true
                and not list_contains(g_targetsChosen, targetToken.id) then
                return
            end

            -- Strict-targeting: players cannot select invalid targets (out of
            -- range, forbidden, etc). The reticule still lights up with the
            -- invalid styling so they get feedback on why, but the click is
            -- ignored, and the arrow's reason label flashes red for emphasis.
            -- Directors bypass this.
            if (not dmhub.isDM) and dmhub.GetSettingValue("strict:targeting") then
                -- A target already chosen can always be clicked again to deselect it, so a
                -- player can drop one that became invalid after they picked it.
                if targetToken.sheet ~= nil and targetToken.sheet.data.targetValid == false
                    and not (list_contains(g_targetsChosen, targetToken.id)
                        and not spell:CanTargetAdditionalTimes(g_token, g_currentSymbols, g_targetsChosen, targetToken)) then
                    if m_markLineOfSight ~= nil and m_markLineOfSightToken == targetToken then
                        m_markLineOfSight:FlashLabels()
                    else
                        local key = string.format("%s-%s", g_token.charid, targetToken.charid)
                        local ray = m_targetLineOfSightRays[key]
                        if ray ~= nil then
                            ray:FlashLabels()
                        end
                    end
                    return
                end
            end

            --A burst hits everyone in its area, and the caster is the only token with a
            --reticule, so clicking them confirms the cast the way the Confirm button does.
            if g_currentAbility.targetType == 'all' and g_abilityController ~= nil then
                g_abilityController:FireEvent("mappress")
                return
            end

            --The caster is added when the ability is cast, so clicking them does nothing.
            if g_currentAbility.forceCasterTarget and targetToken.id == g_token.charid then
                return
            end

            local exists = list_contains(g_targetsChosen, targetToken.id)

            for i, effect in ipairs(info.targetEffect or {}) do
                effect:SetClass('target-selected', true)
                effect:SetClass('two', false)
                effect:SetClass('three', false)
            end
            if not exists then
                -- Enforce the target cap at selection time. Normally reaching the
                -- cap auto-casts so this is unreachable, but abilities with a
                -- promptOverride (e.g. invoked manipulate_targets picks) wait for
                -- an explicit Confirm instead of auto-casting, so extra clicks
                -- land here: swap out the most recent selection by re-dispatching
                -- a click on it (which runs the deselect path and clears its
                -- styling), keeping the selection within the cap.
                local maxTargets = g_currentAbility:GetNumTargets(g_token, g_currentSymbols)
                print("TARGET:: add", targetToken.id, "ability =", g_currentAbility.name, "chosen =", #g_targetsChosen, "max =", tostring(maxTargets), "(", type(maxTargets), ")")
                if type(maxTargets) == "number" and maxTargets >= 1 and #g_targetsChosen >= maxTargets then
                    print("TARGET:: at capacity; swapping out most recent selection")
                    local lastId = g_targetsChosen[#g_targetsChosen]
                    local lastToken = dmhub.GetTokenById(lastId)
                    if lastToken ~= nil and lastToken.valid and lastToken.sheet ~= nil then
                        lastToken.sheet:FireEvent("tokenClick")
                    end
                    while #g_targetsChosen >= maxTargets do
                        table.remove(g_targetsChosen)
                    end
                    if g_firstTarget ~= nil and not list_contains(g_targetsChosen, g_firstTarget) then
                        g_firstTarget = g_targetsChosen[1]
                    end
                end

                g_targetsChosen[#g_targetsChosen + 1] = targetToken.id
                g_manualTargetChosen = true
                if g_firstTarget == nil then
                    g_firstTarget = targetToken.id
                end

                AdoptLineOfSightMark()
            else
                if spell:CanTargetAdditionalTimes(g_token, g_currentSymbols, g_targetsChosen, targetToken) then
                    g_targetsChosen[#g_targetsChosen + 1] = targetToken.id
                    g_manualTargetChosen = true
                    local ntargets = 0
                    for _, tokenid in ipairs(g_targetsChosen) do
                        if tokenid == targetToken.id then
                            ntargets = ntargets + 1
                        end
                    end

                    for i, effect in ipairs(info.targetEffect or {}) do
                        effect:SetClass('two', ntargets >= 2)
                        effect:SetClass('three', ntargets >= 3)
                    end
                else
                    --A proximity target's arrows to later picks start at it, so they go too.
                    --RedrawProximityArrows below gives the remaining targets new arrows.
                    RemoveLineOfSightRaysForToken(targetToken.id, spell.proximityTargeting)
                    local newTargetsChosen = {}
                    for _, tokenid in ipairs(g_targetsChosen) do
                        if tokenid ~= targetToken.id then
                            newTargetsChosen[#newTargetsChosen + 1] = tokenid
                        end
                    end
                    g_targetsChosen = newTargetsChosen

                    if g_firstTarget == targetToken.id then
                        g_firstTarget = g_targetsChosen[1]
                    end
                    if spell.proximityTargeting then
                        DrawSteelActionBar.RedrawProximityArrows()
                        --The hover arrow on this token was drawn from its old origin. Draw it
                        --again, or clicking the token once more would keep the wrong arrow.
                        if m_markLineOfSightToken == targetToken and g_abilityController ~= nil then
                            g_abilityController:FireEvent("highlightTargetToken", targetToken)
                        end
                    end
                    for i, effect in ipairs(info.targetEffect or {}) do
                        effect:SetClass('target-selected', false)
                    end
                end
            end

            CalculateSpellTargeting()
        end,
    }

    return targetInfo
end

--functionality to mark radiuses.
local g_radiusMarkers = {}

--Strict movement: the exact set of legal forced-move destination tiles, captured from
--the SAME data the forced-move movement radius is drawn from (g_token:CalculateMovementPerimeter
--with the identical args passed to MarkMovementRadius). Keyed by loc.xyfloorOnly.str. nil when
--no forced-move (straightline) targeting is active. Used to confine targeting to the drawn tiles.
local g_forcedMoveLegalLocs = nil

--One-shot guard so the "needs a C# build" warning prints at most once per session.
local g_warnedPerimeterMissing = false

local AddCustomAreaMarker = function(locs, color)
    g_radiusMarkers[#g_radiusMarkers + 1] = dmhub.MarkLocs {
        locs = locs,
        color = color,
    }
end

local AddRadiusMarker = function(locOverride, radius, color, filterFunction)
    --An effectively-unlimited range (the content convention is 999, e.g. the
    --invoked "Forced Free Strike"/"Forced Signature Ability" helpers) would
    --mark every tile on the map. On a large or void map the CalculateShape
    --call, the per-loc Lua filter loop, and MarkLocs below then run over
    --millions of tiles and freeze the app for tens of seconds ("Codex.exe is
    --not responding") the moment the prompt arms. The ring would cover
    --everything anyway, so draw nothing for such ranges.
    if radius ~= nil and radius > 100 * dmhub.unitsPerSquare then
        print(string.format("MovementRadius:: SKIP radius marker for effectively-unlimited radius %s", tostring(radius)))
        return
    end

    --Only called while targeting a cast, when g_token is the caster.
    ---@cast g_token -nil
    local tokenCasting = g_token
    if g_currentAbility ~= nil then
        tokenCasting = g_currentAbility:GetRangeSource(g_token)
    end


    local locs = tokenCasting.locsOccupying

    if locOverride ~= nil then
        if type(locOverride) == "table" then
            locs = locOverride
        else
            locs = { locOverride }
        end
    end


    local shape = dmhub.CalculateShape {
        shape = "radiusfromcreature",
        token = tokenCasting,
        radius = radius,
        locOverride = locs,
    }

    local locs = shape.locations
    if filterFunction ~= nil then
        local newLocs = {}
        for _, loc in ipairs(locs) do
            if filterFunction(loc) then
                newLocs[#newLocs + 1] = loc
            end
        end

        locs = newLocs
    end

    g_radiusMarkers[#g_radiusMarkers + 1] = dmhub.MarkLocs {
        locs = locs,
        color = color,
    }
end

--- Highlight the squares an explicit targeting whitelist (_tmp_restrictLocs) offers on floors
--- OTHER than the caster's, and report whether any were drawn.
---
--- The normal highlight is a radius built around the caster and filtered down to the whitelist,
--- which can only ever produce squares on the caster's own floor: CalculateShape's
--- "radiusfromcreature" anchors to the caster's occupied squares and ignores targetFloorIndex,
--- so an off-floor square is never in the set being filtered. The whitelist is already the
--- exact set of legal squares, so those floors are marked directly instead of enumerating and
--- filtering a radius that cannot reach them.
---
--- Used by the portal emergence picker in Draw Steel Ability Behaviors/AbilityRelocateAura.lua,
--- whose portal network spans floors. Abilities with no whitelist are unaffected.
--- @return nil
local function MarkOffFloorWhitelist()
    if g_currentAbility == nil or g_token == nil or (not g_token.valid) then
        return
    end

    local restrictLocs = g_currentAbility:try_get("_tmp_restrictLocs")
    if restrictLocs == nil then
        return
    end

    local offFloor = {}
    for _, loc in ipairs(restrictLocs) do
        if loc.floor ~= g_token.floorIndex then
            offFloor[#offFloor + 1] = loc
        end
    end

    if #offFloor == 0 then
        return
    end

    g_radiusMarkers[#g_radiusMarkers + 1] = dmhub.MarkLocs {
        locs = offFloor,
        color = "white",
    }
end

local function ClearRadiusMarkers()
    for i, marker in ipairs(g_radiusMarkers) do
        marker:Destroy()
    end

    g_radiusMarkers = {}
    g_forcedMoveLegalLocs = nil
end

--Distance in tiles from the casting token to a tile (min over the squares the
--token occupies, so size > 1 tokens measure from their nearest edge). Used to
--slice tiered targeting rings into annuli.
local function DistanceFromCasterInTiles(loc)
    --Only called while targeting a cast, when g_token is the caster.
    ---@cast g_token -nil
    local tokenCasting = g_token
    if g_currentAbility ~= nil then
        tokenCasting = g_currentAbility:GetRangeSource(g_token)
    end

    local best = nil
    for _, occLoc in ipairs(tokenCasting.locsOccupying) do
        local dist = occLoc:DistanceInTiles(loc)
        if best == nil or dist < best then
            best = dist
        end
    end

    return best or 0
end

--Strict movement: capture the EXACT legal forced-move destination tiles into
--g_forcedMoveLegalLocs (keyed by loc.xyfloorOnly.str), using the SAME range + args
--passed to MarkMovementRadius. CalculateMovementPerimeter runs the identical engine
--computation that draws the radius, so the legal set and the highlighted radius can
--never disagree -- no separate/duplicated targeting algorithm. Call this right after
--each movement-radius draw for an ability move (forced or not), including the redraw
--after each waypoint. pcall-guarded: if the engine method is missing (Lua
--reloaded before the C# build), leave the set nil and fall open instead of erroring.
local function CaptureForcedMoveLegalLocs(token, range, radiusArgs)
    local ok, perim = pcall(function() return token:CalculateMovementPerimeter(range, radiusArgs) end)
    if ok and type(perim) == "table" then
        local set = {}
        for _, perimLoc in ipairs(perim) do
            set[perimLoc.xyfloorOnly.str] = true
        end
        g_forcedMoveLegalLocs = set
    else
        g_forcedMoveLegalLocs = nil
        if not ok and not g_warnedPerimeterMissing then
            g_warnedPerimeterMissing = true
            print("[STRICTMOVE] CalculateMovementPerimeter unavailable (needs a C# build); forced-move enforcement is OFF until the engine is rebuilt.")
        end
    end
end


local g_currentCostProposal = nil

local g_targetInfo = nil

local function RemoveTokenTargeting()
    if g_targetInfo == nil then
        return
    end

    for _, token in ipairs(dmhub.allTokensIncludingObjects) do
        if token.valid and token.sheet ~= nil and token.sheet.data.targetInfo == g_targetInfo then
            token.sheet:FireEvent("untarget")
            token.sheet.data.targetInfo = nil
        end
    end

    g_targetInfo = nil
end


--- True when strict forced-movement enforcement should currently apply. The
--- "Strictly Enforce Ability Movement Rules" game setting must be on, and the actor must be
--- a PLAYER -- OR a GM who is currently viewing the world as a player (Show Token
--- Vision, or logged in as a token). Plain GM view is exempt, matching
--- strict:resources / strict:targeting. The token-vision/logged-in-as cases let the
--- rules be exercised and tested from the player's perspective.
--- @return boolean
local function ForcedMoveEnforcementActive()
    if not dmhub.GetSettingValue("strict:movement") then
        return false
    end
    if not dmhub.isDM then
        return true
    end
    return dmhub.tokenVision ~= nil or dmhub.tokensLoggedInAs ~= nil
end

--- Strict movement: true when a player picks a square outside the drawn radius for a
--- forced move (push, pull, slide) or a move or shift granted by an ability (pathfind,
--- vacated targeting, e.g. Dramatic Reversal's "shift 1"). Other targeting is never
--- rejected. Enforcement must be active (see ForcedMoveEnforcementActive). The legal-tile
--- set (g_forcedMoveLegalLocs) is captured from the exact same engine computation that
--- draws the radius, so "what you can target" matches "what is highlighted" tile-for-tile.
--- When the caller rejects a loc it suppresses the preview arrow / "Click to Confirm"
--- text and ignores the click. If the legal set is unavailable (forced-move radius not
--- computed, or the engine method is missing pre-build) we fall OPEN -- do not constrain --
--- so targeting keeps working rather than blocking everything.
--- @param targetingType nil|string
--- @param loc nil|Loc
--- @return boolean
local function MoveTargetLocRejected(targetingType, loc)
    if targetingType ~= "straightline" and targetingType ~= "pathfind" and targetingType ~= "vacated" then
        return false
    end
    if not ForcedMoveEnforcementActive() then
        return false
    end
    if g_forcedMoveLegalLocs == nil then
        return false
    end
    if loc == nil then
        return true
    end
    --Clicking the last waypoint again is how a multi-step move finishes, so never block it.
    if targetingType ~= "straightline" and #m_positionTargetsChosen > 0 then
        local lastLoc = m_positionTargetsChosen[#m_positionTargetsChosen].loc
        if lastLoc ~= nil and lastLoc.x == loc.x and lastLoc.y == loc.y then
            return false
        end
    end
    return g_forcedMoveLegalLocs[loc.xyfloorOnly.str] ~= true
end

--- MarkMovementArrow options for a straight-line move by g_token with the current ability
--- (targeting "straightline", "straightpath" or "straightpathignorecreatures"). They are the
--- options the real move passes to Move (ActivatedAbility:RelocateMoveOptions), and with a
--- movement type the engine knows (a willing Direct Path move is a "walk") MarkMovementArrow
--- plans the line with the real move's own planner, so the hover arrow and the Direct Path
--- highlight show where the creature ends up. Known difference from the real move: flight
--- altitude is not sent.
--- Lives on the module table because this file's main chunk is at Lua's 200-local limit.
--- @param targetingType string
--- @return table options, boolean hasCharge true when charge-jump options were merged in
function DrawSteelActionBar.StraightMoveArrowOptions(targetingType)
    ---@cast g_token -nil
    ---@cast g_currentAbility -nil
    local movementType = g_currentAbility:GetMovementType(g_token, g_currentSymbols)
    --Teleports, jumps and relocates are not walked or pushed along the line by the cast.
    if movementType == "teleport" or movementType == "relocate" or movementType == "jump" then
        movementType = nil
    end
    local options = g_currentAbility:RelocateMoveOptions(g_token, g_currentSymbols, movementType)
    local chargeOptions = g_currentAbility:GetChargeJumpOptions(g_token, g_currentSymbols, g_abilities)
    if chargeOptions ~= nil then
        for key, value in pairs(chargeOptions) do
            options[key] = value
        end
    end
    return options, chargeOptions ~= nil
end

--- The line the prompt adds when an invoked ability that targets creatures (the strike a
--- rush or charge makes after moving) has no creature it may target and none chosen.
--- nil when there is at least one, or for any other prompt.
--- @param ability ActivatedAbility
--- @param symbols table
--- @param potentialTargetTokens CharacterToken[] the tokens CalculateSpellTargetFocusing armed
--- @param chosenCount integer
--- @return nil|string
function DrawSteelActionBar.NoValidTargetPromptHint(ability, symbols, potentialTargetTokens, chosenCount)
    if symbols.invoked ~= true or ability.targetType ~= "target" or chosenCount > 0 then
        return nil
    end
    for _, tok in ipairs(potentialTargetTokens or {}) do
        if tok.valid and tok.sheet ~= nil and tok.sheet.data.targetValid then
            return nil
        end
    end
    return string.format(tr("No creature is in reach. Choose Skip to end %s."), ability.name)
end

--- True for a "Direct Path" move: a straight-path move to a chosen space (e.g. Charge).
--- @param ability ActivatedAbility
--- @return boolean
function DrawSteelActionBar.IsDirectPathMove(ability)
    local targetingType = ability:try_get("targeting", "direct")
    return (targetingType == "straightpath" or targetingType == "straightpathignorecreatures")
        and (ability.targetType == "emptyspace" or ability.targetType == "anyspace")
end

--- For a "Direct Path" move (see IsDirectPathMove), returns a predicate that is true only
--- for squares the straight move actually reaches. The plain range circle also lights
--- squares behind walls or blockers, where the move would stop short. The predicate takes
--- the square the mover's corner lands on, so shift a large creature's centre square first
--- (TeleportAnchorLoc). Returns nil for any other move, or for very long ranges where
--- testing every square would stall the client.
--- @param range nil|number the ability's range in native units
--- @return nil|fun(loc: Loc): boolean
function DrawSteelActionBar.StraightPathReachFilter(range)
    if g_currentAbility == nil or g_token == nil or (not g_token.valid) then
        return nil
    end
    if not DrawSteelActionBar.IsDirectPathMove(g_currentAbility) then
        return nil
    end
    --Each square in range gets its own path test: 12 squares is about 625 of them.
    --Longer ranges skip the check and show the plain circle.
    local maxReachTestSquares = 12
    if range == nil or range > maxReachTestSquares * dmhub.unitsPerSquare then
        return nil
    end

    local token = g_token
    local options, hasCharge = DrawSteelActionBar.StraightMoveArrowOptions(g_currentAbility:try_get("targeting", "direct"))
    --Test each square with its own hidden arrow so the arrow under the mouse isn't redrawn.
    options.separate = true
    --Tier rings can ask about the same square more than once; remember each answer.
    local reachedBySquare = {}
    return function(loc)
        local known = reachedBySquare[loc.str]
        if known ~= nil then
            return known
        end
        local reached = false
        local info = token:MarkMovementArrow(loc, options)
        ---@cast info nil|{path: LuaPath, marker: nil|LuaMultiObjectReference, collideWith: nil|CharacterToken[], bounceCollisions: nil|{speed: number, collideWith: CharacterToken[], destination: Loc}[], validCharge: nil|boolean}
        if info ~= nil then
            if info.marker ~= nil then
                info.marker:Destroy()
            end
            local dest = info.path ~= nil and info.path.destination or nil
            reached = dest ~= nil and dest.x == loc.x and dest.y == loc.y
                and ((not hasCharge) or info.validCharge == true)
        end
        reachedBySquare[loc.str] = reached
        return reached
    end
end


local g_castingEmoteSet = nil

local g_castButton
local g_skipButton
local g_castMessage
local g_castMessageContainer
local g_tokenSelectionContainer

local g_castModesPanel
local g_forcedMovementTypePanel

--- Panel that hosts all registered DrawSteelActionBar cast controls (e.g. Acolyte's Invoke toggle).
--- @type nil|Panel
local g_castControlsPanel = nil

--- Per-cast state shared between a cast control's render/onCommit/onResolve callbacks.
--- Reset on each beginCasting. Each control may mutate this freely.
--- @type table
local g_castControlState = {}

--- The cast controls (filtered to those whose appliesTo returns true) that are active
--- for the currently-targeting ability. Captured at beginCasting and consumed by
--- onCommit/onResolve at the right lifecycle points so registration changes mid-cast
--- can't desync the lifecycle.
--- @type DrawSteelActionBarCastControl[]
local g_activeCastControls = {}


--- @type nil|function
local m_allowedAltitudeCalculator

--- Which altitude-control flavor is active.
---  nil        = controller is collapsed (no altitude control needed)
---  "movement" = forced-movement targeting; uses m_allowedAltitudeCalculator for min/max
---  "cube"     = cube AoE; default is "On Ground" (track hovered tile altitude), or a fixed altitude
--- @type nil|string
local m_altitudeMode

--- True while the cast is picking a teleport destination square: the creature
--- being moved is g_token (a relocate always moves its own caster).
--- @return boolean
function DrawSteelActionBar.IsTeleportPick()
    local ability = g_currentAbility
    if ability == nil or g_token == nil or m_allowedAltitudeCalculator == nil then
        return false
    end
    if ability.targetType ~= "emptyspace" and ability.targetType ~= "anyspace" then
        return false
    end
    if ability:try_get("targeting", "direct") ~= "direct" then
        return false
    end
    return ability:GetMovementType(g_token, g_currentSymbols) == "teleport"
end

--- True when the hovered/clicked square is beyond the ability's range for a direct
--- space pick (emptyspace, emptyspacefriend, anyspace): e.g. a teleport destination or
--- the pillar square of Ripples in the Earth. The engine shape does not enforce range,
--- so without this any square on the map could be picked.
--- @param loc nil|Loc
--- @return boolean
function DrawSteelActionBar.DirectSpaceOutOfRange(loc)
    local ability = g_currentAbility
    if loc == nil or ability == nil or g_token == nil then
        return false
    end
    local targetType = ability.targetType
    if targetType ~= "emptyspace" and targetType ~= "emptyspacefriend" and targetType ~= "anyspace" then
        return false
    end
    --A casterLocOverride measures range from another square, which this check doesn't model.
    if ability:try_get("targeting", "direct") ~= "direct" or ability:try_get("casterLocOverride") ~= nil then
        return false
    end
    local range = ability:GetRange(g_token.properties, g_currentSymbols)
    return ability:GetRangeSource(g_token):Distance(loc) > range
end

--- The loc a teleport or straight-move pick lands the mover on for the hovered loc.
--- An odd-sized large creature is aimed by its centre square but anchored on its
--- south-west square (a map click shifts the same way before casting); altitude is kept.
--- @param mover CharacterToken
--- @param loc Loc
--- @return Loc
function DrawSteelActionBar.TeleportAnchorLoc(mover, loc)
    local dims = mover.creatureDimensions.x
    if dims > 1 and dims % 2 == 1 then
        local altitude = loc.altitude
        for i = 3, dims, 2 do
            loc = loc.west.south
        end
        loc = loc:WithAltitude(altitude)
    end
    return loc
end

--- Why `mover` can't teleport to `loc` (its anchor loc, at the landing altitude),
--- or nil when it can. A teleporting creature needs line of effect from where it
--- stands to the space its body will fill, measured with the altitude-aware
--- targeting, so a creature at the bottom of a pit can't reach the ground set
--- back from the rim. The Line Of Effect Limit attribute (e.g. Dazzled) caps it.
--- The second result is how far (0-1) along the line it stops, for the arrow.
--- @param mover CharacterToken
--- @param loc Loc
--- @return nil|string reason
--- @return number obstructionDist
function DrawSteelActionBar.TeleportLineOfEffectFailReason(mover, loc)
    local info = mover:GetLineOfSightToSpaceInfo(loc, mover.properties:GetPierceWalls())
    if info.cover == 0 then
        return DrawSteelActionBar.NoLineOfEffectText(info.description), info.obstructionDist
    end

    local limit = mover.properties:CalculateNamedCustomAttribute("Line Of Effect Limit") or 0
    if limit > 0 then
        local distSquares = math.max(mover:Distance(loc) / dmhub.unitsPerSquare, math.abs(loc.altitude - mover.loc.altitude))
        if distSquares > limit then
            return "Beyond Line of Effect", limit / distSquares
        end
    end

    return nil, 1
end

--- The default landing altitude for a teleport pick at the hovered `loc`: the
--- lowest altitude in [minAltitude, maxAltitude] the mover has line of effect
--- to. When the ground is out of sight but the air above it is not, the
--- creature lands in the air and falls. nil when this is not a teleport pick or
--- no altitude in the column can be reached.
--- @param loc Loc The hovered loc.
--- @param minAltitude number
--- @param maxAltitude number
--- @return nil|number
function DrawSteelActionBar.TeleportLandingAltitude(loc, minAltitude, maxAltitude)
    if not DrawSteelActionBar.IsTeleportPick() then
        return nil
    end
    ---@cast g_token -nil
    local anchor = DrawSteelActionBar.TeleportAnchorLoc(g_token, loc)
    for alt = minAltitude, maxAltitude do
        if DrawSteelActionBar.TeleportLineOfEffectFailReason(g_token, anchor:WithAltitude(alt)) == nil then
            return alt
        end
    end
    return nil
end

local m_altitudeController
local m_shiftController

local g_ammoChoicePanel = nil
--Set in CreateAbilityController, before any cast can read it.
--- @type Panel
local g_synthesizedSpellsPanel = nil
local g_castChargesInput = nil

local g_shifting = true

local function CreateShiftController()


    local m_label = gui.Label {
        fontSize = 14,
        width = "auto",
        height = "auto",
        text = "You are shifting. You can choose to move normally instead.",
        vmargin = 2,
    }

    --Red banner (same look as the Hide maneuver's "you cannot hide") shown when
    --the caster can't shift right now. Carries its own theme styles: nothing above
    --it in the action bar supplies the bgDanger class.
    local m_warning = gui.Label {
        styles = ThemeEngine.GetStyles(),
        classes = { "bgDanger", "collapsed" },
        fontSize = 14,
        width = "auto",
        height = "auto",
        halign = "center",
        hpad = 8,
        vpad = 2,
        borderBox = true,
        vmargin = 2,
        text = "",
        data = {},
        create = function(element)
            element.data.themeListener = ThemeEngine.OnThemeChanged(mod, function()
                if element.valid then
                    element.styles = ThemeEngine.GetStyles()
                end
            end)
        end,
        destroy = function(element)
            if element.data.themeListener ~= nil then
                element.data.themeListener:Deregister()
                element.data.themeListener = nil
            end
        end,
    }

    local resultPanel
    local slider = gui.EnumeratedSliderControl {
        styles = ThemeEngine.GetStyles(),
        halign = "center",
        width = 180,
        vmargin = 2,
        options = {
            { id = true,  text = "Shifting" },
            { id = false, text = "Not Shifting" },
        },
        value = g_shifting,
        data = {},
        create = function(element)
            element.data.themeListener = ThemeEngine.OnThemeChanged(mod, function()
                if element.valid then
                    element.styles = ThemeEngine.GetStyles()
                end
            end)
        end,
        destroy = function(element)
            if element.data.themeListener ~= nil then
                element.data.themeListener:Deregister()
                element.data.themeListener = nil
            end
        end,
        beginCasting = function(element)

            --Slowed, difficult terrain etc.: start on "Not Shifting" (the rules let you
            --move instead) and say why in a red banner. The player can still switch back.
            local cannotShift = g_token ~= nil and g_token.properties:CannotShiftMessage() or nil
            m_warning.text = cannotShift or ""
            m_warning:SetClass("collapsed", cannotShift == nil)
            if cannotShift ~= nil then
                g_currentSymbols.shiftingOverride = false
                element.value = false
                m_label.text = "You may move normally instead."
                return
            end

            m_label.text = "You are shifting. You can choose to move normally instead."
            element.value = true
        end,
        change = function(element)
            g_shifting = element.value
            g_currentSymbols.shiftingOverride = g_shifting
            CalculateSpellTargeting()
        end,
    }

    resultPanel = gui.Panel {
        --starts collapsed like the other cast-specific controllers; only the
        --cast flows that detect a shift movement type un-collapse it.
        classes = { "collapsed" },
        halign = "center",
        width = "auto",
        height = "auto",
        flow = "vertical",
        bgimage = "panels/square.png",
        bgcolor = Styles.Ability.blurColor,
        blurBackground = true,
        pad = 4,

        m_warning,
        m_label,

        slider,
    }

    return resultPanel
end

local function CreateAltitudeController()
    local resultPanel
    resultPanel = gui.Panel {
        classes = { "collapsed" },
        styles = {
            {
                selectors = { "altitudeArrow" },
                bgcolor = "#999999",
                bgimage = "panels/InventoryArrow.png",
            },
            {
                selectors = { "altitudeArrow", "parent:hover" },
                bgcolor = "white",
            },
        },
        data = {
            target = "max",
            currentLocInfo = {},
        },
        flow = "horizontal",
        width = "auto",
        height = "auto",
        halign = "center",
        valign = "center",
        bgimage = true,
        bgcolor = "black",
        opacity = 0.9,
        pad = 4,

        enable = function(element)
            element.thinkTime = 0.01
        end,

        disable = function(element)
            element.thinkTime = nil
        end,

        think = function(element)
            if dmhub.modKeys["alt"] then
                local wheel = dmhub.mouseWheel

                if wheel ~= 0 then
                    local alt = element.data.target
                    if type(alt) ~= "number" then
                        --When transitioning from a non-numeric mode ("ground"/"max"/"min") into a fixed
                        --altitude via the mouse wheel, anchor the starting point at the current display
                        --altitude so the first tick steps up/down from the visible value.
                        if m_altitudeMode == "cube" and element.data.currentLocInfo.loc ~= nil then
                            alt = element.data.currentLocInfo.loc.withGroundAltitude.altitude
                        else
                            alt = 0
                        end
                    end

                    if wheel > 0 then
                        alt = alt + 1
                    else
                        alt = alt - 1
                    end

                    if m_altitudeMode == "movement" and element.data.currentLocInfo.loc ~= nil then
                        if m_allowedAltitudeCalculator == nil then return end
                        local minAltitude, maxAltitude = m_allowedAltitudeCalculator(element.data.currentLocInfo.loc)
                        alt = math.clamp(alt, minAltitude, maxAltitude)
                    end

                    m_altitudeController:FireEventTree("setAltitude", alt)
                end

                if element.data.currentLocInfo.loc ~= nil and element.data.currentLocInfo.panel.valid then
                    --update the altitude.
                    element.data.currentLocInfo.panel:FireEvent("maphover", element.data.currentLocInfo.loc,
                        element.data.currentLocInfo.point)
                end
            end
        end,

        loc = function(element, info)
            element.data.currentLocInfo = info
        end,

        setAltitude = function(element, val)
            element.data.target = val
        end,

        gui.Label {
            width = "auto",
            height = "auto",
            color = Styles.textColor,
            hmargin = 4,
            text = "Vertical:",
            fontSize = 18,
        },
        gui.Label {
            width = 80,
            height = 20,
            fontSize = 14,
            valign = "center",
            textAlignment = "center",
            bold = true,
            color = Styles.textColor,
            text = "max",
            setAltitude = function(element, val)
                element.text = val
            end,
            loc = function(element, info)
                if info.loc == nil then
                    return
                end
                local target = m_altitudeController.data.target

                if m_altitudeMode == "cube" then
                    local groundAlt = info.loc.withGroundAltitude.altitude
                    local alt
                    if type(target) == "number" then
                        alt = target
                        element.text = string.format("%d", alt)
                    else
                        alt = groundAlt
                        element.text = string.format("Ground (%d)", alt)
                    end
                    info.loc = info.loc:WithAltitude(alt)
                    return
                end

                if m_allowedAltitudeCalculator == nil then return end
                local minAltitude, maxAltitude = m_allowedAltitudeCalculator(info.loc)
                local alt = info.loc.altitude
                if target == "max" then
                    alt = maxAltitude
                    element.text = string.format("max (%d)", alt)
                elseif target == "min" then
                    --a teleport lands as low as it can while keeping line of effect.
                    alt = DrawSteelActionBar.TeleportLandingAltitude(info.loc, minAltitude, maxAltitude) or minAltitude
                    element.text = string.format("min (%d)", alt)
                elseif type(target) == "number" then
                    alt = math.clamp(target, minAltitude, maxAltitude)
                    if alt == target then
                        element.text = string.format("%d", alt)
                    else
                        element.text = string.format("%d (%d)", alt, target)
                    end
                end

                info.loc = info.loc:WithAltitude(alt)
            end,
        },

        --up/down container
        gui.Panel {
            flow = "vertical",
            width = "auto",
            height = "auto",

            --up button.
            gui.Panel {
                bgimage = true,
                bgcolor = "clear",
                width = 20,
                height = 10,
                press = function(element)
                    local alt = m_altitudeController.data.target
                    if type(alt) ~= "number" then
                        --In cube mode, seed from the current ground altitude under the cursor so
                        --the first up/down click steps relative to what the user can see.
                        if m_altitudeMode == "cube" and m_altitudeController.data.currentLocInfo.loc ~= nil then
                            alt = m_altitudeController.data.currentLocInfo.loc.withGroundAltitude.altitude
                        else
                            alt = 0
                        end
                    end
                    m_altitudeController:FireEventTree("setAltitude", alt + 1)
                end,
                gui.Panel {
                    classes = { "altitudeArrow" },
                    interactable = false,
                    halign = "center",
                    valign = "center",
                    width = 10,
                    height = 20,
                    rotate = -90,
                },
            },

            --down button.
            gui.Panel {
                bgimage = true,
                bgcolor = "clear",
                width = 20,
                height = 10,

                press = function(element)
                    local alt = m_altitudeController.data.target
                    if type(alt) ~= "number" then
                        if m_altitudeMode == "cube" and m_altitudeController.data.currentLocInfo.loc ~= nil then
                            alt = m_altitudeController.data.currentLocInfo.loc.withGroundAltitude.altitude
                        else
                            alt = 0
                        end
                    end
                    m_altitudeController:FireEventTree("setAltitude", alt - 1)
                end,

                gui.Panel {
                    classes = { "altitudeArrow" },
                    interactable = false,
                    halign = "center",
                    valign = "center",
                    width = 10,
                    height = 20,
                    rotate = 90,
                },
            },
        },

        --max/min container - only visible in movement (forced-movement) mode.
        gui.Panel {
            classes = { "collapsed" },
            setAltitudeMode = function(element, mode)
                element:SetClass("collapsed", mode ~= "movement")
            end,
            flow = "vertical",
            width = "auto",
            height = "auto",

            --max button.
            gui.Panel {
                bgimage = true,
                bgcolor = "clear",
                width = 20,
                height = 10,

                press = function(element)
                    m_altitudeController:FireEventTree("setAltitude",
                        cond(m_altitudeController.data.target == "max", 0, "max"))
                end,

                gui.Panel {
                    classes = { "altitudeArrow" },
                    interactable = false,
                    halign = "center",
                    valign = "center",
                    width = 10,
                    height = 20,
                    rotate = -90,
                    y = -4,
                },

                gui.Panel {
                    classes = { "altitudeArrow" },
                    interactable = false,
                    halign = "center",
                    valign = "center",
                    width = 10,
                    height = 20,
                    rotate = -90,
                },
            },

            --min button.
            gui.Panel {
                bgimage = true,
                bgcolor = "clear",
                width = 20,
                height = 10,

                press = function(element)
                    m_altitudeController:FireEventTree("setAltitude",
                        cond(m_altitudeController.data.target == "min", 0, "min"))
                end,

                gui.Panel {
                    classes = { "altitudeArrow" },
                    interactable = false,
                    halign = "center",
                    valign = "center",
                    width = 10,
                    height = 20,
                    rotate = 90,
                    y = 4,
                },

                gui.Panel {
                    classes = { "altitudeArrow" },
                    interactable = false,
                    halign = "center",
                    valign = "center",
                    width = 10,
                    height = 20,
                    rotate = 90,
                },
            },

        },

        --Ground toggle - only visible in cube mode. Clicking returns target to "ground".
        gui.Panel {
            classes = { "collapsed" },
            setAltitudeMode = function(element, mode)
                element:SetClass("collapsed", mode ~= "cube")
            end,
            styles = {
                {
                    selectors = { "groundButton" },
                    bgimage = "panels/square.png",
                    bgcolor = "#444444",
                    border = 1,
                    borderColor = "#888888",
                },
                {
                    selectors = { "groundButton", "selected" },
                    bgcolor = "#777733",
                    borderColor = "#ffcc44",
                },
                {
                    selectors = { "groundButton", "hover" },
                    borderColor = "white",
                },
            },
            flow = "horizontal",
            width = "auto",
            height = "auto",
            valign = "center",
            hmargin = 4,

            gui.Label {
                classes = { "groundButton" },
                width = 60,
                height = 22,
                fontSize = 12,
                valign = "center",
                textAlignment = "center",
                color = Styles.textColor,
                text = "Ground",
                pad = 2,
                press = function(element)
                    m_altitudeController:FireEventTree("setAltitude", "ground")
                end,
                setAltitude = function(element, val)
                    element:SetClass("selected", val == "ground")
                end,
            },
        },


    }

    return resultPanel
end

--- Switch the altitude controller into a given mode and reset its UI state when the
--- mode actually changes. Pass nil to collapse it.
--- @param mode nil|string  -- one of nil, "movement", "cube"
--- @param defaultTargetOverride nil|string|number  -- default target to use instead of the mode's standard default (e.g. "min" for teleports)
local function SetAltitudeMode(mode, defaultTargetOverride)
    if m_altitudeMode == mode then
        --Mode unchanged: re-fire setAltitudeMode so any newly-created sub-panels sync,
        --but don't clobber the user's chosen target.
        if m_altitudeController ~= nil then
            m_altitudeController:FireEventTree("setAltitudeMode", mode)
        end
        return
    end

    m_altitudeMode = mode

    if m_altitudeController == nil then return end

    m_altitudeController:SetClass("collapsed", mode == nil)
    m_altitudeController:FireEventTree("setAltitudeMode", mode)

    --Pick a sensible default target when entering a mode.
    local defaultTarget = defaultTargetOverride
    if defaultTarget == nil then
        if mode == "movement" then
            defaultTarget = "max"
        elseif mode == "cube" then
            defaultTarget = "ground"
        end
    end
    if defaultTarget ~= nil then
        m_altitudeController.data.target = defaultTarget
        m_altitudeController:FireEventTree("setAltitude", defaultTarget)
    end
end

---@return {loc: Loc, token: CharacterToken}[]
local function BuildTargetsList()
    --accumulate our target list based on what is selected.
    local targets = {}

    for _, tokenid in ipairs(g_targetsChosen) do
        local token = dmhub.GetTokenById(tokenid)
        if token ~= nil then
            targets[#targets + 1] = { loc = token.loc, token = token }
        end
    end

    return targets
end

local function CreateSynthesizedSpellsPanel()
    local resultPanel

    resultPanel = gui.Panel {
        idprefix = "synthesizeSpellsPanel",
        styles = Styles.ActionMenu,
        classes = { 'collapsed' },
        width = "auto",
        height = "auto",
        maxWidth = 800,
        halign = "center",
        valign = "bottom",
        flow = "horizontal",
        wrap = true,

        data = {
            synthesized = nil
        },

        refreshSpell = function(element, addedSpellOptions)
            if g_currentAbility == nil then
                element:SetClass("collapsed", true)
                return
            end

            local synth = g_currentAbility:SynthesizeAbilities(g_creature)

            --For invoked abilities the upstream bifurcation in GetActivatedAbilities
            --doesn't run, so a dual-keyword (Melee + Ranged) custom ability arrives here
            --as a single entry. Inject both variants into the synth list so the player
            --gets the same melee/ranged chip picker they'd see on the regular action bar.
            --BifurcateIntoMeleeAndRanged is idempotent (returns self with variants attached
            --after first call), so we always call it and read the variants off the result.
            if g_currentAbility:HasKeyword("Melee") and g_currentAbility:HasKeyword("Ranged")
                and not g_currentAbility:try_get("disableSplitIntoMeleeAndRanged", false) then
                local bifurcated = g_currentAbility:BifurcateIntoMeleeAndRanged(g_creature)
                if bifurcated:try_get("meleeAndRanged", false) then
                    --Propagate OnBeginCast/OnFinishCast from the parent so the InvokeAbility
                    --behavior's finishHandler still fires when the player picks a variant.
                    --Without this the parent's wait loop never sees finishedCasting=true and
                    --the echo prompt re-fires endlessly.
                    local parentOnBegin = g_currentAbility:try_get("OnBeginCast")
                    local parentOnFinish = g_currentAbility:try_get("OnFinishCast")
                    if parentOnBegin ~= nil then
                        bifurcated.meleeVariation.OnBeginCast = parentOnBegin
                        bifurcated.rangedVariation.OnBeginCast = parentOnBegin
                    end
                    if parentOnFinish ~= nil then
                        bifurcated.meleeVariation.OnFinishCast = parentOnFinish
                        bifurcated.rangedVariation.OnFinishCast = parentOnFinish
                    end
                    synth = synth or {}
                    synth[#synth+1] = bifurcated.meleeVariation
                    synth[#synth+1] = bifurcated.rangedVariation
                end
            end

            element.data.synthesized = synth
            if synth == nil then
                element:SetClass("collapsed", true)
                return
            end

            element:SetClass("collapsed", false)

            local children = {}
            for _, a in ipairs(synth) do
                local cast = nil
                if g_currentSymbols ~= nil then
                    cast = g_currentSymbols.cast
                end
                --A choice inside an invoked cast (a prayer's Domain Effect) is part of
                --that cast, so strict rules must not refuse it as a hand-used trigger.
                if g_currentSymbols ~= nil and g_currentSymbols.invoked and a:try_get("_tmp_temporaryClone", false) then
                    a._tmp_invokedChoice = true
                end
                --A choice picked on its own (Practical Magic's Hurl) is the action itself, so
                --History gives it a row even when it is a Hidden ability that shows no card.
                if not (g_currentSymbols ~= nil and g_currentSymbols.invoked) then
                    a._tmp_pickedChoice = true
                end
                --A picked choice replaces the prompt as the current cast, so it must
                --keep the prompt's Skip: Overwatch's free strike may have no legal
                --target, and without Skip the player was stuck in it.
                if g_currentSymbols ~= nil and g_currentSymbols.invoked and g_currentAbility:try_get("skippable", false) then
                    a.skippable = true
                end

                --Forward the current symbol table so flags like `forcedroll` (set by
                --InvokeAbility with inheritRoll=true) survive the chip-pick handoff.
                local symbols = g_currentSymbols
                --A chip that channels its own resource starts at its own default
                --charges, not the parent's: Practical Magic's default 1 otherwise
                --pre-spent 1 essence on its Teleport option (report JF7SAVWU).
                if symbols ~= nil and symbols.charges ~= nil and a:try_get("channeledResource", "none") ~= "none" then
                    --Copy so the parent cast's own charges are left alone.
                    symbols = table.shallow_copy(symbols)
                    symbols.charges = a:DefaultCharges()
                end

                local spellOptions = {
                    synthesized = true,
                    cast = cast,
                    ability = a,
                    symbols = symbols,
                }
                for k, v in pairs(addedSpellOptions or {}) do
                    spellOptions[k] = v
                end
                local panel = AbilityHeading(spellOptions)

                children[#children + 1] = panel
            end

            element.children = children
        end,
    }

    return resultPanel
end

local SetTargetsInRadius = function(tokens)
    for k, tok in pairs(tokens) do
        if tok.valid and tok.sheet ~= nil and g_pointForceTargets[tok.id] == nil then
            tok.sheet:FireEvent("targetnoninteractive", {})
        end
    end

    for k, tok in pairs(g_pointForceTargets) do
        if tok.valid and tok.sheet ~= nil and tokens[k] == nil then
            tok.sheet:FireEvent("untarget")
        end
    end

    g_pointForceTargets = tokens
end

--The strip of candidate portraits under a "choose a target" prompt: hover rings
--the token on the map, left-click picks it, right-click pans to it. The prompt
--passes its pick handler to settokens; portraits are inert without one.
local function CreateTokenSelectionContainer()
    local resultPanel

    --The token currently wearing the locate ring, so replacing or destroying a
    --hovered portrait never strands a ring on the map.
    local m_locatedCharid = nil

    --A static tint over the hovered candidate (the sprite redrawn in yellow). Objects have no locate
    --ring, and two identical objects are otherwise impossible to tell apart.
    local m_tintCanvas = nil

    local function ClearTint()
        if m_tintCanvas ~= nil then
            m_tintCanvas:Destroy()
            m_tintCanvas = nil
        end
    end

    local function SetLocateRing(charid, on)
        ClearTint()

        local tok = charid ~= nil and dmhub.GetTokenById(charid) or nil
        if tok == nil or not tok.valid then
            return
        end

        local instance = on and tok.isObject and tok.objectInstance or nil
        --area is nil when the object's map instance has gone.
        local area = instance ~= nil and instance.area or nil
        if instance ~= nil and area ~= nil then
            --Redraw the object's own sprite as a flat tint on top of it, so the highlight has its exact shape.
            m_tintCanvas = dmhub.CreateCanvasOnMap{
                point = core.Vector3((area.x1 + area.x2) / 2, (area.y1 + area.y2) / 2, 0),
                floorIndex = tok.loc.floor,
                sheet = gui.Panel{
                    interactable = false,
                    halign = "center",
                    valign = "center",
                    width = area.x2 - area.x1,
                    height = area.y2 - area.y1,
                    rotate = instance.rotation,
                    bgimage = instance.displayImageId,
                    bgcolor = "#ffe066",
                    opacity = 0.6,
                },
            }
        end

        if tok.bottomsheet ~= nil and tok.bottomsheet.valid then
            tok.bottomsheet:SetClassTree("locate", on)
        end
    end

    --Always drops the tint, even with no located token, so nothing can strand it on the map.
    local function ClearLocate()
        ClearTint()
        if m_locatedCharid ~= nil then
            SetLocateRing(m_locatedCharid, false)
            m_locatedCharid = nil
        end
    end

    resultPanel = gui.Panel {
        styles = {
            {
                selectors = {"selectable"},
                opacity = 0,
                bgcolor = "#ffffff22",
                borderColor = "white",
            },
            {
                selectors = {"selectable", "hover"},
                opacity = 1,
            },
            --A candidate the prompt gave a reason against (out of range, already
            --hit): shown at all times rather than on hover, so it reads as
            --different before it is clicked. The reason is in its tooltip.
            {
                selectors = {"selectable", "invalidTarget"},
                opacity = 1,
                bgcolor = "#C7313133",
                borderColor = "#C73131",
            },
            --A blocked candidate still lights up under the pointer, or it reads as
            --inert when it is in fact pressable.
            {
                selectors = {"selectable", "invalidTarget", "hover"},
                priority = 5,
                borderColor = "#FF9090",
            },
            --Held briefly when the prompt refuses a press, so a blocked candidate
            --is not a dead click. Priority because it has to beat invalidTarget,
            --which is always present on the same portrait.
            {
                selectors = {"selectable", "refused"},
                priority = 5,
                opacity = 1,
                bgcolor = "#C73131AA",
                borderColor = "#FFFFFF",
            },
        },
        width = "auto",
        height = "auto",
        halign = "center",
        valign = "bottom",
        flow = "horizontal",
        bgimage = true,
		cornerRadius = 10,
		bgcolor = "#000000fa",
		borderColor = "#000000fa",
		borderWidth = 10,
		borderFade = true,
        pad = 10,

        maxWidth = 800,
        wrap = true,
        disable = function(element)
            ClearLocate()
            element.mapfocus = false
        end,
        destroy = function(element)
            ClearLocate()
        end,
        --- @param tokens nil|CharacterToken[] The candidates to show; nil empties the strip.
        --- @param options nil|{choose: nil|(fun(token: CharacterToken):boolean), reasons: nil|table<string,string>}
        --- choose is the prompt's pick handler, returning false if it refuses the
        --- candidate; reasons[charid] explains a candidate the prompt would refuse.
        settokens = function(element, tokens, options)
            ClearLocate()

            if tokens == nil then
                element.mapfocus = false
                element.children = {}
                element:SetClass("collapsed", true)
                return
            end

            options = options or {}
            local choose = options.choose
            local reasons = options.reasons or {}

            local children = {}

            for _,token in ipairs(tokens) do
                local image = gui.CreateTokenImage(token, {
                    width = 64,
                    height = 64,
                    halign = "center",
                    valign = "center",
                })

                local tok = token
                local reason = reasons[tok.charid]


                local child = gui.Panel{
                    classes = {"selectable", cond(reason ~= nil, "invalidTarget")},
                    width = "auto",
                    height = "auto",
                    bgimage = true,
                    borderWidth = 1,
                    image,
                    press = function(element)
                        if not tok.valid or choose == nil then
                            return
                        end
                        --choose returns false when the prompt refuses this
                        --candidate (a player under strict targeting).
                        if choose(tok) == false then
                            element:SetClass("refused", true)
                            element:ScheduleEvent("unrefuse", 0.4)
                        end
                    end,
                    unrefuse = function(element)
                        element:SetClass("refused", false)
                    end,
                    --Left-click picks, so panning to a candidate moved here: the
                    --ring is no use when the token is off the edge of the screen.
                    rightClick = function(element)
                        if tok.valid then
                            --CenterOnToken only knows creatures; a map object is centred through its instance.
                            if tok.isObject and tok.objectInstance ~= nil then
                                tok.objectInstance:CenterCamera{ smooth = true }
                            else
                                dmhub.CenterOnToken(tok.charid, { smooth = true })
                            end
                        end
                    end,
                    --The engine's own pulse is a brief white flash that is easy to
                    --miss, so the sustained locate ring does the real pointing.
                    hover = function(element)
                        if not tok.valid then
                            return
                        end
                        ClearLocate()
                        m_locatedCharid = tok.charid
                        dmhub.PulseHighlightToken(tok.charid)
                        SetLocateRing(tok.charid, true)
                    end,
                    dehover = function(element)
                        if m_locatedCharid == tok.charid then
                            ClearLocate()
                        end
                    end,
                    linger = function(element)
                        if not tok.valid then
                            return
                        end
                        local text = creature.GetTokenDescription(tok)
                        if reason ~= nil then
                            text = string.format("%s\n\n%s", text, reason)
                        end
                        --Right-click panning is invisible unless it is advertised.
                        text = string.format("%s\n\nRight click to center the map here.", text)
                        gui.Tooltip(text)(element)
                    end,
                }


                children[#children + 1] = child
            end

            element.children = children
            element:SetClass("collapsed", #children == 0)
            element.mapfocus = #children > 0
        end,
    }

    return resultPanel
end

--- Ensure symbols.cast is populated with an ActivatedAbilityCast. Used by both the
--- cast-control rendering pipeline (so GoblinScript formulas like `Cast.Invoked` resolve
--- during targeting setup -- numTargets, range, prompts, etc.) and by FireCastControlsOnCommit
--- as a fallback for any code path that bypasses rendering. ActivatedAbility:Cast respects
--- an existing options.symbols.cast (see ActivatedAbility.lua:2498-2514), so the cast
--- object created here flows all the way through to ability behaviors.
--- @param ability ActivatedAbility
--- @param symbols table
--- @param targets table[]|nil
--- @return table The cast object now stored at symbols.cast.
local function EnsureSymbolsCast(ability, symbols, targets)
    if symbols.cast == nil then
        symbols.cast = ActivatedAbilityCast.new{
            ability = ability,
            targets = targets or {},
            mode = symbols.mode or 1,
            _tmp_targetArea = symbols.targetArea,
        }
    end
    return symbols.cast
end

--- Invoke onCommit on all active cast controls. Called right before ability:Cast
--- runs, so controls can apply pre-cast effects (self damage, resource adjustments)
--- and populate symbols (e.g. Cast.Invoked) that ability behaviors will read.
--- Must run BEFORE Cast() because Cast() lazily builds options.symbols.cast and
--- begins invoking behaviors; symbol values must be settled by then.
---
--- Controls receive (ability, cast, castState, casterToken, symbols). symbols.cast
--- is guaranteed non-nil (either pre-built at render time, or built here as a fallback).
--- @param ability ActivatedAbility
--- @param symbols table The g_currentSymbols table that will be passed to Cast.
--- @param casterToken CharacterToken
--- @param targets table[] The target list (after PrepareTargets) about to be passed to Cast.
local function FireCastControlsOnCommit(ability, symbols, casterToken, targets)
    local cast = EnsureSymbolsCast(ability, symbols, targets)
    for _,control in ipairs(g_activeCastControls) do
        if type(control.onCommit) == "function" then
            local ok,err = pcall(control.onCommit, ability, cast, g_castControlState, casterToken, symbols)
            if not ok then
                dmhub.CloudError(string.format("DrawSteelActionBar cast control '%s' onCommit failed: %s", tostring(control.id), tostring(err)))
            end
        end
    end
end

--- Build an OnFinishCast handler that invokes onResolve on every active cast control.
--- Captures castState by reference at the time Cast is called -- this is safe because
--- cancelCasting only clears g_castControlState AFTER Cast() returns (Cast queues a
--- coroutine for behaviors; the controller's finishCasting clears state immediately,
--- but the captured local table reference survives).
--- @return function
local function MakeCastControlsOnResolveHandler(casterToken)
    local capturedControls = {}
    for _,c in ipairs(g_activeCastControls) do capturedControls[#capturedControls+1] = c end
    local capturedState = g_castControlState
    return function(ability, _, options)
        local cast = options and options.symbols and options.symbols.cast
        for _,control in ipairs(capturedControls) do
            if type(control.onResolve) == "function" then
                local ok,err = pcall(control.onResolve, ability, cast, capturedState, casterToken)
                if not ok then
                    dmhub.CloudError(string.format("DrawSteelActionBar cast control '%s' onResolve failed: %s", tostring(control.id), tostring(err)))
                end
            end
        end
    end
end

--Hides the ability controller, remembering what was in flight at that moment.
--Hiding it cancels the cast it was showing, and the disable event that does so
--lands a frame or two late, so the record lets that late event tell "the cast I
--was asked to tear down" from "a cast that claimed the controller since".
--State lives on the module table because this file is at Lua's 200-local limit.
DrawSteelActionBar.RequestControllerCollapse = function()
    DrawSteelActionBar._collapseAt = dmhub.Time()
    DrawSteelActionBar._collapseInvoker = g_invokerInfo
    DrawSteelActionBar._collapseAbility = g_currentAbility
    if g_abilityController ~= nil then
        g_abilityController:SetClass("collapsed", true)
    end
end

--Whether the hide now being processed should leave the cast alone: a different
--cast claimed the controller since the hide was asked for, or a target prompt is
--still open, which means the cast is mid-resolution. One-shot -- the record is
--consumed here, so it can never suppress a later, unrelated cancel.
DrawSteelActionBar.HideShouldSkipCancel = function()
    local requestedAt = DrawSteelActionBar._collapseAt
    if requestedAt == nil then
        return false
    end
    local invoker = DrawSteelActionBar._collapseInvoker
    local ability = DrawSteelActionBar._collapseAbility
    DrawSteelActionBar._collapseAt = nil
    DrawSteelActionBar._collapseInvoker = nil
    DrawSteelActionBar._collapseAbility = nil

    if dmhub.Time() - requestedAt > 1 then
        return false
    end
    if g_invokerInfo ~= invoker or g_currentAbility ~= ability then
        return true
    end
    --A prompt still on screen means the cast is mid-resolution. Held as the panel
    --itself, not a counter: a bar rebuilt mid-prompt would leak a count forever,
    --and a leaked count silently suppresses every later cancel.
    local prompt = DrawSteelActionBar._openPrompt
    if prompt ~= nil and not prompt.valid then
        DrawSteelActionBar._openPrompt = nil
        return false
    end
    return prompt ~= nil
end

CreateAbilityController = function()
    local resultPanel

    --Outline of the squares chosen so far for contiguous targeting (walls
    --and connected spaces), plus extraLoc (the hovered square) if given.
    --With requireEmpty, an occupied square makes the shape nil.
    --No line-of-sight filter: the LOS origin is the first chosen square, and
    --a wall cube built there would block the squares next to it. Adjacency
    --and range are checked on click instead.
    local function ChosenSquaresShape(targetPoint, extraLoc, requireEmpty)
        if g_token == nil or g_currentAbility == nil then
            return nil
        end
        local locations = {}
        for _, pos in ipairs(m_positionTargetsChosen) do
            locations[#locations + 1] = pos.loc
        end
        if extraLoc ~= nil then
            locations[#locations + 1] = extraLoc
        end
        return dmhub.CalculateShape {
            shape = "locations",
            targetPoint = targetPoint,
            token = g_token,
            checklos = false,
            locOverride = g_currentAbility:try_get("casterLocOverride"),
            requireEmpty = requireEmpty,
            locations = locations,
        }
    end

    --Casts a space-targeted ability at the chosen squares. Used by a map
    --click once all squares are chosen, and by Confirm to finish a wall
    --with fewer squares than the maximum.
    local function CommitSpaceTargetCast(targets)
        if g_token == nil or g_currentAbility == nil then
            return
        end
        if DrawSteelActionBar._costReducers.BlocksCast(g_token, g_currentCostProposal, g_currentSymbols) then
            return
        end
        g_token.lookAtMouse = false

        for i,t in ipairs(targets) do
            print(string.format("XFLOOR:: space commit pre-PrepareTargets target[%d].loc.floor=%s",
                i, tostring(t.loc and t.loc.floor or "nil")))
        end

        targets = g_currentAbility:PrepareTargets(g_token, g_currentSymbols, targets)

        for i,t in ipairs(targets) do
            print(string.format("XFLOOR:: space commit post-PrepareTargets target[%d].loc.floor=%s",
                i, tostring(t.loc and t.loc.floor or "nil")))
        end

        --Same adoption AdoptLineOfSightMark performs; the hover is over either way,
        --so the attack cross-section goes with it.
        CrossSection.ClearAttack()
        if m_markLineOfSight ~= nil then
            ---@cast m_markLineOfSightSourceToken -nil
            ---@cast m_markLineOfSightToken -nil
            SetTargetLineOfSightRayForKey(
                string.format("%s-%s", m_markLineOfSightSourceToken.charid, m_markLineOfSightToken.charid),
                m_markLineOfSight)
            m_markLineOfSight = nil
            m_markLineOfSightToken = nil
            m_markLineOfSightSourceToken = nil
        end

        CharacterPanel.HighlightAbilitySection{
            ability = g_currentAbility,
            caster = g_token,
            section = "main",
        }

        AppendImprovementCosts(g_currentCostProposal)

        local clearAbility = g_currentAbility

        --wall live-placement: mark the session committed so the casting
        --destructors (run by finishCasting, BEFORE behaviors execute on
        --their coroutine) don't tear down the already-built wall.
        if g_currentAbility.targeting == "contiguous_wall" then
            local buildWall = rawget(_G, "ActivatedAbilityBuildWallBehavior")
            if buildWall ~= nil then
                buildWall.CommitPlacement(g_currentAbility)
            end
        end

        --Fire pre-cast controls (e.g. Acolyte Invoke: deal Presence to caster,
        --add Patron's Gaze, set Cast.Invoked = 1). Must happen before Cast()
        --so symbol values are visible to behaviors and resource changes are
        --applied as part of this user-initiated action.
        FireCastControlsOnCommit(g_currentAbility, g_currentSymbols, g_token, targets)
        local castControlsResolveHandler = MakeCastControlsOnResolveHandler(g_token)

        --Director overview (slice (e)): the cast is now irreversible,
        --so take the owner's turn first if that is legal (no-op for
        --every ordinary cast). Same hook as the CalculateSpellTargeting
        --commit below.
        OverviewClaimBeforeCast(g_token)

        --An object caster turned to face its target keeps that facing.
        DrawSteelActionBar._aim.Commit(g_token, targets)

        RecordPartnerBurstRetargets(targets)

        local reducerHooks = DrawSteelActionBar._costReducers.TakePending(g_currentAbility, g_currentSymbols)
        g_currentAbility:Cast(g_token, targets, {
            targetArea = g_pointTargeting.shape,
            costOverride = g_currentCostProposal,
            symbols = g_currentSymbols,
            markLineOfSight = m_targetLineOfSightRays,
            resolveCostReducers = reducerHooks.resolveNow,
            OnFinishCastHandlers = {
                function()
                    CharacterPanel.HideAbility(clearAbility)
                end,
                castControlsResolveHandler,
                reducerHooks.onFinish,
            }
        })

        g_currentAbility = nil

        m_targetLineOfSightRays = {}

        CrossSection.ClearAttack()
        m_markLineOfSight = nil
        m_markLineOfSightToken = nil
        m_markLineOfSightSourceToken = nil
        if g_abilityController ~= nil then g_abilityController:FireEvent("finishCasting") end
    end

    m_altitudeController = CreateAltitudeController()
    m_shiftController = CreateShiftController()

    --Pre-cast controls registered via DrawSteelActionBar.RegisterCastControl.
    --Each entry's render(parent, ability, castState) builds widgets into this panel.
    g_castControlsPanel = gui.Panel {
        classes = { 'collapsed' },
        width = "auto",
        height = "auto",
        flow = "horizontal",
        halign = "center",
        vmargin = 4,

        refreshCastControls = function(element)
            element.children = {}
            g_activeCastControls = {}

            if g_currentAbility == nil then
                element:SetClass("collapsed", true)
                return
            end

            local controls = DrawSteelActionBar.GetCastControls()
            local rendered = {}

            --First pass: determine which controls apply. We need this up front so
            --that if any control applies we can pre-build g_currentSymbols.cast
            --BEFORE rendering -- controls populate cast fields (e.g. cast.invoked)
            --in render and on toggle, and downstream GoblinScript (numTargets,
            --range, prompts) reads those during the targeting flow. Without the
            --pre-built cast, formulas like `1 + Cast.Invoked` crash because
            --symbols("cast") returns nil.
            local applying = {}
            for _,control in ipairs(controls) do
                local apply = true
                if type(control.appliesTo) == "function" then
                    local ok,result = pcall(control.appliesTo, g_currentAbility)
                    apply = ok and result
                end
                if apply then
                    applying[#applying+1] = control
                end
            end

            if #applying > 0 then
                EnsureSymbolsCast(g_currentAbility, g_currentSymbols, nil)
            end

            --refreshTargeting: controls call this when their toggle state changes,
            --so numTargets/range/prompts re-evaluate live. CalculateSpellTargeting is
            --idempotent and reads g_currentSymbols, so callers just mutate the cast
            --object (e.g. cast.invoked = true) before calling.
            local refreshTargeting = function()
                if g_currentAbility ~= nil then
                    CalculateSpellTargeting()
                end
            end

            for _,control in ipairs(applying) do
                g_activeCastControls[#g_activeCastControls+1] = control
                if type(control.render) == "function" then
                    --The control creates panels by passing them as children to a wrapper
                    --panel, OR by appending to a list we own. To keep the API simple, we
                    --hand the control a "parent" panel that it uses as a place to attach
                    --widgets via the children = {...} pattern. We build a sub-panel per
                    --control so each control's render is isolated.
                    local subpanel = gui.Panel {
                        width = "auto",
                        height = "auto",
                        flow = "horizontal",
                        halign = "center",
                        valign = "center",
                        hmargin = 4,
                    }
                    local ctx = {
                        symbols = g_currentSymbols,
                        cast = g_currentSymbols.cast,
                        refreshTargeting = refreshTargeting,
                    }
                    local ok,err = pcall(control.render, subpanel, g_currentAbility, g_castControlState, ctx)
                    if not ok then
                        dmhub.CloudError(string.format("DrawSteelActionBar cast control '%s' render failed: %s", tostring(control.id), tostring(err)))
                    end
                    rendered[#rendered+1] = subpanel
                end
            end

            element.children = rendered
            element:SetClass("collapsed", #rendered == 0)
        end,
    }

    g_castButton = gui.Button {
        classes = {"sizeL", "bold", "primary", "collapsed"},
        halign = "center",
        width = "auto",
        minWidth = 140,
        text = "Confirm",
        data = {
            --dmhub.Time() when the button last became visible; nil while hidden.
            revealTime = nil,
            --Set once the player hovers the button, which silences the nudge pulse.
            nudgeDismissed = false,
            --Seconds the button sits untouched before the nudge pulse starts, and the
            --length of one full grow+shrink cycle once it does.
            nudgeDelay = 1.5,
            pulsePeriod = 1.4,
        },

        --Show or hide the button for the ability being cast. On the hidden -> visible
        --edge it stamps the ability name on the label, pops the button once so the eye
        --is drawn to it, and arms the delayed nudge pulse (see think below).
        setVisible = function(element, visible)
            local wasVisible = not element:HasClass("collapsed")
            element:SetClass("collapsed", not visible)
            --The fixed-size wrapper around the button hides with it so it does
            --not leave an empty box in the cast panel.
            if element.parent ~= nil then
                element.parent:SetClass("collapsed", not visible)
            end

            if not visible then
                element.data.revealTime = nil
                element:SetClass("pulse", false)
                return
            end

            local abilityName = nil
            if g_currentAbility ~= nil then
                abilityName = g_currentAbility.name
            end
            --This runs on every targeting refresh; only assign when the label changes
            --so we do not force a text relayout mid-pulse.
            local text = "Confirm"
            if abilityName ~= nil and abilityName ~= "" then
                text = string.format("Confirm %s", abilityName)
            end
            if element.text ~= text then
                element.text = text
            end

            if not wasVisible then
                element.data.revealTime = dmhub.Time()
                element.data.nudgeDismissed = false
                element:PulseClass("reveal")
            end
        end,

        --Long ability names shrink via minFontSize rather than growing past the
        --fixed-size wrapper this button sits in (see the cast panel layout).
        maxWidth = 240,

        --uiscale changes the button's LAYOUT size, not just its rendering, so any
        --scale animation here must happen inside a fixed-size wrapper or the row
        --re-centres every frame and the button appears to shake sideways.
        styles = ThemeEngine.MergeTokens{
            {
                --One-shot pop when the button appears, applied via PulseClass.
                selectors = {"reveal"},
                uiscale = 1.12,
                transitionTime = 0.25,
                easing = "easeinOutSine",
            },
            {
                --Slow breathing nudge for a player who has left the button sitting:
                --a little larger and a shade brighter. transitionTime must equal
                --half of data.pulsePeriod so each grow and shrink leg finishes
                --exactly when the class flips.
                --Repeats the primary selectors and out-prioritises the primary
                --rule (priority 5), or its colours silently win over ours.
                selectors = {"button", "primary", "pulse"},
                priority = 10,
                uiscale = 1.08,
                bgcolor = "@accentHover",
                borderColor = "@fgStrong",
                --Lift across every colour scheme, since some schemes' accent
                --and accentHover are only a shade apart.
                brightness = 1.3,
                transitionTime = 0.7, --data.pulsePeriod / 2
                easing = "easeinOutSine",
            },
        },

        --think only runs while the button is visible (collapsed panels don't think).
        --The pulse is driven by wall-clock phase rather than by counting ticks: think
        --timers jitter, and toggling on every tick cut the previous transition short
        --and made the button jerk. Ticking often and deriving the class from
        --dmhub.Time() keeps each leg the full length regardless of tick timing.
        thinkTime = 0.1,
        think = function(element)
            local revealTime = element.data.revealTime
            local elapsed = nil
            if revealTime ~= nil then
                elapsed = dmhub.Time() - revealTime - element.data.nudgeDelay
            end

            local pulse = false
            if elapsed ~= nil and elapsed >= 0 and not element.data.nudgeDismissed
                and not element:HasClass("hover") then
                --First half of each period grows, second half shrinks.
                pulse = (elapsed % element.data.pulsePeriod) < element.data.pulsePeriod / 2
            end

            --Only touch the class on a change: re-setting it restarts the transition clock.
            if element:HasClass("pulse") ~= pulse then
                element:SetClass("pulse", pulse)
            end
        end,

        hover = function(element)
            element.data.nudgeDismissed = true
            element:SetClass("pulse", false)
        end,

        press = function(element)
            if g_currentAbility == nil then return end
            if g_abilityController == nil then return end

            if g_currentAbility.targetType == 'all' or g_currentAbility.targetType == 'map' or g_currentAbility.targetType == 'areatemplate' then
                --for 'all' types we have a fake map press. The map parameters don't matter.
                g_abilityController:FireEvent("mappress")
            elseif g_currentAbility.targeting == "contiguous_wall" and #m_positionTargetsChosen > 0 then
                if g_token == nil or not g_token.valid then return end

                --finish the wall with the squares placed so far. The hover
                --outline may include an unchosen square, so outline just these.
                local lastLoc = m_positionTargetsChosen[#m_positionTargetsChosen].loc
                local shape = ChosenSquaresShape(g_token:PosAtLoc(lastLoc))
                --a map click never casts without a shape, so Confirm doesn't either.
                if shape == nil then return end
                g_pointTargeting.shape = shape
                CommitSpaceTargetCast(m_positionTargetsChosen)
            else
                CalculateSpellTargeting(true)
            end
        end,
    }

    g_castMessage = gui.Label {
        data = {
            promptText = '',
        },
        halign = "center",
        width = "auto",
        minWidth = 200,
        textAlignment = "center",
        height = "auto",
        bold = true,
        fontSize = 16,
        refresh = function(element)
            if element.data.promptText == nil or element.data.promptText == "" then
                g_castMessageContainer:SetClass("collapsed", true)
                return
            end

            element.text = element.data.promptText
            g_castMessageContainer:SetClass("collapsed", false)
        end,
    }

    g_tokenSelectionContainer = CreateTokenSelectionContainer()

    g_castMessageContainer = gui.TooltipFrame(g_castMessage, {
    })

    --Switches the cast in progress to modeIndex: swaps in that mode's variation,
    --re-arms targeting (chosen targets are kept) and refreshes cost and prompt.
    --castNow: the press is the cast itself (target-first abilities), so cast
    --straight away instead of running a targeting pass the cast would redo.
    local function SelectCastMode(modeIndex, castNow)
        if g_currentAbility == nil or g_token == nil then return end
        g_currentSymbols.mode = modeIndex

        g_currentAbility = g_currentAbility:SwitchModes(modeIndex)

        g_targetInfo = CreateTargetInfo(g_currentAbility)

        if g_currentAbility.targetType ~= 'self' and g_currentAbility.targetType ~= 'target' and g_currentAbility.targetType ~= 'all' and g_currentAbility.targetType ~= 'areatemplate' then
            --make this get map events.
            g_abilityController.mapfocus = true
        else
            g_abilityController.mapfocus = false
        end

        if g_currentAbility ~= nil and (g_currentAbility.targetType == "emptyspace" or g_currentAbility.targetType == "anyspace") then
            local movementType = g_currentAbility:GetMovementType(g_token, g_currentSymbols)
            local shifting = (movementType == "shift")
            if shifting then
                m_shiftController:FireEventTree("beginCasting")
                m_shiftController:SetClass("collapsed", false)
            else
                m_shiftController:SetClass("collapsed", true)
            end
        else
            m_shiftController:SetClass("collapsed", true)
        end



        g_currentCostProposal = g_currentAbility:GetCost(g_token, g_currentSymbols)
        AppendImprovementCosts(g_currentCostProposal)

        --re-evaluate instant "apply on casting" duration effects for the
        --newly-selected mode: apply effects whose filterTarget gate now
        --passes, remove those whose gate no longer holds. Done before
        --CalculateSpellTargeting so a Movement-Speed bump recalculates the
        --pathfind reachable area for the new mode.
        RefreshCastingDurationEffects()

        if castNow then
            CalculateSpellTargeting(true)
            return
        end

        CalculateSpellTargeting()
        --TODO: resourcesBar
        --resourcesBar:FireEventTree("cost", g_currentCostProposal)
        g_castMessage:FireEvent("refresh")
        g_castModesPanel:FireEvent("refreshModes")
        g_forcedMovementTypePanel:FireEvent("refreshForcedMovement")
        g_channeledResourcePanel:FireEventTree("focusspell")

        --If the spell's render varies depending on the mode (a
        --variation swap or mode-gated power rolls), re-display the
        --ability card so it shows the switched mode's content
        --rather than the mode it was first displayed with. This
        --also covers the auto-switch when the previously selected
        --mode's condition fails (see the ScheduleEvent press
        --below), which otherwise leaves a stale card up through
        --the whole targeting phase.
        if g_currentAbility ~= nil and g_currentAbility:RenderVariesWithDifferentModes() then
            CharacterPanel.DisplayAbility(g_token, g_currentAbility, g_currentSymbols)
        end
    end

    local function ModeButton(modeIndex, mode, selected, onPress)
        return gui.Label {
            classes = { "enumSliderOption", cond(selected, "selected") },
            text = mode.text,
            fontSize = 14,
            textWrap = true,
            vpad = 1,
            hpad = 4,
            width = "auto",
            minWidth = 120,
            maxWidth = 140,
            height = 35,

            hover = function(element)
                if mode.rules ~= nil and mode.rules ~= "" and g_token ~= nil then
                    gui.Tooltip{valign = "top", text = StringInterpolateGoblinScript(mode.rules, g_token.properties)}(element)
                end
            end,

            press = function(element)
                onPress(modeIndex)
            end,
        }
    end

    --Sits above the mode buttons; says why a target-first ability's mode is missing.
    local castModeNotesPanel = gui.Panel {
        classes = { 'collapsed' },
        width = "auto",
        height = "auto",
        halign = "center",
        flow = "vertical",
        bgimage = "panels/square.png",
        bgcolor = "#000000bb",
        hpad = 10,
        vpad = 4,
        borderBox = true,
        vmargin = 4,
    }

    g_castModesPanel = gui.Panel {
        classes = { 'collapsed' },
        width = "auto",
        height = "auto",
        halign = "center",
        bgimage = "panels/square.png",
        bgcolor = "#000000bb",
        vmargin = 8,
        flow = "horizontal",

        refreshModes = function(element)
            castModeNotesPanel:SetClass("collapsed", true)
            if g_currentAbility == nil or g_currentAbility.multipleModes == false or g_currentAbility:try_get("modeList") == nil then
                element:SetClass("collapsed", true)
                return
            end
            --A cast is in progress, so g_token is its caster.
            ---@cast g_token -nil

            if g_currentAbility:UsesTargetFirstModes(g_token, g_currentSymbols) then
                --Target first, then mode (e.g. Heal): nothing to show until a target is
                --picked. Then each mode is checked against that target; a mode it can't
                --use shows why instead of a button, and pressing a button casts.
                local targetToken = g_targetsChosen[1] ~= nil and dmhub.GetTokenById(g_targetsChosen[1]) or nil
                if targetToken == nil or (not targetToken.valid) or targetToken.properties == nil then
                    element.children = {}
                    element:SetClass("collapsed", true)
                    return
                end

                local noteTexts = {}
                local buttons = {}
                for i, mode in ipairs(g_currentAbility.modeList) do
                    local available, failedOn = g_currentAbility:ModeAvailableForTarget(g_token, targetToken, i, g_currentSymbols)
                    if available then
                        buttons[#buttons + 1] = ModeButton(i, mode, false, function(modeIndex)
                            SelectCastMode(modeIndex, true)
                        end)
                    elseif failedOn == "target" and (mode.targetUnavailableText or "") ~= "" then
                        noteTexts[#noteTexts + 1] = mode.targetUnavailableText
                    end
                end

                --No mode works on this creature. Targeting marks such a creature invalid,
                --but a Director (or a player without strict targeting) can still pick it:
                --say why, and offer a way back to targeting instead of a dead end.
                if #buttons == 0 then
                    if #noteTexts == 0 then
                        noteTexts = { g_currentAbility:TargetFirstUnavailableReason(g_token, targetToken) }
                    end
                    buttons[1] = ModeButton(0, { text = "Choose another target" }, false, function()
                        --A second click on a chosen target deselects it and re-runs targeting.
                        if targetToken.valid and targetToken.sheet ~= nil then
                            targetToken.sheet:FireEvent("tokenClick")
                        end
                    end)
                end

                local notes = {}
                for _, text in ipairs(noteTexts) do
                    notes[#notes + 1] = gui.Label {
                        classes = { "warning" },
                        text = text,
                        fontSize = 14,
                        width = "auto",
                        maxWidth = 400,
                        height = "auto",
                        textWrap = true,
                        textAlignment = "center",
                        halign = "center",
                        vmargin = 1,
                    }
                end

                --The buttons get the same row as ordinary modes; the notes go above it.
                castModeNotesPanel.children = notes
                castModeNotesPanel:SetClass("collapsed", #notes == 0)
                element.children = buttons
                element:SetClass("collapsed", #buttons == 0)
                return
            end

            local changeMode = false
            local children = {}

            for i, mode in ipairs(g_currentAbility.modeList) do
                if g_currentAbility:ModeAvailableForTarget(g_token, nil, i, g_currentSymbols) then
                    children[#children + 1] = ModeButton(i, mode, i == g_currentSymbols.mode, SelectCastMode)
                elseif i == g_currentSymbols.mode then
                    changeMode = true
                end
            end

            if changeMode and #children > 0 then
                --need to force a mode change to an available mode.
                children[1]:ScheduleEvent("press", 0.05)
            end


            element.children = children

            element:SetClass("collapsed", false)
        end,
    }

    g_forcedMovementTypePanel = gui.Panel {
        classes = { 'collapsed' },
        width = "auto",
        maxWidth = 800,
        height = "auto",
        halign = "center",
        vmargin = 4,
        bgimage = "panels/square.png",
        bgcolor = Styles.Ability.blurColor,
        flow = "horizontal",
        blurBackground = true,
        wrap = true,

        data = {
            possibleForcedMovementTypes = {},
        },

        refreshForcedMovement = function(element)
            local forcedMovementType = g_currentAbility ~= nil and g_currentAbility:ForcedMovementType()
            if forcedMovementType == nil or g_currentSymbols == nil or g_currentSymbols.invoker == nil then
                element.children = {}
                element:SetClass("collapsed", true)
                return
            end

            local invoker = Utils.ResolveGoblinScriptObject(g_currentSymbols.invoker)

            --see if the invoker is capable of modifying the forced movement type.
            local movementTypes = invoker:CanModifyForcedMovementTypes(forcedMovementType)
            if #movementTypes == 0 then
                element.children = {}
                element:SetClass("collapsed", true)
                return
            end

            local possibleForcedMovementTypes = movementTypes
            table.insert(possibleForcedMovementTypes, 1, forcedMovementType)

            local preferred = g_preferredForcedMovementType:Get()
            if table.contains(possibleForcedMovementTypes, preferred) then
                g_currentSymbols.forcedmovement = preferred
            else
                g_currentSymbols.forcedmovement = possibleForcedMovementTypes[1]
            end

            local children = {}
            for i, moveType in ipairs(possibleForcedMovementTypes) do
                children[#children + 1] = gui.Label {
                    classes = { "enumSliderOption", cond(moveType == g_currentSymbols.forcedmovement, "selected") },
                    text = moveType,

                    --the enumSliderOption class is height = "100%" with no width, which
                    --in this auto-sized container renders as tall, text-width slivers.
                    --Give the options explicit compact chip sizing instead.
                    fontSize = 14,
                    width = "auto",
                    minWidth = 80,
                    maxWidth = 160,
                    height = 24,
                    hpad = 8,
                    vpad = 1,
                    borderBox = true,
                    halign = "center",
                    valign = "center",
                    textAlignment = "center",

                    press = function(element)
                        g_preferredForcedMovementType:Set(moveType)
                        g_currentSymbols.forcedmovement = moveType

                        CalculateSpellTargeting()

                        g_castMessage:FireEvent("refresh")
                        g_castModesPanel:FireEvent("refreshModes")
                        g_forcedMovementTypePanel:FireEvent("refreshForcedMovement")
                    end,
                }
            end

            element.children = children
            element:SetClass("collapsed", false)
        end,
    }

    g_skipButton = gui.Button {
        classes = {"sizeM", "collapsed"},
        width = 80,
        text = "Skip",
        halign = "center",
        press = function(element)
            if g_abilityController == nil then return end
            g_abilityController:FireEvent("cancelCasting")
        end,
    }

    g_ammoChoicePanel = gui.Panel {
        width = 1,
        height = 1,
    }

    g_synthesizedSpellsPanel = CreateSynthesizedSpellsPanel()

    g_castChargesInput = gui.Panel {
        width = 1,
        height = 1,
    }

    --- @type Label
    local channeledResourceTitle = gui.Label {
        text = "Channeled Resource",
        fontSize = 18,
        bold = true,
        markdown = true,
        bmargin = 5,
        color = Styles.textColor,
        halign = "center",
        valign = "top",
        width = "auto",
        maxWidth = 800,
        height = 28,
    }

    --- @type Panel
    local channeledResourceContainer = gui.Panel {
        flow = "horizontal",
        width = "auto",
        height = "auto",
        halign = "center",
    }

    g_channeledResourcePanel = gui.Panel {
        classes = { "collapsed" },
        width = "auto",
        height = "auto",
        vpad = 8,
        hpad = 16,
        borderFade = true,
        borderWidth = 12,
        tmargin = 2,
        bmargin = 2,
        flow = "vertical",
        halign = "center",
        valign = "center",
        bgimage = "panels/square.png",
        bgcolor = "#00000088",
        borderColor = "#00000088",

        channeledResourceTitle,
        channeledResourceContainer,

        data = {
            children = {},
        },

        styles = {
            {
                selectors = { "levelPanel" },
                width = 22,
                height = 22,
                hmargin = 2,
                valign = "center",
                fontSize = 18,
                color = Styles.textColor,
                textAlignment = "center",
                borderWidth = 1,
                bgimage = "panels/square.png",
                borderColor = "#ffffff55",
                bgcolor = "#ffffff22",
            },
            {
                selectors = { "levelPanel", "invalid" },
                color = "red",
                borderColor = "#99999955",
                bgcolor = "#99999922",
            },
            --Levels that would take the resource below zero. Selectable (the
            --creature has the Negative Heroic Resource attribute), but tinted
            --light red so it is clear you are going into the red.
            {
                selectors = { "levelPanel", "negative" },
                color = "#ff9999",
                borderColor = "#ff999955",
                bgcolor = "#ff999922",
            },
            --Essence amounts that would put the Summoner over their minion limit. Still
            --selectable; amber so it doesn't look like the light red used for going below zero.
            {
                selectors = { "levelPanel", "overMinionLimit" },
                color = "#ffcc66",
                borderColor = "#ffcc6655",
                bgcolor = "#ffcc6622",
            },
            {
                selectors = { "levelPanel", "~invalid", "hover" },
                borderColor = "#ffffffaa",
            },
            {
                selectors = { "levelPanel", "negative", "~invalid", "hover" },
                borderColor = "#ff9999aa",
            },
            {
                selectors = { "levelPanel", "selected" },
                borderColor = "#ffffffff",
                borderWidth = 2,
            },
            {
                selectors = { "levelPanel", "negative", "selected" },
                borderColor = "#ff9999ff",
                borderWidth = 2,
            },
        },

        focusspell = function(element)
            if g_token == nil then return end
            if g_currentAbility == nil or g_currentAbility.channeledResource == "none" then
                element:SetClass("collapsed", true)
                return
            end

            local resourcesTable = dmhub.GetTable(CharacterResource.tableName) or {}
            local resource = resourcesTable[g_currentAbility.channeledResource]
            if resource == nil then
                element:SetClass("collapsed", true)
                return
            end

            local resources = g_token.properties:GetResources()[resource.id] or 0
            local resourcesAvailable = resources - g_token.properties:GetResourceUsage(resource.id, resource.usageLimit)
            local baseCost = 0
            if g_currentAbility.resourceCost == g_currentAbility.channeledResource then
                --what we are channeling is also the base cost of the spell, so factor that in.
                resourcesAvailable = resourcesAvailable - ExecuteGoblinScript(g_currentAbility.resourceNumber, g_token.properties:LookupSymbol(g_currentSymbols), 0, "Determine resource number for " .. g_currentAbility.name)
                baseCost = ExecuteGoblinScript(g_currentAbility.resourceNumber, g_token.properties:LookupSymbol(g_currentSymbols), 0, "Determine resource number for " .. g_currentAbility.name)
            end

            --A creature with the "Negative Heroic Resource" attribute may drive the
            --resource below zero. resourcesAvailable is what they have in hand;
            --resourcesSpendable includes the amount they may go into the red for.
            --Levels between the two are offered but shown in light red.
            local negativeAllowance = resource:AllowResourceBelowZero(g_token.properties)
            local resourcesSpendable = resourcesAvailable + negativeAllowance

            --Cost reducers (e.g. sacrificed minions) take this much off the whole cost, never
            --below 1. ChipCost gives what a chip's charges add after that discount.
            local discount = tonumber(g_currentSymbols.costdiscount) or 0
            local function ChipCost(channeled)
                local total = baseCost + channeled
                return total - math.min(discount, math.max(0, total - 1)) - baseCost
            end

            if resourcesSpendable + discount <= 0 then
                element:SetClass("collapsed", true)
                return
            end

            channeledResourceTitle.text = StringInterpolateGoblinScript(g_currentAbility.channelDescription,
                g_token.properties) or ""
            local channelIncrement = g_currentAbility:ChannelIncrement()
            local maxChannel = g_currentAbility:MaxChannel(g_token.properties, g_currentSymbols)

            local added = false
            local children = element.data.children
            while ChipCost(#children * channelIncrement) <= resourcesSpendable and #children * channelIncrement <= maxChannel do
                local ncharges = #children
                local nresources = ncharges * channelIncrement
                local panel = gui.Label {
                    classes = { "levelPanel" },
                    text = tostring(ncharges * channelIncrement),
                    data = {
                        nresources = nresources,
                        ncharges = ncharges,
                        limitWarning = nil,
                    },
                    press = function(element)
                        if element:HasClass("invalid") == false then
                            g_channeledResourcePanel:FireEventTree("select", element.data.ncharges)
                        end
                    end,
                    hover = function(element)
                        if element.data.limitWarning ~= nil then
                            --valign top: the default sits below the chip, under the cursor.
                            gui.Tooltip{ text = element.data.limitWarning, valign = "top" }(element)
                        end
                    end,
                }

                children[#children + 1] = panel
                added = true
            end

            for i = 1, #children do
                local chipCost = ChipCost((i - 1) * channelIncrement)
                children[i].text = tostring(baseCost + chipCost)
                children[i].data.nresources = (i - 1) * channelIncrement
                --Collapse if either the player can't afford it OR the ability's
                --maxChannel limit excludes it. The maxChannel check is needed
                --because the add-children loop above only runs once (the while
                --grows children, never shrinks); when mode changes drop the
                --max, those previously-added chips need to hide here.
                children[i]:SetClass("collapsed", chipCost > resourcesSpendable or (i - 1) * channelIncrement > maxChannel)
                children[i]:SetClass("negative", chipCost > resourcesAvailable)
                children[i]:SetClass("selected", (i - 1) == g_currentSymbols.charges)

                --Hidden chips can't be picked, so skip the minion-limit check for them.
                local limitWarning = nil
                if not children[i]:HasClass("collapsed") then
                    limitWarning = DrawSteelActionBar.MinionLimitWarning(g_currentAbility, g_token.properties, g_currentSymbols, i - 1)
                end
                children[i].data.limitWarning = limitWarning
                children[i]:SetClass("overMinionLimit", limitWarning ~= nil)
            end

            if added then
                element.data.children = children

                channeledResourceContainer.children = children
            end

            element:SetClass("collapsed", false)
        end,
        defocusspell = function(element)
            element:SetClass("collapsed", true)
        end,

        select = function(element, charges)
            if g_channeledResourcePanel == nil then return end
            if g_currentAbility == nil then return end

            --recalculate with the new cost proposal.
            g_currentCostProposal = g_currentAbility:GetCost(g_token, { charges = charges, mode = g_currentSymbols.mode, costdiscount = g_currentSymbols.costdiscount })
            AppendImprovementCosts(g_currentCostProposal)
            g_currentSymbols.charges = charges

            CalculateSpellTargeting()
            g_castMessage:FireEvent("refresh")
            g_castModesPanel:FireEvent("refreshModes")
            g_forcedMovementTypePanel:FireEvent("refreshForcedMovement")

            g_channeledResourcePanel:FireEventTree("focusspell")
        end,
    }


    resultPanel = gui.Panel {
        id = "abilityController",
        classes = { "collapsed" },
        floating = true,
        width = "auto",
        height = "auto",
        valign = "bottom",
        halign = "center",
        flow = "vertical",
        y = -70,

        g_castMessageContainer,
        g_tokenSelectionContainer,


        g_forcedMovementTypePanel,

        m_altitudeController,
        m_shiftController,

        --reads the wheel while a flier picks an ability move destination.
        DrawSteelActionBar._flight.CreatePoller(),

        --rebuilds the target list when a creature is revealed or hides mid-targeting.
        DrawSteelActionBar._hiddenWatch.CreateWatcher(),

        g_ammoChoicePanel,
        g_synthesizedSpellsPanel,
        g_castChargesInput,

        g_channeledResourcePanel,

        castModeNotesPanel,
        g_castModesPanel,

        g_castControlsPanel,

        DrawSteelActionBar._castingTriggerCards.CreatePanel(),

        gui.Panel {
            width = "auto",
            height = "auto",
            flow = "horizontal",
            halign = "center",
            gui.Panel {
                --Fixed-size box so the Confirm button's scale animations do not
                --resize this row (uiscale affects layout). Sized for the button
                --at its largest: maxWidth 240 / height 35 at the 1.12 reveal pop.
                --Collapsed alongside the button by its setVisible event.
                classes = {"collapsed"},
                width = 270,
                height = 40,
                flow = "none",
                halign = "center",
                valign = "center",
                g_castButton,
            },
            g_skipButton,
        },

        multimonitor = {"targetobjects"},

        monitor = function(element)
            if g_currentAbility ~= nil then
                for _, targetToken in ipairs(dmhub.allTokensIncludingObjects) do
                    if targetToken.valid and targetToken.sheet ~= nil then
                        if targetToken.sheet.data.targetInfo ~= nil then
                            targetToken.sheet:FireEvent("untarget")
                        end
                    end
                end

                CalculateSpellTargeting()
            end
        end,

        create = function(element)
            element.data.oldIsCasting = gamehud.actionBarPanel.data.IsCastingSpell
            element.data.isCasting = function()
                return g_currentAbility
            end
            gamehud.actionBarPanel.data.IsCastingSpell = element.data.isCasting

            --A target prompt on screen (Lightfall's ally chooser) means a cast is
            --waiting on the player. The cast watchdog reads this so it does not
            --abandon a cast the player is still choosing for (JY7WM9BQ).
            element.data.oldIsPrompting = gamehud.actionBarPanel.data.IsPrompting
            element.data.isPrompting = function()
                local prompt = DrawSteelActionBar._openPrompt
                return prompt ~= nil and prompt.valid
            end
            gamehud.actionBarPanel.data.IsPrompting = element.data.isPrompting
        end,

        destroy = function(element)
            --A rebuilt bar (Refresh, code reload) installs its own IsCastingSpell before this
            --old controller is destroyed. Only put the old one back if nobody replaced ours.
            if gamehud and gamehud.actionBarPanel and gamehud.actionBarPanel.valid
                and gamehud.actionBarPanel.data.IsCastingSpell == element.data.isCasting then
                gamehud.actionBarPanel.data.IsCastingSpell = element.data.oldIsCasting
            end
            if gamehud and gamehud.actionBarPanel and gamehud.actionBarPanel.valid
                and gamehud.actionBarPanel.data.IsPrompting == element.data.isPrompting then
                gamehud.actionBarPanel.data.IsPrompting = element.data.oldIsPrompting
            end
        end,

        enable = function(element)
        end,

        disable = function(element)
            --Never cancel a cast that claimed the controller after the hide was
            --asked for: this event arrives too late to tell them apart itself.
            if DrawSteelActionBar.HideShouldSkipCancel() then
                return
            end
            --Rolling dice (an AI monster's, on a host who also plays a hero)
            --hides the whole bar. That is not the player leaving the cast: an
            --open target prompt comes back with the bar (C7YTDXC6).
            local prompt = DrawSteelActionBar._openPrompt
            if dmhub.GetSettingValue("__previewdice") and prompt ~= nil and prompt.valid then
                return
            end
            element:FireEvent("cancelCasting")
        end,

        applyImprovements = function(element)
            ApplyImprovements()
        end,

        --Switches the cast in progress to another mode, as pressing its mode button does.
        selectCastMode = function(element, modeIndex)
            SelectCastMode(modeIndex, false)
        end,

        beginCasting = function(element, ability, args)
            --if a wall live-placement session from previous targeting is still
            --uncommitted (e.g. the player picked another ability mid-targeting
            --without cancelling), tear those wall squares down now.
            do
                local buildWall = rawget(_G, "ActivatedAbilityBuildWallBehavior")
                if buildWall ~= nil then
                    buildWall.CancelPlacement()
                end
            end

            --A target prompt still open (e.g. Prompt When Resolving) is abandoned by
            --a new cast, as before. Done first: its teardown pops the caster it pushed.
            do
                local openPrompt = DrawSteelActionBar._openPrompt
                if openPrompt ~= nil and openPrompt.valid then
                    openPrompt:FireEvent("abandon", "a new cast began")
                end
            end

            if g_invokerInfo ~= nil and g_invokerInfo.oncast ~= nil then
                g_invokerInfo.oncast()
            end

            args = args or {}

            if g_actionBar == nil then return end
            --g_token can be non-nil but stale: the selected caster may have been
            --deleted/despawned (or the selection cleared) before this fires, especially
            --on the invoke path (FireEventTree "invokeAbility"). The reference survives
            --but .valid is false and .properties is nil, and everything below reads
            --g_token.properties (range, movement speed, compel attributes), so there is
            --no caster to begin a cast for.
            if g_token == nil or not g_token.valid or g_token.properties == nil then return end
            g_actionBar:FireEventTree("closemenu")

            ability = ability:SwitchModes(1)

            --[[ --code to make a 'charge' ability a charge.
            if args.fromui and ability:HasKeyword("Charge") then
                --find the charge ability and use it instead.
                local chargeAbility = nil
                for _,ability in ipairs(g_abilities) do
                    if ability.name == "Charge" and ability:HasKeyword("Melee") then
                        chargeAbility = DeepCopy(ability:MakeTemporaryClone())
                    end
                end

                if chargeAbility ~= nil then
                    --cook up a special version of the charge ability that always
                    --uses the current ability as the attack at the end of the charge.
                    local invoke = nil
                    for i=#chargeAbility.behaviors, 1, -1 do
                        if chargeAbility.behaviors[i].typeName == "ActivatedAbilityInvokeAbilityBehavior" then
                            invoke = chargeAbility.behaviors[i]
                            break
                        end
                    end

                    if invoke ~= nil then
                        invoke.abilityType = "named"
                        invoke.namedAbility = ability.name
                        invoke.promptText = "Choose target of " .. ability.name
                        ability = chargeAbility
                    end
                end
            end
            ]]

            g_currentAbility = ability
            g_targetsChosen = {}
            g_manualTargetChosen = false
            g_firstTarget = nil

            --transfer any packaged targets over. Token targets go in g_targetsChosen;
            --loc targets (e.g. a forced-move destination resolved by an AI prompt
            --handler) seed m_positionTargetsChosen below so emptyspace/straightline
            --targeting treats them exactly like a player's destination click.
            local packagedLocTargets = {}
            if args.targets ~= nil then
                for _,target in ipairs(args.targets) do
                    if target.token ~= nil then
                        g_targetsChosen[#g_targetsChosen + 1] = target.token.charid
                    elseif target.loc ~= nil then
                        packagedLocTargets[#packagedLocTargets + 1] = { loc = target.loc }
                    end
                end
            end

            --An ability an object grants to the creatures next to it (a Field
            --Ballista's Move or Deactivate) can only target that object, so it
            --starts with it targeted and goes ahead without a click on it. One
            --that targets a square (throwing a Candelabra) picks its square as
            --usual.
            local grantingid = ability:try_get("grantingObjectTokenId")
            if grantingid ~= nil and #g_targetsChosen == 0 and ability.targetType == "target" then
                g_targetsChosen[1] = grantingid
                ability = ability:MakeTemporaryClone()
                ability.castImmediately = true
                g_currentAbility = ability
            end

            if g_targetsChosen ~= nil then
                g_firstTarget = g_targetsChosen[1]
            end
            m_positionTargetsChosen = {}
            for _,target in ipairs(packagedLocTargets) do
                m_positionTargetsChosen[#m_positionTargetsChosen + 1] = target
            end
            g_pointTargeting = {}

            gui.SetFocus(element)

            g_synthesizedSpellsPanel:SetClass("collapsed", true)
            SetAltitudeMode(nil)

            g_currentSymbols = table.union(
                { cast = args.cast, mode = 1, charges = ability:DefaultCharges(), spellname = ability.name },
                args.symbols or {})

            --if we have a 'duration effect' on this ability we apply it while casting,
            --so that we can get its effects during casting. E.g. if their movement increases
            --for pathfinding, or the Charging attribute blocks difficult terrain.
            --This is mode-aware: behaviors with a filterTarget gate apply only when the
            --gate passes for the selected mode. It must run before the movement-speed
            --pathfind clamp below so a Movement-Speed bump widens the reachable area.
            ClearCastingDurationEffects()
            RefreshCastingDurationEffects()

            --limit any pathfinding moves to the creature's current movement speed
            local targetingType = ability:try_get("targeting", "direct")
            if targetingType == "pathfind" then
                local range = ability:GetRange(g_token.properties, g_currentSymbols)
                local movementSpeed = g_token.properties:CurrentMovementSpeed()
                if range > movementSpeed then
                    ability = ability:MakeTemporaryClone()
                    ability.range = movementSpeed
                    g_currentAbility = ability
                    if movementSpeed <= 0 then
                        ability.castImmediately = true
                        ability.targetType = "self"

                        local token = g_token

                        dmhub.Coroutine(function()
                            coroutine.yield(0.01)
                            local abilityBase = MCDMUtils.GetStandardAbility("Float Text")
                            if abilityBase and token.valid then
                                local abilityClone = DeepCopy(abilityBase)
                                MCDMUtils.DeepReplace(abilityClone, "<<text>>", "Cannot Move")
                                abilityClone.behaviors[1].color = "#FF0000"
                                ActivatedAbilityInvokeAbilityBehavior.ExecuteInvoke(token, abilityClone, token, "prompt", {}, {})
                            end
                        end)

                    end
                end
            end

            local compelToward = g_token.properties:CalculateNamedCustomAttribute("Compel Movement Toward")
            if compelToward ~= 0 then
                local tokens = dmhub.allTokens
                for _,tok in ipairs(tokens) do
                    if Utils.HashGuidToNumber(tok.charid) == compelToward then
                        g_currentSymbols.compeltoward = tok.properties
                        break
                    end
                end
            end

            local compeladjacent = g_token.properties:CalculateNamedCustomAttribute("Compel Movement Adjacent")
            if compeladjacent ~= 0 then
                local tokens = dmhub.allTokens
                for _,tok in ipairs(tokens) do
                    if Utils.HashGuidToNumber(tok.charid) == compeladjacent then
                        g_currentSymbols.compeladjacent = tok.properties
                        break
                    end
                end
            end

            g_currentCostProposal = ability:GetCost(g_token, g_currentSymbols)
            AppendImprovementCosts(g_currentCostProposal)

            g_targetInfo = CreateTargetInfo(g_currentAbility)

            --Clear any squad-strike minion->target locks from a previous cast.
            g_squadPendingLockMinion = nil
            ActivatedAbility.ClearSquadTargetingState()

            g_castMessageContainer:SetClass("collapsed", true)
            g_tokenSelectionContainer:SetClass("collapsed", true)
            g_castButton:FireEvent("setVisible", false)

            --Reset cast-control state for this new cast and refresh the controls panel.
            --Each control's render() builds widgets and may mutate g_castControlState.
            g_castControlState = {}
            if g_castControlsPanel ~= nil and g_castControlsPanel.valid then
                g_castControlsPanel:FireEvent("refreshCastControls")
            end

            if ability.targetType ~= 'self' and ability.targetType ~= 'target' and ability.targetType ~= 'all' and ability.targetType ~= 'areatemplate' then
                --make this get map events.
                g_abilityController.mapfocus = true
            else
                g_abilityController.mapfocus = false
            end

            element.captureEscape = true

            element:SetClass("collapsed", false)

            if ability:GetCastingEmote() ~= nil then
                g_castingEmoteSet = ability:GetCastingEmote()
                g_token.properties:Emote(g_castingEmoteSet, { start = true, ttl = 20 })
            end

            dmhub.blockTokenSelection = true

            --Don't force cast when beginning casting
            --Abilities with prompts need to wait for user input
            CalculateSpellTargeting(false, true)

            g_channeledResourcePanel:FireEventTree("focusspell")

            --A scripted invoke can preselect every target and still require the player
            --to accept an optional rider. Leave that cast on Confirm/Skip so declining
            --does not resolve the effect or spend its resource cost. An invoked
            --multi-mode ability waits the same way so the player can pick the mode.
            local awaitsModeChoice = g_currentAbility ~= nil and g_currentSymbols.invoked
                and g_currentAbility.multipleModes and #g_currentAbility:try_get("modeList", {}) > 1
            if g_currentAbility ~= nil and g_currentAbility.castImmediately
                and g_currentAbility:try_get("promptOverride") == nil
                and (not awaitsModeChoice)
                and (not g_castButton:HasClass("collapsed")) then
                g_castButton:FireEvent("press")
            end


            if g_currentAbility ~= nil and (g_currentAbility.targetType == "emptyspace" or g_currentAbility.targetType == "anyspace") then
                local movementType = g_currentAbility:GetMovementType(g_token, g_currentSymbols)
                local shifting = (movementType == "shift")
                if shifting then
                    m_shiftController:FireEventTree("beginCasting")
                    m_shiftController:SetClass("collapsed", false)
                else
                    m_shiftController:SetClass("collapsed", true)
                end
            else
                m_shiftController:SetClass("collapsed", true)
            end

            --see if there are any triggers that can apply to this cast.
            ClearCastingTriggers()
            if g_currentAbility ~= nil then
                local triggers = {}
                local triggerSymbols = table.shallow_copy(g_currentSymbols)
                triggerSymbols.ability = GenerateSymbols(g_currentAbility)
                triggerSymbols.caster = g_token.properties:LookupSymbol()
                triggerSymbols.targetcount = g_currentAbility:GetNumTargets(g_token, g_currentSymbols)
                for _, triggerToken in ipairs(dmhub.allTokens) do
                    for _, mod in ipairs(triggerToken.properties:GetActiveModifiers()) do
                        mod.mod:TriggerModsCastingAbility(mod, triggerToken, g_token, g_currentAbility, triggerSymbols,
                            triggers)
                    end
                end

                if #triggers > 0 then
                    m_castingTriggers = {}
                    for _, trigger in ipairs(triggers) do
                        local token = dmhub.GetTokenById(trigger.charid)
                        if token ~= nil then
                            token:ModifyProperties {
                                description = "Trigger Casting",
                                undoable = false,
                                execute = function()
                                    token.properties:DispatchAvailableTrigger(trigger)
                                end,
                            }
                            m_castingTriggers[#m_castingTriggers + 1] = trigger
                        end
                    end
                    m_castingTriggers = triggers
                    m_castingTriggersOwnerPanel = element
                    m_castingTriggersCache = {}
                    element.monitorGame = "/characters"
                    DrawSteelActionBar._castingTriggerCards.Refresh()
                end
            end
        end,

        monitorGameEvent = "refreshCharacters",
        refreshCharacters = function(element)
            if m_castingTriggers == nil or #m_castingTriggers == 0 then
                return
            end

            --build a new list rather than removing in place: table.remove inside a
            --numeric for skips the next entry and indexes past the end. Forward order
            --is kept so the last newly-triggered targetcount still wins.
            local keptTriggers = {}
            for _, castingTrigger in ipairs(m_castingTriggers) do
                local triggerToken = dmhub.GetTokenById(castingTrigger.charid)
                if triggerToken == nil or not triggerToken.valid then
                    keptTriggers[#keptTriggers + 1] = castingTrigger
                else
                    local availableTriggers = triggerToken.properties:GetAvailableTriggers() or {}
                    local availableTrigger = availableTriggers[castingTrigger.id]
                    if availableTrigger ~= nil then
                        keptTriggers[#keptTriggers + 1] = availableTrigger

                        if availableTrigger.triggered and (not m_castingTriggersCache[availableTrigger.id]) then
                            m_castingTriggersCache[availableTrigger.id] = true

                            if availableTrigger.params.targetcount ~= nil then
                                g_currentSymbols.targetcount = availableTrigger.params.targetcount
                                g_currentSymbols.numtargetsoverride = availableTrigger.params.targetcount
                                CalculateSpellTargeting()
                            end
                        end
                    end
                end
            end
            m_castingTriggers = keptTriggers
            DrawSteelActionBar._castingTriggerCards.Refresh()
        end,
        clearCastingTriggers = function(element)
            element.monitorGame = nil
        end,



        finishCasting = function(element)
            element:FireEvent("cancelCasting")
        end,

        --- @param opts nil|{norefresh: nil|boolean} norefresh when called from inside the bar's own refresh
        cancelCasting = function(element, opts)
            --An open target prompt sits inside the controller this is about to hide, where
            --nobody could answer it. Close it first: its cancel callback releases the waiting
            --ability, and it removes its own caster token before the cast's one below.
            --Read both now: the teardown clears them.
            local openPrompt = DrawSteelActionBar._openPrompt
            local promptTeardown = DrawSteelActionBar._openPromptTeardown
            if promptTeardown ~= nil then
                promptTeardown()
            end
            if openPrompt ~= nil and openPrompt.valid then
                openPrompt:DestroySelf()
            end

            --Director overview (slice (e)): whatever ended this cast, the
            --pending implicit-claim record dies with it.
            g_overviewCastPending = nil

            --no target list any more, so the Hidden watch has nothing to rebuild.
            DrawSteelActionBar._hiddenWatch.signature = nil

            ClearCastingTriggers()

            ClearCastingDurationEffects()

            --Taken before running for the same re-entrancy reason as ClearCastingDurationEffects.
            local destructors = g_castingDestructors
            g_castingDestructors = {}
            for _, destructor in ipairs(destructors) do
                destructor()
            end

            if g_invokerInfo ~= nil and g_invokerInfo.oncancel ~= nil then
                g_invokerInfo.oncancel()
            end

            g_invokerInfo = nil

            -- Clear improvement state so the sidebar can clean up.
            m_activeImprovements = {}

            for k, token in pairs(dmhub.tokenInfo.tokens) do
                if token.valid and token.sheet ~= nil and token.sheet.data.targetInfo ~= g_targetInfo then
                    token.sheet:FireEvent("untarget")
                    token.sheet.data.targetInfo = nil
                end
            end

            if g_token ~= nil and g_token.valid then
                g_token:ClearMovementArrow()
                if g_pointTargeting ~= nil and g_pointTargeting.showingWarningArrows then
                    BroadcastMovementPlan(g_token, nil, nil)
                    g_pointTargeting.showingWarningArrows = false
                end
            end

            dmhub.blockTokenSelection = false

            TryPopCasterToken()

            if gui.GetFocus() == element then
                gui.SetFocus(nil)
            end

            CharacterPanel.HideAbility(g_currentAbility)

            RemoveTokenTargeting()

            g_squadPendingLockMinion = nil
            ActivatedAbility.ClearSquadTargetingState()

            ClearPointTargeting()

            SetTargetsInRadius({})

            g_currentAbility = nil
            g_currentSymbols = {}
            FreeTargetLineOfSightRays()

            --Free any hide-prompt sight-line arrows owned by the cast prompt.
            if g_filterSightlines.owner == "castPrompt" then
                ClearFilterSightlineRays()
            end
            element.mapfocus = false
            element.captureEscape = false

            if g_channeledResourcePanel ~= nil then g_channeledResourcePanel:SetClass("collapsed", true) end
            if g_castControlsPanel ~= nil and g_castControlsPanel.valid then
                g_castControlsPanel.children = {}
                g_castControlsPanel:SetClass("collapsed", true)
            end
            g_activeCastControls = {}
            g_castControlState = {}
            m_allowedAltitudeCalculator = nil
            SetAltitudeMode(nil)
            DrawSteelActionBar._flight.Reset()

            if g_actionBar ~= nil then g_actionBar:SetClassTree("invokingAbility", false) end
            if g_abilityController ~= nil then g_abilityController.mapfocus = false end

            --Explicit, not just via ClearLineOfSightMark: the central teardown for every
            --way a cast ends, so nothing can strand the diagram.
            CrossSection.ClearAttack()
            ClearLineOfSightMark()
            ClearRadiusMarkers()

            if g_token ~= nil and g_token.valid and g_castingEmoteSet ~= nil then
                local emote = g_castingEmoteSet
                g_token.properties:Emote(emote, { start = false, ttl = 20 })

                g_castingEmoteSet = nil
            end

            element:SetClass("collapsed", true)

            --If another token was selected while targeting, show its abilities now.
            if (opts == nil or not opts.norefresh) and #g_casterTokenStack == 0 and g_actionBar ~= nil and g_actionBar.valid then
                local selected = DrawSteelActionBar._operate.BaseBarToken()
                local selectedid = selected ~= nil and selected.charid or nil
                local boundid = (g_token ~= nil and g_token.valid) and g_token.charid or nil
                if selectedid ~= boundid then
                    g_actionBar:FireEventTree("refresh")
                end
            end
        end,

        chooseTargetToken = function(element, options)
            element:FireEvent("chooseTarget", options)
        end,

        chooseTarget = function(element, options)
            --A cast the Monster AI plays answers its own "choose the next target"
            --prompt (MonsterAI.AnswerTargetChoiceForAI), so nobody is asked.
            local monsterAI = rawget(_G, "MonsterAI")
            if options ~= nil and monsterAI ~= nil and monsterAI.AnswerTargetChoiceForAI ~= nil
                and monsterAI.AnswerTargetChoiceForAI(options) then
                return
            end
            if g_actionBar == nil then
                --No action bar means nobody will ever answer this prompt.
                --Cancel it so the ability doesn't hang waiting.
                if options ~= nil and options.cancel ~= nil then
                    options.cancel()
                end
                return
            end
            ClearRadiusMarkers()

            --A candidate removed from the map (deleted, or despawned like a dead
            --minion) is nothing the ability can act on, so a prompt must not wait for it.
            local function OnMap(tok)
                return tok ~= nil and tok.valid and not tok.despawned
            end

            --Drop candidates that left the map before the prompt opened. With none
            --left, answer as Escape would: the ability goes on with nothing chosen.
            local candidates = options.targets or {}
            if #candidates > 0 then
                local onMap = table.filter(candidates, OnMap)
                if #onMap == 0 then
                    print("TARGETPROMPT:: every candidate has left the map, skipped:", tostring(options.prompt))
                    if options.cancel ~= nil then
                        options.cancel()
                    end
                    return
                end
                options.targets = onMap
            end

            --reasons[charid] = reason string for targets that pass the
            --all-inclusive filter but fail a "reasoned" filter. These targets
            --stay visible (with a tooltip) but cannot be chosen by players.
            local reasons = options.reasons or {}

            --retarget prompts with exactly one legal choice resolve without asking.
            if options.autoPickSole then
                local sole = RuleUtils.SoleRetargetCandidate(options.targets, reasons)
                if sole ~= nil then
                    options.choose(sole)
                    return
                end
            end

            -- Only when the Monster AI is the one choosing: auto-picking for anyone
            -- else would skip the "Prompt When Resolving" option on PowerRollBehavior.
            -- A retarget is chosen by the trigger's owner, not the striking monster.
            local chooserToken = options.chooserToken or options.sourceToken
            --Also while an AI cast runs on this client and no person plays the
            --chooser: an ability the AI's caster invokes on a struck monster
            --(Your Allies Cannot Save You!) asks with that monster as the source.
            local aiCastChooses = chooserToken ~= nil and creature.GetAIActivityInProgress() ~= nil
                and not chooserToken.playerControlled
            if chooserToken ~= nil and (creature.IsTokenAIControlled(chooserToken.charid) or aiCastChooses) then
                --auto-pick the first target that isn't filtered out with a reason.
                local pick = options.targets[1]
                for _,t in ipairs(options.targets or {}) do
                    if reasons[t.charid] == nil then
                        pick = t
                        break
                    end
                end
                options.choose(pick)
                return
            end

            --One prompt at a time: a new one replaces any still open. This used to
            --happen as a side effect of focus loss (see the chooser's defocus).
            local openPrompt = DrawSteelActionBar._openPrompt
            if openPrompt ~= nil and openPrompt.valid then
                openPrompt:FireEvent("abandon", "replaced by a new prompt")
            end

            if options.sourceToken ~= nil and options.radius ~= nil then
                print("MovementRadius:: MARK", options.radius)
                AddRadiusMarker(options.sourceToken.locsOccupying, options.radius)
            end

            local targets = options.targets or {}
            local promptText = options.prompt or "Choose a target"
            --Clicking an unlocked object on the map opens it for editing, so point at the portraits instead.
            for _, candidate in ipairs(targets) do
                if candidate.valid and candidate.isObject then
                    promptText = promptText .. " (click the portrait below)"
                    break
                end
            end
            local choose = options.choose or function(target) end
            local cancel = options.cancel or function() end

            --True once a target has been picked: the teardown behaves differently
            --for a prompt that was answered than for one that was abandoned.
            local m_picked = false
            --Assigned below; PickTarget tears it down before handing the pick on.
            local targetChooser
            --This prompt's cleanup, assigned before anything can call it and run
            --exactly once: a pick runs it up front, since destroying the panel only
            --queues its destroy event to the end of the frame.
            local TeardownPrompt
            local m_tornDown = false

            --The one place a pick is committed, for both ways of making one:
            --clicking the token on the map, and pressing its portrait in the strip
            --under the prompt. Returns false when the candidate is refused, so the
            --caller can show that the click was seen.
            local function PickTarget(targetToken)
                --A second press can arrive before the strip's children are gone
                --(their destroy is deferred), and committing twice would answer
                --the prompt twice -- for a prompt loop, eating two targets.
                if m_picked then
                    return true
                end
                --A creature that left the map while the prompt waited still has a
                --portrait in the strip; refuse it, as there is nothing left to act on.
                if targetToken ~= nil and not OnMap(targetToken) then
                    return false
                end
                --a reasoned filter keeps a target visible (with a tooltip
                --reason) but blocks players from choosing it under strict
                --targeting. Directors bypass this.
                if targetToken ~= nil and reasons[targetToken.charid] ~= nil
                    and (not dmhub.isDM) and dmhub.GetSettingValue("strict:targeting") then
                    return false
                end
                m_picked = true

                --Tear down BEFORE handing the pick on: the teardown clears radius
                --markers, prompt text and target highlights, so running it after
                --would wipe the UI of whatever the pick opens next.
                TeardownPrompt()
                if targetChooser ~= nil and targetChooser.valid then
                    targetChooser:DestroySelf()
                end

                choose(targetToken)
                return true
            end

            gui.SetFocus(nil)

            --The chooser lives inside the action bar, and "refresh" hides the
            --whole bar when there is no token to show. An off-turn cast fired
            --from the initiative bar (villain actions) with nothing selected
            --pops its caster the moment the cast begins, so a behavior that
            --then prompts for a target (Prompt When Resolving) would build its
            --prompt inside a hidden bar: the cast silently waits on a choice
            --nobody can see. Push the prompt's source token as the caster for
            --the life of the chooser so the bar shows it; popped in destroy.
            local pushedSourceToken = false
            if options.sourceToken ~= nil and options.sourceToken.valid then
                local shownToken = g_token --[[@as nil|CharacterToken]]
                if #g_casterTokenStack == 0 then
                    shownToken = DrawSteelActionBar._operate.SelectedBoardToken()
                end
                if shownToken == nil or not shownToken.valid then
                    PushCasterToken(options.sourceToken)
                    pushedSourceToken = true
                end
            end

            TeardownPrompt = function()
                if m_tornDown then
                    return
                end
                m_tornDown = true
                if DrawSteelActionBar._openPrompt == targetChooser then
                    DrawSteelActionBar._openPrompt = nil
                    DrawSteelActionBar._openPromptTeardown = nil
                end
                if g_castMessage ~= nil then
                    g_castMessage.data.promptText = ''
                    g_castMessage:FireEvent("refresh")
                end
                if g_tokenSelectionContainer ~= nil and g_tokenSelectionContainer.valid then
                    g_tokenSelectionContainer:FireEvent("settokens", nil)
                end
                --Collapsing is safe on both paths: the cast a pick goes on to start
                --claims the controller back, and the hide records itself so the late
                --disable does not cancel that new cast.
                DrawSteelActionBar.RequestControllerCollapse()
                ClearRadiusMarkers()
                for _, tok in ipairs(targets) do
                    if tok ~= nil and tok.valid and tok.sheet ~= nil then
                        tok.sheet.data.targetInfo = nil
                        tok.sheet.data.targetValid = nil
                        tok.sheet.data.targetBlocked = nil
                        tok.sheet:FireEvent("untarget")
                    end
                end
                gui.SetFocus(nil)
                g_actionBar:SetClassTree("choosingTarget", false)
                if pushedSourceToken then
                    pushedSourceToken = false
                    TryPopCasterToken()
                    if g_actionBar ~= nil and g_actionBar.valid then
                        g_actionBar:FireEvent("refresh")
                    end
                end
                --Last, for the same reason a pick hands on last: whatever an
                --abandoned prompt starts must not be cleared by the rest of this.
                if not m_picked then
                    cancel()
                end
            end

            g_actionBar:FireEvent("refresh")

            g_actionBar:SetClassTree("choosingTarget", true)

            g_tokenSelectionContainer:FireEvent("settokens", targets, {
                choose = function(tok)
                    return PickTarget(tok)
                end,
                reasons = reasons,
            })

            g_castMessage.data.promptText = promptText
            g_castMessage:FireEvent("refresh")
            --This handler is part of the ability controller, so it exists.
            ---@cast g_abilityController -nil
            g_abilityController:SetClass("collapsed", false)
            g_castButton:FireEvent("setVisible", false)

            --a bare token pick has no movement: never show the shift toggle,
            --which may have been left visible by a previous shift-move cast.
            m_shiftController:SetClass("collapsed", true)


            targetChooser = gui.Panel {
                width = 1,
                height = 1,
                escapeActivates = true,
                escapePriority = EscapePriority.CANCEL_ACTION_BAR,
                captureEscape = true,
                escape = function(element)
                    print("TARGETPROMPT:: cancelled with Escape:", promptText)
                    element:DestroySelf()
                end,
                --Losing focus is NOT a cancel. A trigger card, the roll dialog or a
                --mandatory trigger can take focus the moment the prompt opens, and
                --cancelling then dropped every target of a Prompt When Resolving
                --roll (HAZG563Y). A pick, Escape or "abandon" ends the prompt.
                defocus = function(element)
                    if not m_tornDown then
                        print("TARGETPROMPT:: lost focus, staying open:", promptText)
                    end
                end,
                --Fired when a new cast or prompt takes the bar, or when every candidate
                --has left the map. Tears down now, not at end of frame, so a new prompt
                --that replaced this one keeps its UI.
                abandon = function(element, reason)
                    print("TARGETPROMPT:: abandoned (" .. tostring(reason) .. "):", promptText)
                    TeardownPrompt()
                    element:DestroySelf()
                end,
                destroy = function()
                    TeardownPrompt()
                end,
                --Candidates can also leave the map while the prompt waits (a summon
                --removed at 0 Stamina). Once none is left, close it as Escape would.
                thinkTime = 0.2,
                think = function(element)
                    if not m_tornDown and #targets > 0 and #table.filter(targets, OnMap) == 0 then
                        element:FireEvent("abandon", "every candidate has left the map")
                    end
                end,
            }


            local targetInfo = {
                type = "ActivatedAbility",
                guid = dmhub.GenerateGuid(),
                execute = function(targetToken, info) --info has {targetEffects = {list of effect panels}}
                    PickTarget(targetToken)
                end,
            }

            for _, tok in ipairs(targets) do
                if tok.valid and tok.sheet ~= nil then
                    if tok.sheet.data.targetInfo ~= nil then
                        tok.sheet.data.targetInfo = nil
                        tok.sheet:FireEvent("untarget")
                    end
                    tok.sheet.data.targetInfo = targetInfo
                    local reason = reasons[tok.charid]
                    tok.sheet.data.targetValid = reason == nil
                    tok.sheet.data.targetBlocked = nil
                    if reason ~= nil then
                        tok.sheet:FireEvent("target", { valid = false, reason = reason, classes = { 'invalid' } })
                    else
                        tok.sheet:FireEvent("target", {})
                    end
                end
            end

            g_actionBar:AddChild(targetChooser)
            gui.SetFocus(targetChooser)
            DrawSteelActionBar._openPrompt = targetChooser
            --Lets cancelCasting close this prompt cleanly instead of stranding it.
            DrawSteelActionBar._openPromptTeardown = TeardownPrompt
        end,

        --- @param invokerInfo nil|{oncast: nil|function, oncancel: nil|function}
        invokeAbility = function(element, casterToken, ability, symbols, invokerInfo, options)
            options = options or {}
            gui.SetFocus(nil)

            if g_actionBar == nil then return end

            --The caster can be removed/despawned before this invoke fires: invokes whose
            --caster is a parent-ability target (invokeOnCaster == false) route through
            --ExecuteInvoke, which yields waiting for the action bar, so the target token can
            --die in between. A gone caster has .valid == false / .properties == nil; there is
            --nothing to cast, and proceeding would hide the drawers via
            --SetClassTree("invokingAbility", true) below and never clear them (only
            --cancelCasting clears it, and no cast begins) -- stranding the bar hidden.
            if casterToken == nil or not casterToken.valid or casterToken.properties == nil then
                return
            end

            --DIAG: anchor invoke prompts in the log for the prompt-hang
            --investigation. Safe to keep.
            print(string.format("PROMPTDIAG:: invokeAbility caster=%s ability=%s instantCast=%s prompt=%s T=%.2f",
                tostring(casterToken.name or casterToken.charid), tostring(ability.name),
                tostring(options.instantCast), tostring(ability:try_get("promptOverride")), dmhub.Time()))

            g_invokerInfo = invokerInfo
            symbols.invoked = true

            PushCasterToken(casterToken)
            g_actionBar:FireEvent("refresh")

            g_actionBar:SetClassTree("invokingAbility", true)

            ability = DeepCopy(ability)
            --instantCast means the invoke already resolved its targets (AI prompt
            --handler or scripted resolution): cast as soon as targeting is satisfied
            --instead of waiting for a manual press of the cast button.
            if options.instantCast then
                ability.castImmediately = true
            end
            CharacterPanel.DisplayAbility(casterToken, ability)
            CharacterPanel.HighlightAbilitySection{
                ability = ability,
                caster = casterToken,
                section = "target",
            }
            element:FireEvent("beginCasting", ability, { symbols = symbols, targets = options.targets })

            --[[
            local spellPanel = GetSpellPanel(nil, nil, ability,
                { destroyOnDefocus = true, invoking = true, forceCasterToken = casterToken, adoptCasterToken = true })
            element:AddChild(spellPanel)
            --spellPanel:SetClass("collapsed", true)
            gui.SetFocus(spellPanel)
            spellPanel.data.stickyFocus = true
            spellPanel.data.blockFocus = true
            --]]

            g_synthesizedSpellsPanel:FireEvent("refreshSpell", { forceCasterToken = casterToken, instantCast = options.instantCast, targets = options.targets })
        end,

        highlightTargetToken = function(element, targetToken)
            if g_token == nil or not g_token.valid or g_currentAbility == nil then
                return
            end
            element:FireEvent("unhighlightTargetToken")

            --While a squad minion is armed for a lock, preview the ray from
            --THAT minion: clicking will lock this pair, so the hover arrow
            --should show the armed minion attacking, not the auto-assigned
            --(closest) one. Hovering another squad minion falls through to
            --normal handling.
            if SquadStrikeActive() and g_squadPendingLockMinion ~= nil and g_squadPendingLockMinion.valid
                and not SquadIsActiveMinionToken(targetToken) then
                local range = g_currentAbility:GetRange(g_token.properties, g_currentSymbols)
                m_markLineOfSight = dmhub.MarkLineOfSight(g_squadPendingLockMinion, targetToken, g_squadPendingLockMinion.properties:GetPierceWalls(), GetArrowColor(g_currentAbility, g_squadPendingLockMinion, targetToken), EffectiveArrowRange(g_squadPendingLockMinion, targetToken, range, g_currentAbility))
                if m_markLineOfSight ~= nil then
                    AddModifierLabelsToMarker(m_markLineOfSight, g_squadPendingLockMinion, targetToken, g_currentAbility, range)
                    m_markLineOfSight:AddLabel("Locked", "buff")
                    m_markLineOfSightToken = targetToken
                    m_markLineOfSightSourceToken = g_squadPendingLockMinion
                    CrossSection.ShowAttack(g_squadPendingLockMinion, targetToken)
                end
                return
            end

            local targets = BuildTargetsList()
            targets[#targets + 1] = {
                token = targetToken,
                loc = targetToken.loc,
            }

            local range = g_currentAbility:GetRange(g_token.properties, g_currentSymbols)
            g_currentSymbols.range = range
            local rays = g_currentAbility:GetTargetingRays(g_token, range, g_currentSymbols, targets)
            --GetTargetingRays declares its @return as table<{a, b}>[], which LuaLS reads as a
            --map keyed by the record; the elements are these (MCDMActivatedAbility.lua).
            ---@cast rays nil|{a: CharacterToken, b: CharacterToken, locked: nil|boolean}[]
            local rayCoversTarget = false
            if rays ~= nil then
                --the ability specifies the rays, we try to fish out the
                --new one to highlight and maintain any existing ones.
                for _, ray in ipairs(rays) do
                    if ray.b.charid == targetToken.charid then
                        rayCoversTarget = true
                        if m_targetLineOfSightRays[string.format("%s-%s", ray.a.charid, ray.b.charid)] == nil then
                            m_markLineOfSight = dmhub.MarkLineOfSight(ray.a, ray.b, ray.a.properties:GetPierceWalls(), GetArrowColor(g_currentAbility, ray.a, ray.b), EffectiveArrowRange(ray.a, ray.b, range, g_currentAbility))
                            AddModifierLabelsToMarker(m_markLineOfSight, ray.a, ray.b, g_currentAbility, range)
                            m_markLineOfSightToken = targetToken
                            --The arrow can start at a squad minion or at another creature the ability
                            --is used from. The attack diagram, and the arrow kept after a click, must
                            --start there too, or the diagram is drawn from the wrong creature.
                            m_markLineOfSightSourceToken = ray.a
                        end
                        break
                    end
                end
            end
            if rays == nil or not rayCoversTarget then
                --No squad rays, or no squad member reaches the hovered target: draw from
                --wherever this target is measured from.
                local ray, originToken = DrawSteelActionBar.MarkTargetArrow(targetToken, range)
                m_markLineOfSight = ray
                if ray ~= nil then
                    m_markLineOfSightToken = targetToken
                    m_markLineOfSightSourceToken = originToken
                end
            end

            --The attack cross-section for the arrow just drawn (collapses itself for a flat shot).
            if m_markLineOfSightToken == targetToken and m_markLineOfSightSourceToken ~= nil then
                CrossSection.ShowAttack(m_markLineOfSightSourceToken, targetToken)
            end
            --Chain abilities (Shadow's Chain Reaction): preview every creature the chain would
            --reach with red links, so the player can pick the best first target.
            if g_currentAbility ~= nil and ActivatedAbilityChainReachBehavior ~= nil then
                for _, behavior in ipairs(g_currentAbility.behaviors or {}) do
                    if behavior.typeName == "ActivatedAbilityChainReachBehavior" then
                        local _, links = ActivatedAbilityChainReachBehavior.ComputeChain(g_token, targetToken,
                            tonumber(behavior:try_get("chainRange", 3)) or 3, nil, g_currentAbility)
                        g_filterSightlines.ClearChainHover()
                        g_filterSightlines.chainHover = {}
                        for _, link in ipairs(links) do
                            --a link to a creature this player cannot see would give its position away.
                            local ray = nil
                            if dmhub.isDM or (link.from.canSee and link.to.canSee) then
                                ray = dmhub.HighlightLine{ color = "red", a = link.from.pos, b = link.to.pos }
                            end
                            if ray ~= nil then
                                g_filterSightlines.chainHover[#g_filterSightlines.chainHover+1] = ray
                            end
                        end
                        break
                    end
                end
            end
        end,

        unhighlightTargetToken = function(element, targetToken)
            g_filterSightlines.ClearChainHover()
            if targetToken == nil or targetToken == m_markLineOfSightToken then
                CrossSection.ClearAttack()
            end
            if m_markLineOfSight ~= nil and (targetToken == nil or targetToken == m_markLineOfSightToken) then
                m_markLineOfSight:Destroy()
                m_markLineOfSight = nil
                m_markLineOfSightToken = nil
                m_markLineOfSightSourceToken = nil
            end
        end,

        --map events that we get when in point targeting mode.
        --- @param element Panel
        --- @param loc Loc
        --- @param point nil|Vector3|'all' The hovered point; 'all' (with a nil loc) for the 'all' target type
        maphover = function(element, loc, point)
            element.data.lastHoverLoc = loc
            element.data.lastHoverPoint = point

            --tiered-jump shortfall markers are per-hovered-tile; rebuild below.
            ClearJumpShortfallMarkers()

            --diagnostic: cross-floor targeting trace. Throttled to changes only.
            if g_currentAbility ~= nil and (g_currentAbility.targetType == "emptyspace" or g_currentAbility.targetType == "anyspace") then
                local k = string.format("%s|%s", tostring(loc and loc.str or "nil"), tostring(loc and loc.floor or "nil"))
                if element.data._lastXFloorKey ~= k then
                    element.data._lastXFloorKey = k
                    print(string.format("XFLOOR:: maphover loc=%s loc.floor=%s caster.floor=%s targetType=%s targeting=%s",
                        tostring(loc and loc.str or "nil"),
                        tostring(loc and loc.floor or "nil"),
                        tostring(g_token and g_token.floorIndex or "nil"),
                        tostring(g_currentAbility.targetType),
                        tostring(g_currentAbility:try_get("targeting", "direct"))))
                end
            end

            if g_abilityController == nil then return end
            if g_token == nil or (not g_token.valid) then
                g_abilityController:FireEvent("cancelCasting")
                return
            end

            if g_currentAbility == nil then return end

            if g_pointTargeting == nil then
                return
            end

            local startingLoc = loc

            if g_pointTargeting.shapeConfirmedLoc ~= nil and (loc == nil or loc.str ~= g_pointTargeting.shapeConfirmedLoc.str) then
                g_pointTargeting.shapeConfirmedLoc = nil
            end

            if loc ~= nil and m_altitudeMode ~= nil then
                local info = { loc = loc, point = point, panel = element }
                m_altitudeController:FireEventTree("loc", info)
                loc = info.loc
            end

            --a list of targets we'll highlight.
            local filteredTargets = {}

            local targetColor = "white"
            --Teleport: the creature needs line of effect to the space it lands in. Worked
            --out here, before the arrow is drawn, so the arrow can turn red where it is
            --blocked; the square is drawn red with the reason, and mappress refuses it
            --under strict targeting. Keyed on the hovered loc so a press can match it.
            g_pointTargeting.teleportLoe = nil
            if loc ~= nil and DrawSteelActionBar.IsTeleportPick() then
                local loeReason, loeBreak = DrawSteelActionBar.TeleportLineOfEffectFailReason(g_token,
                    DrawSteelActionBar.TeleportAnchorLoc(g_token, loc))
                if loeReason ~= nil then
                    g_pointTargeting.teleportLoe = { key = startingLoc.str, reason = loeReason, obstructionDist = loeBreak }
                end
            end
            local clearMovementArrow = g_pointTargeting.showingMovementArrow
            local clearWarningArrows = g_pointTargeting.showingWarningArrows
            local prevShape = g_pointTargeting.shape
            if g_pointTargeting.fallingShape ~= nil then
                g_pointTargeting.fallingShape:Destroy()
                g_pointTargeting.fallingShape = nil
            end
            local destroyLabelsBeforeReturning = g_pointTargeting.labelsAtPathEnd ~= nil
            local destroyThroughCreatureLabels = g_pointTargeting.labelsAtThroughCreatures ~= nil
            local destroyFallDamageLabel = g_pointTargeting.fallDamageLabel ~= nil
            local destroyChargeJumpLabel = g_pointTargeting.chargeJumpLabel ~= nil
            g_pointTargeting.chargeJumpUnreachable = false
            g_pointTargeting.chargeJumpRequiresRoll = false
            local pathfinding = false
            if point ~= nil and g_currentAbility.targetType ~= "areatemplate" then
                --the hover below replaces the off-map wall outline.
                g_pointTargeting.offMapShapeKey = nil
                local radius = g_currentAbility:GetRadius(g_token.properties, g_currentSymbols)
                local shape = g_currentAbility.targetType
                local requireEmpty = false
                --set for teleport targeting: the landing altitude occupancy is checked at
                local teleportAltitude = nil

                local locOverride = g_currentAbility:try_get("casterLocOverride")

                local targetingType = g_currentAbility:try_get("targeting", "direct")

                if (shape == 'emptyspace' or shape == 'anyspace') and (targetingType == "pathfind" or targetingType == "vacated" or targetingType == "straightline" or targetingType == "straightpath" or targetingType == "straightpathignorecreatures") then
                    --only the 'all' target type hovers with a nil loc (point == 'all'); a space target has a real one.
                    ---@cast loc -nil
                    if g_token.creatureDimensions.x > 1 and g_token.creatureDimensions.x % 2 == 1 then
                        for i = 3, g_token.creatureDimensions.x, 2 do
                            loc = loc.west.south
                        end
                    end
                end

                if shape == "line" and #m_positionTargetsChosen == 0 then
                    --shape is the ability's targetType here, so the hover is a real point, not 'all'.
                    ---@cast point Vector3
                    local lineDistance = g_currentAbility:GetLineDistance(g_token.properties, g_currentSymbols)
                    --still choosing the starting point of the line.
                    g_pointTargeting.shape = dmhub.CalculateShape {
                        shape = "cylinder",
                        targetPoint = point,
                        token = g_token,
                        range = lineDistance,
                        radius = 1,
                        locOverride = g_currentAbility:try_get("casterLocOverride"),
                        requireEmpty = requireEmpty,
                        emptyMayIncludeSelf = true,
                    }
                    
                elseif (shape == "emptyspace" or shape == "anyspace") and (targetingType == "pathfind" or targetingType == "vacated") then
                    pathfinding = true

                    local waypoints = {}
                    for _, pos in ipairs(m_positionTargetsChosen) do
                        waypoints[#waypoints + 1] = pos.loc
                    end

                    local movementType = g_currentAbility:GetMovementType(g_token, g_currentSymbols)
                    local shifting = (movementType == "shift")

                    --A creature that can fly dials its end altitude on the wheel (DrawSteelActionBar._flight).
                    local flight = DrawSteelActionBar._flight
                    local markOptions = { shifting = shifting, waypoints = waypoints }
                    markOptions.flightAltitude = flight.BeginPreview(flight.Applies(movementType))

                    --this branch is a space target, which hovers with a real loc (only 'all' has none).
                    ---@cast loc -nil
                    local movementInfo = g_token:MarkMovementArrow(loc, markOptions)

                    if movementInfo ~= nil then
                        flight.EndPreview(markOptions.flightAltitude, movementInfo.path.destination.altitude)
                    else
                        --no route: the cast will not move either.
                        flight.EndPreview(nil, nil)
                    end

                    if movementInfo ~= nil then
                        local targets = g_currentAbility:FindTargetsInMovementVicinity(g_token, movementInfo.path) or
                            filteredTargets
                        for _, target in ipairs(targets) do
                            filteredTargets[target.charid] = target
                        end

                        --Mirror the drag flow's movementplan broadcast so OA warning
                        --arrows show during ability-targeted movement too. The token-
                        --side handler in DrawSteelTokenHud.lua filters on movementType,
                        --so teleport/shift abilities get a no-op there.
                        BroadcastMovementPlan(g_token, movementInfo.path, movementType)
                        g_pointTargeting.showingWarningArrows = true
                        clearWarningArrows = false
                    end
                    g_pointTargeting.showingMovementArrow = true
                    clearMovementArrow = false

                    --Show the movement cross-section diagram for regular movement and
                    --shifts too, not just forced moves. GameHud gates it on vertical
                    --interest, so flat paths still show nothing.
                    if movementInfo ~= nil then
                        ShowMovementDiagram(g_token, movementInfo.path, cond(shifting, tr("Shift"), tr("Movement")))
                    end
                elseif shape == "emptyspace" and targetingType == "direct" then
                    --as above: a space target always hovers with a real loc.
                    ---@cast loc -nil
                    --Only draw the teleport arrow when the target is on the caster's floor.
                    --For cross-floor teleport the arrow would render on the caster's floor pointing
                    --at the wrong place; leave clearMovementArrow=true so any prior arrow is removed
                    --and the radius shape preview (rendered on the target floor) is the indicator.
                    --
                    --JUMPS are exempt: the engine resolves cross-floor jump targets (the jump line
                    --is walked on the caster's floor and the landing lifted onto the target floor),
                    --draws per-floor arrows, and the cross-section renders the ascend -- so the
                    --full jump preview works across floors.
                    local movementType = g_currentAbility:GetMovementType(g_token, g_currentSymbols)

                    --An emptyspace ability that is NOT the creature moving under its own power sets
                    --suppressMovementArrow -- e.g. choosing the square you fall into after being
                    --shaken off a creature you were climbing. The teleport-style arrow would draw
                    --from the caster's logical position, which for a climber is up on top of its
                    --mount and so renders parallax-shifted away from its sprite, and it would read
                    --as a teleport. The highlighted legal squares are the whole indicator; leaving
                    --clearMovementArrow set removes any arrow drawn before this.
                    if g_currentAbility:try_get("suppressMovementArrow", false) then
                        --no arrow.
                    elseif loc.floor == g_token.floorIndex or movementType == "jump" then

                        --A jump preview is built as a real jump (straightline + clears walls up to the
                        --jump distance) so the cross-section can arc it over those walls; matches the
                        --actual jump cast in AbilityRelocateCreature. Every other emptyspace/direct
                        --ability (teleport) uses the teleport-flag straight-line preview.
                        local markOptions = { teleport = true }
                        local jumpAlternates = nil
                        if movementType == "jump" then
                            local tierRadii = g_currentAbility:GetTargetingTierRadii(g_token, g_currentSymbols)
                            local jumpBehaviorType = rawget(_G, "ActivatedAbilityJumpBehavior")
                            if tierRadii ~= nil and jumpBehaviorType ~= nil then
                                --Tiered jump (roll-to-target): find the lowest tier whose
                                --jump actually lands on the hovered tile (distance AND
                                --height -- a tall wall or pillar inside a tier's distance
                                --still blocks it). When a ring carries a reachability set
                                --(ring.locSet, from CalculateJumpReachable) membership
                                --decides directly; otherwise a movement-arrow probe does.
                                --Lower tiers that fall short become shortfall previews: a
                                --marker on the tile they'd land on, and an alternate path
                                --for the movement diagram. Each probe's MarkMovementArrow
                                --replaces the last, so the final call below draws the
                                --arrow the player should see.
                                local distToTarget = g_token.loc:DistanceInTiles(loc)
                                local hoverKey = loc.xyfloorOnly.str
                                local requiredRing = nil
                                local alternates = {}
                                for _, ring in ipairs(tierRadii) do
                                    if ring.locSet ~= nil and ring.locSet[hoverKey] then
                                        requiredRing = ring
                                        break
                                    end

                                    local attemptLoc = jumpBehaviorType.ShortLandingLoc(g_token.loc, loc, ring.tiles)
                                    local info = g_token:MarkMovementArrow(attemptLoc, { jump = true, jumpHeight = ring.height })
                                    local landLoc = attemptLoc
                                    local path = nil
                                    if info ~= nil and info.path ~= nil then
                                        path = info.path
                                        if path.destination ~= nil then
                                            landLoc = path.destination
                                        end
                                    end

                                    --The probe decides in fallback mode (no reachability sets) and
                                    --for CROSS-FLOOR tiles, which the source-floor sets never contain.
                                    --Reach: arrive at the tile's x,y; for a SAME-floor target that is
                                    --enough (a jump into a chasm tile that falls through still reached
                                    --it), but a target on ANOTHER floor also demands landing on that
                                    --floor -- a jump that can't make the rise lands at the same x,y on
                                    --the caster's own floor (under the ledge), which is not a reach.
                                    local probeDecides = ring.locSet == nil or loc.floor ~= g_token.floorIndex
                                    local landsOnTarget = landLoc.x == loc.x and landLoc.y == loc.y and
                                        (loc.floor == g_token.floorIndex or landLoc.floor == loc.floor)
                                    if probeDecides and ring.tiles >= distToTarget and landsOnTarget then
                                        requiredRing = ring
                                        break
                                    end

                                    --An invisible ring's tier cannot be rolled (e.g. tier 1
                                    --under the Fury's Mighty Leaps), so it never lands short
                                    --there: no shortfall preview for it.
                                    if not ring.invisible then
                                        alternates[#alternates + 1] = { path = path, label = ring.label, tier = ring.tier, loc = landLoc, color = ring.color }
                                    end
                                end

                                if requiredRing == nil then
                                    --not reachable even at the top tier (too far or a
                                    --too-tall wall): the top tier's attempt IS the main
                                    --arrow; keep the lower tiers as shortfall previews.
                                    requiredRing = tierRadii[#tierRadii]
                                    g_jumpHoverUnreachable = true
                                    if #alternates > 0 then
                                        table.remove(alternates)
                                    end
                                end

                                for _, alternate in ipairs(alternates) do
                                    g_jumpShortfallMarkers[#g_jumpShortfallMarkers + 1] = dmhub.MarkLocs {
                                        locs = { alternate.loc },
                                        color = alternate.color,
                                    }
                                end

                                g_jumpHoverRequiredTier = requiredRing.tier
                                g_jumpShortfallMarkers.guaranteed = requiredRing.guaranteed == true
                                if #alternates > 0 then
                                    jumpAlternates = alternates
                                end
                                markOptions = { jump = true, jumpHeight = requiredRing.height }
                            else
                                local jumpHeight = math.floor((g_currentAbility:GetRange(g_token.properties, g_currentSymbols)/dmhub.unitsPerSquare) + 0.5)
                                markOptions = { jump = true, jumpHeight = jumpHeight }
                            end
                        end

                        if g_pointTargeting.teleportLoe ~= nil then
                            markOptions.errorFrom = g_pointTargeting.teleportLoe.obstructionDist
                        end
                        local movementInfo = g_token:MarkMovementArrow(loc, markOptions)
                        g_pointTargeting.showingMovementArrow = true
                        clearMovementArrow = false

                        if movementInfo ~= nil then
                            if movementType == "move" or movementType == "jump" then
                                BroadcastMovementPlan(g_token, movementInfo.path, movementType)
                                g_pointTargeting.showingWarningArrows = true
                                clearWarningArrows = false
                            end

                            --Show the movement cross-section diagram for teleports and jumps. GameHud
                            --always shows it for jumps (vertically interesting by definition) and gates
                            --teleports on interest; the label reflects the movement type.
                            local diagramLabel = tr("Movement")
                            local diagramTextOverride = nil
                            if movementType == "jump" then
                                diagramLabel = tr("Jump")
                                if g_jumpHoverUnreachable then
                                    diagramLabel = tr("Jump (cannot reach)")
                                elseif g_jumpHoverRequiredTier ~= nil and g_jumpHoverRequiredTier > 1 and not g_jumpShortfallMarkers.guaranteed then
                                    diagramLabel = string.format(tr("Jump (needs Tier %d)"), g_jumpHoverRequiredTier)
                                end
                                --The jump preview path already carries movementType=Jump and its
                                --jumpHeight from the engine, so the diagram arcs it over walls and
                                --rests it on the ground -- no teleport flag needed.
                            elseif movementType == "teleport" then
                                diagramLabel = tr("Teleport")
                                --The teleport preview LuaPath is built at the default "walk" type, so
                                --the cross-section would smooth an aimed-into-the-air landing back down
                                --to the ground (see MovementCrossSection.cs -- the ground-follow
                                --smoothing only skips airborne/teleport/forced paths). Flag the path as
                                --a teleport so the diagram keeps the dialed landing altitude and
                                --synthesizes the arrival fall for a non-flyer.
                                movementInfo.path.teleport = true
                                if g_pointTargeting.teleportLoe ~= nil then
                                    movementInfo.path.lineOfEffectBreak = g_pointTargeting.teleportLoe.obstructionDist
                                end
                            elseif movementType == nil then
                                --The ability moves nobody -- it PLACES something in the hovered
                                --square (a summon). The default "Movement: 3 squares" reads as the
                                --caster walking there and quotes a movement cost that is never
                                --spent, so name what actually arrives. GetPlacementName is nil for
                                --any other nil-movement ability, which keeps the old wording.
                                local placementName = g_currentAbility:GetPlacementName(g_token, g_currentSymbols)
                                if placementName ~= nil then
                                    diagramLabel = placementName
                                    diagramTextOverride = string.format(tr("%s appears here"), placementName)
                                    if movementInfo.path.numSteps ~= nil then
                                        local placementDist = movementInfo.path.numSteps * dmhub.unitsPerSquare
                                        diagramTextOverride = string.format(tr("%s appears here (%s %s away)"), placementName, MeasurementSystem.NativeToDisplayString(placementDist), string.lower(MeasurementSystem.UnitName()))
                                    end
                                end
                            end
                            ShowMovementDiagram(g_token, movementInfo.path, diagramLabel, jumpAlternates, nil, diagramTextOverride)
                        end
                    end
                elseif (shape == 'emptyspace' or shape == 'anyspace') and (targetingType == "straightline" or targetingType == "straightpath" or targetingType == "straightpathignorecreatures") then
                    --as above: a space target always hovers with a real loc.
                    ---@cast loc -nil
                    local waypoints = {}
                    for _, pos in ipairs(m_positionTargetsChosen) do
                        waypoints[#waypoints + 1] = pos.loc
                    end

                    g_currentSymbols.waypoints = waypoints

                    --[STRICTMOVE] diagnostic: once per hovered square, report whether the
                    --hovered tile is in the captured legal-tile set (the exact tiles the
                    --forced-move radius highlights) and whether enforcement is active.
                    --Throttled by loc to avoid log spam. Safe to remove once verified.
                    do
                        local dk = tostring(loc and loc.str or "nil")
                        if element.data._strictMoveDiagKey ~= dk then
                            element.data._strictMoveDiagKey = dk
                            print(string.format("[STRICTMOVE] hover=%s forcedmove=%s enforceActive=%s legalSet=%s inLegalSet=%s rejected=%s",
                                tostring(loc and loc.str or "nil"),
                                tostring(g_currentSymbols.forcedmovement or g_currentAbility:try_get("forcedMovement", "?")),
                                tostring(ForcedMoveEnforcementActive()),
                                tostring(g_forcedMoveLegalLocs ~= nil and "set" or "nil"),
                                tostring(g_forcedMoveLegalLocs ~= nil and loc ~= nil and (g_forcedMoveLegalLocs[loc.xyfloorOnly.str] == true)),
                                tostring(MoveTargetLocRejected(targetingType, loc))))
                        end
                    end

                    --Strict movement: a player may not preview a forced move to a square
                    --outside the tiles the forced-move radius highlights (g_forcedMoveLegalLocs,
                    --captured from the identical engine computation that draws the radius).
                    local movementInfo = nil
                    local flightRequested = nil
                    DrawSteelActionBar._flight.active = false
                    if not MoveTargetLocRejected(targetingType, loc) then
                        local markOptions, hasCharge = DrawSteelActionBar.StraightMoveArrowOptions(targetingType)
                        --A creature that can fly dials the altitude a Charge or rush ends at on the
                        --wheel (DrawSteelActionBar._flight); the line rises or falls to it evenly.
                        local flight = DrawSteelActionBar._flight
                        markOptions.flightAltitude = flight.BeginPreview(flight.AppliesToStraightMove(markOptions, hasCharge))
                        flightRequested = markOptions.flightAltitude
                        --A vertical move's dialed altitude is absolute; the engine wants it above the ground.
                        movementInfo = g_token:MarkMovementArrow(
                            cond(ActivatedAbility.IsVerticalForcedMovement(g_currentSymbols.forcedmovement or g_currentAbility:try_get("forcedMovement")),
                                ActivatedAbility.VerticalForcedMovementEngineLoc(loc, g_token.loc.altitude), loc),
                            markOptions)
                        --MarkMovementArrow's declared return omits the charge-jump fields the engine
                        --adds when charge options are passed (CharacterToken.cs MarkMovementArrow).
                        ---@cast movementInfo nil|{path: LuaPath, collideWith: nil|CharacterToken[], bounceCollisions: nil|{speed: number, collideWith: CharacterToken[], destination: Loc}[], validCharge: nil|boolean, requiresRoll: nil|boolean, requiredTier: nil|integer, guaranteedTier: nil|integer, jumpLabelLoc: nil|Loc, tierOutcomes: nil|table<integer, table>}
                        if hasCharge and (movementInfo == nil or movementInfo.validCharge ~= true) then
                            g_pointTargeting.chargeJumpUnreachable = true
                            movementInfo = nil
                        end
                        if hasCharge and movementInfo ~= nil and movementInfo.jumpLabelLoc ~= nil then
                            --The cross-section still treats the composite path as walking.
                            --The map arrow renders the actual jump segment for this charge.
                            ClearMovementDiagram()
                            destroyChargeJumpLabel = false
                            local labelLoc = movementInfo.jumpLabelLoc --[[@as Loc]] --checked ~= nil above
                            g_pointTargeting.chargeJumpRequiresRoll = movementInfo.requiresRoll == true
                            local labelText = tr("Jump")
                            if g_pointTargeting.chargeJumpRequiresRoll then
                                labelText = tr("Jump - Roll Needed")
                            end
                            local labelKey = labelLoc.str .. labelText
                            if g_pointTargeting.chargeJumpLabelKey ~= labelKey then
                                if g_pointTargeting.chargeJumpLabel ~= nil then
                                    g_pointTargeting.chargeJumpLabel:Destroy()
                                end
                                g_pointTargeting.chargeJumpLabel = g_token:CreateMapTag(labelLoc,
                                    labelText, cond(movementInfo.requiresRoll, "result", "buff"))
                                g_pointTargeting.chargeJumpLabelKey = labelKey
                            end

                            --Keep lower-tier markers at the end of the airborne segment,
                            --so a landing on a lower floor is still explained on this floor.
                            if movementInfo.requiresRoll and movementInfo.tierOutcomes ~= nil then
                                local outcomesByLoc = {}
                                for tier = movementInfo.guaranteedTier or 1, (movementInfo.requiredTier or 3) - 1 do
                                    local outcome = movementInfo.tierOutcomes[tier]
                                    if outcome ~= nil and not outcome.reachesJumpEnd and outcome.previewLoc ~= nil then
                                        local key = outcome.previewLoc.str .. ":" .. tostring(outcome.fallDistance or 0)
                                        local entry = outcomesByLoc[key]
                                        if entry == nil then
                                            entry = {loc = outcome.previewLoc, tiers = {}, fallDistance = outcome.fallDistance or 0}
                                            outcomesByLoc[key] = entry
                                        end
                                        entry.tiers[#entry.tiers + 1] = string.format(tr("Tier %d"), tier)
                                    end
                                end
                                for _, outcome in pairs(outcomesByLoc) do
                                    g_jumpShortfallMarkers[#g_jumpShortfallMarkers + 1] = dmhub.MarkLocs{
                                        locs = {outcome.loc}, color = "#f4c54266",
                                    }
                                    local text = table.concat(outcome.tiers, " / ") .. ": " .. tr("Lands Short")
                                    if outcome.fallDistance > 0 then
                                        text = table.concat(outcome.tiers, " / ") .. ": " .. string.format(tr("Falls %d squares"), outcome.fallDistance)
                                    end
                                    g_jumpShortfallMarkers[#g_jumpShortfallMarkers + 1] =
                                        g_token:CreateMapTag(outcome.loc, text, "result", -0.6)
                                end
                            end
                        end
                    end

                    --A line that reaches the chosen square ends at the clamped altitude, which
                    --becomes the dial. One stopped short by a wall or creature ends wherever it
                    --was stopped, so the dial stays as it is (the cast stops at the same place).
                    do
                        local endAltitude = nil
                        if movementInfo ~= nil then
                            local dest = movementInfo.path.destination
                            if dest.x == loc.x and dest.y == loc.y then
                                endAltitude = dest.altitude
                            end
                        end
                        DrawSteelActionBar._flight.EndPreview(flightRequested, endAltitude)
                    end

                    if movementInfo ~= nil then
                        local targets = g_currentAbility:FindTargetsInMovementVicinity(g_token, movementInfo.path) or
                            filteredTargets
                        for _, target in ipairs(targets) do
                            filteredTargets[target.charid] = target
                        end

                        --Broadcast OA warning arrows for straightpath movement (e.g. Charge),
                        --but NOT for straightline targeting (forced push/pull/slide). The token-
                        --side handler in DrawSteelTokenHud.lua additionally filters by movementType
                        --so teleport/shift abilities are a no-op.
                        if targetingType ~= "straightline" then
                            local movementType = g_currentAbility:GetMovementType(g_token, g_currentSymbols)
                            BroadcastMovementPlan(g_token, movementInfo.path, movementType)
                            g_pointTargeting.showingWarningArrows = true
                            clearWarningArrows = false
                        end
                    end
                    --Only keep an arrow drawn when one was actually previewed. When a
                    --strict-movement reject suppressed it, leave clearMovementArrow at
                    --its default so any arrow from the previous frame is removed.
                    if movementInfo ~= nil then
                        g_pointTargeting.showingMovementArrow = true
                        clearMovementArrow = false
                    end

                    if movementInfo ~= nil then
                        local path = movementInfo.path

                        --Predicted damage numbers for the movement cross-section diagram,
                        --recorded where the map labels below compute them so the diagram
                        --shows exactly the same red "-N" annotations (see the
                        --ShowMovementDiagram call at the end of this block).
                        local diagramCollisionDamage = nil
                        local diagramFallDamage = nil
                        local abilityDist = g_currentAbility:GetRange(g_token.properties, g_currentSymbols) /
                            dmhub.unitsPerSquare
                        g_currentSymbols.range = abilityDist
                        local requestDist = math.min(loc:DistanceInTiles(path.origin), abilityDist)
                        local pathDist = path.destination:DistanceInTiles(path.origin)

                        -- If the path is actually blocked (collision with wall/creature),
                        -- use full ability distance so collision force preview reflects max available force.
                        if path.hasCollision and requestDist < abilityDist then
                            requestDist = abilityDist
                        end

                        --The collision block and the rebound-bounce block below both
                        --contribute rings and red "-N" labels to the SAME shapePathEnd /
                        --labelsAtPathEnd lists, so they collect into these frame-local
                        --lists and a single commit step afterward makes the redraw
                        --decision. (Previously each block decided independently: the
                        --bounce block compared a list against itself after appending to
                        --it, so bounce rings never drew in a frame that also had a
                        --collision ring, and neither block could tell its shapes moved.)
                        local prevPathEnd = g_pointTargeting.shapePathEnd
                        local prevOvershoot = g_pointTargeting.pathEndOvershoot
                        local newPathEndShapes = nil
                        local newTextLabels = {}

                        if pathDist < requestDist and (g_currentAbility:try_get("targeting", "direct") == "straightline") and g_token.properties:CalculateNamedCustomAttribute("No Damage From Forced Movement") == 0 then
                            --Prefer the engine-reported force remaining at the collision
                            --(distance travelled and wall-break stamina already deducted).
                            --The tile-distance fallback below is 2D only, so it miscounts
                            --vertical trajectories -- e.g. a vertical pull banging into the
                            --ceiling. Mirrors the cast flow in AbilityRelocateCreature.
                            local overshoot = requestDist - pathDist
                            if path.collisionForce ~= nil and path.collisionForce >= 0 then
                                overshoot = path.collisionForce
                            end
                            g_pointTargeting.pathEndOvershoot = overshoot

                            local destPoint = path.destination.point3
                            if g_token.creatureDimensions.x % 2 == 0 then
                                local offset = (g_token.creatureDimensions.x - 1) * 0.5
                                destPoint = core.Vector3(destPoint.x + offset, destPoint.y + offset, destPoint.z)
                            end

                            local range = g_currentAbility:GetRange(g_token.properties, g_currentSymbols)
                            g_currentSymbols.range = range

                            newPathEndShapes = {
                                dmhub.CalculateShape {
                                    shape = cond(g_token.creatureDimensions.x % 2 == 1, "radius", "cylinder"),
                                    token = g_currentAbility:GetRangeSource(g_token),
                                    targetPoint = destPoint,
                                    range = range,
                                    radius = g_token.creatureDimensions.x * dmhub.unitsPerSquare * 0.5,
                                }
                            }

                            local collideWith = movementInfo.collideWith or {}

                            local isObject = true
                            for _, collideToken in ipairs(collideWith) do
                                if not collideToken.isObject then
                                    isObject = false
                                    break
                                end
                            end

                            --what the Collision rule deals: the force left, 2 more into an object or
                            --wall plus the pusher's bonus for that, less the creature's reduction.
                            local pusher = g_currentSymbols.invoker ~= nil and Utils.ResolveGoblinScriptObject(g_currentSymbols.invoker) or nil
                            local movementType = g_currentAbility:try_get("forcedMovement", "slide")
                            local collideDamage = g_token.properties:PredictedCollisionDamage(overshoot, isObject, pusher, movementType)

                            --objects flagged "No Collision Damage" run their own collision
                            --behavior, so no standard collision damage is dealt in either
                            --direction and the preview must not promise any. Mirrors the
                            --suppressCollisionDamage rule in AbilityRelocateCreature.
                            local suppressDamage = #collideWith > 0
                            for _, collideToken in ipairs(collideWith) do
                                if not TargetableObject.TokenSuppressesCollisionDamage(collideToken) then
                                    suppressDamage = false
                                    break
                                end
                            end

                            if not suppressDamage then
                                diagramCollisionDamage = collideDamage
                            end

                            if not suppressDamage then
                                newTextLabels[#newTextLabels + 1] = {
                                    point = destPoint,
                                    text = string.format("-%d<color=#00000000>-</color>", collideDamage),
                                }
                            end

                            for _, collideToken in ipairs(collideWith) do
                                newPathEndShapes[#newPathEndShapes + 1] = dmhub.CalculateShape {
                                    shape = cond(collideToken.creatureDimensions.x % 2 == 1, "radius", "radiusfromintersection"),
                                    token = collideToken,
                                    targetPoint = collideToken:PosAtLoc(),
                                    range = 0,
                                    radius = collideToken.creatureDimensions.x * dmhub.unitsPerSquare * 0.5,
                                }

                                if not suppressDamage then
                                    --a creature it hits takes its own share (no object bonus unless the
                                    --mover is an object); an object is labelled with the mover's.
                                    local hitDamage = collideDamage
                                    if not collideToken.isObject then
                                        hitDamage = collideToken.properties:PredictedCollisionDamage(overshoot, g_token.isObject, pusher, movementType)
                                    end
                                    newTextLabels[#newTextLabels + 1] = {
                                        point = collideToken:PosAtLoc(),
                                        text = string.format("-%d<color=#00000000>-</color>", hitDamage),
                                    }
                                end
                            end
                        end

                        --show damage indicators at each rebound bounce point.
                        if movementInfo.bounceCollisions ~= nil and #movementInfo.bounceCollisions > 0 and (g_currentAbility:try_get("targeting", "direct") == "straightline") and g_token.properties:CalculateNamedCustomAttribute("No Damage From Forced Movement") == 0 then
                            newPathEndShapes = newPathEndShapes or {}

                            local pusher = g_currentSymbols.invoker ~= nil and Utils.ResolveGoblinScriptObject(g_currentSymbols.invoker) or nil
                            local movementType = g_currentAbility:try_get("forcedMovement", "slide")

                            for _, collision in ipairs(movementInfo.bounceCollisions) do
                                local bounceCollideWith = collision.collideWith or {}
                                --a wall, or any object among what it hit, as AbilityRelocateCreature
                                --reports a bounce to the Collision rule.
                                local bounceIsObject = #bounceCollideWith == 0
                                for _, collideToken in ipairs(bounceCollideWith) do
                                    if collideToken.isObject then
                                        bounceIsObject = true
                                        break
                                    end
                                end
                                local bounceDamage = g_token.properties:PredictedCollisionDamage(collision.speed, bounceIsObject, pusher, movementType)

                                --see the note on suppressDamage above.
                                local suppressBounceDamage = #bounceCollideWith > 0
                                for _, collideToken in ipairs(bounceCollideWith) do
                                    if not TargetableObject.TokenSuppressesCollisionDamage(collideToken) then
                                        suppressBounceDamage = false
                                        break
                                    end
                                end

                                local bounceDestPoint = collision.destination.point3
                                if g_token.creatureDimensions.x % 2 == 0 then
                                    local offset = (g_token.creatureDimensions.x - 1) * 0.5
                                    bounceDestPoint = core.Vector3(bounceDestPoint.x + offset, bounceDestPoint.y + offset, bounceDestPoint.z)
                                end

                                newPathEndShapes[#newPathEndShapes + 1] = dmhub.CalculateShape {
                                    shape = cond(g_token.creatureDimensions.x % 2 == 1, "radius", "cylinder"),
                                    token = g_currentAbility:GetRangeSource(g_token),
                                    targetPoint = bounceDestPoint,
                                    range = g_currentAbility:GetRange(g_token.properties, g_currentSymbols),
                                    radius = g_token.creatureDimensions.x * dmhub.unitsPerSquare * 0.5,
                                }

                                if not suppressBounceDamage then
                                    newTextLabels[#newTextLabels + 1] = {
                                        point = bounceDestPoint,
                                        text = string.format("-%d<color=#00000000>-</color>", bounceDamage),
                                    }
                                end

                                for _, collideToken in ipairs(bounceCollideWith) do
                                    newPathEndShapes[#newPathEndShapes + 1] = dmhub.CalculateShape {
                                        shape = cond(collideToken.creatureDimensions.x % 2 == 1, "radius", "radiusfromintersection"),
                                        token = collideToken,
                                        targetPoint = collideToken:PosAtLoc(),
                                        range = 0,
                                        radius = collideToken.creatureDimensions.x * dmhub.unitsPerSquare * 0.5,
                                    }
                                    if not suppressBounceDamage then
                                        --a creature it hits takes its own share; an object is labelled
                                        --with the mover's.
                                        local hitDamage = bounceDamage
                                        if not collideToken.isObject then
                                            hitDamage = collideToken.properties:PredictedCollisionDamage(collision.speed, bounceIsObject, pusher, movementType)
                                        end
                                        newTextLabels[#newTextLabels + 1] = {
                                            point = collideToken:PosAtLoc(),
                                            text = string.format("-%d<color=#00000000>-</color>", hitDamage),
                                        }
                                    end
                                end
                            end
                        end

                        --Commit: keep this frame's shapes and decide once whether the
                        --marks need redrawing. Redraw whenever the shape count, the
                        --collision damage, or any shape's tile set changed. (LuaShape has
                        --no .str property -- reading it yields nil, so the old .str
                        --comparison never detected a change and alternating between two
                        --collision targets with the same shape count and damage left
                        --stale rings behind. Compare with :Equal instead.)
                        if newPathEndShapes ~= nil then
                            destroyLabelsBeforeReturning = false
                            g_pointTargeting.shapePathEnd = newPathEndShapes

                            local needRedraw = prevPathEnd == nil or #prevPathEnd ~= #newPathEndShapes or
                                prevOvershoot ~= g_pointTargeting.pathEndOvershoot
                            if not needRedraw then
                                --needRedraw is false only when prevPathEnd is non-nil.
                                ---@cast prevPathEnd -nil
                                for i, prevShape in ipairs(prevPathEnd) do
                                    if not prevShape:Equal(newPathEndShapes[i]) then
                                        needRedraw = true
                                        break
                                    end
                                end
                            end

                            if needRedraw then
                                if g_pointTargeting.labelsAtPathEnd ~= nil then
                                    for _, marker in ipairs(g_pointTargeting.labelsAtPathEnd) do
                                        marker:Destroy()
                                    end
                                end

                                g_pointTargeting.labelsAtPathEnd = {}
                                for i, shape in ipairs(newPathEndShapes) do
                                    g_pointTargeting.labelsAtPathEnd[#g_pointTargeting.labelsAtPathEnd + 1] =
                                        shape:Mark { color = "red", video = "divinationline.webm", showLocs = false }
                                    print("MARK:: MARK SHAPE")
                                end

                                for i, info in ipairs(newTextLabels) do
                                    g_pointTargeting.labelsAtPathEnd[#g_pointTargeting.labelsAtPathEnd + 1] = dmhub
                                        .CreateCanvasOnMap {
                                            point = info.point,
                                            sheet = gui.Label {
                                                interactable = false,
                                                halign = "center",
                                                valign = "center",
                                                color = "red",
                                                width = "auto",
                                                height = "auto",
                                                fontSize = 0.5,
                                                text = info.text,
                                            }
                                        }
                                end
                            end
                        end

                        --show damage indicators on creatures passed through.
                        if g_currentAbility:try_get("forcedMovementThroughCreatures", false) and path.steps ~= nil then
                            local throughTextLabels = {}
                            local throughShapes = {}
                            local hitIds = {}
                            for _, step in ipairs(path.steps) do
                                local tokensAtLoc = game.GetTokensAtLoc(step)
                                for _, tok in ipairs(tokensAtLoc or {}) do
                                    if tok.charid ~= g_token.charid and hitIds[tok.charid] == nil then
                                        hitIds[tok.charid] = true
                                        throughShapes[#throughShapes + 1] = dmhub.CalculateShape {
                                            shape = cond(tok.creatureDimensions.x % 2 == 1, "radius", "radiusfromintersection"),
                                            token = tok,
                                            targetPoint = tok:PosAtLoc(),
                                            range = 0,
                                            radius = tok.creatureDimensions.x * dmhub.unitsPerSquare * 0.5,
                                        }
                                        throughTextLabels[#throughTextLabels + 1] = {
                                            point = tok:PosAtLoc(),
                                            text = string.format("-%d<color=#00000000>-</color>", 1),
                                        }
                                    end
                                end
                            end

                            if #throughShapes > 0 then
                                destroyThroughCreatureLabels = false
                                if g_pointTargeting.labelsAtThroughCreatures ~= nil then
                                    for _, marker in ipairs(g_pointTargeting.labelsAtThroughCreatures) do
                                        marker:Destroy()
                                    end
                                end
                                g_pointTargeting.labelsAtThroughCreatures = {}
                                for i, shape in ipairs(throughShapes) do
                                    g_pointTargeting.labelsAtThroughCreatures[#g_pointTargeting.labelsAtThroughCreatures + 1] =
                                        shape:Mark { color = "red", video = "divinationline.webm", showLocs = false }
                                end
                                for i, info in ipairs(throughTextLabels) do
                                    g_pointTargeting.labelsAtThroughCreatures[#g_pointTargeting.labelsAtThroughCreatures + 1] = dmhub
                                        .CreateCanvasOnMap {
                                            point = info.point,
                                            sheet = gui.Label {
                                                interactable = false,
                                                halign = "center",
                                                valign = "center",
                                                color = "red",
                                                width = "auto",
                                                height = "auto",
                                                fontSize = 0.5,
                                                text = info.text,
                                            }
                                        }
                                end
                            end
                        end

                        --Red damage number when the previewed move ends in a damaging fall --
                        --e.g. a vertical pull upward that leaves the creature in mid-air (or
                        --banging into the ceiling), or a push off a ledge. Shown at the landing
                        --square, offset below so it never overlaps a collision number at the
                        --same square. Flyers don't fall, and the actual damage comes from the
                        --Falling global rule when the move resolves.
                        local fallDamage = 0
                        local fallDist = path.fallDistance or 0
                        if fallDist > 0 and not g_token.properties:CanFly() then
                            fallDamage = g_token.properties:PredictedFallDamage(fallDist, path.landsInWater)
                        end

                        if fallDamage > 0 then
                            diagramFallDamage = fallDamage
                            destroyFallDamageLabel = false
                            local fallKey = path.destination.str .. "|" .. fallDamage
                            if g_pointTargeting.fallDamageKey ~= fallKey then
                                if g_pointTargeting.fallDamageLabel ~= nil then
                                    g_pointTargeting.fallDamageLabel:Destroy()
                                end

                                local landPoint = path.destination.point3
                                if g_token.creatureDimensions.x % 2 == 0 then
                                    local offset = (g_token.creatureDimensions.x - 1) * 0.5
                                    landPoint = core.Vector3(landPoint.x + offset, landPoint.y + offset, landPoint.z)
                                end
                                landPoint = core.Vector3(landPoint.x, landPoint.y - 0.7, landPoint.z)

                                g_pointTargeting.fallDamageLabel = dmhub.CreateCanvasOnMap {
                                    point = landPoint,
                                    sheet = gui.Label {
                                        interactable = false,
                                        halign = "center",
                                        valign = "center",
                                        color = "red",
                                        width = "auto",
                                        height = "auto",
                                        fontSize = 0.5,
                                        text = string.format("-%d<color=#00000000>-</color>", fallDamage),
                                    }
                                }
                                g_pointTargeting.fallDamageKey = fallKey
                            end
                        end

                        --Forced-move targeting (push/pull/slide): show the same floating
                        --movement tooltip + cross-section diagram the manual token-drag
                        --uses, annotated with the predicted collision/fall damage numbers
                        --computed above so the diagram draws the same red "-N" labels as
                        --the map. A straightpath move (Charge) gets one only while the flight
                        --wheel has it climbing or descending. Cleared below when the movement arrow is cleared (mouse off a
                        --valid square) and on targeting teardown via ClearPointTargeting.
                        if targetingType == "straightline" then
                            ShowMovementDiagram(g_token, path, tr("Forced Movement"), nil,
                                { collision = diagramCollisionDamage, fall = diagramFallDamage })
                        elseif flightRequested ~= nil then
                            --A Charge or rush flown up or down on the flight wheel: show the
                            --climb or descent side-on, as an ordinary drag of a flier does.
                            --At the creature's own altitude the move keeps no diagram.
                            local movementType = g_currentAbility:GetMovementType(g_token, g_currentSymbols)
                            ShowMovementDiagram(g_token, path, cond(movementType == "shift", tr("Shift"), tr("Movement")))
                        else
                            --wheeled back to its own altitude: drop the diagram shown above.
                            ClearMovementDiagram()
                        end

                        --falling.
                        local fallInfo = g_token:GetFallInfoFromLoc(loc)
                        if fallInfo ~= nil then
                            local fallShape = dmhub.CalculateShape {
                                shape = "radius",
                                token = g_token,
                                locOverride = fallInfo.loc,
                                targetPoint = g_token:PosAtLoc(fallInfo.loc),
                                radius = g_token.creatureDimensions.x * dmhub.unitsPerSquare * 0.5,
                            }

                            g_pointTargeting.fallingShape = fallShape:Mark { color = "red", video = "divinationline.webm" }
                            print("MARK:: MARK SHAPE")
                        end
                    end
                end

                if point == 'all' then
                    --this is for the 'all' target type, targeting within the caster.
                    radius = g_currentAbility:GetRange(g_token.properties, g_currentSymbols)
                    g_currentSymbols.range = radius
                    point = nil
                    shape = "RadiusFromCreature"
                end
                --'all' was just replaced by nil.
                ---@cast point nil|Vector3
                if shape == 'emptyspace' or shape == 'emptyspacefriend' or shape == 'anyspace' then
                    radius = dmhub.unitsPerSquare * 0.5
                    requireEmpty = (shape == 'emptyspace')

                    --Forced movement (straightline targeting): a square occupied by
                    --another creature is a legal destination click
                    if requireEmpty and targetingType == "straightline" then
                        requireEmpty = false
                    end

                    --Teleport with the altitude controller: the space may be above
                    --another creature, so check occupancy at the chosen altitude
                    --after the shape is built instead of the engine's per-column test.
                    if requireEmpty and targetingType == "direct" and m_allowedAltitudeCalculator ~= nil and loc ~= nil then
                        teleportAltitude = loc.altitude
                        requireEmpty = false
                    end

                    if (shape == "emptyspace" or shape == "anyspace") then
                        radius = g_token.creatureDimensions.x * dmhub.unitsPerSquare * 0.5
                        if g_token.creatureDimensions.x % 2 == 1 then
                            shape = "radius"
                        else
                            --if we are an even number of tiles wide, we want to target a tile intersection
                            --we offset the target point to match creature movement behavior.
                            shape = "cylinder"
                            local offset = (g_token.creatureDimensions.x - 1) * 0.5
                            --point is only cleared above for the 'all' type; a space shape keeps the hovered point.
                            ---@cast point -nil
                            point = core.Vector3(point.x + offset, point.y + offset, point.z)
                        end
                    else
                        shape = "radius"
                    end

                    if #m_positionTargetsChosen > 0 and (g_currentAbility.targeting == "contiguous" or g_currentAbility.targeting == "contiguous_wall") then
                        shape = "locations"
                    end
                end

                local range = g_currentAbility:GetRange(g_token.properties, g_currentSymbols)
                g_currentSymbols.range = range
                if shape == "line" and g_currentAbility.canChooseLowerRange then
                    local pos = g_token:PosAtLoc(g_token.loc)
                    --point is only cleared above for the 'all' type, never a line.
                    ---@cast point -nil
                    local dist = math.ceil(math.max(math.abs(point.x - pos.x), math.abs(point.y - pos.y)))
                    range = math.min(range, dist)
                end

                local numTargets = 1
                if g_currentAbility ~= nil then
                    numTargets = g_currentAbility:GetNumTargets(g_token, g_currentSymbols)
                end
                --maphover returned at its top when no ability is being cast.
                ---@cast g_currentAbility -nil

                if numTargets > 1 or targetingType == "pathfind" or (g_pointTargeting.shapeConfirmedLoc ~= nil and g_pointTargeting.shapeConfirmedLoc.str == startingLoc.str) then
                    g_pointTargeting.shapeRequiresConfirm = false
                else
                    g_pointTargeting.shapeRequiresConfirm = true
                end

                local locOverride = nil
                if shape == "line" and #m_positionTargetsChosen == 0 then
                    shape = "radius"
                    radius = 0
                elseif shape == "line" then
                    --a line ability's entry 1 is its start square, a bare Loc.
                    locOverride = m_positionTargetsChosen[1] --[[@as Loc]]
                end

                --For direct emptyspace/anyspace targeting (teleport-style), let the cursor rest on
                --whichever floor it's hovering and render the radius preview there. Movement-style
                --targeting (pathfind/vacated/straightline) stays floor-bound -- the engine's
                --pathfinding doesn't traverse floors.
                local targetFloorIndex = nil
                if loc ~= nil and targetingType == "direct" and (g_currentAbility.targetType == "emptyspace" or g_currentAbility.targetType == "anyspace") then
                    targetFloorIndex = loc.floor
                end

                --diagnostic: cross-floor targeting trace - throttled to floor changes only.
                if g_currentAbility ~= nil and (g_currentAbility.targetType == "emptyspace" or g_currentAbility.targetType == "anyspace") then
                    local k = string.format("%s|%s|%s", tostring(targetFloorIndex), tostring(point and point.z or "nil"), tostring(shape))
                    if element.data._lastXFloorShapeKey ~= k then
                        element.data._lastXFloorShapeKey = k
                        print(string.format("XFLOOR:: pre-CalculateShape shape=%s targetPoint=(%s,%s,%s) targetFloorIndex=%s caster.floor=%s",
                            tostring(shape),
                            tostring(point and point.x or "nil"),
                            tostring(point and point.y or "nil"),
                            tostring(point and point.z or "nil"),
                            tostring(targetFloorIndex),
                            tostring(g_token and g_token.floorIndex or "nil")))
                    end
                end
                ---@cast g_currentAbility -nil

                --For cube targeting, anchor the cube's bottom at the altitude the
                --altitude controller has resolved on the hovered loc (ground by default,
                --or a fixed value the user dialed in). Engine expects altitude in game
                --units. Other shapes leave altitude nil so engine defaults apply.
                local shapeAltitude = nil
                if shape == "cube" and loc ~= nil then
                    shapeAltitude = loc.altitude * dmhub.unitsPerSquare
                end

                if shape == "locations" then
                    --the hovered square is added provisionally.
                    g_pointTargeting.shape = ChosenSquaresShape(point, loc, requireEmpty)
                else
                    g_pointTargeting.shape = dmhub.CalculateShape {
                        shape = shape,
                        targetPoint = point,
                        token = g_token,
                        range = range,
                        radius = radius,
                        checklos = true,
                        locOverride = locOverride or g_currentAbility:try_get("casterLocOverride"),
                        requireEmpty = requireEmpty,
                        emptyMayIncludeSelf = requireEmpty and (targetingType == "pathfind" or targetingType == "vacated" or targetingType == "straightline" or targetingType == "straightpath" or targetingType == "straightpathignorecreatures"),
                        targetFloorIndex = targetFloorIndex,
                        altitude = shapeAltitude,
                    }
                end

                --a nil shape is how an unusable space reads to the click handler.
                if teleportAltitude ~= nil and g_pointTargeting.shape ~= nil
                    and DrawSteelActionBar.TeleportSpaceBlocked(g_token, g_pointTargeting.shape.locations, teleportAltitude) then
                    g_pointTargeting.shape = nil
                end

                --A space outside the range ring gets no preview, so it reads as unpickable.
                if g_pointTargeting.shape ~= nil and DrawSteelActionBar.DirectSpaceOutOfRange(startingLoc) then
                    g_pointTargeting.shape = nil
                end

                if g_pointTargeting.shape ~= nil and g_pointTargeting.teleportLoe ~= nil then
                    targetColor = "red"
                end

                -- Partner burst: if the ability declares partnerBurst (a GoblinScript
                -- condition formula that evaluates true) and we're doing a
                -- RadiusFromCreature burst around the caster, also build a second
                -- RadiusFromCreature shape around the caster's summoner so e.g.
                -- companion abilities can extend a burst to both the companion and
                -- the player character ("This ability also affects a 2 burst
                -- originating from you" -- Beastheart's Bring the Thunder).
                g_pointTargeting.partnerShape = nil
                g_pointTargeting.partnerCasterToken = nil
                if shape == "RadiusFromCreature" then
                    local partnerBurst = g_currentAbility:try_get("partnerBurst", "")
                    if partnerBurst ~= "" then
                        local condResult = ExecuteGoblinScript(partnerBurst, g_token.properties:LookupSymbol(g_currentSymbols), 0, "Partner burst condition")
                        if tonumber(condResult) ~= 0 then
                            -- Resolve the "partner" token. The partner burst works
                            -- in either direction along the beastheart/companion
                            -- link:
                            --   * If the caster is a summoned creature (a companion
                            --     casting Bring the Thunder), the partner is its
                            --     summoner -- the beastheart. summonerid lives on
                            --     the TOKEN (mirrors applyto:caster_summoner in
                            --     ActivatedAbility.lua's ApplyToTargets).
                            --   * Otherwise the partner is the caster's companion
                            --     (the beastheart casting All of You Versus All of
                            --     Me). companionid lives on the creature props;
                            --     GetCompanionToken returns nil when there is none.
                            local partnerToken = nil
                            local summonerid = g_token.summonerid
                            if summonerid ~= nil and summonerid ~= "" then
                                partnerToken = dmhub.GetTokenById(summonerid)
                            elseif g_token.properties.GetCompanionToken ~= nil then
                                partnerToken = g_token.properties:GetCompanionToken()
                            end
                            if partnerToken ~= nil and partnerToken.valid then
                                g_pointTargeting.partnerShape = dmhub.CalculateShape {
                                    shape = "RadiusFromCreature",
                                    token = partnerToken,
                                    range = range,
                                    radius = radius,
                                    checklos = true,
                                }
                                g_pointTargeting.partnerCasterToken = partnerToken
                                --Membership is computed from this radius rather than
                                --from the shape: TokensInShape on a companion-centred
                                --RadiusFromCreature returns only the companion itself
                                --(verified against the live map), so the shape is kept
                                --for rendering only. See the union below.
                                g_pointTargeting.partnerBurstRadius = radius
                            end
                        end
                    end
                end
            elseif g_currentAbility.targetType == "map" then
                g_pointTargeting.shapeRequiresConfirm = false
                g_pointTargeting.shape = dmhub.CalculateShape {
                    shape = "map",
                    token = g_token,
                }
            elseif g_currentAbility.targetType == "areatemplate" then
                g_pointTargeting.shapeRequiresConfirm = false
                g_pointTargeting.shape = dmhub.CalculateShape {
                    shape = "areatemplate",
                    token = g_token,
                    objectTemplate = g_currentAbility:try_get("areaTemplateObjectId"),
                }
            elseif g_currentAbility.targeting == "contiguous_wall" and #m_positionTargetsChosen > 0 then
                --The pointer is off the map, e.g. on its way to the Confirm
                --button. Keep outlining the wall squares already placed instead
                --of clearing the outline. Built once, then rebuilt only if
                --the chosen squares change.
                g_pointTargeting.shapeRequiresConfirm = false
                local lastLoc = m_positionTargetsChosen[#m_positionTargetsChosen].loc
                local key = string.format("%d|%s", #m_positionTargetsChosen, lastLoc.str)
                if g_pointTargeting.offMapShapeKey ~= key then
                    g_pointTargeting.shape = ChosenSquaresShape(g_token:PosAtLoc(lastLoc))
                    g_pointTargeting.offMapShapeKey = key
                end
            else
                g_pointTargeting.shapeRequiresConfirm = false
                g_pointTargeting.shape = nil
            end

            g_currentSymbols.targetArea = g_pointTargeting.shape

            local selfTarget = g_currentAbility.selfTarget
            local targetTokens = dmhub.tokenInfo.TokensInShape(g_pointTargeting.shape)

            --The engine's line-of-sight shape drops sight-blocking objects (they hide their own
            --square). Re-add objects in range; TargetPassesFilter then checks where the line to them stops.
            --Only for a burst centred on the caster: a casterLocOverride moves the burst elsewhere.
            if g_currentAbility.targetType == "all" and g_currentAbility.objectTarget == true and g_token ~= nil and g_token.valid
                and g_currentAbility:try_get("casterLocOverride") == nil then
                local burstRange = g_currentAbility:GetRange(g_token.properties, g_currentSymbols)
                for _, tok in ipairs(dmhub.allTokensIncludingObjects) do
                    --objectTarget abilities only take attackable objects, so skip the rest before the sight test.
                    if tok.valid and tok.isObject and tok.isAttackableObject and targetTokens[tok.charid] == nil
                        and tok.floorIndex == g_token.floorIndex and g_token:Distance(tok) <= burstRange then
                        targetTokens[tok.charid] = tok
                    end
                end
            end

            -- Partner burst: union tokens from the partner shape into the target dict.
            -- Same-key entries dedupe automatically -- "An enemy in both areas is
            -- only affected once" (Bring the Thunder rules). Also track which
            -- tokens are ONLY in the partner shape (not in the caster's shape) so
            -- that forced movement against them is sourced from the partner caster
            -- (the beastheart) rather than the original caster (the panther) --
            -- pushes go "away from the right creature."
            g_pointTargeting.partnerOnlyTokenIds = nil
            if g_pointTargeting.partnerShape ~= nil then
                --Membership by distance from the partner, NOT TokensInShape: the
                --engine returns an empty set for a companion-centred
                --RadiusFromCreature, so every partner-only enemy silently fell out
                --of the target list. DistanceInTiles is Chebyshev, which is the
                --burst's own metric. Line of sight from the partner mirrors the
                --shape's checklos so a burst still does not reach through a wall.
                local partnerTokens = {}
                local partnerCaster = g_pointTargeting.partnerCasterToken
                local burstRadius = g_pointTargeting.partnerBurstRadius
                if partnerCaster ~= nil and partnerCaster.valid and burstRadius ~= nil then
                    local pierceWalls = partnerCaster.properties:GetPierceWalls()
                    for _, tok in ipairs(dmhub.GetTokens()) do
                        if tok.valid and tok.floorIndex == partnerCaster.floorIndex
                            and partnerCaster.loc:DistanceInTiles(tok.loc) <= burstRadius
                            and partnerCaster:GetLineOfSight(tok, pierceWalls) > 0 then
                            partnerTokens[tok.charid] = tok
                        end
                    end
                end
                local partnerOnly = {}
                local anyPartnerOnly = false
                for k, tok in pairs(partnerTokens) do
                    if targetTokens[k] == nil then
                        partnerOnly[tok.charid] = true
                        anyPartnerOnly = true
                    end
                    targetTokens[k] = tok
                end
                if anyPartnerOnly then
                    g_pointTargeting.partnerOnlyTokenIds = partnerOnly
                end
            end

            --if we target the entire map or burst, do not target creatures on other floors unless they are in initiative.
            if (g_currentAbility.targetType == "map" or g_currentAbility.targetType == "all") and dmhub.initiativeQueue ~= nil and (not dmhub.initiativeQueue.hidden) then
                local casterFloorIndex = g_token.floorIndex
                for tokenid,targetToken in pairs(targetTokens) do
                    --Creatures set to "treat as object" are usually not in
                    --initiative, so they skip this check the same as real objects.
                    local treatAsObject = targetToken.properties ~= nil and targetToken.properties:try_get("treatAsObject", false)
                    if not targetToken.isObject and not treatAsObject then
                        local isOtherFloor = targetToken.floorIndex ~= casterFloorIndex
                        local requireInitiative = g_currentAbility.targetType == "map" or isOtherFloor

                        if requireInitiative then
                            local initiativeid = InitiativeQueue.GetInitiativeId(targetToken)
                            if not dmhub.initiativeQueue:HasInitiative(initiativeid) then
                                targetTokens[tokenid] = nil
                            end
                        end
                    end
                end
            end
            if not pathfinding then
                --Enemies only in the partner burst are checked from the partner's burst: sight and
                --line of effect run from the Beastheart, not from a companion that may not see them.
                local partnerOnly = g_pointTargeting.partnerOnlyTokenIds
                local partnerSymbols = nil
                if partnerOnly ~= nil then
                    partnerSymbols = table.shallow_copy(g_currentSymbols)
                    partnerSymbols.targetArea = g_pointTargeting.partnerShape
                    partnerSymbols.burstSightToken = g_pointTargeting.partnerCasterToken
                end
                for k, tok in pairs(targetTokens) do
                    local filterSymbols = g_currentSymbols
                    if partnerOnly ~= nil and partnerOnly[tok.charid] then
                        filterSymbols = partnerSymbols or g_currentSymbols
                    end
                    -- "Can Target Self" flag lets the caster appear among its own candidates
                    -- alongside others (self OR adjacent in one prompt); see ActivatedAbility:TargetPassesFilter.
                    if (selfTarget or tok.charid ~= g_token.charid or g_token.properties:CalculateNamedCustomAttribute("Can Target Self") > 0) and g_currentAbility:TargetPassesFilter(g_token, tok, filterSymbols) then
                        filteredTargets[k] = tok
                    end
                end
            end
            SetTargetsInRadius(filteredTargets)

            if g_pointTargeting.radius ~= nil then
                if g_pointTargeting.shape ~= nil and prevShape ~= nil and g_pointTargeting.shape:Equal(prevShape) then
                    --shape unchanged.
                    --return
                end

                g_pointTargeting.radius:Destroy()
                g_pointTargeting.radius = nil
            end

            -- Destroy any prior partner-burst marker; re-marked below if still applicable.
            if g_pointTargeting.partnerRadius ~= nil then
                g_pointTargeting.partnerRadius:Destroy()
                g_pointTargeting.partnerRadius = nil
            end

            if g_pointTargeting.label ~= nil then
                g_pointTargeting.label:Destroy()
                g_pointTargeting.label = nil
            end

            --draw the shape, disabled for 'all creatures on map'
            if g_pointTargeting.shape ~= nil and g_currentAbility.targetType ~= "map" then
                local video = "divinationline.webm"
                local school = string.lower(g_currentAbility:try_get("school", ""))
                if school == "Evocation" then
                    video = "fire-radius.webm"
                elseif school == "Illusion" then
                    video = "illusionline.webm"
                end

                --an out-of-reach teleport square stays red rather than the confirm grey.
                if g_pointTargeting.shapeRequiresConfirm and g_pointTargeting.teleportLoe == nil then
                    targetColor = "#444444"
                end

                g_pointTargeting.radius = g_pointTargeting.shape:Mark { color = targetColor, video = video }

                -- Render the partner-burst with the same styling so the player can see
                -- both areas at once.
                if g_pointTargeting.partnerShape ~= nil then
                    g_pointTargeting.partnerRadius = g_pointTargeting.partnerShape:Mark { color = targetColor, video = video }
                end

                --Strict movement: hide "Click to Confirm" / "Shift" over a square outside
                --the drawn radius, so the player isn't invited to make a click that will
                --be ignored. The radius itself still renders.
                local strictConfirmReject = (g_currentAbility ~= nil)
                    and MoveTargetLocRejected(g_currentAbility:try_get("targeting", "direct"), loc)
                if g_currentAbility ~= nil and loc ~= nil and g_pointTargeting.shape ~= nil and (not strictConfirmReject) then
                    local numTargets = g_currentAbility:GetNumTargets(g_token, g_currentSymbols)

                    local clickText = cond(numTargets == 1, "Click to Confirm", "")
                    local targetingType = g_currentAbility:try_get("targeting", "direct")
                    if g_currentAbility.targetType == "line" and #m_positionTargetsChosen == 0 then
                        clickText = "Select Line Start"
                    elseif targetingType == "pathfind" then
                        local movementType = g_currentAbility:GetMovementType(g_token, g_currentSymbols)
                        clickText = string.upper_first(movementType or "Move")

                        if m_positionTargetsChosen ~= nil and #m_positionTargetsChosen > 0 then
                            local lastPos = m_positionTargetsChosen[#m_positionTargetsChosen].loc
                            if lastPos.x == loc.x and lastPos.y == loc.y then
                                clickText = "Click to Confirm"
                            end
                        end
                    elseif g_pointTargeting.shapeRequiresConfirm then
                        clickText = g_currentAbility:DescribeTargetText(g_currentSymbols)
                    end

                    --Tiered jump: tell the player this tile needs a test (lower
                    --tiers land short -- on the marked shortfall tiles), or that
                    --no tier reaches it at all.
                    if (g_jumpHoverUnreachable or g_pointTargeting.chargeJumpUnreachable) and clickText ~= "" then
                        clickText = tr("Cannot Reach")
                    elseif g_pointTargeting.chargeJumpRequiresRoll and clickText ~= "" then
                        clickText = tr("Click to Charge (Roll Needed)")
                    elseif g_jumpHoverRequiredTier ~= nil and g_jumpHoverRequiredTier > 1 and not g_jumpShortfallMarkers.guaranteed and clickText ~= "" then
                        clickText = string.format(tr("Needs Tier %d - Click to Roll"), g_jumpHoverRequiredTier)
                    end

                    --Wall building: the hovered square's voxel column already
                    --reaches the floor's ceiling, so a click will be refused --
                    --tell the player why.
                    if g_currentAbility.targeting == "contiguous_wall" and loc ~= nil then
                        local buildWall = rawget(_G, "ActivatedAbilityBuildWallBehavior")
                        if buildWall ~= nil and buildWall.StackedToCeiling ~= nil and buildWall.StackedToCeiling(loc) then
                            clickText = tr("Walls Stacked to Ceiling")
                        end
                    end

                    --an out-of-reach teleport square gets a large red label above it instead.
                    local loeText = nil
                    if g_pointTargeting.teleportLoe ~= nil then
                        loeText = tr(g_pointTargeting.teleportLoe.reason)
                        clickText = ""
                    end

                    local locs = g_pointTargeting.shape.locations
                    if locs == nil or #locs == 0 then
                        locs = { { withGroundAltitude = { point3 = point } } }
                    end
                    local point = locs[1].withGroundAltitude.point3
                    local minx = point.x
                    local miny = point.y
                    local maxx = point.x
                    local maxy = point.y
                    for i = 2, #locs do
                        point.x = point.x + locs[i].withGroundAltitude.point3.x
                        point.y = point.y + locs[i].withGroundAltitude.point3.y
                        point.z = point.z + locs[i].withGroundAltitude.point3.z

                        minx = math.min(minx, locs[i].withGroundAltitude.point3.x)
                        miny = math.min(miny, locs[i].withGroundAltitude.point3.y)
                        maxx = math.max(maxx, locs[i].withGroundAltitude.point3.x)
                        maxy = math.max(maxy, locs[i].withGroundAltitude.point3.y)
                    end

                    local w = 1 + maxx - minx
                    local h = 1 + maxy - miny

                    point.x = point.x / #locs
                    point.y = point.y / #locs
                    point.z = point.z / #locs

                    --pass loc.floor so the canvas's z is offset by the target floor's base
                    --altitude (cross-floor targeting renders the label on the right floor).
                    --For cube targeting, also pass the cube's altitude (in tiles) so the
                    --label parallaxes up with the cube outline (HighlightPerimeter pins the
                    --cube perimeter mesh Z to the same altitude). loc.altitude is already
                    --whatever the altitude controller resolved (ground or fixed value).
                    --Override point.z to the cube altitude so the canvas lives at the cube
                    --in 3D world space (point.z averaged ground altitude otherwise, which
                    --would put the label below the cube outline).
                    local labelAltitude = nil
                    if loc ~= nil and g_currentAbility.targetType == "cube" then
                        labelAltitude = loc.altitude
                        point.z = loc.altitude
                    end
                    g_pointTargeting.label = dmhub.CreateCanvasOnMap {
                        point = point, --loc.point3,
                        floorIndex = loc and loc.floor or nil,
                        altitude = labelAltitude,
                        sheet = gui.Panel {
                            interactable = false,
                            halign = "center",
                            valign = "center",
                            width = w,
                            height = h,
                            gui.Label {
                                interactable = false,
                                floating = true,
                                valign = "center",
                                halign = "center",
                                width = "80%",
                                height = "auto",
                                fontSize = 0.15,
                                color = "white",
                                text = clickText,
                                textAlignment = "center",
                            },
                            gui.Label {
                                interactable = false,
                                floating = true,
                                classes = { cond(loeText == nil, "collapsed") },
                                valign = "top",
                                halign = "center",
                                width = "auto",
                                height = "auto",
                                y = -0.55,
                                hpad = 0.08,
                                vpad = 0.03,
                                borderBox = true,
                                bgimage = true,
                                bgcolor = "#000000cc",
                                fontSize = 0.32,
                                bold = true,
                                color = "#ff4a3d",
                                text = loeText or "",
                                textAlignment = "center",
                            },
                            gui.Label {
                                interactable = false,
                                floating = true,
                                valign = "bottom",
                                halign = "center",
                                width = "auto",
                                height = 0.1,
                                y = 0.15,
                                fontSize = 0.15,
                                color = "white",
                                text = g_currentSymbols.spellname or g_currentAbility.name,
                            },
                        }
                    }
                end
            end

            if destroyChargeJumpLabel and g_pointTargeting.chargeJumpLabel ~= nil then
                g_pointTargeting.chargeJumpLabel:Destroy()
                g_pointTargeting.chargeJumpLabel = nil
                g_pointTargeting.chargeJumpLabelKey = nil
            end

            if clearMovementArrow then
                if g_token ~= nil then
                    g_token:ClearMovementArrow()
                    g_pointTargeting.showingMovementArrow = false
                end
                --tear down the movement cross-section tooltip whenever the movement
                --arrow is cleared (no valid destination square under the cursor).
                ClearMovementDiagram()
            end

            if clearWarningArrows and g_token ~= nil then
                BroadcastMovementPlan(g_token, nil, nil)
                g_pointTargeting.showingWarningArrows = false
            end

            if destroyLabelsBeforeReturning then
                for _, marker in ipairs(g_pointTargeting.labelsAtPathEnd) do
                    marker:Destroy()
                end


                if g_pointTargeting.fallingShape ~= nil then
                    g_pointTargeting.fallingShape:Destroy()
                end

                g_pointTargeting.fallingShape = nil
                g_pointTargeting.labelsAtPathEnd = nil
                g_pointTargeting.shapePathEnd = nil
            end

            if destroyThroughCreatureLabels and g_pointTargeting ~= nil and g_pointTargeting.labelsAtThroughCreatures ~= nil then
                for _, marker in ipairs(g_pointTargeting.labelsAtThroughCreatures) do
                    marker:Destroy()
                end
                g_pointTargeting.labelsAtThroughCreatures = nil
            end

            if destroyFallDamageLabel and g_pointTargeting ~= nil and g_pointTargeting.fallDamageLabel ~= nil then
                g_pointTargeting.fallDamageLabel:Destroy()
                g_pointTargeting.fallDamageLabel = nil
                g_pointTargeting.fallDamageKey = nil
            end
        end,

        mappress = function(element, loc, point)
            if g_pointTargeting == nil then
                return
            end

            if g_token == nil or not g_token.valid then return end
            if g_currentAbility == nil then return end

            local shape = g_currentAbility.targetType

            --diagnostic: cross-floor targeting trace.
            print(string.format("XFLOOR:: mappress entry loc=%s loc.floor=%s caster.floor=%s shape=%s targeting=%s shapeRequiresConfirm=%s",
                tostring(loc and loc.str or "nil"),
                tostring(loc and loc.floor or "nil"),
                tostring(g_token and g_token.floorIndex or "nil"),
                tostring(shape),
                tostring(g_currentAbility:try_get("targeting", "direct")),
                tostring(g_pointTargeting.shapeRequiresConfirm)))

            --set the starting point of the line.
            if shape == "line" and #m_positionTargetsChosen == 0 then
                --a line ability's start square is stored as a bare Loc (see the declaration).
                m_positionTargetsChosen[#m_positionTargetsChosen + 1] = loc
                return
            end

            --Strict targeting: a player can't teleport to a space the hover found
            --out of line of effect. Directors bypass this.
            local teleportLoe = g_pointTargeting.teleportLoe
            if teleportLoe ~= nil and loc ~= nil and teleportLoe.key == loc.str
                and (not dmhub.isDM) and dmhub.GetSettingValue("strict:targeting") then
                return
            end

            --The hover already hides out-of-range spaces; this stops a click landing first.
            if DrawSteelActionBar.DirectSpaceOutOfRange(loc) then
                return
            end

            if loc ~= nil and (g_pointTargeting.shapeRequiresConfirm) and g_pointTargeting.shape ~= nil then
                g_pointTargeting.shapeRequiresConfirm = false
                g_pointTargeting.shapeConfirmedLoc = loc
                print(string.format("XFLOOR:: mappress shape-confirm stored loc.floor=%s", tostring(loc.floor)))
                return
            end

            if m_allowedAltitudeCalculator ~= nil and loc ~= nil then
                local info = { loc = loc, point = point, panel = element }
                m_altitudeController:FireEventTree("loc", info)
                loc = info.loc
                print(string.format("XFLOOR:: mappress after altitude controller loc.floor=%s", tostring(loc and loc.floor or "nil")))
            end

            local locOverride = g_currentAbility:try_get("casterLocOverride")
            local targetingType = g_currentAbility:try_get("targeting", "direct")

            if (shape == 'emptyspace' or shape == 'anyspace') and (targetingType == "direct" or targetingType == "pathfind" or targetingType == "vacated" or targetingType == "straightline" or targetingType == "straightpath" or targetingType == "straightpathignorecreatures") then
                --adjust the position of the location if we are moving with a large creature.
                if g_token.creatureDimensions.x > 1 and g_token.creatureDimensions.x % 2 == 1 then
                    for i = 3, g_token.creatureDimensions.x, 2 do
                        loc = loc.west.south
                    end
                end
            end

            --Strict movement: a player can't pick a square outside the drawn radius for a
            --push or a granted shift/move. Checked after the large-creature offset so it
            --uses the same square the preview does.
            if MoveTargetLocRejected(targetingType, loc) then
                return
            end

            --Only guaranteed complete charge routes can be committed. Recompute
            --on click so a stale hover preview cannot authorize an invalid route.
            local chargeOptions = g_currentAbility:GetChargeJumpOptions(g_token, g_currentSymbols, g_abilities)
            if chargeOptions ~= nil then
                local ok, plan = pcall(function() return g_token:PlanCharge(loc, chargeOptions) end)
                if not ok or plan == nil or plan.validCharge ~= true then
                    return
                end
            end

            print("WAYPOINT:: PRESS SHAPE:", g_pointTargeting.shape)
            if g_pointTargeting.shape ~= nil then
                local targets = m_positionTargetsChosen
                if g_currentAbility.targetType == "line" then
                    --line doesn't include the starting point as a target.
                    targets = {}
                end

                if g_currentAbility.targetType == 'emptyspace' or g_currentAbility.targetType == 'emptyspacefriend' or g_currentAbility.targetType == 'anyspace' then
                    print(string.format("XFLOOR:: mappress building emptyspace target loc.floor=%s", tostring(loc and loc.floor or "nil")))

                    --For multi-target emptyspace/anyspace abilities, clicking an already
                    --selected space deselects it instead of adding a duplicate.
                    --contiguous_wall targeting with wallStacking is the exception:
                    --re-clicking a chosen square STACKS another wall cube on it, so
                    --duplicates are welcome.
                    if (g_currentAbility.targetType == 'emptyspace' or g_currentAbility.targetType == 'anyspace')
                        and not (g_currentAbility.targeting == "contiguous_wall" and g_currentAbility.wallStacking)
                        and g_currentAbility:GetNumTargets(g_token, g_currentSymbols) > 1 and loc ~= nil then
                        local deselectedIndex = nil
                        for i, t in ipairs(targets) do
                            if t.loc ~= nil and t.loc.str == loc.str then
                                deselectedIndex = i
                                break
                            end
                        end
                        if deselectedIndex ~= nil then
                            local removed = targets[deselectedIndex]
                            table.remove(targets, deselectedIndex)

                            --wall abilities build live: deselecting a square removes
                            --the voxel that was placed there during targeting.
                            if g_currentAbility.targeting == "contiguous_wall" then
                                local buildWall = rawget(_G, "ActivatedAbilityBuildWallBehavior")
                                if buildWall ~= nil then
                                    buildWall.RemoveSquare(loc)
                                end
                            end

                            --only destroy the marker if we still track it: contiguous
                            --targeting calls ClearRadiusMarkers after every click, so
                            --the reference stored on the target may already be dead
                            --and destroying it again errors.
                            if removed.marker ~= nil then
                                for i = #g_radiusMarkers, 1, -1 do
                                    if g_radiusMarkers[i] == removed.marker then
                                        removed.marker:Destroy()
                                        table.remove(g_radiusMarkers, i)
                                        break
                                    end
                                end
                            end
                            local promptText = g_currentAbility:PromptText(g_token, targets, g_currentSymbols)
                            g_castMessage.data.promptText = promptText
                            g_castMessage:FireEvent("refresh")
                            --same rule CalculateSpellTargeting uses to show Confirm.
                            if g_currentAbility.targeting == "contiguous_wall" then
                                g_castButton:FireEvent("setVisible", g_currentAbility:CanCastAsIs(g_token, targets, g_currentSymbols))
                            end
                            return
                        end
                    end

                    --contiguous targeting ("wall N" and connected-spaces abilities):
                    --each square after the first must share a side with a square
                    --already chosen; the first square must be within the ability's
                    --range of the caster.
                    if loc ~= nil and (g_currentAbility.targeting == "contiguous" or g_currentAbility.targeting == "contiguous_wall") then
                        if #targets == 0 then
                            local range = g_currentAbility:GetRange(g_token.properties, g_currentSymbols)
                            local rangeSource = g_currentAbility:GetRangeSource(g_token)
                            if rangeSource:Distance(loc) > range then
                                return
                            end
                        else
                            local adjacent = false
                            for _,t in ipairs(targets) do
                                if t.loc ~= nil and t.loc.floor == loc.floor then
                                    local dx = math.abs(t.loc.x - loc.x)
                                    local dy = math.abs(t.loc.y - loc.y)
                                    --same square (dx+dy == 0) means stacking another
                                    --cube there; allowed for wall targeting with stacking.
                                    if dx + dy == 1 or (dx + dy == 0 and g_currentAbility.targeting == "contiguous_wall" and g_currentAbility.wallStacking) then
                                        adjacent = true
                                        break
                                    end
                                end
                            end
                            if not adjacent then
                                return
                            end
                        end
                    end

                    --wall building: a column that already reaches the floor's
                    --ceiling cannot take another cube. Refuse the click; the
                    --hover label explains with "Walls Stacked to Ceiling".
                    if loc ~= nil and g_currentAbility.targeting == "contiguous_wall" then
                        local buildWall = rawget(_G, "ActivatedAbilityBuildWallBehavior")
                        if buildWall ~= nil and buildWall.StackedToCeiling ~= nil and buildWall.StackedToCeiling(loc) then
                            return
                        end
                    end

                    targets[#targets + 1] = { loc = loc }

                    --wall abilities build live: place the voxel for this square
                    --immediately so the wall rises as squares are chosen. A casting
                    --destructor tears the placed squares down if targeting is
                    --cancelled; a committed cast keeps them (see CommitPlacement).
                    if g_currentAbility.targeting == "contiguous_wall" then
                        local buildWall = rawget(_G, "ActivatedAbilityBuildWallBehavior")
                        if buildWall ~= nil and buildWall.PlaceSquare(g_currentAbility, g_token, g_currentSymbols, loc) then
                            g_castingDestructors[#g_castingDestructors + 1] = function()
                                buildWall.CancelPlacement()
                            end
                        end
                    end
                else
                    for k, target in pairs(g_pointForceTargets) do
                        if g_currentAbility.targetType ~= 'all' or target ~= g_token or g_currentAbility.selfTarget then
                            targets[#targets + 1] = { loc = target.loc, token = target }
                        end
                    end
                end
                if g_castingEmoteSet and g_token.valid then
                    g_token.properties:Emote(g_castingEmoteSet .. 'cast', { start = true, ttl = 20 })
                end

                if g_currentAbility.sequentialTargeting and g_currentSymbols.targetnumber == nil then
                    g_currentSymbols.targetnumber = 1
                end

                local numTargets = g_currentAbility:GetNumTargets(g_token, g_currentSymbols)
                if (g_currentAbility.targetType == 'emptyspace' or g_currentAbility.targetType == 'anyspace') and #targets < numTargets then
                    --allow selection of more targets.
                    AddCustomAreaMarker({ loc }, 'white')
                    --Remember the marker for this target so we can destroy it
                    --if the same space is later clicked to deselect.
                    if #targets > 0 and targets[#targets].loc ~= nil and targets[#targets].loc.str == loc.str then
                        targets[#targets].marker = g_radiusMarkers[#g_radiusMarkers]
                    end

                    if g_currentAbility.targeting == "Contiguous" or g_currentAbility.targeting == "contiguous_wall" then
                        --targeting must be contiguous of current targets.
                        ClearRadiusMarkers()

                        if g_currentAbility.targeting == "contiguous" then
                            local duplicates = false
                            for i=#targets,2,-1 do
                                for j=1,i-1 do
                                    local a = targets[i].loc
                                    local b = targets[j].loc
                                    if a.str == b.str then
                                        --no duplicates.
                                        table.remove(targets, i)
                                        table.remove(targets, j)
                                        duplicates = true
                                        break
                                    end
                                end
                                if duplicates then
                                    break
                                end
                            end
                        end

                        local locs = {}

                        for _,target in ipairs(targets) do
                            if target.loc ~= nil then
                                locs[#locs + 1] = target.loc
                                locs[#locs+1] = target.loc.north
                                locs[#locs+1] = target.loc.south
                                locs[#locs+1] = target.loc.east
                                locs[#locs+1] = target.loc.west
                            end
                        end


                        print("MARK:: MARK LOCS")
                        g_radiusMarkers[#g_radiusMarkers + 1] = dmhub.MarkLocs{
                            locs = locs,
                            color = "#444444",
                        }
                    end

                    local promptText = g_currentAbility:PromptText(g_token, targets, g_currentSymbols)
                    g_castMessage.data.promptText = promptText
                    g_castMessage:FireEvent("refresh")

                    --a wall may be finished with fewer squares than the maximum.
                    --Same rule CalculateSpellTargeting uses to show Confirm.
                    if g_currentAbility.targeting == "contiguous_wall" then
                        g_castButton:FireEvent("setVisible", g_currentAbility:CanCastAsIs(g_token, targets, g_currentSymbols))
                    end
                    return
                end

                if targetingType == "pathfind" or targetingType == "vacated" then
                    --allow waypoint selection.

                    ClearRadiusMarkers()

                    local waypoints = {}
                    for _, pos in ipairs(m_positionTargetsChosen) do
                        waypoints[#waypoints + 1] = pos.loc
                    end

                    if #waypoints < 2 or waypoints[#waypoints].x ~= waypoints[#waypoints - 1].x or waypoints[#waypoints].y ~= waypoints[#waypoints - 1].y then
                        local mask = nil
                        if targetingType == "vacated" and g_currentSymbols.cast then
                            mask = g_currentSymbols.cast:GetVacatedSpaces()
                        end


                        local movementType = g_currentAbility:GetMovementType(g_token, g_currentSymbols)
                        local shifting = (movementType == "shift")
                        local moveFlags = {}
                        if shifting then
                            moveFlags[#moveFlags + 1] = "shifting"
                        end

                        local forcedMovement = g_currentAbility:try_get("targeting", "direct") == "straightline"
                        if forcedMovement then
                            moveFlags[#moveFlags+1] = "IgnoreMovementType"
                        end

                        local filterTargetPredicate = g_currentAbility:TargetLocPassesFilterPredicate(g_token, g_currentSymbols)
                        if not forcedMovement then
                            local restrictionFilter = g_token.properties:GetMovementRestrictionFilter(g_token)
                            if restrictionFilter ~= nil then
                                local baseFilter = filterTargetPredicate
                                filterTargetPredicate = function(loc) return baseFilter(loc) and restrictionFilter(loc) end
                            end
                        end
                        local radiusArgs = { moveFlags = moveFlags, waypoints = waypoints, mask = mask, filter = filterTargetPredicate}
                        local radiusMarker = g_token:MarkMovementRadius(g_range, radiusArgs)

                        if radiusMarker ~= nil then
                        print("MARK:: MARK LOCS")
                            g_radiusMarkers[#g_radiusMarkers + 1] = radiusMarker

                            --Strict movement: keep the legal-tile set in sync with this
                            --freshly-drawn radius (multi-step path case).
                            CaptureForcedMoveLegalLocs(g_token, g_range, radiusArgs)
                            return
                        end
                    end

                    if #waypoints >= 2 and waypoints[#waypoints].x == waypoints[#waypoints - 1].x and waypoints[#waypoints].y == waypoints[#waypoints - 1].y then
                        --last waypoint is the same as the previous one, so remove it.
                        waypoints[#waypoints] = nil
                        targets[#targets] = nil
                    end

                    while #waypoints > 0 and waypoints[#waypoints].x == targets[#targets].loc.x and waypoints[#waypoints].y == targets[#targets].loc.y do
                        waypoints[#waypoints] = nil
                    end

                    g_currentSymbols.waypoints = waypoints

                    --we don't have any movement left, so cast.
                end

                CommitSpaceTargetCast(targets)
            end
        end,

        escapePriority = EscapePriority.CANCEL_ACTION_BAR,
        escape = function(element)
            if g_currentAbility ~= nil and g_currentAbility.targetType == "line" and #m_positionTargetsChosen > 0 then
                local loc = m_positionTargetsChosen[#m_positionTargetsChosen]
                --clear the line start point.
                m_positionTargetsChosen = {}
                CalculateSpellTargeting()
                element:FireEvent("maphover", element.data.lastHoverLoc, element.data.lastHoverPoint)
                return
            end
            
            element:FireEvent("cancelCasting")
        end,
    }

    return resultPanel
end

local g_potentialTargetTokens = {}

--DIAG: last targeting-state summary printed, so the trace below only logs changes.
local g_lastTargetDiagLine = nil

local function CalculateSpellTargetFocusing(symbols)

    local range = symbols.range

    local potentialTargetTokens = {}
    if g_currentAbility == nil then return potentialTargetTokens end
    --A cast is in progress, so g_token (and its g_creature) is the caster.
    ---@cast g_token -nil
    ---@cast g_creature -nil
    local spell = g_currentAbility
    --DIAG: slider position, hoisted for the trace at the end of the function.
    --A stuck "Objects" is what explains an armed=0 pass. nil = never resolved.
    local diagTargetMode = nil
    if (spell.targetType == 'self' or spell.targetType == 'target' or spell.targetType == 'all' or spell.targetType == 'areatemplate') and g_synthesizedSpellsPanel:HasClass("collapsed") then

        local locs = nil
        if spell.targetType == "areatemplate" then

            local shape = dmhub.CalculateShape {
                shape = "areatemplate",
                token = g_token,
                objectTemplate = g_currentAbility:try_get("areaTemplateObjectId"),
            }

            if shape ~= nil and shape.locations ~= nil then
                locs = shape.locations
            end
        end

        local allTokens = nil
        --The ability card's targeting slider, resolved against what this
        --ability supports: which of creatures/objects to offer, and whether to
        --withhold the caster's own side ("Enemies"). See ActivatedAbility
        --GetTargetingMode in MCDMActivatedAbility.lua.
        local targeting, enemiesOnly = g_currentAbility:GetTargetingMode()
        --not `targeting`: that collapses "enemies" and "creatures" both to false.
        diagTargetMode = g_currentAbility:GetTargetMode()
        if g_currentAbility.targetAllegiance == "dead" then
            allTokens = dmhub.allTokensIncludingObjects
        elseif g_currentAbility.objectTarget == false then
            --Objects can still grant targeting to non-object abilities via
            --their additionalTargetFilter (ObjectGrantsTargeting), so include
            --object tokens and let TargetPassesFilter sort them out.
            allTokens = dmhub.allTokensIncludingObjects
        elseif g_currentAbility.targetAllegiance == "none" then
            allTokens = dmhub.allTokensIncludingObjects
        else
            if targeting == "all" or g_currentAbility.objectTarget == "conditional" then
                allTokens = dmhub.allTokensIncludingObjects
            elseif targeting == false then
                --"Enemies"/"Creatures" still need objects in the list: one whose
                --additionalTargetFilter grants targeting (e.g. the Gnoll Army)
                --counts as a creature here. The loop below drops the rest.
                allTokens = dmhub.allTokensIncludingObjects
            else
                -- targeting == true (Objects): use allTokensIncludingObjects so that
                -- creatures tagged treatAsObject appear as valid targets.
                allTokens = dmhub.allTokensIncludingObjects
            end
        end

        local proximityOrigin, proximityRange = DrawSteelActionBar.ProximityTargetingOrigin(g_currentAbility, g_token)
        local targetFirstModes = spell:UsesTargetFirstModes(g_token, symbols)

        for _, targetToken in ipairs(allTokens) do
            if targetToken.valid and targetToken.sheet ~= nil then
                if targetToken.sheet.data.targetInfo ~= nil then
                    targetToken.sheet:FireEvent("untarget")
                end

                local canTarget = true

                --An attackable, non-mundane object this ability can't pick because it can't target
                --objects. Shown as invalid with a reason, only within range, so a strike doesn't
                --light up every object on the map.
                local objectReason = nil
                if spell.targetType == "target" and range ~= nil
                    --Choosing minions to sacrifice never targets objects, so don't mark any.
                    and not DrawSteelActionBar._costReducers.IsChooser(g_currentAbility)
                    and targetToken:Distance(g_token) <= range + dmhub.unitsPerSquare then
                    objectReason = g_currentAbility:ObjectTargetingReason(g_token, targetToken, symbols)
                end

                -- For objectTarget abilities, respect the Creatures/Objects/Both setting.
                -- Object-only abilities (targetAllegiance == "none") don't show that
                -- slider at all, so a stale preference must not filter their candidates.
                if objectReason == nil and g_currentAbility.objectTarget == true and g_currentAbility.targetAllegiance ~= "none" then
                    local treatAsObject = (not targetToken.isObject) and
                                          targetToken.properties ~= nil and
                                          targetToken.properties:try_get("treatAsObject", false)
                    if targeting == false and treatAsObject then
                        -- "Creatures" mode: exclude creature-objects.
                        canTarget = false
                    elseif targeting == false and targetToken.isObject
                        and ActivatedAbility.IsMundaneTarget(targetToken)
                        and (not g_currentAbility:ObjectGrantsTargeting(g_token, targetToken, symbols)) then
                        -- "Creatures" mode: exclude mundane objects (no marker).
                        canTarget = false
                    elseif targeting == true and (not treatAsObject) and (not targetToken.isObject) then
                        -- "Objects" mode: exclude regular creatures.
                        canTarget = false
                    end
                end

                -- "Enemies" mode: don't offer the caster's own side as targets.
                -- This is a convenience for whoever is clicking, not a rule --
                -- the other slider positions hand the allies straight back --
                -- so it is applied here, to the candidate list, and not in
                -- GameSystem.AllowTargeting where it would also bind the AI and
                -- scripted casts. Objects and the caster itself are unaffected.
                if enemiesOnly and canTarget and (not targetToken.isObject)
                    and targetToken.charid ~= g_token.charid
                    and g_token:IsFriend(targetToken) then
                    canTarget = false
                end

                if (spell.targetType == 'self' or spell.targetType == 'all') and targetToken.charid ~= g_token.charid then
                    canTarget = false
                end

                if g_creature == targetToken.properties and (spell.targetType == 'target' or spell.targetType == 'all') then
                    -- "Can Target Self" flag lets the caster target itself alongside its other
                    -- candidates even when the ability is not selfTarget (e.g. a compelled free
                    -- strike that may hit an adjacent creature OR itself). TargetPassesFilter
                    -- (called below) also waives the allegiance filter for the flagged self target.
                    -- Always Targets Self abilities show the caster too, so the player can see they are included.
                    if spell.selfTarget == false and not spell.forceCasterTarget
                        and g_creature:CalculateNamedCustomAttribute("Can Target Self") <= 0 then
                        canTarget = false
                    end
                end

                if symbols ~= nil and symbols.forbiddentargets ~= nil and symbols.forbiddentargets[targetToken.charid] then
                    canTarget = false
                end

                if symbols ~= nil and symbols.allowedtargets ~= nil and not symbols.allowedtargets[targetToken.charid] then
                    canTarget = false
                end

                if locs ~= nil and canTarget then
                    canTarget = false
                    local locsOccupying = targetToken.locsOccupying
                    for _,loc in ipairs(locsOccupying) do
                        for _,shapeLoc in ipairs(locs) do
                            if loc.x == shapeLoc.x and loc.y == shapeLoc.y then
                                canTarget = true
                                break
                            end
                        end
                        if canTarget then
                            break
                        end
                    end
                end

                local failReason = nil
                --set when failReason is a line of effect reason, shown on the arrow, not the token.
                local failIsLineOfEffect = false

                --true when the target is shown only to explain why it can't be picked:
                --unlike a range or filter reason, the Director can't click past it.
                local blocked = false

                --The Hidden warning is the least important reason: it is held here and
                --shown only if range, line of effect and the other checks below all pass.
                local hiddenReason = nil

                if canTarget and objectReason ~= nil then
                    failReason = objectReason
                    blocked = true
                elseif canTarget then
                    local warningKind
                    --true: the player sees the reason, so rank it against the other checks.
                    canTarget, failReason, warningKind = spell:TargetPassesFilter(g_token, targetToken, symbols, nil, true)
                    if failReason ~= nil then
                        canTarget = true
                    end
                    if warningKind == "hidden" then
                        hiddenReason = failReason
                        failReason = nil
                    end
                end

                --The targeting rule treats Hidden creatures as hidden from enemies only, but an
                --ally may not be able to see a hidden friend either, so warn before a strike on one.
                if canTarget and hiddenReason == nil and targetToken.charid ~= g_token.charid
                    and g_token:IsFriend(targetToken) and g_currentAbility:HasKeyword("Strike")
                    and targetToken.properties:HasNamedCondition("Hidden")
                    and not RuleUtils.SeesPastHidden(g_token, targetToken) then
                    hiddenReason = "Cannot target a hidden creature with a strike"
                end

                if targetToken.properties:CalculateNamedCustomAttribute("Untargetable") > 0 then
                    failReason = "Target is untargetable"
                end

                --enforced by GameSystem.AllowTargeting; this just surfaces the reason.
                if g_currentAbility:HasKeyword("Strike") and targetToken.properties:CalculateNamedCustomAttribute("Untargetable By Strikes") > 0 then
                    failReason = "This creature can't be targeted by strikes"
                end

                local casterLocOverride = g_currentAbility:try_get("casterLocOverride")
                local rangeSource = g_currentAbility:GetRangeSource(g_token)
                local directRangeSource = casterLocOverride or rangeSource
                --Proximity targeting: a target not yet picked is measured from an earlier target at the
                --proximity range. A picked one is measured by its place in the pick order (the first from the caster).
                local targetRange = range
                local targetProximityOrigin, targetProximityRange = proximityOrigin, proximityRange
                if list_contains(g_targetsChosen, targetToken.charid) then
                    targetProximityOrigin, targetProximityRange = DrawSteelActionBar.ProximityTargetingOrigin(g_currentAbility, g_token, targetToken)
                end
                if targetProximityOrigin ~= nil then
                    rangeSource = targetProximityOrigin
                    directRangeSource = targetProximityOrigin
                    targetRange = targetProximityRange
                end
                local checkStrictRange = (not g_token.properties.minion) or rangeSource ~= g_token

                if canTarget then
                    --give us an extra square of range to account for diagonals.
                    --Relays don't help a proximity target, here or in the altitude check
                    --below: it must be in reach of the earlier target itself.
                    if failReason == nil and spell.targetType ~= "areatemplate" and checkStrictRange and not (targetRange + dmhub.unitsPerSquare > targetToken:Distance(directRangeSource)) then
                        if targetProximityOrigin ~= nil or not CastingOriginCoversTarget(spell, g_token, targetToken, targetRange) then
                            failReason = "Out of range"
                        end
                    end

                    --altitude range check under Draw Steel "free diagonals": the 3D distance is
                    --Chebyshev -- max(horizDist, altDiff) -- so altitude only takes a target out
                    --of range when it alone exceeds the range. Mirrors EffectiveArrowRange and
                    --AddModifierLabelsToMarker so arrow greying, the "Out of Range" label, and
                    --the strict-targeting block all agree.
                    if failReason == nil and spell.targetType ~= "areatemplate" and checkStrictRange then
                        --The gap between the creatures' heights, so a Size 2 caster
                        --reaches a target standing 2 squares up (PEK8NNCT).
                        local altDiff = RuleUtils.VerticalGapInTiles(rangeSource, targetToken)
                        if altDiff > 0 then
                            local horizDist = targetToken:Distance(directRangeSource)
                            local altDiffUnits = altDiff * dmhub.unitsPerSquare
                            if math.max(horizDist, altDiffUnits) >= targetRange + dmhub.unitsPerSquare
                                and (targetProximityOrigin ~= nil or not CastingOriginCoversTarget(spell, g_token, targetToken, targetRange)) then
                                failReason = string.format("Out of range (altitude difference: %d)", altDiff)
                            end
                        end
                    end

                    --Line of effect: a single-target ability can't reach a creature
                    --behind a wall, so under strict targeting a player can't pick it.
                    --Area abilities already drop such targets in TargetPassesFilter.
                    --Squad strikes draw from each minion (any one may reach), and an
                    --aura's casterLocOverride cast has no caster token to measure from.
                    --A proximity target always has an origin to measure from, even on an aura cast.
                    if failReason == nil and spell.targetType == "target" and (casterLocOverride == nil or targetProximityOrigin ~= nil)
                        and targetToken.charid ~= g_token.charid and not SquadStrikeActive() then
                        failReason = DrawSteelActionBar.LineOfEffectFailReason(g_token, targetToken,
                            targetProximityOrigin or DrawSteelActionBar.RangeMeasureOrigin(g_currentAbility, g_token, targetToken))
                        failIsLineOfEffect = failReason ~= nil
                    end

                    --Target-first abilities (Heal): a creature in reach that no mode can be
                    --used on is invalid, with each mode's Unavailable Text as the reason.
                    if failReason == nil and targetFirstModes then
                        failReason = spell:TargetFirstUnavailableReason(g_token, targetToken)
                    end

                    failReason = failReason or hiddenReason
                    local valid = failReason == nil

                    if targetToken.valid and targetToken.sheet ~= nil then
                        if targetToken.sheet.data.targetInfo ~= nil then
                            targetToken.sheet.data.targetInfo = nil
                            targetToken.sheet:FireEvent("untarget")
                        end

                        --count if there are multiple rays for this target.
                        local raycount = 0
                        for key, ray in pairs(m_targetLineOfSightRays) do
                            if string.ends_with(key, targetToken.charid) then
                                raycount = raycount + 1
                            end
                        end

                        local classes = cond(valid, {}, { 'invalid' })
                        if raycount >= 2 then
                            classes[#classes + 1] = "two"
                            if raycount >= 3 then
                                classes[#classes + 1] = "three"
                            end
                        end

                        targetToken.sheet.data.targetInfo = g_targetInfo
                        --record validity so click handlers can reject invalid
                        --targets when strict-targeting is enforced for players.
                        targetToken.sheet.data.targetValid = valid
                        targetToken.sheet.data.targetBlocked = blocked
                        --out-of-range and line of effect are shown as arrow labels instead of a token tooltip.
                        local tooltipReason = failReason
                        if tooltipReason ~= nil and (failIsLineOfEffect or string.starts_with(tooltipReason, "Out of range")
                            or string.find(tooltipReason, "Line of Effect", 1, true) ~= nil) then
                            tooltipReason = nil
                        end
                        --Tell the player why the caster is marked as a target.
                        if tooltipReason == nil and spell.forceCasterTarget and targetToken.charid == g_token.charid then
                            tooltipReason = string.format("Automatically targeted: %s always targets its user, in addition to the targets you choose.", spell.name)
                        end
                        targetToken.sheet:FireEvent('target', { valid = valid, classes = classes, reason = tooltipReason })

                        potentialTargetTokens[#potentialTargetTokens + 1] = targetToken
                    end
                end
            end
        end
    end

    --Squad coordinated strike: make the squad's own minions clickable so the
    --player can lock a specific minion to a target (click the minion, then the
    --target). Auto-assignment still handles every unlocked minion.
    if SquadStrikeActive() then
        local squad = g_token.properties:try_get("_tmp_minionSquad")
        if squad ~= nil and squad.tokens ~= nil then
            for _, tok in ipairs(squad.tokens) do
                if tok ~= nil and tok.valid and tok.sheet ~= nil
                    and (not tok.properties:IsDead()) and tok.properties:IsActiveInSquad() then
                    if tok.sheet.data.targetInfo ~= nil and tok.sheet.data.targetInfo ~= g_targetInfo then
                        tok.sheet:FireEvent("untarget")
                    end
                    tok.sheet.data.targetInfo = g_targetInfo
                    tok.sheet.data.targetValid = true
                    tok.sheet.data.targetBlocked = nil
                    tok.sheet:FireEvent("target", { valid = true })
                end
            end
        end
    end

    --DIAG: compact targeting-state trace for the invoke-prompt hang
    --investigation. Logs once per state change: which ability is targeting,
    --as whom, and how many candidate tokens were armed/valid. Safe to keep.
    local validCount = 0
    for _, tok in ipairs(potentialTargetTokens) do
        if tok.valid and tok.sheet ~= nil and tok.sheet.data.targetValid then
            validCount = validCount + 1
        end
    end
    local diagLine = string.format("TARGETDIAG:: ability=%s caster=%s mode=%s armed=%d valid=%d chosen=%d",
        tostring(spell.name),
        tostring(g_token ~= nil and (g_token.name or g_token.charid) or "nil"),
        tostring(diagTargetMode),
        #potentialTargetTokens, validCount, #g_targetsChosen)
    if diagLine ~= g_lastTargetDiagLine then
        g_lastTargetDiagLine = diagLine
        print(string.format("%s T=%.2f", diagLine, dmhub.Time()))
    end

    --what the Hidden watch compares against to notice a reveal mid-targeting.
    DrawSteelActionBar._hiddenWatch.signature = DrawSteelActionBar._hiddenWatch.Signature()

    return potentialTargetTokens
end

CalculateSpellTargeting = function(forceCast, initialSetup)
    if g_currentAbility == nil then
        dmhub.Debug("ActionBar: CalculateSpellTargeting called with nil g_currentAbility")
        return
    end
    if g_skipButton == nil then return end

    if g_token == nil then
        dmhub.CloudError("nil token: " .. traceback())
        return
    end

    if g_currentAbility.targetType == 'point' then

    else
        local targets = BuildTargetsList()

        local range = g_currentAbility:GetRange(g_token.properties, g_currentSymbols)
        g_currentSymbols.range = range

        --if this spell dictates specific targeting rays to use.
        local rays = g_currentAbility:GetTargetingRays(g_token, range, g_currentSymbols, targets)
        --GetTargetingRays declares its @return as table<{a, b}>[], which LuaLS reads as a
        --map keyed by the record; the elements are these (MCDMActivatedAbility.lua).
        ---@cast rays nil|{a: CharacterToken, b: CharacterToken, locked: nil|boolean}[]
        if rays ~= nil then
            ReplaceTargetLineOfSightRays(rays, g_currentAbility, range)

            --record the targeting as symbols.
            local targetPairs = {}
            for i, ray in ipairs(rays) do
                targetPairs[#targetPairs + 1] = { a = ray.a.charid, b = ray.b.charid }
            end

            g_currentSymbols.targetPairs = targetPairs
        else
            g_currentSymbols.targetPairs = nil
        end

        g_skipButton:SetClass("collapsed", not g_currentAbility:try_get("skippable", false))

        -- Don't auto-cast on initial setup unless requested.
        -- When a promptOverride is set (e.g. an invoke-ability prompt), fall through to the
        -- confirmation UI so the player can read the prompt and click Confirm when the
        -- targets arrived PRE-SELECTED via the inherited target list. If the player chose
        -- the targets by clicking them (g_manualTargetChosen), reaching the target cap
        -- completes the cast normally -- the prompt was visible throughout targeting, and
        -- requiring an extra Confirm after an explicit click just adds friction (e.g. the
        -- one-creature picks invoked per wall square by manipulate_targets). An explicit
        -- Confirm click (forceCast = true) always goes through regardless.
        --An invoked multi-mode ability (e.g. a summoned minion's damage type choice) waits
        --the same way, or it would fire in mode 1 before the player can pick.
        local awaitsModeChoice = g_currentSymbols.invoked and g_currentAbility.multipleModes
            and #g_currentAbility:try_get("modeList", {}) > 1
        local hasPromptOverride = (g_currentAbility:try_get("promptOverride") ~= nil or awaitsModeChoice)
            and not g_manualTargetChosen
        --Target-then-mode abilities (Heal) never cast on the target click: the mode
        --buttons that appear afterwards are what cast (they pass forceCast).
        local modeAfterTargeting = g_currentAbility:UsesTargetFirstModes(g_token, g_currentSymbols)
        if modeAfterTargeting then
            hasPromptOverride = true
        end
        --A chooser shell (e.g. "Make Melee Free Strike") is targetType self, so one
        --pre-selected target (an Opportunity Attack's mover) already fills it. Casting
        --the shell does nothing and cancels silently (5NBZASN4): wait for the player to
        --pick one of its abilities. Exactly one choice is swapped in by the invoke before
        --it gets here, and an ability with no choices returns nil and is unaffected.
        local awaitsSynthChoice = false
        if (not forceCast) and g_currentAbility:RequiresPromptWhenCast() then
            local synth = g_currentAbility:SynthesizeAbilities(g_creature)
            awaitsSynthChoice = synth ~= nil and #synth > 0
        end
        if forceCast or ((not g_currentAbility:CanSelectMoreTargets(g_token, targets, g_currentSymbols)) and not hasPromptOverride and not awaitsSynthChoice) then --temporarily disabled -David -- and not initialSetup then
            --we can't select more targets, so cast the spell in here.
            g_token.lookAtMouse = false
            if g_castingEmoteSet and g_token.valid then
                g_token.properties:Emote(g_castingEmoteSet .. 'cast', { start = true, ttl = 20 })
            end

            if g_currentAbility.sequentialTargeting and g_currentSymbols.targetnumber == nil then
                g_currentSymbols.targetnumber = 1
                g_currentSymbols.targetcount = g_currentAbility:GetNumTargets(g_token, g_currentSymbols)
            end

            --make any active targeted tokens keep their targeting until the spell is done.
            local adoptedTargets = {}
            for k, token in pairs(dmhub.allTokensIncludingObjects) do
                if token.valid and token.sheet ~= nil and token.sheet.data.targetInfo == g_targetInfo then
                    token.sheet:FireEvent('adoptSelectedTargets', adoptedTargets)
                end
            end

            targets = g_currentAbility:PrepareTargets(g_token, g_currentSymbols, targets)

            --A cost reducer's targeting step only records its targets.
            if DrawSteelActionBar._costReducers.InterceptCast(g_currentAbility, targets) then
                g_currentAbility = nil
                if g_abilityController ~= nil then
                    g_abilityController:FireEvent("finishCasting")
                end
                return
            end

            --Under strict rules, an ability started only through a cost reducer needs
            --enough chosen (e.g. minions) to afford it before it can be cast.
            if DrawSteelActionBar._costReducers.BlocksCast(g_token, g_currentCostProposal, g_currentSymbols) then
                return
            end

            AdoptLineOfSightMark()

            --any triggers created while casting are attached to the spell.
            local attachedTriggers = nil
            if m_castingTriggers ~= nil then
                for _, trigger in ipairs(m_castingTriggers) do
                    if trigger.triggered then
                        attachedTriggers = attachedTriggers or {}
                        attachedTriggers[#attachedTriggers + 1] = DeepCopy(trigger)
                    end
                end
            end

            CharacterPanel.HighlightAbilitySection{
                ability = g_currentAbility,
                caster = g_token,
                section = "main",
            }

            AppendImprovementCosts(g_currentCostProposal)

            RecordPartnerBurstRetargets(targets)

            local clearAbility = g_currentAbility

            --wall live-placement: mark the session committed so the casting
            --destructors don't tear down the already-built wall (behaviors run on
            --a coroutine after finishCasting fires the destructors).
            if g_currentAbility.targeting == "contiguous_wall" then
                local buildWall = rawget(_G, "ActivatedAbilityBuildWallBehavior")
                if buildWall ~= nil then
                    buildWall.CommitPlacement(g_currentAbility)
                end
            end

            --Fire pre-cast controls (e.g. Acolyte Invoke). See FireCastControlsOnCommit
            --for the rationale on ordering: it must run before Cast() so symbols (e.g.
            --Cast.Invoked) are visible to behaviors and pre-cast effects (self damage,
            --resource adjustments) post-commit cleanly.
            FireCastControlsOnCommit(g_currentAbility, g_currentSymbols, g_token, targets)
            local castControlsResolveHandler = MakeCastControlsOnResolveHandler(g_token)

            --Director overview (slice (e)): implicit claim at target confirm,
            --only when legal; see g_overviewCastPending. No-op otherwise.
            OverviewClaimBeforeCast(g_token)

            --An object caster turned to face its target keeps that facing.
            DrawSteelActionBar._aim.Commit(g_token, targets)

            local reducerHooks = DrawSteelActionBar._costReducers.TakePending(g_currentAbility, g_currentSymbols)
            g_currentAbility:Cast(g_token, targets, {
                attachedTriggers = attachedTriggers,
                costOverride = g_currentCostProposal,
                symbols = g_currentSymbols,
                markLineOfSight = m_targetLineOfSightRays,
                resolveCostReducers = reducerHooks.resolveNow,
                OnFinishCastHandlers = {
                    function()
                        CharacterPanel.HideAbility(clearAbility)
                        for _, panel in ipairs(adoptedTargets) do
                            if panel ~= nil and panel.valid then
                                panel:FireEvent("destroy")
                            end
                        end
                    end,
                    castControlsResolveHandler,
                    reducerHooks.onFinish,
                },
            })
            m_targetLineOfSightRays = {}

            g_currentAbility = nil

            if g_abilityController == nil then return end
            g_abilityController:FireEvent("finishCasting")
        else
            if g_ammoChoicePanel == nil or g_synthesizedSpellsPanel == nil or g_castChargesInput == nil then return end
            g_ammoChoicePanel:FireEvent("refreshSpell")
            g_synthesizedSpellsPanel:FireEvent("refreshSpell")
            g_castChargesInput:FireEvent("refreshSpell")

            local synthesizedSpells = g_synthesizedSpellsPanel.data.synthesized
            --A wall's targets are the squares placed so far, not creatures.
            --Counting creatures would hide Confirm whenever this refreshes
            --while squares are being placed.
            local shownTargets = targets
            if g_currentAbility.targeting == "contiguous_wall" then
                shownTargets = m_positionTargetsChosen
            end

            --Target-first abilities cast from their mode buttons, so there is no Confirm
            --button; the prompt asks the player to pick an option for the chosen target.
            local canConfirm = g_currentAbility:CanCastAsIs(g_token, shownTargets, g_currentSymbols) and
                not (synthesizedSpells ~= nil and #synthesizedSpells > 0) and not modeAfterTargeting
            g_castButton:FireEvent("setVisible", canConfirm)


            local promptText = g_currentAbility:PromptText(g_token, shownTargets, g_currentSymbols, synthesizedSpells)
            if modeAfterTargeting and #shownTargets > 0 and shownTargets[1].token ~= nil then
                local targetToken = shownTargets[1].token --[[@as CharacterToken]]
                local targetName = creature.GetTokenDescription(targetToken)
                --When no mode works on this target, say so rather than asking for a choice.
                if g_currentAbility:TargetFirstUnavailableReason(g_token, targetToken) ~= nil then
                    promptText = string.format("%s can't be used on %s", g_currentAbility.name, targetName)
                else
                    promptText = string.format("%s %s: choose an option", g_currentAbility.name, targetName)
                end
            end
            --Abilities that need no targets (targetType 'all', zero targets) have no
            --prompt of their own, which left a bare Confirm button with nothing
            --explaining it. Give the player a sentence naming what they are confirming.
            if canConfirm and (promptText == nil or promptText == "") then
                promptText = string.format("Use %s?", g_currentAbility.name or "this ability")
            end
            --While a minion is armed for a lock, prompt for its target.
            --Otherwise, during squad targeting, add a hint that clicking a
            --minion lets the player choose its target instead of using the
            --automatic closest-minion assignment.
            if SquadStrikeActive() then
                if g_squadPendingLockMinion ~= nil and g_squadPendingLockMinion.valid then
                    promptText = string.format("Choose a target to lock for %s", creature.GetTokenDescription(g_squadPendingLockMinion))
                else
                    local hint = "<size=75%><i>Click one of your minions to choose which minion attacks which target</i></size>"
                    if promptText == nil or promptText == "" then
                        promptText = hint
                    else
                        promptText = promptText .. "\n" .. hint
                    end
                end
            end
            g_castMessage.data.promptText = promptText
            g_castMessage:FireEvent("refresh")

            --A hideSightlines ability (e.g. the "you may hide" prompt Black Ash
            --Teleport invokes after the teleport lands) shows the Hide gate's red
            --enemy sight-line arrows while its confirmation prompt is up, so the
            --player can see who would spot them before choosing to hide. The
            --"castPrompt" owner string keeps these distinct from hover-owned
            --arrows; cancelCasting clears them.
            if g_currentAbility:try_get("hideSightlines", false) then
                ShowFilterSightlineRays("castPrompt")
            elseif g_filterSightlines.owner == "castPrompt" then
                ClearFilterSightlineRays()
            end

            g_castModesPanel:FireEvent("refreshModes")
            g_forcedMovementTypePanel:FireEvent("refreshForcedMovement")

            local range = g_currentAbility:GetRange(g_token.properties, g_currentSymbols)
            print("MovementRadius:: RANGE", range)
            g_currentSymbols.numberoftargets = #targets
            g_currentSymbols.range = range
            g_range = range

            --Some auras (Doom Magnet) stop blocking once their owner is picked, so the
            --target filter needs to know who is picked already.
            g_currentSymbols.targetsChosen = g_targetsChosen
            g_potentialTargetTokens = CalculateSpellTargetFocusing(g_currentSymbols)

            --An invoked strike with nobody in reach (the strike after a rush that was
            --stopped short) would otherwise sit with nothing clickable and no word why.
            local noTargetHint = DrawSteelActionBar.NoValidTargetPromptHint(g_currentAbility, g_currentSymbols, g_potentialTargetTokens, #targets)
            if noTargetHint ~= nil then
                local shownPrompt = g_castMessage.data.promptText
                if shownPrompt == nil or shownPrompt == "" then
                    g_castMessage.data.promptText = noTargetHint
                else
                    g_castMessage.data.promptText = shownPrompt .. "\n" .. noTargetHint
                end
                g_castMessage:FireEvent("refresh")
            end

            --refresh the radius marker.
            if g_currentAbility.targetType == "line" then
                ClearRadiusMarkers()

                if #m_positionTargetsChosen == 0 then
                    local loc = g_currentAbility:try_get("casterLocOverride")
                    local lineDistance = g_currentAbility:GetLineDistance(g_token.properties, g_currentSymbols)
                    AddRadiusMarker(loc, lineDistance, 'white')
                end
                
            elseif (g_currentAbility.targetType == "emptyspace" or g_currentAbility.targetType == "anyspace") and (g_currentAbility:try_get("targeting", "direct") == "pathfind" or g_currentAbility:try_get("targeting", "direct") == "vacated" or g_currentAbility:try_get("targeting", "direct") == "straightline") then
                ClearRadiusMarkers()

                local waypoints = {}
                for _, pos in ipairs(m_positionTargetsChosen) do
                    waypoints[#waypoints + 1] = pos.loc
                end

                local mask = nil
                if g_currentAbility:try_get("targeting", "direct") == "vacated" and g_currentSymbols.cast then
                    mask = g_currentSymbols.cast:GetVacatedSpaces()
                end

                local movementType = g_currentAbility:GetMovementType(g_token, g_currentSymbols)
                local shifting = (movementType == "shift")
                local moveFlags = {}
                if shifting then
                    moveFlags[#moveFlags + 1] = "shifting"
                end
                -- For forced movement (straightline targeting), show all tiles in range
                -- regardless of walls so the player can target "into" a wall.
                if g_currentAbility:try_get("targeting", "direct") == "straightline" then
                    moveFlags[#moveFlags + 1] = "IgnoreWalls"
                    moveFlags[#moveFlags + 1] = "IgnoreMovementType"
                end

                m_allowedAltitudeCalculator = g_currentAbility:TargetLocMaxElevationChangeFunction(g_token, g_currentSymbols)
                --Teleports default to landing on the ground ("min"); forced movement keeps "max".
                SetAltitudeMode(m_allowedAltitudeCalculator ~= nil and "movement" or nil,
                    cond(movementType == "teleport", "min", nil))
                print("ALT:: CALC ALT:", m_allowedAltitudeCalculator)


                local filterTargetPredicate = g_currentAbility:TargetLocPassesFilterPredicate(g_token, g_currentSymbols)
                if g_currentAbility:try_get("targeting", "direct") ~= "straightline" then
                    local restrictionFilter = g_token.properties:GetMovementRestrictionFilter(g_token)
                    if restrictionFilter ~= nil then
                        local baseFilter = filterTargetPredicate
                        filterTargetPredicate = function(loc) return baseFilter(loc) and restrictionFilter(loc) end
                    end
                end

                print("MARK:: MovementRadius:: MARK", range)
                local radiusArgs = { moveFlags = moveFlags, waypoints = waypoints, mask = mask, filter = filterTargetPredicate }
                g_radiusMarkers[#g_radiusMarkers + 1] = g_token:MarkMovementRadius(range, radiusArgs)

                --Strict movement: capture the EXACT tiles this radius is drawn from so
                --forced moves and ability-granted moves/shifts can be confined to them.
                CaptureForcedMoveLegalLocs(g_token, range, radiusArgs)
            elseif (g_currentAbility.targetType ~= 'line' or g_currentAbility.canChooseLowerRange) and g_currentAbility.targetType ~= 'cone' and g_currentAbility.targetType ~= 'self' and g_currentAbility.targetType ~= 'all' and g_currentAbility.targetType ~= 'map' and g_currentAbility.targetType ~= 'areatemplate' then
                local loc = g_currentAbility:try_get("casterLocOverride")

                local proximityOrigin, proximityRange = DrawSteelActionBar.ProximityTargetingOrigin(g_currentAbility, g_token)
                if proximityOrigin ~= nil then
                    loc = proximityOrigin.locsOccupying
                    range = proximityRange
                end

                ClearRadiusMarkers()

                m_allowedAltitudeCalculator = nil
                local customLocs = g_currentAbility:CustomTargetShape(g_token, range, g_currentSymbols, targets)

                if customLocs == nil then
                    local filterTargetPredicate = g_currentAbility:TargetLocPassesFilterPredicate(g_token,
                        g_currentSymbols)

                    --Direct Path moves: light only squares the straight move reaches, not
                    --ones behind a wall or creature where it would stop short.
                    if DrawSteelActionBar.IsDirectPathMove(g_currentAbility) then
                        local reachFilter = DrawSteelActionBar.StraightPathReachFilter(range)
                        local baseFilter = filterTargetPredicate
                        local mover = g_token
                        --A creature bigger than one square is aimed by its centre square but moves by its
                        --corner square, so shift each square the same way a click does before testing it.
                        filterTargetPredicate = function(squareLoc)
                            local anchor = DrawSteelActionBar.TeleportAnchorLoc(mover, squareLoc)
                            return (baseFilter == nil or baseFilter(anchor)) and (reachFilter == nil or reachFilter(anchor))
                        end
                    end

                    local tierRadii = g_currentAbility:GetTargetingTierRadii(g_token, g_currentSymbols)
                    if tierRadii ~= nil then
                        --Tiered targeting (e.g. Jump): one ring per tier. When the
                        --ring carries a reachability-accurate tile set (ring.locs,
                        --from CalculateJumpReachable) it is drawn as a white
                        --solid/dashed/dotted outline of exactly the tiles that
                        --tier can land on. Fallback (older engine): colored
                        --distance annuli.
                        local prevTiles = 0
                        for _, ring in ipairs(tierRadii) do
                            --An invisible ring (e.g. the tier 1 ring of a caster
                            --who cannot roll below tier 2) exists only for the
                            --hover required-tier logic: draw nothing, and leave
                            --prevTiles alone so the next visible ring's annulus
                            --covers its zone.
                            if ring.invisible then
                            elseif ring.locs ~= nil then
                                local ringLocs = ring.locs
                                if filterTargetPredicate ~= nil then
                                    local filtered = {}
                                    for _, l in ipairs(ringLocs) do
                                        if filterTargetPredicate(l) then
                                            filtered[#filtered + 1] = l
                                        end
                                    end
                                    ringLocs = filtered
                                end
                                if #ringLocs > 0 then
                                    g_radiusMarkers[#g_radiusMarkers + 1] = dmhub.MarkLocs {
                                        locs = ringLocs,
                                        color = ring.color,
                                        style = ring.style,
                                    }
                                end
                                prevTiles = ring.tiles
                            else
                                local minTiles = prevTiles
                                AddRadiusMarker(loc, ring.radius, ring.color, function(l)
                                    if filterTargetPredicate ~= nil and (not filterTargetPredicate(l)) then
                                        return false
                                    end
                                    return DistanceFromCasterInTiles(l) > minTiles
                                end)
                                prevTiles = ring.tiles
                            end
                        end
                    else
                        print("MovementRadius:: MARK", range)
                        AddRadiusMarker(loc, range, 'white', filterTargetPredicate)

                        --The radius above can only produce squares on the caster's floor. A
                        --whitelist that reaches onto other floors marks those directly.
                        MarkOffFloorWhitelist()
                    end

                    m_allowedAltitudeCalculator = g_currentAbility:TargetLocMaxElevationChangeFunction(g_token, g_currentSymbols)
                    --Cube targeting opts into the controller in "cube" mode (no min/max
                    --calculator; default is "On Ground"). Forced-movement abilities use
                    --"movement" mode with a calculator that bounds min/max. Teleports also
                    --use "movement" mode but default to landing on the ground ("min").
                    if m_allowedAltitudeCalculator ~= nil then
                        local defaultTarget = nil
                        if g_currentAbility:GetMovementType(g_token, g_currentSymbols) == "teleport" then
                            defaultTarget = "min"
                        end
                        SetAltitudeMode("movement", defaultTarget)
                    elseif g_currentAbility.targetType == "cube" then
                        SetAltitudeMode("cube")
                    else
                        SetAltitudeMode(nil)
                    end
                else
                    AddCustomAreaMarker(customLocs, 'white')
                end
            elseif g_currentAbility.targetType == 'all' or g_currentAbility.targetType == 'areatemplate' then
                --synthesize a map hover event to highlight the area.
                if g_abilityController == nil then return end
                g_abilityController:FireEvent("maphover", nil, 'all')
            end
        end
    end
end

RegisterCustomActionBar(CreateActionBar)

--On reset-turn / backup-restore, cancel any in-progress cast on this client.
--cancelCasting is the same event the escape key fires; it runs the full action
--bar cleanup (HideAbility, RemoveTokenTargeting, ClearPointTargeting, clears
--g_currentAbility, collapses cast controls, clears LoS markers, etc.).
dmhub.RegisterEventHandler("restoreFromBackup", function()
    if g_currentAbility ~= nil and g_abilityController ~= nil and g_abilityController.valid then
        g_abilityController:FireEvent("cancelCasting")
    end
end)

--- Called just before these creatures' turn ends on this client. If the player picked an
--- ability from the bar for one of them and is still targeting it (never cast), cancel it,
--- as Escape would. Left armed, it kept IsCastingSpell() true after the turn passed, and
--- every later invoke waits for that to clear: the next save card or Monster AI cast
--- waited forever (3VAQJS4A, YYK97NNG). Invoked prompts are left alone: End Turn already
--- waits for those to be answered.
--- @param tokens CharacterToken[]
function DrawSteelActionBar.CancelUncastAbilityForEndingTurn(tokens)
    if g_currentAbility == nil or g_abilityController == nil or not g_abilityController.valid then
        return
    end
    if g_currentSymbols ~= nil and g_currentSymbols.invoked then
        return
    end
    if g_token == nil or not g_token.valid then
        return
    end
    for _,tok in ipairs(tokens or {}) do
        if tok ~= nil and tok.valid and tok.charid == g_token.charid then
            printf("ENDTURN:: cancelling %s's uncast %s", tostring(g_token.name or g_token.charid), tostring(g_currentAbility.name))
            g_abilityController:FireEvent("cancelCasting")
            return
        end
    end
end
--RegisterCustomActionBar(nil)

-- =============================================================================
-- On-map search reveal: open an ability's drawer menu and pulse its row.
--
-- When the director searches an on-map monster's ability (the map-view context
-- provider in CharacterPanel.lua), the result selects + centres the token; its
-- abilities then populate this bar. This points the director at the matched
-- ability: open the drawer dropdown it lives in and pulse its row. Exposed on
-- the shared Search table (field access is nil-safe across modules). A no-op
-- when the ability is not on the bar (traits route here as nil; an ability that
-- no drawer surfaces is skipped). Every panel read is pcall-guarded.
-- =============================================================================
Search.RevealActionBarAbility = function(tokenid, abilityName)
    if type(abilityName) ~= "string" or abilityName == "" then
        return
    end

    --g_abilities populates asynchronously after SelectToken, so retry until the
    --bar is showing the right token and the matched ability is present.
    local openAttempts = 0
    local function openDrawer()
        if mod.unloaded then
            return
        end
        if g_actionBar == nil or not g_actionBar.valid or g_token == nil or g_token.charid ~= tokenid then
            openAttempts = openAttempts + 1
            if openAttempts < 30 then dmhub.Schedule(0.1, openDrawer) end
            return
        end

        local matched = nil
        for _, ability in ipairs(g_abilities or {}) do
            local ok, nm = pcall(function() return ability.name end)
            if ok and nm == abilityName then
                matched = ability
                break
            end
        end
        if matched == nil then
            openAttempts = openAttempts + 1
            if openAttempts < 30 then dmhub.Schedule(0.1, openDrawer) end
            return
        end

        local drawerType = DrawerTypeForAbility(matched)
        if drawerType == nil then
            return
        end

        --Find the drawer of that type and open its dropdown. press toggles, so
        --only press when it is not already the active (open) drawer.
        local drawer = nil
        local function walkDrawer(p, depth)
            if p == nil or depth > 10 or drawer ~= nil then return end
            local dt = nil
            pcall(function() dt = p.data and p.data.drawerType or nil end)
            if dt == drawerType then drawer = p return end
            local ok, ch = pcall(function() return p.children end)
            if ok and type(ch) == "table" then
                for _, c in ipairs(ch) do walkDrawer(c, depth + 1) end
            end
        end
        walkDrawer(g_actionBar, 0)
        if drawer == nil then
            return
        end
        if not drawer:HasClass("active") then
            drawer:FireEvent("press")
        end

        --The menu builds its headings synchronously but needs a frame to lay
        --out; retry locating the matched heading, then pulse it a few times so
        --it is easy to see (finite scheduled chain, no persistent think).
        local pulseAttempts = 0
        local function pulse()
            if mod.unloaded or not g_actionBar.valid then
                return
            end
            local heading = nil
            local function walkHeading(p, depth)
                if p == nil or depth > 25 or heading ~= nil then return end
                local an = nil
                pcall(function() an = p.data and p.data.abilityName or nil end)
                if an == abilityName and p:HasClass("abilityHeading") and not p:HasClass("collapsed") then
                    heading = p
                    return
                end
                local ok, ch = pcall(function() return p.children end)
                if ok and type(ch) == "table" then
                    for _, c in ipairs(ch) do walkHeading(c, depth + 1) end
                end
            end
            walkHeading(g_actionBar, 0)
            if heading ~= nil then
                --Fade the accent in, hold, fade out (both over the rule's
                --transitionTime), then a slight pause before the next - a
                --gentle reminder breathe, not a strobe.
                local remaining = SEARCH_REVEAL_PULSES
                local function cycle()
                    if mod.unloaded or heading == nil or not heading.valid then return end
                    heading:SetClass("searchReveal", true)
                    dmhub.Schedule(SEARCH_REVEAL_FADE + SEARCH_REVEAL_HOLD, function()
                        if mod.unloaded or heading == nil or not heading.valid then return end
                        heading:SetClass("searchReveal", false)
                        remaining = remaining - 1
                        if remaining > 0 then dmhub.Schedule(SEARCH_REVEAL_FADE + SEARCH_REVEAL_GAP, cycle) end
                    end)
                end
                cycle()
                return
            end
            pulseAttempts = pulseAttempts + 1
            if pulseAttempts < 20 then dmhub.Schedule(0.05, pulse) end
        end
        pulse()
    end
    openDrawer()
end
