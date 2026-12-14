local mod = dmhub.GetModLoading()

--This file implements Triggered Abilities. They build heavily on Activated Abilities, just that they occur
--in response to some trigger rather than when the player decides.

--- @class TriggeredAbility:ActivatedAbility
--- @field new fun(o?: table): TriggeredAbility
--- @field categorization string Always "Triggered Ability".
--- @field despawnBehavior string What to do when a targeted token despawns: "remove" or "corpse".
--- @field mandatory boolean|string If true, fires automatically; if false, prompts the player; if a string, uses that setting id.
--- @field waitForOtherCasts boolean If false, waits only for casts by or targeting its creature, not every cast.
--- @field triggerAfterCasts boolean If true, a prompted trigger waits until the abilities resolving when its event fired have finished, then checks its subject and trigger condition, picks targets and prompts. Its cost, action use and on/off switch are still checked when the event fires.
--- @field trigger string The event id that triggers this ability.
--- @field triggerFilter nil|string GoblinScript formula that must be truthy for the trigger to fire.
--- @field characterConditionRequired? string Condition id the subject must have for the trigger to fire ("none"/nil for no requirement); read with try_get.
--- @field whenActive? string "always" (default) or "combat": when the trigger can fire; read with try_get.
--- @field allowDuplicateTriggers? boolean If true, repeated prompts from this trigger are not deduplicated; read with try_get.
--- @field promptEndsWithTurn? boolean If true, an unanswered prompt ends when the turn it was raised in ends, instead of lasting through the next turn (TriggeredAbility.PromptTurnWatch); read with try_get.
--- @field abilityType? string Legacy ability type id from ActivatedAbility.StandardArgs ("none").
TriggeredAbility = RegisterGameType("TriggeredAbility", "ActivatedAbility")

TriggeredAbility.categorization = "Triggered Ability"
TriggeredAbility.despawnBehavior = "remove"
TriggeredAbility.DespawnBehaviors = {
    {
        id = "remove",
        text = "Remove Despawned Targets",
    },
    {
        id = "corpse",
        text = "Target Corpse",
    },
}

setting{
    id = "game:heroicresourcetriggers",
    classes = {"dmonly"},
    storage = "game",
    section = "Game",
    editor = "check",
    description = "Automated Heroic Resource Gains",
    default = true,
}

TriggeredAbility.mandatoryTriggerSettings = {
    {
        id = true,
        text = "Occurs Automatically",
    },
    {
        id = "local",
        text = "Automatic and Local",
    },
    {
        id = "prompt_remote",
        text = "Prompt Remote, Auto Local",
    },
    {
        id = false,
        text = "Prompt",
    },
    {
        id = "game:heroicresourcetriggers",
        text = "Automatic Heroic Resource Setting",
    }
}

--- Returns true if this triggered ability should fire automatically without prompting the player.
--- @return boolean
function TriggeredAbility:IsMandatory(token)
    local controlledHere = token ~= nil and TokenPromptControllerId(token) == nil
    if self.mandatory == true or self.mandatory == "local" or (self.mandatory == "prompt_remote" and controlledHere) then
        return true
    elseif self.mandatory == "prompt_remote" or self.mandatory == false then
        return false
    end

    --mandatory/automatic. Both booleans returned above, so this is a setting id.
    local mandatory = dmhub.GetSettingValue(self.mandatory --[[@as string]])
    return mandatory
end

--- Returns true if this triggered ability fires locally and should never be dispatched to a remote controller.
--- @return boolean
function TriggeredAbility:IsLocalOnly()
    return self.mandatory == "local"
end

--- @return boolean
function TriggeredAbility:MayBePrompted()
    if self.mandatory == true or self.mandatory == "local" then
        return false
    end

    return true
end

