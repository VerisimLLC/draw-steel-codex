--Run from the codex root: ../dependencies/lua/bin/lua.exe tests/ai_camera_focus_test.lua (Lua 5.1 works too)
--The monster-turn camera (2026-11-28), all behind the dev setting
--dev:aicamera; off, the camera behaves as before. On:
--  * the AI publishes each shot (monsterAICamera) instead of pulling every
--    player's view with SyncCamera: a monster starting its turn, a villain
--    action, each move before it runs, and the heroes still to act;
--  * every machine follows a shot by its player's choice (/aicamera every |
--    big | off), judged against its own view's 16:9 frame;
--  * a move is framed from its preview: actors, where they move, targets
--    and area squares (hidden creatures left out), as a hold, pan or zoom.
local function readAll(path)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a")
    file:close()
    return source
end
local function section(source, first, last)
    local start = assert(source:find(first, 1, true), first)
    local finish = assert(source:find(last, start + #first, true), last)
    return source:sub(start, finish - 1)
end
--Mocks of real globals go through rawset so LuaLS does not retype them codex-wide.
local function stub(name, value) rawset(_G, name, value) end
local checks = 0
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end
local function loadChunk(src)
    ---@diagnostic disable-next-line: deprecated -- loadstring keeps the test running on Lua 5.1 too
    assert((loadstring or load)(src))()
end

local aiSource = readAll("Monster AI/MonsterAI.lua")
local panelSource = readAll("Monster AI/MonsterAIPanel.lua")

--=== Stubs ===
local calls = {}
local tokensById = {}
local coroutines = {}
local dmhubStub = {
    cameraUsableBounds = {x1 = 0, y1 = 0, x2 = 40, y2 = 10},
    serverTime = 1000,
    CenterOnToken = function(charid) calls[#calls+1] = "center:" .. charid; return true end,
    CenterOnLoc = function(args) calls[#calls+1] = string.format("pan:%d,%d", args.x, args.y) end,
    FrameMapArea = function(args)
        calls[#calls+1] = string.format("zoom:%d,%d,%d,%d", args.x1, args.y1, args.x2, args.y2)
    end,
    SyncCamera = function() calls[#calls+1] = "sync" end,
    GetTokenById = function(charid) return tokensById[charid] end,
    Coroutine = function(fn) coroutines[#coroutines+1] = fn end,
}
stub("dmhub", dmhubStub)

local docs = {}
local modStub = {unloaded = false}
function modStub:GetDocumentSnapshot(id)
    docs[id] = docs[id] or {data = {}}
    local doc = docs[id]
    doc.BeginChange = function() end
    doc.CompleteChange = function() doc.changes = (doc.changes or 0) + 1 end
    return doc
end
stub("mod", modStub)
local neutralDocs = {}
stub("CreatureCache", {RegisterRulesNeutralDocument = function(id) neutralDocs[id] = true end})
local macros = {}
stub("Commands", {RegisterMacro = function(def) macros[def.name] = def end})
local realPrint = print
stub("print", function() end)

local values = {["dev:aicamera"] = true}
local declared = {}
stub("setting", function(def)
    declared[def.id] = def
    if values[def.id] == nil then
        values[def.id] = def.default
    end
    return {
        Get = function() return values[def.id] end,
        Set = function(_, v) values[def.id] = v end,
    }
end)

local slept = 0
local previewsOn = false
local logged = {}
local AI = {
    TokenIsLiveCombatant = function(token) return token ~= nil and token.valid end,
    Sleep = function(seconds) slept = slept + seconds end,
    PlanPreviewsOn = function() return previewsOn end,
}
AI.__index = AI
function AI:try_get(key) return rawget(self, key) end
function AI:LogDecision(event, info) logged[#logged+1] = {event = event, info = info} end
stub("MonsterAI", AI)
local hiddenIds = {}
stub("HiddenFromPlayers", function(token) return hiddenIds[token.charid] == true end)

loadChunk(section(aiSource, "local g_cameraSetting = setting{", "-- A mounted rider plans"))
loadChunk(section(aiSource, "--dev:aicamera frames each beat", "--- Show `preview` to the table"))

local camera = function() return docs["monsterAICamera"] and docs["monsterAICamera"].data or {} end

local function tok(charid, x, y, size)
    local t = {charid = charid, valid = true, hasTokenOnThisMap = true, pos = {x = x, y = y}, tileSize = size or 1}
    tokensById[charid] = t
    return t
end
--Map tokens whose squares are their world positions less a half (size 1).
local function loc(x, y) return {x = x, y = y} end
local function mapTok(charid, x, y)
    local t = tok(charid, x + 0.5, y + 0.5)
    t.loc = loc(x, y)
    t.locsOccupying = {t.loc}
    function t:LocsOccupyingWhenAt(l) return {l} end
    function t:PosAtLoc(l) return {x = l.x + 0.5, y = l.y + 0.5} end
    return t
end

--=== Settings ===
local def = declared["dev:aicamera"]
check(def ~= nil and def.default == false and def.editor == nil and def.storage == "preference",
    "dev:aicamera is a hidden preference, off by default")
def = declared["monsterai:followcamera"]
check(def ~= nil and def.default == "every" and def.editor == nil and def.storage == "preference",
    "Follow monster turns: a hidden preference of each player's, every beat by default")
check(neutralDocs["monsterAICamera"], "the camera document never rebuilds creatures")
check(#coroutines == 1, "every machine starts a camera watcher")

--/aicamera sets this player's choice.
check(AI.FollowChoice() == "every", "default: every beat")
macros.aicamera.command(" BIG ")
check(AI.FollowChoice() == "big", "/aicamera big")
macros.aicamera.command("sideways")
check(AI.FollowChoice() == "big", "an unknown word changes nothing")
macros.aicamera.command("off")
check(AI.FollowChoice() == "off", "/aicamera off")
macros.aicamera.command("every")
check(AI.FollowChoice() == "every", "/aicamera every")
--Who follows what.
check(AI.FollowsFocus("every", {big = false}) and AI.FollowsFocus("every", {big = true}), "every: all shots")
check(AI.FollowsFocus("big", {big = true}) and not AI.FollowsFocus("big", {big = false}), "big: big moments only")
check(not AI.FollowsFocus("off", {big = true}), "off: none")

--=== The shared frame ===
--A 40 x 10 screen holds a 16:9 frame 10 high, 17.8 wide, centred (11.1..28.9).
local frame = AI.SharedCameraFrame(dmhubStub.cameraUsableBounds)
check(math.abs(frame.y2 - frame.y1 - 10) < 1e-6, "frame keeps the full height of a wide screen")
check(math.abs((frame.x2 - frame.x1) - 160/9) < 1e-6, "frame is 16:9")
check(math.abs((frame.x1 + frame.x2)*0.5 - 20) < 1e-6, "frame is centred")
local tall = AI.SharedCameraFrame({x1 = 0, y1 = 0, x2 = 16, y2 = 30})
check(math.abs(tall.x2 - tall.x1 - 16) < 1e-6 and math.abs(tall.y2 - tall.y1 - 9) < 1e-6, "tall screen: full width, 9 high")
check(AI.SharedCameraFrame(nil) == nil, "no view, no frame")
check(AI.SharedCameraFrame({x1 = 0, y1 = 0, x2 = 0, y2 = 5}) == nil, "empty view, no frame")
check(AI.FrameHoldsToken(frame, tok("a", 20, 5)), "middle token is held")
check(not AI.FrameHoldsToken(frame, tok("b", 36, 5)), "token at the Director's wide edge is not")
check(not AI.FrameHoldsToken(frame, tok("c", 20, 9.8)), "token half off the bottom is not")
check(not AI.FrameHoldsToken(frame, tok("d", 20, 5, 12)), "a token bigger than the frame is not")
local offMap = tok("e", 20, 5); offMap.hasTokenOnThisMap = false
check(not AI.FrameHoldsToken(frame, offMap), "a token off this map is not")
local spread = {tok("w", 2, 5), tok("m", 21, 5), tok("e2", 38, 5)}
check(AI.TokenNearestMiddle(spread).charid == "m", "the middle hero is picked")
check(AI.TokenNearestMiddle({}) == nil, "no tokens, no pick")
check(AI.TokenNearestMiddle({offMap}) == nil, "tokens off this map are skipped")

--=== Host: publishing, not syncing ===
local ai = setmetatable({}, AI)
calls, slept = {}, 0
check(ai:FocusCameraOnActor(tok("near", 20, 5)) == false, "actor in the Director's frame")
check(#calls == 0, "turn start: the host moves no one's camera directly")
check(camera().kind == "actor" and camera().big == true and camera().charids[1] == "near", "turn start: published as a big moment")
check(slept == 0.5, "actor in frame: a short wait")
local seqBefore = camera().seq
ai:FocusCameraOnActor(tokensById["near"])
check(camera().seq == seqBefore, "the same actor is not published again")
slept = 0
check(ai:FocusCameraOnActor(tok("edge", 37, 5)) == true, "actor on the Director's wide edge")
check(#calls == 0 and camera().charids[1] == "edge" and slept == 1, "edge actor: published, the full wait")
local dead = tok("dead", 30, 5); dead.valid = false
seqBefore = camera().seq
check(ai:FocusCameraOnActor(dead) == false and camera().seq == seqBefore, "a dead actor is not published")
check(type(camera().at) == "number", "a shot carries its time")

--End of turn: the heroes yet to act.
seqBefore = camera().seq
check(AI.ShowHeroesYetToAct({}) == false and camera().seq == seqBefore, "no hero left: nothing published")
check(AI.ShowHeroesYetToAct(spread) == true and #calls == 0, "heroes: published, no direct camera move")
check(camera().kind == "heroes" and camera().big == false and #camera().charids == 3, "heroes: every beat, all three")

--Villain actions and the panel, by the source.
local villain = section(aiSource, "VILLAIN ACTION SELECTED", "DramaticBanner.Show")
check(villain:find('PublishCameraFocus{kind = "villain", big = true', 1, true) ~= nil, "villain action: published as a big moment")
check(villain:find("if MonsterAI.CameraFixesOn() then", 1, true) ~= nil and villain:find("dmhub.CenterOnToken", 1, true) ~= nil,
    "villain action: behind the setting, the old centre otherwise")
check(villain:find("SyncCamera", 1, true) == nil, "villain action: never syncs")
local panelGate = section(panelSource, "if MonsterAI.CameraFixesOn() then", "--center back on a player.")
check(panelGate:find("MonsterAI.ShowHeroesYetToAct(yetToAct)", 1, true) ~= nil, "panel: setting on shows every hero yet to act")
check(panelSource:find("centerOn = tok", 1, true) ~= nil, "panel: setting off keeps the old jump")

--=== Each machine: applying a shot to its own view ===
calls = {}
check(AI.ApplyCameraFocus({kind = "actor", charids = {"near"}}) == "stay" and #calls == 0, "actor in my frame: stay")
check(AI.ApplyCameraFocus({kind = "actor", charids = {"edge"}}) == "center" and calls[1] == "center:edge", "actor out of my frame: centre")
calls = {}
check(AI.ApplyCameraFocus({kind = "villain", charids = {"near"}}) == "center" and calls[1] == "center:near",
    "villain: always centred, even in frame")
check(AI.ApplyCameraFocus({kind = "actor", charids = {"nobody"}}) == "none", "an unknown creature: nothing")
calls = {}
check(AI.ApplyCameraFocus({kind = "heroes", charids = {"near", "a"}}) == "stay" and #calls == 0, "heroes all in my frame: stay")
check(AI.ApplyCameraFocus({kind = "heroes", charids = {"w", "m", "e2"}}) == "center" and calls[1] == "center:m",
    "heroes spread out: centre on the middle one")
check(AI.ApplyCameraFocus({kind = "heroes", charids = {}}) == "none", "no heroes: nothing")
calls = {}
check(AI.ApplyCameraFocus({kind = "beat", tiles = {x1 = 18, y1 = 4, x2 = 21, y2 = 6}, world = {x1 = 18, y1 = 4, x2 = 21, y2 = 6}}) == "stay"
    and #calls == 0, "beat in my frame: stay")
check(AI.ApplyCameraFocus({kind = "beat", tiles = {x1 = 46, y1 = 4, x2 = 51, y2 = 5}, world = {x1 = 46, y1 = 4, x2 = 51, y2 = 5}}) == "pan"
    and calls[1] == "pan:48,4", "beat out of my frame: pan")
calls = {}
check(AI.ApplyCameraFocus({kind = "beat", tiles = {x1 = -20, y1 = 4, x2 = 31, y2 = 5}, world = {x1 = -20, y1 = 4, x2 = 31, y2 = 5}}) == "zoom"
    and calls[1]:sub(1, 5) == "zoom:", "beat too wide for my frame: zoom")
check(AI.ApplyCameraFocus({kind = "beat"}) == "none", "a beat with no squares: nothing")
check(AI.ApplyCameraFocus({kind = "mystery"}) == "none", "an unknown kind: nothing")
--A different machine with a narrower view judges for itself.
dmhubStub.cameraUsableBounds = {x1 = 30, y1 = 0, x2 = 46, y2 = 9}
calls = {}
check(AI.ApplyCameraFocus({kind = "actor", charids = {"edge"}}) == "stay", "edge actor already in another machine's view: stay")
dmhubStub.cameraUsableBounds = {x1 = 0, y1 = 0, x2 = 40, y2 = 10}

--=== Each machine: watching for shots ===
local state = {}
calls = {}
check(AI.WatchCameraFocus(state) == nil and #calls == 0, "first look: note the sequence, replay nothing")
check(AI.WatchCameraFocus(state) == nil, "nothing new: nothing")
ai._tmp_focusedActorId = nil
AI.PublishCameraFocus{kind = "actor", big = true, charids = {"edge"}}
check(AI.WatchCameraFocus(state) == "center" and calls[1] == "center:edge", "a new shot is followed")
check(AI.WatchCameraFocus(state) == nil, "and only once")
--Big moments only.
macros.aicamera.command("big")
calls = {}
AI.PublishCameraFocus{kind = "heroes", big = false, charids = {"w", "m", "e2"}}
check(AI.WatchCameraFocus(state) == "off" and #calls == 0, "big: an every-beat shot is skipped")
AI.PublishCameraFocus{kind = "villain", big = true, charids = {"near"}}
check(AI.WatchCameraFocus(state) == "center", "big: a big moment is followed")
--Off.
macros.aicamera.command("off")
calls = {}
AI.PublishCameraFocus{kind = "villain", big = true, charids = {"near"}}
check(AI.WatchCameraFocus(state) == "off" and #calls == 0, "off: even a big moment is skipped")
macros.aicamera.command("every")
--A stale shot (a reconnect, a reload) is left alone.
AI.PublishCameraFocus{kind = "villain", big = true, charids = {"near"}}
dmhubStub.serverTime = dmhubStub.serverTime + 60
calls = {}
check(AI.WatchCameraFocus(state) == nil and #calls == 0, "a stale shot is ignored")
--The watcher loop survives a bad document.
local co = coroutine.create(coroutines[1])
docs["monsterAICamera"].data = {seq = 999, kind = "actor", charids = "not a list", at = dmhubStub.serverTime}
check(coroutine.resume(co), "the watcher runs")
docs["monsterAICamera"].data.seq = 1000
check(coroutine.resume(co), "and keeps running after a bad shot")
modStub.unloaded = true
coroutine.resume(co)
check(coroutine.status(co) == "dead", "and stops when the mod unloads")
modStub.unloaded = false

--=== Framing each beat ===
--Every move that builds a preview builds it for the camera too.
local _, guards = aiSource:gsub("self%.BeatPreviewsOn%(%)", "")
check(guards == 7, "all seven preview builders use BeatPreviewsOn (" .. guards .. ")")
local await = section(aiSource, "function MonsterAI:AwaitPlanPreview", "if preview == nil or not MonsterAI.PlanPreviewsOn()")
check(await:find("self:FrameBeat(preview)", 1, true) and await:find("MonsterAI.CameraFixesOn()", 1, true),
    "the preview wait frames the beat first, only with the setting on")

--Shots, from squares and a frame.
local shotFrame = {x1 = 0, y1 = 0, x2 = 16, y2 = 9}
local s = AI.BeatShot({x1 = 4, y1 = 3, x2 = 8, y2 = 5}, {x1 = 4, y1 = 3, x2 = 8, y2 = 5}, shotFrame)
check(s.kind == "hold" and s.hold == 0.5, "a beat already in frame: hold, short wait")
s = AI.BeatShot({x1 = 20, y1 = 3, x2 = 26, y2 = 6}, {x1 = 20, y1 = 3, x2 = 26, y2 = 6}, shotFrame)
check(s.kind == "pan" and s.x == 23 and s.y == 4, "a beat out of frame that fits: pan to its middle square")
check(s.hold > 1.5 and s.hold <= 3, "pan: the wait grows with the travel")
local nearPan = AI.BeatShot({x1 = 10, y1 = 3, x2 = 17, y2 = 5}, {x1 = 10, y1 = 3, x2 = 17, y2 = 5}, shotFrame)
check(nearPan.kind == "pan" and nearPan.hold < s.hold, "a shorter trip waits less")
s = AI.BeatShot({x1 = 0, y1 = 0, x2 = 30, y2 = 4}, {x1 = 0, y1 = 0, x2 = 30, y2 = 4}, shotFrame)
check(s.kind == "zoom", "a beat wider than the frame: zoom")
local w, h = s.rect.x2 - s.rect.x1, s.rect.y2 - s.rect.y1
check(s.rect.x1 <= -1 and s.rect.x2 >= 31 and math.abs(w/h - 16/9) < 0.2, "zoom: a 16:9 block round it with margin")
check(s.hold >= 2, "zoom: at least 2 s")
s = AI.BeatShot({x1 = 0, y1 = 0, x2 = 4, y2 = 20}, {x1 = 0, y1 = 0, x2 = 4, y2 = 20}, shotFrame)
check(s.kind == "zoom" and (s.rect.x2 - s.rect.x1) > (s.rect.y2 - s.rect.y1), "a tall beat still gets a wide 16:9 block")
check(AI.BeatShot({x1 = 0, y1 = 0, x2 = 1, y2 = 1}, {x1 = 0, y1 = 0, x2 = 1, y2 = 1}, nil) == nil, "no frame, no shot")

--Squares: the actor, where it moves, its targets and its area.
local beatAI = setmetatable({}, AI)
local goblin = mapTok("goblin", 30, 4)
local jennet = mapTok("jennet", 20, 5)
local tiles, world = beatAI:BeatSquares({
    actor = goblin, actors = {goblin},
    moves = {{token = goblin, to = loc(22, 4)}},
    targets = {jennet},
})
check(tiles.x1 == 20 and tiles.x2 == 31 and tiles.y1 == 4 and tiles.y2 == 6, "squares: actor, destination and target")
check(world.x1 == 20 and world.x2 == 31, "world box matches")
tiles = beatAI:BeatSquares({actor = goblin, actors = {goblin}, area = {locations = {loc(40, 8), loc(41, 9)}}})
check(tiles.x2 == 42 and tiles.y2 == 10, "squares: the area's squares count")
hiddenIds.goblin = true
tiles = beatAI:BeatSquares({actor = goblin, actors = {goblin}, moves = {{token = goblin, to = loc(22, 4)}}, targets = {jennet}})
check(tiles.x1 == 20 and tiles.x2 == 21, "a hidden actor and its move are left out")
check(beatAI:BeatSquares({actor = goblin, actors = {goblin}}) == nil, "nothing visible: no squares")
hiddenIds.goblin = nil
local g2 = mapTok("g2", 34, 7)
tiles = beatAI:BeatSquares({actor = goblin, actors = {goblin, g2}, moves = {}, attacks = {{target = jennet}}})
check(tiles.x1 == 20 and tiles.x2 == 35 and tiles.y2 == 8, "squad: all members and attack targets")

--FrameBeat publishes; the host's own watcher moves its camera like anyone's.
calls, slept, logged = {}, 0, {}
local farGoblin = mapTok("farGoblin", 50, 4)
check(beatAI:FrameBeat({actor = farGoblin, actors = {farGoblin}, moves = {{token = farGoblin, to = loc(46, 4)}}}) == true, "far beat published")
check(#calls == 0, "beat: the host moves no camera directly")
check(camera().kind == "beat" and camera().big == false and camera().tiles.x1 == 46 and camera().world.x2 == 51,
    "beat: its squares and world box, every beat")
check(slept >= 1.5 and logged[#logged].event == "CAMERA", "far beat: waits for the cameras and logs")
slept = 0
beatAI:FrameBeat({actor = mapTok("nearGoblin", 18, 4), actors = {tokensById["nearGoblin"]}, targets = {jennet}})
check(slept == 0.5, "beat in the Director's frame: a short wait")
beatAI:FrameBeat({actor = farGoblin, actors = {farGoblin}, malice = {cost = 3, pool = 5}})
check(camera().big == true, "a Malice move is a big moment")
previewsOn = true
slept = 0
beatAI:FrameBeat({actor = farGoblin, actors = {farGoblin}})
check(slept == 0.5, "previews on: the Proceed card is the wait")
previewsOn = false
seqBefore = camera().seq
check(beatAI:FrameBeat({}) == false and camera().seq == seqBefore, "empty preview: nothing published")
check(beatAI:FrameBeat({actor = {valid = true}, actors = {{charid = "x", valid = true}}}) == false, "a malformed preview does not throw")

--=== Setting off: the camera behaves as before ===
values["dev:aicamera"] = false
check(AI.CameraFixesOn() == false, "off reads as off")
local old = setmetatable({}, AI)
calls, slept = {}, 0
seqBefore = camera().seq
check(old:FocusCameraOnActor(tok("near2", 20, 5)) == false and #calls == 0, "off: an actor in view is left alone, no sync")
check(old:FocusCameraOnActor(tok("edge2", 37, 5)) == false and #calls == 0,
    "off: an actor on the Director's wide edge counts as in view")
check(old:FocusCameraOnActor(tok("far", 60, 5)) == true, "off: an actor off screen")
check(calls[1] == "center:far" and calls[2] == "sync" and slept == 1, "off: centre, sync and wait, as before")
check(camera().seq == seqBefore, "off: nothing published")

realPrint(string.format("ai_camera_focus_test: %d checks passed", checks))
