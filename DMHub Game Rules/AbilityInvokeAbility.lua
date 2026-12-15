local mod = dmhub.GetModLoading()

--- @class ActivatedAbilityInvokeAbilityBehavior: ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityInvokeAbilityBehavior
--- @field customAbility ActivatedAbility
ActivatedAbilityInvokeAbilityBehavior = RegisterGameType("ActivatedAbilityInvokeAbilityBehavior", "ActivatedAbilityBehavior")

--- @class AbilityInvocation: GameType
--- @field new fun(o?: table): AbilityInvocation
--- @field symbols table
--- @field userid string
--- @field targetid string
--- @field subjectid string?
--- @field namedAbility string
--- @field standardAbility string
--- @field standardAbilityParams table?
--- @field abilityAttr table?
--- @field targetingOverride string?
--- @field timestamp number|string Server time once the server resolves it; the ServerTimestamp() placeholder string until then.
AbilityInvocation = RegisterGameType("AbilityInvocation")

--- @class InvokeTargetType
--- @field id string stored in the behavior's abilityType
--- @field text string the editor's Type dropdown text
--- @field resolve fun(behavior: ActivatedAbilityInvokeAbilityBehavior, casterToken: CharacterToken): ActivatedAbility|nil the ability to invoke, asked for once per cast; every target gets its own copy, so it may return a shared or cached ability; nil invokes nothing. Return the ability before the invoker's bonuses: the copy goes through the invoker's modifiers (its kit's included, where the keywords match) and then its PostProcessInvokedAbility
--- @field preview nil|fun(behavior: ActivatedAbilityInvokeAbilityBehavior, caster: creature|nil): ActivatedAbility|nil optional: the ability as code outside a cast should see it (the ability card's tier table, whether the invoke counts as a signature ability or free strike). Callers only read the result, so it may be a shared or cached ability. caster can be nil (a card with no token); without preview those readers see nothing. The Monster AI plans with it and then casts what resolve returns, so return the same ability (name and behaviors) resolve will. The card shows this ability without kit and companion bonuses: those are added only when it is cast.

--Invoke target types a module added (RegisterTargetType), by id. Kept on the
--global table so reloading only this file does not lose them.
--- @type table<string, InvokeTargetType>
g_extraInvokeTargetTypes = rawget(_G, "g_extraInvokeTargetTypes") or {}
local g_extraTargetTypes = g_extraInvokeTargetTypes

--- Add an entry to the Invoke Ability behavior's Type list. At cast time its
--- resolve function supplies the ability, which is then cast the way a
--- "Custom Ability" is: the invoking ability's modifiers and parameters apply,
--- and the invoker always casts it (the "Target Player Casts" option is hidden).
--- Registering an id again replaces it. The built-in ids (custom, named, standard,
--- chooseClassAbility) are refused with an error.
--- @param args InvokeTargetType
function ActivatedAbilityInvokeAbilityBehavior.RegisterTargetType(args)
	--A built-in type's id would take over every existing invoke of that type.
	if args.id == "custom" or args.id == "named" or args.id == "standard" or args.id == "chooseClassAbility" then
		dmhub.Error(string.format("Invoke Ability: %s is a built-in type; register under another id", args.id))
		return
	end
	--The editor sorts the type list by text and every cast calls resolve, so a type
	--missing either would break the editor or every cast of it.
	if type(args.id) ~= "string" or type(args.text) ~= "string" or type(args.resolve) ~= "function" then
		dmhub.Error(string.format("Invoke Ability: target type %s needs a string id and text and a resolve function", tostring(args.id)))
		return
	end
	if args.preview ~= nil and type(args.preview) ~= "function" then
		dmhub.Error(string.format("Invoke Ability: target type %s has a preview that is not a function", args.id))
		return
	end
	g_extraTargetTypes[args.id] = args
end

--- True when the invoke casts an ability it holds rather than one looked up by
--- name or id: "Custom Ability" and every registered target type.
--- @return boolean
function ActivatedAbilityInvokeAbilityBehavior:CastsAsCustom()
	return self.abilityType == "custom" or self:UsesRegisteredType()
end

--- True when a module-registered target type supplies this invoke's ability. Code that
--- adds kit or companion bonuses into nested abilities skips these: any customAbility
--- left on them is never cast, and the ability they do cast gets those bonuses when it is cast.
--- @return boolean
function ActivatedAbilityInvokeAbilityBehavior:UsesRegisteredType()
	return g_extraTargetTypes[self.abilityType] ~= nil
end

--- The ability this invoke holds, for code that reads it outside a cast (an ability
--- card's tier table, whether it counts as a strike): "Custom Ability"'s own ability,
--- or a registered type's preview. Nil for other types and when there is none.
--- Treat the result as read-only.
--- @param caster creature|nil
--- @return ActivatedAbility|nil
function ActivatedAbilityInvokeAbilityBehavior:HeldAbility(caster)
	if self.abilityType == "custom" then
		--customAbility has no class default, so read it safely.
		return self:try_get("customAbility")
	end
	local registeredType = g_extraTargetTypes[self.abilityType]
	if registeredType == nil or registeredType.preview == nil then
		return nil
	end
	--Cards redraw often, so a module's error is printed rather than raised as a popup.
	local ok, result = pcall(registeredType.preview, self, caster)
	if not ok then
		print(string.format("INVOKE:: type %s preview failed: %s", self.abilityType, tostring(result)))
		return nil
	end
	return result
end

AbilityUtils = {
	--utility to scan an ability for e.g. <<range>> and extract all parameters.
	ExtractAbilityParameters = function(node, output)
		if type(node) ~= "table" then
			return
		end

		for k,v in pairs(node) do
			if type(v) == "string" and k ~= "importMatch" then
				local s = v

				for count=1,8 do
					local match = regex.MatchGroups(s, "^.*?<<(?<name>[a-zA-Z_]+)(?<defaultValue>=[0-9 a-zA-Z]*)?>>(?<tail>.*)$")
					if match == nil then
						break
					end

                    print("EXTRACT:: MATCH", match.name, match.defaultValue or "no default", "FROM", s, "KEY =", k)

                    local defaultValue = ""

                    if match.defaultValue then
                        defaultValue = string.sub(match.defaultValue, 2) --remove the = from the default value.
                    end

					output[match.name] = {defaultValue = defaultValue}
					s = match.tail
				end

			elseif type(v) == "table" then
				AbilityUtils.ExtractAbilityParameters(v, output)
			end
		end
	end,

	DeepReplaceAbility = function(node, from, to)
		if type(node) ~= "table" then
			return
		end

        if string.starts_with(from, "<<") and string.ends_with(from, ">>") then
            --add in a regex match for the default value, =.* as an optional part of the parameter name, before the >>.
            from = string.sub(from, 1, -3) .."(=[0-9 a-zA-Z]*)?"..string.sub(from, -2)
        end

		for k,v in pairs(node) do
			if v == from then
				node[k] = to
			elseif type(v) == "string" then
				node[k] = regex.ReplaceAll(v, from, to)
			else
				AbilityUtils.DeepReplaceAbility(v, from, to)
			end
		end
	end,

    SetDefaultParameters = function(node, from)
		if type(node) ~= "table" then
			return
		end
		for k,v in pairs(node) do
            if type(v) == "string" then
                local s = v
                local match = regex.MatchGroups(s, "^.*?<<" .. from .. "(?<defaultValue>=[0-9 a-zA-Z]*)?>>(?<tail>.*)$")

                if match ~= nil then
                    local defaultValue = match.defaultValue or ""
                    if string.starts_with(defaultValue, "=") then
                        defaultValue = string.sub(defaultValue, 2) --remove the = from the default value.
                    end

                    if defaultValue == "" then
                        node[k] = regex.ReplaceAll(s, "<<" .. from .. ">>", "")
                    else
                        node[k] = regex.ReplaceAll(s, "<<" .. from .. "=[0-9 a-zA-Z]*>>", defaultValue)
                    end
                end
            else
                AbilityUtils.SetDefaultParameters(v, from)
            end
        end
    end,

	--utility to scan for an <<expression>> in a string and evaluate it as goblin script.
	--Useful to evaluate in the context of the caster.
	---@param str string
	---@param symbols any Symbol lookup for the GoblinScript.
	---@return string
	SubstituteAbilityParameters = function(str, symbols)
        str = StringInterpolateGoblinScript(str, symbols) --[[@as string]]
		local result = ""
		for i=1,8 do
			local match = regex.MatchGroups(str, "^(?<head>.*)?<<(?<expression>.*?)>>(?<tail>.*)$")
			if match == nil then
				result = result .. str
				break
			end

			result = result .. match.head

            local val = dmhub.EvalGoblinScript(match.expression, symbols, "Substitute parameter in invocation") 
			result = result .. val

			str = match.tail
		end

		return result
	end,
}



ActivatedAbility.RegisterType
{
	id = 'invoke_ability',
	text = 'Invoke Ability',
	createBehavior = function()
		local customAbility = ActivatedAbility.Create()
		customAbility.name = "Invoked Ability"
		return ActivatedAbilityInvokeAbilityBehavior.new{
			customAbility = customAbility,
		}
	end,
}

ActivatedAbilityInvokeAbilityBehavior.summary = 'Invoke Ability'
ActivatedAbilityInvokeAbilityBehavior.promptText = ''

--Set on invokes whose prompt asks the player to decide a hide that depends on
--cover or concealment: the invoked ability shows the Hide maneuver's red enemy
--sight-line arrows while its prompt is up. It lives here rather than on the
--invoked ability because the "may hide" helper abilities are shared by content
--whose rules differ -- some grant the hide with no cover needed at all.
ActivatedAbilityInvokeAbilityBehavior.hideSightlines = false
--When true (standard abilities, applyto targets): post a red "!" prompt card on each target instead of casting.
ActivatedAbilityInvokeAbilityBehavior.promptCard = false

--if true we will invoke on the caster token.
ActivatedAbilityInvokeAbilityBehavior.invokeOnCaster = false
ActivatedAbilityInvokeAbilityBehavior.runOnController = false
--Where the invoked ability measures its range from (data-only field): "" = the creature
--casting it, "parent_primary_target" / "parent_current_target" = the parent's target,
--"caster" = the creature casting the PARENT ability (e.g. land a teleported ally next to the
--creature that brought it, rather than within range of the ally itself).
ActivatedAbilityInvokeAbilityBehavior.rangeOrigin = ""

--If false (the default), the invoked ability will not use squad coordination even if
--it would normally (signature abilities, free strikes, other Strike-keyworded
--abilities, and squad maneuvers). Set true to opt in.
ActivatedAbilityInvokeAbilityBehavior.useSquadCoordination = false

local function GetParentPrimaryTargetTokenId(options)
    local cast = options ~= nil and options.symbols ~= nil and options.symbols.cast or nil
    for _,target in ipairs(cast ~= nil and cast.targets or {}) do
        local targetToken = target.token
        if targetToken ~= nil and targetToken.valid and targetToken.id ~= nil then
            return targetToken.id
        end
    end

    return nil
end

--Squad caster-side invokes receive the main attacker as their current target.
--Reverse its targetPairs entry to recover the parent target that attacker chose.
local function GetParentCurrentTargetTokenId(options, currentToken)
    local symbols = options ~= nil and options.symbols or nil
    if symbols ~= nil and currentToken ~= nil then
        for _,pair in ipairs(symbols.targetPairs or {}) do
            if pair.a == currentToken.charid or pair.a == currentToken.id then
                local targetToken = dmhub.GetTokenById(pair.b)
                if targetToken ~= nil and targetToken.valid and targetToken.charid ~= nil then
                    return targetToken.charid
                end
            end
        end
    end

    return GetParentPrimaryTargetTokenId(options)
end

local function GetParentCurrentTargetToken(options, currentToken)
    local tokenId = GetParentCurrentTargetTokenId(options, currentToken)
    if tokenId == nil then
        return nil
    end

    local token = dmhub.GetTokenById(tokenId)
    if token == nil or not token.valid or token.properties == nil then
        return nil
    end

    return token
end

local g_movementConstraintOptions = {
    { id = "none", text = "None" },
    { id = "toward", text = "Move Toward" },
    { id = "away", text = "Move Away" },
    { id = "not_closer", text = "Cannot End Closer" },
}

local g_movementConstraintAnchorOptions = {
    { id = "caster", text = "Invoking Ability's Caster" },
    { id = "attacker", text = "Triggering Attacker" },
    { id = "parent_target", text = "Parent Target" },
    { id = "nearest_creature", text = "Nearest Creature" },
    { id = "nearest_enemy", text = "Nearest Enemy" },
    { id = "all_matching", text = "All Matching Creatures" },
}

local g_movementConstraintPhrases = {
    toward = "toward",
    away = "away from",
    not_closer = "without ending closer to",
}

local g_movementConstraintAnchorNames = {
    caster = "the invoking creature",
    attacker = "the attacker",
    parent_target = "the parent target",
    nearest_creature = "the nearest creature",
    nearest_enemy = "the nearest enemy",
    all_matching = "the matching creatures",
}

--- Rules-style phrase for a movement constraint, like "toward the nearest enemy within 3 squares of the
--- target", appended to the generated forced-movement prompt. nil when the behavior has no constraint.
--- @param behavior ActivatedAbilityInvokeAbilityBehavior
--- @return string|nil
local function DescribeMovementConstraint(behavior)
    local phrase = g_movementConstraintPhrases[behavior:try_get("movementConstraint", "none")]
    if phrase == nil then
        return nil
    end

    local anchorType = behavior:try_get("movementConstraintAnchor", "caster")
    local text = phrase .. " " .. (g_movementConstraintAnchorNames[anchorType] or "the anchor")

    --The distance only limits the anchors that are searched for (see CollectMovementConstraintCandidates).
    --%g, not %d: the editor accepts a fractional distance, which %d would raise on.
    local maxDistance = tonumber(behavior:try_get("movementConstraintAnchorDistance"))
    if maxDistance ~= nil and (anchorType == "nearest_enemy" or anchorType == "nearest_creature" or anchorType == "all_matching") then
        text = text .. string.format(" within %g square%s of the target", maxDistance, maxDistance == 1 and "" or "s")
    end

    return text
end

local function ResolveMovementConstraintToken(value)
    if type(value) == "function" then
        value = value("self")
    end

    if value == nil then
        return nil
    end

    local token = dmhub.LookupToken(value)
    if token == nil or not token.valid or token.properties == nil then
        return nil
    end

    return token
end

local function MovementConstraintCandidateIsLiving(candidate, movedToken)
    return candidate ~= nil
        and candidate.valid
        and candidate.properties ~= nil
        and candidate.charid ~= movedToken.charid
        and candidate.hasTokenOnThisMap
        and not candidate.properties:IsDead()
end

local function MovementConstraintCandidatePassesFilter(behavior, candidate, casterToken, movedToken, parentTargetToken, options)
    local filter = behavior:try_get("movementConstraintFilter", "")
    if trim(filter) == "" then
        return true
    end

    local formulaSymbols = table.shallow_copy(options.symbols or {})
    formulaSymbols.target = GenerateSymbols(candidate.properties)
    formulaSymbols.caster = GenerateSymbols(casterToken.properties)
    formulaSymbols.invoker = GenerateSymbols(casterToken.properties)
    formulaSymbols.mover = GenerateSymbols(movedToken.properties)
    if parentTargetToken ~= nil then
        formulaSymbols.parenttarget = GenerateSymbols(parentTargetToken.properties)
    end

    return GoblinScriptTrue(ExecuteGoblinScript(filter,
        casterToken.properties:LookupSymbol(formulaSymbols), 0, "Movement Constraint Anchor Filter"))
end

local function CollectMovementConstraintCandidates(behavior, anchorType, casterToken, movedToken, parentTargetToken, options)
    local candidates = {}
    local maxDistance = tonumber(behavior:try_get("movementConstraintAnchorDistance"))

    for _,candidate in ipairs(dmhub.allTokens) do
        local include = MovementConstraintCandidateIsLiving(candidate, movedToken)
        if include and anchorType == "nearest_enemy" then
            --strict == false: tri-state IsFriendForTargeting, nil (neutral) is not an enemy.
            include = IsFriendForTargeting(casterToken, candidate) == false
        end
        if include and maxDistance ~= nil and movedToken:Distance(candidate) > maxDistance then
            include = false
        end
        if include and not MovementConstraintCandidatePassesFilter(behavior, candidate, casterToken,
                movedToken, parentTargetToken, options) then
            include = false
        end
        if include then
            candidates[#candidates+1] = candidate
        end
    end

    return candidates
end

local function ChooseNearestMovementConstraintAnchor(behavior, casterToken, movedToken, candidates)
    local nearestDistance = nil
    local nearest = {}
    for _,candidate in ipairs(candidates) do
        local distance = movedToken:Distance(candidate)
        if nearestDistance == nil or distance < nearestDistance then
            nearestDistance = distance
            nearest = { candidate }
        elseif distance == nearestDistance then
            nearest[#nearest+1] = candidate
        end
    end

    --Opt-in ("Offer Every Anchor in Range" in the invoke editor): every candidate in range is offered and the table decides which
    --counts as nearest, since measuring around objects and big creatures is easy to dispute.
    if behavior:try_get("movementConstraintPickAnyInRange", false) and #candidates > 1 then
        nearest = candidates
    end

    if #nearest <= 1 then
        return nearest[1]
    end

    local chosen = nil
    local waiting = true
    GameHud.instance.actionBarPanel:FireEventTree("chooseTargetToken", {
        sourceToken = casterToken,
        targets = nearest,
        prompt = behavior:try_get("movementConstraintPrompt", "Choose the movement target"),
        choose = function(targetToken)
            chosen = targetToken
            waiting = false
        end,
        cancel = function()
            waiting = false
        end,
    })

    while waiting do
        coroutine.yield(0.1)
        if casterToken == nil or not casterToken.valid or movedToken == nil or not movedToken.valid then
            waiting = false
        end
    end

    return chosen
end

-- Resolves the rule-facing anchor description once, before the invoked movement
-- is handed to the action bar. The child cast receives only token ids, so the
-- constraint is safe to serialize and cannot leak into later movement.
local function ResolveMovementConstraint(behavior, casterToken, movedToken, parentTargetToken, options)
    local mode = behavior:try_get("movementConstraint", "none")
    if mode == "none" or mode == "" then
        return nil, nil
    end

    local anchorType = behavior:try_get("movementConstraintAnchor", "caster")
    local anchors = {}

    if anchorType == "caster" then
        anchors[1] = casterToken
    elseif anchorType == "attacker" then
        anchors[1] = ResolveMovementConstraintToken(options.symbols.attacker)
    elseif anchorType == "parent_target" then
        anchors[1] = parentTargetToken
    elseif anchorType == "nearest_creature" or anchorType == "nearest_enemy" then
        local candidates = CollectMovementConstraintCandidates(behavior, anchorType, casterToken,
            movedToken, parentTargetToken, options)
        anchors[1] = ChooseNearestMovementConstraintAnchor(behavior, casterToken, movedToken, candidates)
    elseif anchorType == "all_matching" then
        anchors = CollectMovementConstraintCandidates(behavior, anchorType, casterToken,
            movedToken, parentTargetToken, options)
    end

    local anchorids = {}
    local primaryAnchor = nil
    for _,anchor in ipairs(anchors) do
        if anchor ~= nil and anchor.valid then
            primaryAnchor = primaryAnchor or anchor
            anchorids[#anchorids+1] = anchor.id
        end
    end

    if #anchorids == 0 then
        return false, nil
    end

    return {
        mode = mode,
        anchorids = anchorids,
    }, primaryAnchor
end

--Pulls every ActivatedAbility granted by a feature's "activated" modifiers into result,
--stamping each clone with the class metadata that the chooseClassAbility filter reads.
--- @param feature CharacterFeature
--- @param info {classLevel: number, levelsAbove: number, className: string, prerequisitesMet: boolean, known: table<string,boolean>}
--- @param result ActivatedAbility[]
local function CollectFeatureAbilities(feature, info, result)
    for _,modifier in ipairs(feature:try_get("modifiers", {})) do
        if modifier:try_get("behavior") == "activated" then
            local grantedAbility = modifier:try_get("activatedAbility")
            if grantedAbility ~= nil then
                local candidate = grantedAbility:MakeTemporaryClone()

                --_tmp_ fields are skipped by the serializer, so this metadata never
                --reaches the database even though the clone gets cast for real.
                candidate._tmp_classLevel = info.classLevel
                candidate._tmp_levelsAbove = info.levelsAbove
                candidate._tmp_className = info.className
                candidate._tmp_prerequisitesMet = info.prerequisitesMet
                candidate._tmp_abilityKnown = info.known[string.lower(candidate.name)] == true

                result[#result+1] = candidate
            end
        end
    end
end

--Harvests every activated ability offered by the level lists of the caster's classes,
--subclasses and domains. Nothing is filtered here beyond structure -- the GoblinScript
--abilityFilter decides what the player actually sees, reading the stamped metadata via
--Ability.Class Level / Levels Above / Class / Known / Prerequisites Met.
--- @param casterToken nil|CharacterToken
--- @return ActivatedAbility[]
local function GatherClassAbilities(casterToken)
    local result = {}

    local creature = casterToken ~= nil and casterToken.properties or nil
    if creature == nil then
        return result
    end

    --Monsters and other non-character creatures have no class list -- the base
    --creature implementation returns an empty table, so this is safe to call.
    local classEntries = creature:GetClassesAndSubClasses()
    if classEntries == nil or #classEntries == 0 then
        return result
    end

    --Abilities the character already has, keyed by lowercased name. Matching by name
    --rather than guid because a class option and the character's granted copy of it
    --are distinct objects with distinct guids.
    local known = {}
    for _,a in ipairs(creature:GetActivatedAbilities{ characterSheet = true }) do
        if a.name ~= nil then
            known[string.lower(a.name)] = true
        end
    end

    local levelChoices = creature:GetLevelChoices() or {}

    for _,entry in ipairs(classEntries) do
        local classInfo = entry.class
        local currentLevel = entry.level or 0

        --Read the levels table directly rather than via Class:GetLevel, which creates
        --a fresh ClassLevel for any key it doesn't find -- we must not mutate the
        --shared, cached class objects just to look at them.
        for key,levelEntry in pairs(classInfo:try_get("levels", {})) do
            --Level-1 content is NOT under "level-1" -- per Class:FillLevelsUpTo, a
            --character's progression is "primary", then "tutoriallevel-1".."tutoriallevel-4",
            --then "level-1".."level-N". The tutoriallevel-* entries are always included
            --regardless of level; they are how level 1 is split into builder stages, and
            --for most classes they hold ALL the level-1 features (including the 3- and
            --5-cost heroic ability choices, while "level-1" itself is empty). Treat them
            --as level 1. "multiclass" is the secondary-class variant of "primary" and is
            --deliberately skipped.
            local levelNum = tonumber(string.match(key, "^level%-(%d+)$"))
            if levelNum == nil and (key == "primary" or string.match(key, "^tutoriallevel%-%d+$") ~= nil) then
                levelNum = 1
            end

            if levelNum ~= nil and levelEntry ~= nil then
                local info = {
                    classLevel = levelNum,
                    levelsAbove = levelNum - currentLevel,
                    className = classInfo.name or "",
                    prerequisitesMet = true,
                    known = known,
                }

                --Class content marked "applies to companion" belongs to the companion, so the hero is never offered it.
                for _,feature in ipairs(levelEntry:try_get("features", {})) do
                    if Class.IsCompanionFlagged(feature) then
                        --skip it and everything under it
                    elseif feature.typeName == "CharacterFeatureChoice" then
                        for _,option in ipairs(feature:GetOptions(levelChoices)) do
                            if not Class.IsCompanionFlagged(option) then
                                --A feature is only offered if every prerequisite on it is
                                --met. Exposed as a symbol rather than filtered out here so
                                --content can choose to ignore it.
                                local prerequisitesMet = true
                                for _,prerequisite in ipairs(rawget(option, "prerequisites") or {}) do
                                    if not prerequisite:Met(creature) then
                                        prerequisitesMet = false
                                    end
                                end

                                info.prerequisitesMet = prerequisitesMet
                                CollectFeatureAbilities(option, info, result)
                            end
                        end
                    else
                        info.prerequisitesMet = true
                        CollectFeatureAbilities(feature, info, result)
                    end
                end
            end
        end
    end

    return result
end

--Runs the abilityFilter over the harvested candidates and prompts the player to pick
--one. Returns nil if there was nothing to offer or the player canceled -- in both
--cases the caller must abort without charging the ability's cost.
--- @param behavior ActivatedAbilityInvokeAbilityBehavior
--- @param casterToken nil|CharacterToken
--- @param options nil|table
--- @return nil|ActivatedAbility
local function ChooseClassAbility(behavior, casterToken, options)
    local candidates = GatherClassAbilities(casterToken)

    local filter = behavior:try_get("abilityFilter", "")
    if filter ~= "" and casterToken ~= nil and casterToken.properties ~= nil then
        local creature = casterToken.properties
        local filtered = {}
        for _,candidate in ipairs(candidates) do
            local symbols = {
                ability = candidate,
                caster = creature,
            }

            if GoblinScriptTrue(ExecuteGoblinScript(filter, creature:LookupSymbol(symbols), 0, "Choose Class Ability Filter")) then
                filtered[#filtered+1] = candidate
            end
        end
        candidates = filtered
    end

    --Two candidates can be the same ability reached by two routes (e.g. a subclass
    --that re-lists a class option). Collapse by name so the list reads cleanly.
    local seen = {}
    local unique = {}
    for _,candidate in ipairs(candidates) do
        local key = string.lower(candidate.name or "")
        if not seen[key] then
            seen[key] = true
            unique[#unique+1] = candidate
        end
    end

    table.sort(unique, function(a,b)
        return string.lower(a.name or "") < string.lower(b.name or "")
    end)

    return ActivatedAbility.ShowAbilityChoiceDialog(unique, {
        title = behavior:try_get("chooseAbilityTitle", "Choose an Ability"),
        buttonText = "Use",
        emptyText = behavior:try_get("chooseAbilityEmptyText", "You have no abilities available to choose from right now."),

        --Right-hand column: where the ability came from and what it costs, so the
        --player can choose without opening every tooltip.
        detailText = function(ability)
            local parts = {}

            local className = ability:try_get("_tmp_className", "")
            local classLevel = ability:try_get("_tmp_classLevel", 0)
            if className ~= "" then
                parts[#parts+1] = string.format("%s %d", className, classLevel)
            end

            local resourceid = ability:try_get("resourceCost", "none")
            if resourceid ~= "none" then
                local resourceInfo = (dmhub.GetTable("characterResources") or {})[resourceid]
                local quantity = tonumber(ability:try_get("resourceNumber", ""))
                if resourceInfo ~= nil and quantity ~= nil and quantity > 0 then
                    parts[#parts+1] = string.format("%d %s", quantity, resourceInfo.name)
                end
            end

            return table.concat(parts, "  -  ")
        end,
    }, casterToken)
end


--- An invoke handing a squad-coordinated ability to several minions of one
--- squad would run a separate coordinated cast, and a separate targeting
--- prompt, for each. Keep the first of each squad and fold the rest into it.
--- @param targets table[] the invoke's targets
--- @return table[] one entry per squad, plus every non-minion target
--- @return table<string, table<string,boolean>> lead charid -> charids folded in
local function CollapseTargetsBySquad(targets)
    local result = {}
    local participantsByLead = {}
    local leadForSquad = {}

    for _,target in ipairs(targets or {}) do
        local token = target.token
        local squad = nil
        if token ~= nil and token.valid and token.properties ~= nil then
            squad = token.properties:try_get("_tmp_minionSquad")
        end

        if squad == nil then
            result[#result+1] = target
        else
            --Squad members share one _tmp_minionSquad table, so its identity
            --is the squad key.
            local lead = leadForSquad[squad]
            if lead == nil then
                lead = token
                leadForSquad[squad] = token
                participantsByLead[token.charid] = {}
                result[#result+1] = target
            end
            participantsByLead[lead.charid][token.charid] = true
        end
    end

    return result, participantsByLead
end

--- An earlier behavior (e.g. Explosive Parade's "Squad Override" effect) tags
--- minions with the "Override Squad" attribute so they act as one squad here,
--- whatever squads they really belong to.
--- @param targets table[] this invoke's targets; the first tagged one leads
--- @param options table the parent cast's options; options.targets is its full target list
--- @return CharacterToken|nil lead the minion that casts for the temporary squad
--- @return CharacterToken[]|nil members every tagged minion, lead included
local function FindOverrideSquad(targets, options)
    local function hasTag(tok)
        if tok == nil or not tok.valid or tok.properties == nil or not tok.properties.minion or tok.properties:IsDead() then
            return false
        end
        --The tag was granted earlier in this same cast, after the cached value was read.
        tok.properties._tmp_calculatedAttributes = nil
        return tok.properties:CalculateNamedCustomAttribute("Override Squad") > 0
    end

    local lead = nil
    for _,target in ipairs(targets or {}) do
        if hasTag(target.token) then
            lead = target.token
            break
        end
    end
    if lead == nil then
        return nil, nil
    end

    --Search this ability's own targets rather than the whole map, so two summoners
    --casting at the same time never get merged into one squad.
    local members = {}
    local seen = {}
    for _,list in ipairs({targets or {}, options.targets or {}}) do
        for _,target in ipairs(list) do
            local tok = target.token
            if tok ~= nil and not seen[tok.charid] and hasTag(tok) then
                seen[tok.charid] = true
                members[#members+1] = tok
            end
        end
    end

    return lead, members
end

--- Moves the minions into one freshly named squad and returns a function that puts
--- each back in its original squad. minionSquad is written for real (not a _tmp_
--- field) because RefreshSquadInfo rebuilds _tmp_minionSquad from it on every update.
--- @param members CharacterToken[]
--- @return function restore
local function FormTemporarySquad(members)
    local tempName = "OverrideSquad:" .. dmhub.GenerateGuid()
    local saved = {}
    for _,tok in ipairs(members) do
        if tok.valid and tok.properties ~= nil then
            saved[#saved+1] = { tok = tok, value = tok.properties:try_get("minionSquad") }
            tok:ModifyProperties{
                description = "Override Squad",
                undoable = false,
                combine = true,
                execute = function()
                    tok.properties.minionSquad = tempName
                end,
            }
        end
    end

    --Rebind the cached squad now; otherwise targeting still sees the old squads until the next render.
    for _,entry in ipairs(saved) do
        if entry.tok.valid and entry.tok.properties ~= nil then
            entry.tok.properties:RefreshSquadInfo(entry.tok)
        end
    end

    return function()
        for _,entry in ipairs(saved) do
            local tok = entry.tok
            if tok.valid and tok.properties ~= nil then
                tok:ModifyProperties{
                    description = "Restore Squad",
                    undoable = false,
                    combine = true,
                    execute = function()
                        tok.properties.minionSquad = entry.value
                    end,
                }
            end
        end
        for _,entry in ipairs(saved) do
            if entry.tok.valid and entry.tok.properties ~= nil then
                entry.tok.properties:RefreshSquadInfo(entry.tok)
            end
        end
    end
end

--True when this invoke only prompts a player's own hero for its own ability, so a cancelled
--prompt means the player backed out of the whole ability. Monsters, Monster AI and invokes
--handed to other creatures keep committing up front.
--- @param behavior ActivatedAbilityInvokeAbilityBehavior
--- @param casterToken CharacterToken
--- @param targets nil|table
--- @return boolean
local function CanDeferCommitUntilInvokedCast(behavior, casterToken, targets)
    if behavior.targeting ~= "prompt" and behavior.targeting ~= "prompt_inherit" then
        return false
    end
    if casterToken == nil or not casterToken.valid or not casterToken.playerControlled then
        return false
    end
    if creature.IsTokenAIControlled(casterToken.charid) then
        return false
    end
    if targets == nil or #targets == 0 then
        return false
    end
    for _,target in ipairs(targets) do
        if target.token == nil or target.token.charid ~= casterToken.charid then
            return false
        end
    end
    return true
end

--True when every other behavior of the ability only runs for strain (Flashback's
--"Strained:" damage and slow), so this invoke is the whole ability.
--- @param behavior ActivatedAbilityInvokeAbilityBehavior
--- @param ability ActivatedAbility
--- @return boolean
local function InvokeIsWholeAbility(behavior, ability)
    for _,other in ipairs(ability.behaviors) do
        if not rawequal(other, behavior) and other:try_get("strainSelection", "") == "" then
            return false
        end
    end
    return true
end

--The cast's record of the parent's power roll that an invoked roll writes over: who
--rolled, the dice, total, edges and banes, and the tiers. The per-target records are
--listed on ActivatedAbilityCast (see TargetRollFields below).
local g_rollFields = {
    "tier", "rollTier", "total", "naturalRoll", "lowRoll", "highRoll", "boonsApplied", "banesApplied",
    "hiddenRoll", "diceTier", "overrideBy", "casterid",
}

--Every per-target roll record, each a table keyed by charid. Built when called: the
--lists are defined by Draw Steel Core Rules, which loads after this file.
--- @return string[]
local function TargetRollFields()
    local fields = {"tokenToTier"}
    for _, list in ipairs({ActivatedAbilityCast.targetRollRecordFields, ActivatedAbilityCast.targetDialogSurgeFields}) do
        for _, field in ipairs(list or {}) do
            fields[#fields + 1] = field
        end
    end
    return fields
end

--- Runs the invoke, then puts back the invoking cast's power roll. An invoked ability
--- shares its parent's cast, so its own roll (an ally's granted strike) would otherwise
--- replace the parent's for the parent's later behaviors and for History. When the parent
--- has not rolled yet (cast.tier is 0), the invoked roll is the parent's and stands.
function ActivatedAbilityInvokeAbilityBehavior:Cast(ability, casterToken, targets, options)
    local cast = options ~= nil and options.symbols ~= nil and options.symbols.cast or nil
    --A cast relayed from another client can arrive as a plain table with no methods.
    if cast == nil or cast.try_get == nil or cast.tier == 0 then
        self:CastInvoke(ability, casterToken, targets, options)
        return
    end

    local saved = {}
    for _, field in ipairs(g_rollFields) do
        saved[field] = cast:try_get(field)
    end
    local targetFields = TargetRollFields()
    for _, field in ipairs(targetFields) do
        local byTarget = cast:try_get(field)
        --a copy: the invoked roll adds its own targets to these tables.
        saved[field] = byTarget ~= nil and table.shallow_copy(byTarget) or nil
    end

    self:CastInvoke(ability, casterToken, targets, options)

    for _, field in ipairs(g_rollFields) do
        cast[field] = saved[field]
    end
    for _, field in ipairs(targetFields) do
        cast[field] = saved[field]
    end
end

--The invoke itself; see Cast above for the tier it keeps.
function ActivatedAbilityInvokeAbilityBehavior:CastInvoke(ability, casterToken, targets, options)

    --Resolve a "choose an ability off your class list" pick up front, before any
    --targeting and before CommitToPaying: backing out of the picker must not spend
    --the invoking ability's cost or burn its usage-limit charge. Hoisted out of the
    --per-target loop below so the dialog is shown once, not once per target.
    local chosenClassAbility = nil
    if self.abilityType == "chooseClassAbility" then
        chosenClassAbility = ChooseClassAbility(self, casterToken, options)
        if chosenClassAbility == nil then
            return
        end
    end

    --A module's target type supplies its ability once, up front, like the pick above.
    local registeredAbility = nil
    local registeredType = g_extraTargetTypes[self.abilityType]
    if registeredType ~= nil then
        --A module's error is logged and the invoke does nothing; nothing has been paid yet.
        local ok, resolved = pcall(registeredType.resolve, self, casterToken)
        if not ok then
            dmhub.Error(string.format("Invoke Ability type %s failed: %s", self.abilityType, tostring(resolved)))
            return
        end
        registeredAbility = resolved
        if registeredAbility == nil then
            return
        end
    end

    local promptWhenResolving = self:try_get("promptWhenResolving", false)
    local rangeOrigin = self:try_get("rangeOrigin", "")

    local targetChoices = {}
    --What was already happening before this started, so we can tell which triggers it set off.
    local castsBeforeInvoke = nil
    if promptWhenResolving then
        for _,target in ipairs(targets or {}) do
            local targetToken = target.token
            targetChoices[#targetChoices+1] = targetToken
        end
        castsBeforeInvoke = ActivatedAbility.GetActiveCastSnapshot()
    end

    repeat

        --Each pass of this loop resolves the invoke for ONE chosen target when
        --Choose Invocation Order is on. Mark the start of a fresh movement
        --scope on the shared cast so Cast.SpacesMovedThisInvocation reports
        --only this target's movement (e.g. Pack Formation: each wolf's second
        --shift is limited to the remainder of THAT wolf's speed, not starved
        --by the wolves that moved before it). Gated on promptWhenResolving:
        --nested invoke behaviors (the legs of a multi-behavior chain) run this
        --same Cast function and must NOT reset the scope, or a later leg's
        --parameter formulas would always see 0.
        if promptWhenResolving and options.symbols ~= nil and options.symbols.cast ~= nil then
            options.symbols.cast:BeginInvocationMovementScope()
        end

        if promptWhenResolving and #targetChoices > 0 then

            --Finish any triggers the last target set off before asking for the next one.
            --Pulling a creature into a hazard used to cancel both the hazard's teleport
            --and the pull on the next target (7A3ZZEPE).
            coroutine.yield()
            coroutine.yield()
            while (gamehud.rollDialog.valid and gamehud.rollDialog.data.IsShown())
                or (gamehud.actionBarPanel.valid and gamehud.actionBarPanel.data.IsCastingSpell())
                or ActivatedAbility.HasCoroutinesNotInSnapshot(castsBeforeInvoke) do
                coroutine.yield(0.1)
                if casterToken == nil or not casterToken.valid or casterToken.properties == nil then
                    break
                end
            end

            print("INVOKE:: ChooseTarget:: prompting...")
            targets = nil

            --The chooser's caption. An explicit Prompt When Resolving text wins;
            --otherwise borrow the invoke's own prompt text (what the chosen
            --target will be offered, e.g. "Move Speed or Make Free Strike") so
            --the Director sees what they are picking a target FOR rather than a
            --bare "Choose Target".
            local chooserPrompt = self:try_get("promptWhenResolvingText", "")
            if chooserPrompt == "" then
                local promptText = self:try_get("promptText", "")
                if promptText ~= "" then
                    chooserPrompt = "Choose the next target: " .. StringInterpolateGoblinScript(promptText, casterToken.properties:LookupSymbol{})
                else
                    chooserPrompt = "Choose Target"
                end
            end

            GameHud.instance.actionBarPanel:FireEventTree("chooseTargetToken", {
                sourceToken = casterToken,
                targets = table.shallow_copy(targetChoices),
                prompt = chooserPrompt,
                choose = function(targetToken)
                    print("ChooseTarget:: chosen")
                    targets = {
                        {
                            token = targetToken,
                        }
                    }

                    for i=1,#targetChoices do
                        if targetChoices[i].charid == targetToken.charid then
                            table.remove(targetChoices, i)
                            break
                        end
                    end
                end,
                cancel = function()
                    targets = {}
                    targetChoices = {}
                end,
            })

            while targets == nil do
                coroutine.yield(0.1)
                --If the caster died while we waited, the prompt is gone and
                --no answer will ever come. Treat it as cancelled so the
                --ability can finish instead of hanging.
                if casterToken == nil or not casterToken.valid or casterToken.properties == nil then
                    targets = {}
                    targetChoices = {}
                end
            end
        end


        --One invoke per squad rather than one per minion, and each lead carries
        --the members that were picked so the coordinated cast only involves them.
        local squadParticipantsByLead = nil
        local overrideSquadMembers = nil
        if self:try_get("useSquadCoordination", false) then
            --Tagged minions may come from different real squads. Treat them as one, so a
            --single lead attacks for all of them instead of one attack per real squad.
            local overrideLead
            overrideLead, overrideSquadMembers = FindOverrideSquad(targets, options)
            if overrideLead ~= nil then
                targets = { { token = overrideLead } }
            else
                targets, squadParticipantsByLead = CollapseTargetsBySquad(targets)
                --Applying to the caster picks no minions, so don't narrow the squad to
                --the caster alone: the whole squad joins in, as with a normal squad
                --cast (e.g. Charge's follow-up attack must let every runner strike).
                if self.applyto == "caster" then
                    squadParticipantsByLead = nil
                end
            end
        end

        print("INVOKE:: Casting on", #targets, ability.name, "coroutine:", coroutine.running())
        --A player backing out of their own invoke prompt (Escape or Skip) has not used the
        --ability, so the commit waits until the invoked ability starts casting (72PBXRQV).
        --Everything else still commits here, before any prompt.
        local deferCommit = (not options.pay) and CanDeferCommitUntilInvokedCast(self, casterToken, targets)
        if not deferCommit then
            ability:CommitToPaying(casterToken, options)
        end
        for i,target in ipairs(targets) do
            if target.token ~= nil then
                print("INVOKE:: CASTING ON TARGET", i, "/", #targets)
                local promptOffered = false

                local rangeOriginTokenId = nil
                if rangeOrigin == "parent_primary_target" then
                    rangeOriginTokenId = GetParentPrimaryTargetTokenId(options)
                elseif rangeOrigin == "parent_current_target" then
                    rangeOriginTokenId = GetParentCurrentTargetTokenId(options, target.token)
                elseif rangeOrigin == "caster" and casterToken ~= nil and casterToken.valid then
                    rangeOriginTokenId = casterToken.charid
                end

                --ParentTarget follows this invocation's squad pairing without changing
                --where the child measures its range. Non-squad invokes use the parent's
                --primary target through GetParentCurrentTargetToken's fallback.
                local parentTargetToken = GetParentCurrentTargetToken(options, target.token)

                if self:try_get("rememberMovementConstraintTarget", false) then
                    options.symbols.movementconstrainttargetid = nil
                    options.symbols.movementtargetvalid = false
                end
                local movementConstraint, movementConstraintTarget = ResolveMovementConstraint(self,
                    casterToken, target.token, parentTargetToken, options)
                local skipInvoke = movementConstraint == false

                if movementConstraintTarget ~= nil and self:try_get("rememberMovementConstraintTarget", false) then
                    options.symbols.movementconstrainttargetid = movementConstraintTarget.id
                    options.symbols.movementtargetvalid = true
                end

                --In a squad coordinated strike, the invoked effect (e.g. a forced-
                --movement push/pull, or an inflicted condition) should be SOURCED
                --from the main minion for THIS creature -- the first minion to
                --attack it -- not from the cast's caster (the squad lead). This
                --mirrors the per-creature attribution applied to power-roll tier
                --commands in MCDMAbilityRollBehavior. Without targetPairs (non-squad
                --invokes) this is just the caster, so behavior is unchanged.
                local invokeSource = casterToken
                if options.symbols ~= nil and options.symbols.cast ~= nil then
                    invokeSource = options.symbols.cast:MainAttackerForTarget(options.symbols, target.token, casterToken)
                end

                --be careful not to put anything in here we don't want to transmit to the database.
                local symbols = { spellname = options.symbols.spellname or ability.name, charges = options.symbols.charges, cast = options.symbols.cast, forcedMovementOrigin = options.symbols.forcedMovementOrigin, forcedMovementOriginTokenId = options.symbols.forcedMovementOriginTokenId, movementtargetvalid = options.symbols.movementtargetvalid }

                --The Monster AI activity this cast is reacting to (a hero trigger
                --provoked by a monster's move or strike). Carried into the invoked
                --ability so a custom trigger it fires still holds the AI open --
                --see ActivatedAbilityCustomTriggerBehavior:Cast. A plain string,
                --so safe for the remote invocation record.
                local aiActivityId = options.symbols.aiActivityId
                if type(aiActivityId) == "string" and aiActivityId ~= "" then
                    symbols.aiActivityId = aiActivityId
                end

                --The squares of this ability's area, for a relocate to the nearest
                --space outside it (Geyser). Plain strings, so safe for the remote record.
                symbols.parentAreaSquares = ActivatedAbilityRelocateCreatureBehavior.AreaSquareKeys(options.targetArea)

                if parentTargetToken ~= nil then
                    symbols.parenttarget = GenerateSymbols(parentTargetToken.properties)
                end

                if movementConstraint ~= nil and movementConstraint ~= false then
                    symbols.movementconstraint = movementConstraint
                end

                local rememberedMovementTargetId = options.symbols.movementconstrainttargetid
                local rememberedMovementTarget = nil
                if movementConstraintTarget ~= nil then
                    rememberedMovementTarget = movementConstraintTarget
                elseif rememberedMovementTargetId ~= nil then
                    rememberedMovementTarget = dmhub.GetTokenById(rememberedMovementTargetId)
                end
                if rememberedMovementTarget ~= nil and rememberedMovementTarget.valid
                        and rememberedMovementTarget.properties ~= nil then
                    symbols.movementtarget = GenerateSymbols(rememberedMovementTarget.properties)
                end

                if movementConstraintTarget ~= nil
                        and self:try_get("movementConstraintAsForcedMovementOrigin", false) then
                    symbols.forcedMovementOrigin = nil
                    symbols.forcedMovementOriginTokenId = movementConstraintTarget.id
                end

                --Opt-in only: 'attacker' (and other trigger-only symbols) do not
                --normally cross the invoke boundary, since most invokes have no
                --use for them and they aren't safe to forward unconditionally
                --(e.g. an unrelated "you may shift" reaction on an attacker-based
                --trigger should not have its destination silently restricted).
                --When compelTowardAttacker is set, forward the attacker and set
                --compeltoward so the invoked ability's own empty-space filtering
                --(see ActivatedAbility:TargetLocPassesFilterPredicate) keeps only
                --destinations that move the caster closer to the attacker.
                if self:try_get("compelTowardAttacker", false) and options.symbols.attacker ~= nil then
                    symbols.attacker = options.symbols.attacker
                    symbols.compeltoward = options.symbols.attacker
                end

                --chooseClassAbility is excluded alongside custom: both resolve to an
                --ability object that only exists on this client, so there is nothing
                --the remote controller could look up from a serialized invocation.
                --An Override Squad cast is never sent to a remote controller: the temporary
                --squad is only set up around the local cast further down.
                if skipInvoke then
                    print("INVOKE:: No valid movement constraint anchor; skipping", ability.name)
                elseif self:try_get("promptCard", false) and self.abilityType == "standard" and target.token ~= nil and target.token.valid then
                    --Posts a red "!" card on the target so its controller chooses when to resolve the
                    --standard ability on themselves (e.g. Swooping Torment: take damage or fall prone).
                    local casterSymbols = casterToken.properties:LookupSymbol{}
                    AbilityInvocation.PromptStandardAbility{
                        token = target.token,
                        invoker = casterToken,
                        standardAbility = self.standardAbility,
                        params = self:try_get("standardAbilityParams"),
                        targeting = "self",
                        hostile = true,
                        prompt = self:try_get("promptCardTitle", ability.name),
                        rules = StringInterpolateGoblinScript(self.promptText, casterSymbols),
                        activateText = tr("Choose"),
                        castPrompt = StringInterpolateGoblinScript(self:try_get("castPromptText", self.promptText), casterSymbols),
                    }
                elseif self.runOnController and TokenPromptControllerId(target.token) ~= nil and not self:CastsAsCustom() and self.abilityType ~= "chooseClassAbility" and overrideSquadMembers == nil then

                    --Clean out the ability so we don't copy too much, and make the
                    --cast serialization-safe: it holds live objects (targets[].token
                    --CharacterToken userdata; the ability's function fields) which
                    --DeepCopy cannot copy ("Unknown type deep copied" errors) and
                    --which corrupt the target token's properties when the
                    --remoteInvokes write fails to serialize them. SerializeEventValue
                    --converts tokens to string refs, which PumpRemoteInvokes resolves
                    --back to live objects on the controller's machine.
                    local cast = SerializeEventValue(options.symbols.cast)
                    cast.ability = nil
                    symbols.cast = cast
                    if parentTargetToken ~= nil then
                        symbols.parenttarget = SerializeEventValue(parentTargetToken.properties)
                    end
                    if rememberedMovementTarget ~= nil and rememberedMovementTarget.valid
                            and rememberedMovementTarget.properties ~= nil then
                        symbols.movementtarget = SerializeEventValue(rememberedMovementTarget.properties)
                    end

                    local subjectid
                    if options.symbols.subject ~= nil then
                        local s = options.symbols.subject
                        if type(s) == "function" then
                            s = s("self")
                        end

                        subjectid = dmhub.LookupTokenId(s)
                    end


                    --dispatch this to run on the controller.
                    local invocation = AbilityInvocation.new{
                        timestamp = ServerTimestamp(),
                        userid = TokenPromptControllerId(target.token),
                        abilityType = self.abilityType,
                        namedAbility = self.namedAbility,
                        standardAbility = self.standardAbility,
                        standardAbilityParams = self:try_get("standardAbilityParams"),
                        targeting = self.targeting,
                        --Formula targeting needs the formula on the other machine too
                        --(Grabbed's Escape Grab free strike: "Target = Invoker", N5).
                        targetingFormula = self:try_get("targetingFormula", ""),
                        invokerid = invokeSource.id,
                        casterid = cond(self.invokeOnCaster, casterToken.id, target.token.charid),
                        targetid = target.token.charid,
                        subjectid = subjectid,
                        symbols = symbols,
                        abilityAttr = {
                            promptOverride = cond(self.promptText ~= "", StringInterpolateGoblinScript(self.promptText, casterToken.properties:LookupSymbol{})),
                            disableSquadCoordination = cond(not self:try_get("useSquadCoordination", false), true),
                            hideSightlines = cond(self:try_get("hideSightlines", false), true),
                        }
                    }

                    if rangeOriginTokenId ~= nil then
                        invocation.abilityAttr.rangeOriginTokenId = rangeOriginTokenId
                    end
                    --Send the override along, since the ability itself is rebuilt on the other machine.
                    invocation.targetingOverride = self:GetTargetingOverride()
                    if self:try_get("movementConstraintStraightLine", false) then
                        invocation.abilityAttr.targeting = "straightpath"
                    end

                    --A cast held open for the Monster AI (e.g. In All This Confusion's
                    --trigger) completes its own AI marker when it finishes -- before the
                    --player has even seen this prompt. Give the prompt a marker of its
                    --own, made now so the AI never sees a gap; AbilityInvocation:Invoke
                    --completes it on the player's machine.
                    --The AI's own casts carry no aiActivityId (only hero reactions to them
                    --do), so use the action it is running now, and pass it on in the symbols
                    --as above so whatever the player's cast sets off holds the AI too.
                    local heldActivityId = symbols.aiActivityId or creature.GetAIActivityInProgress()
                    if heldActivityId ~= nil and target.token.playerControlled then
                        local aiReactionId = dmhub.GenerateGuid()
                        symbols.aiActivityId = heldActivityId
                        invocation.aiActivityId = heldActivityId
                        invocation.aiReactionId = aiReactionId
                        target.token.properties:BeginPendingAIActivityReaction(heldActivityId, aiReactionId,
                            ability.name, "resolving")
                    end

                    --Held back until the casts currently resolving on this
                    --client complete. This invoke may come from a triggered
                    --reaction activated during the triggering ability's roll
                    --(e.g. In All This Confusion's teleport), and delivering it
                    --mid-cast prompts the remote player to move a token the
                    --local player is still resolving a forced move against.
                    --The timestamp is refreshed at delivery so the deferral
                    --doesn't consume the 30-second staleness window checked by
                    --PumpRemoteInvokes.
                    ActivatedAbility.RunWhenCastsComplete(function()
                        if target.token == nil or not target.token.valid then
                            return
                        end
                        invocation.timestamp = ServerTimestamp()
                        target.token:ModifyProperties{
                            description = "Invoke Ability",
                            undoable = false,
                            execute = function()
                                local invokes = target.token.properties:get_or_add("remoteInvokes", {})
                                invokes[#invokes+1] = DeepCopy(invocation)
                            end,
                        }
                    end)

                else

                    if options.symbols.subject ~= nil then
                        symbols.subject = options.symbols.subject
                    end

                    local abilityTemplate = nil
                    if self.abilityType == "named" then
                        local abilities = target.token.properties:GetActivatedAbilities{allLoadouts = true, bindCaster = true}
                        for _,ability in ipairs(abilities) do
                            if string.lower(ability.name) == string.lower(self.namedAbility) then
                                abilityTemplate = ability
                                break
                            end
                        end
                    elseif self.abilityType == "custom" then
                        abilityTemplate = self.customAbility
                    elseif registeredAbility ~= nil then
                        --Copied per target: resolve may hand back a shared or cached ability, and
                        --one target's modifiers must not change it for the next. Marked as a
                        --temporary clone so MakeTemporaryClone below uses this copy instead of copying again.
                        abilityTemplate = DeepCopy(registeredAbility)
                        abilityTemplate._tmp_temporaryClone = true
                    elseif self.abilityType == "standard" then
                        local t = dmhub.GetTable("standardAbilities") or {}
                        abilityTemplate = t[self.standardAbility]
                    elseif self.abilityType == "chooseClassAbility" then
                        --Already chosen at the top of Cast; a nil here means the player
                        --canceled, which returned before we got this far.
                        --
                        --Copied per target: the choice is already a temporary clone, and
                        --MakeTemporaryClone below hands back the same object for one of
                        --those, so without this a second target would re-run the modifier
                        --pipeline over the first target's mutations.
                        abilityTemplate = DeepCopy(chosenClassAbility)
                    end

                    if abilityTemplate ~= nil then
                        local abilityClone = abilityTemplate:MakeTemporaryClone()

                        --A custom ability is written into the ability that invokes it: a step of
                        --that ability, not an ability of its own. Records of play (History) file it,
                        --whatever card it shows, under the invoker's name.
                        if self.abilityType == "custom" then
                            --a step inside a step belongs to the outermost ability.
                            abilityClone._tmp_partOfAbility = ability:try_get("_tmp_partOfAbility") or ability.name
                        elseif self.abilityType == "named" or self.abilityType == "chooseClassAbility" then
                            --one of the creature's own abilities, used as part of the invoker.
                            abilityClone._tmp_usedAsAbility = true
                        end

                        --The invoked ability is cast through the normal path, which pays
                        --its own action cost as well as the invoking ability's. When the
                        --invoker already charges the action for the whole package, that
                        --double-charge makes the invoked ability unaffordable, so clear it.
                        --Safe to do on the clone: it always belongs to this target alone
                        --(the types that pick their ability up front copy it per target).
                        --The invoker's action type is kept so rules keyed on it still see the
                        --real action: Critical Hit needs Ability.Action on the roll this clone makes.
                        if self:try_get("suppressInvokedActionCost", false) then
                            abilityClone.invokerActionResourceId = ability:try_get("invokerActionResourceId") or ability:ActionResource()
                            abilityClone.actionResourceId = "none"
                        end

                        --A borrowed class ability must pay its own Heroic Resource -- that
                        --is the whole point of "provided you can spend any required Heroic
                        --Resource". ExecuteInvoke's direct-cast path never sets options.pay,
                        --and heroic abilities mostly report RequiresPromptWhenCast() == false
                        --so they take exactly that path, which would silently skip payment.
                        --Implicit for this mode rather than a flag, so existing invoke
                        --content (overwhelmingly free custom abilities) is untouched.
                        if self.abilityType == "chooseClassAbility" then
                            abilityClone._tmp_payInvokedCost = true
                        end

                        if self.abilityType == "standard" or self:CastsAsCustom() then

                            local allParameters = {}
                            AbilityUtils.ExtractAbilityParameters(abilityClone, allParameters)

                            local parameterSymbols = table.union(options.symbols, {
                                target = GenerateSymbols(target.token.properties),
                                invoker = GenerateSymbols(casterToken.properties),
                                parenttarget = symbols.parenttarget,
                            })
                            --A registered type sets no parameters (the editor hides them), so values
                            --left from an earlier Custom or Standard setup must not reach its ability.
                            local setParameters = {}
                            if registeredAbility == nil then
                                setParameters = self:try_get("standardAbilityParams", {})
                            end
                            for paramName,paramValue in pairs(setParameters) do
                                allParameters[paramName] = nil
                                local str = AbilityUtils.SubstituteAbilityParameters(paramValue, casterToken.properties:LookupSymbol(parameterSymbols))
                                AbilityUtils.DeepReplaceAbility(abilityClone, "<<"..paramName..">>", str)
                            end
                            for k,_ in pairs(allParameters) do
                                --clear out any parameters we didn't explicitly set.
                                AbilityUtils.SetDefaultParameters(abilityClone, k)
                            end
                        end

                        abilityClone.invoker = ability:try_get("invoker") or casterToken.properties

                        if not self:try_get("useSquadCoordination", false) then
                            abilityClone.disableSquadCoordination = true
                        end

                        if self.inheritRange then
                            abilityClone.range = ability.range
                            abilityClone.rangeUsesInvoker = true
                        end

                        if self:try_get("movementConstraintStraightLine", false) then
                            abilityClone.targeting = "straightpath"
                        end

                        if self:try_get("inheritKeywords", false) then
                            abilityClone.keywords = ability.keywords
                        end

                        --For custom abilities the invoker (the creature actually casting the
                        --invoked ability) doesn't get its modifier pipeline run automatically --
                        --normal abilities go through GetActivatedAbilities which applies modifiers,
                        --but custom invokes use the static template directly. Bifurcate dual-
                        --keyword strikes first so per-variant modifiers land on the right variant,
                        --then run the invoker's modifier pipeline, then call PostProcessInvoked-
                        --Ability for any per-creature-type adjustments that live outside the
                        --modifier system (e.g. AnimalCompanion's melee damage bonus).
                        --chooseClassAbility candidates are harvested raw out of the class
                        --level lists rather than through GetActivatedAbilities, so unlike
                        --"named" they have not been through the modifier pipeline yet. Run
                        --them through it here so a borrowed class ability picks up the
                        --character's kit, feats and other bonuses exactly as it would if
                        --they had actually learned it.
                        if (self:CastsAsCustom() or self.abilityType == "chooseClassAbility") and target.token ~= nil and target.token.properties ~= nil then
                            local invokerCreature = target.token.properties
                            --A kit's signature ability already has its kit's bonus in its numbers. Mark the strike it
                            --nests the same way, so the kit modifier below skips it, unless another creature makes the strike.
                            if ability:try_get("_tmp_fromKit") and target.token.charid == casterToken.charid then
                                abilityClone._tmp_fromKit = true
                            end
                            abilityClone = abilityClone:BifurcateIntoMeleeAndRanged(invokerCreature)
                            for _, mod in ipairs(invokerCreature:GetActiveModifiers()) do
                                if abilityClone == nil then break end
                                abilityClone = mod.mod:ModifyAbility(mod, invokerCreature, abilityClone)
                                if abilityClone ~= nil then
                                    local variations = abilityClone:GetVariations()
                                    if variations ~= nil then
                                        for vi = 1, #variations do
                                            mod.mod:ModifyAbility(mod, invokerCreature, variations[vi])
                                        end
                                    end
                                end
                            end
                            if abilityClone ~= nil and invokerCreature.PostProcessInvokedAbility ~= nil then
                                abilityClone = invokerCreature:PostProcessInvokedAbility(abilityClone) or abilityClone
                            end
                        end

                        --A modifier on the invoker (e.g. Suppress Abilities) removed the
                        --invoked ability, so there is nothing to cast for this target.
                        if abilityClone == nil then
                            goto skip_invoked_ability
                        end

                        --When this ability makes the target move itself and it can't be repositioned, skip
                        --it, so nobody is asked to pick a square it will never reach.
                        if (not self.invokeOnCaster) and target.token ~= nil
                            and abilityClone:GetMovementType(target.token, symbols) ~= nil
                            and creature.RefuseReposition(target.token) then
                            goto skip_invoked_ability
                        end

                        --When inheritRoll is set, force the invoked ability's power roll(s)
                        --to reuse the parent cast's raw d10 result instead of rolling fresh.
                        --PowerRollBehavior reads this off symbols.forcedroll and substitutes
                        --the dice portion of the formula with the natural value. The child's
                        --own characteristic bonus and any edges/banes/triggers in the dialog
                        --still stack on top.
                        if self:try_get("inheritRoll", false) and options.symbols.cast ~= nil then
                            local parentNatural = options.symbols.cast:try_get("naturalRoll")
                            if parentNatural ~= nil then
                                symbols.forcedroll = parentNatural
                            end
                        end

                        if self.promptText ~= "" then
                            abilityClone.promptOverride = StringInterpolateGoblinScript(self.promptText, casterToken.properties:LookupSymbol{})
                        end

                        --runOnController hands the choice to the target's player. We get here when
                        --that player is on this machine, so name the hero as the one who picks;
                        --otherwise an AI-run invoker (a snare trap) would answer the hero's shift.
                        if self.runOnController and target.token.playerControlled
                                and abilityClone:try_get("promptDeciderId") == nil then
                            abilityClone.promptDeciderId = target.token.charid
                        end

                        if self:try_get("hideSightlines", false) then
                            abilityClone.hideSightlines = true
                        end

                        --Change who the invoked ability can target, if the invoke asks for it.
                        local targetingOverride = self:GetTargetingOverride()
                        if targetingOverride ~= nil and abilityClone ~= nil then
                            abilityClone:OverrideTargeting(targetingOverride)
                        end

                        --Set on the clone because ExecuteInvoke only receives the ability, not this behavior.
                        if self:try_get("autoSelectInheritedTargets", false) then
                            abilityClone._tmp_autoSelectInheritedTargets = true
                        end

                        -- Apply forced movement bonuses if this is a forced movement ability
                        local forcedMovementType = abilityClone:try_get("forcedMovement")
                        if forcedMovementType ~= nil then
                            local baseMoveType = string.gsub(forcedMovementType, "^vertical_", "")
                            local baseRange = abilityClone:GetRange(casterToken.properties) / dmhub.unitsPerSquare

                            local adjustments = {}
                            local sizeDifferenceBonus = 0
                            local parentKeywords = ability.keywords or {}
                            if parentKeywords["Weapon"] and parentKeywords["Melee"] then
                                local isKnockback = ability:IsKnockbackManeuver()
                                local casterSize = casterToken.properties:CreatureSizeWhenForceMoving(isKnockback)
                                local targetSize = target.token.properties:CreatureSizeWhenBeingForceMoved(isKnockback)
                                if casterSize > targetSize then
                                    sizeDifferenceBonus = 1
                                    adjustments[#adjustments+1] = "Big Versus Little: +1"
                                end
                            end

                            --An ally chooses not to resist, so its stability is ignored.
                            local stability = target.token.properties:Stability()
                            local stabilityIgnored = false
                            if stability ~= 0 and (casterToken:IsFriend(target.token) or casterToken.properties:CalculateNamedCustomAttribute("Ignore Stability") > 0) then
                                stability = 0
                                stabilityIgnored = true
                                adjustments[#adjustments+1] = "Ignoring Stability"
                            end

                            local forcedMovementIncrease = target.token.properties:CalculateNamedCustomAttribute("Forced Movement Increase")
                            if forcedMovementIncrease > 0 then
                                adjustments[#adjustments+1] = string.format("Forced Movement Increase: +%d", forcedMovementIncrease)
                            end

                            local forcedMovementBonus = casterToken.properties:ForcedMovementBonus(baseMoveType)
                            if forcedMovementBonus > 0 then
                                local describe = casterToken.properties:DescribeForcedMovementBonus(baseMoveType)
                                local textItems = {}
                                for _,entry in ipairs(describe) do
                                    textItems[#textItems+1] = entry.key
                                end
                                if #textItems > 0 then
                                    adjustments[#adjustments+1] = string.format("Forced Movement Bonus (%s): +%d", table.concat(textItems, ", "), forcedMovementBonus)
                                end
                            end

                            local adjustedRange = math.max(0, baseRange - stability + sizeDifferenceBonus + forcedMovementIncrease + forcedMovementBonus)

                            if stability > 0 then
                                adjustments[#adjustments+1] = string.format("Stability: -%d", stability)
                            end

                            --Nothing else matters once the target can't be moved, so this replaces the other notes.
                            if target.token.properties:CannotBeForceMoved() then
                                adjustedRange = 0
                                adjustments = {"Immune to Forced Movement"}
                                ActivatedAbilityInvokeAbilityBehavior.NoteImmune(target.token, forcedMovementType)
                            else
                                abilityClone._tmp_forcedMoveStability = ActivatedAbilityInvokeAbilityBehavior.NoteStability(target.token, forcedMovementType,
                                    baseRange + sizeDifferenceBonus + forcedMovementIncrease + forcedMovementBonus, stability, stabilityIgnored)
                            end

                            abilityClone.range = adjustedRange * dmhub.unitsPerSquare
                            local description = string.format("You may %s the target %d square%s", baseMoveType, adjustedRange, adjustedRange > 1 and "s" or "")
                            --A constrained pull names its anchor ("toward the nearest enemy within 3 squares") and keeps the real distance.
                            local constraintText = DescribeMovementConstraint(self)
                            if constraintText ~= nil then
                                local verb = cond(string.find(forcedMovementType, "^vertical_") ~= nil, "vertically ", "") .. baseMoveType
                                description = string.format("You may %s the target up to %d square%s %s", verb, adjustedRange, adjustedRange > 1 and "s" or "", constraintText)
                            end
                            if #adjustments > 0 then
                                description = description .. " (" .. table.concat(adjustments, ", ") .. ")"
                            end
                            abilityClone.promptOverride = description
                        end

                        local autoTarget = self:try_get("autoTarget", true)
                        if autoTarget and not abilityClone:RequiresPromptWhenCast() and abilityClone:try_get("promptOverride") == nil then
                            abilityClone.castImmediately = true
                            print("INVOKE:: Auto-target enabled for", abilityClone.name)
                        end

                        if self.targeting == "formula" or self.targeting == "prompt_inherit" then
                            options.targetingFormula = self:try_get("targetingFormula", "")
                        end

                        if rangeOriginTokenId ~= nil then
                            abilityClone.rangeOriginTokenId = rangeOriginTokenId
                        end

                        --Pay for the parent ability once the player confirms this prompt.
                        --OnFinishCast is a fallback for a cast that never ran OnBeginCast.
                        --A pick that began and was then cancelled has already paid for the
                        --parent: Skip on the list it goes back to does not refund it.
                        if deferCommit then
                            promptOffered = true
                            local commitOnce = function()
                                if not options.pay then
                                    ability:CommitToPaying(casterToken, options)
                                end
                            end
                            local priorBeginCast = abilityClone:try_get("OnBeginCast")
                            abilityClone.OnBeginCast = function(beginAbility, castOptions)
                                if priorBeginCast ~= nil then
                                    priorBeginCast(beginAbility, castOptions)
                                end
                                commitOnce()
                            end
                            local priorFinishCast = abilityClone:try_get("OnFinishCast")
                            abilityClone.OnFinishCast = function(finishedAbility, finishOptions)
                                if priorFinishCast ~= nil then
                                    priorFinishCast(finishedAbility, finishOptions)
                                end
                                commitOnce()
                            end
                        end

                        print("Invoke:: Execute...")
                        --invokeOnCaster: in a squad coordinated strike the "caster" for THIS
                        --target's invoke is the main minion for that creature (invokeSource,
                        --computed above via MainAttackerForTarget), not the cast's lead minion.
                        --Without squad pairing invokeSource IS casterToken, so this is a no-op.
                        --
                        --When the behavior's applyto is "caster" or "caster_including_squad",
                        --ApplyToTargets has already resolved each entry in `targets` to the
                        --caster-side token that should act (the per-unique-target main
                        --attackers, or each squad member). That token IS the intended caster
                        --of the invoke: re-deriving it via MainAttackerForTarget would look
                        --the minion up on the target side of targetPairs, find nothing, and
                        --fall back to the cast lead -- making the lead cast every copy. For
                        --a non-squad caster both values equal casterToken, so this is a
                        --no-op there. Deliberately NOT applied to the other caster_* mappings
                        --(caster_summoner, caster_companion, caster_riders, caster_minions,
                        --caster_and_targets): for those the mapped token is a DIFFERENT
                        --creature than the caster, and invokeOnCaster keeps its meaning of
                        --"the caster casts it, once per mapped creature".
                        local invokerToken
                        if self.invokeOnCaster then
                            if self.applyto == "caster" or self.applyto == "caster_including_squad" then
                                invokerToken = target.token
                            else
                                invokerToken = invokeSource
                            end
                        else
                            invokerToken = target.token
                        end

                        --An ability used from another creature's space casts the part it invokes
                        --from there too, when the same creature casts that part.
                        local actingFromId = ability:try_get("actingFromTokenId")
                        if actingFromId ~= nil and invokerToken ~= nil and invokerToken.charid == casterToken.charid then
                            abilityClone.actingFromTokenId = actingFromId
                            abilityClone.actingFromInherited = true
                        end

                        --Which of the striker's own actions this clone is made inside, for Critical
                        --Hit: a free strike from Psi Blade is part of a maneuver and cannot crit. A
                        --clone that pays its own action is that action, and one another creature casts
                        --(an ally's granted free strike) is no action of the striker's at all.
                        if invokerToken ~= nil and invokerToken.charid == casterToken.charid
                            and (abilityClone:ActionResource() == nil or self:try_get("suppressInvokedActionCost", false)) then
                            abilityClone.partOfActionResourceId = ability:try_get("partOfActionResourceId") or ability:ActionResource()
                        else
                            abilityClone.partOfActionResourceId = nil
                        end

                        --The caster's own free follow-up (like A Squad Unto Myself's attack) is part
                        --of the action that invoked it, so its roll can be that action's Critical Hit.
                        --Not when the action already made its own power roll: one action, one crit.
                        if not self:try_get("suppressInvokedActionCost", false) and abilityClone:ActionResource() == nil
                            and invokerToken ~= nil and invokerToken.charid == casterToken.charid
                            and ability:CanCriticalHit()
                            and options.symbols.cast ~= nil and options.symbols.cast:try_get("naturalRoll") == nil then
                            abilityClone.invokerCanCriticalHit = true
                        end

                        local squadParticipants = nil
                        if squadParticipantsByLead ~= nil and invokerToken ~= nil then
                            squadParticipants = squadParticipantsByLead[invokerToken.charid]
                        end

                        --Read by ActivatedAbility.SquadMemberParticipates. Lives on the
                        --caster because the ability gets cloned and synthesized on the
                        --way to the roll, so a flag on the ability would not survive.
                        if squadParticipants ~= nil and invokerToken.properties ~= nil then
                            invokerToken.properties._tmp_squadParticipants = squadParticipants
                            invokerToken.properties._tmp_squadParticipantsTurn =
                                ActivatedAbilityInvokeAbilityBehavior.SquadSuppressionTurnKey()
                        end

                        if overrideSquadMembers ~= nil then
                            --The temporary squad is saved to the game, so it would outlive a cast that errors.
                            --pcall makes sure the minions always go back to their real squads.
                            local restoreSquads = FormTemporarySquad(overrideSquadMembers)
                            local ok, err = pcall(self.ExecuteInvoke, invokeSource, abilityClone, invokerToken, self.targeting, symbols, options)
                            restoreSquads()
                            if not ok then
                                error(err, 0)
                            end
                        else
                            self.ExecuteInvoke(invokeSource, abilityClone, invokerToken, self.targeting, symbols, options)
                        end

                        if squadParticipants ~= nil and invokerToken.valid and invokerToken.properties ~= nil then
                            invokerToken.properties._tmp_squadParticipants = nil
                            invokerToken.properties._tmp_squadParticipantsTurn = nil
                        end
                        ::skip_invoked_ability::
                    end
                end

                --No prompt went up for this target (skipped, sent to another client, or
                --suppressed), so there was nothing to back out of: pay as before.
                if deferCommit and not promptOffered and not options.pay then
                    ability:CommitToPaying(casterToken, options)
                end

                --The player backed out of their own prompt and the invoke is the whole ability,
                --so it was never used: end the cast so its strain effects don't run and it isn't
                --recorded as used. An ability with other effects keeps running them.
                if deferCommit and promptOffered and not options.pay and InvokeIsWholeAbility(self, ability) then
                    options.abort = true
                    return
                end
            end
        end
    until promptWhenResolving == false or #targetChoices == 0
end

--A string that changes every time the turn changes. Used to spot a leftover flag from
--an invoke that never finished.
function ActivatedAbilityInvokeAbilityBehavior.SquadSuppressionTurnKey()
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then
        return "none"
    end
    return string.format("%s:%s:%s", tostring(q.round), tostring(q.turn), tostring(q.currentTurn))
end

--- What stability did to a forced move, for play observers (History). Put what it returns on
--- the forced-movement clone as _tmp_forcedMoveStability, so the move reports it when it
--- lands. A move that stability stops entirely never takes place, so it is reported here.
--- @param targetToken CharacterToken The creature being moved.
--- @param kind string "push", "vertical_pull" and so on.
--- @param requested number Squares before stability.
--- @param stability number What stability took off (0 when ignored).
--- @param ignored boolean The mover ignores stability.
--- @return nil|{requested: number, stability: number, ignored: boolean}
function ActivatedAbilityInvokeAbilityBehavior.NoteStability(targetToken, kind, requested, stability, ignored)
    if stability <= 0 and not ignored then
        return nil
    end
    local facts = {requested = requested, stability = stability, ignored = ignored}
    if stability > 0 and requested > 0 and requested <= stability then
        GameSystem.NotifyPlayObservers("forcedmove", targetToken.properties, {
            kind = kind,
            distance = 0,
            stopped = true,
            requested = requested,
            stability = stability,
            collision = 0,
            walls = 0,
        })
    end
    return facts
end

--- Tells play observers that a forced move never happened because its target is immune to
--- forced movement (the move is set to 0 squares, so no move event follows).
--- @param targetToken CharacterToken The creature that was to be moved.
--- @param kind string "push", "vertical_pull" and so on.
function ActivatedAbilityInvokeAbilityBehavior.NoteImmune(targetToken, kind)
    GameSystem.NotifyPlayObservers("forcedmove", targetToken.properties, {
        kind = kind,
        distance = 0,
        stopped = true,
        immune = true,
        collision = 0,
        walls = 0,
    })
end

function ActivatedAbilityInvokeAbilityBehavior.ExecuteInvoke(invokerToken, abilityClone, casterToken, targeting, symbols, options)
    --record if we have to 'pay' for the invoke -- if work was done.
    local haveToPay = false

    options = options or {}

    --options.channelCharges: how much of the ability's channeled resource the
    --caller has already chosen to spend (the Monster AI's extra Malice). It is
    --kept, and the immediate cast below pays for it.
    local channelCharges = nil
    if type(options.channelCharges) == "number" and abilityClone:try_get("channeledResource", "none") ~= "none" then
        channelCharges = options.channelCharges
        --a copy, as below: the caller's symbols may be its own cast's.
        symbols = symbols ~= nil and table.shallow_copy(symbols) or {}
        symbols.charges = channelCharges
    end

    --When the invoked ability has its own channeledResource, the player chooses how much
    --of that resource to spend, so a charges value handed down by the invoker must not
    --carry over. Otherwise In All This Confusion opened with 1 Insight spent (report 5Y6BKQZ4).
    if channelCharges == nil and symbols ~= nil and symbols.charges ~= nil and abilityClone:try_get("channeledResource", "none") ~= "none" then
        --Work on a copy: some callers pass in their own cast's symbols, and changing
        --charges there would change that cast's charges too.
        symbols = table.shallow_copy(symbols)
        symbols.charges = abilityClone:DefaultCharges()
    end

    --When the invoke opted out of squad coordination, mirror the abilityClone flag
    --onto the cast caster's properties as a transient depth counter so any cloned/
    --bifurcated/synthesized variant produced downstream is also covered.
    --UsesSquadCoordination checks both signals.
    local suppressSquad = abilityClone:try_get("disableSquadCoordination", false) == true
    if suppressSquad and casterToken ~= nil and casterToken.properties ~= nil then
        local depth = casterToken.properties:try_get("_tmp_disableSquadCoordinationDepth", 0)
        casterToken.properties._tmp_disableSquadCoordinationDepth = depth + 1
        casterToken.properties._tmp_disableSquadCoordinationTurn = ActivatedAbilityInvokeAbilityBehavior.SquadSuppressionTurnKey()
    end

    --Always lower the counter again on the way out, not just when a cast finishes. If
    --the player declines the prompt it used to stay up, and that minion's squad could
    --never attack with more than one member again (report 3ERZG7SW).
    local squadSuppressionReleased = false
    local ReleaseSquadSuppression = function()
        if squadSuppressionReleased or not suppressSquad then
            return
        end
        squadSuppressionReleased = true
        if casterToken == nil or casterToken.properties == nil then
            return
        end
        local depth = casterToken.properties:try_get("_tmp_disableSquadCoordinationDepth", 0)
        if depth <= 1 then
            casterToken.properties._tmp_disableSquadCoordinationDepth = nil
            casterToken.properties._tmp_disableSquadCoordinationTurn = nil
        else
            casterToken.properties._tmp_disableSquadCoordinationDepth = depth - 1
        end
    end

    --Each invoke is progress for the parent cast, which may run many in a row (one per minion).
    ActivatedAbility.MarkCastProgress()
    print("INVOKE:: STARTING:", abilityClone.name)
    --wait until we aren't casting on the action bar to invoke this. Also resolve
    --any new casts that may have started since we got here.
    local snapshot = ActivatedAbility.GetActiveCastSnapshot()
    --DIAG: every 5s while this wait holds, log which of its three conditions is true.
    --A hang here used to leave no trace (3VAQJS4A, YYK97NNG). Safe to keep.
    local preWaitLogged = dmhub.Time()
    local function LogPreContinueWait()
        local now = dmhub.Time()
        if now - preWaitLogged < 5 then
            return
        end
        preWaitLogged = now
        local rolling = gamehud.rollDialog.valid and gamehud.rollDialog.data.IsShown()
        local barCasting = gamehud.actionBarPanel.valid and gamehud.actionBarPanel.data.IsCastingSpell() or nil
        local barName = tostring(barCasting ~= nil and barCasting ~= false)
        if type(barCasting) == "table" then
            pcall(function() barName = tostring(barCasting.name) end)
        end
        print(string.format("INVOKEDIAG:: %s waiting to start: rollDialog=%s actionBar=%s newCasts=%s T=%.2f",
            tostring(abilityClone.name), tostring(rolling), barName,
            tostring(ActivatedAbility.HasCoroutinesNotInSnapshot(snapshot)), now))
    end
    --Also run before the list shows again after a cancelled pick: casts that pick set off
    --may be starting just then, and showing the list would drop their target prompts.
    local function WaitForOtherCasts()
        while (gamehud.rollDialog.valid and gamehud.rollDialog.data.IsShown()) or (gamehud.actionBarPanel.valid and gamehud.actionBarPanel.data.IsCastingSpell()) or ActivatedAbility.HasCoroutinesNotInSnapshot(snapshot) do
            LogPreContinueWait()
            coroutine.safe_sleep_while(function()
                if not gamehud.actionBarPanel.valid then
                    return false
                end
                LogPreContinueWait()
                return gamehud.actionBarPanel.data.IsCastingSpell() or ActivatedAbility.HasCoroutinesNotInSnapshot(snapshot)
            end)

            --give a chance for other casts to continue.
            coroutine.yield()
            coroutine.yield()
        end
    end
    WaitForOtherCasts()

        print("INVOKE:: CONTINUE FOR", abilityClone.name, "active casts = ", ActivatedAbility.CountActiveCasts(), "coroutine:", coroutine.running())



	local casting = false

    --Backstop for a cast that begins and never finishes. The action bar can drop
    --a begun cast without ever firing a finish handler -- e.g. the invoke prompt
    --is displaced by the caster activating another ability directly from the
    --ability menu -- which leaves `casting` stuck true and parks this coroutine
    --forever. That zombie used to starve every deferred trigger on the client;
    --FlushCastCompleteActions now evicts a blocker like this after
    --DEFERRED_CAST_ABANDON_SECONDS, so the visible starvation is already
    --contained and this cap only has to stop the coroutine leaking for the rest
    --of the session. Deliberately far longer than any real prompt interaction:
    --it must never cut off a player who is just taking their time deciding.
    local INVOKE_WAIT_TIMEOUT_SECONDS = 300

	symbols.invoker = symbols.invoker or GenerateSymbols(invokerToken.properties)
    local invoker = symbols.invoker
    if type(invoker) == "function" then
        invoker = invoker("self")
    end

	abilityClone.invoker = invokerToken.properties

	local OnBeginCast = abilityClone:try_get("OnBeginCast")
	local OnFinishCast = abilityClone:try_get("OnFinishCast")

    local finishedCasting = false

    --True while the cast in progress is one the player picked from this invoke's list of
    --abilities (a free strike's strikes, an ally's "use a heroic ability"). Set by oncast below.
    local pickedFromList = false
    --The finish options of the pick last sent back to the list. FinishCast runs
    --finishHandler twice (its handler list, then OnFinishCast), so the second call is ignored.
    local returnedToList = nil

    --True when this finish sends the player back to the list: a pick cancelled before it
    --paid (Cancel on its roll card) was never used, so the grant is not spent. A forced
    --close (Revert Turn, a stalled cast) still ends the invoke.
    local function ReturnsToList(finishOptions)
        if finishOptions == nil then
            return false
        end
        if finishOptions == returnedToList then
            return true
        end
        return pickedFromList and finishOptions.abort and not finishOptions.pay and not finishOptions.forceClosed
    end

    --The finish-side signaling must live on options.OnFinishCastHandlers rather than
    --ability.OnFinishCast: the engine's cast-time serialization strips function-valued
    --fields from the ability during long casts (e.g. a power roll dialog). Handlers
    --on the options table are not touched by that pass.
    local finishHandler = function(ability, _, finishOptions)
        if finishedCasting or (finishOptions ~= nil and finishOptions == returnedToList) then return end
        --Leave finishedCasting false so the loop below shows the list again. (A refused cast
        --or a cancelled target pick never gets here: castCount brings the list back for those.)
        if ReturnsToList(finishOptions) then
            returnedToList = finishOptions
            pickedFromList = false
            casting = false
            return
        end
        if OnFinishCast then
            OnFinishCast(ability, finishOptions)
        end
        casting = false
        finishedCasting = true
        ReleaseSquadSuppression()
        if finishOptions.pay then
            --if the ability we invoked had to be paid for, we have to pay for the invoke.
            ability:CommitToPaying(casterToken, finishOptions)
            haveToPay = true --we'll return that we 'did work' and have to pay.
        end
    end

    local installFinishHandler = function(castOptions)
        if castOptions == nil then return end
        castOptions.OnFinishCastHandlers = castOptions.OnFinishCastHandlers or {}
        castOptions.OnFinishCastHandlers[#castOptions.OnFinishCastHandlers + 1] = finishHandler
    end

    --Prompt handlers can replace a wrapper ability with a concrete synthesized
    --ability (for example, choosing Melee Free Strike from the generic Free
    --Strike prompt). Every replacement still needs the invoke lifecycle hooks.
    --A part invoked from another creature's space (actingFromInherited) keeps that space
    --when a prompt or synthesized choice replaces it; the replacement is a new ability.
    local inheritedActingFromId = nil
    if abilityClone:try_get("actingFromInherited", false) then
        inheritedActingFromId = abilityClone:try_get("actingFromTokenId")
    end

    local installCastCallbacks = function(castAbility)
        local priorBeginCast = castAbility:try_get("OnBeginCast")
        local priorFinishCast = castAbility:try_get("OnFinishCast")

        castAbility.OnBeginCast = function(beginAbility, castOptions)
            if priorBeginCast then
                priorBeginCast(beginAbility, castOptions)
            end
            --Cast reads actingFromTokenId right after OnBeginCast, so set it here.
            if inheritedActingFromId ~= nil and beginAbility:try_get("actingFromTokenId") == nil then
                beginAbility.actingFromTokenId = inheritedActingFromId
                beginAbility.actingFromInherited = true
            end
            casting = true
            installFinishHandler(castOptions)
        end

        --Defense-in-depth: keep OnFinishCast as a fallback in case this path
        --somehow runs through a Cast that skips OnBeginCast. finishHandler is
        --idempotent via finishedCasting.
        castAbility.OnFinishCast = function(finishedAbility, finishOptions)
            --Back to the list: the invoke is not over, so the caller's own finish hook (the
            --Monster AI's wait, a deferred payment) waits for the pick that does end it.
            if priorFinishCast and not ReturnsToList(finishOptions) then
                priorFinishCast(finishedAbility, finishOptions)
            end
            finishHandler(finishedAbility, casterToken, finishOptions)
        end
    end

    installCastCallbacks(abilityClone)

    --Read once: abilityClone can be swapped for an AI or synthesized choice further down.
    local autoSelectInherited = abilityClone:try_get("_tmp_autoSelectInheritedTargets", false) == true

    local canceled = false

    while not finishedCasting do
        --The invoker can be deleted/despawned across the yields in this loop (prompt
        --waits, nested casts): the token reference survives but .valid is false and
        --.properties is nil. Every line below reads invokerToken.properties (AI control
        --flags, prompt callback, symbols), so a gone invoker means there is nothing left
        --to invoke -- end the invoke the same way a direct cancel does (break below).
        if invokerToken == nil or not invokerToken.valid or invokerToken.properties == nil then
            break
        end

        local castCount = 0
        --Set below when this prompt shows a list of abilities to pick from.
        local offersList = false
        pickedFromList = false

        local invokerCallback = {
            oncast = function()
                castCount = castCount + 1
                --The first cast is the list itself. A later one is usually the player's pick,
                --but an ability started from the action bar while the list is up counts too.
                pickedFromList = offersList and castCount >= 2
            end,
            oncancel = function()
                canceled = true
            end,
        }

        --prompt_inherit offers the invoking ability's targets, cut down by the optional subset
        --filter. Worked out before the AI hook below so AI prompt handlers can read
        --symbols.allowedtargets too.
        local inheritedSubset = nil
        if targeting == "prompt_inherit" then
            inheritedSubset = {}
            local allowedtargets = {}
            local inheritedTargets = options.targets or {}
            --Optional GoblinScript run per inherited target; targets that fail it are left out.
            --It sees Target and Caster, so Target.PassesPotency("M", Caster.Average) works here.
            local subsetFilter = options.targetingFormula
            for _, target in ipairs(inheritedTargets) do
                if target.token ~= nil then
                    local passesFilter = true
                    if subsetFilter ~= nil and trim(subsetFilter) ~= "" then
                        local filterSymbols = {
                            target = GenerateSymbols(target.token.properties),
                            caster = GenerateSymbols(casterToken.properties),
                            parenttarget = symbols.parenttarget,
                        }
                        passesFilter = GoblinScriptTrue(ExecuteGoblinScript(subsetFilter, invokerToken.properties:LookupSymbol(filterSymbols), 0, "Invoke Subset Filter"))
                    end
                    if passesFilter then
                        allowedtargets[target.token.charid] = true
                        inheritedSubset[#inheritedSubset+1] = target
                    end
                end
            end
            symbols.allowedtargets = allowedtargets

            --Nobody qualifies, so there is nothing to offer: end without a prompt or a cost.
            if autoSelectInherited and #inheritedSubset == 0 then
                print("INVOKE:: no inherited target passes the subset filter, skipping", abilityClone.name)
                break
            end
        end

        --Who picks the answer. Usually the invoker, but an ability can name someone else:
        --Behold the Face of Justice! pushes as the struck monster, yet the Censor's player picks.
        local deciderToken = invokerToken
        local deciderId = abilityClone:try_get("promptDeciderId")
        if deciderId ~= nil then
            local token = dmhub.GetTokenById(deciderId)
            if token ~= nil and token.valid then
                deciderToken = token
            end
        end
        --false unless the Monster AI controls the decider.
        local aiPromptCallback = creature.GetTokenAIPromptCallback(deciderToken.charid)
        --A Director-run creature the AI is not driving right now (a dying minion's
        --death strike on a hero's turn) still has its prompts answered while the AI
        --runs, as its rolls already are. rawget: Monster AI may not be loaded.
        if not aiPromptCallback and (targeting == "prompt" or targeting == "prompt_inherit") then
            local monsterAI = rawget(_G, "MonsterAI")
            local fallback = monsterAI ~= nil and rawget(monsterAI, "PromptCallbackForCreature") or nil
            if fallback ~= nil then
                aiPromptCallback = fallback(deciderToken) or false
                --When a hero's ability acts on a monster, the hero's player still chooses (where
                --to push it). Only answersForCaster prompts, like a free strike the monster makes
                --itself, go to the AI, and never one that already names who picks.
                if not aiPromptCallback and casterToken ~= nil and casterToken ~= invokerToken
                    and deciderToken == invokerToken
                    and monsterAI.PromptAnswersForCaster(abilityClone) then
                    aiPromptCallback = fallback(casterToken) or false
                end
            end
        end
        print("AI:: PUSH:: IN INVOKE token", creature.GetTokenDescription(invokerToken), "targeting =", targeting, "ai", creature.IsTokenAIControlled(invokerToken.charid), "promptCallback =", aiPromptCallback, "for", abilityClone.name, coroutine.running())
        --Set when an AI prompt callback answered the prompt: the targets are already
        --resolved, so the cast below must NOT be routed through the action bar UI
        --(which would wait for player clicks that will never come).
        local aiResolvedTargeting = false

        --A relocate to the nearest space outside the invoking ability's area may only
        --pick those squares. A creature that is no longer in the area, or has nowhere
        --to go, does not move.
        if targeting == "prompt" or targeting == "prompt_inherit" then
            local restricted = ActivatedAbilityRelocateCreatureBehavior.PrepareOutsideAreaPick(abilityClone, casterToken, symbols)
            if restricted == false then
                print("INVOKE:: no space outside the area for", abilityClone.name)
                canceled = true
                break
            end
        end

        if (targeting == "prompt" or targeting == "prompt_inherit") and aiPromptCallback then
            print("PUSH:: INVOKING!!!!!")
            targeting = aiPromptCallback(invokerToken, casterToken, abilityClone, symbols, options)
            aiResolvedTargeting = (targeting ~= "prompt" and targeting ~= "prompt_inherit")
        end

        --The Monster AI could not choose and there is no Director to ask (a
        --directorless game would show the prompt to its host, a player). End
        --the invoke unused, as a declined prompt does.
        if targeting == "skip" then
            print("INVOKE:: AI skipped the prompt for", abilityClone.name)
            canceled = true
            break
        end

        --A prompt handler may resolve a synthesized-ability chooser as well as
        --its targets. Consume the override immediately so it cannot leak into a
        --later invoke that shares the parent cast's options table.
        local abilityOverride = options.abilityOverride
        local abilityOverrideMode = options.abilityOverrideMode
        options.abilityOverrideMode = nil
        if abilityOverride ~= nil then
            options.abilityOverride = nil
            abilityClone = abilityOverride
            --an ability chosen from a list (Prism's heroic abilities): one of the creature's own.
            abilityClone._tmp_usedAsAbility = true
            abilityClone.invoker = invokerToken.properties
            installCastCallbacks(abilityClone)
            --A chosen ability with modes (Ray of Wrath: Normal or Holy) is cast without
            --asking for one, so it takes the handler's abilityOverrideMode, else its first.
            --With no mode every behavior tied to a mode is skipped and it does nothing.
            if abilityClone.multipleModes then
                symbols = table.shallow_copy(symbols)
                symbols.mode = tonumber(abilityOverrideMode) or 1
            end
        end

        --The caster can be despawned while an AI prompt handler yields (Swordplay's
        --granted free strike killed the struck minion, BR9S67PR). Cast would set
        --casting and then no-op inside ModifyProperties, hanging the invoke until the
        --timeout, so end the invoke as cancelled instead.
        if casterToken == nil or not casterToken.valid or casterToken.properties == nil then
            printf("INVOKEDIAG:: caster of %s is gone before cast -- treating the invoke as cancelled", tostring(abilityClone.name))
            canceled = true
            break
        end

        --An ability that only offers a list of the creature's own abilities (Flashback's
        --"an ability used this round") has nothing to offer when the list is empty, and the
        --prompt would show a Confirm that does nothing: end the invoke as cancelled instead.
        local offered = nil
        if (targeting == "prompt" or targeting == "prompt_inherit") and casterToken ~= nil and casterToken.properties ~= nil then
            offered = abilityClone:SynthesizeAbilities(casterToken.properties)
        end
        if offered ~= nil and #offered == 0 then
            print("INVOKE:: nothing to offer for", abilityClone.name, "-- treating the invoke as cancelled")
            casterToken.properties:FloatLabel("No abilities to use", "#ff0000")
            canceled = true
            break
        end

        if targeting == "prompt" or targeting == "prompt_inherit" then
            print("INVOKE:: PROMPT CAST FOR", abilityClone.name, coroutine.running())
            offersList = offered ~= nil and #offered > 0
            abilityClone.countsAsCast = true
            abilityClone.skippable = true

            if inheritedSubset ~= nil and autoSelectInherited then
                --Same hand-off as "formula" targeting: the targets arrive preselected, and a prompt
                --text keeps the action bar on Confirm/Skip, so the player only accepts or declines.
                gamehud.actionBarPanel:FireEventTree("invokeAbility", casterToken, abilityClone, symbols, invokerCallback, {instantCast = true, targets = inheritedSubset})
            else
                gamehud.actionBarPanel:FireEventTree("invokeAbility", casterToken, abilityClone, symbols, invokerCallback)
            end
        else
            abilityClone.countsAsCast = options.countsAsCast or false
            local targets
            if targeting == "self" then
                targets = { { token = casterToken } }
            elseif targeting == "inherit" then
                targets = options.targets or {}
                --Lock target selection to exactly the inherited targets -- the player
                --should not be able to swap in different targets for an "inherit"
                --invoke, since the whole point is to reuse the parent ability's targets.
                local allowedtargets = {}
                for _, target in ipairs(targets) do
                    if target.token ~= nil then
                        allowedtargets[target.token.charid] = true
                    end
                end
                symbols.allowedtargets = allowedtargets
            elseif targeting == "args" then
                targets = options.targetArgs or {}
            elseif targeting == "formula" then
                targets = {}
                local allTokens = dmhub.allTokens
                --A remote invocation (AbilityInvocation:Invoke) has no parent cast, so
                --no options.symbols: use the symbols it carried instead (N5).
                local formulaSymbols = table.shallow_copy(options.symbols or symbols or {})
                formulaSymbols.invoker = invokerToken.properties
                formulaSymbols.caster = casterToken.properties
                formulaSymbols.parenttarget = symbols.parenttarget

                for _,token in ipairs(allTokens) do
                    formulaSymbols.target = token.properties
                    if GoblinScriptTrue(ExecuteGoblinScript(options.targetingFormula, invokerToken.properties:LookupSymbol(formulaSymbols), 0)) then
                        targets[#targets+1] = { token = token }
                    end
                end
                --If the cast is held for a prompt (e.g. a mode choice), keep the player on
                --the formula's targets instead of letting them click other creatures.
                local allowedtargets = {}
                for _, target in ipairs(targets) do
                    allowedtargets[target.token.charid] = true
                end
                symbols.allowedtargets = allowedtargets
            end

            if abilityClone:RequiresPromptWhenCast(options) then
                local synth = abilityClone:SynthesizeAbilities(casterToken.properties)
                --Nothing qualifies (e.g. no melee free strike for an Opportunity Attack):
                --casting the empty chooser would just cancel with no feedback (5NBZASN4).
                if synth ~= nil and #synth == 0 then
                    print("INVOKE:: nothing to offer for", abilityClone.name, "-- treating the invoke as cancelled")
                    casterToken.properties:FloatLabel("No abilities to use", "#ff0000")
                    canceled = true
                    break
                end
                if synth ~= nil and #synth == 1 then
                    --if exactly one synthesized ability then just auto-cast it?
                    local preSynthDisableSquad = abilityClone:try_get("disableSquadCoordination")
                    abilityClone = synth[1]
                    abilityClone._tmp_usedAsAbility = true
                    --Synthesizing builds a fresh ability, so copy the opt-out across.
                    --Without it a minion gets asked for one target per squad member.
                    if preSynthDisableSquad ~= nil then
                        abilityClone.disableSquadCoordination = preSynthDisableSquad
                    end
                    --The synth is a brand-new ability; re-install our wrappers
                    --while preserving any callbacks the synth came with.
                    installCastCallbacks(abilityClone)
                end
                offersList = synth ~= nil and #synth > 1
            end

            if (not aiResolvedTargeting) and (abilityClone:RequiresPromptWhenCast(options) or abilityClone:try_get("promptOverride") ~= nil) then
                abilityClone.skippable = true
                gamehud.actionBarPanel:FireEventTree("invokeAbility", casterToken, abilityClone, symbols, invokerCallback, {instantCast = true, targets = targets})
            else
                --Immediate cast: we control the options table so just pre-install the finish handler.
                --pay defaults to false (the historical behavior for invoked abilities, which are
                --almost always free custom abilities); callers that invoke a REAL costed ability
                --stamp _tmp_payInvokedCost so its own resource cost is actually charged.
                --The selected area is cast state and must survive this invoke boundary.
                --invokeMarkLineOfSight: targeting arrows the invoker drew (the Monster
                --AI), handed to the cast so its roll dialog can badge them. Not
                --markLineOfSight, which nested invokes inherit from their parent cast.
                local castOptions = {
                    symbols = symbols,
                    targetArea = options.targetArea,
                    targetAreaList = options.targetAreaList,
                    pay = abilityClone:try_get("_tmp_payInvokedCost", false),
                    OnFinishCastHandlers = { finishHandler },
                    markLineOfSight = options.invokeMarkLineOfSight,
                }
                --A chosen channel amount is priced into the cost the cast pays,
                --as the action bar's channel chips do.
                if channelCharges ~= nil then
                    castOptions.charges = channelCharges
                    castOptions.costOverride = abilityClone:GetCost(casterToken, {
                        charges = channelCharges,
                        mode = symbols ~= nil and symbols.mode or 1,
                    })
                end
                abilityClone:Cast(casterToken, targets, castOptions)
            end
        end

        local lastWaitDiag = 0
        local waitStarted = dmhub.Time()
        local timedOut = false
        coroutine.safe_sleep_while(function()

            local isCasting = casting
            if not gamehud.actionBarPanel.valid then
                return false
            end
            local isPreparing = gamehud.actionBarPanel.data.IsCastingSpell()

            --DIAG: heartbeat while an invoke waits on its prompt/cast so a
            --"hung" session's log shows what it is waiting on. Safe to keep.
            local now = dmhub.Time()
            if now - lastWaitDiag > 5 then
                lastWaitDiag = now
                print(string.format("INVOKEDIAG:: waiting for %s casting=%s preparing=%s T=%.2f",
                    tostring(abilityClone.name), tostring(isCasting),
                    tostring(isPreparing ~= false and isPreparing ~= nil), now))
            end

            --The caster was despawned while its prompt was still open (e.g. Monster
            --Death removing a creature whose death trigger is prompting). Cast runs
            --inside casterToken:ModifyProperties, which no-ops on a removed token, so
            --this prompt can never complete: cancel it now rather than after the timeout.
            --Only while no cast has begun -- a running cast may still finish on its own.
            if (not isCasting) and isPreparing and (casterToken == nil or not casterToken.valid or casterToken.properties == nil) then
                printf("INVOKEDIAG:: caster of %s is gone -- treating the invoke as cancelled", tostring(abilityClone.name))
                timedOut = true
                gamehud.actionBarPanel:FireEventTree("cancelCasting")
                return false
            end

            if (isCasting or isPreparing) and now - waitStarted > INVOKE_WAIT_TIMEOUT_SECONDS then
                printf("INVOKEDIAG:: giving up on %s after %ds (casting=%s preparing=%s) -- treating the invoke as cancelled",
                    tostring(abilityClone.name), math.floor(now - waitStarted),
                    tostring(isCasting), tostring(isPreparing ~= false and isPreparing ~= nil))
                timedOut = true
                casting = false
                return false
            end

            return isCasting or isPreparing
        end)

        if timedOut then
            --Unwind the same way a cancel does rather than re-prompting.
            canceled = true
            break
        end

        if castCount <= 1 then
            --this looks like a direct cancel out of casting so we just break out.
            --(A pick cancelled before it paid gets here with castCount 2: the list shows again.)
            break
        end

        if not finishedCasting then
            WaitForOtherCasts()
        end
    end

    --Catches the cases where no cast ever finished, such as the player declining.
    ReleaseSquadSuppression()

    ActivatedAbility.MarkCastProgress()
    print("INVOKE:: FINISHED FOR", abilityClone.name, coroutine.running(), "CANCELED:", canceled)

    return haveToPay
end

ActivatedAbilityInvokeAbilityBehavior.abilityType = "custom"
ActivatedAbilityInvokeAbilityBehavior.namedAbility = ""
ActivatedAbilityInvokeAbilityBehavior.standardAbility = ""

--Used only when abilityType is "chooseClassAbility". GoblinScript run over every
--ability offered by the caster's class/subclass level lists; those it returns true for
--are offered to the player.
ActivatedAbilityInvokeAbilityBehavior.abilityFilter = ""
ActivatedAbilityInvokeAbilityBehavior.chooseAbilityTitle = "Choose an Ability"
ActivatedAbilityInvokeAbilityBehavior.chooseAbilityEmptyText = "You have no abilities available to choose from right now."

--Set when the invoking ability already charges the action cost for the whole package,
--so the invoked ability should not charge its own on top.
ActivatedAbilityInvokeAbilityBehavior.suppressInvokedActionCost = false

--When overrideTargeting is on, the invoked ability targets "any", "ally" or "enemy"
--creatures instead of its usual ones. Used by Subvert the Green Within.
ActivatedAbilityInvokeAbilityBehavior.overrideTargeting = false
ActivatedAbilityInvokeAbilityBehavior.targetingOverride = "any"
ActivatedAbilityInvokeAbilityBehavior.targeting = "prompt"
ActivatedAbilityInvokeAbilityBehavior.inheritRange = false

--"Prompt Player (Inherit)" only. When true, every inherited target that passes the subset
--filter is preselected, so the player just confirms or skips (set a prompt text, or it casts
--without asking). If no target passes, the invoke is skipped: no prompt and no cost.
ActivatedAbilityInvokeAbilityBehavior.autoSelectInheritedTargets = false

--- The targeting override for the invoked ability, or nil if there is none.
--- @return nil|string
function ActivatedAbilityInvokeAbilityBehavior:GetTargetingOverride()
    if not self:try_get("overrideTargeting", false) then
        return nil
    end
    return self:try_get("targetingOverride", "any")
end

function ActivatedAbilityInvokeAbilityBehavior:EditorItems(parentPanel)

	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)

    result[#result+1] = gui.Check{
        text = "Choose Invocation Order",
        value = self:try_get("promptWhenResolving", false),
        change = function(element)
            self.promptWhenResolving = element.value
            parentPanel:FireEvent("refreshBehavior")
        end,
    }

    if self:try_get("promptWhenResolving", false) then
        result[#result+1] = gui.Panel{
            classes = {"formPanel"},
            gui.Label{
                classes = {"formLabel"},
                text = "Prompt Order:",
            },
            gui.Input{
                classes = {"formInput"},
                text = self:try_get("promptWhenResolvingText", ""),
                placeholderText = "Choose Target",
                characterLimit = 240,
                change = function(element)
                    self.promptWhenResolvingText = element.text
                end
            }
        }

    end

	result[#result+1] = gui.Panel{
		classes = {"formPanel"},
		gui.Label{
			classes = {"formLabel"},
			text = "Prompt Text:",
		},
		gui.Input{
			classes = {"formInput"},
			text = self.promptText,
            multiline = true,
            width = 300,
            height = "auto",
            maxHeight = 140,
			change = function(element)
				self.promptText = element.text
			end,
		}
	}

	--The built-in types, then the ones modules registered, in name order.
	local typeOptions = {
		{ text = "Custom Ability", id = "custom" },
		{ text = "Named Ability", id = "named" },
		{ text = "Choose Class Ability", id = "chooseClassAbility" },
	}
	if dmhub.GetTable("standardAbilities") ~= nil then
		typeOptions[#typeOptions+1] = { text = "Standard Ability", id = "standard" }
	end
	local registeredOptions = {}
	for id,targetType in pairs(g_extraTargetTypes) do
		registeredOptions[#registeredOptions+1] = { text = targetType.text, id = id }
	end
	table.sort(registeredOptions, function(first, second) return first.text < second.text end)
	for _,option in ipairs(registeredOptions) do
		typeOptions[#typeOptions+1] = option
	end

	-- Type row uses the stacked-label default (label above, controls
	-- below) like the other form rows. The dropdown + Edit Ability
	-- button share a horizontal sub-panel on the second line so the
	-- button sits immediately next to the dropdown (only visible when
	-- "Custom Ability" is selected). Same pattern as the Apply Ongoing
	-- Effect behavior's Edit Effect button.
	result[#result+1] = gui.Panel{
		classes = {"formPanel"},
		gui.Label{
			classes = {"formLabel"},
			text = "Type:",
		},
		gui.Panel{
			width = "auto",
			height = "auto",
			flow = "horizontal",
			halign = "left",
			valign = "center",
			gui.Dropdown{
				options = typeOptions,
				idChosen = self.abilityType,
				change = function(element)
					---@cast element Dropdown
					self.abilityType = element.idChosen
					parentPanel:FireEventTree("refreshInvoke")
				end,
			},

			gui.Button{
				classes = {cond(self.abilityType ~= "custom", "collapsed-anim")},
				width = "auto",
				height = 28,
				halign = "left",
				lmargin = 8,
				fontSize = 16,
				text = "Edit Ability",
				refreshInvoke = function(element)
					element:SetClass("collapsed-anim", self.abilityType ~= "custom")
				end,
				click = function(element)
					element.root:AddChild(self.customAbility:ShowEditActivatedAbilityDialog())
				end,
			},
		},
	}

	result[#result+1] = gui.Panel{
		classes = {"formPanel", cond(self.abilityType ~= "chooseClassAbility", "collapsed")},
		refreshInvoke = function(element)
			element:SetClass("collapsed", self.abilityType ~= "chooseClassAbility")
		end,
		gui.Label{
			classes = {"formLabel"},
			text = "Ability Filter:",
		},
		gui.GoblinScriptInput{
			value = self:try_get("abilityFilter", ""),
			change = function(element)
				self.abilityFilter = element.value
			end,

			documentation = {
				help = "This GoblinScript is run over every ability offered by the level lists of the caster's classes, subclasses and domains. Abilities it returns true for are offered to the player to choose from; the chosen one is then cast immediately, paying its own costs. Leave empty to offer every class ability.",
				output = "boolean",
				subject = creature.helpSymbols,
				subjectDescription = "The creature choosing an ability",
				symbols = {
					ability = {
						name = "Ability",
						type = "ability",
						desc = "The class ability being considered. Ability.Class Level, Ability.Levels Above, Ability.Class, Ability.Known and Ability.Prerequisites Met describe where it came from.",
						examples = {
							'Ability.Levels Above = 1 and Ability.Categorization = "Heroic Ability"',
							'Ability.Class is "Tactician"',
							"not Ability.Known",
						},
					},
					caster = {
						name = "Caster",
						type = "creature",
						desc = "The creature choosing an ability.",
						examples = {
							"Caster.Level > 5",
						},
					},
				}
			}
		}
	}

	result[#result+1] = gui.Panel{
		classes = {"formPanel", cond(self.abilityType ~= "chooseClassAbility", "collapsed")},
		refreshInvoke = function(element)
			element:SetClass("collapsed", self.abilityType ~= "chooseClassAbility")
		end,
		gui.Label{
			classes = {"formLabel"},
			text = "Chooser Title:",
		},
		gui.Input{
			classes = {"formInput"},
			text = self:try_get("chooseAbilityTitle", "Choose an Ability"),
			placeholderText = "Choose an Ability",
			characterLimit = 120,
			change = function(element)
				self.chooseAbilityTitle = element.text
			end,
		},
	}

	result[#result+1] = gui.Panel{
		classes = {"formPanel", cond(self.abilityType ~= "chooseClassAbility", "collapsed")},
		refreshInvoke = function(element)
			element:SetClass("collapsed", self.abilityType ~= "chooseClassAbility")
		end,
		gui.Label{
			classes = {"formLabel"},
			text = "No Options Text:",
		},
		gui.Input{
			classes = {"formInput"},
			text = self:try_get("chooseAbilityEmptyText", ""),
			placeholderText = "You have no abilities available to choose from right now.",
			characterLimit = 240,
			change = function(element)
				self.chooseAbilityEmptyText = element.text
			end,
		},
	}

	result[#result+1] = gui.Check{
		text = "Invoked Ability Costs No Action",
		value = self:try_get("suppressInvokedActionCost", false),
		change = function(element)
			self.suppressInvokedActionCost = element.value
		end,
	}

	result[#result+1] = gui.Check{
		text = "Override Targeting",
		hover = gui.Tooltip("Replace which creatures the invoked ability may target."),
		value = self:try_get("overrideTargeting", false),
		change = function(element)
			self.overrideTargeting = element.value
			parentPanel:FireEventTree("refreshInvoke")
		end,
	}

	result[#result+1] = gui.Panel{
		classes = {"formPanel", cond(not self:try_get("overrideTargeting", false), "collapsed")},
		refreshInvoke = function(element)
			element:SetClass("collapsed", not self:try_get("overrideTargeting", false))
		end,
		gui.Label{
			classes = {"formLabel"},
			text = "Can Target:",
		},
		gui.Dropdown{
			classes = {"formDropdown"},
			options = {
				{ text = "Any Creature", id = "any" },
				{ text = "Allies", id = "ally" },
				{ text = "Enemies", id = "enemy" },
			},
			idChosen = self:try_get("targetingOverride", "any"),
			change = function(element)
				---@cast element Dropdown
				self.targetingOverride = element.idChosen
			end,
		},
	}

	result[#result+1] = gui.Check{
		text = "Invoke on Caster Token",
		value = self.invokeOnCaster,
		change = function(element)
			self.invokeOnCaster = element.value
		end,
	}

	--Lets an invoked ability reach from another creature, as in "an enemy adjacent to the target".
	--The caster doesn't change, so "enemy" and the cost still mean the caster's.
	result[#result+1] = gui.Panel{
		classes = {"formPanel"},
		gui.Label{
			classes = {"formLabel"},
			text = "Range Origin:",
		},
		gui.Dropdown{
			classes = {"formDropdown"},
			hover = gui.Tooltip("Measure the invoked ability's range from this creature instead of its caster."),
			options = {
				{ text = "Caster", id = "" },
				{ text = "Parent's Primary Target", id = "parent_primary_target" },
				{ text = "Parent's Current Target", id = "parent_current_target" },
				{ text = UIText.T("invoke.editor.range_origin.parent_caster"), id = "caster" },
			},
			idChosen = self:try_get("rangeOrigin", ""),
			change = function(element)
				---@cast element Dropdown
				self.rangeOrigin = element.idChosen
			end,
		},
	}

	result[#result+1] = gui.Check{
		classes = {cond(self:CastsAsCustom(), "collapsed-anim")},
		text = "Target Player Casts",
		value = self.runOnController,
		change = function(element)
			self.runOnController = element.value
		end,
		refreshInvoke = function(element)
			element:SetClass("collapsed-anim", self:CastsAsCustom())
		end,
	}

	result[#result+1] = gui.Panel{
		classes = {"formPanel"},
		create = function(element)
			element:SetClass("collapsed", self.abilityType ~= "named")
		end,
		refreshInvoke = function(element)
			element:FireEventTree("create")
		end,
		gui.Label{
			classes = {"formLabel"},
			text = "Ability Name:",
		},
		gui.Input{
			classes = {"formInput"},
			text = self.namedAbility,
			change = function(element)
				self.namedAbility = element.text
			end,
		},
	}

	local standardAbilities = {}
	for k,v in unhidden_pairs(dmhub.GetTable("standardAbilities") or {}) do
		--Abilities marked Hidden are internal helpers and are kept out of this list,
		--except when one is already the current selection.
		if (not v:try_get("hiddenFromInvoke", false)) or k == self.standardAbility then
			--A nameless standardAbilities row would put a nil into the dropdown's
			--sort comparator and stop the menu from opening at all.
			local abilityName = v.name
			if type(abilityName) ~= "string" or abilityName == "" then
				abilityName = "(Unnamed)"
			end
			standardAbilities[#standardAbilities+1] = { text = abilityName, id = k }
		end
	end

	result[#result+1] = gui.Panel{
		classes = {"formPanel"},
		create = function(element)
			element:SetClass("collapsed", self.abilityType ~= "standard")
		end,
		refreshInvoke = function(element)
			element:FireEventTree("create")
		end,
		gui.Label{
			classes = {"formLabel"},
			text = "Ability:",
		},
		gui.Dropdown{
			sort = true,
			idChosen = self.standardAbility,
			options = standardAbilities,
            hasSearch = true,
			change = function(element)
				---@cast element Dropdown
				self.standardAbility = element.idChosen
				parentPanel:FireEventTree("refreshInvoke")
			end,
		},
	}

	result[#result+1] = gui.Panel{
		width = "100%",
		height = "auto",
		flow = "vertical",
		data = {
			abilityTypeCached = nil,
		},
		create = function(element)
			--A registered type's ability is only known at cast time, so it has no parameters to set here.
			local noParameters = self.abilityType == "named" or g_extraTargetTypes[self.abilityType] ~= nil
			element:SetClass("collapsed", noParameters)

			if noParameters or element.data.abilityTypeCached == self.standardAbility then
				element.children = {}
				return
			end

			element.data.abilityTypeCached = self.standardAbility

            local abilityTemplate

            if self.abilityType == "standard" then
			    local t = dmhub.GetTable("standardAbilities") or {}
			    abilityTemplate = t[self.standardAbility]
            else
                abilityTemplate = self.customAbility
            end

			if abilityTemplate == nil then
				print("Error: Could not find ability template:", self.standardAbility)
				return
			end

			local parameters = {}
			AbilityUtils.ExtractAbilityParameters(abilityTemplate, parameters)
            print("EXTRACT::", parameters)

			local children = {}

			for k,v in pairs(parameters) do
				children[#children+1] = gui.Panel{
					classes = {"formPanel"},
					gui.Label{
						classes = {"formLabel"},
						text = k,
					},
					gui.Input{
						classes = {"formInput"},
                        width = 280,
						text = self:try_get("standardAbilityParams", {})[k] or v.defaultValue,
						change = function(element)
							local t = self:get_or_add("standardAbilityParams", {})
							t[k] = element.text
						end,
					},
				}
			end

			element.children = children
		end,
		refreshInvoke = function(element)
			element:FireEventTree("create")
		end,
	}

    local targetingFormulaPanel
    local autoSelectInheritedCheck

	result[#result+1] = gui.Panel{
		classes = {"formPanel"},
		gui.Label{
			classes = {"formLabel"},
			text = "Targeting:",
		},
		gui.Dropdown{
            classes = {"formDropdown"},
			options = {
				{ text = "Prompt Player", id = "prompt" },
				{ text = "Prompt Player (Inherit)", id = "prompt_inherit" },
				{ text = "Self", id = "self" },
                { text = "Inherit From This Ability", id = "inherit"},
                { text = "Creatures Matching Formula", id = "formula"},
			},
			idChosen = self.targeting,
			change = function(element)
				---@cast element Dropdown
				self.targeting = element.idChosen
                targetingFormulaPanel:FireEvent("refreshTargeting")
                autoSelectInheritedCheck:FireEvent("refreshTargeting")
			end,
		}
	}

    targetingFormulaPanel = gui.Panel{
        classes = {"formPanel"},
        create = function(element)
            element:SetClass("collapsed", self.targeting ~= "formula" and self.targeting ~= "prompt_inherit")
        end,
        refreshTargeting = function(element)
            element:FireEventTree("create")
        end,
        gui.Label{
            classes = {"formLabel"},
            text = "Targeting Formula:",
            create = function(element)
                element.text = cond(self.targeting == "prompt_inherit", "Subset Filter:", "Targeting Formula:")
            end,
        },
        gui.GoblinScriptInput{
            classes = {"formInput"},
            value = self:try_get("targetingFormula", ""),
            change = function(element)
                self.targetingFormula = element.value
            end,
            documentation = {
                help = "For 'Creatures Matching Formula' targeting, selects which creatures are targeted. For 'Prompt Player (Inherit)' targeting, an optional filter narrowing the inherited target subset -- leave blank for no filter. Sees Target, Caster, and Parent Target; e.g. Target != ParentTarget.",
                output = "boolean",
                subject = creature.helpSymbols,
				subjectDescription = "The creature invoking the ability",
                examples = {},
                symbols = {
                    target = {name = "Target", type = "creature", desc = "The candidate target of the ability"},
                    caster = {name = "Caster", type = "creature", desc = "The creature casting the invoked ability."},
                    invoker = {name = "Invoker", type = "creature", desc = "The creature invoking the ability. The same as Self."},
                    parenttarget = {name = "Parent Target", type = "creature", desc = "The target from the parent ability paired with this invocation."},
                }
            }
        },
    }

    result[#result+1] = targetingFormulaPanel

    autoSelectInheritedCheck = gui.Check{
        text = "Select All Matching Targets",
        value = self:try_get("autoSelectInheritedTargets", false),
        create = function(element)
            element:SetClass("collapsed", self.targeting ~= "prompt_inherit")
        end,
        refreshTargeting = function(element)
            element:FireEvent("create")
        end,
        change = function(element)
            self.autoSelectInheritedTargets = element.value
        end,
    }
    result[#result+1] = autoSelectInheritedCheck

    result[#result+1] = gui.Check{
        text = "Auto-select targets when possible",
        value = self:try_get("autoTarget", true),
        change = function(element)
            self.autoTarget = element.value
        end,
    }

	result[#result+1] = gui.Check{
		text = "Inherit Range",
		value = self.inheritRange,
		change = function(element)
			self.inheritRange = element.value
		end,
	}

	result[#result+1] = gui.Check{
		text = "Inherit Keywords",
		value = self:try_get("inheritKeywords", false),
		change = function(element)
			self.inheritKeywords = element.value
		end,
	}

	result[#result+1] = gui.Check{
		text = "Use Squad Coordination",
		value = self:try_get("useSquadCoordination", false),
		change = function(element)
			self.useSquadCoordination = element.value
		end,
	}

    --The anchor fields only mean something once a constraint is chosen.
    local function movementConstraintOff()
        local mode = self:try_get("movementConstraint", "none")
        return mode == "none" or mode == ""
    end

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Movement Constraint:",
        },
        gui.Dropdown{
            classes = {"formDropdown"},
            options = g_movementConstraintOptions,
            idChosen = self:try_get("movementConstraint", "none"),
            change = function(element)
                ---@cast element Dropdown
                self.movementConstraint = element.idChosen
                parentPanel:FireEventTree("refreshInvoke")
            end,
        },
    }

    result[#result+1] = gui.Panel{
        classes = {"formPanel", cond(movementConstraintOff(), "collapsed")},
        refreshInvoke = function(element)
            element:SetClass("collapsed", movementConstraintOff())
        end,
        gui.Label{
            classes = {"formLabel"},
            text = "Movement Anchor:",
        },
        gui.Dropdown{
            classes = {"formDropdown"},
            options = g_movementConstraintAnchorOptions,
            idChosen = self:try_get("movementConstraintAnchor", "caster"),
            change = function(element)
                ---@cast element Dropdown
                self.movementConstraintAnchor = element.idChosen
                parentPanel:FireEventTree("refreshInvoke")
            end,
        },
    }

    result[#result+1] = gui.Panel{
        classes = {"formPanel", cond(movementConstraintOff(), "collapsed")},
        refreshInvoke = function(element)
            element:SetClass("collapsed", movementConstraintOff())
        end,
        gui.Label{
            classes = {"formLabel"},
            text = "Anchor Filter:",
        },
        gui.GoblinScriptInput{
            classes = {"formInput"},
            value = self:try_get("movementConstraintFilter", ""),
            change = function(element)
                self.movementConstraintFilter = element.value
            end,
            documentation = {
                help = "Optional filter for nearest or all-matching movement anchors. Target is the candidate anchor and Mover is the creature being moved.",
                output = "boolean",
                subject = creature.helpSymbols,
                subjectDescription = "The caster of the invoking ability",
                symbols = {
                    target = { name = "Target", type = "creature", desc = "The candidate movement anchor." },
                    mover = { name = "Mover", type = "creature", desc = "The creature being moved." },
                    caster = { name = "Caster", type = "creature", desc = "The caster of the invoking ability." },
                    parenttarget = { name = "Parent Target", type = "creature", desc = "The target of the parent ability." },
                },
            },
        },
    }

    result[#result+1] = gui.Panel{
        classes = {"formPanel", cond(movementConstraintOff(), "collapsed")},
        refreshInvoke = function(element)
            element:SetClass("collapsed", movementConstraintOff())
        end,
        gui.Label{
            classes = {"formLabel"},
            text = "Maximum Anchor Distance:",
        },
        gui.Input{
            classes = {"formInput"},
            text = tostring(self:try_get("movementConstraintAnchorDistance", "")),
            change = function(element)
                local value = tonumber(element.text)
                if value == nil then
                    self.movementConstraintAnchorDistance = nil
                else
                    self.movementConstraintAnchorDistance = math.max(0, value)
                end
            end,
        },
    }

    --Only a nearest-creature or nearest-enemy anchor is chosen by distance, so only those offer the pick.
    local function pickAnyOff()
        local anchorType = self:try_get("movementConstraintAnchor", "caster")
        return movementConstraintOff() or (anchorType ~= "nearest_creature" and anchorType ~= "nearest_enemy")
    end

    result[#result+1] = gui.Check{
        classes = {cond(pickAnyOff(), "collapsed")},
        refreshInvoke = function(element)
            element:SetClass("collapsed", pickAnyOff())
        end,
        text = "Offer Every Anchor in Range (Table Picks Nearest)",
        value = self:try_get("movementConstraintPickAnyInRange", false),
        change = function(element)
            self.movementConstraintPickAnyInRange = element.value
        end,
    }

    result[#result+1] = gui.Check{
        text = "Movement Must Be in a Straight Line",
        value = self:try_get("movementConstraintStraightLine", false),
        change = function(element)
            self.movementConstraintStraightLine = element.value
        end,
    }

    result[#result+1] = gui.Check{
        classes = {cond(movementConstraintOff(), "collapsed")},
        refreshInvoke = function(element)
            element:SetClass("collapsed", movementConstraintOff())
        end,
        text = "Use Anchor as Forced Movement Origin",
        value = self:try_get("movementConstraintAsForcedMovementOrigin", false),
        change = function(element)
            self.movementConstraintAsForcedMovementOrigin = element.value
        end,
    }

    result[#result+1] = gui.Check{
        classes = {cond(movementConstraintOff(), "collapsed")},
        refreshInvoke = function(element)
            element:SetClass("collapsed", movementConstraintOff())
        end,
        text = "Remember Anchor as MovementTarget",
        value = self:try_get("rememberMovementConstraintTarget", false),
        change = function(element)
            self.rememberMovementConstraintTarget = element.value
        end,
    }

	result[#result+1] = gui.Check{
		text = "Show Hide Sight-Lines",
		value = self:try_get("hideSightlines", false),
		change = function(element)
			self.hideSightlines = element.value
		end,
	}

	result[#result+1] = gui.Check{
		text = "Compel Destination Toward Attacker",
		value = self:try_get("compelTowardAttacker", false),
		change = function(element)
			self.compelTowardAttacker = element.value
		end,
	}

	return result

end

AbilityInvocation.timestamp = 0
AbilityInvocation.abilityType = "named"
AbilityInvocation.abilityid = "none"
AbilityInvocation.targeting = "prompt"
AbilityInvocation.targetingFormula = ""
AbilityInvocation.invokerid = "none"
AbilityInvocation.casterid = "none"

--must be executed from within a co-routine.
function AbilityInvocation:Invoke()
	local invokerToken = dmhub.GetTokenById(self.invokerid)
	local casterToken = dmhub.GetTokenById(self.casterid)

	--The Monster AI may be held on this invoke (see the runOnController path in
	--Cast). Release it however the invoke ends: cast, cancelled, or never started.
	local function CompleteAIReaction()
		local activityId = self:try_get("aiActivityId")
		local reactionId = self:try_get("aiReactionId")
		if type(activityId) == "string" and type(reactionId) == "string"
				and casterToken ~= nil and casterToken.valid and casterToken.properties ~= nil then
			casterToken.properties:CompletePendingAIActivityReaction(activityId, reactionId)
		end
	end

	if invokerToken == nil or casterToken == nil then
		CompleteAIReaction()
		return false
	end

    --Remote invokes deserialize creature refs as properties tables. Wrap ParentTarget
    --the same way as the local path before substitutions or targeting formulas use it.
    if self.symbols.parenttarget ~= nil and type(self.symbols.parenttarget) ~= "function" then
        self.symbols.parenttarget = GenerateSymbols(self.symbols.parenttarget)
    end
    if self.symbols.movementtarget ~= nil and type(self.symbols.movementtarget) ~= "function" then
        self.symbols.movementtarget = GenerateSymbols(self.symbols.movementtarget)
    end

    if self:has_key("subjectid") then
        local subjectToken = dmhub.GetTokenById(self.subjectid)
        if subjectToken ~= nil then
            self.symbols.subject = GenerateSymbols(subjectToken.properties)
        end
    end

	local abilityTemplate = nil
	if self.abilityType == "named" then
		local abilities = casterToken.properties:GetActivatedAbilities{allLoadouts = true, bindCaster = true}
		for _,ability in ipairs(abilities) do
			if string.lower(ability.name) == string.lower(self.namedAbility) then
				abilityTemplate = ability
				break
			end
		end
	elseif self.abilityType == "standard" then
        abilityTemplate = MCDMUtils.GetStandardAbility(self.standardAbility)
	end

	if abilityTemplate == nil then
		CompleteAIReaction()
		return false
	end

	local abilityClone = abilityTemplate:MakeTemporaryClone()

    --A prompt can keep the AI waiting after its card has been consumed. Complete
    --the shared marker from the cast callback, including remote players' rolls.
    local aiActivityId = self:try_get("aiActivityId")
    local aiReactionId = self:try_get("aiReactionId")
    if aiActivityId ~= nil and aiReactionId ~= nil then
        local previousFinish = abilityClone:try_get("OnFinishCast")
        abilityClone.OnFinishCast = function(ability, finishOptions)
            if previousFinish ~= nil then previousFinish(ability, finishOptions) end
            if casterToken.valid and casterToken.properties ~= nil then
                casterToken.properties:CompletePendingAIActivityReaction(aiActivityId, aiReactionId)
            end
        end
    end
	if self.abilityType == "standard" or self.abilityType == "custom" then
        local lookupSymbols = table.shallow_copy(self.symbols)
        if self:has_key("targetid") then
            local targetToken = dmhub.GetTokenById(self.targetid)
            if targetToken ~= nil then
                lookupSymbols.target = GenerateSymbols(targetToken.properties)
            end
        end

		local allParameters = {}
		AbilityUtils.ExtractAbilityParameters(abilityClone, allParameters)

        local symbolLookup = invokerToken.properties:LookupSymbol(lookupSymbols)
		for k,v in pairs(self:try_get("standardAbilityParams", {})) do
            allParameters[k] = nil
			local str = AbilityUtils.SubstituteAbilityParameters(v, symbolLookup)
			AbilityUtils.DeepReplaceAbility(abilityClone, "<<"..k..">>", str)
		end

        for k,_ in pairs(allParameters) do
            --clear out any parameters we didn't explicitly set.
            AbilityUtils.SetDefaultParameters(abilityClone, k)
        end
	end

	for k,v in pairs(self:try_get("abilityAttr", {})) do
		abilityClone[k] = v
	end

	if self:try_get("targetingOverride") ~= nil then
		abilityClone:OverrideTargeting(self.targetingOverride)
	end

	-- Apply forced movement bonuses if this is a forced movement ability
	local forcedMovementType = abilityClone:try_get("forcedMovement")
	if forcedMovementType ~= nil then
		-- In remote invocations, invokerToken is the pusher and casterToken is the target being moved
		local pusherToken = invokerToken
		local targetToken = casterToken

		local baseMoveType = string.gsub(forcedMovementType, "^vertical_", "")
		local baseRange = abilityClone:GetRange(pusherToken.properties) / dmhub.unitsPerSquare

		local adjustments = {}
		local sizeDifferenceBonus = 0
		-- Big Versus Little check

		--An ally chooses not to resist, so its stability is ignored.
		local stability = targetToken.properties:Stability()
		local stabilityIgnored = false
		if stability ~= 0 and (pusherToken:IsFriend(targetToken) or pusherToken.properties:CalculateNamedCustomAttribute("Ignore Stability") > 0) then
			stability = 0
			stabilityIgnored = true
			adjustments[#adjustments+1] = "Ignoring Stability"
		end

		local forcedMovementIncrease = targetToken.properties:CalculateNamedCustomAttribute("Forced Movement Increase")
		if forcedMovementIncrease > 0 then
			adjustments[#adjustments+1] = string.format("Forced Movement Increase: +%d", forcedMovementIncrease)
		end

		local forcedMovementBonus = pusherToken.properties:ForcedMovementBonus(baseMoveType)
		if forcedMovementBonus > 0 then
			local describe = pusherToken.properties:DescribeForcedMovementBonus(baseMoveType)
			local textItems = {}
			for _,entry in ipairs(describe) do
				textItems[#textItems+1] = entry.key
			end
			if #textItems > 0 then
				adjustments[#adjustments+1] = string.format("Forced Movement Bonus (%s): +%d", table.concat(textItems, ", "), forcedMovementBonus)
			end
		end

		local adjustedRange = math.max(0, baseRange - stability + sizeDifferenceBonus + forcedMovementIncrease + forcedMovementBonus)

		if stability > 0 then
			adjustments[#adjustments+1] = string.format("Stability: -%d", stability)
		end

		--Nothing else matters once the target can't be moved, so this replaces the other notes.
		if targetToken.properties:CannotBeForceMoved() then
			adjustedRange = 0
			adjustments = {"Immune to Forced Movement"}
			ActivatedAbilityInvokeAbilityBehavior.NoteImmune(targetToken, forcedMovementType)
		else
			abilityClone._tmp_forcedMoveStability = ActivatedAbilityInvokeAbilityBehavior.NoteStability(targetToken, forcedMovementType,
				baseRange + sizeDifferenceBonus + forcedMovementIncrease + forcedMovementBonus, stability, stabilityIgnored)
		end

		abilityClone.range = adjustedRange * dmhub.unitsPerSquare
		local description = string.format("You may %s the target %d square%s", baseMoveType, adjustedRange, adjustedRange > 1 and "s" or "")
		if #adjustments > 0 then
			description = description .. " (" .. table.concat(adjustments, ", ") .. ")"
		end
		abilityClone.promptOverride = description
	end

	local options = {
        targetingFormula = self.targetingFormula,
    }
	--ExecuteInvoke returns once the cast finishes or the player cancels it; a
	--cancel never reaches the OnFinishCast above. An error must release the AI
	--too: it waits on an end-turn save with no timer (EMHPEMCY). xpcall yields,
	--and debug.traceback keeps where it failed in the rethrown message.
	local ok, err = xpcall(ActivatedAbilityInvokeAbilityBehavior.ExecuteInvoke, debug.traceback,
		invokerToken, abilityClone, casterToken, self.targeting, self.symbols, options)
	CompleteAIReaction()
	if not ok then
		error(err, 0)
	end
	return true
end

--Post a prompt card on a creature's trigger panel offering to cast a standard
--ability. The card is stored in the creature's properties (availableTriggers),
--so it syncs to and renders on whichever client controls the creature --
--local or remote -- styled like any other trigger prompt, with Activate and
--Dismiss buttons. Dismissing clears the card and nothing happens. Accepting
--casts the standard ability with the creature as caster ON THE ACCEPTING
--CLIENT, through the same pipeline as the Invoke Ability behavior: <<param>>
--markers in the ability are substituted from args.params (each value is
--interpolated/evaluated as GoblinScript against the invoker, with args.symbols
--available, AT ACCEPT TIME -- pre-evaluate values yourself if you need
--dispatch-time snapshots), and parameters not in args.params fall back to
--their <<param=default>> defaults.
--
--Must be called from a client with authority to modify the token. Two users
--accepting the same card near-simultaneously on different clients is resolved
--by the clear-then-execute in ActivateInvocationPrompt once the clear
--replicates; the deferral in DispatchAvailableTrigger keeps that window small.
--
--args:
--  token            CharacterToken (required). The creature that will cast.
--  standardAbility  string (required). Standard ability id or name.
--  invoker          CharacterToken (optional). Creature credited as invoking
--                   the ability: the subject for parameter substitution, the
--                   invoked ability's invoker, and the portrait shown on the
--                   card. Defaults to token. If the invoker is deleted while
--                   the card is pending, the card is cleared (Invoke cannot
--                   run without a live invoker anyway).
--  params           table<string,string> (optional). <<param>> substitutions.
--  symbols          table (optional). Extra symbols visible to parameter
--                   substitution and the cast. Tokens/creatures (including
--                   GenerateSymbols wrappers) are converted to string refs and
--                   resolved back to live objects on the accepting client.
--  prompt           string (optional). Title of the card. Defaults to the
--                   ability's name.
--  rules            string (optional). Rules/body text shown on the card.
--  activateText     string (optional). Label of the accept button. Defaults
--                   to "Activate".
--  castPrompt       string (optional). promptOverride shown while resolving
--                   the accepted cast.
--  targeting        string (optional). "prompt" (default): the accepting
--                   player targets the ability normally. "self": cast on the
--                   creature itself. "formula": target creatures matching
--                   args.targetingFormula.
--  targetingFormula string (optional). GoblinScript for targeting "formula".
--  hostile          boolean (optional). Styles the card as a hostile prompt
--                   and makes it persist until resolved instead of aging out
--                   after ~600 seconds.
--  free             boolean (optional, default true). false uses the non-free
--                   (gold) trigger styling instead of the free (blue) one.
--
--Returns the prompt's trigger id (its key in availableTriggers, usable to
--watch for resolution), or nil if the ability doesn't exist or the token is
--invalid.
--args.aiActivityId optionally keeps a shared AI reaction pending through the
--accepted cast, or completes it when the prompt is dismissed.
function AbilityInvocation.PromptStandardAbility(args)
    local token = args.token
    if token == nil or (not token.valid) or token.properties == nil then
        printf("PromptStandardAbility: invalid token")
        return nil
    end

    local invokerToken = args.invoker or token

    local abilityTemplate = MCDMUtils.GetStandardAbility(args.standardAbility)
    if abilityTemplate == nil then
        printf("PromptStandardAbility: unknown standard ability: %s", tostring(args.standardAbility))
        return nil
    end

    --Make the symbols serialization-safe, unwrapping GenerateSymbols function
    --wrappers to their underlying creatures the same way trigger prompts do
    --(see SerializeTriggerContext in TriggeredAbility.lua). The card lives in
    --the creature's properties, so live objects must not leak into it.
    local serializedSymbols = {}
    local visited = {}
    for k,v in pairs(args.symbols or {}) do
        if type(v) == "function" then
            local unwrapped = nil
            pcall(function() unwrapped = v("self") end)
            v = unwrapped
        end
        serializedSymbols[k] = SerializeEventValue(v, visited)
    end

    local abilityAttr = {
        disableSquadCoordination = true,
    }
    if args.castPrompt ~= nil and args.castPrompt ~= "" then
        abilityAttr.promptOverride = args.castPrompt
    end

    local invocation = AbilityInvocation.new{
        timestamp = ServerTimestamp(),
        abilityType = "standard",
        standardAbility = args.standardAbility,
        standardAbilityParams = args.params,
        targeting = args.targeting or "prompt",
        targetingFormula = args.targetingFormula or "",
        invokerid = invokerToken.id,
        casterid = token.id,
        targetid = token.id,
        symbols = serializedSymbols,
        abilityAttr = abilityAttr,
    }

    --Show who is prompting on the card when the invoker is a different
    --creature. Listing the invoker in targets also means the card clears if
    --the invoker is deleted (see creature:OnTokenDelete).
    local cardTargets = {}
    if invokerToken.charid ~= token.charid then
        cardTargets[#cardTargets+1] = invokerToken.charid
    end

    local trigger = ActiveTrigger.new{
        id = dmhub.GenerateGuid(),
        text = args.prompt or abilityTemplate.name,
        rules = args.rules or "",
        activateText = args.activateText or "Activate",
        targets = cardTargets,
        clearOnDismiss = true,
        noDeduplicate = true,
        free = args.free ~= false,
        hostile = args.hostile == true,
        --A hostile prompt is something the invoker does to us (Swooping Torment), so its
        --hover arrow runs from the invoker (the card's only target) to the card's owner.
        arrowFromTarget = args.hostile == true and #cardTargets > 0,
        invocation = invocation,
    }

    local triggerid = trigger.id

    if args.aiActivityId ~= nil then
        trigger.aiActivityId = args.aiActivityId
        invocation.aiActivityId = args.aiActivityId
        invocation.aiReactionId = triggerid
        token.properties:BeginPendingAIActivityReaction(args.aiActivityId, triggerid, trigger.text)
    end

    token:ModifyProperties{
        description = "Ability Prompt",
        undoable = false,
        execute = function()
            token.properties:DispatchAvailableTrigger(trigger)
        end,
    }

    return triggerid
end

--Consume an accepted invocation prompt. Scheduled (deferred ~0.25s) from
--creature:DispatchAvailableTrigger on the client that recorded the
--acceptance -- normally the player controlling the creature, or the Director
--accepting on their behalf. Re-reads the live record (the acceptance can be
--toggled off before the deferral fires), clears the card FIRST -- mirroring
--ActivateOrphanedTrigger's clear-then-execute order, so a record that fails
--to run goes away rather than staying clickable -- then deserializes and runs
--the invocation through the same pipeline PumpRemoteInvokes uses for
--remoteInvokes records.
function AbilityInvocation.ActivateInvocationPrompt(casterToken, triggerid)
    if casterToken == nil or (not casterToken.valid) or casterToken.properties == nil then
        return
    end

    --Typed read: an untyped stub (a stale echo landing inside the deferral)
    --reads as already consumed rather than crashing on a method call.
    local record = casterToken.properties:GetAvailableTriggerRecord(triggerid)
    if record == nil then
        --already consumed.
        return
    end

    if record.triggered == false or record.dismissed then
        return
    end

    local invocation = record.invocation
    if invocation == false or invocation == nil then
        return
    end

    casterToken:ModifyProperties{
        description = "Clear Ability Prompt",
        undoable = false,
        execute = function()
            if record.aiActivityId ~= false then
                casterToken.properties:SetAIActivityReactionResolving(record.aiActivityId, triggerid)
            end
            casterToken.properties:ClearAvailableTrigger({id = triggerid})
        end,
    }

    --Resolve "charid:"/"tokenid:" refs in the stored record back to live
    --objects, the same way PumpRemoteInvokes does for remote invocations.
    local invoke = DeserializeEventValue(DeepCopy(invocation))
    --invocation is a non-nil table (checked above), so this is its deserialized copy.
    ---@cast invoke -nil

    dmhub.Coroutine(function()
        local invoked = invoke:Invoke()
        if invoked == false and record.aiActivityId ~= false
            and casterToken.valid and casterToken.properties ~= nil then
            casterToken.properties:CompletePendingAIActivityReaction(record.aiActivityId, triggerid)
        end
    end)
end

----------------------------------------------------------------------------
-- Block Editor blocks (DMHub Utils/BlockBehaviors.lua). An invoke reads as one
-- of three blocks by its abilityType; fields a block does not show (targeting,
-- parameters, prompts) are kept as saved.
----------------------------------------------------------------------------

--- The kind of ability an invoke uses ("custom" when the field is absent).
--- @param behavior ActivatedAbilityBehavior
--- @return string
local function InvokeType(behavior)
    local abilityType = rawget(behavior, "abilityType")
    if type(abilityType) ~= "string" then
        return "custom"
    end
    return abilityType
end

Block.RegisterBehaviorBlock{
    id = "ability.invokenamed",
    family = "step",
    group = "abilities",
    label = "Use another ability",
    desc = "Use an existing ability as part of this one.",
    sentence = { { text = "Then", bold = true }, " ", { slot = "who" }, " use ", { slot = "name" } },
    slots = {
        who = Block.WhoSlot(),
        name = { kind = "text", default = "", empty = "an ability" },
    },
    fits = { "step" },
    order = 52,
    claims = { "ActivatedAbilityInvokeAbilityBehavior" },
    accept = function(behavior)
        return InvokeType(behavior) == "named"
    end,
    new = function()
        local behavior = ActivatedAbility.TypesById["invoke_ability"].createBehavior()
        behavior.abilityType = "named"
        return behavior
    end,
    fields = {
        who = Block.WhoField(),
        name = { field = "namedAbility", default = "" },
    },
}

Block.RegisterBehaviorBlock{
    id = "ability.invokestandard",
    family = "step",
    group = "abilities",
    label = "Use a standard ability",
    desc = "Use a standard ability as part of this one.",
    sentence = { { text = "Then", bold = true }, " ", { slot = "who" }, " use ", { slot = "ability" } },
    slots = {
        who = Block.WhoSlot(),
        ability = { kind = "choice", default = "", options = Block.TableOptions("standardAbilities") },
    },
    fits = { "step" },
    order = 54,
    claims = { "ActivatedAbilityInvokeAbilityBehavior" },
    accept = function(behavior)
        return InvokeType(behavior) == "standard"
    end,
    new = function()
        local behavior = ActivatedAbility.TypesById["invoke_ability"].createBehavior()
        behavior.abilityType = "standard"
        return behavior
    end,
    fields = {
        who = Block.WhoField(),
        ability = { field = "standardAbility", default = "" },
    },
}

Block.RegisterBehaviorBlock{
    id = "ability.newability",
    family = "step",
    group = "abilities",
    label = "Use a new ability",
    desc = "Build a second ability inside this one, such as an attack on a different creature. It can use what this one did: the damage, the targets, the tier.",
    sentence = { { text = "Then", bold = true }, " ", { slot = "who" }, " use a new ability: ", { slot = "prompt" } },
    slots = {
        who = Block.WhoSlot(),
        prompt = { kind = "text", default = "", empty = "+ prompt" },
    },
    bodies = { { id = "steps", fits = "step" } },
    fits = { "step" },
    order = 50,
    claims = { "ActivatedAbilityInvokeAbilityBehavior" },
    accept = function(behavior)
        return InvokeType(behavior) == "custom" and type(rawget(behavior, "customAbility")) == "table"
    end,
    fields = {
        who = Block.WhoField(),
        prompt = { field = "promptText", default = "" },
    },
    readBodies = function(behavior, ctx)
        local customAbility = rawget(behavior, "customAbility")
        return { steps = ctx.OpenSteps(rawget(customAbility, "behaviors"), customAbility) }
    end,
    writeBodies = function(behavior, bodies, ctx)
        local customAbility = rawget(behavior, "customAbility")
        local steps, untouched = ctx.SaveSteps(bodies.steps or {}, rawget(customAbility, "behaviors"), customAbility)
        if not untouched then
            customAbility.behaviors = steps
        end
    end,
}
