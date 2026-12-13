--Encounter of the Week: the script parser.
--
--The week's journal document is a SCRIPT: an ordered list of beats, each a
--"#" heading. "# Encounter" is the combat (the [[encounter]] island, played
--exactly as before); "# Montage" is a montage played before it. Design and
--grammar: EncounterOfTheWeek.md, "Encounter scripts: montage beats before
--combat".
--
--This module is PURE Lua: no engine globals are touched at load or parse
--time, so it runs under the bundled lua.exe (tests/encounter_script_test.lua).
--Anything that needs the engine (resolving item and monster names, the
--characteristic/skill tables) is injected by the caller.
--
--Parse output:
--  {
--    beats = { beat, ... },     -- document order
--    warnings = { "line N: ...", ... },
--    hasEncounterTag = bool,    -- a [[encounter]] island anywhere in the text
--    story = { towngate = storySection, conclusion = ..., defeat = ... },
--    part = nil | { number, title (nil if untitled), line },
--  }
--  part: a "# Part 2: The Ossuary" heading makes the document one part of a
--    SERIES -- several encounters on one map, unlocked one after another.
--    Not a beat. See "Encounter series" in EncounterOfTheWeek.md.
--  storySection = { kind = "story", key, title, line, text, tags,
--                   sceneTag, sceneLine }
--    The "# Town Gate", "# Conclusion" and "# Defeat" sections. They are
--    not beats: the town shows the Town Gate text while a party forms, and
--    each client shows the Conclusion (victory) or Defeat text on a story
--    screen before going home.
--  beat = { kind = "montage"|"narrative"|"encounter"|"unknown", title, line,
--           tags = {name,...},
--           -- montage only:
--           intro = "", sceneTag = "scene"|"scene:x"|nil,
--           rounds = { { number, line, entries = { entry, ... },
--                        scaling = { scalingDirective, ... } }, ... },
--           -- narrative only:
--           intro = "", sceneTag = ..., sections = { section, ... },
--           unlocks = { { feature = "intelligence", name, line }, ... },
--           -- encounter only:
--           setup = { setupInstruction, ... } }
--  setupInstruction = { kind = "placeobjects"|"unknown", label = "Trap", line,
--                       text = "Place 4 Snare Trap objects in Trap zones and delete other Trap zones",
--                       -- placeobjects: qty = 4, object = "Snare Trap",
--                       -- zone = "trap" (lower-cased keyword name), deleteOthers = bool }
--  A "Label: Place <n> <Object> object(s) in <Zone> zone(s) [and delete
--  (the) other <Zone> zones]" paragraph under "# Encounter" is a setup
--  instruction the host runs once, right before the monsters are spawned:
--  <n> tiles are drawn at random from every <Zone> zone on the map, one
--  <Object> is placed on each, and with the delete clause every <Zone>
--  tile that was NOT drawn is removed from its zone record (a record left
--  with no tiles is deleted). Any other "Label:" paragraph there is an
--  unknown instruction (warning).
--  scalingDirective = { min = 3, max = 5 (nil = open-ended), line,
--                       removals = { opportunity = 1, threat = 1 },
--                       text = "3-5 Players: -1 Opportunity, -1 Threat" }
--  A "3-5 Players: -1 Opportunity, -1 Threat" line directly under a
--  "## Round N" heading. At that party size the round drops that many of
--  each kind, drawn at random (once, when the party has arrived) from the
--  entries THAT round introduces, skipping any marked "(Required)".
--  EncounterScript.ChooseRemovedEntries makes the draw; the montage stores
--  it and never shows or mentions what it dropped.
--  entry = { id, kind = "opportunity"|"threat", name, required, locked,
--            temporary, round, line,
--            description = "", approach = "", consequence = nil | { text, effects },
--            options = { option, ... } }
--  A heading may carry any of "(Required)", "(Locked)" and "(Temporary)",
--  alone or together ("(Required, Locked)"); the tags are stripped from
--  the name. A LOCKED entry is not on the board at all -- never shown,
--  never approachable, and a locked threat delivers no consequence --
--  until some other outcome's "Unlock <name>" clause lets it on (matched
--  by EncounterScript.MatchKey). It then appears at once if its round has
--  come, or when that round does. Locked entries are out of the
--  party-size draw, like required ones. A TEMPORARY entry does not
--  persist the way every other entry does: it is gone at the end of the
--  round it APPEARED in, and a temporary threat that was not vanquished
--  delivers its consequence there and then rather than at the end of the
--  montage.
--  option = { name, line, text = "", roll = nil | { name, attr, tiers = {...},
--             teasers = { [tierIndex] = "..." | nil },
--             effects = { [tierIndex] = { effect, ... } },
--             riders = { rider, ... } },
--             free = nil | { text, line, effects = { effect, ... } },
--             riders = { rider, ... },
--             knacks = { knack, ... } }
--  An option with no roll whose "|" lines are clauses is a FREE option:
--  taking it applies `free.effects` with no test. `option.riders` are the
--  rider lines written outside a roll block (above it, or under a free
--  option); an Allow rider anywhere on an option makes it SECRET -- a hero
--  who does not meet it never sees it (EncounterMontage.OptionVisible).
--  knack = { requirementText, requirement, line, text = "", roll | free,
--            riders = {}, preLines/postLines, preScene/postScene }
--  A "#### If <requirement>" heading under an option starts a KNACK: an
--  alternative version of the option for a hero who meets the requirement
--  -- a free version (no roll) or a better power table. The first knack a
--  hero meets replaces the option's roll for them (OptionVersion).
--  rider = { effect = "allow"|"edge"|"doubleedge"|"bane"|"doublebane",
--            text = "You are skilled in Magic or you are an Elementalist",
--            line, requirement = { text, unrecognized = bool,
--              alternatives = { { kind = "skill"|"language"|"kindred"|
--                "capability"|"stat"|...|"unknown", name = "magic"
--                (normalized), text = clause }, ... } } }
--  See "riders" below for the line grammar, TestRiders.lua for the
--  requirement vocabulary, and EvaluateRiders for how a hero's facts are
--  weighed against them.
--  A tier line may read "teaser => full text": tiers[t] is the full text
--  (the only part the effect grammar sees) and teasers[t] is what players
--  see before the roll lands. Lines without "=>" have no teaser.
--  tiers always has four entries: [4] is the critical (natural 19-20). When
--  the author wrote only three, [4] is built from tier 3 plus an additional
--  hero token (EncounterScript.AutoCriticalText) and roll.critAuto is true.
--  section = { id, name, line, text = "", prompt = "", sceneTag = nil,
--              mode = "together"|"individual", modeExplicit = bool,
--              implicitOption = bool, options = { narrativeOption, ... },
--              unlocks = { { feature = "intelligence", name, line }, ... } }
--  An "Unlock: <Feature>" line in a narrative beat turns on an optional
--  feature of the game mode (EncounterScript.FEATURES) when that section
--  arrives -- or, written above the first "##", when the beat opens. It is
--  a line of the SCENE, not of an option: a feature is not something the
--  party can choose away. Today the one feature is Intelligence.
--  narrativeOption = { name, line, text = "", implicit = bool,
--                      effects = { effect, ... } }
--  effect = { kind = "item"|"stamina"|"heal"|"temphp"|"surges"|"recovery"|
--                    "loserecovery"|"herotoken"|"intelligence"|"malice"|
--                    "immunityboon" (damageType = "poison", ...)|
--                    "ally"|"vanquish"|
--                    "initiative"|"nosurprise"|"herosurprised"|"fairinitiative"|
--                    "knowstamina"|"revealzones"|"unlock"|"testmod"|
--                    "retreatkill"|"narrative",
--             target = "self"|"party", qty = n, name = "...", text = clause,
--             key = "interrogate the goblin" (unlock: the entry key;
--               testmod: the option key), EncounterScript.MatchKey of name,
--             effect = "edge"|"doubleedge"|"bane"|"doublebane" (testmod:
--               a standing edge/bane on the "### <name>" test, for whoever
--               takes it -- unlike a "|Edge:" rider, which is weighed
--               against the acting hero's own facts),
--             hidden = true (the clause was written inside "{...}": it is
--               applied exactly as written but never shown to a player --
--               EncounterScript.VisibleText takes it out of the display),
--             outcome = "win"|"lose"|"surprise"|"surprised" (initiative only),
--             keyword = "goblin" (knowstamina only: lower-cased, singular),
--             zone = "trap" (revealzones only: lower-cased, singular keyword name),
--             unrecognized = true (narrative clauses the grammar did not match) }

EncounterScript = rawget(_G, "EncounterScript") or {}

--The words this file shows players and authors live in UIText text files
--(EncounterText.lua, EncounterAuthoringText.lua), which must load first.
local T = UIText.T
local TP = UIText.Plural

--cond() is an engine global; give the pure module its own when it is
--missing (the interpreter and the tests).
if rawget(_G, "cond") == nil then
    cond = function(c, a, b)
        if c then
            return a
        end
        return b
    end
end

local NUMBER_WORDS = {
    a = 1, an = 1, one = 1, two = 2, three = 3, four = 4, five = 5,
    six = 6, seven = 7, eight = 8, nine = 9, ten = 10,
}

local function trim(s)
    return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

local function lower(s)
    return string.lower(s)
end

--"one" / "3" / "a" -> number, or nil.
function EncounterScript.ParseQuantity(word)
    if word == nil then
        return nil
    end
    word = lower(trim(word))
    local n = tonumber(word)
    if n ~= nil then
        return math.floor(n)
    end
    return NUMBER_WORDS[word]
end

--A stable id fragment from a name: lowercase, runs of non-alphanumerics
--become single dashes.
local function Slug(name)
    local s = lower(trim(name))
    s = string.gsub(s, "[^%w]+", "-")
    s = string.gsub(s, "^%-+", "")
    s = string.gsub(s, "%-+$", "")
    return s
end

--- effect clauses ---------------------------------------------------------

--The mode marker paragraph of a narrative section: "Choose together:",
--"Choose individually:", "Each hero chooses:", ... Returns "together",
--"individual", "prompt" (a bare "Options:"/"Choose:" that only carries the
--prompt text) or nil when the label is not a marker at all.
local function NarrativeMode(label)
    local lc = lower(trim(label or ""))
    if lc == "" then
        return nil
    end
    local function has(word)
        return string.find(lc, word, 1, true) ~= nil
    end
    if has("together") or has("as one") or has("as a group") or has("agree") or has("unanimous") then
        return "together"
    end
    --"Everyone rolls:" / "All party members make this roll:": every hero
    --makes the section's test (a group test). Before "each hero" below.
    if has("everyone") or has("every hero") or has("all heroes") or has("all party members")
        or has("whole party") or has("each hero rolls") or has("each hero makes") then
        return "everyone"
    end
    if has("individual") or has("separately") or has("each hero") or has("each of you")
        or has("their own") or has("each player") then
        return "individual"
    end
    if lc == "options" or lc == "option" or lc == "choose" or lc == "choice" or lc == "prompt" then
        return "prompt"
    end
    return nil
end

--- feature unlocks ---------------------------------------------------------

--The optional features of Encounter of the Week a script turns on for itself,
--by writing "Unlock: <Feature>" in a narrative beat. Keyed by MatchKey, so
--"unlock: intelligence" and "Unlock: Intelligence" are the same line.
--
--A feature is off unless a script asks for it: a week that never mentions
--Intelligence never shows the pool or the Tactical Preparation screen, and
--plays exactly as it did before the feature existed.
--`explanation` is what the party is told the moment the feature arrives: a
--currency nobody has explained is a number in the corner of the screen.
EncounterScript.FEATURES = {
    intelligence = {
        key = "intelligence",
        name = T("script.feature.intelligence.name"),
        summary = T("author.script.feature.intelligence.summary"),
        explanation = T("script.feature.intelligence.explanation"),
    },
}

--"Unlock: Intelligence" -> the feature record, or nil when the name is not
--one we know. The label is matched loosely ("Unlock", "Unlocks", "Unlock
--feature"), the name through MatchKey.
function EncounterScript.ParseFeatureUnlock(label, rest)
    local lc = lower(trim(label or ""))
    if lc ~= "unlock" and lc ~= "unlocks" and lc ~= "unlock feature" and lc ~= "unlocks feature" then
        return nil, nil
    end
    local name = trim(rest or "")
    if name == "" then
        return nil, ""
    end
    return EncounterScript.FEATURES[EncounterScript.MatchKey(name)], name
end

--Every feature name a script unlocks, as a set keyed by feature key.
function EncounterScript.UnlockedFeatures(parse)
    local result = {}
    for _, b in ipairs((parse and parse.beats) or {}) do
        for _, u in ipairs(b.unlocks or {}) do
            result[u.feature] = true
        end
        for _, sec in ipairs(b.sections or {}) do
            for _, u in ipairs(sec.unlocks or {}) do
                result[u.feature] = true
            end
        end
    end
    return result
end

--Story tracks marked "(Hidden)". Players never see a change to one:
--"You fail. Rite's Progress +2" shows as "You fail."
local g_hiddenTrackKeys = {}

--Story tracks marked "(Secret)": key -> the script's "Secret result:"
--line, or true for the general one. Raising one tells players they
--learned something (EncounterScript.SecretResultLine).
local g_secretTrackKeys = {}

--Adds the parts of a line that change a hidden track to `ranges`.
local function HiddenTrackRanges(text, ranges)
    local braced = #ranges
    for from, clause, to in string.gmatch(text, "()([^%.,;!%?{}]+)()") do
        local inBraces = false
        for i = 1, braced do
            if from >= ranges[i].open and from <= ranges[i].close then
                inBraces = true
            end
        end
        local name = not inBraces and EncounterScript.ParseTrackClause(clause) or nil
        if name ~= nil and g_hiddenTrackKeys[EncounterScript.MatchKey(name)] then
            ranges[#ranges + 1] = { open = from, close = to - 1 }
        end
    end
end

--"{...}" marks a HIDDEN run of a tier (or Consequence:) line: everything
--inside the braces is parsed and applied exactly as if it were written
--plainly, but it is never shown to a player. The braces do not have to
--wrap a whole clause list -- "You gain a Rope. {Unlock the Old Mill}" is
--the normal shape -- and an unterminated "{" hides the rest of the line.
--Returns the brace runs as { open, close } byte indices, in order.
local function HiddenRanges(text)
    local ranges = {}
    local pos = 1
    while true do
        local open = string.find(text, "{", pos, true)
        if open == nil then
            break
        end
        local close = string.find(text, "}", open + 1, true)
        ranges[#ranges + 1] = { open = open, close = close or (#text + 1) }
        if close == nil then
            break
        end
        pos = close + 1
    end
    if next(g_hiddenTrackKeys) ~= nil then
        HiddenTrackRanges(text, ranges)
        table.sort(ranges, function(a, b) return a.open < b.open end)
    end
    return ranges
end

local function InHiddenRange(ranges, i)
    for _, r in ipairs(ranges) do
        if i >= r.open and i <= r.close then
            return true
        end
    end
    return false
end

--The text a player is shown: the same line with every "{...}" run taken
--out, and the punctuation the removal stranded tidied up ("You gain a
--Rope, {Unlock the Old Mill}, and smile" -> "You gain a Rope, and smile").
--Display paths go through this (EncounterScript.TierDisplayText and
--EncounterScript.MarkupRules already do); the effect grammar goes on
--seeing the untouched line.
function EncounterScript.VisibleText(text)
    text = text or ""
    local ranges = HiddenRanges(text)
    if #ranges == 0 then
        return text
    end
    local out = {}
    local copied = 1
    for _, r in ipairs(ranges) do
        out[#out + 1] = string.sub(text, copied, r.open - 1)
        copied = r.close + 1
    end
    out[#out + 1] = string.sub(text, copied)
    local result = table.concat(out)
    result = string.gsub(result, "%s+", " ")
    result = string.gsub(result, "%s+([%.,;!%?])", "%1")
    --the removal can leave two separators back to back; collapse runs of
    --them down to the first one.
    while true do
        local collapsed, n = string.gsub(result, "([%.,;!%?])%s*[%.,;!%?]", "%1")
        result = collapsed
        if n == 0 then
            break
        end
    end
    result = string.gsub(result, "^%s*[%.,;!%?]+%s*", "")
    return trim(result)
end

--Split one tier line into clauses on . , ; ! ? -- each clause trimmed,
--empties dropped, and each kept with its POSITION: { text, from, to },
--1-based inclusive byte offsets of the trimmed clause in the original
--line. The offsets are what lets a display highlight the recognized words
--in place (EncounterScript.MarkupRules).
--
--! and ? are separators because flavour prose in front of a mechanical
--clause is the norm ("You make off with some potions! Each party member
--gains one Healing Potion"); without them the whole line is one
--unrecognized clause and the mechanical half never lands.
--A span the author braced comes back with hidden = true.
--
--Each span also keeps `sep`, the punctuation character that ended it ("" at
--the end of the line). The split is a parsing device, not how the line
--should READ, so anything that puts clauses back in front of a player
--(EncounterMontage.ApplyEffects) uses `sep` to rebuild the sentence the
--author wrote.
local function SplitClauseSpans(text)
    text = text or ""
    local spans = {}
    local hidden = HiddenRanges(text)
    local n = #text
    local pos = 1
    while pos <= n + 1 do
        local cut = string.find(text, "[%.,;!%?]", pos)
        local last = (cut or n + 1) - 1
        if last >= pos then
            local piece = string.sub(text, pos, last)
            --trim by measuring what comes off each end, so the offsets
            --still point at the clause inside the untouched line.
            local from = pos + #string.match(piece, "^%s*")
            local to = last - #string.match(piece, "%s*$")
            --a braced clause is still parsed and applied; it is only
            --withheld from the display. The braces themselves are trimmed
            --off the ends so the grammar sees the clause as written.
            local isHidden = to >= from and (InHiddenRange(hidden, from) or InHiddenRange(hidden, to))
            while to >= from and string.match(string.sub(text, from, from), "^[{}%s]") ~= nil do
                from = from + 1
            end
            while to >= from and string.match(string.sub(text, to, to), "^[{}%s]") ~= nil do
                to = to - 1
            end
            if to >= from then
                local clause = string.gsub(string.sub(text, from, to), "[{}]", "")
                local sep = ""
                if cut ~= nil then
                    sep = string.sub(text, cut, cut)
                end
                spans[#spans + 1] = { text = trim(clause), from = from, to = to, hidden = isHidden, sep = sep }
            end
        end
        if cut == nil then
            break
        end
        pos = cut + 1
    end
    return spans
end

--Just the clause text, in order.
local function SplitClauses(text)
    local result = {}
    for _, span in ipairs(SplitClauseSpans(text)) do
        result[#result + 1] = span.text
    end
    return result
end

--Match "you <verb> <rest>" or "each party member[s] <verb>[s] <rest>" and
--return the single capture in <rest> plus the target it landed on. <verb> is
--a plain word ("gain", "heal"); the party spelling adds the "s".
local function MatchSelfOrParty(lc, verb, rest)
    local capture = string.match(lc, "^you " .. verb .. " " .. rest .. "$")
    if capture ~= nil then
        return capture, "self"
    end
    capture = string.match(lc, "^each party members? " .. verb .. "s? " .. rest .. "$")
    if capture ~= nil then
        return capture, "party"
    end
    return nil
end

--Match one clause against the effect grammar. Matching is case-insensitive
--but names are taken from the original text (position captures), so an item
--or monster name keeps its spelling.
--While Parse runs: every track clause it meets, with the line it was on,
--so the names can be checked against the "Track:" declarations at the end
--(a declaration may come after a clause that uses it). nil outside Parse.
local g_trackEffects = nil
local g_parseLine = 0
--While Parse is inside a "# Narrative" beat: "go to <section>" is a routing
--clause there. Everywhere else it stays prose, as it always was.
local g_gauntletClauses = false

local function ParseClause(clause)
    local lc = lower(clause)

    --"Go to The Rapids" / "go to End": in a Gauntlet, where the party goes
    --next (resolved to a section id after the parse: effect.targetId).
    if g_gauntletClauses then
        local target = string.match(clause, "^[Gg][Oo]%s+[Tt][Oo]%s+(.-)%s*$")
        if target ~= nil and target ~= "" then
            return { kind = "goto", name = target, key = EncounterScript.MatchKey(target), text = clause }
        end
    end

    --"Edge on Capture Them": a standing edge or bane on another test of
    --this montage, for whoever takes it. Matched FIRST because the generic
    --"you gain <qty> <item>" rule below would otherwise read "you gain an
    --edge on Capture Them" as one item called "edge on Capture Them".
    local modEffect, modName, modReason, modDetail = EncounterScript.ParseTestModClause(clause)
    if modEffect ~= nil then
        return { kind = "testmod", effect = modEffect, name = modName, reason = modReason,
            detail = modDetail, key = EncounterScript.MatchKey(modName), text = clause }
    end

    --"roll twice on Tinkerer's Wares": roll the entry's own dice table that
    --many times and apply each row landed on. Before the item rule, which
    --would read "you roll ..." as nothing but has no business near a table.
    local rollQty, rollName = EncounterScript.ParseRollTableClause(clause)
    if rollQty ~= nil then
        return { kind = "rolltable", qty = rollQty, name = rollName,
            key = EncounterScript.MatchKey(rollName), text = clause }
    end

    --"your rolled damage is increased by 1" / "+1 rolled damage": a bonus to
    --the damage of every power roll the hero makes until the next respite.
    local damageQty, damageTarget = EncounterScript.ParseDamageBoonClause(lower(clause))
    if damageQty ~= nil then
        return { kind = "damageboon", target = damageTarget, qty = damageQty, text = clause }
    end

    --"your maximum stamina is reduced by 5": a curse on the hero's Stamina
    --maximum until the next respite.
    local staminaQty, staminaTarget = EncounterScript.ParseMaxStaminaClause(lower(clause))
    if staminaQty ~= nil then
        return { kind = "maxstamina", target = staminaTarget, qty = staminaQty, text = clause }
    end

    --"you gain poison immunity 2": damage immunity until the next respite.
    --Before the item rule, which would read "you gain 2 poison immunity" as
    --two items called "poison immunity".
    local immunityQty, immunityType, immunityTarget = EncounterScript.ParseDamageImmunityClause(lower(clause))
    if immunityQty ~= nil then
        return { kind = "immunityboon", target = immunityTarget, qty = immunityQty, damageType = immunityType, text = clause }
    end

    --"the undead gain damage immunity 2" / "the undead have holy weakness 3":
    --a resistance on every monster with the keyword for the next combat.
    local foeKind, foeKeyword, foeDamageType, foeQty = EncounterScript.ParseFoeResistanceClause(lower(clause))
    if foeKind ~= nil then
        return { kind = cond(foeKind == "weakness", "foeweakness", "foeimmunity"), keyword = foeKeyword, damageType = foeDamageType, qty = foeQty, text = clause }
    end

    --"you lose a consumable": one consumable item, picked at random from the
    --hero's inventory. A hero with none loses a Recovery instead, quietly.
    local consumableQty, consumableTarget = EncounterScript.ParseLoseConsumableClause(lower(clause))
    if consumableQty ~= nil then
        return { kind = "loseconsumable", target = consumableTarget, qty = consumableQty, text = clause }
    end

    --"the Start2 zone becomes a starting area": the heroes may also start
    --the encounter in that zone type.
    --"the heroes start only in the Ridge zone": that zone REPLACES the
    --Start zone for this fight (an alternative fight somewhere else).
    local onlyZone = EncounterScript.ParseStartZoneOnlyClause(lower(clause))
    if onlyZone ~= nil then
        return { kind = "startzone", zone = onlyZone, only = true, text = clause }
    end
    local startZone = EncounterScript.ParseStartZoneClause(lower(clause))
    if startZone ~= nil then
        return { kind = "startzone", zone = startZone, text = clause }
    end

    --"reveal the Treasure Chest object": a map object the author left
    --inactive (hidden) appears for the encounter.
    local objectName = EncounterScript.ParseRevealObjectClause(clause)
    if objectName ~= nil then
        return { kind = "revealobject", object = objectName, text = clause }
    end

    --- boons --------------------------------------------------------------
    --These are matched BEFORE the generic "you gain <qty> <item>" rule
    --below, which would otherwise swallow "you gain 5 temporary stamina" as
    --an item named "temporary stamina".

    --Surges only exist inside a fight, so "at the start of the next combat"
    --is flavor on a clause that is deferred to the encounter anyway. The
    --clause splitter cuts it off at a comma (recognized as narrative below);
    --without the comma it is stripped here.
    local boon = string.gsub(lc, "^at the start of the next %a+,?%s*", "")

    --"you gain <n> temporary stamina" / "each party member gains <n> ..."
    local word, target = MatchSelfOrParty(lc, "gain", "(%S+) temporary stamina")
    if word ~= nil and EncounterScript.ParseQuantity(word) ~= nil then
        return { kind = "temphp", target = target, qty = EncounterScript.ParseQuantity(word), text = clause }
    end

    --"you heal <n> stamina" ("regain"/"recover" are spelled the same way)
    for _, verb in ipairs({ "heal", "regain", "recover" }) do
        word, target = MatchSelfOrParty(lc, verb, "(%S+) stamina")
        if word ~= nil and EncounterScript.ParseQuantity(word) ~= nil then
            return { kind = "heal", target = target, qty = EncounterScript.ParseQuantity(word), text = clause }
        end
    end

    --"you gain <n> surge[s]" / "each party member gains <n> surge[s]"
    word, target = MatchSelfOrParty(boon, "gain", "(%S+) surges?")
    if word ~= nil and EncounterScript.ParseQuantity(word) ~= nil then
        return { kind = "surges", target = target, qty = EncounterScript.ParseQuantity(word), text = clause }
    end

    --"your recovery value is increased by <n>" / "+<n> recovery value"
    local n = string.match(lc, "^your recovery value is increased by (%S+)$")
        or string.match(lc, "^%+?%s*(%S+) recovery value$")
        or string.match(lc, "^you gain (%S+) recovery value$")
    if n ~= nil and EncounterScript.ParseQuantity(n) ~= nil then
        return { kind = "recovery", target = "self", qty = EncounterScript.ParseQuantity(n), text = clause }
    end
    n = string.match(lc, "^each party members?'?s? recovery value is increased by (%S+)$")
    if n ~= nil and EncounterScript.ParseQuantity(n) ~= nil then
        return { kind = "recovery", target = "party", qty = EncounterScript.ParseQuantity(n), text = clause }
    end

    --"you lose a recovery" / "each party member loses two recoveries": the
    --recovery is gone off the hero's pool, with no Stamina back for it (a
    --montage cost, not Draw Steel's recovery SPEND).
    for _, noun in ipairs({ "recovery", "recoveries" }) do
        word, target = MatchSelfOrParty(lc, "lose", "(%S+) " .. noun)
        if word ~= nil and EncounterScript.ParseQuantity(word) ~= nil then
            return { kind = "loserecovery", target = target, qty = EncounterScript.ParseQuantity(word), text = clause }
        end
        --"each party member loses 1d3 recoveries": dice, rolled for each
        --hero separately when it applies. qty is the most it can take.
        local dice = word ~= nil and string.match(word, "^(%d*d%d+)$") or nil
        if dice ~= nil then
            local count, sides = string.match(dice, "^(%d*)d(%d+)$")
            return { kind = "loserecovery", target = target, dice = dice,
                qty = math.max(1, tonumber(count) or 1) * math.max(1, tonumber(sides) or 1), text = clause }
        end
    end

    --"+<n> hero token[s]" / "you gain <n> hero token[s]". Hero tokens are one
    --pool the whole party draws on, so there is no self/party distinction.
    --"an additional" / "an extra" hero token reads as one (the automatic
    --critical tier says it that way).
    local tokenText = string.gsub(lc, " additional hero token", " hero token")
    tokenText = string.gsub(tokenText, " extra hero token", " hero token")
    n = string.match(tokenText, "^%+?%s*(%S+) hero tokens?$")
        or string.match(tokenText, "^you gain (%S+) hero tokens?$")
        or string.match(tokenText, "^gain %+?(%S+) hero tokens?$")
        or string.match(tokenText, "^the party gains (%S+) hero tokens?$")
        or string.match(tokenText, "^each party members? gains? (%S+) hero tokens?$")
    if n ~= nil and EncounterScript.ParseQuantity(n) ~= nil then
        return { kind = "herotoken", qty = EncounterScript.ParseQuantity(n), text = clause }
    end

    --"+1 Intelligence" / "you gain 2 intelligence": the party's shared
    --Intelligence pool -- what they understand about the ground and the
    --enemy, spent on the Tactical Preparation screen when combat comes.
    --One pool for the whole party, like hero tokens, so there is no
    --self/party distinction. Only a script that unlocks the feature
    --("Unlock: Intelligence" in a narrative beat) has a pool to fill.
    n = string.match(lc, "^%+?%s*(%S+) intelligence$")
        or string.match(lc, "^you gain (%S+) intelligence$")
        or string.match(lc, "^gain %+?(%S+) intelligence$")
        or string.match(lc, "^the party gains (%S+) intelligence$")
        or string.match(lc, "^each party members? gains? (%S+) intelligence$")
    if n ~= nil and EncounterScript.ParseQuantity(n) ~= nil then
        return { kind = "intelligence", qty = EncounterScript.ParseQuantity(n), text = clause }
    end

    --"you gain <qty> <item>"
    local qty, pos = string.match(lc, "^you gain (%S+) ()%S")
    if qty ~= nil and EncounterScript.ParseQuantity(qty) ~= nil then
        return { kind = "item", target = "self", qty = EncounterScript.ParseQuantity(qty),
                 name = trim(string.sub(clause, pos)), text = clause }
    end

    --"each party member[s] gain[s] <qty> <item>"
    qty, pos = string.match(lc, "^each party members? gains? (%S+) ()%S")
    if qty ~= nil and EncounterScript.ParseQuantity(qty) ~= nil then
        return { kind = "item", target = "party", qty = EncounterScript.ParseQuantity(qty),
                 name = trim(string.sub(clause, pos)), text = clause }
    end

    --"you lose <n> stamina" / "each party member[s] lose[s] <n> stamina".
    --Dice ("you lose 1d6 stamina") are rolled when it applies: one roll
    --for the whole party when every hero loses it. qty is then the most
    --it can take.
    local n = string.match(lc, "^you lose (%S+) stamina$")
    local staminaTarget = "self"
    if n == nil then
        n = string.match(lc, "^each party members? loses? (%S+) stamina$")
        staminaTarget = "party"
    end
    if n ~= nil and EncounterScript.ParseQuantity(n) ~= nil then
        return { kind = "stamina", target = staminaTarget, qty = EncounterScript.ParseQuantity(n), text = clause }
    end
    local staminaDice = n ~= nil and string.match(n, "^(%d*d%d+)$") or nil
    if staminaDice ~= nil then
        local count, sides = string.match(staminaDice, "^(%d*)d(%d+)$")
        return { kind = "stamina", target = staminaTarget, dice = staminaDice,
            qty = math.max(1, tonumber(count) or 1) * math.max(1, tonumber(sides) or 1), text = clause }
    end

    --"+<n> malice" / "<n> malice" / "gain <n> malice"
    n = string.match(lc, "^%+?%s*(%S+) malice$") or string.match(lc, "^gain %+?(%S+) malice$")
    if n ~= nil and EncounterScript.ParseQuantity(n) ~= nil then
        return { kind = "malice", qty = EncounterScript.ParseQuantity(n), text = clause }
    end

    --"a <monster> joins you" / "an <monster> joins you" / "<monster> joins you"
    pos = string.match(lc, "^an? ()%S.- joins you$") or string.match(lc, "^()%S.- joins you$")
    if pos ~= nil then
        local name = string.sub(clause, pos)
        name = trim(string.sub(name, 1, #name - #" joins you"))
        if name ~= "" then
            return { kind = "ally", name = name, text = clause }
        end
    end

    --"the threat is vanquished" / "threat vanquished" / "you vanquish the threat"
    if string.match(lc, "^the threat is vanquished$") or string.match(lc, "^threat vanquished$")
        or string.match(lc, "^you vanquish the threat$") or string.match(lc, "^each party member vanquishes the threat$") then
        return { kind = "vanquish", text = clause }
    end

    --"you know the stamina of goblins": monster intelligence, party-wide and
    --for the whole campaign (it lands in the shared monsterKnowledge document).
    local keyword = EncounterScript.ParseKnowStaminaClause(lc)
    if keyword ~= nil then
        return { kind = "knowstamina", keyword = keyword, text = clause }
    end

    --"reveal traps during the next combat": the Trap zones become visible
    --to the players (and their zone overlay is switched on) for the fight.
    local zone = EncounterScript.ParseRevealZonesClause(lc)
    if zone ~= nil then
        return { kind = "revealzones", zone = zone, text = clause }
    end

    --"the encounter begins with a fair roll": take back an unfavourable
    --initiative decision. Matched BEFORE the two clauses below, whose
    --"^you .*surprised$" rules would read "you are no longer surprised" as
    --its own opposite.
    if EncounterScript.ParseFairInitiativeClause(lc) then
        return { kind = "fairinitiative", text = clause }
    end

    --"you cannot be surprised": party-wide immunity for the next encounter.
    --Checked BEFORE the initiative clauses, whose "^you .*surprised$" rule
    --would otherwise read this as its own opposite (the heroes begin the
    --encounter surprised).
    if EncounterScript.ParseSurpriseImmunityClause(lc) then
        return { kind = "nosurprise", text = clause }
    end

    --"PC is surprised": only the hero who rolled is Surprised. Checked before
    --the initiative clauses, whose "you .*surprised" rule surprises the party.
    if EncounterScript.ParseHeroSurprisedClause(lc) then
        return { kind = "herosurprised", text = clause }
    end

    --"one of the fleeing monsters is destroyed": one fewer of the monsters
    --that retreated in an earlier part joins this part's fight.
    if EncounterScript.ParseRetreatKillClause(lc) then
        return { kind = "retreatkill", text = clause }
    end

    --Initiative outcomes for the NEXT encounter. The last one applied
    --during the montage wins (a later tier or consequence overrides an
    --earlier one). "surprised"/"surprise" also lose/win initiative and put
    --the surprised condition on every creature of the losing side.
    local outcome = EncounterScript.ParseInitiativeClause(lc)
    if outcome ~= nil then
        return { kind = "initiative", outcome = outcome, text = clause }
    end

    --"Unlock Interrogate the Goblin": a "(Locked)" entry of this montage
    --joins the board (immediately, or when its round comes round).
    --"You uncover the ledger": what the party found out before a negotiation.
    --A trait written "Start: Unlocked by the ledger" starts learned.
    local uncovered = string.match(clause, "^[Yy]ou uncover%s+(.+)$")
    if uncovered ~= nil then
        uncovered = trim(uncovered)
        return { kind = "uncover", name = uncovered, key = EncounterScript.MatchKey(uncovered), text = clause }
    end
    local unlockName = EncounterScript.ParseUnlockClause(clause)
    if unlockName ~= nil then
        return { kind = "unlock", name = unlockName, key = EncounterScript.MatchKey(unlockName), text = clause }
    end

    --"you fail (at) the test" and friends: narrative, recognized. A bare
    --"at the start of the next combat" is the lead-in of a boon clause the
    --splitter cut at its comma -- recognized so it warns about nothing.
    if string.match(lc, "^you fail") or string.match(lc, "^you succeed") or string.match(lc, "^nothing happens")
        or string.match(lc, "^at the start of the next %a+$") then
        return { kind = "narrative", text = clause }
    end

    --"Rite's Progress +1" / "Rite's Progress rises by 2" / "lower Rite's
    --Progress by 1": a change to a story track of a series. Last, so no
    --other clause is read as one. Parse checks the name against the
    --script's "Track:" declarations once the whole script is read.
    local trackName, delta = EncounterScript.ParseTrackClause(clause)
    if trackName ~= nil then
        local effect = { kind = "track", name = trackName, key = EncounterScript.MatchKey(trackName), delta = delta, text = clause }
        if g_trackEffects ~= nil then
            g_trackEffects[#g_trackEffects + 1] = { effect = effect, line = g_parseLine }
        end
        return effect
    end

    return { kind = "narrative", text = clause, unrecognized = true }
end

--The key a heading name is matched by, so an author does not have to copy
--it letter for letter: lower-cased, whitespace collapsed, a leading
--"the " and trailing punctuation dropped. Both sides of a clause that
--names something -- "Unlock <entry>", "Edge on <option>" -- go through it.
function EncounterScript.MatchKey(name)
    local key = lower(trim(name or ""))
    key = string.gsub(key, "%s+", " ")
    key = string.gsub(key, "^the ", "")
    key = string.gsub(key, "[%.,;:!%?]+$", "")
    return trim(key)
end

--"Unlock Interrogate the Goblin" and its spellings. Returns the entry
--name as written (so a warning or an applied line can quote the author),
--or nil. The name is matched against the montage's "(Locked)" entries by
--EncounterScript.MatchKey, at parse time (a warning) and at run time.
--  "unlock interrogate the goblin" / "unlocks ..."
--  "you unlock ..." / "the party unlocks ..." / "each party member unlocks ..."
function EncounterScript.ParseUnlockClause(clause)
    local lc = lower(clause or "")
    for _, pattern in ipairs({
        "^unlocks?%s+",
        "^you unlocks?%s+",
        "^the party unlocks?%s+",
        "^each party members? unlocks?%s+",
    }) do
        local _, stop = string.find(lc, pattern)
        if stop ~= nil then
            local name = trim(string.sub(clause, stop + 1))
            if name ~= "" then
                return name
            end
        end
    end
    return nil
end

--"Edge on Capture Them" and its spellings: a standing edge or bane on
--another test of this montage, for WHOEVER takes it -- unlike a "|Edge:"
--rider, which is weighed against the acting hero's own facts. Returns the
--rider effect key ("edge" / "doubleedge" / "bane" / "doublebane") and the
--option name as written, or nil.
--  "edge on capture them" / "double bane on capture them"
--  "an edge on capture them" / "a bane on ..."
--  "you gain an edge on ..." / "the party has an edge on ..."
--  "each party member gains an edge on ..." / "everyone gains ..."
--An optional author reason follows a colon, and is what the option card
--shows instead of where the grant was earned ("Bane: the body is charred"):
--  "the party has a bane on investigate the corpse: the body is charred"
--It is returned third (nil when there is none). The reason ends where the
--clause does, so it cannot hold . , ; ! or ? (they split clauses).
--A reason ending in brackets keeps the card short and puts the rest in a
--tooltip: "...: Distracted (you were distracted by the skeletons)" shows
--"Bane: Distracted". The bracketed part is returned fourth.
function EncounterScript.ParseTestModClause(clause)
    local lc = lower(clause or "")
    local offset = 0
    --strip an optional lead-in, then an optional article, keeping track of
    --how far in we are so the name keeps its original spelling.
    for _, lead in ipairs({
        "^you gain%s+", "^you have%s+", "^you get%s+", "^you now have%s+",
        "^the party gains%s+", "^the party has%s+", "^the party gets%s+",
        "^each party members? gains?%s+", "^each party members? has%s+",
        "^each party members? have%s+",
        "^everyone gains%s+", "^everyone has%s+",
        "^all players gain%s+", "^every hero gains%s+",
    }) do
        local _, stop = string.find(lc, lead)
        if stop ~= nil then
            offset = stop
            break
        end
    end
    local rest = string.sub(lc, offset + 1)
    local _, article = string.find(rest, "^an?%s+")
    if article ~= nil then
        offset = offset + article
        rest = string.sub(lc, offset + 1)
    end
    local double, word, tail = string.match(rest, "^(double%s+)(edge)%s+on%s+(.+)$")
    if word == nil then
        double, word, tail = string.match(rest, "^(double%s+)(bane)%s+on%s+(.+)$")
    end
    if word == nil then
        word, tail = string.match(rest, "^(edge)%s+on%s+(.+)$")
    end
    if word == nil then
        word, tail = string.match(rest, "^(bane)%s+on%s+(.+)$")
    end
    if word == nil or trim(tail) == "" then
        return nil
    end
    local effect = cond(double ~= nil, "double" .. word, word)
    --the name as the author spelled it: everything after the matched head.
    local name = trim(string.sub(clause, offset + (#rest - #tail) + 1))
    --"...: the body is charred": the first colon ends the option name.
    local reason = nil
    local colon = string.find(name, ":", 1, true)
    if colon ~= nil then
        reason = trim(string.sub(name, colon + 1))
        name = trim(string.sub(name, 1, colon - 1))
        if reason == "" then
            reason = nil
        end
    end
    local detail = nil
    if reason ~= nil then
        local short, inside = string.match(reason, "^(.-)%s*%((.-)%)$")
        if short ~= nil and trim(short) ~= "" and trim(inside) ~= "" then
            reason = trim(short)
            detail = trim(inside)
        end
    end
    if name == "" then
        return nil
    end
    return effect, name, reason, detail
end

--The player-facing line for a standing edge/bane: "The party has an edge
--on Capture Them".
function EncounterScript.DescribeTestMod(effect, name)
    if effect == "doubleedge" then
        return T("script.test_mod.double_edge", { test = name })
    elseif effect == "bane" then
        return T("script.test_mod.bane", { test = name })
    elseif effect == "doublebane" then
        return T("script.test_mod.double_bane", { test = name })
    end
    return T("script.test_mod.edge", { test = name })
end

--The player-facing line for an unlock: "Interrogate the Goblin is now
--available". Only ever seen when the author left the clause unbraced.
function EncounterScript.DescribeUnlock(name)
    return T("script.unlock", { entry = name })
end

--"You know the Stamina of Goblins" and its spellings. Returns the monster
--keyword, lower-cased and singular ("goblins" -> "goblin"), or nil. The
--keyword is matched at run time against each monster's stat-block keywords
--(MonsterKnowledge), so "Goblin" covers everything the rules tag Goblin:
--goblins, bugbears, hobgoblins, worgs and so on.
--  "you know the stamina of goblins" / "you learn the stamina of goblins"
--  "the party knows the stamina of goblins"
--  "each party member knows the stamina of goblins"
--  "you know the stamina of the goblins" / "... of every goblin" / "... of all goblins"
function EncounterScript.ParseKnowStaminaClause(lc)
    lc = trim(lc)
    local rest = string.match(lc, "^you (.+)$")
        or string.match(lc, "^the party (.+)$")
        or string.match(lc, "^each party members? (.+)$")
    if rest == nil then
        return nil
    end
    local keyword = string.match(rest, "^knows? the stamina of (.+)$")
        or string.match(rest, "^learns? the stamina of (.+)$")
    if keyword == nil then
        return nil
    end
    keyword = trim(keyword)
    keyword = string.match(keyword, "^the (.+)$") or string.match(keyword, "^every (.+)$")
        or string.match(keyword, "^all (.+)$") or string.match(keyword, "^any (.+)$") or keyword
    keyword = trim(keyword)
    if keyword == "" or string.find(keyword, " ", 1, true) ~= nil then
        --stat-block keywords are single words; a phrase is not one.
        return nil
    end
    if #keyword > 3 and string.sub(keyword, -1) == "s" and string.sub(keyword, -2) ~= "ss" then
        keyword = string.sub(keyword, 1, -2)
    end
    return keyword
end

--Lower-case a keyword name and drop a trailing plural "s" ("traps" ->
--"trap"; "boss" keeps its s). nil for an empty name or a phrase.
local function SingularKeyword(name)
    name = trim(lower(name or ""))
    if name == "" or string.find(name, " ", 1, true) ~= nil then
        return nil
    end
    if #name > 3 and string.sub(name, -1) == "s" and string.sub(name, -2) ~= "ss" then
        name = string.sub(name, 1, -2)
    end
    return name
end

--"Reveal Traps during the next combat" and its spellings. Returns the zone
--keyword name, lower-cased and singular ("traps" -> "trap"), or nil. The
--name is matched at run time against the map's environmental keywords, so
--any zone type an author paints can be revealed this way.
--  "reveal traps" / "reveal the traps" / "reveal the trap zones"
--  "reveal traps during the next combat" / "... in the next encounter" / "... during combat"
--  "the traps are revealed" / "the trap zones are revealed during the next combat"
function EncounterScript.ParseRevealZonesClause(lc)
    lc = trim(lc)
    --the timing suffix is flavour: the reveal always lands when combat comes.
    lc = string.gsub(lc, "%s+during the next %a+$", "")
    lc = string.gsub(lc, "%s+in the next %a+$", "")
    lc = string.gsub(lc, "%s+during combat$", "")
    lc = string.gsub(lc, "%s+in combat$", "")
    lc = string.gsub(lc, "%s+for the next %a+$", "")
    local rest = string.match(lc, "^reveal (.+)$")
    if rest == nil then
        rest = string.match(lc, "^(.-) are revealed$") or string.match(lc, "^(.-) is revealed$")
    end
    if rest == nil then
        return nil
    end
    rest = trim(rest)
    rest = string.match(rest, "^the (.+)$") or string.match(rest, "^all (.+)$")
        or string.match(rest, "^every (.+)$") or rest
    rest = string.gsub(rest, "%s+zones?$", "")
    return SingularKeyword(rest)
end

--Timing words an author may hang on a boon or curse; they say nothing the
--effect does not already do (it lasts until the next respite, which in
--Encounter of the Week is the end of the game).
local function StripEncounterTiming(lc)
    lc = trim(lc)
    for _, suffix in ipairs({ "%s+for the rest of the encounter$", "%s+for the rest of the adventure$",
        "%s+for this encounter$", "%s+for the encounter$", "%s+this encounter$", "%s+during the encounter$",
        "%s+until the next respite$", "%s+until your next respite$" }) do
        lc = string.gsub(lc, suffix, "")
    end
    return lc
end

--"+1" / "one" / "a" -> 1 (a leading plus is allowed).
local function SignedQuantity(word)
    if word == nil then
        return nil
    end
    return EncounterScript.ParseQuantity((string.gsub(word, "^%+", "")))
end

--"Roll twice on Tinkerer's Wares" and its spellings. Returns the number of
--rolls and the table name as written, or nil. The table is a dice table
--("|Tinkerer's Wares: 1d6" and its rows) written in the same montage entry.
--  "roll on X" / "roll once on X" / "roll twice on X" / "roll 3 times on X"
--  "you roll ..." / "the party rolls ..." ; "on the X table" works too.
function EncounterScript.ParseRollTableClause(clause)
    clause = trim(clause or "")
    local lc = lower(clause)
    local offset = nil
    for _, lead in ipairs({ "^you roll%s+", "^the party rolls%s+", "^rolls?%s+" }) do
        local _, stop = string.find(lc, lead)
        if stop ~= nil then
            offset = stop
            break
        end
    end
    if offset == nil then
        return nil
    end
    local rest = string.sub(lc, offset + 1)
    local qty, pos = nil, nil
    local word, p = string.match(rest, "^(%S+) times? on%s+()")
    if word ~= nil then
        qty, pos = EncounterScript.ParseQuantity(word), p
    else
        for spelled, n in pairs({ once = 1, twice = 2, thrice = 3 }) do
            p = string.match(rest, "^" .. spelled .. " on%s+()")
            if p ~= nil then
                qty, pos = n, p
                break
            end
        end
        if qty == nil then
            p = string.match(rest, "^on%s+()")
            if p ~= nil then
                qty, pos = 1, p
            end
        end
    end
    if qty == nil or pos == nil then
        return nil
    end
    local name = trim(string.sub(clause, offset + pos))
    name = string.gsub(name, "^[Tt]he%s+", "")
    name = string.gsub(name, "%s+[Tt]able$", "")
    name = trim(name)
    if name == "" then
        return nil
    end
    return qty, name
end

--"Your rolled damage is increased by 1" and its spellings. Returns the
--bonus and "self" / "party", or nil.
--  "your rolled damage is increased by 1" / "+1 rolled damage" / "+1 to rolled damage"
--  "you gain +1 to rolled damage" / "you gain a +1 bonus to rolled damage"
--  "each party member's rolled damage is increased by 1"
--  "each party member gains +1 to rolled damage"
function EncounterScript.ParseDamageBoonClause(lc)
    lc = StripEncounterTiming(lc)
    for _, p in ipairs({ "^your rolled damage is increased by (%S+)$", "^(%+?%S+) to rolled damage$",
        "^(%+?%S+) rolled damage$", "^you gain (%+?%S+) to rolled damage$", "^you gain an? (%+?%S+) bonus to rolled damage$",
        "^you deal (%+?%S+) extra rolled damage$" }) do
        local n = SignedQuantity(string.match(lc, p))
        if n ~= nil then
            return n, "self"
        end
    end
    for _, p in ipairs({ "^each party members?'?s? rolled damage is increased by (%S+)$",
        "^each party members? gains? (%+?%S+) to rolled damage$", "^each party members? gains? an? (%+?%S+) bonus to rolled damage$" }) do
        local n = SignedQuantity(string.match(lc, p))
        if n ~= nil then
            return n, "party"
        end
    end
    return nil
end

--Draw Steel's damage types, the only words a "<type> immunity N" boon takes.
EncounterScript.DAMAGE_TYPES = { "acid", "cold", "corruption", "fire", "holy", "lightning", "poison", "psychic", "sonic" }

--"You gain poison immunity 2" and its spellings: damage immunity N to one
--damage type until the next respite. Returns the amount, the damage type
--(lower case) and "self" / "party", or nil.
--  "you gain poison immunity 2" / "you gain 2 poison immunity"
--  "each party member gains fire immunity 1"
function EncounterScript.ParseDamageImmunityClause(lc)
    lc = StripEncounterTiming(lc)
    local function Read(rest)
        local damageType, n = string.match(rest, "^(%a+) immunity (%S+)$")
        if damageType == nil then
            n, damageType = string.match(rest, "^(%S+) (%a+) immunity$")
        end
        n = SignedQuantity(n)
        if n == nil or n <= 0 then
            return nil
        end
        for _, known in ipairs(EncounterScript.DAMAGE_TYPES) do
            if damageType == known then
                return n, damageType
            end
        end
        return nil
    end
    local rest = string.match(lc, "^you gain (.+)$")
    if rest ~= nil then
        local n, damageType = Read(rest)
        if n ~= nil then
            return n, damageType, "self"
        end
    end
    rest = string.match(lc, "^each party members? gains? (.+)$")
    if rest ~= nil then
        local n, damageType = Read(rest)
        if n ~= nil then
            return n, damageType, "party"
        end
    end
    return nil
end

--"The undead gain damage immunity 2" / "the undead have holy weakness 3":
--every monster with that keyword gets the resistance for the next combat.
--"damage" means all damage. Returns "immunity" or "weakness", the keyword
--(lower case, singular), the damage type and the amount, or nil.
--  "the undead gain holy immunity 2" / "every goblin gains damage immunity 1"
--  "the undead have fire weakness 3" / "the undead gain fire weakness 3"
function EncounterScript.ParseFoeResistanceClause(lc)
    lc = StripEncounterTiming(lc)
    --it always lasts for the next combat, so saying so is allowed.
    for _, suffix in ipairs({ "%s+during the next combat$", "%s+in the next combat$", "%s+for the next combat$",
        "%s+during the next encounter$", "%s+in the next encounter$", "%s+for the next encounter$" }) do
        lc = string.gsub(lc, suffix, "")
    end
    lc = string.gsub(lc, "^at the start of the next combat,?%s+", "")
    local who, verb, rest = string.match(lc, "^the (%a+) (%a+) (.+)$")
    if who == nil then
        who, verb, rest = string.match(lc, "^every (%a+) (%a+) (.+)$")
    end
    if who == nil or (verb ~= "gain" and verb ~= "gains" and verb ~= "have" and verb ~= "has") then
        return nil
    end
    local keyword = SingularKeyword(who)
    if keyword == nil or keyword == "party" or keyword == "threat" then
        return nil
    end
    local damageType, kind, n = string.match(rest, "^(%a+) (%a+) (%S+)$")
    if kind ~= "immunity" and kind ~= "weakness" then
        return nil
    end
    n = SignedQuantity(n)
    if n == nil or n <= 0 then
        return nil
    end
    if damageType == "damage" then
        return kind, keyword, damageType, n
    end
    for _, known in ipairs(EncounterScript.DAMAGE_TYPES) do
        if damageType == known then
            return kind, keyword, damageType, n
        end
    end
    return nil
end

--"Your maximum Stamina is reduced by 5" and its spellings. Returns the
--reduction (positive) and "self" / "party", or nil.
--  "your maximum stamina is reduced by 5" / "your stamina maximum is reduced by 5"
--  "you lose 5 maximum stamina" / "each party member's maximum stamina is reduced by 5"
function EncounterScript.ParseMaxStaminaClause(lc)
    lc = StripEncounterTiming(lc)
    lc = string.gsub(lc, "stamina maximum", "maximum stamina")
    lc = string.gsub(lc, "max stamina", "maximum stamina")
    local n = SignedQuantity(string.match(lc, "^your maximum stamina is reduced by (%S+)$")
        or string.match(lc, "^you lose (%S+) maximum stamina$"))
    if n ~= nil then
        return n, "self"
    end
    n = SignedQuantity(string.match(lc, "^each party members?'?s? maximum stamina is reduced by (%S+)$")
        or string.match(lc, "^each party members? loses? (%S+) maximum stamina$"))
    if n ~= nil then
        return n, "party"
    end
    return nil
end

--"You lose a consumable" and its spellings. Returns the count and "self" /
--"party", or nil.
--  "you lose a consumable" / "you lose a consumable item" / "you lose 2 consumables"
--  "each party member loses a consumable"
function EncounterScript.ParseLoseConsumableClause(lc)
    lc = trim(lc)
    lc = string.gsub(lc, "consumable items?$", "consumable")
    lc = string.gsub(lc, "consumables$", "consumable")
    local n = EncounterScript.ParseQuantity(string.match(lc, "^you lose (%S+) consumable$"))
    if n ~= nil then
        return n, "self"
    end
    n = EncounterScript.ParseQuantity(string.match(lc, "^each party members? loses? (%S+) consumable$"))
    if n ~= nil then
        return n, "party"
    end
    return nil
end

--"start zone" / "start area" / "starting zone" at the end of a lowered
--clause all mean a starting area, so the start-zone patterns only need one.
local function NormalizeStartArea(lc)
    lc = trim(lc)
    lc = string.gsub(lc, "start zone$", "starting area")
    lc = string.gsub(lc, "start area$", "starting area")
    return (string.gsub(lc, "starting zone$", "starting area"))
end

--"The heroes start only in the Ridge zone" / "the Ridge zone is the only
--starting area" (lowered). Returns the zone keyword name, or nil.
function EncounterScript.ParseStartZoneOnlyClause(lc)
    lc = NormalizeStartArea(lc)
    for _, pattern in ipairs({
        "^the heroes start only in the (%S+) zones?$",
        "^the party starts only in the (%S+) zones?$",
        "^the (%S+) zones? is the only starting area$",
    }) do
        local zone = string.match(lc, pattern)
        if zone ~= nil then
            return SingularKeyword(zone)
        end
    end
    return nil
end

--"The Start2 zone becomes a starting area" and its spellings. Returns the
--zone keyword name, lower-cased, or nil. The heroes may then start the
--encounter anywhere in that zone type as well as in the Start zone.
--  "the start2 zone becomes a starting area" / "... an additional starting area"
--  "the start2 zone is added to the starting area"
--  "you may also start in the start2 zone" / "unlock the start2 starting area"
function EncounterScript.ParseStartZoneClause(lc)
    lc = NormalizeStartArea(lc)
    for _, p in ipairs({
        "^the (%S+) zones? becomes? an? starting area$",
        "^the (%S+) zones? becomes? an? additional starting area$",
        "^the (%S+) zones? %a+ added to the starting area$",
        "^you may also start in the (%S+) zones?$",
        "^you can also start in the (%S+) zones?$",
        "^the party may also start in the (%S+) zones?$",
        "^unlocks? the (%S+) starting area$",
        "^you unlock the (%S+) starting area$",
        "^the (%S+) starting area is unlocked$",
    }) do
        local zone = string.match(lc, p)
        if zone ~= nil then
            return SingularKeyword(zone)
        end
    end
    return nil
end

--"Reveal the Treasure Chest object" and its spellings. Returns the object
--name as written, or nil. The word "object" is required: without it the
--clause is a zone reveal ("reveal the traps").
--  "reveal the treasure chest object" / "the treasure chest object is revealed"
--  "you discover the treasure chest object" / "you find the treasure chest object"
function EncounterScript.ParseRevealObjectClause(clause)
    clause = trim(clause or "")
    local lc = lower(clause)
    --the timing suffix is flavour, as for a zone reveal.
    for _, suffix in ipairs({ "%s+during the next %a+$", "%s+in the next %a+$", "%s+during combat$", "%s+on the map$" }) do
        local cut = string.find(lc, suffix)
        if cut ~= nil then
            lc = string.sub(lc, 1, cut - 1)
            clause = string.sub(clause, 1, cut - 1)
        end
    end
    for _, p in ipairs({
        "^reveal the ()(.-) objects?$",
        "^reveal ()(.-) objects?$",
        "^the ()(.-) objects? is revealed$",
        "^the ()(.-) objects? are revealed$",
        "^you discover the ()(.-) objects?$",
        "^you find the ()(.-) objects?$",
        "^the party discovers the ()(.-) objects?$",
    }) do
        local pos, name = string.match(lc, p)
        if pos ~= nil and trim(name) ~= "" then
            return trim(string.sub(clause, pos, pos + #name - 1))
        end
    end
    return nil
end

--The player-facing lines for the newer boons and curses.
function EncounterScript.DescribeStartZone(zone)
    return T("script.start_zone", { zone = tostring(zone) })
end

function EncounterScript.DescribeRevealObject(object)
    return T("script.reveal_object", { object = tostring(object) })
end

--The player-facing line for a zone reveal: "The Traps will be revealed
--during the next combat".
function EncounterScript.DescribeRevealZones(zone)
    zone = tostring(zone or "")
    local shown = string.upper(string.sub(zone, 1, 1)) .. string.sub(zone, 2) .. "s"
    return T("script.reveal_zones", { zones = shown })
end

--Who a Monster AI line applies to, when it names no one in particular.
local g_aiBehaviorEveryone = {
    ["every monster"] = true, ["all monsters"] = true, ["monsters"] = true,
    ["every enemy"] = true, ["all enemies"] = true, ["enemies"] = true,
    ["every creature"] = true, ["all creatures"] = true,
    ["everyone"] = true, ["all"] = true, ["all of them"] = true,
}

--A "Monster AI:" line under "# Encounter" switches one of the Monster AI's
--behavior modules (MonsterAI:RegisterBehavior: "Bully", "Avoid Opportunity
--Attacks") on or off for this fight, for every monster or the ones named:
--  "Bully on"                                       (every monster)
--  "Avoid Opportunity Attacks off for Goblin Sniper"
--  "turn on Bully for Goblin Sniper and Goblin Spinecleaver"
--A name matches a token's name, a token named "<name> <anything>", or a
--monster's bestiary type, as for bystanders. Later lines win over earlier ones.
--Returns { kind = "aibehavior", behavior = "Bully", enabled = true,
--names = { "Goblin Sniper" } } (names nil = every monster) or nil.
function EncounterScript.ParseAIBehaviorInstruction(text)
    local body = trim(text or "")
    body = trim((string.gsub(body, "%.$", "")))
    local state = nil
    for _, verb in ipairs({ "turn", "switch" }) do
        for _, s in ipairs({ "on", "off" }) do
            local prefix = verb .. " " .. s .. " "
            if state == nil and string.sub(lower(body), 1, #prefix) == prefix then
                state = s
                body = trim(string.sub(body, #prefix + 1))
            end
        end
    end
    local whoText = nil
    local forPos = string.find(lower(body), " for ", 1, true)
    if forPos ~= nil then
        whoText = trim(string.sub(body, forPos + 5))
        body = trim(string.sub(body, 1, forPos - 1))
    end
    if state == nil then
        for _, s in ipairs({ "on", "off" }) do
            local suffix = " " .. s
            if state == nil and #body > #suffix and string.sub(lower(body), -#suffix) == suffix then
                state = s
                body = trim(string.sub(body, 1, #body - #suffix))
            end
        end
    end
    if state == nil or body == "" then
        return nil
    end
    local names = nil
    if whoText ~= nil then
        local lw = lower(whoText)
        lw = string.gsub(lw, "^the%s+", "")
        if not g_aiBehaviorEveryone[lw] then
            names = {}
            local work = string.gsub(whoText, "%s+[aA][nN][dD]%s+", ",")
            for part in string.gmatch(work, "[^,]+") do
                local name = trim(part)
                name = string.gsub(name, "^[Tt]he%s+", "")
                if name ~= "" then
                    names[#names + 1] = name
                end
            end
            if #names == 0 then
                return nil
            end
        end
    end
    return { kind = "aibehavior", behavior = body, enabled = state == "on", names = names }
end

--Is this label one that starts a Monster AI line ("Monster AI: Bully on")?
function EncounterScript.IsAIBehaviorLabel(label)
    local l = lower(trim(label or ""))
    return l == "monster ai" or l == "ai"
end

--One line describing a parsed Monster AI line, for the validator and dumps.
function EncounterScript.DescribeAIBehavior(ins)
    local who = "every monster"
    if ins.names ~= nil then
        who = table.concat(ins.names, ", ")
    end
    return string.format("%s %s for %s", tostring(ins.behavior), cond(ins.enabled, "on", "off"), who)
end

--A setup instruction under "# Encounter" (the paragraph after its label):
--  "Place 4 Snare Trap objects in Trap zones and delete other Trap zones"
--  "Place one Pit object in the Pit zones"
--  "Place 4 Snare Trap objects in Trap zones and remove the remaining Trap zones"
--Returns { kind = "placeobjects", qty, object, zone, deleteOthers } or nil.
--
--Also the bystander line, for tokens already standing on the map (hostages,
--townsfolk) that must not join the fight:
--  "Civilian tokens stay out of initiative" / "Civilian tokens take no turns"
--  "Civilian 1 and Civilian 2 are bystanders"
--Returns { kind = "bystanders", names = { "Civilian", ... } }. A name
--matches a token's name, a token named "<name> <anything>" ("Civilian 2"),
--or a monster's bestiary type.
function EncounterScript.ParseSetupInstruction(text)
    local original = trim(text or "")
    local lc = lower(original)
    lc = string.gsub(lc, "%.$", "")
    for _, p in ipairs({
        "^(.-) tokens? stays? out of initiative$",
        "^(.-) tokens? stays? out of the initiative$",
        "^(.-) tokens? stays? out of combat$",
        "^(.-) tokens? stays? out of the fight$",
        "^(.-) tokens? takes? no turns$",
        "^(.-) tokens? never fights?$",
        "^(.-) are bystanders$",
        "^(.-) is a bystander$",
    }) do
        local who = string.match(lc, p)
        if who ~= nil and trim(who) ~= "" then
            local shown = string.sub(original, 1, #who)
            if lower(shown) ~= who then
                shown = who
            end
            local names = {}
            local work = string.gsub(shown, "%s+[aA][nN][dD]%s+", ",")
            for part in string.gmatch(work, "[^,]+") do
                local name = trim(part)
                name = string.gsub(name, "^[Tt]he%s+", "")
                if name ~= "" then
                    names[#names + 1] = name
                end
            end
            if #names > 0 then
                return { kind = "bystanders", names = names }
            end
        end
    end
    local qtyWord, rest = string.match(lc, "^place (%S+) (.+)$")
    if qtyWord == nil then
        return nil
    end
    local qty = EncounterScript.ParseQuantity(qtyWord)
    if qty == nil then
        return nil
    end
    local object, zoneText = string.match(rest, "^(.-) objects? in (.+)$")
    if object == nil then
        return nil
    end
    object = trim(object)
    local zone, tail = string.match(zoneText, "^(.-) zones?(.*)$")
    if zone == nil then
        return nil
    end
    zone = string.match(zone, "^the (.+)$") or zone
    zone = SingularKeyword(zone)
    if object == "" or zone == nil then
        return nil
    end
    tail = trim(tail or "")
    local deleteOthers = false
    if tail ~= "" then
        local verb, others = string.match(tail, "^and (%a+) (.+)$")
        if verb ~= "delete" and verb ~= "remove" then
            return nil
        end
        others = string.match(others, "^the (.+)$") or others
        others = string.match(others, "^other (.+)$") or string.match(others, "^remaining (.+)$")
            or string.match(others, "^unused (.+)$") or string.match(others, "^extra (.+)$")
        if others == nil then
            return nil
        end
        others = string.gsub(others, "%s+zones?$", "")
        if SingularKeyword(others) ~= zone then
            return nil
        end
        deleteOthers = true
    end
    --the object name keeps the author's capitalisation: it is what the
    --lookup reports when nothing matches.
    local objectStart = #("place " .. qtyWord .. " ") + 1
    local objectShown = trim(string.sub(original, objectStart, objectStart + #object - 1))
    if lower(objectShown) ~= object then
        objectShown = object
    end
    return { kind = "placeobjects", qty = qty, object = objectShown, zone = zone, deleteOthers = deleteOthers }
end

--- the encounter: victory lines and reinforcements -------------------------

--A plural creature word to the singular a monster keyword uses:
--"dwarves" -> "dwarf", "enemies" -> "enemy", "goblins" -> "goblin".
local function SingularCreature(word)
    word = trim(lower(word or ""))
    if string.match(word, "ves$") and #word > 4 then
        return string.sub(word, 1, -4) .. "f"
    end
    if string.match(word, "ies$") and #word > 4 then
        return string.sub(word, 1, -4) .. "y"
    end
    if string.match(word, "[sxz]es$") or string.match(word, "[cs]hes$") then
        return string.sub(word, 1, -3)
    end
    if #word > 3 and string.sub(word, -1) == "s" and string.sub(word, -2) ~= "ss" then
        return string.sub(word, 1, -2)
    end
    return word
end

--Words that mean "every creature fighting the heroes".
local ENEMY_WORDS = { enemy = true, monster = true, foe = true, opponent = true, creature = true }

--"Victory: <text>" under "# Encounter": an extra way to win, on top of the
--encounter's own victory condition (an Encounter Script's, or "every
--monster defeated"). Today the one condition clears the map:
--  "The heroes also win once every Dwarf on the map is defeated"
--  "every enemy on the map is defeated" / "no enemies are left on the map"
--  "defeat all the monsters on the map"
--Returns { kind = "victory", condition = "clearmap", who = nil (every
--enemy) | "dwarf" (a monster keyword or type, lower-cased singular),
--whoText = "Dwarf" } or nil. Only the enemies standing on the map count:
--reinforcements still to come do not.
function EncounterScript.ParseVictoryInstruction(text)
    local original = trim(text or "")
    local lc = lower(original)
    lc = string.gsub(lc, "[%.!]+$", "")
    local what = nil
    for _, p in ipairs({
        "every (.-) on the map",
        "each (.-) on the map",
        "all of the (.-) on the map",
        "all the (.-) on the map",
        "all (.-) on the map",
        "no (.-) left on the map",
        "no (.-) left standing",
        "no (.-) remain",
        "no (.-) on the map",
    }) do
        what = string.match(lc, p)
        if what ~= nil then
            break
        end
    end
    if what == nil then
        return nil
    end
    what = trim(what)
    what = string.gsub(what, "^the%s+", "")
    --"no enemies are left", "no dwarf is left standing"
    what = string.gsub(what, "%s+is$", "")
    what = string.gsub(what, "%s+are$", "")
    what = string.gsub(what, "%s+still$", "")
    what = trim(what)
    if what == "" or string.find(what, " ", 1, true) ~= nil then
        return nil
    end
    local singular = SingularCreature(what)
    if ENEMY_WORDS[singular] then
        return { kind = "victory", condition = "clearmap", who = nil, whoText = "enemies" }
    end
    --keep the author's capitalisation for messages.
    local s = string.find(lower(original), what, 1, true)
    local shown = s ~= nil and string.sub(original, s, s + #what - 1) or what
    return { kind = "victory", condition = "clearmap", who = singular, whoText = shown }
end

--Labels of the "Mark:" line (lower-case).
EncounterScript.MARK_LABELS = { mark = true, marks = true, marked = true, target = true, targets = true }

--Words that name nobody on their own, so "Mark: The" marks nothing.
local MARK_FILLER_WORDS = { the = true, every = true, each = true, all = true }

--"Mark: <who>" under "# Encounter": the creatures the heroes must deal with,
--each pointed out by a red arrow during the fight.
--  "Mark: The Choir"  (a "## Reinforcements: The Choir" section, or a name)
--  "Mark: Chorister and Bone Singer"  /  "Mark: every Cultist"
--Each name matches a reinforcement section's name, a token's name (or
--"<name> 2"), a monster keyword or a word of the bestiary type.
--Returns { kind = "mark", names = { {text, singular}, ... }, whoText } or nil.
function EncounterScript.ParseMarkInstruction(text)
    local shown = trim(text or "")
    shown = trim((string.gsub(shown, "[%.!]+$", "")))
    local work = string.gsub(shown, "%s+[aA][nN][dD]%s+", ",")
    work = string.gsub(work, "%s+[oO][rR]%s+", ",")
    local names = {}
    for part in string.gmatch(work, "[^,]+") do
        local name = lower(trim(part))
        for _, prefix in ipairs({ "every ", "each ", "all of the ", "all the ", "all ", "the " }) do
            if string.sub(name, 1, #prefix) == prefix then
                name = trim(string.sub(name, #prefix + 1))
            end
        end
        if name ~= "" and not MARK_FILLER_WORDS[name] then
            names[#names + 1] = { text = name, singular = SingularCreature(name) }
        end
    end
    if #names == 0 then
        return nil
    end
    return { kind = "mark", names = names, whoText = shown }
end

--"Parallax: <level>" under "# Encounter": the game's Parallax setting
--(parallaxratio) while this encounter or series part is played, from the
--moment the heroes arrive. The levels are the setting's own dropdown values
--(Settings.lua): "None" (also "off"), "Slight", "Normal", "Pronounced".
--Returns { kind = "parallax", ratio = 0.3, level = "Slight" } or nil. A
--player's own "Disable Parallax" preference still wins on their screen.
local PARALLAX_LEVELS = {
    none = { ratio = 0, level = "None" },
    off = { ratio = 0, level = "None" },
    slight = { ratio = 0.3, level = "Slight" },
    normal = { ratio = 0.6, level = "Normal" },
    pronounced = { ratio = 1, level = "Pronounced" },
}

function EncounterScript.ParseParallaxInstruction(text)
    local lc = lower(trim(text or ""))
    lc = string.gsub(lc, "[%.!]+$", "")
    local entry = PARALLAX_LEVELS[trim(lc)]
    if entry == nil then
        return nil
    end
    return { kind = "parallax", ratio = entry.ratio, level = entry.level }
end

--The parallax instruction of a parsed script's "# Encounter" beat, or nil.
function EncounterScript.FindParallaxInstruction(parse)
    for _, beat in ipairs((parse and parse.beats) or {}) do
        if beat.kind == "encounter" then
            for _, ins in ipairs(beat.setup or {}) do
                if ins.kind == "parallax" then
                    return ins
                end
            end
        end
    end
    return nil
end

--"Level: <n>" under "# Encounter" (also "Hero Level:" / "Party Level:"):
--the hero Level this encounter or series part is balanced for. The game
--levels its monsters up or down by the party's average Level minus this
--(EncounterOfTheWeekGame.LevelDelta). No line means Level 1.
EncounterScript.LEVEL_LABELS = { level = true, ["hero level"] = true, ["party level"] = true, ["heroes level"] = true }
EncounterScript.DEFAULT_HERO_LEVEL = 1
EncounterScript.MAX_HERO_LEVEL = 10

--Returns { kind = "herolevel", level = n } or nil. Takes the first whole
--number in the text, so "2", "Level 2" and "2 heroes" all work.
function EncounterScript.ParseHeroLevelInstruction(text)
    local n = tonumber(string.match(text or "", "%d+"))
    if n == nil or n < 1 or n > EncounterScript.MAX_HERO_LEVEL then
        return nil
    end
    return { kind = "herolevel", level = math.floor(n) }
end

--The hero Level a parsed script's "# Encounter" beat is balanced for:
--its "Level:" line, else DEFAULT_HERO_LEVEL.
function EncounterScript.FindHeroLevel(parse)
    for _, beat in ipairs((parse and parse.beats) or {}) do
        if beat.kind == "encounter" then
            for _, ins in ipairs(beat.setup or {}) do
                if ins.kind == "herolevel" then
                    return ins.level
                end
            end
        end
    end
    return EncounterScript.DEFAULT_HERO_LEVEL
end

--"Minimum Victories: <n>" under "# Encounter": every hero plays this fight
--(or series part) as if they had at least n Victories -- the heroic resource
--they start combat with, and any "Victories" formula. The hero's real count,
--which the town turns into XP, is untouched (EncounterOfTheWeekGame.
--MinimumVictories). For a later series part balanced for the Victories the
--earlier parts would have given. No line means no minimum.
EncounterScript.MIN_VICTORIES_LABELS = { ["minimum victories"] = true, ["min victories"] = true }
EncounterScript.MAX_MIN_VICTORIES = 15

--Returns { kind = "minvictories", count = n } or nil. Takes the first whole
--number in the text, so "2" and "2 Victories" both work.
function EncounterScript.ParseMinimumVictoriesInstruction(text)
    local n = tonumber(string.match(text or "", "%d+"))
    if n == nil or n < 0 or n > EncounterScript.MAX_MIN_VICTORIES then
        return nil
    end
    return { kind = "minvictories", count = math.floor(n) }
end

--The minimum Victories a parsed script's "# Encounter" beat gives its heroes:
--its "Minimum Victories:" line, else 0.
---@return integer
function EncounterScript.FindMinimumVictories(parse)
    for _, beat in ipairs((parse and parse.beats) or {}) do
        if beat.kind == "encounter" then
            for _, ins in ipairs(beat.setup or {}) do
                if ins.kind == "minvictories" then
                    return ins.count
                end
            end
        end
    end
    return 0
end

--"Consequence: Retreat | Death | Lost" under "# Encounter": what happens to a
--hero who dies in this encounter or series part (EncounterOfTheWeekGame.
--Consequence). Retreat: home to town at full Stamina and Recoveries, no
--Victory, no treasure. Death: buried in the Graveyard. Lost: in the Graveyard
--as Lost, and nothing can bring them back. No line means Retreat.
EncounterScript.CONSEQUENCE_LABELS = { consequence = true, ["if a hero falls"] = true, ["if a hero dies"] = true }
EncounterScript.CONSEQUENCES = { "retreat", "death", "lost" }
EncounterScript.DEFAULT_CONSEQUENCE = "retreat"

--The game modes a consequence line can name, by the word an author writes.
EncounterScript.CONSEQUENCE_MODES = { normal = "normal", challenge = "challenge", challenging = "challenge", deadly = "deadly" }

--Is `label` a consequence label? "Consequence" gives true, nil; "Consequence in
--Deadly Mode" gives true, "deadly" (that mode only); any other label gives false.
--- @param label string
--- @return boolean, string|nil
function EncounterScript.ConsequenceLabel(label)
    local lowerLabel = lower(trim(label or ""))
    if EncounterScript.CONSEQUENCE_LABELS[lowerLabel] then
        return true, nil
    end
    local base, modeWord = string.match(lowerLabel, "^(.-)%s+in%s+(%a+)%s+mode$")
    if base ~= nil and EncounterScript.CONSEQUENCE_LABELS[base] and EncounterScript.CONSEQUENCE_MODES[modeWord] ~= nil then
        return true, EncounterScript.CONSEQUENCE_MODES[modeWord]
    end
    return false, nil
end

--Returns { kind = "consequence", consequence = "retreat"|"death"|"lost" } or
--nil. Looks for the word anywhere, so "they retreat" and "Death!" work.
function EncounterScript.ParseConsequenceInstruction(text)
    local t = lower(text or "")
    local found = nil
    for _, c in ipairs(EncounterScript.CONSEQUENCES) do
        if string.find(t, c, 1, true) ~= nil then
            if found ~= nil then
                return nil
            end
            found = c
        end
    end
    --"die", "dies", "dead" read as Death; "retreats" already matched above.
    if found == nil and (string.find(t, "%f[%a]die") ~= nil or string.find(t, "%f[%a]dead") ~= nil) then
        found = "death"
    end
    if found == nil then
        return nil
    end
    return { kind = "consequence", consequence = found }
end

--The consequence a parsed script's "# Encounter" beat sets for `mode`
--("normal", "challenge", "deadly" or nil): that mode's own line ("Consequence
--in Deadly Mode: Lost"), else the plain "Consequence:" line, else
--DEFAULT_CONSEQUENCE. The second result is true when a mode line decided it.
--- @return string, boolean
function EncounterScript.FindConsequence(parse, mode)
    local plain = nil
    for _, beat in ipairs((parse and parse.beats) or {}) do
        if beat.kind == "encounter" then
            for _, ins in ipairs(beat.setup or {}) do
                if ins.kind == "consequence" then
                    if mode ~= nil and ins.mode == mode then
                        return ins.consequence, true
                    elseif ins.mode == nil and plain == nil then
                        plain = ins.consequence
                    end
                end
            end
        end
    end
    return plain or EncounterScript.DEFAULT_CONSEQUENCE, false
end

--The player-facing line for a clear-the-map victory.
function EncounterScript.DescribeVictory(instruction)
    if instruction == nil or instruction.condition ~= "clearmap" then
        return nil
    end
    if instruction.who == nil then
        return T("script.victory.clear_map")
    end
    return T("script.victory.clear_map_of", { who = tostring(instruction.whoText or instruction.who) })
end

--The "Arrive:" line of a "## Reinforcements" section: when they come.
--  "round 3" / "rounds 2 and 4" / "rounds 2, 4, 6" / "rounds 2-4"
--  "every round" / "every round from round 2" / "every round starting round 2"
--  "every other round from round 3" / "every 2 rounds from round 2 until round 6"
--  ("at the start of" in front of any of these is allowed.)
--Returns a schedule or nil:
--  { rounds = { [n] = true }, text } -- named rounds
--  { every = n, from = n, to = n|nil, text } -- recurring; `from` defaults to 1
--Reinforcements arrive at the START of a round they are scheduled for, and
--act in that round.
function EncounterScript.ParseReinforcementSchedule(text)
    local original = trim(text or "")
    local lc = lower(original)
    lc = string.gsub(lc, "[%.!]+$", "")
    lc = string.gsub(lc, "^at the start of%s+", "")
    lc = string.gsub(lc, "^the start of%s+", "")
    lc = string.gsub(lc, "^at the beginning of%s+", "")
    lc = string.gsub(lc, "^on%s+", "")
    lc = string.gsub(lc, "^in%s+", "")
    lc = trim(lc)

    local every = nil
    local rest = nil
    if string.match(lc, "^every round") or string.match(lc, "^each round") then
        every = 1
        rest = string.match(lc, "^%a+ round(.*)$")
    elseif string.match(lc, "^every other round") or string.match(lc, "^every second round") then
        every = 2
        rest = string.match(lc, "^every %a+ round(.*)$")
    else
        local n, tail = string.match(lc, "^every (%w+) rounds(.*)$")
        if n == nil then
            --"every 3rd round"
            n, tail = string.match(lc, "^every (%d+)%a%a round(.*)$")
        end
        if n ~= nil then
            every = EncounterScript.ParseQuantity(n)
            rest = tail
        end
    end

    if every ~= nil then
        if every < 1 then
            return nil
        end
        rest = trim(rest or "")
        rest = string.gsub(rest, "^,%s*", "")
        local from, to = 1, nil
        local function Find(patterns)
            for _, p in ipairs(patterns) do
                local n = string.match(rest, p)
                if n ~= nil then
                    return tonumber(n)
                end
            end
            return nil
        end
        local f = Find({ "from round (%d+)", "starting round (%d+)", "starting %a+ round (%d+)",
            "beginning round (%d+)", "beginning %a+ round (%d+)", "starting from round (%d+)" })
        if f ~= nil then
            from = f
        else
            local after = Find({ "after round (%d+)" })
            if after ~= nil then
                from = after + 1
            end
        end
        to = Find({ "until round (%d+)", "through round (%d+)", "to round (%d+)", "up to round (%d+)", "until the end of round (%d+)" })
        if from < 1 or (to ~= nil and to < from) then
            return nil
        end
        return { every = every, from = from, to = to, text = original }
    end

    local list = string.match(lc, "^rounds? (.+)$")
    if list == nil then
        return nil
    end
    local rounds = {}
    local any = false
    --ranges first: "2-4" -> 2, 3, 4.
    list = string.gsub(list, "(%d+)%s*%-%s*(%d+)", function(a, b)
        a, b = tonumber(a), tonumber(b)
        if a ~= nil and b ~= nil and b >= a and b - a < 50 then
            for n = a, b do
                rounds[n] = true
                any = true
            end
        end
        return " "
    end)
    for n in string.gmatch(list, "%d+") do
        rounds[tonumber(n)] = true
        any = true
    end
    --nothing but numbers, commas and "and" may remain.
    local leftover = string.gsub(list, "%d+", "")
    leftover = string.gsub(leftover, "and", "")
    leftover = string.gsub(leftover, "[,%s&]", "")
    if not any or leftover ~= "" then
        return nil
    end
    return { rounds = rounds, text = original }
end

--Does the schedule bring reinforcements at the start of `round`?
function EncounterScript.ScheduleIncludes(schedule, round)
    if schedule == nil or round == nil then
        return false
    end
    if schedule.rounds ~= nil then
        return schedule.rounds[round] == true
    end
    local every = schedule.every or 1
    local from = schedule.from or 1
    if round < from or (schedule.to ~= nil and round > schedule.to) then
        return false
    end
    return (round - from) % every == 0
end

--Which arrival `round` is for this schedule (1 for the first, 2 for the
--second, ...), or 0 when the schedule does not include it. A section with
--several [[encounter]] islands sends them in turn by this number.
function EncounterScript.ScheduleOrdinal(schedule, round)
    if not EncounterScript.ScheduleIncludes(schedule, round) then
        return 0
    end
    local n = 0
    for r = 1, round do
        if EncounterScript.ScheduleIncludes(schedule, r) then
            n = n + 1
        end
    end
    return n
end

--"Round 3", "Rounds 2, 4 and 6", "Every round from round 2", "Every 2 rounds
--from round 3 until round 7".
function EncounterScript.DescribeSchedule(schedule)
    if schedule == nil then
        return "never"
    end
    if schedule.rounds ~= nil then
        local list = {}
        for n in pairs(schedule.rounds) do
            list[#list + 1] = n
        end
        table.sort(list)
        if #list == 1 then
            return string.format("Round %d", list[1])
        end
        local parts = {}
        for i, n in ipairs(list) do
            parts[i] = tostring(n)
        end
        local last = table.remove(parts)
        return string.format("Rounds %s and %s", table.concat(parts, ", "), last)
    end
    local s
    if (schedule.every or 1) == 1 then
        s = "Every round"
    elseif schedule.every == 2 then
        s = "Every other round"
    else
        s = string.format("Every %d rounds", schedule.every)
    end
    if (schedule.from or 1) > 1 then
        s = s .. string.format(" from round %d", schedule.from)
    end
    if schedule.to ~= nil then
        s = s .. string.format(" until round %d", schedule.to)
    end
    return s
end

--The "Enter:" line of a reinforcements section: the zone type they arrive
--in. "the Stairs zone", "from the Reinforcements zones", "Stairs" ->
--"Stairs" (matched against the map's zone keywords like a setup line).
function EncounterScript.ParseReinforcementZone(text)
    local zone = trim(text or "")
    zone = string.gsub(zone, "[%.!]+$", "")
    zone = string.gsub(zone, "^[Ff]rom%s+", "")
    zone = string.gsub(zone, "^[Ii]n%s+", "")
    zone = string.gsub(zone, "^[Tt]he%s+", "")
    zone = string.gsub(zone, "%s+[Zz]ones?$", "")
    zone = trim(zone)
    if zone == "" then
        return nil
    end
    return zone
end

--A "Shout:" line: what an arriving creature calls out. Surrounding quotes
--are dropped.
function EncounterScript.ParseShout(text)
    local s = trim(text or "")
    s = string.match(s, '^"(.*)"$') or s
    s = trim(s)
    if s == "" then
        return nil
    end
    return s
end

--- combat narration ------------------------------------------------------------
--A "## Narration: <name>" section under "# Encounter" is read-aloud text the
--table sees while the fight plays, typed out on the banner at the top of the
--screen (EncounterCombatNarration.lua):
--  ## Narration: Zombies close in
--  When: Zombie moves and uses Clobber and Clutch
--  Narrate: The zombies lurch forward...
--  Narrate: (another version; one is picked at random)
--  Repeat: once
--"When:" names the moment (ParseNarrationEvent); each "Narrate:" line is one
--version; "Repeat:" says how often it may play (ParseNarrationRepeat, once
--when left out).

--Who a narration's moment is about when it names no one in particular.
local g_narrationAnyMonster = {
    ["a monster"] = true, ["any monster"] = true, ["the monsters"] = true, ["monsters"] = true,
    ["an enemy"] = true, ["any enemy"] = true, ["the enemies"] = true, ["enemies"] = true,
    ["a creature"] = true, ["the creatures"] = true, ["the enemy"] = true,
}
local g_narrationAnyHero = {
    ["a hero"] = true, ["any hero"] = true, ["the heroes"] = true, ["heroes"] = true,
    ["one of the heroes"] = true, ["a player"] = true,
}

--The moments a narration can be tied to, for the builder's menus and the docs:
--`monster` = it names monsters (or "a monster"); `ability` = it names one;
--`hero` = it is about the heroes; `ai` = the Monster AI plays it as the
--monster acts (the rest are noticed as the fight goes on).
EncounterScript.NARRATION_EVENTS = {
    { kind = "firstturn", ai = true },
    { kind = "act", monster = true, ai = true },
    { kind = "move", monster = true, ai = true },
    { kind = "advance", monster = true, ai = true },
    { kind = "charge", monster = true, ai = true },
    { kind = "attack", monster = true, ai = true },
    { kind = "use", monster = true, ability = true, ai = true },
    { kind = "malice", monster = true, ai = true },
    { kind = "villain", monster = true, ai = true },
    { kind = "retreat", monster = true, ai = true },
    { kind = "fightstart" },
    { kind = "round" },
    { kind = "winded", monster = true },
    { kind = "destroyed", monster = true },
    { kind = "lastdestroyed", monster = true },
    { kind = "captain" },
    { kind = "half" },
    { kind = "oneleft" },
    { kind = "reinforcements" },
    { kind = "herowinded", hero = true },
    { kind = "herodying", hero = true },
    { kind = "herodies", hero = true },
}

--"Zombies", "the Decrepit Skeletons", "Zombie or Skeleton" -> { "zombies", ... }
--(lower case; nil = any monster). Plurals are matched at play time.
local function NarrationNames(text)
    local t = lower(trim(text or ""))
    if t == "" or g_narrationAnyMonster[t] then
        return nil
    end
    local names = {}
    local work = string.gsub(t, "%s+and%s+", ",")
    work = string.gsub(work, "%s+or%s+", ",")
    for part in string.gmatch(work, "[^,]+") do
        local name = trim(part)
        name = string.gsub(name, "^the%s+", "")
        name = string.gsub(name, "^an?%s+", "")
        name = string.gsub(name, "^any%s+", "")
        name = string.gsub(name, "^every%s+", "")
        name = string.gsub(name, "^each%s+", "")
        name = trim(name)
        if name ~= "" then
            names[#names + 1] = name
        end
    end
    if #names == 0 then
        return nil
    end
    return names
end

--Text with a leading "the first " taken off ("the first zombie is destroyed").
local function DropFirst(s)
    return (string.gsub(s, "^the first%s+", ""))
end

--Read a narration's "When:" line. Returns an event table, or nil + why:
--  { kind = "use", names = {"zombie"} | nil, ability = "Clobber and Clutch",
--    moved = true | false | nil }
--  kinds: see NARRATION_EVENTS. `names` lists the monsters it is about
--  (nil = any monster), `round` the round for "round 3 begins",
--  `reinforcements` the section name for "The Choir arrive".
--- @param text string
--- @return table|nil event
--- @return string|nil why
function EncounterScript.ParseNarrationEvent(text)
    local t = trim(text or "")
    t = trim((string.gsub(t, "[%.!]$", "")))
    local l = lower(t)
    if l == "" then
        return nil, "it is empty"
    end

    --moments of the fight as a whole.
    if l == "the fight begins" or l == "the fight starts" or l == "combat begins" or l == "combat starts"
        or l == "the battle begins" or l == "the encounter begins" or l == "the combat begins" then
        return { kind = "fightstart" }
    end
    if l == "the monsters' first turn" or l == "the monsters first turn" or l == "the monsters act for the first time"
        or l == "the monsters take their first turn" or l == "the enemies' first turn" then
        return { kind = "firstturn" }
    end
    local roundText = string.match(l, "^round%s+(%d+)%s+begins$") or string.match(l, "^round%s+(%d+)%s+starts$")
    if roundText ~= nil then
        return { kind = "round", round = tonumber(roundText) }
    end
    if l == "each round begins" or l == "every round begins" or l == "a new round begins" or l == "a round begins" then
        return { kind = "round" }
    end
    for _, s in ipairs({ "half the monsters are destroyed", "half of the monsters are destroyed", "half the monsters are defeated",
        "half of the monsters are defeated", "half the enemies are destroyed", "half the enemies are defeated" }) do
        if l == s then
            return { kind = "half" }
        end
    end
    for _, s in ipairs({ "one monster remains", "only one monster remains", "one monster is left", "one enemy remains",
        "only one enemy remains", "the last monster stands" }) do
        if l == s then
            return { kind = "oneleft" }
        end
    end
    --"... while minions remain": only when the captain's squad still has minions standing.
    local captainText, minionsRemain = l, nil
    for _, suffix in ipairs({ " while minions remain", " while its minions remain", " while its squad remains",
        " while the squad remains", " while minions are left", " and minions remain" }) do
        if #l > #suffix and string.sub(l, -#suffix) == suffix then
            captainText, minionsRemain = string.sub(l, 1, #l - #suffix), true
            break
        end
    end
    for _, s in ipairs({ "the captain is destroyed", "a captain is destroyed", "a squad captain is destroyed",
        "the captain falls", "a captain falls", "the captain dies", "a captain dies", "the captain is defeated" }) do
        if captainText == s then
            return { kind = "captain", minionsRemain = minionsRemain }
        end
    end
    if l == "reinforcements arrive" or l == "the reinforcements arrive" or l == "reinforcements come" then
        return { kind = "reinforcements" }
    end
    local arriving = string.match(t, "^(.-)%s+[Aa][Rr][Rr][Ii][Vv][Ee][Ss]?$")
    if arriving ~= nil and trim(arriving) ~= "" then
        local name = trim((string.gsub(trim(arriving), "^[Tt]he%s+", "")))
        return { kind = "reinforcements", reinforcements = name }
    end

    --"the last <monster> is destroyed".
    local lastWho = string.match(l, "^the last%s+(.-)%s+is destroyed$") or string.match(l, "^the last%s+(.-)%s+falls$")
        or string.match(l, "^the last%s+(.-)%s+dies$") or string.match(l, "^the last%s+(.-)%s+is defeated$")
        or string.match(l, "^the last%s+(.-)%s+is killed$")
    if lastWho ~= nil then
        --"the last monster is destroyed": the names drop out as "any monster".
        return { kind = "lastdestroyed", names = NarrationNames(cond(lastWho == "monster" or lastWho == "enemy", "", lastWho)) }
    end

    --about the heroes.
    for phrase, _ in pairs(g_narrationAnyHero) do
        if string.sub(l, 1, #phrase + 1) == phrase .. " " then
            local verb = trim(string.sub(l, #phrase + 2))
            if verb == "is winded" or verb == "are winded" or verb == "becomes winded" then
                return { kind = "herowinded" }
            elseif verb == "is dying" or verb == "falls" or verb == "is downed" or verb == "goes down" or verb == "drops" then
                return { kind = "herodying" }
            elseif verb == "dies" or verb == "is killed" or verb == "is slain" then
                return { kind = "herodies" }
            end
            return nil, string.format("'%s' is not something a narration can follow a hero doing", verb)
        end
    end

    --about monsters: "<who> <verb>". Verbs are tried longest first so
    --"moves and uses" wins over "moves".
    l = DropFirst(l)
    t = DropFirst(t)
    local verbs = {
        { " moves and uses ", "use", true }, { " move and use ", "use", true },
        { " spends malice on ", "malice-use" }, { " spend malice on ", "malice-use" },
        { " uses ", "use" }, { " use ", "use" },
    }
    for _, v in ipairs(verbs) do
        local a, b = string.find(l, v[1], 1, true)
        if a ~= nil then
            local who = string.sub(t, 1, a - 1)
            local ability = trim(string.sub(t, b + 1))
            local moved = v[3]
            local la = lower(ability)
            for _, suffix in ipairs({ " without moving", " from where it stands", " from where they stand", " in place" }) do
                if #la > #suffix and string.sub(la, -#suffix) == suffix then
                    ability = trim(string.sub(ability, 1, #ability - #suffix))
                    moved = false
                    la = lower(ability)
                end
            end
            ability = trim((string.gsub(ability, "^[Tt]heir%s+", "")))
            ability = trim((string.gsub(ability, "^[Ii]ts%s+", "")))
            la = lower(ability)
            if la == "a villain action" or la == "villain action" or la == "their villain action" then
                return { kind = "villain", names = NarrationNames(who) }
            end
            if la == "malice" and v[2] == "use" then
                return { kind = "malice", names = NarrationNames(who) }
            end
            if ability == "" then
                return nil, "it names no ability after 'uses'"
            end
            return { kind = "use", names = NarrationNames(who), ability = ability, moved = moved, malice = v[2] == "malice-use" or nil }
        end
    end
    local tails = {
        { { "acts", "act", "takes its turn", "take their turn", "takes a turn" }, "act" },
        { { "advances", "advance", "closes in", "close in" }, "advance" },
        { { "moves", "move" }, "move" },
        { { "charges", "charge" }, "charge" },
        { { "attacks", "attack", "strikes", "strike" }, "attack" },
        { { "spends malice", "spend malice" }, "malice" },
        { { "retreats", "retreat", "flees", "flee", "runs away", "run away" }, "retreat" },
        { { "is winded", "are winded", "becomes winded", "become winded" }, "winded" },
        { { "is destroyed", "are destroyed", "dies", "die", "falls", "fall", "is killed", "is defeated", "is slain" }, "destroyed" },
    }
    for _, group in ipairs(tails) do
        for _, tail in ipairs(group[1]) do
            local suffix = " " .. tail
            if #l > #suffix and string.sub(l, -#suffix) == suffix then
                local who = string.sub(t, 1, #t - #suffix)
                return { kind = group[2], names = NarrationNames(who) }
            end
        end
    end
    return nil, "it is not a moment a narration can follow"
end

--Write an event back as a "When:" line's text (the builder's menus write
--with this, and ParseNarrationEvent reads it back the same).
--- @param event table
--- @return string
function EncounterScript.NarrationEventText(event)
    local who = "A monster"
    if event.names ~= nil and #event.names > 0 then
        local shown = {}
        for _, n in ipairs(event.names) do
            shown[#shown + 1] = n
        end
        who = table.concat(shown, " or ")
    end
    local k = event.kind
    if k == "firstturn" then return "The monsters' first turn" end
    if k == "fightstart" then return "The fight begins" end
    if k == "round" then
        if event.round ~= nil then
            return string.format("Round %d begins", event.round)
        end
        return "Each round begins"
    end
    if k == "half" then return "Half the monsters are destroyed" end
    if k == "oneleft" then return "One monster remains" end
    if k == "captain" then
        return cond(event.minionsRemain, "The captain is destroyed while minions remain", "The captain is destroyed")
    end
    if k == "reinforcements" then
        if event.reinforcements ~= nil and event.reinforcements ~= "" then
            return event.reinforcements .. " arrive"
        end
        return "Reinforcements arrive"
    end
    if k == "herowinded" then return "A hero is winded" end
    if k == "herodying" then return "A hero is dying" end
    if k == "herodies" then return "A hero dies" end
    if k == "lastdestroyed" then
        return "The last " .. cond(event.names ~= nil and #event.names > 0, who, "monster") .. " is destroyed"
    end
    if k == "use" then
        local ability = event.ability or "?"
        if event.malice then
            return who .. " spends Malice on " .. ability
        elseif event.moved == true then
            return who .. " moves and uses " .. ability
        elseif event.moved == false then
            return who .. " uses " .. ability .. " without moving"
        end
        return who .. " uses " .. ability
    end
    local verbs = {
        act = "acts", move = "moves", advance = "advances", charge = "charges", attack = "attacks",
        malice = "spends Malice", villain = "uses a villain action", retreat = "retreats",
        winded = "is winded", destroyed = "is destroyed",
    }
    return who .. " " .. (verbs[k] or k)
end

--Read a narration's "Repeat:" line: { kind = "once" | "always" | "round" | "times", times = N }
--or nil when it is not understood.
--- @param text string
--- @return table|nil
function EncounterScript.ParseNarrationRepeat(text)
    local l = lower(trim(text or ""))
    l = trim((string.gsub(l, "%.$", "")))
    if l == "" or l == "once" or l == "no" or l == "never" or l == "one time" or l == "only once" then
        return { kind = "once" }
    end
    if l == "every time" or l == "always" or l == "each time" or l == "yes" or l == "every time it happens" then
        return { kind = "always" }
    end
    if l == "once per round" or l == "once a round" or l == "once each round" or l == "each round" or l == "every round" then
        return { kind = "round" }
    end
    if l == "twice" then
        return { kind = "times", times = 2 }
    end
    local n = string.match(l, "^up to%s+(%d+)%s+times$") or string.match(l, "^(%d+)%s+times$")
    if n ~= nil and tonumber(n) ~= nil and tonumber(n) >= 1 then
        return { kind = "times", times = math.floor(tonumber(n) --[[@as number]]) }
    end
    return nil
end

--The "Repeat:" line's text for a repeat table (the builder writes with it).
--- @param r table|nil
--- @return string
function EncounterScript.NarrationRepeatText(r)
    if r == nil or r.kind == "once" then return "once" end
    if r.kind == "always" then return "every time" end
    if r.kind == "round" then return "once per round" end
    if r.kind == "times" then
        if r.times == 2 then return "twice" end
        return string.format("up to %d times", r.times or 1)
    end
    return "once"
end

--"The encounter begins with a fair roll" and its spellings: take back an
--UNFAVOURABLE initiative decision and the party's Surprised condition, and
--leave everything in the party's favour alone. An enemy the montage
--surprised stays surprised (so the heroes still go first), and a "you win
--initiative" still stands; with nothing left decided, combat rolls for it
--as normal. This is NOT "you cannot be surprised", which withholds the
--condition but still hands the initiative to the monsters.
--  "the initiative is a fair roll" / "a fair roll for initiative"
--  "the initiative is rolled normally" / "you roll for initiative normally"
--  "the encounter begins with a fair roll" / "combat starts with a fair roll"
--  "you begin the encounter on even footing" / "... on even terms"
--  "you are no longer surprised" / "the party is no longer surprised"
local FAIR_INITIATIVE_PATTERNS = {
    "^the initiative is a fair roll$", "^initiative is a fair roll$",
    "^it is a fair roll for initiative$", "^a fair roll for initiative$",
    "^the initiative is rolled normally$", "^initiative is rolled normally$",
    "^you roll for initiative$", "^you roll for initiative normally$",
    "^you roll initiative normally$",
    "^the party rolls for initiative$", "^the party rolls for initiative normally$",
    "^the party rolls initiative normally$",
    "^the encounter begins with a fair roll$", "^the encounter starts with a fair roll$",
    "^combat begins with a fair roll$", "^combat starts with a fair roll$",
    "^the fight begins with a fair roll$", "^the fight starts with a fair roll$",
    "^you are no longer surprised$", "^the party is no longer surprised$",
    "^each party member is no longer surprised$", "^each party members are no longer surprised$",
}
function EncounterScript.ParseFairInitiativeClause(lc)
    lc = trim(lc)
    --the roll clauses may all name what is being rolled for
    lc = string.gsub(lc, "^(.*with a fair roll) for initiative$", "%1")
    for _, pattern in ipairs(FAIR_INITIATIVE_PATTERNS) do
        if string.match(lc, pattern) ~= nil then
            return true
        end
    end
    --"you begin/start the (next) encounter/combat/fight on even footing/terms"
    if string.match(lc, "^you [a-z]+ .*on even footing$") or string.match(lc, "^you [a-z]+ .*on even terms$")
        or string.match(lc, "^the party [a-z]+ .*on even footing$") or string.match(lc, "^the party [a-z]+ .*on even terms$") then
        return true
    end
    return false
end

--The player-facing line for a fair roll.
function EncounterScript.DescribeFairInitiative()
    return T("script.fair_initiative")
end

--"You cannot be surprised" and its spellings. The heroes still LOSE the
--initiative to a "surprised" outcome -- only the Surprised condition is
--withheld, and from the whole party, whoever earned it.
--  "you cannot be surprised" / "can not" / "can't"
--  "the party cannot be surprised" / "each party member cannot be surprised"
--  "you are immune to surprise" / "the party is immune to surprise"
function EncounterScript.ParseSurpriseImmunityClause(lc)
    lc = trim(lc)
    local rest = string.match(lc, "^you (.+)$")
        or string.match(lc, "^the party (.+)$")
        or string.match(lc, "^each party members? (.+)$")
    if rest == nil then
        return false
    end
    return rest == "cannot be surprised" or rest == "can not be surprised"
        or rest == "can't be surprised"
        or rest == "are immune to surprise" or rest == "is immune to surprise"
        or rest == "is not surprised" or rest == "are not surprised"
end

--"PC is surprised" and its spellings: the Surprised condition on the acting
--hero alone (in an "Everyone rolls" test, each hero who lands it), not the
--party. Initiative is still rolled, unless every hero ends up surprised.
--  "pc is surprised" / "the hero is surprised" / "you alone are surprised"
function EncounterScript.ParseHeroSurprisedClause(lc)
    lc = trim(lc)
    return lc == "pc is surprised" or lc == "the hero is surprised"
        or lc == "you alone are surprised" or lc == "only you are surprised"
end

--"One of the fleeing monsters is destroyed" and its spellings: one fewer of
--the monsters that retreated in an earlier part of a series joins this
--part's fight (the "Monsters Fled from Last Fight" Encounter Script).
--  "one of the fleeing undead is destroyed" / "you kill one of the fleeing monsters"
EncounterScript.RETREAT_KILL_WORDS = { fleeing = true, retreating = true, escaping = true, escaped = true, retreated = true }
function EncounterScript.ParseRetreatKillClause(lc)
    lc = trim(lc)
    local adjective = string.match(lc, "^one of the (%a+) %a+ is destroyed$")
        or string.match(lc, "^one of the (%a+) %a+ is killed$")
        or string.match(lc, "^one of the (%a+) %a+ is slain$")
        or string.match(lc, "^you destroy one of the (%a+) %a+$")
        or string.match(lc, "^you kill one of the (%a+) %a+$")
        or string.match(lc, "^you slay one of the (%a+) %a+$")
    return adjective ~= nil and EncounterScript.RETREAT_KILL_WORDS[adjective] == true
end

--Match a lower-cased clause against the initiative grammar. Returns
--"surprised" (the heroes begin the encounter surprised), "surprise" (the
--heroes surprise the enemy), "win", "lose", or nil.
--  "you begin the encounter surprised" / "you start the next encounter surprised"
--  "you are surprised" / "the party begins the encounter surprised"
--  "you surprise the enemy" / "you surprise the enemies" / "the enemy is surprised"
--  "you win initiative" / "you win the initiative" / "you lose initiative"
function EncounterScript.ParseInitiativeClause(lc)
    lc = trim(lc)
    if string.match(lc, "^you win the initiative$") or string.match(lc, "^you win initiative$")
        or string.match(lc, "^the party wins the initiative$") or string.match(lc, "^the party wins initiative$") then
        return "win"
    end
    if string.match(lc, "^you lose the initiative$") or string.match(lc, "^you lose initiative$")
        or string.match(lc, "^the party loses the initiative$") or string.match(lc, "^the party loses initiative$") then
        return "lose"
    end
    if string.match(lc, "^you surprise the enem") or string.match(lc, "^the party surprises the enem")
        or string.match(lc, "^the enem[a-z]* [a-z]* surprised$") then
        return "surprise"
    end
    --"you begin/start the (next) encounter surprised", "you are surprised",
    --"the party begins ... surprised": anything by the heroes ending in
    --"surprised" that is not about the enemy.
    if string.match(lc, "^you .*surprised$") or string.match(lc, "^the party .*surprised$")
        or string.match(lc, "^each party member .*surprised$") then
        return "surprised"
    end
    return nil
end

--The roll header shown on an option card before anyone takes the roll:
--"Presence (Empathize, Lie, Flirt)" -> "Presence". The skills are only
--discovered in the roll dialog (user direction 2026-09-19).
function EncounterScript.AttrWithoutSkills(attr)
    local stripped = string.gsub(attr or "", "%s*%b()", "")
    return trim(stripped)
end

--Is "|Name: <attr>" a power roll header? Its attr has to name a
--characteristic ("Might or Agility (Climb)"); otherwise a "|...: ..." line
--under an option with no roll is one of its rules ("|Note: the door opens").
local CHARACTERISTIC_WORDS = { might = true, agility = true, reason = true, intuition = true, presence = true }
function EncounterScript.IsRollHeaderAttr(attr)
    local bare = lower(EncounterScript.AttrWithoutSkills(attr or ""))
    for word in string.gmatch(bare, "%a+") do
        if CHARACTERISTIC_WORDS[word] then
            return true
        end
    end
    return false
end

--- riders ------------------------------------------------------------------
--
--A test may carry riders: "|<Effect>: <requirement>" lines after its
--tiers (Allow / Edge / Double Edge / Bane / Double Bane, with "you are
--skilled in X" / "you speak X" / "you are a X" requirements). The grammar
--and the weighing live in core, TestRiders (DMHub Game Rules/TestRiders.lua),
--shared with the journal's own power-roll blocks; these are the names the
--rest of the codemod (and the tests) use. TestRiders is looked up at call
--time so this module still loads on its own.
local function Riders()
    local tr = rawget(_G, "TestRiders")
    if tr == nil then
        error("TestRiders (DMHub Game Rules/TestRiders.lua) is not loaded")
    end
    return tr
end

function EncounterScript.RiderLabel(effect, round)
    return Riders().Label(effect, round)
end

function EncounterScript.RiderBoons(effect)
    return Riders().Boons(effect)
end

function EncounterScript.ParseRiderLine(text)
    return Riders().ParseRiderLine(text)
end

function EncounterScript.NormalizeName(name)
    return Riders().NormalizeName(name)
end

function EncounterScript.ParseRequirement(text)
    return Riders().ParseRequirement(text)
end

function EncounterScript.RequirementMet(req, facts)
    return Riders().RequirementMet(req, facts)
end

function EncounterScript.EvaluateRiders(riders, facts)
    return Riders().Evaluate(riders, facts)
end

function EncounterScript.RequirementProblems(req)
    return Riders().RequirementProblems(req)
end

--- secret options and knacks ---------------------------------------------------
--
--An option an Allow rider gates is SECRET: only a hero who meets it ever
--sees it. A "#### If <requirement>" heading under an option is a KNACK: an
--alternative version of the option -- no roll at all, or a better power
--table -- for a hero who meets the requirement. These helpers are pure;
--the montage picks the knack for the acting hero (EncounterMontage).

--"If you can teleport" / "Instead, if you can fly:" / "Knack: you can
--climb" -> the requirement text, or nil when the heading is not a knack.
function EncounterScript.ParseKnackHeading(title)
    local t = trim(title or "")
    t = trim((string.gsub(t, ":%s*$", "")))
    local lt = lower(t)
    local req = string.match(lt, "^instead,?%s+if%s+(.+)$") or string.match(lt, "^if%s+(.+)$")
        or string.match(lt, "^knack:%s*(.+)$")
    if req == nil or trim(req) == "" then
        return nil
    end
    --keep the author's capitalization ("If you speak Zaliac").
    local text = trim(string.sub(t, #t - #req + 1))
    --"If PC can fly" reads the same as "if you can fly".
    text = string.gsub(text, "^[Pp][Cc]%s+", "you ")
    text = string.gsub(text, "^[Tt]he hero%s+", "you ")
    return text
end

--Does any Allow rider gate this option (a secret option)?
function EncounterScript.OptionIsSecret(option)
    for _, r in ipairs((option or {}).riders or {}) do
        if r.effect == "allow" then
            return true
        end
    end
    for _, r in ipairs(((option or {}).roll or {}).riders or {}) do
        if r.effect == "allow" then
            return true
        end
    end
    return false
end

--The option as a hero with knack `knackIndex` takes it: a copy of the
--option with the knack's roll or free rules in place of its own, its own
--text if it has any, the option's pre-roll lines followed by the knack's,
--and the knack's outcome lines (or, for a rolled knack with none, the
--option's -- they are written per tier). nil/unknown index: the option.
function EncounterScript.OptionVersion(option, knackIndex)
    local k = nil
    if option ~= nil and knackIndex ~= nil and option.knacks ~= nil then
        k = option.knacks[knackIndex]
    end
    if k == nil then
        return option
    end
    local v = {}
    for key, value in pairs(option) do
        v[key] = value
    end
    v.roll = k.roll
    v.free = k.free
    v.knack = k
    v.knackIndex = knackIndex
    if (k.text or "") ~= "" then
        v.text = k.text
    end
    if option.preScene ~= nil or k.preScene ~= nil then
        local pre = {}
        for _, step in ipairs(option.preScene or {}) do
            pre[#pre + 1] = step
        end
        for _, step in ipairs(k.preScene or {}) do
            pre[#pre + 1] = step
        end
        v.preScene = pre
    end
    if k.postScene ~= nil and #k.postScene > 0 then
        v.postScene = k.postScene
    elseif k.roll ~= nil then
        v.postScene = option.postScene
    else
        v.postScene = nil
    end
    return v
end

--Every rider that bears on one version of an option: the option's own
--rider lines, the base roll's Allow lines (they decide who may take the
--option at all, whichever version they get), the knack's own lines, and
--the version's roll riders.
function EncounterScript.VersionRiders(option, version)
    local out = {}
    for _, r in ipairs((option or {}).riders or {}) do
        out[#out + 1] = r
    end
    version = version or option
    if version ~= nil and version.knack ~= nil then
        for _, r in ipairs(((option or {}).roll or {}).riders or {}) do
            if r.effect == "allow" then
                out[#out + 1] = r
            end
        end
        for _, r in ipairs(version.knack.riders or {}) do
            out[#out + 1] = r
        end
    end
    for _, r in ipairs(((version or {}).roll or {}).riders or {}) do
        out[#out + 1] = r
    end
    return out
end

--Every effect list an option can apply: each tier of its roll, its free
--rules, and the same for each knack. For reference checks and the icons.
--`includeCritical` false leaves out the critical tier (the icons: the
--critical is kept secret until it is rolled).
function EncounterScript.OptionEffectLists(option, includeKnacks, includeCritical)
    local lists = {}
    local function AddVersion(v)
        if v.roll ~= nil then
            for t in ipairs(v.roll.tiers or {}) do
                if t <= 3 or includeCritical ~= false then
                    lists[#lists + 1] = v.roll.effects[t] or {}
                end
            end
        end
        if v.free ~= nil then
            lists[#lists + 1] = v.free.effects or {}
        end
    end
    AddVersion(option or {})
    if includeKnacks ~= false then
        for _, k in ipairs((option or {}).knacks or {}) do
            AddVersion(k)
        end
    end
    return lists
end

--Post-parse checks for an option's free rules and knacks. A knack with
--neither a roll nor rules can never be used (OptionKnackUsable skips it).
function EncounterScript.CheckOptionKnacks(o, warn)
    --knackText is nil for the option itself.
    local function CheckRiders(holder, knackText)
        if holder.roll ~= nil then
            return
        end
        for _, r in ipairs(holder.riders or {}) do
            if r.effect ~= "allow" then
                local rider = EncounterScript.RiderLabel(r.effect, r.round)
                if knackText ~= nil then
                    warn(r.line or o.line, "%s", T("author.script.knack_rider_without_roll", { knack = knackText, rider = rider }))
                else
                    warn(r.line or o.line, "%s", T("author.script.option_rider_without_roll", { option = o.name, rider = rider }))
                end
            end
        end
    end
    CheckRiders(o, nil)
    for _, k in ipairs(o.knacks or {}) do
        if k.roll == nil and k.free == nil then
            warn(k.line, "%s", T("author.script.knack_no_rules", { knack = k.requirementText, option = o.name }))
        end
        CheckRiders(k, k.requirementText)
    end
end

--Can a knack be used at all (it has a roll or rules)?
function EncounterScript.KnackUsable(k)
    return k ~= nil and (k.roll ~= nil or k.free ~= nil)
end

--Can this option be taken at all (a roll, free rules, or a delve)?
function EncounterScript.OptionTakeable(option)
    return option ~= nil and (option.roll ~= nil or option.free ~= nil or option.delve ~= nil)
end

--The listed skill the hero making the test rolls with: the first they are
--trained in, or nil.
--  listed        the roll's skill ids, in order
--  mainTrained   { [skillid] = true } the hero making the test is trained in
function EncounterScript.MainTestSkill(listed, mainTrained)
    for _, id in ipairs(listed or {}) do
        if (mainTrained or {})[id] then
            return id
        end
    end
    return nil
end

--Split a tier line on its first "=>" into (teaser, fullText). A line with
--no "=>" returns (nil, line). Both halves are trimmed; an empty teaser is
--returned as "" so the caller can warn.
function EncounterScript.SplitTeaser(tierText)
    local teaser, fullText = string.match(tierText or "", "^(.-)=>(.*)$")
    if teaser == nil then
        return nil, trim(tierText or "")
    end
    return trim(teaser), trim(fullText)
end

--The critical tier a test gets when its author wrote only three: tier 3's
--full text and an additional hero token for the party.
function EncounterScript.AutoCriticalText(tier3Text)
    local text = trim(tier3Text or "")
    if text == "" then
        return EncounterScript.AUTO_CRITICAL_BONUS
    end
    if string.match(text, "[%.,;!%?]$") == nil then
        text = text .. "."
    end
    return text .. " " .. EncounterScript.AUTO_CRITICAL_BONUS
end

EncounterScript.AUTO_CRITICAL_BONUS = "The party gains an additional hero token."

--What a tier row should read for a viewer: the full text when the tier has
--landed (or has no teaser), the teaser otherwise. With `heroName`, "PC"
--reads as the hero taking the test, as it does in scenes, and the pronoun
--tokens use `pronouns` (the sheet's Pronouns text).
function EncounterScript.TierDisplayText(roll, t, landed, heroName, pronouns)
    local teaser = roll.teasers ~= nil and roll.teasers[t] or nil
    local text
    if landed or teaser == nil then
        text = EncounterScript.VisibleText(roll.tiers[t])
        --a tier that raises a Secret track says so, even when the rest of
        --it is hidden.
        local effects = roll.effects ~= nil and roll.effects[t] or EncounterScript.ParseEffects(roll.tiers[t])
        local secret = EncounterScript.SecretResultLine(effects)
        if secret ~= nil then
            if text == "" then
                text = secret
            elseif string.find(text, "[%.!%?]$") then
                text = text .. " " .. secret
            else
                text = text .. ". " .. secret
            end
        end
    else
        text = EncounterScript.VisibleText(teaser)
    end
    return EncounterScript.SubstitutePC(text, heroName, pronouns)
end

--Parse a tier line (or a Consequence: line) into its effects, each with
--the position of the clause it came from: { from, to, effect }. A clause
--the author wrapped in "{...}" comes back with effect.hidden = true: it
--is applied like any other, but nothing shows it to a player.
function EncounterScript.ParseEffectSpans(text)
    local result = {}
    for _, span in ipairs(SplitClauseSpans(text or "")) do
        local effect = ParseClause(span.text)
        if span.hidden then
            effect.hidden = true
        end
        --the punctuation this clause ended on, so a run of prose clauses
        --can be shown as the one sentence it was written as.
        effect.sep = span.sep
        result[#result + 1] = { from = span.from, to = span.to, effect = effect }
    end
    return result
end

--A "# Negotiation: <Name>" beat. Heroes pick authored arguments, each secretly
--tagged to a motivation, a pitfall or nothing, and NegotiationRules resolves
--them. Everything here is pure: the runtime lives in EncounterNegotiation.
--The six offers, indexed by interest + 1 like NegotiationRules.offerLabels.
EncounterScript.NEGOTIATION_OFFERS = { "no, and", "no", "no, but", "yes, but", "yes", "yes, and" }
EncounterScript.NEGOTIATION_ATTITUDES = {
    hostile = true, suspicious = true, neutral = true, open = true, friendly = true, trusting = true,
}
EncounterScript.NEGOTIATION_PRONOUNS = { he = true, she = true, they = true, it = true }
EncounterScript.NEGOTIATION_RENOWN = { unknown = true, famous = true, infamous = true }
EncounterScript.NEGOTIATION_RENOWN_SKILLS = {
    famous = { "flirt", "lead", "persuade" },
    infamous = { "brag", "interrogate", "intimidate" },
}

function EncounterScript.NewNegotiationBeat(beat, name)
    beat.name = name
    beat.intro = ""
    beat.playedBy = ""
    beat.pronouns = "they"
    beat.attitude = "suspicious"
    beat.language = ""
    beat.impression = 1
    beat.renown = "unknown"
    beat.want = ""
    beat.opening = ""
    beat.traits = {}
    beat.arguments = {}
    beat.offers = {}
    beat.fieldLines = {}
end

--Interest (0..5) of an "## Offer:" heading, or nil. "Yes, but...", "Yes but"
--and "yes, but" are the same offer.
function EncounterScript.NegotiationOfferInterest(title)
    local key = lower(trim(string.gsub(title, "%.+%s*$", "")))
    key = string.gsub(key, "%s+", " ")
    key = string.gsub(key, "(%a) but$", "%1, but")
    key = string.gsub(key, "(%a) and$", "%1, and")
    for i, name in ipairs(EncounterScript.NEGOTIATION_OFFERS) do
        if name == key then
            return i - 1
        end
    end
    return nil
end

--A "## ..." heading in a negotiation. Returns what the lines below it belong
--to, or nil for the beat itself.
function EncounterScript.StartNegotiationSection(beat, title, line, warn)
    local kind, name = string.match(title, "^([%a]+):%s*(.+)$")
    kind = kind ~= nil and lower(kind) or nil
    name = name ~= nil and trim(name) or nil
    if kind == "motivation" or kind == "pitfall" then
        local trait = { kind = kind, name = name, line = line, clue = "", start = "hidden", fieldLines = {},
            id = string.format("t%d-%s", #beat.traits + 1, Slug(name)) }
        beat.traits[#beat.traits + 1] = trait
        return trait
    elseif kind == "argument" then
        local argument = { name = name, line = line, kind = "neutral", say = "", lands = "", fallsShort = "",
            backfires = "", riders = {}, fieldLines = {}, id = string.format("a%d-%s", #beat.arguments + 1, Slug(name)) }
        beat.arguments[#beat.arguments + 1] = argument
        return argument
    elseif kind == "offer" then
        local interest = EncounterScript.NegotiationOfferInterest(name)
        if interest == nil then
            warn(line, "%s", T("author.script.negotiation.unknown_offer", { offer = name }))
            return nil
        end
        local offer = { interest = interest, name = name, line = line, text = "", effects = {}, textLines = {}, ruleLines = {} }
        if beat.offers[interest + 1] ~= nil then
            warn(line, "%s", T("author.script.negotiation.second_offer", { offer = name }))
        else
            beat.offers[interest + 1] = offer
        end
        return offer
    end
    warn(line, "%s", T("author.script.negotiation.unknown_section", { title = title }))
    return nil
end

local function ReadNegotiationBeatField(beat, label, rest, line, warn)
    if label == "played by" then
        beat.playedBy = rest
    elseif label == "pronouns" then
        if EncounterScript.NEGOTIATION_PRONOUNS[lower(rest)] then
            beat.pronouns = lower(rest)
        else
            warn(line, "%s", T("author.script.negotiation.bad_pronouns", { value = rest }))
        end
    elseif label == "attitude" then
        if EncounterScript.NEGOTIATION_ATTITUDES[lower(rest)] then
            beat.attitude = lower(rest)
        else
            warn(line, "%s", T("author.script.negotiation.bad_attitude", { value = rest }))
        end
    elseif label == "language" then
        beat.language = rest
    elseif label == "impression" then
        local n = tonumber(rest)
        if n ~= nil and n >= 1 and n == math.floor(n) then
            beat.impression = n
        else
            warn(line, "%s", T("author.script.negotiation.bad_impression", { value = rest }))
        end
    elseif label == "renown" then
        if EncounterScript.NEGOTIATION_RENOWN[lower(rest)] then
            beat.renown = lower(rest)
        else
            warn(line, "%s", T("author.script.negotiation.bad_renown", { value = rest }))
        end
    elseif label == "want" then
        beat.want = rest
    elseif label == "opening" then
        beat.opening = rest
    else
        return false
    end
    return true
end

local function ReadNegotiationTraitField(trait, label, rest, line, warn)
    if label == "clue" then
        trait.clue = rest
    elseif label == "start" then
        local unlock = string.match(rest, "^[Uu]nlocked by%s+(.+)$")
        if lower(rest) == "hidden" or lower(rest) == "known" then
            trait.start = lower(rest)
        elseif unlock ~= nil then
            trait.start = "unlock"
            trait.unlock = trim(unlock)
        else
            warn(line, "%s", T("author.script.negotiation.bad_start", { value = rest }))
        end
    else
        return false
    end
    return true
end

local function ReadNegotiationArgumentField(argument, label, rest)
    if label == "appeals" then
        argument.appeals = rest
    elseif label == "pc" then
        argument.say = rest
    elseif label == "lands" then
        argument.lands = rest
    elseif label == "falls short" then
        argument.fallsShort = rest
    elseif label == "backfires" or label == "fails" then
        argument.backfires = rest
    else
        return false
    end
    return true
end

--One paragraph of a negotiation. `target` is what StartNegotiationSection
--returned, or nil above the first "##". Each field's line goes in the holder's
--`fieldLines` under its lower-case label, for the builder.
function EncounterScript.ReadNegotiationParagraph(beat, target, text, firstLine, warn)
    local index = firstLine - 1
    for _, raw in ipairs(EncounterScript.SplitLines(text)) do
        index = index + 1
        local l = trim(raw)
        local label, rest = string.match(l, "^([%a][%a ]*):%s*(.*)$")
        local key = label ~= nil and lower(trim(label)) or nil
        local read = false
        local gotoTarget = EncounterScript.ParseGotoLine(l)
        if gotoTarget ~= nil then
            --"Go to: The Fight" as plain text (not a "|" rule) is where the whole
            --negotiation leads, even inside an Offer section; one offer's own
            --exit needs "|Go to:".
            EncounterScript.SetGotoTarget(beat, "exit", gotoTarget, index, warn)
            read = true
        elseif target == nil then
            read = key ~= nil and ReadNegotiationBeatField(beat, key, trim(rest), index, warn)
            if read and key ~= nil then
                beat.fieldLines[key] = index
            elseif l ~= "" then
                beat.intro = cond(beat.intro == "", l, beat.intro .. "\n" .. l)
                read = true
            end
        elseif target.interest ~= nil then
            target.text = cond(target.text == "", l, target.text .. "\n" .. l)
            read = true
        elseif target.kind == "motivation" or target.kind == "pitfall" then
            read = key ~= nil and ReadNegotiationTraitField(target, key, trim(rest), index, warn)
        else
            read = key ~= nil and ReadNegotiationArgumentField(target, key, trim(rest))
        end
        if read and gotoTarget == nil and target ~= nil and target.fieldLines ~= nil then
            target.fieldLines[cond(key == "fails", "backfires", key)] = index
        end
        if not read and l ~= "" then
            warn(index, "%s", T("author.script.negotiation.unknown_line", { line = l }))
        end
    end
    if target ~= nil and target.textLines ~= nil then
        target.textLines[#target.textLines + 1] = { firstLine, index }
    end
end

--A "|" line of a negotiation: an argument's test and riders, an offer's rules.
function EncounterScript.ReadNegotiationRuleLine(target, line, index, warn)
    local body = trim(string.gsub(string.match(line, "^|(.*)$") or "", "|%s*$", ""))
    if target ~= nil and target.interest ~= nil then
        target.ruleLines[#target.ruleLines + 1] = index
        --"|Go to: Conclusion" under an offer: where taking that deal leads.
        local gotoTarget = EncounterScript.ParseGotoLine(body)
        if gotoTarget ~= nil then
            EncounterScript.SetGotoTarget(target, "exit", gotoTarget, index, warn)
            return
        end
        if body ~= "" then
            for _, effect in ipairs(EncounterScript.ParseEffects(body)) do
                if effect.unrecognized then
                    warn(index, "unrecognized effect '%s' (shown as text only)", effect.text)
                end
                target.effects[#target.effects + 1] = effect
            end
        end
        return
    end
    if target == nil or target.riders == nil then
        warn(index, "%s", T("author.script.negotiation.rule_outside_argument", { rule = body }))
        return
    end
    local effect, requirementText, round = EncounterScript.ParseRiderLine(trim(line))
    if effect ~= nil then
        if requirementText == "" then
            warn(index, "%s", T("author.script.rider_no_requirement", { rider = trim(line) }))
            return
        end
        local requirement = EncounterScript.ParseRequirement(requirementText)
        for _, problem in ipairs(EncounterScript.RequirementProblems(requirement)) do
            warn(index, "%s", problem)
        end
        target.riders[#target.riders + 1] = { effect = effect, text = requirementText, requirement = requirement, round = round, line = index }
        if target.roll ~= nil then
            target.roll.lastLine = index
        end
        return
    end
    local name, attr = string.match(body, "^([^|:]+):%s*([^|]+)$")
    if name ~= nil and EncounterScript.IsRollHeaderAttr(attr) then
        target.roll = { name = trim(name), attr = trim(attr), line = index, lastLine = index }
        return
    end
    warn(index, "%s", T("author.script.negotiation.bad_rule", { rule = body }))
end

--Ties each argument to its trait, once the whole beat has been read. A pitfall
--argument needs no test: the rules fail it whatever is rolled.
function EncounterScript.FinishNegotiation(beat, warn)
    if beat.name == "" then
        warn(beat.line, "%s", T("author.script.negotiation.no_name"))
    end
    if #beat.arguments == 0 then
        warn(beat.line, "%s", T("author.script.negotiation.no_arguments", { npc = beat.name }))
    end
    local byKey = {}
    for _, trait in ipairs(beat.traits) do
        byKey[EncounterScript.MatchKey(trait.name)] = trait
    end
    for _, argument in ipairs(beat.arguments) do
        local appeals = argument.appeals
        if appeals == nil or appeals == "" then
            warn(argument.line, "%s", T("author.script.negotiation.no_appeals", { argument = argument.name }))
        elseif lower(appeals) ~= "nothing" and lower(appeals) ~= "neutral" then
            local trait = byKey[EncounterScript.MatchKey(appeals)]
            if trait == nil then
                warn(argument.line, "%s", T("author.script.negotiation.unknown_appeals", { argument = argument.name, appeals = appeals }))
            else
                argument.kind = trait.kind
                argument.traitId = trait.id
            end
        end
        if argument.roll == nil and argument.kind ~= "pitfall" then
            warn(argument.line, "%s", T("author.script.negotiation.no_test", { argument = argument.name }))
        end
        --the book's Renown rule, as an ordinary rider: a hero whose Renown
        --reaches the NPC's Impression has an edge on arguments of the right
        --kind, even without the skill.
        local skills = EncounterScript.NEGOTIATION_RENOWN_SKILLS[beat.renown]
        if skills ~= nil and argument.roll ~= nil then
            local attr = lower(argument.roll.attr)
            for _, skill in ipairs(skills) do
                if string.find(attr, skill, 1, true) ~= nil then
                    local text = string.format("your Renown is %d or higher", beat.impression)
                    argument.riders[#argument.riders + 1] = { effect = "edge", text = text, requirement = EncounterScript.ParseRequirement(text), line = argument.line, renown = true }
                    break
                end
            end
        end
    end
end

--Call fn(effects) for every list of effects a script can apply.
function EncounterScript.EachEffectList(parse, fn)
    for _, b in ipairs(parse.beats or {}) do
        for _, sec in ipairs(b.sections or {}) do
            for _, o in ipairs(sec.options or {}) do
                for _, effects in ipairs(EncounterScript.OptionEffectLists(o)) do
                    fn(effects)
                end
            end
        end
        for _, e in ipairs(EncounterScript.MontageEntries(b)) do
            if e.consequence ~= nil then
                fn(e.consequence.effects or {})
            end
            for _, o in ipairs(e.options or {}) do
                for _, effects in ipairs(EncounterScript.OptionEffectLists(o)) do
                    fn(effects)
                end
            end
        end
        for i = 1, #EncounterScript.NEGOTIATION_OFFERS do
            local offer = (b.offers or {})[i]
            if offer ~= nil then
                fn(offer.effects)
            end
        end
    end
end

--What a "You uncover <label>" anywhere in the script can unlock.
function EncounterScript.UncoverKeys(parse)
    local keys = {}
    EncounterScript.EachEffectList(parse, function(effects)
        for _, effect in ipairs(effects) do
            if effect.kind == "uncover" then
                keys[effect.key] = true
            end
        end
    end)
    return keys
end

--What the validator says about a negotiation beat: the problems that make it
--play badly rather than fail to parse. The simulation in the plan is why clues
--matter: a party that knows nothing reaches a "Yes" about one time in five.
--With `parse`, also checks each "Start: Unlocked by" has something to unlock it.
function EncounterScript.NegotiationProblems(beat, parse)
    local problems = {}
    local argued, motivations = {}, 0
    for _, argument in ipairs(beat.arguments) do
        if argument.traitId ~= nil then
            argued[argument.traitId] = true
        end
        --the hero speaks every argument on the stage, so each needs its words.
        if (argument.say or "") == "" then
            problems[#problems + 1] = T("author.validator.negotiation.no_pc", { argument = argument.name })
        end
    end
    for _, trait in ipairs(beat.traits) do
        if trait.kind == "motivation" then
            motivations = motivations + 1
        end
        if not argued[trait.id] then
            problems[#problems + 1] = T("author.validator.negotiation.no_argument", { trait = trait.name })
        end
        if trait.clue == "" and trait.start == "hidden" then
            problems[#problems + 1] = T("author.validator.negotiation.no_clue", { trait = trait.name })
        end
        if parse ~= nil and trait.start == "unlock" and not EncounterScript.UncoverKeys(parse)[EncounterScript.MatchKey(trait.unlock)] then
            problems[#problems + 1] = T("author.validator.negotiation.no_uncover", { trait = trait.name, label = trait.unlock })
        end
    end
    if motivations < 2 then
        problems[#problems + 1] = T("author.validator.negotiation.few_motivations")
    end
    if beat.opening == "" then
        problems[#problems + 1] = T("author.validator.negotiation.no_opening")
    end
    for i, name in ipairs(EncounterScript.NEGOTIATION_OFFERS) do
        if beat.offers[i] == nil then
            problems[#problems + 1] = T("author.validator.negotiation.no_offer", { offer = name })
        end
    end
    return problems
end

--Parse a tier line (or a Consequence: line) into its effects.
function EncounterScript.ParseEffects(text)
    local result = {}
    for _, span in ipairs(EncounterScript.ParseEffectSpans(text)) do
        result[#result + 1] = span.effect
    end
    return result
end

--Does this parsed clause actually DO anything? "narrative" is both the
--flavour the grammar recognizes as flavour ("you fail the test") and
--everything it did not understand at all; every other kind changes the
--game state.
function EncounterScript.EffectIsMechanical(effect)
    return effect ~= nil and effect.kind ~= "narrative"
end

--Wrap every mechanically recognized clause of a line in open ... close,
--leaving the flavour, the punctuation and anything the grammar did not
--understand exactly as written. The caller supplies the tags (the stage
--passes rich-text colour tags), so this stays engine-free and testable.
function EncounterScript.MarkupRules(text, open, close)
    --hidden clauses are gone before anything is highlighted, so the
    --offsets below index the text the player actually sees.
    text = EncounterScript.VisibleText(text or "")
    if open == nil or open == "" then
        return text
    end
    close = close or ""
    local out = {}
    local copied = 1
    for _, span in ipairs(EncounterScript.ParseEffectSpans(text)) do
        if EncounterScript.EffectIsMechanical(span.effect) then
            out[#out + 1] = string.sub(text, copied, span.from - 1)
            out[#out + 1] = open
            out[#out + 1] = string.sub(text, span.from, span.to)
            out[#out + 1] = close
            copied = span.to + 1
        end
    end
    if copied == 1 then
        return text
    end
    out[#out + 1] = string.sub(text, copied)
    return table.concat(out)
end

--- power roll attr ---------------------------------------------------------

--"Presence (Empathize, Lie, Flirt)" -> characteristics set + skills list.
--attributesInfo: { [attrid] = { description = "Presence", ... } }
--skillOptions:   { { id = skillid, text = "Empathize" }, ... }
--The same substring rule PowerRollDisplay's press handler uses, so a
--script rolls exactly what the journal's own power-roll link would.
function EncounterScript.ParseAttr(attr, attributesInfo, skillOptions)
    local text = lower(attr or "")
    local characteristics = {}
    for attrid, info in pairs(attributesInfo or {}) do
        local desc = info.description
        if type(desc) == "string" and desc ~= "" and string.find(text, lower(desc), 1, true) ~= nil then
            characteristics[attrid] = true
        end
    end
    local skills = {}
    for _, skillInfo in ipairs(skillOptions or {}) do
        local name = skillInfo.text
        if type(name) == "string" and name ~= "" and string.find(text, lower(name), 1, true) ~= nil then
            skills[#skills + 1] = skillInfo.id
        end
    end
    return characteristics, skills
end

--- party-size scaling -------------------------------------------------------

--A "3-5 Players: -1 Opportunity, -1 Threat" line under a "## Round N"
--heading: at that party size the round drops that many of each kind, drawn
--at random from the entries the round introduces (see ChooseRemovedEntries).
--The range may be "3", "3-5" or "3+", and "Players" may be "Heroes".
--Returns { min, max = nil when open-ended,
--          removals = { opportunity = 1, threat = 1 }, text } or nil.
function EncounterScript.ParseScalingDirective(text)
    local original = trim(text or "")
    local lc = string.gsub(lower(original), "%.$", "")
    local range, word, rest = string.match(lc, "^([%d][%d%s%-+]*)%s+(%a+)%s*:%s*(.+)$")
    if range == nil then
        return nil
    end
    if word ~= "players" and word ~= "player" and word ~= "heroes" and word ~= "hero" then
        return nil
    end
    range = trim(range)
    local min, max
    local lo, hi = string.match(range, "^(%d+)%s*%-%s*(%d+)$")
    if lo ~= nil then
        min, max = tonumber(lo), tonumber(hi)
    elseif string.match(range, "^%d+%+$") then
        min = tonumber(string.match(range, "^(%d+)%+$"))
    elseif string.match(range, "^%d+$") then
        min, max = tonumber(range), tonumber(range)
    else
        return nil
    end
    if min == nil or (max ~= nil and max < min) then
        return nil
    end

    local removals = {}
    local any = false
    for clause in string.gmatch(rest, "[^,;]+") do
        clause = trim(clause)
        if clause ~= "" then
            --"-1 opportunity"; a bare "1 opportunity" means the same thing,
            --and nothing is ever ADDED by a directive.
            local sign, qtyWord, kind = string.match(clause, "^([%-+]?)%s*(%S+)%s+(%a+)$")
            if kind == nil or sign == "+" then
                return nil
            end
            local qty = EncounterScript.ParseQuantity(qtyWord)
            if qty == nil or qty < 0 then
                return nil
            end
            kind = string.gsub(kind, "ies$", "y")
            kind = string.gsub(kind, "s$", "")
            if kind ~= "opportunity" and kind ~= "threat" then
                return nil
            end
            removals[kind] = (removals[kind] or 0) + qty
            any = true
        end
    end
    if not any then
        return nil
    end
    return { min = min, max = max, removals = removals, text = original }
end

--Does this line LOOK like a party-size directive? A typo'd one then warns
--instead of quietly becoming montage intro prose.
function EncounterScript.IsScalingDirectiveLine(text)
    local lc = lower(trim(text or ""))
    return string.match(lc, "^%d[%d%s%-+]*%s+players?%s*:") ~= nil
        or string.match(lc, "^%d[%d%s%-+]*%s+heroe?s?%s*:") ~= nil
end

--How many entries of each kind a round drops for a party of `partySize`.
--Every directive whose range covers the size applies, cumulatively.
function EncounterScript.ScalingRemovals(round, partySize)
    local removals = {}
    partySize = tonumber(partySize) or 0
    for _, d in ipairs((round and round.scaling) or {}) do
        if partySize >= d.min and (d.max == nil or partySize <= d.max) then
            for kind, n in pairs(d.removals) do
                removals[kind] = (removals[kind] or 0) + n
            end
        end
    end
    return removals
end

--Does any round of this montage carry a party-size directive?
function EncounterScript.HasScaling(beat)
    for _, r in ipairs((beat and beat.rounds) or {}) do
        if #(r.scaling or {}) > 0 then
            return true
        end
    end
    return false
end

--Does the round that introduces this entry carry a party-size directive?
--Such a round shows nothing at all until the removals have been rolled: a
--card that is about to be removed must never appear.
function EncounterScript.RoundHasScaling(beat, roundNumber)
    for _, r in ipairs((beat and beat.rounds) or {}) do
        if r.number == roundNumber and #(r.scaling or {}) > 0 then
            return true
        end
    end
    return false
end

--- narrative sections ---------------------------------------------------------
--
--A "# Narrative" beat (kind "narrative", gauntlet = true) is read as a list
--of "## <Name>" sections in the shape of montage entries (options with power
--rolls or rules, riders, knacks, arrival scenes), kept in beat.sections
--(also beat.gauntletSections: the same list). A narrative has no rounds;
--FindEntry finds its sections. The structure was built for the Gauntlet,
--which folded into Narrative on 2026-11-07. The party meets the sections one
--at a time; these helpers decide which comes next. Design: GAUNTLET_PLAN.md
--at the dmhub repo root.

--Where "Go to: End" (or the clause "go to End") sends the party: out of the
--narrative. Never a section id (those all start "s<n>-").
EncounterScript.GAUNTLET_END = "end"

--A Gauntlet's "go to <Section>" clauses wrapped as hidden "{...}" clauses:
--they still route, but the stage and the roll dialog never show players
--where a result leads before it lands (the stage says "Next: ..." then).
function EncounterScript.HideRouteClauses(text)
    text = string.gsub(text or "", "^(%s*)([Gg][Oo]%s+[Tt][Oo]%s+[^%.,;!%?{}]+)", "%1{%2}")
    text = string.gsub(text, "([%.,;!%?]%s*)([Gg][Oo]%s+[Tt][Oo]%s+[^%.,;!%?{}]+)", "%1{%2}")
    return text
end

--Can an entry of this kind hold "### options" with tests, riders, rules
--lines and dice tables? Montage opportunities and threats, delve obstacles,
--and every kind of Gauntlet section (a custom event point's options are
--refused later, in FinishNarrative).
function EncounterScript.IsTestEntryKind(kind)
    return kind == "opportunity" or kind == "threat" or kind == "obstacle"
        or kind == "challenge" or kind == "choice" or kind == "event"
end

--"5+ Players" / "3-4 players" / "6 Players" (a section heading tag) ->
--min, max (max nil = no upper limit), or nil when it is not a party-size tag.
---@param text string
---@return number|nil, number|nil
function EncounterScript.ParsePartySizeTag(text)
    local lc = lower(trim(text or ""))
    local range = string.match(lc, "^(%d[%d%s%-+]*)%s*players?$")
        or string.match(lc, "^(%d[%d%s%-+]*)%s*heroe?s?$")
    if range == nil then
        return nil, nil
    end
    range = trim(range)
    local lo, hi = string.match(range, "^(%d+)%s*%-%s*(%d+)$")
    if lo ~= nil then
        lo, hi = tonumber(lo), tonumber(hi)
        if hi < lo then
            return nil, nil
        end
        return lo, hi
    end
    local plus = string.match(range, "^(%d+)%s*%+$")
    if plus ~= nil then
        return tonumber(plus), nil
    end
    if string.match(range, "^%d+$") then
        return tonumber(range), tonumber(range)
    end
    return nil, nil
end

--"Go to: The Fork" -> "The Fork" ("" when nothing follows the colon), or
--nil when the line is not a Go to line.
---@param line string
---@return string|nil
function EncounterScript.ParseGotoLine(line)
    local rest = string.match(trim(line or ""), "^[Gg][Oo]%s+[Tt][Oo]%s*:%s*(.-)%s*$")
    if rest == nil then
        return nil
    end
    return (string.gsub(rest, "%.$", ""))
end

--Record a "Go to:" target on holder[field] (a beat's, offer's or section's
--exit, or an option's route). The first one counts; warn reports the rest.
function EncounterScript.SetGotoTarget(holder, field, target, lineIndex, warn)
    if target == "" then
        warn(lineIndex, "%s", T("author.script.narrative.goto_empty"))
    elseif holder[field] ~= nil then
        warn(lineIndex, "%s", T("author.script.narrative.goto_twice", { section = holder.name or holder.title or "?" }))
    else
        holder[field] = { name = target, key = EncounterScript.MatchKey(target), line = lineIndex }
    end
end

--The sections of a Gauntlet beat, in document order.
---@return table[]
function EncounterScript.GauntletSections(beat)
    return (beat and beat.gauntlet and beat.gauntletSections) or {}
end

--A section by id, or nil.
function EncounterScript.FindGauntletSection(beat, id)
    for _, s in ipairs(EncounterScript.GauntletSections(beat)) do
        if s.id == id then
            return s
        end
    end
    return nil
end

--Is this section played for a party of `partySize`? A "(5+ Players)" section
--is passed over by a smaller party, as if it were not written.
function EncounterScript.GauntletSectionFits(section, partySize)
    if section == nil then
        return false
    end
    local n = tonumber(partySize) or 0
    if section.minPlayers ~= nil and n < section.minPlayers then
        return false
    end
    if section.maxPlayers ~= nil and n > section.maxPlayers then
        return false
    end
    return true
end

--The section id a list of applied effects routes to: the last "go to"
--clause among them (its resolved targetId), or nil when none routes.
function EncounterScript.GotoTarget(effects)
    local target = nil
    for _, effect in ipairs(effects or {}) do
        if effect.kind == "goto" and effect.targetId ~= nil then
            target = effect.targetId
        end
    end
    return target
end

--Where a section's own exit leads when nothing more specific routes: its
--"Go to:" line, else the next section written.
local function GauntletFallthrough(beat, section)
    if section.exitId ~= nil then
        return section.exitId
    end
    local sections = EncounterScript.GauntletSections(beat)
    for i, s in ipairs(sections) do
        if s == section then
            local nextSection = sections[i + 1]
            return nextSection ~= nil and nextSection.id or EncounterScript.GAUNTLET_END
        end
    end
    return EncounterScript.GAUNTLET_END
end

--Follow `id` until it names a section this party plays: a section too big
--for the party is passed through via its own exit. Returns the section, or
--nil for the end of the Gauntlet. The step limit only guards a script the
--parser already warned about (a loop).
local function GauntletLanding(beat, id, partySize)
    local steps = 0
    while id ~= nil and id ~= EncounterScript.GAUNTLET_END do
        local section = EncounterScript.FindGauntletSection(beat, id)
        if section == nil then
            return nil
        end
        if EncounterScript.GauntletSectionFits(section, partySize) then
            return section
        end
        steps = steps + 1
        if steps > #EncounterScript.GauntletSections(beat) then
            return nil
        end
        id = GauntletFallthrough(beat, section)
    end
    return nil
end

--Does a scene condition test the hero ("PC speaks X", "PC is a Fury", "PC
--chose Y")? Story and tier atoms do not.
local PC_CONDITION_OPS = { speaks = true, skilled = true, has = true, req = true, is = true, chose = true }
local function ConditionUsesPC(node)
    if node == nil then
        return false
    end
    if PC_CONDITION_OPS[node.op] then
        return true
    end
    return ConditionUsesPC(node.a) or ConditionUsesPC(node.b)
end

--A section's arrival scene with every line that needs a hero taken out
--(nobody has stepped up yet): PC speaking or emoting, narration naming PC,
--and any "if" block that tests PC. Each one warns.
local function DropArrivalPC(steps, section, warn)
    local kept = {}
    for _, step in ipairs(steps or {}) do
        local usesPC = false
        local shown = step.text or ""
        if step.kind == "say" then
            usesPC = step.speaker == "PC" or EncounterScript.UsesPC(step.text)
            shown = string.format("%s: %s", tostring(step.speaker), tostring(step.text))
        elseif step.kind == "emote" then
            usesPC = step.name == "PC"
            shown = string.format("PC is %s", tostring(step.emote))
        elseif step.kind == "narrate" then
            usesPC = EncounterScript.UsesPC(step.text)
        elseif step.kind == "if" then
            for _, branch in ipairs(step.branches or {}) do
                if ConditionUsesPC(branch.cond) then
                    usesPC = true
                end
            end
            shown = "if ..."
            if not usesPC then
                for _, branch in ipairs(step.branches or {}) do
                    branch.steps = DropArrivalPC(branch.steps, section, warn)
                end
                if step.elseSteps ~= nil then
                    step.elseSteps = DropArrivalPC(step.elseSteps, section, warn)
                end
            end
        end
        if usesPC then
            warn(step.line or section.line, "%s", T("author.script.narrative.arrival_pc", { section = section.name, text = shown }))
        else
            kept[#kept + 1] = step
        end
    end
    return kept
end

--Post-parse work on a narrative beat, once every line has been read and the
--scenes compiled: give a section with no options its implicit Proceed, settle
--each section's kind, give No Roll options their empty rules, hand out the
--fields narrative code has always read (section `text`, option `effects`),
--resolve every "Go to" to a section id (or GAUNTLET_END), and warn about
--routes that loop, sections never reached, and a section that falls through
--into a detour.
--
--A section's kind: "event" (a custom event point); "challenge" when an
--option (or a knack) has a power roll and no "Choose ...:" marker says
--otherwise -- any hero claims an option and takes it on; else "individual"
--("Choose individually:", one choice per hero) or "choice" (a party vote,
--the default).
function EncounterScript.FinishNarrative(beat, warn)
    local sections = beat.gauntletSections or {}
    if #sections == 0 then
        warn(beat.line, "%s", T("author.script.narrative.no_sections"))
        return
    end

    --does anything in this beat name a section? Only then do duplicate or
    --reserved section names matter.
    local anyRoute = false
    for _, s in ipairs(sections) do
        if s.exit ~= nil then
            anyRoute = true
        end
        for _, o in ipairs(s.options) do
            if o.route ~= nil then
                anyRoute = true
            end
            for _, effects in ipairs(EncounterScript.OptionEffectLists(o, true, true)) do
                for _, effect in ipairs(effects) do
                    if effect.kind == "goto" then
                        anyRoute = true
                    end
                end
            end
        end
    end

    for _, s in ipairs(sections) do
        if s.kind == "event" then
            if #s.options > 0 then
                warn(s.options[1].line or s.line, "%s", T("author.script.narrative.event_options", { section = s.name }))
                s.options = {}
            end
        else
            if #s.options == 0 then
                --text that simply appears: everyone acknowledges it.
                s.options[1] = { name = T("script.narrative.proceed"), line = s.line, text = "", riders = {}, implicit = true }
                s.implicitOption = true
            end
            local hasTest = EncounterScript.GauntletSectionHasTest(s)
            if s.partyResult ~= nil and s.mode ~= "everyone" then
                warn(s.line, "%s", T("author.script.narrative.party_result_not_group", { section = s.name }))
                s.partyResult = nil
            end
            if s.mode == "everyone" then
                --a group test: every hero makes the first option's test. It
                --needs a roll, and has nothing else to choose between.
                local first = s.options[1]
                if first == nil or first.implicit or first.roll == nil then
                    warn(s.line, "%s", T("author.script.narrative.everyone_no_roll", { section = s.name }))
                    s.kind = "choice"
                else
                    s.kind = "group"
                    --the Encounter Builder still lists the dropped ones, so
                    --the author can see they are ignored and delete them.
                    s.ignoredOptions = {}
                    for k = #s.options, 2, -1 do
                        warn(s.options[k].line or s.line, "%s", T("author.script.narrative.everyone_extra_option", { section = s.name, option = s.options[k].name }))
                        table.insert(s.ignoredOptions, 1, table.remove(s.options, k))
                    end
                    if first.roll.interrupted then
                        warn(first.roll.line or s.line, "%s", T("author.script.narrative.everyone_interrupted", { section = s.name }))
                        first.roll.interrupted = nil
                    end
                    if EncounterScript.OptionIsSecret(first) then
                        warn(first.line or s.line, "%s", T("author.script.narrative.everyone_secret", { section = s.name }))
                    end
                    if first.route ~= nil then
                        warn(first.line or s.line, "%s", T("author.script.narrative.everyone_route", { section = s.name }))
                    end
                end
            elseif hasTest and not s.modeExplicit then
                s.kind = "challenge"
            else
                s.kind = cond(s.mode == "individual", "individual", "choice")
                if #s.options > 1 and not s.modeExplicit then
                    warn(s.line, "%s", T("author.script.narrative.no_mode", { section = s.name }))
                end
            end
        end
        s.choose = s.kind == "choice"
        local anyOpen = false
        for _, o in ipairs(s.options) do
            if o.delve ~= nil then
                warn(o.delveLine or o.line, "%s", T("author.script.narrative.delve_option", { option = o.name, delve = o.delve }))
                o.delve = nil
                o.delveLine = nil
            end
            --a vote or an individual choice has no tests.
            if s.kind ~= "challenge" and s.kind ~= "group" then
                if o.roll ~= nil then
                    warn(o.roll.line or o.line, "%s", T("author.script.narrative.vote_roll_ignored", { option = o.name }))
                    --kept for the Encounter Builder, which shows the test is
                    --ignored and still knows where its lines are.
                    o.ignoredRoll = o.roll
                    o.roll = nil
                end
                for _, k in ipairs(o.knacks or {}) do
                    if k.roll ~= nil then
                        warn(k.roll.line or k.line, "%s", T("author.script.narrative.vote_roll_ignored", { option = o.name }))
                        k.roll = nil
                    end
                end
            end
            --an option with no roll and no rules is a No Roll option: taking
            --it costs nothing and does nothing but move the party on.
            if o.roll == nil and o.free == nil then
                o.free = { text = "", effects = {}, line = o.line, lines = {} }
            end
            if not EncounterScript.OptionIsSecret(o) then
                anyOpen = true
            end
            EncounterScript.CheckOptionKnacks(o, warn)
            --"unlock <name>" lets a montage's locked card on; a narrative
            --has none.
            for _, effects in ipairs(EncounterScript.OptionEffectLists(o, true, true)) do
                for _, effect in ipairs(effects) do
                    if effect.kind == "unlock" then
                        warn(o.line or s.line, "%s", T("author.script.narrative.names_montage_test", { clause = effect.text }))
                    elseif effect.kind == "rolltable" and (s.tables or {})[effect.key] == nil then
                        warn(o.line or s.line, "%s", T("author.script.montage.roll_table_unknown", { clause = effect.text, table = effect.name }))
                    end
                end
            end
            --the fields a narrative option has always had: its rules
            --clauses and where their "|" lines sit.
            o.effects = o.free ~= nil and o.free.effects or {}
            o.ruleLines = (o.free ~= nil and #(o.free.lines or {}) > 0) and o.free.lines or nil
        end
        if s.kind ~= "event" and #s.options > 0 and not anyOpen then
            warn(s.line, "%s", T("author.script.narrative.all_secret", { section = s.name }))
        end
        if s.kind == "group" then
            --each hero's own result never moves the party: a group test
            --leaves by the section's exit.
            for _, effects in ipairs(EncounterScript.OptionEffectLists(s.options[1], true, true)) do
                for _, effect in ipairs(effects) do
                    if effect.kind == "goto" then
                        warn(s.options[1].line or s.line, "%s", T("author.script.narrative.everyone_route", { section = s.name }))
                    end
                end
            end
        end
        if s.spotlight then
            if s.kind ~= "challenge" then
                warn(s.line, "%s", T("author.script.narrative.spotlight_not_challenge", { section = s.name }))
                s.spotlight = nil
            elseif s == sections[1] then
                warn(s.line, "%s", T("author.script.narrative.spotlight_first", { section = s.name }))
            end
        end
        for _, o in ipairs(s.options) do
            if o.roll ~= nil and o.roll.interrupted and s.kind ~= "challenge" then
                o.roll.interrupted = nil
            end
        end
        if s.scene ~= nil then
            s.scene = DropArrivalPC(s.scene, s, warn)
        end
        --and the section's: its prose is `text` (story blocks are read
        --from it) as well as `description`.
        s.text = s.description
        s.textLines = s.descriptionLines
    end

    --"Edge on <option>": a standing edge on one of this beat's tests.
    local testOptions = {}
    for _, s in ipairs(sections) do
        for _, o in ipairs(s.options) do
            testOptions[EncounterScript.MatchKey(o.name)] = true
        end
    end
    for _, s in ipairs(sections) do
        for _, o in ipairs(s.options) do
            for _, effects in ipairs(EncounterScript.OptionEffectLists(o, true, true)) do
                for _, effect in ipairs(effects) do
                    if effect.kind == "testmod" and not testOptions[effect.key] then
                        warn(o.line or s.line, "%s", T("author.script.montage.test_mod_unknown_option", { clause = effect.text }))
                    end
                end
            end
        end
    end

    --names -> ids. A custom event point answers to its full heading and to
    --its label alone; the first section of a name wins.
    local byKey = {}
    local endKey = EncounterScript.MatchKey("End")
    for _, s in ipairs(sections) do
        local key = EncounterScript.MatchKey(s.name)
        if key == endKey then
            if anyRoute then
                warn(s.line, "%s", T("author.script.narrative.section_named_end", { section = s.name }))
            end
        elseif byKey[key] ~= nil then
            if anyRoute then
                warn(s.line, "%s", T("author.script.narrative.duplicate_name", { section = s.name }))
            end
        else
            byKey[key] = s
        end
        if s.label ~= nil then
            local labelKey = EncounterScript.MatchKey(s.label)
            if byKey[labelKey] == nil and labelKey ~= endKey then
                byKey[labelKey] = s
            end
        end
    end
    --an automatic critical repeats tier 3's clauses, so the same unknown
    --name can come round twice for one line: record it once.
    local recordedOutside = {}
    local function Resolve(key, name, line)
        if key == endKey then
            return EncounterScript.GAUNTLET_END
        end
        local s = byKey[key]
        if s == nil then
            --not a section here: it may name another beat; Parse checks
            --that once every beat is read.
            local seen = string.format("%s|%s", tostring(line), key)
            if not recordedOutside[seen] then
                recordedOutside[seen] = true
                beat.outsideTargets = beat.outsideTargets or {}
                beat.outsideTargets[#beat.outsideTargets + 1] = { key = key, name = name, line = line }
            end
            return nil
        end
        return s.id
    end
    for _, s in ipairs(sections) do
        if s.exit ~= nil then
            s.exitId = Resolve(s.exit.key, s.exit.name, s.exit.line)
        end
        for _, o in ipairs(s.options) do
            if o.route ~= nil then
                o.routeId = Resolve(o.route.key, o.route.name, o.route.line)
            end
            for _, effects in ipairs(EncounterScript.OptionEffectLists(o, true, true)) do
                for _, effect in ipairs(effects) do
                    if effect.kind == "goto" and effect.targetId == nil then
                        effect.targetId = Resolve(effect.key, effect.name, o.line)
                    end
                end
            end
        end
        for _, tableRoll in pairs(s.tables or {}) do
            for _, row in ipairs(tableRoll.rows or {}) do
                for _, effect in ipairs(row.effects or {}) do
                    if effect.kind == "goto" and effect.targetId == nil then
                        effect.targetId = Resolve(effect.key, effect.name, row.line)
                    end
                end
            end
        end
    end

    --Every route out of each section: tier and table clauses, option lines,
    --and the fall-through (the section's exit, else the next section),
    --which is used unless every option names its own route. A section a
    --small party skips, or an event point with nothing ready, falls through.
    local indexOf = {}
    for i, s in ipairs(sections) do
        indexOf[s.id] = i
    end
    local edges = {}
    for i, s in ipairs(sections) do
        local list = {}
        local function Add(id, how)
            if id ~= nil and id ~= EncounterScript.GAUNTLET_END and indexOf[id] ~= nil then
                list[#list + 1] = { to = indexOf[id], how = how }
            end
        end
        local everyOptionRoutes = #s.options > 0
        for _, o in ipairs(s.options) do
            Add(o.routeId, "option")
            if o.routeId == nil then
                everyOptionRoutes = false
            end
            for _, effects in ipairs(EncounterScript.OptionEffectLists(o, true, true)) do
                for _, effect in ipairs(effects) do
                    if effect.kind == "goto" then
                        Add(effect.targetId, "clause")
                    end
                end
            end
        end
        for _, tableRoll in pairs(s.tables or {}) do
            for _, row in ipairs(tableRoll.rows or {}) do
                for _, effect in ipairs(row.effects or {}) do
                    if effect.kind == "goto" then
                        Add(effect.targetId, "clause")
                    end
                end
            end
        end
        local fallthroughUsed = not everyOptionRoutes or s.minPlayers ~= nil or s.maxPlayers ~= nil
        if fallthroughUsed then
            if s.exitId ~= nil then
                Add(s.exitId, "exit")
            elseif sections[i + 1] ~= nil then
                list[#list + 1] = { to = i + 1, how = "next" }
            end
        end
        edges[i] = list
    end

    --loops: a depth-first walk; an edge back to a section still on the walk
    --closes a loop. Each closing edge is reported once.
    local state = {}
    local stack = {}
    local reported = {}
    local function Visit(i)
        state[i] = "open"
        stack[#stack + 1] = i
        for _, e in ipairs(edges[i]) do
            if state[e.to] == "open" then
                local key = string.format("%d>%d", i, e.to)
                if not reported[key] then
                    reported[key] = true
                    local names = {}
                    local from = 1
                    for k, idx in ipairs(stack) do
                        if idx == e.to then
                            from = k
                        end
                    end
                    for k = from, #stack do
                        names[#names + 1] = sections[stack[k]].name
                    end
                    names[#names + 1] = sections[e.to].name
                    warn(sections[i].line, "%s", T("author.script.narrative.loop", { path = table.concat(names, " -> ") }))
                end
            elseif state[e.to] == nil then
                Visit(e.to)
            end
        end
        stack[#stack] = nil
        state[i] = "done"
    end
    for i = 1, #sections do
        if state[i] == nil then
            Visit(i)
        end
    end

    --reachable from the first section, whatever the party size.
    local reached = { [1] = true }
    local queue = { 1 }
    local head = 1
    while head <= #queue do
        local i = queue[head]
        head = head + 1
        for _, e in ipairs(edges[i]) do
            if not reached[e.to] then
                reached[e.to] = true
                queue[#queue + 1] = e.to
            end
        end
    end
    for i, s in ipairs(sections) do
        if not reached[i] then
            warn(s.line, "%s", T("author.script.narrative.unreachable", { section = s.name }))
        end
        for _, e in ipairs(edges[i]) do
            if e.how == "next" and sections[e.to].detour then
                warn(s.line, "%s", T("author.script.narrative.falls_into_detour", { from = s.name, section = sections[e.to].name }))
            end
        end
    end
end

--Does taking this section mean a roll? A challenge with at least one test
--option (a No Roll option may still be taken instead).
function EncounterScript.GauntletSectionHasTest(section)
    for _, o in ipairs((section or {}).options or {}) do
        if o.roll ~= nil then
            return true
        end
        for _, k in ipairs(o.knacks or {}) do
            if k.roll ~= nil then
                return true
            end
        end
    end
    return false
end

--Every way through a Gauntlet for a party of `partySize`, for authors:
--{ { sections = { section, ... }, tests = n }, ... }, `tests` counting the
--sections on the route that may need a roll. Branches come from every
--option's own route and every "go to" in any of its results, so a route is
--a way the party CAN go, not one it must. At most `limit` routes (default
--50); the second result is true when there were more. A loop (which the
--parser already warns about) ends its route.
function EncounterScript.GauntletRoutes(beat, partySize, limit)
    limit = limit or 50
    local routes, truncated = {}, false

    --the distinct places the party can go from `section`; false is the end.
    local function Successors(section)
        local seen, list = {}, {}
        local function Add(nextSection)
            local key = nextSection ~= nil and nextSection.id or EncounterScript.GAUNTLET_END
            if not seen[key] then
                seen[key] = true
                list[#list + 1] = nextSection or false
            end
        end
        --a group test (every hero rolls) always leaves by its own exit.
        if #(section.options or {}) == 0 or section.kind == "group" then
            Add(EncounterScript.GauntletNext(beat, section, nil, nil, partySize))
            return list
        end
        for _, o in ipairs(section.options or {}) do
            local lists = EncounterScript.OptionEffectLists(o, true, true)
            if #lists == 0 then
                Add(EncounterScript.GauntletNext(beat, section, o, nil, partySize))
            end
            for _, effects in ipairs(lists) do
                Add(EncounterScript.GauntletNext(beat, section, o, EncounterScript.GotoTarget(effects), partySize))
            end
        end
        return list
    end

    local function Walk(section, path, onPath, tests)
        if #routes >= limit then
            truncated = true
            return
        end
        if section == nil or onPath[section.id] then
            routes[#routes + 1] = { sections = path, tests = tests }
            return
        end
        local nextPath = {}
        for i, s in ipairs(path) do
            nextPath[i] = s
        end
        nextPath[#nextPath + 1] = section
        local nextOnPath = {}
        for id in pairs(onPath) do
            nextOnPath[id] = true
        end
        nextOnPath[section.id] = true
        local nextTests = tests + cond(EncounterScript.GauntletSectionHasTest(section), 1, 0)
        for _, nextSection in ipairs(Successors(section)) do
            Walk(nextSection or nil, nextPath, nextOnPath, nextTests)
        end
    end

    Walk(EncounterScript.GauntletFirst(beat, partySize), {}, {}, 0)
    return routes, truncated
end

--The first section this party plays (nil: none at all).
function EncounterScript.GauntletFirst(beat, partySize)
    local first = EncounterScript.GauntletSections(beat)[1]
    if first == nil then
        return nil
    end
    return GauntletLanding(beat, first.id, partySize)
end

--The section the party goes to after `section`, or nil when the Gauntlet is
--over. First that is set: `tierTarget` (a "go to" clause in the result that
--landed, see GotoTarget), the taken option's "Go to:" line, the section's
--own "Go to:" line, the next section written. `option` is nil for a section
--with nothing taken (a custom event point with no event ready).
function EncounterScript.GauntletNext(beat, section, option, tierTarget, partySize)
    if section == nil then
        return nil
    end
    local target = tierTarget
    if target == nil and option ~= nil then
        target = option.routeId
    end
    if target == nil then
        target = GauntletFallthrough(beat, section)
    end
    return GauntletLanding(beat, target, partySize)
end

--Does the party leave the narrative after `section` resolved with `option`
--(nil: nothing taken) and the landed `effects`? Checks the same steps as
--GauntletNext, in the same order; a step naming another beat, Conclusion or
--Defeat ends the narrative there. Returns that "Go to:" as { key, name },
--or nil when play stays inside the narrative.
function EncounterScript.GauntletLeave(beat, section, option, effects)
    if beat == nil or section == nil or beat.leavesTo == nil then
        return nil
    end
    local lastGoto = nil
    for _, effect in ipairs(effects or {}) do
        if effect.kind == "goto" and (effect.targetId ~= nil or beat.leavesTo[effect.key]) then
            lastGoto = effect
        end
    end
    if lastGoto ~= nil then
        if lastGoto.targetId ~= nil then
            return nil
        end
        return { key = lastGoto.key, name = lastGoto.name }
    end
    if option ~= nil and option.routeId ~= nil then
        return nil
    end
    if option ~= nil and option.route ~= nil and beat.leavesTo[option.route.key] then
        return { key = option.route.key, name = option.route.name }
    end
    if section.exitId ~= nil then
        return nil
    end
    if section.exit ~= nil and beat.leavesTo[section.exit.key] then
        return { key = section.exit.key, name = section.exit.name }
    end
    return nil
end

--The entry ids of a montage beat that some "Edge on <option>" result points
--at, as { [entryId] = true }. Party-size scaling and difficulty notches
--never remove these, so an earned edge or bane always has its test to use.
function EncounterScript.EdgeTargetEntries(beat)
    local targets = {}
    for _, e in ipairs(EncounterScript.MontageEntries(beat)) do
        local lists = {}
        for _, o in ipairs(e.options or {}) do
            for _, list in ipairs(EncounterScript.OptionEffectLists(o, true, true)) do
                lists[#lists + 1] = list
            end
        end
        if e.consequence ~= nil then
            lists[#lists + 1] = e.consequence.effects or {}
        end
        for _, list in ipairs(lists) do
            for _, effect in ipairs(list) do
                if effect.kind == "testmod" then
                    targets[effect.key or EncounterScript.MatchKey(effect.name)] = true
                end
            end
        end
    end
    local result = {}
    for _, e in ipairs(EncounterScript.MontageEntries(beat)) do
        for _, o in ipairs(e.options or {}) do
            if targets[EncounterScript.MatchKey(o.name)] then
                result[e.id] = true
            end
        end
    end
    return result
end

--The entry ids a montage beat removes for a party of `partySize`, as
--{ [entryId] = true }. Candidates are only the entries the directive's own
--round INTRODUCES -- never one carried over from an earlier round -- and
--never one whose heading said "(Required)" or that an "Edge on <option>"
--points at (EdgeTargetEntries). A round that asks for more than it has
--drops everything it can.
--`rand(n)` returns an integer in 1..n; math.random by default (the tests
--pass a deterministic one).
function EncounterScript.ChooseRemovedEntries(beat, partySize, rand)
    rand = rand or function(n) return math.random(n) end
    local removed = {}
    local edgeTargets = EncounterScript.EdgeTargetEntries(beat)
    for _, r in ipairs((beat and beat.rounds) or {}) do
        local removals = EncounterScript.ScalingRemovals(r, partySize)
        for _, kind in ipairs({ "opportunity", "threat" }) do
            local count = removals[kind] or 0
            if count > 0 then
                local pool = {}
                for _, e in ipairs(r.entries) do
                    if e.kind == kind and not e.required and not e.locked and not edgeTargets[e.id] then
                        pool[#pool + 1] = e.id
                    end
                end
                for _ = 1, math.min(count, #pool) do
                    local idx = rand(#pool)
                    removed[pool[idx]] = true
                    table.remove(pool, idx)
                end
            end
        end
    end
    return removed
end

--Challenge Mode's extra montage threat (pure; rand as above). The threats
--party-size scaling removed stay removed except one, which comes back: one of
--the earliest round's, at random. When scaling removed no threat, an existing
--one must be vanquished twice instead ("x2"): one of the first round that has
--a threat, at random. Locked threats are never picked. Returns
--{ restore = entryId } or { double = entryId }, or nil when the beat has no
--threat to pick.
--`times` (optional, { [entryId] = n }) is how often each threat must already
--be vanquished: a double then picks among the least-repeated threats, so
--several notches spread "x2" across threats before any reaches "x3".
function EncounterScript.ChooseChallengeThreat(beat, removed, rand, times)
    rand = rand or function(n) return math.random(n) end
    removed = removed or {}
    times = times or {}
    for _, how in ipairs({ "restore", "double" }) do
        for _, r in ipairs((beat and beat.rounds) or {}) do
            local pool = {}
            local fewest = nil
            for _, e in ipairs(r.entries or {}) do
                if e.kind == "threat" and not e.locked and (removed[e.id] == true) == (how == "restore") then
                    local n = tonumber(times[e.id]) or 1
                    if fewest == nil or n < fewest then
                        fewest = n
                        pool = {}
                    end
                    if n == fewest then
                        pool[#pool + 1] = e.id
                    end
                end
            end
            if #pool > 0 then
                return { [how] = pool[rand(#pool)] }
            end
        end
    end
    return nil
end

--A difficulty notch's montage threats (pure; rand as above). Each notch up
--is one Challenge Mode pick (ChooseChallengeThreat): a threat the party-size
--scaling removed comes back, else a threat must be vanquished once more.
--Each notch down removes one more threat, at random, never a Required or
--Locked one and never a round's last. `removed` is the scaling draw and is
--not changed. Returns { removed = {[id]=true}, times = {[id]=n},
--restored = {ids}, dropped = {ids} } -- removed is the draw after the notches.
function EncounterScript.ChooseNotchThreats(beat, removed, notches, rand)
    rand = rand or function(n) return math.random(n) end
    local result = { removed = {}, times = {}, restored = {}, dropped = {} }
    for id, on in pairs(removed or {}) do
        result.removed[id] = on
    end
    notches = math.floor(tonumber(notches) or 0)
    local edgeTargets = EncounterScript.EdgeTargetEntries(beat)
    for _ = 1, math.max(0, notches) do
        local pick = EncounterScript.ChooseChallengeThreat(beat, result.removed, rand, result.times)
        if pick == nil then
            break
        end
        if pick.restore ~= nil then
            result.removed[pick.restore] = nil
            result.restored[#result.restored + 1] = pick.restore
        else
            result.times[pick.double] = (result.times[pick.double] or 1) + 1
        end
    end
    for _ = 1, math.max(0, -notches) do
        local pool = {}
        for _, r in ipairs((beat and beat.rounds) or {}) do
            local left = {}
            for _, e in ipairs(r.entries or {}) do
                if e.kind == "threat" and not result.removed[e.id] then
                    left[#left + 1] = e
                end
            end
            if #left >= 2 then
                for _, e in ipairs(left) do
                    if not e.required and not e.locked and not edgeTargets[e.id] then
                        pool[#pool + 1] = e.id
                    end
                end
            end
        end
        if #pool == 0 then
            break
        end
        local id = pool[rand(#pool)]
        result.removed[id] = true
        result.dropped[#result.dropped + 1] = id
    end
    return result
end

--- the document ------------------------------------------------------------

--- scenes ------------------------------------------------------------------------
--
--A montage entry may carry a SCENE: after a "---" line in the entry's body,
--each line is one step played on the stage when a hero approaches (see
--"Montage scenes" in EncounterOfTheWeek.md). In such an entry an option's
--lines above its power roll play once the option is picked, and its lines
--below the roll play once the roll has landed. Grammar, one step per line:
--  PC: I see a witch!                speech ("PC" is the approaching hero)
--  Witch: (in Hyrallic) Oh spirits   speech in a language
--  Witch (Hag) enters                a character comes on stage; the
--                                    parenthesis names the bestiary monster
--                                    whose portrait is shown
--  Witch exits                       and leaves again
--  Witch is alarmed                  an emote (alert, scared, alarmed, angry),
--  Goblin (scared): Let go!          alone or on a line of speech; it
--                                    plays as the next line appears
--  ??? (offstage): Who goes there?   an off-stage voice: a speaker who
--                                    never enters; their name shows over
--                                    the line, but no portrait comes on
--  if PC speaks Hyrallic then        branches: if / elseif / else / end
--  anything else                     narration
--The compiled scene is a tree of steps; FlattenScene walks it for one hero
--and one roll and returns the lines that actually play.

local SCENE_ENTER_VERBS = { enters = true, appears = true, arrives = true }
local SCENE_EXIT_VERBS = { exits = true, leaves = true, departs = true }
--Emotes a character can show ("Witch is alarmed", "Goblin (scared): ...").
EncounterScript.SCENE_EMOTES = { alert = true, scared = true, alarmed = true, angry = true, pleased = true }

--The named sections of a "# Delve: <Name>" (lowered heading -> key), besides
--its "## Obstacle: ..." entries: the chest (scene + dice table), the scene
--offering to press on, the scenes for walking out and being forced out, and
--(an in-order delve's) the scene for reaching the end.
EncounterScript.DELVE_SECTIONS = {
    ["chest"] = "chest",
    ["continue"] = "continue",
    ["leave"] = "leave",
    ["turn back"] = "leave",
    ["forced out"] = "forced",
    ["end"] = "finish",
    ["finish"] = "finish",
}

--"Witch (Hag) enters" -> "Witch", "Hag"; "Witch enters" -> "Witch", "Witch".
local function ParseEnterLine(line)
    local body, verb = string.match(line, "^(.-)%s+(%a+)[%.!]*$")
    if body == nil or not SCENE_ENTER_VERBS[lower(verb)] then
        return nil
    end
    local name, monster = string.match(body, "^(.-)%s*%(([^()]+)%)$")
    if name == nil then
        name, monster = body, body
    end
    name, monster = trim(name), trim(monster)
    if name == "" or monster == "" or lower(name) == "pc" then
        return nil
    end
    return name, monster
end

local function ParseExitLine(line)
    local name, verb = string.match(line, "^(.-)%s+(%a+)[%.!]*$")
    if name == nil or not SCENE_EXIT_VERBS[lower(verb)] then
        return nil
    end
    return trim(name)
end

--- The story a series carries from part to part --------------------------
--See EncounterOfTheWeek.md, "Carrying the story forward". A series part
--can declare story tracks ("Track: Rite's Progress"), change them with
--clauses, turn its montages into an outcome in "# Results", and read what
--earlier parts left behind in conditions.

--The outcome bars used when "# Results" has no "Outcome:" line. They are
--per hero: the montage score divided by the heroes who began the part.
EncounterScript.DEFAULT_OUTCOME_BARS = { total = 0.5, partial = -0.25 }

--The words that may follow "or" inside a comparison ("2 or more"), so the
--condition parser does not read that "or" as a logical or.
local COMPARE_TAIL_WORDS = { more = true, higher = true, greater = true, less = true, lower = true, fewer = true }

local function ParseNumber(text)
    local s = trim(text or "")
    if string.match(s, "^%-?%d+%.?%d*$") or string.match(s, "^%-?%.%d+$") then
        return tonumber(s)
    end
    local n = EncounterScript.ParseQuantity(s)
    if n ~= nil then
        return n
    end
    return nil
end

--"2 or more" / "at least 2" / "2 or fewer" / "at most 2" / "2" (lowered)
---> { cmp = ">="|"<="|"==", n = number }, or nil.
function EncounterScript.ParseComparison(text)
    local s = trim(lower(text or ""))
    local n = string.match(s, "^at least (%S+)$")
    if n ~= nil and ParseNumber(n) ~= nil then
        return { cmp = ">=", n = ParseNumber(n) }
    end
    n = string.match(s, "^at most (%S+)$")
    if n ~= nil and ParseNumber(n) ~= nil then
        return { cmp = "<=", n = ParseNumber(n) }
    end
    local word
    n, word = string.match(s, "^(%S+) or (%a+)$")
    if n ~= nil and ParseNumber(n) ~= nil then
        if word == "more" or word == "higher" or word == "greater" then
            return { cmp = ">=", n = ParseNumber(n) }
        elseif word == "less" or word == "lower" or word == "fewer" then
            return { cmp = "<=", n = ParseNumber(n) }
        end
        return nil
    end
    if ParseNumber(s) ~= nil then
        return { cmp = "==", n = ParseNumber(s) }
    end
    return nil
end

function EncounterScript.Compare(value, comparison)
    if type(value) ~= "number" or comparison == nil then
        return false
    end
    if comparison.cmp == ">=" then
        return value >= comparison.n
    elseif comparison.cmp == "<=" then
        return value <= comparison.n
    end
    return value == comparison.n
end

--"Rite's Progress +1", "Rite's Progress -2", "Rite's Progress rises by 2",
--"Rite's Progress falls by 1", "raise Rite's Progress by 1", "lower Rite's
--Progress by 2" -> the track's name and the signed change, or nil.
function EncounterScript.ParseTrackClause(clause)
    local text = trim(clause or "")
    local lc = lower(text)
    local name, sign, qty = string.match(text, "^(.-)%s*([%+%-])%s*(%d+)$")
    --the name has to end in a letter, so "1d6+2" is never read as a track.
    if name ~= nil and string.match(trim(name), "[%a']$") then
        local n = tonumber(qty)
        return trim(name), cond(sign == "-", -n, n)
    end
    for _, verb in ipairs({ "rises", "increases", "falls", "decreases" }) do
        local pos, word = string.match(lc, "^()%S.-%s+" .. verb .. " by (%S+)$")
        if pos ~= nil and EncounterScript.ParseQuantity(word) ~= nil then
            local n = EncounterScript.ParseQuantity(word)
            local nameText = trim(string.sub(text, 1, #text - #(" " .. verb .. " by " .. word)))
            return nameText, cond(verb == "falls" or verb == "decreases", -n, n)
        end
    end
    for _, verb in ipairs({ "raise", "lower" }) do
        local pos, word = string.match(lc, "^" .. verb .. " ()%S.-%s+by (%S+)$")
        if pos ~= nil and EncounterScript.ParseQuantity(word) ~= nil then
            local n = EncounterScript.ParseQuantity(word)
            local nameText = trim(string.sub(text, pos, #text - #(" by " .. word)))
            return nameText, cond(verb == "lower", -n, n)
        end
    end
    return nil, nil
end

--Does a part's "Coming soon" mark lock it on this board? A plain mark
--locks everywhere; "Coming soon at the Town Gate" (board "gate") locks it
--only at the Gate, so the Proving Pits (practice) can still play it.
---@param mark table|nil a part's comingSoon ({ text, line, board })
---@param practice boolean true for the Proving Pits
---@return boolean
function EncounterScript.ComingSoonLocks(mark, practice)
    if mark == nil then
        return false
    end
    return mark.board ~= "gate" or not practice
end

--"Track: Rite's Progress (Hidden) -- how close the cult is" (the text
--after "Track:") -> { name, key, hidden, secret, description } or nil.
--The marks in brackets are "Hidden", "Secret" or both ("(Hidden, Secret)").
--A Secret track is also hidden: raising it shows the "Secret result:" line.
function EncounterScript.ParseTrackDeclaration(rest)
    local text = trim(rest or "")
    local description = nil
    local before, after = string.match(text, "^(.-)%s+%-%-%s+(.+)$")
    if before ~= nil then
        text = trim(before)
        description = trim(after)
    end
    local hidden, secret = false, false
    local bare, marks = string.match(text, "^(.-)%s*%(([^()]*)%)$")
    if bare ~= nil then
        --only a bracket made of known marks counts; "(Old)" stays in the name.
        local h, s, other = false, false, false
        for word in string.gmatch(string.lower(marks), "[^,%s]+") do
            if word == "hidden" then
                h = true
            elseif word == "secret" then
                s = true
            else
                other = true
            end
        end
        if (h or s) and not other then
            text = trim(bare)
            hidden = true
            secret = s
        end
    end
    if text == "" then
        return nil
    end
    return { name = text, key = EncounterScript.MatchKey(text), hidden = hidden, secret = secret, description = description }
end

local OUTCOME_WORDS = {
    ["total success"] = "total", ["a total success"] = "total",
    ["partial success"] = "partial", ["a partial success"] = "partial",
    ["failure"] = "failure", ["a failure"] = "failure",
}

--A name as an author wrote it in a condition, without its quotes.
local function Unquote(text)
    local trimmed = trim(text or "")
    local inner = string.match(trimmed, "^\"(.*)\"$")
    return trim(inner or trimmed)
end

--Conditions about what the party did earlier in this part (lower-cased,
--except quoted names). EvalStoryAtom answers them.
--  { op = "remembered", who = "party"|"any"|"every"|"most", option, key, at, atKey }
--      "the party chose "X"", "a hero chose "X"", "every hero chose ...",
--      "most heroes chose ..."; ' at "<section>"' says which section's X.
--  { op = "wentto", beat, key }                 "the party went to "X""
--  { op = "beatresult", beat, key, outcome }    ""The Ambush" was a failure"
--  { op = "deal", offer, interest }             "the party took the "Yes, but" deal"
--  { op = "heroes", comparison }                "5 or more heroes"
--  { op = "nofight" }                           "there was no fight"
local function ParseBranchAtom(text)
    local who = nil
    local rest = string.match(text, "^the party chose (.+)$")
    if rest ~= nil then
        who = "party"
    else
        rest = string.match(text, "^a hero chose (.+)$") or string.match(text, "^any hero chose (.+)$")
        if rest ~= nil then
            who = "any"
        else
            rest = string.match(text, "^every hero chose (.+)$")
            if rest ~= nil then
                who = "every"
            else
                rest = string.match(text, "^most heroes chose (.+)$") or string.match(text, "^most of the heroes chose (.+)$")
                if rest ~= nil then
                    who = "most"
                end
            end
        end
    end
    if who ~= nil and rest ~= nil then
        local option, at = string.match(rest, "^(\".-\") at (.+)$")
        option = Unquote(option or rest)
        if option == "" then
            return nil
        end
        local node = { op = "remembered", who = who, option = option, key = EncounterScript.MatchKey(option) }
        if at ~= nil then
            node.at = Unquote(at)
            node.atKey = EncounterScript.MatchKey(node.at)
        end
        return node
    end
    local beatName = string.match(text, "^the party went to (.+)$")
    if beatName ~= nil then
        beatName = Unquote(beatName)
        return { op = "wentto", beat = beatName, key = EncounterScript.MatchKey(beatName) }
    end
    local quotedBeat, outcomeText = string.match(text, "^(\".-\") was (.+)$")
    if quotedBeat ~= nil and OUTCOME_WORDS[outcomeText] ~= nil then
        quotedBeat = Unquote(quotedBeat)
        return { op = "beatresult", beat = quotedBeat, key = EncounterScript.MatchKey(quotedBeat), outcome = OUTCOME_WORDS[outcomeText] }
    end
    local offer = string.match(text, "^the party took the (.-) deal$")
    if offer ~= nil then
        offer = Unquote(offer)
        return { op = "deal", offer = offer, interest = EncounterScript.NegotiationOfferInterest(offer) }
    end
    if text == "there was no fight" then
        return { op = "nofight" }
    end
    local countText = string.match(text, "^(.-) heroes$")
    local comparison = countText ~= nil and EncounterScript.ParseComparison(countText) or nil
    if comparison ~= nil then
        return { op = "heroes", comparison = comparison }
    end
    return nil
end

--Does a remembered choice match a "the party chose" style atom?
--`choice` = { beat, section, mode = "together"|"individual", option, picks, asked }:
--`option` is a together vote's decision, `picks` maps each option name to
--how many heroes picked it, `asked` is how many heroes were asked.
local function ChoiceMatches(node, choice)
    if type(choice) ~= "table" then
        return false
    end
    if node.atKey ~= nil and EncounterScript.MatchKey(choice.section) ~= node.atKey
        and EncounterScript.MatchKey(choice.beat) ~= node.atKey then
        return false
    end
    if node.who == "party" then
        return choice.mode == "together" and EncounterScript.MatchKey(choice.option) == node.key
    end
    local picked = 0
    for name, count in pairs(choice.picks or {}) do
        if EncounterScript.MatchKey(name) == node.key then
            picked = picked + (tonumber(count) or 0)
        end
    end
    local asked = tonumber(choice.asked) or 0
    if node.who == "any" then
        return picked >= 1
    elseif node.who == "every" then
        return asked > 0 and picked >= asked
    end
    --"most": more than half of the heroes asked picked it (a tie is not most).
    return picked * 2 > asked
end

--A condition atom about the story (lowered text), or nil:
--  { op = "part", part = n|"previous", what = "notrecorded"|"nofight"|"outcome"|"score"|"rounds"|"retreats", outcome, comparison }
--  { op = "this", what = "outcome"|"score"|"rounds"|"retreats", outcome, comparison }  ("# Results" only)
--  { op = "track", name, key, comparison }
--  { op = "consequence", consequence = "retreat"|"death"|"lost" }
function EncounterScript.ParseStoryAtom(s)
    s = trim(s or "")
    --"the consequence is Lost": the rule this game uses for a hero who dies, so a
    --Defeat or Conclusion can say something different for each.
    local consequenceText = string.match(s, "^the consequence is (.+)$") or string.match(s, "^consequence is (.+)$")
    if consequenceText ~= nil then
        local instruction = EncounterScript.ParseConsequenceInstruction(consequenceText)
        if instruction ~= nil then
            return { op = "consequence", consequence = instruction.consequence }
        end
    end
    local part, rest = string.match(s, "^part (%d+)(.*)$")
    if part ~= nil then
        part = tonumber(part)
    else
        rest = string.match(s, "^the previous part(.*)$") or string.match(s, "^previous part(.*)$")
        if rest ~= nil then
            part = "previous"
        end
    end
    if part ~= nil then
        rest = trim(rest)
        if rest == "was not recorded" or rest == "is not recorded" or rest == "was not played" then
            return { op = "part", part = part, what = "notrecorded" }
        end
        if rest == "ended without a fight" then
            return { op = "part", part = part, what = "nofight" }
        end
        local outcomeText = string.match(rest, "^was (.+)$")
        if outcomeText ~= nil and OUTCOME_WORDS[outcomeText] ~= nil then
            return { op = "part", part = part, what = "outcome", outcome = OUTCOME_WORDS[outcomeText] }
        end
        local scoreText = string.match(rest, "^scored (.+)$")
        local comparison = scoreText ~= nil and EncounterScript.ParseComparison(scoreText) or nil
        if comparison ~= nil then
            return { op = "part", part = part, what = "score", comparison = comparison }
        end
        local roundsText = string.match(rest, "^'s fight lasted (.-) rounds?$") or string.match(rest, "^took (.-) rounds?$")
            or string.match(rest, "^'s fight took (.-) rounds?$")
        comparison = roundsText ~= nil and EncounterScript.ParseComparison(roundsText) or nil
        if comparison ~= nil then
            return { op = "part", part = part, what = "rounds", comparison = comparison }
        end
        --"Part 2 had 2 or more retreats": monsters that escaped through a Retreat zone.
        local retreatsText = string.match(rest, "^had (.-) retreats?$") or string.match(rest, "^had (.-) monsters? retreat$")
        comparison = retreatsText ~= nil and EncounterScript.ParseComparison(retreatsText) or nil
        if comparison ~= nil then
            return { op = "part", part = part, what = "retreats", comparison = comparison }
        end
        return nil
    end
    local branchAtom = ParseBranchAtom(s)
    if branchAtom ~= nil then
        return branchAtom
    end
    if OUTCOME_WORDS[s] ~= nil then
        return { op = "this", what = "outcome", outcome = OUTCOME_WORDS[s] }
    end
    local scoreText = string.match(s, "^score (.+)$") or string.match(s, "^the score is (.+)$")
    local comparison = scoreText ~= nil and EncounterScript.ParseComparison(scoreText) or nil
    if comparison ~= nil then
        return { op = "this", what = "score", comparison = comparison }
    end
    local roundsText = string.match(s, "^the fight lasted (.-) rounds?$") or string.match(s, "^the fight took (.-) rounds?$")
    comparison = roundsText ~= nil and EncounterScript.ParseComparison(roundsText) or nil
    if comparison ~= nil then
        return { op = "this", what = "rounds", comparison = comparison }
    end
    local retreatsText = string.match(s, "^(.-) monsters? retreated$") or string.match(s, "^there were (.-) retreats?$")
    comparison = retreatsText ~= nil and EncounterScript.ParseComparison(retreatsText) or nil
    if comparison ~= nil then
        return { op = "this", what = "retreats", comparison = comparison }
    end
    local name, compareText = string.match(s, "^(.-) is (.+)$")
    comparison = compareText ~= nil and EncounterScript.ParseComparison(compareText) or nil
    if name ~= nil and comparison ~= nil and trim(name) ~= "" then
        return { op = "track", name = trim(name), key = EncounterScript.MatchKey(name), comparison = comparison }
    end
    return nil
end

--Condition ops answered from the story, not the hero or the roll.
local STORY_OPS = {
    part = true, this = true, track = true, consequence = true,
    remembered = true, wentto = true, beatresult = true, deal = true, heroes = true, nofight = true,
}

--Is this condition atom about the story (rather than the hero or the roll)?
function EncounterScript.IsStoryAtom(node)
    return node ~= nil and STORY_OPS[node.op] == true
end

--Answer a story atom. `story` = {
--  part = this part's number,
--  parts = { [k] = { outcome, score, rounds, retreats, fought } | anything else = not recorded },
--  tracks = { [track key] = value },
--  this = nil | { outcome, score, rounds, retreats }   (only while "# Results" runs),
--  consequence = nil | "retreat"|"death"|"lost" (this game's, for a hero who dies),
--  and what this part has remembered so far (see ParseBranchAtom):
--  choices = { { beat, section, mode, option, picks, asked }, ... },
--  path = { beat name, ... } (the beats played, in order),
--  beatResults = { [MatchKey of a montage beat's name] = "total"|"partial"|"failure" },
--  deals = { { beat, offer, interest }, ... },
--  heroCount = number, or a function returning it (counted only when a
--  condition asks), fought = true once this part's fight began }.
--Returns nil for an atom that is not about the story.
function EncounterScript.EvalStoryAtom(node, story)
    if not EncounterScript.IsStoryAtom(node) then
        return nil
    end
    story = story or {}
    if node.op == "consequence" then
        return story.consequence == node.consequence
    end
    if node.op == "track" then
        local value = (story.tracks or {})[node.key] or 0
        return EncounterScript.Compare(value, node.comparison)
    elseif node.op == "remembered" then
        for _, choice in ipairs(story.choices or {}) do
            if ChoiceMatches(node, choice) then
                return true
            end
        end
        return false
    elseif node.op == "wentto" then
        for _, name in ipairs(story.path or {}) do
            if EncounterScript.MatchKey(name) == node.key then
                return true
            end
        end
        return false
    elseif node.op == "beatresult" then
        return (story.beatResults or {})[node.key] == node.outcome
    elseif node.op == "deal" then
        for _, deal in ipairs(story.deals or {}) do
            if type(deal) == "table" then
                if node.interest ~= nil and deal.interest == node.interest then
                    return true
                elseif node.interest == nil and EncounterScript.MatchKey(deal.offer) == EncounterScript.MatchKey(node.offer) then
                    return true
                end
            end
        end
        return false
    elseif node.op == "heroes" then
        local heroCount = story.heroCount
        if type(heroCount) == "function" then
            heroCount = heroCount()
        end
        return EncounterScript.Compare(tonumber(heroCount), node.comparison)
    elseif node.op == "nofight" then
        return not story.fought
    end
    local result = nil
    if node.op == "this" then
        result = story.this
    else
        local k = node.part
        if k == "previous" then
            k = (tonumber(story.part) or 1) - 1
        end
        result = (story.parts or {})[k]
        if type(result) ~= "table" then
            result = nil
        end
        if node.what == "notrecorded" then
            return result == nil
        end
    end
    if type(result) ~= "table" then
        return false
    end
    if node.what == "nofight" then
        return result.fought == false
    elseif node.what == "outcome" then
        return result.outcome == node.outcome
    elseif node.what == "score" then
        return EncounterScript.Compare(result.score, node.comparison)
    elseif node.what == "rounds" then
        return EncounterScript.Compare(result.rounds, node.comparison)
    elseif node.what == "retreats" then
        --a part recorded before retreats were counted had none.
        return EncounterScript.Compare(tonumber(result.retreats) or 0, node.comparison)
    end
    return false
end

--One condition atom ("pc speaks hyrallic", "tier 2", "crit") -> a node.
local function ParseConditionAtom(text)
    local s = trim(text)
    local n = string.match(s, "^tier%s*(%d)$")
    if n ~= nil then
        return { op = "tier", tier = tonumber(n) }
    end
    local words = { one = 1, two = 2, three = 3 }
    local w = string.match(s, "^tier%s+(%a+)$")
    if w ~= nil and words[w] ~= nil then
        return { op = "tier", tier = words[w] }
    end
    if s == "crit" or s == "critical" or s == "critical success" or s == "a critical success" then
        return { op = "tier", tier = 4 }
    end
    local name = string.match(s, "^pc does not speak (.+)$") or string.match(s, "^pc doesn't speak (.+)$")
    if name ~= nil then
        return { op = "not", a = { op = "speaks", name = trim(name) } }
    end
    name = string.match(s, "^pc speaks (.+)$") or string.match(s, "^pc knows (.+)$")
    if name ~= nil then
        return { op = "speaks", name = trim(name) }
    end
    name = string.match(s, "^pc is skilled in (.+)$")
    if name ~= nil then
        return { op = "skilled", name = trim(name) }
    end
    name = string.match(s, "^pc has (.+)$")
    if name ~= nil then
        return { op = "has", name = trim(name) }
    end
    --"PC can fly", "PC cannot be surprised", "PC carries a lantern", "PC
    --was a Farmer", "PC worships Grole": any requirement of the knack
    --vocabulary (TestRiders), read as "you ...".
    local rest = string.match(s, "^pc (can.+)$") or string.match(s, "^pc (carries .+)$") or string.match(s, "^pc (worships .+)$")
        or string.match(s, "^pc (serves .+)$")
    if rest ~= nil then
        rest = string.gsub(rest, "^carries ", "carry ")
        rest = string.gsub(rest, "^worships ", "worship ")
        rest = string.gsub(rest, "^serves ", "serve ")
        return { op = "req", text = "you " .. trim(rest) }
    end
    rest = string.match(s, "^pc was (.+)$") or string.match(s, "^pc were (.+)$")
    if rest ~= nil then
        return { op = "req", text = "you were " .. trim(rest) }
    end
    name = string.match(s, "^pc is an? (.+)$") or string.match(s, "^pc is (.+)$")
    if name ~= nil then
        return { op = "is", name = trim(name) }
    end
    name = string.match(s, "^pc chose (.+)$") or string.match(s, "^pc chooses (.+)$")
    if name ~= nil then
        return { op = "chose", name = trim(name) }
    end
    local story = EncounterScript.ParseStoryAtom(s)
    if story ~= nil then
        return story
    end
    return { op = "unknown", text = s }
end

--"not", "and", "or" and parentheses around atoms; "and" binds tighter than
--"or". Returns the condition tree and a list of problems (strings).
function EncounterScript.ParseCondition(text)
    local problems = {}
    local src = trim(text or "")
    src = string.gsub(src, "%s+[Tt][Hh][Ee][Nn]$", "")
    --A quoted name ("Fight or flee") is one word: swap each for a marker
    --before splitting, so its "or" / "and" / brackets are not operators.
    --Quoted names keep the author's capitals for messages; the rest is lowered.
    src = string.gsub(src, "\u{201C}", "\"")
    src = string.gsub(src, "\u{201D}", "\"")
    local quoted = {}
    src = string.gsub(src, "\"([^\"]*)\"", function(inner)
        quoted[#quoted + 1] = inner
        return " \1" .. #quoted .. "\1 "
    end)
    src = lower(src)
    local function Unmark(marked)
        return (string.gsub(marked, "\1(%d+)\1", function(index) return "\"" .. (quoted[tonumber(index)] or "") .. "\"" end))
    end
    src = string.gsub(src, "%(", " ( ")
    src = string.gsub(src, "%)", " ) ")
    local tokens = {}
    for tok in string.gmatch(src, "%S+") do
        tokens[#tokens + 1] = tok
    end
    local pos = 1

    local ParseOr
    local function ParseUnary()
        local tok = tokens[pos]
        if tok == "not" then
            pos = pos + 1
            return { op = "not", a = ParseUnary() }
        end
        if tok == "(" then
            pos = pos + 1
            local node = ParseOr()
            if tokens[pos] == ")" then
                pos = pos + 1
            else
                problems[#problems + 1] = T("author.script.condition.missing_paren")
            end
            return node
        end
        local words = {}
        while tokens[pos] ~= nil and tokens[pos] ~= "and" and tokens[pos] ~= ")" do
            --"2 or more" is one comparison, not a logical or.
            if tokens[pos] == "or" then
                if not COMPARE_TAIL_WORDS[tokens[pos + 1] or ""] then
                    break
                end
                words[#words + 1] = tokens[pos]
                pos = pos + 1
            end
            words[#words + 1] = tokens[pos]
            pos = pos + 1
        end
        if #words == 0 then
            problems[#problems + 1] = T("author.script.condition.missing")
            return { op = "unknown", text = "" }
        end
        local atom = ParseConditionAtom(Unmark(table.concat(words, " ")))
        if atom.op == "unknown" then
            problems[#problems + 1] = T("author.script.condition.unknown", { condition = atom.text })
        end
        return atom
    end
    local function ParseAnd()
        local node = ParseUnary()
        while tokens[pos] == "and" do
            pos = pos + 1
            node = { op = "and", a = node, b = ParseUnary() }
        end
        return node
    end
    ParseOr = function()
        local node = ParseAnd()
        while tokens[pos] == "or" do
            pos = pos + 1
            node = { op = "or", a = node, b = ParseAnd() }
        end
        return node
    end

    local tree = ParseOr()
    if tokens[pos] ~= nil then
        problems[#problems + 1] = T("author.script.condition.unexpected", { word = Unmark(tokens[pos]) })
    end
    return tree, problems
end

--Does a condition mention the roll's tier anywhere?
local function ConditionUsesTier(node)
    if node == nil then
        return false
    end
    if node.op == "tier" then
        return true
    end
    return ConditionUsesTier(node.a) or ConditionUsesTier(node.b)
end

--Every character a scene brings on stage, keyed by lowered name. Speech is
--only recognized from these (and PC), so narration with a colon in it
--("Beware: the path is steep") stays narration.
function EncounterScript.SceneActors(rawLists)
    local actors = {}
    for _, list in ipairs(rawLists) do
        for _, raw in ipairs(list or {}) do
            local name, monster = ParseEnterLine(raw.text)
            if name ~= nil and actors[lower(name)] == nil then
                actors[lower(name)] = { name = name, monster = monster }
            end
        end
    end
    return actors
end

--Is a scene line one of a branch's own lines? Returns "if" / "elseif" (+
--the condition text), "else", "end", or nil for an ordinary step.
--Narration may begin with "If" ("If you listen closely..."): it is a branch
--only when it ends in "then" or reads as a condition.
function EncounterScript.SceneBranchLine(text)
    local line = trim(text or "")
    local lc = lower(line)
    if lc == "else" or lc == "else:" or lc == "otherwise" then
        return "else"
    end
    if lc == "end" or lc == "end if" or lc == "endif" then
        return "end"
    end
    local function IsBranch(condText)
        if condText == nil then
            return false
        end
        if string.match(lower(condText), "%s+then$") ~= nil then
            return true
        end
        local _, problems = EncounterScript.ParseCondition(condText)
        return #problems == 0
    end
    local elseifCond = string.match(line, "^[eE][lL][sS][eE]%s*[iI][fF]%s+(.+)$")
    if IsBranch(elseifCond) then
        return "elseif", elseifCond
    end
    local ifCond = string.match(line, "^[iI][fF]%s+(.+)$")
    if IsBranch(ifCond) then
        return "if", ifCond
    end
    return nil
end

--"Stranger (offstage)" / "??? (off-stage)" -> "Stranger" / "???": a voice
--that speaks without coming on stage. nil when the speaker is not marked.
local function OffstageSpeaker(speaker)
    local bare, word = string.match(trim(speaker or ""), "^(.-)%s*%(%s*([%a][%a%s%-]*)%)$")
    if bare == nil or trim(bare) == "" then
        return nil
    end
    word = string.gsub(lower(trim(word)), "[%s%-]", "")
    if word ~= "offstage" then
        return nil
    end
    return trim(bare)
end

--Compile one run of raw scene lines ({ text, line }) into a step tree.
--`part` is "intro", "option" or "outcome": only an outcome knows the tier.
--`warn(line, fmt, ...)` reports authoring problems.
function EncounterScript.CompileScene(rawLines, actors, part, warn)
    local root = { steps = {} }
    --the stack of open blocks; each frame is { node = ifNode, steps = the
    --branch list lines are being added to }.
    local stack = {}
    local function Current()
        if #stack == 0 then
            return root.steps
        end
        return stack[#stack].steps
    end
    local function Condition(text, lineNo)
        local tree, problems = EncounterScript.ParseCondition(text)
        for _, p in ipairs(problems) do
            warn(lineNo, "%s", T("author.script.scene.condition_problem", { condition = trim(text), problem = p }))
        end
        if part ~= "outcome" and ConditionUsesTier(tree) then
            warn(lineNo, "%s", T("author.script.scene.condition_tier", { condition = trim(text) }))
        end
        return tree
    end

    for _, raw in ipairs(rawLines or {}) do
        local line = trim(raw.text)
        local lineNo = raw.line
        local branchKind, condText = EncounterScript.SceneBranchLine(line)
        local ifCond = branchKind == "if" and condText or nil
        local elseifCond = branchKind == "elseif" and condText or nil
        if elseifCond ~= nil then
            local frame = stack[#stack]
            if frame == nil or frame.inElse then
                warn(lineNo, "%s", T("author.script.scene.no_if", { text = line }))
            else
                local branch = { cond = Condition(elseifCond, lineNo), steps = {} }
                frame.node.branches[#frame.node.branches + 1] = branch
                frame.steps = branch.steps
            end
        elseif ifCond ~= nil then
            local node = { kind = "if", line = lineNo, branches = {} }
            local branch = { cond = Condition(ifCond, lineNo), steps = {} }
            node.branches[1] = branch
            local list = Current()
            list[#list + 1] = node
            stack[#stack + 1] = { node = node, steps = branch.steps }
        elseif branchKind == "else" then
            local frame = stack[#stack]
            if frame == nil or frame.inElse then
                warn(lineNo, "%s", T("author.script.scene.no_if", { text = line }))
            else
                frame.node.elseSteps = {}
                frame.steps = frame.node.elseSteps
                frame.inElse = true
            end
        elseif branchKind == "end" then
            if #stack == 0 then
                warn(lineNo, "%s", T("author.script.scene.end_without_if"))
            else
                stack[#stack] = nil
            end
        else
            local step = nil
            local enterName, monster = ParseEnterLine(line)
            local exitName = ParseExitLine(line)
            --"Witch is alarmed": only for PC or a character of the scene,
            --so "The forest is alert" stays narration.
            local emoteName, emoteWord = string.match(line, "^(.-)%s+is%s+(%a+)[%.!]*$")
            local emoteKey = emoteName ~= nil and lower(trim(emoteName)) or nil
            if emoteKey ~= nil and not (EncounterScript.SCENE_EMOTES[lower(emoteWord)] and (emoteKey == "pc" or actors[emoteKey] ~= nil)) then
                emoteKey = nil
            end
            if enterName ~= nil then
                step = { kind = "enter", name = enterName, monster = monster, line = lineNo }
            elseif exitName ~= nil and actors[lower(exitName)] ~= nil then
                step = { kind = "exit", name = actors[lower(exitName)].name, line = lineNo }
            elseif emoteKey ~= nil then
                step = {
                    kind = "emote",
                    name = cond(emoteKey == "pc", "PC", actors[emoteKey] ~= nil and actors[emoteKey].name or ""),
                    emote = lower(emoteWord),
                    line = lineNo,
                }
            else
                local speaker, said = string.match(line, "^([^:]+):%s*(.+)$")
                --"Goblin (scared): Let go!" -- an emote on the speaker.
                local speakerEmote = nil
                --"??? (offstage): Who's there?" -- a voice that never comes on stage.
                local offstage = nil
                if speaker ~= nil then
                    local bare, word = string.match(trim(speaker), "^(.-)%s*%((%a+)%)$")
                    if bare ~= nil and EncounterScript.SCENE_EMOTES[lower(word)] then
                        speaker = bare
                        speakerEmote = lower(word)
                    end
                    local voice = OffstageSpeaker(speaker)
                    if voice ~= nil then
                        speaker = voice
                        offstage = true
                    end
                end
                local key = speaker ~= nil and lower(trim(speaker)) or nil
                if key ~= nil and (key == "pc" or actors[key] ~= nil or offstage) then
                    local lang, rest = string.match(said, "^%(%s*[iI][nN]%s+([^)]-)%s*%)%s*(.*)$")
                    step = {
                        kind = "say",
                        speaker = cond(key == "pc", "PC", actors[key] ~= nil and actors[key].name or trim(speaker)),
                        text = cond(lang ~= nil, rest, said),
                        lang = lang,
                        emote = speakerEmote,
                        offstage = offstage,
                        line = lineNo,
                    }
                else
                    step = { kind = "narrate", text = line, line = lineNo }
                end
            end
            local list = Current()
            list[#list + 1] = step
        end
    end
    if #stack > 0 then
        warn(stack[#stack].node.line, "%s", T("author.script.scene.if_not_closed"))
    end
    return root.steps
end

--Evaluate a condition tree. `test(atom)` answers one atom (speaks / is /
--has / chose); tiers are compared here. tier3 also holds on a critical.
local function EvalCondition(node, test, tier)
    if node == nil then
        return false
    end
    local op = node.op
    if op == "and" then
        return EvalCondition(node.a, test, tier) and EvalCondition(node.b, test, tier)
    elseif op == "or" then
        return EvalCondition(node.a, test, tier) or EvalCondition(node.b, test, tier)
    elseif op == "not" then
        return not EvalCondition(node.a, test, tier)
    elseif op == "tier" then
        if tier == nil then
            return false
        end
        if node.tier == 3 then
            return tier >= 3
        end
        return tier == node.tier
    elseif op == "unknown" then
        return false
    end
    return test(node) == true
end

EncounterScript.EvalCondition = EvalCondition

--Walk a compiled scene for one playing and return the lines that play:
--{ { kind = "narrate"|"say", text, speaker, lang, line,
--    cast = { { name, monster }, ... },
--    emotes = nil | { { name ("PC" or a character), emote }, ... } }, ... }. `cast` is who is on the
--right-hand side of the stage while that line shows (the hero is always on
--the left). Entrances and exits are not lines of their own -- they land with
--the next line -- and `cast` (the list the scene starts with) is updated in
--place, so a scene part hands its final cast on to the next part.
--A character who speaks before entering is brought on as they speak.
--`env` = { test = function(atomNode) -> bool, tier = n|nil, actors = map }.
function EncounterScript.FlattenScene(steps, env, cast)
    local out = {}
    local function Snapshot()
        local copy = {}
        for i, c in ipairs(cast) do
            copy[i] = { name = c.name, monster = c.monster }
        end
        return copy
    end
    local function OnStage(name)
        for i, c in ipairs(cast) do
            if lower(c.name) == lower(name) then
                return i
            end
        end
        return nil
    end
    --emotes wait for the next line that plays, like entrances do.
    local pendingEmotes = {}
    local function Walk(list)
        for _, step in ipairs(list or {}) do
            if step.kind == "emote" then
                pendingEmotes[#pendingEmotes + 1] = { name = step.name, emote = step.emote }
            elseif step.kind == "if" then
                local taken = nil
                for _, branch in ipairs(step.branches) do
                    if EvalCondition(branch.cond, env.test, env.tier) then
                        taken = branch.steps
                        break
                    end
                end
                if taken == nil then
                    taken = step.elseSteps
                end
                Walk(taken)
            elseif step.kind == "enter" then
                if OnStage(step.name) == nil then
                    cast[#cast + 1] = { name = step.name, monster = step.monster }
                end
            elseif step.kind == "exit" then
                local i = OnStage(step.name)
                if i ~= nil then
                    table.remove(cast, i)
                end
            else
                if step.kind == "say" and step.speaker ~= "PC" and not step.offstage and OnStage(step.speaker) == nil then
                    local actor = (env.actors or {})[lower(step.speaker)]
                    cast[#cast + 1] = { name = step.speaker, monster = actor ~= nil and actor.monster or step.speaker }
                end
                if step.emote ~= nil then
                    pendingEmotes[#pendingEmotes + 1] = { name = step.speaker, emote = step.emote }
                end
                out[#out + 1] = {
                    kind = step.kind,
                    text = step.text,
                    speaker = step.speaker,
                    lang = step.lang,
                    line = step.line,
                    cast = Snapshot(),
                    emotes = cond(#pendingEmotes > 0, pendingEmotes, nil),
                }
                pendingEmotes = {}
            end
        end
    end
    Walk(steps)
    return out
end

--Pronoun sets by subject word. Each set lists the words for the five
--pronoun tokens.
EncounterScript.PRONOUN_SETS = {
    they = { subject = "they", object = "them", possessive = "their", possessivealone = "theirs", reflexive = "themself" },
    she = { subject = "she", object = "her", possessive = "her", possessivealone = "hers", reflexive = "herself" },
    he = { subject = "he", object = "him", possessive = "his", possessivealone = "his", reflexive = "himself" },
    it = { subject = "it", object = "it", possessive = "its", possessivealone = "its", reflexive = "itself" },
    ze = { subject = "ze", object = "zir", possessive = "zir", possessivealone = "zirs", reflexive = "zirself" },
    xe = { subject = "xe", object = "xem", possessive = "xyr", possessivealone = "xyrs", reflexive = "xemself" },
    ey = { subject = "ey", object = "em", possessive = "eir", possessivealone = "eirs", reflexive = "emself" },
    fae = { subject = "fae", object = "faer", possessive = "faer", possessivealone = "faers", reflexive = "faerself" },
    ve = { subject = "ve", object = "ver", possessive = "vis", possessivealone = "vis", reflexive = "verself" },
}

--"ze/hir" is its own set; other "ze" spellings use zir.
local ZE_HIR = { subject = "ze", object = "hir", possessive = "hir", possessivealone = "hirs", reflexive = "hirself" }

--The pronoun set for what a player typed in the sheet's Pronouns field
--("she/her", "They/Them", "he"). Only the first set counts ("she/they" is
--she). An unknown slash pair like "ne/nem" uses the first word as subject
--and the second for the rest. Anything else ("any", "N/A", blank) is they.
function EncounterScript.PronounSet(text)
    local lc = string.lower(text or "")
    local first = string.match(lc, "%a+")
    local second = string.match(lc, "^%s*%a+%s*/%s*(%a+)")
    if first == "ze" and second == "hir" then
        return ZE_HIR
    end
    local known = first ~= nil and EncounterScript.PRONOUN_SETS[first] or nil
    if known ~= nil then
        return known
    end
    --a made-up pair needs the slash and two real words ("n/a" is not one).
    if second ~= nil and #first >= 2 and #second >= 2 and EncounterScript.PRONOUN_SETS[second] == nil then
        return { subject = first, object = second, possessive = second, possessivealone = second .. "s", reflexive = second .. "self" }
    end
    return EncounterScript.PRONOUN_SETS.they
end

--True when the text has "PC" or a pronoun token (pcsubject, Pcobject...),
--so it needs a hero to read.
function EncounterScript.UsesPC(text)
    if string.find(text or "", "%f[%w]PC%f[%W]") ~= nil then
        return true
    end
    for role in string.gmatch(text or "", "%f[%w][Pp][Cc](%a+)%f[%W]") do
        if EncounterScript.PRONOUN_SETS.they[string.lower(role)] ~= nil then
            return true
        end
    end
    return false
end

--Replace the word "PC" (and "PC's") with the hero's name, and the pronoun
--tokens with the hero's pronouns: pcsubject (they), pcobject (them),
--pcpossessive (their), pcpossessivealone (theirs), pcreflexive (themself).
--A token written with a capital first letter ("Pcsubject") gives a
--capital word. `pronouns` is the sheet's Pronouns text; nil or blank is
--they. With no heroName, "PC" is kept and the pronouns read as they.
function EncounterScript.SubstitutePC(text, heroName, pronouns)
    local set = EncounterScript.PronounSet(pronouns)
    local result = string.gsub(text or "", "%f[%w]([Pp][Cc])(%a+)%f[%W]", function(pc, role)
        local word = set[string.lower(role)]
        if word == nil then
            return nil
        end
        if string.sub(pc, 1, 1) == "P" then
            word = string.upper(string.sub(word, 1, 1)) .. string.sub(word, 2)
        end
        return word
    end)
    if heroName ~= nil then
        result = string.gsub(result, "%f[%w]PC%f[%W]", function()
            return heroName
        end)
    end
    return result
end

--Words in a language the hero does not know: every letter is swapped for
--another, deterministically (the same line always garbles the same way),
--keeping case, spacing and punctuation so it still reads as speech.
function EncounterScript.Garble(text, language)
    local seed = 7
    for i = 1, #(language or "") do
        seed = (seed * 31 + string.byte(language, i)) % 9973
    end
    local vowels = "aeiouy"
    local consonants = "bcdfghjklmnpqrstvwxz"
    local n = 0
    local result = string.gsub(text or "", "%a", function(ch)
        n = n + 1
        local isUpper = ch ~= string.lower(ch)
        local lc = string.lower(ch)
        local pool = cond(string.find(vowels, lc, 1, true) ~= nil, vowels, consonants)
        local idx = string.find(pool, lc, 1, true) or 1
        local shifted = ((idx - 1 + seed + n * 7) % #pool) + 1
        local out = string.sub(pool, shifted, shifted)
        if isUpper then
            out = string.upper(out)
        end
        return out
    end)
    return result
end

local function SplitLines(text)
    local lines = {}
    text = string.gsub(text or "", "\r\n", "\n")
    text = string.gsub(text, "\r", "\n")
    --the journal stores a soft line break (shift+enter) as a vertical
    --tab; its own renderer treats it as a newline, so we must too, or a
    --rider typed that way rides along inside the tier line above it.
    text = string.gsub(text, "\v", "\n")
    for line in string.gmatch(text .. "\n", "(.-)\n") do
        lines[#lines + 1] = line
    end
    return lines
end

EncounterScript.SplitLines = SplitLines

--- sub-documents -------------------------------------------------------------
--
--A week's script can be spread over several journal documents. A line that
--is NOTHING BUT a link to another document -- the journal's page embed
--"[:Name]", a full link "[label](target)", or the "[Name]" shorthand -- is
--replaced by that document's text, recursively, before the script is
--parsed. A link inside a sentence stays a link. Design:
--EncounterOfTheWeek.md, "Splitting a script across documents".

EncounterScript.maxIncludeDepth = 8

--The link target of a line that is only a link, or nil. The same three
--forms Seamless.LinkAtPosition follows (MarkdownDocument.lua); rich [[tags]],
--checkboxes and images are not links.
function EncounterScript.IncludeTarget(line)
    local t = trim(line)
    local target = string.match(t, "^%[:([^%[%]]+)%]$")
    if target ~= nil then
        return trim(target)
    end
    local _, linkTarget = string.match(t, "^%[([^%[%]]*)%]%(([^%(%)]+)%)$")
    if linkTarget ~= nil then
        return trim(linkTarget)
    end
    local label = string.match(t, "^%[([^%[%]]+)%]$")
    if label ~= nil and not string.match(label, "^[xX ]$") then
        return trim(label)
    end
    return nil
end

--"line 12", or "'Mysterious Cottage' line 12" for a line that came from a
--document other than the script's own.
function EncounterScript.DescribeSource(src, rootId)
    if src == nil then
        return "line ?"
    end
    if src.docid == rootId then
        return string.format("line %d", src.line)
    end
    return string.format("'%s' line %d", tostring(src.name or src.docid), src.line)
end

--Splice included documents into a script's text.
--  root = { id, name, text } -- the script's own document
--  resolve(target) -> { id, name, text } for a journal document, or
--      nil, problem -- problem is nil when the link is fine but names no
--      document (a monster, a PDF, a web page): the line stays as prose;
--      otherwise a string saying what is wrong: the line stays, and warns
--Returns {
--  text = the expanded text,
--  sources = { [expandedLine] = { docid, name, line } } -- where each line of
--      the expanded text came from (line is 1-based within that document)
--  included = { [docid] = { id, name } } -- every document spliced in
--  spans = { { first, last, docid, name }, ... }: the expanded lines each
--      spliced document filled, so the parser can tell where a journal
--      begins (its "Only if:" header) and name a beat after its journal
--  warnings = { "...", ... },
--}
function EncounterScript.ExpandIncludes(root, resolve)
    local out, sources, warnings, included, spans = {}, {}, {}, {}, {}
    local function Warn(src, fmt, ...)
        warnings[#warnings + 1] = EncounterScript.DescribeSource(src, root.id) .. ": " .. string.format(fmt, ...)
    end
    local stack = {}
    local function Expand(doc, depth)
        stack[doc.id] = true
        for i, line in ipairs(SplitLines(doc.text)) do
            local src = { docid = doc.id, name = doc.name, line = i }
            local spliced = false
            local target = EncounterScript.IncludeTarget(line)
            if target ~= nil then
                local child, problem = resolve(target)
                if child == nil then
                    if problem ~= nil then
                        Warn(src, "%s", T("author.script.include.problem", { target = target, problem = problem }))
                    end
                elseif stack[child.id] then
                    Warn(src, "%s", T("author.script.include.itself", { document = tostring(child.name or target) }))
                elseif depth >= EncounterScript.maxIncludeDepth then
                    Warn(src, "%s", T("author.script.include.too_deep", { document = tostring(child.name or target), depth = EncounterScript.maxIncludeDepth }))
                else
                    included[child.id] = { id = child.id, name = child.name }
                    --blank lines around the splice, so a paragraph above or
                    --below the link never runs into the included text.
                    out[#out + 1] = ""
                    sources[#out] = src
                    local span = { first = #out + 1, docid = child.id, name = child.name }
                    spans[#spans + 1] = span
                    Expand(child, depth + 1)
                    span.last = #out
                    out[#out + 1] = ""
                    sources[#out] = src
                    spliced = true
                end
            end
            if not spliced then
                out[#out + 1] = line
                sources[#out] = src
            end
        end
        stack[doc.id] = nil
    end
    Expand(root, 0)
    return { text = table.concat(out, "\n"), sources = sources, included = included, spans = spans, warnings = warnings }
end

--Where a line of a parsed script came from, for a message. Plain "line N"
--for a script that was parsed without ParseExpanded.
function EncounterScript.LineLabel(parse, lineIndex)
    if parse == nil or parse.sources == nil then
        return string.format("line %d", lineIndex or 0)
    end
    return EncounterScript.DescribeSource(parse.sources[lineIndex or 0], parse.rootId)
end

--Parse an ExpandIncludes result. The parse also carries `sources`, `rootId`
--and `included`; its warnings name the document each line came from, and
--the include problems come first.
function EncounterScript.ParseExpanded(expansion, rootId)
    local parse = EncounterScript.Parse(expansion.text, { spans = expansion.spans })
    parse.sources = expansion.sources
    parse.rootId = rootId
    parse.included = expansion.included
    local warnings = {}
    for _, w in ipairs(expansion.warnings) do
        warnings[#warnings + 1] = w
    end
    --every error is also listed as a warning; relabel both the same way so
    --the validator can still tell which warnings are errors.
    local isError = {}
    for _, errorText in ipairs(parse.errors or {}) do
        isError[errorText] = true
    end
    local errors = {}
    for _, w in ipairs(parse.warnings) do
        local original = w
        local n, rest = string.match(w, "^line (%d+): (.*)$")
        if n ~= nil then
            w = EncounterScript.LineLabel(parse, tonumber(n)) .. ": " .. rest
        end
        warnings[#warnings + 1] = w
        if isError[original] then
            errors[#errors + 1] = w
        end
    end
    parse.warnings = warnings
    parse.errors = errors
    return parse
end

--The journal keys a document's annotations by tag text, and a repeated tag
--by occurrence: the 1st [[scene]] is "scene", the 2nd "scene-1", the 3rd
--"scene-2" (MarkdownDocument:GetReferencedAnnotations). The key for the tag
--`tagText` on line `line` of `text`.
function EncounterScript.AnnotationKey(text, tagText, line)
    local needle = "[[" .. tagText .. "]]"
    local count = 0
    for i, l in ipairs(SplitLines(text)) do
        if i >= line then
            break
        end
        local from = 1
        while true do
            local s, e = string.find(l, needle, from, true)
            if s == nil then
                break
            end
            count = count + 1
            from = e + 1
        end
    end
    if count == 0 then
        return tagText
    end
    return tagText .. "-" .. count
end

--"Part 2: The Ossuary" (a "#" heading's text) -> 2, "The Ossuary"; "Part 3"
---> 3, nil. nil when the heading is not a part heading. A series is one
--encounter map played as several encounters, unlocked in order; each part
--is its own script document in the map's journal folder.
function EncounterScript.ParsePartHeading(title)
    local number, rest = string.match(title or "", "^[Pp][Aa][Rr][Tt]%s+(%d+)(.*)$")
    if number == nil then
        return nil, nil
    end
    rest = trim(string.gsub(rest, "^%s*[:%-]?", "", 1))
    if rest == "" then
        rest = nil
    end
    return tonumber(number), rest
end

--- adventure chapters ---------------------------------------------------
--A directorless adventure (AdventureRunner.lua) is a "Start of Adventure"
--document plus chapter documents. A chapter is an ordinary script with a
--"# Chapter" or "# Chapter: Goblin Guards" heading, which is not a beat:
--its lines say where the chapter plays and what follows it.
--
--  Map: Goblin Guardians      the map it plays on (default: the current one)
--  Start: Start               the zone heroes start in (default: Start)
--  Slow Start: 2              the slow-start step its fight is played at
--  Next: [D1. Offering Room]  the chapter after a win (none: the adventure ends)
--  No fight                   a story-only chapter
--
--Any other line under the heading is the author's notes.

--"Chapter: Goblin Guards" -> "Goblin Guards"; "Chapter" -> "". nil when the
--heading is not a chapter heading.
function EncounterScript.ParseChapterHeading(title)
    local s = trim(title or "")
    if lower(s) == "chapter" then
        return ""
    end
    local rest = string.match(s, "^[Cc][Hh][Aa][Pp][Tt][Ee][Rr]%s*:%s*(.-)%s*$")
    return rest
end

--"[D1. Offering Room]" or "D1. Offering Room" -> "D1. Offering Room".
function EncounterScript.ChapterLinkTarget(text)
    local s = trim(text or "")
    s = string.match(s, "^%[(.-)%]$") or s
    s = string.match(s, "^[Dd]ocument:(.+)$") or s
    s = trim(s)
    if s == "" then
        return nil
    end
    return s
end

--Read one paragraph under a "# Chapter" heading into `chapter` (the parse's
--result.chapter). `Warn(line, fmt, ...)` reports a problem.
function EncounterScript.ReadChapterParagraph(chapter, text, firstLine, Warn)
    local lineIndex = firstLine - 1
    for l in string.gmatch(text .. "\n", "(.-)\n") do
        lineIndex = lineIndex + 1
        local t = trim(l)
        local key, value = string.match(t, "^([%a ]-)%s*:%s*(.-)%s*$")
        key = key ~= nil and lower(trim(key)) or nil
        if t == "" then
            --blank
        elseif lower(t) == "no fight" or lower(t) == "no fight." then
            chapter.noFight = true
        elseif key == "map" then
            if value == "" then
                Warn(lineIndex, "'Map:' needs the map's name (write 'Map: Goblin Guardians'); ignored")
            else
                chapter.map = value
            end
        elseif key == "start" then
            if value == "" then
                Warn(lineIndex, "'Start:' needs a zone (write 'Start: Start'); ignored")
            else
                chapter.start = value
            end
        elseif key == "slow start" then
            local n = tonumber(value)
            if n == nil or n < 1 or n ~= math.floor(n) then
                Warn(lineIndex, "'Slow Start:' needs a step number (write 'Slow Start: 2'); ignored")
            else
                chapter.slowStart = n
            end
        elseif key == "next" then
            local target = EncounterScript.ChapterLinkTarget(value)
            if target == nil then
                Warn(lineIndex, "'Next:' needs a chapter document (write 'Next: [D1. Offering Room]'); ignored")
            else
                chapter.next = target
            end
        else
            chapter.notes = cond(chapter.notes == "", t, chapter.notes .. "\n" .. t)
        end
    end
end

--The story sections ("# Town Gate", "# Conclusion", "# Defeat"): lowered
--heading -> the key they are stored under in parse.story.
EncounterScript.STORY_SECTIONS = {
    ["town gate"] = "towngate",
    ["conclusion"] = "conclusion",
    ["defeat"] = "defeat",
}

--Beat kinds whose heading may carry a name ("# Montage: The Ambush").
--Negotiations and delves read their own names separately.
local NAMED_BEAT_KINDS = { montage = true, narrative = true, encounter = true }

--Beat kinds that play in order and can be routed to with "Go to:" or
--skipped with "Only if:".
local BRANCHING_BEAT_KINDS = { montage = true, narrative = true, encounter = true, negotiation = true }

--`opts.spans` (from ExpandIncludes) marks the lines each linked journal
--filled; without it the whole text is one document.
function EncounterScript.Parse(text, opts)
    local lines = SplitLines(text)
    --Journal state per span: `sawHeading` once a "#" heading appears inside
    --it, `onlyIf` the journal's own "Only if:" header.
    local journalSpans = {}
    for _, span in ipairs((opts and opts.spans) or {}) do
        journalSpans[#journalSpans + 1] = { first = span.first, last = span.last or span.first, docid = span.docid, name = span.name }
    end
    --The innermost linked journal holding expanded line `lineNumber`, or nil
    --for the script's own document.
    local function JournalAt(lineNumber)
        local best = nil
        for _, span in ipairs(journalSpans) do
            if lineNumber >= span.first and lineNumber <= span.last and (best == nil or span.first >= best.first) then
                best = span
            end
        end
        return best
    end
    --Does a linked journal hold a beat heading of its own? (A journal of
    --montage entries linked into a beat does not, and is fine anywhere.)
    local function JournalHasBeat(span)
        for lineNumber = span.first, span.last do
            if string.match(trim(lines[lineNumber] or ""), "^#%s") then
                return true
            end
        end
        return false
    end
    --Does this document carry on with text of its own after the journal
    --`span` was linked, before its next "#" heading? Other linked journals in
    --between are skipped. That text would fall into the journal's last beat.
    local function TextFollowsLink(span)
        local parent = JournalAt(span.first - 1)
        for lineNumber = span.last + 1, #lines do
            local text = trim(lines[lineNumber] or "")
            if JournalAt(lineNumber) == parent then
                if string.match(text, "^#%s") then
                    return false
                elseif text ~= "" and EncounterScript.IncludeTarget(text) == nil then
                    return true
                end
            end
        end
        return false
    end
    --`delves`: the "# Delve: <Name>" sections, by EncounterScript.MatchKey
    --of their name. They are not beats -- nothing plays them in order -- an
    --option enters one with a "Delve: <Name>" line (see "Delves" below).
    --`tracks`: the story tracks this part declares ("Track: ..."), in order;
    --`trackKeys`: the same by EncounterScript.MatchKey of the name.
    --`results`: the "# Results" section, or nil.
    local result = { beats = {}, warnings = {}, hasEncounterTag = false, delves = {}, story = {}, tracks = {}, trackKeys = {} }

    local function Warn(lineIndex, fmt, ...)
        result.warnings[#result.warnings + 1] = string.format("line %d: " .. fmt, lineIndex, ...)
    end
    --Branching mistakes that break play go in `errors` as well as
    --`warnings`, so the validator can show them as errors.
    result.errors = {}
    local function Error(lineIndex, text)
        Warn(lineIndex, "%s", text)
        result.errors[#result.errors + 1] = result.warnings[#result.warnings]
    end

    local beat = nil      --current beat
    --- One "## Round N" of a montage beat (implicit when entries come first).
    ---@class EncounterScriptParsedRound
    ---@field number number|nil
    ---@field line integer
    ---@field entries table[]
    ---@field scaling table[]
    ---@field implicit boolean|nil
    ---@field sceneTag string|nil the round's own [[scene]] (its backdrop from this round on)
    ---@field sceneLine integer|nil

    ---@type EncounterScriptParsedRound?
    local round = nil     --current round (montage)
    local entry = nil     --current entry (montage)
    local section = nil   --current section (narrative)
    local option = nil    --current option (montage entry or narrative section)
    --current "#### If <requirement>" knack under a montage option: until
    --the next heading, its roll / rules / scene lines go to the knack.
    local knack = nil
    --current "## Reinforcements: <Name>" section of an encounter beat.
    local reinforcement = nil
    --current "## Narration: <Name>" section of an encounter beat.
    local narration = nil
    local paragraph = {}  --accumulating prose lines
    local paragraphLine = 0
    --lines read as "Secret result:" (any other one gets a warning).
    local secretLines = {}
    --where scene lines go while one is being read (an entry's scene after
    --its "---", or a scripted entry's option above / below its roll); nil
    --when lines are ordinary prose.
    local sceneTarget = nil
    --entries already warned about a scene block with no "---" (once each).
    local warnedNoSceneSep = {}

    g_trackEffects = {}
    g_parseLine = 0
    g_gauntletClauses = false
    --a "When <condition>:" line with nothing after the colon, waiting for
    --the [[encounter]] island or "## Reinforcements:" heading it gates.
    local pendingGate = nil
    --a "Coming soon" line above the part heading, waiting for it.
    local pendingComingSoon = nil
    local function DropPendingGate()
        if pendingGate ~= nil then
            Warn(pendingGate.line, "'When %s:' is not directly above an [[encounter]] island or a '## Reinforcements:' heading; ignored", pendingGate.text)
            pendingGate = nil
        end
    end

    --The lines a series part puts under its heading (or above the first
    --heading): "Track: ..." declarations and a "Coming soon" mark. The
    --other lines of the paragraph are handed back.
    local function TakePartLines(text, firstLine)
        local rest = {}
        local lineIndex = firstLine
        for _, l in ipairs(SplitLines(text)) do
            local t = trim(l)
            local declText = string.match(t, "^[Tt][Rr][Aa][Cc][Kk]:%s*(.*)$")
            --"Coming soon" or "Coming soon: <hover text>": the town shows this
            --part locked until the author removes the line.
            --"Coming soon at the Town Gate" locks it at the Gate only; the
            --Proving Pits can still play it.
            local soonBoard = nil
            local gatePrefix = "coming soon at the town gate"
            local soonRest = nil
            if lower(t):sub(1, #gatePrefix) == gatePrefix then
                soonRest = t:sub(#gatePrefix + 1)
                soonBoard = "gate"
            else
                soonRest = string.match(t, "^[Cc]oming [Ss]oon(.*)$")
            end
            local soonText = nil
            if soonRest ~= nil then
                soonText = string.match(soonRest, "^:%s*(.-)$") or (string.match(soonRest, "^%.?$") and "" or nil)
            end
            --"Coming soon at ..." that is not the Town Gate form (a typo such
            --as "at the Gate") would leave the part open everywhere: say so.
            if soonText == nil and string.match(lower(t), "^coming soon at ") then
                Warn(lineIndex, "'%s' is not a lock: write 'Coming soon at the Town Gate' (or plain 'Coming soon'); read as a note, so the part is open", t)
            end
            --"Rest does not lock this part": a win of the part before
            --unlocks this one for good, even after the party rests.
            local restFree = string.match(lower(t), "^rest does not lock this part%.?$") ~= nil
            --"Secret result: <text>": the line a montage result shows when
            --its only rules are hidden. Replaces the general line.
            local secretText = string.match(t, "^[Ss]ecret [Rr]esult:%s*(.-)%s*$")
            if secretText ~= nil then
                secretLines[lineIndex] = true
                if secretText == "" then
                    Warn(lineIndex, "'Secret result:' needs the line to show (write 'Secret result: You learn something about her.'); ignored")
                elseif result.secretResult ~= nil then
                    Warn(lineIndex, "a second 'Secret result:' line; the first one counts")
                else
                    result.secretResult = secretText
                    result.secretResultLine = lineIndex
                end
            elseif soonText ~= nil then
                local mark = { text = cond(soonText ~= "", soonText, nil), line = lineIndex, board = soonBoard }
                if result.part ~= nil then
                    result.part.comingSoon = mark
                else
                    pendingComingSoon = mark
                end
            elseif restFree then
                if result.part ~= nil then
                    result.part.restFree = true
                else
                    Warn(lineIndex, "%s", T("author.script.rest_free_placement"))
                end
            elseif declText ~= nil then
                local decl = EncounterScript.ParseTrackDeclaration(declText)
                if decl == nil then
                    Warn(lineIndex, "'Track:' needs a name (write 'Track: Rite's Progress'); ignored")
                elseif result.trackKeys[decl.key] ~= nil then
                    Warn(lineIndex, "the track '%s' is declared twice; the first one counts", decl.name)
                else
                    local lname = " " .. lower(decl.name) .. " "
                    if string.find(lname, " and ", 1, true) or string.find(lname, " or ", 1, true) or string.find(lname, " not ", 1, true) then
                        Warn(lineIndex, "the track '%s' has 'and', 'or' or 'not' in its name, so a condition cannot name it; rename it", decl.name)
                    end
                    decl.line = lineIndex
                    result.tracks[#result.tracks + 1] = decl
                    result.trackKeys[decl.key] = decl
                end
            else
                rest[#rest + 1] = l
            end
            lineIndex = lineIndex + 1
        end
        return trim(table.concat(rest, "\n"))
    end

    --"When <condition>: <clauses>" lines directly under a beat heading are
    --applied as the beat starts; "When <condition>:" with nothing after the
    --colon gates the [[encounter]] island or Reinforcements below it.
    --`atBeatLevel` is false inside an entry or a section, where they do
    --nothing. Returns the other lines of the paragraph.
    local function TakeWhenLines(text, firstLine, atBeatLevel)
        local rest = {}
        local lineIndex = firstLine
        for _, l in ipairs(SplitLines(text)) do
            local t = trim(l)
            local condText, clauses = string.match(t, "^[Ww][Hh][Ee][Nn]%s+(.-):%s*(.*)$")
            if condText ~= nil and trim(condText) ~= "" then
                ---@cast beat -nil
                local tree, problems = EncounterScript.ParseCondition(condText)
                if #problems > 0 then
                    for _, p in ipairs(problems) do
                        Warn(lineIndex, "'When %s:': %s; ignored", trim(condText), p)
                    end
                elseif not atBeatLevel and trim(clauses) == "" and beat.kind == "narrative" and option ~= nil and knack == nil then
                    --"When <condition>:" alone under a narrative option: the
                    --option is offered only while the series' story says so
                    --(EncounterGauntlet.OptionHeroes).
                    if option.gate ~= nil then
                        Warn(lineIndex, "%s", T("author.script.narrative.option_gate_twice", { option = option.name }))
                    else
                        option.gate = { cond = tree, text = trim(condText), line = lineIndex }
                    end
                elseif not atBeatLevel then
                    Warn(lineIndex, "'When %s:' only works directly under the '# %s' heading, not inside an entry or section; ignored", trim(condText), beat.title)
                elseif trim(clauses) == "" then
                    if beat.kind ~= "encounter" then
                        Warn(lineIndex, "'When %s:' has nothing after the colon; only in an encounter beat does that gate the [[encounter]] island or Reinforcements below it; ignored", trim(condText))
                    else
                        DropPendingGate()
                        pendingGate = { cond = tree, text = trim(condText), line = lineIndex }
                    end
                else
                    DropPendingGate()
                    local line = { cond = tree, condText = trim(condText), text = trim(clauses), effects = EncounterScript.ParseEffects(clauses), line = lineIndex }
                    for _, effect in ipairs(line.effects) do
                        if effect.unrecognized then
                            Warn(lineIndex, "unrecognized effect '%s' (shown as text only)", effect.text)
                        end
                    end
                    beat.when = beat.when or {}
                    beat.when[#beat.when + 1] = line
                end
            else
                if t ~= "" then
                    DropPendingGate()
                end
                rest[#rest + 1] = l
            end
            lineIndex = lineIndex + 1
        end
        return trim(table.concat(rest, "\n"))
    end

    --"Only if: <condition>" lines: at the top of a linked journal (before
    --its first "#" heading) they gate every beat in that journal; in a beat's
    --opening text (before any "##" heading) they gate that beat. A gated
    --beat whose condition is false is skipped. Returns the other lines, and
    --how many lines were taken off the top (so later lines keep their numbers).
    local function TakeOnlyIfLines(text, firstLine)
        local rest = {}
        local takenFromTop = 0
        local lineIndex = firstLine
        for _, rawLine in ipairs(SplitLines(text)) do
            local condText = string.match(trim(rawLine), "^[Oo]nly [Ii][Ff]%s*:%s*(.-)%s*$")
            if condText == nil then
                rest[#rest + 1] = rawLine
            else
                if #rest == 0 then
                    takenFromTop = takenFromTop + 1
                else
                    --keep a blank line in its place so the lines below keep their numbers.
                    rest[#rest + 1] = ""
                end
                local tree, problems = EncounterScript.ParseCondition(condText)
                local journal = JournalAt(lineIndex)
                local holder = nil
                if journal ~= nil and not journal.sawHeading then
                    holder = journal
                elseif beat ~= nil and BRANCHING_BEAT_KINDS[beat.kind] and entry == nil and option == nil
                    and section == nil and reinforcement == nil and narration == nil and round == nil then
                    holder = beat
                end
                if condText == "" or #problems > 0 then
                    for _, problem in ipairs(problems) do
                        Warn(lineIndex, "%s", T("author.script.branch.only_if_problem", { condition = condText, problem = problem }))
                    end
                    if condText == "" then
                        Warn(lineIndex, "%s", T("author.script.branch.only_if_empty"))
                    end
                elseif holder == nil then
                    Warn(lineIndex, "%s", T("author.script.branch.only_if_misplaced", { condition = condText }))
                elseif holder.onlyIf ~= nil then
                    Warn(lineIndex, "%s", T("author.script.branch.only_if_twice"))
                else
                    holder.onlyIf = { cond = tree, text = condText, line = lineIndex }
                end
            end
            lineIndex = lineIndex + 1
        end
        return trim(table.concat(rest, "\n")), takenFromTop
    end

    --"# Results": "Outcome: total success at 1, partial at 0" and
    --"<condition>: <clauses>" lines. Other lines are notes.
    local function ReadResultsParagraph(text, firstLine)
        local results = result.results
        if results == nil then
            return
        end
        local lineIndex = firstLine
        for _, l in ipairs(SplitLines(text)) do
            local t = trim(l)
            local label, rest = string.match(t, "^([^:]+):%s*(.*)$")
            if label ~= nil and lower(trim(label)) == "outcome" then
                local lc = lower(rest)
                local total = string.match(lc, "total success at (%-?[%d%.]+)") or string.match(lc, "total at (%-?[%d%.]+)")
                local partial = string.match(lc, "partial success at (%-?[%d%.]+)") or string.match(lc, "partial at (%-?[%d%.]+)")
                total, partial = tonumber(total), tonumber(partial)
                if total == nil or partial == nil then
                    Warn(lineIndex, "'Outcome: %s' is not understood (write 'Outcome: total success at 1, partial at 0', scores per hero); the default bars are used", rest)
                elseif partial > total then
                    Warn(lineIndex, "'Outcome:' puts partial success (%s) above total success (%s); the default bars are used", tostring(partial), tostring(total))
                else
                    if results.bars ~= nil then
                        Warn(lineIndex, "'# Results' already has an 'Outcome:' line; this one replaces it")
                    end
                    results.bars = { total = total, partial = partial, line = lineIndex }
                end
            elseif label ~= nil and trim(label) ~= "" then
                local tree, problems = EncounterScript.ParseCondition(label)
                if #problems > 0 then
                    for _, p in ipairs(problems) do
                        Warn(lineIndex, "'# Results' line '%s:': %s; ignored", trim(label), p)
                    end
                else
                    local line = { cond = tree, condText = trim(label), text = trim(rest), effects = EncounterScript.ParseEffects(rest), line = lineIndex }
                    for _, effect in ipairs(line.effects) do
                        if effect.unrecognized then
                            Warn(lineIndex, "unrecognized effect '%s' (shown as text only)", effect.text)
                        end
                    end
                    results.lines[#results.lines + 1] = line
                end
            end
            lineIndex = lineIndex + 1
        end
    end

    local function EnsureRound(lineIndex)
        if round == nil then
            round = { number = 1, line = lineIndex, entries = {}, scaling = {}, implicit = true }
            --only called while a montage beat is open.
            ---@cast beat -nil
            beat.rounds[#beat.rounds + 1] = round
        end
        return round
    end

    --"## The Rushing River (Detour, 5+ Players)" in a Gauntlet: a new section.
    --Trailing "(...)" groups made only of known tags are stripped from the
    --name; "## Custom Event" / "## Custom Event: <label>" is a point where the
    --game may insert an event of its own (kind "event"). The kind of any other
    --section ("challenge", or "choice" once a "Choose together:" line is
    --seen) is settled in FinishNarrative.
    local function StartGauntletSection(title, lineIndex)
        ---@cast beat -nil
        local name = trim(title)
        local tags = {}
        while true do
            local beforeTag, tag = string.match(name, "^(.-)%s*%(([^()]*)%)%s*$")
            if beforeTag == nil or trim(beforeTag) == "" then
                break
            end
            local found, known = {}, true
            for word in string.gmatch(tag, "[^,;]+") do
                local w = trim(word)
                local lw = lower(w)
                local minPlayers, maxPlayers = EncounterScript.ParsePartySizeTag(w)
                if lw == "detour" then
                    found[#found + 1] = { detour = true }
                elseif lw == "spotlight" then
                    found[#found + 1] = { spotlight = true }
                elseif minPlayers ~= nil then
                    found[#found + 1] = { minPlayers = minPlayers, maxPlayers = maxPlayers }
                elseif lw == "required" or lw == "locked" or lw == "temporary" then
                    found[#found + 1] = { montageTag = w }
                else
                    known = false
                    --"(Five Players)", "(5 + players)": meant as a party
                    --size, but it would silently stay part of the name.
                    if string.find(lw, "player", 1, true) or string.find(lw, "hero", 1, true) then
                        Warn(lineIndex, "%s", T("author.script.narrative.size_tag_bad", { tag = w }))
                    end
                end
            end
            if not known or #found == 0 then
                break
            end
            for _, f in ipairs(found) do
                tags[#tags + 1] = f
            end
            name = trim(beforeTag)
        end

        local eventLabel = string.match(name, "^[Cc]ustom%s+[Ee]vent%s*:%s*(.+)$")
        local isEvent = eventLabel ~= nil or lower(name) == "custom event"
        local s = {
            kind = cond(isEvent, "event", "challenge"),
            name = name,
            label = eventLabel ~= nil and trim(eventLabel) or nil,
            round = 1,
            line = lineIndex,
            description = "",
            approach = "",
            consequence = nil,
            options = {},
            --how the section is decided ("Choose together:" /
            --"Choose individually:") and the question it asks.
            mode = "together",
            prompt = "",
        }
        for _, f in ipairs(tags) do
            if f.detour then
                s.detour = true
            elseif f.spotlight then
                --only the hero who took the last test may take this one.
                s.spotlight = true
            elseif f.montageTag ~= nil then
                Warn(lineIndex, "%s", T("author.script.narrative.montage_tag", { section = name, tag = f.montageTag }))
            elseif f.minPlayers ~= nil then
                s.minPlayers = f.minPlayers
                s.maxPlayers = f.maxPlayers
            end
        end
        --no "/" in an id (see the note on montage entry ids). The position
        --keeps every id unique: "s2-the-rapids".
        s.id = string.format("s%d-%s", #beat.gauntletSections + 1, Slug(name))
        beat.gauntletSections[#beat.gauntletSections + 1] = s
        return s
    end

    --A Gauntlet's "Go to: <Section>" lines, taken out of a paragraph: each is
    --handed to `sink(name, lineIndex)`; the other lines come back.
    local function TakeGotoLines(text, firstLine, sink)
        local rest = {}
        local lineIndex = firstLine
        for _, l in ipairs(SplitLines(text)) do
            local target = EncounterScript.ParseGotoLine(l)
            if target ~= nil then
                sink(target, lineIndex)
            else
                rest[#rest + 1] = l
            end
            lineIndex = lineIndex + 1
        end
        return trim(table.concat(rest, "\n"))
    end

    --Record a "Go to:" line on `holder` (a section's own exit or an option's
    --route). The first one counts.
    local function SetGoto(holder, field, target, lineIndex)
        EncounterScript.SetGotoTarget(holder, field, target, lineIndex, Warn)
    end

    --Where a paragraph sat: holder[key] collects {first, last} line spans so
    --the montage builder (EncounterScriptEdit) can rewrite exactly those lines.
    local spanFirst, spanLast = 0, 0
    local function AddSpan(holder, key)
        holder[key] = holder[key] or {}
        local spans = holder[key]
        spans[#spans + 1] = { spanFirst, spanLast }
    end

    local function FlushParagraph()
        if #paragraph == 0 then
            return
        end
        local text = trim(table.concat(paragraph, "\n"))
        spanFirst, spanLast = paragraphLine, paragraphLine + #paragraph - 1
        paragraph = {}
        if text == "" then
            return
        end
        g_parseLine = spanFirst
        local takenFromTop
        text, takenFromTop = TakeOnlyIfLines(text, spanFirst)
        if text == "" then
            return
        end
        --the rest of the paragraph starts lower down by the lines taken.
        spanFirst = spanFirst + takenFromTop
        paragraphLine = paragraphLine + takenFromTop
        --"Track:" declarations sit above the first heading or under "# Part N".
        if beat == nil or beat.kind == "part" then
            text = TakePartLines(text, spanFirst)
            if text == "" then
                return
            end
        end
        if beat == nil then
            --prose before the first beat is ignored (a doc title, notes).
            return
        end
        if beat.kind == "results" then
            ReadResultsParagraph(text, spanFirst)
            return
        end
        if beat.kind == "montage" or beat.kind == "narrative" or beat.kind == "encounter" then
            local atBeatLevel = true
            if beat.kind == "montage" or beat.kind == "narrative" then
                atBeatLevel = entry == nil
            end
            text = TakeWhenLines(text, spanFirst, atBeatLevel)
            if text == "" then
                return
            end
        end
        if beat.kind == "story" then
            beat.text = cond(beat.text == "", text, beat.text .. "\n\n" .. text)
            AddSpan(beat, "textLines")
            return
        end
        if beat.kind == "part" then
            beat.text = cond(beat.text == "", text, beat.text .. "\n\n" .. text)
            return
        end
        if beat.kind == "chapter" then
            if result.chapter ~= nil and result.chapter.line == beat.line then
                EncounterScript.ReadChapterParagraph(result.chapter, text, spanFirst, Warn)
            end
            return
        end
        if beat.kind == "negotiation" then
            EncounterScript.ReadNegotiationParagraph(beat, section, text, spanFirst, Warn)
            return
        end
        if beat.kind == "narrative" then
            --"Unlock: Intelligence" turns on an optional feature of the game
            --mode. It is a line of the beat, not of an option -- the feature
            --arrives with the scene, whatever the party chooses -- so it is
            --matched before the prose branches below and never reaches them.
            local uLabel, uRest = string.match(text, "^([%a][%a \t'%-]*):%s*(.*)$")
            if uLabel ~= nil then
                local feature, wanted = EncounterScript.ParseFeatureUnlock(uLabel, uRest)
                if wanted ~= nil then
                    if feature == nil then
                        Warn(paragraphLine, "%s", T("author.script.unlock.unknown_feature", { feature = tostring(wanted) }))
                    elseif option ~= nil then
                        Warn(option.line or paragraphLine, "%s", T("author.script.unlock.under_option", { feature = feature.name, option = option.name }))
                    else
                        local holder = entry or beat
                        holder.unlocks = holder.unlocks or {}
                        holder.unlocks[#holder.unlocks + 1] = { feature = feature.key, name = feature.name, line = paragraphLine }
                    end
                    return
                end
            end
            --everything else is read as sections, options and the beat's
            --intro by the montage-shaped branches below.
        end
        if beat.kind == "encounter" then
            --"Go to:" anywhere in the fight's beat is where play goes after it.
            text = TakeGotoLines(text, spanFirst, function(target, lineIndex)
                SetGoto(beat, "exit", target, lineIndex)
            end)
            if text == "" then
                return
            end
        end
        if beat.kind == "encounter" and narration ~= nil then
            --inside "## Narration: <Name>": the moment, the versions of the
            --text, and how often it plays. Other prose is the author's notes.
            local lineIndex = paragraphLine
            for _, l in ipairs(SplitLines(text)) do
                local label, rest = string.match(trim(l), "^([%a][%a '%-]*):%s*(.*)$")
                local key = label ~= nil and lower(trim(label)) or nil
                if key == "when" then
                    if narration.whenLine ~= nil then
                        Warn(lineIndex, "%s", T("author.script.narration.second_when", { name = narration.name }))
                    else
                        narration.whenLine = lineIndex
                        narration.whenText = trim(rest)
                        local event, why = EncounterScript.ParseNarrationEvent(rest)
                        if event == nil then
                            Warn(lineIndex, "%s", T("author.script.narration.when_not_understood", { name = narration.name, when = trim(rest), why = why or "" }))
                        else
                            narration.event = event
                        end
                    end
                elseif key == "narrate" or key == "narration" or key == "read" or key == "read aloud" or key == "say" then
                    local said = EncounterScript.ParseShout(rest)
                    if said ~= nil then
                        narration.lines[#narration.lines + 1] = { text = said, line = lineIndex }
                    end
                elseif key == "repeat" or key == "repeats" then
                    if narration.repeatLine ~= nil then
                        Warn(lineIndex, "%s", T("author.script.narration.second_repeat", { name = narration.name }))
                    else
                        narration.repeatLine = lineIndex
                        local r = EncounterScript.ParseNarrationRepeat(rest)
                        if r == nil then
                            Warn(lineIndex, "%s", T("author.script.narration.repeat_not_understood", { name = narration.name, ["repeat"] = trim(rest) }))
                        else
                            narration["repeat"] = r
                        end
                    end
                elseif label ~= nil then
                    Warn(lineIndex, "%s", T("author.script.narration.unknown_label", { name = narration.name, label = trim(label) }))
                else
                    narration.text = cond(narration.text == "", trim(l), narration.text .. "\n" .. trim(l))
                    narration.noteLines = narration.noteLines or {}
                    narration.noteLines[#narration.noteLines + 1] = lineIndex
                end
                lineIndex = lineIndex + 1
            end
            return
        end
        if beat.kind == "encounter" and reinforcement ~= nil then
            --inside "## Reinforcements: <Name>": when they arrive, where they
            --come in, and what they shout. Other prose is the author's notes.
            local lineIndex = paragraphLine
            for _, l in ipairs(SplitLines(text)) do
                local label, rest = string.match(trim(l), "^([%a][%a '%-]*):%s*(.*)$")
                local key = label ~= nil and lower(trim(label)) or nil
                if key == "arrive" or key == "arrives" or key == "arrival" or key == "when" then
                    local schedule = EncounterScript.ParseReinforcementSchedule(rest)
                    if schedule == nil then
                        Warn(lineIndex, "%s", T("author.script.reinforcements.arrive_not_understood", { name = reinforcement.name, arrive = rest }))
                    elseif reinforcement.schedule ~= nil then
                        Warn(lineIndex, "%s", T("author.script.reinforcements.second_arrive", { name = reinforcement.name }))
                    else
                        reinforcement.schedule = schedule
                    end
                    --where it sits, for the script builder (the first one).
                    reinforcement.scheduleLine = reinforcement.scheduleLine or lineIndex
                elseif key == "enter" or key == "enters" or key == "entry" or key == "zone" then
                    local zone = EncounterScript.ParseReinforcementZone(rest)
                    if zone == nil then
                        Warn(lineIndex, "%s", T("author.script.reinforcements.enter_no_zone", { name = reinforcement.name }))
                    else
                        reinforcement.zone = zone
                    end
                    reinforcement.zoneLine = reinforcement.zoneLine or lineIndex
                elseif key == "shout" or key == "shouts" or key == "say" or key == "says" or key == "cry" or key == "yell" then
                    local shout = EncounterScript.ParseShout(rest)
                    if shout ~= nil then
                        reinforcement.shouts[#reinforcement.shouts + 1] = shout
                        reinforcement.shoutLines = reinforcement.shoutLines or {}
                        reinforcement.shoutLines[#reinforcement.shoutLines + 1] = { text = shout, line = lineIndex }
                    end
                elseif label ~= nil then
                    Warn(lineIndex, "%s", T("author.script.reinforcements.unknown_label", { name = reinforcement.name, label = trim(label) }))
                else
                    reinforcement.text = cond(reinforcement.text == "", trim(l), reinforcement.text .. "\n" .. trim(l))
                    reinforcement.noteLines = reinforcement.noteLines or {}
                    reinforcement.noteLines[#reinforcement.noteLines + 1] = lineIndex
                end
                lineIndex = lineIndex + 1
            end
            return
        end
        if beat.kind == "encounter" then
            --"Label: instruction" paragraphs are setup instructions the host
            --runs before spawning the monsters; other prose is notes.
            --One instruction per LINE (adjacent lines are one paragraph).
            --"Victory: ..." is an extra way to win (ParseVictoryInstruction).
            local lineIndex = paragraphLine
            for _, l in ipairs(SplitLines(text)) do
                local label, rest = string.match(trim(l), "^([%a][%a '%-]*):%s*(.*)$")
                if label ~= nil then
                    local instruction
                    if lower(trim(label)) == "victory" then
                        instruction = EncounterScript.ParseVictoryInstruction(rest)
                    elseif EncounterScript.MARK_LABELS[lower(trim(label))] then
                        instruction = EncounterScript.ParseMarkInstruction(rest)
                        if instruction == nil then
                            Warn(lineIndex, "%s", T("author.script.encounter.mark_not_understood"))
                            instruction = { kind = "unknown" }
                        end
                    elseif lower(trim(label)) == "parallax" then
                        instruction = EncounterScript.ParseParallaxInstruction(rest)
                        if instruction == nil then
                            Warn(lineIndex, "%s", T("author.script.encounter.parallax_not_understood", { parallax = rest }))
                            instruction = { kind = "unknown" }
                        end
                    elseif EncounterScript.LEVEL_LABELS[lower(trim(label))] then
                        --a label is otherwise free text ("Trap: Place ..."),
                        --so a "Level:" line that is not a Level stays one.
                        instruction = EncounterScript.ParseHeroLevelInstruction(rest)
                        if instruction == nil then
                            instruction = EncounterScript.ParseSetupInstruction(rest)
                            if instruction == nil then
                                Warn(lineIndex, "%s", T("author.script.encounter.level_not_understood", { level = rest, max = EncounterScript.MAX_HERO_LEVEL }))
                                instruction = { kind = "unknown" }
                            end
                        end
                    elseif EncounterScript.MIN_VICTORIES_LABELS[lower(trim(label))] then
                        instruction = EncounterScript.ParseMinimumVictoriesInstruction(rest)
                        if instruction == nil then
                            Warn(lineIndex, "%s", T("author.script.encounter.min_victories_not_understood", { victories = rest, max = EncounterScript.MAX_MIN_VICTORIES }))
                            instruction = { kind = "unknown" }
                        end
                    elseif EncounterScript.ConsequenceLabel(label) then
                        instruction = EncounterScript.ParseConsequenceInstruction(rest)
                        if instruction ~= nil then
                            local _, consequenceMode = EncounterScript.ConsequenceLabel(label)
                            instruction.mode = consequenceMode
                        end
                        if instruction == nil then
                            Warn(lineIndex, "%s", T("author.script.encounter.consequence_not_understood", { consequence = rest }))
                            instruction = { kind = "unknown" }
                        end
                    elseif EncounterScript.IsAIBehaviorLabel(label) then
                        instruction = EncounterScript.ParseAIBehaviorInstruction(rest)
                    else
                        instruction = EncounterScript.ParseSetupInstruction(rest)
                    end
                    if instruction == nil and lower(trim(label)) == "victory" then
                        Warn(lineIndex, "%s", T("author.script.encounter.victory_not_understood", { victory = rest }))
                        instruction = { kind = "unknown" }
                    elseif instruction == nil then
                        Warn(lineIndex, "%s", T("author.script.encounter.unknown_setup", { label = label, instruction = rest }))
                        instruction = { kind = "unknown" }
                    end
                    instruction.label = trim(label)
                    instruction.text = trim(rest)
                    instruction.line = lineIndex
                    beat.setup[#beat.setup + 1] = instruction
                end
                lineIndex = lineIndex + 1
            end
            return
        end
        if beat.kind ~= "montage" and beat.kind ~= "delve" and beat.kind ~= "narrative" then
            return
        end
        if beat.gauntlet and entry ~= nil then
            --"Go to: <Section>": under an option (or one of its knacks) it is
            --where that option leads; above the first option it is the
            --section's own exit.
            text = TakeGotoLines(text, spanFirst, function(target, lineIndex)
                if option ~= nil then
                    SetGoto(option, "route", target, lineIndex)
                else
                    SetGoto(entry, "exit", target, lineIndex)
                end
            end)
            if text == "" then
                return
            end
            if entry.kind == "event" then
                Warn(paragraphLine, "%s", T("author.script.narrative.event_body", { section = entry.name, text = text }))
                return
            end
            if option == nil then
                --"Party result: median" in an "Everyone rolls:" section: the
                --party shares one result, the middle tier of everyone's rolls.
                local partyResult = string.match(lower(text), "^party result:%s*(.-)%.?%s*$")
                if partyResult ~= nil then
                    if partyResult == "median" or partyResult == "the median" or partyResult == "median tier"
                        or partyResult == "the median tier" or partyResult == "the median roll" then
                        entry.partyResult = "median"
                    elseif partyResult == "best" or partyResult == "the best" or partyResult == "best roll"
                        or partyResult == "the best roll" or partyResult == "highest" or partyResult == "the highest"
                        or partyResult == "highest roll" or partyResult == "the highest roll" then
                        --"Party result: best": the highest total decides for
                        --everyone (a group noticing danger: one sharp eye is enough).
                        entry.partyResult = "best"
                    else
                        Warn(paragraphLine, "%s", T("author.script.narrative.party_result_unknown", { result = trim(text) }))
                    end
                    AddSpan(entry, "partyResultLines")
                    return
                end
                --"Choose together: Which way?" makes the section a party
                --vote, "Choose individually:" a choice per hero, and
                --"Options: ..." only asks the question.
                local label, rest = string.match(text, "^([%a][%a \t'%-]*):%s*(.*)$")
                local mode = label ~= nil and NarrativeMode(label) or nil
                if mode ~= nil then
                    if mode ~= "prompt" then
                        entry.mode = mode
                        entry.modeExplicit = true
                    end
                    rest = trim(rest or "")
                    if rest ~= "" then
                        entry.prompt = cond(entry.prompt == "", rest, entry.prompt .. "\n\n" .. rest)
                    end
                    AddSpan(entry, "promptLines")
                    return
                end
                --any other prose above the first option is the section's
                --own text (FinishNarrative also hands it out as `text`).
                entry.description = cond(entry.description == "", text, entry.description .. "\n\n" .. text)
                AddSpan(entry, "descriptionLines")
                return
            end
        elseif beat.kind == "montage" and not beat.gauntlet then
            --a montage has no routes inside it: a "Go to:" line is where the
            --whole montage leads once it ends (authors write it last).
            text = TakeGotoLines(text, spanFirst, function(target, lineIndex)
                SetGoto(beat, "exit", target, lineIndex)
            end)
            if text == "" then
                return
            end
        end
        if knack ~= nil then
            --prose under a knack heading is that version's description.
            knack.text = cond(knack.text == "", text, knack.text .. "\n\n" .. text)
            AddSpan(knack, "textLines")
            return
        end
        if option ~= nil then
            --"Delve: Forbidden Tomb" on an option: taking the option enters
            --that delve instead of rolling a test.
            local delveName = string.match(text, "^[Dd]elve:%s*(.-)%s*$")
            if delveName ~= nil and delveName ~= "" then
                option.delve = delveName
                option.delveLine = paragraphLine
                return
            end
            option.text = cond(option.text == "", text, option.text .. "\n\n" .. text)
            AddSpan(option, "textLines")
            return
        end
        if entry ~= nil then
            local label, rest = string.match(text, "^(%a+):%s*(.*)$")
            local key = label ~= nil and lower(label) or nil
            if label ~= nil then
                local feature = EncounterScript.ParseFeatureUnlock(label, rest)
                if feature ~= nil then
                    Warn(paragraphLine, "%s", T("author.script.unlock.outside_narrative", { feature = feature.name }))
                    return
                end
            end
            if key == "options" or key == "option" then
                entry.approach = cond(entry.approach == "", rest, entry.approach .. "\n\n" .. rest)
                AddSpan(entry, "approachLines")
                return
            end
            if key == "consequence" or key == "consequences" then
                if entry.kind ~= "threat" then
                    Warn(paragraphLine, "%s", T("author.script.montage.consequence_on_opportunity", { entry = entry.name }))
                    return
                end
                entry.consequence = { text = rest, effects = EncounterScript.ParseEffects(rest), lines = { spanFirst, spanLast } }
                return
            end
            if EncounterScript.IsScalingDirectiveLine(text) then
                Warn(paragraphLine, "%s", T("author.script.montage.scaling_misplaced", { directive = trim(text) }))
                return
            end
            entry.description = cond(entry.description == "", text, entry.description .. "\n\n" .. text)
            AddSpan(entry, "descriptionLines")
            return
        end
        if beat.kind == "delve" then
            --"Order: in sequence" makes the obstacles a story told in the
            --order written (a rescue: the trail, then the cave) instead of
            --random draws; pressing on between them is free.
            local orderText = lower(trim(text))
            if string.match(orderText, "^order:%s*in%s+sequence%.?$") or string.match(orderText, "^order:%s*in%s+order%.?$")
                or string.match(orderText, "^obstacles:%s*in%s+order%.?$") then
                beat.ordered = true
                beat.orderLines = { spanFirst, spanLast }
                return
            end
            --"Chest: every 1-2 obstacles" sets how often a chest turns up;
            --other prose is the delve's own notes.
            local lo, hi = string.match(lower(text), "^chest:%s*every%s+(%d+)%s*%-%s*(%d+)")
            if lo == nil then
                lo = string.match(lower(text), "^chest:%s*every%s+(%d+)")
                hi = lo
            end
            if lo ~= nil then
                lo, hi = tonumber(lo), tonumber(hi)
                if lo < 1 or hi < lo then
                    Warn(paragraphLine, "%s", T("author.script.delve.chest_interval_bad", { text = trim(text) }))
                else
                    beat.chestEvery = { lo, hi }
                end
                beat.chestLines = { spanFirst, spanLast }
                return
            end
            beat.intro = cond(beat.intro == "", text, beat.intro .. "\n\n" .. text)
            AddSpan(beat, "introLines")
            return
        end
        if round ~= nil then
            --directly under a "## Round N" heading: party-size directives
            --("3-5 Players: -1 Opportunity, -1 Threat"), one per LINE.
            --Anything else in the paragraph is still montage prose.
            local leftover = {}
            local lineIndex = paragraphLine
            for _, l in ipairs(SplitLines(text)) do
                local t = trim(l)
                if EncounterScript.IsScalingDirectiveLine(t) then
                    local directive = EncounterScript.ParseScalingDirective(t)
                    if directive == nil then
                        Warn(lineIndex, "%s", T("author.script.montage.scaling_not_understood", { directive = t }))
                    else
                        directive.line = lineIndex
                        round.scaling[#round.scaling + 1] = directive
                    end
                elseif t ~= "" then
                    leftover[#leftover + 1] = t
                end
                lineIndex = lineIndex + 1
            end
            if #leftover == 0 then
                return
            end
            text = table.concat(leftover, "\n")
        else
            --prose mixed into a round's scaling lines has no clean span of its
            --own; only the beat's own intro paragraphs are editable as such.
            AddSpan(beat, "introLines")
        end
        beat.intro = cond(beat.intro == "", text, beat.intro .. "\n\n" .. text)
    end

    local i = 1
    while i <= #lines do
        local raw = lines[i]
        local line = trim(raw)
        g_parseLine = i

        local h1 = string.match(line, "^#%s+(.+)$")
        local h2 = string.match(line, "^##%s+(.+)$")
        local h3 = string.match(line, "^###%s+(.+)$")
        --a longer heading matches the shorter patterns too; disambiguate.
        if h3 ~= nil then h2 = nil; h1 = nil end
        if h2 ~= nil then h1 = nil end
        --Warn when a journal with its own beats is linked inside a section
        --or a beat's opening text, and this document's text carries on after
        --the link: that text would fall into the journal's last beat. A link
        --followed by the next beat heading (the usual layout) is fine.
        for _, span in ipairs(journalSpans) do
            if span.first == i and beat ~= nil then
                local open = entry or section or beat
                if open ~= nil and open.line ~= nil and JournalAt(open.line) == JournalAt(i - 1) and JournalHasBeat(span)
                    and TextFollowsLink(span) then
                    if open == beat then
                        Warn(i - 1, "%s", T("author.script.branch.link_in_beat", { beat = EncounterScript.BeatLabel(beat) }))
                    else
                        Warn(i - 1, "%s", T("author.script.branch.link_in_section", { section = tostring(open.name or open.title or "?") }))
                    end
                end
            end
        end
        if h1 == nil and h2 == nil and h3 == nil and string.match(line, "^####") then
            --deeper headings are prose
            h1, h2, h3 = nil, nil, nil
        end
        if h1 ~= nil or h2 ~= nil or h3 ~= nil then
            knack = nil
        end
        --"#### If you can teleport" under a montage (or delve) option: a
        --knack, the version of the option a hero who meets it takes.
        local knackRequirement = nil
        local h4 = string.match(line, "^####%s+(.+)$")
        if h4 ~= nil and not string.match(line, "^#####") and beat ~= nil and (beat.kind == "montage" or beat.kind == "delve" or beat.kind == "narrative")
            and entry ~= nil and option ~= nil then
            knackRequirement = EncounterScript.ParseKnackHeading(h4)
        end

        if knackRequirement ~= nil then
            FlushParagraph()
            ---@cast option -nil
            ---@cast entry -nil
            local requirement = EncounterScript.ParseRequirement(knackRequirement)
            for _, problem in ipairs(EncounterScript.RequirementProblems(requirement)) do
                Warn(i, "%s", T("author.script.knack_problem", { knack = knackRequirement, problem = problem }))
            end
            knack = { requirementText = knackRequirement, requirement = requirement, line = i, text = "", riders = {} }
            option.knacks = option.knacks or {}
            option.knacks[#option.knacks + 1] = knack
            if option.delve ~= nil then
                Warn(i, "%s", T("author.script.knack_on_delve_option", { option = option.name, knack = knackRequirement }))
            end
            sceneTarget = nil
            if entry.scripted then
                knack.preLines = {}
                sceneTarget = knack.preLines
            end
        elseif h1 ~= nil then
            FlushParagraph()
            --mark the heading after flushing, so an "Only if:" right above it
            --still counts as the journal's header.
            for _, span in ipairs(journalSpans) do
                if i >= span.first and i <= span.last then
                    span.sawHeading = true
                end
            end
            DropPendingGate()
            local title = trim(h1)
            local kind = lower(title)
            local delveName = string.match(title, "^[Dd]elve:%s*(.+)$")
            local negotiationName = string.match(title, "^[Nn]egotiation:%s*(.+)$")
            local storyKey = EncounterScript.STORY_SECTIONS[kind]
            local partNumber, partTitle = EncounterScript.ParsePartHeading(title)
            --"# Montage: The Ambush" names the beat, so a "Go to:" can reach it.
            local beatName = nil
            local namedKind, namedRest = string.match(title, "^(%a+):%s*(.-)%s*$")
            if namedKind ~= nil and NAMED_BEAT_KINDS[lower(namedKind)] and namedRest ~= "" then
                kind = lower(namedKind)
                beatName = namedRest
            end
            if delveName ~= nil then
                kind = "delve"
            elseif negotiationName ~= nil then
                kind = "negotiation"
            elseif storyKey ~= nil then
                kind = "story"
            elseif partNumber ~= nil then
                kind = "part"
            elseif EncounterScript.ParseChapterHeading(title) ~= nil then
                kind = "chapter"
            elseif kind == "results" then
                kind = "results"
            elseif kind ~= "montage" and kind ~= "encounter" and kind ~= "narrative" and kind ~= "negotiation" then
                Warn(i, "%s", T("author.script.unknown_beat", { title = title }))
                kind = "unknown"
            end
            beat = { kind = kind, title = title, line = i, tags = {} }
            if beatName ~= nil then
                beat.name = beatName
            end
            --"go to <Section>" is a clause only where there are sections to go to.
            g_gauntletClauses = kind == "narrative"
            if kind == "montage" then
                beat.intro = ""
                beat.rounds = {}
            elseif kind == "narrative" then
                --a narrative's sections are read by the sectioned parse built
                --for the Gauntlet (see "narrative sections" above
                --FinishNarrative): `gauntlet` marks it, and gauntletSections
                --is the same list as sections. A narrative has no rounds.
                beat.intro = ""
                beat.sections = {}
                beat.gauntlet = true
                beat.gauntletSections = beat.sections
            elseif kind == "encounter" then
                beat.setup = {}
                beat.reinforcements = {}
                beat.narrations = {}
            elseif kind == "negotiation" then
                EncounterScript.NewNegotiationBeat(beat, negotiationName ~= nil and trim(negotiationName) or "")
            end
            if kind == "delve" then
                beat.name = trim(delveName)
                beat.intro = ""
                beat.obstacles = {}
                beat.sections = {}
                beat.chestEvery = { 1, 2 }
                local key = EncounterScript.MatchKey(beat.name)
                if result.delves[key] ~= nil then
                    Warn(i, "%s", T("author.script.delve.second_delve", { delve = beat.name }))
                else
                    result.delves[key] = beat
                end
            elseif kind == "story" then
                ---@cast storyKey string
                beat.key = storyKey
                beat.text = ""
                if result.story[storyKey] ~= nil then
                    Warn(i, "%s", T("author.script.second_story", { title = title }))
                else
                    result.story[storyKey] = beat
                end
            elseif kind == "part" then
                --not a beat: it says which part of a series this script is.
                --Prose under it is the author's own notes.
                beat.number = partNumber
                beat.name = partTitle
                beat.text = ""
                if result.part ~= nil then
                    Warn(i, "%s", T("author.script.second_part", { title = title, part = result.part.number }))
                else
                    result.part = { number = partNumber, title = partTitle, line = i, comingSoon = pendingComingSoon }
                    pendingComingSoon = nil
                end
            elseif kind == "chapter" then
                --not a beat: it makes this script one chapter of a
                --directorless adventure (AdventureRunner.lua). Its lines
                --(Map:, Start:, Next:...) are read by ReadChapterParagraph.
                if result.chapter ~= nil then
                    Warn(i, "a second '# Chapter' heading; only the first is used")
                else
                    result.chapter = { title = EncounterScript.ParseChapterHeading(title), line = i, notes = "" }
                end
            elseif kind == "results" then
                --not a beat: what this part's outcome does to the story,
                --applied once at victory (see "Carrying the story forward").
                if result.results ~= nil then
                    Warn(i, "a second '# Results'; only the first is used")
                else
                    result.results = { line = i, lines = {}, bars = nil }
                end
            else
                result.beats[#result.beats + 1] = beat
            end
            round, entry, section, option = nil, nil, nil, nil
            reinforcement = nil
            narration = nil
            sceneTarget = nil
        elseif h2 ~= nil then
            FlushParagraph()
            sceneTarget = nil
            local title = trim(h2)
            if beat ~= nil and beat.kind == "negotiation" then
                section = EncounterScript.StartNegotiationSection(beat, title, i, Warn)
            elseif beat ~= nil and beat.kind == "delve" then
                entry, option = nil, nil
                local obstacleName = string.match(title, "^[Oo]bstacle:%s*(.+)$")
                local sectionKey = EncounterScript.DELVE_SECTIONS[lower(title)]
                if obstacleName ~= nil then
                    entry = {
                        kind = "obstacle",
                        name = trim(obstacleName),
                        line = i,
                        description = "",
                        approach = "",
                        options = {},
                        delve = beat.name,
                    }
                    --no "/" in an id: see the note on entry.id below.
                    entry.id = string.format("d-%s-%s", Slug(beat.name), Slug(entry.name))
                    beat.obstacles[#beat.obstacles + 1] = entry
                elseif sectionKey ~= nil then
                    --a scene of the delve itself: every line under it plays.
                    entry = {
                        kind = "delvesection",
                        section = sectionKey,
                        name = title,
                        line = i,
                        description = "",
                        approach = "",
                        options = {},
                        scripted = true,
                        sceneLines = {},
                        delve = beat.name,
                    }
                    entry.id = string.format("d-%s-%s", Slug(beat.name), sectionKey)
                    if beat.sections[sectionKey] ~= nil then
                        Warn(i, "%s", T("author.script.delve.section_twice", { delve = beat.name, section = title }))
                    else
                        beat.sections[sectionKey] = entry
                    end
                    sceneTarget = entry.sceneLines
                else
                    Warn(i, "%s", T("author.script.delve.unknown_section", { title = title }))
                end
            elseif beat ~= nil and beat.kind == "encounter" then
                --"## Reinforcements: Golden Hand Gunners": monsters that join
                --the fight on later rounds. Its [[encounter]] islands are the
                --groups that come (several take turns, one per arrival).
                local name = string.match(title, "^[Rr][Ee][Ii][Nn][Ff][Oo][Rr][Cc][Ee][Mm][Ee][Nn][Tt][Ss]?%s*:%s*(.+)$")
                if name == nil and string.match(lower(title), "^reinforcements?$") then
                    name = title
                end
                --"## Narration: <name>": read-aloud text for a moment of the
                --fight (see "combat narration" above ParseNarrationEvent).
                local narrationName = string.match(title, "^[Nn][Aa][Rr][Rr][Aa][Tt][Ii][Oo][Nn]%s*:%s*(.*)$")
                if narrationName == nil and lower(title) == "narration" then
                    narrationName = ""
                end
                narration = nil
                if narrationName ~= nil then
                    reinforcement = nil
                    DropPendingGate()
                    narration = { name = trim(narrationName), line = i, lines = {}, text = "" }
                    if narration.name == "" then
                        narration.name = string.format("Narration %d", #beat.narrations + 1)
                    end
                    --no "/" in an id: it becomes a document key.
                    narration.id = string.format("nr%d-%s", #beat.narrations + 1, Slug(narration.name))
                    beat.narrations[#beat.narrations + 1] = narration
                elseif name == nil then
                    reinforcement = nil
                    DropPendingGate()
                    Warn(i, "%s", T("author.script.encounter.unknown_section", { title = title }))
                else
                    reinforcement = { name = trim(name), line = i, text = "", islands = {}, shouts = {}, gate = pendingGate }
                    pendingGate = nil
                    --no "/" in an id: it becomes a document key (see entry.id).
                    reinforcement.id = string.format("rf%d-%s", #beat.reinforcements + 1, Slug(reinforcement.name))
                    beat.reinforcements[#beat.reinforcements + 1] = reinforcement
                end
            elseif beat ~= nil and beat.gauntlet then
                entry = StartGauntletSection(title, i)
                option = nil
            elseif beat == nil or beat.kind ~= "montage" then
                Warn(i, "%s", T("author.script.section_outside_beat", { title = title }))
            else
                local roundNumber = string.match(lower(title), "^round%s+(%d+)$")
                local entryKind, entryName = string.match(title, "^(%a+):%s*(.+)$")
                entryKind = entryKind ~= nil and lower(entryKind) or nil
                if roundNumber ~= nil then
                    round = { number = tonumber(roundNumber), line = i, entries = {}, scaling = {} }
                    beat.rounds[#beat.rounds + 1] = round
                    entry, option = nil, nil
                elseif entryKind == "opportunity" or entryKind == "threat" then
                    EnsureRound(i)
                    --EnsureRound leaves round set.
                    ---@cast round -nil
                    --"## Opportunity: Hunter's Camp (Required)",
                    --"## Opportunity: Interrogate the Goblin (Locked)",
                    --"## Threat: The Pact (Required, Temporary)": the tags
                    --are stripped from the name (they are never part of it).
                    --(Required) is never removed by a party-size directive;
                    --(Locked) is off the board entirely until an "Unlock
                    --<name>" outcome lets it on; (Temporary) is gone at the
                    --end of the round it appeared in. A parenthesis that is
                    --not a tag is part of the name.
                    local entryTitle = trim(entryName)
                    local tags = {}
                    while true do
                        local beforeTag, tag = string.match(entryTitle, "^(.-)%s*%(([^()]*)%)%s*$")
                        if beforeTag == nil or trim(beforeTag) == "" then
                            break
                        end
                        local found, known = {}, true
                        for word in string.gmatch(tag, "[^,;]+") do
                            word = lower(trim(word))
                            if word == "required" or word == "locked" or word == "temporary" then
                                found[word] = true
                            else
                                known = false
                            end
                        end
                        if not known or next(found) == nil then
                            break
                        end
                        for word in pairs(found) do
                            tags[word] = true
                        end
                        entryTitle = trim(beforeTag)
                    end
                    entry = {
                        kind = entryKind,
                        name = entryTitle,
                        required = tags.required == true,
                        locked = tags.locked == true,
                        temporary = tags.temporary == true,
                        round = round.number,
                        line = i,
                        description = "",
                        approach = "",
                        consequence = nil,
                        options = {},
                    }
                    --NB: an id becomes a KEY in the montage document
                    --(m.vanquished / m.taken / m.expired / m.removed), and
                    --the engine builds its patch paths by joining table keys
                    --with "/" (ScriptSerialize.BuildPathToJson). A "/" inside
                    --a key is therefore read as a path separator by the
                    --server and by every other client, so the write lands
                    --nested and is invisible to everyone but the writer.
                    --Keep ids free of "/" -- Slug() already reduces the name
                    --to [a-z0-9-].
                    entry.id = string.format("r%d-%s-%s", round.number, entryKind, Slug(entry.name))
                    round.entries[#round.entries + 1] = entry
                    option = nil
                else
                    Warn(i, "%s", T("author.script.montage.unknown_section", { title = title }))
                end
            end
        elseif h3 ~= nil then
            FlushParagraph()
            DropPendingGate()
            sceneTarget = nil
            local title = trim(h3)
            if beat ~= nil and beat.kind == "negotiation" then
                Warn(i, "%s", T("author.script.negotiation.option_heading", { title = title }))
            elseif beat ~= nil and beat.kind == "narrative" and entry == nil then
                Warn(i, "%s", T("author.script.narrative.option_outside_section", { title = title }))
            elseif entry == nil then
                Warn(i, "%s", T("author.script.montage.option_outside_entry", { title = title }))
            else
                option = { name = title, line = i, text = "", roll = nil, riders = {} }
                entry.options[#entry.options + 1] = option
                --in a scripted entry, what an option says before its roll
                --is the scene played once it is picked.
                if entry.scripted then
                    option.preLines = {}
                    sceneTarget = option.preLines
                end
            end
        elseif string.match(line, "^%-%-%-+$") and beat ~= nil and (beat.kind == "montage" or beat.kind == "delve" or beat.kind == "narrative") then
            --"---" ends an entry's card text and starts its scene.
            FlushParagraph()
            if entry == nil or option ~= nil then
                Warn(i, "%s", T("author.script.montage.scene_separator_misplaced"))
            else
                if entry.scripted then
                    Warn(i, "%s", T("author.script.montage.second_scene", { kind = entry.kind, entry = entry.name }))
                end
                entry.scripted = true
                entry.sceneLines = entry.sceneLines or {}
                entry.sceneSepLine = entry.sceneSepLine or i
                sceneTarget = entry.sceneLines
            end
        elseif string.match(line, "^%[%[.+%]%]$") then
            --a rich-tag island on a line of its own
            FlushParagraph()
            local tagText = string.match(line, "^%[%[(.+)%]%]$")
            local tagName = lower(string.match(tagText, "^(.-):") or tagText)
            if tagName == "encounter" then
                result.hasEncounterTag = true
            end
            if beat ~= nil then
                beat.tags[#beat.tags + 1] = tagText
                --sceneLine says WHICH [[scene]] this is: its annotation lives
                --on the document the line came from (see ExpandIncludes),
                --keyed by how many of the same tag precede it there.
                if (beat.kind == "montage" or beat.kind == "story" or beat.kind == "negotiation") and tagName == "scene" and beat.sceneTag == nil then
                    beat.sceneTag = tagText
                    beat.sceneLine = i
                end
                --under a "## Round N" heading (above its entries) it is that
                --round's backdrop: the stage swaps to it when the round opens.
                if beat.kind == "montage" and tagName == "scene" and round ~= nil and entry == nil and round.sceneTag == nil then
                    round.sceneTag = tagText
                    round.sceneLine = i
                end
                if beat.kind == "narrative" and tagName == "scene" then
                    --inside a section it is that section's backdrop while the
                    --party is there; above them all it is the beat's.
                    if entry ~= nil then
                        if entry.sceneTag == nil then
                            entry.sceneTag = tagText
                            entry.sceneLine = i
                        end
                    elseif beat.sceneTag == nil then
                        beat.sceneTag = tagText
                        beat.sceneLine = i
                    end
                end
                if tagName == "encounter" and beat.kind == "encounter" and narration ~= nil then
                    Warn(i, "%s", T("author.script.narration.island_inside", { name = narration.name }))
                elseif tagName == "encounter" and beat.kind == "encounter" and reinforcement ~= nil then
                    --a reinforcement group, not the fight's opening line-up.
                    if pendingGate ~= nil then
                        Warn(pendingGate.line, "'When %s:' above one group of reinforcements is ignored; put it above the '## Reinforcements:' heading to gate the whole section", pendingGate.text)
                        pendingGate = nil
                    end
                    reinforcement.islands[#reinforcement.islands + 1] = { tag = tagText, line = i }
                elseif tagName == "encounter" and beat.kind == "encounter" then
                    --the opening fight. Several islands, each but the last
                    --behind a "When <condition>:" gate, are the fight's
                    --variants: the first whose gate holds is the fight.
                    beat.islands = beat.islands or {}
                    local previous = beat.islands[#beat.islands]
                    if previous ~= nil and previous.gate == nil then
                        Warn(i, "this [[encounter]] island comes after one with no 'When' line, so it is never the fight (put a 'When <condition>:' line above every island but the last)")
                    end
                    beat.islands[#beat.islands + 1] = { tag = tagText, line = i, gate = pendingGate }
                    pendingGate = nil
                    if beat.encounterTag == nil then
                        beat.encounterTag = tagText
                        beat.encounterLine = i
                    end
                elseif tagName == "encounter" and beat.encounterTag == nil then
                    beat.encounterTag = tagText
                    beat.encounterLine = i
                end
            end
        elseif string.match(line, "^|") and beat ~= nil and beat.kind == "negotiation" then
            FlushParagraph()
            EncounterScript.ReadNegotiationRuleLine(section, line, i, Warn)
        elseif string.match(line, "^|") and beat ~= nil and beat.kind == "narrative" and option == nil then
            --a narrative's "|" lines belong to an option (its rules, or its
            --power roll): above every option they do nothing.
            FlushParagraph()
            local rulesText = trim(string.gsub(string.match(line, "^|(.*)$") or "", "|%s*$", ""))
            Warn(i, "%s", T("author.script.narrative.rules_outside_option", { rules = rulesText }))
        elseif string.match(line, "^|") then
            --a power roll block: "|Name: Attr" then 3-4 "|tier" lines
            FlushParagraph()
            local name, attr = string.match(line, "^|([^|]+): ([^|]+)$")
            local dice, mystery = EncounterScript.TableHeaderDice(attr)
            --what the line belongs to: the knack being read, else the option.
            local holder = knack or option
            --"|Allow: you can fly" outside a roll block: a rider of the
            --option (or knack) itself -- above its roll, or on a free option.
            local riderEffect, riderReq, riderRound = nil, nil, nil
            if dice == nil then
                riderEffect, riderReq, riderRound = EncounterScript.ParseRiderLine(trim(line))
            end
            local inEntry = entry ~= nil and EncounterScript.IsTestEntryKind(entry.kind)
            local rollHeader = name ~= nil and dice == nil and riderEffect == nil and EncounterScript.IsRollHeaderAttr(attr)
            if riderEffect ~= nil and holder ~= nil and inEntry then
                if riderReq == "" then
                    Warn(i, "%s", T("author.script.rider_no_requirement", { rider = trim(line) }))
                else
                    local requirement = EncounterScript.ParseRequirement(riderReq)
                    for _, problem in ipairs(EncounterScript.RequirementProblems(requirement)) do
                        Warn(i, "%s", problem)
                    end
                    holder.riders = holder.riders or {}
                    holder.riders[#holder.riders + 1] = { effect = riderEffect, text = riderReq, requirement = requirement, round = riderRound, line = i }
                end
            elseif (not rollHeader) and dice == nil and holder ~= nil and holder.roll == nil and inEntry then
                --a clause line under an option with no roll: a FREE option
                --(or free knack), whose clauses apply with no test. Lines
                --after the first rules line are its outcome scene.
                local rulesText = trim(string.gsub(string.match(line, "^|(.*)$") or "", "|%s*$", ""))
                if g_gauntletClauses then
                    rulesText = EncounterScript.HideRouteClauses(rulesText)
                end
                if rulesText ~= "" then
                    local first = holder.free == nil
                    holder.free = holder.free or { text = "", effects = {}, line = i, lines = {} }
                    holder.free.lines[#holder.free.lines + 1] = i
                    holder.free.text = cond(holder.free.text == "", rulesText, holder.free.text .. " " .. rulesText)
                    for _, effect in ipairs(EncounterScript.ParseEffects(rulesText)) do
                        if effect.unrecognized then
                            Warn(i, "unrecognized effect '%s' (shown as text only)", effect.text)
                        end
                        holder.free.effects[#holder.free.effects + 1] = effect
                    end
                    if first and entry ~= nil and entry.scripted then
                        holder.postLines = {}
                        sceneTarget = holder.postLines
                    end
                end
            elseif name ~= nil and dice ~= nil then
                --"|Treasure: 1d6" then one "|1-2: result" row per range: a
                --table rolled on with plain dice (a delve's chest).
                local tableRoll = { name = trim(name), dice = dice, mystery = mystery, rows = {}, line = i }
                local j = i + 1
                while j <= #lines do
                    local rowText = string.match(trim(lines[j]), "^|([^|]*)$")
                    if rowText == nil then
                        break
                    end
                    local lo, hi, what = string.match(trim(rowText), "^(%d+)%s*%-%s*(%d+)%s*:%s*(.*)$")
                    if lo == nil then
                        lo, what = string.match(trim(rowText), "^(%d+)%s*:%s*(.*)$")
                        hi = lo
                    end
                    if lo == nil then
                        Warn(j, "%s", T("author.script.table.bad_row", { row = trim(rowText) }))
                    else
                        local row = { lo = tonumber(lo), hi = tonumber(hi), text = trim(what), line = j }
                        row.effects = EncounterScript.ParseEffects(row.text)
                        for _, effect in ipairs(row.effects) do
                            if effect.unrecognized then
                                Warn(j, "unrecognized effect '%s' (shown as text only)", effect.text)
                            end
                        end
                        tableRoll.rows[#tableRoll.rows + 1] = row
                    end
                    j = j + 1
                end
                tableRoll.lastLine = j - 1
                if entry ~= nil and entry.section == "chest" then
                    if entry.table ~= nil then
                        Warn(i, "%s", T("author.script.delve.chest_second_table", { table = trim(name) }))
                    else
                        entry.table = tableRoll
                    end
                elseif entry ~= nil and EncounterScript.IsTestEntryKind(entry.kind) then
                    --a montage entry's (or delve obstacle's) own table, rolled
                    --on by a "roll twice on <name>" clause in one of its tiers.
                    local key = EncounterScript.MatchKey(tableRoll.name)
                    entry.tables = entry.tables or {}
                    if entry.tables[key] ~= nil then
                        Warn(i, "%s", T("author.script.table.second_table", { kind = entry.kind, entry = entry.name, table = trim(name) }))
                    else
                        tableRoll.line = i
                        entry.tables[key] = tableRoll
                    end
                else
                    Warn(i, "%s", T("author.script.table.misplaced", { table = trim(name), dice = dice }))
                end
                i = j - 1
            elseif name == nil then
                Warn(i, "%s", T("author.script.roll.bad_header"))
            else
                --"|Search the Body: Intuition (Search) -> Interrupted" (or a
                --"|Interrupted" line in the block): a fake roll. The dice are
                --thrown and fade mid-throw; it never lands (EncounterGauntlet).
                local interrupted = false
                local bareAttr = string.match(attr, "^(.-)%s*%-+>%s*[Ii][Nn][Tt][Ee][Rr][Rr][Uu][Pp][Tt][Ee][Dd]%s*$")
                if bareAttr ~= nil then
                    attr = bareAttr
                    interrupted = true
                end
                local tiers = {}
                local tierLines = {}
                local riders = {}
                local j = i + 1
                while j <= #lines do
                    local tierText = string.match(trim(lines[j]), "^|([^|]*)$")
                    if tierText == nil then
                        break
                    end
                    if lower(trim(tierText)) == "interrupted" then
                        interrupted = true
                        j = j + 1
                        goto continue_tier
                    end
                    --"|Tinkerer's Wares: 1d6" starts a dice table, even with
                    --no blank line between it and the roll above.
                    if EncounterScript.TableHeaderDice(string.match(trim(tierText), "^[^|]+:%s*(.-)$")) ~= nil then
                        break
                    end
                    --"|Edge: you speak Caelian" is a rider, not a tier
                    local effect, requirementText, riderRound = EncounterScript.ParseRiderLine(trim(tierText))
                    if effect ~= nil then
                        if requirementText == "" then
                            Warn(j, "%s", T("author.script.rider_no_requirement", { rider = trim(tierText) }))
                        else
                            local requirement = EncounterScript.ParseRequirement(requirementText)
                            for _, problem in ipairs(EncounterScript.RequirementProblems(requirement)) do
                                Warn(j, "%s", problem)
                            end
                            riders[#riders + 1] = { effect = effect, text = requirementText, requirement = requirement, round = riderRound, line = j }
                        end
                    elseif #tiers >= 4 then
                        break
                    else
                        tiers[#tiers + 1] = trim(tierText)
                        tierLines[#tiers] = j
                    end
                    j = j + 1
                    ::continue_tier::
                end
                if interrupted and not (beat ~= nil and beat.gauntlet) then
                    Warn(i, "%s", T("author.script.roll.interrupted_outside", { roll = trim(name) }))
                    interrupted = false
                end
                if interrupted then
                    --its tiers only dress the roll dialog (it never lands), so
                    --none are needed: missing ones read "?".
                    for t = #tiers + 1, 3 do
                        tiers[t] = "?"
                    end
                    if #tiers > 3 then
                        Warn(tierLines[4] or i, "%s", T("author.script.roll.interrupted_critical", { roll = trim(name) }))
                        tiers[4] = nil
                    end
                end
                if #tiers < 3 then
                    Warn(i, "%s", T("author.script.roll.too_few_tiers", { roll = trim(name), tiers = #tiers }))
                elseif holder == nil then
                    Warn(i, "%s", T("author.script.roll.outside_option", { roll = trim(name) }))
                elseif holder.roll ~= nil then
                    Warn(i, "%s", T("author.script.roll.second_roll", { option = (option or {}).name or "?", roll = trim(name) }))
                elseif holder.free ~= nil then
                    Warn(i, "%s", T("author.script.roll.after_rules", { option = (option or {}).name or "?", rules = holder.free.text, roll = trim(name) }))
                else
                    --every montage test has a critical (natural 19-20). One
                    --the author did not write is tier 3 plus a hero token.
                    local critAuto = false
                    if #tiers == 3 and not interrupted then
                        tiers[4] = EncounterScript.AutoCriticalText(select(2, EncounterScript.SplitTeaser(tiers[3])))
                        critAuto = true
                    end
                    --line / tierLines / lastLine: where the block sits (tierLines
                    --has no entry for an automatic critical), for EncounterScriptEdit.
                    local roll = { name = trim(name), attr = trim(attr), tiers = tiers, teasers = {}, effects = {}, riders = riders, critAuto = critAuto,
                        line = i, tierLines = tierLines, lastLine = j - 1 }
                    for t, tierText in ipairs(tiers) do
                        local teaser, fullText = EncounterScript.SplitTeaser(tierText)
                        if g_gauntletClauses then
                            fullText = EncounterScript.HideRouteClauses(fullText)
                        end
                        if teaser == "" then
                            Warn(i + t, "%s", T("author.script.roll.empty_teaser", { tier = t, roll = trim(name) }))
                            teaser = nil
                        end
                        tiers[t] = fullText
                        roll.teasers[t] = teaser
                        roll.effects[t] = EncounterScript.ParseEffects(fullText)
                        if interrupted then
                            --an interrupted roll never lands: its tier text is
                            --only ever read as a teaser, and nothing in it applies.
                            for _, effect in ipairs(roll.effects[t]) do
                                if not effect.unrecognized and effect.kind ~= "narrative" then
                                    Warn(tierLines[t] or i, "%s", T("author.script.roll.interrupted_effect", { roll = trim(name), clause = effect.text }))
                                    break
                                end
                            end
                            roll.effects[t] = {}
                        else
                            for _, effect in ipairs(roll.effects[t]) do
                                --an automatic critical repeats tier 3, which has warned already.
                                if effect.unrecognized and not (critAuto and t == 4) then
                                    Warn(i + t, "unrecognized effect '%s' (shown as text only)", effect.text)
                                end
                            end
                        end
                    end
                    roll.interrupted = interrupted or nil
                    holder.roll = roll
                    --and what it says after the roll plays once it lands.
                    if entry ~= nil and entry.scripted then
                        holder.postLines = {}
                        sceneTarget = holder.postLines
                    end
                end
                i = j - 1
            end
        elseif sceneTarget ~= nil and line ~= "" then
            --one scene step per line. The entry's own "Options:" and
            --"Consequence:" paragraphs still mean what they always did.
            local label = string.match(line, "^(%a+):")
            label = label ~= nil and lower(label) or nil
            local gotoTarget = (beat ~= nil and beat.gauntlet and entry ~= nil) and EncounterScript.ParseGotoLine(line) or nil
            if gotoTarget ~= nil then
                --a Gauntlet route among scene lines: the section's exit while
                --its arrival scene is read, else the option's.
                ---@cast entry -nil
                if sceneTarget == entry.sceneLines or option == nil then
                    SetGoto(entry, "exit", gotoTarget, i)
                else
                    SetGoto(option, "route", gotoTarget, i)
                end
            elseif sceneTarget == (entry ~= nil and entry.sceneLines or nil)
                and (label == "options" or label == "option" or label == "consequence" or label == "consequences") then
                FlushParagraph()
                paragraph = { line }
                paragraphLine = i
                FlushParagraph()
            elseif option ~= nil and sceneTarget == option.preLines and string.match(line, "^[Dd]elve:%s*.+$") then
                --taking this option enters a delve (see FlushParagraph).
                option.delve = trim(string.match(line, "^[Dd]elve:%s*(.+)$"))
                option.delveLine = i
            else
                sceneTarget[#sceneTarget + 1] = { text = line, line = i }
            end
        elseif line == "" then
            FlushParagraph()
        else
            --an "if ... then" scene block in an entry with no "---" is read as
            --card text and shown to players as-is, so say how to fix it.
            if entry ~= nil and not entry.scripted and not warnedNoSceneSep[entry]
                and string.match(lower(line), "^if%s.+%sthen$") then
                warnedNoSceneSep[entry] = true
                Warn(i, "%s", T("author.script.scene.no_separator", { kind = entry.kind, entry = entry.name }))
            end
            if #paragraph == 0 then
                paragraphLine = i
            end
            paragraph[#paragraph + 1] = line
        end
        i = i + 1
    end
    FlushParagraph()
    g_gauntletClauses = false

    --scenes: compiled once the whole entry has been read, because speech is
    --recognized from the characters the entry brings on anywhere in it. A
    --delve's obstacles and sections are compiled the same way.
    local scripted = {}
    for _, b in ipairs(result.beats) do
        for _, e in ipairs(EncounterScript.MontageEntries(b)) do
            scripted[#scripted + 1] = e
        end
        for _, e in ipairs(EncounterScript.GauntletSections(b)) do
            scripted[#scripted + 1] = e
        end
    end
    for _, d in pairs(result.delves) do
        for _, e in ipairs(d.obstacles) do
            scripted[#scripted + 1] = e
        end
        for _, e in pairs(d.sections) do
            scripted[#scripted + 1] = e
        end
    end
    do
        --every list of scene lines an entry has (arrival, options, knacks).
        local function SceneLists(e)
            local lists = { e.sceneLines }
            for _, o in ipairs(e.options) do
                lists[#lists + 1] = o.preLines
                lists[#lists + 1] = o.postLines
                for _, k in ipairs(o.knacks or {}) do
                    lists[#lists + 1] = k.preLines
                    lists[#lists + 1] = k.postLines
                end
            end
            return lists
        end
        --a narrative's cast stays on stage from section to section, so a
        --section knows every character the beat brings on anywhere: "Sailor
        --Revenant exits" (or speaks) in a later section than its entrance.
        local beatActors = {}
        for _, b in ipairs(result.beats) do
            if b.gauntlet then
                local lists = {}
                for _, e in ipairs(EncounterScript.GauntletSections(b)) do
                    if e.scripted then
                        for _, list in ipairs(SceneLists(e)) do
                            lists[#lists + 1] = list
                        end
                    end
                end
                local shared = EncounterScript.SceneActors(lists)
                for _, e in ipairs(EncounterScript.GauntletSections(b)) do
                    beatActors[e] = shared
                end
            end
        end
        for _, e in ipairs(scripted) do
            if e.scripted then
                e.actors = EncounterScript.SceneActors(SceneLists(e))
                for key, actor in pairs(beatActors[e] or {}) do
                    if e.actors[key] == nil then
                        e.actors[key] = actor
                    end
                end
                e.scene = EncounterScript.CompileScene(e.sceneLines, e.actors, "intro", Warn)
                local optionKeys = {}
                for _, o in ipairs(e.options) do
                    optionKeys[EncounterScript.MatchKey(o.name)] = true
                end
                for _, o in ipairs(e.options) do
                    o.preScene = EncounterScript.CompileScene(o.preLines, e.actors, "option", Warn)
                    o.postScene = EncounterScript.CompileScene(o.postLines, e.actors, "outcome", Warn)
                    for _, k in ipairs(o.knacks or {}) do
                        if k.preLines ~= nil then
                            k.preScene = EncounterScript.CompileScene(k.preLines, e.actors, "option", Warn)
                        end
                        if k.postLines ~= nil then
                            k.postScene = EncounterScript.CompileScene(k.postLines, e.actors, "outcome", Warn)
                        end
                    end
                end
                --"PC chose X" has to name one of this entry's options.
                local function CheckChose(steps)
                    for _, step in ipairs(steps or {}) do
                        if step.kind == "if" then
                            for _, branch in ipairs(step.branches) do
                                local function Visit(node)
                                    if node == nil then
                                        return
                                    end
                                    if node.op == "chose" and not optionKeys[EncounterScript.MatchKey(node.name)] then
                                        Warn(step.line, "%s", T("author.script.scene.chose_unknown_option", { option = node.name, entry = e.name }))
                                    end
                                    Visit(node.a)
                                    Visit(node.b)
                                end
                                Visit(branch.cond)
                                CheckChose(branch.steps)
                            end
                            CheckChose(step.elseSteps)
                        end
                    end
                end
                CheckChose(e.scene)
                for _, o in ipairs(e.options) do
                    CheckChose(o.preScene)
                    CheckChose(o.postScene)
                    for _, k in ipairs(o.knacks or {}) do
                        CheckChose(k.preScene)
                        CheckChose(k.postScene)
                    end
                end
            end
        end
    end

    --post-parse checks
    for _, b in ipairs(result.beats) do
        if b.gauntlet then
            EncounterScript.FinishNarrative(b, Warn)
        elseif b.kind == "montage" then
            if #b.rounds == 0 then
                Warn(b.line, "%s", T("author.script.montage.empty"))
            end
            local edgeTargets = EncounterScript.EdgeTargetEntries(b)
            for _, r in ipairs(b.rounds) do
                for _, d in ipairs(r.scaling or {}) do
                    for kind, n in pairs(d.removals) do
                        local pool = 0
                        for _, e in ipairs(r.entries) do
                            if e.kind == kind and not e.required and not e.locked and not edgeTargets[e.id] then
                                pool = pool + 1
                            end
                        end
                        if n > pool then
                            Warn(d.line, "%s", T("author.script.montage.scaling_too_many", { directive = d.text, drops = n, kind = kind, round = r.number, pool = pool }))
                        end
                    end
                end
                for _, e in ipairs(r.entries) do
                    if #e.options == 0 then
                        Warn(e.line, "%s", T("author.script.montage.entry_no_options", { kind = e.kind, entry = e.name }))
                    end
                    for _, o in ipairs(e.options) do
                        if o.delve ~= nil then
                            if result.delves[EncounterScript.MatchKey(o.delve)] == nil then
                                Warn(o.delveLine or o.line, "%s", T("author.script.delve.missing", { option = o.name, delve = o.delve }))
                            end
                            if o.roll ~= nil then
                                Warn(o.line, "%s", T("author.script.delve.option_roll_ignored", { option = o.name }))
                            end
                        elseif o.roll == nil and o.free == nil then
                            Warn(o.line, "%s", T("author.script.montage.option_no_rules", { option = o.name }))
                        end
                        EncounterScript.CheckOptionKnacks(o, Warn)
                    end
                    if e.kind == "threat" and e.consequence == nil then
                        Warn(e.line, "%s", T("author.script.montage.threat_no_consequence", { threat = e.name }))
                    end
                    if e.consequence ~= nil then
                        for _, effect in ipairs(e.consequence.effects) do
                            if effect.unrecognized then
                                Warn(e.line, "unrecognized consequence '%s' (shown as text only)", effect.text)
                            end
                        end
                    end
                end
            end
        end
        if b.kind == "montage" then
            --Clauses that name something else in the montage have to
            --find it: an "Unlock <name>" that names no "(Locked)" entry
            --does nothing, a locked entry nothing unlocks is a card the
            --party can never be shown, and an "Edge on <name>" that names
            --no "### option" is an edge nobody will ever get.
            local locked = {}
            local unlocks = {}
            local optionNames = {}
            for _, e in ipairs(EncounterScript.MontageEntries(b)) do
                if e.locked then
                    locked[EncounterScript.MatchKey(e.name)] = true
                end
                for _, o in ipairs(e.options) do
                    optionNames[EncounterScript.MatchKey(o.name)] = true
                end
            end
            local function CheckReferences(effects, atLine, entry)
                for _, effect in ipairs(effects or {}) do
                    if effect.kind == "rolltable" then
                        if entry == nil or (entry.tables or {})[effect.key] == nil then
                            Warn(atLine, "%s", T("author.script.montage.roll_table_unknown", { clause = effect.text, table = effect.name }))
                        end
                    elseif effect.kind == "unlock" then
                        if not locked[effect.key] then
                            Warn(atLine, "%s", T("author.script.montage.unlock_unknown_entry", { clause = effect.text }))
                        else
                            unlocks[effect.key] = true
                        end
                    elseif effect.kind == "testmod" and not optionNames[effect.key] then
                        Warn(atLine, "%s", T("author.script.montage.test_mod_unknown_option", { clause = effect.text }))
                    end
                end
            end
            for _, e in ipairs(EncounterScript.MontageEntries(b)) do
                if e.consequence ~= nil then
                    CheckReferences(e.consequence.effects, e.line, e)
                end
                for _, o in ipairs(e.options) do
                    for _, effects in ipairs(EncounterScript.OptionEffectLists(o)) do
                        CheckReferences(effects, o.line, e)
                    end
                end
                for _, tableRoll in pairs(e.tables or {}) do
                    for _, row in ipairs(tableRoll.rows or {}) do
                        CheckReferences(row.effects, row.line, e)
                    end
                end
            end
            --"When the party chose X: unlock Y" under the montage heading
            --unlocks a card as the montage starts.
            for _, line in ipairs(b.when or {}) do
                CheckReferences(line.effects, line.line, nil)
            end
            for _, e in ipairs(EncounterScript.MontageEntries(b)) do
                if e.locked and not unlocks[EncounterScript.MatchKey(e.name)] then
                    Warn(e.line, "%s", T("author.script.montage.locked_never_unlocked", { kind = e.kind, entry = e.name }))
                end
            end
        elseif b.kind == "negotiation" then
            EncounterScript.FinishNegotiation(b, Warn)
        elseif b.kind == "encounter" then
            if b.encounterTag == nil then
                Warn(b.line, "%s", T("author.script.encounter.no_island"))
            end
            for _, r in ipairs(b.reinforcements or {}) do
                if r.schedule == nil then
                    Warn(r.line, "%s", T("author.script.reinforcements.no_arrive", { name = r.name }))
                end
                if #r.islands == 0 then
                    Warn(r.line, "%s", T("author.script.reinforcements.no_island", { name = r.name }))
                end
                if r.zone == nil then
                    Warn(r.line, "%s", T("author.script.reinforcements.no_enter", { name = r.name }))
                end
            end
            for _, n in ipairs(b.narrations or {}) do
                if n.whenLine == nil then
                    Warn(n.line, "%s", T("author.script.narration.no_when", { name = n.name }))
                end
                if #n.lines == 0 then
                    Warn(n.line, "%s", T("author.script.narration.no_lines", { name = n.name }))
                end
            end
        end
    end

    --A pool nothing unlocked is a clause that will silently do nothing: the
    --Intelligence the party earned would have nowhere to go and no screen to
    --spend it on. Warn once, naming the first clause that wants it.
    local features = EncounterScript.UnlockedFeatures(result)
    if not features.intelligence then
        local found = nil
        local function Scan(effects, line)
            for _, effect in ipairs(effects or {}) do
                if effect.kind == "intelligence" and found == nil then
                    found = { text = effect.text, line = line }
                end
            end
        end
        for _, b in ipairs(result.beats) do
            for _, sec in ipairs(b.sections or {}) do
                for _, o in ipairs(sec.options or {}) do
                    for _, effects in ipairs(EncounterScript.OptionEffectLists(o)) do
                        Scan(effects, o.line or sec.line)
                    end
                end
            end
            for _, e in ipairs(EncounterScript.MontageEntries(b)) do
                if e.consequence ~= nil then
                    Scan(e.consequence.effects, e.line)
                end
                for _, o in ipairs(e.options or {}) do
                    for _, effects in ipairs(EncounterScript.OptionEffectLists(o)) do
                        Scan(effects, o.line)
                    end
                end
            end
        end
        if found ~= nil then
            Warn(found.line or 0, "%s", T("author.script.intelligence_not_unlocked", { clause = found.text }))
        end
    end

    --delves: something to meet, a way to be rewarded, and tests to take.
    for _, d in pairs(result.delves) do
        if #d.obstacles == 0 then
            Warn(d.line, "%s", T("author.script.delve.no_obstacles", { delve = d.name }))
        end
        local chest = d.sections.chest
        if chest == nil then
            --an in-order delve is a story; its rewards are in its tiers.
            if not d.ordered then
                Warn(d.line, "%s", T("author.script.delve.no_chest", { delve = d.name }))
            end
        elseif chest.table == nil then
            Warn(chest.line, "%s", T("author.script.delve.chest_no_table", { delve = d.name }))
        end
        if d.sections.finish ~= nil and not d.ordered then
            Warn(d.sections.finish.line, "%s", T("author.script.delve.finish_unordered", { section = d.sections.finish.name }))
        end
        for _, sec in pairs(d.sections) do
            if #sec.options > 0 then
                Warn(sec.line, "%s", T("author.script.delve.section_options", { section = sec.name, delve = d.name }))
            end
        end
        for _, e in ipairs(d.obstacles) do
            if #e.options == 0 then
                Warn(e.line, "%s", T("author.script.delve.obstacle_no_options", { obstacle = e.name }))
            end
            for _, o in ipairs(e.options) do
                if o.roll == nil and o.free == nil then
                    Warn(o.line, "%s", T("author.script.delve.option_no_rules", { option = o.name }))
                end
                EncounterScript.CheckOptionKnacks(o, Warn)
                if o.delve ~= nil then
                    Warn(o.delveLine or o.line, "%s", T("author.script.delve.option_nested_delve", { option = o.name, delve = o.delve }))
                    o.delve = nil
                end
                --A delve never shows a dice roll, so a dice amount here would
                --be rolled out of sight. Ask the author for a flat number.
                for _, effects in ipairs(EncounterScript.OptionEffectLists(o)) do
                    for _, effect in ipairs(effects or {}) do
                        if effect.dice ~= nil then
                            Warn(o.line, "%s", T("author.script.delve.obstacle_dice", { option = o.name, clause = effect.text or effect.dice }))
                        end
                    end
                end
            end
        end
    end

    DropPendingGate()
    if pendingComingSoon ~= nil then
        Warn(pendingComingSoon.line, "'Coming soon' only works in a series part (a document with a '# Part N' heading); ignored")
    end
    --a "Secret result:" line anywhere else is read as prose.
    for i, l in ipairs(lines) do
        if not secretLines[i] and string.match(trim(l), "^[Ss]ecret [Rr]esult:") then
            Warn(i, "'Secret result:' goes above the first heading or under '# Part N'; here it is shown as text")
        end
    end
    --The journals that hold a beat, outermost first.
    local function EnclosingJournals(beat)
        local enclosing = {}
        for _, span in ipairs(journalSpans) do
            if beat.line >= span.first and beat.line <= span.last then
                enclosing[#enclosing + 1] = span
            end
        end
        table.sort(enclosing, function(left, right) return left.first < right.first end)
        return enclosing
    end
    --Each beat's "play only if" condition: every enclosing journal's header
    --and the beat's own line must all hold (`playIf`, nil = always plays).
    for _, beat in ipairs(result.beats) do
        if BRANCHING_BEAT_KINDS[beat.kind] and beat.line ~= nil then
            local parts = {}
            for _, span in ipairs(EnclosingJournals(beat)) do
                if span.onlyIf ~= nil then
                    parts[#parts + 1] = span.onlyIf
                end
            end
            if beat.onlyIf ~= nil then
                parts[#parts + 1] = beat.onlyIf
            end
            if #parts > 0 then
                local tree = parts[1].cond
                for i = 2, #parts do
                    tree = { op = "and", a = tree, b = parts[i].cond }
                end
                beat.playIf = tree
                beat.playIfParts = parts
            end
        end
    end
    --A beat alone in its journal with no name of its own takes the journal's.
    for _, beat in ipairs(result.beats) do
        if BRANCHING_BEAT_KINDS[beat.kind] and beat.line ~= nil and beat.name == nil then
            local enclosing = EnclosingJournals(beat)
            local own = enclosing[#enclosing]
            if own ~= nil and own.name ~= nil then
                local count = 0
                for _, other in ipairs(result.beats) do
                    if BRANCHING_BEAT_KINDS[other.kind] and other.line ~= nil and other.line >= own.first and other.line <= own.last then
                        count = count + 1
                    end
                end
                --a journal named after an ending would turn the beat into one.
                local key = EncounterScript.MatchKey(own.name)
                if count == 1 and key ~= "end" and EncounterScript.BEAT_ENDS[key] == nil then
                    beat.name = own.name
                    beat.nameFromJournal = true
                end
            end
        end
    end
    for _, span in ipairs(journalSpans) do
        if span.onlyIf ~= nil and not span.sawHeading then
            Warn(span.onlyIf.line, "%s", T("author.script.branch.only_if_no_beat", { journal = tostring(span.name or "?") }))
        end
    end
    --Every "Go to:" that leaves its beat must name a beat, Conclusion or
    --Defeat; one naming nothing is an error. Narrative routes that matched
    --no section were saved for this check.
    local beatKeys = { conclusion = true, defeat = true }
    for _, beat in ipairs(result.beats) do
        if BRANCHING_BEAT_KINDS[beat.kind] and beat.name ~= nil and beat.name ~= "" then
            beatKeys[EncounterScript.MatchKey(beat.name)] = true
        end
    end
    for _, beat in ipairs(result.beats) do
        for _, target in ipairs(beat.outsideTargets or {}) do
            if not beatKeys[target.key] then
                Error(target.line, T("author.script.branch.goto_no_beat", { name = target.name }))
            else
                --taking this route ends the narrative (GauntletLeave reads it).
                beat.leavesTo = beat.leavesTo or {}
                beat.leavesTo[target.key] = true
            end
        end
        local exits = {}
        if beat.exit ~= nil then
            exits[#exits + 1] = beat.exit
        end
        for _, offer in pairs(beat.offers or {}) do
            if type(offer) == "table" and offer.exit ~= nil then
                exits[#exits + 1] = offer.exit
            end
        end
        for _, exit in ipairs(exits) do
            if not beatKeys[exit.key] then
                Error(exit.line, T("author.script.branch.goto_no_beat", { name = exit.name }))
            end
        end
    end
    EncounterScript.CheckBranches(result, Warn, Error)
    EncounterScript.CheckStory(result, Warn)

    --implicit encounter: no beats at all, but an [[encounter]] island
    if #result.beats == 0 and result.hasEncounterTag then
        result.beats[1] = { kind = "encounter", title = "Encounter", line = 0, tags = { "encounter" }, setup = {}, implicit = true }
    end

    return result
end

--Story text with "If <condition>:" / "Otherwise:" / "End" lines (a Town
--Gate, a Conclusion, a narrative section) -> a list of blocks:
--  { kind = "text", lines = {...} }
--  { kind = "if", line, branches = { { cond, condText, lines }, ... }, elseLines }
--or nil when the text has no such lines. `warn(fmt, ...)` reports problems.
--A line only opens a block when its condition parses, so prose that starts
--with "If" and ends in a colon stays prose.
function EncounterScript.ParseStoryBlocks(text, warn)
    local blocks = {}
    local current = nil  --the "if" block being read
    local target = nil   --the line list lines go to
    local found = false
    local function TextTarget()
        local last = blocks[#blocks]
        if last == nil or last.kind ~= "text" then
            last = { kind = "text", lines = {} }
            blocks[#blocks + 1] = last
        end
        return last.lines
    end
    local function Condition(condText)
        if condText == nil then
            return nil
        end
        local tree, problems = EncounterScript.ParseCondition(condText)
        if #problems > 0 then
            return nil
        end
        return tree
    end
    for raw in string.gmatch((text or "") .. "\n", "([^\n]*)\n") do
        local t = trim(raw)
        local lc = lower(t)
        local elseifText = string.match(t, "^[Ee][Ll][Ss][Ee]%s*[Ii][Ff]%s+(.-):$") or string.match(t, "^[Oo]therwise,?%s+[Ii][Ff]%s+(.-):$")
        local ifText = elseifText == nil and string.match(t, "^[Ii][Ff]%s+(.-):$") or nil
        local elseifTree = Condition(elseifText)
        local ifTree = Condition(ifText)
        if elseifTree ~= nil and current ~= nil then
            local branch = { cond = elseifTree, condText = trim(elseifText), lines = {} }
            current.branches[#current.branches + 1] = branch
            target = branch.lines
            found = true
        elseif ifTree ~= nil then
            if current ~= nil then
                warn("'If %s:' opens before the 'If' above it was closed with 'End'; that one ends here", trim(ifText))
            end
            local branch = { cond = ifTree, condText = trim(ifText), lines = {} }
            current = { kind = "if", branches = { branch } }
            blocks[#blocks + 1] = current
            target = branch.lines
            found = true
        elseif current ~= nil and (lc == "otherwise" or lc == "otherwise:" or lc == "else" or lc == "else:") then
            current.elseLines = {}
            target = current.elseLines
        elseif current ~= nil and (lc == "end" or lc == "end if" or lc == "endif") then
            current = nil
            target = nil
        else
            local list = target or TextTarget()
            list[#list + 1] = raw
        end
    end
    if current ~= nil then
        warn("an 'If ...:' is never closed with 'End'; it runs to the end of the text")
    end
    if not found then
        return nil
    end
    return blocks
end

--The text story blocks read as for this story: each "If" block shows its
--first branch whose condition holds, else its "Otherwise" lines. With no
--story at all (story == nil: the town before a party, a publisher), every
--"If" shows its "Otherwise" lines.
function EncounterScript.ResolveStoryBlocks(blocks, story)
    local out = {}
    local function Add(lines)
        for _, l in ipairs(lines or {}) do
            out[#out + 1] = l
        end
    end
    for _, block in ipairs(blocks or {}) do
        if block.kind == "text" then
            Add(block.lines)
        else
            local taken = nil
            if story ~= nil then
                for _, branch in ipairs(block.branches) do
                    if EncounterScript.EvalStoryCondition(branch.cond, story) then
                        taken = branch.lines
                        break
                    end
                end
            end
            Add(taken or block.elseLines)
        end
    end
    local text = table.concat(out, "\n")
    text = string.gsub(text, "\n%s*\n[%s\n]*", "\n\n")
    return trim(text)
end

--A story section's or narrative section's text for this story (holder =
--parse.story.<key>, or a narrative section).
function EncounterScript.ResolveStoryText(holder, story)
    if holder == nil then
        return ""
    end
    if holder.storyBlocks == nil then
        return holder.text or ""
    end
    return EncounterScript.ResolveStoryBlocks(holder.storyBlocks, story)
end

--The line to show players when a result raises a track marked Secret:
--the script's "Secret result:" line, else the general one. nil when no
--Secret track rises (a hidden track without the mark never shows it).
function EncounterScript.SecretResultLine(effects)
    for _, effect in ipairs(effects or {}) do
        local line = effect.kind == "track" and (effect.delta or 0) > 0 and g_secretTrackKeys[effect.key] or nil
        if type(line) == "string" then
            return line
        elseif line == true then
            return T("montage.effect.secret")
        end
    end
    return nil
end

--Evaluate a condition made only of story atoms (When lines, gates, "#
--Results", story text). A hero or roll atom is false here.
function EncounterScript.EvalStoryCondition(tree, story)
    return EncounterScript.EvalCondition(tree, function(node)
        return EncounterScript.EvalStoryAtom(node, story) == true
    end, nil)
end

--Call fn(tree, line, where) for every condition in a parse: scenes
--("scene"), "Only if:" lines ("onlyif"), When lines ("when"), island and reinforcement gates ("gate"),
--"# Results" lines ("results") and story text ("text").
function EncounterScript.ForEachCondition(parse, fn)
    local function Steps(steps)
        for _, step in ipairs(steps or {}) do
            if step.kind == "if" then
                for _, branch in ipairs(step.branches) do
                    fn(branch.cond, step.line, "scene")
                    Steps(branch.steps)
                end
                Steps(step.elseSteps)
            end
        end
    end
    local function Entry(e)
        Steps(e.scene)
        for _, o in ipairs(e.options or {}) do
            if o.gate ~= nil then
                fn(o.gate.cond, o.gate.line, "gate")
            end
            Steps(o.preScene)
            Steps(o.postScene)
            for _, k in ipairs(o.knacks or {}) do
                Steps(k.preScene)
                Steps(k.postScene)
            end
        end
    end
    local function Blocks(holder)
        for _, block in ipairs(holder.storyBlocks or {}) do
            if block.kind == "if" then
                for _, branch in ipairs(block.branches) do
                    fn(branch.cond, holder.line, "text")
                end
            end
        end
    end
    for _, b in ipairs(parse.beats or {}) do
        for _, part in ipairs(b.playIfParts or {}) do
            fn(part.cond, part.line, "onlyif")
        end
        for _, w in ipairs(b.when or {}) do
            fn(w.cond, w.line, "when")
        end
        for _, island in ipairs(b.islands or {}) do
            if island.gate ~= nil then
                fn(island.gate.cond, island.gate.line, "gate")
            end
        end
        for _, r in ipairs(b.reinforcements or {}) do
            if r.gate ~= nil then
                fn(r.gate.cond, r.gate.line, "gate")
            end
        end
        for _, e in ipairs(EncounterScript.MontageEntries(b)) do
            Entry(e)
        end
        for _, sec in ipairs(b.sections or {}) do
            Blocks(sec)
        end
    end
    for _, d in pairs(parse.delves or {}) do
        for _, e in ipairs(d.obstacles or {}) do
            Entry(e)
        end
        for _, e in pairs(d.sections or {}) do
            Entry(e)
        end
    end
    for _, holder in pairs(parse.story or {}) do
        Blocks(holder)
    end
    for _, line in ipairs(((parse.results or {}).lines) or {}) do
        fn(line.cond, line.line, "results")
    end
end

--- branching between beats --------------------------------------------------
--A script plays its beats in written order unless a "Go to:" sends play to
--another beat, or a beat's "Only if:" is false and it is skipped. These
--helpers only read the parse, so play, the validator and the tests all pick
--the next beat the same way.

--The two "Go to:" targets that end the part instead of naming a beat.
EncounterScript.BEAT_ENDS = { conclusion = "conclusion", defeat = "defeat" }

--A beat's name for a message: its own name, else its heading.
function EncounterScript.BeatLabel(beat)
    if beat == nil then
        return "?"
    end
    if beat.name ~= nil and beat.name ~= "" then
        return beat.name
    end
    return beat.title or beat.kind or "?"
end

--MatchKey of a beat name -> its index in parse.beats (the first one wins).
--Built once per parse and kept on it.
function EncounterScript.BeatIndexByKey(parse)
    if parse.beatIndexByKey == nil then
        local map = {}
        for i, beat in ipairs(parse.beats or {}) do
            if BRANCHING_BEAT_KINDS[beat.kind] and beat.name ~= nil and beat.name ~= "" then
                local key = EncounterScript.MatchKey(beat.name)
                if map[key] == nil then
                    map[key] = i
                end
            end
        end
        parse.beatIndexByKey = map
    end
    return parse.beatIndexByKey
end

--Where a "Go to:" target leads: a beat index, "conclusion" / "defeat", or
--nil when it names nothing. `target` is a name, or a { key } / { name }.
function EncounterScript.ResolveBeatTarget(parse, target)
    if target == nil then
        return nil
    end
    local key
    if type(target) == "table" then
        key = target.key or EncounterScript.MatchKey(target.name)
    else
        key = EncounterScript.MatchKey(target)
    end
    if EncounterScript.BEAT_ENDS[key] ~= nil then
        return EncounterScript.BEAT_ENDS[key]
    end
    return EncounterScript.BeatIndexByKey(parse)[key]
end

--The beat that plays when play arrives at index `beatIndex` (by a "Go to:" or by
--running on): `beatIndex` itself, or the next written beat whose "Only if:" holds
--for `story` (see EvalStoryAtom). nil once past the last beat.
function EncounterScript.LandOnBeat(parse, beatIndex, story)
    local beats = parse.beats or {}
    while beatIndex ~= nil and beatIndex <= #beats do
        local beat = beats[beatIndex]
        if beat.playIf == nil or EncounterScript.EvalStoryCondition(beat.playIf, story) then
            return beatIndex
        end
        beatIndex = beatIndex + 1
    end
    return nil
end

--What plays after beat `fromIndex`: `exitTarget` is the "Go to:" the beat
--left by (a name or { key }), or nil to run on to the next written beat.
--Returns a beat index, "conclusion" / "defeat" (the part ends), or nil (the
--script has run out). A target that names nothing runs on.
function EncounterScript.NextBeat(parse, fromIndex, exitTarget, story)
    local resolved = EncounterScript.ResolveBeatTarget(parse, exitTarget)
    if type(resolved) == "string" then
        return resolved
    end
    if type(resolved) == "number" then
        return EncounterScript.LandOnBeat(parse, resolved, story)
    end
    return EncounterScript.LandOnBeat(parse, (fromIndex or 0) + 1, story)
end

--Calls fn(effect) for every "go to" in an option's effects, its test's
--tier lines included.
local function ForEachOptionGoto(option, fn)
    for _, effects in ipairs(EncounterScript.OptionEffectLists(option, true, true)) do
        for _, effect in ipairs(effects) do
            if effect.kind == "goto" then
                fn(effect)
            end
        end
    end
end

--Where a narrative beat can leave to. Walks its sections the way
--GauntletNext routes (a roll's "go to", the option's route, the section's
--exit, the next section). Returns `targets` = the keys of every route that
--names something other than one of its own sections, and `endsNormally` =
--true when some route reaches 'End' or runs off the last section.
local function NarrativeExits(beat)
    local sections = EncounterScript.GauntletSections(beat)
    local indexById = {}
    for index, section in ipairs(sections) do
        indexById[section.id] = index
    end
    local targets, seenTarget = {}, {}
    local endsNormally = false
    local function Outside(key, name, line)
        if key ~= nil and not seenTarget[key] then
            seenTarget[key] = true
            targets[#targets + 1] = { key = key, name = name, line = line }
        end
    end
    local visited = {}
    local queue = {}
    local function Push(index)
        if index == nil or index > #sections then
            endsNormally = true
        elseif not visited[index] then
            visited[index] = true
            queue[#queue + 1] = index
        end
    end
    --Follow one route: to a section of this beat, to End, or out of the
    --beat (`holder` names another beat); with neither, to the next section.
    local function Follow(id, holder, index)
        if id == EncounterScript.GAUNTLET_END then
            endsNormally = true
        elseif id ~= nil and indexById[id] ~= nil then
            Push(indexById[id])
        elseif holder ~= nil then
            Outside(holder.key, holder.name, holder.line)
        else
            Push(index + 1)
        end
    end
    --where play goes from this section when nothing chosen names a route.
    local function SectionDefault(section, index)
        if section.exitId ~= nil then
            Follow(section.exitId, nil, index)
        elseif section.exit ~= nil then
            Follow(nil, section.exit, index)
        else
            Push(index + 1)
        end
    end
    if #sections == 0 then
        return targets, true
    end
    Push(1)
    local head = 1
    while head <= #queue do
        local index = queue[head]
        head = head + 1
        local section = sections[index]
        local options = section.options or {}
        if #options == 0 or section.mode == "individual" then
            SectionDefault(section, index)
        end
        for _, option in ipairs(options) do
            ForEachOptionGoto(option, function(effect)
                if effect.targetId ~= nil then
                    Follow(effect.targetId, nil, index)
                elseif effect.key ~= nil then
                    Outside(effect.key, effect.name, option.line)
                end
            end)
            if section.mode ~= "individual" then
                if option.routeId ~= nil then
                    Follow(option.routeId, nil, index)
                elseif option.route ~= nil then
                    Follow(nil, option.route, index)
                else
                    SectionDefault(section, index)
                end
            end
        end
    end
    return targets, endsNormally
end

--Every way out of beat `beatIndex`: { gotos = { { target = index|"conclusion"|"defeat", name, line } },
--falls = true when it can run on to the next written beat }. A "Go to:"
--that names nothing runs on, as play does.
function EncounterScript.BeatExits(parse, beatIndex)
    parse.beatExitsCache = parse.beatExitsCache or {}
    if parse.beatExitsCache[beatIndex] ~= nil then
        return parse.beatExitsCache[beatIndex]
    end
    local beat = (parse.beats or {})[beatIndex]
    local result = { gotos = {}, falls = false }
    local seen = {}
    local function Add(holder)
        local target = EncounterScript.ResolveBeatTarget(parse, holder)
        if target == nil then
            result.falls = true
        elseif not seen[target] then
            seen[target] = true
            result.gotos[#result.gotos + 1] = { target = target, name = holder.name, line = holder.line }
        end
    end
    if beat == nil then
        return result
    end
    if beat.kind == "narrative" then
        local targets, endsNormally = NarrativeExits(beat)
        for _, target in ipairs(targets) do
            Add(target)
        end
        if endsNormally then
            result.falls = true
        end
    elseif beat.kind == "negotiation" then
        --each deal may lead somewhere; no deal (refused, left) or a deal
        --with no "Go to:" leaves by the negotiation's own exit.
        for _, offer in pairs(beat.offers or {}) do
            if type(offer) == "table" and offer.exit ~= nil then
                Add(offer.exit)
            end
        end
        if beat.exit ~= nil then
            Add(beat.exit)
        else
            result.falls = true
        end
    elseif beat.exit ~= nil then
        Add(beat.exit)
    else
        result.falls = true
    end
    parse.beatExitsCache[beatIndex] = result
    return result
end

--Does the script branch at all? A script with no "Go to:" between beats
--and no "Only if:" plays in written order and skips the path checks.
function EncounterScript.ScriptBranches(parse)
    for i, beat in ipairs(parse.beats or {}) do
        if beat.playIf ~= nil then
            return true
        end
        if #EncounterScript.BeatExits(parse, i).gotos > 0 then
            return true
        end
    end
    return false
end

EncounterScript.MAX_BEAT_PATHS = 50

--Every way through the script from its first beat, treating each "Only if:"
--as unknown (the beat may play or be skipped). Returns
--  paths = { { steps = { { index, fell, from } }, ending = "conclusion"|"defeat"|"end", fights }, ... },
--  truncated = true when there were more than `cap` (default 50),
--  reached = { [beat index] = true } for every beat some path plays.
--`fell` marks a beat reached by running on from beat `from`, not by a "Go to:".
function EncounterScript.BeatPaths(parse, cap)
    cap = cap or EncounterScript.MAX_BEAT_PATHS
    local beats = parse.beats or {}
    local paths, reached = {}, {}
    local truncated = false
    local Arrive
    local function Finish(steps, ending, fights)
        if #paths >= cap then
            truncated = true
            return
        end
        paths[#paths + 1] = { steps = steps, ending = ending, fights = fights }
    end
    local function Play(index, steps, fell, from, fights)
        for _, step in ipairs(steps) do
            --a beat already played on this path: a loop, which the
            --"goes back" error reports; stop this path here.
            if step.index == index then
                return
            end
        end
        reached[index] = true
        local copy = {}
        for i, step in ipairs(steps) do
            copy[i] = step
        end
        copy[#copy + 1] = { index = index, fell = fell, from = from }
        if beats[index].kind == "encounter" then
            fights = fights + 1
        end
        local exits = EncounterScript.BeatExits(parse, index)
        for _, exit in ipairs(exits.gotos) do
            Arrive(exit.target, copy, false, nil, fights)
        end
        if exits.falls then
            Arrive(index + 1, copy, true, index, fights)
        end
    end
    Arrive = function(index, steps, fell, from, fights)
        if #paths >= cap then
            truncated = true
            return
        end
        if type(index) == "string" then
            Finish(steps, index, fights)
            return
        end
        if index > #beats then
            Finish(steps, "end", fights)
            return
        end
        --an "Only if:" beat may be skipped, so walk the path that skips it
        --as well as the one that plays it.
        if beats[index].playIf ~= nil then
            Arrive(index + 1, steps, fell, from, fights)
        end
        Play(index, steps, fell, from, fights)
    end
    if #beats > 0 then
        Arrive(1, {}, false, nil, 0)
    end
    return { paths = paths, truncated = truncated, reached = reached }
end

--One path as words: "The Crossroads -> The Parley -> The Fight".
function EncounterScript.DescribeBeatPath(parse, path)
    local names = {}
    for _, step in ipairs(path.steps) do
        names[#names + 1] = EncounterScript.BeatLabel(parse.beats[step.index])
    end
    return table.concat(names, " -> ")
end

--The branching checks, run at the end of Parse. warn(line, fmt, ...) and
--err(line, text) report problems; an error is something that breaks play.
function EncounterScript.CheckBranches(parse, warn, err)
    local beats = parse.beats or {}

    --a beat may not be named End, Conclusion or Defeat, and a name may not
    --be used by two beats, or by a beat and a section or delve.
    local named = {}
    local function Claim(name, where, line, id)
        if name == nil or name == "" then
            return
        end
        local key = EncounterScript.MatchKey(name)
        local first = named[key]
        if first == nil then
            named[key] = { where = where, line = line, id = id }
        elseif first.id ~= id then
            err(line, T("author.script.branch.name_twice", { name = name, first = first.where, second = where }))
        end
    end
    --(a name taken from a beat's journal is not checked: the author did not
    --type it on the beat, and naming a journal after its scene is normal.)
    for i, beat in ipairs(beats) do
        if BRANCHING_BEAT_KINDS[beat.kind] and beat.name ~= nil and beat.name ~= "" and not beat.nameFromJournal then
            local key = EncounterScript.MatchKey(beat.name)
            if key == "end" or EncounterScript.BEAT_ENDS[key] ~= nil then
                err(beat.line, T("author.script.branch.reserved_name", { name = beat.name }))
            end
            Claim(beat.name, T("author.script.branch.where_beat"), beat.line, "b" .. i)
        end
    end
    for i, beat in ipairs(beats) do
        for _, section in ipairs(EncounterScript.GauntletSections(beat)) do
            if named[EncounterScript.MatchKey(section.name)] ~= nil then
                Claim(section.name, T("author.script.branch.where_section", { beat = EncounterScript.BeatLabel(beat) }),
                    section.line, "s" .. i .. "|" .. tostring(section.id))
            end
        end
    end
    for _, delve in pairs(parse.delves or {}) do
        if named[EncounterScript.MatchKey(delve.name)] ~= nil then
            Claim(delve.name, T("author.script.branch.where_delve"), delve.line, "d|" .. tostring(delve.name))
        end
    end

    --a remembered choice must name an option, and a name that is an option
    --in two sections needs 'at "<section>"'; a deal must name an offer.
    local optionsByKey = {}
    for _, beat in ipairs(beats) do
        for _, section in ipairs(EncounterScript.GauntletSections(beat)) do
            --the automatic Proceed button is never remembered, so a
            --condition cannot name it.
            for _, option in ipairs(section.options or {}) do
                if option.implicit then
                    goto continue
                end
                local key = EncounterScript.MatchKey(option.name)
                optionsByKey[key] = optionsByKey[key] or {}
                table.insert(optionsByKey[key], { section = section.name, sectionKey = EncounterScript.MatchKey(section.name),
                    beatKey = EncounterScript.MatchKey(beat.name or "") })
                ::continue::
            end
        end
    end
    local warnedAtom = {}
    local function CheckAtoms(tree, line)
        if type(tree) ~= "table" then
            return
        end
        if tree.op == "and" or tree.op == "or" then
            CheckAtoms(tree.a, line)
            CheckAtoms(tree.b, line)
            return
        elseif tree.op == "not" then
            CheckAtoms(tree.a, line)
            return
        end
        --one problem per atom and line; a deal has no key, so its offer tells two deals apart.
        local seenKey = string.format("%s|%s|%s|%s|%s", tostring(line), tostring(tree.op), tostring(tree.key),
            tostring(tree.atKey), tostring(tree.offer))
        if warnedAtom[seenKey] then
            return
        end
        warnedAtom[seenKey] = true
        if tree.op == "remembered" then
            local matches = {}
            for _, match in ipairs(optionsByKey[tree.key] or {}) do
                if tree.atKey == nil or match.sectionKey == tree.atKey or match.beatKey == tree.atKey then
                    matches[#matches + 1] = match
                end
            end
            if #matches == 0 then
                err(line, T("author.script.branch.no_such_option", { option = tree.option }))
            elseif tree.atKey == nil then
                local distinct, sections = {}, {}
                for _, match in ipairs(matches) do
                    if not distinct[match.sectionKey] then
                        distinct[match.sectionKey] = true
                        sections[#sections + 1] = match.section
                    end
                end
                if #sections >= 2 then
                    warn(line, "%s", T("author.script.branch.ambiguous_option", { option = tree.option, a = sections[1], b = sections[2] }))
                end
            end
        elseif tree.op == "deal" and tree.interest == nil then
            err(line, T("author.script.branch.no_such_option", { option = tree.offer }))
        elseif tree.op == "wentto" or tree.op == "beatresult" then
            local index = EncounterScript.BeatIndexByKey(parse)[tree.key]
            if index == nil then
                err(line, T("author.script.branch.no_such_beat", { name = tree.beat }))
            elseif tree.op == "beatresult" and beats[index].kind ~= "montage" then
                err(line, T("author.script.branch.not_a_montage", { name = tree.beat }))
            end
        end
    end
    EncounterScript.ForEachCondition(parse, function(tree, line)
        CheckAtoms(tree, line)
    end)

    --A fork where one option says "Go to: End" (carry on) and another ends
    --the part (Conclusion / Defeat) is probably a slip.
    for _, beat in ipairs(beats) do
        for _, section in ipairs(EncounterScript.GauntletSections(beat)) do
            local carriesOn, ending = false, nil
            local function Note(key)
                if key == EncounterScript.GAUNTLET_END then
                    carriesOn = true
                elseif key ~= nil and EncounterScript.BEAT_ENDS[key] ~= nil then
                    ending = ending or EncounterScript.BEAT_ENDS[key]
                end
            end
            for _, option in ipairs(section.options or {}) do
                if option.route ~= nil then
                    Note(option.route.key)
                end
                ForEachOptionGoto(option, function(effect)
                    Note(effect.key)
                end)
            end
            if carriesOn and ending ~= nil then
                warn(section.line, "%s", T("author.script.branch.end_mixed", { fork = section.name,
                    ending = ending == "defeat" and "Defeat" or "Conclusion" }))
            end
        end
    end

    if not EncounterScript.ScriptBranches(parse) then
        return
    end

    --several versions of one beat in a row, each with an "Only if:": play
    --may skip them all. Two beats are a sequence, not versions, when the
    --first one's "Go to:" leads into the second, or one journal's
    --"Only if:" covers both.
    local run = {}
    local function FlushRun()
        if #run >= 2 then
            local names = {}
            for i = 1, #run - 1 do
                names[#names + 1] = "'" .. EncounterScript.BeatLabel(run[i]) .. "'"
            end
            local key = #run == 2 and "author.script.branch.all_skippable" or "author.script.branch.all_skippable_many"
            warn(run[1].line, "%s", T(key, {
                a = table.concat(names, ", "), b = "'" .. EncounterScript.BeatLabel(run[#run]) .. "'" }))
        end
        run = {}
    end
    local function SharesJournalGate(beat, previous)
        for _, part in ipairs(beat.playIfParts or {}) do
            for _, previousPart in ipairs(previous.playIfParts or {}) do
                if part == previousPart then
                    return true
                end
            end
        end
        return false
    end
    for i, beat in ipairs(beats) do
        if BRANCHING_BEAT_KINDS[beat.kind] and beat.playIf ~= nil then
            local sequence = #run > 0 and SharesJournalGate(beat, run[#run])
            for _, exit in ipairs(i > 1 and EncounterScript.BeatExits(parse, i - 1).gotos or {}) do
                if exit.target == i then
                    sequence = true
                end
            end
            if sequence then
                FlushRun()
            end
            run[#run + 1] = beat
        else
            FlushRun()
        end
    end
    FlushRun()

    --which beats send play to which: target index -> { [source index] = true }
    local sourcesOf = {}
    for i = 1, #beats do
        for _, exit in ipairs(EncounterScript.BeatExits(parse, i).gotos) do
            if type(exit.target) == "number" then
                sourcesOf[exit.target] = sourcesOf[exit.target] or {}
                sourcesOf[exit.target][i] = true
            end
        end
    end

    local walk = EncounterScript.BeatPaths(parse)
    parse.beatPaths = walk

    --a "Go to:" may only send play forward: to a later beat, or an ending.
    for i, beat in ipairs(beats) do
        for _, exit in ipairs(EncounterScript.BeatExits(parse, i).gotos) do
            if type(exit.target) == "number" and exit.target <= i then
                err(exit.line or beat.line, T("author.script.branch.goes_back", {
                    beat = EncounterScript.BeatLabel(beat), earlier = EncounterScript.BeatLabel(beats[exit.target]) }))
            end
        end
    end

    local warned = {}
    local function Once(key)
        if warned[key] then
            return false
        end
        warned[key] = true
        return true
    end
    for _, path in ipairs(walk.paths) do
        local fights = {}
        local fightSteps = {}
        for _, step in ipairs(path.steps) do
            local beat = beats[step.index]
            if beat.kind == "encounter" then
                fights[#fights + 1] = step.index
                fightSteps[#fightSteps + 1] = step
            end
            --a beat that ran on (no "Go to:") into a beat meant for another
            --choice of the same fork: usually a forgotten "Go to:". Running on
            --into the fight is the usual way branches meet again, so not that.
            if step.fell and step.from ~= nil and beat.kind ~= "encounter"
                and sourcesOf[step.index] ~= nil and sourcesOf[step.from] ~= nil then
                for fork in pairs(sourcesOf[step.from]) do
                    if sourcesOf[step.index][fork] and Once(string.format("leak|%d|%d", step.from, step.index)) then
                        warn(beats[step.from].line, "%s", T("author.script.branch.runs_on", {
                            beat = EncounterScript.BeatLabel(beats[step.from]),
                            other = EncounterScript.BeatLabel(beat),
                            fork = EncounterScript.BeatLabel(beats[fork]) }))
                        break
                    end
                end
            end
        end
        --only one fight per path is supported.
        if #fights >= 2 and Once(string.format("fights|%d|%d", fights[1], fights[2])) then
            --the first fight ran straight on into a second one with an
            --"Only if:": usually two versions of one fight, so say how to
            --keep them apart.
            local ranOn = fightSteps[2].fell and fightSteps[2].from == fights[1] and beats[fights[2]].playIf ~= nil
            err(beats[fights[2]].line, T(ranOn and "author.script.branch.two_fights_ran_on" or "author.script.branch.two_fights", {
                a = EncounterScript.BeatLabel(beats[fights[1]]), b = EncounterScript.BeatLabel(beats[fights[2]]) }))
        end
        --after a won fight the part is decided: "Go to: Defeat" cannot undo it.
        if path.ending == "defeat" and #fights > 0 then
            local last = path.steps[#path.steps]
            if last ~= nil and Once(string.format("afterfight|%d", last.index)) then
                err(beats[last.index].line, T("author.script.branch.ending_after_fight", { ending = "Defeat" }))
            end
        end
        --a victory with no fight: often meant, so a warning, never an error.
        if path.ending ~= "defeat" and #fights == 0 then
            local described = EncounterScript.DescribeBeatPath(parse, path)
            if Once("nofight|" .. described) then
                local first = path.steps[1]
                warn(first ~= nil and beats[first.index].line or 0, "%s", T("author.script.branch.no_fight", { path = described }))
            end
        end
    end

    --beats no path reaches (only when every path was walked)
    if not walk.truncated then
        for i, beat in ipairs(beats) do
            if BRANCHING_BEAT_KINDS[beat.kind] and not walk.reached[i] then
                warn(beat.line, "%s", T("author.script.branch.unreachable", { beat = EncounterScript.BeatLabel(beat) }))
            end
        end
    end
end

--After Parse has read everything: the story text's "If" blocks, track
--clauses against the "Track:" declarations, and every story condition
--against what this part can know.
function EncounterScript.CheckStory(result, Warn)
    --story text: Town Gate / Conclusion / Defeat, and narrative sections.
    --`text` becomes what shows with no story (every "Otherwise"); the
    --raw text, "If" lines and all, is kept as `rawText`.
    local function StoryText(holder, label)
        if type(holder.text) ~= "string" or holder.text == "" then
            return
        end
        local blocks = EncounterScript.ParseStoryBlocks(holder.text, function(fmt, ...)
            Warn(holder.line or 0, label .. ": " .. fmt, ...)
        end)
        if blocks ~= nil then
            holder.rawText = holder.text
            holder.storyBlocks = blocks
            holder.text = EncounterScript.ResolveStoryBlocks(blocks, nil)
        end
    end
    for _, holder in pairs(result.story) do
        StoryText(holder, "# " .. tostring(holder.title))
    end
    for _, b in ipairs(result.beats) do
        if b.kind == "narrative" then
            for _, sec in ipairs(b.sections or {}) do
                StoryText(sec, "section '" .. tostring(sec.name) .. "'")
            end
        end
    end

    --track clauses name a declared track; a hidden track's change is
    --never shown (here, and in any text a player reads: HiddenRanges).
    for _, decl in ipairs(result.tracks) do
        if decl.hidden then
            g_hiddenTrackKeys[decl.key] = true
        else
            g_hiddenTrackKeys[decl.key] = nil
        end
        if decl.secret then
            g_secretTrackKeys[decl.key] = result.secretResult or true
        else
            g_secretTrackKeys[decl.key] = nil
        end
    end
    --the line only shows for a Secret track, so say so when there is none.
    if result.secretResult ~= nil and result.secretResultLine ~= nil then
        local anySecret = false
        for _, decl in ipairs(result.tracks) do
            if decl.secret then
                anySecret = true
            end
        end
        if not anySecret then
            Warn(result.secretResultLine, "'Secret result:' only shows when a track marked Secret rises (write 'Track: Name (Hidden, Secret)'); no track here is")
        end
    end
    local warned = {}
    for _, item in ipairs(g_trackEffects or {}) do
        local effect = item.effect
        local decl = result.trackKeys[effect.key]
        if decl == nil then
            effect.undeclared = true
            local key = tostring(item.line) .. "|" .. effect.key
            if not warned[key] then
                warned[key] = true
                Warn(item.line or 0, "'%s' changes '%s', which is not a declared track (write 'Track: %s' under the '# Part' heading); it does nothing", effect.text, effect.name, effect.name)
            end
        else
            effect.trackName = decl.name
            if decl.hidden then
                effect.hidden = true
            end
        end
    end
    g_trackEffects = nil

    --"# Results"
    local results = result.results
    if results ~= nil then
        if result.part == nil then
            Warn(results.line, "'# Results' only does anything in a series part (a document with a '# Part N' heading)")
        end
        local hasMontage = false
        for _, b in ipairs(result.beats) do
            if b.kind == "montage" then
                hasMontage = true
            end
        end
        if not hasMontage and results.bars ~= nil then
            Warn(results.bars.line, "this part has no montage, so its outcome is always a partial success (score 0)")
        end
    end

    --every story condition against what this part can know.
    local thisPart = result.part ~= nil and result.part.number or nil
    local readsStory, readsNotRecorded, firstRead = false, false, nil
    EncounterScript.ForEachCondition(result, function(tree, line, where)
        local function Visit(node)
            if node == nil then
                return
            end
            if node.op == "track" then
                readsStory = true
                firstRead = firstRead or line
                if result.trackKeys[node.key] == nil then
                    Warn(line or 0, "the condition names '%s', which is not a declared track (write 'Track: %s' under the '# Part' heading)", node.name, node.name)
                end
            elseif node.op == "part" then
                readsStory = true
                firstRead = firstRead or line
                if node.what == "notrecorded" then
                    readsNotRecorded = true
                end
                if thisPart == nil then
                    Warn(line or 0, "a condition about an earlier part only works in a series part (a document with a '# Part N' heading)")
                elseif node.part == "previous" then
                    if thisPart <= 1 then
                        Warn(line or 0, "'the previous part' in Part 1: there is none, so this is never true")
                    end
                elseif node.part >= thisPart then
                    Warn(line or 0, "a condition about Part %d in Part %d: only earlier parts can be read", node.part, thisPart)
                end
            elseif node.op == "this" and where ~= "results" then
                Warn(line or 0, "'%s' (this part's own outcome) is only known in '# Results'", node.what == "outcome" and tostring(node.outcome) or node.what)
            end
            Visit(node.a)
            Visit(node.b)
        end
        Visit(tree)
    end)
    if readsStory and not readsNotRecorded and thisPart ~= nil and thisPart > 1 then
        Warn(firstRead or 0, "this part reads the story but never says what happens when an earlier part 'was not recorded' (a player who never played it); it then reads as no result and every track as 0")
    end
end

--Every entry of a montage beat, in document order, each with its round.
function EncounterScript.MontageEntries(beat)
    local result = {}
    for _, r in ipairs((beat and beat.rounds) or {}) do
        for _, e in ipairs(r.entries) do
            result[#result + 1] = e
        end
    end
    return result
end

--The "# Delve: <Name>" a parse defines, by name (nil when there is none).
function EncounterScript.FindDelve(parse, name)
    if parse == nil or parse.delves == nil or name == nil then
        return nil
    end
    return parse.delves[EncounterScript.MatchKey(name)]
end

--One obstacle of a delve, by id.
function EncounterScript.FindObstacle(delve, obstacleId)
    for _, e in ipairs((delve and delve.obstacles) or {}) do
        if e.id == obstacleId then
            return e
        end
    end
    return nil
end

--The row of a delve chest's table a dice total lands on (nil if none).
function EncounterScript.ChestRow(tableRoll, total)
    for _, row in ipairs((tableRoll and tableRoll.rows) or {}) do
        if total >= row.lo and total <= row.hi then
            return row
        end
    end
    return nil
end

--Any tag but "(Mystery)" returns nil, so "1d6 (Foo)" is not taken for a table.
---@param attr string|nil
---@return string|nil dice
---@return boolean mystery
function EncounterScript.TableHeaderDice(attr)
    if attr == nil then
        return nil, false
    end
    local dice, tag = string.match(trim(attr), "^(%d*[dD]%d+)%s*(.-)$")
    if dice == nil then
        return nil, false
    end
    if tag == "" then
        return lower(dice), false
    end
    if lower(tag) == "(mystery)" then
        return lower(dice), true
    end
    return nil, false
end

--- outcome icons --------------------------------------------------------------
--What an entry or option MAY lead to, worked out from the effects its tiers
--(and, for a threat, its consequence) parse to -- never written by the
--author. The stage shows one small icon per outcome on the entry's card and
--on each option's button. Teased tiers count (nearly every tier of the live
--week is teased, and an icon says only "may", not which tier or how much);
--a "{hidden}" clause does not, since the author asked for it never to show.
--
--"other" is everything else the outcome does that the six icons do not
--cover -- healing, surges, allies, initiative, an unlock, and any clause the
--grammar could not read (an unreadable clause is assumed to DO something,
--just something unknown). A threat being vanquished and the recognized
--no-ops ("you fail", "nothing happens") are not outcomes at all. On a threat
--only its consequence's "other" counts: its tests' leftovers are not what
--the card is warning about.

--The order the icons sit in: the party's gains, then what it costs them,
--then the unknown.
EncounterScript.OUTCOME_ORDER = { "intelligence", "herotoken", "treasure", "temphp", "malice", "harm", "other" }

local OUTCOME_OF_EFFECT = {
    intelligence = "intelligence",
    herotoken = "herotoken",
    item = "treasure",
    temphp = "temphp",
    malice = "malice",
    stamina = "harm",
    damage = "harm",
    loserecovery = "harm",
    maxstamina = "harm",
    loseconsumable = "harm",
    revealobject = "treasure",
    rolltable = "treasure",
}

local function OutcomeOfEffect(effect)
    if effect.hidden or effect.kind == "vanquish" then
        return nil
    end
    if effect.kind == "narrative" and not effect.unrecognized then
        return nil
    end
    return OUTCOME_OF_EFFECT[effect.kind] or "other"
end

local function AddEffectOutcomes(found, effects, source)
    for _, effect in ipairs(effects or {}) do
        local outcome = OutcomeOfEffect(effect)
        if outcome ~= nil then
            found[outcome] = found[outcome] or {}
            found[outcome][source] = true
        end
    end
end

--An option's tiers, or -- for a "Delve:" option, which has no roll -- every
--obstacle test and chest row of the delve it enters.
local function AddOptionOutcomes(found, option, parse, seenDelves)
    --this version's own tiers or free rules (a knack's are its own version).
    for _, effects in ipairs(EncounterScript.OptionEffectLists(option, false, false)) do
        AddEffectOutcomes(found, effects, "option")
    end
    if option.delve ~= nil then
        local delve = EncounterScript.FindDelve(parse, option.delve)
        if delve ~= nil and not seenDelves[delve] then
            seenDelves[delve] = true
            for _, obstacle in ipairs(delve.obstacles or {}) do
                for _, o in ipairs(obstacle.options or {}) do
                    AddOptionOutcomes(found, o, parse, seenDelves)
                end
            end
            local chest = delve.sections ~= nil and delve.sections.chest or nil
            if chest ~= nil and chest.table ~= nil then
                for _, row in ipairs(chest.table.rows or {}) do
                    AddEffectOutcomes(found, row.effects, "option")
                end
            end
        end
    end
end

local function OrderedOutcomes(found, entryKind)
    if entryKind == "threat" and found.other ~= nil then
        found.other.option = nil
        if found.other.consequence == nil then
            found.other = nil
        end
    end
    local result = {}
    for _, kind in ipairs(EncounterScript.OUTCOME_ORDER) do
        local sources = found[kind]
        if sources ~= nil then
            result[#result + 1] = { kind = kind, fromOptions = sources.option == true, fromConsequence = sources.consequence == true }
        end
    end
    return result
end

--{ { kind = "malice", fromOptions = bool, fromConsequence = bool }, ... } in
--OUTCOME_ORDER. `parse` resolves "Delve:" options (nil: delves add nothing);
--`entry` is the option's entry (a threat's options show no "other").
function EncounterScript.OptionOutcomes(option, parse, entry)
    local found = {}
    AddOptionOutcomes(found, option, parse, {})
    return OrderedOutcomes(found, entry ~= nil and entry.kind or nil)
end

--An entry's outcomes: every option's, plus a threat's consequence. A
--secret option is left out -- the entry card is the same for everyone, and
--its icons must not give away what only some heroes will be offered.
function EncounterScript.EntryOutcomes(entry, parse)
    local found = {}
    local seenDelves = {}
    for _, option in ipairs(entry.options or {}) do
        if not EncounterScript.OptionIsSecret(option) then
            AddOptionOutcomes(found, option, parse, seenDelves)
        end
    end
    if entry.consequence ~= nil then
        AddEffectOutcomes(found, entry.consequence.effects, "consequence")
    end
    return OrderedOutcomes(found, entry.kind)
end

function EncounterScript.FindEntry(beat, entryId)
    for _, e in ipairs(EncounterScript.MontageEntries(beat)) do
        if e.id == entryId then
            return e
        end
    end
    --a narrative's sections are entries of the same shape (no rounds), and
    --so are the custom events it has played (EncounterGauntlet.InjectEvents).
    for _, e in ipairs(EncounterScript.GauntletSections(beat)) do
        if e.id == entryId then
            return e
        end
    end
    for _, e in ipairs((beat and beat.eventEntries) or {}) do
        if e.id == entryId then
            return e
        end
    end
    return nil
end

--Entries available in a given round: everything introduced in that round
--or an earlier one (opportunities and threats both persist round to round
---- user direction 2026-09-18).
function EncounterScript.EntriesForRound(beat, roundNumber)
    local result = {}
    for _, r in ipairs((beat and beat.rounds) or {}) do
        if r.number <= roundNumber then
            for _, e in ipairs(r.entries) do
                result[#result + 1] = e
            end
        end
    end
    return result
end

--The highest round number in the montage (1 when there are no explicit
--rounds).
function EncounterScript.RoundCount(beat)
    local n = 0
    for _, r in ipairs((beat and beat.rounds) or {}) do
        if r.number > n then
            n = r.number
        end
    end
    if n == 0 then
        n = 1
    end
    return n
end

--Every section of a narrative beat, in document order.
function EncounterScript.NarrativeSections(beat)
    return (beat and beat.sections) or {}
end

function EncounterScript.FindSection(beat, sectionId)
    for _, sec in ipairs(EncounterScript.NarrativeSections(beat)) do
        if sec.id == sectionId then
            return sec
        end
    end
    return nil
end

function EncounterScript.SectionCount(beat)
    return #EncounterScript.NarrativeSections(beat)
end

--Every item and monster name the script references, for validation.
function EncounterScript.ReferencedNames(parse)
    local items, monsters = {}, {}
    local function Collect(effects)
        for _, effect in ipairs(effects or {}) do
            if effect.kind == "item" then
                items[effect.name] = true
            elseif effect.kind == "ally" then
                monsters[effect.name] = true
            end
        end
    end
    for _, b in ipairs(parse.beats or {}) do
        for _, sec in ipairs(EncounterScript.NarrativeSections(b)) do
            for _, o in ipairs(sec.options) do
                Collect(o.effects)
            end
        end
        for _, e in ipairs(EncounterScript.MontageEntries(b)) do
            if e.consequence ~= nil then
                Collect(e.consequence.effects)
            end
            for _, o in ipairs(e.options) do
                if o.roll ~= nil then
                    for _, effects in pairs(o.roll.effects) do
                        Collect(effects)
                    end
                end
            end
            for _, tableRoll in pairs(e.tables or {}) do
                for _, row in ipairs(tableRoll.rows or {}) do
                    Collect(row.effects)
                end
            end
        end
    end
    return items, monsters
end

--Every compendium entry the script names, for publishing: the runtime finds
--these by name in the game the encounter is played in, so they must ship
--with the module. Returns { items, monsters, objects, zones }, each a set of
--names: item and ally rewards, the monster behind a scene actor or a
--negotiation NPC ("monster" / "playedBy"), objects placed by setup lines,
--and every zone type named anywhere ("zone": setup lines, reinforcement
--"Enter:" zones, reveal and start-zone clauses). It walks the whole parse
--rather than listing beat kinds, so a new feature that names one of these
--with the same fields is covered. Names that match nothing are harmless.
function EncounterScript.ReferencedContent(parse)
    local content = { items = {}, monsters = {}, objects = {}, zones = {} }
    local function Add(set, name)
        if type(name) == "string" and trim(name) ~= "" then
            set[name] = true
        end
    end
    local visited = {}
    local function Walk(node)
        if type(node) ~= "table" or visited[node] then
            return
        end
        visited[node] = true
        --rawget: a game-typed table raises on a field it does not have.
        local kind = rawget(node, "kind")
        if kind == "item" then
            Add(content.items, rawget(node, "name"))
        elseif kind == "ally" then
            Add(content.monsters, rawget(node, "name"))
        elseif kind == "placeobjects" then
            Add(content.objects, rawget(node, "object"))
        end
        Add(content.zones, rawget(node, "zone"))
        Add(content.monsters, rawget(node, "monster"))
        Add(content.monsters, rawget(node, "playedBy"))
        for _, v in pairs(node) do
            Walk(v)
        end
    end
    Walk(parse.beats)
    return content
end

--Plain-text dump of a parse, for the /eotwscript command and tests.
function EncounterScript.Describe(parse)
    local out = {}
    local function line(fmt, ...)
        out[#out + 1] = string.format(fmt, ...)
    end
    for bi, b in ipairs(parse.beats or {}) do
        line("beat %d: %s (%s)%s", bi, b.title, b.kind, cond(b.implicit, " [implicit]", ""))
        if b.kind == "encounter" then
            for _, ins in ipairs(b.setup or {}) do
                if ins.kind == "placeobjects" then
                    line("  setup %s: place %d x '%s' in %s zones%s", ins.label, ins.qty, ins.object, ins.zone,
                        cond(ins.deleteOthers, ", delete the other " .. ins.zone .. " zones", ""))
                elseif ins.kind == "bystanders" then
                    line("  setup %s: bystanders (no initiative): %s", ins.label, table.concat(ins.names, ", "))
                elseif ins.kind == "victory" then
                    line("  %s: %s", ins.label, EncounterScript.DescribeVictory(ins) or "?")
                elseif ins.kind == "mark" then
                    line("  %s: marked on the map: %s", ins.label, ins.whoText)
                elseif ins.kind == "aibehavior" then
                    line("  setup %s: %s", ins.label, EncounterScript.DescribeAIBehavior(ins))
                elseif ins.kind == "parallax" then
                    line("  %s: %s (parallaxratio %s)", ins.label, ins.level, tostring(ins.ratio))
                elseif ins.kind == "herolevel" then
                    line("  %s: balanced for Level %d heroes", ins.label, ins.level)
                elseif ins.kind == "minvictories" then
                    line("  %s: heroes count at least %d Victories in this fight", ins.label, ins.count)
                elseif ins.kind == "consequence" then
                    line("  %s: a hero who dies%s: %s", ins.label, ins.mode ~= nil and (" in " .. ins.mode .. " mode") or "", ins.consequence)
                else
                    line("  setup %s: UNRECOGNIZED '%s'", ins.label, ins.text)
                end
            end
            for _, r in ipairs(b.reinforcements or {}) do
                line("  reinforcements '%s' (%s): %s, enter %s, %d island(s), %d shout(s)", r.name, r.id,
                    r.schedule ~= nil and EncounterScript.DescribeSchedule(r.schedule) or "NO SCHEDULE",
                    tostring(r.zone or "(saved positions)"), #r.islands, #r.shouts)
            end
            for _, n in ipairs(b.narrations or {}) do
                line("  narration '%s' (%s): %s, repeat %s, %d line(s)", n.name, n.id,
                    n.event ~= nil and EncounterScript.NarrationEventText(n.event) or "NO MOMENT",
                    EncounterScript.NarrationRepeatText(n["repeat"]), #n.lines)
            end
        end
        if b.kind == "narrative" then
            if b.sceneTag ~= nil then
                line("  scene: [[%s]]", b.sceneTag)
            end
            for _, u in ipairs(b.unlocks or {}) do
                line("  unlocks feature: %s", u.name)
            end
            for _, sec in ipairs(b.sections) do
                line("  section: %s  [%s] (%s)", sec.name, sec.id, sec.mode)
                for _, u in ipairs(sec.unlocks or {}) do
                    line("    unlocks feature: %s", u.name)
                end
                if sec.sceneTag ~= nil then
                    line("    scene: [[%s]]", sec.sceneTag)
                end
                if sec.prompt ~= "" then
                    line("    prompt: %s", sec.prompt)
                end
                for _, o in ipairs(sec.options) do
                    line("    option: %s%s", o.name, cond(o.implicit, " (implicit)", ""))
                    for _, effect in ipairs(o.effects) do
                        line("      - %s", EncounterScript.DescribeEffect(effect))
                    end
                end
            end
        elseif b.kind == "montage" then
            if b.sceneTag ~= nil then
                line("  scene: [[%s]]", b.sceneTag)
            end
            for _, r in ipairs(b.rounds) do
                line("  round %d%s%s", r.number, cond(r.implicit, " (implicit)", ""),
                    cond(r.sceneTag ~= nil, string.format(" scene [[%s]]", tostring(r.sceneTag)), ""))
                for _, d in ipairs(r.scaling or {}) do
                    local parts = {}
                    for kind, n in pairs(d.removals) do
                        parts[#parts + 1] = string.format("-%d %s", n, kind)
                    end
                    table.sort(parts)
                    line("    scaling: %d%s players -> %s", d.min,
                        cond(d.max == nil, "+", cond(d.max == d.min, "", "-" .. tostring(d.max))),
                        table.concat(parts, ", "))
                end
                for _, e in ipairs(r.entries) do
                    line("    %s: %s%s%s%s  [%s]", e.kind, e.name, cond(e.required, " (required)", ""),
                        cond(e.locked, " (locked)", ""), cond(e.temporary, " (temporary)", ""), e.id)
                    if e.consequence ~= nil then
                        line("      consequence: %s", e.consequence.text)
                        for _, effect in ipairs(e.consequence.effects) do
                            line("        - %s", EncounterScript.DescribeEffect(effect))
                        end
                    end
                    for _, tableRoll in pairs(e.tables or {}) do
                        line("      table %s: %s", tableRoll.name, tableRoll.dice)
                        for _, row in ipairs(tableRoll.rows) do
                            line("        %d-%d: %s", row.lo, row.hi, row.text)
                        end
                    end
                    local function DescribeRiders(riders, indent)
                        for _, rider in ipairs(riders or {}) do
                            local alts = {}
                            for _, alt in ipairs(rider.requirement.alternatives) do
                                alts[#alts + 1] = string.format("%s=%s", alt.kind, alt.name)
                            end
                            line("%s%s: %s (%s)", indent, EncounterScript.RiderLabel(rider.effect, rider.round), rider.text, table.concat(alts, " | "))
                        end
                    end
                    local function DescribeVersion(v, indent)
                        if v.roll ~= nil then
                            line("%sroll: %s: %s", indent, v.roll.name, v.roll.attr)
                            for t, tierText in ipairs(v.roll.tiers) do
                                if v.roll.teasers[t] ~= nil then
                                    line("%stier %d: [%s] => %s", indent, t, v.roll.teasers[t], tierText)
                                else
                                    line("%stier %d: %s", indent, t, tierText)
                                end
                                for _, effect in ipairs(v.roll.effects[t]) do
                                    line("%s  - %s", indent, EncounterScript.DescribeEffect(effect))
                                end
                            end
                            DescribeRiders(v.roll.riders, indent)
                        end
                        if v.free ~= nil then
                            line("%sno roll: %s", indent, v.free.text)
                            for _, effect in ipairs(v.free.effects) do
                                line("%s  - %s", indent, EncounterScript.DescribeEffect(effect))
                            end
                        end
                        DescribeRiders(v.riders, indent)
                    end
                    for _, o in ipairs(e.options) do
                        line("      option: %s%s", o.name, cond(EncounterScript.OptionIsSecret(o), " (SECRET)", ""))
                        DescribeVersion(o, "        ")
                        for _, k in ipairs(o.knacks or {}) do
                            local alts = {}
                            for _, alt in ipairs(k.requirement.alternatives) do
                                alts[#alts + 1] = string.format("%s=%s", alt.kind, alt.name)
                            end
                            line("        knack: if %s (%s)", k.requirementText, table.concat(alts, " | "))
                            DescribeVersion(k, "          ")
                        end
                    end
                end
            end
        end
    end
    for _, key in ipairs({ "towngate", "conclusion", "defeat" }) do
        local s = parse.story ~= nil and parse.story[key] or nil
        if s ~= nil then
            line("story %s: %s%s", s.title, s.text, cond(s.sceneTag ~= nil, string.format(" [[%s]]", tostring(s.sceneTag)), ""))
        end
    end
    for _, w in ipairs(parse.warnings or {}) do
        line("WARNING %s", w)
    end
    return table.concat(out, "\n")
end

--"1 surge" / "2 surges": a count with the noun it counts, correctly
--pluralized. The plural defaults to the singular with an "s" on the end;
--pass it explicitly for anything irregular. Written without cond() so the
--pure-Lua parser tests can call it with no engine globals present.
function EncounterScript.Plural(qty, singular, plural)
    if qty == 1 then
        return string.format("%d %s", qty, singular)
    end
    return string.format("%d %s", qty, plural or (singular .. "s"))
end

function EncounterScript.DescribeEffect(effect)
    --most lines read differently for one hero and for the whole party.
    local party = effect.target == "party"
    local qty = effect.qty ~= nil and string.format("%d", effect.qty) or nil
    if effect.kind == "item" then
        local args = { qty = qty, item = effect.name }
        return cond(party, T("script.effect.item.party", args), T("script.effect.item.self", args))
    elseif effect.kind == "stamina" then
        if effect.dice ~= nil then
            local args = { dice = effect.dice }
            return cond(party, T("script.effect.stamina_dice.party", args), T("script.effect.stamina_dice.self", args))
        end
        return cond(party, T("script.effect.stamina.party", { qty = qty }), T("script.effect.stamina.self", { qty = qty }))
    elseif effect.kind == "heal" then
        return cond(party, T("script.effect.heal.party", { qty = qty }), T("script.effect.heal.self", { qty = qty }))
    elseif effect.kind == "temphp" then
        return cond(party, T("script.effect.temp_stamina.party", { qty = qty }), T("script.effect.temp_stamina.self", { qty = qty }))
    elseif effect.kind == "surges" then
        return cond(party, TP("script.effect.surges.party", effect.qty), TP("script.effect.surges.self", effect.qty))
    elseif effect.kind == "recovery" then
        return cond(party, T("script.effect.recovery_value.party", { qty = qty }), T("script.effect.recovery_value.self", { qty = qty }))
    elseif effect.kind == "loserecovery" then
        if effect.dice ~= nil then
            local args = { dice = effect.dice }
            return cond(party, T("script.effect.lose_recoveries_dice.party", args), T("script.effect.lose_recoveries_dice.self", args))
        end
        return cond(party, TP("script.effect.lose_recoveries.party", effect.qty), TP("script.effect.lose_recoveries.self", effect.qty))
    elseif effect.kind == "herotoken" then
        return TP("script.effect.hero_tokens", effect.qty)
    elseif effect.kind == "intelligence" then
        return T("script.effect.intelligence", { qty = qty })
    elseif effect.kind == "malice" then
        return T("script.effect.malice", { qty = qty })
    elseif effect.kind == "track" then
        local name = effect.trackName or effect.name
        if effect.undeclared then
            return T("script.effect.track_undeclared", { track = name })
        end
        return T("script.effect.track", { track = name, delta = string.format("%s%d", cond((effect.delta or 0) < 0, "", "+"), effect.delta or 0) })
    elseif effect.kind == "ally" then
        return T("script.effect.ally", { ally = effect.name })
    elseif effect.kind == "vanquish" then
        return T("script.effect.vanquish")
    elseif effect.kind == "initiative" then
        return EncounterScript.DescribeInitiativeOutcome(effect.outcome)
    elseif effect.kind == "nosurprise" then
        return EncounterScript.DescribeSurpriseImmunity()
    elseif effect.kind == "herosurprised" then
        return T("script.effect.hero_surprised")
    elseif effect.kind == "retreatkill" then
        return T("script.effect.retreat_kill")
    elseif effect.kind == "fairinitiative" then
        return EncounterScript.DescribeFairInitiative()
    elseif effect.kind == "knowstamina" then
        return EncounterScript.DescribeKnowStamina(effect.keyword)
    elseif effect.kind == "revealzones" then
        return EncounterScript.DescribeRevealZones(effect.zone)
    elseif effect.kind == "unlock" then
        return T("script.effect.unlock", { entry = effect.name })
    elseif effect.kind == "goto" then
        return T("script.effect.goto", { section = effect.name })
    elseif effect.kind == "uncover" then
        return T("script.effect.uncover", { clue = effect.name })
    elseif effect.kind == "testmod" then
        if effect.effect == "doubleedge" then
            return T("script.effect.test_mod.double_edge", { test = effect.name })
        elseif effect.effect == "bane" then
            return T("script.effect.test_mod.bane", { test = effect.name })
        elseif effect.effect == "doublebane" then
            return T("script.effect.test_mod.double_bane", { test = effect.name })
        end
        return T("script.effect.test_mod.edge", { test = effect.name })
    elseif effect.kind == "rolltable" then
        if effect.qty == 1 then
            return T("script.effect.roll_table.once", { table = effect.name })
        end
        return T("script.effect.roll_table.times", { times = tostring(effect.qty), table = effect.name })
    elseif effect.kind == "damageboon" then
        return cond(party, T("script.effect.rolled_damage.party", { qty = qty }), T("script.effect.rolled_damage.self", { qty = qty }))
    elseif effect.kind == "immunityboon" then
        local args = { damage_type = tostring(effect.damageType), qty = qty }
        return cond(party, T("script.effect.immunity.party", args), T("script.effect.immunity.self", args))
    elseif effect.kind == "foeimmunity" or effect.kind == "foeweakness" then
        return EncounterScript.DescribeFoeResistance(effect)
    elseif effect.kind == "maxstamina" then
        return cond(party, T("script.effect.max_stamina.party", { qty = qty }), T("script.effect.max_stamina.self", { qty = qty }))
    elseif effect.kind == "loseconsumable" then
        return cond(party, TP("script.effect.lose_consumables.party", effect.qty), TP("script.effect.lose_consumables.self", effect.qty))
    elseif effect.kind == "startzone" then
        return EncounterScript.DescribeStartZone(effect.zone)
    elseif effect.kind == "revealobject" then
        return EncounterScript.DescribeRevealObject(effect.object)
    end
    if effect.unrecognized then
        return T("script.effect.narrative_unrecognized", { text = effect.text })
    end
    return T("script.effect.narrative", { text = effect.text })
end

--The player-facing line for a stamina reveal: "The party knows the Stamina
--of Goblins".
function EncounterScript.DescribeKnowStamina(keyword)
    keyword = tostring(keyword or "")
    local shown = string.upper(string.sub(keyword, 1, 1)) .. string.sub(keyword, 2) .. "s"
    return T("script.know_stamina", { monsters = shown })
end

--The player-facing line for "the undead gain damage immunity 2" (also what
--the stage shows in the applied-effects list).
function EncounterScript.DescribeFoeResistance(effect)
    local keyword = tostring(effect.keyword or "")
    local args = {
        monsters = string.upper(string.sub(keyword, 1, 1)) .. string.sub(keyword, 2),
        damage_type = tostring(effect.damageType or "damage"),
        qty = tostring(effect.qty or 1),
    }
    if effect.kind == "foeweakness" then
        return T("script.effect.foe_weakness", args)
    end
    return T("script.effect.foe_immunity", args)
end

--The player-facing line for an initiative outcome (also what the stage
--shows in the applied-effects list).
--
--`immune` is "the party already has surprise immunity" (`you cannot be
--surprised` landed earlier in this montage). A "surprised" clause under
--immunity still hands the initiative to the monsters, but no hero takes
--the condition -- and announcing it as "the heroes will begin the
--encounter surprised" told the party the exact opposite of what was about
--to happen (reported live 2026-09-20). Say both halves instead.
function EncounterScript.DescribeInitiativeOutcome(outcome, immune)
    if outcome == "surprised" then
        if immune then
            return T("script.initiative.surprised_but_immune")
        end
        return T("script.initiative.surprised")
    elseif outcome == "surprise" then
        return T("script.initiative.surprise")
    elseif outcome == "win" then
        return T("script.initiative.win")
    elseif outcome == "lose" then
        return T("script.initiative.lose")
    end
    return T("script.initiative.other", { outcome = tostring(outcome) })
end

--The player-facing line for the surprise-immunity boon.
function EncounterScript.DescribeSurpriseImmunity()
    return T("script.no_surprise")
end

--- the clause catalogue ------------------------------------------------------
--
--Every mechanical clause kind ParseClause knows, for the montage builder's
--outcome picker: a label, a group, the parameters it takes (in the order
--the picker shows them) and defaults for a new one. ClauseText writes the
--canonical clause for an effect table, and the tests check that every
--kind's clause parses back to the same kind and values -- so the picker
--cannot drift from the grammar.
--
--Parameters name the effect field they set:
--  target (self/party), qty, recoveries (qty, or dice "1d3"), item, monster,
--  entry (a locked entry to unlock), option (a test of this montage),
--  table (a dice table of the entry), testeffect (edge/bane/...), outcome
--  (initiative), keyword (monster keyword), zone (zone keyword), object
--  (map object), damageType.
EncounterScript.CLAUSES = {
    { kind = "item", group = T("author.script.clause_group.reward"), label = T("author.script.clause.item"), params = { "target", "qty", "item" },
        defaults = { target = "self", qty = 1, name = "Healing Potion" } },
    { kind = "herotoken", group = T("author.script.clause_group.reward"), label = T("author.script.clause.herotoken"), params = { "qty" }, defaults = { qty = 1 } },
    { kind = "intelligence", group = T("author.script.clause_group.reward"), label = T("author.script.clause.intelligence"), params = { "qty" }, defaults = { qty = 1 } },
    { kind = "heal", group = T("author.script.clause_group.reward"), label = T("author.script.clause.heal"), params = { "target", "qty" }, defaults = { target = "self", qty = 5 } },
    { kind = "temphp", group = T("author.script.clause_group.reward"), label = T("author.script.clause.temphp"), params = { "target", "qty" }, defaults = { target = "self", qty = 5 } },
    { kind = "surges", group = T("author.script.clause_group.reward"), label = T("author.script.clause.surges"), params = { "target", "qty" }, defaults = { target = "self", qty = 1 } },
    { kind = "recovery", group = T("author.script.clause_group.reward"), label = T("author.script.clause.recovery"), params = { "target", "qty" }, defaults = { target = "self", qty = 2 } },
    { kind = "damageboon", group = T("author.script.clause_group.reward"), label = T("author.script.clause.damageboon"), params = { "target", "qty" }, defaults = { target = "self", qty = 1 } },
    { kind = "immunityboon", group = T("author.script.clause_group.reward"), label = T("author.script.clause.immunityboon"), params = { "target", "damageType", "qty" },
        defaults = { target = "self", damageType = "poison", qty = 2 } },
    { kind = "ally", group = T("author.script.clause_group.reward"), label = T("author.script.clause.ally"), params = { "monster" }, defaults = { name = "Wolf" } },
    { kind = "stamina", group = T("author.script.clause_group.cost"), label = T("author.script.clause.stamina"), params = { "target", "staminaloss" }, defaults = { target = "self", qty = 3 } },
    { kind = "loserecovery", group = T("author.script.clause_group.cost"), label = T("author.script.clause.loserecovery"), params = { "target", "recoveries" }, defaults = { target = "self", qty = 1 } },
    { kind = "loseconsumable", group = T("author.script.clause_group.cost"), label = T("author.script.clause.loseconsumable"), params = { "target", "qty" }, defaults = { target = "self", qty = 1 } },
    { kind = "maxstamina", group = T("author.script.clause_group.cost"), label = T("author.script.clause.maxstamina"), params = { "target", "qty" }, defaults = { target = "self", qty = 5 } },
    { kind = "malice", group = T("author.script.clause_group.cost"), label = T("author.script.clause.malice"), params = { "qty" }, defaults = { qty = 1 } },
    { kind = "initiative", group = T("author.script.clause_group.next_encounter"), label = T("author.script.clause.initiative"), params = { "outcome" }, defaults = { outcome = "win" } },
    { kind = "nosurprise", group = T("author.script.clause_group.next_encounter"), label = T("author.script.clause.nosurprise"), params = {}, defaults = {} },
    { kind = "herosurprised", group = T("author.script.clause_group.next_encounter"), label = T("author.script.clause.herosurprised"), params = {}, defaults = {} },
    { kind = "retreatkill", group = T("author.script.clause_group.next_encounter"), label = T("author.script.clause.retreatkill"), params = {}, defaults = {} },
    { kind = "fairinitiative", group = T("author.script.clause_group.next_encounter"), label = T("author.script.clause.fairinitiative"), params = {}, defaults = {} },
    { kind = "knowstamina", group = T("author.script.clause_group.next_encounter"), label = T("author.script.clause.knowstamina"), params = { "keyword" }, defaults = { keyword = "goblin" } },
    { kind = "foeimmunity", group = T("author.script.clause_group.next_encounter"), label = T("author.script.clause.foeimmunity"), params = { "keyword", "foeDamageType", "qty" }, defaults = { keyword = "undead", damageType = "damage", qty = 1 } },
    { kind = "foeweakness", group = T("author.script.clause_group.next_encounter"), label = T("author.script.clause.foeweakness"), params = { "keyword", "foeDamageType", "qty" }, defaults = { keyword = "undead", damageType = "holy", qty = 3 } },
    { kind = "revealzones", group = T("author.script.clause_group.next_encounter"), label = T("author.script.clause.revealzones"), params = { "zone" }, defaults = { zone = "trap" } },
    { kind = "startzone", group = T("author.script.clause_group.next_encounter"), label = T("author.script.clause.startzone"), params = { "zone" }, defaults = { zone = "start2" } },
    { kind = "revealobject", group = T("author.script.clause_group.next_encounter"), label = T("author.script.clause.revealobject"), params = { "object" }, defaults = { object = "Treasure Chest" } },
    { kind = "vanquish", group = T("author.script.clause_group.montage"), label = T("author.script.clause.vanquish"), params = {}, defaults = {} },
    { kind = "unlock", group = T("author.script.clause_group.montage"), label = T("author.script.clause.unlock"), params = { "entry" }, defaults = { name = "", hidden = true } },
    { kind = "testmod", group = T("author.script.clause_group.montage"), label = T("author.script.clause.testmod"), params = { "testeffect", "option" }, defaults = { effect = "edge", name = "" } },
    { kind = "rolltable", group = T("author.script.clause_group.montage"), label = T("author.script.clause.rolltable"), params = { "qty", "table" }, defaults = { qty = 1, name = "" } },
}

--kind -> catalogue row.
function EncounterScript.ClauseInfo(kind)
    for _, c in ipairs(EncounterScript.CLAUSES) do
        if c.kind == kind then
            return c
        end
    end
    return nil
end

local INITIATIVE_CLAUSES = {
    win = "You win the initiative",
    lose = "You lose the initiative",
    surprise = "You surprise the enemy",
    surprised = "You begin the encounter surprised",
}

local TEST_EFFECT_WORDS = { edge = "an edge", doubleedge = "a double edge", bane = "a bane", doublebane = "a double bane" }

--"Goblin" -> "Goblin", "goblin" -> "Goblin".
local function Capitalized(s)
    s = tostring(s or "")
    return string.upper(string.sub(s, 1, 1)) .. string.sub(s, 2)
end

--The canonical clause for an effect (the fields ParseClause returns), as
--written prose a player can read. Returns nil for a kind with no clause
--(narrative).
function EncounterScript.ClauseText(e)
    local kind = e.kind
    local party = e.target == "party"
    local qty = tonumber(e.qty) or 1
    --"You gain" / "Each party member gains"
    local function Who(selfVerb, partyVerb)
        return cond(party, "Each party member " .. partyVerb, "You " .. selfVerb)
    end
    if kind == "item" then
        local name = trim(e.name or "")
        if qty > 1 and not string.match(name, "[sS]$") then
            name = name .. "s"
        end
        return string.format("%s %d %s", Who("gain", "gains"), qty, name)
    elseif kind == "herotoken" then
        return string.format("+%s", EncounterScript.Plural(qty, "hero token"))
    elseif kind == "intelligence" then
        return string.format("+%d Intelligence", qty)
    elseif kind == "malice" then
        return string.format("+%d Malice", qty)
    elseif kind == "heal" then
        return string.format("%s %d Stamina", Who("heal", "heals"), qty)
    elseif kind == "temphp" then
        return string.format("%s %d temporary Stamina", Who("gain", "gains"), qty)
    elseif kind == "surges" then
        return string.format("%s %s", Who("gain", "gains"), EncounterScript.Plural(qty, "surge"))
    elseif kind == "recovery" then
        return string.format("%s recovery value is increased by %d", cond(party, "Each party member's", "Your"), qty)
    elseif kind == "damageboon" then
        return string.format("%s rolled damage is increased by %d", cond(party, "Each party member's", "Your"), qty)
    elseif kind == "immunityboon" then
        return string.format("%s %s immunity %d", Who("gain", "gains"), lower(e.damageType or "poison"), qty)
    elseif kind == "foeimmunity" then
        return string.format("Every %s gains %s immunity %d", Capitalized(e.keyword), lower(e.damageType or "damage"), qty)
    elseif kind == "foeweakness" then
        return string.format("Every %s has %s weakness %d", Capitalized(e.keyword), lower(e.damageType or "damage"), qty)
    elseif kind == "ally" then
        local name = trim(e.name or "")
        return string.format("%s %s joins you", cond(string.match(lower(name), "^[aeiou]") ~= nil, "An", "A"), name)
    elseif kind == "stamina" then
        if e.dice ~= nil and e.dice ~= "" then
            return string.format("%s %s Stamina", Who("lose", "loses"), e.dice)
        end
        return string.format("%s %d Stamina", Who("lose", "loses"), qty)
    elseif kind == "loserecovery" then
        if e.dice ~= nil and e.dice ~= "" then
            return string.format("%s %s recoveries", Who("lose", "loses"), e.dice)
        end
        return string.format("%s %s", Who("lose", "loses"), EncounterScript.Plural(qty, "recovery", "recoveries"))
    elseif kind == "loseconsumable" then
        if qty == 1 then
            return Who("lose", "loses") .. " a consumable"
        end
        return string.format("%s %d consumables", Who("lose", "loses"), qty)
    elseif kind == "maxstamina" then
        return string.format("%s maximum Stamina is reduced by %d", cond(party, "Each party member's", "Your"), qty)
    elseif kind == "initiative" then
        return INITIATIVE_CLAUSES[e.outcome or "win"] or INITIATIVE_CLAUSES.win
    elseif kind == "nosurprise" then
        return "You cannot be surprised"
    elseif kind == "herosurprised" then
        return "PC is surprised"
    elseif kind == "retreatkill" then
        return "One of the fleeing monsters is destroyed"
    elseif kind == "fairinitiative" then
        return "The encounter begins with a fair roll"
    elseif kind == "knowstamina" then
        return "You know the Stamina of every " .. Capitalized(e.keyword)
    elseif kind == "revealzones" then
        return string.format("Reveal the %s zones during the next combat", Capitalized(e.zone))
    elseif kind == "startzone" then
        return string.format("The %s zone becomes a starting area", Capitalized(e.zone))
    elseif kind == "revealobject" then
        return string.format("Reveal the %s object", trim(e.object or ""))
    elseif kind == "vanquish" then
        return "The threat is vanquished"
    elseif kind == "unlock" then
        return "Unlock " .. trim(e.name or "")
    elseif kind == "testmod" then
        local because = ""
        if e.reason ~= nil and trim(e.reason) ~= "" then
            because = ": " .. trim(e.reason)
            if e.detail ~= nil and trim(e.detail) ~= "" then
                because = string.format("%s (%s)", because, trim(e.detail))
            end
        end
        return string.format("The party has %s on %s%s", TEST_EFFECT_WORDS[e.effect or "edge"] or TEST_EFFECT_WORDS.edge, trim(e.name or ""), because)
    elseif kind == "rolltable" then
        local times = qty == 1 and "" or (qty == 2 and "twice " or string.format("%d times ", qty))
        return string.format("Roll %son %s", times, trim(e.name or ""))
    end
    return nil
end
