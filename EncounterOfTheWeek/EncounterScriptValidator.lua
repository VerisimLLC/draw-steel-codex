--Encounter of the Week: the script validator, a dev-only panel.
--
--Reads a week's journal document through the SAME parser the runtime uses
--(EncounterScript.Parse) and lays the result out: every beat, round, entry
--and test, with each outcome line marked up to show which clauses the
--effect grammar recognized as rules and which fell through as flavour.
--Nothing here re-implements a rule. A clause lights up because
--EncounterScript.ParseEffects returned a mechanical effect for it -- the
--same call EncounterMontage.ApplyEffects makes when the tier lands -- and
--each rule's plain-English line is EncounterScript.DescribeEffect, the one
--the "/eotwscript" dump uses. So the panel cannot drift from the runtime.
--
--On top of the parser's own warnings it runs the checks a pure module
--cannot: every item, monster, object asset and zone keyword a script names
--is looked up in the live tables (the same FindGear / FindMonster /
--FindObjectAsset / FindKeyword the runtime uses), and every power roll's
--"Attr (Skills)" goes through EncounterScript.ParseAttr to catch the two
--silent authoring traps -- a characteristic that matched nothing, and a
--skill name that is not one of Skill.skillsDropdownOptions.

local mod = dmhub.GetModLoading()

local T = UIText.T
local TP = UIText.Plural

EncounterScriptValidator = {}

EncounterScriptValidator.panelName = "Encounter Script"

local RULE_COLOR = "#7fd97f"
local PROBLEM_COLOR = "#e88a8a"
--amber, not red: an unmatched clause is usually deliberate flavour, and
--only sometimes a rule with a typo in it.
local UNMATCHED_COLOR = "#d8a25a"
local FLAVOUR_COLOR = "#9a9a9a"

local function lower(s)
    return string.lower(s or "")
end

local function trim(s)
    return (string.gsub(s or "", "^%s+", ""):gsub("%s+$", ""))
end

--- the documents to choose from ---------------------------------------------

