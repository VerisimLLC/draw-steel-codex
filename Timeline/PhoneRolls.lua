local mod = dmhub.GetModLoading()

--Phone rolls: a player playing from the companion phone app sees the roll card
--of their hero's rolls on the phone, makes its choices there and rolls the dice
--there. The copy running the roll dialog (usually the Director's, since the
--player has no DMHub open) keeps running the real dialog and the rules; the
--phone only sends what a click would have done.
--
--Documents (this mod's):
--  phoneLink      { version }: written on entering a game so the phone can find
--                 this mod's documents.
--  phonePresence  uid -> { charid, at, phoneDice }: written by the phone while
--                 it shows a hero. `at` is the phone's clock in ms.
--  phoneRolls     rollid -> { charid, userid, card, status, at }: the roll card,
--                 written by the copy running the dialog.
--  phoneInputs    rollid -> key -> { seq, userid, op, ... }: the player's
--                 actions, written by the phone and applied once each, in seq
--                 order.
--  phoneTriggerInputs key -> { seq, userid, charid, triggerid, op, mode,
--                 target, at }: the player's answer to one of their hero's
--                 trigger prompts ("use" or "dismiss"), applied by the
--                 Director's (or host's) copy the way the trigger panel does,
--                 then deleted.
--  phoneActions   key -> { seq, userid, charid, kind, attr | skill, at,
--                 status, reason, doneAt }: something the player starts from
--                 the phone (kind "test": a characteristic or skill test). The
--                 Director's (or host's) copy starts it, writes `status`
--                 ("started" or "failed" with a `reason`), and sweeps it later.
--Design: draw-steel-companion docs/superpowers/specs/2026-11-28-phone-rolls-and-actions-design.md

PhoneRolls = {}

local DOC_LINK = "phoneLink"
local DOC_PRESENCE = "phonePresence"
local DOC_ROLLS = "phoneRolls"
local DOC_INPUTS = "phoneInputs"
local DOC_TRIGGER_INPUTS = "phoneTriggerInputs"
local DOC_ACTIONS = "phoneActions"

--A phone counts as present while its heartbeat (every 15s) is this fresh.
local PRESENCE_FRESH_MS = 45000
--Finished cards stay long enough for the phone to show the result.
local CLOSED_KEEP_MS = 60000
--A card left open this long (a crashed copy) is swept anyway.
local OPEN_KEEP_MS = 30 * 60000

if CreatureCache ~= nil and CreatureCache.RegisterRulesNeutralDocument ~= nil then
    CreatureCache.RegisterRulesNeutralDocument(DOC_LINK)
    CreatureCache.RegisterRulesNeutralDocument(DOC_PRESENCE)
    CreatureCache.RegisterRulesNeutralDocument(DOC_ROLLS)
    CreatureCache.RegisterRulesNeutralDocument(DOC_INPUTS)
    CreatureCache.RegisterRulesNeutralDocument(DOC_TRIGGER_INPUTS)
    CreatureCache.RegisterRulesNeutralDocument(DOC_ACTIONS)
end

local function NowMs()
    return dmhub.serverTimeMilliseconds
end

---@return string
function PhoneRolls.InputsDocPath()
    return mod:GetDocumentPath(DOC_INPUTS)
end

--The phone player driving this creature's rolls: their uid, and whether they
--roll the dice on the phone (false when they turned phone dice off). nil when
--no phone shows this hero.
---@param creature any
---@return string|nil uid
---@return boolean phoneDice
function PhoneRolls.PhonePlayerFor(creature)
    if creature == nil then
        return nil, false
    end
    local tokenid = dmhub.LookupTokenId(creature)
    if tokenid == nil then
        return nil, false
    end
    local token = dmhub.GetTokenById(tokenid)
    if token == nil or not token.valid then
        return nil, false
    end
    local owner = token.ownerId
    local presence = mod:GetDocumentSnapshot(DOC_PRESENCE).data or {}
    local now = NowMs()
    for uid, entry in pairs(presence) do
        --a player rolling in their own DMHub copy has the full dialog there.
        if type(entry) == "table" and entry.charid == tokenid and uid ~= dmhub.userid
                and (uid == owner or owner == "PARTY") then
            local at = tonumber(entry.at)
            if at ~= nil and math.abs(now - at) < PRESENCE_FRESH_MS then
                return uid, entry.phoneDice ~= false
            end
        end
    end
    return nil, false
end

--rollids this copy published a card for.
local g_published = {}
--rollids whose card this copy closed; the dialog keeps broadcasting after
--Accept (its `complete`), which must not reopen the card.
local g_closed = {}

