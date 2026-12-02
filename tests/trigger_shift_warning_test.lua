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

MCDMUtils = {GetStandardAbility = function(id) return standard[id] end}
ActiveTrigger = {}

--Locals the extracted section reads from earlier in the file.
local triggeredAbilities = {}
function FindTriggeredAbilityForPrompt(c, guid, name)
    for _,ability in ipairs(triggeredAbilities) do
        if guid and ability.guid == guid then return ability end
    end
    return nil
end
function FindNamedAbility(c, name) return nil end

assert(load(source:sub(start, finish - 1)))()

local reason = "standing in difficult terrain" ---@type string|nil
local owner = {ShiftBlockedReason = function() return reason end}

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

local WARNING = "This creature cannot shift (standing in difficult terrain)."

--Parry: the trigger-before ability targets self and invokes the standard Shift.
local parryBefore = obj{targetType = "self", behaviors = {invoke{abilityType = "standard", standardAbility = SHIFT_ID}}}
local parry = prompt{powerRollModifier = powerRollTrigger(parryBefore)}
check(parry:ShiftBlockedWarning(owner) == WARNING, "Parry while stuck: warns")

reason = nil
check(parry:ShiftBlockedWarning(owner) == nil, "Parry on open ground: no warning")
reason = "Slowed"
check(parry:ShiftBlockedWarning(owner) == "This creature cannot shift (Slowed).", "Parry while Slowed: names the condition")
reason = "standing in difficult terrain"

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

--An invocation card is cast by the creature it sits on (the ally Ally Shift moves).
local card = prompt{invocation = obj{abilityType = "standard", standardAbility = SHIFT_ID}}
check(card:ShiftBlockedWarning(owner) == WARNING, "invocation card to shift: warns its owner")

--A lookup that raises gives nil, never an error.
local broken = prompt{abilityGuid = "g-self"}
local brokenOwner = {ShiftBlockedReason = function() error("boom") end}
local realPrint = print
print = function() end
check(broken:ShiftBlockedWarning(brokenOwner) == nil, "errors are swallowed")
print = realPrint
check(broken:ShiftBlockedWarning(nil) == nil, "no creature: no warning")

print(string.format("trigger_shift_warning_test: %d checks passed", checks))
