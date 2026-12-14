local mod = dmhub.GetModLoading()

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

--This file implements *activated abilities*. Note that spells are a type of activated ability (though see the spells
--file, since they override some behavior). Attacks are also a type of activated ability.
--Activated abilities have different behaviors and you can use the examples in here to define your own.

--- @alias AbilityTarget {loc: Loc, token: nil|CharacterToken}
--- @alias Symbols table|function

--- @class ActivatedAbility: GameType
--- @field new fun(o?: table): ActivatedAbility
--- @field description string Rules text shown to players.
--- @field flavor string Flavor/lore text shown in the ability tooltip.
--- @field range number|string|table Targeting range in world units.
--- @field rangeOriginTokenId nil|string Serialized token id used as the targeting range origin.
--- @field actingFromTokenId nil|string Charid of a creature whose space the caster uses this ability from, as if standing there. While it resolves, flanking, a burst's line of effect and triggers that measure to the ability's user all count from that creature (see ActivatedAbility.ActingFromToken).
--- @field actingFromInherited nil|boolean Set on a part that an actingFromTokenId ability has the same creature cast. The part acts from the same space, and while it resolves ActivatedAbility.ActingFromToken keeps answering with the invoking cast's space instead of starting a new one.
--- @field operatedByAdjacentCreature boolean An object's ability that an adjacent creature uses while the object stays the caster (Field Ballista's Release Bolt).
--- @field grantedToAdjacentCreatures boolean An object's ability that adjacent creatures get as their own, usable only on the object (Field Ballista's Deactivate).
--- @field operatorTokenId nil|string Charid of the creature operating the object, stamped on an operated ability's clone; that creature pays the action.
--- @field grantingObjectTokenId nil|string Charid of the object that granted this clone; the only token it can target.
--- @field grantedToTokenId nil|string Charid of the creature a granted clone belongs to (its caster).
--- @field finishTargetsLater boolean Used on your turn against fewer targets than it allows, the rest can be targeted later that turn, free, with the same dice (Dual Wielder's Double Strike). See "Finish targets later" in MCDMActivatedAbility.lua.
--- @field followUpOf nil|string On the clone that finishes a finishTargetsLater ability: the guid of the ability it finishes.
--- @field followUpDice nil|{numFaces: number, result: number}[] On that clone: the die faces its power roll lands on instead of rolling fresh.
--- @field excludedTargetTokenIds nil|table<string, boolean> Charids this clone may not target (the creatures the first use already hit).
--- @field aimCasterAtTarget boolean An object caster turns to face its target while this is aimed, and keeps that facing (a Field Ballista's Release Bolt).
--- @field _tmp_boundCaster nil|creature The creature a temporary clone was generated for.
--- @field _tmp_partOfAbility nil|string On the clone of an invoked Custom Ability: the name of the ability that invoked it, whose step it is.
--- @field _tmp_usedAsAbility nil|boolean On the clone of an invoked ability that is one of the creature's own (named, or chosen from a list), used as part of the invoker.
--- @field _tmp_pickedChoice nil|boolean On a choice the action bar offers from a list (Practical Magic's options), when the player picks it as their own action rather than inside an invoked ability.
--- @field _tmp_forcedMoveStability nil|{requested: number, stability: number, ignored: boolean} On a forced-movement clone: the push before stability and what stability took off, for play observers (see ActivatedAbilityInvokeAbilityBehavior.NoteStability).
--- @field forcedMovementStraightUp boolean A forced-movement clone that moves its creature straight up ("vertical push straight up N").
--- @field promptDeciderId nil|string Charid of the creature who picks the answer to this ability's prompt, when that is not the invoker (Behold the Face of Justice!'s push). Usually unset: read with try_get.
--- @field stolenStamp nil|string Fresh guid on each ability copied by Steal Ability, so the action bar flags every steal as new.
--- @field lineDistance number|string Length for line-area targeting: a number or a GoblinScript formula.
--- @field rangeDisadvantage string|number|table GoblinScript: if truthy, ranged attacks have disadvantage.
--- @field selfTarget boolean If true, the ability always targets the caster.
--- @field forceCasterTarget boolean If true, the caster is always a target, in addition to the number of targets ("Self and three allies").
--- @field castImmediately boolean If true, auto-casts when there are no targeting choices.
--- @field environmentalSource boolean|nil If true, the ability is the environment acting (a zone, a trap, terrain) rather than the creature casting it: effects it applies are attributed to the ability by name ("Applied by <b>Burning Oil</b>") instead of to the caster, who is only whoever the effect landed on. Set on abilities synthesized by Aura:GetSimplePowerRollTrigger and Aura:GetSimpleEntryEffectTrigger; set it in data on environmental triggers.
--- @field environmentRoll boolean|nil If true, the ability's power roll is made by the environment: the caster only executes the roll and it counts as a roll made AGAINST them (their own modifiers are excluded; their defensive "rolls against you" modifiers apply even on a self-cast). Set on abilities synthesized by Aura:GetSimplePowerRollTrigger.
--- @field recharge boolean|number Recharge roll threshold (false = no recharge mechanic).
--- @field legendary boolean If true, this is a legendary action.
--- @field categorization string Ability category string (e.g. "none", "action", "maneuver").
--- @field multipleModes boolean|string If true, the ability has multiple selectable modes.
--- @field chooseModeAfterTargeting boolean Target first, then mode. Only used when multipleModes is true (not "variations") and the ability has exactly one creature target for this cast (see UsesTargetFirstModes). The mode buttons appear once a target is chosen, and pressing one casts. A modeList entry's targetCondition (the editor's "Target Filter", GoblinScript with Target = the chosen creature) hides that mode for targets it fails, showing its targetUnavailableText instead; a creature no mode can be used on is an invalid target.
--- @field domains table<string, boolean> Domain set this ability belongs to.
--- @field isSpell boolean If true, this ability is treated as a spell.
--- @field abilityModification boolean If true, this is a modification of another ability rather than a standalone ability.
--- @field usesSpellSlots boolean If true, casting consumes a spell slot.
--- @field projectileObject string Asset id of the object to use as a projectile visual ("none" if unused).
--- @field durationType string Duration unit: "instant", "rounds", "minutes", "hours", or "days".
--- @field durationLength number Numeric duration in durationType units.
--- @field concentration boolean If true, maintaining this effect requires concentration.
--- @field silent boolean If true, the ability is triggered by the system and does not show a dialog.
--- @field castingTime string DEPRECATED. Use actionResourceId instead.
--- @field actionResourceId string|nil The resource id consumed to cast (e.g. the action resource guid).
--- @field actionNumber number|string|table Number of action resources consumed.
--- @field resourceCost string|nil Secondary resource id cost ("none" if free).
--- @field resourceNumber number|string|table Amount of the secondary resource cost.
--- @field numTargets number|string Number of targets: a number, or a GoblinScript formula string (default "1").
--- @field targetFilter string|number|table GoblinScript formula to filter valid targets.
--- @field channeledResource string|nil Resource id that can be channeled into this ability for variable power ("none" if unused).
--- @field channelDescription string Description shown when channeling resource into the ability.
--- @field channelIncrement number|string Minimum channel increment (number or GoblinScript formula).
--- @field proximityTargeting boolean If true, targeting uses proximity range instead of ability range.
--- @field proximityRange string|number|table Range in world units for proximity targeting.
--- @field behaviors ActivatedAbilityBehavior[] The list of behaviors that execute when the ability is cast.
--- @field guid string Unique id of this ability.
--- @field implementation? number Implementation status level (shown by gui.ImplementationStatusIcon; default 1).
--- @field villainAction? string Villain action slot ("none" when unset).
--- @field meleeRange? number Melee reach of a melee-and-ranged ability (monster importer).
--- @field meleeVariation? ActivatedAbility Synthesized melee half of a melee-and-ranged ability.
--- @field rangedVariation? ActivatedAbility Synthesized ranged half of a melee-and-ranged ability.
--- @field level? number Spell level (Spell sets it; plain abilities default to 1 via try_get).
--- @field castingLevel? number Level a spell clone is being cast at (upcasting).
--- @field spellcastingFeature? SpellcastingFeature Spellcasting feature a spell clone was granted by.
--- @field attackOverride? Attack The weapon attack a synthesized weapon-attack ability performs.
--- @field consumables? table<string, number> Item id -> quantity consumed on cast.
--- @field moveCost? number Fraction of movement speed spent on cast.
--- @field modifyDescriptions? table Description modifications added by "modifyability" modifiers.
--- @field auraid? string Aura this ability's concentration is tied to.
--- @field castingEmote? string Emote played on cast ("none" when unset).
--- @field targetAdditionalCriteria? string Extra targeting text shown after the target description.
--- @field OnBeginCast? fun(ability: ActivatedAbility, options: table) Runtime hook run when the cast begins.
--- @field OnFinishCast? fun(ability: ActivatedAbility, options: table) Runtime hook run when the cast finishes.
--- @field invoker? creature Creature that invoked this ability clone (invoke-ability behavior).
--- @field invokerActionResourceId? string Action resource of the invoking ability, on an invoked clone.
--- @field invokerCanCriticalHit? boolean If true, this free invoked clone's power roll can be its invoker's Critical Hit. Only Critical Hit reads it; the clone still is not a main action for other rules.
--- @field baseActionResourceId? string The strike's own action resource, saved when an augment (e.g. Make Free Strike) replaces actionResourceId with its own cost.
--- @field partOfActionResourceId? string The striker's own action this ability is made inside (a maneuver for Psi Blade's free strike), set on invoked clones the same creature casts and on augment-rebuilt abilities. Nil when it is no action of the striker's (an ally's granted free strike). Only Critical Hit reads it.
--- @field rangeUsesInvoker? boolean If true, an invoked clone measures range from the invoker.
--- @field disableSquadCoordination? boolean If true, an invoked clone does not coordinate with the minion squad.
--- @field promptOverride? string Prompt text shown instead of the default when an invoked clone targets.
--- @field skippable? boolean If true, the targeting prompt of this clone can be skipped.
--- @field _tmp_isNewAbility? boolean Transient: set on abilities freshly created in the editor.
--- @field _tmp_payInvokedCost? boolean Transient: an invoked clone pays its own cost.
--- @field _tmp_restrictLocs? Loc[] Transient: explicit whitelist of target squares for a pick prompt.
--- @field _tmp_fromKit? boolean Transient: set by Kit:SignatureAbilities on a kit's signature ability.
--- @field keywords table<string, boolean> Keyword set (e.g. Strike=true). The class default is one shared empty table, so copy it before writing (AddKeyword does).
--- @field targetAllegiance? false|string Restricts targets: "ally", "enemy", "none" (objects only) or "dead"; false/nil means any creature.
--- @field TargetTypes AbilityTargetTypeOption[] Class-level list of the targeting options offered by the editor (TriggeredAbility replaces it).
--- @field Types ActivatedAbilityTypeEntry[] Class-level registry of behavior types, filled by RegisterType; entry 1 is the "none" placeholder.
--- @field TypesById table<string, ActivatedAbilityTypeEntry> The registered behavior types keyed by id.
ActivatedAbility = RegisterGameType("ActivatedAbility")

--- One targeting option of ActivatedAbility.TargetTypes.
--- @class AbilityTargetTypeOption: DropdownOption
--- @field condition? fun(ability: ActivatedAbility): boolean If present, the option is offered only when this returns true.

--- One registered behavior type (ActivatedAbility.RegisterType).
--- @class ActivatedAbilityTypeEntry
--- @field id string
--- @field text string Display name.
--- @field createBehavior? fun(): ActivatedAbilityBehavior Makes a new behavior of this type; absent on the "none" placeholder.
--- @field index? integer Position in ActivatedAbility.Types; set by RegisterType.
--- @field hidden? boolean Set by SuppressType to hide the type from the UI.
--- @field mono? boolean If true, an ability can hold only one behavior of this type.
--- @field canHaveDC? boolean Whether the behavior type supports a save DC.

--- @class ActivatedAbilityBehavior: GameType
--- @field new fun(o?: table): ActivatedAbilityBehavior
--- @field instant boolean If true, executes immediately (not in a coroutine).
--- @field customOngoingEffect boolean If true, uses a custom ongoing effect rather than the default.
--- @field duration string|number|nil Duration type for the effect ("none" by default).
--- @field filterTarget string|number|table GoblinScript: if falsy for a target, skip it.
--- @field summary string Short display name shown in the ability editor.
--- @field applyto string Which targets receive this behavior ("targets" or other filter).
--- @field stacks boolean|string|number|table Whether the behavior stacks ("1" or false).
--- @field damageType string Default damage type for behaviors that deal damage.
--- @field durationUntilEndOfTurn boolean If true, the effect lasts until end of caster's turn.
--- @field mono boolean If true, only one of these behaviors can be in an ability's list at a time.
--- @field Cast fun(self: ActivatedAbilityBehavior, ability: ActivatedAbility, casterToken: any, targets: table, options: table) Runs the behavior. casterToken is a CharacterToken, left `any` until the Cast bodies are ready for it. Defined by every behavior type with hasCast true; absent on the rest (AugmentedAbility, CastSpell, ...), so guard with hasCast.
--- Type-specific fields read by the shared editors and helpers. Each exists only on the behavior types named.
--- @field momentaryEffect? CharacterOngoingEffect ApplyMomentaryEffect, ApplyAbilityDurationEffect: the effect applied.
--- @field modifiers? CharacterModifier[] Modifiers, PowerRoll: modifiers edited by ModifiersEditor.
--- @field weaponProperties? table<string, boolean> Attack: weapon property ids required, edited by AttackTypeEditor.
--- @field hasReplaceCaster? boolean Summon, Transform: show the "Replace Caster" option in SummonEditor.
--- @field dcvalue? string SavingThrow, SkillCheck (and legacy data on others): GoblinScript save DC.
--- @field abilityType? string InvokeAbility: which ability to invoke ("custom", ...).
ActivatedAbilityBehavior = RegisterGameType("ActivatedAbilityBehavior")

--- @class ActivatedAbilityAttackBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityAttackBehavior
ActivatedAbilityAttackBehavior = RegisterGameType("ActivatedAbilityAttackBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilityDamageBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityDamageBehavior
--- @field dc? string Id of the save the targets make against the damage, or "none"; absent means no save.
ActivatedAbilityDamageBehavior = RegisterGameType("ActivatedAbilityDamageBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilityHealBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityHealBehavior
ActivatedAbilityHealBehavior = RegisterGameType("ActivatedAbilityHealBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilitySetStaminaBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilitySetStaminaBehavior
ActivatedAbilitySetStaminaBehavior = RegisterGameType("ActivatedAbilitySetStaminaBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilityAugmentedAbilityBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityAugmentedAbilityBehavior
ActivatedAbilityAugmentedAbilityBehavior = RegisterGameType("ActivatedAbilityAugmentedAbilityBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilityCastSpellBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityCastSpellBehavior
--- @field spells table<string, boolean> Set of spell ids this behavior synthesizes abilities for.
--- @field modifier CharacterModifier modifyability modifier applied to each synthesized spell.
ActivatedAbilityCastSpellBehavior = RegisterGameType("ActivatedAbilityCastSpellBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilityApplyOngoingEffectBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityApplyOngoingEffectBehavior
--- @field dc? string Id of the save the targets make, or "none"; absent means no save.
ActivatedAbilityApplyOngoingEffectBehavior = RegisterGameType("ActivatedAbilityApplyOngoingEffectBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilityRemoveOngoingEffectBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityRemoveOngoingEffectBehavior
--- @field ongoingEffectid string Id of the CharacterOngoingEffect to remove from each target.
--- @field dc? string Saving throw id the target must pass for the removal ("none"/nil for no save); read with try_get.
ActivatedAbilityRemoveOngoingEffectBehavior = RegisterGameType("ActivatedAbilityRemoveOngoingEffectBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilityAuraBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityAuraBehavior
ActivatedAbilityAuraBehavior = RegisterGameType("ActivatedAbilityAuraBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilityMoveAuraBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityMoveAuraBehavior
--- @field object? {floorid: string, objid: string} The aura's placed map object; copied from the AuraInstance.
ActivatedAbilityMoveAuraBehavior = RegisterGameType("ActivatedAbilityMoveAuraBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilityTransformBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityTransformBehavior
ActivatedAbilityTransformBehavior = RegisterGameType("ActivatedAbilityTransformBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilityContestedAttackBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityContestedAttackBehavior
--- @field attackAttributes string[] Attribute or skill ids the attacker rolls.
--- @field defenseAttributes string[] Attribute or skill ids the defender rolls.
ActivatedAbilityContestedAttackBehavior = RegisterGameType("ActivatedAbilityContestedAttackBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilityForcedMovementBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityForcedMovementBehavior
ActivatedAbilityForcedMovementBehavior = RegisterGameType("ActivatedAbilityForcedMovementBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilityModifiersBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityModifiersBehavior
--- @field modifiers CharacterModifier[] Modifiers added to the cast's options.modifiers.
ActivatedAbilityModifiersBehavior = RegisterGameType("ActivatedAbilityModifiersBehavior", "ActivatedAbilityBehavior")

--- @class ActivatedAbilityApplyMomentaryEffectBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityApplyMomentaryEffectBehavior
--- @field momentaryEffect CharacterOngoingEffect The effect applied momentarily to each target.
ActivatedAbilityApplyMomentaryEffectBehavior = RegisterGameType("ActivatedAbilityApplyMomentaryEffectBehavior", "ActivatedAbilityBehavior")

ActivatedAbility.description = ""
ActivatedAbility.hasCustomIcon = false

ActivatedAbility.flavor = ""

ActivatedAbility.range = dmhub.unitsPerSquare
ActivatedAbility.lineDistance = 1
ActivatedAbility.rangeDisadvantage = ""
ActivatedAbility.selfTarget = false
ActivatedAbility.forceCasterTarget = false
ActivatedAbility.castImmediately = false --auto-casts immediately if there are no targeting choices.
ActivatedAbility.recharge = false --roll number for recharging this ability.

ActivatedAbility.legendary = false

ActivatedAbility.categorization = "none"

--indicates that this behavior occurs instantly, not in a co-routine.
ActivatedAbilityBehavior.instant = false
ActivatedAbilityBehavior.customOngoingEffect = true
ActivatedAbilityBehavior.duration = "none"
ActivatedAbilityApplyMomentaryEffectBehavior.instant = true
ActivatedAbilityModifiersBehavior.instant = true

ActivatedAbilityBehavior.filterTarget = "" --GoblinScript which determines if we are going to include this target.

ActivatedAbilityBehavior.summary = 'None'
ActivatedAbilityAttackBehavior.summary = 'Attack'
ActivatedAbilityHealBehavior.summary = 'Heal'
ActivatedAbilityAugmentedAbilityBehavior.summary = 'Augment Ability'
ActivatedAbilityCastSpellBehavior.summary = 'Cast Spell'
ActivatedAbilityApplyOngoingEffectBehavior.summary = 'Apply Ongoing Effect'
ActivatedAbilityRemoveOngoingEffectBehavior.summary = 'Remove Ongoing Effect'
ActivatedAbilityAuraBehavior.summary = 'Create an Aura'
ActivatedAbilityMoveAuraBehavior.summary = 'Move an Aura'
ActivatedAbilityApplyMomentaryEffectBehavior.summary = 'Apply Momentary Effect'
ActivatedAbilityContestedAttackBehavior.summary = 'Contested Attack'
ActivatedAbilityForcedMovementBehavior.summary = 'Forced Movement'
ActivatedAbilityModifiersBehavior.summary = 'Modify this Ability'

--what the behavior applies to. By default it is executed on all targets.
ActivatedAbilityBehavior.applyto = 'targets'

--indicates this behavior doesn't have stacks.
ActivatedAbilityBehavior.stacks = false

--a default damage type for those behaviors that have a damage type.
ActivatedAbilityBehavior.damageType = "force"

ActivatedAbilityApplyOngoingEffectBehavior.repeatSave = false
ActivatedAbilityApplyOngoingEffectBehavior.hasTemporaryHitpoints = false
ActivatedAbilityApplyOngoingEffectBehavior.temporaryHitpoints = "5"
ActivatedAbilityApplyOngoingEffectBehavior.stacks = "1"
ActivatedAbilityApplyOngoingEffectBehavior.ongoingEffectSource = "specific"
ActivatedAbilityApplyOngoingEffectBehavior.ongoingEffectFormula = ""
ActivatedAbilityApplyOngoingEffectBehavior.inheritDuration = false
ActivatedAbilityBehavior.durationUntilEndOfTurn = false

ActivatedAbility.multipleModes = false
ActivatedAbility.chooseModeAfterTargeting = false

ActivatedAbility.domains = {}
ActivatedAbility.isSpell = false

ActivatedAbilityBehavior.mono = false
ActivatedAbilityBehavior.runOnAccept = true
ActivatedAbilityBehavior.runOnDismiss = false
ActivatedAbilityAugmentedAbilityBehavior.mono = true
ActivatedAbilityCastSpellBehavior.mono = true

--if this isn't a real ability but a modification of an ability.
ActivatedAbility.abilityModification = false

ActivatedAbility.usesSpellSlots = false

--id of object used for projectiles.
ActivatedAbility.projectileObject = "none"

ActivatedAbility.durationType = "instant"
ActivatedAbility.durationLength = 0
ActivatedAbility.concentration = false

--- @return nil|number
function ActivatedAbility:GetDurationInRounds()
	if self.durationType == "instant" then
		return 0
	elseif self.durationType == "rounds" then
		return self.durationLength
	elseif self.durationType == "minutes" then
		return self.durationLength*10
	elseif self.durationType == "hours" then
		return self.durationLength*10*60
	elseif self.durationType == "days" then
		return self.durationLength*10*60*24
	else
		return nil
	end
end

--- Replaces this ability's domain set with a copy of the given domains table.
--- @param domains table<string, boolean>
function ActivatedAbility:SetDomains(domains)
	self.domains = DeepCopy(domains)
end

--- Called after deserialization to migrate legacy single-behavior data to the behaviors list.
function ActivatedAbility:OnDeserialize()
	if self:has_key("behavior") then
		local behaviors = self:get_or_add("behaviors", {})
		behaviors[#behaviors+1] = self.behavior
		self.behavior = nil
	end

	if not self:has_key("behaviors") then
		self.behaviors = {}
	end

	if self.targetType == 'point' then
		self.targetType = 'target'
	end
end

--- @return string
function ActivatedAbility:BehaviorSummary()
	if self.behaviors[1] then
		return self.behaviors[1].summary
	end

	return "None"
end

--if this is set, the ability got triggered by the local player but it's from the game, not them, so
--it doesn't trigger a dialog for them or anything like that.
ActivatedAbility.silent = false

ActivatedAbility.castingTime = "action" --DEPRECATED. Use actionResourceId instead.
ActivatedAbility.actionResourceId = "none"
ActivatedAbility.actionNumber = 1 --number of actions this consumes
ActivatedAbility.resourceCost = "none"
ActivatedAbility.resourceNumber = 1
ActivatedAbility.targetFilter = ''

--is there a variable resource cost that can be channeled into this?
ActivatedAbility.channeledResource = "none"
ActivatedAbility.channelDescription = ""
ActivatedAbility.channelIncrement = 1

--- Returns the minimum channel increment as an integer (at least 1).
--- @return number
function ActivatedAbility:ChannelIncrement()
	return math.max(1, round(tonumber(self.channelIncrement) or 1))
end

ActivatedAbility.proximityTargeting = false
ActivatedAbility.proximityRange = "5"

--default for abilities serialized before this field existed; Create() sets it explicitly.
ActivatedAbility.repeatTargets = false

ActivatedAbility.finishTargetsLater = false

ActivatedAbility.sequentialTargeting = false

--for emptyspace targetType, this is the type of targeting used.
ActivatedAbility.targeting = "direct"

--for contiguous_wall targeting: whether wall squares may be stacked on top of each
--other (re-clicking a chosen square adds another cube there instead of deselecting).
ActivatedAbility.wallStacking = false

--when true, forced movement continues through creatures instead of stopping on collision.
ActivatedAbility.forcedMovementThroughCreatures = false

--when true, a vertical forced move goes straight up with no sideways part ("vertical push
--straight up N"). Set on the invoked forced-movement clone, never in data.
ActivatedAbility.forcedMovementStraightUp = false

--for line type targeting.
ActivatedAbility.canChooseLowerRange = false

--if this is a temporary clone that doesn't get serialized etc.
ActivatedAbility._tmp_temporaryClone = false

ActivatedAbility.displayOrder = 1

--- @return number
--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMActivatedAbility.lua:2963
function ActivatedAbility:DisplayOrder()
    return self.displayOrder
end
--]==]

--- @return ActivatedAbility
function ActivatedAbility:MakeTemporaryClone()
	if self._tmp_temporaryClone then
		return self
	else
		local result = DeepCopy(self)
		result._tmp_temporaryClone = true
		return result
	end
end

--- Changes who this ability can target. Used by Invoke Ability's "Override Targeting".
---   "any"   - any creature, including the caster
---   "ally"  - the caster's allies, not the caster
---   "enemy" - the caster's enemies
--- Abilities that target only objects or corpses are not changed.
--- This edits the ability, so only call it on a temporary clone.
--- @param mode string
function ActivatedAbility:OverrideTargeting(mode)
	self._tmp_targetingOverride = mode

	if self.targetAllegiance ~= "none" and self.targetAllegiance ~= "dead" then
		if mode == "any" then
			self.targetAllegiance = false
			self.selfTarget = true
		elseif mode == "ally" then
			self.targetAllegiance = "ally"
			self.selfTarget = false
		elseif mode == "enemy" then
			self.targetAllegiance = "enemy"
			self.selfTarget = false
		end
	end

	--The melee and ranged versions are cast on their own, so change them too.
	for _,variation in ipairs(self:GetVariations() or {}) do
		variation:OverrideTargeting(mode)
	end
end

ActivatedAbility.keywords = {}

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMActivatedAbility.lua:244
--- @param keyword string
function ActivatedAbility:AddKeyword(keyword)
	if self.keywords == ActivatedAbility.keywords then
		self.keywords = {}
	end
	self.keywords[keyword] = true
end
--]==]

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMActivatedAbility.lua:250
--- @param keyword string
--- @return boolean
function ActivatedAbility:HasKeyword(keyword)
	return self.keywords[keyword] == true
end
--]==]

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMActivatedAbility.lua:255
--- @param keyword string
function ActivatedAbility:RemoveKeyword(keyword)
	self.keywords[keyword] = nil
end
--]==]

--- @return boolean
function ActivatedAbility:RequiresConcentration()
	return cond(self:try_get("concentration"), true, false)
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMActivatedAbility.lua:2869
function ActivatedAbility:GetTypeIconForActionBar()
    return nil
end
--]==]

function ActivatedAbility:GetIcon()
    if self.hasCustomIcon then
        return self.iconid
    end
    if self:has_key("villainAction") then
        return "drawsteel/ability/villain_action_icon.png"
    end

    if self.targetType == "emptyspace" or self.targetType == "emptyspacefriend" or self.targetType == "anyspace" then
        for _,behavior in ipairs(self.behaviors or {}) do
            if behavior.typeName == "ActivatedAbilityRelocateCreatureBehavior" then
                ---@cast behavior ActivatedAbilityRelocateCreatureBehavior
                local movementType = behavior.movementType or "teleport"
                if movementType == "shift" then
                    return "drawsteel/ability/move_shift.png"
                else
                    return "drawsteel/ability/move.png"
                end
            end
        end
    end

    if self:HasKeyword("Strike") then
        if self:HasKeyword("Melee") then
            if self:HasKeyword("Ranged") then
                return "drawsteel/ability/versatile_icon.png"
            else
                return "drawsteel/ability/melee_icon.png"
            end
        elseif self:HasKeyword("Ranged") then
            return "drawsteel/ability/ranged_icon.png"
        end
    end

    if self:HasKeyword("Area") then
        return "drawsteel/ability/area_icon.png"
    elseif self.targetType == "self" then
        return "drawsteel/ability/self_icon.png"
    end

    return "drawsteel/ability/special_icon.png"
end

function TriggeredAbility:GetIcon()
    if not self.hasCustomIcon then
		return "drawsteel/ability/trigger_icon.png"
    end

    return self.iconid
end

-- Cached default display table used when an ability has no custom icon and no
-- recognized damage type. Returned by reference -- never mutate.
local g_defaultIconDisplay = {
    bgcolor = '#ffffffff',
    hueshift = 0,
    saturation = 1,
    brightness = 1,
}

-- Cached per-damage-type display tables. Lookup is by lowercase damage type
-- name (matching ActivatedAbility:GetDamageTypesSet() output). Returned by
-- reference -- never mutate.
local g_damageTypeIconDisplay = {
    acid      = { bgcolor = '#89a25eff', hueshift = 0, saturation = 1, brightness = 1 },
    cold      = { bgcolor = '#2ab6e1ff', hueshift = 0, saturation = 1, brightness = 1 },
    corruption = { bgcolor = '#f7009cff', hueshift = 0, saturation = 1, brightness = 1 },
    fire      = { bgcolor = '#fc9300ff', hueshift = 0, saturation = 1, brightness = 1 },
    holy      = { bgcolor = '#fcfa8bff', hueshift = 0, saturation = 1, brightness = 1 },
    lightning = { bgcolor = '#71bdffff', hueshift = 0, saturation = 1, brightness = 1 },
    poison    = { bgcolor = '#72ff01ff', hueshift = 0, saturation = 1, brightness = 1 },
    psychic   = { bgcolor = '#f8c3d9ff', hueshift = 0, saturation = 1, brightness = 1 },
    sonic     = { bgcolor = '#1cd1dcff', hueshift = 0, saturation = 1, brightness = 1 },
}

function ActivatedAbility:GetIconDisplay()
    if not self.hasCustomIcon then
        local damageTypes = self:GetDamageTypesSet()
        for _,dtype in ipairs(damageTypes.strings) do
            local display = g_damageTypeIconDisplay[dtype]
            if display ~= nil then
                return display
            end
        end
        return g_defaultIconDisplay
    end
    return self.display
end

function ActivatedAbility:GetIconGradient()
    if self.hasCustomIcon then
        return DisplayGradients.GetGradient(rawget(self, "iconGradient"))
    end

    return nil
end

ActivatedAbility.TargetTypes = {
	{
		id = 'self',
		text = 'None/Self',
	},
	{
		id = 'all',
		text = 'Burst',
	},
	{
		id = 'target',
		text = 'Creature',
	},
	{
		id = 'sphere',
		text = 'Sphere',
        hidden = true,
	},
	{
		id = 'cylinder',
		text = 'Cylinder',
        hidden = true,
	},
	{
		id = 'line',
		text = 'Line',
	},
	{
		id = 'cube',
		text = 'Cube',
	},
	{
		id = 'cone',
		text = 'Cone',
        hidden = true,
	},
	{
		id = 'emptyspace',
		text = 'Empty Space',
	},
	{
		id = 'emptyspacefriend',
		text = 'Empty Space or Friend',
	},
	{
		id = 'anyspace',
		text = 'Any Space',
	},
    {
        id = 'map',
        text = "All Creatures in Encounter",
    },
    {
        id = "areatemplate",
        text = "Area Template on Map",
    }
}

--- @param targetType nil|string
--- @return boolean
function ActivatedAbility:IsTargetTypeAOE(targetType)
    targetType = targetType or self.targetType
    return targetType == "all" or targetType == "sphere" or targetType == "cylinder" or targetType == "line" or targetType == "cube" or targetType == "cone" or targetType == "areatemplate"
end

--- @return DropdownOption[]
function ActivatedAbility:GetTargetTypes()
	local result = {}
	for _,item in ipairs(self.TargetTypes) do
		if item.condition == nil or item.condition(self) then
			result[#result+1] = item
		end
	end

	return result
end

ActivatedAbility.TargetTypesById = GetDropdownEnumById(ActivatedAbility.TargetTypes)

ActivatedAbility.targetType = 'self'
ActivatedAbility.objectTarget = false

ActivatedAbility.targetAllegiance = false

ActivatedAbility.Types = {
	{
		id = 'none',
		text = 'None',
	},

}

ActivatedAbility.TypesById = {}

--a hook for triggered abilities to grab to update their types.
ActivatedAbility.OnTypeRegistered = function() end

--- Registers a new ability behavior type. Adds it to ActivatedAbility.Types and ActivatedAbility.TypesById.
--- @param args ActivatedAbilityTypeEntry
function ActivatedAbility.RegisterType(args)
    args.index = #ActivatedAbility.Types+1
    local doc = ActivatedAbility.TypesById[args.id]
    if doc ~= nil then
        args.index = doc.index
    end

    ActivatedAbility.Types[args.index] = args
    ActivatedAbility.TypesById[args.id] = args

	ActivatedAbility.OnTypeRegistered()
end

--- Hides an ability type from the UI by id or display text.
--- @param nameOrId string
function ActivatedAbility.SuppressType(nameOrId)
	for i,t in ipairs(ActivatedAbility.Types) do
		if t.id == nameOrId or t.text == nameOrId then
			t.hidden = true
		end
	end
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMActivatedAbility.lua:515
--- @return boolean
function ActivatedAbility:HasAttack()
	for _,behavior in ipairs(self.behaviors) do
		if behavior.typeName == "ActivatedAbilityAttackBehavior" then
			return true
		end
	end

	return false
end
--]==]

--- @return true|nil
function ActivatedAbility:HasSavingThrow()
	for _,behavior in ipairs(self.behaviors) do
		if behavior:HasSavingThrow() then
			return true
		end
	end
end

--- @return boolean
function ActivatedAbilityBehavior:HasSavingThrow()
	return self:try_get("dc", "none") ~= "none"
end

--- @return table[]
function ActivatedAbility:GetShareableRolls()
	local result = {}
	for _,behavior in ipairs(self.behaviors) do
		behavior:FillShareableRolls(result)
	end
	return result
end

function ActivatedAbilityBehavior:FillShareableRolls(result)
end

ActivatedAbility.GetTypesWithoutMono = function()
    local result = {}
    for _,t in ipairs(ActivatedAbility.Types) do
        if not t.mono then
            result[#result+1] = t
        end
    end

    return result
end


ActivatedAbility.RegisterType
{
	id = 'ongoingEffect',
	text = 'Apply Ongoing Effect',
	createBehavior = function()
		return ActivatedAbilityApplyOngoingEffectBehavior.new{
		}
	end
}

ActivatedAbility.RegisterType
{
	id = 'attack',
	text = 'Attack',
	createBehavior = function()
		return ActivatedAbilityAttackBehavior.new{
			roll = "1d6",
		}
	end
}

ActivatedAbility.RegisterType
{
	id = 'aura',
	text = 'Create Aura',
	createBehavior = function()
		return ActivatedAbilityAuraBehavior.new{
		}
	end
}

ActivatedAbility.RegisterType
{
	id = 'heal',
	text = 'Healing',
	createBehavior = function()
		return ActivatedAbilityHealBehavior.new{
			roll = "1d6",
		}
	end
}

ActivatedAbility.RegisterType
{
	id = 'setstamina',
	text = 'Set Stamina',
	createBehavior = function()
		return ActivatedAbilitySetStaminaBehavior.new{
			roll = "1",
		}
	end
}

ActivatedAbilitySetStaminaBehavior.summary = 'Set Stamina'

ActivatedAbility.RegisterType
{
	id = 'augmentedability',
	text = 'Augmented Ability',
	mono = true, --must be alone on an ability.
	createBehavior = function()

		local modifier = CharacterModifier.new{
			behavior = "modifyability",
			description = "",
			guid = dmhub.GenerateGuid(),
			name = "Modify Attack",
			source = "",
			cannotModifyAction = true,
		}

		CharacterModifier.TypeInfo.modifyability.init(modifier)

		return ActivatedAbilityAugmentedAbilityBehavior.new{
			modifier = modifier,
		}

	end
}

ActivatedAbility.RegisterType
{
	id = 'castspell',
	text = 'Cast Spell',
	mono = true, --must be used alone on an ability.
	createBehavior = function()

		local modifier = CharacterModifier.new{
			behavior = "modifyability",
			description = "",
			guid = dmhub.GenerateGuid(),
			name = "Modify Attack",
			source = "",
			cannotModifyAction = true,
		}

		CharacterModifier.TypeInfo.modifyability.init(modifier)

		return ActivatedAbilityCastSpellBehavior.new{
			modifier = modifier,
			spells = {},
		}

	end,
}

ActivatedAbility.RegisterType
{
	id = 'contestedattack',
	text = 'Contested Attack',
	createBehavior = function()
		return ActivatedAbilityContestedAttackBehavior.new{
			attackAttributes = {"str"},
			defenseAttributes = {"str"},
		}
	end
}

ActivatedAbility.RegisterType
{
	id = 'forcedmovement',
	text = 'Forced Movement',
	createBehavior = function()
		return ActivatedAbilityForcedMovementBehavior.new{
			distance = tostring(dmhub.unitsPerSquare),
		}
	end
}




ActivatedAbility.numTargets = "1"

ActivatedAbility.usageLimitOptions = {
	resourceRefreshType = 'none',
	charges = "0",
	resourceid = "none",
}

local g_warnedUsageLimitOptions = {}

--- The ability's usageLimitOptions, guaranteed to be a table.
--- Some records store a string here (an import tool wrote a truncated dict repr). Indexing
--- a string yields nil rather than throwing, so an unguarded caller takes the limited-use
--- path with no charges and prices the ability 0/0: permanently unusable, nothing logged.
--- @return table
function ActivatedAbility:GetUsageLimitOptions()
	local result = self.usageLimitOptions
	if type(result) == "table" then
		return result
	end

	local key = self.guid or self.name or "(unknown)"
	if not g_warnedUsageLimitOptions[key] then
		g_warnedUsageLimitOptions[key] = true
		dmhub.Debug(string.format(
			"usageLimitOptions:: ability %s (%s) stores a %s, not a table; treating it as having no usage limit",
			tostring(self.name), tostring(key), type(result)))
	end

	return ActivatedAbility.usageLimitOptions
end

function ActivatedAbility.StandardArgs()
	return {
		guid = dmhub.GenerateGuid(),
		iconid = "ui-icons/skills/1.png",
		name = 'New Ability',
		description = '',
		modifiers = {},
		display = {
			bgcolor = '#ffffffff',
			hueshift = 0,
			saturation = 1,
			brightness = 1,
		},

		range = dmhub.unitsPerSquare,
		numTargets = "1",
		repeatTargets = false,

		abilityType = 'none',
		targetType = 'self',

		behaviors = {},
	}
end

--- Creates a new ActivatedAbility with optional field overrides.
--- @param options nil|table Field overrides to apply on top of StandardArgs defaults.
--- @return ActivatedAbility
function ActivatedAbility.Create(options)

	local args = ActivatedAbility.StandardArgs()

	if options ~= nil then
		for k,v in pairs(options) do
			args[k] = v
		end
	end

	local ability = ActivatedAbility.new(args)
	-- Signals to AbilityEditor that this ability was freshly created so the
	-- entry modal (Template / Duplicate / Blank) fires on first edit. The
	-- _tmp_ prefix keeps it out of serialization, so the flag lives only in
	-- the session the ability was created.
	ability._tmp_isNewAbility = true
	return ability
end

--- Returns the unique id of this ability (uses guid or id field).
--- @return nil|string
function ActivatedAbility:GetID()
	--ugh, spells and abilities have a different field for their id.
	return self:try_get("guid", self:try_get("id"))
end

--- Returns the id of the primary condition inflicted by this ability (from its first behavior).
--- Creatures immune to this condition are unaffected; creatures with advantage on saves against it get advantage.
--- @return nil|string
--the ID of the primary condition that this spell is trying to inflict.
--Creatures immune from the primary condition will not be affected by the spell.
--Creatures with advantage on saving throws against the primary condition will
--get advantage on their saving throw against it.
function ActivatedAbility:PrimaryConditionID()
	local behaviors = self:try_get("behaviors", {})
	if #behaviors >= 1 then
		return behaviors[1]:ConditionID()
	end

	return nil
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMActivatedAbility.lua:2687
--- @param caster creature
--- @return boolean
function ActivatedAbility:AffectedByCover(caster)
	local behaviors = self:try_get("behaviors", {})
	for _,behavior in ipairs(behaviors) do
		if behavior:AffectedByCover(caster, self) then
			return true
		end
	end

	return false
end
--]==]

--- @return nil|ActivatedAbilityAttackBehavior
function ActivatedAbility:GetAttackBehavior()
	for _,behavior in ipairs(self.behaviors) do
		if behavior.summary == "Attack" then
			--summary "Attack" is the attack behavior's class default.
			return behavior --[[@as ActivatedAbilityAttackBehavior]]
		end
	end

	return nil
end

--- @param casterToken CharacterToken
--- @param behavior nil|ActivatedAbilityBehavior
--- @param symbols table
--- @return number
function ActivatedAbility:SaveDC(casterToken, behavior, symbols)
	if behavior ~= nil and behavior:has_key("dcvalue") and behavior.dcvalue ~= '' then
		return ExecuteGoblinScript(behavior.dcvalue, casterToken.properties:LookupSymbol(symbols), 0, string.format("Calculate DC: %s", self.name))
	end

	local result = casterToken.properties:SpellSaveDC(self)
	return result
end

--- @param casterCreature nil|creature
--- @return string
function ActivatedAbility:DescribeAOE(casterCreature)
	local rangeSetting = self.range
	if type(rangeSetting) == "string" and string.lower(rangeSetting) == "touch" then
		return "Touch"
	end
	
	if self.targetType == "self" then
		return "Self"
	end

	local range = self:GetRange(casterCreature)

	if self.targetType == "all" then
		return string.format("Within %s%s", MeasurementSystem.NativeToDisplayString(range), MeasurementSystem.Abbrev())
	end

	local radius = self:GetRadius(casterCreature, {})


	if self.targetType == "target" then
		return string.format("%s%s", MeasurementSystem.NativeToDisplayString(range), MeasurementSystem.Abbrev())
	end

	if self.targetType == "line" then
		return string.format("%sx%s%s Line", MeasurementSystem.NativeToDisplayString(range), MeasurementSystem.NativeToDisplayString(radius), MeasurementSystem.Abbrev())
	end

	if self.targetType == "cone" then
		return string.format("%s%s Cone", MeasurementSystem.NativeToDisplayString(range), MeasurementSystem.Abbrev())
	end

	if self.targetType == "cube" then
		return string.format("%s%s (%s%s Cube)", MeasurementSystem.NativeToDisplayString(range), MeasurementSystem.Abbrev(), MeasurementSystem.NativeToDisplayString(radius), MeasurementSystem.Abbrev())
	end

	if self.targetType == "sphere" then
		return string.format("%s%s (%s%s Sphere)", MeasurementSystem.NativeToDisplayString(range), MeasurementSystem.Abbrev(), MeasurementSystem.NativeToDisplayString(radius), MeasurementSystem.Abbrev())
	end

	if self.targetType == "cylinder" then
		return string.format("%s%s (%s%s Cylinder)", MeasurementSystem.NativeToDisplayString(range), MeasurementSystem.Abbrev(), MeasurementSystem.NativeToDisplayString(radius), MeasurementSystem.Abbrev())
	end

	if self.targetType == "emptyspace" then
		return string.format("%s%s (Empty Space)", MeasurementSystem.NativeToDisplayString(range), MeasurementSystem.Abbrev())
	end

	if self.targetType == "emptyspacefriend" then
		return string.format("%s%s (Empty Space or Friend)", MeasurementSystem.NativeToDisplayString(range), MeasurementSystem.Abbrev())
	end

	if self.targetType == "anyspace" then
		return string.format("%s%s (Any Space)", MeasurementSystem.NativeToDisplayString(range), MeasurementSystem.Abbrev())
	end

	return '--'
end

--- Returns the token to use as the origin for range calculations (explicit token id, invoker override, or caster).
--- @param token CharacterToken
--- @return CharacterToken
function ActivatedAbility:GetRangeSource(token)
	local rangeOriginTokenId = self:try_get("rangeOriginTokenId")
	if rangeOriginTokenId ~= nil then
		local tok = dmhub.GetTokenById(rangeOriginTokenId)

		if tok ~= nil and tok.valid then
			return tok
		end
	end

	if self:has_key("invoker") and self:try_get("rangeUsesInvoker") then
		local tok = dmhub.LookupToken(self.invoker)

		if tok ~= nil then
			return tok
		end
	end

	return token
end

--- Returns the AoE radius in world units (evaluates GoblinScript if needed).
--- @param casterCreature nil|creature
--- @param castingSymbols nil|table
--- @return number
function ActivatedAbility:GetRadius(casterCreature, castingSymbols)
    local radius = self:try_get("radius")
    local numericRadius = tonumber(radius)
    if numericRadius ~= nil then
        return numericRadius
    end

    if radius == nil then
        return 0
    end

	castingSymbols = castingSymbols or {}
	local symbols = {
		ability = self,
		mode = castingSymbols.mode or 1,
		charges = castingSymbols.charges or 1,
		upcast = castingSymbols.upcast or 0,
	}

	local caster = casterCreature or self:try_get("_tmp_boundCaster")
    if caster == nil then
        if type(radius) == "string" then
            local m = regex.MatchGroups(radius, "^(?<range>\\d+)")
            local leadingNumber = m ~= nil and tonumber(m.range) or nil
            if leadingNumber ~= nil then
                return leadingNumber
            end
        end

        return 0
    end
	return ExecuteGoblinScript(radius, caster:LookupSymbol(symbols))
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMActivatedAbility.lua:2969
--- @param casterCreature Creature
--- @param castingSymbols table
--- @param selfRange nil|string|number
--- @return number
function ActivatedAbility:GetRange(casterCreature, castingSymbols, selfRange)
	if selfRange == nil or selfRange == "" then
		selfRange = self.range
	end

	local result = nil
	if type(selfRange) == "string" and string.lower(selfRange) == "touch" then
		result = dmhub.unitsPerSquare
	elseif type(selfRange) == "number" then
		result = selfRange
	elseif type(selfRange) == "string" then
		local n = tonumber(selfRange)
		if n ~= nil then
			result = n
		else
			local _,_,range = string.find(selfRange, "^(%d+) feet$")
			if range ~= nil then
				result = tonumber(range)
			end
		end
	end

	if result == nil then
		local caster = casterCreature or self:try_get("_tmp_boundCaster")
		if caster == nil then
			if type(selfRange) == "string" then
				local _,_,range = string.find(selfRange, "^(%d+)")
				if range ~= nil then
					result = tonumber(range)
				end
			end

			--this means we really couldn't work out the range.
			if result == nil then
				result = dmhub.unitsPerSquare
			end
		else

			castingSymbols = castingSymbols or {}
			local symbols = {
				ability = self,
				mode = castingSymbols.mode or 1,
				charges = castingSymbols.charges or 1,
				upcast = castingSymbols.upcast or 0,
			}
			result = ExecuteGoblinScript(selfRange, caster:LookupSymbol(symbols))
		end
	end

	if result == nil then
		result = dmhub.unitsPerSquare
	end

	return result
end
--]==]

function ActivatedAbility:GetRangeDisadvantage(casterCreature, castingSymbols)
	return self:GetRange(casterCreature, castingSymbols, self.rangeDisadvantage)
end

--- @param casterToken CharacterToken
--- @param symbols table
--- @return integer
function ActivatedAbility:GetNumTargets(casterToken, symbols)
    symbols = symbols or {}
    if symbols.numtargetsoverride ~= nil then
        return symbols.numtargetsoverride
    end
	if self.targetType ~= "target" and self.targetType ~= "emptyspace" and self.targetType ~= "anyspace" then
		return 1
	end

    if casterToken == nil then
        local numericTargets = tonumber(self.numTargets)
        if numericTargets ~= nil then
            return numericTargets
        end

        --tonumber failed above, so numTargets is a formula string here.
        local m = regex.MatchGroups(self.numTargets --[[@as string]], "^(?<num>\\d+)")
        local leadingNumber = m ~= nil and tonumber(m.num) or nil
        if leadingNumber ~= nil then
            return leadingNumber
        end

        return 1
    end
	if casterToken.properties == nil then
		return 1
	end
	local targets = ExecuteGoblinScript(self.numTargets, casterToken.properties:LookupSymbol(symbols))
	return targets
end

--- May return a Loc table or nil. If not nil, it will describe the targeted shape.
--- @param casterToken CharacterToken
--- @param range number
--- @param symbols table
--- @return nil|Loc
function ActivatedAbility:CustomTargetShape(casterToken, range, symbols)
    return nil
end

--- @return boolean
--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMActivatedAbility.lua:2230
function ActivatedAbility:IsForcedMovement()
    return self:try_get("targeting") == "straightline"
end
--]==]