local function Sweep(data)
    local now = NowMs()
    local removed = {}
    for rollid, entry in pairs(data) do
        local at = type(entry) == "table" and tonumber(entry.at) or nil
        local stale = at == nil
            or (entry.status ~= "open" and now - at > CLOSED_KEEP_MS)
            or now - at > OPEN_KEEP_MS
        if stale then
            data[rollid] = nil
            removed[#removed + 1] = rollid
        end
    end
    return removed
end

local function SweepInputs(rollids)
    if #rollids == 0 then
        return
    end
    local doc = mod:GetDocumentSnapshot(DOC_INPUTS)
    local any = false
    for _, rollid in ipairs(rollids) do
        if doc.data[rollid] ~= nil then
            any = true
        end
    end
    if not any then
        return
    end
    doc:BeginChange()
    for _, rollid in ipairs(rollids) do
        doc.data[rollid] = nil
    end
    doc:CompleteChange("Clear phone roll inputs", { undoable = false })
end

--Publish (or refresh) the roll card for a phone hero's roll. Does nothing for
--a creature no phone shows; closes a card this copy published if the phone has
--gone. Returns true when the card is on a phone.
---@param rollid string|nil
---@param creature any
---@param card table
---@return boolean
function PhoneRolls.Publish(rollid, creature, card)
    if rollid == nil or g_closed[rollid] then
        return false
    end
    local uid, phoneDice = PhoneRolls.PhonePlayerFor(creature)
    if uid == nil then
        if g_published[rollid] then
            PhoneRolls.Close(rollid, "closed")
        end
        return false
    end
    card.phoneDice = phoneDice
    local doc = mod:GetDocumentSnapshot(DOC_ROLLS)
    doc:BeginChange()
    local removed = Sweep(doc.data)
    doc.data[rollid] = {
        charid = dmhub.LookupTokenId(creature),
        userid = uid,
        card = card,
        status = "open",
        at = NowMs(),
    }
    doc:CompleteChange("Phone roll card", { undoable = false })
    g_published[rollid] = true
    SweepInputs(removed)
    return true
end

--Mark a published card finished: "done" (accepted) or "cancelled" / "closed".
---@param rollid string|nil
---@param status string
function PhoneRolls.Close(rollid, status)
    if rollid == nil or not g_published[rollid] then
        return
    end
    g_published[rollid] = nil
    g_closed[rollid] = true
    local doc = mod:GetDocumentSnapshot(DOC_ROLLS)
    local entry = doc.data[rollid]
    if type(entry) ~= "table" then
        return
    end
    doc:BeginChange()
    entry.status = status
    entry.at = NowMs()
    doc:CompleteChange("Close phone roll card", { undoable = false })
end

---@param rollid string|nil
---@return boolean
function PhoneRolls.IsPublished(rollid)
    return rollid ~= nil and g_published[rollid] == true
end

--The phone's new inputs for this roll, oldest first. `seen` (key -> true) is
--the caller's record of what it already applied. Inputs from anyone but the
--player the card was published for are dropped.
---@param rollid string|nil
---@param seen table
---@return table[]
function PhoneRolls.TakeInputs(rollid, seen)
    local result = {}
    if rollid == nil or not g_published[rollid] then
        return result
    end
    local card = mod:GetDocumentSnapshot(DOC_ROLLS).data[rollid]
    local userid = type(card) == "table" and card.userid or nil
    local entries = mod:GetDocumentSnapshot(DOC_INPUTS).data[rollid]
    if type(entries) ~= "table" then
        return result
    end
    for key, input in pairs(entries) do
        if not seen[key] and type(input) == "table" then
            seen[key] = true
            if input.userid == userid then
                result[#result + 1] = input
            end
        end
    end
    table.sort(result, function(a, b)
        return (tonumber(a.seq) or 0) < (tonumber(b.seq) or 0)
    end)
    return result
end

--Faces the phone sent, as dmhub.Roll forcedDice, or nil if malformed.
---@param faces any
---@return table|nil
function PhoneRolls.ForcedDice(faces)
    if type(faces) ~= "table" then
        return nil
    end
    local out = {}
    for _, face in pairs(faces) do
        local sides = type(face) == "table" and tonumber(face.numFaces) or nil
        local value = type(face) == "table" and tonumber(face.result) or nil
        if sides == nil or value == nil or value < 1 or value > sides then
            return nil
        end
        out[#out + 1] = { numFaces = sides, result = value }
    end
    if #out == 0 then
        return nil
    end
    return out
end

--A trigger answer older than this is dropped (the prompt has likely moved on).
local TRIGGER_INPUT_FRESH_MS = 30000

--The phone answers prompts the panel answers with one press. A power roll
--prompt that redirects the strike or runs an action first needs the panel.
---@param trigger ActiveTrigger
---@return boolean
local function PhoneCanUse(trigger)
    local prm = trigger.powerRollModifier
    if not prm then
        return true
    end
    local rule = prm.powerRollModifier
    if rule == nil then
        return true
    end
    return not (rule:try_get("changeTarget") or rule:try_get("hasTriggerBefore"))
end

--Applies one phone answer to a trigger prompt; returns why it was refused, or nil.
---@param input table
---@return string|nil
local function ApplyTriggerInput(input)
    local at = tonumber(input.at)
    if at == nil or math.abs(NowMs() - at) > TRIGGER_INPUT_FRESH_MS then
        return "stale"
    end
    local token = type(input.charid) == "string" and dmhub.GetTokenById(input.charid) or nil
    if token == nil or not token.valid or type(input.userid) ~= "string" then
        return "no token"
    end
    if token.ownerId ~= input.userid and token.ownerId ~= "PARTY" then
        return "not owner"
    end
    local trigger = token.properties:GetAvailableTriggers()[input.triggerid]
    if trigger == nil or trigger.dismissed or trigger.mergedInto or trigger.triggered then
        return "gone"
    end
    --the player's rules: this copy is the Director's, so the panel's checks
    --(StrictActionEconomyEnforced, the isDM tests) would let everything by.
    local strict = dmhub.GetSettingValue("strict:resources") == true

    if input.op == "dismiss" then
        if trigger.hostile and strict then
            return "must accept"
        end
        token:ModifyProperties{
            undoable = false,
            description = "Trigger",
            execute = function()
                trigger.triggered = false
                trigger.dismissed = true
                token.properties:DispatchAvailableTrigger(trigger)
            end,
        }
        return nil
    end

    if input.op ~= "use" or not PhoneCanUse(trigger) then
        return "bad op"
    end
    local mode = tonumber(input.mode)
    if mode ~= nil then
        local entry = trigger.modes[mode]
        if entry == nil then
            return "no mode"
        end
        if entry.unavailable and strict then
            return "mode unavailable"
        end
    end
    local target = nil
    if trigger:NeedsTargetChoice() then
        for _, id in ipairs(trigger.targets) do
            if id == input.target then
                target = id
            end
        end
        if target == nil then
            return "no target"
        end
    end
    token:ModifyProperties{
        undoable = false,
        description = "Trigger",
        execute = function()
            if mode ~= nil then
                trigger.triggered = mode
            else
                trigger.triggered = true
                trigger.dismissed = trigger:DismissOnTrigger()
            end
            if trigger.powerRollModifier then
                trigger.dismissed = true
            end
            if target ~= nil then
                trigger.chosenTargetId = target
            end
            token.properties:DispatchAvailableTrigger(trigger)
        end,
    }
    return nil
end

--keys this copy already handled, so a slow delete is not applied twice.
local g_triggerInputsSeen = {}

local function ProcessTriggerInputs()
    if mod.unloaded or not dmhub.inGame or not dmhub.isDMOrPlayerHost then
        return
    end
    local doc = mod:GetDocumentSnapshot(DOC_TRIGGER_INPUTS)
    local inputs = {}
    for key, input in pairs(doc.data) do
        if not g_triggerInputsSeen[key] and type(input) == "table" then
            g_triggerInputsSeen[key] = true
            inputs[#inputs + 1] = { key = key, input = input }
        end
    end
    if #inputs == 0 then
        return
    end
    table.sort(inputs, function(a, b)
        return (tonumber(a.input.seq) or 0) < (tonumber(b.input.seq) or 0)
    end)
    for _, entry in ipairs(inputs) do
        local refused = ApplyTriggerInput(entry.input)
        if refused ~= nil then
            print("PhoneRolls: trigger input refused:", refused)
        end
    end
    doc:BeginChange()
    for _, entry in ipairs(inputs) do
        doc.data[entry.key] = nil
    end
    doc:CompleteChange("Phone trigger answers", { undoable = false })
end

--An action the phone starts is answered (status written) and kept this long
--so the phone sees the answer.
local ACTION_KEEP_MS = 60000

--Starts one phone action; returns why it was refused, or nil.
---@param input table
---@return string|nil
local function StartAction(input)
    local at = tonumber(input.at)
    if at == nil or math.abs(NowMs() - at) > TRIGGER_INPUT_FRESH_MS then
        return "stale"
    end
    local token = type(input.charid) == "string" and dmhub.GetTokenById(input.charid) or nil
    if token == nil or not token.valid or type(input.userid) ~= "string" then
        return "no token"
    end
    if token.ownerId ~= input.userid and token.ownerId ~= "PARTY" then
        return "not owner"
    end
    --the roll card must reach the phone, or the test would wait on this screen.
    if PhoneRolls.PhonePlayerFor(token.properties) ~= input.userid then
        return "no phone"
    end
    if input.kind ~= "test" then
        return "bad kind"
    end

    if type(input.attr) == "string" then
        if creature.attributesInfo[input.attr] == nil then
            return "no characteristic"
        end
        token.properties:ShowCharacteristicRollDialog(input.attr)
        return nil
    end

    --a skill test, as the hero card rolls one (HeroCardBack.lua RollSkillTest).
    local skill = type(input.skill) == "string" and dmhub.GetTable(Skill.tableName)[input.skill] or nil
    if skill == nil then
        return "no skill"
    end
    local characteristics = {}
    if skill.attribute ~= nil and creature.attributesInfo[skill.attribute] ~= nil then
        characteristics[skill.attribute] = true
    else
        for id, _ in pairs(creature.attributesInfo) do
            characteristics[id] = true
        end
    end
    local title = skill.name .. " Test"
    if rawget(_G, "UIText") ~= nil then
        title = UIText.T("herocard.back.skill_test", { skill = skill.name })
    end
    token.properties:RollCustomPowerTableTest(title, characteristics, { input.skill },
        { "Tier 1 Result", "Tier 2 Result", "Tier 3 Result" })
    return nil
end

--keys this copy already started, so a slow status write is not run twice.
local g_actionsSeen = {}

local function ProcessActions()
    if mod.unloaded or not dmhub.inGame or not dmhub.isDMOrPlayerHost then
        return
    end
    local doc = mod:GetDocumentSnapshot(DOC_ACTIONS)
    local now = NowMs()
    local fresh = {}
    local old = {}
    for key, input in pairs(doc.data) do
        if type(input) ~= "table" then
            old[#old + 1] = key
        elseif input.status ~= nil then
            local doneAt = tonumber(input.doneAt)
            if doneAt == nil or now - doneAt > ACTION_KEEP_MS then
                old[#old + 1] = key
            end
        elseif not g_actionsSeen[key] then
            g_actionsSeen[key] = true
            fresh[#fresh + 1] = { key = key, input = input }
        end
    end
    if #fresh == 0 and #old == 0 then
        return
    end
    table.sort(fresh, function(a, b)
        return (tonumber(a.input.seq) or 0) < (tonumber(b.input.seq) or 0)
    end)
    local results = {}
    for _, entry in ipairs(fresh) do
        local ok, refused = pcall(StartAction, entry.input)
        if not ok then
            print("PhoneRolls: action failed:", refused)
            refused = "error"
        elseif refused ~= nil then
            print("PhoneRolls: action refused:", refused)
        end
        results[#results + 1] = { key = entry.key, refused = refused }
    end
    doc:BeginChange()
    for _, key in ipairs(old) do
        doc.data[key] = nil
    end
    for _, result in ipairs(results) do
        local entry = doc.data[result.key]
        if type(entry) == "table" then
            entry.status = cond(result.refused == nil, "started", "failed")
            entry.reason = result.refused
            entry.doneAt = now
        end
    end
    doc:CompleteChange("Phone actions", { undoable = false })
end

--A hidden panel in the game HUD that applies phone trigger answers and starts
--phone actions.
---@return Panel
function PhoneRolls.TriggerListenerPanel()
    return gui.Panel{
        floating = true,
        width = 0,
        height = 0,
        interactable = false,
        monitorGame = mod:GetDocumentPath(DOC_TRIGGER_INPUTS),
        refreshGame = function(element)
            ProcessTriggerInputs()
        end,
        children = {
            gui.Panel{
                floating = true,
                width = 0,
                height = 0,
                interactable = false,
                monitorGame = mod:GetDocumentPath(DOC_ACTIONS),
                refreshGame = function(element)
                    ProcessActions()
                end,
            },
        },
    }
end

local function EnsureLink()
    if mod.unloaded or not dmhub.inGame or not dmhub.isDMOrPlayerHost then
        return
    end
    local doc = mod:GetDocumentSnapshot(DOC_LINK)
    if doc.data.version == 1 then
        return
    end
    doc:BeginChange()
    doc.data.version = 1
    doc:CompleteChange("Phone link", { undoable = false })
end

dmhub.RegisterEventHandler("EnterGame", function()
    EnsureLink()
end)
if dmhub.inGame then
    EnsureLink()
end
