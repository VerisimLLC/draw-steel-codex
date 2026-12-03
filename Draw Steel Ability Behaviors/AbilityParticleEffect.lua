local mod = dmhub.GetModLoading()

--Particle Effect: plays a ParticleEffects recipe (a geyser, burning ground...) over
--squares of the map for a few seconds, for everyone on the map. Particle systems are
--client-local, so the cast sends the squares to the other clients and each one plays
--the effect itself (ParticleEffects.Burst). It changes nothing in the game.
--
--Which squares, set by `location`:
--  "caster"  - the squares the caster occupies, filled out to their bounding box (an
--              object's footprint can miss a corner square of its art).
--  "targets" - the squares of each target (a creature's squares, or a chosen square).

--- @class ActivatedAbilityParticleEffectBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityParticleEffectBehavior
--- @field effect string ParticleEffects recipe id. Empty = the behavior does nothing.
--- @field duration number Seconds the effect keeps emitting before it dies down.
--- @field location "caster"|"targets" Which squares the effect covers.
ActivatedAbilityParticleEffectBehavior = RegisterGameType("ActivatedAbilityParticleEffectBehavior", "ActivatedAbilityBehavior")

ActivatedAbilityParticleEffectBehavior.summary = 'Particle Effect'
ActivatedAbilityParticleEffectBehavior.effect = ""
ActivatedAbilityParticleEffectBehavior.duration = 3
ActivatedAbilityParticleEffectBehavior.location = "caster"

ActivatedAbility.RegisterType
{
    id = 'particle_effect',
    text = 'Particle Effect',
    createBehavior = function()
        return ActivatedAbilityParticleEffectBehavior.new{
        }
    end
}

local REMOTE_EVENT = "abilityParticleEffect"

--Plays an effect sent by a cast: info = {mapid, effect, duration, locs = {{x, y, floor}}}.
--- @param info table
local function PlayEffect(info)
    if info.mapid ~= game.currentMapId then
        return
    end
    local locs = {}
    for _,entry in ipairs(info.locs or {}) do
        locs[#locs+1] = core.Loc{ x = entry.x, y = entry.y, floorIndex = entry.floor }
    end
    if #locs == 0 then
        return
    end
    ParticleEffects.Burst(info.effect, { locs = locs }, tonumber(info.duration) or 3)
end

dmhub.RegisterRemoteEvent(REMOTE_EVENT, function(info)
    if mod.unloaded or type(info) ~= "table" or type(info.effect) ~= "string" then
        return
    end
    PlayEffect(info)
end)

function ActivatedAbilityParticleEffectBehavior:SummarizeBehavior(ability, creatureLookup)
    local recipe = ParticleEffects.recipes[self.effect]
    if recipe == nil then
        return "Particle Effect"
    end
    return string.format("Particle Effect: %s", recipe.name)
end

--The squares the effect covers, as {x, y, floor} entries ready to send.
--- @param casterToken CharacterToken
--- @param targets table
--- @return {x: number, y: number, floor: number}[]
function ActivatedAbilityParticleEffectBehavior:EffectSquares(casterToken, targets)
    local result = {}
    local seen = {}
    local function Add(x, y, floor)
        local key = string.format("%d,%d,%d", x, y, floor)
        if seen[key] == nil then
            seen[key] = true
            result[#result+1] = { x = x, y = y, floor = floor }
        end
    end

    if self.location == "targets" then
        for _,target in ipairs(targets or {}) do
            local squares = {}
            if target.token ~= nil and target.token.valid then
                squares = target.token.locsOccupying or {}
            elseif target.loc ~= nil then
                squares = {target.loc}
            end
            for _,loc in ipairs(squares) do
                Add(loc.x, loc.y, loc.floor or 0)
            end
        end
        return result
    end

    if casterToken == nil or not casterToken.valid then
        return result
    end
    local squares = casterToken.locsOccupying or {}
    if #squares == 0 then
        return result
    end
    local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
    for _,loc in ipairs(squares) do
        x1 = math.min(x1, loc.x)
        y1 = math.min(y1, loc.y)
        x2 = math.max(x2, loc.x)
        y2 = math.max(y2, loc.y)
    end
    local floor = squares[1].floor or 0
    for y = y1, y2 do
        for x = x1, x2 do
            Add(x, y, floor)
        end
    end
    return result
end

function ActivatedAbilityParticleEffectBehavior:Cast(ability, casterToken, targets, options)
    if ParticleEffects.recipes[self.effect] == nil then
        return
    end
    local locs = self:EffectSquares(casterToken, targets)
    if #locs == 0 then
        return
    end

    local info = {
        mapid = game.currentMapId,
        effect = self.effect,
        duration = self.duration,
        locs = locs,
    }
    dmhub.BroadcastRemoteEvent(REMOTE_EVENT, dmhub.GenerateGuid(), info, true)
    PlayEffect(info)
end

function ActivatedAbilityParticleEffectBehavior:EditorItems(parentPanel)
    local result = {}

    local effectOptions = {
        { id = "", text = "None" },
    }
    for id, recipe in pairs(ParticleEffects.recipes) do
        effectOptions[#effectOptions+1] = { id = id, text = recipe.name }
    end

    result[#result+1] = gui.Panel {
        classes = { "formPanel" },
        gui.Label {
            classes = { "formLabel" },
            text = "Effect:",
        },
        gui.Dropdown {
            idChosen = self.effect,
            sort = true,
            options = effectOptions,
            change = function(element)
                ---@cast element Dropdown
                self.effect = element.idChosen --[[@as string]] -- option ids are ParticleEffects.recipes keys
            end,
        },
    }

    result[#result+1] = gui.Panel {
        classes = { "formPanel" },
        gui.Label {
            classes = { "formLabel" },
            text = "Squares:",
        },
        gui.Dropdown {
            idChosen = self.location,
            options = {
                { id = "caster", text = "Caster" },
                { id = "targets", text = "Targets" },
            },
            change = function(element)
                ---@cast element Dropdown
                self.location = element.idChosen --[[@as "caster"|"targets"]]
            end,
        },
    }

    result[#result+1] = gui.Panel {
        classes = { "formPanel" },
        gui.Label {
            classes = { "formLabel" },
            text = "Duration (s):",
        },
        gui.Input {
            classes = { "formInput" },
            width = 100,
            text = tostring(self.duration),
            characterLimit = 16,
            change = function(element)
                local value = tonumber(element.text)
                if value ~= nil and value > 0 then
                    self.duration = value
                end
                element.text = tostring(self.duration)
            end,
        },
    }

    return result
end
