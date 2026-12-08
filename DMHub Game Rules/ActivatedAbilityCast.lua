local mod = dmhub.GetModLoading()

--- @class ActivatedAbilityCast: GameType
--- @field new fun(o?: table): ActivatedAbilityCast
--- @field damagedealt number
--- @field damageraw number
--- @field tier number
--- @field naturalattackroll number
--- @field attackroll number
--- @field healing number
--- @field healroll number
--- @field roll number
--- @field spacesMoved number
--- @field numberofaddedcreatures number
--- @field creaturelistsize number
--- @field heroicresourcesgained number
--- @field opportunityAttacksTriggered number
--- @field lastCreaturePassedId string|false charid of the last creature a Relocate Creatures move with vicinity targeting passed, in path order.
--- @field targets table
--- @field memory table|false
--- @field params table
--- @field damageTable table
--- @field tokenToTier table
--- @field inflictedConditions table
--- @field appliedOngoingEffects table<string, boolean> ids of the ongoing effect instances this cast applied or refreshed.
--- @field retargets table
--- @field forcedMovementDamageDealt number
--- @field forcedMovementPaths table
--- @field forcedMovementCreatureIds table
--- @field forcedMovementCreatureCollisionIds table
--- @field forcedMovementCollisionPartners? table<string, table<string, boolean>> charid -> set of charids it collided with (either side) during this cast's forced movement.
--- @field forcedMovementCollisionOrder? table<string, string[]> charid -> the charids it collided with, in the order the collisions happened.
--- @field forcedMovementObjectCollisionIds? table<string, boolean> charids of creatures force moved into an object or wall during this cast.
--- @field ability ActivatedAbility
--- @field auraObject false|table
--- @field guid? string Unique id of this cast; unset until EnsureGuid is called.
--- @field _tmp_maliceBannerShown? boolean Set once the Malice ability banner has been shown for this cast; read with try_get.
ActivatedAbilityCast = RegisterGameType("ActivatedAbilityCast")

ActivatedAbilityCast.mode = 1
ActivatedAbilityCast.damagedealt = 0
ActivatedAbilityCast.damageraw = 0
ActivatedAbilityCast.tier = 0

ActivatedAbilityCast.naturalattackroll = 0
ActivatedAbilityCast.attackroll = 0
ActivatedAbilityCast.healing = 0
ActivatedAbilityCast.healroll = 0
ActivatedAbilityCast.roll = 0
ActivatedAbilityCast.spacesMoved = 0
ActivatedAbilityCast.numberofaddedcreatures = 0
ActivatedAbilityCast.creaturelistsize = 0
ActivatedAbilityCast.heroicresourcesgained = 0
ActivatedAbilityCast.opportunityAttacksTriggered = 0
ActivatedAbilityCast.lastCreaturePassedId = false
ActivatedAbilityCast.targets = {}
ActivatedAbilityCast.auraObject = false
ActivatedAbilityCast.forcedMovementCollision = false
ActivatedAbilityCast.forcedMovementDamageDealt = 0
ActivatedAbilityCast.forcedMovementDamageDealtTarget = 0
ActivatedAbilityCast.hasRolledDamage = false

--a table of custom memory for this cast.
ActivatedAbilityCast.memory = false

