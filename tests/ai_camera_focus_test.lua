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

print(string.format("ai_camera_focus_test: %d checks passed", checks))
