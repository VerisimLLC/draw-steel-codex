local mod = dmhub.GetModLoading()


--This file implements the main roll prompt dialog that appears when you get a dice roll prompt.

local g_holdingRollOpen = false
dmhub.HoldAmendableRollOpen = function()
    return g_holdingRollOpen
end

RollDialog = {
    OnBeforeRoll = false,
    OnReroll = false,
    OnBeforeTableRoll = false,
    --Fired (no args) when a roll dialog is cancelled, so intercepting mods
    --(e.g. physical dice) can abandon any pending external roll request.
    OnRollCancelled = false,
    --How many roll dialogs (this pop-up and the embedded one) are preparing a roll
    --right now. Kept by each dialog's OnShow/OnHide; read by ClearStrandedPreviewDice.
    shownCount = 0,
}

--Each dialog calls these from its OnShow/OnHide. Clamped at 0 because a hot reload
--resets the count while dialogs that were already open still call NoteHidden.
function RollDialog.NoteShown()
    RollDialog.shownCount = RollDialog.shownCount + 1
end

function RollDialog.NoteHidden()
    RollDialog.shownCount = math.max(0, RollDialog.shownCount - 1)
end

--Call after a roll dialog throws its dice or is cancelled. Once no roll dialog is
--preparing a roll, no transient preview die should remain, so clear any that do.
--They get stranded when two dialogs overlap: a preview die is anchored to the cage
--that was newest when it was placed, but the throw picks the cage that is newest
--then, so it can throw another dialog's die and leave this one behind. A stranded
--die keeps __previewdice true and hides the action bar until restart (MYWPRZ28).
--ClearChatPreviewDice leaves the Dice dock and shop dice alone.
function RollDialog.ClearStrandedPreviewDice()
    dmhub.Schedule(0.05, function()
        if mod.unloaded or RollDialog.shownCount > 0 then
            return
        end
        pcall(function() dmhub.ClearChatPreviewDice() end)
    end)
end

--== Re-roll rules ==========================================================
--
--By default a roll dialog offers a plain "Re-roll" button that can be pressed
--as often as you like. A roll that plays by a stricter rule says so by passing
--a `rerollRule` table in its ShowDialog options; the rule REPLACES that button
--with its own caption, icon and tooltip, and decides when it may be pressed.
--
--A rule is a plain table. Every field is optional:
--
--  text          caption for the button (default "Re-roll").
--  icon          bgimage drawn at the button's left edge (e.g. a cost glyph).
--  iconColor     tint for that glyph; default "white", i.e. its own colours.
--  tooltip       hover text while the re-roll is available.
--  maxRerolls    how many times this roll may be re-rolled (default 1). Once
--                spent the button stays visible but greyed out.
--  spentTooltip  hover text once maxRerolls is reached.
--  CanReroll(state) -> boolean, string
--                any further condition -- e.g. "you can afford it". Returning
--                false greys the button out; the optional second return is the
--                tooltip explaining why.
--  Pay(state) -> boolean
--                charge the cost. Called on press, BEFORE the dice are thrown.
--                Returning false aborts the re-roll and charges nothing.
--  fontSize      caption font size, for a caption longer than "Re-roll".
--  Applies(state) -> boolean
--                whether the rule owns the button right now. While it returns
--                false the button is the plain free Re-roll. Lets a rule depend
--                on the result, e.g. offer itself only on a failed save.
--  Perform(state)
--                do this instead of re-rolling, after Pay succeeds (e.g. turn
--                a failed save into a success and call state.accept()).
--
--`state` is { options = the ShowDialog options, creature = the roller,
--rerollsUsed = how many times this roll has been re-rolled already }.
--The embedded ability roll dialog (Timeline/EmbeddedRollDialog.lua) adds
--total (the result on screen), finished (the dice have landed) and accept()
--(press Accept Result); fontSize, Applies and Perform are honoured only there.
--Both dialogs pass rollInfo (the roll on screen, for UploadProperties) to Pay.
--
--Re-rolls the system forces (a forceReroll modifier) and re-rolls bought some
--other way (the Intel option) bypass the rule's gate and Pay entirely -- they
--are not the player choosing to spend -- but they do count towards maxRerolls,
--because "you must use the new roll" applies however the new roll was got.

--- A re-roll rule, as described above. Every field is optional.
--- @class RollDialogRerollRule
--- @field text? string
--- @field icon? string
--- @field iconColor? string
--- @field tooltip? string
--- @field maxRerolls? number
--- @field spentTooltip? string
--- @field CanReroll? fun(state: table): boolean, string|nil
--- @field Pay? fun(state: table): boolean
--- @field fontSize? number
--- @field Applies? fun(state: table): boolean
--- @field Perform? fun(state: table)

--The rule in force for a roll: the roll's own, else the game system's default
--for a roll of this kind, else nil for the plain unlimited Re-roll.
--- @param options table ShowDialog options
--- @return RollDialogRerollRule|nil
function RollDialog.ResolveRerollRule(options)
    if options == nil then
        return nil
    end

    if options.rerollRule ~= nil then
        return options.rerollRule
    end

    if RollDialog.GetDefaultRerollRule ~= nil then
        return RollDialog.GetDefaultRerollRule(options)
    end

    return nil
end

--Whether a rule's re-roll can be pressed right now, and the tooltip to show.
--- @param rule RollDialogRerollRule|nil
--- @param state table {options, creature, rerollsUsed}
--- @return boolean enabled
--- @return string|nil tooltip
function RollDialog.RerollRuleState(rule, state)
    if rule == nil then
        return true, nil
    end

    if (state.rerollsUsed or 0) >= (rule.maxRerolls or 1) then
        return false, rule.spentTooltip or rule.tooltip
    end

    if rule.CanReroll ~= nil then
        local allowed, why = rule.CanReroll(state)
        if not allowed then
            return false, why or rule.tooltip
        end
    end

    return true, rule.tooltip
end

--Draw Steel's own default: a hero may spend a Hero Token to re-roll a test,
--and must use the new roll. The rule itself lives with the Hero Token API in
--the rules mod and is looked up lazily, at roll time, so this file does not
--depend on that mod having loaded first.
RollDialog.GetDefaultRerollRule = function(options)
    if options == nil or options.type ~= "test_power_roll" then
        return nil
    end

    --Only a hero has Hero Tokens to spend. IsCompanion comes from the
    --Beastheart mod, so check it is there before calling it.
    local c = options.creature
    if c == nil then
        return nil
    end

    local hero = c:IsHero() or (c.IsCompanion ~= nil and c:IsCompanion())
    if not hero then
        return nil
    end

    local resources = rawget(_G, "CharacterResource")
    if resources == nil or resources.HeroTokenTestRerollRule == nil then
        return nil
    end

    return resources.HeroTokenTestRerollRule()
end

local g_activeRoll = nil

--- The dmhub.Roll arguments of the roll on screen, kept for re-rolls.
--- @class DSRollDialogActiveRollArgs: RollDefinition
--- @field guid string
--- @field dicetower nil|boolean
--- @field creature nil|creature
--- @field originalRoll string

--- @type DSRollDialogActiveRollArgs
local g_activeRollArgs = nil

setting {
    id = "privaterolls",
    description = "Default Roll Visibility",
    storage = "preference",
    default = "visible",
    editor = "dropdown",
    section = "Game",

    enum = {
        {
            value = "visible",
            text = "Visible to Everyone",
        },
        {
            value = "dm",
            text = cond(dmhub.isDM, "Visible to Director only", "Visible to you and Director"),
        },
        {
            value = "dicetower",
            text = "Dice Tower (Result visible to Director only)",
        }
    }
}

setting {
    id = "privaterolls:save",
    description = "Save roll visibility preferences",
    storage = "preference",
    default = true,
    editor = "check",
}

local g_rollOptionsDM = {
    {
        id = "visible",
        text = "Visible to Everyone",
    },
    {
        id = "dm",
        text = "Visible to Director only",
    },
    {
        id = "dicetower",
        text = "Dice Tower",
    },
}

local g_rollOptionsPlayer = {
    {
        id = "visible",
        text = "Visible to Everyone",
    },
    {
        id = "dm",
        text = "Visible to you and GM",
    },
    {
        id = "dicetower",
        text = "Dice Tower",
    },
}


local g_boonsLabels = { "Bane x 2", "Bane", "None", "Edge", "Edge x 2" }


