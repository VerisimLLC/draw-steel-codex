local mod = dmhub.GetModLoading()

--Encounter of the Week match replay.
--
--The elected host keeps, in memory, everything needed to step through the game
--afterwards on a web page: every History entry (the Director's full view), a
--frame of the board each time it settles (where every creature stands, its
--Stamina and conditions), a full stat block for every creature the first time
--it appears, and the map (elevation, markup zones, walls, a picture). When the
--encounter is decided the host uploads it all to the game server
--(net.GameServerRequest, PUT /replay/<id>), which serves the page at /r/<id>;
--the host then stamps the page's address in the eotwstate document so the
--victory screen of every client can offer it.
--
--Nothing here is shared while the game runs, so it costs the other players
--nothing. If the host leaves, the next host starts a fresh replay with a new
--id: History still holds the entries (it backfills them), but the frames
--before that moment are lost. The page reads them as a partial replay.
--
--The page that draws this is cloudflare-game-server/src/replay-page.ts.

--a Lua reload (StartTest does one) keeps the developer's testBackend choice
local g_prevReplay = rawget(_G, "EncounterReplay")

EncounterReplay = {}

--- Developer testing: "staging" sends replays (and their web maps) to the staging game
--- server instead of the game's own, to try a server change before it is released.
--- nil in normal play.
--- @type nil|"release"|"staging"
EncounterReplay.testBackend = type(g_prevReplay) == "table" and g_prevReplay.testBackend or nil

local STATE_DOC_ID = "eotwstate"
--2: entries and frames carry c, the collection batch (see CollectEntries);
--moves, status icons, hero resources, Malice and Hero Tokens.
--Frames may also carry ini (the initiative order, see InitiativeSnapshot); the page
--reads replays without it, so the version did not change.
local FORMAT_VERSION = 2

--How often the recorder looks at the board, and how long the board must stay
--unchanged (and nothing be resolving) before a frame is taken.
local POLL_SECONDS = 0.25
local QUIET_SECONDS = 0.75
--Every this many frames, one carries every creature rather than only changes,
--so the page can jump anywhere cheaply.
local KEYFRAME_EVERY = 20
--Seconds after the outcome is decided before uploading, so the award lines land.
local FINALIZE_DELAY = 3
--After the first upload, later History lines (awards) are sent again, at most
--this often and this many times.
local REUPLOAD_SECONDS = 8
local MAX_REUPLOADS = 6
--Seconds this client may stop being the elected host before its recording is dropped.
local HOST_GRACE_SECONDS = 10
--The map picture's longest side, in pixels.
local MAP_IMAGE_SIZE = 2048
--portrait thumbnails: the token's crop about this many pixels across, the
--whole picture no larger than PORTRAIT_MAX_EDGE.
local PORTRAIT_SIZE = 128
local PORTRAIT_MAX_EDGE = 512
--the victory screen's card art on the replay's overview: its crop about this many pixels across.
local VICTORY_PORTRAIT_SIZE = 320
--Shared pictures (portraits, status icons, web map image copies) one replay may send.
local MAX_PICS = 300
--Shared pictures being made or sent at once.
local PIC_UPLOADS = 3
--How often the web maps' image lists are looked at for copies to send.
local PIC_SCAN_SECONDS = 5
--Seconds the end of the match waits for pictures still being sent.
local PIC_FLUSH_SECONDS = 30
--status icons (conditions and effects) are uploaded this many pixels across.
local STATUS_ICON_SIZE = 48

--- @class ReplayTokenState
--- @field x number
--- @field y number
--- @field f number floor index
--- @field a number altitude in tiles
--- @field s number Stamina
--- @field m number max Stamina
--- @field tp number temporary Stamina
--- @field c string[] conditions and effects, "Name (duration)"
--- @field st string|nil "winded", "dying" or "dead"
--- @field hid boolean|nil hidden from the players
--- @field sz number|nil squares across; a big creature covers x..x+sz-1 and y..y+sz-1
--- @field ic integer[]|nil status icons, as indexes into the upload's status list
--- @field r number|nil a hero's Heroic Resource

--- @class ReplayInitiativeEntry
--- @field id string initiative id (a token id, or MONSTER-<squad> for a squad)
--- @field h boolean|nil true for the heroes' side
--- @field d boolean|nil true once it has taken its turn this round
--- @field t string[] the charids of the creatures that act on it

--- @class ReplayInitiative
--- @field round number
--- @field cur string|nil the initiative id whose turn it is, nil between turns
--- @field e ReplayInitiativeEntry[] sorted by id

--- @type table|nil The recording, nil while this client is not recording.
local g_rec = nil

local function NowMs()
    return dmhub.serverTimeMilliseconds
end

local function StateDoc()
    return mod:GetDocumentSnapshot(STATE_DOC_ID)
end

-- ---------------------------------------------------------------------------
-- Text helpers
-- ---------------------------------------------------------------------------

--Rules text as plain text: no Unity rich-text tags, no markdown bold.
--- @param s any
--- @return string|nil
local function Clean(s)
    if s == nil then
        return nil
    end
    s = tostring(s)
    s = string.gsub(s, "</?%a[^>]*>", "")
    s = string.gsub(s, "%*%*(.-)%*%*", "%1")
    s = string.gsub(s, "__(.-)__", "%1")
    s = trim(s)
    if s == "" then
        return nil
    end
    return s
end

--- @param text any
--- @param props creature
--- @return string|nil
local function Interpolate(text, props)
    if text == nil or text == "" then
        return nil
    end
    local s = text
    pcall(function() s = StringInterpolateGoblinScript(text, props) end)
    return Clean(s)
end

--- @param fn function
--- @return any
local function Try(fn)
    local ok, result = pcall(fn)
    if ok then
        return result
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- Shared pictures
-- ---------------------------------------------------------------------------
--
--Portraits, status icons and the web map's scaled image copies are stored once on
--the server (PUT /replay/pic/<key>) and used by every replay that shows them. They
--are sent while the match is played, as they first appear, so the end of the match
--only has the match itself to send. A picture's key is a hash of what it is made
--from, so asking the server (POST /replay/pics) tells which ones it already has.

--- Per server and game: picture key -> true once the server has it, false when it
--- cannot be made here. Kept across replays in this session, so a key is asked about once.
--- @type table<string, table<string, boolean>>
local g_picsKnown = {}

--- FNV-1a 64 of the text, as 16 hex digits. Must match picKey in the server's
--- cloudflare-game-server/src/pic-key.ts.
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

--- @return table<string, boolean>
local function PicsKnown()
    local where = tostring(EncounterReplay.testBackend) .. "|" .. tostring(dmhub.gameid)
    local known = g_picsKnown[where]
    if known == nil then
        known = {}
        g_picsKnown[where] = known
    end
    return known
end

--- The thumbnail size of a portrait or icon job: the token's crop of the picture (an
--- icon: all of it) about job.size pixels across. nil while the picture is not loaded.
--- @param job table
--- @return integer|nil, integer|nil
local function ThumbSize(job)
    local dims = Try(function() return gui.TryGetImageDimensions(job.img) end)
    local w, h = tonumber(dims and dims.width), tonumber(dims and dims.height)
    if w == nil or h == nil or w <= 1 or h <= 1 then
        return nil, nil
    end
    local r = job.rect or { 0, 0, 1, 1 }
    local cropW = math.max(1, w * math.abs((r[3] or 1) - (r[1] or 0)))
    local cropH = math.max(1, h * math.abs((r[4] or 1) - (r[2] or 0)))
    local edge = math.max(w, h)
    local scale = math.min(job.size / math.max(cropW, cropH), PORTRAIT_MAX_EDGE / edge, (edge - 1) / edge)
    return math.max(1, math.floor(w * scale)), math.max(1, math.floor(h * scale))
end

--- Gives every entry waiting on a finished portrait or icon job its picture.
--- @param job table
local function GivePic(job)
    if job.kind ~= "pic" or job.w == nil then
        return
    end
    for _, target in ipairs(job.targets) do
        target.pic = { k = job.key, w = job.w, h = job.h }
    end
end

--- @param job table
--- @param state string
local function SetPicState(job, state)
    job.state = state
    if state == "done" then
        GivePic(job)
    end
end

