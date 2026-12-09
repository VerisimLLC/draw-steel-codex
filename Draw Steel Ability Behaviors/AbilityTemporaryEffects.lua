local mod = dmhub.GetModLoading()


--- @class ActivatedAbilityApplyAbilityDurationEffect: ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityApplyAbilityDurationEffect
--- @field momentaryEffect CharacterOngoingEffect The effect applied to each target for the ability's duration.
ActivatedAbilityApplyAbilityDurationEffect = RegisterGameType("ActivatedAbilityApplyAbilityDurationEffect", "ActivatedAbilityBehavior")

ActivatedAbility.RegisterType
{
	id = 'temporary_effect',
	text = 'Ability Duration Effect',
	createBehavior = function()
		return ActivatedAbilityApplyAbilityDurationEffect.new{
			name = "Ability Duration Effect",
			momentaryEffect = CharacterOngoingEffect.Create{}
		}
	end
}

ActivatedAbilityApplyAbilityDurationEffect.lingerTime = 0
ActivatedAbilityApplyAbilityDurationEffect.instant = true
ActivatedAbilityApplyAbilityDurationEffect.summary = 'Ability Duration Effect'

function ActivatedAbilityApplyAbilityDurationEffect:SummarizeBehavior(ability, creatureLookup)
    return "Apply Ability Duration Effect"
end

--Evaluate this behavior's filterTarget (a per-behavior condition gate) against the
--caster, with the supplied symbols (e.g. the selected `mode`) in scope. Returns true
--if there is no gate, or the gate currently evaluates truthy. Used by the instant
--"apply on casting" path so the effect is mode-aware.
function ActivatedAbilityApplyAbilityDurationEffect:CastingFilterPasses(casterToken, symbols)
    local filterTarget = self:try_get("filterTarget", "")
    if type(filterTarget) ~= "string" then
        filterTarget = tostring(filterTarget)
    end
    if trim(filterTarget) == "" then
        return true
    end

    --the gate is normally written against a `target`; for the caster-applied
    --instant effect the caster is both caster and target.
    local syms = {}
    for k,v in pairs(symbols or {}) do
        syms[k] = v
    end
    syms.target = casterToken.properties

    return GoblinScriptTrue(ExecuteGoblinScript(filterTarget, casterToken.properties:LookupSymbol(syms), 1, "Ability Duration Effect filter"))
end

--If this effect applies to the caster then this is a way to out-of-line apply it, so
--we can apply it while still preparing to cast and get the effect.
--`symbols` (optional) carries the current casting symbols, notably `mode`, so the
--filterTarget gate can be mode-aware.
function ActivatedAbilityApplyAbilityDurationEffect:ApplyOnCasting(casterToken, symbols)
    if self.applyto == "caster" or self.applyto == "caster_including_squad" then
        if not self:CastingFilterPasses(casterToken, symbols) then
            return nil
        end
        print("ApplyTo:: Applying effect")
        local result = casterToken.properties:ApplyTemporaryEffect(self.momentaryEffect)
        if result and result.cancel then
            game.Refresh{
                tokens = {[casterToken.charid] = true},
            }
            return function()
                if self.lingerTime > 0 then
                    dmhub.Schedule(math.min(self.lingerTime, 10), function()
                    print("ApplyTo:: Cancel")
                        result.cancel()
                        game.Refresh{
                            tokens = {[casterToken.charid] = true},
                        }
                    end)
                    return
                end
                    print("ApplyTo:: Cancel")
                result.cancel()
                game.Refresh{
                    tokens = {[casterToken.charid] = true},
                }
            end
        end
    end
end

function ActivatedAbilityApplyAbilityDurationEffect:Cast(ability, casterToken, targets, options)
    --The strain pre-pass (ActivatedAbility's "Strained During Ability") is not a use of the
    --ability, so it leaves paying to the ability's own behaviors: a prompt the player skips
    --must stay free.
    if not self:try_get("_tmp_noCommit", false) then
        ability:CommitToPaying(casterToken, options)
    end

        print("ApplyTo:: Applying effect to", #targets)
    local tokenids = {}
    local targetCreatures = {}
	for i,target in ipairs(targets) do
		local targetCreature = target.token.properties
        tokenids[target.token.charid] = true
        targetCreatures[#targetCreatures+1] = targetCreature
		self.momentaryEffect.iconid = ability.iconid
		self.momentaryEffect.display = ability.display
		targetCreature:ApplyTemporaryEffect(self.momentaryEffect)
	end

    --When the ability ends we purge EVERY copy of the effect from these targets,
    --rather than cancelling just the one slot this call added. A triggered
    --ability whose behaviors mix instant and non-instant runs this Cast twice per
    --fire, and the first run's options table -- which holds that run's cancel --
    --is thrown away, so a single-slot cancel leaves a copy applied permanently.
    --Purging by effect cleans up after both runs from whichever handler survives.
    local effect = self.momentaryEffect
    local lingerTime = self.lingerTime
    local holdUntilCastsComplete = options.holdDurationEffects == true
    options.OnFinishCastHandlers = options.OnFinishCastHandlers or {}
    options.OnFinishCastHandlers[#options.OnFinishCastHandlers+1] = function()
        local function purge()
            print("ApplyTo:: Cancel")
            for _,targetCreature in ipairs(targetCreatures) do
                targetCreature:PurgeTemporaryEffect(effect)
            end
            game.Refresh{
                tokens = tokenids,
            }
        end

        if lingerTime > 0 then
            dmhub.Schedule(math.min(lingerTime,10), purge)
            return
        end

        --A power roll trigger's "trigger before" ability finishes before the roll
        --it answers lands, so its effect (e.g. ignore the roll's effects) waits
        --for the casts involving the caster to finish. Temporary effects are local
        --to this machine, so this only covers a roll cast on the same machine.
        if holdUntilCastsComplete and casterToken ~= nil and casterToken.valid then
            ActivatedAbility.RunWhenCastsComplete(purge, {involving = casterToken})
            return
        end

        purge()
    end

    game.Refresh{
        tokens = tokenids,
    }
end

function ActivatedAbilityApplyAbilityDurationEffect:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)
	self:MomentaryEffectEditor(parentPanel, result)
	return result
end
--Block Editor block (DMHub Utils/BlockBehaviors.lua): shows the effect's name;
--its modifiers and timing are kept as saved.
Block.RegisterBehaviorBlock{
    id = "ability.durationeffect",
    family = "step",
    group = "effects",
    label = "While this ability resolves",
    desc = "A temporary effect that lasts only while this ability resolves: ignore cover, an edge on this roll...",
    sentence = { "Until the ability ends, ", { slot = "who" }, " have ", { slot = "name" } },
    slots = {
        who = Block.WhoSlot(),
        name = { kind = "text", default = "", empty = "an effect" },
    },
    fits = { "step" },
    order = 65,
    claims = { "ActivatedAbilityApplyAbilityDurationEffect" },
    accept = function(behavior)
        return type(rawget(behavior, "momentaryEffect")) == "table"
    end,
    fields = {
        who = Block.WhoField(),
        name = {
            read = function(behavior)
                return rawget(rawget(behavior, "momentaryEffect"), "name")
            end,
            write = function(behavior, value)
                behavior.momentaryEffect.name = value
            end,
            default = "",
        },
    },
}
