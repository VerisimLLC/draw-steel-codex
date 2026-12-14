local mod = dmhub.GetModLoading()

--Regex for the optional damage type between a tier's amount and "damage":
--one type ("5 fire damage") or a choice of types ("23 cold, fire, or sonic
--damage", an "or" choice group; see ParseOrGroups). One capture group.
local g_tierDamageTypes = "([a-zA-Z]+(?:(?:,\\s*[a-zA-Z]+)*,?\\s+or\\s+[a-zA-Z]+)?\\s+)?"

CharacterModifier.DeregisterType("d20")

CharacterModifier.displayCondition = ""

-- Optional coordination metadata for modifiers chosen after the dice land.
-- An empty group preserves the ordinary independent-checkbox behavior. Mods
-- that share a non-empty group behave as a single choice. Despite the name, the
-- group works the same way for options chosen before the roll: a pre-roll option
-- clears only pre-roll peers, an after-roll option only after-roll peers. consumeOncePerRoll
-- prevents a modifier copied across several targets from billing once per
-- target; it is deliberately opt-in so existing Draw Steel modifiers retain
-- their current semantics.
CharacterModifier.afterRollExclusiveGroup = ""
CharacterModifier.consumeOncePerRoll = false

-- The name of another roll-dialog option this one follows: ticking or unticking
-- that option does the same to this one, which can still be changed on its own.
CharacterModifier.ticksWith = ""

local g_powerRollTypes = {
    {
        id = "all",
        text = "All Our Power Rolls",
    },
    {
        id = "ability_power_roll",
        text = "Ability Rolls",
    },
    {
        id = "test_power_roll",
        text = "Tests",
    },
        {
        id = "opposed_power_roll",
        text = "Opposed Tests",
    },
    {
        id = "resistance_power_roll",
        text = "Resistance Rolls",
    },
    {
        id = "project_roll",
        text = "Project Roll",
    },
    {
        id = "fishing_roll",
        text = "Fishing Roll",
    },
    {
        id = "enemy_ability_power_roll",
        text = "Enemy Ability Rolls vs Us",
    },
}

--Resolves the value of the characteristic used for a power roll, or nil when
--the roll uses no characteristic (so callers leave the GoblinScript symbol
--absent). Tests and resistance rolls carry the characteristic id directly in
--options.attribute; ability rolls keep their characteristic in the roll formula
--(e.g. "2d10 + Reason"), resolved via the ability itself.
local function ResolveRollCharacteristic(creature, options)
    local attrid = options.attribute
    if attrid ~= nil and attrid ~= "none" then
        return creature:AttributeMod(attrid)
    end
    if options.ability ~= nil and options.ability.GetRollCharacteristicValue ~= nil then
        return options.ability:GetRollCharacteristicValue(creature)
    end
    return nil
end

--A damageTypeMappings value may be a plain string (legacy: one destination
--type) or a list of strings (the user picks one at roll time). Returns the
--value normalized to a list of destination damage types.
--- @param value string|string[]
--- @return string[]
function CharacterModifier.DamageMappingDestinations(value)
    if type(value) == "table" then
        return value
    end
    return {value}
end

--Resolves which destination damage type a mapping should convert to, taking
--into account any roll-time choice stored on this modifier instance (set by
--the roll dialog's badge dropdown). Falls back to the first destination.
--- @param source string
--- @param value string|string[]
--- @return string
function CharacterModifier:ResolveDamageMappingDestination(source, value)
    local dests = CharacterModifier.DamageMappingDestinations(value)
    if #dests <= 1 then
        return dests[1]
    end

    local choices = self:try_get("_tmp_damageTypeChoices")
    if choices ~= nil then
        for _,d in ipairs(dests) do
            if d == choices[source] then
                return d
            end
        end
    end

    return dests[1]
end

--- Stores the roll-time pick for a modifier with addTextChoices (a method so the field is declared on the class).
--- @param chosen string
function CharacterModifier:SetAddTextChoice(chosen)
    self._tmp_addTextChoice = chosen
end

--- Copies the player's dropdown choices in the roll dialog (which damage type to convert to,
--- which text option to add) from another copy of this same modifier. The roll dialog rebuilds
--- some modifiers every time it recalculates, such as a trigger's additional cost option, and
--- without this the player's choice would reset to the first option.
--- @param other CharacterModifier
function CharacterModifier:CopyRollTimeChoicesFrom(other)
    local damageTypeChoices = other:try_get("_tmp_damageTypeChoices")
    if damageTypeChoices ~= nil then
        self._tmp_damageTypeChoices = table.shallow_copy(damageTypeChoices)
    end
    local addTextChoice = other:try_get("_tmp_addTextChoice")
    if addTextChoice ~= nil then
        self:SetAddTextChoice(addTextChoice)
    end
end

--- The addText option currently picked for a modifier that has addTextChoices (first choice by default).
--- @param modifier CharacterModifier
--- @return string
function CharacterModifier.ResolveAddTextChoice(modifier)
    local choices = modifier:try_get("addTextChoices", {})
    local picked = modifier:try_get("_tmp_addTextChoice")
    for _,c in ipairs(choices) do
        if c == picked then
            return c
        end
    end
    return choices[1] or ""
end

local function RollTypeMatches(modifier, rollType, options)
    if modifier.rollType == "all" and rollType ~= "enemy_ability_power_roll" then
        return true
    end

    if rollType ~= modifier.rollType then
        return false
    end

    --Only apply "Enemy Ability Rolls vs Us" to harmful abilities:
    --the caster must not be a friend of the target.
    if rollType == "enemy_ability_power_roll" and options ~= nil and options.caster ~= nil and options.target ~= nil then
        local casterToken = dmhub.LookupToken(options.caster)
        local targetToken = dmhub.LookupToken(options.target)
        if casterToken ~= nil and targetToken ~= nil and casterToken:IsFriend(targetToken) then
            return false
        end
    end

    return true
end

--- True when the modifier is one of the rolled ability's own options: it comes from a
--- Modify Power Roll behavior on that ability (Blood for Blood!, Star Solo's sonic damage).
--- The ability's own text offers these to whoever uses it, so they are the roller's choice.
--- @param modifier CharacterModifier
--- @param ability nil|ActivatedAbility the ability being rolled (options.ability).
--- @return boolean
local function IsOptionOfRolledAbility(modifier, ability)
    if ability == nil then
        return false
    end
    local guid = modifier:try_get("guid")
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityModifyPowerRollBehavior" then
            local option = behavior:try_get("modifier")
            --Match by guid too: the ability being cast can be a copy of the one
            --that supplied the modifier.
            if option ~= nil and (option == modifier or (guid ~= nil and option:try_get("guid") == guid)) then
                return true
            end
        end
    end
    return false
end


CharacterModifier.RegisterType('power', "Modify Power Rolls")

--Something like Shift 2/3/4 will become {"Shift 2", "Shift 3", "Shift 4}
local function BreakTextIntoTiers(text)

    --first handle the possibility of something like No Effect // Taunted (EoT) // Dazed (EoE)
    local match = regex.MatchGroups(text, "^(?<tier1>.*?)(\\s*//\\s*)(?<tier2>.*?)(\\s*//\\s*)(?<tier3>.*)$")
    if match ~= nil then
        return { match.tier1, match.tier2, match.tier3 }
    end

    local result = {"", "", ""}
    local pattern = "^(?<prefix>.*?)(?<tier1>\\d+)/(?<tier2>\\d+)/(?<tier3>\\d+)(?<postfix>.*)$"
    local match = regex.MatchGroups(text, pattern)

    while match ~= nil do

        result[1] = result[1] .. match.prefix .. match.tier1
        result[2] = result[2] .. match.prefix .. match.tier2
        result[3] = result[3] .. match.prefix .. match.tier3

        text = match.postfix
        match = regex.MatchGroups(text, pattern)
    end

    result[1] = result[1] .. text
    result[2] = result[2] .. text
    result[3] = result[3] .. text

    return result
end

local AppendTieredText
AppendTieredText = function(tieredText, text)
    text = trim(text)
    if text == "" then
        return tieredText
    end

    local entries = string.split(text, ";")
    if entries ~= nil and #entries > 1 then
        for _,entry in ipairs(entries) do
            tieredText = AppendTieredText(tieredText, trim(entry))
        end

        return tieredText
    end

    local damageMatch = regex.MatchGroups(text, "^(?<damage>\\+?-?\\d+)\\s+(?<damageType>[a-zA-Z]+\\s+)?damage$")
    if damageMatch ~= nil then
        if damageMatch.damageType ~= nil then
            local damageType = trim(damageMatch.damageType)
            local existingDamageMatch = regex.MatchGroups(tieredText, "(?<prefix>.*?)(?<damage>\\+?-?\\d+)\\s+" .. damageType .. "damage(?<suffix>.*)$")
            if existingDamageMatch ~= nil then
                local totalDamage = tonumber(existingDamageMatch.damage) + tonumber(damageMatch.damage)
                return string.format("%s%d %s damage%s", existingDamageMatch.prefix, totalDamage, damageType, existingDamageMatch.suffix)
            end
        else
            local existingDamageMatch = regex.MatchGroups(tieredText, "(?<prefix>.*?)(?<damage>\\+?-?\\d+)\\s+damage(?<suffix>.*)$")
            if existingDamageMatch ~= nil then
                local totalDamage = tonumber(existingDamageMatch.damage) + tonumber(damageMatch.damage)
                return string.format("%s%d damage%s", existingDamageMatch.prefix, totalDamage, existingDamageMatch.suffix)
            end
        end
    end

    return string.format("%s; %s", tieredText, text)
end

local g_powerRollsAbilityAdditionalSymbols = {
	ability = {
		name = "Ability",
		type = "ability",
		desc = "The ability being used for this roll.",
	},
	target = {
		name = "Target",
		type = "creature",
		desc = "The creature that is being targeted with this ability.",
	},
    caster = {
		name = "Caster",
		type = "creature",
		desc = "The creature that is casting the ability.",
	},
}

local g_powerRollSymbols = DeepCopy(CharacterModifier.defaultHelpSymbols)
for k,v in pairs(g_powerRollsAbilityAdditionalSymbols) do
    g_powerRollSymbols[k] = v
end

--Edges and banes a power-roll modifier adds by itself, by modtype. Only the plain adders
--are listed: their share of a roll's tally can be taken back out exactly.
local g_ownRollCountByModtype = {
    edge = {edges = 1, banes = 0},
    double_edge = {edges = 2, banes = 0},
    bane = {edges = 0, banes = 1},
    double_bane = {edges = 0, banes = 2},
}

--The roll requirements that read the roll's edge/bane tally.
local g_edgeBaneRequirements = {
    bane = true, doublebane = true, edge = true, doubleedge = true, nobane = true, noedge = true,
}

--True for a power-roll modifier whose requirement reads the roll's edge/bane tally.
---@param modifier CharacterModifier
---@return boolean
local function HasEdgeBaneRequirement(modifier)
    return modifier:try_get("behavior") == "power" and g_edgeBaneRequirements[modifier:try_get("rollRequirement", "none")] == true
end

--- A modifier that adds its own edge or bane and has an edge/bane roll requirement
--- (e.g. Convocation of Quartz: "takes a bane if it doesn't already have a bane") has
--- that requirement judged on the roll WITHOUT its own edge/bane. Returns what it adds,
--- or nil when that rule does not apply to this modifier.
--- @return nil|{edges: integer, banes: integer}
function CharacterModifier:RollRequirementOwnContribution()
    if not HasEdgeBaneRequirement(self) then
        return nil
    end
    return g_ownRollCountByModtype[self:try_get("modtype", "none")]
end

--- True when this modifier removes, converts or ignores the very edges or banes its own
--- requirement reads (Memonek Keeper of Order: "Remove Bane", needs a bane). Its check sees
--- the roll after its own effect, so applying it can make its own check fail. It must not start a
--- rebuild of the roll (RollRequirementChangedModifiers), and a rebuild started by another
--- modifier keeps its effect in the rebuilt roll (KeepSelfJudgingModifiersOn).
--- @return boolean
function CharacterModifier:RollRequirementJudgesOwnEffect()
    if not HasEdgeBaneRequirement(self) then
        return false
    end
    local modType = ActivatedAbilityPowerRollBehavior.s_modificationTypesById[self:try_get("modtype", "none")]
    return modType ~= nil and (modType.remove_edge or modType.remove_bane or modType.ignore_edges or modType.ignore_banes) == true
end

--- Call just before a roll dialog rebuilds its roll after the requirement check. Turns
--- each self-judging modifier in `enabled` (the entries that were on when the pass began)
--- back on. Its failure may be caused by its own effect alone, so the rebuild applies that
--- effect again. The rebuild's own check usually turns it off afterwards; the rebuilt text
--- and active list keep the effect.
--- @param enabled table[] the enabled modifier entries the pass started with
function CharacterModifier.KeepSelfJudgingModifiersOn(enabled)
    for _,entry in ipairs(enabled) do
        if entry.modifier ~= nil and entry.modifier:RollRequirementJudgesOwnEffect() then
            entry.failsRequirement = nil
            if entry.override == false then
                entry.override = true
            end
        end
    end
end

--- The roll dialogs build the roll text and the list of active modifiers first, and check
--- roll requirements after. If the check turned a modifier on or off, both are stale and
--- must be built again: the text may count that modifier's edge or bane, and the active
--- list decides which modifiers' costs are paid when the roll is accepted (and what History
--- shows, such as the damage type a surge dealt). A modifier whose requirement judges its own
--- effect (RollRequirementJudgesOwnEffect) is not counted: applying it can make its own
--- check fail, so counting it could rebuild on every pass.
--- @param before table[] the enabled modifier entries the roll text was built from
--- @param after table[] the enabled modifier entries after the requirement check
--- @return boolean
function CharacterModifier.RollRequirementChangedModifiers(before, after)
    local function Collect(entries)
        local result = {}
        for _,entry in ipairs(entries) do
            if entry.modifier ~= nil and not entry.modifier:RollRequirementJudgesOwnEffect() then
                result[entry] = true
            end
        end
        return result
    end

    local enabledBefore = Collect(before)
    local enabledAfter = Collect(after)
    for entry,_ in pairs(enabledBefore) do
        if not enabledAfter[entry] then
            return true
        end
    end
    for entry,_ in pairs(enabledAfter) do
        if not enabledBefore[entry] then
            return true
        end
    end
    return false
end

function CharacterModifier:CheckRollRequirement(rollInfo, enabledModifiers, rollProperties)
    local requirement = self:try_get("rollRequirement", "none")
    if requirement == "none" then
        return true
    end

    local edges = rollInfo.boons or 0
    local banes = rollInfo.banes or 0

    --While this modifier is on, its own edge/bane is already in rollInfo. Take it back out
    --so the requirement sees the roll as it was without it; otherwise "nobane" would always
    --fail on the bane this modifier just added, and the modifier would switch itself off.
    local own = self:RollRequirementOwnContribution()
    if own ~= nil then
        for _,entry in ipairs(enabledModifiers or {}) do
            if entry.modifier == self then
                edges = math.max(0, edges - own.edges)
                banes = math.max(0, banes - own.banes)
                break
            end
        end
    end

    if requirement == "bane" then
        return banes > edges and edges < 2
    elseif requirement == "doublebane" then
        return banes >= 2 and edges <= 0
    elseif requirement == "edge" then
        return edges > banes and banes < 2
    elseif requirement == "doubleedge" then
        return edges >= 2 and banes <= 0
    elseif requirement == "nobane" then
        --Edges and banes cancel one for one, so "no bane" means the NET result is not a bane
        --(1 edge + 1 bane is a normal roll). Same cancellation as the "bane" case above.
        return not (banes > edges and edges < 2)
    elseif requirement == "noedge" then
        return not (edges > banes and banes < 2)
    elseif requirement == "skilled" or requirement == "unskilled" then
        local hasSkill = false
        for _,mod in ipairs(enabledModifiers) do
            if mod.modifier and mod.modifier.name == "Skilled" then
                hasSkill = true
                break
            end
        end

        if requirement == "skilled" then
            return hasSkill
        else
            return not hasSkill
        end
    elseif requirement == "surges" then
        if rollProperties:try_get("surges", 0) > 0 then
            return true
        else
            for _, target in ipairs(rollProperties:try_get("multitargets", {})) do
                if target and target.surges and target.surges > 0 then
                    return true
                end
            end
            return false
        end
    end

    return true
end

--A test that names no skill (a characteristic clicked on the character panel, or
--a Director's request with no skill picked) cannot know whether a skill applies,
--so its Skilled chip is the roller's call. Flag it so the Timeline roller still
--offers it as a toggle under Strictly Enforce Rolls instead of hiding it.
--- @param modifiers table[] entries as creature:GetModifiersForPowerRoll returns them.
function CharacterModifier.MarkSkilledRollerDecides(modifiers)
    for _,entry in ipairs(modifiers) do
        if entry.modifier ~= nil and entry.modifier.name == "Skilled" then
            entry.rollerDecides = true
        end
    end
end

--A hero's power-roll trigger accepted on a Monster AI roll (e.g. In All This
--Confusion on a monster's strike) resolves its custom trigger only after the
--monster's cast ends, so no event marks it as a reaction the AI must wait on.
--This marks it at roll-confirm, while the AI's activity is still in flight on
--this client (only the AI host has one), and returns the ids, or nil when no
--AI is acting or the trigger's owner is not a player's hero.
--- @param token CharacterToken|nil The trigger's owner.
--- @param modifier CharacterModifier The power modifier carrying the custom trigger.
--- @return string|nil activityId
--- @return string|nil reactionId
local function BeginRollTriggerAIReaction(token, modifier)
    local activityId = creature.GetAIActivityInProgress()
    if activityId == nil or token == nil or not token.valid or not token.playerControlled then
        return nil, nil
    end

    local reactionId = dmhub.GenerateGuid()
    local abilityName = modifier:try_get("name")
    if type(abilityName) ~= "string" or abilityName == "" then
        local customTrigger = modifier:try_get("customTrigger")
        abilityName = customTrigger ~= nil and customTrigger.name or nil
    end
    --"resolving": the player already chose on the roll, so there is no prompt
    --card for the AI to match the marker to.
    token.properties:BeginPendingAIActivityReaction(activityId, reactionId, abilityName, "resolving")
    return activityId, reactionId
end

--How far each creature would have been force moved before a modifier
--negated it, by charid. Filled in during the cast and handed to the
--modifier's custom trigger once the cast is done.
local g_negatedForcedMovement = {}

--- Called by the forced movement rule when it skips a negated push, pull or slide.
--- @param targetCharid string The creature that was not moved.
--- @param distance number How many squares it would have moved.
--- @param movementType string push, pull, slide, vertical_push, ...
function CharacterModifier.RecordNegatedForcedMovement(targetCharid, distance, movementType)
    local entry = g_negatedForcedMovement[targetCharid]
    if entry == nil then
        g_negatedForcedMovement[targetCharid] = { distance = distance, type = movementType }
    else
        --a second negated push, pull or slide in the same roll adds on.
        entry.distance = entry.distance + distance
    end
end

--- Removes and returns what RecordNegatedForcedMovement stored for this creature.
--- @param targetCharid nil|string
--- @return nil|{distance: number, type: string}
local function TakeNegatedForcedMovement(targetCharid)
    if targetCharid == nil then
        return nil
    end
    local entry = g_negatedForcedMovement[targetCharid]
    g_negatedForcedMovement[targetCharid] = nil
    return entry
end

--- The creature this roll modifier was applied to, or nil.
--- @param modifier CharacterModifier
--- @return nil|creature
local function AbilityTarget(modifier)
    local abilityTarget = modifier:try_get("_tmp_symbols", {}).abilitytarget
    --The roll dialog stores symbol lookup functions; calling one with "self"
    --gives back the creature.
    if type(abilityTarget) == "function" then
        abilityTarget = abilityTarget("self")
    end
    return abilityTarget
end

--- Adds up the edges (or banes) in a roll text. Each source adds its own count, so the
--- text can read "2d10 + 2 1 bane 1 bane 1 bane".
--- @param roll string
--- @param word "edge"|"bane"
--- @return integer
local function CountEdgesOrBanes(roll, word)
    local total = 0
    for count in string.gmatch(roll, "(%d+)%s+" .. word) do
        total = total + (tonumber(count) or 0)
    end
    return total
end

--- Rewrites a roll text's edges (or banes) to total `count`: the first count holds it and
--- every other count becomes 0. A text with no edge (or bane) count is left as it is.
--- @param roll string
--- @param word "edge"|"bane"
--- @param count integer
--- @return string
local function SetEdgesOrBanes(roll, word, count)
    local first = true
    local result = string.gsub(roll, "(%d+)(%s+" .. word .. ")", function(_, spaceAndWord)
        if first then
            first = false
            return tostring(count) .. spaceAndWord
        end
        return "0" .. spaceAndWord
    end)
    return result
end

--- Takes edges or banes off a roll text.
--- - ignore clears every count.
--- - remove counts at most two (a double) and then takes one, so three banes and
---   Remove Bane leave one bane, not two.
--- - convert (Bane becomes Double Edge) takes one from the full count: it replaces one
---   source's bane, so with three banes the other two still make a double bane.
--- @param roll string
--- @param word "edge"|"bane"
--- @param how "ignore"|"remove"|"convert"
--- @return string
local function TakeEdgesOrBanes(roll, word, how)
    local total = CountEdgesOrBanes(roll, word)
    if total == 0 then
        return roll
    end
    local remaining = 0
    if how == "remove" then
        remaining = math.min(total, 2) - 1
    elseif how == "convert" then
        remaining = total - 1
    end
    return SetEdgesOrBanes(roll, word, remaining)
end

--- Applies Edge becomes Bane or Bane becomes Edge (Turnabout is Fair Play) to a roll text.
--- They change the roll's final result, where each side counts at most two and edges and
--- banes cancel: a double edge becomes an edge, and a single edge becomes a bane. Bane
--- becomes Edge mirrors this. Three edges and a bane end as one edge, so they become one bane.
--- Returns nil when the final result has no edge (or bane) to change.
--- @param roll string
--- @param word "edge"|"bane" the side that is changed
--- @param becomes string what a single edge (or bane) turns into, e.g. "1 bane"
--- @return string|nil
local function TurnFinalResult(roll, word, becomes)
    local other = "edge"
    if word == "edge" then
        other = "bane"
    end
    local left = math.min(CountEdgesOrBanes(roll, word), 2) - math.min(CountEdgesOrBanes(roll, other), 2)
    if left <= 0 then
        return nil
    end
    --The other side was used up cancelling, so it goes to 0. Left in, it would count again:
    --Edge becomes Bane on three edges and a bane would give a double bane, not a bane.
    roll = SetEdgesOrBanes(roll, other, 0)
    if left == 2 then
        return SetEdgesOrBanes(roll, word, 1)
    end
    return SetEdgesOrBanes(roll, word, 0) .. " " .. becomes
end

CharacterModifier.TypeInfo.power = {

    init = function(modifier)
        modifier.rollType = "ability_power_roll"
        modifier.modtype = "none"
        modifier.activationCondition = false
        modifier.keywords = {}
    end,

    triggerOnUse = function(modifier, creature, modContext)
        if modifier:has_key("baseModifier") and (not modifier:try_get("gobefore", false)) and (not modifier:try_get("overrideBase", false)) then
            print("TRIGGER:: BASE GOES FIRST")
            CharacterModifier.TypeInfo.power.triggerOnUse(modifier.baseModifier, creature, modContext)
        end

        --Read the target now: the roll dialog installs it just before this runs.
        local negatedTargetCharid = nil
        if modifier:try_get("negateForcedMovement", false) then
            local abilityTarget = AbilityTarget(modifier)
            local targetToken = nil
            if abilityTarget ~= nil then
                targetToken = dmhub.LookupToken(abilityTarget)
            end
            if targetToken ~= nil then
                negatedTargetCharid = targetToken.charid
            end
            --forget anything left from an earlier roll before this push resolves.
            TakeNegatedForcedMovement(negatedTargetCharid)
        end

		if modifier:try_get("hasCustomTrigger", false) and modifier:has_key("customTrigger") then
            local token = dmhub.LookupToken(creature)


            --token can be nil here; the deferred trigger below handles that case.
            print("TRIGGER:: TRIGGER", token ~= nil and token.charid or nil)
            --Deferred until the casts currently resolving on this client
            --complete (see ActivatedAbility.RunWhenCastsComplete): a custom
            --trigger activated from the roll dialog (e.g. In All This
            --Confusion's teleport) resolves after the triggering ability
            --finishes (damage, forced movement), not mid-cast. Deferring here,
            --at the source, also covers the locally-controlled-target case,
            --where the invoke behavior runs ExecuteInvoke directly instead of
            --going through the (already deferred) remoteInvokes queue. It also
            --lifts the trigger's cast out of the ModifyProperties execute
            --block this runs inside (see ConsumeResource in DSRollDialog).
            local aiActivityId, aiReactionId = BeginRollTriggerAIReaction(token, modifier)
            ActivatedAbility.RunWhenCastsComplete(function()
                local negated = TakeNegatedForcedMovement(negatedTargetCharid)
                if token == nil or not token.valid then
                    return
                end
                --The contextual target types (abilitycaster / abilitytarget /
                --triggerer) resolve inside Trigger's targeting from the
                --symbols appended here; no subject resolution is needed.
                local symbols = modifier:AppendSymbols{}
                if negatedTargetCharid ~= nil then
                    --read by the new cast; see Cast.Negated Forced Movement.
                    symbols.negatedforcedmovement = negated ~= nil and negated.distance or 0
                    symbols.negatedforcedmovementtype = negated ~= nil and negated.type or ""
                end
                local argOptions = {}
                if aiActivityId ~= nil then
                    --The trigger's cast completes the marker when it finishes, and
                    --symbols.aiActivityId hands it on to anything that resolves on
                    --another machine (a runOnController invoke, a custom trigger).
                    symbols.aiActivityId = aiActivityId
                    argOptions.aiActivityId = aiActivityId
                    argOptions.aiReactionId = aiReactionId
                end
                modifier.customTrigger:Trigger(modifier, creature, symbols, nil, modContext, argOptions)

                --Release the marker when the trigger's cast never took it over:
                --a gate in Trigger stopped it, or a prompted trigger replaced it
                --with a marker of its own (the prompt card then holds the AI).
                if aiActivityId ~= nil and (argOptions.aiReactionId ~= aiReactionId
                        or not argOptions.aiReactionHandedOff) then
                    token.properties:CompletePendingAIActivityReaction(aiActivityId, aiReactionId)
                end
            end)
		elseif negatedTargetCharid ~= nil then
            --no custom trigger to pass it to; just clear it.
            ActivatedAbility.RunWhenCastsComplete(function()
                TakeNegatedForcedMovement(negatedTargetCharid)
            end)
		end

		--Arm-on-toggle (Elemental Avatar / Dragonseal): when a power modifier
		--carrying an armEffect is applied (its roll-dialog checkbox is checked),
		--apply that marker ongoing effect to the caster synchronously HERE, at
		--roll-confirm -- before the strike's damage lands. A dealdamage trigger
		--can then read the flag the marker grants and deliver on this same
		--strike. (The customTrigger above is deferred until after the cast, so
		--it is too late to gate same-strike delivery.)
		--
		--armEffectApplyTo = "target" marks the ability's TARGET instead of the
		--modifier's owner. Required whenever the creature a later trigger has to
		--identify is not the owner -- e.g. Shadow Elf Knightfell's Trick of the
		--Eye halves ONE ally's damage, so the marker has to name that ally.
		--Marking the owner there yields a global on/off flag that every damaged
		--ally in range matches, firing the redirect once per target instead of
		--once for the protected one.
		local armEffect = modifier:try_get("armEffect")
		if armEffect ~= nil then
			local armSubject = creature
			if modifier:try_get("armEffectApplyTo", "self") == "target" then
				local abilityTarget = AbilityTarget(modifier)
				if abilityTarget ~= nil then
					armSubject = abilityTarget
				end
			end

			--Duration 0 expires instantly outside combat (see
			--CharacterOngoingEffectInstance:Expired). armEffectIndefinite applies the
			--marker with no duration instead; the marker must then purge itself.
			---@type number|nil
			local armDuration = 0
			if modifier:try_get("armEffectIndefinite", false) then
				armDuration = nil
			end

			local armToken = dmhub.LookupToken(armSubject)
			if armToken ~= nil and armToken.valid then
				if armSubject == creature then
					--the owner's properties are already inside the caller's
					--ModifyProperties block (see ConsumeResource in DSRollDialog).
					armToken.properties:ApplyOngoingEffect(armEffect, armDuration, nil, {})
				else
					--a different token: needs its own ModifyProperties or the
					--mutation never uploads.
					armToken:ModifyProperties{
						description = "Arm Triggered Effect",
						undoable = false,
						execute = function()
							armToken.properties:ApplyOngoingEffect(armEffect, armDuration, nil, {})
						end,
					}
				end

				--Damage resolves in the same frame as roll-confirm, so drop the cached
				--modifier list now; otherwise the marker's own modifiers (e.g. an
				--immunity) are invisible to that damage and to its cleanup triggers.
				armToken.properties:Invalidate()
			end
		end

        if modifier:has_key("baseModifier") and (modifier:try_get("gobefore", false)) and (not modifier:try_get("overridebase", false)) then
            print("TRIGGER:: BASE GOES LAST")
            CharacterModifier.TypeInfo.power.triggerOnUse(modifier.baseModifier, creature, modContext)
        end
	end,

    hintPowerRoll = function(self, creature, rollType, options)
        options = options or {}

        --Imported/YAML-authored modifiers may lack activationCondition
        --entirely (only the editor's init path sets it); treat missing
        --as false, matching the init default.
        local activationCondition = self:try_get("activationCondition", false)
        if options.assumeActivated then
            activationCondition = true
        end

        if type(self:try_get("activationAfterRoll", false)) == "string" then
            return {
                result = false,
                justification = {}
            }
        end

        if self:has_key("baseModifier") and (not self:try_get("overrideBase", false)) then
            local baseResult = CharacterModifier.TypeInfo.power.hintPowerRoll(self.baseModifier, creature, rollType, options)
            if baseResult.result == false then
                return baseResult
            end
        end


        if not RollTypeMatches(self, rollType, options) then
            return {
                result = false,
                justification = {}
            }
        end

        --No activation formula: never ticked for the roller. If it is a paid spend, a
        --limited-use option (Barbed Tail's once per round) or an option of the ability being
        --rolled (Blood for Blood!'s 1d6 for 1d6), and it would otherwise apply to this roll
        --(keywords, skills, affordable, uses left), flag it optIn so the roll dialog still
        --lets the roller choose it under Strictly Enforce Rolls. Other never-ticked modifiers
        --(a feature's "edge on tests to notice threats") stay hidden there: the rules cannot
        --tell whether they apply.
        if activationCondition == false or activationCondition == "" then
            local rollerChoice = self:IsPaidSpend(creature) or self:IsUsageLimited() or IsOptionOfRolledAbility(self, options.ability)
            local probeOptions = shallow_copy_table(options)
            probeOptions.assumeActivated = true
            return {
                result = false,
                justification = {},
                optIn = rollerChoice and CharacterModifier.TypeInfo.power.hintPowerRoll(self, creature, rollType, probeOptions).result == true,
            }
        end

        if self:has_key("keywords") and self.rollType ~= "all" and options.ability ~= nil then
            local totalCount = 0
            local matchCount = 0
            local keywordFail = {}
            for keyword,_ in pairs(self.keywords) do
                totalCount = totalCount + 1
                if options.ability:HasKeyword(keyword) then
                    matchCount = matchCount + 1
                else
                    keywordFail[#keywordFail+1] = ActivatedAbility.CanonicalKeyword(keyword)
                end
            end

            if matchCount < totalCount and (matchCount == 0 or not self:try_get("matchAnyKeywords", false)) then
                return {
                    result = false,
                    justification = {string.format("Ability does not have the %s keyword", table.concat(keywordFail, " or "))},
                }
            end
        end

        if self:HasResourcesAvailable(creature) == false then
			return {
				result = false,
				justification = {"You have expended all uses of this ability."},
			}
		end

        if #self:try_get("skills", {}) > 0 and (rollType == "test_power_roll" or rollType == "opposed_power_roll") and options.skills == nil then
            --if this roll is relevant to certain skills but the dialog doesn't
            --have skills specified then we should set it to false.
            return {
                result = false,
                justification = {"Ensure this roll is using the correct skill to activate this modifier."}
            }
        end

        if activationCondition == true then
            return {
                result = true,
                justification = {}
            }
        end

		local powerRollSymbols = self:AppendSymbols{
			ability = GenerateSymbols(options.ability),
			target = GenerateSymbols(options.target),
			--Expose the creature making the roll so activation conditions can test
			--the attacker (e.g. "Caster.Keywords has 'Olothec'" on an
			--enemy_ability_power_roll modifier). options.caster is the roller;
			--for enemy ability rolls that is the attacker striking the bearer.
			caster = options.caster ~= nil and GenerateSymbols(options.caster) or nil,
            title = options.title or "",
		}

		--Expose the value of the characteristic used for this roll (e.g. 2 for a
		--Might +2 roll, -1 for an Agility -1 roll). Left absent when the roll uses
		--no characteristic so a condition can tell "no characteristic" apart from
		--"characteristic of 0".
		local rollCharacteristic = ResolveRollCharacteristic(creature, options)
		if rollCharacteristic ~= nil then
			powerRollSymbols.rollcharacteristic = rollCharacteristic
		end

		local lookupFunction = creature:LookupSymbol(powerRollSymbols)

        return {
            result = GoblinScriptTrue(ExecuteGoblinScript(activationCondition, lookupFunction, 0, "Power Roll Activation Condition")),
            justification = {},
        }
    end,

    shouldShowInPowerRollDialog = function(self, creature, rollType, roll, options)

        if type(self:try_get("activationAfterRoll", false)) == "string" then
            return false
        end

        if self:has_key("baseModifier") and (not CharacterModifier.TypeInfo.power.shouldShowInPowerRollDialog(self.baseModifier, creature, rollType, roll, options)) then
            return false
        end

        if self:try_get("attribute", "all") ~= "all" and (rollType == "test_power_roll" or rollType == "opposed_power_roll" or rollType == "resistance_power_roll") and options ~= nil then
            if self.attribute ~= options.attribute then
                return false
            end
        end

        --The roll tells us which skill is being used, so just check against that.
        --An opposed test is rolled with a skill exactly like an ordinary test is.
        if #self:try_get("skills", {}) > 0 and (rollType == "test_power_roll" or rollType == "opposed_power_roll") and options.skills ~= nil then
            local hasSkill = false
            for _,skillid in ipairs(self.skills) do
                for _,skillid2 in ipairs(options.skills) do
                    if skillid == skillid2 then
                        hasSkill = true
                        break
                    end
                end
            end

            if not hasSkill then
                return false
            end
        end

        --No skill came with the roll: this is a defender's modifier being offered
        --against someone else's opposed ability, so read the skill off that
        --ability's attack side instead.
        if #self:try_get("skills", {}) > 0 and rollType == "opposed_power_roll" and options.skills == nil then
            if options.ability and options.ability.behaviors then
                local behaviors = options.ability.behaviors or {}
                for _, behavior in ipairs(behaviors) do
                    if behavior.typeName == "ActivatedAbilityOpposedRollBehavior" then
                        local hasSkill = false
                        for _,attr in ipairs(behavior.attackAttributes) do
                            for _, modSkillId in pairs(self.skills) do
                                if type(attr) == "table" and attr.skill == modSkillId then
                                    hasSkill = true
                                    break
                                end
                            end
                        end

                        if not hasSkill then
                            return false
                        end
                    end
                end
            end
        end

        if not RollTypeMatches(self, rollType, options) then
            return false
        end

        if not self:PassesFilter(creature) then
            return false
        end

        if self.displayCondition ~= "" then
            local displaySymbols = self:AppendSymbols{
                ability = GenerateSymbols(options.ability),
                target = GenerateSymbols(options.target),
                caster = GenerateSymbols(options.caster),
                --No cast yet (the ability menu building the card): an empty cast, so cast.mode reads 0.
                cast = (options.symbols and GenerateSymbols(options.symbols.cast)) or GenerateSymbols(nil, {mode = 0}),
                title = options.title or "",
            }

            --See hintPowerRoll: expose the characteristic value used for this
            --roll, absent when the roll uses no characteristic.
            local rollCharacteristic = ResolveRollCharacteristic(creature, options)
            if rollCharacteristic ~= nil then
                displaySymbols.rollcharacteristic = rollCharacteristic
            end

            local lookupFunction = creature:LookupSymbol(displaySymbols)

            if not GoblinScriptTrue(ExecuteGoblinScript(self.displayCondition, lookupFunction, 0, "Power Roll Activation Condition")) then
                return false
            end
        end

        return true
    end,

    shouldShowInPowerRollDialogAfterRoll = function(self, creature, rollType, roll, options)
        if type(self:try_get("activationAfterRoll", false)) ~= "string" then
            return false
        end
        if not RollTypeMatches(self, rollType, options) then
            return false
        end
        if not self:PassesFilter(creature) then
            return false
        end
        return true
    end,

    hintPowerRollAfter = function(self, creature, rollType, options)
        options = options or {}

        if not RollTypeMatches(self, rollType, options) then
            return { result = false, justification = {} }
        end

        if self:HasResourcesAvailable(creature) == false then
            return {
                result = false,
                justification = {"You have expended all uses of this ability."},
            }
        end

        local lookupFunction = creature:LookupSymbol(self:AppendSymbols{
            ability = GenerateSymbols(options.ability),
            target  = GenerateSymbols(options.target),
            caster  = GenerateSymbols(options.caster),
            cast    = (options.symbols and GenerateSymbols(options.symbols.cast)) or GenerateSymbols(nil, {mode = 0}),
            title   = options.title or "",
        })

        if self:try_get("displayAfterRoll", "") ~= "" then
            if not GoblinScriptTrue(ExecuteGoblinScript(self.displayAfterRoll, lookupFunction, 0, "Power Roll After Display Condition")) then
                return nil
            end
        end

        if self.activationAfterRoll == "" then
            return { result = false, justification = {} }
        end

        return {
            result = GoblinScriptTrue(ExecuteGoblinScript(self.activationAfterRoll, lookupFunction, 0, "Power Roll After Activation Condition")),
            justification = {},
        }
    end,

    modifyPowerRoll = function(self, creature, rollType, roll, options)
        if self:has_key("baseModifier") and (not self:try_get("overrideBase", false)) then
            roll = CharacterModifier.TypeInfo.power.modifyPowerRoll(self.baseModifier, creature, rollType, roll, options)
        end

        local modtype = self:try_get("modtype", "none")

        if modtype == "none" or modtype == "suppresseffects" or modtype == "rolltwice" then
            return roll
        end

        print("MODIFY:: MOD ROLL", modtype)

        if modtype == "appendroll" or modtype == "replaceroll" then 
            local newRoll = dmhub.EvalGoblinScript(self:try_get("replaceText"), creature:LookupSymbol(), "Power Roll Replacement")
            
            --we only consider the "2d10 + xxx" part as the 'roll' to replace. Anything after that should be kept.
            local m = regex.MatchGroups(roll, "^(?<roll>2d10(?:\\s*[+-]\\s*\\d+)?)(?<suffix>.*)$")
            if m ~= nil then
                if modtype == "appendroll" then
                    roll = m.roll .. " + " .. newRoll .. m.suffix
                else
                    roll = newRoll .. m.suffix
                end
            else
                if modtype == "appendroll" then
                    roll = tostring(roll) .. " + " .. newRoll
                else
                    roll = newRoll
                end
            end
            return roll
        end

        local modType = ActivatedAbilityPowerRollBehavior.s_modificationTypesById[modtype]
        if modType == nil then
            return roll
        end
        --Which side the entry works on, from its flags. An entry with no flag takes no edges or
        --banes off, rather than guessing a side.
        local word = nil
        if modType.remove_edge or modType.ignore_edges then
            word = "edge"
        elseif modType.remove_bane or modType.ignore_banes then
            word = "bane"
        end
        if modType.final_result and word ~= nil then
            --With no edge (or bane) in the final result, the roll stays as it was.
            return TurnFinalResult(roll, word, modType.mod) or roll
        end
        --Only an entry that sets take takes edges or banes off here, so a new entry can't by accident.
        if modType.take ~= nil and word ~= nil then
            roll = TakeEdgesOrBanes(roll, word, modType.take)
        end

        return roll .. " " .. modType.mod
    end,

    buffOrDebuff = function(self, context)
        local modType = ActivatedAbilityPowerRollBehavior.s_modificationTypesById[self:try_get("modtype", "none")]
        local buffOrDebuff = modType.value
        if tonumber(buffOrDebuff) then
            if buffOrDebuff > 0 then
                return "buff"
            elseif buffOrDebuff < 0 then
                return "debuff"
            end
        end
    end,

    renderOnRoll = function(self, rollInfo, triggerInfo, targetPanel)
        if not targetPanel.data.init then

            local description = ""
            local modType = ActivatedAbilityPowerRollBehavior.s_modificationTypesById[self:try_get("modtype", "none")]
            if modType ~= nil and not modType.hideText then
                description = modType.text
            end

            local buffOrDebuff = modType.value

            --generate a good set of symbols to do any goblin scripts on.
            local token = nil
            local lookupFunction = nil
            if rollInfo.tokenid ~= nil then
                token = dmhub.GetTokenById(rollInfo.tokenid)
            end

            if token ~= nil and token.valid then
                if triggerInfo ~= nil then
                    local triggerer = dmhub.GetTokenById(triggerInfo.charid)
                    local target = dmhub.GetTokenById(triggerInfo.targetid)

                    lookupFunction = token.properties:LookupSymbol(self:AppendSymbols{
                        triggerer = triggerer ~= nil and triggerer.valid and triggerer.properties,
                        target = target ~= nil and target.valid and target.properties,
                    })

                else
                    lookupFunction = token.properties:LookupSymbol()
                end

                local damageModifier = self:try_get("damageModifier", "")
                if damageModifier ~= "" then
                    local damageModifierType = self:try_get("damageModifierType", "none")
                    local damageStr = dmhub.EvalGoblinScript(damageModifier, lookupFunction, "Power Roll Damage Modifier")
                    local damage = safe_toint(damageStr)
                    if damage ~= nil then
                        damage = round(damage)
                        if description ~= "" then
                            description = description .. "\n"
                        end

                        description = string.format("%s%s%d damage", description, cond(damage > 0, "+", ""), damage)
                        buffOrDebuff = buffOrDebuff + damage
                    end
                end
            end


            if modType ~= nil and buffOrDebuff ~= nil then
                targetPanel:SetClass("good", buffOrDebuff > 0)
                targetPanel:SetClass("bad", buffOrDebuff < 0)
            end

            --Descriptions may embed {formula} GoblinScript, e.g. a Level-scaled bonus.
            local authoredDescription = StringInterpolateGoblinScript(self:try_get("description", ""), lookupFunction)

            targetPanel.data.init = true
            local panel = gui.Panel{
                width = "100%",
                height = "100%",
                flow = "vertical",
                linger = function(element)
                    gui.Tooltip(string.format("<b>%s</b>\n%s\n%s", self.name, description, authoredDescription))(element)
                end,
                sometargets = function(element, value)
                    if not value then
                        if element.data.someTargets then
                            element.data.someTargets:SetClass("collapsed", true)
                        end
                    else
                        if not element.data.someTargets then
                            element.data.someTargets = gui.Label{
                                fontSize = 8,
                                color = Styles.textColor,
                                text = "*Some Targets",
                                width = "auto",
                                height = "auto",
                                vmargin = 1,
                                hpad = 4,
                                valign = "bottom",
                            }
                            element:AddChild(element.data.someTargets)
                        end

                        element.data.someTargets:SetClass("collapsed", false)
                    end
                end,
                data = {
                    someTargets = false,
                },
                gui.Label{
                    color = Styles.textColor,
                    tmargin = 2,
                    bmargin = 0,
                    hpad = 4,
                    valign = "top",
                    bold = true,
                    width = "100%",
                    height = "auto",
                    textWrap = false,
                    textOverflow = "ellipsis",
                    fontSize = 12,
                    minFontSize = 8,
                    text = self.name,
                },
                gui.Label{
                    color = Styles.textColor,
                    vmargin = 0,
                    hpad = 4,
                    valign = "top",
                    width = "100%",
                    height = "auto",
                    fontSize = 10,
                    text = description,
                },

            }

            targetPanel:AddChild(panel)
        end

        targetPanel:FireEventTree("render", self, rollInfo)
        
        --see if this modifier only applies to some of the targets.
        local sometargets = false

        if #rollInfo.properties.multitargets > 1 then
            for _,target in ipairs(rollInfo.properties.multitargets) do
                local found = false
                for _,modifierUsed in ipairs(target.modifiersUsed) do
                    if modifierUsed.name == self.name then
                        found = true
                        break
                    end
                end

                if not found then
                    sometargets = true
                    break
                end
            end
        end

        targetPanel:FireEventTree("sometargets", sometargets)
    end,

    modifyRollProperties = function(self, creature, rollProperties, targetCreature)
        if self:has_key("baseModifier") and (not self:try_get("overrideBase", false)) then
            CharacterModifier.TypeInfo.power.modifyRollProperties(self.baseModifier, creature, rollProperties, targetCreature)
        end

        if rollProperties.typeName ~= "RollPropertiesPowerTable" then
            return
        end

        rollProperties.tester = true

        local damageTypeMappings = self:try_get("damageTypeMappings")
        if damageTypeMappings ~= nil then
            --Resolve each mapping value (possibly a list of candidate
            --destinations) down to the single chosen destination type.
            if damageTypeMappings["all"] ~= nil then
                local mapto = self:ResolveDamageMappingDestination("all", damageTypeMappings["all"])
                damageTypeMappings = {}
                for _,damageType in ipairs(rules.damageTypesAvailable) do
                    damageTypeMappings[damageType] = mapto
                end
            else
                local resolved = {}
                for k,v in pairs(damageTypeMappings) do
                    resolved[k] = self:ResolveDamageMappingDestination(k, v)
                end
                damageTypeMappings = resolved
            end
            for i=1,#rollProperties.tiers do
                local tier = rollProperties.tiers[i]
                for k,v in pairs(damageTypeMappings) do
                    if k == "untyped" then
                        --Untyped means untyped: only match a number followed directly by
                        --"damage" with no damage-type word in between. Typed damage is
                        --only converted when its own type key is in the mappings.
                        local m = regex.MatchGroups(tier, "^(?<prefix>.*?)(?<damage>\\d+)\\s+damage(?<suffix>.*)$")
                        if m ~= nil then
                            tier = m.prefix .. m.damage .. " " .. v .. " damage" .. m.suffix
                        end
                    else
                        tier = regex.ReplaceAll(tier, k .. " damage", v .. " damage")
                    end
                end

                rollProperties.tiers[i] = tier
            end
        end

        local triggerer = nil
        if self:try_get("_tmp_trigger") then
            local triggererToken = dmhub.GetTokenById(self._tmp_triggerCharid)
            if triggererToken ~= nil then
                triggerer = triggererToken.properties
            end
        end

        local lookupFunction = creature:LookupSymbol(self:AppendSymbols{
            triggerer = triggerer,
            target = GenerateSymbols(targetCreature),
        })

        local damageModifier = self:try_get("damageModifier", "")
        if damageModifier ~= "" then
            local damageModifierType = self:try_get("damageModifierType", "none")
            local damage = dmhub.EvalGoblinScript(damageModifier, lookupFunction, "Power Roll Damage Modifier")

            --local damage = ExecuteGoblinScript(damageModifier, lookupFunction, 0, "Power Roll Damage Modifier")
            if damage ~= "" and safe_toint(damage) ~= 0 then

                for i,tier in ipairs(rollProperties.tiers) do
                    if damageModifierType == "none" then
                        --add to the tier's flat number: "20 + 9d6 damage" -> "23 + 9d6 damage".
                        local match = RollPropertiesPowerTable.MatchFlatDamage(tier)
                        if match ~= nil then
                            local index = match.damage.index
                            local length = match.damage.length

                            local before = string.sub(tier, 1, index-1)
                            local after = string.sub(tier, index+length)

                            local damageValue = round(safe_toint(match.damage.value))

                            if safe_toint(damage) ~= nil then
                                damageValue = round(damageValue + safe_toint(damage))
                                tier = string.format("%s%d%s", before, damageValue, after)
                            else
                                tier = string.format("%s%d + %s%s", before, damageValue, damage, after)
                            end

                            --printf("ROLL PROPERTIES: [%d]: %s -> %s", i, tier, rollProperties.tiers[i])
                        else
                            --dice-only damage ("9d6 damage"): put the bonus in front of the dice. Skip
                            --a negative one, which the next modifier would read as positive ("-3 + 9d6"
                            --reads as 3). tonumber, as safe_toint("-3") is nil; "1d4" counts as positive.
                            local diceMatch = RollPropertiesPowerTable.MatchDiceOnlyDamage(tier)
                            if diceMatch ~= nil and (tonumber(damage) or 1) > 0 then
                                local diceIndex = diceMatch.dice.index
                                tier = string.format("%s%s + %s", string.sub(tier, 1, diceIndex-1), damage, string.sub(tier, diceIndex))
                            end
                        end
                    else
                        local extraDamage = string.format("%s %s damage", damage, damageModifierType)

                        --try to find existing damage and place after it if possible.
                        local match = regex.MatchGroups(tier, "^(?<prefix>.*?)(?<damage>\\d+\\s+" .. g_tierDamageTypes .. "damage)(?<suffix>.*)$")
                        if match ~= nil then
                            tier = string.format("%s%s; %s %s", match.prefix, match.damage, extraDamage, match.suffix)
                        else
                            --just put damage at the front.
                            tier = string.format("%s; %s", extraDamage, tier)
                        end
                    end

                    rollProperties.tiers[i] = tier
                end
            end
        end

        local damageMultiplier = self:try_get("damageMultiplier", "full")
        if damageMultiplier ~= "full" then
            for i,tier in ipairs(rollProperties.tiers) do
                local match = regex.MatchGroups(tier, "(?<damage>\\d+\\s+" .. g_tierDamageTypes .. "damage)", {indexes = true})
                if match ~= nil then
                    local index = match.damage.index
                    local length = match.damage.length

                    local before = string.sub(tier, 1, index+length-1)
                    local after = string.sub(tier, index+length)

                    if damageMultiplier == "half" then
                        rollProperties.tiers[i] = string.format("%s (half)%s", before, after)
                    elseif damageMultiplier == "double" then
                        rollProperties.tiers[i] = string.format("%s (double)%s", before, after)
                    else
                        rollProperties.tiers[i] = string.format("%s (no damage)%s", before, after)
                    end
                end
            end
        end

        local damageReduction = self:try_get("damageReduction", "")
        if damageReduction ~= "" then
            local reduction = ExecuteGoblinScript(damageReduction, lookupFunction, 0, "Damage reduction")
            reduction = tonumber(reduction) or 0
            if reduction > 0 then
                for i,tier in ipairs(rollProperties.tiers) do
                    local match = RollPropertiesPowerTable.MatchFlatDamage(tier)
                    if match ~= nil then
                        local index = match.damage.index
                        local length = match.damage.length
                        local before = string.sub(tier, 1, index-1)
                        local after = string.sub(tier, index+length)
                        local damageValue = round(tonumber(match.damage.value))
                        damageValue = math.max(0, round(damageValue - reduction))
                        rollProperties.tiers[i] = string.format("%s%d%s", before, damageValue, after)
                    end
                end
            end
        end

        for i,adjustment in ipairs(self:try_get("adjustments", {})) do
            local typePattern = adjustment.type
            if typePattern == "any" then typePattern = "push|pull|slide" end
            local pattern = "^(?<prefix>.*)(?<type>" .. typePattern .. ")\\s+(?<value>\\d+)(?<postfix>.*)$"

            for j,tier in ipairs(rollProperties.tiers) do
                local match = regex.MatchGroups(tier, pattern)
                if match ~= nil then
                    local value = safe_toint(match.value)
                    local newValue
                    if adjustment.operation == "multiply" then
                        local adj = ExecuteGoblinScript(adjustment.value, lookupFunction, 1, "Determine adjustment")
                        newValue = math.max(0, math.floor(value * (adj or 1)))
                    else
                        local adj = ExecuteGoblinScript(adjustment.value, lookupFunction, 1, "Determine adjustment")
                        newValue = math.max(0, value + (adj or 0))
                    end
                    local prefix = match.prefix
                    local typeOutput = match.type
                    if self:try_get("vertical", false) and match.type ~= "jump" then
                        prefix = regex.ReplaceAll(prefix, "vertical\\s+$", "")
                        typeOutput = "vertical " .. match.type
                    end
                    rollProperties.tiers[j] = string.format("%s%s %d%s", prefix, typeOutput, newValue, match.postfix)
                end
            end
        end

        --replaceForcedMovement rewrites the forced-movement TYPE word in each tier
        --(e.g. "push 2" -> "slide 2"). The displayed power table updates live, and
        --because forced movement is resolved by parsing the tier text (see
        --TierSymbols in MCDMAbilityRollBehavior.lua), the actual resolved movement
        --changes type as well. Value/distance is left untouched -- use `adjustments`
        --to change distance. Shape: { from = "push", to = "slide" }. `from` may be
        --"any" to match push/pull/slide regardless of original type.
        local replaceForcedMovement = self:try_get("replaceForcedMovement")
        if replaceForcedMovement ~= nil and replaceForcedMovement.from ~= nil and replaceForcedMovement.to ~= nil then
            local fromPattern = replaceForcedMovement.from
            if fromPattern == "any" then
                fromPattern = "push|pull|slide"
            end
            local pattern = "^(?<prefix>.*?)(?<vert>vertical\\s+)?(?<type>" .. fromPattern .. ")(?<gap>\\s+\\d+)(?<postfix>.*)$"
            for j,tier in ipairs(rollProperties.tiers) do
                local output = ""
                local rest = tier
                local match = regex.MatchGroups(rest, pattern)
                while match ~= nil do
                    output = output .. match.prefix .. (match.vert or "") .. replaceForcedMovement.to .. match.gap
                    rest = match.postfix
                    match = regex.MatchGroups(rest, pattern)
                end
                rollProperties.tiers[j] = output .. rest
            end
        end

        --Mark each push, pull and slide "(negated)": the forced movement rule then
        --records how far the target would have moved instead of moving it. The
        --lookahead skips moves already marked and keeps a number like 12 whole.
        if self:try_get("negateForcedMovement", false) then
            local pattern = "^(?<prefix>.*?)(?<move>(vertical\\s+)?(push|pull|slide)\\s+(straight up\\s+)?\\d+)(?![0-9]| \\(negated\\))(?<postfix>.*)$"
            for j,tier in ipairs(rollProperties.tiers) do
                local output = ""
                local rest = tier
                local match = regex.MatchGroups(rest, pattern)
                while match ~= nil do
                    output = output .. match.prefix .. match.move .. " (negated)"
                    rest = match.postfix
                    match = regex.MatchGroups(rest, pattern)
                end
                rollProperties.tiers[j] = output .. rest
            end
        end

        --Upgrade every end-of-turn condition clause in the power table to save ends,
        --e.g. "M<2 slowed (eot)" becomes "M<2 slowed (save ends)". Shadow Elf's
        --Manifold Piercer. Like replaceForcedMovement above, this rewrites the tier
        --TEXT rather than signalling the infliction site: the text is the contract the
        --power table parser reads, so the condition then lands with duration "save"
        --with no further plumbing, and the token shows the same condition icon it
        --always would.
        if self:try_get("convertEotToSaveEnds", false) then
            local pattern = "^(?<prefix>.*?)\\((?:eot|EoT)\\)(?<postfix>.*)$"
            for j,tier in ipairs(rollProperties.tiers) do
                local output = ""
                local rest = tier
                local match = regex.MatchGroups(rest, pattern)
                while match ~= nil do
                    output = output .. match.prefix .. "(save ends)"
                    rest = match.postfix
                    match = regex.MatchGroups(rest, pattern)
                end
                rollProperties.tiers[j] = output .. rest
            end
        end

        local surges = self:try_get("surges", "")
        if surges ~= "" then
            local addSurges = ExecuteGoblinScript(surges, lookupFunction, 0, "Power Roll Surges")
            rollProperties.surges = rollProperties:try_get("surges", 0) + addSurges

            if self:try_get("surgesCanBeKept", false) then
                rollProperties.nonwastedSurges = rollProperties:try_get("nonwastedSurges", 0) + addSurges
            end
        end

        local potencymod = tonumber(self:try_get("potencymod", "none"))
        if self:try_get("potencymod") == "custom" then
            local customPotency = ExecuteGoblinScript(self:try_get("customPotency", "0"), lookupFunction, 0, "Custom Potency Modifier")
            if customPotency ~= nil then
                potencymod = tonumber(customPotency)
            end
        end
    
        if potencymod ~= nil then
            local pattern = "^(?<prefix>.*?<\\s*)(?<potency>[0-9]+)(?<postfix>.*)$"
            for i,tier in ipairs(rollProperties.tiers) do
                local output = ""
                local match = regex.MatchGroups(tier, pattern)
                while match ~= nil do

                    output = output .. match.prefix

                    local potency = tonumber(match.potency)
                    potency = potency + potencymod
                    output = output .. tostring(potency)

                    tier = match.postfix
                    match = regex.MatchGroups(tier, pattern)
                end

                output = output .. tier

                rollProperties.tiers[i] = output
            end
        end

        if self:try_get("modtype", "none") == "suppresseffects" then
            local damageMultiplier = self:try_get("damageMultiplier", "full")
            for i,tier in ipairs(rollProperties.tiers) do
                local m = regex.MatchGroups(tier, "^(?<prefix>.*?)(?<damage>\\d+\\s+[^0-9]*damage)(?<suffix>.*)$")
                if m ~= nil then
                    tier = m.damage
                    if damageMultiplier == "half" then
                        tier = tier .. " (half)"
                    elseif damageMultiplier == "double" then
                        tier = tier .. " (double)"
                    elseif damageMultiplier ~= "full" then
                        tier = tier .. " (no damage)"
                    end
                else
                    tier = "No effect"
                end

                rollProperties.tiers[i] = tier
            end

            --this makes it so the cast won't record the tier, so tier-dependent effects won't be triggered.
            rollProperties.tierSuppressed = true
        end

        --addTextChoices (optional list of addText strings) turns "Add to Table" into a
        --roll-time pick: the roll dialog shows a dropdown and stores the pick in
        --_tmp_addTextChoice. With no pick yet, the first choice is used.
        local addTextValue = self:try_get("addText", "")
        local addTextChoices = self:try_get("addTextChoices")
        if addTextChoices ~= nil and #addTextChoices > 0 then
            addTextValue = CharacterModifier.ResolveAddTextChoice(self)
        end

        if trim(addTextValue) ~= "" then
            local tieredText = BreakTextIntoTiers(StringInterpolateGoblinScript(addTextValue, lookupFunction))
            --addTextChoiceTier: the picked choice applies to that tier only.
            local choiceTier = self:try_get("addTextChoiceTier")
            if addTextChoices ~= nil and choiceTier ~= nil then
                tieredText = {"", "", ""}
                tieredText[choiceTier] = StringInterpolateGoblinScript(addTextValue, lookupFunction)
            end
            for i,tier in ipairs(rollProperties.tiers) do
                rollProperties.tiers[i] = AppendTieredText(tier, tieredText[math.min(i, #tieredText)])
            end
        end

        if self:has_key("replacePattern") and trim(self.replacePattern) ~= "" and
           self:has_key("replaceText") and trim(self.replaceText) ~= "" then
            local tieredText = BreakTextIntoTiers(StringInterpolateGoblinScript(self.replaceText, lookupFunction))
            for i,tier in ipairs(rollProperties.tiers) do
                rollProperties.tiers[i] = string.replace_insensitive(rollProperties.tiers[i], self.replacePattern, tieredText[math.min(i, #tieredText)])
            end
        end
    end,

    modifyPowerRollCasting = function(self, creature, ability, options)
        if self:try_get("overrideCost", false) then
            local tempCopy = DeepCopy(ability)

            --The cost formula must see the modifier's own context symbols
            --(Stacks, OngoingEffect, Aura) on top of the cast symbols, the same
            --way the cost shown in the roll dialog is calculated. Copy the cast
            --symbols first so AppendSymbols does not write into the live table.
            local costSymbols = {}
            for k,v in pairs(options.symbols or {}) do
                costSymbols[k] = v
            end
            self:AppendSymbols(costSymbols)

            tempCopy.resourceNumber = ExecuteGoblinScript(self:try_get("resourceCostAmount", "1"), creature:LookupSymbol(costSymbols), 0, "Override Resource Cost")
            local tok = dmhub.LookupToken(creature)
            if tok == nil then
                return options
            end

            --Re-price only the ability's own cost lines (resource and channeled). Start from the
            --cost the cast already has, so improvement costs the player picked stay, and an action
            --already paid for by an immediate-action grant is not charged again.
            local symbols = options.symbols or {}
            local costOptions = {charges = symbols.charges, mode = symbols.mode}
            local repriced = tempCopy:GetCost(tok, table.shallow_copy(costOptions))
            if ability.usesSpellSlots then
                --Spell.GetCost sets no abilityResourceCost lines, so there is nothing to swap: use
                --the re-priced cost whole.
                options.costOverride = repriced
                return options
            end
            local current = options.costOverride or ability:GetCost(tok, table.shallow_copy(costOptions))

            --the re-priced ability lines. A new price of 0 has no resource line, so only the
            --channeled one (if any) comes over.
            local newEntries = {}
            for _,entry in ipairs(repriced.details or {}) do
                if entry.abilityResourceCost then
                    newEntries[#newEntries+1] = entry
                end
            end

            --Put the new lines where the old ones were; when there were none (the ability was
            --free before the modifier), add them at the end.
            local details = {}
            local placed = false
            for _,entry in ipairs(current.details or {}) do
                if not entry.abilityResourceCost then
                    details[#details+1] = entry
                elseif not placed then
                    for _,newEntry in ipairs(newEntries) do
                        details[#details+1] = newEntry
                    end
                    placed = true
                end
            end
            if not placed then
                for _,newEntry in ipairs(newEntries) do
                    details[#details+1] = newEntry
                end
            end

            local costInfo = table.shallow_copy(current)
            costInfo.details = details
            --work out affordability again from the merged lines, the way GetCost does.
            costInfo.canAfford = not (costInfo.outOfAmmo or costInfo.cannotMove)
            for _,entry in ipairs(details) do
                costInfo.canAfford = costInfo.canAfford and entry.canAfford ~= false
            end

            options.costOverride = costInfo

            return options
        end
    end,

    applyToRollLateness = function(self)
        local lateness = 0
        local modType = ActivatedAbilityPowerRollBehavior.s_modificationTypesById[self:try_get("modtype", "none")]
        if modType ~= nil then
            lateness = modType.lateness or 0
        end
        --An additional-cost option applies its base modifier first (Turnabout is Fair Play+
        --adds a bane after Edge becomes Bane), so it is never sorted earlier than its base.
        local baseModifier = self:try_get("baseModifier") --[[@as CharacterModifier|nil]]
        if baseModifier ~= nil and not self:try_get("overrideBase", false) then
            lateness = math.max(lateness, baseModifier:ApplyToRollLateness())
        end
        return lateness
    end,

    createEditor = function(modifier, element, options)
        options = options or {}

        local Refresh
        local firstRefresh = true

        Refresh = function()
            if firstRefresh then
                firstRefresh = false
            end

            --Imported/YAML-authored modifiers may lack activationCondition
            --entirely (only the editor's init path sets it); treat missing
            --as false, matching the init default.
            local activationCondition = modifier:try_get("activationCondition", false)

            local conditionType = "condition"
            if activationCondition == false then
                if type(modifier:try_get("activationAfterRoll", false)) == "string" then
                    conditionType = "condition_after_roll"
                else
                    conditionType = "never"
                end
            elseif activationCondition == true then
                conditionType = "always"
            end

            local children = {}

            --Spoiler eyelid: wraps/unwraps the modifier name in {#...} spoiler
            --markup (see PowerRollSpoilers in Timeline/EmbeddedRollDialog) so
            --authors don't need to remember the markup. A spoilered name hides
            --the modifier's name and description from players in the roll
            --dialogs until the director reveals it.
            local spoilerEye = nil
            local spoilers = rawget(_G, "PowerRollSpoilers")
            if spoilers ~= nil then
                local spoilered = spoilers.HasSpoiler(modifier.name or "")
                spoilerEye = gui.VisibilityPanel{
                    visible = not spoilered,
                    hmargin = 6,
                    valign = "center",
                    click = function(element)
                        local name = modifier.name or ""
                        if spoilers.HasSpoiler(name) then
                            modifier.name = spoilers.Strip(name)
                        elseif name ~= "" then
                            modifier.name = "{#" .. name .. "}"
                        end
                        Refresh()
                    end,
                    linger = function(element)
                        gui.Tooltip(cond(spoilers.HasSpoiler(modifier.name or ""),
                            "This modifier is a spoiler: players see its name and description redacted in the roll dialog until the director reveals it. Click to make it visible to players.",
                            "This modifier is visible to players. Click to hide its name and description from players as a spoiler."))(element)
                    end,
                }
            end

            children[#children+1] = gui.Panel{
                classes = {"formPanel"},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Name:",
                },
                gui.Input{
                    classes = {"formInput"},
                    text = modifier.name or "",
                    change = function(input)
                        modifier.name = input.text
                        Refresh()
                    end,
                },
                spoilerEye,
            }

            children[#children+1] = gui.Panel{
                classes = {"formPanel"},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Description:",
                },
                gui.Input{
                    classes = {"formInput"},
                    width = 400,
                    multiline = true,
                    height = "auto",
                    maxHeight = 100,
                    minHeight = 16,
                    text = modifier.description or "",
                    characterLimit = 300,
                    change = function(input)
                        modifier.description = input.text
                        Refresh()
                    end,
                },
            }

            children[#children+1] = gui.Panel{
                classes = {"formPanel"},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Apply To:",
                },

                gui.Dropdown{
                    styles = ThemeEngine.GetStyles(),
					height = 30,
					width = 260,
                    valign = "center",
					fontSize = 16,
                    options = g_powerRollTypes,
                    idChosen = modifier.rollType,
                    change = function(element)
                        ---@cast element Dropdown
                        modifier.rollType = element.idChosen
                        Refresh()
                    end,
                }
            }

            if modifier.rollType == "test_power_roll" or modifier.rollType == "opposed_power_roll" or modifier.rollType == "resistance_power_roll" then
                local options = DeepCopy(creature.attributeDropdownOptions)
                options[#options+1] = {
                    id = "all",
                    text = "All",
                }
                children[#children+1] = gui.Panel{
                    classes = {"formPanel"},
                    gui.Label{
                        classes = {"formLabel"},
                        text = "Characteristic:",
                    },

                    gui.Dropdown{
                        styles = ThemeEngine.GetStyles(),
                        height = 30,
                        width = 260,
                        valign = "center",
                        fontSize = 16,
                        options = options,
                        idChosen = modifier:try_get("attribute", "all"),
                        change = function(element)
                            ---@cast element Dropdown
                            modifier.attribute = element.idChosen
                            Refresh()
                        end,
                    }
                }
            end

            if modifier.rollType == "test_power_roll" or modifier.rollType == "opposed_power_roll" then
                local skills = modifier:try_get("skills", {})
                for i,skillid in ipairs(skills) do
                    local skill = Skill.SkillsById[skillid]
                    if skill ~= nil then
                        children[#children+1] = gui.Label{
                            text = skill.name,
                            fontSize = 18,
                            height = 30,
                            width = 160,
                            halign = "left",
                            gui.Button{
                                classes = {"deleteButton", "sizeXs"},
                                halign = "right",
                                valign = "center",
                                click = function()
                                    table.remove(skills, i)
                                    Refresh()
                                end,
                            },
                        }
                    end
                end

                children[#children+1] = gui.Dropdown{
                    styles = ThemeEngine.GetStyles(),
                    height = 30,
                    width = 260,
                    fontSize = 16,
                    valign = "center",
                    hasSearch = true,
                    textDefault = "Add Skill...",
                    options = Skill.skillsDropdownOptions,
                    change = function(element)
                        ---@cast element Dropdown
                        skills[#skills+1] = element.idChosen
                        modifier.skills = skills
                        Refresh()
                    end,
                }
            end

            children[#children+1] = modifier:UsageLimitEditor{}

            children[#children+1] = gui.Panel{
                classes = {"formPanel"},
                gui.Label{
                    text = "Resource Cost:",
                    classes = {"formLabel"},
                },

				gui.Dropdown{
                    styles = ThemeEngine.GetStyles(),
					height = 30,
					width = 260,
					fontSize = 16,
                    valign = "center",
					idChosen = modifier:try_get("resourceCostType", "none"),
					options = {
						{
							id = "none",
							text = "None",
						},
						{
							id = "cost",
							text = "Malice/Heroic Resources",
						},
						{
							id = "multicost",
							text = "Malice/Heroic Resources+",
						},
                        {
                            id = "epic",
                            text = "Epic Resources",
                        },
                        {
                            id = "surges",
                            text = "Surges",
                        },
					},
					change = function(element)
                        ---@cast element Dropdown
                        modifier.resourceCostType = element.idChosen
                        Refresh()
					end,
				}
            }

            if modifier:try_get("resourceCostType", "none") ~= "none" then
                children[#children+1] = gui.Panel{
                    classes = {"formPanel"},
                    gui.Label{
                        text = "Cost:",
                        classes = {"formLabel"},
                    },
                    gui.GoblinScriptInput{
                        value = modifier:try_get("resourceCostAmount", "1"),
                        change = function(element)
                            modifier.resourceCostAmount = element.value
                            Refresh()
                        end,

                        documentation = {
                            domains = modifier:Domains(),
                            help = string.format("This GoblinScript is used to determine the cost of using the modifier."),
                            output = "number",
                            examples = {
                            },
                            subject = creature.helpSymbols,
                            subjectDescription = "The creature affected by this modifier",
                            symbols = modifier:HelpAdditionalSymbols(g_powerRollSymbols),
                        },
                    },
                }

                children[#children+1] = gui.Check{
                    styles = ThemeEngine.GetStyles(),
                    style = {
                        height = 30,
                        width = 160,
                        fontSize = 18,
                        halign = "left",
                    },

                    text = "Override Cost",
                    value = modifier:try_get("overrideCost", false),
                    change = function(element)
                        modifier.overrideCost = element.value
                        Refresh()
                    end,
                }   
                
            end


            if modifier.rollType == "ability_power_roll" or modifier.rollType == "enemy_ability_power_roll" then

                local keywords = modifier:try_get("keywords", {})
                children[#children+1] = gui.KeywordSelector{
                    keywords = keywords,
                    change = function()
                        modifier.keywords = keywords
                        Refresh()
                    end,
                }

                if table.count_elements(keywords) >= 2 then
                    children[#children+1] = gui.Check{
                        styles = ThemeEngine.GetStyles(),
                        style = {
                            height = 30,
                            width = 220,
                            fontSize = 18,
                            halign = "left",
                        },

                        text = "Match Any Keywords",
                        value = modifier:try_get("matchAnyKeywords", false),
                        change = function(element)
                            modifier.matchAnyKeywords = element.value
                            Refresh()
                        end,
                    }
                end
            end

			children[#children+1] = modifier:FilterConditionEditor()

            children[#children+1] = gui.Panel{
                classes = {"formPanel"},
                gui.Label{
                    text = "Roll Requirement:",
                    classes = {"formLabel"},
                },

				gui.Dropdown{
                    styles = ThemeEngine.GetStyles(),
					height = 30,
					width = 260,
					fontSize = 16,
                    valign = "center",
					idChosen = modifier:try_get("rollRequirement", "none"),
					options = {
						{
							id = "none",
							text = "None",
						},
						{
							id = "bane",
							text = "Bane on the Roll",
						},
						{
							id = "doublebane",
							text = "Double Bane on the Roll",
						},
						{
							id = "edge",
							text = "Edge on the Roll",
						},
						{
							id = "doubleedge",
							text = "Double Edge on the Roll",
						},
                        {
                            id ="nobane",
                            text = "No Bane or Double Bane on the Roll",
                        },
                        {
                            id ="noedge",
                            text = "No Edge or Double Edge on the Roll",
                        },
                        {
                            id ="skilled",
                            text = "Skilled",
                        },
                        {
                            id ="unskilled",
                            text = "Not Skilled",
                        },
                        {
                            id = "surges",
                            text = "Has Surges",
                        },
					},
					change = function(element)
                        ---@cast element Dropdown
                        modifier.rollRequirement = element.idChosen
                        Refresh()
					end,
				}
            }

			children[#children+1] = gui.Panel{
				classes = {"formPanel"},
				gui.Label{
					text = "Activation:",
					classes = {"formLabel"},
				},

				gui.Dropdown{
                    styles = ThemeEngine.GetStyles(),
					height = 30,
					width = 260,
					fontSize = 16,
                    valign = "center",
					idChosen = conditionType,
					options = {
						{
							id = "never",
							text = "Never",
						},
						{
							id = "always",
							text = "Always",
						},
						{
							id = "condition",
							text = "Condition",
						},
						{
							id = "condition_after_roll",
							text = "Conditional After Power Roll",
						},
					},
					change = function(element)
						---@cast element Dropdown
						if element.idChosen ~= conditionType then
							if element.idChosen == "never" then
								modifier.activationCondition = false
								modifier.activationAfterRoll = false
							elseif element.idChosen == "always" then
								modifier.activationCondition = true
								modifier.activationAfterRoll = false
							elseif element.idChosen == "condition" then
								modifier.activationCondition = ""
								modifier.activationAfterRoll = false
							else -- condition_after_roll
								modifier.activationCondition = false
								modifier.activationAfterRoll = ""
								modifier.displayAfterRoll = ""
							end
							Refresh()
						end
					end,
				}

			}

            if activationCondition ~= true and activationCondition ~= false then
                local helpSymbols = CharacterModifier.defaultHelpSymbols
                if modifier.rollType == "ability_power_roll" or modifier.rollType == "enemy_ability_power_roll" then
                    helpSymbols = g_powerRollSymbols
                end

                helpSymbols = DeepCopy(helpSymbols)
                helpSymbols.cast = {
                    name = "Cast",
                    type = "spellcast",
                    desc = "The cast info for this ability",
                }
                helpSymbols.title = {
                    name = "Title",
                    type = "text",
                    desc = "The title of the roll",
                    examples = "Recall Lore Test to Recall Location of Amulet",
                }
                helpSymbols.rollcharacteristic = {
                    name = "Roll Characteristic",
                    type = "number",
                    desc = "The value of the characteristic used for this roll, e.g. 2 for a Might +2 roll. Absent if the roll uses no characteristic.",
                }

                children[#children+1] = gui.GoblinScriptInput{
					placeholderText = "Enter display criteria...",
					value = modifier.displayCondition,
					change = function(element)
						modifier.displayCondition = element.value
						Refresh()
					end,

					documentation = {
						domains = modifier:Domains(),
						help = string.format("This GoblinScript is used to determine whether or not this modifier will be displayed as an option for a specific roll."),
						output = "boolean",
						examples = {
						},
						subject = creature.helpSymbols,
						subjectDescription = "The creature affected by this modifier",
						symbols = modifier:HelpAdditionalSymbols(helpSymbols),
					},
				}


                children[#children+1] = gui.GoblinScriptInput{
					placeholderText = "Enter activation criteria...",
					value = activationCondition,
					change = function(element)
						modifier.activationCondition = element.value
						Refresh()
					end,

					documentation = {
						domains = modifier:Domains(),
						help = string.format("This GoblinScript is used to determine whether or not this modifier will be applied to a given roll. It determines the default value for the checkbox that appears next to it when the roll occurs. The player can always override the value manually."),
						output = "boolean",
						examples = {
						},
						subject = creature.helpSymbols,
						subjectDescription = "The creature affected by this modifier",
						symbols = modifier:HelpAdditionalSymbols(helpSymbols),
					},
				}
            elseif conditionType == "condition_after_roll" then
                local helpSymbols = CharacterModifier.defaultHelpSymbols
                if modifier.rollType == "ability_power_roll" or modifier.rollType == "enemy_ability_power_roll" then
                    helpSymbols = g_powerRollSymbols
                end

                helpSymbols = DeepCopy(helpSymbols)
                helpSymbols.cast = {
                    name = "Cast",
                    type = "spellcast",
                    desc = "The cast info for this ability. After the roll, cast.roll contains the dice total and cast.tier contains the tier result (1, 2, or 3).",
                }
                helpSymbols.title = {
                    name = "Title",
                    type = "text",
                    desc = "The title of the roll",
                    examples = "Recall Lore Test to Recall Location of Amulet",
                }

                children[#children+1] = gui.GoblinScriptInput{
                    placeholderText = "Enter display criteria...",
                    value = modifier:try_get("displayAfterRoll", ""),
                    change = function(element)
                        modifier.displayAfterRoll = element.value
                        Refresh()
                    end,

                    documentation = {
                        domains = modifier:Domains(),
                        help = "This GoblinScript is evaluated after the dice are rolled to determine whether this modifier is shown as an option. Use cast.roll for the dice total and cast.tier for the tier (1, 2, or 3).",
                        output = "boolean",
                        examples = {
                        },
                        subject = creature.helpSymbols,
                        subjectDescription = "The creature affected by this modifier",
                        symbols = modifier:HelpAdditionalSymbols(helpSymbols),
                    },
                }

                children[#children+1] = gui.GoblinScriptInput{
                    placeholderText = "Enter after-roll activation criteria...",
                    value = modifier:try_get("activationAfterRoll", ""),
                    change = function(element)
                        modifier.activationAfterRoll = element.value
                        Refresh()
                    end,

                    documentation = {
                        domains = modifier:Domains(),
                        help = "This GoblinScript is evaluated after the dice are rolled to determine whether this modifier is applied. It sets the default checked state of the checkbox that appears in the post-roll window. Use cast.roll for the dice total and cast.tier for the tier (1, 2, or 3). The player can always override the value manually.",
                        output = "boolean",
                        examples = {
                        },
                        subject = creature.helpSymbols,
                        subjectDescription = "The creature affected by this modifier",
                        symbols = modifier:HelpAdditionalSymbols(helpSymbols),
                    },
                }
            end


            local modtype = modifier:try_get("modtype", "none")

            children[#children+1] = gui.Panel{
                classes = {"formPanel"},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Roll Mod:",
                },

                gui.Dropdown{
                    styles = ThemeEngine.GetStyles(),
                    options = ActivatedAbilityPowerRollBehavior.s_modificationTypes,
                    valign = "center",
                    idChosen = modtype,
                    change = function(element)
                        ---@cast element Dropdown
                        modifier.modtype = element.idChosen
                        Refresh()
                    end,
                }
            }

            children[#children+1] = gui.Panel{
                classes = {"formPanel", cond(modtype ~= "replaceroll" and modtype ~= "appendroll", 'collapsed-anim')},
                gui.Label{
                    classes = {"formLabel"},
                    text = cond(modtype == "replaceroll", "Replace roll with:", "Append to roll:"),
                },
                gui.Input{
                    classes = {"formInput"},
                    width = 260,
                    halign = "left",
                    text = modifier:try_get("replaceText", ""),
                    change = function(element)
                        modifier.replaceText = element.text
                    end,
                }
            }

            children[#children+1] = gui.Panel{
                classes = {"formPanel", cond(modifier.rollType == "project_roll", "collapsed-anim")},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Modify Potency:",
                },

                gui.Dropdown{
                    styles = ThemeEngine.GetStyles(),
                    options = {
                        {
                            id = "none",
                            text = "None",
                        },
                        {
                            id = "1",
                            text = "+1",
                        },
                        {
                            id = "2",
                            text = "+2",
                        },
                        {
                            id = "-1",
                            text = "-1",
                        },
                        {
                            id = "-2",
                            text = "-2",
                        },
                        {
                            id = "custom",
                            text = "Custom",
                        },
                    },
                    valign = "center",
                    idChosen = modifier:try_get("potencymod", "none"),
                    change = function(element)
                        ---@cast element Dropdown
                        modifier.potencymod = element.idChosen
                        Refresh()
                    end,
                }
            }

            if modifier:try_get("potencymod") == "custom" then
                children[#children+1] = gui.Panel{
                    classes = {"formPanel"},
                    gui.Label{
                        classes = {"formLabel"},
                        text = "Custom Potency:",
                    },

                    gui.GoblinScriptInput{
                        value = modifier:try_get("customPotency", ""),
                        change = function(element)
                            modifier.customPotency = element.value
                            Refresh()
                        end,

                        documentation = {
                            domains = modifier:Domains(),
                            help = string.format("This GoblinScript is used to determine the custom potency value for the roll."),
                            output = "number",
                            examples = {
                            },
                            subject = creature.helpSymbols,
                            subjectDescription = "The creature affected by this modifier",
                            symbols = modifier:HelpAdditionalSymbols(g_powerRollSymbols),
                        },
                    }
                }
            end

            local resistanceHelpSymbols = DeepCopy(g_powerRollSymbols)
            resistanceHelpSymbols.resistance = {
                name = "Resistance",
                type = "number",
                desc = "The target's base characteristic value for potency resistance.",
            }

            children[#children+1] = gui.Panel{
                classes = {"formPanel", cond(modifier.rollType == "project_roll", "collapsed-anim")},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Modify Resistance:",
                },

                gui.GoblinScriptInput{
                    value = modifier:try_get("resistanceFormula", ""),
                    change = function(element)
                        modifier.resistanceFormula = element.value
                        Refresh()
                    end,

                    documentation = {
                        domains = modifier:Domains(),
                        help = "Formula for the target's effective characteristic value during potency resistance checks. Use 'resistance' to reference the base characteristic value. Leave blank for no modification.",
                        output = "number",
                        examples = {
                            {script = "min(6, resistance + 1)", text = "Add 1 to the characteristic, capped at 6"},
                            {script = "resistance + 2", text = "Add 2 to the characteristic (no cap)"},
                            {script = "max(3, resistance)", text = "Characteristic is at least 3"},
                        },
                        subject = creature.helpSymbols,
                        subjectDescription = "The creature affected by this modifier",
                        symbols = modifier:HelpAdditionalSymbols(resistanceHelpSymbols),
                    },
                }
            }

            if options.triggered then
                children[#children+1] = gui.Check{
                    styles = ThemeEngine.GetStyles(),
                    style = {
                        height = 30,
                        width = 160,
                        fontSize = 18,
                        halign = "left",
                    },

                    text = "Change Target",
                    value = modifier:try_get("changeTarget", false),
                    change = function(element)
                        modifier.changeTarget = element.value
                        --Lets the trigger editor around this one show or hide options that only apply to retargets.
                        if options.changeTargetChanged ~= nil then
                            options.changeTargetChanged()
                        end
                        Refresh()
                    end,
                }

                if modifier:try_get("changeTarget", false) then

                    --Lines of Force: selecting a new target is optional, so the
                    --original target stays pickable in the retarget picker.
                    children[#children+1] = gui.Check{
                        styles = ThemeEngine.GetStyles(),
                        style = {
                            height = 30,
                            width = 260,
                            fontSize = 18,
                            halign = "left",
                        },

                        text = "Allow Keeping Original Target",
                        value = modifier:try_get("changeTargetAllowOriginal", false),
                        change = function(element)
                            modifier.changeTargetAllowOriginal = element.value
                            Refresh()
                        end,
                    }

                    local helpSymbols = DeepCopy(CharacterModifier.defaultHelpSymbols)

                    helpSymbols.current = {
                        name = "Current",
                        type = "creature",
                        desc = "The current target of the power roll.",
                    }

                    helpSymbols.target = {
                        name = "Target",
                        type = "creature",
                        desc = "The potential new target of the power roll.",
                    }

                    helpSymbols.triggerer = {
                        name = "Triggerer",
                        type = "creature",
                        desc = "The creature that is triggering this modification.",
                    }

                    helpSymbols.caster = {
                        name = "Caster",
                        type = "creature",
                        desc = "The caster of the power roll.",
                    }

                    children[#children+1] = gui.Panel{
                        classes = {"formPanel"},
                        gui.Label{
                            classes = {"formLabel"},
                            text = "Retarget Range:",
                        },
                        gui.Dropdown{
                            styles = ThemeEngine.GetStyles(),
                            idChosen = modifier:try_get("changeTargetRange", "none"),
                            options = {
                                {
                                    id = "none",
                                    text = "Same as Trigger",
                                },
                                {
                                    id = "ability",
                                    text = "Same as Triggering Ability",
                                },
                                {
                                    id = "distance",
                                    text = "Distance from Triggerer",
                                },
                            },

                            change = function(element)
                                ---@cast element Dropdown
                                modifier.changeTargetRange = element.idChosen
                                Refresh()
                            end,
                        }
                    }

                    if modifier:try_get("changeTargetRange", "none") == "distance" then
                        children[#children+1] = gui.Panel{
                            classes = {"formPanel"},
                            gui.Label{
                                classes = {"formLabel"},
                                text = "Retarget Distance:",
                            },
                            gui.Input{
                                classes = {"formInput"},
                                width = 40,
                                halign = "left",
                                characterLimit = 3,
                                text = modifier:try_get("changeTargetDistance", 0),
                                change = function(element)
                                    if tonumber(element.text) ~= nil then
                                        modifier.changeTargetDistance = tonumber(element.text)
                                    else 
                                        element.text = modifier:try_get("changeTargetDistance", 0)
                                    end
                                    Refresh()
                                end,
                            }
                        }
                    end

                    children[#children+1] = gui.Panel{
                        classes = {"formPanel"},
                        gui.Label{
                            classes = {"formLabel"},
                            text = "Retarget Filter:",
                        },
                        gui.GoblinScriptInput{
                            value = modifier:try_get("changeTargetFilter", ""),
                            change = function(element)
                                modifier.changeTargetFilter = element.value
                                Refresh()
                            end,

                            documentation = {
                                domains = modifier:Domains(),
                                help = string.format("This GoblinScript is used to determine the target of the power roll."),
                                output = "creature",
                                examples = {
                                },
                                subject = creature.helpSymbols,
                                subjectDescription = "The creature that is triggering this modification. Only available if this modifier is triggered.",
                                symbols = helpSymbols,
                            },
                        }
                    }

                    --Reasoned retarget filters: in addition to the all-inclusive
                    --filter above, these mark a target as invalid (with a reason
                    --surfaced to the user as a tooltip) rather than hiding it.
                    local reasonedFilters = modifier:try_get("changeTargetReasonedFilters", {})

                    if #reasonedFilters > 0 then
                        children[#children+1] = gui.Label{
                            classes = {"formLabel"},
                            width = "auto",
                            height = "auto",
                            halign = "left",
                            tmargin = 6,
                            text = "Reasoned Filters:",
                        }
                    end

                    for index,reasonedFilter in ipairs(reasonedFilters) do
                        children[#children+1] = gui.Panel{
                            classes = {"formPanel"},
                            gui.Label{
                                classes = {"formLabel"},
                                text = "Filter:",
                            },
                            gui.GoblinScriptInput{
                                value = reasonedFilter.formula or "",
                                change = function(element)
                                    reasonedFilter.formula = element.value
                                    Refresh()
                                end,

                                documentation = {
                                    domains = modifier:Domains(),
                                    help = "A target that fails this GoblinScript is still shown but cannot be selected, and the reason below is surfaced to the user as a tooltip.",
                                    output = "boolean",
                                    examples = {
                                    },
                                    subject = creature.helpSymbols,
                                    subjectDescription = "The potential new target of the power roll.",
                                    symbols = helpSymbols,
                                },
                            },
                            gui.Button{
                                classes = {"deleteButton", "sizeXs"},
                                halign = "right",
                                valign = "center",
                                x = 30,
                                press = function()
                                    table.remove(reasonedFilters, index)
                                    modifier.changeTargetReasonedFilters = reasonedFilters
                                    Refresh()
                                end,
                            },
                        }

                        children[#children+1] = gui.Panel{
                            classes = {"formPanel"},
                            gui.Label{
                                classes = {"formLabel"},
                                text = "Reason:",
                            },
                            gui.Input{
                                classes = {"formInput"},
                                width = 300,
                                characterLimit = 200,
                                placeholderText = "Enter reason...",
                                text = reasonedFilter.reason or "",
                                change = function(element)
                                    reasonedFilter.reason = element.text
                                    Refresh()
                                end,
                            },
                        }
                    end

                    children[#children+1] = gui.Button{
                        width = "auto",
                        height = "auto",
                        minWidth = 220,
                        hpad = 16,
                        vpad = 6,
                        borderBox = true,
                        fontSize = 16,
                        halign = "left",
                        text = "Add Reasoned Filter",
                        click = function(element)
                            modifier.changeTargetReasonedFilters = modifier:try_get("changeTargetReasonedFilters", {})
                            modifier.changeTargetReasonedFilters[#modifier.changeTargetReasonedFilters+1] = {
                                formula = "",
                                reason = "",
                            }
                            Refresh()
                        end,
                    }

                    children[#children+1] = gui.Panel{
                        classes = {"formPanel"},
                        gui.Label{
                            classes = {"formLabel"},
                            text = "Retarget Effect:",
                        },

                        gui.Dropdown{
                            styles = ThemeEngine.GetStyles(),
                            options = {
                                {
                                    id = "all",
                                    text = "All Effects",
                                },
                                {
                                    id = "forcemove",
                                    text = "Forced Movement",
                                },
                                {
                                    id = "none",
                                    text = "No Effects",
                                },
                                --the original target keeps the strike and half its
                                --damage; the new one takes the rest of the damage.
                                {
                                    id = "split",
                                    text = "Split Damage",
                                },
                            },
                            valign = "center",
                            idChosen = modifier:try_get("changeTargetEffect", "all"),
                            change = function(element)
                                ---@cast element Dropdown
                                modifier.changeTargetEffect = element.idChosen
                                Refresh()
                            end,
                        }
                    }
                end
            end

            local helpSymbols = DeepCopy(CharacterModifier.defaultHelpSymbols)
            helpSymbols.target = {
                name = "Target",
                type = "creature",
                desc = "The target of the power roll.",
            }

            helpSymbols.triggerer = {
                name = "Triggerer",
                type = "creature",
                desc = "The creature that is triggering this modification. Only available if this modifier is triggered.",
            }

            children[#children+1] = gui.Panel{
                classes = {"formPanel", cond(modifier.rollType == "project_roll", "collapsed-anim")},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Damage:",
                },

                gui.GoblinScriptInput{
					placeholderText = "Enter damage...",
					value = modifier:try_get("damageModifier", ""),
					change = function(element)
						modifier.damageModifier = element.value
                        Refresh()
					end,

					documentation = {
						domains = modifier:Domains(),
						help = string.format("This GoblinScript is used to determine the amount of damage that will be added to the roll."),
						output = "number",
						examples = {
						},
						subject = creature.helpSymbols,
						subjectDescription = "The creature that is attacking",
						symbols = helpSymbols,
					},
				},
            }

            if modifier:try_get("damageModifier", "") ~= "" and not (modifier.rollType == "project_roll") then

                local damageTypeOptions = {}
                damageTypeOptions[#damageTypeOptions+1] = {
                    id = "none",
                    text = "Add to Existing Damage",
                }
                for _,damageType in ipairs(rules.damageTypesAvailable) do
                    damageTypeOptions[#damageTypeOptions+1] = {
                        id = damageType,
                        text = damageType,
                    }
                end

                children[#children+1] = gui.Panel{
                    classes = {"formPanel"},
                    gui.Label{
                        classes = {"formLabel"},
                        text = "Damage Type:",
                    },
                    gui.Dropdown{
                        styles = ThemeEngine.GetStyles(),
                        idChosen = modifier:try_get("damageModifierType", "none"),
                        options = damageTypeOptions,
                        change = function(element)
                            ---@cast element Dropdown
                            modifier.damageModifierType = element.idChosen
                            Refresh()
                        end,
                    }
                }
            end

            children[#children+1] = gui.Panel{
                classes = {"formPanel", cond(modifier.rollType == "project_roll", "collapsed-anim")},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Damage Multiplier:",
                },
                gui.Dropdown{
                    styles = ThemeEngine.GetStyles(),
                    options = {
                        {
                            id = "full",
                            text = "Full Damage",
                        },
                        {
                            id = "half",
                            text = "Half Damage",
                        },
                        {
                            id = "double",
                            text = "Double Damage",
                        },
                        {
                            id = "none",
                            text = "No Damage",
                        }
                    },
                    idChosen = modifier:try_get("damageMultiplier", "full"),
                    change = function(element)
                        ---@cast element Dropdown
                        modifier.damageMultiplier = element.idChosen
                    end,
                }
            }

            local damageTypeOptions = {}
            damageTypeOptions[#damageTypeOptions+1] = {
                id = "none",
                text = "Choose...",
            }
            for _,damageType in ipairs(rules.damageTypesAvailable) do
                damageTypeOptions[#damageTypeOptions+1] = {
                    id = damageType,
                    text = damageType,
                }
            end

            local AddDamageType
            local dropdownDestType = gui.Dropdown{
                styles = ThemeEngine.GetStyles(),
                idChosen = "none",
                fontSize = 12,
                width = 120,
                height = 16,
                options = damageTypeOptions,
                change = function(element)
                    AddDamageType()
                end,
            }

            damageTypeOptions[#damageTypeOptions+1] = {id = "all", text = "All"}

            local dropdownSourceType = gui.Dropdown{
                styles = ThemeEngine.GetStyles(),
                idChosen = "none",
                fontSize = 12,
                width = 120,
                height = 16,
                options = damageTypeOptions,
                change = function(element)
                    AddDamageType()
                end,
            }

            AddDamageType = function()
                if dropdownDestType.idChosen == "none" or dropdownSourceType.idChosen == "none" then
                    return
                end

                --both are damage type ids (strings); "none" returned above.
                local source = dropdownSourceType.idChosen --[[@as string]]
                local destType = dropdownDestType.idChosen --[[@as string]]

                --A source may map to multiple candidate destinations; the user
                --chooses between them at roll time. Single mappings stay stored
                --as a plain string for compatibility with existing content.
                local mappings = modifier:get_or_add("damageTypeMappings", {})
                local existing = mappings[source]
                if existing == nil then
                    mappings[source] = destType
                elseif type(existing) == "table" then
                    local found = false
                    for _,d in ipairs(existing) do
                        if d == destType then
                            found = true
                            break
                        end
                    end
                    if not found then
                        existing[#existing+1] = destType
                    end
                elseif existing ~= destType then
                    mappings[source] = {existing, destType}
                end
                Refresh()
            end

            local damageTypeChildren = {}

            for k,v in sorted_pairs(modifier:try_get("damageTypeMappings", {})) do
                for _,destType in ipairs(CharacterModifier.DamageMappingDestinations(v)) do
                    damageTypeChildren[#damageTypeChildren+1] = gui.Label{
                        text = string.format("%s -> %s", k, destType),
                        width = "auto",
                        height = "auto",
                        fontSize = 14,
                        gui.Button{
                            classes = {"deleteButton", "sizeXxs"},
                            styles = ThemeEngine.GetStyles(),
                            x = 12,
                            halign = "right",
                            valign = "center",
                            press = function()
                                local mappings = modifier.damageTypeMappings
                                local dests = {}
                                for _,d in ipairs(CharacterModifier.DamageMappingDestinations(mappings[k])) do
                                    if d ~= destType then
                                        dests[#dests+1] = d
                                    end
                                end
                                if #dests == 0 then
                                    mappings[k] = nil
                                elseif #dests == 1 then
                                    mappings[k] = dests[1]
                                else
                                    mappings[k] = dests
                                end
                                Refresh()
                            end,
                        },
                    }
                end
            end

            damageTypeChildren[#damageTypeChildren+1] = gui.Panel{
                flow = "horizontal",
                width = "auto",
                height = "auto",
                classes = {cond(modifier.rollType == "project_roll", "collapsed-anim")},

                dropdownSourceType,
                gui.Label{
                    fontSize = 14,
                    bold = true,
                    width = "auto",
                    height = "auto",
                    text = "->",
                    hmargin = 4,
                },
                dropdownDestType,
            }

            children[#children+1] = gui.Panel{
                classes = {"formPanel", cond(modifier.rollType == "project_roll", "collapsed-anim")},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Damage Type:",
                },
                gui.Panel{
                    width = 300,
                    height = "auto",
                    halign = "left",
                    flow = "vertical",
                    children = damageTypeChildren,
                }
            }

            --Lets each target of a multi-target roll pick its own damage type.
            local hasDamageTypeChoice = false
            for _,v in pairs(modifier:try_get("damageTypeMappings", {})) do
                if #CharacterModifier.DamageMappingDestinations(v) > 1 then
                    hasDamageTypeChoice = true
                end
            end
            if hasDamageTypeChoice and modifier.rollType ~= "project_roll" then
                children[#children+1] = gui.Check{
                    styles = ThemeEngine.GetStyles(),
                    style = {
                        height = 30,
                        width = 300,
                        fontSize = 18,
                        halign = "left",
                    },
                    text = "Choose Damage Type Per Target",
                    value = modifier:try_get("damageTypeChoicePerTarget", false),
                    change = function(element)
                        modifier.damageTypeChoicePerTarget = element.value
                        Refresh()
                    end,
                }
            end

            children[#children+1] = gui.Panel{
                classes = {"formPanel", cond(modifier.rollType == "project_roll", "collapsed-anim")},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Surges:",
                },

                gui.GoblinScriptInput{
					placeholderText = "Enter surges...",
					value = modifier:try_get("surges", ""),
					change = function(element)
						modifier.surges = element.value
                        Refresh()
					end,

					documentation = {
						domains = modifier:Domains(),
						help = string.format("This GoblinScript is used to determine the amount of surges that will be added to the roll."),
						output = "number",
						examples = {
						},
						subject = creature.helpSymbols,
						subjectDescription = "The creature that is attacking",
						symbols = helpSymbols,
					},
				},
            }

            if modifier:try_get("surges", "") ~= "" then
                children[#children+1] = gui.Check{
                    styles = ThemeEngine.GetStyles(),
                    text = "Surges can be Kept",
                    value = modifier:try_get("surgesCanBeKept", false),
                    change = function(element)
                        modifier.surgesCanBeKept = element.value
                        Refresh()
                    end,
                }
            end

            children[#children+1] = gui.Panel{
                classes = {"formPanel", cond(modifier:try_get("rollRequirement") ~= "surges", "collapsed-anim")},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Change Surge Damage to:",
                },
                gui.Dropdown{
                    styles = ThemeEngine.GetStyles(),
                    idChosen = modifier:try_get("surgeDamageType", "none"),
                    options = rules.damageTypesAvailable,
                    change = function(element)
                        ---@cast element Dropdown
                        modifier.surgeDamageType = element.idChosen
                        Refresh()
                    end,
                },
            }

            local adjustmentsSymbols = modifier:HelpAdditionalSymbols(helpSymbols)
            adjustmentsSymbols.charges = {
                name = "Charges",
                type = "number",
                desc = "The number of applications of this adjustment being applied.",
            }

            children[#children+1] = gui.Panel{
                classes = {"formPanel", cond(modifier.rollType == "project_roll", "collapsed-anim")},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Adjustments:",
                },

                gui.Panel{
                    width = "auto",
                    height = "auto",
                    halign = "left",
                    flow = "vertical",
                    create = function(element)
                        local children = {}
                        local adjustments = modifier:try_get("adjustments", {})
                        for i,adjustment in ipairs(adjustments) do
                            local panel = gui.Panel{
                                flow = "horizontal",
                                width = "auto",
                                height = 30,
                                halign = "left",
                                gui.Dropdown{
                                    styles = ThemeEngine.GetStyles(),
                                    width = 120,
                                    halign = "left",
                                    options = {
                                        {
                                            id = "push",
                                            text = "push",
                                        },
                                        {
                                            id = "pull",
                                            text = "pull",
                                        },
                                        {
                                            id = "slide",
                                            text = "slide",
                                        },
                                        {
                                            id = "jump",
                                            text = "jump",
                                        },
                                        {
                                            id = "any",
                                            text = "any",
                                        },
                                    },
                                    idChosen = adjustment.type,
                                    change = function(element)
                                        ---@cast element Dropdown
                                        adjustments[i].type = element.idChosen
                                        Refresh()
                                    end,
                                },

                                gui.Dropdown{
                                    styles = ThemeEngine.GetStyles(),
                                    width = 110,
                                    halign = "left",
                                    options = {
                                        {
                                            id = "add",
                                            text = "add",
                                        },
                                        {
                                            id = "multiply",
                                            text = "multiply",
                                        },
                                    },
                                    idChosen = adjustment.operation or "add",
                                    change = function(element)
                                        ---@cast element Dropdown
                                        adjustments[i].operation = element.idChosen
                                        Refresh()
                                    end,
                                },

                                gui.GoblinScriptInput{
                                    placeholderText = "Enter adjustment...",
                                    value = adjustment.value,
                                    width = 180,
                                    change = function(element)
                                        adjustment.value = element.value
                                        Refresh()
                                    end,

                                    documentation = {
                                        domains = modifier:Domains(),
                                        help = string.format("This GoblinScript is used to determine the adjustment made to the power table value."),
                                        output = "number",
                                        examples = {
                                        },
                                        subject = creature.helpSymbols,
                                        subjectDescription = "The creature affected by this modifier",
                                        symbols = adjustmentsSymbols,
                                    },
                                },

                                gui.Button{
                                    classes = {"deleteButton", "sizeXs"},
                                    valign = "center",
                                    lmargin = 8,
                                    click = function()
                                        table.remove(adjustments, i)
                                        Refresh()
                                    end,
                                }
                            }

                            children[#children+1] = panel
                        end

                        children[#children+1] = gui.Button{
                            classes = {"addButton", "sizeXs"},
                            halign = "left",
                            click = function(element)
                                adjustments[#adjustments+1] = {
                                    type = "push",
                                    value = 1,
                                }
                                modifier.adjustments = adjustments
                                Refresh()
                            end,
                        }

                        element.children = children
                    end,
                },
            }

            --Replace Forced Movement: rewrites the movement-type word in each tier
            --(e.g. push -> slide). Stored as modifier.replaceForcedMovement = {from=, to=}.
            local replaceForcedMovement = modifier:try_get("replaceForcedMovement")
            children[#children+1] = gui.Panel{
                classes = {"formPanel", cond(modifier.rollType == "project_roll", "collapsed-anim")},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Replace Movement:",
                },
                gui.Panel{
                    flow = "horizontal",
                    width = "auto",
                    height = 30,
                    halign = "left",
                    gui.Dropdown{
                        styles = ThemeEngine.GetStyles(),
                        width = 110,
                        halign = "left",
                        textDefault = "(none)",
                        options = {
                            { id = "none", text = "(none)"},
                            { id = "any", text = "any"},
                            { id = "push", text = "push"},
                            { id = "pull", text = "pull"},
                            { id = "slide", text = "slide"},
                        },
                        idChosen = (replaceForcedMovement and replaceForcedMovement.from) or "none",
                        change = function(element)
                            ---@cast element Dropdown
                            if element.idChosen == "none" then
                                modifier.replaceForcedMovement = nil
                            else
                                local r = modifier:get_or_add("replaceForcedMovement", {})
                                r.from = element.idChosen
                                r.to = r.to or "slide"
                            end
                            Refresh()
                        end,
                    },
                    gui.Label{
                        text = "->",
                        textAlignment = "center",
                        halign = "center",
                        valign = "center",
                        fontSize = 22,
                        width = 40,
                        height = "auto",
                    },
                    gui.Dropdown{
                        styles = ThemeEngine.GetStyles(),
                        width = 110,
                        halign = "left",
                        classes = {cond(replaceForcedMovement == nil, "collapsed")},
                        options = {
                            { id = "push", text = "push"},
                            { id = "pull", text = "pull"},
                            { id = "slide", text = "slide"},
                        },
                        idChosen = (replaceForcedMovement and replaceForcedMovement.to) or "slide",
                        change = function(element)
                            ---@cast element Dropdown
                            local r = modifier:get_or_add("replaceForcedMovement", {})
                            r.to = element.idChosen
                            r.from = r.from or "push"
                            Refresh()
                        end,
                    },
                },
            }

            children[#children+1] = gui.Check{
                styles = ThemeEngine.GetStyles(),
                classes = {cond(modifier.rollType == "project_roll", "collapsed-anim")},
                style = {
                    height = 30,
                    width = 260,
                    fontSize = 18,
                    halign = "left",
                },
                text = "Negate Forced Movement",
                hover = gui.Tooltip("The target is not pushed, pulled or slid. The custom trigger gets the distance it would have moved as Cast.Negated Forced Movement."),
                value = modifier:try_get("negateForcedMovement", false),
                change = function(element)
                    modifier.negateForcedMovement = element.value
                    Refresh()
                end,
            }

            local hasVerticalAdjustment = false
            for _,adj in ipairs(modifier:try_get("adjustments", {})) do
                if adj.type == "push" or adj.type == "pull" or adj.type == "slide" then
                    hasVerticalAdjustment = true
                    break
                end
            end

            children[#children+1] = gui.Panel{
                classes = {"formPanel", cond(not hasVerticalAdjustment, "collapsed-anim")},
                gui.Label{
                    classes = {"formLabel"},
                    text = "",
                },
                gui.Check{
                    styles = ThemeEngine.GetStyles(),
                    style = {
                        height = 30,
                        width = 160,
                        fontSize = 18,
                        halign = "left",
                    },
                    text = "Add Vertical",
                    value = modifier:try_get("vertical", false),
                    change = function(element)
                        modifier.vertical = element.value
                        Refresh()
                    end,
                },
            }

            children[#children+1] = gui.Panel{
                classes = {"formPanel", cond(modifier.rollType == "project_roll", "collapsed-anim")},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Add to Table:",
                    hover = function(element)
                        gui.Tooltip("This will add the text to the end of all tiers of the power roll. You can use something like Shift 2/3/4 to apply different amounts to each tier.")(element)
                    end,
                },

                gui.Input{
                    classes = {"formInput"},
                    width = 260,
                    text = modifier:try_get("addText", ""),
                    change = function(element)
                        modifier.addText = element.text
                        Refresh()
                    end,
                },
            }

            --Optional opt-in: also fire the "Add to Table" rule on the owning
            --creature's free strikes (which resolve as flat damage and skip
            --the power-roll modifier pipeline). The activation condition and
            --keyword filters above still gate the modifier per free strike.
            --Hidden when addText is empty since there's nothing to add.
            local addTextTrimmed = trim(modifier:try_get("addText", ""))
            local hideApplyToFreeStrikes = (modifier.rollType == "project_roll") or (addTextTrimmed == "")
            children[#children+1] = gui.Panel{
                classes = {"formPanel", cond(hideApplyToFreeStrikes, "collapsed-anim")},
                gui.Label{
                    classes = {"formLabel"},
                    text = "",
                },
                gui.Check{
                    styles = ThemeEngine.GetStyles(),
                    style = {
                        height = 30,
                        width = 260,
                        fontSize = 18,
                        halign = "left",
                    },
                    text = "Also Apply to Monster Free Strikes",
                    value = modifier:try_get("applyToFreeStrikes", false),
                    hover = function(element)
                        gui.Tooltip("When checked, this modifier's 'Add to Table' rule will also fire when the creature uses a free strike (monster or companion). The modifier's activation condition and keyword filters still gate it.")(element)
                    end,
                    change = function(element)
                        modifier.applyToFreeStrikes = element.value
                        Refresh()
                    end,
                },
            }

            children[#children+1] = gui.Panel{
                classes = {"formPanel", "formPanel-inline", cond(modifier.rollType == "project_roll", "collapsed-anim")},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Replace in Table:",
                    hover = function(element)
                        gui.Tooltip("This will replace text in the power table with new text.")(element)
                    end,
                },

                gui.Input{
                    classes = {"formInput"},
                    width = 114,
                    placeholderText = "Replace...",
                    text = modifier:try_get("replacePattern", ""),
                    change = function(element)
                        modifier.replacePattern = element.text
                        Refresh()
                    end,
                },

                gui.Input{
                    classes = {"formInput"},
                    width = 114,
                    lmargin = 12,
                    placeholderText = "New Text...",
                    text = modifier:try_get("replaceText", ""),
                    change = function(element)
                        modifier.replaceText = element.text
                        Refresh()
                    end,
                },

            }



            if options.triggered then
                children[#children+1] = gui.Check{
                    styles = ThemeEngine.GetStyles(),
                    style = {
                        height = 30,
                        width = 160,
                        fontSize = 18,
                        halign = "left",
                    },

                    text = "Has Trigger Before Ability",
                    value = modifier:try_get("hasTriggerBefore", false),
                    change = function(element)
                        modifier.hasTriggerBefore = element.value
                        if element.value and modifier:has_key("triggerBefore") == false then
                            --The event id is never consulted for a modifier-fired
                            --trigger; "custom" just labels it honestly.
                            modifier.triggerBefore = TriggeredAbility.Create{
                                trigger = "custom",
                            }
                        end
                        Refresh()
                    end,
                }

                if modifier:try_get("hasTriggerBefore", false) then
                    children[#children+1] = gui.Button{
                        classes = {"sizeL"},
                        halign = "left",
                        width = 220,
                        text = "Edit Trigger",
                        click = function(element)
                            local fn = function(element, modifier, savefn)
                                if modifier:has_key("triggerBefore") then
                                    element.root:AddChild(modifier.triggerBefore:ShowEditActivatedAbilityDialog{
                                        title = "Edit Trigger",
                                        customTriggerContext = {
                                            note = "Fires when this trigger is activated, before the triggering ability resolves.",
                                        },
                                        destroy = savefn,
                                    })
                                end
                            end
            
                            element.root:FireEventTree("editCompendiumFeature", modifier, fn)
            
                            fn(element, modifier)
                        end,
                    }

                    children[#children+1] = gui.Panel{
                        classes = {"formPanel"},
                        gui.Label{
                            classes = {"formLabel"},
                            text = "Activation Criteria:",
                            hover = gui.Tooltip("After the Trigger has run this formula will be used to determine whether the modification will apply."),
                        },
                        gui.GoblinScriptInput{
                            value = modifier:try_get("triggerBeforeCondition", ""),
                            change = function(element)
                                modifier.triggerBeforeCondition = element.value
                                Refresh()
                            end,

                            documentation = {
                                domains = modifier:Domains(),
                                help = string.format("This GoblinScript is used to determine whether or not this modifier will be applied to a given roll. It determines the default value for the checkbox that appears next to it when the roll occurs. The player can always override the value manually."),
                                output = "boolean",
                                examples = {
                                },
                                subject = creature.helpSymbols,
                                subjectDescription = "The creature affected by this modifier",
                                symbols = modifier:HelpAdditionalSymbols(helpSymbols),
                            },
                        }
                    }
                end
            end

            children[#children+1] = gui.Check{
                styles = ThemeEngine.GetStyles(),
				style = {
					height = 30,
					width = 160,
					fontSize = 18,
					halign = "left",
				},

				text = "Has Custom Trigger",
				value = modifier:try_get("hasCustomTrigger", false),
				change = function(element)
					modifier.hasCustomTrigger = element.value
					if element.value and modifier:has_key("customTrigger") == false then
						--The event id is never consulted for a modifier-fired
						--trigger; "custom" just labels it honestly.
						--modifierCustomTrigger makes the Target dropdown offer
						--the contextual creatures (Ability Caster/Target,
						--Triggerer) the roll dialog installs at fire time.
						modifier.customTrigger = TriggeredAbility.Create{
							trigger = "custom",
							modifierCustomTrigger = true,
						}
					end
					Refresh()
				end,
			}

			if modifier:try_get("hasCustomTrigger", false) then
				children[#children+1] = gui.Button{
                    classes = {"sizeL"},
					halign = "left",
					width = 220,
					text = "Edit Trigger",
					click = function(element)
                        local fn = function(element, modifier, savefn)
                            if modifier:has_key("customTrigger") then
                                element.root:AddChild(modifier.customTrigger:ShowEditActivatedAbilityDialog{
                                    title = "Edit Trigger",
                                    customTriggerContext = {
                                        note = "Fires automatically after a roll this modifier applies to resolves.",
                                        subjectOptions = true,
                                        --Help entries for the symbols installed on the
                                        --modifier at roll time (see the
                                        --InstallSymbolsFromContext call in DSRollDialog).
                                        symbols = {
                                            abilitycaster = {
                                                name = "Ability Caster",
                                                type = "creature",
                                                desc = "The creature that used the ability whose roll this modifier applied to.",
                                            },
                                            abilitytarget = {
                                                name = "Ability Target",
                                                type = "creature",
                                                desc = "The creature targeted by the roll this modifier applied to.",
                                            },
                                            triggerer = {
                                                name = "Triggerer",
                                                type = "creature",
                                                desc = "The creature whose modifier fired this trigger (usually the modifier's owner).",
                                            },
                                            tier = {
                                                name = "Tier",
                                                type = "number",
                                                desc = "The tier result of the power roll this modifier applied to.",
                                            },
                                        },
                                    },
                                    destroy = savefn,
                                })
                            end
                        end
        
                        element.root:FireEventTree("editCompendiumFeature", modifier, fn)
        
                        fn(element, modifier)
					end,
				}
			end

            element.children = children
        end

        Refresh()
    end,
}

function CharacterModifier:DescribeModifyPowerRoll(modContext, creature, rollType, options)
    if self:ShouldShowInPowerRollDialog(modContext, creature, rollType, options) then
        return {
            modifier = self,
            context = modContext,
        }
    end

    return nil
end

function CharacterModifier:ShouldShowInPowerRollDialog(modContext, creature, rollType, options)
	local typeInfo = CharacterModifier.TypeInfo[self.behavior] or {}
    local shouldShow = typeInfo.shouldShowInPowerRollDialog
    if shouldShow ~= nil then
        --An imbued weapon marked only Melee gives none of its bonuses to ranged abilities, and vice versa.
        if DSImbuement.IsWeaponRangeMismatch(modContext, options) then
            return false
        end
        self:InstallSymbolsFromContext(modContext)
        self:InstallSymbolsFromContext(options)
        local result = shouldShow(self, creature, rollType, nil, options)
        return result
    end

    return false
end

function CharacterModifier:HintModifyPowerRolls(modContext, creature, rollType, options)
	local typeInfo = CharacterModifier.TypeInfo[self.behavior] or {}
    local hint = typeInfo.hintPowerRoll
    if hint ~= nil then
        local result = hint(self, creature, rollType, options)
        return result
    end

    return nil
end

function CharacterModifier:ShouldShowInPowerRollDialogAfter(modContext, creature, rollType, options)
    local typeInfo = CharacterModifier.TypeInfo[self.behavior] or {}
    local shouldShow = typeInfo.shouldShowInPowerRollDialogAfterRoll
    if shouldShow ~= nil then
        self:InstallSymbolsFromContext(modContext)
        self:InstallSymbolsFromContext(options)
        return shouldShow(self, creature, rollType, nil, options)
    end
    return false
end

function CharacterModifier:DescribeModifyPowerRollAfter(modContext, creature, rollType, options)
    if self:ShouldShowInPowerRollDialogAfter(modContext, creature, rollType, options) then
        return {
            modifier = self,
            context = modContext,
        }
    end
    return nil
end

function CharacterModifier:HintModifyPowerRollsAfter(modContext, creature, rollType, options)
    local typeInfo = CharacterModifier.TypeInfo[self.behavior] or {}
    local hint = typeInfo.hintPowerRollAfter
    if hint ~= nil then
        self:InstallSymbolsFromContext(modContext)
        self:InstallSymbolsFromContext(options)
        return hint(self, creature, rollType, options)
    end
    return nil
end

function CharacterModifier:ModifyPowerRolls(modContext, creature, rollType, roll, options)
	local typeInfo = CharacterModifier.TypeInfo[self.behavior] or {}
    local modifyPowerRoll = typeInfo.modifyPowerRoll
    if modifyPowerRoll ~= nil then
        self:InstallSymbolsFromContext(modContext)
        self:InstallSymbolsFromContext(options)
        return modifyPowerRoll(self, creature, rollType, roll, options)
    end

    return roll
end

function CharacterModifier:ModifyPowerRollCasting(modContext, creature, ability, options)
    local typeInfo = CharacterModifier.TypeInfo[self.behavior] or {}
    local modifyPowerRollCasting = typeInfo.modifyPowerRollCasting
    if modifyPowerRollCasting ~= nil then
        self:InstallSymbolsFromContext(modContext)
        self:InstallSymbolsFromContext(options)
        return modifyPowerRollCasting(self, creature, ability, options)
    end

    return nil
end

function CharacterModifier:ApplyToRoll(context, casterCreature, targetCreature, rollType, roll)
    local result = self:ModifyPowerRolls(context, casterCreature, rollType, roll, {})
    return result
end

function CharacterModifier:ApplyToRollLateness()
    local typeInfo = CharacterModifier.TypeInfo[self.behavior] or {}
    if typeInfo.applyToRollLateness ~= nil then
        return typeInfo.applyToRollLateness(self)
    end

    return 0
end

function CharacterModifier:HasRenderOnRoll()
    local typeInfo = CharacterModifier.TypeInfo[self.behavior] or {}
    if typeInfo.renderOnRoll ~= nil then
        return true
    end

    return false
end

function CharacterModifier:RenderOnRoll(rollInfo, triggerInfo, targetPanel)
    local typeInfo = CharacterModifier.TypeInfo[self.behavior] or {}
    if typeInfo.renderOnRoll ~= nil then
        typeInfo.renderOnRoll(self, rollInfo, triggerInfo, targetPanel)
    end
end

--returns "buff", "debuff", or nil
function CharacterModifier:BuffOrDebuff(context)
    local typeInfo = CharacterModifier.TypeInfo[self.behavior] or {}
    if typeInfo.buffOrDebuff ~= nil then
        return typeInfo.buffOrDebuff(self, context)
    end
end

-- ============================================================
-- ABILITY CUSTOMISATION (CORE)
-- Allows players to personalise each ability on their character:
--   * Rename the ability (display only; original name preserved for GoblinScript)
--   * Override flavour text
--   * Add character speech variations (spoken when the ability is cast)
--   * Add a flat damage bonus and/or potency bonus (via ModifyPowerRoll)
--   * Adjust range fields based on the ability's targeting type
--
-- Data is stored per-character in creature.abilityCustomisations,
-- keyed by the lower-cased original ability name.  The dialog is opened
-- from the character sheet via ActivatedAbility:ShowCustomisationDialog.
-- ============================================================

-- Default field on creature: per-ability customisation overrides.
-- Keyed by lower-cased original ability name; values are plain tables.
creature.abilityCustomisations = {}

-- ---------------------------------------------------------------------------
-- CharacterModifier type: abilitycustomisation
-- ---------------------------------------------------------------------------
CharacterModifier.RegisterType('abilitycustomisation', 'Ability Customisation')

CharacterModifier.TypeInfo.abilitycustomisation = {
    init = function(modifier)
    end,

    -- willModifyAbility is only called from SynthesizeAbilities (cast-spell
    -- behavior) and is not on the hot path for GetActivatedAbilities.
    -- Return true conservatively; all gate logic lives in modifyAbility.
    willModifyAbility = function(modifier, creature, ability)
        return true
    end,

    modifyAbility = function(modifier, creature, ability)
        local customisations = modifier:try_get("_tmp_customisations")
        if customisations == nil then return ability end

        -- Key by original name in case another modifier renamed the ability first.
        local key = string.lower(ability.name)
        local origName = ability:try_get("_tmp_originalName")
        if origName ~= nil then key = string.lower(origName) end

        local data = customisations[key]
        if data == nil then return ability end

        local displayName        = data.displayName      or ""
        local flavorText         = data.flavorText        or ""
        local variations         = data.variations        or {}
        local damageBonus        = data.damageBonus       or 0
        local potencyBonus       = data.potencyBonus      or 0
        local damageTypeMappings = data.damageTypeMappings or {}
        local rangeBonus         = data.rangeBonus        or 0
        local meleeRangeBonus    = data.meleeRangeBonus   or 0
        local rangedRangeBonus   = data.rangedRangeBonus  or 0
        local burstBonus         = data.burstBonus        or 0
        local cubeBonus          = data.cubeBonus         or 0
        local cubeWithinBonus    = data.cubeWithinBonus   or 0
        local lineLengthBonus    = data.lineLengthBonus   or 0
        local lineWidthBonus     = data.lineWidthBonus    or 0
        local lineWithinBonus    = data.lineWithinBonus   or 0

        local hasDamageTypeMappings = next(damageTypeMappings) ~= nil

        local hasChange =
            displayName ~= "" or flavorText ~= "" or #variations > 0
            or damageBonus ~= 0 or potencyBonus ~= 0 or hasDamageTypeMappings
            or rangeBonus ~= 0 or meleeRangeBonus ~= 0 or rangedRangeBonus ~= 0
            or burstBonus ~= 0
            or cubeBonus ~= 0 or cubeWithinBonus ~= 0
            or lineLengthBonus ~= 0 or lineWidthBonus ~= 0 or lineWithinBonus ~= 0
        if not hasChange then return ability end

        ability = ability:MakeTemporaryClone()

        -- Display name override (original preserved for GoblinScript).
        if displayName ~= "" then
            ability._tmp_originalName = ability:try_get("_tmp_originalName") or ability.name
            ability.name = displayName
        end

        -- Flavor text override.
        if flavorText ~= "" then
            ability.flavor = flavorText
        end

        -- Character speech (spoken when cast; applyto="caster" targets self).
        if #variations > 0 then
            local speechBehavior = ActivatedAbilityCharacterSpeechBehavior.new{
                applyto    = "caster",
                variations = DeepCopy(variations),
            }
            ability.behaviors[#ability.behaviors+1] = speechBehavior
        end

        -- Damage / potency / damage-type conversion via
        -- ActivatedAbilityModifyPowerRollBehavior.
        if damageBonus ~= 0 or potencyBonus ~= 0 or hasDamageTypeMappings then
            local behaviorGuid = dmhub.GenerateGuid()
            local powerMod = CharacterModifier.new{
                guid        = dmhub.GenerateGuid(),
                sourceguid  = behaviorGuid,
                name        = "Ability Customisation",
                description = "",
                behavior    = "power",
                domains     = {},
            }
            CharacterModifier.TypeInfo.power.init(powerMod)
            powerMod.rollType            = "ability_power_roll"
            powerMod.activationCondition = true
            if damageBonus ~= 0 then
                powerMod.damageModifier = tostring(damageBonus)
            end
            if potencyBonus ~= 0 then
                powerMod.potencymod = tostring(potencyBonus)
            end
            if hasDamageTypeMappings then
                powerMod.damageTypeMappings = DeepCopy(damageTypeMappings)
            end
            ability.behaviors[#ability.behaviors+1] = ActivatedAbilityModifyPowerRollBehavior.new{
                guid     = behaviorGuid,
                modifier = powerMod,
            }
        end

        -- Range adjustments (spinner values are in squares; convert to world units).
        -- ability.range/radius/lineDistance may hold a plain number OR a GoblinScript
        -- formula string (e.g. "3 + level"). Adding a number straight to a formula
        -- string errors ("attempt to add a 'string' with a 'number'"), so formula
        -- values are extended as a GoblinScript addition instead, mirroring the
        -- string-vs-number handling in the "range" ability modifier above.
        --
        -- The result is floored at 0: a negative dimension (e.g. a cube edge
        -- driven below zero by a negative bonus) crashes the engine's shape fill
        -- with an out-of-memory error, since the fill loop treats the negative
        -- extent as effectively unbounded. For formula strings the floor is
        -- applied as GoblinScript max(0, ...) so it also holds after the formula
        -- resolves at runtime.
        local function AddBonus(current, bonus, default)
            if type(current) == "string" and tonumber(current) == nil then
                return string.format("max(0, (%s) + %s)", current, tostring(bonus))
            end
            return math.max(0, tonum(current, default) + bonus)
        end

        local ups = dmhub.unitsPerSquare
        local tt  = ability:try_get("targetType", "")
        if tt == "all" then
            -- Burst: radius is stored in ability.range.
            if burstBonus ~= 0 then
                ability.range = AddBonus(ability.range, burstBonus * ups, ups)
            end
        elseif tt == "cube" then
            -- Cube: edge size in ability.radius, within distance in ability.range.
            if cubeBonus ~= 0 then
                ability.radius = AddBonus(ability.radius, cubeBonus * ups, ups)
            end
            if cubeWithinBonus ~= 0 then
                ability.range = AddBonus(ability.range, cubeWithinBonus * ups, ups)
            end
        elseif tt == "line" then
            -- Line: length in ability.range, width in ability.radius,
            --       within in ability.lineDistance (squares, not world units).
            if lineLengthBonus ~= 0 then
                ability.range = AddBonus(ability.range, lineLengthBonus * ups, ups)
            end
            if lineWidthBonus ~= 0 then
                ability.radius = AddBonus(ability.radius, lineWidthBonus * ups, ups)
            end
            if lineWithinBonus ~= 0 then
                ability.lineDistance = AddBonus(ability.lineDistance, lineWithinBonus, 1)
            end
        else
            -- Melee, ranged, self, etc.: standard range field.
            --
            -- An ability with both the Melee and Ranged keywords gets bifurcated
            -- (ActivatedAbility:BifurcateIntoMeleeAndRanged) into separate melee
            -- and ranged variations for the action bar, each carrying its own
            -- range. Modifiers run once on the merged ability and once on each
            -- variation (variation objects are already temporary clones, so
            -- MakeTemporaryClone -- and the mutations below -- apply in place
            -- even though the per-variation call's return value is discarded by
            -- the caller). Prefer the variation-specific bonus so melee and
            -- ranged can be tuned independently; the merged (non-split) ability
            -- and any ability without both keywords keeps using the plain
            -- rangeBonus.
            if ability:try_get("isMeleeVariation", false) then
                if meleeRangeBonus ~= 0 then
                    ability.range = AddBonus(ability.range, meleeRangeBonus * ups, ups)
                end
            elseif ability:try_get("isRangedVariation", false) then
                if rangedRangeBonus ~= 0 then
                    ability.range = AddBonus(ability.range, rangedRangeBonus * ups, ups)
                end
            elseif rangeBonus ~= 0 then
                ability.range = AddBonus(ability.range, rangeBonus * ups, ups)
            end
        end

        return ability
    end,

    createEditor = function(modifier, element)
        -- Customisation is accessed through ShowCustomisationDialog, not an
        -- inline modifier editor.  Nothing needed here.
    end,
}

-- ---------------------------------------------------------------------------
-- Inject the customisation modifier into every creature's modifier pipeline
-- whenever creature.abilityCustomisations is non-empty.
-- ---------------------------------------------------------------------------
creature.RegisterFeatureCalculation{
    id = "abilitycustomisation_core",
    FillFeatures = function(c, features)
        local customisations = c:try_get("abilityCustomisations") or {}
        if next(customisations) == nil then return end

        local modifier = CharacterModifier.new{
            guid     = "abilitycustomisation_core",
            name     = "Ability Customisation",
            behavior = "abilitycustomisation",
        }
        -- _tmp_ prefix: transient, not serialized.  Rebuilt each cycle.
        modifier._tmp_customisations = customisations

        local pseudoFeature = {
            FillModifiers = function(self, creature, result)
                result[#result+1] = { mod = modifier }
            end,
        }
        features[#features+1] = pseudoFeature
    end,
}

-- ---------------------------------------------------------------------------
-- Compatibility patches
-- Guards prevent double-application when the external
-- Character_Ability_Customisation_e94f mod is also installed.
-- ---------------------------------------------------------------------------

-- Patch 1: GoblinScript Ability.Name returns the pre-rename name.
if not rawget(_G, "g_abilityCust_namePatchApplied") then
    _G.g_abilityCust_namePatchApplied = true
    local _origLookupName = ActivatedAbility.lookupSymbols.name
    ActivatedAbility.lookupSymbols.name = function(c)
        local orig = c:try_get("_tmp_originalName")
        if orig ~= nil then return orig end
        return _origLookupName(c)
    end
end

-- Patch 2: Named invoke lookup can find renamed abilities by temporarily
-- restoring original names during GetActivatedAbilities.
if not rawget(_G, "g_abilityCust_invokePatchApplied") then
    _G.g_abilityCust_invokePatchApplied = true

    local g_invokeLookupActive = false

    local _origGetActivatedAbilities = creature.GetActivatedAbilities
    function creature:GetActivatedAbilities(options)
        local abilities = _origGetActivatedAbilities(self, options)
        if g_invokeLookupActive then
            for _, ab in ipairs(abilities) do
                local orig = ab:try_get("_tmp_originalName")
                if orig ~= nil then ab.name = orig end
            end
        end
        return abilities
    end

    local _origInvokeCast = ActivatedAbilityInvokeAbilityBehavior.Cast
    function ActivatedAbilityInvokeAbilityBehavior:Cast(ability, casterToken, targets, options)
        local wasActive = g_invokeLookupActive
        if self.abilityType == "named" then g_invokeLookupActive = true end
        local result = _origInvokeCast(self, ability, casterToken, targets, options)
        g_invokeLookupActive = wasActive
        return result
    end

    local _origInvocationInvoke = AbilityInvocation.Invoke
    function AbilityInvocation:Invoke()
        local wasActive = g_invokeLookupActive
        if self.abilityType == "named" then g_invokeLookupActive = true end
        local result = _origInvocationInvoke(self)
        g_invokeLookupActive = wasActive
        return result
    end
end

-- ---------------------------------------------------------------------------
-- Dialog: ActivatedAbility:ShowCustomisationDialog(token, parentPanel)
-- Opens a floating editor for personalising this ability on the given token.
-- Returns the dialog panel; caller should call parentPanel:AddChild(dialog).
-- ---------------------------------------------------------------------------

-- Helper: a horizontal row with an optional label and a tightly-packed
-- [-] [value] [+] spinner group.  getValue/setValue are zero-argument closures.
-- Returns a table { panel = <Panel>, sync = <function> } so callers can
-- force-refresh the displayed value (e.g. from a Reset button).
local function MakeSpinner(labelText, getValue, setValue)
    local valueLabel
    local function SyncLabel()
        if valueLabel ~= nil and valueLabel.valid then
            valueLabel.text = tostring(getValue())
        end
    end

    valueLabel = gui.Label{
        classes       = {"sizeM"},
        text          = tostring(getValue()),
        width         = 36,
        height        = 22,
        valign        = "center",
        textAlignment = "Center",
    }

    -- Pack [-] [value] [+] into a tight sub-panel so they stay together.
    local spinGroup = gui.Panel{
        flow   = "horizontal",
        width  = "auto",
        height = "auto",
        gui.Button{
            text   = "-",
            width  = 22,
            height = 22,
            press  = function()
                setValue(getValue() - 1)
                SyncLabel()
            end,
        },
        valueLabel,
        gui.Button{
            text   = "+",
            width  = 22,
            height = 22,
            press  = function()
                setValue(getValue() + 1)
                SyncLabel()
            end,
        },
    }

    local rowChildren = {}
    if labelText ~= nil and labelText ~= "" then
        rowChildren[#rowChildren+1] = gui.Label{
            classes = {"formLabel"},
            text    = labelText,
        }
    end
    rowChildren[#rowChildren+1] = spinGroup

    local row = gui.Panel{
        classes = {"formPanel"},
        width   = "100%",
    }
    row.children = rowChildren
    return { panel = row, sync = SyncLabel }
end

function ActivatedAbility:ShowCustomisationDialog(token, parentPanel)
    -- Use the original ability name (before any prior rename) as the storage key.
    local abilityOrigName = self:try_get("_tmp_originalName") or self.name
    local abilityKey      = string.lower(abilityOrigName)

    -- Load current saved data for this ability (may be empty/absent).
    local srcData = (token.properties:try_get("abilityCustomisations") or {})[abilityKey] or {}

    -- Working copy -- all edits stay here until "Save & Close" is pressed.
    local wd = {
        displayName      = srcData.displayName      or "",
        flavorText       = srcData.flavorText        or "",
        variations       = DeepCopy(srcData.variations       or {}),
        damageBonus      = srcData.damageBonus       or 0,
        potencyBonus     = srcData.potencyBonus      or 0,
        damageTypeMappings = DeepCopy(srcData.damageTypeMappings or {}),
        rangeBonus       = srcData.rangeBonus        or 0,
        meleeRangeBonus  = srcData.meleeRangeBonus   or 0,
        rangedRangeBonus = srcData.rangedRangeBonus  or 0,
        burstBonus       = srcData.burstBonus        or 0,
        cubeBonus        = srcData.cubeBonus         or 0,
        cubeWithinBonus  = srcData.cubeWithinBonus   or 0,
        lineLengthBonus  = srcData.lineLengthBonus   or 0,
        lineWidthBonus   = srcData.lineWidthBonus    or 0,
        lineWithinBonus  = srcData.lineWithinBonus   or 0,
    }

    local targetType = self:try_get("targetType", "")

    -- An ability with both keywords gets bifurcated into separate melee/ranged
    -- variations for the action bar (ActivatedAbility:BifurcateIntoMeleeAndRanged),
    -- each with its own range. When that applies, offer melee- and ranged-specific
    -- range bonuses instead of one bonus shared by both variations.
    local isMeleeAndRanged = self:HasKeyword("Melee") and self:HasKeyword("Ranged")

    -- Forward declarations (closures below capture these upvalues).
    local dialog
    local variationsContainer
    local variationsInner
    local RebuildVariations
    local damageTypeContainer
    local damageTypeInner
    local RebuildDamageTypes

    local function CloseDialog()
        if dialog ~= nil and dialog.valid then
            dialog:DestroySelf()
        end
        dialog = nil
    end

    local function SaveAndClose()
        local isEmpty =
            wd.displayName == "" and wd.flavorText == ""
            and #wd.variations == 0
            and wd.damageBonus == 0 and wd.potencyBonus == 0
            and next(wd.damageTypeMappings) == nil
            and wd.rangeBonus == 0
            and wd.meleeRangeBonus == 0 and wd.rangedRangeBonus == 0
            and wd.burstBonus == 0
            and wd.cubeBonus == 0 and wd.cubeWithinBonus == 0
            and wd.lineLengthBonus == 0 and wd.lineWidthBonus == 0
            and wd.lineWithinBonus == 0
        token:ModifyProperties{
            description = "Customize Ability",
            execute = function()
                local cust = DeepCopy(
                    token.properties:try_get("abilityCustomisations") or {}
                )
                if isEmpty then
                    cust[abilityKey] = nil
                else
                    cust[abilityKey] = wd
                end
                token.properties.abilityCustomisations = cust
            end,
        }
        CloseDialog()
    end

    -- Helper: build the list of variation input panels from wd.variations.
    -- Called at initial dialog build time AND by RebuildVariations after the
    -- dialog exists (e.g. when the user adds or removes a variation entry).
    local function BuildVariationChildren()
        local vChildren = {}
        for i, entry in ipairs(wd.variations) do
            local idx = i
            vChildren[#vChildren+1] = gui.Panel{
                classes = {"formPanel"},
                width   = "100%",
                gui.Input{
                    classes     = {"formInput"},
                    width       = 360,
                    height      = "auto",
                    minHeight   = 20,
                    maxHeight   = 140,
                    halign      = "left",
                    multiline   = true,
                    text        = entry,
                    change      = function(element)
                        wd.variations[idx] = element.text
                    end,
                },
                gui.Button{
                    classes = {"deleteButton"},
                    width   = 16,
                    height  = 16,
                    press   = function()
                        table.remove(wd.variations, idx)
                        RebuildVariations()
                    end,
                },
            }
        end
        -- Empty input for adding new variations.
        vChildren[#vChildren+1] = gui.Panel{
            classes = {"formPanel"},
            width   = "100%",
            gui.Input{
                classes         = {"formInput"},
                width           = 380,
                height          = "auto",
                minHeight       = 20,
                maxHeight       = 140,
                halign          = "left",
                multiline       = true,
                placeholderText = "Add new speech variation...",
                change          = function(element)
                    if element.text ~= "" then
                        wd.variations[#wd.variations+1] = element.text
                        RebuildVariations()
                    end
                end,
            },
        }
        return vChildren
    end

    -- RebuildVariations is only called AFTER the dialog exists (user interaction).
    -- By that point variationsInner is already parented, so setting its children
    -- does NOT cause variationsContainer to drift in the dialog's child list.
    RebuildVariations = function()
        variationsInner.children = BuildVariationChildren()
    end

    -- Build the initial children BEFORE creating variationsInner so we can
    -- pass them via the panel constructor (integer keys) rather than via the
    -- .children setter.  Setting .children on an unparented panel before it
    -- is used as a constructor argument triggers a DMHub internal ordering
    -- side-effect that mis-sorts variationsContainer within the dialog.
    local initVChildren = BuildVariationChildren()
    local variationsInnerProps = {
        flow   = "vertical",
        width  = "100%",
        height = "auto",
    }
    for i, child in ipairs(initVChildren) do
        variationsInnerProps[i] = child
    end
    variationsInner = gui.Panel(variationsInnerProps)

    -- Static outer wrapper: the header label never changes, so the whole
    -- variationsContainer is stable in the dialog's child list.
    variationsContainer = gui.Panel{
        width  = "100%",
        height = "auto",
        flow   = "vertical",
        gui.Label{
            classes = {"bold"},
            text    = "Character Speech",
            width   = "100%",
            vmargin = 4,
        },
        variationsInner,
    }

    -- Collect all spinner sync functions so ResetAll can refresh them.
    local spinnerSyncs = {}

    -- Build range spinners based on the ability's targeting type.
    local rangeRows = {}
    rangeRows[#rangeRows+1] = gui.Label{
        classes = {"bold"},
        text    = "Range",
        width   = "100%",
        vmargin = 4,
    }
    if targetType == "all" then
        local s = MakeSpinner("Burst Size Bonus:",
            function() return wd.burstBonus end, function(v) wd.burstBonus = v end)
        spinnerSyncs[#spinnerSyncs+1] = s.sync
        rangeRows[#rangeRows+1] = s.panel
    elseif targetType == "cube" then
        local s1 = MakeSpinner("Cube Size Bonus:",
            function() return wd.cubeBonus end, function(v) wd.cubeBonus = v end)
        local s2 = MakeSpinner("Within Bonus:",
            function() return wd.cubeWithinBonus end, function(v) wd.cubeWithinBonus = v end)
        spinnerSyncs[#spinnerSyncs+1] = s1.sync
        spinnerSyncs[#spinnerSyncs+1] = s2.sync
        rangeRows[#rangeRows+1] = s1.panel
        rangeRows[#rangeRows+1] = s2.panel
    elseif targetType == "line" then
        local s1 = MakeSpinner("Length Bonus:",
            function() return wd.lineLengthBonus end, function(v) wd.lineLengthBonus = v end)
        local s2 = MakeSpinner("Width Bonus:",
            function() return wd.lineWidthBonus end, function(v) wd.lineWidthBonus = v end)
        local s3 = MakeSpinner("Within Bonus:",
            function() return wd.lineWithinBonus end, function(v) wd.lineWithinBonus = v end)
        spinnerSyncs[#spinnerSyncs+1] = s1.sync
        spinnerSyncs[#spinnerSyncs+1] = s2.sync
        spinnerSyncs[#spinnerSyncs+1] = s3.sync
        rangeRows[#rangeRows+1] = s1.panel
        rangeRows[#rangeRows+1] = s2.panel
        rangeRows[#rangeRows+1] = s3.panel
    elseif isMeleeAndRanged then
        -- Split into melee- and ranged-specific bonuses so each action-bar
        -- variation (see BifurcateIntoMeleeAndRanged) can be tuned separately.
        local s1 = MakeSpinner("Melee Range Bonus:",
            function() return wd.meleeRangeBonus end, function(v) wd.meleeRangeBonus = v end)
        local s2 = MakeSpinner("Ranged Range Bonus:",
            function() return wd.rangedRangeBonus end, function(v) wd.rangedRangeBonus = v end)
        spinnerSyncs[#spinnerSyncs+1] = s1.sync
        spinnerSyncs[#spinnerSyncs+1] = s2.sync
        rangeRows[#rangeRows+1] = s1.panel
        rangeRows[#rangeRows+1] = s2.panel
    else
        local s = MakeSpinner("Range Bonus:",
            function() return wd.rangeBonus end, function(v) wd.rangeBonus = v end)
        spinnerSyncs[#spinnerSyncs+1] = s.sync
        rangeRows[#rangeRows+1] = s.panel
    end

    -- Forward-declare input panel refs so ResetAll can clear their text.
    local displayNameInput
    local flavorTextInput

    local function ResetAll()
        wd.displayName      = ""
        wd.flavorText       = ""
        wd.variations       = {}
        wd.damageBonus      = 0
        wd.potencyBonus     = 0
        wd.damageTypeMappings = {}
        wd.rangeBonus       = 0
        wd.meleeRangeBonus  = 0
        wd.rangedRangeBonus = 0
        wd.burstBonus       = 0
        wd.cubeBonus        = 0
        wd.cubeWithinBonus  = 0
        wd.lineLengthBonus  = 0
        wd.lineWidthBonus   = 0
        wd.lineWithinBonus  = 0
        -- Refresh spinner value labels.
        for _, sync in ipairs(spinnerSyncs) do sync() end
        -- Clear text inputs.
        if displayNameInput ~= nil and displayNameInput.valid then
            displayNameInput.text = ""
        end
        if flavorTextInput ~= nil and flavorTextInput.valid then
            flavorTextInput.text = ""
        end
        -- Rebuild the speech variations and damage-type sections.
        RebuildVariations()
        RebuildDamageTypes()
    end

    -- Damage & potency spinners.
    local dmgSpinner = MakeSpinner("Damage Bonus:",
        function() return wd.damageBonus end, function(v) wd.damageBonus = v end)
    local potSpinner = MakeSpinner("Potency Bonus:",
        function() return wd.potencyBonus end, function(v) wd.potencyBonus = v end)
    spinnerSyncs[#spinnerSyncs+1] = dmgSpinner.sync
    spinnerSyncs[#spinnerSyncs+1] = potSpinner.sync

    -- Damage-type conversion. Mirrors the presentation used by the
    -- "Modify Power Rolls" modifier editor (see the damageTypeMappings editor
    -- above): a running list of "<source> -> <dest>" rows with delete buttons,
    -- plus a [source] -> [dest] add row. "All" as the source converts every
    -- damage type. Mappings are stored on wd.damageTypeMappings as
    -- { [sourceType] = destType }, the same shape the power modifier consumes.
    local destTypeOptions = { { id = "none", text = "Choose..." } }
    local sourceTypeOptions = { { id = "none", text = "Choose..." } }
    for _, damageType in ipairs(rules.damageTypesAvailable) do
        destTypeOptions[#destTypeOptions+1]   = { id = damageType, text = damageType }
        sourceTypeOptions[#sourceTypeOptions+1] = { id = damageType, text = damageType }
    end
    -- "All" is only meaningful as a source (convert every type to one type).
    sourceTypeOptions[#sourceTypeOptions+1] = { id = "all", text = "All" }

    local function BuildDamageTypeChildren()
        local children = {}

        -- Existing mappings, one row per source->dest pair.
        for source, dest in sorted_pairs(wd.damageTypeMappings) do
            for _, destType in ipairs(CharacterModifier.DamageMappingDestinations(dest)) do
                local capturedSource = source
                local capturedDest   = destType
                children[#children+1] = gui.Panel{
                    classes = {"formPanel"},
                    width   = "100%",
                    gui.Label{
                        classes = {"sizeM"},
                        width   = "auto",
                        height  = "auto",
                        valign  = "center",
                        text    = string.format("%s -> %s",
                            capturedSource == "all" and "All" or capturedSource, capturedDest),
                    },
                    gui.Button{
                        classes = {"deleteButton"},
                        width   = 16,
                        height  = 16,
                        valign  = "center",
                        press   = function()
                            -- Drop just this destination; collapse the stored
                            -- value back to a plain string or remove the source.
                            local dests = {}
                            for _, d in ipairs(CharacterModifier.DamageMappingDestinations(wd.damageTypeMappings[capturedSource])) do
                                if d ~= capturedDest then dests[#dests+1] = d end
                            end
                            if #dests == 0 then
                                wd.damageTypeMappings[capturedSource] = nil
                            elseif #dests == 1 then
                                wd.damageTypeMappings[capturedSource] = dests[1]
                            else
                                wd.damageTypeMappings[capturedSource] = dests
                            end
                            RebuildDamageTypes()
                        end,
                    },
                }
            end
        end

        -- Add row: [source] -> [dest]. Adding commits as soon as both are set.
        local sourceDropdown
        local destDropdown
        local function TryAdd()
            if sourceDropdown.idChosen == "none" or destDropdown.idChosen == "none" then
                return
            end
            wd.damageTypeMappings[sourceDropdown.idChosen] = destDropdown.idChosen
            RebuildDamageTypes()
        end
        sourceDropdown = gui.Dropdown{
            styles   = ThemeEngine.GetStyles(),
            -- Default the source to "All" so the common case (convert every
            -- damage type) only needs a destination picked; TryAdd commits as
            -- soon as the destination is chosen.
            idChosen = "all",
            fontSize = 12,
            width    = 130,
            height   = 22,
            valign   = "center",
            options  = sourceTypeOptions,
            change   = function() TryAdd() end,
        }
        destDropdown = gui.Dropdown{
            styles   = ThemeEngine.GetStyles(),
            idChosen = "none",
            fontSize = 12,
            width    = 130,
            height   = 22,
            valign   = "center",
            options  = destTypeOptions,
            change   = function() TryAdd() end,
        }
        children[#children+1] = gui.Panel{
            flow    = "horizontal",
            width   = "100%",
            height  = "auto",
            vmargin = 2,
            sourceDropdown,
            gui.Label{
                classes = {"bold"},
                width   = "auto",
                height  = "auto",
                hmargin = 6,
                valign  = "center",
                text    = "->",
            },
            destDropdown,
        }

        return children
    end

    -- Build initial children BEFORE creating damageTypeInner so they are passed
    -- via the constructor (integer keys) rather than the .children setter, for
    -- the same child-ordering reason documented on the variations section above.
    local initDmgTypeChildren = BuildDamageTypeChildren()
    local damageTypeInnerProps = {
        flow   = "vertical",
        width  = "100%",
        height = "auto",
    }
    for i, child in ipairs(initDmgTypeChildren) do
        damageTypeInnerProps[i] = child
    end
    damageTypeInner = gui.Panel(damageTypeInnerProps)

    RebuildDamageTypes = function()
        damageTypeInner.children = BuildDamageTypeChildren()
    end

    damageTypeContainer = gui.Panel{
        width  = "100%",
        height = "auto",
        flow   = "vertical",
        gui.Label{
            classes = {"bold"},
            text    = "Damage Type",
            width   = "100%",
            vmargin = 4,
        },
        damageTypeInner,
    }

    -- Assemble the dialog child list.
    local dChildren = {}

    -- Title row.
    dChildren[#dChildren+1] = gui.Panel{
        width   = "100%",
        height  = 36,
        flow    = "horizontal",
        halign  = "center",
        valign  = "center",
        gui.Label{
            classes = {"bold", "sizeXl"},
            text    = "Customize: " .. abilityOrigName,
        },
        gui.Button{
            classes  = {"closeButton"},
            floating = true,
            halign   = "right",
            valign   = "center",
            rmargin  = 4,
            press    = CloseDialog,
        },
    }

    -- Display name.
    displayNameInput = gui.Input{
        classes         = {"formInput"},
        width           = 330,
        height          = 26,
        lmargin         = 16,
        halign          = "right",
        text            = wd.displayName,
        placeholderText = "Leave blank to keep original name",
        change          = function(element)
            wd.displayName = element.text
        end,
    }
    dChildren[#dChildren+1] = gui.Panel{
        classes = {"formPanel"},
        width   = "100%",
        gui.Label{ classes = {"formLabel"}, text = "Display Name:" },
        displayNameInput,
    }

    -- Flavor text.
    flavorTextInput = gui.Input{
        classes         = {"formInput"},
        width           = 330,
        height          = "auto",
        minHeight       = 26,
        maxHeight       = 140,
        lmargin         = 16,
        halign          = "right",
        multiline       = true,
        text            = wd.flavorText,
        placeholderText = "Leave blank to keep original flavor text",
        change          = function(element)
            wd.flavorText = element.text
        end,
    }

    dChildren[#dChildren+1] = gui.Panel{
        classes = {"formPanel"},
        width   = "100%",
        gui.Label{ classes = {"formLabel"}, text = "Flavor Text:" },
        flavorTextInput,
    }

    -- Damage & potency section header.
    dChildren[#dChildren+1] = gui.Label{
        classes = {"bold"},
        text    = "Damage & Potency",
        width   = "100%",
        vmargin = 4,
    }
    dChildren[#dChildren+1] = dmgSpinner.panel
    dChildren[#dChildren+1] = potSpinner.panel

    -- Damage-type conversions (only when the ability actually deals damage
    -- would be ideal, but abilities can gain damage from other sources, so it
    -- is always offered -- an unused mapping is harmless).
    dChildren[#dChildren+1] = damageTypeContainer

    -- Range rows.
    for _, row in ipairs(rangeRows) do
        dChildren[#dChildren+1] = row
    end

    -- Speech variations (pre-populated above; always second-to-last).
    dChildren[#dChildren+1] = variationsContainer

    -- Action buttons.
    dChildren[#dChildren+1] = gui.Panel{
        width   = "100%",
        height  = 50,
        halign  = "center",
        flow    = "horizontal",
        vmargin = 8,
        gui.Button{
            text   = "Save & Close",
            width  = 170,
            height = 34,
            press  = SaveAndClose,
        },
        gui.Button{
            text   = "Cancel",
            width  = 120,
            height = 34,
            press  = CloseDialog,
        },
        gui.Button{
            text    = "Reset All",
            width   = 110,
            height  = 34,
            lmargin = 12,
            press   = ResetAll,
        },
    }

    -- Construct the framed panel from the assembled children list.
    --
    -- Centering (halign/valign) and floating live on an OUTER wrapper, NOT on
    -- this framed panel. Setting halign on a panel scrambles the order of that
    -- panel's own children in the engine's layout (an ordering side-effect that
    -- pushed sections like the range spinners or Character Speech below the
    -- action buttons). Keeping halign off the framed panel preserves the child
    -- order; the wrapper positions the dialog on screen instead.
    local framedProps = {
        styles    = ThemeEngine.GetStyles(),
        classes   = {"framedPanel"},
        width     = 540,
        height    = "auto",
        flow      = "vertical",
        pad       = 16,
        borderBox = true,
    }
    for i, child in ipairs(dChildren) do
        framedProps[i] = child
    end
    local framedPanel = gui.Panel(framedProps)

    dialog = gui.Panel{
        floating = true,
        halign   = "center",
        valign   = "center",
        width    = "auto",
        height   = "auto",
        framedPanel,
    }

    return dialog
end
