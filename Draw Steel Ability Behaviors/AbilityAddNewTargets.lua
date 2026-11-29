local mod = dmhub.GetModLoading()

--- @class ActivatedAbilityAddNewTargetsBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityAddNewTargetsBehavior
--- @field targetingAbility ActivatedAbility Ability whose targeting picks the additional targets (created with the behavior).
ActivatedAbilityAddNewTargetsBehavior = RegisterGameType("ActivatedAbilityAddNewTargetsBehavior", "ActivatedAbilityBehavior")

ActivatedAbilityAddNewTargetsBehavior.summary = 'Manipulate Targets'

ActivatedAbility.RegisterType
{
	id = 'manipulate_targets',
	text = 'Manipulate Targets',
	createBehavior = function()
		local targetingAbility = ActivatedAbility.Create()
		targetingAbility.name = "Choose Additional Targets"
		targetingAbility.targetType = "target"
		targetingAbility.range = "5"
		targetingAbility.numTargets = "1"
		targetingAbility.behaviors = {}
		return ActivatedAbilityAddNewTargetsBehavior.new{
			targetingAbility = targetingAbility,
		}
	end,
}

ActivatedAbilityAddNewTargetsBehavior.promptText = ''
ActivatedAbilityAddNewTargetsBehavior.targetMode = 'add'

