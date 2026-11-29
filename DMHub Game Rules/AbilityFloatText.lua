local mod = dmhub.GetModLoading()

--- @class ActivatedAbilityFloatTextBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityFloatTextBehavior
--- @field summary string Short label shown in behavior lists.
ActivatedAbilityFloatTextBehavior = RegisterGameType("ActivatedAbilityFloatTextBehavior", "ActivatedAbilityBehavior")

ActivatedAbilityFloatTextBehavior.summary = 'Float Text'

ActivatedAbility.RegisterType
{
    id = "floattext",
    text = "Float Text",
    canHaveDC = false,
    createBehavior = function()
        return ActivatedAbilityFloatTextBehavior.new{
            text = "Text",
            color = "#ffffffff",
        }
    end,
}

function ActivatedAbilityFloatTextBehavior:SummarizeBehavior(ability, creatureLookup)
    return "Float Text"
end

function ActivatedAbilityFloatTextBehavior:Cast(ability, casterToken, targets, options)
    print("CAST:: FLOAT", #targets)
    for _,target in ipairs(targets) do
        if target.token ~= nil then
            local text = StringInterpolateGoblinScript(self.text, GenerateSymbols(casterToken.properties, options.symbols))
            target.token:ModifyProperties{
                description = "Float text",
                undoable = false,
                execute = function()
                    target.token.properties:FloatLabel(text, self.color)
                end,
            }
        end
    end
end

function ActivatedAbilityFloatTextBehavior:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Text:",
        },
        gui.Input{
            classes = {"formInput"},
            text = self.text,
            change = function(element)
                self.text = element.text
            end,
        },
    }

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Color:",
        },
        gui.ColorPicker{
            width = 16,
            height = 16,
            halign = "left",
            value = self.color,
            change = function(element)
                self.color = element.value
            end,
        },
    }

	return result
end
--Block Editor block (DMHub Utils/BlockBehaviors.lua); the colour is kept as saved.
Block.RegisterBehaviorBlock{
    id = "ability.floattext",
    family = "step",
    group = "display",
    label = "Float text",
    desc = "Words that appear over a creature on the map, such as TAUNTED!",
    sentence = { "Show ", { slot = "text" }, " over ", { slot = "who" } },
    slots = {
        text = { kind = "text", default = "" },
        who = Block.WhoSlot(),
    },
    fits = { "step" },
    order = 230,
    claims = { "ActivatedAbilityFloatTextBehavior" },
    fields = {
        text = { field = "text", default = "" },
        who = Block.WhoField(),
    },
}
