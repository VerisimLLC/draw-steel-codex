--Run from the codex root: lua tests/trigger_shift_warning_test.lua
--The red "cannot shift" note on a trigger prompt card: shown only when the
--prompt's action would shift the card's OWNER and the owner can't shift.
--Fixtures mirror data/objectTables/standardabilities/shift.yaml, ally-shift.yaml,
--shift-ignore-difficult-terrain.yaml and the Vanguard's Parry.

local file = assert(io.open("Draw Steel Core Rules/MCDMModifyTriggers.lua", "r"))
local source = file:read("*a"):gsub("\r\n", "\n")
file:close()
local start = assert(source:find("--Trigger shift warning: does accepting", 1, true))
local finish = assert(source:find("--End trigger shift warning.", start, true))

local checks = 0
local function check(value, message) assert(value, message); checks = checks + 1 end

local function try_get(self, key, default)
    local value = rawget(self, key)
    if value == nil then return default end
    return value
end

--Game objects: plain tables with try_get, like the engine's game types.
local function obj(fields)
    fields.try_get = try_get
    return fields
end
local function invoke(fields)
    fields.typeName = "ActivatedAbilityInvokeAbilityBehavior"
    fields.applyto = fields.applyto or "targets"
    fields.CastsAsCustom = function(self) return self.abilityType == "custom" end
    fields.HeldAbility = function(self) return rawget(self, "customAbility") end
    return obj(fields)
end
local function relocate(movementType)
    return obj{typeName = "ActivatedAbilityRelocateCreatureBehavior", movementType = movementType}
end

local SHIFT_ID = "shift"
local standard = {
    [SHIFT_ID] = obj{name = "Shift", targetType = "emptyspace", behaviors = {relocate("shift")}},
    allyshift = obj{name = "Ally Shift", targetType = "target", behaviors = {invoke{abilityType = "standard", standardAbility = SHIFT_ID}}},
    shiftignore = obj{name = "Shift ignore Difficult Terrain", targetType = "emptyspace", behaviors = {
        obj{typeName = "ActivatedAbilityApplyAbilityDurationEffect", applyto = "caster"},
        relocate("shift"),
    }},
    teleport = obj{name = "Teleport", targetType = "emptyspace", behaviors = {relocate("teleport")}},
}
--A cycle: invokes itself with applyto caster.
standard.loop = obj{name = "Loop", targetType = "self", behaviors = {invoke{abilityType = "standard", standardAbility = "loop"}}}

--Engine globals are set with rawset so LuaLS does not read these fakes as
--their real types across the codex.
local function stub(name, value) rawset(_G, name, value) end
stub("MCDMUtils", {GetStandardAbility = function(id) return standard[id] end})
stub("dmhub", {LookupToken = function(c) return c._token end})
stub("creature", {GetTokenDescription = function(token) return token.name end})
stub("ActiveTrigger", {})
stub("ActivatedAbility", {})

--Locals the extracted section reads from earlier in the file.
local triggeredAbilities = {}
stub("FindTriggeredAbilityForPrompt", function(c, guid, name)
    for _,ability in ipairs(triggeredAbilities) do
        if guid and ability.guid == guid then return ability end
    end
    return nil
end)
stub("FindNamedAbility", function(c, name) return nil end)

assert(load(source:sub(start, finish - 1)))()

local reason = "Difficult Terrain" ---@type string|nil
local owner = {ShiftBlockedReason = function() return reason end, _token = {name = "Tactician"}}

local function prompt(fields)
    fields.powerRollModifier = fields.powerRollModifier or false
    fields.invocation = fields.invocation or false
    fields.abilityGuid = fields.abilityGuid or false
    fields.abilityName = fields.abilityName or false
    fields.ShiftBlockedWarning = ActiveTrigger.ShiftBlockedWarning
    return obj(fields)
end
local function powerRollTrigger(triggerBefore)
    return obj{powerRollModifier = obj{hasTriggerBefore = true, triggerBefore = triggerBefore}}
end

local WARNING = "Tactician cannot shift (Difficult Terrain)."

