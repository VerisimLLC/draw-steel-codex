local mod = dmhub.GetModLoading()


--this resets the game rules, allowing us to start from scratch and define our system.
GameSystem.ClearRules()

--- Help lines the Block Editor shows under Draw Steel formula boxes, saying whose
--- numbers a plain name reads. Kept here so every Draw Steel file can read them as it loads.
--- @class DSBlockWords
--- @field formulaWho string a formula box's "Who:" line
--- @field forcedDistanceWho string the same, for a forced movement distance (it reads the target's Stability)
DSBlockWords = {
	formulaWho = "Subject is the creature casting the ability: Might is the casters might, Target.Stamina is the target's.",
	forcedDistanceWho = "Subject is the creature casting the ability: Might is the casters might, Target.Stability is the target's.",
}

--what this game system calls things.
GameSystem.HitpointsName = "Stamina"
GameSystem.AttributeName = "Characteristic"
GameSystem.AttributeNamePlural = "Characteristics"
GameSystem.SkillName = "Skill"
GameSystem.SkillNamePlural = "Skills"
GameSystem.SavingThrowName = "Resistance"
GameSystem.SavingThrowRollName = "Reactive Test"
GameSystem.SavingThrowNamePlural = "Resistances"

GameSystem.BackgroundName = "Career"
GameSystem.BackgroundNamePlural = "Careers"
GameSystem.RaceName = "Ancestry"
GameSystem.RaceNamePlural = "Ancestries"
GameSystem.RacesHaveHeights = false
GameSystem.CRName = "LVL"
GameSystem.ChallengeName = "Level"
GameSystem.ChallengeRatingName = "Level"

--what the basic rolls look like in our system.
GameSystem.BaseAttackRoll = "2d10"
GameSystem.BaseSkillRoll = "2d10"
GameSystem.BaseSavingThrowRoll = "2d10"
GameSystem.FlatRoll = "2d10"

--do critical hits modify damage in this game system?
GameSystem.CriticalHitsModifyDamage = false

--start of round is an important trigger.
GameSystem.HaveBeginRoundTrigger = true

--This being true makes boons combine for rolls.
GameSystem.CombineNegativesForRolls = true

GameSystem.UseBoons = true

GameSystem.AllowBoonsForRoll = function(options)
	if options.type == nil then
		return false
	end

	--can use options.type to query the roll type in here if we want to allow boons for a roll.
	return string.find(options.type, "power_roll") ~= nil
end

GameSystem.ApplyBoons = function(roll, boons)
    if boons == 0 then
        return roll
    end

    local rollInfo = dmhub.ParseRoll(roll)
    if rollInfo == nil then
        return roll
    end

    local baseBoons = (rollInfo.boons or 0) - (rollInfo.banes or 0)
    local newBoons = baseBoons + boons
    rollInfo.boons = nil
    rollInfo.banes = nil

    if newBoons > 0 then
        rollInfo.boons = newBoons
    elseif newBoons < 0 then
        rollInfo.banes = -newBoons
    end

    return dmhub.RollToString(rollInfo)
end

--- Returns a StringSet of the die sizes (e.g. "d3", "d6") actually rolled to
--- produce a damage roll, so triggers can key off a specific die rather than
--- just "any dice were rolled". rollStr should already be fully resolved (no
--- outstanding GoblinScript symbols), matching the roll text handed to the
--- roll dialog. Empty for flat/fixed damage.
function GameSystem.GetDamageDiceInRoll(rollStr)
    local result = StringSet.new{}
    if rollStr == nil or rollStr == "" then
        return result
    end

    local ok, rollInfo = pcall(dmhub.ParseRoll, rollStr)
    if ok and rollInfo ~= nil and rollInfo.categories ~= nil then
        for _,category in pairs(rollInfo.categories) do
            for _,group in ipairs(category.groups or {}) do
                if group.numFaces ~= nil then
                    result:Add(string.format("d%d", group.numFaces))
                end
            end
        end
    end

    return result
end

GameSystem.CalculateDeathSavingThrowRoll = function(creature)
    return "1d20"
end

CharacterAttribute.baseValue = 0

--This controls the calculation for the modifier of an attribute. e.g. an attribute of 17 gives a modifier of +3
GameSystem.CalculateAttributeModifier = function(attributeInfo, attributeValue)
    return attributeValue
end

--how initiative is controlled!
GameSystem.BaseInitiativeRoll = "1d20"
GameSystem.LowerInitiativeIsFaster = true

--how the initiative modifier is calculated. Important: If you remove dexterity then also change this!
GameSystem.CalculateInitiativeModifier = function(creature)
	return creature:GetAttribute('dex'):Modifier()
end

--how do we describe an attack?
GameSystem.DescribeAttack = function(ranged, offhand, hit, reach, damage, propertyDescription)
	return string.format("%s%s: %s, %s damage.%s", cond(ranged, "Ranged Attack", "Melee Attack"), offhand, reach, damage, propertyDescription)
end

--This calculates which attribute is used to add its modifier for bonus damage
--to an attack. It should return something like 'str', 'dex', etc, nil to not
--apply any bonus. It can also return a number and that amount will be used.
--
--If it does return an attribute, that attribute can be overridden by modifiers
--that override the attribute type to use.
--
--options is in this format: { melee: true/false }
GameSystem.CalculateAttackBonus = function(creature, weapon, options)
	local attrid = 'str'
	if (weapon:HasProperty('finesse') and creature:GetAttribute('dex'):Modifier() > creature:GetAttribute('str'):Modifier()) or ((not options.melee) and not weapon:HasProperty('thrown')) then
		attrid = 'dex'
	end

    return attrid
end

--the base/default armor class.
GameSystem.BaseArmorClass = 0

--the attribute that modifies armor class.
GameSystem.ArmorClassModifierAttrId = false


--This calculates the bonus damage for an attack with a weapon.
--It can use the bonus from the attribute for the attack bonus (hit bonus)
--by just returning options.attackBonus. Otherwise it can return any
--number.
--
--We can check weapon properties for builtin weapon properties by going e.g. weapon:HasProperty("thrown")
GameSystem.CalculateDamageBonus = function(creature, weapon, options)
    return options.attackBonus
end



--the basic action resources every creature has.
function GameSystem.BaseCreatureResources(creature)
    local result = {
		standardAction = 1,
		movementAction = 1,
		bonusAction = 1,
		reaction = 1,
    }

	if #creature.innateLegendaryActions > 0 and CharacterResource.legendaryAction ~= "none" then
		--creatures with legendary actions get three legendary actions each round.
		result[CharacterResource.legendaryAction] = 3
	end

	return result
end

--the maximum level a spell can be.
GameSystem.maxSpellLevel = 9

GameSystem.spellSlotsTable = {
	{ 2 }, -- level 1
	{ 3 }, -- level 2
	{ 4, 2 }, -- level 3
	{ 4, 3,}, -- level 4
	{ 4, 3, 2 }, -- level 5
	{ 4, 3, 3 }, -- level 6
	{ 4, 3, 3, 1 }, -- level 7
	{ 4, 3, 3, 2 }, -- level 8
	{ 4, 3, 3, 3, 1 }, -- level 9
	{ 4, 3, 3, 3, 2 }, -- level 10
	{ 4, 3, 3, 3, 2, 1 }, -- level 11
	{ 4, 3, 3, 3, 2, 1 }, -- level 12
	{ 4, 3, 3, 3, 2, 1, 1 }, -- level 13
	{ 4, 3, 3, 3, 2, 1, 1 }, -- level 14
	{ 4, 3, 3, 3, 2, 1, 1, 1 }, -- level 15
	{ 4, 3, 3, 3, 2, 1, 1, 1 }, -- level 16
	{ 4, 3, 3, 3, 2, 1, 1, 1, 1 }, -- level 17
	{ 4, 3, 3, 3, 3, 1, 1, 1, 1 }, -- level 18
	{ 4, 3, 3, 3, 3, 2, 1, 1, 1 }, -- level 19
	{ 4, 3, 3, 3, 3, 2, 2, 1, 1 }, -- level 20
}

--this determines what the first level spell slot is. It should match exactly the name in the resources for the first level
--spell slot. Subsequent spell slots will be determined based on resources that improve from that.
GameSystem.firstLevelSpellSlotName = "Spell Slot (level 1)"

local g_RegisterAttribute = GameSystem.RegisterAttribute

GameSystem.AttributeByFirstLetter = {}

function GameSystem.RegisterAttribute(info)
    g_RegisterAttribute(info)

    if mod.unloaded then
        return
    end

    GameSystem.AttributeByFirstLetter[string.sub(string.lower(info.id), 1, 1)] = info.id
end

--the attributes available in our system.
GameSystem.RegisterAttribute{
	id = "mgt",
	description = "Might",
	order = 10,
}


GameSystem.RegisterAttribute{
	id = "agl",
	description = "Agility",
	order = 20,
}

GameSystem.RegisterAttribute{
	id = "rea",
	description = "Reason",
	order = 40,
}

GameSystem.RegisterAttribute{
	id = "inu",
	description = "Intuition",
	order = 50,
}

GameSystem.RegisterAttribute{
	id = "prs",
	description = "Presence",
	order = 60,
}

GameSystem.RegisterSavingThrow{
	id = "mgt",
	attrid = "mgt",
	description = "Might",
	order = 10,
}

GameSystem.RegisterSavingThrow{
	id = "agl",
	attrid = "agl",
	description = "Agility",
	order = 20,
}

GameSystem.RegisterSavingThrow{
	id = "rea",
	attrid = "rea",
	description = "Reason",
	order = 40,
}

GameSystem.RegisterSavingThrow{
	id = "inu",
	attrid = "inu",
	description = "Intuition",
	order = 50,
}

GameSystem.RegisterSavingThrow{
	id = "prs",
	attrid = "prs",
	description = "Presence",
	order = 60,
}


--this calculates the saving throw modifier for a saving throw.
--savingThrowInfo: the table given to RegisterSavingThrow. Note that you can add whatever information
--                 you need to RegisterSavingThrow to ensure you can calculate the saving throw modifier.
GameSystem.CalculateSavingThrowModifier = function(creature, savingThrowInfo, proficiencyLevel)
    local attributeModifier = creature:GetAttribute(savingThrowInfo.attrid):Modifier()
    local proficiencyBonus = GameSystem.CalculateProficiencyBonus(creature, proficiencyLevel)

    return attributeModifier + proficiencyBonus
end

GameSystem.RegisterApplyToTargets{
	id = "all_creatures",
	text = "All Creatures in Combat",
}

--apply the behavior to the caster's mentor (for retainer abilities).
--Resolves to an empty target list if the caster has no mentor on the map.
GameSystem.RegisterApplyToTargets{
	id = "caster_mentor",
	text = "Caster's Mentor",
	resolve = function(ability, casterToken, targets, options)
		local result = {}
		if casterToken == nil or (not casterToken.valid) or casterToken.properties == nil then
			return result
		end

		--GetMentor returns the mentor's creature properties. Guard with pcall
		--since not every creature type is guaranteed to have the method.
		local mentor = nil
		pcall(function() mentor = casterToken.properties:GetMentor() end)
		if mentor == nil then
			return result
		end

		local mentorToken = dmhub.LookupToken(mentor)
		if mentorToken ~= nil and mentorToken.valid then
			result[#result+1] = { token = mentorToken }
		end

		return result
	end,
}

--The creature that has the caster grabbed (Escape Grab's tier-2 free strike is
--cast by the grabber, not the escapee). Uses the same lookup as the GoblinScript
--ConditionCaster("Grabbed"), so formulas and this target list agree. Empty when
--the caster is not grabbed or the grabber is no longer on the map.
GameSystem.RegisterApplyToTargets{
	id = "caster_grabber",
	text = "Creature Grabbing the Caster",
	resolve = function(ability, casterToken, targets, options)
		local result = {}
		if casterToken == nil or (not casterToken.valid) or casterToken.properties == nil then
			return result
		end

		local grabber = nil
		pcall(function()
			grabber = creature.lookupSymbols.conditioncaster(casterToken.properties)("Grabbed")
		end)
		if grabber == nil then
			return result
		end

		local grabberToken = dmhub.LookupToken(grabber)
		if grabberToken ~= nil and grabberToken.valid and grabberToken.charid ~= casterToken.charid then
			result[#result+1] = { token = grabberToken }
		end

		return result
	end,
}

--The trigger subject, like "Trigger Subject". But if the subject is a minion
--whose token is already gone (its death confirmed and the token removed), it
--resolves to a living member of the same squad instead. Minions share one
--Stamina pool, so damage to any member lands in it -- e.g. Mark's extra
--damage after the marked minion died still hurts the squad.
GameSystem.RegisterApplyToTargets{
	id = "subject_or_squad",
	text = "Trigger Subject (or its Squad)",
	resolve = function(ability, casterToken, targets, options)
		local result = {}
		local subject = options.symbols ~= nil and options.symbols.subject or nil
		if type(subject) == "function" then
			subject = subject("self")
		end
		if subject == nil then
			return result
		end

		local subjectToken = dmhub.LookupToken(subject)
		if subjectToken ~= nil and subjectToken.valid then
			result[#result+1] = { token = subjectToken }
			return result
		end

		local squad = nil
		pcall(function()
			if subject.minion then
				squad = subject:MinionSquad()
			end
		end)
		if squad == nil then
			return result
		end

		for _,tok in ipairs(dmhub.GetTokens{ haveProperties = true }) do
			if tok.valid and tok.properties.minion and tok.properties:MinionSquad() == squad
				and (not tok.properties.minionDead) and (not tok.properties:IsDead()) then
				result[#result+1] = { token = tok }
				return result
			end
		end

		return result
	end,
}

--when casting a spell, this is our set of 'target lists' who have different outcomes to what has happened in the spell so far.
--it might include lists of creatures who have been hit, made a save, failed a save, been critically hit, etc.
GameSystem.RegisterApplyToTargets{
	--This represents any creatures hit by an attack roll OR a damage effect.
	--It has built-in references, so not recommended to remove.
	--
	--it is also currently the only way to get a list of creatures hit by a contested attack roll.
	id = "hit_targets",
	text = "Targets Hit",
	attack_hit = true,
}

GameSystem.RegisterApplyToTargets{
	--This represents any creature that failed any kind of check.
	--It has built-in references, so not recommended to remove.
	id = "failed_save_targets",
	text = "Targets Who Failed Check",
}

GameSystem.RegisterApplyToTargets{
	--This represents any creature that passed any kind of check.
	--It has built-in references, so not recommended to remove.
	id = "passed_save_targets",
	text = "Targets Who Didn't Fail Check",
	inverse = "failed_save_targets",
}

--a creature that was hit critically.
GameSystem.RegisterApplyToTargets{
	id = "hit_targets_crit",
	text = "Targets Hit Critically",
}

GameSystem.RegisterApplyToTargets{
	id = "failed_save",
	text = "Targets Who Failed Saving Throw",
}

GameSystem.RegisterApplyToTargets{
	id = "passed_save",
	text = "Targets Who Passed Saving Throw",
}

GameSystem.RegisterRollType("attack",
    function(rollRules, armorClass)
        rollRules.lowerIsBetter = false

        --for systems that have the 'degree of success' increase or decrease when getting e.g. a nat20 or nat1, use this
        --to change the degree of success or failure. Don't use fumbleRoll or criticalRoll if you do this.
        rollRules.changeOutcomeOnCriticalRoll = 0
        rollRules.changeOutcomeOnFumbleRoll = 0

        rollRules:AddOutcome{
            outcome = "Miss",
            color = "#ff0000",
			fumbleRoll = true, --this will be chosen automatically on a 'fumble' roll (normally a nat1)
            degree = 1,
            failure = true,
        }

        rollRules:AddOutcome{
            value = armorClass,
            outcome = "Hit",
            color = "#00ff00",
            degree = 1,
            success = true,
        }

        rollRules:AddOutcome{
            value = 999, --this value is too high to get under normal circumstances, only available with a nat20.
            criticalRoll = true, --this will be chosen automatically on a 'critical' roll (normally a nat20)
            outcome = "Critical",
            color = "#00ff00",
            degree = 2,
            success = true,
			applyto = {"hit_targets_crit"},
        }
    end
)

GameSystem.RegisterRollType("attribute",
    function(rollRules, dc)
        rollRules.lowerIsBetter = false

        rollRules:AddOutcome{
            outcome = "Failure",
            color = "#ff0000",
            degree = 1,
            failure = true,
        }

        rollRules:AddOutcome{
            value = dc,
            outcome = "Success",
            color = "#00ff00",
            degree = 1,
            success = true,
        }
    end
)

GameSystem.RegisterRollType("skill",
    function(rollRules, dc)
        rollRules.lowerIsBetter = false

        rollRules:AddOutcome{
            outcome = "Failure",
            color = "#ff0000",
            degree = 1,
            failure = true,
        }

        rollRules:AddOutcome{
            value = dc,
            outcome = "Success",
            color = "#00ff00",
            degree = 1,
            success = true,
        }
    end
)

GameSystem.RegisterRollType("save",
    function(rollRules, dc)
        rollRules.lowerIsBetter = false

        rollRules:AddOutcome{
            outcome = "Failure",
            color = "#ff0000",
            degree = 1,
            failure = true,
			applyto = {"failed_save"},
        }

        rollRules:AddOutcome{
            value = dc,
            outcome = "Success",
            color = "#00ff00",
            degree = 1,
            success = true,
			applyto = {"passed_save"},
        }
    end
)

GameSystem.RegisterRollType("deathsave",
    function(rollRules)
        rollRules.lowerIsBetter = false

        rollRules:AddOutcome{
            outcome = "Critical Fail",
            color = "#ff0000",
			fumbleRoll = true, --this will be chosen automatically on a 'fumble' roll (normally a nat1)
            degree = 2,
            failure = true,
        }

        rollRules:AddOutcome{
            outcome = "Fail",
            color = "#ff0000",
			value = 2,
            degree = 1,
            failure = true,
        }

        rollRules:AddOutcome{
            value = 10,
            outcome = "Success",
            color = "#ff0000",
            degree = 1,
            success = true,
        }

        rollRules:AddOutcome{
            value = 999, --this value is too high to get under normal circumstances, only available with a nat20.
            criticalRoll = true, --this will be chosen automatically on a 'critical' roll (normally a nat20)
            outcome = "Critical Success",
            color = "#ff0000",
            degree = 2,
            success = true,
        }

    end
)

--Example of bonus types we can register.
--GameSystem.RegisterRollBonusType("Circumstance")
--GameSystem.RegisterRollBonusType("Item")
--GameSystem.RegisterRollBonusType("Status")

--which proficiency types are leveled? For 5e we only allow skill proficiencies to level, but for other systems we can add other types of proficiencies.
GameSystem.SetLeveledProficiency("skill") --only 'skill', not 'equipment', 'language', or 'save' for 5e.

--how spell save DC is calculated for a spell. 8 + Spellcasting Ability Modifier + Proficiency Bonus + additional bonuses to Spell Save DC.
GameSystem.CalculateSpellSaveDC = function(creature, spell)
    return creature:CalculateAttribute("spellsavedc", 8 + creature:SpellcastingAbilityModifier(spell) + GameSystem.CalculateProficiencyBonus(creature, GameSystem.Proficient()))
end

--how the spell attack modifier is calculated for a spell.
GameSystem.CalculateSpellAttackModifier = function(creature, spell)
	return creature:CalculateAttribute("spellattackmod", creature:SpellcastingAbilityModifier(spell) + GameSystem.CalculateProficiencyBonus(creature, GameSystem.Proficient()))
end

--how weapon proficiency bonuses are calculated.
GameSystem.CalculateWeaponProficiencyBonus = function(creature, weapon)
    if creature.proficientWithAllWeapons then
        --monsters have this and are just assumed to have basic proficiency with all weapons.
        return GameSystem.CalculateProficiencyBonus(creature, GameSystem.Proficient())
    else
        local proficiencyLevel = creature:ProficiencyLevelWithItem(weapon)
        return GameSystem.CalculateProficiencyBonus(creature, proficiencyLevel)
    end
end

--we give characters and monsters a way to calculate their proficiency bonus.
function character:BaseProficiencyBonus()
    if self:CharacterLevel() >= 6 then
        return 2
    end

    return 1
end

function monster:BaseProficiencyBonus()
    if self:CharacterLevel() >= 6 then
        return 2
    end

    return 1
end

--The way in which proficiency bonus is calculated from a proficiency level.
GameSystem.CalculateProficiencyBonus = function(creature, proficiencyLevel)

	if proficiencyLevel == nil then
        --we got this error condition sometimes, so this diagnostic code is here to send a trace of it to the cloud so DMHub programmers can work out why.
		dmhub.CloudError("nil proficiencyLevel: " .. traceback())
		return 0
	end

    return proficiencyLevel.multiplier
end

--proficiency levels.
GameSystem.RegisterProficiencyLevel{
	id = "none",
	text = "Not Proficient",
	multiplier = 0,
	verboseDescription = tr("You are not proficient in %s."),
}

GameSystem.RegisterProficiencyLevel{
	id = "proficient",
	text = "Proficient",
	multiplier = 1,
	verboseDescription = tr("You are proficient with %s."),
}

--we can register new GoblinScript fields.

GameSystem.RegisterGoblinScriptField{
    name = "Dueling",

    calculate = function(creature)
        return creature:NumberOfWeaponsWielded() == 1 and not creature:WieldingTwoHanded()
    end,

	type = "boolean",
	desc = "True if the creature is wielding only one weapon in one hand.",
	examples = {"Dueling and Unarmored"},
    seealso = {"Weapons Wielded", "Two Handed"},
}

GameSystem.RegisterGoblinScriptField{
    name = "Has Adjacent Enemy Other Than Us",

	type = "function",
	desc = "A function that returns true if there is an enemy adjacent to the target creature other than the creature that we pass in.",
	examples = {"Target.HasAdjacentEnemyOtherThanUs(Self)"},

    calculate = function(targetCreature)
        return function(us)
            local targetToken = dmhub.LookupToken(targetCreature)
            local ourToken = dmhub.LookupToken(us)

            if targetToken == nil or ourToken == nil then
                return false
            end

			local nearbyTokens = targetToken:GetNearbyTokens(1)
			for i,nearby in ipairs(nearbyTokens) do
				--Allegiance, not just sides: a creature under Guise isn't an enemy here.
				if nearby.charid ~= ourToken.charid and IsEnemyOf(targetToken, nearby) then
                    return true
				end
			end

            return false
        end
    end,
}

--Shortest 3D distance in squares between two tokens: the horizontal distance, or the
--vertical gap between their altitude ranges (touching vertically counts as adjacent).
--Global so triggered-action range checks (PowerTableTriggers.lua) use it too.
---@param a CharacterToken
---@param b CharacterToken
---@return number
function TokenDistance3D(a, b)
    local horizontal = a:Distance(b)
    local aTop = (a.floorAltitude or 0) + (a.tileSize or 1)
    local bTop = (b.floorAltitude or 0) + (b.tileSize or 1)
    local vertical = 0
    if aTop <= (b.floorAltitude or 0) then
        vertical = (b.floorAltitude or 0) - aTop + 1
    elseif bTop <= (a.floorAltitude or 0) then
        vertical = (a.floorAltitude or 0) - bTop + 1
    end
    return math.max(horizontal, vertical)
end

GameSystem.RegisterGoblinScriptField{
    name = "Has Line Of Effect To",

	type = "function",
	desc = "Given another creature, true if this creature has line of effect to it: not cut off by total cover, by a creature that blocks its enemies' line of effect, or by an effect such as Dazzled. Unlike Line of Sight this ignores partial cover.",
	examples = {"Self.HasLineOfEffectTo(Caster)"},

    calculate = function(creatureSelf)
        return function(other)
            local tokenA = dmhub.LookupToken(creatureSelf)
            local tokenB = dmhub.LookupToken(other)
            if tokenA == nil or tokenB == nil or (not tokenA.valid) or (not tokenB.valid) then
                return true
            end
            --the same test targeting uses for retargets and opportunity attacks.
            return RuleUtils.HasLineOfEffect(tokenA, tokenB)
        end
    end,
}

--Counterpart of Count Friends Of Within. Plain Count Nearby Enemies judges "enemy" from this creature's
--side, which means nothing for an object, so an object filter needs the acting creature passed in.
GameSystem.RegisterGoblinScriptField{
    name = "Count Enemies Of Within",

	type = "function",
	desc = "Given a distance in squares and a creature, counts the living creatures within that distance of this creature who are enemies of the given creature, not counting the given creature or this creature. Distance is horizontal (only this creature's floor counts), the same measure the nearest-enemy movement anchor uses.",
	examples = {"CountEnemiesOfWithin(3, Caster) > 0"},

    calculate = function(targetCreature)
        return function(distance, us)
            local targetToken = dmhub.LookupToken(targetCreature)
            local ourToken = dmhub.LookupToken(us)
            if targetToken == nil or ourToken == nil then
                return 0
            end

            local count = 0
            for _,tok in ipairs(dmhub.allTokens) do
                --same enemy test the nearest-enemy movement anchor uses (tri-state: neutral is not an enemy).
                if tok.charid ~= ourToken.charid and tok.charid ~= targetToken.charid and tok.floorid == targetToken.floorid
                   and IsFriendForTargeting(ourToken, tok) == false and (not tok.properties:IsDead())
                   and targetToken:Distance(tok) <= (tonumber(distance) or 1) then
                    count = count + 1
                end
            end
            return count
        end
    end,
}

GameSystem.RegisterGoblinScriptField{
    name = "Count Friends Of Within",

	type = "function",
	desc = "Given a distance in squares and a creature, counts the living creatures within that distance of this creature (including vertically) who are allies of the given creature, not counting the given creature or this creature. Unlike Count Nearby Enemies, allegiance is judged from the given creature's side.",
	examples = {"Target.CountFriendsOfWithin(1, Caster) > 0"},

    calculate = function(targetCreature)
        return function(distance, us)
            local targetToken = dmhub.LookupToken(targetCreature)
            local ourToken = dmhub.LookupToken(us)
            if targetToken == nil or ourToken == nil then
                return 0
            end

            local count = 0
            for _,tok in ipairs(dmhub.allTokens) do
                if tok.charid ~= ourToken.charid and tok.charid ~= targetToken.charid and tok.floorid == targetToken.floorid
                   and tok:IsFriend(ourToken) and (not tok.properties:IsDead())
                   and TokenDistance3D(targetToken, tok) <= (tonumber(distance) or 1) then
                    count = count + 1
                end
            end
            return count
        end
    end,
}

GameSystem.RegisterGoblinScriptField{
    name = "Flanking Partner Count",

	type = "function",
	desc = "Given a creature, counts the allies of that creature who are flanking this creature together with it. Zero if this creature is not flanked by the given creature.",
	examples = {"Target.FlankingPartnerCount(Caster) > 1"},

    calculate = function(targetCreature)
        return function(us)
            local targetToken = dmhub.LookupToken(targetCreature)
            local ourToken = dmhub.LookupToken(us)
            if targetToken == nil or ourToken == nil then
                return 0
            end

            --A creature using an ability from another's space flanks from that space, so
            --the creature standing there can't also be its partner.
            local ourFlanker = creature.FlankingStandIn(ourToken)
            local actors = {[ourFlanker.charid] = ourToken}
            local count = 0
            for _,tok in ipairs(dmhub.allTokens) do
                if tok.charid ~= ourToken.charid and tok.charid ~= ourFlanker.charid and tok.charid ~= targetToken.charid and tok.floorid == targetToken.floorid
                   and tok:IsFriend(ourToken) and (not tok.properties:IsDead())
                   and targetCreature:FlankedBy(ourToken) and targetCreature:FlankedBy(tok)
                   and #targetCreature:GetFlankingTokens({ ourFlanker, tok }, actors) >= 2 then
                    count = count + 1
                end
            end
            return count
        end
    end,
}

GameSystem.RegisterGoblinScriptField{
    name = "Is Friend",

    type = "function",
    desc = "A function that returns true if the target creature is friendly toward the creature passed in (e.g. an ally for the purposes of allegiance checks).",
    examples = {"Target.IsFriend(Self)"},

    calculate = function(targetCreature)
        return function(us)
            local targetToken = dmhub.LookupToken(targetCreature)
            local ourToken = dmhub.LookupToken(us)
            if targetToken == nil or ourToken == nil then
                return false
            end
            return targetToken:IsFriend(ourToken)
        end
    end,
}

RegisterGoblinScriptSymbol(creature, {
	name = "Stability",
	type = "number",
	desc = "The stability of this creature",
	examples = {"Self.Stability >= 3"},
	calculate = function(c)
		return c:Stability()
	end,
})

--We can register attributes that can be modified by Modify Attribute like this.
GameSystem.RegisterModifiableAttribute{
    id = "ignoreoffhandpenalty",
    text = "Ignore Offhand Damage Penalty",
    attributeType = "number",
    category = "Combat",
}

--This is used to tell if we ignore off hand weapon penalties.
function GameSystem.IgnoreOffhandWeaponPenalty(creature, weapon)
	return creature:CalculateAttribute('ignoreoffhandpenalty', 0) > 0
end

GameSystem.ClearWeaponProperties()

--builtin weapon properties. We allow registration of more weapon
--properties in the compendium, but these are any that are fundamental to the
--game system and might be referenced in code directly by their ID.
GameSystem.RegisterBuiltinWeaponProperty{ text = tr('Ammo'), attr = 'ammo' }
GameSystem.RegisterBuiltinWeaponProperty{ text = tr('Range'), attr = 'range' }
GameSystem.RegisterBuiltinWeaponProperty{ text = tr('Thrown'), attr = 'thrown' }
GameSystem.RegisterBuiltinWeaponProperty{ text = tr('Loading'), attr = 'loading' }
GameSystem.RegisterBuiltinWeaponProperty{ text = tr('Light'), attr = 'light' }
GameSystem.RegisterBuiltinWeaponProperty{ text = tr('Heavy'), attr = 'heavy' }
GameSystem.RegisterBuiltinWeaponProperty{ text = tr('Finesse'), attr = 'finesse' }
GameSystem.RegisterBuiltinWeaponProperty{ text = tr('Reach'), attr = 'reach' }
GameSystem.RegisterBuiltinWeaponProperty{ text = tr('Versatile'), attr = 'versatile' }


-- HITPOINTS

--This calculates the rules text describing a class's hitpoint progression in the character builder.
GameSystem.GenerateClassHitpointsRulesText = function(class)
	return ""
end

--whether rolling for hitpoints is something characters can do when they level up.
GameSystem.allowRollForHitpoints = true

--Hitpoints can be negative.
GameSystem.allowNegativeHitpoints = true

--the number of hitpoints gained each level when using fixed hitpoints
GameSystem.FixedHitpointsForLevel = function(class, firstLevel)
	return 0
end

--additional hitpoints when leveling up aside from what the class provides.
GameSystem.BonusHitpointsForLevel = function(creature)
	return 0
end

--how we briefly describe what the bonus hitpoints per level is calculated from.
GameSystem.bonusHitpointsForLevelRulesText = tr("")

--does this game system use hit dice?
GameSystem.haveHitDice = false

--does this game system have temporary hitpoints?
GameSystem.haveTemporaryHitpoints = true

--do races list features for each and every level?
GameSystem.racesHaveLeveling = false

GameSystem.numLevels = 10

--if true, then ranged attacks will have a 'near' and 'far' range, the far range being made at disadvantage.
GameSystem.attacksAtLongRangeHaveDisadvantage = false

--if this is true, then attack behaviors can have weapon properties.
GameSystem.attacksCanHaveWeaponProperties = false


--standard modifiers in various combat situations.

--Create some "standard modifiers" that we use in a variety of situation that use d20 modifiers.
CharacterModifier.StandardModifiers.RangedAttackWithEnemiesNearby = CharacterModifier.new{
	behavior = 'd20',
	guid = dmhub.GenerateGuid(),
	name = "Ranged Attack With Nearby Enemies",
	source = "Ranged Attack",
	description = "When making a ranged attack when there are enemies nearby, you have disadvantage on the attack.",
}

CharacterModifier.TypeInfo.d20.init(CharacterModifier.StandardModifiers.RangedAttackWithEnemiesNearby)
CharacterModifier.StandardModifiers.RangedAttackWithEnemiesNearby.modifyType = 'disadvantage'

CharacterModifier.StandardModifiers.RangedAttackDistant = CharacterModifier.new{
	behavior = 'd20',
	guid = dmhub.GenerateGuid(),
	name = "Outside Attack Range",
	source = "Ranged Attack",
	description = "When making an attack with a ranged weapon against enemies outside of the normal attack range, you have disadvantage on the attack roll.",
}

CharacterModifier.TypeInfo.d20.init(CharacterModifier.StandardModifiers.RangedAttackDistant)
CharacterModifier.StandardModifiers.RangedAttackDistant.modifyType = 'disadvantage'

CharacterModifier.StandardModifiers.SavingThrowNoCover = CharacterModifier.new{
	behavior = 'd20',
	guid = dmhub.GenerateGuid(),
	name = "No Cover",
	source = "Cover",
	description = "This creature has no cover from the effect causing the saving throw.",
}
CharacterModifier.TypeInfo.d20.init(CharacterModifier.StandardModifiers.SavingThrowNoCover)
CharacterModifier.StandardModifiers.SavingThrowNoCover.modifyType = 'roll'
CharacterModifier.StandardModifiers.SavingThrowNoCover.modifyRoll = ' + 0'

CharacterModifier.StandardModifiers.SavingThrowHalfCover = CharacterModifier.new{
	behavior = 'd20',
	guid = dmhub.GenerateGuid(),
	name = "Half Cover",
	source = "Cover",
	description = "This creature has half cover from the effect causing the saving throw.",
}
CharacterModifier.TypeInfo.d20.init(CharacterModifier.StandardModifiers.SavingThrowHalfCover)
CharacterModifier.StandardModifiers.SavingThrowHalfCover.modifyType = 'roll'
CharacterModifier.StandardModifiers.SavingThrowHalfCover.modifyRoll = ' + 2'

CharacterModifier.StandardModifiers.SavingThrowThreeQuartersCover = CharacterModifier.new{
	behavior = 'd20',
	guid = dmhub.GenerateGuid(),
	name = "Three-quarters Cover",
	source = "Cover",
	description = "This creature has three-quarters cover from the effect causing the saving throw.",
}

CharacterModifier.TypeInfo.d20.init(CharacterModifier.StandardModifiers.SavingThrowThreeQuartersCover)
CharacterModifier.StandardModifiers.SavingThrowThreeQuartersCover.modifyType = 'roll'
CharacterModifier.StandardModifiers.SavingThrowThreeQuartersCover.modifyRoll = ' + 5'

CharacterModifier.StandardModifiers.RangedAttackNoCover = CharacterModifier.new{
	behavior = 'd20',
	guid = dmhub.GenerateGuid(),
	name = "No Cover",
	source = "Cover",
	description = "This creature has no cover from the attack.",
}
CharacterModifier.TypeInfo.d20.init(CharacterModifier.StandardModifiers.RangedAttackNoCover)
CharacterModifier.StandardModifiers.RangedAttackNoCover.modifyType = 'roll'
CharacterModifier.StandardModifiers.RangedAttackNoCover.modifyRoll = ' + 0'

CharacterModifier.StandardModifiers.RangedAttackHalfCover = CharacterModifier.new{
	behavior = 'd20',
	guid = dmhub.GenerateGuid(),
	name = "Half Cover",
	source = "Cover",
	description = "This creature has half cover from the attack.",
}
CharacterModifier.TypeInfo.d20.init(CharacterModifier.StandardModifiers.RangedAttackHalfCover)
CharacterModifier.StandardModifiers.RangedAttackHalfCover.modifyType = 'roll'
CharacterModifier.StandardModifiers.RangedAttackHalfCover.modifyRoll = ' - 2'

CharacterModifier.StandardModifiers.RangedAttackThreeQuartersCover = CharacterModifier.new{
	behavior = 'd20',
	guid = dmhub.GenerateGuid(),
	name = "Three-quarters Cover",
	source = "Cover",
	description = "This creature has three-quarters cover from the attack.",
}

CharacterModifier.TypeInfo.d20.init(CharacterModifier.StandardModifiers.RangedAttackThreeQuartersCover)
CharacterModifier.StandardModifiers.RangedAttackThreeQuartersCover.modifyType = 'roll'
CharacterModifier.StandardModifiers.RangedAttackThreeQuartersCover.modifyRoll = ' - 5'

--This calculates the concentration saving throw that will be made when receiving damage.
GameSystem.ConcentrationSavingThrow = function(creature, damageAmount)
	return {
		dc = math.floor(math.max(10, damageAmount/2)), --10, or half damage amount, whichever is higher.
		type = "save",
		id = "con", --id of the saving throw to use.
		autosuccess = false,
		autofailure = false,
	}
end

--Calculates the spellcasting methods that are available for this game system.
GameSystem.CalculateSpellcastingMethods = function()
	local result = {}

	--we make a spellcasting method for each class.
	local classesTable = dmhub.GetTable(Class.tableName)
    for k,v in pairs(classesTable) do
        if not v:try_get("hidden", false) then
            result[#result+1] = {
                id = k,
                text = v.name,
            }
        end
    end


	--example: suppose you wanted a special spellcasting method using a "Focus".
	--result[#result+1] = {
	--	id = "focus",
	--	text = "Focus",
	--}

	return result
end

--This is the list of possible ways that a spell that does damage and can take a saving throw allows the target to modify the damage
--if they succeed on the saving throw.
GameSystem.SavingThrowDamageSuccessModes = { { id = "half", text = "Half Damage" }, { id = "none", text = "No Damage" } }

--We calculate how saving throw damage is calculated if we succeed or fail a saving throw.
--spellSuccessMode will be one of the id's from SavingThrowDamageSuccessModes.
--rollOutcome will be like {outcome = "Success", success = true, value = 11, degree = 1}
GameSystem.SavingThrowDamageCalculation = function(rollOutcome, spellSuccessMode)
	if rollOutcome.success then
		if spellSuccessMode == "half" then
			return {
				damageMultiplier = 0.5,
				saveText = "Save Succeeded for Half Damage",
				summary = "half damage",
			}
		else
			return {
				damageMultiplier = 0,
				saveText = "Save Succeeded for No Damage",
				summary = "no damage",
				color = "grey",
			}
		end
	else
		return {
			damageMultiplier = 1,
			saveText = "Save Failed, Full Damage",
			summary = "full damage",
			color = "red",
		}
	end
end

GameSystem.CharacterBuilderShowsHitpoints = false

GameSystem.RegisterAbilityKeyword("Animal")
GameSystem.RegisterAbilityKeyword("Area")
GameSystem.RegisterAbilityKeyword("Strike")
GameSystem.RegisterAbilityKeyword("Focus")
GameSystem.RegisterAbilityKeyword("Kit")
GameSystem.RegisterAbilityKeyword("Magic")
GameSystem.RegisterAbilityKeyword("Melee")
GameSystem.RegisterAbilityKeyword("Psionic")
GameSystem.RegisterAbilityKeyword("Weapon")
GameSystem.RegisterAbilityKeyword("Ranged")
GameSystem.RegisterAbilityKeyword("Telepathy")
GameSystem.RegisterAbilityKeyword("Air")
GameSystem.RegisterAbilityKeyword("Earth")
GameSystem.RegisterAbilityKeyword("Fire")
GameSystem.RegisterAbilityKeyword("Green")
GameSystem.RegisterAbilityKeyword("Rot")
GameSystem.RegisterAbilityKeyword("Void")
GameSystem.RegisterAbilityKeyword("Water")
GameSystem.RegisterAbilityKeyword("Routine")
GameSystem.RegisterAbilityKeyword("Performance")
GameSystem.RegisterAbilityKeyword("Beastheart")
GameSystem.RegisterAbilityKeyword("Companion")
GameSystem.RegisterAbilityKeyword("Charge")
GameSystem.RegisterAbilityKeyword("Telekinesis")
GameSystem.RegisterAbilityKeyword("Chronopathy")

--Feature tags; order here is display order. Hidden features are excluded
--from sheet/panel feature lists unless the user filters to the Hidden tag.
--Ability and Trigger are display-kind tags (not filter chips): they tell
--consumers (sheet, panel, monster builder) how the feature renders --
--no tag = trait, Ability = ability card, Trigger = triggered action,
--Hidden = not shown. A feature with both renders as a Trigger. Core
--Feature drives the pinned core-mechanic display and is filterable like
--any other tag. The remaining tags are the game modes.
GameSystem.RegisterFeatureTag{ name = "Hidden", defaultExcluded = true }
GameSystem.RegisterFeatureTag{ name = "Ability", filterable = false }
GameSystem.RegisterFeatureTag{ name = "Trigger", filterable = false }
GameSystem.RegisterFeatureTag{ name = "Core Feature" }
--Marks a kit-less class's kit stand-in choices (Prayer, Ward, Enchantment,
--Augmentation, Summoner's Kit): the EotW hero sheet shows the pick in its Kit card.
GameSystem.RegisterFeatureTag{ name = "Kit Equivalent", filterable = false }
GameSystem.RegisterFeatureMode("Combat")
GameSystem.RegisterFeatureMode("Exploration")
GameSystem.RegisterFeatureMode("Montage")
GameSystem.RegisterFeatureMode("Negotiation")
GameSystem.RegisterFeatureMode("Respite")

GameSystem.RegisterItemKeyword("Potion")
GameSystem.RegisterItemKeyword("Neck")

GameSystem.RegisterItemKeyword("Light Armor")
GameSystem.RegisterItemKeyword("Medium Armor")
GameSystem.RegisterItemKeyword("Heavy Armor")
GameSystem.RegisterItemKeyword("Oil")
GameSystem.RegisterItemKeyword("Scroll")
GameSystem.RegisterItemKeyword("Arms")
GameSystem.RegisterItemKeyword("Hands")
GameSystem.RegisterItemKeyword("Head")
GameSystem.RegisterItemKeyword("Feet")
GameSystem.RegisterItemKeyword("Waist")
GameSystem.RegisterItemKeyword("Shield")
GameSystem.RegisterItemKeyword("Implement")
GameSystem.RegisterItemKeyword("Wand")
GameSystem.RegisterItemKeyword("Whip")
GameSystem.RegisterItemKeyword("Light Weapon")
GameSystem.RegisterItemKeyword("Medium Weapon")
GameSystem.RegisterItemKeyword("Heavy Weapon")
GameSystem.RegisterItemKeyword("Polearm")
GameSystem.RegisterItemKeyword("Net")
GameSystem.RegisterItemKeyword("Bow")
GameSystem.RegisterItemKeyword("Ring")


GameSystem.RegisterAbilityCategorization{category = "Heroic Ability", grouping = "Heroic Abilities"}
GameSystem.RegisterAbilityCategorization{category = "Villain Action", grouping = "Villain Actions"}
GameSystem.RegisterAbilityCategorization{category = "Malice", grouping = "Malice Abilities"}
GameSystem.RegisterAbilityCategorization{category = "Signature Ability", grouping = "Signature Abilities"}
GameSystem.RegisterAbilityCategorization{category = "Common Ability", grouping = "Common Abilities"}
GameSystem.RegisterAbilityCategorization{category = "Ability", grouping = "Abilities"}
GameSystem.RegisterAbilityCategorization{category = "Trigger", grouping = "Triggers"}
GameSystem.RegisterAbilityCategorization{category = "Skill", grouping = "Abilities"}
GameSystem.RegisterAbilityCategorization{category = "Basic Attack", grouping = "Common Abilities"}
GameSystem.RegisterAbilityCategorization{category = "Move", grouping = "Move"}
GameSystem.RegisterAbilityCategorization{category = "Hidden", grouping = "Abilities"}

GameSystem.ActionBarGroupings = {
    ["Heroic Abilities"] = 1,
    ["Malice Abilities"] = 2,
    ["Signature Abilities"] = 3,
    ["Abilities"] = 4,
    ["Common Abilities"] = 5,
    ["Triggers"] = 6,
    ["Respite Activities"] = 7,
}

function GameSystem.GetAbilityCategoryInfo(category)
    return GameSystem.abilityCategories[category] or {
        category = category,
        order = 1000,
    }
end

--set the default categorization.
ActivatedAbility.categorization = "Skill"



--the only type of resistance we need is damage reduction.
ResistanceEntry.types = {"Damage Reduction"}

--override available refresh options.
CharacterResource.RegisterRefreshOptions{
	{
		id = 'none',
		text = 'No usage limit',
		refreshDescription = 'always',
	},
	{
		id = 'turn',
		text = 'Per Turn',
		refreshDescription = 'each turn',
	},
	{
		id = 'round',
		text = 'Per Round',
		refreshDescription = 'each round',
	},
	{
		id = 'encounter',
		text = 'Per Encounter',
		refreshDescription = 'each encounter',
	},
	{
		id = 'long',
		text = 'Per Rest',
		refreshDescription = 'on rest',
	},
	{
		id = 'level',
		text = 'Per Level',
		refreshDescription = 'on level up',
	},
	{
		--"Can't use again until you earn N or more Victories". countLabel makes the
		--editor show a count box, stored as "victory:N" (plain "victory" means 1).
		id = 'victory',
		text = 'Per Victory',
		refreshDescription = 'when you earn a Victory',
		refreshDescriptionCount = 'after you earn %d Victories',
		countLabel = 'Victories that must be earned before this refreshes',
	},
	{
		id = 'never',
		text = 'Manual Refresh',
		refreshDescription = 'manually',
	},
	{
		id = 'unbounded',
		text = 'Unbounded',
		refreshDescription = 'unbounded',
	},
	{
		id = 'global',
		text = 'Global',
		refreshDescription = 'global',
	},
}

--Victory refreshes can't use the usual "id changed" test because the count only
--climbs; a use is spent until the hero has earned enough Victories since it (or
--took a respite, which zeroes Victories and stamps a new rest id). The stamp is
--"<longRestId>:<victories at use>" so both parts can be compared later.
CharacterResource.RegisterCustomRefreshType{
	id = "victory",

	getRefreshId = function(c, count)
		local victories = math.floor(tonumber(c:GetVictories()) or 0)
		return string.format("%s:%d", tostring(c.longRestId), victories)
	end,

	isCurrent = function(c, storedId, currentId, count)
		local needed = count or 1
		local storedRest, storedVictories = string.match(tostring(storedId or ""), "^(.*):(%-?%d+)$")
		local currentRest, currentVictories = string.match(currentId, "^(.*):(%-?%d+)$")
		if storedRest == nil or storedRest ~= currentRest then
			return false
		end

		--A Director lowering Victories makes this negative; that stays spent on purpose.
		return (tonumber(currentVictories) - tonumber(storedVictories)) < needed
	end,
}

--always just use squares for measurements.
MeasurementSystem.systems = {
	MeasurementSystem.new{
        value = "Tiles",
        text = "Squares",
		unitName = "Squares",
        unitSingular = "Square",
        abbreviation = "",
        tileSize = 1,
	},
}

setting{
    id = "measurementsystem",
    description = "Measurement Units",
    storage = "preference",
    editor = "dropdown",
    default = "Tiles",
    enum = MeasurementSystem.systems,
}

dmhub.unitsPerSquare = 1


--default damage type is 'untyped' damage.
ActivatedAbilityBehavior.damageType = "untyped"

GameSystem.RegisterConditionRule{
	id = "unconscious",
	conditions = {"Unbalanced"},

	rule = function(targetCreature, modifiers)
		return targetCreature:MaxHitpoints(modifiers) <= (targetCreature.damage_taken or 0)
	end,
}

local g_abilitySymbols = {
    {
        name = "Used Ability",
        type = "ability",
        desc = "The ability used",
    },
    {
        name = "Cast",
        type = "spellcast",
        desc = "Casting information for the ability",
    },
    {
        name = "Part Of Another Ability",
        type = "boolean",
        desc = "True when the ability was used as part of another ability of the same creature, such as the free strike a Riposte or a Charge makes. Use 'not Part Of Another Ability' for effects that happen once per action, like Bleeding.",
    },
    {
        name = "Outer Ability",
        type = "ability",
        desc = "When Part Of Another Ability is true, the ability this one was used as part of: the Charge behind a Charge's free strike, or the Opportunity Attack behind its free strike. Otherwise a blank ability with no keywords or characteristics that is neither a main action nor a triggered action. Bleeding uses it so that an inner ability bleeds only when the outer one didn't.",
    },
}

TriggeredAbility.RegisterTrigger{
    id = "inflictcondition",
    text = "Condition Applied",
    symbols = {
        condition = {
            name = "Condition",
            type = "string",
            desc = "The name of the condition applied.",
            valueOptionsSource = "charConditions",
        },
        attacker = {
            name = "Attacker",
            type = "creature",
            desc = "The attacking creature. Only valid if Has Attacker is true.",
        },
        hasattacker = {
            name = "Has Attacker",
            type = "boolean",
            desc = "True if a known creature inflicted the condition.",
        },
    }
}

TriggeredAbility.RegisterTrigger{
    id = "movethrough",
    text = "Move Through Creature",
    symbols = {
        path = {
            name = "Path",
            type = "path",
            desc = "The path taken by the creature during movement.",
        },
        target = {
            name = "Target",
            type = "creature",
            desc = "The creature being moved through.",
        },
        first = {
            name = "First",
            type = "boolean",
            desc = "True if this is the first creature moved through during this move action.",
        },
    }
}

TriggeredAbility.RegisterTrigger{
    id = "teleport",
    text = "Teleport",
    symbols = {
        path = {
            name = "Path",
            type = "path",
            desc = "The path from the creature's origin to its teleport destination.",
        },
    }
}

--Fires when a creature teleports as its own movement (a Ctrl-drag by a creature that can
--teleport, e.g. Cinder Step), and never for teleports made by abilities. Use it for rules
--that care about teleporting "when you move", on top of the plain Teleport trigger.
TriggeredAbility.RegisterTrigger{
    id = "teleportmove",
    text = UIText.T("trigger.teleportmove.name"),
    symbols = {
        path = {
            name = "Path",
            type = "path",
            desc = UIText.T("trigger.teleportmove.path"),
        },
    }
}

TriggeredAbility.RegisterTrigger{
    id = "leaveadjacent",
    text = "Creature Moved Away From",
    symbols = {
        movingcreature = {
            name = "Moving Creature",
            type = "creature",
            desc = "The creature moving away.",
        },
    },
}

--As leaveadjacent, but a shift away counts as moving away. Use this for
--abilities whose trigger reads "moves or shifts away" (e.g. the ogre's Swat the
--Fly), which are triggered actions rather than opportunity attacks. Forced
--movement still does not trigger it.
TriggeredAbility.RegisterTrigger{
    id = "leaveadjacentorshift",
    text = "Creature Moved or Shifted Away From",
    symbols = {
        movingcreature = {
            name = "Moving Creature",
            type = "creature",
            desc = "The creature moving or shifting away.",
        },
    },
}

--Fires when another creature enters a square within the trigger's Subject Range
--of this creature (blank = 1: "enters an adjacent square"). Counts every kind of
--movement: willing, shifted, forced and teleport, and a path that passes through
--the range and leaves it again. A creature that starts within range does not
--trigger it. Dispatched by creature:DispatchEnterWithinRange (Creature.lua).
TriggeredAbility.RegisterTrigger{
    id = "enterwithinrange",
    text = "Creature Comes Within Range",
    symbols = {
        leftentrysquare = {
            name = "Left Entry Square",
            type = "boolean",
            desc = "True if the creature moved on past the first square it entered within range.",
        },
        forced = {
            name = "Forced",
            type = "boolean",
            desc = "True if the creature was force moved.",
        },
        teleport = {
            name = "Teleport",
            type = "boolean",
            desc = "True if the creature teleported.",
        },
    },
}

--The mirror of leaveadjacent: fires on the creature DOING the moving, once per
--adjacent enemy it willingly leaves. Use this for traits worded "when you
--willingly move away from an adjacent enemy..." (goblin Cunning). Shifting and
--forced movement are not willing and do not trigger it. Unlike leaveadjacent,
--the mover's own "Immunity from Opportunity Attack" does NOT suppress this, so
--a trait can grant that immunity and a parting attack at the same time.
TriggeredAbility.RegisterTrigger{
    id = "departadjacent",
    text = "Moved Away From a Creature",
    symbols = {
        departedcreature = {
            name = "Departed Creature",
            type = "creature",
            desc = "The adjacent enemy that was moved away from.",
            prose = "the departed creature",
        },
    },
}

TriggeredAbility.RegisterTrigger{
    id = "gaintempstamina",
    text = "Gain Temporary Stamina",
    symbols = {},
}

TriggeredAbility.RegisterTrigger{
    id = "castsignature",
    text = "Use Signature Attack or Area",
    symbols = g_abilitySymbols,
}

TriggeredAbility.RegisterTrigger{
    id = "useresource",
    text = "Use Resource",
    symbols = {
        resource = {
            name = "Resource",
            type = "string",
            desc = "The resource used.",
            valueOptionsSource = "characterResources",
        },
        quantity = {
            name = "Quantity",
            type = "number",
            desc = "The number of resources used.",
        },
        -- Other resources send "" rather than leaving it out, so a condition reading Spent On always gets a string.
        spenton = {
            name = "Spent On",
            type = "string",
            desc = "For surges: what they were spent on, \"damage\", \"potency\" or \"other\". Empty for other resources.",
        },
    }
}

TriggeredAbility.RegisterTrigger{
    id = "gainresource",
    text = "Gain Resource",
    symbols = {
        resource = {
            name = "Resource",
            type = "string",
            desc = "The resource used.",
            valueOptionsSource = "characterResources",
        },
        quantity = {
            name = "Quantity",
            type = "number",
            desc = "The number of resources used.",
        }
    }
}

TriggeredAbility.RegisterTrigger{
    id = "earnvictory",
    text = "Earn Victory",
    symbols = {
        quantity = {
            name = "Quantity",
            type = "number",
            desc = "The number of victories earned.",
        },
    }
}

TriggeredAbility.RegisterTrigger{
    id = "useability",
    text = "Use an Ability",
    symbols = g_abilitySymbols,
}

TriggeredAbility.RegisterTrigger{
    id = "finishability",
    text = "Finish Using an Ability",
    symbols = g_abilitySymbols,
}

TriggeredAbility.RegisterTrigger{
    id = "usetriggeredaction",
    text = "Use a Triggered Action",
    symbols = g_abilitySymbols,
}

TriggeredAbility.RegisterTrigger{
    id = "prestartturn",
    text = "Before Start of Turn",
    symbols = {},
}

GameSystem.OnEndCastActivatedAbility = function(casterToken, ability, options)
    --The caster may have been deleted/despawned during the cast coroutine: the token
    --reference survives but .valid is false and .properties is nil. FireUseAbility and
    --the castsignature dispatch below both operate on the caster's properties, so there
    --is nothing to do in that case. (Matches the .properties guard in FinishCast.)
    if casterToken == nil or not casterToken.valid or casterToken.properties == nil then return end
    if not ability:CountsAsRegularAbilityCast() then
        return
    end

    --A power roll that found no targets pays nothing. Unless another part of the
    --ability paid (alreadyPaid covers a Replenish step), the cast doesn't count as
    --used, the same as a cancelled one.
    if options.abort or (options.rollSkippedNoTargets and not (options.pay or options.alreadyPaid)) then
        return
    end

    ability:FireUseAbility(casterToken, options)

    --Monster Info: a monster using an ability reveals it to the players
    --(self-guarding, no-op for heroes).
    MonsterKnowledge.RecordAbilityUse(casterToken, ability)

	if ability.categorization == "Signature Ability" and (ability:HasKeyword("Area") or ability:HasKeyword("Strike")) then
		--A signature strike can be part of another ability, such as the strike a Charge makes.
		--The trigger's "Used Ability" symbol reads usedability. ability is still sent as before.
		local partOfAnother, outerAbility = ability:GetAbilityEventNesting(casterToken, options)
		casterToken.properties:DispatchEvent("castsignature", {ability = ability, usedability = ability, cast = options.symbols.cast, partofanotherability = partOfAnother, outerability = outerAbility})
	end
end

local g_hiddenConditionId = "31daf7f6-f77c-4f73-8eab-43e2d0f123c0"

-- "Hidden Creatures are Invisible": using an ability reveals the user as it begins, so
-- players see who acts. Without the setting, the Hidden condition's own triggers remove
-- it at the attack or when the ability finishes. Priority 10 lets Turn Rewind
-- checkpoint the still-hidden board first.
ActivatedAbility.RegisterCastStartHandler(function(ability, casterToken, options)
	if casterToken == nil or not casterToken.valid or casterToken.isObject or casterToken.properties == nil then
		return
	end
	if (options ~= nil and options.dismiss) or not creature.HiddenCreaturesInvisible() then
		return
	end
	if not ability:CountsAsRegularAbilityCast() or ability:HasProperty("remainhidden") then
		return
	end
	if casterToken.properties:HasCondition(g_hiddenConditionId) == false then
		return
	end

	casterToken:ModifyProperties{
		description = "Revealed by acting",
		execute = function()
			casterToken.properties:LoseHidden()
		end,
	}
end, 10)

--- Whether casterToken may target targetToken with ability. A refusal that comes with a
--- reason is a warning: the action bar shows the reason and still lets the target be
--- picked, unless strict targeting is on and the user is not the Director. A refusal
--- without one is absolute. Callers that read only the first value (the Monster AI,
--- scripted casts) treat both as a refusal. The third value is "hidden" when the only
--- problem is that the target is Hidden, so callers can rank that warning below others.
--- @param casterToken CharacterToken
--- @param targetToken CharacterToken
--- @param ability ActivatedAbility
--- @return boolean allowed
--- @return string|nil reason
--- @return "hidden"|nil warningKind
function GameSystem.AllowTargeting(casterToken, targetToken, ability)
	-- Hidden: "While you are hidden from another creature, the creature can't
	-- target you with abilities that don't have the Area keyword." A creature
	-- with the Hidden condition is treated as hidden from all its enemies and
	-- from none of its allies (who has spotted whom is not tracked). Enemies are
	-- refused non-Area targeting, including free strikes. Area abilities are
	-- unaffected, so a hidden creature standing in a swept area is still hit.
	-- Map-wide effects (targetType "map", e.g. goblin malice "Swamp Stink") are
	-- area effects that carry no keywords in their stat block, so the Area
	-- keyword alone does not recognise them. They affect everyone on the map
	-- and target no one in particular, so Hidden must not exempt a creature.
	-- Exceptions: a caster within its "Ignore Hidden Within Range", or in front of the
	-- wall a Shadowmelded creature is flattened against.
	local hiddenReason = nil
	-- Triggered abilities have no keywords, so an area-shaped one (a War Dog's Loyalty
	-- Collar bursting on each adjacent enemy) counts as Area by its shape.
	local isAreaAbility = ability:HasKeyword("Area") or ability.targetType == "map"
		or (ability.typeName == "TriggeredAbility" and ability:IsTargetTypeAOE())
	if (not targetToken.isObject) and (not isAreaAbility)
		and (not casterToken:IsFriend(targetToken))
		and targetToken.properties:HasCondition(g_hiddenConditionId) ~= false
		and not RuleUtils.SeesPastHidden(casterToken, targetToken) then
		-- A player who can't see the creature at all ("Hidden Creatures are Invisible")
		-- gets no reason, so nothing hints that it is there.
		if targetToken.hiddenFromLocalViewer then
			return false
		end
		-- Otherwise it is only a warning: the action bar shows it but still lets the target be picked.
		if ability:HasKeyword("Strike") then
			hiddenReason = "Cannot target a hidden creature with a strike"
		else
			hiddenReason = "Cannot target a hidden creature except with an Area ability"
		end
	end

	-- Untargetable By Strikes (Shadow Veil and similar): a creature with a non-zero
	-- "Untargetable By Strikes" custom attribute can't be targeted by abilities that
	-- have the Strike keyword. This gate runs for every prospective target, so area
	-- strikes are blocked for the flagged creature too, not just direct targeting.
	-- Non-Strike abilities are unaffected.
	if ability:HasKeyword("Strike")
		and targetToken.properties:CalculateNamedCustomAttribute("Untargetable By Strikes") > 0 then
		return false
	end

	-- Targeting Group (general isolation primitive): any creature with a non-zero
	-- "Targeting Group" custom attribute may only target / be targeted by creatures
	-- that share the SAME group value. Unflagged creatures (group 0) are unaffected,
	-- so this whole check is inert unless the mechanic is in use. Set the same group
	-- value on a set of creatures to isolate them together (they can still affect each
	-- other, but not anyone outside the group, and no one outside can affect them).
	-- Used by "Let's Take This Outside" (group key = the beastheart's Id).
	local casterGroup = casterToken.properties:CalculateNamedCustomAttribute("Targeting Group")
	local targetGroup = targetToken.properties:CalculateNamedCustomAttribute("Targeting Group")
	if (casterGroup ~= 0 or targetGroup ~= 0) and casterGroup ~= targetGroup then
		return false
	end

	-- Reported last, so a hard refusal above still wins for a creature that is also Hidden.
	if hiddenReason ~= nil then
		return false, hiddenReason, "hidden"
	end

	return true
end

CharSheet.DeregisterTab("Spells")

GameSystem.RegisterCreatureSizes{
	{
		name = "1T",
		tiles = 1,
		radius = 0.25,
	},
	{
		name = "1S",
		tiles = 1,
		radius = 0.4,
	},
	{
		name = "1M",
		tiles = 1,
		radius = 0.5,
		defaultSize = true,
	},
	{
		name = "1L",
		tiles = 1,
		radius = 0.6,
	},
	{
		name = "2",
		tiles = 2,
		radius = 0.95,
	},
	{
		name = "3",
		tiles = 3,
		radius = 1.45,
	},
	{
		name = "4",
		tiles = 4,
		radius = 2.0,
	},
	{
		name = "5",
		tiles = 5,
		radius = 2.5,
	},
    {
		name = "6",
		tiles = 6,
		radius = 3,
	},

}

Race.size = "1M"

--override the default type for damage resistance.
ResistanceEntry.apply = 'Damage Reduction'

GameSystem.TierNames = {
	"11 or lower",
	"12-16",
	"17+",
}

GameSystem.abilitiesHaveAttribute = false
GameSystem.abilitiesHaveDuration = false

GameSystem.minionsPerSquad = 4
GameSystem.minionsPerSquadText = "four"

GameSystem.GameMasterShortName = "Director"
GameSystem.GameMasterLongName = "Director"

CharacterModifier.DeregisterType("Armor Class Calculation")
CharacterModifier.DeregisterType("Attack Attribute")
CharacterModifier.DeregisterType("Custom Spellcasting")
CharacterModifier.DeregisterType("Damage Multiplier After Save")
CharacterModifier.DeregisterType("Grant Spell List")
CharacterModifier.DeregisterType("Grant Spells")
CharacterModifier.DeregisterType("Innate Spellcasting")
CharacterModifier.DeregisterType("Modify Damage")
CharacterModifier.DeregisterType("Multiple Attacks")
CharacterModifier.DeregisterType("Rolls Attacking Us")
CharacterModifier.DeregisterType("Spellcasting")

ActivatedAbility.SuppressType("Attack")
ActivatedAbility.SuppressType("Cast Spell")
ActivatedAbility.SuppressType("Contested Attack")
ActivatedAbility.SuppressType("Forced Movement")
ActivatedAbility.SuppressType("Saving Throw")

function TriggeredAbility.DeregisterTrigger(triggerid)
	for i,entry in ipairs(TriggeredAbility.triggers) do
		if entry.id == triggerid then
            table.remove(TriggeredAbility.triggers, i)
			break
		end
	end
end

TriggeredAbility.DeregisterTrigger("hit")

TriggeredAbility.RegisterTrigger{
    id = "targetwithability",
    text = "Target With Ability",
    symbols = {
        --NOTE: the key must match the payload key dispatched in
        --ActivatedAbility:FireUseAbility, since the payload IS the symbol
        --table (the keys here only drive editor help). This was
        --registered as "ability" while the payload sends "usedability", so
        --Ability.X silently resolved to nothing in author formulas.
        usedability = {
            name = "Used Ability",
            type = "ability",
            desc = "The ability used.",
        },
        target = {
            name = "Target",
            type = "creature",
            desc = "The target creature.",
        },
        attacker = {
            name = "Attacker",
            type = "creature",
            desc = "The creature that used the ability. Only valid if Has Attacker is true.",
        },
        hasattacker = {
            name = "Has Attacker",
            type = "boolean",
            desc = "True if the creature that used the ability is known.",
        },
    },
}



TriggeredAbility.RegisterTrigger{
    id = "losehitpoints",
    text = "Take Damage",
    symbols = {
        damage = {
            name = "Damage",
            type = "number",
            desc = "The Stamina actually lost to this damage, after any temporary Stamina absorbed part of it. Use this to check Stamina thresholds, e.g. Stamina + Damage is the Stamina before the hit.",
        },
        fulldamage = {
            name = "Full Damage",
            type = "number",
            desc = "The amount of damage taken, after immunities and weaknesses, including any part absorbed by temporary Stamina. Use this for effects based on 'the triggering damage'.",
        },
        abilitydamage = {
            name = "Ability Damage",
            type = "number",
            desc = "Total damage taken so far from the ability that dealt this damage, including this hit, any part absorbed by temporary Stamina, and any collision damage from forced movement that ability caused. An ability invoked by another counts separately, and a hit from a different ability starts a new total. Equals Full Damage when no ability dealt it. Use Ability Damage >= 10 and (Ability Damage - Full Damage) < 10 to fire once per ability.",
        },
        damagethisturn = {
            name = "Damage This Turn",
            type = "number",
            desc = "The total damage taken so far this combat turn (anyone's turn), including this damage and any absorbed by temporary Stamina. Outside combat, the same as Full Damage.",
        },
        rawdamage = {
            name = "Raw Damage",
            type = "number",
            desc = "The amount of damage taken before any immunities or damage reduction.",
        },
        damagetype = {
            name = "Damage Type",
            type = "text",
            desc = "The type of damage taken when triggering this event.",
            valueOptionsSource = "damageTypes",
        },
        patrondamage = {
            name = "Patron Damage",
            type = "boolean",
            desc = "True if this damage event was marked as patron damage (Acolyte class).",
        },
        damageimmunity = {
            name = "Damage Immunity",
            type = "boolean",
            desc = "True if the damage was reduced or increased due to a damage immunity or weakness.",
        },
        keywords = {
            name = "Keywords",
            type = "set",
            desc = "The keywords used to apply the damage.",
        },
        surges = {
            name = "Surges",
            type = "number",
            desc = "The number of surges used for this damage.",
        },
        edges = {
            name = "Edges",
            type = "number",
            desc = "The number of edges used for this damage.",
        },
        banes = {
            name = "Banes",
            type = "number",
            desc = "The number of banes used for this damage.",
        },
        attacker = {
            name = "Attacker",
            type = "creature",
            desc = "The attacking creature. Only valid if Has Attacker is true.",
        },
        hasattacker = {
            name = "HasAttacker",
            type = "boolean",
            desc = "True if the damage has an attacker.",
        },
        numberofattackers = {
            name = "Number of Attackers",
            type = "number",
            desc = "The number of attackers involved in this damage event.",
        },
        hasability = {
            name = "HasAbility",
            type = "boolean",
            desc = "True if the damage has an ability.",
        },
        ability = {
            name = "Ability",
            type = "ability",
            desc = "The ability used.",
        },
        hasrolleddamage = {
            name = "hasrolleddamage",
            type = "boolean",
            desc = "True if the damage came from a dice roll rather than flat damage.",
        },
        damagedice = {
            name = "Damage Dice",
            type = "set",
            desc = "The die sizes rolled to produce this damage, e.g. 'd3' or 'd6'. Empty if the damage wasn't randomly rolled.",
        },
    },

    examples = {
        {
            script = "damage > 8 and (damage type is slashing or damage type is piercing)",
            text = "The triggered ability only activates if more than 8 damage was done and the damage was slashing or piercing damage."
        },
        {
            script = 'Damage Dice has "d3" or Damage Dice has "d6"',
            text = "The triggered ability only activates if the damage came from rolling a 1d3 or a 1d6."
        }
    },
}

TriggeredAbility.RegisterTrigger{
    id = "dealdamage",
    text = "Damage an Enemy",
    symbols = {
        {
            name = "Damage",
            type = "number",
            desc = "The Stamina the target actually lost, after any temporary Stamina absorbed part of the damage. Use this to check Stamina thresholds, e.g. Target.Stamina + Damage is the Stamina before the hit.",
        },
        {
            name = "Full Damage",
            type = "number",
            desc = "The amount of damage dealt, after immunities and weaknesses, including any part absorbed by the target's temporary Stamina.",
        },
        {
            name = "Raw Damage",
            type = "number",
            desc = "The amount of damage dealt before the target's immunities and weaknesses were applied.",
        },
        {
            name = "Damage Type",
            type = "text",
            desc = "The type of damage dealt.",
            valueOptionsSource = "damageTypes",
        },
        {
            name = "Patron Damage",
            type = "boolean",
            desc = "True if this damage event was marked as patron damage (Acolyte class).",
        },
        {
            name = "Keywords",
            type = "set",
            desc = "The keywords used to apply the damage.",
        },
        {
            name = "Target",
            type = "creature",
            desc = "The target creature.",
        },
        {
            name = "Surges",
            type = "number",
            desc = "The number of surges applied to the damage.",
        },
        {
            name = "Edges",
            type = "number",
            desc = "The number of edges applied to the triggering damage ability.",
        },
        {
            name = "Banes",
            type = "number",
            desc = "The number of banes applied to the triggering damage ability.",
        },
        {
            name = "HasAbility",
            type = "boolean",
            desc = "True if the damage has an ability associated with it.",
        },
        {
            name = "Ability",
            type = "ability",
            desc = "The ability used to deal the damage. Only valid if HasAbility is true.",
        },
        {
            name = "Used Ability",
            type = "ability",
            desc = "The ability used to deal the damage. Only valid if HasAbility is true.",
            seealso = {"Ability"},
        },
        {
            name = "hasrolleddamage",
            type = "boolean",
            desc = "True if the damage came from a dice roll rather than flat damage.",
        },
        {
            name = "Damage Dice",
            type = "set",
            desc = "The die sizes rolled to produce this damage, e.g. 'd3' or 'd6'. Empty if the damage wasn't randomly rolled.",
        },
        {
            name = "HasCast",
            type = "boolean",
            desc = "True if a Cast (ActivatedAbilityCast) is associated with this damage.",
        },
        {
            name = "Cast",
            type = "spellcast",
            desc = "The cast context of the ability that dealt the damage. Only valid if HasCast is true.",
        },
        {       
            name = "Number of Attackers",
            type = "number",
            desc = "The number of attackers involved in this damage event.",
        },
    }
}

TriggeredAbility.RegisterTrigger{
    id = "rollpower",
    text = "Roll Power",
    symbols = {
        {
            name = "Natural Roll",
            type = "number",
            desc = "The dice roll without any modifiers.",
        },
        {
            name = "High Roll",
            type = "number",
            desc = "The highest result of the 2d10 rolled during the power roll.",
        },
        {
            name = "Low Roll",
            type = "number",
            desc = "The lowest result of the 2d10 rolled during the power roll.",
        },
        {
            name = "Surges",
            type = "number",
            desc = "The number of surges used (across all targets).",
        },
        {
            name = "Tier One",
            type = "boolean",
            desc = "True if there was a tier one result (on at least one target).",
        },
        {
            name = "Tier Two",
            type = "boolean",
            desc = "True if there was a tier two result (on at least one target).",
        },
        {
            name = "Tier Three",
            type = "boolean",
            desc = "True if there was a tier three result (on at least one target).",
        },
        {
            name = "Ability",
            type = "ability",
            desc = "The ability used for the Power Roll.",
        },
        {
            name = "Hero Token Reroll",
            type = "boolean",
            desc = "True if a Hero Token was spent to re-roll this test.",
        },
    }
}

TriggeredAbility.RegisterTrigger{
    id = "fallenon",
    text = "A Creature Lands on You From a Fall",
    symbols = {
        {
            name = "speed",
            type = "number",
            desc = "The distance of the fall in squares.",
        },
        {
            name = "fallingcreature",
            type = "creature",
            desc = "The creature that fell on this creature.",
        },
    }
}

--Fires on a squad minion when damage kills one or more minions of its squad.
--Kills from a single cast are batched (see AccumulateSquadMinionDeaths in
--MCDMCreature.lua): an area ability that empties several stamina bands across
--separate damage applications fires this ONCE per damage type group with the
--total number killed, dispatched on one member of the squad (the most
--recently damaged one), not on every member.
TriggeredAbility.RegisterTrigger{
    id = "squadminiondeaths",
    text = "Squad Minions Killed",
    symbols = {
        minionskilled = {
            name = "Minions Killed",
            type = "number",
            desc = "The number of minions of this creature's squad that were killed at the same time.",
        },
        damage = {
            name = "Damage",
            type = "number",
            desc = "The total damage of this type the squad's stamina pool took in this batch.",
        },
        damagetype = {
            name = "Damage Type",
            type = "text",
            desc = "The type of the damage that killed the minions. Untyped damage reads as 'none'.",
            valueOptionsSource = "damageTypes",
        },
        attacker = {
            name = "Attacker",
            type = "creature",
            desc = "The attacking creature. Only valid if Has Attacker is true.",
        },
        hasattacker = {
            name = "Has Attacker",
            type = "boolean",
            desc = "True if the damage has an attacker.",
        },
    },
    examples = {
        {
            script = "Minions Killed >= 2 and damage type is not fire",
            text = "The triggered ability only activates when two or more minions are killed at once by damage that is not fire.",
        },
    },
}

--redefine hitpoints as stamina.
CustomAttribute.RegisterAttribute{ id = "hitpoints", text = "Stamina", attributeType = "number", category = "Basic Attributes"}
CustomAttribute.DeregisterAttribute("armorClass")
CustomAttribute.DeregisterAttribute("initiativeBonus")
CustomAttribute.DeregisterAttribute("proficiencyBonus")
CustomAttribute.DeregisterAttribute("spellLevel")
CustomAttribute.DeregisterAttribute("spellcastingClasses")
CustomAttribute.DeregisterAttribute("spellsaveddc")
CustomAttribute.DeregisterAttribute("spellattackmod")

GameSystem.encumbrance = false
