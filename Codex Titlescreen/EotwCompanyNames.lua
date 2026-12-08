local mod = dmhub.GetModLoading()

--Random names for a player's Company of heroes in Encounter of the Week,
--e.g. "The Glorious Falcons", "The Red Eagles", "Halvard's Hounds". The
--Guild names a new company with one and offers another on request
--(EotwRoster.lua). Algorithm and word lists by David (2026-12-06).
--
--  local name, info = EotwCompanyNames.Generate()
--  -- name = "The Forsaken Thirteen"
--  -- info = { nickname = "the Thirteen", tone = "Grim", template = 9 }
--
--Options (all optional):
--  tone = "Heroic" | "Grim" | "Wild" | "Coin" (random if nil)
--  random = an RNG with math.random semantics: random() -> [0,1), random(n) -> 1..n
--  used = a set; names/nicknames already taken are avoided and new ones added
--  leaderName = function() -> a leader name, instead of the built-in list
--
--  local list = EotwCompanyNames.GenerateMany(10, { tone = "Wild" })
--
--The word tables live in EotwCompanyNames.tables; edit or extend them freely.

---@class EotwCompanyNamesOptions
---@field tone? string
---@field random? fun(n?: integer): number
---@field used? table<string, boolean>
---@field leaderName? fun(): string

EotwCompanyNames = {}

local TONES = { "Heroic", "Grim", "Wild", "Coin" }

--Chance that a toned slot draws from a random tone instead of the chosen one.
EotwCompanyNames.offToneChance = 0.2
--Chance to reroll the second key word once when it doesn't alliterate with the first.
EotwCompanyNames.alliterationRerollChance = 0.3
--Weights for what a [Group] slot draws from.
EotwCompanyNames.groupWeights = { beasts = 0.5, warriors = 0.3, arms = 0.2 }

