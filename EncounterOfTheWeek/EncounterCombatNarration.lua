local mod = dmhub.GetModLoading()

--Encounter of the Week: combat narration.
--
--A script's "## Narration: <name>" sections under "# Encounter" (parsed in
--EncounterScript.lua, "combat narration") are what a Director would read out
--as the fight plays: "The zombies lurch forward, hungry for your flesh!".
--Each names a moment ("When:"), one or more versions of the text
--("Narrate:", one picked at random, never the same twice running) and how
--often it may play ("Repeat:", once by default).
--
--Two kinds of moment:
--  * monster beats, offered by the Monster AI just before each one plays
--    (MonsterAI.RegisterNarrationSource): a monster acting, moving,
--    advancing, charging, attacking, using an ability or Malice, a villain
--    action, a retreat, and the monsters' first turn. The AI waits for the
--    narration to finish typing (plus a moment to read it) before acting.
--  * the fight's own moments, noticed by the host polling the board: the
--    fight begins, a round begins, a monster is winded or destroyed, the last
--    of a kind falls, a captain falls, half the monsters are down, one is
--    left, reinforcements arrive, a hero is winded, dying or dead.
--
--What plays is published to a shared document as a short queue of
--{seq, text, startAt, duration} (server time), so every client types the
--same text at the same moment in its own banner panel at the top of the
--screen, in italics. While it shows, the tip banner's other notices
--("Waiting for ...") wait (a selfDrawn notice, GameHud.lua).
--
--What has played is kept in the same document per fight (the initiative
--queue's guid), so "once" means once per fight. It is not rolled back by
--Revert Turn: the table has already heard it.

EncounterCombatNarration = rawget(_G, "EncounterCombatNarration") or {}
local N = EncounterCombatNarration

local DOC_ID = "eotwCombatNarration"

--Typing speed, characters per second, and how long the text stays after it
--has typed: a base plus time to read it, within these bounds.
N.typeSpeed = 40
N.holdBase = 1.5
N.holdPerChar = 1 / 45
N.holdMin = 2
N.holdMax = 6
--Gap between two queued narrations, seconds.
N.gap = 0.4
--How often the host looks at the board for the fight's own moments.
N.pollSeconds = 0.25

local function lower(s)
    return string.lower(s or "")
end

--- How long a narration of `text` is up: typing plus reading time.
--- @param text string
--- @return number seconds
function N.Duration(text)
    local length = #(text or "")
    local hold = N.holdBase + length * N.holdPerChar
    hold = math.max(N.holdMin, math.min(N.holdMax, hold))
    return length / N.typeSpeed + hold
end

--- reading the script ----------------------------------------------------------

--The fight's narrations (the "# Encounter" beat this path reaches), cached per
--game update: the Monster AI asks before every beat.
local m_cache = { update = nil, list = {} }

--- @return table[] the parsed narration sections with a moment and text
function N.Narrations()
    if m_cache.update == dmhub.ngameupdate then
        return m_cache.list
    end
    local list = {}
    pcall(function()
        if not (EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestRunning()) then
            return
        end
        local montage = rawget(_G, "EncounterMontage")
        if montage == nil then
            return
        end
        local beat = EncounterOfTheWeekGame.FightBeat(montage.FindMapScript())
        if beat == nil then
            return
        end
        for _, n in ipairs(beat.narrations or {}) do
            if n.event ~= nil and #(n.lines or {}) > 0 then
                list[#list + 1] = n
            end
        end
    end)
    m_cache.update = dmhub.ngameupdate
    m_cache.list = list
    return list
end

--The fight now on, as a key, or nil.
local function FightKey()
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then
        return nil
    end
    local guid = q:try_get("guid")
    if guid == nil then
        return nil
    end
    return tostring(guid)
end

--- True while a fight with narrations is on.
--- @return boolean
function N.Active()
    return FightKey() ~= nil and #N.Narrations() > 0
end

--- matching ------------------------------------------------------------------

--The spellings a script name can match: as written, singular, without a
--trailing "squad" or "captain".
local function NameForms(name)
    local forms = { name }
    local function Add(s)
        if s ~= nil and s ~= "" then
            forms[#forms + 1] = s
        end
    end
    local base = string.gsub(name, "%s+squads?$", "")
    base = string.gsub(base, "%s+captains?$", "")
    if base ~= name then
        Add(base)
    end
    for _, b in ipairs({ name, base }) do
        if string.sub(b, -3) == "ies" then
            Add(string.sub(b, 1, -4) .. "y")
        end
        if string.sub(b, -2) == "es" then
            Add(string.sub(b, 1, -3))
        end
        if string.sub(b, -1) == "s" then
            Add(string.sub(b, 1, -2))
        end
    end
    return forms
end

--- Does the token answer to one of `names` (nil = any)? A name matches the
--- token's name, a token named "<name> <anything>" ("Zombie 2"), or the
--- monster's bestiary type, singular or plural.
--- @param token CharacterToken|nil
--- @param names string[]|nil lower case
--- @return boolean
function N.TokenMatches(token, names)
    if names == nil then
        return true
    end
    if token == nil or not token.valid then
        return false
    end
    local tokenName = lower(token.name)
    local monsterType = ""
    pcall(function() monsterType = lower(token.properties:try_get("monster_type") or "") end)
    for _, name in ipairs(names) do
        for _, form in ipairs(NameForms(lower(name))) do
            if tokenName == form or string.sub(tokenName, 1, #form + 1) == form .. " " or monsterType == form then
                return true
            end
        end
    end
    return false
end

local function AnyMatches(tokens, names)
    for _, token in ipairs(tokens or {}) do
        if N.TokenMatches(token, names) then
            return true
        end
    end
    return false
end

--How specific each moment is: when several narrations fit one beat, the most
--specific plays ("uses Clobber and Clutch" over "attacks" over "acts").
local SPECIFICITY = {
    use = 10, villain = 9, malice = 8, retreat = 8, charge = 6, attack = 5, advance = 4, move = 3, act = 1,
    lastdestroyed = 6, captain = 5, destroyed = 4, winded = 3,
}

local function Specificity(event)
    local score = SPECIFICITY[event.kind] or 1
    if event.moved ~= nil then
        score = score + 2
    end
    if event.malice then
        score = score + 1
    end
    if event.names ~= nil or event.minionsRemain then
        score = score + 0.5
    end
    return score
end

--- What a monster beat is, for matching: the plain facts of a preview.
--- @param preview table a MonsterAI:BuildPlanPreview table
--- @return table
function N.DescribeBeat(preview)
    local attacking = false
    for _, attack in ipairs(preview.attacks or {}) do
        if not attack.friendly then
            attacking = true
        end
    end
    local moved = #(preview.moves or {}) > 0
    local ability = nil
    if preview.ability ~= nil and not preview.moveOnly and not preview.retreat
        and (not preview.squad or #(preview.attacks or {}) > 0) then
        ability = preview.ability.name
    end
    return {
        actors = preview.actors or { preview.actor },
        ability = ability,
        moved = moved,
        attacking = attacking,
        charging = preview.charging == true,
        malice = preview.malice ~= nil,
        villain = preview.villain == true,
        retreat = preview.retreat == true,
    }
end

--- Does a narration's moment fit this beat?
--- @param event table a parsed "When:" (EncounterScript.ParseNarrationEvent)
--- @param beat table N.DescribeBeat
--- @return boolean
function N.BeatMatches(event, beat)
    if not AnyMatches(beat.actors, event.names) then
        return false
    end
    local k = event.kind
    if k == "act" then
        return true
    elseif k == "move" then
        return beat.moved
    elseif k == "advance" then
        return beat.moved and not beat.attacking and not beat.malice and not beat.villain and not beat.retreat
    elseif k == "charge" then
        return beat.charging
    elseif k == "attack" then
        return beat.attacking
    elseif k == "malice" then
        return beat.malice
    elseif k == "villain" then
        return beat.villain
    elseif k == "retreat" then
        return beat.retreat
    elseif k == "use" then
        if beat.ability == nil or lower(beat.ability) ~= lower(event.ability) then
            return false
        end
        if event.moved ~= nil and event.moved ~= beat.moved then
            return false
        end
        if event.malice and not beat.malice then
            return false
        end
        return true
    end
    return false
end

--- the fight's catalog (builder menus and validator) ---------------------------

--Kit entries the Monster AI plays as a beat of its own (not triggers).
local g_beatKinds = {
    ["Signature Ability"] = true, ["Heroic Ability"] = true, ["Ability"] = true, ["Maneuver"] = true,
    ["Malice"] = true, ["Villain Action"] = true, ["Main Action"] = true,
}

--- The monsters in a fight and what the Monster AI does with each: the
--- opening islands and every reinforcement group. `encounterOf(island)`
--- returns an island's Encounter (EncounterReinforcements.IslandEncounter
--- or the builder's own lookup).
--- Returns {monsters = {{type, minion, abilities = {{name, kind, usable,
--- reason, malice, villain}}}}, reinforcements = {name, ...}}, monsters in
--- the order first met, each type once.
--- @param beat table a parsed "# Encounter" beat
--- @param encounterOf fun(island: table): any
--- @return table
function N.Catalog(beat, encounterOf)
    local result = { monsters = {}, reinforcements = {} }
    local seen = {}
    local function AddEncounter(encounter)
        local groups = nil
        pcall(function() groups = encounter.groups end)
        for _, group in ipairs(groups or {}) do
            for monsterid, quantity in pairs(group.monsters or {}) do
                local asset = assets.monsters[monsterid]
                local props = asset ~= nil and asset.properties or nil
                local monsterType = props ~= nil and props:try_get("monster_type") or nil
                if type(monsterType) == "string" and monsterType ~= "" and not seen[lower(monsterType)]
                    and type(quantity) == "number" and quantity > 0 then
                    seen[lower(monsterType)] = true
                    ---@cast props -nil
                    local entry = { type = monsterType, name = asset.name, minion = props:try_get("minion", false) == true, abilities = {} }
                    local support = nil
                    pcall(function() support = MonsterAI.AssessBestiarySupport(monsterid) end)
                    local listed = {}
                    for _, e in ipairs(support ~= nil and support.entries or {}) do
                        if g_beatKinds[e.kind] then
                            listed[lower(e.name)] = true
                            entry.abilities[#entry.abilities + 1] = {
                                name = e.name, kind = e.kind, usable = e.usable == true, reason = e.reason,
                                malice = e.kind == "Malice", villain = e.kind == "Villain Action",
                            }
                        end
                    end
                    --abilities other creatures grant in play (a pollywog's Quick Snack):
                    --not on the stat block, but a Monster AI move names them for this type.
                    pcall(function()
                        for _, move in pairs(MonsterAI.moves) do
                            local mine = false
                            for _, t in ipairs(move.monsters or {}) do
                                if lower(t) == lower(monsterType) or lower(t) == lower(asset.name) then
                                    mine = true
                                end
                            end
                            for _, name in ipairs(mine and move.abilities or {}) do
                                if not listed[lower(name)] then
                                    listed[lower(name)] = true
                                    entry.abilities[#entry.abilities + 1] = { name = name, kind = "Ability", usable = true }
                                end
                            end
                        end
                    end)
                    result.monsters[#result.monsters + 1] = entry
                end
            end
        end
    end
    for _, island in ipairs(beat.islands or {}) do
        local encounter = nil
        pcall(function() encounter = encounterOf(island) end)
        if encounter ~= nil then
            AddEncounter(encounter)
        end
    end
    for _, r in ipairs(beat.reinforcements or {}) do
        result.reinforcements[#result.reinforcements + 1] = r.name
        for _, island in ipairs(r.islands or {}) do
            local encounter = nil
            pcall(function() encounter = encounterOf(island) end)
            if encounter ~= nil then
                AddEncounter(encounter)
            end
        end
    end
    return result
end

--- The catalog entries a script name answers to (a type or bestiary name,
--- singular or plural).
--- @param catalog table N.Catalog
--- @param name string
--- @return table[]
function N.CatalogMatches(catalog, name)
    local found = {}
    for _, m in ipairs(catalog.monsters) do
        for _, form in ipairs(NameForms(lower(name))) do
            if lower(m.type) == form or lower(m.name) == form then
                found[#found + 1] = m
                break
            end
        end
    end
    return found
end

--- Problems with a fight's narrations: monsters it does not have,
--- abilities they lack or the Monster AI never uses, reinforcements it does
--- not have. Returns a list of problem strings.
--- @param beat table a parsed "# Encounter" beat
--- @param encounterOf fun(island: table): any
--- @return string[]
function N.Problems(beat, encounterOf)
    local problems = {}
    if #(beat.narrations or {}) == 0 then
        return problems
    end
    local catalog = N.Catalog(beat, encounterOf)
    local T = UIText.T
    for _, n in ipairs(beat.narrations) do
        local event = n.event
        if event ~= nil then
            local monsters = catalog.monsters
            local known = true
            if event.names ~= nil and #catalog.monsters > 0 then
                monsters = {}
                for _, name in ipairs(event.names) do
                    local found = N.CatalogMatches(catalog, name)
                    if #found == 0 then
                        known = false
                        problems[#problems + 1] = T("author.script.narration.no_such_monster", { name = n.name, monster = name })
                    end
                    for _, m in ipairs(found) do
                        monsters[#monsters + 1] = m
                    end
                end
            end
            if known and event.kind == "use" and #monsters > 0 then
                local has, usable, reason = false, false, nil
                for _, m in ipairs(monsters) do
                    for _, a in ipairs(m.abilities) do
                        if lower(a.name) == lower(event.ability) then
                            has = true
                            usable = usable or a.usable
                            reason = reason or a.reason
                        end
                    end
                end
                if not has then
                    problems[#problems + 1] = T("author.script.narration.no_such_ability", { name = n.name, ability = event.ability })
                elseif not usable then
                    problems[#problems + 1] = T("author.script.narration.ability_unused", { name = n.name, ability = event.ability, reason = reason or "" })
                end
            end
            if event.kind == "reinforcements" and event.reinforcements ~= nil then
                local found = false
                for _, r in ipairs(catalog.reinforcements) do
                    if lower(r) == lower(event.reinforcements) then
                        found = true
                    end
                end
                if not found then
                    problems[#problems + 1] = T("author.script.narration.no_such_reinforcements", { name = n.name, reinforcements = event.reinforcements })
                end
            end
        end
    end
    return problems
end

--- the shared document -----------------------------------------------------

local function Doc()
    return mod:GetDocumentSnapshot(DOC_ID)
end

--What has played this fight: {[narration id] = {count, round, bag, last}}.
local function FiredFor(data, fight)
    if data.fight ~= fight then
        return {}
    end
    return data.fired or {}
end

local function CurrentRound()
    local q = dmhub.initiativeQueue
    return q ~= nil and tonumber(q.round) or 0
end

--- May this narration play again?
--- @param n table
--- @param fired table|nil its record
--- @return boolean
function N.MayPlay(n, fired)
    if fired == nil or (fired.count or 0) == 0 then
        return true
    end
    local r = n["repeat"] or { kind = "once" }
    if r.kind == "always" then
        return true
    elseif r.kind == "round" then
        return fired.round ~= CurrentRound()
    elseif r.kind == "times" then
        return (fired.count or 0) < (r.times or 1)
    end
    return false
end

--- Pick a version: shuffled, all used before any repeats, never the same
--- twice running. `fired` carries the bag between calls; returns the index.
--- @param count integer how many versions
--- @param fired table the narration's record (bag and last are updated)
--- @return integer
function N.PickLine(count, fired)
    if count <= 1 then
        fired.last = 1
        return 1
    end
    local bag = fired.bag
    if type(bag) ~= "table" or #bag == 0 then
        bag = {}
        for i = 1, count do
            bag[i] = i
        end
        for i = count, 2, -1 do
            local j = math.random(i)
            bag[i], bag[j] = bag[j], bag[i]
        end
        if bag[1] == fired.last then
            bag[1], bag[count] = bag[count], bag[1]
        end
    end
    local pick = table.remove(bag, 1)
    if pick == nil or pick > count then
        pick = 1
    end
    fired.bag = bag
    fired.last = pick
    return pick
end

--- Play narrations (each a parsed section): records them as played this
--- fight, picks each one's version and queues the texts. Returns the server
--- time the last of them finishes, or nil when none played.
--- @param list table[]
--- @param extra nil|fun(data: table) more changes to make in the same write
--- @return number|nil
function N.Play(list, extra)
    local fight = FightKey()
    if fight == nil or (#list == 0 and extra == nil) then
        return nil
    end
    local doc = Doc()
    local data = doc.data
    local now = dmhub.serverTime
    doc:BeginChange()
    if data.fight ~= fight then
        data.fight = fight
        data.fired = {}
        data.firstTurn = nil
    end
    data.fired = data.fired or {}
    local queue = {}
    local startAt = now
    for _, item in ipairs(data.queue or {}) do
        if type(item) == "table" and (item.startAt or 0) + (item.duration or 0) > now then
            queue[#queue + 1] = item
            startAt = math.max(startAt, item.startAt + item.duration + N.gap)
        end
    end
    local endsAt = nil
    for _, n in ipairs(list) do
        local fired = data.fired[n.id] or {}
        local index = N.PickLine(#n.lines, fired)
        fired.count = (fired.count or 0) + 1
        fired.round = CurrentRound()
        data.fired[n.id] = fired
        local text = n.lines[index].text
        local duration = N.Duration(text)
        queue[#queue + 1] = { seq = dmhub.GenerateGuid(), text = text, startAt = startAt, duration = duration }
        endsAt = startAt + duration
        startAt = endsAt + N.gap
        print(string.format("EotW narration: '%s' (%s) plays: %s", n.name, n.id, text))
    end
    data.queue = queue
    if extra ~= nil then
        extra(data)
    end
    doc:CompleteChange("Encounter narration", { undoable = false })
    return endsAt
end

--- The best narration that may still play among those whose moment `fits`.
--- @param fits fun(event: table, n: table): boolean
--- @return table|nil
function N.Best(fits)
    local data = Doc().data
    local fired = FiredFor(data, FightKey())
    local best, bestScore = nil, nil
    for _, n in ipairs(N.Narrations()) do
        if fits(n.event, n) and N.MayPlay(n, fired[n.id]) then
            local score = Specificity(n.event)
            if best == nil or score > bestScore then
                best, bestScore = n, score
            end
        end
    end
    return best
end

--- monster beats (from the Monster AI) ----------------------------------------

--- The Monster AI's narration source: the beat about to play. Returns the
--- server time its narration finishes, or nil.
--- @param ai table
--- @param preview table
--- @return number|nil
function N.OnMonsterBeat(ai, preview)
    if not N.Active() then
        return nil
    end
    local beat = N.DescribeBeat(preview)
    local list = {}
    local fight = FightKey()
    local data = Doc().data
    local firstTurn = data.fight ~= fight or data.firstTurn ~= true
    if firstTurn then
        local opening = N.Best(function(event) return event.kind == "firstturn" end)
        if opening ~= nil then
            list[#list + 1] = opening
        end
    end
    local best = N.Best(function(event) return N.BeatMatches(event, beat) end)
    if best ~= nil then
        list[#list + 1] = best
    end
    if #list == 0 and not firstTurn then
        return nil
    end
    return N.Play(list, firstTurn and function(d) d.firstTurn = true end or nil)
end

--The Monster AI mod loads after this one (and its MonsterAI.lua starts the
--source list empty), so register from a background check: once it is there,
--and again whenever a reload of it has emptied the list.
local function EnsureNarrationSource()
    local ai = rawget(_G, "MonsterAI")
    if ai == nil then
        return
    end
    pcall(function()
        if ai.narrationSources.eotw == nil then
            ai.RegisterNarrationSource("eotw", {
                active = N.Active,
                beat = N.OnMonsterBeat,
            })
        end
    end)
end

dmhub.Coroutine(function()
    while not mod.unloaded do
        EnsureNarrationSource()
        coroutine.yield(1)
    end
end)

--- the fight's own moments (host) ------------------------------------------------

--- Play the best narration for a moment of the fight (not a monster beat).
--- `fits` narrows it further than the kind (who was destroyed, which round).
--- @param kind string
--- @param fits nil|fun(event: table): boolean
--- @return number|nil
function N.Moment(kind, fits)
    local best = N.Best(function(event)
        return event.kind == kind and (fits == nil or fits(event))
    end)
    if best == nil then
        return nil
    end
    return N.Play({ best })
end

--- Reinforcements arrived (EncounterReinforcements, on the host).
--- @param name string|nil the section's or wave's name
function N.OnReinforcements(name)
    if not N.Active() then
        return
    end
    N.Moment("reinforcements", function(event)
        return event.reinforcements == nil or lower(event.reinforcements) == lower(name)
            or lower("the " .. event.reinforcements) == lower(name)
    end)
end

local function IsHeroToken(token)
    local hero = false
    pcall(function() hero = token.properties:IsHero() end)
    return hero
end

--A monster for the fight's count: on the map, not a hero or anything a player
--controls, a bestiary creature, not one of the script's bystanders.
local function IsMonsterToken(token)
    if token == nil or not token.valid or token.properties == nil or token.playerControlled then
        return false
    end
    if IsHeroToken(token) then
        return false
    end
    local monsterType = nil
    pcall(function() monsterType = token.properties:try_get("monster_type") end)
    if type(monsterType) ~= "string" or monsterType == "" then
        return false
    end
    local bystander = false
    pcall(function() bystander = EncounterOfTheWeekGame.IsBystander(token) end)
    return not bystander
end

local function IsDown(token)
    if token == nil or not token.valid or token.despawned or token.properties == nil then
        return true
    end
    local props = token.properties
    if props.minion and props:try_get("minionDead", false) then
        return true
    end
    return props:IsDead()
end

local function IsWinded(token)
    local winded = false
    pcall(function()
        if not token.properties.minion then
            winded = token.properties:IsWinded() == true
        end
    end)
    return winded
end

--The squad a creature captains, or nil when it is not a captain.
local function CaptainOf(token)
    local squad = nil
    pcall(function()
        if not token.properties.minion then
            squad = token.properties:MinionSquad()
        end
    end)
    return squad
end

--Does any minion of a squad still stand?
local function SquadHasMinions(monsters, squad)
    for _, token in pairs(monsters) do
        local mine = false
        pcall(function()
            mine = token.properties.minion and token.properties:MinionSquad() == squad
        end)
        if mine then
            return true
        end
    end
    return false
end

--What the host saw last poll, per fight.
local m_watch = nil

--Creatures that left through a Retreat zone: gone, but not destroyed.
local function RetreatedIds()
    local ids = {}
    pcall(function()
        local live = dmhub.initiativeQueue:try_get("liveEncounter")
        if live ~= nil then
            for _, r in ipairs(live:GetRetreated()) do
                ids[r.charid] = true
            end
        end
    end)
    return ids
end

--One poll: compare the board with what was seen last time and play the
--narrations for whatever happened in between.
local function WatchTick()
    local fight = FightKey()
    if fight == nil or #N.Narrations() == 0 then
        m_watch = nil
        return
    end
    local round = CurrentRound()
    local monsters, heroes = {}, {}
    for _, token in ipairs(dmhub.allTokens) do
        if IsMonsterToken(token) and not IsDown(token) then
            monsters[token.charid] = token
        elseif token.valid and token.properties ~= nil and IsHeroToken(token) then
            heroes[token.charid] = token
        end
    end

    if m_watch == nil or m_watch.fight ~= fight then
        --a new fight: note who is here; only the fight's start plays now.
        m_watch = { fight = fight, round = round, monsters = {}, heroes = {}, total = 0, destroyed = 0, half = false, oneLeft = false }
        for charid, token in pairs(monsters) do
            m_watch.monsters[charid] = { token = token, winded = IsWinded(token), captain = CaptainOf(token) }
            m_watch.total = m_watch.total + 1
        end
        for charid, token in pairs(heroes) do
            local hp = token.properties:CurrentHitpoints()
            m_watch.heroes[charid] = { winded = IsWinded(token), dying = hp <= 0, dead = token.properties:IsDead() }
        end
        if round >= 1 then
            N.Moment("fightstart")
            N.Moment("round", function(event) return event.round == round end)
        end
        return
    end

    local w = m_watch
    if round ~= w.round then
        w.round = round
        N.Moment("round", function(event) return event.round == round or (event.round == nil and round >= 2) end)
    end

    --monsters that came (reinforcements, summons) join the count.
    for charid, token in pairs(monsters) do
        if w.monsters[charid] == nil then
            w.monsters[charid] = { token = token, winded = IsWinded(token), captain = CaptainOf(token) }
            w.total = w.total + 1
        end
    end

    local retreated = nil
    for charid, seen in pairs(w.monsters) do
        local token = monsters[charid]
        if token == nil then
            --gone: destroyed, unless it ran.
            retreated = retreated or RetreatedIds()
            w.monsters[charid] = nil
            local was = seen.token
            if not retreated[charid] then
                w.destroyed = w.destroyed + 1
                local liveTokens = {}
                for _, other in pairs(monsters) do
                    liveTokens[#liveTokens + 1] = other
                end
                --a captain's line wins over "the last <type>" when both fit.
                local played = nil
                if seen.captain ~= nil then
                    local minionsLeft = SquadHasMinions(monsters, seen.captain)
                    played = N.Moment("captain", function(event)
                        return not event.minionsRemain or minionsLeft
                    end)
                end
                if played == nil then
                    played = N.Moment("lastdestroyed", function(event)
                        return N.TokenMatches(was, event.names) and not AnyMatches(liveTokens, event.names)
                    end)
                end
                if played == nil then
                    N.Moment("destroyed", function(event) return N.TokenMatches(was, event.names) end)
                end
            end
        elseif not seen.winded and IsWinded(token) then
            seen.winded = true
            N.Moment("winded", function(event) return N.TokenMatches(token, event.names) end)
        end
    end

    local liveCount = 0
    for _ in pairs(monsters) do
        liveCount = liveCount + 1
    end
    if not w.half and w.total >= 2 and w.destroyed * 2 >= w.total then
        w.half = true
        N.Moment("half")
    end
    if not w.oneLeft and w.total >= 2 and liveCount == 1 then
        w.oneLeft = true
        N.Moment("oneleft")
    end

    for charid, token in pairs(heroes) do
        local seen = w.heroes[charid]
        local hp = token.properties:CurrentHitpoints()
        local now = { winded = IsWinded(token), dying = hp <= 0, dead = token.properties:IsDead() }
        if seen ~= nil then
            if now.dead and not seen.dead then
                N.Moment("herodies")
            elseif now.dying and not seen.dying then
                N.Moment("herodying")
            elseif now.winded and not seen.winded then
                N.Moment("herowinded")
            end
        end
        w.heroes[charid] = now
    end
end

dmhub.Coroutine(function()
    while not mod.unloaded do
        local ok, err = pcall(function()
            local host = false
            pcall(function() host = MapScript.IsElectedHost(game.currentMapId) == true end)
            if host then
                WatchTick()
            else
                m_watch = nil
            end
        end)
        if not ok then
            print("EotW narration: watch failed:", err)
        end
        coroutine.yield(N.pollSeconds)
    end
end)

--- the banner (every client) -------------------------------------------------

--The Monster AI's plan preview showing now (its seq), or nil.
local function ShowingPlanPreview()
    local ai = rawget(_G, "MonsterAI")
    local seq = nil
    if ai ~= nil then
        pcall(function() seq = ai.ShowingPlanPreview() end)
    end
    return seq
end

--A narration that played while a plan preview was up stays on screen,
--fully typed, until that preview goes (Proceed) or another narration starts.
--Each client tracks this itself: the narration it last saw overlap a preview.
local m_overlap = nil --{ item = queue item, preview = preview seq }

--- The queued narration on screen now (or about to fade), or nil.
--- @return table|nil {seq, text, startAt, duration}
function N.Current()
    local now = dmhub.serverTime
    local data = Doc().data
    local waiting = false
    for _, item in ipairs(data.queue or {}) do
        if type(item) == "table" and type(item.text) == "string" then
            local startAt = item.startAt or 0
            if now >= startAt and now < startAt + (item.duration or 0) then
                local preview = ShowingPlanPreview()
                if preview ~= nil then
                    m_overlap = { item = item, preview = preview }
                elseif m_overlap ~= nil and m_overlap.item.seq ~= item.seq then
                    m_overlap = nil
                end
                return item
            elseif now < startAt then
                waiting = true
            end
        end
    end
    --nothing playing: hold the last one while its preview is still up, unless
    --more narration is queued to follow.
    if m_overlap ~= nil then
        if not waiting and m_overlap.preview == ShowingPlanPreview() then
            return m_overlap.item
        end
        m_overlap = nil
    end
    return nil
end

--The tip banner holds its other notices back while a narration shows.
Tip = rawget(_G, "Tip") or {}
Tip.notices = Tip.notices or {}
Tip.notices["eotw-narration"] = {
    id = "eotw-narration",
    priority = 5000,
    selfDrawn = true,
    text = function()
        local item = N.Current()
        return item ~= nil and item.text or nil
    end,
}

local g_bannerGradient = gui.Gradient{
    point_a = { x = 0, y = 0.5 },
    point_b = { x = 1, y = 0.5 },
    stops = {
        { position = 0, color = "#00000000" },
        { position = 0.12, color = "#000000e0" },
        { position = 0.88, color = "#000000e0" },
        { position = 1, color = "#00000000" },
    },
}

--Ask the tip banner to look again now (it otherwise looks once a second), so
--"Waiting for ..." gives way and comes back the moment a narration starts
--and ends.
local function HudInstance()
    local hud = rawget(_G, "GameHud")
    return hud ~= nil and rawget(hud, "instance") or nil
end

local function PokeTipBanner()
    local gh = HudInstance()
    if gh then
        pcall(function() gh:_TipDriverTick() end)
    end
end

local function CreateBannerPanel()
    local label = gui.Label{
        classes = { "narrationText" },
        interactable = false,
        italics = true,
        text = "",
        color = "white",
        fontSize = 20,
        width = "100%",
        height = "auto",
        halign = "center",
        valign = "center",
        textAlignment = "center",
        textWrap = true,
    }
    local shownSeq = nil
    local panel
    panel = gui.Panel{
        id = "eotwNarrationBanner",
        classes = { "narrationBanner" },
        floating = true,
        interactable = false,
        halign = "center",
        valign = "top",
        vmargin = 240,
        width = 920,
        height = "auto",
        minHeight = 80,
        hpad = 130,
        vpad = 16,
        borderBox = true,
        bgimage = "panels/square.png",
        bgcolor = "white",
        gradient = g_bannerGradient,
        cornerRadius = 4,
        thinkTime = 0.03,
        think = function(element)
            local item = N.Current()
            if item == nil then
                if shownSeq ~= nil then
                    shownSeq = nil
                    element:SetClass("visible", false)
                    PokeTipBanner()
                end
                return
            end
            local reveal = rawget(_G, "EncounterMontageStage") ~= nil and EncounterMontageStage.RevealText or nil
            local count = math.floor((dmhub.serverTime - item.startAt) * N.typeSpeed)
            local text = item.text
            if reveal ~= nil then
                text = reveal(item.text, math.max(0, count))
            end
            if label.text ~= text then
                label.text = text
            end
            if shownSeq ~= item.seq then
                shownSeq = item.seq
                element:SetClass("visible", true)
                PokeTipBanner()
            end
        end,
        styles = {
            { selectors = { "narrationBanner" }, opacity = 0, y = -12, transitionTime = 0.3 },
            { selectors = { "narrationBanner", "visible" }, opacity = 1, y = 0, transitionTime = 0.25 },
            { selectors = { "narrationText" }, opacity = 0, transitionTime = 0.3 },
            { selectors = { "narrationText", "parent:visible" }, opacity = 1, transitionTime = 0.25 },
        },
        label,
    }
    return panel
end

--Keep the banner panel on the HUD in EotW games, on top of the tip banner
--(added last). The HUD is rebuilt on a reload, so this checks every so often.
local m_banner = nil
dmhub.Coroutine(function()
    while not mod.unloaded do
        pcall(function()
            if m_banner ~= nil and m_banner.valid then
                return
            end
            if not (EncounterOfTheWeekGame.IsEotwGame() or EncounterOfTheWeekGame.IsTestRunning()) then
                return
            end
            local gh = HudInstance()
            local parent = gh and gh:try_get("parentPanel") or nil
            if parent == nil or not parent.valid then
                return
            end
            m_banner = CreateBannerPanel()
            parent:AddChild(m_banner)
        end)
        coroutine.yield(1)
    end
    if m_banner ~= nil and m_banner.valid then
        m_banner:DestroySelf()
    end
end)

--- Dev: put a narration up now ("/narrate <text>"), to see the banner.
Commands.narrate = function(str)
    if not devmode() then
        return
    end
    local text = str ~= nil and str ~= "" and str or "The zombies look at you with glimmering eyes and charge forward."
    local doc = Doc()
    local now = dmhub.serverTime
    doc:BeginChange()
    doc.data.queue = { { seq = dmhub.GenerateGuid(), text = text, startAt = now, duration = N.Duration(text) } }
    doc:CompleteChange("Encounter narration", { undoable = false })
end