--- @return nil|string
function ActivatedAbility:ForcedMovementType()
    if self:IsForcedMovement() then
        return self:try_get("forcedMovement", "slide")
    else
        return nil
    end
end

--- @return boolean
function ActivatedAbility:VerticalTargeting()
    local forcedMovement = self:try_get("forcedMovement")
    if forcedMovement ~= nil and string.starts_with(forcedMovement, "vertical_") then
        return true
    end

    return false
end

local function ResolveForcedMovementOrigin(symbols)
    local originLoc = symbols.forcedMovementOrigin
    local originToken = nil

    local originTokenId = symbols.forcedMovementOriginTokenId
    if originTokenId ~= nil then
        originToken = dmhub.GetTokenById(originTokenId)
        if originToken ~= nil and originToken.valid then
            return originToken, originLoc or originToken.loc
        end
    end

    --A saved location remains a valid fallback if its source token has left the map.
    if originLoc ~= nil then
        return nil, originLoc
    end

    local invoker = symbols.invoker
    if type(invoker) == "function" then
        invoker = invoker("self")
    end

    if type(invoker) == "table" then
        originToken = dmhub.LookupToken(invoker)
        if originToken ~= nil then
            originLoc = originToken.loc
        end
    end

    return originToken, originLoc
end

--Creature-origin forced movement is measured edge-to-edge so large tokens do
--not gain legal diagonal pushes from the arbitrary anchor of their footprint.
local function ForcedMovementOriginDistanceFunction(originToken, originLoc, movedToken)
    if originToken ~= nil and originToken.valid then
        local originLocs = originToken:LocsOccupyingWhenAt(originLoc)
        return function(loc)
            local result = nil
            for _,sourceLoc in ipairs(originLocs) do
                for _,targetLoc in ipairs(movedToken:LocsOccupyingWhenAt(loc)) do
                    local distance = sourceLoc:DistanceInTiles(targetLoc)
                    if result == nil or distance < result then
                        result = distance
                    end
                end
            end

            return result or originLoc:DistanceInTiles(loc)
        end
    end

    return function(loc)
        return originLoc:DistanceInTiles(loc)
    end
end

local function MovementConstraintPredicate(symbols, movedToken)
    local constraint = symbols.movementconstraint
    if type(constraint) ~= "table" then
        return nil
    end

    local anchors = {}
    for _,anchorid in ipairs(constraint.anchorids or {}) do
        local anchorToken = dmhub.GetTokenById(anchorid)
        if anchorToken ~= nil and anchorToken.valid and anchorToken.loc ~= nil then
            local distanceFromAnchor = ForcedMovementOriginDistanceFunction(anchorToken,
                anchorToken.loc, movedToken)
            anchors[#anchors+1] = {
                distance = distanceFromAnchor,
                start = distanceFromAnchor(movedToken.loc),
            }
        end
    end

    if #anchors == 0 then
        return function()
            return false
        end
    end

    local mode = constraint.mode or "not_closer"
    return function(loc)
        local distanceMoved = loc:DistanceInTiles(movedToken.loc)

        if mode == "toward" then
            for _,anchor in ipairs(anchors) do
                if anchor.start - anchor.distance(loc) >= distanceMoved then
                    return true
                end
            end
            return false
        end

        for _,anchor in ipairs(anchors) do
            local destinationDistance = anchor.distance(loc)
            if mode == "away" then
                if destinationDistance - anchor.start < distanceMoved then
                    return false
                end
            elseif destinationDistance < anchor.start then
                return false
            end
        end

        return true
    end
end

function ActivatedAbility:TargetLocMaxElevationChangeFunction(casterToken, symbols)
    --Teleport targeting: distance is Chebyshev -- max(|dx|, |dy|, |dz|) -- so a
    --"teleport 5" may end up to 5 squares above or below the creature's current
    --altitude, independently of the horizontal component (which the radius marker
    --already bounds). Like the forced-movement calculators below, this returns
    --ABSOLUTE altitudes; landing on the ground at the target tile is the lowest
    --possible landing spot.
    if (self.targetType == "emptyspace" or self.targetType == "anyspace") and self:try_get("behaviors") ~= nil and self:GetMovementType(casterToken, symbols) == "teleport" then
        local range = symbols.range
        if range == nil then
            range = self:GetRange(casterToken.properties, symbols) / dmhub.unitsPerSquare
        end
        local casterAlt = casterToken.loc.altitude
        return function(loc)
            local groundAlt = loc.withGroundAltitude.altitude
            local minAltitude = math.max(groundAlt, casterAlt - range)
            local maxAltitude = math.max(minAltitude, casterAlt + range)
            return minAltitude, maxAltitude
        end
    end

    if self:try_get("targeting") == "straightline" and (self.targetType == "emptyspace" or self.targetType == "anyspace") and symbols.invoker ~= nil then
        local originToken, originLoc = ResolveForcedMovementOrigin(symbols)
        local forcedMovement = symbols.forcedmovement or self:try_get("forcedMovement")
        if originLoc ~= nil then
            local distanceFromOrigin = ForcedMovementOriginDistanceFunction(originToken, originLoc, casterToken)
            local startingAltitudeDelta = casterToken.loc.altitude - originLoc.altitude
            local distanceStart = math.max(startingAltitudeDelta, distanceFromOrigin(casterToken.loc))

            --The vertical calculators below work in deltas internally but must
            --return ABSOLUTE altitudes, since the action bar's altitude controller
            --feeds the result straight into loc:WithAltitude. Anchor them on the
            --altitude of the creature being moved.
            local casterAlt = casterToken.loc.altitude

            if forcedMovement == "vertical_push" or forcedMovement == "vertical_pull" then
                return function(loc)
                    local min = nil
                    local max = nil
                    for i=-symbols.range,symbols.range do
                        local moveDistance = loc:DistanceInTiles(casterToken.loc)
                        local distanceFromPusher = distanceFromOrigin(loc)
                        local altitudeDelta = (casterToken.loc.altitude + i) - originLoc.altitude
                        distanceFromPusher = math.max(altitudeDelta, distanceFromPusher)
                        moveDistance = math.max(moveDistance, math.abs(i))

                        local allowed
                        if forcedMovement == "vertical_pull" then
                            allowed = distanceFromPusher <= (distanceStart - moveDistance)
                        else
                            allowed = distanceFromPusher >= (distanceStart + moveDistance)
                        end

                        if allowed then
                            if min == nil then
                                min = i
                            end

                            max = i
                        end

                    end
                    return casterAlt + (min or 0), casterAlt + (max or 0)
                end
            elseif forcedMovement == "vertical_slide" then
                return function(loc)
                    return casterAlt - symbols.range, casterAlt + symbols.range
                end
            end
        end
    end

    return nil

end

local g_verticalForcedMovement = {vertical_push = true, vertical_pull = true, vertical_slide = true}

--- True for the forced movement types whose target carries a chosen altitude.
--- @param forcedMovement string|nil
--- @return boolean
function ActivatedAbility.IsVerticalForcedMovement(forcedMovement)
    return g_verticalForcedMovement[forcedMovement or ""] == true
end

--- The loc to hand CharacterToken:Move / MarkMovementArrow for a vertical forced move.
--- The calculators above return ABSOLUTE altitudes, but the engine reads a straight-line
--- move's loc altitude as height above the ground at the destination. Handing it the
--- absolute value counted raised ground twice: a pull of 4 from ground 3 went to 10 and
--- fell 7 (TYXFY9RY). Convert only at that hand-off; the picked loc itself stays absolute.
---
--- A pick below the destination ground is kept (a negative height) only when it is also
--- below the mover's own altitude: the player dialed it down, so the engine slams the
--- creature into the ground. Otherwise it clamps to 0 (no vertical part), so a pull left
--- level still rides up a gentle slope instead of colliding with it.
--- @param loc Loc
--- @param moverAltitude integer absolute altitude of the creature being moved
--- @return Loc
function ActivatedAbility.VerticalForcedMovementEngineLoc(loc, moverAltitude)
    local height = loc.altitude - loc.withGroundAltitude.altitude
    if height < 0 and loc.altitude >= moverAltitude then
        height = 0
    end
    return loc:WithAltitude(height)
end

--returns a predicate function saying if a target loc passes the filter.
function ActivatedAbility:TargetLocPassesFilterPredicate(casterToken, symbols)

    print("MARKER:: PASSES FILTER...")

    --transient whitelist of allowed squares (a list of Locs). Set on temporary
    --ability clones that prompt for a pick restricted to specific squares, e.g.
    --shift_wall_voxel choosing which vacated square a wall moves into.
    local restrictLocs = self:try_get("_tmp_restrictLocs")
    if restrictLocs ~= nil then
        return function(loc)
            for _,allowed in ipairs(restrictLocs) do
                if loc.x == allowed.x and loc.y == allowed.y and loc.floor == allowed.floor then
                    return true
                end
            end
            return false
        end
    end
    if self:try_get("targeting") == "straightline" and (self.targetType == "emptyspace" or self.targetType == "anyspace") and symbols.invoker ~= nil then
        local originToken, originLoc = ResolveForcedMovementOrigin(symbols)

        if originLoc ~= nil then
            local distanceFromOrigin = ForcedMovementOriginDistanceFunction(originToken, originLoc, casterToken)
            local distanceStart = distanceFromOrigin(casterToken.loc)
            local forcedMovement = symbols.forcedmovement or self:try_get("forcedMovement")
            if forcedMovement == "push" or forcedMovement == "pull" or forcedMovement == "vertical_push" or forcedMovement == "vertical_pull" then
                return function(loc)
                    local moveDistance = loc:DistanceInTiles(casterToken.loc)
                    local distanceFromPusher = distanceFromOrigin(loc)
                    if forcedMovement == "push" or forcedMovement == "vertical_push" then
                        return distanceFromPusher >= (distanceStart + moveDistance)
                    else
                        return distanceFromPusher <= (distanceStart - moveDistance)
                    end
                end
            end
        end
    end

    if self.targetType == "emptyspace" or self.targetType == "anyspace" then
        local movementConstraint = MovementConstraintPredicate(symbols, casterToken)
        if movementConstraint ~= nil then
            return movementConstraint
        end
    end

    if self.targetType == "emptyspace" then
		if symbols.compeltoward ~= nil then
			print("MARKER:: COMPEL...")
			local tok = dmhub.LookupToken(symbols.compeltoward)
			if tok ~= nil then
				--Measure between the creatures' whole bodies, so a mover bigger than one square isn't judged from just one corner square.
				local distanceFromTarget = ForcedMovementOriginDistanceFunction(tok, tok.loc, casterToken)
				local distanceNow = distanceFromTarget(casterToken.loc)
				return function(loc)
					local distanceThen = distanceFromTarget(loc)
					local distanceMoved = loc:DistanceInTiles(casterToken.loc)
					local movedCloser = distanceNow - distanceThen
					return movedCloser >= distanceMoved
				end
			end
		elseif symbols.compeladjacent ~= nil then
			print("MARKER:: COMPEL ADJACENT...")
			local tok = dmhub.LookupToken(symbols.compeladjacent)
			if tok ~= nil then
				return function(loc) 
					return loc:DistanceInTiles(tok.loc) <= MeasurementSystem.NativeSystem().tileSize
				end
			end

		end
    end

	if (self.targetType ~= 'emptyspace' and self.targetType ~= 'anyspace') or self.targetFilter == "" then
        print("MARKER:: ALL TRUE")
		return function(loc) return true end
	end

	local symbolsCopy = shallow_copy_table(symbols)

    print("MARKER:: GENERAL", self.targetType, "X (", self.targetFilter, ")")
	return function(loc)
		local symbolizedLoc = Loc.Create(loc)
		--make the casting token available to Loc GoblinScript fields that must
		--exclude it (e.g. AdjacentToWater treats other water elementals as
		--bodies of water, but never the caster itself). _tmp_ = transient.
		symbolizedLoc._tmp_casterid = casterToken.charid
		symbolsCopy.target = symbolizedLoc

		local result = GoblinScriptTrue(ExecuteGoblinScript(self.targetFilter, casterToken.properties:LookupSymbol(symbolsCopy), 0, string.format("Target location filter for %s", self.name)))
		return result
	end
end


--Returns the failure message for the first abilityFilters entry whose formula
--evaluates false, or nil if all pass. The failing filter table itself is
--returned as a second value so callers can inspect extra fields on the entry
--(e.g. sightlines = true asks the action bar to draw line-of-sight arrows from
--enemies that can see the caster while the blocked ability is hovered).
--Callers that use this in an `or` expression naturally truncate to just the
--message.
function ActivatedAbility:AbilityFilterFailureMessage(casterCreature)
    local filters = self:try_get("abilityFilters", {})

    for _,filter in ipairs(filters) do
        local result = ExecuteGoblinScript(filter.formula, casterCreature:LookupSymbol{}, 1, "Test ability filter")
        if not GoblinScriptTrue(result) then
            return StringInterpolateGoblinScript(filter.reason, casterCreature), filter
        end
    end

    return nil
end


--Objects can opt into being targeted by abilities that do not normally target
--objects: if the object's properties (e.g. a Targetable component's
--TargetableObject) carry a non-empty additionalTargetFilter GoblinScript and it
--passes when evaluated with this ability bound to the "ability" symbol, the
--object is targetable by this ability. e.g. 'Ability.Keywords has "Strike"'
--makes any strike able to target the object.
--- @param casterToken CharacterToken
--- @param targetToken CharacterToken
--- @param symbols table
--- @return boolean
function ActivatedAbility:ObjectGrantsTargeting(casterToken, targetToken, symbols)
	if not targetToken.isAttackableObject then
		return false
	end

	local props = targetToken.properties
	if props == nil then
		return false
	end

	local filter = props:try_get("additionalTargetFilter", "")
	if filter == "" then
		return false
	end

	local filterSymbols = table.shallow_copy(symbols or {})
	filterSymbols.ability = GenerateSymbols(self)
	filterSymbols.caster = GenerateSymbols(casterToken.properties)

	return GoblinScriptTrue(ExecuteGoblinScript(filter, props:LookupSymbol(filterSymbols), 0, string.format("Additional targeting filter for %s", self.name)))
end

--- Renders a reasoned filter's message for the tooltip on a greyed-out target. A filter
--- added by a modifier (Modify Abilities -> Reasoned Filter) knows the name of the effect
--- that added it, and that gets appended in brackets -- "No line of effect to this creature
--- (Everything The Light Touches)." -- so the player can see what is stopping them. Filters
--- authored on the ability itself carry no source and read exactly as written.
--- @param reasonedFilter table
--- @param symbols table
--- @return string
function ActivatedAbility.FormatFilterReason(reasonedFilter, symbols)
	--never nil: StringInterpolateGoblinScript returns nil only for a nil string.
	local reason = StringInterpolateGoblinScript(reasonedFilter.reason or "", symbols) --[[@as string]]

	local sourceName = reasonedFilter.sourceName
	if sourceName == nil or sourceName == "" or reason == "" then
		return reason
	end

	--the author already named the effect in the text; don't say it twice.
	if string.find(reason, sourceName, 1, true) ~= nil then
		return reason
	end

	--keep the bracket inside the sentence rather than after the full stop.
	local terminator = ""
	if string.sub(reason, -1) == "." then
		reason = string.sub(reason, 1, -2)
		terminator = "."
	end

	return string.format("%s (%s)%s", reason, sourceName, terminator)
end

--- True when targetToken is an object hidden from players (a concealed Snare Trap)
--- and the local user is not in the Director experience. Such an object is no
--- target and must get no targeting marker or reason either: any of those would
--- give its position away. Revealing the object, or being the Director, makes it false.
--- @param targetToken CharacterToken
--- @return boolean
function ActivatedAbility.ObjectHiddenFromLocalPlayer(targetToken)
	return targetToken.isObject and targetToken.objectInvisibleToPlayers and not dmhub.isDM
end

