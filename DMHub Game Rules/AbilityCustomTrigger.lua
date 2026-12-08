local mod = dmhub.GetModLoading()

--- @class ActivatedAbilityCustomTriggerBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityCustomTriggerBehavior
--- @field summary string Short label shown in behavior lists.
ActivatedAbilityCustomTriggerBehavior = RegisterGameType("ActivatedAbilityCustomTriggerBehavior", "ActivatedAbilityBehavior")

ActivatedAbilityCustomTriggerBehavior.summary = 'Custom Trigger'

--If true, the cast holds at this behavior until the triggered ability this
--fired has been taken or declined. Off by default: firing a custom trigger is
--normally fire-and-forget, and most abilities put the trigger last.
ActivatedAbilityCustomTriggerBehavior.waitForResolution = false

--How long to wait for the trigger prompt to show up before concluding it was
--never offered. The dispatch is asynchronous even locally -- DispatchEvent
--queues onto the creature's triggeredEvents, which RefreshToken drains a frame
--or more later -- so some window is needed in the happy path too. A trigger
--that never appears (already used this turn, no legal target, condition
--failed) must not park the cast, hence the bound.
local g_triggerAppearTimeout = 3

--Upper bound on holding the cast while the player decides. ActiveTrigger
--entries age out of GetAvailableTriggers after 600s, so this only has to
--outlast that.
local g_triggerResolveTimeout = 630

ActivatedAbility.RegisterType
{
    id = "customtrigger",
    text = "Custom Trigger",
    createBehavior = function()
        return ActivatedAbilityCustomTriggerBehavior.new{
            triggerName = "",
            value = "",
        }
    end,
}

--The trigger panel labels a trigger with the ability's name, suffixed with its
--resource cost when it has one ("Burning Ash (2 Insight)").
local function TriggerMatchesName(triggerInfo, name)
    local text = triggerInfo:try_get("text", "")
    return text == name or string.starts_with(text, name .. " (")
end

local function FindTriggerByName(token, name)
    if token == nil or (not token.valid) or token.properties == nil then
        return nil
    end

    for _,triggerInfo in pairs(token.properties:GetAvailableTriggers() or {}) do
        if TriggerMatchesName(triggerInfo, name) then
            return triggerInfo
        end
    end

    return nil
end

local function FindTriggerById(token, id)
    if token == nil or (not token.valid) or token.properties == nil then
        return nil
    end

    for _,triggerInfo in pairs(token.properties:GetAvailableTriggers() or {}) do
        if triggerInfo.id == id then
            return triggerInfo
        end
    end

    return nil
end

--Hold the casting coroutine until the trigger fired on a creature has been
--resolved, by watching that creature's trigger panel. A mandatory trigger never
--shows there, so this only waits for prompted ones. The Mastermind's Overwatch
--also uses it.
--- @param token CharacterToken
--- @param promptid? string The prompt to watch when the caller knows it; otherwise the prompt is found by this behavior's trigger name.
function ActivatedAbilityCustomTriggerBehavior:WaitForTriggerResolution(token, promptid)
    local name = self.triggerName
    if promptid == nil and (name == nil or name == "") then
        return
    end

    local snapshot = ActivatedAbility.GetActiveCastSnapshot()

    local function FindPrompt()
        if promptid ~= nil then
            return FindTriggerById(token, promptid)
        end
        return FindTriggerByName(token, name)
    end

    local deadline = dmhub.Time() + g_triggerAppearTimeout
    local trigger = FindPrompt()
    while trigger == nil and dmhub.Time() < deadline do
        coroutine.yield(0.1)
        trigger = FindPrompt()
    end

    if trigger == nil then
        --Never offered. Nothing to wait for.
        return
    end

    local triggerid = trigger.id

    local dismissed = false

    deadline = dmhub.Time() + g_triggerResolveTimeout
    while dmhub.Time() < deadline do
        local t = FindTriggerById(token, triggerid)
        if t == nil then
            break
        elseif t.dismissed then
            dismissed = true
            break
        elseif t.triggered then
            break
        end

        coroutine.yield(0.1)
    end

    if dismissed then
        --Declined: nothing was cast, so don't sit on unrelated casts.
        return
    end

    --An accepted trigger casts in its own coroutine. Give it a beat to register
    --itself, then wait for it (and anything it invokes) to finish.
    coroutine.yield(0.1)
    coroutine.yield(0.1)

    deadline = dmhub.Time() + g_triggerResolveTimeout
    while ActivatedAbility.HasCoroutinesNotInSnapshot(snapshot) and dmhub.Time() < deadline do
        coroutine.yield(0.1)
    end
end

