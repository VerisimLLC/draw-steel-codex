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

--------------------------------------------------------------------------------
-- Flood Map: the lizardfolk's Flood the Shores. Raises the map's water level
-- (WATER_LEVEL_REFERENCE.md) for the rest of the combat round, then puts the
-- previous water back. While any object of the "keep open" asset is on the map
-- (the lizardfolk's Water Pit), the water stays for another round.
--
-- The level is the ground most creatures on the caster's floor stand on, plus
-- `depth` tiles (0.5 = waist-high: shallow water, difficult terrain for
-- creatures without a swim speed; lower ground floods deeper). A water zone
-- limit is cleared, so the whole floor floods.
--
-- The flood is remembered in the per-map setting "map:flood":
--   { previous = <water record copy, or false for none>, queueGuid, round }
-- The elected map host (LiveEncounter.IsElectedMapHost) drains it once the round ends.
-- Out of combat there is no round to time it against, so the ability does nothing.
--------------------------------------------------------------------------------

--- @class ActivatedAbilityFloodMapBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityFloodMapBehavior
--- @field depth number Water depth in tiles over the ground most creatures stand on.
--- @field keepOpenObject string Object asset id that keeps the water from draining while one is on the map ("" for none).
--- @field removeEffect string Ongoing effect id taken off every creature when the water drains ("" for none).
ActivatedAbilityFloodMapBehavior = RegisterGameType("ActivatedAbilityFloodMapBehavior", "ActivatedAbilityBehavior")

ActivatedAbilityFloodMapBehavior.summary = 'Flood Map'
ActivatedAbilityFloodMapBehavior.depth = 0.5
ActivatedAbilityFloodMapBehavior.keepOpenObject = ""
ActivatedAbilityFloodMapBehavior.removeEffect = ""

ActivatedAbility.RegisterType
{
    id = 'flood_map',
    text = 'Flood Map',
    createBehavior = function()
        return ActivatedAbilityFloodMapBehavior.new{
        }
    end
}

setting{
    id = "map:flood",
    description = "Map Flood",
    storage = "map",
    default = false,
}

function ActivatedAbilityFloodMapBehavior:SummarizeBehavior(ability, creatureLookup)
    return "Flood the map until the end of the round"
end

--- The ground (bed) altitude most creatures on this floor stand on.
--- @param casterToken CharacterToken
--- @return number
local function TypicalGroundAltitude(casterToken)
    local floor = game.GetFloor(casterToken.floorid)
    local heights = {}
    for _, tok in ipairs(dmhub.allTokens) do
        if tok.valid and tok.floorid == casterToken.floorid then
            local h = tok.loc.withGroundAltitude.altitude
            if floor ~= nil then
                local ok, bed = pcall(function() return floor:GetBedAltitudeAtLoc(tok.loc) end)
                if ok and type(bed) == "number" then
                    h = bed
                end
            end
            heights[#heights+1] = h
        end
    end
    if #heights == 0 then
        return casterToken.loc.withGroundAltitude.altitude
    end
    table.sort(heights)
    return heights[math.floor((#heights + 1) / 2)]
end

--- True while an object with this asset id is on the current map.
--- @param assetid string
--- @return boolean
function ActivatedAbilityFloodMapBehavior.ObjectOnMap(assetid)
    if assetid == nil or assetid == "" or game.currentMap == nil then
        return false
    end
    for _, floor in ipairs(game.currentMap.floors) do
        for _, obj in pairs(floor.objects) do
            if obj.valid and obj.assetid == assetid then
                return true
            end
        end
    end
    return false
end

function ActivatedAbilityFloodMapBehavior:Cast(ability, casterToken, targets, options)
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden or game.currentMap == nil then
        return
    end

    local flood = dmhub.GetSettingValue("map:flood")
    local previous
    if type(flood) == "table" and flood.queueGuid == tostring(q:try_get("guid")) then
        --still flooded from an earlier cast: keep the water it will drain back to.
        previous = flood.previous
    else
        local water = game.currentMap.water
        previous = water ~= nil and DeepCopy(water) or false
    end

    local level = math.floor(TypicalGroundAltitude(casterToken)) + (tonumber(self.depth) or 0.5)
    local current = game.currentMap:GetWaterLevel()
    if current ~= nil and current > level then
        level = current
    end

    game.currentMap:SetWaterLevel(level, { floor = casterToken.floorid })
    local water = game.currentMap.water
    if water ~= nil and (water.zone or "") ~= "" then
        game.currentMap.water = { zone = "" }
    end

    dmhub.SetSettingValue("map:flood", {
        previous = previous,
        queueGuid = tostring(q:try_get("guid")),
        round = q.round or 0,
        keepOpenObject = self.keepOpenObject,
        removeEffect = self.removeEffect,
    })
end

--- Drain an expired flood. Run by the elected host of the current map.
function ActivatedAbilityFloodMapBehavior.Tick()
    local mapid = game.currentMapId
    if mapid == nil or mapid == "" or game.currentMap == nil then
        return
    end
    local flood = dmhub.GetSettingValue("map:flood")
    --the combat host election (MapScript's only works while a map script runs).
    if type(flood) ~= "table" or LiveEncounter == nil or not LiveEncounter.IsElectedMapHost() then
        return
    end

    local q = dmhub.initiativeQueue
    local sameCombat = false
    local round = 0
    if q ~= nil and (not q.hidden) and tostring(q:try_get("guid")) == flood.queueGuid then
        sameCombat = true
        round = q.round or 0
    end
    if sameCombat and round <= (flood.round or 0) then
        return
    end

    if sameCombat and ActivatedAbilityFloodMapBehavior.ObjectOnMap(flood.keepOpenObject) then
        --a pit is still open: the water stays another round.
        local kept = DeepCopy(flood)
        kept.round = round
        dmhub.SetSettingValue("map:flood", kept)
        return
    end

    if flood.previous then
        game.currentMap.water = DeepCopy(flood.previous)
    else
        game.currentMap.water = nil
    end
    dmhub.SetSettingValue("map:flood", false)

    --the effect that lasts as long as the water (the lizardfolk's edge) goes with it.
    local effectid = flood.removeEffect
    if type(effectid) == "string" and effectid ~= "" then
        for _, tok in ipairs(dmhub.allTokens) do
            local has = false
            if tok.valid and tok.properties ~= nil then
                for _, cond in ipairs(tok.properties:ActiveOngoingEffects(true)) do
                    if cond.ongoingEffectid == effectid then
                        has = true
                    end
                end
            end
            if has then
                tok:ModifyProperties{
                    description = "Flood drains",
                    execute = function()
                        tok.properties:RemoveOngoingEffect(effectid)
                    end,
                }
            end
        end
    end
end

local function ScheduleFloodDriver()
    dmhub.Schedule(1, function()
        if mod.unloaded then
            return
        end
        local ok, err = pcall(ActivatedAbilityFloodMapBehavior.Tick)
        if not ok then
            print("FLOOD:: drain failed:", err)
        end
        ScheduleFloodDriver()
    end)
end

ScheduleFloodDriver()

function ActivatedAbilityFloodMapBehavior:EditorItems(parentPanel)
    local result = {}

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Depth:",
        },
        gui.Input{
            classes = {"formInput"},
            text = tostring(self.depth),
            change = function(element)
                self.depth = tonumber(element.text) or 0.5
                element.text = tostring(self.depth)
            end,
        },
    }

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Kept by object:",
        },
        gui.Input{
            classes = {"formInput"},
            text = self.keepOpenObject,
            hover = gui.Tooltip("Object asset id. While one is on the map, the water does not drain."),
            change = function(element)
                self.keepOpenObject = element.text
            end,
        },
    }

    return result
end
