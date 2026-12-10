--Run from the codex root: ../dependencies/lua/bin/lua.exe tests/ai_prompt_area_answer_test.lua
--HandlePrompt's answers for invoked area abilities (2026-11-29 playtest, Chimera):
--a caster burst (`all`) gets the creatures it reaches or is declined, a square
--answered for a cube becomes the cube and the creatures in it, a planned answer
--naming an ability waits for that prompt, and one answer's area does not leak into
--the next invoke of the same cast. Then the Chimera's own registrations.
local function readSource(path)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a"):gsub("\r\n", "\n")
    file:close()
    return source
end
local aiSource = readSource("Monster AI/MonsterAI.lua")
local function section(first, last)
    local start = assert(aiSource:find(first, 1, true), "start marker not found: " .. first)
    local finish = assert(aiSource:find(last, start + #first, true), "end marker not found: " .. last)
    return aiSource:sub(start, finish - 1)
end
--Mocks of real globals go through rawset so LuaLS does not retype them codex-wide.
local function stub(name, value) rawset(_G, name, value) end
local checks = 0
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end
local function noop() end

stub("trim", function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end)
table.shallow_copy = function(t)
    local result = {}
    for k,v in pairs(t) do result[k] = v end
    return result
end
stub("cond", function(a, b, c) if a then return b end return c end)
stub("TokenPromptControllerId", function() return nil end)

local function loc(x, y)
    local result = {x = x, y = y or 0, altitude = 0, floor = 0, str = string.format("%d:%d", x, y or 0)}
    result.withGroundAltitude = result
    return result
end

local allTokens = {}
local shapesBuilt = 0
stub("dmhub", {
    allTokens = allTokens,
    unitsPerSquare = 1,
    Schedule = noop,
    MarkLineOfSight = function() return {DestroyLineOfSight = noop} end,
    --A cube here is every token within `radius` squares of the aimed square.
    CalculateShape = function(args)
        shapesBuilt = shapesBuilt + 1
        return {shape = args.shape, center = args.targetPoint, radius = args.radius}
    end,
    tokenInfo = {
        TokensInShape = function(area)
            local result = {}
            for _,token in ipairs(allTokens) do
                if math.abs(token.loc.x - area.center.x) <= area.radius then
                    result[#result+1] = token
                end
            end
            return result
        end,
    },
})

local monsterAI = {
    prompts = {},
    LogDecision = noop,
    Sleep = noop,
    TokenLogName = function(t) return t and t.charid or "nil" end,
    TargetsLogName = function() return "" end,
    LocLogName = function() return "" end,
    AIMonsterTypes = function(props) return {props:try_get("monster_type", "")} end,
    TokenIsLiveCombatant = function(t) return t ~= nil and t.valid and t.properties ~= nil and not t.dead end,
    TargetDistance = function(a, b) return math.abs(a.loc.x - b.loc.x) end,
    IsHumanPlayed = function(t) return t ~= nil and t.playerControlled == true end,
    IsAIHero = function() return false end,
    --the generic monster answers are tested in ai_monster_fallback_test.lua.
    UsesMonsterPromptFallback = function() return false end,
}
stub("MonsterAI", monsterAI)
assert(load(section("local function TokenLeftMap", "---@class MonsterAI: GameType")
    .. section("function MonsterAI.PromptBelongsToLocalHero", "--AI actions yield")))()
assert(load(section("local g_previewAreaShapes", "--- Describe a start-of-turn Malice ability")))()
assert(load(section("function MonsterAI:SetTargetsForExpectedPrompt", "function MonsterAI:IsMoveEnabledForMonster")))()

local function token(charid, x, side, fields)
    local t = {charid = charid, valid = true, loc = loc(x), side = side}
    t.properties = {
        try_get = function(_, key, default)
            if key == "monster_type" then return fields and fields.monsterType or "" end
            return default
        end,
        IsDead = function() return t.dead == true end,
        GetPierceWalls = function() return 0 end,
    }
    function t:PosAtLoc(l) return l end
    for k,v in pairs(fields or {}) do t[k] = v end
    allTokens[#allTokens+1] = t
    return t
end

local chimera = token("chimera", 0, "monsters", {monsterType = "Chimera"})
local ally = token("ally", 2, "monsters")
local heroA = token("heroA", 3, "heroes")
local heroB = token("heroB", 5, "heroes")
local farHero = token("farHero", 9, "heroes")

--A stand-in ability: an "Enemy" filter compares sides, like the Chimera's Roar.
local function ability(name, targetType, range, fields)
    local a = {name = name, targetType = targetType, range = range, radius = 1}
    function a:GetRange() return self.range end
    function a:GetRadius() return self.radius end
    function a:GetRangeSource(caster) return caster end
    function a:TargetPassesFilter(caster, target)
        if self.filterId ~= nil then return target.charid == self.filterId end
        return target.side ~= caster.side
    end
    for k,v in pairs(fields or {}) do a[k] = v end
    return a
end

local function newAI()
    local ai = setmetatable({}, {__index = monsterAI})
    function ai:try_get(key, default)
        local value = rawget(self, key)
        if value == nil then return default end
        return value
    end
    return ai
end

local function targetIds(targets)
    local ids = {}
    for _,target in ipairs(targets or {}) do
        ids[#ids+1] = target.token ~= nil and target.token.charid or "loc"
    end
    table.sort(ids)
    return table.concat(ids, ",")
end

--1. A caster burst with no handler hits the enemies it reaches.
local ai = newAI()
local roar = ability("Roar - No Malice", "all", 5)
local options = {}
check(ai:HandlePrompt(chimera, chimera, roar, {}, options) == "inherit", "an unhandled burst is answered")
check(targetIds(options.targets) == "heroA,heroB", "the burst gets the enemies in range, not the ally or the far hero")

--2. With nobody it reaches, the burst is declined instead of cast at nobody.
local shortRoar = ability("Roar - No Malice", "all", 1)
check(ai:HandlePrompt(chimera, chimera, shortRoar, {}, {}) == "skip", "a burst with nobody in reach is declined")

--Ram's Defiance: only the striker, and only within 2.
local rams = ability("Ram's Defiance", "all", 2, {filterId = "heroA"})
check(ai:HandlePrompt(chimera, chimera, rams, {}, {}) == "skip", "the striker 3 squares away is out of reach: declined")
heroA.loc = loc(2)
options = {}
check(ai:HandlePrompt(chimera, chimera, rams, {}, options) == "inherit", "the striker within 2 is struck")
check(targetIds(options.targets) == "heroA", "Ram's Defiance targets only the striker")
heroA.loc = loc(3)

--3. A square answered for a burst is ignored in favour of who the burst reaches.
monsterAI.prompts["Chimera:Roar - No Malice"] = {handler = function() return {targets = {{loc = loc(3)}}} end}
options = {}
check(ai:HandlePrompt(chimera, chimera, roar, {}, options) == "inherit", "a burst answered with a square is cast")
check(targetIds(options.targets) == "heroA,heroB", "the square is replaced by the creatures in the burst")
--An explicit empty list is the handler's choice (War Dog Amalgamite's rider) and is kept.
monsterAI.prompts["Chimera:Roar - No Malice"] = {handler = function() return {targets = {}} end}
options = {}
check(ai:HandlePrompt(chimera, chimera, roar, {}, options) == "inherit" and #options.targets == 0,
    "a handler's empty list for a burst is not refilled")
monsterAI.prompts["Chimera:Roar - No Malice"] = nil

--4. A cube answered with a square becomes the cube and the creatures in it.
local eruption = ability("Dragon's Eruption - No Malice", "cube", 10)
monsterAI.prompts["Chimera:Dragon's Eruption - No Malice"] = {handler = function() return {targets = {{loc = loc(4)}}} end}
options = {}
local symbols = {}
check(ai:HandlePrompt(chimera, chimera, eruption, symbols, options) == "inherit", "a cube answered with a square is cast")
check(targetIds(options.targets) == "heroA,heroB", "the cube's creatures become the targets")
check(options.targetArea ~= nil and options.targetArea.center.x == 4, "the cube aimed at the square is the cast's area")
check(symbols.targetArea == options.targetArea, "the invoke's symbols see the same area")

--5. The next invoke of the same cast does not inherit that cube.
local cubeArea = options.targetArea
check(ai:HandlePrompt(chimera, chimera, roar, {}, options) == "inherit", "the burst after the cube is answered")
check(options.targetArea == nil, "the cube an AI answer placed is removed before the burst")
--An area the cast placed itself is not the AI's to remove.
options = {targetArea = cubeArea}
check(ai:HandlePrompt(chimera, chimera, roar, {}, options) == "inherit", "a burst inside an area cast")
check(options.targetArea == cubeArea, "the cast's own area is left alone")

--A cube answer that already names creatures is passed on as it is.
monsterAI.prompts["Chimera:Dragon's Eruption - No Malice"] = {handler = function() return {targets = {{token = heroB}}} end}
options = {}
local built = shapesBuilt
check(ai:HandlePrompt(chimera, chimera, eruption, {}, options) == "inherit", "a cube answered with creatures")
check(targetIds(options.targets) == "heroB" and shapesBuilt == built, "creature answers are not rebuilt")
monsterAI.prompts["Chimera:Dragon's Eruption - No Malice"] = nil

--6. A seed names its prompt: Roar's prompt must not take the shift's square.
local shift = ability("Chorus Shift", "emptyspace", 6)
local otherMove = ability("Volant", "emptyspace", 6)
ai:SetTargetsForExpectedPrompt{casterid = chimera.charid, abilityName = "Chorus Shift", targets = {{loc = loc(-3)}}}
check(ai:HandlePrompt(chimera, chimera, roar, {}, {}) == "inherit", "Roar is answered on its own")
check(ai._tmp_expectedPromptTarget ~= nil, "the named seed survives Roar's prompt")
monsterAI.directorlessPlay = nil
dmhub.directorlessPlay = true
check(ai:HandlePrompt(chimera, chimera, otherMove, {}, {}) == "skip", "a different move prompt does not take the named seed")
check(ai._tmp_expectedPromptTarget ~= nil, "the named seed survives a differently named prompt")
options = {}
check(ai:HandlePrompt(chimera, chimera, shift, {}, options) == "inherit", "the shift takes its seed")
check(#options.targets == 1 and options.targets[1].loc.x == -3, "the shift lands where it was planned")
check(ai._tmp_expectedPromptTarget == nil, "the seed is used up")

--An unnamed seed is left for the next prompt by a burst, as before by others.
ai:SetTargetsForExpectedPrompt{casterid = chimera.charid, targets = {{loc = loc(-2)}}}
check(ai:HandlePrompt(chimera, chimera, roar, {}, {}) == "inherit" and ai._tmp_expectedPromptTarget ~= nil,
    "a burst leaves an unnamed seed alone")
options = {}
check(ai:HandlePrompt(chimera, chimera, otherMove, {}, options) == "inherit" and options.targets[1].loc.x == -2,
    "the next prompt takes an unnamed seed")

--A seeded square for a cube is completed the same way as a handler's.
ai:SetTargetsForExpectedPrompt{casterid = chimera.charid, abilityName = "Dragon's Eruption - No Malice", targets = {{loc = loc(4)}}}
options = {}
check(ai:HandlePrompt(chimera, chimera, eruption, {}, options) == "inherit", "a seeded cube square is cast")
check(targetIds(options.targets) == "heroA,heroB" and options.targetArea ~= nil, "a seeded cube square gets its creatures and area")

--7. A hero's own burst is left to its player.
local heroCaster = token("heroCaster", 1, "heroes", {playerControlled = true})
check(ai:HandlePrompt(chimera, heroCaster, roar, {}, {}) == "prompt", "a local hero's burst goes to its player")
heroCaster.valid = false
dmhub.directorlessPlay = nil

--8. The Chimera's registrations, loaded from its band file.
local registered = {prompts = {}, villainActions = {}, triggers = {}}
monsterAI.RegisterMove = noop
monsterAI.RegisterMaliceAbility = noop
function monsterAI:RegisterPrompt(args)
    for _,name in ipairs(args.prompts) do registered.prompts[name] = args end
end
function monsterAI:RegisterVillainAction(args) registered.villainActions[args.id] = args end
function monsterAI:RegisterTrigger(args) registered.triggers[args.id] = args end
dmhub.GetModLoading = function() return {} end
assert(load(readSource("Monster AI/MonsterAIChimera.lua"), "MonsterAIChimera.lua"))()

check(registered.prompts["Chimera:Chorus Shift"] ~= nil, "the Chorus shift handler is registered under its real prompt name")
check(registered.prompts["Chimera:Chorus of Destruction "] == nil, "the old unmatched name is gone")

--Destinations never end on a creature: the hero's own square scores best otherwise.
for _,t in ipairs(allTokens) do t.valid = false end
local bigChimera = token("bigChimera", 0, "monsters", {monsterType = "Chimera"})
local hero = token("hero", 4, "heroes")
bigChimera.properties.CurrentMovementSpeed = function() return 6 end
function bigChimera:CalculatePathfindingArea()
    return {a = {loc = loc(4), cost = 4}, b = {loc = loc(3), cost = 3}, c = {loc = loc(1), cost = 1}}
end
function hero:Distance(l) return math.abs(self.loc.x - l.x) end
function hero:IsFriend(other) return other.side == self.side end
function bigChimera:IsFriend(other) return other.side == self.side end
local chimeraAI = newAI()
function chimeraAI:MovementLocOverlapsCreature(_, l) return l.x == hero.loc.x end

local chorusAnswer = registered.prompts["Chimera:Chorus Shift"].handler(chimeraAI, bigChimera, bigChimera, shift, {}, {})
check(chorusAnswer ~= nil and chorusAnswer.targets[1].loc.x == 3, "Chorus shifts next to the hero, not onto them")

local seeded = nil
function chimeraAI:SetTargetsForExpectedPrompt(entry) seeded = entry end
function chimeraAI:ExecuteAbility() end
registered.villainActions["Chimera: Chorus of Destruction"].execute(nil, chimeraAI, bigChimera, {}, {}, {})
check(seeded ~= nil and seeded.abilityName == "Chorus Shift" and seeded.targets[1].loc.x == 3,
    "Chorus of Destruction seeds the shift by name, on a free square")

local volant = registered.triggers["Chimera: Volant"].handler(chimeraAI, bigChimera, {})
check(volant.activate and volant.expectedPrompt.targets[1].loc.x == 3 and volant.expectedPrompt.abilityName == "Volant",
    "Volant moves next to the hero, not onto them")

local ramsShift = registered.triggers["Chimera: Ram's Defiance"].handler(chimeraAI, bigChimera, {targets = {}})
check(ramsShift.expectedPrompt.targets[1].loc.x == 3 and ramsShift.expectedPrompt.abilityName == "Ram's Defiance Shift",
    "Ram's Defiance shifts next to the hero, not onto them")

--A creature answer also names its square, as the action bar's targets do:
--a swap (Maniple Tactics) reads the square (band test 2026-12-10).
local partner = token("partner", 4, "monsters")
local swapOptions = {}
MonsterAI.ApplyPromptAnswer(swapOptions, {targets = {{token = partner}}})
check(swapOptions.targets[1].token == partner and swapOptions.targets[1].loc == partner.loc,
    "a creature answer carries the creature's square")
local squareOptions = {}
MonsterAI.ApplyPromptAnswer(squareOptions, {targets = {{loc = loc(7)}}})
check(squareOptions.targets[1].token == nil and squareOptions.targets[1].loc.x == 7,
    "a square answer is left as it is")

print(string.format("ai_prompt_area_answer_test: %d checks passed", checks))