--Every markdown journal document, so a week can be checked before its map
--is the one you are standing on. The current map's script (whatever
--EncounterMontage.FindMapScript would pick) is marked, and is what the
--panel opens on.
local function DocumentOptions()
    local found = {}
    local docs = dmhub.GetTable("documents") or {}
    local currentId = nil
    pcall(function() currentId = EncounterMontage.FindMapScript(true).docid end)
    for docid, doc in unhidden_pairs(docs) do
        if doc.typeName == "MarkdownDocument" then
            local name = doc.description
            if type(name) ~= "string" or trim(name) == "" then
                name = T("author.validator.documents.untitled")
            end
            found[#found + 1] = {
                id = docid,
                text = cond(docid == currentId, T("author.validator.documents.this_map", { name = name }), name),
                sortKey = lower(name),
                current = docid == currentId,
            }
        end
    end
    --this map's script first, then by name.
    table.sort(found, function(a, b)
        if a.current ~= b.current then
            return a.current
        end
        if a.sortKey ~= b.sortKey then
            return a.sortKey < b.sortKey
        end
        return a.id < b.id
    end)
    --the dropdown gets id/text only; the sort keys are ours.
    local options = {}
    for _, f in ipairs(found) do
        options[#options + 1] = { id = f.id, text = f.text }
    end
    return options, currentId
end

--The map a document is filed under, or nil: its sub-document links resolve
--against that map's journal first, as they do at runtime.
local function DocumentMap(doc)
    for _, map in ipairs(game.maps or {}) do
        if CustomDocument.IsDocInAccessibleRoot(doc, { [map.id] = true }) then
            return map.id
        end
    end
    return nil
end

--The document as the runtime reads it: sub-documents spliced in, parsed.
local function LoadDocument(docid)
    local doc = (dmhub.GetTable("documents") or {})[docid]
    if doc == nil then
        return nil
    end
    local script = EncounterMontage.LoadScript(docid, DocumentMap(doc))
    return script ~= nil and script.parse or nil
end

--- the checks the pure parser cannot make -----------------------------------

--Every name a script hands to the engine, with whether the engine can find
--it. Returns a list of { ok, text }.
local function NameChecks(parse)
    local out = {}
    local function Check(ok, fmt, ...)
        out[#out + 1] = { ok = ok, text = string.format(fmt, ...) }
    end

    local items, monsters = {}, {}
    pcall(function() items, monsters = EncounterScript.ReferencedNames(parse) end)
    local names = {}
    for name in pairs(items or {}) do
        names[#names + 1] = { kind = "item", name = name }
    end
    for name in pairs(monsters or {}) do
        names[#names + 1] = { kind = "monster", name = name }
    end

    --zones and objects are named by the encounter beat's setup lines and by
    --any "reveal <zone>" clause; neither is in ReferencedNames, which only
    --walks the effects the montage grants.
    local zones = {}
    local function CollectZones(effects)
        for _, effect in ipairs(effects or {}) do
            if effect.kind == "revealzones" and effect.zone ~= nil then
                zones[effect.zone] = true
            end
        end
    end
    for _, beat in ipairs(parse.beats or {}) do
        for _, ins in ipairs(beat.setup or {}) do
            if ins.kind == "placeobjects" then
                names[#names + 1] = { kind = "object", name = ins.object }
                zones[ins.zone] = true
            end
        end
        for _, r in ipairs(beat.reinforcements or {}) do
            if r.zone ~= nil then
                zones[r.zone] = true
            end
        end
        for _, section in ipairs(EncounterScript.NarrativeSections(beat)) do
            for _, o in ipairs(section.options) do
                for _, effects in ipairs(EncounterScript.OptionEffectLists(o)) do
                    CollectZones(effects)
                end
            end
        end
        for _, entry in ipairs(EncounterScript.MontageEntries(beat)) do
            if entry.consequence ~= nil then
                CollectZones(entry.consequence.effects)
            end
            for _, o in ipairs(entry.options) do
                for _, effects in ipairs(EncounterScript.OptionEffectLists(o)) do
                    CollectZones(effects)
                end
            end
        end
    end
    for zone in pairs(zones) do
        names[#names + 1] = { kind = "zone", name = zone }
    end

    table.sort(names, function(a, b)
        if a.kind ~= b.kind then
            return a.kind < b.kind
        end
        return lower(a.name) < lower(b.name)
    end)

    for _, n in ipairs(names) do
        local id = nil
        if n.kind == "item" then
            pcall(function() id = EncounterMontage.FindGear(n.name) end)
        elseif n.kind == "monster" then
            pcall(function() id = EncounterMontage.FindMonster(n.name) end)
        elseif n.kind == "object" then
            pcall(function() id = EncounterZones.FindObjectAsset(n.name) end)
        elseif n.kind == "zone" then
            pcall(function() id = EncounterZones.FindKeyword(n.name) end)
        end
        local found = id ~= nil
        local text
        if n.kind == "item" then
            text = cond(found, T("author.validator.names.item_found", { name = tostring(n.name) }), T("author.validator.names.item_not_found", { name = tostring(n.name) }))
        elseif n.kind == "monster" then
            text = cond(found, T("author.validator.names.monster_found", { name = tostring(n.name) }), T("author.validator.names.monster_not_found", { name = tostring(n.name) }))
        elseif n.kind == "object" then
            text = cond(found, T("author.validator.names.object_found", { name = tostring(n.name) }), T("author.validator.names.object_not_found", { name = tostring(n.name) }))
        else
            text = cond(found, T("author.validator.names.zone_found", { name = tostring(n.name) }), T("author.validator.names.zone_not_found", { name = tostring(n.name) }))
        end
        Check(found, "%s", text)
    end
    return out
end

--A power roll's "Presence (Empathize, Lie, Flirt)" put through the SAME
--EncounterScript.ParseAttr the roll dialog uses. Returns a list of problem
--strings: no characteristic at all (the test has nothing to roll), and any
--name in the parentheses that matched no Skill.skillsDropdownOptions entry
--(it contributes nothing, silently -- the trap the design doc warns about).
local function AttrProblems(attr)
    local problems = {}
    local characteristics, skills = nil, nil
    local ok = pcall(function()
        characteristics, skills = EncounterScript.ParseAttr(attr, creature.attributesInfo, Skill.skillsDropdownOptions)
    end)
    if not ok then
        return problems
    end
    if next(characteristics or {}) == nil then
        problems[#problems + 1] = T("author.validator.problems.no_characteristic", { attr = tostring(attr) })
    end
    local inside = string.match(attr or "", "%((.*)%)")
    for token in string.gmatch(inside or "", "[^,]+") do
        token = trim(token)
        if token ~= "" then
            local matched = false
            for _, skillInfo in ipairs(Skill.skillsDropdownOptions or {}) do
                local name = skillInfo.text
                if type(name) == "string" and name ~= "" and string.find(lower(token), lower(name), 1, true) ~= nil then
                    matched = true
                    break
                end
            end
            if not matched then
                problems[#problems + 1] = T("author.validator.problems.not_a_skill", { skill = token })
            end
        end
    end
    return problems
end

--- the report ----------------------------------------------------------------

--One row of the report: { depth, text, class }. `class` picks the colour
--(see the styles below); the text may carry rich-text colour tags of its
--own, which is how a tier line highlights the clauses that are rules.
local GauntletRouteRows

local function Report(parse)
    local GauntletSectionRows
    local rows = {}
    local counts = { beats = 0, entries = 0, options = 0, rules = 0, flavour = 0 }
    local problems = {}

    local function Row(depth, class, fmt, ...)
        rows[#rows + 1] = { depth = depth, class = class, text = string.format(fmt, ...) }
    end
    local function Problem(fmt, ...)
        problems[#problems + 1] = string.format(fmt, ...)
    end

    --A tier or Consequence: line -- what the players read, with every
    --recognized clause lit -- then one line per effect saying what the
    --engine will actually do with it.
    local function RulesFor(depth, label, text)
        local shown = EncounterScript.MarkupRules(text, "<color=" .. RULE_COLOR .. ">", "</color>")
        Row(depth, "tier", "%s%s", label, shown)
        for _, effect in ipairs(EncounterScript.ParseEffects(text)) do
            local described = EncounterScript.DescribeEffect(effect)
            if EncounterScript.EffectIsMechanical(effect) then
                counts.rules = counts.rules + 1
                Row(depth + 1, "rule", "%s", cond(effect.hidden, T("author.validator.report.hidden_rule", { rule = tostring(described) }), described))
            else
                counts.flavour = counts.flavour + 1
                Row(depth + 1, cond(effect.unrecognized, "flavourUnknown", "flavour"), "%s", described)
            end
        end
    end

    local function Tags(entry)
        local tags = {}
        if entry.required then tags[#tags + 1] = T("author.validator.report.tag_required") end
        if entry.locked then tags[#tags + 1] = T("author.validator.report.tag_locked") end
        if entry.temporary then tags[#tags + 1] = T("author.validator.report.tag_temporary") end
        if #tags == 0 then
            return ""
        end
        return string.format("  (%s)", table.concat(tags, ", "))
    end

    --A Gauntlet section: what kind it is, its tags, where it leaves to, the
    --vote's question and how long its arrival scene is.
    function GauntletSectionRows(entry)
        local kind = T("author.validator.report.gauntlet_kind_challenge")
        if entry.kind == "choice" then
            kind = T("author.validator.report.gauntlet_kind_vote")
        elseif entry.kind == "event" then
            kind = T("author.validator.report.gauntlet_kind_event")
        end
        local tags = {}
        if entry.detour then
            tags[#tags + 1] = T("author.validator.report.gauntlet_tag_detour")
        end
        if entry.minPlayers ~= nil then
            if entry.maxPlayers == nil then
                tags[#tags + 1] = T("author.validator.report.gauntlet_tag_min", { min = entry.minPlayers })
            else
                tags[#tags + 1] = T("author.validator.report.gauntlet_tag_range", { min = entry.minPlayers, max = entry.maxPlayers })
            end
        end
        local tagText = ""
        if #tags > 0 then
            tagText = string.format("  (%s)", table.concat(tags, ", "))
        end
        Row(2, "entry", "%s", T("author.validator.report.gauntlet_section", { kind = kind, name = tostring(entry.name), tags = tagText }))
        if (entry.prompt or "") ~= "" then
            Row(3, "note", "%s", T("author.validator.report.gauntlet_prompt", { prompt = entry.prompt }))
        end
        if entry.scene ~= nil and #entry.scene > 0 then
            Row(3, "note", "%s", T("author.validator.report.gauntlet_arrival", { count = #entry.scene }))
        end
        if entry.exit ~= nil then
            Row(3, "rule", "%s", T("author.validator.report.gauntlet_exit", { target = tostring(entry.exit.name) }))
        end
    end

    for bi, beat in ipairs(parse.beats or {}) do
        counts.beats = counts.beats + 1
        Row(0, "beat", "%s", cond(beat.implicit, T("author.validator.report.beat_implicit", { number = bi, title = beat.title or "", kind = tostring(beat.kind) }),
            T("author.validator.report.beat", { number = bi, title = beat.title or "", kind = tostring(beat.kind) })))
        if beat.sceneTag ~= nil then
            Row(1, "note", "%s", T("author.validator.report.scene_tag", { tag = tostring(beat.sceneTag) }))
        end
        if beat.intro ~= nil and trim(beat.intro) ~= "" then
            Row(1, "note", "%s", T("author.validator.report.intro", { intro = beat.intro }))
        end
        if beat.kind == "negotiation" then
            for _, trait in ipairs(beat.traits) do
                Row(1, "note", "%s", T("author.validator.negotiation.trait", { kind = trait.kind, trait = trait.name, start = trait.start }))
            end
            for _, argument in ipairs(beat.arguments) do
                counts.options = counts.options + 1
                Row(1, "note", "%s", T("author.validator.negotiation.argument", { argument = argument.name, kind = argument.kind }))
            end
            for _, problem in ipairs(EncounterScript.NegotiationProblems(beat, parse)) do
                Problem("%s", T("author.validator.negotiation.problem", { npc = beat.name, problem = problem }))
            end
            local found = beat.playedBy ~= "" and EncounterMontage.FindMonster(beat.playedBy) or nil
            if beat.playedBy ~= "" and found == nil then
                Problem("%s", T("author.validator.negotiation.no_monster", { npc = beat.name, monster = beat.playedBy }))
            end
        end
        for _, u in ipairs(beat.unlocks or {}) do
            Row(1, "rule", "%s", T("author.validator.report.unlocks_beat", { feature = tostring(u.name) }))
        end

        for _, ins in ipairs(beat.setup or {}) do
            if ins.kind == "placeobjects" then
                Row(1, "rule", "%s", cond(ins.deleteOthers, T("author.validator.report.setup_place_delete", { label = tostring(ins.label), qty = ins.qty, object = tostring(ins.object), zone = tostring(ins.zone) }),
                    T("author.validator.report.setup_place", { label = tostring(ins.label), qty = ins.qty, object = tostring(ins.object), zone = tostring(ins.zone) })))
            elseif ins.kind == "bystanders" then
                Row(1, "rule", "%s", T("author.validator.report.setup_bystanders", { label = tostring(ins.label), names = table.concat(ins.names or {}, ", ") }))
            elseif ins.kind == "victory" then
                Row(1, "rule", "%s: %s", ins.label, EncounterScript.DescribeVictory(ins) or "?")
            elseif ins.kind == "mark" then
                Row(1, "rule", "%s", T("author.validator.report.setup_mark", { who = tostring(ins.whoText) }))
            elseif ins.kind == "parallax" then
                Row(1, "rule", "%s", T("author.validator.report.setup_parallax", { level = tostring(ins.level) }))
            elseif ins.kind == "herolevel" then
                Row(1, "rule", "%s", T("author.validator.report.setup_hero_level", { level = tostring(ins.level) }))
            elseif ins.kind == "minvictories" then
                Row(1, "rule", "%s", T("author.validator.report.setup_min_victories", { count = tostring(ins.count) }))
            elseif ins.kind == "consequence" then
                --shown below for every encounter beat, line or not.
            elseif ins.kind == "aibehavior" then
                Row(1, "rule", "%s", T("author.validator.report.setup_ai_behavior", { label = tostring(ins.label), text = EncounterScript.DescribeAIBehavior(ins) }))
                local monsterAI = rawget(_G, "MonsterAI")
                if monsterAI ~= nil and monsterAI.FindBehavior(ins.behavior) == nil then
                    local known = {}
                    for id, _ in pairs(monsterAI.behaviors) do
                        known[#known + 1] = id
                    end
                    table.sort(known)
                    Problem("%s", T("author.validator.problems.unknown_ai_behavior", { where = tostring(EncounterScript.LineLabel(parse, ins.line)), behavior = tostring(ins.behavior), known = table.concat(known, ", ") }))
                end
            else
                Row(1, "flavourUnknown", "%s", T("author.validator.report.setup_unrecognized", { label = tostring(ins.label), text = tostring(ins.text) }))
                Problem("%s", T("author.validator.problems.setup_not_understood", { where = tostring(EncounterScript.LineLabel(parse, ins.line)), text = tostring(ins.text) }))
            end
        end
        --what happens to a hero who dies here (its Consequence line, else Retreat).
        if beat.kind == "encounter" then
            Row(1, "rule", "%s", T("author.validator.report.setup_consequence_" .. EncounterScript.FindConsequence({ beats = { beat } })))
            --each mode line overrides it in that mode only, so name the mode.
            for _, ins in ipairs(beat.setup or {}) do
                if ins.kind == "consequence" and ins.mode ~= nil then
                    --Deadly Mode never retreats (EncounterOfTheWeekGame.Consequence): report what plays.
                    local consequence = ins.consequence
                    if ins.mode == "deadly" and consequence == "retreat" then
                        consequence = "death"
                    end
                    Row(1, "rule", "%s", T("author.validator.report.setup_consequence_in_mode", {
                        mode = ins.mode, text = T("author.validator.report.setup_consequence_" .. consequence) }))
                end
            end
        end

        for _, n in ipairs(beat.narrations or {}) do
            Row(1, "entry", "%s", T("author.validator.report.narration", { name = tostring(n.name) }))
            if n.event ~= nil then
                Row(2, "rule", "%s", T("author.validator.report.narration_when", {
                    when = EncounterScript.NarrationEventText(n.event), ["repeat"] = EncounterScript.NarrationRepeatText(n["repeat"]) }))
            end
            for _, l in ipairs(n.lines or {}) do
                Row(2, "flavour", "%s", T("author.validator.report.narration_line", { text = tostring(l.text) }))
            end
        end

        for _, r in ipairs(beat.reinforcements or {}) do
            Row(1, "entry", "%s", T("author.validator.report.reinforcements", { name = tostring(r.name) }))
            Row(2, "rule", "%s", r.schedule ~= nil and T("author.validator.report.arrive", { schedule = tostring(EncounterScript.DescribeSchedule(r.schedule)) }) or T("author.validator.report.arrive_never"))
            Row(2, "rule", "%s", r.zone ~= nil and T("author.validator.report.enter_zone", { zone = r.zone }) or T("author.validator.report.enter_saved"))
            if #r.islands > 1 then
                Row(2, "note", "%s", T("author.validator.report.islands_take_turns", { count = #r.islands }))
            else
                Row(2, "note", "%s", T("author.validator.report.islands", { count = #r.islands }))
            end
            for _, shout in ipairs(r.shouts or {}) do
                Row(2, "flavour", "%s", T("author.validator.report.shout", { text = tostring(shout) }))
            end
        end

        for _, section in ipairs(EncounterScript.NarrativeSections(beat)) do
            Row(1, "entry", "%s", T("author.validator.report.section", { name = tostring(section.name), mode = tostring(section.mode) }))
            for _, u in ipairs(section.unlocks or {}) do
                Row(2, "rule", "%s", T("author.validator.report.unlocks_section", { feature = tostring(u.name) }))
            end
            for _, o in ipairs(section.options) do
                counts.options = counts.options + 1
                Row(2, "option", "%s", cond(o.implicit, T("author.validator.report.option_implicit", { name = tostring(o.name) }), o.name))
                if #o.effects > 0 then
                    RulesFor(3, "", o.text)
                end
            end
        end

        for _, round in ipairs(beat.rounds or {}) do
            --a Gauntlet's one round is implicit: its sections are what matter.
            if not beat.gauntlet then
                Row(1, "round", "%s", cond(round.implicit, T("author.validator.report.round_implicit", { number = round.number }), T("author.validator.report.round", { number = round.number })))
            end
            for _, d in ipairs(round.scaling or {}) do
                Row(2, "rule", "%s", T("author.validator.report.scaling", { text = tostring(d.text) }))
            end
            for _, entry in ipairs(round.entries) do
                counts.entries = counts.entries + 1
                if beat.gauntlet then
                    GauntletSectionRows(entry)
                else
                    Row(2, "entry", "%s", cond(entry.kind == "threat", T("author.validator.report.entry_threat", { name = tostring(entry.name), tags = Tags(entry) }),
                        T("author.validator.report.entry_opportunity", { name = tostring(entry.name), tags = Tags(entry) })))
                end
                if entry.consequence ~= nil then
                    RulesFor(3, T("author.validator.report.consequence_label"), entry.consequence.text)
                end
                --one version of an option: its roll or its free rules, and
                --its riders.
                local function VersionRows(o, v, depth)
                    for _, rider in ipairs(v.riders or {}) do
                        Row(depth, cond(rider.requirement.unrecognized, "flavourUnknown", "rule"),
                            "%s: %s", cond(rider.effect == "allow", T("author.validator.report.secret_rider"), EncounterScript.RiderLabel(rider.effect, rider.round)), rider.text)
                    end
                    if v.roll ~= nil then
                        Row(depth, "roll", "%s: %s", v.roll.name, v.roll.attr)
                        for _, problem in ipairs(AttrProblems(v.roll.attr)) do
                            Row(depth + 1, "flavourUnknown", "%s", problem)
                            Problem("%s", T("author.validator.problems.option_problem", { where = tostring(EncounterScript.LineLabel(parse, o.line)), option = tostring(o.name), problem = problem }))
                        end
                        for t in ipairs(v.roll.tiers) do
                            local label = T("author.validator.report.tier_label", { tier = t })
                            if t == 4 then
                                label = cond(v.roll.critAuto, T("author.validator.report.critical_auto_label"), T("author.validator.report.critical_label"))
                            end
                            if v.roll.teasers[t] ~= nil then
                                Row(depth + 1, "note", "%s", T("author.validator.report.teaser", { label = label, teaser = tostring(v.roll.teasers[t]) }))
                            end
                            RulesFor(depth + 1, label, v.roll.tiers[t])
                        end
                        for _, rider in ipairs(v.roll.riders or {}) do
                            Row(depth + 1, cond(rider.requirement.unrecognized, "flavourUnknown", "rule"),
                                "%s: %s", cond(rider.effect == "allow", T("author.validator.report.secret_rider"), EncounterScript.RiderLabel(rider.effect, rider.round)), rider.text)
                        end
                    elseif v.free ~= nil then
                        RulesFor(depth, T("author.validator.report.no_roll_label"), v.free.text)
                    elseif o.delve ~= nil and v == o then
                        Row(depth, "note", "%s", T("author.validator.report.enters_delve", { delve = tostring(o.delve) }))
                    else
                        Row(depth, "flavourUnknown", "%s", T("author.validator.report.no_rules"))
                    end
                end
                for _, o in ipairs(entry.options) do
                    counts.options = counts.options + 1
                    Row(3, "option", "%s", cond(EncounterScript.OptionIsSecret(o), T("author.validator.report.option_secret", { name = tostring(o.name) }), o.name))
                    VersionRows(o, o, 4)
                    if o.route ~= nil then
                        Row(4, "rule", "%s", T("author.validator.report.gauntlet_option_route", { target = tostring(o.route.name) }))
                    end
                    for _, k in ipairs(o.knacks or {}) do
                        Row(4, cond(k.requirement.unrecognized, "flavourUnknown", "knack"), "%s", T("author.validator.report.knack", { requirement = tostring(k.requirementText) }))
                        VersionRows(o, k, 5)
                    end
                end
            end
        end
    end

    --Flavour prose in a tier line is normal and the parser warns about
    --every clause of it, so those warnings are kept apart: 48 of the 50 a
    --real week raised were prose, and they buried the two that mattered.
    --They are still listed, because a typo'd rule looks exactly like them.
    local textOnly = {}
    --the parser's errors (a branching mistake that breaks play) come first.
    local isError = {}
    for _, errorText in ipairs(parse.errors or {}) do
        isError[errorText] = true
        Problem("%s", errorText)
    end
    for _, w in ipairs(parse.warnings or {}) do
        if not isError[w] then
            if string.find(w, "unrecognized effect", 1, true) ~= nil
                or string.find(w, "unrecognized consequence", 1, true) ~= nil then
                textOnly[#textOnly + 1] = w
            else
                Problem("%s", w)
            end
        end
    end
    return rows, problems, counts, textOnly
end

--- knack coverage ------------------------------------------------------------
--
--The standard (KNACKS_REFERENCE.md): every test carries a knack or two (an
--edge rider, a knack version), every opportunity a secret option or knack,
--and every hero of a party meets several across the montage. A party is
--picked in the panel; in an authoring game that is the week's pregens,
--which make a good breadth test -- but nothing here knows them by name.

--Every hook an option offers, as { kind = "edge"|"secret"|"knack"|"bane",
--requirement, text }.
local function OptionHooks(o)
    local hooks = {}
    local function AddRiders(riders)
        for _, r in ipairs(riders or {}) do
            if r.effect == "allow" then
                hooks[#hooks + 1] = { kind = "secret", requirement = r.requirement, text = r.text, round = r.round }
            elseif r.effect == "bane" or r.effect == "doublebane" then
                hooks[#hooks + 1] = { kind = "bane", requirement = r.requirement, text = r.text, round = r.round }
            else
                hooks[#hooks + 1] = { kind = "edge", requirement = r.requirement, text = r.text, round = r.round }
            end
        end
    end
    AddRiders(o.riders)
    AddRiders((o.roll or {}).riders)
    for _, k in ipairs(o.knacks or {}) do
        if EncounterScript.KnackUsable(k) then
            hooks[#hooks + 1] = { kind = "knack", requirement = k.requirement, text = k.requirementText }
        end
    end
    return hooks
end

--Which party each character is in: charid -> partyid.
local function PartyOfCharacters()
    local result = {}
    for partyid, _ in pairs(dmhub.GetTable(Party.tableName) or {}) do
        for _, charid in ipairs(dmhub.GetCharacterIdsInParty(partyid) or {}) do
            result[charid] = partyid
        end
    end
    return result
end

--The heroes of one party (or every hero in the game for "all").
local function PartyHeroes(partyid)
    local heroes = {}
    local partyOf = PartyOfCharacters()
    for charid, tok in pairs(dmhub.GetAllCharacters() or {}) do
        local isHero = false
        pcall(function() isHero = tok.properties ~= nil and tok.properties:IsHero() end)
        local inParty = partyid == "all" or partyOf[charid] == partyid
        if isHero and inParty then
            local name = tok.name
            if type(name) ~= "string" or name == "" then
                name = T("author.validator.coverage.unnamed_hero")
                pcall(function()
                    local props = tok.properties --[[@as character]]
                    local race = props:Race()
                    local classes = props:GetClassesAndSubClasses()
                    name = string.format("%s %s", race ~= nil and race.name or "?", classes[1] ~= nil and classes[1].class.name or "?")
                end)
            end
            heroes[#heroes + 1] = { charid = charid, name = name, token = tok }
        end
    end
    table.sort(heroes, function(a, b) return a.name < b.name end)
    return heroes
end

--The parties with heroes in them, for the coverage picker.
local function PartyOptions()
    local counts = {}
    local partyOf = PartyOfCharacters()
    for charid, tok in pairs(dmhub.GetAllCharacters() or {}) do
        local isHero = false
        pcall(function() isHero = tok.properties ~= nil and tok.properties:IsHero() end)
        local partyid = partyOf[charid]
        if isHero and partyid ~= nil then
            counts[partyid] = (counts[partyid] or 0) + 1
        end
    end
    local options = {}
    local parties = dmhub.GetTable(Party.tableName) or {}
    local best, bestCount = "all", 0
    for partyid, n in pairs(counts) do
        local name = parties[partyid] ~= nil and parties[partyid].name or partyid
        options[#options + 1] = { id = partyid, text = T("author.validator.coverage.party_option", { party = tostring(name), count = n }) }
        if n > bestCount then
            best, bestCount = partyid, n
        end
    end
    table.sort(options, function(a, b) return a.text < b.text end)
    table.insert(options, 1, { id = "all", text = T("author.validator.coverage.all_heroes") })
    return options, best
end

--Coverage rows for a parse against a party: { depth, class, text }.
function EncounterScriptValidator.KnackCoverage(parse, partyid)
    local rows = {}
    local function Row(depth, class, fmt, ...)
        rows[#rows + 1] = { depth = depth, class = class, text = string.format(fmt, ...) }
    end
    local heroes = PartyHeroes(partyid or "all")
    local facts = {}
    for _, hero in ipairs(heroes) do
        local f = {}
        pcall(function() f = TestRiders.CreatureFacts(hero.token.properties) end)
        facts[hero.charid] = f
    end
    local function Met(requirement, f, round)
        local ok = false
        pcall(function()
            local copy = {}
            for k, v in pairs(f) do
                copy[k] = v
            end
            copy.round = round
            ok = EncounterScript.RequirementMet(requirement, copy) == true
        end)
        return ok
    end

    local testsTotal, testsBare = 0, {}
    local oppTotal, oppBare = 0, {}
    local threatTotal, threatWith = 0, 0
    local challengeTotal, challengeBare = 0, {}
    local byRequirement = {}
    local hookTotal = 0
    local perHero = {}
    for _, hero in ipairs(heroes) do
        perHero[hero.charid] = { count = 0, where = {} }
    end

    local function Visit(label, entry, round)
        local entryHooks = 0
        local entrySecrets = 0
        for _, o in ipairs(entry.options or {}) do
            local hooks = OptionHooks(o)
            if o.roll ~= nil then
                testsTotal = testsTotal + 1
                local n = 0
                for _, h in ipairs(hooks) do
                    if h.kind ~= "bane" then
                        n = n + 1
                    end
                end
                if n == 0 then
                    testsBare[#testsBare + 1] = string.format("%s -- %s", label, o.name)
                end
            end
            for _, h in ipairs(hooks) do
                if h.kind ~= "bane" then
                    entryHooks = entryHooks + 1
                    hookTotal = hookTotal + 1
                    local key = string.lower(h.text or "")
                    byRequirement[key] = (byRequirement[key] or 0) + 1
                end
                if h.kind == "secret" or h.kind == "knack" then
                    entrySecrets = entrySecrets + 1
                end
                for _, hero in ipairs(heroes) do
                    if h.kind ~= "bane" and Met(h.requirement, facts[hero.charid], h.round or round) then
                        local ph = perHero[hero.charid]
                        ph.count = ph.count + 1
                        ph.where[label] = true
                    end
                end
            end
        end
        if entry.kind == "opportunity" then
            oppTotal = oppTotal + 1
            if entrySecrets == 0 then
                oppBare[#oppBare + 1] = label
            end
        elseif entry.kind == "threat" then
            threatTotal = threatTotal + 1
            if entrySecrets > 0 then
                threatWith = threatWith + 1
            end
        elseif entry.kind == "challenge" and EncounterScript.GauntletSectionHasTest(entry) then
            --a narrative challenge with a test, held to the opportunity
            --standard: some hero's knack or secret option should make it
            --theirs. (One with only No Roll options asks for no skill.)
            challengeTotal = challengeTotal + 1
            if entrySecrets == 0 then
                challengeBare[#challengeBare + 1] = label
            end
        end
    end

    for _, beat in ipairs(parse.beats or {}) do
        for _, entry in ipairs(EncounterScript.MontageEntries(beat)) do
            Visit(entry.name, entry, entry.round)
        end
        --a narrative's sections (only a challenge's tests count).
        for _, entry in ipairs(EncounterScript.GauntletSections(beat)) do
            Visit(entry.name, entry, nil)
        end
    end
    for _, delve in pairs(parse.delves or {}) do
        for _, ob in ipairs(delve.obstacles or {}) do
            Visit(string.format("%s: %s", delve.name, ob.name), ob, nil)
        end
    end

    Row(0, cond(#testsBare == 0, "ok", "problem"), "%s", T("author.validator.coverage.tests", { with = testsTotal - #testsBare, total = testsTotal }))
    for _, t in ipairs(testsBare) do
        Row(1, "flavourUnknown", "%s", T("author.validator.coverage.test_no_knack", { test = t }))
    end
    Row(0, cond(#oppBare == 0, "ok", "problem"), "%s", T("author.validator.coverage.opportunities", { with = oppTotal - #oppBare, total = oppTotal }))
    for _, e in ipairs(oppBare) do
        Row(1, "flavourUnknown", "%s", T("author.validator.coverage.opportunity_none", { entry = e }))
    end
    Row(0, "note", "%s", T("author.validator.coverage.threats", { with = threatWith, total = threatTotal }))
    if challengeTotal > 0 then
        Row(0, cond(#challengeBare == 0, "ok", "problem"), "%s", T("author.validator.coverage.gauntlet_challenges", { with = challengeTotal - #challengeBare, total = challengeTotal }))
        for _, e in ipairs(challengeBare) do
            Row(1, "flavourUnknown", "%s", T("author.validator.coverage.opportunity_none", { entry = e }))
        end
    end

    --one requirement carrying too much of the montage (5 Zaliac edges)
    local heavy = {}
    for req, n in pairs(byRequirement) do
        if hookTotal >= 8 and n / hookTotal > 0.15 then
            heavy[#heavy + 1] = string.format("'%s' x%d", req, n)
        end
    end
    table.sort(heavy)
    if #heavy > 0 then
        Row(0, "flavourUnknown", "%s", T("author.validator.coverage.leaning", { hooks = hookTotal, list = table.concat(heavy, ", ") }))
    end

    Row(0, "note", "%s", T("author.validator.coverage.heroes", { count = #heroes }))
    for _, hero in ipairs(heroes) do
        local ph = perHero[hero.charid]
        local where = {}
        for name in pairs(ph.where) do
            where[#where + 1] = name
        end
        table.sort(where)
        Row(1, cond(ph.count >= 3, "ok", "problem"), "%s: %d  %s", hero.name, ph.count, table.concat(where, ", "))
    end
    return rows
end

--- Gauntlet routes -----------------------------------------------------------

--The party sizes the route map is drawn for.
local ROUTE_PARTY_SIZES = { 3, 4, 5 }
--How many routes are spelled out per party size (all are counted).
local ROUTE_LIST_LIMIT = 8
--Weary wears off after this many tests by other heroes (EncounterGauntlet).
local WEARY_WEARS_OFF_AFTER = 3

--Rows for every narrative beat with a choice of route or a test: per party
--size, the routes through it
--(EncounterScript.GauntletRoutes) and how many tests the longest one asks
--for, against the number of heroes. A roll is a Weary bane until three
--tests by other heroes follow it, so a party of four or more can take turns
--and never be Weary; a smaller party with more tests than heroes cannot.
function GauntletRouteRows(parse)
    local rows = {}
    local function Row(depth, class, text)
        rows[#rows + 1] = { depth = depth, class = class, text = text }
    end
    --a narrative read straight through with no tests has nothing to map.
    local function WorthMapping(beat)
        for _, size in ipairs(ROUTE_PARTY_SIZES) do
            local routes = EncounterScript.GauntletRoutes(beat, size)
            if #routes > 1 or (routes[1] ~= nil and routes[1].tests > 0) then
                return true
            end
        end
        return false
    end
    for bi, beat in ipairs(parse.beats or {}) do
        if beat.gauntlet and WorthMapping(beat) then
            Row(0, "beat", T("author.validator.routes.heading", { number = bi, title = tostring(beat.title or "") }))
            for _, size in ipairs(ROUTE_PARTY_SIZES) do
                local routes, more = EncounterScript.GauntletRoutes(beat, size)
                local fewest, most = nil, 0
                for _, r in ipairs(routes) do
                    fewest = math.min(fewest or r.tests, r.tests)
                    most = math.max(most, r.tests)
                end
                Row(1, "entry", T("author.validator.routes.party", { heroes = size, routes = #routes, fewest = fewest or 0, most = most }))
                if most > size and size - 1 < WEARY_WEARS_OFF_AFTER then
                    Row(2, "note", T("author.validator.routes.weary", { heroes = size, tests = most, rolls = math.ceil(most / size) }))
                end
                for i, r in ipairs(routes) do
                    if i > ROUTE_LIST_LIMIT then
                        Row(2, "note", T("author.validator.routes.more", { count = #routes - ROUTE_LIST_LIMIT }))
                        break
                    end
                    local names = {}
                    for _, s in ipairs(r.sections) do
                        names[#names + 1] = s.name
                    end
                    Row(2, "rule", TP("author.validator.routes.route", r.tests, { path = table.concat(names, " > ") }))
                end
                if more then
                    Row(2, "note", T("author.validator.routes.truncated"))
                end
            end
        end
    end
    return rows
end

--- branching paths ---------------------------------------------------------------

--Rows for a script that branches between beats: every way through it, one
--line each, tagged when it ends without a fight or in a defeat. Nothing for
--a script that plays in written order.
function EncounterScriptValidator.BeatPathRows(parse)
    local rows = {}
    if parse == nil or not EncounterScript.ScriptBranches(parse) then
        return rows
    end
    local walk = parse.beatPaths or EncounterScript.BeatPaths(parse)
    rows[#rows + 1] = { depth = 0, class = "beat", text = T("author.validator.paths.heading") }
    if walk.truncated then
        rows[#rows + 1] = { depth = 1, class = "note", text = T("author.validator.paths.truncated", { count = EncounterScript.MAX_BEAT_PATHS }) }
    end
    for _, path in ipairs(walk.paths) do
        local text = EncounterScript.DescribeBeatPath(parse, path)
        if path.ending == "defeat" then
            text = text .. " " .. T("author.validator.paths.defeat")
        elseif path.fights == 0 then
            text = text .. " " .. T("author.validator.paths.no_fight")
        end
        rows[#rows + 1] = { depth = 1, class = "rule", text = text }
    end
    return rows
end

--- the panel -----------------------------------------------------------------

--Plain style tables, the way the stage declares its own, so they can go
--through ThemeEngine.MergeStyles with everything else.
local function Styles()
    return {
        { selectors = {"eotwValRow"}, fontSize = 14, color = "#d0d0d0", width = "100%",
            height = "auto", textAlignment = "left", halign = "left", bmargin = 1 },
        { selectors = {"eotwValRow", "beat"}, fontSize = 18, bold = true, color = "#ffffff", tmargin = 10 },
        { selectors = {"eotwValRow", "round"}, fontSize = 16, bold = true, color = "#cfcfe8", tmargin = 6 },
        { selectors = {"eotwValRow", "entry"}, fontSize = 15, bold = true, color = "#e8d9b0", tmargin = 4 },
        { selectors = {"eotwValRow", "option"}, fontSize = 14, bold = true, color = "#c8c8c8" },
        { selectors = {"eotwValRow", "roll"}, italics = true, color = "#a8c4e0" },
        { selectors = {"eotwValRow", "tier"}, color = "#c0c0c0" },
        { selectors = {"eotwValRow", "rule"}, color = RULE_COLOR },
        { selectors = {"eotwValRow", "knack"}, color = "#d9b3ff", bold = true },
        { selectors = {"eotwValRow", "flavour"}, color = FLAVOUR_COLOR, italics = true },
        { selectors = {"eotwValRow", "flavourUnknown"}, color = UNMATCHED_COLOR },
        { selectors = {"eotwValRow", "note"}, color = FLAVOUR_COLOR, italics = true },
        { selectors = {"eotwValRow", "problem"}, color = PROBLEM_COLOR },
        { selectors = {"eotwValRow", "ok"}, color = RULE_COLOR },
        { selectors = {"eotwValSummary"}, fontSize = 15, bold = true, color = "#ffffff",
            width = "100%", height = "auto", textAlignment = "left", vmargin = 6 },
    }
end

local function RowLabel(row)
    --the indent has to come OUT of the width: a "100%" label with a left
    --margin overflows the panel by exactly that margin and clips its own
    --right-hand words.
    local indent = 14 * (row.depth or 0)
    return gui.Label{
        classes = {"eotwValRow", row.class},
        lmargin = indent,
        width = string.format("100%%-%d", indent + 4),
        text = row.text,
        interactable = false,
    }
end

--Build the report body for one document id. Returns the list of children.
local g_coverageParty = nil

--Only a warning: Proving Pits wins never reach a hero, so a module is reviewed before it joins the Town Gate.
local CHALLENGE_LIMIT = 3

--The largest if the fight has several [[encounter]] islands; a script's mid-fight ctx:SetVictories can't be seen from here.
---@param docid string
---@return integer|nil
local function OpeningFightVictories(docid)
    local victories = nil
    pcall(function()
        local doc = (dmhub.GetTable("documents") or {})[docid]
        local script = EncounterMontage.LoadScript(docid, DocumentMap(doc))
        if script == nil or script.parse == nil then
            return
        end
        for _, beat in ipairs(script.parse.beats or {}) do
            for _, island in ipairs(beat.islands or {}) do
                local encounter = EncounterReinforcements.IslandEncounter(script, island)
                if encounter ~= nil then
                    local islandVictories = math.max(0, math.floor(tonumber(encounter:try_get("victories", 1)) or 1))
                    victories = math.max(victories or 0, islandVictories)
                end
            end
        end
    end)
    return victories
end

--How many monsters an island's encounter holds across all its groups, before
--any party-size gating: 0 means nothing can ever arrive from it.
---@param encounter table
---@return integer
local function EncounterMonsterTotal(encounter)
    local total = 0
    local groups = nil
    pcall(function() groups = encounter.groups end)
    for _, group in ipairs(groups or {}) do
        for _, quantity in pairs(group.monsters or {}) do
            if type(quantity) == "number" and quantity > 0 then
                total = total + quantity
            end
        end
    end
    return total
end

--A fight with a "start only in" line whose encounter also draws its own
--hero start tiles: the line wins, so the tiles are ignored. One problem
--line per such fight. `script` is { doc, parse }, as for ReinforcementProblems.
---@param script table
---@return string[]
function EncounterScriptValidator.StartOnlyConflicts(script)
    local problems = {}
    pcall(function()
        for _, beat in ipairs(script.parse.beats or {}) do
            if beat.kind == "encounter" then
                local only = false
                for _, line in ipairs(beat.when or {}) do
                    for _, effect in ipairs(line.effects or {}) do
                        if effect.kind == "startzone" and effect.only then
                            only = true
                        end
                    end
                end
                if only then
                    for _, island in ipairs(beat.islands or {}) do
                        local encounter = EncounterReinforcements.IslandEncounter(script, island)
                        if encounter ~= nil and #(encounter:GetHeroStartLocs() or {}) > 0 then
                            problems[#problems + 1] = T("author.script.branch.start_tiles_conflict", { fight = EncounterScript.BeatLabel(beat) })
                            break
                        end
                    end
                end
            end
        end
    end)
    return problems
end

--Every "## Reinforcements:" island that would bring nobody: one whose
--encounter annotation is missing (or not an encounter), or whose
--encounter has no monsters. The runtime just logs "0 monsters" each round
--for these, so the author never hears of it. `script` is { doc, parse } (a
--LoadScript or FindMapScript result); `resolve` is
--EncounterReinforcements.IslandEncounter unless a test passes its own.
--Returns a list of problem strings.
---@param script table|nil
---@param resolve? fun(script: table, island: table): table|nil
---@return string[]
function EncounterScriptValidator.ReinforcementProblems(script, resolve)
    local problems = {}
    if script == nil or script.parse == nil then
        return problems
    end
    resolve = resolve or EncounterReinforcements.IslandEncounter
    for _, beat in ipairs(script.parse.beats or {}) do
        for _, r in ipairs(beat.reinforcements or {}) do
            for index, island in ipairs(r.islands or {}) do
                local encounter = nil
                pcall(function() encounter = resolve(script, island) end)
                local where = tostring(EncounterScript.LineLabel(script.parse, island.line))
                if encounter == nil then
                    problems[#problems + 1] = T("author.validator.problems.reinforcement_island_no_encounter",
                        { where = where, name = tostring(r.name), island = index })
                elseif EncounterMonsterTotal(encounter) <= 0 then
                    problems[#problems + 1] = T("author.validator.problems.reinforcement_island_no_monsters",
                        { where = where, name = tostring(r.name), island = index })
                end
            end
        end
    end
    return problems
end

function EncounterScriptValidator.BuildReport(docid, partyid)
    local children = {}
    local parse = LoadDocument(docid)
    if parse == nil then
        children[#children + 1] = gui.Label{ classes = {"eotwValSummary"}, text = T("author.validator.report.no_document") }
        return children
    end

    local rows, problems, counts, textOnly = Report(parse)
    local checks = NameChecks(parse)
    for _, check in ipairs(checks) do
        if not check.ok then
            problems[#problems + 1] = check.text
        end
    end
    local docMap = DocumentMap((dmhub.GetTable("documents") or {})[docid])
    if docMap ~= nil and CreatorCredit.MapWatermarkUnset(docMap) then
        problems[#problems + 1] = T("author.validator.report.no_watermark")
    end
    local victories = OpeningFightVictories(docid)
    local challengeVictories = victories ~= nil and victories + EncounterOfTheWeekGame.CHALLENGE_VICTORIES or nil
    if challengeVictories ~= nil and challengeVictories > CHALLENGE_LIMIT then
        problems[#problems + 1] = T("author.validator.report.victories_high", { challenge = challengeVictories, limit = CHALLENGE_LIMIT })
    end
    --the parse LoadDocument made, with its document: all IslandEncounter reads.
    local reinforcementScript = { docid = docid, doc = (dmhub.GetTable("documents") or {})[docid], parse = parse }
    for _, p in ipairs(EncounterScriptValidator.ReinforcementProblems(reinforcementScript)) do
        problems[#problems + 1] = p
    end
    for _, problem in ipairs(EncounterScriptValidator.StartOnlyConflicts(reinforcementScript)) do
        problems[#problems + 1] = problem
    end
    --"## Narration:" sections about monsters, abilities or reinforcements the fight does not have.
    local narration = rawget(_G, "EncounterCombatNarration")
    if narration ~= nil then
        for _, beat in ipairs(parse.beats or {}) do
            if beat.kind == "encounter" then
                local ok, list = pcall(narration.Problems, beat, function(island)
                    return EncounterReinforcements.IslandEncounter(reinforcementScript, island)
                end)
                for _, problem in ipairs(ok and list or {}) do
                    problems[#problems + 1] = problem
                end
            end
        end
    end
    --Only one script in a map's folder ever plays: warn about the others.
    if docMap ~= nil then
        pcall(function()
            local played, ignored = EncounterMontage.IgnoredScripts(docMap)
            if played ~= nil and #ignored > 0 then
                local others = {}
                for _, name in ipairs(ignored) do
                    others[#others + 1] = "'" .. name .. "'"
                end
                problems[#problems + 1] = T("author.validator.report.two_scripts", { a = played, others = table.concat(others, ", ") })
            end
        end)
    end
    --hero start tiles on a floor the encounter's map no longer has: the game
    --cannot show them, and only guesses where the heroes go (HKF2PSU4).
    pcall(function()
        local doc = (dmhub.GetTable("documents") or {})[docid]
        local encounter = doc:try_get("annotations")["encounter"].encounter
        local off = Encounter.CountStartLocsOffMap(encounter:GetHeroStartLocs(), game.GetMap(encounter.mapid))
        if off > 0 then
            problems[#problems + 1] = T("author.validator.report.start_tiles_missing_floor", { count = off })
        end
    end)

    children[#children + 1] = gui.Label{
        classes = {"eotwValSummary"},
        text = cond(#problems == 0,
            T("author.validator.report.summary_ok", { beats = counts.beats, entries = counts.entries, options = counts.options, rules = counts.rules, flavour = counts.flavour }),
            T("author.validator.report.summary_problems", { beats = counts.beats, entries = counts.entries, options = counts.options, rules = counts.rules, flavour = counts.flavour, problems = #problems })),
    }
    --the sub-documents this one pulled in, so a link that silently stayed
    --prose (a typo'd name warns; a link to a monster does not) is visible.
    local included = {}
    for _, info in pairs(parse.included or {}) do
        included[#included + 1] = tostring(info.name or info.id)
    end
    if #included > 0 then
        table.sort(included)
        children[#children + 1] = RowLabel{ depth = 0, class = "note",
            text = TP("author.validator.report.includes", #included, { list = table.concat(included, ", ") }) }
    end

    if not parse.hasEncounterTag then
        children[#children + 1] = RowLabel{ depth = 0, class = "problem",
            text = T("author.validator.report.no_encounter_island") }
    end

    if victories ~= nil then
        children[#children + 1] = RowLabel{ depth = 0, class = "note",
            text = TP("author.validator.report.victories", victories, { challenge = challengeVictories }) }
    end

    --one part of a series ("# Part N"): played after the part before it,
    --either on its own map ("<series map> (Part <n>)") or on its own part of
    --a shared map -- there its encounter's region bounds the map.
    if parse.part ~= nil then
        local title = parse.part.title
        local note
        if parse.part.number == 1 then
            if title ~= nil then
                note = T("author.validator.report.part_first_titled", { title = title })
            else
                note = T("author.validator.report.part_first")
            end
        elseif title ~= nil then
            note = T("author.validator.report.part_later_titled", { number = parse.part.number, title = title, previous = parse.part.number - 1 })
        else
            note = T("author.validator.report.part_later", { number = parse.part.number, previous = parse.part.number - 1 })
        end
        local soon = parse.part.comingSoon
        if soon ~= nil then
            local marked = cond(soon.board == "gate",
                "marked 'Coming soon at the Town Gate', so the Gate shows it locked and the Proving Pits can play it",
                "marked 'Coming soon', so the town shows it locked")
            note = string.format("Part %d%s of a series: %s%s", parse.part.number, title, marked,
                cond(soon.text ~= nil, " (\"" .. tostring(soon.text) .. "\")", ""))
        elseif parse.part.restFree then
            note = note .. "; a rest does not lock it again"
        end
        children[#children + 1] = RowLabel{ depth = 0, class = "note", text = note }
        local encounter = nil
        pcall(function()
            local doc = (dmhub.GetTable("documents") or {})[docid]
            local tag = doc:try_get("annotations")["encounter"]
            encounter = tag.encounter
        end)
        --A region only matters when other parts share this document's map.
        local partsOnMap = 0
        pcall(function()
            local doc = (dmhub.GetTable("documents") or {})[docid]
            for _, map in pairs(game.maps or {}) do
                if CustomDocument.IsDocInAccessibleRoot(doc, { [map.id] = true }) then
                    partsOnMap = #(EncounterMontage.ScriptForMap(map.id).parts or {})
                    break
                end
            end
        end)
        if encounter ~= nil and encounter:GetRegion() == nil and partsOnMap > 1 then
            children[#children + 1] = RowLabel{ depth = 0, class = "problem",
                text = T("author.validator.report.part_no_region") }
        end

        --the story it carries forward: its tracks and its "# Results".
        for _, decl in ipairs(parse.tracks or {}) do
            local text = string.format("story track '%s'%s", decl.name, cond(decl.secret, " (secret: hidden, and raising it shows the Secret result line)", cond(decl.hidden, " (hidden from players)", "")))
            if decl.description ~= nil then
                text = text .. " -- " .. decl.description
            end
            children[#children + 1] = RowLabel{ depth = 0, class = "note", text = text }
        end
        if parse.results ~= nil then
            local bars = parse.results.bars
            local barsText = "the default bars"
            if bars ~= nil then
                barsText = string.format("total success at %g, partial at %g", bars.total, bars.partial)
            else
                bars = EncounterScript.DEFAULT_OUTCOME_BARS
                barsText = string.format("the default bars (total success at %g, partial at %g)", bars.total, bars.partial)
            end
            children[#children + 1] = RowLabel{ depth = 0, class = "note",
                text = string.format("# Results: score per hero against %s; %d result line%s", barsText,
                    #(parse.results.lines or {}), cond(#(parse.results.lines or {}) == 1, "", "s")) }
        end
    end

    if #problems > 0 then
        children[#children + 1] = gui.Label{ classes = {"eotwValSummary"}, text = T("author.validator.report.problems_heading") }
        for _, p in ipairs(problems) do
            children[#children + 1] = RowLabel{ depth = 1, class = "problem", text = p }
        end
    end

    --prose the grammar did not match: expected, but this is also where a
    --typo'd rule ends up, so it is worth a read.
    if #textOnly > 0 then
        children[#children + 1] = gui.Label{ classes = {"eotwValSummary"},
            text = T("author.validator.report.text_only_heading", { count = #textOnly }) }
        for _, w in ipairs(textOnly) do
            children[#children + 1] = RowLabel{ depth = 1, class = "flavourUnknown", text = w }
        end
    end

    --every way through each Gauntlet, for the party sizes a week usually
    --sees: how many routes, how many tests along them, and what that means
    --for Weary banes.
    for _, row in ipairs(GauntletRouteRows(parse)) do
        children[#children + 1] = RowLabel(row)
    end
    --every way through a script that branches between beats.
    for _, row in ipairs(EncounterScriptValidator.BeatPathRows(parse)) do
        children[#children + 1] = RowLabel(row)
    end

    --knack coverage against the chosen party (KNACKS_REFERENCE.md).
    local partyOptions, bestParty = PartyOptions()
    if g_coverageParty == nil then
        g_coverageParty = partyid or bestParty
    end
    children[#children + 1] = gui.Label{ classes = {"eotwValSummary"}, text = T("author.validator.coverage.heading") }
    children[#children + 1] = gui.Dropdown{
        options = partyOptions,
        idChosen = g_coverageParty,
        width = 360,
        height = 26,
        halign = "left",
        change = function(element)
            ---@cast element Dropdown
            g_coverageParty = element.idChosen
            if EncounterScriptValidator.rebuild ~= nil then
                EncounterScriptValidator.rebuild()
            end
        end,
    }
    local okCoverage, coverage = pcall(EncounterScriptValidator.KnackCoverage, parse, g_coverageParty)
    if okCoverage then
        for _, row in ipairs(coverage) do
            children[#children + 1] = RowLabel(row)
        end
    else
        children[#children + 1] = RowLabel{ depth = 1, class = "problem", text = T("author.validator.coverage.failed", { error = tostring(coverage) }) }
    end

    children[#children + 1] = gui.Label{ classes = {"eotwValSummary"}, text = T("author.validator.report.script_heading") }
    for _, row in ipairs(rows) do
        children[#children + 1] = RowLabel(row)
    end
    --the name lookups in full, passes included: "found" is as worth seeing
    --as "NOT FOUND" when an author is wondering why nothing was granted.
    if #checks > 0 then
        children[#children + 1] = gui.Label{ classes = {"eotwValSummary"}, text = T("author.validator.report.names_heading") }
        for _, check in ipairs(checks) do
            children[#children + 1] = RowLabel{ depth = 1, class = cond(check.ok, "ok", "problem"), text = check.text }
        end
    end
    return children
end

--- the panel -----------------------------------------------------------------

--The whole tool: a document picker, a re-check button, and the report. It
--re-reads the document every time, so the loop is edit the journal, hit
--Re-check, read the problems.
function EncounterScriptValidator.CreatePanel()
    local options, currentId = DocumentOptions()
    local chosen = currentId
    if chosen == nil and options[1] ~= nil then
        chosen = options[1].id
    end

    local body = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
    }

    local function Rebuild()
        local ok, children = pcall(EncounterScriptValidator.BuildReport, chosen)
        EncounterScriptValidator.rebuild = Rebuild
        if not ok then
            children = { gui.Label{
                classes = {"eotwValSummary"},
                text = T("author.validator.panel.failed", { error = tostring(children) }),
            } }
        end
        body.children = children
    end

    local picker = gui.Dropdown{
        options = options,
        idChosen = chosen,
        width = "100%-90",
        height = 30,
        halign = "left",
        change = function(element)
            ---@cast element Dropdown
            chosen = element.idChosen
            Rebuild()
        end,
    }

    Rebuild()

    return gui.Panel{
        styles = ThemeEngine.MergeStyles(Styles()),
        width = "100%",
        height = "auto",
        flow = "vertical",

        gui.Panel{
            width = "100%",
            height = 34,
            flow = "horizontal",
            valign = "top",

            picker,
            gui.Button{
                text = T("author.validator.panel.recheck_button"),
                width = 86,
                height = 30,
                halign = "right",
                click = function()
                    --the journal may have been edited since the last look,
                    --and the parse the runtime caches with it.
                    pcall(function() EncounterMontage.FindMapScript(true) end)
                    picker.options = DocumentOptions()
                    Rebuild()
                end,
            },
        },

        body,
    }
end

DockablePanel.Register{
    name = EncounterScriptValidator.panelName,
    icon = "phosphor/notebook.png",
    devonly = true,
    folder = "Development Tools",
    minHeight = 300,
    minWidth = 460,
    vscroll = true,
    content = function()
        return EncounterScriptValidator.CreatePanel()
    end,
}

--"/eotwvalidate": the same tool from chat, for when the Panels menu is a
--few clicks too many.
pcall(function()
    Commands.RegisterMacro{
        name = "eotwvalidate",
        summary = "open the Encounter of the Week script validator",
        doc = "Usage: /eotwvalidate\nOpens the Encounter Script panel: parses a week's journal document with the runtime parser and reports its beats, the clauses it recognized as rules, and every problem (parser warnings, unresolved item/monster/object/zone names, bad characteristics or skill names).",
        command = function()
            DockablePanel.ShowPanelByName(EncounterScriptValidator.panelName)
        end,
    }
end)