--- @param casterToken CharacterToken
--- @param targetToken CharacterToken
--- @param symbols table May carry burstSightToken: a burst then checks sight to the target from that creature instead of the caster.
--- @param filterOverride nil|string
--- @param rankReasons nil|boolean True when the caller shows the reason to the user (the action bar). A target with only a warning, such as Hidden, then still runs every other check, so a more important reason replaces the warning. Without it the warning is returned at once, which keeps yes/no callers like the Monster AI cheap.
--- @return boolean, nil|string, nil|string The first value is true if the target passes the filter, false otherwise. The second value can be a reason why the target does not match the filter. The third is "hidden" when that reason is only the Hidden warning (see GameSystem.AllowTargeting).
function ActivatedAbility:TargetPassesFilter(casterToken, targetToken, symbols, filterOverride, rankReasons)

	local conditionid = self:PrimaryConditionID()

	--if spell cannot target self.
	--Flag-gated exception: a creature carrying the "Can Target Self" custom attribute (> 0) may
	--include itself among an ability's targets alongside its other candidates (e.g. a compelled
	--free strike that may hit an adjacent creature OR itself). The same flag also waives the
	--ability's allegiance filter for the self target (see isAnyObject below), so a monster whose
	--free strike is allegiance-restricted to enemies can still choose itself. Inert otherwise.
	local canTargetSelfOverride = false
	if casterToken.properties == targetToken.properties then
		canTargetSelfOverride = casterToken.properties:CalculateNamedCustomAttribute("Can Target Self") > 0
		if (not self.selfTarget) and (not self.forceCasterTarget) and (not canTargetSelfOverride) then
			return false
		end
	end

	--A refusal with a reason (a Hidden enemy) is a warning the Director or a player may
	--override. When the reason will be shown, keep checking so any hard refusal below still
	--wins, and return the warning at the end.
	local allowed, warningReason, warningKind = GameSystem.AllowTargeting(casterToken, targetToken, self)
	if not allowed then
		if warningReason == nil then
			return false
		end
		if not rankReasons then
			return false, warningReason, warningKind
		end
	end

	--An ability an object grants to the creatures adjacent to it (a Field
	--Ballista's Deactivate) can only be used on that object.
	local grantingid = self:try_get("grantingObjectTokenId")
	if grantingid ~= nil and targetToken.charid ~= grantingid then
		return false
	end

	--Finishing a Double Strike: the creatures the first strike hit are not new targets.
	local excludedids = self:try_get("excludedTargetTokenIds")
	if excludedids ~= nil and excludedids[targetToken.charid] then
		return false
	end

	if targetToken.properties:CalculateNamedCustomAttribute("Untargetable") > 0 then
		return false
	end

	--An object hidden from players (a concealed Snare Trap) is not a target
	--outside the Director experience, like an invisible creature. Targeting it
	--would reveal it.
	if ActivatedAbility.ObjectHiddenFromLocalPlayer(targetToken) then
		return false
	end

    --A burst sees its targets from the caster, or from the creature whose space it is used from.
    --symbols.burstSightToken does the same for one check: the action bar passes the Beastheart for
    --enemies only in Bring the Thunder's second burst around them.
    local sightToken = casterToken
    if self.targetType == "all" then
        local actingFromId = self:try_get("actingFromTokenId")
        --- @type nil|CharacterToken
        local actingFrom = type(symbols) == "table" and rawget(symbols, "burstSightToken") or nil
        if actingFrom == nil and actingFromId ~= nil then
            actingFrom = dmhub.GetTokenById(actingFromId)
        end
        if actingFrom ~= nil then
            sightToken = actingFrom
        end
    end

    --Seismic Step / Seismic Sense: no line of effect needed to a target on the ground.
    if self.targetType == "all" and sightToken.floorIndex == targetToken.floorIndex and sightToken:GetLineOfSight(targetToken, casterToken.properties:GetPierceWalls()) <= 0
        and not RuleUtils.IgnoresLineOfEffectTo(casterToken, targetToken) then
        --A sight-blocking object (a boulder, a solid block) hides its own square, so the engine reports no
        --sight to it. It still counts as reached if the line to one of its squares is stopped only at that
        --square's own edge (within 1 tile of its centre), not by something further out such as a wall.
        --Limit: a wall flush against the object's near face stops the line in the same place, so it is not told apart.
        local seen = false
        if targetToken.isObject then
            local pierce = casterToken.properties:GetPierceWalls()
            local viewerRadius = sightToken.tileSize * 0.5
            for _,loc in ipairs(targetToken.locsOccupying) do
                local info = sightToken:GetLineOfSightToSpaceInfo(loc, pierce)
                --obstructionDist is a fraction of the sightline from the viewer's EDGE (the caster,
                --or the creature it acts from) to the square's centre, so scale it by that length.
                --A square's own edge is at most ~0.71 tiles from its centre; a grid wall that does
                --not touch the square is at least 1.5 away, so 1 tile splits the two.
                local dx = loc.x - sightToken.loc.x
                local dy = loc.y - sightToken.loc.y
                local sightline = math.max(0, math.sqrt(dx*dx + dy*dy) - viewerRadius)
                if info.cover > 0 or sightline * (1 - info.obstructionDist) <= 1 then
                    seen = true
                    break
                end
            end
        end
        if not seen then
            return false
        end
    elseif self.targetType ~= "map" and symbols.targetArea ~= nil and targetToken:GetLineOfSight(symbols.targetArea.origin, targetToken.properties:GetPierceWalls()) <= 0 then
        return false
    end

    if self.targetAllegiance == "dead" then
        print("Dead:: isCorpse =", targetToken.isCorpse)
        if not targetToken.isCorpse then
            return false
        end

        print("Dead:: Trying target...")

        local objectInstance = targetToken.objectInstance

        if objectInstance == nil then
            print("Dead:: No object instance")
            return false
        end

        local corpseComponent = objectInstance:GetComponent("Corpse")
        if corpseComponent == nil then
            print("Dead:: No corpse component")
            return false
        end

        targetToken = corpseComponent.properties:DeadCreatureToken()
        print("Dead:: targetToken =", targetToken)
        if targetToken == nil then
            return false
        end
    else

        if (not self.objectTarget) and targetToken.isObject then
            --the object may still grant targeting to this ability via its
            --additionalTargetFilter (see ObjectGrantsTargeting).
            if not self:ObjectGrantsTargeting(casterToken, targetToken, symbols) then
                return false
            end
        elseif self.objectTarget and targetToken.isObject and (not targetToken.isAttackableObject) then
            return false
        end

        ---Treat creature as an object
        local treatAsObject = (not targetToken.isObject) and targetToken.properties ~= nil and targetToken.properties:try_get("treatAsObject", false)

        -- Block creature-objects from non-objectTarget abilities.
        if self.objectTarget ~= true and treatAsObject then
            return false
        end

        -- Allegiance checks: objects and creature-objects bypass allegiance filters.
        -- A flagged self target ("Can Target Self") also bypasses them, so an allegiance-
        -- restricted free strike can still land on the caster itself.
        local isAnyObject = targetToken.isObject or treatAsObject or canTargetSelfOverride

        if self.targetAllegiance == "none" and (not isAnyObject) then
            return false
        end

        --IsFriendForTargeting is tri-state (true friend / false enemy / nil neither):
        --a neutralized ally passes neither allegiance gate, so both compare strictly.
        if self.targetAllegiance == 'enemy' and IsFriendForTargeting(casterToken, targetToken) ~= false and (not isAnyObject) then
            return false
        end

        if self.targetAllegiance == 'ally' and IsFriendForTargeting(casterToken, targetToken) ~= true and (not isAnyObject) then
            return false
        end
    end

    if filterOverride == nil then
        local passes, filterReason = self:TargetPassesAuthoredFilters(casterToken, targetToken, symbols)
        if not passes then
            return false, filterReason
        end
        if warningReason ~= nil then
            return false, warningReason, warningKind
        end
        return true
    end

    --A caller's own filter formula replaces the ability's custom filters and target filter.
    local filter = filterOverride
    local reasonedFilters = self:try_get("reasonedFilters", {})
    if filter == "" and #reasonedFilters == 0 then
        if warningReason ~= nil then
            return false, warningReason, warningKind
        end
        return true
    end

    local caster = GenerateSymbols(casterToken.properties)

    symbols = table.shallow_copy(symbols or {})
    symbols.invoker = symbols.invoker or caster
    symbols.caster = caster
    --strict == false: tri-state IsFriendForTargeting returns nil for a neutralized
    --ally, which is not an enemy.
    symbols.enemy = IsFriendForTargeting(casterToken, targetToken) == false
	symbols.target = GenerateSymbols(targetToken.properties)

	local result = filter == "" or GoblinScriptTrue(ExecuteGoblinScript(filter, targetToken.properties:LookupSymbol(symbols), 0, string.format("Target filter for %s", self.name)))
    if not result then
        return false
    end

    for _,reasonedFilter in ipairs(reasonedFilters) do
        local result = GoblinScriptTrue(ExecuteGoblinScript(reasonedFilter.formula, targetToken.properties:LookupSymbol(symbols), 0, string.format("Target reasoned filter for %s", self.name)))
        if not result then
            return false, ActivatedAbility.FormatFilterReason(reasonedFilter, symbols)
        end
    end

    if warningReason ~= nil then
        return false, warningReason, warningKind
    end

    return result
end

--- Evaluates only the authored filter formulas -- customTargetFilters
--- (Ability Filters), the Target Filter formula, and Reasoned Filters --
--- against a prospective target. None of TargetPassesFilter's structural
--- gates (allegiance, untargetable, line of sight) run here. Use where the
--- target is predetermined (e.g. a triggered ability targeting its subject)
--- and only the author's filters should gate it.
--- @param casterToken CharacterToken
--- @param targetToken CharacterToken
--- @param symbols table
--- @return boolean, nil|string
function ActivatedAbility:TargetPassesAuthoredFilters(casterToken, targetToken, symbols)
	local reasonedFilters = self:try_get("reasonedFilters", {})
	local customFilters = self:try_get("customTargetFilters", {})
	local filter = self.targetFilter
	if filter == "" and #reasonedFilters == 0 and #customFilters == 0 then
		return true
	end

	--Same symbol environment TargetPassesFilter builds for its formulas.
	local caster = GenerateSymbols(casterToken.properties)
	symbols = table.shallow_copy(symbols or {})
	symbols.invoker = symbols.invoker or caster
	symbols.caster = caster
	--strict == false: tri-state IsFriendForTargeting, nil (neutral) is not an enemy.
	symbols.enemy = IsFriendForTargeting(casterToken, targetToken) == false
	symbols.target = GenerateSymbols(targetToken.properties)

	for _,customFilter in ipairs(customFilters) do
		if not GoblinScriptTrue(ExecuteGoblinScript(customFilter, targetToken.properties:LookupSymbol(symbols), 0, string.format("Target filter for %s", self.name))) then
			return false
		end
	end

	if filter ~= "" and not GoblinScriptTrue(ExecuteGoblinScript(filter, targetToken.properties:LookupSymbol(symbols), 0, string.format("Target filter for %s", self.name))) then
		return false
	end

	for _,reasonedFilter in ipairs(reasonedFilters) do
		if not GoblinScriptTrue(ExecuteGoblinScript(reasonedFilter.formula, targetToken.properties:LookupSymbol(symbols), 0, string.format("Target reasoned filter for %s", self.name))) then
			return false, ActivatedAbility.FormatFilterReason(reasonedFilter, symbols)
		end
	end

	return true
end

--- @return boolean
function ActivatedAbility:CanDuplicateTargets()
	return self.repeatTargets
end

--- @param casterToken CharacterToken
--- @param targets AbilityTarget[]
--- @param symbols table
--- @return boolean
function ActivatedAbility:CanSelectMoreTargets(casterToken, targets, symbols)
	local numTargets = self:GetNumTargets(casterToken, symbols)
	if type(numTargets) ~= "number" then
		return false
	end
	if self.sequentialTargeting and #targets == 1 then
		return false
	end
	return numTargets > #targets
end

--- @param casterToken CharacterToken
--- @param targets AbilityTarget[]
--- @param symbols Symbols
--- @return boolean
function ActivatedAbility:CanCastAsIs(casterToken, targets, symbols)
	if self.targetType == 'all' or self.targetType == 'map' or self.targetType == 'areatemplate' then
		return true
	end
	if self.targetType == 'self' then
		return true
	end
	--The caster is always a target, so this can be cast with nobody else chosen.
	--It used to be stuck when no ally was in range.
	if self.forceCasterTarget and self.targetType == 'target' then
		return true
	end
	local numTargets = self:GetNumTargets(casterToken, symbols)
	if self.sequentialTargeting and #targets == 1 then
		return true
	end
	return numTargets == 0 or #targets > 0
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMActivatedAbility.lua:2643
--- @param casterToken CharacterToken
--- @param targets AbilityTargets[]
--- @param symbols Symbols
--- @param synthesizedSpells nil|(ActivatedAbility[])
--- @return string
function ActivatedAbility:PromptText(casterToken, targets, symbols, synthesizedSpells)
	if self:try_get("promptOverride") ~= nil then
		return self.promptOverride
	end

	if synthesizedSpells ~= nil then
		if #synthesizedSpells == 0 then
			return "No valid abilities"
		else
			return "Choose an ability"
		end
	end

	if self:try_get("attackOverride") ~= nil and self.attackOverride:try_get("ammoType") ~= nil then
		return ""
	end

	if self.targetType == 'all' then
		return ""
	end

	local numTargets = self:GetNumTargets(casterToken, symbols)
	if numTargets == 0 then
		return ""
	end

	if numTargets == 1 and #targets == 0 then
		return "Choose a target"
	end

	if numTargets >= 99 then
		return "Choose Targets"
	end

	if self.sequentialTargeting and symbols.targetnumber ~= nil and symbols.targetcount ~= nil then
		return string.format("Choose Target %d/%d", symbols.targetnumber, symbols.targetcount)
	end

	return string.format("Choose Target %d/%d", #targets+1, numTargets)
	
end
--]==]

--- if this ability can be cast with these targets.
--- @param casterToken CharacterToken
--- @param targets AbilityTarget[]
--- @param symbols Symbols
--- @return boolean
function ActivatedAbility:CanCast(casterToken, targets, symbols)
	local numTargets = self:GetNumTargets(casterToken, symbols)
	if numTargets == 0 then
		return #targets == 0
	else
		return #targets > 0 and #targets <= numTargets
	end
end

--- @return integer
function ActivatedAbility:NumberOfResources()
	return 1
end

--- @return string|nil
function ActivatedAbility:ActionResource()
	if self:has_key("actionResourceId") then
		if self.actionResourceId == 'none' then
			return nil
		end

		return self.actionResourceId
	end

	if self.castingTime == "action" then
		return "standardAction"
	elseif self.castingTime == "bonus" then
		return "bonusAction"
	elseif self.castingTime == "reaction" then
		return "reaction"
	end

	return nil
end

--- @return boolean
function ActivatedAbility:MultiCharge()
	return self:GetUsageLimitOptions().multicharge == true
end

--given a cost being paid to use this ability, calculates the "Dice Faces" symbol.
function ActivatedAbility.CalculateDiceFaces(cost)
	if cost ~= nil then
		local resourceTable = dmhub.GetTable("characterResources")
		for i,entry in ipairs(cost.details) do
			local resource = resourceTable[entry.cost]
			if resource ~= nil and resource.diceType ~= "none" then
				if entry.paymentOptions[1].resourceid == entry.cost then
					return tonumber(resource.diceType) or 0
				elseif #entry.paymentOptions == 0 then
					--we generally allow expended options to just cast if they are forced
					--so return the expended option if there is one.
					if #entry.expendedOptions > 0 then
						local otherResource = resourceTable[entry.expendedOptions[1].resourceid]
						return tonumber(otherResource.diceType) or 0
					end

					return tonumber(resource.diceType)
				else
					local otherResource = resourceTable[entry.paymentOptions[1].resourceid]
					return tonumber(otherResource.diceType) or 0
				end
			end
		end
	end

	return 0
end

--- Returns a temporary clone of this ability switched to mode i, or self if unchanged.
--- @param i integer
--- @return ActivatedAbility
function ActivatedAbility:SwitchModes(i)
    if (not self:has_key("modeList")) or self.modeList[i] == nil or (not self.modeList[i].hasAbility) or self.modeList[i].variation == nil then
        return self
    end

    local result = self.modeList[i].variation:MakeTemporaryClone()
    result.OnBeginCast = self:try_get("OnBeginCast")
    result.OnFinishCast = self:try_get("OnFinishCast")
    result.multipleModes = self.multipleModes

    -- Preserve invoke-specific fields through mode switch.
    result.invoker = self:try_get("invoker")
    -- Including the forced-strike targeting marker: losing it here would put
    -- the slider back on "Enemies" the moment the player flipped mode.
    result._tmp_aimedByOpposingCreature = self:try_get("_tmp_aimedByOpposingCreature")
    -- Keep any targeting override when switching modes.
    if self:try_get("_tmp_targetingOverride") ~= nil then
        result:OverrideTargeting(self._tmp_targetingOverride)
    end
    result.skippable = self:try_get("skippable")
    result.countsAsCast = self:try_get("countsAsCast")
    --A mode variation can carry its own prompt (e.g. a shift hint); otherwise keep the parent's.
    result.promptOverride = result:try_get("promptOverride") or self:try_get("promptOverride")
    -- Keep the opt-out across the mode switch, or a minion gets asked for one target
    -- per squad member.
    result.disableSquadCoordination = self:try_get("disableSquadCoordination")

    if result.resourceCost == "none" then
        result.resourceCost = self.resourceCost
        result.resourceNumber = self.resourceNumber
    end

    result.actionNumber = self.actionNumber
    result.actionResourceId = self.actionResourceId
    local modeList = DeepCopy(self.modeList)
    for i=1,#modeList do
        if (not modeList[i].hasAbility) or modeList[i].variation == nil then
            modeList[i].hasAbility = true
            modeList[i].variation = self
        end
    end

    result.modeList = modeList
    return result
end

--- Whether mode modeIndex can be used. Checks the mode's condition (about the
--- caster) and, when targetToken is given, its targetCondition (the editor's
--- "Target Filter", about the target). The action bar and the Monster AI both
--- check this before offering or casting a mode.
--- @param casterToken nil|CharacterToken nil skips the caster check
--- @param targetToken nil|CharacterToken nil skips the target check
--- @param modeIndex integer
--- @param symbols nil|table the cast's symbols, so a condition can read them (e.g. Cost Discount).
--- @return boolean available
--- @return nil|"caster"|"target" failedOn which check failed, when not available
function ActivatedAbility:ModeAvailableForTarget(casterToken, targetToken, modeIndex, symbols)
    local mode = self:try_get("modeList", {})[modeIndex]
    if mode == nil or casterToken == nil then
        return mode ~= nil, nil
    end
    if (mode.condition or "") ~= "" then
        local result = ExecuteGoblinScript(mode.condition, casterToken.properties:LookupSymbol(symbols or {}), 1, "Mode condition")
        if not (type(result) == "number" and result > 0) then
            return false, "caster"
        end
    end
    if not self:ModeTargetFilterPasses(casterToken, targetToken, modeIndex) then
        return false, "target"
    end
    return true, nil
end

--- Only the target half of ModeAvailableForTarget: whether targetToken passes
--- mode modeIndex's targetCondition (true when the mode has none). Use it when
--- the caster half was already checked, e.g. once per target in a list.
--- @param casterToken CharacterToken
--- @param targetToken nil|CharacterToken nil passes
--- @param modeIndex integer
--- @return boolean
function ActivatedAbility:ModeTargetFilterPasses(casterToken, targetToken, modeIndex)
    local mode = self:try_get("modeList", {})[modeIndex]
    if mode == nil or (mode.targetCondition or "") == "" or targetToken == nil or targetToken.properties == nil then
        return true
    end
    local symbols = { target = GenerateSymbols(targetToken.properties) }
    return GoblinScriptTrue(ExecuteGoblinScript(mode.targetCondition,
        casterToken.properties:LookupSymbol(symbols), 0, "Mode target filter"))
end

--- Whether this cast picks its target first and its mode second. Needs the
--- setting, plain Multiple Modes (a variation swaps in another ability), and
--- exactly one creature target. numTargets can be a formula, so the count is
--- worked out for this caster each time; with more targets the ability
--- behaves like any other multi-mode ability.
--- @param casterToken nil|CharacterToken
--- @param symbols nil|table
--- @return boolean
function ActivatedAbility:UsesTargetFirstModes(casterToken, symbols)
    if self.multipleModes ~= true or not self:try_get("chooseModeAfterTargeting", false)
        or self.targetType ~= "target" then
        return false
    end
    return self:GetNumTargets(casterToken, symbols) == 1
end

--Shown when no mode of a target-first ability can be used on a creature and
--none of the failing modes has its own Unavailable Text.
local g_noModeAvailableText = "No option can be used on this creature."

--Shown instead when every mode failed its caster condition: the problem is the
--caster, so a reason about the creature would be misleading.
local g_noModeForCasterText = "You can't use any option of this ability right now."

