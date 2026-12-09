local mod = dmhub.GetModLoading()

--Phone maps: the phone's map page draws the map the way DMHub does (art, props,
--particles, terrain heights) with the web map renderer, under its own live layer
--of tokens, fog and targeting. The Director's (or host's) copy exports the map a
--phone hero stands on (map:ExportWebScene, player audience, no tokens) and
--uploads it to the game server's /m/<id>, the same store EncounterReplay's web
--maps use; the phone reads the id from this document. A phone with no scene for
--its map draws its own flat map, as before.
--
--Document (this mod's):
--  phoneMaps  mapid -> { scene, url, at }: scene is the /m/ id, url the page the
--             server answered with (the phone takes the server from it, and only
--             from a known one), at when it was last uploaded.
--
--Only the current map can be exported, so a phone hero on another map gets the
--last scene uploaded for it, or none.
--Design: draw-steel-companion docs/superpowers/specs/2026-12-07-phone-web-map-design.md

PhoneMaps = {}

local DOC_MAPS = "phoneMaps"
local DOC_PRESENCE = "phonePresence"
--the map the Director has open, { map = mapid }: the companion's Director map opens it first.
local DOC_DIRECTOR = "phoneDirector"

--A phone counts as present while its heartbeat (every 15s) is this fresh.
local PRESENCE_FRESH_MS = 45000
--At most one export per this many seconds (an export walks the whole map).
local EXPORT_SECONDS = 8
--A changed map is sent again at most this often (each upload counts against the
--Director's upload quota).
local UPLOAD_MIN_MS = 20000
--Image copies sent at once.
local PIC_UPLOADS = 3

if CreatureCache ~= nil and CreatureCache.RegisterRulesNeutralDocument ~= nil then
    CreatureCache.RegisterRulesNeutralDocument(DOC_MAPS)
end

local function NowMs()
    return dmhub.serverTimeMilliseconds
end

--mapid -> { sceneid, compare, uploading, lastUpload }
local g_maps = {}
--shared picture key -> "checking" | "making" | "uploading" | "done" | "failed"
local g_pics = {}
local g_picBusy = 0
local g_lastExport = -math.huge

--- FNV-1a 64 of the text, as 16 hex digits. Must match picKey in the server's
--- cloudflare-game-server/src/pic-key.ts (and EncounterReplay's PicKey).
--- @param descriptor string
--- @return string
local function PicKey(descriptor)
    local h = 0xcbf29ce484222325
    for i = 1, #descriptor do
        h = h ~ string.byte(descriptor, i)
        h = h * 0x100000001b3
    end
    return string.format("%016x", h)
end

--- A new /m/ id: 32 lower-case hex characters, the only secret the link has.
--- @return string
local function NewSceneId()
    return string.lower((string.gsub(dmhub.GenerateGuid(), "-", "")))
end

--- Is a phone showing a hero who stands on this map?
--- @param mapid string
--- @return boolean
local function PhoneHeroOnMap(mapid)
    local presence = mod:GetDocumentSnapshot(DOC_PRESENCE).data or {}
    local now = NowMs()
    for uid, entry in pairs(presence) do
        local charid = type(entry) == "table" and entry.charid or nil
        local at = type(entry) == "table" and tonumber(entry.at) or nil
        if type(charid) == "string" and at ~= nil and math.abs(now - at) < PRESENCE_FRESH_MS then
            local token = dmhub.GetTokenById(charid)
            if token ~= nil and token.valid and token.mapid == mapid
                    and PhoneRolls ~= nil and PhoneRolls.PhonePlayerFor(token.properties) == uid then
                return true
            end
        end
    end
    return false
end

--- Sends the scaled copies of a scene's images the server lacks, as shared
--- pictures (the /m/ image route looks there first). An image the server never
--- gets is served at its original size instead.
--- @param images table<string, {id: string, w: number, h: number, px: nil|number}>
local function SendPics(images)
    local jobs = {}
    local keys = {}
    for _, img in pairs(images or {}) do
        local px = tonumber(img.px)
        if type(img.id) == "string" and px ~= nil and px > 0 then
            local key = PicKey(string.format("v1|map|%s|%d", img.id, math.floor(px)))
            if g_pics[key] == nil then
                g_pics[key] = "checking"
                jobs[key] = { id = img.id, sw = tonumber(img.w) or px, sh = tonumber(img.h) or px, px = px }
                keys[#keys + 1] = key
            end
        end
    end
    if #keys == 0 then
        return
    end

    local queue = {}
    local function Pump()
        while g_picBusy < PIC_UPLOADS and #queue > 0 do
            local key = table.remove(queue, 1)
            local job = jobs[key]
            g_picBusy = g_picBusy + 1
            g_pics[key] = "making"
            local function Finish(state)
                g_picBusy = g_picBusy - 1
                g_pics[key] = state
                if not mod.unloaded then
                    Pump()
                end
            end
            local scale = job.px / math.max(job.sw, job.sh, 1)
            local ok = pcall(function()
                assets:ResizeCachedImageAsync{
                    imageid = "md5:" .. job.id,
                    width = math.max(1, math.floor(job.sw * scale)),
                    height = math.max(1, math.floor(job.sh * scale)),
                    done = function(pic)
                        if pic == nil or mod.unloaded then
                            Finish("failed")
                            return
                        end
                        g_pics[key] = "uploading"
                        net.GameServerRequest{
                            path = "/replay/pic/" .. key,
                            method = "PUT",
                            data = pic.data,
                            contentType = pic.format == "png" and "image/png" or "image/jpeg",
                            success = function() Finish("done") end,
                            error = function(message, status)
                                printf("PHONEMAP:: picture %s upload failed (%s): %s", key, tostring(status), tostring(message))
                                Finish("failed")
                            end,
                        }
                    end,
                    error = function() Finish("failed") end,
                }
            end)
            if not ok then
                Finish("failed")
            end
        end
    end

    --at most 256 keys per check, as the server allows.
    for first = 1, #keys, 256 do
        local batch = {}
        for i = first, math.min(#keys, first + 255) do
            batch[#batch + 1] = keys[i]
        end
        net.GameServerRequest{
            path = "/replay/pics",
            method = "POST",
            data = { keys = batch },
            success = function(response)
                local missing = {}
                local list = type(response) == "table" and response.missing or nil
                for _, key in pairs(type(list) == "table" and list or {}) do
                    missing[key] = true
                end
                for _, key in ipairs(batch) do
                    if missing[key] then
                        queue[#queue + 1] = key
                    else
                        g_pics[key] = "done"
                    end
                end
                Pump()
            end,
            error = function(message, status)
                printf("PHONEMAP:: picture check failed (%s): %s", tostring(status), tostring(message))
                for _, key in ipairs(batch) do
                    g_pics[key] = nil
                end
            end,
        }
    end
end

--- Records the uploaded scene for the phone.
--- @param mapid string
--- @param sceneid string
--- @param url string|nil
local function Publish(mapid, sceneid, url)
    local doc = mod:GetDocumentSnapshot(DOC_MAPS)
    doc:BeginChange()
    doc.data[mapid] = { scene = sceneid, url = url, at = NowMs() }
    doc:CompleteChange("Phone map", { undoable = false })
end

--- Records the map the Director has open, when it changes.
--- @param mapid string
local function PublishDirectorMap(mapid)
    local doc = mod:GetDocumentSnapshot(DOC_DIRECTOR)
    if doc.data.map == mapid then
        return
    end
    doc:BeginChange()
    doc.data.map = mapid
    doc:CompleteChange("Director map", { undoable = false })
end

--- Uploads the scene text to /m/<sceneid>/scene.
--- @param mapid string
--- @param state table
--- @param text string
--- @param compare string
local function Upload(mapid, state, text, compare)
    local file = dmhub.WriteTextFile("phonemaps", state.sceneid .. ".json", text)
    if file == nil then
        printf("PHONEMAP:: could not write the scene file for %s", mapid)
        return
    end
    state.uploading = true
    state.lastUpload = NowMs()
    local sceneid = state.sceneid
    net.GameServerRequest{
        path = "/m/" .. sceneid .. "/scene",
        method = "PUT",
        file = file,
        contentType = "application/json",
        success = function(response)
            state.uploading = false
            if mod.unloaded then
                return
            end
            state.compare = compare
            local url = type(response) == "table" and type(response.url) == "string" and response.url or nil
            Publish(mapid, sceneid, url)
            local ok, scene = pcall(dmhub.FromJson, text)
            if ok and type(scene) == "table" then
                SendPics(scene.images)
            end
        end,
        error = function(message, status)
            state.uploading = false
            printf("PHONEMAP:: scene upload for %s failed (%s): %s", mapid, tostring(status), tostring(message))
            if status == 403 then
                --the id belongs to another account (another host wrote it first): use a new one.
                state.sceneid = NewSceneId()
            end
        end,
    }
end

--- Exports and uploads the current map when a phone hero is on it and it changed.
--- Called every couple of seconds by PhoneRolls' listener panel.
function PhoneMaps.Think()
    if mod.unloaded or not dmhub.inGame or not dmhub.isDMOrPlayerHost then
        return
    end
    local mapid = game.currentMapId
    local map = game.currentMap
    if mapid == nil or map == nil then
        return
    end
    PublishDirectorMap(mapid)
    --clients older than 0.0.901 have no ExportWebScene, and reading a missing member can raise.
    local hasExport = false
    pcall(function() hasExport = map.ExportWebScene ~= nil end)
    if not hasExport then
        return
    end
    local now = dmhub.Time()
    if now - g_lastExport < EXPORT_SECONDS then
        return
    end
    if not PhoneHeroOnMap(mapid) then
        return
    end

    local state = g_maps[mapid]
    if state == nil then
        local published = mod:GetDocumentSnapshot(DOC_MAPS).data[mapid]
        local sceneid = type(published) == "table" and type(published.scene) == "string" and published.scene or nil
        state = { sceneid = sceneid or NewSceneId(), lastUpload = -math.huge }
        g_maps[mapid] = state
    end
    if state.uploading or NowMs() - state.lastUpload < UPLOAD_MIN_MS then
        return
    end

    g_lastExport = now
    local ok, text = pcall(function() return map:ExportWebScene{ audience = "player", tokens = false } end)
    if not ok or type(text) ~= "string" then
        return
    end
    --the export time and the Director's camera change every time: they don't make a new map.
    local compare = string.gsub(string.gsub(text, '"exportedAt"%s*:%s*"[^"]*"', ""), '"camera"%s*:%s*{[^}]*}', "")
    if compare == state.compare then
        return
    end
    Upload(mapid, state, text, compare)
end
