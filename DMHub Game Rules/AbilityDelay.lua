local mod = dmhub.GetModLoading()

--- @class ActivatedAbilityDelayBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityDelayBehavior
--- @field summary string Short label shown in behavior lists.
--- @field delay number|string|table Delay in seconds before the next behavior fires.
ActivatedAbilityDelayBehavior = RegisterGameType("ActivatedAbilityDelayBehavior", "ActivatedAbilityBehavior")

ActivatedAbilityDelayBehavior.summary = 'Delay'
ActivatedAbilityDelayBehavior.delay = 1

ActivatedAbility.RegisterType
{
	id = 'delay',
	text = 'Delay',
	createBehavior = function()
		return ActivatedAbilityDelayBehavior.new{
		}
	end
}

function ActivatedAbilityDelayBehavior:Cast(ability, casterToken, targets, options)
    local delay = ExecuteGoblinScript(self.delay, casterToken.properties:LookupSymbol(options.symbols), string.format("Delay for %s", ability.name))
    print("DELAY:: EXECUTE DELAY:", delay, "for ability", ability.name, "by", dmhub.DescribeToken(casterToken)) --- IGNORE ---
    if delay > 60 then
        delay = 60
    end

    local endTime = dmhub.Time() + delay
    while dmhub.Time() < endTime do
        print("DELAY:: WAITING...")
        coroutine.yield(0.1)
    end

        print("DELAY:: PROCEED...")
    if self:try_get("proceedCondition", "") ~= "" then
        --Bounded wait: a stale blocker must not park this cast forever. The
        --Monster Death rule waits here on "Cannot be Removed = 0", and a
        --"Cannot Be Removed" effect leaked by a canceled invoke (e.g. Dread
        --March) used to block the dead creature's removal permanently --
        --creaturedeath only fires on the alive->dead transition, so there is
        --no retry. After the cap we proceed rather than abandon the cast.
        local proceedDeadline = dmhub.Time() + 120
        while true do
            --The caster can be despawned by another client (or another cast)
            --while we wait; its .properties goes nil and the condition can no
            --longer be evaluated (report 25KUGPFC crashed here).
            if not casterToken.valid or casterToken.properties == nil then
                print("DELAY:: caster gone while waiting on proceed condition, proceeding")
                break
            end
            if GoblinScriptTrue(ExecuteGoblinScript(self.proceedCondition, casterToken.properties:LookupSymbol(options.symbols), "Proceed condition")) then
                break
            end
            if dmhub.Time() > proceedDeadline then
                print("DELAY:: proceed condition still false after 120s, proceeding anyway")
                break
            end
            coroutine.yield(0.1)
        end
    end
end

function ActivatedAbilityDelayBehavior:EditorItems(parentPanel)
    local result = {}

    result[#result+1] = gui.Panel{
        classes = "formPanel",
        gui.Label{
            classes = "formLabel",
            text = "Delay:",
        },

        gui.GoblinScriptInput{
            value = self.delay,
            events = {
                change = function(element)
                    self.delay = element.value
                end,
            },
        }
    }

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Proceed Condition:",
        },
        gui.GoblinScriptInput{
            value = self:try_get("proceedCondition", ""),
            events = {
                change = function(element)
                    self.proceedCondition = element.value
                end,
            },
        }
    }

    return result
end

--Block Editor block (DMHub Utils/BlockBehaviors.lua): a pause between steps, so
--an animation or another cast can finish. Its wait-until condition is kept as saved.
Block.RegisterBehaviorBlock{
    id = "ability.delay",
    family = "step",
    group = "logic",
    label = "Wait",
    desc = "Pauses the ability for a number of seconds (60 at most) before the next block.",
    sentence = { "Wait ", { slot = "delay" }, " seconds" },
    slots = { delay = { kind = "formula", style = "formula", default = "1", options = {} } },
    fits = { "step" },
    order = 82,
    claims = { "ActivatedAbilityDelayBehavior" },
    --a wait until something happens is not just seconds.
    accept = function(behavior)
        local proceed = Block.FieldValue(behavior, "proceedCondition")
        local delay = Block.FieldValue(behavior, "delay")
        return (proceed == nil or proceed == "") and (type(delay) == "number" or type(delay) == "string")
    end,
    fields = {
        delay = {
            read = function(behavior)
                local delay = Block.FieldValue(behavior, "delay")
                return delay ~= nil and tostring(delay) or "1"
            end,
            write = function(behavior, value)
                ---@cast behavior ActivatedAbilityDelayBehavior
                behavior.delay = tonumber(value) or value
            end,
        },
    },
}