EotwCompanyNames.tables = {
    adjectives = {
        Heroic = { "Glorious", "Valiant", "Radiant", "Steadfast", "Shining", "Noble",
                   "Dauntless", "Exalted", "Gallant", "Unbroken", "Vigilant", "Bright" },
        Grim   = { "Damned", "Forsaken", "Hollow", "Grim", "Silent", "Weeping",
                   "Pale", "Last", "Mourning", "Bleak", "Nameless", "Faithless" },
        Wild   = { "Howling", "Untamed", "Savage", "Roaring", "Feral", "Thundering",
                   "Restless", "Wandering", "Raging", "Unchained", "Hungry", "Reckless" },
        Coin   = { "Lucky", "Gilded", "Free", "Honest", "Bold", "Laughing",
                   "Merry", "Thrice-Paid", "Jolly", "Dashing", "Ready", "Cheerful" },
    },

    beasts = {
        Heroic = { "Falcons", "Lions", "Eagles", "Stags", "Griffons", "Swans",
                   "Hawks", "Unicorns", "Pegasi", "Dragons" },
        Grim   = { "Ravens", "Crows", "Vultures", "Serpents", "Wyrms", "Bats",
                   "Jackdaws", "Spiders", "Owls", "Scorpions" },
        Wild   = { "Wolves", "Bears", "Boars", "Stormhawks", "Hounds", "Wildcats",
                   "Bulls", "Wolverines", "Lynxes", "Mammoths" },
        Coin   = { "Foxes", "Magpies", "Jackals", "Rats", "Weasels", "Cockerels",
                   "Ferrets", "Badgers", "Hares", "Gulls" },
    },

    warriors = {
        Heroic = { "Wardens", "Lancers", "Sentinels", "Paladins", "Sons", "Knights",
                   "Champions", "Shieldbearers" },
        Grim   = { "Reapers", "Gravediggers", "Penitents", "Hangmen", "Widowers",
                   "Mourners", "Revenants", "Pallbearers" },
        Wild   = { "Reavers", "Riders", "Outriders", "Hunters", "Brothers", "Raiders",
                   "Berserkers", "Skirmishers" },
        Coin   = { "Blades", "Sellswords", "Freelances", "Rogues", "Lads", "Fortune-Seekers",
                   "Brigands", "Hirelings" },
    },

    arms = {
        Heroic = { "Swords", "Shields", "Banners", "Lances", "Helms", "Trumpets" },
        Grim   = { "Scythes", "Gallows", "Shrouds", "Nails", "Coffins", "Chains" },
        Wild   = { "Axes", "Spears", "Horns", "Clubs", "Hammers", "Torches" },
        Coin   = { "Daggers", "Crossbows", "Purses", "Dice", "Ledgers", "Tankards" },
    },

    colors = { "Red", "Black", "White", "Grey", "Silver", "Golden", "Crimson",
               "Scarlet", "Azure", "Green", "Ashen", "Bronze", "Violet", "Amber" },

    materials = { "Iron", "Steel", "Bronze", "Brass", "Stone", "Oak", "Bone",
                  "Copper", "Obsidian", "Ivory", "Granite", "Leather" },

    numbers = { "Three", "Five", "Seven", "Nine", "Twelve", "Thirteen",
                "Forty", "Hundred", "Thousand" },

    collectives = { "Company", "Free Company", "Band", "Order", "Brotherhood",
                    "Legion", "Host", "Banner", "Fellowship", "Guard", "Sworn" },

    --{ singular, plural } so collective-of-emblem names get a sensible nickname.
    emblems = {
        { "Rose", "Roses" }, { "Spear", "Spears" }, { "Crown", "Crowns" },
        { "Hand", "Hands" }, { "Skull", "Skulls" }, { "Star", "Stars" },
        { "Oak", "Oaks" }, { "Lantern", "Lanterns" }, { "Anvil", "Anvils" },
        { "Serpent", "Serpents" }, { "Tower", "Towers" }, { "Sun", "Suns" },
        { "Moon", "Moons" }, { "Coin", "Coins" }, { "Gauntlet", "Gauntlets" },
        { "Key", "Keys" }, { "Chalice", "Chalices" }, { "Feather", "Feathers" },
    },

    emblemModifiers = { "Broken", "Burning", "Silent", "Hollow", "Bleeding",
                        "Laughing", "Gilded", "Crooked", "Silver", "Black",
                        "Iron", "Last", "Shattered", "Weeping" },

    epithets = { "Dawn", "Ash", "Winter", "the Last Light", "the Long Road",
                 "the Red Hand", "the Ninth Gate", "the Shattered Crown",
                 "No Banner", "the Lost Coin", "the Pale March", "the Iron Hills",
                 "the Black Vale", "the Burning Bridge", "the Open Sky" },

    prefixes = { "Black", "Red", "Iron", "Ash", "Storm", "Grim", "Gold",
                 "Thorn", "Wolf", "Dusk", "Raven", "Frost" },

    suffixes = { "thorn", "fall", "brand", "ward", "helm", "vale", "shield",
                 "stone", "crow", "mark", "wood", "gate" },

    leaderNames = { "Halvard", "Varga", "Orsolya", "Bram", "Kestrel", "Idris",
                    "Morwen", "Tasso", "Ulfric", "Yselde", "Corvin", "Maren",
                    "Dagny", "Rook", "Sabine", "Ottokar", "Lysa", "Garrick",
                    "Ines", "Fenna", "Aldous", "Brisa", "Caspar", "Old Mags",
                    "One-Eyed Jory", "Red Tamsin", "Black Anselm", "Mad Petra" },
}

-----------------------------------------------------------------------------
-- Helpers
-----------------------------------------------------------------------------

---@param name string
---@return string
local function possessive(name)
    if name:sub(-1):lower() == "s" then return name .. "'" end
    return name .. "'s"
end

---@param word string
---@return string
local function firstLetter(word)
    return word:sub(1, 1):lower()
end

local STOPWORDS = { ["the"] = true, ["of"] = true, ["no"] = true }

