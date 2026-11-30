--Run from the codex root: ../dependencies/lua/bin/lua.exe tests/ai_speech_language_test.lua
--Speech audiences: a monster line said to the heroes is spoken in the language
--the most heroes share (Caelian on a tie); one said to its own side stays in
--its group's tongue. Covers creature:LanguageForListeners / LanguageForHeroes
--(ChatPanel.lua) and MonsterAI.ToHeroes / PickSpeechLine / SpeechLanguage.
local function section(path, first, last)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a")
    file:close()
    local start = assert(source:find(first, 1, true))
    local finish = last and assert(source:find(last, start + #first, true)) or #source + 1
    return source:sub(start, finish - 1)
end
--Mocks of real globals go through rawset so LuaLS does not retype them codex-wide.
local function stub(name, value) rawset(_G, name, value) end
local checks = 0
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end

--CurrentlySpokenLanguage prints a trace for every language it scores.
local realPrint = print
stub("print", function() end)

local languages = {
    caelian = {name = "Caelian", commonality = 10, speakers = "Humans"},
    szetch = {name = "Szetch", commonality = 5, speakers = "Goblins, Radenwights"},
    protoctholl = {name = "Proto-Ctholl", commonality = 5, speakers = "Demons"},
    anjali = {name = "Anjali", commonality = 5, speakers = "Devils"},
    zaliac = {name = "Zaliac", commonality = 5, speakers = "Dwarves"},
}
local tokens = {}
stub("Language", {tableName = "languages"})
stub("dmhub", {
    allTokens = tokens,
    GetTable = function(name)
        assert(name == "languages")
        return languages
    end,
    LookupToken = function(props) return props._token end,
})

local creatureType = {}
creatureType.__index = creatureType
stub("creature", creatureType)
function creatureType:LanguagesKnown() return self.known end
function creatureType:has_key(key) return rawget(self, key) ~= nil end
function creatureType:IsMonster() return self.band ~= nil end
function creatureType:MonsterGroup() return {name = self.band} end
function creatureType:IsHero() return self.hero == true end
function creatureType:IsDead() return self.dead == true end

assert(load(section("ChatPanel/ChatPanel.lua",
    "function creature:CurrentlySpokenLanguage",
    "local function SetCurrentLanguage")))()

local function Set(...)
    local result = {}
    for _,id in ipairs({...}) do result[id] = true end
    return result
end

local function Creature(args)
    local props = setmetatable(args, creatureType)
    local token = {valid = true, despawned = false, properties = props}
    props._token = token
    tokens[#tokens+1] = token
    return token
end

local function ClearMap()
    for i=#tokens,1,-1 do tokens[i] = nil end
end

--A goblin talks tactics in Szetch, taunts the heroes in Caelian.
local goblin = Creature{known = Set("szetch", "caelian"), band = "Goblins"}
local hero1 = Creature{known = Set("caelian", "anjali"), hero = true}
local hero2 = Creature{known = Set("caelian", "zaliac"), hero = true}
check(goblin.properties:CurrentlySpokenLanguage() == "szetch", "goblin's own tongue is Szetch")
check(goblin.properties:LanguageForHeroes() == "caelian", "to the heroes: Caelian")

--One hero who knows Szetch does not outvote two who only know Caelian.
local hero3 = Creature{known = Set("caelian", "szetch"), hero = true}
check(goblin.properties:LanguageForHeroes() == "caelian", "the language most heroes know wins")

--When every hero knows both, the more common language wins the tie.
hero1.properties.known = Set("caelian", "szetch")
hero2.properties.known = Set("caelian", "szetch")
check(goblin.properties:LanguageForHeroes() == "caelian", "tie goes to the higher commonality")

--A language more heroes know beats Caelian.
hero1.properties.known = Set("szetch")
hero2.properties.known = Set("szetch", "anjali")
check(goblin.properties:LanguageForHeroes() == "szetch", "a better-shared language beats Caelian")

--Dead heroes and the speaker itself don't listen.
hero1.properties.dead = true
hero2.properties.dead = true
hero3.properties.known = Set("caelian")
check(goblin.properties:LanguageForHeroes() == "caelian", "dead heroes are not listeners")

--A demon that shares no language with the heroes stays in its own tongue.
ClearMap()
local demon = Creature{known = Set("protoctholl"), band = "Demons"}
Creature{known = Set("caelian"), hero = true}
check(demon.properties:LanguageForHeroes() == "protoctholl", "nothing shared: its own tongue")

--A creature that speaks nothing says nothing, whoever it talks to.
local beast = Creature{known = {}}
check(beast.properties:LanguageForHeroes() == nil, "no language: nil")

--Same count and commonality: it keeps its own tongue.
local devil = Creature{known = Set("anjali", "zaliac"), band = "Devils"}
Creature{known = Set("anjali", "zaliac"), hero = true}
check(devil.properties:CurrentlySpokenLanguage() == "anjali", "devil's own tongue is Anjali")
check(devil.properties:LanguageForHeroes() == "anjali", "full tie: its own tongue")

--No heroes on the map: it speaks as usual.
ClearMap()
local lone = Creature{known = Set("szetch", "caelian"), band = "Goblins"}
check(lone.properties:LanguageForHeroes() == "szetch", "no heroes: its own tongue")

--Line picking.
stub("MonsterAI", {})
local voiceLanguage = nil
function MonsterAI.FindLanguageId(idOrName)
    if languages[idOrName] ~= nil then return idOrName end
    for id,info in pairs(languages) do
        if string.lower(info.name) == string.lower(idOrName) then return id end
    end
    return nil
end
function MonsterAI.VoiceLanguage() return voiceLanguage end
assert(load(section("Monster AI/MonsterAI.lua",
    "function MonsterAI.ToHeroes",
    "local function LogSpeech")))()
local H = MonsterAI.ToHeroes

local text, to = MonsterAI.PickSpeechLine("Charge!")
check(text == "Charge!" and to == nil, "a plain line is for its own side")
text, to = MonsterAI.PickSpeechLine(H"Die!")
check(text == "Die!" and to == "heroes", "a wrapped line is for the heroes")
text, to = MonsterAI.PickSpeechLine({H"Feel my blade!"})
check(text == "Feel my blade!" and to == "heroes", "a wrapped line in a list keeps its audience")
text, to = MonsterAI.PickSpeechLine({"Shadow Chains!"}, {to = "heroes"})
check(text == "Shadow Chains!" and to == "heroes", "options.to marks a plain line")
text, to = MonsterAI.PickSpeechLine({})
check(text == nil, "an empty list says nothing")
local seen = {}
for _=1,200 do
    local picked, audience = MonsterAI.PickSpeechLine({"Knockback!", H"I'll give you a good shove"})
    if picked ~= nil then
        seen[picked] = audience or "allies"
    end
end
check(seen["Knockback!"] == "allies" and seen["I'll give you a good shove"] == "heroes",
    "a mixed list keeps each line's own audience")

--Language for a picked line.
ClearMap()
local speaker = Creature{known = Set("szetch", "caelian"), band = "Goblins"}
Creature{known = Set("caelian"), hero = true}
check(MonsterAI.SpeechLanguage(speaker, nil, nil) == "szetch", "own side: its own tongue")
check(MonsterAI.SpeechLanguage(speaker, "heroes", nil) == "caelian", "heroes: the shared language")
check(MonsterAI.SpeechLanguage(speaker, "heroes", "Szetch") == "szetch", "options.language wins")
local mute = Creature{known = {}}
voiceLanguage = "caelian"
check(MonsterAI.SpeechLanguage(mute, "heroes", nil) == "caelian", "no language: the voice's language")
voiceLanguage = nil
check(MonsterAI.SpeechLanguage(mute, nil, nil) == nil, "no language and no voice: nil")

stub("print", realPrint)
print(string.format("ai_speech_language_test: %d checks passed", checks))