function ActivatedAbilityAddNewTargetsBehavior:Cast(ability, casterToken, targets, options)
	if #targets == 0 then
		return
	end

	--Deliberately no CommitToPaying here. Choosing targets is a preparatory step,
	--not a payload: nothing irreversible has happened yet and the prompt below can
	--still be cancelled. Committing here left options.pay set for the rest of the
	--cast, so a later behavior's cancel (Healing Grace's Recovery Selection dialog)
	--still burned the ability's usage charge and action for no effect. The behaviors
	--that actually do something commit for themselves, and a triggered ability whose
	--only behavior is this one still pays -- TriggeredAbility:ExecuteTriggerCast
	--consumes its resources upfront, independently of CommitToPaying.

	local symbols = options.symbols or {}

	-- Build the list of origin tokens to invoke targeting from.
	-- Each target from applyto becomes an origin (e.g. burst centered on it).
	-- If no targets, fall back to the caster.
	local originTokens = {}
	if targets ~= nil and #targets > 0 then
		for _, target in ipairs(targets) do
			if target.token ~= nil then
				originTokens[#originTokens+1] = target.token
			end
		end
	end
	if #originTokens == 0 then
		originTokens[1] = casterToken
	end

	-- Invoke targeting once per origin token, accumulating all captured targets.
	local allCapturedTargets = {}

	for _, originToken in ipairs(originTokens) do
		-- Add a single instant behavior that captures the chosen targets via closure.
		-- Functions survive DeepCopy by reference, so the closure is shared with
		-- the action bar's cloned copy of the ability.
		local capturedTargets = nil

		local captureBehavior = ActivatedAbilityBehavior.new{
			instant = true,
		}
		captureBehavior.Cast = function(behaviorSelf, captureAbility, captureCasterToken, captureTargets, captureOptions)
			capturedTargets = captureTargets or {}
			--Keep the re-picked area (e.g. Strained Gravitic Well's larger cube) so a later
			--"Center of Aura / Area" origin uses it rather than the original area.
			if captureOptions ~= nil and captureOptions.targetArea ~= nil then
				options.addedTargetArea = captureOptions.targetArea
			end
		end

		-- Fresh clone each iteration so the action bar gets a clean ability.
		local invokeAbility = self.targetingAbility:MakeTemporaryClone()
		invokeAbility.countsAsCast = false
		invokeAbility.skippable = true
		invokeAbility.behaviors = { captureBehavior }

		if self.promptText ~= '' then
			invokeAbility.promptOverride = StringInterpolateGoblinScript(self.promptText, casterToken.properties:LookupSymbol{})
		end

		-- Pass originToken as caster so the action bar centers targeting
		-- (bursts, areas, etc.) on that token's position.
		ActivatedAbilityInvokeAbilityBehavior.ExecuteInvoke(originToken, invokeAbility, originToken, "prompt", symbols, {})

		if capturedTargets ~= nil then
			for _, t in ipairs(capturedTargets) do
				-- Record where the chosen target stood at selection time so later
				-- behaviors can tell how it moved (e.g. shift_wall_voxel finding
				-- the squares a pushed creature vacated).
				if t.token ~= nil and t.token.valid then
					t.origLoc = t.token.loc
				end
				allCapturedTargets[#allCapturedTargets+1] = t
			end
		end
	end

	-- Merge or replace targets based on targetMode.
	if #allCapturedTargets > 0 and options.targets ~= nil then
		if self.targetMode == 'replace' then
			-- Preserve the pre-replacement targets so later behaviors can still
			-- reach them via applyto = "original_targets".
			if options.originalTargets == nil then
				local originals = {}
				for _, t in ipairs(options.targets) do
					originals[#originals+1] = t
				end
				options.originalTargets = originals
			end

			-- Clear existing targets and replace with new ones.
			for i = #options.targets, 1, -1 do
				options.targets[i] = nil
			end
			for _, newTarget in ipairs(allCapturedTargets) do
				options.targets[#options.targets + 1] = newTarget
			end
		else
			-- Add new targets to the existing list.
			for _, newTarget in ipairs(allCapturedTargets) do
				local isDuplicate = false
				if not self:try_get("allowDuplicates", false) then
					for _, existingTarget in ipairs(options.targets) do
						if existingTarget.token ~= nil and newTarget.token ~= nil and existingTarget.token.charid == newTarget.token.charid then
							isDuplicate = true
							break
						end
					end
				end
				if not isDuplicate then
					options.targets[#options.targets + 1] = newTarget
				end
			end
		end
	end
end

function ActivatedAbilityAddNewTargetsBehavior:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)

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

	result[#result+1] = gui.Panel{
		classes = {"formPanel"},
		gui.Label{
			classes = {"formLabel"},
			text = "Target Mode:",
		},
		gui.Dropdown{
			classes = {"formDropdown"},
			options = {
				{ text = "Add to Targets", id = "add" },
				{ text = "Replace Targets", id = "replace" },
			},
			idChosen = self.targetMode,
			change = function(element)
				---@cast element Dropdown
				self.targetMode = element.idChosen
			end,
		}
	}

	result[#result+1] = gui.Check{
		text = "Allow Duplicate Targets",
		value = self:try_get("allowDuplicates", false),
		change = function(element)
			self.allowDuplicates = element.value
		end,
	}

	result[#result+1] = gui.Button{
		classes = {"sizeL"},
		width = 200,
		text = "Edit Targeting",
		click = function(element)
			element.root:AddChild(self.targetingAbility:ShowEditActivatedAbilityDialog{hideEffectsSection = true})
		end,
	}

	return result
end

--Block Editor block (DMHub Utils/BlockBehaviors.lua): picks more targets (or
--new ones in place of the old) partway through the ability, measured from
--each of "who". Its prompt text and duplicate setting are kept as saved.
local ADD_TARGET_SHAPES = { target = true, all = true, cube = true, line = true, self = true }

--- The targeting ability inside, whose fields the block shows.
--- @param behavior table
--- @return table|nil
local function _targeting(behavior)
    local targeting = Block.FieldValue(behavior, "targetingAbility")
    return type(targeting) == "table" and targeting or nil
end

--- A codec for one field of the targeting ability inside.
--- @param field string
--- @param default string
--- @return BlockFieldCodec
local function _targetingField(field, default)
    return {
        read = function(behavior)
            local value = Block.FieldValue(_targeting(behavior) or {}, field)
            return value ~= nil and tostring(value) or default
        end,
        write = function(behavior, value)
            local targeting = _targeting(behavior)
            if targeting ~= nil then
                targeting[field] = value
            end
        end,
    }
end

Block.RegisterBehaviorBlock{
    id = "ability.addtargets",
    family = "step",
    group = "logic",
    label = "Choose more targets",
    desc = "Asks the user to choose more targets, using this block's own targeting settings centred on each current target. The new targets are added to the list or replace it, and later blocks then affect them.",
    sentence = { { slot = "mode" }, " ", { slot = "shape" }, " (up to ", { slot = "count" }, "), distance ", { slot = "range" }, ", from ", { slot = "who" } },
    capitalize = true,
    slots = {
        mode = {
            kind = "choice",
            default = "add",
            options = {
                { id = "add", text = "also target" },
                { id = "replace", text = "instead target" },
            },
        },
        count = { kind = "formula", default = "1", options = {} },
        shape = {
            kind = "choice",
            default = "target",
            options = {
                { id = "target", text = "creatures" },
                { id = "all", text = "creatures in a burst" },
                { id = "cube", text = "creatures in a cube" },
                { id = "line", text = "creatures in a line" },
                { id = "self", text = "the one choosing" },
            },
        },
        range = { kind = "formula", default = "5", options = {} },
        who = Block.WhoSlot(),
    },
    fits = { "step" },
    order = 85,
    claims = { "ActivatedAbilityAddNewTargetsBehavior" },
    --the targeting inside must be a plain shape with no steps of its own.
    accept = function(behavior)
        local targeting = _targeting(behavior)
        if targeting == nil then
            return false
        end
        local steps = Block.FieldValue(targeting, "behaviors")
        return ADD_TARGET_SHAPES[Block.FieldValue(targeting, "targetType") or "target"] == true
            and (steps == nil or #steps == 0)
    end,
    new = function()
        local targetingAbility = ActivatedAbility.Create()
        targetingAbility.name = "Choose Additional Targets"
        targetingAbility.targetType = "target"
        targetingAbility.range = "5"
        targetingAbility.numTargets = "1"
        targetingAbility.behaviors = {}
        return ActivatedAbilityAddNewTargetsBehavior.new{ targetingAbility = targetingAbility }
    end,
    fields = {
        mode = { field = "targetMode", default = "add" },
        count = _targetingField("numTargets", "1"),
        shape = _targetingField("targetType", "target"),
        range = _targetingField("range", "5"),
        who = Block.WhoField(),
    },
}