--Key words of a name, lowercased, possessives stripped.
---@param name string
---@return string[]
local function keyWords(name)
    local words = {}
    for w in name:gmatch("[%a%-']+") do
        w = w:lower():gsub("'s$", "")
        w = w:gsub("'$", "")
        if not STOPWORDS[w] then words[#words + 1] = w end
    end
    return words
end

--Rejects names that repeat a word or a root ("Iron Ironclads", "Stormbrand Stormhawks").
---@param name string
---@return boolean
local function isBadCombination(name)
    local words = keyWords(name)
    for i = 1, #words do
        for j = i + 1, #words do
            local a, b = words[i], words[j]
            if a == b then return true end
            local n = math.min(4, #a, #b)
            if n >= 3 and a:sub(1, n) == b:sub(1, n) then return true end
        end
    end
    return false
end

---@param tone any
---@return boolean
local function isValidTone(tone)
    for _, t in ipairs(TONES) do
        if t == tone then return true end
    end
    return false
end

-----------------------------------------------------------------------------
-- Context: slot-filling functions bound to a tone and RNG
-----------------------------------------------------------------------------

---@class EotwCompanyNamesContext
---@field pick fun(list: any[]): any
---@field toned fun(byTone: table<string, string[]>): string
---@field group fun(): string
---@field follow fun(prev: string, gen: (fun(): any), keyOf: (fun(x: any): string)|nil): any
---@field leader fun(): string

---@param T table
---@param tone string
---@param rand fun(n?: integer): number
---@param leaderFn? fun(): string
---@return EotwCompanyNamesContext
local function newContext(T, tone, rand, leaderFn)
    local ctx = {}

    function ctx.pick(list)
        return list[rand(#list)]
    end

    --Draw from a tone-keyed table, occasionally from a different tone for spice.
    function ctx.toned(byTone)
        local t = tone
        if rand() < EotwCompanyNames.offToneChance then
            t = TONES[rand(#TONES)]
        end
        return ctx.pick(byTone[t])
    end

    function ctx.group()
        local w = EotwCompanyNames.groupWeights
        local r = rand() * (w.beasts + w.warriors + w.arms)
        if r < w.beasts then
            return ctx.toned(T.beasts)
        elseif r < w.beasts + w.warriors then
            return ctx.toned(T.warriors)
        else
            return ctx.toned(T.arms)
        end
    end

    --Generate a word to follow `prev`, nudged toward alliteration.
    --`keyOf` extracts the comparable string if gen returns something else (e.g. a pair).
    function ctx.follow(prev, gen, keyOf)
        keyOf = keyOf or function(x) return x end
        local w = gen()
        if firstLetter(keyOf(w)) ~= firstLetter(prev)
           and rand() < EotwCompanyNames.alliterationRerollChance then
            w = gen()
        end
        return w
    end

    function ctx.leader()
        return leaderFn and leaderFn() or ctx.pick(T.leaderNames)
    end

    return ctx
end

-----------------------------------------------------------------------------
-- Templates: each returns name, nickname
-----------------------------------------------------------------------------

---@alias EotwCompanyNameTemplate {weight: number, fn: fun(c: EotwCompanyNamesContext, T: table): string, string}

---@type EotwCompanyNameTemplate[]
EotwCompanyNames.templates = {
    --1: The [Adjective] [Group]  -- The Glorious Falcons
    { weight = 4, fn = function(c, T)
        local a = c.toned(T.adjectives)
        local g = c.follow(a, c.group)
        return "The " .. a .. " " .. g, "the " .. g
    end },

    --2: The [Color] [Group]  -- The Red Eagles
    { weight = 3, fn = function(c, T)
        local col = c.pick(T.colors)
        local g = c.follow(col, c.group)
        return "The " .. col .. " " .. g, "the " .. g
    end },

    --3: The [Material] [Group]  -- The Iron Wolves
    { weight = 2, fn = function(c, T)
        local m = c.pick(T.materials)
        local g = c.follow(m, c.group)
        return "The " .. m .. " " .. g, "the " .. g
    end },

    --4: The [Number] [Group]  -- The Nine Spears
    { weight = 2, fn = function(c, T)
        local n = c.pick(T.numbers)
        local g = c.follow(n, c.group)
        return "The " .. n .. " " .. g, "the " .. g
    end },

    --5: [Leader]'s [Group]  -- Halvard's Hounds
    { weight = 2, fn = function(c, T)
        local l = c.leader()
        local lastWord = l:match("(%S+)$")
        local g = c.follow(lastWord, c.group)
        return possessive(l) .. " " .. g, possessive(lastWord) .. " lot"
    end },

    --6: The [Group] of [Epithet]  -- The Wolves of the Long Road
    { weight = 2, fn = function(c, T)
        local g = c.group()
        local e = c.pick(T.epithets)
        return "The " .. g .. " of " .. e, "the " .. g
    end },

    --7: The [Collective] of the [Emblem Modifier] [Emblem]  -- The Order of the Silver Rose
    { weight = 2, fn = function(c, T)
        local col = c.pick(T.collectives)
        local m = c.pick(T.emblemModifiers)
        local e = c.follow(m, function() return c.pick(T.emblems) end,
                           function(pair) return pair[1] end)
        return "The " .. col .. " of the " .. m .. " " .. e[1], "the " .. e[2]
    end },

    --8: The [Compound] [Collective]  -- The Stormbrand Company
    { weight = 2, fn = function(c, T)
        local p = c.pick(T.prefixes)
        local s
        repeat s = c.pick(T.suffixes) until s ~= p:lower()
        local compound = p .. s
        local col = c.pick(T.collectives)
        return "The " .. compound .. " " .. col, "the " .. compound .. "s"
    end },

    --9: The [Adjective] [Number]  -- The Damned Hundred
    { weight = 1, fn = function(c, T)
        local a = c.toned(T.adjectives)
        local n = c.follow(a, function() return c.pick(T.numbers) end)
        return "The " .. a .. " " .. n, "the " .. n
    end },
}

---@param rand fun(n?: integer): number
---@return integer, EotwCompanyNameTemplate
local function pickTemplate(rand)
    local total = 0
    for _, t in ipairs(EotwCompanyNames.templates) do total = total + t.weight end
    local r = rand() * total
    for i, t in ipairs(EotwCompanyNames.templates) do
        r = r - t.weight
        if r < 0 then return i, t end
    end
    local n = #EotwCompanyNames.templates
    return n, EotwCompanyNames.templates[n]
end

-----------------------------------------------------------------------------
-- Public API
-----------------------------------------------------------------------------

local MAX_ATTEMPTS = 50

--A random company name, and {nickname, tone, template}.
---@param options? EotwCompanyNamesOptions
---@return string name
---@return {nickname: string, tone: string, template: integer, name?: string} info
function EotwCompanyNames.Generate(options)
    options = options or {}
    local rand = options.random or math.random
    local T = EotwCompanyNames.tables

    local tone = options.tone
    if not isValidTone(tone) then
        tone = TONES[rand(#TONES)]
    end
    ---@cast tone string

    local ctx = newContext(T, tone, rand, options.leaderName)
    local used = options.used

    local name, nickname, templateIndex = "", "", 1
    for _ = 1, MAX_ATTEMPTS do
        local idx, template = pickTemplate(rand)
        name, nickname = template.fn(ctx, T)
        templateIndex = idx

        local taken = used and (used[name] or used["nick:" .. nickname:lower()])
        if not isBadCombination(name) and not taken then
            break
        end
    end

    if used then
        used[name] = true
        used["nick:" .. nickname:lower()] = true
    end

    return name, { nickname = nickname, tone = tone, template = templateIndex }
end

--`count` distinct names: a list of {name, nickname, tone, template}.
---@param count integer
---@param options? EotwCompanyNamesOptions
---@return {nickname: string, tone: string, template: integer, name?: string}[]
function EotwCompanyNames.GenerateMany(count, options)
    options = options or {}
    local opts = {}
    for k, v in pairs(options) do opts[k] = v end
    opts.used = opts.used or {}

    local results = {}
    for i = 1, count do
        local name, info = EotwCompanyNames.Generate(opts)
        info.name = name
        results[i] = info
    end
    return results
end