--Parry: the trigger-before ability targets self and invokes the standard Shift.
local parryBefore = obj{targetType = "self", behaviors = {invoke{abilityType = "standard", standardAbility = SHIFT_ID}}}
local parry = prompt{powerRollModifier = powerRollTrigger(parryBefore)}
check(parry:ShiftBlockedWarning(owner) == WARNING, "Parry while stuck: warns")

reason = nil
check(parry:ShiftBlockedWarning(owner) == nil, "Parry on open ground: no warning")
reason = "Slowed"
check(parry:ShiftBlockedWarning(owner) == "Tactician cannot shift (Slowed).", "Parry while Slowed: names the condition")
reason = "Difficult Terrain"

--Off the map there is no name to give.
local offMapOwner = {ShiftBlockedReason = function() return "Difficult Terrain" end}
check(parry:ShiftBlockedWarning(offMapOwner) == "This creature cannot shift (Difficult Terrain).", "no token: generic name")

--hasTriggerBefore off: the before-ability never runs.
local parryOff = prompt{powerRollModifier = obj{powerRollModifier = obj{hasTriggerBefore = false, triggerBefore = parryBefore}}}
check(parryOff:ShiftBlockedWarning(owner) == nil, "trigger-before switched off: no warning")

--A TriggeredAbility that shifts an ally (targets cast the invoke): not the owner.
local allyShiftTrigger = obj{guid = "g-ally", targetType = "target", behaviors = {invoke{abilityType = "standard", standardAbility = "allyshift"}}}
--A TriggeredAbility that shifts its own caster through applyto caster.
local selfShiftTrigger = obj{guid = "g-self", targetType = "target", behaviors = {invoke{abilityType = "standard", standardAbility = SHIFT_ID, applyto = "caster"}}}
--A damage-only TriggeredAbility.
local damageTrigger = obj{guid = "g-dmg", targetType = "target", behaviors = {obj{typeName = "ActivatedAbilityDamageBehavior"}}}
--A shift that first grants the caster a way through difficult terrain.
local shiftIgnoreTrigger = obj{guid = "g-ignore", targetType = "self", behaviors = {invoke{abilityType = "standard", standardAbility = "shiftignore"}}}
--Custom invoke holding its own shift.
local customTrigger = obj{guid = "g-custom", targetType = "self", behaviors = {invoke{abilityType = "custom", customAbility = obj{targetType = "self", behaviors = {relocate("shift")}}}}}
triggeredAbilities = {allyShiftTrigger, selfShiftTrigger, damageTrigger, shiftIgnoreTrigger, customTrigger,
    obj{guid = "g-loop", targetType = "self", behaviors = {invoke{abilityType = "standard", standardAbility = "loop"}}},
    obj{guid = "g-teleport", targetType = "self", behaviors = {invoke{abilityType = "standard", standardAbility = "teleport"}}},
}

check(prompt{abilityGuid = "g-ally"}:ShiftBlockedWarning(owner) == nil, "shifting an ally: no warning for the owner")
check(prompt{abilityGuid = "g-self"}:ShiftBlockedWarning(owner) == WARNING, "invoke applied to the caster: warns")
check(prompt{abilityGuid = "g-dmg"}:ShiftBlockedWarning(owner) == nil, "no shift: no warning")
check(prompt{abilityGuid = "g-ignore"}:ShiftBlockedWarning(owner) == nil, "shift after a caster effect: no warning")
check(prompt{abilityGuid = "g-custom"}:ShiftBlockedWarning(owner) == WARNING, "custom invoke holding a shift: warns")
check(prompt{abilityGuid = "g-loop"}:ShiftBlockedWarning(owner) == nil, "invoke cycle: ends, no warning")
check(prompt{abilityGuid = "g-teleport"}:ShiftBlockedWarning(owner) == nil, "teleport is not a shift")
check(prompt{abilityGuid = "missing"}:ShiftBlockedWarning(owner) == nil, "ability not found: no warning")