function GameHud.CreateRollDialog(self)
    --the creature doing the roll
    --- @type creature?
    local creature = nil

    --creature targeted by the roll.
    --- @type creature?
    local targetCreature = nil

    --- One modifier offered on the roll: the modifier plus its checkbox state.
    --- @class DSRollDialogModifierEntry
    --- @field modifier CharacterModifier
    --- @field context nil|table
    --- @field hint nil|{result: boolean|string, justification: string[]}
    --- @field override nil|boolean
    --- @field failsRequirement nil|boolean

    --- One target row of a multi-target roll.
    --- @class DSRollDialogMultiTarget
    --- @field token CharacterToken
    --- @field originalid nil|string charid of the row a trigger retargeted from.
    --- @field boons number
    --- @field banes number
    --- @field boonsOverride nil|number
    --- @field text string
    --- @field surges nil|number
    --- @field modifiers DSRollDialogModifierEntry[]
    --- @field modifiersUsed nil|CharacterModifier[] the modifiers the roll applied (copied from m_activeModifiers).
    --- @field rollProperties nil|RollProperties
    --- @field triggers table[] free-form trigger records.

    --- @type nil|DSRollDialogMultiTarget[]
    local m_multitargets = nil
    local m_CalculateMultiTargets = nil

    -- True if this row is for creature c, including a row a trigger retargeted
    -- away from c while the dialog is open (the row then carries originalid).
    local function MultiTargetIsFor(target, c)
        if c == nil then
            return false
        end
        if target.token.properties == c then
            return true
        end
        return target.originalid ~= nil and target.originalid == dmhub.LookupTokenId(c)
    end

    local GetCurrentMultiTarget = function()
        if m_multitargets == nil or targetCreature == nil then
            return nil
        end

        for i, target in ipairs(m_multitargets) do
            if MultiTargetIsFor(target, targetCreature) then
                return i
            end
        end

        return nil
    end

    local m_symbols = nil

    -- True if a row other than `row` already targets charid. A strike is never
    -- redirected onto a creature it already hits.
    local function IsOtherStrikeTarget(rows, charid, row)
        for _, other in ipairs(rows or {}) do
            if other ~= row and other.token ~= nil and other.token.charid == charid then
                return true
            end
        end
        return false
    end

    -- Records a trigger-chosen retarget as soon as it arrives, so the next
    -- recalculation rebuilds that row for the new creature (its own flanking,
    -- cover and conditions). A withdrawn retarget swings the row back.
    local function SyncLiveRetargets()
        if m_multitargets == nil or m_symbols == nil or m_symbols.cast == nil then
            return
        end
        for _, target in ipairs(m_multitargets) do
            local hasRedirect = false
            local retargetid = nil
            local casterid = nil
            for _, trigger in ipairs(target.triggers or {}) do
                local powerMod = trigger.modifier:try_get("powerRollModifier")
                if powerMod ~= nil and powerMod:try_get("changeTarget") and powerMod:try_get("changeTargetEffect", "all") == "all" then
                    hasRedirect = true
                    if retargetid == nil and trigger.triggered and type(trigger.retargetid) == "string" and not IsOtherStrikeTarget(m_multitargets, trigger.retargetid, target) then
                        retargetid = trigger.retargetid
                        casterid = trigger.charid
                    end
                end
            end
            if hasRedirect then
                m_symbols.cast:SyncLiveRetarget(target.originalid or target.token.charid, casterid, retargetid)
            end
        end
    end

    --any ongoing roll as a result of this dialog.
    local m_rollInfo = nil

    local rollType = ''
    local rollSubtype = ''
    local rollProperties = nil

    local resultPanel
    local CalculateRollText

    --How see-through the frame sits when nobody has asked otherwise. Kept here
    --so the resting value and the solid override read as one decision.
    local DIALOG_OPACITY = 0.95

    --The framed panel the dialog is drawn on, found rather than held: it is
    --built inline inside resultPanel, and hoisting it out would move a few
    --hundred lines to gain nothing.
    local m_framePanel = nil
    local function FramePanel()
        if m_framePanel ~= nil and m_framePanel.valid then
            return m_framePanel
        end

        m_framePanel = nil
        if resultPanel ~= nil and resultPanel.valid then
            for _, child in ipairs(resultPanel.children or {}) do
                if child.valid and child:HasClass("framedPanel") then
                    m_framePanel = child
                    break
                end
            end
        end

        return m_framePanel
    end

    local rollAllPrompts = nil
    local rollActive = nil
    local beginRoll = nil
    local completeRoll = nil
    local cancelRoll = nil

    local m_shown = 0
    local m_richStatus = nil

    local OnShow = function(richStatus, promptSound)
        print("Dice:: ROLL")
        if promptSound ~= false then
            audio.FireSoundEvent(promptSound or "Notify.Diceroll")
        end

        chat.events:Push()
        chat.events:Listen(resultPanel)
        if m_richStatus ~= nil then
            dmhub.PopUserRichStatus(m_richStatus)
            m_richStatus = nil
        end

        m_richStatus = dmhub.PushUserRichStatus(richStatus)

        m_shown = m_shown + 1
        RollDialog.NoteShown()
    end

    local OnHide = function()
        m_rollInfo = nil
        if m_richStatus ~= nil then
            dmhub.PopUserRichStatus(m_richStatus)
            m_richStatus = nil
        end

        if m_shown > 0 then
            chat.events:Pop()
            m_shown = m_shown - 1
            RollDialog.NoteHidden()
        end
    end

    local RelinquishPanel = function()
        --relinquish the coroutine owning this panel.
        resultPanel:FireEventTree("closedialog")
        m_rollInfo = nil
        resultPanel.data.coroutineOwner = nil
        g_holdingRollOpen = false
    end


    -- Color/font-free structural + state-machine rules only. Routed through
    -- ThemeEngine.MergeStyles so the default theme owns panel/label/button
    -- visuals; these extras carry only this dialog's layout state machine
    -- (minimize/rolling/finished) plus @token semantic icon states.
    local styles = {
        {
            selectors = { 'framedPanel' },
            width = 940,
            height = 700,
            halign = "center",
            valign = "bottom",
            bgcolor = 'white',
        },
        {
            selectors = { "framedPanel", "minimized" },
            width = 300,
            height = 100,
            halign = "center",
            valign = "bottom",
            transitionTime = 0.2,
        },
        {
            selectors = { 'main-panel' },
            width = '100%-32',
            height = '100%-32',
            flow = 'vertical',
            halign = 'center',
            valign = 'center',
        },
        {
            selectors = { 'main-panel', 'minimized' },
            transitionTime = 0.2,
            width = '100%-8',
            height = '100%-8',
        },
        {
            selectors = { 'buttonPanel' },
            width = '100%',
            height = 60,
            flow = 'horizontal',
            valign = 'bottom',
        },
        {
            selectors = { 'title' },
            width = 'auto',
            height = 'auto',
            halign = 'center',
            valign = 'top',
            fontSize = 28,
        },
        {
            selectors = { 'explanation' },
            width = 'auto',
            height = 'auto',
            halign = 'center',
            valign = 'top',
            fontSize = 20,
        },
        {
            selectors = { 'roll-input' },
            width = '90%',
            halign = 'center',
            priority = 20,
            fontSize = 22,
            height = 34,
            valign = 'center',
        },
        {
            selectors = { 'checkbox' },
            height = 24,
            width = 'auto',
        },
        {
            selectors = { 'checkbox-label' },
            fontSize = 18,
        },
        {
            selectors = { 'modifiers-panel' },
            flow = 'vertical',
            height = 'auto',
            width = 'auto',
        },

        {
            selectors = { "reduceWhenMinimized", "minimized" },
            uiscale = 0.4,
            transitionTime = 0.2,
        },

        {
            selectors = { "hideWhenMinimized", "minimized" },
            uiscale = 0,
            transitionTime = 0.2,
        },

        {
            selectors = { "collapsedWhenRolling", "rolling" },
            collapsed = 1,
        },
        {
            selectors = { "collapsedWhenRolling", "finishedRolling" },
            collapsed = 1,
        },

        {
            selectors = { "hiddenWhenRolling", "rolling" },
            hidden = 1,
        },
        {
            selectors = { "hiddenWhenRolling", "finishedRolling" },
            hidden = 1,
        },

        {
            selectors = { "shownWhenFinished", "~finishedRolling" },
            collapsed = 1,
        },
        {
            selectors = { "shownWhenRollingOrFinished", "~finishedRolling", "~rolling" },
            collapsed = 1,
        },

        {
            selectors = { "icon" },
            bgcolor = "white",
            height = 48,
            width = 48,
        },

        {
            selectors = { "icon", "override" },
            bgcolor = "@warning",
            transitionTime = 0.2,
            brightness = 2,
        },
        {
            selectors = { "icon", "override", "inactive" },
            bgcolor = "@disabled",
            transitionTime = 0.2,
        },
        {
            selectors = { "icon", "hover" },
            brightness = 3.0,
            transitionTime = 0.2,
        },
        {
            selectors = {"ai"},
            --hidden = 1,
            y = -10000,
            priority = 1000,
        },
    }

    local title = gui.Label {
        id = "rollDialogTitle",
        classes = { 'title', 'reduceWhenMinimized' },
    }

    local explanation = gui.Label {
        classes = { 'explanation', 'reduceWhenMinimized' },
    }

    local ShowTargetHints

    local rollInput = gui.Input{
        classes = { 'roll-input', 'hideWhenMinimized' },
        selectAllOnFocus = true,
        events = {
            edit = function(element)
                if element:HasClass("rolling") or element:HasClass("finishedRolling") then
                    return
                end
                element:SetClass("manualEdit", true)
                chat.PreviewChat(string.format('/roll %s', element.text))
                ShowTargetHints(element.text)
            end,
            change = function(element)
                if element:HasClass("rolling") or element:HasClass("finishedRolling") then
                    return
                end
                chat.PreviewChat(string.format('/roll %s', element.text))
            end,
        },
    }


    local autoRollCheck = gui.Check {
        text = "Auto-roll",
        value = false,
        valign = "bottom",
    }
    local autoHideCheck = gui.Check {
        text = "Auto-hide",
        value = false,
        valign = "bottom",
    }
    local autoQuickCheck = gui.Check {
        text = "Auto-quick",
        value = false,
        valign = "bottom",
    }

    local rollAllPromptsCheck = gui.Check {
        text = "Roll all prompts",
        value = true,
        valign = "bottom",
    }

    local autoRollId = nil

    local autoRollPanel = gui.Panel {
        valign = "bottom",
        width = "80%",
        height = "auto",
        flow = "vertical",
        autoHideCheck,
        autoQuickCheck,
        autoRollCheck,
    }

    local m_forceDiceTower = false

    local updateRollVisibility
    local hideRollDropdown = gui.Dropdown {
        classes = { "hiddenWhenRolling", "hideWhenMinimized" },
        width = 300,
        height = 32,
        fontSize = 18,
        idChosen = GetRollVisibility(),
        options = cond(dmhub.isDM, g_rollOptionsDM, g_rollOptionsPlayer),
        valign = "bottom",
        prepare = function(element)
            if m_forceDiceTower then
                element.idChosen = "dicetower"
                element:SetClass("hidden", true)
            else
                element.idChosen = GetRollVisibility()
                --no Director to hide a roll for in a directorless game (Encounter of the Week).
                element:SetClass("hidden", not RollPrivacyAllowed())
            end
        end,

        change = function(element)
            updateRollVisibility:FireEvent("prepare")
        end,
    }

    updateRollVisibility = gui.Check {
        classes = { "hiddenWhenRolling", "hideWhenMinimized" },
        text = "Use roll visibility setting for all rolls",
        valign = "bottom",
        value = dmhub.GetSettingValue("privaterolls:save"),
        prepare = function(element)
            if m_forceDiceTower then
                element:SetClass("hidden", true)
            else
                element:SetClass("hidden", (not RollPrivacyAllowed()) or hideRollDropdown.idChosen == GetRollVisibility())
            end
        end,
    }

    --- The ShowDialog options of the roll on screen (only the fields read through m_options).
    --- @class DSRollDialogOptions
    --- @field description nil|string
    --- @field amendable nil|boolean
    --- @field modifiers nil|DSRollDialogModifierEntry[]
    --- @field rollProperties nil|RollProperties
    --- @field targetCreature nil|creature
    --- @field noCancelOnceThrown nil|boolean once the dice are thrown, no close (X) or ESC back to the options.
    --- @field noCancel nil|boolean no Cancel, close (X) or ESC at all: the roll must be made.
    --- @field aiRoll nil|boolean the running Monster AI rolls and accepts this roll itself.

    --- @type DSRollDialogOptions
    local m_options = nil

    -- The re-roll rule in force for the roll on screen (nil = the plain,
    -- unlimited Re-roll button), and how many times that roll has been
    -- re-rolled so far. Both are reset by ShowDialog. See the "Re-roll rules"
    -- block at the top of this file for what a rule is.
    --- @type RollDialogRerollRule|nil
    local m_rerollRule = nil
    local m_rerollsUsed = 0

    --a selectors which allows alternate roll options to be selected, e.g. choosing between an Athletics and Acrobatics check.
    local alternateRollsBar


    --targets we record damage or other things about.
    local targetHints = nil

    ShowTargetHints = function(rollText)
        for i, hint in ipairs(targetHints or {}) do
            local str = rollText

            if hint.half then
                str = str .. " HALF"
            end

            _G.creature.UploadExpectedCreatureDamage(hint.charid, resultPanel.data.rollid, str)
        end
    end

    local RemoveTargetHints = function()
        for _, hint in ipairs(targetHints or {}) do
            _G.creature.UploadExpectedCreatureDamage(hint.charid, resultPanel.data.rollid, nil)
        end
    end

    local rollDisabledLabel
    local rollDiceButton
    local cancelButton
    local closeButton
    local proceedAfterRollButton
    local rollAgainButton

    local modifierChecks = {}
    local modifierDropdowns = {}

    local m_boons = 0

    local boonBar
    local surgesBar

    --Surges only buy extra damage, so the surge controls are shown only when the
    --power table deals damage. Recomputed by CalculateRollText each pass.
    local m_surgeDamageAllowed = false

    local m_activeModifiers = {}

    local m_customContainer
    local m_tableContainer


    local GetEnabledModifiers = function()
        local enabledModifiers = {}
        for i, mod in ipairs(m_options.modifiers or {}) do
            if mod.modifier then
                ---@type boolean|string a hint may carry a string result; only truthiness matters
                local ischecked = false
                local force = mod.modifier:try_get("force", false)
                if mod.override ~= nil then
                    ischecked = mod.override
                elseif force then
                    ischecked = true
                elseif mod.hint ~= nil then
                    ischecked = mod.hint.result
                end

                if ischecked and (not mod.failsRequirement) then
                    enabledModifiers[#enabledModifiers + 1] = mod
                end
            end
        end

        table.sort(enabledModifiers, function(a, b)
            return a.modifier:ApplyToRollLateness(a) < b.modifier:ApplyToRollLateness(b)
        end)

        return enabledModifiers
    end


    --this is the current 'base roll' that is being calculated based on.
    local baseRoll = '1d6'
    --requirementPass: set only by the rebuild below, so the text is rebuilt at most once.
    CalculateRollText = function(calculationOptions, requirementPass)
        m_activeModifiers = {}

        local rollDisallowed = nil

        local roll = baseRoll

        local enabledModifiers = GetEnabledModifiers()

        if GameSystem.UseBoons then
            roll = GameSystem.ApplyBoons(roll, m_boons)
        end

        if creature then
            local syms = {
                target = GenerateSymbols(targetCreature)
            }

            if m_symbols ~= nil then
                for k, v in pairs(m_symbols) do
                    syms[k] = v
                end
            end
            roll = dmhub.NormalizeRoll(roll, creature:LookupSymbol(syms), "Calculate roll")
        end

        local afterCritMods = {}

        if creature then
            for i, mod in ipairs(enabledModifiers) do
                --call this generic function which might be modified by mods.
                roll = mod.modifier:ApplyToRoll(mod.context, creature, targetCreature, rollType, roll)

                if rollType == 'damage' then
                    if mod.modFromTarget then
                        roll = mod.modifier:ModifyDamageAgainstUs(mod.context, targetCreature, creature, roll)
                    elseif mod.modifier:CriticalHitsOnly() then
                        afterCritMods[#afterCritMods + 1] = mod
                    else
                        roll = mod.modifier:ModifyDamageRoll(mod, creature, targetCreature, roll)
                    end
                end

                m_activeModifiers[#m_activeModifiers + 1] = mod.modifier
            end

            for i, dropdown in ipairs(modifierDropdowns) do
                for j, option in ipairs(dropdown.data.mod.modifierOptions) do
                    if option.id == dropdown.idChosen and option.mod ~= nil then
                        if rollType == 'damage' then
                            roll = option.mod:ModifyDamageRoll(option, creature, targetCreature, roll)
                        end

                        m_activeModifiers[#m_activeModifiers + 1] = option.mod

                        if option.disableRoll then
                            rollDisallowed = option.disableRoll
                        end
                    end
                end
            end
        end

        if rollDisallowed ~= nil then
            rollDisabledLabel:SetClass("collapseAnim", false)
            rollDisabledLabel.text = rollDisallowed
        else
            rollDisabledLabel:SetClass("collapseAnim", true)
        end

        rollDiceButton:SetClass("hidden", rollDisallowed ~= nil)

        local rollInfo = dmhub.ParseRoll(roll, creature)

        local newText = dmhub.RollToString(rollInfo)

        if #afterCritMods > 0 then
            for i, mod in ipairs(afterCritMods) do
                newText = mod.modifier:ModifyDamageRoll(mod, creature, targetCreature, newText)
            end

            rollInfo = dmhub.ParseRoll(newText, creature)
            newText = dmhub.RollToString(rollInfo)
        end

        if GameSystem.CombineNegativesForRolls then
            newText = dmhub.NormalizeRoll(newText, nil, nil, { "NormalizeNegatives" })
        end

        if newText ~= rollInput.text then
            rollInput.text = newText
        else
            rollInput:FireEvent('change')
        end

        if rollProperties ~= nil then
            --The "surges" requirement reads the roll's target rows, which are rebuilt only at
            --the end of a full target pass. Copy the live surge counts in first, or a surge
            --click (or the surge reset) is judged on the old count.
            if m_multitargets ~= nil then
                RollUtils.SyncMultitargetSurges(rollProperties, m_multitargets)
            end

            -- Check for roll requirements and update modifiers that fail
            resultPanel:FireEventTree("prepareBeforeRollProperties", rollInfo, enabledModifiers, rollProperties)

            --The check may have turned a modifier on or off after the text and the active
            --list above were built (a surge now meets "surges deal fire damage"). Build them
            --again, once only, so modifiers that switch each other on and off cannot loop.
            if not requirementPass and CharacterModifier.RollRequirementChangedModifiers(enabledModifiers, GetEnabledModifiers()) then
                --Modifiers that remove the edge or bane they need go back on first, so the rebuild keeps their effect.
                CharacterModifier.KeepSelfJudgingModifiersOn(enabledModifiers)
                return CalculateRollText(calculationOptions, true)
            end

            resultPanel:FireEventTree('prepare', m_options)

            enabledModifiers = GetEnabledModifiers()

            rollProperties:ResetMods()

            for i, mod in ipairs(enabledModifiers) do
                mod.modifier:ModifyRollProperties(mod.context, creature, rollProperties, targetCreature)
            end
        end

        ShowTargetHints(newText)

        calculationOptions = calculationOptions or {}

        --Decide before textCalculated so the surge icons see it before they add
        --surge damage. HasDamage reads the tiers after modifiers but before surges.
        m_surgeDamageAllowed = rollProperties ~= nil and rollProperties.typeName == "RollPropertiesPowerTable" and
            rollProperties:try_get("tiers") ~= nil and rollProperties:HasDamage()
        if not m_surgeDamageAllowed then
            --Drop any surges spent on this target so they are neither applied nor consumed.
            calculationOptions.surges = nil
            local currentTarget = GetCurrentMultiTarget()
            if currentTarget ~= nil and m_multitargets ~= nil then
                local row = m_multitargets[currentTarget] --[[@as table]]
                row.surges = 0
            end
        end

        calculationOptions.rollInfo = dmhub.ParseRoll(newText, creature)
        resultPanel:FireEventTree("textCalculated", calculationOptions)


        if rollProperties ~= nil then
            if not m_customContainer:HasClass("collapsed") then
                m_customContainer:FireEventTree("refreshMods")
            end

            if not m_tableContainer:HasClass("collapsed") then
                m_tableContainer:FireEventTree("refreshMods")
            end
        end

        return roll
    end

    local DuplicateTriggerToMultiTargets

    local RecalculateMultiTargets

    local rollInputContainer = gui.Panel {
        flow = "horizontal",
        width = '80%',
        halign = 'center',
        height = 34,
        valign = 'center',
        rollInput,
    }

    local CreateTriggerPanel = function(info)
        --Trigger tiles are only built for multi-target rolls, and every caller
        --of a multi-target roll passes the roller as options.creature.
        ---@cast creature -nil
        local m_info = info
        local token = dmhub.GetTokenById(info.charid)
        local triggerPanel
        local tokenPanel = gui.CreateTokenImage(token, {
            width = 48,
            height = 48,
            halign = "center",
            valign = "top",
        })

        --Call after a click changes this row. A triggered action offered against
        --several targets can only be active on one of them, and its shared prompt
        --record has to hear about the new pick.
        local AfterRowChanged = function()
            DuplicateTriggerToMultiTargets(m_info)
            ActiveTrigger.ClearOtherSharedPowerRollRows(m_multitargets, m_info)
            RecalculateMultiTargets()
            if CharacterModifier.PowerRollTriggerChoosesTarget(m_info.modifier) then
                resultPanel:FireEventTree("dispatchTriggerUpdates")
            end
        end

        local label = gui.Label {
            fontSize = 14,
            bold = true,
            width = "auto",
            height = "auto",
            halign = "center",
        }

        local augmentationOptions = {}
        for i = 1, 3 do
            local index = i
            augmentationOptions[#augmentationOptions + 1] = gui.Label {
                classes = { "enumSliderOption" },
                width = 60,
                height = 16,
                minFontSize = 6,
                bgimage = true,
                swallowPress = true,
                press = function(element)
                    if element:FindParentWithClass("selftrigger") then
                        --it's our creature so can click directly.
                        m_info.triggered = true
                        m_info.augmentations = m_info.augmentations or {}
                        m_info.augmentations[index] = not m_info.augmentations[index]
                        AfterRowChanged()
                    end
                end,
                rightClick = function(element)
                    if m_info.modifier.powerRollModifier:try_get("changeTarget") then
                        return
                    end
                    local tok = dmhub.GetTokenById(info.charid)
                    if tok == nil or not tok.canControl then
                        return
                    end
                    element.popup = gui.ContextMenu {
                        entries = {
                            {
                                text = cond(m_info.augmentations ~= nil and m_info.augmentations[index], "Deactivate", "Activate"),
                                click = function()
                                    element.popup = nil
                                    m_info.triggered = true
                                    m_info.augmentations = m_info.augmentations or {}
                                    m_info.augmentations[index] = not m_info.augmentations[index]
                                    AfterRowChanged()
                                end,
                            }
                        }
                    }
                end,

                hover = function(element)
                    local tok = dmhub.GetTokenById(m_info.charid)
                    if tok == nil then
                        return
                    end

                    local additionalModifiers = tok.properties:GetAdditionalCostModifiersForPowerTableTrigger(m_info
                    .modifier)
                    local modifier = additionalModifiers[index]
                    if modifier == nil then
                        return
                    end

                    local rules = StringInterpolateGoblinScript(modifier:try_get("rulesText", ""), tok.properties)
                    if rules ~= "" then
                        gui.Tooltip(rules)(element)
                    end
                end,
            }
        end

        local augmentationsPanel = gui.Panel {
            classes = { "enumSlider" },
            width = "auto",
            height = "auto",
            halign = "center",
            children = augmentationOptions,
        }

        triggerPanel = gui.Panel {
            classes = { "hideWhenMinimized", "triggerPanel", cond(dmhub.LookupTokenId(creature) == info.charid, "selftrigger", "othertrigger") },
            width = 160,
            height = 90,
            bgimage = true,
            flow = "vertical",

            hover = function(element)
                local tok = dmhub.GetTokenById(m_info.charid)
                if tok ~= nil then
                    local rules = StringInterpolateGoblinScript(m_info.modifier:try_get("rules", ""), tok.properties)
                    if rules ~= "" then
                        gui.Tooltip(rules)(element)
                    end
                end
            end,
            refreshTriggerInfo = function(element, info)
                m_info = info

                element:SetClass("afterroll", info.modifier:try_get("forceReroll", false))

                local tok = dmhub.GetTokenById(info.charid)
                if tok ~= nil then
                    tokenPanel:FireEventTree("token", tok)

                    local augmentations = info.augmentations or {}
                    local additionalModifiers = tok.properties:GetAdditionalCostModifiersForPowerTableTrigger(info
                    .modifier)
                    for i = 1, #augmentationOptions do
                        local panel = augmentationOptions[i]
                        local modifier = additionalModifiers[i]
                        panel:SetClass("collapsed", modifier == nil)
                        if modifier ~= nil then
                            local costType = modifier:try_get("resourceCostType")
                            local amount = ExecuteGoblinScript(modifier:try_get("resourceCostAmount", 1),
                                creature:LookupSymbol {}, 0)
                            local available, resourceName
                            if costType == "cost" then
                                available = tok.properties:GetHeroicOrMaliceResourcesAvailableToSpend()
                                resourceName = tok.properties:GetHeroicResourceName()
                            elseif costType == "epic" then
                                available = tok.properties:GetEpicResources()
                                resourceName = tok.properties:GetEpicResourceName()
                            end
                            if (costType ~= "cost" and costType ~= "epic") or amount > (available or 0) then
                                panel:SetClass("collapsed", true)
                            else
                                panel.text = string.format("%d %s", amount, resourceName)
                                panel:SetClass("selected", augmentations[i])
                            end
                        end
                    end
                end

                element.selfStyle.halign = cond(info.hostile, "right", "left")

                element:SetClass("triggered", info.triggered)

                local triggerName = info.modifier.name
                if PowerRollSpoilers.HasSpoiler(triggerName) then
                    local revealed = PowerRollSpoilers.IsRevealed(PowerRollSpoilers.Key(triggerName),
                        PowerRollSpoilers.DefaultRevealed(triggerName))
                    triggerName = PowerRollSpoilers.Format(triggerName, revealed)
                end
                label.text = triggerName
            end,
            --- @param element Panel
            ping = function(element, count)
                if count > 1 then
                    element:SetClass("ping", true)
                    element:SetClass("pong", not element:HasClass("pong"))

                    element:ScheduleEvent("ping", 0.25, count - 1)
                else
                    element:SetClass("ping", false)
                    element:SetClass("pong", false)
                end
            end,
            press = function(element)
                if m_info.modifier:try_get("forceReroll") and (not g_holdingRollOpen) then
                    return
                end
                if m_info.notakeback then
                    --this is a once-only trigger
                    return
                end
                if element:HasClass("selftrigger") then
                    --it's this creature's trigger so it can click directly.
                    m_info.triggered = not m_info.triggered
                    m_info.augmentations = {}
                    AfterRowChanged()
                else
                    local text = "Pinging trigger controller."
                    local token = info.charid and dmhub.GetTokenById(info.charid)
                    if token and token.valid then
                        local player = token.playerNameOrNil
                        if player ~= nil then
                            text = string.format("Pinging %s to ask them to use the trigger.", player)
                        end
                    end

                    if dmhub.isDM then
                        text = text .. "\nRight-click to activate the trigger directly."
                    end

                    gui.Tooltip(text)(element)

                    m_info.ping = dmhub.GenerateGuid()
                    resultPanel:FireEventTree("dispatchTriggerUpdates")
                    element:FireEvent("ping", 12)
                end
            end,
            rightClick = function(element)
                if m_info.notakeback then
                    --this is a once-only trigger
                    return
                end

                if m_info.modifier:try_get("forceReroll") and (not element:HasClass("finishedRolling")) then
                    return
                end

                if m_info.modifier.powerRollModifier:try_get("changeTarget") then
                    return
                end

                local tok = dmhub.GetTokenById(info.charid)
                if tok == nil or not tok.canControl then
                    return
                end
                element.popup = gui.ContextMenu {
                    entries = {
                        {
                            text = cond(m_info.triggered, "Deactivate", "Activate"),
                            click = function()
                                element.popup = nil
                                m_info.triggered = not m_info.triggered
                                m_info.augmentations = {}
                                AfterRowChanged()
                            end,
                        }
                    }
                }
            end,
            tokenPanel,
            label,
            augmentationsPanel,
        }

        return triggerPanel
    end

    local m_openedTriggers = nil

    -- Component-specific trigger-card cascade. `triggerPanel` and its state
    -- selectors are not generic theme vocabulary, so this is intentionally a
    -- MergeStyles extra (routed so the @tokens resolve and the default theme
    -- still applies underneath -- without it the cards do not render).
    local triggerStyles = {
        {
            selectors = { "label" },
            color = "@fg",
        },
        {
            selectors = { "label", "parent:triggered" },
            color = "@bg",
        },
        {
            selectors = { "triggerPanel" },
            bgcolor = "clear",
        },
        {
            selectors = { "triggerPanel", "selftrigger" },
            border = 1,
            borderColor = "@border",
        },
        {
            selectors = { "triggerPanel", "selftrigger", "~triggered", "hover", "rolling" },
            bgcolor = "@fg",
            brightness = 0.7,
        },
        {
            selectors = { "triggerPanel", "selftrigger", "~triggered", "hover", "~afterroll" },
            bgcolor = "@fg",
            brightness = 0.7,
        },
        {
            selectors = { "triggerPanel", "triggered" },
            bgcolor = "@fg",
        },
        {
            selectors = { "triggerPanel", "hover" },
            border = 1,
            borderColor = "@fgStrong",
        },
        {
            selectors = { "triggerPanel", "ping" },
            border = 2,
            borderColor = "@accent",
        },
        {
            selectors = { "triggerPanel", "ping", "pong" },
            borderColor = "@accentHover",
        },
    }

    local triggersContainer = gui.Panel {
        width = "100%",
        height = "auto",
        maxHeight = 96,
        wrap = true,
        flow = "horizontal",
        vscroll = true,

        styles = ThemeEngine.MergeStyles(triggerStyles),

        prepare = function(element, options)
            element:SetClass("collapsed", true)
        end,
        recalculatedMultiTargets = function(element, multitargets)
            if multitargets == nil then
                element:SetClass("collapsed", true)
                return
            end

            local maintarget = multitargets[GetCurrentMultiTarget()]
            if maintarget == nil or #maintarget.triggers == 0 then
                element:SetClass("collapsed", false)
                return
            end

            element:SetClass("collapsed", false)
            local children = element.children
            for i, trigger in ipairs(maintarget.triggers) do
                local panel = children[i] or CreateTriggerPanel(trigger)
                panel:FireEvent("refreshTriggerInfo", trigger)
                children[i] = panel
            end

            local visibleCount = 0
            for i = 1, #children do
                local hidden = i > #maintarget.triggers
                if not hidden and maintarget.triggers[i] and maintarget.triggers[i].failsRequirement then
                    hidden = true
                end
                children[i]:SetClass("collapsed", hidden)
                if not hidden then
                    visibleCount = visibleCount + 1
                end
                children[i]:FireEvent("cleartrigger")
            end

            element.children = children
        end,

        monitorGameEvent = "charactersUpdated",

        thinkTime = 0.5,
        think = function(element)
            if (not element:HasClass("rolling") and (not element:HasClass("finishedRolling"))) then
                element:FireEvent("cleartriggers")
                return
            end

            if m_multitargets == nil or creature == nil then
                element:FireEvent("cleartriggers")
                return
            end

            local casterToken = dmhub.LookupToken(creature)
            if casterToken == nil then
                element:FireEvent("cleartriggers")
                return
            end

            --The rows behind each shared prompt (a triggered action offered once
            --for several targets), rebuilt every tick from the rows that pass
            --their roll requirements, so the prompt's candidate list stays current.
            local sharedEntries = {}
            for targetIndex, target in ipairs(m_multitargets) do
                for triggerIndex, trigger in ipairs(target.triggers) do
                    if CharacterModifier.PowerRollTriggerChoosesTarget(trigger.modifier) and not trigger.failsRequirement then
                        --Candidates are original targets, so a retarget that swaps a
                        --row to a new creature does not drop the prompt's pick.
                        local targetid = target.originalid or target.token.charid
                        local key = ActiveTrigger.PowerRollRecordKey(trigger, targetid)
                        local entries = sharedEntries[key] or {}
                        sharedEntries[key] = entries
                        entries[#entries + 1] = {
                            targetIndex = targetIndex,
                            triggerIndex = triggerIndex,
                            targetid = targetid,
                        }
                    end
                end
            end

            for targetIndex, target in ipairs(m_multitargets) do
                for triggerIndex, trigger in ipairs(target.triggers) do
                    local targetAll = (trigger.modifier:try_get("multitarget", "one") == "all")
                    local choosesTarget = CharacterModifier.PowerRollTriggerChoosesTarget(trigger.modifier)
                    if m_openedTriggers == nil then
                        m_openedTriggers = {}
                    end

                    -- Keyed by the original target so a row swapped to its redirect
                    -- target keeps talking to the same trigger record.
                    local key = ActiveTrigger.PowerRollRecordKey(trigger, target.originalid or target.token.charid)

                    -- Applied by itself before the roll (an "Apply Automatically"
                    -- redirect): there is nothing to ask its owner.
                    if trigger.autoActivated then
                        goto continueTriggerThink
                    end

                    -- Skip triggers that fail roll requirements. A shared prompt
                    -- only drops out once none of its candidates pass.
                    if trigger.failsRequirement then
                        if m_openedTriggers[key] ~= nil and not (choosesTarget and sharedEntries[key] ~= nil) then
                            local activeTrigger = m_openedTriggers[key]
                            activeTrigger.dismissed = true
                            activeTrigger._tmp_refreshTime = 0
                        end
                        goto continueTriggerThink
                    end

                    if m_openedTriggers[key] == nil then
                        local triggerIndexes
                        local targets = {}
                        if choosesTarget then
                            triggerIndexes = sharedEntries[key]
                            for _, entry in ipairs(triggerIndexes) do
                                targets[#targets + 1] = entry.targetid
                            end
                        else
                            triggerIndexes = {
                                {
                                    targetIndex = targetIndex,
                                    triggerIndex = triggerIndex,
                                    targetid = target.originalid or target.token.charid,
                                },
                            }
                            if targetAll then
                                targets = { casterToken.charid }
                            else
                                targets = { target.token.charid }
                            end
                        end

                        local triggered = ActiveTrigger.PowerRollRowTriggered(trigger)

                        local activeTrigger = ActiveTrigger.new {
                            id = dmhub.GenerateGuid(),
                            targets = targets,
                            triggered = triggered,
                            dismissed = trigger.dismissed,
                            powerRollModifier = trigger.modifier,
                            casterid = dmhub.LookupTokenId(creature),
                            originalAbilityRange = trigger.originalAbilityRange,
                            free = trigger.modifier:try_get("type") == "free",
                        }

                        --the trigger's owner pays; a formula cost is evaluated against them.
                        local ownerToken = dmhub.GetTokenById(trigger.charid)
                        local costPayer = ownerToken ~= nil and ownerToken.properties or nil
                        if trigger.modifier.powerRollModifier:try_get("resourceCostType") == "cost" then
                            activeTrigger.heroicResourceCost = trigger.modifier.powerRollModifier:ResolveResourceCostAmount(costPayer)
                        elseif trigger.modifier.powerRollModifier:try_get("resourceCostType") == "epic" then
                            activeTrigger.epicResourceCost = trigger.modifier.powerRollModifier:ResolveResourceCostAmount(costPayer)
                        end

                        activeTrigger._tmp_tokenid = trigger.charid
                        activeTrigger._tmp_refreshTime = 0
                        activeTrigger._tmp_triggerIndexes = triggerIndexes
                        if choosesTarget then
                            activeTrigger.candidateTargets = true
                            activeTrigger.triggered, activeTrigger.chosenTargetId = ActiveTrigger.PowerRollRowsState(activeTrigger, m_multitargets)
                        end
                        trigger.forceupdate = false

                        m_openedTriggers[key] = activeTrigger
                    else
                        local activeTrigger = m_openedTriggers[key]
                        if choosesTarget and ActiveTrigger.SyncPowerRollCandidates(activeTrigger, sharedEntries[key]) then
                            activeTrigger._tmp_refreshTime = 0
                        end

                        if trigger.forceupdate then
                            trigger.forceupdate = false
                            activeTrigger.triggered = trigger.triggered
                            activeTrigger.dismissed = trigger.dismissed
                            trigger._tmp_refreshTime = 0
                        end
                    end
                    ::continueTriggerThink::
                end
            end

            if m_openedTriggers ~= nil then
                element.monitorGame = "/characters"

                --Publish the strike's current targets (redirects included) on each
                --trigger, so a retarget picker can grey out creatures already hit.
                local strikeTargets = {}
                for _, target in ipairs(m_multitargets) do
                    if target.token ~= nil then
                        strikeTargets[#strikeTargets + 1] = target.token.charid
                    end
                end
                local strikeTargetsKey = table.concat(strikeTargets, ",")

                --Activated prompts go out last: accepting a triggered action
                --withdraws the reactor's other triggered-action prompts, and a
                --stale copy of one of those sent afterwards would bring it back.
                local due = {}
                for key, activeTrigger in pairs(m_openedTriggers) do
                    if activeTrigger:try_get("_tmp_strikeTargetsKey") ~= strikeTargetsKey then
                        activeTrigger._tmp_strikeTargetsKey = strikeTargetsKey
                        activeTrigger.strikeTargets = table.shallow_copy(strikeTargets)
                        activeTrigger._tmp_refreshTime = 0
                    end
                    if activeTrigger._tmp_refreshTime == 0 or dmhub.Time() > activeTrigger._tmp_refreshTime + 20 then
                        due[#due + 1] = activeTrigger
                    end
                end
                table.sort(due, function(a, b)
                    return cond(a.triggered, 1, 0) < cond(b.triggered, 1, 0)
                end)

                for _, activeTrigger in ipairs(due) do
                    activeTrigger._tmp_refreshTime = dmhub.Time()
                    local token = dmhub.GetTokenById(activeTrigger._tmp_tokenid)
                    if token ~= nil then
                        token:ModifyProperties {
                            description = "Set Trigger",
                            execute = function()
                                token.properties:DispatchAvailableTrigger(activeTrigger)
                            end,
                        }
                    end
                end
            end
        end,

        --used to see if we've changed the trigger status of any triggers. If we have
        --then dispatch the updates.
        dispatchTriggerUpdates = function(element)
            if m_openedTriggers == nil or m_multitargets == nil then
                return
            end

            local haveUpdates = false

            for key, activeTrigger in pairs(m_openedTriggers) do
                local triggered, chosenTargetId, ping = ActiveTrigger.PowerRollRowsState(activeTrigger, m_multitargets)
                if not activeTrigger.candidateTargets then
                    --only a shared prompt records a pick; the rest have one target.
                    chosenTargetId = activeTrigger.chosenTargetId
                end

                if triggered ~= activeTrigger.triggered or ping ~= activeTrigger.ping or chosenTargetId ~= activeTrigger.chosenTargetId then
                    if triggered and activeTrigger.powerRollModifier and activeTrigger.powerRollModifier:try_get("forceReroll") then
                        --this is a once-only trigger
                        activeTrigger.dismissed = true
                    end

                    activeTrigger.triggered = triggered
                    activeTrigger.ping = ping
                    activeTrigger.chosenTargetId = chosenTargetId
                    activeTrigger._tmp_refreshTime = 0 --this will force it to re-send.
                    haveUpdates = true
                end
            end

            if haveUpdates then
                element:FireEvent("think")
            end
        end,

        charactersUpdated = function(element)
            if m_openedTriggers == nil then
                return
            end

            local needUpdate = false

            for key, trigger in pairs(m_openedTriggers) do
                local token = dmhub.GetTokenById(trigger._tmp_tokenid)
                if token ~= nil then
                    local tokenTriggers = token.properties:GetAvailableTriggers() or {}
                    local tokenTrigger = tokenTriggers[trigger.id]
                    --retargetid and chosenTargetId can change without triggered flipping
                    --(a Devilish Charm redirect, a map pick), and dismissed must sync so our
                    --periodic re-dispatch doesn't revive a prompt the reactor withdrew.
                    if tokenTrigger ~= nil and (tokenTrigger.triggered ~= trigger.triggered or tokenTrigger.retargetid ~= trigger.retargetid or tokenTrigger.resolving ~= trigger.resolving or tokenTrigger.dismissed ~= trigger.dismissed or tokenTrigger.chosenTargetId ~= trigger.chosenTargetId) then
                        trigger.triggered = tokenTrigger.triggered
                        trigger.retargetid = tokenTrigger.retargetid
                        --carry resolving into our copy so the periodic re-dispatch
                        --of this record can't clobber the owner's in-progress flag.
                        trigger.resolving = tokenTrigger.resolving
                        trigger.dismissed = tokenTrigger.dismissed
                        trigger.chosenTargetId = tokenTrigger.chosenTargetId
                        needUpdate = true

                        --update any triggers to match; a shared prompt only
                        --activates the row of the target it was used on.
                        if m_multitargets ~= nil then
                            ActiveTrigger.ApplyPowerRollStateToRows(trigger, m_multitargets, function(target, triggerInfo)
                                DuplicateTriggerToMultiTargets(triggerInfo)
                            end)
                        end
                    end
                end
            end

            if needUpdate then
                SyncLiveRetargets()
                RecalculateMultiTargets()
            end
        end,

        destroy = function(element)
            element:FireEvent("closedialog")
        end,

        closedialog = function(element)
            element:FireEvent("cleartriggers")
        end,

        --- @param element Panel
        cleartriggers = function(element)
            element.monitorGame = nil
            if m_openedTriggers == nil then
                return
            end

            local triggersByToken = {}
            for key, trigger in pairs(m_openedTriggers) do
                local triggerList = triggersByToken[trigger._tmp_tokenid] or {}
                triggersByToken[trigger._tmp_tokenid] = triggerList
                triggerList[#triggerList + 1] = trigger
            end

            m_openedTriggers = nil

            for tokenid, triggerList in pairs(triggersByToken) do
                local token = dmhub.GetTokenById(tokenid)
                if token ~= nil and token.valid then
                    token:ModifyProperties {
                        description = "Clear Triggers",
                        undoable = false,
                        execute = function()
                            for _, trigger in ipairs(triggerList) do
                                token.properties:ClearAvailableTrigger(trigger)
                            end
                        end,
                    }
                end
            end
        end,
    }

    m_customContainer = gui.Panel {
        classes = { "hideWhenMinimized" },
        width = "94%",
        height = "auto",
        halign = "center",
        valign = "bottom",
        flow = "vertical",
    }

    m_tableContainer = gui.Table {
        width = "60%",
        height = "auto",
        halign = "center",
        valign = "bottom",
        flow = "vertical",
    }


    local m_lastCalculationOptions = nil

    local multitokenContainer = gui.Panel {
        styles = {
            {
                selectors = { "tokenContainer" },
                bgimage = "panels/square.png",
                bgcolor = "#00000000",
            },
            {
                selectors = { "tokenContainer", "selected" },
                bgimage = "panels/square.png",
                bgcolor = "#ffffff18",
            },
            {
                selectors = { "tokenContainer", "hover" },
                bgimage = "panels/square.png",
                bgcolor = "#ffffff22",
            },
            {
                selectors = { "icon" },
                bgimage = "game-icons/surge.png",
                width = 16,
                height = 16,
                bgcolor = "#ffffff66",
            },
            {
                selectors = { "icon", "activated" },
                bgcolor = "white",
            },
        },
        width = "auto",
        height = "auto",
        maxWidth = 400,
        halign = "center",
        valign = "top",
        flow = "horizontal",
        wrap = true,
        prepare = function(element, options)
            if m_multitargets == nil or #m_multitargets <= 1 then
                element:SetClass("collapsed", true)
                return
            end

            element:SetClass("collapsed", false)

            local children = {}

            for i, target in ipairs(m_multitargets) do
                local nameLabel = gui.Label {
                    classes = { "bold" },
                    fontSize = 12,
                    minFontSize = 8,
                    width = "95%",
                    height = "auto",
                    maxHeight = 30,
                    halign = "center",
                    textOverflow = "truncate",
                    --a map object shows the Name set in its object editor ("Shelf 2"), not its artwork's name.
                    --_G.creature is the creature type: the local `creature` here is the roller.
                    text = _G.creature.TokenDisplayName(target.token),
                    textAlignment = "center",
                }
                local boonLabel = gui.Label {
                    classes = { cond(target.text ~= nil, "accent") },
                    fontSize = 10,
                    width = "95%",
                    height = "auto",
                    halign = "center",
                    valign = "top",
                    textAlignment = "center",
                    characterLimit = 28,

                    hover = function(element)
                        if target.text ~= nil then
                            gui.Tooltip(target.text)(element)
                        end
                    end,

                    recalculatedMultiTargets = function(element, multitargets)
                        if multitargets == nil then
                            return
                        end

                        local maintarget = multitargets[GetCurrentMultiTarget()]
                        local multitarget = multitargets[i]

                        if maintarget == nil or multitarget == nil then
                            return
                        end


                        if maintarget == multitarget then
                            element.text = ""
                            return
                        end

                        local maintargetModifiers = {}
                        local multitargetModifiers = {}

                        for _, mod in ipairs(maintarget.modifiers) do
                            if mod.modifier ~= nil then
                                local ischecked = false
                                local force = mod.modifier:try_get("force", false)
                                if mod.override ~= nil then
                                    ischecked = mod.override
                                elseif force then
                                    ischecked = true
                                elseif mod.hint ~= nil then
                                    ischecked = mod.hint.result
                                end

                                if ischecked then
                                    maintargetModifiers[mod.modifier.name] = true
                                end
                            end
                        end

                        for _, mod in ipairs(multitarget.modifiers) do
                            if mod.modifier ~= nil then
                                local ischecked = false
                                local force = mod.modifier:try_get("force", false)
                                if mod.override ~= nil then
                                    ischecked = mod.override
                                elseif force then
                                    ischecked = true
                                elseif mod.hint ~= nil then
                                    ischecked = mod.hint.result
                                end

                                if ischecked then
                                    multitargetModifiers[mod.modifier.name] = true
                                end
                            end
                        end

                        local text = ""

                        for k, _ in pairs(maintargetModifiers) do
                            if multitargetModifiers[k] == nil then
                                text = text .. " <s><color=#BBBBBB>" .. k .. "</color></s>"
                            end
                        end

                        for k, _ in pairs(multitargetModifiers) do
                            if maintargetModifiers[k] == nil then
                                text = text .. " <b>" .. k .. "</b>"
                            end
                        end

                        element.text = text
                    end,
                }

                local surges = {}
                for surgeNum = ((creature ~= nil) and creature:GetMaxSurgeCount() or 3), 1, -1 do
                    surges[#surges + 1] = gui.Panel {
                        classes = { "icon", "hideWhenMinimized" },
                        textCalculated = function(element, calculationOptions)
                            if m_multitargets == nil or m_multitargets[i] == nil then
                                return
                            end
                            element:SetClass("activated", (m_multitargets[i].surges or 0) >= surgeNum)

                            --Every caller of a multi-target roll passes the roller as options.creature.
                            ---@cast creature -nil
                            local surgesAvailable = creature:GetAvailableSurges()
                            for i = 1, #m_multitargets do
                                surgesAvailable = surgesAvailable - (m_multitargets[i].surges or 0)
                            end

                            if rollProperties ~= nil then
                                surgesAvailable = surgesAvailable + rollProperties:try_get("surges", 0)
                            end

                            element:SetClass("hidden", (not m_surgeDamageAllowed) or (surgeNum - (m_multitargets[i].surges or 0)) > surgesAvailable)
                        end,
                        press = function(element)
                            if m_multitargets[i].surges == surgeNum then
                                m_multitargets[i].surges = surgeNum - 1
                            else
                                m_multitargets[i].surges = surgeNum
                            end
                            RecalculateMultiTargets()
                        end,
                    }
                end

                local tokenPanel = gui.Panel {
                    classes = { "tokenContainer", "hideWhenMinimized", cond(targetCreature == target.token.properties, "selected") },
                    width = 80,
                    height = 80,
                    flow = "vertical",
                    halign = "center",

                    press = function(element)
                        for i, child in ipairs(element.parent.children) do
                            child:SetClass("selected", child == element)
                        end
                        targetCreature = target.token.properties
                        m_options.targetCreature = targetCreature
                        m_options.modifiers = m_multitargets[i].modifiers

                        local calculationOptions = m_lastCalculationOptions or {}
                        calculationOptions.surges = target.surges or 0

                        resultPanel:FireEventTree('prepare', m_options)
                        CalculateRollText(calculationOptions)

                        RecalculateMultiTargets()
                    end,

                    gui.Panel {
                        flow = "horizontal",
                        width = "100%",
                        height = 48,
                        gui.CreateTokenImage(target.token, {
                            halign = "center",
                            valign = "top",
                            width = 48,
                            height = 48,
                            bgcolor = "white",
                        }),

                        gui.Panel {

                            floating = true,
                            halign = "right",
                            flow = "vertical",
                            height = "100%",
                            width = 16,
                            children = surges,
                        }
                    },

                    nameLabel,
                    boonLabel,
                }

                children[#children + 1] = tokenPanel
            end

            element.children = children
        end,
    }

    alternateRollsBar = gui.Panel {
        styles = Styles.AdvantageBar,
        classes = { "hideWhenMinimized", "advantage-bar" },
        prepare = function(element, options)
            if options.alternateOptions == nil or #options.alternateOptions <= 1 then
                element:SetClass("collapseAnim", true)
                return
            end

            local chooseAlternate = options.chooseAlternate
            local children = {}
            for optionIndex, alternate in ipairs(options.alternateOptions) do
                children[#children + 1] = gui.Label {
                    bgimage = 'panels/square.png',
                    classes = { 'advantage-element', cond(options.alternateChosen == optionIndex, "selected") },
                    text = alternate.text,
                    press = function(element)
                        chooseAlternate(optionIndex)
                    end,
                }
            end

            element.children = children
            element:SetClass("collapseAnim", false)
        end,
    }

    if GameSystem.UseBoons then
        local boonsBanesLabels = {}

        local m_currentBoons = 0

        for i, text in ipairs(g_boonsLabels) do
            boonsBanesLabels[#boonsBanesLabels + 1] = gui.Label {
                classes = { "enumSliderOption" },
                text = text,
                width = "20%",
                press = function(element)
                    local delta = (i - 3) - m_currentBoons
                    m_boons = m_boons + delta
                    local index = GetCurrentMultiTarget()
                    if index ~= nil and m_multitargets ~= nil then
                        m_multitargets[index].boonsOverride = (m_multitargets[index].boonsOverride or 0) + delta
                    end
                    CalculateRollText()
                    RecalculateMultiTargets()
                end,
                textCalculated = function(element, calculationOptions)
                    local rollInfo = (calculationOptions or {}).rollInfo or {}
                    local boons = rollInfo.boons or 0
                    local banes = rollInfo.banes or 0
                    if boons > 0 and banes > 0 then
                        if boons > banes then
                            m_currentBoons = 1
                        elseif boons < banes then
                            m_currentBoons = -1
                        else
                            m_currentBoons = 0
                        end
                    else
                        m_currentBoons = boons - banes
                    end
                    element:SetClass("selected", m_currentBoons == i - 3)
                end,
            }
        end

        boonBar = gui.Panel {
            classes = { "enumSlider", "hideWhenMinimized", "boonbanePanel" },
            halign = "center",
            width = "60%",
            height = 22,
            flow = "horizontal",

            prepare = function(element, options)
                element:SetClass("collapsed", not GameSystem.AllowBoonsForRoll(options))

                local index = GetCurrentMultiTarget()
                if index ~= nil and m_multitargets ~= nil then
                    m_boons = (m_multitargets[index].boonsOverride or 0)
                end
            end,

            children = boonsBanesLabels,
        }

        boonBar:AddChild(gui.Button {
            icon = "panels/hud/anticlockwise-rotation.png",
            floating = true,
            halign = "right",
            x = 20,
            width = 16,
            height = 16,
            textCalculated = function(element, calculationOptions)
                element:SetClass("hidden", m_boons == 0)
            end,
            press = function(element)
                m_boons = 0
                CalculateRollText()
            end,
        })
    end


    local CreateSurgeIcon = function(index)
        return gui.Panel {
            classes = { "icon", "surges" },
            --Surges a modifier grants for this roll only (e.g. Trained Assassin) are lost if
            --unused; say so when hovering one of those icons.
            hover = function(element)
                if rollProperties == nil or element:HasClass("inactive") then
                    return
                end
                local forfeitable = rollProperties:try_get("surges", 0) - rollProperties:try_get("nonwastedSurges", 0)
                if index > forfeitable then
                    return
                end
                local names = {}
                for _, mod in ipairs(GetEnabledModifiers()) do
                    local m = mod.modifier
                    if m ~= nil and m:try_get("surges", "") ~= "" and not m:try_get("surgesCanBeKept", false) then
                        names[#names + 1] = trim(m.name)
                    end
                end
                if #names > 0 then
                    gui.Tooltip(string.format("%s: If not used on this strike, this surge is forfeited", table.concat(names, ", ")))(element)
                end
            end,
            textCalculated = function(element, calculationOptions)
                local surgesAvailable = 0
                if creature ~= nil then
                    surgesAvailable = creature:GetAvailableSurges()
                end

                if rollProperties ~= nil then
                    surgesAvailable = surgesAvailable + rollProperties:try_get("surges", 0)
                end

                if m_multitargets ~= nil and #m_multitargets > 1 then
                    local mainTarget = GetCurrentMultiTarget()
                    for i = 1, #m_multitargets do
                        if i ~= mainTarget and m_multitargets[i].surges ~= nil then
                            surgesAvailable = surgesAvailable - m_multitargets[i].surges
                        end
                    end
                end

                m_lastCalculationOptions = calculationOptions
                calculationOptions = calculationOptions or {}
                element:SetClass("collapsed",
                    rollProperties == nil or rollProperties.typeName ~= "RollPropertiesPowerTable" or creature == nil or
                    (not m_surgeDamageAllowed) or surgesAvailable < index)
                if rollProperties ~= nil and (not element:HasClass("collapsed")) then
                    element:SetClass("override", calculationOptions.surges ~= nil)
                    element:SetClass("inactive",
                        (calculationOptions.surges or rollProperties:try_get("surges", 0)) < index)
                    if (not element:HasClass("inactive")) then
                        --The icon is collapsed above whenever creature is nil.
                        ---@cast creature -nil
                        local mods = GetEnabledModifiers()
                        local newSurgeDamage
                        for _, mod in ipairs(mods) do
                            if mod.modifier ~= nil and mod.modifier:try_get("rollRequirement") == "surges" and mod.modifier:try_get("surgeDamageType") ~= "untyped" then
                                newSurgeDamage = mod.modifier.surgeDamageType
                            end
                        end
                        if newSurgeDamage ~= nil then
                            rollProperties:ModifyDamageWithType(creature:HighestCharacteristic(), newSurgeDamage)
                        else
                            rollProperties:ModifyDamage(creature:HighestCharacteristic())
                        end
                    end
                end
            end,

            press = function(element)
                local surgesOverride = index
                if not element:HasClass("inactive") then
                    surgesOverride = surgesOverride - 1
                end

                local maxSurges = (creature ~= nil) and creature:GetMaxSurgeCount() or 3
                if surgesOverride > maxSurges then
                    surgesOverride = maxSurges
                end

                local options = m_lastCalculationOptions or {}
                options.surges = surgesOverride

                if m_multitargets ~= nil and GetCurrentMultiTarget() <= #m_multitargets then
                    m_multitargets[GetCurrentMultiTarget()].surges = surgesOverride
                end

                -- Re-check requirements with the updated surge count, then
                -- recalculate LAST. Same order as every modifier toggle: the
                -- triggers container collapses itself on 'prepare' and is only
                -- rebuilt by recalculatedMultiTargets, so recalculating first
                -- and preparing after left the trigger cards hidden behind a
                -- still-lit Triggers tab (bug report 4J6R4M7W).
                if rollProperties ~= nil then
                    local rollInfo = dmhub.ParseRoll(rollInput.text, creature)
                    resultPanel:FireEventTree("prepareBeforeRollProperties", rollInfo, GetEnabledModifiers(), rollProperties)
                    resultPanel:FireEventTree('prepare', m_options)
                end
                CalculateRollText(options)
                RecalculateMultiTargets()
            end,
        }
    end

    surgesBar = gui.Panel {
        classes = { "hideWhenMinimized" },
        styles = {
            {
                flow = "horizontal",
            },

            {
                selectors = { "surges" },
                bgimage = "game-icons/surge.png",
            },
            {
                selectors = { "inactive" },
                bgcolor = "#aaaaaa",
                transitionTime = 0.2,
            },

        },
        width = 400,
        height = "auto",
        halign = "center",

        data = {
            isAbilityRoll = false,
        },

        prepare = function(element, options)
            element.data.isAbilityRoll = string.find(options.type or "", "ability_power_roll") ~= nil
            element:SetClass("collapsed", not (element.data.isAbilityRoll and m_surgeDamageAllowed))
        end,

        textCalculated = function(element)
            element:SetClass("collapsed", not (element.data.isAbilityRoll and m_surgeDamageAllowed))
        end,

        gui.Panel {
            halign = "center",
            valign = "center",
            width = "auto",
            height = "auto",
            bgcolor = "black",
            bgimage = true,
            borderColor = "white",
            borderWidth = 1,
            hpad = 8,
            vpad = 4,
            tmargin = 8,
            textCalculated = function(element, calculationOptions)
                local surgesAvailable = 0
                if creature ~= nil then
                    surgesAvailable = creature:GetAvailableSurges()
                end

                if rollProperties ~= nil then
                    surgesAvailable = surgesAvailable + rollProperties:try_get("surges", 0)
                end

                if m_multitargets ~= nil and #m_multitargets > 1 then
                    local mainTarget = GetCurrentMultiTarget()
                    for i = 1, #m_multitargets do
                        if i ~= mainTarget and m_multitargets[i].surges ~= nil then
                            surgesAvailable = surgesAvailable - m_multitargets[i].surges
                        end
                    end
                end
                element:SetClass("hidden", surgesAvailable <= 0)
            end,

            gui.Label{
                bold = true,
                valign = "center",
                color = "white",
                text = "Surges:",
                width = "auto",
                height = "auto",
                fontSize = 24,
            },
            CreateSurgeIcon(1),
            CreateSurgeIcon(2),
            CreateSurgeIcon(3),
            CreateSurgeIcon(4),
            CreateSurgeIcon(5),
            CreateSurgeIcon(6),
            CreateSurgeIcon(7),
            CreateSurgeIcon(8),
            CreateSurgeIcon(9),
            CreateSurgeIcon(10),
            CreateSurgeIcon(11),
            CreateSurgeIcon(12),

            --a button to reset surge overrides. Only visible if we have overrides.
            gui.Panel {
                classes = { "icon" },
                bgimage = "panels/hud/anticlockwise-rotation.png",
                floating = true,
                halign = "right",
                x = 2,
                width = 16,
                height = 16,
                textCalculated = function(element, calculationOptions)
                    element:SetClass("hidden", calculationOptions == nil)
                end,
                press = function(element)
                    if m_multitargets ~= nil and GetCurrentMultiTarget() <= #m_multitargets then
                        m_multitargets[GetCurrentMultiTarget()].surges = 0
                    end

                    CalculateRollText()
                end,
            },
        },
    }

    local modifiersPanel = gui.Panel {
        classes = { "hideWhenMinimized", "modifiers-panel" },
        width = 0, --take up no space so the multi-target panel can be centered.
        events = {

            -- Here we get a pass at deciding any modifications to which modifiers are available
            -- that will modify rollProperties (e.g. damage) after edges and banes have been calculated.
            --- @param element Panel
            --- @param rollInfo ChatMessageDiceRollInfoLua
            prepareBeforeRollProperties = function(element, rollInfo, enabledModifiers, rollProperties)
                for modifierIndex, mod in ipairs(m_options.modifiers or {}) do
                    if mod.modifier ~= nil and mod.modifier:try_get("rollRequirement", "none") ~= "none" then
                        local passes = mod.modifier:CheckRollRequirement(rollInfo, enabledModifiers, rollProperties)

                        mod.failsRequirement = not passes

                        -- Uncheck abilities that fail requirements without triggering change events
                        if not passes and mod.override then
                            mod.override = false
                        end
                    else
                        -- Clear failsRequirement for modifiers without requirements
                        mod.failsRequirement = nil
                    end
                end
            end,

            prepare = function(element, options)
                modifierChecks = {}
                modifierDropdowns = {}
                if creature == nil or options.modifiers == nil then
                    element.children = {}
                    element:SetClass('collapseAnim', true)
                    return
                end

                element:SetClass('collapseAnim', false)

                local addedCritical = false

                local children = {}

                for modifierIndex, mod in ipairs(options.modifiers) do
                    if mod.modifier then
                        -- Skip modifiers that fail requirements
                        if mod.failsRequirement then
                            goto continue
                        end
                        
                        mod.context = mod.context or {}
                        local ischecked = false
                        local force = mod.modifier:try_get("force", false)
                        if mod.override ~= nil then
                            ischecked = mod.override
                        elseif force then
                            ischecked = true
                        elseif mod.hint ~= nil then
                            ischecked = mod.hint.result
                        end

                        local check --gui.Check that will come out of this.

                        local tooltip = mod.modifier:GetSummaryText()
                        if creature ~= nil then
                            --nil only for a nil input, and GetSummaryText returns a string.
                            tooltip = StringInterpolateGoblinScript(tooltip, creature) --[[@as string]]
                        end
                        tooltip = CharacterModifier.AppendSourceText(tooltip, mod.context)
                        for i, justification in ipairs(mod.hint.justification) do
                            tooltip = string.format("%s\n<color=%s>%s", tooltip, cond(ischecked, '#aaffaa', '#ffaaaa'),
                                justification)
                        end

                        --Spoilered modifier names ({#...} markup, see
                        --PowerRollSpoilers in Timeline/EmbeddedRollDialog):
                        --players see a redaction bar until the director
                        --reveals them; the director sees the plain text.
                        local rawName = mod.modifier.name or ""
                        local spoiler = PowerRollSpoilers.HasSpoiler(rawName)
                        local spoilerRevealed = false
                        if spoiler then
                            spoilerRevealed = PowerRollSpoilers.IsRevealed(PowerRollSpoilers.Key(rawName),
                                PowerRollSpoilers.DefaultRevealed(rawName))
                            if dmhub.isDM or spoilerRevealed then
                                tooltip = PowerRollSpoilers.Format(tooltip, spoilerRevealed)
                            else
                                tooltip = PowerRollSpoilers.Format(rawName, false)
                            end
                        end

                        local text = rawName
                        if spoiler then
                            text = PowerRollSpoilers.Format(rawName, spoilerRevealed)
                        end
                        if mod.modFromTarget then
                            text = string.format("Target is %s", text)
                        end

                        local triggeredModifier = mod.modifier:try_get("_tmp_trigger")

                        if triggeredModifier then
                            local token = dmhub.GetTokenById(mod.modifier._tmp_triggerCharid)
                            if token ~= nil then
                                text = string.format("%s (%s)", text, token.name)
                            end
                        else
                            --resource usage gets an availability description.
                            local availability = mod.modifier:DescribeResourceAvailability(creature,
                                mod.context.charges or 1, options.expectedCostOfCurrentCast)
                            if availability then
                                text = string.format("%s (%s)", text, availability)
                            end
                        end

                        local classes = nil

                        if force then
                            classes = { "collapseAnim" }
                        end

                        check = gui.Check {
                            classes = classes,
                            text = text,
                            value = ischecked,
                            data = {
                                mod = mod,
                                modifierIndex = modifierIndex,
                            },
                            events = {
                                change = function(element)
                                    mod.override = element.value

                                    resultPanel:FireEventTree('prepare', m_options)
                                    CalculateRollText()
                                    RecalculateMultiTargets()
                                end,
                                linger = gui.Tooltip {
                                    text = tooltip,
                                    maxWidth = 600,
                                },
                            },
                        }

                        children[#children + 1] = check
                        modifierChecks[#modifierChecks + 1] = check

                        if mod.modifier:try_get("resourceCostType", "none") == "multicost" and ischecked then
                            mod.context.charges = mod.context.charges or 1
                            local panel = gui.Panel {
                                flow = "horizontal",
                                width = 160,
                                height = 18,
                                gui.Label {
                                    text = "Charges:",
                                    fontSize = 16,
                                    width = 70,
                                    height = "auto",
                                    valign = "center",
                                },
                                gui.Input {
                                    text = tostring(mod.context.charges),
                                    characterLimit = 2,
                                    width = 24,
                                    height = 14,
                                    fontSize = 14,
                                    selectAllOnFocus = true,
                                    change = function(element)
                                        local num = tonumber(element.text)
                                        if num == nil then
                                            element.text = tostring(mod.context.charges)
                                            return
                                        end

                                        --At least 1, and no more than the roller can pay for.
                                        num = math.max(1, math.floor(num))
                                        local maxCharges = nil
                                        if creature ~= nil then
                                            maxCharges = mod.modifier:MaxAffordableCharges(creature, options.expectedCostOfCurrentCast)
                                        end
                                        if maxCharges ~= nil and maxCharges >= 1 then
                                            num = math.min(num, maxCharges)
                                        end
                                        element.text = tostring(num)

                                        mod.context.charges = num

                                        resultPanel:FireEventTree('prepare', m_options)
                                        CalculateRollText()
                                        RecalculateMultiTargets()
                                    end,
                                }
                            }

                            children[#children + 1] = panel
                        end
                    elseif mod.check then
                        --this is a checkbox that is passed in that we will pass the results of straight out.

                        local check = gui.Check {
                            text = mod.text,
                            value = mod.value,
                            data = {
                                mod = mod,
                            },
                            events = {
                                change = function(element)
                                    element.data.mod.change(element.value)
                                end,
                                linger = function(element)
                                    if mod.tooltip ~= nil then
                                        gui.Tooltip {
                                            text = element.data.mod.tooltip,
                                            maxWidth = 600,
                                        } (element)
                                    end
                                end,
                            },
                        }

                        children[#children + 1] = check
                    elseif mod.modifierOptions then
                        local dropdown = gui.Dropdown {
                            width = 300,
                            height = 26,
                            valign = "center",
                            fontSize = 18,
                            idChosen = mod.hint.result,
                            options = mod.modifierOptions,
                            data = {
                                mod = mod,
                            },
                            change = function(element)
                                CalculateRollText()
                            end,
                        }

                        local panel = gui.Panel {
                            flow = "horizontal",
                            height = 36,
                            width = "80%",
                            gui.Label {
                                text = mod.text .. ":",
                                classes = "explanation",
                                halign = "left",
                                valign = "center",
                                width = 120,
                            },
                            linger = gui.Tooltip {
                                text = mod.tooltip,
                                maxWidth = 600,
                            },
                            dropdown,
                        }

                        modifierDropdowns[#modifierDropdowns + 1] = dropdown
                        children[#children + 1] = panel
                    end
                    
                    ::continue::
                end

                element.children = children
            end,
        },
    }

    local CancelRollDialog = function()
        --Tell intercepting mods (physical dice etc.) the roll was cancelled
        --so they can abandon any pending external roll request.
        if RollDialog.OnRollCancelled then
            RollDialog.OnRollCancelled()
        end
        RemoveTargetHints()
        if cancelRoll ~= nil then
            if not rollAllPromptsCheck:HasClass("collapseAnim") and rollAllPromptsCheck.value and rollAllPrompts ~= nil then
                rollAllPrompts()
            end
            cancelRoll()
        end
        resultPanel:SetClass('hidden', true)
        chat.PreviewChat('')
        --chat.PreviewChat('') above is meant to clear this dialog's preview dice, but
        --the engine's empty-text path skips clearing while ANY unarmed registered dice
        --cage exists (so plain chat typing can't wipe an embedded dialog's dice) -- and
        --with the Dice dock open one usually does. When it skips, our dice are orphaned:
        --they pin __previewdice=true and the action bar stays hidden for the rest of the
        --session (bug XPWBKEQA). Clear them explicitly, scoped the same way they were
        --seeded so armed try-dice tiles (Dice dock, shop) are never touched. pcall +
        --fallback so an older binary without the scoped method still clears -- the
        --global cancel also wipes dock tiles' resting dice, acceptable only as a
        --fallback. Mirrors EmbeddedRollDialog's CancelRollDialog.
        local cleared = pcall(function() dmhub.ClearChatPreviewDice() end)
        if not cleared then
            dmhub.CancelCurrentRoll()
        end
        OnHide()
        RelinquishPanel()
    end

    --The mechanics of re-rolling, with no gating at all. Split out from the
    --button's press so a re-roll the system forces (a forceReroll modifier)
    --can reach it without meeting a rule's conditions or paying its cost.
    --discretionary is true only when a person chose to re-roll, and is what
    --counts against a rule's maxRerolls.
    local function PerformReroll(discretionary)
        print("REROLL:: DOING REROLL...", g_activeRoll)
        if g_activeRoll == nil then
            return
        end

        if discretionary ~= false then
            m_rerollsUsed = m_rerollsUsed + 1
            if rollAgainButton ~= nil then
                rollAgainButton:FireEvent("refreshRerollRule")
            end
        end

        local function doRerollAmend(rollFormula, extraFields)
            if g_activeRoll == nil then return end
            local guid = dmhub.GenerateGuid()
            local amendArgs = {
                guid = guid,
                roll = tostring(rollFormula),
                amendmentRerolls = true,
                description = g_activeRollArgs.description .. " -- Re-rolled!",
                amendable = g_activeRollArgs.amendable,
                tokenid = g_activeRollArgs.tokenid,
                silent = g_activeRollArgs.silent,
                instant = g_activeRollArgs.instant,
                creature = g_activeRollArgs.creature,
                properties = g_activeRollArgs.properties,
                begin = function(rollInfo)
                    m_rollInfo = rollInfo
                    resultPanel:FireEventTree("beginRoll", rollInfo, guid)
                end,
                -- Reuse the original roll's completion handler so the
                -- amended roll re-fires it with the REROLLED rollInfo:
                -- it updates m_rollInfo and rebinds Accept Result to
                -- commit the reroll's result instead of the original
                -- roll's captured one.
                complete = g_activeRollArgs.complete,
            }
            --extraFields lets an intercepting mod (RollDialog.OnReroll)
            --supply additional roll fields -- e.g. forcedDice/instant/
            --silent when physical dice drive the reroll.
            for k, v in pairs(extraFields or {}) do
                amendArgs[k] = v
            end
            g_activeRoll = g_activeRoll:Amend(amendArgs)
        end

        -- Hook for external mods to intercept re-rolls
        if RollDialog.OnReroll then
            local rerollResult = RollDialog.OnReroll({
                rollArgs = g_activeRollArgs,
                originalRoll = g_activeRollArgs.originalRoll or g_activeRollArgs.roll,
                activeRoll = g_activeRoll,
                setActiveRoll = function(roll) g_activeRoll = roll end,
                amendWithResult = doRerollAmend,
            })
            if rerollResult == "intercept" then return end
        end

        doRerollAmend(g_activeRollArgs.originalRoll or g_activeRollArgs.roll)
    end

    --The cost glyph a rule can put on the Re-roll button (a Hero Token, say).
    --Built once and re-pointed per roll; collapsed for the plain free Re-roll.
    --Deliberately NOT the theme's buttonIcon class: that is for icon-ONLY
    --buttons (it stretches the glyph to fill the button and tints it to @fg,
    --which would flatten a coloured icon like the Hero Token to a silhouette).
    --White = draw the image in its own colours; a rule wanting a monochrome
    --glyph tinted to taste can say so with iconColor.
    local rerollIcon = gui.Panel {
        classes = { "collapsed" },
        bgimage = "panels/square.png",
        bgcolor = "white",
        width = 28,
        height = 28,
        halign = "left",
        valign = "center",
        lmargin = 10,
    }

    rollAgainButton = gui.Button {
        text = "Re-roll",
        classes = { "shownWhenRollingOrFinished", "button" },
        width = 160,
        height = 50,
        --flow none so the glyph sits where its own halign/valign put it
        --(hard left, vertically centred) instead of displacing the caption.
        flow = "none",
        styles = {
            {
                priority = 20,
                halign = "left",
            },
            {
                priority = 20,
                selectors = { "minimized" },
                halign = "center",
            },
        },

        rerollIcon,

        data = {
            --Set by refreshRerollRule; nil for the plain Re-roll, which needs
            --no explaining.
            rerollTooltip = nil,
        },

        linger = function(element)
            local text = element.data.rerollTooltip
            if text ~= nil and text ~= "" then
                gui.Tooltip(text)(element)
            end
        end,

        --Re-dress the button for the rule in force: caption, cost glyph, and
        --whether it can be pressed at all. Fired by ShowDialog, after every
        --re-roll, and on a slow think while a rule is active (the cost may be
        --spent elsewhere -- another player's Hero Token -- while this sits
        --open).
        refreshRerollRule = function(element)
            local rule = m_rerollRule

            element.text = (rule ~= nil and rule.text) or "Re-roll"

            local icon = rule ~= nil and rule.icon or nil
            rerollIcon:SetClass("collapsed", icon == nil)
            if icon ~= nil and rule ~= nil then
                rerollIcon.bgimage = icon
                rerollIcon.selfStyle.bgcolor = rule.iconColor or "white"
            end

            local enabled, tooltip = true, nil
            if rule ~= nil then
                enabled, tooltip = RollDialog.RerollRuleState(rule, {
                    options = m_options,
                    creature = creature,
                    rerollsUsed = m_rerollsUsed,
                })
            end

            element:SetClass("disabled", not enabled)
            element.data.rerollTooltip = tooltip

            element.thinkTime = cond(rule ~= nil, 1, nil)
        end,

        think = function(element)
            element:FireEvent("refreshRerollRule")
        end,

        press = function(element)
            local rule = m_rerollRule
            if rule ~= nil then
                local state = {
                    options = m_options,
                    creature = creature,
                    rerollsUsed = m_rerollsUsed,
                    rollInfo = m_rollInfo,
                }

                --Re-check rather than trust the last refresh: the button is
                --still pressable while greyed out, and the cost may have been
                --spent elsewhere since.
                if not RollDialog.RerollRuleState(rule, state) then
                    element:FireEvent("refreshRerollRule")
                    return
                end

                if rule.Pay ~= nil and rule.Pay(state) == false then
                    element:FireEvent("refreshRerollRule")
                    return
                end
            end

            PerformReroll(true)
        end,
    }

    proceedAfterRollButton = gui.Button {
        text = "Accept Result",
        classes = { "shownWhenRollingOrFinished", "button" },
        width = 200,
        height = 50,

        events = {},

    }

    rollDiceButton = gui.Button {
        text = 'Roll Dice',
        classes = { "collapsedWhenRolling", "button" },
        width = 200,
        height = 50,
        events = {
            press = function(element)
                resultPanel:FireEvent('submit')
            end,
            enter = function(element)
                print("RollDialog:: ENTER")
                element:FireEvent("press")
            end,
        }
    }

    cancelButton = gui.Button {
        text = 'Cancel',
        classes = { "collapsedWhenRolling", "button" },
        escapeActivates = true,
        escapePriority = EscapePriority.EXIT_ROLL_DIALOG,
        width = 200,
        height = 50,
        events = {
            press = function(element)
                --the roll must stand once its dice are thrown (see submit).
                if resultPanel.data.cancelWithdrawn then
                    return
                end
                CancelRollDialog()
            end,
        }
    }

    rollDisabledLabel = gui.Label {
        classes = { 'explanation', "danger", "collapseAnim" },
        valign = "bottom",
    }

    local buttonPanel = gui.Panel {
        styles = {
            {
                selectors = { "button" },
                halign = "right",
                valign = "center",
            },
            {
                selectors = { "button", "minimized" },
                halign = "center",
                transitionTime = 0.2,
                uiscale = 0.4,
            },
        },
        classes = { 'buttonPanel' },
        floating = true,
        valign = "bottom",
        children = {
            rollAgainButton,
            rollDiceButton,
            cancelButton,
            proceedAfterRollButton,
        },
    }

    local mainPanel = gui.Panel {
        classes = { 'main-panel' },
        children = {
            title,
            gui.Divider { classes = { "hideWhenMinimized" }, width = "50%" },
            explanation,
            alternateRollsBar,
            gui.Panel {
                width = "100%",
                height = "auto",
                flow = "horizontal",
                modifiersPanel,

                gui.Panel {
                    width = 430,
                    height = 100,
                    vscroll = true,
                    halign = "center",
                    valign = "bottom",
                    vmargin = 12,

                    multitokenContainer,
                }
            },
            boonBar,
            surgesBar,
            m_tableContainer,
            m_customContainer,
            rollInputContainer,
            triggersContainer,
            autoRollPanel,
            hideRollDropdown,
            updateRollVisibility,
            rollAllPromptsCheck,
            rollDisabledLabel,
            buttonPanel,
        }
    }

    DuplicateTriggerToMultiTargets = function(triggerInfo)
        if m_multitargets == nil or triggerInfo.modifier:try_get("multitarget", "one") ~= "all" then
            return
        end

        triggerInfo.duplicated = true

        for i, target in ipairs(m_multitargets) do
            for j, trigger in ipairs(target.triggers) do
                if trigger ~= triggerInfo and trigger.modifier.guid == triggerInfo.modifier.guid and trigger.charid == triggerInfo.charid then
                    target.triggers[j] = DeepCopy(triggerInfo)
                end
            end
        end


        resultPanel:FireEventTree("dispatchTriggerUpdates")
    end

    RecalculateMultiTargets = function()
        if m_multitargets == nil or rollProperties == nil then
            return
        end

        rollInput:SetClass("manualEdit", false)

        -- Rows keep their order when a retarget swaps one to a new creature, so
        -- the current row's position still finds it if the old creature is gone.
        local previousIndex = GetCurrentMultiTarget()

        if m_CalculateMultiTargets ~= nil then
            m_multitargets = m_CalculateMultiTargets()
        end

        local index = nil
        for i, target in ipairs(m_multitargets) do
            if MultiTargetIsFor(target, targetCreature) then
                index = i
                break
            end
        end

        if index == nil and previousIndex ~= nil and previousIndex <= #m_multitargets then
            index = previousIndex
        end

        if index == nil then
            return
        end

        local needReroll = false


        for i = 1, #m_multitargets do
            index = index + 1
            if index > #m_multitargets then
                index = 1
            end

            targetCreature = m_multitargets[index].token.properties
            m_options.targetCreature = targetCreature
            m_options.modifiers = table.shallow_copy(m_multitargets[index].modifiers)

            local triggers = m_multitargets[index].triggers or {}

            for j, trigger in ipairs(triggers) do
                if trigger.triggered then
                    local powerRollModifier = trigger.modifier.powerRollModifier

                    local triggerer = dmhub.GetTokenById(trigger.charid)

                    local additionalModifiers = (triggerer and triggerer.valid and triggerer.properties:GetAdditionalCostModifiersForPowerTableTrigger(trigger.modifier)) or
                    {}

                    local augmentations = trigger.augmentations or {}
                    for j = #additionalModifiers, 1, -1 do
                        if augmentations[j] then
                            local additionalModifier = DeepCopy(additionalModifiers[j])
                            additionalModifier.baseModifier = powerRollModifier
                            powerRollModifier = additionalModifier
                            break
                        end
                    end

                    if trigger.modifier:try_get("forceReroll") and (not trigger.forcedReroll) then
                        trigger.forcedReroll = true
                        trigger.notakeback = true
                        trigger.forceupdate = true
                        trigger.dismissed = true
                        needReroll = true
                    end

                    --mark this modifier as coming from a trigger.
                    powerRollModifier._tmp_trigger = true
                    powerRollModifier._tmp_triggerCharid = trigger.charid

                    --Install cast symbols on the trigger's powerRollModifier so
                    --formulas like `Caster.Intuition` resolve when the trigger's
                    --modifyRollProperties runs. Without this, GoblinScript fields
                    --that reference the inflicting caster evaluate to 0.
                    powerRollModifier:InstallSymbolsFromContext{
                        caster = creature,
                        target = targetCreature,
                    }

                    trigger.triggerInfo = {
                        hint = { result = true, justification = {} },
                        context = { mod = powerRollModifier },
                        modifier = powerRollModifier,
                    }
                    m_options.modifiers[#m_options.modifiers + 1] = trigger.triggerInfo
                end
            end

            --A trigger whose powerRollModifier sets applyToAllTargets extends to
            --every target of the roll, not just the row it was activated on
            --(e.g. Cannonfall's Buss Buffer: "the damage is halved for the
            --cannonfall and each target also affected by the triggering
            --ability"). Mirror only the modifier application onto this row;
            --cost payment, reroll handling, and triggerInfo bookkeeping stay
            --with the row that owns the trigger.
            for otherIndex, other in ipairs(m_multitargets) do
                if otherIndex ~= index then
                    for _, trigger in ipairs(other.triggers or {}) do
                        if trigger.triggered then
                            local powerRollModifier = trigger.modifier:try_get("powerRollModifier")
                            if powerRollModifier ~= nil and powerRollModifier:try_get("applyToAllTargets", false) then
                                powerRollModifier._tmp_trigger = true
                                powerRollModifier._tmp_triggerCharid = trigger.charid
                                powerRollModifier:InstallSymbolsFromContext{
                                    caster = creature,
                                    target = targetCreature,
                                }
                                m_options.modifiers[#m_options.modifiers + 1] = {
                                    hint = { result = true, justification = {} },
                                    context = { mod = powerRollModifier },
                                    modifier = powerRollModifier,
                                }
                            end
                        end
                    end
                end
            end

            --A triggered modifier can also take others off this row (removeModifiers).
            ActiveTrigger.RemoveModifiersForTriggers(m_options.modifiers)

            resultPanel:FireEventTree('prepare', m_options)
            local roll = CalculateRollText {
                surges = m_multitargets[index].surges or 0,
            }

            local rollInfo = dmhub.ParseRoll(roll, m_multitargets[index].token.properties)

            m_multitargets[index].modifiersUsed = DeepCopy(m_activeModifiers)
            m_multitargets[index].rollProperties = DeepCopy(rollProperties)
            m_multitargets[index].rollProperties.multitargets = nil
            m_multitargets[index].boons = (rollInfo.boons or 0)
            m_multitargets[index].banes = (rollInfo.banes or 0)

            -- Check roll requirements for triggers so they hide/show dynamically.
            -- If a trigger is already activated, skip the check -- its own effect
            -- may change the roll state (e.g. turning a bane into an edge) which
            -- would otherwise invalidate the requirement it already satisfied.
            local enabledMods = GetEnabledModifiers()
            for _, trigger in ipairs(m_multitargets[index].triggers) do
                local powerMod = trigger.modifier.powerRollModifier
                if powerMod ~= nil and powerMod:try_get("rollRequirement", "none") ~= "none" then
                    if trigger.triggered then
                        trigger.failsRequirement = nil
                    else
                        local passes = powerMod:CheckRollRequirement(rollInfo, enabledMods, rollProperties)
                        trigger.failsRequirement = not passes
                    end
                else
                    trigger.failsRequirement = nil
                end
            end
        end

        --make sure the rollProperties have the correct multitargets.
        rollProperties.multitargets = {}
        for _, target in ipairs(m_multitargets) do
            local t = DeepCopy(target)
            t.tokenid = target.token.charid
            t.token = nil
            rollProperties.multitargets[#rollProperties.multitargets + 1] = t
        end

        --the 'index' refers to the 'main'/selected target which everything else is normalized against.
        --a multitarget's "boons" is relative to the boons for the roll.
        local normalizedBoons = m_multitargets[index].boons
        local normalizedBanes = m_multitargets[index].banes
        if m_rollInfo ~= nil then
            --if the roll has already started then the roll defines the normalized boons.
            normalizedBoons = (m_rollInfo.boons or 0)
            normalizedBanes = (m_rollInfo.banes or 0)
        end
        for i = 1, #m_multitargets do
            m_multitargets[i].boons = m_multitargets[i].boons - normalizedBoons
            m_multitargets[i].banes = m_multitargets[i].banes - normalizedBanes
            rollProperties.multitargets[i].boons = m_multitargets[i].boons
            rollProperties.multitargets[i].banes = m_multitargets[i].banes
        end

        resultPanel:FireEventTree("recalculatedMultiTargets", m_multitargets, rollProperties)

        if needReroll then
            --The system is forcing this one (a forceReroll modifier), so it
            --goes straight to the mechanics: no rule gate, nothing to pay, and
            --it does not eat the roller's own one re-roll.
            PerformReroll(false)
            return true
        end
    end

    local delayRoll = 0
    local rollIsSilent = false

    local showDialogDuringRoll = false

    resultPanel = gui.Panel {
        classes = { 'hidden' },
        width = 940,
        height = 700,
        halign = "center",
        valign = "center",

        styles = ThemeEngine.MergeStyles(styles),

        gui.Panel {
            classes = { "framedPanel" },
            cornerRadius = 0,
            opacity = DIALOG_OPACITY,
            blurBackground = true,
            gui.Panel {
                halign = "right",
                valign = "top",
                width = "auto",
                height = "auto",
                flow = "horizontal",
                gui.Button {
                    icon = "game-icons/square.png",
                    width = 24,
                    height = 24,
                    valign = "center",
                    press = function(element)
                        resultPanel:SetClassTree("minimized", not resultPanel:HasClass("minimized"))
                    end,
                },
                gui.Button {
                    classes = { "closeButton" },
                    escapeActivates = true,
                    escapePriority = EscapePriority.EXIT_ROLL_DIALOG,
                    create = function(element)
                        closeButton = element
                    end,
                    press = function(element)
                        cancelButton:FireEventTree("press")
                    end,
                },
            },
            mainPanel,
        },

        data = {

            rollid = nil,

            coroutineOwner = nil,

            ShowDialog = function(options)
                if not resultPanel.valid then
                    return
                end

                --The frame is see-through by default, which is unreadable over
                --a busy map. A caller that needs to be read rather than
                --admired asks for a solid one; everyone else is untouched.
                --The blur is what actually shows the map through, so turning
                --the opacity up on its own would not be enough.
                --Turning off "Transparent UI" in settings also makes it solid.
                local frame = FramePanel()
                if frame ~= nil then
                    local solid = options.solidDialog == true or dmhub.GetSettingValue("graphics:uiblur") ~= true
                    frame.blurBackground = not solid
                    frame.selfStyle.opacity = cond(solid, 1, DIALOG_OPACITY)
                end

                print("RollDialog:: SHOW", options)

                --if we are using an ability and we have cast info and it is the creature
                --taking this roll then record any resources they've committed to using.
                if options.creature ~= nil then
                    local castInfo = ActivatedAbility.CurrentCastInfo()
                    if castInfo ~= nil and dmhub.LookupTokenId(options.creature) == castInfo.casterToken.charid then
                        options.expectedCostOfCurrentCast = options.expectedCostOfCurrentCast or
                        ActivatedAbility.ExpectedResourceConsumptionFromCurrentCast()
                    end
                end

                --While the Monster AI runs it plays every Director-run creature, so
                --their rolls roll and accept on their own (see MonsterAI.RollsForCreature).
                --rawget: the Monster AI module may not be loaded.
                if options.aiRoll == nil and options.creature ~= nil then
                    local monsterAI = rawget(_G, "MonsterAI")
                    local rollsForCreature = monsterAI ~= nil and rawget(monsterAI, "RollsForCreature") or nil
                    if rollsForCreature ~= nil and rollsForCreature(options.creature) then
                        options.aiRoll = true
                    end
                end

                if coroutine.GetCurrentId() ~= nil then
                    if resultPanel.data.coroutineOwner == nil then
                        resultPanel.data.coroutineOwner = coroutine.GetCurrentId()
                    else
                        while resultPanel.valid and resultPanel.data.coroutineOwner ~= coroutine.GetCurrentId() and coroutine.IsCoroutineWithIdStillRunning(resultPanel.data.coroutineOwner) do
                            coroutine.yield(0.01)
                        end

                        if resultPanel.valid then
                            resultPanel.data.coroutineOwner = coroutine.GetCurrentId()
                        end
                    end
                end

                if options.delay ~= nil then
                    local a, b = coroutine.running()
                    --Declared out here so the coroutine branch sees it too: it read
                    --an undefined global `delay` and errored on the arithmetic.
                    local delay = options.delay

                    if dmhub.inCoroutine then
                        local t = dmhub.Time()
                        while dmhub.Time() < t + delay do
                            coroutine.yield(0.02)
                        end
                    else
                        local optionsCopy = {}
                        for k, v in pairs(options) do
                            optionsCopy[k] = v
                        end

                        optionsCopy.rollid = dmhub.GenerateGuid()
                        optionsCopy.delay = nil

                        dmhub.Schedule(delay, function()
                            if resultPanel.valid then
                                resultPanel.data.ShowDialog(optionsCopy)
                            end
                        end)


                        return optionsCopy.rollid
                    end
                end

                print("RollDialog:: inCoroutine", dmhub.inCoroutine)
                if dmhub.inCoroutine then
                    while not resultPanel:HasClass("hidden") do
                        coroutine.yield(0.02)

                        if resultPanel == nil or (not resultPanel.valid) then
                            return
                        end
                    end
                elseif not resultPanel:HasClass("hidden") then
                    local rollid = dmhub.GenerateGuid()
                    --not in a coroutine so just reschedule this.
                    dmhub.Schedule(1.0, function()
                        if resultPanel.valid then
                            local optionsCopy = {}
                            for k, v in pairs(options) do
                                optionsCopy[k] = v
                            end

                            optionsCopy.rollid = rollid

                            resultPanel.data.ShowDialog(optionsCopy)
                        end
                    end)

                    return rollid
                end

                m_rollInfo = nil

                print("RollDialog:: deterministic =", dmhub.IsRollDeterministic(options.roll), "from", options.roll)
                if options.skipDeterministic and dmhub.IsRollDeterministic(options.roll) then
                    --this is a quick, happy path that we try to take if the roll is deterministic and we don't need to show the dialog.
                    --This is used to avoid the significant performance cost of creating the UI elements.
                    print("RollDialog:: RESOLVING DETERMINISTIC...")

                    local activeModifiers = false
                    for _, mod in ipairs(options.modifiers or {}) do
                        if mod.modifier then
                            local ischecked = false
                            local force = mod.modifier:try_get("force", false)
                            if force then
                                ischecked = true
                            elseif mod.hint ~= nil then
                                ischecked = mod.hint.result
                            end

                            if ischecked then
                                activeModifiers = true
                                break
                            end
                        end
                    end

                    if not activeModifiers then
                        local guid = dmhub.GenerateGuid()

                        local tokenid = nil
                        if options.creature ~= nil then
                            --options.creature, not the creature upvalue: that is only
                            --assigned further down and still holds the previous roll's.
                            tokenid = dmhub.LookupTokenId(options.creature)
                        end

                        --insert the castid into this roll so that we know
                        --which cast this roll is associated with.
                        if m_symbols ~= nil and options.rollProperties then
                            options.rollProperties.castid = m_symbols.castid
                        end

                        --we take care not to call something that could yield in the complete() function.
                        --Instead call it after.
                        local rollInfo = nil
                        dmhub.Roll {
                            guid = guid,
                            description = options.description,
                            tokenid = tokenid,
                            silent = true,
                            instant = true,
                            roll = options.roll,
                            creature = options.creature,
                            properties = options.rollProperties,
                            complete = function(rollInfoArg)
                                rollInfo = rollInfoArg
                            end
                        }

                        RelinquishPanel()

                        print("INVOKE:: DETERMINISTIC ROLL COMPLETE", rollInfo)
                        if rollInfo ~= nil and options.completeRoll ~= nil then
                            print("INVOKE:: CALLING COMPLETE ROLL")
                            options.completeRoll(rollInfo)
                        end

                        return guid
                    end
                end

                if options.tableRef ~= nil then
                    --Route table rolls to the embedded timeline roller.
                    local dialog = CharacterPanel.EmbedDialogStandalone()
                    if dialog ~= nil and dialog.data ~= nil and dialog.data.ShowDialog ~= nil then
                        return dialog.data.ShowDialog(options)
                    end
                    return
                end

                showDialogDuringRoll = options.showDialogDuringRoll

                --ensure these buttons are shown when showing the dialog.
                resultPanel:SetClassTree("rolling", false)
                resultPanel:SetClassTree("finishedRolling", false)

                if options.PopulateTable ~= nil then
                    m_tableContainer:SetClass("collapsed", false)
                    options.PopulateTable(m_tableContainer)
                else
                    m_tableContainer:SetClass("collapsed", true)
                end

                if options.PopulateCustom ~= nil then
                    m_customContainer:SetClass("collapsed", false)
                    options.PopulateCustom(m_customContainer, options.creature, options)
                else
                    m_customContainer:SetClass("collapsed", true)
                end

                rollDiceButton.hasFocus = true

                m_symbols = options.symbols

                resultPanel.data.rollid = options.rollid or dmhub.GenerateGuid()
                rollIsSilent = false
                delayRoll = 0

                local richStatus = "Rolling dice"
                if options.type == "ability_power_roll" then
                    if options.ability ~= nil then
                        richStatus = string.format("Rolling power for %s", options.ability.name)
                    else
                        richStatus = "Rolling power"
                    end
                elseif options.title then
                    richStatus = string.format("Rolling %s", options.title)
                end

                if resultPanel:HasClass('hidden') then
                    resultPanel:SetClass('hidden', false)
                    OnShow(richStatus, options.promptSound)
                end

                if not options.nofadein then
                    resultPanel:PulseClass("fadein")
                end

                m_options = options
                m_forceDiceTower = options.dicetower or false

                --this dialog is reused: a fresh roll can be backed out of
                --until its dice are thrown (see submit), unless it was shown
                --with noCancel.
                local noCancel = options.noCancel == true
                resultPanel.data.cancelWithdrawn = noCancel
                cancelButton:SetClass("collapsed", noCancel)
                if closeButton ~= nil and closeButton.valid then
                    closeButton:SetClass("collapsed", noCancel)
                end

                targetHints = options.targetHints

                rollType = options.type
                rollSubtype = options.subtype
                rollProperties = options.rollProperties

                creature = options.creature
                targetCreature = options.targetCreature
                m_multitargets = options.multitargets
                m_CalculateMultiTargets = options.CalculateMultiTargets

                --How this roll is allowed to be re-rolled: the roll's own
                --`rerollRule`, else the game system's default for a roll of
                --this kind, else nil for the plain unlimited Re-roll button.
                m_rerollRule = RollDialog.ResolveRerollRule(options)
                m_rerollsUsed = 0
                rollAgainButton:FireEvent("refreshRerollRule")

                title.text = options.title or 'Roll Dice'
                explanation.text = options.explanation or ''

                rollInput:SetClass("manualEdit", false)

                rollAllPrompts = options.rollAllPrompts
                rollActive = options.rollActive
                beginRoll = options.beginRoll
                completeRoll = options.completeRoll
                cancelRoll = options.cancelRoll

                m_boons = 0

                resultPanel:FireEventTree('prepare', options)

                baseRoll = options.roll
                CalculateRollText()

                RecalculateMultiTargets()

                resultPanel:SetClass("ai", (creature ~= nil and creature:IsAIControlled()) or options.aiRoll == true)

                if options.numPrompts ~= nil and options.numPrompts > 1 then
                    rollAllPromptsCheck.value = true
                    rollAllPromptsCheck.data.SetText(string.format("Roll all %d prompts", options.numPrompts))
                    rollAllPromptsCheck:SetClass("collapseAnim", false)
                else
                    rollAllPromptsCheck.value = false
                    rollAllPromptsCheck:SetClass("collapseAnim", true)
                end

                if options.skipDeterministic and dmhub.IsRollDeterministic(rollInput.text) and dmhub.IsRollDeterministic(options.roll) then
                    rollIsSilent = true
                    if options.delayInstant ~= nil then
                        delayRoll = options.delayInstant
                    end
                    rollDiceButton:FireEventTree("press")
                elseif options.autoroll == true or dmhub.GetSettingValue("autorollall") or options.aiRoll or (options.creature ~= nil and options.creature:IsAIControlled()) then
                    if options.delayInstant ~= nil then
                        delayRoll = options.delayInstant or 0
                    else
                        delayRoll = 0
                    end

                    --TODO: Work out why this small delay seems necessary. The dice rolls are really funky/physics is weird if we don't have it.
                    dmhub.Schedule(0.1, function()
                        rollDiceButton:FireEventTree("press")
                    end)
                elseif options.autoroll == "cancel" then
                    cancelButton:FireEventTree("press")
                elseif options.autoroll ~= nil then
                    local autoroll = dmhub.GetSettingValue(string.format("%s:autoroll", options.autoroll.id))
                    local hideFromPlayers = dmhub.GetSettingValue(string.format("%s:hideFromPlayers", options.autoroll
                    .id))
                    local quickRoll = dmhub.GetSettingValue(string.format("%s:quickRoll", options.autoroll.id))

                    autoRollPanel:SetClass("collapseAnim", false)
                    autoRollCheck.value = autoroll or false
                    autoRollCheck.data.SetText(string.format("Auto-roll %s in future", options.autoroll.text))
                    autoHideCheck.data.SetText(string.format("Hide %s from players", options.autoroll.text))
                    autoQuickCheck.data.SetText(string.format("Skip rolling animation for %s", options.autoroll.text))
                    autoRollId = options.autoroll.id

                    autoHideCheck.value = (hideFromPlayers and RollPrivacyAllowed()) or false
                    autoHideCheck:SetClass("collapsed", not RollPrivacyAllowed())
                    autoQuickCheck.value = quickRoll or false


                    if autoroll then
                        rollDiceButton:FireEventTree("press")
                    end
                else
                    autoRollPanel:SetClass("collapseAnim", true)
                    autoRollId = nil
                end

                return resultPanel.data.rollid
            end,

            IsShown = function()
                return not resultPanel:HasClass('hidden')
            end,

            Cancel = function()
                CancelRollDialog()
            end,
        },

        events = {
            submit = function(element)
                --The dice are being thrown. A roll that must stand once thrown
                --(noCancelOnceThrown: Encounter of the Week's montage tests)
                --loses Cancel, the close (X) and ESC now, so a landed result
                --can only be accepted. "Strictly Enforce Rolls" makes every
                --roll stand once thrown (N79Z7Q5Y).
                if (m_options ~= nil and m_options.noCancelOnceThrown) or StrictRollsEnforced() then
                    resultPanel.data.cancelWithdrawn = true
                    cancelButton:SetClass("collapsed", true)
                    if closeButton ~= nil and closeButton.valid then
                        closeButton:SetClass("collapsed", true)
                    end
                end

                if not rollInput:HasClass("manualEdit") then
                    RecalculateMultiTargets()
                end

                RemoveTargetHints()

                local showingDialog = showDialogDuringRoll

                local completeFunction

                if showingDialog then
                    resultPanel:SetClassTree("rolling", true)
                    resultPanel:SetClassTree("finishedRolling", false)
                    g_holdingRollOpen = true


                    proceedAfterRollButton.events.press = function()
                        resultPanel:SetClass('hidden', true)
                        RelinquishPanel()
                        showingDialog = false
                    end

                    --aiRoll: a roll the running Monster AI plays (see ShowDialog)
                    --waits out hero triggers and proceeds the same way.
                    local aiProceeds = (creature ~= nil and creature:IsAIControlled()) or (m_options ~= nil and m_options.aiRoll == true)
                    print("AI:: Dialog SETTING UP EVENT", aiProceeds)
                    if aiProceeds then
                        local TryToProceed
                        local m_timerState = nil
                        --wait state for an accepted trigger whose before-action
                        --(e.g. Vanguard's Parry shift) is still resolving on the
                        --owner's client. Separate from m_timerState so the decision
                        --window and the resolution wait each get their own clock.
                        local m_resolveState = nil


                        TryToProceed = function()
                            --print("AI:: Dialog TRY TO PROCEED", resultPanel.valid and showingDialog)
                            if resultPanel.valid and showingDialog then
                                local tokens = dmhub.allTokens
                                local haveTriggers = false
                                local resolvingTrigger = nil
                                local resolvingToken = nil

                                local q = dmhub.initiativeQueue
                                if q ~= nil then
                                    for _,tok in ipairs(tokens) do
                                        local initiativeid = InitiativeQueue.GetInitiativeId(tok)
                                        if q:IsEntryPlayer(initiativeid) or tok.playerControlled then
                                            --include dismissed records: an accepted trigger-before
                                            --trigger is dismissed from the panel but still resolving.
                                            local triggers = tok.properties:GetAvailableTriggers()
                                            for _,trigger in pairs(triggers or {}) do
                                                if trigger.powerRollModifier then
                                                    if trigger.resolving then
                                                        resolvingTrigger = trigger
                                                        resolvingToken = tok
                                                    elseif not trigger.dismissed and not trigger.triggered then
                                                        --an activated trigger is answered: once every
                                                        --prompt is activated or dismissed the roll goes on.
                                                        haveTriggers = true
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end

                                --check to make sure we don't need to reroll.
                                if (not haveTriggers) and resolvingTrigger == nil then
                                    triggersContainer:FireEvent("charactersUpdated")
                                    CalculateRollText()
                                    local rerolling = RecalculateMultiTargets()
                                    if rerolling then
                                        --we need to reroll.
                                        dmhub.Schedule(3.0, function()
                                            TryToProceed()
                                        end)
                                        return
                                    end
                                end

                                --print("AI:: Dialog haveTriggers =", haveTriggers, m_timerState)

                                if resolvingTrigger ~= nil and (m_resolveState == nil or (dmhub.Time() < m_resolveState.expire) or m_resolveState.paused) then
                                    --hold the roll while the accepted trigger's before-action
                                    --plays out, so it lands before damage and forced movement.
                                    --A 30s clock backstops a player who never finishes it; the
                                    --Director can click the dice to pause or push through.
                                    local t = dmhub.Time()
                                    if m_resolveState == nil then
                                        --set together with resolvingTrigger, checked above.
                                        ---@cast resolvingToken -nil
                                        local ownerName = resolvingToken.name
                                        if ownerName == nil or ownerName == "" then
                                            ownerName = "a player"
                                        end
                                        local triggerName = nil
                                        if resolvingTrigger.powerRollModifier then
                                            triggerName = resolvingTrigger.powerRollModifier:try_get("name")
                                        end
                                        local waitText
                                        if triggerName ~= nil and triggerName ~= "" then
                                            waitText = string.format("Waiting for %s's %s trigger...", ownerName, triggerName)
                                        else
                                            waitText = string.format("Waiting for %s's trigger...", ownerName)
                                        end
                                        m_resolveState = {
                                            start = t,
                                            current = t,
                                            expire = t + 30,
                                            text = waitText .. " Click to pause.",
                                            callback = function()
                                                if m_resolveState ~= nil then
                                                    if m_resolveState.paused then
                                                        UpdateTriggerReactionPanel(nil)
                                                        if proceedAfterRollButton.valid then
                                                            proceedAfterRollButton:FireEventTree("press")
                                                        end
                                                        return
                                                    else
                                                        m_resolveState.text = waitText .. " Click to proceed."
                                                        m_resolveState.paused = true
                                                        UpdateTriggerReactionPanel(m_resolveState)
                                                    end
                                                end
                                            end,
                                        }
                                    end

                                    m_resolveState.current = t
                                    UpdateAITriggerHint(nil)
                                    UpdateTriggerReactionPanel(m_resolveState)
                                    dmhub.Schedule(0.2, function()
                                        TryToProceed()
                                    end)
                                    return
                                elseif m_resolveState ~= nil and resolvingTrigger == nil then
                                    --the before-action finished (or was cancelled): drop the
                                    --wait state so a later one starts a fresh clock, and fall
                                    --through to the normal decision below.
                                    m_resolveState = nil
                                end

                                if haveTriggers and (m_timerState == nil or (dmhub.Time() < m_timerState.expire) or m_timerState.paused) then
                                    local t = dmhub.Time()
                                    if m_timerState == nil then
                                        --print("AI:: Dialog SET TIMER STATE")
                                        --Shown as a Tip banner notice with a "Dismiss Triggers" button (see
                                        --UpdateAITriggerHint). Encounter of the Week: no countdown, the roll
                                        --waits until the heroes act or someone dismisses. Elsewhere the roll
                                        --proceeds after 5s. pcall-guarded: the EotW codemod may not be loaded.
                                        local eotw = false
                                        pcall(function() eotw = EncounterOfTheWeekGame.IsEotwGame() end)
                                        m_timerState = {
                                            start = t,
                                            expire = t + 5,
                                            paused = eotw or nil,
                                            callback = function()
                                                UpdateAITriggerHint(nil)
                                                if proceedAfterRollButton.valid then
                                                    proceedAfterRollButton:FireEventTree("press")
                                                end
                                            end,
                                        }
                                    end

                                    local hintText = "Triggers available."
                                    if not m_timerState.paused then
                                        hintText = string.format("Triggers available. Proceeding in %ds.", math.max(1, math.ceil(m_timerState.expire - t)))
                                    end
                                    UpdateAITriggerHint{ text = hintText, callback = m_timerState.callback }
                                    dmhub.Schedule(0.2, function()
                                        TryToProceed()
                                    end)
                                else
                                    UpdateTriggerReactionPanel(nil)
                                    UpdateAITriggerHint(nil)
                                    proceedAfterRollButton:FireEventTree("press")
                                end
                            end
                        end
                        --AI controlled creature, we auto-press the proceed button after a short delay.
                        dmhub.Schedule(3.0, function()
                            TryToProceed()
                        end)
                    end
                else
                    resultPanel:SetClass('hidden', true)
                    RelinquishPanel()
                end

                OnHide()

                local dmonly = false
                local dicetower = false
                local instant = false

                if autoRollId ~= nil then
                    dmonly = autoHideCheck.value
                    instant = autoQuickCheck.value

                    dmhub.SetSettingValue(string.format("%s:autoroll", autoRollId), autoRollCheck.value)
                    dmhub.SetSettingValue(string.format("%s:hideFromPlayers", autoRollId), autoHideCheck.value)
                    dmhub.SetSettingValue(string.format("%s:quickRoll", autoRollId), autoQuickCheck.value)
                end

                if hideRollDropdown.idChosen == "dm" then
                    dmonly = true
                elseif hideRollDropdown.idChosen == "dicetower" then
                    dicetower = true
                end

                --A directorless game has no Director to keep a roll for. A dice tower
                --the roll itself demands (options.dicetower) still stands.
                if not RollPrivacyAllowed() then
                    dmonly = false
                    dicetower = m_forceDiceTower
                end

                if not m_forceDiceTower then
                    if hideRollDropdown.idChosen ~= GetRollVisibility() and updateRollVisibility.value then
                        --update the setting for private rolls from now on.
                        dmhub.SetSettingValue("privaterolls", hideRollDropdown.idChosen)
                    end

                    dmhub.SetSettingValue("privaterolls:save", updateRollVisibility.value)
                end

                if rollAllPrompts ~= nil and rollAllPromptsCheck.value then
                    rollAllPrompts()
                end

                --we must save off anything from the surrounding scope since this dialog might be reused after this.
                local activeRollFn = rollActive
                local beginRollFn = beginRoll
                local completeRollFn = completeRoll
                local creatureUsed = creature
                local modifiersUsed = DeepCopy(m_activeModifiers)
                local multitargetsUsed = m_multitargets

                local tokenid = nil

                if creature ~= nil then
                    tokenid = dmhub.LookupTokenId(creature)
                end

                rollProperties = rollProperties or RollProperties.new {}

                completeFunction = function(rollInfo)
                    local resourceConsumed = false

                    local surgesUsed = 0

                    local surgesNote = nil

                    local freeSurgeNotes = {}

                    local triggerCostsPaid = {}

                    local modifiersAccountedFor = {}

                    if multitargetsUsed ~= nil then
                        for i, target in ipairs(multitargetsUsed) do
                            for j, trigger in ipairs(target.triggers or {}) do
                                if trigger.triggered and trigger.modifier.powerRollModifier:try_get("changeTarget") and type(trigger.retargetid) == "string" and m_symbols ~= nil and m_symbols.cast ~= nil and not IsOtherStrikeTarget(multitargetsUsed, trigger.retargetid, target) then
                                    --an "all" retarget is usually already recorded live
                                    --(SyncLiveRetargets), which also swapped this row to
                                    --the new target; record from the original target.
                                    local fromid = target.originalid or target.token.charid
                                    local retargetType = trigger.modifier.powerRollModifier:try_get("changeTargetEffect", "all")
                                    if not m_symbols.cast:HasRetarget(fromid, trigger.retargetid, retargetType) then
                                        m_symbols.cast:RecordRetarget { casterid = trigger.charid, tokenid = fromid, retargetid = trigger.retargetid, retargetType = retargetType }
                                    end
                                end
                            end

                            local thisTargetSurgesUsed = 0
                            local thisTargetSurgesGained = 0
                            local thisTargetNonWastedSurgesGained = 0

                            if target.rollProperties ~= nil then
                                thisTargetSurgesGained = target.rollProperties:try_get("surges", 0)
                                thisTargetNonWastedSurgesGained = target.rollProperties:try_get("nonwastedSurges", 0)
                            end

                            if target.surges ~= nil and target.surges > 0 then
                                thisTargetSurgesUsed = target.surges
                            end


                            thisTargetSurgesUsed = thisTargetSurgesUsed - thisTargetSurgesGained
                            if thisTargetSurgesUsed < -thisTargetNonWastedSurgesGained then
                                thisTargetSurgesUsed = -thisTargetNonWastedSurgesGained
                            end

                            --Only counts above 0 are recorded below, so first clear what an earlier
                            --roll on this cast (an invoked or repeated strike) recorded for this target.
                            if m_symbols ~= nil and m_symbols.cast ~= nil then
                                m_symbols.cast:ClearTargetRollRecords(target.token.charid, ActivatedAbilityCast.targetDialogSurgeFields)
                            end

                            --Record free surges a modifier granted just for this strike, so the
                            --action log shows them (they never touch the surge pool otherwise).
                            local freeGranted = thisTargetSurgesGained - thisTargetNonWastedSurgesGained
                            if freeGranted > 0 then
                                local effective = target.surges
                                if effective == nil then
                                    effective = thisTargetSurgesGained
                                end
                                local freeUsed = math.min(math.max(effective, 0), freeGranted)
                                local sourceNames = {}
                                for _, usedMod in ipairs(target.modifiersUsed or {}) do
                                    if usedMod:try_get("surges", "") ~= "" and not usedMod:try_get("surgesCanBeKept", false) then
                                        sourceNames[#sourceNames + 1] = trim(usedMod.name)
                                    end
                                end
                                --_G.creature is the creature type: the local `creature` here is the roller.
                                --Spawned monsters have no token name, so this falls back to their type.
                                local targetName = _G.creature.GetTokenDescription(target.token)
                                freeSurgeNotes[#freeSurgeNotes + 1] = string.format("%s: %d free %s for %s, %d used%s",
                                    cond(#sourceNames > 0, table.concat(sourceNames, ", "), "Modifier"), freeGranted,
                                    cond(freeGranted > 1, "surges", "surge"), targetName, freeUsed,
                                    cond(freeUsed < freeGranted, " (unused surge forfeited)", ""))
                                --and on the cast, for a record of play (History).
                                if freeUsed > 0 and m_symbols ~= nil and m_symbols.cast ~= nil then
                                    m_symbols.cast:get_or_add("targetFreeSurges", {})[target.token.charid] = {count = freeUsed, sources = sourceNames}
                                end
                            end
                            --surges a modifier gave to keep ("you gain 1 surge"), for the same record.
                            if thisTargetNonWastedSurgesGained > 0 and m_symbols ~= nil and m_symbols.cast ~= nil then
                                local keptNames = {}
                                for _, usedMod in ipairs(target.modifiersUsed or {}) do
                                    if usedMod:try_get("surges", "") ~= "" and usedMod:try_get("surgesCanBeKept", false) then
                                        keptNames[#keptNames + 1] = trim(usedMod.name)
                                    end
                                end
                                m_symbols.cast:get_or_add("targetGainedSurges", {})[target.token.charid] = {count = thisTargetNonWastedSurgesGained, sources = keptNames}
                            end

                            surgesUsed = surgesUsed + thisTargetSurgesUsed
                            if thisTargetSurgesUsed > 0 then
                                if surgesNote == nil then
                                    surgesNote = string.format("Used %d %s attacking %s", thisTargetSurgesUsed,
                                        cond(thisTargetSurgesUsed > 1, "surges", "surge"), target.token.name)
                                else
                                    surgesNote = string.format("%s, %d %s attacking %s", surgesNote, thisTargetSurgesUsed,
                                        cond(thisTargetSurgesUsed > 1, "surges", "surge"), target.token.name)
                                end
                            elseif thisTargetSurgesUsed < 0 then
                                if surgesNote == nil then
                                    surgesNote = string.format("Gained %d %s attacking %s", -thisTargetSurgesUsed,
                                        cond(-thisTargetSurgesUsed > 1, "surges", "surge"), target.token.name)
                                else
                                    surgesNote = string.format("%s, gained %d %s attacking %s", surgesNote,
                                        -thisTargetSurgesUsed, cond(-thisTargetSurgesUsed > 1, "surges", "surge"),
                                        target.token.name)
                                end
                            end

                            for i, modifier in ipairs(target.modifiersUsed or {}) do
                                local c = creatureUsed

                                --see if this modifier is associated with a trigger, in which case it's that creature that consumes resources.
                                for _, trigger in ipairs(target.triggers or {}) do
                                    local token = dmhub.GetTokenById(trigger.charid)
                                    if token ~= nil and token.valid and trigger.triggered and trigger.modifier.powerRollModifier.guid == modifier.guid then
                                        c = token.properties
                                        if trigger.duplicated and triggerCostsPaid[trigger.modifier.guid] then
                                            --this is a duplicate trigget already accounted for.
                                            c = nil
                                        end
                                        break
                                    end

                                    if token ~= nil and token.valid and trigger.triggered then
                                        local additionalModifiers = token.properties
                                        :GetAdditionalCostModifiersForPowerTableTrigger(trigger.modifier)
                                        for _, additionalModifier in ipairs(additionalModifiers) do
                                            if additionalModifier.guid == modifier.guid then
                                                local token = dmhub.GetTokenById(trigger.charid)
                                                if token ~= nil then
                                                    c = token.properties
                                                    if trigger.duplicated and triggerCostsPaid[trigger.modifier.guid] then
                                                        --this is a duplicate trigget already accounted for.
                                                        c = nil
                                                    end
                                                    break
                                                end
                                            end
                                        end
                                    end
                                end

                                --if the modifier is coded to have a specific caster responsible for it.
                                if modifier:try_get("casterCharid") ~= nil then
                                    if modifiersAccountedFor[modifier.guid] then
                                        --this is a duplicate modifier already accounted for.
                                        c = nil
                                    else
                                        local token = dmhub.GetTokenById(modifier.casterCharid)
                                        if token ~= nil then
                                            c = token.properties
                                        end
                                        modifiersAccountedFor[modifier.guid] = true
                                    end
                                end

                                --A squad's strike: each minion strikes its own target, so the roller's
                                --own modifier (Steady Aim's edge) is used, and fires its trigger, as the
                                --minion that struck this target -- not the minion the squad cast from.
                                if c ~= nil and c == creatureUsed and m_symbols ~= nil and m_symbols.cast ~= nil
                                        and m_symbols.targetPairs ~= nil then
                                    local rollerToken = dmhub.LookupToken(creatureUsed)
                                    local striker = m_symbols.cast:MainAttackerForTarget(m_symbols, target.token, rollerToken)
                                    if striker ~= nil and striker.valid and rollerToken ~= nil and striker.charid ~= rollerToken.charid then
                                        c = striker.properties
                                    end
                                end

                                if c ~= nil then
                                    local tokenUsed = dmhub.LookupToken(c)
                                    if tokenUsed ~= nil then
                                        local rollSymbols
                                        if rollProperties ~= nil then
                                            rollSymbols = rollProperties:GetSymbols(m_rollInfo, target.token.properties)
                                        end
                                        --Every caller of a multi-target roll passes the roller as options.creature.
                                        ---@cast creatureUsed -nil
                                        modifier:InstallSymbolsFromContext {
                                            triggerer = c:LookupSymbol {},
                                            abilitytarget = target.token.properties:LookupSymbol {},
                                            abilitycaster = creatureUsed:LookupSymbol {},
                                            tier = rollSymbols,
                                        }
                                        tokenUsed:ModifyProperties {
                                            description = "Consume resources",
                                            undoable = false,
                                            execute = function()
                                                --this also triggers the modifier's custom trigger
                                                --filed under the cast, so History shows the cost on the action's row.
                                                local consume = false
                                                GameSystem.ForCast(m_symbols ~= nil and m_symbols.cast or nil, function()
                                                    consume = modifier:ConsumeResource(c)
                                                end)
                                                resourceConsumed = consume or resourceConsumed
                                            end,
                                        }
                                    end
                                end
                            end

                            for _, trigger in ipairs(target.triggers or {}) do
                                if trigger.triggered and ((not trigger.duplicated) or (not triggerCostsPaid[trigger.modifier.guid])) then
                                    --TriggerPayCost uploads the properties.
                                    trigger.modifier:TriggerPayCost(trigger)
                                    triggerCostsPaid[trigger.modifier.guid] = true
                                end
                            end
                        end
                    elseif creatureUsed ~= nil then
                        for i, modifier in ipairs(modifiersUsed) do
                            local tokenUsed = dmhub.LookupToken(creatureUsed)
                            if tokenUsed ~= nil then
                                tokenUsed:ModifyProperties {
                                    description = "Consume resources",
                                    undoable = false,
                                    execute = function()
                                        --filed under the cast, so History shows the cost on the action's row.
                                        local consume = false
                                        GameSystem.ForCast(m_symbols ~= nil and m_symbols.cast or nil, function()
                                            consume = modifier:ConsumeResource(creatureUsed)
                                        end)
                                        resourceConsumed = consume or resourceConsumed
                                    end,
                                }
                            end
                        end
                    end

                    if #freeSurgeNotes > 0 then
                        local roller = creatureUsed
                        local tokenUsed = roller ~= nil and dmhub.LookupToken(roller) or nil
                        local surgeid = CharacterResource.nameToId["Surges"]
                        if roller ~= nil and tokenUsed ~= nil and surgeid ~= nil then
                            tokenUsed:ModifyProperties {
                                description = "Record free surges",
                                undoable = false,
                                execute = function()
                                    --A zero change records the note in the Surges history without moving the pool.
                                    roller:AddUnboundedResource(surgeid, 0, table.concat(freeSurgeNotes, "; "))
                                end,
                            }
                        end
                    end

                    if surgesUsed ~= 0 then
                        --Only multi-target rolls spend surges, and every caller of
                        --one passes the roller as options.creature.
                        ---@cast creatureUsed -nil
                        resourceConsumed = true
                        local tokenUsed = dmhub.LookupToken(creatureUsed)
                        if tokenUsed ~= nil then
                            tokenUsed:ModifyProperties {
                                description = "Consume surges",
                                undoable = false,
                                execute = function()
                                    --filed under the cast, so History shows it on the action's row.
                                    GameSystem.ForCast(m_symbols ~= nil and m_symbols.cast or nil, function()
                                        creatureUsed:ConsumeSurges(surgesUsed, surgesNote, "damage")
                                    end)
                                end,
                            }
                        end
                    end

                    local ongoingEffects = {}
                    for i, modifier in ipairs(modifiersUsed) do
                        local newOngoingEffects = modifier:ApplyOngoingEffectsToSelfOnRoll(creature)
                        if newOngoingEffects ~= nil then
                            for j, c in ipairs(newOngoingEffects) do
                                ongoingEffects[#ongoingEffects + 1] = c
                            end
                        end
                    end

                    --Resources and surges were uploaded by their own ModifyProperties above; this
                    --only has the ongoing effects the used modifiers apply to the roller to send.
                    if creatureUsed ~= nil and #ongoingEffects > 0 then
                        local roller = creatureUsed
                        local creatureToken = dmhub.LookupToken(roller)
                        if creatureToken ~= nil then
                            creatureToken:ModifyProperties {
                                description = "Used resource",
                                undoable = false,
                                execute = function()
                                    for i, cond in ipairs(ongoingEffects) do
                                        roller:ApplyOngoingEffect(cond.ongoingEffect, cond.duration, nil, {
                                            untilEndOfTurn = cond.durationUntilEndOfTurn,
                                        })
                                    end
                                end,
                            }
                        end
                    end

                    --Publish which modifiers the roller actually kept. The dialog
                    --has always known; it just died with the dialog, leaving a
                    --caller unable to tell a +2 from Skilled apart from +2 of
                    --characteristic. Snapshotted here rather than at submission
                    --because after-roll choices are not settled until now.
                    if rollInfo ~= nil and rollInfo.properties ~= nil then
                        local names = {}
                        for _, modifier in ipairs(DeepCopy(m_activeModifiers)) do
                            local name = modifier ~= nil and modifier.name or nil
                            if name ~= nil and name ~= "" then
                                names[#names + 1] = name
                            end
                        end
                        rollInfo.properties.modifiersUsed = names
                    end

                    if completeRollFn ~= nil then
                        --the second argument is for a record of play (History); callers may ignore it.
                        completeRollFn(rollInfo, {dicetower = dicetower})
                    end
                end

                --insert the castid into this roll so that we know
                --which cast this roll is associated with.
                if m_symbols ~= nil and m_options.rollProperties then
                    m_options.rollProperties.castid = m_symbols.castid
                end

                print("ROLL:: SET CASTID", m_symbols ~= nil, m_symbols and m_symbols.castid)

                local activeRoll
                local rollArgs = {
                    guid = resultPanel.data.rollid,
                    description = m_options.description,
                    amendable = m_options.amendable,
                    tokenid = tokenid,
                    silent = rollIsSilent,
                    delay = delayRoll,
                    dmonly = dmonly,
                    dicetower = dicetower,
                    instant = instant,
                    roll = rollInput.text,
                    creature = creature,
                    properties = rollProperties,
                    begin = function(rollInfo)
                        print("ROLL:: BEGIN", rollInfo, rollIsSilent, instant)
                        m_rollInfo = rollInfo
                        if beginRollFn ~= nil then
                            beginRollFn(rollInfo)
                        end

                        resultPanel:FireEventTree("beginRoll", rollInfo, resultPanel.data.rollid)
                    end,
                    complete = function(rollInfo)
                        print("ROLL:: COMPLETE")
                        m_rollInfo = rollInfo

                            print("AI:: Dialog IS COMPLETE, SHOWING DIALOG:", showingDialog)
                        if showingDialog then
                            resultPanel:SetClassTree("rolling", false)
                            resultPanel:SetClassTree("finishedRolling", true)

                            proceedAfterRollButton.events.press = function()
                                print("AI:: Dialog PRESSED PROCEED AFTER ROLL")
                                resultPanel:SetClass('hidden', true)
                                RelinquishPanel()

                                completeFunction(rollInfo)
                            end

                            print("AI:: Dialog ROLL COMPLETE...")
                            if (creature ~= nil and creature:IsAIControlled()) or (m_options ~= nil and m_options.aiRoll) or (dicetower and not dmhub.isDM) then
                            print("AI:: Dialog ROLL PRESS PROCEED...")
                                proceedAfterRollButton:FireEvent("press")
                            end

                            return
                        end

                        completeFunction(rollInfo)


                        if g_activeRoll == activeRoll then
                            g_activeRoll = nil
                print("ROLL:: ACTIVE ROLL CANCEL")
                        end
                    end
                }

                g_activeRollArgs = rollArgs
                g_activeRollArgs.originalRoll = rollArgs.roll

                -- Hook for external mods to intercept rolls
                local hookResult = nil
                if RollDialog.OnBeforeRoll then
                    hookResult = RollDialog.OnBeforeRoll({
                        rollArgs = rollArgs,
                        roll = rollArgs.roll,
                        description = rollArgs.description,
                        creature = rollArgs.creature,
                        tokenid = rollArgs.tokenid,
                        properties = rollArgs.properties,
                        dmonly = rollArgs.dmonly,
                        dicetower = rollArgs.dicetower,
                        instant = rollArgs.instant,
                        silent = rollArgs.silent,
                        delay = rollArgs.delay,
                        guid = rollArgs.guid,
                        modifiers = modifiersUsed,
                        multitargets = multitargetsUsed,
                        boons = m_boons,
                        setActiveRoll = function(roll)
                            activeRoll = roll
                            g_activeRoll = roll
                            if activeRollFn ~= nil then
                                activeRollFn(roll)
                            end
                        end,
                    })
                end

                if hookResult == "intercept" then
                    return
                end

                activeRoll = dmhub.Roll(rollArgs)
                print("ROLL:: ACTIVE ROLL FROM", rollArgs, "HAVE", activeRoll)

                g_activeRoll = activeRoll

                if activeRollFn ~= nil then
                    activeRollFn(activeRoll)
                end

                chat.PreviewChat('')
                RollDialog.ClearStrandedPreviewDice()
            end,
        },
    }

    ThemeEngine.OnThemeChanged(mod, function()
        if resultPanel ~= nil and resultPanel.valid then
            resultPanel.styles = ThemeEngine.MergeStyles(styles)
        end
        if triggersContainer ~= nil and triggersContainer.valid then
            triggersContainer.styles = ThemeEngine.MergeStyles(triggerStyles)
        end
    end)

    return resultPanel
end
