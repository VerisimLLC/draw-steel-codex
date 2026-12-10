--Run from the codex root: ../dependencies/lua/bin/lua.exe tests/minion_deaths_turn_end_test.lua
--Minion deaths a hero's attack owes but nobody chose (SUGSV6JZ): ending the
--turn chooses them, and the Monster AI's waiting banner names the player it
--is waiting on.
local function section(path, first, last)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a")
    file:close()
    local start = assert(source:find(first, 1, true), first)
    local finish = assert(source:find(last, start + #first, true), last)
    return source:sub(start, finish - 1)
end
local checks = 0
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end

--Globals the code under test reads, set through rawset so LuaLS does not take
--these stubs for more definitions of the real globals.
local function stub(name, value) rawset(_G, name, value) end
local function try_get(self, key, default)
    local v = rawget(self, key)
    if v == nil then return default end
    return v
end

local now = 0
local logs = {}
local tokens = {}
local controllers = {} --charid -> userid answering its prompts (nil = this client)
local names = {p1 = "Alice", director = "The Director"}
stub("printf", function(fmt, ...) logs[#logs+1] = string.format(fmt, ...) end)
stub("dmhub", {
    userid = "director",
    Time = function() return now end,
    GetTokens = function() return tokens end,
    LookupToken = function(creature) return creature._token end,
    GetDisplayName = function(userid) return names[userid] end,
})
stub("Utils", {ResolveGoblinScriptObject = function(v) return v end})
stub("TokenHud", {})
stub("Tip", nil)
stub("TokenPromptControllerId", function(tok) return controllers[tok.charid] end)
stub("MonsterAI", {IsAIHero = function() return false end})

local function Creature(charid, x, ai)
    local props = {try_get = try_get, minion = false, minionDead = false}
    function props:has_key(key) return rawget(self, key) ~= nil end
    function props:IsAIControlled() return ai == true end
    function props:TriggerEvent() end
    function props:CalculateNamedCustomAttribute() return 0 end
    function props:GetAvailableTriggers() return nil end
    function props:MinionDeath() self.died = true end
    local token = {charid = charid, valid = true, canSee = true, properties = props, x = x}
    function token:Distance(other) return math.abs(self.x - other.x) end
    props._token = token
    return token
end

--A squad of three minions with 5 Stamina each that took 10 damage: two must
--die. "a" was the direct target; the others die to overflow.
local zathras, ogre, bob
local squad
local function Setup(attacker)
    zathras = Creature("zathras", 0)
    ogre = Creature("ogre", 0, true)
    bob = Creature("bob", 0)
    squad = {health_single = 5, damage_taken = 10, num_recently_damaged = 1, damage_time = 7,
        damage_time_pending = false, tokens = {}}
    tokens = {zathras, ogre, bob}
    for _, spec in ipairs({{"a", 9, 7}, {"b", 2, 6}, {"c", 5, 6}}) do
        local m = Creature(spec[1], spec[2])
        m.properties.minion = true
        m.properties._tmp_minionSquad = squad
        m.properties.minionDamageTime = spec[3]
        m.properties._tmp_lastattacker = attacker == "zathras" and zathras.properties or ogre.properties
        squad.tokens[#squad.tokens+1] = m
        tokens[#tokens+1] = m
    end
    logs = {}
end
local function Minion(id)
    for _, tok in ipairs(squad.tokens) do
        if tok.charid == id then return tok.properties end
    end
    error(id)
end

assert(load(section("Draw Steel UI/DrawSteelTokenHud.lua",
    "local g_minionDeathPendingTimeout", "--True while some targeting prompt")))()

local registered = {}
local castWaits = 0
stub("GameHud", {
    RegisterBetweenTurnHandler = function(args) registered[args.id] = args end,
    WaitForEndTurnCasts = function() castWaits = castWaits + 1 end,
})
assert(load(section("Draw Steel Core Rules/MCDMInitiativeBar.lua",
    "--After the ending creature's casts settle", "--The current queue if")))()
local handler = registered["End Turn Minion Deaths"]
check(handler ~= nil and handler.priority > 0 and handler.priority < 50,
    "runs after End Turn Casts and before the villain-action window")

assert(load("local mod = nil\n" .. section("Monster AI/MonsterAI.lua",
    "local function GetMinionLastAttacker", "--- True when the AI should choose the deaths a squad owes")))()

--Run a between-turn handler the way NextInitiative does, advancing time.
local function RunTurnEnd(endedTokens, pendingFor)
    local context = {endedInitiativeId = "turn", endedTokens = endedTokens}
    castWaits = 0
    local thread = coroutine.create(function() handler.run(context) end)
    local n = 0
    while coroutine.status(thread) ~= "dead" do
        if pendingFor ~= nil then squad.damage_time_pending = now < pendingFor end
        local ok, delay = coroutine.resume(thread)
        assert(ok, delay)
        if coroutine.status(thread) ~= "dead" then now = now + (delay or 0.1) end
        n = n + 1
        assert(n < 1000, "handler never finished")
    end
end
local function Died()
    local result = {}
    for _, tok in ipairs(squad.tokens) do
        if tok.properties.died then result[#result+1] = tok.charid end
    end
    return table.concat(result, ",")
end

--Zathras's player (p1) never chose; the Director's window ends Zathras's turn.
Setup("zathras")
controllers.zathras = "p1"
check(MonsterAI.MinionDeathChooserName(MonsterAI) == "Alice", "the banner names Zathras's player")
RunTurnEnd({zathras})
check(Died() == "a,b", "direct target first, then the minion nearest Zathras: " .. Died())
check(castWaits == 1, "waits for the Monster Death removals")
check(#logs == 1 and logs[1]:find("MINIONDEATH", 1, true) ~= nil, "logged")
check(MonsterAI.MinionDeathChooserName(MonsterAI) == nil, "nobody left to wait on")

--Another hero's turn ends on the Director's window: Zathras's player still chooses.
Setup("zathras")
controllers.zathras = "p1"
RunTurnEnd({bob})
check(Died() == "" and castWaits == 0, "deaths owed to a hero someone else controls are left alone")

--Zathras's player ends Bob's turn: they are the chooser, so they are chosen.
Setup("zathras")
controllers.zathras = nil
dmhub.userid = "p1"
check(MonsterAI.MinionDeathChooserName(MonsterAI) == "Alice", "the chooser is this client's user")
RunTurnEnd({bob})
check(Died() == "a,b", "this client's own owed deaths are chosen at any turn end")
dmhub.userid = "director"

--A monster's kills are the Monster AI's to choose, and no player is named.
Setup("ogre")
check(MonsterAI.MinionDeathChooserName(MonsterAI) == nil, "an AI attacker names no player")
RunTurnEnd({bob})
check(Died() == "", "a monster's owed deaths are left to the AI")
RunTurnEnd({ogre})
check(Died() == "a,b", "unless the monster's own turn is the one ending")

--Damage still applying: wait for it, then choose.
Setup("zathras")
controllers.zathras = "p1"
squad.damage_time_pending = true
local start = now
RunTurnEnd({zathras}, now + 1)
check(Died() == "a,b" and now - start >= 1, "chose once the damage finished applying")

--Damage that never finishes applying owes nothing yet: give up after a few seconds.
Setup("zathras")
controllers.zathras = "p1"
start = now
RunTurnEnd({zathras}, now + 1000)
check(Died() == "" and now - start < 5, "gave up waiting, took " .. tostring(now - start))

print(string.format("minion_deaths_turn_end_test: %d checks passed", checks))