--Multi-mode trigger: each mode card is checked on its own. SkippedInMode and
--SwitchModes mirror ActivatedAbility.lua.
local function SkippedInMode(self, ability, mode)
    local modes = rawget(self, "modesSelected")
    if not ability.multipleModes or modes == nil or #modes == 0 then return false end
    for _,m in ipairs(modes) do if m == mode then return false end end
    return true
end
local function SwitchModes(self, mode)
    local entry = self.modeList[mode]
    if entry == nil or not entry.hasAbility then return self end
    return entry.variation
end
local function modeBehavior(behavior, modes)
    behavior.modesSelected = modes
    behavior.SkippedInMode = SkippedInMode
    return behavior
end
local shiftVariation = obj{targetType = "self", multipleModes = true, behaviors = {
    modeBehavior(invoke{abilityType = "standard", standardAbility = SHIFT_ID, applyto = "caster"}, {}),
}}
--Mode 1 strikes, mode 2 shifts (behavior ticked for mode 2 only), mode 3 is a
--variation that shifts, mode 4 runs every behavior (none ticked for a mode).
local modalTrigger = obj{guid = "g-modal", targetType = "target", multipleModes = true, SwitchModes = SwitchModes,
    modeList = {{}, {}, {hasAbility = true, variation = shiftVariation}, {}},
    behaviors = {
        modeBehavior(obj{typeName = "ActivatedAbilityDamageBehavior"}, {1}),
        modeBehavior(invoke{abilityType = "standard", standardAbility = SHIFT_ID, applyto = "caster"}, {2}),
    }}
triggeredAbilities[#triggeredAbilities+1] = modalTrigger
local modal = prompt{abilityGuid = "g-modal"}
check(modal:ShiftBlockedWarning(owner, 1) == nil, "mode that only strikes: no warning")
check(modal:ShiftBlockedWarning(owner, 2) == WARNING, "mode whose shift is ticked for it: warns")
check(modal:ShiftBlockedWarning(owner, 3) == WARNING, "mode variation that shifts: warns")
check(modal:ShiftBlockedWarning(owner) == WARNING, "no mode given: any shifting mode warns")

local strikeOnly = obj{guid = "g-modal2", targetType = "target", multipleModes = true, SwitchModes = SwitchModes,
    modeList = {{}, {}},
    behaviors = {
        modeBehavior(obj{typeName = "ActivatedAbilityDamageBehavior"}, {}),
        modeBehavior(invoke{abilityType = "standard", standardAbility = SHIFT_ID, applyto = "caster"}, {2}),
    }}
triggeredAbilities[#triggeredAbilities+1] = strikeOnly
check(prompt{abilityGuid = "g-modal2"}:ShiftBlockedWarning(owner, 1) == nil, "untagged strike, shift only in mode 2: mode 1 clear")
check(prompt{abilityGuid = "g-modal2"}:ShiftBlockedWarning(owner, 2) == WARNING, "untagged strike, shift only in mode 2: mode 2 warns")

--The ability card's "Cannot shift" banner asks the same question of an ability.
check(ActivatedAbility.ShiftsCaster(standard[SHIFT_ID], owner), "card: Shift shifts its caster")
check(not ActivatedAbility.ShiftsCaster(standard.allyshift, owner), "card: Ally Shift moves someone else")
check(not ActivatedAbility.ShiftsCaster(standard.teleport, owner), "card: Teleport is not a shift")

--An invocation card is cast by the creature it sits on (the ally Ally Shift moves).
local card = prompt{invocation = obj{abilityType = "standard", standardAbility = SHIFT_ID}}
check(card:ShiftBlockedWarning(owner) == WARNING, "invocation card to shift: warns its owner")

--A lookup that raises gives nil, never an error.
local broken = prompt{abilityGuid = "g-self"}
local brokenOwner = {ShiftBlockedReason = function() error("boom") end}
local realPrint = print
stub("print", function() end)
check(broken:ShiftBlockedWarning(brokenOwner) == nil, "errors are swallowed")
stub("print", realPrint)
check(broken:ShiftBlockedWarning(nil) == nil, "no creature: no warning")

print(string.format("trigger_shift_warning_test: %d checks passed", checks))