--- True when one of the trigger's own behaviors invokes another ability. An
--- invoke can open a prompt for the player even when the trigger itself is
--- mandatory, so the Monster AI must wait for it (see Trigger).
--- @return boolean
function TriggeredAbility:HasInvokeBehavior()
    for _,behavior in ipairs(self:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityInvokeAbilityBehavior" then
            return true
        end
    end
    return false
end

ActivatedAbility.OnTypeRegistered = function()
	TriggeredAbility.Types = {}

	for i,t in ipairs(ActivatedAbility.Types) do
		TriggeredAbility.Types[#TriggeredAbility.Types+1] = t
	end

	TriggeredAbility.Types[#TriggeredAbility.Types+1] = {
		id = 'momentary',
		text = 'Momentary Effect',
		createBehavior = function()
			return ActivatedAbilityApplyMomentaryEffectBehavior.new{
				name = "Momentary Effect",
				momentaryEffect = CharacterOngoingEffect.Create{}
			}
		end,
	}

	TriggeredAbility.TypesById = GetDropdownEnumById(TriggeredAbility.Types)
end

ActivatedAbility.OnTypeRegistered()


TriggeredAbility.TargetTypes = {
	{
		id = 'self',
		text = 'None/Self',
	},
	{
		id = 'all',
		text = 'Burst',
	},
	{
		--every creature in the encounter passing the target filter, ignoring range
		--and line of effect. Resolved in TriggeredAbility:Trigger (targetType 'map').
		id = 'map',
		text = 'All Creatures in Encounter',
	},
	{
		id = 'attacker',
		text = 'Creature Attacking Me',
		condition = function(ability)
			return ability.trigger == "attacked" or ability.trigger == "hit" or ability.trigger == "losehitpoints" or ability.trigger == "inflictcondition" or ability.trigger == "winded" or ability.trigger == "dying" or ability.trigger == "forcemove" or ability.trigger == "objectdestroyed"
		end,
	},
	{
		id = 'target',
		text = 'Target',
		condition = function(ability)
			return ability.trigger == "damage" or ability.trigger == "dealdamage" or ability.trigger == "movethrough" or ability.trigger == "pressureplate" or ability.trigger == "pressureplateoff" or ability.trigger == "linkedtrigger" or ability.trigger == "collide" or ability.silent
		end,
	},
    {
        id = 'pathmoved',
        text = 'Path Moved Along',
        condition = function(ability)
            return ability.trigger == "finishmove"
        end,
    },
    {
        id = 'pathmovednodest',
        text = 'Path Moved Along Excluding Destination',
        condition = function(ability)
            return ability.trigger == "finishmove"
        end,
    },
    {
        -- UI label is "The Trigger Subject" to match the trigger-level
        -- "Trigger Subject" field in the new editor (design doc rev 4 +
        -- gotcha 6). Data id stays `subject`; runtime token naming and
        -- the GoblinScript Subject symbol are unchanged.
        id = 'subject',
        text = 'The Trigger Subject',
        condition = function(ability)
            return ability:try_get("subject", "self") ~= "self"
        end,
    },
    {
        id = "aura",
        text = "Creatures in Aura",
        condition = function(ability)
            return ability.trigger == "casterendturnaura" or ability.trigger == "casterstartturnaura"
        end,
    },
    {
        -- "Targets of Triggering Ability": the triggered ability operates on
        -- whoever the triggering ability targeted (read from symbols.cast).
        -- Only meaningful for ability-use triggers, which carry a Cast.
        id = "casttargets",
        text = "Targets of Triggering Ability",
        condition = function(ability)
            return ability.trigger == "useability" or ability.trigger == "finishability" or ability.trigger == "castsignature"
        end,
    }
}

-- TriggeredAbility.triggers
--
-- Each entry declares an event the engine can fire a triggered ability
-- against. Schema (all fields optional unless marked):
--   id      (string, required)  -- runtime trigger identifier
--   text    (string, required)  -- editor-facing label
--   hide    (function -> bool)  -- conditionally hides the trigger from pickers
--   examples (list)             -- formula examples shown in the editor help
--   symbols (table)             -- payload symbols available in the condition
--                                  formula (and to GoblinScript at runtime)
--
-- Symbol entry schema (each value inside `symbols`):
--   name             (string, required)  -- display name; also the runtime
--                                            injection key after lowercasing
--                                            and stripping whitespace
--   type             (string, required)  -- one of: "number", "text",
--                                            "boolean", "set", "creature",
--                                            "path", "loc"
--   desc             (string)            -- in-editor description
--   valueOptionsSource (string)          -- compendium category id; surfaces
--                                            a dropdown in the Test Trigger
--                                            panel for "text" symbols
--   prose            (string | table)    -- prose phrase used by the
--                                            preview card, Mech View clause
--                                            attribution, and Test Trigger
--                                            result detail. String form for
--                                            simple nouns ("the damage").
--                                            Table {role, possessive} form
--                                            for irregular pronouns
--                                            (Self -> {role = "you",
--                                            possessive = "your"}).
--                                            New work should declare prose
--                                            here rather than in
--                                            GoblinScriptProse.lua's
--                                            centralised registration block.
--   prosePossessive  (string)            -- explicit possessive for dotted
--                                            access ("Attacker.Stamina"),
--                                            overriding the auto-derived
--                                            "<prose>'s" form. Use only when
--                                            "+'s" is wrong.
TriggeredAbility.triggers = {

	{
		id = "regainhitpoints",
		text = "Regain Stamina",
	},
	{
		id = "losehitpoints",
		text = "Lose Stamina",
        symbols = {
			damage = {
				name = "Damage",
				type = "number",
				desc = "The amount of damage taken when triggering this event.",
				prose = "the damage",
			},
			damagetype = {
				name = "Damage Type",
				type = "text",
				desc = "The type of damage taken when triggering this event.",
				valueOptionsSource = "damageTypes",
				prose = "the damage type",
			},
            keywords = {
                name = "Keywords",
                type = "set",
                desc = "The keywords used to apply the damage.",
                prose = "the damage keywords",
            },
            attacker = {
                name = "Attacker",
                type = "creature",
                desc = "The attacking creature. Only valid if Has Attacker is true.",
                prose = "the attacker",
            },
            hasattacker = {
                name = "Has Attacker",
                type = "boolean",
                desc = "True if the damage has an attacker.",
                prose = "there is an attacker",
            }
        },

        examples = {
            {
				script = "damage > 8 and (damage type is slashing or damage type is piercing)",
				text = "The triggered ability only activates if more than 8 damage was done and the damage was slashing or piercing damage."
			}
        },
	},
	{
		id = "zerohitpoints",
		text = "Drop to Zero Stamina",

        symbols = {
			damage = {
				name = "Damage",
				type = "number",
				desc = "The amount of damage taken when triggering this event.",
			},
			damagetype = {
				name = "Damage Type",
				type = "text",
				desc = "The type of damage taken when triggering this event.",
				valueOptionsSource = "damageTypes",
			},
        },

        examples = {
            {
				script = "damage > 8 and (damage type is slashing or damage type is piercing)",
				text = "The triggered ability only activates if more than 8 damage was done and the damage was slashing or piercing damage."
			}
        },

	},
	{
		--Map objects (Targetable components) only: fired by TargetableObject.TakeDamage
		--when the object's Stamina reaches 0. Objects never reach the creature death
		--branch (creature:IsDead is false for them), so zerohitpoints/creaturedeath
		--never fire on an object. The object's onDeath (delete/disable/open) waits
		--until this trigger's cast has finished.
		id = "objectdestroyed",
		text = "Destroyed (Objects)",

		symbols = {
			damage = {
				name = "Damage",
				type = "number",
				desc = "The amount of damage taken by the hit that destroyed the object.",
			},
			damagetype = {
				name = "Damage Type",
				type = "text",
				desc = "The type of damage that destroyed the object.",
				valueOptionsSource = "damageTypes",
			},
			attacker = {
				name = "Attacker",
				type = "creature",
				desc = "The creature that destroyed the object. Only valid if Has Attacker is true.",
				prose = "the attacker",
			},
			hasattacker = {
				name = "HasAttacker",
				type = "boolean",
				desc = "True if the damage that destroyed the object has an attacker.",
				prose = "there is an attacker",
			},
		},

		examples = {
			{
				script = "damage type is fire",
				text = "The triggered ability only activates if the object was destroyed by fire damage.",
			},
		},
	},
	{
		id = "kill",
		text = "Kill a Creature",
        symbols = {
            usedability = {
                name = "Used Ability",
                type = "ability",
                desc = "The ability used",
            },
                target = {
                name = "Victim",
                type = "creature",
                desc = "The creature being killed.",
            },
        },
	},
	{
		id = "creaturedeath",
		text = "Death",
        symbols = {
            attacker = {
                name = "Attacker",
                type = "creature",
                desc = "The attacking creature. Only valid if Has Attacker is true.",
                prose = "the attacker",
            },
            hasattacker = {
                name = "HasAttacker",
                type = "boolean",
                desc = "True if the damage has an attacker.",
                prose = "there is an attacker",
            },
        },
	},
	{
		id = "saveagainstdamage",
		text = "Made Reactive Roll Against damage",
	},
	{
		id = "move",
		text = "Begin Movement",
        symbols = {
            path = {
                name = "Path",
                type = "path",
                desc = "The path taken by the creature during movement.",
            }
        }
	},
	{
		id = "finishmove",
		text = "Complete Movement",

        symbols = {
            path = {
                name = "Path",
                type = "path",
                desc = "The path taken by the creature during movement.",
            }
        }
        
	},
    {
        id = "forcemove",
        text = "Force Moved",
		symbols = {
			type = {
				name = "Type",
				type = "string",
				desc = "The type of forced movement. May be 'push', 'pull', 'slide', or 'throw' (an object thrown with Throw Object)",
			},
			hasattacker = {
				name = "Has Attacker",
				type = "boolean",
				desc = "True if a creature is the one pushing/pulling/sliding",
			},
			attacker = {
				name = "Attacker",
				type = "creature",
				desc = "The creature who is causing the forced move to occur. Only valid if Has Attacker is true.",
			},
            vertical = {
                name = "Vertical",
                type = "boolean",
                desc = "True if the forced movement is vertical.",
            },
            distance = {
                name = "Distance",
                type = "number",
                desc = "The number of squares the creature was actually force moved.",
            },
            melee = {
                name = "Melee",
                type = "boolean",
                desc = "True if the ability that forced the movement had the Melee keyword.",
            },
            strike = {
                name = "Strike",
                type = "boolean",
                desc = "True if the ability that forced the movement had the Strike keyword.",
            },
		}
    },
	{
		id = "teleport",
		text = "Teleports",
		symbols = {
			path = {
				name = "Path",
				type = "path",
				desc = "The path from the creature's origin to its teleport destination.",
			},
		},
	},
	{
		id = "beginturn",
		text = "Start of Turn",
        symbols = {
            order = {
                name = "Order",
                type = "number",
                desc = "The number of the creature within the group of creatures taking their turn. 1 = first creature, 2 = second creature, and so forth.",
            },
        }
	},
	{
		id = "endturn",
		text = "End Turn",
	},
	{
		id = "beginround",
		text = "Begin Round",
		hide = function()
			return not GameSystem.HaveBeginRoundTrigger
		end,
	},
	{
		--Fires on every creature in initiative as the round ends, before round-scoped
		--effects expire and before the next round's "beginround". For "at the end of
		--each round" effects (Topaz Dragon's Topaz Flare).
		id = "endround",
		text = "End of Round",
		hide = function()
			return not GameSystem.HaveBeginRoundTrigger
		end,
	},
	{
		id = "endcombat",
		text = "End of Combat",
	},
	{
		id = "rollinitiative",
		text = "Draw Steel",
	},
	{
		id = "attack",
		text = "Attack an Enemy",
        symbols = {
            usedability = {
                name = "Used Ability",
                type = "ability",
                desc = "The ability used",
            },
                target = {
                name = "Target",
                type = "creature",
                desc = "The creature being Attacked.",
            },
        },
	},

	{
		id = "fumble",
		text = "Fumble an Attack",
		hide = function()
			--make sure our attack properties have a "fumble"
			local properties = GameSystem.GetRollProperties("attack", 0)
			for _,outcome in ipairs(properties:Outcomes()) do
				if outcome.failure and outcome.degree > 1 then
					return false
				end
			end

			return true
		end,
	},
	{
		id = "collide",
		text = "Collide with a Creature or Object",
        symbols = {
            speed = {
                name = "Speed",
                type = "number",
                desc = "The remaining speed of the creature when it collided.",
            },
            movementtype = {
                name = "Movement Type",
                type = "text",
                desc = "The type of forced movement that caused the collision: 'push', 'pull', or 'slide'.",
            },
            pusher = {
                name = "Pusher",
                type = "creature",
                desc = "The creature that pushed us into the object.",
            },
            target = {
                name = "Target",
                type = "creature",
                desc = "The creature or object on the other side of the collision. On the moving creature's trigger this is what it ran into; on the trigger of a creature that was hit, this is the creature that was moved into it. Only valid if Has Target is true.",
            },
            hastarget = {
                name = "Has Target",
                type = "boolean",
                desc = "True if the collision was with a creature or object token. False when the collision was with a wall or terrain, which has no token to expose.",
            },
            collidedwith = {
                name = "Collided With",
                type = "creaturelist",
                desc = "Every creature and object on the other side of the collision, for the rare case where more than one was hit at once.",
            },
            withobject = {
                name = "With Object",
                type = "boolean",
                desc = "True if the collision is with an object.",
            },
            withcreature = {
                name = "With Creature",
                type = "boolean",
                desc = "True if the collision is with a creature.",
            },
            nocollisiondamage = {
                name = "No Collision Damage",
                type = "boolean",
                desc = "True if everything collided with is an object that suppresses standard collision damage and runs its own collision behavior instead.",
            },
        },
	},
	{
		id = "wallbreak",
		text = "Break Through a Wall",
		symbols = {
			speed = {
				name = "Speed",
				type = "number",
				desc = "The stamina cost of breaking through the wall.",
			},
			wallType = {
				name = "Wall Type",
				type = "text",
				desc = "The solidity type of the wall: 'Thin' or 'Solid'.",
			},
			loc = {
				name = "Location",
				type = "loc",
				desc = "The location where the wall was broken.",
			},
		},
	},
	{
		id = "fall",
		text = "Land from a fall",
		symbols = {
			speed = {
				name = "Speed",
				type = "number",
				desc = "The distance of the fall in squares.",
			},
			landedoncreature = {
				name = "Landed on Creature",
				type = "boolean",
				desc = "True if the falling creature landed on top of another creature.",
			},
			landedoncreatures = {
				name = "Landed on Creatures",
				type = "creaturelist",
				desc = "The creatures that were landed on.",
			},
		},
	},
    {
        id = "pressureplate",
        text = "Stepped on a Pressure Plate",
        symbols = {
            target = {
                name = "Target",
                type = "creature",
                desc = "The creature that moved onto the pressure plate.",
            }
        }
    },
    {
        id = "pressureplateoff",
        text = "Stepped off a Pressure Plate",
        symbols = {
            target = {
                name = "Target",
                type = "creature",
                desc = "The creature that moved off the pressure plate.",
            }
        }
    }
}

function TriggeredAbility:GenerateManualVersion()
    local clone = DeepCopy(self)
    clone._tmp_temporaryClone = true
    clone.manualVersionOfTrigger = true

    clone.typeName = "ActivatedAbility"
    setmetatable(clone, ActivatedAbility.mt)

    local subjectType = self:try_get("subject", "self")
    if clone.targetType == "attacker" or clone.targetType == "subject" then
        clone.targetType = "target"
    elseif subjectType == "self" then
        clone.targetType = "self"
    elseif subjectType == "any" then
        clone.targetType = "target"
        clone.selfTarget = true
    elseif subjectType == "selfandheroes" then
        clone.targetType = "target"
        clone.targetAllegiance = "ally"
        clone.objectTarget = false
        clone.selfTarget = true
    elseif subjectType == "otherheroes" then
        clone.targetType = "target"
        clone.targetAllegiance = "ally"
        clone.objectTarget = false
        clone.selfTarget = false
    elseif subjectType == "selfandallies" then
        clone.targetType = "target"
        clone.targetAllegiance = "ally"
        clone.objectTarget = false
        clone.selfTarget = true
    elseif subjectType == "allies" then
        clone.targetType = "target"
        clone.targetAllegiance = "ally"
        clone.objectTarget = false
        clone.selfTarget = false
    elseif subjectType == "enemy" then
        clone.targetType = "target"
        clone.targetAllegiance = "enemy"
        clone.objectTarget = false
        clone.selfTarget = false
    elseif subjectType == "other" then
    end

    clone.range = clone:try_get("subjectRange", clone:try_get("range", "0"))

    clone.categorization = "Trigger"

    return clone
end

function TriggeredAbility.GetTriggerById(triggerid)
    for _,trigger in ipairs(TriggeredAbility.triggers) do
        if trigger.id == triggerid then
            return trigger
        end
    end
    
    return nil
end


function TriggeredAbility.RegisterTrigger(trigger)
	local index = #TriggeredAbility.triggers+1
	for i,entry in ipairs(TriggeredAbility.triggers) do
		if entry.id == trigger.id then
			index = i
			break
		end
	end
	TriggeredAbility.triggers[index] = trigger
	table.sort(TriggeredAbility.triggers, function(a,b) return a.text < b.text end)
end

TriggeredAbility.RegisterTrigger{
    id = "custom",
    text = "Custom Trigger",
    symbols = {
        {
            name = "Trigger Name",
            type = "text",
            desc = "The name of the trigger.",
        },
        {
            name = "Trigger Value",
            type = "number",
            desc = "A value associated with the trigger.",
        }
    }
}

--Fires once when a creature is added to the map from the bestiary (or an
--encounter), on the placing client only, so map loads and copies never re-fire it.
TriggeredAbility.RegisterTrigger{
    id = "placedonmap",
    text = "Placed on Map",
}

dmhub.RegisterEventHandler("spawnFromBestiary", function(charids)
    --Spawned tokens can take a few frames to appear; retry briefly for each one.
    local function dispatch(charid, attempts)
        if mod.unloaded then
            return
        end
        local token = dmhub.GetTokenById(charid)
        if token == nil or token.properties == nil then
            if attempts > 0 then
                dmhub.Schedule(0.1, function() dispatch(charid, attempts - 1) end)
            end
            return
        end
        token.properties:DispatchEvent("placedonmap", {})
    end

    for _,charid in ipairs(charids or {}) do
        dispatch(charid, 20)
    end
end)

TriggeredAbility.RegisterTrigger{
    id = "dealdamage",
    text = "Damage an Enemy",
    symbols = {
        {
            name = "Damage",
            type = "number",
            desc = "The amount of damage dealt.",
        },
        {
            name = "Damage Type",
            type = "text",
            desc = "The type of damage dealt.",
            valueOptionsSource = "damageTypes",
        },
        {
            name = "Keywords",
            type = "set",
            desc = "The keywords used to apply the damage.",
        },
        {
            name = "Target",
            type = "creature",
            desc = "The target of the damage.",
        },
    }
}

TriggeredAbility.RegisterTrigger{
    id = "winded",
    text = "Become Winded",
    symbols = {
        {
            name = "Damage",
            type = "number",
            desc = "The amount of damage dealt.",
        },
        {
            name = "Damage Type",
            type = "text",
            desc = "The type of damage dealt.",
            valueOptionsSource = "damageTypes",
        },
        {
            name = "Keywords",
            type = "set",
            desc = "The keywords used to apply the damage.",
        },
        {
            name = "Attacker",
            type = "creature",
            desc = "The creature which caused the winded condition.",
        },
    }
}

TriggeredAbility.RegisterTrigger{
    id = "dying",
    text = "Become Dying (Heroes Only)",
    symbols = {
        {
            name = "Damage",
            type = "number",
            desc = "The amount of damage dealt.",
        },
        {
            name = "Damage Type",
            type = "text",
            desc = "The type of damage dealt.",
            valueOptionsSource = "damageTypes",
        },
        {
            name = "Keywords",
            type = "set",
            desc = "The keywords used to apply the damage.",
        },
        {
            name = "Attacker",
            type = "creature",
            desc = "The creature which caused the dying condition.",
        },
    }
}

TriggeredAbility.RegisterTrigger{
    id = "startrespite",
    text = "Start Respite",
    symbols = {}
}

TriggeredAbility.RegisterTrigger{
    id = "endrespite",
    text = "End Respite",
    symbols = {
        {
            name = "XP Gained",
            type = "number",
            desc = "The amount of experience gained from this respite.",
        },
    }
}

-- Fired on the bearer of an ongoing effect OR a save-ends condition when
-- they fail a save check against that effect/condition (a save that did
-- NOT remove it). Fires once per failed save per source, so a creature
-- with multiple save_ends sources rolling one save per source will see
-- this trigger fire once per failure.
--
-- Authors put a CharacterModifier {behavior=trigger, triggeredAbility={trigger=savefail,...}}
-- inside the ongoing effect's or condition's modifiers[] and filter on
-- EffectName in conditionFormula to scope the handler to the specific
-- source.
--
-- Symbols installed when the trigger fires:
--   EffectName (text)    - the display name of the ongoing effect OR
--                          condition being saved against (e.g. "Stoned").
--   Caster (creature)    - original applier of the effect/condition when
--                          caster tracking is enabled (casterTracking on
--                          ongoing effects, trackCaster on conditions)
--                          and the caster token is still resolvable;
--                          otherwise the bearer (Self) is installed so
--                          Caster.X formulas still resolve safely.
--   SaveRoll (number)    - the actual save roll total that failed.
TriggeredAbility.RegisterTrigger{
    id = "savefail",
    text = "Fail Saving Throw",
    symbols = {
        {
            name = "EffectName",
            type = "text",
            desc = "The display name of the ongoing effect or condition being saved against. Use to scope the handler to one specific source, e.g. EffectName = \"Stoned\".",
            prose = "the effect name",
        },
        {
            name = "Caster",
            type = "creature",
            desc = "The original applier of the effect or condition when caster tracking is enabled; otherwise the bearer.",
            prose = "the caster",
        },
        {
            name = "SaveRoll",
            type = "number",
            desc = "The total of the save roll that failed.",
            prose = "the save roll",
        },
    },
    examples = {
        {
            script = "EffectName = \"Stoned\"",
            text = "The triggered ability only fires when the bearer fails a save against the Stoned condition.",
        },
    },
}

table.sort(TriggeredAbility.triggers, function(a,b) return a.text < b.text end)

function TriggeredAbility.GetTriggerDropdownOptions(includeNone)
	local result = {}

	if includeNone then
		result[#result+1] = {
			id = "none",
			text = "None",
		}
	end

	for _,item in ipairs(TriggeredAbility.triggers) do
		if item.hide == nil or (not item.hide()) then
			result[#result+1] = item
		end
	end

	table.sort(result, function(a,b)
		return a.text < b.text
	end)

	return result
end

TriggeredAbility.effects = {
	{
		id = "sethitpoints",
		text = "Set Hitpoints",
	}
}

ActivatedAbility.name = ""
ActivatedAbility.castingTime = "none"
TriggeredAbility.conditionFormula = ""
--For targetType "aura": when set (GoblinScript), target creatures within this many
--squares of the aura area's centre square instead of creatures inside the area.
TriggeredAbility.auraBurstRadius = ""
TriggeredAbility.save = 'none'
TriggeredAbility.savedc = '10'
TriggeredAbility.mandatory = true
--A hostile trigger is a harmful prompt forced on the creature (e.g. Bleeding
--damage) rather than a beneficial reaction offer. Its prompt shows a red icon,
--never ages out, and must be manually activated or dismissed.
TriggeredAbility.hostile = false
--If false, the trigger waits only for casts by or targeting its creature
--(and the cast it fired in), not every cast on this machine. Only for
--mandatory triggers that show nothing, such as the Monster Death rule.
TriggeredAbility.waitForOtherCasts = true
--If true, a prompted trigger runs once the abilities resolving when its event fired
--are done, so its condition and targets see the board after them (e.g. after a killing
--blow's push). A death trigger needs its creature kept on the map until then.
TriggeredAbility.triggerAfterCasts = false

function TriggeredAbility.OnDeserialize(self)
	ActivatedAbility.OnDeserialize(self)
end

function TriggeredAbility.Create(options)
	options = options or {}
	local args = ActivatedAbility.StandardArgs()
	args.trigger = "losehitpoints"
	for k,op in pairs(options) do
		args[k] = op
	end
	return TriggeredAbility.new(args)
end

local g_triggerDepth = 0
local g_triggerDepthFrame = -1

function TriggeredAbility:subjectHasRequiredCondition(subject, caster)
    if self:try_get("characterConditionRequired", "none") == "none" then
        return true
    end

    local conditionCaster = subject:HasCondition(self.characterConditionRequired)
    if self:try_get("characterConditionInflictedBySelf") then
        return conditionCaster == dmhub.LookupTokenId(caster)
    else
        return conditionCaster ~= false
    end
end

--- @return boolean True if this ability has at least one behavior flagged to
--- run when the triggered-ability prompt is dismissed (runOnDismiss). When
--- false, dismissing the trigger is a pure no-op.
function TriggeredAbility:HasDismissBehaviors()
    for _,behavior in ipairs(self.behaviors) do
        if behavior.runOnDismiss then
            return true
        end
    end
    return false
end

--Seconds a prompt stays up once the turn it belonged to has passed, for prompts
--that do not follow the hero rule below.
local PROMPT_TURN_GRACE_SECONDS = 6

--Seconds an accepted turn claim waits for the ended turn to pass. Under the 60s
--limit on its "turn-claim" marker (creature:TurnClaimResolving), so the Monster
--AI is still waiting when the claim lands.
local TURN_CLAIM_WAIT_SECONDS = 45

--Whose turn it is: nil with no live combat, false while the next turn is being
--chosen, else a key that is different for every turn taken.
--- @return nil|false|string key
--- @return InitiativeQueue|nil queue
local function CurrentTurnKey()
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then
        return nil, nil
    end
    if q:ChoosingTurn() then
        return false, q
    end
    return string.format("%s/%d/%s", tostring(q:try_get("guid")), q.turnNumber, tostring(q.currentTurn)), q
end

--A player's creature, or any creature fighting on the players' side: party
--heroes outside the default party are not playerControlled.
--- @param token CharacterToken
--- @param q InitiativeQueue
--- @return boolean
local function IsHeroSide(token, q)
    if token.playerControlled then
        return true
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    return initiativeid ~= nil and q.entries[initiativeid] ~= nil and q:IsEntryPlayer(initiativeid) == true
end

--- True if accepting this trigger takes the turn when another creature's ends
--- (Hesitation is Weakness).
--- @return boolean
function TriggeredAbility:ClaimsTurnAtTurnEnd()
    if self:try_get("trigger") ~= "endturn" then
        return false
    end
    for _,behavior in ipairs(self:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityInitiativeBehavior" and behavior:try_get("mode", "begin_turn") == "begin_turn" then
            return true
        end
    end
    return false
end

--- Prints a TRIGGERREJECT:: line saying why a start- or end-of-turn trigger did
--- not fire, so a bug report's log shows which check stopped it. Other events
--- fire too often to log every rejection, so they print nothing.
--- @param creature creature The creature the trigger belongs to.
--- @param ability TriggeredAbility
--- @param reason string
function TriggeredAbility.LogTurnTriggerRejected(creature, ability, reason)
    local trigger = ability:try_get("trigger")
    if trigger ~= "endturn" and trigger ~= "beginturn" then
        return
    end
    local token = dmhub.LookupToken(creature)
    printf("TRIGGERREJECT:: %s (%s) on %s: %s", tostring(ability.name), tostring(trigger),
        tostring(token ~= nil and token.charid or "?"), reason)
end

--- Watches the turns go by for one prompt. Make it when the prompt is raised and
--- call it as the prompt is watched: it returns nil while the prompt may stay up,
--- else the seconds it has left and why.
---
--- Ending a turn does not wait for prompts (David, 2026-11-23 playtest N12). A
--- hero's prompt outlives the turn it was raised in instead: it stays up through
--- the whole next turn, so another hero starting theirs does not take it away
--- (2026-11-05 playtest N4), and ends when that turn ends. The Monster AI starts
--- no turn while one is open (FindPendingPlayerTrigger in MonsterAIPanel.lua).
--- A turn claim ends as soon as someone else starts a turn: accepted later it
--- would take over a turn already under way.
--- Everything else ends 6s after another turn starts.
--- A trigger with promptEndsWithTurn (Subtle Relocation, which can prompt every
--- turn) ends as soon as the turn it was raised in ends, with no grace.
--- @param token CharacterToken
--- @param claimsTurn boolean
--- @param endedTurnToken CharacterToken|nil For a turn claim, the creature whose turn ended.
--- @param endsWithTurn boolean|nil The trigger's promptEndsWithTurn.
--- @return fun(): number|nil, string|nil
function TriggeredAbility.PromptTurnWatch(token, claimsTurn, endedTurnToken, endsWithTurn)
    local raisedKey, raisedQueue = CurrentTurnKey()

    if raisedQueue == nil or not IsHeroSide(token, raisedQueue) then
        local turnid = token.properties:GetResourceRefreshId("turn")
        local grace, reason = PROMPT_TURN_GRACE_SECONDS, "turn changed; 6s grace elapsed"
        if endsWithTurn then
            grace, reason = 0, "turn changed"
        end
        return function()
            if token.properties:GetResourceRefreshId("turn") ~= turnid
                and (dmhub.initiativeQueue == nil or not dmhub.initiativeQueue:ChoosingTurn()) then
                return grace, reason
            end
            return nil
        end
    end

    local guid = raisedQueue:try_get("guid")
    local endedEntry = nil
    if claimsTurn and endedTurnToken ~= nil and endedTurnToken.valid then
        endedEntry = InitiativeQueue.GetInitiativeId(endedTurnToken)
    end

    --The turn after the one the prompt was raised in, once it has started, and
    --the queue's turn count then.
    ---@type string|nil
    local nextKey = nil
    local nextNumber = 0

    --Ending with the turn it was raised in: watch that turn as if it were the next
    --one. Raised between turns (no key yet), the turn that starts next counts.
    if endsWithTurn and type(raisedKey) == "string" then
        nextKey = raisedKey
        nextNumber = raisedQueue.turnNumber
    end

    return function()
        local key, q = CurrentTurnKey()
        if q == nil or q:try_get("guid") ~= guid then
            return PROMPT_TURN_GRACE_SECONDS, "combat ended; 6s grace elapsed"
        end

        if claimsTurn then
            --Judged by whose turn it is, not only by when the prompt was raised: a
            --relayed event can reach this client after the next turn has started.
            if key and (key ~= raisedKey or (endedEntry ~= nil and q.currentTurn ~= endedEntry)) then
                return 0, "another turn started"
            end
            return nil
        end

        if nextKey == nil then
            if key and key ~= raisedKey then
                nextKey = key
                nextNumber = q.turnNumber
            end
        elseif key ~= nextKey then
            if q.turnNumber < nextNumber then
                --That turn was cancelled or reverted; the next one is still to come.
                nextKey = nil
            else
                return 0, "the turn after it ended"
            end
        end
        return nil
    end
end

--- Holds an accepted turn claim until the turn that raised it has passed. The
--- client ending that turn writes initiative too; a claim written before it saw
--- the turn pass crossed that write, leaving the claimant's turn current with the
--- monsters' side to pick, and the Monster AI played it (AH6SYXTP). Yields.
--- Returns false if the claim is no longer good: someone else's turn has started.
--- @param watch fun(): number|nil, string|nil The prompt's PromptTurnWatch.
--- @return boolean
function TriggeredAbility.WaitToClaimTurn(watch)
    local deadline = dmhub.Time() + TURN_CLAIM_WAIT_SECONDS
    while true do
        if watch() ~= nil then
            return false
        end
        if not CurrentTurnKey() then
            --The next turn is being chosen.
            return true
        end
        if dmhub.Time() >= deadline then
            --The ending client is holding its turn (a villain action, a cast) or is
            --gone. Claim now; NextInitiative leaves a claimed turn alone.
            printf("TURNCLAIM:: the ended turn did not pass in %ds; claiming anyway", TURN_CLAIM_WAIT_SECONDS)
            return true
        end
        coroutine.yield(0.1)
    end
end

--The sustain coroutines below register the prompt ids they are watching here.
--Session-local by nature: a restart or Lua reload that kills the coroutines
--also empties this table, which is exactly what marks any surviving prompts
--as orphaned -- see ActivateOrphanedTrigger.
local g_liveTriggerWatchers = {}

--Encode a trigger's execution context so it can be persisted (on the
--ActiveTrigger record or in remoteInvokes) and rebuilt in another session or
--on another machine: GenerateSymbols function wrappers are unwrapped to their
--underlying creatures, and SerializeEventValue converts live tokens/creatures
--into string refs which DeserializeEventValue resolves back to live objects.
--While the Director has the game frozen, ActivatedAbility:Cast refuses this
--client's casts (the same test). An accepted prompt that executed then would
--be consumed and lost (237AHPF5: Judgment accepted, never cast), so the prompt
--watcher holds an accepted answer until the game is unfrozen.
local function CastsRefusedByFreeze()
	return dmhub.frozen and not IsDMOrPlayerHost()
end

local function SerializeTriggerContext(symbols, targets)
	local visited = {}
	local serializedSymbols = {}
	for k,v in pairs(symbols or {}) do
		if type(v) == "function" then
			--GenerateSymbols wrappers: unwrap to the underlying creature so it
			--serializes as a charid ref rather than being dropped.
			local unwrapped = nil
			pcall(function() unwrapped = v("self") end)
			v = unwrapped
		end
		serializedSymbols[k] = SerializeEventValue(v, visited)
	end

	local serializedTargets = {}
	for _,entry in ipairs(targets or {}) do
		serializedTargets[#serializedTargets+1] = {
			loc = entry.loc,
			token = SerializeEventValue(entry.token, visited),
			--lets the receiver distinguish "never had a token" (loc-only
			--targets, e.g. pathmoved) from "the token despawned in transit".
			hadToken = entry.token ~= nil,
		}
	end

	return serializedSymbols, serializedTargets
end

--Triggers that fire as the subject STARTS to move, so subjectRange has to be
--measured from where it set off.
local g_departureTriggers = {
    move = true,
    teleport = true,
    teleportmove = true,
}

--Events dispatched on the creature using an ability (most carry it as usedability).
local g_abilityUserTriggers = {
    useability = true,
    targetwithability = true,
    finishability = true,
    dealdamage = true,
    attack = true,
    rollpower = true,
}

--Distance for a subjectRange gate. On a departure trigger the subject's token
--may already sit at its destination -- the observer's client applies the moved
--location before draining its triggeredEvents queue -- so measure from
--path.steps[1], the square it left. No path, or any other trigger, uses the
--live token, unless the subject used the ability from another creature's space (below).
--How tall a token is for range purposes, in squares. Objects count as one square
--tall, as targeting has always treated them.
local function RangeHeightInTiles(tok)
    if tok.isObject then
        return 1
    end
    return math.max(1, tok.tileSize or 1)
end

--Squares of height between two bodies: 0 when their heights overlap, 1 when one
--is right on top of the other. The same rule as RuleUtils.VerticalGapInTiles, which
--ability targeting uses; repeated here so these base rules don't need the DS layer.
local function VerticalGapInTiles(aAltitude, aHeight, bAltitude, bHeight)
    return math.max(0, bAltitude - (aAltitude + aHeight - 1), aAltitude - (bAltitude + bHeight - 1))
end

--token:Distance is flat, so a creature far above or below would count as
--adjacent (KQQJU7BS). Like ability range, use the larger of the two.
local function WithVerticalGap(distance, gapInTiles)
    return math.max(distance, gapInTiles * dmhub.unitsPerSquare)
end

local function RawSubjectRangeDistance(triggerName, subjectToken, casterToken, symbols)
    local subjectHeight = RangeHeightInTiles(subjectToken)
    local casterHeight = RangeHeightInTiles(casterToken)

    --A subject using an ability as if it stood in another creature's space is measured
    --from that space. Only for events whose subject is the ability's user: a damage
    --event on the victim carries the ability too.
    if g_abilityUserTriggers[triggerName] then
        --power-roll events carry the ability as "ability" rather than "usedability".
        local usedAbility = symbols and (symbols.usedability or symbols.ability) or nil
        local actingFromId = nil
        local isAbility = false
        if type(usedAbility) == "table" then
            actingFromId = rawget(usedAbility, "actingFromTokenId")
            --pcall: some events pass a plain symbol table, which has no IsDerivedFrom.
            pcall(function() isAbility = usedAbility.IsDerivedFrom("ActivatedAbility") == true end)
        end
        local actingFromToken = nil
        if actingFromId ~= nil then
            actingFromToken = dmhub.GetTokenById(actingFromId)
        elseif not isAbility then
            --A strike event passes the ability as a symbol table with no actingFromTokenId, so
            --ask the open cast instead (known only on the casting client). A real ability without
            --actingFromTokenId, such as a trigger firing mid-cast, is measured from the subject.
            actingFromToken = ActivatedAbility.ActingFromToken(subjectToken.charid)
        end
        if actingFromToken ~= nil then
            local actingFromHeight = RangeHeightInTiles(actingFromToken)
            local gap = VerticalGapInTiles(actingFromToken.altitude, actingFromHeight, casterToken.altitude, casterHeight)
            return WithVerticalGap(actingFromToken:Distance(casterToken), gap)
        end
    end

    if not g_departureTriggers[triggerName] then
        local gap = VerticalGapInTiles(subjectToken.altitude, subjectHeight, casterToken.altitude, casterHeight)
        return WithVerticalGap(subjectToken:Distance(casterToken), gap)
    end

    --pcall: PathMoved has no default for 'path', so reading it can raise.
    local steps = nil
    local size = 1
    local pathMoved = symbols and symbols.path
    if pathMoved ~= nil then
        pcall(function()
            steps = pathMoved.path.steps
            size = pathMoved.size or 1
        end)
    end

    if steps == nil or #steps == 0 then
        local gap = VerticalGapInTiles(subjectToken.altitude, subjectHeight, casterToken.altitude, casterHeight)
        return WithVerticalGap(subjectToken:Distance(casterToken), gap)
    end

    --Path step altitudes are measured from their own floor, so compare them with
    --floorAltitude rather than the map-wide altitude.
    local origin = steps[1]
    local originGap = VerticalGapInTiles(origin.altitude, subjectHeight, casterToken.floorAltitude, casterHeight)
    if size <= 1 then
        return WithVerticalGap(casterToken:Distance(origin), originGap)
    end

    --A size-N token covers N x N squares from that step; take the nearest.
    local result = nil
    for i = 1, size do
        for j = 1, size do
            local distance = casterToken:Distance(origin:dir(i - 1, j - 1))
            if result == nil or distance < result then
                result = distance
            end
        end
    end

    return WithVerticalGap(result, originGap)
end

--Safe wrapper: token:Distance can raise or return nil when either token's
--map object is gone or not yet built (a minion Explosive Parade just removed,
--a monster EotW is still spawning). Treat that as out of range, so the
--trigger is skipped instead of erroring and aborting the caller (it used to
--kill the EotW host beat that spawns the next part's monsters).
---@return number
local function SubjectRangeDistance(triggerName, subjectToken, casterToken, symbols)
    local ok, distance = pcall(RawSubjectRangeDistance, triggerName, subjectToken, casterToken, symbols)
    distance = ok and tonumber(distance) or nil
    if distance == nil then
        return math.huge
    end
    return distance
end

--- Options for TriggeredAbility:Trigger. Every field is optional (nil options = {}).
--- @class TriggeredAbilityTriggerOptions
--- @field complete nil|function
--- @field debugLog nil|table Receives {name, success, reason} records when set.
--- @field remoteExecution nil|{targets: table, dismiss: boolean, alreadyPaid: boolean, freeTriggeredAction: boolean|nil, aiActivityId: string|false|nil, aiReactionId: string|false|nil} An accepted trigger shipped to this client to execute.
--- @field aiActivityId nil|string
--- @field aiReactionId nil|string
--- @field aiReactionForceComplete nil|boolean Completion writes the marker even when this client cannot see it (a mandatory trigger's marker; see Trigger).
--- @field aiReactionAbility nil|string The ability name a force-completed marker records.
--- @field alreadyPaid nil|boolean
--- @field holdDurationEffects nil|boolean A power roll trigger's "trigger before" ability: its Ability Duration Effects last until the roll it answers has resolved, not just until it finishes.
--- @field freeTriggeredAction nil|boolean Set by Trigger when the prompt was taken as a free triggered action: the cast does not spend the triggered action.
--- @field triggerDispatched nil|boolean Set by Trigger once a cast is started or scheduled; that cast answers complete.
--- @field triggerPrompting nil|boolean Set by Trigger while a prompt is open; the prompt's end answers complete.
--- @field promptId nil|string Set with triggerPrompting: the id of the prompt in the caster's available triggers.
--- @field evaluatingAfterCasts nil|boolean Set on the second run of a triggerAfterCasts trigger, so it does not wait again.
--- @field gatedByModifier nil|boolean Set by CharacterModifier:TriggerEvent, whose TriggerGatesPass a triggerAfterCasts trigger runs again after waiting.

--- The square at the centre of an area: the one of its squares nearest the mean of
--- them all (the exact centre of an odd cube or burst). nil for an empty area.
--- @param area LuaShape
--- @return Loc|nil
function TriggeredAbility.AreaCenterLoc(area)
    local locs = area ~= nil and area.locations or nil
    if locs == nil or #locs == 0 then
        return nil
    end

    local sx, sy = 0, 0
    for _,loc in ipairs(locs) do
        sx = sx + loc.x
        sy = sy + loc.y
    end
    local mx, my = sx / #locs, sy / #locs

    local best, bestDist = nil, nil
    for _,loc in ipairs(locs) do
        local d = (loc.x - mx)*(loc.x - mx) + (loc.y - my)*(loc.y - my)
        if bestDist == nil or d < bestDist then
            best, bestDist = loc, d
        end
    end
    return best
end

--auraControllerToken: token controlling an aura this is triggered from, or can be nil for a regular trigger attached to the creature it's triggering on.
--- Fires this trigger for creature. argOptions.complete, when given, is a
--- callback the caller waits on (the trigger-before flows: the triggering
--- roll is held until it runs). It is called exactly once on EVERY route:
--- after the cast finishes, or at once if the trigger does not fire (a gate
--- or its condition fails) or its prompt ends without a cast. A caller never
--- has to guess whether it will come.
--- @param characterModifier CharacterModifier
--- @param creature Creature
--- @param symbols table
--- @param auraControllerToken nil|CharacterToken
--- @param modContext table
--- @param argOptions TriggeredAbilityTriggerOptions
--- @return nil
function TriggeredAbility:Trigger(characterModifier, creature, symbols, auraControllerToken, modContext, argOptions)
    argOptions = argOptions or {}
    local complete = argOptions.complete
    if complete == nil then
        return self:TriggerUnguarded(characterModifier, creature, symbols, auraControllerToken, modContext, argOptions)
    end

    local completed = false
    argOptions.complete = function()
        if completed then
            return
        end
        completed = true
        complete()
    end

    self:TriggerUnguarded(characterModifier, creature, symbols, auraControllerToken, modContext, argOptions)

    --Not handed to a cast and no prompt still open: the trigger did not fire.
    if not argOptions.triggerDispatched and not argOptions.triggerPrompting then
        argOptions.complete()
    end
end

--- The body of Trigger. argOptions.triggerDispatched is set once a cast is
--- started or scheduled (that cast then calls argOptions.complete), and
--- argOptions.triggerPrompting while a prompt is open for the player.
--- @param characterModifier CharacterModifier
--- @param creature Creature
--- @param symbols table
--- @param auraControllerToken nil|CharacterToken
--- @param modContext table
--- @param argOptions TriggeredAbilityTriggerOptions
--- @return nil
function TriggeredAbility:TriggerUnguarded(characterModifier, creature, symbols, auraControllerToken, modContext, argOptions)

    argOptions = argOptions or {}

	local casterToken = dmhub.LookupToken(creature)
	if casterToken == nil then
        if argOptions.debugLog then
            argOptions.debugLog[#argOptions.debugLog+1] = {
                name = self.name,
                success = false,
                reason = "Creature not found",
            }
        end
		return
	end

	--Remote execution: an accepted trigger shipped to this client because it
	--controls the caster (see SendTriggerCastToController). The dispatching
	--machine already validated the gates, offered the prompt, and recorded
	--the acceptance -- jump straight to executing the cast with the shipped
	--targets and symbols so the interactive stages (placement pickers, roll
	--dialogs) open on this machine. The gates are not re-evaluated here: the
	--triggering subject may have despawned in transit (e.g. the dead minion
	--that triggered Rise!), which would spuriously fail them.
	if argOptions.remoteExecution ~= nil then
		local remoteExecution = argOptions.remoteExecution
		---@cast remoteExecution -nil

		symbols = table.shallow_copy(symbols or {})
		symbols.mode = symbols.mode or 1
		if symbols.subject == nil then
			symbols.subject = creature
		end

		self:ExecuteTriggerCast{
			dismiss = remoteExecution.dismiss,
			argOptions = {
				alreadyPaid = remoteExecution.alreadyPaid,
				freeTriggeredAction = remoteExecution.freeTriggeredAction,
				aiActivityId = remoteExecution.aiActivityId,
				aiReactionId = remoteExecution.aiReactionId,
			},
			casterToken = casterToken,
			symbols = symbols,
			targets = remoteExecution.targets,
			characterModifier = characterModifier,
			creature = creature,
			auraControllerToken = auraControllerToken,
			modContext = modContext or {},
		}

		--A dismissed trigger only executes its On Dismiss behaviors; it does
		--not count as "using" the ability, so skip the finishability event.
		if not remoteExecution.dismiss then
			creature:DispatchEvent("finishability", {usedability = self, partofanotherability = false, outerability = ActivatedAbility.NoOuterAbility()})
		end

		return
	end

    local subjectTarget = self:try_get("subject", "self")
    ---@type creature|nil
    local subject = symbols and symbols.subject

    if subject == creature then
        subject = nil
    end

    if subject ~= nil and subjectTarget == "self" then
        if argOptions.debugLog then
            argOptions.debugLog[#argOptions.debugLog+1] = {
                name = self.name,
                success = false,
                reason = "Not self as subject",
            }
        end

        return
    end

    if subject == nil and subjectTarget ~= "self" and subjectTarget ~= "any" and subjectTarget ~= "selfandallies" and subjectTarget ~= "selfandheroes" then
        if argOptions.debugLog then
            argOptions.debugLog[#argOptions.debugLog+1] = {
                name = self.name,
                success = false,
                reason = "Wrong subject",
            }
        end

        return
    end

    if not self:subjectHasRequiredCondition(subject or creature, creature) then
        if argOptions.debugLog then
            local conditionInfo = dmhub.GetTable(CharacterCondition.tableName)[self:try_get("characterConditionRequired", "none")]
            local conditionName = conditionInfo and conditionInfo.name or self:try_get("characterConditionRequired", "none")
            argOptions.debugLog[#argOptions.debugLog+1] = {
                name = self.name,
                success = false,
                reason = "Subject does not have " .. conditionName,
            }
        end

        return
    end

    local subjectToken

    if subject ~= nil then
        subjectToken = dmhub.LookupToken(subject)
        if subjectToken == nil then

            if argOptions.debugLog then
                argOptions.debugLog[#argOptions.debugLog+1] = {
                    name = self.name,
                    success = false,
                    reason = "No subject token",
                }
            end

            return
        end
        local subjectRangeFormula = self:try_get("subjectRange", "")
        if self:try_get("trigger", "") == "enterwithinrange" then
            --The mover's path was already checked against this range
            --(creature:DispatchEnterWithinRange), once per distinct range on the
            --observer, so answer only the dispatch made for this trigger's own range.
            local range = 1
            if trim(tostring(subjectRangeFormula)) ~= "" then
                range = tonumber(ExecuteGoblinScript(subjectRangeFormula, creature:LookupSymbol(symbols), 1, "Calculate Subject Range")) or 1
            end
            local enterRange = symbols and tonumber(rawget(symbols, "enterrange")) or nil
            if enterRange == nil or math.abs(enterRange - range) > 0.001 then
                if argOptions.debugLog then
                    argOptions.debugLog[#argOptions.debugLog+1] = {
                        name = self.name,
                        success = false,
                        reason = "Out of range",
                    }
                end
                return
            end
        elseif subjectRangeFormula ~= "" then
            local range = ExecuteGoblinScript(subjectRangeFormula, creature:LookupSymbol(symbols), nil, "Calculate Subject Range")
            if range ~= nil then
                local distance = SubjectRangeDistance(self:try_get("trigger", ""), subjectToken, casterToken, symbols)
                range = tonumber(range) --[[@as number]] -- a range formula evaluates to a number
                if distance > range then
                    --out of range.

                    if argOptions.debugLog then
                        argOptions.debugLog[#argOptions.debugLog+1] = {
                            name = self.name,
                            success = false,
                            reason = "Out of range",
                        }
                    end

                    return
                end
            end
        end

        if subjectTarget == "selfandallies" or subjectTarget == "allies" then
            --Allegiance, not just sides: under Memory Thief a creature's own side may not count as its allies.
            if not IsAllyOf(casterToken, subjectToken) then
                if argOptions.debugLog then
                    argOptions.debugLog[#argOptions.debugLog+1] = {
                            name = self.name,
                            success = false,
                            reason = "Not an ally",
                        }
                end

                return
            end
        elseif subjectTarget == "enemy" then
            if not IsEnemyOf(casterToken, subjectToken) then
                if argOptions.debugLog then
                    argOptions.debugLog[#argOptions.debugLog+1] = {
                        name = self.name,
                        success = false,
                        reason = "Not an enemy",
                    }
                end

                return
            end
        elseif subjectTarget == "selfandheroes" or subjectTarget == "otherheroes" then
            if not subjectToken.properties:IsHero() then

                if argOptions.debugLog then
                    argOptions.debugLog[#argOptions.debugLog+1] = {
                        name = self.name,
                        success = false,
                        reason = "Subject not a hero",
                    }
                end

                return
            end
        end

        --A turn claim can't follow a turn the same ability started: one Shadow's
        --Hesitation Is Weakness turn can't be followed by another's.
        if self:ClaimsTurnAtTurnEnd() and subjectToken.properties:TurnClaimedBy() == string.lower(self.name) then
            if argOptions.debugLog then
                argOptions.debugLog[#argOptions.debugLog+1] = {
                    name = self.name,
                    success = false,
                    reason = "Subject's turn was started by this ability",
                }
            end
            return
        end
    end

    --A triggered action can't be taken off a creature the owner is barred from using as a
    --trigger (a "Can Use As Trigger" filter, e.g. Flighty). The creature that set it off is
    --the event's subject or attacker. Mandatory and hostile triggers are not actions taken.
    if (not self:IsMandatory(casterToken)) and (not self:try_get("hostile", false)) and self:IsTriggeredAction() then
        --pairs over fixed keys, not ipairs: a nil subject would stop ipairs before the attacker.
        for _, source in pairs({subject = subject, attacker = symbols and symbols.attacker}) do
            if type(source) == "function" then
                source = source("self")
            end
            local sourceToken = source ~= nil and dmhub.LookupToken(source) or nil
            if sourceToken ~= nil and not creature:CanUseAsTrigger(sourceToken.properties) then
                if argOptions.debugLog then
                    argOptions.debugLog[#argOptions.debugLog+1] = {
                        name = self.name,
                        success = false,
                        reason = "Cannot use " .. tostring(sourceToken.name) .. " as a trigger",
                    }
                end
                return
            end
        end
    end

	modContext = modContext or {}
	--The event's own table, kept for a triggerAfterCasts rerun (see below).
	local eventSymbols = symbols
	symbols = table.shallow_copy(symbols or {})
    symbols.mode = symbols.mode or 1

    if symbols.subject == nil then
        symbols.subject = creature
    end

	if trim(self.conditionFormula) ~= "" then
		local condition = ExecuteGoblinScript(self.conditionFormula, creature:LookupSymbol(symbols), 0, "Trigger condition")
		if tonumber(condition) == 0 then
			--we fail the trigger condition
			TriggeredAbility.LogTurnTriggerRejected(creature, self, string.format("condition '%s' failed", tostring(self.conditionFormula)))

            if argOptions.debugLog then
                argOptions.debugLog[#argOptions.debugLog+1] = {
                    name = self.name,
                    success = false,
                    reason = "Trigger condition failed",
                }
            end

			return
		end
	end

	local targets

	if self.targetType == 'all' then
		targets = {}
		local range = self:GetRange(creature)
		--allTokens leaves out map objects; a trigger that can target objects
		--("each creature and object in the area") has to look at them too.
		--TargetPassesFilter still decides which objects it can actually hit.
		local candidates = cond(self.objectTarget, dmhub.allTokensIncludingObjects, dmhub.allTokens)
		for i,tok in ipairs(candidates) do
			if (tok.id ~= casterToken.charid or self:try_get("selfTarget", false)) and self:TargetPassesFilter(casterToken, tok, symbols) and range >= tok:Distance(casterToken) then
				targets[#targets+1] = {
					loc = tok.loc,
					token = tok,
				}
			end
		end
	elseif self.targetType == 'map' then
		--"All Creatures in Encounter": every creature passing the target filter,
		--with no range or line of effect (Ravenous Horde's end-of-round zombies
		--beside each marked hero). In combat only creatures in initiative count,
		--the same rule the action bar applies to a cast "map" ability.
		targets = {}
		local q = dmhub.initiativeQueue
		if q ~= nil and q.hidden then
			q = nil
		end
		for _,tok in ipairs(dmhub.allTokens) do
			local inEncounter = q == nil or q:HasInitiative(InitiativeQueue.GetInitiativeId(tok))
			if inEncounter and (tok.id ~= casterToken.charid or self:try_get("selfTarget", false)) and self:TargetPassesFilter(casterToken, tok, symbols) then
				targets[#targets+1] = {
					loc = tok.loc,
					token = tok,
				}
			end
		end
    elseif self.targetType == 'subject' and subjectToken ~= nil then
        --The subject is predetermined, but the authored target filters
        --(Target Filter / Ability Filters / Reasoned Filters) still gate
        --the trigger: a subject failing them means it does not fire.
        if not self:TargetPassesAuthoredFilters(casterToken, subjectToken, symbols) then
            if argOptions.debugLog then
                argOptions.debugLog[#argOptions.debugLog+1] = {
                    name = self.name,
                    success = false,
                    reason = "Subject fails target filter",
                }
            end
            return
        end
        targets = {
            {
                loc = subjectToken.loc,
                token = subjectToken,
            }
        }
    elseif self.targetType == "aura" then
        print("AURA:: CASTING...")
        local aura = symbols.aura
        if aura == nil then
            print("AURA:: Could not find aura in triggered ability.", self.name)

            if argOptions.debugLog then
                argOptions.debugLog[#argOptions.debugLog+1] = {
                    name = self.name,
                    success = false,
                    reason = "No aura found",
                }
            end
            return
        end

        --auraBurstRadius: target everyone within that many squares of the centre of
        --the aura's area instead of everyone inside it ("explodes in a 5 burst
        --centered on the center of the cube", Topaz Dragon's Thermal Exchange).
        local burstCenter = nil
        local burstRadius = nil
        if trim(tostring(self:try_get("auraBurstRadius", ""))) ~= "" then
            burstRadius = ExecuteGoblinScript(self.auraBurstRadius, creature:LookupSymbol(symbols), 0, "Aura burst radius")
            burstCenter = TriggeredAbility.AreaCenterLoc(aura.area)
        end

        local tokens = dmhub.allTokens
        for i,tok in ipairs(tokens) do
            local inArea
            if burstCenter ~= nil then
                inArea = (tonumber(tok:Distance(burstCenter)) or 999) <= burstRadius
            else
                inArea = aura.area:ContainsToken(tok)
            end
            if tok.id ~= casterToken.charid and inArea and self:TargetPassesFilter(casterToken, tok, symbols) then
                targets = targets or {}
                targets[#targets+1] = {
                    loc = tok.loc,
                    token = tok,
                }
            end
        end

        if targets == nil or #targets == 0 then
            print("AURA:: NO TARGETS FOUND IN AURA")
            return
        end

        print("AURA:: FOUND", #targets)
        
    elseif self.targetType == 'pathmoved' or self.targetType == 'pathmovednodest' then
        local path = symbols.path
        if path ~= nil and path.path ~= nil then
            path = path.path
            print("PATH::", path)
            targets = {}
            for i,step in ipairs(path.steps) do
                targets[#targets+1] = {
                    loc = step
                }
            end

            if self.targetType == 'pathmovednodest' and #targets > 0 then
                targets[#targets] = nil
            end
        end

    elseif self.targetType == 'abilitycaster' or self.targetType == 'abilitytarget' or self.targetType == 'triggerer' or self.targetType == 'departedcreature' then
        --Contextual creature installed on the firing modifier at roll time
        --(modifier-fired custom triggers; see InstallSymbolsFromContext in
        --DSRollDialog), or carried directly on the trigger event payload
        --(departadjacent's departedcreature). Either way the id names a
        --creature symbol to look up. Subject-hood stays with the owner --
        --this choice is purely who the effect lands on.
        local contextTarget = symbols and symbols[self.targetType]
        if type(contextTarget) == "function" then
            contextTarget = contextTarget("self")
        end
        local contextToken = nil
        if contextTarget ~= nil then
            contextToken = dmhub.LookupToken(contextTarget)
        end
        if contextToken == nil then
            if argOptions.debugLog then
                argOptions.debugLog[#argOptions.debugLog+1] = {
                    name = self.name,
                    success = false,
                    reason = self.targetType .. " not available",
                }
            end
            return
        end

        if not self:TargetPassesAuthoredFilters(casterToken, contextToken, symbols) then
            if argOptions.debugLog then
                argOptions.debugLog[#argOptions.debugLog+1] = {
                    name = self.name,
                    success = false,
                    reason = "Target fails target filter",
                }
            end
            return
        end

        targets = {
            {
                loc = contextToken.loc,
                token = contextToken,
            }
        }

	elseif self.targetType == 'attacker' or self.targetType == 'target' then
		if symbols[self.targetType] == nil then

            if argOptions.debugLog then
                argOptions.debugLog[#argOptions.debugLog+1] = {
                    name = self.name,
                    success = false,
                    reason = self.targetType .. " not available",
                }
            end

			return
		end

		local attackerCreature = symbols[self.targetType]
        if type(attackerCreature) == "function" then
            attackerCreature = attackerCreature("self")
        end
		local attackerToken = dmhub.LookupToken(attackerCreature)

		if attackerToken == nil then

            if argOptions.debugLog then
                argOptions.debugLog[#argOptions.debugLog+1] = {
                    name = self.name,
                    success = false,
                    reason = "No attacker token",
                }
            end

			return
		end
		
		targets = {
			{
				loc = attackerToken.loc,
				token = attackerToken,
			}
		}

	elseif self.targetType == 'casttargets' then
		--"Targets of Triggering Ability": build the target list from the Cast
		--object carried by the trigger event. Ability-use triggers (useability,
		--finishability, castsignature) pass symbols.cast, letting a triggered
		--ability operate on whoever the triggering ability targeted.
		targets = {}
		local triggeringCast = symbols and symbols.cast
		if triggeringCast ~= nil then
			for _,castTarget in ipairs(triggeringCast:try_get("targets", {})) do
				if castTarget.token ~= nil and castTarget.token.valid then
					targets[#targets+1] = { loc = castTarget.token.loc, token = castTarget.token }
				end
			end
		end
	else
		targets = {
			{
				loc = casterToken.loc,
				token = casterToken,
			},
		}
	end

	--"Fire after other abilities finish": it passed every check now, so wait for the
	--abilities resolving now, then run it again from the top: it must still pass every
	--check, and picks its targets, on the board they leave. Not when something waits on
	--its answer (a held roll, an AI turn, a turn start): waiting would stall that.
	local aiWaitsOnAnswer = casterToken.playerControlled
		and type(symbols.aiActivityId) == "string" and symbols.aiActivityId ~= ""
	if self.triggerAfterCasts and self:MayBePrompted() and not argOptions.evaluatingAfterCasts
		and argOptions.complete == nil and not aiWaitsOnAnswer
		and rawget(symbols, "eventwaitid") == nil then
		if argOptions.debugLog then
			argOptions.debugLog[#argOptions.debugLog+1] = {
				name = self.name,
				success = true,
				reason = "Waiting for other abilities to finish",
			}
		end

		--The event's table is shared with the other triggers on this event, which can
		--still change it, so keep a copy of it as it is now.
		local symbolsAtFire = table.shallow_copy_with_meta(eventSymbols or {})
		ActivatedAbility.RunWhenCastsComplete(function()
			--The creature may have died and left the map while waiting; then nothing fires.
			if mod.unloaded or not casterToken.valid or casterToken.despawned or casterToken.properties == nil then
				return
			end
			--Fired from a modifier's event: its checks (resources, triggered actions
			--allowed, switched on, in combat) must still pass too.
			if argOptions.gatedByModifier and not characterModifier:TriggerGatesPass(casterToken.properties, nil) then
				return
			end
			local laterOptions = table.shallow_copy(argOptions)
			laterOptions.evaluatingAfterCasts = true
			laterOptions.debugLog = nil
			self:TriggerUnguarded(characterModifier, casterToken.properties, symbolsAtFire, auraControllerToken, modContext, laterOptions)
		end, {casterid = casterToken.charid})
		return
	end

    --Past every gate: this trigger fires or prompts. A turn start waiting on this event
    --holds until the trigger is declined or its cast is done.
    if rawget(symbols, "eventwaitid") ~= nil then
        casterToken.properties:BeginEventWaitFire(symbols)
    end

    if argOptions.debugLog then
        argOptions.debugLog[#argOptions.debugLog+1] = {
            name = self.name,
            success = true,
        }

    end

	local executeTrigger = function(isDismiss)
		argOptions.triggerDispatched = true
		self:ExecuteTriggerCast{
			dismiss = isDismiss,
			argOptions = argOptions,
			casterToken = casterToken,
			symbols = symbols,
			targets = targets,
			characterModifier = characterModifier,
			creature = creature,
			auraControllerToken = auraControllerToken,
			modContext = modContext,
		}
	end

	local isMandatory = self:IsMandatory(cond(symbols.remote, nil, casterToken))

	--"Prompt Remote, Auto Local" fires mode 1 by itself for the local player. When a
	--later mode is also open (Spend Recovery offered 3 Recoveries, 63QYDSCF), that
	--would silently pick 1, so ask instead, as a remote player is already asked.
	if isMandatory and self.mandatory == "prompt_remote" and self.multipleModes then
		local modeList = self:try_get("modeList", {})
		for i = 2, #modeList do
			local formula = modeList[i].condition or ""
			if formula == "" or tonumber(ExecuteGoblinScript(formula, creature:LookupSymbol(symbols), 0, "Trigger condition")) ~= 0 then
				isMandatory = false
				break
			end
		end
	end

	--The AI reaction marker exists to hold a monster's activity open while a
	--HERO MAKES A CHOICE: the prompt card that appears on the player's client,
	--and the cast their acceptance starts (which may run on another machine).
	--A mandatory trigger asks the player nothing -- it fires by itself, inline
	--with the event that provoked it -- so there is no choice to wait for, and
	--marking it is a liability rather than a safeguard: nothing but its own
	--cast can ever complete the marker, so if that completion is lost the AI
	--hangs on it until the 600s expiry with no prompt card to explain it and
	--no orphan check to catch it (GetAIActivityReactionStatus skips the
	--"no matching player prompt" test once an entry is resolving). Report
	--WTUDE5S5 hung exactly that way: a mandatory Pain for pain applied an
	--ongoing effect, the behavior's closing game.Refresh rebuilt the caster's
	--properties from the synced record before the frame's combined write had
	--flushed, and the completion at FinishCast then found no marker to
	--complete while the server echo restored the one it could not see.
	local aiActivityId = symbols ~= nil and symbols.aiActivityId or nil
	local aiReactionId = nil
	if (not isMandatory) and casterToken.playerControlled and type(aiActivityId) == "string" and aiActivityId ~= "" then
		aiReactionId = dmhub.GenerateGuid()
		argOptions.aiActivityId = aiActivityId
		argOptions.aiReactionId = aiReactionId
		casterToken.properties:BeginPendingAIActivityReaction(aiActivityId, aiReactionId, self.name)
	elseif isMandatory and casterToken.playerControlled and type(aiActivityId) == "string" and aiActivityId ~= ""
			and argOptions.aiReactionId == nil and self:HasInvokeBehavior() then
		--The exception to the above: a mandatory trigger whose invoke asks the
		--player something (Metakinetic Mastery's Knockback after Inertial Shield,
		--N3/6BP3KFZ6). Its cast is deferred until the provoking cast ends, so the
		--provoking cast's marker completes first and the AI moved on while the
		--prompt was open. Made now, inside that cast, so the AI never sees a gap.
		--ExecuteTriggerCast takes it over and every exit completes it;
		--aiReactionForceComplete covers the lost-marker race described above.
		aiReactionId = dmhub.GenerateGuid()
		argOptions.aiActivityId = aiActivityId
		argOptions.aiReactionId = aiReactionId
		argOptions.aiReactionForceComplete = true
		argOptions.aiReactionAbility = self.name
		casterToken.properties:BeginPendingAIActivityReaction(aiActivityId, aiReactionId, self.name, "resolving")
		aiActivityId = nil
	else
		aiActivityId = nil
	end

	print("MANDATORY::", json(symbols.remote), "mandatory =", isMandatory)
	if isMandatory then
		-- For mandatory triggers with a usage limit, pay the full cost upfront
		-- before entering the coroutine. This prevents the same trigger from
		-- firing multiple times in a single movement loop.
		if self:GetUsageLimitOptions().resourceRefreshType ~= 'none' then
			self:ConsumeResources(casterToken, {})
			argOptions.alreadyPaid = true
		end
		executeTrigger()
		if self:ActionResource() == CharacterResource.triggerResourceId then
			casterToken.properties:DispatchEvent("finishability", {usedability = self, partofanotherability = false, outerability = ActivatedAbility.NoOuterAbility()})
		end
	else
		local guid = aiReactionId or dmhub.GenerateGuid()

		--A waiting caller (argOptions.complete) is answered when the prompt
		--ends: by the cast if it was accepted, else after promptBody returns.
		argOptions.triggerPrompting = true
		argOptions.promptId = guid
		local promptBody = function()
			--Register as the live watcher for this prompt before it becomes
			--visible: an acceptance is consumed by this coroutine, never by
			--the orphan-recovery path -- see ActivateOrphanedTrigger.
			g_liveTriggerWatchers[guid] = true

			local function CompleteAIReaction()
				if aiActivityId ~= nil and casterToken ~= nil and casterToken.valid then
					casterToken.properties:CompletePendingAIActivityReaction(aiActivityId, guid)
				end
			end

			--The prompt ended without a cast (declined, expired, nothing left to target),
			--so no cast will finish to release what waits on it: release it here.
			local function EndWithoutCast()
				CompleteAIReaction()
				if casterToken ~= nil and casterToken.valid then
					casterToken.properties:AckEventWait(symbols)
				end
			end

            local targetids = {}
            for i,tok in ipairs(targets) do
                if tok.token.charid ~= casterToken.charid then
                    targetids[#targetids+1] = tok.token.charid
                end
            end

            --A trigger whose subject is the caster themself (My Life For Yours on your
            --own damage) resolves to just the caster, which the filter above empties --
            --leaving the card with no portrait at all. Name the caster instead.
            if #targetids == 0 then
                for i,tok in ipairs(targets) do
                    if tok.token ~= nil then
                        targetids[#targetids+1] = tok.token.charid
                    end
                end
            end

            local casterSymbols = casterToken.properties:LookupSymbol{}

            local activateText = nil
            local activateRules = nil
            local activateModeIndex = 1
            local modes = nil
            if self.multipleModes then
                local modeList = self:try_get("modeList", {})

                local function ModePasses(modeEntry)
                    local formula = modeEntry.condition or ""
                    if formula == "" then
                        return true
                    end
                    local condition = ExecuteGoblinScript(formula, creature:LookupSymbol(symbols), 0, "Trigger condition")
                    return tonumber(condition) ~= 0
                end

                --A failed condition hides the mode, as it always has, unless
                --the author gave it a Condition Reason: then it is offered
                --anyway, greyed out and annotated with that reason, and the
                --player may override it.
                --modeIndex is what selects the behaviors to run. Hidden modes
                --leave holes in this list, so an option's position in it is not
                --its position in modeList -- the index has to be carried rather
                --than inferred, or every mode after a hidden one runs the wrong
                --modeList entry's behaviors.
                local function ModeOption(i, passes)
                    local modeEntry = modeList[i]
                    local reason = trim(modeEntry.conditionReason or "")
                    if (not passes) and reason == "" then
                        return nil
                    end

                    local entry = {
                        text = modeEntry.text,
                        rules = StringInterpolateGoblinScript(modeEntry.rules or "", casterSymbols),
                        modeIndex = i,
                    }

                    if not passes then
                        entry.unavailable = true
                        entry.conditionReason = StringInterpolateGoblinScript(reason, casterSymbols)
                    end

                    return entry
                end

                local passList = {}
                for i=1,#modeList do
                    passList[i] = ModePasses(modeList[i])
                end

                --The trigger's own card (the "activate" slot) is normally mode 1,
                --carried separately from the modes list. If mode 1's condition
                --fails, the first mode that passes takes the card instead (e.g.
                --Mark's extra damage once the marked creature is dead). If none
                --passes, mode 1 keeps the card as before.
                if modeList[1] ~= nil and not passList[1] then
                    for i=2,#modeList do
                        if passList[i] then
                            activateModeIndex = i
                            break
                        end
                    end
                end

                if modeList[activateModeIndex] ~= nil then
                    activateText = modeList[activateModeIndex].text
                    activateRules = StringInterpolateGoblinScript(modeList[activateModeIndex].rules or "", casterSymbols)
                end

                for i=1,#modeList do
                    --a mode 1 that lost the card to its failed condition joins the
                    --list like any other failed mode: greyed out if it has a reason.
                    if i ~= activateModeIndex then
                        local entry = ModeOption(i, passList[i])
                        if entry ~= nil then
                            modes = modes or {}
                            modes[#modes+1] = entry
                        end
                    end
                end
            end

            local text = self.name
            local cost = self:try_get("resourceNumber")
            if type(cost) == "number" then
                text = string.format("%s (%d %s)", text, cost, casterToken.properties:GetHeroicResourceName())
            end

            --Persist the execution context on the record itself: if this
            --session dies before the prompt is resolved (hostile prompts can
            --outlive many sessions), the accepting client rebuilds the cast
            --from these fields -- see ActivateOrphanedTrigger.
            local serializedSymbols, serializedTargets = SerializeTriggerContext(symbols, targets)
            local auraControllerId = nil
            if auraControllerToken ~= nil and auraControllerToken.charid ~= casterToken.charid then
                auraControllerId = auraControllerToken.charid
            end

			--Re-read from the caster's available triggers each frame below; nil once it is gone.
			---@type ActiveTrigger|nil
			local trigger
			trigger = ActiveTrigger.new{
				id = guid,
                activateText = activateText,
                activateRules = activateRules,
                activateModeIndex = activateModeIndex,
				text = text,
				rules = StringInterpolateGoblinScript(self:try_get("triggerPrompt"), casterSymbols),
                targets = targetids,
                clearOnDismiss = true,
                modes = modes,
                heroicResourceCost = tonumber(cost),
                hostile = self.hostile,
                --Hostile prompts and AI movement reactions each represent a
                --separate decision, so neither may merge with an older card.
                noDeduplicate = self:try_get("allowDuplicateTriggers", false) or self.hostile or aiActivityId ~= nil,
                abilityGuid = self:try_get("guid"),
                abilityName = self.name,
                watcherUserid = dmhub.userid,
                auraControllerId = auraControllerId,
                execSymbols = serializedSymbols,
                execTargets = serializedTargets,
				aiActivityId = aiActivityId or false,
			}

            if self:ActionResource() == CharacterResource.triggerResourceId then
                trigger.free = false
            end

            --One burst raises one of these prompts per damaged subject, but the reactor
            --has only the one triggered action, so the panel folds them into a single
            --card. Free and passive may fire per subject -- PowerRollTriggerChoosesTarget.
            if (not trigger.free) and (not trigger.noDeduplicate) then
                trigger.mergeKey = string.format("%s/%s", tostring(self:try_get("guid") or self.name), casterToken.charid)
            end

			casterToken:ModifyProperties{
				description = "Trigger",
				undoable = false,
				execute = function()
					casterToken.properties:DispatchAvailableTrigger(trigger)
				end,
			}

            local tokid = casterToken.charid

            local triggers = casterToken.properties:GetAvailableTriggers() or {}
            trigger = triggers[guid]

            local claimsTurn = self:ClaimsTurnAtTurnEnd()
            local turnWatch = TriggeredAbility.PromptTurnWatch(casterToken, claimsTurn, subjectToken,
                self:try_get("promptEndsWithTurn", false))

			local sustain = true
			local gameupdate = dmhub.ngameupdate

            local expireAt = nil
            local expireReason = nil
            local wasDismissed = false

            --missingSince records when the trigger entry first went missing from
            --availableTriggers. The recovery grace period is measured from this
            --point rather than from coroutine start, so a long-lived trigger
            --still gets a full window to recover from a transient frame where
            --GetAvailableTriggers rebuilds its table and momentarily omits us.
            local missingSince = nil

            --Why the watch ended, for the TRIGGERGUARD:: line in the cleanup
            --below. Prompts that vanish with no explanation (report 5G7XGRU3)
            --were undiagnosable because every exit path looked the same.
            local exitReason = nil

			local heldByFreeze = false
			while trigger ~= nil and ((not trigger.triggered) or CastsRefusedByFreeze()) and (not trigger.dismissed) and sustain do
				if trigger.triggered and not heldByFreeze then
					heldByFreeze = true
					printf("TRIGGERGUARD:: prompt %s (%s) accepted while frozen; held until unfrozen", tostring(guid), tostring(self.name))
				end
				coroutine.yield()

				trigger = nil
                if casterToken == nil or (not casterToken.valid) then
                    exitReason = "caster token invalid"
                    break
                end

                --Hostile prompts are exempt: they survive turn changes and
                --wait indefinitely for a manual resolution.
                if expireAt == nil and not self.hostile then
                    local secondsLeft, reason = turnWatch()
                    if secondsLeft ~= nil then
                        expireAt = dmhub.Time() + secondsLeft
                        expireReason = reason
                    end
                end
                if expireAt ~= nil and dmhub.Time() >= expireAt then
                    exitReason = expireReason
                    sustain = false
                end

                local triggers = casterToken.properties:GetAvailableTriggers() or {}
                trigger = triggers[guid]

                if trigger == nil then
                    if missingSince == nil then
                        missingSince = dmhub.Time()
                    end
                else
                    missingSince = nil
                end

                --Detect dismissal. A genuine dismiss/clear sets
                --_tmp_clearedTriggers[guid] (every dismiss path routes through
                --ClearAvailableTrigger, which sets it). That flag is what
                --distinguishes a real dismissal from a transient frame where the
                --entry is momentarily absent. Never infer dismissal from a bare
                --nil read -- doing so used to tear the coroutine down while the
                --panel entry was still (or again) present, leaving an
                --unresponsive panel.
                if trigger ~= nil and trigger.dismissed then
                    wasDismissed = true
                elseif trigger == nil and casterToken.valid and casterToken.properties:try_get("_tmp_clearedTriggers", {})[guid] then
                    wasDismissed = true
                end

                --Give the trigger time to recover if it is transiently not found,
                --measured from when it went missing. Skip the wait if we already
                --know it was dismissed.
                while trigger == nil and (not wasDismissed) and dmhub.Time() < (missingSince or dmhub.Time()) + 5 and casterToken.valid do

                    local triggers = casterToken.properties:GetAvailableTriggers() or {}
                    trigger = triggers[guid]
                    if trigger ~= nil then
                        missingSince = nil
                    end

				    coroutine.yield()
                end

                if trigger == nil or not casterToken.valid then
                    if not casterToken.valid then
                        exitReason = "caster token invalid"
                    elseif wasDismissed then
                        exitReason = "cleared (dismissed or cleared elsewhere)"
                    else
                        exitReason = "record missing from availableTriggers for >5s"
                    end
                    break
                end

                if trigger and gameupdate ~= dmhub.ngameupdate then
                    gameupdate = dmhub.ngameupdate

                    --This block evaluates user-authored GoblinScript, which can
                    --throw. We cannot wrap the whole loop in pcall (this runtime
                    --forbids yielding across a pcall boundary), so we protect the
                    --throwing calls here: on error we stop sustaining, which
                    --drops out of the loop into the guaranteed cleanup below
                    --rather than escaping the coroutine and stranding the panel.
                    local ok, err = pcall(function()
                        if not self:CanAfford(casterToken) then
                            exitReason = "can no longer afford the cost"
                            sustain = false
                        end

                        if sustain and trim(self.conditionFormula) ~= "" then
                            local condition = ExecuteGoblinScript(self.conditionFormula,
                                casterToken.properties:LookupSymbol(symbols), 0, "Trigger condition")
                            if tonumber(condition) == 0 then
                                --we no longer sustain the trigger condition
                                exitReason = "condition formula no longer met"
                                sustain = false
                            end
                        end
                    end)

                    if not ok then
                        printf("Error evaluating trigger sustain condition: %s", tostring(err))
                        exitReason = "error evaluating sustain condition: " .. tostring(err)
                        sustain = false
                    end
                end
            end

            if casterToken == nil or (not casterToken.valid) then
                casterToken = dmhub.GetTokenById(tokid)
            end

            --This coroutine is done watching the prompt; from here any entry
            --that somehow survives the cleanup below is orphaned.
            g_liveTriggerWatchers[guid] = nil

			--A prompt that was shown and then ended without an answer (turn passed,
			--aged out, condition or cost lost) counts as declined. A nil exitReason
			--means it was folded into an identical card, which still owns the choice.
			local expiredUnanswered = exitReason ~= nil and exitReason ~= "caster token invalid"

			--One line per prompt lifetime saying how it ended, so a prompt that
			--vanished can be explained from the log.
			if trigger ~= nil and trigger.triggered then
				exitReason = "accepted"
			elseif trigger ~= nil and trigger.dismissed then
				exitReason = "dismissed"
			elseif exitReason == nil then
				exitReason = "unknown"
			end
			printf("TRIGGERGUARD:: prompt %s (%s) on %s ended: %s", tostring(guid), tostring(self.name),
				tostring(casterToken ~= nil and casterToken.charid or "?"), exitReason)

			--Guaranteed cleanup: remove the panel entry by guid on EVERY exit
			--path (triggered, dismissed, sustain lost, caster invalid, transient
			--nil read). The panel renders straight from availableTriggers, so if
			--we exit without clearing, the entry lingers (until the 600s age-out)
			--with no coroutine watching it -- clickable but unresponsive. Clear by
			--guid rather than by the (possibly nil) trigger reference, since some
			--exits leave trigger nil while the entry is still present.
			--
			--A hero's accepted prompt held the Monster AI's next turn choice while
			--it was open; the cast runs after the card is gone and may claim the
			--turn itself (Hesitation Is Weakness), so a "turn-claim" marker keeps
			--holding the AI until the cast completes (BR8M9Z2W). It rides in the
			--card's removal write, so the AI never sees the card gone without it.
			local turnClaimMarker = aiActivityId == nil and trigger ~= nil and trigger.triggered
				and casterToken ~= nil and casterToken.valid and casterToken.playerControlled
				and dmhub.initiativeQueue ~= nil and not dmhub.initiativeQueue.hidden
				and not trigger:try_get("hostile", false)
				and trigger:try_get("powerRollModifier", false) == false
			if turnClaimMarker then
				aiActivityId = "turn-claim"
				argOptions.aiActivityId = aiActivityId
				argOptions.aiReactionId = guid
			end
			if casterToken ~= nil and casterToken.valid then
				casterToken:ModifyProperties{
					description = "Clear Trigger",
					undoable = false,
					execute = function()
						casterToken.properties:ClearAvailableTrigger({id = guid})
						if turnClaimMarker then
							casterToken.properties:AddPendingAIActivityReaction("turn-claim", guid, self.name, "resolving")
						end
					end,
				}
			end

			local accepted = trigger ~= nil and trigger.triggered
			--A triggered action made free by a Modify Trigger "Free Triggered Action"
			--mode (MCDMModifyTriggers sets free on the prompt) spends no triggered action.
			if accepted and trigger.free and self:ActionResource() == CharacterResource.triggerResourceId then
				argOptions.freeTriggeredAction = true
			end
			--Before the cast, which pays upfront: a claim that comes too late costs nothing.
			if accepted and claimsTurn then
				if not TriggeredAbility.WaitToClaimTurn(turnWatch) then
					printf("TRIGGERGUARD:: prompt %s (%s) accepted too late to claim the turn; not cast", tostring(guid), tostring(self.name))
					EndWithoutCast()
					return
				end
				if casterToken == nil or not casterToken.valid then
					casterToken = dmhub.GetTokenById(tokid)
				end
			end
			--Expiry must run On Dismiss behaviors too: death-rule overrides like Pixie
			--Dust rely on them to remove the minion, which is otherwise stranded (BE8P56UV).
			local dismissed = (not accepted) and (wasDismissed or expiredUnanswered or (trigger ~= nil and trigger.dismissed))
			--A dismissed trigger only runs the cast pipeline when the ability
			--actually has On Dismiss behaviors to execute. Without them,
			--dismissing is a pure no-op: no cost, no chat message, no events.
			if dismissed and not self:HasDismissBehaviors() then
				dismissed = false
			end
			--casterToken is nil when the caster went invalid in the same frame the
			--answer was read and the re-fetch above found no token: nothing to cast.
			if (accepted or dismissed) and casterToken ~= nil then
				if aiActivityId ~= nil then
					casterToken.properties:SetAIActivityReactionResolving(aiActivityId, guid)
				end
                local removes = {}
                for i, target in ipairs(targets) do
                    if target.token ~= nil and (not target.token.valid) then
                        if self.despawnBehavior == "remove" then
                            removes[#removes+1] = i
                        else
                            local corpse = target.token:FindCorpse()
                            if corpse == nil then
                                removes[#removes+1] = i
                            else
                                target.token = corpse
                            end
                        end
                    end
                end

                for i=#removes,1,-1 do
                    table.remove(targets, removes[i])
                end

                if #removes > 0 and #targets == 0 then
                    --no targets left, so cancel.
					EndWithoutCast()
                    return
                end

                if accepted then
                    --the first mode is just the 'activate' which will show up as true.
                    symbols.mode = trigger:ModeIndexForTriggered(trigger.triggered)
                else
                    symbols.mode = 1
                end

				local isDismiss = dismissed
				--The cast can include interactive stages (placement pickers, roll
				--dialogs, teleport destination picks) which must open on the
				--machine of the player controlling the caster -- not on whichever
				--machine happened to process the trigger event (e.g. the
				--Director's client raising creaturedeath locally when confirming
				--a minion death). When another connected client is better suited
				--to respond (TokenPromptControllerId returns a userid), ship the execution there
				--via the remoteInvokes queue. Run locally when we are the
				--controller, when the ability has no guid for the remote side to
				--look it up by, or when the caller is waiting on a completion
				--callback (the triggerBefore flows), which cannot cross machines.
				local controllerid = TokenPromptControllerId(casterToken)
				--the cast below owns answering argOptions.complete from here.
				argOptions.triggerDispatched = true
				if controllerid ~= nil and self:try_get("guid") ~= nil and argOptions.complete == nil then
					self:SendTriggerCastToController(controllerid, {
						dismiss = isDismiss,
						alreadyPaid = argOptions.alreadyPaid,
						freeTriggeredAction = argOptions.freeTriggeredAction,
						casterToken = casterToken,
						symbols = symbols,
						targets = targets,
						auraControllerToken = auraControllerToken,
						aiActivityId = aiActivityId,
						aiReactionId = guid,
					})
				else
					dmhub.Schedule(0.01, function() --make execute in the main thread with a schedule.
						executeTrigger(isDismiss)
						--A dismissed trigger only executes its On Dismiss behaviors;
						--it does not count as "using" the ability, so skip the
						--finishability event (which can chain other triggers).
						if not isDismiss then
							casterToken.properties:DispatchEvent("finishability", {usedability = self, partofanotherability = false, outerability = ActivatedAbility.NoOuterAbility()})
						end
					end)
				end
			else
				--Declined with nothing to run: release a turn start or Relentless death
				--waiting on this event, which no cast will finish now.
				EndWithoutCast()
			end
		end

		dmhub.Coroutine(function()
			promptBody()
			if argOptions.complete ~= nil and not argOptions.triggerDispatched then
				argOptions.complete()
			end
		end)
	end

end

--Runs the cast for an accepted (or mandatory auto-fired) trigger. Extracted
--from the executeTrigger closure in Trigger() so that remote execution
--(TriggeredAbilityRemoteExecution below) can run the identical pipeline on
--the controlling player's machine.
--args: dismiss, argOptions, casterToken, symbols, targets, characterModifier,
--creature, auraControllerToken, modContext.
local function CompleteAIReactionFromOptions(casterToken, argOptions)
	if casterToken ~= nil and casterToken.valid
		and type(argOptions.aiActivityId) == "string"
		and type(argOptions.aiReactionId) == "string" then
		--A mandatory trigger's marker (see Trigger) is written as completed even
		--when this client cannot see it: a properties rebuild can hide the begin
		--write before it flushes, and the server would then keep it open (WTUDE5S5).
		local props = casterToken.properties
		if argOptions.aiReactionForceComplete
				and props:try_get("pendingAIActivityReactions", {})[argOptions.aiReactionId] == nil then
			casterToken:ModifyProperties{
				description = "Complete AI Reaction",
				undoable = false,
				combine = true,
				execute = function()
					props:get_or_add("pendingAIActivityReactions", {})[argOptions.aiReactionId] = {
						activityId = argOptions.aiActivityId, timestamp = ServerTimestamp(),
						state = "completed", ability = argOptions.aiReactionAbility,
					}
				end,
			}
			return
		end
		props:CompletePendingAIActivityReaction(argOptions.aiActivityId, argOptions.aiReactionId)
	end
end

--A trigger fired by an event something waits on has finished its cast (or its
--On Dismiss behaviors), or will never run it: release its part of the wait,
--which may be on another machine. See creature:AckEventWait.
local function AckEventWaitFromSymbols(casterToken, symbols)
	if casterToken ~= nil and casterToken.valid and casterToken.properties ~= nil
		and type(symbols) == "table" and rawget(symbols, "eventwaitid") ~= nil then
		casterToken.properties:AckEventWait(symbols)
	end
end

function TriggeredAbility:ExecuteTriggerCast(args)
	local argOptions = args.argOptions or {}
	if type(argOptions.aiActivityId) == "string" and type(argOptions.aiReactionId) == "string"
		and args.casterToken ~= nil and args.casterToken.valid then
		args.casterToken.properties:SetAIActivityReactionResolving(argOptions.aiActivityId, argOptions.aiReactionId)
		--From here every exit completes the marker. A caller that made the
		--marker itself (MCDModifyPowerRolls triggerOnUse) reads this to know.
		argOptions.aiReactionHandedOff = true
	end
	local casterToken = args.casterToken
	local symbols = args.symbols
	local targets = args.targets

	local isDismissExec = args.dismiss == true
	argOptions.dismiss = isDismissExec
	--Parallel to "useability" (which CountsAsRegularAbilityCast excludes triggered
	--abilities from): announce that a creature used a TRIGGERED action, so a
	--subject:enemy data trigger can react to a triggered action taken outside the
	--actor's own turn. Dispatched on the acting creature with no info.subject, so
	--DispatchEventOnOthers installs subject = the actor for every other token.
	--Skipped on dismiss (the reaction was declined, not used).
	--Gate on the normal trigger resource so free triggered actions don't count.
	if not isDismissExec and self:ActionResource() == CharacterResource.triggerResourceId and not argOptions.freeTriggeredAction then
		casterToken.properties:DispatchEvent("usetriggeredaction", {usedability = self, cast = symbols and symbols.cast, partofanotherability = false, outerability = ActivatedAbility.NoOuterAbility()})
	end
	local options = { symbols = symbols, alreadyPaid = argOptions.alreadyPaid, dismiss = isDismissExec, modContext = args.modContext, holdDurationEffects = argOptions.holdDurationEffects == true }
	--Taken as a free triggered action: pay every other cost, but not the triggered action.
	local freeAction = argOptions.freeTriggeredAction == true
	local needCoroutine = self:CastInstantPortion(casterToken, targets, options)
	if not needCoroutine then
		--an all-instant trigger never reaches Cast or FinishCast; its observers still hear of it.
		GameSystem.NotifyPlayObservers("began", self, casterToken, targets, options)
		GameSystem.NotifyPlayObservers("finished", self, casterToken, options)

		--A dismissed trigger never costs resources, even when On Dismiss
		--behaviors run -- the player declined to use the reaction.
		if not options.alreadyPaid and not isDismissExec then
			self:ConsumeResources(casterToken, {
				costOverride = options.costOverride,
				mode = options.symbols and options.symbols.mode,
				freeAction = freeAction,
			})
		end

		-- Call OnFinishCastHandlers so that instant behaviors
		-- (e.g. ActivatedAbilityApplyAbilityDurationEffect) can
		-- schedule their cleanup.
		for i, handler in ipairs(options.OnFinishCastHandlers or {}) do
			handler(self, casterToken, options)
		end
		--The cast is done, so release a trigger-before caller (e.g. Inertial
		--Shield's Elemental Absorption, which is instant). These handlers come
		--from the behaviors, not argOptions, so it would never be called otherwise.
		if argOptions.complete then
			argOptions.complete()
		end
		CompleteAIReactionFromOptions(casterToken, argOptions)
		AckEventWaitFromSymbols(casterToken, symbols)

		return
	end

	--For the coroutine path, consume resources upfront if behaviors
	--may not call CommitToPaying (e.g. triggers without damage/invoke behaviors).
	--A dismissed trigger never costs resources -- even when On Dismiss
	--behaviors run -- so mark it paid without actually charging anything,
	--which also stops the downstream Cast/CastCoroutine payment steps.
	if not argOptions.alreadyPaid then
		if not isDismissExec then
			--Pass the chosen mode so a mode-priced cost (e.g. "2 when Mode = 2 else 0") is charged.
			self:ConsumeResources(casterToken, {
				costOverride = options.costOverride,
				mode = options.symbols and options.symbols.mode,
				freeAction = freeAction,
			})
		end
		argOptions.alreadyPaid = true
	end

	local nframe = dmhub.FrameCount()

	if nframe ~= g_triggerDepthFrame then
		g_triggerDepth = 0
		g_triggerDepthFrame = nframe
	end

	if g_triggerDepth > 8 then
		printf("Too many triggers stacked in the same frame, aborting.")
		if argOptions.complete then
			argOptions.complete()
		end
		CompleteAIReactionFromOptions(casterToken, argOptions)
		AckEventWaitFromSymbols(casterToken, symbols)
		return
	end

	g_triggerDepth = g_triggerDepth + 1

	--Held back until every cast active right now completes -- including the
	--triggering cast when this fires mid-cast (e.g. ability damage triggering
	--the target's mandatory Ferocity replenish). Executing immediately let the
	--trigger's own roll acquire the ability sidebar while the attacking cast's
	--invoke prompt was live, displacing the prompt card and silently cancelling
	--the invoke. Mirrors the deferral on the other dispatch sites
	--(SendTriggerCastToController above, MCDModifyPowerRolls triggerOnUse).
	--Runs immediately when no casts are active, so triggers fired outside a
	--cast are unchanged.
	--
	--EXCEPTION: when the caller is waiting on our completion (argOptions.complete
	--~= nil -- the trigger-before accept flows, e.g. Vanguard's Parry shift), run
	--immediately. The triggering cast holds its roll open until this trigger's
	--before-action resolves (the ActiveTrigger.resolving hold in the roll
	--dialogs), so deferring until casts complete would deadlock: the cast waits
	--on us, we wait on the cast. The before-action presents through the action
	--bar prompt rather than the roll dialog, so it can run alongside the held
	--cast without contending for the sidebar's embedded dialog.
	if argOptions.complete ~= nil then
		dmhub.CoroutineSynchronous(TriggeredAbility.TriggerCo, self, targets, args.characterModifier, casterToken, args.creature, symbols, args.auraControllerToken, args.modContext, argOptions)
	else
		--A trigger set not to wait for other casts (e.g. Monster Death, after a
		--skull click) waits only for the cast it fired in and casts by or
		--targeting its creature. A trigger that may prompt always waits.
		--A dismissed trigger waits the same way: it only runs its On Dismiss
		--steps (e.g. removing a minion), which show nothing.
		local involving = nil
		if isDismissExec or (not self.waitForOtherCasts and not self:MayBePrompted()) then
			involving = casterToken
		end
		ActivatedAbility.RunWhenCastsComplete(function()
			if casterToken == nil or not casterToken.valid then
				return
			end
			dmhub.CoroutineSynchronous(TriggeredAbility.TriggerCo, self, targets, args.characterModifier, casterToken, args.creature, symbols, args.auraControllerToken, args.modContext, argOptions)
		end, {casterid = casterToken ~= nil and casterToken.charid or nil, involving = involving})
	end

	g_triggerDepth = g_triggerDepth - 1
end

--A trigger accepted on one machine whose cast must run on the machine of the
--player controlling the caster (see the acceptance routing in Trigger above).
--Records travel on the caster's remoteInvokes queue: PumpRemoteInvokes in
--Creature.lua deserializes the record on the controlling client and calls
--Invoke(), mirroring AbilityInvocation in AbilityInvokeAbility.lua.
--- @class TriggeredAbilityRemoteExecution: GameType
--- @field new fun(o?: table): TriggeredAbilityRemoteExecution
--- @field timestamp number|string When the invocation was shipped: the ServerTimestamp() sentinel until the server resolves it.
--- @field auraControllerId? string Charid of the aura's controller when it is not the caster.
TriggeredAbilityRemoteExecution = RegisterGameType("TriggeredAbilityRemoteExecution")

--Ships an accepted trigger cast to the caster's controlling client. Symbols
--and targets are made serialization-safe: GenerateSymbols function wrappers
--are unwrapped to their underlying creatures, and SerializeEventValue
--converts live tokens/creatures into string refs which PumpRemoteInvokes
--resolves back to live objects on the receiving machine.
function TriggeredAbility:SendTriggerCastToController(controllerid, args)
	local casterToken = args.casterToken

	local serializedSymbols, serializedTargets = SerializeTriggerContext(args.symbols, args.targets)

	local auraControllerId = nil
	if args.auraControllerToken ~= nil and args.auraControllerToken.charid ~= casterToken.charid then
		auraControllerId = args.auraControllerToken.charid
	end

	local invocation = TriggeredAbilityRemoteExecution.new{
		timestamp = ServerTimestamp(),
		userid = controllerid,
		abilityGuid = self:try_get("guid"),
		abilityName = self.name,
		casterid = casterToken.charid,
		auraControllerId = auraControllerId,
		symbols = serializedSymbols,
		targets = serializedTargets,
		dismiss = args.dismiss == true,
		alreadyPaid = args.alreadyPaid == true,
		freeTriggeredAction = args.freeTriggeredAction == true,
		aiActivityId = args.aiActivityId or false,
		aiReactionId = args.aiReactionId or false,
	}

	--Held back until the casts currently resolving on this client complete,
	--mirroring the runOnController path in AbilityInvokeAbility.lua: the
	--acceptance may arrive while the triggering ability is still resolving
	--here, and delivering mid-cast prompts the remote player while this
	--machine is still resolving. The timestamp is refreshed at delivery so
	--the deferral doesn't consume the 30-second staleness window checked by
	--PumpRemoteInvokes. A dismissed trigger only runs its On Dismiss steps, so
	--it waits only for casts by or targeting the creature.
	print("RemoteTrigger:: shipping", self.name, "to controller", controllerid)

	ActivatedAbility.RunWhenCastsComplete(function()
		if casterToken == nil or not casterToken.valid then
			return
		end
		invocation.timestamp = ServerTimestamp()
		casterToken:ModifyProperties{
			description = "Invoke Trigger",
			undoable = false,
			execute = function()
				local invokes = casterToken.properties:get_or_add("remoteInvokes", {})
				invokes[#invokes+1] = DeepCopy(invocation)
			end,
		}
	end, {casterid = casterToken.charid, involving = args.dismiss and casterToken or nil})
end

--Invoked by PumpRemoteInvokes on the controlling client. Reconstructs the
--modifier context and ability from the caster's active modifiers (the same
--lookup CharacterModifier:TriggerEvent performs), then re-enters Trigger()
--through the public entry point -- so the modifytrigger wrapper in
--MCDMModifyTriggers.lua reapplies -- with argOptions.remoteExecution set,
--which jumps straight to executing the cast.
function TriggeredAbilityRemoteExecution:Invoke()
	local casterid = self:try_get("casterid")
	if casterid == nil then
		return false
	end

	local casterToken = dmhub.GetCharacterById(casterid)
	if casterToken == nil or not casterToken.valid then
		return false
	end

	print("RemoteTrigger:: received", self:try_get("abilityName"), "for caster", casterid)

	local casterCreature = casterToken.properties

	local characterModifier = nil
	local modContext = nil
	local abilityGuid = self:try_get("abilityGuid")
	for _,entry in ipairs(casterCreature:GetActiveModifiers()) do
		local triggeredAbility = entry.mod:try_get("triggeredAbility")
		if triggeredAbility ~= nil and triggeredAbility:try_get("guid") == abilityGuid then
			characterModifier = entry.mod
			modContext = entry
			break
		end
	end

	if characterModifier == nil then
		printf("RemoteTrigger:: could not find triggered ability %s (%s) on the caster; dropping remote trigger execution.", tostring(self:try_get("abilityName")), tostring(abilityGuid))
		CompleteAIReactionFromOptions(casterToken, {
			aiActivityId = self:try_get("aiActivityId", false),
			aiReactionId = self:try_get("aiReactionId", false),
		})
		AckEventWaitFromSymbols(casterToken, self:try_get("symbols"))
		return false
	end

	--PumpRemoteInvokes already deserialized token/creature refs back into
	--live objects.
	local symbols = self:try_get("symbols") or {}
	local targets = {}
	for _,entry in ipairs(self:try_get("targets") or {}) do
		local tokenAlive = entry.token ~= nil and entry.token.valid
		if entry.hadToken and not tokenAlive then
			--this target despawned in transit; drop it, matching the despawn
			--filtering the accepting machine performs before executing locally.
		else
			targets[#targets+1] = { loc = entry.loc, token = entry.token }
		end
	end

	if #targets == 0 then
		CompleteAIReactionFromOptions(casterToken, {
			aiActivityId = self:try_get("aiActivityId", false),
			aiReactionId = self:try_get("aiReactionId", false),
		})
		AckEventWaitFromSymbols(casterToken, symbols)
		return false
	end

	--Mirror CharacterModifier:TriggerEvent: install per-modifier context
	--symbols, then apply the creature's Modify Abilities pass.
	characterModifier:InstallSymbolsFromContext(modContext)
	for k,v in pairs(characterModifier._tmp_symbols or {}) do
		symbols[k] = v
	end

	local ability = casterCreature:ApplyAbilityModifiers(characterModifier.triggeredAbility, nil, "triggered") or characterModifier.triggeredAbility

	local auraControllerToken = nil
	if self:has_key("auraControllerId") then
		auraControllerToken = dmhub.GetCharacterById(self.auraControllerId)
	end

	ability:Trigger(characterModifier, casterCreature, symbols, auraControllerToken, modContext, {
		remoteExecution = {
			targets = targets,
			dismiss = self:try_get("dismiss", false),
			alreadyPaid = self:try_get("alreadyPaid", false),
			freeTriggeredAction = self:try_get("freeTriggeredAction", false),
			aiActivityId = self:try_get("aiActivityId", false),
			aiReactionId = self:try_get("aiReactionId", false),
		},
	})

	return true
end

--Adopts and executes a trigger prompt whose sustain coroutine no longer
--exists: the session that dispatched it restarted or reloaded, which is
--routine for hostile prompts since they never age out. Scheduled by
--creature:DispatchAvailableTrigger whenever an acceptance is recorded, and a
--no-op in the normal case where a live coroutine on this client is watching
--the prompt. Reconstructs the modifier/ability the same way
--TriggeredAbilityRemoteExecution:Invoke does, but from the context persisted
--on the ActiveTrigger record itself. Any failure to reconstruct cancels the
--prompt: it must go away rather than stay clickable-but-inert.
function TriggeredAbility.ActivateOrphanedTrigger(casterToken, triggerid)
	if casterToken == nil or (not casterToken.valid) then
		return
	end

	if g_liveTriggerWatchers[triggerid] then
		--the normal case: the coroutine that created the prompt is alive on
		--this client and consumes the acceptance itself.
		return
	end

	local casterCreature = casterToken.properties
	--Typed read: by the time this deferral fires, an echo can have replaced
	--the record with an untyped stub (report VFB3EC4V crashed on record:try_get
	--below). A stub is treated as "already consumed"; Repair removes it. (An
	--earlier fix re-typed the stub in place with setmetatable; that would run
	--the cast from a record missing most of its fields, so the stub is dropped
	--instead and the accessor guarantees a typed record here.)
	local record = casterCreature:GetAvailableTriggerRecord(triggerid)
	if record == nil then
		--already consumed.
		return
	end

	local aiReactionOptions = {
		aiActivityId = record:try_get("aiActivityId", false),
		aiReactionId = record.id,
	}

	if record.triggered == false or record.dismissed then
		return
	end

	--Power-table prompts (roll dialog triggers) are owned by the dialog that
	--spawned them, and prompts created before orphan recovery existed carry
	--no context to rebuild from. Neither is ours to adopt.
	if record.powerRollModifier ~= false then
		return
	end
	if record.abilityGuid == false and record.abilityName == false then
		return
	end

	--A coroutine on another client may still be watching this record (e.g.
	--the Director accepting a player's prompt while the player's session is
	--alive). Only the user whose session created the prompt adopts it: for
	--them, absence from g_liveTriggerWatchers proves the watcher is dead.
	if record.watcherUserid ~= false and record.watcherUserid ~= dmhub.userid then
		return
	end

	printf("OrphanTrigger:: adopting %s (%s) on %s", tostring(record.abilityName), tostring(record.abilityGuid), casterToken.charid)

	--Whatever happens next, consume the prompt -- mirroring the sustain
	--coroutine's accept path (clear first, execute second) and guaranteeing
	--that a prompt which fails to reconstruct goes away.
	casterToken:ModifyProperties{
		description = "Clear Trigger",
		undoable = false,
		execute = function()
			casterCreature:ClearAvailableTrigger({id = triggerid})
		end,
	}

	--Find the triggered ability on the caster's active modifiers, preferring
	--the persisted guid, with a name fallback so prompts survive a compendium
	--re-import changing guids.
	local characterModifier = nil
	local modContext = nil
	local nameMatch = nil
	for _,entry in ipairs(casterCreature:GetActiveModifiers()) do
		local triggeredAbility = entry.mod:try_get("triggeredAbility")
		if triggeredAbility ~= nil then
			if record.abilityGuid ~= false and triggeredAbility:try_get("guid") == record.abilityGuid then
				characterModifier = entry.mod
				modContext = entry
				break
			elseif nameMatch == nil and record.abilityName ~= false and triggeredAbility.name == record.abilityName then
				nameMatch = entry
			end
		end
	end

	if characterModifier == nil and nameMatch ~= nil then
		characterModifier = nameMatch.mod
		modContext = nameMatch
	end

	if characterModifier == nil then
		printf("OrphanTrigger:: could not find triggered ability %s (%s) on the caster; canceling the prompt.", tostring(record.abilityName), tostring(record.abilityGuid))
		CompleteAIReactionFromOptions(casterToken, aiReactionOptions)
		AckEventWaitFromSymbols(casterToken, record.execSymbols)
		return
	end

	--The cast pipeline can yield, so run it inside a coroutine, the same way
	--PumpRemoteInvokes runs remote executions. The deserialization steps are
	--pcall-protected (they cannot yield); the Trigger call is not, since this
	--runtime forbids yielding across a pcall boundary.
	dmhub.Coroutine(function()
		---@type table<string, any>|nil
		local symbols = nil
		local targets = nil
		local ok, err = pcall(function()
			local execSymbols = record.execSymbols
			if execSymbols == false then
				execSymbols = {}
			end
			symbols = DeserializeEventValue(DeepCopy(execSymbols)) or {}

			local execTargets = record.execTargets
			if execTargets == false then
				execTargets = {}
			end
			targets = {}
			for _,entry in ipairs(execTargets) do
				local token = DeserializeEventValue(entry.token)
				local tokenAlive = token ~= nil and token.valid
				if entry.hadToken and not tokenAlive then
					--this target despawned while the prompt was pending; drop
					--it, matching the sustain coroutine's despawn filtering.
				else
					targets[#targets+1] = { loc = entry.loc, token = token }
				end
			end
		end)

		if not ok then
			printf("OrphanTrigger:: failed to reconstruct context for %s: %s", tostring(record.abilityName), tostring(err))
			CompleteAIReactionFromOptions(casterToken, aiReactionOptions)
			AckEventWaitFromSymbols(casterToken, record.execSymbols)
			return
		end

		if #targets == 0 then
			printf("OrphanTrigger:: no surviving targets for %s; canceling the prompt.", tostring(record.abilityName))
			CompleteAIReactionFromOptions(casterToken, aiReactionOptions)
			AckEventWaitFromSymbols(casterToken, record.execSymbols)
			return
		end

		--The pcall body always sets symbols (to at least {}) when it succeeds.
		---@cast symbols -nil

		--the first mode is just the 'activate' which shows up as true.
		symbols.mode = record:ModeIndexForTriggered(record.triggered)

		--Mirror TriggeredAbilityRemoteExecution:Invoke: install per-modifier
		--context symbols, then apply the creature's Modify Abilities pass.
		characterModifier:InstallSymbolsFromContext(modContext)
		for k,v in pairs(characterModifier._tmp_symbols or {}) do
			symbols[k] = v
		end

		local ability = casterCreature:ApplyAbilityModifiers(characterModifier.triggeredAbility, nil, "triggered") or characterModifier.triggeredAbility

		local auraControllerToken = nil
		if record.auraControllerId ~= false then
			auraControllerToken = dmhub.GetCharacterById(record.auraControllerId)
		end

		ability:Trigger(characterModifier, casterCreature, symbols, auraControllerToken, modContext, {
			remoteExecution = {
				targets = targets,
				dismiss = false,
				alreadyPaid = false,
				freeTriggeredAction = record.free and ability:ActionResource() == CharacterResource.triggerResourceId,
				aiActivityId = aiReactionOptions.aiActivityId,
				aiReactionId = aiReactionOptions.aiReactionId,
			},
		})
	end)
end

function TriggeredAbility:TriggerCo(targets, characterModifier, casterToken, creature, symbols, auraControllerToken, modContext, argOptions)

    argOptions = argOptions or {}

	if auraControllerToken == nil then
		auraControllerToken = casterToken
	end

    local targetArea

    if self.targetType == 'all' then
        targetArea = dmhub.CalculateShape{
            shape = "RadiusFromCreature",
            targetPoint = casterToken:PosAtLoc(casterToken.loc),
            token = casterToken,
            range = 0,
            radius = self:GetRange(creature),
        }
    elseif self.targetType == 'map' then
        --the same whole-map area a cast "map" ability uses.
        targetArea = dmhub.CalculateShape{
            shape = "map",
            token = casterToken,
        }
    end

	self:Cast(auraControllerToken, targets,

	{
		symbols = symbols,
        targetArea = targetArea,
		alreadyInCoroutine = true,
		alreadyPaid = argOptions.alreadyPaid,
		dismiss = argOptions.dismiss == true,
		--the modifier's context (its ongoing effect, if any), for behaviors
		--that act for whoever applied the effect.
		modContext = modContext,
		holdDurationEffects = argOptions.holdDurationEffects == true,
        OnFinishCastHandlers = {
            function()
                if argOptions.complete then
                    argOptions.complete()
                end
				CompleteAIReactionFromOptions(casterToken, argOptions)
				AckEventWaitFromSymbols(casterToken, symbols)
            end,
        },
	}
	)

    print("COROUTINE:: TriggerCo finished", self.name, "targets:", #targets, "symbols:", symbols, "auraControllerToken:", auraControllerToken and auraControllerToken.name or "nil", "modContext:", modContext)
end

function TriggeredAbility:RenderTokenDependent(token, result)
	local text = ""
	if self.mandatory then
		text = "This ability will activate automatically."
	elseif token.properties:TriggeredAbilityEnabled(self) then
		text = "This ability will activate automatically. Click to prevent it from activating."
	else
		text = "Activation of this ability is disabled. Click to enable it."
	end

	result[#result+1] = gui.Label{
		text = text,
		italics = true,
	}
end


--triggered abilities don't generally count as "casting an ability".
function TriggeredAbility:CountsAsRegularAbilityCast()
    return false
end

function TriggeredAbility:ShowChatMessageOnCast()
    return not self.mandatory
end