--- Queues a portrait (rect: the token's crop) or status icon to be shown on the page;
--- target (a roster or status entry) gets pic = {k, w, h} once the server has it.
--- @param img any
--- @param rect number[]|nil
--- @param size integer
--- @param target table
local function QueuePic(img, rect, size, target)
    local rec = g_rec
    if rec == nil or type(img) ~= "string" or img == "" then
        return
    end
    local r = type(rect) == "table" and #rect == 4 and rect or { 0, 0, 1, 1 }
    local key = PicKey(string.format("v1|pic|%s|%.4f|%.4f|%.4f|%.4f|%d", img, r[1], r[2], r[3], r[4], size))
    local job = rec.pics[key]
    if job == nil then
        if rec.picCount >= MAX_PICS then
            return
        end
        rec.picCount = rec.picCount + 1
        job = { key = key, kind = "pic", img = img, rect = r, size = size, targets = {}, state = "new" }
        rec.pics[key] = job
    end
    job.targets[#job.targets + 1] = target
    if job.state == "done" then
        GivePic(job)
    end
end

--- Queues the scaled copy of a web map image (px: the long edge the map needs).
--- The map's page finds it on the server by the same key.
--- @param img {id: string, w: integer, h: integer, px: nil|integer}
local function QueueMapPic(img)
    local rec = g_rec
    if rec == nil or type(img.id) ~= "string" or img.px == nil then
        return
    end
    local key = PicKey(string.format("v1|map|%s|%d", img.id, math.floor(img.px)))
    if rec.pics[key] ~= nil or rec.picCount >= MAX_PICS then
        return
    end
    rec.picCount = rec.picCount + 1
    rec.pics[key] = { key = key, kind = "map", id = img.id, sw = img.w, sh = img.h, px = img.px, targets = {}, state = "new" }
end

--- Makes a job's picture on a worker thread (a map image can take a third of a
--- second to decode), then calls done with the encoded picture, or nil when it
--- cannot be made here (not cached on this machine).
--- @param job table
--- @param done fun(pic: nil|{data: LuaByteArray, width: number, height: number, format: string})
local function MakePic(job, done)
    local imageid, w, h = job.img, job.w, job.h
    if job.kind == "map" then
        local scale = job.px / math.max(job.sw, job.sh, 1)
        imageid = "md5:" .. job.id
        w = math.max(1, math.floor(job.sw * scale))
        h = math.max(1, math.floor(job.sh * scale))
    end
    local ok = pcall(function()
        assets:ResizeCachedImageAsync{
            imageid = imageid,
            width = w,
            height = h,
            done = function(pic) done(pic) end,
            error = function() done(nil) end,
        }
    end)
    if not ok then
        done(nil)
    end
end

--- Moves the shared pictures along; called every tick. Asks the server about new
--- keys in one request, then sends the ones it lacks a few at a time. flushing: the
--- match is over, so give up on pictures that are still not loaded.
--- @param flushing boolean
local function PumpPics(flushing)
    local rec = g_rec
    if rec == nil then
        return
    end
    local id = rec.id
    local known = PicsKnown()

    --new jobs: work out their size, then skip what the server already has.
    local toCheck = {}
    for key, job in pairs(rec.pics) do
        if job.state == "new" then
            if job.kind == "pic" and job.w == nil then
                job.w, job.h = ThumbSize(job)
            end
            if job.kind == "pic" and job.w == nil then
                --not loaded yet: try again later, but not forever.
                job.sizeTries = (job.sizeTries or 0) + 1
                if job.sizeTries > 40 or flushing then
                    SetPicState(job, "failed")
                end
            elseif known[key] == true then
                SetPicState(job, "done")
            elseif known[key] == false then
                SetPicState(job, "failed")
            else
                toCheck[#toCheck + 1] = key
            end
        end
    end

    if #toCheck > 0 and not rec.picChecking then
        rec.picChecking = true
        local batch = {}
        for i = 1, math.min(#toCheck, 256) do
            batch[i] = toCheck[i]
            rec.pics[toCheck[i]].state = "checking"
        end
        local function Resolve(missing)
            if g_rec == nil or g_rec.id ~= id then
                return
            end
            g_rec.picChecking = false
            for _, key in ipairs(batch) do
                local job = g_rec.pics[key]
                if job ~= nil and job.state == "checking" then
                    if missing[key] then
                        SetPicState(job, "missing")
                    else
                        known[key] = true
                        SetPicState(job, "done")
                    end
                end
            end
        end
        net.GameServerRequest{
            backend = EncounterReplay.testBackend,
            path = "/replay/pics",
            method = "POST",
            data = { keys = batch },
            success = function(response)
                local missing = {}
                local list = type(response) == "table" and response.missing or nil
                for _, key in pairs(type(list) == "table" and list or {}) do
                    missing[key] = true
                end
                Resolve(missing)
            end,
            error = function(message, status)
                printf("REPLAY:: picture check failed (%s): %s", tostring(status), tostring(message))
                --send them all: the server keeps the copy it already has.
                local missing = {}
                for _, key in ipairs(batch) do
                    missing[key] = true
                end
                Resolve(missing)
            end,
        }
    end

    --send what the server lacks, a few at a time.
    for key, job in pairs(rec.pics) do
        if rec.picMaking + rec.picUploads >= PIC_UPLOADS then
            break
        end
        if job.state == "missing" then
            job.state = "making"
            rec.picMaking = rec.picMaking + 1
            MakePic(job, function(pic)
                if g_rec == nil or g_rec.id ~= id then
                    return
                end
                g_rec.picMaking = g_rec.picMaking - 1
                if pic == nil then
                    --not cached on this machine: the page shows initials, the map its original.
                    known[key] = false
                    SetPicState(job, "failed")
                    return
                end
                job.state = "uploading"
                g_rec.picUploads = g_rec.picUploads + 1
                net.GameServerRequest{
                    backend = EncounterReplay.testBackend,
                    path = "/replay/pic/" .. key,
                    method = "PUT",
                    data = pic.data,
                    contentType = pic.format == "png" and "image/png" or "image/jpeg",
                    success = function()
                        if g_rec == nil or g_rec.id ~= id then
                            return
                        end
                        g_rec.picUploads = g_rec.picUploads - 1
                        known[key] = true
                        SetPicState(job, "done")
                    end,
                    error = function(message, status)
                        if g_rec == nil or g_rec.id ~= id then
                            return
                        end
                        g_rec.picUploads = g_rec.picUploads - 1
                        printf("REPLAY:: picture %s upload failed (%s): %s", key, tostring(status), tostring(message))
                        SetPicState(job, "failed")
                    end,
                }
            end)
        end
    end
end

--- Is any shared picture still being worked out or sent?
--- @return boolean
local function PicsBusy()
    local rec = g_rec
    if rec == nil then
        return false
    end
    for _, job in pairs(rec.pics) do
        if job.state ~= "done" and job.state ~= "failed" then
            return true
        end
    end
    return false
end

--- Queues copies of the images each web map recording uses so far
--- (WebSceneRecordingLua:Images), so they are sent during the match.
local function ScanWebScenePics()
    local rec = g_rec
    if rec == nil then
        return
    end
    for _, scene in pairs(rec.webScenes) do
        local recording = scene.recording
        if recording ~= nil then
            for _, img in ipairs(Try(function() return recording:Images() end) or {}) do
                QueueMapPic(img)
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Stat blocks
-- ---------------------------------------------------------------------------

--- The ability as its card shows it, as plain data.
--- @param ability ActivatedAbility
--- @param token CharacterToken
--- @param props creature
--- @return table
local function AbilityRecord(ability, token, props)
    local resourceTable = dmhub.GetTable(CharacterResource.tableName) or {}
    local action = nil
    if ability:has_key("villainAction") then
        action = ability.villainAction
    else
        local info = resourceTable[Try(function() return ability:ActionResource() end) or ""]
        action = info ~= nil and info.name or "Free"
    end

    local keywords = {}
    for kw, _ in pairs(ability:try_get("keywords", {})) do
        keywords[#keywords + 1] = ActivatedAbility.CanonicalKeyword(kw)
    end
    table.sort(keywords)

    local cost = nil
    if ability:has_key("resourceCost") and resourceTable[ability.resourceCost] ~= nil then
        local n = tonumber(ability:try_get("resourceNumber", 1))
        if n ~= nil and n ~= 0 then
            cost = { amount = n, resource = resourceTable[ability.resourceCost].name }
        end
    end

    local record = {
        name = ability.name,
        category = ability:try_get("categorization"),
        action = action,
        cost = cost,
        flavor = Clean(ability:try_get("flavor")),
        keywords = keywords,
        distance = Clean(Try(function() return ability:DescribeRange(props) end)),
        target = Clean(Try(function() return ability:DescribeTarget(token) end)),
        effect = Interpolate(ability:try_get("description"), props),
        preEffect = Interpolate(ability:try_get("preDescription"), props),
    }

    local recharge = ability:try_get("recharge")
    if tonumber(recharge) ~= nil then
        record.recharge = string.format("%d/Encounter", round(recharge))
    elseif recharge then
        record.recharge = "Recharge"
    end

    --the card's own lookup; symbols.mode 1 is the first mode, as the card shows it.
    local behavior = Try(function() return ActivatedAbility.FindCardPowerTableBehavior(ability, token, { symbols = { mode = 1 } }) end)
    if behavior ~= nil then
        local roll = {}
        if behavior:try_get("resistanceRoll", false) then
            local attr = Try(function() return behavior:ResistanceAttr() end)
            local info = attr ~= nil and creature.attributesInfo[attr] or nil
            roll.resistance = info ~= nil and info.description or attr
        else
            roll.formula = Clean(Try(function() return tostring(behavior:DescribeRoll(props, ability)) end))
        end
        local tiers = {}
        for i, tier in ipairs(behavior:try_get("tiers", {})) do
            local text = tier
            pcall(function() text = ActivatedAbilityDrawSteelCommandBehavior.DisplayRuleTextForCreature(props, tier, {}, true) end)
            tiers[i] = text
        end
        pcall(function()
            local rp = RollPropertiesPowerTable.new{ tiers = tiers }
            rp:ApplyCreatureTierDamage(props, ability)
            tiers = rp.tiers
        end)
        roll.tiers = {}
        for i, text in ipairs(tiers) do
            roll.tiers[i] = { label = behavior.tierNames ~= nil and behavior.tierNames[i] or nil, text = Clean(text) }
        end
        record.roll = roll
    end
    return record
end

--- A hero's triggered action (they are not ActivatedAbilities), as plain data.
--- @param trigger TriggeredAbilityDisplay
--- @param props creature
--- @return table
local function TriggerRecord(trigger, props)
    return {
        name = trigger.name,
        action = "Triggered Action",
        cost = trigger:try_get("cost"),
        flavor = Clean(trigger:try_get("flavor")),
        keywords = trigger:try_get("keywords"),
        distance = Interpolate(trigger:try_get("distance"), props),
        target = Interpolate(trigger:try_get("target"), props),
        --the display text can already start with the label the page adds.
        trigger = Interpolate(string.gsub(trigger:try_get("trigger") or "", "^%s*Trigger:%s*", ""), props),
        effect = Interpolate(trigger:try_get("effect"), props),
    }
end

local CHARACTERISTICS = { "mgt", "agl", "rea", "inu", "prs" }

--- The full record of one creature: its stats, features and every ability.
--- @param token CharacterToken
--- @return table
local function StatBlock(token)
    local props = token.properties
    local block = {}

    block.characteristics = {}
    for _, id in ipairs(CHARACTERISTICS) do
        local info = creature.attributesInfo[id]
        block.characteristics[#block.characteristics + 1] = {
            name = info ~= nil and info.description or id,
            value = Try(function() return props:GetAttribute(id):Value() end),
        }
    end

    block.level = Try(function() return props:CharacterLevel() end)
    block.maxStamina = Try(function() return props:MaxHitpoints() end)
    block.windedAt = Try(function() return props:BloodiedThreshold() end)
    block.speed = Try(function() return props:CurrentMovementSpeed() end)
    block.stability = Try(function() return props:Stability() end)
    block.size = Try(function() return token.creatureSize end)
    block.hero = Try(function() return props:IsHero() end) == true
    block.minion = props:try_get("minion", false) == true or nil

    --immunities and weaknesses, as the rules text writes them.
    local resist = {}
    pcall(function()
        for _, item in ipairs(props:ResistanceEntries() or {}) do
            local text = item.text
            pcall(function() text = TacPanel.CleanResistanceText(item.text) end)
            resist[#resist + 1] = { text = Clean(text), weakness = (item.entry ~= nil and (item.entry.dr or 0) < 0) or nil }
        end
    end)
    block.immunities = resist
    block.conditionImmunity = Clean(Try(function() return props:ConditionImmunityDescription() end))

    if block.hero then
        --a hero's properties are a character, which has the class methods.
        local hero = props --[[@as character]]
        local classItem = Try(function() return hero:GetClass() end)
        block.className = classItem ~= nil and classItem.name or nil
        block.subclass = classItem ~= nil and Try(function() local c = hero:GetSubClass(classItem) return c ~= nil and c.name or nil end) or nil
        block.ancestry = Try(function() return props:RaceOrMonsterType() end)
        block.kit = Try(function() local k = props:Kit() return k ~= nil and k.name or nil end)
        block.recoveries = Try(function() return props:RecoveriesAvailableToSpend() end)
        block.recoveryValue = Try(function() return props:RecoveryAmount() end)
        block.heroicResource = Try(function() return props:GetHeroicResourceName() end)
    else
        --monster-only; the properties may bind as a plain creature, hence Try.
        local foe = props --[[@as monster]]
        block.role = Try(function() return foe:RoleDescription() end)
        block.monsterType = Try(function() return props:GetMonsterType() end)
        block.ev = Try(function() return props:EV() end)
        block.keywords = Try(function()
            local list = {}
            for kw, _ in pairs(props:Keywords() or {}) do
                list[#list + 1] = kw
            end
            table.sort(list)
            return list
        end)
        block.withCaptain = Clean(props:try_get("withCaptain"))
    end

    --traits and features.
    local features = {}
    pcall(function()
        if not block.hero then
            for _, trait in ipairs(MonsterKnowledge.TraitEntries(props) or {}) do
                features[#features + 1] = { name = trait.name, text = Interpolate(trait.description, props) }
            end
        else
            --the traits the hero sheet prints: real features with rules text,
            --not choice slots, skill grants or kit stat dumps.
            for _, trait in ipairs(TacPanel.HeroSheetTraits(props) or {}) do
                features[#features + 1] = { name = trait.name, text = Interpolate(trait.text, props) }
            end
        end
    end)
    block.features = features

    --abilities: the creature's own, then (for a monster) free strikes and its group's Malice.
    local abilities = {}
    pcall(function()
        local list = props:GetActivatedAbilities{ bindCaster = true, characterSheet = true, excludeGlobal = true, allLoadouts = true }
        for _, ability in ipairs(list) do
            local ok, record = pcall(AbilityRecord, ability, token, props)
            if ok then
                abilities[#abilities + 1] = record
            end
        end
    end)
    block.abilities = abilities

    if block.hero then
        local triggers = {}
        pcall(function()
            for _, trigger in ipairs(props:GetTriggeredActions() or {}) do
                local ok, record = pcall(TriggerRecord, trigger, props)
                if ok then
                    triggers[#triggers + 1] = record
                end
            end
        end)
        block.triggers = triggers
    else
        local extra = {}
        pcall(function()
            local all = {}
            props:FillMonsterActivatedAbilities({}, all)
            for _, ability in ipairs(all) do
                local ok, record = pcall(AbilityRecord, ability, token, props)
                if ok then
                    extra[#extra + 1] = record
                end
            end
        end)
        block.malice = extra
    end

    return block
end

--Monsters of one kind share one stat block in the upload.
--- @param token CharacterToken
--- @return string|nil
local function StatBlockKey(token)
    local props = token.properties
    if props == nil or Try(function() return props:IsHero() end) == true then
        return nil
    end
    local name = Try(function() return props:GetMonsterType() end) or token.description or "?"
    local level = Try(function() return props:CharacterLevel() end) or 0
    local stamina = Try(function() return props:MaxHitpoints() end) or 0
    return string.format("%s|%s|%s", tostring(name), tostring(level), tostring(stamina))
end

--- Adds a creature to the roster the first time it is seen. The stat block,
--- which is slow, is built later, one creature per tick.
--- @param token CharacterToken
local function NoteCreature(token)
    local rec = g_rec
    if rec == nil or rec.roster[token.charid] ~= nil then
        return
    end
    local entry = Try(function() return History.Creature(token) end) or { id = token.charid, name = token.description }
    entry.statKey = StatBlockKey(token)
    entry.player = Try(function() return token.playerControlled and token.ownerId or nil end)
    rec.roster[token.charid] = entry
    rec.statQueue[#rec.statQueue + 1] = token.charid
    QueuePic(entry.img, entry.rect, PORTRAIT_SIZE, entry)
end

--- Builds one waiting stat block, if any.
local function BuildNextStatBlock()
    local rec = g_rec
    if rec == nil or #rec.statQueue == 0 then
        return
    end
    local charid = table.remove(rec.statQueue, 1)
    local entry = rec.roster[charid]
    local token = dmhub.GetTokenById(charid) or Try(function() return dmhub.GetCharacterById(charid) end)
    if entry == nil or token == nil or token.properties == nil then
        return
    end
    if entry.statKey ~= nil then
        if rec.statBlocks[entry.statKey] ~= nil then
            return
        end
        local ok, block = pcall(StatBlock, token)
        if ok then
            rec.statBlocks[entry.statKey] = block
        end
    else
        local ok, block = pcall(StatBlock, token)
        if ok then
            entry.stats = block
        end
    end
end

-- ---------------------------------------------------------------------------
-- Board frames
-- ---------------------------------------------------------------------------

--- @param props creature
--- @return string[]
local function Conditions(props)
    local names = {}
    local effects = dmhub.GetTable("characterOngoingEffects") or {}
    pcall(function()
        for _, effect in ipairs(props:ActiveOngoingEffects() or {}) do
            local info = effects[effect.ongoingEffectid]
            if info ~= nil and info.statusEffect then
                local name = info.name
                local remaining = Try(function() return effect:DescribeTimeRemaining() end)
                if remaining ~= nil and remaining ~= "" then
                    name = string.format("%s (%s)", name, remaining)
                end
                names[#names + 1] = name
            end
        end
    end)
    table.sort(names)
    return names
end

--- The status icons the token's HUD shows (conditions, effects), each as an
--- index into the recording's status list: one entry per different icon and
--- hover text, so a frame names them by number.
--- @param token CharacterToken
--- @return integer[]
local function StatusIcons(token)
    local result = {}
    local rec = g_rec
    if rec == nil then
        return result
    end
    local icons = Try(function() return TokenUI.CalculateStatusIcons(token) end) or {}
    for _, icon in ipairs(icons) do
        if type(icon.icon) == "string" and icon.icon ~= "" then
            --some icons compute their hover text when shown.
            local hover = icon.hoverText
            if type(hover) == "function" then
                local fn = hover
                hover = Try(function() return fn(token.properties) end)
            end
            local text = type(hover) == "string" and (Clean(hover) or "") or ""
            --an icon with nothing to say on hover (the elevation marker, the
            --captain's crown) is left off: the page shows icons to explain them.
            local index = nil
            if text ~= "" then
                local key = icon.icon .. "|" .. text
                index = rec.statusIndex[key]
                if index == nil then
                    local style = type(icon.style) == "table" and icon.style or {}
                    local bg = style.bgcolor
                    rec.status[#rec.status + 1] = {
                        img = icon.icon,
                        text = text,
                        bg = type(bg) == "string" and bg or nil,
                    }
                    index = #rec.status
                    rec.statusIndex[key] = index
                    QueuePic(icon.icon, nil, STATUS_ICON_SIZE, rec.status[index])
                end
            end
            if index ~= nil then
                result[#result + 1] = index
            end
        end
    end
    return result
end

--- @param token CharacterToken
--- @param despawned boolean
--- @return ReplayTokenState|nil, string|nil
local function TokenState(token, despawned)
    local props = token.properties
    if props == nil then
        return nil, nil
    end
    local loc = token.loc
    local cur = Try(function() return props:CurrentHitpoints() end) or 0
    local max = Try(function() return props:MaxHitpoints() end) or 0
    local state = nil
    if despawned or Try(function() return props:IsDead() end) == true then
        state = "dead"
    elseif Try(function() return props:IsDying() end) == true then
        state = "dying"
    elseif max > 0 and cur <= max / 2 then
        state = "winded"
    end
    local hidden = token.invisibleToPlayers or Try(function() return props:IsHidden() end) == true
    local isHero = Try(function() return props:IsHero() end) == true

    --- @type ReplayTokenState
    local s = {
        x = loc.x,
        y = loc.y,
        f = loc.floor,
        a = math.floor((tonumber(token.altitude) or 0) * 10 + 0.5) / 10,
        s = cur,
        m = max,
        tp = Try(function() return props:TemporaryHitpoints() end) or 0,
        c = Conditions(props),
        st = state,
        hid = hidden or nil,
        sz = Try(function() return token.tileSize end),
        ic = StatusIcons(token),
        r = isHero and Try(function() return props:GetResources()[CharacterResource.heroicResourceId] end) or nil,
    }
    --a signature to compare frames by.
    local sig = string.format("%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s", s.x, s.y, s.f, s.a, s.s, s.m, s.tp, tostring(s.st), tostring(s.hid),
        table.concat(s.c, "|"), table.concat(s.ic or {}, ","), tostring(s.r))
    if s.ic ~= nil and #s.ic == 0 then
        s.ic = nil
    end
    return s, sig
end

--- A move the token made since the last look, as replay data, or nil. Reads
--- the path stored with the token's location (every client has it), so a
--- player's move is seen here too. The first look at a token only notes its
--- path: a move from before the recording began is not one of its moves.
--- @param token CharacterToken
--- @return table|nil
local function NoteMove(token)
    local rec = g_rec
    if rec == nil then
        return nil
    end
    local path = Try(function() return token.lastMovePath end)
    local guid = path ~= nil and Try(function() return path.guid end) or nil
    local seen = rec.pathGuids[token.charid]
    rec.pathGuids[token.charid] = guid or false
    if guid == nil or seen == nil or seen == guid then
        return nil
    end
    local points = {}
    local function AddPoint(loc)
        if loc ~= nil then
            local p = string.format("%d,%d", loc.x, loc.y)
            if points[#points] ~= p then
                points[#points + 1] = p
            end
        end
    end
    pcall(function()
        AddPoint(path.origin)
        for _, loc in ipairs(path.steps or {}) do
            AddPoint(loc)
        end
    end)
    if #points < 2 then
        return nil
    end
    local move = {
        kind = "move",
        id = token.charid,
        t = NowMs(),
        steps = table.concat(points, " "),
        type = Try(function() return path.movementType end),
        forced = Try(function() return path.forced end) or nil,
        teleport = Try(function() return path.teleport end) or nil,
        cost = Try(function() return path.numSteps end),
    }
    --whose turn it is, as History's own entries carry it, so the page files it under that turn.
    pcall(function() History.AddCombatFacts(move) end)
    return move
end

--- The web map recording for the current map (map:BeginWebSceneRecording): the map as
--- the web viewer draws it, following its objects frame by frame, so the replay page shows
--- Swamp Stink's gas only while it is on the map. Started the first time a map is seen;
--- nil once it is finished or if it could not start.
--- @param rec table
--- @param mapid string
--- @return WebSceneRecordingLua|nil
local function WebScene(rec, mapid)
    local scene = rec.webScenes[mapid]
    if scene == nil then
        rec.webSceneCount = rec.webSceneCount + 1
        scene = { index = rec.webSceneCount, looks = {} }
        rec.webScenes[mapid] = scene
        local map = game.currentMap
        scene.recording = map ~= nil and Try(function() return map:BeginWebSceneRecording{ audience = "director" } end) or nil
    end
    return scene.recording
end

--- The initiative order as the page's initiative bar shows it: every entry, which side
--- it is on, whether it has had its turn this round, and the creatures on it (dead ones
--- included, so a group's card can count its losses). nil out of combat.
--- @param rec table
--- @return ReplayInitiative|nil, string
local function InitiativeSnapshot(rec)
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then
        return nil, ""
    end
    local members = {}
    local function Add(token)
        local id = Try(function() return InitiativeQueue.GetInitiativeId(token) end)
        if id ~= nil and q.entries[id] ~= nil then
            local list = members[id]
            if list == nil then
                list = {}
                members[id] = list
            end
            list[#list + 1] = token.charid
        end
    end
    for _, token in ipairs(dmhub.allTokens or {}) do
        Add(token)
    end
    for _, token in ipairs(dmhub.despawnedTokens or {}) do
        Add(token)
    end
    --a side never changes, so each entry's is asked once.
    rec.iniHero = rec.iniHero or {}
    local entries = {}
    for id, entry in pairs(q.entries) do
        local hero = rec.iniHero[id]
        if hero == nil then
            hero = Try(function() return q:IsEntryPlayer(id) end) == true
            rec.iniHero[id] = hero
        end
        local list = members[id] or {}
        table.sort(list)
        entries[#entries + 1] = { id = id, h = hero or nil, d = (entry.round > q.round) or nil, t = list }
    end
    table.sort(entries, function(a, b) return a.id < b.id end)
    local cur = q:try_get("currentTurn")
    if type(cur) ~= "string" then
        cur = nil
    end
    local parts = { tostring(q.round), tostring(cur) }
    for _, e in ipairs(entries) do
        parts[#parts + 1] = string.format("%s:%s:%s:%s", e.id, tostring(e.h), tostring(e.d), table.concat(e.t, ","))
    end
    return { round = q.round, cur = cur, e = entries }, table.concat(parts, "|")
end

--- Takes a frame if anything on the board changed since the last one.
local function TakeFrame()
    local rec = g_rec
    if rec == nil then
        return
    end
    local mapid = game.currentMapId
    local states = {}
    local sigs = {}
    local newMoves = {}
    local function Add(token, despawned)
        if token == nil or token.charid == nil or states[token.charid] ~= nil then
            return
        end
        local s, sig = TokenState(token, despawned)
        if s ~= nil then
            states[token.charid] = s
            sigs[token.charid] = sig
            NoteCreature(token)
        end
        if not despawned then
            local move = NoteMove(token)
            if move ~= nil then
                newMoves[#newMoves + 1] = move
            end
        end
    end
    for _, token in ipairs(dmhub.allTokens or {}) do
        Add(token, false)
    end
    for _, token in ipairs(dmhub.despawnedTokens or {}) do
        Add(token, true)
    end

    --a move starts a batch of its own: the events before it show the board before it.
    if #newMoves > 0 then
        rec.batch = rec.batch + 1
    end
    local malice = Try(function() return CharacterResource.GetMalice() end)
    local heroTokens = Try(function() return CharacterResource.GetGlobalResource(CharacterResource.heroTokenId) end)
    --a change of turn (or of who acts on an initiative entry) makes a frame too.
    local ini, iniSig = InitiativeSnapshot(rec)
    local globalSig = string.format("%s,%s,%s", tostring(malice), tostring(heroTokens), iniSig)

    local last = rec.lastSigs[mapid] or {}
    local changed = {}
    local any = globalSig ~= rec.lastGlobalSig
    for id, sig in pairs(sigs) do
        if last[id] ~= sig then
            changed[id] = states[id]
            any = true
        end
    end
    local gone = {}
    for id, _ in pairs(last) do
        if sigs[id] == nil then
            gone[#gone + 1] = id
            any = true
        end
    end
    --map objects that appeared, changed or went away are recorded as of the frame this
    --would be, and make it one.
    local scene = WebScene(rec, mapid)
    if scene ~= nil then
        local frameNumber = #rec.frames + 1
        if (Try(function() return scene:Update(frameNumber) end) or 0) > 0 then
            any = true
        end
        local looks = rec.webScenes[mapid].looks
        local newIds = {}
        for id, _ in pairs(states) do
            if not looks[id] then
                looks[id] = true
                newIds[#newIds + 1] = id
            end
        end
        if #newIds > 0 then
            pcall(function() scene:AddTokens(newIds) end)
        end
    end
    if not any then
        for _, move in ipairs(newMoves) do
            move.c = rec.batch
            move.f = #rec.frames
            rec.moves[#rec.moves + 1] = move
        end
        return
    end
    rec.lastSigs[mapid] = sigs
    rec.lastGlobalSig = globalSig

    local frame = {
        t = NowMs(),
        map = mapid,
        k = rec.lastKey,
        c = rec.batch,
        mal = malice,
        ht = heroTokens,
    }
    local q = dmhub.initiativeQueue
    if q ~= nil and not q.hidden then
        frame.round = q.round
        frame.turn = q:try_get("currentTurn")
    end
    --the initiative order, on the frames where it changed: the page carries it forward.
    if iniSig ~= rec.lastIniSig then
        --false: combat ended, the bar goes away.
        frame.ini = ini or false
        rec.lastIniSig = iniSig
    end
    rec.framesSinceFull = rec.framesSinceFull + 1
    if rec.framesSinceFull >= KEYFRAME_EVERY or rec.lastFullMap ~= mapid then
        frame.full = true
        frame.u = states
        rec.framesSinceFull = 0
        rec.lastFullMap = mapid
    else
        frame.u = changed
        if #gone > 0 then
            frame.gone = gone
        end
    end
    rec.frames[#rec.frames + 1] = frame
    --each move points at the frame (1-based) that shows its creature arrived.
    for _, move in ipairs(newMoves) do
        move.c = rec.batch
        move.f = #rec.frames
        rec.moves[#rec.moves + 1] = move
    end
end

--- True while something is still resolving here, so a frame would catch the
--- board halfway through an action.
--- @return boolean
local function Busy()
    if (Try(function() return ActivatedAbility.CountActiveCasts() end) or 0) > 0 then
        return true
    end
    for _, token in ipairs(dmhub.allTokens or {}) do
        if token.isMoving then
            return true
        end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- The map
-- ---------------------------------------------------------------------------

--- Elevation, markup zones and walls of the current map: what the page's
--- simple view draws. Cheap enough to take once and again at the end (walls
--- can be broken during the fight).
--- @return table|nil
local function CaptureMap()
    local map = game.currentMap
    if map == nil then
        return nil
    end
    local dims = map.dimensions
    if dims == nil then
        return nil
    end
    --dimensions' x2 and y2 are one past the last square; the replay stores the squares inclusively.
    local x1, y1, x2, y2 = math.floor(dims.x1), math.floor(dims.y1), math.floor(dims.x2) - 1, math.floor(dims.y2) - 1
    local result = {
        id = game.currentMapId,
        name = map.description,
        dims = { x1 = x1, y1 = y1, x2 = x2, y2 = y2 },
        floors = {},
        zones = {},
    }
    --Just after entering the game (a Reload) the map can list floors whose details
    --have not arrived, and floorsWithoutLayers logs an engine error on those.
    --nil: the recorder tries again next tick.
    for _, floor in ipairs(map.floors or {}) do
        if not floor.valid then
            return nil
        end
    end
    local keywords = dmhub.GetTable("environmentalKeywords") or {}

    for _, floor in ipairs(map.floorsWithoutLayers or {}) do
        local rows = {}
        local any = false
        for y = y2, y1, -1 do
            local row = {}
            for x = x1, x2 do
                local a = Try(function() return floor:GetAltitudeAtLoc(core.Loc{ x = x, y = y }) end) or 0
                a = math.floor(a * 10 + 0.5) / 10
                if a ~= 0 then
                    any = true
                end
                row[#row + 1] = tostring(a)
            end
            rows[#rows + 1] = table.concat(row, " ")
        end

        --markup walls as floor-space segments, in chunks (the call caps its result).
        local walls = {}
        local seen = {}
        local step = 6
        for cx = x1 - 1, x2 + 1, step do
            for cy = y1 - 1, y2 + 1, step do
                local edges = Try(function() return floor:GetWallEdgesInRect{ rect = { cx, cy, cx + step, cy + step } } end) or {}
                for i = 1, #edges - 3, 4 do
                    local key = string.format("%.2f,%.2f,%.2f,%.2f", edges[i], edges[i + 1], edges[i + 2], edges[i + 3])
                    if not seen[key] then
                        seen[key] = true
                        walls[#walls + 1] = key
                    end
                end
            end
        end

        result.floors[#result.floors + 1] = {
            index = floor.floorIndex,
            name = floor.description,
            --rows from the top (y2) down; each is space-separated altitudes from x1.
            elevation = any and rows or nil,
            walls = walls,
        }
    end

    for _, floor in ipairs(map.floors or {}) do
        local zones = Try(function() return floor.markupZones end) or {}
        local parent = Try(function() return floor.parentFloor end)
        local floorIndex = floor.floorIndex
        if parent ~= nil then
            for _, f in ipairs(map.floorsWithoutLayers or {}) do
                if f.floorid == parent then
                    floorIndex = f.floorIndex
                end
            end
        end
        for zoneid, zone in pairs(zones) do
            if zone.category == nil then
                local kw = keywords[zone.keyword]
                local locs = {}
                for _, loc in ipairs(zone.locs or {}) do
                    locs[#locs + 1] = string.format("%d,%d", loc.x, loc.y)
                end
                result.zones[#result.zones + 1] = {
                    id = zoneid,
                    floor = floorIndex,
                    kind = (kw ~= nil and kw.name) or zone.keywordName,
                    visible = zone.playerVisible,
                    locs = table.concat(locs, " "),
                }
            end
        end
    end
    return result
end

-- ---------------------------------------------------------------------------
-- History entries
-- ---------------------------------------------------------------------------

--- Copies every new or rewritten History entry on the maps this game has used.
local function CollectEntries()
    local rec = g_rec
    if rec == nil then
        return
    end
    rec.maps[game.currentMapId] = true
    rec.maps[History.NO_MAP] = true
    --every look that finds new entries is one batch: the frame taken right after
    --carries the same number, so the page shows each entry with the board as it
    --stood once that entry had happened (damage at once, not at the turn's end).
    local batch = rec.batch + 1
    local foundNew = false
    for mapid, _ in pairs(rec.maps) do
        for key, raw in pairs(History.RawEntries(mapid)) do
            --keys start with the server time in ms, zero padded: text order is time order.
            --History culls old entries; the copy here keeps them.
            if type(raw) == "string" and type(key) == "string" and key >= rec.sinceKey then
                local held = rec.entries[key]
                if held == nil or held.raw ~= raw then
                    local c = held ~= nil and held.c or batch
                    if held == nil then
                        rec.entryOrder[#rec.entryOrder + 1] = key
                        rec.orderSorted = false
                        foundNew = true
                    end
                    rec.entries[key] = { map = mapid, raw = raw, c = c }
                    rec.entriesChanged = true
                    if rec.lastKey == nil or key > rec.lastKey then
                        rec.lastKey = key
                    end
                end
            end
        end
    end
    if foundNew then
        rec.batch = batch
    end
end

--- The roll-dialog hover texts the entries name, stored once per id.
--- @return table<string, string>
local function HoverTexts()
    local rec = g_rec
    local result = {}
    if rec == nil then
        return result
    end
    for _, key in ipairs(rec.entryOrder) do
        local held = rec.entries[key]
        for id in string.gmatch(held.raw, '"hover"%s*:%s*"([^"]+)"') do
            if result[id] == nil then
                result[id] = Try(function() return History.HoverText(held.map, id) end)
            end
        end
    end
    return result
end

-- ---------------------------------------------------------------------------
-- Starting, ending, uploading
-- ---------------------------------------------------------------------------

--- A new, unguessable replay id: 12 lower-case hex characters.
--- @return string
local function NewReplayId()
    local guid = string.gsub(dmhub.GenerateGuid(), "-", "")
    return string.lower(string.sub(guid, 1, 12))
end

--- The earliest moment this game's own entries can come from, as a History key
--- prefix: the first member's arrival (older entries came with the map).
--- @return string
local function SinceKey()
    --arrivals are stamped with dmhub.serverTime: seconds, but not from the
    --Unix epoch that History keys use. Convert through the current offset.
    local function ToKeyMs(serverSeconds)
        return serverSeconds * 1000 + (NowMs() - dmhub.serverTime * 1000)
    end
    local earliest = nil
    pcall(function()
        for _, t in pairs(StateDoc().data.arrived or {}) do
            local seconds = tonumber(t)
            if seconds ~= nil then
                local ms = ToKeyMs(seconds)
                if earliest == nil or ms < earliest then
                    earliest = ms
                end
            end
        end
    end)
    --an authoring test replays the same map again and again: never reach
    --back past this test's own start.
    pcall(function()
        local test = EncounterOfTheWeekGame.GetTest()
        local started = test ~= nil and tonumber(test.startedAt) or nil
        if started ~= nil then
            local ms = ToKeyMs(started)
            if earliest == nil or ms > earliest then
                earliest = ms
            end
        end
    end)
    if earliest == nil then
        earliest = NowMs()
    end
    --a minute of slack for clocks.
    return string.format("%013d", math.max(0, math.floor(earliest - 60000)))
end

--- Starts recording. fresh: always a new replay (the next encounter in the same game);
--- otherwise this client's own earlier replay carries on (after a Lua reload).
--- @param fresh boolean
local function Begin(fresh)
    local doc = StateDoc()
    local stamped = doc.data.replay
    local id = nil
    if not fresh and type(stamped) == "table" and stamped.by == dmhub.userid and type(stamped.id) == "string" then
        id = stamped.id
    else
        id = NewReplayId()
        doc:BeginChange()
        doc.data.replay = { id = id, by = dmhub.userid }
        doc:CompleteChange("Match replay", { undoable = false })
    end

    g_rec = {
        id = id,
        gameid = dmhub.gameid,
        started = NowMs(),
        sinceKey = SinceKey(),
        late = not fresh and type(stamped) == "table" and stamped.by ~= dmhub.userid,
        maps = {},
        entries = {},
        entryOrder = {},
        orderSorted = true,
        entriesChanged = false,
        collectSeq = nil,
        notHostSince = nil,
        lastKey = nil,
        frames = {},
        lastSigs = {},
        lastGlobalSig = nil,
        lastIniSig = nil,
        iniHero = {},
        batch = 0,
        moves = {},
        pathGuids = {},
        status = {},
        statusIndex = {},
        framesSinceFull = KEYFRAME_EVERY,
        lastFullMap = nil,
        roster = {},
        statQueue = {},
        statBlocks = {},
        mapData = {},
        seq = nil,
        seqChangedAt = 0,
        pendingFrame = true,
        outcome = nil,
        decidedQueue = nil,
        ignoreDecided = nil,
        finalizeAt = nil,
        uploads = 0,
        lastUpload = nil,
        uploading = false,
        image = nil,
        webScenes = {},
        webSceneCount = 0,
        --shared pictures (see PumpPics): key -> job.
        pics = {},
        picCount = 0,
        picChecking = false,
        picUploads = 0,
        picMaking = 0,
        picScanAt = 0,
        picFlush = nil,
    }
    if fresh then
        local decided = doc.data.decided
        g_rec.ignoreDecided = type(decided) == "table" and decided.runId or nil
    end
    printf("REPLAY:: recording match replay %s", id)
end

--- Records the replay's address (or its failure) for every client's victory screen.
--- @param fields table
local function StampReplay(fields)
    local rec = g_rec
    if rec == nil then
        return
    end
    local doc = StateDoc()
    local current = doc.data.replay
    if type(current) ~= "table" or current.id ~= rec.id then
        return
    end
    doc:BeginChange()
    for k, v in pairs(fields) do
        doc.data.replay[k] = v
    end
    doc:CompleteChange("Match replay", { undoable = false })
end

--- Map id -> the id of its uploaded web map (served at /m/<id>), for the page.
--- @param rec table
--- @return table<string, string>|nil
local function SceneIds(rec)
    local result = nil
    for mapid, scene in pairs(rec.webScenes) do
        if scene.sceneid ~= nil then
            result = result or {}
            result[mapid] = scene.sceneid
        end
    end
    return result
end

--- The whole upload, as one table.
--- @return table
local function Bundle()
    local rec = g_rec
    ---@cast rec -nil
    local eotw = EncounterOfTheWeekGame
    local info = Try(function() return eotw.EncounterInfo() end) or {}
    local data = StateDoc().data

    if not rec.orderSorted then
        table.sort(rec.entryOrder)
        rec.orderSorted = true
    end
    local entries = {}
    for _, key in ipairs(rec.entryOrder) do
        local held = rec.entries[key]
        entries[#entries + 1] = { k = key, map = held.map, j = held.raw, c = held.c }
    end

    --the bundle is public to anyone with the link, so account ids are replaced by
    --stand-ins ("p1", "p2", ...) that only tie a hero to its player's name.
    local players = {}
    local alias = {}
    for _, uid in ipairs(dmhub.users or {}) do
        local session = Try(function() return dmhub.GetSessionInfo(uid) end)
        alias[uid] = "p" .. (#players + 1)
        players[#players + 1] = { id = alias[uid], name = session ~= nil and session.displayName or nil }
    end
    local roster = {}
    for charid, entry in pairs(rec.roster) do
        if entry.player ~= nil then
            local copy = {}
            for k, v in pairs(entry) do
                copy[k] = v
            end
            copy.player = alias[entry.player]
            entry = copy
        end
        roster[charid] = entry
    end

    return {
        v = FORMAT_VERSION,
        id = rec.id,
        encounter = {
            title = info.title,
            key = data.encounterMap,
            moduleid = info.moduleid,
            practice = Try(function() return eotw.IsPracticeGame() end) == true or nil,
            challenge = Try(function() return eotw.IsChallenge() end) == true or nil,
            deadly = Try(function() return eotw.IsDeadly() end) == true or nil,
            casual = Try(function() return eotw.IsCasual() end) == true or nil,
            --difficulty notches over the encounter as written (Challenge Mode's included)
            notches = Try(function() return eotw.Notches() end),
        },
        victory = rec.victory,
        outcome = rec.outcome,
        started = rec.started,
        ended = NowMs(),
        partial = rec.late or nil,
        players = players,
        entries = entries,
        hovers = HoverTexts(),
        frames = rec.frames,
        moves = rec.moves,
        status = rec.status,
        roster = roster,
        statBlocks = rec.statBlocks,
        maps = rec.mapData,
        image = rec.image,
        scenes = SceneIds(rec),
    }
end

local function Upload()
    local rec = g_rec
    if rec == nil or rec.uploading then
        return
    end
    rec.uploading = true
    rec.entriesChanged = false
    rec.uploads = rec.uploads + 1
    rec.lastUpload = dmhub.Time()
    local id = rec.id
    local bundle = Bundle()
    printf("REPLAY:: uploading %s: %d entries, %d frames", id, #bundle.entries, #bundle.frames)
    net.GameServerRequest{
        backend = EncounterReplay.testBackend,
        path = "/replay/" .. id,
        method = "PUT",
        data = bundle,
        success = function(response)
            if g_rec == nil or g_rec.id ~= id then
                return
            end
            g_rec.uploading = false
            local url = type(response) == "table" and response.url or nil
            printf("REPLAY:: uploaded %s -> %s", id, tostring(url))
            if url ~= nil then
                StampReplay({ url = url, failed = false })
            end
        end,
        error = function(message, status)
            if g_rec == nil or g_rec.id ~= id then
                return
            end
            g_rec.uploading = false
            printf("REPLAY:: upload of %s failed (%s): %s", id, tostring(status), tostring(message))
            StampReplay({ failed = true })
        end,
    }
end

--- Ends each web map recording and queues copies of the images it uses (their final
--- sizes). Returns the finished scenes to send: {scene, result}.
--- @return table[]
local function FinishWebScenes()
    local rec = g_rec
    local finished = {}
    if rec == nil then
        return finished
    end
    for _, scene in pairs(rec.webScenes) do
        local recording = scene.recording
        if recording ~= nil then
            scene.recording = nil
            local result = Try(function() return recording:Finish() end)
            if result ~= nil then
                result.changeCount = recording.changeCount
                for _, img in ipairs(result.images or {}) do
                    QueueMapPic(img)
                end
                finished[#finished + 1] = { scene = scene, result = result }
            end
        end
    end
    return finished
end

--- Uploads each finished web map to /m/<replay id>map<n>, one after another, then
--- calls done. Its image copies are shared pictures, sent by PumpPics.
--- @param finished table[] from FinishWebScenes
--- @param done function
local function UploadWebScenes(finished, done)
    local id = g_rec ~= nil and g_rec.id or nil
    local index = 0
    local function Next()
        if mod.unloaded or g_rec == nil or g_rec.id ~= id then
            return
        end
        index = index + 1
        local item = finished[index]
        if item == nil then
            done()
            return
        end
        local scene, result = item.scene, item.result
        local sceneid = id .. "map" .. scene.index
        printf("REPLAY:: uploading web map %s: %d changes, %d bytes", sceneid, result.changeCount or 0, result.bytes)
        net.GameServerRequest{
            backend = EncounterReplay.testBackend,
            path = "/m/" .. sceneid .. "/scene",
            method = "PUT",
            file = result.file,
            contentType = "application/json",
            success = function()
                scene.sceneid = sceneid
                Next()
            end,
            error = function(message, status)
                printf("REPLAY:: web map upload failed (%s): %s", tostring(status), tostring(message))
                Next()
            end,
        }
    end
    Next()
end

--- Calls done once every shared picture is sent (or given up on), or after
--- PIC_FLUSH_SECONDS. Step drives it.
--- @param done function
local function FlushPics(done)
    local rec = g_rec
    if rec == nil then
        return
    end
    rec.picFlush = { done = done, deadline = dmhub.Time() + PIC_FLUSH_SECONDS }
end

--- Renders the map (no tokens) and uploads the picture, then the bundle that
--- names it.
--- The victory or defeat screen as plain data, for the replay's overview page:
--- every hero and monster card it shows (role, Stamina, Recoveries, Victories),
--- each card's art queued as a picture (card.pic once it is up, card.rect its crop).
--- @param rec table
local function CaptureVictory(rec)
    local vs = rawget(_G, "DSVictoryScreen")
    if vs == nil then
        return
    end
    local snap = Try(function() return vs.GetShownSnapshot() end)
    if snap == nil then
        --this machine did not show the screen: work it out from the encounter.
        snap = Try(function()
            local q = dmhub.initiativeQueue
            local live = q ~= nil and q:try_get("liveEncounter") or nil
            if type(live) ~= "table" then
                return nil
            end
            return vs.CaptureSnapshot(live, rec.outcome)
        end)
    end
    local saved = snap ~= nil and Try(function() return vs.SavedSnapshot(snap) end) or nil
    if type(saved) ~= "table" then
        return
    end
    for _, list in ipairs({ saved.heroes or {}, saved.monsters or {} }) do
        for _, card in ipairs(list) do
            local img, r = card.portrait, card.portraitRect
            card.portrait = nil
            card.portraitRect = nil
            if type(r) == "table" then
                card.rect = { r.x1, r.y1, r.x2, r.y2 }
            end
            QueuePic(img, card.rect, VICTORY_PORTRAIT_SIZE, card)
        end
    end
    rec.victory = saved
end

local function UploadMapImageThenBundle()
    local rec = g_rec
    if rec == nil then
        return
    end
    local id = rec.id
    local mapid = game.currentMapId
    dmhub.MapExport:CapturePreview{
        maxDimension = MAP_IMAGE_SIZE,
        quality = 85,
        complete = function(path, bounds)
            if g_rec == nil or g_rec.id ~= id then
                return
            end
            net.GameServerRequest{
                backend = EncounterReplay.testBackend,
                path = "/replay/" .. id .. "/map",
                method = "PUT",
                file = path,
                contentType = "image/jpeg",
                success = function()
                    if g_rec == nil or g_rec.id ~= id then
                        return
                    end
                    --bounds: the floor-space area the picture shows, for placing it under the board.
                    g_rec.image = { map = mapid, bounds = bounds }
                    Upload()
                end,
                error = function(message, status)
                    printf("REPLAY:: map picture upload failed (%s): %s", tostring(status), tostring(message))
                    Upload()
                end,
            }
        end,
        error = function(message)
            printf("REPLAY:: map picture capture failed: %s", tostring(message))
            Upload()
        end,
    }
end

--- The decided outcome, "victory" or "defeat", or nil while it is open.
--- @return string|nil
local function DecidedOutcome()
    local outcome = nil
    pcall(function()
        local q = dmhub.initiativeQueue
        if q ~= nil and not q.hidden then
            local live = q:try_get("liveEncounter")
            if type(live) == "table" then
                outcome = live:GetAwardedOutcome()
            end
        end
    end)
    if outcome ~= nil then
        return outcome
    end
    pcall(function()
        local decided = StateDoc().data.decided
        --a fresh replay ignores the decision of the encounter before it.
        if type(decided) == "table" and g_rec ~= nil and g_rec.ignoreDecided ~= nil and decided.runId == g_rec.ignoreDecided then
            return
        end
        if type(decided) == "table" and (decided.outcome == "victory" or decided.outcome == "defeat") then
            outcome = decided.outcome
        end
    end)
    return outcome
end

-- ---------------------------------------------------------------------------
-- The tick
-- ---------------------------------------------------------------------------

--- The running combat's id, or nil out of combat.
--- @return string|nil
local function QueueGuid()
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then
        return nil
    end
    return q.guid
end

--- Is this client the one that records? The same host that runs the
--- encounter (its outcome, the Monster AI).
--- @return boolean
local function IsRecorder()
    local eotw = rawget(_G, "EncounterOfTheWeekGame")
    if eotw == nil or not eotw.IsEotwGame() then
        return false
    end
    local mapid = game.currentMapId
    if mapid == nil then
        return false
    end
    return MapScript.IsElectedHost(mapid) == true
end

local function Step()
    local now = dmhub.Time()
    if not IsRecorder() then
        --another client records now; anything held here would never be sent. A short
        --gap (a map change, the election settling) keeps the recording.
        if g_rec ~= nil then
            g_rec.notHostSince = g_rec.notHostSince or now
            if now - g_rec.notHostSince > HOST_GRACE_SECONDS then
                g_rec = nil
            end
        end
        return
    end
    if g_rec == nil or g_rec.gameid ~= dmhub.gameid then
        Begin(false)
    end
    local rec = g_rec
    ---@cast rec -nil
    rec.notHostSince = nil

    --History only changes when the game does.
    local seq = dmhub.gameContentUpdateSeq
    if seq ~= rec.collectSeq then
        rec.collectSeq = seq
        CollectEntries()
    end

    local mapid = game.currentMapId
    if rec.mapData[mapid] == nil then
        rec.mapData[mapid] = CaptureMap()
    end

    if seq ~= rec.seq then
        rec.seq = seq
        rec.seqChangedAt = now
        rec.pendingFrame = true
        --at once, mid-action too: the entries just collected show their effect.
        TakeFrame()
    end
    if rec.pendingFrame and now - rec.seqChangedAt >= QUIET_SECONDS and not Busy() then
        rec.pendingFrame = false
        TakeFrame()
    end

    BuildNextStatBlock()

    --shared pictures go up during the match (see PumpPics).
    if rec.picScanAt <= now then
        rec.picScanAt = now + PIC_SCAN_SECONDS
        ScanWebScenePics()
    end
    PumpPics(rec.picFlush ~= nil)
    local flush = rec.picFlush
    if flush ~= nil and (not PicsBusy() or now >= flush.deadline) then
        rec.picFlush = nil
        if PicsBusy() then
            printf("REPLAY:: sending the replay before every picture is up")
        end
        flush.done()
    end

    --the end: wait for the award lines, then send it all. Later lines go again.
    if rec.outcome == nil then
        local outcome = DecidedOutcome()
        if outcome ~= nil then
            rec.outcome = outcome
            rec.decidedQueue = QueueGuid()
            rec.finalizeAt = now + FINALIZE_DELAY
        end
    elseif rec.lastUpload ~= nil and not rec.uploading and QueueGuid() ~= nil
        and QueueGuid() ~= rec.decidedQueue then
        --a new combat in the same game (a series' next part here): a replay of its own.
        Begin(true)
    elseif rec.finalizeAt ~= nil and now >= rec.finalizeAt and #rec.statQueue == 0 then
        rec.finalizeAt = nil
        TakeFrame()
        --walls may have been broken since the start.
        rec.mapData[mapid] = CaptureMap() or rec.mapData[mapid]
        --the web maps and the last pictures go up side by side; the replay itself after both.
        local id = rec.id
        local waiting = 2
        local function OneDone()
            waiting = waiting - 1
            if waiting == 0 and g_rec ~= nil and g_rec.id == id then
                UploadMapImageThenBundle()
            end
        end
        local finished = FinishWebScenes()
        UploadWebScenes(finished, OneDone)
        --before the flush, so the card art goes up with the last pictures
        CaptureVictory(rec)
        FlushPics(OneDone)
    elseif rec.finalizeAt == nil and rec.lastUpload ~= nil and rec.entriesChanged and not rec.uploading
        and rec.uploads <= MAX_REUPLOADS and now - rec.lastUpload >= REUPLOAD_SECONDS then
        TakeFrame()
        Upload()
    end
end

local function Tick()
    if mod.unloaded then
        return
    end
    dmhub.Schedule(POLL_SECONDS, Tick)
    local ok, err = pcall(Step)
    if not ok then
        printf("REPLAY:: recorder error: %s", tostring(err))
    end
end

dmhub.Schedule(POLL_SECONDS, Tick)

-- ---------------------------------------------------------------------------
-- The victory and defeat screen
-- ---------------------------------------------------------------------------

--- What the victory screen should offer: the replay's address once it is
--- saved, "saving" while it is not, "failed" if it could not be.
--- @return string, string|nil
function EncounterReplay.Status()
    local status, url = "none", nil
    pcall(function()
        local replay = StateDoc().data.replay
        if type(replay) == "table" then
            if type(replay.url) == "string" then
                status, url = "ready", replay.url
            elseif replay.failed then
                status = "failed"
            else
                status = "saving"
            end
        end
    end)
    return status, url
end

dmhub.Schedule(0, function()
    if mod.unloaded or rawget(_G, "DSVictoryScreen") == nil then
        return
    end
    DSVictoryScreen.RegisterFooterPanel("eotw-replay", function(outcome, pressProceed)
        if not EncounterOfTheWeekGame.IsEotwGame() then
            return nil
        end
        local shownStatus = nil
        local copiedUntil = 0

        local infoLabel = gui.Label{
            text = UIText.T("encounter.replay.saving"),
            fontSize = 16,
            color = "#efe4cc",
            width = "100%",
            height = "auto",
            tmargin = 4,
            textAlignment = "center",
            textWrap = true,
        }

        local viewButton = gui.Button{
            classes = { "sizeM" },
            text = UIText.T("encounter.replay.view"),
            width = 200,
            height = 44,
            rmargin = 8,
            click = function(element)
                local status, url = EncounterReplay.Status()
                if status == "ready" and url ~= nil then
                    audio.FireSoundEvent("Mouse.Click")
                    dmhub.OpenURL(url)
                end
            end,
        }

        local copyButton = gui.Button{
            classes = { "sizeM" },
            text = UIText.T("encounter.replay.copy"),
            width = 200,
            height = 44,
            lmargin = 8,
            click = function(element)
                local status, url = EncounterReplay.Status()
                if status == "ready" and url ~= nil then
                    audio.FireSoundEvent("Mouse.Click")
                    dmhub.CopyToClipboard(url)
                    element.text = UIText.T("encounter.replay.copied")
                    copiedUntil = dmhub.Time() + 2
                end
            end,
        }

        local buttons = gui.Panel{
            width = "auto",
            height = "auto",
            flow = "horizontal",
            halign = "center",
            tmargin = 10,
            viewButton,
            copyButton,
        }

        local function Refresh()
            local status = EncounterReplay.Status()
            local ready = status == "ready"
            viewButton:SetClass("disabled", not ready)
            copyButton:SetClass("disabled", not ready)
            buttons:SetClass("collapsed", status == "failed")
            if status ~= shownStatus then
                shownStatus = status
                if status == "ready" then
                    infoLabel.text = UIText.T("encounter.replay.ready")
                elseif status == "failed" then
                    infoLabel.text = UIText.T("encounter.replay.failed")
                else
                    infoLabel.text = UIText.T("encounter.replay.saving")
                end
            end
            if copiedUntil > 0 and dmhub.Time() > copiedUntil then
                copiedUntil = 0
                copyButton.text = UIText.T("encounter.replay.copy")
            end
        end

        return gui.Panel{
            width = 640,
            height = "auto",
            flow = "vertical",
            halign = "center",
            tmargin = 8,
            pad = 16,
            borderBox = true,
            bgimage = "panels/square.png",
            bgcolor = "#120f0bdd",
            border = 1,
            borderColor = "#d9b56a",
            cornerRadius = 8,
            thinkTime = 0.25,
            create = function(element)
                Refresh()
            end,
            think = function(element)
                Refresh()
            end,
            gui.Label{
                text = UIText.T("encounter.replay.title"),
                fontSize = 22,
                bold = true,
                color = "#ffd66b",
                width = "100%",
                height = "auto",
                textAlignment = "center",
            },
            infoLabel,
            buttons,
        }
    end)
end)