--- Why no mode of a target-first ability can be used on targetToken, or nil if
--- at least one can. Joins the Unavailable Text of every mode whose Target
--- Filter failed; modes the caster can't use add nothing. If every mode failed
--- on the caster, says so instead of blaming the creature.
--- @param casterToken nil|CharacterToken nil skips the caster check
--- @param targetToken CharacterToken
--- @return nil|string
function ActivatedAbility:TargetFirstUnavailableReason(casterToken, targetToken)
    local reasons = {}
    local anyFailedOnTarget = false
    for modeIndex, mode in ipairs(self:try_get("modeList", {})) do
        local available, failedOn = self:ModeAvailableForTarget(casterToken, targetToken, modeIndex)
        if available then
            return nil
        end
        if failedOn == "target" then
            anyFailedOnTarget = true
            if (mode.targetUnavailableText or "") ~= "" then
                reasons[#reasons + 1] = mode.targetUnavailableText
            end
        end
    end
    if #reasons == 0 then
        return cond(anyFailedOnTarget, g_noModeAvailableText, g_noModeForCasterText)
    end
    return table.concat(reasons, " ")
end

--- GoblinScript help for a mode's Target Filter field. Both ability editors
--- use it so their help text stays the same.
--- @param domains nil|table
--- @return table
function ActivatedAbility.ModeTargetFilterDocs(domains)
    return {
        domains = domains,
        help = "GoblinScript checked against the chosen target. If it is false, this mode shows its Unavailable Text instead of a button. Leave blank to always offer the mode.",
        output = "boolean",
        examples = {
            {
                script = "Target.Recoveries Available to Spend > 0",
                text = "Offered only if the target has a Recovery to spend.",
            },
        },
        subject = creature.helpSymbols,
        subjectDescription = "The creature using the ability.",
        symbols = {
            subject = {
                name = "Subject",
                type = "creature",
                desc = "The creature using the ability.",
            },
            target = {
                name = "Target",
                type = "creature",
                desc = "The creature chosen as the target.",
            },
        },
    }
end


--- Returns the number of action resources this ability costs (evaluates GoblinScript if needed).
--- @param caster nil|creature
--- @param symbols nil|table
--- @return number
function ActivatedAbility:GetNumberOfActionsCost(caster, symbols)
	local actionNumber = self.actionNumber
	if type(actionNumber) == "number" then
		return actionNumber
	end

	if caster ~= nil then
		local result = ExecuteGoblinScript(self.actionNumber, caster:LookupSymbol(symbols or {mode = 1}), 1)
		return result
	else
		local numericActions = tonumber(actionNumber)
		if numericActions ~= nil then
			return numericActions
		end
	end

	return 1
end

--- @return number
function ActivatedAbility:DefaultCharges()
	if self.channeledResource ~= "none" then
		return 0
	else
		return 1
	end
end

--- @param caster creature
--- @param symbols nil|table
--- @return number
function ActivatedAbility:MaxChannel(caster, symbols)
	local maxChannel = self:try_get("maxChannel", "")
	if trim(maxChannel) == "" then
		return 999
	end

	return ExecuteGoblinScript(maxChannel, caster:LookupSymbol(symbols or {mode = 1}), 999)
end

function ActivatedAbility:CommitToPaying(casterToken, options)
    options.pay = true
	self:FireUseAbility(casterToken, options)
end

--Begin recording destructive map edits (heightmap/terrain changes) made by this
--ability into a persistent, revertible record. Behaviors that modify the map call
--this around their edits; edits from multiple behaviors of the same cast merge
--into one record via the cast's castid. Nil-guarded so the codex still loads on
--engine builds that predate the recording API.
--- @param ability ActivatedAbility
--- @param casterToken nil|CharacterToken
--- @param options table
--- @param loc nil|Loc|{x: number, y: number} A representative location for jump-to.
function ActivatedAbility.BeginMapModificationRecording(ability, casterToken, options, loc)
    if rawget(_G, "game") == nil or game.BeginRecordingMapModification == nil then
        return
    end

    local key = nil
    if options ~= nil and options.symbols ~= nil then
        key = options.symbols.castid
    end

    local casterid = nil
    local casterName = nil
    if casterToken ~= nil and casterToken.valid then
        casterid = casterToken.charid
        casterName = creature.GetTokenDescription(casterToken)
    end

    local locArg = nil
    if loc ~= nil then
        locArg = { x = loc.x, y = loc.y }
    end

    game.BeginRecordingMapModification{
        key = key,
        name = ability.name,
        casterid = casterid,
        casterName = casterName,
        floorid = game.currentFloorId,
        loc = locArg,
    }
end

--Ends the active map modification recording. Safe to call when no recording is
--active, so FinishCast calls it defensively.
function ActivatedAbility.EndMapModificationRecording()
    if rawget(_G, "game") == nil or game.EndRecordingMapModification == nil then
        return
    end

    game.EndRecordingMapModification()
end

function ActivatedAbility:FireUseAbility(casterToken, options)
	--The caster can be deleted/despawned during a long-running cast coroutine (roll
	--dialogs, forced movement, AI yields), in which case the token reference survives
	--but .valid is false and .properties is nil. Everything below dispatches events to
	--or mutates the caster's properties, so there's nothing valid to do -- bail out the
	--same way FinishCast's own caster dispatch is guarded below (see ~line 2237).
	if casterToken == nil or not casterToken.valid or casterToken.properties == nil then return end
	if (not options.firedUseAbility) and self:CountsAsRegularAbilityCast() then
		options.firedUseAbility = true

		local persistence = self:Persistence()
		if persistence ~= nil and persistence.enabled and dmhub.initiativeQueue ~= nil and (not dmhub.initiativeQueue.hidden) then
			local q = dmhub.initiativeQueue
			---@cast q -nil
			
			local targets = {}
			for _,target in ipairs(options.targets or {}) do
				if target.token ~= nil then
					targets[#targets+1] = target.token.charid
				end
			end

			--A cast run through ExecuteInvoke (every Monster AI cast, so AI heroes too)
			--has ability.invoker set to the caster. Stored as is, the caster's
			--persistentAbilities would hold the caster itself and every save of the
			--caster fails with "max depth exceeded". The recast sets invoker again.
			local storedAbility = self
			local invoker = self:try_get("invoker")
			if invoker ~= nil then
				self.invoker = nil
				storedAbility = DeepCopy(self)
				self.invoker = invoker
			end

			local newEntry = Persistence.new{
				guid = dmhub.GenerateGuid(),
				combatid = q.guid,
				abilityName = self.name,
				ability = storedAbility,
				targets = targets,
				cost = persistence.cost or 1,
				round = q.round,
				turn = q.turn,
			}

			casterToken:ModifyProperties{
				description = "Persistent Ability",
				undoable = false,

				execute = function()
					local persistenceEntries = casterToken.properties:get_or_add("persistentAbilities", {})
					for i=#persistenceEntries,1,-1 do
						if persistenceEntries[i].combatid ~= q.guid then
							table.remove(persistenceEntries, i)
						end
					end

					persistenceEntries[#persistenceEntries+1] = newEntry
				end,
			}
		end

		--Remember the ability for "used this round" rules (Flashback). Skipped when
		--it is already recorded, so repeat uses don't upload anything.
		if casterToken.properties:AbilitiesUsedThisRound()[self.name] == nil
			and dmhub.initiativeQueue ~= nil and not dmhub.initiativeQueue.hidden then
			casterToken:ModifyProperties{
				description = "Use Ability",
				undoable = false,
				execute = function()
					casterToken.properties:RecordAbilityUsedThisRound(self)
				end,
			}
		end

        local partOfAnother, outerAbility = self:GetAbilityEventNesting(casterToken, options)
        casterToken.properties:DispatchEvent("useability", {usedability = self, cast = options.symbols and options.symbols.cast, partofanotherability = partOfAnother, outerability = outerAbility})

        for _,target in ipairs(options.targets or {}) do
            if target.token ~= nil then
                --attacker/hasattacker mirror the losehitpoints payload so a
                --reaction to "a creature targets me with an ability" can reach
                --the creature that used it (targetType = "attacker", or an
                --Attacker.X condition). Without these the only symbols are the
                --ability and its target, so the user of the ability was
                --unreachable and reactions like "the target makes a strike
                --against me, knock them prone" could not be expressed.
                casterToken.properties:DispatchEvent("targetwithability", {usedability = self, cast = options.symbols and options.symbols.cast, target = target.token.properties, attacker = casterToken.properties, hasattacker = true})
            end
        end
	end
end

--- One open cast in a caster's stack of "acting from" casts (see Cast).
--- @class ActingFromEntry
--- @field tokenid string|nil the creature whose space the caster acts from; nil for a cast that acts from its own square
--- @field previous ActingFromEntry|nil the cast that was open underneath this one
--- @field finished boolean set by the cast's finish handler
--- @field options table the cast's options

--Creatures using an ability "as if in another creature's space" right now: caster charid ->
--the newest open cast. A cast that opens while another is still open (a trigger mid-roll)
--goes on top; when it ends, the one underneath applies again.
--- @type table<string, ActingFromEntry>
local g_actingFrom = {}

--- True once the cast that made this entry is over, even if its finish handlers never
--- ran (one before them threw, or the cast was abandoned while stuck on a prompt).
--- @param entry ActingFromEntry
--- @return boolean
local function ActingFromOver(entry)
	local options = entry.options
	return entry.finished or options.executedFinish == true or (options.abort == true and options.stopProcessing == true)
end

--- A creature's newest acting-from cast that is still open, or nil. Casts that
--- are over but whose finish handler never removed them are dropped on the way.
--- @param charid string
--- @return ActingFromEntry|nil
local function LiveActingFrom(charid)
	local entry = g_actingFrom[charid]
	while entry ~= nil and ActingFromOver(entry) do
		entry = entry.previous
	end
	g_actingFrom[charid] = entry
	return entry
end

--- The token whose space a creature acts from while one of its abilities
--- stamped with actingFromTokenId resolves (content that lets a hero use an
--- ability as if in its companion's space). Flanking reads it; triggers that
--- measure to the ability's user read the stamp on the event's ability instead.
--- While a newer cast of the creature's own is open on top (a trigger mid-roll),
--- it is nil: that cast acts from the creature's own square.
--- Only the client running the cast knows it: flanking worked out on another
--- client (a Director's reaction, say) uses the hero's own square.
--- @param charid string
--- @return nil|CharacterToken
function ActivatedAbility.ActingFromToken(charid)
	local entry = LiveActingFrom(charid)
	if entry == nil or entry.tokenid == nil then
		return nil
	end
	return dmhub.GetTokenById(entry.tokenid)
end

--- Every creature acting from another's space right now, as one string
--- ("caster>standin" pairs, sorted; "" when none). It changes exactly when
--- ActingFromToken's answer changes for some creature, so the creature cache
--- uses it as part of every key (registered in MCDMCreature.lua).
--- @return string
function ActivatedAbility.ActingFromSignature()
	if next(g_actingFrom) == nil then
		return ""
	end
	local parts = {}
	--LiveActingFrom may replace or clear the entry being visited; pairs allows that (only adding keys is not).
	for charid,_ in pairs(g_actingFrom) do
		local entry = LiveActingFrom(charid)
		if entry ~= nil and entry.tokenid ~= nil then
			parts[#parts+1] = charid .. ">" .. entry.tokenid
		end
	end
	table.sort(parts)
	return table.concat(parts, ",")
end

--- @type table<string, CharacterToken>
local g_noActingFrom = {}

--- Every creature acting from another's space right now: caster charid -> the token
--- whose space it acts from. Empty when none, which is almost always.
--- @return table<string, CharacterToken>
function ActivatedAbility.ActingFromAll()
	--Read on every flanking check; nobody is acting from elsewhere almost always.
	--The shared empty table is read-only: callers only iterate or index it.
	if next(g_actingFrom) == nil then
		return g_noActingFrom
	end
	local result = {}
	--ActingFromToken drops casts that are over, which removes keys during the loop; Lua allows removing (not adding) keys inside pairs.
	for charid,_ in pairs(g_actingFrom) do
		local standIn = ActivatedAbility.ActingFromToken(charid)
		if standIn ~= nil then
			result[charid] = standIn
		end
	end
	return result
end

--- The creature operating an object for this cast, when this ability is an
--- object's ability being used by someone else (a Field Ballista fired by an
--- adjacent hero). The object stays the caster -- range, rolls and usage limits
--- are its own -- but the operator spends the action. Stamped as operatorTokenId
--- on the temporary clone the action bar hands out while operating.
--- @return nil|CharacterToken
function ActivatedAbility:GetOperatorToken()
	local operatorid = self:try_get("operatorTokenId")
	if operatorid == nil then
		return nil
	end

	local tok = dmhub.GetTokenById(operatorid)
	if tok == nil or not tok.valid or tok.properties == nil then
		return nil
	end

	return tok
end

--returns a { canAfford = bool, moveCost (optional) = number, cannotMove (optional) = true, details = list, consumables (optional) = { itemid -> quantity }, outOfAmmo (optional) = true }, each item in the list representing a cost that needs to be paid.
--an item in the details list is the form { cost = string resourceid, quantity = (optional) number, canAfford = bool, paymentOptions = {{resourceid = string, quantity = number}}, expendedOptions = {{resourceid = string, quantity = number}}, refreshType (optional) = string resource refresh frequency, description = optional string describing resource available/max, maxCharges (optional) = int, availableCharges (optional) = int, payerTokenId (optional) = charid of a token other than the caster that pays this entry, abilityResourceCost (optional) = true on the ability's own resource and channeled lines, which a modifier that replaces the cost swaps for re-priced ones }
--the cost gives the listed resource id cost, but paymentOptions is a list of resources the token has which it could use, in preferred order.
--expendedOptions is a list of resources the token has expended which could normally be used to pay.
--- @return table
function ActivatedAbility:GetCost(casterToken, options)
	options = options or {}

	options.charges = options.charges or self:DefaultCharges()

	if self.usesSpellSlots then
		--Spell.GetCost infers its self as Spell but reads only ActivatedAbility members.
		return Spell.GetCost(self --[[@as Spell]], casterToken, options)
	end

	local creature = casterToken.properties
	if creature == nil then
		return { canAfford = false, details = {}}
	end
	local resourcesTable = dmhub.GetTable("characterResources")
	local resourcesAvailable = creature:GetResources()

	local result = { canAfford = true, details = {} }
	
	if self:has_key("moveCost") then
		local moveCost = math.floor(creature:CurrentMovementSpeed()*self.moveCost)
		result.moveCost = moveCost or nil

		local currentMoveSpeed = creature:CurrentMovementSpeed()
		if creature:DistanceMovedThisTurnInFeet() + moveCost > currentMoveSpeed or currentMoveSpeed <= 0 then
			result.canAfford = false
			result.cannotMove = true
		end
	end

	if self:has_key("consumables") then
		result.consumables = self.consumables
	elseif self:has_key("attackOverride") and self.attackOverride:has_key("consumeAmmo") then
		result.consumables = self.attackOverride.consumeAmmo
	end

	if self:has_key("attackOverride") and self.attackOverride:try_get("outOfAmmo") then
		result.outOfAmmo = true
		result.canAfford = false
	end

	--An action count of 0 lists the ability under its action type but spends nothing
	--(the free second strike of Double Strike sits in the Main Action drawer).
	local actionResource = self:ActionResource()
	if actionResource ~= nil and actionResource ~= "none" and resourcesTable[actionResource] ~= nil and self:GetNumberOfActionsCost(creature, { mode = options.mode or 1 }) > 0 then
		--An operated object's action (main action, maneuver...) comes out of the
		--operator's action economy, not the object's.
		local payerToken = self:GetOperatorToken()
		local payer = creature
		local payerResources = resourcesAvailable
		if payerToken ~= nil then
			payer = payerToken.properties
			payerResources = payer:GetResources()
		end

		local max = payerResources[actionResource] or 0
		local usage = payer:GetResourceUsage(actionResource, resourcesTable[actionResource].usageLimit)
		local available = max - usage

		local numberOfActions = self:GetNumberOfActionsCost(payer, { mode = (options or {}).mode or 1 })

		local canAfford = available >= numberOfActions
		result.canAfford = result.canAfford and canAfford

		result.details[#result.details+1] = {
			cost = actionResource,
			quantity = numberOfActions,
			canAfford = result.canAfford,
			paymentOptions = cond(result.canAfford, {{resourceid = actionResource, quantity = numberOfActions}}, {}),
			expendedOptions = cond(result.canAfford, {}, {{resourceid = actionResource, quantity = numberOfActions}}),
			payerTokenId = payerToken and payerToken.charid or nil,
		}
	end

	local usageLimitOptions = self:GetUsageLimitOptions()
	if usageLimitOptions.resourceRefreshType ~= 'none' then
		local usage = creature:GetResourceUsage(usageLimitOptions.resourceid, usageLimitOptions.resourceRefreshType)
		local maxCharges = ExecuteGoblinScript(usageLimitOptions.charges, creature:LookupSymbol(), 0)
		local hasResources = usage < maxCharges
		local availableCharges = math.max(0, maxCharges - usage)
		result.details[#result.details+1] = {
			cost = usageLimitOptions.resourceid,
			canAfford = hasResources,
			maxCharges = maxCharges,
			quantity = options.charges,
			availableCharges = availableCharges,
			description = string.format("%d/%d", availableCharges, maxCharges),
			refreshType = usageLimitOptions.resourceRefreshType,
			paymentOptions = cond(hasResources, {{resourceid = usageLimitOptions.resourceid, quantity = options.charges}}, {}),
			expendedOptions = cond(not hasResources, {{resourceid = usageLimitOptions.resourceid, quantity = options.charges}}, {}),
		}

		result.canAfford = result.canAfford and hasResources
	end

	if self.channeledResource ~= "none" and options.charges > 0 then
		local resourceInfo = resourcesTable[self.channeledResource]
		if resourceInfo ~= nil then
			local max = resourcesAvailable[self.channeledResource] or 0
			local usage = creature:GetResourceUsage(self.channeledResource, resourceInfo.usageLimit)
			local available = (max - usage) + resourceInfo:AllowResourceBelowZero(casterToken.properties)
            if self.resourceCost == self.channeledResource then
				local mode = options.mode or 1
                local resourceNum = ExecuteGoblinScript(self.resourceNumber, casterToken.properties:LookupSymbol{mode = mode}, 0, "Determine resource number for " .. self.name)
                available = available - resourceNum
            end
            local resourceCost = self.channelIncrement*options.charges
			local canAfford = available >= resourceCost
			result.details[#result.details+1] = {
				cost = self.channeledResource,
				quantity = resourceCost,
				canAfford = canAfford,
				paymentOptions = cond(canAfford, {{resourceid = self.channeledResource, quantity = resourceCost}}, {}),
				expendedOptions = cond(not canAfford, {{resourceid = self.channeledResource, quantity = resourceCost}}, {}),
				--the ability's own cost (see abilityResourceCost above GetCost).
				abilityResourceCost = true,
			}
		end
	end

	if self.resourceCost ~= 'none' then
		local resourceDetails = nil

		--look for any resources of this type in the level progression and spend the first one we find.
		--the common case is for the progression to just be one resource.
		--Remap heroic resource to the creature's actual resource (e.g. malice for
		--monsters). Goes through GetHeroicOrMaliceId rather than the raw resourceid
		--field so summons that share their summoner's heroic resource keep the
		--heroic cost instead of being remapped to Malice.
		local effectiveResourceCost = self.resourceCost
		if effectiveResourceCost == CharacterResource.heroicResourceId then
			effectiveResourceCost = creature:GetHeroicOrMaliceId()
		end
		local resourceLevels = CharacterResource.GetLevelProgression(effectiveResourceCost)

		local mode = options.mode or 1
		local resourceNum = ExecuteGoblinScript(self.resourceNumber, casterToken.properties:LookupSymbol{mode = mode}, 0, "Determine resource number for " .. self.name)

		if resourceNum == 0 then
			-- zero cost, no payment needed
		elseif #resourceLevels > 1 and effectiveResourceCost == CharacterResource.heroicResourceId then
			-- Heroic/epic split: spend base resource first, supplement with epic for the remainder.
			local paymentOptions = {}
			local remaining = resourceNum
			for _, levelResourceId in ipairs(resourceLevels) do
				local resourceInfo = resourcesTable[levelResourceId]
				if resourceInfo ~= nil then
					local max
					if resourceInfo.usageLimit == "global" then
						max = CharacterResource.GetGlobalResource(levelResourceId)
					else
						max = resourcesAvailable[levelResourceId] or 0
					end
					local usage = creature:GetResourceUsage(levelResourceId, resourceInfo.usageLimit)
					local available = (max - usage) + resourceInfo:AllowResourceBelowZero(casterToken.properties)
					local use = math.min(available, remaining)
					if use > 0 then
						paymentOptions[#paymentOptions+1] = {resourceid = levelResourceId, quantity = use}
						remaining = remaining - use
					end
					if remaining <= 0 then
						break
					end
				end
			end
			local canAfford = remaining <= 0
			resourceDetails = {
				cost = effectiveResourceCost,
				quantity = resourceNum,
				canAfford = canAfford,
				paymentOptions = cond(canAfford, paymentOptions, {}),
				expendedOptions = cond(not canAfford, {{resourceid = effectiveResourceCost, quantity = resourceNum}}, {}),
			}
		else
			for levelNum,resourceCost in ipairs(resourceLevels) do
				local resourceInfo = resourcesTable[resourceCost]
				if resourceInfo ~= nil then
					local max
					if resourceInfo.usageLimit == "global" then
						max = CharacterResource.GetGlobalResource(resourceCost)
					else
						max = resourcesAvailable[resourceCost] or 0
					end
					local usage = creature:GetResourceUsage(resourceCost, resourceInfo.usageLimit)
					local available = (max - usage) + resourceInfo:AllowResourceBelowZero(casterToken.properties)
					local canAfford = available >= resourceNum

					--note that we set resourceDetails to the first found, but prefer to
					--set to the highest resource we have, and being affordable we short-circuit immediately.
					if resourceDetails == nil or max > 0 or canAfford then
						resourceDetails = {
							cost = effectiveResourceCost,
							quantity = resourceNum,
							canAfford = canAfford,
							paymentOptions = cond(canAfford, {{resourceid = resourceCost, quantity = resourceNum}}, {}),
							expendedOptions = cond(not canAfford, {{resourceid = resourceCost, quantity = resourceNum}}, {}),
						}

						if canAfford then
							break
						end
					end
				end
			end
		end

		if resourceDetails ~= nil then
			--the ability's own cost (see abilityResourceCost above GetCost). Lines added after
			--GetCost, such as an improvement's cost, can pay the same resource, so the resource id
			--alone cannot pick this one out.
			resourceDetails.abilityResourceCost = true
			result.canAfford = result.canAfford and resourceDetails.canAfford
			result.details[#result.details+1] = resourceDetails
		end
	end

	return result
end

function ActivatedAbility:CanAfford(casterToken, options)
    if casterToken == nil then
        return false
    end
	return self:GetCost(casterToken, options).canAfford
end

--The cost options for paying a cast: its chosen mode and charges. Payment sites that
--build fresh options pass `mode` themselves; the rest carry the cast's symbols. Without
--the mode, a cost written per mode ("2 when Mode >= 2 else 0") was priced as mode 1, so
--casts with no costOverride (Monster AI, invoked abilities) never paid it.
--- @param options nil|table
--- @return table
function ActivatedAbility.PaymentCostOptions(options)
    options = options or {}
    local symbols = options.symbols
    local mode = options.mode
    if mode == nil and type(symbols) == "table" then
        mode = rawget(symbols, "mode")
    end
    return { mode = tonumber(mode) or 1, charges = options.charges }
end

function ActivatedAbility.ExpectedResourceConsumptionFromCurrentCast()
    local info = ActivatedAbility.CurrentCastInfo()
    if info == nil or info.options == nil then
        return nil
    end

    if info.options.alreadyPaid then
        return nil
    end

    local result = {}
    local cost = info.options.costOverride or info.ability:GetCost(info.casterToken, ActivatedAbility.PaymentCostOptions(info.options))
	for i,entry in ipairs(cost.details) do
		for _,payment in ipairs(entry.paymentOptions) do
            result[payment.resourceid] = (result[payment.resourceid] or 0) + (payment.quantity or 1)
        end
    end

    return result
end

function ActivatedAbility:WillBecomeStrained(casterToken, options)
    local totalCost = 0
	local cost = options.costOverride or self:GetCost(casterToken, ActivatedAbility.PaymentCostOptions(options))
	for i,entry in ipairs(cost.details) do
		for _,payment in ipairs(entry.paymentOptions) do
            if payment.resourceid == CharacterResource.heroicResourceId then
                totalCost = totalCost + (payment.quantity or 1)
            end
        end
    end

    return totalCost > casterToken.properties:GetHeroicOrMaliceResources()
end

function ActivatedAbility:ConsumeResources(casterToken, options)
    local tokens = {casterToken}
    if options.symbols and options.symbols.targetPairs then
        --if this is a minion ability all the minions in the squad use their resource.
        for _,pair in ipairs(options.symbols.targetPairs) do
            local charid = pair.a
            local alreadyAdded = false
            for _,tok in ipairs(tokens) do
                if tok.charid == charid then
                    --this is the caster token, so we don't add it again.
                    alreadyAdded = true
                    break
                end
            end

            if not alreadyAdded then
                local newTok = dmhub.GetTokenById(charid)
                if newTok ~= nil and newTok.valid then
                    tokens[#tokens+1] = newTok
                end
            end
        end
    end

    --Entries paid by a token other than the one being charged (the operator of
    --an object, see GetOperatorToken). Charged after the loop, on that token.
    local otherPayments = {}

    for tokenIndex,tok in ipairs(tokens) do
        tok:ModifyProperties{
            description = "Consume Action Resources",

            execute = function()
                local cost = options.costOverride or self:GetCost(tok, ActivatedAbility.PaymentCostOptions(options))

                local resourceTable = dmhub.GetTable("characterResources")

                if cost.moveCost then
                    tok.properties:SpendMovementInFeet(cost.moveCost)
                end

                --freeAction: the ability was taken as a free action (e.g. a free triggered
                --action), so its action resource is not spent; other costs still are.
                local skipResource = cond(options.freeAction, self:ActionResource(), nil)
                for i,entry in ipairs(cost.details) do
                    for _,payment in ipairs(entry.paymentOptions) do
                        local resourceid = payment.resourceid
                        local refreshType = entry.refreshType
                        if refreshType == nil then
                            local resourceInfo = resourceTable[resourceid]
                            if resourceInfo ~= nil then
                                refreshType = resourceInfo.usageLimit
                            end
                        end

                        if refreshType ~= nil and resourceid ~= skipResource then
                            local payerid = entry.payerTokenId
                            if payerid ~= nil and payerid ~= tok.charid then
                                --Only the caster's pass records it, so the payer is charged once.
                                if tokenIndex == 1 then
                                    otherPayments[#otherPayments+1] = { tokenid = payerid, resourceid = resourceid, refreshType = refreshType, quantity = payment.quantity or 1 }
                                end
                            else
                                tok.properties:ConsumeResource(resourceid, refreshType, payment.quantity or 1, self.name)
                            end
                        end
                    end
                end

                if cost.consumables and not options.meleeAttack then
                    local itemTable = dmhub.GetTable(equipment.tableName)
                    for k,quantity in pairs(cost.consumables) do
                        local itemInfo = itemTable[k]

                        if itemInfo ~= nil and itemInfo:HasCharges() and itemInfo:RemainingCharges() > quantity then
                            itemInfo:ConsumeCharges(quantity)
                            dmhub.SetAndUploadTableItem(equipment.tableName, itemInfo)
                        else
                            tok.properties:GiveItem(k,-quantity)
                            if itemInfo ~= nil and EquipmentCategory.IsConsumable(itemInfo) then
                                tok.properties:QueueLoseItemAnimation(k)
                            end
                        end
                    end
                end
            end
        }
    end

    for _,payment in ipairs(otherPayments) do
        local payerTok = dmhub.GetTokenById(payment.tokenid)
        if payerTok ~= nil and payerTok.valid and payerTok.properties ~= nil then
            payerTok:ModifyProperties{
                description = "Consume Action Resources",
                execute = function()
                    payerTok.properties:ConsumeResource(payment.resourceid, payment.refreshType, payment.quantity, self.name)
                end,
            }
        end
    end
end

function ActivatedAbility:CastInstantPortion(casterToken, targets, options)

    --strained abilities cannot cast instantly, must be in co-routine.
    if self:IsStrain() then
        return true
    end

	local haveNonInstant = false
	for i,behavior in ipairs(self.behaviors) do
		if behavior.instant then
            --I don't think we should filter this just because we're already in a coroutine?
			--if (not options.alreadyInCoroutine) and (not behavior:IsFiltered(self, casterToken, options)) then
			if behavior.hasCast and (not behavior:IsFiltered(self, casterToken, options)) then
				behavior:Cast(self, casterToken, behavior:ApplyToTargets(self, casterToken, targets, options), options)
			end
		else
			haveNonInstant = true
		end
	end

	return haveNonInstant
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMActivatedAbility.lua:2915
function ActivatedAbility:SynthesizeAbilities(creature)
	
	if #self.behaviors > 0 then
		return self.behaviors[1]:SynthesizeAbilities(self, creature)
	end

	return nil
end
--]==]

function ActivatedAbilityBehavior:SynthesizeAbilities(ability, creature)
	return nil
end

function ActivatedAbilityCastSpellBehavior:SynthesizeAbilities(ability, creature)

	local typeInfo = CharacterModifier.TypeInfo[self.modifier.behavior]
	local filterFunction = typeInfo.willModifyAbility
	local modifierFunction = typeInfo.modifyAbility

	local spells = self.spells

	local spellsTable = dmhub.GetTable(Spell.tableName)
	local result = {}

	for spellid,_ in pairs(spells) do
		local spellInfo = spellsTable[spellid]
		if spellInfo ~= nil and filterFunction(self.modifier, creature, spellInfo) then
			local synth = DeepCopy(spellInfo)
			synth._tmp_temporaryClone = true

			--we copy some casting time and resource usage aspects of the synthesizer into the synthesized
			--ability. Note that we must take care to make sure that it's still a valid instance of
			--the target type.
			synth.actionResourceId = ability:try_get("actionResourceId")
			synth.actionNumber = ability.actionNumber
			synth.castingTime = ability.castingTime
			synth.castingTimeDuration = ability:try_get("castingTimeDuration")
			synth.resourceCost = ability.resourceCost
			synth.resourceNumber = ability.resourceNumber
			synth.usesSpellSlots = ability.usesSpellSlots

			local consumables = synth:try_get("consumables")
			if ability:has_key("consumables") then
				consumables = consumables or {}
				for k,v in pairs(ability.consumables) do
					consumables[k] = v
				end
			end
			synth.consumables = consumables
			if ability:has_key("level") then
				synth.level = ability.level
			end
			synth = modifierFunction(self.modifier, creature, synth)

			result[#result+1] = synth
		end
	end

	table.sort(result, function(a,b) return a.name < b.name end)

	return result

end

local function DestroyLineOfSight(options)
	if options.markLineOfSight ~= nil then
        if type(options.markLineOfSight) == "table" then
            for _,mark in pairs(options.markLineOfSight) do
                mark:DestroyLineOfSight()
            end
        else
		    options.markLineOfSight:DestroyLineOfSight()
        end
	end

    options.markLineOfSight = nil
end

--Removes a cast's red targeting arrows. options.markLineOfSight can be one
--marker or a table of them, and destroying twice is safe. Other files should
--call this instead of destroying markers by hand.
ActivatedAbility.DestroyLineOfSight = DestroyLineOfSight

function ActivatedAbility:RecordAbilityUsage(casterToken, options)
    if not casterToken.valid then return end
    local params = {
        type = "use_ability",
        userid = dmhub.userid,
        gameid = dmhub.gameid,
        ability = self.name,
        mapid = game.currentMapId,
        loc = casterToken.loc.str,
        usercount = CountLoggedInUsers(),
    }


    if options.symbols.cast ~= nil then
        local cast = options.symbols.cast
        if cast.tier > 0 then
            params.tier = cast.tier
        end

        if cast.damagedealt > 0 then
            params.damage = cast.damagedealt
        end

        if cast.spacesMoved > 0 then
            params.spacesMoved = cast.spacesMoved
        end

        if cast.healing > 0 then
            params.totalHealing = cast.healing
        end

        local targetCount = 0
        for _,target in ipairs(cast:try_get("targets", {})) do
            if target.token ~= nil then
                targetCount = targetCount + 1
            end
        end
        if targetCount > 0 then
            params.targetCount = targetCount
        end

        if cast.heroicresourcesgained > 0 then
            params.surgesGained = cast.heroicresourcesgained
        end
    end

    --director attribution: a Director's casts, plus director-run creatures
    --cast on a player host (the Monster AI's monsters) -- but a player
    --host's own hero casts count as player casts.
    if dmhub.isDM or (IsDMOrPlayerHost() and not casterToken.playerControlled) then
        params.director = true
    end

    --Whether this user has the "New Experimental UI" (icon rails) turned on.
    --Recorded on every event, including false, so an absent field means an
    --older client rather than a user who has the setting off.
    params.newUI = dmhub.GetSettingValue("iconrail") == true

    if casterToken.properties:IsHero() then
        local classInfo = casterToken.properties:GetClass()
        if classInfo ~= nil then
            params.class = classInfo.name
        end

        local ancestryName = casterToken.properties:RaceOrMonsterType()
        params.ancestry = ancestryName

        local subclasses = casterToken.properties:GetSubclasses()
        for i, entry in ipairs(subclasses) do
            if params.subclass then
                params.subclass = params.subclass .. "/" .. entry.name
            else
                params.subclass = entry.name
            end
        end

        local heroLevel = casterToken.properties:Level()
        if heroLevel > 0 then
            params.heroLevel = heroLevel
        end

    elseif casterToken.properties:IsMonster() then
        params.monster = casterToken.properties:try_get("monster_type")
    end

    local q = dmhub.initiativeQueue
    if q ~= nil and not q.hidden then
        params.roundNumber = q.round
        params.turnInRound = q.turn
    end

    if game.currentMap ~= nil then
        params.mapName = game.currentMap.description
    end

    --Extra fields a game system's behaviors put on the cast, e.g. the power
    --roll's edges and banes (Draw Steel's MCDMAbilityRollBehavior).
    for k,v in pairs(options.usageAnalytics or {}) do
        params[k] = v
    end

    if dmhub.GetSettingValue("telemetry_enabled") ~= false then
        analytics.Event(params)
    end
end

function ActivatedAbility:FinishCast(casterToken, options)
    if options.executedFinish then
        return
    end
    options.executedFinish = true

    --defensive: make sure an errored map-modifying behavior can never leave a
    --map modification recording active past the end of its cast.
    ActivatedAbility.EndMapModificationRecording()

    DestroyLineOfSight(options)

	if options ~= nil then
		for i,handler in ipairs(options.OnFinishCastHandlers or {}) do
			handler(self, casterToken, options)
		end

        if options.chatMessage ~= nil then
            if options.atexit then
                options.chatMessage.status = "error"
            elseif options.abort then
                options.chatMessage.status = "aborted"
            else
                options.chatMessage.status = "complete"
                self:RecordAbilityUsage(casterToken, options)
            end

            chat.UpdateCustom(options.chatMessageKey, options.chatMessage)
        end
	end

	GameSystem.NotifyPlayObservers("finished", self, casterToken, options)

	if self:has_key("OnFinishCast") then
		self.OnFinishCast(self, options)
	end

	GameSystem.OnEndCastActivatedAbility(casterToken, self, options)

	--Two kinds of cast that never paid don't count as used, so they must not set off
	--"when you use an ability" triggers such as Bleeding: one cancelled before paying, and
	--one that found no targets. A cast that paid and then stopped still counts.
	local cancelledUnpaid = options ~= nil and options.abort and not options.pay
	if self:CountsAsRegularAbilityCast() and not cancelledUnpaid and casterToken ~= nil and casterToken.valid and casterToken.properties ~= nil then
		if ActivatedAbility.FoundNoTargetsUnpaid(options) then
			--Nothing happened and nothing was spent, which looks like a lost click: say why.
			casterToken:ModifyProperties{
				description = "No eligible targets",
				undoable = false,
				execute = function()
					casterToken.properties:FloatLabel("No eligible targets", "#ff0000")
				end,
			}
		else
			local partOfAnother, outerAbility = self:GetAbilityEventNesting(casterToken, options)
			casterToken.properties:DispatchEvent("finishability", {usedability = self, cast = options.symbols and options.symbols.cast, partofanotherability = partOfAnother, outerability = outerAbility})
		end
	end
end

--- True for a cast that found nobody to act on and spent nothing: it began with no
--- targets, or its power roll was skipped because none were left. Such a cast doesn't
--- count as using the ability, so Bleeding and "use an ability" triggers don't fire.
--- alreadyPaid as well as pay: a Replenish step (such as spending Malice or Ferocity)
--- charges the cost when the cast ends without setting pay.
--- @param options nil|table The cast's options.
--- @return boolean
function ActivatedAbility.FoundNoTargetsUnpaid(options)
	return options ~= nil and options.noTargets == true and not (options.pay or options.alreadyPaid)
end


--carefully count if we are currently casting an ability.
local g_currentCastingDepth = 0
local g_closeCurrentCastingDepthMeta = {
	__close = function()
		g_currentCastingDepth = g_currentCastingDepth - 1
	print("RemoteInvoke: exit depth = ", g_currentCastingDepth)
	end
}

local function CountCastingDepth()
	g_currentCastingDepth = g_currentCastingDepth + 1
	local result = {}
	setmetatable(result, g_closeCurrentCastingDepthMeta)
	return result
end

ActivatedAbility.IsCasting = function()
	return g_currentCastingDepth > 0
end

ActivatedAbility.recordTargets = false

--- @class CastActivatedAbilityChatMessage: GameType
--- @field new fun(o?: table): CastActivatedAbilityChatMessage
--- @field ability ActivatedAbility
--- @field casterid string Charid of the casting token.
--- @field targetids string[] Charids of the targeted tokens.
--- @field castid string Id of this cast (options.symbols.castid).
CastActivatedAbilityChatMessage = RegisterGameType("CastActivatedAbilityChatMessage")

CastActivatedAbilityChatMessage.status = "complete"

function CastActivatedAbilityChatMessage.Render(self, message)
    local m_status = self.status

    local token = self:GetCasterToken()
    local ability = self:GetAbility()

    if token == nil or (not token.valid) or ability == nil then
        return gui.Panel{
            width = 0, height = 0,
        }
    end

    --Builds the little target portraits. A function so that targets added mid-cast (e.g. by
    --Chain Reaction) can be shown when the message refreshes.
    local function BuildTargetTokenPanels(message)
        local targetTokenPanels = {}
        for _,tok in ipairs(message:GetTargetTokens()) do
            targetTokenPanels[#targetTokenPanels+1] = gui.CreateTokenImage(tok, {
                width = 28,
                height = 28,
                valign = "center",
                halign = "left",

                interactable = true,
                hover = function(element)
                    local text = string.format("<b>%s</b>", tok.name)
                    local messages = self:try_get("tokenMessages", {})
                    local messageLog = messages[tok.charid] or {}
                    if messageLog ~= nil then
                        for _,msg in ipairs(messageLog) do
                            text = text .. "\n" .. msg
                        end
                    end
                    gui.Tooltip(text)(element)
                end
            })
        end
        return targetTokenPanels
    end

    local targetTokenPanels = BuildTargetTokenPanels(self)
    --how many target ids the portraits were built from; refreshMessage rebuilds when it grows.
    local m_targetIdCount = #self.targetids

    local m_statusCount = 0
    local statusLabel = gui.Label{
        classes = {"action-log-subtext", "sizeXxs", "fgMuted"},
        text = "",

        think = function(element)
            m_statusCount = m_statusCount + 1
            if m_statusCount > 3 then
                m_statusCount = 0
            end
            element:FireEvent("updateMessage")
        end,

        updateMessage = function(element)
            if m_status == "executing" then
                local text = "Executing"
                for i=1,m_statusCount do
                    text = text .. "."
                end
                element.text = text
            elseif m_status == "aborted" then
                element.text = "Aborted"
            elseif m_status == "error" then
                element.text = "Error"
            else
                element.text = ""
            end
        end,
    }

    statusLabel:FireEvent("updateMessage")

    local abilityTypeText = ""
    if ability.AbilityTypeDescription ~= nil then
        abilityTypeText = ability:AbilityTypeDescription()
    end

    local abilityLabel = gui.Label{
        classes = {"action-log-detail", "sizeXs", "fg"},
        text = ability.name,
        hover = function(element)
            local tok = self:GetCasterToken()
            if tok == nil then
                return
            end
            local dock = element:FindParentWithClass("dock")
            if dock == nil then
                return
            end
            element.tooltipParent = dock
            element.tooltip = CreateAbilityTooltip(ability, {halign = dock.data.TooltipAlignment(), token = tok, width = 540})
        end,
    }

    local typeLabel = nil
    if abilityTypeText ~= "" then
        typeLabel = gui.Label{
            classes = {"action-log-subtext", "sizeXxs", "fgMuted"},
            text = abilityTypeText,
        }
    end

    local targetsPanel = nil
    if #targetTokenPanels > 0 then
        targetsPanel = gui.Panel{
            floating = true,
            width = "auto",
            height = "auto",
            halign = "right",
            valign = "top",
            flow = "horizontal",
            wrap = true,
            maxWidth = 90,
            rmargin = 6,
            tmargin = 2,
            children = targetTokenPanels,
        }
    end

    --Build the content list densely: typeLabel and targetsPanel may be nil, and a
    --nil hole in the array makes CreateActionLogCard's ipairs stop early, leaving
    --statusLabel (and targetsPanel) created but never attached to a parent -- the
    --engine leak sweep then destroys them and reports the leak.
    ---@type Panel[]
    local cardContent = {abilityLabel}
    if typeLabel ~= nil then
        cardContent[#cardContent+1] = typeLabel
    end
    cardContent[#cardContent+1] = statusLabel
    if targetsPanel ~= nil then
        cardContent[#cardContent+1] = targetsPanel
    end

    local card = CreateActionLogCard{
        token = token,
        content = cardContent,
    }

    local resultPanel = gui.Panel{
        classes = {"chat-message-panel"},

        data = {
            castid = self:try_get("castid"),
        },

        flow = "vertical",
        width = "100%",
        height = "auto",

        refreshMessage = function(element, message)
            self = message.properties
            m_status = message.properties.status
            --Targets can be added while the ability is casting; redraw the portraits.
            if targetsPanel ~= nil and targetsPanel.valid and #self.targetids ~= m_targetIdCount then
                m_targetIdCount = #self.targetids
                targetsPanel.children = BuildTargetTokenPanels(self)
            end
            --statusLabel may have been recycled/destroyed out from under this closure
            --during teardown (its panel reads as nil once recycled), while the parent
            --resultPanel that fires refreshMessage is still alive. Setting .thinkTime on
            --a dead panel NREs in the C# setter, so guard on validity (same pattern the
            --action log uses for stored message-panel refs).
            if statusLabel.valid then
                if m_status == "executing" then
                    statusLabel.thinkTime = 0.25
                else
                    statusLabel.thinkTime = nil
                end
                statusLabel:FireEvent("updateMessage")
            end
        end,

        card,
    }

    return resultPanel
end

--- @return ActivatedAbility
function CastActivatedAbilityChatMessage:GetAbility()
    return self.ability
end

--- @return CharacterToken|nil
function CastActivatedAbilityChatMessage:GetCasterToken()
    return dmhub.GetCharacterById(self.casterid)
end

--- @return CharacterToken[]
function CastActivatedAbilityChatMessage:GetTargetTokens()
    local result = {}
    for i,tokenid in ipairs(self.targetids) do
        result[#result+1] = dmhub.GetCharacterById(tokenid)
    end
    return result
end

function CastActivatedAbilityChatMessage:RecordTokenMessage(targetToken, message)
    local messages = self:get_or_add("tokenMessages", {})
    local messageLog = messages[targetToken.charid] or {}
    messages[targetToken.charid] = messageLog
    messageLog[#messageLog+1] = message
end

function ActivatedAbility.RecordTokenMessage(targetToken, options, message)
    if options.chatMessage == nil then
        return
    end

    options.chatMessage:RecordTokenMessage(targetToken, message)
    chat.UpdateCustom(options.chatMessageKey, options.chatMessage)
end

local g_castStartHandlers = {}

--- Registers fn(ability, casterToken, options, targets) to run synchronously at the start of
--- every ActivatedAbility:Cast, before any cost is paid or the cast's coroutine starts. It
--- must not yield or change targets. Turn Rewind uses it to checkpoint the board before an
--- ability and to record the cast so it can be cast again.
--- Handlers run in ascending priority (default 0), then registration order; a handler
--- that changes the board should use a positive priority so checkpoints run first.
--- @param fn fun(ability: ActivatedAbility, casterToken: CharacterToken, options: table|nil, targets: AbilityTarget[])
--- @param priority? number
function ActivatedAbility.RegisterCastStartHandler(fn, priority)
	local entry = {fn = fn, priority = priority or 0, order = #g_castStartHandlers + 1}
	g_castStartHandlers[#g_castStartHandlers+1] = entry
	table.sort(g_castStartHandlers, function(a, b)
		if a.priority ~= b.priority then
			return a.priority < b.priority
		end
		return a.order < b.order
	end)
end

--- Finishes a cast that is refused before it starts, as an aborted cast. Its caller may
--- be waiting on it: a triggered ability's finish handlers complete the Monster AI's
--- reaction wait and release event waits. Does nothing if the cast already finished.
--- @param ability ActivatedAbility
--- @param casterToken nil|CharacterToken
--- @param options nil|table
function ActivatedAbility.FinishRefusedCast(ability, casterToken, options)
	if options == nil or options.executedFinish then
		return
	end
	options.executedFinish = true
	options.abort = true
	for _,handler in ipairs(options.OnFinishCastHandlers or {}) do
		handler(ability, casterToken, options)
	end
end

--casterToken: a token representing the caster.
--targets: a list of { loc = (loc object), token = (optional)token }
--- @param casterToken CharacterToken
--- @param targets AbilityTarget[]
--- @param options table
function ActivatedAbility:Cast(casterToken, targets, options)
	--While the Director has the game frozen, players cannot act. Refuse here,
	--before the chat message and before any resources are spent -- this is the
	--central funnel every ability activation path goes through. Real hosting
	--check: the Monster AI's casts on a player host must never be refused.
	if dmhub.frozen and not IsDMOrPlayerHost() then
		print("Cast:: refused; the game is frozen")
		--The cast never starts, but its caller may be waiting on it: a triggered
		--ability's finish handlers complete the Monster AI's reaction wait and
		--release event waits (237AHPF5 hung on Judgment). Run them as an abort.
		ActivatedAbility.FinishRefusedCast(self, casterToken, options)
		return
	end

	--a broken handler must never stop the cast itself.
	for _,handler in ipairs(g_castStartHandlers) do
		local ok, err = pcall(handler.fn, self, casterToken, options, targets)
		if not ok then
			print("Cast:: cast start handler failed:", err)
		end
	end

	options = options or {}
	options.symbols = options.symbols or {}
    options.symbols.castid = dmhub.GenerateGuid()

    local targetTokenIds = {}
    for i,target in ipairs(targets) do
        if target.token ~= nil then
            targetTokenIds[#targetTokenIds+1] = target.token.charid
        end
    end

    --options.dismiss is set only for a dismissed triggered ability: it runs
    --its On Dismiss behaviors silently, with no "executing" chat message.
    if options.chatMessage == nil and (not options.dismiss) and self:ShowChatMessageOnCast() then
        local abilityClone = table.shallow_copy(self)
        setmetatable(abilityClone, getmetatable(self))
        abilityClone.invoker = nil
        local message = CastActivatedAbilityChatMessage.new{
            castid = options.symbols.castid,
            status = "executing",
            ability = abilityClone,
            casterid = casterToken.charid,
            targetids = targetTokenIds,
        }

        options.chatMessageKey = chat.SendCustom(message)

        options.chatMessage = message
    end


	options.alreadyInCoroutine = dmhub.inCoroutine
	options.symbols.ability = self
    options.symbols.caster = options.symbols.caster or casterToken.properties
    --charges the player selected live on options.charges (set during GetCost/cost
    --payment), but tier rules text and invoked sub-abilities read the {Charges}
    --GoblinScript symbol from options.symbols. Copy it across so {Charges} resolves.
    options.symbols.charges = options.symbols.charges or options.charges or self:DefaultCharges()

    --footprint of the caster at the start of the cast, before any behavior has
    --moved them. Used by summon behaviors that anchor placement on the caster's
    --former space (e.g. "minions appear in the space the caster leaves behind").
    if options.casterStartLocs == nil then
        options.casterStartLocs = casterToken:LocsOccupyingWhenAt(casterToken.loc)
    end

	if self.targetType == 'self' and #targets == 0 then
		targets[#targets+1] = { loc = casterToken.loc, token = casterToken }
	end

	if self.recordTargets then
		self.recordedTargets = targets
	end

	if options.symbols.cast == nil then
		--keep any original cast, meaning this is an invoked ability.
		options.symbols.cast = ActivatedAbilityCast.new{
			ability = self,
			targets = targets,
            mode = options.symbols.mode or 1,
            --LuaShape (or nil for non-area abilities). Stashed so GoblinScript
            --formulas can call Cast.WithinArea(creature) to test whether a
            --creature (e.g. Caster.Companion) is inside the cast's area shape.
            --`_tmp_` prefix marks it transient -- LuaShape is userdata and won't
            --survive cross-network serialization (DeepCopy for runOnController
            --invokes, database writes, etc.), so we strip it from any
            --serialized form and let WithinArea silently return false on the
            --receiving side.
            _tmp_targetArea = options.targetArea,
            --How far a negated push, pull or slide would have moved its target.
            --Only set for the follow-up of a trigger that negates forced movement.
            negatedForcedMovement = options.symbols.negatedforcedmovement,
            negatedForcedMovementType = options.symbols.negatedforcedmovementtype,
		}
	end

	GameSystem.NotifyPlayObservers("began", self, casterToken, targets, options)

	if self:has_key("OnBeginCast") then
		--Pass options so OnBeginCast wrappers can install OnFinishCastHandlers that
		--survive engine serialization stripping function fields off the ability mid-cast.
		self.OnBeginCast(self, options)
	end

	if self:has_key("castingLevel") and type(self.castingLevel) == "number" and self.castingLevel >= self:try_get("level", 1) then
		options.symbols.upcast = self.castingLevel - self:try_get("level", 1)
	end

    --Used as if in another creature's space: flanking counts that space until the cast finishes.
    --Parts it invokes (actingFromInherited) share that space; any other cast by this caster while
    --it is open (a trigger mid-roll) acts from the caster's own square.
    local clearActingFrom = nil
    local casterId = casterToken.charid
    local actingFromId = self:try_get("actingFromTokenId")
    local inherited = self:try_get("actingFromInherited", false)
    local stamped = actingFromId ~= nil and actingFromId ~= casterId and not inherited
    if stamped or (g_actingFrom[casterId] ~= nil and not inherited) then
        --tokenid nil: this cast acts from the caster's own square while an older one stays open.
        ---@type ActingFromEntry
        local entry = {tokenid = stamped and actingFromId or nil, previous = g_actingFrom[casterId], finished = false, options = options}
        clearActingFrom = function()
            entry.finished = true
            if g_actingFrom[casterId] == entry then
                g_actingFrom[casterId] = entry.previous
            end
        end
        g_actingFrom[casterId] = entry
    end
    if clearActingFrom ~= nil then
        options.OnFinishCastHandlers = options.OnFinishCastHandlers or {}
        options.OnFinishCastHandlers[#options.OnFinishCastHandlers+1] = clearActingFrom
    end

	local continueCasting = nil
	casterToken:ModifyProperties{
		description = "Cast Spell",
		execute = function()

			if self:RequiresConcentration() then
				local concentration = casterToken.properties:BeginConcentration(self.name)
				concentration.duration = self:GetDurationInRounds()
			end

			if #self.behaviors == 0 then
				--consume resources because no behaviors generally means they have their own behavior and just want to record resource usage.
				self:ConsumeResources(casterToken, {
					costOverride = options.costOverride,
					mode = options.symbols and options.symbols.mode,
				})
				continueCasting = function()
					self:FinishCast(casterToken, options)
				end
				return
			end

			--Nobody to act on. Unless a behavior pays anyway (an aura placed on the
			--empty area), FinishCast treats the cast as not used.
			if #targets == 0 then
				options.noTargets = true
			end

			local haveNonInstant = self:CastInstantPortion(casterToken, targets, options)

			if haveNonInstant == false then
				if options.pay and not options.alreadyPaid then
					self:ConsumeResources(casterToken, {
						costOverride = options.costOverride,
						mode = options.symbols and options.symbols.mode,
					})
					options.alreadyPaid = true
				end
				continueCasting = function()
					self:FinishCast(casterToken, options)
				end
				return
			end

			if options.alreadyInCoroutine and dmhub.canSafelyYield then
				continueCasting = function()
					ActivatedAbility.CastCoroutine(self, casterToken, targets, options)
				end
			else
				continueCasting = function()
					dmhub.Coroutine(ActivatedAbility.CastCoroutine, self, casterToken, targets, options)
				end
			end
		end
	}

	if continueCasting ~= nil then
		continueCasting()
	elseif clearActingFrom ~= nil then
		--The instant part errored (ModifyProperties logs it and returns), so
		--FinishCast will not run to clear it.
		clearActingFrom()
	end
end

--- @param options nil|{modeResolved: nil|boolean}
--- @return boolean Returns true if this ability requires some kind of player prompt when cast. It can't auto-target if invoked. Used with augmented abilities etc.
function ActivatedAbility:RequiresPromptWhenCast(options)
    -- Multi-mode abilities need a prompt unless the caller already chose one.
    if self.multipleModes and self:has_key("modeList")
        and not (options ~= nil and options.modeResolved) then
        return true
    end

    for _,behavior in ipairs(self.behaviors) do
        if behavior.mono then
            return true
        end
    end

    return false
end

--- Returns a human-readable description of the action taken when targeting (e.g. "Shift", "Push").
--- @param symbols table
--- @return nil|string
--when targeting with this ability, describe what action will take place.
function ActivatedAbility:DescribeTargetText(symbols)

    if (self.targetType == "emptyspace" or self.targetType == "anyspace") and self.targeting == "straightline" then
        local movementType = symbols.forcedmovement or self:try_get("forcedMovement", "slide")
        return Utils.DropdownIdToText(movementType, ActivatedAbility.ForcedMovementTypes)
    end

    for _,behavior in ipairs(self.behaviors) do
        if behavior.typeName == "ActivatedAbilityRelocateCreatureBehavior" then
            ---@cast behavior ActivatedAbilityRelocateCreatureBehavior
            if behavior.movementType == "move" then
                return "Movement"
            end
            return string.upper_first(behavior.movementType)
        end
    end

end

ActivatedAbilityBehavior.hasCast = true
--- Returns true if this ability can be cast directly without synthesizing sub-abilities.
--- @return boolean
function ActivatedAbility:IsDirectlyCastable()
    --if this is directly castable -- i.e. doesn't synthesize abilities etc.
    for _,behavior in ipairs(self.behaviors) do
        if not behavior.hasCast then
            return false
        end
    end

    return true
end

ActivatedAbility.coroutineStorage = {}

--Cast coroutines this file started for a cast (coroutine -> true). Only these are ever
--force-closed: a cast run inline (a trigger fired inside some other coroutine) shares
--that coroutine, and closing it would kill its host.
local g_castOwnedCoroutines = setmetatable({}, {__mode = "k"})

--Roll requests each cast coroutine sent to other clients (coroutine -> actionid list),
--withdrawn if the cast is cancelled so nobody is left with a prompt for it.
local g_castActionRequests = setmetatable({}, {__mode = "k"})

--How long a cancelled cast gets to unwind on its own before it is force-closed.
local FORCE_CLOSE_CANCELLED_CAST_SECONDS = 8

--- Records a roll request the running cast sent (dmhub.SendActionRequest), so it is
--- withdrawn from whoever was asked to roll if the cast is cancelled (a checkpoint
--- restore). Safe to call outside a cast, where it does nothing.
--- @param actionid string|nil
function ActivatedAbility.TrackCastActionRequest(actionid)
    local co = coroutine.running()
    if co == nil or actionid == nil or ActivatedAbility.coroutineStorage[co] == nil then
        return
    end
    local list = g_castActionRequests[co]
    if list == nil then
        list = {}
        g_castActionRequests[co] = list
    end
    list[#list+1] = actionid
end

--Withdraws the roll requests of every cast still resolving. The rolling client closes
--its prompt when the request disappears, and the cast's own wait for the results ends
--with no result (AwaitRequestedActionCoroutine and friends treat a missing request as
--cancelled).
local function WithdrawCastActionRequests()
    for co,ids in pairs(g_castActionRequests) do
        if coroutine.status(co) ~= "dead" then
            for _,actionid in ipairs(ids) do
                if dmhub.GetPlayerActionRequest(actionid) ~= nil then
                    print("CASTCANCEL:: withdrawing roll request", actionid)
                    dmhub.CancelActionRequest(actionid)
                end
            end
        end
        g_castActionRequests[co] = nil
    end
end

--- Closes the coroutine of every cancelled (options.abort) cast still parked in a wait,
--- for casts that never noticed the cancel -- e.g. one waiting on a prompt nothing will
--- answer. Closing runs its <close> variables, and the coroutine scheduler then runs
--- its atexit (FinishCast) as for any cast that ends. Only coroutines started for a
--- cast are closed. Returns how many were closed.
--- @return integer
function ActivatedAbility.ForceCloseCancelledCasts()
    local closed = 0
    for co,_ in pairs(g_castOwnedCoroutines) do
        local info = ActivatedAbility.coroutineStorage[co]
        if info ~= nil and info.options ~= nil and info.options.abort and coroutine.status(co) == "suspended" then
            local ok, err = coroutine.close(co)
            printf("CASTCANCEL:: force-closed cancelled cast %s (caster=%s)%s",
                tostring(info.ability ~= nil and info.ability.name or "?"),
                tostring(info.casterToken ~= nil and info.casterToken.valid and info.casterToken.name or "?"),
                ok and "" or (": " .. tostring(err)))
            closed = closed + 1
        end
    end
    return closed
end

function ActivatedAbility.GetActiveCastSnapshot()
    local result = {}
    for co,_ in pairs(ActivatedAbility.coroutineStorage) do
        result[co] = true
    end

    return result
end

function ActivatedAbility.HasCoroutinesNotInSnapshot(snapshot)
    for co,info in pairs(ActivatedAbility.coroutineStorage) do
        --A creature removal parked until every other cast ends (waitsForAllCasts, set in
        --AbilityRemoveCreature) is waiting on the caller, so the caller must not wait on
        --it back. That deadlock held a hero's queued Gravitic Disruption slides behind a
        --dying Umbral Stalker's Monster Death, which waited on those same slides (3DPN6VF2).
        if coroutine.status(co) ~= "dead" and (snapshot == nil or snapshot[co] == nil) and not info.waitsForAllCasts then
            return true
        end
    end
    return false
end

--Actions deferred until the ability casts currently resolving on this client
--have finished. Used to hold back remote invokes generated mid-cast (e.g. a
--triggered reaction activated from the roll dialog that grants the target a
--teleport) so the remote player is not prompted to move a token that the
--in-progress cast is still resolving a forced move against: riders resolve
--"after the triggering effect resolves".
--Each entry: { casts = {co -> true}, fn = function, time = enqueue time }.
local g_deferredCastCompleteActions = {}
local g_deferredCastSweepScheduled = false
local g_lastDeferredStallLog = 0

--A cast coroutine parked on a prompt that never resolves stays "suspended"
--forever: it is only removed from coroutineStorage by its atexit, which never
--runs. Without a deadline the deferred action behind it waits for the rest of
--the session, and -- worse -- every LATER trigger re-snapshots the same zombie,
--so one stranded invoke silently disables all automated triggered abilities on
--the client (no start-of-combat heroic resources, no summon prompts, no
--"survive at 1 Stamina" traits; the cost is charged before the deferral, so the
--player is billed for each one). Once an entry has been blocked this long we
--give up on its blockers. Releasing early can let a deferred prompt land while
--a real cast is still resolving -- the exact thing the deferral exists to
--prevent -- so the deadline is deliberately generous rather than tight: a
--slightly out-of-order prompt beats losing every trigger for the session.
--The clock is idle time, not age: a long cast the player is still working
--through (Explosive Parade moving each minion) must not be abandoned.
local DEFERRED_CAST_ABANDON_SECONDS = 30

--Last time a sweep saw a prompt or roll dialog open. The player is busy with a
--cast then, so the watchdog counts it as activity.
local g_lastPlayerResolvingCast = 0

--- Records that the running cast just moved forward, so the deferred-action
--- watchdog knows it is not stuck. Safe to call outside a cast.
function ActivatedAbility.MarkCastProgress()
    local info = ActivatedAbility.CurrentCastInfo()
    if info ~= nil then
        info.lastProgress = dmhub.Time()
    end
end

--A prompt or roll dialog on screen means a cast is waiting on the player, not stuck.
local function PlayerIsResolvingCast()
    if gamehud == nil then
        return false
    end
    --rawget: the lobby hud never sets rollDialog or actionBarPanel, and a plain read
    --of an unset field on a game-typed instance raises (8V3PQM46: a cast's atexit
    --flush ran after Leave Game and errored here).
    local rollDialog = rawget(gamehud, "rollDialog")
    if rollDialog ~= nil and rollDialog.valid and rollDialog.data.IsShown() then
        return true
    end
    local actionBarPanel = rawget(gamehud, "actionBarPanel")
    if actionBarPanel ~= nil and actionBarPanel.valid then
        local data = actionBarPanel.data
        if data.IsCastingSpell() then
            return true
        end
        --A target chooser mid-cast (Lightfall's ally teleport, JY7WM9BQ).
        if data.IsPrompting ~= nil and data.IsPrompting() then
            return true
        end
    end
    --Ability rolls show in the Timeline's embedded dialog, not gamehud.rollDialog
    --(R79SNQ4Y). Only a SHOWN dialog counts: AnyRollDialogShown also reports a
    --not-yet-shown roll owned by a live cast, which is exactly a stranded cast.
    if CharacterPanel ~= nil and CharacterPanel.FindEmbeddedRollDialog ~= nil then
        local embedded = CharacterPanel.FindEmbeddedRollDialog()
        if embedded ~= nil and embedded.valid and embedded.data ~= nil and embedded.data.IsShown ~= nil and embedded.data.IsShown() then
            return true
        end
        if CharacterPanel.StandaloneRollShown ~= nil and CharacterPanel.StandaloneRollShown() then
            return true
        end
    end
    return false
end

local function ScheduleDeferredCastSweep()
    --backstop in case a cast coroutine dies without its atexit running.
    if g_deferredCastSweepScheduled then
        return
    end
    g_deferredCastSweepScheduled = true
    dmhub.Schedule(2, function()
        g_deferredCastSweepScheduled = false
        if mod.unloaded then
            return
        end
        ActivatedAbility.FlushCastCompleteActions()
        if #g_deferredCastCompleteActions > 0 then
            ScheduleDeferredCastSweep()
        end
    end)
end

--A cast parked with this activity is only waiting for the triggers of a
--creature it is about to remove (Hero Death waiting on Recovery on Death). It
--resolves nothing, so deferred actions must not wait for it: they are the very
--triggers it waits on, and holding them back let the removal win (2W8RV9CP).
local AWAITING_TRIGGERS_ACTIVITY = "awaitingtriggers"
ActivatedAbility.AWAITING_TRIGGERS_ACTIVITY = AWAITING_TRIGGERS_ACTIVITY

--True if this cast is by the token or targets it.
local function CastInvolvesToken(info, token)
    if info.casterToken ~= nil and info.casterToken.valid and info.casterToken.charid == token.charid then
        return true
    end
    for _,target in ipairs(info.targets or {}) do
        if target.token ~= nil and target.token.valid and target.token.charid == token.charid then
            return true
        end
    end
    return false
end

--Runs fn once every ability cast that was active when this was called has
--finished, including the calling cast if invoked from inside one. Runs fn
--immediately when no casts are active.
--opts.casterid names the creature fn will cast for, so HasDeferredCastFor can
--report that the creature still has work queued.
--opts.involving waits only for the calling cast and casts by or targeting
--that creature, not for unrelated ones.
--- @param fn function
--- @param opts nil|{casterid: string|nil, involving: CharacterToken|nil}
function ActivatedAbility.RunWhenCastsComplete(fn, opts)
    local involving = opts ~= nil and opts.involving or nil
    local running = involving ~= nil and coroutine.running() or nil
    local casts = {}
    for co,info in pairs(ActivatedAbility.coroutineStorage) do
        if coroutine.status(co) ~= "dead" and info.activity ~= AWAITING_TRIGGERS_ACTIVITY
            and (involving == nil or co == running or CastInvolvesToken(info, involving)) then
            casts[co] = true
        end
    end

    if next(casts) == nil then
        fn()
        return
    end

    g_deferredCastCompleteActions[#g_deferredCastCompleteActions+1] = {
        casts = casts,
        fn = fn,
        time = dmhub.Time(),
        casterid = opts ~= nil and opts.casterid or nil,
    }

    ScheduleDeferredCastSweep()
end

--- Runs FlushCastCompleteActions on the next frame, outside any coroutine. Call
--- this from inside a cast: flushing there would run each released trigger
--- inline in the calling cast's coroutine (dmhub.CoroutineSynchronous runs
--- synchronously when already in one) instead of in a coroutine of its own.
function ActivatedAbility.FlushCastCompleteActionsSoon()
    dmhub.Schedule(0.01, function()
        if mod.unloaded then
            return
        end
        ActivatedAbility.FlushCastCompleteActions()
    end)
end

--- True while an action deferred by RunWhenCastsComplete on behalf of this
--- creature (an accepted trigger whose cast has not started yet) is still queued.
--- ignoreCo skips actions that are themselves waiting for that coroutine, so a
--- cast can wait on the creature's queued triggers without waiting on itself.
--- @param token CharacterToken
--- @param ignoreCo? thread
--- @return boolean
function ActivatedAbility.HasDeferredCastFor(token, ignoreCo)
    for _,entry in ipairs(g_deferredCastCompleteActions) do
        if entry.casterid ~= nil and entry.casterid == token.charid
            and (ignoreCo == nil or not entry.casts[ignoreCo]) then
            return true
        end
    end
    return false
end

function ActivatedAbility.FlushCastCompleteActions()
    --Abandon casts that have blocked a deferred action past the deadline. The
    --eviction from coroutineStorage is the load-bearing part: dropping the
    --coroutine from just this entry's set would leave the zombie visible to
    --every future RunWhenCastsComplete snapshot, turning "triggers are dead"
    --into "every trigger is DEFERRED_CAST_ABANDON_SECONDS late, forever".
    --Evicting it also unblocks any other entry waiting on the same cast, stops
    --it inflating CountActiveCasts/TokenHasOtherActiveCasts, and is safe for
    --the readers of coroutineStorage: every CurrentCastInfo() caller is
    --nil-guarded. The abort flags mirror the restoreFromBackup teardown so the
    --cast unwinds through FinishCast at its next behavior boundary if it ever
    --does wake up.
    local abandonNow = dmhub.Time()
    if PlayerIsResolvingCast() then
        g_lastPlayerResolvingCast = abandonNow
    end
    for _,entry in ipairs(g_deferredCastCompleteActions) do
        if entry.time ~= nil and abandonNow - entry.time > DEFERRED_CAST_ABANDON_SECONDS then
            for co,_ in pairs(entry.casts) do
                local info = ActivatedAbility.coroutineStorage[co]
                --Only a cast with no sign of life for the whole window is stuck. Signs of life
                --are the trigger queuing, the cast advancing, or a prompt being open.
                local lastActivity = math.max(entry.time, info ~= nil and info.lastProgress or 0, g_lastPlayerResolvingCast)
                if info ~= nil and coroutine.status(co) ~= "dead" and info.activity ~= AWAITING_TRIGGERS_ACTIVITY and abandonNow - lastActivity > DEFERRED_CAST_ABANDON_SECONDS then
                    local age = "?"
                    if info.startTime ~= nil then
                        age = string.format("%d", math.floor(abandonNow - info.startTime))
                    end
                    printf("CASTSTALL:: abandoning stalled cast %s (caster=%s age=%ss idle=%ds) after it blocked a deferred action for %ds",
                        tostring(info.ability ~= nil and info.ability.name or "?"),
                        tostring(info.casterToken ~= nil and info.casterToken.valid and info.casterToken.name or "?"),
                        age, math.floor(abandonNow - lastActivity), math.floor(abandonNow - entry.time))
                    ActivatedAbility.coroutineStorage[co] = nil
                    if info.options ~= nil then
                        info.options.abort = true
                        info.options.stopProcessing = true
                    end
                end
            end
        end
    end

    local i = 1
    while i <= #g_deferredCastCompleteActions do
        local entry = g_deferredCastCompleteActions[i]
        local ready = true
        for co,_ in pairs(entry.casts) do
            local info = ActivatedAbility.coroutineStorage[co]
            --A cast that started waiting on triggers after this entry was queued
            --no longer blocks it (see AWAITING_TRIGGERS_ACTIVITY).
            if info ~= nil and coroutine.status(co) ~= "dead" and info.activity ~= AWAITING_TRIGGERS_ACTIVITY then
                ready = false
                break
            end
        end

        if ready then
            table.remove(g_deferredCastCompleteActions, i)
            local ok, err = pcall(entry.fn)
            if not ok then
                printf("RunWhenCastsComplete:: error in deferred action: %s", tostring(err))
            end
        else
            i = i + 1
        end
    end

    --Log-only staleness telemetry: when deferred actions have been blocked for
    --a long time, name the live casts blocking them so a "triggered abilities
    --stopped working" session shows its culprit in the bug-report log instead
    --of failing silently (a stranded invoke here starves EVERY deferred
    --trigger on the client for the rest of the session). No behavior change:
    --the queue still waits indefinitely. Throttled to one line per minute.
    if #g_deferredCastCompleteActions > 0 then
        local now = dmhub.Time()
        local oldest = nil
        for _,entry in ipairs(g_deferredCastCompleteActions) do
            if entry.time ~= nil and (oldest == nil or entry.time < oldest) then
                oldest = entry.time
            end
        end
        if oldest ~= nil and now - oldest > 60 and now - g_lastDeferredStallLog > 60 then
            g_lastDeferredStallLog = now
            local blockers = {}
            local list = {}
            for _,entry in ipairs(g_deferredCastCompleteActions) do
                for co,_ in pairs(entry.casts) do
                    local info = ActivatedAbility.coroutineStorage[co]
                    if info ~= nil and coroutine.status(co) ~= "dead" and blockers[co] == nil then
                        local age = "?"
                        if info.startTime ~= nil then
                            age = string.format("%d", math.floor(now - info.startTime))
                        end
                        local casterName = "?"
                        if info.casterToken ~= nil and info.casterToken.valid then
                            casterName = tostring(info.casterToken.name)
                        end
                        blockers[co] = true
                        list[#list+1] = string.format("%s (caster=%s age=%ss)",
                            tostring(info.ability ~= nil and info.ability.name or "?"), casterName, age)
                    end
                end
            end
            printf("CASTSTALL:: %d deferred action(s) blocked for %ds by %d live cast(s): %s",
                #g_deferredCastCompleteActions, math.floor(now - oldest), #list, table.concat(list, "; "))
        end
    end
end

function ActivatedAbility.CountActiveCasts()
    local count = 0
    for co,_ in pairs(ActivatedAbility.coroutineStorage) do
        if coroutine.status(co) ~= "dead" then
            count = count + 1
        end
    end

    return count
end

--- The movement type this behavior imparts on the ability ("move", "shift",
--- "jump", "teleport", ...), or nil if it isn't a movement behavior. Behaviors
--- that move the caster override this so targeting previews key off it.
--- @param symbols nil|table
--- @return nil|string
function ActivatedAbilityBehavior:BehaviorMovementType(symbols)
    return nil
end

--- Returns the movement type for movement behaviors ("move", "shift", etc.), or nil if none.
--- @param token CharacterToken
--- @param symbols nil|table
--- @return nil|string
function ActivatedAbility:GetMovementType(token, symbols)
    --No mode chosen yet means mode 1, the same as when the ability is cast.
    local mode = (symbols ~= nil and symbols.mode) or 1
    for _,behavior in ipairs(self.behaviors) do
        --Skip behaviors for another mode, e.g. the shift of a "move, or pay to shift instead" choice.
        if not behavior:SkippedInMode(self, mode) then
            local movementType = behavior:BehaviorMovementType(symbols)
            if movementType ~= nil then
                return movementType
            end
        end
    end

    return nil
end

--- The display name of what this behavior PLACES in the ability's targeted
--- square -- a summoned creature, a conjured object -- or nil when the behavior
--- places nothing. Square-targeted abilities preview as a movement by default
--- ("Movement: 3 squares"), which is wrong for an ability that moves nobody, so
--- behaviors that put something new on the map name it here and the targeting
--- prompt and hovered-square label speak about placement instead.
--- @param casterToken CharacterToken
--- @param symbols nil|table
--- @return nil|string
function ActivatedAbilityBehavior:BehaviorPlacementName(casterToken, symbols)
    return nil
end

--- The name of the creature/object this ability places in its targeted square,
--- or nil if it places nothing (or places something whose identity is not known
--- until the caster picks during the cast).
--- @param casterToken CharacterToken
--- @param symbols nil|table
--- @return nil|string
function ActivatedAbility:GetPlacementName(casterToken, symbols)
    for _,behavior in ipairs(self:try_get("behaviors", {})) do
        local name = behavior:BehaviorPlacementName(casterToken, symbols)
        if name ~= nil then
            return name
        end
    end

    return nil
end

--- Per-tier targeting rings drawn while this behavior's ability is being
--- targeted, or nil for ordinary single-ring targeting. Each entry:
--- {tier: integer, tiles: integer, height: integer, radius: number,
---  color: string, label: string}, ordered by ascending tiles.
--- @param ability ActivatedAbility
--- @param token CharacterToken
--- @param symbols nil|table
--- @return nil|table[]
function ActivatedAbilityBehavior:GetTargetingTierRadii(ability, token, symbols)
    return nil
end

--- Per-tier targeting rings for this ability ({tier, tiles, height, radius,
--- color, label}[]), or nil if no behavior provides them. The action bar draws
--- one colored ring per entry instead of the single white range ring.
--- @param token CharacterToken
--- @param symbols nil|table
--- @return nil|table[]
function ActivatedAbility:GetTargetingTierRadii(token, symbols)
    for _,behavior in ipairs(self.behaviors) do
        local radii = behavior:GetTargetingTierRadii(self, token, symbols)
        if radii ~= nil then
            return radii
        end
    end

    return nil
end

--- The record ActivatedAbility.coroutineStorage keeps for the running cast coroutine. startTime and
--- lastProgress are dmhub.Time() stamps; activity names what the cast is waiting on (e.g. "reaping"),
--- which CountActiveCasts can exclude. waitsForAllCasts marks a cast parked until every other cast
--- ends, which HasCoroutinesNotInSnapshot skips. Kept an inline type so callers' structural casts still match.
--- @return {ability: ActivatedAbility, casterToken: CharacterToken, targets: {token: CharacterToken}[], options: table, startTime?: number, lastProgress?: number, activity?: string, waitsForAllCasts?: boolean}|nil
function ActivatedAbility.CurrentCastInfo()
    local co = coroutine.running()
    if co ~= nil then
        return ActivatedAbility.coroutineStorage[co]
    end

    return nil
end

function ActivatedAbility.CountActiveCasts(excludeActivities)
    local count = 0
    for k,info in pairs(ActivatedAbility.coroutineStorage) do
        if coroutine.status(k) ~= "dead" and (excludeActivities == nil or info.activity == nil or excludeActivities[info.activity] == nil) then
            count = count + 1
        end
    end
    return count
end

function ActivatedAbility.TokenHasOtherActiveCasts(token)
    for k,info in pairs(ActivatedAbility.coroutineStorage) do
        if info.casterToken ~= nil and info.casterToken.valid and info.casterToken.charid == token.charid and k ~= coroutine.running() then
            return true
        end
    end

    return false
end

function ActivatedAbility.CastCoroutine(self, casterToken, targets, options)
	local castingDepthTracker <close> = CountCastingDepth()


    local co = coroutine.running()

    --A cast started in a coroutine of its own (not inline in a trigger's or another
    --cast's) may be force-closed if it is cancelled and never unwinds.
    if co ~= nil and ActivatedAbility.coroutineStorage[co] == nil and not options.alreadyInCoroutine then
        g_castOwnedCoroutines[co] = true
    end

    coroutine.atexit(function()
        if co ~= nil then
            ActivatedAbility.coroutineStorage[co] = nil
            g_castOwnedCoroutines[co] = nil
            g_castActionRequests[co] = nil
        end
        options.atexit = true
	    self:FinishCast(casterToken, options)

        --deliver any remote invokes that were held back until casts finished
        --resolving (see RunWhenCastsComplete).
        ActivatedAbility.FlushCastCompleteActions()
    end)

    if co ~= nil then
        ActivatedAbility.coroutineStorage[co] = {
            ability = self,
            casterToken = casterToken,
            targets = targets,
            options = options,
            --for the CASTSTALL staleness log in FlushCastCompleteActions.
            startTime = dmhub.Time(),
        }
    end

	options.symbols = options.symbols or {}

	options.symbols.numberoftargets = #targets

    local restoreTargets = nil

    if options.symbols.cast ~= nil then
        restoreTargets = options.symbols.cast.targets
        options.symbols.cast.targets = targets
    end


    if self:IsStrain() and self:WillBecomeStrained(casterToken, options) then
        local strainedAbility = DeepCopy(MCDMUtils.GetStandardAbility("Strained During Ability"))
        if strainedAbility == nil then
            return
        end

        for _,behavior in ipairs(strainedAbility.behaviors) do
            behavior._tmp_noCommit = true
            behavior:Cast(self, casterToken, {{ token = casterToken }}, options)
        end
    end

	--allow behaviors to modify the targets if needed.
	options.targets = targets

	for i,behavior in ipairs(self.behaviors) do
		ActivatedAbility.MarkCastProgress()
		print("CastCoroutine::", self.name, "behavior " .. i .. "/" .. #self.behaviors .. " type=" .. tostring(behavior.typeName) .. " instant=" .. tostring(behavior.instant) .. " filtered=" .. tostring(behavior:IsFiltered(self, casterToken, options)) .. " abort=" .. tostring(options.abort) .. " stopProcessing=" .. tostring(options.stopProcessing))
		if not behavior.instant and behavior.hasCast and (not behavior:IsFiltered(self, casterToken, options)) then
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                CharacterPanel.HighlightAbilitySection{
                    ability = self,
                    section = "main",
                }
            else
                CharacterPanel.HighlightAbilitySection{
                    ability = self,
                    section = "effects",
                }
            end

			behavior:Cast(self, casterToken, behavior:ApplyToTargets(self, casterToken, targets, options), options)
            if options.abort and (not options.pay) then
                break
            end
            if options.stopProcessing then
                break
            end
		end
	end

	print("CastCoroutine::", self.name, "end behaviors")

	-- Villain Action consumption: any ability marked with the `villainAction`
	-- field that runs to completion (not aborted) marks itself as used for
	-- the encounter and spends the per-round VA budget. This fires regardless
	-- of how the cast was invoked (Villain Action strip, action bar menu,
	-- /act command, AI), so the strip's state stays accurate.
	--
	-- Wrapped in pcall so a transient doc-transaction failure or any other
	-- runtime issue here can't take down the surrounding cast cleanup
	-- (which is what frees dmhub.blockTokenSelection, pops the caster
	-- stack, etc.).
	if not options.abort then
		local villainAction = self:try_get("villainAction")
		if villainAction ~= nil and villainAction ~= "" and casterToken ~= nil and casterToken.valid and VillainActionState ~= nil then
			local ok, err = pcall(function()
				VillainActionState.MarkUsed(casterToken.charid, villainAction)
				if CharacterResource.GetVillainActions() > 0 then
					CharacterResource.SetVillainActions(0, "Villain Action used")
				end
			end)
			if not ok then
				print("Villain Action consumption hook failed:", tostring(err))
			end
		end
	end

    if restoreTargets ~= nil then
        options.symbols.cast.targets = restoreTargets
    end

	if (options.pay or (options.payIfNotAborted and (not options.abort))) and not options.alreadyPaid then
		self:ConsumeResources(casterToken, options)
		options.alreadyPaid = true
	end

    if options.abort and (not options.pay) then
        if options.resourcesToRefundOnAbort ~= nil then
            casterToken:ModifyProperties{
                description = "Refund Resources",
                execute = function()
                    for key,value in pairs(options.resourcesToRefundOnAbort) do
                        local t = dmhub.GetTable(CharacterResource.tableName)
                        local resourceInfo = t[key]
                        if value > 0 then
                            casterToken.properties:ConsumeResource(key, resourceInfo.usageLimit, -value, "Cancel ability")
                        else
                            casterToken.properties:RefreshResource(key, resourceInfo.usageLimit, value, "Cancel ability")
                        end
                    end
                end,
            }
        end
    end

	if self.sequentialTargeting and options.symbols.targetnumber ~= nil and options.symbols.targetcount ~= nil and options.symbols.targetnumber < options.symbols.targetcount then
		options.symbols.targetnumber = options.symbols.targetnumber + 1

		if not self:CanDuplicateTargets() then
			options.symbols.forbiddentargets = options.symbols.forbiddentargets or {}
			for _,target in ipairs(targets) do
				if target.token ~= nil then
					options.symbols.forbiddentargets[target.token.charid] = true
				end
			end
		end
		
	print("CastCoroutine::", self.name, "end with invoke")
		gamehud.actionBarPanel:FireEventTree("invokeAbility", casterToken, self, options.symbols)
		return
	end

	if self.keywords["Strike"] and not options.abort then
		local castInfo = options.symbols.cast
		for _, target in ipairs(castInfo.targets or {}) do
			if target.token ~= nil then
				local targetToken = target.token
                if targetToken ~= nil and targetToken.valid then
                    local tier = castInfo.tier or 0
                    if castInfo:has_key("tokenToTier") and type(castInfo.tokenToTier) == "table" then
                        tier = castInfo.tokenToTier[targetToken.charid] or 0
                    end
                    -- For minion squad attacks, use the specific minion assigned to this target
                    local attackerProperties = casterToken.properties
                    if options.symbols.targetPairs ~= nil then
                        for _, pair in ipairs(options.symbols.targetPairs) do
                            if pair.b == targetToken.charid then
                                local attackerToken = dmhub.GetTokenById(pair.a)
                                if attackerToken ~= nil and attackerToken.valid then
                                    attackerProperties = attackerToken.properties
                                end
                                break
                            end
                        end
                    end

                    targetToken.properties:TriggerEvent("attacked", {
                        outcome = tier,
                        roll = castInfo:try_get("total", 0),
                        attacker = GenerateSymbols(attackerProperties),
                        --effects this strike applied stay on. Without this, a strike that
                        --gives "the next attack against the target has an edge" ended it at once.
                        keepOngoingEffects = castInfo:try_get("appliedOngoingEffects"),
                    })
                end
			end
		end
	end

	print("CastCoroutine::", self.name, "FinishCast()")
	self:FinishCast(casterToken, options)
end

ActivatedAbility.countsAsCast = true

--- Returns true if using this ability should be recorded as a regular ability cast.
--- @return boolean
--if this counts as casting an ability when used.
function ActivatedAbility:CountsAsRegularAbilityCast()
    return self.countsAsCast and self.categorization ~= "Hidden"
end

--- The ability this one is being used as part of, or nil when it stands alone: the
--- Charge or Riposte behind the free strike it makes, or the Opportunity Attack
--- trigger behind its free strike. Only the same creature's abilities count: an
--- ability invoked for a different creature (an ally's signature ability from the
--- Tactician's Strike Now) is that creature's own use, so it returns nil.
--- The use/finish events pass it as "Outer Ability", so a once-per-action rule
--- (Bleeding) can skip an inner ability only when the outer one already counted.
--- @param casterToken CharacterToken|nil
--- @param options nil|table The cast options (options.symbols.cast is the cast this ability joined).
--- @return ActivatedAbility|nil
function ActivatedAbility:GetOuterAbility(casterToken, options)
    if casterToken == nil then
        return nil
    end

    --Each cast runs on its own coroutine, so an outer ability by this same creature
    --that is still resolving shows up here as another live cast. If several are,
    --the one that started last is the closest enclosing ability.
    local outerCastBySameCreature = function()
        local closest = nil
        for co,info in pairs(ActivatedAbility.coroutineStorage) do
            if co ~= coroutine.running() and coroutine.status(co) ~= "dead"
                and not rawequal(info.ability, self)
                and info.casterToken ~= nil and info.casterToken.valid and info.casterToken.charid == casterToken.charid then
                if closest == nil or (info.startTime or 0) > (closest.startTime or 0) then
                    closest = info
                end
            end
        end
        return closest
    end

    --Invoked straight from an invoke behavior: the clone names who invoked it.
    --The Monster AI casts every ability with the monster named as its own invoker,
    --so that alone does not make this a nested cast: an outer cast must still be running.
    local invoker = self:try_get("invoker")
    if type(invoker) == "function" then
        invoker = invoker("self")
    end
    if invoker ~= nil and dmhub.LookupTokenId(invoker) == casterToken.charid then
        local outer = outerCastBySameCreature()
        return outer ~= nil and outer.ability or nil
    end

    --A prompt (Charge's "Choose Charging Attack", Riposte's free strike) casts a
    --different ability object that has no invoker. It still joins the outer cast
    --instead of starting its own, and the outer ability by this same creature is
    --still running while it resolves.
    local cast = options ~= nil and options.symbols ~= nil and options.symbols.cast or nil
    if cast == nil or cast:try_get("ability") == nil or rawequal(cast.ability, self) then
        return nil
    end
    --The joined cast can belong to another creature: a trigger set off by an enemy's
    --strike carries that strike's cast. So report this creature's own enclosing cast.
    local outer = outerCastBySameCreature()
    return outer ~= nil and outer.ability or nil
end

--- True when this ability is being used as part of another ability of the same
--- creature, such as the free strike inside a Charge (see GetOuterAbility).
--- @param casterToken CharacterToken|nil
--- @param options nil|table The cast options (options.symbols.cast is the cast this ability joined).
--- @return boolean
function ActivatedAbility:IsPartOfAnotherAbility(casterToken, options)
    return self:GetOuterAbility(casterToken, options) ~= nil
end

--- What the use/finish events pass as "Outer Ability" when there is no outer ability:
--- a blank ability with no keywords or characteristics that is neither a main nor a
--- triggered action. Formulas read its fields without checking for a missing ability
--- (GoblinScript evaluates both sides of "or", and reading a field of nil fails). It is
--- a real ability object, so it still arrives when the event is sent to another player.
--- @return ActivatedAbility
function ActivatedAbility.NoOuterAbility()
    return ActivatedAbility.new{ name = "", behaviors = {} }
end

--- The "Part Of Another Ability" and "Outer Ability" values for the events sent when this
--- ability is used: use, finish, and use a signature attack or area.
--- @param casterToken CharacterToken
--- @param options nil|table The cast options.
--- @return boolean partOfAnother
--- @return ActivatedAbility outerAbility NoOuterAbility() when it is not part of another ability.
function ActivatedAbility:GetAbilityEventNesting(casterToken, options)
    local outerAbility = self:GetOuterAbility(casterToken, options)
    return outerAbility ~= nil, outerAbility or ActivatedAbility.NoOuterAbility()
end

--- @return boolean
function ActivatedAbility:ShowChatMessageOnCast()
    return self.countsAsCast and self.categorization ~= "Hidden"
end

--Token id an action log card should credit as the actor: normally the caster, but a
--trigger that sits on a victim because someone else applied it (Thorn Cage damage,
--Pillar of Holy Fire) carries that applier in symbols.logsourceid.
function ActivatedAbility.GetLogActorId(casterToken, options)
	local symbols = options ~= nil and options.symbols or nil
	if type(symbols) == "table" then
		local sourceid = rawget(symbols, "logsourceid")
		if sourceid ~= nil and dmhub.GetCharacterById(sourceid) ~= nil then
			return sourceid
		end
	end
	return casterToken.charid
end

function ActivatedAbility.GetTokenIds(targets)
	local tokenids = {}
	for i,target in ipairs(targets) do
		if target.token ~= nil and target.token.properties ~= nil then
			tokenids[#tokenids+1] = target.token.charid
		end
	end

	return tokenids
end

function ActivatedAbility:RequireSavingThrowsCo(behavior, casterToken, tokenids, options)
	if options.have_dc then
		--we already ran saving throws for this cast.
		return options.dcaction
	end

	if #tokenids == 0 then
		return nil
	end

	local tokenInfo = {}
	for i,tokid in ipairs(tokenids) do
		tokenInfo[tokid] = {}
	end

	local dc_options = DeepCopy(options.dc_options) or {}

	dc_options.casterid = casterToken.id

	local conditionid = self:PrimaryConditionID()
	if conditionid ~= nil then
		dc_options.condition = conditionid
	end

	dc_options.magic = self.isSpell

	local checks = {}

	local attrids = options.id
	if type(attrids) == "string" then
		attrids = {attrids}
	end

	for _,attrid in ipairs(attrids) do
		checks[#checks+1] = RollCheck.new{
			type = options.rollType or "save",
			id = attrid,
			dc = self:SaveDC(casterToken, behavior, options.symbols),
			tableRef = options.tableRef,
			info = options.info,
			explanation = options.explanation or string.format("%s against %s's %s %s", GameSystem.SavingThrowRollName, casterToken.description, self.name, cond(self.isSpell, 'spell', 'ability')),
			consequences = self:AccumulateSavingThrowConsquences(behavior, casterToken, options.targets, options),
			roll = options.roll,
			text = options.text or creature.savingThrowInfo[attrid].description,
			silent = self.silent,
			options = dc_options,
		}
	end

	local actionid = dmhub.SendActionRequest(RollRequest.new{
		checks = checks,
		silent = self.silent,
		tokens = tokenInfo,
	})
	ActivatedAbility.TrackCastActionRequest(actionid)

	local dcresult = {}

	--A Monster AI caster accepts the rolls itself; otherwise a silent ability
	--waits quietly and the Director gets the summary dialog.
	print("AWAIT:: awaiting rolls, silent =", self.silent)
	AwaitCastRollRequest(casterToken, actionid, dcresult, self.silent)

	while dcresult.result == nil do
		coroutine.yield(0.1)
	end

    print("AWAIT:: FINI")

	options.have_dc = true

	if dcresult.result == false then
		options.dcaction = nil
	else
		options.dcaction = dcresult.action
	end

	return options.dcaction
end

--- @return boolean
function ActivatedAbility:IsMelee()
	for _,behavior in ipairs(self.behaviors) do
		if behavior.typeName == "ActivatedAbilityAttackBehavior" then
			---@cast behavior ActivatedAbilityAttackBehavior
			local attack = behavior:GetAttack(self, nil, {})
			if attack ~= nil then
				return not attack:IsRanged()
			end
		end
	end

	return false
end

function ActivatedAbilityBehavior:AffectedByCover(caster, ability)
	return false
end

function ActivatedAbilityAttackBehavior:AffectedByCover(caster, ability)
	local attack = self:GetAttack(ability, caster, {})
	if attack == nil then
		return false
	end

	return attack:IsRanged() or attack:IsRangedOrMelee()
end

function ActivatedAbilityBehavior:GenerateDescription(ability, creature)
	return nil
end

function ActivatedAbilityAttackBehavior:GenerateDescription(ability, creature)
	local attack = self:GetAttack(ability, creature, {})
	if attack == nil then
		return nil
	end

	local hitBonus = tonumber(attack.hit) or 0
	local hit
	if hitBonus >= 0 then
		hit = string.format("+%d", hitBonus)
	else
		hit = string.format("%d", hitBonus)
	end

	local ranged = attack:IsRanged()

	local reach
	if ranged then
		if attack:RangeDisadvantage() ~= nil then
			reach = string.format("range %s/%s%s.", MeasurementSystem.NativeToDisplayString(attack:RangeNormal()), MeasurementSystem.NativeToDisplayString(attack:RangeDisadvantage()), MeasurementSystem.Abbrev())
		else
			reach = string.format("range %s%s.", MeasurementSystem.NativeToDisplayString(attack:RangeNormal()), MeasurementSystem.Abbrev())
		end
	elseif attack:has_key("meleeRange") and attack:RangeDisadvantage() ~= nil then
		reach = string.format("thrown %s/%s%s.", MeasurementSystem.NativeToDisplayString(attack:RangeNormal()), MeasurementSystem.NativeToDisplayString(attack:RangeDisadvantage()), MeasurementSystem.Abbrev())
	else
		reach = string.format("reach %s%s.", MeasurementSystem.NativeToDisplayString(attack:RangeNormal()), MeasurementSystem.Abbrev())
	end

	local damage = attack:DescribeDamage()

	local offhand = ""
	if attack:try_get("offhand", false) then
		offhand = " (Offhand)"
	end

	local propertyDescription = ""
	if attack:has_key("properties") then
		for k,v in pairs(attack.properties) do
			local propertyInfo = WeaponProperty.Get(k)
			if propertyInfo ~= nil then
				propertyDescription = string.format("%s %s", propertyDescription, propertyInfo.name)
				if propertyInfo.hasValue then
					local n = 1
					if type(v) == "table" then
						n = v.value or n
					end

					propertyDescription = string.format("%s %d", propertyDescription, n)
				end
			end
		end
	end

	return GameSystem.DescribeAttack(ranged, offhand,  hit, reach, damage, propertyDescription)

end

ActivatedAbilityBehavior.roll = "1d6"
ActivatedAbilityBehavior.summaryImportance = 1
ActivatedAbilityModifiersBehavior.summaryImportance = 0

--- Returns a short summary string for the most important behavior of this ability.
--- @param creatureLookup table
--- @return string
function ActivatedAbility:SummarizeBehavior(creatureLookup)
	if #self.behaviors == 0 then
		return "--"
	end

	local importance = -1000
	local result = "--"
	for _,behavior in ipairs(self.behaviors) do
		if behavior.summaryImportance > importance then
			result = behavior:SummarizeBehavior(self, creatureLookup)
			importance = behavior.summaryImportance
		end
	end

	return result
end

function ActivatedAbilityBehavior:RecordOutcomeToApplyToTable(token, options, outcome)
	if outcome == nil or outcome.applyto == nil then
		return
	end

	if options.applytoStates == nil then
		options.applytoStates = {}
	end

	for _,applyto in ipairs(outcome.applyto) do
		options.applytoStates[applyto] = options.applytoStates[applyto] or {}
		options.applytoStates[applyto][token.charid] = { token = token }
	end
end

function ActivatedAbilityBehavior:RecordHitTarget(token, options, args)
	args = args or {}
	if options.hit_targets == nil then
		options.hit_targets = {}
	end

	for _,entry in ipairs(options.hit_targets) do
		if entry.token == token then
			if args.failedSave then
				entry.failedSave = true
			end
			return
		end
	end

	options.hit_targets[#options.hit_targets+1] = { token = token, failedSave = args.failedSave }
end

--- True when the player picked `mode` and this behavior should not run, because in the
--- ability editor it is ticked only for other modes. A behavior with no modes ticked,
--- or on an ability without modes, is never skipped.
--- @param ability ActivatedAbility
--- @param mode any the chosen mode number (symbols.mode)
--- @return boolean
function ActivatedAbilityBehavior:SkippedInMode(ability, mode)
    local modesSelected = self:try_get("modesSelected")
    if (not ability.multipleModes) or modesSelected == nil or #modesSelected == 0 then
        return false
    end
    return not table.contains(modesSelected, mode)
end

--- @param ability ActivatedAbility
--- @param casterToken nil|CharacterToken
--- @param options nil|table
function ActivatedAbilityBehavior:IsFiltered(ability, casterToken, options)

    --Accept/Dismiss phase filter: each behavior independently opts in to the
    --accept path (runOnAccept) and/or the dismiss path (runOnDismiss). On the
    --dismiss path (options.dismiss == true), behaviors with runOnDismiss=false
    --are filtered out; on the accept path, behaviors with runOnAccept=false
    --are filtered out. A behavior with both flags set fires on both paths.
    local dismissPath = options ~= nil and options.dismiss == true
    if dismissPath and not self.runOnDismiss then
        return true
    end
    if (not dismissPath) and (not self.runOnAccept) then
        return true
    end

    if casterToken ~= nil and self:has_key("strainSelection") then
        local strainSelection = self.strainSelection
        local isStrained = casterToken.properties:IsStrained()
        if strainSelection == "strained" and (not isStrained) then
            return true
        end

        if strainSelection == "unstrained" and isStrained then
            return true
        end
    end

    if options ~= nil and self:SkippedInMode(ability, options.symbols.mode) then
        return true
    end

	if options and options.symbols and options.symbols.cast and options.symbols.cast.tier ~= 0 and #self:try_get("tiersSelected", {}) > 0 then
        --see if the tier filter filters it out.
        if not table.contains(self.tiersSelected, options.symbols.cast.tier) then
            --cast.tier is a scalar written by SetTierResult on a last-writer-wins basis, so
            --with a multi-target roll it only reflects one target. Consult the per-target map
            --before dropping the behavior: if ANY target landed on a selected tier, let the
            --behavior through and let ApplyToTargets do the per-target filtering it already does.
            local anyTierMatches = false
            local tokenToTier = options.symbols.cast:try_get("tokenToTier")
            if type(tokenToTier) == "table" then
                for _,tier in pairs(tokenToTier) do
                    if table.contains(self.tiersSelected, tier) then
                        anyTierMatches = true
                        break
                    end
                end
            end

            if not anyTierMatches then
                return true
            end
        end
    end

    return false
end

function ActivatedAbilityBehavior:ApplyToTargets(ability, casterToken, targets, options)

    if self:has_key("tiersSelected") and options.symbols.cast ~= nil and options.symbols.cast:has_key("tokenToTier") then
        --if we have a tier selected, then we need to filter out any targets that don't match.
        local filteredTargets = {}
        for _,target in ipairs(targets) do
            local passes = false  -- Start with false - only pass if tier matches
            if target.token ~= nil then
                local tier = options.symbols.cast.tokenToTier[target.token.charid]
                if tier ~= nil and table.contains(self.tiersSelected, tier) then
                    passes = true
                end
            end

            if passes then
                filteredTargets[#filteredTargets+1] = target
            end
        end

        targets = filteredTargets
    end

	local result = {}

    if self.applyto == "none" then
        --none -- don't apply to any targets.
	elseif self.applyto == 'targets' then
		result = targets
	elseif self.applyto == 'first_target' then
		if #targets == 0 then
			result = {}
		else
			result = {targets[1]}
		end
	elseif self.applyto == 'other_than_first_target' then
		result = {}
		for i=2,#targets do
			result[#result+1] = targets[i]
		end
	elseif self.applyto == 'target_proximity' or self.applyto == 'proximity_only' then
		local tokens = {}

		for _,target in ipairs(targets) do
            if self.applyto == 'target_proximity' then
			    tokens[#tokens+1] = target.token
            end

            local proximityRange = tonumber(self:try_get("target_proximity_range", tostring(dmhub.unitsPerSquare)))
			local nearbyTokens
            
            if target.token ~= nil and target.token.valid then
                nearbyTokens = target.token:GetNearbyTokens(proximityRange)
            elseif target.loc ~= nil then
                nearbyTokens = {}
                local tokens = dmhub.allTokens
                for _,tok in ipairs(tokens) do
                    if tok:Distance(target.loc) <= proximityRange then
                        nearbyTokens[#nearbyTokens+1] = tok
                    end
                end
            else
                nearbyTokens = {}
            end

			for _,tok in ipairs(nearbyTokens) do
				tokens[#tokens+1] = tok
			end
		end

		local seen = {}
		for _,tok in ipairs(tokens) do
			if seen[tok.charid] == nil then
				seen[tok.charid] = true
				result[#result+1] =
				{
					token = tok
				}
			end
		end

	elseif self.applyto == "caster" then
        if options.symbols.targetPairs ~= nil then
            --Squad coordinated strike: caster-benefit behaviors (heal, shift,
            --move, etc.) apply only to the MAIN attacker of each creature in
            --the target list -- the first targetPairs entry for that creature.
            --Deduped so a minion that is main attacker of two creatures only
            --benefits once. Targets without a pairing fall back to the caster.
            result = {}
            local seen = {}
            for _,target in ipairs(targets) do
                if target.token ~= nil then
                    local attackerTok = casterToken
                    if options.symbols.cast ~= nil then
                        attackerTok = options.symbols.cast:MainAttackerForTarget(options.symbols, target.token, casterToken)
                    end
                    if attackerTok ~= nil and attackerTok.valid and not seen[attackerTok.charid] then
                        seen[attackerTok.charid] = true
                        result[#result+1] = {
                            token = attackerTok,
                        }
                    end
                end
            end
            if #result == 0 then
                result = {
                    {
                        token = casterToken,
                    },
                }
            end
        else
            result = {
                {
                    token = casterToken,
                },
            }
        end

        print("Cast:: apply to targets ->", #result)

    elseif self.applyto == "caster_and_targets" then

            result = {
                {
                    token = casterToken,
                },
            }

            for _,target in ipairs(targets) do
                result[#result+1] = table.shallow_copy(target)
            end

    elseif self.applyto == 'caster_riders' then
        result = {}

        local charid = casterToken.charid

        for _,tok in ipairs(dmhub.allTokens) do
            if tok.mountedOn == charid then
                result[#result+1] = { token = tok }
            end
        end
    elseif self.applyto == 'caster_mount' then
        --The creature the caster is riding or climbing; empty when not mounted.
        result = {}

        local mountToken = casterToken.mount
        if mountToken ~= nil and mountToken.valid then
            result[#result+1] = { token = mountToken }
        end
    elseif self.applyto == 'caster_summoner' then
        result = {}

        local summonerid = casterToken.summonerid
        if summonerid ~= nil and summonerid ~= "" then
            local summonerToken = dmhub.GetTokenById(summonerid)
            if summonerToken ~= nil and summonerToken.valid then
                result[#result+1] = { token = summonerToken }
            end
        end
    elseif self.applyto == 'caster_companion' then
        result = {}

        local companionid = casterToken.properties:try_get("companionid", false)
        if companionid then
            local companionToken = dmhub.GetTokenById(companionid)

            --A companionid naming a character that no longer exists used to
            --leave this empty, and every behavior downstream (replenish above
            --all) drops out silently on an empty target list. Ask the game
            --system's resolver, which can recover the companion from its
            --token-side back-link. pcall because this branch is generic rules
            --and the resolver belongs to the Beastheart module.
            if companionToken == nil or not companionToken.valid then
                pcall(function()
                    companionToken = casterToken.properties:GetCompanionToken()
                end)
            end

            if companionToken ~= nil and companionToken.valid then
                result[#result+1] = { token = companionToken }
            else
                --Not silent: a caster that claims a companion and resolves to
                --nothing is the shape of report EXY2RYBS, which took a server
                --state dump to diagnose because it left no trace.
                dmhub.Debug(string.format(
                    "COMPANION:: applyto caster_companion resolved 0 targets; caster %s has companionid %s",
                    tostring(casterToken.charid), tostring(companionid)))
            end
        end
    elseif self.applyto == 'caster_including_squad' then
        result = {
            {
                token = casterToken,
            },
        }

        --A token can be listed while it has no properties (being created or
        --deleted, e.g. a minion dying mid-cast); skip it rather than abort the cast.
        if casterToken.properties ~= nil and casterToken.properties.minion then
            local squad = casterToken.properties:MinionSquad()
            if squad ~= nil then

                for _,tok in ipairs(dmhub.allTokens) do
                    if tok.charid ~= casterToken.charid and tok.properties ~= nil and tok.properties.minion and tok.properties:MinionSquad() == squad then
                        result[#result+1] = { token = tok }
                    end
                end
            end
        end
    elseif self.applyto == 'caster_minions' then
        result = {}

        local squad = casterToken.properties ~= nil and casterToken.properties:MinionSquad() or nil
        if squad ~= nil then

            for _,tok in ipairs(dmhub.allTokens) do
                if tok.charid ~= casterToken.charid and tok.properties ~= nil and tok.properties.minion and tok.properties:MinionSquad() == squad then
                    result[#result+1] = { token = tok }
                end
            end
        end
    elseif self.applyto == "original_targets" then
		result = options.originalTargets or targets
    elseif self.applyto == "subject" then
        result = {}
        if options.symbols.subject ~= nil then
            local subject = options.symbols.subject
            if type(subject) == "function" then
                subject = subject("self")
            end
            local subjectToken = dmhub.LookupToken(subject)
            if subjectToken ~= nil then
                result[#result+1] = {
                    token = subjectToken
                }
            end
        end
	elseif self.applyto == 'hit_targets' then
		result = options.hit_targets or {}
	elseif self.applyto == 'failed_save_targets' then
		local items = options.hit_targets or {}
		result = {}
		for _,item in ipairs(items) do
			if item.failedSave or options.forceFailedSave then
				result[#result+1] = item
			end
		end
		
	elseif self.applyto == 'passed_save_targets' then
		local hit_targets = options.hit_targets or {}
		result = {}
		for _,item in ipairs(targets) do
			if item.token ~= nil then
				local passed_save = true
				for _,hit_target in ipairs(hit_targets) do
					if hit_target.token == item.token and (hit_target.failedSave or hit_target.forceFailedSave) then
						passed_save = false
					end
				end

				if passed_save then
					result[#result+1] = item
				end
			end
		end 
	elseif self.applyto == "winner_opposed" then
		local hit_targets = options.hit_targets or {}
		if #hit_targets > 0 then
			result = {
                {
                    token = casterToken,
                },
            }
		else
			result = options.targets
		end
    elseif self.applyto == 'all_creatures' then
        --this is a special applyto that returns all creatures in combat.
        result = {}
		local initQueue = dmhub.initiativeQueue
		if initQueue ~= nil and not initQueue.hidden then
			for initiativeid,_ in pairs(initQueue.entries) do
				local tokens = InitiativeQueue.GetTokensForInitiativeId(initiativeid)
				for i,tok in ipairs(tokens) do
					if tok and tok.properties ~= nil then
						result[#result+1] = { token = tok }
					end
				end
			end
		end
	elseif GameSystem.ApplyToTargetsByID[self.applyto] ~= nil and GameSystem.ApplyToTargetsByID[self.applyto].resolve ~= nil then

		--registered applyto options may supply their own resolve function which
		--computes the target list directly (e.g. Draw Steel's caster_mentor).
		result = GameSystem.ApplyToTargetsByID[self.applyto].resolve(ability, casterToken, targets, options) or {}

	elseif GameSystem.ApplyToTargetsByID[self.applyto] ~= nil then

		--these are custom roll groups. When calling RegisterRollType in the GameSystem we define applyto in the outcomes
		--to determine which lists targets go into.

		local applyto = self.applyto
		local inverse = false

		if GameSystem.ApplyToTargetsByID[self.applyto].inverse ~= nil then
			applyto = GameSystem.ApplyToTargetsByID[self.applyto].inverse
			inverse = true
		end

		result = {}

		local tokenset = (options.applytoStates or {})[applyto]
		if tokenset ~= nil then
			for k,v in pairs(tokenset) do
				result[#result+1] = { token = v.token }
			end
		end

		if inverse then
			local exclude = result
			result = {}
			for _,target in ipairs(targets) do
				if target.token ~= nil then
					local excluded = false
					for _,excludeTarget in ipairs(exclude) do
						if excludeTarget.token.charid == target.token.charid then
							excluded = true
							break
						end
					end

					if not excluded then
						result[#result+1] = target
					end
				end
			end
		end
	else
		result = targets
	end

	if trim(self.filterTarget) ~= "" then
		local filteredResult = {}

		local symbols = {}
		for k,v in pairs(options.symbols or {}) do
			symbols[k] = v
		end


		for i,item in ipairs(result) do
            if item.token ~= nil and item.token.properties ~= nil and casterToken.properties ~= nil then
                symbols.target = item.token.properties
                local filterCasterToken = casterToken
                if options.symbols.targetPairs ~= nil and options.symbols.cast ~= nil then
                    --A squad signature can assign a different minion to each
                    --target. Filters on target-side behaviors should evaluate
                    --Caster against that target's main attacker, matching the
                    --source used when the behavior is ultimately resolved.
                    filterCasterToken = options.symbols.cast:MainAttackerForTarget(options.symbols, item.token, casterToken)
                end
                symbols.caster = filterCasterToken.properties
                symbols.targetnumber = i
                symbols.numberoftargets = #result
                local passFilter = nil

                --find out if the user got to choose to select whether this applies with the attack roll.
                for _,override in ipairs(options.passFilterOverrides or {}) do
                    if override.target == symbols.target and override.behavior == self then
                        passFilter = override.value
                    end
                end
                
                if passFilter == nil then
                    passFilter = GoblinScriptTrue(ExecuteGoblinScript(self.filterTarget, item.token.properties:LookupSymbol(symbols), 1, string.format("Filter targets: %s", ability.name)))
                end

                if passFilter then
                    filteredResult[#filteredResult+1] = item
                end
            end
		end

		result = filteredResult
	end

	return result
end

function ActivatedAbilityBehavior:SummarizeBehavior(ability, creatureLookup)
	return self.summary
end

function ActivatedAbilityHealBehavior:SummarizeBehavior(ability, creatureLookup)
	return string.format("%s Healing", dmhub.NormalizeRoll(dmhub.EvalGoblinScript(self.roll, creatureLookup, string.format("Heal roll for %s", ability.name))))
end

function ActivatedAbilitySetStaminaBehavior:SummarizeBehavior(ability, creatureLookup)
	return string.format("Set Stamina to %s", dmhub.NormalizeRoll(dmhub.EvalGoblinScript(self.roll, creatureLookup, string.format("Set Stamina for %s", ability.name))))
end

function ActivatedAbilityApplyOngoingEffectBehavior:SummarizeBehavior(ability, creatureLookup)
	return "Apply Effect"
end

function ActivatedAbilityApplyMomentaryEffectBehavior:SummarizeBehavior(ability, creatureLookup)
	return "Apply Momentary Effect"
end


function ActivatedAbilityTransformBehavior:SummarizeBehavior(ability, creatureLookup)
	return "Transform Creatures"
end

function ActivatedAbilityBehavior:ConditionID()
	return nil
end

function ActivatedAbilityAuraBehavior:SummarizeBehavior(ability, creatureLookup)
	return "Affect Area"
end

function ActivatedAbility:AccumulateSavingThrowConsquences(behavior, casterToken, targets, options)
	local consequences = {}

	local activated = false
	for _,b in ipairs(self.behaviors) do
		if b == behavior then
			activated = true
		end

		if activated and (b == behavior or b.applyto == 'failed_save_targets' or b.applyto == 'hit_targets') then
			b:AccumulateSavingThrowConsequence(self, casterToken, targets, consequences, options)
		end
	end

	if consequences.damage == nil and consequences.conditions == nil then
		return nil
	end

	return consequences
end

function ActivatedAbility.DescribeSavingThrowConsquences(consequences)

	local str = ""

	if consequences.damage ~= nil then
		for i,damage in ipairs(consequences.damage) do
			str = string.format("%s%s%s", str, cond(str ~= "", ", ", ""), damage.amount, damage.damageType)
		end

		str = string.format("%s damage", str)
	end

	if consequences.conditions ~= nil then
		for _,entry in ipairs(consequences.conditions) do
			local characterOngoingEffects = dmhub.GetTable("characterOngoingEffects")
			local ongoingEffect = characterOngoingEffects[entry.conditionid]
			if ongoingEffect ~= nil then
				str = string.format("%s%s%s", str, cond(str ~= "", ", ", ""), ongoingEffect.name)
			end
		end
	end

	if consequences.text ~= nil then
		for i,entry in ipairs(consequences.text) do
			str = string.format("%s%s%s", str, cond(str ~= "", ", ", ""), entry.text)
		end
	end

	str = string.format("%s on saving throw failure.", str)
	if consequences.damage then
		if consequences.damage[1].success == "half" then
			str = string.format("%s Half damage on success.", str)
		else
			str = string.format("%s No damage on success.", str)
		end
	end

	return str
end

--which token id's does this apply to? Returns a map of {tokid -> true} or false if it applies to none or nil if it applies to all.
local GetConsequenceTokenIds = function(behavior, ability, casterToken, targets)
	local targetsApplied = behavior:ApplyToTargets(ability, casterToken, targets, {
		hit_targets = targets,
		forceFailedSave = true,
	})

	if targetsApplied == nil or #targetsApplied == 0 then
		return false
	end

	if #targetsApplied == #targets then
		return nil
	end

	local result = {}
	local tokenids = ActivatedAbility.GetTokenIds(targetsApplied)
	for _,tokid in ipairs(tokenids) do
		result[tokid] = true
	end

	return result
end

ActivatedAbility.GetConsequenceTokenIds = GetConsequenceTokenIds

function ActivatedAbilityBehavior:AccumulateSavingThrowConsequence(ability, casterToken, targets, consequences, options)
end

function ActivatedAbilityApplyOngoingEffectBehavior:AccumulateSavingThrowConsequence(ability, casterToken, targets, consequences, options)
	local tokenids = GetConsequenceTokenIds(self, ability, casterToken, targets)
	if tokenids == false then
		return
	end

	consequences.conditions = consequences.conditions or {}
	consequences.conditions[#consequences.conditions+1] = {
		conditionid = self.ongoingEffect,
		tokens = tokenids,
	}
end

function ActivatedAbilityBehavior:DescribeRoll(casterCreature, ability, options)
	if casterCreature == nil then
		--it is entirely acceptable to call this with no creature provided.
		--the class default is a string; a table roll is a GoblinScriptTable from the formula editor.
		local roll = self.roll --[[@as string|number|GoblinScriptTable]]
		if type(roll) == "table" then
			--break down tables into text.
			return roll:ToText()
		end
		return roll
	end

	return dmhub.EvalGoblinScript(self.roll, casterCreature:LookupSymbol((options or {}).symbols), "Ability or spell roll")
end

--optional message posted to the chat/action log when this behavior heals a nonzero amount.
ActivatedAbilityHealBehavior.chatMessage = ""

function ActivatedAbilityHealBehavior:Cast(ability, casterToken, targets, options)

    --filter out any targets that cannot heal.
    local filteredTargets = {}
    for _,target in ipairs(targets) do
        if target.token ~= nil and target.token.valid then
            local canHeal = (target.token.properties:CalculateNamedCustomAttribute("Cannot Regain Stamina") == 0)

            if canHeal then
                filteredTargets[#filteredTargets+1] = target
            else
                ability.RecordTokenMessage(target.token, options, "Cannot Regain Stamina")
                target.token:ModifyProperties{
                    description = "Cannot Heal",
                    undoable = false,
                    execute = function()
                        target.token.properties:FloatLabel("Cannot Regain Stamina", "#ff0000")
                    end,
                }
            end
        end
    end

    targets = filteredTargets

    print("Heal::", #targets)

	if #targets == 0 then
		return
	end

	local casterName = creature.GetTokenDescription(casterToken)

	local tokenids = ActivatedAbility.GetTokenIds(targets)

	local finished = false
	
	local symbols = DeepCopy(options.symbols or {})

	if #targets == 1 and targets[1].token ~= nil and targets[1].token.properties ~= nil then
		symbols.target = targets[1].token.properties:LookupSymbol()
	end

	local roll = dmhub.EvalGoblinScript(self.roll, casterToken.properties:LookupSymbol(symbols), string.format("Healing roll for %s", ability.name))
	gamehud.rollDialog.data.ShowDialog{
		title = 'Roll for Healing',
		description = string.format("%s Healing", ability.name),
		roll = roll,

		creature = casterToken.properties,
		skipDeterministic = true,
		type = 'healing',
		cancelRoll = function()
			finished = true
		end,
		completeRoll = function(rollInfo)
			finished = true
            ability:CommitToPaying(casterToken, options)
			options.symbols.cast.healroll = rollInfo.total
			local totalHealed = 0
			for i,target in ipairs(targets) do
				local targetCreature = target.token.properties
				for catName,value in pairs(rollInfo.categories) do
					local healAmount = value

                    local half = (target.token.properties:CalculateNamedCustomAttribute("Stamina Regain Halved") > 0)
                    if half then
                        healAmount = math.floor(healAmount / 2)
                    end

                    local damageBefore = targetCreature.damage_taken
                    ability.RecordTokenMessage(target.token, options, string.format("Regained %d Stamina", healAmount))
					target.token:ModifyProperties{
						description = "Regained Stamina",
						execute = function()
							targetCreature:Heal(healAmount, string.format("%s's %s", casterName, ability.name))
						end,
					}

					options.symbols.cast.healing = options.symbols.cast.healing + healAmount
					totalHealed = totalHealed + healAmount

					local overheal = math.max(0, healAmount - damageBefore)
					local healParams = {
						ability = ability.name,
						amount = healAmount,
						dailyLimit = 50,
					}
					if casterToken.properties:IsHero() then
						local classInfo = casterToken.properties:GetClass()
						if classInfo ~= nil then
							healParams.source = classInfo.name
						end
					elseif casterToken.properties:IsMonster() then
						healParams.source = casterToken.properties:try_get("monster_type")
					end
					if targetCreature:IsHero() then
						local targetClass = targetCreature:GetClass()
						if targetClass ~= nil then
							healParams.target = targetClass.name
						end
					elseif targetCreature:IsMonster() then
						healParams.target = targetCreature:try_get("monster_type")
					end
					if overheal > 0 then
						healParams.overheal = overheal
					end
					track("healing_done", healParams)
				end
			end

			--optional chat note, only when we actually healed something.
			--<<total>> in the message is replaced with the total stamina actually regained.
			if totalHealed > 0 and self:try_get("chatMessage", "") ~= "" then
				local msg = string.gsub(self.chatMessage, "<<total>>", tostring(totalHealed))
				--Post an action-log card showing the healed creature and amount.
				--tokenMessages on the cast card only render as hover tooltips (and
				--not at all for the caster), so this is the visible record.
				chat.SendCustom(HealChatMessage.new{
					tokenid = targets[1].token.charid,
					amount = totalHealed,
					text = msg,
				})
				--Also surface the note on the cast's action-log card (no-op when the
				--cast has no card, e.g. Hidden helper abilities).
				for _,target in ipairs(targets) do
					ability.RecordTokenMessage(target.token, options, msg)
				end
				GameSystem.NotifyPlayObservers("typedmessage", msg)
			end

			if options ~= nil and options.complete ~= nil then
				options.complete()
			end
		end
	}

	while not finished do
		coroutine.yield(0.1)
	end
end

function ActivatedAbilitySetStaminaBehavior:Cast(ability, casterToken, targets, options)
	if #targets == 0 then
		return
	end

	local casterName = creature.GetTokenDescription(casterToken)

	for i, target in ipairs(targets) do
		if target.token ~= nil and target.token.valid then
			local targetCreature = target.token.properties

			local symbols = DeepCopy(options.symbols or {})
			symbols.target = targetCreature:LookupSymbol()

			local staminaText = dmhub.EvalGoblinScript(self.roll, casterToken.properties:LookupSymbol(symbols), string.format("Set Stamina for %s", ability.name))
			local newStamina = math.floor(tonumber(staminaText) or 0)

			ability.RecordTokenMessage(target.token, options, string.format("Set Stamina to %d", newStamina))

			target.token:ModifyProperties{
				description = "Set Stamina",
				execute = function()
					targetCreature:SetStaminaDirect(newStamina, string.format("%s's %s", casterName, ability.name))
				end,
			}
		end
	end

	ability:CommitToPaying(casterToken, options)

	if options ~= nil and options.complete ~= nil then
		options.complete()
	end
end

function ActivatedAbilityAttackBehavior:AppendHitModification(ability, str, symbols)
	if ability:has_key("attackOverride") then
		
		ability.attackOverride.hit = string.format("(%s)+(%s)", tostring(ability.attackOverride.hit), str)
		dmhub.Debug(string.format("AUGMENT:: ATTACK -> %s", ability.attackOverride.hit))
	else
		if self:has_key("hitAppend") then
			self.hitAppend = self.hitAppend .. " " .. str
		else
			self.hitAppend = str
		end
		dmhub.Debug(string.format("AUGMENT:: ATTACK APPEND -> %s", self.hitAppend))
	end
end



function ActivatedAbilityAttackBehavior:AppendDamageModification(ability, str, symbols, options)
	options = options or {}
	if ability:has_key("attackOverride") then
		local mod = CharacterModifier.new{
			behavior = 'damage',
			guid = dmhub.GenerateGuid(),
			name = options.name or "Modify Damage",
			description = options.description or "Modify Damage",
			modifyRoll = str,
			_tmp_symbols = symbols,
			force = true, --this won't show up in the dialog, it is just a forced override to the attack.
			hint = {
				result = true,
			}
		}

		local modifiers = ability.attackOverride:get_or_add("modifiers", {})
		modifiers[#modifiers+1] = mod

	else
		self.roll = string.format("%s+(%s)", self.roll, str)
	end
end

function ActivatedAbilityAttackBehavior:GetAttack(ability, creature, options)

	options = options or {}

	if ability:has_key("attackOverride") then
		local result = ability.attackOverride

		if options.modifiers ~= nil and #options.modifiers > 0 then
			result = DeepCopy(ability.attackOverride)
			result.modifiers = result.modifiers or {}
			for _,a in ipairs(options.modifiers) do
				result.modifiers[#result.modifiers+1] = a
			end
		end

		return result
	else
		local hit = self:try_get("hit")
		if hit ~= nil and creature ~= nil then
			hit = dmhub.EvalGoblinScript(hit, creature:LookupSymbol(options.symbols), string.format("Calculate hit modifier for %s", ability.name))
		else
			if creature == nil then
				hit = 0
			else
				hit = creature:SpellAttackModifier(ability)
			end
		end

		if self:has_key("hitAppend") and creature ~= nil then
			hit = dmhub.EvalGoblinScript(tostring(hit) .. " " .. self.hitAppend, creature:LookupSymbol(options.symbols), string.format("Calculate hit modifier for %s with modifications", ability.name))
		end

		local attrid = nil
		if creature ~= nil then
			attrid = creature:GetAttributeUsedForAbility(ability)
			if attrid == "none" then
				attrid = nil
			end
		end

		local damageMod = ""
		if creature ~= nil and self:try_get("attrModDamage", false) then
			local attrMod = creature:SpellcastingAbilityModifier(ability)

			damageMod = ModStr(attrMod)
		end

		local range = tostring(ability:GetRange(creature))
		if ability:GetRangeDisadvantage() ~= ability:GetRange(creature) then
			range = string.format("%s/%s", ability:GetRange(creature), ability:GetRangeDisadvantage(creature))
		end

		return Attack.new{
			iconid = ability.iconid,
			name = ability.name,
			attrid = attrid,
			isSpell = ability.isSpell,
			range = range,
			hit = hit,
			melee = self:try_get("attackType", "Ranged") == "Melee",
			modifiers = options.modifiers, --modifiers from 'modify this ability'.
			damageInstances = {
				DamageInstance.new{
					damage = self:DescribeRoll(creature, ability, options) .. damageMod,
					damageType = self.damageType,
					damageMagical = self:try_get("magicalDamage", ability.isSpell),
				},
			},
		}
	end
end

function ActivatedAbilityAttackBehavior:ExpectedDamageRoll(ability, casterToken, targetToken, options)
	options = options or {}
	local attack = self:GetAttack(ability, casterToken.properties, options)
	local modifiers = casterToken.properties:GetDamageRollModifiers(attack, targetToken, options)

	local roll = dmhub.NormalizeRoll(attack:DescribeDamageRoll(), casterToken.properties:LookupSymbol{ target = GenerateSymbols(targetToken.properties) }, "Calculate Damage Roll")
	for _,mod in ipairs(modifiers) do
		if mod.modifier ~= nil and mod.hint ~= nil and mod.hint.result then
			mod.modifier:InstallSymbolsFromContext{
				ability = GenerateSymbols(ability),
			}

			roll = mod.modifier:ModifyDamageRoll(mod, casterToken.properties, targetToken.properties, roll)
		end
	end

	roll = dmhub.NormalizeRoll(attack:DescribeDamageRoll(), casterToken.properties:LookupSymbol{ target = GenerateSymbols(targetToken.properties) }, "Calculate Damage Roll")
	return roll
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMAttack.lua:305
function ActivatedAbilityAttackBehavior:Cast(ability, casterToken, targets, options)

	for i,target in ipairs(targets) do
		local targetCreature = target.token.properties

		options.symbols = options.symbols or {}
		options.symbols.target = GenerateSymbols(targetCreature)
		local attack = self:GetAttack(ability, casterToken.properties, options)

		if i == 1 and ability:has_key("attackOverride") and ability.attackOverride:has_key("consumeAmmo") and ability.attackOverride:has_key("meleeRange") and (casterToken:DistanceInFeet(target.token) - 2.5) <= ability.attackOverride.meleeRange then
			--this is a melee attack, so make sure we don't consume projectiles to use it.
			options.meleeAttack = true
		end

		local fireObjectArgs = nil

		local beginAttack = nil
		if i == 1 and ability:has_key("attackOverride") and (ability.attackOverride:has_key("consumeAmmo") or ability.attackOverride:try_get("outOfAmmo", false)) and ((not ability.attackOverride:has_key("meleeRange")) or (casterToken:DistanceInFeet(target.token) - 2.5) > ability.attackOverride.meleeRange) then
			local consumeAmmo = ability.attackOverride:try_get("consumeAmmo")

			--we are out of ammo, but just find the mundane ammo for this weapon and use that.
			if consumeAmmo == nil then
				local gearTable = dmhub.GetTable('tbl_Gear')
				for k,gear in pairs(gearTable) do
					if gear:try_get("equipmentCategory") == ability.attackOverride:try_get("ammoType") then
						consumeAmmo = { [k] = 1 }
					end
				end
			end
			for k,_ in pairs(consumeAmmo) do
				if beginAttack == nil then
					--throw a missile at the target.
					beginAttack = function(rollInfo)
						Projectile.Fire{
							rollInfo = rollInfo,
							ability = ability,
							casterToken = casterToken,
							targetToken = target.token,
							missileid = k,
						}

                        DestroyLineOfSight(options)

					end
				end
			end
		elseif attack:try_get("melee") then
			beginAttack = function(rollInfo)
				Anim.MeleeAttack{
					rollInfo = rollInfo,
					attackerToken = casterToken,
					targetToken = target.token,
					damage = dmhub.RollExpectedValue(self:ExpectedDamageRoll(ability, casterToken, target.token, options)),
				}
			end
		elseif ability.projectileObject ~= "none" then
			fireObjectArgs = {
				ability = ability,
				casterToken = casterToken,
				targetToken = target.token,
				objectid = ability.projectileObject,
			}
		end

		--see if there are any other effects that might be triggered by this which we should show checkboxes for.
		--fold effects with the same description into the same checkbox.
		local damageCheckboxes = {}
		local allBehaviors = ability.behaviors
		local damageCheckboxesByText = {}
		for _,behavior in ipairs(allBehaviors) do
			if GameSystem.GetApplyToInfo(behavior.applyto).attack_hit and behavior:try_get("hitDescription", "") ~= "" then
				local symbols = {}
				for k,v in pairs(options.symbols or {}) do
					symbols[k] = v
				end
				symbols.target = target.token.properties
				local passFilter = true
				passFilter = GoblinScriptTrue(ExecuteGoblinScript(behavior.filterTarget, casterToken.properties:LookupSymbol(symbols), 1, string.format("Filter targets: %s", ability.name)))
				local info
				info = {
					check = true,
					text = behavior.hitDescription,
					value = passFilter,
					tooltip = behavior:try_get("hitDetails"),
					target = target.token.properties,
					behavior = behavior,
					additionalInfo = {},
					change = function(val)
						info.value = val
						for _,other in ipairs(info.additionalInfo) do
							other.value = val
						end
					end,
				}

				options.passFilterOverrides = options.passFilterOverrides or {}
				options.passFilterOverrides[#options.passFilterOverrides+1] = info

				local existing = damageCheckboxesByText[info.text]
				if existing ~= nil then
					--another checkbox with the same name, so just add as an additional checkbox to that.
					existing.additionalInfo[#existing.additionalInfo] = info
				else
					damageCheckboxes[#damageCheckboxes+1] = info
					damageCheckboxesByText[info.text] = info
				end
			end
		end

		local canceled = false
		local completed = false
		local attackHit = false

		casterToken.properties:RollAttackHit(attack, target.token, {
			ability = ability,
			damageCheckboxes = damageCheckboxes,
			symbols = options.symbols,
			keywords = ability.keywords,
			beginAttack = function(rollInfo)
				if beginAttack ~= nil then
					beginAttack(rollInfo)
				end

				--go ahead and pay for this ability now so that during the damage phase we have updated resources correctly.
				if not options.alreadyPaid then
					options.alreadyPaid = true
					ability:ConsumeResources(casterToken, options)
				end

				if fireObjectArgs ~= nil then
					Projectile.FireObject(fireObjectArgs)
				end
			end, 

			completeAttackRoll = function(rollInfo)
                ability:CommitToPaying(casterToken, options)
				local outcome = rollInfo.properties:GetOutcome(rollInfo)
				self:RecordOutcomeToApplyToTable(target.token, options, outcome)

				for _,roll in ipairs(rollInfo.rolls) do
					if (not roll.dropped) and roll.numFaces == 20 then
						options.symbols.cast.naturalattackroll = roll.result
					end
				end

				options.symbols.cast.attackroll = rollInfo.total
                DestroyLineOfSight(options)
			end,

			completeAttack = function(hit, completeAttackOptions)
                ability:CommitToPaying(casterToken, options)
				completed = true
				attackHit = hit
				if attackHit then
					self:RecordHitTarget(target.token, options)
				end
			end,
			cancelAttack = function()
				canceled = true
			end,
		})

		while canceled == false and completed == false do
			coroutine.yield(0.1)
		end

		if canceled then
			return
		end

		if attackHit and self:has_key("attackTriggeredAbility") then
			--trigger the ability for this attack.
			self.attackTriggeredAbility:AttackHitWhileInCoroutine(casterToken, target.token)
		end
	end
end
--]==]

function ActivatedAbilityApplyOngoingEffectBehavior:ConditionID()
	if self:try_get("ongoingEffect") == nil then
		return nil
	end

	local characterOngoingEffects = dmhub.GetTable("characterOngoingEffects")
	local ongoingEffect = characterOngoingEffects[self.ongoingEffect]
	if ongoingEffect == nil then
		return nil
	end

	return ongoingEffect.condition
end

function ActivatedAbilityApplyOngoingEffectBehavior:Cast(ability, casterToken, targets, options)

    if self:try_get("ongoingEffectSource", "specific") == "formula" then
        self:CastFromFormula(ability, casterToken, targets, options)
        return
    end

    local count = 0
    for _,target in ipairs(targets) do
        if target.token ~= nil then
            count = count+1
        end
    end

	local characterOngoingEffectsTable = dmhub.GetTable("characterOngoingEffects")
	if self:try_get("ongoingEffect") == nil or characterOngoingEffectsTable[self.ongoingEffect] == nil then
		return
	end

    local guid = options.symbols.cast:get_or_add("guid", dmhub.GenerateGuid())

	local ongoingEffectInfo = characterOngoingEffectsTable[self.ongoingEffect]

	local dcaction = nil
	local tokenids = ActivatedAbility.GetTokenIds(targets)
	if self:try_get('dc', 'none') ~= 'none' then

		local dc_options = DeepCopy(self:try_get("dc_options", {}))
		dc_options.condition = self:ConditionID()

		dcaction = ability:RequireSavingThrowsCo(self, casterToken, tokenids, {
			id = self.dc,
			dc_options = dc_options,
			targets = targets,
			symbols = options.symbols,
		})

		if dcaction == nil then
			return
		end

		--someone made a saving throw roll, so we should pay for this ability
        ability:CommitToPaying(casterToken, options)

	end

	options.haveOngoingDC = false

	--Apply/purge pairing: when this same ability also contains a later Purge
	--Ongoing Effects behavior for this exact effect (e.g. Dread March's
	--"Cannot Be Removed" bookkeeping around each undead's invoked move+strike),
	--the effect's lifetime is meant to be bounded by this cast. A cast canceled
	--between the apply and the purge (canceling the invoked move/strike kills
	--the cast coroutine) used to leak the effect permanently. Track what we
	--apply so a FinishCast handler -- guaranteed to run even on cancel via the
	--cast coroutine's atexit -- can remove anything the purge behavior never
	--got to. When the purge behavior DID run the effect is already gone and the
	--handler is a no-op.
	--
	--ORDER MATTERS: only a purge that runs AFTER this apply is a pairing. A purge
	--BEFORE the apply is the opposite idiom -- "clear whatever state I'm in, then
	--set the new one" -- e.g. the Stormwight kits' "Animal Form: X", which purges
	--its own form effect first so re-shifting is idempotent, then re-applies it.
	--Treating that leading purge as a pairing made the FinishCast handler delete
	--the effect the cast had just applied, so the form never stuck (report NA3SCFH5).
	--
	--CastCoroutine calls behavior:Cast(ability, ...) with the very object it is
	--iterating out of ability.behaviors, so myIndex is found on every normal path.
	--If we somehow cannot locate ourselves, fall back to the old order-blind match
	--rather than silently dropping the leak protection.
	local myIndex = nil
	for i,b in ipairs(ability.behaviors) do
		if b == self then
			myIndex = i
			break
		end
	end

	--MODE GATING ALSO MATTERS: a purge gated to a different mode than this apply
	--can never run in the same cast (ActivatedAbilityBehavior:IsFiltered drops a
	--behavior whose modesSelected does not contain options.symbols.mode), so it is
	--not a pairing and must not install the FinishCast leak protection -- doing so
	--deletes the effect the cast just applied. The Shieldscale Drangolin's
	--"Size 2 or 3" applies its size effect on one mode and purges it on the other
	--(report 64XYJBPE). Only treat the modes as exclusive when the engine actually
	--honors them: multipleModes with a non-empty list on both sides.
	local myModes = self:try_get("modesSelected", {})

	local hasPurgePair = false
	for i,b in ipairs(ability.behaviors) do
		if (myIndex == nil or i > myIndex) and b.typeName == "ActivatedAbilityPurgeEffectsBehavior" and (b --[[@as ActivatedAbilityPurgeEffectsBehavior]]).mode == "effect" and b.ongoingEffect == self.ongoingEffect then
			local purgeModes = b:try_get("modesSelected", {})
			local modeExclusive = false
			if ability.multipleModes and #myModes > 0 and #purgeModes > 0 then
				modeExclusive = true
				for _,m in ipairs(myModes) do
					if table.contains(purgeModes, m) then
						modeExclusive = false
						break
					end
				end
			end

			if not modeExclusive then
				hasPurgePair = true
				break
			end
		end
	end
	local pairedApplications = nil

	for i,target in ipairs(targets) do
		local skip = false
		if dcaction ~= nil then
			local dcinfo = dcaction.info.tokens[target.token.charid]
			if dcinfo ~= nil then
				local outcome = dcaction.info:GetTokenOutcome(target.token.charid)
				self:RecordOutcomeToApplyToTable(target.token, options, outcome)

				if dcinfo.result >= dcaction.info.checks[1].dc then
					skip = true
				end
				if skip == false then
					self:RecordHitTarget(target.token, options, {failedSave = true})
				end
			end

		end

		if skip == false then

            local casterid = casterToken.id
            local casteridFormula = self:try_get("casteridFormula", "")

            if casteridFormula ~= "" then
                local casteridInt = ExecuteGoblinScript(casteridFormula, casterToken.properties:LookupSymbol(options.symbols), string.format("Caster ID for %s", ability.name))
                print("CasterId: search for " .. casteridFormula .. " = " .. tostring(casteridInt))
                if casteridInt ~= nil then
                    local tokens = dmhub.allTokens
                    for k,token in pairs(tokens) do
                        if Utils.HashGuidToNumber(token.charid) == casteridInt then
                            casterid = token.charid
                            print("CasterId: found caster")
                            break
                        end
                    end
                end
            end

			local casterInfo = {
				tokenid = casterid,
				abilityName = ability.name,
			}

            if casterToken.properties.minion then
                casterInfo.minionSquad = casterToken.properties:MinionSquad()
            end

			if ability:RequiresConcentration() and casterToken.properties:HasConcentration() then
				casterInfo.concentrationid = casterToken.properties:MostRecentConcentrationId()
			end

			local temporary_hitpoints = nil
			if self.hasTemporaryHitpoints then
				temporary_hitpoints = 0

				local finished = false

				gamehud.rollDialog.data.ShowDialog{
					title = 'Roll for Temporary Stamina',
					description = string.format("%s Temporary Stamina", ability.name),
					roll = dmhub.EvalGoblinScript(self.temporaryHitpoints, casterToken.properties:LookupSymbol(options.symbols), string.format("Roll for temporary hitpoints for %s", ability.name)),
					creature = casterToken.properties,
					skipDeterministic = true,
					type = 'temporary_hitpoints',
					cancelRoll = function()
						finished = true
					end,
					completeRoll = function(rollInfo)
						finished = true
                        ability:CommitToPaying(casterToken, options)
						temporary_hitpoints = rollInfo.total
					end
				}

				while not finished do
					coroutine.yield(0.1)
				end

			end


			local ongoingDC = nil

			--Apply Ongoing DC determined by roll ex. Stealth

			local ongoingDCSkill = self:try_get('ongoingDCSkill', nil)

			--some declared variables so we can continue.
			local stacks
			local targetCreature
			local newEffect
			local finished = false

			local continuing = false

			if ongoingDCSkill ~= nil and Skill.SkillsById[ongoingDCSkill] ~= nil then
				local check = RollCheck.new{
					type = "skill",
					id = ongoingDCSkill,
					text = Skill.SkillsById[ongoingDCSkill].name,
					explanation = "Roll skill check",
					silent = false,
					options = {},
				}
	
				local ongoingDCAction = self:try_get('ongoingDCAction', nil)

				if options.haveOngoingDC == false then
					local checks = {}
					checks[#checks+1] = check

					local attackerChecks = {}
					attackerChecks[#attackerChecks+1] = #checks

					local tokenInfo = {}
					tokenInfo[casterToken.charid] = {
						team = "attacker",
						checks = attackerChecks,
					}

					local actionid = dmhub.SendActionRequest(RollRequest.new {
						checks = checks,
						silent = false,
						tokens = tokenInfo,
					})
					ActivatedAbility.TrackCastActionRequest(actionid)

					local dcresult = {}

					AwaitRequestedActionCoroutine(actionid, dcresult)

					while dcresult.result == nil do
						coroutine.yield(0.1)
					end

					options.haveOngoingDC = true
				
					if dcresult.result == false then
						--we didn't get a result from this dice roll, so skip this target
						--since we probably don't want to apply the ongoing effect at all.
						continuing = true
					else
						ongoingDCAction = dcresult.action
					end

					if not continuing then
						local attackerRoll = ongoingDCAction.info.tokens[casterToken.charid].result
						if attackerRoll == nil then
							--they declined the roll so skip applying the effect.
							continuing = true
						else
							ongoingDC = attackerRoll
						end
					end
				end
			end

			if not continuing then
				--going to apply the effect, so pay for this ability.
                ability:CommitToPaying(casterToken, options)

				gamehud.rollDialog.data.ShowDialog{
					title = string.format("Roll for Stacks of %s Effect", ongoingEffectInfo.name),
					description = string.format("%s Stacks", ability.name),
					roll = dmhub.EvalGoblinScript(self.stacks, casterToken.properties:LookupSymbol(options.symbols), string.format("Number of stacks for %s", ability.name)),
					creature = casterToken.properties,
					skipDeterministic = true,
					type = 'effect_stacks',
					cancelRoll = function()
						finished = true
					end,
					completeRoll = function(rollInfo)
						finished = true
                        ability:CommitToPaying(casterToken, options)
						stacks = rollInfo.total
					end
				}

				while not finished do
					coroutine.yield(0.1)
				end

				if stacks == nil then
					return
				end

                local sourceDescription = ActivatedAbility.DescribeEffectSource(ability, casterToken)

                if stacks > 1 then
                    ability.RecordTokenMessage(target.token, options, string.format("Apply %s x %d", ongoingEffectInfo.name, stacks))
                else
                    ability.RecordTokenMessage(target.token, options, string.format("Apply %s", ongoingEffectInfo.name))
                end

				local persistence = ability:Persistence()
				if persistence ~= nil and persistence.enabled then
					casterInfo.persistenceId = casterToken.properties:MostRecentPersistentAbilityId()
				end

				targetCreature = target.token.properties
				target.token:ModifyProperties{
					description = "Applied Ongoing Effect",
					execute = function()
						newEffect = targetCreature:ApplyOngoingEffect(self.ongoingEffect, self:try_get("duration"), casterInfo, {
                            guid = guid,
							temporary_hitpoints = temporary_hitpoints,
							untilEndOfTurn = self.durationUntilEndOfTurn,
							stacks = stacks,
                            sourceDescription = sourceDescription,
						})
						if newEffect ~= nil then
							if options.symbols.cast ~= nil then
								options.symbols.cast:RecordAppliedOngoingEffect(newEffect)
							end

							if ongoingDC ~= nil then
								newEffect.ongoingDC = ongoingDC
							end

							--Apply DC for repeating save
							if self:try_get('dc', 'none') ~= 'none' then
								newEffect.dc = ability:SaveDC(casterToken, self, options.symbols)
								if self.repeatSave then
									newEffect.repeatSaveModifier = CharacterModifier.new{
										behavior = 'trigger',
										guid = dmhub.GenerateGuid(),
										name = "Repeat save",
										description = "Repeat saving throw each round",
										triggeredAbility = TriggeredAbility.Create{
											name = "Repeat save",
											trigger = "endturn",
											silent = true,
											behaviors = {
												ActivatedAbilityRemoveOngoingEffectBehavior.new{
													ongoingEffectid = self.ongoingEffect,
													dc = self.dc,
													dcvalue = ability:SaveDC(casterToken, self, options.symbols),
													dc_options = self:try_get("dc_options"),
												},
											},
										},
									}
								end
							end
						end
					end
				}

				if hasPurgePair and newEffect ~= nil then
					pairedApplications = pairedApplications or {}
					pairedApplications[#pairedApplications+1] = {
						tokenid = target.token.charid,
						casterid = casterid,
					}
				end
			end
		end
	end

	if pairedApplications ~= nil then
		local effectid = self.ongoingEffect
		options.OnFinishCastHandlers = options.OnFinishCastHandlers or {}
		options.OnFinishCastHandlers[#options.OnFinishCastHandlers+1] = function(finishAbility, finishCaster, finishOptions)
			for _,application in ipairs(pairedApplications) do
				local tok = dmhub.GetTokenById(application.tokenid)
				if tok ~= nil and tok.valid and tok.properties ~= nil then
					local staleSeqs = {}
					for _,effect in ipairs(tok.properties:ActiveOngoingEffects()) do
						if effect.ongoingEffectid == effectid then
							local ci = effect:try_get("casterInfo")
							if ci ~= nil and ci.tokenid == application.casterid then
								staleSeqs[#staleSeqs+1] = effect.seq
							end
						end
					end
					if #staleSeqs > 0 then
						tok:ModifyProperties{
							description = "Remove ongoing effect (cast ended)",
							undoable = false,
							execute = function()
								for _,seq in ipairs(staleSeqs) do
									tok.properties:RemoveOngoingEffectBySeq(seq)
								end
							end,
						}
					end
				end
			end
		end
	end

    --force the game to refresh with the new game status so later effects take it into consideration.
    game.Refresh{
        tokens = tokenids,
    }
end

function ActivatedAbilityApplyOngoingEffectBehavior:CastFromFormula(ability, casterToken, targets, options)
    local formula = self:try_get("ongoingEffectFormula", "")
    if formula == "" then return end

    local formulaResult = dmhub.EvalGoblinScriptToObject(formula, casterToken.properties:LookupSymbol(options.symbols), string.format("Ongoing effect formula for %s", ability.name))
    local effectIds = {}
    if type(formulaResult) == "table" then
        for _, v in ipairs(formulaResult) do
            if type(v) == "string" then
                effectIds[#effectIds+1] = v
            end
        end
    elseif type(formulaResult) == "string" then
        effectIds = {formulaResult}
    end

    if #effectIds == 0 then return end

    local characterOngoingEffectsTable = dmhub.GetTable("characterOngoingEffects")
    local tokenids = ActivatedAbility.GetTokenIds(targets)

    local casterInfo = {
        tokenid = casterToken.id,
        abilityName = ability.name,
    }
    if casterToken.properties.minion then
        casterInfo.minionSquad = casterToken.properties:MinionSquad()
    end
    if ability:RequiresConcentration() and casterToken.properties:HasConcentration() then
        casterInfo.concentrationid = casterToken.properties:MostRecentConcentrationId()
    end

    for _, effectId in ipairs(effectIds) do
        local ongoingEffectInfo = characterOngoingEffectsTable[effectId]
        if ongoingEffectInfo ~= nil then
            for i,target in ipairs(targets) do
                if target.token ~= nil then
                    local stacks = nil
                    local finished = false

                    gamehud.rollDialog.data.ShowDialog{
                        title = string.format("Roll for Stacks of %s Effect", ongoingEffectInfo.name),
                        description = string.format("%s Stacks", ability.name),
                        roll = dmhub.EvalGoblinScript(self.stacks, casterToken.properties:LookupSymbol(options.symbols), string.format("Number of stacks for %s", ability.name)),
                        creature = casterToken.properties,
                        skipDeterministic = true,
                        type = 'effect_stacks',
                        cancelRoll = function()
                            finished = true
                        end,
                        completeRoll = function(rollInfo)
                            finished = true
                            ability:CommitToPaying(casterToken, options)
                            stacks = rollInfo.total
                        end
                    }

                    while not finished do
                        coroutine.yield(0.1)
                    end

                    if stacks == nil then return end

                    local targetCreature = target.token.properties
                    local sourceDescription = ActivatedAbility.DescribeEffectSource(ability, casterToken)
                    ability.RecordTokenMessage(target.token, options, string.format("Apply %s", ongoingEffectInfo.name))

                    local applyDuration = self:try_get("duration")
                    local applyUntilEot = self.durationUntilEndOfTurn
                    if self:try_get("inheritDuration", false) then
                        local durations = options.symbols.cast:try_get("purgedOngoingEffectDurations") or {}
                        local durationInfo = durations[effectId]
                        if durationInfo ~= nil then
                            applyDuration = durationInfo.duration
                            applyUntilEot = durationInfo.untilEndOfTurn
                        end
                    end

                    target.token:ModifyProperties{
                        description = "Applied Ongoing Effect",
                        execute = function()
                            local newEffect = targetCreature:ApplyOngoingEffect(effectId, applyDuration, casterInfo, {
                                guid = dmhub.GenerateGuid(),
                                untilEndOfTurn = applyUntilEot,
                                stacks = stacks,
                                sourceDescription = sourceDescription,
                            })
                            if newEffect ~= nil and options.symbols.cast ~= nil then
                                options.symbols.cast:RecordAppliedOngoingEffect(newEffect)
                            end
                        end
                    }
                end
            end
        end
    end

    game.Refresh{
        tokens = tokenids,
    }
end

function ActivatedAbilityRemoveOngoingEffectBehavior:Cast(ability, casterToken, targets, options)

    ability:CommitToPaying(casterToken, options)

	local dcaction = nil
	local tokenids = ActivatedAbility.GetTokenIds(targets)
	if self:try_get('dc', 'none') ~= 'none' then

		local tokenids = ActivatedAbility.GetTokenIds(targets)
		if self:try_get('dc', 'none') ~= 'none' then

			dcaction = ability:RequireSavingThrowsCo(self, casterToken, tokenids, {
				id = self.dc,
				dc_options = self:try_get("dc_options"),
				targets = targets,
				symbols = options.symbols,
			})

			if dcaction == nil then
				return
			end

		end

		if dcaction == nil then
			return
		end
	end

	for i,target in ipairs(targets) do
		local passedDC = true
		if dcaction ~= nil then
			local dcinfo = dcaction.info.tokens[target.token.charid]
			if dcinfo ~= nil and dcinfo.result ~= nil and dcaction.info.checks[1].dc ~= nil then
				passedDC = dcinfo.result >= dcaction.info.checks[1].dc
			end
		end

		if passedDC then
			local targetCreature = target.token.properties
			target.token:ModifyProperties{
				description = "Applied Ongoing Effect",
				execute = function()
					targetCreature:RemoveOngoingEffect(self.ongoingEffectid)
				end,
			}

		end
	end
	
end

function ActivatedAbilityApplyMomentaryEffectBehavior:Cast(ability, casterToken, targets, options)
    ability:CommitToPaying(casterToken, options)

	for i,target in ipairs(targets) do
		local targetCreature = target.token.properties
		self.momentaryEffect.iconid = ability.iconid
		self.momentaryEffect.display = ability.display
		targetCreature:ApplyMomentaryEffect(self.momentaryEffect)
	end
end

function ActivatedAbilityContestedAttackBehavior.CheckNameFromId(id)
	if creature.attributesInfo[id] then
		return creature.attributesInfo[id].description
	else
		return Skill.SkillsById[id].name
	end
end

function ActivatedAbilityContestedAttackBehavior:CreateCheck(ability, casterToken, attrid, isattacker)

	local explanation = nil
	if isattacker then
		explanation = string.format("Contested roll to see if your %s is successful", ability.name)
	else
		explanation = string.format("Contested roll against's %s's %s.", casterToken.description, ability.name)
	end

	local check
	if creature.attributesInfo[attrid] then
		check = RollCheck.new{
			type = "attribute",
			id = attrid,
			text = ActivatedAbilityContestedAttackBehavior.CheckNameFromId(attrid),
			explanation = explanation,
			silent = false,
			options = {},
		}
	else
		check = RollCheck.new{
			type = "skill",
			id = attrid,
			text = ActivatedAbilityContestedAttackBehavior.CheckNameFromId(attrid),
			explanation = explanation,
			silent = false,
			options = {},
		}
	end

	return check
end

ActivatedAbilityContestedAttackBehavior.silent = true

function ActivatedAbilityContestedAttackBehavior:Cast(ability, casterToken, targets, options)

	local checks = {}

	local attackerChecks = {}
	local defenderChecks = {}

	for _,attr in ipairs(self.attackAttributes) do
		local check = self:CreateCheck(ability, casterToken, attr, true)
		
		checks[#checks+1] = check
		attackerChecks[#attackerChecks+1] = #checks
	end

	for _,attr in ipairs(self.defenseAttributes) do
		local check = self:CreateCheck(ability, casterToken, attr, false)
		checks[#checks+1] = check
		defenderChecks[#defenderChecks+1] = #checks
	end

	local tokenInfo = {}
	tokenInfo[casterToken.charid] = {
		team = "attacker",
		checks = attackerChecks,
	}

	for _,target in ipairs(targets) do
		if target.token ~= nil then
			tokenInfo[target.token.charid] = {
				team = "defender",
				checks = defenderChecks,
			}
		end
	end

	local actionid = dmhub.SendActionRequest(RollRequest.new{
		checks = checks,
		silent = self.silent,
		tokens = tokenInfo,
	})
	ActivatedAbility.TrackCastActionRequest(actionid)

	local dcresult = {}

	--A Monster AI caster accepts the rolls itself (AwaitCastRollRequest).
	AwaitCastRollRequest(casterToken, actionid, dcresult, self.silent)

	while dcresult.result == nil do
		coroutine.yield(0.1)
	end

	if dcresult.result == false then
		return
	end

	local dcaction = dcresult.action

	local attackerRoll = dcaction.info.tokens[casterToken.charid].result

	if attackerRoll == nil then
		return
	end

	--mark down as 'hit' anyone who failed against the attacker.
	--TODO: work out how this interacts with the new applyto system.
	for _,target in ipairs(targets) do
		if target.token ~= nil then
			local defenderRoll = dcaction.info.tokens[target.token.charid].result
			if defenderRoll ~= nil and defenderRoll <= attackerRoll then
				self:RecordHitTarget(target.token, options)
			end
		end
	end
end

ActivatedAbilityForcedMovementBehavior.moveTypeOptions = {
	{
		id = "push",
		text = "Push",
	},
	{
		id = "pull",
		text = "Pull",
	},
}

ActivatedAbilityForcedMovementBehavior.moveType = "push"

--Optional override for the prompt shown when the movement resolves. Blank uses the
--generic "You may push/pull the target N squares". Supports {GoblinScript} formulas
--and <<range>> for the post-adjustment distance.
ActivatedAbilityForcedMovementBehavior.promptText = ""

function ActivatedAbilityForcedMovementBehavior:Cast(ability, casterToken, targets, options)
    ability:CommitToPaying(casterToken, options)

	local targetsSorted = {}
	for i,target in ipairs(targets) do
		--targets that can't be force moved are left where they are.
		if target.token ~= nil and target.token.properties ~= nil and not target.token.properties:CannotBeForceMoved() then
			targetsSorted[#targetsSorted+1] = target.token
		end
	end

	local sign = 1
	--when pushing process tokens furthest away first, when pulling process nearest tokens first.
	if self.moveType == "push" then
		table.sort(targetsSorted, function(a,b) return casterToken:Distance(a) > casterToken:Distance(b) end)
	else
		table.sort(targetsSorted, function(a,b) return casterToken:Distance(a) < casterToken:Distance(b) end)
		sign = -1
	end

	local symbols = DeepCopy(options.symbols)
	for i,target in ipairs(targetsSorted) do
		symbols.target = GenerateSymbols(target.properties)
		local distance = ExecuteGoblinScript(self.distance, casterToken.properties:LookupSymbol(symbols), 0, string.format("Calculate %s distance: %s", self.moveType, ability.name))

		-- Convert to squares for modifier math
		local distanceInSquares = distance / dmhub.unitsPerSquare

		-- Big Versus Little: +1 square if Weapon+Melee and caster larger
		local adjustments = {}
		local sizeDifferenceBonus = 0
		if ability.keywords["Weapon"] and ability.keywords["Melee"] then
			local isKnockback = ability:IsKnockbackManeuver()
			local casterSize = casterToken.properties:CreatureSizeWhenForceMoving(isKnockback)
			local targetSize = target.properties:CreatureSizeWhenBeingForceMoved(isKnockback)
			if casterSize > targetSize then
				sizeDifferenceBonus = 1
				adjustments[#adjustments+1] = "Big Versus Little: +1"
			end
		end

		-- Stability. An ally chooses not to resist, so its stability is ignored.
		local stability = target.properties:Stability()
		if stability ~= 0 and (casterToken:IsFriend(target) or casterToken.properties:CalculateNamedCustomAttribute("Ignore Stability") > 0) then
			stability = 0
			adjustments[#adjustments+1] = "Ignoring Stability"
		end

		-- Forced Movement Increase (on target)
		local forcedMovementIncrease = target.properties:CalculateNamedCustomAttribute("Forced Movement Increase")
		if forcedMovementIncrease > 0 then
			adjustments[#adjustments+1] = string.format("Forced Movement Increase: +%d", forcedMovementIncrease)
		end

		-- Forced Movement Bonus (on caster)
		local forcedMovementBonus = casterToken.properties:ForcedMovementBonus(self.moveType)
		if forcedMovementBonus > 0 then
			local describe = casterToken.properties:DescribeForcedMovementBonus(self.moveType)
			local textItems = {}
			for _,entry in ipairs(describe) do
				textItems[#textItems+1] = entry.key
			end
			if #textItems > 0 then
				adjustments[#adjustments+1] = string.format("Forced Movement Bonus (%s): +%d", table.concat(textItems, ", "), forcedMovementBonus)
			end
		end

		local range = math.max(0, distanceInSquares - stability + sizeDifferenceBonus + forcedMovementIncrease + forcedMovementBonus)

		if range <= 0 then
			if stability > 0 then
				--Per-encounter hero stat: stability fully prevented the forced
				--movement -- the hero stood firm. Single-fire on the resolving
				--client; TrackHeroStats self-guards to heroes. (This file already
				--leans on Draw Steel globals here -- see MCDMUtils below.)
				LiveEncounter.TrackHeroStats(target.charid, "standsFirm")
				local abilityBase = MCDMUtils.GetStandardAbility("Too Much Stability")
				if abilityBase then
					local abilityClone = DeepCopy(abilityBase)
					abilityClone.recordTargets = true
					abilityClone.keywords = ability.keywords
					abilityClone.notooltip = true
					abilityClone.skippable = true
					local invokeSymbols = { invoker = GenerateSymbols(casterToken.properties), cast = symbols.cast, forcedMovementOrigin = symbols.forcedMovementOrigin, forcedMovementOriginTokenId = symbols.forcedMovementOriginTokenId }
					ActivatedAbilityInvokeAbilityBehavior.ExecuteInvoke(casterToken, abilityClone, target, "prompt", invokeSymbols, options)
				end
			end
		else
			if stability > 0 then
				adjustments[#adjustments+1] = string.format("Stability: -%d", stability)
			end

			local abilityName = "Forced Movement: " .. self.moveType
			local description = string.format("You may %s the target %d square%s", self.moveType, range, range > 1 and "s" or "")

			--An authored promptText replaces the generic wording. <<range>> resolves to
			--the distance after Stability and the other adjustments below, so a custom
			--prompt keeps naming the number of squares the target will actually move.
			local promptText = self:try_get("promptText", "")
			if trim(promptText) ~= "" then
				description = string.gsub(promptText, "<<range>>", string.format("%d", range))
				--never nil: StringInterpolateGoblinScript returns nil only for a nil string.
				description = StringInterpolateGoblinScript(description, casterToken.properties:LookupSymbol{}) --[[@as string]]
			end

			--copied field by field onto the ability clone below.
			---@type table<string, any>
			local abilityAttr = {
				name = string.gsub(self.moveType, "^%l", string.upper) .. "!",
				range = range,
				description = description,
				invoker = casterToken.properties,
				promptOverride = description,
			}

			if #adjustments > 0 then
				abilityAttr.promptOverride = abilityAttr.promptOverride .. " (" .. table.concat(adjustments, ", ") .. ")"
			end

			local abilityClone = DeepCopy(MCDMUtils.GetStandardAbility(abilityName))
			if abilityClone ~= nil then
				MCDMUtils.DeepReplace(abilityClone, "<<range>>", string.format("%d", range))
				for k,v in pairs(abilityAttr) do
					abilityClone[k] = v
				end

				abilityClone.recordTargets = true
				abilityClone.keywords = ability.keywords
				abilityClone.notooltip = true
				abilityClone.skippable = true

				local invokeSymbols = { invoker = GenerateSymbols(casterToken.properties), cast = symbols.cast, forcedMovementOrigin = symbols.forcedMovementOrigin, forcedMovementOriginTokenId = symbols.forcedMovementOriginTokenId }
				ActivatedAbilityInvokeAbilityBehavior.ExecuteInvoke(casterToken, abilityClone, target, "prompt", invokeSymbols, options)
			else
				-- Fallback if standard ability template not found
				target:ForcedPush(casterToken, range * dmhub.unitsPerSquare * sign)
			end
		end
	end
end

function ActivatedAbilityModifiersBehavior:Cast(ability, casterToken, targets, options)
	options.modifiers = options.modifiers or {}
	for _,mod in ipairs(self.modifiers) do
		options.modifiers[#options.modifiers+1] = mod
	end

end

function ActivatedAbility:RenderTokenDependent(token, result)
end

function ActivatedAbility:GenerateTextDescription(token)
	local description = self.description
	if description == '' and token ~= nil and token.properties ~= nil then
		for i,behavior in ipairs(self:try_get("behaviors", {})) do
			local str = behavior:GenerateDescription(self, token.properties)
			if str ~= nil then
				description = description .. '\n' .. str
			end
		end
	end

	return description
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMActivatedAbility.lua:563
function ActivatedAbility:Render(options, params)

	params = params or {}
	options = options or {}

	local summary = options.summary
	options.summary = nil


	--if we have a specific token and there is an aura associated with this ability, add some information about the aura.
	local tokenDependentInfoPanel = nil
	if params.token ~= nil and params.token.properties ~= nil then
		local tokenDependentChildren = {}

		local cost = self:GetCost(params.token)
		if cost.outOfAmmo then
			tokenDependentChildren[#tokenDependentChildren+1] = gui.Label{
				color = "#ffaaaa",
				text = "Out of Ammo",
			}
		end

		if cost.moveCost ~= nil then
			local labelColor = cond(cost.cannotMove, "#ffaaaa", "#aaaaaa")
			local text = string.format("Consumes %s %s of movement", MeasurementSystem.NativeToDisplayString(cost.moveCost), MeasurementSystem.Abbrev())
			if params.token.properties:CurrentMovementSpeed() <= 0 then
				text = "Cannot Move"
			end

			tokenDependentChildren[#tokenDependentChildren+1] = gui.Label{
				color = labelColor,
				text = text,
			}
		end

		if self:try_get("auraid") ~= nil then
			local aura = params.token.properties:GetAura(self.auraid)
			if aura ~= nil then
				tokenDependentChildren[#tokenDependentChildren+1] = gui.Label{
					id = "auraInfo",
					create = function(element)
						local concentrationText = ""
						if params.token.properties:HasConcentration() and params.token.properties:MostRecentConcentration():try_get("auraid") == self.auraid then
							concentrationText = "\nConcentrating on this spell"
						end

						local roundsSince = aura.time:RoundsSince()
						local castTimeText = "this round"
						if roundsSince == 1 then
							castTimeText = "last round"
						elseif roundsSince > 1 then
							castTimeText = string.format("%d rounds ago", roundsSince)
						end
						if aura:has_key("duration") then
							local remainingRounds = aura.duration - roundsSince
							local expiresText = "this round"
							if remainingRounds == 1 then
								expiresText = "next round"
							elseif remainingRounds > 1 then
								expiresText = string.format("in %d rounds", remainingRounds)
							end

							element.text = string.format("Effect cast %s, expires %s%s", castTimeText, expiresText, concentrationText)

						else
							element.text = string.format("Effect cast %s, lasts indefinitely", castTimeText, concentrationText)
						end
					end,
				}
			end
		end

		self:RenderTokenDependent(params.token, tokenDependentChildren)

		if #tokenDependentChildren > 0 then
			tokenDependentInfoPanel = gui.Panel{
				width = "100%",
				height = "auto",
				flow = "vertical",
				children = tokenDependentChildren,
			}
		end
	end

	local description = self:GenerateTextDescription(params.token)

	if self:try_get("modifyDescriptions") ~= nil then
		for _,desc in ipairs(self.modifyDescriptions) do
			description = string.format("%s\n<color=#aaaaff>%s</color>", description, desc)
		end
	end


	local args = {
		id = 'spellInfo',
		styles = SpellRenderStyles,

		gui.Panel{
			id = "headerPanel",
			flow = "horizontal",
			valign = "top",
			width = "100%",
			height = "auto",

			gui.Panel{
				flow = "vertical",
				valign = "left",
				width = "75%",
				height = "auto",
				gui.Label{
					width = "100%",
					id = "spellName",
					text = self.name,
				},

				gui.Label{
					width = "100%",
					text = string.format("<b>Range:</b> %s", self:DescribeRange()),
				},

				tokenDependentInfoPanel,
			},

			gui.Panel{
				halign = "right",
				bgimage = self:GetIcon(),
				classes = "icon",
				selfStyle = self:GetIconDisplay(),
				create = function(element)
					element.selfStyle.gradient = self:GetIconGradient()
				end,
			},
		},

		gui.Panel{
			classes = "divider",
		},

		gui.Label{
			text = description,
			classes = "description",
			markdown = true,
		},
	}

	for k,op in pairs(options) do
		args[k] = op
	end

	return gui.Panel(args)
	
end
--]==]

function ActivatedAbility:GetCastingEmote()
	if self:try_get("castingEmote") ~= nil then
		return self.castingEmote
	end

	return self:try_get("school")
end

function ActivatedAbilityBehavior:AccumulateDamageTypes(ability, result)
end

function ActivatedAbilityAttackBehavior:AccumulateDamageTypes(ability, result)
	local set = self:GetAttack(ability, nil, {}):GetDamageTypesSet()
	for _,str in ipairs(set.strings) do
		result[#result+1] = str
	end
end


function ActivatedAbility:GetDamageTypesSet()
	local result = {}

	for i,behavior in ipairs(self:try_get("behaviors", {})) do
		if behavior.IsDerivedFrom and behavior.IsDerivedFrom("ActivatedAbilityBehavior") then
			behavior:AccumulateDamageTypes(self, result)
		end
	end

	return StringSet.new{
		strings = result
	}
end

--- Shows a modal list of abilities and returns the one the user chose, or nil if they
--- canceled (or if there was nothing to choose from). Must be called from inside a
--- coroutine -- it yields until the dialog is dismissed.
---
--- Shared by ActivatedAbilityStealAbilityBehavior (steal an ability off a target) and
--- ActivatedAbilityInvokeAbilityBehavior's "chooseClassAbility" mode (borrow an ability
--- off your own class/subclass level lists).
---
--- Sizing note: GameHud:ModalDialog consumes options.width/options.height for the dialog
--- FRAME and builds our content panel with no size of its own, so it auto-sizes to its
--- content. Percentage widths inside it therefore collapse -- the rows and the scroll
--- region use concrete widths, matching the pattern in AbilitySummon's squad dialog.
---
--- @param choices ActivatedAbility[] The abilities to offer.
--- @param dialogOptions nil|{title: nil|string, buttonText: nil|string, emptyText: nil|string, detailText: nil|fun(ability: ActivatedAbility):nil|string}
--- @param casterToken nil|CharacterToken Whose perspective ability tooltips render from.
--- @return nil|ActivatedAbility
function ActivatedAbility.ShowAbilityChoiceDialog(choices, dialogOptions, casterToken)
	dialogOptions = dialogOptions or {}

	local chosenOption = nil
	local canceled = false
	local finished = false

	--Nothing to choose from: say why rather than showing an empty box.
	if #choices == 0 then
		gamehud:ModalDialog{
			title = dialogOptions.title or "Choose an Ability",
			buttons = {
				{
					text = "Close",
					escapeActivates = true,
					click = function()
						finished = true
					end,
				},
			},
			width = 560,
			height = 280,
			flow = "vertical",
			children = {
				gui.Label{
					classes = {"modalMessage"},
					text = dialogOptions.emptyText or "There are no abilities available to choose from.",
					width = 480,
					height = "auto",
					halign = "center",
					valign = "center",
				},
			},
		}

		while not finished do
			coroutine.yield(0.1)
		end

		return nil
	end

	local optionPanels = {}

	for i,option in ipairs(choices) do
		local detail = nil
		if dialogOptions.detailText ~= nil then
			detail = dialogOptions.detailText(option)
		end

		local panel = gui.Panel{
			classes = {"abilityOption"},
			data = {
				ability = option,
			},
			gui.Label{
				classes = {"abilityOptionName"},
				text = option.name,
			},
			gui.Label{
				classes = {"abilityOptionDetail", cond(detail == nil or detail == "", "collapsed")},
				text = detail or "",
			},
			press = function(element)
				for _,p in ipairs(optionPanels) do
					p:SetClass("selected", p == element)
				end

				chosenOption = choices[i]
			end,
			hover = function(element)
				element.tooltip = CreateAbilityTooltip(option, {
					token = casterToken,
					halign = "right",
					width = 500,
					pad = 8,
				})
			end,
		}

		if chosenOption == nil then
			panel:SetClass("selected", true)
			chosenOption = option
		end

		optionPanels[#optionPanels+1] = panel
	end

	gamehud:ModalDialog{
		title = dialogOptions.title or "Choose an Ability",
		buttons = {
			{
				text = dialogOptions.buttonText or "Choose",
				click = function()
					finished = true
				end,
			},
			{
				text = "Cancel",
				escapeActivates = true,
				click = function()
					finished = true
					canceled = true
				end,
			},
		},

		styles = ThemeEngine.MergeTokens{
			{
				selectors = {"abilityOption"},
				width = 496,
				height = 34,
				flow = "horizontal",
				halign = "center",
				valign = "top",
				vmargin = 2,
				hpad = 12,
				borderBox = true,
				bgimage = true,
				bgcolor = "clear",
			},
			{ selectors = {"abilityOption","hover"},    bgcolor = "@bgAlt" },
			{ selectors = {"abilityOption","selected"}, bgcolor = "@bgInverse" },

			{
				selectors = {"abilityOptionName"},
				width = "60%",
				height = "auto",
				valign = "center",
				halign = "left",
				textAlignment = "left",
				fontSize = 18,
				color = "@fg",
			},
			{ selectors = {"abilityOptionName","parent:selected"}, color = "@fgInverse" },

			{
				selectors = {"abilityOptionDetail"},
				width = "40%",
				height = "auto",
				valign = "center",
				halign = "right",
				textAlignment = "right",
				fontSize = 14,
				color = "@fgMuted",
			},
			{ selectors = {"abilityOptionDetail","parent:selected"}, color = "@fgInverse" },
		},

		width = 560,
		height = 560,
		flow = "vertical",

		children = {
			gui.Panel{
				flow = "vertical",
				vscroll = true,
				width = 520,
				height = 400,
				halign = "center",
				valign = "top",
				children = optionPanels,
			},
		}
	}

	while not finished do
		coroutine.yield(0.1)
	end

	if canceled then
		return nil
	end

	return chosenOption
end

local g_lookupSymbols = {
	datatype = function(c)
		return "ability"
	end,

	debuginfo = function(c)
		return string.format("ability: %s", c.name)
	end,

	name = function(c)
		return c.name
	end,

    keywords = function(c)

        local result = StringSet.new()
        for keyword,_ in pairs(c.keywords) do
            result:Add(string.lower(keyword))
        end
        return result
    end,

	action = function(c)
		local cost = c:ActionResource()
		if cost == nil then
			return "None"
		end

		local resourceTable = dmhub.GetTable("characterResources") or {}
		local resourceInfo = resourceTable[cost]
		if resourceInfo ~= nil then
			return resourceInfo.name
		end

		return cost
	end,

	self = function(c)
		return c
	end,

	spell = function(c)
		return c.isSpell
	end,

	level = function(c)
		return c:try_get("level", 0)
	end,

    freestrike = function(c)
        return c.categorization == "Basic Attack"
    end,

    usableasfreestrike = function(c)
        return c.categorization == "Basic Attack" or c:HasProperty("useasstrike")
    end,

    usableassignatureability = function(c)
        return c.categorization == "Basic Attack" or c.categorization == "Signature Ability" or c:HasProperty("useasstrike") or c:HasProperty("useassignature")
    end,

	remainhidden = function(c)
		return c:try_get("remainHidden", false)
	end,

	cantrip = function(c)
		return c.typeName == "Spell" and c:try_get("level", 0) == 0
	end,

	school = function(c)
		return c:try_get("school")
	end,

	numberoftargets = function(c)
		return tonumber(c.numTargets)
	end,


	range = function(c)
		return c:GetRange()
	end,

	damagetypes = function(c)
		return c:GetDamageTypesSet()
	end,

	weaponattack = function(c)
		if c.isSpell then
			return false
		end

		for _,behavior in ipairs(c.behaviors) do
			if behavior.typeName == "ActivatedAbilityAttackBehavior" then
				return true
			end
		end
	end,

	hasattack = function(c)
		return c:HasAttack()
	end,

	hasheal = function(c)
		for _,behavior in ipairs(c.behaviors) do
			if behavior.typeName == "ActivatedAbilityHealBehavior" then
				return true
			end
		end
		return false
	end,

	attack = function(c)
		for _,behavior in ipairs(c.behaviors) do
			if behavior.typeName == "ActivatedAbilityAttackBehavior" then
				return GenerateSymbols(behavior:GetAttack(c, nil, {}))
			end
		end

		return nil
	end,

	inflicts = function(c)
		return function(condition)
			--confirm this is a valid condition
			if CharacterCondition.conditionsByName[condition] == nil then
				return false
			end

			local conditionPattern = string.format("\\b%s\\b", string.lower(condition))
			for _,behavior in ipairs(c.behaviors) do
				if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
					if behavior.tiers ~= nil then
						for _, tier in ipairs(behavior.tiers) do
							local tierText = string.lower(tier)
							if regex.MatchGroups(tierText, conditionPattern) ~= nil then
								return true
							end
						end
					end
				elseif behavior.typeName == "ActivatedAbilityDrawSteelCommandBehavior" then
					if behavior.rule ~= nil then
						local ruleText = string.lower(behavior.rule)
						if regex.MatchGroups(ruleText, conditionPattern) ~= nil then
							return true
						end
					end
				end
			end
			return false
		end
	end,

    powerrollusesmight = function(c)
        for _,behavior in ipairs(c.behaviors) do
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                local roll = string.lower(behavior:try_get("roll", ""))
                if string.find(roll, "might") then
                    return true
                end
            end
        end
    end,

    powerrollusesagility = function(c)
        for _,behavior in ipairs(c.behaviors) do
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                local roll = string.lower(behavior:try_get("roll", ""))
                if string.find(roll, "agility") then
                    return true
                end
            end
        end
    end,

    --The following symbols are only populated on candidate abilities harvested from a
    --class/subclass level list (see AbilityInvokeAbility's "chooseClassAbility" mode).
    --On any other ability they read as their neutral defaults.
    classlevel = function(c)
        return c:try_get("_tmp_classLevel", 0)
    end,

    levelsabove = function(c)
        return c:try_get("_tmp_levelsAbove", 0)
    end,

    class = function(c)
        return c:try_get("_tmp_className", "")
    end,

    known = function(c)
        return c:try_get("_tmp_abilityKnown", false)
    end,

    prerequisitesmet = function(c)
        return c:try_get("_tmp_prerequisitesMet", true)
    end,
}

local g_helpCasting = {
	charges = {
		name = "Charges",
		type = "number",
		desc = "When using an ability that has charges, and allows the user to use multiple charges at once, this is the number of charges used. ",
		examples = {"charges", "1d6 + 2*charges"},
	},
	mode = {
		name = "Mode",
		type = "number",
		desc = "When using an ability that has multiple modes, this is the number of the mode the player chose when using the ability. You can set an ability up with modes on the ability's property page. Mode will be equal to 1 if the player chose the first mode, 2 for the second mode, and so forth. Mode is always 1 for abilities that don't have multiple modes.",
	},
	cast = {
		name = "Cast",
		type = "spellcast",
		desc = "Information about what has happened while casting this spell.",
	},
	invoker = {
		name = "Invoker",
		type = "creature",
		desc = "The creature that caused this ability to be invoked. Only valid for abilities invoked from another ability.",
	},
	parenttarget = {
		name = "Parent Target",
		type = "creature",
		desc = "The target from the parent ability paired with this invocation. Only valid for abilities invoked from another ability.",
	},
}

local g_helpSymbols = {
	__name = "ability",
	__sampleFields = {"level"},


	name = {
		name = "Name",
		type = "text",
		desc = "The name of the ability.",
		examples = {"Name is Wild Shape"},
	},

	action = {
		name = "Action",
		type = "text",
		desc = "The name of the action that this ability consumes.",
		examples = {"Action is Standard Action"},
	},

	spell = {
		name = "Spell",
		type = "boolean",
		desc = "True for abilities that are spells. False for other types of abilities.",
	},

    freestrike = {
        name = "Free Strike",
        type = "boolean",
        desc = "Whether this is a free strike.",
    },

    usableasfreestrike = {
        name = "Usable as Free Strike",
        type = "boolean",
        desc = "Whether this ability can be used as a free strike.",
    },

    usableassignatureability = {
        name = "Usable as Signature Ability",
        type = "boolean",
        desc = "Whether this ability can be used as a signature ability.",
    },

	remainhidden = {
		name = "Remain Hidden",
		type = "boolean",
		desc = "Whether creature should remain hidden when using this ability.",
	},

	level = {
		name = "Level",
		type = "number",
		desc = "The level of the spell. 0 for abilities that are not spells.",
	},

    keywords = {
        name = "Keywords",
        type = "set",
        desc = "The keywords the ability has",
        examples = {"Ability.Keywords Has 'Fire'"},
    },

	numberoftargets = {
		name = "Number of Targets",
		type = "number",
		desc = "The number of targets this ability targets. Nothing if the number of targets varies.",
	},

	weaponattack = {
		name = "Weapon Attack",
		type = "boolean",
		desc = "True for abilities that include a weapon attack. All attacks are either weapon attacks or spell attacks.",
		seealso = {"Spell", "Has Attack"},
	},

	hasattack = {
		name = "Has Attack",
		type = "boolean",
		desc = "True for abilities that include an attack.",
	},

	hasheal = {
		name = "Has Heal",
		type = "boolean",
		desc = "True for abilities that include healing.",
	},

	attack = {
		name = "Attack",
		type = "attack",
		desc = "The attack this ability uses. Only available if Has Attack is true.",
	},

	range = {
		name = "Range",
		type = "number",
		desc = "The range of this ability, in feet.",
	},

	damagetypes = {
		name = "Damage Types",
		type = "set",
		desc = "The set of damage types this ability can inflict. Is empty for abilities that inflict no damage.",
		examples = {'Ability.Damage Types Has "Fire"'},
	},

	inflicts = {
		name = "Inflicts",
		type = "function",
		desc = "Returns whether this ability inflicts the provided condition",
		examples = {'Ability.Inflicts("Frightened")'},
	},

    powerrollusesmight = {
        name = "Power Roll Uses Might",
        type = "boolean",
        desc = "Whether the power roll for this ability uses might. Only valid for abilities with a power roll behavior.",
    },

    powerrollusesagility = {
        name = "Power Roll Uses Agility",
        type = "boolean",
        desc = "Whether the power roll for this ability uses agility. Only valid for abilities with a power roll behavior.",
    },

    classlevel = {
        name = "Class Level",
        type = "number",
        desc = "For an ability offered by a class or subclass level list, the level that offers it. Zero for any other ability.",
        examples = {"Class Level = 5"},
    },

    levelsabove = {
        name = "Levels Above",
        type = "number",
        desc = "For an ability offered by a class or subclass level list, how far above the character's level in that class it is offered. 1 means it could be learned one level from now, 0 or less means it is already available.",
        examples = {"Levels Above = 1", "Levels Above <= 0"},
    },

    class = {
        name = "Class",
        type = "text",
        desc = "For an ability offered by a class or subclass level list, the name of the class or subclass offering it. Empty for any other ability.",
        examples = {'Class is "Tactician"'},
    },

    known = {
        name = "Known",
        type = "boolean",
        desc = "For an ability offered by a class or subclass level list, whether the character already has this ability.",
        examples = {"not Known"},
    },

    prerequisitesmet = {
        name = "Prerequisites Met",
        type = "boolean",
        desc = "For an ability offered by a class or subclass level list, whether the character meets the prerequisites of the feature that grants it. True for any other ability.",
    },
}

ActivatedAbility.lookupSymbols = g_lookupSymbols
ActivatedAbility.helpCasting = g_helpCasting
ActivatedAbility.helpSymbols = g_helpSymbols

dmhub.RegisterEventHandler("refreshTables", function(keys)
	if keys ~= nil and (not keys[CustomFieldCollection.tableName]) then
		return
	end

	local table = dmhub.GetTable(CustomFieldCollection.tableName) or {}

    local customFields = table["spells"]
	if customFields == nil then
		return
	end

	ActivatedAbility.lookupSymbols = shallow_copy_table(g_lookupSymbols)
	ActivatedAbility.helpSymbols = shallow_copy_table(g_helpSymbols)

	for k,v in pairs(customFields.fields) do
		local symbol = v:SymbolName()

		printf("Spell Custom Symbol: %s", symbol)

		ActivatedAbility.lookupSymbols[symbol] = function(c)
			local customFields = c:try_get("customFields")
			if customFields == nil then
				return v.default
			end

			return customFields:try_get(k, v.default)
		end

		local documentation = v.documentation
		if documentation == nil or documentation == "" then
			documentation = string.format("The %s custom field", v.name)
		end
		ActivatedAbility.helpSymbols[symbol] = {
			name = v.name,
			type = "number",
			desc = documentation,
		}
	end
end)

--- Cancels every cast THIS client is running. Sets the abort flag on each live
--- cast coroutine so CastCoroutine breaks at the next behavior boundary and
--- unwinds through FinishCast (which marks the chat message "aborted"), and
--- clears any unsubmitted dice preview. A cast waiting on another client (a roll
--- it asked someone else for) would not reach that boundary until they answered,
--- so its roll requests are withdrawn, which ends the wait on both sides. A cast
--- still parked somewhere after FORCE_CLOSE_CANCELLED_CAST_SECONDS is force-closed.
--- Nothing is undone: Revert Turn restores the board afterwards, a won fight
--- (Encounter of the Week) just ends. Each client must call it for its own casts.
--- @param reason string for the log
--- @return integer cancelled how many casts were told to stop
function ActivatedAbility.CancelAllCasts(reason)
    local cancelled = 0
    for co, info in pairs(ActivatedAbility.coroutineStorage) do
        if coroutine.status(co) ~= "dead" and info.options ~= nil then
            info.options.abort = true
            info.options.stopProcessing = true
            cancelled = cancelled + 1
        end
    end
    WithdrawCastActionRequests()
    dmhub.CancelCurrentRoll()

    if cancelled > 0 then
        printf("CASTCANCEL:: %s: cancelled %d cast(s)", tostring(reason), cancelled)
        dmhub.Schedule(FORCE_CLOSE_CANCELLED_CAST_SECONDS, function()
            if mod.unloaded then
                return
            end
            ActivatedAbility.ForceCloseCancelledCasts()
        end)
    end
    return cancelled
end

--Reset-turn / backup-restore teardown. Fires on every client whenever a
--minor- backupid lands (CombatCheckpoint.Restore).
dmhub.RegisterEventHandler("restoreFromBackup", function()
    ActivatedAbility.CancelAllCasts("restore from backup")
end)

--- The "Applied by ..." line recorded on an ongoing effect an ability applies. An
--- ability flagged environmentalSource (a zone or trap effect) names itself, since
--- its caster is just the creature it landed on; otherwise it names the caster.
--- @param ability ActivatedAbility
--- @param casterToken CharacterToken
--- @return string
function ActivatedAbility.DescribeEffectSource(ability, casterToken)
    if ability:try_get("environmentalSource", false) then
        return string.format("Applied by <b>%s</b>", ability.name)
    end
    return string.format("Applied by %s's <b>%s</b> ability", creature.GetTokenDescription(casterToken), ability.name)
end

----------------------------------------------------------------------------
-- Block Editor blocks (DMHub Utils/BlockBehaviors.lua) for the behaviours
-- declared in this file. Fields a block does not show are kept as saved.
----------------------------------------------------------------------------

--- The effect slot of the "Apply an effect" and "End one ongoing effect" blocks. Over a
--- thousand effects, so a search with a scrolling list, status effects first, as
--- the character panel's Add Condition menu groups them.
--- @return BlockSlot
local function BlockEffectSlot()
    return {
        kind = "choice",
        default = "",
        search = true,
        options = Block.TableOptions("characterOngoingEffects", nil, {
            { name = "Status effects", test = function(row) return rawget(row, "statusEffect") == true end },
            { name = "Other effects" },
        }),
    }
end

--- The duration choices of an "Apply an effect" block: the game's own
--- duration options, in the words a game system gives them in a sentence
--- (Block.DurationWords), or the option's own name.
--- @return {id: string, text: string}[]
local function BlockDurations()
    local result = {}
    for _, option in ipairs(CharacterOngoingEffect.durationOptions or {}) do
        result[#result + 1] = { id = option.id, text = Block.DurationWords[option.id] or string.lower(option.text) }
    end
    return result
end

Block.RegisterBehaviorBlock{
    id = "ability.applyeffect",
    family = "step",
    group = "effects",
    label = "Apply an effect",
    desc = "One of the compendium's ongoing effects: burning, hexed, a buff...",
    sentence = { "Apply ", { slot = "effect" }, " to ", { slot = "who" }, " ", { slot = "duration" } },
    slots = {
        effect = BlockEffectSlot(),
        who = Block.WhoSlot(),
        duration = { kind = "choice", default = "eoe", options = BlockDurations },
    },
    fits = { "step" },
    order = 60,
    claims = { "ActivatedAbilityApplyOngoingEffectBehavior" },
    accept = function(behavior)
        --an effect chosen by a formula has no single effect to show.
        return rawget(behavior, "ongoingEffectSource") ~= "formula"
    end,
    fields = {
        effect = { field = "ongoingEffect", default = "" },
        who = Block.WhoField(),
        duration = {
            read = function(behavior)
                local duration = rawget(behavior, "duration")
                if duration == nil then
                    return "indefinite"
                elseif duration == 0 then
                    return "turn"
                elseif type(duration) == "number" then
                    return rawget(behavior, "durationUntilEndOfTurn") and "rounds_end_turn" or "rounds"
                end
                return tostring(duration)
            end,
            write = function(behavior, value)
                if value == "turn" then
                    behavior.duration = 0
                elseif value == "rounds" or value == "rounds_end_turn" then
                    local rounds = tonumber(rawget(behavior, "duration"))
                    behavior.duration = (rounds ~= nil and rounds > 0) and rounds or 1
                    behavior.durationUntilEndOfTurn = value == "rounds_end_turn"
                elseif value == "indefinite" then
                    behavior.duration = nil
                else
                    behavior.duration = value
                end
            end,
        },
    },
}

Block.RegisterBehaviorBlock{
    id = "ability.removeeffect",
    family = "step",
    group = "effects",
    label = "End one ongoing effect",
    desc = "Remove one named ongoing effect from the targets. To end conditions, or every effect, use End conditions or effects.",
    search = "remove lose dispel",
    sentence = { "End ", { slot = "effect" }, " on ", { slot = "who" } },
    slots = {
        effect = BlockEffectSlot(),
        who = Block.WhoSlot(),
    },
    fits = { "step" },
    order = 66,
    claims = { "ActivatedAbilityRemoveOngoingEffectBehavior" },
    --one that asks for a saving throw first opens as an Advanced block.
    accept = function(behavior)
        local dc = Block.FieldValue(behavior, "dc")
        return dc == nil or dc == "none"
    end,
    fields = {
        effect = { field = "ongoingEffectid", default = "" },
        who = Block.WhoField(),
    },
}

Block.RegisterBehaviorBlock{
    id = "ability.heal",
    family = "step",
    group = "help",
    label = "Heal",
    desc = "The target regains hit points.",
    search = "hit points regain recover restore healing",
    sentence = { "Heal ", { slot = "who" }, " for ", { slot = "amount" }, "." },
    slots = {
        who = Block.WhoSlot(),
        amount = { kind = "formula", style = "formula", default = "1", amount = true, dice = true, names = { "Cast.Damage Dealt" }, title = "Healing", help = "How many hit points each target regains.", who = "Worked out for you, the creature using the ability: a plain stat is yours, Target.<stat> is the target's." },
    },
    fits = { "step" },
    order = 200,
    claims = { "ActivatedAbilityHealBehavior" },
    fields = {
        who = Block.WhoField(),
        amount = { field = "roll" },
    },
}
