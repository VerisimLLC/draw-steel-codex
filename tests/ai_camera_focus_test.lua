--Run from the codex root: ../dependencies/lua/bin/lua.exe tests/ai_camera_focus_test.lua (Lua 5.1 works too)
--The monster-turn camera quick fixes (2026-11-28): a new actor always syncs
--every player's view, judged against a 16:9 frame rather than the Director's
--whole screen; villain actions sync; the end of a monster turn shows every
--hero still to act instead of one picked at random. All behind the dev
--setting dev:aicamera; off, the camera behaves as before.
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

local aiSource = readAll("Monster AI/MonsterAI.lua")
local panelSource = readAll("Monster AI/MonsterAIPanel.lua")

local calls = {}
local dmhubStub = {
    cameraUsableBounds = {x1 = 0, y1 = 0, x2 = 40, y2 = 10},
    CenterOnToken = function(charid) calls[#calls+1] = "center:" .. charid; return true end,
    SyncCamera = function() calls[#calls+1] = "sync" end,
}
stub("dmhub", dmhubStub)

local slept = 0
local AI = {
    TokenIsLiveCombatant = function(token) return token ~= nil and token.valid end,
    Sleep = function(seconds) slept = slept + seconds end,
}
AI.__index = AI
function AI:try_get(key) return rawget(self, key) end
stub("MonsterAI", AI)

local cameraOn = true
local declared = {}
stub("setting", function(def)
    declared[def.id] = def
    return {Get = function() return cameraOn end}
end)

local chunk = section(aiSource, "local g_cameraSetting = setting{", "-- A mounted rider plans")
---@diagnostic disable-next-line: deprecated -- loadstring keeps the test running on Lua 5.1 too
assert((loadstring or load)(chunk))()

local function tok(charid, x, y, size)
    return {charid = charid, valid = true, hasTokenOnThisMap = true, pos = {x = x, y = y}, tileSize = size or 1}
end

--The shared frame: a 40 x 10 screen holds a 16:9 frame 10 high, 17.8 wide, centred.
local frame = AI.SharedCameraFrame(dmhubStub.cameraUsableBounds)
check(math.abs(frame.y2 - frame.y1 - 10) < 1e-6, "frame keeps the full height of a wide screen")
check(math.abs((frame.x2 - frame.x1) - 160/9) < 1e-6, "frame is 16:9")
check(math.abs((frame.x1 + frame.x2)*0.5 - 20) < 1e-6, "frame is centred")
--A tall screen keeps its full width instead.
local tall = AI.SharedCameraFrame({x1 = 0, y1 = 0, x2 = 16, y2 = 30})
check(math.abs(tall.x2 - tall.x1 - 16) < 1e-6 and math.abs(tall.y2 - tall.y1 - 9) < 1e-6, "tall screen: full width, 9 high")
check(AI.SharedCameraFrame(nil) == nil, "no view, no frame")
check(AI.SharedCameraFrame({x1 = 0, y1 = 0, x2 = 0, y2 = 5}) == nil, "empty view, no frame")

--Holding a token: its whole footprint must be inside.
check(AI.FrameHoldsToken(frame, tok("a", 20, 5)), "middle token is held")
check(not AI.FrameHoldsToken(frame, tok("b", 36, 5)), "token at the Director's wide edge is not")
check(not AI.FrameHoldsToken(frame, tok("c", 20, 9.8)), "token half off the bottom is not")
check(not AI.FrameHoldsToken(frame, tok("d", 20, 5, 12)), "a token bigger than the frame is not")
local offMap = tok("e", 20, 5); offMap.hasTokenOnThisMap = false
check(not AI.FrameHoldsToken(frame, offMap), "a token off this map is not")

--Turn start: an actor the Director can see still syncs the players.
local ai = setmetatable({}, AI)
calls, slept = {}, 0
check(ai:FocusCameraOnActor(tok("near", 20, 5)) == false, "in-frame actor: no glide")
check(#calls == 1 and calls[1] == "sync", "in-frame actor: players synced, camera not moved")
check(slept > 0 and slept < 1, "in-frame actor: a short wait")
--The same actor again: nothing.
calls = {}
ai:FocusCameraOnActor(tok("near", 20, 5))
check(#calls == 0, "same actor is not refocused")
--An actor only on the Director's wide edge: glide and sync.
calls, slept = {}, 0
check(ai:FocusCameraOnActor(tok("edge", 37, 5)) == true, "edge actor: glide")
check(calls[1] == "center:edge" and calls[2] == "sync", "edge actor: centre, then sync")
check(slept == 1, "edge actor: the full wait")
--A dead actor: nothing.
calls = {}
local dead = tok("dead", 30, 5); dead.valid = false
check(ai:FocusCameraOnActor(dead) == false and #calls == 0, "a dead actor is not focused")

--Nearest the middle.
local spread = {tok("w", 2, 5), tok("m", 21, 5), tok("e2", 38, 5)}
check(AI.TokenNearestMiddle(spread).charid == "m", "the middle hero is picked")
check(AI.TokenNearestMiddle({}) == nil, "no tokens, no pick")
check(AI.TokenNearestMiddle({offMap}) == nil, "tokens off this map are skipped")

--End of turn.
calls = {}
check(AI.ShowHeroesYetToAct({}) == false and #calls == 0, "no hero left: the camera stays")
calls = {}
check(AI.ShowHeroesYetToAct({tok("h1", 15, 4), tok("h2", 24, 6)}) == true, "heroes in view")
check(#calls == 1 and calls[1] == "sync", "heroes in view: players synced, camera not moved")
calls = {}
check(AI.ShowHeroesYetToAct(spread) == true, "heroes spread out")
check(calls[1] == "center:m" and calls[2] == "sync", "heroes spread out: centre on the middle one, then sync")

--Villain actions sync, and the panel uses the new end-of-turn camera, both
--only behind the setting.
local villain = section(aiSource, "VILLAIN ACTION SELECTED", "DramaticBanner.Show")
check(villain:find("dmhub.CenterOnToken", 1, true) and villain:find("dmhub.SyncCamera", 1, true),
    "a villain action centres and syncs")
check(villain:find("if MonsterAI.CameraFixesOn() then", 1, true) ~= nil, "the villain sync is behind the setting")
local panelGate = section(panelSource, "if MonsterAI.CameraFixesOn() then", "--center back on a player.")
check(panelGate:find("MonsterAI.ShowHeroesYetToAct(yetToAct)", 1, true) ~= nil, "panel: setting on shows every hero yet to act")
check(panelSource:find("centerOn = tok", 1, true) ~= nil, "panel: setting off keeps the old jump")

--The setting: a dev gate, off by default, never in the settings UI.
local def = declared["dev:aicamera"]
check(def ~= nil and def.default == false and def.editor == nil and def.storage == "preference",
    "dev:aicamera is a hidden preference, off by default")

--Setting off: the camera behaves as before.
cameraOn = false
check(AI.CameraFixesOn() == false, "off reads as off")
local old = setmetatable({}, AI)
calls, slept = {}, 0
check(old:FocusCameraOnActor(tok("near2", 20, 5)) == false and #calls == 0, "off: an actor in view is left alone, no sync")
calls = {}
check(old:FocusCameraOnActor(tok("edge2", 37, 5)) == false and #calls == 0,
    "off: an actor on the Director's wide edge counts as in view")
calls, slept = {}, 0
check(old:FocusCameraOnActor(tok("far", 60, 5)) == true, "off: an actor off screen")
check(calls[1] == "center:far" and calls[2] == "sync" and slept == 1, "off: centre, sync and wait, as before")

--=== Framing each beat (dev:aicamera) ===
cameraOn = true

--Every move that builds a preview builds it for the camera too.
local _, guards = aiSource:gsub("self%.BeatPreviewsOn%(%)", "")
check(guards == 7, "all seven preview builders use BeatPreviewsOn (" .. guards .. ")")
local await = section(aiSource, "function MonsterAI:AwaitPlanPreview", "if preview == nil or not MonsterAI.PlanPreviewsOn()")
check(await:find("self:FrameBeat(preview)", 1, true) and await:find("MonsterAI.CameraFixesOn()", 1, true),
    "the preview wait frames the beat first, only with the setting on")

local previewsOn = false
AI.PlanPreviewsOn = function() return previewsOn end
local logged = {}
function AI:LogDecision(event, info) logged[#logged+1] = {event = event, info = info} end
local hiddenIds = {}
stub("HiddenFromPlayers", function(token) return hiddenIds[token.charid] == true end)
dmhubStub.CenterOnLoc = function(args) calls[#calls+1] = string.format("pan:%d,%d", args.x, args.y) end
dmhubStub.FrameMapArea = function(args)
    calls[#calls+1] = string.format("zoom:%d,%d,%d,%d", args.x1, args.y1, args.x2, args.y2)
end
local beat = section(aiSource, "--dev:aicamera frames each beat", "--- Show `preview` to the table")
---@diagnostic disable-next-line: deprecated -- loadstring keeps the test running on Lua 5.1 too
assert((loadstring or load)(beat))()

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

--Shots, from squares and the shared frame (0..17.8 x 0..10 here).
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
local areaPreview = {actor = goblin, actors = {goblin}, area = {locations = {loc(40, 8), loc(41, 9)}}}
tiles = beatAI:BeatSquares(areaPreview)
check(tiles.x2 == 42 and tiles.y2 == 10, "squares: the area's squares count")
--Hidden creatures never steer the camera.
hiddenIds.goblin = true
tiles = beatAI:BeatSquares({actor = goblin, actors = {goblin}, moves = {{token = goblin, to = loc(22, 4)}}, targets = {jennet}})
check(tiles.x1 == 20 and tiles.x2 == 21, "a hidden actor and its move are left out")
check(beatAI:BeatSquares({actor = goblin, actors = {goblin}}) == nil, "nothing visible: no squares")
hiddenIds.goblin = nil
--A squad: every member and each attack's target.
local g2 = mapTok("g2", 34, 7)
tiles = beatAI:BeatSquares({actor = goblin, actors = {goblin, g2}, moves = {}, attacks = {{target = jennet}}})
check(tiles.x1 == 20 and tiles.x2 == 35 and tiles.y2 == 8, "squad: all members and attack targets")

--FrameBeat: the Director's usable view is 40 x 10 (shared frame 11.1..28.9).
calls, slept, logged = {}, 0, {}
local farGoblin = mapTok("farGoblin", 50, 4)
check(beatAI:FrameBeat({actor = farGoblin, actors = {farGoblin}, moves = {{token = farGoblin, to = loc(46, 4)}}}) == true, "far beat framed")
check(calls[1] == "pan:48,4" and calls[2] == "sync", "far beat: pan, then sync")
check(slept >= 1.5 and logged[#logged].event == "CAMERA", "far beat: waits and logs")
calls, slept = {}, 0
local nearGoblin = mapTok("nearGoblin", 18, 4)
beatAI:FrameBeat({actor = nearGoblin, actors = {nearGoblin}, targets = {jennet}})
check(#calls == 1 and calls[1] == "sync" and slept == 0.5, "beat in frame: sync only, short wait")
calls, slept = {}, 0
beatAI:FrameBeat({actor = goblin, actors = {goblin}, targets = {mapTok("west", -20, 4)}})
check(calls[1]:sub(1, 5) == "zoom:" and calls[2] == "sync", "beat too wide: zoom, then sync")
--With plan previews on, the Proceed card is the wait.
previewsOn = true
calls, slept = {}, 0
beatAI:FrameBeat({actor = farGoblin, actors = {farGoblin}})
check(slept == 0.5, "previews on: only a moment's wait")
previewsOn = false
--Nothing visible, or a broken preview: no shot, no error.
calls = {}
check(beatAI:FrameBeat({}) == false and #calls == 0, "empty preview: no shot")
check(beatAI:FrameBeat({actor = {valid = true}, actors = {{charid = "x", valid = true}}}) == false, "a malformed preview does not throw")

print(string.format("ai_camera_focus_test: %d checks passed", checks))