--Fire the trigger on the caster's own triggers and run the automatic ones inside this
--cast, so behaviors after it wait for them (Black Ash Teleport's Burning Ash must land
--before the Hide). A prompt it raises is waited for until answered, and its ability runs
--after this cast. Other creatures still hear the event the usual way.
--- @param token CharacterToken
--- @param info table
function ActivatedAbilityCustomTriggerBehavior:FireOnCasterAndWait(token, info)
    if info.aiActivityId == nil then
        info.aiActivityId = creature.GetAIActivityInProgress()
    end

    token.properties:DispatchEventOnOthers("custom", info)

    local waiter = {pending = 0, promptIds = {}}
    token.properties:TriggerEvent("custom", info, true, nil, waiter)

    local deadline = dmhub.Time() + g_triggerResolveTimeout
    while waiter.pending > 0 and dmhub.Time() < deadline and not mod.unloaded do
        coroutine.yield(0.1)
    end

    if mod.unloaded then
        return
    end

    for _, promptid in ipairs(waiter.promptIds) do
        self:WaitForTriggerResolution(token, promptid)
    end
end

function ActivatedAbilityCustomTriggerBehavior:SummarizeBehavior(ability, creatureLookup)
    return "Custom Trigger"
end

function ActivatedAbilityCustomTriggerBehavior:Cast(ability, casterToken, targets, options)
    for _,target in ipairs(targets) do
        if target.token ~= nil then
            options.symbols.target = target.token.properties
            local value = ExecuteGoblinScript(self.value, target.token.properties:LookupSymbol(options.symbols), 0, "Determine custom trigger value")
            print("GoblinScript:: symbols", options.symbols, "self.value =", self.value, "result =", value)

            --Forward the Monster AI activity this cast belongs to (e.g. a hero's
            --Overwatch provoked by a monster's move, directing an ally). The
            --receiving hero's prompt then becomes its own pending AI reaction
            --(TriggeredAbility:Trigger), and DispatchEvent routes it to a remote
            --controller through the AI reaction queue. Only the AI host stamps
            --the in-flight activity itself, so a cast on a player's machine
            --must carry it.
            local aiActivityId = options.symbols.aiActivityId
            if type(aiActivityId) ~= "string" or aiActivityId == "" then
                aiActivityId = nil
            end

            local info = {
                triggername = self.triggerName,
                triggervalue = value,
                aiActivityId = aiActivityId,
            }

            local waitOnCaster = self:try_get("waitForResolution", false) and casterToken ~= nil
                and target.token.charid == casterToken.charid
            if waitOnCaster then
                self:FireOnCasterAndWait(target.token, info)
            else
                target.token.properties:DispatchEvent("custom", info)
                if self:try_get("waitForResolution", false) then
                    self:WaitForTriggerResolution(target.token)
                end
            end
        end
    end
end

function ActivatedAbilityCustomTriggerBehavior:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Trigger Name:",
        },
        gui.Input{
            classes = {"formInput"},
            text = self.triggerName,
            change = function(element)
                self.triggerName = element.text
            end,
        },
    }

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Value:",
        },
        gui.GoblinScriptInput{
            value = self.value,
            change = function(element)
                self.value = element.value
            end,
            documentation = {
				domains = parentPanel.data.parentAbility.domains,
                help = string.format("This GoblinScript is used to determine the value passed with the custom trigger being fired."),
                output = "number",
                subject = creature.helpSymbols,
                subjectDescription = "The creature that is casting the ability causing the trigger.",
                symbols = ActivatedAbility.helpCasting,
            }
        }
    }

    result[#result+1] = gui.Check{
        text = "Wait for trigger to resolve",
        value = self:try_get("waitForResolution", false),
        change = function(element)
            self.waitForResolution = element.value
        end,
    }

	return result
end
--Block Editor block (DMHub Utils/BlockBehaviors.lua): fires a named custom
--trigger on creatures, which their own triggered abilities listen for.
Block.RegisterBehaviorBlock{
    id = "ability.customtrigger",
    family = "step",
    group = "abilities",
    label = "Fire a custom trigger",
    desc = "Sends a named signal, with an optional number, to each target. Any triggered ability on that creature listening for the same name can respond.",
    sentence = { "Fire the ", { slot = "name" }, " trigger on ", { slot = "who" }, " ", { slot = "value" }, " ", { slot = "wait" } },
    slots = {
        name = { kind = "text", default = "" },
        who = Block.WhoSlot(),
        value = { kind = "formula", style = "formula", default = "", empty = "+ value", options = {} },
        wait = {
            kind = "choice",
            default = "no",
            empty = "+ wait for it",
            options = {
                { id = "no", text = "" },
                { id = "yes", text = "and wait until it is used or declined" },
            },
        },
    },
    fits = { "step" },
    order = 80,
    claims = { "ActivatedAbilityCustomTriggerBehavior" },
    accept = function(behavior)
        local value = Block.FieldValue(behavior, "value")
        return value == nil or type(value) == "string" or type(value) == "number"
    end,
    fields = {
        name = { field = "triggerName", default = "" },
        who = Block.WhoField(),
        value = {
            read = function(behavior)
                local value = Block.FieldValue(behavior, "value")
                return value ~= nil and tostring(value) or ""
            end,
            write = function(behavior, value)
                ---@cast behavior ActivatedAbilityCustomTriggerBehavior
                behavior.value = value
            end,
        },
        wait = {
            read = function(behavior)
                return Block.FieldValue(behavior, "waitForResolution") and "yes" or "no"
            end,
            write = function(behavior, value)
                ---@cast behavior ActivatedAbilityCustomTriggerBehavior
                behavior.waitForResolution = value == "yes"
            end,
        },
    },
}