ActivatedAbilityCast.helpSymbols = {
	__name = "spellcast",
	__sampleFields = {"damagedealt"},

    mode = {
        name = "Mode",
        type = "number",
        desc = "The mode the ability was cast with.",
    },

    memory = {
        name = "Memory",
        type = "function",
        desc = "A function which given a name of a memory will return the value of that memory.",
        example = "memory('Damage at Start')",
    },

    firsttarget = {
        name = "First Target",
        type = "creature",
        desc = "The first target of this ability. This is only valid if there is at least one target.",
    },

    opportunityattackstriggered = {
        name = "OpportunityAttacksTriggered",
        type = "number",
        desc = "The number of opportunity attacks triggered while using this ability.",
    },

    lastcreaturepassed = {
        name = "Last Creature Passed",
        type = "creature",
        desc = "The last creature, in path order, that this ability's movement passed. Set by a Relocate Creatures behavior that targets the creatures in its movement's vicinity.",
        examples = {"Target = Cast.Last Creature Passed"},
    },

	heroicresourcesgained = {
		name = "Heroic Resources Gained",
		type = "number",
		desc = "The amount of heroic resources gained while using this ability.",
		examples = {},
	},

    numberofaddedcreatures = {
        name = "Number of Added Creatures",
        type = "number",
        desc = "The number of creatures added to creature lists while using this ability.",
        examples = {"Number of Added Creatures > 0"},
    },

    creaturelistsize = {
        name = "Creature List Size",
        type = "number",
        desc = "The number of creatures in any creature lists manipulated by this ability.",
        examples = {"Creature List Size = 3"},
    },

	damagedealt = {
		name = "Damage Dealt",
		type = "number",
		desc = "The amount of damage dealt while using this ability.",
		examples = {"Damage Dealt > 5"},
	},

	damageraw = {
		name = "Damage Raw",
		type = "number",
		desc = "The amount of raw damage (before resistance modifiers) dealt while using this ability.",
		examples = {"Damage Raw > 5"},
	},

	damagedealtagainst = {
		name = "Damage Dealt Against",
		type = "number",
		desc = "The amount of damage dealt against a specific target while using this ability.",
		examples = {"Damage Dealt Against(self) > 5"},
	},

	damagerawagainst = {
		name = "Damage Raw Against",
		type = "number",
		desc = "The amount of raw damage (before resistance modifiers) dealt against a specific target while using this ability.",
		examples = {"Damage Raw Against(self) > 5"},
	},

    --Depreciated in MCDM
	-- naturalattackroll = {
	-- 	name = "Natural Attack Roll",
	-- 	type = "number",
	-- 	desc = "The unmodified d20 attack roll made while using this ability.",
	-- },

	-- attackroll = {
	-- 	name = "Attack Roll",
	-- 	type = "number",
	-- 	desc = "The attack roll made while using this ability.",
	-- },

    naturalroll = {
		name = "Natural Roll",
		type = "number",
		desc = "The unmodified total of the dice rolled during the power roll of this ability.",
	},

    highroll = {
        name = "High Roll",
        type = "number",
        desc = "The highest result of the 2d10 rolled during the power roll of this ability.",
    },

    lowroll = {
        name = "Low Roll",
        type = "number",
        desc = "The lowest result of the 2d10 rolled during the power roll of this ability.",
    },

	healing = {
		name = "Healing",
		type = "number",
		desc = "The amount of healing made while using this ability.",
	},
	healroll = {
		name = "Heal Roll",
		type = "number",
		desc = "The healing roll made while using this ability.",
	},
	ability = {
		name = "Ability",
		type = "ability",
		desc = "The ability that is being cast.",
	},
	roll = {
		name = "Roll",
		type = "number",
		desc = "The roll made while using this ability. This is only valid for abilities with the Roll Behavior.",
	},
    hastarget = {
        name = "HasTarget",
        type = "function",
        desc = "A function which will return true if this ability has the given creature as a target.",
    },
    counttargetswithin = {
        name = "CountTargetsWithin",
        type = "function",
        desc = "Given a creature and a distance in squares, returns how many of this ability's targets are within that distance of the creature. Example: Cast.CountTargetsWithin(Self, 2) > 0",
    },
    withinarea = {
        name = "WithinArea",
        type = "function",
        desc = "A function which given a creature returns true if that creature is inside this cast's area shape (cube, burst, line, etc.). Returns false for non-area abilities or when the area isn't known.",
    },
	targetcount = {
		name = "Target Count",
		type = "number",
		desc = "The number of creatures this ability is targeting.",
	},
	spacesmoved = {
		name = "Spaces Moved",
		type = "number",
		desc = "The number of spaces moved while using this ability.",
	},
	spacesmovedthisinvocation = {
		name = "SpacesMovedThisInvocation",
		type = "number",
		desc = "The number of spaces moved during the current per-target invocation pass of an Invoke Ability behavior using Choose Invocation Order. Unlike Spaces Moved, this resets each time the invoke moves on to its next chosen target, and it does not count distance covered by teleports, relocates or swaps. Outside a Choose Invocation Order loop it counts all non-teleport movement of the cast.",
		examples = {"Max(0, Movement Speed - Cast.SpacesMovedThisInvocation)"},
	},
    hasprimarytarget = {
        name = "Has Primary Target",
        type = "creature",
        desc = "If this ability has at least one target.",
    },
    primarytarget = {
        name = "Primary Target",
        type = "creature",
        desc = "The primary (first) target of this ability. This is only valid if there is at least one target.",
    },
	tier = {
		name = "Tier",
		type = "number",
		desc = "The tier for the result."
	},
	tierfortarget = {
		name = "Tier for Target",
		type = "function",
		desc = "A function which given a target of the roll will return the tier of the result against this target.",
	},
	duplicatetargetcount = {
		name = "Duplicate Target Count",
		type = "function",
		desc = "A function which given a target returns the number of times that creature was selected as a target of this ability cast (e.g. via Allow Duplicate Targeting). Returns 0 if the creature was not targeted.",
	},
    inflictedconditions = {
        name = "Inflicted Conditions",
        type = "boolean",
        desc = "True if this ability cast has inflicted conditions on creatures.",
    },
	purgedconditions = {
		name = "Purged Conditions",
		type = "number",
		desc = "The number of conditions purged by this ability cast.",
	},

    forcedmovementdistance = {
        name = "Forced Movement Distance",
        type = "number",
        desc = "The total distance of forced movement caused by this ability.",
    },

    forcedmovementcollision = {
        name = "Forced Movement Collision",
        type = "boolean",
        desc = "True if any forced movement caused by this ability collided with a creature or object.",
    },

    negatedforcedmovement = {
        name = "Negated Forced Movement",
        type = "number",
        desc = "In the custom trigger of a power roll modifier with Negate Forced Movement: how many squares the target would have been force moved, after stability and bonuses. 0 otherwise.",
    },

    negatedforcedmovementtype = {
        name = "Negated Forced Movement Type",
        type = "text",
        desc = "In the custom trigger of a power roll modifier with Negate Forced Movement: the type of forced movement that was negated (push, pull, slide, vertical_push, vertical_pull or vertical_slide). Empty otherwise.",
    },

    forcedmovementcreaturecollision = {
        name = "Forced Movement Creature Collision",
        type = "boolean",
        desc = "True if a creature force moved by this ability collided with one or more other creatures.",
    },

    forcedmovementcreaturecollisioncount = {
        name = "Forced Movement Creature Collision Count",
        type = "number",
        desc = "The number of unique creatures involved in forced movement creature collisions, including the moved creatures.",
    },

    wasinforcedmovementcreaturecollision = {
        name = "Was In Forced Movement Creature Collision",
        type = "function",
        desc = "Returns true if the given creature was moved or struck in a forced movement creature collision caused by this ability.",
        examples = {"Was In Forced Movement Creature Collision(Target)"},
    },

    collidedwithtarget = {
        name = "Collided With Target",
        type = "function",
        desc = "Returns true if the given creature collided with another target of this ability during this ability's forced movement, whichever of the two was moved.",
        examples = {"Collided With Target(Target)"},
    },

    collisionpartner = {
        name = "Collision Partner",
        type = "function",
        desc = "Returns the creature the given creature first collided with during this ability's forced movement, whichever of the two was moved. Use Collision Partner Count to check one exists.",
        examples = {"Collision Partner(Target).Size"},
    },

    collisionpartnercount = {
        name = "Collision Partner Count",
        type = "function",
        desc = "Returns how many different creatures the given creature collided with during this ability's forced movement.",
        examples = {"Collision Partner Count(Target) > 0"},
    },

    collidedwithobject = {
        name = "Collided With Object",
        type = "function",
        desc = "Returns true if the given creature was force moved into an object or a wall by this ability.",
        examples = {"Collided With Object(Target)"},
    },

    forcedmovementcreaturecount = {
        name = "Forced Movement Creature Count",
        type = "number",
        desc = "The number of unique creatures that were actually force moved by this ability (excludes creatures that resisted due to stability or could not be moved).",
    },

    wasforcemoved = {
        name = "Was Force Moved",
        type = "function",
        desc = "Returns true if the given creature was actually force moved by this ability (false if it resisted due to stability or could not be moved).",
        examples = {"Was Force Moved(Target)"},
    },

    forcedmovementdamagedealt = {
        name = "Forced Movement Damage Dealt",
        type = "number",
        desc = "The amount of damage dealt by forced movement collisions while using this ability.",
        examples = {"Forced Movement Damage Dealt > 0"},
    },

    forcedmovementdamagedealttarget = {
        name = "Forced Movement Damage Dealt to Targets",
        type = "number",
        desc = "The amount of damage dealt by forced movement collisions to creatures targeted by this ability.",
        examples = {"Forced Movement Damage Dealt to Targets > 0"},
    },

    anytargethas = {
        name = "Any Target Has",
        type = "function",
        desc = "Returns true if any target of this ability has the named ongoing effect or condition. An optional second argument restricts the check to conditions applied by a specific creature.",
        examples = {
            "Any Target Has(\"Mark\")",
            "Any Target Has(\"Mark\", Triggerer)",
        },
    },

    anytargetcoverorconcealment = {
        name = "Any Target Cover Or Concealment",
        type = "boolean",
        desc = "True if any target of this ability has concealment, or has cover from at least one enemy (the Concealed and Cover From Any Enemy creature symbols).",
        examples = {"Cast.AnyTargetCoverOrConcealment"},
    },

    targetsadjacent = {
        name = "Targets Adjacent",
        type = "boolean",
        desc = "True if this cast currently has two or more targets and every pair of targets is adjacent to each other (within 1 square, accounting for the full space occupied by larger tokens). False if the cast has fewer than two targets.",
        examples = {"Cast.TargetCount = 2 and Cast.TargetsAdjacent"},
    },
}

