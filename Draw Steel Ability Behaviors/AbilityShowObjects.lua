local mod = dmhub.GetModLoading()

--Show Hidden Objects: makes hidden map objects (Hide in the object editor, which
--sets the object inactive) appear, for everyone. The objects are picked by a keyword
--on their Core component and must be within `range` squares of the caster. Lets an
--author lay out what something turns into ahead of time -- rubble left by a destroyed
--ritual basin -- and have the object's Destroyed trigger reveal it.

--- @class ActivatedAbilityShowObjectsBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityShowObjectsBehavior
--- @field keyword string Core keyword the hidden objects carry. Empty = the behavior does nothing.
--- @field range number Distance in squares from the caster's centre to an object's centre.
ActivatedAbilityShowObjectsBehavior = RegisterGameType("ActivatedAbilityShowObjectsBehavior", "ActivatedAbilityBehavior")

ActivatedAbilityShowObjectsBehavior.summary = 'Show Hidden Objects'
ActivatedAbilityShowObjectsBehavior.keyword = ""
ActivatedAbilityShowObjectsBehavior.range = 3

ActivatedAbility.RegisterType
{
    id = 'show_objects',
    text = 'Show Hidden Objects',
    createBehavior = function()
        return ActivatedAbilityShowObjectsBehavior.new{
        }
    end
}

function ActivatedAbilityShowObjectsBehavior:SummarizeBehavior(ability, creatureLookup)
    if self.keyword == "" then
        return "Show Hidden Objects"
    end
    return string.format("Show hidden '%s' objects", self.keyword)
end

--True if the placed object's Core component lists the keyword. obj.keywords reads
--the blueprint's keywords, not the ones set on this object, so read the field.
--- @param obj LuaObjectInstance
--- @param keyword string
--- @return boolean
local function ObjectHasKeyword(obj, keyword)
    local found = false
    pcall(function()
        local coreComponent = obj:GetComponent("Core")
        for _,field in ipairs(coreComponent.fields) do
            if field.id == "keywords" and table.contains(field.currentValue or {}, keyword) then
                found = true
            end
        end
    end)
    return found
end

function ActivatedAbilityShowObjectsBehavior:Cast(ability, casterToken, targets, options)
    if self.keyword == "" or casterToken == nil or not casterToken.valid then
        return
    end

    local floor = nil
    for _,f in ipairs(game.currentMap.floors) do
        if f.floorid == casterToken.floorid then
            floor = f
        end
    end
    if floor == nil then
        return
    end

    local center = casterToken.pos
    local hidden = {}
    for _,obj in pairs(floor.objects) do
        if obj.inactive and ObjectHasKeyword(obj, self.keyword) then
            local dx = obj.x - center.x
            local dy = obj.y - center.y
            if math.sqrt(dx*dx + dy*dy) <= self.range then
                hidden[#hidden+1] = obj
            end
        end
    end
    if #hidden == 0 then
        return
    end

    --map objects are map data. On a player host the triggering client may not
    --otherwise hold the right to change them.
    ElevateToHostPermissions()
    local ok, err = pcall(function()
        for _,obj in ipairs(hidden) do
            obj.inactive = false
            obj:Upload()
        end
    end)
    DropHostPermissions()

    if not ok then
        dmhub.CloudError("Show Hidden Objects failed: " .. tostring(err))
    end
end

function ActivatedAbilityShowObjectsBehavior:EditorItems(parentPanel)
    local result = {}

    result[#result+1] = gui.Panel {
        classes = { "formPanel" },
        gui.Label {
            classes = { "formLabel" },
            text = "Keyword:",
        },
        gui.Input {
            classes = { "formInput" },
            width = 200,
            text = self.keyword,
            characterLimit = 64,
            change = function(element)
                self.keyword = element.text
            end,
        },
    }

    result[#result+1] = gui.Panel {
        classes = { "formPanel" },
        gui.Label {
            classes = { "formLabel" },
            text = "Range:",
        },
        gui.Input {
            classes = { "formInput" },
            width = 100,
            text = tostring(self.range),
            characterLimit = 16,
            change = function(element)
                local value = tonumber(element.text)
                if value ~= nil and value >= 0 then
                    self.range = value
                end
                element.text = tostring(self.range)
            end,
        },
    }

    return result
end
