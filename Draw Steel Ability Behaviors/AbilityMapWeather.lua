local mod = dmhub.GetModLoading()

--Map Weather: an ability that changes the weather on the map for a while, e.g.
--the angulotls' Rainfall bringing rain until the end of the round. It attaches
--one of the weather Map Scripts (MapWeather.lua, tagged "weather") to the
--current map as a temporary record that expires at the end of the round or of
--the combat (MapScript.RecordExpired). Weather is visual only, and stays out
--of Sheltered and Covered From Sky zones (their zone scripts mask it).
--
--Out of combat there is no round to time it against, so it does nothing. If
--the map already has that weather for good, it is left alone; if an earlier
--cast's weather is still up, its time is extended instead of adding a second.

--- @class ActivatedAbilityMapWeatherBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityMapWeatherBehavior
--- @field weather string Id of the weather Map Script to attach (a "builtin:weather-*" id or a library Map Script tagged "weather").
--- @field duration "endround"|"eoe" How long the weather lasts: until the end of the current round, or until the end of the combat.
ActivatedAbilityMapWeatherBehavior = RegisterGameType("ActivatedAbilityMapWeatherBehavior", "ActivatedAbilityBehavior")

ActivatedAbilityMapWeatherBehavior.summary = 'Map Weather'
ActivatedAbilityMapWeatherBehavior.weather = "builtin:weather-rain"
ActivatedAbilityMapWeatherBehavior.duration = "endround"

ActivatedAbility.RegisterType
{
    id = 'map_weather',
    text = 'Map Weather',
    createBehavior = function()
        return ActivatedAbilityMapWeatherBehavior.new{
        }
    end
}

local function WeatherName(scriptid)
    local options = {}
    MapScript.FillPickerOptions(options, "weather")
    for _,option in ipairs(options) do
        if option.id == scriptid then
            return option.text
        end
    end
    return nil
end

function ActivatedAbilityMapWeatherBehavior:SummarizeBehavior(ability, creatureLookup)
    local name = WeatherName(self.weather) or "(no weather)"
    if self.duration == "eoe" then
        return string.format("%s until the end of the encounter", name)
    end
    return string.format("%s until the end of the round", name)
end

--The later of two expiry stamps from the same combat: no round = the end of
--the combat, which is later than any round.
local function LaterExpiry(a, b)
    if type(a) ~= "table" or tostring(a.queueGuid) ~= tostring(b.queueGuid) then
        return b
    end
    if a.round == nil or b.round == nil then
        return { queueGuid = b.queueGuid }
    end
    if a.round >= b.round then
        return a
    end
    return b
end

--- Puts the weather on the current map until it expires. Returns true when
--- the map's records changed.
--- @return boolean
function ActivatedAbilityMapWeatherBehavior:AttachWeather()
    local scriptid = self.weather
    if scriptid == nil or scriptid == "" or game.currentMap == nil then
        return false
    end
    local expires = MapScript.CombatExpiry(self.duration)
    if expires == nil then
        return false
    end

    --drop records already past their time while we are rewriting the list.
    local records = {}
    for _,rec in ipairs(MapScript.GetAttachedRecords()) do
        if not MapScript.RecordExpired(rec) then
            records[#records+1] = DeepCopy(rec)
        end
    end

    for _,rec in ipairs(records) do
        if rec.scriptid == scriptid then
            if type(rec.expires) ~= "table" then
                --the map has this weather for good already.
                return false
            end
            rec.expires = LaterExpiry(rec.expires, expires)
            MapScript.SetAttachedRecords(records)
            return true
        end
    end

    local rec = MapScript.CreateRecordFromLibrary(scriptid)
    rec.expires = expires
    records[#records+1] = rec
    MapScript.SetAttachedRecords(records)
    return true
end

function ActivatedAbilityMapWeatherBehavior:Cast(ability, casterToken, targets, options)
    local ok, err = pcall(function() self:AttachWeather() end)
    if not ok then
        dmhub.CloudError("Map Weather failed: " .. tostring(err))
    end
end

function ActivatedAbilityMapWeatherBehavior:EditorItems(parentPanel)
    local result = {}

    local weatherOptions = {}
    MapScript.FillPickerOptions(weatherOptions, "weather")

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Weather:",
        },
        gui.Dropdown{
            classes = {"formDropdown"},
            options = weatherOptions,
            idChosen = self.weather,
            textDefault = "Choose weather...",
            change = function(element)
                ---@cast element Dropdown
                self.weather = element.idChosen --[[@as string]]
            end,
        },
    }

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Lasts:",
        },
        gui.Dropdown{
            classes = {"formDropdown"},
            options = {
                { id = "endround", text = "End of Round" },
                { id = "eoe", text = "End of Encounter" },
            },
            idChosen = self.duration,
            change = function(element)
                ---@cast element Dropdown
                self.duration = element.idChosen --[[@as "endround"|"eoe"]]
            end,
        },
    }

    return result
end