ActivatedAbilityCast.lookupSymbols = {
	datatype = function(c)
		return "cast"
	end,

    mode = function(c)
        return c.mode
    end,

    memory = function(c)
        return function(str)
            if c.memory == false then
            print("MEMORY:: LOOKUP", str, "NONE")
                return nil
            end

            print("MEMORY:: LOOKUP", str, "HAVE", c.memory[str], "FROM", table.keys(c.memory))
            return c.memory[str]
        end
    end,

    firsttarget = function(c)
        local t = c.targets[1]
        if t ~= nil and t.token ~= nil then
            return t.token.properties
        end
    end,

    opportunityattackstriggered = function(c)
        return c.opportunityAttacksTriggered
    end,

    lastcreaturepassed = function(c)
        if c.lastCreaturePassedId == false then
            return nil
        end
        local token = dmhub.GetTokenById(c.lastCreaturePassedId)
        if token ~= nil then
            return token.properties
        end
    end,

	heroicresourcesgained = function(c)
        return c.heroicresourcesgained
	end,

    numberofaddedcreatures = function(c)
        return c.numberofaddedcreatures
    end,
    creaturelistsize = function(c)
        return c.creaturelistsize
    end,

    hastarget = function(c)
        return function(target)
            if type(target) == "function" then
                target = target("self")
            end

            if type(target) == "table" then
                local tok = dmhub.LookupToken(target)
                if tok ~= nil then
                    for i,t in ipairs(c.targets) do
                        if t.token ~= nil and t.token.charid == tok.charid then
                            return true
                        end
                    end
                end
            end

            return false
        end
    end,

    -- Returns true if any target of this cast has the named ongoing effect or condition.
    -- An optional second argument (a creature) restricts the check to conditions applied
    -- by that specific creature, e.g. Cast.AnyTargetHas("Mark", Triggerer).
    anytargethas = function(c)
        return function(condname, caster)
            condname = string.lower(condname)

            -- Coerce GoblinScript creature argument to a properties table
            if type(caster) == "function" then
                caster = caster("self")
            end

            local ongoingEffectsTable = GetTableCached("characterOngoingEffects")
            local conditionsTable = GetTableCached(CharacterCondition.tableName)

            for _, target in ipairs(c.targets) do
                if target.token ~= nil and target.token.valid then
                    local ongoingEffects = target.token.properties:ActiveOngoingEffects()
                    for _, effectInfo in ipairs(ongoingEffects) do
                        local ongoingEffectInfo = ongoingEffectsTable[effectInfo.ongoingEffectid]
                        if ongoingEffectInfo ~= nil then
                            local cond = conditionsTable[ongoingEffectInfo.condition]
                            local nameMatches = (cond ~= nil and string.lower(cond.name) == condname)
                                            or string.lower(ongoingEffectInfo.name) == condname
                            if nameMatches then
                                if caster == nil then
                                    return true
                                end
                                -- Check that the caster of this condition matches the provided creature
                                if effectInfo:try_get("casterInfo") ~= nil then
                                    local condCasterTok = dmhub.GetTokenById(effectInfo.casterInfo.tokenid)
                                    local casterTok = dmhub.LookupToken(caster)
                                    if condCasterTok ~= nil and casterTok ~= nil
                                       and condCasterTok.charid == casterTok.charid then
                                        return true
                                    end
                                end
                            end
                        end
                    end
                end
            end

            return false
        end
    end,

    --True if any target has concealment or cover (gates Agonizing Stinger's Malice trigger).
    anytargetcoverorconcealment = function(c)
        for _, target in ipairs(c:try_get("targets", {})) do
            if target.token ~= nil and target.token.valid and target.token.properties ~= nil then
                local props = target.token.properties
                if props:IsConcealed() or props:CalculateCoverFromEnemies().any then
                    return true
                end
            end
        end
        return false
    end,

    --Counts this cast's targets standing within `distance` squares of `creature`
    --(footprint-aware). Lets a trigger react once per ability rather than once per
    --target, e.g. a shield aura counting one absorption for an area attack.
    counttargetswithin = function(c)
        return function(creature, distance)
            if type(creature) == "function" then
                creature = creature("self")
            end

            distance = tonumber(distance) or 0
            local centerTok = type(creature) == "table" and dmhub.LookupToken(creature) or nil
            if centerTok == nil then
                return 0
            end

            local count = 0
            for _,t in ipairs(c:try_get("targets", {})) do
                if t.token ~= nil and t.token.valid and centerTok:Distance(t.token) <= distance then
                    count = count + 1
                end
            end

            return count
        end
    end,

    withinarea = function(c)
        return function(target)
            if type(target) == "function" then
                target = target("self")
            end

            --LuaShape userdata -- transient, stripped by serialization.
            --When this cast was sent across the network or restored from
            --storage, _tmp_targetArea is nil; WithinArea then returns false.
            local area = c:try_get("_tmp_targetArea")
            if area == nil then
                return false
            end

            if type(target) == "table" then
                local tok = dmhub.LookupToken(target)
                if tok ~= nil then
                    return area:ContainsToken(tok)
                end
            end

            return false
        end
    end,

	ability = function(c)
		return c.ability
	end,

	damagedealt = function(c)
        print("DAMAGE:: LOOKUP", c.damagedealt, c:try_get("_tmp_guid"))
		return c.damagedealt
	end,

	damageraw = function(c)
		return c.damageraw
	end,

	damagedealtagainst = function(c)
		return function(target)
			if type(target) == "function" then
				target = target("self")
			end

			if type(target) == "table" then
				local tok = dmhub.LookupToken(target)
				if tok ~= nil and c:has_key("damageTable") then
					local entry = c.damageTable[tok.charid]
					if entry ~= nil then
						return entry.dealt
					end
				end
			end
		end

	end,

	damagerawagainst = function(c)
		return function(target)
			if type(target) == "function" then
				target = target("self")
			end

			if type(target) == "table" and target.typeName == "creature" then
				local tok = dmhub.LookupToken(target)
				if tok ~= nil and c:has_key("damageTable") then
					local entry = c.damageTable[tok.charid]
					if entry ~= nil then
						return entry.raw
					end
				end
			end

		end
	end,

	naturalattackroll = function(c)
		return c.naturalattackroll
	end,

    naturalroll = function(c)
		return c.naturalRoll
	end,

    highroll = function(c)
        return c.highRoll
    end,

    lowroll = function(c)
        return c.lowRoll
    end,

	attackroll = function(c)
		return c.attackroll
	end,

	healing = function(c)
		return c.healing
	end,

	healroll = function(c)
		return c.healroll
	end,

	roll = function(c)
		return c.roll
	end,

    hasprimarytarget = function(c)
        return c:primarytarget() ~= nil
    end,

    primarytarget = function(c)
        local result = nil
        for i,target in ipairs(c:try_get("targets", {})) do
            if target.token ~= nil then
                result = target.token.properties
                break
            end
        end
        return result
    end,

	targetcount = function(c)
		local result = 0
		for i,target in ipairs(c:try_get("targets", {})) do
			if target.token ~= nil then
				result = result+1
			end
		end

		return result
	end,

    -- True if this cast has 2 or more targets and every pair of targets is
    -- adjacent (within 1 square, using token:Distance which accounts for the
    -- full space occupied by multi-square tokens). Works for creature and
    -- object targets alike; a target whose token has despawned falls back to
    -- its recorded loc, and a target with neither a live token nor a loc is
    -- skipped. Returns false when fewer than 2 measurable targets remain.
    targetsadjacent = function(c)
        local points = {}
        for _, target in ipairs(c:try_get("targets", {})) do
            if target.token ~= nil and target.token.valid then
                points[#points+1] = { token = target.token }
            elseif target.loc ~= nil then
                points[#points+1] = { loc = target.loc }
            end
        end

        if #points < 2 then
            return false
        end

        for i = 1, #points-1 do
            for j = i+1, #points do
                local a = points[i]
                local b = points[j]
                local dist
                if a.token ~= nil and b.token ~= nil then
                    dist = a.token:Distance(b.token)
                elseif a.token ~= nil then
                    dist = a.token:Distance(b.loc)
                elseif b.token ~= nil then
                    dist = b.token:Distance(a.loc)
                else
                    dist = a.loc:DistanceInTiles(b.loc)
                end

                if dist == nil or dist > 1 then
                    return false
                end
            end
        end

        return true
    end,

	spacesmoved = function(c)
		return c.spacesMoved
	end,

	--Movement accumulated since the most recent BeginInvocationMovementScope
	--call (one pass of an invoke behavior's Choose Invocation Order loop),
	--excluding teleport-style distance (see CountTeleportDistance). If no scope
	--was ever begun the bases are 0, so this degrades to "all non-teleport
	--movement of the cast".
	spacesmovedthisinvocation = function(c)
		local moved = c.spacesMoved - c:try_get("_tmp_spacesMovedInvocationBase", 0)
		local teleported = c:try_get("_tmp_teleportSpacesMoved", 0) - c:try_get("_tmp_teleportSpacesMovedInvocationBase", 0)
		return math.max(0, moved - teleported)
	end,

	tier = function(c)
		return c.tier
	end,

	tierfortarget = function(c)
		return function(target)
			if type(target) == "function" then
				target = target("self")
			end

			local targetToken = dmhub.LookupToken(target)
			if targetToken == nil then
				return c.tier
			end

			return c:try_get("tokenToTier", {})[targetToken.charid] or c.tier
		end
	end,

	duplicatetargetcount = function(c)
		return function(target)
			if type(target) == "function" then
				target = target("self")
			end

			local targetToken = dmhub.LookupToken(target)
			if targetToken == nil then
				return 0
			end

			local result = 0
			for _,t in ipairs(c:try_get("targets", {})) do
				if t.token ~= nil and t.token.charid == targetToken.charid then
					result = result + 1
				end
			end

			return result
		end
	end,

    inflictedconditions = function(c)
        return c:try_get("inflictedConditions") ~= nil
    end,

	purgedconditions = function(c)
		return c:try_get("purgedConditions") or 0
	end,

    forcedmovementdistance = function(c)
        local paths = c:get_or_add("forcedMovementPaths", {})
        local totalDistance = 0
        for _, path in ipairs(paths) do
            totalDistance = totalDistance + path.numSteps
        end
        print("MEMORY:: FORCED MOVEMENT DISTANCE =", totalDistance, "FROM", #paths)
        return totalDistance
    end,

    forcedmovementcollision = function(c)
        return c.forcedMovementCollision
    end,

    negatedforcedmovement = function(cast)
        return cast:try_get("negatedForcedMovement", 0)
    end,

    negatedforcedmovementtype = function(cast)
        return cast:try_get("negatedForcedMovementType", "")
    end,

    forcedmovementcreaturecollision = function(c)
        return next(c:try_get("forcedMovementCreatureCollisionIds", {})) ~= nil
    end,

    forcedmovementcreaturecollisioncount = function(c)
        local ids = c:try_get("forcedMovementCreatureCollisionIds", {})
        local count = 0
        for _ in pairs(ids) do
            count = count + 1
        end
        return count
    end,

    wasinforcedmovementcreaturecollision = function(c)
        return function(target)
            if type(target) == "function" then
                target = target("self")
            end

            if type(target) == "table" then
                local tok = dmhub.LookupToken(target)
                if tok ~= nil then
                    local ids = c:try_get("forcedMovementCreatureCollisionIds", {})
                    return ids[tok.charid] == true
                end
            end

            return false
        end
    end,

    collidedwithtarget = function(c)
        return function(target)
            if type(target) == "function" then
                target = target("self")
            end
            local tok = type(target) == "table" and dmhub.LookupToken(target) or nil
            if tok == nil then
                return false
            end
            local partners = c:try_get("forcedMovementCollisionPartners", {})[tok.charid]
            if partners == nil then
                return false
            end
            for _,t in ipairs(c:try_get("targets", {})) do
                if t.token ~= nil and t.token.charid ~= tok.charid and partners[t.token.charid] then
                    return true
                end
            end
            return false
        end
    end,

    collisionpartner = function(c)
        return function(target)
            if type(target) == "function" then
                target = target("self")
            end
            local tok = type(target) == "table" and dmhub.LookupToken(target) or nil
            if tok == nil then
                return nil
            end
            local order = c:try_get("forcedMovementCollisionOrder", {})[tok.charid]
            local first = order ~= nil and order[1] or nil
            local partnerTok = first ~= nil and dmhub.GetCharacterById(first) or nil
            if partnerTok == nil then
                return nil
            end
            return GenerateSymbols(partnerTok.properties)
        end
    end,

    collisionpartnercount = function(c)
        return function(target)
            if type(target) == "function" then
                target = target("self")
            end
            local tok = type(target) == "table" and dmhub.LookupToken(target) or nil
            if tok == nil then
                return 0
            end
            local order = c:try_get("forcedMovementCollisionOrder", {})[tok.charid]
            return order ~= nil and #order or 0
        end
    end,

    collidedwithobject = function(c)
        return function(target)
            if type(target) == "function" then
                target = target("self")
            end
            local tok = type(target) == "table" and dmhub.LookupToken(target) or nil
            if tok == nil then
                return false
            end
            return c:try_get("forcedMovementObjectCollisionIds", {})[tok.charid] == true
        end
    end,

    -- Per-creature form of Forced Movement Creature Count: reads the ids that
    -- RecordForcedMovementCreature stores as each forced move resolves.
    wasforcemoved = function(c)
        return function(target)
            if type(target) == "function" then
                target = target("self")
            end

            if type(target) == "table" then
                local tok = dmhub.LookupToken(target)
                if tok ~= nil then
                    local ids = c:try_get("forcedMovementCreatureIds", {})
                    return ids[tok.charid] == true
                end
            end

            return false
        end
    end,

    forcedmovementcreaturecount = function(c)
        local ids = c:try_get("forcedMovementCreatureIds", {})
        local count = 0
        for _ in pairs(ids) do
            count = count + 1
        end
        return count
    end,

    forcedmovementdamagedealt = function(c)
        return c.forcedMovementDamageDealt
    end,

    forcedmovementdamagedealttarget = function(c)
        return c.forcedMovementDamageDealtTarget
    end,
}

--- Records the creatures in a terminal forced-movement collision. The moved
--- token only qualifies when at least one non-object creature was struck.
--- @param movedToken CharacterToken
--- @param collidedTokens CharacterToken[]
function ActivatedAbilityCast:RecordForcedMovementCreatureCollision(movedToken, collidedTokens)
    if movedToken == nil or movedToken.isObject or movedToken.charid == nil then
        return
    end

    local collidedCreatureIds = {}
    for _, tok in ipairs(collidedTokens or {}) do
        if tok ~= nil and not tok.isObject and tok.charid ~= nil then
            collidedCreatureIds[#collidedCreatureIds+1] = tok.charid
        end
    end

    if #collidedCreatureIds == 0 then
        return
    end

    local ids = self:get_or_add("forcedMovementCreatureCollisionIds", {})
    ids[movedToken.charid] = true
    for _, charid in ipairs(collidedCreatureIds) do
        ids[charid] = true
    end

    -- Who hit whom, kept both ways, so Collision Partner can answer for
    -- either the moved creature or the one it was moved into.
    local partners = self:get_or_add("forcedMovementCollisionPartners", {})
    local order = self:get_or_add("forcedMovementCollisionOrder", {})
    local function link(a, b)
        local set = partners[a]
        if set == nil then
            set = {}
            partners[a] = set
        end
        if not set[b] then
            set[b] = true
            local list = order[a]
            if list == nil then
                list = {}
                order[a] = list
            end
            list[#list+1] = b
        end
    end
    for _, charid in ipairs(collidedCreatureIds) do
        link(movedToken.charid, charid)
        link(charid, movedToken.charid)
    end
end

--- Records that a creature was force moved into an object or a wall.
--- @param movedToken CharacterToken
function ActivatedAbilityCast:RecordForcedMovementObjectCollision(movedToken)
    if movedToken == nil or movedToken.isObject or movedToken.charid == nil then
        return
    end
    local ids = self:get_or_add("forcedMovementObjectCollisionIds", {})
    ids[movedToken.charid] = true
end

--- This cast's unique id, created the first time it is asked for. Use it to tell
--- one use of an ability from another, e.g. when adding up damage per ability.
--- @return string
function ActivatedAbilityCast:EnsureGuid()
    local guid = self:try_get("guid")
    if guid == nil then
        guid = dmhub.GenerateGuid()
        self.guid = guid
    end
    return guid
end

--- @param retarget {casterid: string, tokenid: string, retargetid: string, retargetType: 'all'|'forcemove'|'none'|'caster'}
function ActivatedAbilityCast:RecordRetarget(retarget)
    local retargets = self:get_or_add("retargets", {})
    retargets[#retargets+1] = retarget
end

--- True if an identical retarget has already been recorded on this cast.
--- @param tokenid string
--- @param retargetid string
--- @param retargetType string
--- @return boolean
function ActivatedAbilityCast:HasRetarget(tokenid, retargetid, retargetType)
    for _, retarget in ipairs(self:try_get("retargets", {})) do
        if retarget.tokenid == tokenid and retarget.retargetid == retargetid and retarget.retargetType == retargetType then
            return true
        end
    end
    return false
end

--- Records (or clears) an open roll's "all" retarget for tokenid, so the dialog
--- can rebuild that row for the new creature. Pass a nil retargetid when the
--- trigger was withdrawn. Returns true if anything changed.
--- @param tokenid string the target the strike was originally aimed at
--- @param casterid string the trigger's owner
--- @param retargetid nil|string the creature the trigger redirected to
--- @return boolean
function ActivatedAbilityCast:SyncLiveRetarget(tokenid, casterid, retargetid)
    local retargets = self:get_or_add("retargets", {})
    local changed = false
    for i = #retargets, 1, -1 do
        local retarget = retargets[i]
        if retarget.live and retarget.tokenid == tokenid and retarget.retargetid ~= retargetid then
            table.remove(retargets, i)
            changed = true
        end
    end
    if type(retargetid) == "string" and not self:HasRetarget(tokenid, retargetid, "all") then
        retargets[#retargets+1] = { casterid = casterid, tokenid = tokenid, retargetid = retargetid, retargetType = "all", live = true }
        changed = true
    end
    return changed
end

function ActivatedAbilityCast:RedirectTarget(target)
    local retargets = self:try_get("retargets")
    if retargets == nil then
        return target
    end

    for i,retarget in ipairs(retargets) do
        if retarget.retargetType == "all" and target.token ~= nil and retarget.tokenid == target.token.charid then
            local newToken = dmhub.GetTokenById(retarget.retargetid)
            if newToken ~= nil then
                local entry = table.shallow_copy(target)
                entry.originalid = target.token.charid
                entry.token = newToken
                entry.loc = newToken.loc
                return entry
            end
        end
    end

    return target
end

function ActivatedAbilityCast:RedirectDamageTarget(targetToken)
    local retargets = self:try_get("retargets", {})

    for i,retarget in ipairs(retargets) do
        if retarget.retargetType == "none" and retarget.tokenid == targetToken.charid then
            local newToken = dmhub.GetTokenById(retarget.retargetid)
            local newCaster = dmhub.GetTokenById(retarget.casterid)
            if newToken ~= nil then
                return newToken
            end
        end
    end
end

--- The creature that shares targetToken's damage from this cast (a "split"
--- retarget, e.g. the Bendrak's Warp Perceptions), or nil. The original target
--- keeps every other effect.
--- @param targetToken CharacterToken
--- @return CharacterToken|nil
function ActivatedAbilityCast:SplitDamageTarget(targetToken)
    for _,retarget in ipairs(self:try_get("retargets", {})) do
        if retarget.retargetType == "split" and retarget.tokenid == targetToken.charid then
            local newToken = dmhub.GetTokenById(retarget.retargetid)
            if newToken ~= nil and newToken.valid and newToken.properties ~= nil then
                return newToken
            end
        end
    end
    return nil
end

function ActivatedAbilityCast:RemapForceMoveTargetAndCaster(targetToken, casterToken)
    local retargets = self:try_get("retargets")
    if retargets == nil then
        return targetToken, casterToken
    end

    for i,retarget in ipairs(retargets) do
        if retarget.retargetType == "forcemove" and retarget.tokenid == targetToken.charid then
            local newToken = dmhub.GetTokenById(retarget.retargetid)
            local newCaster = dmhub.GetTokenById(retarget.casterid)
            if newToken ~= nil then
                return newToken, (newCaster or casterToken)
            end
        end
    end

    return targetToken, casterToken
end

--- Returns the "main attacker" token for a target in a squad coordinated strike: the
--- first targetPairs entry whose b == targetToken.charid (the first minion to
--- attack that creature). Used to source non-damage effects (forced movement
--- origin, conditions, caster-benefit behaviors like heals and shifts) from the
--- main minion for THAT creature when a squad splits its attacks. Falls back to
--- defaultToken when there is no squad pairing for this target (e.g. non-squad
--- casts), so callers can pass the cast caster.
--- @param symbols table the cast symbols table (uses symbols.targetPairs)
--- @param targetToken CharacterToken
--- @param defaultToken CharacterToken
--- @return CharacterToken
function ActivatedAbilityCast:MainAttackerForTarget(symbols, targetToken, defaultToken)
    if symbols == nil or symbols.targetPairs == nil or targetToken == nil then
        return defaultToken
    end
    local defaultCharid = defaultToken ~= nil and defaultToken.charid or nil
    for _, pair in ipairs(symbols.targetPairs) do
        if pair.b == targetToken.charid then
            if pair.a ~= defaultCharid then
                local attackerTok = dmhub.GetTokenById(pair.a)
                if attackerTok ~= nil and attackerTok.valid then
                    return attackerTok
                end
            end
            return defaultToken
        end
    end
    return defaultToken
end

--- Returns the casterToken that should be used to resolve a power-roll command for
--- this particular target. Used by PowerRollBehavior so that "caster"-type retargets
--- swap the source for ALL effects produced by the command -- push direction, taunt
--- source, prone source, etc. -- not just forced movement (which has its own narrower
--- `forcemove` retarget type queried inside the push pattern).
---
--- Currently used by partner-burst abilities (e.g. Bring the Thunder's Spend 1
--- Ferocity), where enemies in the partner shape only should be pushed away from /
--- taunted by / etc. the partner caster (the beastheart) rather than the original
--- caster (the companion).
--- @param targetToken CharacterToken
--- @param casterToken CharacterToken
--- @return CharacterToken
function ActivatedAbilityCast:RemapCasterForTarget(targetToken, casterToken)
    local retargets = self:try_get("retargets")
    if retargets == nil or targetToken == nil then
        return casterToken
    end

    for _, retarget in ipairs(retargets) do
        if retarget.retargetType == "caster" and retarget.tokenid == targetToken.charid then
            local newCaster = dmhub.GetTokenById(retarget.casterid)
            if newCaster ~= nil and newCaster.valid then
                return newCaster
            end
        end
    end

    return casterToken
end

function ActivatedAbilityCast:RecordInflictedCondition(conditionid, charid)
    local inflictedConditions = self:get_or_add("inflictedConditions", {})
    local list = inflictedConditions[conditionid] or {}
    list[#list+1] = charid
    inflictedConditions[conditionid] = list
end

--- Remember an ongoing effect instance this cast applied or refreshed.
--- @param effectInstance CharacterOngoingEffectInstance
function ActivatedAbilityCast:RecordAppliedOngoingEffect(effectInstance)
    --older effects have no id of their own: they all share "deprecated", so skip them.
    if effectInstance.id == "deprecated" then
        return
    end
    self:get_or_add("appliedOngoingEffects", {})[effectInstance.id] = true
end

function ActivatedAbilityCast:CountDamage(targetToken, damageDealt, damageRaw, isRolledDamage, patrondamage)
	if isRolledDamage then
		self.hasRolledDamage = true
	end
	--Sticky flag: any patron-tagged damage event during the cast latches dealsPatronDamage
	--so Cast.DealsPatronDamage in GoblinScript resolves to 1 after the fact (e.g. for
	--an Elder Sorcery `activationCondition: "Cast.DealsPatronDamage = 1"` check).
	if patrondamage then
		self.dealsPatronDamage = true
	end
	self.damagedealt = self.damagedealt + damageDealt
	self.damageraw = self.damageraw + damageRaw
    self._tmp_guid = dmhub.GenerateGuid()
    print("DAMAGE:: COUNT", damageDealt, "->", self.damagedealt, self._tmp_guid)

	self.damageTable = self:try_get("damageTable", {})

	self.damageTable[targetToken.charid] = self.damageTable[targetToken.charid] or { dealt = 0, raw = 0 }
	self.damageTable[targetToken.charid].dealt = self.damageTable[targetToken.charid].dealt + damageDealt
	self.damageTable[targetToken.charid].raw = self.damageTable[targetToken.charid].raw + damageRaw
end

--Marks the start of a new per-target invocation scope. Called by
--ActivatedAbilityInvokeAbilityBehavior at the top of each pass of its
--Choose Invocation Order (promptWhenResolving) loop, so the
--SpacesMovedThisInvocation GoblinScript symbol reports only the movement
--that happened while resolving the CURRENT chosen target. Deliberately NOT
--called by every invoke behavior: nested invokes (e.g. a shift invoked as
--one leg of a multi-behavior chain) would otherwise reset the scope right
--before their own parameter formulas are evaluated, zeroing the symbol.
--The bases are _tmp_ (transient) fields: they are per-client scratch state
--and must not be serialized with the cast.
function ActivatedAbilityCast:BeginInvocationMovementScope()
    self._tmp_spacesMovedInvocationBase = self.spacesMoved
    self._tmp_teleportSpacesMovedInvocationBase = self:try_get("_tmp_teleportSpacesMoved", 0)
end

--Records distance covered by teleport-style repositioning (teleport, relocate,
--creature swap). These DO count toward spacesMoved (existing content depends on
--that), but SpacesMovedThisInvocation subtracts them so a teleport does not
--consume a "remainder of your speed" budget computed from it.
function ActivatedAbilityCast:CountTeleportDistance(distance)
    self._tmp_teleportSpacesMoved = self:try_get("_tmp_teleportSpacesMoved", 0) + distance
end

function ActivatedAbilityCast:CountForcedMovementDamage(damageDealt, creature)
	self.forcedMovementDamageDealt = self.forcedMovementDamageDealt + damageDealt
	if creature ~= nil then
		local tok = dmhub.LookupToken(creature)
		if tok ~= nil then
			for _,t in ipairs(self.targets) do
				if t.token ~= nil and t.token.charid == tok.charid then
					self.forcedMovementDamageDealtTarget = self.forcedMovementDamageDealtTarget + damageDealt
					break
				end
			end
		end
	end
end

function ActivatedAbilityCast:AddParam(args)
	local params = self:get_or_add("params", {})
	params[args.id] = params[args.id] or {}
	local list = params[args.id]
	list[#list+1] = args
end

function ActivatedAbilityCast:GetParamModifications(id)
	local params = self:try_get("params", {})
	return params[id] or {}
end

function ActivatedAbilityCast:SetTierResult(targetToken, tier)
	self.tier = tier
	self.tokenToTier = self:get_or_add("tokenToTier", {})
	self.tokenToTier[targetToken.charid] = tier
end

function ActivatedAbilityCast:RecordForcedMovementPath(path)
    local paths = self:get_or_add("forcedMovementPaths", {})
    paths[#paths+1] = path
end

function ActivatedAbilityCast:RecordForcedMovementCreature(charid)
    local ids = self:get_or_add("forcedMovementCreatureIds", {})
    ids[charid] = true
end

function ActivatedAbilityCast:GetVacatedSpaces()
    local result = {}
    local paths = self:try_get("forcedMovementPaths", {})
    for i,path in ipairs(paths) do
        for _,step in ipairs(path.steps) do
            result[#result+1] = step
        end
    end
    return result
end

function ActivatedAbilityCast:StoreMemory(name, value)
    if self.memory == false then
        self.memory = {}
    end

    self.memory[name] = value
end
